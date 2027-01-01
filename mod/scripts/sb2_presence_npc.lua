-- mod/scripts/sb2_presence_npc.lua
-- Skript frakcnej straze a uradnika (po /npcs/bmain.lua): vyzbroj podla rasy a tieru sveta, reakcie cez
-- sb2_presence agenta, tichy odchod (beamout) pri zmene vlastnika alebo bez hracov.
-- Performance: agent raz za tick_seconds
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_presence = sb2_load("sb2_presence")

local base_init, base_update, base_die = init, update, die
local agent, cfg, leaving, attacker = nil, nil, false, nil

local function _log(msg) sb.logError((("[SB2_PRESENCE] " .. msg):gsub("%%", "%%%%"))) end

local function _itemExists(name)
  local ok, c = pcall(root.itemConfig, name)
  return ok and c ~= nil
end

local function _equip(faction)
  local role = cfg.npc_roles[npc.npcType()]
  local f = cfg.factions[faction]
  local tier = math.max(1, math.min(cfg.armor_tier_max, math.floor(world.threatLevel())))
  local prefix = f and f.armor or cfg.armor_fallback
  if not _itemExists(prefix .. "tier" .. tier .. "chest") then
    sb.logWarn((("[SB2_PRESENCE] no armour " .. prefix .. "tier" .. tier .. ", using " .. cfg.armor_fallback):gsub("%%", "%%%%")))
    prefix = cfg.armor_fallback
  end
  for slot, part in pairs({ head = "head", chest = "chest", legs = "pants" }) do
    npc.setItemSlot(slot, prefix .. "tier" .. tier .. part)
  end
  for slot, item in pairs(role.weapons or {}) do npc.setItemSlot(slot, item) end
end

local function _env()
  return {
    get = function(k) return world.getProperty(k) end,
    set = function(k, v) world.setProperty(k, v) end,
    now = function() return world.time() end,
    station = sb2_presence.engineStation,
    players = function(radius) return world.entityQuery(mcontroller.position(), radius, { includedTypes = { "player" } }) end,
    player_count = function() return #world.players() end,
    uuid = function(id) return world.entityUniqueId(id) end,
    send = function(id, msg, args) return world.sendEntityMessage(id, msg, args) end,
    say = function(text) npc.say(text) end,
    leave = function()
      leaving = true
      status.addEphemeralEffect("beamoutanddie")
    end,
    has_f33 = function() return type(npc.setHostileTo) == "function" end,
    attack = function(id, how)
      if how == "attack_one" then
        npc.setHostileTo({ id })
      else
        npc.setDamageTeam({ type = "enemy", team = 2 })
      end
    end,
    calm = function()
      if type(npc.setHostileTo) == "function" then npc.setHostileTo({}) end
      npc.setDamageTeam({ type = "friendly", team = 1 })
    end,
    level = function() return world.threatLevel() end,
  }
end

function init()
  if base_init then base_init() end
  local info = config.getParameter("sb2_presence")
  local ok, err = pcall(function()
    cfg = sb2_presence.loadConfig()
    if cfg == nil or type(info) ~= "table" then return end
    agent = sb2_presence.newAgent(_env(), cfg, info.faction, npc.npcType())
    npc.setDamageTeam({ type = "friendly", team = 1 })
    _equip(info.faction)
  end)
  if not ok then _log("npc init failed: " .. tostring(err)) end
  -- bez configu / dat nema NPC co robit
  if agent == nil then
    leaving = true
    status.addEphemeralEffect("beamoutanddie")
  end
end

local since
function update(dt)
  if base_update then base_update(dt) end
  if agent == nil or leaving then return end
  local notes
  notes, since = status.damageTakenSince(since)
  for i = 1, #(notes or {}) do
    if notes[i].healthLost and notes[i].healthLost > 0 then attacker = notes[i].sourceEntityId end
  end
  local ok, err = pcall(agent.update, agent, dt)
  if not ok then
    _log("npc update failed, leaving: " .. tostring(err))
    leaving = true
    status.addEphemeralEffect("beamoutanddie")
  end
end

-- sprava od sb2_presence.spawn (world.callScriptedEntity): zmenil sa vlastnik
function sb2_presence_dismiss()
  if leaving then return end
  leaving = true
  status.addEphemeralEffect("beamoutanddie")
end

-- interakcia: uradnik ponukne sluzby, straz zopakuje postoj (text sklada klient hraca)
function handleInteract(args)
  if agent == nil then return nil end
  local ok, err = pcall(function()
    local desk = agent:deskArgs(args.sourceId)
    if desk == nil then return end
    desk.role = cfg.npc_roles[npc.npcType()].role
    agent:ask(args.sourceId, sb2_presence.MSG_DESK, desk)
  end)
  if not ok then _log("interaction failed: " .. tostring(err)) end
  return nil
end

function die()
  if base_die then base_die() end
  if agent ~= nil and not leaving and attacker ~= nil then
    local ok, err = pcall(sb2_presence.markKilled, { get = function(k) return world.getProperty(k) end,
      set = function(k, v) world.setProperty(k, v) end, now = function() return world.time() end })
    if not ok then _log("die failed: " .. tostring(err)) end
  end
end

_G["sb2_presence_npc"] = { loaded = true }
return _G["sb2_presence_npc"]
