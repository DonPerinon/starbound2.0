-- mod/tests/sb2_map_layers_test.lua – vrstvy mapy galaxie (docs/galaxy-map.md 10.1)
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local M = require("sb2_map_layers")
local i18n = require("sb2_i18n")
local faction_state = require("sb2_faction_state")

local cfg = SB2_TEST_CONFIGS["/configs/sb2_map.config"]
local fcfg = SB2_TEST_CONFIGS["/configs/sb2_factions.config"]
i18n.reset()
i18n.load("cs")

local function copy(v)
  if type(v) ~= "table" then return v end
  local out = {}
  for k, x in pairs(v) do out[k] = copy(x) end
  return out
end

-- config
t.check(M.validateConfig(cfg) == cfg, "config: shipped sb2_map.config is valid")
local bad = copy(cfg); bad.schema_version = 2
t.expectError(function() M.validateConfig(bad) end, "schema_version", "config: wrong schema version")
bad = copy(cfg); bad.cell_units = 0
t.expectError(function() M.validateConfig(bad) end, "cell_units", "config: cell_units must be > 0")
bad = copy(cfg); bad.colors.war = { 1, 2 }
t.expectError(function() M.validateConfig(bad) end, "colors.war", "config: bad color")
bad = copy(cfg); bad.layers[2].id = "factions"
t.expectError(function() M.validateConfig(bad) end, "layer #2", "config: duplicate layer id")

-- farby
local c = M.factionColors({ color = { 200, 100, 50 } }, cfg)
t.check(c.fill[1] == 60 and c.fill[2] == 30 and c.fill[3] == 15 and c.fill[4] == 255, "colors: fill is 30 % of the faction color")
t.check(c.edge[1] == 124 and c.edge[2] == 62 and c.edge[3] == 31, "colors: edge is 62 %")
c = M.factionColors({ color = { 200, 100, 50 }, map_fill = { 1, 2, 3 }, map_edge = { 4, 5, 6 } }, cfg)
t.check(c.fill[3] == 3 and c.edge[1] == 4, "colors: map_fill / map_edge override")
t.expectError(function() M.factionColors({ color = { 1 } }, cfg) end, "color", "colors: faction without color")

-- kontrolujuca frakcia
local k = M.classify({ apex = 0.6, human = 0.2 }, 0.4, cfg)
t.check(k.owner == "apex" and not k.contested, "classify: owner above sphere threshold")
k = M.classify({ apex = 0.3, human = 0.1 }, 0.4, cfg)
t.check(k.owner == nil and not k.contested and k.first == "apex", "classify: below threshold = neutral")
k = M.classify({ floran = 0.45, human = 0.40 }, 0.4, cfg)
t.check(k.contested and k.owner == nil and k.first == "floran" and k.second == "human", "classify: contested")
k = M.classify({ floran = 0.6, human = 0.2 }, 0.4, cfg)
t.check(not k.contested, "classify: second below contested_min")

-- znalosti
t.check(M.knowledge("public", nil, 10, 5).level == "public", "knowledge: factions and conflicts are public")
t.check(M.knowledge("market", 8, 10, 5).level == "fresh" and M.knowledge("market", 8, 10, 5).age == 2, "knowledge: fresh market data")
t.check(M.knowledge("market", 4, 10, 5).level == "stale", "knowledge: older than stale_days")
t.check(M.knowledge("market", nil, 10, 5).level == "unknown", "knowledge: never seen")
t.expectError(function() M.knowledge("rumour", 1, 2, 3) end, "unknown knowledge kind", "knowledge: unknown kind")
local vis = M.visibleConvoys({ c1 = { s = "a", d = "x" }, c2 = { s = "x", d = "y" }, c3 = { s = "y", d = "b" } },
  { a = true, b = true })
t.check(#vis == 2 and vis[1] == "c1" and vis[2] == "c3", "knowledge: convoy visible only with a known end")

-- segmenty okrajov na malej mriezke 3x2: AAB / A.B
local grid = { i0 = 10, j0 = 20, w = 3, h = 2, size = 2 }
local values = { 1, 0, 2, 1, 1, 2 }
local rules = { { a = 1, b = 2, color = 9, width = 2 }, { a = 1, b = "*", color = 3, width = 1 },
  { a = 2, b = "*", color = 4, width = 1 } }
local segs = M.borderSegments(grid, values, rules)
local function find(dir, at, color, inward)
  local out = {}
  for _, s in ipairs(segs) do
    if s.dir == dir and s.at == at and s.color == color and (inward == nil or s.inward == inward) then out[#out + 1] = s end
  end
  return out
end
local left = find("v", 20, 3)
t.check(#left == 1 and left[1].from == 40 and left[1].to == 44 and left[1].inward == 1, "segments: straight edge merged into one")
t.check(#find("v", 24, 9, -1) == 1 and #find("v", 24, 9, 1) == 1, "segments: war edge has 1 px on each side")
t.check(find("v", 24, 9, -1)[1].width == 1 and find("v", 24, 9, 1)[1].width == 1, "segments: war width 2 split 1 + 1")
local bottom = find("h", 40, 3)
t.check(#bottom == 1 and bottom[1].from == 20 and bottom[1].to == 22, "segments: interrupted by the empty cell")

-- F14 pravidlo zaokruhlenia a orezanie
local colors = { { 0, 0, 0, 0 }, { 10, 20, 30, 255 } }
local one = { { dir = "v", at = 0, from = 0, to = 4, inward = 1, color = 1, width = 1 },
  { dir = "v", at = 2, from = 0, to = 4, inward = -1, color = 1, width = 1 },
  { dir = "h", at = 1000, from = 0, to = 4, inward = 1, color = 1, width = 1 } }
local rects, dropped = M.screenRects(one, colors, { 0, 0 }, 3, { 394, 321 }, 800)
t.check(#rects == 2 and dropped == 0, "screenRects: offscreen segment culled")
t.check(rects[1].rect[1] == 197 and rects[1].rect[3] == 198 and rects[1].rect[2] == 161 and rects[1].rect[4] == 173,
  "screenRects: px = round(u*scale) + round(offset - origin*scale)")
t.check(rects[2].rect[1] == 202 and rects[2].rect[3] == 203, "screenRects: inward -1 lies left of the edge")
t.check(rects[1].color[2] == 20, "screenRects: color from the palette")
rects, dropped = M.screenRects(one, colors, { 0, 0 }, 3, { 394, 321 }, 1)
t.check(#rects == 1 and dropped == 1, "screenRects: call cap reports dropped segments")

-- ---- build ----
-- dekoder base64 pre kontrolu buniek
local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function decode(s)
  local out = {}
  for i = 1, #s, 4 do
    local v, pad = 0, 0
    for k2 = 0, 3 do
      local ch = s:sub(i + k2, i + k2)
      if ch == "=" then pad = pad + 1; v = v * 64 else v = v * 64 + (B64:find(ch, 1, true) - 1) end
    end
    local bytes = { math.floor(v / 65536), math.floor(v / 256) % 256, v % 256 }
    for b = 1, 3 - pad do out[#out + 1] = bytes[b] end
  end
  return out
end

-- rovnake pravidla ako validacia engine F14 (StarCanvasLayer.cpp)
local function checkSpec(spec)
  if spec.v ~= 1 or (spec.z ~= "under" and spec.z ~= "over") or #spec.palette > 64 then return "header" end
  local n = #spec.palette
  local function idx(i) return type(i) == "number" and i >= 0 and i < n end
  local cells = spec.cells
  if cells then
    local data = decode(cells.data)
    if #data ~= cells.w * cells.h then return "data size " .. #data end
    local patterns = cells.patterns or {}
    for key, p in pairs(patterns) do
      if tonumber(key) < n or tonumber(key) > 255 or not idx(p.checker[1]) or not idx(p.checker[2]) then return "pattern" end
    end
    for _, v in ipairs(data) do
      if v ~= 0 and v >= n and not patterns[tostring(v)] then return "cell value " .. v end
    end
    for _, b in ipairs(cells.borders or {}) do
      if b.a < 1 or b.a > 255 or b.a == b.b or not idx(b.color) or b.width < 1 or b.width > 4 then return "border" end
    end
  end
  for _, r in ipairs(spec.rings or {}) do
    if r.r % 1 ~= 0 or not idx(r.color) or not idx(r.outline) then return "ring" end
  end
  for _, l in ipairs(spec.labels or {}) do
    if #l.lines < 1 or #l.lines > 4 or not idx(l.lines[1][2]) or not idx(l.box[1]) or not idx(l.box[2]) then return "label" end
  end
  return nil
end

local function station(id, x, y, row, z)
  return { station_id = id, world_coords = { x, y, z or 0 } }, row
end

local function view(list, war, blockade_days)
  local state = faction_state.new(100, fcfg)
  local stations = {}
  for _, s in ipairs(list) do
    stations[#stations + 1] = { station_id = s[1], world_coords = { s[2], s[3], 0 } }
    state.influence[s[1]] = s[4]
  end
  if war then
    state.factions.apex.at_war_with = "human"; state.factions.apex.war_days = 6
    state.factions.human.at_war_with = "apex"; state.factions.human.war_days = 5
  end
  if blockade_days then
    faction_state.addEvent(state, { type = "blockade", faction = "apex", target_station = list[1][1],
      regional_key = "system_" .. list[1][2] .. "_" .. list[1][3] .. "_0", started_day = 95,
      expires_day = 100 + blockade_days, cause = "R4" })
  end
  return { state = state, stations = stations, day = 100 }
end

local both = { factions = true, conflicts = true }
local function build(v, active, window)
  return M.build(v, nil, cfg, { active = active or both, fcfg = fcfg, translate = i18n.t, scale = 3, window = window })
end
local function layer(b, name)
  for _, l in ipairs(b.layers) do if l.name == name then return l.spec end end
  return nil
end

local demo = {
  { "a1", 0, 0, { apex = 0.7 } },
  { "h1", 24, 0, { human = 0.6 } },
  { "mix", 60, 40, { floran = 0.45, human = 0.40 } },
  { "low", -80, -80, { avian = 0.2 } },
}

-- priemer stanic systemu
local avg = build(view({ { "s1", 0, 0, { apex = 0.8 } }, { "s2", 0, 0, { apex = 0.2, human = 0.4 } } }))
local sum = avg.summary["system_0_0_0"]
t.check(avg.stats.systems == 1 and sum.owner == "apex" and sum.shares[1].pct == 50 and sum.shares[2].pct == 20,
  "build: stations grouped by system, influence averaged")

local b = build(view(demo, true, 9))
local spec = layer(b, "sb2_territory")
t.check(spec ~= nil and checkSpec(spec) == nil, "build: territory spec passes F14 rules: " .. tostring(spec and checkSpec(spec)))
t.check(spec.transform.scale == 3, "build: initial raster scale is part of the spec")
t.check(b.summary["system_60_40_0"].contested and b.summary["system_-80_-80_0"].owner == nil, "build: contested and neutral systems")
local data = decode(spec.cells.data)
local used = {}
for _, v in ipairs(data) do used[v] = true end
t.check(used[255] == true and spec.cells.patterns["255"] ~= nil, "build: contested territory is a checker pattern")
local pat = spec.cells.patterns["255"].checker
t.check(pat[1] ~= pat[2], "build: checker uses both faction fills")
local function cell(sp, ux, uy)
  local cl = sp.cells
  local i, j = math.floor(ux / cl.size) - cl.origin[1] / cl.size, math.floor(uy / cl.size) - cl.origin[2] / cl.size
  if i < 0 or j < 0 or i >= cl.w or j >= cl.h then return 0 end
  return decode(cl.data)[j * cl.w + i + 1]
end
t.check(cell(spec, 0.5, 0.5) ~= 0 and cell(spec, 24.5, 0.5) ~= 0 and cell(spec, 0.5, 0.5) ~= cell(spec, 24.5, 0.5),
  "build: each owner colours its own cells")
t.check(cell(spec, -79, -79) == 0, "build: neutral system claims no territory")

local war_rules = {}
for _, r in ipairs(spec.cells.borders) do if r.width == 2 then war_rules[#war_rules + 1] = r end end
t.check(#war_rules == 1 and spec.palette[war_rules[1].color + 1][1] == 196, "war: one 2 px red border rule between the two factions")
local war_segs = 0
for _, s in ipairs(b.fallback.segments) do if s.color == war_rules[1].color then war_segs = war_segs + 1 end end
t.check(war_segs > 0 and b.fallback.segments[1].color == war_rules[1].color, "war: fallback segments, war first")
local peace = build(view(demo, false))
local two = 0
for _, r in ipairs(layer(peace, "sb2_territory").cells.borders) do if r.width == 2 then two = two + 1 end end
local function eventLabels(built)
  local n = 0
  for _, l in ipairs((layer(built, "sb2_labels") or { labels = {} }).labels) do
    local text = l.lines[1][1]
    if text:find("Blokáda", 1, true) or text:find("VÁLKA", 1, true) then n = n + 1 end
  end
  return n
end
t.check(two == 0 and eventLabels(peace) == 0, "peace: only 1 px borders, no event labels")

t.check(#spec.rings == 1 and spec.rings[1].at[1] == 0 and spec.rings[1].r == 13 and spec.rings[1].dash[1] == 3,
  "blockade: ring on the blockaded system")
local labels = layer(b, "sb2_labels")
t.check(labels ~= nil and checkSpec(labels) == nil and labels.z == "over", "labels: over layer passes F14 rules")
local texts = {}
for _, l in ipairs(labels.labels) do texts[#texts + 1] = l.lines[1][1] end
local all = table.concat(texts, " | ")
t.check(all:find("Blokáda Apex, zbývá dní: 9", 1, true) ~= nil, "blockade: label with remaining days (" .. all .. ")")
t.check(all:find("VÁLKA Apex × ", 1, true) ~= nil and all:find("den 6 z 20", 1, true) ~= nil, "war: label with day of max")
t.check(b.summary["system_0_0_0"].blockades[1].days == 9, "blockade: in the system summary")
local expired = build(view(demo, false, 0))
t.check(layer(expired, "sb2_territory").rings == nil, "blockade: expired event draws nothing")

-- prepinace
local only_war = build(view(demo, true), { conflicts = true })
local ws = layer(only_war, "sb2_territory")
t.check(ws ~= nil and checkSpec(ws) == nil and ws.cells.patterns == nil and #ws.cells.borders == 1
  and ws.cells.borders[1].width == 2, "conflicts only: war border without territory")
local transparent = true
for _, v in ipairs(decode(ws.cells.data)) do
  if v ~= 0 and ws.palette[v + 1][4] ~= 0 then transparent = false end
end
t.check(transparent, "conflicts only: cell fills are transparent")
local only_fac = build(view(demo, true, 9), { factions = true })
t.check(layer(only_fac, "sb2_territory").rings == nil and eventLabels(only_fac) == 0, "factions only: no rings, no event labels")
t.check(#build(view(demo, true, 9), {}).layers == 0, "all layers off: nothing")
t.check(#build(view({}, false)).layers == 0 and #build(view({}, false)).fallback.segments == 0, "no stations: nothing")

-- determinizmus a zarovnanie na mriezku (posun okna nemeni raster)
local v1 = view(demo, true, 9)
t.check(layer(build(v1), "sb2_territory").cells.data == layer(build(view(demo, true, 9)), "sb2_territory").cells.data,
  "determinism: same input, same bytes")
local w1 = layer(build(v1, both, { -70, -60, 90, 70 }), "sb2_territory")
local w2 = layer(build(v1, both, { -65.3, -57.1, 94.7, 72.9 }), "sb2_territory")
local same = true
for x = -20, 80, 2 do
  for y = -20, 60, 2 do
    if cell(w1, x + 0.5, y + 0.5) ~= cell(w2, x + 0.5, y + 0.5) then same = false end
  end
end
t.check(same and w1.cells.origin[1] % cfg.cell_units == 0, "alignment: moving the window does not change the cells")

-- kotva: suradnice galaxie (|x| ~ 9e8) sa do vrstvy F14 posielaju relativne (float32/int32 v engine)
local FX, FY = -892964346, -59075224 -- parne: rovnake zarovnanie buniek ako pri 0, 0
local far_list = {}
for i, s in ipairs(demo) do far_list[i] = { s[1], s[2] + FX, s[3] + FY, s[4] } end
local far_view = view(far_list, true, 9)
t.expectError(function() build(far_view) end, "too far from the layer anchor",
  "anchor: absolute galaxy coordinates in a layer are an error, not a silent misdraw")
local anchor = M.layerAnchor({ FX + 7.3, FY - 3.1 }, cfg.cell_units)
local AX, AY = anchor[1], anchor[2]
t.check(AX % cfg.cell_units == 0 and AY % cfg.cell_units == 0 and FX + 7.3 - AX >= 0 and FX + 7.3 - AX < cfg.cell_units
  and FY - 3.1 - AY >= 0 and FY - 3.1 - AY < cfg.cell_units, "anchor: aligned to cell_units")
local fb = M.build(far_view, nil, cfg, { active = both, fcfg = fcfg, translate = i18n.t, scale = 3, anchor = anchor })
local fsp, near = layer(fb, "sb2_territory"), layer(b, "sb2_territory")
t.check(checkSpec(fsp) == nil and fsp.cells.data == near.cells.data and fsp.cells.w == near.cells.w
  and fsp.cells.origin[1] == near.cells.origin[1] + FX - AX and fsp.cells.origin[2] == near.cells.origin[2] + FY - AY,
  "anchor: same cells, origin relative to the anchor")
t.check(fsp.rings[1].at[1] == FX - AX and fsp.rings[1].at[2] == FY - AY, "anchor: rings relative to the anchor")
local flab = layer(fb, "sb2_labels").labels
local nlab = layer(b, "sb2_labels").labels
t.check(flab[1].at[1] == nlab[1].at[1] + FX - AX and flab[1].offset[2] == nlab[1].offset[2], "anchor: labels relative, same spreading")
t.check(fb.anchor[1] == anchor[1] and fb.fallback.segments[1].at ~= nil
  and math.abs(fb.fallback.segments[1].at - FX) < 200, "anchor: fallback segments stay absolute")
local tr = M.layerTransform({ FX + 7.5, FY + 1 }, anchor, 3, { 394, 321 })
t.check(tr.origin[1] == FX + 7.5 - AX and tr.origin[2] == FY + 1 - AY and tr.offset[1] == 197 and tr.scale == 3, "transform: camera relative to the anchor")
-- engine vzorec px = round(u*s) + round(offset - origin*s) dava to iste ako View:uToScreen absolutnej polohy
local function rnd(v) return math.floor(v + 0.5) end
local ux = fsp.cells.origin[1] + 10 * cfg.cell_units
local px = rnd(ux * 3) + rnd(tr.offset[1] - tr.origin[1] * 3)
t.check(px == rnd(((ux + anchor[1]) - (FX + 7.5)) * 3 + 197), "transform: engine px equals View:uToScreen")
t.expectError(function() M.layerTransform({ FX, FY }, { 0, 0 }, 3, { 394, 321 }) end, "too far from the layer anchor",
  "transform: a stale anchor far from the camera is an error")
t.check(M.visibleCells(fb, { FX, FY }, 3, { 394, 321 }) > 0 and M.visibleCells(fb, { FX + 5000, FY }, 3, { 394, 321 }) == 0
  and M.visibleCells(fb, { FX, FY }, 3, { 394, 321 }) <= fb.stats.cells, "visibleCells: counts cells on the canvas")
t.check(M.visibleCells(build(view({}, false)), { 0, 0 }, 3, { 394, 321 }) == 0, "visibleCells: no grid, 0")

-- chybne data
local nocoords = view(demo, false)
nocoords.stations[1].world_coords = nil
t.check(build(nocoords).stats.stations_without_coords == 1, "build: station without coords is counted")
t.expectError(function() M.build({}, nil, cfg, {}) end, "factions view", "build: invalid view")
t.expectError(function() M.build(view(demo), nil, cfg, {}) end, "opts.active", "build: invalid opts")

-- limity: velka galaxia
local big = {}
local names = { "apex", "floran", "human", "hylotl", "avian", "glitch", "novakid" }
for i = 0, 499 do
  big[#big + 1] = { "st" .. i, (i % 25) * 40, math.floor(i / 25) * 40, { [names[i % 7 + 1]] = 0.7 } }
end
local far = {}
for i = 1, #big do far[i] = { big[i][1], big[i][2] * 2, big[i][3] * 2, big[i][4] } end
t.expectError(function() build(view(far, true)) end, "cells exceed the limit", "limits: oversize raster is an error, nothing is clipped")
local win = { 100, 100, 364, 314 }
local bb = build(view(big, true), both, win)
t.check(checkSpec(layer(bb, "sb2_territory")) == nil, "limits: 500 systems with a view window stay within F14 limits")
local many = view(big, false)
for i = 1, 70 do
  faction_state.addEvent(many.state, { type = "blockade", faction = "apex", regional_key = "system_" .. (200 + i % 10) .. "_" .. (200 + i % 7) .. "_0",
    started_day = 99, expires_day = 110 })
end
local mb = build(many, both, win)
t.check(mb.stats.labels_hidden == 70 and eventLabels(mb) == 0 and mb.stats.rings == 70,
  "limits: more than 64 labels are left to hover, counted in stats")

-- meranie (60 stanic v okne)
local sixty = {}
for i = 0, 59 do
  sixty[#sixty + 1] = { "m" .. i, -90 + (i % 10) * 20, -70 + math.floor(i / 10) * 28, { [names[i % 7 + 1]] = 0.7 } }
end
local mv = view(sixty, true, 9)
local window = { -131.4, -107, 131.4, 107 }
local started = os.clock()
local mbuilt
for _ = 1, 10 do mbuilt = build(mv, both, window) end
local ms = (os.clock() - started) * 100
local mr, md = M.screenRects(mbuilt.fallback.segments, mbuilt.fallback.colors, { 0, 0 }, 3, { 394, 321 }, 100000)
print(string.format("      measured: 60 stations: %d cells, %d segments, %d drawRect calls per frame, build %.1f ms",
  mbuilt.stats.cells, mbuilt.stats.segments, #mr, ms))
t.check(md == 0 and #mr <= cfg.fallback_max_calls, "measure: dense 60 station view stays under fallback_max_calls")
t.check(ms < 100, "measure: build is cold-path fast")
local dr = build(view(demo, true, 9), both, window)
local drects = M.screenRects(dr.fallback.segments, dr.fallback.colors, { 12, 8 }, 3, { 394, 321 }, 800)
print(string.format("      measured: 4 systems: %d segments, %d drawRect calls per frame", dr.stats.segments, #drects))

-- lokalizacia: vsetky map.* kluce vo vsetkych jazykoch
i18n.load("en")
local en = i18n.section("map")
for _, lang in ipairs(i18n.languages()) do
  local pack = SB2_TEST_CONFIGS["/configs/lang/" .. lang .. ".config"].strings
  local missing = 0
  for key in pairs(en) do if pack["map." .. key] == nil then missing = missing + 1 end end
  for _, l in ipairs(cfg.layers) do if pack["map.layer." .. l.id] == nil then missing = missing + 1 end end
  t.check(missing == 0, lang .. " pack has every map.* key")
end

t.finish()
