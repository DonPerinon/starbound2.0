-- mod/tests/sb2_fluid_field_test.lua – kvapalinove objekty a generator pola: mapa itemov, prijem portu,
-- limit vypuste, riadky panelov vo vsetkych jazykoch, a serverove skripty so stubom enginu.
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local config = require("sb2_config")
local i18n = require("sb2_i18n")
local fv = require("sb2_fluid_view")
local field = require("sb2_field_view")
unpack = unpack or table.unpack

local view = fv.prepare(config.load(fv.CONFIG_PATH))
local fcfg = field.prepare(config.load(field.CONFIG_PATH))

-- 1) mapovanie
t.check(view.items.liquidwater == "water" and view.items.liquidoil == "tarliquid"
  and view.items.liquidhealing == "healingliquid" and view.items.unrefinedliquidmechfuel == nil, "item to fluid map")
t.check(view.item_of.water == "liquidwater" and view.blocked.fu_hydrogen == true, "reverse map and blocked gases")
t.expectError(function() fv.prepare({ schema_version = 2 }) end, "schema_version", "unknown schema rejected")
t.expectError(function()
  fv.prepare({ schema_version = 1, items = { a = "water", b = "water" }, port = { units_per_second = 1 },
    outlet = { units_per_second = 1, max_level = 1 } })
end, "two items map", "ambiguous reverse mapping rejected")

t.check(select(2, fv.featureStatus(false, false)) == "fluid.off.no_engine"
  and select(2, fv.featureStatus(true, false)) == "fluid.off.disabled" and fv.featureStatus(true, true) == true,
  "fluid feature detection")
t.check(select(2, field.featureStatus(false, false)) == "field.off.no_engine" and field.featureStatus(true, true) == true,
  "field feature detection")

-- 2) prijem portu: nevhodny slot neblokuje dalsi, cele kusy, strop podla miesta a prietoku
local slots = { { name = "dirtmaterial", count = 5 }, { name = "liquidlava", count = 50 }, { name = "liquidwater", count = 50 } }
local function onlyWater(fluid) if fluid == "water" then return true end return false, "fluid_mismatch" end
local take = fv.intake(view, slots, 3, onlyWater, {}, 1000, 6.7)
t.check(take.slot == 3 and take.fluid == "water" and take.count == 6, "matching fluid is taken from a later slot")
t.check(fv.intake(view, slots, 3, onlyWater, {}, 2.4, 40).count == 3, "intake limited by free room")
local none, why = fv.intake(view, slots, 3, onlyWater, { water = 0.5 }, 1000, 40)
t.check(none == nil and why.reason == "not_liquid", "buffered fluid is not refilled, first refusal reported")
none, why = fv.intake(view, { nil, { name = "liquidlava", count = 1 } }, 3, onlyWater, {}, 1000, 40)
t.check(none == nil and why.reason == "fluid_mismatch" and why.fluid == "lava", "mismatch reason with fluid")

-- 3) vypust
local function release(s)
  local base = { open = true, fluid = "water", liquid_id = 1, budget = 2 }
  for k, v in pairs(s) do base[k] = v end
  return fv.release(view, base)
end
t.check(release({}) == 1.0, "empty tile gets at most one full level")
t.approx(release({ tile = { 1, 0.75 } }), 0.25, 1e-9, "only up to max level")
t.check(select(2, release({ tile = { 1, 1.0 } })) == "tile_full", "full tile waits")
t.check(select(2, release({ tile = { 2, 0.5 } })) == "occupied", "other liquid is not overwritten")
t.check(select(2, release({ protected = true })) == "protected", "protected area")
t.check(select(2, release({ open = false })) == "closed", "closed")
t.check(select(2, release({ fluid = "fu_hydrogen" })) == "no_release", "FU gas is never released")
t.check(select(2, fv.release(view, { open = true, fluid = "water", budget = 1 })) == "no_release", "unknown liquid id")
local budget, total = 0, 0
for _ = 1, 60 do
  budget = fv.refill(budget, view.outlet.units_per_second, 1 / 6)
  local amount = release({ budget = budget })
  budget, total = budget - amount, total + amount
end
t.check(total <= view.outlet.units_per_second * 10 + 1e-6 and total > 18, "outlet rate cap over 10 s: " .. total)
t.check(fv.refill(0, 2, 100) == 2, "no burst after a long pause")

-- 4) polomer
t.check(field.clampRadius(fcfg, 100) == fcfg.radius_max and field.clampRadius(fcfg, 1) == fcfg.radius_min
  and field.clampRadius(fcfg, nil) == fcfg.radius_default, "radius clamp")

-- 5) riadky panelov vo vsetkych jazykoch
local info = { network = { 1, 1 }, state = "ok", fluid = "water", content = 412.5, volume = 1040, pressure = 0.397,
  inRate = 18, outRate = 2, rate = 20, pipes = 3, tanks = 1, ports = 2,
  conflicts = { { fluid = "water", other = "lava" } } }
local status = { state = "collapsed", reason = "overload", cooldown = 12, charge = 100, capacity = 20000,
  fraction = 0.005, idleWatts = 58, drainWatts = 0, hits = 4, effectivePower = "grid", powered = false }
local function itemName(n) return "<" .. n .. ">" end
for _, lang in ipairs({ "en", "sk", "cs" }) do
  i18n.load(lang)
  local lines = fv.networkLines(view, info)
  lines[#lines + 1] = fv.refusalLine(view, { reason = "fluid_mismatch", fluid = "lava", networkFluid = "water" })
  for _, reason in ipairs({ "not_liquid", "full", "no_storage", "throughput", "pending", "isolated", "over_limit",
    "not_registered", "no_fluid", "empty", "fluid_mismatch" }) do
    lines[#lines + 1] = fv.refusalLine(view, { reason = reason })
  end
  for _, reason in ipairs({ "empty", "no_release", "protected", "occupied", "tile_full" }) do
    lines[#lines + 1] = { key = "fluid.outlet." .. reason }
  end
  for _, state in ipairs({ "ok", "empty", "full", "partial", "connected", "pending", "isolated", "over_limit" }) do
    lines[#lines + 1] = { key = "fluid.line.state", args = { { t = "fluid.state." .. state } } }
  end
  for _, l in ipairs(field.lines(status, 12, true)) do lines[#lines + 1] = l end
  for _, reason in ipairs({ "power", "depleted", "overload" }) do
    lines[#lines + 1] = { key = "field.reason." .. reason, args = { "3" } }
  end
  local out = table.concat(fv.render(lines, i18n.t, itemName), "\n")
  t.check(not out:find("fluid%.%a") and not out:find("field%.%a") and out:find("<liquidwater>", 1, true) ~= nil
    and out:find("40%", 1, true) ~= nil, lang .. " panel lines render")
end
t.check(fv.networkLines(view, nil)[1].key == "fluid.line.notNode", "no node")
t.check(fv.networkLines(view, { state = "isolated" })[1].key == "fluid.line.state", "isolated node")

-- 6) serverove skripty so stubom enginu
sb2_fu_check = require("sb2_fu_check")
sb2_fu_check.assertPresent = function() return true end
sb2_machine = require("sb2_machine")
sb2_fluid_object = require("sb2_fluid_object")
local real_require = require
require = function(name)
  if name:sub(1, 9) == "/scripts/" then return real_require(name:sub(10, -5)) end
  return real_require(name)
end
_G.sb2_util, _G.sb2_config, _G.sb2_fluid_view, _G.sb2_field_view = real_require("sb2_util"), config, fv, field

local handlers, slot, pushed, spawned
storage = {}
sb = { logInfo = function() end, logWarn = function() end, logError = function() end }
message = { setHandler = function(name, fn) handlers[name] = fn end }
entity = { id = function() return 7 end, position = function() return { 10, 20 } end }
object = { setInteractive = function() end, isInputNodeConnected = function() return false end,
  getInputNodeLevel = function() return false end, setOutputNodeLevel = function() end }
animator = { setAnimationState = function() end }
root = { liquidConfig = function(n) return { config = { liquidId = n == "water" and 1 or 2 } } end }
world = {
  containerItems = function() return { slot } end,
  containerSize = function() return 4 end,
  containerConsumeAt = function(_, _, n) slot.count = slot.count - n; return true end,
  spawnItem = function(item, _, n) spawned = { item, n } end,
  isTileProtected = function() return false end,
  liquidAt = function() return nil end,
  spawnLiquid = function(_, id, q) spawned = (spawned or 0) + q; return true end
}

-- port bez enginu: panel povie preco, nic nepada
handlers, slot = {}, { name = "liquidwater", count = 10 }
fluidGrid = nil
dofile("mod/objects/sb2_fluid/sb2_pipe_port.lua")
init(); update(0.2)
local reply = handlers["sb2_machine.get"]()
t.check(reply.ok == false and reply.lines[1].key == "fluid.off.no_engine" and slot.count == 10,
  "port on an upstream engine stays a plain container")

-- port so sietou: zlomkovy prietok nic nestrati, rozbitie vrati cele kusy
handlers, slot, pushed, storage = {}, { name = "liquidwater", count = 10 }, 0, {}
fluidGrid = {
  available = function() return true end,
  push = function(_, a) local n = math.min(a, 2.5); pushed = pushed + n; return n end,
  canPush = function() return true end,
  lastRefusal = function() return nil end,
  networkInfo = function() return { network = { 0, 0 }, volume = 1000, content = 0, state = "ok" } end
}
init(); update(0.2)
t.approx(10 - slot.count, pushed + (storage.buffer.water or 0), 1e-9, "items = pushed + buffered")
spawned = nil
die()
t.check(spawned ~= nil and spawned[1] == "liquidwater" and spawned[2] == math.floor(10 - slot.count - pushed),
  "broken port returns whole buffered units")

-- vypust: po polozeni zatvorena, po otvoreni dodrzi limit
handlers, storage, spawned = {}, {}, nil
fluidGrid.networkInfo = function() return { network = { 0, 0 }, fluid = "water", state = "ok" } end
fluidGrid.pull = function(a) return a, "water" end
dofile("mod/objects/sb2_fluid/sb2_pipe_outlet.lua")
init(); update(0.2)
t.check(spawned == nil, "outlet is closed after placing")
handlers["sb2_machine.action"](nil, false, "toggle")
for _ = 1, 30 do update(1 / 6) end
t.check(spawned ~= nil and spawned <= view.outlet.units_per_second * 5 + 1.5, "outlet pours at the capped rate")

-- generator bez enginu a so stubom: nabitie sa uklada
handlers, storage = {}, {}
forceField = nil
config_values = { isn_requiredPower = 60 }
local config_module = sb2_config
_G.config = { getParameter = function(k, d) return config_values[k] or d end }
dofile("mod/objects/sb2_field/sb2_field_generator.lua")
init(); update(0.5); uninit()
t.check(handlers["sb2_machine.get"]().lines[1].key == "field.off.no_engine", "generator on an upstream engine")

local made
handlers, storage = {}, {}
forceField = {
  available = function() return true end,
  create = function(s) made = s; return 1 end,
  status = function() return { state = "online", enabled = made.enabled, charge = made.charge, capacity = 20000,
    effectivePower = "grid", powered = true, reason = "none" } end,
  setEnabled = function(_, e) made.enabled = e; return true end,
  configure = function(_, s) made.shape = s.shape; return true end
}
powerGrid = { available = function() return true end, register = function() return true end }
init(); update(0.5)
t.check(made.shape.radius == 12 and made.charge == 10000 and storage.fieldCharge == 10000, "field created and charge saved")
handlers["sb2_machine.action"](nil, false, "larger")
t.check(made.shape.radius == 14 and storage.radius == 14, "radius button")
handlers["sb2_machine.action"](nil, false, "toggle")
t.check(made.enabled == false and storage.enabled == false, "toggle button")
require = real_require
t.finish()
