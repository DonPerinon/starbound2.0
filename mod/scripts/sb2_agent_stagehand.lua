-- mod/scripts/sb2_agent_stagehand.lua
-- Agent stanice pre automaticke stanice (docs/auto-stations.md): bezi ako stagehand
-- `sb2_station_agent` (stagehands/sb2_station_agent.stagehand), ktory na svete zalozi merchant
-- hook (sb2_auto_station) s unique id z sb2_host.config (agent_unique_id). Robi to iste ako agent
-- v terminale objects/sb2_market (sb2.agent.hello / sb2.agent.deliver nad world property stavom
-- cez cisty modul sb2_station_agent), len bez objektu a UI. Stagehand sa uklada so svetom a je
-- dosiahnutelny cez unique id aj ked jeho sektor nie je nacitany (engine ho nacita).
-- Ak na svete uz je terminal s rovnakym unique id, stagehand sa vobec nezalozi (merchant hook
-- najprv skontroluje world.loadUniqueEntity), takze agent je vzdy jeden.
-- Used by: stagehands/sb2_station_agent.stagehand
-- Performance: event-driven (hello/deliver raz za hello_interval_seconds); update iba kym caka outbox reputacie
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
local sb2_station = sb2_load("sb2_station")
local sb2_storage = sb2_load("sb2_storage")
local sb2_economy_day = sb2_load("sb2_economy_day")
local sb2_host_protocol = sb2_load("sb2_host_protocol")
local sb2_station_agent = sb2_load("sb2_station_agent")
local sb2_fu_check = sb2_load("sb2_fu_check")
local sb2_trade_report = sb2_load("sb2_trade_report")
local sb2_customs_world = sb2_load("sb2_customs_world")
local sb2_rep_outbox = sb2_load("sb2_rep_outbox")

local sb2_agent_stagehand = {}

local WORLD_ID_KEY = "sb2_world_id"  -- rovnaky kluc ako objects/sb2_market (vanilla bez world.id())
local host_cfg, day_ctx, trade_cfg = nil, nil, nil
local rep_outbox = nil

-- Internal
local function _log(msg, level)
  if level == "error" then sb.logError((("[SB2_AGENT] " .. msg):gsub("%%", "%%%%")))
  elseif level == "warn" then sb.logWarn((("[SB2_AGENT] " .. msg):gsub("%%", "%%%%")))
  else sb.logInfo((("[SB2_AGENT] " .. msg):gsub("%%", "%%%%"))) end
end

-- Internal: id sveta ako v sb2_market (world.id() iba OSB; inak generovane id vo world property)
local function _worldId()
  if type(world.id) == "function" then return world.id() end
  local id = world.getProperty(WORLD_ID_KEY)
  if type(id) ~= "string" or id == "" then
    id = "world_" .. sb.makeUuid()
    world.setProperty(WORLD_ID_KEY, id)
    _log("new world id " .. id)
  end
  return id
end

-- Internal: outbox reputacnych hlaseni (sb2_rep_outbox), lazy
local function _repOutbox()
  if rep_outbox == nil then rep_outbox = sb2_rep_outbox.engine(_log) end
  return rep_outbox
end

-- Engine callback: bezi iba ked outbox nieco caka (inak scriptDelta 0)
function update(dt)
  local ok, err = pcall(function() _repOutbox():update(dt) end)
  if not ok then _log("reputation outbox failed: " .. tostring(err), "error") end
end

-- Internal: env agenta (ctx sa buduje lazy raz)
local function _agentEnv()
  if host_cfg == nil then host_cfg = sb2_host_protocol.loadConfig() end
  if day_ctx == nil then day_ctx = sb2_economy_day.buildContext({ log = _log }) end
  if trade_cfg == nil then
    -- chybny trade config vypne iba obchodny report (hlasne), hello/deliver idu dalej
    local tok, tres = pcall(sb2_trade_report.loadConfig)
    trade_cfg = tok and tres or false
    if not tok then _log("P0 trade config invalid, player trades are not counted: " .. tostring(tres), "error") end
  end
  return {
    station_id = sb2_station.resolveStationId(nil, _worldId()), backend = sb2_storage.newWorldPropertyBackend(),
    ctx = day_ctx, hcfg = host_cfg, log = _log, trade_cfg = trade_cfg or nil,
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

-- Internal: sprava hello / deliver / trade (rovnaka logika ako handleAgent v sb2_market.lua)
local function _handle(kind, args)
  local ok, reply = pcall(function()
    local env = _agentEnv()
    if kind == "hello" then
      local r = sb2_station_agent.handleHello(env, args)
      if r.ok and world.getProperty(env.hcfg.agent_uid_property) ~= r.uid then
        world.setProperty(env.hcfg.agent_uid_property, r.uid)
        _log("agent uid set to " .. r.uid)
      end
      return r
    end
    if kind == "trade" then return sb2_station_agent.handleTrade(env, args) end
    return sb2_station_agent.handleDeliver(env, args)
  end)
  if not ok then
    _log("agent " .. kind .. " failed: " .. tostring(reply), "error")
    return { ok = false, reason = "error", detail = tostring(reply) }
  end
  return reply
end

-- Engine callback
function init()
  sb2_fu_check.assertPresent() -- tvrda zavislost na FU, viz sb2_fu_check.lua
  local ok, err = pcall(function() host_cfg = sb2_host_protocol.loadConfig() end)
  if not ok then _log("P0 host config invalid, agent disabled: " .. tostring(err), "error"); return end
  message.setHandler(sb2_host_protocol.MSG.hello, function(_, _, args) return _handle("hello", args) end)
  message.setHandler(sb2_host_protocol.MSG.deliver, function(_, _, args) return _handle("deliver", args) end)
  message.setHandler(sb2_host_protocol.MSG.trade, function(_, _, args) return _handle("trade", args) end)
  sb2_customs_world.install()  -- colnica: zakaz obchodu a colnici (docs/smuggling.md 4.6)
  local rok, rerr = pcall(function() _repOutbox():resume() end)
  if not rok then _log("reputation outbox not resumed: " .. tostring(rerr), "warn") end
  _log("automatic station agent ready on this world")
end

_G["sb2_agent_stagehand"] = sb2_agent_stagehand
return sb2_agent_stagehand
