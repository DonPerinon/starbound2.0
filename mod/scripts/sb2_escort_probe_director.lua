-- mod/scripts/sb2_escort_probe_director.lua
-- Skript stagehandu sb2_escort_probe_director (sonda S3/S5, docs/convoy-escort-b.md 11.1): klient ho spawne
-- cez world.spawnStagehand s { tryUniqueId, probe_token } ako vanilla bounty quest bountymanager. Ak unique id
-- uz niekto drzi, hned skonci (vzor bountymanager); inak odpoveda na ping (token z konfiguracie, ci ma universe
-- API) a po DIE spravou alebo po 60 s sa sam odstrani. Nic nezapisuje.
-- Used by: stagehands/sb2_escort_probe_director.stagehand, sb2_escort_probe
-- Performance: scriptDelta 60, jedno odcitanie casu
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_escort_probe = sb2_load("sb2_escort_probe")

local sb2_escort_probe_director = {}

sb2_escort_probe_director.LIFETIME = 60

local left = sb2_escort_probe_director.LIFETIME

-- Engine callback
function init()
  local try_id = config.getParameter("tryUniqueId")
  if type(try_id) == "string" and entity.uniqueId() ~= try_id then
    if world.findUniqueEntity(try_id):result() == nil then
      stagehand.setUniqueId(try_id)
    else
      sb.logInfo("%s", sb2_escort_probe.TAG .. " director " .. tostring(config.getParameter("probe_token")) .. " exits: " .. try_id .. " already taken")
      stagehand.die()
      return
    end
  end
  sb.logInfo("%s", sb2_escort_probe.TAG .. " director " .. tostring(config.getParameter("probe_token")) .. " up as " .. tostring(entity.uniqueId()))
  message.setHandler(sb2_escort_probe.PING_MESSAGE, function()
    local wid = nil
    if type(world.id) == "function" then wid = world.id() end -- sb2-compat-ignore (OpenStarbound)
    return {
      token = config.getParameter("probe_token"),
      unique_id = entity.uniqueId(),
      world_id = wid,
      has_universe = type(universe) == "table",
      has_send_own = type(universe) == "table" and type(universe.sendOwnUniverseMessage) == "function", -- sb2-compat-ignore (OpenStarbound)
    }
  end)
  message.setHandler(sb2_escort_probe.DIE_MESSAGE, function()
    stagehand.die()
    return true
  end)
end

-- Engine callback
function update(dt)
  left = left - (dt or 0)
  if left <= 0 then stagehand.die() end
end

_G["sb2_escort_probe_director"] = sb2_escort_probe_director
return sb2_escort_probe_director
