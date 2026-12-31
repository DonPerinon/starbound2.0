-- mod/scripts/sb2_customs_officer.lua
-- Skript colnika (nacita sa po /npcs/bmain.lua v npcs/sb2_customs_officer.npctype): beamout po timeoute
-- alebo odchode hraca, hlasenie zabitia hracom (docs/smuggling.md 4.6). Engine F33 (npc.setHostileTo) ak je:
-- colnik ostane priatelsky ku vsetkym okrem odmietajuceho; bez neho vanilla tim `enemy` (vsetci hraci).
-- Performance: raz za update NPC jedno odcitanie casu a zoznam zasahov
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local base_init, base_update, base_die = init, update, die
local info, age, since, attacker, hit_age, leaving = nil, 0, nil, nil, 0, false

local function _leave()
  if leaving then return end
  leaving = true
  status.addEphemeralEffect("beamoutanddie")
end

function init()
  if base_init then base_init() end
  info = config.getParameter("sb2_customs")
  if type(info) ~= "table" then return end
  if type(npc.setHostileTo) == "function" then
    npc.setDamageTeam({ type = "friendly", team = 1 })
    npc.setHostileTo({ info.target })
  end
end

function update(dt)
  if base_update then base_update(dt) end
  if info == nil then return end
  age = age + dt
  local notes
  notes, since = status.damageTakenSince(since)
  for i = 1, #(notes or {}) do
    if notes[i].healthLost and notes[i].healthLost > 0 then attacker, hit_age = notes[i].sourceEntityId, age end
  end
  if age >= info.timeout or not world.entityExists(info.target) then _leave() end
end

function die()
  if base_die then base_die() end
  if info == nil or leaving or attacker == nil or age - hit_age > 5 then return end
  if world.entityExists(attacker) and world.entityType(attacker) == "player" then
    world.sendEntityMessage(attacker, "sb2.customs.officerKilled", { faction = info.faction, officer_id = info.officer_id })
  end
end

_G["sb2_customs_officer"] = { loaded = true }
return _G["sb2_customs_officer"]
