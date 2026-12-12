-- mod/tests/sb2_host_core_test.lua – host ekonomiky (S-B) + agent stanice bez enginu:
-- load/create, fail-closed pri poskodenom stave, registracia, hello/deliver/commit slucka,
-- strata odpovede (timeout + retry bez dvojitej aplikacie), reload, dirty zapisy, protokol.
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local core = require("sb2_host_core")
local agent = require("sb2_station_agent")
local proto = require("sb2_host_protocol")
local storage = require("sb2_storage")
local ed = require("sb2_economy_day")
local tf = require("sb2_trade_flow")
local util = require("sb2_util")

local cfg = proto.loadConfig()
t.check(proto.validateConfig(cfg) == true, "host config validates")
local bad = util.deepCopy(cfg); bad.retry_seconds = 0
t.expectError(function() proto.validateConfig(bad) end, "retry_seconds", "host config rejects bad number")
t.expectError(function() proto.validateUid("a b") end, "uid", "uid must be alphanumeric")
t.check(storage.marketKey("S", "ab12cd34") == "sb2_market_state_ab12cd34_S" and storage.marketKey("S") == "sb2_market_state_S",
  "marketKey with and without uid")

local logs = {}
local function log(m, level) logs[#logs + 1] = (level or "info") .. ": " .. m end
local function logged(needle, level)
  for _, l in ipairs(logs) do
    if l:find(needle, 1, true) and (level == nil or l:sub(1, #level) == level) then return true end
  end
  return false
end
local ctx = ed.buildContext({ log = log })
local day_seconds = ctx.ecfg.tick_realtime_seconds

local seq = 0
local function newHost(inner)
  local backend = storage.newUniverseBackend(inner)
  local h = core.new({ backend = backend, ctx = ctx, cfg = cfg, log = log,
    make_seed = function() seq = seq + 1; return "seed" .. seq end,
    make_uid = function() return "uid00001" end })
  return h, backend
end

-- svet: world property store agenta + loopback transport (volitelne stratene odpovede)
local function newWorld(station_id)
  local props = storage.newMemoryBackend()
  local env = { station_id = station_id, backend = props, ctx = ctx, hcfg = cfg, log = log,
    base_price = function() return 20 end }
  return { props = props, env = env, drop_deliver_reply = false, calls = 0 }
end
local function serve(w, req)
  if req.message == proto.MSG.hello then return agent.handleHello(w.env, req.args) end
  w.calls = w.calls + 1
  return agent.handleDeliver(w.env, req.args)
end

-- jeden krok: poll po 1 s, vybavi pripadny request
local function step(h, w, seconds, world_key)
  local replies = 0
  for _ = 1, seconds do
    local req = h:poll(1, world_key or "w1")
    if req ~= nil then
      local reply = serve(w, req)
      if req.kind == "deliver" and w.drop_deliver_reply then
        -- odpoved sa stratila: host ju nikdy nedostane
      else
        h:onResponse(req.id, true, reply); replies = replies + 1
      end
    end
  end
  return replies
end

-- 1. novy vesmir, ulozenie, reload
local inner = storage.newMemoryBackend()
local h = newHost(inner)
t.check(h:init() == true and h.state == "running", "new universe created")
t.check(h.universe.universe_id == "uid00001", "universe_id set")
t.check(inner.load("sb2_economy_global") ~= nil and inner.load("sb2_faction_state") ~= nil, "state persisted at creation")
local w = newWorld("world_aaaa")
step(h, w, 3)
t.check(h:day() == 0 and h.universe.clock_seconds >= 2, "clock advances with played time")

-- 2. nezaregistrovana stanica: hello bezi, dorucovanie nie
step(h, w, 5)
t.check(w.calls == 0 and w.props.load(storage.marketKey("world_aaaa", "uid00001")) == nil, "no delivery for unregistered station")
t.check(logged("not registered"), "unregistered station logged once")

-- 3. registracia + prve doruceni vytvori market stav
local reg = h:registerStation({ station_id = "world_aaaa", info = { world_coords = { 5, 6, 7 } } })
t.check(reg.ok and reg.new and reg.registered and reg.uid == "uid00001", "station registered")
local again = h:registerStation({ station_id = "world_aaaa" })
t.check(again.ok and not again.new, "registration is idempotent")
step(h, w, 4)
local mstate = w.props.load(storage.marketKey("world_aaaa", "uid00001"))
t.check(mstate ~= nil and mstate.day_index == 0 and util.count(mstate.items) == 3, "market state bootstrapped by the first delivery")
t.check(mstate.items.corefragment.base_price == 20, "base price comes from env.base_price")
t.check(h:statusReply("world_aaaa").last_delivery_day == 0, "last delivery day reported")
t.check(inner.load("sb2_economy_global").core.universe_id == "uid00001", "universe_id lives in the manifest core")

-- 4. cas ide dalej: novy den sa ulozi, stanica dostane doruceni (dnu aj hello cyklus)
local calls_before = w.calls
step(h, w, day_seconds + 5)
t.check(h:day() >= 1, "economy day advanced after one day of played time")
t.check(w.calls > calls_before, "new day triggers a delivery")
t.check(w.props.load(storage.marketKey("world_aaaa", "uid00001")).day_index == h:day(), "market advanced to the universe day")
t.check(logged("day 1"), "day change logged")

-- 5. reload: host z player property, rovnaky stav, ziadne nove vytvorenie
local h2 = newHost(inner)
t.check(h2:init() and h2.created ~= true and h2:day() == h:day(), "reload restores the universe")
t.check(#h2.universe.known_stations == 1 and h2.universe.universe_id == "uid00001", "stations and uid restored")

-- 6. strata odpovede: svet aplikoval, host nedostal odpoved -> timeout, retry, ziadne dvojite aplikovanie
local inner3 = storage.newMemoryBackend()
local h3 = newHost(inner3); h3:init()
local w3 = newWorld("world_bbbb")
h3:registerStation({ station_id = "world_bbbb" })
h3:registerStation({ station_id = "world_aaaa" })
step(h3, w3, 3)
step(h3, w3, day_seconds + 3)        -- bezny den, doruceni uz prebehlo
-- poznamka: inbox eventy pre stanicu simuluj rucne, aby doruceni nieslo delivery_id
local sid = "world_bbbb"
h3.universe.station_inbox[sid] = { { type = "trade_flow_arrival", item = "corefragment", magnitude = 0.05,
  day = h3:day(), eid = tf.nextEventId(h3.universe) } }
w3.drop_deliver_reply = true
local calls3 = w3.calls
step(h3, w3, 2)
t.check(w3.calls == calls3 + 1, "world received and applied the delivery")
local applied = w3.props.load(storage.marketKey(sid, "uid00001")).delivered_ids
t.check(#applied >= 1, "world recorded delivered id")
t.check(#h3.universe.station_inbox[sid] == 1 and h3.universe.pending_deliveries[sid] ~= nil, "host inbox untouched until commit")
step(h3, w3, cfg.request_timeout_seconds + 2)
t.check(logged("timed out", "warn"), "timeout logged")
w3.drop_deliver_reply = false
step(h3, w3, cfg.retry_seconds + 2)
t.check(h3.universe.station_inbox[sid] == nil and h3.universe.pending_deliveries[sid] == nil, "retry committed the frozen delivery")
local after = w3.props.load(storage.marketKey(sid, "uid00001")).delivered_ids
t.check(#after == #applied, "retry did not apply the delivery twice (dedupe by delivery_id)")
t.check(logged("duplicate"), "duplicate delivery reported")

-- 7. fail-closed: poskodeny universe stav sa nenacita ani neprepise
local inner4 = storage.newMemoryBackend()
local h4 = newHost(inner4); h4:init(); h4:registerStation({ station_id = "world_aaaa" })
local manifest = inner4.load("sb2_economy_global")
local part_key = manifest.sections.stations.part
inner4.save(part_key, { gen = 99, n = 0, sum = "x", data = {} })
local snapshot = util.deepCopy(inner4.load(part_key))
logs = {}
local h5 = newHost(inner4)
t.check(h5:init() == false and h5.state == "failed", "damaged universe state: host fails")
t.check(logged("P0", "error"), "failure is logged as P0 error")
t.check(h5:poll(1, "w1") == nil and h5:flush() == false, "failed host neither polls nor writes")
t.check(h5:registerStation({ station_id = "x" }).ok == false and h5:statusReply().reason == "host_failed", "failed host reports status to terminal")
t.check(inner4.load(part_key).gen == snapshot.gen, "damaged data left untouched")

-- universe bez faction stavu = out of sync = fail
local inner6 = storage.newMemoryBackend()
newHost(inner6):init()
inner6.delete("sb2_faction_state")
t.check(newHost(inner6):init() == false, "universe without faction state is refused")

-- 8. poskodeny market stav sveta: agent ho neprepise, host stanicu pozastavi
local inner7 = storage.newMemoryBackend()
local h7 = newHost(inner7); h7:init(); h7:registerStation({ station_id = "world_cccc" })
local w7 = newWorld("world_cccc")
w7.props.save(storage.marketKey("world_cccc", "uid00001"), { schema_version = 2, station_id = "world_cccc", day_index = "x", items = {} })
logs = {}
step(h7, w7, 6)
t.check(w7.calls == 0 and h7.blocked.world_cccc == "invalid_state", "damaged market state pauses deliveries")
t.check(w7.props.load(storage.marketKey("world_cccc", "uid00001")).day_index == "x", "damaged market state not overwritten")
t.check(h7:statusReply("world_cccc").blocked == "invalid_state" and logged("P0", "error"), "terminal sees blocked station")
local dr = agent.handleDeliver(w7.env, { protocol = 1, uid = "uid00001", day = 0, delivery = { station_id = "world_cccc" } })
t.check(dr.ok == false and dr.reason == "invalid_state", "agent refuses delivery on damaged state")

-- 9. agent: zly protokol, cudzia stanica
t.check(agent.handleHello(w.env, { protocol = 99, uid = "uid00001", day = 0 }).reason == "bad_request", "protocol mismatch refused")
t.check(agent.handleDeliver(w.env, { protocol = 1, uid = "uid00001", day = 0, delivery = { station_id = "other" } }).reason == "wrong_station",
  "delivery for another station refused")

-- 10. zmena sveta: agent sa zabudne, hello az po hello_after_warp
local h8 = newHost(storage.newMemoryBackend()); h8:init()
step(h8, newWorld("world_dddd"), 2, "w1")
t.check(h8.agent ~= nil or h8.inflight == nil, "agent known or pending on w1")
h8:poll(0.1, "w2")
t.check(h8.agent == nil and h8:inflightId() == nil, "world change resets agent and inflight")

-- 11. dirty zapis: pocas dna sa necha sekcie na pokoji
local inner9 = storage.newMemoryBackend()
local h9 = newHost(inner9); h9:init()
h9:poll(1, "w1")   -- prvy den (universeDay) sa ulozi hned
local gen_before = inner9.load("sb2_economy_global").gen
for _ = 1, 5 do h9:poll(1, "w1") end
t.check(inner9.load("sb2_economy_global").gen == gen_before, "no save inside a day before autosave")
h9:poll(cfg.autosave_seconds, "w1")
local m9 = inner9.load("sb2_economy_global")
t.check(m9.gen == gen_before + 1, "autosave writes the manifest")
t.check(m9.sections.stations.gen == gen_before, "autosave leaves clean sections alone (no section rewrite)")
t.finish()
