-- mod/scripts/sb2_sector_config.lua
-- Validacia a nacitanie configov pomenovanych sektorov (docs/named-sectors.md 11.1, 11.2). Cisty modul.
-- Chyba v configu = error s menom pola (volajuci sektory vypne; zvysok modu bezi).
-- Used by: sb2_sector_host, sb2_sector_client, sb2_map_overlay, testy
-- Performance: one-time pri load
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

local sb2_sector_config = {}

sb2_sector_config.PATH = "/configs/sb2_sectors.config"
sb2_sector_config.NAMES_PATH = "/configs/sb2_sector_names.config"

local R = sb2_util.require

local function _num(v, minimum, maximum)
  return type(v) == "number" and v == v and v >= minimum and v <= maximum
end

local function _int(v, minimum) return type(v) == "number" and v == math.floor(v) and v >= minimum end

-- Public API (stable)
function sb2_sector_config.validate(cfg)
  R(type(cfg) == "table" and cfg.schema_version == 1, "sectors config: schema_version must be 1")
  R(type(cfg.enabled) == "boolean", "sectors config: 'enabled' must be a boolean")
  local g = cfg.geometry
  R(type(g) == "table", "sectors config: 'geometry' required")
  R(_int(g.v, 1), "sectors config: geometry.v must be an integer >= 1")
  R(_num(g.cell_units, 16, 1000) and g.cell_units == math.floor(g.cell_units),
    "sectors config: geometry.cell_units must be an integer in 16..1000")
  -- margin >= 0.25: dokaz, ze staci okolie 3x3 (named-sectors.md 4.2)
  R(_num(g.margin, 0.25, 0.45), "sectors config: geometry.margin must be in 0.25..0.45")
  R(_int(g.culture_scale, 1), "sectors config: geometry.culture_scale must be an integer >= 1")
  local o = cfg.ownership
  R(type(o) == "table" and _int(o.min_stations, 1) and _num(o.share, 0, 1) and _num(o.share_loss, 0, 1)
    and o.share_loss <= o.share and _int(o.days, 1),
    "sectors config: ownership needs min_stations, share >= share_loss (0..1), days")
  local t = cfg.titles
  R(type(t) == "table" and _int(t.days, 1), "sectors config: titles.days must be an integer >= 1")
  R(type(t.order) == "table" and type(t.defs) == "table", "sectors config: titles.order and titles.defs required")
  local seen = {}
  for i = 1, #t.order do
    local id = t.order[i]
    R(t.defs[id] ~= nil and not seen[id], "sectors config: titles.order has unknown or duplicate id " .. tostring(id))
    seen[id] = true
  end
  for id, def in pairs(t.defs) do
    R(seen[id], "sectors config: titles.defs." .. tostring(id) .. " is missing in titles.order")
    if def.noun ~= nil then
      R(type(def.noun) == "string" and (def.adj == "owner" or def.adj == "leader"),
        "sectors config: titles.defs." .. id .. ".adj must be 'owner' or 'leader'")
    else
      R(type(def.key) == "string", "sectors config: titles.defs." .. id .. " needs 'key' or 'noun'")
    end
  end
  for _, name in ipairs({ "contested_min", "contested_margin", "sphere_threshold", "lawless_gang_strength" }) do
    R(_num(t[name], 0, 1), "sectors config: titles." .. name .. " must be in 0..1")
  end
  local d = cfg.danger_levels
  R(type(d) == "table" and #d == 5, "sectors config: danger_levels needs 5 numbers")
  for i = 1, 5 do
    R(_num(d[i], 0, 1) and d[i] > 0 and d[i] < 1 and (i == 1 or d[i] > d[i - 1]),
      "sectors config: danger_levels must be increasing in (0, 1)")
  end
  local td = cfg.tendencies
  R(type(td) == "table" and _int(td.stale_days, 0) and _num(td.min, 0, 10) and _int(td.count, 1),
    "sectors config: tendencies needs stale_days, min, count")
  R(_int(cfg.goods_count, 1), "sectors config: goods_count must be an integer >= 1")
  local r = cfg.radio
  R(type(r) == "table" and type(r.enabled_default) == "boolean" and _num(r.watch_seconds, 0.1, 60)
    and _num(r.settle_seconds, 0, 60) and _num(r.repeat_minutes, 0, 100000) and _num(r.radio_min_seconds, 0, 3600),
    "sectors config: radio needs enabled_default, watch_seconds, settle_seconds, repeat_minutes, radio_min_seconds")
  local l = cfg.limits
  R(type(l) == "table", "sectors config: limits required")
  for _, name in ipairs({ "state_max_bytes", "max_sectors", "history", "max_sector_events_per_day",
    "mirror_max_sectors" }) do
    R(_int(l[name], 1), "sectors config: limits." .. name .. " must be an integer >= 1")
  end
  return cfg
end

-- Public API (stable)
function sb2_sector_config.validateNames(cfg)
  R(type(cfg) == "table" and cfg.schema_version == 1, "sector names config: schema_version must be 1")
  R(type(cfg.suffixes) == "table" and #cfg.suffixes > 0, "sector names config: suffixes required")
  R(type(cfg.cultures) == "table", "sector names config: cultures required")
  R(type(cfg.cultures.generic) == "table", "sector names config: culture 'generic' is required (fallback)")
  for id, c in pairs(cfg.cultures) do
    local where = "sector names config: cultures." .. tostring(id)
    R(type(id) == "string" and id:match("^[%a_]+$") ~= nil, where .. ": bad id")
    R(type(c.weight) == "number" and c.weight >= 0, where .. ".weight must be >= 0")
    R(type(c.parts) == "table" and type(c.patterns) == "table" and #c.patterns > 0, where .. ": parts and patterns required")
    for key, list in pairs(c.parts) do
      R(type(list) == "table" and #list > 0, where .. ".parts." .. tostring(key) .. " must be a non-empty list")
    end
    for i = 1, #c.patterns do
      local p = c.patterns[i]
      R(type(p) == "table" and type(p[1]) == "number" and p[1] > 0 and type(p[2]) == "string",
        where .. ".patterns[" .. i .. "] must be [weight, pattern]")
      for token in string.gmatch(p[2], "{(%a+)}") do
        R(token == "SUF" or c.parts[token] ~= nil, where .. ".patterns[" .. i .. "]: unknown part {" .. token .. "}")
      end
    end
    R(c.forbidden == nil or type(c.forbidden) == "table", where .. ".forbidden must be a list")
  end
  R(cfg.cultures.generic.weight >= 0, "sector names config: generic weight")
  return cfg
end

-- Public API (stable)
function sb2_sector_config.load()
  return sb2_sector_config.validate(sb2_config.load(sb2_sector_config.PATH))
end

-- Public API (stable)
function sb2_sector_config.loadNames()
  return sb2_sector_config.validateNames(sb2_config.load(sb2_sector_config.NAMES_PATH))
end

_G["sb2_sector_config"] = sb2_sector_config
return sb2_sector_config
