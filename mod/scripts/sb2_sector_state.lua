-- mod/scripts/sb2_sector_state.lua
-- Perzistentny stav sektorov `sb2_sector_state` (docs/named-sectors.md 11.3): zamknuta geometria, mena
-- objavenych sektorov, vlastnik, titul, historia. Schema 1; nacitanie cez sb2_storage.loadState (migracie so
-- zalohou `<key>_bak_v<n>` overenou spatnym citanim; novsia schema = error). Cisty modul.
-- Used by: sb2_sector_host, sb2_sector_rules, testy
-- Performance: load raz; trim iba pri ukladani nad strop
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
local sb2_storage = sb2_load("sb2_storage")
local sb2_sectors = sb2_load("sb2_sectors")

local sb2_sector_state = {}

sb2_sector_state.KEY = "sb2_sector_state"
sb2_sector_state.TYPE = "sb2_sector_state"
sb2_sector_state.SCHEMA_VERSION = 1

local R = sb2_util.require

-- Public API (stable): novy stav so zamknutou geometriou
function sb2_sector_state.new(world_seed, cfg, names, day)
  local G = sb2_sectors.newGeometry(world_seed, cfg.geometry)
  G.names_hash, G.locked_day = sb2_sectors.namesHash(names), day
  return { schema_version = sb2_sector_state.SCHEMA_VERSION, geometry = G, sectors = {}, migration_history = {} }
end

-- Public API (stable): chyba pri znetvorenom stave (no silent failures)
function sb2_sector_state.validate(state)
  R(type(state) == "table" and state.schema_version == sb2_sector_state.SCHEMA_VERSION,
    "sector state: unsupported schema_version " .. tostring(type(state) == "table" and state.schema_version))
  R(sb2_sectors.validGeometry(state.geometry), "sector state: locked geometry is damaged")
  R(type(state.sectors) == "table", "sector state: 'sectors' must be a table")
  for id, e in pairs(state.sectors) do
    local where = "sector state: " .. tostring(id)
    R(sb2_sectors.parseId(id) ~= nil, where .. ": bad sector id")
    R(type(e) == "table" and type(e.name) == "string" and #e.name > 0, where .. ": name required")
    R(e.owner == nil or type(e.owner) == "string", where .. ": owner must be a string")
    R(e.title == nil or type(e.title) == "string", where .. ": title must be a string")
    R(e.history == nil or type(e.history) == "table", where .. ": history must be a list")
  end
  return true
end

-- Public API (stable): nacita stav z backendu; nil = ziadny; chyba = error (volajuci sektory vypne)
function sb2_sector_state.load(backend, hooks)
  local state = sb2_storage.loadState(backend, sb2_sector_state.KEY, sb2_sector_state.TYPE,
    sb2_sector_state.SCHEMA_VERSION, hooks)
  if state ~= nil then sb2_sector_state.validate(state) end
  return state
end

-- Public API (stable): zaznam sektora; `create` = zaloz s menom (sektor sa zapisuje az pri objaveni alebo
-- registracii stanice). Nad max_sectors sa novy prazdny sektor nezaklada (force = stanica v nom).
function sb2_sector_state.entry(state, names, cfg, id, create, force)
  local e = state.sectors[id]
  if e ~= nil or not create then return e end
  if not force and sb2_util.count(state.sectors) >= cfg.limits.max_sectors then return nil, "limit" end
  local i, j = sb2_sectors.parseId(id)
  R(i ~= nil, "sector state: bad sector id " .. tostring(id))
  local name, culture = sb2_sectors.nameFor(state.geometry, names, i, j)
  e = { name = name, culture = culture }
  state.sectors[id] = e
  return e
end

-- Public API (stable)
-- Orezanie nad strop bajtov: historia na 5, potom na 1, potom prepocitatelne polia. Mena, vlastnik,
-- objavenie a geometria NIKDY. Vrati true ak sa nieco orezalo.
function sb2_sector_state.trim(state, cfg)
  local limit = cfg.limits.state_max_bytes
  if sb2_storage.estimateJsonSize(state) <= limit then return false end
  local function histories(n)
    for _, e in pairs(state.sectors) do
      local h = e.history
      while h ~= nil and #h > n do table.remove(h, 1) end
    end
  end
  local steps = {
    function() histories(5) end,
    function() for _, e in pairs(state.sectors) do e.tend, e.danger_src, e.goods = nil, nil, nil end end,
    function() histories(1) end,
    function() for _, e in pairs(state.sectors) do e.share, e.presence = nil, nil end end,
  }
  for i = 1, #steps do
    steps[i]()
    if sb2_storage.estimateJsonSize(state) <= limit then break end
  end
  return true
end

_G["sb2_sector_state"] = sb2_sector_state
return sb2_sector_state
