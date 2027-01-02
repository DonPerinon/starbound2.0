-- mod/tests/sb2_sectors_test.lua – geometria, kultury a mena pomenovanych sektorov
-- (docs/named-sectors.md 17.1, body 1-7).
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local sb2_sectors = require("sb2_sectors")
local sb2_sector_config = require("sb2_sector_config")
local sb2_prng = require("sb2_prng")
local t = require("sb2_test_harness")
local check, expectError = t.check, t.expectError

local cfg = sb2_sector_config.load()
local names = sb2_sector_config.loadNames()
local function geometry(seed, over)
  local g = { v = 1, cell_units = 80, margin = 0.25, culture_scale = 4 }
  for k, v in pairs(over or {}) do g[k] = v end
  return sb2_sectors.newGeometry(seed, g)
end
local G = geometry("test-seed")

-- 1. determinizmus, id bez ".0"
local G2 = geometry("test-seed")
local same = true
local r = sb2_prng.new(99)
for _ = 1, 500 do
  local x, y = math.floor(r:next() * 20000) - 10000, math.floor(r:next() * 20000) - 10000
  local id = sb2_sectors.sectorOf(G, x, y)
  if id ~= sb2_sectors.sectorOf(G2, x, y) or id:find(".", 1, true) then same = false end
end
check(same, "1: same seed and coordinates give the same sector id without '.0'")
check(sb2_sectors.sectorOfKey(G, "system_120_-340_77") == sb2_sectors.sectorOf(G, 120, -340),
  "1: sectorOfKey reads x and y, ignores z")
check(sb2_sectors.sectorOfKey(G, "system_unknown") == nil and sb2_sectors.sectorOfKey(G, nil) == nil,
  "1: unknown system key has no sector")
check(sb2_sectors.sectorOf(G, 12.0, 34.0) == sb2_sectors.sectorOf(G, 12, 34), "1: float input gives the same id")
local i, j = sb2_sectors.parseId("sc_-3_7")
check(i == -3 and j == 7, "1: parseId")

-- 2. okolie 3x3 = 7x7 hruba sila; margin 0.2 odmietnuty
local function brute(x, y)
  local i0, j0 = math.floor(x / G.cell), math.floor(y / G.cell)
  local best, bi, bj = nil, nil, nil
  for b = j0 - 3, j0 + 3 do
    for a = i0 - 3, i0 + 3 do
      local sx, sy = sb2_sectors.site(G, a, b)
      local d = (x - sx) ^ 2 + (y - sy) ^ 2
      if best == nil or d < best then best, bi, bj = d, a, b end
    end
  end
  return sb2_sectors.id(bi, bj)
end
local bad = 0
r = sb2_prng.new(7)
for _ = 1, 100000 do
  local x, y = r:next() * 2000 - 1000, r:next() * 2000 - 1000
  if sb2_sectors.sectorOf(G, x, y) ~= brute(x, y) then bad = bad + 1 end
end
check(bad == 0, "2: 3x3 neighbourhood matches 7x7 brute force on 100000 points (" .. bad .. " differ)")
local low = {}
for k, v in pairs(cfg) do low[k] = v end
low.geometry = { v = 1, cell_units = 80, margin = 0.2, culture_scale = 4 }
expectError(function() sb2_sector_config.validate(low) end, "margin", "2: margin 0.2 rejected by validation")

-- 3. zaporne suradnice, hranice buniek, +-1e9
local ok = true
for _, x in ipairs({ -1e9, -80.0001, -80, -79.9999, -1, 0, 79.9999, 80, 1e9 }) do
  for _, y in ipairs({ -1e9, -80, 0, 80, 1e9 }) do
    local id = sb2_sectors.sectorOf(G, x, y)
    if sb2_sectors.parseId(id) == nil then ok = false end
    local a, b = sb2_sectors.parseId(id)
    if math.abs(a - math.floor(x / G.cell)) > 1 or math.abs(b - math.floor(y / G.cell)) > 1 then ok = false end
  end
end
check(ok, "3: negative coordinates, cell edges and +-1e9 give a neighbouring cell id")

-- 4. konvexita: vypocet po blokoch (rohy rovnake -> cely blok) = vypocet po bunkach
local mismatch = 0
local STEP = 8
for y0 = -80, 72, STEP do
  for x0 = -104, 96, STEP do
    local a = sb2_sectors.sectorOf(G, x0, y0)
    local uniform = a == sb2_sectors.sectorOf(G, x0 + STEP - 1, y0)
      and a == sb2_sectors.sectorOf(G, x0, y0 + STEP - 1)
      and a == sb2_sectors.sectorOf(G, x0 + STEP - 1, y0 + STEP - 1)
    if uniform then
      for y = y0, y0 + STEP - 1 do
        for x = x0, x0 + STEP - 1 do
          if sb2_sectors.sectorOf(G, x, y) ~= a then mismatch = mismatch + 1 end
        end
      end
    end
  end
end
check(mismatch == 0, "4: block shortcut equals per-cell computation (convex cells)")

-- 5. susedia: symetricke, 2..8, podmnozina skutocnych dotykov
local touches = {}
local prev_row = {}
for py = -240, 480 do
  local row, left = {}, nil
  for px = -240, 480 do
    local id = sb2_sectors.sectorOf(G, px, py)
    for _, o in ipairs({ left, prev_row[px], prev_row[px - 1], prev_row[px + 1] }) do
      if o and o ~= id then
        touches[o .. "|" .. id] = true
        touches[id .. "|" .. o] = true
      end
    end
    row[px], left = id, id
  end
  prev_row = row
end
local symmetric, counted, real = true, true, true
for a = 0, 3 do
  for b = 0, 3 do
    local id = sb2_sectors.id(a, b)
    local list = sb2_sectors.neighbours(G, id)
    if #list < 2 or #list > 8 then counted = false end
    for _, n in ipairs(list) do
      local back = false
      for _, m in ipairs(sb2_sectors.neighbours(G, n)) do back = back or m == id end
      symmetric = symmetric and back
      real = real and touches[id .. "|" .. n] == true
    end
  end
end
check(symmetric, "5: neighbour relation is symmetric")
check(counted, "5: every sector has 2..8 neighbours")
check(real, "5: neighbours are a subset of sectors that really touch")

-- 6. suvislost kultur, vaha 0 vypne
local eq, total = 0, 0
for b = 0, 19 do
  for a = 0, 19 do
    local c = sb2_sectors.cultureOf(G, names, a, b)
    for _, d in ipairs({ { 1, 0 }, { 0, 1 } }) do
      total = total + 1
      if sb2_sectors.cultureOf(G, names, a + d[1], b + d[2]) == c then eq = eq + 1 end
    end
  end
end
check(eq / total >= 0.6, string.format("6: culture regions are contiguous (%.0f %% same neighbour)", 100 * eq / total))
local function copyNames()
  local c = { schema_version = 1, suffixes = names.suffixes, cultures = {} }
  for id, v in pairs(names.cultures) do
    c.cultures[id] = { weight = v.weight, parts = v.parts, patterns = v.patterns, forbidden = v.forbidden }
  end
  return c
end
local only = copyNames()
only.cultures.floran.weight = 0
local G3 = geometry("test-seed")
local found = false
for a = 0, 30 do
  for b = 0, 30 do found = found or sb2_sectors.cultureOf(G3, only, a, b) == "floran" end
end
check(not found, "6: culture with weight 0 is never used")
local smallest = true
for id, c in pairs(names.cultures) do
  local first = #c.parts.A * #c.parts.B
  if id ~= "generic" and (#c.parts.A < 20 or #c.parts.B < 15 or first < 300) then smallest = false end
end
check(smallest, "6: every race culture has at least 20x15 combinations")

-- 7. mena
local all_same, ascii, forbidden_hit = true, true, false
local G4 = geometry("test-seed")
for a = -10, 10 do
  for b = -10, 10 do
    local n1, culture = sb2_sectors.nameFor(G, names, a, b)
    if n1 ~= sb2_sectors.nameFor(G4, names, a, b) then all_same = false end
    if n1:match("^[%u][%a' %-]+$") == nil then ascii = false end
    for _, f in ipairs(names.cultures[culture].forbidden or {}) do
      if n1:lower():find(f, 1, true) then forbidden_hit = true end
    end
  end
end
check(all_same, "7: names are deterministic")
check(ascii, "7: names are ASCII, capitalised")
check(not forbidden_hit, "7: forbidden substrings never appear")
-- kolizia: dve mozne mena -> sused so zhodnym menom dostane salt 1
local tiny = { schema_version = 1, suffixes = { "Prime" }, cultures = {
  generic = { weight = 1, parts = { A = { "Ax", "Bo" } }, patterns = { { 1, "{A}" } }, forbidden = {} } } }
sb2_sector_config.validateNames(tiny)
local G5 = geometry("collide")
local seen = {}
for a = 0, 9 do seen[sb2_sectors.nameFor(G5, tiny, a, 0)] = true end
check(seen.Ax and seen.Bo, "7: collision handling still produces names from a tiny table")
local forb = { schema_version = 1, suffixes = { "Prime" }, cultures = {
  apex = { weight = 1, parts = { A = { "Bad" } }, patterns = { { 1, "{A}" } }, forbidden = { "bad" } },
  generic = { weight = 0, parts = { A = { "Fine" } }, patterns = { { 1, "{A}" } }, forbidden = {} } } }
check(sb2_sectors.nameFor(geometry("f"), forb, 0, 0) == "Fine", "7: only forbidden names fall back to generic")
check(sb2_sectors.displayName({ sc_0_0 = { name = "Stored" } }, G, names, "sc_0_0") == "Stored",
  "7: stored name wins over the generator")
check(sb2_sectors.displayName({}, G, names, "sc_0_0") == sb2_sectors.nameFor(G, names, 0, 0),
  "7: unknown sector uses the generator")

-- 19 (cast). vykon sectorOf
local t0 = os.clock()
r = sb2_prng.new(3)
for _ = 1, 10000 do sb2_sectors.sectorOf(G, r:next() * 4000, r:next() * 4000) end
local ms = (os.clock() - t0) * 1000
print(string.format("      sectorOf 10000x: %.1f ms", ms))
check(ms < 200, "19: sectorOf 10000x under 200 ms")

t.finish()
