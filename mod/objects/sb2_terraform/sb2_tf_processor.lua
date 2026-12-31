-- objects/sb2_terraform/sb2_tf_processor.lua
-- Server script of the T1 processors (container objects, docs/terraforming.md 6.1-6.2). It only draws
-- power while the core says its kind is needed and counts the powered seconds; inputs are taken from
-- its slots by the core at day close.
-- Used by: sb2_tf_atmo_processor / sb2_tf_scrubber / sb2_tf_thermal .object
-- Performance: scriptDelta 60 (1/s): one world property read, one power request
-- Lua 5.1 only.
require("/scripts/fupower.lua")
require("/scripts/sb2_util.lua")
require("/scripts/sb2_fu_check.lua")

local ACTIVE = "sb2_tf_active"
local kind, watts = nil, 0

function init()
  sb2_fu_check.assertPresent() -- hard dependency on FU
  kind = config.getParameter("sb2_tfProcessor")
  watts = config.getParameter("isn_requiredPower")
  sb2_util.require(type(kind) == "string" and type(watts) == "number", "sb2_tf_processor: sb2_tfProcessor/isn_requiredPower")
  power.init()
end

local function wanted(active)
  return type(active) == "table" and active.v == 1 and active.run and type(active.on) == "table" and active.on[kind]
    and world.magnitude(entity.position(), active.pos) <= active.radius
end

function update(dt)
  power.update(dt)
  local active = world.getProperty(ACTIVE)
  if not wanted(active) then return end
  if storage.key ~= active.key then storage.key, storage.powered_s = active.key, 0 end
  if power.consume(watts * dt) then storage.powered_s = storage.powered_s + dt end
end

-- called by the core (world.callScriptedEntity)
function sb2_tfReport(key)
  local have = {}
  for _, item in pairs(world.containerItems(entity.id()) or {}) do
    have[item.name] = (have[item.name] or 0) + item.count
  end
  return { powered_s = storage.key == key and storage.powered_s or 0, have = have }
end

-- called by the core at day close
function sb2_tfConsume(items)
  for name, count in pairs(items) do
    if count > 0 and not world.containerConsume(entity.id(), { name = name, count = count }) then -- sb2-compat-ignore (vanilla, FU uses it)
      sb.logWarn("%s", "[SB2_TF] processor could not consume " .. tostring(name) .. " x" .. tostring(count))
    end
  end
end
