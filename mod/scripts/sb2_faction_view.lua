-- mod/scripts/sb2_faction_view.lua
-- Prezentacna logika frakcneho panelu (influence-system.md 2.5, transparent depth):
-- kto ovlada system a s akym podielom vplyvu, sporne systemy, aktivne blokady
-- (frakcia, system, dni do konca) a vojny (A proti B, dni) – kazdy riadok s dovodom.
-- Cisty modul – ziadne widget/world API, vsetky texty cez translate (sb2_i18n.t).
-- Dovody su odvodene z rovnakych dat ako cenove eventy (sb2_faction_economy):
-- blokada = event.cause (pravidlo R4...), vojna = max_war_days (R1), efekt na ceny
-- z sb2_factions.config effects.
-- Used by: buduci frakcny panel v sb2_market terminali
-- Performance: cold path (otvorenie panelu); riadky sa stavaju iba na poziadanie,
-- O(stanice x frakcie + eventy).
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
local sb2_station = sb2_load("sb2_station")
local sb2_faction_state = sb2_load("sb2_faction_state")

local sb2_faction_view = {}

sb2_faction_view.SCHEMA_VERSION = 1
sb2_faction_view.CONFIG_PATH = "/configs/sb2_faction_view.config"
sb2_faction_view.FACTIONS_CONFIG_PATH = "/configs/sb2_factions.config"

-- Internal: povinne text_keys v configu
local TEXT_KEYS = { "system_controlled", "system_contested", "system_neutral", "system_blockaded",
  "blockade_row", "blockade_reason", "blockade_no_cause", "war_row", "war_reason", "hidden_more" }
local SYSTEM_SORTS = { contested_first = true, key = true }

-- Public API (stable)
-- Validacia configu (no silent failures).
function sb2_faction_view.validateConfig(cfg)
  sb2_util.require(type(cfg) == "table", "faction view config must be a table")
  sb2_util.require(cfg.schema_version == sb2_faction_view.SCHEMA_VERSION,
    "faction view config schema_version must be " .. sb2_faction_view.SCHEMA_VERSION)
  local lim = cfg.limits
  sb2_util.require(type(lim) == "table", "faction view config: limits missing")
  for _, k in ipairs({ "max_system_rows", "max_blockade_rows", "max_war_rows", "max_shares_per_row" }) do
    sb2_util.require(type(lim[k]) == "number" and lim[k] >= 1 and lim[k] == math.floor(lim[k]),
      "faction view config: limits." .. k .. " must be an integer >= 1")
  end
  sb2_util.require(type(cfg.contested) == "table" and type(cfg.contested.min_share) == "number"
    and type(cfg.contested.max_margin) == "number" and cfg.contested.min_share > 0 and cfg.contested.max_margin >= 0,
    "faction view config: contested.min_share (>0) and contested.max_margin (>=0) required")
  sb2_util.require(type(cfg.sort) == "table" and SYSTEM_SORTS[cfg.sort.systems],
    "faction view config: sort.systems must be contested_first or key")
  sb2_util.require(type(cfg.list_separator) == "string", "faction view config: list_separator must be a string")
  sb2_util.require(type(cfg.text_keys) == "table", "faction view config: text_keys missing")
  for i = 1, #TEXT_KEYS do
    local v = cfg.text_keys[TEXT_KEYS[i]]
    sb2_util.require(type(v) == "string" and #v > 0, "faction view config: text_keys." .. TEXT_KEYS[i] .. " required")
  end
  return true
end

-- Public API (stable)
-- Nacita a zvaliduje config zobrazenia.
function sb2_faction_view.loadConfig()
  local cfg = sb2_config.load(sb2_faction_view.CONFIG_PATH)
  sb2_faction_view.validateConfig(cfg)
  return cfg
end

-- Internal: overi, ze frakcia existuje v configu frakcii; vrati preklad jej mena
local function _name(id, fcfg, translate, what)
  local f = type(id) == "string" and fcfg.factions[id] or nil
  sb2_util.require(f ~= nil, "faction view: unknown faction '" .. tostring(id) .. "' in " .. what)
  return translate(f.name_key)
end

-- Internal: kluc systemu stanice; stanica bez system_key/world_coords = error
local function _systemOf(rec)
  if rec.system_key then return rec.system_key end
  sb2_util.require(type(rec.world_coords) == "table" and #rec.world_coords >= 3,
    "faction view: station '" .. tostring(rec.station_id) .. "' has no system_key or world_coords")
  return sb2_station.systemKey(rec.world_coords)
end

-- Internal: percento z podielu (0..1)
local function _pct(v) return sb2_util.round(v * 100) end

-- Internal: zoradeny zoznam { faction, share } (zostupne, remiza podla id)
local function _sortedShares(shares)
  local list = {}
  for _, id in ipairs(sb2_util.sortedKeys(shares)) do
    if shares[id] > 0 then list[#list + 1] = { faction = id, share = shares[id] } end
  end
  table.sort(list, function(a, b)
    if a.share ~= b.share then return a.share > b.share end
    return a.faction < b.faction
  end)
  return list
end

-- Internal: podiely vplyvu per system = priemer cez stanice systemu (chybajuci zaznam = 0)
local function _systemShares(state, stations, fcfg)
  local systems = {}
  local skipped = 0
  local seen_ids = {}
  for i = 1, #stations do
    local rec = stations[i]
    sb2_util.require(type(rec) == "table" and type(rec.station_id) == "string",
      "faction view: station #" .. i .. " has no station_id")
    sb2_util.require(not seen_ids[rec.station_id], "faction view: duplicate station '" .. rec.station_id .. "'")
    seen_ids[rec.station_id] = true
    local key = _systemOf(rec)
    local sys = systems[key]
    if sys == nil then
      sys = { count = 0, sum = {} }
      systems[key] = sys
    end
    sys.count = sys.count + 1
    local row = state.influence[rec.station_id]
    if row ~= nil then
      for faction_id, v in pairs(row) do
        sb2_util.require(type(v) == "number" and v >= 0,
          "faction view: bad influence value for " .. rec.station_id .. "/" .. tostring(faction_id))
        -- firma (@co) ma vlastny pohlad (Uzemie, sb2_power_view); v podieloch NPC frakcii nie je
        -- frakcia odstranena z configu / retired: vplyv ostava v stave ako historia, view ho nezobrazi (KI-008)
        local power = sb2_faction_state.isPowerKey(faction_id)
        sb2_util.require(power or fcfg.factions[faction_id] ~= nil or state.factions[faction_id] ~= nil,
          "faction view: unknown faction '" .. tostring(faction_id) .. "' in influence of " .. rec.station_id)
        if not power and sb2_faction_state.isActive(state, faction_id, fcfg) then
          sys.sum[faction_id] = (sys.sum[faction_id] or 0) + v
        end
      end
    end
  end
  for station_id in pairs(state.influence) do
    if not seen_ids[station_id] then skipped = skipped + 1 end -- doc 6: zaznam stanice mimo known_stations ostava
  end
  for _, sys in pairs(systems) do
    sys.shares = {}
    for faction_id, total in pairs(sys.sum) do sys.shares[faction_id] = total / sys.count end
  end
  return systems, skipped
end

-- Public API (stable): priemer vplyvu per system (aj pre vrstvy mapy galaxie, sb2_map_layers)
sb2_faction_view.systemShares = _systemShares

-- Internal: aktivne blokady zoskupene podla systemu (pre tag v riadku systemu)
local function _blockadesBySystem(events, state, fcfg)
  local by = {}
  for i = 1, #events do
    local ev = events[i]
    if ev.type == "blockade" and sb2_faction_state.isActive(state, ev.faction, fcfg) then
      by[ev.regional_key] = by[ev.regional_key] or {}
      table.insert(by[ev.regional_key], ev.faction)
    end
  end
  return by
end

-- Internal: riadok systemu
local function _systemRow(key, sys, blockaders, state, fcfg, cfg, translate)
  local tk = cfg.text_keys
  local list = _sortedShares(sys.shares)
  local shares = {}
  for i = 1, math.min(#list, cfg.limits.max_shares_per_row) do
    shares[i] = { faction = list[i].faction, name = _name(list[i].faction, fcfg, translate, "influence"),
      pct = _pct(list[i].share) }
  end
  local threshold = fcfg.thresholds.sphere_threshold
  -- vlastnik sfery: rovnake pravidlo ako sb2_faction_state.sphereOwner nad priemerom systemu
  local owner = sb2_faction_state.sphereOwner({ influence = { [key] = sys.shares } }, key, fcfg)
  local contested = false
  local first, second = list[1], list[2]
  if second ~= nil and second.share >= cfg.contested.min_share
      and (first.share - second.share) <= cfg.contested.max_margin then
    contested = true
  end
  local text
  if contested then
    -- dvaja sporni nezavisle od limitu shares (max_shares_per_row moze byt 1)
    text = translate(tk.system_contested, key, _name(first.faction, fcfg, translate, "influence"), _pct(first.share),
      _name(second.faction, fcfg, translate, "influence"), _pct(second.share))
  elseif owner ~= nil then
    text = translate(tk.system_controlled, _name(owner, fcfg, translate, "owner"), key,
      _pct(sys.shares[owner]), _pct(threshold))
  else
    text = translate(tk.system_neutral, key, _pct(threshold))
  end
  local blockaded_by = {}
  local ids = blockaders or {}
  table.sort(ids)
  for i = 1, #ids do blockaded_by[i] = ids[i] end
  if #blockaded_by > 0 then
    local names = {}
    for i = 1, #blockaded_by do names[i] = _name(blockaded_by[i], fcfg, translate, "blockade") end
    text = text .. translate(tk.system_blockaded, table.concat(names, cfg.list_separator))
  end
  return { system_key = key, controller = owner, shares = shares, contested = contested,
    blockaded_by = blockaded_by, text = text }
end

-- Internal: riadky blokad, zoradene (dni do konca vzostupne, id)
local function _blockadeRows(events, day, state, fcfg, cfg, translate)
  local tk = cfg.text_keys
  local price = _pct(fcfg.effects.blockade_price_modifier)
  local rows = {}
  for i = 1, #events do
    local ev = events[i]
    if ev.type == "blockade" and sb2_faction_state.isInactive(state, ev.faction, fcfg) then
      -- blokada odstranenej/retired frakcie sa nezobrazuje (KI-008)
    elseif ev.type == "blockade" then
      sb2_util.require(type(ev.id) == "string", "faction view: blockade event without id")
      sb2_util.require(type(ev.regional_key) == "string", "faction view: blockade " .. ev.id .. " has no regional_key")
      local name = _name(ev.faction, fcfg, translate, "blockade " .. ev.id)
      local days_left = ev.expires_day - day
      local reason
      if ev.cause ~= nil then
        reason = translate(tk.blockade_reason, translate("faction.rule." .. tostring(ev.cause)))
      else
        reason = translate(tk.blockade_no_cause)
      end
      rows[#rows + 1] = { event_id = ev.id, faction = ev.faction, system_key = ev.regional_key,
        target_station = ev.target_station, days_left = days_left, cause = ev.cause,
        text = translate(tk.blockade_row, name, ev.regional_key, days_left, price), reason = reason }
    else
      error("[SB2] faction view: unknown faction event type '" .. tostring(ev.type) .. "' (" .. tostring(ev.id) .. ")")
    end
  end
  table.sort(rows, function(a, b)
    if a.days_left ~= b.days_left then return a.days_left < b.days_left end
    return a.event_id < b.event_id
  end)
  return rows
end

-- Internal: riadky vojen (dvojica raz; dni ako sb2_faction_economy._deriveWars)
local function _warRows(state, fcfg, cfg, translate)
  local tk = cfg.text_keys
  local max_days = fcfg.thresholds.max_war_days
  local price = _pct(fcfg.effects.war_global_modifier - 1)
  local seen, rows = {}, {}
  for _, id in ipairs(sb2_util.sortedKeys(state.factions)) do
    local enemy = state.factions[id].at_war_with
    if enemy ~= nil and (sb2_faction_state.isInactive(state, id, fcfg) or sb2_faction_state.isInactive(state, enemy, fcfg)) then
      -- vojna s neaktivnou frakciou sa nezobrazuje (KI-008)
    elseif enemy ~= nil then
      sb2_util.require(state.factions[enemy] ~= nil, "faction view: at_war_with of " .. id .. " is unknown faction '" .. tostring(enemy) .. "'")
      local a, b = id, enemy
      if b < a then a, b = b, a end
      local pair = a .. "_" .. b
      if not seen[pair] then
        seen[pair] = true
        local war_days = math.max(state.factions[a].war_days or 0, state.factions[b].war_days or 0)
        local days_left = math.max(max_days - war_days, 1)
        rows[#rows + 1] = { faction_a = a, faction_b = b, war_days = war_days, days_left = days_left,
          text = translate(tk.war_row, _name(a, fcfg, translate, "war"), _name(b, fcfg, translate, "war"),
            war_days, days_left, price),
          reason = translate(tk.war_reason, max_days) }
      end
    end
  end
  table.sort(rows, function(x, y)
    if x.days_left ~= y.days_left then return x.days_left < y.days_left end
    if x.faction_a ~= y.faction_a then return x.faction_a < y.faction_a end
    return x.faction_b < y.faction_b
  end)
  return rows
end

-- Internal: orezanie na limit; vrati pocet skrytych
local function _limit(rows, max)
  local hidden = 0
  while #rows > max do
    table.remove(rows)
    hidden = hidden + 1
  end
  return hidden
end

-- Public API (stable)
-- Postavi vsetky riadky frakcneho panelu pre den `day`.
-- state: sb2_faction_state (validuje sa); stations: zoznam { station_id, system_key |
-- world_coords } (universe.known_stations); fcfg: sb2_factions.config; cfg: viewConfig;
-- translate: sb2_i18n.t (alebo test stub).
-- Vrati { day, systems = {...}, blockades = {...}, wars = {...}, hidden = { systems,
-- blockades, wars }, hidden_texts = {...}, skipped_stations = n }.
-- systems[i]: { system_key, controller|nil, shares = {{faction,name,pct}}, contested,
--   blockaded_by = {faction ids}, text }
-- blockades[i]: { event_id, faction, system_key, target_station, days_left, cause, text, reason }
-- wars[i]: { faction_a, faction_b, war_days, days_left, text, reason }
-- Poradie: systemy contested_first (potom podla kluca) alebo podla kluca; blokady a vojny
-- podla dni do konca vzostupne. Plne deterministicke.
function sb2_faction_view.build(state, stations, day, fcfg, cfg, translate)
  sb2_util.require(type(translate) == "function", "faction view: translate function required")
  sb2_util.require(type(day) == "number", "faction view: day must be a number")
  sb2_util.require(type(stations) == "table", "faction view: stations must be a list")
  sb2_util.require(type(fcfg) == "table" and type(fcfg.factions) == "table" and type(fcfg.thresholds) == "table"
    and type(fcfg.thresholds.sphere_threshold) == "number" and type(fcfg.thresholds.max_war_days) == "number"
    and type(fcfg.effects) == "table" and type(fcfg.effects.blockade_price_modifier) == "number"
    and type(fcfg.effects.war_global_modifier) == "number",
    "faction view: factions config incomplete")
  sb2_faction_view.validateConfig(cfg)
  sb2_faction_state.validate(state)

  local events = sb2_faction_state.activeEvents(state, day)
  local systems, skipped = _systemShares(state, stations, fcfg)
  local by_system = _blockadesBySystem(events, state, fcfg)
  local rows = {}
  for _, key in ipairs(sb2_util.sortedKeys(systems)) do
    rows[#rows + 1] = _systemRow(key, systems[key], by_system[key], state, fcfg, cfg, translate)
  end
  if cfg.sort.systems == "contested_first" then
    table.sort(rows, function(a, b)
      if a.contested ~= b.contested then return a.contested end
      return a.system_key < b.system_key
    end)
  end
  local blockades = _blockadeRows(events, day, state, fcfg, cfg, translate)
  local wars = _warRows(state, fcfg, cfg, translate)
  local hidden = {
    systems = _limit(rows, cfg.limits.max_system_rows),
    blockades = _limit(blockades, cfg.limits.max_blockade_rows),
    wars = _limit(wars, cfg.limits.max_war_rows),
  }
  local hidden_texts = {}
  for _, k in ipairs({ "systems", "blockades", "wars" }) do
    if hidden[k] > 0 then hidden_texts[k] = translate(cfg.text_keys.hidden_more, hidden[k]) end
  end
  return { day = day, systems = rows, blockades = blockades, wars = wars, hidden = hidden,
    hidden_texts = hidden_texts, skipped_stations = skipped }
end

_G["sb2_faction_view"] = sb2_faction_view
return sb2_faction_view
