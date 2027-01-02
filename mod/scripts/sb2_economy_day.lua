-- mod/scripts/sb2_economy_day.lua
-- Denny krok ekonomiky (economy-system.md 2.1/6.1, trade-flow-v01.md 2.3/2.4, influence 2.4).
-- Dva kroky: universeDay (jedna raz za den: konvoje + FIS, bez dotyku market stavov
-- nenacitanych svetov) a krok stanice (lazy pri nacitani stanice: decay/catch-up DPS,
-- inbox, faction modifikatory, recompute, snapshot). Krok stanice je rozdeleny na
-- prepareDelivery (universe strana) -> stationStepWorld (world strana, market stav) ->
-- commitDelivery (universe strana), aby universe a market stav mohli zit v roznych
-- kontextoch (m4 doc 2.0.4); stationStep ostava ako ich kompozicia (S-C, testy).
-- Hodiny (sb2_economy_clock) a storage backend sa injectuju.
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

local sb2_budget = sb2_load("sb2_budget")
local sb2_util = sb2_load("sb2_util")
local sb2_config = sb2_load("sb2_config")
local sb2_storage = sb2_load("sb2_storage")
local sb2_station = sb2_load("sb2_station")
local sb2_market_state = sb2_load("sb2_market_state")
local sb2_faction_state = sb2_load("sb2_faction_state")
local sb2_faction_rules = sb2_load("sb2_faction_rules")
local sb2_trade_flow = sb2_load("sb2_trade_flow")
local sb2_economy_clock = sb2_load("sb2_economy_clock")
local sb2_supply = sb2_load("sb2_supply")
local sb2_chains = sb2_load("sb2_chains")
local sb2_convoy_risk = sb2_load("sb2_convoy_risk")

local sb2_economy_day = {}

sb2_economy_day.CONFIG_PATH = "/configs/sb2_economy_day.config"
sb2_economy_day.ECONOMY_CONFIG_PATH = "/configs/sb2_economy.config"
sb2_economy_day.FACTIONS_CONFIG_PATH = "/configs/sb2_factions.config"
sb2_economy_day.TAGS_CONFIG_PATH = "/configs/sb2_economy_tags.config"

local CONFIG_FIELDS = {
  food_availability_divisor = 0.0001, faction_event_retention_days = 0,
  max_hook_events_per_day = 1, max_hook_inbox_per_station = 1,
  max_inbox_total = 1, max_clock_step_seconds = 0.0001, host_update_delta = 1,
  day_slice_budget_ms = 0.0001, catchup_step_seconds = 0.0001, delivered_ids_max = 1, outbound_max_neighbors = 0,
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
    -- prahy `result.notable` (Galaxy Event Log, docs/event-log.md): pocita ich krok stanice
    notable_cfg = sb2_config.load("/configs/sb2_event_log.config").thresholds,
    supply_cfg = sb2_supply.config(),
    -- design rules of industrial chains (universe side: production cut; a bad file is an error)
    chain_rules = sb2_chains.rules(),
  }
  for k, v in pairs(overrides or {}) do ctx[k] = v end
  -- chybny sb2_escort.config vypne riziko aj straty (hlasna chyba), ekonomika bezi dalej
  if ctx.escort_cfg == nil then
    local ok, res = pcall(sb2_convoy_risk.loadConfig)
    if ok then
      ctx.escort_cfg = res
    else
      local msg = "[SB2_ESCORT] error: convoy risk and losses disabled: " .. tostring(res)
      if ctx.log then ctx.log(msg) elseif sb then sb.logError((msg:gsub("%%", "%%%%"))) end
    end
  end
  sb2_economy_day.validateContext(ctx)
  return ctx
end

-- Public API (stable)
function sb2_economy_day.validateContext(ctx)
  sb2_util.require(type(ctx) == "table", "ctx must be a table")
  sb2_economy_day.validateConfig(ctx.day_cfg)
  sb2_trade_flow.validateConfig(ctx.tfcfg)
  sb2_supply.validateConfig(ctx.supply_cfg)
  sb2_util.require(type(ctx.ecfg) == "table" and type(ctx.ecfg.inactivity_threshold_days) == "number",
    "ctx.ecfg (economy config) required")
  sb2_util.require(type(ctx.factions) == "table" and type(ctx.factions.factions) == "table",
    "ctx.factions (factions config) required")
  sb2_faction_state.validateFactionIds(ctx.factions)
  sb2_util.require(ctx.faction_events == nil or type(ctx.faction_events) == "function",
    "ctx.faction_events must be a function")
  sb2_util.require(ctx.event_sink == nil or type(ctx.event_sink) == "function",
    "ctx.event_sink must be a function")
  -- Bounty Integration (docs/bounty-integration.md 3.4): beforeFaction(day, universe, faction_state) -> external|nil
  -- (pred FIS), afterFaction(day, universe, faction_state, applied) -> hook eventy|nil (po FIS); volane ako metody (self = ctx.bounty)
  sb2_util.require(ctx.bounty == nil or (type(ctx.bounty) == "table" and type(ctx.bounty.beforeFaction) == "function"
    and type(ctx.bounty.afterFaction) == "function"), "ctx.bounty needs beforeFaction and afterFaction functions")
  -- Zmluvy na dodavky (docs/delivery-contracts.md): rovnaky tvar ako ctx.bounty + watchFor(station_id)
  sb2_util.require(ctx.contracts == nil or (type(ctx.contracts) == "table" and type(ctx.contracts.beforeFaction) == "function"
    and type(ctx.contracts.afterFaction) == "function" and type(ctx.contracts.watchFor) == "function"),
    "ctx.contracts needs beforeFaction, afterFaction and watchFor functions")
  -- Mocnost hracov (docs/player-power.md): beforeFaction -> external (vplyv @co), afterFaction po FIS
  sb2_util.require(ctx.power == nil or (type(ctx.power) == "table" and type(ctx.power.beforeFaction) == "function"
    and type(ctx.power.afterFaction) == "function"), "ctx.power needs beforeFaction and afterFaction functions")
  -- Utok na stanicu (docs/station-assault.md 8.6): 2c a 3b po mocnosti
  sb2_util.require(ctx.assault == nil or (type(ctx.assault) == "table" and type(ctx.assault.beforeFaction) == "function"
    and type(ctx.assault.afterFaction) == "function"), "ctx.assault needs beforeFaction and afterFaction functions")
  -- Galakticke sektory (docs/named-sectors.md 7.1): krok 3c po mocnosti
  sb2_util.require(ctx.sectors == nil or (type(ctx.sectors) == "table" and type(ctx.sectors.newDayJob) == "function"
    and type(ctx.sectors.finishDay) == "function"), "ctx.sectors needs newDayJob and finishDay functions")
  -- Reputacia (docs/faction-reputation.md 8): denny krok a urovne pre dorucenia stanic
  -- Orbitalne udalosti (docs/orbital-events.md 4.1): dayStep(day, universe, faction_state, info)
  sb2_util.require(ctx.orbital == nil or (type(ctx.orbital) == "table" and type(ctx.orbital.dayStep) == "function"),
    "ctx.orbital needs a dayStep function")
  sb2_util.require(ctx.reputation == nil or (type(ctx.reputation) == "table" and type(ctx.reputation.afterFaction) == "function"
    and type(ctx.reputation.tiersFor) == "function"), "ctx.reputation needs afterFaction and tiersFor functions")
  sb2_util.require(ctx.notable_cfg == nil or (type(ctx.notable_cfg) == "table"
    and type(ctx.notable_cfg.price_shock_pct) == "number" and type(ctx.notable_cfg.player_pressure_pct) == "number"
    and type(ctx.notable_cfg.max_notable) == "number"), "ctx.notable_cfg needs price_shock_pct, player_pressure_pct, max_notable")
  return true
end

-- Public API (stable)
-- Hodiny: `clock` = pocet ekonomickych dni od zaciatku vesmiru (cislo >= 0). Produkcne
-- ho dava sb2_economy_clock (odohrany cas, universe.clock_seconds / tick_realtime_seconds),
-- NIE world.day() (to je per svet, m4 doc 2.0.3). Ekonomicky den = floor(clock).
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
    faction_state = faction_state, log = ctx.log, risk_cfg = ctx.escort_cfg, gang_sources = ctx.gang_sources,
    forecast = ctx.forecast, escort_cover = ctx.power ~= nil and type(ctx.power.fleetEscortCover) == "function"
      and function(c, d) return ctx.power:fleetEscortCover(c, d) end or nil }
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
  ev.eid = sb2_trade_flow.nextEventId(universe)
  box[#box + 1] = ev
  while #box > ctx.day_cfg.max_hook_inbox_per_station do
    local oldest = 1
    for i = 2, #box do
      if box[i].day < box[oldest].day then oldest = i end
    end
    table.remove(box, oldest)
    sb2_trade_flow.noteInboxDrop(universe, station_id, 1, ev.day)
    _log(ctx, "info: event inbox of " .. station_id .. " over limit, dropped oldest")
  end
end

-- Internal: host firmy s odlozenym zapisom (Host:batch / Host:commit, docs/trading-company.md 5.6) alebo nil
local function _batchCompany(ctx)
  local co = ctx.company
  if type(co) == "table" and type(co.batch) == "function" and type(co.commit) == "function" then return co end
  return nil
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
  sb2_util.require(universe.economy_last_day == nil or type(universe.economy_last_day) == "number",
    "universe.economy_last_day must be a number")
  sb2_trade_flow.ensureUniverse(universe)
end

-- Internal: FIS context z universe (snapshoty, turnover, trade_presence), influence 2.4
local function _factionContext(universe, faction_state, day, ctx)
  local stations, presence = {}, {}
  local face = ctx.day_cfg.food_category
  local fids = sb2_util.sortedKeys(faction_state.factions)
  local shares = sb2_trade_flow.presenceByStation(universe, day, ctx.tfcfg)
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
    local share = shares[rec.station_id] or {}
    sb2_budget.tick()
    for f = 1, #fids do
      local p = share[fids[f]] or 0
      if p > 0 then
        row = row or {}
        row[fids[f]] = p
      end
    end
    if row then presence[rec.station_id] = row end
  end
  return { stations = stations, trade_presence = presence }
end

-- Internal: external reporty bounty a zmluv v pevnom poradi (bounty prve)
local function _mergeExternal(a, b)
  if a == nil then return b end
  if b == nil then return a end
  local reports = {}
  for _, list in ipairs({ a.reports or {}, b.reports or {} }) do
    for i = 1, #list do reports[#reports + 1] = list[i] end
  end
  return { reports = reports }
end

-- Public API (stable)
-- Cenovy event do hook-inboxu jednej stanice (dodavka zmluvy); dorucenie ide beznou cestou prepare/commit.
function sb2_economy_day.addHookEvent(universe, station_id, ev, ctx)
  _ensureUniverse(universe)
  sb2_util.require(type(ev) == "table" and type(ev.type) == "string" and type(ev.day) == "number",
    "addHookEvent: event needs type and day")
  _hookInboxAdd(universe, station_id, sb2_util.deepCopy(ev), ctx)
end

-- Internal: prazdna sada hookov pre predpoved (universeDay s ctx.forecast)
local NO_HOOKS = {}

-- Internal: krok 3c: kazda jednotka cez sb2_budget.pcall (hlavne vlakno, medzi jednotkami sa moze rezat)
local function _sectorDay(universe, faction_state, day, ctx, last)
  local ok, job = sb2_budget.pcall(ctx.sectors.newDayJob, ctx.sectors, day, universe, faction_state, last)
  local i = 1
  while ok and job ~= nil and i <= #job.units do
    local uok, uerr = sb2_budget.pcall(job.units[i])
    if not uok then ok, job = false, uerr end
    i = i + 1
  end
  if ok and job ~= nil then ok, job = sb2_budget.pcall(ctx.sectors.finishDay, ctx.sectors, job) end
  if not ok then _log(ctx, "error: sector step failed on day " .. day .. ": " .. tostring(job)) end
end

-- Public API (stable)
-- Universe krok pre cielovy den `target_day` (cele cislo, z dayFromClock). Poradie
-- za kazdy den d v okne: (1) trade flow: refresh konvojov + scheduleDay (inbox eventy),
-- (2) FIS dayTick (vplyv + rozhodovaci strom nad snapshotmi/trade_presence),
-- (3) ctx.faction_events hook -> hook-inbox; volitelne ctx.bounty: efekty bounty tesne pred FIS (external) a ponuky +
-- cenove eventy tesne po FIS (docs/bounty-integration.md 3.4). Okno = najviac inactivity_threshold_days
-- poslednych dni; starsie zameskane dni sa preskocia (log raz). Idempotentne:
-- target_day <= economy_last_day = no-op. Prvy beh = iba target_day.
-- Vrati { ran = pocet odsimulovanych dni, skipped = pocet preskocenych, reason = nil|"already_done"|"clock_backwards",
--         convoys = nove konvoje, actions = FIS akcie posledneho dna,
--         inbox_dropped = eventy zahodene globalnym stropom inboxov (aj v universe.inbox_dropped),
--         arrivals / departures / active_convoys / inbox_total = suhrn konvojov k cielovemu dnu (M7),
--         day = posledny odsimulovany den, pending = dni okna, ktore este ostavaju }.
-- opts = { max_days = n } (volitelne): odsimuluje najviac n dni okna a economy_last_day nastavi na posledny
-- z nich; dalsie volanie s rovnakym cielom pokracuje (host: jeden den na jeden beh).
function sb2_economy_day.universeDay(universe, faction_state, target_day, ctx, opts)
  sb2_economy_day.validateContext(ctx)
  sb2_util.require(type(target_day) == "number" and target_day == math.floor(target_day),
    "universeDay: target_day must be an integer")
  _ensureUniverse(universe)
  sb2_faction_state.validate(faction_state)
  local max_days = opts ~= nil and opts.max_days or nil
  sb2_util.require(max_days == nil or (type(max_days) == "number" and max_days >= 1 and max_days == math.floor(max_days)),
    "universeDay: max_days must be an integer >= 1")
  local result = { ran = 0, skipped = 0, convoys = 0, actions = {}, inbox_dropped = 0, pending = 0 }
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
  -- predpoved (ctx.forecast, almanach) nikdy nespusta hooky hostitelov: tie menia zivy stav, pisu do storage a
  -- do Dennika (KI-082); tienovy ctx ich aj odstrihava (sb2_almanac._shadowCtx), toto je druha poistka
  local hooks = ctx.forecast == nil and ctx or NO_HOOKS
  local tfctx = _tfCtx(ctx, faction_state)
  tfctx.add_hook_event = function(station_id, ev) sb2_economy_day.addHookEvent(universe, station_id, ev, ctx) end
  result.lost = 0
  local stop_day = target_day
  if max_days ~= nil then stop_day = math.min(target_day, first + max_days - 1) end
  for d = first, stop_day do
    local made, delayed, lost = sb2_trade_flow.scheduleDay(universe, d, tfctx)
    result.convoys = result.convoys + #made
    result.lost = result.lost + #lost
    -- dostupnost kazdej znamej stanice (aj nenacitanej): spotreba, vyroba, konvoje, blokady (KI-021)
    sb2_supply.universeDay(universe, faction_state, d, ctx)
    sb2_budget.tick()
    local first_event_seq = faction_state.next_event_seq or 1
    local fctx = _factionContext(universe, faction_state, d, ctx)
    -- (2) bounty efekty pred FIS (iba pocita CO sa ma stat, faction_state meni vyhradne FIS); chyba bounty ekonomiku nezastavi
    local external = nil
    -- kazdy hook zacina cerstvy rez (hook je nedelitelny); tienovy krok bez hookov nereze navyse
    if hooks.bounty or hooks.contracts or hooks.power then sb2_budget.cut() end
    if hooks.bounty ~= nil then
      local bok, bres = sb2_budget.pcall(hooks.bounty.beforeFaction, hooks.bounty, d, universe, faction_state)
      if bok then external = bres else _log(ctx, "error: bounty effects step failed on day " .. d .. ": " .. tostring(bres)) end
    end
    if hooks.contracts ~= nil then
      local cok, cres = sb2_budget.pcall(hooks.contracts.beforeFaction, hooks.contracts, d, universe, faction_state)
      if cok then external = _mergeExternal(external, cres)
      else _log(ctx, "error: contract effects step failed on day " .. d .. ": " .. tostring(cres)) end
    end
    if hooks.power ~= nil then
      local pok, pres = sb2_budget.pcall(hooks.power.beforeFaction, hooks.power, d, universe, faction_state)
      if pok then external = _mergeExternal(external, pres)
      else _log(ctx, "error: player power step (before factions) failed on day " .. d .. ": " .. tostring(pres)) end
    end
    if hooks.assault ~= nil then
      local aok, ares = sb2_budget.pcall(hooks.assault.beforeFaction, hooks.assault, d, universe, faction_state)
      if aok then external = _mergeExternal(external, ares)
      else _log(ctx, "error: station assault step (before factions) failed on day " .. d .. ": " .. tostring(ares)) end
    end
    sb2_budget.tick()
    local applied
    result.actions, applied = sb2_faction_rules.dayTick(faction_state, fctx, ctx.factions, d, external)
    sb2_faction_state.prune(faction_state, d, ctx.day_cfg.faction_event_retention_days)
    if hooks.power then sb2_budget.cut() end
    -- (3b) mocnost: prevzatie/strata, uroven, prijem; pred zmluvami (tie uz vidia nove vlastnictvo)
    if hooks.power ~= nil then
      -- riadky knihy firmy (clo, sprava, udrzba flotily, ...) sa zapisu naraz v samostatnej jednotke nizsie
      local co = _batchCompany(ctx)
      local pok, pres
      if co ~= nil then pok, pres = sb2_budget.pcall(co.batch, co, hooks.power.afterFaction, hooks.power, d, universe, faction_state)
      else pok, pres = sb2_budget.pcall(hooks.power.afterFaction, hooks.power, d, universe, faction_state) end
      if not pok then
        _log(ctx, "error: player power step failed on day " .. d .. ": " .. tostring(pres))
      elseif pres ~= nil then
        -- cenove eventy mocnosti (clo firmy, docs/player-power.md 6.1) rovnakou cestou ako bounty
        local rok, rerr = sb2_budget.pcall(_routeHookEvents, universe, pres, ctx)
        if not rok then _log(ctx, "error: player power price events not routed on day " .. d .. ": " .. tostring(rerr)) end
      end
      -- jeden zapis firmy za den, vlastny rez (hlavne vlakno, pred ulozenim dna a stavu mocnosti)
      if co ~= nil and co.pending then
        sb2_budget.cut()
        local cok, cerr = sb2_budget.pcall(co.commit, co)
        if not cok then _log(ctx, "error: company ledger rows of day " .. d .. " not saved: " .. tostring(cerr)) end
      end
    end
    -- (3b) utok na stanicu: nepokoje, vzbura, reakcie frakcii, cenove eventy bojov a nepokojov
    if hooks.assault ~= nil then
      local aok, ares = sb2_budget.pcall(hooks.assault.afterFaction, hooks.assault, d, universe, faction_state)
      if not aok then
        _log(ctx, "error: station assault step failed on day " .. d .. ": " .. tostring(ares))
      elseif ares ~= nil then
        local rok, rerr = sb2_budget.pcall(_routeHookEvents, universe, ares, ctx)
        if not rok then _log(ctx, "error: station assault price events not routed on day " .. d .. ": " .. tostring(rerr)) end
      end
    end
    -- (3c) sektory: suhrn nad novym vplyvom a vlastnictvom; po jednotkach (rezy), chyba = vcerajsie hodnoty;
    -- predpoved ich nepocita (hysterezia, historia a Dennik su zivy stav, KI-082)
    if hooks.sectors ~= nil then _sectorDay(universe, faction_state, d, ctx, d == target_day) end
    -- (4) bounty ponuky + cenove eventy po FIS (hook-inbox rovnako ako ctx.faction_events)
    if hooks.bounty ~= nil then
      local aok, ares = sb2_budget.pcall(hooks.bounty.afterFaction, hooks.bounty, d, universe, faction_state, applied)
      if aok then
        local rok, rerr = sb2_budget.pcall(_routeHookEvents, universe, ares, ctx)
        if not rok then _log(ctx, "error: bounty price events not routed on day " .. d .. ": " .. tostring(rerr)) end
      else
        _log(ctx, "error: bounty contracts step failed on day " .. d .. ": " .. tostring(ares))
      end
    end
    -- (4b) orbitalne udalosti: po konvojoch a FIS, pred zmluvami; predpoved (almanach) ich nevytvara
    if hooks.orbital ~= nil then
      local ook, oerr = sb2_budget.pcall(hooks.orbital.dayStep, hooks.orbital, d, universe, faction_state,
        { lost = lost, catchup = d < target_day })
      if not ook then _log(ctx, "error: orbital events step failed on day " .. d .. ": " .. tostring(oerr)) end
    end
    -- (5) zmluvy na dodavky: za FIS a bounty; nove zmluvy iba v poslednom dni okna
    if hooks.contracts ~= nil then
      local cok, cres = sb2_budget.pcall(hooks.contracts.afterFaction, hooks.contracts, d, universe, faction_state, applied,
        { last = d == target_day })
      if not cok then _log(ctx, "error: contract step failed on day " .. d .. ": " .. tostring(cres)) end
    end
    -- (6) reputacia: za zmluvami a bounty (cita uzavrete zmluvy, frontu a mier z akcii); chyba ekonomiku nezastavi
    if hooks.reputation ~= nil then
      local rok, rerr = sb2_budget.pcall(hooks.reputation.afterFaction, hooks.reputation, d, universe, faction_state, applied, result.actions)
      if not rok then _log(ctx, "error: reputation step failed on day " .. d .. ": " .. tostring(rerr)) end
    end
    -- (6b) zakazky zo stavu (docs/quests-bosses-arenas.md 3.3): za zmluvami, bounty a reputaciou
    if hooks.jobs ~= nil then
      local jok, jerr = sb2_budget.pcall(hooks.jobs.afterFaction, hooks.jobs, d, universe, faction_state, { last = d == target_day })
      if not jok then _log(ctx, "error: job step failed on day " .. d .. ": " .. tostring(jerr)) end
    end
    if hooks.faction_events then
      _routeHookEvents(universe, hooks.faction_events(d, universe, faction_state), ctx)
    end
    if hooks.event_sink then sb2_budget.cut() end
    -- Event Log: akcie KAZDEHO simulovaneho dna (nie iba posledneho); chyba sinku nezastavi ekonomiku
    if hooks.event_sink then
      local info = { day = d, actions = result.actions, faction_state = faction_state, universe = universe,
        first_event_seq = first_event_seq, convoys = made, delayed = delayed, lost = lost }
      if d == first and result.skipped > 0 then info.skipped = { from = last + 1, to = first - 1 } end
      local sok, serr = sb2_budget.pcall(hooks.event_sink, info)
      if not sok then _log(ctx, "error: event sink failed on day " .. d .. ": " .. tostring(serr)) end
    end
    -- globalny strop inboxov (m4 doc 2.2): jednou za den, zahodene sa pocitaju a loguju
    sb2_budget.tick()
    result.inbox_dropped = result.inbox_dropped
      + sb2_trade_flow.enforceInboxCap(universe, ctx.day_cfg.max_inbox_total, { log = ctx.log, day = d })
    result.ran = result.ran + 1
  end
  universe.economy_last_day = stop_day
  universe.current_day = stop_day
  universe.trade_flow_last_day = stop_day
  result.day, result.pending = stop_day, target_day - stop_day
  -- suhrn konvojov pre jednoriadkovy log dna (M7): arriving = prave dnes, active = este na ceste
  local sum = sb2_trade_flow.summary(universe, stop_day)
  result.arrivals, result.departures, result.active_convoys = sum.arriving, sum.departing, sum.active
  result.inbox_total = sb2_trade_flow.inboxTotal(universe)
  return result
end

-- Internal: sucet dennych obratov
local function _turnover(state)
  local sum = 0
  for _, v in pairs(state.daily_turnover) do sum = sum + v end
  return sum
end

-- Internal: najde zaznam stanice v universe (error ak chyba)
local function _stationRec(universe, sid, who)
  for i = 1, #universe.known_stations do
    if universe.known_stations[i].station_id == sid then return universe.known_stations[i] end
  end
  error("[SB2] " .. who .. ": station not registered in universe: " .. tostring(sid))
end

-- Internal: eventy inboxu podla zoznamu eid (poradie inboxu); chybajuce eid sa preskocia
local function _eventsByEid(box, eids)
  local want, out = {}, {}
  for i = 1, #eids do want[eids[i]] = true end
  for i = 1, #(box or {}) do
    if box[i].eid ~= nil and want[box[i].eid] then out[#out + 1] = sb2_util.deepCopy(box[i]) end
  end
  return out
end

-- Internal: dovod konvoja pre UI (M7): trade event s `partner` dostane `reason` {key, params}
-- ("convoy arrived from <X>" / "convoy left for <X>"). Text sa sklada az pri doruceni (nie v
-- inboxe, aby sa nenafukoval ulozny stav); meno = display_name partnera, inak jeho id.
local function _convoyReasons(universe, events)
  for i = 1, #events do
    local ev = events[i]
    if type(ev.partner) == "string" and ev.reason == nil
      and (ev.type == "trade_flow_arrival" or ev.type == "trade_flow_departure") then
      local name = ev.partner
      for s = 1, #universe.known_stations do
        local rec = universe.known_stations[s]
        if rec.station_id == ev.partner then name = rec.display_name or rec.station_id; break end
      end
      ev.reason = { key = ev.type == "trade_flow_arrival" and "econ_convoy.arrival" or "econ_convoy.departure",
        params = { { value = name } } }
    end
  end
  return events
end

-- Internal: eid zoznam inboxu (prideli eid starym eventom bez neho)
local function _eidsOf(universe, box)
  local eids = {}
  for i = 1, #(box or {}) do
    if box[i].eid == nil then box[i].eid = sb2_trade_flow.nextEventId(universe) end
    eids[#eids + 1] = box[i].eid
  end
  return eids
end

-- Public API (stable)
-- Universe strana kroku stanice: zbalí doruceni pre stanicu a den. Zmrazi (persistuje)
-- mnozinu inbox eventov do universe.pending_deliveries[station_id] s delivery_id
-- "<station>#<seq>"; opakovane volanie pred commitDelivery (stratena odpoved) vrati
-- TO ISTE doruceni (novsie eventy cakaju na dalsie), takze world strana ho moze
-- deduplikovat. Bez eventov: delivery_id = nil, nic sa nepersistuje (idempotentne).
-- faction_mods sa pocitaju vzdy cerstve pre `day` (label-set = idempotentne).
-- Vrati { delivery_id, station_id, day, world_seed, trade_events, hook_events,
--         faction_mods, ack_outbound, resumed }.
function sb2_economy_day.prepareDelivery(universe, faction_state, station_id, day, ctx)
  sb2_economy_day.validateContext(ctx)
  sb2_util.require(type(day) == "number" and day == math.floor(day), "prepareDelivery: day must be an integer")
  _ensureUniverse(universe)
  local rec = _stationRec(universe, station_id, "prepareDelivery")
  local pend = universe.pending_deliveries[station_id]
  local trade_eids, hook_eids, id
  if pend ~= nil then
    trade_eids, hook_eids, id = pend.trade or {}, pend.hook or {}, pend.id
  else
    trade_eids = _eidsOf(universe, universe.station_inbox[station_id])
    hook_eids = _eidsOf(universe, universe.station_event_inbox[station_id])
    if #trade_eids + #hook_eids > 0 then
      local seq = (universe.delivery_seq[station_id] or 0) + 1
      universe.delivery_seq[station_id] = seq
      id = station_id .. "#" .. seq
      universe.pending_deliveries[station_id] = { id = id, trade = trade_eids, hook = hook_eids }
    end
  end
  local mods = {}
  if faction_state ~= nil then
    local system_key = rec.system_key
    if system_key == nil then system_key = sb2_station.systemKey(rec.world_coords) end
    mods = sb2_faction_state.toModifiers(faction_state, system_key, day, ctx.factions)
  end
  local contracts_open = nil
  if ctx.contracts ~= nil then
    local wok, watch = pcall(ctx.contracts.watchFor, ctx.contracts, station_id)
    if wok then contracts_open = watch else _log(ctx, "error: contract watch failed for " .. station_id .. ": " .. tostring(watch)) end
  end
  local rep_tiers = nil
  if ctx.reputation ~= nil and faction_state ~= nil then
    local tok, tiers = pcall(ctx.reputation.tiersFor, ctx.reputation, station_id, faction_state)
    if tok then rep_tiers = tiers else _log(ctx, "error: reputation tiers failed for " .. station_id .. ": " .. tostring(tiers)) end
  end
  -- osobne riadky mocnosti (docs/player-power.md 6.5): zlava clenov na stanici firmy, clo frakcie proti firme
  local power_rows = nil
  if ctx.power ~= nil and type(ctx.power.rowsFor) == "function" and faction_state ~= nil then
    local pok, rows = pcall(ctx.power.rowsFor, ctx.power, station_id, faction_state)
    if pok then power_rows = rows else _log(ctx, "error: player power rows failed for " .. station_id .. ": " .. tostring(rows)) end
  end
  -- firemne stráže a uradnik namiesto frakcnych (station-assault.md 6.1, content-v05.md): iba stanica firmy
  if power_rows ~= nil and power_rows.home ~= nil and ctx.assault ~= nil and type(ctx.assault.presenceRow) == "function" then
    local cok, co = pcall(ctx.assault.presenceRow, ctx.assault, station_id)
    if cok then power_rows.co = co else _log(ctx, "error: company presence row failed for " .. station_id .. ": " .. tostring(co)) end
  end
  return {
    rep_tiers = rep_tiers, rep_rev = rec.rep_rev, power_rows = power_rows,
    -- contract_rev ide vzdy (aj pri vypnutych zmluvach bez zoznamu), inak by ack nedobehol a host dorucoval dokola
    contracts_open = contracts_open, contract_rev = rec.contract_rev,
    delivery_id = id, station_id = station_id, day = day, world_seed = universe.world_seed,
    trade_events = _convoyReasons(universe, _eventsByEid(universe.station_inbox[station_id], trade_eids)),
    hook_events = _eventsByEid(universe.station_event_inbox[station_id], hook_eids),
    faction_mods = mods, supply = rec.availability and sb2_util.deepCopy(rec.availability) or nil, ack_outbound = universe.outbound_acked[station_id] or 0, resumed = pend ~= nil,
    chain = { exports = rec.exports and sb2_util.deepCopy(rec.exports) or nil,
      cut = rec.chain_cut and sb2_util.deepCopy(rec.chain_cut) or nil,
      cause = rec.chain_cause and sb2_util.deepCopy(rec.chain_cause) or nil },
  }
end

-- Internal: ceny a hracsky tlak pred dnovym krokom (pre result.notable); tlak sa pri kroku nuluje
local function _priceSnapshot(market_state)
  local snap = {}
  for name, item in pairs(market_state.items) do
    snap[name] = { price = item.last_final_price, pressure = item.player_pressure or 0, player = item.pressure_player }
  end
  return snap
end

-- Internal: pozoruhodne zmeny pre Event Log: skok ceny >= price_shock_pct a hracsky tlak
-- >= player_pressure_pct; zoradene podla |pct| (potom druh, item), najviac max_notable.
-- Polozka { kind = "price_shock"|"player_pressure", item, pct, reason?, player? } (player ak ho vie obchod:
-- item.pressure_player pred dnovym krokom, KI-018); smer tlaku je znamienko pct (kupa = +, predaj = -).
local function _notable(market_state, before, cfg)
  local list = {}
  for _, name in ipairs(sb2_util.sortedKeys(market_state.items)) do
    local item, old = market_state.items[name], before[name]
    if old ~= nil then
      if old.price > 0 and item.last_final_price ~= nil then
        local pct = (item.last_final_price - old.price) / old.price * 100
        if math.abs(pct) >= cfg.price_shock_pct then
          local reasons = item.top_reasons_cache or {}
          list[#list + 1] = { kind = "price_shock", item = name, pct = sb2_util.round(pct),
            reason = reasons[1] and reasons[1].label or "supply_demand" }
        end
      end
      if math.abs(old.pressure * 100) >= cfg.player_pressure_pct then
        list[#list + 1] = { kind = "player_pressure", item = name, pct = sb2_util.round(old.pressure * 100),
          player = type(old.player) == "string" and old.player or nil }
      end
    end
  end
  table.sort(list, function(a, b)
    local x, y = math.abs(a.pct), math.abs(b.pct)
    if x ~= y then return x > y end
    if a.kind ~= b.kind then return a.kind < b.kind end
    return a.item < b.item
  end)
  while #list > cfg.max_notable do list[#list] = nil end
  return list
end

-- Public API (stable)
-- World strana kroku stanice: bezi nad market stavom, nepotrebuje universe ani faction
-- state. (1) validacia eventov, (2) DPS advanceTo, (3) trade eventy + applyPending,
-- (4) hook eventy, (5) faction modifikatory, (6) recompute, (7) delivery_id do
-- delivered_ids, (8) potvrdenie outbound eventov. Ak delivery_id uz je v
-- market_state.delivered_ids, eventy sa NEaplikuju (duplicate = true), ostatok je
-- idempotentny. Vrati result pre commitDelivery:
-- { station_id, delivery_id, day, days_advanced, delivered_trade, delivered_events,
--   duplicate, turnover|nil, snapshot, outbound_events (nepotvrdene, s seq) }.
function sb2_economy_day.stationStepWorld(market_state, delivery, day, ctx)
  sb2_economy_day.validateContext(ctx)
  sb2_util.require(type(day) == "number" and day == math.floor(day), "stationStepWorld: day must be an integer")
  sb2_market_state.validate(market_state)
  sb2_util.require(type(delivery) == "table" and delivery.station_id == market_state.station_id,
    "stationStepWorld: delivery is for a different station than market_state " .. tostring(market_state.station_id))
  local trade, hook = delivery.trade_events or {}, delivery.hook_events or {}
  for i = 1, #trade do
    local ev = trade[i]
    sb2_util.require(type(ev.type) == "string" and type(ev.item) == "string"
      and type(ev.magnitude) == "number" and type(ev.day) == "number",
      "stationStepWorld: malformed trade event for " .. market_state.station_id)
  end
  local duplicate = delivery.delivery_id ~= nil and sb2_market_state.hasDelivered(market_state, delivery.delivery_id)
  if duplicate then _log(ctx, "info: duplicate delivery " .. delivery.delivery_id .. " ignored (already applied)") end
  local out = { station_id = market_state.station_id, delivery_id = delivery.delivery_id, day = day,
    days_advanced = 0, delivered_trade = 0, delivered_events = 0, duplicate = duplicate }
  if market_state.day_index < day then out.turnover = _turnover(market_state) end
  local before = (ctx.notable_cfg ~= nil and not duplicate and market_state.day_index < day)
    and _priceSnapshot(market_state) or nil
  -- industrial chains: yesterday's input factors, read BEFORE the day advances (one day of lag per step)
  local chains = ctx.chains or sb2_chains.runtime()
  local chain_prev = market_state.day_index < day and sb2_chains.snapshot(market_state, chains, ctx.ecfg) or nil
  out.days_advanced = sb2_market_state.advanceTo(market_state, day, ctx.ecfg, delivery.world_seed,
    ctx.jitter == false and { jitter = false } or nil)
  if delivery.chain ~= nil then
    -- value, not increment: a repeated delivery is harmless
    market_state.chain_station = sb2_util.deepCopy(delivery.chain)
  end
  sb2_supply.setBase(market_state, delivery.supply)  -- hodnota, nie prirastok: opakovanie je neskodne
  if not duplicate then
    for i = 1, #trade do sb2_market_state.queueEvent(market_state, trade[i]) end
    if #trade > 0 then sb2_market_state.applyPendingEvents(market_state, day) end
    for i = 1, #hook do sb2_market_state.queueEvent(market_state, hook[i]) end
    out.delivered_trade, out.delivered_events = #trade, #hook
  end
  if delivery.contracts_open ~= nil then
    -- hodnota, nie prirastok: opakovane dorucenie je neskodne
    out.watch_changed = sb2_market_state.setContractWatch(market_state, delivery.contracts_open) or nil
  end
  out.contract_rev = delivery.contract_rev
  -- reputacia: urovne sa nahradzaju celé (nil / bez vlastnika = ziadne); zmena zneplatni cache obchodnikov
  if sb2_market_state.setRepTiers(market_state, delivery.rep_tiers) then out.watch_changed = true end
  out.rep_rev = delivery.rep_rev
  if sb2_market_state.setPowerRows(market_state, delivery.power_rows) then out.watch_changed = true end
  local mods = delivery.faction_mods or {}
  for i = 1, #mods do sb2_market_state.queueEvent(market_state, mods[i]) end
  sb2_market_state.applyPendingEvents(market_state, day)
  sb2_market_state.recomputeAll(market_state, ctx.ecfg)
  local function recompute(name) sb2_market_state.recomputeItem(market_state, name, ctx.ecfg) end
  if chain_prev ~= nil then
    sb2_chains.apply(market_state, chains, ctx.ecfg, chain_prev, recompute)
  elseif not chains.active then
    for _, name in ipairs(sb2_chains.clear(market_state)) do recompute(name) end
  end
  sb2_market_state.recordHistory(market_state)
  if delivery.delivery_id ~= nil and not duplicate then
    local pruned = sb2_market_state.markDelivered(market_state, delivery.delivery_id, ctx.day_cfg.delivered_ids_max)
    if pruned > 0 then _log(ctx, "info: delivered_ids pruned " .. pruned .. " oldest ids on " .. market_state.station_id) end
  end
  out.outbound_events = sb2_market_state.pendingOutbound(market_state, delivery.ack_outbound or 0)
  out.snapshot = sb2_trade_flow.computeSnapshot(market_state)
  out.player_stock = sb2_supply.playerStock(market_state)
  if before ~= nil then
    local notable = _notable(market_state, before, ctx.notable_cfg)
    if #notable > 0 then out.notable = notable end
  end
  return out
end

-- Internal: najblizsi susedia stanice (Chebyshev v X/Y <= max_route_distance, zoradene
-- (vzdialenost, id)), najviac outbound_max_neighbors; stanice bez suradnic nie su susedia
local function _neighbors(universe, rec, ctx)
  local a = rec.world_coords
  if type(a) ~= "table" or type(a[1]) ~= "number" or type(a[2]) ~= "number" then return {} end
  local list = {}
  for i = 1, #universe.known_stations do
    local o = universe.known_stations[i]
    local b = o.world_coords
    if o ~= rec and type(b) == "table" and type(b[1]) == "number" and type(b[2]) == "number" then
      local dist = math.max(math.abs(a[1] - b[1]), math.abs(a[2] - b[2]))
      if dist <= ctx.tfcfg.max_route_distance then list[#list + 1] = { id = o.station_id, dist = dist } end
    end
  end
  table.sort(list, function(x, y)
    if x.dist ~= y.dist then return x.dist < y.dist end
    return x.id < y.id
  end)
  local out = {}
  for i = 1, math.min(#list, ctx.day_cfg.outbound_max_neighbors) do out[i] = list[i].id end
  return out
end

-- Internal: outbound eventy zdroja -> regional_event do hook-inboxov susedov
-- (economy 6.2/6.3; event je zuzeny na item cez `items`). Potvrdene seq sa nepresmeruju znova.
local function _routeOutbound(universe, rec, events, ctx)
  local sid = rec.station_id
  local acked = universe.outbound_acked[sid] or 0
  table.sort(events, function(x, y) return x.seq < y.seq end)
  local routed, top = 0, acked
  for i = 1, #events do
    local ev = events[i]
    sb2_util.require(type(ev.seq) == "number" and type(ev.item) == "string" and type(ev.magnitude) == "number"
      and type(ev.day) == "number" and type(ev.expires_day) == "number"
      and (ev.type == "extreme_glut" or ev.type == "extreme_scarcity"),
      "commitDelivery: malformed outbound event from " .. sid)
    if ev.seq > acked then
      local targets = _neighbors(universe, rec, ctx)
      for n = 1, #targets do
        _hookInboxAdd(universe, targets[n], { type = "regional_event", label = ev.type .. "_" .. sid,
          magnitude = ev.magnitude, day = ev.day, expires_day = ev.expires_day, categories = { "*" },
          items = { ev.item }, source_station = sid, outbound_seq = ev.seq,
          -- dovod pre UI (KI-007): world-derived station id obsahuje "_", label sa neda rozdelit
          reason = { key = "econ_spill." .. ev.type, params = { { value = rec.display_name or sid } } } }, ctx)
        routed = routed + 1
      end
      if #targets == 0 then _log(ctx, "info: " .. ev.type .. " from " .. sid .. " has no neighbors, not routed") end
      if ev.seq > top then top = ev.seq end
    end
  end
  if top > acked then universe.outbound_acked[sid] = top end
  return routed
end

-- Internal: { [category] = number } from the world side; a bad entry is logged and skipped
local function _categoryNumbers(value, what, station_id, ctx)
  local out = {}
  for category, v in pairs(value) do
    if type(category) == "string" and #category > 0 and type(v) == "number" and v == v
      and v > -math.huge and v < math.huge then
      out[category] = v
    else
      _log(ctx, "error: commitDelivery: bad " .. what .. "." .. tostring(category) .. " = " .. tostring(v)
        .. " from " .. station_id .. ", entry skipped")
    end
  end
  return out
end

-- Internal: the world snapshot only has categories its market sells; keep the universe view complete
local function _mergeSnapshot(rec, snapshot, ctx)
  if type(snapshot) ~= "table" then return snapshot end
  local out = {}
  for category, v in pairs(rec.category_snapshot or {}) do out[category] = v end
  for category, a in pairs(rec.availability or {}) do
    out[category] = sb2_supply.level(a, rec.player_stock and rec.player_stock[category], ctx.supply_cfg)
  end
  for category, v in pairs(_categoryNumbers(snapshot, "snapshot", rec.station_id, ctx)) do out[category] = v end
  return out
end

-- Public API (stable)
-- Universe strana po kroku sveta: vymaze z inboxov PRESNE eventy zmrazeneho doruceni
-- (novsie ostavaju), zapise snapshot a obrat, presmeruje outbound eventy susedom a
-- potvrdi ich. Idempotentne (opakovany commit = no-op); commit s cudzim delivery_id
-- (ine nez zmrazene) je chyba.
function sb2_economy_day.commitDelivery(universe, station_id, delivery_id, result, ctx)
  sb2_economy_day.validateContext(ctx)
  _ensureUniverse(universe)
  local rec = _stationRec(universe, station_id, "commitDelivery")
  sb2_util.require(type(result) == "table" and result.station_id == station_id and result.delivery_id == delivery_id,
    "commitDelivery: result does not belong to delivery " .. tostring(delivery_id) .. " of " .. station_id)
  local pend = universe.pending_deliveries[station_id]
  if delivery_id ~= nil and pend ~= nil then
    sb2_util.require(pend.id == delivery_id,
      "commitDelivery: delivery " .. delivery_id .. " is not the pending one (" .. tostring(pend.id) .. ")")
    for _, pair in ipairs({ { "station_inbox", pend.trade }, { "station_event_inbox", pend.hook } }) do
      local gone = {}
      for i = 1, #(pair[2] or {}) do gone[pair[2][i]] = true end
      local keep = {}
      for _, ev in ipairs(universe[pair[1]][station_id] or {}) do
        if not (ev.eid and gone[ev.eid]) then keep[#keep + 1] = ev end
      end
      universe[pair[1]][station_id] = (#keep > 0) and keep or nil
    end
    universe.pending_deliveries[station_id] = nil
  end
  if type(result.player_stock) == "table" then
    rec.player_stock = _categoryNumbers(result.player_stock, "player_stock", station_id, ctx)
  elseif result.player_stock ~= nil then
    _log(ctx, "error: commitDelivery: player_stock from " .. station_id .. " is not a table, ignored")
  end
  sb2_trade_flow.applySnapshot(universe, station_id, _mergeSnapshot(rec, result.snapshot, ctx), result.day)
  if result.turnover ~= nil then rec.turnover = result.turnover end  -- obrat posledneho aktivneho dna pre FIS
  if type(result.contract_rev) == "number" then rec.contract_ack = result.contract_rev end
  if type(result.rep_rev) == "number" then rec.rep_ack = result.rep_rev end
  local routed = 0
  if #(result.outbound_events or {}) > 0 then
    routed = _routeOutbound(universe, rec, sb2_util.deepCopy(result.outbound_events), ctx)
    if routed > 0 then
      sb2_trade_flow.enforceInboxCap(universe, ctx.day_cfg.max_inbox_total, { log = ctx.log, day = result.day })
    end
  end
  return { routed_outbound = routed, notable = result.notable }
end

-- Public API (stable)
-- Krok stanice pri nacitani sveta (aj opakovane v ten isty den = no-op): kompozicia
-- prepareDelivery -> stationStepWorld -> commitDelivery v JEDNOM kontexte (S-C, testy).
-- faction_state moze byt nil (potom bez faction modifikatorov).
-- Vrati { days_advanced, delivered_trade, delivered_events, duplicate, routed_outbound }.
function sb2_economy_day.stationStep(universe, faction_state, market_state, target_day, ctx)
  sb2_economy_day.validateContext(ctx)
  sb2_util.require(type(target_day) == "number" and target_day == math.floor(target_day),
    "stationStep: target_day must be an integer")
  _ensureUniverse(universe)
  sb2_market_state.validate(market_state)
  local sid = market_state.station_id
  local delivery = sb2_economy_day.prepareDelivery(universe, faction_state, sid, target_day, ctx)
  local result = sb2_economy_day.stationStepWorld(market_state, delivery, target_day, ctx)
  local committed = sb2_economy_day.commitDelivery(universe, sid, delivery.delivery_id, result, ctx)
  return { days_advanced = result.days_advanced, delivered_trade = result.delivered_trade,
    delivered_events = result.delivered_events, duplicate = result.duplicate,
    routed_outbound = committed.routed_outbound }
end

-- Internal: config hodin zlozeny z economy configu (den) a day configu (clamp dt)
local function _clockCfg(ctx)
  return { tick_realtime_seconds = ctx.ecfg.tick_realtime_seconds,
    max_clock_step_seconds = ctx.day_cfg.max_clock_step_seconds }
end

-- Public API (stable)
-- Posunie hodiny o `dt` (clamp) a povie, ci je co simulovat. Vrati clock, due.
function sb2_economy_day.advanceClock(universe, dt, ctx)
  sb2_economy_day.validateContext(ctx)
  _ensureUniverse(universe)
  local clock = sb2_economy_clock.advance(universe, dt, _clockCfg(ctx))
  if clock.reason ~= nil then
    _log(ctx, "warning: clock dt " .. tostring(dt) .. " " .. clock.reason .. ", applied " .. clock.applied)
  end
  return clock, universe.economy_last_day == nil or clock.day ~= universe.economy_last_day
end

-- Public API (stable)
-- Host krok nad odohranym casom (m4 doc 2.0.3): pripocita `dt` sekund do
-- universe.clock_seconds (clamp, viz sb2_economy_clock.advance) a ak nastal novy
-- ekonomicky den, spusti universeDay. Vola sa z update hosta (~raz za sekundu);
-- v ten isty den je to len par operacii. Vrati result z universeDay (alebo no-op
-- result s reason "already_done") + result.clock = { day, seconds, applied, reason }.
-- Ukladanie (iba ak result.ran > 0) a dirty flagy robi caller.
function sb2_economy_day.playedStep(universe, faction_state, dt, ctx, opts)
  local clock, due = sb2_economy_day.advanceClock(universe, dt, ctx)
  local result
  if not due then
    result = { ran = 0, skipped = 0, convoys = 0, actions = {}, inbox_dropped = 0, pending = 0, reason = "already_done" }
  else
    result = sb2_economy_day.universeDay(universe, faction_state, clock.day, ctx, opts)
  end
  result.clock = clock
  return result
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
