-- mod/scripts/sb2_asl_field.lua
-- Bojisko utoku na stanicu (docs/station-assault.md 3.6): riadiaci bod (pickPoint, 3.6.1) a genericky
-- prieskum nastupnych bodov (newScan, 3.6.2) nad mriezkou dlazdic. Cisty modul: svet vidi iba cez adapter,
-- takze ho testy krmia syntetickou mriezkou a sonda S-A5 / neskorsi agent stanice enginom.
-- Adapter (suradnice dlazdic, cele cisla):
--   solid(x, y) -> bool      kolizia Block/Slippery/Null (dvere a plosiny su priechodne)
--   floor(x, y) -> bool      kolizia Block/Slippery/Platform (da sa na tom stat)
--   liquid(x, y) -> number   hladina 0..1 (0 = bez kvapaliny)
--   dungeon(x, y) -> number  dungeonId (iba ak scan.same_dungeon)
--   world_w, world_h         velkost sveta v dlazdiciach (nil = bez orezania)
-- Prieskum bezi po castiach: scan:step(budget) spravi najviac budget.units jednotiek (jednotka = test jednej
-- bunky), alebo kym budget.clock() - start >= budget.seconds. Vysledok je rovnaky pri akomkolvek rozdeleni.
-- Used by: sb2_asl_probe (sonda S-A5, PC-P3), neskor sb2_assault (A0) a sb2_site_survey (srdce miesta)
-- Performance: O(buniek) dotazov adaptera, strop cells_max; po castiach s rozpoctom (3.6.2, 11)
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local sb2_asl_field = {}

sb2_asl_field.SCHEMA_VERSION = 1
sb2_asl_field.STAND_HEIGHT = 3   -- dlazdice volne nad stojnou bunkou (hrac/NPC)
sb2_asl_field.REASONS = { "no_point", "unprotected", "too_small", "open_space", "few_anchors" }

local floor = math.floor

-- Internal: povinne cisla scan configu
local SCAN_KEYS = { "half_w", "half_h", "cell", "cells_max", "spawn_min_path", "spawn_max_path", "edge_margin",
  "dock_clearance", "anchor_spacing", "anchors_max", "min_anchors", "min_flood_cells" }

-- Public API (stable)
-- Overi scan config (station-assault.md 8.1 validacia). Vyhodi chybu s menom pola; vrati cfg.
function sb2_asl_field.validateScan(cfg)
  if type(cfg) ~= "table" then error("sb2_asl_field: scan config must be a table", 2) end
  for i = 1, #SCAN_KEYS do
    local k = SCAN_KEYS[i]
    if type(cfg[k]) ~= "number" or cfg[k] ~= cfg[k] or cfg[k] < 0 then
      error("sb2_asl_field: scan." .. k .. " must be a non-negative number", 2)
    end
  end
  if cfg.cell < 1 or cfg.cell ~= floor(cfg.cell) then error("sb2_asl_field: scan.cell must be a positive integer", 2) end
  if cfg.spawn_min_path >= cfg.spawn_max_path then error("sb2_asl_field: scan.spawn_min_path must be < spawn_max_path", 2) end
  if cfg.spawn_max_path > cfg.half_w then error("sb2_asl_field: scan.spawn_max_path must be <= half_w", 2) end
  if cfg.min_anchors > cfg.anchors_max then error("sb2_asl_field: scan.min_anchors must be <= anchors_max", 2) end
  if cfg.anchors_max < 1 then error("sb2_asl_field: scan.anchors_max must be >= 1", 2) end
  return cfg
end

-- Public API (stable)
-- Stojna bunka s lavym dolnym rohom (x0, y0): STAND_HEIGHT dlazdic nad nou volnych (sirka c) a pod nou
-- c dlazdic podlahy (Block alebo Platform), station-assault.md 3.6.2 krok 2.
function sb2_asl_field.isStanding(adapter, x0, y0, c)
  for dx = 0, c - 1 do
    if not adapter.floor(x0 + dx, y0 - 1) then return false end
  end
  for dy = 0, sb2_asl_field.STAND_HEIGHT - 1 do
    for dx = 0, c - 1 do
      if adapter.solid(x0 + dx, y0 + dy) then return false end
    end
  end
  return true
end

-- Public API (stable)
-- Stojna poloha v bunke (x0, y0): skusi chodidla v riadkoch y0, y0-1 .. y0-c+1 (mriezka nie je zarovnana na
-- podlahu, inak by podlahy s opacnou paritou nemali ziadnu stojnu bunku). Vrati riadok chodidiel alebo nil.
function sb2_asl_field.standingRow(adapter, x0, y0, c)
  for dy = 0, c - 1 do
    if sb2_asl_field.isStanding(adapter, x0, y0 - dy, c) then return y0 - dy end
  end
  return nil
end

-- Public API (stable)
-- Pocet stojnych buniek v stvorci pos +- radius (mriezka s krokom c zarovnana na pos). Riadiaci bod 3.6.1.
function sb2_asl_field.countStanding(adapter, pos, radius, c)
  local px, py = floor(pos[1]), floor(pos[2])
  local steps = floor(radius / c)
  local n = 0
  for iy = -steps, steps do
    for ix = -steps, steps do
      if sb2_asl_field.standingRow(adapter, px + ix * c, py + iy * c, c) ~= nil then n = n + 1 end
    end
  end
  return n
end

-- Public API (stable)
-- Najblizsia stojna bunka k pos (kruzky buniek 0..max_cells, pevne poradie). Vrati { x, y } (stred chodidiel) alebo nil.
function sb2_asl_field.snapToStanding(adapter, pos, max_cells, c)
  local px, py = floor(pos[1]), floor(pos[2])
  for r = 0, max_cells do
    for iy = -r, r do
      for ix = -r, r do
        if math.max(math.abs(ix), math.abs(iy)) == r then
          local x0, y0 = px + ix * c, py + iy * c
          local row = sb2_asl_field.standingRow(adapter, x0, y0, c)
          if row ~= nil then return { x0 + c / 2, row } end
        end
      end
    end
  end
  return nil
end

-- Public API (stable)
-- Riadiaci bod 3.6.1: prvy kandidat v poradi, ktory existuje a ma v okruhu >= min_standing stojnych buniek.
-- candidates = { { kind, pos = {x, y} | nil, label? } } v poradi configu; countStanding(pos) -> n.
-- Vrati point | nil, tried = { { kind, why = "missing"|"few_standing"|"ok", standing? } }.
function sb2_asl_field.pickPoint(candidates, min_standing, countStanding)
  local tried = {}
  for i = 1, #candidates do
    local c = candidates[i]
    if type(c.pos) ~= "table" then
      tried[#tried + 1] = { kind = c.kind, why = "missing" }
    else
      local n = countStanding(c.pos)
      if n >= min_standing then
        tried[#tried + 1] = { kind = c.kind, why = "ok", standing = n }
        return c, tried
      end
      tried[#tried + 1] = { kind = c.kind, why = "few_standing", standing = n }
    end
  end
  return nil, tried
end

-- Internal: bunka cx, cy -> lavy dolny roh v dlazdiciach
local function _origin(s, cx, cy) return s.rx0 + cx * s.c, s.ry0 + cy * s.c end

-- Internal: priechodna bunka (krok 1)
local function _passable(s, cx, cy)
  local a, c = s.adapter, s.c
  local x0, y0 = _origin(s, cx, cy)
  for dy = 0, c - 1 do
    for dx = 0, c - 1 do
      if a.solid(x0 + dx, y0 + dy) then return false end
    end
  end
  local lv = a.liquid(x0, y0)
  if type(lv) == "number" and lv >= s.liquid_max then return false end
  if s.same_dungeon and a.dungeon(x0, y0) ~= s.d0 then
    s.other_dungeon = s.other_dungeon + 1
    return false
  end
  return true
end

-- Public API (stable)
-- Zacne prieskum od bodu p0 = { x, y }. cfg = scan config (validateScan). opts = { dock = {x, y}?, search_cells? }.
-- Vrati objekt scan: scan:step(budget) -> done (bool); scan.result po dokonceni.
function sb2_asl_field.newScan(cfg, p0, adapter, opts)
  sb2_asl_field.validateScan(cfg)
  opts = opts or {}
  local c = cfg.cell
  local px, py = floor(p0[1]), floor(p0[2])
  local hw, hh = cfg.half_w, cfg.half_h
  if type(adapter.world_w) == "number" and 2 * hw + 1 > adapter.world_w then hw = floor((adapter.world_w - 1) / 2) end
  local rx0, rx1, ry0, ry1 = px - hw, px + hw, py - hh, py + hh
  if type(adapter.world_h) == "number" then
    if ry0 < 0 then ry0 = 0 end
    if ry1 > adapter.world_h - 1 then ry1 = adapter.world_h - 1 end
  end
  local s = {
    cfg = cfg, adapter = adapter, c = c, px = px, py = py,
    rx0 = rx0, rx1 = rx1, ry0 = ry0, ry1 = ry1,
    ncols = floor((rx1 - rx0 + 1) / c), nrows = floor((ry1 - ry0 + 1) / c),
    liquid_max = type(cfg.liquid_max) == "number" and cfg.liquid_max or 0.5,
    same_dungeon = cfg.same_dungeon == true and type(adapter.dungeon) == "function",
    open_space_check = cfg.open_space_check ~= false,
    dock = opts.dock, search_cells = opts.search_cells or 3,
    phase = "start", queue = {}, head = 1, dist = {}, blocked = {}, cells = 0, units = 0, steps = 0,
    hit_edge = false, capped = false, other_dungeon = 0, sel_i = 1, candidates = {},
  }
  if s.same_dungeon then s.d0 = adapter.dungeon(px, py) end
  setmetatable(s, { __index = sb2_asl_field._scan })
  return s
end

sb2_asl_field._scan = {}

-- Internal: kluc bunky
local function _key(s, cx, cy) return cy * s.ncols + cx end

-- Internal: start - bunka p0, pripadne najblizsia priechodna v okruhu search_cells
local function _start(s)
  local cx, cy = floor((s.px - s.rx0) / s.c), floor((s.py - s.ry0) / s.c)
  for r = 0, s.search_cells do
    for iy = -r, r do
      for ix = -r, r do
        if math.max(math.abs(ix), math.abs(iy)) == r then
          local x, y = cx + ix, cy + iy
          if x >= 0 and y >= 0 and x < s.ncols and y < s.nrows then
            s.units = s.units + 1
            if _passable(s, x, y) then
              local k = _key(s, x, y)
              s.dist[k] = 0
              s.queue[1] = k
              s.cells = 1
              s.start_cell = { x, y }
              return true
            end
          end
        end
      end
    end
  end
  return false
end

-- Internal: jedna jednotka zaplavy (vyber z fronty a test susedov); vrati false, ked je zaplava hotova
local NEIGH = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }
local function _floodUnit(s)
  local k = s.queue[s.head]
  if k == nil then return false end
  s.head = s.head + 1
  local cx, cy = k % s.ncols, floor(k / s.ncols)
  local d = s.dist[k]
  for i = 1, 4 do
    local x, y = cx + NEIGH[i][1], cy + NEIGH[i][2]
    if x < 0 or y < 0 or x >= s.ncols or y >= s.nrows then
      s.hit_edge = true
    else
      local nk = _key(s, x, y)
      if s.dist[nk] == nil and not s.blocked[nk] then
        s.units = s.units + 1
        if _passable(s, x, y) then
          s.dist[nk] = d + 1
          s.queue[#s.queue + 1] = nk
          s.cells = s.cells + 1
          if s.cells >= s.cfg.cells_max then
            s.capped = true
            return false
          end
        else
          s.blocked[nk] = true
        end
      end
    end
  end
  return true
end

-- Internal: jedna jednotka vyberu (krok 2-3 pre jednu bunku z fronty v poradi BFS)
local function _selectUnit(s)
  local k = s.queue[s.sel_i]
  if k == nil then return false end
  s.sel_i = s.sel_i + 1
  local cfg, c = s.cfg, s.c
  local d = s.dist[k] * c
  if d < cfg.spawn_min_path or d > cfg.spawn_max_path then return true end
  local cx, cy = k % s.ncols, floor(k / s.ncols)
  local x0, y0 = _origin(s, cx, cy)
  local m = cfg.edge_margin
  if x0 - s.rx0 < m or s.rx1 - (x0 + c - 1) < m or y0 - s.ry0 < m or s.ry1 - (y0 + c - 1) < m then return true end
  local fx = x0 + c / 2
  if s.dock ~= nil then
    local dx, dy = fx - s.dock[1], y0 - s.dock[2]
    if dx * dx + dy * dy < cfg.dock_clearance * cfg.dock_clearance then
      s.dock_rejected = (s.dock_rejected or 0) + 1
      return true
    end
  end
  s.units = s.units + 1
  local fy = sb2_asl_field.standingRow(s.adapter, x0, y0, c)
  if fy == nil then return true end
  s.candidates[#s.candidates + 1] = { key = k, x = fx, y = fy, d = d, side = fx < s.px and "left" or "right" }
  return true
end

-- Internal: krok 4 - vyber bodov (zoradit podla d zostupne, rozostup, striedanie stran)
local function _pick(s)
  local cfg = s.cfg
  local list = s.candidates
  table.sort(list, function(a, b)
    if a.d ~= b.d then return a.d > b.d end
    return a.key < b.key
  end)
  local by_side = { left = {}, right = {} }
  for i = 1, #list do local l = by_side[list[i].side]; l[#l + 1] = list[i] end
  local chosen, used = {}, {}
  local sp2 = cfg.anchor_spacing * cfg.anchor_spacing
  local function take(side)
    local l = by_side[side]
    for i = 1, #l do
      local a = l[i]
      if not used[a.key] then
        local ok = true
        for j = 1, #chosen do
          local dx, dy = a.x - chosen[j].x, a.y - chosen[j].y
          if dx * dx + dy * dy < sp2 then ok = false break end
        end
        used[a.key] = true
        if ok then return a end
      end
    end
    return nil
  end
  local side = (list[1] ~= nil and list[1].side) or "left"
  local exhausted = {}
  while #chosen < cfg.anchors_max and not (exhausted.left and exhausted.right) do
    if exhausted[side] then
      side = side == "left" and "right" or "left"
    else
      local a = take(side)
      if a == nil then
        exhausted[side] = true
      else
        chosen[#chosen + 1] = a
        side = side == "left" and "right" or "left"
      end
    end
  end
  return chosen
end

-- Public API (stable)
-- Verdikt kroku 5 nad vysledkom prieskumu. extra = { protected = bool|nil } (3.7.1). Vrati verdict, reason|nil.
function sb2_asl_field.verdict(res, cfg, extra)
  extra = extra or {}
  if res.no_point then return "instance", "no_point" end
  if extra.protected == false then return "instance", "unprotected" end
  if res.cells < cfg.min_flood_cells then return "instance", "too_small" end
  if cfg.open_space_check ~= false and (res.hit_edge or res.capped) then return "instance", "open_space" end
  local n = #res.anchors
  if n >= cfg.min_anchors and ((res.left > 0 and res.right > 0) or n >= 4) then return "station", nil end
  return "instance", "few_anchors"
end

-- Internal: dokoncenie
local function _finish(s)
  local anchors = s.phase == "failed" and {} or _pick(s)
  local left, right = 0, 0
  for i = 1, #anchors do if anchors[i].side == "left" then left = left + 1 else right = right + 1 end end
  s.result = {
    no_point = s.phase == "failed", cells = s.cells, hit_edge = s.hit_edge, capped = s.capped,
    anchors = anchors, left = left, right = right, candidates = #s.candidates, units = s.units,
    steps = s.steps, other_dungeon = s.other_dungeon, dock_rejected = s.dock_rejected or 0,
    start_cell = s.start_cell, rect = { s.rx0, s.ry0, s.rx1, s.ry1 },
  }
  s.result.verdict, s.result.reason = sb2_asl_field.verdict(s.result, s.cfg)
  s.phase = "done"
end

-- Public API (stable)
-- Jeden rez prace. budget = { units = max jednotiek (povinne), clock = fn() -> s | nil, seconds = rozpocet | nil }.
-- Vrati true, ked je prieskum hotovy (vysledok v scan.result), a pocet jednotiek tohto rezu.
function sb2_asl_field._scan:step(budget)
  if self.phase == "done" then return true, 0 end
  self.steps = self.steps + 1
  local start_units = self.units
  local max_units = budget.units or 100
  local clock, seconds = budget.clock, budget.seconds
  local t0 = clock and clock() or 0
  local next_check = 4
  local function over()
    local used = self.units - start_units
    if used >= max_units then return true end
    if clock ~= nil and seconds ~= nil and used >= next_check then
      next_check = used + 4
      if clock() - t0 >= seconds then return true end
    end
    return false
  end
  if self.phase == "start" then
    if _start(self) then self.phase = "flood" else
      self.phase = "failed"
      _finish(self)
      return true, self.units - start_units
    end
  end
  while self.phase == "flood" do
    if not _floodUnit(self) then self.phase = "select" break end
    if over() then return false, self.units - start_units end
  end
  while self.phase == "select" do
    if not _selectUnit(self) then
      _finish(self)
      return true, self.units - start_units
    end
    if over() then return false, self.units - start_units end
  end
  return self.phase == "done", self.units - start_units
end

-- Public API (stable)
-- Cely prieskum naraz (testy, nastroje). Vrati result.
function sb2_asl_field.scanAll(cfg, p0, adapter, opts)
  local s = sb2_asl_field.newScan(cfg, p0, adapter, opts)
  while not s:step({ units = 1e9 }) do end
  return s.result
end

_G["sb2_asl_field"] = sb2_asl_field
return sb2_asl_field
