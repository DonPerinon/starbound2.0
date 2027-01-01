-- mod/tests/sb2_map_marks_test.lua – mena, udalosti a konvoje na mape (docs/galaxy-map.md, P2)
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local M = require("sb2_map_layers")
local marks = require("sb2_map_marks")
local tooltip = require("sb2_map_tooltip")
local i18n = require("sb2_i18n")
local faction_state = require("sb2_faction_state")

local cfg = SB2_TEST_CONFIGS["/configs/sb2_map.config"]
local fcfg = SB2_TEST_CONFIGS["/configs/sb2_factions.config"]
i18n.reset()
i18n.load("en")
M.validateConfig(cfg)

-- fixture zrkadla: apex a human vo vojne sa dotykaju, sporny system medzi nimi, blokada na apex
local function fixture()
  local state = faction_state.new(100, fcfg)
  local stations = {}
  local function add(id, x, y, row)
    stations[#stations + 1] = { station_id = id, world_coords = { x, y, 0 } }
    state.influence[id] = row
  end
  add("A", 0, 0, { apex = 0.7 })
  add("B", 32, 0, { human = 0.7 })
  add("C", 20, 24, { apex = 0.45, human = 0.40 })
  state.factions.apex.at_war_with = "human"; state.factions.apex.war_days = 6
  state.factions.human.at_war_with = "apex"; state.factions.human.war_days = 6
  faction_state.addEvent(state, { type = "blockade", faction = "human", target_station = "A",
    regional_key = "system_0_0_0", started_day = 95, expires_day = 104 })
  return { state = state, stations = stations, day = 100 }
end

local convoys = {
  ["c/c1"] = { s = "A", d = "B", f = "apex", c = "ore", a = 98, r = 102, k = 4 },
  ["c/c2"] = { s = "B", d = "A", f = "human", c = "food", a = 99, r = 103, k = 10, b = "apex",
    rs = { { s = "blockade", f = "apex", p = 9 } } },
  ["c/c3"] = { s = "A", d = "C", f = "apex", c = "fuel", a = 100, r = 101, k = 16,
    rs = { { s = "war", f = "human", p = 7 } } },
  ["c/c4"] = { s = "C", d = "B", f = "human", c = "ore", a = 96, r = 99, k = 9, x = "l" },
  ["c/done"] = { s = "B", d = "C", f = "human", c = "ore", a = 95, r = 97 },
  ["c/bad"] = { s = "A" },
  ["c/ghost"] = { s = "A", d = "nowhere", c = "ore", a = 100, r = 102 },
}
local names = { A = "Alpha I", B = "Beta II", C = "Gamma III" }
local all = { factions = true, conflicts = true, trade = true }
local function build(active, extra)
  local opts = { active = active or all, fcfg = fcfg, translate = i18n.t, scale = 3, convoys = convoys,
    economy_day = 100, station_name = function(id) return names[id] end }
  for k, v in pairs(extra or {}) do opts[k] = v end
  return M.build(fixture(), nil, cfg, opts)
end
local function layer(b, name)
  for _, l in ipairs(b.layers) do if l.name == name then return l.spec end end
  return nil
end
local function label(b, part)
  for _, l in ipairs((layer(b, M.LABEL_LAYER) or { labels = {} }).labels) do
    if l.lines[1][1]:find(part, 1, true) then return l end
  end
  return nil
end

-- mena
t.check(marks.cleanName("^orange;Alpha^reset; I ", 16) == "Alpha I", "cleanName: colour codes stripped")
t.check(marks.cleanName("Abcdefghijklmnopqrst", 10) == "Abcdefgh..", "cleanName: long names truncated")
t.check(marks.cleanName("Žltá Hviezda Ďaleká", 8) == "Žltá H..", "cleanName: truncation keeps UTF-8 characters")
t.check(marks.cleanName("^red;", 8) == nil and marks.cleanName(nil, 8) == nil, "cleanName: nothing left = nil")

local b = build()
local grid = b.grid
local function valueAt(ux, uy)
  local i, j = math.floor(ux / grid.size) - grid.i0, math.floor(uy / grid.size) - grid.j0
  if i < 0 or j < 0 or i >= grid.w or j >= grid.h then return 0 end
  return grid.values[j * grid.w + i + 1]
end
local apex, human = label(b, "Apex"), nil
for _, l in ipairs(layer(b, M.LABEL_LAYER).labels) do
  if l.lines[1][1] == "Apex" then apex = l elseif l.lines[1][1] == "Human" then human = l end
end
t.check(apex ~= nil and human ~= nil, "names: one faction label per territory")
t.check(valueAt(apex.at[1], apex.at[2]) == valueAt(0.5, 0.5) and valueAt(human.at[1], human.at[2]) == valueAt(32.5, 0.5),
  "names: faction label anchored in a cell of its own region")

-- dve oddelene oblasti = dva popisky; tvar U: bunka popisku patri oblasti, aj ked tazisko nie
local u = { i0 = 0, j0 = 0, w = 5, h = 3, size = 2 }
local values = { 1, 1, 1, 1, 1, 1, 0, 0, 0, 1, 1, 0, 2, 0, 1 }
local regions = marks.regions(u, values, { [1] = true, [2] = true }, 1)
t.check(#regions == 2 and values[regions[1].cell.index] == 1 and values[regions[2].cell.index] == 2,
  "regions: label cell belongs to the region even when the centroid does not")
t.check(#marks.regions(u, values, { [1] = true, [2] = true }, 2) == 1, "regions: tiny regions have no label")
t.check(#marks.regions(u, { 1, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 }, { [1] = true }, 1) == 2,
  "regions: one per contiguous area")

local station = label(b, "Beta II")
t.check(station ~= nil and station.at[1] == 32 and station.at[2] == 0 and station.offset[2] < 0,
  "names: station name under its star")
t.check(label(build(all, { scale = 1 }), "Alpha I") == nil, "names: no station names below name_min_scale")
local anon = build(all, { station_name = function() return nil end })
t.check(label(anon, "Alpha") == nil and anon.stats.station_names == 0, "names: unknown names are left out")
local boxes = {}
local overlap = false
for _, l in ipairs(layer(b, M.LABEL_LAYER).labels) do
  if l.lines[1][1]:find("blockade", 1, true) == nil and l.lines[1][1]:find("WAR", 1, true) == nil then
    local x, y, w = l.at[1] * 3 + l.offset[1], l.at[2] * 3 + l.offset[2], marks.labelWidth(l.lines[1][1])
    for _, o in ipairs(boxes) do
      if x < o.x + o.w and o.x < x + w and math.abs(y - o.y) < 12 then overlap = true end
    end
    boxes[#boxes + 1] = { x = x, y = y, w = w }
  end
end
t.check(not overlap, "names: name labels do not overlap")
local crowd = {}
for i = 1, 5 do crowd[i] = { label = { at = { 0, 0 }, offset = { 0, 0 }, lines = { { "Name", 1 } } }, shifts = { 0 } } end
local placed = {}
t.check(marks.placeNames(placed, crowd, 3, 64) == 4 and #placed == 1, "names: overlapping candidates are hidden")
placed = {}
t.check(marks.placeNames(placed, { crowd[1] }, 3, 0) == 1 and #placed == 0, "names: label limit respected")

-- udalosti
local terr = layer(b, M.TERRITORY_LAYER)
t.check(#terr.rings == 1 and terr.rings[1].at[1] == 0 and terr.rings[1].at[2] == 0, "events: blockade ring on the system")
t.check(terr.cells.patterns["255"] ~= nil and valueAt(20.5, 24.5) == 255, "events: contested cells are a checker")
local war_color = terr.rings[1].color
local front, contested_front = false, false
for _, r in ipairs(terr.cells.borders) do
  if r.color == war_color and r.width == 2 then
    if r.a == 255 and r.b == "*" then contested_front = true else front = true end
  end
end
t.check(front and contested_front, "events: red 2 px front line, contested ground of the warring pair outlined")
local war_cells = 0
for _, s in ipairs(b.fallback.segments) do
  if s.color == war_color and s.dir == "v" and s.at >= 12 and s.at <= 20 then war_cells = war_cells + 1 end
end
t.check(war_cells > 0, "events: front line runs between the two territories")

-- konvoje
local routes = layer(b, M.ROUTE_LAYER)
t.check(routes ~= nil and routes.z == "over" and b.stats.convoys_bad == 1 and b.stats.convoys_unplaced == 1,
  "convoys: route layer, broken and unplaceable records counted")
t.check(#b.routes == 3, "convoys: one route per pair of systems, delivered convoys left out")
local function rgb(spec, i) local c = spec.palette[i + 1]; return c[1] .. "," .. c[2] .. "," .. c[3] end
local function lineBetween(x0, y0, x1, y1)
  for i, l in ipairs(routes.lines) do
    if l.from[1] == x0 and l.from[2] == y0 and l.to[1] == x1 and l.to[2] == y1 then return l, i - 1 end
  end
end
local ab, abi = lineBetween(0, 0, 32, 0)
local ac = lineBetween(0, 0, 20, 24)
local cb = lineBetween(20, 24, 32, 0)
t.check(ab and ac and cb, "convoys: lines join origin and destination")
t.check(rgb(routes, ab.color) == "214,176,40", "convoys: medium risk is amber (worst convoy of the route)")
t.check(rgb(routes, ac.color) == "196,44,30", "convoys: high risk is red")
t.check(rgb(routes, cb.color) == "88,88,88", "convoys: a lost route is grey")
t.check(ab.trim == cfg.route_trim_px and ab.dash[1] == 4, "convoys: dashed and trimmed around stars")
local ts = {}
for _, d in ipairs(routes.dots) do
  if d.line == abi and d.size == 5 then ts[#ts + 1] = d.t end
end
table.sort(ts)
t.check(#ts == 2 and math.abs(ts[1] - 0.625) < 1e-9 and math.abs(ts[2] - 0.625) < 1e-9,
  "convoys: dot at the progress position, reversed for the opposite direction")
t.check(marks.progress({ a = 100, r = 100 }, 100) == 0.5 and marks.progress({ a = 100, r = 101 }, 200) == 1,
  "convoys: progress is clamped")
t.check(marks.riskLevel(nil, cfg) == 1 and marks.riskLevel(8, cfg) == 2 and marks.riskLevel(15, cfg) == 3,
  "convoys: risk levels from the config")
t.check(#b.raids == 1 and b.raids[1].station_id == "B" and b.stats.raids == 1, "raids: mark at the destination of a lost convoy")
local x_lines = 0
for _, l in ipairs(routes.lines) do
  if l.width == 2 and l.from[1] > 32 and l.from[1] < 36 and l.from[2] > 0 then x_lines = x_lines + 1 end
end
t.check(x_lines == 2, "raids: small cross up and right of the station")

-- kotva
local anchored = build(all, { anchor = { 2, -2 } })
local al = layer(anchored, M.ROUTE_LAYER).lines[1]
t.check(al.from[1] == routes.lines[1].from[1] - 2 and al.from[2] == routes.lines[1].from[2] + 2,
  "anchor: lines are relative to the same anchor as the territory")
t.check(anchored.routes[1].from[1] == b.routes[1].from[1], "anchor: hover routes stay absolute")

-- prepinace
local off = build({ factions = true, conflicts = true })
t.check(off.stats.dots == 0 and #off.routes == 0 and off.stats.raids == 1, "toggle trade off: only the raid mark stays")
local only_trade = build({ trade = true })
t.check(layer(only_trade, M.TERRITORY_LAYER) == nil and layer(only_trade, M.ROUTE_LAYER) ~= nil
  and only_trade.stats.raids == 0 and label(only_trade, "Alpha I") ~= nil, "toggle trade only: routes and station names")
local quiet = build({ factions = true })
t.check(layer(quiet, M.ROUTE_LAYER) == nil and layer(quiet, M.TERRITORY_LAYER).rings == nil, "toggle factions only: no events")
t.check(#build({}).layers == 0, "toggle all off: nothing")

-- hover trasy a tooltip
local r = marks.routeAt(b.routes, 16, 0.8, cfg.route_hover_units)
t.check(r ~= nil and r.to[1] == 32 and r.to[2] == 0, "hover: nearest route within range")
t.check(marks.routeAt(b.routes, 16, -9, cfg.route_hover_units) == nil, "hover: nothing far from the routes")
local topts = { fcfg = fcfg, cfg = cfg, translate = i18n.t, station_name = function(id) return names[id] end }
local text = {}
for _, row in ipairs(tooltip.routeRows(r, topts)) do text[#text + 1] = row.text end
text = table.concat(text, " | ")
t.check(text:find("Convoy Beta II -> Alpha I", 1, true) and text:find("Delayed by Apex blockade", 1, true)
  and text:find("Raid risk 10 %: blockade (Apex)", 1, true), "route tooltip: who, cargo and reason (" .. text .. ")")
local panel = tooltip.panel(tooltip.routeRows(r, topts), cfg)
t.check(panel.background.type == "background" and panel.sb2_row1 ~= nil, "route tooltip: own panel")
t.check(tooltip.panel({}, cfg) == nil, "route tooltip: no rows, no panel")
local rows = tooltip.rows(b, "system_32_0_0", { active = all, fcfg = fcfg, cfg = cfg, translate = i18n.t,
  station_name = function(id) return names[id] end })
local joined = {}
for _, row in ipairs(rows) do joined[#joined + 1] = row.text end
joined = table.concat(joined, " | ")
t.check(joined:find("Raided: convoy from Gamma III", 1, true) and joined:find("Stations: Beta II", 1, true)
  and joined:find("Convoy ", 1, true), "system tooltip: raid, convoy and station names (" .. joined .. ")")
t.check(#rows <= cfg.tooltip_max_rows, "system tooltip: row limit")

-- fallback primitiva
local screen, dropped = marks.screenMarks(b.fallback.marks, { 20, 8 }, 3, { 394, 321 }, 800)
t.check(#screen.lines == b.stats.lines and #screen.rects > 0 and #screen.texts > 0 and dropped == 0,
  "fallback: lines, dots, ring and names converted to canvas px")
screen, dropped = marks.screenMarks(b.fallback.marks, { 20, 8 }, 3, { 394, 321 }, 2)
t.check(dropped > 0, "fallback: call limit reports dropped marks")

-- limity: velke mnozstvo konvojov neprekroci limity enginu
local many = {}
for i = 1, 200 do many["c/m" .. i] = { s = "A", d = "B", c = "ore", a = 99, r = 103 } end
local mb = build(all, { convoys = many })
t.check(mb.stats.dots <= M.LIMITS.dots and mb.stats.routes_hidden > 0, "limits: dots are capped and counted")

-- orezanie: daleky ciel nesmie roztiahnut vrstvu tras mimo okna (raster F14 max 4096^2 px)
local far = { ["c/far"] = { s = "A", d = "F", f = "apex", c = "ore", a = 99, r = 103 } }
local view = fixture()
view.stations[#view.stations + 1] = { station_id = "F", world_coords = { 500000, 0, 0 } }
local win = { -60, -60, 60, 60 }
local fb = M.build(view, nil, cfg, { active = all, fcfg = fcfg, translate = i18n.t, scale = 3, convoys = far,
  economy_day = 100, window = win })
local fl = layer(fb, M.ROUTE_LAYER).lines[1]
t.check(fl.from[1] == 0 and math.abs(fl.to[1] - 60) < 1e-6 and fl.to[2] == 0, "clip: route line ends at the window")
t.check(fb.stats.dots == 0 and fb.stats.dots_outside == 1, "clip: dot outside the window is not drawn")
t.check(fb.routes[1].to[1] == 500000, "clip: hover keeps the whole route")
far["c/far"].a, far["c/far"].r = 100, 100000
fb = M.build(view, nil, cfg, { active = all, fcfg = fcfg, translate = i18n.t, scale = 3, convoys = far,
  economy_day = 100, window = win })
local dot = layer(fb, M.ROUTE_LAYER).dots[1]
t.check(dot and math.abs(dot.t * 60 - 500000 * marks.progress(far["c/far"], 100)) < 1e-6,
  "clip: dot keeps its place on the shortened line")
t.check(marks.clip(0, 0, 10, 0, { 20, -1, 30, 1 }) == nil and marks.clip(0, 5, 10, 5, { 0, 0, 10, 1 }) == nil,
  "clip: segment outside")
local crossing = marks.screenMarks({ lines = { { from = { -1000, 0 }, to = { 1000, 0 }, color = { 1, 1, 1 },
  width = 1, trim = 0 } }, boxes = {}, texts = {} }, { 0, 0 }, 3, { 394, 320 }, 10)
t.check(#crossing.lines == 1 and math.abs(crossing.lines[1].from[1]) < 1e-6 and math.abs(crossing.lines[1].to[1] - 394) < 1e-6,
  "fallback: a line crossing the canvas with both ends outside is clipped, not dropped")

-- tooltip: prepad pri druhej stanici systemu a neznamy nazov
local two = tooltip.rows({ summary = { k = { shares = {}, blockades = {}, station_ids = { "X", "Y" } } }, wars = {},
  convoys_by_system = { k = { { lost = true, from = "Z", to = "Y", arrive_day = 3, pct = 0, level = 1 } } } }, "k",
  { active = { conflicts = true }, fcfg = fcfg, cfg = cfg, translate = i18n.t })
t.check(two[1] and two[1].text:find("Raided: convoy from unknown station", 1, true) ~= nil,
  "system tooltip: raid on any station of the system, unknown names have a placeholder")

-- nahlad pre test v hre
local stars = {}
for i = 0, 40 do
  stars[#stars + 1] = { location = { -892964345 + (i % 7) * 9, -59075223 + math.floor(i / 7) * 9, -1234 } }
end
local pv = marks.preview(stars, { -892964345 + 20, -59075223 + 20 }, fcfg)
t.check(pv ~= nil and #pv.view.stations == 4, "preview: four real stars")
local built = M.build(pv.view, nil, cfg, { active = all, fcfg = fcfg, translate = i18n.t, scale = 3,
  convoys = pv.convoys, economy_day = pv.economy_day,
  anchor = { -892964344, -59075224 }, window = { -892964500, -59075400, -892964200, -59075000 } })
t.check(built.stats.rings == 1 and built.stats.raids == 1 and built.stats.lines >= 6 and built.stats.dots >= 4
  and built.stats.convoys_bad == 0, "preview: blockade, raid, routes and dots (" .. built.stats.lines .. ")")
t.check(marks.preview({ stars[1], stars[2] }, { 0, 0 }, fcfg) == nil, "preview: too few stars = nil")

-- meranie: 60 stanic a 64 konvojov v okne
local state = faction_state.new(100, fcfg)
local big, many_c = {}, {}
for i = 1, 60 do
  local sid = "S" .. i
  big[i] = { station_id = sid, world_coords = { (i % 10) * 24 - 120, math.floor(i / 10) * 24 - 70, 0 } }
  state.influence[sid] = (i % 10 < 5) and { apex = 0.7 } or { human = 0.7 }
end
state.factions.apex.at_war_with, state.factions.apex.war_days = "human", 3
state.factions.human.at_war_with, state.factions.human.war_days = "apex", 3
for i = 1, 64 do
  many_c["c/p" .. i] = { s = "S" .. (i % 60 + 1), d = "S" .. ((i * 7) % 60 + 1), c = "ore", f = "apex",
    a = 99, r = 103, k = i % 20 }
end
local started = os.clock()
for _ = 1, 10 do
  M.build({ state = state, stations = big, day = 100 }, nil, cfg, { active = all, fcfg = fcfg, translate = i18n.t,
    scale = 3, convoys = many_c, economy_day = 100, window = { -131, -107, 131, 107 },
    station_name = function(id) return id end })
end
print(string.format("      measured: 60 stations, 64 convoys, war, names: build %.1f ms", (os.clock() - started) * 100))

t.finish()
