-- objects/sb2_grid_monitor/sb2_grid_monitor.lua
-- Server skript monitora elektrickej siete (docs/power-grid-pipes.md 4.8, 5.4). Objekt je v engine sieti
-- iba ako "probe" (bez vyroby a odberu). Pane si pyta model cez entity message a meni triedy priority;
-- update raz za sekundu sleduje stav siete a vypadky hlasi do dennika galaxie.
-- Used by: sb2_grid_monitor.object; sb2_grid_monitor_pane.lua (world.sendEntityMessage)
-- Performance: update 1x za sekundu = jedno powerGrid.networkState; networkInfo iba pri paneli a hlaseni
-- Lua 5.1 striktne.

require("/scripts/sb2_util.lua")
require("/scripts/sb2_config.lua")
require("/scripts/sb2_fu_check.lua")
require("/scripts/sb2_grid_view.lua")
require("/scripts/sb2_grid_events.lua")
require("/scripts/sb2_host_protocol.lua")

local online = false      -- engine siet bezi a monitor je v nej registrovany
local off_key = nil       -- i18n kluc dovodu, preco nie
local events_cfg = nil

local function log(msg, level)
  local text = (("[SB2_GRID] " .. msg):gsub("%%", "%%%%"))
  if level == "error" then sb.logError(text) elseif level == "warn" then sb.logWarn(text) else sb.logInfo(text) end
end

-- Internal: zisti stav a zaregistruje probe uzol
local function connect()
  local has_api = type(powerGrid) == "table" and type(powerGrid.available) == "function"
  local available = has_api and powerGrid.available() or false
  local sok, shim = pcall(root.assetJson, sb2_grid_view.SHIM_STATUS_PATH)
  local ok, reason = sb2_grid_view.featureStatus(sok and shim or nil, has_api, available)
  if ok and not powerGrid.register({ type = "probe", conductive = true }) then
    ok, reason = false, "grid.off.disabled"
  end
  online, off_key = ok, reason
  if not ok then log("monitor inactive: " .. reason, "warn") end
end

local function networkModel()
  return sb2_grid_view.model(powerGrid.networkInfo())
end

-- Internal: hlasenie do dennika (iba fork: svet -> universe host); bez bindingu sa nic nehlasi
local function report(kind, minutes)
  if type(universe) ~= "table" or type(universe.sendOwnUniverseMessage) ~= "function" or type(world.id) ~= "function" then
    return
  end
  local model = networkModel()
  -- odpojeny monitor vyzera ako "ok" siet; to nie je obnova
  if not model.connected then return end
  local shed = 0
  for i = 1, #model.rows do
    if not model.rows[i].powered then shed = shed + 1 end
  end
  local payload = { v = 1, kind = kind, world_id = world.id(), at = world.time() }
  if kind == "restored" then
    payload.minutes = minutes
  else
    local deficit = 0
    for i = 1, #model.rows do
      if not model.rows[i].powered then deficit = deficit + model.rows[i].demand end
    end
    payload.deficit_w, payload.shed = deficit, shed
    if kind == "blackout" then payload.cause = (model.supply <= 0) and "no_supply" or "shortfall" end
  end
  universe.sendOwnUniverseMessage(sb2_host_protocol.UMSG.gridReport, payload)
end

local function handleGetInfo()
  if not online then return { ok = false, reason = off_key } end
  return { ok = true, model = networkModel() }
end

local function handleSetClass(entity_id, class, order)
  if not online then return { ok = false, reason = off_key } end
  local allowed, why = sb2_grid_view.checkSetClass(networkModel(), entity_id, class, order)
  if not allowed then return { ok = false, reason = why } end
  if not powerGrid.setClass(entity_id, class, order) then return { ok = false, reason = "grid.error.gone" } end
  return { ok = true }
end

-- Internal: chyba handlera sa vrati panelu (hlasne v logu), nikdy nezhodi objekt
local function guarded(name, fn)
  message.setHandler(name, function(_, _, ...)
    local ok, result = pcall(fn, ...)
    if ok then return result end
    log(name .. " failed: " .. tostring(result), "error")
    return { ok = false, reason = "grid.error.internal" }
  end)
end

function init()
  sb2_fu_check.assertPresent() -- tvrda zavislost na FU
  object.setInteractive(true)
  events_cfg = sb2_grid_events.loadConfig()
  storage.tracker = storage.tracker or {}
  -- casovace vydrze plati iba pocas nacitaneho sveta; otvoreny incident (incident, since) ostava
  local t = storage.tracker
  t.bad_since, t.black_since, t.good_since = nil, nil, nil
  connect()
  guarded("sb2_grid.getInfo", handleGetInfo)
  guarded("sb2_grid.setClass", handleSetClass)
end

function update(dt)
  if not online then return end
  local kind, minutes = sb2_grid_events.step(storage.tracker, events_cfg, powerGrid.networkState(), world.time())
  if kind ~= nil then
    local ok, err = pcall(report, kind, minutes)
    if not ok then log("journal report failed: " .. tostring(err), "error") end
  end
end
