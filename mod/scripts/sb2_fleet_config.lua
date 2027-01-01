-- mod/scripts/sb2_fleet_config.lua
-- Validacia /configs/sb2_fleet.config (flotila firmy, docs/player-power.md 9, 10, 16.1-16.2, faza P2). Chyba
-- pomenuje pole; chybny config vypne iba flotilu (mocnost P0/P1 bezi dalej).
-- Used by: sb2_fleet_host, sb2_universe_host (make_power), testy
-- Performance: one-time (pri init)
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_util = sb2_load("sb2_util")
local sb2_config = sb2_load("sb2_config")

local sb2_fleet_config = {}

sb2_fleet_config.PATH = "/configs/sb2_fleet.config"
-- rozkazy, ktore Lua pozna (vyhodnotenie je kod); typy lodi su iba data
sb2_fleet_config.ORDERS = { "escort", "patrol", "haul", "guard", "blockade", "return" }
sb2_fleet_config.OFFICER_ROLES = { "soldier", "engineer", "mechanic", "medic", "captain" }

local function _num(tbl, name, minimum, maximum, where)
  local v = tbl[name]
  sb2_util.require(type(v) == "number" and v == v and v >= minimum and v <= maximum,
    "fleet config: '" .. where .. name .. "' must be a number in " .. minimum .. ".." .. maximum)
end

local function _obj(tbl, name, where)
  sb2_util.require(type(tbl[name]) == "table", "fleet config: '" .. where .. name .. "' must be an object")
  return tbl[name]
end

local function _id(v) return type(v) == "string" and v:match("^[a-z0-9_]+$") ~= nil end

-- Public API (stable)
-- tier_ids = zoznam id urovni mocnosti (sb2_power.config tiers) v poradi; validuje sloty a min_tier.
function sb2_fleet_config.validate(cfg, tier_ids)
  sb2_util.require(type(cfg) == "table" and cfg.schema_version == 1, "fleet config: schema_version must be 1")
  sb2_util.require(type(cfg.enabled) == "boolean", "fleet config: 'enabled' must be a boolean")
  sb2_util.require(type(tier_ids) == "table" and #tier_ids >= 1, "fleet config: power tier ids required")
  local known_tier = {}
  for _, id in ipairs(tier_ids) do known_tier[id] = true end
  local slots = _obj(cfg, "slots", "")
  local last = -1
  for _, id in ipairs(tier_ids) do
    _num(slots, id, 0, 1000, "slots.")
    sb2_util.require(slots[id] >= last, "fleet config: 'slots' must not decrease with the power tier ('" .. id .. "')")
    last = slots[id]
  end
  for id in pairs(slots) do
    sb2_util.require(known_tier[id], "fleet config: 'slots." .. tostring(id) .. "' is not a power tier")
  end
  local types = _obj(cfg, "types", "")
  local n = 0
  for id, t in pairs(types) do
    local where = "types." .. tostring(id) .. "."
    sb2_util.require(_id(id) and type(t) == "table", "fleet config: ship type '" .. tostring(id) .. "' must be an id [a-z0-9_]")
    n = n + 1
    for _, f in ipairs({ "price", "upkeep" }) do _num(t, f, 0, 1e8, where) end
    _num(t, "s", 0, 100, where)
    _num(t, "speed", 0.05, 10, where)
    _num(t, "build_days", 0, 100, where)
    sb2_util.require(t.slot == 0.5 or t.slot == 1, "fleet config: '" .. where .. "slot' must be 0.5 or 1")
    sb2_util.require(type(t.crew) == "table" and #t.crew == 2, "fleet config: '" .. where .. "crew' must be [min, full]")
    _num(t.crew, 1, 1, 1000, where .. "crew.")
    _num(t.crew, 2, t.crew[1], 1000, where .. "crew.")
    sb2_util.require(known_tier[t.min_tier] == true, "fleet config: '" .. where .. "min_tier' must be a power tier id")
    sb2_util.require(type(t.role_mult) == "table", "fleet config: '" .. where .. "role_mult' must be an object")
    for order, m in pairs(t.role_mult) do
      local ok = false
      for _, o in ipairs(sb2_fleet_config.ORDERS) do if o == order then ok = true end end
      sb2_util.require(ok, "fleet config: '" .. where .. "role_mult." .. tostring(order) .. "' is not an order")
      _num(t.role_mult, order, 0, 10, where .. "role_mult.")
    end
  end
  sb2_util.require(n >= 1, "fleet config: 'types' must not be empty")
  sb2_util.require(type(cfg.names) == "table" and #cfg.names >= 1, "fleet config: 'names' must be a non-empty list")
  _num(cfg, "reserve_upkeep", 0, 1, "")
  local o = _obj(cfg, "orders", "")
  local ot = _obj(o, "types", "orders.")
  for _, id in ipairs(sb2_fleet_config.ORDERS) do
    local x = _obj(ot, id, "orders.types.")
    local where = "orders.types." .. id .. "."
    _num(x, "min_days", 0, 100, where)
    _num(x, "max_days", x.min_days, 100, where)
    sb2_util.require(known_tier[x.min_tier] == true, "fleet config: '" .. where .. "min_tier' must be a power tier id")
    sb2_util.require(x.needs == "any" or x.needs == "combat" or x.needs == "cargo",
      "fleet config: '" .. where .. "needs' must be any|combat|cargo")
  end
  for _, f in ipairs({ "max_encounter", "p_min", "p_max", "w_scratch", "w_loss", "secondary_weight", "co_war_risk",
    "hired_gang_raid_chance", "hired_gang_strength", "salvage_pct" }) do
    _num(o, f, 0, 1, "orders.")
  end
  sb2_util.require(o.p_min < o.p_max, "fleet config: 'orders.p_min' must be below p_max")
  _num(o, "k", 0.01, 100, "orders.")
  _num(o, "travel_units_per_day", 0.01, 1e6, "orders.")
  _num(o, "max_ship_losses_per_day", 0, 100, "orders.")
  _num(o, "odds_tolerance_pp", 0, 100, "orders.")
  _num(o, "cond_weak", 0, 100, "orders.")
  _num(o, "cond_return_only", 0, 100, "orders.")
  for _, f in ipairs({ "ally_mult", "quadrant_patrol_mult", "quadrant_upkeep_mult", "captain_mult" }) do
    _num(o, f, 0, 10, "orders.")
  end
  local th = _obj(o, "threat", "orders.")
  sb2_util.require(type(th.gang) == "table" and #th.gang == 2 and type(th.war) == "table" and #th.war == 2
    and type(th.co_war) == "table" and #th.co_war == 2 and type(th.station_defense) == "table"
    and #th.station_defense == 3 and type(th.blockade) == "number",
    "fleet config: 'orders.threat' needs gang [a, b], war [a, b], co_war [a, b], blockade n, station_defense [a, b, c]")
  local dmg = _obj(o, "damage", "orders.")
  _num(dmg, "damaged", 0, 100, "orders.damage.")
  _num(dmg, "lost", 0, 100, "orders.damage.")
  local cl = _obj(o, "crew_loss", "orders.")
  for _, f in ipairs({ "damaged", "lost", "wreck" }) do _num(cl, f, 0, 1, "orders.crew_loss.") end
  local mab = _obj(o, "max_active_blockades", "orders.")
  for id in pairs(mab) do
    sb2_util.require(known_tier[id], "fleet config: 'orders.max_active_blockades." .. tostring(id) .. "' is not a power tier")
    _num(mab, id, 0, 100, "orders.max_active_blockades.")
  end
  local e = _obj(cfg, "effects", "")
  for _, f in ipairs({ "fleet_escort", "fleet_patrol", "fleet_patrol_cap", "fleet_guard", "haul", "haul_cap", "haul_magnitude",
    "haul_magnitude_cap", "blockade_price", "blockade_influence", "blockade_grievance", "raiders_defeated_grievance" }) do
    _num(e, f, 0, 1, "effects.")
  end
  for _, f in ipairs({ "haul_event_days", "blockade_event_days", "guard_unblock_days" }) do _num(e, f, 1, 100, "effects.") end
  _num(e, "guard_defence", 0, 100, "effects.")
  local c = _obj(cfg, "crew", "")
  for _, f in ipairs({ "pool_per_tier", "regen_per_tier", "hire_px", "wage_px", "unpaid_grace_days" }) do _num(c, f, 0, 1e6, "crew.") end
  _num(c, "desert_pct", 0, 1, "crew.")
  _num(c, "xp_mult", 0, 10, "crew.")
  sb2_util.require(type(c.xp_levels) == "table" and #c.xp_levels >= 1, "fleet config: 'crew.xp_levels' must be a non-empty list")
  for i = 1, #c.xp_levels do
    _num(c.xp_levels, i, 1, 1e6, "crew.xp_levels.")
    sb2_util.require(i == 1 or c.xp_levels[i] > c.xp_levels[i - 1], "fleet config: 'crew.xp_levels' must be increasing")
  end
  local of = _obj(cfg, "officers", "")
  _num(of, "hire_px", 0, 1e8, "officers.")
  _num(of, "wage_px", 0, 1e6, "officers.")
  _num(of, "min_station_tier", 1, 6, "officers.")
  local roles = _obj(of, "roles", "officers.")
  for _, r in ipairs(sb2_fleet_config.OFFICER_ROLES) do _obj(roles, r, "officers.roles.") end
  for r in pairs(roles) do
    local ok = false
    for _, k in ipairs(sb2_fleet_config.OFFICER_ROLES) do if k == r then ok = true end end
    sb2_util.require(ok, "fleet config: unknown officer role 'officers.roles." .. tostring(r) .. "'")
  end
  _num(roles.soldier, "s_mult", 0, 10, "officers.roles.soldier.")
  _num(roles.engineer, "upkeep_mult", 0, 10, "officers.roles.engineer.")
  _num(roles.mechanic, "damage_mult", 0, 10, "officers.roles.mechanic.")
  _num(roles.mechanic, "repair_mult", 0.1, 10, "officers.roles.mechanic.")
  _num(roles.medic, "crew_loss_mult", 0, 10, "officers.roles.medic.")
  _num(roles.captain, "order_s_mult", 0, 10, "officers.roles.captain.")
  sb2_util.require(type(of.first_names) == "table" and #of.first_names >= 1 and type(of.last_names) == "table"
    and #of.last_names >= 1, "fleet config: 'officers.first_names' and 'last_names' must be non-empty lists")
  local sy = _obj(cfg, "shipyard", "")
  sb2_util.require(type(sy.roles) == "table", "fleet config: 'shipyard.roles' must be a list")
  sb2_util.require(type(sy.metal_category) == "string", "fleet config: 'shipyard.metal_category' must be a string")
  _num(sy, "min_tier", 1, 6, "shipyard.")
  for _, f in ipairs({ "metal_weight", "own_mult", "repair_pct", "sell_pct" }) do _num(sy, f, 0, 1, "shipyard.") end
  _num(sy, "price_min", 0.1, 10, "shipyard.")
  _num(sy, "price_max", sy.price_min, 10, "shipyard.")
  _num(sy, "repair_points_per_day", 1, 100, "shipyard.")
  local l = _obj(cfg, "limits", "")
  for _, f in ipairs({ "state_max_bytes", "reports", "order_history", "op_ring", "radio", "max_events_per_day", "max_ships",
    "max_orders" }) do
    _num(l, f, 1, 1e9, "limits.")
  end
  return true
end

-- Public API (stable)
function sb2_fleet_config.load(tier_ids)
  local cfg = sb2_config.load(sb2_fleet_config.PATH)
  sb2_fleet_config.validate(cfg, tier_ids)
  return cfg
end

-- Public API (stable): poradie urovne mocnosti (1-based) alebo nil
function sb2_fleet_config.tierIndex(tier_ids, id)
  for i, t in ipairs(tier_ids) do if t == id then return i end end
  return nil
end

_G["sb2_fleet_config"] = sb2_fleet_config
return sb2_fleet_config
