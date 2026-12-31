-- mod/scripts/sb2_tf_project.lua
-- Pure rules of a running stabilisation project (docs/terraforming.md T1: 6.2-6.5, 9, 13).
-- State (world property sb2_tf) = { v = 1, project = {...}|nil, env_original = {...}|nil, env_type = string|nil }.
-- env_type = world type on which env_original was captured (older states: the project's planet_type_seen).
-- No engine API: the core object passes processor reports and applies what comes back.
-- Used by: objects/sb2_terraform/sb2_terraform_core.lua, sb2_tf_engine, sb2_tf_project_view, tests
-- Performance: cold path (day close / panel)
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
local sb2_terraform = sb2_load("sb2_terraform")

local sb2_tf_project = {}

sb2_tf_project.VERSION = 1
sb2_tf_project.PROPERTY = "sb2_tf"
sb2_tf_project.ACTIVE_PROPERTY = "sb2_tf_active"

local EPS = 1e-9
local STATUSES = { active = true, paused = true, stalled = true, stabilizing = true, completed = true }

local function copy(value)
  if type(value) ~= "table" then return value end
  local out = {}
  for k, v in pairs(value) do out[k] = copy(v) end
  return out
end
sb2_tf_project.copy = copy

local function inGoal(value, goal)
  if goal == nil then return true end
  if goal.min ~= nil and value < goal.min - EPS then return false end
  if goal.max ~= nil and value > goal.max + EPS then return false end
  return true
end

-- Public API (stable)
function sb2_tf_project.validateConfig(rules)
  local p = rules.project
  sb2_util.require(type(p) == "table", "sb2_terraform config: project section required")
  sb2_util.require(type(p.core_object) == "string" and type(p.processor_objects) == "table",
    "sb2_terraform config: project.core_object / processor_objects")
  sb2_util.require(type(p.holding_radius) == "number" and p.holding_radius > 0, "sb2_terraform config: holding_radius")
  sb2_util.require(type(p.events_per_day) == "number", "sb2_terraform config: events_per_day")
  sb2_util.require(type(p.weather) == "table" and type(p.weather.eased_biome) == "string"
    and type(p.weather.stabilized) == "table", "sb2_terraform config: project.weather")
  for id in pairs(p.processor_objects) do
    local known = false
    for i = 1, #rules.processors do known = known or rules.processors[i].id == id end
    sb2_util.require(known, "sb2_terraform config: processor_objects names unknown processor " .. tostring(id))
  end
  return true
end

-- Public API (stable)
-- Stored world property -> state, or nil + reason. Anything unreadable stays untouched (fail closed).
function sb2_tf_project.load(raw)
  if raw == nil then return { v = sb2_tf_project.VERSION } end
  if type(raw) ~= "table" or raw.v ~= sb2_tf_project.VERSION then
    return nil, "unknown schema version " .. tostring(type(raw) == "table" and raw.v)
  end
  local p = raw.project
  if p ~= nil then
    if type(p) ~= "table" or not STATUSES[p.status] or type(p.vector) ~= "table" or type(p.start) ~= "table"
      or type(p.day_seq) ~= "number" or type(raw.env_original) ~= "table" then
      return nil, "damaged project record"
    end
  end
  return copy(raw)
end

-- Public API (stable)
-- Starts a stabilisation project. env = current environment { effects, airless } (live), original =
-- environment to restore later. Returns the new state, or nil + i18n key + argument.
function sb2_tf_project.start(state, reading, original, rules, effects, opts)
  if state.project ~= nil then return nil, "tf.core.error.running" end
  local a = sb2_terraform.assess(reading, rules, effects)
  if not a.terraformable then return nil, a.refusal end
  local project = a.projects[1]
  if not project.available then return nil, project.reason, project.reason_arg end
  local kept = state.env_original
  if sb2_tf_project.typeChanged(state, reading.world_type) then kept = nil end
  local env = copy(kept or original)
  env.effects = env.effects or {}
  local out = { v = sb2_tf_project.VERSION, env_original = env, env_type = reading.world_type }
  out.project = {
    id = opts.id, kind = "stabilize", status = "active",
    owner_uuid = opts.uuid, owner_name = opts.name,
    start = copy(a.vector), vector = copy(a.vector), day_seq = 1, stabilized_days = 0,
    size = reading.size_name, planet_type_seen = reading.world_type, biome = reading.biome,
    applied = { effects = copy(reading.effects or {}), airless = reading.airless == true },
    habitable_reported = false
  }
  return out
end

-- Public API (stable)
-- Hazard families of the original environment at the project's current axis values.
function sb2_tf_project.families(state, effects)
  local out, p = {}, state.project
  local list = state.env_original.effects or {}
  for i = 1, #list do
    local rule = effects.effects[list[i]]
    if rule and not rule.untouchable then
      local now = math.min(math.abs(rule.value), math.abs(p.vector[rule.axis]))
      if rule.axis == "atm" then now = p.vector.atm end
      local seen = out[rule.family]
      if seen == nil or now > seen.value then out[rule.family] = { axis = rule.axis, value = now, effect = list[i] } end
    end
  end
  return out
end

local function goals(rules) return rules.goals.stabilize end

-- Public API (stable)
function sb2_tf_project.goalsMet(project, rules)
  for axis, goal in pairs(goals(rules)) do
    if not inGoal(project.vector[axis], goal) then return false end
  end
  return true
end

-- Public API (stable)
-- Which processor kinds should run now: { [id] = true }. Closed gate or met goal = idle.
function sb2_tf_project.activeProcessors(state, rules)
  local out, p = {}, state.project
  if p == nil or (p.status ~= "active" and p.status ~= "stalled") then return out end
  for i = 1, #rules.processors do
    local def = rules.processors[i]
    local goal = goals(rules)[def.axis]
    if rules.project.processor_objects[def.id] and goal and not inGoal(p.vector[def.axis], goal)
      and sb2_terraform.gateOpen(def.id, p.vector, rules) then
      out[def.id] = true
    end
  end
  return out
end

-- Public API (stable)
-- Inputs one processor of kind `id` needs per full day on this planet.
function sb2_tf_project.inputs(state, id, rules, effects)
  for i = 1, #rules.processors do
    if rules.processors[i].id == id then
      return sb2_terraform.inputsFor(rules.processors[i],
        { vector = state.project.vector, families = sb2_tf_project.families(state, effects) })
    end
  end
  return {}
end

local function weatherBiome(project, changed, rules)
  local w = rules.project.weather
  if project.status == "completed" then
    for i = 1, #w.stabilized do
      local entry = w.stabilized[i]
      if entry.min_hyd == nil or project.vector.hyd >= entry.min_hyd then return entry.biome end
    end
  end
  if changed then return w.eased_biome end
  return nil
end

-- Public API (stable)
-- Environment the world should have now (design 9.1): only original effects or milder steps of the same
-- family, never a new family. Returns { effects, airless, weather_biome }.
function sb2_tf_project.environment(state, rules, effects)
  local p, original = state.project, state.env_original
  local list, seen, out, eased = original.effects or {}, {}, {}, false
  local airless = original.airless == true
  local breathable_at = goals(rules).atm and goals(rules).atm.min or 60
  local breathable = p.vector.atm >= breathable_at - EPS
  local function add(name)
    if not seen[name] then seen[name], out[#out + 1] = true, name end
  end
  for i = 1, #list do
    local name = list[i]
    local rule = effects.effects[name]
    if rule == nil or rule.untouchable then
      add(name)
    elseif rule.axis == "atm" then
      if p.status ~= "completed" and not breathable then add(name) end
    elseif p.status == "completed" then
      eased = true
    else
      local now = math.abs(p.vector[rule.axis])
      if now >= math.abs(rule.value) - EPS then
        add(name)
      else
        eased = true
        local milder = sb2_terraform.stage(rule.family, now, rules)
        if milder then add(milder) end
      end
    end
  end
  if airless and (breathable or p.status == "completed") then airless = false end
  return { effects = out, airless = airless, weather_biome = weatherBiome(p, eased, rules) }
end

local function has(list, name)
  for i = 1, #list do if list[i] == name then return true end end
  return false
end

-- Public API (stable)
-- Events for the difference between two applied environments.
function sb2_tf_project.environmentEvents(before, after, rules, effects)
  local events = {}
  if before.airless and not after.airless then events[#events + 1] = { kind = "air" } end
  local old, new = before.effects or {}, after.effects or {}
  for i = 1, #old do
    local rule = effects.effects[old[i]]
    if not has(new, old[i]) and rule and rule.axis ~= "atm" then
      local replacement = nil
      for j = 1, #new do
        local r = effects.effects[new[j]]
        if not has(old, new[j]) and r and r.family == rule.family then replacement = new[j] end
      end
      events[#events + 1] = replacement and { kind = "hazard_eased", from = old[i], to = replacement }
        or { kind = "hazard_gone", from = old[i] }
    end
  end
  return events
end

local function limit(rules) return math.min(rules.max_processors_per_type, #rules.stack_falloff) end

-- Internal: fold the reports of one processor kind into count / power / input for computeDay.
local function fold(list, needs, day_len, core_fraction, rules, consume, detail)
  table.sort(list, function(a, b) return a.id < b.id end)
  local units = {}
  for i = 1, #list do
    local report = list[i]
    local power = day_len > 0 and math.max(0, math.min(1, (report.powered_s or 0) / day_len)) or 0
    power = math.min(power, core_fraction)
    local input, missing = 1, nil
    for j = 1, #needs do
      local have = (report.have or {})[needs[j].item] or 0
      local fraction = math.min(1, have / needs[j].count)
      if fraction < input then input, missing = fraction, { item = needs[j].item, have = have, need = needs[j].count } end
    end
    units[i] = { id = report.id, power = power, input = input, f = math.min(power, input), missing = missing }
  end
  table.sort(units, function(a, b) if a.f ~= b.f then return a.f > b.f end return a.id < b.id end)
  local count = math.min(#units, limit(rules))
  local weight, power, f = 0, 0, 0
  for i = 1, count do
    local w = rules.stack_falloff[i]
    weight, power, f = weight + w, power + w * units[i].power, f + w * units[i].f
    if units[i].missing and (detail.missing == nil) then detail.missing = units[i].missing end
    -- only what the powered part of the day could use is taken from the slots
    local take = {}
    for j = 1, #needs do
      local have = 0
      for k = 1, #list do
        if list[k].id == units[i].id then have = (list[k].have or {})[needs[j].item] or 0 end
      end
      local amount = math.min(have, math.ceil(needs[j].count * units[i].power - EPS))
      if amount > 0 then take[needs[j].item] = amount end
    end
    if next(take) then consume[units[i].id] = take end
  end
  power, f = power / weight, f / weight
  detail.power = power
  if f < power - EPS then return { count = count, power = power, input = f } end
  return { count = count, power = f, input = 1 }
end

-- Public API (stable)
-- Closes one terraforming day. input = { reports = { {id, type, powered_s, have} }, day_seconds (elapsed
-- loaded time of this day), core_s (seconds the core had power) }.
-- Returns new state, { consume = { [id] = { item = count } }, events = { {kind, ...} }, day = record }.
function sb2_tf_project.closeDay(state, input, rules, effects)
  local out = copy(state)
  local p = out.project
  local result = { consume = {}, events = {} }
  if p == nil or p.status == "paused" or p.status == "completed" then return out, result end
  local day_len = input.day_seconds
  local core_fraction = day_len > 0 and math.max(0, math.min(1, (input.core_s or 0) / day_len)) or 0
  local record = { seq = p.day_seq, core = core_fraction, processes = {} }

  if p.status == "stabilizing" then
    p.stabilized_days = p.stabilized_days + core_fraction
    record.stabilized = core_fraction
    if p.stabilized_days >= rules.stabilization_days - 1e-6 then
      p.status = "completed"
      result.events[#result.events + 1] = { kind = "completed" }
    end
  else
    local active = sb2_tf_project.activeProcessors(out, rules)
    local by_type = {}
    for i = 1, #(input.reports or {}) do
      local r = input.reports[i]
      by_type[r.type] = by_type[r.type] or {}
      by_type[r.type][#by_type[r.type] + 1] = r
    end
    local processes, details = {}, {}
    for id in pairs(active) do
      if by_type[id] then
        details[id] = { units = #by_type[id] }
        processes[id] = fold(by_type[id], sb2_tf_project.inputs(out, id, rules, effects), day_len, core_fraction,
          rules, result.consume, details[id])
      end
    end
    local vector, results = sb2_terraform.computeDay({ vector = p.vector, start = p.start, goals = goals(rules) },
      { size = p.size, processes = processes }, rules)
    local moved = false
    for i = 1, #results do
      local r = results[i]
      local d = details[r.id]
      moved = moved or r.delta ~= 0
      record.processes[#record.processes + 1] = { id = r.id, axis = r.axis, delta = r.delta, f = r.f,
        reason = r.reason, gate = r.gate, units = d.units, power = d.power, missing = d.missing }
    end
    p.vector = vector
    if sb2_tf_project.goalsMet(p, rules) then
      p.status = "stabilizing"
      if not p.habitable_reported then
        p.habitable_reported = true
        result.events[#result.events + 1] = { kind = "habitable" }
      end
    elseif not moved then
      if p.status ~= "stalled" then result.events[#result.events + 1] = { kind = "stalled" } end
      p.status = "stalled"
    else
      p.status = "active"
    end
  end
  p.last_day = record
  p.day_seq = p.day_seq + 1
  result.day = record
  return out, result
end

-- Public API (stable)
-- Daily cap of journal entries (design 10.4); completed / habitable always pass.
function sb2_tf_project.capEvents(project, day_seq, events, rules)
  local counter = project.events_count
  if counter == nil or counter.day ~= day_seq then counter = { day = day_seq, n = 0 } end
  local out = {}
  for i = 1, #events do
    local important = events[i].kind == "habitable" or events[i].kind == "completed"
    if important or counter.n < rules.project.events_per_day then
      out[#out + 1] = events[i]
      if not important then counter.n = counter.n + 1 end
    end
  end
  project.events_count = counter
  return out
end

-- Public API (stable)
-- The planet type changed outside the project (FU terraformer, design 15): recompute from the live world.
function sb2_tf_project.externalChange(state, reading, live_env, rules, effects)
  local out = copy(state)
  local p = out.project
  local v = sb2_terraform.vector(reading, rules, effects)
  p.vector, p.start = v.vector, copy(v.vector)
  p.planet_type_seen, p.biome = reading.world_type, reading.biome
  out.env_original = copy(live_env)
  out.env_type = reading.world_type
  p.flagged = nil
  p.applied = { effects = copy(live_env.effects or {}), airless = live_env.airless == true }
  p.stabilized_days, p.habitable_reported, p.last_day = 0, false, nil
  p.status = sb2_tf_project.goalsMet(p, rules) and "stabilizing" or "active"
  return out
end

-- Public API (stable)
-- World type on which env_original was captured, nil when unknown.
function sb2_tf_project.originalType(state)
  return state.env_type or (state.project and state.project.planet_type_seen)
end

-- Public API (stable): true when the world is known to be of another type than env_original was captured on
function sb2_tf_project.typeChanged(state, world_type)
  local seen = sb2_tf_project.originalType(state)
  return seen ~= nil and world_type ~= nil and seen ~= world_type
end

-- Public API (stable)
-- env_original must never be applied: captured on another planet type, or of unknown type (cancelled project
-- from an older version) while the engine has no snapshot of its own either.
function sb2_tf_project.originalStale(state, world_type, has_snapshot)
  if sb2_tf_project.typeChanged(state, world_type) then return true end
  return state.env_original ~= nil and sb2_tf_project.originalType(state) == nil and not has_snapshot
end

_G["sb2_tf_project"] = sb2_tf_project
return sb2_tf_project
