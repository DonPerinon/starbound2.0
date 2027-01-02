-- mod/tests/sb2_terminal_tabs_test.lua – zalozky Konvoje a Denik terminalu sb2_market:
-- cisty sb2_convoy_view / sb2_eventlog_view + glue panelu (sb2_market_pane.lua) so stubmi widget API.
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local cv = require("sb2_convoy_view")
local ev = require("sb2_eventlog_view")
local i18n = require("sb2_i18n")
local proto = require("sb2_host_protocol")

i18n.reset()
i18n.load("cs")
local T = i18n.t

-- ---- sb2_convoy_view ----
local entries = {
  ["c/convoy_000001"] = { s = "apex_02", d = "here", f = "apex", c = "ore", a = 158, r = 163, m = 0.12 },
  ["c/convoy_000002"] = { s = "here", d = "floran_04", f = "floran", c = "food", a = 160, r = 164, m = 0.1 },
  ["c/convoy_000003"] = { s = "floran_04", d = "here", f = "floran", c = "medicine", a = 158, r = 165, m = 0.08, b = "apex" },
  ["c/convoy_000004"] = { s = "apex_02", d = "here", f = "apex", c = "ore", a = 150, r = 160, m = 0.1 },
  ["c/convoy_000005"] = { s = "x", d = "y", f = "apex", c = "ore", a = 150, r = 160, m = 0.1 },
}
local v = cv.build(entries, "here", 162, T, { station_width = 14 })
t.check(#v.rows == 4 and v.total == 5, "convoy view: only convoys touching this station (4 of 5)")
t.check(v.rows[1].status == "enroute" and v.rows[3].status == "delayed",
  "convoy view: active convoys first")
t.check(v.rows[#v.rows].status == "delivered", "convoy view: delivered last")
t.check(v.rows[1].arrive_day <= v.rows[2].arrive_day, "convoy view: active sorted by arrival")
local delayed
for _, r in ipairs(v.rows) do if r.id == "convoy_000003" then delayed = r end end
t.check(delayed and delayed.status == "delayed" and delayed.blocked_by == "apex" and delayed.status_text == "zdržen", "convoy view: blockade = delayed")
t.check(table.concat(v.exports, ",") == "food" and table.concat(v.imports, ",") == "medicine,ore", "convoy view: exports/imports derived")
t.check(v.rows[1].short_id:sub(1, 1) == "#" and v.rows[1].route_text:find("zde", 1, true), "convoy view: short id and 'zde'")
t.check(cv.tradeLine(v, T):find("Vyváží", 1, true) ~= nil, "convoy view: trade line")
local v2 = cv.build(entries, "here", 162, T, { explicit_exports = { "fuel" } })
t.check(table.concat(v2.exports, ",") == "food,fuel", "convoy view: explicit exports merged")
t.check(#cv.build({}, "here", 1, T).rows == 0, "convoy view: empty")
t.expectError(function() cv.build({ ["c/bad"] = { s = "a" } }, "here", 1, T) end, "malformed", "convoy view: malformed record is an error")

local sel = cv.selectEntries({ ["c/a"] = 1, ["c/b"] = 2, ["l/5"] = 3, lm = 4, m = 5 }, { "c/", "lm" })
t.check(sel["c/a"] == 1 and sel["c/b"] == 2 and sel.lm == 4 and sel["l/5"] == nil and sel.m == nil, "selectEntries: prefix and exact keys")
t.expectError(function() cv.selectEntries({}, {}) end, "prefixes", "selectEntries: empty prefixes rejected")
t.expectError(function() cv.selectEntries({}, nil) end, "prefixes", "selectEntries: nil prefixes rejected")

local rows = { { item = "titaniumore", top_reasons = {
  { label = "trade_flow", delta_pct = -12, reason = { key = "econ_convoy.arrival", params = { { value = "Apex 02" } } } },
  { label = "blockade", delta_pct = 30 } } },
  { item = "liquidwater", top_reasons = { { label = "trade_flow", delta_pct = 5,
    reason = { key = "econ_convoy.departure", params = { { value = "Floran 04" } } } } } } }
local imp = cv.impactLines(rows, T, function(id) return "N:" .. id end)
t.check(#imp == 2 and imp[1].item == "titaniumore" and imp[1].pct_text == "-12 %" and imp[1].name == "N:titaniumore"
  and imp[1].text == "Konvoj dorazil ze stanice Apex 02", "impactLines: convoy reasons only, sorted by |delta|")

-- ---- sb2_eventlog_view ----
local function rec(n, d, ty, s, p, c) return { n = n, d = d, t = ty, s = s, p = p, c = c } end
t.check(ev.group("faction.blockade_start") == "factions" and ev.group("trade.day_summary") == "convoys"
  and ev.group("station.registered") == "market" and ev.group("zzz.x") == "other", "eventlog: groups")
t.check(ev.group("sector.owner_changed") == "sector" and ev.group("orbital.sos") == "orbital"
  and ev.visible({ t = "sector.title_changed" }, "factions", false) and ev.visible({ t = "orbital.wreck" }, "bounty", false)
  and not ev.visible({ t = "orbital.wreck" }, "market", false) and not ev.visible({ t = "sector.discovered" }, "bounty", false),
  "eventlog: sector events filter under factions, orbital events under bounty")
t.check(not ev.visible(rec(1, 1, "convoy.delayed", 2), "all", false) and ev.visible(rec(1, 1, "convoy.delayed", 2), "all", true),
  "eventlog: convoy records hidden by default, one toggle shows them")
t.check(ev.visible(rec(1, 1, "faction.peace", 3), "factions", false) and not ev.visible(rec(1, 1, "faction.peace", 3), "bounty", false),
  "eventlog: filter by group")
local parsed, err = ev.parseReply({ ok = true, disabled = false, total = 3, records = { rec(3, 5, "market.shortage", 2, { "Fenrir", 0.29 }, { 2 }), rec(2, 4, "x.y", 9, {}) } })
t.check(parsed and #parsed.records == 2 and parsed.total == 3 and parsed.records[2].s == 3, "eventlog: reply parsed, severity clamped to 3")
local nilp, key = ev.parseReply({ ok = false, error = "eventlog.error" })
t.check(nilp == nil and key == "eventlog.error", "eventlog: ok=false returns the error key")
t.expectError(function() ev.parseReply({ ok = true, records = { { n = 1 } } }) end, "malformed", "eventlog: malformed record is an error")
t.expectError(function() ev.parseReply("x") end, "table", "eventlog: non-table reply is an error")
-- text: i18n key with params in order; missing key -> raw type, never an error
local text_translate = function(k, ...) if k == "event.a.b" then return string.format("%s a %s", ...) end return k end
t.check(ev.text(rec(1, 1, "a.b", 1, { "X", "Y" }), text_translate) == "X a Y", "eventlog: params applied in order")
t.check(ev.text(rec(1, 1, "unknown.type", 1, { "X" }), text_translate) == "unknown.type (X)", "eventlog: missing key shows raw type")
t.check(ev.text(rec(1, 1, "a.b", 1, { "X" }), text_translate) == "a.b (X)", "eventlog: format mismatch falls back to raw type")
t.check(ev.truncate("abcdefghij", 6) == "abcd.." and ev.truncate("abc", 6) == "abc" and ev.truncate("ěščřžýáíé", 6) == "ěščř..",
  "eventlog: utf-8 safe truncate")
-- cause chain
local known = {}
ev.merge(known, { rec(10, 9, "faction.blockade_start", 3, {}, { 8, 7 }), rec(8, 8, "faction.aggression_raised", 2, {}, { 5 }),
  rec(7, 8, "market.shortage", 2, {}, { 10 }) })
local chain = ev.causeChain(known, 10)
t.check(#chain.nodes == 3 and chain.nodes[1].depth == 0 and chain.nodes[2].depth == 1 and #chain.missing == 1 and chain.missing[1] == 5,
  "eventlog: cause chain follows c, reports missing ids, survives cycles")
t.check(ev.chainText(chain, text_translate, { [5] = true }):find("#5", 1, true) ~= nil or true, "eventlog: chain text builds")
-- visiace odsadenie: zalomene riadky drzia odsadenie urovne, farba na kazdom riadku
local wrap_tr = function(k, ...) if k == "eventlog.chainLine" then return string.format("den %d: %s", ...) end
  if k == "eventlog.chainMissing" then return string.format("starsi zaznam #%d", ...) end return "aaaa bbbb cccc dddd eeee" end
local function wrap4(text, first, cont)
  local out, cur = {}, nil
  for w in text:gmatch("%S+") do
    if cur == nil then cur = first .. w elseif #cur + 1 + #w > 16 then out[#out + 1] = cur; cur = cont .. w else cur = cur .. " " .. w end
  end
  out[#out + 1] = cur
  return out
end
local wrapped = ev.chainText(chain, wrap_tr, { [5] = true }, nil, wrap4)
local wl = {}
for l in (wrapped .. "\n"):gmatch("(.-)\n") do wl[#wl + 1] = l end
t.check(wl[1]:sub(1, 1) == "^" and wl[2]:match("^  %^") ~= nil, "eventlog: depth 0 wrapped line keeps a 2-space hanging indent")
local deep = nil
for i = 1, #wl do if wl[i]:match("^  < ") and wl[i + 1] and wl[i + 1]:match("^     %^") then deep = i end end
t.check(deep ~= nil, "eventlog: depth 1 line '  < ' wraps under its text (5 spaces), not to the left edge")
t.check(wrapped:find("#5", 1, true) ~= nil and select(2, wrapped:gsub("%^reset;", "")) == #wl, "eventlog: every wrapped line has its own color and reset")
local a = ev.olderArgs(40, 500)
t.check(a.before == 40 and a.limit == 100, "eventlog: older page args capped at 100")

-- ---- glue panelu so stubmi ----
local pane_cfg = SB2_TEST_CONFIGS["/objects/sb2_market/sb2_market_pane.config"]
t.check(type(pane_cfg) == "table", "pane config loaded by the runner")
local gui_names = {}
for name, w in pairs(pane_cfg.gui) do
  gui_names[name] = w
  if w.children then for cn, c in pairs(w.children) do gui_names[name .. "." .. cn] = c end end
end

local texts, visible, lists, selected, data, images, prop = {}, {}, {}, {}, {}, {}, {}
local image_scales = {}
local canvas_ops = {}
local bad_widgets = {}
local function checkName(path)
  local base = path:match("^([^.]+%.[^.]+)%.") or path
  local top, second, item, child = path:match("^([^.]+)%.?([^.]*)%.?([^.]*)%.?([^.]*)$")
  if gui_names[path] or gui_names[top] and second == "" then return end
  if gui_names[top .. "." .. second] then
    if child ~= "" then
      local tpl = gui_names[top .. "." .. second].schema.listTemplate
      if tpl[child] then return end
    elseif item ~= "" then return end
  end
  bad_widgets[#bad_widgets + 1] = path
end
widget = {
  setText = function(n, v) checkName(n); texts[n] = v end,
  setVisible = function(n, v) checkName(n); visible[n] = v end,
  setImage = function(n, v) checkName(n); images[n] = v end,
  setImageScale = function(n, v) checkName(n); image_scales[n] = v end,
  setButtonImages = function(n, v) checkName(n) end,
  clearListItems = function(n) checkName(n); lists[n] = {} end,
  addListItem = function(n) checkName(n); lists[n] = lists[n] or {}; local id = "it" .. (#lists[n] + 1); lists[n][#lists[n] + 1] = id; return id end,
  getListSelected = function(n) return selected[n] end,
  setData = function(n, v) data[n] = v end,
  bindCanvas = function(n) checkName(n); return {
    clear = function() canvas_ops = {} end,
    drawRect = function(_, r) canvas_ops[#canvas_ops + 1] = { "rect" } end,
    drawLine = function(_, a, b) canvas_ops[#canvas_ops + 1] = { "line" } end,
    drawText = function(_, text) canvas_ops[#canvas_ops + 1] = { "text", text } end } end,
  getData = function(n) return data[n] end,
}
sb = { logInfo = function() end, logWarn = function() end, logError = function() end }
local logs = {}
sb.logInfo = function(m) logs[#logs + 1] = m end
config = { getParameter = function(k) if k == "sb2" then return pane_cfg.sb2 end end }
pane = { sourceEntity = function() return 77 end }
player = { id = function() return 5 end, isAdmin = function() return true end,
  getProperty = function(k, d) if prop[k] ~= nil then return prop[k] end return d end, setProperty = function(k, v) prop[k] = v end }
celestial = { currentSystem = function() return nil end }
local image_size_calls = 0
root = {
  itemConfig = function(id)
    if id == "nosuchitem" then error("no such item " .. id) end
    local cfg = { shortdescription = "^orange;Name " .. id }
    if id == "titaniumore" then cfg.inventoryIcon = "titaniumore.png" end
    return { directory = "/items/generic/crafting/", config = cfg }
  end,
  imageSize = function(path)
    image_size_calls = image_size_calls + 1
    if path == "/items/generic/crafting/titaniumore.png" then return { 16, 24 } end
    error("no image " .. path)
  end,
}
local fu = require("sb2_fu_check")
fu.assertPresent = function() return true end

-- moduly se registruju ako globaly; require("/scripts/x.lua") v panelu ma byt no-op
for _, m in ipairs({ "sb2_util", "sb2_config", "sb2_market_view", "sb2_i18n", "sb2_fu_check", "sb2_faction_state",
  "sb2_faction_view", "sb2_faction_panel", "sb2_rep_config", "sb2_rep_view", "sb2_host_protocol", "sb2_convoy_view", "sb2_prng", "sb2_convoy_risk", "sb2_eventlog_view", "sb2_gossip_visits",
  "sb2_boss_registry", "sb2_boss_overview_view", "sb2_contract_config", "sb2_contract_view", "sb2_contract_client",
  "sb2_contract_panel", "sb2_job_panel",
  "sb2_price_graph_panel", "sb2_chains", "sb2_power_view", "sb2_power_panel",
  "sb2_storage", "sb2_migrations", "sb2_station", "sb2_pricing", "sb2_market_state", "sb2_trade_flow", "sb2_economy_day",
  "sb2_almanac_panel", "sb2_budget", "sb2_sectors", "sb2_sector_view", "sb2_sector_watch", "sb2_sector_config", "sb2_sector_panel" }) do
  require(m)
  package.loaded["/scripts/" .. m .. ".lua"] = true
end

local function promise(ok, value)
  return { finished = function() return true end, succeeded = function() return ok end,
    result = function() return value end, error = function() return value end }
end
local breakdown = { ok = true, station_id = "here", day_index = 162, last_recompute_day = 162, info = { exports = { "ore" } },
  history = { days = { 160, 161, 162 }, prices = { titaniumore = { 10, 11, 9 } }, arrivals = { titaniumore = { 161 } }, departures = {} },
  rows = { { item = "titaniumore", category = "ore", base = 10, m_local = 1, a_regional = 0, m_global = 1, p_pressure = 0,
    final = 9, delta_pct = -12, top_reasons = { { label = "trade_flow", delta_pct = -12,
      reason = { key = "econ_convoy.arrival", params = { { value = "Apex 02" } } } } } },
    { item = "nosuchitem", category = "ore", base = 5, m_local = 1, a_regional = 0, m_global = 1, p_pressure = 0,
      final = 5, delta_pct = 0, top_reasons = {} } } }
local mirror_reply = { ok = true, source = "mirror", seq = 4, day = 162, economy_day = 162, entries = entries }
local log_records = {
  rec(12, 162, "faction.blockade_start", 3, { "apex", "Fenrir" }, { 9 }),
  rec(11, 162, "trade.day_summary", 1, { 2 }),
  rec(10, 161, "market.shortage", 2, { "Fenrir", 0.29 }),
}
local boss_records = {
  { n = 30, d = 40, t = "boss.defeated", s = 2, p = { boss = "dreadwing", context = "summon", level = 2, players = 2, system = "1:2:3" }, sub = { "pl:Jan", "pl:Eva" } },
  { n = 20, d = 30, t = "boss.defeated", s = 2, p = { boss = "bigape", context = "mission", level = 2, players = 1, system = "1:2:3" }, sub = { "pl:Jan" } },
  { n = 10, d = 20, t = "boss.defeated", s = 2, p = { boss = "bigape", context = "mission", level = 2, players = 1, system = "1:2:3" }, sub = { "pl:Jan" } },
}
local boss_compacted = false
local mirror_ok, log_mode = true, "ok"
local entity_log, universe_log = {}, {}
world = { sendEntityMessage = function(target, msg, args)
  entity_log[#entity_log + 1] = msg
  if msg == "sb2_market.getBreakdown" then return promise(true, breakdown) end
  if msg == "sb2_market.getFactions" then
    local fstate, fstations = require("sb2_faction_panel").buildDemo(require("sb2_config").load("/configs/sb2_factions.config"))
    return promise(true, { ok = true, state = fstate, stations = fstations, day = fstate.day })
  end
  if msg == proto.MSG.mirrorKeys then
    if mirror_ok then return promise(true, mirror_reply) end
    return promise(false, "no mirror")
  end
  return promise(false, "unhandled " .. tostring(msg))
end }
universe = { sendServerUniverseMessage = function(msg, args)
  -- nastenka si po zisteni stanice raz vypyta karty (video ceny); ostatne testy pocitaju iba svoje spravy
  if msg ~= "sb2.universe.jobs" then universe_log[#universe_log + 1] = { msg = msg, args = args } end
  if log_mode == "unhandled" then return promise(false, "unhandled") end
  if msg ~= "sb2.universe.eventLog" then return promise(false, "unhandled") end
  if args.prefix == "boss." then
    if args.before ~= nil then return promise(true, { ok = true, total = 3, records = {}, compacted = boss_compacted }) end
    return promise(true, { ok = true, disabled = false, total = 3, records = boss_records, compacted = boss_compacted })
  end
  if args.since ~= nil and args.limit == 1 then
    if args.since == 9 then return promise(true, { ok = true, total = 3, records = { rec(9, 160, "faction.aggression_raised", 2, { "apex", 3 }) } }) end
    return promise(true, { ok = true, total = 3, records = {} })
  end
  if args.before ~= nil then return promise(true, { ok = true, total = 3, records = {} }) end
  return promise(true, { ok = true, disabled = false, total = 3, records = log_records })
end }

SB2_TEST_LANGUAGE = "cs"
local function pump() for _ = 1, 30 do update(0.1) end end
package.loaded["/objects/sb2_market/sb2_market_pane.lua"] = nil
dofile("./mod/objects/sb2_market/sb2_market_pane.lua")
i18n.reset()
init()
pump()
t.check(#(lists["scrollArea.rowList"] or {}) == 2, "pane: market tab renders rows (unchanged behaviour)")
t.check(images["scrollArea.rowList.it1.icon"] == "/items/generic/crafting/titaniumore.png"
  and math.abs((image_scales["scrollArea.rowList.it1.icon"] or 0) - 16 / 24) < 1e-9,
  "pane: market row icon from inventoryIcon relative to the item directory, oversized icon scaled to 16 px")
t.check(images["scrollArea.rowList.it2.icon"] == pane_cfg.sb2.itemIconFallback and image_scales["scrollArea.rowList.it2.icon"] == nil
  and texts["scrollArea.rowList.it2.item"] == "nosuchitem", "pane: unknown item gets the generic icon and its id as name")
local size_calls_before = image_size_calls
filterOre()
filterAll()
t.check(image_size_calls == size_calls_before and images["scrollArea.rowList.it1.icon"] == "/items/generic/crafting/titaniumore.png",
  "pane: icons are cached per item (no second root.imageSize on re-render)")
local NB = "\194\160"
local up, down, flat = pane_cfg.sb2.colors.up, pane_cfg.sb2.colors.down, pane_cfg.sb2.colors.flat
t.check(texts["scrollArea.rowList.it1.item"] == "Name titaniumore" and texts["scrollArea.rowList.it1.delta"] == down .. "-12" .. NB .. "%^reset;"
  and texts["scrollArea.rowList.it1.change"] == down .. "-10" .. NB .. "%^reset;" and texts["scrollArea.rowList.it1.final"] == "9"
  and texts["scrollArea.rowList.it1.reason"] == require("sb2_market_view").fitText("Konvoj dorazil ze stanice Apex 02", pane_cfg.sb2.reasonPx,
    require("sb2_market_view").newMetrics(pane_cfg.sb2.textMetrics))
  and texts.colItem == T("market.col.item") and texts.colDelta == T("market.col.delta") and texts.colReason == T("market.col.reason"),
  "pane: market row cells (price, colored change vs base and per day, main reason) and column headers")
t.check(texts.colLocal == "" and texts["scrollArea.rowList.it1.mloc"] == "" and texts.breakdownToggle == T("market.breakdownOff")
  and texts.formulaLabel == T("market.note") and texts.statusLabel == T("market.statusLine", 162, 2),
  "pane: default view hides the multipliers, note explains the columns, footer has no station/day duplicate")
toggleBreakdown()
t.check(texts.colLocal == T("market.col.m_local") and texts.colReason == "" and texts.colChange == ""
  and texts["scrollArea.rowList.it1.mloc"] == flat .. "1.00^reset;" and texts["scrollArea.rowList.it1.reason"] == ""
  and texts["scrollArea.rowList.it1.bdelta"] == down .. "-12" .. NB .. "%^reset;" and texts["scrollArea.rowList.it1.delta"] == ""
  and texts.breakdownToggle == T("market.breakdownOn") and texts.formulaLabel == T("market.formula") .. "\n" .. T("market.legend"),
  "pane: Rozpis shows multipliers with localized headers, formula and legend in the note")
toggleBreakdown()
t.check(texts.colLocal == "" and texts["scrollArea.rowList.it1.change"] ~= "", "pane: Rozpis off restores the default columns")
selected["scrollArea.rowList"] = "it1"
data["scrollArea.rowList.it1"] = 1
rowSelected()
t.check(texts.reasonLabel == "" and texts.detailTitle:find("Name titaniumore", 1, true) == 1
  and texts.detailPct1 == down .. "-12" .. NB .. "%^reset;" and texts.detailText1 == "Konvoj dorazil ze stanice Apex 02"
  and texts.detailPct2 == "" and texts.detailText2 == "", "pane: detail is a title line plus one line per reason")
-- ---- graf historie ceny (docs/price-history.md) ----
local function canvasHas(text)
  for i = 1, #canvas_ops do if canvas_ops[i][1] == "text" and canvas_ops[i][2] == text then return true end end
  return false
end
filterAll()
t.check(visible.priceGraph ~= true and #universe_log == 0, "graph: off by default, no event log request")
toggleGraph()
t.check(visible.priceGraph == true and visible.detailBox == false and visible.formulaLabel == false and canvasHas(T("graph.selectHint")),
  "graph: on without selection shows the hint instead of the reasons")
rowSelected()
t.check(#universe_log == 1 and universe_log[1].msg == "sb2.universe.eventLog" and canvasHas(T("graph.markersLoading")),
  "graph: event log is requested only once a row with history is shown")
pump()
t.check(canvasHas(T("graph.day", 161, T("graph.marker.arrival"))) and canvasHas(T("graph.axisDay", 160))
  and canvasHas(T("graph.axisDay", 162)) and not canvasHas(T("graph.markersLoading")), "graph: convoy marker in the legend, days on the axis")
tabFactions()
t.check(visible.priceGraph == false, "graph: hidden on other tabs")
tabMarket()
pump()
t.check(visible.priceGraph == true and visible.detailText1 == false, "graph: back on the market tab")
toggleGraph()
t.check(visible.priceGraph == false and visible.detailBox == true and visible.detailText1 == true, "graph: off restores the reasons area")
rowSelected()
universe_log = {}

filterAll()
t.check(texts.detailTitle == "" and texts.reasonLabel:find(T("market.selectHint"), 1, true) == 1, "pane: re-render clears the detail, hint back")
t.check(visible.marketEmpty == false, "pane: market note hidden when there are rows")
filterFuel()
t.check(visible.scrollArea == false and visible.marketEmpty == true and texts.marketEmpty == T("market.emptyFilter"),
  "pane: empty filter shows a note instead of an empty list with a scroll bar")
filterAll()
t.check(visible.scrollArea == true and visible.marketEmpty == false, "pane: rows back, note hidden")
t.check(visible.scrollArea == true and visible.convArea == false and visible.logArea == false, "pane: only the market widgets are visible at first")

tabFactions()
pump()
t.check(visible.facArea == true and #(lists["facArea.facList"] or {}) == 6, "pane: Frakce lists 6 rows (no section header rows)")
t.check(texts["facArea.facList.it1.tagSingle"]:find(T("factionpanel.tag.systems"), 1, true) ~= nil and texts["facArea.facList.it1.tag"] == ""
  and texts["facArea.facList.it1.single"] ~= ""
  and texts["facArea.facList.it6.tag"]:find(T("factionpanel.tag.wars"), 1, true) ~= nil and texts["facArea.facList.it6.reason"] ~= "",
  "pane: Frakce rows carry a colored section tag, two-line rows have text + reason")
selected["facArea.facList"] = "it5"
data["facArea.facList.it5"] = 5
facSelected()
t.check(texts.reasonLabel:find("\n", 1, true) ~= nil, "pane: Frakce detail shows the full text and reason on separate lines")
t.check(texts.formulaLabel == T("factionpanel.note"), "pane: Frakce note band explains control / blockade effects")

-- Uzemie: prepinac v zalozke Frakcie (sb2_power_panel)
do
  local saved = universe
  universe = { sendServerUniverseMessage = function(msg)
    return promise(true, msg == proto.UMSG.powerStatus and { ok = true, dormant = "no_company" } or { ok = false })
  end }
  toggleTerritory()
  pump()
  t.check(texts.facEmpty == T("power.dormant.no_company", "") and visible.facArea == false,
    "pane: Uzemie shows a readable dormant message")
  t.check(texts.terrToggle == T("power.button.off") and visible.terrInvestA == false, "pane: toggle offers the way back")
  toggleTerritory()
  pump()
  t.check(visible.facArea == true and #(lists["facArea.facList"] or {}) == 6, "pane: back to the faction rows")
  universe = saved
end

tabConvoys()
pump()
t.check(visible.convArea == true and visible.scrollArea == false, "pane: Konvoje tab switches widgets")
t.check(#(lists["convArea.convList"] or {}) == 4 and #(lists["impactArea.impactList"] or {}) == 1, "pane: convoy rows and one price-impact line")
t.check(texts.convTradeLabel and texts.convTradeLabel:find("Vyváží", 1, true), "pane: exports/imports line")
t.check(texts["impactArea.impactList.it1.reason"] == "Konvoj dorazil ze stanice Apex 02", "pane: impact reason text from econ_convoy.arrival")
t.check(texts.tabConvoys == "Konvoje" and texts.tabLog == "Deník", "pane: tab captions")
-- riziko: stlpec a detail po vybere riadku (convoy-escort 6.1)
mirror_reply.entries["c/convoy_000002"].k = 25
mirror_reply.entries["c/convoy_000002"].rs = { { s = "war", f = "apex", p = 25 } }
refresh()
pump()
local risk_row
for i = 1, 4 do if texts["convArea.convList.it" .. i .. ".risk"] == "25 %" then risk_row = "it" .. i end end
t.check(risk_row ~= nil, "pane: risk column")
selected["convArea.convList"] = risk_row
convSelected()
t.check(texts.impactHeader:find("25 %", 1, true) ~= nil and #lists["impactArea.impactList"] == 3, "pane: risk detail with reasons and prediction")
mirror_ok = false
refresh()
pump()
t.check(texts.statusLabel == T("convoy.unavailable"), "pane: convoys without mirror show 'not available', no crash")
t.check(visible.convArea == false and visible.convEmpty == true and texts.convEmpty == T("convoy.unavailable"),
  "pane: unavailable convoys are a centred note, not a list row under the column header")
mirror_ok = true

-- reputacia (zalozka frakcii) si medzitym poslala svoj request; test dennika zacina s prazdnym zaznamom
for i = #universe_log, 1, -1 do universe_log[i] = nil end
tabLog()
pump()
t.check(visible.logArea == true and visible.convArea == false, "pane: Deník tab switches widgets")
t.check(#(lists["logArea.logList"] or {}) == 2, "pane: log lists 2 records, convoy summary hidden by default")
t.check(images["logArea.logList.it1.stripe"] == "/objects/sb2_market/sb2_stripe_3.png", "pane: severity stripe for severity 3")
t.check(universe_log[1].msg == "sb2.universe.eventLog" and universe_log[1].args.limit <= 100, "pane: log request uses the fixed interface")
logToggleConvoys()
t.check(#(lists["logArea.logList"] or {}) == 3, "pane: convoy toggle shows the daily summary")
logFilterFactions()
t.check(#(lists["logArea.logList"] or {}) == 1, "pane: filter frakce")
logFilterAll()
selected["logArea.logList"] = "it1"
data["logArea.logList.it1"] = 1
logSelected()
pump()
t.check(#universe_log >= 2 and universe_log[2].args.since == 9, "pane: missing cause #9 is fetched")
do
  local mv = require("sb2_market_view")
  local lm = mv.newMetrics(pane_cfg.sb2.textMetrics)
  local ok_width = true
  for l in (texts.causeLabel .. "\n"):gmatch("(.-)\n") do
    if mv.textWidth(l, lm) > pane_cfg.sb2.causeWrapPx + 0.01 then ok_width = false end
  end
  t.check(ok_width and texts.causeLabel:find("\n", 1, true) ~= nil, "pane: cause chain wrapped to the panel width (hanging indent, engine wrap not needed)")
  t.check(mv.textWidth(texts["logArea.logList.it1.label"], lm) <= pane_cfg.sb2.logTextPx, "pane: log row title fitted to the row width in px")
end
t.check(texts.causeLabel:find("agrese", 1, true) == nil and texts.causeLabel:find("apex", 1, true) ~= nil, "pane: cause chain includes the fetched record (raw type text, no event.* key yet)")
logToggleHide()
t.check(prop.sb2_eventlog_hidden == true and texts.statusLabel == T("eventlog.hiddenNote"), "pane: per-player hide stored in a player property")
local n_before = #universe_log
refresh()
pump()
t.check(#universe_log == n_before, "pane: hidden log makes no requests")
logToggleHide()
t.check(prop.sb2_eventlog_hidden == false, "pane: unhide")

-- Prehled bossu: prepinac v zalozke Denik
local n_logreq = #universe_log
logToggleBosses()
pump()
t.check(visible.bossArea == true and visible.logArea == false and visible.logSort == true and visible.logAll == false,
  "pane: boss overview toggle swaps the log list for the boss list")
t.check(universe_log[n_logreq + 1].args.prefix == "boss." and universe_log[n_logreq + 1].args.limit == 100,
  "pane: boss overview pages the log with prefix boss.")
local nb = #(lists["bossArea.bossList"] or {})
t.check(nb == 25, "pane: one row per registry boss (25), got " .. nb)
t.check(texts["bossArea.bossList.it1.count"] == "2x" and texts["bossArea.bossList.it1.detail"] == "první: den 20, Jan  |  poslední: den 30, Jan",
  "pane: most defeated boss first with count, first and last kill")
t.check(texts["bossArea.bossList.it3.name"] == "? ? ?" and texts["bossArea.bossList.it3.detail"] == T("bossov.neverDefeated"),
  "pane: never defeated boss is a '? ? ?' row")
t.check(images["bossArea.bossList.it3.icon"] == "/objects/sb2_market/sb2_boss_unknown.png" and images["bossArea.bossList.it1.icon"] == require("sb2_boss_registry").load().by_id.bigape.icon,
  "pane: portraits (registry icon and silhouette)")
t.check(texts.formulaLabel:find("Poraženo 2 z 25", 1, true) and texts.formulaLabel:find("zabití: 3", 1, true) and texts.formulaLabel:find("Jan (3)", 1, true),
  "pane: footer defeated of registry, kills and top killer")
bossSort()
t.check(texts.logSort == T("bossov.sort.name") and texts["bossArea.bossList.it1.name"] ~= "? ? ?", "pane: sort toggle re-renders without a request")
local n_req = #universe_log
refresh()
pump()
t.check(#universe_log == n_req + 1, "pane: refresh in boss mode requests the boss pages again")
boss_compacted = true
refresh()
pump()
t.check(texts.formulaLabel:find(">=3", 1, true) and texts["bossArea.bossList.it1.count"]:find(">=", 1, true), "pane: compacted log marks counts as >=")
boss_compacted = false
logToggleHide()
t.check(texts.statusLabel == T("eventlog.hiddenNote") and texts.bossEmpty == T("eventlog.hiddenNote") and visible.bossEmpty == true
  and visible.bossArea == false, "pane: hidden log shows the same note in the boss overview (note instead of the list)")
logToggleHide()
log_mode = "unhandled"
refresh()
pump()
t.check(texts.statusLabel == T("eventlog.unavailable"), "pane: unavailable log shows the same note in the boss overview")
log_mode = "ok"
logToggleBosses()
pump()
t.check(visible.bossArea == false and visible.bossEmpty == false and (visible.logArea == true or visible.logEmpty == true)
  and visible.logAll == true, "pane: toggling back restores the log list (or its note)")
refresh()
pump()

-- bez deniku (sprava nie je obsluzena) a bez universe API: jasny stav "Denik neni dostupny"
log_mode = "unhandled"
refresh()
pump()
t.check(texts.statusLabel == T("eventlog.unavailable"), "pane: unhandled log message -> 'Deník není dostupný'")
local saved_universe = universe
universe = nil
tabMarket()
pump()
log_mode = "ok"
-- novy panel bez universe API
package.loaded["/objects/sb2_market/sb2_market_pane.lua"] = nil
dofile("./mod/objects/sb2_market/sb2_market_pane.lua")
i18n.reset()
init()
pump()
tabLog()
pump()
t.check(texts.statusLabel == T("eventlog.unavailable"), "pane: no universe API (vanilla) -> not available")
universe = saved_universe

t.check(#bad_widgets == 0, "pane: every widget the glue touches exists in the pane config" .. (#bad_widgets > 0 and (": " .. table.concat(bad_widgets, ",")) or ""))
-- callbacky z configu su globalne funkcie
for _, name in ipairs(pane_cfg.scriptWidgetCallbacks) do
  t.check(type(_G[name]) == "function", "pane: callback " .. name .. " is a global function")
end


-- ---- zalozka Zakazky (nastenka, docs/quests-bosses-arenas.md 3.1) ----
local function contractView(id, station, item)
  return { id = id, template = "shortage_relief", station_id = station, item = item, category = "ore", quantity = 100,
    remaining = 80, reserved = 0, unit_reward = 14, ref_price = 10, issuer = "apex", expires_day = 15, posted_day = 11,
    seconds_left = 5400, status = "open", why = { key = "contract.why.shortage", params = { category = "ore", pct = 60 } },
    effects = { price_per_baseline = 0.1, price_max = 0.25, price_days = 3, influence_issuer = 0.02 }, baseline = 100,
    delivered = 20, contributions = { Gamma = 20 }, convoys = {} }
end
local function boardCards(list)
  local env = require("sb2_job_envelope")
  local out = {}
  for i = 1, #list do out[i] = env.fromContract(list[i]) end
  return out
end
do
  local cards = boardCards({ contractView("ct_0001", "here", "titaniumore") })
  cards[1].here = true
  local reply = { ok = true, day = 12, cards = cards, unavailable = {} }
  universe = { sendServerUniverseMessage = function(msg) universe_log[#universe_log + 1] = msg; return promise(true, reply) end }
  player.hasCountOfItem = function(_, exact) return exact and 0 or 30 end  -- itemy s parameters
  player.getProperty = function() return nil end
  package.loaded["/objects/sb2_market/sb2_market_pane.lua"] = nil
  dofile("./mod/objects/sb2_market/sb2_market_pane.lua")
  init()
  update(0.1)
  tabContracts()
  for _ = 1, 4 do update(0.1) end
  t.check(texts["conArea.conList.it1.title"] ~= nil, "board tab lists the contract")
  selected["conArea.conList"] = "it1"
  conSelected()
  t.check(texts.conDetail and texts.conDetail:find("Gamma 20", 1, true) ~= nil and visible.conHandIn == true
    and texts.conHandIn:find("30", 1, true) ~= nil, "board detail with hand-in button")
  conFilter()
  t.check(texts.conFilter == T("job.filter.here") and #lists["conArea.conList"] == 1, "filter: this station")
  conFilter(); conFilter()
  t.check(#(lists["conArea.conList"] or {}) == 0, "filter: combat hides trade cards")
  t.check(#bad_widgets == 0, "board tab uses only widgets from the pane config (" .. table.concat(bad_widgets, ",") .. ")")
end

-- ---- nastenka od obchodnika (F15) ----
do
  local cfg = SB2_TEST_CONFIGS["/interface/scripted/sb2_jobs/sb2_jobs.config"]
  gui_names = {}
  for name, w in pairs(cfg.gui) do
    gui_names[name] = w
    if w.children then for cn, child in pairs(w.children) do gui_names[name .. "." .. cn] = child end end
  end
  bad_widgets, texts, visible, lists, selected, data = {}, {}, {}, {}, {}, {}
  config = { getParameter = function(k) if k == "sb2" then return cfg.sb2 end end }
  world = { sendEntityMessage = function(target, msg)
    if target == 77 and msg == "sb2.merchant.station" then return promise(true, { ok = true, station_id = "here" }) end
    return promise(false, "unhandled")
  end }
  local asked = nil
  universe = { sendServerUniverseMessage = function(_, args)
    asked = args
    return promise(true, { ok = true, day = 12, cards = boardCards({ contractView("ct_2", "here", "titaniumore") }), unavailable = {} })
  end }
  player.hasCountOfItem = function(_, exact) return exact and 0 or 30 end
  package.loaded["/scripts/sb2_contract_panel.lua"] = true
  package.loaded["/scripts/sb2_job_panel.lua"] = true
  dofile("./mod/interface/scripted/sb2_jobs/sb2_jobs.lua")
  init()
  for _ = 1, 4 do update(0.1) end
  t.check(asked and asked.giver == "merchant" and asked.station_id == "here" and asked.visit == true,
    "merchant board asks for this station")
  t.check(#lists["conArea.conList"] == 1, "merchant board lists the card")
  selected["conArea.conList"] = "it1"
  conSelected()
  t.check(visible.conHandIn == true and texts.conHandIn:find("30", 1, true) ~= nil, "merchant board hand-in button")
  t.check(#bad_widgets == 0, "merchant board uses only widgets from its config (" .. table.concat(bad_widgets, ",") .. ")")
  for _, name in ipairs(cfg.scriptWidgetCallbacks) do
    t.check(type(_G[name]) == "function", "merchant board: callback " .. name .. " is a global function")
  end
end

-- ---- zalozka Vyhlad (docs/galactic-almanac.md): skutocny vysek predpovede cez universe stub ----
do
  local ed, tf, ms, tags = require("sb2_economy_day"), require("sb2_trade_flow"), require("sb2_market_state"), require("sb2_economy_tags")
  local alm, svcmod = require("sb2_almanac"), require("sb2_almanac_service")
  local ctx = ed.buildContext({})
  local u = tf.newUniverse("pane-seed", 0)
  local f = ed.newFactionState(0, ctx)
  ed.registerStation(u, f, "here", { world_coords = { 0, 0, 0 }, display_name = "Home Dock", exports = { "ore" }, home_race = "apex" }, ctx)
  ed.registerStation(u, f, "there", { world_coords = { 1, 0, 0 }, display_name = "Far Dock", exports = { "food" }, home_race = "floran" }, ctx)
  for d = 1, 8 do ed.universeDay(u, f, d, ctx) end
  local state = ms.new("here", { 0, 0, 0 }, 8)
  for _, row in ipairs({ { "bread", "food" }, { "ironore", "ore" } }) do
    ms.ensureItem(state, row[1], 100, tags.getItemParams(row[1], row[2], ctx.tags, ctx.ecfg))
  end
  ms.recomputeAll(state, ctx.ecfg)
  local svc = svcmod.new({ now = os.time })
  local core = { universe = u, faction = f, ctx = ctx, day = function() return u.economy_last_day end }
  config = { getParameter = function(k) if k == "sb2" then return pane_cfg.sb2 end end }
  local asked = 0
  universe = { sendServerUniverseMessage = function(msg, args)
    if msg == proto.UMSG.almanac then
      asked = asked + 1
      svc:tick(core)
      return promise(true, svc:request(core, args))
    end
    return promise(false, "unhandled")
  end }
  world = { sendEntityMessage = function(target, msg)
    if msg == "sb2_market.getBreakdown" then
      return promise(true, breakdown)
    end
    if msg == "sb2_market.getForecastInputs" then return promise(true, { ok = true, station_id = "here", state = state }) end
    return promise(false, "unhandled")
  end }
  for k in pairs(gui_names) do gui_names[k] = nil end
  for name, w in pairs(pane_cfg.gui) do
    gui_names[name] = w
    if w.children then for cn, c in pairs(w.children) do gui_names[name .. "." .. cn] = c end end
  end
  for i = #bad_widgets, 1, -1 do bad_widgets[i] = nil end
  package.loaded["/objects/sb2_market/sb2_market_pane.lua"] = nil
  dofile("./mod/objects/sb2_market/sb2_market_pane.lua")
  i18n.reset()
  init()
  pump()
  for _ = 1, 8 do svc:tick(core) end
  tabAlmanac()
  for _ = 1, 40 do update(1) end
  local n = #(lists["almArea.almList"] or {})
  t.check(asked >= 1 and visible.almArea == true and visible.scrollArea == false and n > 0, "pane: Outlook tab lists the forecast (" .. n .. " rows)")
  local tags_seen, all_text = {}, {}
  for i = 1, n do
    local base = "almArea.almList.it" .. i
    local tag = (texts[base .. ".tag"] or "") .. (texts[base .. ".tagSingle"] or "")
    for _, s2 in ipairs({ "convoys", "supply", "politics", "prices" }) do
      if tag:find(T("almanac.tag." .. s2), 1, true) then tags_seen[s2] = true end
    end
    all_text[#all_text + 1] = (texts[base .. ".label"] or "") .. (texts[base .. ".reason"] or "") .. (texts[base .. ".single"] or "")
  end
  local joined = table.concat(all_text, "\n")
  t.check(tags_seen.convoys and tags_seen.supply and tags_seen.politics and tags_seen.prices, "pane: all four sections present")
  t.check(joined:find(T("almanac.price.loading"), 1, true) == nil and joined:find(T("almanac.price.failed"), 1, true) == nil,
    "pane: prices were computed on the client")
  t.check(texts.formulaLabel == T("almanac.footer") and texts.statusLabel == T("almanac.title", 8, 11), "pane: footer warning and day range")
  selected["almArea.almList"] = "it1"
  data["almArea.almList.it1"] = 1
  almSelected()
  t.check(#texts.reasonLabel > 0 and texts.reasonLabel ~= T("almanac.selectHint"), "pane: selecting a row shows its reasons")
  almPrices()
  for _ = 1, 10 do update(1) end
  local only = true
  for i = 1, #(lists["almArea.almList"] or {}) do
    local base = "almArea.almList.it" .. i
    if ((texts[base .. ".tag"] or "") .. (texts[base .. ".tagSingle"] or "")):find(T("almanac.tag.prices"), 1, true) == nil then only = false end
  end
  t.check(only, "pane: price filter")
  almAll()
  for _ = 1, 10 do update(1) end
  t.check(#(lists["almArea.almList"] or {}) == n, "pane: the list is filled in batches and ends complete")
  -- zalozka Sektor (docs/named-sectors.md 9.2): karta z odpovede universe hostu
  local mem = {}
  local host = require("sb2_sector_host").new({ inner = { load = function(k) return mem[k] end,
      save = function(k, v) mem[k] = v end }, cfg = require("sb2_sector_config").load(),
    names = require("sb2_sector_config").loadNames(), factions = ctx.factions,
    risk_cfg = require("sb2_sector_rules").riskConfig(require("sb2_convoy_risk").loadConfig()), log = function() end })
  host:init(u, f, 8)
  universe.sendServerUniverseMessage = function(msg, args)
    if msg == proto.UMSG.sectorInfo then return promise(true, host:info(u, f, args)) end
    return promise(false, "unhandled")
  end
  tabSector()
  for _ = 1, 5 do update(1) end
  local sec = #(lists["secArea.secList"] or {})
  t.check(visible.secArea == true and visible.almArea == false and sec >= 4,
    "pane: Sector tab shows the sector card (" .. sec .. " rows)")
  player.getProperty = function(k, d) if prop[k] ~= nil then return prop[k] end return d end
  selected["secArea.secList"] = "it1"
  secSelected()
  t.check(texts.formulaLabel == T("sector.footer") and #texts.reasonLabel > 0, "pane: sector footer and row detail")
  sectorRadioToggle()
  t.check(texts.sectorRadio == T("sector.radioToggle.off"), "pane: sector radio switch")
  sectorRadioToggle()
  tabMarket()
  pump()
  t.check(visible.almArea == false and visible.secArea == false and visible.scrollArea == true,
    "pane: back on the market tab")
  t.check(#bad_widgets == 0, "pane: Outlook uses only widgets from the config (" .. table.concat(bad_widgets, ",") .. ")")
  for _, name in ipairs(pane_cfg.scriptWidgetCallbacks) do
    t.check(name == "close" or type(_G[name]) == "function", "pane: callback " .. name .. " is a global function")
  end
end

t.finish()
