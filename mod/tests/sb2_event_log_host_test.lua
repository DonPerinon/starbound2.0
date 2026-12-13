-- mod/tests/sb2_event_log_host_test.lua – Event Log v universe hoste: spravy sb2.universe.eventLog / eventLogReset,
-- registracia stanice, restart, vypadok denniku nezastavi ekonomiku, mirror kluce. docs/event-log.md 4, 6.
package.path = "./mod/scripts/?.lua;./mod_history/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local storage = require("sb2_storage")
local proto = require("sb2_host_protocol")
local ed = require("sb2_economy_day")
local elog = require("sb2_event_log")
local emit = require("sb2_event_emit")
local host_mod = require("sb2_universe_host")

local logs = {}
local function log(m, level) logs[#logs + 1] = (level or "info") .. ": " .. m end
local function count(needle)
  local n = 0
  for _, l in ipairs(logs) do if l:find(needle, 1, true) then n = n + 1 end end
  return n
end
local function deepCopy(v)
  if type(v) ~= "table" then return v end
  local o = {}
  for k, x in pairs(v) do o[k] = deepCopy(x) end
  return o
end
local function newApi(files)
  files = files or {}
  local api = { files = files }
  api.get = function(k) return deepCopy(files[k]) end
  api.set = function(k, v) files[k] = deepCopy(v) end
  api.keys = function() local o = {}; for k in pairs(files) do o[#o + 1] = k end; return o end
  api.flush = function() api.flushes = (api.flushes or 0) + 1 end
  return api
end

local cfg = proto.loadConfig()
local ctx = ed.buildContext({ log = log })
local M = proto.UMSG
local wall = 2000000
local seq = 0
local main_api, hist_api = newApi(), newApi()

local function newHost(make_events_fails)
  local inner = storage.newModStorageBackend({ api = main_api, marker = false, log = log })
  local ecfg = elog.loadConfig()
  local h = host_mod.new({ inner = inner, backend = storage.newUniverseBackend(inner), ctx = ctx, cfg = cfg, log = log,
    make_seed = function() seq = seq + 1; return "seed" .. seq end, make_uid = function() return "uid00001" end,
    clock = function() return wall end,
    is_admin_uuid = function(uuids) return type(uuids) == "table" and uuids[1] == "admin-uuid" end,
    make_events = function(uid)
      if make_events_fails then error("cannot open history") end
      local backend = storage.newModStorageBackend({ api = hist_api, marker = false, log = log })
      local l = elog.new({ backend = backend, types = elog.loadTypes(), cfg = ecfg, limits = ecfg.own, mode = "own", log = log })
      l:open(uid)
      return emit.new({ log = l, cfg = ecfg, factions = ctx.factions, tfcfg = ctx.tfcfg, food_category = "food" })
    end })
  return h
end
local function tick(h, seconds) for _ = 1, seconds do wall = wall + 1; h:update() end end

local h = newHost()
t.check(h:init() == true and h.events ~= nil, "host starts with the event log attached")
t.check(h.core.ctx.event_sink ~= nil, "economy day sink is wired")
local r = h:handleMessage(M.eventLog, {})
t.check(r.ok == true and r.disabled == false and r.total == 0 and #r.records == 0, "empty log answers ok, not disabled")
local reg = h:handleMessage(M.register, { station_id = "st_alpha", info = { home_race = "human", world_coords = { 1, 1, 1 } } })
t.check(reg.ok == true and reg.new == true, "station registered through the host message")
r = h:handleMessage(M.eventLog, {})
t.check(r.total == 1 and r.records[1].t == "station.registered" and r.records[1].p.station == "st_alpha"
  and r.records[1].n == 1 and type(r.records[1].d) == "number", "station.registered record is readable through the message")
h:handleMessage(M.register, { station_id = "st_alpha", info = {} })
t.check(h:handleMessage(M.eventLog, {}).total == 1, "re-registering does not log twice")
h:handleMessage(M.register, { station_id = "st_beta", info = { home_race = "apex", world_coords = { 2, 1, 1 } } })
t.check(h:handleMessage(M.eventLog, { since = 2, before = 3, limit = 1 }).records[1].n == 2, "single record fetch {since = n, before = n + 1}")
local pg = h:handleMessage(M.eventLog, { before = 2, limit = 5 })
t.check(#pg.records == 1 and pg.records[1].n == 1, "paging with before")
t.check(h:handleMessage(M.eventLog, { prefix = "market." }).total == 2 and #h:handleMessage(M.eventLog, { prefix = "market." }).records == 0,
  "prefix filter")
for _, bad in ipairs({ { since = "x" }, { limit = -1 }, { prefix = 5 }, { before = 1.5 } }) do
  local e = h:handleMessage(M.eventLog, bad)
  t.check(e.ok == false and e.error == "event.error.bad_request", "bad args are refused with an i18n key")
end
t.check(hist_api.files["sb2/universe/sb2_event_log"] ~= nil, "log is stored in the history storage")
t.check(main_api.files["sb2/universe/sb2_event_log"] == nil, "log is not stored in the main storage")

-- denny krok: dojde k dennym udalostiam, flush, restart
local day0 = h.core:day()
tick(h, ctx.ecfg.tick_realtime_seconds + 2)
t.check(h.core:day() > day0, "a day passed")
local n_before = h:handleMessage(M.eventLog, {}).total
h:uninit()
local h2 = newHost()
t.check(h2:init() == true, "restart")
local after = h2:handleMessage(M.eventLog, {})
t.check(after.total == n_before and after.records[#after.records].n == 1, "log is loaded after restart, nothing duplicated")
t.check(h2.events.log:append({ t = "system.catchup_skipped", d = 1, p = { from_day = 1, to_day = 2 } }) == n_before + 1,
  "n continues after restart")

-- reset: iba admin
local deny = h2:handleMessage(M.eventLogReset, { uuids = { "someone" } })
t.check(deny.ok == false and deny.error == "event.error.not_admin", "non-admin cannot reset")
t.check(h2:handleMessage(M.eventLog, {}).total == n_before + 1, "denied reset keeps the log")
local ok = h2:handleMessage(M.eventLogReset, { uuids = { "admin-uuid" } })
t.check(ok.ok == true and ok.backed_up >= 2 and h2:handleMessage(M.eventLog, {}).total == 0, "admin reset backs up and empties the log")
local has_bak = false
for k in pairs(hist_api.files) do if k:find("sb2_event_log_bak_", 1, true) then has_bak = true end end
t.check(has_bak, "backup keys exist in the history storage")

-- boss report: dedupe, system z celestial suradnic, sub, restart
local report = { v = 1, report_id = "boss:world1:1", boss_id = "bonedragon", outcome = "defeated",
  event = { t = "boss.defeated", s = 2, p = { boss = "bonedragon", level = 6, context = "summon", players = 2 },
    sub = { "pl:Rasto", "pl:Miro" } } }
local br = h2:handleMessage(M.bossReport, { report = report, system = { 4, 5, 6 } })
t.check(br.ok == true and br.accepted == true and br.n ~= nil, "boss report is logged")
local bl = h2:handleMessage(M.eventLog, { prefix = "boss." })
t.check(#bl.records == 1 and bl.records[1].t == "boss.defeated" and bl.records[1].p.system == "system_4_5_6"
  and bl.records[1].p.boss == "bonedragon" and bl.records[1].s == 2, "boss.defeated record carries the system key")
t.check(bl.records[1].sub[1] == "sys:system_4_5_6" and bl.records[1].sub[2] == "pl:Rasto", "subjects: system and players")
local dup = h2:handleMessage(M.bossReport, { report = report, system = { 4, 5, 6 } })
t.check(dup.ok == true and dup.duplicate == true and #h2:handleMessage(M.eventLog, { prefix = "boss." }).records == 1,
  "same report_id is not logged twice")
h2:uninit()
local h2b = newHost()
h2b:init()
t.check(h2b:handleMessage(M.bossReport, { report = report }).duplicate == true, "dedupe survives a restart")
local nosys = { v = 1, report_id = "boss:world1:2", event = { t = "boss.defeated", p = { boss = "x", level = 1, context = "raid", players = 1 } } }
h2b:handleMessage(M.bossReport, { report = nosys })
t.check(h2b:handleMessage(M.eventLog, { prefix = "boss.", limit = 1 }).records[1].p.system == "?", "no coords: system is ?")
t.check(h2b:handleMessage(M.bossReport, { report = { report_id = "x", event = { t = "faction.peace", p = {} } } }).error
  == "event.error.bad_request", "only boss.defeated is accepted from reports")
t.check(h2b:handleMessage(M.bossReport, { report = "nope" }).error == "event.error.bad_request", "malformed report refused")
h2b:uninit()
h2 = newHost()
h2:init()

-- vypadok denniku pri starte nezastavi ekonomiku
logs = {}
local h3 = newHost(true)
t.check(h3:init() == true and h3.state == "running" and h3.events == nil, "failing log setup does not stop the host")
t.check(count("event log disabled, setup failed") == 1, "failure is logged as error")
local d3 = h3.core:day()
tick(h3, ctx.ecfg.tick_realtime_seconds + 2)
t.check(h3.core:day() > d3, "economy keeps ticking without the log")
local r3 = h3:handleMessage(M.eventLog, {})
t.check(r3.ok == true and r3.disabled == true and #r3.records == 0, "no log: reply says disabled")
t.check(h3:handleMessage(M.eventLogReset, { uuids = { "admin-uuid" } }).ok == false, "no log: reset is refused")
t.finish()
