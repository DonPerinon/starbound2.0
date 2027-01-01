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
  if args.sub == "oe" then
    local ook, text = pcall(function() return sb2_load("sb2_oe_probe").start(env.oe or {}, args, T) end)
    if ook then return text end
    if env.log then env.log("[SB2_OE_PROBE] /sb2 oe probe failed: " .. tostring(text), "error") end
    return T("diag.oeprobe.failed", tostring(text))
  end
  if args.sub == "probe" then
    local pok, text = pcall(function() return sb2_load("sb2_asl_probe").start(env.asl or {}, args, T) end)
    if pok then return text end
    if env.log then env.log("[SB2_ASL_PROBE] /sb2 probe failed: " .. tostring(text), "error") end
    return T("diag.aslprobe.failed", tostring(text))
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

-- Internal: kolizne mnoziny sond bojiska (sb2_asl_field adapter)
local SOLID = { "Block", "Slippery", "Null" }
local FLOOR = { "Block", "Slippery", "Platform" }

-- Internal: je API enginu (napr. "world.setEntitiesDormant")?
local function _hasApi(path)
  local t = _G
  for part in string.gmatch(path, "[^%.]+") do
    if type(t) ~= "table" then return false end
    t = t[part]
  end
  return type(t) == "function"
end

-- Internal: engine env sond /sb2 probe (sb2_asl_probe); bez configov hosta, aby fungoval aj pri chybe ekonomiky
local function aslEnv()
  local sb2_host_protocol_cfg = nil
  local okh, hcfg = pcall(sb2_host_protocol.loadConfig)
  if okh then sb2_host_protocol_cfg = hcfg end
  return {
    log = function(msg, level)
      if level == "error" then sb.logError("%s", msg) elseif level == "warn" then sb.logWarn("%s", msg) else sb.logInfo("%s", msg) end
    end,
    clock = (type(os) == "table" and type(os.clock) == "function") and os.clock or nil,
    config_load = function(path) return sb2_load("sb2_config").load(path) end,
    agent_uid = sb2_host_protocol_cfg and sb2_host_protocol_cfg.agent_unique_id or nil,
    players = function() local list = world.players(); return list end,
    unique_id = function(id) local u = world.entityUniqueId(id); return u end,
    position = function(id) local p = world.entityPosition(id); return p end,
    entity_pos = function(id) local p = world.entityPosition(id); return p end,
    say = function(id, line, radio) world.sendEntityMessage(id, "sb2.aslprobe.say", { line = line, radio = radio }) end,
    send = function(id, name, payload) local p = world.sendEntityMessage(id, name, payload); return p end,
    world_size = function() local s = world.size(); return s end,
    solid = function(x, y) local v = world.pointTileCollision({ x + 0.5, y + 0.5 }, SOLID); return v end,
    floor = function(x, y) local v = world.pointTileCollision({ x + 0.5, y + 0.5 }, FLOOR); return v end,
    liquid = function(x, y) local l = world.liquidAt({ x, y }); return type(l) == "table" and l[2] or 0 end,
    dungeon = function(x, y) local d = world.dungeonId({ x, y }); return d end,
    protected = function(x, y) local v = world.isTileProtected({ x, y }); return v end,
    load_region = function(r) local v = world.loadRegion(r); return v end,
    region_active = function(r) local v = world.regionActive(r); return v end,
    objects = function(pos, r, name)
      local opts = { order = "nearest" }
      if name ~= nil then opts.name = name end
      local list = world.objectQuery(pos, r, opts)
      return list
    end,
    object_name = function(id) local n = world.entityName(id); return n end,
    object_param = function(id, key) local v = world.getObjectParameter(id, key); return v end,
    load_unique = function(uid) if uid == nil then return nil end local id = world.loadUniqueEntity(uid); if id == 0 then return nil end return id end,
    npcs = function(pos, r) local list = world.npcQuery(pos, r, { order = "nearest" }); return list end,
    npc_type = function(id) local t = world.npcType(id); return t end,
    species = function(id) local s = world.entitySpecies(id); return s end,
    team = function(id) local t = world.entityDamageTeam(id); return t end,
    set_team = function(id, team) world.callScriptedEntity(id, "npc.setDamageTeam", team) end,
    can_damage = function(src, tgt) local v = world.entityCanDamage(src, tgt); return v end,
    stagehands = function(pos, r) local list = world.entityQuery(pos, r, { includedTypes = { "stagehand" } }); return list end,
    stagehand_type = function(id) local v = world.callScriptedEntity(id, "stagehand.typeName"); return v end,
    stagehand_area = function(id) local v = world.callScriptedEntity(id, "config.getParameter", "broadcastArea"); return v end,
    get_prop = function(k) local v = world.getProperty(k); return v end,
    set_prop = function(k, v) world.setProperty(k, v) end,
    debug_point = function(pos, color) world.debugPoint(pos, color) end,
    debug_text = function(text, pos, color) world.debugText(text, pos, color) end,
    has = _hasApi,
  }
end

-- Internal: engine env (world API sa overuje pri pouziti)
local function engineEnv()
  local c = _configs()
  return {
    asl = aslEnv(),
    oe = sb2_load("sb2_oe_probe").engineEnv(),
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

local asl_env = nil  -- env sond, kym bezi uloha alebo znacky
sb2_world_diag.GUARD_JOURNAL = "sb2_asl_probe_guard"  -- = sb2_asl_probe.GUARD_JOURNAL (test to kontroluje); bez nacitania sondy pri kazdom init

-- Public API (stable)
-- Engine update: upratanie dennika PC-P2 po starte sveta a posun sondy /sb2 probe (sb2_asl_probe), ak nejaka bezi.
-- Inak dve porovnania.
sb2_world_diag.CLEANUP_TIMEOUT_SECONDS = 60  -- ako dlho po starte sveta cakat na NPC straze z dennika PC-P2
local journal_cleanup = nil  -- sb2_asl_probe.newJournalCleanup, kym dennik caka na nacitanie okolia

-- Internal: jeden krok upratania dennika (chyba ho zrusi a zaloguje; dennik ostane na dalsi start)
local function _cleanupStep(dt)
  local ok, res = pcall(journal_cleanup.step, journal_cleanup, dt)
  if not ok then
    sb.logError("[SB2_ASL_PROBE] PC-P2 cleanup failed: %s", tostring(res))
    journal_cleanup = nil
  elseif res then
    journal_cleanup = nil
  end
end

function sb2_world_diag.update(dt)
  if journal_cleanup ~= nil then _cleanupStep(dt) end
  local oe = _G["sb2_oe_probe"]
  if oe ~= nil and oe.active() then oe.update(dt) end
  local probe = _G["sb2_asl_probe"]
  if probe == nil or not probe.active() then asl_env = nil return end
  if asl_env == nil then asl_env = aslEnv() end
  local ok, err = pcall(probe.update, asl_env, dt)
  if not ok then sb.logError("[SB2_ASL_PROBE] update failed: %s", tostring(err)) probe._reset() end
end

-- Public API (stable): koniec sveta pocas sondy O-S1 vrati vzduch a gravitaciu
function sb2_world_diag.uninit()
  local oe = _G["sb2_oe_probe"]
  if oe ~= nil and oe.active() then oe.abort("world unload") end
end

-- Public API (stable)
-- Engine init: zaregistruje handler spravy. Bez message API (iny engine) sa nic nedeje.
-- Ak na svete ostal dennik sondy PC-P2 (hra padla pocas drzania), vrati straz do povodneho timu (az ked sa
-- nacita okolie dennika, najviac CLEANUP_TIMEOUT_SECONDS, pozri update).
function sb2_world_diag.init()
  if type(message) ~= "table" or type(message.setHandler) ~= "function" then return end
  if type(world) == "table" and type(world.getProperty) == "function" and world.getProperty(sb2_world_diag.GUARD_JOURNAL) ~= nil then
    -- NPC okolo dennika sa pri init este nenacitali: prvy pokus hned, dalsie z update (kym nie je oblast aktivna)
    local okc, err = pcall(function()
      local probe = sb2_load("sb2_asl_probe")
      local cfg = probe.loadConfig(function(path) return sb2_load("sb2_config").load(path) end)
      journal_cleanup = probe.newJournalCleanup(aslEnv(), cfg, sb2_world_diag.CLEANUP_TIMEOUT_SECONDS, 1)
    end)
    if not okc then sb.logError("[SB2_ASL_PROBE] PC-P2 cleanup on world init failed: %s", tostring(err))
    else _cleanupStep(0) end
  end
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
