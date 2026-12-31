-- objects/sb2_fluid/sb2_machine_pane.lua
-- Klientsky skript stavovych panelov sb2 strojov (ScriptPane aj container pane portu). Server posiela
-- riadky {key, args, color} a tlacidla, preklad robi klient.
-- Used by: sb2_machine_pane.config, sb2_pipe_port_pane.config
-- Performance: dotaz raz za sekundu, iba kym je panel otvoreny
-- Lua 5.1 striktne.
require("/scripts/sb2_util.lua")
require("/scripts/sb2_config.lua")
require("/scripts/sb2_i18n.lua")
require("/scripts/sb2_fluid_view.lua")

local ui = nil
local T = nil
local pending = nil
local wait = 0
local button_ids = {}
local names = {}

local function log(msg)
  sb.logInfo((("[SB2_MACHINE_PANE] " .. msg):gsub("%%", "%%%%")))
end

local function source()
  if pane.containerEntityId ~= nil then return pane.containerEntityId() end
  return pane.sourceEntity()
end

local function itemName(name)
  if names[name] == nil then
    local ok, item = pcall(root.itemConfig, name)
    local text = ok and item and item.config and item.config.shortdescription or name
    names[name] = tostring(text):gsub("%^[^;^]*;", "")
  end
  return names[name]
end

local function request(message, ...)
  local id = source()
  if id == nil then return end
  pending = world.sendEntityMessage(id, message, ...)
end

local function show(model)
  local texts = sb2_fluid_view.render(model.lines, T, itemName)
  widget.setText("linesLabel", table.concat(texts, "\n"))
  button_ids = {}
  local buttons = model.buttons or {}
  for i = 1, ui.buttons do
    local button = buttons[i]
    widget.setVisible("btn" .. i, button ~= nil)
    if button ~= nil then
      button_ids[i] = button.id
      widget.setText("btn" .. i, T(button.key))
    end
  end
  if model.title ~= nil and pane.setTitle ~= nil then pane.setTitle(T(model.title), T("machine.subtitle")) end
end

local function failed()
  show({ lines = { { key = "machine.error.noAnswer", color = "orange" } } })
end

local function press(i)
  if button_ids[i] ~= nil and pending == nil then request("sb2_machine.action", button_ids[i]) end
end

function btn1() press(1) end
function btn2() press(2) end
function btn3() press(3) end

function init()
  ui = config.getParameter("sb2")
  sb2_i18n.load(nil)
  T = sb2_i18n.t
  for i = 1, ui.buttons do widget.setVisible("btn" .. i, false) end
  widget.setText("linesLabel", T("machine.loading"))
  wait = 0
end

function update(dt)
  if pending ~= nil then
    if not pending:finished() then return end
    local promise = pending
    pending = nil
    local ok, err = pcall(function()
      if promise:succeeded() and type(promise:result()) == "table" then show(promise:result()) else failed() end
    end)
    if not ok then log("reply handling failed: " .. tostring(err)) end
    wait = ui.refreshSeconds
    return
  end
  wait = wait - dt
  if wait <= 0 then request("sb2_machine.get") end
end
