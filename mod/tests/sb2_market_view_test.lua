-- mod/tests/sb2_market_view_test.lua – filter, format, dovody (5.4) + sb2_station
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local sb2_config = require("sb2_config")
local view = require("sb2_market_view")
local station = require("sb2_station")
local ms = require("sb2_market_state")
local tags = require("sb2_economy_tags")

local cfg = sb2_config.load("/configs/sb2_economy.config")
local tc = sb2_config.load("/configs/sb2_economy_tags.config")
local sb2_i18n = require("sb2_i18n")
sb2_i18n.reset()
sb2_i18n.load("sk")
local reasons_cfg = { labels = sb2_i18n.section("reason") }
tags.validate(tc)

-- realne riadky z market state
local s = ms.new("st", {}, 10)
ms.ensureItem(s, "liquidwater", 5, tags.getItemParams("liquidwater", "food", tc, cfg))
ms.ensureItem(s, "corefragment", 30, tags.getItemParams("corefragment", "ore", tc, cfg))
ms.ensureItem(s, "titaniumbar", 12, tags.getItemParams("titaniumbar", "refined_metal", tc, cfg))
ms.recomputeAll(s, cfg)
ms.queueEvent(s, { type = "regional_event", label = "blockade_apex", magnitude = 0.30, day = 11, expires_day = 20, categories = { "*" } })
ms.dayTick(s, cfg, "seed")
ms.applyTransaction(s, "liquidwater", 150, true, cfg)
local rows = ms.breakdownRows(s, cfg)

t.check(#view.filterRows(rows, "all", false) == 3, "filter all keeps every row")
t.check(#view.filterRows(rows, "ore", false) == 1 and view.filterRows(rows, "ore", false)[1].item == "corefragment", "filter by category")
t.check(#view.filterRows(rows, nil, false) == 3, "nil category means all")
local changed = view.filterRows(rows, "all", true)
t.check(#changed >= 1, "changed-only keeps rows with non-zero delta")
for i = 1, #changed do t.check(changed[i].delta_pct ~= 0, "changed row " .. changed[i].item .. " has delta") end
t.check(table.concat(view.categories(rows), ",") == "food,ore,refined_metal", "categories sorted")

local fmt = "%-14s %5d %6.2f %+6.2f %6.2f %+4d%% %6d %+5d%%"
local line = view.formatRow(rows[1], fmt, 14)
t.check(string.find(line, "^corefragment ") ~= nil, "row starts with item name")
t.check(string.find(line, "%%") ~= nil, "row has percent columns")
local long = view.formatRow({ item = "averyveryverylongitemname", base = 1, m_local = 1, a_regional = 0, m_global = 1, p_pressure = 0, final = 1, delta_pct = 0 }, fmt, 14)
t.check(string.find(long, "^averyveryvery~") ~= nil, "long item name truncated with ~")
local cz = view.formatRow(rows[1], fmt, 14, "Úlomek jádra")
t.check(string.find(cz, "^Úlomek jádra   ", 1) ~= nil, "display name padded by characters, not bytes (got '" .. cz .. "')")
local czlong = view.formatRow(rows[1], fmt, 14, "Žluťoučký kůň úpěl")
t.check(string.find(czlong, "^Žluťoučký kůň~ ") ~= nil, "UTF-8 name truncated on a character boundary (got '" .. czlong .. "')")
local cell_fmts = { "%s", "%d", "%.2f", "%+.2f", "%.2f", "%+d%%", "%d", "%+d%%" }
local cells = view.formatCells({ item = "x", base = 100, m_local = 1.2, a_regional = -0.05, m_global = 1, p_pressure = 0.123,
  final = 113, delta_pct = -4 }, cell_fmts, 14, "Žluťoučký kůň úpěl")
t.check(#cells == 8 and cells[1] == "Žluťoučký kůň~" and cells[2] == "100" and cells[3] == "1.20" and cells[4] == "-0.05"
  and cells[6] == "+12%" and cells[7] == "113" and cells[8] == "-4%", "formatCells: one string per column, UTF-8 truncated name")
t.check(view.formatCells(rows[1], cell_fmts, 14)[1] == "corefragment", "formatCells: item id without display name")
t.expectError(function() view.formatCells(rows[1], { "%s" }, 14) end, "8 column formats", "formatCells: wrong format count is an error")
t.check(view.cleanName("^orange;Core Fragment^reset;", "corefragment") == "Core Fragment", "colour tags stripped")
t.check(view.cleanName(nil, "corefragment") == "corefragment" and view.cleanName("  ", "x") == "x", "missing name falls back to id")

-- ikona polozky z root.itemConfig
local FB = "/objects/sb2_market/sb2_item_unknown.png"
local function icon(cfg) return { view.itemIconPath(cfg, FB) } end
local r = icon({ directory = "/items/generic/crafting/", config = { inventoryIcon = "coalore.png" } })
t.check(r[1] == "/items/generic/crafting/coalore.png" and r[2] == true, "itemIconPath: relative icon joined with directory")
t.check(icon({ directory = "/items/x", config = { inventoryIcon = "a.png:default" } })[1] == "/items/x/a.png:default",
  "itemIconPath: directory without trailing slash, frame kept")
t.check(icon({ directory = "/items/x/", config = { inventoryIcon = "/interface/a.png" } })[1] == "/interface/a.png", "itemIconPath: absolute icon unchanged")
t.check(icon({ directory = "/d/", config = { inventoryIcon = { { image = "l1.png" }, { image = "l2.png" } } } })[1] == "/d/l1.png",
  "itemIconPath: drawable list uses the first layer")
r = icon(nil)
t.check(r[1] == FB and r[2] == false, "itemIconPath: unknown item -> fallback")
t.check(icon({ directory = "/d/", config = {} })[1] == FB and icon({ config = { inventoryIcon = "a.png" } })[1] == FB
  and icon({ directory = "/d/", config = { inventoryIcon = "" } })[1] == FB and icon({ directory = "/d/", config = { inventoryIcon = {} } })[1] == FB,
  "itemIconPath: missing icon / directory -> fallback")
t.check(view.iconScale({ 16, 16 }, 16) == nil and view.iconScale({ 12, 14 }, 16) == nil and view.iconScale(nil, 16) == nil,
  "iconScale: icons up to 16 px keep their size")
t.check(view.iconScale({ 16, 24 }, 16) == 16 / 24 and view.iconScale({ 32, 8 }, 16) == 0.5, "iconScale: longer side fitted to 16 px")

local lines = view.reasonLines({ { label = "blockade_apex", delta_pct = 30 }, { label = "player_pressure", delta_pct = -8 }, { label = "mystery", delta_pct = 3 } }, reasons_cfg.labels, "%+d%% %s", sb2_i18n.section("faction"))
t.check(lines[1] == "+30% Blokáda Apex", "prefix label + translated dynamic suffix (got '" .. lines[1] .. "')")
t.check(view.reasonLines({ { label = "blockade_zzz", delta_pct = 1 } }, reasons_cfg.labels)[1] == "+1% Blokáda zzz", "unknown suffix shown raw")
t.check(lines[2] == "-8% Hráčsky tlak (24h)", "known label translated (sk, diacritics)")
t.check(lines[3] == "+3% mystery", "unknown label shown raw, not hidden")
t.check(#view.reasonLines(nil, reasons_cfg.labels) == 0, "nil reasons gives empty list")

-- KI-007: dovod z eventu ({key, params}) sa prelozi cez formatReason + sb2_i18n.t (en/sk/cs)
local fe = require("sb2_faction_economy")
local war_reason = { key = "faction_econ.war", params = { { i18n = "faction.apex" }, { i18n = "faction.floran" } } }
local war_rows = { { label = "war_apex_floran", delta_pct = 5, reason = war_reason } }
local expected = { en = "+5% War: Apex vs Floran", sk = "+5% Vojna: Apex proti Florani", cs = "+5% Válka: Apex proti Florani" }
for _, lang in ipairs({ "en", "sk", "cs" }) do
  sb2_i18n.reset()
  sb2_i18n.load(lang)
  local got = view.reasonLines(war_rows, sb2_i18n.section("reason"), "%+d%% %s", sb2_i18n.section("faction"), sb2_i18n.t)[1]
  t.check(got == expected[lang], "war reason text " .. lang .. " (got '" .. tostring(got) .. "')")
end
sb2_i18n.reset()
sb2_i18n.load("sk")
t.check(view.reasonLines({ { label = "war_apex_floran", delta_pct = 5 } }, sb2_i18n.section("reason"), "%+d%% %s", sb2_i18n.section("faction"), sb2_i18n.t)[1] == "+5% war_apex_floran",
  "no reason on row falls back to legacy label lookup (raw label)")
t.expectError(function() view.reasonLines(war_rows, sb2_i18n.section("reason")) end, "translate", "reason without translate function errors")
-- end-to-end: market state nesie dovod eventu az do riadku breakdownu
local sw = ms.new("st_war", {}, 10)
ms.ensureItem(sw, "liquidwater", 5, tags.getItemParams("liquidwater", "food", tc, cfg))
ms.recomputeAll(sw, cfg)
ms.queueEvent(sw, { type = "global_event", label = "war_apex_floran", magnitude = 1.05, day = 11, expires_day = 20, categories = { "*" }, reason = war_reason })
ms.dayTick(sw, cfg, "seed")
local war_line = view.reasonLines(ms.breakdownRows(sw, cfg)[1].top_reasons, sb2_i18n.section("reason"), "%+d%% %s", sb2_i18n.section("faction"), sb2_i18n.t)
t.check(#war_line >= 1 and string.find(war_line[1], "Vojna: Apex proti Florani", 1, true) ~= nil, "breakdown row shows resolved war reason (got '" .. tostring(war_line[1]) .. "')")

-- sb2_station
t.check(station.resolveStationId("outpost_terramart_01", "x") == "outpost_terramart_01", "explicit id wins")
t.check(station.resolveStationId(nil, "CelestialWorld:12:34:5:6") == "CelestialWorld_12_34_5_6", "world id sanitized")
t.check(station.resolveStationId("", "InstanceWorld:outpost:-:-") == "InstanceWorld_outpost_-_-", "empty explicit falls back, dash kept")
t.expectError(function() station.resolveStationId(nil, nil) end, "neither", "no id at all errors")
t.check(station.systemKey({ 12, 34, 5 }) == "system_12_34_5" and station.systemKey(nil) == "system_unknown", "system key from coords")

-- ---- citatelnost terminalu: metrika fontu, orezanie, zalomenie, cisla, farby, detail (2026-12-30) ----
local pane_ui = SB2_TEST_CONFIGS["/objects/sb2_market/sb2_market_pane.config"].sb2
local m = view.newMetrics(pane_ui.textMetrics)
t.check(math.abs(view.textWidth("il", m) - 4 * m.slack) < 1e-9 and math.abs(view.textWidth("^red;mW^reset;", m) - 12 * m.slack) < 1e-9,
  "textWidth: per-glyph widths, color codes have no width")
t.check(math.abs(view.textWidth("ěď", m) - (5.33 + 6.67) * m.slack) < 1e-9, "textWidth: UTF-8 glyphs from the table")
t.check(view.fitText("short", 100, m) == "short", "fitText: text that fits is unchanged")
local cut = view.fitText("Nedostatek: Lékárnička na stanici Fenrir hub", 80, m)
t.check(cut:sub(-2) == ".." and view.textWidth(cut, m) <= 80 and #cut < 40, "fitText: cut to the pixel budget, ends with ..")
t.check(view.fitText("^red;abcdefghijklmnopqrstuvwxyz^reset;", 40, m):sub(1, 5) == "^red;", "fitText: color code kept")
t.expectError(function() view.newMetrics({ widths = {} }) end, "default", "newMetrics: missing default is an error")
t.expectError(function() view.newMetrics({ default = 5, widths = { { "x", 2 } } }) end, "entry", "newMetrics: bad entry is an error")
local wl = view.wrapText("den 165: Nedostatek: Lékárnička na stanici Fenrir hub (index nabídky 0.29)", 120, m, "    < ", "      ")
t.check(#wl >= 2 and wl[1]:sub(1, 6) == "    < " and wl[2]:sub(1, 6) == "      " and wl[2]:sub(7, 7) ~= " ", "wrapText: hanging indent on wrapped lines")
for i = 1, #wl do t.check(view.textWidth(wl[i], m) <= 120, "wrapText: line " .. i .. " fits") end
t.check(table.concat(view.wrapText("a b", 100, m), "|") == "a b" and #view.wrapText("", 100, m) == 1, "wrapText: short text and empty text")
local long = view.wrapText("xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx", 50, m)
t.check(#long > 1 and view.textWidth(long[1], m) <= 50, "wrapText: a word longer than the line is split")
t.check(view.formatInt(125000, " ") == "125 000" and view.formatInt(999, ",") == "999" and view.formatInt(1200, ",") == "1,200"
  and view.formatInt(-1234567, ".") == "-1.234.567" and view.formatInt(12.6, " ") == "13", "formatInt: thousands separator")
local function tr(key, ...) return string.format(({ ["num.pct"] = "%s %%", ["market.pressureReason"] = "Tlak (%s)", ["market.noReasons"] = "-" })[key] or key, ...) end
t.check(view.formatPct(30, tr, true) == "+30 %" and view.formatPct(-4, tr, true) == "-4 %" and view.formatPct(0, tr, true) == "0 %",
  "formatPct: sign, zero unsigned")
local colors = { up = "^U;", down = "^D;", flat = "^F;" }
t.check(view.colorize("x", 1, colors) == "^U;x^reset;" and view.colorize("x", -1, colors) == "^D;x^reset;"
  and view.colorize("x", 0, colors) == "^F;x^reset;" and view.colorize("x", 0, { up = "", down = "" }) == "x",
  "colorize: red = up, green = down, flat neutral")
-- detail: hracsky tlak zluceny (bez duplicitneho riadku), meno v zatvorke
local prow = { item = "titaniumore", base = 120, final = 189, p_pressure = 0.04, pressure_player = "Gamma", top_reasons = {
  { label = "blockade_apex", delta_pct = 30 }, { label = "player_pressure", delta_pct = 4 }, { label = "jitter", delta_pct = 1 } } }
local dr = view.detailReasons(prow, reasons_cfg.labels, sb2_i18n.section("faction"), tr)
t.check(#dr == 3 and dr[2].text == "Tlak (Gamma)" and dr[2].delta_pct == 4, "detailReasons: player pressure merged with the player name")
prow.top_reasons = { { label = "blockade_apex", delta_pct = 30 }, { label = "trade_flow", delta_pct = -12 }, { label = "war", delta_pct = 8 } }
dr = view.detailReasons(prow, reasons_cfg.labels, sb2_i18n.section("faction"), tr)
t.check(#dr == 4 and dr[1].delta_pct == 30 and dr[2].delta_pct == -12 and dr[4].text == "Tlak (Gamma)",
  "detailReasons: pressure outside the top reasons is added, sorted by |delta|")
prow.pressure_player = nil
dr = view.detailReasons(prow, reasons_cfg.labels, {}, tr)
t.check(dr[4].text == reasons_cfg.labels.player_pressure, "detailReasons: unknown player -> generic label")
t.check(#view.detailReasons({ top_reasons = {} }, reasons_cfg.labels, {}, tr) == 0, "detailReasons: no reasons")
t.expectError(function() view.detailReasons(prow, reasons_cfg.labels, {}) end, "translate", "detailReasons: translate required")
local cells = view.marketCells({ item = "x", base = 12500, final = 125000, delta_pct = -3, m_local = 1.18, a_regional = 0.3,
  m_global = 1, p_pressure = -0.05 }, { translate = tr, metrics = m, colors = colors, thousands = " ",
  name = "Žluťoučký kůň úpěl ďábelské ódy", name_px = 80, reason_text = "Blokáda Apex" })
t.check(cells.final == "125 000" and cells.base == "12 500" and cells.change == "^U;+900 %^reset;" and cells.delta == "^D;-3 %^reset;"
  and cells.mloc == "^U;1.18^reset;" and cells.areg == "^U;+30 %^reset;" and cells.mglob == "^F;1.00^reset;"
  and cells.press == "^D;-5 %^reset;" and cells.reason == "Blokáda Apex" and cells.name:sub(-2) == "..",
  "marketCells: thousands, colored change vs base / per day / factors, truncated name")
t.check(view.marketCells({ item = "y", base = 10, final = 10, delta_pct = 0, m_local = 1, a_regional = 0, m_global = 1, p_pressure = 0 },
  { translate = tr, metrics = m, colors = colors }).reason == "-", "marketCells: no reason -> '-'")
t.check(view.marketCells({ item = "rawsteak", base = 4, final = 4, delta_pct = 0.3, m_local = 1.06, a_regional = 0, m_global = 1, p_pressure = 0 },
  { translate = tr, metrics = m, colors = colors, reason_text = "Nedostatek" }).reason == "-", "marketCells: unchanged shown price -> no reason (steak 4 -> 4)")

-- stationCoordinate: id nebeskeho sveta -> koordinat pre celestial.planetName
do
  local c = view.stationCoordinate("CelestialWorld_-892964345_-59075223_-284841483_10")
  t.check(c ~= nil and c.location[1] == -892964345 and c.location[3] == -284841483 and c.planet == 10 and c.satellite == 0, "planet station id parsed")
  local m = view.stationCoordinate("CelestialWorld_1_2_3_4_2")
  t.check(m ~= nil and m.planet == 4 and m.satellite == 2, "moon station id parsed")
  t.check(view.stationCoordinate("world_aaaa") == nil and view.stationCoordinate("CelestialWorld_1_x_3_4") == nil and view.stationCoordinate(nil) == nil, "other ids -> nil")
end
t.finish()
