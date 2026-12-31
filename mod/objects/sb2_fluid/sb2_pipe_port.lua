-- objects/sb2_fluid/sb2_pipe_port.lua
-- Port: tekute itemy z vlastnych slotov pretlaci do siete (1 item = 1 jednotka). Item sa spotrebuje do
-- zasobnika storage.buffer a z neho sa pushuje, takze zlomkovy prietok nic nestrati.
-- Used by: sb2_pipe_port.object (container), sb2_machine_pane.lua
-- Performance: scriptDelta 10 (6x/s), O(sloty)
-- Lua 5.1 striktne.
require("/scripts/sb2_util.lua")
require("/scripts/sb2_config.lua")
require("/scripts/sb2_fu_check.lua")
require("/scripts/sb2_fluid_view.lua")
require("/scripts/sb2_machine.lua")
require("/scripts/sb2_fluid_object.lua")

local machine = nil
local refusal = nil

local function pushBuffer()
  for fluid, amount in pairs(storage.buffer) do
    local accepted = fluidGrid.push(fluid, amount)
    if accepted <= 0 then
      refusal = fluidGrid.lastRefusal() or refusal
    else
      refusal = nil
      local left = amount - accepted
      storage.buffer[fluid] = left > 0.000001 and left or nil
    end
  end
end

function init()
  storage.buffer = storage.buffer or {}
  machine = sb2_fluid_object.init({
    title = "fluid.title.port",
    lines = function(lines)
      local waiting = 0
      for _, amount in pairs(storage.buffer) do waiting = waiting + amount end
      if waiting > 0 then
        lines[#lines + 1] = { key = "fluid.line.buffer", args = { string.format("%.1f", waiting) } }
      end
      if refusal ~= nil then lines[#lines + 1] = sb2_fluid_view.refusalLine(machine.view, refusal) end
    end
  })
end

function update(dt)
  if not machine.online then return end
  refusal = nil
  pushBuffer()
  local info = fluidGrid.networkInfo()
  local room = info ~= nil and info.network ~= nil and (info.volume - info.content) or 0
  local can_push = function(fluid)
    local ok, reason = fluidGrid.canPush(fluid)
    return ok, reason
  end
  local take, why = sb2_fluid_view.intake(machine.view, world.containerItems(entity.id()) or {},
    world.containerSize(entity.id()), can_push, storage.buffer, room, machine.view.port.units_per_second * dt)
  if take == nil then
    if why ~= nil and refusal == nil then
      why.networkFluid = info ~= nil and info.fluid or nil
      refusal = why
    end
    return
  end
  if world.containerConsumeAt(entity.id(), take.slot - 1, take.count) then
    storage.buffer[take.fluid] = (storage.buffer[take.fluid] or 0) + take.count
    pushBuffer()
  end
end

-- rozbity port vrati cele jednotky zo zasobnika (sloty vypadnu samy)
function die()
  if machine == nil then return end
  for fluid, amount in pairs(storage.buffer) do
    local item, count = machine.view.item_of[fluid], math.floor(amount + 0.000001)
    if item ~= nil and count > 0 then world.spawnItem(item, entity.position(), count) end
  end
  storage.buffer = {}
end
