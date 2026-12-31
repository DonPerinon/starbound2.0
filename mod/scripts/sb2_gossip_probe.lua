-- mod/scripts/sb2_gossip_probe.lua
-- Sonda G0 (docs/station-gossip.md 12): da sa z world skriptu prinutit NPC prehovorit cez
-- world.callScriptedEntity(npc, "npc.say", text)? Spusta admin prikazom /sb2 gossipprobe (sb2_world_diag);
-- vysledok ide do logu ako "[SB2_GOSSIP] probe: ..." a ako odpoved do chatu. Engine cez env.
-- Used by: sb2_world_diag
-- Performance: iba na prikaz admina
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local sb2_gossip_probe = {}

sb2_gossip_probe.RADIUS = 30

-- Public API (stable)
-- env = { players() -> {id}, position(id), npcs(pos, radius) -> {id}, say(id, text), log(msg) }.
-- Prve NPC pri prvom hracovi, ktory nejake v okoli ma. Vrati text odpovede.
function sb2_gossip_probe.run(env, T)
  local players = env.players()
  if players[1] == nil then
    env.log("[SB2_GOSSIP] probe: NO_PLAYER")
    return T("diag.gossipprobe.noPlayer")
  end
  for i = 1, #players do
    local pos = env.position(players[i])
    local npc = pos ~= nil and env.npcs(pos, sb2_gossip_probe.RADIUS)[1] or nil
    if npc ~= nil then
      local ok, result = pcall(env.say, npc, T("gossip.probe.line"))
      if not ok then
        env.log("[SB2_GOSSIP] probe: FAILED npc=" .. tostring(npc) .. " error=" .. tostring(result))
        return T("diag.gossipprobe.failed", tostring(result))
      end
      env.log("[SB2_GOSSIP] probe: CALLED npc=" .. tostring(npc) .. " returned=" .. tostring(result))
      return T("diag.gossipprobe.ok", tostring(npc), tostring(result))
    end
  end
  env.log("[SB2_GOSSIP] probe: NO_NPC within " .. sb2_gossip_probe.RADIUS)
  return T("diag.gossipprobe.noNpc", sb2_gossip_probe.RADIUS)
end

_G["sb2_gossip_probe"] = sb2_gossip_probe
return sb2_gossip_probe
