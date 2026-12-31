-- mod/scripts/sb2_supply.lua
-- Availability signal (docs/economy-system.md 2.5, KI-021): ONE meaning across all modules.
--   availability = how much of a category a station has: 1.0 = normal, < 1 = shortage, > 1 = surplus.
-- Universe side (authoritative, every known station, once per economic day):
--   known_stations[i].availability = { [category] = base }  production/consumption/convoys/blockade, decay to 1.0
--   known_stations[i].player_stock = { [category] = offset } copy of the player offset last reported by the world
--   known_stations[i].category_snapshot = clamp(base + offset)  read by trade flow, FIS, event log, mirror
-- World side (market state, additive field):
--   market_state.supply = { [category] = { base, player, today } }
--   base   = copy of the universe base (set by delivery)
--   player = player trades of previous days (priced through local_modifiers.supply_demand)
--   today  = player trades of the current day: part of the signal, NOT of the price (today's price effect
--            is player_pressure, so a trade is never priced twice)
-- local_modifiers.supply_demand stays a PRICE multiplier (> 1 = dearer) derived by priceFactor().
-- Used by: sb2_economy_day, sb2_market_state, sb2_trade_flow (snapshot)
-- Performance: cold path (day tick, trade); priceFactor is a few arithmetic operations
-- Lua 5.1 compatible.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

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
local sb2_station = sb2_load("sb2_station")
local sb2_faction_state = sb2_load("sb2_faction_state")

local sb2_supply = {}

sb2_supply.CONFIG_PATH = "/configs/sb2_supply.config"

local NUMBERS = { "min_availability", "max_availability", "recovery_factor", "default_consumption",
  "default_production", "convoy_arrival_relief", "convoy_departure_cost", "blockade_drain",
  "player_coefficient", "player_max_per_trade", "player_max_total", "price_slope", "price_min_factor",
  "price_max_factor" }

-- Public API (stable)
function sb2_supply.validateConfig(cfg)
  sb2_util.require(type(cfg) == "table", "supply config must be a table")
  sb2_util.require(cfg.schema_version == 1, "supply config schema_version must be 1")
  for i = 1, #NUMBERS do
    local v = cfg[NUMBERS[i]]
    sb2_util.require(type(v) == "number" and v >= 0, "supply config: '" .. NUMBERS[i] .. "' must be a number >= 0")
  end
  sb2_util.require(cfg.min_availability < 1 and cfg.max_availability > 1,
    "supply config: min_availability < 1 < max_availability required")
  sb2_util.require(cfg.recovery_factor <= 1, "supply config: 'recovery_factor' must be <= 1")
  sb2_util.require(cfg.price_min_factor <= 1 and cfg.price_max_factor >= 1,
    "supply config: price_min_factor <= 1 <= price_max_factor required")
  sb2_util.require(type(cfg.categories) == "table", "supply config: 'categories' must be an object")
  for name, row in pairs(cfg.categories) do
    sb2_util.require(type(row) == "table" and type(row.consumption) == "number" and row.consumption >= 0
      and type(row.production) == "number" and row.production >= 0,
      "supply config: categories." .. tostring(name) .. " needs consumption and production >= 0")
  end
  return true
end

local cached = nil

-- Public API (stable): validated config (loaded once)
function sb2_supply.config()
  local cfg = sb2_config.load(sb2_supply.CONFIG_PATH)
  if cfg ~= cached then
    sb2_supply.validateConfig(cfg)
    cached = cfg
  end
  return cfg
end

sb2_supply.TAGS_PATH = "/configs/sb2_economy_tags.config"

-- Public API (stable): daily turnover of a whole category (economy tags category_defaults). A category
-- without defaults is not simulated by the universe; then the caller's item baseline is used.
function sb2_supply.categoryBaseline(category, item_baseline)
  local tags = sb2_config.load(sb2_supply.TAGS_PATH)
  local def = tags.category_defaults[category]
  if def == nil then return item_baseline end
  sb2_util.require(type(def.daily_turnover_baseline) == "number" and def.daily_turnover_baseline > 0,
    "economy tags: category_defaults." .. tostring(category) .. ".daily_turnover_baseline must be > 0")
  return def.daily_turnover_baseline
end

-- Public API (stable): base + player offset, bounded
function sb2_supply.level(base, offset, cfg)
  return sb2_util.clamp((base or 1.0) + (offset or 0), cfg.min_availability, cfg.max_availability)
end

-- Public API (stable): availability -> price multiplier (shortage = dearer)
function sb2_supply.priceFactor(availability, cfg)
  return sb2_util.clamp(1 + cfg.price_slope * (1 - availability), cfg.price_min_factor, cfg.price_max_factor)
end

-- Internal: player offset after `days` day ticks
local function _decayOffset(value, days, cfg)
  local v = value * cfg.recovery_factor ^ days
  if math.abs(v) < 0.001 then return 0 end
  return v
end

-- ------------------------------------------------------------------ world side (market state)

local function _entry(state, category)
  state.supply = state.supply or {}
  local e = state.supply[category]
  if e == nil then
    e = { base = 1.0, player = 0, today = 0 }
    state.supply[category] = e
  end
  return e
end

-- Public API (stable): validation of the optional market_state.supply field
function sb2_supply.validateMarket(supply)
  if supply == nil then return true end
  sb2_util.require(type(supply) == "table", "validate: supply must be a table")
  for category, e in pairs(supply) do
    sb2_util.require(type(e) == "table" and type(e.base) == "number" and type(e.player) == "number"
      and type(e.today) == "number", "validate: supply." .. tostring(category) .. " must be { base, player, today }")
  end
  return true
end

-- Public API (stable): priced level of a category, nil = market has no signal for it
function sb2_supply.pricedLevel(state, category, cfg)
  local e = state.supply and state.supply[category]
  if e == nil then return nil end
  return sb2_supply.level(e.base, e.player, cfg)
end

-- Public API (stable): signal level (including today's trades), 1.0 without data
function sb2_supply.marketLevel(state, category, cfg)
  local e = state.supply and state.supply[category]
  if e == nil then return 1.0 end
  return sb2_supply.level(e.base, e.player + e.today, cfg)
end

-- Public API (stable): player trade. Buy lowers availability, sell raises it.
function sb2_supply.applyTrade(state, category, volume, baseline, is_sell, cfg)
  local delta = math.min(cfg.player_coefficient * volume / math.max(1, baseline), cfg.player_max_per_trade)
  if not is_sell then delta = -delta end
  local e = _entry(state, category)
  local cap = cfg.player_max_total
  e.today = sb2_util.clamp(e.player + e.today + delta, -cap, cap) - e.player
end

-- Public API (stable): day boundary (days >= 1, batch catch-up): today's trades join the priced offset
function sb2_supply.rollDay(state, days, cfg)
  for _, e in pairs(state.supply or {}) do
    local v = _decayOffset(e.player, 1, cfg) + e.today
    e.player = days > 1 and _decayOffset(v, days - 1, cfg) or v
    e.today = 0
  end
end

-- Public API (stable): universe base from a delivery ({ [category] = number }); nil = keep current
function sb2_supply.setBase(state, base)
  if base == nil then return end
  sb2_util.require(type(base) == "table", "delivery.supply must be a table")
  for category, value in pairs(base) do
    sb2_util.require(type(value) == "number" and value == value, "delivery.supply." .. tostring(category) .. " must be a number")
    _entry(state, category).base = value
  end
end

-- Public API (stable): player offsets to report back to the universe
function sb2_supply.playerStock(state)
  local out = {}
  for category, e in pairs(state.supply or {}) do out[category] = e.player + e.today end
  return out
end

-- ------------------------------------------------------------------ universe side

-- Internal: faction of an active foreign blockade around the station, or false
local function _blockaded(rec, faction_state, day, factions)
  if faction_state == nil then return false end
  local key = rec.system_key
  if key == nil and type(rec.world_coords) == "table" and #rec.world_coords >= 3 then
    key = sb2_station.systemKey(rec.world_coords)
  end
  local events = sb2_faction_state.activeEvents(faction_state, day, "blockade")
  if #events == 0 then return false end
  local owner = sb2_faction_state.sphereOwner(faction_state, rec.station_id, factions)
  for i = 1, #events do
    local ev = events[i]
    if ev.faction ~= owner and (ev.target_station == rec.station_id or (key ~= nil and ev.regional_key == key)) then
      return ev.faction or true
    end
  end
  return false
end

-- Internal: industrial chains (docs/industrial-chains.md 5.4). Production of an exported category is cut
-- when the station is short of its input (yesterday's level = one day of lag) and consumes a little of it.
-- Returns ratio[category] (cut only), draws[input], cause[category].
local function _chainCut(rec, exports, chain_rules, blockaded, departed)
  local ratio, draws, cause = {}, {}, {}
  if chain_rules == nil or not chain_rules.enabled then return ratio, draws, cause end
  local low, full, floor = chain_rules.supply.low, chain_rules.supply.full, chain_rules.supply.floor
  local rows = {}
  for i = 1, #chain_rules.category_chains do
    local row = chain_rules.category_chains[i]
    if exports[row["out"]] then
      local have = rec.availability[row["in"]] or 1.0
      local r = floor + (1 - floor) * sb2_util.clamp((have - low) / (full - low), 0, 1)
      rows[#rows + 1] = row
      if r < (ratio[row["out"]] or 1) then
        ratio[row["out"]] = r
        local c = { ["in"] = row["in"], kind = "use" }
        if blockaded then
          c.kind = "blockade"
          if type(blockaded) == "string" then c.faction = blockaded end
        elseif departed[row["in"]] then
          c.kind = "convoy"
        end
        cause[row["out"]] = c
      end
    end
  end
  for i = 1, #rows do
    local row = rows[i]
    draws[row["in"]] = (draws[row["in"]] or 0) + row.draw * (ratio[row["out"]] or 1)
  end
  return ratio, draws, cause
end

-- Public API (stable)
-- One economic day of one station. `flows` = universe.trade_flows; convoys count once
-- (arrive_day / depart_day in (rec.supply_day, day]). Idempotent per day.
function sb2_supply.stepStation(rec, categories, day, flows, blockaded, base_magnitude, cfg, chain_rules, dormant, explain)
  if rec.supply_day ~= nil and rec.supply_day >= day then return false end
  local since = rec.supply_day or (day - 1)
  local exports = {}
  for i = 1, #(rec.exports or {}) do exports[rec.exports[i]] = true end
  local convoy, departed = {}, {}
  for i = 1, #(flows or {}) do
    local c = flows[i]
    local scale = (base_magnitude > 0) and ((c.magnitude or base_magnitude) / base_magnitude) or 1
    if c.status ~= "lost" and c.dest_station == rec.station_id and c.arrive_day > since and c.arrive_day <= day then
      convoy[c.category] = (convoy[c.category] or 0) + cfg.convoy_arrival_relief * scale
    end
    if c.source_station == rec.station_id and c.depart_day > since and c.depart_day <= day then
      convoy[c.category] = (convoy[c.category] or 0) - cfg.convoy_departure_cost * scale
      departed[c.category] = true
    end
  end
  rec.availability = rec.availability or {}
  rec.category_snapshot = rec.category_snapshot or {}
  local ratio, draws, cause = _chainCut(rec, exports, chain_rules, blockaded, departed)
  rec.chain_cut = next(ratio) ~= nil and ratio or nil
  rec.chain_cause = next(cause) ~= nil and cause or nil
  for i = 1, #categories do
    local category = categories[i]
    local row = cfg.categories[category]
    local was = rec.availability[category] or 1.0
    local a = 1 + (was - 1) * cfg.recovery_factor
    local why = explain and { recovery = a - was, prod = 0, cons = 0, blockade = 0, convoy = 0 } or nil
    if exports[category] then
      local made = (row and row.production or cfg.default_production) * (ratio[category] or 1)
      a = a + made
      if why then why.prod = made end
    elseif not (dormant and dormant[category]) then
      local used = row and row.consumption or cfg.default_consumption
      a = a - used
      if why then why.cons = -used end
      if blockaded then
        a = a - cfg.blockade_drain
        if why then why.blockade = -cfg.blockade_drain end
      end
    end
    local draw = dormant and dormant[category] and 0 or draws[category] or 0
    a = sb2_util.clamp(a + (convoy[category] or 0) - draw, cfg.min_availability, cfg.max_availability)
    if why then
      why.convoy, why.chain = convoy[category] or 0, -draw
      explain[category] = why
    end
    rec.availability[category] = a
    local offset = rec.player_stock and rec.player_stock[category]
    if offset ~= nil then
      offset = _decayOffset(offset, 1, cfg)
      rec.player_stock[category] = offset
    end
    rec.category_snapshot[category] = sb2_supply.level(a, offset, cfg)
  end
  rec.supply_day = day
  return true
end

-- Public API (stable)
-- All known stations for day `day`. ctx = sb2_economy_day ctx (supply_cfg, tags, tfcfg, factions).
function sb2_supply.universeDay(universe, faction_state, day, ctx)
  local categories = sb2_util.sortedKeys(ctx.tags.category_defaults)
  -- bonusova kategoria bez jedineho exportera v galaxii je neutralna (ziadny odber), inak by
  -- ostala v trvalom nedostatku: konvoje vychadzaju iba z exporterov
  local dormant = {}
  for category in pairs(ctx.tfcfg.export_bonus_categories or {}) do dormant[category] = true end
  for i = 1, #universe.known_stations do
    local exports = universe.known_stations[i].exports or {}
    for k = 1, #exports do dormant[exports[k]] = nil end
  end
  for i = 1, #universe.known_stations do
    sb2_budget.tick()
    local rec = universe.known_stations[i]
    local explain = nil  -- predpoved (docs/galactic-almanac.md): prispevky dna po kategoriach
    if ctx.forecast ~= nil and ctx.forecast.explain ~= nil then
      explain = {}
      ctx.forecast.explain[rec.station_id] = explain
    end
    sb2_supply.stepStation(rec, categories, day, universe.trade_flows,
      _blockaded(rec, faction_state, day, ctx.factions), ctx.tfcfg.base_magnitude, ctx.supply_cfg, ctx.chain_rules, dormant,
      explain)
  end
end

_G["sb2_supply"] = sb2_supply
return sb2_supply
