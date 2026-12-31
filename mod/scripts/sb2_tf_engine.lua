-- mod/scripts/sb2_tf_engine.lua
-- Thin adapter over the sb2 engine world environment API (F47). Everything is feature detected; without
-- the engine nothing is changed. `world` is passed in, so tests use a fake one.
-- Used by: sb2_terraform_core.lua, sb2_world_diag (/sb2 tf revert)
-- Performance: cold path, called only when a stage changes
-- Lua 5.1 only.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local sb2_tf_engine = {}

sb2_tf_engine.FLAG = "sb2_stabilized"
local CALLS = { "environmentParameters", "setEnvironmentStatusEffects", "setAirless", "setWeatherFromBiome",
  "resetEnvironment", "setCelestialFlag" }

-- Public API (stable)
-- returns parameters, nil  or  nil, i18n key of why terraforming cannot change this world
function sb2_tf_engine.check(world)
  for i = 1, #CALLS do
    if type(world[CALLS[i]]) ~= "function" then return nil, "tf.core.engine.required" end
  end
  local params = world.environmentParameters()
  if params == nil then return nil, "tf.refusal.notPlanet" end
  if not params.enabled then return nil, "tf.core.engine.disabled" end
  return params
end

-- Public API (stable)
function sb2_tf_engine.environment(params)
  local effects = {}
  for i = 1, #(params.environmentStatusEffects or {}) do effects[i] = params.environmentStatusEffects[i] end
  return { effects = effects, airless = params.airless == true }
end

local function sameList(a, b)
  if #a ~= #b then return false end
  for i = 1, #a do if a[i] ~= b[i] then return false end end
  return true
end

local function call(errors, world, name, ...)
  local ran, ok, reason = pcall(world[name], ...)
  if ran and ok then return true end
  errors[#errors + 1] = name .. ": " .. tostring(ran and reason or ok)
  return false
end

-- Public API (stable)
-- Calls only the setters whose value differs from `applied`. Returns the environment that is really in
-- force now (a refused change keeps the old value, so it is retried next day) and the errors.
function sb2_tf_engine.apply(world, target, applied)
  local now = { effects = applied.effects or {}, airless = applied.airless, weather_biome = applied.weather_biome }
  local errors = {}
  if not sameList(now.effects, target.effects) and call(errors, world, "setEnvironmentStatusEffects", target.effects) then
    now.effects = target.effects
  end
  if now.airless ~= target.airless and call(errors, world, "setAirless", target.airless) then
    now.airless = target.airless
  end
  if now.weather_biome ~= target.weather_biome and call(errors, world, "setWeatherFromBiome", target.weather_biome) then
    now.weather_biome = target.weather_biome
  end
  return now, errors
end

-- Public API (stable)
function sb2_tf_engine.setStabilized(world, value)
  local errors = {}
  call(errors, world, "setCelestialFlag", sb2_tf_engine.FLAG, value and true or nil)
  return errors
end

-- Public API (stable)
-- Restores the original environment: the engine snapshot first, then our own env_original (the engine
-- snapshot is gone after an FU terraformer). Returns ok, errors.
function sb2_tf_engine.revert(world, original)
  local errors = {}
  call(errors, world, "resetEnvironment")
  if original ~= nil then
    local params = world.environmentParameters()
    if params ~= nil then
      local now = sb2_tf_engine.environment(params)
      if not sameList(now.effects, original.effects or {}) then
        call(errors, world, "setEnvironmentStatusEffects", original.effects or {})
      end
      if now.airless ~= (original.airless == true) then call(errors, world, "setAirless", original.airless == true) end
    end
  end
  call(errors, world, "setCelestialFlag", sb2_tf_engine.FLAG, nil)
  return #errors == 0, errors
end

_G["sb2_tf_engine"] = sb2_tf_engine
return sb2_tf_engine
