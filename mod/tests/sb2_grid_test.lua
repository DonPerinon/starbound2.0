-- mod/tests/sb2_grid_test.lua – monitor elektrickej siete: detekcia enginu, model a texty panelu, tracker a limiter
-- udalosti grid.*, universe handler sb2.universe.gridReport a server skript objektu so stubom enginu.
package.path = "./mod/scripts/?.lua;./mod_history/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local storage = require("sb2_storage")
local proto = require("sb2_host_protocol")
local ed = require("sb2_economy_day")
local elog = require("sb2_event_log")
local emit = require("sb2_event_emit")
local host_mod = require("sb2_universe_host")
local config = require("sb2_config")
local view = require("sb2_grid_view")
local ev = require("sb2_grid_events")
local i18n = require("sb2_i18n")

local logs = {}
local function log(m, level) logs[#logs + 1] = (level or "info") .. ": " .. m end

-- 1) detekcia enginu
local function status(shim, api, av) local ok, key = view.featureStatus(shim, api, av); return ok, key end
t.check(status({ mode = "shim" }, true, true) == true, "shim + api + available = online")
for reason, key in pairs({ engine_without_sha256 = "grid.off.engine_without_sha256",
  fu_fupower_changed = "grid.off.fu_fupower_changed", fupower_missing = "grid.off.fupower_missing",
  whatever = "grid.off.unknown" }) do
  local ok, k = status({ mode = "fu", reason = reason }, true, true)
  t.check(ok == false and k == key, "shim fu mode reason " .. reason)
end
t.check(select(2, status({ mode = "shim" }, false, false)) == "grid.off.no_engine", "no powerGrid table")
t.check(select(2, status(nil, true, true)) == "grid.off.no_shim", "no status asset")
t.check(select(2, status({ mode = "shim" }, true, false)) == "grid.off.disabled", "disabled in config")

-- 2) model a texty
local info = { state = "brownout", supply = 420, demand = 520, deficit = 100.4, batteryStored = 500,
  batteryCapacity = 1000, batteryRunwaySeconds = 3900, generators = { {} }, batteries = { {} },
  consumers = {
    { entityId = 3, object = "isn_radiostationnew", class = "comfort", order = 0, demand = 100, powered = false, missing = 100, shedAfterDeficit = 0 },
    { entityId = 2, object = "centrifuge", class = "production", order = -1, demand = 24, powered = true, shedAfterDeficit = 100 },
    { entityId = 1, object = "idle", class = "life", order = 0, demand = 0, powered = true, shedAfterDeficit = 124 } },
  events = { { time = 100, state = "on_battery", deficit = 0, shed = 0 }, { time = 160, state = "brownout", deficit = 100, shed = 1 } },
  fuel = { uraniumrod = 2, coalore = 40 }, classes = { "life", "defense", "production", "farming", "comfort" } }
local m = view.model(info)
t.check(m.connected and #m.rows == 3 and m.rows[1].id == 3 and m.rows[3].id == 1, "engine switch-off order is kept")
t.check(m.events[1].state == "brownout" and m.events[1].age == 0 and m.events[2].age == 60, "events newest first with age")
t.check(m.fuel[1].item == "coalore" and m.fuel[2].item == "uraniumrod", "fuel sorted by item")
t.check(m.reason[1] == "grid.reason.brownout" and m.reason[2] == 1, "brownout reason counts shed machines")
t.check(view.model(nil).connected == false, "no network info = not connected")
t.check(view.model({ state = "ok", consumers = {}, others = { {} } }).reason[1] == "grid.reason.unconnected",
  "monitor alone is not connected")
t.check(view.model({ state = "blackout", supply = 0, batteryStored = 0, consumers = { { entityId = 1, powered = false } } })
  .reason[1] == "grid.reason.blackout_empty", "blackout with empty batteries")
t.check(view.model({ state = "blackout", supply = 5, deficit = 9, generators = { {} } }).reason[1]
  == "grid.reason.blackout_short", "blackout with too little supply")
for _, lang in ipairs({ "en", "sk", "cs" }) do
  i18n.load(lang)
  local ok, out = pcall(view.render, m, i18n.t, function(n) return n end)
  t.check(ok and #out.rows == 3 and #out.events == 2 and out.battery:find("50", 1, true) ~= nil
    and out.rows[1].note:find("100", 1, true) ~= nil and not out.reason:find("grid.", 1, true)
    and not out.rows[2].class:find("grid.", 1, true), lang .. " render: " .. tostring(ok and out.reason or out))
  local strings = config.load("/configs/lang/" .. lang .. ".config").strings
  local missing = {}
  for _, k in ipairs({ "grid.state.ok", "grid.state.on_battery", "grid.state.brownout", "grid.state.blackout",
    "grid.state.partial", "grid.state.unconnected", "grid.off.no_engine", "grid.off.engine_without_sha256",
    "grid.off.fu_fupower_changed", "grid.off.fupower_missing", "grid.off.no_shim", "grid.off.disabled",
    "grid.off.unknown", "grid.cause.no_supply", "grid.cause.shortfall", "grid.error.class", "grid.error.order",
    "grid.error.gone", "grid.error.internal", "eventlog.group.grid" }) do
    if strings[k] == nil then missing[#missing + 1] = k end
  end
  t.check(#missing == 0, lang .. " has all dynamic keys " .. table.concat(missing, ", "))
end
-- pane ma tlacidlo pre kazdu triedu configu siete
local pane_cfg = SB2_TEST_CONFIGS["/objects/sb2_grid_monitor/sb2_grid_monitor_pane.config"]
local grid_cfg = config.load("/configs/sb2_grid.config")
t.check(table.concat(pane_cfg.sb2.classes, ",") == table.concat(grid_cfg.classes, ","), "pane class buttons match sb2_grid.config")
t.check(view.checkSetClass(m, 2, "life", 0) == true, "setClass allowed for a consumer of this network")
t.check(select(2, view.checkSetClass(m, 2, "boss", 0)) == "grid.error.class", "unknown class refused")
t.check(select(2, view.checkSetClass(m, 2, "life", 0.5)) == "grid.error.order", "fractional order refused")
t.check(select(2, view.checkSetClass(m, 99, "life", 0)) == "grid.error.gone", "foreign entity refused")

-- 3) tracker
local cfg_ev = ev.loadConfig()
t.expectError(function() ev.validateConfig({ schema_version = 2 }) end, "schema_version", "config schema checked")
local tr = {}
local function step(state, now) return ev.step(tr, cfg_ev, state, now) end
local flicker = false
for i = 0, 600, 5 do
  if step((i % 10 == 0) and "brownout" or "ok", i) ~= nil then flicker = true end
end
t.check(not flicker, "a flickering network reports nothing")
tr = {}
t.check(step("brownout", 0) == nil and step("brownout", 29) == nil and step("brownout", 30) == "brownout"
  and step("brownout", 90) == nil, "sustained brownout reports once")
t.check(step("blackout", 100) == nil and step("blackout", 160) == "blackout" and step("blackout", 500) == nil,
  "brownout escalates to one blackout")
t.check(step("partial", 600) == nil and step("ok", 610) == nil, "partial reports nothing")
local kind, minutes = step("on_battery", 640)
t.check(kind == "restored" and minutes == 9, "restored after a blackout with its length: " .. tostring(minutes))
t.check(step("ok", 700) == nil, "restored only once")
tr = {}
step("brownout", 0); step("brownout", 30)
t.check(step("ok", 40) == nil and step("ok", 100) == nil and tr.incident == nil, "end of a brownout is silent")

-- 4) validacia a limiter
local function rep(kind_, over)
  local r = { v = 1, kind = kind_, world_id = "CelestialWorld:1:-2:3:4", at = 1000, deficit_w = 40.6, shed = 2,
    cause = "no_supply", minutes = 3 }
  for k, v in pairs(over or {}) do r[k] = v end
  return r
end
t.check(ev.check(rep("blackout")) and ev.check(rep("brownout")) and ev.check(rep("restored")), "valid reports")
t.check(ev.check(rep("blackout", { at = 3e9 })), "large universe time accepted")
t.check(not ev.check("x") and not ev.check(rep("melt")) and not ev.check(rep("blackout", { cause = "x" }))
  and not ev.check(rep("brownout", { deficit_w = -1 })) and not ev.check(rep("restored", { minutes = 0 / 0 }))
  and not ev.check(rep("blackout", { world_id = string.rep("a", 200) })), "malformed reports refused")
local lim = ev.newLimiter(cfg_ev)
t.check(lim:allow(rep("brownout"), 1) and not lim:allow(rep("brownout", { at = 9000 }), 1)
  and lim:allow(rep("brownout", { at = 9000 }), 2), "one brownout per day and world")
local at, allowed = 0, 0
for i = 1, 10 do
  at = at + cfg_ev.min_gap_s + 1
  if lim:allow(rep("blackout", { at = at }), 3) then allowed = allowed + 1 end
end
t.check(allowed == cfg_ev.blackouts_per_day, "blackouts per day capped")
t.check(lim:allow(rep("blackout", { at = at + 1000 }), 4), "new day resets the cap")
t.check(lim:allow(rep("restored"), 4) and not lim:allow(rep("restored"), 4), "one restored per blackout")
local lim2 = ev.newLimiter(cfg_ev)
t.check(lim2:allow(rep("blackout"), 1) and not lim2:allow(rep("blackout", { at = 1005 }), 1),
  "second monitor of the same base is dropped")

-- 5) universe strana
local function deepCopy(v)
  if type(v) ~= "table" then return v end
  local o = {}
  for k, x in pairs(v) do o[k] = deepCopy(x) end
  return o
end
local function newApi() local files = {}
  local api = { files = files }
  api.get = function(k) return deepCopy(files[k]) end
  api.set = function(k, v) files[k] = deepCopy(v) end
  api.keys = function() local o = {}; for k in pairs(files) do o[#o + 1] = k end; return o end
  api.flush = function() end
  return api end
local main_api, hist_api = newApi(), newApi()
local cfg = proto.loadConfig()
local ctx = ed.buildContext({ log = log })
local function newHost()
  local inner = storage.newModStorageBackend({ api = main_api, marker = false, log = log })
  local ecfg = elog.loadConfig()
  return host_mod.new({ inner = inner, backend = storage.newUniverseBackend(inner), ctx = ctx, cfg = cfg, log = log,
    make_seed = function() return "seed1" end, make_uid = function() return "uid00001" end, clock = function() return 2000000 end,
    make_events = function(uid)
      local backend = storage.newModStorageBackend({ api = hist_api, marker = false, log = log })
      local l = elog.new({ backend = backend, types = elog.loadTypes(), cfg = ecfg, limits = ecfg.own, mode = "own", log = log })
      l:open(uid)
      return emit.new({ log = l, cfg = ecfg, factions = ctx.factions, tfcfg = ctx.tfcfg, food_category = "food" })
    end })
end
local h = newHost()
h:init()
local M = proto.UMSG
local function grid() return h:handleMessage(M.eventLog, { prefix = "grid." }) end
local r = h:handleMessage(M.gridReport, rep("blackout"))
t.check(r.ok and r.accepted and r.n ~= nil, "blackout is logged")
local rec = grid().records[1]
t.check(rec.t == "grid.blackout" and rec.s == 2 and rec.p.deficit_w == 41 and rec.p.cause == "no_supply"
  and rec.p.system == "system_1_-2_3" and rec.sub[1] == "sys:system_1_-2_3", "blackout record")
local r2 = h:handleMessage(M.gridReport, rep("restored", { at = 1500 }))
local back = grid().records[1]
t.check(r2.accepted and back.t == "grid.restored" and back.p.minutes == 3 and back.c and back.c[1] == r.n,
  "restored points at the blackout")
t.check(h:handleMessage(M.gridReport, rep("blackout", { at = 1100 })).accepted == false, "rate limited on the host")
local ship = h:handleMessage(M.gridReport, rep("brownout", { world_id = "ClientShipWorld:abc" }))
t.check(ship.accepted and grid().records[1].p.system == "?" and grid().records[1].p.shed_count == 2, "ship base")
t.check(h:handleMessage(M.gridReport, { v = 2 }).error == "event.error.bad_request", "bad payload refused")

-- 6) server skript objektu so stubom enginu
local handlers, sent, registered, classes_set = {}, {}, nil, nil
local net_state, now, grid_info = "ok", 0, info
local real_require = require
_G.require = function(path)
  local name = tostring(path):match("^/scripts/([%w_]+)%.lua$")
  if name then return real_require(name) end
  return real_require(path)
end
sb = { logInfo = function() end, logWarn = function() end, logError = function(x) log(x, "error") end }
root = { assetJson = function() return { mode = "shim" } end }
object = { setInteractive = function() end }
_G.storage = {}
message = { setHandler = function(n, fn) handlers[n] = fn end }
world = { time = function() return now end, id = function() return "CelestialWorld:1:2:3:4" end }
universe = { sendOwnUniverseMessage = function(n, p) sent[#sent + 1] = { name = n, p = p } end }
powerGrid = { available = function() return true end, register = function(c) registered = c; return true end,
  networkInfo = function() return grid_info end, networkState = function() return net_state end,
  setClass = function(id, class, order) classes_set = { id, class, order }; return true end }
package.loaded.sb2_fu_check = { assertPresent = function() end }
sb2_fu_check = package.loaded.sb2_fu_check
dofile("mod/objects/sb2_grid_monitor/sb2_grid_monitor.lua")
init()
t.check(registered and registered.type == "probe", "monitor registers as a probe")
local got = handlers["sb2_grid.getInfo"]("sb2_grid.getInfo", false)
t.check(got.ok and #got.model.rows == 3, "getInfo returns the model")
t.check(handlers["sb2_grid.setClass"]("sb2_grid.setClass", false, 2, "life", 0).ok and classes_set[2] == "life",
  "setClass reaches the engine")
t.check(handlers["sb2_grid.setClass"]("sb2_grid.setClass", false, 2, "nope", 0).reason == "grid.error.class",
  "bad class refused by the server")
net_state = "blackout"; grid_info = { state = "blackout", supply = 0, consumers = { { entityId = 1, demand = 50, powered = false } } }
for i = 0, 70 do now = i; update(1) end
t.check(#sent == 1 and sent[1].name == M.gridReport and sent[1].p.kind == "blackout" and sent[1].p.deficit_w == 50
  and sent[1].p.cause == "no_supply" and ev.check(sent[1].p), "one blackout report from the object")
init()
for i = 71, 90 do now = i; update(1) end
t.check(#sent == 1, "reload does not report the open incident again")
net_state = "ok"; grid_info = info
for i = 100, 140 do now = i; update(1) end
t.check(#sent == 2 and sent[2].p.kind == "restored" and ev.check(sent[2].p), "restored report")
-- engine bez siete
powerGrid = nil
init()
local off = handlers["sb2_grid.getInfo"]("sb2_grid.getInfo", false)
t.check(off.ok == false and off.reason == "grid.off.no_engine", "upstream engine: clear reason, no error")
update(1)

-- 7) pane skript so stubom widgetov (odhali chyby behu, nie vzhlad)
local texts, visible, data, rows_made, chosen, asked = {}, {}, {}, 0, nil, {}
local known = {}
for name in pairs(pane_cfg.gui) do known[name] = true end
local function check_widget(name) assert(known[name] or name:match("^consumers%.list"), "unknown widget " .. name) end
widget = {
  setText = function(n, v) check_widget(n); texts[n] = v end,
  setVisible = function(n, v) check_widget(n); visible[n] = v end,
  setButtonImages = function(n) check_widget(n) end,
  addListItem = function() rows_made = rows_made + 1; return "i" .. rows_made end,
  clearListItems = function() data = {} end,
  setData = function(n, v) data[n] = v end,
  getData = function(n) return data[n] end,
  getListSelected = function() return chosen end,
  setListSelected = function(_, item) chosen = item end,
}
local reply
world.sendEntityMessage = function(_, name, ...)
  asked[#asked + 1] = { name, ... }
  return { finished = function() return true end, succeeded = function() return true end, result = function() return reply end }
end
config_stub = { getParameter = function(k) return pane_cfg[k] end }
local test_config = config
_G.config = config_stub
_G.pane = { setTitle = function() end, sourceEntity = function() return 1 end }
root.itemConfig = function(n) return { config = { shortdescription = "^red;" .. n .. "^reset;" } } end
dofile("mod/objects/sb2_grid_monitor/sb2_grid_monitor_pane.lua")
reply = { ok = true, model = m }
init(); update(0.1)
t.check(rows_made == 3 and texts["consumers.list.i2.name"] == "centrifuge" and texts.stateLabel:find("%^") ~= nil,
  "pane renders the model")
chosen = "i2"; rowSelected()
t.check(visible.class_life == true and visible.orderLater == true, "selecting a machine shows the priority buttons")
class_life()
local q = asked[#asked]
t.check(q[1] == "sb2_grid.setClass" and q[2] == 2 and q[3] == "life" and q[4] == 0, "class button sends setClass")
reply = { ok = false, reason = "grid.error.gone" }
update(0.1)
t.check(texts.statusLabel ~= nil and texts.statusLabel ~= "", "server refusal is shown")
reply = { ok = false, reason = "grid.off.no_engine" }
update(0.1)
t.check(texts.reasonLabel == i18n.t("grid.off.no_engine") and visible.class_life == false, "engine missing is explained")
_G.config = test_config
_G.require = real_require

t.finish()
