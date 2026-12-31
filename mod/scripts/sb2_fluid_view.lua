-- mod/scripts/sb2_fluid_view.lua
-- Cista logika sb2 kvapalinovych objektov (engine F19, fluidGrid): mapovanie itemov na tekutiny,
-- planovanie prijmu portu, rozhodnutie vypuste s limitom prietoku a riadky stavoveho panelu.
-- Ziadne engine API.
-- Used by: objects/sb2_fluid/*.lua, sb2_field_view (format riadkov), testy
-- Performance: hot-ish (port/outlet update niekolkokrat za sekundu), O(sloty)
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_util = sb2_load("sb2_util")

local sb2_fluid_view = {}

sb2_fluid_view.CONFIG_PATH = "/configs/sb2_fluid_objects.config"

local EPS = 1e-6

local function positive(v) return type(v) == "number" and v > 0 end

-- Public API (stable)
-- Overi config a doplni spatnu mapu fluid -> item. Chyba = error (ziadne tiche preskocenie).
function sb2_fluid_view.prepare(cfg)
  sb2_util.require(type(cfg) == "table" and cfg.schema_version == 1, "sb2_fluid_objects: schema_version must be 1")
  sb2_util.require(type(cfg.items) == "table", "sb2_fluid_objects: items missing")
  sb2_util.require(type(cfg.port) == "table" and positive(cfg.port.units_per_second),
    "sb2_fluid_objects: port.units_per_second must be > 0")
  sb2_util.require(type(cfg.outlet) == "table" and positive(cfg.outlet.units_per_second)
    and positive(cfg.outlet.max_level), "sb2_fluid_objects: outlet.units_per_second and max_level must be > 0")
  local item_of, blocked = {}, {}
  for item, fluid in pairs(cfg.items) do
    sb2_util.require(type(fluid) == "string" and fluid ~= "", "sb2_fluid_objects: bad fluid for item " .. tostring(item))
    sb2_util.require(item_of[fluid] == nil, "sb2_fluid_objects: two items map to fluid " .. fluid)
    item_of[fluid] = item
  end
  for _, fluid in ipairs(cfg.no_release or {}) do blocked[fluid] = true end
  return { items = cfg.items, item_of = item_of, blocked = blocked, port = cfg.port, outlet = cfg.outlet }
end

-- Public API (stable)
-- has_api = `fluidGrid` table exists, available = fluidGrid.available().
function sb2_fluid_view.featureStatus(has_api, available)
  if not has_api then return false, "fluid.off.no_engine" end
  if not available then return false, "fluid.off.disabled" end
  return true
end

-- Public API (stable)
-- Vyber, z ktoreho slotu port zoberie itemy do zasobnika. slots = { [index] = {name, count} } (1-based),
-- can_push(fluid) -> ok, reason; buffered = { fluid -> amount }; room = volne miesto v sieti; cap = max kusov.
-- Vrati {slot, fluid, count} alebo nil, {reason, fluid} (prvy dovod odmietnutia).
function sb2_fluid_view.intake(view, slots, size, can_push, buffered, room, cap)
  local refusal = nil
  for slot = 1, size do
    local item = slots[slot]
    if item ~= nil and positive(item.count) then
      local fluid = view.items[item.name]
      if fluid == nil then
        refusal = refusal or { reason = "not_liquid" }
      elseif (buffered[fluid] or 0) < EPS then
        local ok, reason = can_push(fluid)
        if ok then
          local count = math.floor(math.min(item.count, math.max(1, math.floor(cap)), math.ceil(room - EPS)))
          if count >= 1 then return { slot = slot, fluid = fluid, count = count } end
          refusal = refusal or { reason = "full", fluid = fluid }
        else
          refusal = refusal or { reason = reason or "pending", fluid = fluid }
        end
      end
    end
  end
  return nil, refusal
end

-- Public API (stable)
-- Rozhodnutie vypuste pred fluidGrid.pull. s = { open, fluid, liquid_id, protected, tile = {id, level},
-- budget }. Vrati mnozstvo na uvolnenie (> 0), alebo 0 a dovod.
function sb2_fluid_view.release(view, s)
  if not s.open then return 0, "closed" end
  if s.fluid == nil then return 0, "empty" end
  if view.blocked[s.fluid] or s.liquid_id == nil then return 0, "no_release" end
  if s.protected then return 0, "protected" end
  local level = 0
  if s.tile ~= nil and (s.tile[2] or 0) > EPS then
    if s.tile[1] ~= s.liquid_id then return 0, "occupied" end
    level = s.tile[2]
  end
  local room = view.outlet.max_level - level
  if room <= 0.01 then return 0, "tile_full" end
  local amount = math.min(s.budget, room)
  if amount < 0.05 then return 0, "rate" end
  return amount
end

-- Public API (stable)
-- Token bucket prietoku: pribuda cap*dt, zasoba najviac jedna sekunda (ziadny "nazbierany" vylev).
function sb2_fluid_view.refill(budget, per_second, dt)
  return math.min(per_second, (budget or 0) + per_second * math.max(0, dt))
end

local function fmt(v) return string.format("%.0f", v or 0) end

local function fluidRef(view, fluid)
  local item = view ~= nil and view.item_of[fluid] or nil
  if item == nil then return fluid end
  return { item = item }
end
sb2_fluid_view.fluidRef = fluidRef

local function line(key, args, color) return { key = key, args = args, color = color } end

-- Public API (stable)
-- Riadky o sieti z fluidGrid.networkInfo (nil = objekt nie je uzol).
function sb2_fluid_view.networkLines(view, info)
  if info == nil then return { line("fluid.line.notNode", {}, "orange") } end
  if info.network == nil then
    return { line("fluid.line.state", { { t = "fluid.state." .. tostring(info.state) } }, "orange") }
  end
  local out = { line("fluid.line.state", { { t = "fluid.state." .. tostring(info.state) } }) }
  if info.fluid ~= nil then
    out[#out + 1] = line("fluid.line.fluid", { fluidRef(view, info.fluid) })
  else
    out[#out + 1] = line("fluid.line.noFluid", {})
  end
  out[#out + 1] = line("fluid.line.content", { fmt(info.content), fmt(info.volume), fmt((info.pressure or 0) * 100) })
  out[#out + 1] = line("fluid.line.flow", { fmt(info.inRate), fmt(info.outRate), fmt(info.rate) })
  out[#out + 1] = line("fluid.line.parts", { fmt(info.pipes), fmt(info.tanks), fmt(info.ports) })
  local conflict = info.conflicts and info.conflicts[1]
  if conflict ~= nil then
    out[#out + 1] = line("fluid.line.conflict",
      { fluidRef(view, conflict.fluid), fluidRef(view, conflict.other) }, "red")
  end
  return out
end

-- Public API (stable)
-- Riadok dovodu odmietnutia portu / vypuste. refusal = {reason, fluid?, networkFluid?}.
function sb2_fluid_view.refusalLine(view, refusal)
  if refusal.reason == "fluid_mismatch" and refusal.fluid ~= nil and refusal.networkFluid ~= nil then
    return line("fluid.refusal.mismatch",
      { fluidRef(view, refusal.fluid), fluidRef(view, refusal.networkFluid) }, "red")
  end
  return line("fluid.refusal." .. tostring(refusal.reason), {}, "orange")
end

-- Public API (stable)
-- Riadky {key, args, color} na texty. t = sb2_i18n.t, item_name(name) -> zobrazovane meno itemu.
-- Argument: retazec, {t = key} (preklad) alebo {item = name}.
function sb2_fluid_view.render(lines, t, item_name)
  local out = {}
  for i = 1, #(lines or {}) do
    local l, args = lines[i], {}
    local src = l.args or {}
    for j = 1, #src do
      local a = src[j]
      if type(a) == "table" and a.t ~= nil then a = t(a.t)
      elseif type(a) == "table" and a.item ~= nil then a = item_name(a.item) end
      args[j] = a
    end
    local text = t(l.key, (unpack or table.unpack)(args))
    if l.color ~= nil then text = "^" .. l.color .. ";" .. text .. "^reset;" end
    out[i] = text
  end
  return out
end

_G["sb2_fluid_view"] = sb2_fluid_view
return sb2_fluid_view
