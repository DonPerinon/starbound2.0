-- mod/tests/bench/bench_client.lua – merchant hook, terminal object + pane tabs, company pane,
-- map overlay, grid monitor, terraforming core, customs scan, machine helpers (tools/bench_lua.py).
package.path = "./mod/tests/bench/?.lua;" .. package.path
local B = require("bench_common")
B.build(BENCH_STATIONS, BENCH_WARMUP)

local clock = B.clock
local host, core, ctx = B.host, B.host.core, B.ctx
local N = BENCH_STATIONS
local storage = require("sb2_storage")
local proto = require("sb2_host_protocol")
local deepCopy = B.deepCopy

-- a few unvisited days first: real hosts have mostly unvisited stations (full inboxes)
local sid = B.station_ids[1]
local uid = core.universe.universe_id
B.nextDay(1); B.tick(); B.visit(sid)
local mkey = storage.marketKey(sid, uid)
local market = B.worlds[sid][mkey]
assert(market, "station has no market state")

-- ---------------------------------------------------------------------------------------------
-- World server: fake world of the station
-- ---------------------------------------------------------------------------------------------
local props = { [mkey] = market, [B.hcfg.agent_uid_property] = uid, sb2_world_id = sid }
local universe_handlers = B.handlers
local object_handlers = {}
message = { setHandler = function(name, fn) object_handlers[name] = fn end }
world = {
  id = function() return sid end,
  getProperty = function(k, d) local v = props[k]; if v == nil then return d end return B.marshal(v) end,
  setProperty = function(k, v) props[k] = B.marshal(v) end,
  time = function() return 1000 end,
  sendEntityMessage = function() return nil end,
}
entity = { id = function() return 77 end, position = function() return { 10, 10 } end }
_G.storage = {}
object = { setInteractive = function() end, uniqueId = function() return B.hcfg.agent_unique_id end,
  setUniqueId = function() end }
config = { getParameter = function(k, d) if k == "sb2_station_id" then return sid end return d end }
dofile("./mod/objects/sb2_market/sb2_market.lua")
init()
local function objectMessage(name, args) return object_handlers[name](name, false, args) end

local breakdown = objectMessage("sb2_market.getBreakdown")
assert(breakdown.ok, "getBreakdown: " .. tostring(breakdown.reason) .. " " .. tostring(breakdown.station_id) .. " " .. mkey .. " " .. tostring(breakdown.detail))
B.measure("object", "terminal: getBreakdown (server side of Market tab)", 40, function()
  objectMessage("sb2_market.getBreakdown")
end, { gc = "run" })
B.measure("object", "terminal: getForecastInputs (server side of Outlook)", 40, function()
  objectMessage("sb2_market.getForecastInputs")
end, { gc = "run" })
B.size("breakdown reply (object -> pane)", breakdown, #breakdown.rows .. " rows")

-- ---------------------------------------------------------------------------------------------
-- Merchant price hook
-- ---------------------------------------------------------------------------------------------
do
  local glue = require("sb2_merchant_glue")
  local hook = require("sb2_merchant_hook")
  local mcfg = require("sb2_config").load(hook.CONFIG_PATH)
  local tags = require("sb2_config").load("/configs/sb2_economy_tags.config").item_overrides
  local names = require("sb2_util").sortedKeys(tags)
  local now = 1000
  local provider = glue.new({ cfg = mcfg, hcfg = B.hcfg, now = function() return now end,
    get_property = function(k) return world.getProperty(k) end, world_id = function() return sid end,
    unit_price = function() return 20 end, log = function() end, tracked = function(n) return tags[n] ~= nil end,
    rep_cfg = require("sb2_rep_config").load(), player_uuid = function() return B.players[1].uuid end,
    item_info = function() return { category = "ore", tags = {} } end, buy_factor = 1,
    trade_cfg = require("sb2_trade_report").loadConfig(), entity_id = function() return 55 end,
    next_seq = function() now = now + 1; return now end, world_time = function() return now end,
    send_agent = function() return { finished = function() return true end, succeeded = function() return true end,
      result = function() return { ok = true, result = "applied" } end } end })
  local one = { items = { { item = names[1] } }, sellFactor = 0.2 }
  local many = { items = {}, sellFactor = 0.2 }
  for i = 1, 150 do
    many.items[i] = { item = (i <= #names) and names[i] or ("unknownitem" .. i) }
  end
  local note = #names .. " tracked items"
  B.measure("merchant", "open merchant, 1 item, cold cache (load + snapshot)", 40, function()
    provider:decorate(one, "npc", "bench", 3)
  end, { note = note, prepare = function() now = now + 1000; provider.cache = nil end })
  B.measure("merchant", "open merchant, 150-item inventory, cold cache", 40, function()
    provider:decorate(many, "npc", "bench", 3)
  end, { note = note, prepare = function() now = now + 1000; provider.cache = nil end })
  provider:decorate(many, "npc", "bench", 3)
  B.measure("merchant", "open merchant, 1 item, warm cache", 100, function() provider:decorate(one, "npc", "bench", 3) end,
    { batch = 5, collect_every = 10 })
  B.measure("merchant", "open merchant, 150-item inventory, warm cache", 60, function()
    provider:decorate(many, "npc", "bench", 3)
  end, { collect_every = 10 })
  B.measure("merchant", "onTrade (report + send)", 60, function()
    provider:onTrade("sell", { items = { { item = { name = names[1], count = 3 }, price = 30 } }, total = 90 })
  end, { collect_every = 10 })
end

-- ---------------------------------------------------------------------------------------------
-- Customs scan on arrival (client)
-- ---------------------------------------------------------------------------------------------
do
  local contraband = require("sb2_contraband")
  local scan = require("sb2_customs_scan")
  local ccfg = contraband.load()
  local cand = contraband.candidates(ccfg, {})
  local inventory = {}
  for i = 1, 240 do inventory[i] = { name = "bagitem" .. i, count = 1 + i % 99, parameters = {} } end
  local function newScanner()
    return scan.new({ player = { inventoryItems = function() return B.marshal(inventory) end,
      currency = function() return 500 end }, item_config = function(n) return { price = 5, itemTags = { "x" } } end,
      candidates = cand, currency_prices = {}, max_rows = 40 })
  end
  local s
  B.measure("customs", "inventory scan, 240 stacks, first arrival", 40, function() s:scan() end,
    { prepare = function() s = newScanner() end })
  B.measure("customs", "inventory scan, 240 stacks, cached", 40, function() s:scan() end, { collect_every = 10 })
end

-- ---------------------------------------------------------------------------------------------
-- Terminal pane (client)
-- ---------------------------------------------------------------------------------------------
local function promise(value, ok)
  return { finished = function() return true end, succeeded = function() return ok ~= false end,
    result = function() return value end, error = function() return value end }
end
local widget_calls, list_n = 0, 0
local function noop() widget_calls = widget_calls + 1 end
local selected = {}
local data = {}
local fake_widget = {
  setText = noop, setVisible = noop, setImage = noop, setImageScale = noop, setButtonImages = noop,
  clearListItems = function() list_n = 0; widget_calls = widget_calls + 1 end,
  addListItem = function() list_n = list_n + 1; return "i" .. list_n end,
  getListSelected = function(n) return selected[n] end, setListSelected = noop,
  setData = function(n, v) data[n] = v end, getData = function(n) return data[n] end,
  getText = function() return "100" end,
  bindCanvas = function() return { clear = noop, drawRect = noop, drawLine = noop, drawText = noop, drawPoly = noop } end,
}

-- Replies come from the real host / object. Their time belongs to the server, not to the pane, so it is
-- added to B.boundary (= excluded from the sample).
local function server(fn)
  return function(...)
    local b0, t0 = B.boundary, clock()
    local r = fn(...)
    B.boundary = b0 + (clock() - t0)
    return r
  end
end
-- host side replies, obtained from the real host
local u_name = {}
for k, v in pairs(proto.UMSG) do u_name[v] = k end
local reply_cache = {}
local function universeReply(msg, args)
  local key = u_name[msg]
  return promise(deepCopy(universe_handlers[msg](1, false, deepCopy(args))))
end
universeReply = server(universeReply)
local client_mirror = require("sb2_mirror").newClient({ log = function() end, cooldown_seconds = 10,
  initial_wait_seconds = 15 })
do
  local messages = host.mirror:fullMessages()
  for i = 1, #messages do client_mirror:onFull(deepCopy(messages[i].args)) end
end
local convoy_view = require("sb2_convoy_view")
local function playerReply(msg, args)
  if msg == proto.MSG.mirror then
    return promise(deepCopy(client_mirror:view(args and args.station_id)))
  end
  if msg == proto.MSG.mirrorKeys then
    local v = client_mirror:view(nil)
    if v.ok ~= true then return promise(v) end
    return promise(deepCopy({ ok = true, source = "mirror", seq = v.seq, day = v.day, economy_day = v.economy_day,
      entries = convoy_view.selectEntries(client_mirror.entries, args.prefixes) }))
  end
  if msg == proto.MSG.register then return universeReply(proto.UMSG.register, args) end
  if msg == proto.MSG.factions then return universeReply(proto.UMSG.factions, {}) end
  return promise("unhandled", false)
end

playerReply = server(playerReply)
local pane_cfg = SB2_TEST_CONFIGS["/objects/sb2_market/sb2_market_pane.config"]
widget = fake_widget
config = { getParameter = function(k, d) if k == "sb2" then return pane_cfg.sb2 end return d end }
local props_player = {}
player = { id = function() return 5 end, isAdmin = function() return true end,
  uniqueId = function() return B.players[1].uuid end, species = function() return "human" end,
  getProperty = function(k, d) if props_player[k] ~= nil then return props_player[k] end return d end,
  setProperty = function(k, v) props_player[k] = v end, interact = noop }
pane = { sourceEntity = function() return 77 end, setTitle = noop }
celestial = { currentSystem = function() return { location = { 0, 0, -7 } } end, planetName = function() return "Planet X" end }
world.sendEntityMessage = function(target, msg, args)
  if target == 5 then return playerReply(msg, args) end
  local h = object_handlers[msg]
  if h == nil then return promise("unhandled", false) end
  return server(function() return promise(deepCopy(h(msg, false, args))) end)()
end
world.entityName = function() return "Bench" end
world.threatLevel = function() return 3 end
universe.sendServerUniverseMessage = function(msg, args) return universeReply(msg, args) end
require("sb2_fu_check").assertPresent = function() return true end
package.loaded["/scripts/sb2_fu_check.lua"] = package.loaded["sb2_fu_check"]
local i18n = require("sb2_i18n")
i18n.reset()

local root_item_config = root.itemConfig
dofile("./mod/objects/sb2_market/sb2_market_pane.lua")
local pane_update = update
local t_init = clock()
init()
B.add("pane", "init() of the terminal pane (without replies)", "run", { clock() - t_init })

-- Time spent in universe/object handlers belongs to the server, not to the pane: the fake answers the
-- request synchronously, so those are prepared in `prepare` and only the reply processing is timed.
local function pump(n) for _ = 1, n or 20 do pane_update(0.1) end end
pump()

local function updates(label, trigger, setup, n)
  -- times the callback and every following update() until the pane is quiet; reports the worst frame
  local all, rows = {}, 0
  for _ = 1, math.max(3, math.floor((n or 8) * BENCH_SCALE)) do
    if setup then setup() end
    B.wall = B.wall + 5
    local worst = 0
    collectgarbage("collect")
    for frame = 0, 14 do
      local b0, t0 = B.boundary, clock()
      if frame == 0 then list_n = 0; trigger() else pane_update(0.1) end
      local t = clock() - t0 - (B.boundary - b0)
      if t > worst then worst = t end
    end
    rows = list_n
    all[#all + 1] = worst
  end
  B.add("pane", label .. " - worst frame", "run", all, "last list: " .. rows .. " rows")
end

B.measure("pane", "Market: re-render rows (filter button)", 40, function() filterAll() end, { gc = "run" })
B.measure("pane", "Market: select a row (detail)", 60, function(i)
  selected["scrollArea.rowList"] = "i1"
  data["scrollArea.rowList.i1"] = 1
  rowSelected()
end, { gc = "run" })
updates("Market: open/refresh", function() refresh() end)
pane_update(0.1)
toggleGraph()
selected["scrollArea.rowList"] = "i1"; data["scrollArea.rowList.i1"] = 1
rowSelected(); pump()
B.measure("pane", "Graph: redraw for a selected row", 40, function(i)
  data["scrollArea.rowList.i1"] = 1 + (i % 5)
  rowSelected()
end, { gc = "run" })
toggleGraph()
B.measure("pane", "Chain: toggle recipe chain of a row", 30, function() toggleChain() end, { gc = "run",
  prepare = function() data["scrollArea.rowList.i1"] = 1; rowSelected() end })

local function market() tabMarket(); pump(6) end
updates("Factions tab: open", tabFactions, market, 8)
updates("Territory view: open", toggleTerritory, function() market(); tabFactions(); pump(10) end, 8)
toggleTerritory()
updates("Convoys tab: open", tabConvoys, market, 8)
updates("Log tab: first open", tabLog, market, 3)
tabLog(); pump()
B.measure("pane", "Log: switch filter (re-render)", 30, function(i) if i % 2 == 0 then logFilterAll() else logFilterMarket() end end,
  { gc = "run" })
logFilterAll()
B.measure("pane", "Log: select a record (cause chain)", 30, function(i)
  selected["logArea.logList"] = "i1"; data["logArea.logList.i1"] = 1 + i % 5
  logSelected()
end, { gc = "run", prepare = function() pump(3) end })
updates("Bosses view: open", logToggleBosses, function() market(); tabLog(); pump(6) end, 8)
logToggleBosses(); pump()
updates("Contracts tab: open", tabContracts, market, 8)
-- Outlook: cached forecast on the server, the client runs the price projection in slices
do
  for _ = 1, 3000 do B.tick(); if host.almanac.job == nil and host.almanac.forecast and host.almanac.forecast.day == core:day() then break end end
  local frames, worst = {}, {}
  for _ = 1, math.max(3, math.floor(6 * BENCH_SCALE)) do
    tabMarket(); pump(6); tabAlmanac()
    local w = 0
    collectgarbage("collect")
    for k = 1, 600 do
      local b0, t0 = B.boundary, clock()
      pane_update(1 / 12)
      local t = clock() - t0 - (B.boundary - b0)
      if t > w then w = t end
      if k > 3 and t > 0.00005 then frames[#frames + 1] = t end
    end
    worst[#worst + 1] = w
  end
  B.add("pane", "Outlook tab: open – worst update()", "run", worst)
  B.add("pane", "Outlook tab: working update() (price job / list fill)", "run", frames)
end
tabMarket(); pump()
B.measure("pane", "idle update() (no pending reply)", 200, function() pane_update(0.1) end, { batch = 20, collect_every = 20 })

-- ---------------------------------------------------------------------------------------------
-- Company pane
-- ---------------------------------------------------------------------------------------------
do
  player.makeTechAvailable = noop
  local client = require("sb2_company_client")
  client.engineEnv = function(cfg) return { cfg = cfg } end
  client.new = function() return { env = { make_id = function() return "x" end }, pendingCount = function() return 0 end,
    seenAlert = function() return 0 end, step = function() return nil end, markAlert = noop } end
  package.loaded["/scripts/sb2_company_client.lua"] = client
  dofile("./mod/interface/scripted/sb2_company/sb2_company_pane.lua")
  local up = update
  init()
  up(0.1)
  local company_update = update
  pane_update = company_update
  updates("Company pane: money", viewMoney)
  updates("Company pane: members", viewMembers)
  updates("Company pane: ledger", viewLedger)
end

-- ---------------------------------------------------------------------------------------------
-- Map overlay (cockpit)
-- ---------------------------------------------------------------------------------------------
do
  local sent = {}
  local function open(f14)
    local canvas = { drawRect = function() end }
    if f14 then
      canvas.setLayer = function(_, name, spec) B.marshal(spec) end
      canvas.setLayerTransform = function() end
      canvas.setLayerVisible = function() end
      canvas.removeLayer = function() end
    end
    View = { canvas = canvas, universeCamera = { position = { 12, 12 }, scale = 3 }, drawStars = true, stars = {},
      scale = function() return 3 end, toUniverse = function(_, p) return p end, mousePosition = function() return { 0, 0 } end,
      renderStars = function() end, render = function(self, dt) if self.drawStars then self:renderStars(self.stars, dt) end end }
    init = function() end
    update = function(dt) View:render(dt) end
    createTooltip = function() return "vanilla" end
    closestSystemInRange = function() return nil end
    config = { getParameter = function(k) if k == "sb2Map" then return "/configs/sb2_map.config" end end }
    widget = { getSize = function() return { 394, 321 } end, setVisible = noop, setButtonImages = noop,
      getChildAt = function() return nil end }
    world.sendEntityMessage = function(_, msg, args) return playerReply(msg, args) end
    dofile("mod/interface/cockpit/sb2_map_overlay.lua")
    init()
    return update
  end
  for _, mode in ipairs({ { "fallback drawRect", false }, { "engine layers F14", true } }) do
    local frame = open(mode[2])
    for _ = 1, 5 do frame(1 / 60) end
    B.measure("map", mode[1] .. ": idle frame", 300, function() frame(1 / 60) end, { batch = 5, collect_every = 50 })
    B.measure("map", mode[1] .. ": frame while the camera moves", 200, function() frame(1 / 60) end,
      { collect_every = 20, prepare = function(i) View.universeCamera.position = { 12 + (i % 20) * 0.1, 12 } end })
    B.measure("map", mode[1] .. ": rebuild (layer toggle)", 30, function() frame(1 / 60) end,
      { prepare = function() sb2MapToggleFactions() end })
    local worst = {}
    for _ = 1, math.max(3, math.floor(8 * BENCH_SCALE)) do
      local w = 0
      collectgarbage("collect")
      for _ = 1, 6 do
        local b0, t0 = B.boundary, clock()
        frame(100)  -- forces the poll / refresh interval
        local t = clock() - t0 - (B.boundary - b0)
        if t > w then w = t end
      end
      worst[#worst + 1] = w
    end
    B.add("map", mode[1] .. ": data poll / refresh frame", "run", worst)
  end
end

-- ---------------------------------------------------------------------------------------------
-- Grid monitor (100 consumers)
-- ---------------------------------------------------------------------------------------------
do
  local view = require("sb2_grid_view")
  local events = require("sb2_grid_events")
  local cfg = events.loadConfig()
  local consumers = {}
  for i = 1, 100 do
    consumers[i] = { entityId = i, object = "sb2_machine" .. i, class = "production", order = i % 3, demand = 50,
      powered = i % 7 ~= 0, missing = 3, shedAfterDeficit = 10 }
  end
  local info = { state = "brownout", supply = 3000, demand = 5000, deficit = 2000, batteryStored = 10,
    batteryCapacity = 100, generators = { {}, {} }, batteries = { {} }, consumers = consumers, events = {},
    fuel = { coalore = 12 }, classes = { "life", "production" } }
  local tracker, now = {}, 0
  B.measure("grid", "monitor update() (1/s): state tracker", 100, function()
    now = now + 1
    events.step(tracker, cfg, "ok", now)
  end, { batch = 100, collect_every = 20 })
  local model
  B.measure("grid", "getInfo: model from 100 consumers", 60, function() model = view.model(info) end, { collect_every = 10 })
  local T = require("sb2_i18n").t
  B.measure("grid", "pane render model, 100 rows", 60, function() view.render(model, T, function(n) return n end) end,
    { collect_every = 10 })
end

-- ---------------------------------------------------------------------------------------------
-- Terraforming core (object, 1/s) and its day close
-- ---------------------------------------------------------------------------------------------
do
  local core_props, store = {}, {}
  local params = { enabled = true, environmentStatusEffects = { "ffbiomeheat2" }, airless = false, weatherBiome = "desert" }
  world = {
    getProperty = function(k) return B.marshal(core_props[k]) end,
    setProperty = function(k, v) core_props[k] = B.marshal(v) end,
    id = function() return "CelestialWorld:0:0:-7:2" end, time = function() return 1000 end,
    type = function() return "desert" end, terrestrial = function() return true end,
    size = function() return { 6000, 3000 } end, gravity = function() return 80 end,
    breathable = function() return true end, environmentStatusEffects = function() return { "ffbiomeheat2" } end,
    objectAt = function() return nil end, entityName = function() return "sb2_terraform_core" end,
    objectQuery = function() return {} end, callScriptedEntity = function() return nil end,
    environmentParameters = function() return params end,
    setEnvironmentStatusEffects = function() return true end, setAirless = function() return true end,
    setWeatherFromBiome = function() return true end, resetEnvironment = function() return true end,
    setCelestialFlag = function() return true end,
    magnitude = function(a, b) return math.sqrt((a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2) end,
    threatLevel = function() return 4 end,
  }
  celestial = { currentSystem = function() return { location = { 0, 0, -7 } } end, planetName = function() return "Planet" end,
    planetParameters = function() return { worldType = "Terrestrial" } end, visitableParameters = function()
      return { typeName = "desert", primaryBiome = "desert" } end, planet = function() return { location = { 0, 0, -7 }, planet = 1, satellite = 0 } end }
  local power_fake = { init = function() end, update = function() end, consume = function() return true end }
  power = power_fake
  package.loaded["fupower"] = true
  _G.storage = {}
  object_handlers = {}
  message = { setHandler = function(name, fn) object_handlers[name] = fn end }
  config = { getParameter = function(k, d) return d end }
  local ok, err = pcall(function()
    dofile("./mod/objects/sb2_terraform/sb2_terraform_core.lua")
    init()
    B.measure("terraform", "core update(), no project (1/s)", 100, function() update(1) end, { batch = 20, collect_every = 20 })
    local r = object_handlers["sb2_tf.core.action"]("x", false, { id = "start", uuid = "u", name = "n", admin = true })
    assert(r.notice == nil, "start refused: " .. tostring(r.notice))
    B.measure("terraform", "core update(), running project (1/s)", 100, function() update(1) end, { batch = 5, collect_every = 20 })
    B.measure("terraform", "core pane model (every 2 s while open)", 60, function()
      object_handlers["sb2_tf.core.get"]("x", false, { uuid = "u" })
    end, { collect_every = 10 })
    B.measure("terraform", "day close (/sb2 tf day)", 20, function()
      object_handlers["sb2_tf.core.action"]("x", false, { id = "day", uuid = "u", admin = true })
    end, { collect_every = 2 })
  end)
  if not ok then B.log_errors[#B.log_errors + 1] = "terraform bench failed: " .. tostring(err) end
end

return B
