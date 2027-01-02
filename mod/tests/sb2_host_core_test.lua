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
t.check(mstate ~= nil and mstate.day_index == 0 and util.count(mstate.items) == util.count(require("sb2_config").load("/configs/sb2_economy_tags.config").item_overrides) + 9, "market state bootstrapped by the first delivery (all tracked items + commodity groups)")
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
-- 12. config: mod_storage_soft_limit_bytes sa validuje
for _, badv in ipairs({ 100, 5000000, 2000.5, "x" }) do
  local c = util.deepCopy(cfg); c.mod_storage_soft_limit_bytes = badv
  t.expectError(function() proto.validateConfig(c) end, "mod_storage_soft_limit_bytes", "soft limit " .. tostring(badv) .. " rejected")
end
local c_missing = util.deepCopy(cfg); c_missing.mod_storage_soft_limit_bytes = nil
t.expectError(function() proto.validateConfig(c_missing) end, "mod_storage_soft_limit_bytes", "missing soft limit rejected")
for _, name in ipairs({ "probe_timeout_seconds", "migration_grace_seconds" }) do
  local c = util.deepCopy(cfg); c[name] = -1
  t.expectError(function() proto.validateConfig(c) end, name, name .. " must be >= 0")
end

-- 13. backend = druh ulozista v stave; flush ulozista po dennom kroku
local inner13 = storage.newMemoryBackend()
local flushes13 = 0
inner13.flush = function() flushes13 = flushes13 + 1 end
local h13 = newHost(inner13); h13:init()
t.check(h13.universe.backend == "memory" and inner13.load("sb2_economy_global").core.backend == "memory",
  "universe state records the backend kind")
local f_after_init = flushes13
h13:poll(1, "w1")  -- prvy den
t.check(flushes13 > f_after_init, "storage flush after the daily step")
local gen13 = inner13.load("sb2_economy_global").gen
local h13b = newHost(inner13); h13b:init()
t.check(inner13.load("sb2_economy_global").gen == gen13, "reload with the same backend kind writes nothing")
inner13.save("sb2_economy_global", (function() local m = inner13.load("sb2_economy_global"); m.core.backend = "playerProperty"; return m end)())
local h13c = newHost(inner13); h13c:init()
t.check(h13c.universe.backend == "memory" and inner13.load("sb2_economy_global").core.backend == "memory",
  "backend change (migration) becomes visible in the state")

-- 14. awaiting: bez stavu a bez povolenia vytvorenia sa nic nezapise
local function newAwaitingHost(inner)
  local backend = storage.newUniverseBackend(inner)
  return core.new({ backend = backend, ctx = ctx, cfg = cfg, log = log, allow_create = false,
    make_seed = function() seq = seq + 1; return "seed" .. seq end, make_uid = function() return "uid00002" end }), backend
end
local inner14 = storage.newMemoryBackend()
local h14 = newAwaitingHost(inner14)
t.check(h14:init() == false and h14.state == "awaiting" and h14.error == nil, "no state + allow_create=false -> awaiting, not failed")
t.check(#inner14.keys() == 0, "awaiting host writes nothing")
t.check(h14:poll(5, "w1") == nil and h14:statusReply().reason == "host_awaiting", "awaiting host does nothing and says so")
t.check(h14:createNew() == true and h14.state == "running" and h14.universe.universe_id == "uid00002", "createNew leaves awaiting")
-- existujuci stav sa nikdy neprepise: host s allow_create=false stav nacita a bezi
local h14b = newAwaitingHost(inner14)
t.check(h14b:init() == true and h14b.state == "running" and h14b.universe.universe_id == "uid00002", "existing state loads normally")
t.expectError(function() h14b:adoptMigrated({}, {}) end, "not awaiting", "adoptMigrated refused when state exists")

-- 15. migracia S-B -> storage hosta
local src_inner = storage.newMemoryBackend()
local src_host = newHost(src_inner); src_host:init()
src_host:registerStation({ station_id = "world_mig1", info = { world_coords = { 1, 2, 3 } } })
step(src_host, newWorld("world_mig1"), day_seconds * 2 + 5)
local src_day, src_uid = src_host:day(), src_host.universe.universe_id
t.check(src_day >= 1, "migration source has advanced")
local inner15 = storage.newMemoryBackend()
local h15 = newAwaitingHost(inner15)
h15:init()
logs = {}
t.check(h15:adoptMigrated(util.deepCopy(src_host.universe), util.deepCopy(src_host.faction)) == true and h15.state == "running", "adoptMigrated runs")
t.check(h15:day() == src_day and h15.universe.universe_id == src_uid and #h15.universe.known_stations == 1, "migrated state keeps uid, day, stations")
t.check(inner15.load("sb2_economy_global_bak_from_player") ~= nil and inner15.load("sb2_faction_state_bak_from_player") ~= nil,
  "_bak_from_player backups written")
t.check(h15.universe.backend == "memory" and logged("migrated S-B state"), "backend kind updated and migration logged")
local h15b = newHost(inner15)
t.check(h15b:init() and h15b:day() == src_day, "migrated state reloads")
-- nezhoda po nacitani = P0
local inner16 = storage.newMemoryBackend()
local tamper = false
local wrapped = { name = "memory", load = function(k)
  local v = inner16.load(k)
  if tamper and k == "sb2_economy_global" and v and v.core then v.core.clock_seconds = (v.core.clock_seconds or 0) + 5 end
  return v
end, save = inner16.save, delete = inner16.delete, keys = inner16.keys }
local h16 = newAwaitingHost(wrapped)
h16:init()
tamper = true
logs = {}
t.check(h16:adoptMigrated(util.deepCopy(src_host.universe), util.deepCopy(src_host.faction)) == false and h16.state == "failed", "migration mismatch fails the host")
t.check(logged("P0 migration mismatch", "error"), "mismatch logged as P0")
-- neplatny vstup (poskodeny S-B stav): host zlyha, nic dalsie sa nezapise
local inner17 = storage.newMemoryBackend()
local h17 = newAwaitingHost(inner17); h17:init()
t.check(h17:adoptMigrated({ schema_version = 99 }, {}) == false and h17.state == "failed" and #inner17.keys() == 0,
  "invalid migration payload fails closed, nothing written")

-- 16. relay: hello/deliver/commit zo sveta hraca, stav drzi host
local inner18 = storage.newMemoryBackend()
local h18 = newHost(inner18); h18:init()
h18:registerStation({ station_id = "world_rel1" })
local w18 = newWorld("world_rel1")
local function relayRound(h, w)
  local hello = agent.handleHello(w.env, { protocol = 1, uid = h.universe.universe_id, day = h:day() })
  local r = h:relayHello(hello)
  if not (r.ok and r.deliver) then return r, nil end
  local rep = agent.handleDeliver(w.env, r.args)
  return r, h:relayCommit({ station_id = r.args.delivery.station_id, delivery_id = r.args.delivery.delivery_id, reply = rep })
end
local r1, c1 = relayRound(h18, w18)
t.check(r1.ok and r1.deliver and c1 and c1.ok and c1.committed, "relay delivers to a station without state")
t.check(w18.props.load(storage.marketKey("world_rel1", "uid00001")) ~= nil, "market state created through the relay")
local r2 = relayRound(h18, w18)
t.check(r2.ok and r2.deliver == false, "nothing more to deliver the same day")
local hello_unknown = agent.handleHello(newWorld("world_unk").env, { protocol = 1, uid = "uid00001", day = 0 })
t.check(h18:relayHello(hello_unknown).reason == "unknown_station", "relay: unregistered station is not delivered to")
t.check(h18:relayHello({ ok = false }).reason == "agent_refused", "relay: refused hello is reported")
t.check(h18:relayHello("x").reason == "bad_hello", "relay: malformed hello is reported")
t.check(h18:relayCommit({ delivery_id = 1 }).reason == "bad_request", "relay: commit without station id refused")
local before_commit = h18.universe.pending_deliveries.world_rel1
local rr = h18:relayHello(agent.handleHello(w18.env, { protocol = 1, uid = "uid00001", day = 0 }))
t.check(rr.ok and rr.deliver == false, "no delivery wanted before a new day")
step(h18, newWorld("none"), day_seconds + 3)  -- novy den na hoste
local r3 = h18:relayHello(agent.handleHello(w18.env, { protocol = 1, uid = "uid00001", day = h18:day() }))
t.check(r3.ok and r3.deliver == true, "new day makes the station want a delivery")
local bad_commit = h18:relayCommit({ station_id = "world_rel1", delivery_id = r3.args.delivery.delivery_id, reply = { ok = true } })
t.check(bad_commit.ok == false and bad_commit.reason == "retry", "relay: malformed deliver reply is retryable")
local again = h18:relayHello(agent.handleHello(w18.env, { protocol = 1, uid = "uid00001", day = h18:day() }))
t.check(again.deliver == true and again.args.delivery.delivery_id == r3.args.delivery.delivery_id, "retry resumes the same frozen delivery")
local rep3 = agent.handleDeliver(w18.env, again.args)
local c3 = h18:relayCommit({ station_id = "world_rel1", delivery_id = again.args.delivery.delivery_id, reply = rep3 })
t.check(c3.ok and c3.committed, "resumed delivery commits")
local c3dup = h18:relayCommit({ station_id = "world_rel1", delivery_id = again.args.delivery.delivery_id, reply = rep3 })
t.check(c3dup.ok == false or c3dup.committed ~= nil, "second commit of the same delivery does not crash")
-- poskodeny market stav sveta
local w19 = newWorld("world_rel2")
h18:registerStation({ station_id = "world_rel2" })
w19.props.save(storage.marketKey("world_rel2", "uid00001"), { schema_version = 2, station_id = "world_rel2", day_index = "x", items = {} })
logs = {}
local rb = h18:relayHello(agent.handleHello(w19.env, { protocol = 1, uid = "uid00001", day = h18:day() }))
t.check(rb.ok and rb.deliver == false and rb.reason == "blocked" and logged("P0", "error"), "relay: damaged market state blocks deliveries")
-- host mimo behu
local h20 = newAwaitingHost(storage.newMemoryBackend()); h20:init()
t.check(h20:relayHello({}).reason == "host_awaiting" and h20:relayCommit({}).reason == "host_awaiting", "relay on a non-running host says why")
-- universe host (world_key nil): ziadny request na agenta, ziadny timeout warning (in-game 2026-12-31)
local inner21 = storage.newMemoryBackend()
local h21 = newHost(inner21); h21:init(); h21:registerStation({ station_id = "world_cccc" })
local sent21 = 0
for _ = 1, 40 do if h21:poll(1, nil) ~= nil then sent21 = sent21 + 1 end end
t.check(sent21 == 0 and h21.inflight == nil, "universe host (no world) makes no agent request and logs no timeout")
t.finish()
