-- mod/tests/sb2_auto_station_test.lua – automaticke stanice: config, kvalifikacia sveta, stropy,
-- dedupe medzi obchodnikmi, fallback na FU ceny, serverovy strop v host core, end-to-end bez enginu.
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local util = require("sb2_util")
local sb2_config = require("sb2_config")
local auto = require("sb2_auto_station")
local proto = require("sb2_host_protocol")
local core = require("sb2_host_core")
local storage = require("sb2_storage")
local ed = require("sb2_economy_day")
local agent = require("sb2_station_agent")
local glue = require("sb2_merchant_glue")
local hook = require("sb2_merchant_hook")
local i18n = require("sb2_i18n")

local cfg = auto.loadConfig()
local hcfg = proto.loadConfig()
t.check(auto.validateConfig(cfg), "shipped auto station config is valid")

-- config validacia
local function bad(mut, label)
  local c = util.deepCopy(cfg); mut(c)
  t.expectError(function() auto.validateConfig(c) end, "auto station", label)
end
bad(function(c) c.schema_version = 2 end, "wrong schema_version rejected")
bad(function(c) c.enabled = "yes" end, "non-boolean enabled rejected")
bad(function(c) c.exclude_world_types = "x" end, "non-list exclude_world_types rejected")
bad(function(c) c.max_auto_stations = 200 end, "max_auto_stations > max_stations_total rejected")
bad(function(c) c.max_auto_stations = 1.5 end, "fractional cap rejected")
bad(function(c) c.retry_seconds = 0 end, "retry_seconds < 1 rejected")
bad(function(c) c.specialization = { jungle = { exports = { 5 } } } end, "bad specialization info rejected")
bad(function(c) c.max_station_id_length = 2 end, "tiny max_station_id_length rejected")

-- parseWorldId
local p = auto.parseWorldId("InstanceWorld:outpost:-:-")
t.check(p.kind == "InstanceWorld" and p.instance == "outpost" and p.ephemeral == false, "permanent instance world parsed")
p = auto.parseWorldId("InstanceWorld:mission1:0123456789abcdef0123456789abcdef:-")
t.check(p.ephemeral == true, "instance world with uuid is ephemeral")
t.check(auto.parseWorldId("CelestialWorld:1:2:3:4:5").kind == "CelestialWorld" and auto.parseWorldId(nil) == nil, "celestial parsed, nil id -> nil")

-- kvalifikacia
local function q(w, mut)
  local c = util.deepCopy(cfg); if mut then mut(c) end
  return auto.qualify(c, w)
end
t.check(q({ id = "CelestialWorld:1:2:3:4", type = "forest", terrestrial = true }), "planet qualifies")
t.check(q({ id = "InstanceWorld:outpost:-:-", type = "outpost" }), "permanent instance (outpost) qualifies")
local ok, why = q({ id = "ClientShipWorld:abcd", type = "unknown" })
t.check(not ok and why == "ship_world", "player ship world refused by default")
t.check(q({ id = "ClientShipWorld:abcd" }, function(c) c.allow_ship_worlds = true end), "ship world allowed by config")
ok, why = q({ id = "InstanceWorld:mission1:0123456789abcdef0123456789abcdef:-" })
t.check(not ok and why == "ephemeral_instance", "ephemeral mission instance refused")
t.check(q({ id = "InstanceWorld:mission1:0123456789abcdef0123456789abcdef:-" }, function(c) c.allow_ephemeral_instances = true end),
  "ephemeral instance allowed by config")
ok, why = q({ id = "CelestialWorld:1:2:3:4", type = "forest", terrestrial = true }, function(c) c.exclude_world_types = { "forest" } end)
t.check(not ok and why == "excluded_world_type", "opt-out list by world type")
ok, why = q({ id = "InstanceWorld:outpost:-:-", type = "outpost" }, function(c) c.exclude_world_types = { "outpost" } end)
t.check(not ok and why == "excluded_world_type", "opt-out list by instance name")
ok, why = q({ id = "ClientCustomWorld:x:y" })
t.check(not ok and why == "world_kind_ClientCustomWorld", "world kinds outside allowed_world_kinds refused")
ok, why = q({ id = "CelestialWorld:1:2:3:4", terrestrial = true }, function(c) c.enabled = false end)
t.check(not ok and why == "disabled", "disabled config refuses")
-- vanilla bez world.id()
t.check(q({ type = "desert", terrestrial = true }), "vanilla planet (no world.id) qualifies")
ok, why = q({ type = "unknown", terrestrial = false })
t.check(not ok and why == "ship_world", "vanilla ship / generic world refused")

-- perzistentne svety systemovych objektov (Peacekeeper stanice): allowlist `persistent_instances`
local PK = "InstanceWorld:spacestation_peacekeeper3:0123456789abcdef0123456789abcdef"
t.check(q({ id = PK, type = "space" }), "peacekeeper station (persistent system object, uuid in id) qualifies")
t.check(q({ id = PK .. ":-" }), "peacekeeper station with trailing level field qualifies")
t.check(q({ id = "InstanceWorld:spacestation_food:0123456789abcdef0123456789abcdef" }), "other vanilla station qualifies")
t.check(q({ id = "InstanceWorld:playerstation:0123456789abcdef0123456789abcdef" }), "player station qualifies")
ok, why = q({ id = "InstanceWorld:bountylair1:0123456789abcdef0123456789abcdef:-" })
t.check(not ok and why == "ephemeral_instance", "bounty lair (mission) stays ephemeral")
ok, why = q({ id = "InstanceWorld:pirateship:0123456789abcdef0123456789abcdef" })
t.check(not ok and why == "ephemeral_instance", "encounter ship stays ephemeral")
ok, why = q({ id = PK }, function(c) c.persistent_instances = {} end)
t.check(not ok and why == "ephemeral_instance", "empty allowlist restores the old refusal")
ok, why = q({ id = PK, type = "space" }, function(c) c.exclude_world_types = { "spacestation_peacekeeper3" } end)
t.check(not ok and why == "excluded_world_type", "opt-out still wins over the allowlist")
bad(function(c) c.persistent_instances = "x" end, "non-list persistent_instances rejected")
bad(function(c) c.persistent_instances = nil end, "missing persistent_instances rejected")
-- station id: sanitizovane world.id(), stabilne medzi navstevami (uuid objektu), unikatne medzi stanicami
local station = require("sb2_station")
local sid = station.resolveStationId(nil, PK)
t.check(sid == "InstanceWorld_spacestation_peacekeeper3_0123456789abcdef0123456789abcdef", "station id derived from world id")
t.check(station.resolveStationId(nil, PK) == sid, "station id is stable across visits")
t.check(auto.refusal(cfg, {}, sid) == nil, "station id passes the server cap and format check")
t.check(station.resolveStationId(nil, "InstanceWorld:spacestation_peacekeeper3:fedcba9876543210fedcba9876543210") ~= sid,
  "different station object, different id")

-- hook pokryva automat Peacekeeperov a stanicne automaty (vygenerovane patche)
for _, rel in ipairs({ "mod/objects/peacekeeper/peacekeepervendingmachine/peacekeepervendingmachine.object.patch",
  "mod/objects/space/stationvendingmachine/stationvendingmachine.object.patch" }) do
  local fh = io.open(rel, "r")
  t.check(fh ~= nil, "merchant object patch exists: " .. rel)
  if fh then
    t.check(fh:read("*a"):find("/scripts/sb2_merchant_object.lua", 1, true) ~= nil, "patch adds the merchant object script")
    fh:close()
  end
end

-- specializacia (design ju nedefinuje -> default prazdna; config ju vie dat)
t.check(next(auto.stationInfo(cfg, { type = "forest" })) == nil, "default: no world-type specialization (host default_station_info applies)")
local spec_cfg = util.deepCopy(cfg)
spec_cfg.specialization = { forest = { exports = { "food" } } }
auto.validateConfig(spec_cfg)
local info = auto.stationInfo(spec_cfg, { type = "forest" })
t.check(info.exports[1] == "food" and next(auto.stationInfo(spec_cfg, { type = "desert" })) == nil, "specialization applies by world.type() only")
info.exports[1] = "x"
t.check(spec_cfg.specialization.forest.exports[1] == "food", "stationInfo returns a copy")

-- strop (refusal)
local function stations(n_auto, n_manual)
  local list = {}
  for i = 1, n_manual do list[#list + 1] = { station_id = "m" .. i } end
  for i = 1, n_auto do list[#list + 1] = { station_id = "a" .. i, origin = "auto" } end
  return list
end
t.check(auto.refusal(cfg, stations(0, 0), "world_ok") == nil, "empty universe: allowed")
t.check(auto.refusal(cfg, stations(cfg.max_auto_stations - 1, 0), "world_ok") == nil, "one below the auto cap: allowed")
t.check(auto.refusal(cfg, stations(cfg.max_auto_stations, 0), "world_ok") == "cap_auto_stations", "auto cap reached: refused")
t.check(auto.refusal(cfg, stations(0, cfg.max_stations_total), "world_ok") == "cap_total_stations", "total cap reached: refused")
t.check(auto.refusal(cfg, stations(0, 0), "bad id") == "bad_station_id" and auto.refusal(cfg, stations(0, 0), string.rep("a", 500)) == "bad_station_id",
  "bad / too long station id refused")
t.check(auto.refusal(nil, stations(0, 0), "x") == "auto_disabled", "no config: refused")

-- requester (fake engine) ------------------------------------------------------------------
local function newWorld(overrides)
  local w = { props = {}, sent = {}, agent_calls = 0, now = 1000, logs = {}, player = true,
    info = { id = "CelestialWorld:1:2:3:4", type = "forest", terrestrial = true }, agent_result = "spawned", send_ok = true }
  for k, v in pairs(overrides or {}) do w[k] = v end
  return w
end
local function newRequester(w, c)
  return auto.new({
    cfg = c or cfg,
    world = function() return w.info end,
    now = function() return w.now end,
    get_property = function(k) return w.props[k] end,
    set_property = function(k, v) w.props[k] = v end,
    is_player = function() return w.player end,
    position = function() return { 3, 4 } end,
    ensure_agent = function(pos) w.agent_calls = w.agent_calls + 1; w.agent_pos = pos; return w.agent_result end,
    send_player = function(id, msg, args) if not w.send_ok then return false end; w.sent[#w.sent + 1] = { id = id, msg = msg, args = args }; return true end,
    log = function(m, level) w.logs[#w.logs + 1] = { msg = m, level = level or "info" } end,
  })
end
local function logCount(w, pat, level)
  local n = 0
  for _, l in ipairs(w.logs) do if l.msg:find(pat, 1, true) and (level == nil or l.level == level) then n = n + 1 end end
  return n
end
t.expectError(function() auto.new({ cfg = cfg }) end, "env", "requester validates env")

do -- dve obchodnici (dva kontexty) na jednom svete -> jedna registracia
  local w = newWorld()
  local r1, r2 = newRequester(w), newRequester(w)  -- kazdy NPC / objekt ma vlastny Lua kontext
  t.check(r1:consider({ kind = "npc", name = "merchant", source_id = 7 }) == "requested", "first merchant requests the station")
  t.check(r2:consider({ kind = "object", name = "terramart", source_id = 7 }) == "pending", "second merchant on the same world does not request again")
  t.check(r1:consider({ kind = "npc", name = "merchant", source_id = 7 }) == "pending", "reopening the same merchant does not request again")
  t.check(#w.sent == 1 and w.agent_calls == 1, "exactly one registration message and one agent check")
  local m = w.sent[1]
  t.check(m.msg == auto.MESSAGE and m.id == 7 and m.args.station_id == "CelestialWorld_1_2_3_4" and type(m.args.info) == "table",
    "message goes to the interacting player with the sanitized station id")
  t.check(w.agent_pos[1] == 3 and w.agent_pos[2] == 4, "agent is spawned at the merchant position")
  -- retry po uplynuti okna (stav stale chyba)
  w.now = w.now + cfg.retry_seconds + 1
  t.check(r2:consider({ kind = "object", name = "x", source_id = 7 }) == "requested" and #w.sent == 2, "request repeats after retry_seconds")
  -- hodiny dozadu (zmena casu) nezablokuju dedupe naveky
  w.props[auto.PROPERTY].at = w.now + 100000
  t.check(r1:consider({ kind = "npc", name = "m", source_id = 7 }) == "requested", "future timestamp does not block forever")
end
do -- nevhodny svet: ziadna sprava, ziadny agent, log raz
  local w = newWorld({ info = { id = "ClientShipWorld:abcd", type = "unknown" } })
  local r = newRequester(w)
  t.check(r:consider({ kind = "npc", name = "m", source_id = 7 }) == "not_eligible", "ship world: not eligible")
  r:consider({ kind = "npc", name = "m", source_id = 7 })
  t.check(#w.sent == 0 and w.agent_calls == 0 and w.props[auto.PROPERTY] == nil, "ship world: nothing sent, nothing written")
  t.check(logCount(w, "ship_world", "info") == 1, "not-eligible reason logged exactly once")
end
do -- vypnuty config
  local w = newWorld()
  local off = util.deepCopy(cfg); off.enabled = false
  t.check(newRequester(w, off):consider({ kind = "npc", name = "m", source_id = 7 }) == "disabled" and #w.sent == 0, "disabled: no request")
end
do -- bez hraca / chyba posielania
  local w = newWorld({ player = false })
  local r = newRequester(w)
  t.check(r:consider({ kind = "npc", name = "m", source_id = nil }) == "no_player" and #w.sent == 0, "no player source: no request")
  local w2 = newWorld({ send_ok = false })
  local r2 = newRequester(w2)
  t.check(r2:consider({ kind = "npc", name = "m", source_id = 7 }) == "send_failed", "send failure reported")
  t.check(w2.props[auto.PROPERTY] == nil and logCount(w2, "cannot message the player", "warn") == 1, "send failure: mark cleared, warning logged")
  w2.send_ok = true
  t.check(r2:consider({ kind = "npc", name = "m", source_id = 7 }) == "requested", "retried on the next opening")
end
do -- agent sa nepodarilo zalozit: warn, ale registracia ide
  local w = newWorld({ agent_result = false })
  local r = newRequester(w)
  w.agent_result = nil
  t.check(r:consider({ kind = "npc", name = "m", source_id = 7 }) == "requested" and #w.sent == 1, "registration still requested without agent")
  t.check(logCount(w, "cannot ensure the station agent", "warn") == 1, "missing agent is a warning, not silent")
  local w2 = newWorld()
  local c2 = util.deepCopy(cfg); c2.spawn_agent = false
  newRequester(w2, c2):consider({ kind = "npc", name = "m", source_id = 7 })
  t.check(w2.agent_calls == 0 and #w2.sent == 1, "spawn_agent=false skips the agent")
end

-- host core: serverovy strop ------------------------------------------------------------------
local logs = {}
local function log(m, level) logs[#logs + 1] = (level or "info") .. ": " .. m end
local function logged(needle, level)
  for _, l in ipairs(logs) do if l:find(needle, 1, true) and (level == nil or l:sub(1, #level) == level) then return true end end
  return false
end
local ctx = ed.buildContext({ log = log })
local seq = 0
local function newHost(auto_cfg)
  local backend = storage.newUniverseBackend(storage.newMemoryBackend())
  local h = core.new({ backend = backend, ctx = ctx, cfg = hcfg, auto_cfg = auto_cfg, log = log,
    make_seed = function() seq = seq + 1; return "seed" .. seq end, make_uid = function() return "uid00001" end })
  h:init()
  return h
end
do
  local small = util.deepCopy(cfg); small.max_auto_stations = 2; small.max_stations_total = 3
  local h = newHost(small)
  local r1 = h:registerStation({ station_id = "terminal_world", info = {} })
  t.check(r1.ok and r1.new, "terminal station registers without the auto path")
  local a1 = h:registerStation({ station_id = "auto_one", origin = "auto", info = {} })
  t.check(a1.ok and a1.new, "auto station registers")
  local rec
  for _, s in ipairs(h.universe.known_stations) do if s.station_id == "auto_one" then rec = s end end
  t.check(rec.origin == "auto" and h.universe.known_stations[1].origin == nil, "origin stored only on auto stations")
  t.check(rec.home_race == hcfg.default_station_info.home_race, "auto station gets default_station_info (no specialization by default)")
  local again = h:registerStation({ station_id = "auto_one", origin = "auto", info = {} })
  t.check(again.ok and not again.new and #h.universe.known_stations == 2, "auto registration is idempotent")
  local a2 = h:registerStation({ station_id = "auto_two", origin = "auto", info = {} })
  t.check(a2.ok and a2.new and #h.universe.known_stations == 3, "second auto station fits")
  local a3 = h:registerStation({ station_id = "auto_three", origin = "auto", info = {} })
  t.check(a3.ok == false and a3.reason == auto.REFUSED and a3.detail == "cap_auto_stations", "auto cap: refused with a reason")
  t.check(#h.universe.known_stations == 3 and logged("auto_three", "warn") and logged("cap_auto_stations"), "refusal is logged and nothing is stored")
  local n = #logs
  h:registerStation({ station_id = "auto_three", origin = "auto", info = {} })
  t.check(#logs == n, "the same refusal is logged once")
  local t4 = h:registerStation({ station_id = "terminal_two", info = {} })
  t.check(t4.ok and t4.new, "terminal stations are not limited by the auto cap")
  local bad_id = h:registerStation({ station_id = "bad id!", origin = "auto", info = {} })
  t.check(bad_id.ok == false and bad_id.detail == "bad_station_id", "auto station with a malformed id refused")
  -- total cap: 4 stations >= 3 -> dalsie auto odmietnute aj pod auto capom
  local tot = newHost(small)
  tot:registerStation({ station_id = "m1", info = {} }); tot:registerStation({ station_id = "m2", info = {} })
  tot:registerStation({ station_id = "m3", info = {} })
  local at = tot:registerStation({ station_id = "auto_x", origin = "auto", info = {} })
  t.check(at.ok == false and at.detail == "cap_total_stations", "total cap refuses auto stations")
  local noauto = newHost(nil)
  local rn = noauto:registerStation({ station_id = "auto_y", origin = "auto", info = {} })
  t.check(rn.ok == false and rn.detail == "auto_disabled", "host without auto config refuses auto registrations")
  -- ulozenie a reload zachova origin (strop prezije restart)
  t.check(h.universe.known_stations[2].origin == "auto", "origin survives in the universe record")
end

-- end-to-end: glue + requester + host + agent (bez enginu) ----------------------------------------
i18n.reset()
local mcfg = sb2_config.load("/configs/sb2_merchants.config")
local wprops = {}
local station_id = "CelestialWorld_1_2_3_4"
local host = newHost(cfg)
local w = newWorld({ props = wprops })
local requester = newRequester(w)
local env = {
  cfg = mcfg, hcfg = hcfg, auto = requester, now = function() return w.now end,
  get_property = function(k) return wprops[k] end,
  world_id = function() return w.info.id end,
  unit_price = function() return 20 end,
  log = function(m, level) w.logs[#w.logs + 1] = { msg = m, level = level or "info" } end,
}
local provider = glue.new(env)
local trading = { config = "/interface/windowconfig/merchant.config", buyFactor = 1.0, sellFactor = 0.2,
  items = { { item = "titaniumbar" }, { item = "liquidwater" } } }
local out = provider:decorate(trading, "npc", "merchant", 7)
t.check(out == trading, "first interaction: unmodified FU config")
t.check(#w.sent == 1 and w.sent[1].args.station_id == station_id, "first interaction requests the station for this world")
-- klient preposle sprave hostu (register), host stanicu zalozi
local reg = host:registerStation({ station_id = w.sent[1].args.station_id, info = w.sent[1].args.info, origin = "auto" })
t.check(reg.ok and reg.new, "host registers the requested station")
-- agent (stagehand) a relay hello/deliver
local aenv = { station_id = station_id, backend = storage.newMemoryBackend(), ctx = ctx, hcfg = hcfg, log = log, base_price = function() return 20 end }
local pback = aenv.backend
local hello = agent.handleHello(aenv, { protocol = hcfg.protocol_version, uid = "uid00001", day = 0 })
t.check(hello.ok and hello.has_state == false, "agent answers hello (no state yet)")
local deliver_reply
local rh = host:relayHello(hello)
t.check(rh.ok and rh.deliver == true, "host asks for a delivery to the new station")
deliver_reply = agent.handleDeliver(aenv, rh.args)
t.check(deliver_reply.ok and deliver_reply.bootstrapped, "agent bootstraps the market state")
-- stav do world property (ako agent v enginu: world property backend)
local key = storage.marketKey(station_id, "uid00001")
wprops[hcfg.agent_uid_property] = "uid00001"
wprops[key] = pback.load(key)
t.check(wprops[key] ~= nil, "market state exists in the world property store")
-- v prvom decorate zlozil cache "no_state"; po TTL sa precita novy stav
w.now = w.now + mcfg.cache_ttl_seconds + 1
local sent_before = #w.sent
local out2 = provider:decorate(trading, "npc", "merchant", 7)
t.check(#w.sent == sent_before, "no further request once the state exists")
t.check(provider.cache.state ~= nil, "later interaction: market state is loaded (economy prices path)")

-- glue: bez requestera / chyba requestera nezhodi obchodnika
do
  local env2 = { cfg = mcfg, hcfg = hcfg, now = function() return 1 end, get_property = function() return nil end,
    world_id = function() return "CelestialWorld:9" end, unit_price = function() return 1 end, log = function() end,
    auto = { consider = function() error("boom") end } }
  local logs2 = {}
  env2.log = function(m, l) logs2[#logs2 + 1] = { msg = m, level = l } end
  local p2 = glue.new(env2)
  t.check(p2:decorate(trading, "npc", "m", 7) == trading, "requester error: FU config still returned")
  p2:decorate(trading, "npc", "m", 7)
  local errs = 0
  for _, l in ipairs(logs2) do if l.level == "error" and l.msg:find("automatic station request failed", 1, true) then errs = errs + 1 end end
  t.check(errs == 1, "requester error logged once")
  -- poskodeny stav: nikdy nezakladat znova
  local env3 = util.deepCopy(env2); env3.auto = { called = 0 }
  env3.auto.consider = function(self) self.called = self.called + 1 end
  env3.log = function() end
  env3.get_property = function(k)
    if k == hcfg.agent_uid_property then return "U1D2E3F4" end
    return { schema_version = 99, station_id = "x" }
  end
  env3.cfg, env3.hcfg, env3.now, env3.unit_price, env3.world_id = mcfg, hcfg, function() return 1 end, function() return 1 end, function() return "CelestialWorld:9" end
  glue.new(env3):decorate(trading, "npc", "m", 7)
  t.check(env3.auto.called == 0, "invalid state is never re-founded by the auto path")
end

t.finish()
