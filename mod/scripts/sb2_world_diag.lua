-- mod/scripts/sb2_world_diag.lua
-- World skript pre `/sb2 station|price|trades` (docs/diagnostics.md): command processor posle spravu
-- sb2.world.diag na svet hraca (universe.sendWorldMessage), tento skript precita market stav stanice sveta
-- (world property, rovnaky kluc ako agent stanice a merchant glue: world.id() + sb2_agent_uid) a vrati hotovy
-- text odpovede. Iba cita, nikdy nezapisuje. Tazke moduly a configy sa nacitaju az pri prvej sprave.
-- Used by: sb2_world_diag_main (scriptContexts v worldserver.config.patch)
-- Performance: ziadny update; jedna sprava = jedno nacitanie stavu + breakdownRows (cold path)
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_host_protocol = sb2_load("sb2_host_protocol")

local sb2_world_diag = {}

sb2_world_diag.WORLD_ID_PROPERTY = "sb2_world_id"  -- rovnaky kluc ako objects/sb2_market (vanilla bez world.id())

local cfg_cache = nil  -- { hcfg, ecfg, trade_cfg|false }

-- Internal: configy raz za zivot sveta (chybny trade config iba vypne cast /sb2 trades)
local function _configs()
  if cfg_cache ~= nil then return cfg_cache end
  local sb2_config = sb2_load("sb2_config")
  local sb2_economy_day = sb2_load("sb2_economy_day")
  local sb2_trade_report = sb2_load("sb2_trade_report")
  local tok, tcfg = pcall(sb2_trade_report.loadConfig)
  cfg_cache = { hcfg = sb2_host_protocol.loadConfig(), ecfg = sb2_config.load(sb2_economy_day.ECONOMY_CONFIG_PATH),
    trade_cfg = tok and tcfg or false }
  return cfg_cache
end

-- Public API (stable)
-- Nacita market stav stanice sveta. env = { get_property(key), world_id() -> string|nil, hcfg }.
-- Vrati state, station_id | nil, why (no_uid|no_world_id|no_state|invalid_state), detail.
function sb2_world_diag.loadState(env)
  local sb2_station = sb2_load("sb2_station")
  local sb2_storage = sb2_load("sb2_storage")
  local sb2_market_state = sb2_load("sb2_market_state")
  local uid = env.get_property(env.hcfg.agent_uid_property)
  if type(uid) ~= "string" or uid == "" then return nil, "no_uid" end
  local wid = env.world_id()
  if type(wid) ~= "string" or wid == "" then return nil, "no_world_id" end
  local station_id = sb2_station.resolveStationId(nil, wid)
  local raw = env.get_property(sb2_storage.marketKey(station_id, uid))
  if raw == nil then return nil, "no_state", station_id end
  local ok, err = pcall(sb2_market_state.validate, raw)
  if not ok then return nil, "invalid_state", station_id .. ": " .. tostring(err) end
  return raw, station_id
end

-- Public API (stable)
-- Odpoved na sb2.world.diag. args = { sub = station|price|trades, item?, n?, lang }. env ako loadState
-- + ecfg, trade_cfg (false = vypnute), item_name(id) (volitelne, ako v terminale). Vrati vzdy string; chyba sa zaloguje cez env.log a vrati sa kratky text.
function sb2_world_diag.handle(env, args)
  local sb2_i18n = sb2_load("sb2_i18n")
  local sb2_diag = sb2_load("sb2_diag")
  args = type(args) == "table" and args or {}
  local okT, lerr = pcall(sb2_i18n.load, type(args.lang) == "string" and args.lang or nil)
  if not okT then return "sb2 diag: language packs failed to load: " .. tostring(lerr) end
  local T = sb2_i18n.t
  if args.sub == "gossipprobe" then
    local pok, text = pcall(function()
      return sb2_load("sb2_gossip_probe").run(env.probe or {}, T)
    end)
    if pok then return text end
    if env.log then env.log("[SB2_GOSSIP] probe: FAILED " .. tostring(text), "error") end
    return T("diag.gossipprobe.failed", tostring(text))
  end
  if args.sub == "escortprobe" then
    local eok, text = pcall(sb2_world_diag.escortProbe, env.escort or {}, args, T)
    if eok then return text end
    if env.log then env.log("[SB2_ESCORT_PROBE] /sb2 escortprobe failed: " .. tostring(text), "error") end
    return T("diag.escortprobe.failed", tostring(text))
  end
  if args.sub == "tf" then
    local tok, text = pcall(function() return sb2_load("sb2_tf_admin").run(env.tf or {}, args.action, T) end)
    if tok then return text end
    if env.log then env.log("[SB2_TF] /sb2 tf failed: " .. tostring(text), "error") end
    return T("tf.core.error.internal")
  end
  local ok, reply = pcall(function()
    local state, a, b = sb2_world_diag.loadState(env)
    if state == nil then return sb2_diag.worldProblem(a, b, T) end
    local sub = args.sub
    if sub == "trades" then return sb2_diag.trades(state, env.trade_cfg or nil, args.n, T) end
    local sb2_market_state = sb2_load("sb2_market_state")
    local rows = sb2_market_state.breakdownRows(state, env.ecfg)
    local labels, factions = sb2_i18n.section("reason"), sb2_i18n.section("faction")
    if sub == "station" then return sb2_diag.station(state, rows, T, labels, factions, env.item_name) end
    if sub == "price" and type(args.item) == "string" then
      return sb2_diag.price(state, rows, args.item, T, labels, factions, env.item_name)
    end
    return T("diag.error.unknownSub", tostring(sub))
  end)
  if not ok then
    if env.log then env.log("[SB2_DIAG] /sb2 " .. tostring(args.sub) .. " failed: " .. tostring(reply), "error") end
    return sb2_diag.worldProblem("error", nil, T)
  end
  return reply
end

-- Public API (stable)
-- /sb2 escortprobe: sondy bezia u klienta (celestial, player.warp), preto svet iba najde hraca, ktory prikaz
-- zadal (uniqueId hraca = jeho uuid), a posle mu spravu sb2_escort_probe.RUN_MESSAGE. env = { players() -> {id},
-- unique_id(id), send(id, name, payload) }. Vrati text odpovede.
function sb2_world_diag.escortProbe(env, args, T)
  local sb2_escort_probe = sb2_load("sb2_escort_probe")
  local target = nil
  local list = env.players and env.players() or {}
  for i = 1, #list do
    if args.player ~= nil and env.unique_id(list[i]) == args.player then target = list[i] break end
  end
  if target == nil then return T("diag.escortprobe.noPlayer") end
  env.send(target, sb2_escort_probe.RUN_MESSAGE, { action = args.action, mode = args.mode, lang = args.lang })
  return T("diag.escortprobe.sent", tostring(args.action or "all"))
end

-- Internal: engine env (world API sa overuje pri pouziti)
local function engineEnv()
  local c = _configs()
  return {
    tf = { world = world },
    escort = {
      players = function() local list = world.players(); return list end,
      unique_id = function(id) local u = world.entityUniqueId(id); return u end,
      send = function(id, name, payload) world.sendEntityMessage(id, name, payload) end,
    },
    probe = {
      players = function() local list = world.players(); return list end,
      position = function(id) local p = world.entityPosition(id); return p end,
      npcs = function(pos, radius)
        local list = world.npcQuery(pos, radius, { order = "nearest" })
        return list
      end,
      say = function(id, text) local r = world.callScriptedEntity(id, "npc.say", text); return r end,
      log = function(msg) sb.logInfo("%s", msg) end,
    },
    hcfg = c.hcfg, ecfg = c.ecfg, trade_cfg = c.trade_cfg,
    item_name = function(id)
      -- rovnaky nazov ako terminal (sb2_contract_panel.newItemCatalog)
      local ok, cfg = pcall(root.itemConfig, id)
      local raw = ok and type(cfg) == "table" and type(cfg.config) == "table" and cfg.config.shortdescription or nil
      return sb2_load("sb2_market_view").cleanName(raw, id)
    end,
    get_property = function(key) local v = world.getProperty(key); return v end,
    world_id = function()
      if type(world.id) == "function" then local id = world.id(); return id end -- sb2-compat-ignore (OpenStarbound)
      local id = world.getProperty(sb2_world_diag.WORLD_ID_PROPERTY)
      return id
    end,
    log = function(msg, level)
      if level == "error" then sb.logError("%s", msg) else sb.logInfo("%s", msg) end
    end,
  }
end

-- Public API (stable)
-- Engine init: zaregistruje handler spravy. Bez message API (iny engine) sa nic nedeje.
function sb2_world_diag.init()
  if type(message) ~= "table" or type(message.setHandler) ~= "function" then return end
  message.setHandler(sb2_host_protocol.WMSG.diag, function(_, _, args)
    local ok, env = pcall(engineEnv)
    if not ok then
      sb.logError("[SB2_DIAG] world diag setup failed: %s", tostring(env))
      return "sb2 diag: world setup failed, see starbound.log"
    end
    return sb2_world_diag.handle(env, args)
  end)
end

_G["sb2_world_diag"] = sb2_world_diag
return sb2_world_diag
