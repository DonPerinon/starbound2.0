-- objects/sb2_grid_monitor/sb2_grid_monitor_pane.lua
-- Klientsky ScriptPane monitora siete (docs/power-grid-pipes.md 4.8): stav a dovod, vyroba / spotreba /
-- batérie / palivo, poradie vypinania s prepinacom priority, posledne zmeny. Model pocita server
-- (sb2_grid_view.model), texty sb2_grid_view.render v jazyku hraca.
-- Used by: sb2_grid_monitor_pane.config
-- Performance: dotaz raz za `refreshSeconds`, iba kym je panel otvoreny
-- Lua 5.1 striktne.
local _G = _G or _ENV

require("/scripts/sb2_util.lua")
require("/scripts/sb2_config.lua")
require("/scripts/sb2_i18n.lua")
require("/scripts/sb2_eventlog_view.lua")
require("/scripts/sb2_grid_view.lua")

local ui = nil
local T = nil
local LIST = "consumers.list"
local pending, pending_set = nil, false
local wait = 0
local model = nil
local items = {}          -- listove polozky v poradi riadkov
local selected = nil      -- entityId vybraneho spotrebica
local rebuilding = false
local names = {}          -- object/item -> zobrazovane meno (cache)

local function log(msg)
  sb.logInfo((("[SB2_GRID_PANE] " .. msg):gsub("%%", "%%%%")))
end

local function displayName(name)
  if names[name] == nil then
    local ok, item = pcall(root.itemConfig, name)
    local text = ok and item and item.config and item.config.shortdescription or name
    names[name] = tostring(text):gsub("%^[^;^]*;", "")
  end
  return names[name]
end

local function setStatus(text) widget.setText("statusLabel", text or "") end

local function rowById(id)
  if model == nil then return nil end
  for i = 1, #model.rows do
    if model.rows[i].id == id then return model.rows[i] end
  end
  return nil
end

local function renderSelection()
  local row = rowById(selected)
  widget.setText("selLabel", row and T("grid.select.machine",
    sb2_eventlog_view.truncate(displayName(row.object), ui.nameChars)) or T("grid.select.hint"))
  for i = 1, #ui.classes do
    local name = "class_" .. ui.classes[i]
    widget.setVisible(name, row ~= nil)
    if row ~= nil then
      widget.setButtonImages(name, row.class == ui.classes[i] and ui.classActiveImages or ui.classImages)
    end
  end
  widget.setVisible("orderEarlier", row ~= nil)
  widget.setVisible("orderLater", row ~= nil)
end

local function render()
  local view = sb2_grid_view.render(model, T, displayName)
  widget.setText("stateLabel", view.state)
  widget.setText("reasonLabel", view.reason)
  widget.setText("supplyLabel", view.supply)
  widget.setText("batteryLabel", view.battery)
  widget.setText("fuelLabel", view.fuel)
  widget.setText("eventsLabel", #view.events > 0 and table.concat(view.events, "\n") or T("grid.events.none"))
  -- prestavba iba pri zmene poctu riadkov, inak by list kazde 2 s skocil na zaciatok
  rebuilding = true
  if #items ~= #view.rows then
    widget.clearListItems(LIST)
    items = {}
    for i = 1, #view.rows do items[i] = widget.addListItem(LIST) end
  end
  local found = false
  for i = 1, #view.rows do
    local row, base = view.rows[i], LIST .. "." .. items[i]
    widget.setData(base, row.id)
    widget.setText(base .. ".name", sb2_eventlog_view.truncate(row.name, ui.nameChars))
    widget.setText(base .. ".class", row.class)
    widget.setText(base .. ".watts", row.watts)
    widget.setText(base .. ".note", row.note)
    if row.id == selected then
      widget.setListSelected(LIST, items[i])
      found = true
    end
  end
  rebuilding = false
  if not found then selected = nil end
  widget.setText("emptyLabel", #view.rows == 0 and T("grid.empty") or "")
  renderSelection()
end

local function showOff(reason)
  model = nil
  for _, name in ipairs({ "supplyLabel", "batteryLabel", "fuelLabel", "eventsLabel", "eventsHeader", "orderHeader",
    "emptyLabel", "selLabel" }) do
    widget.setText(name, "")
  end
  widget.clearListItems(LIST)
  items, selected = {}, nil
  widget.setText("stateLabel", "^gray;" .. T("grid.state.unconnected") .. "^reset;")
  widget.setText("reasonLabel", T(reason or "grid.off.unknown"))
  renderSelection()
  widget.setText("selLabel", "")
end

local function request(message, is_set, ...)
  pending = world.sendEntityMessage(pane.sourceEntity(), message, ...)
  pending_set = is_set
end

local function refresh()
  wait = ui.refreshSeconds
  request("sb2_grid.getInfo", false)
end

local function onReply(reply)
  if type(reply) ~= "table" then
    setStatus(T("grid.error.noAnswer"))
    return
  end
  if pending_set then
    setStatus(reply.ok and "" or T(reply.reason or "grid.error.internal"))
    refresh()
    return
  end
  if not reply.ok then
    showOff(reply.reason)
    return
  end
  model = reply.model
  -- prazdne zoznamy z JSON spravy mozu prist ako nil
  model.rows, model.events = model.rows or {}, model.events or {}
  model.fuel, model.classes = model.fuel or {}, model.classes or {}
  widget.setText("orderHeader", T("grid.order.header"))
  widget.setText("eventsHeader", T("grid.events.header"))
  render()
end

local function change(class, delta)
  local row = rowById(selected)
  if row == nil or pending ~= nil then return end
  request("sb2_grid.setClass", true, row.id, class or row.class, row.order + delta)
end

function init()
  ui = config.getParameter("sb2")
  sb2_i18n.load(nil)
  T = sb2_i18n.t
  pane.setTitle(T("grid.title"), T("grid.subtitle"))
  for i = 1, #ui.classes do
    widget.setText("class_" .. ui.classes[i], T("grid.class." .. ui.classes[i]))
  end
  widget.setText("orderEarlier", T("grid.button.earlier"))
  widget.setText("orderLater", T("grid.button.later"))
  widget.setText("stateLabel", T("grid.loading"))
  renderSelection()
  refresh()
end

function update(dt)
  if pending ~= nil then
    if not pending:finished() then return end
    local promise = pending
    pending = nil
    local ok, err = pcall(function()
      if promise:succeeded() then onReply(promise:result()) else setStatus(T("grid.error.noAnswer")) end
    end)
    if not ok then
      log("reply handling failed: " .. tostring(err))
      setStatus(T("grid.error.internal"))
    end
    return
  end
  wait = wait - dt
  if wait <= 0 then refresh() end
end

function rowSelected()
  if rebuilding then return end
  local item = widget.getListSelected(LIST)
  if item == nil then return end
  selected = widget.getData(LIST .. "." .. item)
  renderSelection()
end

-- trieda: poradie sa pri zmene triedy vynuluje; earlier = vypinany neskor (mensie order)
local function setClass(class)
  local row = rowById(selected)
  if row ~= nil then change(class, -row.order) end
end

function class_life() setClass("life") end
function class_defense() setClass("defense") end
function class_production() setClass("production") end
function class_farming() setClass("farming") end
function class_comfort() setClass("comfort") end
function orderEarlier() change(nil, -1) end
function orderLater() change(nil, 1) end
