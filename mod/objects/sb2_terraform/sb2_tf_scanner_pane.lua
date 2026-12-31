-- objects/sb2_terraform/sb2_tf_scanner_pane.lua
-- Client ScriptPane of the planet scanner (docs/terraforming.md T0): asks the object for a reading,
-- assesses it (sb2_terraform) and shows the report (sb2_terraform_view). Project choice and processor
-- count are local; nothing is written anywhere.
-- Used by: sb2_tf_scanner_pane.config
-- Performance: one message per open / rescan; render only on change
-- Lua 5.1 only.
local _G = _G or _ENV

require("/scripts/sb2_util.lua")
require("/scripts/sb2_config.lua")
require("/scripts/sb2_i18n.lua")
require("/scripts/sb2_eventlog_view.lua")
require("/scripts/sb2_terraform.lua")
require("/scripts/sb2_terraform_view.lua")

local LIST = "report.list"
local ui, T, rules, effects = nil, nil, nil, nil
local pending = nil
local reading, assessment = nil, nil
local project, count = 1, 1
local cache = { item = {}, price = {}, liquid = {}, effect = {} }
local planet_type_names = nil

local function log(msg)
  sb.logWarn((("[SB2_TF_PANE] " .. msg):gsub("%%", "%%%%")))
end

local function plain(text)
  return (tostring(text):gsub("%^[^;^]*;", ""))
end

local function itemInfo(name)
  if cache.item[name] == nil then
    local ok, item = pcall(root.itemConfig, name)
    local config = ok and item and item.config or {}
    cache.item[name] = plain(config.shortdescription or name)
    cache.price[name] = config.price or false
  end
  return cache.item[name], cache.price[name] or nil
end

local names = {
  item = function(name) return (itemInfo(name)) end,
  price = function(name)
    local _, price = itemInfo(name)
    return price
  end,
  liquid = function(id)
    if cache.liquid[id] == nil then
      local ok, name = pcall(root.liquidName, id)
      cache.liquid[id] = ok and name and (itemInfo("liquid" .. name)) or tostring(id)
      -- liquids without a liquid item keep their engine name
      if ok and name and cache.liquid[id] == "liquid" .. name then cache.liquid[id] = name end
    end
    return cache.liquid[id]
  end,
  -- FU's own label of the status effect (translated by language packs that patch it)
  effect = function(name)
    if cache.effect[name] == nil then
      local rule = effects.effects[name]
      local label = false
      if rule and rule.path then
        local ok, data = pcall(root.assetJson, rule.path)
        label = ok and type(data) == "table" and data.label and plain(data.label) or false
      end
      if not label then
        -- effects without a label (airless, no oxygen) have our own text
        label = sb2_i18n.section("tf.effect")[name] or name
      end
      cache.effect[name] = label
    end
    return cache.effect[name]
  end,
  planetType = function(name)
    if planet_type_names == nil then
      local ok, data = pcall(root.assetJson, rules.planet_type_names)
      planet_type_names = ok and type(data) == "table" and data.planetTypeNames or {}
    end
    return plain(planet_type_names[name] or name)
  end,
}

local function setStatus(text) widget.setText("statusLabel", text or "") end

local function setControls(visible)
  for i = 1, #ui.controls do widget.setVisible(ui.controls[i], visible) end
end

local function render()
  local view = sb2_terraform_view.render({ reading = reading, assessment = assessment, project = project,
    count = count, rules = rules, effects = effects, T = T, names = names, width = ui.lineChars })
  widget.setText("planetLabel", sb2_eventlog_view.truncate(view.header, ui.headerChars))
  widget.setText("infoLabel", sb2_eventlog_view.truncate(view.info, ui.lineChars))
  widget.setText("sizeLabel", view.size)
  widget.clearListItems(LIST)
  for i = 1, #view.lines do
    local item = widget.addListItem(LIST)
    local color = ui.colors[view.lines[i].color or "plain"]
    widget.setText(LIST .. "." .. item .. ".text", (color or "") .. view.lines[i].text .. "^reset;")
  end
  setControls(assessment.terraformable)
  widget.setText("countLabel", assessment.terraformable and T("tf.units", tostring(count)) or "")
  if assessment.terraformable then
    widget.setButtonImages("modeStabilize", project == 1 and ui.activeImages or ui.images)
    widget.setButtonImages("modeConvert", project > 1 and ui.activeImages or ui.images)
    widget.setVisible("modeConvert", view.projectCount > 1)
    widget.setVisible("targetPrev", project > 1)
    widget.setVisible("targetNext", project > 1)
  end
end

local function request()
  if pending ~= nil then return end
  setStatus(T("tf.loading"))
  pending = world.sendEntityMessage(pane.sourceEntity(), "sb2_tf.survey")
end

local function onReply(reply)
  if type(reply) ~= "table" or not reply.ok then
    setStatus(T(type(reply) == "table" and reply.reason or "tf.error.noAnswer"))
    return
  end
  reading = reply.reading
  -- empty lists in a JSON message can arrive as nil
  reading.effects, reading.cave_liquids = reading.effects or {}, reading.cave_liquids or {}
  assessment = sb2_terraform.assess(reading, rules, effects)
  if project > #assessment.projects then project = 1 end
  setStatus("")
  render()
end

function init()
  ui = config.getParameter("sb2")
  sb2_i18n.load(nil)
  T = sb2_i18n.t
  rules = sb2_config.load(sb2_terraform.RULES_PATH)
  effects = sb2_config.load(sb2_terraform.EFFECTS_PATH)
  sb2_terraform.validate(rules, effects)
  pane.setTitle(T("tf.title"), T("tf.subtitle"))
  widget.setText("modeStabilize", T("tf.button.stabilize"))
  widget.setText("modeConvert", T("tf.button.convert"))
  widget.setText("targetPrev", "<")
  widget.setText("targetNext", ">")
  widget.setText("countMinus", T("tf.button.fewer"))
  widget.setText("countPlus", T("tf.button.more"))
  widget.setText("rescan", T("tf.button.rescan"))
  setControls(false)
  request()
end

function update(dt)
  if pending == nil or not pending:finished() then return end
  local promise = pending
  pending = nil
  local ok, err = pcall(function()
    if promise:succeeded() then onReply(promise:result()) else setStatus(T("tf.error.noAnswer")) end
  end)
  if not ok then
    log("reply handling failed: " .. tostring(err))
    setStatus(T("tf.error.internal"))
  end
end

local function choose(index)
  if assessment == nil or not assessment.terraformable then return end
  project = index
  render()
end

local function setCount(value)
  if assessment == nil then return end
  count = math.max(1, math.min(value, rules.max_processors_per_type))
  render()
end

function modeStabilize() choose(1) end

function modeConvert()
  if project == 1 and assessment and #assessment.projects > 1 then choose(2) end
end

-- cycles through the conversion targets (entries 2..n)
function targetPrev()
  if assessment and project > 1 then choose(project > 2 and project - 1 or #assessment.projects) end
end

function targetNext()
  if assessment and project > 1 then choose(project < #assessment.projects and project + 1 or 2) end
end

function countMinus() setCount(count - 1) end
function countPlus() setCount(count + 1) end
function rescan() request() end
function rowSelected() end
