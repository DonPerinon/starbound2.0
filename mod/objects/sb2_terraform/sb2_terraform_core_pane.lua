-- objects/sb2_terraform/sb2_terraform_core_pane.lua
-- Client ScriptPane of the Terraforming Core: asks the object for its model every 2 s, renders it
-- (sb2_tf_project_view) and sends button actions. Cancel and Restore need a second click.
-- Used by: sb2_terraform_core_pane.config
-- Performance: one message per 2 s while open
-- Lua 5.1 only.
local _G = _G or _ENV

require("/scripts/sb2_util.lua")
require("/scripts/sb2_config.lua")
require("/scripts/sb2_i18n.lua")
require("/scripts/sb2_eventlog_view.lua")
require("/scripts/sb2_terraform.lua")
require("/scripts/sb2_terraform_view.lua")
require("/scripts/sb2_terraform_names.lua")
require("/scripts/sb2_tf_project.lua")
require("/scripts/sb2_tf_project_view.lua")

local LIST = "report.list"
local SLOTS = { "main", "cancel", "revert", "day" }
local CONFIRM = { cancel = true, revert = true }
local ui, T, rules, effects, names = nil, nil, nil, nil, nil
local pending, wait, armed, buttons = nil, 0, nil, {}
local shown = nil

local function widgetName(slot) return "btn_" .. slot end

local function args(extra)
  local out = { uuid = player.uniqueId(), admin = player.isAdmin(), name = world.entityName(player.id()) }
  for k, v in pairs(extra or {}) do out[k] = v end
  return out
end

local function render(model)
  local view = sb2_tf_project_view.render({ model = model, rules = rules, effects = effects, T = T,
    names = names, width = ui.lineChars })
  buttons = view.buttons
  widget.setText("planetLabel", sb2_eventlog_view.truncate(view.header, ui.headerChars))
  if model.notice then widget.setText("statusLabel", T(model.notice)) end
  for i = 1, #SLOTS do
    local button = buttons[SLOTS[i]]
    widget.setVisible(widgetName(SLOTS[i]), button ~= nil)
    if button then widget.setText(widgetName(SLOTS[i]), T(button.key)) end
  end
  local parts = {}
  for i = 1, #view.lines do
    local color = ui.colors[view.lines[i].color or "plain"]
    parts[i] = (color or "") .. view.lines[i].text .. "^reset;"
  end
  -- rebuild the list only when it changed, so scrolling is not reset every refresh
  local joined = table.concat(parts, "\n")
  if joined == shown then return end
  shown = joined
  widget.clearListItems(LIST)
  for i = 1, #parts do
    local item = widget.addListItem(LIST)
    widget.setText(LIST .. "." .. item .. ".text", parts[i])
  end
end

local function send(message, extra)
  pending = world.sendEntityMessage(pane.sourceEntity(), message, args(extra))
end

local function press(slot)
  local button = buttons[slot]
  if button == nil or pending ~= nil then return end
  if CONFIRM[slot] and armed ~= slot then
    armed = slot
    widget.setText("statusLabel", T("tf.core.confirm"))
    return
  end
  armed = nil
  widget.setText("statusLabel", "")
  send("sb2_tf.core.action", { id = button.id })
end

function btn_main() press("main") end
function btn_cancel() press("cancel") end
function btn_revert() press("revert") end
function btn_day() press("day") end
function rowSelected() end

function init()
  ui = config.getParameter("sb2")
  sb2_i18n.load(nil)
  T = sb2_i18n.t
  rules = sb2_config.load(sb2_terraform.RULES_PATH)
  effects = sb2_config.load(sb2_terraform.EFFECTS_PATH)
  sb2_tf_project.validateConfig(rules)
  local own = sb2_i18n.section("tf.effect")
  names = sb2_terraform_names.new(effects, function(name) return own[name] end)
  pane.setTitle(T("tf.core.title"), T("tf.core.subtitle"))
  for i = 1, #SLOTS do widget.setVisible(widgetName(SLOTS[i]), false) end
  widget.setText("statusLabel", T("tf.loading"))
  send("sb2_tf.core.get")
end

function update(dt)
  if pending ~= nil then
    if not pending:finished() then return end
    local promise = pending
    pending, wait = nil, ui.refreshSeconds
    local ok, err = pcall(function()
      if promise:succeeded() and type(promise:result()) == "table" then
        if not armed and not promise:result().notice then widget.setText("statusLabel", "") end
        render(promise:result())
      else
        widget.setText("statusLabel", T("tf.core.error.noAnswer"))
      end
    end)
    if not ok then
      sb.logWarn("%s", "[SB2_TF_PANE] reply handling failed: " .. tostring(err))
      widget.setText("statusLabel", T("tf.core.error.internal"))
    end
    return
  end
  wait = wait - dt
  if wait <= 0 then send("sb2_tf.core.get") end
end
