-- mod/tests/sb2_economy_host_test.lua – player host glue (sb2_economy_host) so stubmi enginu:
-- vanilla (bez universe API) = S-B standalone beze zmeny, universe host aktivny = standby
-- (ziadne hodiny, ziadny S-B stav, relay agentovi), migracia S-B stavu, probe timeout/zlyhanie,
-- odpovede panelu "use_universe".
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local proto = require("sb2_host_protocol")
local storage = require("sb2_storage")
local ed = require("sb2_economy_day")
local core = require("sb2_host_core")
local fu = require("sb2_fu_check")
fu.assertPresent = function() return true end

local UMSG, MSG = proto.UMSG, proto.MSG
local cfg = proto.loadConfig()
local logs = {}
local function logged(needle)
  for _, l in ipairs(logs) do if l:find(needle, 1, true) then return true end end
  return false
end
local function count(needle)
  local n = 0
  for _, l in ipairs(logs) do if l:find(needle, 1, true) then n = n + 1 end end
  return n
end

-- stuby enginu
local function deepCopy(v)
  if type(v) ~= "table" then return v end
  local o = {}
  for k, x in pairs(v) do o[k] = deepCopy(x) end
  return o
end
local seq = 0
sb = { logInfo = function(m) logs[#logs + 1] = "info: " .. m end, logWarn = function(m) logs[#logs + 1] = "warn: " .. m end,
  logError = function(m) logs[#logs + 1] = "error: " .. m end,
  makeUuid = function() seq = seq + 1; return string.format("abcdef%010d", seq) end }
local props = {}
player = { getProperty = function(k) return deepCopy(props[k]) end, setProperty = function(k, v) props[k] = deepCopy(v) end,
  worldId = function() return "world_w1" end, ownShipWorldId = function() return "ship_w" end, uniqueId = function() return "uuid-host" end }
local handlers = {}
message = { setHandler = function(name, fn) handlers[name] = fn end }
local function newPromise(ok, value)
  return { finished = function() return ok ~= nil end, succeeded = function() return ok == true end,
    result = function() return value end, error = function() return value end }
end
local entity_calls = {}
world = { sendEntityMessage = function(target, msg, args)
  entity_calls[#entity_calls + 1] = { target = target, message = msg, args = args }
  return newPromise(false, "no such entity")
end }
local server_calls, server_reply = {}, nil
local function setUniverse(reply_fn)
  universe = { sendServerUniverseMessage = function(msg, args)
    server_calls[#server_calls + 1] = { message = msg, args = args }
    return reply_fn(msg, args)
  end, clientUuid = function() return "uuid-client" end, originalPlayerUuid = function() return "uuid-orig" end }
end

local function load_glue()
  package.loaded["sb2_economy_host"] = nil
  _G["sb2_economy_host"] = nil
  init, update, uninit = nil, nil, nil
  handlers, logs, server_calls, entity_calls = {}, {}, {}, {}
  require("sb2_economy_host")
end
local function tickN(n, dt) for _ = 1, n do update(dt or 1) end end

-- 1) vanilla: bez universe API sa nic nemeni (S-B standalone)
universe = nil
props = {}
load_glue()
init()
t.check(type(handlers[MSG.register]) == "function", "vanilla: panel handlers registered")
local st = handlers[MSG.status]("x", true, { station_id = "s1" })
t.check(st.ok == true and st.host_state == "running" and #server_calls == 0, "vanilla: player host runs S-B, no universe traffic")
t.check(props.sb2_economy_global ~= nil and props.sb2_faction_state ~= nil, "vanilla: state lives in player property")
tickN(3)
t.check(handlers[MSG.register]("x", true, { station_id = "world_a" }).registered, "vanilla: register works")
t.check(handlers[MSG.factions]("x", true, {}).ok, "vanilla: factions view works")

-- 2) OSB, ale universe host nema nasu spravu: probe zlyha -> S-B
props = {}
setUniverse(function() return newPromise(false, "Message not handled by universe") end)
load_glue()
init()
update(0.1)
t.check(handlers[MSG.status]("x", true, {}).ok == true and props.sb2_economy_global ~= nil, "probe failure -> standalone S-B host")
t.check(server_calls[1].message == UMSG.status and #server_calls == 1, "exactly one probe sent")

-- 3) probe bez odpovede -> timeout -> S-B; neskora odpoved sa ignoruje
props = {}
local pending = { finished = function() return false end }
setUniverse(function() return pending end)
load_glue()
init()
t.check(handlers[MSG.status]("x", true, {}).reason == proto.REASON_USE_UNIVERSE, "while probing the panel is sent to the universe")
t.check(props.sb2_economy_global == nil, "probing writes no S-B state")
tickN(cfg.probe_timeout_seconds + 1)
t.check(logged("did not answer") and props.sb2_economy_global ~= nil, "probe timeout -> standalone S-B host")

-- 4) universe host aktivny, bezi: standby, ziadny S-B stav, panel -> use_universe, relay
props = {}
local running_status = { ok = true, context = "universe", host_state = "running", since = 100, day = 3, backend = "mod_storage",
  uid = "uidstand1", awaiting_migration = false }
setUniverse(function(msg)
  if msg == UMSG.status then return newPromise(true, running_status) end
  return newPromise(true, { ok = true, deliver = false })
end)
load_glue()
init()
update(0.1)
t.check(logged("player host in standby"), "standby entered and logged")
t.check(props.sb2_economy_global == nil and props.sb2_faction_state == nil, "standby: no S-B state created")
t.check(handlers[MSG.register]("x", true, { station_id = "s" }).reason == "use_universe"
  and handlers[MSG.factions]("x", true, {}).reason == "use_universe", "standby: panel messages answer use_universe")
local mk = handlers[MSG.mirrorKeys]("x", true, { prefixes = { "c/" } })
t.check(type(mk) == "table" and mk.ok == false, "standby: mirrorKeys without a snapshot is not ok (" .. tostring(mk and mk.reason) .. ")")
tickN(10)
t.check(#server_calls >= 2, "standby: relay talks to the universe host (status requested)")
t.check(type(handlers["sb2.customs.state"]) == "function" and not logged("customs disabled"),
  "standby: customs client set up and survives ticks")
t.check(entity_calls[1] ~= nil and entity_calls[1].message == MSG.hello and entity_calls[1].target == cfg.agent_unique_id,
  "standby: relay says hello to the station agent")
-- suhrn pri prichode: relayHello potvrdi stanicu -> po summary.delay jeden request na dennik
entity_calls = {}
world.sendEntityMessage = function(target, msg, args)
  entity_calls[#entity_calls + 1] = { target = target, message = msg, args = args }
  if msg == MSG.hello then return newPromise(true, { ok = true, station_id = "world_w1" }) end
  return newPromise(false, "no such entity")
end
world.entityName = function() return "Ann" end
player.id = function() return 1 end
load_glue()
init()
tickN(40)
local asked = 0
for _, c in ipairs(server_calls) do if c.message == "sb2.universe.eventLog" then asked = asked + 1 end end
t.check(asked == 1, "standby: one event log request after arriving on a station (" .. asked .. ")")
world.sendEntityMessage = function(target, msg, args)
  entity_calls[#entity_calls + 1] = { target = target, message = msg, args = args }
  return newPromise(false, "no such entity")
end
t.check(count("migration offer") == 0, "no migration offered when the universe host already has state")
uninit()  -- standby: nic na flushnutie, bez chyby

-- 5) migracia: universe host caka, S-B stav hraca sa posle (raz); poskodeny sa neposle
props = {}
do  -- S-B stav hraca
  local pb = storage.newUniverseBackend(storage.newPlayerPropertyBackend())
  local ctx = ed.buildContext({ log = function() end })
  local h = core.new({ backend = pb, ctx = ctx, cfg = cfg, log = function() end,
    make_seed = function() return "mseed" end, make_uid = function() return "uidMIG01" end })
  h:init()
  h:registerStation({ station_id = "world_m1" })
end
local migrate_args = nil
setUniverse(function(msg, args)
  if msg == UMSG.status then
    return newPromise(true, { ok = true, context = "universe", host_state = "awaiting", awaiting_migration = true, backend = "mod_storage" })
  elseif msg == UMSG.migrate then migrate_args = args; return newPromise(true, { ok = true, migrated = true })
  end
  return newPromise(true, { ok = false, reason = "host_awaiting" })
end)
load_glue()
init(); update(0.1); update(0.1)
t.check(migrate_args ~= nil and migrate_args.decision == "state" and migrate_args.universe.universe_id == "uidMIG01"
  and #migrate_args.universe.known_stations == 1 and migrate_args.faction ~= nil, "migration offer carries the S-B universe and faction state")
local has = {}
for _, u in ipairs(migrate_args.uuids) do has[u] = true end
t.check(has["uuid-host"] and has["uuid-client"] and has["uuid-orig"], "offer carries the player uuids for the admin check")
t.check(logged("migration offer answered: migrated=true"), "migration answer logged")
local migrate_count = 0
tickN(40)
for _, c in ipairs(server_calls) do if c.message == UMSG.migrate then migrate_count = migrate_count + 1 end end
t.check(migrate_count == 1, "migration offered once per session")
t.check(props.sb2_economy_global ~= nil, "S-B state is left in the player property (rollback)")

-- bez S-B stavu: decision none
props = {}
migrate_args = nil
load_glue()
init(); update(0.1)
t.check(migrate_args ~= nil and migrate_args.decision == "none" and migrate_args.universe == nil, "no S-B state -> decision none")
t.check(props.sb2_economy_global == nil, "deciding 'none' does not create S-B state")

-- poskodeny S-B stav: neposiela sa, P0
props = { sb2_economy_global = { sb2_sectioned = true, gen = 1, sections = {}, core = {}, layout_version = 1 } }
migrate_args = nil
load_glue()
init(); update(0.1)
t.check(migrate_args == nil and logged("P0 cannot read S-B state"), "damaged S-B state is not sent, P0 logged")

-- 6) universe host zlyhal: standby (nie S-B), panel -> use_universe
props = {}
setUniverse(function(msg)
  if msg == UMSG.status then return newPromise(true, { ok = true, context = "universe", host_state = "failed" }) end
  return newPromise(true, { ok = false, reason = "host_failed" })
end)
load_glue()
init(); update(0.1)
t.check(props.sb2_economy_global == nil and handlers[MSG.status]("x", true, {}).reason == "use_universe",
  "failed universe host: player host does not start a second economy")
tickN(30)
t.check(#entity_calls == 0, "failed universe host: relay does not talk to the agent")

-- 7) neocakavana odpoved (cudzi kontext) -> S-B
props = {}
setUniverse(function() return newPromise(true, { ok = true, context = "something_else" }) end)
load_glue()
init(); update(0.1)
t.check(logged("unexpected universe status") and props.sb2_economy_global ~= nil, "foreign status reply -> standalone S-B")

t.finish()
