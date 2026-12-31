-- mod/scripts/sb2_escort_probe_player.lua
-- Generic script kontext hraca `sb2_escort_probe` (mod/player.config.patch): prijme spravu sb2.escortprobe.run
-- od sb2_world_diag (admin `/sb2 escortprobe`) a spusti ulohu sb2_escort_probe nad engine API klienta.
-- Pri init vo svete vyhodnoti cakajuci prilet (`/sb2 escortprobe warp`). Bez ulohy update hned skonci.
-- Used by: engine (player init/update/uninit)
-- Performance: idle = jedno porovnanie za tick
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
local sb2_i18n = sb2_load("sb2_i18n")

local sb2_escort_probe_player = {}

local job = nil

-- Internal: engine env pre ulohu (API klienta hraca; OpenStarbound celestial/chat sa overuje pri pouziti)
local function _env()
  return {
    log = function(line, level)
      if level == "error" then sb.logError("%s", line) elseif level == "warn" then sb.logWarn("%s", line) else sb.logInfo("%s", line) end
    end,
    chat = function(line)
      if type(chat) == "table" and type(chat.addMessage) == "function" then pcall(chat.addMessage, line) end -- sb2-compat-ignore (OpenStarbound)
    end,
    T = sb2_i18n.t,
    makeUuid = function() local u = sb.makeUuid(); return u end,
    currentSystem = function() local s = celestial.currentSystem(); return s end,
    planetParameters = function(sys) local p = celestial.planetParameters(sys); return p end,
    radio = function(cfg) player.radioMessage(cfg) end,
    spawnObject = function(t, uuid, params) local u = celestial.systemSpawnObject(t, nil, uuid, params); return u end,
    objectPosition = function(uuid) local p = celestial.objectPosition(uuid); return p end,
    objectType = function(uuid) local v = celestial.objectType(uuid); return v end,
    objectParameters = function(uuid) local v = celestial.objectParameters(uuid); return v end,
    objectWarpActionWorld = function(uuid) local v = celestial.objectWarpActionWorld(uuid); return v end,
    systemObjects = function() local v = celestial.systemObjects(); return v end,
    spawnStagehand = function(t, cfg) world.spawnStagehand(entity.position(), t, cfg) end,
    findUnique = function(uid) local p = world.findUniqueEntity(uid); return p end,
    send = function(uid, msg) local p = world.sendEntityMessage(uid, msg); return p end,
    getProp = function(k) local v = player.getProperty(k); return v end,
    setProp = function(k, v) player.setProperty(k, v) end,
    warp = function(action, anim, deploy) player.warp(action, anim, deploy) end,
    canDeploy = function() local v = player.canDeploy(); return v end,
    isDeployed = function() local v = player.isDeployed(); return v end,
    worldId = function() local v = player.worldId(); return v end,
    position = function() local v = entity.position(); return v end,
    gravity = function(pos) local v = world.gravity(pos); return v end,
    breathable = function(pos) local v = world.breathable(pos); return v end,
  }
end

-- Engine callback
function init()
  message.setHandler(sb2_escort_probe.RUN_MESSAGE, function(_, _, args)
    local step, mode, err = sb2_escort_probe.parseArgs(args)
    if step == nil then return "escortprobe: " .. tostring(err) end
    pcall(sb2_i18n.load, type(args) == "table" and args.lang or nil)
    if job ~= nil and not job.done then return "escortprobe: a probe is still running" end
    job = sb2_escort_probe.newJob(_env(), step, { mode = mode })
    return "escortprobe: " .. step .. " started"
  end)
  local ok, pending = pcall(sb2_escort_probe.takeArrival,
    function(k) local v = player.getProperty(k); return v end, function(k, v) player.setProperty(k, v) end)
  if not ok then
    sb.logError("%s", sb2_escort_probe.TAG .. " arrival check failed: " .. tostring(pending))
  elseif pending ~= nil then
    pcall(sb2_i18n.load, nil)
    job = sb2_escort_probe.newJob(_env(), "arrival", { pending = pending })
  end
end

-- Engine callback
function update(dt)
  if job == nil then return end
  if not job:tick(dt) then job = nil end
end

_G["sb2_escort_probe_player"] = sb2_escort_probe_player
return sb2_escort_probe_player
