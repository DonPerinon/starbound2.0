-- mod/scripts/sb2_sectors.lua
-- Geometria a mena pomenovanych galaktickych sektorov (docs/named-sectors.md 4, 5). Voronoi nad
-- jitterovanou mriezkou stredov: cista funkcia (seed, x, y) -> sektor, rovnaka na hoste aj klientoch.
-- "sector" tu vzdy znamena galakticky sektor (nie engine WorldStorage sector).
-- Pozn.: sb2_prng.hash je linearny polynom, susedne (i, j) by dali takmer rovnaky jitter; preto sa hash
-- premiesa nelinearne (h^5 mod p, presne v double aritmetike, Lua 5.1/5.3/5.4).
-- Used by: sb2_sector_host, sb2_sector_rules, sb2_sector_client, sb2_map_overlay, testy
-- Performance: sectorOf = 9 stredov (cache), radovo mikrosekundy; mena iba pri objaveni / zobrazeni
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
local sb2_prng = sb2_load("sb2_prng")

local sb2_sectors = {}

local floor, format = math.floor, string.format
local P = 2147483647
local SITE_CACHE_MAX = 6000

-- cache stredov a susedstva per geometria (nikdy sa neuklada)
local caches = setmetatable({}, { __mode = "k" })

-- Internal: a * b mod P bez straty presnosti (b rozdelene na 16-bitove polovice)
local function _mulmod(a, b)
  local lo = b % 65536
  local hi = (b - lo) / 65536
  return (((a * hi) % P) * 65536 + a * lo) % P
end

-- Internal: nelinearne premiesanie hashu (bijekcia h -> h^5 mod P), vysledok [1, P-1]
local function _mix(h)
  h = (h + 12345) % P
  local h2 = _mulmod(h, h)
  local h4 = _mulmod(h2, h2)
  local r = _mulmod(h4, h)
  if r == 0 then r = 1 end
  return r
end

-- Public API (stable): geometria z world_seed a configu (`cfg.geometry`)
function sb2_sectors.newGeometry(world_seed, g)
  sb2_util.require(type(world_seed) == "string" or type(world_seed) == "number", "sectors: world_seed required")
  sb2_util.require(type(g) == "table", "sectors: geometry config required")
  return { v = g.v, seed = sb2_prng.hash(world_seed, "sectors", g.v), cell = g.cell_units,
    margin = g.margin, culture_scale = g.culture_scale }
end

-- Public API (stable): overenie geometrie zo stavu / zrkadla
function sb2_sectors.validGeometry(G)
  return type(G) == "table" and type(G.seed) == "number" and type(G.cell) == "number" and G.cell >= 16
    and type(G.margin) == "number" and G.margin >= 0.25 and G.margin <= 0.45
    and type(G.culture_scale) == "number" and G.culture_scale >= 1 and type(G.v) == "number"
end

local function _cache(G)
  local c = caches[G]
  if c == nil then
    c = { sites = {}, n = 0, neighbours = {}, culture = {} }
    caches[G] = c
  end
  return c
end

-- Public API (stable): stred bunky (i, j) v jednotkach mapy
function sb2_sectors.site(G, i, j)
  local c = _cache(G)
  local row = c.sites[i]
  if row == nil then row = {}; c.sites[i] = row end
  local s = row[j]
  if s == nil then
    local r = sb2_prng.new(_mix(sb2_prng.hash(G.seed, "site", i, j)))
    r:next()
    local u1, u2 = r:next(), r:next()
    local m = G.margin
    s = { (i + m + (1 - 2 * m) * u1) * G.cell, (j + m + (1 - 2 * m) * u2) * G.cell }
    c.n = c.n + 1
    if c.n > SITE_CACHE_MAX then c.sites, c.n = {}, 1; row = {}; c.sites[i] = row end
    row[j] = s
  end
  return s[1], s[2]
end

-- Public API (stable)
function sb2_sectors.id(i, j) return format("sc_%d_%d", i, j) end

-- Public API (stable): "sc_3_-7" -> 3, -7 (nil pri zlom id)
function sb2_sectors.parseId(id)
  local i, j = string.match(tostring(id), "^sc_(%-?%d+)_(%-?%d+)$")
  if i == nil then return nil end
  return tonumber(i), tonumber(j)
end

-- Internal: indexy vitaznej bunky; remiza = mensie j, potom mensie i (poradie cyklov)
local function _winner(G, x, y)
  local i0, j0 = floor(x / G.cell) + 0, floor(y / G.cell) + 0  -- "+ 0" zbavi sa -0.0
  local bi, bj, best = nil, nil, nil
  local site = sb2_sectors.site
  for j = j0 - 1, j0 + 1 do
    for i = i0 - 1, i0 + 1 do
      local sx, sy = site(G, i, j)
      local dx, dy = x - sx, y - sy
      local d2 = dx * dx + dy * dy
      if best == nil or d2 < best then bi, bj, best = i, j, d2 end
    end
  end
  return bi, bj
end

-- Public API (stable): id sektora bodu (x, y)
function sb2_sectors.sectorOf(G, x, y)
  local i, j = _winner(G, x, y)
  return format("sc_%d_%d", i, j), i, j
end

-- Public API (stable): z kluca systemu "system_x_y_z" (z sa ignoruje); nil pre neplatny kluc
function sb2_sectors.sectorOfKey(G, key)
  local x, y = string.match(tostring(key), "^system_(%-?%d+)_(%-?%d+)_%-?%d+$")
  if x == nil then return nil end
  return sb2_sectors.sectorOf(G, tonumber(x), tonumber(y))
end

-- Public API (stable): stred sektora (pre stitky)
function sb2_sectors.center(G, id)
  local i, j = sb2_sectors.parseId(id)
  sb2_util.require(i ~= nil, "sectors: bad sector id " .. tostring(id))
  return sb2_sectors.site(G, i, j)
end

-- Public API (stable)
-- Susedne sektory (Gabrielov test nad 8-okolim mriezky), zoradene. Symetricke.
function sb2_sectors.neighbours(G, id)
  local c = _cache(G)
  local list = c.neighbours[id]
  if list ~= nil then return list end
  local i, j = sb2_sectors.parseId(id)
  sb2_util.require(i ~= nil, "sectors: bad sector id " .. tostring(id))
  list = {}
  local ax, ay = sb2_sectors.site(G, i, j)
  for dj = -1, 1 do
    for di = -1, 1 do
      if di ~= 0 or dj ~= 0 then
        local bx, by = sb2_sectors.site(G, i + di, j + dj)
        local wi, wj = _winner(G, (ax + bx) / 2, (ay + by) / 2)
        if (wi == i and wj == j) or (wi == i + di and wj == j + dj) then
          list[#list + 1] = sb2_sectors.id(i + di, j + dj)
        end
      end
    end
  end
  table.sort(list)
  c.neighbours[id] = list
  return list
end

-- Internal: hodnota [0, 1) v uzle (I, J) pola kultury `name`
local function _node(G, name, I, J)
  return (_mix(sb2_prng.hash(G.seed, "culture", name, I, J)) - 1) / (P - 1)
end

-- Public API (stable): kultura mien bunky (i, j): argmax vaha * interpolovane pole
function sb2_sectors.cultureOf(G, names, i, j)
  local c = _cache(G)
  local key = i .. "_" .. j
  local hit = c.culture[key]
  if hit ~= nil and c.culture_names == names then return hit end
  if c.culture_names ~= names then c.culture, c.culture_names = {}, names end
  local scale = G.culture_scale
  local I, J = floor(i / scale) + 0, floor(j / scale) + 0
  local fx, fy = i / scale - I, j / scale - J
  local best, best_v = nil, -1
  for _, name in ipairs(sb2_util.sortedKeys(names.cultures)) do
    local w = names.cultures[name].weight
    if w > 0 then
      local a = _node(G, name, I, J) * (1 - fx) + _node(G, name, I + 1, J) * fx
      local b = _node(G, name, I, J + 1) * (1 - fx) + _node(G, name, I + 1, J + 1) * fx
      local v = w * (a * (1 - fy) + b * fy)
      if v > best_v then best, best_v = name, v end
    end
  end
  best = best or "generic"
  c.culture[key] = best
  return best
end

-- Internal
local function _capitalize(s)
  return (s:gsub("^%l", string.upper))
end

local function _forbidden(name, list)
  local low = string.lower(name)
  for i = 1, #(list or {}) do
    if string.find(low, string.lower(list[i]), 1, true) then return true end
  end
  return false
end

-- Internal: meno bunky pre dany salt v kulture (bez kontroly zakazanych)
local function _compose(G, names, culture, i, j, salt)
  local c = names.cultures[culture]
  local r = sb2_prng.new(_mix(sb2_prng.hash(G.seed, "name", i, j, salt, culture)))
  r:next()
  local total = 0
  for k = 1, #c.patterns do total = total + c.patterns[k][1] end
  local roll, pattern = r:next() * total, c.patterns[#c.patterns][2]
  for k = 1, #c.patterns do
    roll = roll - c.patterns[k][1]
    if roll < 0 then pattern = c.patterns[k][2]; break end
  end
  local name = pattern:gsub("{(%a+)}", function(token)
    local list = token == "SUF" and (c.suffixes or names.suffixes) or c.parts[token]
    return list[1 + floor(r:next() * #list)]
  end)
  return _capitalize(name)
end

-- Internal: prve meno bez zakazaneho podretazca od `salt` (najviac 8 pokusov, potom generic)
local function _baseName(G, names, culture, i, j, salt)
  for k = 0, 7 do
    local name = _compose(G, names, culture, i, j, salt + k)
    if not _forbidden(name, names.cultures[culture].forbidden) then return name end
  end
  return _compose(G, names, "generic", i, j, salt + 8)
end

-- Public API (stable)
-- Vlastne meno bunky (i, j): kolizia s menom (salt 0) skorsieho sektora v okoli 5x5 -> salt 1.
-- Vrati meno, kulturu.
function sb2_sectors.nameFor(G, names, i, j)
  local culture = sb2_sectors.cultureOf(G, names, i, j)
  local name = _baseName(G, names, culture, i, j, 0)
  for dj = -2, 2 do
    for di = -2, 2 do
      if dj < 0 or (dj == 0 and di < 0) then
        local oi, oj = i + di, j + dj
        if _baseName(G, names, sb2_sectors.cultureOf(G, names, oi, oj), oi, oj, 0) == name then
          return _baseName(G, names, culture, i, j, 1), culture
        end
      end
    end
  end
  return name, culture
end

-- Public API (stable)
-- Zobrazovane meno: ulozene v stave ma prednost (zamknute pri objaveni), inak generator.
function sb2_sectors.displayName(state_sectors, G, names, id)
  local e = state_sectors and state_sectors[id]
  if e ~= nil and type(e.name) == "string" then return e.name end
  local i, j = sb2_sectors.parseId(id)
  sb2_util.require(i ~= nil, "sectors: bad sector id " .. tostring(id))
  return (sb2_sectors.nameFor(G, names, i, j))
end

-- Public API (stable): odtlacok tabuliek mien (iba na log pri zmene)
function sb2_sectors.namesHash(names)
  local parts = {}
  for _, id in ipairs(sb2_util.sortedKeys(names.cultures)) do
    local c = names.cultures[id]
    parts[#parts + 1] = id .. ":" .. tostring(c.weight)
    for _, k in ipairs(sb2_util.sortedKeys(c.parts)) do parts[#parts + 1] = table.concat(c.parts[k], ",") end
    for i = 1, #c.patterns do parts[#parts + 1] = c.patterns[i][2] end
  end
  return sb2_prng.hash(table.concat(parts, "|"))
end

_G["sb2_sectors"] = sb2_sectors
return sb2_sectors
