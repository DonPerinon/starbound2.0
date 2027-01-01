-- mod/scripts/sb2_power_state.lua
-- Universe stav `sb2_power_state` (docs/player-power.md 16.3, rozsah P1, schema 4): vlastnene stanice so zaznamom
-- vlastnika a clom, dnesne akumulatory zdrojov, log vplyvu, prijem, krivda a akcie frakcii, ponuky, kvadranty,
-- odlozene externe upravy pre FIS a dedupe ringy. Zapisuje ho iba universe host.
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
local sb2_power_rules = sb2_load("sb2_power_rules")

local sb2_power_state = {}

-- 2: company_id = skutocne id firmy (co_<n>), nie konstanta "@co"
-- 3 (P1): stations[*].owner (id firmy) a tariff, stance (krivda a akcie frakcii), offers, quadrants, pending_external,
--    last_station (posledna stanica clena, pre admin prikazy)
-- 4: admin_seq (pocitadlo id admin reportov a prikazov, prezije restart: FIS dedupe ich inak po restarte zahodi)
--    a before_day (den, ktoreho beforeFaction uz spotreboval `today` a `pending_external` v tomto ulozenom stave;
--    nil = nezname). Pad medzi ulozenim faction state a stavu mocnosti tak nezopakuje vcerajsie upravy.
--    aditivne bez bumpu (docs/station-assault.md 8.3): stations[*].status = "occupied" | "owned" | nil,
--    stations[*].acquired = "force" | "influence" | nil
sb2_power_state.SCHEMA_VERSION = 4
sb2_power_state.KEY = "sb2_power_state"
-- zaloha stavu pred migraciou (jedna na verziu, prepise sa iba rovnakou verziou)
sb2_power_state.BACKUP_PREFIX = "sb2_power_state_bak_v"

local TABLES = { "stations", "influence_log", "today", "trade_ring", "counted_contracts", "tiers_known", "visits",
  "income_days", "op_ring", "migration_history", "stance", "offers", "quadrants", "pending_external", "last_station" }

-- Public API (stable)
function sb2_power_state.newToday()
  return { trade = {}, acct = {}, invest = {}, escort = {}, raided = {} }
end

-- Public API (stable)
function sb2_power_state.new(company_id)
  return { schema_version = sb2_power_state.SCHEMA_VERSION, company_id = company_id, tier = "guild", power_p = 0,
    tier_below_days = 0, stations = {}, influence_log = {}, today = sb2_power_state.newToday(), trade_ring = {},
    counted_contracts = {}, tiers_known = {}, visits = {}, income_days = {}, op_ring = {}, migration_history = {},
    stance = {}, offers = {}, next_offer_seq = 1, quadrants = {}, pending_external = {}, last_station = {},
    admin_seq = 0, before_day = nil }
end

-- Public API (stable): kluc zalohy pred migraciou zo schemy `from`
function sb2_power_state.backupKey(from) return sb2_power_state.BACKUP_PREFIX .. tostring(from) end

-- Public API (stable): potrebuje stav migraciu (schema starsia ako aktualna)?
function sb2_power_state.needsMigration(state)
  return type(state) == "table" and type(state.schema_version) == "number"
    and state.schema_version < sb2_power_state.SCHEMA_VERSION
end

local function _history(state, from, to)
  if type(state.migration_history) == "table" then
    state.migration_history[#state.migration_history + 1] = { from = from, to = to }
  end
end

-- Public API (stable)
-- v1 -> v2: "@co" neidentifikovalo firmu; nil = prevezme sa id aktualnej firmy (raz).
-- v2 -> v3 (P1): vlastnena stanica dostane zaznam vlastnika (owner = company_id, pri nil ho doplni prevzatie
-- firmy v _sync) a clo 0; pribudnu prazdne tabulky krivdy, ponuk, kvadrantov a odlozenych uprav. Nic sa nemaze.
-- v3 -> v4: admin_seq = 0, before_day ostava nil (nezname, prvy denny krok ho zapise). Nic sa nemaze.
-- Neznama / novsia verzia sa nemeni (validate ju odmietne). Volajuci zalohuje stav PRED migraciou (backupKey).
function sb2_power_state.migrate(state)
  if type(state) ~= "table" then return state end
  if state.schema_version == 1 then
    state.company_id = nil
    state.schema_version = 2
    _history(state, 1, 2)
  end
  if state.schema_version == 2 then
    if type(state.stations) == "table" then
      for _, st in pairs(state.stations) do
        if type(st) == "table" and st.owned_since ~= nil then
          st.owner = state.company_id
          st.tariff = st.tariff or 0
        end
      end
    end
    for _, name in ipairs({ "stance", "quadrants", "last_station" }) do
      if state[name] == nil then state[name] = {} end
    end
    if state.offers == nil then state.offers = {} end
    if state.pending_external == nil then state.pending_external = {} end
    if type(state.today) == "table" and state.today.raided == nil then state.today.raided = {} end
    state.next_offer_seq = state.next_offer_seq or 1
    state.schema_version = 3
    _history(state, 2, 3)
  end
  if state.schema_version == 3 then
    state.admin_seq = state.admin_seq or 0
    state.schema_version = 4
    _history(state, 3, 4)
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
  R(type(state.next_offer_seq) == "number", "power state: next_offer_seq must be a number")
  R(type(state.admin_seq) == "number", "power state: admin_seq must be a number")
  R(state.before_day == nil or type(state.before_day) == "number", "power state: before_day must be a number")
  for sid, st in pairs(state.stations) do
    R(type(sid) == "string" and type(st) == "table" and (st.owned_since == nil or type(st.owned_since) == "number")
      and (st.owner == nil or type(st.owner) == "string") and (st.tariff == nil or type(st.tariff) == "number")
      and (st.status == nil or st.status == "occupied" or st.status == "owned")
      and (st.acquired == nil or st.acquired == "force" or st.acquired == "influence"),
      "power state: station '" .. tostring(sid) .. "' is malformed")
  end
  for fid, s in pairs(state.stance) do
    R(type(fid) == "string" and sb2_power_rules.validStance(s), "power state: stance of '" .. tostring(fid) .. "' is malformed")
  end
  for i = 1, #state.offers do
    local o = state.offers[i]
    R(type(o) == "table" and type(o.id) == "string" and type(o.faction) == "string" and type(o.kind) == "string"
      and type(o.expires_day) == "number", "power state: offer #" .. i .. " is malformed")
  end
  for i = 1, #state.pending_external do
    local e = state.pending_external[i]
    R(type(e) == "table" and type(e.kind) == "string" and type(e.faction) == "string",
      "power state: pending_external #" .. i .. " is malformed")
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
  for _, s in pairs(state.stance) do
    while #s.inputs > 3 do table.remove(s.inputs, 1) end
  end
  for _, log in pairs(state.influence_log) do
    while #log > 3 do table.remove(log, 1) end
  end
  return sb2_storage.estimateJsonSize(state)
end

_G["sb2_power_state"] = sb2_power_state
return sb2_power_state
