-- mod/scripts/sb2_faction_rules.lua
-- Rules-based frakcna AI v0.1 (influence-system.md 2.2, 2.3, 3.2, 3.3): zmena
-- vplyvu per day tick a rozhodovaci strom R1..R6. Deterministicke, bez PRNG.
-- Cisty modul: vstupy prichadzaju v `context` (agregaty z DPS, read-only), vystup
-- je zmeneny faction state + zoznam akcii. Nikdy nevola sb2_market_state (2.4).
-- Used by: universe day tick (M5/M8), testy
-- Performance: O(frakcie x stanice) raz za day tick, nie per frame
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

local sb2_budget = sb2_load("sb2_budget")
local sb2_util = sb2_load("sb2_util")
local fstate = sb2_load("sb2_faction_state")

local sb2_faction_rules = {}

-- Public API (stable)
-- Volitelny log hook: funkcia(string) pre hlasenia zosuladenia frakcii (default: ziadny).
sb2_faction_rules.log = nil

-- context (vsetko read-only, agregaty pripravi volajuci z DPS universe stavu):
-- {
--   stations = { [station_id] = { system_key = "system_1_2_3", world_coords = {x, y, z},
--                                 food_availability = 0..1 | nil, turnover = number } },
--   trade_presence = { [station_id] = { [faction_id] = 0..1 } }   -- volitelne
-- }

local function _dist(a, b)
  if type(a) ~= "table" or type(b) ~= "table" or #a < 2 or #b < 2 then return math.huge end
  return math.max(math.abs(a[1] - b[1]), math.abs(a[2] - b[2]))
end

-- Public API (stable)
-- Hunger frakcie (3.2): 1 - priemer food_availability cez stanice v sfere; bez dat 0.
function sb2_faction_rules.hunger(state, faction_id, context, cfg)
  local sphere = fstate.sphere(state, faction_id, cfg)
  local sum, n = 0, 0
  for i = 1, #sphere do
    local st = context.stations[sphere[i]]
    if st and type(st.food_availability) == "number" then
      sum = sum + sb2_util.clamp(st.food_availability, 0, 1)
      n = n + 1
    end
  end
  if n == 0 then return 0 end
  return 1 - sum / n
end

-- Internal: systemy v susedstve frakcie (3.3)
local function _neighbourhood(state, faction_id, context, cfg)
  local systems = {}
  local sphere = fstate.sphere(state, faction_id, cfg)
  for _, station_id in ipairs(sb2_util.sortedKeys(context.stations)) do
    local st = context.stations[station_id]
    for i = 1, #sphere do
      local own = context.stations[sphere[i]]
      if own and st and st.system_key and (sphere[i] == station_id or _dist(own.world_coords, st.world_coords) <= cfg.thresholds.neighbour_distance) then
        systems[st.system_key] = true
      end
    end
  end
  return systems
end

-- Internal: stanica po prelomenej blokade (bounty, docs/bounty-integration.md 3.3) je `blockade_until` dni v pokoji:
-- R4 ju nevyberie a R2 na nej nezalozi novu blokadu.
local function _cooled(state, station_id, day)
  local c = state.cooldowns and state.cooldowns[station_id]
  return c ~= nil and type(c.blockade_until) == "number" and c.blockade_until > day
end

-- Public API (stable)
-- Ciel blokady (3.3): stanica inej frakcie v susedstve s najvyssim turnover; nil ak ziadna.
function sb2_faction_rules.blockadeTarget(state, faction_id, context, cfg, day)
  local systems = _neighbourhood(state, faction_id, context, cfg)
  local blocked = {}
  for _, ev in ipairs(fstate.activeEvents(state, day, "blockade")) do
    blocked[ev.target_station] = true
  end
  for station_id in pairs(state.cooldowns or {}) do
    if _cooled(state, station_id, day) then blocked[station_id] = true end
  end
  local best = nil
  for _, station_id in ipairs(sb2_util.sortedKeys(context.stations)) do
    local st = context.stations[station_id]
    local owner = fstate.sphereOwner(state, station_id, cfg)  -- nil pre stanicu firmy: R4 ju nikdy nevyberie
    if owner ~= nil and owner ~= faction_id and st.system_key and systems[st.system_key] and not blocked[station_id] then
      local turnover = st.turnover or 0
      if best == nil or turnover > best.turnover or (turnover == best.turnover and station_id < best.station_id) then
        best = { station_id = station_id, turnover = turnover, owner = owner, system_key = st.system_key }
      end
    end
  end
  return best
end

-- Public API (stable)
-- Zmena vplyvu (2.2) pre vsetky stanice. Vracia pocet zmenenych stanic.
function sb2_faction_rules.updateInfluence(state, context, cfg, day)
  local w = cfg.weights
  local blockades = fstate.activeEvents(state, day, "blockade")
  local changed = 0
  for _, station_id in ipairs(sb2_util.sortedKeys(context.stations)) do
    sb2_budget.tick()
    local st = context.stations[station_id]
    local row = state.influence[station_id]
    if row == nil then row = {}; state.influence[station_id] = row end
    local owner = fstate.sphereOwner(state, station_id, cfg)
    for _, faction_id in ipairs(fstate.activeIds(state, cfg)) do
      local trade = 0
      if context.trade_presence and context.trade_presence[station_id] then
        trade = context.trade_presence[station_id][faction_id] or 0
      end
      local military = 0
      local penalty = 0
      for i = 1, #blockades do
        local ev = blockades[i]
        local target = context.stations[ev.target_station]
        if ev.co then
          -- blokada firmy (P1, docs/player-power.md 8.4 C6): vojensky vplyv NPC frakcii nedava; tlak na firmu
          -- pocita power modul (zdroj `besieged`), aby stanica padla obliehanim (5.2) a nie nahodou cez normalizaciu
        elseif ev.faction == faction_id then
          if ev.regional_key == st.system_key then
            military = 1.0
          elseif target and _dist(target.world_coords, st.world_coords) <= cfg.thresholds.neighbour_distance then
            military = math.max(military, 0.5)
          end
        elseif faction_id == owner and ev.regional_key == st.system_key
            and (day - ev.started_day) > cfg.thresholds.population_penalty_after_days then
          penalty = 1.0
        end
      end
      local delta = trade * w.w_trade + military * w.w_military - penalty * w.w_population
      if delta ~= 0 then
        row[faction_id] = sb2_util.clamp((row[faction_id] or 0) + delta, 0, 1)
        if row[faction_id] == 0 then row[faction_id] = nil end
        changed = changed + 1
      end
    end
    fstate.normalize(row)
  end
  return changed
end

-- Internal: truce after a peace (thresholds.peace_cooldown_days, optional): no new aggression, no new war
local function _truce(state, faction_id, cfg, day)
  local f = state.factions[faction_id]
  local days = cfg.thresholds.peace_cooldown_days or 0
  sb2_util.require(type(days) == "number" and days >= 0, "factions config: thresholds.peace_cooldown_days must be >= 0")
  return f ~= nil and type(f.peace_day) == "number" and day - f.peace_day < days
end

-- Internal: vytvori blokadu a pripadne vojnu
local function _blockade(state, faction_id, target, cfg, day, cause)
  local ev = fstate.addEvent(state, {
    type = "blockade", faction = faction_id, target_station = target.station_id,
    regional_key = target.system_key, started_day = day,
    expires_day = day + cfg.thresholds.blockade_days, cause = cause,
  })
  local victim = target.owner
  local victim_influence = (state.influence[target.station_id] or {})[victim] or 0
  local war = false
  -- obet musi byt aktivna frakcia so zaznamom v stave (KI-008), inak blokada bez vojny
  if victim and victim_influence >= cfg.thresholds.sphere_threshold and fstate.isActive(state, victim, cfg)
    and not _truce(state, victim, cfg, day) then
    state.factions[faction_id].at_war_with = victim
    state.factions[victim].at_war_with = faction_id
    war = true
  end
  return ev, war
end

-- Internal: mier medzi f a jej nepriatelom
local function _peace(state, faction_id, cfg, day)
  local f = state.factions[faction_id]
  local enemy_id = f.at_war_with
  for i = 1, #state.events do
    local ev = state.events[i]
    -- blokada stanice firmy (ev.co, docs/player-power.md 8.4) nie je sucastou vojny frakcii: mier ju nekonci
    if ev.type == "blockade" and not ev.co and (ev.faction == faction_id or ev.faction == enemy_id) and ev.expires_day > day then
      ev.expires_day = day
      ev.ended_by = "peace"
    end
  end
  for _, id in ipairs({ faction_id, enemy_id }) do
    local x = state.factions[id]
    if x then x.at_war_with = nil; x.aggression = 0; x.war_days = 0; x.peace_day = day end
  end
end

-- Public API (stable)
-- Rozhodovaci strom (2.3) pre jednu frakciu. Mutuje stav, vracia akciu:
-- { rule = "R4", type = "BLOCKADE", target = station_id | nil, expires_day = n | nil }
function sb2_faction_rules.evaluate(state, faction_id, context, cfg, day)
  local f = state.factions[faction_id]
  sb2_util.require(f ~= nil and fstate.isActive(state, faction_id, cfg),
    "evaluate: faction '" .. tostring(faction_id) .. "' is not active (unknown or retired)")
  local th = cfg.thresholds
  f.hunger = sb2_faction_rules.hunger(state, faction_id, context, cfg)
  local inputs = { hunger = f.hunger, hunger_threshold = th.hunger_threshold, aggression = f.aggression,
    at_war_with = f.at_war_with, war_days = f.war_days, max_war_days = th.max_war_days }
  local action, preview

  if f.at_war_with ~= nil and f.war_days >= th.max_war_days then
    action = { rule = "R1", type = "PEACE", target = f.at_war_with }
    _peace(state, faction_id, cfg, day)
    preview = { rule = "R6", var = "hunger", op = "<=", value = th.hunger_threshold }
  elseif f.at_war_with ~= nil then
    local enemy_hub = nil
    for _, station_id in ipairs(fstate.sphere(state, f.at_war_with, cfg)) do
      local st = context.stations[station_id]
      if st and (enemy_hub == nil or (st.turnover or 0) > enemy_hub.turnover) then
        enemy_hub = { station_id = station_id, turnover = st.turnover or 0, system_key = st.system_key, owner = f.at_war_with }
      end
    end
    local existing = nil
    for _, ev in ipairs(fstate.activeEvents(state, day, "blockade")) do
      if ev.faction == faction_id and enemy_hub and ev.target_station == enemy_hub.station_id then existing = ev end
    end
    if existing then
      existing.expires_day = math.max(existing.expires_day, day + th.blockade_days)
    elseif enemy_hub and not _cooled(state, enemy_hub.station_id, day) then
      _blockade(state, faction_id, enemy_hub, cfg, day, "R2")
    else
      enemy_hub = nil  -- hub je v pokoji po prelomenej blokade: vojna pokracuje bez novej blokady
    end
    action = { rule = "R2", type = "CONTINUE_WAR", target = enemy_hub and enemy_hub.station_id or nil,
      expires_day = enemy_hub and (day + th.blockade_days) or nil }
    preview = { rule = "R1", var = "war_days", op = ">=", value = th.max_war_days, day = day + (th.max_war_days - f.war_days) }
  else
    -- R4 pred R3: inak by hladna frakcia zvysovala agresiu az po aggression_cap
    -- a blockade_threshold by nemal zmysel (influence-system.md 2.3, poznamka k poradiu).
    local target = nil
    if f.aggression >= th.blockade_threshold then
      target = sb2_faction_rules.blockadeTarget(state, faction_id, context, cfg, day)
    end
    if target then
      local ev, war = _blockade(state, faction_id, target, cfg, day, "R4")
      action = { rule = "R4", type = "BLOCKADE", target = target.station_id, expires_day = ev.expires_day, war = war }
      preview = war and { rule = "R2", var = "at_war_with", op = "~=", value = "nil" }
        or { rule = "R5", var = "hunger", op = "<=", value = th.hunger_threshold }
    elseif f.hunger > th.hunger_threshold and f.aggression < th.aggression_cap
      and not _truce(state, faction_id, cfg, day) then
      f.aggression = f.aggression + 1
      action = { rule = "R3", type = "RAISE_AGGRESSION" }
      if f.aggression >= th.blockade_threshold then
        preview = { rule = "R4", var = "target", op = "exists" }
      else
        preview = { rule = "R4", var = "aggression", op = ">=", value = th.blockade_threshold,
          day = day + (th.blockade_threshold - f.aggression) }
      end
    elseif f.aggression > 0 and f.hunger <= th.hunger_threshold then
      f.aggression = f.aggression - 1
      action = { rule = "R5", type = "CALM_DOWN" }
      preview = { rule = "R6", var = "aggression", op = "==", value = 0, day = day + f.aggression }
    else
      action = { rule = "R6", type = "HOLD" }
      if f.hunger > th.hunger_threshold and _truce(state, faction_id, cfg, day) then
        local ends = f.peace_day + th.peace_cooldown_days
        preview = { rule = "R3", var = "day", op = ">=", value = ends, day = ends }
      else
        preview = { rule = "R3", var = "hunger", op = ">", value = th.hunger_threshold }
      end
    end
  end

  f.last_rule = action.rule
  f.motivation = { rule = action.rule, inputs = inputs }
  f.planned_action = { type = action.type, target = action.target, expires_day = action.expires_day or (day + 1) }
  f.next_rule_preview = preview
  return action
end

local EXTERNAL_RING = 128

-- Public API (stable)
-- Externe upravy od Bounty Integration (docs/bounty-integration.md 3.4): FIS je jediny zapisovatel faction_state, bounty modul
-- iba pocita CO sa ma stat. external = { reports = { { id, event_adjustments = { {event_id, strength_delta, cooldown_days,
-- cause} }, influence_deltas = { {station_id, faction, delta} }, aggression_deltas = { {faction, delta} },
-- war_day_bonus = { {faction, enemy, days} }, iba mocnost (item.power): blockades = { {faction, station_id, regional_key,
-- days, cause} }, end_blockades = { {faction, station_id?, cause} } } } }. Kazdy report sa aplikuje najviac raz (kruhovy zoznam
-- state.external_applied: prezije aj opakovany krok po padu medzi ulozenim stavov). Vrati
-- { broken = { {event_id, faction, station, cause} }, war = { {faction, enemy, days} }, skipped = {id},
--   co_blockades = { {event_id, faction, station} } | nil }.
function sb2_faction_rules.applyExternal(state, external, cfg, day)
  local applied = { broken = {}, war = {}, skipped = {} }
  if type(external) ~= "table" or type(external.reports) ~= "table" then return applied end
  state.external_applied = state.external_applied or {}
  local done = {}
  for i = 1, #state.external_applied do done[state.external_applied[i]] = true end
  for _, item in ipairs(external.reports) do
    if item.id ~= nil and done[item.id] then
      applied.skipped[#applied.skipped + 1] = item.id
    else
      for _, adj in ipairs(item.event_adjustments or {}) do
        for i = 1, #state.events do
          local ev = state.events[i]
          if ev.id == adj.event_id and ev.type == "blockade" and ev.expires_day > day then
            ev.strength = (ev.strength or 1.0) + adj.strength_delta
            if ev.strength <= 0.0001 then
              ev.strength = 0
              ev.expires_day, ev.ended_by, ev.cause_end = day, "bounty", adj.cause
              state.cooldowns = state.cooldowns or {}
              state.cooldowns[ev.target_station] = { blockade_until = day + (adj.cooldown_days or 0) }
              applied.broken[#applied.broken + 1] = { event_id = ev.id, faction = ev.faction, station = ev.target_station,
                cause = adj.cause }
            end
          end
        end
      end
      for _, d in ipairs(item.influence_deltas or {}) do
        local row = state.influence[d.station_id]
        local allowed = fstate.isActive(state, d.faction, cfg)
        -- firma (@co, docs/player-power.md 4.1.1) iba z reportu mocnosti (item.power); stanica bez riadku ho dostane
        if fstate.isPowerKey(d.faction) then
          allowed = item.power == true and d.faction == fstate.POWER_ID
          if allowed and row == nil then row = {}; state.influence[d.station_id] = row end
          if not allowed and sb2_faction_rules.log and state.power_warn_day ~= day then
            state.power_warn_day = day
            sb2_faction_rules.log("warning: influence delta for '" .. tostring(d.faction) .. "' dropped (day "
              .. tostring(day) .. "), player power is not enabled")
          end
        end
        if row ~= nil and allowed then
          row[d.faction] = sb2_util.clamp((row[d.faction] or 0) + d.delta, 0, 1)
          if row[d.faction] == 0 then row[d.faction] = nil end
          fstate.normalize(row)
        end
      end
      -- blokady stanic firmy z reakcii frakcii (docs/player-power.md 8.4, iba report mocnosti): FIS ostava jediny
      -- zapisovatel eventov; ta ista blokada sa iba predlzi
      for _, b in ipairs(item.power == true and item.blockades or {}) do
        if fstate.isActive(state, b.faction, cfg) and type(b.station_id) == "string" and type(b.days) == "number" then
          local found = nil
          for i = 1, #state.events do
            local ev = state.events[i]
            if ev.type == "blockade" and ev.faction == b.faction and ev.target_station == b.station_id and ev.expires_day > day then
              found = ev
            end
          end
          if found ~= nil then
            found.expires_day = math.max(found.expires_day, day + b.days)
          else
            found = fstate.addEvent(state, { type = "blockade", faction = b.faction, target_station = b.station_id,
              regional_key = b.regional_key, started_day = day, expires_day = day + b.days, cause = b.cause, co = true })
          end
          applied.co_blockades = applied.co_blockades or {}
          applied.co_blockades[#applied.co_blockades + 1] = { event_id = found.id, faction = b.faction, station = b.station_id }
        end
      end
      for _, b in ipairs(item.power == true and item.end_blockades or {}) do
        for i = 1, #state.events do
          local ev = state.events[i]
          if ev.type == "blockade" and ev.co and ev.faction == b.faction and ev.expires_day > day
              and (b.station_id == nil or ev.target_station == b.station_id) then
            ev.expires_day, ev.ended_by = day, b.cause or "peace"
          end
        end
      end
      for _, a in ipairs(item.aggression_deltas or {}) do
        local f = state.factions[a.faction]
        if f ~= nil and fstate.isActive(state, a.faction, cfg) then
          f.aggression = sb2_util.clamp(f.aggression + a.delta, 0, cfg.thresholds.aggression_cap)
        end
      end
      for _, w in ipairs(item.war_day_bonus or {}) do
        local fa, fb = state.factions[w.faction], state.factions[w.enemy]
        if fa ~= nil and fb ~= nil and fa.at_war_with == w.enemy and fb.at_war_with == w.faction then
          fa.war_days, fb.war_days = fa.war_days + w.days, fb.war_days + w.days
          applied.war[#applied.war + 1] = { faction = w.faction, enemy = w.enemy, days = w.days }
        end
      end
      if item.id ~= nil then
        state.external_applied[#state.external_applied + 1] = item.id
        done[item.id] = true
      end
    end
  end
  while #state.external_applied > EXTERNAL_RING do table.remove(state.external_applied, 1) end
  return applied
end

-- Public API (stable)
-- Cely day tick FIS: vplyv, potom strom pre kazdu frakciu v poradi faction_id,
-- war_days++, prune. Vracia { [faction_id] = action } a druhou hodnotou vysledok applyExternal (alebo nil).
-- `external` (volitelne) = upravy od Bounty Integration, aplikuju sa pred zmenou vplyvu a rozhodovacim stromom.
function sb2_faction_rules.dayTick(state, context, cfg, day, external)
  sb2_util.require(type(context) == "table" and type(context.stations) == "table", "dayTick: context.stations required")
  state.day = day
  -- zosuladenie s configom (KI-008): nove frakcie dostanu zaznam, odstranene sa retirnu
  -- a ich vojny/blokady sa ukoncia; dovod ide do state.reconcile_history
  fstate.reconcile(state, cfg, day, sb2_faction_rules.log)
  local applied = nil
  if external ~= nil then applied = sb2_faction_rules.applyExternal(state, external, cfg, day) end
  for station_id, c in pairs(state.cooldowns or {}) do
    if type(c.blockade_until) ~= "number" or c.blockade_until <= day then state.cooldowns[station_id] = nil end
  end
  sb2_faction_rules.updateInfluence(state, context, cfg, day)
  local actions = {}
  local ids = fstate.activeIds(state, cfg)
  for i = 1, #ids do
    local f = state.factions[ids[i]]
    if f.at_war_with ~= nil then f.war_days = f.war_days + 1 end
  end
  for i = 1, #ids do
    sb2_budget.tick()
    actions[ids[i]] = sb2_faction_rules.evaluate(state, ids[i], context, cfg, day)
  end
  fstate.prune(state, day)
  return actions, applied
end

_G["sb2_faction_rules"] = sb2_faction_rules
return sb2_faction_rules
