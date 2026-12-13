-- mod/tests/sb2_agent_relay_test.lua – stavovy stroj player hosta v rezime standby: cyklus
-- status -> hello -> relayHello -> deliver -> relayCommit proti skutocnemu host core a agentovi
-- stanice (transport simulovany v teste), timeout/retry, zmena sveta, ziadny agent na svete.
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local relay_mod = require("sb2_agent_relay")
local core = require("sb2_host_core")
local agent = require("sb2_station_agent")
local proto = require("sb2_host_protocol")
local storage = require("sb2_storage")
local ed = require("sb2_economy_day")

local cfg = proto.loadConfig()
local logs = {}
local function log(m, level) logs[#logs + 1] = (level or "info") .. ": " .. m end
local function logged(needle)
  for _, l in ipairs(logs) do if l:find(needle, 1, true) then return true end end
  return false
end
local ctx = ed.buildContext({ log = log })
local UMSG, MSG = proto.UMSG, proto.MSG

-- "server": host core drzi stav, odpoveda na universe spravy
local function newServer()
  local h = core.new({ backend = storage.newUniverseBackend(storage.newMemoryBackend()), ctx = ctx, cfg = cfg, log = log,
    make_seed = function() return "seedrelay" end, make_uid = function() return "uidrelay1" end })
  h:init()
  local srv = { host = h, calls = {} }
  srv.handle = function(message, args)
    srv.calls[#srv.calls + 1] = message
    if message == UMSG.status then
      return { ok = true, context = "universe", host_state = srv.status_state or "running", day = h:day(), uid = h.universe.universe_id }
    elseif message == UMSG.relayHello then return h:relayHello(args.reply)
    elseif message == UMSG.relayCommit then return h:relayCommit(args)
    end
    error("unexpected universe message " .. tostring(message))
  end
  return srv
end

-- svet hraca: agent stanice (alebo ziadny)
local function newWorld(station_id)
  local props = storage.newMemoryBackend()
  return { props = props, station_id = station_id,
    env = { station_id = station_id, backend = props, ctx = ctx, hcfg = cfg, log = log, base_price = function() return 20 end },
    entity_calls = {} }
end
local function entityReply(w, req)
  if w == nil then return false, "No such unique entity" end
  w.entity_calls[#w.entity_calls + 1] = req.message
  if req.message == MSG.hello then return true, agent.handleHello(w.env, req.args) end
  return true, agent.handleDeliver(w.env, req.args)
end

-- pumpa: 1 s kroky; kazdy request sa vybavi hned (alebo stratí, ak drop(req))
local function pump(relay, srv, w, seconds, world_key, drop)
  for _ = 1, seconds do
    local req = relay:poll(1, world_key or "w1")
    if req ~= nil then
      if drop and drop(req) then
        -- odpoved sa stratila
      elseif req.via == "universe" then
        relay:onResponse(req.id, true, srv.handle(req.message, req.args))
      else
        local ok, reply = entityReply(w, req)
        relay:onResponse(req.id, ok, reply)
      end
    end
  end
end

t.expectError(function() relay_mod.new({ cfg = cfg }) end, "log", "relay needs env.log")
local bad = { schema_version = 1 }
t.expectError(function() relay_mod.new({ cfg = bad, log = log }) end, "host config", "relay validates the config")

-- 1) kompletny cyklus: registrovana stanica dostane market stav bez hodin na hracovi
local srv = newServer()
srv.host:registerStation({ station_id = "world_r1" })
local w = newWorld("world_r1")
local relay = relay_mod.new({ cfg = cfg, log = log })
t.check(relay:poll(0.5, "w1") == nil, "nothing before hello_after_warp_seconds")
pump(relay, srv, w, 8)
t.check(w.props.load(storage.marketKey("world_r1", "uidrelay1")) ~= nil, "market state created through the relay")
t.check(srv.calls[1] == UMSG.status and srv.calls[2] == UMSG.relayHello and srv.calls[3] == UMSG.relayCommit,
  "cycle order: status, relayHello, relayCommit on the server")
t.check(w.entity_calls[1] == MSG.hello and w.entity_calls[2] == MSG.deliver, "agent receives hello then deliver")
t.check(srv.host.universe.pending_deliveries.world_r1 == nil, "delivery committed on the server")
local calls_done = #srv.calls
pump(relay, srv, w, 10)
t.check(#srv.calls == calls_done, "next cycle waits for hello_interval_seconds")
local relay_clock = srv.host.universe.clock_seconds
pump(relay, srv, w, 30)
t.check(srv.host.universe.clock_seconds == relay_clock, "relay never advances the economy clock")
t.check(#srv.calls > calls_done, "next cycle runs after the interval")

-- 2) agent nema stav a nie je na svete: hello zlyha, raz zalogovane, ziadne spravy serveru okrem status
logs = {}
local srv2 = newServer()
local relay2 = relay_mod.new({ cfg = cfg, log = log })
pump(relay2, srv2, nil, 100)
t.check(srv2.calls[1] == UMSG.status and #srv2.calls <= 4, "no agent: only status requests")
local n = 0
for _, l in ipairs(logs) do if l:find("no station agent", 1, true) then n = n + 1 end end
t.check(n == 1, "missing agent logged once")

-- 3) host caka na migraciu / zlyhal: nic sa nedoruci
logs = {}
local srv3 = newServer()
srv3.status_state = "awaiting"
local relay3 = relay_mod.new({ cfg = cfg, log = log })
local w3 = newWorld("world_r3")
pump(relay3, srv3, w3, 40)
t.check(#w3.entity_calls == 0 and logged("deliveries wait"), "universe host not running: relay does not talk to the agent")

-- 4) strata odpovede: timeout, retry, bez dvojitej aplikacie
local srv4 = newServer()
srv4.host:registerStation({ station_id = "world_r4" })
local w4 = newWorld("world_r4")
local relay4 = relay_mod.new({ cfg = cfg, log = log })
local dropped = false
logs = {}
pump(relay4, srv4, w4, 60, "w1", function(req)
  if req.kind == "deliver" and not dropped then dropped = true; return true end
  return false
end)
t.check(dropped and logged("deliver request timed out"), "lost deliver reply -> timeout logged")
t.check(w4.props.load(storage.marketKey("world_r4", "uidrelay1")) ~= nil, "agent applied the delivery that was lost on the way back")
pump(relay4, srv4, w4, 60)
t.check(srv4.host.universe.pending_deliveries.world_r4 == nil, "retry committed the frozen delivery")
t.check(w4.props.load(storage.marketKey("world_r4", "uidrelay1")).day_index == srv4.host:day(), "market in sync after the retry")

-- 5) neznama odpoved (stary id) sa ignoruje; zmena sveta zacina odznova
local srv5 = newServer()
local relay5 = relay_mod.new({ cfg = cfg, log = log })
relay5:onResponse(999, true, { ok = true })
t.check(relay5:inflightId() == nil, "unknown response id ignored")
local req5 = nil
for _ = 1, 10 do req5 = req5 or relay5:poll(1, "w1") end
t.check(req5 ~= nil and req5.kind == "status" and relay5:inflightId() == req5.id, "first request is status, tracked as inflight")
relay5:poll(0.1, "w2")
t.check(relay5:inflightId() == nil, "world change drops the inflight request")
relay5:onResponse(req5.id, true, { ok = true, host_state = "running", uid = "uidrelay1", day = 0 })
t.check(relay5:inflightId() == nil, "late reply for a dropped request is ignored")

-- 6) zla odpoved na status: retry, nie crash
logs = {}
local relay6 = relay_mod.new({ cfg = cfg, log = log })
local rq = nil
for _ = 1, 5 do rq = rq or relay6:poll(1, "w1") end
relay6:onResponse(rq.id, false, "Message not handled by universe")
t.check(logged("universe status failed") and relay6:poll(1, "w1") == nil, "failed status backs off")

t.finish()
