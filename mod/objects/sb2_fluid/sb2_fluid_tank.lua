-- objects/sb2_fluid/sb2_fluid_tank.lua
-- Nadrz sa do siete registruje sama z parametra sb2_fluid; skript iba ukazuje stav pri interakcii.
-- Used by: sb2_fluid_tank.object
-- Performance: cold path (bez update)
-- Lua 5.1 striktne.
require("/scripts/sb2_util.lua")
require("/scripts/sb2_config.lua")
require("/scripts/sb2_fu_check.lua")
require("/scripts/sb2_fluid_view.lua")
require("/scripts/sb2_machine.lua")
require("/scripts/sb2_fluid_object.lua")

local machine = nil

function init()
  object.setInteractive(true)
  machine = sb2_fluid_object.init({
    title = "fluid.title.tank",
    lines = function(lines)
      local own = fluidGrid.content()
      if own ~= nil then
        lines[#lines + 1] = { key = "fluid.line.own", args = { string.format("%.0f", own.amount) } }
      end
    end
  })
end
