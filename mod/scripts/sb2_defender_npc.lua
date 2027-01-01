-- mod/scripts/sb2_defender_npc.lua
-- Skript obrancu a zoldniera utoku na stanicu (po /npcs/bmain.lua; docs/station-assault.md 3.5): tim podla roly,
-- vyzbroj podla rasy a tieru sveta (sb2_presence.config + sb2_assault.config npcs.equipment), cielovy bod =
-- riadiaci bod (spawn poloha pre spravanie hostileguard, nahrada sb2_raid_advance), odchod `sb2_asl_dismiss`.
-- NPC je neperzistentne; bez parametra sb2_assault (spawn mimo directora) hned odide.
-- Performance: iba init; update = bmain
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local base_init = init
local leaving = false

local function _log(msg) sb.logWarn("%s", "[SB2_ASSAULT] " .. msg) end

local function _itemExists(name)
  local ok, c = pcall(root.itemConfig, name)
  return ok and c ~= nil
end

-- Internal: vyzbroj (zbrane z configu utoku, brnenie z presence configu podla frakcie)
local function _equip(info, role)
  local sb2_config = sb2_load("sb2_config")
  local acfg = sb2_config.load("/configs/sb2_assault.config")
  local pcfg = sb2_config.load("/configs/sb2_presence.config")
  local f = info.faction and pcfg.factions[info.faction] or nil
  local tier = math.max(1, math.min(pcfg.armor_tier_max, math.floor(world.threatLevel())))
  local prefix = (role ~= "merc" and f and f.armor) or pcfg.armor_fallback
  if not _itemExists(prefix .. "tier" .. tier .. "chest") then prefix = pcfg.armor_fallback end
  for slot, part in pairs({ head = "head", chest = "chest", legs = "pants" }) do
    if _itemExists(prefix .. "tier" .. tier .. part) then npc.setItemSlot(slot, prefix .. "tier" .. tier .. part) end
  end
  for slot, item in pairs(acfg.npcs.equipment[role] or {}) do
    if _itemExists(item) then npc.setItemSlot(slot, item) end
  end
  local mult = acfg.npcs.health_mult[role]
  if type(mult) == "number" and mult ~= 1 then
    status.setPersistentEffects("sb2_assault", { { stat = "maxHealth", effectiveMultiplier = mult } })
  end
  -- vyssie maximum, ale nie aktualne zdravie: obranca by zacal zraneny (nasobok 3 = tretina zivota)
  status.setResourcePercentage("health", 1.0)
end

-- Internal: rola z typu NPC
local function _role(info)
  local t = npc.npcType()
  if info.role == "merc" then return "merc" end
  if info.role == "commander" then return "commander" end
  return (t:match("^sb2_defender_(.+)$")) or "trooper"
end

-- Engine: odchod (director, upratanie)
function sb2_asl_dismiss()
  if leaving then return end
  leaving = true
  status.addEphemeralEffect("beamoutanddie")
end

function init()
  local info = config.getParameter("scriptConfig.sb2_assault") or config.getParameter("sb2_assault")
  -- ciel (riadiaci bod) pred bmain init: hostileguard cita spawn polohu pri vytvoreni behavior (KI-066)
  if type(info) == "table" and type(info.point) == "table" and type(storage) == "table" then
    storage.spawnPosition = { info.point[1], info.point[2] }
  end
  if base_init then base_init() end
  if type(info) ~= "table" then
    sb2_asl_dismiss()
    return
  end
  local ok, err = pcall(function()
    if info.team == "ally" then npc.setDamageTeam({ type = "friendly", team = 1 })
    else npc.setDamageTeam({ type = "enemy", team = 2 }) end
    _equip(info, _role(info))
    if type(info.point) == "table" then
      storage.spawnPosition = { info.point[1], info.point[2] }
      if type(self) == "table" and type(self.board) == "table" and type(self.board.setPosition) == "function" then
        self.board:setPosition("spawn", storage.spawnPosition)
      end
    end
  end)
  if not ok then _log("defender init failed: " .. tostring(err)) end
end

_G["sb2_defender_npc"] = { loaded = true }
return _G["sb2_defender_npc"]
