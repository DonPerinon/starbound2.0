-- mod/scripts/sb2_terraform.lua
-- Pure terraforming rules (docs/terraforming.md 5, 6): planet vector from FU status effects, project
-- goals, the terraforming day (gates, power/input fractions, size, stacking) and the survey estimate.
-- No engine API: the caller passes the reading of the world and the two configs.
-- Used by: objects/sb2_terraform/sb2_tf_scanner_pane.lua (via sb2_terraform_view), later the T1 core
-- Performance: cold path (panel open / day close); deterministic, no randomness
-- Lua 5.1 only.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_util = sb2_load("sb2_util")

local sb2_terraform = {}

sb2_terraform.RULES_PATH = "/configs/sb2_terraform.config"
sb2_terraform.EFFECTS_PATH = "/configs/sb2_terraform_effects.config"

local EPS = 1e-9

local function need(condition, message)
  sb2_util.require(condition, "sb2_terraform config: " .. message)
end

-- Public API (stable)
-- Fails loudly on a config that would make the estimate wrong.
function sb2_terraform.validate(rules, effects)
  need(rules.schema_version == 1, "unknown schema_version in sb2_terraform.config")
  need(effects.schema_version == 1, "unknown schema_version in sb2_terraform_effects.config")
  need(type(rules.day_seconds) == "number" and rules.day_seconds > 0, "day_seconds")
  need(type(effects.effects) == "table", "effects table missing")
  for name, rule in pairs(effects.effects) do
    need(rule.untouchable or rules.axes[rule.axis] ~= nil, "effect " .. name .. " has no axis")
  end
  for family, steps in pairs(rules.ladders) do
    for i = 1, #steps do
      need(effects.effects[steps[i][2]] ~= nil, "ladder " .. family .. " uses unknown effect " .. tostring(steps[i][2]))
    end
  end
  for i = 1, #rules.processors do
    local p = rules.processors[i]
    need(rules.axes[p.axis] ~= nil, "processor " .. tostring(p.id) .. " has unknown axis")
    need(rules.gates[p.id] ~= nil, "processor " .. tostring(p.id) .. " has no gate list")
    need(type(p.rate) == "number" and p.rate > 0 and type(p.watts) == "number", "processor " .. p.id .. " rate/watts")
  end
  return true
end

local function copy(vector)
  local out = {}
  for k, v in pairs(vector) do out[k] = v end
  return out
end

-- Public API (stable)
-- reading = { airless, effects = {names}, biome = name }
-- returns { vector, families = { [family] = { axis, value, effect } }, unknown = {}, untouchable = {},
--           biome_estimated = bool }
function sb2_terraform.vector(reading, rules, effects)
  local vector = copy(rules.start_vector)
  local out = { vector = vector, families = {}, unknown = {}, untouchable = {} }
  local list = reading.effects or {}
  for i = 1, #list do
    local name = list[i]
    local rule = effects.effects[name]
    if rule == nil then
      out.unknown[#out.unknown + 1] = name
    elseif rule.untouchable then
      out.untouchable[#out.untouchable + 1] = name
    else
      local axis, value = rule.axis, rule.value
      if axis == "atm" then
        vector.atm = math.min(vector.atm, value)
      elseif axis == "temp" then
        if math.abs(value) > math.abs(vector.temp) then vector.temp = value end
      else
        vector[axis] = math.max(vector[axis], value)
      end
      local seen = out.families[rule.family]
      if seen == nil or math.abs(value) > math.abs(seen.value) then
        out.families[rule.family] = { axis = axis, value = value, effect = name }
      end
    end
  end
  if reading.airless then vector.atm = 0 end
  local defaults = rules.biome_defaults[reading.biome or ""]
  out.biome_estimated = defaults == nil
  defaults = defaults or rules.biome_default_unknown
  vector.hyd, vector.bio = defaults.hyd, defaults.bio
  return out
end

local function inGoal(value, goal)
  if goal == nil then return true end
  if goal.min ~= nil and value < goal.min - EPS then return false end
  if goal.max ~= nil and value > goal.max + EPS then return false end
  return true
end

local function bound(value, goal)
  if goal.min ~= nil and value < goal.min then return goal.min end
  if goal.max ~= nil and value > goal.max then return goal.max end
  return value
end

-- Public API (stable)
-- Habitability 0..1 = the worst normalised score of the axes the goal asks for, plus that axis.
function sb2_terraform.habitability(vector, goals, rules)
  local worst, limiting = 1, nil
  for i = 1, #rules.axis_order do
    local axis = rules.axis_order[i]
    local goal = goals[axis]
    if goal ~= nil and not inGoal(vector[axis], goal) then
      local value, limits = vector[axis], rules.axes[axis]
      local target = bound(value, goal)
      local worst_value = value < target and limits.min or limits.max
      local score = 1 - math.abs(value - target) / math.abs(worst_value - target)
      score = math.max(0, math.min(1, score))
      if score < worst then worst, limiting = score, axis end
    end
  end
  return worst, limiting
end

-- Public API (stable)
-- Effect a ladder family shows at `value` (nil = hazard gone) and the threshold below which it eases.
function sb2_terraform.stage(family, value, rules)
  local steps = rules.ladders[family]
  if steps == nil then return nil, nil end
  local magnitude = math.abs(value)
  for i = 1, #steps do
    if magnitude >= steps[i][1] - EPS then
      return steps[i][2], steps[i][1]
    end
  end
  return nil, nil
end

-- Public API (stable)
-- Gate of one processor: true, or false + the failed condition.
function sb2_terraform.gateOpen(processor_id, vector, rules)
  local gates = rules.gates[processor_id]
  for i = 1, #gates do
    local g, value = gates[i], vector[gates[i].axis]
    if (g.min ~= nil and value < g.min - EPS) or (g.max ~= nil and value > g.max + EPS)
      or (g.abs_max ~= nil and math.abs(value) > g.abs_max + EPS) then
      return false, { axis = g.axis, min = g.min, max = g.max, abs_max = g.abs_max, value = value }
    end
  end
  return true
end

-- Public API (stable)
-- Output multiplier of `count` identical processors (1; 0.7; 0.5; then nothing).
function sb2_terraform.stackFactor(count, rules)
  local total = 0
  for i = 1, math.min(count, #rules.stack_falloff) do total = total + rules.stack_falloff[i] end
  return total
end

-- Public API (stable)
-- One terraforming day, design 6.4. Pure and deterministic.
-- state = { vector, start, goals }; input = { size = name, processes = { [id] = { count, power = 0..1,
-- input = 0..1 } } }. A processor whose goal is met or whose gate is closed stays idle.
-- returns new vector, list of { id, axis, f, delta, reason, gate } in processor order
function sb2_terraform.computeDay(state, input, rules)
  local before, after, results = state.vector, copy(state.vector), {}
  local size = rules.size_mult[input.size or ""] or 1
  for i = 1, #rules.processors do
    local p = rules.processors[i]
    local proc, goal = input.processes[p.id], state.goals[p.axis]
    if proc ~= nil and goal ~= nil and not inGoal(before[p.axis], goal) then
      local r = { id = p.id, axis = p.axis, f = 0, delta = 0 }
      local open, gate = sb2_terraform.gateOpen(p.id, before, rules)
      if not open then
        r.reason, r.gate = "gate", gate
      else
        local power = math.max(0, math.min(1, proc.power or 1))
        local supply = math.max(0, math.min(1, proc.input or 1))
        r.f = math.min(power, supply)
        if r.f < 1 then r.reason = power <= supply and "power" or "input" end
        local value = before[p.axis]
        local target = bound(value, goal)
        local remaining = math.abs(target - value)
        local initial = math.abs(target - state.start[p.axis])
        local step = p.rate * r.f * size * sb2_terraform.stackFactor(proc.count or 1, rules)
        if remaining <= rules.near_target.fraction * initial + EPS then step = step * rules.near_target.mult end
        step = math.min(step, remaining)
        r.delta = target > value and step or -step
        after[p.axis] = value + r.delta
      end
      results[#results + 1] = r
    end
  end
  return after, results
end

-- Public API (stable)
-- Inputs of one processor per day for this planet (scrubber by hazard family, thermal by sign).
function sb2_terraform.inputsFor(processor, assessment)
  if processor.inputs_hot ~= nil then
    return assessment.vector.temp >= 0 and processor.inputs_hot or processor.inputs_cold
  end
  if processor.inputs_by_family ~= nil then
    local best, best_value = nil, -1
    local families = {}
    for family in pairs(assessment.families) do families[#families + 1] = family end
    table.sort(families)
    for i = 1, #families do
      local f = assessment.families[families[i]]
      if f.axis == processor.axis and f.value > best_value and processor.inputs_by_family[families[i]] ~= nil then
        best, best_value = processor.inputs_by_family[families[i]], f.value
      end
    end
    if best ~= nil then return best end
  end
  return processor.inputs
end

-- Public API (stable)
-- Simulates the project at full power and full supply.
-- returns { days, stabilization_days, total_days, hours, blocked (axis or nil), final,
--           processes = { {id, axis, days, first_day, watts, inputs} }, totals = { {item, count} }, peak_watts }
function sb2_terraform.estimate(assessment, goals, size, count, rules)
  count = math.max(1, math.min(count or 1, rules.max_processors_per_type))
  local state = { vector = copy(assessment.vector), start = copy(assessment.vector), goals = goals }
  local input = { size = size, processes = {} }
  for i = 1, #rules.processors do
    input.processes[rules.processors[i].id] = { count = count, power = 1, input = 1 }
  end
  local days, used, peak, blocked = 0, {}, 0, nil
  local function done()
    for i = 1, #rules.axis_order do
      local axis = rules.axis_order[i]
      if not inGoal(state.vector[axis], goals[axis]) then return false, axis end
    end
    return true
  end
  while true do
    local finished, axis = done()
    if finished then break end
    local vector, results = sb2_terraform.computeDay(state, input, rules)
    local watts, moved = rules.core_watts, false
    for i = 1, #results do
      local r = results[i]
      if r.reason ~= "gate" then
        moved = moved or r.delta ~= 0
        used[r.id] = used[r.id] or { days = 0, first_day = days + 1 }
        used[r.id].days = used[r.id].days + 1
        for j = 1, #rules.processors do
          if rules.processors[j].id == r.id then watts = watts + rules.processors[j].watts * count end
        end
      end
    end
    if not moved or days >= rules.max_estimate_days then
      blocked = axis
      break
    end
    if watts > peak then peak = watts end
    state.vector = vector
    days = days + 1
  end

  local processes, totals, order = {}, {}, {}
  for i = 1, #rules.processors do
    local p = rules.processors[i]
    if used[p.id] ~= nil then
      local inputs = {}
      local list = sb2_terraform.inputsFor(p, assessment)
      for j = 1, #list do
        local total = list[j].count * count * used[p.id].days
        inputs[#inputs + 1] = { item = list[j].item, per_day = list[j].count * count }
        if totals[list[j].item] == nil then
          totals[list[j].item] = 0
          order[#order + 1] = list[j].item
        end
        totals[list[j].item] = totals[list[j].item] + total
      end
      processes[#processes + 1] = { id = p.id, axis = p.axis, count = count, days = used[p.id].days,
        first_day = used[p.id].first_day, watts = p.watts * count, inputs = inputs }
    end
  end
  local total_list = {}
  for i = 1, #order do total_list[i] = { item = order[i], count = totals[order[i]] } end
  local total_days = days + rules.stabilization_days
  return { days = days, stabilization_days = rules.stabilization_days, total_days = total_days,
    hours = total_days * rules.day_seconds / 3600, blocked = blocked, final = state.vector,
    processes = processes, totals = total_list, peak_watts = peak, core_watts = rules.core_watts }
end

local function effectNames(reading)
  local out = {}
  local list = reading.effects or {}
  for i = 1, #list do out[i] = list[i] end
  return out
end

-- Public API (stable)
-- Full assessment of a reading (sb2_terraform_world.read):
-- { terraformable, refusal (i18n key), vector, families, unknown, untouchable, biome_estimated,
--   habitability, limiting, projects = { {kind, target, available, reason, reason_arg, goals} } }
function sb2_terraform.assess(reading, rules, effects)
  local out = { terraformable = false, projects = {} }
  if not reading.terrestrial then
    out.refusal = "tf.refusal.notPlanet"
    return out
  end
  for i = 1, #rules.excluded_planet_types do
    if rules.excluded_planet_types[i] == reading.world_type then
      out.refusal = "tf.refusal.type"
      return out
    end
  end
  local v = sb2_terraform.vector(reading, rules, effects)
  out.terraformable = true
  out.vector, out.families, out.unknown, out.untouchable = v.vector, v.families, v.unknown, v.untouchable
  out.biome_estimated = v.biome_estimated
  out.habitability, out.limiting = sb2_terraform.habitability(v.vector, rules.goals.stabilize, rules)

  local stabilize = { kind = "stabilize", goals = rules.goals.stabilize, available = true }
  if #v.unknown > 0 then
    stabilize.available, stabilize.reason, stabilize.reason_arg = false, "tf.blocked.unknownEffect", v.unknown[1]
  elseif #v.untouchable > 0 then
    stabilize.available, stabilize.reason, stabilize.reason_arg = false, "tf.blocked.untouchable", v.untouchable[1]
  elseif #effectNames(reading) == 0 and not reading.airless then
    stabilize.available, stabilize.reason = false, "tf.blocked.alreadyHabitable"
  end
  out.projects[1] = stabilize

  for i = 1, #effects.targets do
    local t = effects.targets[i]
    if t.habitable and t.biome ~= reading.biome then
      out.projects[#out.projects + 1] = { kind = "convert", target = t, available = true,
        goals = rules.target_overrides[t.biome] or rules.goals.convert }
    end
  end
  return out
end

_G["sb2_terraform"] = sb2_terraform
return sb2_terraform
