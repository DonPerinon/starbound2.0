-- mod/scripts/sb2_grid_view.lua
-- Cista logika monitora elektrickej siete (docs/power-grid-pipes.md 4.8): detekcia, ci engine siet
-- bezi (a preco nie), prevod powerGrid.networkInfo na model panelu a model na texty. Ziadne engine API.
-- Used by: objects/sb2_grid_monitor (server: status, model; pane: render), testy
-- Performance: cold path (otvoreny panel raz za 2 s), O(uzly siete)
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

local sb2_grid_view = {}

sb2_grid_view.SHIM_STATUS_PATH = "/sb2_grid_shim.status"

-- reasons written by sb2_grid_postload.lua (status mode "fu")
local SHIM_REASONS = { fupower_missing = true, engine_without_sha256 = true, fu_fupower_changed = true }

-- Public API (stable)
-- shim = content of /sb2_grid_shim.status (nil = not written), has_api = `powerGrid` table exists,
-- available = powerGrid.available(). Returns true, or false + i18n key of the reason.
function sb2_grid_view.featureStatus(shim, has_api, available)
  if type(shim) == "table" and shim.mode == "fu" then
    local reason = SHIM_REASONS[shim.reason] and shim.reason or "unknown"
    return false, "grid.off." .. reason
  end
  if not has_api then return false, "grid.off.no_engine" end
  if type(shim) ~= "table" or shim.mode ~= "shim" then return false, "grid.off.no_shim" end
  if not available then return false, "grid.off.disabled" end
  return true
end

local function num(v) if type(v) == "number" and v == v then return v end return 0 end
local function list(v) if type(v) == "table" then return v end return {} end

local function reasonOf(info, connected, shed)
  if not connected then return { "grid.reason.unconnected" } end
  local state = info.state
  if state == "partial" then return { "grid.reason.partial" } end
  if state == "on_battery" then return { "grid.reason.on_battery" } end
  if state == "brownout" then return { "grid.reason.brownout", shed, num(info.deficit) } end
  if state == "blackout" then
    if num(info.supply) <= 0 and num(info.batteryStored) <= 0 then return { "grid.reason.blackout_empty" } end
    return { "grid.reason.blackout_short", num(info.deficit) }
  end
  return { "grid.reason.ok" }
end

-- Public API (stable)
-- Model panelu z powerGrid.networkInfo (nil = monitor nie je v ziadnej sieti). Spotrebice ostavaju
-- v poradi enginu (prvy vypinany hore), udalosti su od najnovsej s vekom voci najnovsej.
function sb2_grid_view.model(info)
  if info == nil then
    return { connected = false, state = "ok", reason = { "grid.reason.unconnected" }, supply = 0, demand = 0,
      stored = 0, capacity = 0, generators = 0, batteries = 0, rows = {}, events = {}, fuel = {}, classes = {} }
  end
  sb2_util.require(type(info) == "table" and type(info.state) == "string", "grid monitor: malformed network info")
  local rows, shed = {}, 0
  for i = 1, #list(info.consumers) do
    local c = info.consumers[i]
    if not c.powered then shed = shed + 1 end
    rows[i] = { id = c.entityId, object = c.object, class = c.class, order = num(c.order), demand = num(c.demand),
      powered = c.powered and true or false, missing = num(c.missing), after = num(c.shedAfterDeficit) }
  end
  local generators, batteries = #list(info.generators), #list(info.batteries)
  local connected = generators + batteries + #rows > 0
  local events, src = {}, list(info.events)
  local newest = #src > 0 and num(src[#src].time) or 0
  local now = info.now ~= nil and num(info.now) or newest  -- F17 networkInfo.now (fork 699d3a52); starsi engine: od najnovsej
  for i = #src, 1, -1 do
    local e = src[i]
    events[#events + 1] = { state = e.state, deficit = num(e.deficit), shed = num(e.shed), age = math.max(0, now - num(e.time)) }
  end
  local fuel = {}
  for _, name in ipairs(sb2_util.sortedKeys(list(info.fuel))) do
    fuel[#fuel + 1] = { item = name, count = num(info.fuel[name]) }
  end
  return { connected = connected, state = info.state, reason = reasonOf(info, connected, shed),
    supply = num(info.supply), demand = num(info.demand), stored = num(info.batteryStored),
    capacity = num(info.batteryCapacity), runway = info.batteryRunwaySeconds, generators = generators,
    batteries = batteries, rows = rows, events = events, fuel = fuel, classes = list(info.classes),
    average_draw = info.averageDraw ~= nil and num(info.averageDraw) or nil,
    uptime = info.uptime ~= nil and num(info.uptime) or nil, fuel_rate = list(info.fuelPerMinute) }
end

-- Public API (stable)
-- Smie monitor zmenit triedu? rows/classes z modelu siete; vrati true alebo false + i18n kluc.
function sb2_grid_view.checkSetClass(model, entity_id, class, order)
  local known = false
  for i = 1, #model.classes do
    if model.classes[i] == class then known = true end
  end
  if not known then return false, "grid.error.class" end
  if type(order) ~= "number" or order ~= math.floor(order) or order < -99 or order > 99 then
    return false, "grid.error.order"
  end
  for i = 1, #model.rows do
    if model.rows[i].id == entity_id then return true end
  end
  return false, "grid.error.gone"
end

-- Public API (stable)
-- Trvanie ako text: T("grid.time.s|m|h", ...)
function sb2_grid_view.duration(seconds, T)
  local s = math.max(0, math.floor(num(seconds) + 0.5))
  if s < 60 then return T("grid.time.s", s) end
  if s < 3600 then return T("grid.time.m", math.floor(s / 60)) end
  return T("grid.time.h", math.floor(s / 3600), math.floor((s % 3600) / 60))
end

local function round(v) return math.floor(num(v) + 0.5) end

local STATE_COLOR = { ok = "^green;", on_battery = "^yellow;", brownout = "^orange;", blackout = "^red;",
  partial = "^gray;" }

-- Public API (stable)
-- Texty panelu z modelu. T = sb2_i18n.t, name(object_or_item_name) -> zobrazovane meno.
function sb2_grid_view.render(model, T, name)
  local out = { rows = {}, events = {} }
  local color = model.connected and STATE_COLOR[model.state] or "^gray;"
  local state_key = model.connected and ("grid.state." .. tostring(model.state)) or "grid.state.unconnected"
  out.state = color .. T(state_key) .. "^reset;"
  local r = model.reason
  if r[1] == "grid.reason.brownout" then
    out.reason = T(r[1], r[2], round(r[3]))
  elseif r[1] == "grid.reason.blackout_short" then
    out.reason = T(r[1], round(r[2]))
  else
    out.reason = T(r[1])
  end
  out.supply = T("grid.supply", round(model.supply), round(model.demand), model.generators, #model.rows)
  if model.average_draw ~= nil and model.uptime ~= nil then
    out.supply = out.supply .. "\n" .. T("grid.average", round(model.average_draw), round(model.uptime * 100))
  end
  if model.batteries == 0 then
    out.battery = T("grid.battery.none")
  else
    local pct = model.capacity > 0 and round(model.stored / model.capacity * 100) or 0
    local runway = model.runway ~= nil and sb2_grid_view.duration(model.runway, T) or T("grid.battery.notDraining")
    out.battery = T("grid.battery", pct, round(model.stored), round(model.capacity), runway)
  end
  if #model.fuel == 0 then
    out.fuel = T("grid.fuel.none")
  else
    local parts = {}
    for i = 1, #model.fuel do
      local f = model.fuel[i]
      local rate = model.fuel_rate ~= nil and model.fuel_rate[f.item] or nil
      if rate ~= nil and num(rate) > 0 then
        parts[i] = T("grid.fuel.itemRate", round(f.count), name(f.item), round(num(rate) * 10) / 10)
      else
        parts[i] = T("grid.fuel.item", round(f.count), name(f.item))
      end
    end
    out.fuel = T("grid.fuel", table.concat(parts, ", "))
  end
  for i = 1, #model.rows do
    local c = model.rows[i]
    local note
    if not c.powered then
      note = "^red;" .. T("grid.row.off", round(c.missing)) .. "^reset;"
    elseif c.demand <= 0 then
      note = T("grid.row.idle")
    else
      note = T("grid.row.after", round(c.after))
    end
    local class = T("grid.class." .. tostring(c.class))
    if c.order ~= 0 then class = T("grid.row.order", class, c.order) end
    out.rows[i] = { id = c.id, name = name(c.object), class = class, watts = T("grid.watts", round(c.demand)),
      note = note }
  end
  for i = 1, #model.events do
    local e = model.events[i]
    local age = i == 1 and T("grid.event.latest") or T("grid.event.before", sb2_grid_view.duration(e.age, T))
    out.events[i] = (STATE_COLOR[e.state] or "") .. T("grid.state." .. tostring(e.state)) .. "^reset; "
      .. T("grid.event.detail", e.shed, round(e.deficit), age)
  end
  return out
end

_G["sb2_grid_view"] = sb2_grid_view
return sb2_grid_view
