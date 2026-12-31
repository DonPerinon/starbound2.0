-- mod/scripts/sb2_terraform_view.lua
-- Turns a planet reading + assessment + estimate into the lines of the survey pane, in the player's
-- language. Pure: item names, prices, liquid names and FU labels come from the `names` callbacks.
-- Used by: objects/sb2_terraform/sb2_tf_scanner_pane.lua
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

local sb2_terraform_view = {}

-- Public API (stable)
-- 1.5 -> "1.5", 2.0 -> "2"; digits default 1
function sb2_terraform_view.number(value, digits)
  local text = string.format("%." .. (digits or 1) .. "f", value)
  if text:find("%.") then text = (text:gsub("0+$", ""):gsub("%.$", "")) end
  if text == "-0" then text = "0" end
  return text
end

-- Public API (stable)
-- 12345 -> "12<sep>345"
function sb2_terraform_view.group(value, sep)
  local text = tostring(math.floor(value + 0.5))
  local out = text:reverse():gsub("(%d%d%d)", "%1\1"):reverse():gsub("^\1", "")
  return (out:gsub("\1", function() return sep end))
end

local function chars(text)
  local n = 0
  for i = 1, #text do
    local b = string.byte(text, i)
    if b < 128 or b >= 192 then n = n + 1 end
  end
  return n
end

-- Public API (stable)
-- UTF-8 aware word wrap; continuation lines are indented by two spaces.
function sb2_terraform_view.wrap(text, width)
  local lines, line = {}, nil
  -- explicit class: %s may match the NBSP byte of num.thousands under some C locales
  for word in text:gmatch("[^ \t\r\n]+") do
    if line == nil then
      line = word
    elseif chars(line) + 1 + chars(word) <= width then
      line = line .. " " .. word
    else
      lines[#lines + 1] = line
      line = "  " .. word
    end
  end
  lines[#lines + 1] = line or ""
  return lines
end

local function join(list, sep)
  return table.concat(list, sep or ", ")
end

local function goalText(goal, T)
  local n = sb2_terraform_view.number
  if goal.min ~= nil and goal.max ~= nil then return T("tf.goal.range", n(goal.min), n(goal.max)) end
  if goal.min ~= nil then return T("tf.goal.min", n(goal.min)) end
  return T("tf.goal.max", n(goal.max))
end

local function liquidList(ids, names)
  local out = {}
  for i = 1, #ids do out[i] = names.liquid(ids[i]) end
  return join(out)
end

-- Public API (stable)
-- params = { reading, assessment, project = index, count, rules, effects, T, names, width }
-- returns { header, info, size, lines = { {text, color} }, project (table or nil), projectCount, count }
function sb2_terraform_view.render(params)
  local reading, a, T, names, rules, effects = params.reading, params.assessment, params.T, params.names,
    params.rules, params.effects
  local n = sb2_terraform_view.number
  local width = params.width or 56
  local view = { lines = {}, projectCount = #a.projects, count = params.count }

  local function add(text, color)
    local wrapped = sb2_terraform_view.wrap(text, width)
    for i = 1, #wrapped do view.lines[#view.lines + 1] = { text = wrapped[i], color = color } end
  end
  local function section(key) view.lines[#view.lines + 1] = { text = T(key), color = "section" } end
  local function effectLabel(name) return names.effect(name) or name end

  view.header = reading.planet_name or T("tf.planet.unnamed")
  if not a.terraformable then
    view.info = reading.world_type and T("tf.info.type", names.planetType(reading.world_type)) or ""
    view.size = ""
    add(T(a.refusal), "bad")
    return view
  end
  view.info = T("tf.info.world", names.planetType(reading.world_type or "?"), names.planetType(reading.biome or "?"),
    n(reading.threat or 0))
  view.size = T("tf.info.size", reading.size_name and T("tf.size." .. reading.size_name) or T("tf.unknown"),
    reading.gravity and n(reading.gravity, 0) or T("tf.unknown"))

  section("tf.section.env")
  if reading.unreadable then add(T("tf.error.unreadable"), "bad") end
  add(reading.airless and T("tf.env.airless") or T("tf.env.breathable"), reading.airless and "bad" or "good")
  for i = 1, #(reading.effects or {}) do
    add(T("tf.env.hazard", effectLabel(reading.effects[i])), "bad")
  end
  if #(reading.effects or {}) == 0 then add(T("tf.env.noHazards"), "good") end
  if reading.surface_liquid then add(T("tf.env.surfaceLiquid", names.liquid(reading.surface_liquid))) end
  if #(reading.cave_liquids or {}) > 0 then add(T("tf.env.caveLiquids", liquidList(reading.cave_liquids, names))) end
  if not reading.surface_liquid and #(reading.cave_liquids or {}) == 0 then add(T("tf.env.noLiquids")) end
  if reading.navigation_outdated then add(T("tf.env.outdated"), "warn") end

  local project = a.projects[params.project] or a.projects[1]
  view.project = project

  section("tf.section.axes")
  for i = 1, #rules.axis_order do
    local axis = rules.axis_order[i]
    local goal = project.goals[axis]
    local value = n(a.vector[axis])
    if goal then
      add(T("tf.axis.goal", T("tf.axis." .. axis), value, goalText(goal, T)))
    else
      add(T("tf.axis.free", T("tf.axis." .. axis), value))
    end
  end
  if a.biome_estimated then add(T("tf.axis.estimated"), "warn") end
  local habitability, limiting = sb2_terraform.habitability(a.vector, project.goals, rules)
  if limiting then
    add(T("tf.habitability.limited", T("num.pct", n(habitability * 100, 0)), T("tf.axis." .. limiting)), "warn")
  else
    add(T("tf.habitability.full", T("num.pct", "100")), "good")
  end

  -- FU ladder: which milder FU hazard comes next
  local families = {}
  for family in pairs(a.families) do families[#families + 1] = family end
  table.sort(families)
  for i = 1, #families do
    local info = a.families[families[i]]
    local effect, threshold = sb2_terraform.stage(families[i], info.value, rules)
    if effect and info.axis ~= "atm" then
      local nxt = sb2_terraform.stage(families[i], threshold - 0.001, rules)
      local limit = info.value < 0 and -threshold or threshold
      if nxt then
        add(T(info.value < 0 and "tf.ladder.easesUp" or "tf.ladder.eases", effectLabel(effect), effectLabel(nxt), n(limit)))
      else
        add(T(info.value < 0 and "tf.ladder.goneUp" or "tf.ladder.gone", effectLabel(effect), n(limit)))
      end
    end
  end

  section("tf.section.project")
  if project.kind == "stabilize" then
    add(T("tf.project.stabilize"))
  else
    add(T("tf.project.convert", names.planetType(project.target.planet_type), params.project - 1, #a.projects - 1))
  end
  if not project.available then
    local arg = project.reason_arg and effectLabel(project.reason_arg) or ""
    add(T(project.reason, arg), "bad")
    if project.reason == "tf.blocked.alreadyHabitable" and #a.projects > 1 then add(T("tf.blocked.tryConvert")) end
    add(T("tf.note.readonly"), "note")
    return view
  end

  if project.kind == "stabilize" then
    if #(reading.effects or {}) > 0 then
      local labels = {}
      for i = 1, #reading.effects do labels[i] = effectLabel(reading.effects[i]) end
      add(T("tf.change.removes", join(labels)))
    end
    if reading.airless then add(T("tf.change.air")) end
    add(T("tf.change.keeps"))
  else
    add(T("tf.change.convert", names.planetType(project.target.planet_type)))
    add(T("tf.change.newHazards"))
  end
  add(T("tf.change.threat", n(reading.threat or 0)))
  add(T("tf.change.underground"))

  local estimate = sb2_terraform.estimate(a, project.goals, reading.size_name, params.count, rules)
  view.estimate = estimate
  section("tf.section.time")
  if estimate.blocked then
    add(T("tf.time.blocked", T("tf.axis." .. estimate.blocked)), "bad")
    return view
  end
  add(T("tf.time.days", tostring(estimate.total_days), n(estimate.hours)), "good")
  add(T("tf.time.settle", tostring(estimate.stabilization_days)))
  if reading.size_name and rules.size_mult[reading.size_name] then
    add(T("tf.time.size", n(rules.size_mult[reading.size_name], 2)))
  end
  if project.kind == "convert" then add(T("tf.time.surface"), "warn") end

  section("tf.section.processors")
  if #estimate.processes == 0 then add(T("tf.processors.none")) end
  for i = 1, #estimate.processes do
    local p = estimate.processes[i]
    add(T("tf.processor.row", T("tf.processor." .. p.id), tostring(p.count), tostring(p.watts),
      tostring(p.first_day), tostring(p.days)))
  end
  add(T("tf.power.peak", sb2_terraform_view.group(estimate.peak_watts, T("num.thousands")), tostring(estimate.core_watts)))

  if #estimate.totals > 0 then
    section("tf.section.inputs")
    local per_day = {}
    for i = 1, #estimate.processes do
      local inputs = estimate.processes[i].inputs
      for j = 1, #inputs do per_day[inputs[j].item] = (per_day[inputs[j].item] or 0) + inputs[j].per_day end
    end
    local value, unpriced = 0, {}
    for i = 1, #estimate.totals do
      local item, count = estimate.totals[i].item, estimate.totals[i].count
      add(T("tf.input.row", names.item(item), tostring(per_day[item]),
        sb2_terraform_view.group(count, T("num.thousands"))))
      local price = names.price(item)
      if price and price > 0 then value = value + price * count else unpriced[#unpriced + 1] = names.item(item) end
    end
    add(T("tf.value.total", sb2_terraform_view.group(value, T("num.thousands"))))
    if #unpriced > 0 then add(T("tf.value.unpriced", join(unpriced)), "note") end
  end

  if project.kind == "convert" then
    section("tf.section.fu")
    add(T("tf.fu.alternative", names.item(project.target.terraformer)))
  end
  add(T("tf.note.readonly"), "note")
  add(T("tf.note.later"), "note")
  return view
end

_G["sb2_terraform_view"] = sb2_terraform_view
return sb2_terraform_view
