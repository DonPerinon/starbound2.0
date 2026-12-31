-- mod/scripts/sb2_world_deaths.lua
-- World skript: hook `entityDeath(event)` (fork F12) -> zaznam smrti bossa do Galaxy Event Logu.
-- Bez hooku (vanilla, stary fork) sa nikdy nezavola a nic sa nerozbije; kazde nevanilkove API je za type() checkom.
-- Pozri sb2_boss_death (logika), sb2_boss_registry (zoznam bossov), docs/bosses.md 12.
-- Used by: sb2_world_deaths_main (scriptContexts v worldserver.config.patch)
-- Performance: smrt ne-bossa = jedno hashovanie; boss = cold path
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_host_protocol = sb2_load("sb2_host_protocol")
local sb2_boss_registry = sb2_load("sb2_boss_registry")
local sb2_boss_death = sb2_load("sb2_boss_death")
local sb2_boss_config = sb2_load("sb2_boss_config")
local sb2_boss_logic = sb2_load("sb2_boss_logic")

local sb2_world_deaths = {}

local forwarder = nil
local failed = false

local function engineLog(msg, level)
  if type(sb) ~= "table" then return end
  if level == "error" then sb.logError("%s", msg) elseif level == "warn" then sb.logWarn("%s", msg) else sb.logInfo("%s", msg) end
end

-- Internal: engine `env` pre forwarder; kazde API sa overuje pri pouziti
local function engineEnv()
  return {
    send = function(name, payload)
      if type(universe) ~= "table" or type(universe.sendOwnUniverseMessage) ~= "function" then return nil end
      return universe.sendOwnUniverseMessage(name, payload)
    end,
    nameOf = function(id)
      if type(world) ~= "table" or type(world.entityName) ~= "function" then return nil end
      return world.entityName(id)
    end,
    players = function()
      if type(world) ~= "table" or type(world.players) ~= "function" then return {} end
      local out = {}
      for _, id in ipairs(world.players()) do
        out[#out + 1] = { id = id, name = type(world.entityName) == "function" and world.entityName(id) or nil }
      end
      return out
    end,
    time = function() return type(world) == "table" and type(world.time) == "function" and world.time() or nil end,
    threat = function() return type(world) == "table" and type(world.threatLevel) == "function" and world.threatLevel() or nil end,
    -- Smrt entity aktivneho suboja: encounter stagehand ju inak pri 1 Hz sledovani nemusi stihnut (Bone Dragon
    -- zmizne ~0.1 s po smrti a suboj by skoncil ako "fled").
    notifyEncounter = function(event)
      local cfg = sb2_boss_config.load()
      local kind, state = sb2_boss_logic.stateKind(world.getProperty(cfg.world.state_property))
      if kind ~= "active" or state.active.entity_unique_id ~= event.uniqueId then return end
      world.sendEntityMessage(state.active.stagehand_unique_id, cfg.encounter.death_message,
        { entity_unique_id = event.uniqueId, position = event.position })
    end,
  }
end

-- Public API (stable)
-- Nacita register a vytvori forwarder; chybny config = hlasny error a modul sa vypne (zvysok modu bezi).
function sb2_world_deaths.init()
  local ok, err = pcall(function()
    local env = engineEnv()
    forwarder = sb2_boss_death.newForwarder({ index = sb2_boss_registry.load(), send = env.send,
      message = sb2_host_protocol.UMSG.bossDeath, time = env.time, threat = env.threat, players = env.players,
      nameOf = env.nameOf, notifyEncounter = env.notifyEncounter, log = engineLog })
  end)
  if not ok then
    failed = true
    forwarder = nil
    engineLog("[SB2_DEATHS] boss registry failed to load, boss deaths are not recorded: " .. tostring(err), "error")
  end
end

-- Public API (stable)
-- Hook enginu `entityDeath(event)`.
function sb2_world_deaths.onEntityDeath(event)
  if forwarder == nil then
    if failed then return end
    sb2_world_deaths.init()
    if forwarder == nil then return end
  end
  forwarder:onDeath(event)
end

-- Public API (stable)
function sb2_world_deaths.update(dt)
  if forwarder ~= nil then forwarder:update(dt) end
end

-- Public API (stable)
function sb2_world_deaths.stats()
  return forwarder ~= nil and forwarder:stats() or nil
end

_G["sb2_world_deaths"] = sb2_world_deaths
return sb2_world_deaths
