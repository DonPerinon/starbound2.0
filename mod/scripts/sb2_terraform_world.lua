-- mod/scripts/sb2_terraform_world.lua
-- Read-only reading of the current world for the planet survey (docs/terraforming.md T0).
-- Live world values win: after an FU terraformer the celestial database keeps the old hazards and
-- primary biome, only the world itself is current. Nothing here writes to the world.
-- Used by: objects/sb2_terraform/sb2_tf_scanner.lua (server object)
-- Performance: cold path (one reading per panel open / rescan), no tile scanning
-- Lua 5.1 only.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local sb2_terraform_world = {}

-- Public API (stable)
-- "CelestialWorld:x:y:z:planet[:satellite]" -> celestial coordinate, else nil
function sb2_terraform_world.coordinate(world_id)
  if type(world_id) ~= "string" then return nil end
  local rest = world_id:match("^CelestialWorld:(.+)$")
  if rest == nil then return nil end
  local n = {}
  for part in rest:gmatch("[^:]+") do n[#n + 1] = tonumber(part) end
  if #n < 4 then return nil end
  return { location = { n[1], n[2], n[3] }, planet = n[4], satellite = n[5] or 0 }
end

-- Internal: optional engine call; missing function = nil, a failing one is reported in `errors`
local function try(errors, tbl, name, ...)
  if type(tbl) ~= "table" or type(tbl[name]) ~= "function" then return nil end
  local ok, value = pcall(tbl[name], ...)
  if ok then return value end
  errors[#errors + 1] = name .. ": " .. tostring(value)
  return nil
end

local function sameSet(a, b)
  if #a ~= #b then return false end
  local seen = {}
  for i = 1, #a do seen[a[i]] = (seen[a[i]] or 0) + 1 end
  for i = 1, #b do
    if (seen[b[i]] or 0) == 0 then return false end
    seen[b[i]] = seen[b[i]] - 1
  end
  return true
end

local function liquidIds(params)
  local surface, cave, seen = nil, {}, {}
  local layer = params.surfaceLayer
  if layer and layer.primaryRegion and (layer.primaryRegion.oceanLiquid or 0) > 0 then
    surface = layer.primaryRegion.oceanLiquid
  end
  local layers = { params.surfaceLayer, params.subsurfaceLayer }
  local deep = params.undergroundLayers or {}
  for i = 1, #deep do layers[#layers + 1] = deep[i] end
  layers[#layers + 1] = params.coreLayer
  for _, l in pairs(layers) do
    local id = l.primaryRegion and l.primaryRegion.caveLiquid or 0
    if id > 0 and not seen[id] then
      seen[id] = true
      cave[#cave + 1] = id
    end
  end
  table.sort(cave)
  return surface, cave
end

-- Public API (stable)
-- api = { world = world, celestial = celestial, position = {x, y} }
-- returns { terrestrial, world_type, biome, planet_name, size_name, size, gravity, threat, airless,
--           effects, surface_liquid, cave_liquids, navigation_outdated, errors }
function sb2_terraform_world.read(api)
  local world, celestial, position = api.world, api.celestial, api.position
  local errors = {}
  local out = { errors = errors, effects = {}, cave_liquids = {} }
  out.world_type = try(errors, world, "type")
  local coordinate = sb2_terraform_world.coordinate(try(errors, world, "id"))
  local terrestrial = try(errors, world, "terrestrial")
  local params = nil
  if coordinate ~= nil then
    params = try(errors, celestial, "visitableParameters", coordinate)
    out.planet_name = try(errors, celestial, "planetName", coordinate)
  end
  if terrestrial == nil then terrestrial = params ~= nil and params.primaryBiome ~= nil end
  out.terrestrial = terrestrial == true
  if not out.terrestrial then return out end

  out.size = try(errors, world, "size")
  out.gravity = try(errors, world, "gravity", position)
  out.threat = try(errors, world, "threatLevel")
  local breathable = try(errors, world, "breathable", position)
  local live = try(errors, world, "environmentStatusEffects", position)
  if params ~= nil then
    out.size_name = params.sizeName
    out.biome = params.primaryBiome
    out.gravity = out.gravity or params.gravity
    out.threat = out.threat or params.threatLevel
    out.surface_liquid, out.cave_liquids = liquidIds(params)
  end
  if breathable ~= nil then out.airless = not breathable
  else out.airless = params ~= nil and params.airless == true end
  out.effects = live or (params and params.environmentStatusEffects) or nil
  if out.effects == nil then
    errors[#errors + 1] = "no source of environment status effects"
    out.effects, out.unreadable = {}, true
  end
  if params ~= nil and live ~= nil then
    if not sameSet(live, params.environmentStatusEffects or {}) then
      out.navigation_outdated = true
      out.biome = out.world_type
    end
  end
  out.biome = out.biome or out.world_type
  return out
end

_G["sb2_terraform_world"] = sb2_terraform_world
return sb2_terraform_world
