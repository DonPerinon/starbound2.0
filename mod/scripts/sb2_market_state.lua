-- mod/scripts/sb2_market_state.lua
-- Per-station market state DPS: vytvorenie, recompute, transakcie, day tick,
-- catch-up po neaktivite (docs/economy-system.md 2.1, 4.1, 6.1–6.3).
-- Cisty modul nad tabulkami – storage a engine API su mimo (sb2_storage, init).
-- Used by: sb2_economy_init (day tick), merchant hook (recompute, transakcia), sb2_market UI
-- Performance: recomputeItem hot path (<0.2 ms); dayTick cold path (<2 ms per market)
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
local sb2_pricing = sb2_load("sb2_pricing")
local sb2_prng = sb2_load("sb2_prng")
local sb2_migrations = sb2_load("sb2_migrations")
local sb2_supply = sb2_load("sb2_supply")
local sb2_price_history = sb2_load("sb2_price_history")

local sb2_market_state = {}

sb2_market_state.SCHEMA_VERSION = 3
sb2_market_state.PLAYER_TRACK_CAP = 8   -- KI-018: max roznych hracov v atribucii tlaku na polozku za den
sb2_market_state.STATE_TYPE = "market_state"

-- Public API (stable)
-- Novy prazdny stav stanice (schema 4.1).
function sb2_market_state.new(station_id, world_coords, day_index)
  sb2_util.require(type(station_id) == "string" and #station_id > 0, "new: station_id required")
  return {
    schema_version = sb2_market_state.SCHEMA_VERSION,
    station_id = station_id,
    world_coords = world_coords or {},
    last_recompute_day = day_index or 0,
    day_index = day_index or 0,
    daily_turnover = {},
    items = {},
    pending_events = {},
    outbound_events = {},
    history = sb2_price_history.new(),  -- denne ceny pre graf (docs/price-history.md)
    migration_history = {}
  }
end

-- Public API (stable)
-- Strukturalna validacia (no silent failures). Vrati true alebo error.
function sb2_market_state.validate(state)
  sb2_util.require(type(state) == "table", "validate: state must be table")
  sb2_util.require(state.schema_version == sb2_market_state.SCHEMA_VERSION,
    "validate: unexpected schema_version " .. tostring(state.schema_version))
  sb2_util.require(type(state.station_id) == "string", "validate: station_id missing")
  sb2_util.require(type(state.day_index) == "number", "validate: day_index missing")
  sb2_util.require(type(state.items) == "table", "validate: items missing")
  for name, item in pairs(state.items) do
    sb2_util.require(type(item.base_price) == "number", "validate: item " .. name .. " has no base_price")
    sb2_util.require(type(item.local_modifiers) == "table", "validate: item " .. name .. " has no local_modifiers")
  end
  -- aditivne polia (M5 groundwork, bez bumpu schemy): chybaju = OK, zly typ = chyba
  sb2_util.require(state.contract_watch == nil or type(state.contract_watch) == "table", "validate: contract_watch must be a list")
  for i = 1, #(state.contract_watch or {}) do
    local w = state.contract_watch[i]
    sb2_util.require(type(w) == "table" and type(w.id) == "string" and type(w.item) == "string"
      and type(w.expires_day) == "number", "validate: contract_watch #" .. i .. " is malformed")
  end
  local rt = state.rep_tiers
  sb2_util.require(rt == nil or (type(rt) == "table" and type(rt.owner) == "string"
    and (rt.by_uuid == nil or type(rt.by_uuid) == "table")), "validate: rep_tiers is malformed")
  local pr = state.power_rows
  sb2_util.require(pr == nil or (type(pr) == "table" and (pr.home == nil or type(pr.home) == "table")
    and (pr.tariff == nil or type(pr.tariff) == "table")), "validate: power_rows is malformed")
  sb2_util.require(state.delivered_ids == nil or type(state.delivered_ids) == "table", "validate: delivered_ids must be a list")
  for i = 1, #(state.delivered_ids or {}) do
    sb2_util.require(type(state.delivered_ids[i]) == "string", "validate: delivered_ids must contain strings")
  end
  sb2_util.require(state.outbound_events == nil or type(state.outbound_events) == "table", "validate: outbound_events must be a list")
  sb2_util.require(state.outbound_seq == nil or type(state.outbound_seq) == "number", "validate: outbound_seq must be a number")
  -- KI-018: kto dnes najviac tlacil cenu (volitelne, bez bumpu schemy)
  for name, item in pairs(state.items) do
    sb2_util.require(item.pressure_player == nil or type(item.pressure_player) == "string", "validate: item " .. name .. " pressure_player must be a string")
    sb2_util.require(item.pressure_by_player == nil or type(item.pressure_by_player) == "table", "validate: item " .. name .. " pressure_by_player must be a table")
  end
  -- hracove obchody u obchodnikov (docs/player-trade-loop.md, sb2_trade_report): dedupe kruh + denne stropy, bez bumpu schemy
  local pt = state.player_trades
  sb2_util.require(pt == nil or (type(pt) == "table" and type(pt.day) == "number" and type(pt.ids) == "table"
    and type(pt.units) == "table"), "validate: player_trades must be { day, ids, units }")
  -- industrial chains (docs/industrial-chains.md 7.3): additive fields, missing = none, wrong type = error
  for name, item in pairs(state.items) do
    local m, c = item.local_modifiers, item.chain_reason
    sb2_util.require(m.chain_input == nil or type(m.chain_input) == "number", "validate: item " .. name .. " chain_input must be a number")
    sb2_util.require(m.chain_cap == nil or type(m.chain_cap) == "number", "validate: item " .. name .. " chain_cap must be a number")
    sb2_util.require(c == nil or (type(c) == "table" and type(c.input) == "string" and type(c.pct) == "number"
      and (c.cause == nil or (type(c.cause) == "table" and type(c.cause.label) == "string"))),
      "validate: item " .. name .. " chain_reason must be { input, pct, cause }")
  end
  local cs = state.chain_station
  sb2_util.require(cs == nil or (type(cs) == "table" and (cs.exports == nil or type(cs.exports) == "table")
    and (cs.cut == nil or type(cs.cut) == "table") and (cs.cause == nil or type(cs.cause) == "table")),
    "validate: chain_station must be { exports, cut, cause }")
  sb2_price_history.validate(state.history)
  sb2_supply.validateMarket(state.supply)  -- availability signal (KI-021), additive field
  return true
end

-- Public API (stable)
-- Zabezpeci zaznam itemu; params z sb2_economy_tags.getItemParams.
function sb2_market_state.ensureItem(state, item_name, base_price, params)
  local item = state.items[item_name]
  if item then
    return item
  end
  sb2_util.require(type(base_price) == "number", "ensureItem: base_price required for " .. item_name)
  sb2_util.require(type(params) == "table", "ensureItem: params required for " .. item_name)
  item = {
    base_price = base_price,
    params = {
      category = params.category,
      daily_turnover_baseline = params.daily_turnover_baseline,
      decay_factor = params.decay_factor,
      jitter_amplitude = params.jitter_amplitude
    },
    local_modifiers = { supply_demand = 1.0, station_specialization = 1.0 },
    regional_modifiers_cached = { trade_flow = 0.0 },
    global_modifiers_cached = {},
    active_sources = {},
    player_pressure = 0.0,
    jitter = 0.0,
    last_final_price = base_price,
    previous_final_price = base_price,
    top_reasons_cache = {}
  }
  state.items[item_name] = item
  state.daily_turnover[item_name] = 0
  return item
end

-- Public API (stable)
-- Prepocet jedneho itemu. context = { regional = {label=val}, global = {label=val} }
-- (hodnoty z universe stavu; nil = pouzi cache). Zapise last_final_price a
-- top_reasons_cache (5.3). Vrati vysledok sb2_pricing.computePrice.
function sb2_market_state.recomputeItem(state, item_name, cfg, context)
  local item = state.items[item_name]
  sb2_util.require(item ~= nil, "recomputeItem: unknown item " .. tostring(item_name))
  context = context or {}
  if context.regional then
    for label, value in pairs(context.regional) do
      item.regional_modifiers_cached[label] = value
    end
  end
  if context.global then
    for label, value in pairs(context.global) do
      item.global_modifiers_cached[label] = value
    end
  end
  -- availability -> price multiplier (economy-system.md 2.5); without a signal the stored value stays
  if state.supply ~= nil and state.supply[item.params.category] ~= nil then
    local scfg = sb2_supply.config()
    item.local_modifiers.supply_demand = sb2_supply.priceFactor(
      sb2_supply.pricedLevel(state, item.params.category, scfg), scfg)
  end
  local result = sb2_pricing.computePrice(item, cfg)
  item.last_final_price = result.final_price
  item.top_reasons_cache = sb2_pricing.topReasons(item, cfg)
  state.last_recompute_day = state.day_index
  return result
end

-- Public API (stable)
function sb2_market_state.recomputeAll(state, cfg, context)
  local names = sb2_util.sortedKeys(state.items)
  for i = 1, #names do
    sb2_budget.tick()
    sb2_market_state.recomputeItem(state, names[i], cfg, context)
  end
end

-- Public API (stable)
-- Zapise aktualne ceny ako cenu dna state.day_index do historie (upsert, docs/price-history.md 1).
function sb2_market_state.recordHistory(state)
  sb2_budget.tick()
  local prices = {}
  for name, item in pairs(state.items) do prices[name] = item.last_final_price end
  sb2_price_history.record(state.history, state.day_index, prices)
end

-- Public API (stable)
-- Cena je zastarana, ak posledny recompute je starsi ako recompute_max_age_days (2.1).
function sb2_market_state.isStale(state, cfg)
  return (state.day_index - state.last_recompute_day) >= cfg.recompute_max_age_days
end

-- Internal (KI-018): pripise objem hracovi a prepocita vodcu (pressure_player).
-- Co-op pravidlo: v dennom okne "vinnikom" je hrac s najvacsim hrubym objemom (kupa aj predaj);
-- pri rovnosti ostava doterajsi vodca. Iba meno (nie uuid); max PLAYER_TRACK_CAP roznych mien za den
-- (dalsi hrac sa do atribucie nedostane, tlak sa aplikuje normalne).
local function _attributePlayer(item, player, volume)
  local by = item.pressure_by_player
  if by == nil then by = {}; item.pressure_by_player = by end
  if by[player] == nil then
    local n = 0
    for _ in pairs(by) do n = n + 1 end
    if n >= sb2_market_state.PLAYER_TRACK_CAP then return end
  end
  by[player] = (by[player] or 0) + volume
  local leader = item.pressure_player
  if leader == nil or by[player] > (by[leader] or 0) then item.pressure_player = player end
end

-- Internal: denny reset atribucie (spolu s player_pressure)
local function _resetPlayer(item)
  item.pressure_player = nil
  item.pressure_by_player = nil
end

-- Public API (stable)
-- Hracska transakcia (3.4, 6.2, 6.3). Vrati { pressure, delta, share, extreme }.
-- extreme = nil alebo outbound event pre susedne stanice.
-- player (volitelne, KI-018): meno hraca (neprazdny string, bez uuid); zapise sa do item.pressure_player
-- a Event Log ho ukaze v market.player_pressure.
function sb2_market_state.applyTransaction(state, item_name, volume, is_sell, cfg, player)
  local item = state.items[item_name]
  sb2_util.require(item ~= nil, "applyTransaction: unknown item " .. tostring(item_name))
  sb2_util.require(type(volume) == "number" and volume > 0, "applyTransaction: volume must be > 0")
  sb2_util.require(player == nil or (type(player) == "string" and #player > 0), "applyTransaction: player must be a non-empty string or nil")
  if player ~= nil then _attributePlayer(item, player, volume) end

  local baseline = item.params.daily_turnover_baseline
  local pressure, delta, share = sb2_pricing.applyPlayerPressure(item.player_pressure, volume, baseline, is_sell, cfg)
  item.player_pressure = pressure
  state.daily_turnover[item_name] = (state.daily_turnover[item_name] or 0) + volume
  -- stock effect: signal moves now, price only from the next day (today's price effect = pressure)
  if item.params.category ~= nil then
    -- the signal is per category: normalise by the CATEGORY turnover, not the item's own (a rare item
    -- must not move the whole category), KI-031
    sb2_supply.applyTrade(state, item.params.category, volume,
      sb2_supply.categoryBaseline(item.params.category, baseline), is_sell, sb2_supply.config())
  end

  local extreme = nil
  if share > cfg.extreme_share_threshold then
    extreme = {
      type = is_sell and "extreme_glut" or "extreme_scarcity",
      item = item_name,
      source_station = state.station_id,
      magnitude = (is_sell and -1 or 1) * cfg.extreme_neighbor_modifier,
      day = state.day_index + 1,
      expires_day = state.day_index + 1 + cfg.extreme_neighbor_days,
      target = "neighbors",
      category = item.params.category,
      seq = (state.outbound_seq or 0) + 1  -- monotonne cislo pre ack (sb2_economy_day.commitDelivery)
    }
    state.outbound_seq = extreme.seq
    state.outbound_events[#state.outbound_events + 1] = extreme
  end

  sb2_market_state.recomputeItem(state, item_name, cfg)
  sb2_market_state.recordHistory(state)
  return { pressure = pressure, delta = delta, share = share, extreme = extreme }
end

-- Internal: regional_event / global_event musia niest categories (KI-006).
-- Zoznam neprazdnych stringov; "*" = vsetky kategorie. Ziadny tichy default.
local function _requireCategories(event, where)
  local c = event.categories
  sb2_util.require(type(c) == "table" and #c > 0,
    where .. ": " .. tostring(event.type) .. " '" .. tostring(event.label) .. "' needs non-empty categories list (use {\"*\"} for all)")
  for i = 1, #c do
    sb2_util.require(type(c[i]) == "string" and #c[i] > 0, where .. ": categories must contain non-empty strings")
  end
end

-- Internal: patri item (params.category) do zoznamu categories? "*" = vsetko.
local function _categoryMatches(item, categories)
  for i = 1, #categories do
    if categories[i] == "*" or categories[i] == item.params.category then return true end
  end
  return false
end

-- Internal: volitelny filter `items` (zoznam nazvov); nil = bez filtra (iba categories).
local function _itemMatches(name, items)
  if items == nil then return true end
  for i = 1, #items do
    if items[i] == name then return true end
  end
  return false
end

-- Public API (stable)
-- Zaradi event do pending_events. Typy:
--   trade_flow_departure / trade_flow_arrival: { item, magnitude, day, [reason] }
--   regional_event: { label, magnitude, day, expires_day, categories }  (napr. blokada)
--   global_event:   { label, magnitude, day, expires_day, categories }  (multiplikativne, base 1.0)
-- categories (povinne pre regional/global, chyba = error): zoznam ekonomickych kategorii
-- (item.params.category, cez sb2_economy_tags) alebo {"*"} = vsetky itemy. Volitelne
-- `items` (zoznam nazvov itemov) zuzi regional/global event na konkretne itemy v categories
-- (napr. extreme_glut susedov). Volitelne `reason` ({key, params}) sa len prenasa (UI cez sb2_faction_economy.formatReason).
function sb2_market_state.queueEvent(state, event)
  sb2_util.require(type(event.type) == "string", "queueEvent: type required")
  sb2_util.require(type(event.day) == "number", "queueEvent: day required")
  if event.type == "regional_event" or event.type == "global_event" then
    _requireCategories(event, "queueEvent")
  end
  state.pending_events[#state.pending_events + 1] = event
end

-- Internal: aplikuje jeden event na stav
local function _applyEvent(state, event)
  if event.type == "trade_flow_departure" or event.type == "trade_flow_arrival" then
    local item = state.items[event.item]
    if item then
      local sign = (event.type == "trade_flow_arrival") and 1 or -1
      -- prichod tovaru = vacsia ponuka = nizsia cena; odchod = vyssia
      item.regional_modifiers_cached.trade_flow =
        (item.regional_modifiers_cached.trade_flow or 0) - sign * event.magnitude
      sb2_price_history.addFlow(state.history, sign == 1 and "arrivals" or "departures", event.item, state.day_index)
      if event.reason ~= nil then
        -- dovod konvoja {key, params} (M7): posledny event drzi text, zije s modifikatorom
        item.event_reasons = item.event_reasons or {}
        item.event_reasons.trade_flow = event.reason
      end
    end
  elseif event.type == "regional_event" or event.type == "global_event" then
    _requireCategories(event, "applyEvent")
    local names = sb2_util.sortedKeys(state.items)
    for i = 1, #names do
      local item = state.items[names[i]]
      if _categoryMatches(item, event.categories) and _itemMatches(names[i], event.items) then
        if event.type == "regional_event" then
          item.regional_modifiers_cached[event.label] = event.magnitude
        else
          item.global_modifiers_cached[event.label] = event.magnitude
        end
        if event.expires_day then
          item.active_sources[event.label] = event.expires_day
        end
        if event.reason ~= nil then
          -- dovod {key, params} pre UI (KI-007); zije dalej s modifikatorom
          item.event_reasons = item.event_reasons or {}
          item.event_reasons[event.label] = event.reason
        end
      end
    end
  else
    error("[SB2] unknown pending event type: " .. tostring(event.type))
  end
end

-- Public API (stable)
-- Otvorene zmluvy stanice (aditivne pole, max 4; merchant hook z neho skryva item). Vrati true ak sa zmenili.
function sb2_market_state.setContractWatch(state, list)
  sb2_util.require(type(list) == "table", "setContractWatch: list required")
  local function sig(l)
    local out = {}
    for i = 1, #(l or {}) do
      out[i] = tostring(l[i].id) .. ":" .. tostring(l[i].item) .. ":" .. tostring(l[i].expires_day) .. ":" .. tostring(l[i].hide)
    end
    return table.concat(out, ",")
  end
  local changed = sig(list) ~= sig(state.contract_watch)
  local copy = {}
  for i = 1, #list do
    local w = list[i]
    copy[i] = { id = w.id, item = w.item, posted_day = w.posted_day, expires_day = w.expires_day, hide = w.hide == true }
  end
  state.contract_watch = copy
  return changed
end

-- Public API (stable): urovne hracov u vlastnika stanice (docs/faction-reputation.md 8.3), cele nahradenie.
-- tiers = { owner, by_uuid = { [uuid] = uroven } } | {} | nil. Vrati true ak sa nieco zmenilo.
function sb2_market_state.setRepTiers(state, tiers)
  local new = nil
  if type(tiers) == "table" and type(tiers.owner) == "string" then
    new = { owner = tiers.owner }
    if type(tiers.by_uuid) == "table" and next(tiers.by_uuid) ~= nil then
      new.by_uuid = {}
      for uuid, tier in pairs(tiers.by_uuid) do new.by_uuid[uuid] = tier end
    end
  end
  local function sig(t)
    if t == nil then return "" end
    local keys, out = {}, { t.owner }
    for k in pairs(t.by_uuid or {}) do keys[#keys + 1] = k end
    table.sort(keys)
    for i = 1, #keys do out[#out + 1] = keys[i] .. "=" .. tostring(t.by_uuid[keys[i]]) end
    return table.concat(out, ",")
  end
  local changed = sig(new) ~= sig(state.rep_tiers)
  state.rep_tiers = new
  return changed
end

-- Internal: jeden osobny riadok mocnosti { pct, uuids = {..}, faction? } alebo nil
local function _powerRow(r)
  if type(r) ~= "table" or type(r.pct) ~= "number" or r.pct ~= r.pct or type(r.uuids) ~= "table" then return nil end
  local uuids = {}
  for i = 1, #r.uuids do
    if type(r.uuids[i]) == "string" then uuids[#uuids + 1] = r.uuids[i] end
  end
  table.sort(uuids)
  if #uuids == 0 then return nil end
  return { pct = r.pct, uuids = uuids, faction = type(r.faction) == "string" and r.faction or nil }
end

-- Internal: firemna pritomnost { name, color?, species?, status, garrison?, u?, tariff } alebo nil (iba pri `home`)
local function _coRow(c)
  if type(c) ~= "table" or type(c.name) ~= "string" then return nil end
  local function str(v, n) return type(v) == "string" and v:sub(1, n) or nil end
  local function int(v, lo, hi)
    if type(v) ~= "number" or v ~= v then return nil end
    return math.max(lo, math.min(hi, math.floor(v + 0.5)))
  end
  return { name = c.name:sub(1, 64), color = str(c.color, 16), species = str(c.species, 32),
    status = c.status == "occupied" and "occupied" or "owned", garrison = int(c.garrison, 0, 3), u = int(c.u, 0, 100),
    tariff = type(c.tariff) == "number" and c.tariff == c.tariff and math.max(0, math.min(1, c.tariff)) or 0 }
end

-- Public API (stable): osobne cenove riadky mocnosti hracov (docs/player-power.md 6.5), cele nahradenie.
-- rows = { home = { pct, uuids }, tariff = { faction, pct, uuids }, co = { name, color, species, status, garrison,
-- u, tariff } } | nil (aditivne polia, bez bumpu schemy; `co` = firemne stráže, iba s `home`).
-- Vrati true ak sa nieco zmenilo.
function sb2_market_state.setPowerRows(state, rows)
  local new = nil
  if type(rows) == "table" then
    local home, tariff = _powerRow(rows.home), _powerRow(rows.tariff)
    if home ~= nil or tariff ~= nil then new = { home = home, tariff = tariff, co = home and _coRow(rows.co) or nil } end
  end
  local function sig(t)
    if t == nil then return "" end
    local out = {}
    for _, k in ipairs({ "home", "tariff" }) do
      local r = t[k]
      out[#out + 1] = r and (k .. ":" .. tostring(r.faction) .. ":" .. tostring(r.pct) .. ":" .. table.concat(r.uuids, ",")) or k
    end
    local c = t.co
    if c ~= nil then
      out[#out + 1] = "co:" .. table.concat({ c.name, tostring(c.color), tostring(c.species), c.status, tostring(c.garrison),
        tostring(c.u), tostring(c.tariff) }, ":")
    end
    return table.concat(out, "|")
  end
  local changed = sig(new) ~= sig(state.power_rows)
  state.power_rows = new
  return changed
end

-- Public API (stable): mnozina itemov skrytych u obchodnikov (otvorene zmluvy s hide), prazdna = {}
function sb2_market_state.hiddenItems(state, day)
  local out = {}
  for i = 1, #(state.contract_watch or {}) do
    local w = state.contract_watch[i]
    if w.hide and day < w.expires_day then out[w.item] = true end
  end
  return out
end

-- Public API (stable): pocet otvorenych (neexpirovanych) zmluv stanice podla contract_watch
function sb2_market_state.openContracts(state, day)
  local n = 0
  for i = 1, #(state.contract_watch or {}) do
    if day < state.contract_watch[i].expires_day then n = n + 1 end
  end
  return n
end

-- Public API (stable)
-- Aplikuje vsetky pending events s day <= day a odstrani ich.
function sb2_market_state.applyPendingEvents(state, day)
  local remaining = {}
  for i = 1, #state.pending_events do
    sb2_budget.tick()
    local event = state.pending_events[i]
    if event.day <= day then
      _applyEvent(state, event)
    else
      remaining[#remaining + 1] = event
    end
  end
  state.pending_events = remaining
end

-- Internal: decay vsetkych modifikatorov itemu o `days` dni (3.5)
local function _decayItem(item, day_index, days, cfg)
  local factor = item.params.decay_factor or cfg.default_decay_factor
  for label, value in pairs(item.local_modifiers) do
    item.local_modifiers[label] = sb2_pricing.decay(value, 1.0, factor, days)
  end
  for label, value in pairs(item.global_modifiers_cached) do
    local expires = item.active_sources[label]
    if expires and day_index < expires then
      -- aktivny zdroj: decay_factor = 1.0 (3.5)
    else
      item.global_modifiers_cached[label] = sb2_pricing.decay(value, 1.0, factor, days)
      item.active_sources[label] = nil
    end
  end
  for label, value in pairs(item.regional_modifiers_cached) do
    local expires = item.active_sources[label]
    if expires and day_index < expires then
      -- aktivny zdroj, neklesa
    else
      item.regional_modifiers_cached[label] = sb2_pricing.decay(value, 0.0, factor, days)
      item.active_sources[label] = nil
    end
  end
end

-- Internal: deterministicky jitter pre jeden nahodny item (3.6)
local function _applyJitter(state, world_seed, cfg)
  local names = sb2_util.sortedKeys(state.items)
  for i = 1, #names do
    state.items[names[i]].jitter = 0.0
  end
  if #names == 0 then return nil end
  local prng = sb2_prng.new(sb2_prng.hash(world_seed or "", state.station_id, state.day_index))
  local chosen = names[prng:nextInt(1, #names)]
  local item = state.items[chosen]
  item.jitter = prng:jitter(item.params.jitter_amplitude or cfg.default_jitter_amplitude)
  return chosen
end

-- Internal: jitter dna; opts.jitter == false (predpoved, docs/galactic-almanac.md 3.3) = vsetky 0 bez hodu
local function _jitterStep(state, world_seed, cfg, opts)
  if opts ~= nil and opts.jitter == false then
    for _, item in pairs(state.items) do item.jitter = 0.0 end
  else
    _applyJitter(state, world_seed, cfg)
  end
end

-- Public API (stable)
-- Jeden sb2_economy_day tick (2.1): day_index +1, reset denneho obratu a
-- hracskeho tlaku, decay, jitter, pending events, recompute.
-- opts (volitelne): { jitter = false } iba pre predpoved.
function sb2_market_state.dayTick(state, cfg, world_seed, opts)
  state.day_index = state.day_index + 1
  local names = sb2_util.sortedKeys(state.items)
  for i = 1, #names do
    local item = state.items[names[i]]
    item.previous_final_price = item.last_final_price   -- "delta vs vcera" pre breakdown (5.4)
    state.daily_turnover[names[i]] = 0
    item.player_pressure = 0.0
    _resetPlayer(item)
    _decayItem(item, state.day_index, 1, cfg)
    sb2_budget.tick()
  end
  if state.supply ~= nil then sb2_supply.rollDay(state, 1, sb2_supply.config()) end
  _jitterStep(state, world_seed, cfg, opts)
  sb2_market_state.applyPendingEvents(state, state.day_index)
  sb2_market_state.recomputeAll(state, cfg)
  sb2_market_state.recordHistory(state)
end

-- Public API (stable)
-- Catch-up po neaktivite (6.1): do inactivity_threshold_days tikaj po dnoch,
-- nad prah aplikuj decay v jednom batchi. Vrati pocet dobehnutych dni.
function sb2_market_state.advanceTo(state, target_day, cfg, world_seed, opts)
  local elapsed = target_day - state.day_index
  if elapsed <= 0 then return 0 end
  if elapsed <= cfg.inactivity_threshold_days then
    for _ = 1, elapsed do
      sb2_market_state.dayTick(state, cfg, world_seed, opts)
    end
    return elapsed
  end
  -- batch: n-nasobny decay, jeden reset, jeden jitter pre cielovy den
  local names = sb2_util.sortedKeys(state.items)
  state.day_index = target_day
  for i = 1, #names do
    local item = state.items[names[i]]
    item.previous_final_price = item.last_final_price
    state.daily_turnover[names[i]] = 0
    item.player_pressure = 0.0
    _resetPlayer(item)
    _decayItem(item, state.day_index, elapsed, cfg)
    sb2_budget.tick()
  end
  if state.supply ~= nil then sb2_supply.rollDay(state, elapsed, sb2_supply.config()) end
  _jitterStep(state, world_seed, cfg, opts)
  sb2_market_state.applyPendingEvents(state, state.day_index)
  sb2_market_state.recomputeAll(state, cfg)
  sb2_market_state.recordHistory(state)
  return elapsed
end

-- Internal: top_reasons s pripojenym `reason` ({key, params}) z eventu, ak ho nesie
local function _reasonsWithText(item)
  local out = {}
  local src = item.top_reasons_cache or {}
  for i = 1, #src do
    local r = sb2_util.deepCopy(src[i])
    local ev = item.event_reasons and item.event_reasons[r.label]
    if ev ~= nil then r.reason = ev end
    if r.label == "chain_input" and item.chain_reason ~= nil then r.chain = sb2_util.deepCopy(item.chain_reason) end
    out[i] = r
  end
  return out
end

-- Public API (stable)
-- Riadky pre breakdown panel (5.4): item | base | M_local | A_regional | M_global | tlak | final | delta vs vcera
-- "vcera" = cena na konci predchadzajuceho dna (snapshot v dayTick / advanceTo)
function sb2_market_state.breakdownRows(state, cfg)
  local rows = {}
  local names = sb2_util.sortedKeys(state.items)
  for i = 1, #names do
    local item = state.items[names[i]]
    local previous = item.previous_final_price or item.base_price
    local result = sb2_pricing.computePrice(item, cfg)
    rows[#rows + 1] = {
      item = names[i],
      category = item.params.category,
      base = item.base_price,
      m_local = result.m_local,
      a_regional = result.a_regional,
      m_global = result.m_global,
      p_pressure = result.p_pressure,
      pressure_player = item.pressure_player,  -- KI-018: kto dnes najviac tlacil (terminal detail)
      final = result.final_price,
      delta_pct = previous > 0 and sb2_util.round((result.final_price - previous) / previous * 100) or 0,
      top_reasons = _reasonsWithText(item)
    }
  end
  return rows
end

-- Public API (stable)
-- Ochrana proti dvojitemu doruceniu (m4 doc 2.0.4): kruhovy zoznam poslednych
-- delivery_id. Aditivne pole `delivered_ids`, bez bumpu schemy.
function sb2_market_state.hasDelivered(state, delivery_id)
  local ids = state.delivered_ids
  if ids == nil then return false end
  for i = 1, #ids do
    if ids[i] == delivery_id then return true end
  end
  return false
end

-- Public API (stable)
-- Zapise delivery_id; zoznam drzi najviac `max_ids` (najstarsie preč). Vrati pocet orezanych.
function sb2_market_state.markDelivered(state, delivery_id, max_ids)
  sb2_util.require(type(delivery_id) == "string" and #delivery_id > 0, "markDelivered: delivery_id required")
  sb2_util.require(type(max_ids) == "number" and max_ids >= 1, "markDelivered: max_ids must be >= 1")
  state.delivered_ids = state.delivered_ids or {}
  if sb2_market_state.hasDelivered(state, delivery_id) then return 0 end
  local ids = state.delivered_ids
  ids[#ids + 1] = delivery_id
  local pruned = 0
  while #ids > max_ids do
    table.remove(ids, 1)
    pruned = pruned + 1
  end
  return pruned
end

-- Public API (stable)
-- Outbound eventy (extreme_glut / extreme_scarcity) cakajuce na potvrdenie hostom.
-- `ack_seq` = najvyssie seq, ktore host uz presmeroval; tie sa zahodia. Starsie eventy
-- bez `seq` (pred M5) dostanu seq lazy. Vrati kopie nepotvrdenych eventov (poradie seq).
function sb2_market_state.pendingOutbound(state, ack_seq)
  sb2_util.require(type(ack_seq) == "number", "pendingOutbound: ack_seq must be a number")
  local list = state.outbound_events or {}
  local seq = state.outbound_seq or 0
  local keep = {}
  for i = 1, #list do
    local ev = list[i]
    if ev.seq == nil then
      seq = seq + 1
      ev.seq = seq
    end
    if ev.seq > ack_seq then keep[#keep + 1] = ev end
  end
  if #list > 0 or state.outbound_seq ~= nil then state.outbound_seq = seq end
  state.outbound_events = keep
  local out = {}
  for i = 1, #keep do out[i] = sb2_util.deepCopy(keep[i]) end
  return out
end

-- Migracia v1 -> v2 (KI-006): pending regional/global eventy dostali povinne
-- categories. Vo v1 zasahovali vsetky itemy, preto stare eventy dostanu {"*"}.
-- sb2_migrations.migrate pracuje nad kopiou stavu (backup pred migraciou).
sb2_migrations.register(sb2_market_state.STATE_TYPE, 1, function(state)
  local pending = state.pending_events or {}
  for i = 1, #pending do
    local e = pending[i]
    if (e.type == "regional_event" or e.type == "global_event") and e.categories == nil then
      e.categories = { "*" }
    end
  end
  state.schema_version = 2
  return state
end)

-- Migracia v2 -> v3 (docs/price-history.md): historia cien pre graf; stare savy zacinaju s prazdnou.
sb2_migrations.register(sb2_market_state.STATE_TYPE, 2, function(state)
  state.history = sb2_price_history.new()
  state.schema_version = 3
  return state
end)

_G["sb2_market_state"] = sb2_market_state
return sb2_market_state
