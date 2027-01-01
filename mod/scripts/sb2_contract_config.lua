-- mod/scripts/sb2_contract_config.lua
-- Validacia /configs/sb2_contracts.config (docs/delivery-contracts.md 3.3). Chyba pomenuje pole.
-- Used by: sb2_contract_host, sb2_contract_client, testy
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

local sb2_contract_config = {}

sb2_contract_config.PATH = "/configs/sb2_contracts.config"
local TRIGGERS = { shortage = true, blockade = true, war = true }

-- Internal: cislo >= minimum
local function _num(tbl, name, minimum, where)
  local v = tbl[name]
  sb2_util.require(type(v) == "number" and v == v and v >= minimum,
    "contracts config: '" .. where .. name .. "' must be a number >= " .. minimum)
end

local function _obj(tbl, name, where)
  sb2_util.require(type(tbl[name]) == "table", "contracts config: '" .. where .. name .. "' must be an object")
  return tbl[name]
end

-- Public API (stable)
function sb2_contract_config.validate(cfg)
  sb2_util.require(type(cfg) == "table" and cfg.schema_version == 1, "contracts config: schema_version must be 1")
  sb2_util.require(type(cfg.enabled) == "boolean", "contracts config: 'enabled' must be a boolean")
  local limits = _obj(cfg, "limits", "")
  for _, n in ipairs({ "max_open_total", "max_open_per_station", "state_max_bytes", "delivered_ring", "delivered_per_contract" }) do
    _num(limits, n, 1, "limits.")
  end
  _num(limits, "cooldown_days", 0, "limits.")
  _num(limits, "closed_retention_days", 0, "limits.")
  local claims = _obj(cfg, "claims", "")
  for _, n in ipairs({ "ttl_seconds", "max_open_per_player", "max_units_per_claim", "outbox_max" }) do
    _num(claims, n, 1, "claims.")
  end
  local retry = _obj(claims, "retry_seconds", "claims.")
  sb2_util.require(#retry >= 1, "contracts config: 'claims.retry_seconds' must be a non-empty list")
  for i = 1, #retry do _num(retry, i, 1, "claims.retry_seconds.") end
  local templates = _obj(cfg, "templates", "")
  for id, t in pairs(templates) do
    local where = "templates." .. tostring(id) .. "."
    sb2_util.require(type(t) == "table" and type(t.enabled) == "boolean", "contracts config: '" .. where .. "enabled' must be a boolean")
    _num(t, "priority", 0, where)
    local trigger = _obj(t, "trigger", where)
    sb2_util.require(TRIGGERS[trigger.type], "contracts config: unknown " .. where .. "trigger.type '" .. tostring(trigger.type) .. "'")
    local cats = _obj(t, "categories", where)
    sb2_util.require(#cats >= 1, "contracts config: '" .. where .. "categories' must be a non-empty list")
    for i = 1, #cats do sb2_util.require(type(cats[i]) == "string", "contracts config: '" .. where .. "categories' must contain strings") end
    if t.enabled then
      if trigger.type == "war" then
        _num(trigger, "min_war_days", 0, where .. "trigger.")
        _num(trigger, "max_level", 0, where .. "trigger.")
      end
      if trigger.type == "shortage" then _num(trigger, "max_level", 0, where .. "trigger.") end
      if trigger.type == "blockade" then _num(trigger, "min_event_days", 0, where .. "trigger.") end
      local q = _obj(t, "quantity", where)
      for _, n in ipairs({ "baseline_days", "min", "max", "round_to" }) do _num(q, n, 1, where .. "quantity.") end
      sb2_util.require(q.min <= q.max, "contracts config: '" .. where .. "quantity.min' must be <= max")
      local r = _obj(t, "reward", where)
      _num(r, "premium", 0, where .. "reward.")
      _num(r, "max_base_multiple", 1, where .. "reward.")
      _num(t, "duration_days", 1, where)
      local e = _obj(t, "effects", where)
      for _, n in ipairs({ "price_per_baseline", "price_max", "influence_issuer" }) do _num(e, n, 0, where .. "effects.") end
      _num(e, "price_days", 1, where .. "effects.")
      sb2_util.require(e.price_max < 1, "contracts config: '" .. where .. "effects.price_max' must be < 1")
      sb2_util.require(type(t.hide_at_station_merchants) == "boolean",
        "contracts config: '" .. where .. "hide_at_station_merchants' must be a boolean")
      _num(t, "severity", 1, where)
    end
  end
  return true
end

-- Public API (stable)
function sb2_contract_config.load()
  local cfg = sb2_config.load(sb2_contract_config.PATH)
  sb2_contract_config.validate(cfg)
  return cfg
end

_G["sb2_contract_config"] = sb2_contract_config
return sb2_contract_config
