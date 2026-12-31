-- mod/scripts/sb2_price_graph.lua
-- Cista prezentacna logika grafu historie ceny (docs/price-history.md 2, 3): vyber znaciek zo
-- zaznamov Event Logu a konvojov, mierka na pixely a zoznam kresliacich prikazov pre canvas.
-- Ziadne widget/world API; prikazy vykona sb2_price_graph_panel (a nahlad panelu bez hry).
-- Used by: sb2_price_graph_panel, tools/gen_price_graph_preview.py
-- Performance: cold path (vyber riadku / prichod dat); nic per frame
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
local sb2_market_view = sb2_load("sb2_market_view")

local sb2_price_graph = {}

-- Internal: typ zaznamu Event Logu -> { druh znacky, podla coho sa paruje }
local LOG_KINDS = {
  ["faction.blockade_start"] = { "blockade_start", "station" },
  ["faction.blockade_end"] = { "blockade_end", "station" },
  ["market.player_pressure"] = { "pressure", "item" },
  ["market.price_shock"] = { "price_shock", "item" },
  ["market.shortage"] = { "shortage", "category" },
  ["market.shortage_wide"] = { "shortage", "category" },
  ["market.shortage_end"] = { "shortage_end", "category" },
  ["market.shortage_end_wide"] = { "shortage_end", "category" },
  ["market.surplus"] = { "surplus", "category" },
  ["market.surplus_wide"] = { "surplus", "category" },
  ["market.surplus_end"] = { "surplus_end", "category" },
  ["market.surplus_end_wide"] = { "surplus_end", "category" },
  ["convoy.delayed"] = { "delayed", "convoy" },
  ["convoy.lost"] = { "lost", "convoy" },
}

-- Internal: zaznam sa tyka stanice? (Event Log skracuje ids na 64 znakov; _wide ma dalsie v sub)
local function _atStation(rec, station)
  if rec.p.station == station then return true end
  if type(rec.sub) == "table" then
    for i = 1, #rec.sub do
      if rec.sub[i] == "st:" .. station then return true end
    end
  end
  return false
end

-- Internal
local function _matches(rec, by, q, station)
  local p = rec.p
  if by == "convoy" then return p.to == station and p.category == q.category end
  if not _atStation(rec, station) then return false end
  if by == "item" then return p.item == q.item end
  if by == "category" then return q.category ~= nil and p.category == q.category end
  return true
end

-- Public API (stable)
-- Znacky v okne [from_day, to_day] pre polozku. q = { records, station_id, item, category, from_day,
-- to_day, arrivals = {day}, departures = {day}, kinds = { kind = { priority } }, max }.
-- Vrati { { day, kind, p } } zoradene podla dna a pocet vynechanych. Rovnaky druh v den sa zluci.
function sb2_price_graph.markers(q)
  sb2_util.require(type(q) == "table" and type(q.kinds) == "table", "price graph markers: kinds required")
  local station = sb2_util.truncateUtf8(tostring(q.station_id or ""), 64)
  local found, seen = {}, {}
  local function add(day, kind, p)
    if type(day) ~= "number" or day < q.from_day or day > q.to_day then return end
    local key = kind .. "@" .. day
    if seen[key] then return end
    sb2_util.require(q.kinds[kind] ~= nil, "price graph markers: no config for kind " .. kind)
    seen[key] = true
    found[#found + 1] = { day = day, kind = kind, p = p or {} }
  end
  for i = 1, #(q.records or {}) do
    local rec = q.records[i]
    local def = LOG_KINDS[rec.t]
    if def ~= nil and type(rec.p) == "table" and _matches(rec, def[2], q, station) then add(rec.d, def[1], rec.p) end
  end
  for i = 1, #(q.arrivals or {}) do add(q.arrivals[i], "arrival") end
  for i = 1, #(q.departures or {}) do add(q.departures[i], "departure") end
  table.sort(found, function(a, b)
    local x, y = q.kinds[a.kind].priority, q.kinds[b.kind].priority
    if x ~= y then return x < y end
    return a.day > b.day
  end)
  local omitted = 0
  while #found > (q.max or #found) do
    found[#found] = nil
    omitted = omitted + 1
  end
  table.sort(found, function(a, b)
    if a.day ~= b.day then return a.day < b.day end
    return q.kinds[a.kind].priority < q.kinds[b.kind].priority
  end)
  return found, omitted
end

-- Public API (stable): text znacky "Blokada Apex"; ctx = { translate, faction_name }
function sb2_price_graph.markerText(marker, ctx)
  local T, p = ctx.translate, marker.p
  local key = "graph.marker." .. marker.kind
  if marker.kind == "blockade_start" or marker.kind == "blockade_end" then
    return T(key, ctx.faction_name(p.faction))
  end
  if marker.kind == "price_shock" then return T(key, sb2_market_view.formatPct(p.pct or 0, T, true)) end
  if marker.kind == "pressure" then
    return T(key, sb2_market_view.formatPct(p.pct or 0, T, true), tostring(p.player or "?"))
  end
  return T(key)
end

-- Public API (stable): "^#ff6056;" -> { 255, 96, 86, alpha }
function sb2_price_graph.rgb(code, alpha)
  local r, g, b = string.match(tostring(code), "#(%x%x)(%x%x)(%x%x)")
  sb2_util.require(r ~= nil, "price graph: color must be ^#rrggbb; got " .. tostring(code))
  return { tonumber(r, 16), tonumber(g, 16), tonumber(b, 16), alpha or 255 }
end

-- Public API (stable)
-- Mierka: points { {day, price} } (aspon 1), base; rect { left, bottom, right, top } v px canvasu.
-- Vrati { lo, hi, x = fn(day), y = fn(price) }; jeden den je v strede, konstantna cena dostane rozsah +-1.
function sb2_price_graph.scale(points, base, rect)
  sb2_util.require(#points > 0, "price graph scale: no points")
  local lo, hi = base or points[1].price, base or points[1].price
  for i = 1, #points do
    lo, hi = math.min(lo, points[i].price), math.max(hi, points[i].price)
  end
  if hi == lo then lo, hi = lo - 1, hi + 1 end
  local from, to = points[1].day, points[#points].day
  local w, h = rect.right - rect.left, rect.top - rect.bottom
  return { lo = lo, hi = hi,
    x = function(day)
      if to == from then return math.floor(rect.left + w / 2 + 0.5) end
      return math.floor(rect.left + (day - from) / (to - from) * w + 0.5)
    end,
    y = function(price) return math.floor(rect.bottom + (price - lo) / (hi - lo) * h + 0.5) end }
end

-- Public API (stable)
-- Kresliace prikazy canvasu. m = { cfg = sb2.priceGraph, colors = sb2.colors, metrics, translate,
-- faction_name, thousands, message = text namiesto grafu | nil, points, base, markers, omitted,
-- status = text pod legendou | nil }.
-- Prikaz: { kind = "rect", rect, color } | { kind = "line", from, to, color, width }
--       | { kind = "text", text, position, h, v, size, color }.
function sb2_price_graph.layout(m)
  local cfg, T = m.cfg, m.translate
  local width, height = cfg.size[1], cfg.size[2]
  local ops = {}
  local function rect(r, color) ops[#ops + 1] = { kind = "rect", rect = r, color = color } end
  local function line(a, b, color, w) ops[#ops + 1] = { kind = "line", from = a, to = b, color = color, width = w or 1 } end
  local function text(s, x, y, h, v, color)
    ops[#ops + 1] = { kind = "text", text = s, position = { x, y }, h = h, v = v, size = cfg.fontSize, color = color }
  end
  local axis, label = cfg.axisColor, cfg.labelColor
  rect({ 0, 0, width, height }, cfg.background)
  if m.message ~= nil then
    text(m.message, math.floor(width / 2), math.floor(height / 2), "mid", "mid", label)
    return ops
  end
  local plot = cfg.plot
  local points = m.points
  local s = sb2_price_graph.scale(points, m.base, plot)
  line({ plot.left - 2, plot.bottom - 1 }, { plot.left - 2, plot.top + 1 }, axis)
  line({ plot.left - 2, plot.bottom - 1 }, { plot.right + 2, plot.bottom - 1 }, axis)
  text(sb2_market_view.formatInt(s.hi, m.thousands), plot.left - 4, plot.top, "right", "mid", label)
  text(sb2_market_view.formatInt(s.lo, m.thousands), plot.left - 4, plot.bottom, "right", "mid", label)
  if m.base ~= nil then
    local y, x = s.y(m.base), plot.left
    while x < plot.right do
      line({ x, y }, { math.min(x + 4, plot.right), y }, cfg.baseColor)
      x = x + 7
    end
  end
  for i = 1, #(m.markers or {}) do
    local mk = m.markers[i]
    local x, color = s.x(mk.day), cfg.kinds[mk.kind].color
    line({ x, plot.bottom }, { x, plot.top }, { color[1], color[2], color[3], 110 })
    rect({ x - 2, plot.top, x + 2, plot.top + 4 }, color)
  end
  for i = 1, #points do
    local p = points[i]
    local at = { s.x(p.day), s.y(p.price) }
    if i > 1 then
      local q = points[i - 1]
      local dir = p.price - q.price
      local code = (dir > 0 and m.colors.up) or (dir < 0 and m.colors.down) or m.colors.flat
      line({ s.x(q.day), s.y(q.price) }, at, sb2_price_graph.rgb(code), 2)
    end
    if #points == 1 or i == #points then
      rect({ at[1] - 2, at[2] - 2, at[1] + 2, at[2] + 2 }, cfg.pointColor)
    end
  end
  text(T("graph.axisDay", points[1].day), plot.left, plot.bottom - 2, "left", "top", label)
  if #points > 1 then
    text(T("graph.axisDay", points[#points].day), plot.right, plot.bottom - 2, "right", "top", label)
  end
  -- legenda vpravo, zhora nadol
  local y = height - 1
  local function legend(s2, color)
    text(sb2_market_view.fitText(s2, cfg.legendWidth, m.metrics), cfg.legendX, y, "left", "top", color)
    y = y - cfg.lineHeight
  end
  if m.base ~= nil then legend(T("graph.base", sb2_market_view.formatInt(m.base, m.thousands)), cfg.baseColor) end
  local ctx = { translate = T, faction_name = m.faction_name }
  for i = 1, #(m.markers or {}) do
    local mk = m.markers[i]
    legend(T("graph.day", mk.day, sb2_price_graph.markerText(mk, ctx)), cfg.kinds[mk.kind].color)
  end
  if (m.omitted or 0) > 0 then legend(T("graph.more", m.omitted), label) end
  if m.status ~= nil then legend(m.status, label) end
  return ops
end

-- Public API (stable): pocet znaciek, ktory sa zmesti do legendy (zaklad + pripadne "+N" a stav)
function sb2_price_graph.markerCapacity(cfg, has_status)
  local lines = math.floor(cfg.size[2] / cfg.lineHeight)
  return math.max(0, math.min(cfg.maxMarkers, lines - 2 - (has_status and 1 or 0)))
end

_G["sb2_price_graph"] = sb2_price_graph
return sb2_price_graph
