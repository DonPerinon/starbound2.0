-- mod/tests/sb2_terraform_test.lua – terraforming T0: vector, ladders, day, estimate, world reading, view
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local tf = require("sb2_terraform")
local tfw = require("sb2_terraform_world")
local view = require("sb2_terraform_view")
local i18n = require("sb2_i18n")

local rules = SB2_TEST_CONFIGS[tf.RULES_PATH]
local effects = SB2_TEST_CONFIGS[tf.EFFECTS_PATH]
t.check(tf.validate(rules, effects), "shipped configs validate")
t.check(#effects.uncovered_effects == 0, "every biome effect of FU/vanilla has a rule")

local function reading(list, airless, biome, extra)
  local r = { terrestrial = true, world_type = biome, biome = biome, effects = list, airless = airless,
    cave_liquids = {}, size_name = "medium", threat = 4, gravity = 80, planet_name = "Test" }
  for k, v in pairs(extra or {}) do r[k] = v end
  return r
end

-- vector
local moon = tf.assess(reading({ "ffbiomeheat2", "biomeairless" }, true, "moon_volcanic"), rules, effects)
t.check(moon.vector.atm == 0 and moon.vector.temp == 2 and moon.vector.haz == 0, "moon_volcanic vector")
t.check(moon.vector.hyd == 0 and moon.vector.bio == 0 and not moon.biome_estimated, "biome defaults applied")
local mixed = tf.assess(reading({ "ffbiomecold1", "ffbiomecold3", "biomepoison1", "radioactiveweathernew2" }, false,
  "nowhere"), rules, effects)
t.check(mixed.vector.temp == -3 and mixed.vector.haz == 60, "worst effect per axis wins")
t.check(mixed.biome_estimated and mixed.vector.hyd == 30, "unknown biome is flagged as a guess")
local unknown = tf.assess(reading({ "sb2_new_fu_effect" }, false, "garden"), rules, effects)
t.check(not unknown.projects[1].available and unknown.projects[1].reason == "tf.blocked.unknownEffect",
  "unknown effect blocks stabilisation")
t.check(unknown.projects[2] ~= nil and unknown.projects[2].available, "conversion stays available")
local mad = tf.assess(reading({ "insanitynew" }, false, "atropus"), rules, effects)
t.check(mad.projects[1].reason == "tf.blocked.untouchable", "untouchable effect blocks stabilisation only")
local garden = tf.assess(reading({}, false, "garden"), rules, effects)
t.check(garden.projects[1].reason == "tf.blocked.alreadyHabitable", "habitable planet needs no stabilisation")
for i = 2, #garden.projects do
  t.check(garden.projects[i].target.habitable, "only habitable targets: " .. garden.projects[i].target.biome)
end
t.check(tf.assess({ terrestrial = false }, rules, effects).refusal == "tf.refusal.notPlanet", "ship is refused")
t.check(tf.assess(reading({}, false, "x", { world_type = "asteroids" }), rules, effects).refusal == "tf.refusal.type",
  "excluded type refused")

-- ladders
t.check(tf.stage("heat", 2.5, rules) == "ffbiomeheat3", "heat 2.5 is stage 3")
t.check(tf.stage("heat", 2.4, rules) == "ffbiomeheat2", "heat 2.4 is stage 2")
t.check(tf.stage("heat", 0.4, rules) == nil, "heat below 0.5 is gone")
t.check(tf.stage("cold", -1.5, rules) == "ffbiomecold2", "cold side uses magnitude")
t.check(tf.stage("cold0", -0.6, rules) == "ffbiomecold0", "cold0 never upgrades to cold1")

-- gates
local ok, gate = tf.gateOpen("hydro", { atm = 100, temp = 2.4, haz = 0, hyd = 0, bio = 0 }, rules)
t.check(not ok and gate.axis == "temp", "hydro gate closed by heat")

-- day computation
local function day(start, goals, procs, size)
  return tf.computeDay({ vector = start, start = start, goals = goals }, { size = size, processes = procs }, rules)
end
local goals = rules.goals.stabilize
local start = { atm = 100, temp = 2.0, haz = 0, hyd = 0, bio = 0 }
local after, res = day(start, goals, { thermal = { count = 1, power = 0.8, input = 1 } }, "medium")
t.approx(after.temp, 2.0 - 0.2 * 0.8, 1e-9, "f = min(power, input) scales the delta")
t.check(res[1].reason == "power", "reason names the limiting side")
after = day(start, goals, { thermal = { count = 1, power = 1, input = 0.5 } }, "tiny")
t.approx(after.temp, 2.0 - 0.2 * 0.5 * 1.3, 1e-9, "input fraction and size multiplier")
t.approx(tf.stackFactor(1, rules), 1, 1e-9, "one processor")
t.approx(tf.stackFactor(3, rules), 2.2, 1e-9, "three processors with falloff")
t.approx(tf.stackFactor(9, rules), 2.2, 1e-9, "fourth processor adds nothing")
local near_start = { atm = 100, temp = 2.0, haz = 0, hyd = 0, bio = 0 }
local near_vec = { atm = 100, temp = 0.75, haz = 0, hyd = 0, bio = 0 }
after = tf.computeDay({ vector = near_vec, start = near_start, goals = goals },
  { size = "medium", processes = { thermal = { count = 1 } } }, rules)
t.approx(after.temp, 0.75 - 0.2 * 0.7, 1e-9, "last 20 % is slower")
near_vec.temp = 0.55
after = tf.computeDay({ vector = near_vec, start = near_start, goals = goals },
  { size = "medium", processes = { thermal = { count = 1 } } }, rules)
t.approx(after.temp, 0.5, 1e-9, "never overshoots the goal")
local cold = { atm = 100, temp = -2.0, haz = 0, hyd = 0, bio = 0 }
after = day(cold, goals, { thermal = { count = 1 } }, "medium")
t.check(after.temp > -2.0, "cold planet warms up")
after, res = day({ atm = 0, temp = 2.0, haz = 0, hyd = 0, bio = 0 }, goals, { thermal = { count = 1 } }, "medium")
t.check(after.temp == 2.0 and res[1].reason == "gate", "closed gate: nothing moves")

-- estimate
local e = tf.estimate(moon, goals, "medium", 1, rules)
t.check(not e.blocked and e.days >= 14 and e.days <= 18, "moon_volcanic about 15 days (got " .. e.days .. ")")
t.check(e.total_days == e.days + rules.stabilization_days, "settling days added")
t.check(#e.processes == 2, "atmosphere and thermal processors")
t.check(e.processes[1].id == "atmo" and e.processes[1].first_day == 1, "atmosphere first")
t.check(e.processes[2].id == "thermal" and e.processes[2].first_day > 1, "thermal waits for the gate")
t.check(e.peak_watts == 50 + 600 + 800, "peak power with the core")
t.check(e.totals[1].item == "fu_oxygen" and e.totals[1].count == 40 * e.processes[1].days, "input totals")
local again = tf.estimate(moon, goals, "medium", 1, rules)
t.check(again.days == e.days and again.totals[3].count == e.totals[3].count, "deterministic")
local two = tf.estimate(moon, goals, "medium", 2, rules)
t.check(two.days < e.days and two.peak_watts > e.peak_watts, "more processors: faster, more power")
t.check(tf.estimate(moon, goals, "mammoth", 1, rules).days > e.days, "bigger planet takes longer")
local convert = garden.projects[2]
local c = tf.estimate(tf.assess(reading({ "ffbiomecold3", "biomeairless" }, true, "icewaste"), rules, effects),
  convert.goals, "medium", 1, rules)
t.check(not c.blocked and c.days > e.days, "conversion of a dead ice world finishes (" .. c.days .. " days)")
local inputs = tf.inputsFor(rules.processors[3], { vector = { temp = -2 }, families = {} })
t.check(inputs[1].item == "solidfuel", "cold planet burns fuel")
inputs = tf.inputsFor(rules.processors[2], { vector = {},
  families = { radiation = { axis = "haz", value = 60 }, poison = { axis = "haz", value = 30 } } })
t.check(inputs[1].item == "lead", "scrubber filter follows the worst family")

-- world reading
local coord = tfw.coordinate("CelestialWorld:12:-3:45:2:1")
t.check(coord.location[2] == -3 and coord.planet == 2 and coord.satellite == 1, "moon coordinate")
t.check(tfw.coordinate("CelestialWorld:1:2:3:4").satellite == 0, "planet coordinate")
t.check(tfw.coordinate("ClientShipWorld:abc") == nil, "ship has no coordinate")

local params = { primaryBiome = "moon_volcanic", sizeName = "small", airless = true,
  environmentStatusEffects = { "ffbiomeheat2", "biomeairless" },
  surfaceLayer = { primaryRegion = { oceanLiquid = 2, caveLiquid = 0 } },
  coreLayer = { primaryRegion = { caveLiquid = 2 } } }
local function api(live, kind)
  return { position = { 0, 0 },
    world = { id = function() return "CelestialWorld:1:2:3:4" end, type = function() return kind or "moon" end,
      terrestrial = function() return true end, size = function() return { 3000, 2000 } end,
      gravity = function() return 70 end, threatLevel = function() return 5 end,
      breathable = function() return false end, environmentStatusEffects = function() return live end },
    celestial = { visitableParameters = function() return params end, planetName = function() return "Kepler II" end } }
end
local r = tfw.read(api({ "biomeairless", "ffbiomeheat2" }))
t.check(r.terrestrial and r.biome == "moon_volcanic" and not r.navigation_outdated, "same effects in any order")
t.check(r.airless and r.surface_liquid == 2 and r.cave_liquids[1] == 2 and r.size_name == "small", "reading fields")
r = tfw.read(api({}, "eden"))
t.check(r.navigation_outdated and r.biome == "eden" and #r.effects == 0, "terraformed world: live values win")
local bare = api({ "biomecold" })
bare.celestial = nil
r = tfw.read(bare)
t.check(r.terrestrial and r.biome == "moon" and r.effects[1] == "biomecold", "works without celestial")
local broken = api(nil)
broken.world.environmentStatusEffects = nil
broken.celestial = nil
t.check(tfw.read(broken).unreadable == true, "no effect source is reported, not guessed")
local ship = { world = { type = function() return "unknown" end, terrestrial = function() return false end,
  id = function() return "ClientShipWorld:ab" end }, position = { 0, 0 } }
t.check(tfw.read(ship).terrestrial == false, "ship world is not terrestrial")

-- view: every language renders without missing keys
local names = { item = function(n) return n end, price = function(n) if n == "liquidwater" then return nil end return 10 end,
  liquid = function() return "water" end, effect = function(n) return n end, planetType = function(n) return n end }
local readings = {
  reading({ "ffbiomeheat2", "biomeairless" }, true, "moon_volcanic", { surface_liquid = 1, cave_liquids = { 2 } }),
  reading({ "ffbiomecold3", "biomepoison2" }, false, "nowhere", { navigation_outdated = true, size_name = "huge" }),
  reading({ "insanitynew" }, false, "atropus"), reading({}, false, "garden"), reading({ "zzz" }, false, "garden"),
  { terrestrial = false, world_type = "unknown", effects = {}, cave_liquids = {} },
}
local real_t = i18n.t
for _, lang in ipairs({ "en", "sk", "cs" }) do
  i18n.load(lang)
  local missing = {}
  local function T(key, ...)
    local text = real_t(key, ...)
    if text == key then missing[#missing + 1] = key end
    return text
  end
  local lines = 0
  for _, rd in ipairs(readings) do
    local a = tf.assess(rd, rules, effects)
    for p = 1, math.max(1, math.min(2, #a.projects)) do
      local v = view.render({ reading = rd, assessment = a, project = p, count = 1, rules = rules,
        effects = effects, T = T, names = names, width = 56 })
      lines = lines + #v.lines
    end
  end
  for _, key in ipairs({ "tf.size.tiny", "tf.size.mammoth", "tf.time.blocked", "tf.processors.none",
    "tf.ladder.gone", "tf.ladder.goneUp", "tf.effect.biomeairless", "tf.effect.fu_nooxygen" }) do
    T(key, "a", "b")
  end
  t.check(#missing == 0, lang .. ": no missing keys " .. table.concat(missing, " "))
  t.check(lines > 60, lang .. ": report has content")
end

t.check(view.number(2.0) == "2" and view.number(-1.5) == "-1.5", "number format")
t.check(view.group(1234567, " ") == "1 234 567" and view.group(999, " ") == "999", "thousands")
local wrapped = view.wrap("aaaa bbbb cccc dddd", 11)
t.check(#wrapped == 2 and wrapped[2] == "  cccc dddd", "word wrap with indent")

t.finish()
