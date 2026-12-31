-- mod/scripts/sb2_power_state.lua
-- Universe stav `sb2_power_state` (docs/player-power.md 16.3, rozsah P0, schema 2): vlastnene stanice,
-- dnesne akumulatory zdrojov, log vplyvu, prijem a dedupe ringy. Zapisuje ho iba universe host.
-- Fail-closed: neznama schema alebo zly tvar = chyba pri validate, volajuci stav neprepise.
-- Used by: sb2_power_host
-- Performance: cold path (raz za den / sprava)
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
local sb2_storage = sb2_load("sb2_storage")

local sb2_power_state = {}

sb2_power_state.SCHEMA_VERSION = 2  -- 2: company_id = skutocne id firmy (co_<n>), nie konstanta "@co"
sb2_power_state.KEY = "sb2_power_state"

local TABLES = { "stations", "influence_log", "today", "trade_ring", "counted_contracts", "tiers_known", "visits",
  "income_days", "op_ring", "migration_history" }

-- Public API (stable)
function sb2_power_state.newToday()
  return { trade = {}, acct = {}, invest = {}, escort = {} }
end

-- Public API (stable)
function sb2_power_state.new(company_id)
  return { schema_version = sb2_power_state.SCHEMA_VERSION, company_id = company_id, tier = "guild", power_p = 0,
    tier_below_days = 0, stations = {}, influence_log = {}, today = sb2_power_state.newToday(), trade_ring = {},
    counted_contracts = {}, tiers_known = {}, visits = {}, income_days = {}, op_ring = {}, migration_history = {} }
end

-- Public API (stable)
-- v1 -> v2: "@co" neidentifikovalo firmu; nil = prevezme sa id aktualnej firmy (raz). Ine verzie nemeni.
function sb2_power_state.migrate(state)
  if type(state) ~= "table" or state.schema_version ~= 1 then return state end
  state.company_id = nil
  state.schema_version = 2
  if type(state.migration_history) == "table" then
    state.migration_history[#state.migration_history + 1] = { from = 1, to = 2 }
  end
  return state
end

-- Public API (stable)
function sb2_power_state.validate(state)
  local R = sb2_util.require
  R(type(state) == "table", "power state is not a table")
  R(state.schema_version == sb2_power_state.SCHEMA_VERSION,
    "power state schema_version " .. tostring(state.schema_version) .. " is not " .. sb2_power_state.SCHEMA_VERSION)
  R(type(state.tier) == "string" and type(state.power_p) == "number" and type(state.tier_below_days) == "number",
    "power state: tier, power_p or tier_below_days invalid")
  for _, name in ipairs(TABLES) do
    R(type(state[name]) == "table", "power state has no '" .. name .. "' table")
  end
  for _, name in ipairs({ "trade", "acct", "invest", "escort" }) do
    R(type(state.today[name]) == "table", "power state has no 'today." .. name .. "' table")
  end
  for sid, st in pairs(state.stations) do
    R(type(sid) == "string" and type(st) == "table" and (st.owned_since == nil or type(st.owned_since) == "number"),
      "power state: station '" .. tostring(sid) .. "' is malformed")
  end
  return true
end

-- Public API (stable)
-- Zmensi stav pod strop: orezu sa iba logy a prijem, NIKDY vlastnictvo. Vrati velkost v bajtoch.
function sb2_power_state.trim(state, cfg)
  local size = sb2_storage.estimateJsonSize(state)
  local max = cfg.limits.state_max_bytes
  if size <= max then return size end
  for _, sid in ipairs(sb2_util.sortedKeys(state.influence_log)) do
    local st = state.stations[sid]
    if st == nil or st.owned_since == nil then state.influence_log[sid] = nil end
    size = sb2_storage.estimateJsonSize(state)
    if size <= max then return size end
  end
  state.income_days, state.visits = {}, {}
  for _, log in pairs(state.influence_log) do
    while #log > 3 do table.remove(log, 1) end
  end
  return sb2_storage.estimateJsonSize(state)
end

_G["sb2_power_state"] = sb2_power_state
return sb2_power_state
