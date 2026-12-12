-- mod/scripts/sb2_faction_economy.lua
-- Prevod frakcneho stavu (FIS) na cenove eventy DPS (influence-system.md 2.4,
-- economy-system.md event model + "Transparent depth"): blokada v systeme =
-- regional_event (+30 %), vojna = global_event (x1.05). Kazdy event nesie dovod
-- ako i18n kluc + parametre (nikdy hotovy text).
-- Idempotencia: ledger aplikovanych eventov per stanica v universe stave
-- (universe.faction_event_ledger, schema 1, aditivne pole, bez migracie).
-- Pull model: eventy sa odvodzuju zo stavu FIS; stanica, ktora este nebola nacitana,
-- ich dostane neskor cez eventsForStation (event je stale aktivny).
-- Cisty modul – ziadne engine API.
-- Used by: sb2_economy_day (cez ctx.faction_events), merchant hook (eventsForStation)
-- Performance: cold path (day tick, nacitanie stanice); O(stanice x aktivne eventy)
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
local sb2_config = sb2_load("sb2_config")
local sb2_faction_state = sb2_load("sb2_faction_state")
local sb2_station = sb2_load("sb2_station")

local unpack = unpack or table.unpack -- Lua 5.1 vs 5.2+

local sb2_faction_economy = {}

sb2_faction_economy.SCHEMA_VERSION = 1
sb2_faction_economy.CONFIG_PATH = "/configs/sb2_faction_economy.config"
sb2_faction_economy.FACTIONS_CONFIG_PATH = "/configs/sb2_factions.config"

-- Internal: povolene hodnoty configu
local EVENT_TYPES = { regional_event = true, global_event = true }
local SCOPES = { system = true, all = true }
local PARAM_NAMES = { faction = true, faction_a = true, faction_b = true, system = true }

-- Public API (stable)
-- Validacia configu (no silent failures). cfg.factions_cfg = sb2_factions.config
-- (loadConfig ho pripoji; testy ho mozu nastavit rucne).
function sb2_faction_economy.validateConfig(cfg)
  sb2_util.require(type(cfg) == "table", "faction economy config must be a table")
  sb2_util.require(cfg.schema_version == sb2_faction_economy.SCHEMA_VERSION,
    "faction economy config schema_version must be " .. sb2_faction_economy.SCHEMA_VERSION)
  sb2_util.require(type(cfg.ledger_retention_days) == "number" and cfg.ledger_retention_days >= 0,
    "faction economy config: ledger_retention_days must be a number >= 0")
  sb2_util.require(type(cfg.effects) == "table", "faction economy config: effects missing")
  local fc = cfg.factions_cfg
  sb2_util.require(type(fc) == "table" and type(fc.factions) == "table"
    and type(fc.thresholds) == "table" and type(fc.thresholds.max_war_days) == "number",
    "faction economy config: factions_cfg (sb2_factions.config) missing or incomplete")
  for _, id in ipairs(sb2_util.sortedKeys(cfg.effects)) do
    local e = cfg.effects[id]
    local where = "faction economy config: effect '" .. id .. "'"
    -- kazdy efekt musi mat odvodzovaciu funkciu (jedine tak sa nestratia preklepy)
    sb2_util.require(id == "blockade" or id == "war", where .. " has no implementation")
    sb2_util.require(type(e) == "table", where .. " must be a table")
    sb2_util.require(type(e.enabled) == "boolean", where .. ": enabled must be boolean")
    sb2_util.require(EVENT_TYPES[e.event_type], where .. ": event_type must be regional_event or global_event")
    sb2_util.require(SCOPES[e.scope], where .. ": scope must be system or all")
    sb2_util.require(type(e.magnitude) == "number", where .. ": magnitude must be a number")
    sb2_util.require(type(e.label_prefix) == "string" and #e.label_prefix > 0, where .. ": label_prefix required")
    sb2_util.require(type(e.reason_key) == "string" and #e.reason_key > 0, where .. ": reason_key required")
    sb2_util.require(type(e.categories) == "table" and #e.categories > 0, where .. ": categories must be a non-empty list")
    for i = 1, #e.categories do
      sb2_util.require(type(e.categories[i]) == "string", where .. ": categories must contain strings")
    end
    sb2_util.require(type(e.reason_params) == "table", where .. ": reason_params must be a list")
    for i = 1, #e.reason_params do
      sb2_util.require(PARAM_NAMES[e.reason_params[i]], where .. ": unknown reason param '" .. tostring(e.reason_params[i]) .. "'")
    end
  end
  return true
end

-- Public API (stable)
-- Nacita a zvaliduje config efektov + pripoji sb2_factions.config.
function sb2_faction_economy.loadConfig()
  local cfg = sb2_util.deepCopy(sb2_config.load(sb2_faction_economy.CONFIG_PATH))
  cfg.factions_cfg = sb2_config.load(sb2_faction_economy.FACTIONS_CONFIG_PATH)
  sb2_faction_economy.validateConfig(cfg)
  return cfg
end

-- Internal: kluc systemu stanice alebo nil (rovnako ako sb2_trade_flow)
local function _systemKey(rec)
  if rec.system_key then return rec.system_key end
  if type(rec.world_coords) == "table" and #rec.world_coords >= 3 then
    return sb2_station.systemKey(rec.world_coords)
  end
  return nil
end

-- Internal: zdroj eventu (nezavisly od stanice); params = mapa meno -> hodnota
local function _source(effect_id, effect, key, label, expires_day, system_key, values)
  return { effect_id = effect_id, effect = effect, key = key, label = label,
    expires_day = expires_day, system_key = system_key, values = values }
end

-- Internal: overi, ze frakcia existuje v stave aj v configu
local function _requireFaction(id, state, cfg, what)
  sb2_util.require(type(id) == "string" and state.factions[id] ~= nil and cfg.factions_cfg.factions[id] ~= nil,
    "faction economy: unknown faction '" .. tostring(id) .. "' in " .. what)
end

-- Internal: blokady (event typu blockade z faction_state.events)
local function _deriveBlockades(day, state, cfg, effect, out)
  for _, ev in ipairs(sb2_faction_state.activeEvents(state, day)) do
    if ev.type == "blockade" and sb2_faction_state.isInactive(state, ev.faction, cfg.factions_cfg) then
      -- blokada neaktivnej (odstranenej/retired) frakcie nema ekonomicky efekt (KI-008)
    elseif ev.type == "blockade" then
      _requireFaction(ev.faction, state, cfg, "blockade event " .. tostring(ev.id))
      sb2_util.require(type(ev.id) == "string", "faction economy: blockade event without id")
      sb2_util.require(type(ev.regional_key) == "string",
        "faction economy: blockade event " .. ev.id .. " has no regional_key")
      out[#out + 1] = _source("blockade", effect, "blockade:" .. ev.id,
        effect.label_prefix .. "_" .. ev.faction, ev.expires_day, ev.regional_key,
        { faction = ev.faction, system = ev.regional_key })
    else
      error("[SB2] faction economy: unknown faction event type '" .. tostring(ev.type) .. "' (" .. tostring(ev.id) .. ")")
    end
  end
end

-- Internal: vojny (at_war_with dvojice); expiracia ako sb2_faction_state.toModifiers
local function _deriveWars(day, state, cfg, effect, out)
  local seen = {}
  for _, id in ipairs(sb2_util.sortedKeys(state.factions)) do
    local enemy = state.factions[id].at_war_with
    local fc = cfg.factions_cfg
    if enemy ~= nil and (sb2_faction_state.isInactive(state, id, fc) or sb2_faction_state.isInactive(state, enemy, fc)) then
      -- vojna s neaktivnou frakciou nema efekt (KI-008); reconcile ju ukonci
    elseif enemy ~= nil then
      _requireFaction(enemy, state, cfg, "at_war_with of " .. id)
      local a, b = id, enemy
      if b < a then a, b = b, a end
      local pair = a .. "_" .. b
      if not seen[pair] then
        seen[pair] = true
        local war_days = math.max(state.factions[a].war_days or 0, state.factions[b].war_days or 0)
        local expires = math.max(day + cfg.factions_cfg.thresholds.max_war_days - war_days, day + 1)
        -- klic obsahuje den zaciatku vojny, nova vojna tej istej dvojice = novy event
        out[#out + 1] = _source("war", effect, "war:" .. pair .. ":" .. (day - war_days),
          effect.label_prefix .. "_" .. pair, expires, nil, { faction_a = a, faction_b = b })
      end
    end
  end
end

-- Internal: vsetky aktivne zdroje pre den, zoradene podla kluca
local function _sources(day, state, cfg)
  sb2_util.require(type(day) == "number", "faction economy: day must be a number")
  sb2_faction_economy.validateConfig(cfg)
  sb2_faction_state.validate(state)
  local out = {}
  if cfg.effects.blockade and cfg.effects.blockade.enabled then
    _deriveBlockades(day, state, cfg, cfg.effects.blockade, out)
  end
  if cfg.effects.war and cfg.effects.war.enabled then
    _deriveWars(day, state, cfg, cfg.effects.war, out)
  end
  table.sort(out, function(a, b) return a.key < b.key end)
  return out
end

-- Internal: dovod = i18n kluc + zoradene parametre ({i18n=kluc} sa prekladaju, {value=literal})
local function _reason(src, cfg)
  local params = {}
  for i = 1, #src.effect.reason_params do
    local name = src.effect.reason_params[i]
    local v = src.values[name]
    sb2_util.require(v ~= nil, "faction economy: reason param '" .. name .. "' unavailable for effect " .. src.effect_id)
    if name == "system" then
      params[i] = { value = v }
    else
      params[i] = { i18n = cfg.factions_cfg.factions[v].name_key }
    end
  end
  return { key = src.effect.reason_key, params = params }
end

-- Internal: event pre stanicu zo zdroja
local function _event(src, day, cfg)
  local e = src.effect
  return {
    type = e.event_type, label = src.label, magnitude = e.magnitude,
    day = day, expires_day = src.expires_day,
    categories = sb2_util.deepCopy(e.categories),
    reason = _reason(src, cfg),
    source = src.key,
  }
end

-- Internal: eventy platne pre stanicu (scope), jeden na label (neskorsia expiracia vyhrava)
local function _stationEvents(day, rec, sources, cfg)
  local sys = _systemKey(rec)
  local by_label = {}
  for i = 1, #sources do
    local src = sources[i]
    local applies = (src.effect.scope == "all") or (sys ~= nil and src.system_key == sys)
    if applies then
      local cur = by_label[src.label]
      if cur == nil or src.expires_day > cur.expires_day then by_label[src.label] = src end
    end
  end
  local out = {}
  for _, label in ipairs(sb2_util.sortedKeys(by_label)) do
    out[#out + 1] = _event(by_label[label], day, cfg)
  end
  return out
end

-- Internal: ledger z universe stavu (vytvori ho lazy), validuje schemu
local function _ledger(universe)
  sb2_util.require(type(universe) == "table", "faction economy: universe must be a table")
  local l = universe.faction_event_ledger
  if l == nil then
    l = { schema_version = sb2_faction_economy.SCHEMA_VERSION, applied = {} }
    universe.faction_event_ledger = l
  end
  sb2_util.require(l.schema_version == sb2_faction_economy.SCHEMA_VERSION and type(l.applied) == "table",
    "faction economy: bad faction_event_ledger (schema_version " .. tostring(l.schema_version) .. ")")
  return l
end

-- Internal: odfiltruje uz aplikovane eventy a zapise ich do ledgera.
-- Event s predlzenou expiraciou (CONTINUE_WAR) sa posle znova, rovnaky nie.
local function _claim(ledger, station_id, events)
  local row = ledger.applied[station_id]
  if row == nil then
    row = {}
    ledger.applied[station_id] = row
  end
  local fresh = {}
  for i = 1, #events do
    local ev = events[i]
    local seen = row[ev.source]
    if seen == nil or ev.expires_day > seen then
      row[ev.source] = ev.expires_day
      fresh[#fresh + 1] = ev
    end
  end
  return fresh
end

-- Internal: zmaze expirovane zaznamy ledgera
local function _pruneLedger(ledger, day, cfg)
  for station_id, row in pairs(ledger.applied) do
    for key, expires in pairs(row) do
      if expires <= day - cfg.ledger_retention_days then row[key] = nil end
    end
    if next(row) == nil then ledger.applied[station_id] = nil end
  end
end

-- Internal: zoznam znamych stanic zoradeny podla id
local function _stations(universe)
  sb2_util.require(type(universe.known_stations) == "table", "faction economy: universe.known_stations missing")
  local list = {}
  for i = 1, #universe.known_stations do
    local rec = universe.known_stations[i]
    sb2_util.require(type(rec.station_id) == "string", "faction economy: known station without station_id")
    list[#list + 1] = rec
  end
  table.sort(list, function(a, b) return a.station_id < b.station_id end)
  return list
end

-- Public API (stable)
-- Eventy pre jeden den vsetkych znamych stanic (alebo iba tych v only_ids – zoznam id,
-- typicky stanice s nacitanym market state). Vrati zoznam { station_id, event } zoradeny
-- podla station_id, label. Idempotentne: druhe volanie v ten isty den vrati prazdny zoznam.
-- Stanice mimo only_ids ostavaju v ledgeri nedotknute (dostanu eventy cez eventsForStation).
-- event: { type = "regional_event"|"global_event", label, magnitude, day, expires_day,
--          categories = {"*"}, reason = { key, params = {{i18n=k}|{value=v}...} }, source }
-- Event je priamo pouzitelny v sb2_market_state.queueEvent.
function sb2_faction_economy.eventsForDay(day, universe, faction_state, cfg, only_ids)
  local sources = _sources(day, faction_state, cfg)
  local ledger = _ledger(universe)
  local allow = nil
  if only_ids ~= nil then
    sb2_util.require(type(only_ids) == "table", "eventsForDay: only_ids must be a list")
    allow = {}
    for i = 1, #only_ids do allow[only_ids[i]] = true end
  end
  local out = {}
  for _, rec in ipairs(_stations(universe)) do
    if allow == nil or allow[rec.station_id] then
      local fresh = _claim(ledger, rec.station_id, _stationEvents(day, rec, sources, cfg))
      for i = 1, #fresh do out[#out + 1] = { station_id = rec.station_id, event = fresh[i] } end
    end
  end
  _pruneLedger(ledger, day, cfg)
  return out
end

-- Public API (stable)
-- Eventy pre jednu stanicu (lazy: nacitanie stanice po case). Rovnaka idempotencia ako
-- eventsForDay. Stanica musi byt v universe.known_stations.
function sb2_faction_economy.eventsForStation(day, universe, faction_state, station_id, cfg)
  sb2_util.require(type(station_id) == "string", "eventsForStation: station_id required")
  local rec = nil
  for _, r in ipairs(_stations(universe)) do
    if r.station_id == station_id then rec = r end
  end
  sb2_util.require(rec ~= nil, "eventsForStation: station not registered: " .. station_id)
  local sources = _sources(day, faction_state, cfg)
  return _claim(_ledger(universe), station_id, _stationEvents(day, rec, sources, cfg))
end

-- Public API (stable)
-- Hook pre ctx.faction_events day ticku: fn(day, universe, faction_state[, only_ids]) -> list.
function sb2_faction_economy.makeHook(cfg)
  sb2_faction_economy.validateConfig(cfg)
  return function(day, universe, faction_state, only_ids)
    return sb2_faction_economy.eventsForDay(day, universe, faction_state, cfg, only_ids)
  end
end

-- Public API (stable)
-- Zlozi text dovodu: translate = sb2_i18n.t (alebo test stub). {i18n=k} sa prelozi cez translate.
function sb2_faction_economy.formatReason(reason, translate)
  sb2_util.require(type(reason) == "table" and type(reason.key) == "string", "formatReason: bad reason")
  local args = {}
  for i = 1, #reason.params do
    local p = reason.params[i]
    if p.i18n ~= nil then args[i] = translate(p.i18n) else args[i] = p.value end
  end
  return translate(reason.key, unpack(args))
end

_G["sb2_faction_economy"] = sb2_faction_economy
return sb2_faction_economy
