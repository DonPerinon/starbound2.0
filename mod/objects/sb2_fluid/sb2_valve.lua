-- objects/sb2_fluid/sb2_valve.lua
-- Ventil: rura, ktoru drot (alebo bez drotu tlacidlo v paneli) zapina a vypina cez setConductive.
-- Used by: sb2_valve.object, sb2_machine_pane.lua
-- Performance: scriptDelta 10, volanie enginu iba pri zmene
-- Lua 5.1 striktne.
require("/scripts/sb2_util.lua")
require("/scripts/sb2_config.lua")
require("/scripts/sb2_fu_check.lua")
require("/scripts/sb2_fluid_view.lua")
require("/scripts/sb2_machine.lua")
require("/scripts/sb2_fluid_object.lua")

local machine = nil
local applied = nil

local function wired() return object.isInputNodeConnected(0) end

local function isOpen()
  if wired() then return object.getInputNodeLevel(0) end
  return storage.open == true
end

local function apply()
  local open = isOpen()
  if open == applied then return end
  applied = open
  animator.setAnimationState("flow", open and "open" or "closed")
  if machine.online then fluidGrid.setConductive(open) end
end

function init()
  object.setInteractive(true)
  if storage.open == nil then storage.open = true end
  machine = sb2_fluid_object.init({
    title = "fluid.title.valve",
    lines = function(lines)
      table.insert(lines, 1, { key = isOpen() and "machine.line.open" or "machine.line.closed",
        color = isOpen() and "green" or "gray" })
      if wired() then lines[#lines + 1] = { key = "machine.line.wired", color = "gray" } end
    end,
    buttons = function()
      if wired() then return nil end
      return { { id = "toggle", key = storage.open and "machine.button.close" or "machine.button.open" } }
    end,
    action = function(id)
      if id == "toggle" and not wired() then
        storage.open = not storage.open
        apply()
      end
    end
  })
  -- drotovy vstup nemusi byt v init este pripraveny; rozhodne prvy update
  applied = nil
  if not wired() then apply() end
end

function update(dt)
  apply()
end
