-- mod/scripts/sb2_site_survey.lua
-- Prieskum miesta na planete (docs/planet-conquest.md 4.2, 4.3): ciste funkcie nad zoznamami NPC, vzorkami
-- dungeonId a parametrami planety. Svet ani celestial nevola; sonda PC-P1/PC-P3 (sb2_asl_probe) a neskor
-- sb2_planets mu dodaju data.
--   candidates(params, catalog, prefixes)  kandidati z orbity: zjednotenie `dungeons` vsetkych vrstiev (vzor FU kukagps)
--   classify(npcs, types)                  pocty strazi / obyvatelov / obchodnikov podla npc typu
--   majorityDungeon(npcs)                  vacsinove dungeonId (bez meta id >= 65520: 65535 bez dungeonu, 65534 spawn, ...)
--   newBounds(center, half, step)          mriezka vzoriek dungeonId po castiach -> obdlznik miesta
--   pickHeart(merchants, civil, snap)      srdce: obchodnik, inak tazisko obyvatelov prichytene na stojnu bunku
-- Used by: sb2_asl_probe, sb2_asl_probe_player, testy; neskor sb2_planets (PC0)
-- Performance: O(NPC) a O(vzoriek) <= ~900; vzorky po castiach (newBounds:step)
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local sb2_site_survey = {}

sb2_site_survey.SCHEMA_VERSION = 1
sb2_site_survey.META_DUNGEON_MIN = 65520     -- engine: FirstMetaDungeonId (65535 = bez dungeonu, 65531.. = meta)
-- poradie vrstiev ako FU kukagps (interface/kukagps/kukagps.lua)
sb2_site_survey.LAYERS = { "spaceLayer", "atmosphereLayer", "surfaceLayer", "subsurfaceLayer" }

-- Public API (stable)
-- Skutocny dungeon (nie meta id). Engine StarGameTypes.hpp: NoDungeonId 65535 (predvolene dlazdice), 65534 spawn,
-- 65533 mikrodungeony biomu, 65532 stavby hraca, ... FirstMetaDungeonId 65520; 0 je platne id prveho dungeonu
-- (planet-conquest.md 2.1 ho berie ako "bez dungeonu", sonda PC-P3 to overi).
function sb2_site_survey.isRealDungeon(id)
  return type(id) == "number" and id >= 0 and id < sb2_site_survey.META_DUNGEON_MIN
end

-- Internal: pridaj zoznam mien dungeonov vrstvy
local function _addLayer(out, seen, layer)
  if type(layer) ~= "table" or type(layer.dungeons) ~= "table" then return end
  for i = 1, #layer.dungeons do
    local d = layer.dungeons[i]
    if type(d) == "string" and not seen[d] then
      seen[d] = true
      out[#out + 1] = d
    end
  end
end

-- Public API (stable)
-- params = celestial.visitableParameters(coord). catalog = { meno = druh }, prefixes = { prefix = druh }.
-- Vrati all (mena v poradi vrstiev, bez duplicit), hits = { { name, kind } } zoradene podla mena, layers (pocet vrstiev s polom dungeons).
function sb2_site_survey.candidates(params, catalog, prefixes)
  local all, seen, layers = {}, {}, 0
  if type(params) ~= "table" then return all, {}, 0 end
  for i = 1, #sb2_site_survey.LAYERS do
    local l = params[sb2_site_survey.LAYERS[i]]
    if type(l) == "table" and type(l.dungeons) == "table" then layers = layers + 1 end
    _addLayer(all, seen, l)
  end
  if type(params.undergroundLayers) == "table" then
    for i = 1, #params.undergroundLayers do
      local l = params.undergroundLayers[i]
      if type(l) == "table" and type(l.dungeons) == "table" then layers = layers + 1 end
      _addLayer(all, seen, l)
    end
  end
  if type(params.coreLayer) == "table" and type(params.coreLayer.dungeons) == "table" then layers = layers + 1 end
  _addLayer(all, seen, params.coreLayer)
  local hits = {}
  for i = 1, #all do
    local name = all[i]
    local kind = type(catalog) == "table" and catalog[name] or nil
    if kind == nil and type(prefixes) == "table" then
      local best = nil
      for p, k in pairs(prefixes) do
        if string.sub(name, 1, #p) == p and (best == nil or #p > #best) then best, kind = p, k end
      end
    end
    if kind ~= nil then hits[#hits + 1] = { name = name, kind = kind } end
  end
  table.sort(hits, function(a, b) return a.name < b.name end)
  return all, hits, layers
end

-- Public API (stable)
-- npcs = { { id, type, pos = {x, y}, dungeon?, species? } }, types = { guard = {..}, civil = {..}, merchant = {..} }.
-- Vrati { guard, civil, merchant, other, by_type = { typ = n }, site = [npc iba zo stran], merchants = [npc] }.
function sb2_site_survey.classify(npcs, types)
  local role = {}
  for _, kind in ipairs({ "guard", "civil", "merchant" }) do
    local list = type(types) == "table" and types[kind] or nil
    if type(list) == "table" then for i = 1, #list do role[list[i]] = kind end end
  end
  local out = { guard = 0, civil = 0, merchant = 0, other = 0, by_type = {}, site = {}, merchants = {}, civil_list = {} }
  for i = 1, #npcs do
    local n = npcs[i]
    local k = role[n.type]
    if k == nil then
      out.other = out.other + 1
    else
      out[k] = out[k] + 1
      out.by_type[n.type] = (out.by_type[n.type] or 0) + 1
      out.site[#out.site + 1] = n
      if k == "merchant" then out.merchants[#out.merchants + 1] = n end
      if k ~= "guard" then out.civil_list[#out.civil_list + 1] = n end
    end
  end
  return out
end

-- Public API (stable)
-- Vacsinove skutocne dungeonId z npcs (pole dungeon). Pri zhode mensie id. Vrati id | nil, count, total.
function sb2_site_survey.majorityDungeon(npcs)
  local counts, total = {}, 0
  for i = 1, #npcs do
    local d = npcs[i].dungeon
    if sb2_site_survey.isRealDungeon(d) then
      counts[d] = (counts[d] or 0) + 1
      total = total + 1
    end
  end
  local best, bn = nil, 0
  for d, n in pairs(counts) do
    if n > bn or (n == bn and best ~= nil and d < best) then best, bn = d, n end
  end
  return best, bn, total
end

-- Public API (stable)
-- Rasa miesta: vacsinovy druh (species) obyvatelov, pri zhode abecedne. Vrati string | nil.
function sb2_site_survey.majoritySpecies(npcs)
  local counts = {}
  for i = 1, #npcs do
    local s = npcs[i].species
    if type(s) == "string" then counts[s] = (counts[s] or 0) + 1 end
  end
  local best, bn = nil, 0
  for s, n in pairs(counts) do
    if n > bn or (n == bn and best ~= nil and s < best) then best, bn = s, n end
  end
  return best
end

-- Public API (stable)
-- Tazisko npc (pole pos). Vrati { x, y } | nil.
function sb2_site_survey.centroid(npcs)
  if #npcs == 0 then return nil end
  local sx, sy = 0, 0
  for i = 1, #npcs do sx, sy = sx + npcs[i].pos[1], sy + npcs[i].pos[2] end
  return { sx / #npcs, sy / #npcs }
end

sb2_site_survey._bounds = {}

-- Public API (stable)
-- Mriezka vzoriek: center +- half (half = {hw, hh}), krok step. b:step(units, sample) zavola sample(x, y) -> dungeonId
-- pre najviac units bodov; vrati true po poslednom. b:rect(D) -> { x0, y0, x1, y1 } | nil (bunky s D, +- step/2).
function sb2_site_survey.newBounds(center, half, step)
  local cx, cy = math.floor(center[1]), math.floor(center[2])
  local nx, ny = math.floor(half[1] / step), math.floor(half[2] / step)
  local b = { cx = cx, cy = cy, nx = nx, ny = ny, stride = step, i = 0, total = (2 * nx + 1) * (2 * ny + 1), samples = {} }
  setmetatable(b, { __index = sb2_site_survey._bounds })
  return b
end

function sb2_site_survey._bounds:step(units, sample)
  local w = 2 * self.nx + 1
  local done = 0
  while self.i < self.total and done < units do
    local ix, iy = self.i % w - self.nx, math.floor(self.i / w) - self.ny
    local x, y = self.cx + ix * self.stride, self.cy + iy * self.stride
    self.samples[#self.samples + 1] = { x, y, sample(x, y) }
    self.i = self.i + 1
    done = done + 1
  end
  return self.i >= self.total, done
end

function sb2_site_survey._bounds:rect(d)
  local r = nil
  local h = self.stride / 2
  for i = 1, #self.samples do
    local s = self.samples[i]
    if s[3] == d then
      if r == nil then r = { s[1] - h, s[2] - h, s[1] + h, s[2] + h } else
        if s[1] - h < r[1] then r[1] = s[1] - h end
        if s[2] - h < r[2] then r[2] = s[2] - h end
        if s[1] + h > r[3] then r[3] = s[1] + h end
        if s[2] + h > r[4] then r[4] = s[2] + h end
      end
    end
  end
  return r
end

-- Public API (stable)
-- Spresni obdlznik obdlznikmi trackerov (objecttracker broadcastArea), ktorych stred lezi v r; r = nil -> zjednotenie vsetkych.
-- Vrati novy obdlznik | nil a pocet pouzitych trackerov.
function sb2_site_survey.mergeTrackers(r, trackers)
  local out = r and { r[1], r[2], r[3], r[4] } or nil
  local used = 0
  for i = 1, #trackers do
    local t = trackers[i]
    local mx, my = (t[1] + t[3]) / 2, (t[2] + t[4]) / 2
    if r == nil or (mx >= r[1] and mx <= r[3] and my >= r[2] and my <= r[4]) then
      used = used + 1
      if out == nil then out = { t[1], t[2], t[3], t[4] } else
        out = { math.min(out[1], t[1]), math.min(out[2], t[2]), math.max(out[3], t[3]), math.max(out[4], t[4]) }
      end
    end
  end
  return out, used
end

-- Public API (stable)
-- Srdce miesta (4.3 krok 4). merchants = npc/objekty s pos (hooknuty obchodnik), civil = obyvatelia,
-- snap(pos) -> {x, y} | nil (stojna bunka). Vrati { pos, kind = "merchant"|"centroid" } | nil, why.
function sb2_site_survey.pickHeart(merchants, civil, snap)
  if #merchants > 0 then
    local best = merchants[1]
    for i = 2, #merchants do
      local m = merchants[i]
      if (m.id or 0) < (best.id or 0) then best = m end
    end
    return { pos = { best.pos[1], best.pos[2] }, kind = "merchant", id = best.id }
  end
  local c = sb2_site_survey.centroid(civil)
  if c == nil then return nil, "no_civilians" end
  local p = snap(c)
  if p == nil then return nil, "no_standing_near_centroid" end
  return { pos = p, kind = "centroid", centroid = c }
end

_G["sb2_site_survey"] = sb2_site_survey
return sb2_site_survey
