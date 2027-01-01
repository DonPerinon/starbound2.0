-- mod/scripts/sb2_job_config.lua
-- Validacia /configs/sb2_jobs.config (docs/quests-bosses-arenas.md 9.1). Chyba pomenuje pole; zly config modul
-- zakaziek vypne (no silent failures), ostatne systemy bezia dalej.
-- Used by: sb2_job_host, testy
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

local sb2_job_config = {}

sb2_job_config.PATH = "/configs/sb2_jobs.config"
-- zname typy; Q0 ma signal iba pre stale_prices (dalsie pridaju Q1 / B1)
local TRIGGERS = { stale_prices = true, occupation_unrest = true, raid_warning = true, boss_sighting = true }
local EXECS = { visit = true, bounty_arc = true, encounter = true, boss = true }
local ACCEPT = { open = true, commit = true }

local function _req(cond, field, what) sb2_util.require(cond, "jobs config: '" .. field .. "' " .. what) end

-- Internal: cislo >= minimum
local function _num(tbl, name, minimum, where)
  local v = tbl[name]
  _req(type(v) == "number" and v == v and v >= minimum, where .. name, "must be a number >= " .. minimum)
end

local function _obj(tbl, name, where)
  _req(type(tbl[name]) == "table", where .. name, "must be an object")
  return tbl[name]
end

-- Public API (stable)
function sb2_job_config.validate(cfg)
  sb2_util.require(type(cfg) == "table" and cfg.schema_version == 1, "jobs config: schema_version must be 1")
  _req(type(cfg.enabled) == "boolean", "enabled", "must be a boolean")
  local limits = _obj(cfg, "limits", "")
  for _, n in ipairs({ "max_open_total", "max_open_per_station", "max_per_kind", "state_max_bytes" }) do
    _num(limits, n, 1, "limits.")
  end
  for _, n in ipairs({ "cooldown_days", "closed_retention_days", "max_rewarded_per_player_day" }) do _num(limits, n, 0, "limits.") end
  _num(_obj(cfg, "board", ""), "max_cards", 1, "board.")
  local bands = _obj(cfg, "reward_bands", "")
  for band in pairs(bands) do _num(bands, band, 0, "reward_bands.") end
  for id, k in pairs(_obj(cfg, "kinds", "")) do
    local where = "kinds." .. tostring(id) .. "."
    _req(type(k) == "table" and type(k.enabled) == "boolean", where .. "enabled", "must be a boolean")
    _num(k, "priority", 0, where)
    _req(EXECS[k.exec], where .. "exec", "is unknown ('" .. tostring(k.exec) .. "')")
    local trigger = _obj(k, "trigger", where)
    _req(TRIGGERS[trigger.type], where .. "trigger.type", "is unknown ('" .. tostring(trigger.type) .. "')")
    if trigger.type == "stale_prices" then
      _num(trigger, "min_age_days", 1, where .. "trigger.")
      _num(trigger, "max_jumps", 0, where .. "trigger.")
      _num(trigger, "jump_distance", 1, where .. "trigger.")
    end
    _req(bands[k.band] ~= nil, where .. "band", "must be one of reward_bands")
    _num(k, "reward_scale", 0, where)
    _num(k, "duration_days", 1, where)
    _req(ACCEPT[k.accept], where .. "accept", "must be 'open' or 'commit'")
    local rep = _obj(k, "rep", where)
    if rep.issuer ~= nil then _num(rep, "issuer", 0, where .. "rep.") end
    local tags = _obj(k, "tags", where)
    for i = 1, #tags do _req(type(tags[i]) == "string", where .. "tags", "must contain strings") end
  end
  return true
end

-- Public API (stable)
function sb2_job_config.load()
  local cfg = sb2_config.load(sb2_job_config.PATH)
  sb2_job_config.validate(cfg)
  return cfg
end

_G["sb2_job_config"] = sb2_job_config
return sb2_job_config
