-- mod/scripts/sb2_contract_state.lua
-- Universe stav zmluv `sb2_contract_state` (docs/delivery-contracts.md 9.1, schema 1): zmluvy, rezervacie,
-- dedupe ring, cooldowny, cakajuce reporty vplyvu. Cisty modul nad tabulkami; zapisuje ho iba universe host.
-- Fail-closed: neznama schema alebo zly tvar = chyba pri validate, volajuci stav neprepise.
-- Used by: sb2_contract_board, sb2_contract_claims, sb2_contract_host
-- Performance: cold path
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

local sb2_contract_state = {}

sb2_contract_state.SCHEMA_VERSION = 1
sb2_contract_state.KEY = "sb2_contract_state"
local STATUS = { open = true, completed = true, expired = true, filled_by_convoy = true, cancelled = true }

-- Public API (stable)
function sb2_contract_state.new()
  return { schema_version = sb2_contract_state.SCHEMA_VERSION, next_seq = 1, contracts = {}, claims = {},
    delivered_ring = {}, cooldowns = {}, pending_external = {}, daily = { day = -1, logged = {} },
    stats = { posted = 0, completed = 0, expired = 0, by_convoy = 0, cancelled = 0, paid_total = 0 },
    migration_history = {} }
end

-- Public API (stable)
function sb2_contract_state.validate(state)
  local R = sb2_util.require
  R(type(state) == "table", "contract state is not a table")
  R(state.schema_version == sb2_contract_state.SCHEMA_VERSION,
    "contract state schema_version " .. tostring(state.schema_version) .. " is not " .. sb2_contract_state.SCHEMA_VERSION)
  for _, name in ipairs({ "contracts", "claims", "delivered_ring", "cooldowns", "pending_external", "daily", "stats" }) do
    R(type(state[name]) == "table", "contract state has no '" .. name .. "' table")
  end
  R(type(state.next_seq) == "number" and state.next_seq >= 1, "contract state: next_seq invalid")
  for id, c in pairs(state.contracts) do
    R(type(c) == "table" and c.id == id and STATUS[c.status] and type(c.station_id) == "string" and type(c.item) == "string"
      and type(c.category) == "string" and type(c.quantity) == "number" and type(c.remaining) == "number"
      and type(c.unit_reward) == "number" and type(c.expires_day) == "number" and type(c.effects) == "table",
      "contract state: contract '" .. tostring(id) .. "' is malformed")
    -- volitelne (starsie ulozene zmluvy ho nemaju): claim_id -> vyplata
    R(c.delivered == nil or type(c.delivered) == "table", "contract state: contract '" .. tostring(id) .. "' delivered is not a table")
    for claim_id, payout in pairs(c.delivered or {}) do
      R(type(claim_id) == "string" and type(payout) == "number",
        "contract state: contract '" .. tostring(id) .. "' has a malformed delivered entry")
    end
  end
  for id, cl in pairs(state.claims) do
    R(type(cl) == "table" and type(cl.contract_id) == "string" and type(cl.granted) == "number"
      and type(cl.expires_clock) == "number", "contract state: claim '" .. tostring(id) .. "' is malformed")
  end
  for i = 1, #state.delivered_ring do
    local e = state.delivered_ring[i]
    R(type(e) == "table" and type(e.id) == "string" and type(e.payout) == "number", "contract state: delivered_ring #" .. i .. " is malformed")
  end
  return true
end

-- Public API (stable): poradie vzniku dvoch id "ct_<n>"; cislo sa porovnava ako cislo (ct_10000 > ct_9999)
function sb2_contract_state.idLess(a, b)
  local na, nb = tonumber(string.match(a, "(%d+)$")), tonumber(string.match(b, "(%d+)$"))
  if na ~= nil and nb ~= nil and na ~= nb then return na < nb end
  return a < b
end

-- Public API (stable): zoradene id zmluv (poradie vzniku)
function sb2_contract_state.ids(state)
  local ids = sb2_util.sortedKeys(state.contracts)
  table.sort(ids, sb2_contract_state.idLess)
  return ids
end

-- Public API (stable): pocet otvorenych zmluv, (volitelne) na stanici
function sb2_contract_state.openCount(state, station_id)
  local n = 0
  for _, c in pairs(state.contracts) do
    if c.status == "open" and (station_id == nil or c.station_id == station_id) then n = n + 1 end
  end
  return n
end

-- Public API (stable): otvorena zmluva na (stanica, kategoria)?
function sb2_contract_state.hasOpen(state, station_id, category)
  for _, c in pairs(state.contracts) do
    if c.status == "open" and c.station_id == station_id and c.category == category then return true end
  end
  return false
end

-- Public API (stable): rezervovane kusy zmluvy (z aktivnych claimov)
function sb2_contract_state.reserved(state, contract_id)
  local n = 0
  for _, cl in pairs(state.claims) do
    if cl.contract_id == contract_id then n = n + cl.granted end
  end
  return n
end

-- Public API (stable)
-- Uzavrie otvorenu zmluvu: cooldown, pomerny report vplyvu pre FIS (ak nieco bolo dodane a ma vydavatela).
function sb2_contract_state.close(state, c, status, day, cfg)
  sb2_util.require(STATUS[status] and status ~= "open", "contract close: bad status " .. tostring(status))
  if c.status ~= "open" then return false end
  c.status, c.closed_day = status, day
  state.cooldowns[c.station_id .. "|" .. c.category] = day + cfg.limits.cooldown_days
  local delivered = c.price_effect and c.price_effect.delivered_total or 0
  if c.issuer ~= nil and delivered > 0 then
    state.pending_external[#state.pending_external + 1] = { id = "contract:" .. c.id, station_id = c.station_id,
      faction = c.issuer, delta = c.effects.influence_issuer * math.min(1, delivered / c.quantity) }
  end
  local key = status == "filled_by_convoy" and "by_convoy" or status
  state.stats[key] = (state.stats[key] or 0) + 1
  return true
end

-- Public API (stable)
-- Zmaze uzavrete zmluvy po retencii a zmensi stav pod state_max_bytes (najstarsie uzavrete prve).
-- Vrati { size, trimmed }.
function sb2_contract_state.trim(state, day, cfg)
  local trimmed = 0
  local ids = sb2_contract_state.ids(state)
  for i = 1, #ids do
    local c = state.contracts[ids[i]]
    if c.status ~= "open" and day - (c.closed_day or day) > cfg.limits.closed_retention_days then
      state.contracts[ids[i]] = nil
      trimmed = trimmed + 1
    end
  end
  local size = sb2_storage.estimateJsonSize(state)
  ids = sb2_contract_state.ids(state)
  local i = 1
  while size > cfg.limits.state_max_bytes and i <= #ids do
    local c = state.contracts[ids[i]]
    if c.status ~= "open" then
      state.contracts[ids[i]] = nil
      trimmed = trimmed + 1
      size = sb2_storage.estimateJsonSize(state)
    end
    i = i + 1
  end
  return { size = size, trimmed = trimmed }
end

_G["sb2_contract_state"] = sb2_contract_state
return sb2_contract_state
