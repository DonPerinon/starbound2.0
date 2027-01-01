-- mod/scripts/sb2_trade_flow.lua
-- NPC konvoje ako abstraktny modifikator ceny (docs/trade-flow-v01.md): scheduler,
-- inbox pre nenacitane svety, doruci efektu do sb2_market_state, trade_presence pre FIS.
-- Cisty modul nad universe stavom (sb2_economy_global) – ziadne engine API, bez entit.
-- Znamienko (2.1): odchod = mensia ponuka na zdroji = cena stupa (+magnitude),
-- prichod = vacsia ponuka na ciely = cena klesa (-magnitude); aplikuje
-- sb2_market_state._applyEvent, tento modul iba generuje eventy.
-- Used by: universe day tick (po DPS, pred FIS), merchant hook / sb2_market (deliverInbox)
-- Performance: cold path (day tick, nacitanie stanice); nic per frame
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
local sb2_prng = sb2_load("sb2_prng")
local sb2_market_state = sb2_load("sb2_market_state")
local sb2_faction_state = sb2_load("sb2_faction_state")
local sb2_storage = sb2_load("sb2_storage")
local sb2_migrations = sb2_load("sb2_migrations")
local sb2_station = sb2_load("sb2_station")
local sb2_supply = sb2_load("sb2_supply")
local sb2_convoy_risk = sb2_load("sb2_convoy_risk")

local sb2_trade_flow = {}

-- schema universe stavu (sb2_economy_global). v2 (M5 groundwork): eid na inbox eventoch,
-- clock_seconds (lazy), inbox_dropped, outbound_acked, delivery_seq, pending_deliveries;
-- migracia v1 -> v2 dole. Trade flow polia (exports, station_inbox...) ostavaju aditivne.
sb2_trade_flow.SCHEMA_VERSION = 2
sb2_trade_flow.CONFIG_PATH = "/configs/sb2_trade_flow.config"
sb2_trade_flow.UNIVERSE_STATE_TYPE = "economy_global"
sb2_trade_flow.UNIVERSE_KEY = "sb2_economy_global"

-- Internal: povinne polia configu a ich minimum
local CONFIG_FIELDS = {
  max_departures_per_day = 1, max_route_distance = 0, max_targets_per_source = 1,
  distance_per_day = 0.0001, base_magnitude = 0, blockade_delay_days = 0,
  blockade_magnitude_factor = 0, retention_days = 0, max_active_convoys = 1,
  max_inbox_per_station = 1, items_per_convoy = 1, presence_window_days = 1,
  export_categories_per_station = 1,
}

-- Internal
local function _log(ctx, msg)
  if ctx and ctx.log then ctx.log("[SB2] trade_flow: " .. msg) end
end

-- Internal
local function _contains(list, value)
  for i = 1, #list do
    if list[i] == value then return true end
  end
  return false
end

-- Public API (stable)
-- Validacia configu (no silent failures).
function sb2_trade_flow.validateConfig(cfg)
  sb2_util.require(type(cfg) == "table", "trade flow config must be a table")
  sb2_util.require(cfg.schema_version == 1, "trade flow config schema_version must be 1")
  for name, minimum in pairs(CONFIG_FIELDS) do
    sb2_util.require(type(cfg[name]) == "number" and cfg[name] >= minimum,
      "trade flow config: '" .. name .. "' must be a number >= " .. minimum)
  end
  if cfg.stations_per_departure ~= nil or cfg.max_departures_cap ~= nil then
    sb2_util.require(type(cfg.stations_per_departure) == "number" and cfg.stations_per_departure >= 1,
      "trade flow config: 'stations_per_departure' must be a number >= 1")
    sb2_util.require(type(cfg.max_departures_cap) == "number" and cfg.max_departures_cap >= cfg.max_departures_per_day,
      "trade flow config: 'max_departures_cap' must be >= max_departures_per_day")
  end
  local bonus = cfg.export_bonus_categories
  if bonus ~= nil then
    sb2_util.require(type(bonus) == "table", "trade flow config: 'export_bonus_categories' must be an object")
    for name, chance in pairs(bonus) do
      sb2_util.require(type(name) == "string" and type(chance) == "number" and chance >= 0 and chance <= 1,
        "trade flow config: 'export_bonus_categories." .. tostring(name) .. "' must be a number in 0..1")
    end
  end
  local bonus = cfg.export_bonus_categories
  if bonus ~= nil then
    sb2_util.require(type(bonus) == "table", "trade flow config: 'export_bonus_categories' must be an object")
    for name, chance in pairs(bonus) do
      sb2_util.require(type(name) == "string" and type(chance) == "number" and chance >= 0 and chance <= 1,
        "trade flow config: 'export_bonus_categories." .. tostring(name) .. "' must be a number in 0..1")
    end
  end
  return true
end

-- Public API (stable)
function sb2_trade_flow.loadConfig()
  local cfg = sb2_config.load(sb2_trade_flow.CONFIG_PATH)
  sb2_trade_flow.validateConfig(cfg)
  return cfg
end

-- Public API (stable)
-- Novy universe stav (iba polia potrebne pre trade flow; realny sb2_economy_global
-- ich dostane aditivne). world_seed: string|number.
function sb2_trade_flow.newUniverse(world_seed, day)
  sb2_util.require(world_seed ~= nil and world_seed ~= "", "newUniverse: world_seed required")
  return {
    schema_version = sb2_trade_flow.SCHEMA_VERSION,
    current_day = day or 0,
    world_seed = world_seed,
    known_stations = {},
    trade_flows = {},
    station_inbox = {},
    next_convoy_seq = 1,
    next_event_seq = 1,
    inbox_dropped = { total = 0, by_station = {} },
    outbound_acked = {},
    delivery_seq = {},
    pending_deliveries = {},
    migration_history = {},
  }
end

-- Public API (stable)
-- Strukturalna validacia; chybajuce trade flow polia su OK (stary stav), zle typy nie.
function sb2_trade_flow.validateUniverse(universe)
  sb2_util.require(type(universe) == "table", "universe state must be a table")
  sb2_util.require(universe.schema_version == sb2_trade_flow.SCHEMA_VERSION,
    "universe schema_version " .. tostring(universe.schema_version) .. " != " .. sb2_trade_flow.SCHEMA_VERSION)
  sb2_util.require(universe.world_seed ~= nil and universe.world_seed ~= "", "universe has no world_seed")
  for _, name in ipairs({ "known_stations", "trade_flows", "station_inbox" }) do
    sb2_util.require(universe[name] == nil or type(universe[name]) == "table",
      "universe." .. name .. " must be a table")
  end
  sb2_util.require(universe.next_convoy_seq == nil or type(universe.next_convoy_seq) == "number",
    "universe.next_convoy_seq must be a number")
  for _, name in ipairs({ "next_event_seq", "clock_seconds" }) do
    sb2_util.require(universe[name] == nil or type(universe[name]) == "number", "universe." .. name .. " must be a number")
  end
  for _, name in ipairs({ "inbox_dropped", "outbound_acked", "delivery_seq", "pending_deliveries", "station_event_inbox" }) do
    sb2_util.require(universe[name] == nil or type(universe[name]) == "table", "universe." .. name .. " must be a table")
  end
  return true
end

-- Public API (stable)
-- Validuje a doplni lazy polia universe (aditivne, idempotentne). Pouziva aj sb2_economy_day.
function sb2_trade_flow.ensureUniverse(universe)
  sb2_trade_flow.validateUniverse(universe)
  universe.known_stations = universe.known_stations or {}
  universe.trade_flows = universe.trade_flows or {}
  universe.station_inbox = universe.station_inbox or {}
  universe.station_event_inbox = universe.station_event_inbox or {}
  universe.next_convoy_seq = universe.next_convoy_seq or 1
  universe.next_event_seq = universe.next_event_seq or 1
  universe.inbox_dropped = universe.inbox_dropped or { total = 0, by_station = {} }
  universe.inbox_dropped.by_station = universe.inbox_dropped.by_station or {}
  universe.outbound_acked = universe.outbound_acked or {}
  universe.delivery_seq = universe.delivery_seq or {}
  universe.pending_deliveries = universe.pending_deliveries or {}
  return universe
end

local _ensure = sb2_trade_flow.ensureUniverse

-- Public API (stable)
-- Unikatne id eventu v inboxoch (eid) – potrebne pre doruceni po castiach a dedupe.
function sb2_trade_flow.nextEventId(universe)
  _ensure(universe)
  local id = universe.next_event_seq
  universe.next_event_seq = id + 1
  return id
end

-- Public API (stable)
-- Zapocita zahodene inbox eventy (nikdy ticho): universe.inbox_dropped = { total,
-- by_station = {id = n}, last_day }. Vrati nove total.
function sb2_trade_flow.noteInboxDrop(universe, station_id, count, day)
  _ensure(universe)
  local d = universe.inbox_dropped
  d.total = d.total + count
  d.by_station[station_id] = (d.by_station[station_id] or 0) + count
  d.last_day = day or universe.current_day
  return d.total
end

-- Internal: mnozina eid, ktore su prave v rozpracovanom (zmrazenom) doruceni
local function _frozenEids(universe)
  local set = {}
  for _, p in pairs(universe.pending_deliveries) do
    for _, key in ipairs({ "trade", "hook" }) do
      for i = 1, #(p[key] or {}) do set[p[key][i]] = true end
    end
  end
  return set
end

-- Public API (stable)
-- Globalny strop inboxov (m4 doc 2.2): ak je suma station_inbox + station_event_inbox
-- nad `max_total`, zahodi najstarsie eventy (day, potom eid) naprieč stanicami; eventy
-- rozpracovaneho doruceni sa nezahadzuju. Zahodene sa pocitaju (noteInboxDrop) a loguju
-- jednym riadkom. Vrati pocet zahodenych.
function sb2_trade_flow.enforceInboxCap(universe, max_total, ctx)
  _ensure(universe)
  sb2_util.require(type(max_total) == "number" and max_total >= 1, "enforceInboxCap: max_total must be >= 1")
  local frozen = _frozenEids(universe)
  local entries, total = {}, 0
  for _, kind in ipairs({ "station_inbox", "station_event_inbox" }) do
    for _, sid in ipairs(sb2_util.sortedKeys(universe[kind])) do
      local list = universe[kind][sid]
      for i = 1, #list do
        total = total + 1
        if not (list[i].eid and frozen[list[i].eid]) then
          entries[#entries + 1] = { kind = kind, sid = sid, ev = list[i], day = list[i].day or 0, eid = list[i].eid or 0 }
        end
      end
    end
  end
  if total <= max_total then return 0 end
  table.sort(entries, function(a, b)
    if a.day ~= b.day then return a.day < b.day end
    if a.eid ~= b.eid then return a.eid < b.eid end
    if a.sid ~= b.sid then return a.sid < b.sid end
    return a.kind < b.kind
  end)
  local drop = math.min(total - max_total, #entries)
  local doomed = {}
  for i = 1, drop do
    doomed[entries[i].ev] = true
    sb2_trade_flow.noteInboxDrop(universe, entries[i].sid, 1, ctx and ctx.day)
  end
  for _, kind in ipairs({ "station_inbox", "station_event_inbox" }) do
    for _, sid in ipairs(sb2_util.sortedKeys(universe[kind])) do
      local keep = {}
      for _, ev in ipairs(universe[kind][sid]) do
        if not doomed[ev] then keep[#keep + 1] = ev end
      end
      universe[kind][sid] = (#keep > 0) and keep or nil
    end
  end
  _log(ctx, "warning: global inbox cap " .. max_total .. " exceeded (" .. total .. "), dropped " .. drop
    .. " oldest events (total dropped so far " .. universe.inbox_dropped.total .. ")")
  return drop
end

-- Public API (stable)
-- Nacita universe stav cez storage (migracie + backup) a zvaliduje. nil ak neexistuje.
function sb2_trade_flow.loadUniverse(backend, hooks)
  local state = sb2_storage.loadState(backend, sb2_trade_flow.UNIVERSE_KEY,
    sb2_trade_flow.UNIVERSE_STATE_TYPE, sb2_trade_flow.SCHEMA_VERSION, hooks)
  if state ~= nil then sb2_trade_flow.validateUniverse(state) end
  return state
end

-- Public API (stable)
function sb2_trade_flow.saveUniverse(backend, universe)
  sb2_trade_flow.validateUniverse(universe)
  sb2_storage.saveState(backend, sb2_trade_flow.UNIVERSE_KEY, universe)
end

-- Internal: najde zaznam stanice (lineárne, <= ~50 stanic) alebo nil
local function _findStation(universe, station_id)
  for i = 1, #universe.known_stations do
    if universe.known_stations[i].station_id == station_id then return universe.known_stations[i] end
  end
  return nil
end

-- Public API (stable)
-- Zaregistruje/aktualizuje znamu stanicu. info (vsetko volitelne): world_coords {x,y,z},
-- system_key, home_race, display_name (citatelny nazov pre UI), exports {kategorie}, export_items {kategoria = {item,...}}.
function sb2_trade_flow.registerStation(universe, station_id, info)
  _ensure(universe)
  sb2_util.require(type(station_id) == "string" and #station_id > 0, "registerStation: station_id required")
  info = info or {}
  if info.exports ~= nil then
    sb2_util.require(type(info.exports) == "table", "registerStation: exports must be a list")
    for i = 1, #info.exports do
      sb2_util.require(type(info.exports[i]) == "string", "registerStation: exports must contain strings")
    end
  end
  local rec = _findStation(universe, station_id)
  if rec == nil then
    rec = { station_id = station_id }
    universe.known_stations[#universe.known_stations + 1] = rec
  end
  for _, key in ipairs({ "world_coords", "system_key", "home_race", "exports", "export_items", "display_name" }) do
    if info[key] ~= nil then rec[key] = sb2_util.deepCopy(info[key]) end
  end
  return rec
end

-- Public API (stable)
-- Snapshot dostupnosti (2.5): availability per kategoria z zivého market state (1.0 = normal, < 1 = nedostatok).
-- Scheduler cita iba tento snapshot, nikdy zivy stav. Stanica musi byt zaregistrovana.
function sb2_trade_flow.recordSnapshot(universe, market_state, day)
  local snapshot = sb2_trade_flow.computeSnapshot(market_state)
  sb2_trade_flow.applySnapshot(universe, market_state.station_id, snapshot, day or market_state.day_index)
  return snapshot
end

-- Public API (stable)
-- Cista cast snapshotu (world strana): availability kazdej kategorie, ktorej itemy stanica sleduje
-- (sb2_supply.marketLevel; bez signalu 1.0). Cenovy multiplikator supply_demand sa tu NEcita.
function sb2_trade_flow.computeSnapshot(market_state)
  local cfg = sb2_supply.config()
  local snapshot = {}
  for _, name in ipairs(sb2_util.sortedKeys(market_state.items)) do
    sb2_budget.tick()
    local item = market_state.items[name]
    local category = item.params and item.params.category
    if category and snapshot[category] == nil then
      snapshot[category] = sb2_supply.marketLevel(market_state, category, cfg)
    end
  end
  return snapshot
end

-- Public API (stable)
-- Zapise snapshot do zaznamu stanice v universe (universe strana).
function sb2_trade_flow.applySnapshot(universe, station_id, snapshot, day)
  _ensure(universe)
  local rec = _findStation(universe, station_id)
  sb2_util.require(rec ~= nil, "recordSnapshot: station not registered: " .. tostring(station_id))
  sb2_util.require(type(snapshot) == "table", "applySnapshot: snapshot must be a table")
  rec.category_snapshot = snapshot
  rec.snapshot_day = day
  return snapshot
end

-- Internal: vzdialenost Cebysev v X/Y; chybajuce suradnice = max_route_distance
local function _dist(a, b, cfg)
  if type(a) ~= "table" or type(b) ~= "table" or type(a[1]) ~= "number" or type(a[2]) ~= "number"
    or type(b[1]) ~= "number" or type(b[2]) ~= "number" then
    return cfg.max_route_distance
  end
  return math.max(math.abs(a[1] - b[1]), math.abs(a[2] - b[2]))
end

-- Internal: dopyt cielovej stanice po kategorii zo snapshotu (neznamy = 0.5)
local function _demand(rec, category)
  local snap = rec.category_snapshot and rec.category_snapshot[category]
  if type(snap) == "number" then return 1 - snap end
  return 0.5
end

-- Internal: kandidati itemov kategorie (zoradene podla mena): export_items zdroja,
-- inak item_overrides z tags configu. Vrati zoznam mien (bez vyberu).
local function _candidateItems(rec, category, ctx, by_category)
  local list = rec.export_items and rec.export_items[category]
  local from_tags = not (type(list) == "table" and #list > 0)
  if from_tags and by_category[category] then return by_category[category] end  -- volajuci zoznam nemeni
  local names = {}
  if type(list) == "table" and #list > 0 then
    for i = 1, #list do names[i] = list[i] end
  elseif ctx.tags and ctx.tags.item_overrides then
    for _, name in ipairs(sb2_util.sortedKeys(ctx.tags.item_overrides)) do
      if ctx.tags.item_overrides[name].category == category then names[#names + 1] = name end
    end
  end
  table.sort(names)
  if from_tags then by_category[category] = names end
  return names
end

-- Internal: vaha itemu = daily_turnover_baseline (override > category default > 1)
local function _itemWeight(name, category, ctx)
  local tags = ctx.tags
  local w
  if tags then
    local ov = tags.item_overrides and tags.item_overrides[name]
    local def = tags.category_defaults and tags.category_defaults[category]
    w = (ov and ov.daily_turnover_baseline) or (def and def.daily_turnover_baseline)
  end
  if type(w) ~= "number" or w <= 0 then w = 1 end
  return w
end

-- Internal: PRNG so zahriatim. sb2_prng.hash dava pre po sebe iduce dni (a trasy) takmer
-- po sebe iduce seedy a Park-Miller prvy vystup je pre ne takmer linearny: remizy tras by vyhravala
-- vzdy rovnaka trasa a vyber itemov by sa menil iba pomaly. 3 zahodene tahy ich rozptylia (M7).
local function _mixedPrng(seed)
  local prng = sb2_prng.new(seed)
  prng:next(); prng:next(); prng:next()
  return prng
end

-- Internal: deterministicky vazeny vyber items_per_convoy itemov bez opakovania.
-- Seed = world_seed + den + trasa (zdroj, ciel, kategoria): rovnaky vstup = rovnaky konvoj
-- (save/replay, co-op), ine dni/trasy = ine itemy (trade-flow-v01.md 2.3a). Vystup zoradeny podla mena.
local function _selectItems(universe, names, src_id, dst_id, category, day, ctx)
  local count = ctx.cfg.items_per_convoy
  if #names <= count then
    local all = {}
    for i = 1, #names do all[i] = names[i] end
    return all
  end
  local prng = _mixedPrng(sb2_prng.hash(universe.world_seed, "item_pick", src_id, dst_id, day, category))
  local pool, weights, total = {}, {}, 0
  for i = 1, #names do
    pool[i] = names[i]
    weights[i] = _itemWeight(names[i], category, ctx)
    total = total + weights[i]
  end
  local out = {}
  for _ = 1, count do
    local r = prng:next() * total
    local pick = #pool
    local acc = 0
    for i = 1, #pool do
      acc = acc + weights[i]
      if r < acc then pick = i; break end
    end
    out[#out + 1] = pool[pick]
    total = total - weights[pick]
    table.remove(pool, pick)
    table.remove(weights, pick)
  end
  table.sort(out)
  return out
end

-- Internal: kluc systemu stanice alebo nil
local function _systemKey(rec)
  if rec.system_key then return rec.system_key end
  if type(rec.world_coords) == "table" and #rec.world_coords >= 3 then
    return sb2_station.systemKey(rec.world_coords)
  end
  return nil
end

-- Internal: frakcia konvoja = vlastnik sfery zdroja (FIS), fallback home_race, "neutral"
local function _convoyFaction(rec, ctx)
  if ctx.faction_state and ctx.factions then
    local owner = sb2_faction_state.sphereOwner(ctx.faction_state, rec.station_id, ctx.factions)
    if owner then return owner end
    if ctx.factions and rec.home_race then
      local by_race = sb2_faction_state.factionForRace(rec.home_race, ctx.factions)
      if by_race then return by_race end
    end
  elseif ctx.factions and rec.home_race then
    local by_race = sb2_faction_state.factionForRace(rec.home_race, ctx.factions)
    if by_race then return by_race end
  end
  return "neutral"
end

-- Internal: frakcia blokady inej ako frakcia konvoja v systeme zdroja/ciela (2.6) alebo nil
local function _blockedBy(src, dst, faction, day, ctx)
  if not ctx.faction_state then return nil end
  local keys = { _systemKey(src), _systemKey(dst) }
  local events = sb2_faction_state.activeEvents(ctx.faction_state, day, "blockade")
  for i = 1, #events do
    local ev = events[i]
    if ev.faction ~= faction and (ev.regional_key == keys[1] or ev.regional_key == keys[2]) then
      return ev.faction
    end
  end
  return nil
end

-- Internal: pridanie eventu do inboxu s limitom (zahadzuje najstarsie, 2.4)
local function _inboxAdd(universe, station_id, event, ctx)
  local list = universe.station_inbox[station_id]
  if list == nil then
    list = {}
    universe.station_inbox[station_id] = list
  end
  event.eid = sb2_trade_flow.nextEventId(universe)
  list[#list + 1] = event
  while #list > ctx.cfg.max_inbox_per_station do
    local oldest = 1
    for i = 2, #list do
      if list[i].day < list[oldest].day then oldest = i end
    end
    table.remove(list, oldest)
    sb2_trade_flow.noteInboxDrop(universe, station_id, 1, event.day)
    _log(ctx, "info: inbox of " .. station_id .. " over limit, dropped oldest event")
  end
end

-- Internal: prichodovy event jedneho itemu do inboxu ciela (den = arrive_day konvoja)
local function _arrivalEvent(universe, convoy, name, ctx)
  _inboxAdd(universe, convoy.dest_station, { type = "trade_flow_arrival", item = name,
    magnitude = convoy.magnitude, day = convoy.arrive_day, convoy_id = convoy.id, partner = convoy.source_station }, ctx)
end

-- Public API (stable)
-- Stavy konvojov podla dna (scheduled -> departed -> arrived) a retencia (2.7).
function sb2_trade_flow.refreshConvoys(universe, day, cfg)
  _ensure(universe)
  local keep = {}
  for i = 1, #universe.trade_flows do
    local c = universe.trade_flows[i]
    local pending = c.arrival_deferred and not c.resolved  -- este nevyhodnoteny: nesmie sa zmazat
    if c.status == "lost" then  -- strata je konecna (convoy-escort 3.4)
      c.status = "lost"
    elseif c.arrive_day <= day then
      c.status = "arrived"
    elseif c.depart_day <= day then
      c.status = "departed"
    else
      c.status = "scheduled"
    end
    if pending or not ((c.status == "arrived" or c.status == "lost") and c.arrive_day < day - cfg.retention_days) then
      keep[#keep + 1] = c
    end
  end
  universe.trade_flows = keep
end

-- Internal: vsetky trasy (zdroj, ciel, kategoria) s skore pre den (2.3 body 1-3)
local function _buildRoutes(universe, day, ctx)
  local cfg = ctx.cfg
  local stations = {}
  for i = 1, #universe.known_stations do stations[#stations + 1] = universe.known_stations[i] end
  table.sort(stations, function(a, b) return a.station_id < b.station_id end)
  local routes, tag_candidates = {}, {}
  for _, src in ipairs(stations) do
    local exports = {}
    for _, c in ipairs(src.exports or {}) do
      if not _contains(exports, c) then exports[#exports + 1] = c end
    end
    table.sort(exports)
    for _, category in ipairs(exports) do
      sb2_budget.tick()
      local candidates = _candidateItems(src, category, ctx, tag_candidates)
      if #candidates == 0 then
        _log(ctx, "info: " .. src.station_id .. " exports " .. category .. " but no items known, skipped")
      else
        local targets = {}
        for _, dst in ipairs(stations) do
          if dst ~= src and not _contains(dst.exports or {}, category) then
            local dist = _dist(src.world_coords, dst.world_coords, cfg)
            if dist <= cfg.max_route_distance then
              targets[#targets + 1] = { rec = dst, dist = dist }
            end
          end
        end
        table.sort(targets, function(a, b)
          if a.dist ~= b.dist then return a.dist < b.dist end
          return a.rec.station_id < b.rec.station_id
        end)
        for i = 1, math.min(#targets, cfg.max_targets_per_source) do
          local dst, dist = targets[i].rec, targets[i].dist
          sb2_budget.tick()
          local demand = _demand(dst, category)
          -- clo firmy na cieli (docs/player-power.md 6.1): aditivne pole stanice, pise ho mocnost; bez neho 1
          local w = dst.power_route_weight
          if type(w) == "number" and w >= 0 and w < 1 then demand = demand * w end
          local items = _selectItems(universe, candidates, src.station_id, dst.station_id, category, day, ctx)
          -- remiza: sucin dvoch nezavislych (rozne poradie vstupov) zahriatych vystupov je nelinearny,
          -- inak by rozdiel dvoch tras bol rovnaky kazdy den a vyhravala by stale tá ista
          local ua = _mixedPrng(sb2_prng.hash(universe.world_seed, "tie", src.station_id, dst.station_id, day)):next()
          local ub = _mixedPrng(sb2_prng.hash(day, dst.station_id, src.station_id, "tie2", universe.world_seed)):next()
          local tie = (ua * ub * 1000) % 1 / 100
          routes[#routes + 1] = {
            src = src, dst = dst, category = category, items = items, dist = dist, demand = demand,
            score = demand - 0.5 * dist / math.max(cfg.max_route_distance, 1e-9) + tie,
          }
        end
      end
    end
  end
  table.sort(routes, function(a, b)
    if a.score ~= b.score then return a.score > b.score end
    if a.src.station_id ~= b.src.station_id then return a.src.station_id < b.src.station_id end
    if a.dst.station_id ~= b.dst.station_id then return a.dst.station_id < b.dst.station_id end
    return a.category < b.category
  end)
  return routes
end

-- Internal: vytvori konvoj + inbox eventy (2.3 body 5-6, 2.6)
local function _createConvoy(universe, route, day, ctx)
  local cfg = ctx.cfg
  local faction = _convoyFaction(route.src, ctx)
  local magnitude = cfg.base_magnitude * sb2_util.clamp(0.5 + route.demand, 0.5, 1.5)
  local arrive_day = day + 1 + math.floor(route.dist / cfg.distance_per_day)
  local blocked_by = _blockedBy(route.src, route.dst, faction, day, ctx)
  if blocked_by then
    arrive_day = arrive_day + cfg.blockade_delay_days
    magnitude = magnitude * cfg.blockade_magnitude_factor
  end
  local prng = sb2_prng.new(sb2_prng.hash(universe.world_seed, "items", route.src.station_id,
    route.dst.station_id, day, route.category))
  local items = {}
  for i = 1, #route.items do items[route.items[i]] = prng:nextInt(50, 150) end
  local convoy = {
    id = string.format("convoy_%06d", universe.next_convoy_seq),
    source_station = route.src.station_id,
    dest_station = route.dst.station_id,
    faction = faction,
    category = route.category,
    items = items,
    depart_day = day,
    arrive_day = arrive_day,
    magnitude = magnitude,
    status = "departed",
    blocked_by = blocked_by,
    created_by = "scheduler",
  }
  universe.next_convoy_seq = universe.next_convoy_seq + 1
  universe.trade_flows[#universe.trade_flows + 1] = convoy
  -- riziko sa zmrazi pri odchode (convoy-escort 3.1); prichod rizikoveho konvoja zapise az vyhodnotenie
  if sb2_convoy_risk.active(ctx.risk_cfg) then
    local ok, risk = sb2_budget.pcall(sb2_convoy_risk.assess, universe, convoy, day, ctx, true)
    if not ok then
      _log(ctx, "error: convoy risk failed on day " .. day .. " for " .. convoy.id .. ": " .. tostring(risk))
    elseif risk then
      convoy.risk, convoy.arrival_deferred = risk, true
    end
  end
  for _, name in ipairs(route.items) do
    -- partner = druha stanica trasy (M7): z nej sa pri doruceni sklada dovod "convoy arrived from <X>"
    _inboxAdd(universe, convoy.source_station, { type = "trade_flow_departure", item = name,
      magnitude = magnitude, day = day, convoy_id = convoy.id, partner = convoy.dest_station }, ctx)
    if not convoy.arrival_deferred then _arrivalEvent(universe, convoy, name, ctx) end
  end
  return convoy
end

-- Internal: strata jedneho konvoja: stav + cenovy event do hook-inboxu ciela (namiesto prichodu)
local function _lose(universe, convoy, by, names, ctx)
  local src = _findStation(universe, convoy.source_station)
  local ev = sb2_convoy_risk.lossEvent(ctx.risk_cfg, convoy, names,
    src and src.display_name or convoy.source_station, by)
  if _findStation(universe, convoy.dest_station) then
    if ctx.add_hook_event then
      ctx.add_hook_event(convoy.dest_station, ev)
    else
      universe.station_event_inbox = universe.station_event_inbox or {}
      local box = universe.station_event_inbox[convoy.dest_station] or {}
      universe.station_event_inbox[convoy.dest_station] = box
      ev.eid = sb2_trade_flow.nextEventId(universe)
      box[#box + 1] = ev
    end
  end
  convoy.status = "lost"
  convoy.lost = { day = convoy.arrive_day, pct = sb2_util.round(100 * ev.magnitude),
    by = by and { k = by.k, id = by.id, f = by.f } or nil }
end

-- Public API (stable)
-- Vyhodnoti konvoje s odlozenym prichodom, ktorym nadisiel den (arrive_day <= day, v poradi dni):
-- bud zapise prichod (s povodnym dnom), alebo stratu. Riziko vypnute neskor = prichod bez hodu;
-- chyba pri vyhodnoteni = konvoj dorazi (bezpecny default). Vrati zoznam stratenych konvojov.
function sb2_trade_flow.resolveArrivals(universe, day, ctx)
  _ensure(universe)
  local due, per_day = {}, {}
  for i = 1, #universe.trade_flows do
    local c = universe.trade_flows[i]
    if c.lost then per_day[c.lost.day] = (per_day[c.lost.day] or 0) + 1 end
    if c.arrival_deferred and not c.resolved and c.arrive_day <= day then due[#due + 1] = c end
  end
  table.sort(due, function(a, b)
    if a.arrive_day ~= b.arrive_day then return a.arrive_day < b.arrive_day end
    return a.id < b.id
  end)
  local active = sb2_convoy_risk.active(ctx.risk_cfg)
  local lost, logged_off = {}, false
  for i = 1, #due do
    sb2_budget.tick()
    local c = due[i]
    local names = sb2_util.sortedKeys(c.items)
    local done = false
    if active and ctx.forecast ~= nil then
      -- predpoved (docs/galactic-almanac.md 3.2): ziadny hod; konvoj "dorazi" a riziko sa iba zaznamena
      local ok, p, by = sb2_budget.pcall(sb2_convoy_risk.odds, universe, c, c.arrive_day, ctx)
      if ok and p > 0 then
        local u = ctx.forecast.uncertain
        u[#u + 1] = { convoy_id = c.id, day = c.arrive_day, p = p, src = by and by.k or nil,
          loss_magnitude = sb2_convoy_risk.lossMagnitude(ctx.risk_cfg, c.magnitude) }
      end
    elseif not active then
      if not logged_off then
        _log(ctx, "info: convoy losses are off, deferred convoys arrive without a roll")
        logged_off = true
      end
    else
      local ok, err = sb2_budget.pcall(function()
        local hit, p, by = sb2_convoy_risk.evaluate(universe, c, c.arrive_day, ctx)
        if p < c.risk.p then c.risk.now = p end
        -- denny strop strat: nad nim konvoj dorazi
        -- P2: eskorta flotily firmy na trase konvoj ubrani (sb2_fleet_host:escortCover)
        if hit and ctx.escort_cover ~= nil and ctx.escort_cover(c, c.arrive_day) then
          hit, c.escorted = false, true
          _log(ctx, "info: convoy " .. c.id .. " was saved by the company fleet escort on day " .. c.arrive_day)
        end
        if hit and (per_day[c.arrive_day] or 0) < ctx.risk_cfg.losses.max_losses_per_day then
          _lose(universe, c, by, names, ctx)
          per_day[c.arrive_day] = (per_day[c.arrive_day] or 0) + 1
          lost[#lost + 1] = c
          done = true
        end
      end)
      if not ok then
        _log(ctx, "error: convoy raid check failed on day " .. day .. " for " .. c.id .. ", it arrives: " .. tostring(err))
      end
    end
    if not done then
      for n = 1, #names do _arrivalEvent(universe, c, names[n], ctx) end
    end
    c.resolved = true
  end
  return lost
end

-- Public API (stable)
-- Kapacita odchodov za den: aspon max_departures_per_day, inak 1 na kazdych `stations_per_departure`
-- znamych stanic (zaokruhlene hore), najviac max_departures_cap. Bez volitelnych poli ostava fixna.
function sb2_trade_flow.departureLimit(station_count, cfg)
  local limit = cfg.max_departures_per_day
  if cfg.stations_per_departure ~= nil then
    local scaled = math.ceil(station_count / cfg.stations_per_departure)
    limit = math.max(limit, math.min(scaled, cfg.max_departures_cap))
  end
  return limit
end

-- Public API (stable)
-- Jeden den scheduleru (2.3). ctx = { cfg = trade flow config (povinne),
--   tags = tags config (volitelne, fallback itemov), factions + faction_state (volitelne, FIS),
--   log = fn(msg) (volitelne), risk_cfg = sb2_escort config (volitelne; bez neho ziadne riziko),
--   add_hook_event = fn(station_id, ev) (volitelne) }. Vrati zoznam novych konvojov, (druha hodnota)
--   podzoznam tych s blokadnym oneskorenim (blocked_by ~= nil) a (tretia) konvoje stratene v tento den.
function sb2_trade_flow.scheduleDay(universe, day, ctx)
  sb2_util.require(type(day) == "number", "scheduleDay: day must be a number")
  sb2_util.require(type(ctx) == "table" and ctx.cfg, "scheduleDay: ctx.cfg required")
  sb2_trade_flow.validateConfig(ctx.cfg)
  _ensure(universe)
  local lost = sb2_trade_flow.resolveArrivals(universe, day, ctx)  -- pred novymi konvojmi a ponukou
  sb2_trade_flow.refreshConvoys(universe, day, ctx.cfg)

  local created, delayed = {}, {}
  if #universe.known_stations < 2 then
    _log(ctx, "info: fewer than 2 known stations, nothing to schedule")
    return created, delayed, lost
  end
  -- strop plati pre konvoje na ceste; dorazene (historia retention_days) kapacitu neblokuju
  local en_route = 0
  for i = 1, #universe.trade_flows do
    if universe.trade_flows[i].arrive_day > day then en_route = en_route + 1 end
  end
  local room = ctx.cfg.max_active_convoys - en_route
  if room <= 0 then
    _log(ctx, "info: max_active_convoys reached, no new convoys on day " .. day)
    return created, delayed, lost
  end
  local limit = math.min(sb2_trade_flow.departureLimit(#universe.known_stations, ctx.cfg), room)
  local routes = _buildRoutes(universe, day, ctx)
  sb2_budget.tick()
  local used_src, used_dst = {}, {}
  for i = 1, #routes do
    if #created >= limit then break end
    local r = routes[i]
    local sid, did = r.src.station_id, r.dst.station_id
    if not used_src[sid] and not used_dst[did] then
      used_src[sid], used_dst[did] = true, true
      sb2_budget.tick()
      local convoy = _createConvoy(universe, r, day, ctx)
      created[#created + 1] = convoy
      if convoy.blocked_by then delayed[#delayed + 1] = convoy end
    end
  end
  return created, delayed, lost
end

-- Public API (stable)
-- Scheduler za zameskane dni (2.3 catch-up): najviac inactivity_threshold_days
-- poslednych dni (ctx.inactivity_threshold_days, default 5), starsie sa preskocia
-- (log raz). Sleduje universe.trade_flow_last_day. Vrati pocet odsimulovanych dni.
function sb2_trade_flow.runDays(universe, target_day, ctx)
  sb2_util.require(type(target_day) == "number", "runDays: target_day must be a number")
  _ensure(universe)
  local threshold = ctx.inactivity_threshold_days or 5
  local last = universe.trade_flow_last_day or (target_day - 1)
  if target_day <= last then return 0 end
  local first = last + 1
  if target_day - last > threshold then
    first = target_day - threshold + 1
    _log(ctx, "info: inactivity catch-up, skipped scheduling for days " .. (last + 1) .. ".." .. (first - 1))
  end
  for day = first, target_day do
    sb2_trade_flow.scheduleDay(universe, day, ctx)
  end
  universe.trade_flow_last_day = target_day
  return target_day - first + 1
end

-- Public API (stable)
-- Hod bonusovej exportnej kategorie (cfg.export_bonus_categories): rovnaky pre novu registraciu aj pre
-- jednorazove doplnenie do ulozenej galaxie (sb2_host_core).
function sb2_trade_flow.hasBonusExport(world_seed, station_id, category, chance)
  return _mixedPrng(sb2_prng.hash(world_seed, "exports_bonus", station_id, category)):next() < chance
end

-- Public API (stable)
-- Deterministicke priradenie exportnych kategorii stanici (M7): bez toho by kazda stanica
-- exportovala rovnaku kategoriu (default) a scheduler by nenasiel ziadnu trasu (ciel nesmie
-- exportovat kategoriu konvoja). Vstup: world_seed, station_id, zoznam kategorii, pocet.
-- Rovnaky vstup = rovnaky vystup (sb2_prng, nie math.random); vystup zoradeny podla mena.
-- bonus (volitelne, cfg.export_bonus_categories = { kategoria = sanca 0..1 }): tieto kategorie nesutazia
-- o `count` slotov, stanica ich dostane navyse so svojou sancou (vlastny seed). Nova kategoria tak
-- nezriedi exporterov potravin a ostatnych kategorii (hlad -> vojny -> straty konvojov).
function sb2_trade_flow.assignExports(world_seed, station_id, categories, count, bonus)
  sb2_util.require(world_seed ~= nil and world_seed ~= "", "assignExports: world_seed required")
  sb2_util.require(type(station_id) == "string" and #station_id > 0, "assignExports: station_id required")
  sb2_util.require(type(categories) == "table" and #categories > 0, "assignExports: categories list required")
  sb2_util.require(type(count) == "number" and count >= 1, "assignExports: count must be >= 1")
  local pool = {}
  local extra = {}
  for i = 1, #categories do
    sb2_util.require(type(categories[i]) == "string", "assignExports: categories must be strings")
    local list = (bonus and bonus[categories[i]]) and extra or pool
    list[#list + 1] = categories[i]
  end
  table.sort(extra)
  table.sort(pool)
  -- zahriaty PRNG: bez neho susedne id davali takmer rovnake exporty (cela galaxia vyvazala food, KI-030)
  local prng = _mixedPrng(sb2_prng.hash(world_seed, "exports", station_id))
  local n = math.min(math.floor(count), #pool)
  for i = 1, n do
    local j = prng:nextInt(i, #pool)
    pool[i], pool[j] = pool[j], pool[i]
  end
  local out = {}
  for i = 1, n do out[i] = pool[i] end
  for i = 1, #extra do
    if sb2_trade_flow.hasBonusExport(world_seed, station_id, extra[i], bonus[extra[i]]) then
      out[#out + 1] = extra[i]
    end
  end
  table.sort(out)
  return out
end

-- Public API (stable)
-- Suhrn konvojov pre log/UI jednym prechodom (<= max_active_convoys): { active (este nedorazili),
-- arriving (arrive_day == day), departing (depart_day == day), total }.
function sb2_trade_flow.summary(universe, day)
  _ensure(universe)
  local out = { active = 0, arriving = 0, departing = 0, total = #universe.trade_flows }
  for i = 1, #universe.trade_flows do
    local c = universe.trade_flows[i]
    if c.arrive_day > day then out.active = out.active + 1 end
    if c.arrive_day == day and c.status ~= "lost" then out.arriving = out.arriving + 1 end
    if c.depart_day == day then out.departing = out.departing + 1 end
  end
  return out
end

-- Public API (stable)
-- Trade flow eventy z inboxov (aj hook-inboxov) spolu: pocet pre log/UI.
function sb2_trade_flow.inboxTotal(universe)
  _ensure(universe)
  local n = 0
  for _, kind in ipairs({ "station_inbox", "station_event_inbox" }) do
    for _, list in pairs(universe[kind]) do n = n + #list end
  end
  return n
end

-- Public API (stable)
-- Doruci inbox stanice do jej market state (2.4): vyprazdni inbox do pending_events
-- a zavola applyPendingEvents(state, current_day); eventy s day > current_day ostanu
-- cakat v state.pending_events. Caller potom zavola recomputeAll. Idempotentne
-- (druhe volanie = inbox je prazdny). Vrati pocet doruenych eventov.
function sb2_trade_flow.deliverInbox(universe, market_state, current_day)
  _ensure(universe)
  sb2_util.require(type(market_state) == "table" and type(market_state.station_id) == "string",
    "deliverInbox: market_state with station_id required")
  sb2_util.require(type(current_day) == "number", "deliverInbox: current_day must be a number")
  local list = universe.station_inbox[market_state.station_id]
  if list == nil or #list == 0 then return 0 end
  -- najprv validacia, aby chybny zaznam nestratil ostatne (no silent failures)
  for i = 1, #list do
    local ev = list[i]
    sb2_util.require(type(ev.type) == "string" and type(ev.item) == "string"
      and type(ev.magnitude) == "number" and type(ev.day) == "number",
      "deliverInbox: malformed inbox event for " .. market_state.station_id)
  end
  for i = 1, #list do sb2_market_state.queueEvent(market_state, list[i]) end
  universe.station_inbox[market_state.station_id] = nil
  sb2_market_state.applyPendingEvents(market_state, current_day)
  return #list
end

-- Public API (stable)
-- trade_presence frakcie na stanici (sekcia 3): podiel dorazenych konvojov frakcie
-- v okne presence_window_days. Vstup pre FIS.
function sb2_trade_flow.tradePresence(universe, faction_id, station_id, day, cfg)
  _ensure(universe)
  local total, mine = 0, 0
  for i = 1, #universe.trade_flows do
    local c = universe.trade_flows[i]
    if c.status ~= "lost" and c.dest_station == station_id and c.arrive_day <= day and c.arrive_day > day - cfg.presence_window_days then
      total = total + 1
      if c.faction == faction_id then mine = mine + 1 end
    end
  end
  return mine / math.max(1, total)
end

-- Public API (stable)
-- To iste co tradePresence pre vsetky stanice a frakcie jednym prechodom konvojov (denny krok:
-- tradePresence po dvojiciach je O(stanice x frakcie x konvoje)).
-- Vrati { [station_id] = { [faction_id] = podiel } }, len nenulove podiely.
function sb2_trade_flow.presenceByStation(universe, day, cfg)
  _ensure(universe)
  local total, out = {}, {}
  for i = 1, #universe.trade_flows do
    local c = universe.trade_flows[i]
    if c.status ~= "lost" and c.arrive_day <= day and c.arrive_day > day - cfg.presence_window_days then
      local sid = c.dest_station
      total[sid] = (total[sid] or 0) + 1
      if c.faction ~= nil then
        local row = out[sid]
        if row == nil then row = {}; out[sid] = row end
        row[c.faction] = (row[c.faction] or 0) + 1
      end
    end
  end
  for sid, row in pairs(out) do
    for faction_id, mine in pairs(row) do row[faction_id] = mine / total[sid] end
  end
  return out
end

-- Migracia universe v1 -> v2: inbox eventy dostanu eid (poradie: sorted stanice, index),
-- doplnia sa citace a mapy M5. clock_seconds sa zamerne nenastavuje: sb2_economy_clock.ensure
-- ho zaseje z economy_last_day (migracia nepozna tick_realtime_seconds). Bezi nad kopiou
-- stavu, backup pred nou robi sb2_storage.loadState.
sb2_migrations.register(sb2_trade_flow.UNIVERSE_STATE_TYPE, 1, function(state)
  local seq = state.next_event_seq or 1
  for _, name in ipairs({ "station_inbox", "station_event_inbox" }) do
    local boxes = state[name] or {}
    for _, sid in ipairs(sb2_util.sortedKeys(boxes)) do
      for _, ev in ipairs(boxes[sid]) do
        if ev.eid == nil then ev.eid = seq; seq = seq + 1 end
      end
    end
  end
  state.next_event_seq = seq
  state.inbox_dropped = state.inbox_dropped or { total = 0, by_station = {} }
  state.outbound_acked = state.outbound_acked or {}
  state.delivery_seq = state.delivery_seq or {}
  state.pending_deliveries = state.pending_deliveries or {}
  state.schema_version = 2
  return state
end)

_G["sb2_trade_flow"] = sb2_trade_flow
return sb2_trade_flow
