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

t.finish()
