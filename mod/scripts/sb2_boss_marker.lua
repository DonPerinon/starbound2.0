-- mod/scripts/sb2_boss_marker.lua
-- Skript znackoveho stagehandu sb2_boss_marker (stagehands/sb2_boss_marker.stagehand): nosi iba
-- unique id (napr. "bosshoverposition", ktore vanilla behavior Bone Dragona hlada cez
-- loadUniqueEntity) a vie sa nechat odstranit spravou od encounter stagehandu, aby po suboji
-- nezostal na svete. Vanilla stagehandy bez skriptu sa zvonka zabit nedaju.
-- Used by: stagehands/sb2_boss_marker.stagehand, sb2_boss_encounter
-- Performance: event-driven, ziadny update tick
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_boss_config = sb2_load("sb2_boss_config")

local sb2_boss_marker = {}

-- Engine callback
function init()
  local ok, cfg = pcall(sb2_boss_config.load)
  if not ok then
    sb.logError((("[SB2_BOSS] marker: sb2_bosses.config invalid, marker cannot be removed remotely: " .. tostring(cfg)):gsub("%%", "%%%%")))
    return
  end
  message.setHandler(cfg.encounter.marker_die_message, function()
    stagehand.die()
    return true
  end)
end

_G["sb2_boss_marker"] = sb2_boss_marker
return sb2_boss_marker
