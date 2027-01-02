-- mod/interface/cockpit/sb2_map_overlay.lua
-- Vrstvy mapy galaxie v navigacnej konzole (docs/galaxy-map.md 4.2). Nacita sa patchom
-- cockpit.config ZA cockpit.lua (vanilla aj FU) a iba obaluje init, update, createTooltip,
-- View.render a View.renderStars; povodne funkcie vola vzdy. S engine F14 (canvas:setLayer)
-- posle vrstvy enginu, inak kresli iba okraje uzemi cez drawRect.
-- Used by: interface/cockpit/cockpit.config (patch)
-- Performance: za frame porovnanie kamery (fallback + drawRect z hotoveho zoznamu); build iba pri
--   zmene dat, prepnuti vrstvy alebo opusteni okna; mena stanic sa doplnaju kazdych name_retry_seconds
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

require("/scripts/sb2_util.lua")
require("/scripts/sb2_config.lua")
require("/scripts/sb2_i18n.lua")
require("/scripts/sb2_fu_check.lua")
require("/scripts/sb2_host_protocol.lua")
require("/scripts/sb2_station.lua")
require("/scripts/sb2_market_view.lua")
require("/scripts/sb2_map_marks.lua")
require("/scripts/sb2_map_layers.lua")
require("/scripts/sb2_map_tooltip.lua")
require("/scripts/sb2_sectors.lua")
require("/scripts/sb2_sector_config.lua")
require("/scripts/sb2_sector_view.lua")

local PREFS_KEY = "sb2_map_prefs"
local PREFS_SCHEMA = 1
-- test mapy bez vojny vo vesmire: /run player.setProperty("sb2_map_preview", true) a znovu otvorit konzolu
local PREVIEW_KEY = "sb2_map_preview"
local BUTTON_IMAGE = "/interface/sb2/map/layerbutton.png"
local FACTIONS_CONFIG = "/configs/sb2_factions.config"
local ECONOMY_CONFIG = "/configs/sb2_faction_economy.config"
local HOVER_RANGE = 2.5 -- ako universeScreenState v cockpit.lua
local LAYER_NAMES = { sb2_map_layers.TERRITORY_LAYER, sb2_map_layers.ROUTE_LAYER, sb2_map_layers.LABEL_LAYER }

local orig_init, orig_update, orig_createTooltip = init, update, createTooltip

local ui = { disabled = false, ready = false }

local function log(level, msg)
  local fn = level == "error" and sb.logError or level == "warn" and sb.logWarn or sb.logInfo
  fn("%s", "[SB2_MAP] " .. msg)
end

-- Internal: metoda userdata canvasu bez rizika chyby pri neznamom kluci
local function canvasHas(name)
  local ok, fn = pcall(function() return View.canvas[name] end)
  return ok and type(fn) == "function"
end

local function f14Available()
  return canvasHas("setLayer")
end

local function removeLayers()
  if not ui.f14 then return end
  for _, name in ipairs(LAYER_NAMES) do
    if ui.layers[name] then
      pcall(function() View.canvas:removeLayer(name) end)
      ui.layers[name] = nil
    end
  end
end

-- Internal: chyba overlayu nikdy nezhodi konzolu; zaloguje sa hlasno a overlay sa vypne
local function guard(what, fn, ...)
  if ui.disabled then return end
  local ok, err = pcall(fn, ...)
  if not ok then
    ui.disabled = true
    log("error", what .. " failed, map layers disabled: " .. tostring(err))
    pcall(removeLayers)
  end
end

local function savePrefs()
  player.setProperty(PREFS_KEY, { schema_version = PREFS_SCHEMA, layers = ui.active })
end

local function loadPrefs()
  local active = {}
  for _, l in ipairs(ui.cfg.layers) do active[l.id] = l.default_on end
  local saved = player.getProperty(PREFS_KEY)
  if saved ~= nil then
    if type(saved) == "table" and saved.schema_version == PREFS_SCHEMA and type(saved.layers) == "table" then
      for _, l in ipairs(ui.cfg.layers) do
        if type(saved.layers[l.id]) == "boolean" then active[l.id] = saved.layers[l.id] end
      end
    else
      log("warn", PREFS_KEY .. " has an unknown format, using default layers")
    end
  end
  return active
end

local function layerAvailable(l) return l.phase <= ui.cfg.available_phase end

local function refreshButtons()
  for _, l in ipairs(ui.cfg.layers) do
    local shown = layerAvailable(l)
    widget.setVisible(l.widget, shown)
    if shown then
      local base = BUTTON_IMAGE .. ":" .. l.icon .. (ui.active[l.id] and "_on" or "_off")
      widget.setButtonImages(l.widget, { base = base, hover = BUTTON_IMAGE .. ":" .. l.icon .. "_hover", pressed = base })
    end
  end
end

local function toggle(id)
  guard("layer toggle", function()
    ui.active[id] = not ui.active[id]
    savePrefs()
    refreshButtons()
    ui.dirty = true
  end)
end

-- callbacky tlacidiel (scriptWidgetCallbacks v patchi); vrstvy fazy 2/3 maju tlacidla skryte
function sb2MapToggleFactions() toggle("factions") end
function sb2MapToggleConflicts() toggle("conflicts") end
function sb2MapToggleTrade() toggle("trade") end
function sb2MapTogglePrices() toggle("prices") end
function sb2MapToggleDanger() toggle("danger") end
function sb2MapToggleTrail() toggle("trail") end

-- ---------------------------------------------------------------------------------------------
-- Data: zrkadlo player hosta -> host (standalone) -> universe server, ako panel Frakcie
-- ---------------------------------------------------------------------------------------------
local function toHost(stage, msg, args)
  ui.req = { stage = stage, promise = world.sendEntityMessage(player.id(), msg, args) }
end

local function requestData()
  ui.since_poll = 0
  toHost("mirror", sb2_host_protocol.MSG.mirror, {})
end

local function signature(v, buf)
  if type(v) ~= "table" then
    buf[#buf + 1] = tostring(v)
    return
  end
  buf[#buf + 1] = "{"
  for _, k in ipairs(sb2_util.sortedKeys(v)) do
    buf[#buf + 1] = tostring(k)
    signature(v[k], buf)
  end
  buf[#buf + 1] = "}"
end

local function accept(reply, source)
  local buf = {}
  signature({ reply.day, reply.state, reply.stations }, buf)
  local sig = table.concat(buf)
  ui.source, ui.seq, ui.unavailable = source, reply.seq, nil
  if sig ~= ui.sig then
    ui.sig, ui.data, ui.dirty = sig, reply, true
  end
end

-- Trhove snapshoty (nedostatok v tooltipe) a konvoje ma iba zrkadlo; host/universe cesta ich nenesie
-- Internal: galakticke sektory (docs/named-sectors.md 9.4, S1): iba prvy riadok tooltipu, mapa bez vrstvy
local function acceptSectors(entries)
  ui.sectors, ui.sector_geometry = nil, nil
  local sg = entries and entries.m and entries.m.sg
  if type(sg) ~= "table" then return end
  local G = { v = sg.v, seed = sg.s, cell = sg.c, margin = sg.mg, culture_scale = sg.cs }
  if not sb2_sectors.validGeometry(G) then return end
  -- cache system -> sektor a generovane meno plati iba pre tu istu zamknutu geometriu
  local old = ui.sector_geometry_key
  ui.sector_geometry_key = tostring(G.v) .. "|" .. tostring(G.seed) .. "|" .. tostring(G.cell) .. "|" .. tostring(G.margin)
    .. "|" .. tostring(G.culture_scale)
  if old ~= ui.sector_geometry_key then ui.sector_key_cache = {} end
  ui.sector_geometry, ui.sectors = G, entries
end

-- Internal: sektor a generovane meno systemu (Voronoi + generator mien) raz na system_key, nie pri kazdom tooltipe
local function sectorOfSystem(system_key)
  local cache = ui.sector_key_cache or {}
  ui.sector_key_cache = cache
  local hit = cache[system_key]
  if hit ~= nil then return hit.id, hit end
  local id = sb2_sectors.sectorOfKey(ui.sector_geometry, system_key)
  hit = { id = id }
  if sb2_util.count(cache) >= 512 then cache = {}; ui.sector_key_cache = cache end
  cache[system_key] = hit
  return id, hit
end

local function sectorRow(system_key)
  if ui.sectors == nil then return nil end
  local id, hit = sectorOfSystem(system_key)
  if id == nil then return nil end
  local ok, text = pcall(function()
    local row = ui.sectors["sc/" .. id]
    local name = row and row.n
    if name == nil then
      if hit.name == nil then
        ui.sector_names = ui.sector_names or sb2_sector_config.loadNames()
        hit.name = sb2_sectors.displayName(nil, ui.sector_geometry, ui.sector_names, id)
      end
      name = hit.name
    end
    return sb2_sector_view.tooltipLine(name, row, sb2_i18n.t)
  end)
  if not ok then
    if not ui.logged_sector_error then
      ui.logged_sector_error = true
      log("warn", "sector tooltip line failed: " .. tostring(text))
    end
    return nil
  end
  return { text = text, color = { 255, 214, 92 } }
end

local function acceptMarket(reply)
  local convoys, day = nil, nil
  if type(reply) == "table" and reply.ok == true and type(reply.entries) == "table" then
    ui.market = sb2_map_tooltip.marketFromEntries(reply.entries, reply.economy_day)
    convoys, day = {}, reply.economy_day
    acceptSectors(reply.entries)
    for key, v in pairs(reply.entries) do
      if string.sub(key, 1, 2) == "c/" then convoys[key] = v end
    end
  else
    ui.market = nil
    acceptSectors(nil)
  end
  -- bez konvojov je podpis prazdny (den sam mapu nemeni), aby prva odpoved nespustila zbytocnu prestavbu
  local buf = {}
  if convoys and next(convoys) ~= nil then signature({ day, convoys }, buf) end
  local sig = table.concat(buf)
  if sig ~= (ui.convoy_sig or "") then
    ui.convoy_sig, ui.convoys, ui.economy_day, ui.dirty = sig, convoys, day, true
  end
end

-- ---------------------------------------------------------------------------------------------
-- Mena stanic: meno planety (celestial.planetName). Data hviezd prichadzaju asynchronne, preto sa
-- cachuje iba uspech a neuspesne id sa skusia znovu (najviac name_retry_max krat).
-- ---------------------------------------------------------------------------------------------
local function lookupName(id, coords)
  if type(celestial) ~= "table" or type(celestial.planetName) ~= "function" then return nil end
  local coordinate = sb2_market_view.stationCoordinate(id)
  if coordinate == nil and type(coords) == "table" then
    coordinate = { location = { coords[1], coords[2], coords[3] }, planet = 0, satellite = 0 }
  end
  if coordinate == nil then return nil end
  local ok, name = pcall(celestial.planetName, coordinate)
  if not ok then return nil end
  return sb2_map_marks.cleanName(name)
end

local function stationName(id, coords)
  local name = ui.names[id]
  if name then return name end
  local pending = ui.pending_names[id]
  if pending then
    pending.coords = pending.coords or coords -- tooltip sa pyta bez suradnic, build ich doplni
    return nil
  end
  name = lookupName(id, coords)
  if name then ui.names[id] = name else ui.pending_names[id] = { coords = coords, tries = 1 } end
  return name
end

local function retryNames(dt)
  ui.since_names = ui.since_names + dt
  if ui.since_names < ui.cfg.name_retry_seconds then return end
  ui.since_names = 0
  for id, p in pairs(ui.pending_names) do
    if p.tries < ui.cfg.name_retry_max then
      p.tries = p.tries + 1
      local name = lookupName(id, p.coords)
      if name then
        ui.names[id], ui.pending_names[id], ui.dirty = name, nil, true
      end
    end
  end
end

local function unavailable(reason)
  if ui.unavailable ~= reason then log("info", "galaxy data not available: " .. tostring(reason)) end
  ui.unavailable, ui.source, ui.data, ui.sig, ui.built = reason or "unknown", nil, nil, nil, nil
  ui.market, ui.convoys, ui.convoy_sig = nil, nil, nil
  acceptSectors(nil)
  removeLayers()
end

local function onReply(stage, promise)
  local ok = promise:succeeded()
  local reply = ok and promise:result() or nil
  local good = type(reply) == "table" and reply.ok == true
  local reason = type(reply) == "table" and reply.reason or (not ok and promise:error()) or "no_reply"
  if stage == "market" then
    acceptMarket(reply)
  elseif stage == "seq" then
    if not good or reply.seq ~= ui.seq then requestData() end
  elseif stage == "mirror" then
    if good then
      accept(reply, "mirror")
      toHost("market", sb2_host_protocol.MSG.mirrorKeys, { prefixes = { "s/", "c/", "sc/", "m" } })
    else
      ui.market, ui.convoys, ui.convoy_sig = nil, nil, nil
      acceptSectors(nil)
      toHost("host", sb2_host_protocol.MSG.factions, {})
    end
  elseif stage == "host" then
    if good then
      if not ui.logged_no_convoys then
        ui.logged_no_convoys = true
        log("info", "no mirror: convoys, raids and market rows are not on the map")
      end
      accept(reply, "host")
    elseif reason == sb2_host_protocol.REASON_USE_UNIVERSE and type(universe) == "table"
        and type(universe.sendServerUniverseMessage) == "function" then
      ui.req = { stage = "universe", promise = universe.sendServerUniverseMessage(sb2_host_protocol.UMSG.factions, {}) }
    else
      unavailable(reason)
    end
  else
    if good then accept(reply, "universe") else unavailable(reason) end
  end
end

local function pollData(dt)
  if ui.req then
    if ui.req.promise:finished() then
      local req = ui.req
      ui.req = nil
      onReply(req.stage, req.promise)
    end
    return
  end
  ui.since_poll = ui.since_poll + dt
  if ui.source == "mirror" then
    -- iba zisti seq zrkadla; cely pohlad sa prenasa az pri zmene
    if ui.since_poll >= ui.cfg.poll_seconds then
      ui.since_poll = 0
      toHost("seq", sb2_host_protocol.MSG.mirrorKeys, { prefixes = { "m" } })
    end
  elseif ui.since_poll >= ui.cfg.request_refresh_seconds then
    requestData()
  end
end

-- Internal: nahlad (PREVIEW_KEY) nad skutocnymi hviezdami, akonahle ich konzola nacita
local function loadPreview()
  local systems = View.stars and View.stars.systems
  if systems == nil or next(systems) == nil then return end
  local preview = sb2_map_marks.preview(systems, View.universeCamera.position, ui.fcfg)
  if preview == nil then return end
  ui.data, ui.convoys, ui.economy_day, ui.dirty = preview.view, preview.convoys, preview.economy_day, true
  log("warn", "PREVIEW data on the map (not the real galaxy, nothing is saved); turn off with /run "
    .. "player.setProperty(\"" .. PREVIEW_KEY .. "\", nil) and reopen the console")
end

-- ---------------------------------------------------------------------------------------------
-- Vrstvy
-- ---------------------------------------------------------------------------------------------
local function visibleNow()
  local cam = View.universeCamera
  -- iba pohlad na hviezdokopu v jeho mierke; pri prechode do systemu sa vrstvy skryju
  return View.drawStars == true and math.abs(cam.scale - ui.nominal_scale) < 1e-6
end

local function logMeasurement(calls, dropped)
  if ui.logged_calls == nil or calls >= ui.logged_calls + 50 then
    ui.logged_calls = calls
    local s = ui.built.stats
    log("info", string.format("fallback (no F14): %d drawRect calls per frame, %d border segments, build %s ms",
      calls, s.segments, s.ms and string.format("%.1f", s.ms) or "?"))
  end
  if dropped > 0 and not ui.logged_capped then
    ui.logged_capped = true
    log("warn", "fallback draw call limit " .. ui.cfg.fallback_max_calls .. " reached, " .. dropped
      .. " border segments not drawn (war borders are drawn first)")
  end
end

local function applyF14(built)
  local present = {}
  for _, layer in ipairs(built.layers) do
    View.canvas:setLayer(layer.name, layer.spec)
    present[layer.name] = true
    ui.layers[layer.name] = true
  end
  for _, name in ipairs(LAYER_NAMES) do
    if ui.layers[name] and not present[name] then
      View.canvas:removeLayer(name)
      ui.layers[name] = nil
    end
  end
  if not ui.logged_f14 and built.stats.cells > 0 then
    ui.logged_f14 = true
    log("info", string.format("engine canvas layers (F14): %d cells, %d rings, %d labels, %d lines, %d dots, "
      .. "%d names hidden, build %s ms",
      built.stats.cells, built.stats.rings, built.stats.labels, built.stats.lines, built.stats.dots,
      built.stats.names_hidden,
      built.stats.ms and string.format("%.1f", built.stats.ms) or "?"))
  end
end

local function rebuild(position)
  local half = { ui.size[1] / 2 / ui.nominal_scale, ui.size[2] / 2 / ui.nominal_scale }
  local window = { position[1] - 2 * half[1], position[2] - 2 * half[2],
    position[1] + 2 * half[1], position[2] + 2 * half[2] }
  -- kotva pri kamere: engine F14 drzi polohy vo float32/int32, suradnice galaxie su az 2^31
  local built = sb2_map_layers.build(ui.data, nil, ui.cfg, { active = ui.active, fcfg = ui.fcfg,
    translate = sb2_i18n.t, window = window, scale = ui.nominal_scale,
    anchor = sb2_map_layers.layerAnchor(position, ui.cfg.cell_units),
    convoys = ui.convoys, economy_day = ui.economy_day, station_name = stationName })
  if built.stats.stations_without_coords > 0 and not ui.logged_no_coords then
    ui.logged_no_coords = true
    log("warn", built.stats.stations_without_coords .. " station(s) without world_coords are not on the map")
  end
  if (built.stats.convoys_bad > 0 or built.stats.routes_hidden > 0) and not ui.logged_convoys then
    ui.logged_convoys = true
    log("warn", "convoys: " .. built.stats.convoys_bad .. " broken record(s), " .. built.stats.routes_hidden
      .. " line(s)/dot(s) over the engine limit are not drawn")
  end
  ui.built, ui.center, ui.half = built, { position[1], position[2] }, half
  ui.dirty, ui.since_build, ui.rects, ui.marks, ui.shown, ui.camera = false, 0, nil, nil, nil, nil
  if ui.f14 then
    local ok, err = pcall(applyF14, built)
    if not ok then
      log("error", "engine canvas layers failed, using the Lua fallback: " .. tostring(err))
      removeLayers()
      ui.f14 = false
    end
  end
end

-- Internal: pred kazdym View:render; lacne porovnania, prestavba iba ked treba
local function sync(dt)
  ui.since_build = ui.since_build + dt
  local visible = visibleNow()
  local cam = View.universeCamera
  if visible and ui.preview and not ui.data then loadPreview() end
  if visible and ui.data then
    local moved_out = ui.built and (math.abs(cam.position[1] - ui.center[1]) > ui.half[1] * 0.9
      or math.abs(cam.position[2] - ui.center[2]) > ui.half[2] * 0.9)
    if ui.dirty or not ui.built or (moved_out and ui.since_build >= ui.cfg.rebuild_seconds) then
      rebuild(cam.position)
    end
  end
  if ui.f14 then
    if ui.shown ~= visible then
      ui.shown = visible
      for name in pairs(ui.layers) do View.canvas:setLayerVisible(name, visible) end
    end
    local x, y = cam.position[1], cam.position[2]
    if visible and next(ui.layers) ~= nil and (ui.camera == nil or ui.camera[1] ~= x or ui.camera[2] ~= y) then
      ui.camera = { x, y }
      local t = sb2_map_layers.layerTransform(cam.position, ui.built.anchor, cam.scale, ui.size)
      ui.transform = t
      for name in pairs(ui.layers) do View.canvas:setLayerTransform(name, t) end
    end
  end
end

-- Internal: fallback trasy, bodky a kruhy (pod hviezdami); texty sa kreslia az po nich
local function prepareMarks(cam)
  if ui.marks and ui.marks_camera and ui.marks_camera[1] == cam.position[1] and ui.marks_camera[2] == cam.position[2] then
    return ui.marks
  end
  ui.marks_camera = { cam.position[1], cam.position[2] }
  local dropped
  ui.marks, dropped = sb2_map_marks.screenMarks(ui.built.fallback.marks, cam.position, cam.scale, ui.size,
    ui.cfg.fallback_max_calls)
  if dropped > 0 and not ui.logged_marks_capped then
    ui.logged_marks_capped = true
    log("warn", "fallback draw call limit reached, " .. dropped .. " mark(s) not drawn")
  end
  return ui.marks
end

local function drawFallbackTexts()
  if ui.f14 or not ui.built or not ui.can_text or not visibleNow() then return end
  local canvas, texts = View.canvas, prepareMarks(View.universeCamera).texts
  for i = 1, #texts do
    local t = texts[i]
    canvas:drawText(t.text, { position = t.position, horizontalAnchor = "left", verticalAnchor = "mid" }, 7, t.color)
  end
end

-- Internal: fallback okraje, volane pred povodnym renderStars (hviezdy ostanu nad nimi)
local function drawFallback()
  if ui.f14 or not ui.built or not visibleNow() then return end
  local cam = View.universeCamera
  local x, y = cam.position[1], cam.position[2]
  if ui.rects == nil or ui.camera == nil or ui.camera[1] ~= x or ui.camera[2] ~= y then
    ui.camera = { x, y }
    local f = ui.built.fallback
    local dropped
    ui.rects, dropped = sb2_map_layers.screenRects(f.segments, f.colors, cam.position, cam.scale, ui.size,
      ui.cfg.fallback_max_calls)
    logMeasurement(#ui.rects, dropped)
  end
  local canvas, rects = View.canvas, ui.rects
  for i = 1, #rects do canvas:drawRect(rects[i].rect, rects[i].color) end
  local marks = prepareMarks(cam)
  for i = 1, #marks.lines do
    local l = marks.lines[i]
    if ui.can_line then canvas:drawLine(l.from, l.to, l.color, l.width) end
  end
  for i = 1, #marks.rects do canvas:drawRect(marks.rects[i].rect, marks.rects[i].color) end
end

local function fmtVec(v)
  if type(v) ~= "table" then return tostring(v) end
  return string.format("(%.2f, %.2f)", tonumber(v[1]) or 0 / 0, tonumber(v[2]) or 0 / 0)
end

-- Internal: jeden diagnosticky riadok za otvorenie konzoly (prvy frame s vrstvou uzemia v pohlade
-- na galaxiu): kamera, kotva, transform, bunky na obrazovke, ci prebehol drawLayer a stav rastra v engine
local function logLayerCheck(drew)
  if ui.logged_check or not ui.f14 or not ui.layers[sb2_map_layers.TERRITORY_LAYER] or ui.built == nil then return end
  ui.logged_check = true
  local cam = View.universeCamera
  local t = ui.transform or {}
  local stats_text = "n/a"
  local ok, st = pcall(function() return View.canvas:layerStats(sb2_map_layers.TERRITORY_LAYER) end)
  if ok and type(st) == "table" then
    stats_text = string.format("raster %s at %s scale %s, visible %s, z %s", fmtVec(st.rasterSize), fmtVec(st.rasterOrigin),
      tostring(st.rasterScale), tostring(st.visible), tostring(st.z))
  elseif not ok then
    stats_text = "layerStats failed: " .. tostring(st)
  end
  log("info", string.format("layer check: camera %s scale %s, anchor %s, transform origin %s scale %s offset %s, "
    .. "cells %d, on screen %d, drawLayer %s, engine %s",
    fmtVec(cam.position), tostring(cam.scale), fmtVec(ui.built.anchor), fmtVec(t.origin), tostring(t.scale),
    fmtVec(t.offset), ui.built.stats.cells,
    sb2_map_layers.visibleCells(ui.built, cam.position, cam.scale, ui.size),
    drew and "yes" or (ui.has_draw_layer and "no (not reached)" or "no (engine has no drawLayer, z = under)"),
    stats_text))
end

local function setup()
  sb2_fu_check.assertPresent()
  local missing = {}
  if type(View) ~= "table" then
    missing[#missing + 1] = "View"
  else
    for _, name in ipairs({ "render", "renderStars", "scale" }) do
      if type(View[name]) ~= "function" then missing[#missing + 1] = "View." .. name end
    end
    if View.canvas == nil or type(View.universeCamera) ~= "table" then missing[#missing + 1] = "View.canvas/universeCamera" end
  end
  if type(closestSystemInRange) ~= "function" then missing[#missing + 1] = "closestSystemInRange" end
  if type(View) == "table" then
    for _, name in ipairs({ "toUniverse", "mousePosition" }) do
      if type(View[name]) ~= "function" then missing[#missing + 1] = "View." .. name end
    end
  end
  if type(orig_createTooltip) ~= "function" then missing[#missing + 1] = "createTooltip" end
  if type(orig_update) ~= "function" then missing[#missing + 1] = "update" end
  if #missing > 0 then
    ui.disabled = true
    log("error", "cockpit API changed: " .. table.concat(missing, ", ") .. " missing, map layers disabled")
    return
  end
  ui.cfg = sb2_map_layers.validateConfig(sb2_config.load(config.getParameter("sb2Map")))
  ui.fcfg = sb2_config.load(FACTIONS_CONFIG)
  -- bez configu ekonomiky tooltip iba neukaze percenta pri blokade a vojne
  local ok, economy = pcall(sb2_config.load, ECONOMY_CONFIG)
  if not ok then log("warn", "price effects not shown: " .. tostring(economy)) end
  ui.effects = sb2_map_tooltip.priceEffects(ok and economy or nil)
  sb2_i18n.load(nil)
  ui.active = loadPrefs()
  ui.size = widget.getSize("consoleScreenCanvas")
  ui.nominal_scale = View:scale("universe", "universe")
  ui.f14 = f14Available()
  ui.has_draw_layer = ui.f14 and canvasHas("drawLayer")
  ui.can_line, ui.can_text = canvasHas("drawLine"), canvasHas("drawText")
  ui.layers, ui.since_build, ui.since_poll, ui.since_names = {}, 0, 0, 0
  ui.names, ui.pending_names = {}, {}
  ui.preview = player.getProperty(PREVIEW_KEY) == true
  if not ui.f14 then
    log("info", "engine has no canvas layers (F14): Lua fallback, contested checker pattern is not drawn"
      .. (ui.can_line and "" or ", no drawLine (no routes)") .. (ui.can_text and "" or ", no drawText (no names)"))
  end

  local orig_render, orig_stars = View.render, View.renderStars
  View.render = function(self, dt)
    guard("map sync", sync, dt)
    return orig_render(self, dt)
  end
  View.renderStars = function(self, args, dt)
    guard("map draw", drawFallback)
    -- F14 drawLayer (fork 699d3a52): uzemie medzi hmlovinu a hviezdy; bez neho ostava z = "under"
    guard("map layer", function()
      local c = View.canvas
      local drew = false
      if ui.f14 and ui.has_draw_layer and ui.layers[sb2_map_layers.TERRITORY_LAYER] and visibleNow() then
        c:drawLayer(sb2_map_layers.TERRITORY_LAYER)
        drew = true
      end
      if ui.f14 and visibleNow() then logLayerCheck(drew) end
    end)
    orig_stars(self, args, dt)
    -- trasy medzi hviezdy a neskorsie kresby konzoly (lod, vyber); stitky ostavaju z = "over"
    guard("map routes", function()
      if ui.f14 and ui.has_draw_layer and ui.layers[sb2_map_layers.ROUTE_LAYER] and visibleNow() then
        View.canvas:drawLayer(sb2_map_layers.ROUTE_LAYER)
      end
      drawFallbackTexts()
    end)
  end

  refreshButtons()
  ui.ready = true
  if not ui.preview then requestData() end
end

function init()
  if orig_init then orig_init() end
  guard("init", setup)
end

function update(dt)
  if orig_update then orig_update(dt) end
  if ui.ready then
    if not ui.preview then guard("data poll", pollData, dt) end
    guard("station names", retryNames, dt)
  end
end

-- Internal: tooltip nasich tlacidiel; nil = nie sme nad nimi
local function buttonTooltip(position)
  local child = widget.getChildAt(position)
  for _, l in ipairs(ui.cfg.layers) do
    if layerAvailable(l) and child == "." .. l.widget then
      local name = sb2_i18n.t("map.layer." .. l.id)
      if ui.unavailable then return name .. ": " .. sb2_i18n.t("map.unavailable") end
      local text = name .. ": " .. sb2_i18n.t(ui.active[l.id] and "map.on" or "map.off")
      local key = "map.hint." .. l.id
      local hint = sb2_i18n.t(key)
      if hint ~= key then text = text .. " - " .. hint end
      if ui.preview then text = text .. " " .. sb2_i18n.t("map.preview") end
      return text
    end
  end
  return nil
end

-- Internal: vanilla tooltip hviezdy doplneny o riadky SB2; ine tooltipy vracia bez zmeny
local function systemTooltip(tip, position)
  if type(tip) ~= "table" or not (tip.background and tip.name and tip.type and tip.explored) then return tip end
  if ui.built == nil or not visibleNow() or widget.getChildAt(position) ~= ".consoleScreenCanvas" then return tip end
  local system = closestSystemInRange(View:toUniverse(View:mousePosition()), View.stars.systems, HOVER_RANGE)
  if system == nil then return tip end
  local key = sb2_station.systemKey(system.location)
  local rows = sb2_map_tooltip.rows(ui.built, key, { active = ui.active,
    fcfg = ui.fcfg, cfg = ui.cfg, translate = sb2_i18n.t, effects = ui.effects, market = ui.market,
    station_name = stationName })
  local sector_row = sectorRow(key)
  if sector_row ~= nil then
    table.insert(rows, 1, sector_row)
    while #rows > ui.cfg.tooltip_max_rows do rows[#rows] = nil end
  end
  return sb2_map_tooltip.extend(tip, rows, ui.cfg)
end

-- Internal: tooltip trasy konvoja, iba nad mapou tam, kde konzola sama ziadny nema
local function routeTooltip(position)
  if ui.built == nil or not ui.active.trade or not visibleNow()
      or widget.getChildAt(position) ~= ".consoleScreenCanvas" then return nil end
  local at = View:toUniverse(View:mousePosition())
  local route = sb2_map_marks.routeAt(ui.built.routes, at[1], at[2], ui.cfg.route_hover_units)
  if route == nil then return nil end
  return sb2_map_tooltip.panel(sb2_map_tooltip.routeRows(route, { fcfg = ui.fcfg, cfg = ui.cfg,
    translate = sb2_i18n.t, station_name = stationName }), ui.cfg)
end

function createTooltip(position)
  local live = ui.ready and not ui.disabled
  if live then
    local ok, tip = pcall(buttonTooltip, position)
    if ok and tip then return tip end
    if not ok then guard("tooltip", error, tip) end
  end
  local tip = nil
  if orig_createTooltip then tip = orig_createTooltip(position) end
  if live and not ui.disabled then
    local ok, extended = pcall(systemTooltip, tip, position)
    if ok and extended ~= nil then return extended end
    if not ok then
      guard("system tooltip", error, extended)
    else
      local rok, panel = pcall(routeTooltip, position)
      if rok then return panel end
      guard("route tooltip", error, panel)
    end
  end
  return tip
end
