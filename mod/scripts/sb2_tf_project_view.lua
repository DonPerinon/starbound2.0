-- mod/scripts/sb2_tf_project_view.lua
-- Lines and buttons of the Terraforming Core pane from the server model. Pure.
-- Used by: objects/sb2_terraform/sb2_terraform_core_pane.lua
-- Performance: cold path (pane render)
-- Lua 5.1 only.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_terraform = sb2_load("sb2_terraform")
local sb2_terraform_view = sb2_load("sb2_terraform_view")
local sb2_tf_project = sb2_load("sb2_tf_project")

local sb2_tf_project_view = {}

-- Public API (stable)
-- params = { model, rules, effects, T, names = {effect, item}, width }
-- model = { error?, engine_off?, state?, reading?, progress?, units = { {type, powered_s, have} },
--           is_owner, is_admin }
-- returns { header, lines = { {text, color} }, buttons = { main = {id, key}?, cancel?, revert?, day? } }
function sb2_tf_project_view.render(params)
  local model, rules, effects, T, names = params.model, params.rules, params.effects, params.T, params.names
  local n = sb2_terraform_view.number
  local view = { header = T("tf.core.title"), lines = {}, buttons = {} }
  local function add(text, color)
    local wrapped = sb2_terraform_view.wrap(text, params.width or 56)
    for i = 1, #wrapped do view.lines[#view.lines + 1] = { text = wrapped[i], color = color } end
  end
  local function section(key) view.lines[#view.lines + 1] = { text = T(key), color = "section" } end
  local function pct(x) return T("num.pct", n(x * 100, 0)) end
  local function procName(id) return T("tf.processor." .. id) end

  if model.error then
    add(T(model.error), "bad")
    return view
  end
  if model.engine_off then add(T(model.engine_off), "bad") end
  local state = model.state or {}
  local p = state.project
  local reading = model.reading or {}
  view.header = reading.planet_name or (p and p.planet_name) or T("tf.planet.unnamed")
  local allowed = model.is_owner or model.is_admin

  section("tf.core.section.status")
  if p == nil then
    add(T("tf.core.status.none"))
    if state.env_original then add(T("tf.core.modified"), "warn") end
    if not model.engine_off then view.buttons.main = { id = "start", key = "tf.core.button.start" } end
    if state.env_original and allowed and not model.engine_off then
      view.buttons.revert = { id = "revert", key = "tf.core.button.revert" }
    end
    -- what a project would face
    local a = reading.effects and sb2_terraform.assess(reading, rules, effects) or nil
    if a and not a.terraformable then
      add(T(a.refusal), "bad")
      view.buttons.main = nil
    elseif a and not a.projects[1].available then
      local arg = a.projects[1].reason_arg
      add(T(a.projects[1].reason, arg and names.effect(arg) or ""), "bad")
      view.buttons.main = nil
    end
    return view
  end

  local habitability, limiting = sb2_terraform.habitability(p.vector, rules.goals.stabilize, rules)
  add(T("tf.core.status." .. p.status), (p.status == "stalled" or p.status == "paused") and "warn" or "good")
  add(T("tf.core.header", view.header, tostring(p.day_seq), pct(habitability)))
  if limiting then add(T("tf.habitability.limited", pct(habitability), T("tf.axis." .. limiting)), "warn") end
  if p.owner_name then add(T("tf.core.owner", p.owner_name), "note") end
  local progress = model.progress or {}
  if p.status ~= "completed" and p.status ~= "paused" then
    add(T("tf.core.progress", tostring(math.floor(progress.elapsed or 0)), tostring(rules.day_seconds),
      pct((progress.elapsed or 0) > 0 and (progress.core_s or 0) / progress.elapsed or 0)))
  end
  if p.status == "stabilizing" then
    add(T("tf.core.settling", n(p.stabilized_days or 0), tostring(rules.stabilization_days)))
  end

  section("tf.core.section.axes")
  local families = sb2_tf_project.families(state, effects)
  local env = sb2_tf_project.environment(state, rules, effects)
  for i = 1, #rules.axis_order do
    local axis = rules.axis_order[i]
    local goal = rules.goals.stabilize[axis]
    if goal then
      local text = goal.min and goal.max and T("tf.goal.range", n(goal.min), n(goal.max))
        or goal.min and T("tf.goal.min", n(goal.min)) or T("tf.goal.max", n(goal.max))
      add(T("tf.core.axis", T("tf.axis." .. axis), n(p.vector[axis], 2), text))
    end
  end
  for i = 1, #env.effects do add(T("tf.env.hazard", names.effect(env.effects[i])), "bad") end
  if #env.effects == 0 then add(T("tf.env.noHazards"), "good") end
  add(env.airless and T("tf.env.airless") or T("tf.env.breathable"), env.airless and "bad" or "good")
  -- next FU step of each family that still has one
  local order = {}
  for family in pairs(families) do order[#order + 1] = family end
  table.sort(order)
  for i = 1, #order do
    local info = families[order[i]]
    local effect, threshold = sb2_terraform.stage(order[i], info.value, rules)
    if effect and info.axis ~= "atm" then
      local nxt = sb2_terraform.stage(order[i], threshold - 0.001, rules)
      local cold = effects.effects[info.effect].value < 0
      local limit = cold and -threshold or threshold
      add(nxt and T(cold and "tf.ladder.easesUp" or "tf.ladder.eases", names.effect(effect), names.effect(nxt), n(limit))
        or T(cold and "tf.ladder.goneUp" or "tf.ladder.gone", names.effect(effect), n(limit)), "note")
    end
  end

  section("tf.core.section.lastDay")
  local day = p.last_day
  if not day then
    add(T("tf.core.day.none"), "note")
  elseif day.stabilized then
    add(T("tf.core.day.settled", n(day.stabilized, 2)))
  else
    if #(day.processes or {}) == 0 then add(T("tf.core.day.nothing"), "warn") end
    for i = 1, #(day.processes or {}) do
      local r = day.processes[i]
      local delta = (r.delta > 0 and "+" or "") .. n(r.delta, 2)
      add(T("tf.core.day.line", T("tf.axis." .. r.axis), delta, tostring(r.units or 0), pct(r.f)))
      if r.reason == "power" then
        add(T("tf.core.day.power", pct(r.power or 0)), "warn")
      elseif r.reason == "input" and r.missing then
        add(T("tf.core.day.input", names.item(r.missing.item), tostring(r.missing.have), tostring(r.missing.need)), "warn")
      elseif r.reason == "gate" and r.gate then
        add(T("tf.core.day.gate", T("tf.axis." .. r.gate.axis), n(r.gate.value, 2)), "warn")
      end
    end
  end

  if p.status ~= "completed" then section("tf.core.section.processors") end
  local active = sb2_tf_project.activeProcessors(state, rules)
  local by_type = {}
  for i = 1, #(model.units or {}) do
    local u = model.units[i]
    by_type[u.type] = by_type[u.type] or {}
    by_type[u.type][#by_type[u.type] + 1] = u
  end
  for i = 1, #rules.processors do
    local id = rules.processors[i].id
    if rules.project.processor_objects[id] and p.status ~= "completed" then
      local units = by_type[id] or {}
      if active[id] and #units == 0 then
        add(T("tf.core.proc.missing", procName(id), tostring(rules.project.holding_radius)), "warn")
      end
      for k = 1, #units do
        if not active[id] then
          add(T("tf.core.proc.idle", procName(id)), "note")
        else
          local elapsed = progress.elapsed or 0
          add(T("tf.core.proc.line", procName(id), pct(elapsed > 0 and (units[k].powered_s or 0) / elapsed or 0)))
          local needs = sb2_tf_project.inputs(state, id, rules, effects)
          for j = 1, #needs do
            local have = (units[k].have or {})[needs[j].item] or 0
            add(T("tf.core.proc.item", names.item(needs[j].item), tostring(have), tostring(needs[j].count)),
              have < needs[j].count and "warn" or "good")
          end
        end
      end
      if #units > rules.max_processors_per_type then
        add(T("tf.core.proc.extra", procName(id), tostring(rules.max_processors_per_type)), "warn")
      end
    end
  end

  if allowed then
    if p.status == "paused" then view.buttons.main = { id = "resume", key = "tf.core.button.resume" }
    elseif p.status ~= "completed" then view.buttons.main = { id = "pause", key = "tf.core.button.pause" } end
    if p.status ~= "completed" then view.buttons.cancel = { id = "cancel", key = "tf.core.button.cancel" } end
    if not model.engine_off then view.buttons.revert = { id = "revert", key = "tf.core.button.revert" } end
  end
  if model.is_admin and p.status ~= "completed" and p.status ~= "paused" and not model.engine_off then
    view.buttons.day = { id = "day", key = "tf.core.button.day" }
  end
  return view
end

_G["sb2_tf_project_view"] = sb2_tf_project_view
return sb2_tf_project_view
