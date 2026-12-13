-- mod/scripts/sb2_boss_registry.lua
-- Register bossov (vanilla + FU) pre zaznam smrti do Galaxy Event Logu (docs/bosses.md 12):
-- nacitanie a validacia /configs/sb2_boss_registry.config, O(1) vyhladanie podla typu monstra/NPC,
-- filter bossov z nasho summon encounteru a odvodenie suradnic systemu zo world id.
-- Chybny config = chyba s nazvom pola (no silent failures). Cisty modul, ziadne engine API.
-- Used by: sb2_world_deaths (world skript), sb2_boss_death (universe strana), testy
-- Performance: one-time pri init; lookup() je hot-ish path (kazda smrt) = jedno hashovanie
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_config = sb2_load("sb2_config")

local sb2_boss_registry = {}

sb2_boss_registry.CONFIG_PATH = "/configs/sb2_boss_registry.config"
sb2_boss_registry.KINDS = { monster = true, npc = true }
local NAME_PREFIX = "boss.name."

-- Internal
local function _req(cond, field, what)
  if not cond then error("[SB2] sb2_boss_registry.config: " .. field .. " " .. what, 0) end
end
local function _isStr(v) return type(v) == "string" and v ~= "" end

-- Public API (stable)
-- Overi tvar configu a vrati index { by_type = {[typ] = entry}, count, by_category = {[cat] = n},
-- categories = {cat = src}, prefixes = {string}, by_id = {[id] = prvy entry boss id}, ids = {id v poradi configu} }.
-- Entry = { type, kind, id, name_key, category, src, icon? }; `icon` je volitelna cesta k PNG (prehlad bossov).
function sb2_boss_registry.build(cfg)
  _req(type(cfg) == "table", "root", "must be an object")
  _req(cfg.schema_version == 1, "schema_version", "must be 1")
  _req(type(cfg.categories) == "table" and next(cfg.categories) ~= nil, "categories", "must be a non-empty object")
  for cat, src in pairs(cfg.categories) do
    _req(_isStr(src) and src:match("^[%l_]+$") ~= nil and #src <= 24, "categories." .. tostring(cat),
      "must be a lowercase src id (a-z, _), it becomes the lang key boss.src.<src>")
  end
  _req(type(cfg.encounter_unique_id_prefixes) == "table", "encounter_unique_id_prefixes", "must be a list")
  local prefixes = {}
  for i = 1, #cfg.encounter_unique_id_prefixes do
    local p = cfg.encounter_unique_id_prefixes[i]
    _req(_isStr(p), "encounter_unique_id_prefixes[" .. i .. "]", "must be a non-empty string")
    prefixes[i] = p
  end
  _req(type(cfg.bosses) == "table" and #cfg.bosses > 0, "bosses", "must be a non-empty list")
  local by_type, by_category, count = {}, {}, 0
  local by_id, ids = {}, {}
  for i = 1, #cfg.bosses do
    local b = cfg.bosses[i]
    local where = "bosses[" .. i .. "]"
    _req(type(b) == "table", where, "must be an object")
    _req(_isStr(b.type) and #b.type <= 64, where .. ".type", "must be a non-empty string (monster/npc type name)")
    where = where .. " (" .. b.type .. ")"
    _req(by_type[b.type] == nil, where .. ".type", "is listed twice")
    _req(sb2_boss_registry.KINDS[b.kind] == true, where .. ".kind", "must be 'monster' or 'npc'")
    _req(_isStr(b.id) and b.id:match("^[%l%d_]+$") ~= nil and #b.id <= 48, where .. ".id",
      "must be a lowercase id (a-z, 0-9, _)")
    _req(b.name_key == NAME_PREFIX .. b.id, where .. ".name_key", "must be '" .. NAME_PREFIX .. b.id .. "' (i18n key of the display name)")
    _req(type(b.category) == "string" and cfg.categories[b.category] ~= nil, where .. ".category",
      "must be one of the keys of categories")
    _req(b.icon == nil or (_isStr(b.icon) and #b.icon <= 128 and b.icon:match("^/.+%.png$") ~= nil), where .. ".icon",
      "is optional, must be an asset path to a .png starting with '/' (portrait of the boss overview)")
    by_type[b.type] = { type = b.type, kind = b.kind, id = b.id, name_key = b.name_key, category = b.category,
      src = cfg.categories[b.category], icon = b.icon }
    if by_id[b.id] == nil then  -- jeden boss moze mat viac typov (napr. ancientguardian); prvy zapis urcuje kategoriu
      by_id[b.id] = by_type[b.type]
      ids[#ids + 1] = b.id
    end
    by_category[b.category] = (by_category[b.category] or 0) + 1
    count = count + 1
  end
  return { by_type = by_type, by_category = by_category, count = count, categories = cfg.categories, prefixes = prefixes,
    by_id = by_id, ids = ids }
end

-- Public API (stable)
function sb2_boss_registry.load()
  return sb2_boss_registry.build(sb2_config.load(sb2_boss_registry.CONFIG_PATH))
end

-- Public API (stable)
-- Entry bossa pre typ (a druh "monster"/"npc", ak je zname) alebo nil. Nikdy nehadze.
function sb2_boss_registry.lookup(index, type_name, entity_type)
  if type(type_name) ~= "string" then return nil end
  local e = index.by_type[type_name]
  if e == nil then return nil end
  if entity_type ~= nil and e.kind ~= entity_type then return nil end
  return e
end

-- Public API (stable)
-- Je to entita nasho summon encounteru (unique id zacina nasim prefixom)? Tie hlasi encounter sam.
function sb2_boss_registry.isEncounterEntity(index, unique_id)
  if type(unique_id) ~= "string" then return false end
  for i = 1, #index.prefixes do
    local p = index.prefixes[i]
    if unique_id:sub(1, #p) == p then return true end
  end
  return false
end

-- Public API (stable)
-- Suradnice systemu {x, y, z} z world id "CelestialWorld:x:y:z:planet[:moon]" (aj zaporne); inak nil
-- (lode, misie, instancie nemaju system odvoditelny z id).
function sb2_boss_registry.worldSystem(world_id)
  if type(world_id) ~= "string" then return nil end
  local x, y, z = world_id:match("^CelestialWorld:(%-?%d+):(%-?%d+):(%-?%d+)")
  if x == nil then return nil end
  return { tonumber(x), tonumber(y), tonumber(z) }
end

_G["sb2_boss_registry"] = sb2_boss_registry
return sb2_boss_registry
