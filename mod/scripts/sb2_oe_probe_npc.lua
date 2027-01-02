-- mod/scripts/sb2_oe_probe_npc.lua
-- Skript NPC sondy O-S6 (po /npcs/bmain.lua): interakcia zapise znacku do world property a NPC odide
-- statusom beamoutanddie (bez dropu, ako stráze sb2_presence); sonda ho rovnako odvola cez sb2OeProbeDespawn.
-- Used by: npcs/sb2_oe_probe_npc.npctype
-- Performance: iba pri interakcii
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local base_init = init
local used = false

function init()
  if base_init then base_init() end
  npc.setInteractive(true)
end

function interact(args)
  if used then return nil end
  used = true
  sb.logInfo("%s", "[SB2_OE_PROBE] O-S6 INFO interact ran on npc " .. tostring(entity.id()))
  world.setProperty("sb2_oe_probe_npc", { id = entity.id() })
  status.addEphemeralEffect("beamoutanddie")
  return nil
end

-- volane sondou cez world.callScriptedEntity (bez interakcie / /sb2 oe probe stop): odchod bez dropu
function sb2OeProbeDespawn()
  used = true
  status.addEphemeralEffect("beamoutanddie")
end

_G["sb2_oe_probe_npc"] = { used = function() return used end }
