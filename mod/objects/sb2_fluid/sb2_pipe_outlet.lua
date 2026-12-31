-- objects/sb2_fluid/sb2_pipe_outlet.lua
-- Vypust: taha zo siete a kladie kvapalinu na vlastnu dlazdicu. Poistky proti zaplaveniu: limit
-- prietoku (config), max. hladina dlazdice, chranene uzemia, plyny FU sa nevypustaju. Bez drotu je
-- po polozeni zatvorena (tlacidlo v paneli), s drotom sa riadi signalom.
-- Used by: sb2_pipe_outlet.object, sb2_machine_pane.lua
-- Performance: scriptDelta 10, jeden pull a jeden liquidAt
-- Lua 5.1 striktne.
require("/scripts/sb2_util.lua")
require("/scripts/sb2_config.lua")
require("/scripts/sb2_fu_check.lua")
require("/scripts/sb2_fluid_view.lua")
require("/scripts/sb2_machine.lua")
require("/scripts/sb2_fluid_object.lua")

local machine = nil
local budget = 0
local blocked = nil
local liquid_ids = {} -- fluid -> liquid id alebo false

local function liquidId(fluid)
  if liquid_ids[fluid] == nil then
    local ok, cfg = pcall(root.liquidConfig, fluid) -- sb2-compat-ignore (fork-only path)
    liquid_ids[fluid] = ok and cfg ~= nil and cfg.config.liquidId or false
  end
  return liquid_ids[fluid] or nil
end

local function wired() return object.isInputNodeConnected(0) end

local function isOpen()
  if wired() then return object.getInputNodeLevel(0) end
  return storage.open == true
end

local function step(dt)
  local position = entity.position()
  local tile = { position[1] + 0.5, position[2] + 0.5 }
  budget = sb2_fluid_view.refill(budget, machine.view.outlet.units_per_second, dt)
  local held = storage.held
  local fluid = held and held.fluid
  if fluid == nil then
    local info = fluidGrid.networkInfo()
    fluid = info ~= nil and info.fluid or nil
  end
  local amount, reason = sb2_fluid_view.release(machine.view, {
    open = isOpen(), fluid = fluid, liquid_id = fluid and liquidId(fluid),
    protected = world.isTileProtected(tile), tile = world.liquidAt(tile), budget = budget })
  blocked = reason ~= "rate" and reason or nil
  if amount <= 0 then return end
  if held == nil then
    local taken, taken_fluid = fluidGrid.pull(amount, fluid)
    if taken <= 0 then return end
    held = { fluid = taken_fluid, amount = taken }
  end
  local quantity = math.min(held.amount, amount)
  if world.spawnLiquid(tile, liquidId(held.fluid), quantity) then -- sb2-compat-ignore (fork-only path)
    budget = budget - quantity
    held.amount = held.amount - quantity
  else
    blocked = "occupied"
  end
  storage.held = held.amount > 0.000001 and held or nil
end

function init()
  object.setInteractive(true)
  if storage.open == nil then storage.open = false end
  machine = sb2_fluid_object.init({
    title = "fluid.title.outlet",
    lines = function(lines)
      lines[#lines + 1] = { key = isOpen() and "machine.line.open" or "machine.line.closed",
        color = isOpen() and "green" or "gray" }
      lines[#lines + 1] = { key = "fluid.line.outletRate",
        args = { string.format("%.0f", machine.view.outlet.units_per_second) } }
      if wired() then lines[#lines + 1] = { key = "machine.line.wired", color = "gray" } end
      if blocked ~= nil and blocked ~= "closed" then
        lines[#lines + 1] = { key = "fluid.outlet." .. blocked, color = "orange" }
      end
    end,
    buttons = function()
      if wired() then return nil end
      return { { id = "toggle", key = storage.open and "machine.button.close" or "machine.button.open" } }
    end,
    action = function(id)
      if id == "toggle" and not wired() then storage.open = not storage.open end
    end
  })
end

function update(dt)
  animator.setAnimationState("flow", isOpen() and "open" or "closed")
  if machine.online then step(dt) end
end
