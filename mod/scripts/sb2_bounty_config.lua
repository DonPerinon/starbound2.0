-- mod/scripts/sb2_bounty_config.lua
-- Nacitanie a validacia configu Bounty Integration (docs/bounty-integration.md 4.1).
-- Cisty modul bez engine API. Chyba = jasny error s nazvom pola (no silent failures); volajuci
-- (universe host, watcher) ju zachyti a bounty integraciu vypne, zvysok modu bezi dalej.
-- Used by: sb2_bounty_report, sb2_bounty_state, sb2_bounty_contracts, sb2_bounty_effects, sb2_bounty_host, klient
-- Performance: one-time pri init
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

local sb2_bounty_config = {}

sb2_bounty_config.CONFIG_PATH = "/configs/sb2_bounty.config"
-- trigger -> ktore polia efektov kind vyzaduje (kazdy trigger ma implementaciu v sb2_bounty_effects)
local TRIGGERS = {
  blockade = { "blockade_strength", "blockade_cooldown_days", "influence_aggressor", "influence_victim", "aggression" },
  war = { "war_days", "influence_aggressor" },
}

-- Internal
local function _num(v, minimum) return type(v) == "number" and v == v and v >= (minimum or -math.huge) end
local function _int(v, minimum) return _num(v, minimum) and v == math.floor(v) end
local function _strList(v, allow_empty)
  if type(v) ~= "table" or (not allow_empty and #v == 0) then return false end
  for i = 1, #v do if type(v[i]) ~= "string" or #v[i] == 0 then return false end end
  return true
end

-- Public API (stable)
-- Validuje config; vrati ho. Chyba = error s nazvom pola.
function sb2_bounty_config.validate(cfg)
  local R = sb2_util.require
  R(type(cfg) == "table", "bounty config must be a table")
  R(cfg.schema_version == 1, "bounty config: schema_version must be 1")
  R(type(cfg.enabled) == "boolean", "bounty config: 'enabled' must be a boolean")
  R(type(cfg.species_affiliation) == "boolean", "bounty config: 'species_affiliation' must be a boolean")
  local w = cfg.watch
  R(type(w) == "table" and _num(w.poll_interval_seconds, 0.1) and _int(w.seen_ring, 1) and _int(w.outbox_max, 1),
    "bounty config: watch.poll_interval_seconds / seen_ring / outbox_max invalid")
  R(type(w.retry_seconds) == "table" and #w.retry_seconds >= 1, "bounty config: watch.retry_seconds must be a non-empty list")
  for i = 1, #w.retry_seconds do R(_num(w.retry_seconds[i], 0), "bounty config: watch.retry_seconds must be numbers >= 0") end
  local x = cfg.exclude
  R(type(x) == "table" and _strList(x.categories, true) and _strList(x.end_steps, true) and type(x.final_assignment) == "boolean",
    "bounty config: exclude.categories / end_steps / final_assignment invalid")
  R(type(cfg.vanilla_effects) == "table" and cfg.vanilla_effects.minor ~= nil,
    "bounty config: vanilla_effects must contain at least 'minor' (fallback for unknown categories)")
  for _, name in ipairs(sb2_util.sortedKeys(cfg.vanilla_effects)) do
    local e = cfg.vanilla_effects[name]
    R(type(e) == "table" and _num(e.heat_delta) and type(e.price_magnitude) == "number" and e.price_magnitude <= 0
      and e.price_magnitude >= -1 and _int(e.price_days, 1),
      "bounty config: vanilla_effects." .. name .. " needs heat_delta, price_magnitude in [-1,0], price_days >= 1")
  end
  local p = cfg.price
  R(type(p) == "table" and type(p.label) == "string" and #p.label > 0 and _strList(p.categories) and _num(p.effect_radius, 0)
    and type(p.price_via_heat) == "boolean", "bounty config: price.label / categories / effect_radius / price_via_heat invalid")
  local c = cfg.contracts
  R(type(c) == "table" and _int(c.max_open_offers, 0) and _int(c.min_event_days, 0) and type(c.kinds) == "table",
    "bounty config: contracts.max_open_offers / min_event_days / kinds invalid")
  R(type(c.level_by_rank) == "table" and #c.level_by_rank >= 1, "bounty config: contracts.level_by_rank must be a non-empty list")
  for i = 1, #c.level_by_rank do R(_int(c.level_by_rank[i], 1), "bounty config: contracts.level_by_rank must be integers >= 1") end
  for _, kind in ipairs(sb2_util.sortedKeys(c.kinds)) do
    local k = c.kinds[kind]
    local where = "bounty config: contracts.kinds." .. kind
    R(type(k) == "table" and type(k.enabled) == "boolean", where .. ".enabled must be a boolean")
    R(type(k.trigger) == "string" and TRIGGERS[k.trigger] ~= nil, where .. ".trigger unknown: " .. tostring(k.trigger))
    R(_strList(k.end_steps, true), where .. ".end_steps must be a list of strings (empty = any)")
    R(_strList(k.categories), where .. ".categories must be a non-empty list of strings")
    R(type(k.reward_type) == "string" and #k.reward_type > 0, where .. ".reward_type required")
    R(_num(k.reward_scale, 0), where .. ".reward_scale must be a number >= 0")
    R(_int(k.max_per_event, 1), where .. ".max_per_event must be an integer >= 1")
    R(type(k.effects) == "table", where .. ".effects required")
    for _, field in ipairs(TRIGGERS[k.trigger]) do
      R(type(k.effects[field]) == "number", where .. ".effects." .. field .. " must be a number")
    end
  end
  local cap = cfg.caps
  R(type(cap) == "table", "bounty config: caps required")
  for _, name in ipairs({ "max_reports_per_day", "resolved_ring", "stale_report_days", "state_max_bytes", "pending_max",
    "price_active_max", "recent_max", "hook_events_max" }) do
    R(_int(cap[name], 1), "bounty config: caps." .. name .. " must be an integer >= 1")
  end
  return cfg
end

-- Public API (stable)
function sb2_bounty_config.load()
  local cfg = sb2_config.load(sb2_bounty_config.CONFIG_PATH)
  sb2_bounty_config.validate(cfg)
  return cfg
end

_G["sb2_bounty_config"] = sb2_bounty_config
return sb2_bounty_config
