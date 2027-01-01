-- mod/scripts/sb2_fleet_state.lua
-- Universe stav `sb2_power_fleet` (docs/player-power.md 16.4, faza P2, schema 1): lode, rozkazy, pool posadky
-- na staniciach, hlasenia, historia rozkazov, dnesne kryty (eskorta / hliadka / straz) a dedupe ring.
-- Samostatny kluc: zmena rozkazu neprepisuje uzemie (`sb2_power_state`). Zapisuje ho iba universe host.
-- Fail-closed: neznama schema alebo zly tvar = chyba pri validate, volajuci stav neprepise (flotila sa vypne).
-- Used by: sb2_fleet_host, testy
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

local sb2_fleet_state = {}

-- 1 (P2): prva verzia. Migracie idu cez migrate() so zalohou `sb2_power_fleet_bak_v<N>` (host ju overi
-- spatnym citanim), vzor sb2_power_state.
sb2_fleet_state.SCHEMA_VERSION = 1
sb2_fleet_state.KEY = "sb2_power_fleet"
sb2_fleet_state.BACKUP_PREFIX = "sb2_power_fleet_bak_v"

local TABLES = { "ships", "orders", "crew_pool", "reports", "order_history", "covers", "blockade_days",
  "pending_events", "op_ring", "migration_history" }
local SHIP_STATUS = { building = true, idle = true, order = true, reserve = true }
local ORDER_STATUS = { travel = true, active = true }

-- Public API (stable)
function sb2_fleet_state.newCovers(day)
  return { d = day or -1, patrol = {}, guard = {} }
end

-- Public API (stable)
function sb2_fleet_state.new(company_id)
  return { schema_version = sb2_fleet_state.SCHEMA_VERSION, company_id = company_id, next_ship_seq = 1,
    next_order_seq = 1, report_seq = 0, ships = {}, orders = {}, crew_pool = {}, reports = {}, order_history = {},
    covers = sb2_fleet_state.newCovers(), blockade_days = {}, pending_events = {}, op_ring = {}, migration_history = {},
    losses = { d = -1, n = 0 }, upkeep_day = nil }
end

-- Public API (stable)
function sb2_fleet_state.backupKey(from) return sb2_fleet_state.BACKUP_PREFIX .. tostring(from) end

-- Public API (stable): potrebuje stav migraciu (starsia schema)?
function sb2_fleet_state.needsMigration(state)
  return type(state) == "table" and type(state.schema_version) == "number"
    and state.schema_version < sb2_fleet_state.SCHEMA_VERSION
end

-- Public API (stable)
-- Schema 1 je prva; stav bez schema_version alebo so starsou verziou nepozname (validate ho odmietne, nic sa
-- neprepise). Nova verzia pribudne ako krok `if state.schema_version == N then ... end` so zaznamom v historii.
function sb2_fleet_state.migrate(state)
  return state
end

-- Public API (stable)
function sb2_fleet_state.validate(state)
  local R = sb2_util.require
  R(type(state) == "table", "fleet state is not a table")
  R(state.schema_version == sb2_fleet_state.SCHEMA_VERSION,
    "fleet state schema_version " .. tostring(state.schema_version) .. " is not " .. sb2_fleet_state.SCHEMA_VERSION)
  for _, name in ipairs(TABLES) do
    R(type(state[name]) == "table", "fleet state has no '" .. name .. "' table")
  end
  R(type(state.next_ship_seq) == "number" and type(state.next_order_seq) == "number" and type(state.report_seq) == "number",
    "fleet state: sequence counters must be numbers")
  R(type(state.losses) == "table" and type(state.losses.d) == "number" and type(state.losses.n) == "number",
    "fleet state: losses must be { d, n }")
  R(type(state.covers.patrol) == "table" and type(state.covers.guard) == "table", "fleet state: covers malformed")
  for id, s in pairs(state.ships) do
    R(type(id) == "string" and type(s) == "table" and type(s.type) == "string" and type(s.name) == "string"
      and SHIP_STATUS[s.status] == true and type(s.location) == "string" and type(s.condition) == "number"
      and type(s.crew) == "number" and type(s.xp) == "number" and type(s.seq) == "number"
      and (s.order == nil or type(s.order) == "string") and (s.officer == nil or type(s.officer) == "table"),
      "fleet state: ship '" .. tostring(id) .. "' is malformed")
  end
  for id, o in pairs(state.orders) do
    R(type(id) == "string" and type(o) == "table" and type(o.type) == "string" and ORDER_STATUS[o.status] == true
      and type(o.ships) == "table" and #o.ships >= 1 and type(o.issued_day) == "number",
      "fleet state: order '" .. tostring(id) .. "' is malformed")
    for _, sid in ipairs(o.ships) do
      R(state.ships[sid] ~= nil and state.ships[sid].order == id,
        "fleet state: order '" .. id .. "' names ship '" .. tostring(sid) .. "' that is not on it")
    end
  end
  for id, s in pairs(state.ships) do
    if s.order ~= nil then
      R(state.orders[s.order] ~= nil, "fleet state: ship '" .. id .. "' is on a missing order '" .. s.order .. "'")
    end
  end
  return true
end

-- Public API (stable)
-- Zmensi stav pod strop: orezu sa iba hlasenia, historia, pool posadky a stare pole blockade_days; NIKDY lode,
-- rozkazy ani dedupe ring `op_ring` (bez neho by opakovana sprava pultu kupila / predala znova).
function sb2_fleet_state.trim(state, cfg)
  local max = cfg.limits.state_max_bytes
  local size = sb2_storage.estimateJsonSize(state)
  if size <= max then return size end
  while #state.reports > 10 do table.remove(state.reports, 1) end
  while #state.order_history > 10 do table.remove(state.order_history, 1) end
  size = sb2_storage.estimateJsonSize(state)
  if size <= max then return size end
  state.crew_pool, state.blockade_days = {}, {}
  size = sb2_storage.estimateJsonSize(state)
  if size <= max then return size end
  state.reports, state.order_history = {}, {}
  return sb2_storage.estimateJsonSize(state)
end

_G["sb2_fleet_state"] = sb2_fleet_state
return sb2_fleet_state
