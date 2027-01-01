-- mod/tests/sb2_universe_host_test.lua – universe tick (server script context) bez enginu:
-- tick raz za interval, idempotencia po restarte, catch-up cap, fail-closed pri zmazanom
-- storage (marker), host_active znacka, hooky klientov, engine glue (globaly iba v universe).
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local storage = require("sb2_storage")
local proto = require("sb2_host_protocol")
local ed = require("sb2_economy_day")

local logs = {}
local function log(m, level) logs[#logs + 1] = (level or "info") .. ": " .. m end
local function count(needle)
  local n = 0
  for _, l in ipairs(logs) do if l:find(needle, 1, true) then n = n + 1 end end
  return n
end

-- mod storage stub (JSON-like deep copy), pocita flush
local function deepCopy(v)
  if type(v) ~= "table" then return v end
  local o = {}
  for k, x in pairs(v) do o[k] = deepCopy(x) end
  return o
end
local function newApi(files)
  files = files or {}
  local api = { files = files, flushes = 0 }
  api.get = function(k) return deepCopy(files[k]) end
  api.set = function(k, v) files[k] = deepCopy(v) end
  api.keys = function() local o = {}; for k in pairs(files) do o[#o + 1] = k end; return o end
  api.flush = function() api.flushes = api.flushes + 1 end
  return api
end
local function newMarkerApi(cell)
  return { get = function() return deepCopy(cell.v) end, set = function(_, v) cell.v = deepCopy(v) end }
end

local cfg = proto.loadConfig()
local ctx = ed.buildContext({ log = log })
local day_seconds = ctx.ecfg.tick_realtime_seconds
local host_mod = require("sb2_universe_host")

local wall = 1000000
local seq = 0
local function newHost(api, marker_cell)
  local inner = storage.newModStorageBackend({ api = api, marker = host_mod.newConfigMarker(newMarkerApi(marker_cell)), log = log })
  local delta = nil
  local h = host_mod.new({ inner = inner, backend = storage.newUniverseBackend(inner), ctx = ctx, cfg = cfg, log = log,
    make_seed = function() seq = seq + 1; return "seed" .. seq end,
    make_uid = function() return "uid00001" end,
    clock = function() return wall end,
    set_update_delta = function(n) delta = n end })
  return h, inner, function() return delta end
end
local function tick(h, seconds)  -- 1 s kroky, update bez argumentu ako v enginu
  for _ = 1, seconds do wall = wall + 1; h:update() end
end

-- 1) init: novy universe, clock_source, host_active, update delta
local api, marker = newApi(), { v = nil }
local h, inner, getDelta = newHost(api, marker)
t.check(h:init() == true and h.state == "running", "init creates new universe and runs")
t.check(h.core.universe.clock_source == "universe", "clock_source = universe in state")
t.check(getDelta() == ctx.day_cfg.host_update_delta, "update delta set from config")
local active = host_mod.readHostActive(inner)
t.check(active ~= nil and active.context == "universe" and active.since == wall, "host_active written")
t.check(api.files["sb2/universe/host_active"] ~= nil, "host_active key prefixed sb2/universe/")
t.check(marker.v ~= nil and marker.v.had_state == true, "marker set in config storage after first write")
t.check(count("[SB2_UNIVERSE] running") == 1, "running logged once")

-- 2) tick raz za interval
local day0 = h.core:day()
tick(h, day_seconds - 2)
t.check(h.core:day() == day0, "no new day before the interval ends")
t.check(count("[SB2_UNIVERSE] day ") == 0, "no day log before the interval ends")
local flushes = api.flushes
tick(h, 3)
t.check(h.core:day() == day0 + 1, "one new day after the interval")
t.check(count("[SB2_UNIVERSE] day " .. (day0 + 1)) == 1, "day logged once")
t.check(api.flushes > flushes, "mod storage flushed after the day step")
tick(h, 30)
t.check(h.core:day() == day0 + 1 and count("[SB2_UNIVERSE] day ") == 1, "same day is not run twice")

-- 3) restart: stav sa nacita, ten isty den sa nespusti znova
h:uninit()
t.check(host_mod.readHostActive(inner) == nil, "host_active cleared on uninit")
logs = {}
local h2, inner2 = newHost(api, marker)
t.check(h2:init() == true, "restart loads existing universe")
t.check(h2.core:day() == day0 + 1, "restart keeps the day")
tick(h2, 120)
t.check(h2.core:day() == day0 + 1 and count("[SB2_UNIVERSE] day ") == 0, "restart does not rerun a finished day")
t.check(host_mod.readHostActive(inner2) ~= nil, "host_active back after restart")

-- 4) catch-up cap: velky skok casu posunie hodiny najviac o max_clock_step_seconds
local before = h2.core.universe.clock_seconds
wall = wall + 100000
h2:update()
local advanced = h2.core.universe.clock_seconds - before
t.check(advanced <= ctx.day_cfg.max_clock_step_seconds + 1e-9, "huge wall clock jump is clamped (advanced " .. advanced .. ")")
t.check(h2.core.universe.clock_seconds >= before, "clock never goes backwards")
local back_before = h2.core.universe.clock_seconds
wall = wall - 500
h2:update()
t.check(h2.core.universe.clock_seconds == back_before, "negative wall delta is ignored")
t.check(count("went backwards") == 1, "negative delta warned once")
wall = wall + 500
h2:update()

-- 5) hooky klientov
h2:acceptConnection(7)
h2:acceptConnection(7)
h2:acceptConnection(9)
t.check(inner2.load(host_mod.SERVER_INFO_KEY).clients == 2, "client count saved (duplicate accept ignored)")
h2:doDisconnection(7)
h2:doDisconnection(7)
t.check(inner2.load(host_mod.SERVER_INFO_KEY).clients == 1, "client count after disconnect")
t.check(count("client 9 connected") == 1 and count("client 7 disconnected") == 2, "hooks logged")

-- 6) zmazany/poskodeny storage nie je novy vesmir (marker v inom ulozisku)
logs = {}
local empty_api = newApi()
local h3 = newHost(empty_api, marker)
t.check(h3:init() == false and h3.state == "failed", "empty storage + marker had_state -> init fails")
t.check(count("P0") >= 1 and count("starbound.config") >= 1, "P0 logged with recovery hint")
local writes_before = 0
for _ in pairs(empty_api.files) do writes_before = writes_before + 1 end
tick(h3, 10)
h3:acceptConnection(1)
local writes_after = 0
for _ in pairs(empty_api.files) do writes_after = writes_after + 1 end
t.check(writes_before == 0 and writes_after == 0, "failed host writes nothing")
-- bez markera (cisty novy svet) to je legitimny novy universe
local h4 = newHost(newApi(), { v = nil })
t.check(h4:init() == true, "empty storage without marker = new universe")

-- 7) newConfigMarker: duplicitny zapis sa preskoci, chyba API bez root
local cell, sets = { v = nil }, 0
local capi = { get = function() return deepCopy(cell.v) end, set = function(_, v) sets = sets + 1; cell.v = v end }
local mk = host_mod.newConfigMarker(capi)
mk.set({ schema_version = 1, had_state = true, backend = "mod_storage" })
mk.set({ schema_version = 1, had_state = true, backend = "mod_storage" })
t.check(sets == 1 and mk.get().had_state == true, "marker skips identical writes")
mk.set(nil)
t.check(sets == 2 and mk.get() == nil, "marker can be cleared")
t.expectError(function() host_mod.newConfigMarker() end, "OpenStarbound", "config marker needs root.get/setConfiguration")

-- 8) engine glue: globaly iba v serverovom universe kontexte
t.check(rawget(_G, "init") == nil and rawget(_G, "update") == nil, "no engine globals outside universe context")
local sblog = {}
sb = { logInfo = function(m) sblog[#sblog + 1] = m end, logWarn = function(m) sblog[#sblog + 1] = m end,
  logError = function(m) sblog[#sblog + 1] = "ERR " .. m end, makeUuid = function() seq = seq + 1; return "abcdef0123456789" .. seq end }
local function sblogHas(needle)
  for _, l in ipairs(sblog) do if l:find(needle, 1, true) then return true end end
  return false
end
local function reload()
  package.loaded["sb2_universe_host"] = nil
  _G["sb2_universe_host"] = nil
  _G["init"], _G["update"], _G["uninit"], _G["acceptConnection"], _G["doDisconnection"] = nil, nil, nil, nil, nil
  return require("sb2_universe_host")
end

-- vanilla universe API (stub universe bez clientIds = klient) a root bez mod storage
universe = { playerCount = function() return 1 end }
reload()
t.check(rawget(_G, "init") == nil, "client context does not install engine hooks")
universe = { clientIds = function() return {} end }
root = {}
reload()
t.check(type(init) == "function", "server universe context installs init")
init(); init()
t.check(sblogHas("universe tick disabled"), "no mod storage -> logged")
local n = 0
for _, l in ipairs(sblog) do if l:find("universe tick disabled", 1, true) then n = n + 1 end end
t.check(n == 1, "unavailable logged only once")
update(1); update(); uninit(); acceptConnection(1); doDisconnection(1)  -- no-op, bez chyby

-- OSB root stub: volanie bindingu iba z closure (nie pcall(root.x)), ako v enginu
sblog = {}
local files, conf = {}, {}
local function engineOnly(fn) return fn end
root = {
  getModStorage = engineOnly(function(k) return deepCopy(files[k]) end),
  setModStorage = engineOnly(function(k, v) files[k] = deepCopy(v) end),
  modStorageKeys = engineOnly(function() local o = {}; for k in pairs(files) do o[#o + 1] = k end; return o end),
  flushModStorage = engineOnly(function() end),
  getConfiguration = engineOnly(function(k) return deepCopy(conf[k]) end),
  setConfiguration = engineOnly(function(k, v) conf[k] = deepCopy(v) end),
}
local update_delta = nil
script = { setUpdateDelta = function(d) update_delta = d end }
reload()
init()
t.check(sblogHas("[SB2_UNIVERSE] running"), "engine init runs on OSB stub")
t.check(update_delta == ctx.day_cfg.host_update_delta, "engine glue sets update delta")
t.check(conf["sb2_universe_marker"] ~= nil and files["sb2/universe/host_active"] ~= nil, "marker and host_active written via bindings")
acceptConnection(3)
t.check(files["sb2/universe/universe_server"].clients == 1, "engine hook stores client count")
for _ = 1, 3 do update() end  -- realny os.time: bez chyby, ziadna praca
uninit()
t.check(files["sb2/universe/host_active"] == nil, "engine uninit clears host_active")
-- po uninit/restarte s existujucim stavom a smazanym storage: P0, nie novy vesmir
files = {}
sblog = {}
init()
t.check(sblogHas("ERR [SB2_UNIVERSE] P0 init failed"), "engine: deleted storage with marker -> P0, not a new universe")
t.check(next(files) == nil, "engine: nothing written after P0")

-- 9) cakanie na migraciu: bez stavu host nic nezapisuje a po lehote vytvori novy vesmir
local agent = require("sb2_station_agent")
local util = require("sb2_util")
local UMSG = proto.UMSG
local function newAwaitHost(api2, marker2, admin)
  local inner2 = storage.newModStorageBackend({ api = api2, marker = host_mod.newConfigMarker(newMarkerApi(marker2)), log = log })
  local hh = host_mod.new({ inner = inner2, backend = storage.newUniverseBackend(inner2), ctx = ctx, cfg = cfg, log = log,
    make_seed = function() seq = seq + 1; return "seed" .. seq end, make_uid = function() return "uid00009" end,
    clock = function() return wall end, await_migration = true,
    is_admin_uuid = admin })
  return hh, inner2
end
local admin_ok = function(uuids) for _, u in pairs(uuids or {}) do if u == "uuid-host" then return true end end return false end
local sb_src
do  -- S-B zdroj: bezi hostitel nad pamatou a ma stanicu + par dni
  local mem = storage.newMemoryBackend()
  local core = require("sb2_host_core")
  sb_src = core.new({ backend = storage.newUniverseBackend(mem), ctx = ctx, cfg = cfg, log = log,
    make_seed = function() return "sbseed" end, make_uid = function() return "uidSB001" end })
  sb_src:init()
  sb_src:registerStation({ station_id = "world_sb1", info = { world_coords = { 1, 2, 3 } } })
  for _ = 1, day_seconds * 3 + 2 do sb_src:poll(1, "w1") end
end
local sb_day = sb_src:day()
t.check(sb_day >= 1, "S-B source has advanced")

local a9, m9 = newApi(), { v = nil }
logs = {}
local h9, inner9 = newAwaitHost(a9, m9, admin_ok)
t.check(h9:init() == true and h9.state == "awaiting", "no state + await_migration -> awaiting")
t.check(next(a9.files) == nil and m9.v == nil, "awaiting host writes nothing (no host_active, no marker)")
local st = h9:statusReply()
t.check(st.ok and st.context == "universe" and st.awaiting_migration == true and st.host_state == "awaiting", "status says awaiting migration")
tick(h9, 10)
t.check(h9.state == "awaiting" and next(a9.files) == nil, "ticks wait during the grace period")
t.check(h9:handleMessage(UMSG.register, { station_id = "x" }).reason == "host_awaiting", "register while awaiting says why")

-- migracia: iba admin, iba raz
local offer = { uuids = { "uuid-guest" }, decision = "state", universe = util.deepCopy(sb_src.universe), faction = util.deepCopy(sb_src.faction) }
local r = h9:handleMessage(UMSG.migrate, offer)
t.check(r.ok == false and r.reason == "not_admin" and h9.state == "awaiting" and next(a9.files) == nil, "non-admin sender refused, nothing written")
t.check(h9:handleMessage(UMSG.migrate, { decision = "bogus" }).reason == "bad_request", "bad decision refused")
offer.uuids = { "uuid-x", "uuid-host" }
r = h9:handleMessage(UMSG.migrate, offer)
t.check(r.ok and r.migrated == true and h9.state == "running" and h9.core:day() == sb_day, "admin migration adopts S-B state")
t.check(h9.core.universe.universe_id == "uidSB001" and h9.core.universe.clock_source == "universe", "uid kept, clock_source = universe")
t.check(inner9.load("sb2_economy_global_bak_from_player") ~= nil and a9.files["sb2/universe/sb2_economy_global_bak_from_player"] ~= nil,
  "_bak_from_player backup in mod storage")
t.check(host_mod.readHostActive(inner9) ~= nil and m9.v ~= nil and m9.v.had_state, "host_active and marker written after migration")
t.check(h9.core.universe.backend == "mod_storage", "state records backend mod_storage")
local again = h9:handleMessage(UMSG.migrate, offer)
t.check(again.ok and again.migrated == false and again.reason == "has_state", "second offer is not applied (never overwrites)")
local day_after = h9.core:day()
offer.universe.economy_last_day = 99
h9:handleMessage(UMSG.migrate, offer)
t.check(h9.core:day() == day_after, "state in mod storage is not overwritten")

-- decision none -> novy vesmir
local a10, m10 = newApi(), { v = nil }
local h10 = newAwaitHost(a10, m10, admin_ok)
h10:init()
r = h10:handleMessage(UMSG.migrate, { uuids = { "uuid-host" }, decision = "none" })
t.check(r.ok and r.migrated == false and h10.state == "running" and h10.core.universe.universe_id == "uid00009", "decision none creates a new universe")

-- bez is_admin_uuid sa migracia odmieta
local h11 = newAwaitHost(newApi(), { v = nil }, nil)
h11:init()
t.check(h11:handleMessage(UMSG.migrate, { uuids = { "uuid-host" }, decision = "none" }).reason == "not_admin", "no admin check available -> refused")

-- po lehote novy vesmir, S-B stav sa nepouzije
logs = {}
local a12, m12 = newApi(), { v = nil }
local h12 = newAwaitHost(a12, m12, admin_ok)
h12:init()
tick(h12, cfg.migration_grace_seconds + 2)
t.check(h12.state == "running" and count("no migration decision in time") == 1, "grace expiry creates a new universe and warns")
tick(h12, 5)
t.check(h12.state == "running", "host keeps running after the grace expiry")

-- zlyhana migracia (poskodeny stav): host P0, nic dalsie
local a13, m13 = newApi(), { v = nil }
local h13 = newAwaitHost(a13, m13, admin_ok)
h13:init()
r = h13:handleMessage(UMSG.migrate, { uuids = { "uuid-host" }, decision = "state", universe = { schema_version = 99 }, faction = {} })
t.check(r.ok == false and r.reason == "migration_failed" and h13.state == "failed", "invalid S-B state -> P0, host stops")
t.check(next(a13.files) == nil, "nothing written for invalid S-B state")
t.check(h13:handleMessage(UMSG.status).host_state == "failed", "status reports the failed host (player host must not start S-B)")

-- 10) správy: status, register, factions, relay
local a14, m14 = newApi(), { v = nil }
local h14, inner14 = newHost(a14, m14)
h14:init()
local sr = h14:handleMessage(UMSG.status)
t.check(sr.ok and sr.context == "universe" and sr.host_state == "running" and sr.uid == "uid00001" and sr.awaiting_migration == false
  and sr.backend == "mod_storage" and sr.since == h14.host_since and sr.day == h14.core:day(), "status reply fields")
local fl = a14.flushes
local rg = h14:handleMessage(UMSG.register, { station_id = "world_msg1", info = { world_coords = { 1, 2, 3 } } })
t.check(rg.ok and rg.new and a14.flushes > fl, "register through the message, flushed to disk")
t.check(h14:handleMessage(UMSG.register, { station_id = "world_msg1" }).new == false, "register is idempotent")
local fv = h14:handleMessage(UMSG.factions)
t.check(fv.ok and #fv.stations == 1 and fv.state ~= nil, "factions view through the message")
local mw = { props = storage.newMemoryBackend() }
mw.env = { station_id = "world_msg1", backend = mw.props, ctx = ctx, hcfg = cfg, log = log, base_price = function() return 20 end }
local hello = agent.handleHello(mw.env, { protocol = 1, uid = sr.uid, day = sr.day })
local rh = h14:handleMessage(UMSG.relayHello, { reply = hello })
t.check(rh.ok and rh.deliver, "relayHello through the message")
fl = a14.flushes
local rc = h14:handleMessage(UMSG.relayCommit, { station_id = "world_msg1", delivery_id = rh.args.delivery.delivery_id,
  reply = agent.handleDeliver(mw.env, rh.args) })
t.check(rc.ok and rc.committed and a14.flushes > fl, "relayCommit through the message, flushed to disk")
t.check(h14:handleMessage("sb2.universe.nope").reason == "unknown_message", "unknown message answered, not thrown")
logs = {}
h14.core.factionsView = function() error("boom") end
local bad_reply = h14:handleMessage(UMSG.factions)
t.check(bad_reply.ok == false and count("boom") >= 1, "handler error becomes { ok = false }, logged")

-- 11) engine glue: handlery sprav, migracia cez admin API, status pri zlyhanom setupe
local handlers = {}
message = { setHandler = function(name, fn) handlers[name] = fn end }
universe = { clientIds = function() return { 1, 2 } end, isAdmin = function(id) return id == 1 end,
  uuidForClient = function(id) return id == 1 and "uuid-host" or "uuid-guest" end }
files, conf, sblog = {}, {}, {}
reload()
init()
local all_registered = true
for _, name in pairs(UMSG) do if type(handlers[name]) ~= "function" then all_registered = false end end
t.check(all_registered, "engine init registers a handler for every universe message")
local gst = handlers[UMSG.status]("sb2.universe.status", false)
t.check(gst.ok and gst.host_state == "awaiting" and gst.awaiting_migration == true, "engine: empty storage + admin API -> awaiting migration")
t.check(next(files) == nil, "engine: awaiting writes nothing")
local gm = handlers[UMSG.migrate](UMSG.migrate, false, { uuids = { "uuid-guest" }, decision = "none" })
t.check(gm.ok == false and gm.reason == "not_admin", "engine: non-admin uuid refused")
gm = handlers[UMSG.migrate](UMSG.migrate, false, { uuids = { "x", "uuid-host" }, decision = "none" })
t.check(gm.ok and files["sb2/universe/host_active"] ~= nil, "engine: admin uuid accepted, universe running")
t.check(handlers[UMSG.status](UMSG.status, false).host_state == "running", "engine: status running after the decision")
uninit()

-- bez admin API (napr. starsi engine): ziadne cakanie, novy vesmir hned
files, conf, sblog = {}, {}, {}
universe = { clientIds = function() return {} end }
reload()
init()
t.check(files["sb2/universe/host_active"] ~= nil, "engine: without admin API the universe starts immediately")
uninit()

-- zlyhany setup: status odpovie "failed", aby player host nespustil druhu ekonomiku
files, conf, sblog = {}, {}, {}
local orig_load = proto.loadConfig
proto.loadConfig = function() error("config boom") end
universe = { clientIds = function() return {} end }
handlers = {}
reload()
init()
proto.loadConfig = orig_load
local fs = handlers[UMSG.status](UMSG.status, false)
t.check(fs.ok and fs.context == "universe" and fs.host_state == "failed", "engine: failed setup still answers status as failed")
t.check(handlers[UMSG.register](UMSG.register, false, {}).reason == "host_failed", "engine: other messages answer host_failed")
t.check(sblogHas("ERR [SB2_UNIVERSE] P0 setup failed"), "engine: setup failure logged as P0")

-- Vstupny skript: na OpenStarbound `universe` a `sb` chybaju pocas nacitania chunku,
-- sb2_universe_main.lua musi aj tak nainstalovat hooky (in-game bug 2026-12-13).
t.check(type(sb2_universe_host.engineHooks) == "table" and type(sb2_universe_host.engineHooks.init) == "function",
  "engine hooks are exposed for the entry script")
do
  local saved_universe = universe
  universe = nil
  _G["init"], _G["update"], _G["uninit"], _G["acceptConnection"], _G["doDisconnection"] = nil, nil, nil, nil, nil
  local main = io.open("mod/scripts/sb2_universe_main.lua") and "mod/scripts/sb2_universe_main.lua" or "../mod/scripts/sb2_universe_main.lua"
  local chunk = assert(loadfile(main))
  local real_require = require
  require = function(name) if name == "/scripts/sb2_universe_host.lua" then return sb2_universe_host end return real_require(name) end
  chunk()
  require = real_require
  t.check(type(rawget(_G, "init")) == "function" and type(rawget(_G, "update")) == "function"
    and type(rawget(_G, "acceptConnection")) == "function", "entry script installs hooks without universe at load time")
  _G["init"], _G["update"], _G["uninit"], _G["acceptConnection"], _G["doDisconnection"] = nil, nil, nil, nil, nil
  universe = saved_universe
end

-- review 2: dennik ma vlastny marker (nezavisly kluc), takze poskodeny subor historie = P0, nie ticha nova historia
do
  local cells = {}
  local mapi = { get = function(k) return cells[k] end, set = function(k, v) cells[k] = v end }
  local hm = host_mod.newConfigMarker(mapi, host_mod.HISTORY_MARKER_CONFIG_KEY)
  hm.set({ schema_version = 1, had_state = true, backend = "mod_storage" })
  t.check(cells["sb2_history_marker"] ~= nil and cells[host_mod.MARKER_CONFIG_KEY] == nil, "history marker has its own key")
  local data = {}
  local api = { get = function(k) return data[k] end, set = function(k, v) data[k] = v end, keys = function() return {} end }
  local hb = storage.newModStorageBackend({ api = api, marker = hm, log = function() end, allow_client = true })
  t.expectError(function() hb.load("sb2_event_log") end, "P0", "empty history storage with a marker fails closed")
end

-- save order: reputation before contracts (contract state carries `rep_done`; a crash in between must not lose reputation)
do
  local api5, marker5 = newApi(), { v = nil }
  local h5 = newHost(api5, marker5)
  h5:init()
  local order = {}
  local function stub(name)
    return { save = function() order[#order + 1] = name return true end }
  end
  h5.bounty, h5.contracts, h5.reputation = stub("bounty"), stub("contracts"), stub("reputation")
  h5.mirror = nil
  local function ordered(what)
    t.check(table.concat(order, ",") == "bounty,reputation,contracts", what .. ": " .. table.concat(order, ","))
    order = {}
  end
  h5:advanceDayChecked()
  ordered("advance day saves reputation before contracts")
  tick(h5, 1)
  ordered("update saves reputation before contracts")
  h5:uninit()
  ordered("uninit saves reputation before contracts")
end

-- almanach (docs/galactic-almanac.md): sprava, job v update, rev po zmene, diag riadok
do
  local api_a, marker_a = newApi(), { v = nil }
  local ha = newHost(api_a, marker_a)
  t.check(ha:init() == true and ha.almanac ~= nil, "almanac service created")
  ha:handleMessage(proto.UMSG.register, { station_id = "alm_a", info = { home_race = "apex", world_coords = { 0, 0, 0 } } })
  local args = { v = 1, station_id = "alm_a" }
  tick(ha, 10)
  local r = ha:handleMessage(proto.UMSG.almanac, args)
  -- vypocet je rezany podla CPU casu (sb2_budget): pri pomalsom behu potrebuje viac tickov
  local waited = 0
  while r.ok ~= true and r.reason == "computing" and waited < 500 do
    tick(ha, 1); waited = waited + 1
    r = ha:handleMessage(proto.UMSG.almanac, args)
  end
  t.check(r.ok == true and r.station_id == "alm_a", "almanac reply for a registered station (" .. tostring(r.reason) .. ")")
  local rev = ha.almanac.rev
  ha:handleMessage(proto.UMSG.register, { station_id = "alm_b", info = { home_race = "floran", world_coords = { 1, 0, 0 } } })
  t.check(ha.almanac.rev == rev + 1, "a new station marks the forecast stale")
  t.check(ha:handleMessage(proto.UMSG.almanac, args).stale == true, "stale reply until recomputed")
  local status = ha:diag({ sub = "status", lang = "en" })
  t.check(status:find("forecast: copy", 1, true) ~= nil, "/sb2 status has the almanac line")
end

t.finish()
