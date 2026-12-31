-- objects/sb2_field/sb2_field_generator.lua
-- Generator siloveho pola (engine F20): kruhove pole vlastnene objektom, napajane zo siete F17 ako
-- trieda "defense" (configs/sb2_grid.config class_by_object). Uzol 0 = napajanie, uzol 1 = riadiaci drot.
-- Nabitie, polomer a zapnutie sa drzia v storage. Admin variant *_enemy meni team/power parametrom.
-- Used by: sb2_field_generator(.object|_enemy.object), sb2_machine_pane.lua
-- Performance: scriptDelta 30 (2x/s), jeden forceField.status
-- Lua 5.1 striktne.
require("/scripts/sb2_util.lua")
require("/scripts/sb2_config.lua")
require("/scripts/sb2_fu_check.lua")
require("/scripts/sb2_fluid_view.lua")
require("/scripts/sb2_field_view.lua")
require("/scripts/sb2_machine.lua")

local cfg = nil
local settings = nil     -- parameter sb2_fieldSettings (team, power)
local online, off_key = false, nil
local field = nil
local create_error = nil

local function wired() return object.isInputNodeConnected(1) end

local function wantEnabled()
  if wired() then return object.getInputNodeLevel(1) end
  return storage.enabled == true
end

local function shape()
  -- objekt 2x2 ma dlazdice x -1..0, y 0..1: stred je o 1 dlazdicu vyssie
  return { type = "circle", radius = storage.radius, offset = { 0, 1 } }
end

local function create()
  local id, err = forceField.create({
    shape = shape(), team = settings.team or "friendly", power = settings.power or "grid",
    charge = storage.fieldCharge or cfg.capacity * cfg.initial_fraction,
    capacity = cfg.capacity, enabled = wantEnabled()
  })
  -- update to skusa znova 2x/s, do logu iba pri zmene dovodu
  if id == nil and err ~= create_error then sb2_machine.log("field not created: " .. tostring(err), "warn") end
  field, create_error = id, err
end

local function status()
  if field == nil then return nil end
  return forceField.status(field)
end

local function setRadius(radius)
  local previous = storage.radius
  storage.radius = sb2_field_view.clampRadius(cfg, radius)
  create_error = nil
  if field == nil then
    create()
    return
  end
  local ok, err = forceField.configure(field, { shape = shape() })
  if not ok then
    storage.radius, create_error = previous, err
  end
end

local function sync()
  if field == nil then return end
  local want = wantEnabled()
  local s = status()
  if s.enabled ~= want then
    forceField.setEnabled(field, want)
    s = status()
  end
  storage.fieldCharge = s.charge
  object.setOutputNodeLevel(0, s.state == "online")
  animator.setAnimationState("flow", s.state == "online" and "open" or "closed")
end

local function model()
  local title = "field.title"
  if not online then return { ok = false, title = title, lines = { { key = off_key, color = "orange" } } } end
  local lines = sb2_field_view.lines(status(), storage.radius, wired())
  if create_error ~= nil then
    lines[#lines + 1] = { key = "field.line.error", args = { tostring(create_error) }, color = "red" }
  end
  local buttons = {
    { id = "smaller", key = "field.button.smaller" },
    { id = "larger", key = "field.button.larger" }
  }
  if not wired() then
    buttons[3] = { id = "toggle", key = storage.enabled and "machine.button.off" or "machine.button.on" }
  end
  return { ok = true, title = title, lines = lines, buttons = buttons }
end

local function action(id)
  if not online then return end
  if id == "smaller" then setRadius(storage.radius - cfg.radius_step)
  elseif id == "larger" then setRadius(storage.radius + cfg.radius_step)
  elseif id == "toggle" and not wired() then
    storage.enabled = not storage.enabled
    sync()
  end
end

function init()
  sb2_fu_check.assertPresent() -- tvrda zavislost na FU
  object.setInteractive(true)
  cfg = sb2_field_view.prepare(sb2_config.load(sb2_field_view.CONFIG_PATH))
  settings = config.getParameter("sb2_fieldSettings", {})
  if storage.enabled == nil then storage.enabled = true end
  storage.radius = sb2_field_view.clampRadius(cfg, storage.radius or cfg.radius_default)
  local has_api = type(forceField) == "table" and type(forceField.available) == "function"
  online, off_key = sb2_field_view.featureStatus(has_api, has_api and forceField.available() or false)
  sb2_machine.serve(model, action)
  if not online then
    sb2_machine.log("field generator inactive: " .. off_key, "warn")
    return
  end
  if (settings.power or "grid") == "grid" and type(powerGrid) == "table" and powerGrid.available() then
    -- iba pociatocny odhad odberu; pole si potom samo pyta presne hodnoty
    powerGrid.register({ type = "input", requiredPower = config.getParameter("isn_requiredPower") })
  end
  create()
end

function update(dt)
  if not online then return end
  -- po chybe (limit poli, prekryv) skusaj znova: druhy generator mohol medzitym zmiznut
  if field == nil then create() end
  sync()
end

function sb2_fieldEvent(event)
  sb2_machine.log("field " .. tostring(event.type) .. " (" .. tostring(event.reason) .. ")")
end

function uninit()
  local s = online and status() or nil
  if s ~= nil then storage.fieldCharge = s.charge end
end
