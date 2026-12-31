-- mod/scripts/sb2_power_config.lua
-- Validacia /configs/sb2_power.config (docs/player-power.md 16.1, rozsah P0). Chyba pomenuje pole.
-- Used by: sb2_power_host, testy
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
local sb2_faction_state = sb2_load("sb2_faction_state")

local sb2_power_config = {}

sb2_power_config.PATH = "/configs/sb2_power.config"

local function _num(tbl, name, minimum, maximum, where)
  local v = tbl[name]
  sb2_util.require(type(v) == "number" and v == v and v >= minimum and v <= maximum,
    "power config: '" .. where .. name .. "' must be a number in " .. minimum .. ".." .. maximum)
end

local function _obj(tbl, name, where)
  sb2_util.require(type(tbl[name]) == "table", "power config: '" .. where .. name .. "' must be an object")
  return tbl[name]
end

local function _fields(cfg, section, list, minimum, maximum)
  local s = _obj(cfg, section, "")
  for _, n in ipairs(list) do _num(s, n, minimum, maximum, section .. ".") end
  return s
end

-- Public API (stable)
function sb2_power_config.validate(cfg)
  sb2_util.require(type(cfg) == "table" and cfg.schema_version == 1, "power config: schema_version must be 1")
  sb2_util.require(type(cfg.enabled) == "boolean", "power config: 'enabled' must be a boolean")
  local inf = _fields(cfg, "influence", { "trade_per_1000px", "trade_cap", "contract_cap", "escort_contract",
    "escort_cap", "neglect", "neglect_owned", "unpaid_garrison", "invest_cap", "invest_min_influence" }, 0, 1)
  sb2_util.require(inf.id == sb2_faction_state.POWER_ID,
    "power config: 'influence.id' must be '" .. sb2_faction_state.POWER_ID .. "'")
  _num(inf, "contract_factor", 0, 10, "influence.")
  _num(inf, "neglect_days", 1, 1000, "influence.")
  _num(inf, "invest_visit_days", 0, 1000, "influence.")
  _num(inf, "invest_px_per_point", 1, 1e9, "influence.")
  local tk = _fields(cfg, "takeover", { "threshold", "margin", "loss_threshold" }, 0, 1)
  _num(tk, "days", 1, 100, "takeover.")
  _num(tk, "loss_days", 1, 100, "takeover.")
  _num(tk, "consolidation_days", 0, 1000, "takeover.")
  sb2_util.require(tk.loss_threshold <= tk.threshold, "power config: 'takeover.loss_threshold' must be <= threshold")
  sb2_util.require(type(tk.untakeable) == "table", "power config: 'takeover.untakeable' must be a list")
  local st = _fields(cfg, "station", { "base_income", "upkeep", "upkeep_growth_after" }, 0, 1e9)
  _num(st, "upkeep_growth", 0, 10, "station.")
  _num(st, "facility_income_mult", 0, 10, "station.")
  _num(st, "blockaded_income_mult", 0, 1, "station.")
  _num(st, "default_tier", 1, 6, "station.")
  sb2_util.require(type(st.facility_roles) == "table", "power config: 'station.facility_roles' must be a list")
  sb2_util.require(type(cfg.tiers) == "table" and #cfg.tiers >= 1, "power config: 'tiers' must be a non-empty list")
  local last_p, last_q, seen = -1, 0, {}
  for i, t in ipairs(cfg.tiers) do
    local where = "tiers[" .. i .. "]."
    sb2_util.require(type(t) == "table" and type(t.id) == "string" and not seen[t.id],
      "power config: '" .. where .. "id' must be a unique string")
    seen[t.id] = true
    _num(t, "p", 0, 1e9, where)
    _num(t, "quadrants", 0, 1e6, where)
    sb2_util.require(t.p > last_p and t.quadrants >= last_q, "power config: 'tiers' must be sorted by p and quadrants")
    last_p, last_q = t.p, t.quadrants
  end
  sb2_util.require(cfg.tiers[1].p == 0, "power config: 'tiers[1].p' must be 0")
  _num(cfg, "quadrant_power_points", 0, 1000, "")
  _num(cfg, "mining_p_cap", 0, 1000, "")
  _num(cfg, "tier_hysteresis", 0, 1, "")
  _num(cfg, "tier_drop_days", 1, 1000, "")
  sb2_util.require(type(cfg.milestones) == "table", "power config: 'milestones' must be a list")
  for i = 1, #cfg.milestones do _num(cfg.milestones, i, 0, 1, "milestones.") end
  local ui = _obj(cfg, "ui", "")
  _num(ui, "max_rows", 1, 200, "ui.")
  sb2_util.require(type(ui.invest_px) == "table" and #ui.invest_px == 2, "power config: 'ui.invest_px' must have two values")
  for i = 1, 2 do _num(ui.invest_px, i, 1, 9999999, "ui.invest_px.") end
  _fields(cfg, "limits", { "state_max_bytes", "log_days", "income_days", "trade_ring", "op_ring", "max_events_per_day" }, 1, 1e9)
  return true
end

-- Public API (stable)
function sb2_power_config.load()
  local cfg = sb2_config.load(sb2_power_config.PATH)
  sb2_power_config.validate(cfg)
  return cfg
end

_G["sb2_power_config"] = sb2_power_config
return sb2_power_config
