-- objects/sb2_market/sb2_market.lua
-- Server-side skript terminalu sb2_market (economy-system.md 5.2, 5.4).
-- Pane (klient) si pyta data cez entity message; tento skript cita market state
-- z world property backendu a vracia riadky breakdownu. Ziadny obchod, iba citanie.
-- Used by: sb2_market.object; volany z sb2_market_pane.lua cez world.sendEntityMessage
-- Performance: event-driven (per otvorenie panelu); update iba kym caka outbox reputacie
-- Lua 5.1 striktne.

require("/scripts/sb2_util.lua")
require("/scripts/sb2_config.lua")
require("/scripts/sb2_station.lua")
require("/scripts/sb2_storage.lua")
require("/scripts/sb2_migrations.lua")
require("/scripts/sb2_economy_tags.lua")
require("/scripts/sb2_commodity_groups.lua")
require("/scripts/sb2_chains.lua")
require("/scripts/sb2_market_state.lua")
require("/scripts/sb2_fu_check.lua")
require("/scripts/sb2_faction_state.lua")
require("/scripts/sb2_faction_panel.lua")
require("/scripts/sb2_trade_flow.lua")
require("/scripts/sb2_economy_day.lua")
require("/scripts/sb2_host_protocol.lua")
require("/scripts/sb2_station_agent.lua")
require("/scripts/sb2_trade_report.lua")
require("/scripts/sb2_customs_world.lua")
require("/scripts/sb2_rep_outbox.lua")

local ECONOMY_CONFIG = "/configs/sb2_economy.config"
local TAGS_CONFIG = "/configs/sb2_economy_tags.config"
local FACTIONS_CONFIG = "/configs/sb2_factions.config"

local function log(msg, level)
  if level == "error" then sb.logError((("[SB2_MARKET] " .. msg):gsub("%%", "%%%%")))
  elseif level == "warn" then sb.logWarn((("[SB2_MARKET] " .. msg):gsub("%%", "%%%%")))
  else sb.logInfo((("[SB2_MARKET] " .. msg):gsub("%%", "%%%%"))) end
end

local host_cfg = nil      -- sb2_host.config (lazy, cache)
local day_ctx = nil       -- sb2_economy_day ctx pre agenta (lazy, cache)
local trade_cfg = nil     -- sb2_trade.config (lazy, cache)
local rep_outbox = nil    -- sb2_rep_outbox (lazy)

-- Internal: stabilne id sveta. world.id() ma iba OpenStarbound; vanilla ho nema
-- (in-game 2026-12-12: "attempt to call a nil value (field 'id')", KI-013). Bez neho
-- si svet raz vygeneruje id a ulozi ho do world property (per-world, overene testom Q1).
local WORLD_ID_KEY = "sb2_world_id"
local function _worldId()
  if type(world.id) == "function" then return world.id() end
  local id = world.getProperty(WORLD_ID_KEY)
  if type(id) ~= "string" or id == "" then
    id = "world_" .. sb.makeUuid()
    world.setProperty(WORLD_ID_KEY, id)
    log("new world id " .. id)
  end
  return id
end

-- Internal: station id z parametra objektu alebo zo sveta (sb2_station)
local function _stationId()
  return sb2_station.resolveStationId(config.getParameter("sb2_station_id"), _worldId())
end

-- Internal: config hosta (S-B protokol), nacitany raz
local function _hostCfg()
  if host_cfg == nil then host_cfg = sb2_host_protocol.loadConfig() end
  return host_cfg
end

-- Internal: uid vesmiru hraca, ktory naposledy poslal hello (world property); nil = demo kluc
local function _agentUid()
  local uid = world.getProperty(_hostCfg().agent_uid_property)
  if type(uid) == "string" and uid ~= "" then return uid end
  return nil
end

-- Internal: nacita stav stanice (s migraciou) alebo nil
local function _loadState(backend, station_id)
  return sb2_storage.loadState(backend, sb2_storage.marketKey(station_id, _agentUid()),
    sb2_market_state.STATE_TYPE, sb2_market_state.SCHEMA_VERSION, { log = log })
end

-- Message: sb2_market.getBreakdown() -> { ok, station_id, day_index, rows } | { ok=false, reason }
local function handleGetBreakdown()
  local ok, result = pcall(function()
    local cfg = sb2_config.load(ECONOMY_CONFIG)
    local station_id = _stationId()
    local backend = sb2_storage.newWorldPropertyBackend()
    local state = _loadState(backend, station_id)
    if state == nil then
      return { ok = false, reason = "no_state", station_id = station_id,
        info = config.getParameter("sb2_station_info") }
    end
    sb2_market_state.validate(state)
    local chains = sb2_chains.runtime()
    local cs = state.chain_station
    return {
      ok = true,
      -- industrial chains: the pane draws the block itself from the rows and sb2_chains.config
      chains = { status = chains.status, role = cs and sb2_chains.producerRole(cs.exports, chains.rules) or nil,
        cut = cs and cs.cut or nil, cause = cs and cs.cause or nil, fingerprint = chains.data and chains.data.fu_fingerprint or nil },
      station_id = station_id,
      info = config.getParameter("sb2_station_info"),
      day_index = state.day_index,
      sold_out = sb2_market_state.hiddenItems(state, state.day_index),
      last_recompute_day = state.last_recompute_day,
      rows = sb2_market_state.breakdownRows(state, cfg),
      history = state.history   -- graf (docs/price-history.md)
    }
  end)
  if not ok then
    log("getBreakdown failed: " .. tostring(result))
    return { ok = false, reason = "error", detail = tostring(result) }
  end
  return result
end

-- Message: sb2_market.getForecastInputs() -> { ok, station_id, state } | { ok=false, reason }
-- Vstupy cenovej predpovede (docs/galactic-almanac.md 3.3): market state BEZ historie, hracov a fronty
-- smerom von (panel ho iba cita na vlastnej kopii). Nic nezapisuje.
local function handleForecastInputs()
  local ok, result = pcall(function()
    local station_id = _stationId()
    local state = _loadState(sb2_storage.newWorldPropertyBackend(), station_id)
    if state == nil then return { ok = false, reason = "no_state", station_id = station_id } end
    sb2_market_state.validate(state)
    local copy = sb2_util.deepCopy(state)
    copy.history, copy.outbound_events, copy.player_trades, copy.contract_watch, copy.rep_tiers = nil, {}, nil, nil, nil
    copy.migration_history = {}
    for _, item in pairs(copy.items) do item.pressure_player, item.pressure_by_player = nil, nil end
    return { ok = true, station_id = station_id, state = copy }
  end)
  if not ok then
    log("getForecastInputs failed: " .. tostring(result))
    return { ok = false, reason = "error", detail = tostring(result) }
  end
  return result
end

-- Message: sb2_market.getFactions() -> { ok, day, state, stations } | { ok=false, reason }
-- Vracia SUROVE data (frakcny stav + zoznam stanic); riadky a texty stavia pane
-- podla jazyka hraca (server nepozna jazyk). Cita iba world property, nic nezapisuje.
local function handleGetFactions()
  local ok, result = pcall(function()
    local backend = sb2_storage.newWorldPropertyBackend()
    local state = backend.load(sb2_faction_panel.STATE_KEY)
    local stations = backend.load(sb2_faction_panel.STATIONS_KEY)
    if state == nil or stations == nil then
      return { ok = false, reason = "no_state" }
    end
    local data = { state = state, stations = stations.stations, day = state.day }
    sb2_faction_panel.validateData(data)
    return { ok = true, day = state.day, state = state, stations = stations.stations }
  end)
  if not ok then
    log("getFactions failed: " .. tostring(result))
    return { ok = false, reason = "error", detail = tostring(result) }
  end
  return result
end

-- Internal: DEV demo frakcny stav (sb2_faction_state schema v1) + zoznam stanic
local function _seedFactionDemo(backend)
  local fcfg = sb2_config.load(FACTIONS_CONFIG)
  local state, stations = sb2_faction_panel.buildDemo(fcfg)
  sb2_storage.saveState(backend, sb2_faction_panel.STATE_KEY, state)
  backend.save(sb2_faction_panel.STATIONS_KEY,
    { schema_version = sb2_faction_panel.SCHEMA_VERSION, stations = stations })
end

-- Message: sb2_market.seedDemo() – DEV: vytvori ukazkovy stav stanice, aby sa dal
-- terminal otestovat skor, ako existuje merchant hook. Iba pre admina (kontroluje pane).
local function handleSeedDemo()
  local ok, result = pcall(function()
    local cfg = sb2_config.load(ECONOMY_CONFIG)
    local tags_config = sb2_config.load(TAGS_CONFIG)
    sb2_economy_tags.validate(tags_config)
    local station_id = _stationId()
    local backend = sb2_storage.newWorldPropertyBackend()

    local state = sb2_market_state.new(station_id, {}, 1)
    local names = sb2_util.sortedKeys(tags_config.item_overrides)
    local demo_base = { liquidwater = 5, corefragment = 30, titaniumbar = 12 }
    for i = 1, #names do
      local name = names[i]
      local category = tags_config.item_overrides[name].category
      local params = sb2_economy_tags.getItemParams(name, category, tags_config, cfg)
      sb2_market_state.ensureItem(state, name, demo_base[name] or 10, params)
    end
    sb2_commodity_groups.ensureEntries(sb2_commodity_groups.data(), state, tags_config, cfg)
    sb2_market_state.recomputeAll(state, cfg)
    sb2_market_state.recordHistory(state)
    -- trochu pohybu: blokada, konvoj, predaj hraca, dva day ticky
    sb2_market_state.queueEvent(state, { type = "regional_event", label = "blockade_apex", magnitude = 0.30, categories = { "*" }, day = 2, expires_day = 9 })
    sb2_market_state.queueEvent(state, { type = "trade_flow_arrival", item = "titaniumbar", magnitude = 0.12, day = 2 })
    sb2_market_state.dayTick(state, cfg, _worldId())
    -- industrial chains: one day of lag, so the ore blockade of day 2 reaches the bars with day 3
    local chains = sb2_chains.runtime()
    local prev = sb2_chains.snapshot(state, chains, cfg)
    sb2_market_state.dayTick(state, cfg, _worldId())
    if prev ~= nil then
      state.chain_station = { exports = config.getParameter("sb2_station_info") and config.getParameter("sb2_station_info").exports or nil }
      sb2_chains.apply(state, chains, cfg, prev, function(name) sb2_market_state.recomputeItem(state, name, cfg) end)
      sb2_market_state.recordHistory(state)
    end
    if state.items.liquidwater then
      sb2_market_state.applyTransaction(state, "liquidwater", 150, true, cfg)
    end
    sb2_storage.saveState(backend, sb2_storage.marketKey(station_id, _agentUid()), state)
    _seedFactionDemo(backend)
    log("demo state seeded for " .. station_id .. " (" .. #names .. " items)")
    return { ok = true, station_id = station_id }
  end)
  if not ok then
    log("seedDemo failed: " .. tostring(result))
    return { ok = false, reason = "error", detail = tostring(result) }
  end
  return result
end

-- Internal: outbox reputacnych hlaseni (sb2_rep_outbox), lazy
local function _repOutbox()
  if rep_outbox == nil then rep_outbox = sb2_rep_outbox.engine(log) end
  return rep_outbox
end

-- Engine callback: bezi iba ked outbox nieco caka (inak scriptDelta 0)
function update(dt)
  local ok, err = pcall(function() _repOutbox():update(dt) end)
  if not ok then log("reputation outbox failed: " .. tostring(err), "error") end
end

-- Internal: env agenta stanice (S-B world strana), ctx sa buduje lazy raz
local function _agentEnv()
  if day_ctx == nil then day_ctx = sb2_economy_day.buildContext({ log = log }) end
  if trade_cfg == nil then
    -- chybny trade config vypne iba obchodny report (hlasne), hello/deliver idu dalej
    local tok, tres = pcall(sb2_trade_report.loadConfig)
    trade_cfg = tok and tres or false
    if not tok then log("P0 trade config invalid, player trades are not counted: " .. tostring(tres), "error") end
  end
  return {
    station_id = _stationId(), backend = sb2_storage.newWorldPropertyBackend(), ctx = day_ctx,
    hcfg = _hostCfg(), log = log,
    trade_cfg = trade_cfg or nil,
    bump_rev = function()
      local rev = world.getProperty(sb2_trade_report.REV_PROPERTY)
      world.setProperty(sb2_trade_report.REV_PROPERTY, (type(rev) == "number" and rev or 0) + 1)
    end,
    send_rep = function(msg) _repOutbox():add(msg) end,
    base_price = function(name)
      local ok, cfg = pcall(root.itemConfig, name)
      if ok and type(cfg) == "table" and type(cfg.config) == "table" then return cfg.config.price end
      return nil
    end,
  }
end

-- Message sb2.agent.hello / sb2.agent.deliver: host -> agent; sb2.agent.trade: obchodnik na tomto svete -> agent
-- (protokol v sb2_host_protocol.lua)
local function handleAgent(kind, args)
  local ok, reply = pcall(function()
    local env = _agentEnv()
    if kind == "hello" then
      local r = sb2_station_agent.handleHello(env, args)
      if r.ok and world.getProperty(env.hcfg.agent_uid_property) ~= r.uid then
        world.setProperty(env.hcfg.agent_uid_property, r.uid)
        log("agent uid set to " .. r.uid)
      end
      return r
    end
    if kind == "trade" then return sb2_station_agent.handleTrade(env, args) end
    return sb2_station_agent.handleDeliver(env, args)
  end)
  if not ok then
    log("agent " .. kind .. " failed: " .. tostring(reply), "error")
    return { ok = false, reason = "error", detail = tostring(reply) }
  end
  return reply
end

function init()
  sb2_fu_check.assertPresent() -- tvrda zavislost na FU, viz sb2_fu_check.lua
  object.setInteractive(true)
  -- agent stanice: host posiela spravy na unique id (jeden agent na svete). Engine duplicitne unique id
  -- NEODMIETNE pri setUniqueId, ale zhodi world thread pri dalsom ticku (EntityMap::setEntityInfo), preto
  -- id berieme iba ak ho nema iny entity (stagehand z sb2_auto_station alebo iny terminal). Inak ostane
  -- terminal iba UI nad tym istym trhom (world property), agentom je ten druhy entity.
  local uid = _hostCfg().agent_unique_id
  -- POZOR: ziadne world.loadUniqueEntity v init. Init bezi pocas nacitania sektora a loadUniqueEntity by
  -- nacital sektor druheho drzitela, ktoreho init zase nacita tento (LuaRecursionLimitReached v hre 2026-12-31).
  -- findUniqueEntity na serveri iba pozrie do indexu ulozenych entit, nic nenacitava.
  local own = nil
  if type(object.uniqueId) == "function" then
    local ook, cur = pcall(object.uniqueId)
    if ook then own = cur end
  end
  local held = false
  if own ~= uid and type(world.findUniqueEntity) == "function" then
    local fok, promise = pcall(world.findUniqueEntity, uid)
    if fok and promise ~= nil then
      local dok, done = pcall(promise.finished, promise)
      local sok, good = pcall(promise.succeeded, promise)
      held = dok and done and sok and good and true or false
    end
  end
  if own == uid then
    -- id prisiel z ulozeneho sveta, ponechat
  elseif held then
    log("station agent id already held by another entity, terminal stays UI-only", "info")
  else
    local uok, uerr = pcall(object.setUniqueId, uid)
    if not uok then log("setUniqueId failed: " .. tostring(uerr), "warn") end
  end
  message.setHandler(sb2_host_protocol.MSG.hello, function(_, _, args) return handleAgent("hello", args) end)
  message.setHandler(sb2_host_protocol.MSG.deliver, function(_, _, args) return handleAgent("deliver", args) end)
  message.setHandler(sb2_host_protocol.MSG.trade, function(_, _, args) return handleAgent("trade", args) end)
  sb2_customs_world.install()  -- colnica: zakaz obchodu a colnici (docs/smuggling.md 4.6)
  local rok, rerr = pcall(function() _repOutbox():resume() end)
  if not rok then log("reputation outbox not resumed: " .. tostring(rerr), "warn") end
  message.setHandler("sb2_market.getBreakdown", function(_, _, args) return handleGetBreakdown(args) end)
  message.setHandler("sb2_market.getForecastInputs", function() return handleForecastInputs() end)
  message.setHandler("sb2_market.getFactions", function() return handleGetFactions() end)
  message.setHandler("sb2_market.seedDemo", function() return handleSeedDemo() end)
end
