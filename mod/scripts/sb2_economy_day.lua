-- mod/scripts/sb2_economy_day.lua
-- Denny krok ekonomiky (economy-system.md 2.1/6.1, trade-flow-v01.md 2.3/2.4, influence 2.4).
-- Dva kroky: universeDay (jedna raz za den: konvoje + FIS, bez dotyku market stavov
-- nenacitanych svetov) a stationStep (lazy pri nacitani stanice: decay/catch-up DPS,
-- inbox, faction modifikatory, recompute, snapshot). Hodiny a storage backend sa injectuju.
-- Used by: engine glue M5 (universe day tick host), merchant hook, sb2_market
-- Performance: cold path (raz za herny den / pri nacitani stanice); nic per frame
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
local sb2_storage = sb2_load("sb2_storage")
local sb2_station = sb2_load("sb2_station")
local sb2_market_state = sb2_load("sb2_market_state")
local sb2_faction_state = sb2_load("sb2_faction_state")
local sb2_faction_rules = sb2_load("sb2_faction_rules")
local sb2_trade_flow = sb2_load("sb2_trade_flow")

local sb2_economy_day = {}

sb2_economy_day.CONFIG_PATH = "/configs/sb2_economy_day.config"
sb2_economy_day.ECONOMY_CONFIG_PATH = "/configs/sb2_economy.config"
sb2_economy_day.FACTIONS_CONFIG_PATH = "/configs/sb2_factions.config"
sb2_economy_day.TAGS_CONFIG_PATH = "/configs/sb2_economy_tags.config"

local CONFIG_FIELDS = {
  food_availability_divisor = 0.0001, faction_event_retention_days = 0,
  max_hook_events_per_day = 1, max_hook_inbox_per_station = 1,
}

-- Internal
local function _log(ctx, msg)
  if ctx and ctx.log then ctx.log("[SB2] economy_day: " .. msg) end
end

-- Public API (stable)
function sb2_economy_day.validateConfig(cfg)
  sb2_util.require(type(cfg) == "table", "economy day config must be a table")
  sb2_util.require(cfg.schema_version == 1, "economy day config schema_version must be 1")
  for name, minimum in pairs(CONFIG_FIELDS) do
    sb2_util.require(type(cfg[name]) == "number" and cfg[name] >= minimum,
      "economy day config: '" .. name .. "' must be a number >= " .. minimum)
  end
  for _, name in ipairs({ "food_category", "faction_state_key", "faction_state_type" }) do
    sb2_util.require(type(cfg[name]) == "string" and #cfg[name] > 0,
      "economy day config: '" .. name .. "' must be a non-empty string")
  end
  return true
end

-- Public API (stable)
-- Zlozi ctx zo vsetkych configov modu. overrides (volitelne) prepise polia ctx
-- (napr. log, faction_events, inactivity_threshold_days).
-- ctx = { day_cfg, ecfg (DPS), tfcfg (trade flow), tags, factions (FIS), log,
--         faction_events = fn(day, universe, faction_state) -> list|nil (volitelne),
--         inactivity_threshold_days (default z ecfg) }
function sb2_economy_day.buildContext(overrides)
  local ctx = {
    day_cfg = sb2_config.load(sb2_economy_day.CONFIG_PATH),
    ecfg = sb2_config.load(sb2_economy_day.ECONOMY_CONFIG_PATH),
    tfcfg = sb2_trade_flow.loadConfig(),
    tags = sb2_config.load(sb2_economy_day.TAGS_CONFIG_PATH),
    factions = sb2_config.load(sb2_economy_day.FACTIONS_CONFIG_PATH),
  }
  for k, v in pairs(overrides or {}) do ctx[k] = v end
  sb2_economy_day.validateContext(ctx)
  return ctx
end

-- Public API (stable)
function sb2_economy_day.validateContext(ctx)
  sb2_util.require(type(ctx) == "table", "ctx must be a table")
  sb2_economy_day.validateConfig(ctx.day_cfg)
  sb2_trade_flow.validateConfig(ctx.tfcfg)
  sb2_util.require(type(ctx.ecfg) == "table" and type(ctx.ecfg.inactivity_threshold_days) == "number",
    "ctx.ecfg (economy config) required")
  sb2_util.require(type(ctx.factions) == "table" and type(ctx.factions.factions) == "table",
    "ctx.factions (factions config) required")
  sb2_util.require(ctx.faction_events == nil or type(ctx.faction_events) == "function",
    "ctx.faction_events must be a function")
  return true
end

-- Public API (stable)
-- Hodiny: `clock` = pocet hernych dni od zaciatku sveta (cislo >= 0; engine glue
-- posle world.day() + world.timeOfDay()). Ekonomicky den = floor(clock).
function sb2_economy_day.dayFromClock(clock)
  sb2_util.require(type(clock) == "number" and clock == clock and clock >= 0 and clock < 1e9,
    "dayFromClock: clock must be a finite number >= 0, got " .. tostring(clock))
  return math.floor(clock)
end

-- Internal: prah neaktivity
local function _threshold(ctx)
  return ctx.inactivity_threshold_days or ctx.ecfg.inactivity_threshold_days
end

-- Internal: ctx pre sb2_trade_flow
local function _tfCtx(ctx, faction_state)
  return { cfg = ctx.tfcfg, tags = ctx.tags, factions = ctx.factions,
    faction_state = faction_state, log = ctx.log }
end

-- Public API (stable)
-- Novy faction state (frakcie z configu).
function sb2_economy_day.newFactionState(day, ctx)
  return sb2_faction_state.new(day, ctx.factions)
end

-- Public API (stable)
-- Zaregistruje stanicu v universe a zasadi pociatocny vplyv podla rasy. info ako
-- sb2_trade_flow.registerStation (world_coords, exports, export_items, home_race...).
function sb2_economy_day.registerStation(universe, faction_state, station_id, info, ctx)
  local rec = sb2_trade_flow.registerStation(universe, station_id, info)
  if faction_state ~= nil then
    sb2_faction_state.seedStation(faction_state, station_id, rec.home_race, ctx.factions)
  end
  return rec
end

-- Internal: pridanie eventu z hooku do hook-inboxu (limit, zahadzuje najstarsie)
local function _hookInboxAdd(universe, station_id, ev, ctx)
  local box = universe.station_event_inbox[station_id]
  if box == nil then box = {}; universe.station_event_inbox[station_id] = box end
  box[#box + 1] = ev
  while #box > ctx.day_cfg.max_hook_inbox_per_station do
    local oldest = 1
    for i = 2, #box do
      if box[i].day < box[oldest].day then oldest = i end
    end
    table.remove(box, oldest)
    _log(ctx, "info: event inbox of " .. station_id .. " over limit, dropped oldest")
  end
end

-- Internal: zvaliduje a rozhodi eventy z ctx.faction_events do hook-inboxov.
-- Event: { type, day, [station_id] (chyba = vsetky zname stanice), ...pole pre queueEvent }
local function _routeHookEvents(universe, events, ctx)
  if events == nil then return 0 end
  sb2_util.require(type(events) == "table", "faction_events hook must return a table or nil")
  sb2_util.require(#events <= ctx.day_cfg.max_hook_events_per_day,
    "faction_events hook returned " .. #events .. " events (max " .. ctx.day_cfg.max_hook_events_per_day .. ")")
  local count = 0
  for i = 1, #events do
    local ev = events[i]
    sb2_util.require(type(ev) == "table" and type(ev.type) == "string" and type(ev.day) == "number",
      "faction_events hook: event #" .. i .. " needs type (string) and day (number)")
    sb2_util.require(ev.station_id == nil or type(ev.station_id) == "string",
      "faction_events hook: event #" .. i .. " has bad station_id")
    if ev.station_id ~= nil then
      _hookInboxAdd(universe, ev.station_id, sb2_util.deepCopy(ev), ctx)
      count = count + 1
    else
      for s = 1, #universe.known_stations do
        _hookInboxAdd(universe, universe.known_stations[s].station_id, sb2_util.deepCopy(ev), ctx)
        count = count + 1
      end
    end
  end
  return count
end

-- Internal: doplni lazy polia universe (aditivne, bez migracie)
local function _ensureUniverse(universe)
  sb2_trade_flow.validateUniverse(universe)
  sb2_util.require(universe.economy_last_day == nil or type(universe.economy_last_day) == "number",
    "universe.economy_last_day must be a number")
  universe.known_stations = universe.known_stations or {}
  universe.trade_flows = universe.trade_flows or {}
  universe.station_inbox = universe.station_inbox or {}
  universe.next_convoy_seq = universe.next_convoy_seq or 1
  universe.station_event_inbox = universe.station_event_inbox or {}
  sb2_util.require(type(universe.station_event_inbox) == "table", "universe.station_event_inbox must be a table")
end

-- Internal: FIS context z universe (snapshoty, turnover, trade_presence), influence 2.4
local function _factionContext(universe, faction_state, day, ctx)
  local stations, presence = {}, {}
  local face = ctx.day_cfg.food_category
  local fids = sb2_util.sortedKeys(faction_state.factions)
  for i = 1, #universe.known_stations do
    local rec = universe.known_stations[i]
    local st = { turnover = rec.turnover or 0 }
    st.system_key = rec.system_key
    if st.system_key == nil and type(rec.world_coords) == "table" and #rec.world_coords >= 3 then
      st.system_key = sb2_station.systemKey(rec.world_coords)
    end
    st.world_coords = rec.world_coords
    local snap = rec.category_snapshot and rec.category_snapshot[face]
    if type(snap) == "number" then
      st.food_availability = sb2_util.clamp(snap / ctx.day_cfg.food_availability_divisor, 0, 1)
    end
    stations[rec.station_id] = st
    local row = nil
    for f = 1, #fids do
      local p = sb2_trade_flow.tradePresence(universe, fids[f], rec.station_id, day, ctx.tfcfg)
      if p > 0 then
        row = row or {}
        row[fids[f]] = p
      end
    end
    if row then presence[rec.station_id] = row end
  end
  return { stations = stations, trade_presence = presence }
end

-- Public API (stable)
-- Universe krok pre cielovy den `target_day` (cele cislo, z dayFromClock). Poradie
-- za kazdy den d v okne: (1) trade flow: refresh konvojov + scheduleDay (inbox eventy),
-- (2) FIS dayTick (vplyv + rozhodovaci strom nad snapshotmi/trade_presence),
-- (3) ctx.faction_events hook -> hook-inbox. Okno = najviac inactivity_threshold_days
-- poslednych dni; starsie zameskane dni sa preskocia (log raz). Idempotentne:
-- target_day <= economy_last_day = no-op. Prvy beh = iba target_day.
-- Vrati { ran = pocet odsimulovanych dni, skipped = pocet preskocenych, reason = nil|"already_done"|"clock_backwards",
--         convoys = nove konvoje, actions = FIS akcie posledneho dna }.
function sb2_economy_day.universeDay(universe, faction_state, target_day, ctx)
  sb2_economy_day.validateContext(ctx)
  sb2_util.require(type(target_day) == "number" and target_day == math.floor(target_day),
    "universeDay: target_day must be an integer")
  _ensureUniverse(universe)
  sb2_faction_state.validate(faction_state)
  local result = { ran = 0, skipped = 0, convoys = 0, actions = {} }
  local last = universe.economy_last_day
  if last ~= nil and target_day <= last then
    result.reason = (target_day == last) and "already_done" or "clock_backwards"
    if target_day < last then
      _log(ctx, "warning: clock went backwards (day " .. target_day .. " < last " .. last .. "), step ignored")
    end
    return result
  end
  last = last or (target_day - 1)
  local first = last + 1
  local threshold = _threshold(ctx)
  if target_day - last > threshold then
    first = target_day - threshold + 1
    result.skipped = first - (last + 1)
    _log(ctx, "info: inactivity catch-up, skipped days " .. (last + 1) .. ".." .. (first - 1))
  end
  local tfctx = _tfCtx(ctx, faction_state)
  for d = first, target_day do
    local made = sb2_trade_flow.scheduleDay(universe, d, tfctx)
    result.convoys = result.convoys + #made
    local fctx = _factionContext(universe, faction_state, d, ctx)
    result.actions = sb2_faction_rules.dayTick(faction_state, fctx, ctx.factions, d)
    sb2_faction_state.prune(faction_state, d, ctx.day_cfg.faction_event_retention_days)
    if ctx.faction_events then
      _routeHookEvents(universe, ctx.faction_events(d, universe, faction_state), ctx)
    end
    result.ran = result.ran + 1
  end
  universe.economy_last_day = target_day
  universe.current_day = target_day
  universe.trade_flow_last_day = target_day
  return result
end

-- Internal: sucet dennych obratov
local function _turnover(state)
  local sum = 0
  for _, v in pairs(state.daily_turnover) do sum = sum + v end
  return sum
end

-- Public API (stable)
-- Krok stanice pri nacitani sveta (aj opakovane v ten isty den = no-op):
-- (1) DPS advanceTo (decay, jitter, catch-up batch nad prah), (2) doruci trade flow
-- inbox, (3) doruci hook-inbox (faction eventy), (4) blokady/vojny z faction state
-- (toModifiers, label-set = idempotentne), (5) recomputeAll, (6) snapshot do universe
-- a turnover pre FIS. faction_state moze byt nil (potom bez bodu 4).
-- Vrati { days_advanced, delivered_trade, delivered_events }.
function sb2_economy_day.stationStep(universe, faction_state, market_state, target_day, ctx)
  sb2_economy_day.validateContext(ctx)
  sb2_util.require(type(target_day) == "number" and target_day == math.floor(target_day),
    "stationStep: target_day must be an integer")
  _ensureUniverse(universe)
  sb2_market_state.validate(market_state)
  local sid = market_state.station_id
  local rec = nil
  for i = 1, #universe.known_stations do
    if universe.known_stations[i].station_id == sid then rec = universe.known_stations[i] end
  end
  sb2_util.require(rec ~= nil, "stationStep: station not registered in universe: " .. sid)
  local out = { days_advanced = 0, delivered_trade = 0, delivered_events = 0 }

  if market_state.day_index < target_day then
    rec.turnover = _turnover(market_state)  -- obrat posledneho aktivneho dna pre FIS
  end
  out.days_advanced = sb2_market_state.advanceTo(market_state, target_day, ctx.ecfg, universe.world_seed)
  out.delivered_trade = sb2_trade_flow.deliverInbox(universe, market_state, target_day)

  local box = universe.station_event_inbox[sid]
  if box ~= nil and #box > 0 then
    for i = 1, #box do sb2_market_state.queueEvent(market_state, box[i]) end
    out.delivered_events = #box
    universe.station_event_inbox[sid] = nil
  end
  if faction_state ~= nil then
    local system_key = rec.system_key
    if system_key == nil then system_key = sb2_station.systemKey(rec.world_coords) end
    local mods = sb2_faction_state.toModifiers(faction_state, system_key, target_day, ctx.factions)
    for i = 1, #mods do sb2_market_state.queueEvent(market_state, mods[i]) end
  end
  sb2_market_state.applyPendingEvents(market_state, target_day)
  sb2_market_state.recomputeAll(market_state, ctx.ecfg)
  sb2_trade_flow.recordSnapshot(universe, market_state, target_day)
  return out
end

-- Public API (stable)
-- Nacita universe + faction state z backendu (migracie + backup). Vrati universe|nil, faction|nil.
function sb2_economy_day.load(backend, ctx, hooks)
  local universe = sb2_trade_flow.loadUniverse(backend, hooks)
  local faction = sb2_storage.loadState(backend, ctx.day_cfg.faction_state_key,
    ctx.day_cfg.faction_state_type, sb2_faction_state.SCHEMA_VERSION, hooks)
  if faction ~= nil then sb2_faction_state.validate(faction) end
  return universe, faction
end

-- Public API (stable)
function sb2_economy_day.save(backend, universe, faction_state, ctx)
  _ensureUniverse(universe)
  sb2_faction_state.validate(faction_state)
  sb2_trade_flow.saveUniverse(backend, universe)
  sb2_storage.saveState(backend, ctx.day_cfg.faction_state_key, faction_state)
end

-- Public API (stable)
-- Host krok: nacita stav z backendu (alebo vytvori novy so `world_seed` ak chyba;
-- stav bez druheho kusu je chyba), spusti universeDay pre den z hodin, ulozi iba ak
-- sa nieco odsimulovalo. Volaj z day tick hosta (iba host v co-ope).
-- Vrati result z universeDay (+ result.created = true pri novom svete).
function sb2_economy_day.runClock(backend, clock, ctx, world_seed, hooks)
  sb2_economy_day.validateContext(ctx)
  local day = sb2_economy_day.dayFromClock(clock)
  local universe, faction = sb2_economy_day.load(backend, ctx, hooks)
  local created = false
  if universe == nil and faction == nil then
    sb2_util.require(world_seed ~= nil and world_seed ~= "", "runClock: world_seed required for new universe")
    universe = sb2_trade_flow.newUniverse(world_seed, day)
    faction = sb2_economy_day.newFactionState(day, ctx)
    created = true
  end
  sb2_util.require(universe ~= nil and faction ~= nil,
    "runClock: universe and faction state out of sync in storage (one is missing), refusing to continue")
  local result = sb2_economy_day.universeDay(universe, faction, day, ctx)
  result.created = created
  if result.ran > 0 or created then
    sb2_economy_day.save(backend, universe, faction, ctx)
  end
  return result
end

_G["sb2_economy_day"] = sb2_economy_day
return sb2_economy_day
