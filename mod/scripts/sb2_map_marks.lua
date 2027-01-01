-- mod/scripts/sb2_map_marks.lua
-- Mena, konvoje a udalosti na mape galaxie (docs/galaxy-map.md, P2): suvisle oblasti uzemia a ich
-- popisky, rozmiestnenie popiskov bez prekrytia, trasy konvojov s rizikom, znacky prepadov,
-- hit test trasy a primitiva pre Lua fallback. Cisty modul: ziadne widget/world/celestial API,
-- polohy su v jednotkach vesmiru (vrstvy F14 relativne ku kotve volajuceho).
-- Used by: sb2_map_layers.build, sb2_map_overlay (routeAt, screenMarks), testy
-- Performance: cold path (build), screenMarks() iba pri zmene kamery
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
local sb2_station = sb2_load("sb2_station")
local sb2_convoy_view = sb2_load("sb2_convoy_view")
local sb2_faction_state = sb2_load("sb2_faction_state")

local sb2_map_marks = {}

sb2_map_marks.CHAR_PX = 5        -- odhad sirky znaku fontu 8 (engine meranie textu tu nie je)
sb2_map_marks.LABEL_HEIGHT = 12  -- vyska jednoriadkoveho stitku v px

local floor, max, min, abs, sqrt = math.floor, math.max, math.min, math.abs, math.sqrt

local function _isNumber(v) return type(v) == "number" and v == v end

-- Internal: pocet znakov UTF-8
local function _length(s)
  local _, extra = string.gsub(s, "[\128-\191]", "")
  return #s - extra
end

-- Public API (stable)
-- Meno bez farebnych kodov ^...; a okrajovych medzier, skratene na max_chars znakov (UTF-8).
-- nil pre prazdny alebo nestringovy vstup.
function sb2_map_marks.cleanName(name, max_chars)
  if type(name) ~= "string" then return nil end
  local s = name:gsub("%^[^;]*;", ""):gsub("^%s+", ""):gsub("%s+$", "")
  if s == "" then return nil end
  if max_chars and _length(s) > max_chars then
    local out, n = {}, 0
    for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
      n = n + 1
      if n > max_chars - 2 then break end
      out[#out + 1] = ch
    end
    s = table.concat(out) .. ".."
  end
  return s
end

-- Public API (stable)
-- Suvisle (4-susedia) oblasti buniek s rovnakou hodnotou z `wanted`. grid = { i0, j0, w, h, size },
-- values[j*w+i+1]. Vrati { { value, cells, cell = { index, i, j }, at = { ux, uy } } }, kde `cell`
-- patri oblasti a je najblizsie k jej tazisku. Poradie deterministicke (prva bunka oblasti).
function sb2_map_marks.regions(grid, values, wanted, min_cells)
  local w, h = grid.w, grid.h
  local seen, out = {}, {}
  for start = 1, w * h do
    local v = values[start]
    if not seen[start] and v ~= nil and wanted[v] then
      seen[start] = true
      local stack, members, sx, sy = { start }, {}, 0, 0
      while #stack > 0 do
        local idx = stack[#stack]
        stack[#stack] = nil
        local i, j = (idx - 1) % w, floor((idx - 1) / w)
        members[#members + 1] = idx
        sx, sy = sx + i, sy + j
        if i > 0 and not seen[idx - 1] and values[idx - 1] == v then seen[idx - 1] = true; stack[#stack + 1] = idx - 1 end
        if i < w - 1 and not seen[idx + 1] and values[idx + 1] == v then seen[idx + 1] = true; stack[#stack + 1] = idx + 1 end
        if j > 0 and not seen[idx - w] and values[idx - w] == v then seen[idx - w] = true; stack[#stack + 1] = idx - w end
        if j < h - 1 and not seen[idx + w] and values[idx + w] == v then seen[idx + w] = true; stack[#stack + 1] = idx + w end
      end
      local n = #members
      if n >= (min_cells or 1) then
        local cx, cy = sx / n, sy / n
        local best, bd
        for k = 1, n do
          local idx = members[k]
          local dx, dy = (idx - 1) % w - cx, floor((idx - 1) / w) - cy
          local d = dx * dx + dy * dy
          if best == nil or d < bd or (d == bd and idx < best) then best, bd = idx, d end
        end
        local i, j = (best - 1) % w, floor((best - 1) / w)
        out[#out + 1] = { value = v, cells = n, cell = { index = best, i = i, j = j },
          at = { (grid.i0 + i + 0.5) * grid.size, (grid.j0 + j + 0.5) * grid.size } }
      end
    end
  end
  return out
end

-- Public API (stable)
-- Sirka boxu jednoriadkoveho stitku v px (odhad).
function sb2_map_marks.labelWidth(text) return sb2_map_marks.CHAR_PX * _length(text) + 4 end

-- Internal: box stitku v px (box vlavo hore = at*scale + offset, y hore)
local function _box(label, offset_y, scale)
  local x = label.at[1] * scale + label.offset[1]
  local y = label.at[2] * scale + offset_y
  return { x = x, y = y, w = sb2_map_marks.labelWidth(label.lines[1][1]) }
end

local function _overlaps(a, list)
  for i = 1, #list do
    local b = list[i]
    if a.x < b.x + b.w and b.x < a.x + a.w and abs(a.y - b.y) < sb2_map_marks.LABEL_HEIGHT then return true end
  end
  return false
end

-- Public API (stable)
-- Popisky mien: kazdy kandidat { label = { at, offset, lines, box }, shifts = { dy, ... } } sa prida za
-- uz obsadene `labels` na prvy posun bez prekrytia; inak (alebo nad `limit`) sa skryje.
-- Upravuje `labels`, vrati pocet skrytych. Poradie kandidatov = priorita.
function sb2_map_marks.placeNames(labels, candidates, scale, limit)
  local placed = {}
  for i = 1, #labels do placed[i] = _box(labels[i], labels[i].offset[2], scale) end
  local hidden = 0
  for i = 1, #candidates do
    local c = candidates[i]
    local label, done = c.label, false
    if #labels < limit then
      for _, dy in ipairs(c.shifts or { 0 }) do
        local box = _box(label, label.offset[2] + dy, scale)
        if not _overlaps(box, placed) then
          label.offset = { label.offset[1], label.offset[2] + dy }
          labels[#labels + 1] = label
          placed[#placed + 1] = box
          done = true
          break
        end
      end
    end
    if not done then hidden = hidden + 1 end
  end
  return hidden
end

-- Public API (stable)
-- Uroven rizika 1..3 z percent (low/med/high) podla cfg.risk_medium_pct / risk_high_pct.
function sb2_map_marks.riskLevel(pct, cfg)
  pct = pct or 0
  if pct >= cfg.risk_high_pct then return 3 end
  if pct >= cfg.risk_medium_pct then return 2 end
  return 1
end

-- Public API (stable)
-- Poloha konvoja na trase 0..1. Zrkadlo nenesie zlomok dna, preto 0.5 v ramci dnesneho dna.
function sb2_map_marks.progress(c, day)
  if c.r <= c.a then return 0.5 end
  return max(0, min(1, (day + 0.5 - c.a) / (c.r - c.a)))
end

local function _validConvoy(c)
  return type(c) == "table" and type(c.s) == "string" and type(c.d) == "string"
    and _isNumber(c.a) and _isNumber(c.r) and type(c.c) == "string"
end

-- Public API (stable)
-- Trasy z klucov zrkadla `c/<id>`. positions: station_id -> { x, y } (jednotky vesmiru), day =
-- ekonomicky den. Vrati { routes = {...}, raids = { { at, station_id, convoy } }, by_system = { key -> {info} },
-- bad, unplaced }. Trasa = dvojica poloh: { key, from, to, level, pct, lost (iba stratene),
-- convoys = { info }, dots = { { t, faction, delayed } } }. Dorucene konvoje sa nekreslia.
function sb2_map_marks.routes(entries, positions, system_keys, day, cfg)
  local out = { routes = {}, raids = {}, by_system = {}, bad = 0, unplaced = 0 }
  local by_key, raided = {}, {}
  for _, key in ipairs(sb2_util.sortedKeys(entries or {})) do
    local c = entries[key]
    if string.sub(key, 1, 2) == "c/" then
      if not _validConvoy(c) then
        out.bad = out.bad + 1
      else
        local status = sb2_convoy_view.status(c, day)
        if status ~= sb2_convoy_view.STATUS_DELIVERED then
          local a, b = positions[c.s], positions[c.d]
          local lost = status == sb2_convoy_view.STATUS_LOST
          local pct = c.kn or c.k or 0
          local info = { id = string.sub(key, 3), from = c.s, to = c.d, category = c.c, status = status,
            depart_day = c.a, arrive_day = c.r, pct = pct, level = sb2_map_marks.riskLevel(pct, cfg),
            sources = c.rs, blocked_by = c.b, faction = c.f, lost = lost }
          for _, sid in ipairs({ c.s, c.d }) do
            local sk = system_keys[sid]
            if sk then
              out.by_system[sk] = out.by_system[sk] or {}
              local list = out.by_system[sk]
              if list[#list] ~= info then list[#list + 1] = info end
            end
          end
          if lost and b and not raided[c.d] then
            raided[c.d] = true
            out.raids[#out.raids + 1] = { at = { b[1], b[2] }, station_id = c.d, convoy = info }
          end
          if not (a and b) then
            out.unplaced = out.unplaced + 1
          elseif a[1] ~= b[1] or a[2] ~= b[2] then
            local forward = a[1] < b[1] or (a[1] == b[1] and a[2] < b[2])
            local p, q = a, b
            if not forward then p, q = b, a end
            local rk = p[1] .. ":" .. p[2] .. ":" .. q[1] .. ":" .. q[2]
            local route = by_key[rk]
            if route == nil then
              route = { key = rk, from = { p[1], p[2] }, to = { q[1], q[2] }, level = 1, pct = 0, lost = true,
                convoys = {}, dots = {} }
              by_key[rk] = route
              out.routes[#out.routes + 1] = route
            end
            route.convoys[#route.convoys + 1] = info
            if not lost then
              route.lost = false
              if pct > route.pct then route.pct, route.level = pct, info.level end
              local t = sb2_map_marks.progress(c, day)
              if not forward then t = 1 - t end
              route.dots[#route.dots + 1] = { t = t, faction = c.f,
                delayed = status == sb2_convoy_view.STATUS_DELAYED }
            end
          end
        end
      end
    end
  end
  table.sort(out.routes, function(x, y) return x.key < y.key end)
  return out
end

-- Public API (stable)
-- Trasa najblizsie k bodu (jednotky vesmiru) do vzdialenosti max_units, inak nil.
function sb2_map_marks.routeAt(routes, ux, uy, max_units)
  local best, bd = nil, max_units
  for i = 1, #(routes or {}) do
    local r = routes[i]
    local ax, ay = r.from[1], r.from[2]
    local dx, dy = r.to[1] - ax, r.to[2] - ay
    local len = dx * dx + dy * dy
    local t = len > 0 and max(0, min(1, ((ux - ax) * dx + (uy - ay) * dy) / len)) or 0
    local ex, ey = ux - ax - t * dx, uy - ay - t * dy
    local d = sqrt(ex * ex + ey * ey)
    if d < bd or (best == nil and d == bd) then best, bd = r, d end
  end
  return best
end

-- Public API (stable)
-- Orezanie usecky (a -> b) na obdlznik {x0, y0, x1, y1} (Liang-Barsky). Vrati parametre t0, t1 (0..1)
-- viditelnej casti alebo nil, ak usecka obdlznik neprechadza.
function sb2_map_marks.clip(ax, ay, bx, by, rect)
  local dx, dy = bx - ax, by - ay
  local t0, t1 = 0, 1
  local p = { -dx, dx, -dy, dy }
  local q = { ax - rect[1], rect[3] - ax, ay - rect[2], rect[4] - ay }
  for i = 1, 4 do
    if p[i] == 0 then
      if q[i] < 0 then return nil end
    else
      local t = q[i] / p[i]
      if p[i] < 0 then t0 = max(t0, t) else t1 = min(t1, t) end
    end
  end
  if t0 >= t1 then return nil end
  return t0, t1
end

local PREVIEW_DAY = 100
local PREVIEW_SPACING = 20 -- jednotky vesmiru medzi hviezdami nahladu, aby sa uzemia dali rozlisit

-- Public API (stable)
-- Nahladove data pre test mapy (docs/galaxy-map.md, P2): vojna, blokada, sporny system, konvoje a
-- prepad nad skutocnymi hviezdami okolo `center`. Nic sa neuklada. systems = { { location = {x,y,z} } }.
-- Vrati { view = { state, stations, day }, convoys, economy_day } alebo nil, ak nie su 4 hviezdy.
function sb2_map_marks.preview(systems, center, fcfg)
  local list = {}
  for _, s in pairs(systems or {}) do
    local c = s.location
    if c then
      list[#list + 1] = { x = c[1], y = c[2], z = c[3], d = (c[1] - center[1]) ^ 2 + (c[2] - center[2]) ^ 2 }
    end
  end
  table.sort(list, function(a, b)
    if a.d ~= b.d then return a.d < b.d end
    if a.x ~= b.x then return a.x < b.x end
    return a.y < b.y
  end)
  local picked = {}
  for i = 1, #list do
    local s, free = list[i], true
    for _, p in ipairs(picked) do
      free = free and (s.x - p.x) ^ 2 + (s.y - p.y) ^ 2 >= PREVIEW_SPACING ^ 2
    end
    if free then picked[#picked + 1] = s end
    if #picked == 4 then break end
  end
  if #picked < 4 then return nil end

  local ids = sb2_util.sortedKeys(fcfg.factions)
  local f1, f2 = ids[1], ids[2]
  sb2_util.require(f1 and f2, "map preview: two factions required")
  local state = sb2_faction_state.new(PREVIEW_DAY, fcfg)
  local shares = { { [f1] = 0.7 }, { [f2] = 0.7 }, { [f1] = 0.45, [f2] = 0.40 }, { [f2] = 0.7 } }
  local stations, id = {}, {}
  for i, s in ipairs(picked) do
    id[i] = string.format("CelestialWorld_%d_%d_%d_0", s.x, s.y, s.z)
    stations[i] = { station_id = id[i], world_coords = { s.x, s.y, s.z } }
    state.influence[id[i]] = shares[i]
  end
  state.factions[f1].at_war_with, state.factions[f1].war_days = f2, 6
  state.factions[f2].at_war_with, state.factions[f2].war_days = f1, 6
  sb2_faction_state.addEvent(state, { type = "blockade", faction = f1, target_station = id[2],
    regional_key = sb2_station.systemKey(stations[2].world_coords),
    started_day = PREVIEW_DAY - 5, expires_day = PREVIEW_DAY + 9 })
  local d = PREVIEW_DAY
  local convoys = {
    ["c/preview_1"] = { s = id[1], d = id[2], f = f2, c = "food", a = d - 1, r = d + 3, k = 10, b = f1,
      rs = { { s = "blockade", f = f1, p = 9 } } },
    ["c/preview_2"] = { s = id[3], d = id[1], f = f1, c = "fuel", a = d - 2, r = d + 1, k = 16,
      rs = { { s = "war", f = f2, p = 7 } } },
    ["c/preview_3"] = { s = id[4], d = id[1], f = f2, c = "ore", a = d, r = d + 4, k = 0 },
    ["c/preview_4"] = { s = id[2], d = id[3], f = f2, c = "ore", a = d - 3, r = d - 1, k = 9, x = "l" },
  }
  return { view = { state = state, stations = stations, day = d }, convoys = convoys, economy_day = d }
end

-- Public API (stable)
-- Fallback bez F14: primitiva marks = { lines = { { from, to, color, width, trim } },
-- boxes = { { at, size|r, color, outline } }, texts = { { at, offset, text, color } } } (jednotky vesmiru,
-- rozmery v px) -> suradnice canvasu. Mimo canvasu sa zahadzuje; nad max_calls sa dalej nekresli,
-- druha navratova hodnota = pocet vynechanych volani.
function sb2_map_marks.screenMarks(marks, camera, scale, canvas_size, max_calls)
  local cw, ch = canvas_size[1], canvas_size[2]
  local shift_x = floor(cw / 2 - camera[1] * scale + 0.5)
  local shift_y = floor(ch / 2 - camera[2] * scale + 0.5)
  local function px(at) return floor(at[1] * scale + 0.5) + shift_x, floor(at[2] * scale + 0.5) + shift_y end
  local function inside(x, y) return x >= 0 and y >= 0 and x < cw and y < ch end
  local canvas_rect = { 0, 0, cw, ch }
  local out = { lines = {}, rects = {}, texts = {} }
  local used, dropped = 0, 0
  local function room(n)
    if used + n > max_calls then dropped = dropped + n; return false end
    used = used + n
    return true
  end
  for _, l in ipairs(marks.lines) do
    local x0, y0 = px(l.from)
    local x1, y1 = px(l.to)
    local len = sqrt((x1 - x0) ^ 2 + (y1 - y0) ^ 2)
    if len > 2 * l.trim then
      local kx, ky = (x1 - x0) / len * l.trim, (y1 - y0) / len * l.trim
      local ax, ay, bx, by = x0 + kx, y0 + ky, x1 - kx, y1 - ky
      local t0, t1 = sb2_map_marks.clip(ax, ay, bx, by, canvas_rect) -- dlha trasa cez canvas ostane viditelna
      if t0 and room(1) then
        out.lines[#out.lines + 1] = { from = { ax + (bx - ax) * t0, ay + (by - ay) * t0 },
          to = { ax + (bx - ax) * t1, ay + (by - ay) * t1 }, color = l.color, width = l.width }
      end
    end
  end
  for _, b in ipairs(marks.boxes) do
    local x, y = px(b.at)
    if inside(x, y) then
      if b.outline then -- kruh blokady ako stvorcovy ramik (4 obdlzniky)
        local r = b.r
        if room(4) then
          for _, rect in ipairs({ { x - r, y - r, x + r, y - r + 1 }, { x - r, y + r - 1, x + r, y + r },
            { x - r, y - r, x - r + 1, y + r }, { x + r - 1, y - r, x + r, y + r } }) do
            out.rects[#out.rects + 1] = { rect = rect, color = b.color }
          end
        end
      elseif room(1) then
        local h = floor(b.size / 2)
        out.rects[#out.rects + 1] = { rect = { x - h, y - h, x - h + b.size, y - h + b.size }, color = b.color }
      end
    end
  end
  for _, t in ipairs(marks.texts) do
    local x, y = px(t.at)
    x, y = x + t.offset[1], y + t.offset[2]
    if inside(x, y) and room(1) then
      out.texts[#out.texts + 1] = { text = t.text, position = { x + 2, y }, color = t.color }
    end
  end
  return out, dropped
end

_G["sb2_map_marks"] = sb2_map_marks
return sb2_map_marks
