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

local unpack = unpack or table.unpack -- Lua 5.1 global vs 5.2+ table.unpack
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
-- Normalizacia tabulky nacitanej z engine (KI-019): engine dava JSON objektom metatabulku
-- __typehint=2, takze pole zalozene ako prazdny {} a neskor doplnene sa ulozi ako objekt
-- {"1": ...}; po nacitani ma kluce "1".."n" ako stringy (#t == 0, kontrolny sucet nesedi).
-- Vrati hlboku kopiu bez metatabuliek; tabulka s klucmi presne "1".."n" (n >= 1) sa
-- prevedie spat na pole. Mapy so ziadnymi cisto ciselnymi klucmi sa nemenia.
function sb2_storage.normalizeLoaded(v)
  if type(v) ~= "table" then return v end
  local out, n, all_digits = {}, 0, true
  for k, x in pairs(v) do
    n = n + 1
    out[k] = sb2_storage.normalizeLoaded(x)
    if type(k) ~= "string" or not k:match("^[1-9]%d*$") then all_digits = false end
  end
  if n > 0 and all_digits then
    local arr = {}
    for i = 1, n do
      local x = out[tostring(i)]
      if x == nil then return out end  -- diery: nie je to pole, nechaj mapu
      arr[i] = x
    end
    return arr
  end
  return out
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
      return sb2_storage.normalizeLoaded(value)
    end,
    save = function(key, value)
      sb2_util.require(type(value) == "table", "worldProperty.save: value must be table")
      sb2_storage.checkSaveable(value, key)
      world.setProperty(key, value)
    end,
    saveChecked = function(key, value) world.setProperty(key, value) end,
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
      return sb2_storage.normalizeLoaded(value)
    end,
    save = function(key, value)
      sb2_util.require(type(value) == "table", "playerProperty.save: value must be table")
      sb2_storage.checkSaveable(value, key)
      player.setProperty(key, value)
    end,
    saveChecked = function(key, value) player.setProperty(key, value) end,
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
-- po tolkych overenych nacitaniach noveho layoutu sa zaloha stareho (`<key>_bak_layout<v>`) zmaze
sb2_storage.LAYOUT_BACKUP_KEEP_LOADS = 3

-- Internal: pole po round tripe = kluce (cisla alebo cislice po nacitani) su presne 1..n.
-- Engine (StarLua.cpp tableToJsonContainer) uklada ako pole iba tabulku bez string klucov s max klucom == pocet;
-- vsetko ostatne ako objekt so string klucmi. normalizeLoaded potom mapu "1".."n" zmeni spat na pole.
local function _isArrayForm(v, n)
  for i = 1, n do
    if v[i] == nil and v[tostring(i)] == nil then return false end
  end
  return true
end

-- Internal: stabilna serializacia (zoradene kluce) do zoznamu fragmentov v TVARE PO RELOADE:
-- pole ma kluce "number:i", vsetky ostatne tabulky "string:k" (aj ked boli v pamati cisla).
-- Internal: kluce tabulky v poradi sb2_util.sortedKeys (tostring(a) < tostring(b)) -> names, keys.
-- Hot path odtlacku (segmenty knihy, sekcie universe): tabulka iba so stringami alebo iba s cislami sa triedi
-- bez komparatora nad textom kluca (rovnake porovnania, rovnake poradie), zmiesane kluce po starom.
local function _orderedKeys(v)
  local names, nums, strs = {}, false, false
  for k in pairs(v) do
    names[#names + 1] = k
    if type(k) == "string" then strs = true else nums = true end
  end
  if not nums then
    table.sort(names)
    return names, names
  end
  local by, texts = {}, {}
  for i = 1, #names do
    local s = tostring(names[i])
    if by[s] ~= nil then strs = true; break end  -- dva kluce s rovnakym textom: poradie po starom
    texts[i], by[s] = s, names[i]
  end
  if strs then
    table.sort(names, function(a, b) return tostring(a) < tostring(b) end)
    for i = 1, #names do texts[i] = tostring(names[i]) end
    return texts, names
  end
  names = texts
  table.sort(names)
  local keys = {}
  for i = 1, #names do keys[i] = by[names[i]] end
  return names, keys
end

local function _serialize(v, out)
  local t = type(v)
  if t == "table" then
    out[#out + 1] = "{"
    local names, keys = _orderedKeys(v)
    local label = _isArrayForm(v, #keys) and "number:" or "string:"
    for i = 1, #keys do
      out[#out + 1] = label .. names[i] .. "="
      _serialize(v[keys[i]], out)
      out[#out + 1] = ";"
    end
    out[#out + 1] = "}"
  elseif t == "number" then
    if v == 0 then v = 0 end  -- -0.0 sa v JSON ulozi ako "-0" a nacita ako 0: checksum musi byt rovnaky
    out[#out + 1] = string.format("%.17g", v)
  elseif t == "string" then
    out[#out + 1] = #v .. ":" .. v
  else
    out[#out + 1] = tostring(v)
  end
end

-- Internal: prejde hodnotu; pri prvej neulozitelnej vrati dovod ("number" | "keys"), cestu od tejto
-- hodnoty nadol a kolidujuci kluc. Cesta sa sklada az pri chybe (hot path: bez alokacii na uzol).
local function _unsaveable(value)
  local t = type(value)
  if t == "number" then
    if value ~= value or value == math.huge or value == -math.huge then return "number", "" end
  elseif t == "table" then
    -- kolizia 1 / "1" potrebuje oba druhy klucov: tostring(k) iba v takej (zriedkavej) tabulke
    local nums, strs = false, false
    for k, v in pairs(value) do
      if type(k) == "number" then nums = true else strs = true end
      local tv = type(v)
      if tv == "table" or tv == "number" then
        local why, path, key = _unsaveable(v)
        if why then return why, "." .. tostring(k) .. path, key end
      end
    end
    if nums and strs then
      for k in pairs(value) do
        if type(k) == "number" and value[tostring(k)] ~= nil then return "keys", "", tostring(k) end
      end
    end
  end
  return nil
end

-- Public API (stable)
-- Odmietne hodnoty, ktore save/reload nezachova: NaN a nekonecno (engine ich zapise ako neplatny JSON)
-- a tabulku s klucmi 1 aj "1" (engine ich zluci a jeden stratí). Chyba menuje cestu; nic sa nezapise.
function sb2_storage.checkSaveable(value, where)
  local why, path, key = _unsaveable(value)
  if not why then return end
  where = (where or "value") .. path
  if why == "number" then
    sb2_util.require(false, "P0: refusing to save non-finite number (NaN/inf) at " .. where)
  end
  sb2_util.require(false, "P0: refusing to save colliding keys " .. key .. " (number and string) at " .. where)
end

-- Internal: 32-bit hash (h*33 + byte mod 2^32; vsetko ostava presne v double) -> "%08x"
local function _fingerprint(value)
  local parts = {}
  _serialize(value, parts)
  local text = table.concat(parts)
  local byte = string.byte
  local h, n = 5381, #text
  local quads = n - n % 4
  -- 4 bajty naraz (33^4 = 1185921, 33^3 = 35937): rovnaky vysledok ako po jednom, medzisucet < 2^53
  for i = 1, quads, 4 do
    local a, b, c, d = byte(text, i, i + 3)
    h = (h * 1185921 + a * 35937 + b * 1089 + c * 33 + d) % 4294967296
  end
  for i = quads + 1, n do
    h = (h * 33 + byte(text, i)) % 4294967296
  end
  return string.format("%08x", h) .. "-" .. n
end

-- Public API (stable)
-- Odtlacok hodnoty (kanonicka serializacia, "%08x-<dlzka>"); pouziva ho aj sb2_event_log
-- na kontrolu segmentov denniku (rovnaky vzorec ako sekcie universe stavu).
function sb2_storage.fingerprint(value) return _fingerprint(value) end

-- Internal: pocet prvkov sekcie (polia s tabulkami: sucet poloziek) pre kontrolu n
local function _countEntries(data)
  local n = 0
  for _, v in pairs(data) do
    n = n + 1
    if type(v) == "table" then n = n + sb2_util.count(v) end
  end
  return n
end

-- Internal: strukturalna rovnost (porovnanie casti s naposledy zapisanou; lacnejsie nez fingerprint)
local function _same(a, b)
  if a == b then return true end
  if type(a) ~= "table" or type(b) ~= "table" then return false end
  local n = 0
  for k, v in pairs(a) do
    if not _same(v, b[k]) then return false end
    n = n + 1
  end
  for _ in pairs(b) do n = n - 1 end
  return n == 0
end

-- Internal: sekcia `split` (polia su mapy kluc stanice -> hodnota) rozdelena na mapu kluc -> data casti
local function _splitData(value, fields)
  local out = {}
  for _, field in ipairs(fields) do
    for key, v in pairs(value[field] or {}) do
      sb2_util.require(type(key) == "string" and #key > 0, "sectioned: split field " .. field .. " needs string keys")
      local data = out[key]
      if data == nil then data = {}; out[key] = data end
      data[field] = v
    end
  end
  return out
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
  for name in pairs(layout.split or {}) do
    sb2_util.require(layout.sections[name] ~= nil, "sectioned layout: split names an unknown section " .. tostring(name))
    sb2_util.require(layout.layout_version >= 2, "sectioned layout: split sections need layout_version >= 2")
  end
  return seen
end

-- Internal
local function _partKey(key, section, gen)
  return key .. "__" .. section .. "__g" .. gen
end

-- Internal
local function _splitPartKey(key, section, sub, gen)
  return key .. "__" .. section .. "__" .. sub .. "__g" .. gen
end

-- Public API (stable)
-- Layout pre universe stav (sb2_economy_global): velke zoznamy ako samostatne sekcie,
-- zvysok (hodiny, citace, mapy) ide do core v manifeste. layout_version 2: sekcia inbox ma cast na
-- stanicu (split), navsteva jednej stanice tak neprepisuje inboxy vsetkych. Migracia z verzie 1
-- prebehne pri prvom ulozeni, stara sekcia ostane v `<key>_bak_layout1`.
function sb2_storage.universeLayout()
  return {
    key = "sb2_economy_global",
    layout_version = 2,
    verify_on_load = true,
    split = { inbox = true },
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
  -- kind = druh podkladoveho ulozista ("mod_storage" / "playerProperty" / ...), zapisuje sa do stavu
  local backend = { name = "sectioned(" .. tostring(inner.name) .. ")", kind = inner.kind or inner.name }
  -- cache[key][sekcia][cast] = { sum, data }: kopia toho, co je naposledy zapisane (plati iba pri zhode sum)
  local cache = {}
  local function cacheOf(key, name)
    cache[key] = cache[key] or {}
    cache[key][name] = cache[key][name] or {}
    return cache[key][name]
  end
  local function write(k, v)
    if inner.saveChecked then inner.saveChecked(k, v) else inner.save(k, v) end
  end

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
      local rec = m.sections[name]
      sb2_util.require(type(rec) == "table" and (type(rec.gen) == "number"
        or (lay.split ~= nil and lay.split[name] and type(rec.parts) == "table")),
        "P0: " .. where .. "manifest lacks section '" .. name .. "', not loading")
    end
  end

  -- Internal: nacita a overi jednu cast; vrati jej data
  local function readPart(key, lay, label, rec)
    sb2_util.require(type(rec) == "table" and type(rec.part) == "string",
      "P0: sectioned '" .. key .. "' section '" .. label .. "' has a malformed record, not loading")
    local part = inner.load(rec.part)
    local where = "P0: sectioned '" .. key .. "' section '" .. label .. "' "
    sb2_util.require(part ~= nil, where .. "part '" .. tostring(rec.part) .. "' is missing (half-written or damaged save), not loading")
    sb2_util.require(part.gen == rec.gen and part.n == rec.n and type(part.data) == "table",
      where .. "does not match manifest (gen/n), not loading")
    if lay.verify_on_load ~= false then
      sb2_util.require(_fingerprint(part.data) == rec.sum, where .. "checksum mismatch, not loading")
    end
    return part.data
  end

  -- Internal: casti z prerusenych ulozeni (generacia novsia nez manifest) nikto neodkazuje
  local function dropAborted(key, lay, m)
    local prefixes = {}
    for name in pairs(lay.split or {}) do prefixes[#prefixes + 1] = key .. "__" .. name .. "__" end
    if #prefixes == 0 or inner.keys == nil then return end
    -- iba upratovanie (universe stav cita len ten, kto ho aj pise, takze nejde o rozpisane ulozenie)
    for _, k in ipairs(inner.keys() or {}) do
      for i = 1, #prefixes do
        local gen = k:sub(1, #prefixes[i]) == prefixes[i] and tonumber(k:match("__g(%d+)$")) or nil
        if gen ~= nil and gen > m.gen then inner.delete(k) end
      end
    end
  end

  -- Internal: zaloha starsieho layoutu (`<key>_bak_layout<v>`) sa zmaze az po LAYOUT_BACKUP_KEEP_LOADS uspesnych
  -- (overenych) nacitaniach noveho layoutu; pocitadlo nesie sama zaloha. Zlyhanie = zaloha ostava.
  local function retireBackups(key, lay, m)
    if m.layout_version ~= lay.layout_version then return end
    local log = type(inner.log) == "function" and inner.log or function() end
    for v = 1, lay.layout_version - 1 do
      local bak = key .. "_bak_layout" .. v
      local rec = inner.load(bak)
      if type(rec) == "table" then
        local n = (type(rec.ok_loads) == "number" and rec.ok_loads or 0) + 1
        if n >= sb2_storage.LAYOUT_BACKUP_KEEP_LOADS then
          inner.delete(bak)
          log("[SB2] storage: layout " .. v .. " backup '" .. bak .. "' removed after " .. n
            .. " verified loads of layout " .. lay.layout_version, "info")
        else
          rec.ok_loads = n
          inner.save(bak, rec)
        end
      elseif rec ~= nil then
        log("[SB2] storage: warning: layout backup '" .. bak .. "' is malformed, kept", "warn")
      end
    end
  end

  function backend.load(key)
    local lay = layouts[key]
    if lay == nil then return inner.load(key) end
    local m, legacy = readRaw(key)
    if m == nil then return legacy end  -- nil = chyba stav; legacy = jeden velky kluc
    checkManifest(key, lay, m)
    local state = sb2_util.deepCopy(m.core)
    cache[key] = nil
    for _, name in ipairs(sb2_util.sortedKeys(lay.sections)) do
      local rec = m.sections[name]
      if rec.parts ~= nil then
        local seen = cacheOf(key, name)
        for _, field in ipairs(lay.sections[name]) do state[field] = {} end
        for _, sub in ipairs(sb2_util.sortedKeys(rec.parts)) do
          local data = readPart(key, lay, name .. "/" .. sub, rec.parts[sub])
          seen[sub] = { sum = rec.parts[sub].sum, data = sb2_util.deepCopy(data) }
          for field, value in pairs(data) do state[field][sub] = value end
        end
      else
        for field, value in pairs(readPart(key, lay, name, rec)) do state[field] = value end
      end
    end
    pcall(dropAborted, key, lay, m)  -- zlyhane upratovanie nesmie zabranit nacitaniu overeneho stavu
    local rok, rerr = pcall(retireBackups, key, lay, m)
    if not rok and type(inner.log) == "function" then
      inner.log("[SB2] storage: warning: layout backup bookkeeping failed, backup kept: " .. tostring(rerr), "warn")
    end
    return state
  end

  function backend.saveSections(key, value, dirty)
    sb2_util.require(type(value) == "table", "sectioned.save: value must be table")
    sb2_storage.checkSaveable(value, key)  -- pred prvym zapisom, aby nevznikol polovicny stav
    local lay = layouts[key]
    if lay == nil then write(key, value); return end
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
    local cached = {}  -- zmeny cache, platne az po zapise manifestu
    for _, name in ipairs(sb2_util.sortedKeys(lay.sections)) do
     if lay.split ~= nil and lay.split[name] then
      local old = m and m.sections[name]
      local convert = old ~= nil and old.parts == nil
      if convert then
        -- layout 1 -> 2: stara sekcia sa zalohuje PRED prvym prepisom
        local part = inner.load(old.part)
        sb2_util.require(part ~= nil and type(part.data) == "table" and _fingerprint(part.data) == old.sum,
          "P0: sectioned '" .. key .. "' section '" .. name .. "' cannot be backed up (missing or damaged), save aborted")
        local bak = key .. "_bak_layout" .. m.layout_version
        inner.save(bak, { layout_version = m.layout_version, gen = m.gen, section = name, record = old, part = part })
        local back = inner.load(bak)
        sb2_util.require(back ~= nil and type(back.part) == "table" and _fingerprint(back.part.data) == old.sum,
          "sectioned: backup of section " .. name .. " failed, save aborted")
      end
      if old == nil or convert or dirty == nil or dirty[name] == true then
        local subs = _splitData(value, lay.sections[name])
        local seen, parts, next_seen = cacheOf(key, name), {}, {}
        local old_recs = (old ~= nil and old.parts) or {}
        local changed = false
        for _, sub in ipairs(sb2_util.sortedKeys(subs)) do
          local data, rec, c = subs[sub], old_recs[sub], seen[sub]
          local sum = nil
          local keep = false
          if rec ~= nil and c ~= nil and c.sum == rec.sum then
            keep = _same(c.data, data)
          elseif rec ~= nil then
            sum = _fingerprint(data)
            keep = sum == rec.sum
          end
          if keep then
            parts[sub] = rec
            next_seen[sub] = (c ~= nil and c.sum == rec.sum) and c or { sum = rec.sum, data = sb2_util.deepCopy(data) }
          else
            sum = sum or _fingerprint(data)
            local part = _splitPartKey(key, name, sub, gen)
            local n = _countEntries(data)
            write(part, { gen = gen, n = n, sum = sum, data = data })
            parts[sub] = { gen = gen, part = part, n = n, sum = sum }
            next_seen[sub] = { sum = sum, data = sb2_util.deepCopy(data) }
            if rec then old_parts[#old_parts + 1] = rec.part end
            changed = true
          end
        end
        for sub, rec in pairs(old_recs) do
          if parts[sub] == nil then old_parts[#old_parts + 1] = rec.part; changed = true end
        end
        if convert then old_parts[#old_parts + 1] = old.part; changed = true end
        new_sections[name] = { parts = parts }
        cached[name] = next_seen
        local list = changed and info.written or info.skipped
        list[#list + 1] = name
      else
        new_sections[name] = old
        info.skipped[#info.skipped + 1] = name
      end
     else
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
        write(part, { gen = gen, n = _countEntries(data), sum = sum, data = data })
        new_sections[name] = { gen = gen, part = part, n = _countEntries(data), sum = sum }
        if old then old_parts[#old_parts + 1] = old.part end
        info.written[#info.written + 1] = name
      else
        new_sections[name] = old
        info.skipped[#info.skipped + 1] = name
      end
     end
    end
    -- 2) manifest (posledny)
    local core = {}
    for field, v in pairs(value) do
      if not fields[field] then core[field] = v end
    end
    write(key, { [MANIFEST_FLAG] = true, layout_version = lay.layout_version, gen = gen,
      schema_version = value.schema_version, core = core, sections = new_sections })
    for name, seen in pairs(cached) do cache[key] = cache[key] or {}; cache[key][name] = seen end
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
    cache[key] = nil
    if m ~= nil then
      for _, rec in pairs(m.sections) do
        if type(rec) == "table" and rec.part then inner.delete(rec.part) end
        if type(rec) == "table" and type(rec.parts) == "table" then
          for _, sub in pairs(rec.parts) do inner.delete(sub.part) end
        end
      end
    end
  end

  function backend.keys() return inner.keys and inner.keys() or {} end
  -- zapis na disk hned, ak to podklad vie (mod_storage); inak no-op
  function backend.flush(force) if type(inner.flush) == "function" then inner.flush(force) end end
  return backend
end

-- Public API (stable)
-- Universe backend: sekciovany obal nad `inner` s predvolenym layoutom.
function sb2_storage.newUniverseBackend(inner)
  return sb2_storage.newSectionedBackend(inner, sb2_storage.universeLayout())
end

-- ---------------------------------------------------------------------------
-- Backend S-D: OpenStarbound mod storage (m4 doc 2.6). Overene v hre na forku 2026-12-13
-- (prototypes/results/q1d_osb_api.md). Pravidla, ktore backend vynucuje:
--  * binding `root.*ModStorage` sa vola VYHRADNE z lokalnej funkcie v tomto subore: engine
--    urcuje mod podla priameho volajuceho (`pcall(root.setModStorage, ...)` by zlyhalo);
--  * limit za cely mod (kazdy kluc: len(json) + len(key) + 4): na forku `root.modStorageLimit`
--    (F34, predvolene 32 MiB) a `root.modStorageUsage`, inak 4 MiB a vlastny odhad; varovanie nad
--    soft limitom, nad hard limitom P0 error (nic sa nezapise);
--  * na forku s velkym stavom (>= 4 MiB) sa flush() preskakuje: flushModStorage serializuje vsetko
--    na volajucom vlakne, engine aj tak zapise atomicky do ~2 s (flush(true) = vynuteny zapis);
--  * prazdne uloziste NIE JE novy vesmir (poskodeny subor sa nacita ako prazdny): nezavisly
--    marker v S-B ulozisku; nezhoda = P0 a backend odmieta zapisovat aj citat;
--  * zapis iba na serveri (klientsky zapis v co-ope pristane na stroji klienta).
-- Kluce: `sb2/universe/<kluc>` a `sb2/station/<station_id>` (market stav).

local MOD_STORAGE_HARD_LIMIT = 4194304   -- 4 MiB: upstream OSB, ak engine nevie povedat limit
local MOD_STORAGE_SOFT_DEFAULT = 3145728 -- 3 MiB, prepisatelne cez sb2_host.config
local MOD_STORAGE_KEY_OVERHEAD = 4
local UNIVERSE_PREFIX = "sb2/universe/"
local STATION_PREFIX = "sb2/station/"

-- Internal: odhad dlzky JSON serializacie (engine pocita len(json(value)))
-- Hot path kazdeho zapisu (firma, zmluvy, mocnost): jeden prechod tabulkou, gsub iba pri retazci so
-- znakom na escape, cele kladne cisla bez string.format. Vysledok je presne ako povodny vzorec
-- (string: #v + escapy + 2, cislo: #("%.14g"), pole: sucet + ciarky + 2, objekt: kluce + ':' + hodnoty).
local find, gsub, format, floor = string.find, string.gsub, string.format, math.floor
local _jsonSize
local function _strSize(v)
  if find(v, '[%c"\\]') then return #v + select(2, gsub(v, '[%c"\\]', "")) + 2 end
  return #v + 2
end
local function _numSize(v)
  -- cele cislo 1 .. 1e14: %.14g vypise presne cifry bez exponentu
  if v >= 1 and v < 1e14 and v == floor(v) then
    local n, p = 1, 10  -- mocniny 10 su presne (do 1e22)
    while v >= p do n, p = n + 1, p * 10 end
    return n
  end
  return #format("%.14g", v)
end
_jsonSize = function(v)
  local t = type(v)
  if t == "string" then
    return _strSize(v)
  elseif t == "number" then
    return _numSize(v)
  elseif t == "boolean" then
    return v and 4 or 5
  elseif t == "table" then
    -- jeden prechod: hodnoty, pocet a velkost klucov okrem cisel (tie iba ak tabulka nie je pole)
    local vals, keys, count, numkeys = 0, 0, 0, 0
    for k, val in pairs(v) do
      count = count + 1
      local tv = type(val)
      if tv == "string" then vals = vals + _strSize(val)
      elseif tv == "number" then vals = vals + _numSize(val)
      else vals = vals + _jsonSize(val) end
      if type(k) == "string" then keys = keys + _strSize(k) else numkeys = numkeys + 1 end
    end
    if count == 0 then return 2 end
    if #v == count then return vals + (count - 1) + 2 end
    if numkeys > 0 then
      for k in pairs(v) do
        if type(k) ~= "string" then keys = keys + _strSize(tostring(k)) end
      end
    end
    return keys + count + vals + (count - 1) + 2
  end
  return 4
end

-- Public API (stable)
-- Odhad poctu bajtov, ktore hodnota zabera v mod storage (bez kluca).
function sb2_storage.estimateJsonSize(value) return _jsonSize(value) end

-- Internal: tenke obaly. Binding sa MUSI volat priamo z funkcie definovanej v nasom subore
-- a NIE ako tail call (`return root.x()` zahodi nas ramec, engine by nasiel cudzieho volajuceho).
local function _msGet(key) local v = root.getModStorage(key); return v end
local function _msSet(key, value) root.setModStorage(key, value) end
local function _msKeys() local v = root.modStorageKeys(); return v end
local function _msFlush()
  if type(root.flushModStorage) == "function" then root.flushModStorage() end
end

local function _msLimit() local v = root.modStorageLimit(); return v end
local function _msUsage() local v = root.modStorageUsage(); return v end

-- Public API (stable)
-- Limit mod storage volajuceho modu: (bajty, has_api). Bez `root.modStorageLimit` (upstream OSB,
-- testy) plati 4 MiB a has_api = false.
function sb2_storage.modStorageLimit()
  if type(root) == "table" and type(root.modStorageLimit) == "function" then
    local v = _msLimit()
    sb2_util.require(type(v) == "number" and v > 0, "mod_storage: root.modStorageLimit returned " .. tostring(v))
    return v, true
  end
  return MOD_STORAGE_HARD_LIMIT, false
end

-- Internal: engine binding pre hlavny mod; limit/usage iba ak ich engine ma (fork F34)
local function _engineApi()
  local api = { get = _msGet, set = _msSet, keys = _msKeys, flush = _msFlush }
  if type(root.modStorageLimit) == "function" then api.limit = _msLimit end
  if type(root.modStorageUsage) == "function" then api.usage = _msUsage end
  return api
end

-- Public API (stable)
-- "mod_storage" ak je k dispozicii OpenStarbound API, inak "playerProperty" (S-B, vanilla).
function sb2_storage.detectUniverseBackend()
  if type(root) == "table" and type(root.setModStorage) == "function"
    and type(root.getModStorage) == "function" and type(root.modStorageKeys) == "function" then
    return "mod_storage"
  end
  return "playerProperty"
end

-- Public API (stable)
-- Kontext skriptu: "universe" (bez world API), "server", "client" alebo "unknown" (vanilla
-- world bez isServer). Zapis do mod storage je dovoleny len v "universe" a "server".
function sb2_storage.contextKind()
  if type(world) ~= "table" then return "universe" end
  if type(world.isServer) == "function" then
    return world.isServer() and "server" or "client"
  end
  return "unknown"
end

-- Public API (stable)
-- Marker (S-B ulozisko, nezavisle od mod storage): { get = fn()->table|nil, set = fn(table) }.
-- Player property hostitela:
function sb2_storage.newPlayerMarker(property_name)
  sb2_util.require(type(property_name) == "string" and #property_name > 0, "marker: property name required")
  sb2_util.require(type(player) == "table" and player.getProperty and player.setProperty,
    "player marker requires player API (not available in this context)")
  return {
    get = function() return player.getProperty(property_name) end,
    set = function(v) player.setProperty(property_name, v) end,
  }
end

-- Public API (stable)
-- Marker vo world property (napr. svet hostitela, ak nie je k dispozicii player).
function sb2_storage.newWorldMarker(property_name)
  sb2_util.require(type(property_name) == "string" and #property_name > 0, "marker: property name required")
  sb2_util.require(type(world) == "table" and world.getProperty and world.setProperty,
    "world marker requires world API (not available in this context)")
  return {
    get = function() return world.getProperty(property_name) end,
    set = function(v) world.setProperty(property_name, v) end,
  }
end

-- Public API (stable)
-- opts = { marker = <marker>|false (povinne; false = vedome bez ochrany), log = fn(msg, level),
--          soft_limit_bytes = number, hard_limit_bytes = number, allow_client = bool,
--          api = { get, set, keys, flush, limit?, usage? } (testy, mod_history) }
-- Rozhranie ako ostatne backendy: load/save/delete/keys + flush(). Hodnoty musia byt tabulky.
function sb2_storage.newModStorageBackend(opts)
  opts = opts or {}
  sb2_util.require(opts.api ~= nil or sb2_storage.detectUniverseBackend() == "mod_storage",
    "mod_storage backend requires OpenStarbound root.*ModStorage (not available in this engine)")
  sb2_util.require(opts.marker ~= nil, "mod_storage backend: opts.marker required (pass false to opt out explicitly)")
  local kind = sb2_storage.contextKind()
  sb2_util.require(opts.allow_client or kind == "universe" or kind == "server",
    "mod_storage backend: writes are allowed only in server/universe scripts (context: " .. kind .. ")")
  local api = opts.api or _engineApi()
  local hard = opts.hard_limit_bytes
  local soft = opts.soft_limit_bytes or MOD_STORAGE_SOFT_DEFAULT
  if hard == nil then
    hard = MOD_STORAGE_HARD_LIMIT
    if api.limit ~= nil then
      local ok, v = pcall(function() return api.limit() end)
      sb2_util.require(ok and type(v) == "number" and v > 0, "P0: mod storage limit failed: " .. tostring(v))
      hard = v
      -- config soft limit je pre 4 MiB; pri inom limite enginu sa meni s nim
      if hard > MOD_STORAGE_HARD_LIMIT then soft = math.floor(hard * 0.9) else soft = math.min(soft, hard) end
    end
  end
  sb2_util.require(type(soft) == "number" and type(hard) == "number" and soft > 0 and soft <= hard,
    "mod_storage backend: soft limit must be > 0 and <= hard limit")
  local log = opts.log or function() end
  local measured = api.usage ~= nil  -- engine pocita vyuzitie sam: ziadny sken vsetkych hodnot

  local backend = { name = "mod_storage", log = log }
  local marker = opts.marker or nil
  local sizes, total, scanned, locked, warned = {}, 0, false, nil, false

  -- Internal: kazde volanie bindingu ide cez pcall(function() ... end) (viz vyssie)
  local function call(what, fn, ...)
    local args, n = { ... }, select("#", ...)
    local ok, res = pcall(function() return fn(unpack(args, 1, n)) end)
    sb2_util.require(ok, "P0: mod storage " .. what .. " failed: " .. tostring(res))
    return res
  end

  local function mapKey(key)
    sb2_util.require(type(key) == "string" and #key > 0, "mod_storage: key must be a non-empty string")
    if key:sub(1, #MARKET_KEY_PREFIX) == MARKET_KEY_PREFIX then
      return STATION_PREFIX .. key:sub(#MARKET_KEY_PREFIX + 1)
    end
    return UNIVERSE_PREFIX .. key
  end

  -- Internal: aktualne vyuzitie (engine, inak vlastny odhad)
  local function used()
    if measured then return call("usage", api.usage) end
    return total
  end

  local function ownKeys()
    local out = {}
    for _, k in ipairs(call("keys", api.keys) or {}) do
      if k:sub(1, #UNIVERSE_PREFIX) == UNIVERSE_PREFIX then out[#out + 1] = k end
      if k:sub(1, #STATION_PREFIX) == STATION_PREFIX then out[#out + 1] = k end
    end
    table.sort(out)
    return out
  end

  -- Internal: jednorazovy sken (velkosti vsetkych kluciov modu) + kontrola markera
  local function ensureReady()
    if locked then error(locked, 0) end
    -- engine pocita mod zo zasobnika hlavneho vlakna: z coroutine (sb2_budget) by citanie aj zapis isli
    -- do ulozista modu, ktory coroutine spustil; hooky preto bezia cez sb2_budget.pcall na hlavnom vlakne
    if type(coroutine) == "table" then
      local co, main = coroutine.running()
      if co ~= nil and main ~= true then error("mod_storage: must not be used inside a coroutine slice", 0) end
    end
    if scanned then return end
    -- prvy pristup: engine nacita cely subor modu (pri 32 MiB ~2 s), preto pri starte servera
    local all = call("keys", api.keys) or {}
    for _, k in ipairs(measured and {} or all) do
      local size = _jsonSize(call("get", api.get, k)) + #k + MOD_STORAGE_KEY_OVERHEAD
      sizes[k] = size
      total = total + size
    end
    scanned = true
    if marker then
      local mk = marker.get()
      local has_state = #ownKeys() > 0
      if mk ~= nil and mk.had_state and not has_state then
        locked = "P0: mod storage is empty but state existed before (marker says so): the file "
          .. "storage/modstorage/*.json is probably corrupt or deleted. Refusing to read or write; "
          .. "restore the file or call backend.resetMarker() to start a new universe on purpose"
        error(locked, 0)
      end
      if has_state and (mk == nil or not mk.had_state) then
        marker.set({ schema_version = 1, had_state = true, backend = "mod_storage" })
      end
    end
  end

  function backend.load(key)
    ensureReady()
    local value = call("get", api.get, mapKey(key))
    if value == nil then return nil end
    sb2_util.require(type(value) == "table", "mod_storage.load: key " .. key .. " is not a table")
    return sb2_storage.normalizeLoaded(value)
  end

  -- Internal: pre sekciovany backend, ktory cely stav uz skontroloval cez checkSaveable
  function backend.saveChecked(key, value)
    sb2_util.require(type(value) == "table", "mod_storage.save: value must be table")
    ensureReady()
    local skey = mapKey(key)
    local new_size = _jsonSize(value) + #skey + MOD_STORAGE_KEY_OVERHEAD
    local current = used()
    -- s enginom sa stara velkost kluca zistuje iba blizko limitu (kopia hodnoty)
    if measured and sizes[skey] == nil and current + new_size > soft then
      local old = call("get", api.get, skey)
      sizes[skey] = old ~= nil and (_jsonSize(old) + #skey + MOD_STORAGE_KEY_OVERHEAD) or 0
    end
    local projected = current - (sizes[skey] or 0) + new_size
    sb2_util.require(projected <= hard, string.format(
      "P0: mod storage would exceed %d bytes (estimated %d after writing '%s', %d bytes); nothing written. "
      .. "Trim history/inbox or raise the limit in the engine fork", hard, projected, key, new_size))
    if projected > soft and not warned then
      warned = true
      log(string.format("[SB2] storage: mod storage at %d of %d bytes (soft limit %d), trim state soon",
        projected, hard, soft), "warn")
    end
    call("set", api.set, skey, value)  -- engine nad limit vyhodi chybu a nic nezmeni
    total = projected
    sizes[skey] = new_size
    if marker then marker.set({ schema_version = 1, had_state = true, backend = "mod_storage" }) end
  end

  function backend.save(key, value)
    sb2_util.require(type(value) == "table", "mod_storage.save: value must be table")
    sb2_storage.checkSaveable(value, key)
    backend.saveChecked(key, value)
  end

  function backend.delete(key)
    ensureReady()
    local skey = mapKey(key)
    call("set", api.set, skey, nil)
    total = total - (sizes[skey] or 0)
    sizes[skey] = nil
  end

  -- keys() vracia povodne (neprefixovane) kluce
  function backend.keys()
    ensureReady()
    local out = {}
    for _, k in ipairs(ownKeys()) do
      if k:sub(1, #UNIVERSE_PREFIX) == UNIVERSE_PREFIX then out[#out + 1] = k:sub(#UNIVERSE_PREFIX + 1)
      else out[#out + 1] = MARKET_KEY_PREFIX .. k:sub(#STATION_PREFIX + 1) end
    end
    table.sort(out)
    return out
  end

  -- Zapise na disk hned (inak ~2 s oneskorenie); volat po dennom kroku. No-op bez API.
  -- S velkym stavom (engine pocita vyuzitie a je >= 4 MiB) sa preskoci, pokial nie je force.
  function backend.flush(force)
    if not api.flush then return end
    if not force and measured and used() >= MOD_STORAGE_HARD_LIMIT then return end
    call("flush", api.flush)
  end

  -- Vyuzitie pre diagnostiku: { bytes, hard, soft } (bytes: engine, inak odhad)
  function backend.usage()
    ensureReady()
    return { bytes = used(), hard = hard, soft = soft }
  end

  -- Vedome zahodi zamok/marker (hrac chce novy vesmir po poskodenom subore). Internal.
  function backend.resetMarker()
    locked = nil
    if marker then marker.set(nil) end
  end

  return backend
end

-- Public API (stable)
-- Zavola flush() backendu, ak ho ma (mod_storage). Volat po dennom kroku.
function sb2_storage.flush(backend, force)
  if type(backend) == "table" and type(backend.flush) == "function" then backend.flush(force) end
end

-- Public API (stable)
-- Jednorazova migracia S-B -> S-D: pre kazdy kluc z `keys`, ak `src` stav ma a `dst` nema,
-- skopiruje ho do `dst` a ulozi zalohu `<key>_bak_from_player` (cez dst, overi sa spatnym
-- citanim). src a dst su (sekciovane) backendy. Vrati zoznam migrovanych klucov.
-- Ak `dst` hlasi P0 (marker vs. prazdne uloziste), chyba sa nechyti: nic sa neprepise.
function sb2_storage.migrateBackendState(src, dst, keys, log)
  log = log or function() end
  local migrated = {}
  for _, key in ipairs(keys) do
    local existing = dst.load(key)
    local old = (existing == nil) and src.load(key) or nil
    if old ~= nil then
      local bak = key .. "_bak_from_player"
      dst.save(bak, old)
      sb2_util.require(dst.load(bak) ~= nil, "P0: migration backup of '" .. key .. "' failed, nothing migrated")
      dst.save(key, old)
      sb2_util.require(dst.load(key) ~= nil, "P0: migration of '" .. key .. "' failed on read-back")
      migrated[#migrated + 1] = key
      log("[SB2] storage: migrated '" .. key .. "' from player property to mod storage", "info")
    end
  end
  return migrated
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
