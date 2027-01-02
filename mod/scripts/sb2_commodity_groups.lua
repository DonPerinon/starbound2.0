-- mod/scripts/sb2_commodity_groups.lua
-- Commodity groups (docs/commodities.md 6): items which are not tracked one by one share one market
-- entry per group ("sb2grp_<group>"). The entry is a normal market item of the group's economy category
-- (supply, blockades, player pressure); merchants scale member prices by its final/base ratio.
-- Membership and prices are generated data (mod/configs/sb2_commodity_groups.config,
-- tools/gen_commodity_groups.py), never listed in Lua.
-- Used by: station agent, sb2_market terminal, merchant glue/hook, trade report
-- Performance: cold path (config loaded once per script context, lookups are O(1))
-- Lua 5.1.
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
local sb2_market_state = sb2_load("sb2_market_state")

local sb2_commodity_groups = {}

sb2_commodity_groups.PATH = "/configs/sb2_commodity_groups.config"
sb2_commodity_groups.PREFIX = "sb2grp_"

local cached = nil

-- Public API (stable): id of the market entry of a group
function sb2_commodity_groups.entryId(group)
  return sb2_commodity_groups.PREFIX .. group
end

-- Public API (stable): group name of a market entry id, nil for a normal item
function sb2_commodity_groups.groupOfEntry(id)
  if type(id) ~= "string" or string.sub(id, 1, #sb2_commodity_groups.PREFIX) ~= sb2_commodity_groups.PREFIX then return nil end
  return string.sub(id, #sb2_commodity_groups.PREFIX + 1)
end

-- Public API (stable): validates the generated config and builds the member index. Crash on error.
function sb2_commodity_groups.build(cfg)
  sb2_util.require(type(cfg) == "table" and cfg.schema_version == 1, "commodity groups: schema_version must be 1")
  sb2_util.require(type(cfg.groups) == "table" and type(cfg.members) == "table", "commodity groups: groups and members required")
  sb2_util.require(type(cfg.ratio_min) == "number" and type(cfg.ratio_max) == "number"
    and cfg.ratio_min > 0 and cfg.ratio_min <= 1 and cfg.ratio_max >= 1, "commodity groups: ratio_min <= 1 <= ratio_max required")
  sb2_util.require(type(cfg.sell_max_error) == "number" and cfg.sell_max_error >= 0, "commodity groups: sell_max_error required")
  local out = { cfg = cfg, ids = sb2_util.sortedKeys(cfg.groups), index = {} }
  for i = 1, #out.ids do
    local id = out.ids[i]
    local g = cfg.groups[id]
    sb2_util.require(type(g.category) == "string" and type(g.ref_price) == "number" and g.ref_price > 0
      and type(g.daily_turnover_baseline) == "number" and g.daily_turnover_baseline > 0 and type(g.icon) == "string",
      "commodity groups: group " .. id .. " needs category, ref_price, daily_turnover_baseline, icon")
    sb2_util.require(type(cfg.members[id]) == "table", "commodity groups: group " .. id .. " has no members")
    for name, price in pairs(cfg.members[id]) do
      sb2_util.require(type(price) == "number" and price > 0, "commodity groups: price of " .. tostring(name) .. " must be > 0")
      sb2_util.require(out.index[name] == nil, "commodity groups: " .. tostring(name) .. " is in two groups")
      out.index[name] = { group = id, price = price }
    end
  end
  return out
end

-- Public API (stable): built config of this script context (loaded once)
function sb2_commodity_groups.data()
  if cached == nil then cached = sb2_commodity_groups.build(sb2_config.load(sb2_commodity_groups.PATH)) end
  return cached
end

-- Public API (stable): member record { group, price } of an item, nil if it is in no group
function sb2_commodity_groups.member(data, name)
  return data.index[name]
end

-- Public API (stable): ratio final/base of a group market entry, clamped to the configured band
function sb2_commodity_groups.clampRatio(data, ratio)
  return sb2_util.clamp(ratio, data.cfg.ratio_min, data.cfg.ratio_max)
end

-- Public API (stable): adds the missing group entries to a market state. tags = economy tags config
-- (category_defaults give decay and jitter). Existing entries are never touched. Returns the count added.
function sb2_commodity_groups.ensureEntries(data, state, tags, ecfg)
  local added = 0
  for i = 1, #data.ids do
    local id = data.ids[i]
    local g = data.cfg.groups[id]
    local entry = sb2_commodity_groups.entryId(id)
    if state.items[entry] == nil then
      local def = tags.category_defaults[g.category]
      sb2_util.require(def ~= nil, "commodity groups: unknown category " .. g.category)
      sb2_market_state.ensureItem(state, entry, g.ref_price, {
        category = g.category,
        daily_turnover_baseline = g.daily_turnover_baseline,
        decay_factor = def.decay_factor or ecfg.default_decay_factor,
        jitter_amplitude = def.jitter_amplitude or ecfg.default_jitter_amplitude
      })
      added = added + 1
    end
  end
  return added
end

-- Public API (stable): localized name of a group entry, nil for a normal item. T = sb2_i18n.t
function sb2_commodity_groups.displayName(id, T)
  local group = sb2_commodity_groups.groupOfEntry(id)
  if group == nil then return nil end
  return T("group." .. group)
end

_G["sb2_commodity_groups"] = sb2_commodity_groups
return sb2_commodity_groups
