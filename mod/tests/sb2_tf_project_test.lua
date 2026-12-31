-- mod/tests/sb2_tf_project_test.lua – terraforming T1: ladders, day close, consumption, revert, events, pane
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
sb = sb or { logError = function() end, logWarn = function() end, logInfo = function() end }
local t = require("sb2_test_harness")
local tf = require("sb2_terraform")
local P = require("sb2_tf_project")
local engine = require("sb2_tf_engine")
local events = require("sb2_tf_events")
local admin = require("sb2_tf_admin")
local view = require("sb2_tf_project_view")
local i18n = require("sb2_i18n")

local rules = SB2_TEST_CONFIGS[tf.RULES_PATH]
local effects = SB2_TEST_CONFIGS[tf.EFFECTS_PATH]
t.check(P.validateConfig(rules), "shipped project config validates")

local function reading(list, airless)
  return { terrestrial = true, world_type = "moon_volcanic", biome = "moon_volcanic", effects = list, airless = airless,
    size_name = "medium", cave_liquids = {} }
end

local function start(list, airless)
  local r = reading(list, airless)
  local state, why = P.start({ v = 1 }, r, { effects = list, airless = airless }, rules, effects,
    { id = "p1", uuid = "u1", name = "Owner" })
  assert(state, why)
  return state
end

local full = { day_seconds = 1800, core_s = 1800 }
local function unit(id, kind, have, powered)
  return { id = id, type = kind, have = have, powered_s = powered or 1800 }
end
local supplies = { fu_oxygen = 100, fu_nitrogen = 100, liquidnitrogenitem = 100, fu_carbon = 100, lead = 100 }
local function close(state, reports, over)
  local input = { reports = reports, day_seconds = 1800, core_s = 1800 }
  for k, v in pairs(over or {}) do input[k] = v end
  return P.closeDay(state, input, rules, effects)
end

-- start and storage
local moon = start({ "ffbiomeheat2", "biomeairless" }, true)
t.check(moon.project.vector.atm == 0 and moon.project.vector.temp == 2, "project vector from hazards")
t.check(P.load(moon).project.status == "active", "state loads back")
t.check(P.load({ v = 9 }) == nil, "unknown schema version fails closed")
t.check(P.load({ v = 1, project = { status = "active" } }) == nil, "damaged project fails closed")
local none, key = P.start(moon, reading({}, false), {}, rules, effects, { id = "p2" })
t.check(none == nil and key == "tf.core.error.running", "one project per planet")
none, key = P.start({ v = 1 }, reading({ "insanitynew" }, false), {}, rules, effects, { id = "p" })
t.check(none == nil and key == "tf.blocked.untouchable", "untouchable effect cannot start")

-- gates: thermal waits for atmosphere
local active = P.activeProcessors(moon, rules)
t.check(active.atmo and not active.thermal and not active.scrubber, "only the atmosphere processor runs on a vacuum moon")

-- consumption
local after, res = close(moon, { unit(1, "atmo", supplies), unit(2, "thermal", supplies) })
t.approx(after.project.vector.atm, 4, 1e-9, "atmosphere rises by the rate")
t.check(res.consume[1].fu_oxygen == 40 and res.consume[1].fu_nitrogen == 40, "one day of inputs consumed")
t.check(res.consume[2] == nil, "closed gate consumes nothing")
t.check(moon.project.vector.atm == 0, "input state is not modified")
after, res = close(moon, { unit(1, "atmo", { fu_oxygen = 20, fu_nitrogen = 100 }) })
t.approx(after.project.vector.atm, 2, 1e-9, "half the oxygen = half a day")
t.check(res.consume[1].fu_oxygen == 20 and res.consume[1].fu_nitrogen == 40, "takes min(have, need)")
t.check(res.day.processes[1].reason == "input" and res.day.processes[1].missing.item == "fu_oxygen", "missing input named")
after, res = close(moon, { unit(1, "atmo", supplies, 900) })
t.approx(after.project.vector.atm, 2, 1e-9, "half power = half a day")
t.check(res.consume[1].fu_oxygen == 20, "unpowered part of the day consumes nothing")
t.check(res.day.processes[1].reason == "power", "power reason")
after = close(moon, { unit(1, "atmo", supplies) }, { core_s = 0 })
t.check(after.project.vector.atm == 0 and after.project.status == "stalled", "core without power: stalled, no regression")
local _, again = close(after, {})
t.check(#again.events == 0, "stalled is reported once")
after = close(moon, { unit(1, "atmo", supplies), unit(2, "atmo", supplies), unit(3, "atmo", supplies) })
t.approx(after.project.vector.atm, 4 * 2.2, 1e-9, "stack falloff")
after, res = close(moon, { unit(1, "atmo", supplies), unit(2, "atmo", supplies), unit(3, "atmo", supplies),
  unit(4, "atmo", supplies) })
t.approx(after.project.vector.atm, 4 * 2.2, 1e-9, "fourth processor adds nothing")
t.check(res.consume[4] == nil, "and consumes nothing")

-- ladder: heat eases stage by stage, never a new family
local state = start({ "ffbiomeheat2" }, false)
local function envAt(temp)
  state.project.vector.temp = temp
  return P.environment(state, rules, effects)
end
t.check(envAt(2.0).effects[1] == "ffbiomeheat2" and envAt(2.0).weather_biome == nil, "unchanged at start")
t.check(envAt(1.6).effects[1] == "ffbiomeheat2", "stage 2 down to 1.5")
t.check(envAt(1.4).effects[1] == "ffbiomeheat1" and envAt(1.4).weather_biome == "barren", "stage 1 and calm weather")
t.check(#envAt(0.4).effects == 0, "gone below 0.5")
local cold = start({ "ffbiomecold0" }, false)
cold.project.vector.temp = -0.55
t.check(P.environment(cold, rules, effects).effects[1] == "ffbiomecold0", "cold0 never becomes cold1")

-- air threshold
local air = start({ "biomeairless" }, true)
air.project.vector.atm = 59
t.check(P.environment(air, rules, effects).airless == true, "59 is still airless")
air.project.vector.atm = 60
local env = P.environment(air, rules, effects)
t.check(env.airless == false and #env.effects == 0, "60 is breathable")

-- whole project: days until completed
local run = start({ "ffbiomeheat2", "biomeairless" }, true)
local applied = run.project.applied
local kinds, days = {}, 0
while run.project.status ~= "completed" and days < 100 do
  local result
  run, result = close(run, { unit(1, "atmo", supplies), unit(2, "thermal", supplies) })
  days = days + 1
  local now = P.environment(run, rules, effects)
  for _, e in ipairs(P.environmentEvents(applied, now, rules, effects)) do kinds[#kinds + 1] = e.kind end
  applied = now
  for _, e in ipairs(result.events) do kinds[#kinds + 1] = e.kind end
end
t.check(run.project.status == "completed" and days > 15 and days < 30, "moon stabilises in a few weeks: " .. days)
t.check(#applied.effects == 0 and applied.airless == false and applied.weather_biome == "barren", "final environment")
local seen = table.concat(kinds, ",")
t.check(seen:find("air") and seen:find("hazard_eased") and seen:find("hazard_gone") and seen:find("habitable")
  and seen:find("completed"), "journal kinds: " .. seen)

-- settling needs a powered core
run.project.status, run.project.stabilized_days = "stabilizing", 0
local waiting = close(run, {}, { core_s = 0 })
t.check(waiting.project.status == "stabilizing" and waiting.project.stabilized_days == 0, "countdown stops without power")

-- event cap
local project = {}
local many = { { kind = "air" }, { kind = "stalled" }, { kind = "stalled" }, { kind = "stalled" }, { kind = "completed" } }
t.check(#P.capEvents(project, 1, many, rules) == 4, "daily cap, completed always passes")

-- external change (FU terraformer)
local changed = P.externalChange(start({ "ffbiomeheat2" }, false), reading({}, false), { effects = {}, airless = false },
  rules, effects)
t.check(changed.project.status == "stabilizing" and #changed.env_original.effects == 0, "recomputed from the live world")

-- engine adapter with a fake world
local function fakeWorld(effects_list, airless)
  local w = { env = { effects = effects_list, airless = airless }, calls = {}, props = {}, flags = {} }
  local original = { effects = effects_list, airless = airless }
  w.environmentParameters = function()
    return { enabled = true, environmentStatusEffects = w.env.effects, airless = w.env.airless }
  end
  w.setEnvironmentStatusEffects = function(l)
    w.calls[#w.calls + 1] = "effects"
    if l[1] == "bad" then return false, "unknown status effect 'bad'" end
    w.env.effects = l
    return true
  end
  w.setAirless = function(a) w.calls[#w.calls + 1] = "airless" w.env.airless = a return true end
  w.setWeatherFromBiome = function() w.calls[#w.calls + 1] = "weather" return true end
  w.resetEnvironment = function()
    w.env = { effects = original.effects, airless = original.airless }
    return true
  end
  w.setCelestialFlag = function(n, v) w.flags[n] = v return true end
  w.getProperty = function(k) return w.props[k] end
  w.setProperty = function(k, v) w.props[k] = v end
  return w
end
local w = fakeWorld({ "ffbiomeheat2" }, true)
local now = engine.apply(w, { effects = { "ffbiomeheat2" }, airless = true }, { effects = { "ffbiomeheat2" }, airless = true })
t.check(#w.calls == 0, "no engine call without a change")
now = engine.apply(w, { effects = { "bad" }, airless = false }, now)
t.check(now.effects[1] == "ffbiomeheat2" and now.airless == false, "a refused change keeps the old value")
w.env = { effects = {}, airless = false }
w.flags.sb2_stabilized = true
w.resetEnvironment = function() return true end -- engine snapshot lost
t.check(engine.revert(w, { effects = { "ffbiomeheat2" }, airless = true }), "revert")
t.check(w.env.effects[1] == "ffbiomeheat2" and w.env.airless == true and w.flags.sb2_stabilized == nil,
  "own env_original restores when the engine snapshot is gone")
t.check(select(2, engine.check({})) == "tf.core.engine.required", "missing engine detected")
t.check(select(2, engine.check({ environmentParameters = function() return { enabled = false } end,
  setEnvironmentStatusEffects = w.setAirless, setAirless = w.setAirless, setWeatherFromBiome = w.setAirless,
  resetEnvironment = w.setAirless, setCelestialFlag = w.setAirless })) == "tf.core.engine.disabled", "disabled detected")

-- /sb2 tf revert without a loaded core
i18n.load("en")
local T = i18n.t
local w2 = fakeWorld({ "ffbiomeheat2" }, true)
w2.objectAt = function() return nil end
t.check(admin.run({ world = w2 }, "status", T) == T("diag.tf.nothing"), "nothing to report")
w2.props.sb2_tf = start({ "ffbiomeheat2" }, false)
w2.env = { effects = {}, airless = false }
t.check(admin.run({ world = w2 }, "day", T) == T("diag.tf.noCore"), "day needs the core")
t.check(admin.run({ world = w2 }, "revert", T) == T("diag.tf.reverted"), "revert works without the core")
t.check(w2.props.sb2_tf.project == nil and w2.props.sb2_tf_active.run == false, "project removed")

-- journal report
local report = { v = 1, kind = "hazard_eased", world_id = "CelestialWorld:1:2:3:4", planet = "Test", from = "A", to = "B" }
t.check(events.check(report), "valid report")
t.check(events.buildDraft(report, 3).t == "terraform.hazard_eased", "draft type")
report.to = nil
t.check(not events.check(report), "missing parameter refused")
local types = require("sb2_event_log").validateTypes(SB2_TEST_CONFIGS["/configs/sb2_event_types.config"])
for kind, fields in pairs(events.KINDS) do
  local def = types.cfg.types["terraform." .. kind]
  local n = 0
  for _ in pairs(def and def.params or {}) do n = n + 1 end
  t.check(n == #fields + 1, "event type registered: " .. kind)
end

-- pane view in all languages
local names = { effect = function(n) return n end, item = function(n) return n end }
local model = { state = start({ "ffbiomeheat2", "biomeairless" }, true), reading = reading({}, true),
  progress = { elapsed = 900, core_s = 900 }, is_owner = true, is_admin = false,
  units = { { id = 1, type = "atmo", powered_s = 450, have = { fu_oxygen = 5 } } } }
for _, lang in ipairs({ "en", "sk", "cs" }) do
  i18n.load(lang)
  local v = view.render({ model = model, rules = rules, effects = effects, T = i18n.t, names = names })
  t.check(#v.lines > 10 and v.buttons.main.id == "pause" and v.buttons.revert and not v.buttons.day, "view " .. lang)
  for i = 1, #v.lines do
    if v.lines[i].text:find("tf%.[%a_]+%.") then t.check(false, "untranslated " .. lang .. ": " .. v.lines[i].text) end
  end
end
model.is_owner = false
local v = view.render({ model = model, rules = rules, effects = effects, T = i18n.t, names = names })
t.check(next(v.buttons) == nil, "strangers get no buttons")
v = view.render({ model = { state = { v = 1 }, reading = reading({ "ffbiomeheat2" }, false) }, rules = rules,
  effects = effects, T = i18n.t, names = names })
t.check(v.buttons.main.id == "start", "start offered")
v = view.render({ model = { error = "tf.core.busy" }, rules = rules, effects = effects, T = i18n.t, names = names })
t.check(#v.lines >= 1 and next(v.buttons) == nil, "busy core")

t.finish()
