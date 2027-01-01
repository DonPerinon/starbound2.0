-- objects/sb2_command_console/sb2_command_console.lua
-- Serverovy skript Velitelskeho pultu (docs/player-power.md 9.5): iba povie panelu id sveta (world.id() ma
-- iba server OpenStarboundu), aby flotila vedela, na ktorej stanici pult stoji. Vsetko ostatne ide z panelu
-- priamo na universe host (sb2.universe.fleet*).
-- Used by: sb2_command_console.object
-- Performance: ziadny tick (scriptDelta 0), jedna sprava pri otvoreni panelu
-- Lua 5.1 striktne.

function init()
  message.setHandler("sb2_console.where", function()
    if type(world.id) == "function" then
      local ok, id = pcall(world.id)
      if ok and type(id) == "string" then return { world_id = id } end
    end
    return {}
  end)
end
