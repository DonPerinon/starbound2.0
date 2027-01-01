-- mod/scripts/sb2_map_layers.lua
-- Vrstvy mapy galaxie (docs/galaxy-map.md): z pohladu na frakcie (`{ state, stations, day }`,
-- rovnaky tvar ako odpovede sb2.host.mirror / sb2.host.getFactions / sb2.universe.getFactions)
-- postavi vrstvy vo formate engine F14 (canvas:setLayer, sekcia 5.3 docu), segmenty okrajov pre
-- Lua fallback a suhrn per system pre tooltip. Cisty modul: ziadne widget/world/celestial API.
-- Used by: mod/interface/cockpit/sb2_map_overlay.lua, testy
-- Performance: cold path (otvorenie konzoly, zmena dat, prepnutie vrstvy, posun mimo okna);
--   screenRects() sa vola iba pri zmene kamery (fallback)
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_util = sb2_load("sb2_util")
local sb2_faction_state = sb2_load("sb2_faction_state")
local sb2_faction_view = sb2_load("sb2_faction_view")
local sb2_station = sb2_load("sb2_station")
local sb2_map_marks = sb2_load("sb2_map_marks")

local sb2_map_layers = {}

sb2_map_layers.CONFIG_SCHEMA_VERSION = 1
sb2_map_layers.TERRITORY_LAYER = "sb2_territory"
sb2_map_layers.LABEL_LAYER = "sb2_labels"
sb2_map_layers.ROUTE_LAYER = "sb2_routes"
-- limity F14 (docs/galaxy-map.md 5.4); porusenie = chyba, nic sa ticho neoreze
sb2_map_layers.LIMITS = { palette = 64, cells = 262144, borders = 1024, rings = 256, labels = 64,
  lines = 512, dots = 256 }
-- Engine F14 drzi polohy vrstvy vo float32 a pixely v int32 (px = round(u * scale)). Suradnice galaxie
-- maju |x| az 2^31, pri mierke 3 by pixely pretiekli int32 a float32 by ich zaokruhlil na 64 jednotiek
-- (KI: uzemie nebolo vidiet). Vrstva preto dostava polohy relativne ku kotve blizko kamery a kazda
-- poloha vrstvy v px musi ostat pod 2^23, kde je float32 este presny na pixel.
sb2_map_layers.MAX_LAYER_PX = 8388608

local RING_RADIUS = 13          -- interface px (ako vyberovy kruh konzoly)
local RING_DASH = { 3, 2 }
local LABEL_OFFSET = { 14, 8 }
local LABEL_HEIGHT = 12          -- interface px jedneho jednoriadkoveho stitku
local _spreadLabels

local floor, ceil, abs, max, min = math.floor, math.ceil, math.abs, math.max, math.min

local function _isNumber(v) return type(v) == "number" and v == v end

local function _isColor(c)
  if type(c) ~= "table" or (#c ~= 3 and #c ~= 4) then return false end
  for i = 1, #c do
    if not _isNumber(c[i]) or c[i] < 0 or c[i] > 255 then return false end
  end
  return true
end

-- Public API (stable)
-- Overi sb2_map.config; chyba = error s menom pola. Vrati cfg.
function sb2_map_layers.validateConfig(cfg)
  sb2_util.require(type(cfg) == "table" and cfg.schema_version == sb2_map_layers.CONFIG_SCHEMA_VERSION,
    "sb2_map.config: schema_version must be " .. sb2_map_layers.CONFIG_SCHEMA_VERSION)
  for _, k in ipairs({ "cell_units", "territory_radius_units", "poll_seconds", "request_refresh_seconds",
    "rebuild_seconds", "fallback_max_calls", "stale_days", "shortage_level", "tooltip_max_rows",
    "tooltip_max_shortages", "tooltip_row_chars", "risk_medium_pct", "risk_high_pct", "name_max_chars",
    "name_min_scale", "region_label_min_cells", "route_hover_units", "name_retry_seconds",
    "name_retry_max" }) do
    sb2_util.require(_isNumber(cfg[k]) and cfg[k] > 0, "sb2_map.config: " .. k .. " must be a number > 0")
  end
  for _, k in ipairs({ "contested_margin", "contested_min", "fill_brightness", "edge_brightness" }) do
    sb2_util.require(_isNumber(cfg[k]) and cfg[k] >= 0 and cfg[k] <= 1, "sb2_map.config: " .. k .. " must be in 0..1")
  end
  sb2_util.require(_isNumber(cfg.route_trim_px) and cfg.route_trim_px >= 0,
    "sb2_map.config: route_trim_px must be a number >= 0")
  sb2_util.require(_isNumber(cfg.available_phase), "sb2_map.config: available_phase must be a number")
  sb2_util.require(type(cfg.colors) == "table", "sb2_map.config: colors required")
  for _, k in ipairs({ "war", "war_outline", "label_text", "label_fill", "label_border",
    "route_low", "route_medium", "route_high", "route_lost", "dot_rim" }) do
    sb2_util.require(_isColor(cfg.colors[k]), "sb2_map.config: colors." .. k .. " must be a color")
  end
  sb2_util.require(type(cfg.layers) == "table" and #cfg.layers > 0, "sb2_map.config: layers required")
  local seen = {}
  for i = 1, #cfg.layers do
    local l = cfg.layers[i]
    sb2_util.require(type(l) == "table" and type(l.id) == "string" and not seen[l.id]
      and type(l.widget) == "string" and type(l.icon) == "string" and _isNumber(l.phase)
      and type(l.default_on) == "boolean", "sb2_map.config: layer #" .. i .. " is invalid")
    seen[l.id] = true
  end
  return cfg
end

local function _scaleColor(color, k)
  return { floor(color[1] * k + 0.5), floor(color[2] * k + 0.5), floor(color[3] * k + 0.5), 255 }
end

-- Public API (stable)
-- Tlmene farby frakcie na mape: { fill, edge } (RGBA). Config frakcie moze dat map_fill / map_edge.
function sb2_map_layers.factionColors(faction_def, cfg)
  sb2_util.require(type(faction_def) == "table", "map: unknown faction definition")
  sb2_util.require(_isColor(faction_def.color), "map: faction has no color")
  local fill, edge = faction_def.map_fill, faction_def.map_edge
  if fill ~= nil then sb2_util.require(_isColor(fill), "map: faction map_fill is not a color") end
  if edge ~= nil then sb2_util.require(_isColor(edge), "map: faction map_edge is not a color") end
  return { fill = _scaleColor(fill or faction_def.color, fill and 1 or cfg.fill_brightness),
    edge = _scaleColor(edge or faction_def.color, edge and 1 or cfg.edge_brightness) }
end

-- Public API (stable)
-- Kto kontroluje system s priemernymi podielmi `shares` (faction -> 0..1).
-- Vrati { owner|nil, first, second, contested }. Sporny = rozdiel prvych dvoch < contested_margin
-- a obaja >= contested_min; inak vlastnik ma >= sphere_threshold.
function sb2_map_layers.classify(shares, sphere_threshold, cfg)
  local first, second = nil, nil
  for _, id in ipairs(sb2_util.sortedKeys(shares)) do
    local v = shares[id]
    if v > 0 then
      if first == nil or v > shares[first] then
        first, second = id, first
      elseif second == nil or v > shares[second] then
        second = id
      end
    end
  end
  local out = { first = first, second = second, contested = false }
  if second ~= nil and shares[second] >= cfg.contested_min - 1e-9
      and shares[first] - shares[second] < cfg.contested_margin - 1e-9 then
    out.contested = true
  elseif first ~= nil and shares[first] >= sphere_threshold - 1e-9 then
    out.owner = first
  end
  return out
end

-- Public API (stable)
-- Znalosti (docs/galaxy-map.md 7.1): "public" vrstvy (frakcie, konflikty) su vzdy aktualne;
-- trhove data maju vek. Vrati { level = "public"|"fresh"|"stale"|"unknown", age|nil }.
function sb2_map_layers.knowledge(kind, data_day, today, stale_days)
  if kind == "public" then return { level = "public" } end
  sb2_util.require(kind == "market", "map: unknown knowledge kind " .. tostring(kind))
  if not _isNumber(data_day) or not _isNumber(today) then return { level = "unknown" } end
  local age = max(0, today - data_day)
  return { level = age > stale_days and "stale" or "fresh", age = age }
end

-- Public API (stable)
-- Konvoj (zaznam zrkadla `c/`) je viditelny, ak skupinka pozna zdroj alebo ciel.
function sb2_map_layers.visibleConvoys(convoys, known_station_ids)
  local out = {}
  for _, id in ipairs(sb2_util.sortedKeys(convoys)) do
    local c = convoys[id]
    if known_station_ids[c.s] or known_station_ids[c.d] then out[#out + 1] = id end
  end
  return out
end

local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

local function _base64(bytes, n)
  local out = {}
  for i = 1, n, 3 do
    local v = bytes[i] * 65536 + (bytes[i + 1] or 0) * 256 + (bytes[i + 2] or 0)
    local c1 = floor(v / 262144) % 64 + 1
    local c2 = floor(v / 4096) % 64 + 1
    local c3 = floor(v / 64) % 64 + 1
    local c4 = v % 64 + 1
    out[#out + 1] = B64:sub(c1, c1) .. B64:sub(c2, c2)
      .. (i + 1 <= n and B64:sub(c3, c3) or "=") .. (i + 2 <= n and B64:sub(c4, c4) or "=")
  end
  return table.concat(out)
end

-- Internal: systemy zo stanic: zoznam { key, x, y, shares } (zoradene podla kluca)
local function _systems(view, fcfg, stats)
  local placed = {}
  for i = 1, #view.stations do
    local rec = view.stations[i]
    local c = rec.world_coords
    if type(c) == "table" and _isNumber(c[1]) and _isNumber(c[2]) and _isNumber(c[3]) then
      placed[#placed + 1] = rec
    else
      stats.stations_without_coords = stats.stations_without_coords + 1
    end
  end
  local shares = sb2_faction_view.systemShares(view.state, placed, fcfg)
  local at, ids = {}, {}
  for i = 1, #placed do
    local c = placed[i].world_coords
    local key = placed[i].system_key or sb2_station.systemKey(c)
    at[key] = { c[1], c[2] }
    ids[key] = ids[key] or {}
    table.insert(ids[key], placed[i].station_id)
  end
  local list = {}
  for _, key in ipairs(sb2_util.sortedKeys(shares)) do
    list[#list + 1] = { key = key, x = at[key][1], y = at[key][2], shares = shares[key].shares, station_ids = ids[key] }
  end
  return list, at
end

-- Internal: suradnice systemu z kluca "system_x_y_z" (blokada systemu bez znamej stanice)
local function _keyPosition(key)
  local x, y = string.match(tostring(key), "^system_(%-?%d+)_(%-?%d+)_%-?%d+$")
  if x == nil then return nil end
  return { tonumber(x), tonumber(y) }
end

-- Internal: mriezka uzemia zarovnana na nasobky cell_units. claims = zoznam { x, y, strength, tag }.
-- Bunku vyhra najvyssie strength * (1 - d/R)^0.6 (remiza: skorsi claim). Vrati nil, ak nie je co kreslit.
local function _grid(claims, window, cfg)
  if #claims == 0 then return nil end
  local size, radius = cfg.cell_units, cfg.territory_radius_units
  local x0, y0, x1, y1
  for i = 1, #claims do
    local c = claims[i]
    x0 = x0 and min(x0, c.x - radius) or c.x - radius
    y0 = y0 and min(y0, c.y - radius) or c.y - radius
    x1 = x1 and max(x1, c.x + radius) or c.x + radius
    y1 = y1 and max(y1, c.y + radius) or c.y + radius
  end
  if window then
    x0, y0, x1, y1 = max(x0, window[1]), max(y0, window[2]), min(x1, window[3]), min(y1, window[4])
  end
  local i0, j0 = floor(x0 / size), floor(y0 / size)
  local w, h = ceil(x1 / size) - i0, ceil(y1 / size) - j0
  if w <= 0 or h <= 0 then return nil end
  sb2_util.require(w * h <= sb2_map_layers.LIMITS.cells, "map layer '" .. sb2_map_layers.TERRITORY_LAYER
    .. "': " .. w .. "x" .. h .. " cells exceed the limit " .. sb2_map_layers.LIMITS.cells)
  local score, tag = {}, {}
  for n = 1, #claims do
    local c = claims[n]
    local ci0, ci1 = max(floor((c.x - radius) / size) - i0, 0), min(ceil((c.x + radius) / size) - i0, w - 1)
    local cj0, cj1 = max(floor((c.y - radius) / size) - j0, 0), min(ceil((c.y + radius) / size) - j0, h - 1)
    for j = cj0, cj1 do
      local dy = (j0 + j + 0.5) * size - c.y
      for i = ci0, ci1 do
        local dx = (i0 + i + 0.5) * size - c.x
        local d = math.sqrt(dx * dx + dy * dy)
        if d < radius then
          local v = c.strength * (1 - d / radius) ^ 0.6
          local idx = j * w + i + 1
          if score[idx] == nil or v > score[idx] then
            score[idx], tag[idx] = v, c.tag
          end
        end
      end
    end
  end
  if next(tag) == nil then return nil end
  return { i0 = i0, j0 = j0, w = w, h = h, size = size, tag = tag }
end

-- Internal: pravidlo okraja pre bunku v voci susedovi n; rovnaka priorita ako engine F14
-- (presne (v,n) > obratene (n,v) > (v,*), skorsie pravidlo vyhrava). Vrati color, thickness alebo nil.
local function _borderRule(rules, v, n)
  local exact, reversed, wild
  for i = 1, #rules do
    local r = rules[i]
    if r.a == v and r.b == "*" then wild = wild or r
    elseif r.a == v and (r.b or 0) == n then exact = exact or r
    elseif r.a == n and r.b == v then reversed = reversed or r end
  end
  if exact then
    return exact.color, (n == 0) and exact.width or ceil(exact.width / 2)
  elseif reversed then
    return reversed.color, floor(reversed.width / 2)
  elseif wild then
    return wild.color, (n == 0) and wild.width or ceil(wild.width / 2)
  end
  return nil, 0
end

-- Public API (stable)
-- Segmenty okrajov v jednotkach vesmiru: { dir = "v"|"h", at, from, to, inward = 1|-1, color, width }.
-- `at` je suradnica hrany, inward urcuje na ktoru stranu od nej lezi hrubka (px). Susedne kusy
-- jednej priamky su zlucene. grid = { i0, j0, w, h, size }, values[j*w+i+1] (vsetky w*h, 0 = prazdno), rules = cells.borders.
function sb2_map_layers.borderSegments(grid, values, rules)
  local w, h, size = grid.w, grid.h, grid.size
  local cache, lines, keys = {}, {}, {}
  local function add(v, n, dir, at, pos, inward)
    local k = v * 256 + n
    local rule = cache[k]
    if rule == nil then
      local color, width = _borderRule(rules, v, n)
      rule = { color = color, width = width }
      cache[k] = rule
    end
    if rule.color == nil or rule.width == 0 then return end
    local key = dir .. ":" .. at .. ":" .. inward .. ":" .. rule.color .. ":" .. rule.width
    local line = lines[key]
    if line == nil then
      line = { dir = dir, at = at, inward = inward, color = rule.color, width = rule.width }
      lines[key] = line
      keys[#keys + 1] = key
    end
    line[#line + 1] = pos
  end
  for j = 0, h - 1 do
    local row, y = j * w, grid.j0 + j
    for i = 0, w - 1 do
      local idx = row + i + 1
      local v = values[idx]
      if v ~= 0 then
        -- susedia mimo mriezky = 0 (prazdno); priamy index, lebo je to najteplejsia slucka build
        local left = i > 0 and values[idx - 1] or 0
        local right = i < w - 1 and values[idx + 1] or 0
        local below = j > 0 and values[idx - w] or 0
        local above = j < h - 1 and values[idx + w] or 0
        if left ~= v then add(v, left, "v", grid.i0 + i, y, 1) end
        if right ~= v then add(v, right, "v", grid.i0 + i + 1, y, -1) end
        if below ~= v then add(v, below, "h", y, grid.i0 + i, 1) end
        if above ~= v then add(v, above, "h", y + 1, grid.i0 + i, -1) end
      end
    end
  end
  table.sort(keys)
  local out = {}
  for k = 1, #keys do
    local line = lines[keys[k]]
    table.sort(line)
    local from = line[1]
    for p = 1, #line do
      if line[p + 1] ~= line[p] + 1 then
        out[#out + 1] = { dir = line.dir, at = line.at * size, from = from * size, to = (line[p] + 1) * size,
          inward = line.inward, color = line.color, width = line.width }
        from = line[p + 1]
      end
    end
  end
  return out
end

-- Public API (stable)
-- Fallback bez F14: segmenty -> obdlzniky { {x0, y0, x1, y1}, color } v px canvasu pre danu kameru.
-- Zaokruhlovanie zhodne s F14 (px = round(u*scale) + round(offset - origin*scale)). Mimo canvasu sa
-- zahadzuje; nad max_calls sa dalsie segmenty nekreslia a druha navratova hodnota je pocet vynechanych.
function sb2_map_layers.screenRects(segments, colors, camera, scale, canvas_size, max_calls)
  local cw, ch = canvas_size[1], canvas_size[2]
  local shift_x = floor(cw / 2 - camera[1] * scale + 0.5)
  local shift_y = floor(ch / 2 - camera[2] * scale + 0.5)
  local out, dropped = {}, 0
  for i = 1, #segments do
    local s = segments[i]
    local vertical = s.dir == "v"
    local at = floor(s.at * scale + 0.5) + (vertical and shift_x or shift_y)
    local from = floor(s.from * scale + 0.5) + (vertical and shift_y or shift_x)
    local to = floor(s.to * scale + 0.5) + (vertical and shift_y or shift_x)
    local lo, hi = at, at + s.width
    if s.inward < 0 then lo, hi = at - s.width, at end
    local x0, y0, x1, y1
    if vertical then x0, y0, x1, y1 = lo, from, hi, to else x0, y0, x1, y1 = from, lo, to, hi end
    x0, y0, x1, y1 = max(x0, 0), max(y0, 0), min(x1, cw), min(y1, ch)
    if x0 < x1 and y0 < y1 then
      if #out < max_calls then
        out[#out + 1] = { rect = { x0, y0, x1, y1 }, color = colors[s.color + 1] }
      else
        dropped = dropped + 1
      end
    end
  end
  return out, dropped
end

-- Public API (stable)
-- Kotva vrstvy F14 pre stred `position` (jednotky vesmiru): zarovnana na cell_units, aby relativne
-- polohy buniek ostali cele nasobky velkosti bunky. Vsetky polohy vrstvy su od nej odratane.
function sb2_map_layers.layerAnchor(position, cell_units)
  sb2_util.require(type(position) == "table" and _isNumber(position[1]) and _isNumber(position[2])
    and _isNumber(cell_units) and cell_units > 0, "map.layerAnchor: position and cell_units required")
  return { floor(position[1] / cell_units) * cell_units, floor(position[2] / cell_units) * cell_units }
end

local function _checkLayerPx(what, ux, uy, scale, layer)
  sb2_util.require(abs(ux * scale) < sb2_map_layers.MAX_LAYER_PX and abs(uy * scale) < sb2_map_layers.MAX_LAYER_PX,
    "map layer '" .. (layer or sb2_map_layers.TERRITORY_LAYER) .. "': " .. what .. " (" .. ux .. ", " .. uy
    .. ") is too far from the layer anchor for the engine (float32/int32 px), pass opts.anchor near the camera")
end

-- Public API (stable)
-- Transform F14 vrstvy postavenej s kotvou `anchor` pre kameru konzoly (View.universeCamera):
-- bod kamery pride do stredu canvasu, presne ako View:uToScreen. Chyba, ak je kamera od kotvy tak
-- daleko, ze by engine stratil presnost (prestavba vrstvy ma prist skor).
function sb2_map_layers.layerTransform(camera, anchor, scale, canvas_size)
  local ox, oy = camera[1] - anchor[1], camera[2] - anchor[2]
  _checkLayerPx("camera", ox, oy, scale)
  return { origin = { ox, oy }, scale = scale, offset = { canvas_size[1] / 2, canvas_size[2] / 2 } }
end

-- Public API (stable)
-- Kolko neprazdnych buniek uzemia lezi aspon ciastocne na canvase pre danu kameru (diagnostika).
-- built = vysledok build(); 0, ak vrstva uzemia nema bunky.
function sb2_map_layers.visibleCells(built, camera, scale, canvas_size)
  local g = built and built.grid
  if g == nil then return 0 end
  local x0 = camera[1] - canvas_size[1] / 2 / scale
  local x1 = camera[1] + canvas_size[1] / 2 / scale
  local y0 = camera[2] - canvas_size[2] / 2 / scale
  local y1 = camera[2] + canvas_size[2] / 2 / scale
  local n = 0
  for j = 0, g.h - 1 do
    local cy = (g.j0 + j) * g.size
    if cy + g.size > y0 and cy < y1 then
      for i = 0, g.w - 1 do
        local cx = (g.i0 + i) * g.size
        if g.values[j * g.w + i + 1] ~= 0 and cx + g.size > x0 and cx < x1 then n = n + 1 end
      end
    end
  end
  return n
end

-- Internal: aktivne dvojice frakcii vo vojne { a, b, days } (a < b), zoradene
local function _wars(state, fcfg)
  local seen, out = {}, {}
  for _, id in ipairs(sb2_util.sortedKeys(state.factions)) do
    local enemy = state.factions[id].at_war_with
    if enemy and state.factions[enemy] and sb2_faction_state.isActive(state, id, fcfg)
        and sb2_faction_state.isActive(state, enemy, fcfg) then
      local a, b = id, enemy
      if b < a then a, b = b, a end
      if not seen[a .. "|" .. b] then
        seen[a .. "|" .. b] = true
        out[#out + 1] = { a = a, b = b,
          days = max(state.factions[a].war_days or 0, state.factions[b].war_days or 0) }
      end
    end
  end
  return out
end

-- Internal: paleta F14 (index 0 = priehladna); add(color) vrati 0-based index, rovnaky kluc raz
local function _palette()
  local list, index = { { 0, 0, 0, 0 } }, {}
  local function add(key, color)
    if index[key] == nil then
      list[#list + 1] = { color[1], color[2], color[3], color[4] or 255 }
      index[key] = #list - 1
    end
    return index[key]
  end
  return list, add
end

-- Internal: sablona textu s {nazov} -> hodnota
local function _fill(template, values)
  return (template:gsub("{(%w+)}", function(name) return tostring(values[name]) end))
end

local function _inWindow(at, window, margin)
  if window == nil then return true end
  return at[1] >= window[1] - margin and at[1] <= window[3] + margin
    and at[2] >= window[2] - margin and at[2] <= window[4] + margin
end

-- Internal: jednoduche odsuvanie stitkov (rozhodnutie 11.8): kto by prekryl skorsi stitok, ide nizsie.
-- Sirka je odhad zo znakov (engine meranie textu tu nie je).
function _spreadLabels(labels, scale)
  local placed = {}
  for i = 1, #labels do
    local l = labels[i]
    local x = l.at[1] * scale + l.offset[1]
    local y = l.at[2] * scale + l.offset[2]
    local w = 5 * #l.lines[1][1]
    local moved = true
    while moved do
      moved = false
      for _, p in ipairs(placed) do
        if x < p.x + p.w and p.x < x + w and abs(y - p.y) < LABEL_HEIGHT then
          y = p.y - LABEL_HEIGHT
          moved = true
        end
      end
    end
    l.offset[2] = floor(y - l.at[2] * scale + 0.5)
    placed[#placed + 1] = { x = x, y = y, w = w }
  end
end

-- Public API (stable od P1)
-- view: { state = sb2_faction_state, stations = { {station_id, world_coords} }, day }.
-- player_state: rezervovane pre vrstvu Moje stopy (P3), zatial nepouzite.
-- config: sb2_map.config. opts = { active = {factions=true, conflicts=true}, fcfg = sb2_factions.config,
--   translate(key) -> text, window = {x0,y0,x1,y1} v jednotkach vesmiru (volitelne), scale = px/jednotku,
--   anchor = {ax, ay} (volitelne, default {0, 0}; polohy vo vrstvach F14 su od nej odratane, vid layerAnchor),
--   convoys = kluce zrkadla `c/<id>` (volitelne), economy_day = den konvojov,
--   station_name = fn(station_id, world_coords) -> meno|nil (volitelne) }.
-- Vrstva trade = trasy konvojov; conflicts = blokady, vojny a prepady; factions = uzemia a mena.
-- Fallback segmenty, summary a grid ostavaju v absolutnych jednotkach vesmiru.
-- Vrati { layers = { {name, spec}, ... }, fallback = { segments, colors, marks }, summary, stats, anchor,
--   routes, grid|nil }.
function sb2_map_layers.build(view, player_state, config, opts)
  sb2_util.require(type(view) == "table" and type(view.state) == "table" and type(view.stations) == "table",
    "map.build: factions view { state, stations, day } required")
  sb2_util.require(type(opts) == "table" and type(opts.active) == "table" and type(opts.fcfg) == "table"
    and type(opts.translate) == "function" and _isNumber(opts.scale) and opts.scale > 0,
    "map.build: opts.active, opts.fcfg, opts.translate and opts.scale required")
  local clock = type(os) == "table" and type(os.clock) == "function" and os.clock or nil
  local t0 = clock and clock() or 0
  local state, fcfg, window = view.state, opts.fcfg, opts.window
  local anchor = opts.anchor or { 0, 0 }
  sb2_util.require(type(anchor) == "table" and _isNumber(anchor[1]) and _isNumber(anchor[2]),
    "map.build: opts.anchor must be {x, y}")
  local ax, ay = anchor[1], anchor[2]
  local today = view.day or state.day
  local show_factions = opts.active.factions == true
  local show_conflicts = opts.active.conflicts == true
  local show_trade = opts.active.trade == true
  local stats = { systems = 0, cells = 0, segments = 0, rings = 0, labels = 0, labels_hidden = 0,
    stations_without_coords = 0, names = 0, names_hidden = 0, lines = 0, dots = 0, raids = 0,
    routes_hidden = 0, dots_outside = 0, convoys_bad = 0, convoys_unplaced = 0 }

  local systems, positions = _systems(view, fcfg, stats)
  local view_coords = {}
  for i = 1, #view.stations do view_coords[view.stations[i].station_id] = view.stations[i].world_coords end
  stats.systems = #systems
  local summary, claims, used = {}, {}, {}
  for i = 1, #systems do
    local s = systems[i]
    local c = sb2_map_layers.classify(s.shares, fcfg.thresholds.sphere_threshold, config)
    local entry = { owner = c.owner, contested = c.contested, shares = {}, blockades = {},
      station_ids = s.station_ids }
    for _, id in ipairs({ c.first, c.second }) do
      entry.shares[#entry.shares + 1] = { faction = id, pct = sb2_util.round(100 * s.shares[id]) }
    end
    summary[s.key] = entry
    if c.contested then
      local a, b = c.first, c.second
      if b < a then a, b = b, a end
      claims[#claims + 1] = { x = s.x, y = s.y, strength = s.shares[c.first], tag = a .. "|" .. b }
      used[a], used[b] = true, true
    elseif c.owner then
      claims[#claims + 1] = { x = s.x, y = s.y, strength = s.shares[c.owner], tag = c.owner }
      used[c.owner] = true
    end
  end

  local palette, color = _palette()
  local colors = config.colors
  local fill_index, edge_index = {}, {}
  for _, id in ipairs(sb2_util.sortedKeys(used)) do
    local fc = sb2_map_layers.factionColors(fcfg.factions[id], config)
    -- bez vrstvy Frakcie ostanu bunky (kvoli hraniciam vojen), ale s priehladnou vyplnou
    fill_index[id] = color("fill:" .. id, show_factions and fc.fill or { fc.fill[1], fc.fill[2], fc.fill[3], 0 })
    edge_index[id] = color("edge:" .. id, fc.edge)
  end
  local war_color = color("war", colors.war)

  local all_wars = _wars(state, fcfg)
  local wars = show_conflicts and all_wars or {}
  local grid = nil
  if show_factions or #wars > 0 then grid = _grid(claims, window, config) end

  local territory = nil
  local grid_out = nil
  local segments, war_points = {}, {}
  if grid then
    -- hodnota bunky: index vyplne frakcie, sporny par = vzor od 255 nadol
    local tag_value, patterns, contested_tags = {}, {}, {}
    for _, t in pairs(grid.tag) do
      if string.find(t, "|", 1, true) then contested_tags[t] = true else tag_value[t] = fill_index[t] end
    end
    local next_pattern = 255
    local rules = {}
    for _, t in ipairs(sb2_util.sortedKeys(contested_tags)) do
      if show_factions then
        local a, b = string.match(t, "^(.-)|(.+)$")
        tag_value[t] = next_pattern
        patterns[tostring(next_pattern)] = { checker = { fill_index[a], fill_index[b] } }
        local front = false -- sporne uzemie medzi bojujucimi frakciami = front, cerveny okraj
        for _, war in ipairs(wars) do front = front or (war.a == a and war.b == b) end
        rules[#rules + 1] = { a = next_pattern, b = "*", color = front and war_color or edge_index[a],
          width = front and 2 or 1 }
        -- jeden 1px okraj medzi frakciou a jej spornym uzemim (strana frakcie)
        for _, f in ipairs({ a, b }) do
          rules[#rules + 1] = { a = fill_index[f], b = next_pattern, color = edge_index[f], width = 1 }
        end
        next_pattern = next_pattern - 1
      end
    end
    for _, war in ipairs(wars) do
      local va, vb = fill_index[war.a], fill_index[war.b]
      if va and vb then
        rules[#rules + 1] = { a = va, b = vb, color = war_color, width = 2 }
      end
    end
    if show_factions then
      for _, id in ipairs(sb2_util.sortedKeys(used)) do
        rules[#rules + 1] = { a = fill_index[id], b = "*", color = edge_index[id], width = 1 }
      end
    end
    sb2_util.require(#rules <= sb2_map_layers.LIMITS.borders, "map layer '" .. sb2_map_layers.TERRITORY_LAYER
      .. "': " .. #rules .. " borders exceed the limit " .. sb2_map_layers.LIMITS.borders)

    local values, n = {}, grid.w * grid.h
    for i = 1, n do
      local t = grid.tag[i]
      values[i] = t and tag_value[t] or 0
      if values[i] ~= 0 then stats.cells = stats.cells + 1 end
    end
    if stats.cells > 0 and #rules > 0 then
      segments = sb2_map_layers.borderSegments(grid, values, rules)
      -- vojnove hranice prve: strop fallbacku ich nikdy neodreze pred beznymi okrajmi
      local war_first, rest = {}, {}
      for i = 1, #segments do
        local s = segments[i]
        if s.color == war_color then war_first[#war_first + 1] = s else rest[#rest + 1] = s end
      end
      for i = 1, #rest do war_first[#war_first + 1] = rest[i] end
      segments = war_first
    end
    if stats.cells > 0 and (show_factions or #segments > 0) then
      local cx, cy = grid.i0 * grid.size - ax, grid.j0 * grid.size - ay
      _checkLayerPx("cells.origin", cx, cy, opts.scale)
      _checkLayerPx("cells end", cx + grid.w * grid.size, cy + grid.h * grid.size, opts.scale)
      territory = { v = 1, z = "under", palette = palette, transform = { scale = opts.scale },
        cells = { origin = { cx, cy }, size = grid.size, w = grid.w, h = grid.h,
          data = _base64(values, n), borders = rules } }
      grid_out = { i0 = grid.i0, j0 = grid.j0, w = grid.w, h = grid.h, size = grid.size, values = values }
      if next(patterns) ~= nil then territory.cells.patterns = patterns end
    end
    -- tazisko spolocnej hranice kazdej vojny (pre stitok)
    for _, war in ipairs(wars) do
      local va, vb = fill_index[war.a], fill_index[war.b]
      if va and vb then
        local sx, sy, count = 0, 0, 0
        local gw, gh = grid.w, grid.h
        local function edge(dx, dy, i, j)
          sx, sy, count = sx + (grid.i0 + i + dx) * grid.size, sy + (grid.j0 + j + dy) * grid.size, count + 1
        end
        for j = 0, gh - 1 do
          for i = 0, gw - 1 do
            local idx = j * gw + i + 1
            if values[idx] == va then
              if i > 0 and values[idx - 1] == vb then edge(0, 0.5, i, j) end
              if i < gw - 1 and values[idx + 1] == vb then edge(1, 0.5, i, j) end
              if j > 0 and values[idx - gw] == vb then edge(0.5, 0, i, j) end
              if j < gh - 1 and values[idx + gw] == vb then edge(0.5, 1, i, j) end
            end
          end
        end
        if count > 0 then war_points[#war_points + 1] = { war = war, at = { sx / count, sy / count } } end
      end
    end
  end
  stats.segments = #segments

  -- blokady (prstence a stitky) a stitky vojen
  local rings, labels = {}, {}
  local marks = { lines = {}, boxes = {}, texts = {} }
  local text_i = color("label_text", colors.label_text)
  local box = { color("label_fill", colors.label_fill), color("label_border", colors.label_border) }
  local margin = RING_RADIUS / opts.scale
  if show_conflicts then
    local outline = color("war_outline", colors.war_outline)
    local events = sb2_faction_state.activeEvents(state, today, "blockade")
    for i = 1, #events do
      local ev = events[i]
      if sb2_faction_state.isActive(state, ev.faction, fcfg) then
        local days = ev.expires_day - today
        -- aj system bez znamej stanice ma tooltip s blokadou
        summary[ev.regional_key] = summary[ev.regional_key]
          or { contested = false, shares = {}, blockades = {}, station_ids = {} }
        table.insert(summary[ev.regional_key].blockades, { faction = ev.faction, days = days })
        local at = positions[ev.regional_key] or _keyPosition(ev.regional_key)
        if at and _inWindow(at, window, margin) then
          _checkLayerPx("ring", at[1] - ax, at[2] - ay, opts.scale)
          rings[#rings + 1] = { at = { at[1] - ax, at[2] - ay }, r = RING_RADIUS, color = war_color, outline = outline,
            dash = { RING_DASH[1], RING_DASH[2] } }
          marks.boxes[#marks.boxes + 1] = { at = { at[1], at[2] }, r = RING_RADIUS, color = palette[war_color + 1],
            outline = true }
          local name = opts.translate(fcfg.factions[ev.faction].name_key)
          labels[#labels + 1] = { at = { at[1] - ax, at[2] - ay }, offset = { LABEL_OFFSET[1], LABEL_OFFSET[2] },
            box = box, lines = { { _fill(opts.translate("map.tooltip.blockade"), { faction = name, days = days }), text_i } } }
        end
      end
    end
    for _, p in ipairs(war_points) do
      local a = opts.translate(fcfg.factions[p.war.a].name_key)
      local b = opts.translate(fcfg.factions[p.war.b].name_key)
      local text = _fill(opts.translate("map.war_label"),
        { a = a, b = b, day = p.war.days, max = fcfg.thresholds.max_war_days })
      labels[#labels + 1] = { at = { p.at[1] - ax, p.at[2] - ay },
        offset = { -floor(sb2_map_marks.labelWidth(text) / 2), 6 }, box = box,
        lines = { { text, text_i } } }
    end
  end
  sb2_util.require(#rings <= sb2_map_layers.LIMITS.rings, "map layer '" .. sb2_map_layers.TERRITORY_LAYER
    .. "': " .. #rings .. " rings exceed the limit " .. sb2_map_layers.LIMITS.rings)
  -- rozhodnutie 11.8: nad 64 stitkov iba pri hoveri (P1 tooltip); pocet ostava v stats
  if #labels > sb2_map_layers.LIMITS.labels then
    stats.labels_hidden, labels = #labels, {}
  end
  _spreadLabels(labels, opts.scale)

  -- konvoje: trasy, bodky, znacky prepadov (vrstva routes)
  local station_pos, station_keys = {}, {}
  for i = 1, #view.stations do
    local rec = view.stations[i]
    local c = rec.world_coords
    if type(c) == "table" and _isNumber(c[1]) and _isNumber(c[2]) and _isNumber(c[3]) then
      station_pos[rec.station_id] = { c[1], c[2] }
      station_keys[rec.station_id] = rec.system_key or sb2_station.systemKey(c)
    end
  end
  local convoys = sb2_map_marks.routes(opts.convoys, station_pos, station_keys,
    opts.economy_day or today, config)
  stats.convoys_bad, stats.convoys_unplaced = convoys.bad, convoys.unplaced
  local lines, dots, routes = {}, {}, {}
  local route_colors = { color("route_low", colors.route_low), color("route_medium", colors.route_medium),
    color("route_high", colors.route_high) }
  local trim = config.route_trim_px
  local function addLine(from, to, color_i, width, dash, line_trim)
    if #lines >= sb2_map_layers.LIMITS.lines then
      stats.routes_hidden = stats.routes_hidden + 1
      return nil
    end
    _checkLayerPx("line.from", from[1] - ax, from[2] - ay, opts.scale, sb2_map_layers.ROUTE_LAYER)
    _checkLayerPx("line.to", to[1] - ax, to[2] - ay, opts.scale, sb2_map_layers.ROUTE_LAYER)
    lines[#lines + 1] = { from = { from[1] - ax, from[2] - ay }, to = { to[1] - ax, to[2] - ay }, color = color_i,
      width = width, dash = dash, trim = line_trim }
    marks.lines[#marks.lines + 1] = { from = from, to = to, color = palette[color_i + 1], width = width,
      trim = line_trim }
    return #lines - 1
  end
  if show_trade then
    local rim = color("dot_rim", colors.dot_rim)
    for i = 1, #convoys.routes do
      local route = convoys.routes[i]
      -- ciara sa oreze na okno: inak by raster F14 (bbox obsahu, max 4096^2 px) pretiekol pri dalekom cieli
      local a, b = route.from, route.to
      local t0, t1 = 0, 1
      if window then t0, t1 = sb2_map_marks.clip(a[1], a[2], b[1], b[2], window) end
      if t0 then
        routes[#routes + 1] = route
        local color_i = route.lost and color("route_lost", colors.route_lost) or route_colors[route.level]
        local function point(t) return { a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t } end
        local line = addLine(point(t0), point(t1), color_i, 1, route.lost and { 1, 3 } or { 4, 2 }, trim)
        for _, d in ipairs(line and route.dots or {}) do
          if d.t < t0 or d.t > t1 then
            stats.dots_outside = stats.dots_outside + 1
          elseif #dots + 2 > sb2_map_layers.LIMITS.dots then
            stats.routes_hidden = stats.routes_hidden + 1
          else
            local f = fcfg.factions[d.faction]
            local core = d.delayed and war_color
              or f and color("edge:" .. d.faction, sb2_map_layers.factionColors(f, config).edge) or route_colors[1]
            local t = (d.t - t0) / (t1 - t0) -- poloha na orezanej ciare
            dots[#dots + 1] = { line = line, t = t, color = rim, size = 5 }
            dots[#dots + 1] = { line = line, t = t, color = core, size = 3 }
            local at = point(d.t)
            marks.boxes[#marks.boxes + 1] = { at = at, size = 5, color = palette[rim + 1] }
            marks.boxes[#marks.boxes + 1] = { at = at, size = 3, color = palette[core + 1] }
          end
        end
      end
    end
  end
  if show_conflicts then
    -- prepad = maly cerveny krizik vpravo hore od cielovej stanice strateneho konvoja
    local u = 1 / opts.scale
    for i = 1, #convoys.raids do
      local at = convoys.raids[i].at
      if _inWindow(at, window, margin) then
        local x, y = at[1] + 7 * u, at[2] + 7 * u
        addLine({ x - 3 * u, y - 3 * u }, { x + 3 * u, y + 3 * u }, war_color, 2, nil, 0)
        addLine({ x - 3 * u, y + 3 * u }, { x + 3 * u, y - 3 * u }, war_color, 2, nil, 0)
        stats.raids = stats.raids + 1
      end
    end
  end

  -- mena: frakcie nad suvislymi uzemiami, potom stanice; co by sa prekrylo, ostane iba v tooltipe
  local station_name = opts.station_name
  local names = {}
  local function nameLabel(at, text, text_color, border, dy, shifts)
    _checkLayerPx("label", at[1] - ax, at[2] - ay, opts.scale, sb2_map_layers.LABEL_LAYER)
    names[#names + 1] = { shifts = shifts, label = { at = { at[1] - ax, at[2] - ay },
      offset = { -floor(sb2_map_marks.labelWidth(text) / 2), dy }, box = { box[1], border },
      lines = { { text, text_color } } } }
  end
  if show_factions and grid_out then
    local wanted = {}
    for _, id in ipairs(sb2_util.sortedKeys(used)) do wanted[fill_index[id]] = id end
    local regions = sb2_map_marks.regions(grid_out, grid_out.values, wanted, config.region_label_min_cells)
    table.sort(regions, function(a, b)
      if a.cells ~= b.cells then return a.cells > b.cells end
      return a.cell.index < b.cell.index
    end)
    for _, region in ipairs(regions) do
      local id = wanted[region.value]
      local def = fcfg.factions[id]
      local text = sb2_map_marks.cleanName(opts.translate(def.name_key), config.name_max_chars)
      if text then
        nameLabel(region.at, text, color("name:" .. id, def.color), edge_index[id], 18, { 0, 14, -36 })
      end
    end
  end
  local faction_names = #names
  if station_name and (show_factions or show_trade) and opts.scale >= config.name_min_scale then
    for _, s in ipairs(systems) do
      if _inWindow({ s.x, s.y }, window, 0) then
        local first, more = nil, 0
        for _, sid in ipairs(s.station_ids) do
          local name = sb2_map_marks.cleanName(station_name(sid, view_coords[sid]), config.name_max_chars)
          if name then
            if first then more = more + 1 else first = name end
          end
        end
        if first then
          if more > 0 then first = first .. " +" .. more end
          nameLabel({ s.x, s.y }, first, text_i, color("station_border", colors.route_lost), -6, { 0, -13 })
        end
      end
    end
  end
  stats.names_hidden = sb2_map_marks.placeNames(labels, names, opts.scale, sb2_map_layers.LIMITS.labels)
  stats.names = #names - stats.names_hidden
  stats.station_names = #names - faction_names
  for i = 1, #labels do
    local l = labels[i]
    marks.texts[#marks.texts + 1] = { at = { l.at[1] + ax, l.at[2] + ay }, offset = { l.offset[1], l.offset[2] - 6 },
      text = l.lines[1][1], color = palette[l.lines[1][2] + 1] }
  end
  sb2_util.require(#palette <= sb2_map_layers.LIMITS.palette, "map: " .. #palette
    .. " palette colors exceed the limit " .. sb2_map_layers.LIMITS.palette)
  stats.rings, stats.labels, stats.lines, stats.dots = #rings, #labels, #lines, #dots

  if #rings > 0 then
    territory = territory or { v = 1, z = "under", palette = palette, transform = { scale = opts.scale } }
    territory.rings = rings
  end
  local layers = {}
  if territory then layers[#layers + 1] = { name = sb2_map_layers.TERRITORY_LAYER, spec = territory } end
  if #lines > 0 then
    local spec = { v = 1, z = "over", palette = palette, transform = { scale = opts.scale }, lines = lines }
    if #dots > 0 then spec.dots = dots end
    layers[#layers + 1] = { name = sb2_map_layers.ROUTE_LAYER, spec = spec }
  end
  if #labels > 0 then
    layers[#layers + 1] = { name = sb2_map_layers.LABEL_LAYER,
      spec = { v = 1, z = "over", palette = palette, transform = { scale = opts.scale }, labels = labels } }
  end
  stats.ms = clock and (clock() - t0) * 1000 or nil
  return { layers = layers, fallback = { segments = segments, colors = palette, marks = marks }, summary = summary,
    wars = all_wars, stats = stats, anchor = { ax, ay }, grid = grid_out, routes = routes,
    convoys_by_system = convoys.by_system, raids = show_conflicts and convoys.raids or {} }
end

_G["sb2_map_layers"] = sb2_map_layers
return sb2_map_layers
