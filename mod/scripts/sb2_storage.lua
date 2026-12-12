-- mod/scripts/sb2_storage.lua
-- Storage vrstva DPS s vymenitelnym backendom (docs/economy-system.md 4.1, 4.2, 8.2).
-- Per-station stav: world property na svete stanice (backend worldProperty).
-- Universe stav: backend sa doplni podla vysledkov prototypu Q1/Q2 – zatial je
-- k dispozicii memory backend (testy) a playerProperty backend (kandidat).
-- Used by: sb2_market_state loader, sb2_economy_init
-- Performance: cold path (load pri prvej navsteve, save pri recompute)
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

-- Internal: nacita zavislost v Starbounde (asset cesta, modul sa registruje ako
-- global) aj v standalone Lua (package.path, modul vracia tabulku).
local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_util = sb2_load("sb2_util")
local sb2_migrations = sb2_load("sb2_migrations")

local sb2_storage = {}

local MARKET_KEY_PREFIX = "sb2_market_state_"

-- Public API (stable)
-- Backend v pamati – pre testy a ako referencna implementacia rozhrania.
-- Rozhranie: load(key) -> table|nil, save(key, tbl), delete(key), keys() -> list
function sb2_storage.newMemoryBackend()
  local store = {}
  return {
    name = "memory",
    load = function(key) return sb2_util.deepCopy(store[key]) end,
    save = function(key, value)
      sb2_util.require(type(value) == "table", "memory.save: value must be table")
      store[key] = sb2_util.deepCopy(value)
    end,
    delete = function(key) store[key] = nil end,
    keys = function() return sb2_util.sortedKeys(store) end
  }
end

-- Public API (stable)
-- Backend nad world.getProperty / world.setProperty (per-world).
-- Starbound uklada JSON tabulky priamo, netreba serializovat do stringu.
function sb2_storage.newWorldPropertyBackend()
  sb2_util.require(type(world) == "table" and world.getProperty and world.setProperty,
    "worldProperty backend requires world API (not available in this context)")
  return {
    name = "worldProperty",
    load = function(key)
      local value = world.getProperty(key)
      if value == nil then return nil end
      sb2_util.require(type(value) == "table", "worldProperty.load: property " .. key .. " is not a table")
      return value
    end,
    save = function(key, value)
      sb2_util.require(type(value) == "table", "worldProperty.save: value must be table")
      world.setProperty(key, value)
    end,
    delete = function(key) world.setProperty(key, nil) end,
    keys = function() return {} end  -- world API nevie vymenovat properties
  }
end

-- Public API (stable)
-- Backend nad player.getProperty / player.setProperty (kandidat pre universe stav,
-- rozhodne prototyp Q1/Q2). Dostupne iba v player script contexte.
function sb2_storage.newPlayerPropertyBackend()
  sb2_util.require(type(player) == "table" and player.getProperty and player.setProperty,
    "playerProperty backend requires player API (not available in this context)")
  return {
    name = "playerProperty",
    load = function(key)
      local value = player.getProperty(key)
      if value == nil then return nil end
      sb2_util.require(type(value) == "table", "playerProperty.load: property " .. key .. " is not a table")
      return value
    end,
    save = function(key, value)
      sb2_util.require(type(value) == "table", "playerProperty.save: value must be table")
      player.setProperty(key, value)
    end,
    delete = function(key) player.setProperty(key, nil) end,
    keys = function() return {} end
  }
end

-- ---------------------------------------------------------------------------
-- Sekciovany backend (vrstva K, m4 doc 2.4). Velky stav (universe) sa uklada po
-- sekciach: kazda sekcia je samostatny kluc `<key>__<sekcia>__g<gen>` (nemenny, gen
-- = generacia zapisu). Hlavny kluc `<key>` je MANIFEST (zapisuje sa POSLEDNY): nesie
-- `core` (polia mimo sekcii), `gen` a zoznam sekcii s ich gen/n/sum. Poradie zapisu:
-- nove diely -> manifest -> zmazanie starych dielov. Pad pred manifestom nechava stary
-- konzistentny stav (osirele diely sa prepisu pri dalsom zapise). Load overi kazdy
-- diel (existencia, gen, n, kontrolny sucet); cokolvek nesedi = error P0, NIC sa
-- nenacita ani neprepise (fail-closed). Legacy stav (cela tabulka v jednom kluci)
-- sa nacita ako celok a pri dalsom save sa prevedie (s backupom `<key>_bak_layout0`).
-- Interface ostava load/save/delete/keys (+ saveSections(key, value, dirty)).
-- Performance: cold path; fingerprint serializuje sekciu (preto dirty hint).

local MANIFEST_FLAG = "sb2_sectioned"

-- Internal: stabilna serializacia (zoradene kluce) do zoznamu fragmentov
local function _serialize(v, out)
  local t = type(v)
  if t == "table" then
    out[#out + 1] = "{"
    local keys = sb2_util.sortedKeys(v)
    for i = 1, #keys do
      local k = keys[i]
      out[#out + 1] = type(k) .. ":" .. tostring(k) .. "="
      _serialize(v[k], out)
      out[#out + 1] = ";"
    end
    out[#out + 1] = "}"
  elseif t == "number" then
    out[#out + 1] = string.format("%.17g", v)
  elseif t == "string" then
    out[#out + 1] = #v .. ":" .. v
  else
    out[#out + 1] = tostring(v)
  end
end

-- Internal: 32-bit hash (h*33 + byte mod 2^32; vsetko ostava presne v double) -> "%08x"
local function _fingerprint(value)
  local parts = {}
  _serialize(value, parts)
  local h, n = 5381, 0
  for i = 1, #parts do
    local frag = parts[i]
    for j = 1, #frag do
      h = (h * 33 + string.byte(frag, j)) % 4294967296
    end
    n = n + #frag
  end
  return string.format("%08x", h) .. "-" .. n
end

-- Internal: pocet prvkov sekcie (polia s tabulkami: sucet poloziek) pre kontrolu n
local function _countEntries(data)
  local n = 0
  for _, v in pairs(data) do
    n = n + 1
    if type(v) == "table" then n = n + sb2_util.count(v) end
  end
  return n
end

-- Internal: validacia layoutu (no silent failures)
local function _validateLayout(layout)
  sb2_util.require(type(layout) == "table" and type(layout.key) == "string" and #layout.key > 0,
    "sectioned layout: key required")
  sb2_util.require(type(layout.layout_version) == "number", "sectioned layout: layout_version required")
  sb2_util.require(type(layout.sections) == "table" and next(layout.sections) ~= nil,
    "sectioned layout: sections required")
  local seen = {}
  for name, fields in pairs(layout.sections) do
    sb2_util.require(type(name) == "string" and name:match("^[%w]+$"),
      "sectioned layout: section name must be alphanumeric, got " .. tostring(name))
    sb2_util.require(type(fields) == "table" and #fields > 0, "sectioned layout: section " .. name .. " needs fields")
    for i = 1, #fields do
      local f = fields[i]
      sb2_util.require(type(f) == "string" and not seen[f], "sectioned layout: bad or duplicate field " .. tostring(f))
      seen[f] = name
    end
  end
  return seen
end

-- Internal
local function _partKey(key, section, gen)
  return key .. "__" .. section .. "__g" .. gen
end

-- Public API (stable)
-- Layout pre universe stav (sb2_economy_global): velke zoznamy ako samostatne sekcie,
-- zvysok (hodiny, citace, mapy) ide do core v manifeste.
function sb2_storage.universeLayout()
  return {
    key = "sb2_economy_global",
    layout_version = 1,
    verify_on_load = true,
    sections = {
      stations = { "known_stations" },
      flows = { "trade_flows" },
      inbox = { "station_inbox", "station_event_inbox" },
    },
  }
end

-- Public API (stable)
-- Obali `inner` backend sekciovanim. layout = jeden layout alebo zoznam layoutov
-- ({ key, layout_version, sections = {nazov = {polia}}, verify_on_load }). Kluce bez
-- layoutu idu priamo do `inner`. Backend ma navyse saveSections(key, value, dirty)
-- (dirty = mnozina nazvov sekcii, ktore sa zmenili; nil = zisti fingerprintom)
-- a lastSave = { gen, written = {...}, skipped = {...} }.
function sb2_storage.newSectionedBackend(inner, layout)
  sb2_util.require(type(inner) == "table" and inner.load and inner.save and inner.delete, "sectioned: inner backend required")
  sb2_util.require(type(layout) == "table", "sectioned: layout required")
  sb2_util.require(layout.key ~= nil or #layout > 0, "sectioned layout: key required")
  local list = layout.key and { layout } or layout
  local layouts, fields_of = {}, {}
  for i = 1, #list do
    fields_of[list[i].key] = _validateLayout(list[i])
    layouts[list[i].key] = list[i]
  end
  local backend = { name = "sectioned(" .. tostring(inner.name) .. ")" }

  -- Internal: manifest z inner (nil | manifest | legacy tabulka)
  local function readRaw(key)
    local raw = inner.load(key)
    if raw == nil then return nil, nil end
    if raw[MANIFEST_FLAG] then return raw, nil end
    return nil, raw
  end

  local function checkManifest(key, lay, m)
    local where = "sectioned '" .. key .. "': "
    sb2_util.require(type(m.gen) == "number" and type(m.sections) == "table" and type(m.core) == "table",
      "P0: " .. where .. "manifest is malformed, not loading")
    sb2_util.require(type(m.layout_version) == "number" and m.layout_version <= lay.layout_version,
      "P0: " .. where .. "layout_version " .. tostring(m.layout_version) .. " newer than supported "
      .. lay.layout_version .. ", not loading")
    for name in pairs(lay.sections) do
      sb2_util.require(type(m.sections[name]) == "table" and type(m.sections[name].gen) == "number",
        "P0: " .. where .. "manifest lacks section '" .. name .. "', not loading")
    end
  end

  function backend.load(key)
    local lay = layouts[key]
    if lay == nil then return inner.load(key) end
    local m, legacy = readRaw(key)
    if m == nil then return legacy end  -- nil = chyba stav; legacy = jeden velky kluc
    checkManifest(key, lay, m)
    local state = sb2_util.deepCopy(m.core)
    for _, name in ipairs(sb2_util.sortedKeys(lay.sections)) do
      local rec = m.sections[name]
      local part = inner.load(rec.part)
      local where = "P0: sectioned '" .. key .. "' section '" .. name .. "' "
      sb2_util.require(part ~= nil, where .. "part '" .. tostring(rec.part) .. "' is missing (half-written or damaged save), not loading")
      sb2_util.require(part.gen == rec.gen and part.n == rec.n and type(part.data) == "table",
        where .. "does not match manifest (gen/n), not loading")
      if lay.verify_on_load ~= false then
        sb2_util.require(_fingerprint(part.data) == rec.sum, where .. "checksum mismatch, not loading")
      end
      for field, value in pairs(part.data) do state[field] = value end
    end
    return state
  end

  function backend.saveSections(key, value, dirty)
    sb2_util.require(type(value) == "table", "sectioned.save: value must be table")
    local lay = layouts[key]
    if lay == nil then inner.save(key, value); return end
    local fields = fields_of[key]
    local m, legacy = readRaw(key)
    if m ~= nil then checkManifest(key, lay, m) end
    if legacy ~= nil and next(legacy) ~= nil then
      -- prechod z jedneho velkeho kluca na sekcie: najprv backup, az potom prepis
      local bak = key .. "_bak_layout0"
      inner.save(bak, legacy)
      sb2_util.require(inner.load(bak) ~= nil, "sectioned: backup of legacy state failed, save aborted")
    end
    local gen = (m and m.gen or 0) + 1
    local new_sections, old_parts, info = {}, {}, { gen = gen, written = {}, skipped = {} }
    -- 1) nove diely
    for _, name in ipairs(sb2_util.sortedKeys(lay.sections)) do
      local data = {}
      for _, field in ipairs(lay.sections[name]) do data[field] = value[field] end
      local old = m and m.sections[name]
      local changed = (old == nil) or (dirty ~= nil and dirty[name] == true)
      local sum = nil
      if not changed and dirty == nil then
        sum = _fingerprint(data)
        changed = (sum ~= old.sum)
      end
      if changed then
        sum = sum or _fingerprint(data)
        local part = _partKey(key, name, gen)
        inner.save(part, { gen = gen, n = _countEntries(data), sum = sum, data = data })
        new_sections[name] = { gen = gen, part = part, n = _countEntries(data), sum = sum }
        if old then old_parts[#old_parts + 1] = old.part end
        info.written[#info.written + 1] = name
      else
        new_sections[name] = old
        info.skipped[#info.skipped + 1] = name
      end
    end
    -- 2) manifest (posledny)
    local core = {}
    for field, v in pairs(value) do
      if not fields[field] then core[field] = v end
    end
    inner.save(key, { [MANIFEST_FLAG] = true, layout_version = lay.layout_version, gen = gen,
      schema_version = value.schema_version, core = core, sections = new_sections })
    -- 3) upratanie starych dielov (az po manifeste)
    for i = 1, #old_parts do inner.delete(old_parts[i]) end
    backend.lastSave = info
  end

  function backend.save(key, value) backend.saveSections(key, value, nil) end

  function backend.delete(key)
    local lay = layouts[key]
    if lay == nil then inner.delete(key); return end
    local m = readRaw(key)
    inner.delete(key)  -- manifest prvy: pad potom nechava osirele diely, nie rozbity manifest
    if m ~= nil then
      for _, rec in pairs(m.sections) do
        if type(rec) == "table" and rec.part then inner.delete(rec.part) end
      end
    end
  end

  function backend.keys() return inner.keys and inner.keys() or {} end
  return backend
end

-- Public API (stable)
-- Universe backend: sekciovany obal nad `inner` s predvolenym layoutom.
function sb2_storage.newUniverseBackend(inner)
  return sb2_storage.newSectionedBackend(inner, sb2_storage.universeLayout())
end

-- Public API (stable)
-- Volitelny `uid` = id vesmiru hraca (S-B, m4 doc 2.2): viac postav zdiela svety, ale kazda
-- ma vlastnu ekonomiku, preto market stav dostane kluc `<prefix><uid>_<station>`.
-- Bez uid ostava povodny kluc (demo, standalone).
function sb2_storage.marketKey(station_id, uid)
  if uid ~= nil then
    sb2_util.require(type(uid) == "string" and uid:match("^%w+$") ~= nil, "marketKey: uid must be alphanumeric")
    return MARKET_KEY_PREFIX .. uid .. "_" .. station_id
  end
  return MARKET_KEY_PREFIX .. station_id
end

-- Public API (stable)
-- Nacita stav, spusti migracie (s backupom cez ten isty backend) a vrati ho.
-- Vrati nil, ak stav neexistuje. Chyba pri korupcii (no silent failures).
-- hooks = { now = fn, log = fn }
function sb2_storage.loadState(backend, key, state_type, current_version, hooks)
  hooks = hooks or {}
  local raw = backend.load(key)
  if raw == nil then return nil end
  local result = sb2_migrations.migrate(state_type, raw, current_version, {
    backup = function(_, state, old_version)
      backend.save(key .. "_bak_v" .. old_version, state)
      return backend.load(key .. "_bak_v" .. old_version) ~= nil
    end,
    now = hooks.now,
    log = hooks.log
  })
  if result.migrated then
    backend.save(key, result.state)
  end
  return result.state
end

-- Public API (stable)
function sb2_storage.saveState(backend, key, state)
  sb2_util.require(type(state.schema_version) == "number", "saveState: state has no schema_version")
  backend.save(key, state)
end

_G["sb2_storage"] = sb2_storage
return sb2_storage
