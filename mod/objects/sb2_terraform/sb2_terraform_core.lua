-- objects/sb2_terraform/sb2_terraform_core.lua
-- Terraforming Core (docs/terraforming.md T1): owns the stabilisation project of this planet (world
-- property sb2_tf), counts the terraforming day in loaded time, closes it (sb2_tf_project), applies the
-- result through engine F47 (sb2_tf_engine) and reports journal events.
-- Used by: sb2_terraform_core.object; sb2_terraform_core_pane.lua; sb2_tf_admin
-- Performance: scriptDelta 60: one property read + one power request per second; object queries only at
-- day close and while the pane is open
-- Lua 5.1 only.
require("/scripts/fupower.lua")
require("/scripts/sb2_util.lua")
require("/scripts/sb2_config.lua")
require("/scripts/sb2_i18n.lua")
require("/scripts/sb2_fu_check.lua")
require("/scripts/sb2_host_protocol.lua")
require("/scripts/sb2_terraform.lua")
require("/scripts/sb2_terraform_world.lua")
require("/scripts/sb2_terraform_names.lua")
require("/scripts/sb2_tf_project.lua")
require("/scripts/sb2_tf_engine.lua")
require("/scripts/sb2_tf_events.lua")

local RETRY_S = 60
local rules, effects, names = nil, nil, nil
local retry_wait = 0
local broken_logged = false

local function log(msg) sb.logError("%s", "[SB2_TF] " .. msg) end

local function readState()
  local state, why = sb2_tf_project.load(world.getProperty(sb2_tf_project.PROPERTY))
  if state == nil and not broken_logged then
    broken_logged = true
    log("project disabled, nothing is overwritten: " .. why)
  end
  return state
end

local function save(state) world.setProperty(sb2_tf_project.PROPERTY, state) end

-- another loaded core at the position the project was started / last run from
local function busy(state)
  local pos = state and state.core_pos
  if not pos then return false end
  local other = world.objectAt(pos)
  return other ~= nil and other ~= entity.id() and world.entityName(other) == rules.project.core_object
end

local function dayStore(key)
  if not storage.day or storage.day.key ~= key then storage.day = { key = key, elapsed = 0, core_s = 0 } end
  return storage.day
end

local function dayKey(project) return project.id .. ":" .. project.day_seq end

local function publish(state, running)
  local p = state and state.project
  local on = running and p and sb2_tf_project.activeProcessors(state, rules) or {}
  local new = { v = 1, run = running == true and p ~= nil, key = p and dayKey(p) or "", on = on,
    pos = entity.position(), radius = rules.project.holding_radius }
  local old = world.getProperty(sb2_tf_project.ACTIVE_PROPERTY)
  local same = type(old) == "table" and old.run == new.run and old.key == new.key and type(old.on) == "table"
    and type(old.pos) == "table" and old.pos[1] == new.pos[1] and old.pos[2] == new.pos[2]
  if same then
    for i = 1, #rules.processors do
      local id = rules.processors[i].id
      if (old.on[id] == true) ~= (on[id] == true) then same = false end
    end
  end
  if not same then world.setProperty(sb2_tf_project.ACTIVE_PROPERTY, new) end
end

local function planetName(project)
  return string.sub(project.planet_name or sb2_i18n.t("tf.planet.unnamed"), 1, 64)
end

local function report(project, events)
  if type(universe) ~= "table" or type(universe.sendOwnUniverseMessage) ~= "function" or type(world.id) ~= "function" then
    return
  end
  for i = 1, #events do
    local e = events[i]
    local payload = { v = 1, kind = e.kind, world_id = world.id(), planet = planetName(project),
      from = e.from and string.sub(names.effect(e.from), 1, 64), to = e.to and string.sub(names.effect(e.to), 1, 64) }
    local ok, why = sb2_tf_events.check(payload)
    if ok then universe.sendOwnUniverseMessage(sb2_host_protocol.UMSG.terraformReport, payload)
    else log("journal report not sent: " .. why) end
  end
end

-- Internal: bring the world to the project's environment; returns the journal events of the change
local function applyEnvironment(state)
  local p = state.project
  local before = p.applied
  local now, errors = sb2_tf_engine.apply(world, sb2_tf_project.environment(state, rules, effects), before)
  p.applied = now
  p.last_error = errors[1]
  for i = 1, #errors do log("world change refused: " .. errors[i]) end
  if p.status == "completed" and #errors == 0 and not p.flagged then
    local flag_errors = sb2_tf_engine.setStabilized(world, true)
    p.flagged = #flag_errors == 0
    for i = 1, #flag_errors do log(flag_errors[i]) end
  end
  return sb2_tf_project.environmentEvents(before, now, rules, effects)
end

local function processors()
  local out = {}
  for kind, object_name in pairs(rules.project.processor_objects) do
    local ids = world.objectQuery(entity.position(), rules.project.holding_radius, { name = object_name })
    for i = 1, #ids do out[#out + 1] = { id = ids[i], type = kind } end
  end
  return out
end

local function unitReports(key)
  local out = processors()
  for i = 1, #out do
    local r = world.callScriptedEntity(out[i].id, "sb2_tfReport", key)
    if type(r) == "table" then out[i].powered_s, out[i].have = r.powered_s, r.have end
  end
  return out
end

-- Internal: an FU terraformer changed the planet type since env_original was captured: recompute the project
-- from the live world, so that the old original and hazards are never applied to the new type
local function syncExternal(state)
  if not state.project or not sb2_tf_project.typeChanged(state, world.type()) then return state, false end
  local params = sb2_tf_engine.check(world)
  if not params then return state, false end
  local reading = sb2_terraform_world.read({ world = world, celestial = celestial, position = entity.position() })
  state = sb2_tf_project.externalChange(state, reading, sb2_tf_engine.environment(params), rules, effects)
  state.project.applied.weather_biome = params.weatherBiome
  save(state)
  report(state.project, { { kind = "external_change" } })
  return state, true
end

local function closeDay(state)
  local p = state.project
  local day = dayStore(dayKey(p))
  local reports = unitReports(dayKey(p))
  local out, result = sb2_tf_project.closeDay(state,
    { reports = reports, day_seconds = day.elapsed, core_s = day.core_s }, rules, effects)
  if not result.day then return state end
  local events = {}
  for i, e in ipairs(applyEnvironment(out)) do events[i] = e end
  for i = 1, #result.events do events[#events + 1] = result.events[i] end
  events = sb2_tf_project.capEvents(out.project, result.day.seq, events, rules)
  for id, items in pairs(result.consume) do world.callScriptedEntity(id, "sb2_tfConsume", items) end
  save(out)
  storage.day = nil
  report(out.project, events)
  return out
end

function update(dt)
  power.update(dt)
  local state = readState()
  if state == nil or busy(state) then return end
  local p = state.project
  if p == nil or p.status == "paused" then
    publish(state, false)
    return
  end
  if not sb2_tf_engine.check(world) then
    publish(state, false) -- no engine support: nothing runs, nothing is consumed
    return
  end
  local changed
  state, changed = syncExternal(state)
  if changed then return end
  if p.status == "completed" then
    publish(state, false)
    retry_wait = retry_wait - dt
    if retry_wait <= 0 then
      retry_wait = RETRY_S
      local before_error, flagged = p.last_error, p.flagged
      applyEnvironment(state)
      if before_error or not flagged then save(state) end
    end
    return
  end
  -- a replacement core takes the project over, so that a further core sees it as the running one
  local own = entity.position()
  if not state.core_pos or state.core_pos[1] ~= own[1] or state.core_pos[2] ~= own[2] then
    state.core_pos = own
    save(state)
  end
  publish(state, true)
  local day = dayStore(dayKey(p))
  day.elapsed = day.elapsed + dt
  if power.consume(rules.core_watts * dt) then day.core_s = day.core_s + dt end
  if day.elapsed >= rules.day_seconds then publish(closeDay(state), true) end
end

local ACTIONS = {}

function ACTIONS.start(state, args)
  local params, why = sb2_tf_engine.check(world)
  if not params then return why end
  local reading = sb2_terraform_world.read({ world = world, celestial = celestial, position = entity.position() })
  local live = sb2_tf_engine.environment(params)
  local original = live
  if params.original then
    original = sb2_tf_engine.environment({ environmentStatusEffects = params.original.environmentStatusEffects,
      airless = params.original.airless })
  end
  if sb2_tf_project.originalStale(state, reading.world_type, params.original ~= nil) then
    state.env_original, state.env_type = nil, nil
  end
  local out, key = sb2_tf_project.start(state, reading, original, rules, effects,
    { id = sb.makeUuid(), uuid = args.uuid, name = args.name })
  if not out then return key end
  out.project.applied = live
  out.project.applied.weather_biome = params.weatherBiome
  out.project.planet_name = reading.planet_name
  out.core_pos = entity.position()
  save(out)
  report(out.project, { { kind = "started" } })
  publish(out, true)
  return true
end

local function allowed(state, args)
  local owner = state.project and state.project.owner_uuid or state.owner_uuid
  return args.admin == true or (owner ~= nil and owner == args.uuid)
end

function ACTIONS.pause(state, args)
  local p = state.project
  if not p or p.status == "completed" or p.status == "paused" then return "tf.core.error.unfinished" end
  p.resume_status, p.status = p.status, "paused"
  save(state)
  publish(state, false)
  return true
end

function ACTIONS.resume(state, args)
  local p = state.project
  if not p or p.status ~= "paused" then return "tf.core.error.unfinished" end
  p.status, p.resume_status = p.resume_status or "active", nil
  state.core_pos = entity.position()
  save(state)
  return true
end

function ACTIONS.cancel(state, args)
  if not state.project or state.project.status == "completed" then return "tf.core.error.unfinished" end
  state.env_type = sb2_tf_project.originalType(state)
  state.owner_uuid, state.project = state.project.owner_uuid, nil
  save(state)
  publish(state, false)
  return true
end

function ACTIONS.revert(state, args)
  local params, why = sb2_tf_engine.check(world)
  if not params then return why end
  if not state.env_original then return "tf.core.error.unfinished" end
  -- another planet type: never apply the old original, only drop the engine snapshot and our record
  local stale = sb2_tf_project.originalStale(state, world.type(), params.original ~= nil)
  local ok, errors = sb2_tf_engine.revert(world, not stale and state.env_original or nil)
  if not ok then
    log("revert: " .. table.concat(errors, "; "))
    if not stale then return "tf.core.error.revert" end
  end
  local project = state.project
  save({ v = sb2_tf_project.VERSION })
  storage.day = nil
  publish(nil, false)
  if project then report(project, { { kind = "reverted" } }) end
  return stale and "tf.core.error.typeChanged" or true
end

function ACTIONS.day(state, args)
  local p = state.project
  if not args.admin then return "tf.core.error.notOwner" end
  if not p or p.status == "completed" or p.status == "paused" then return "tf.core.error.unfinished" end
  local params, why = sb2_tf_engine.check(world)
  if not params then return why end
  publish(closeDay((syncExternal(state))), true)
  return true
end

local function act(args)
  local state = readState()
  if state == nil then return "tf.core.broken" end
  if busy(state) then return "tf.core.busy" end
  local handler = ACTIONS[args.id]
  if not handler then return "tf.core.error.internal" end
  if args.id ~= "start" and args.id ~= "day" and not allowed(state, args) then return "tf.core.error.notOwner" end
  return handler(state, args)
end

local function model(args)
  local state = readState()
  if state == nil then return { error = "tf.core.broken" } end
  if busy(state) then return { error = "tf.core.busy" } end
  local params, engine_off = sb2_tf_engine.check(world)
  local reading = sb2_terraform_world.read({ world = world, celestial = celestial, position = entity.position() })
  local owner = state.project and state.project.owner_uuid or state.owner_uuid
  local p = state.project
  local day = p and storage.day and storage.day.key == dayKey(p) and storage.day or {}
  return { state = state, reading = reading, engine_off = engine_off,
    progress = { elapsed = day.elapsed or 0, core_s = day.core_s or 0 },
    units = p and unitReports(dayKey(p)) or {}, is_owner = owner ~= nil and owner == args.uuid,
    is_admin = args.admin == true }
end

-- /sb2 tf (admin already checked by the command processor)
function sb2_tfAdmin(action)
  if action ~= "day" and action ~= "revert" then return "tf.core.error.internal" end
  return act({ id = action, admin = true })
end

local function guarded(name, fn)
  message.setHandler(name, function(_, _, args)
    local ok, result = pcall(fn, type(args) == "table" and args or {})
    if ok then return result end
    log(name .. " failed: " .. tostring(result))
    return { error = "tf.core.error.internal" }
  end)
end

function init()
  sb2_fu_check.assertPresent() -- hard dependency on FU
  object.setInteractive(true)
  sb2_i18n.load(nil)
  rules = sb2_config.load(sb2_terraform.RULES_PATH)
  effects = sb2_config.load(sb2_terraform.EFFECTS_PATH)
  sb2_terraform.validate(rules, effects)
  sb2_tf_project.validateConfig(rules)
  names = sb2_terraform_names.new(effects)
  power.init()
  guarded("sb2_tf.core.get", model)
  guarded("sb2_tf.core.action", function(args)
    local result = act(args)
    local out = model(args)
    if result ~= true then out.notice = result end
    return out
  end)
end

-- a broken core pauses the project: processors must stop drawing power
function die()
  local active = world.getProperty(sb2_tf_project.ACTIVE_PROPERTY)
  if type(active) == "table" then
    active.run = false
    world.setProperty(sb2_tf_project.ACTIVE_PROPERTY, active)
  end
end
