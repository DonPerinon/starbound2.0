-- mod/tests/sb2_map_overlay_test.lua – glue vrstiev mapy v navigacnej konzole so stubmi enginu:
-- obalenie cockpit funkcii, retaz zrkadlo -> host -> universe, fallback drawRect, F14 cesta.
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local real_require = require
require = function(name)
  local module = string.match(name, "^/scripts/(.-)%.lua$")
  return real_require(module or name)
end
local proto = require("sb2_host_protocol")
local faction_state = require("sb2_faction_state")
local panel = require("sb2_faction_panel")

local logs = {}
local function logger(level) return function(fmt, ...) logs[#logs + 1] = level .. " " .. string.format(fmt, ...) end end
sb = { logInfo = logger("info"), logWarn = logger("warn"), logError = logger("error") }
root = { assetExists = function() return true end, assetJson = function(p) return SB2_TEST_CONFIGS[p] end }
local function logged(part)
  local n = 0
  for _, l in ipairs(logs) do if l:find(part, 1, true) then n = n + 1 end end
  return n
end

local function promise(result, ok)
  return { finished = function() return true end, succeeded = function() return ok ~= false end,
    result = function() return result end, error = function() return "no handler" end }
end

local function demoReply()
  local fcfg = SB2_TEST_CONFIGS["/configs/sb2_factions.config"]
  local state, stations = panel.buildDemo(fcfg)
  return { ok = true, day = state.day, state = state, stations = stations }
end

-- spusti cerstvy overlay nad stubmi; opts = { f14, replies = { [msg] = fn(args) }, universe, no_view }
local function open(opts)
  logs = {}
  local env = { visible = {}, images = {}, sent = {}, rects = {}, layers = {}, layer_visible = {}, transforms = 0,
    props = opts.props or {}, drawn = {}, orig = { init = 0, update = 0, tooltip = 0, render = 0, stars = 0 }, child = nil }
  local canvas = { drawRect = function(_, rect, color) env.rects[#env.rects + 1] = { rect, color } end }
  if opts.f14 then
    canvas.setLayer = function(_, name, spec) env.layers[name] = spec end
    canvas.setLayerTransform = function(_, _, tr) env.transforms = env.transforms + 1; env.transform = tr end
    canvas.setLayerVisible = function(_, name, v) env.layer_visible[name] = v end
    canvas.removeLayer = function(_, name) env.layers[name] = nil end
    if opts.draw_layer ~= false then
      canvas.drawLayer = function(_, name) env.drawn[#env.drawn + 1] = name end
    end
    canvas.layerStats = function(_, name)
      return { rasterSize = { 108, 108 }, rasterOrigin = { -54, -54 }, rasterScale = 3, visible = env.layer_visible[name], z = "under" }
    end
  end
  View = nil
  if not opts.no_view then
    View = { canvas = canvas, universeCamera = { position = { 2, 2 }, scale = 3 }, drawStars = true, stars = {},
      scale = function() return 3 end,
      toUniverse = function(_, p) return p end, mousePosition = function() return { 0, 0 } end,
      renderStars = function() env.orig.stars = env.orig.stars + 1 end,
      render = function(self, dt)
        env.orig.render = env.orig.render + 1
        env.rects = {}
        if self.drawStars then self:renderStars(self.stars, dt) end
      end }
  end
  init = function() env.orig.init = env.orig.init + 1 end
  update = function(dt) env.orig.update = env.orig.update + 1; if View then View:render(dt) end end
  createTooltip = function()
    env.orig.tooltip = env.orig.tooltip + 1
    if env.no_tip then return nil end -- prazdne miesto mapy: View:tooltip vracia nil
    return env.tip or "vanilla"
  end
  closestSystemInRange = function() return env.hover end
  config = { getParameter = function(k) if k == "sb2Map" then return "/configs/sb2_map.config" end end }
  widget = { getSize = function() return { 394, 321 } end, setVisible = function(n, v) env.visible[n] = v end,
    setButtonImages = function(n, i) env.images[n] = i end, getChildAt = function() return env.child end }
  player = { id = function() return 7 end, getProperty = function(k) return env.props[k] end,
    setProperty = function(k, v) env.props[k] = v end }
  world = { sendEntityMessage = function(_, msg, args)
    env.sent[#env.sent + 1] = msg
    local reply = opts.replies and opts.replies[msg]
    if reply == nil then return promise(nil, false) end
    return promise(reply(args))
  end }
  universe = opts.universe
  dofile("mod/interface/cockpit/sb2_map_overlay.lua")
  init()
  env.frame = function(n) for _ = 1, n or 1 do update(1 / 60) end end
  return env
end

-- 1) zrkadlo, bez F14: fallback okraje, povodne funkcie volane
local seq = 5
local replies = {
  [proto.MSG.mirror] = function() local r = demoReply(); r.source = "mirror"; r.seq = seq; return r end,
  [proto.MSG.mirrorKeys] = function() return { ok = true, seq = seq, entries = {} } end,
}
local e = open({ replies = replies })
e.frame(3)
t.check(e.orig.init == 1 and e.orig.update == 3 and e.orig.render == 3 and e.orig.stars == 3, "wraps call the originals")
t.check(#e.rects > 0, "fallback: territory borders drawn with drawRect (" .. #e.rects .. " calls per frame)")
t.check(logged("drawRect calls per frame") == 1, "fallback: call count logged once")
t.check(e.visible.sb2LayerFactions == true and e.visible.sb2LayerConflicts == true and e.visible.sb2LayerTrade == true
  and e.visible.sb2LayerPrices == false and e.visible.sb2LayerDanger == false, "buttons: only implemented layers are shown")
t.check(e.images.sb2LayerFactions.base == "/interface/sb2/map/layerbutton.png:factions_on", "buttons: on image")
t.check(logged("error ") == 0, "no errors")
local before = #e.sent
e.frame(200)
local polls, fetches = 0, 0
for i = before + 1, #e.sent do
  if e.sent[i] == proto.MSG.mirrorKeys then polls = polls + 1 end
  if e.sent[i] == proto.MSG.mirror then fetches = fetches + 1 end
end
t.check(polls >= 1 and polls <= 2 and fetches == 0, "mirror: unchanged seq only polls, no full view transfer")
seq = 6
e.frame(200)
local full = 0
for i = before + 1, #e.sent do if e.sent[i] == proto.MSG.mirror then full = full + 1 end end
t.check(full == 1, "mirror: new seq fetches the view again")

-- pohlad na system: nic sa nekresli
View.drawStars = false
e.frame(1)
t.check(#e.rects == 0, "fallback: nothing outside the universe view")
View.drawStars = true
View.universeCamera.scale = 300
e.frame(1)
t.check(#e.rects == 0, "fallback: nothing during zoom transitions")
View.universeCamera.scale = 3

-- tooltip a prepinac
e.child = ".sb2LayerFactions"
t.check(createTooltip({ 0, 0 }) == "Factions: on - territories and faction names", "tooltip: layer button")
e.child = ".consoleScreenCanvas"
t.check(createTooltip({ 0, 0 }) == "vanilla", "tooltip: everything else goes to the cockpit")
sb2MapToggleFactions()
e.frame(1)
t.check(e.props.sb2_map_prefs.layers.factions == false and e.props.sb2_map_prefs.schema_version == 1, "prefs: saved per player")
t.check(#e.rects > 0 and e.images.sb2LayerFactions.base:find("factions_off", 1, true) ~= nil, "factions off: only war borders remain")
sb2MapToggleConflicts()
e.frame(1)
t.check(#e.rects == 0, "both off: nothing drawn")

-- tooltip hviezdy: riadky SB2 a nedostatok zo zrkadla
local function starTip()
  return { background = { fileBody = "x" }, name = { position = { 64, 3 } }, type = { position = { 4, 21 } },
    explored = { position = { 124, 21 } } }
end
local tip_replies = {
  [proto.MSG.mirror] = replies[proto.MSG.mirror],
  [proto.MSG.mirrorKeys] = function(args)
    if args.prefixes[1] == "s/" then
      return { ok = true, economy_day = 3, entries = { ["s/demo_apex_hub"] = { d = 3, p = { ore = 0.2 } } } }
    end
    return { ok = true, seq = seq, entries = {} }
  end,
}
e = open({ replies = tip_replies })
e.frame(3)
e.child = ".consoleScreenCanvas"
e.hover, e.tip = { location = { 1, 1, 1 } }, starTip()
local shown = createTooltip({ 0, 0 })
local values = {}
for k, v in pairs(shown) do if k:find("sb2_row", 1, true) == 1 then values[#values + 1] = v.value end end
local all = table.concat(values, " | ")
t.check(#values >= 2 and all:find("Shortage", 1, true) ~= nil and shown.name.position[2] > 3,
  "system tooltip: SB2 rows with a shortage from the mirror (" .. all .. ")")
e.hover = { location = { 900, 900, 1 } }
t.check(createTooltip({ 0, 0 }) == e.tip, "system tooltip: unknown system stays vanilla")
e.hover = { location = { 1, 1, 1 } }
View.drawStars = false
t.check(createTooltip({ 0, 0 }) == e.tip, "system tooltip: only in the universe view")
View.drawStars = true
closestSystemInRange = function() error("boom") end
t.check(createTooltip({ 0, 0 }) == e.tip and logged("system tooltip failed") == 1,
  "system tooltip: an error keeps the vanilla tooltip")

-- tooltip hviezdy so sektormi: sektor a generovane meno systemu sa pocitaju raz na system_key
do
  local sectors = require("sb2_sectors")
  local scfg = require("sb2_sector_config").load()
  local G = sectors.newGeometry("overlay", scfg.geometry)
  local sec_replies = {
    [proto.MSG.mirror] = replies[proto.MSG.mirror],
    [proto.MSG.mirrorKeys] = function(args)
      if args.prefixes[1] == "s/" then
        return { ok = true, economy_day = 3, entries = { ["s/demo_apex_hub"] = { d = 3, p = { ore = 0.2 } },
          m = { sg = { v = G.v, s = G.seed, c = G.cell, mg = G.margin, cs = G.culture_scale } } } }
      end
      return { ok = true, seq = seq, entries = {} }
    end,
  }
  local es = open({ replies = sec_replies })
  es.frame(3)
  es.child = ".consoleScreenCanvas"
  es.hover, es.tip = { location = { 1, 1, 1 } }, starTip()
  local real, calls = sectors.sectorOfKey, 0
  sectors.sectorOfKey = function(...) calls = calls + 1; return real(...) end
  local first = createTooltip({ 0, 0 })
  createTooltip({ 0, 0 }); createTooltip({ 0, 0 })
  sectors.sectorOfKey = real
  local rows = {}
  for k, v in pairs(first) do if k:find("sb2_row", 1, true) == 1 then rows[#rows + 1] = v.value end end
  local name = sectors.displayName(nil, G, require("sb2_sector_config").loadNames(), real(G, "system_1_1_1"))
  t.check(table.concat(rows, " | "):find(name, 1, true) ~= nil, "system tooltip: sector line with the generated name")
  t.check(calls == 1, "system tooltip: sector of a system is computed once per system key (" .. calls .. " calls)")
end

-- 2) F14: vrstvy v engine, ziadne drawRect, transform iba pri pohybe
e = open({ f14 = true, replies = replies })
e.frame(2)
t.check(e.layers.sb2_territory ~= nil and e.layers.sb2_labels ~= nil and #e.rects == 0, "F14: layers set, no drawRect")
t.check(e.transform.scale == 3 and e.transform.offset[1] == 197 and e.transform.origin[1] == 0, "F14: transform matches View:uToScreen")
t.check(#e.drawn >= 1 and e.drawn[1] == "sb2_territory", "F14: territory drawn via drawLayer every universe frame")
t.check(logged("layer check: camera (2.00, 2.00) scale 3, anchor (2.00, 2.00), transform origin (0.00, 0.00)") == 1
  and logged("drawLayer yes") == 1 and logged("raster (108.00, 108.00)") == 1, "F14: one diagnostic line per open")
local moves = e.transforms
e.frame(10)
t.check(e.transforms == moves, "F14: no calls while the camera rests")
View.universeCamera.position = { 3, 2 }
e.frame(1)
t.check(e.transforms == moves + 2, "F14: one transform per layer when the camera moves")
View.drawStars = false
e.frame(1)
t.check(e.layer_visible.sb2_territory == false and e.layer_visible.sb2_labels == false, "F14: hidden in the system view")
View.drawStars = true
e.frame(1)
t.check(e.layer_visible.sb2_territory == true, "F14: shown again")
sb2MapToggleConflicts()
e.frame(1)
local event_texts = 0
for _, l in ipairs((e.layers.sb2_labels or { labels = {} }).labels) do
  local text = l.lines[1][1]
  if text:find("blockade", 1, true) or text:find("WAR ", 1, true) then event_texts = event_texts + 1 end
end
t.check(event_texts == 0 and e.layers.sb2_territory.rings == nil, "F14: conflicts off removes event labels and rings")

-- F14 na skutocnych suradniciach galaxie (|x| ~ 9e8): engine float32/int32 nesmie dostat absolutne polohy
local FAR_X, FAR_Y = -892964345, -59075223
local far_replies = {
  [proto.MSG.mirror] = function()
    local r = demoReply(); r.source = "mirror"; r.seq = seq
    for _, st in ipairs(r.stations) do
      st.world_coords = { st.world_coords[1] + FAR_X, st.world_coords[2] + FAR_Y, st.world_coords[3] }
    end
    return r
  end,
  [proto.MSG.mirrorKeys] = replies[proto.MSG.mirrorKeys],
}
e = open({ f14 = true, replies = far_replies })
View.universeCamera.position = { FAR_X + 2, FAR_Y + 2 }
e.frame(2)
local fs = e.layers.sb2_territory
local max_px = 0
for _, v in ipairs({ fs.cells.origin[1], fs.cells.origin[2], e.transform.origin[1], e.transform.origin[2] }) do
  max_px = math.max(max_px, math.abs(v * 3))
end
t.check(fs ~= nil and max_px < 2 ^ 23, "far galaxy: layer and transform positions stay small (" .. max_px .. " px)")
-- obrazovkova poloha bunky podla vzorca enginu = View:uToScreen absolutnej polohy
local function round(v) return math.floor(v + 0.5) end
local px = round(fs.cells.origin[1] * 3) + round(e.transform.offset[1] - e.transform.origin[1] * 3)
local abs_origin = (fs.cells.origin[1] + FAR_X + 2 - e.transform.origin[1])
t.check(px == round((abs_origin - View.universeCamera.position[1]) * 3 + 197), "far galaxy: engine px equals View:uToScreen")
t.check(logged("on screen 0") == 0 and logged("layer check") == 1, "far galaxy: territory cells are on screen")
-- bez drawLayer: diagnostika to povie
e = open({ f14 = true, replies = replies, draw_layer = false })
e.frame(2)
t.check(#e.drawn == 0 and logged("no (engine has no drawLayer, z = under)") == 1, "no drawLayer: logged in the layer check")

-- F14 chyba -> fallback
e = open({ f14 = true, replies = replies })
View.canvas.setLayer = function() error("limit") end
e.frame(2)
t.check(#e.rects > 0 and logged("engine canvas layers failed") == 1, "F14 error: logged and Lua fallback used")

-- 3) bez zrkadla: host, potom universe
local asked = {}
e = open({ replies = { [proto.MSG.factions] = function() return { ok = false, reason = proto.REASON_USE_UNIVERSE } end },
  universe = { sendServerUniverseMessage = function(msg) asked[#asked + 1] = msg; return promise(demoReply()) end } })
e.frame(5)
t.check(asked[1] == proto.UMSG.factions and #e.rects > 0, "no mirror: host, then the universe request path")

-- 4) ziadne data: mapa bez vrstiev, tlacidla povedia preco
e = open({})
e.frame(5)
e.child = ".sb2LayerConflicts"
t.check(#e.rects == 0 and createTooltip({ 0, 0 }) == "Conflicts: Galaxy data is not available" and logged("error ") == 0,
  "unavailable: no layers, tooltip says so, no error")

-- 5) zmenene API konzoly
e = open({ no_view = true })
e.frame(2)
t.check(logged("cockpit API changed: View missing") == 1 and #e.sent == 0 and e.orig.update == 2,
  "API changed: one loud error, console keeps working")

-- 6) chyba dat nezhodi konzolu
e = open({ replies = { [proto.MSG.mirror] = function() return { ok = true, seq = 1, day = 1, state = {}, stations = {} } end } })
e.frame(5)
t.check(logged("map layers disabled") == 1 and e.orig.update == 5 and e.orig.render == 5, "bad data: logged once, console keeps working")

-- 7) konvoje, mena planet a hover trasy
local ids = { "CelestialWorld_0_0_0_1", "CelestialWorld_12_0_0_2_1" }
local function tradeReply()
  local r = demoReply(); r.source = "mirror"; r.seq = seq
  r.stations = { { station_id = ids[1], world_coords = { 0, 0, 0 } }, { station_id = ids[2], world_coords = { 12, 0, 0 } } }
  r.state.influence = { [ids[1]] = { apex = 0.7 }, [ids[2]] = { human = 0.7 } }
  r.state.events = {}
  return r
end
local trade_replies = {
  [proto.MSG.mirror] = tradeReply,
  [proto.MSG.mirrorKeys] = function(args)
    if args.prefixes[1] == "s/" then
      t.check(args.prefixes[2] == "c/", "convoys are requested with the market keys")
      return { ok = true, economy_day = 3, entries = {
        ["c/convoy_1"] = { s = ids[1], d = ids[2], f = "apex", c = "ore", a = 3, r = 5, k = 7,
          rs = { { s = "war", f = "human", p = 7 } } } } }
    end
    return { ok = true, seq = seq, entries = {} }
  end,
}
local ready = false
local function planetStub(coordinate)
  if not ready then return nil end
  return coordinate.planet == 1 and "^orange;Alpha^reset; I" or "Beta II"
end
local function labelTexts(env)
  local out = {}
  for _, l in ipairs((env.layers.sb2_labels or { labels = {} }).labels) do out[#out + 1] = l.lines[1][1] end
  return table.concat(out, " | ")
end
celestial = { planetName = planetStub }
e = open({ f14 = true, replies = trade_replies })
View.universeCamera.position = { 6, 0 }
e.frame(5)
t.check(e.layers.sb2_routes == nil and labelTexts(e):find("Alpha", 1, true) == nil,
  "trade off by default, unknown planet names are not shown")
ready = true
e.frame(300)
t.check(labelTexts(e):find("Alpha I", 1, true) ~= nil and labelTexts(e):find("^", 1, true) == nil,
  "station names: retried until celestial data arrive, colour codes stripped (" .. labelTexts(e) .. ")")
e.drawn = {}
sb2MapToggleTrade()
e.frame(2)
t.check(e.layers.sb2_routes ~= nil and #e.layers.sb2_routes.lines == 1 and #e.layers.sb2_routes.dots == 2,
  "F14: convoy route and dot after the trade toggle")
local routes_drawn = false
for _, name in ipairs(e.drawn) do routes_drawn = routes_drawn or name == "sb2_routes" end
t.check(routes_drawn, "F14: routes drawn via drawLayer above the stars")
e.child, e.hover, e.tip = ".consoleScreenCanvas", nil, nil
View.mousePosition = function() return { 6, 0.5 } end
e.no_tip = true
local panel_tip = createTooltip({ 0, 0 })
t.check(type(panel_tip) == "table" and panel_tip.sb2_row1.value:find("Convoy", 1, true) ~= nil,
  "route hover: own tooltip with the convoy")
sb2MapToggleTrade()
e.frame(2)
t.check(e.layers.sb2_routes == nil and not createTooltip({ 0, 0 }), "trade off: route layer and hover gone")

-- fallback s drawLine / drawText
e = open({ replies = trade_replies })
local drawn_lines, drawn_texts = 0, 0
View.canvas.drawLine = function() drawn_lines = drawn_lines + 1 end
View.canvas.drawText = function() drawn_texts = drawn_texts + 1 end
dofile("mod/interface/cockpit/sb2_map_overlay.lua")
init()
View.universeCamera.position = { 6, 0 }
sb2MapToggleTrade()
e.frame(3)
t.check(drawn_lines > 0 and drawn_texts > 0, "fallback: routes and names drawn without F14")
-- nahlad: bez dotazov na hosta, data z hviezd konzoly
e = open({ f14 = true, props = { sb2_map_preview = true } })
View.stars = { systems = { { location = { 0, 0, 0 } }, { location = { 30, 0, 0 } }, { location = { 0, 30, 0 } },
  { location = { -30, 0, 0 } } } }
e.frame(200)
t.check(#e.sent == 0, "preview: no data requests")
t.check(e.layers.sb2_territory ~= nil and #e.layers.sb2_territory.rings == 1, "preview: blockade ring on real stars")
t.check(logged("PREVIEW data") == 1, "preview: logged once")
celestial = nil

require = real_require
t.finish()
