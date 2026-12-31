-- mod/scripts/sb2_field_view.lua
-- Cista logika generatora siloveho pola (engine F20, forceField): config, polomer a riadky panelu.
-- Ziadne engine API.
-- Used by: objects/sb2_field/sb2_field_generator.lua, testy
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

local sb2_field_view = {}

sb2_field_view.CONFIG_PATH = "/configs/sb2_field_objects.config"

local KEYS = { "radius_default", "radius_min", "radius_max", "radius_step", "capacity" }

-- Public API (stable)
function sb2_field_view.prepare(cfg)
  sb2_util.require(type(cfg) == "table" and cfg.schema_version == 1, "sb2_field_objects: schema_version must be 1")
  for _, key in ipairs(KEYS) do
    sb2_util.require(type(cfg[key]) == "number" and cfg[key] > 0, "sb2_field_objects: " .. key .. " must be > 0")
  end
  sb2_util.require(cfg.radius_min <= cfg.radius_max, "sb2_field_objects: radius_min > radius_max")
  sb2_util.require(type(cfg.initial_fraction) == "number" and cfg.initial_fraction >= 0 and cfg.initial_fraction <= 1,
    "sb2_field_objects: initial_fraction must be 0..1")
  return cfg
end

-- Public API (stable)
function sb2_field_view.clampRadius(cfg, radius)
  if type(radius) ~= "number" or radius ~= radius then return cfg.radius_default end
  return math.max(cfg.radius_min, math.min(cfg.radius_max, radius))
end

-- Public API (stable)
function sb2_field_view.featureStatus(has_api, available)
  if not has_api then return false, "field.off.no_engine" end
  if not available then return false, "field.off.disabled" end
  return true
end

local function fmt(v) return string.format("%.0f", v or 0) end
local function line(key, args, color) return { key = key, args = args, color = color } end

local STATE_COLOR = { online = "green", collapsed = "red", disabled = "gray" }

-- Public API (stable)
-- Riadky panelu z forceField.status. wired = pole riadi drot.
function sb2_field_view.lines(s, radius, wired)
  if s == nil then return { line("field.line.noField", {}, "orange") } end
  local out = { line("field.line.state", { { t = "field.state." .. tostring(s.state) } }, STATE_COLOR[s.state]) }
  if s.state == "collapsed" and s.reason ~= "none" then
    out[#out + 1] = line("field.reason." .. tostring(s.reason), { fmt(s.cooldown) }, "orange")
  end
  out[#out + 1] = line("field.line.charge", { fmt(s.charge), fmt(s.capacity), fmt((s.fraction or 0) * 100) })
  out[#out + 1] = line("field.line.drain", { fmt(s.idleWatts), fmt(s.drainWatts) })
  if s.timeToCollapse ~= nil then
    out[#out + 1] = line("field.line.timeToCollapse", { fmt(s.timeToCollapse) }, "orange")
  end
  out[#out + 1] = line("field.line.radius", { fmt(radius), fmt(s.hits) })
  if s.effectivePower == "script" then
    out[#out + 1] = line("field.line.noGrid", {}, "orange")
  elseif s.effectivePower == "grid" then
    out[#out + 1] = line(s.powered and "field.line.powered" or "field.line.unpowered", {},
      s.powered and "green" or "red")
  end
  if wired then out[#out + 1] = line("machine.line.wired", {}, "gray") end
  return out
end

_G["sb2_field_view"] = sb2_field_view
return sb2_field_view
