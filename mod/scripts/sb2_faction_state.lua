-- mod/scripts/sb2_faction_state.lua
-- Universe stav frakcneho vplyvu (influence-system.md 2.1, 2.2, 2.4, 2.5, 4.2):
-- tabulka vplyvu per stanica, sfery, eventy (blokady, vojny), prevod eventov na
-- DPS modifikatory a status kontrakt sb2_faction_status pre UI.
-- Cisty modul nad tabulkami – ziadne engine API, testovatelny mimo hry.
-- Used by: sb2_faction_rules (day tick), buduci universe backend, sb2_market (toModifiers)
-- Performance: vsetko O(stanice x frakcie), bezi iba v day ticku / pri nacitani stanice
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

local sb2_faction_state = {}

sb2_faction_state.SCHEMA_VERSION = 1
-- Mocnost hracov (docs/player-power.md 4.1): firma je strana v tabulke vplyvu pod rezervovanym klucom.
-- Nie je to frakcia (ziadne pravidla R1-R6); id frakcii preto nesmu zacinat '@'.
sb2_faction_state.POWER_ID = "@co"

-- Public API (stable)
function sb2_faction_state.isPowerKey(id)
  return type(id) == "string" and id:sub(1, 1) == "@"
end

-- Public API (stable)
function sb2_faction_state.validateFactionIds(cfg)
  for faction_id in pairs(cfg.factions) do
    sb2_util.require(not sb2_faction_state.isPowerKey(faction_id),
      "factions config: faction id '" .. tostring(faction_id) .. "' must not start with '@' (reserved for player power)")
  end
  return true
end

-- Public API (stable)
-- Stanica drzana firmou (additivne pole state.power_owned, bez bumpu schemy). Zapisovatel stavu je FIS,
-- mocnost meni znacku iba cez tuto funkciu.
function sb2_faction_state.setPowerOwned(state, station_id, owned)
  sb2_util.require(type(station_id) == "string", "setPowerOwned: station_id required")
  if owned then
    state.power_owned = state.power_owned or {}
    state.power_owned[station_id] = true
  elseif state.power_owned ~= nil then
    state.power_owned[station_id] = nil
    if next(state.power_owned) == nil then state.power_owned = nil end
  end
end

-- Public API (stable)
-- Novy prazdny stav (4.2). Vsetky frakcie z configu dostanu zaznam.
function sb2_faction_state.new(day, cfg)
  local state = {
    schema_version = sb2_faction_state.SCHEMA_VERSION,
    day = day or 0,
    factions = {},
    influence = {},
    events = {},
    next_event_seq = 1,
    migration_history = {},
  }
  for _, faction_id in ipairs(sb2_util.sortedKeys(cfg.factions)) do
    state.factions[faction_id] = sb2_faction_state.newFaction()
  end
  return state
end

-- Public API (stable)
-- Je frakcia aktivna? Aktivna = je v configu a nie je retired v stave. Frakcia chybajuca
-- v stave (pridana do configu, este nezosuladena) je aktivna; reconcile ju doplni.
-- Pravidla, ekonomika a view pracuju iba s aktivnymi frakciami (KI-008).
function sb2_faction_state.isActive(state, faction_id, cfg)
  if type(faction_id) ~= "string" or cfg.factions[faction_id] == nil then return false end
  local f = state.factions and state.factions[faction_id]
  return not (f ~= nil and f.retired == true)
end

-- Public API (stable)
-- Frakcia, ktoru stav pozna, ale je neaktivna (odstranena z configu alebo retired).
-- Rozdiel oproti uplne neznamej frakcii (ta je chyba dat a spadne s "unknown faction").
function sb2_faction_state.isInactive(state, faction_id, cfg)
  return state.factions ~= nil and state.factions[faction_id] ~= nil
    and not sb2_faction_state.isActive(state, faction_id, cfg)
end

-- Public API (stable)
-- Zoradene id aktivnych frakcii v stave (pre cyklus pravidiel).
function sb2_faction_state.activeIds(state, cfg)
  local out = {}
  for _, id in ipairs(sb2_util.sortedKeys(state.factions)) do
    if sb2_faction_state.isActive(state, id, cfg) then out[#out + 1] = id end
  end
  return out
end

-- Internal: zapis do histórie zosuladenia (max 20 poslednych) a do logu
local RECONCILE_HISTORY_MAX = 20
local function _note(state, change, log)
  state.reconcile_history = state.reconcile_history or {}
  local h = state.reconcile_history
  h[#h + 1] = change
  while #h > RECONCILE_HISTORY_MAX do table.remove(h, 1) end
  if log then
    log(string.format("faction reconcile: %s %s (day %s, %s)", change.action, change.faction,
      tostring(change.day), tostring(change.reason)))
  end
end

-- Internal: ukonci vojny a blokady retired frakcie, bez straty historie
local function _endRetired(state, faction_id, day)
  local f = state.factions[faction_id]
  local enemy_id = f.at_war_with
  if enemy_id ~= nil then
    local enemy = state.factions[enemy_id]
    if enemy ~= nil and enemy.at_war_with == faction_id then
      enemy.at_war_with = nil
      enemy.war_days = 0
    end
  end
  f.at_war_with = nil
  f.war_days = 0
  f.aggression = 0
  f.planned_action, f.motivation, f.next_rule_preview, f.last_rule = nil, nil, nil, nil
  for i = 1, #state.events do
    local ev = state.events[i]
    if ev.type == "blockade" and ev.faction == faction_id and ev.expires_day > day then
      ev.expires_day = day
      ev.ended_by = "faction_retired"
    end
  end
end

-- Public API (stable)
-- Zosuladi ulozeny stav s configom frakcii (KI-008). Idempotentne, vola sa pri nacitani
-- stavu a na zaciatku kazdeho day ticku. (1) frakcia v configu bez zaznamu = novy default
-- zaznam; (2) frakcia v stave bez configu = retired (zaznam, vplyv a eventy ostavaju ako
-- historia, vojny a blokady sa ukoncia, retired_reason = "removed_from_config");
-- (3) retired frakcia, ktora sa v configu vratila = znovu aktivna (default stav).
-- Vracia zoznam zmien { faction, action = "added"|"retired"|"reactivated", day, reason };
-- log = volitelna funkcia(string). Schema ostava v1 (nove polia su volitelne).
function sb2_faction_state.reconcile(state, cfg, day, log)
  sb2_util.require(type(state) == "table" and type(state.factions) == "table", "reconcile: bad faction state")
  sb2_util.require(type(cfg) == "table" and type(cfg.factions) == "table", "reconcile: factions config required")
  day = day or state.day or 0
  local changes = {}
  local function record(id, action, reason)
    local c = { faction = id, action = action, day = day, reason = reason }
    changes[#changes + 1] = c
    _note(state, c, log)
  end
  for _, id in ipairs(sb2_util.sortedKeys(cfg.factions)) do
    local f = state.factions[id]
    if f == nil then
      state.factions[id] = sb2_faction_state.newFaction()
      record(id, "added", "present_in_config")
    elseif f.retired == true then
      state.factions[id] = sb2_faction_state.newFaction()
      record(id, "reactivated", "back_in_config")
    end
  end
  for _, id in ipairs(sb2_util.sortedKeys(state.factions)) do
    local f = state.factions[id]
    if cfg.factions[id] == nil and f.retired ~= true then
      _endRetired(state, id, day)
      f.retired = true
      f.retired_day = day
      f.retired_reason = "removed_from_config"
      record(id, "retired", "removed_from_config")
    end
  end
  return changes
end

-- Public API (stable)
function sb2_faction_state.newFaction()
  return {
    aggression = 0, hunger = 0, at_war_with = nil, war_days = 0,
    last_rule = nil, planned_action = nil, personality = nil, agenda = nil,
  }
end

-- Public API (stable)
-- Validacia schemy; chyba = error (no silent failures).
function sb2_faction_state.validate(state)
  sb2_util.require(type(state) == "table", "faction state is not a table")
  sb2_util.require(state.schema_version == sb2_faction_state.SCHEMA_VERSION,
    "faction state schema_version " .. tostring(state.schema_version) .. " != " .. sb2_faction_state.SCHEMA_VERSION)
  sb2_util.require(type(state.day) == "number", "faction state has no day")
  sb2_util.require(type(state.factions) == "table", "faction state has no factions")
  sb2_util.require(type(state.influence) == "table", "faction state has no influence")
  sb2_util.require(type(state.events) == "table", "faction state has no events")
  sb2_util.require(state.power_owned == nil or type(state.power_owned) == "table", "faction state: power_owned must be a table")
  for faction_id, f in pairs(state.factions) do
    sb2_util.require(type(f.aggression) == "number", "faction " .. faction_id .. " has no aggression")
    sb2_util.require(f.at_war_with == nil or type(f.at_war_with) == "string", "faction " .. faction_id .. " bad at_war_with")
  end
  return true
end

-- Public API (stable)
-- Frakcia podla rasy stanice (home_races v configu), nil ak ziadna.
function sb2_faction_state.factionForRace(race, cfg)
  if type(race) ~= "string" then return nil end
  for _, faction_id in ipairs(sb2_util.sortedKeys(cfg.factions)) do
    for _, home in ipairs(cfg.factions[faction_id].home_races or {}) do
      if home == race then return faction_id end
    end
  end
  return nil
end

-- Public API (stable)
-- Prve objavenie stanice: vplyv frakcie podla rasy = initial_influence_by_race.
-- Vracia true ak stanica bola nova.
function sb2_faction_state.seedStation(state, station_id, race, cfg)
  if state.influence[station_id] ~= nil then return false end
  state.influence[station_id] = {}
  local faction_id = sb2_faction_state.factionForRace(race, cfg)
  if faction_id then
    state.influence[station_id][faction_id] = cfg.initial_influence_by_race
    -- frakcia pridana do configu po vzniku stavu: zaznam doplni hned (KI-008)
    if state.factions[faction_id] == nil then
      state.factions[faction_id] = sb2_faction_state.newFaction()
    end
  end
  return true
end

-- Public API (stable)
-- Normalizacia (3.1): ak sucet > 1, proporcne skalovanie.
function sb2_faction_state.normalize(row)
  local total = 0
  for _, v in pairs(row) do total = total + v end
  if total > 1.0 then
    for k, v in pairs(row) do row[k] = v / total end
  end
  return row
end

-- Public API (stable)
-- Vlastnik sfery stanice: najvyssi vplyv >= sphere_threshold, remiza podla faction_id.
-- Iba NPC frakcie; na stanici drzanej firmou nema sferu nikto.
function sb2_faction_state.sphereOwner(state, station_id, cfg)
  if state.power_owned ~= nil and state.power_owned[station_id] then return nil end
  local row = state.influence[station_id]
  if row == nil then return nil end
  local best, best_value = nil, cfg.thresholds.sphere_threshold
  for _, faction_id in ipairs(sb2_util.sortedKeys(row)) do
    -- neaktivna (odstranena/retired) frakcia sfera nevlastni (KI-008)
    if sb2_faction_state.isPowerKey(faction_id) or not sb2_faction_state.isActive(state, faction_id, cfg) then
      -- preskocit
    elseif row[faction_id] > best_value or (row[faction_id] == best_value and best ~= nil and faction_id < best) then
      best, best_value = faction_id, row[faction_id]
    elseif row[faction_id] == best_value and best == nil and row[faction_id] >= cfg.thresholds.sphere_threshold then
      best = faction_id
    end
  end
  return best
end

-- Public API (stable)
-- Ako sphereOwner, ale vrati aj firmu (POWER_ID): pre UI mocnosti a buducu mapu.
function sb2_faction_state.sphereOwnerAny(state, station_id, cfg)
  if state.power_owned ~= nil and state.power_owned[station_id] then return sb2_faction_state.POWER_ID end
  local owner = sb2_faction_state.sphereOwner(state, station_id, cfg)
  local row = state.influence[station_id]
  local co = row and row[sb2_faction_state.POWER_ID]
  if co ~= nil and co >= cfg.thresholds.sphere_threshold and (owner == nil or co > row[owner]) then
    return sb2_faction_state.POWER_ID
  end
  return owner
end

-- Public API (stable)
-- Zoradeny zoznam stanic v sfere frakcie.
function sb2_faction_state.sphere(state, faction_id, cfg)
  local out = {}
  for _, station_id in ipairs(sb2_util.sortedKeys(state.influence)) do
    if sb2_faction_state.sphereOwner(state, station_id, cfg) == faction_id then
      out[#out + 1] = station_id
    end
  end
  return out
end

-- Public API (stable)
-- Aktivne eventy (expires_day > day), zoradene podla id.
function sb2_faction_state.activeEvents(state, day, event_type)
  local out = {}
  for i = 1, #state.events do
    local ev = state.events[i]
    if ev.expires_day > day and (event_type == nil or ev.type == event_type) then
      out[#out + 1] = ev
    end
  end
  table.sort(out, function(a, b) return a.id < b.id end)
  return out
end

-- Public API (stable)
-- Prida event s generovanym id; vracia ho.
function sb2_faction_state.addEvent(state, event)
  sb2_util.require(type(event.type) == "string", "addEvent: type required")
  sb2_util.require(type(event.expires_day) == "number", "addEvent: expires_day required")
  state.next_event_seq = state.next_event_seq or 1
  event.id = string.format("ev_%04d", state.next_event_seq)
  state.next_event_seq = state.next_event_seq + 1
  state.events[#state.events + 1] = event
  return event
end

-- Public API (stable)
-- Zmaze expirovane eventy starsie ako retention_days (default 7).
function sb2_faction_state.prune(state, day, retention_days)
  retention_days = retention_days or 7
  local keep = {}
  for i = 1, #state.events do
    local ev = state.events[i]
    if ev.expires_day > day - retention_days then keep[#keep + 1] = ev end
  end
  state.events = keep
end

-- Public API (stable)
-- Prevod eventov na DPS modifikatory pre stanicu (2.4). Vracia zoznam eventov
-- v tvare pre sb2_market_state.queueEvent: regional_event blockade_<f> (+0.30),
-- global_event war_<a>_<b> (x1.05), s expires_day. Deterministicke poradie.
function sb2_faction_state.toModifiers(state, system_key, day, cfg)
  local out = {}
  local blockades = sb2_faction_state.activeEvents(state, day, "blockade")
  for i = 1, #blockades do
    local ev = blockades[i]
    if ev.regional_key == system_key and sb2_faction_state.isActive(state, ev.faction, cfg) then
      out[#out + 1] = { type = "regional_event", label = "blockade_" .. ev.faction,
        magnitude = cfg.effects.blockade_price_modifier, categories = { "*" }, day = day, expires_day = ev.expires_day }
    end
  end
  local seen = {}
  for _, faction_id in ipairs(sb2_util.sortedKeys(state.factions)) do
    local enemy = state.factions[faction_id].at_war_with
    if enemy and state.factions[enemy] ~= nil and sb2_faction_state.isActive(state, faction_id, cfg)
        and sb2_faction_state.isActive(state, enemy, cfg) then
      local a, b = faction_id, enemy
      if b < a then a, b = b, a end
      local label = "war_" .. a .. "_" .. b
      if not seen[label] then
        seen[label] = true
        local expires = day + (cfg.thresholds.max_war_days - math.max(state.factions[a].war_days, state.factions[b].war_days or 0))
        out[#out + 1] = { type = "global_event", label = label,
          magnitude = cfg.effects.war_global_modifier, categories = { "*" }, day = day, expires_day = math.max(expires, day + 1) }
      end
    end
  end
  return out
end

-- Public API (stable)
-- Status kontrakt sb2_faction_status (2.5) pre UI; cita iba stav.
function sb2_faction_state.status(state, faction_id, cfg)
  local f = state.factions[faction_id]
  sb2_util.require(f ~= nil, "status: unknown faction " .. tostring(faction_id))
  return {
    faction_id = faction_id,
    state = { aggression = f.aggression, hunger = f.hunger, at_war_with = f.at_war_with, war_days = f.war_days },
    motivation = f.motivation or { rule = f.last_rule, inputs = {} },
    planned_action = f.planned_action,
    next_rule_preview = f.next_rule_preview,
    sphere = sb2_faction_state.sphere(state, faction_id, cfg),
  }
end

_G["sb2_faction_state"] = sb2_faction_state
return sb2_faction_state
