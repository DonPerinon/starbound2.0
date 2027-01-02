-- mod/scripts/sb2_economy_host.lua
-- Host ekonomiky: player generic script context (mod/player.config.patch, kluc
-- genericScriptContexts.sb2_host). Tri rezimy:
--  * "standalone" (vanilla, alebo OpenStarbound bez universe hosta): variant S-B
--    (docs/m4-decision-options.md 2.2): universe + faction stav v player property (sekciovany
--    backend), odohrany cas, denny krok, doruceni agentovi stanice, obsluha panelu terminalu.
--  * "standby" (OpenStarbound, universe host bezi na serveri, sb2_universe_host): stav aj hodiny
--    su na serveri; hracov skript nema stav ani hodiny, iba preposiela udalosti agentovi stanice
--    na svete hraca (sb2_agent_relay) a raz ponukne server-u migraciu S-B stavu (iba hostitel,
--    iba ked mod storage este nema stav). Spravy panelu odpovedaju reason "use_universe":
--    pane ich posle serveru sama (sb2_market_pane).
--    Co-op zrkadlo (F4, sb2_mirror): server posiela `sb2.mirror.*` broadcast; host ho drzi v pamati
--    (klientska cache, nic nezapisuje na server) a panelu ho vydava na `sb2.host.mirror`. Diera v seq
--    = resync cez universe.sendServerUniverseMessage. Bez F4 / na vanille sa nic nedeje.
--  * "probing": prvych par sekund po init, kym odpovie server (universe.sendServerUniverseMessage
--    status); bez odpovede do probe_timeout_seconds nastupi standalone.
-- Vsetka logika je v sb2_host_core / sb2_agent_relay (testovane standalone); tento subor je
-- tenky engine glue.
-- Used by: engine (player init/update/uninit)
-- Performance: update() je akumulacia casu + jedno porovnanie; skutocna praca raz za herny den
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
local sb2_storage = sb2_load("sb2_storage")
local sb2_economy_day = sb2_load("sb2_economy_day")
local sb2_host_protocol = sb2_load("sb2_host_protocol")
local sb2_host_core = sb2_load("sb2_host_core")
local sb2_auto_station = sb2_load("sb2_auto_station")
local sb2_agent_relay = sb2_load("sb2_agent_relay")
local sb2_mirror = sb2_load("sb2_mirror")
local sb2_convoy_view = sb2_load("sb2_convoy_view")
local sb2_fu_check = sb2_load("sb2_fu_check")
local sb2_boss_report = sb2_load("sb2_boss_report")
local sb2_gossip = sb2_load("sb2_gossip")
local sb2_visit_summary = sb2_load("sb2_visit_summary")
local sb2_event_log = sb2_load("sb2_event_log")
local sb2_contraband = sb2_load("sb2_contraband")
local sb2_customs_client = sb2_load("sb2_customs_client")
local sb2_config = sb2_load("sb2_config")
local sb2_i18n = sb2_load("sb2_i18n")
local sb2_fleet_radio = sb2_load("sb2_fleet_radio")
local sb2_sector_client = sb2_load("sb2_sector_client")
local sb2_sector_config = sb2_load("sb2_sector_config")
local sb2_commodity_groups = sb2_load("sb2_commodity_groups")

local sb2_economy_host = {}  -- registracia modulu (load test); stav hosta je lokalny nizsie

local UMSG = sb2_host_protocol.UMSG
local mode = "probing"    -- probing | standalone | standby | failed
local host = nil          -- sb2_host_core instance (standalone; nil = init zlyhal)
local relay = nil         -- sb2_agent_relay instance (standby)
local cfg, ctx, auto_cfg = nil, nil, nil
local init_error = nil
local promise, promise_id = nil, nil
local probe, migrate_promise = nil, nil
local mirror_client = nil -- sb2_mirror klient (iba keby cfg.mirror_enabled); aktivny az v standby
local mirror_promise = nil
local visit_summary = nil -- sb2_visit_summary ("od poslednej navstevy"); iba standby (dennik ma len universe host)
local customs = nil       -- sb2_customs_client (colna kontrola, iba standby: verdikt dava universe host)
local fleet_radio = nil   -- sb2_fleet_radio (P2 hlasenia flotily zo zrkadla `fr`, iba standby)
local sector_watch = nil  -- sb2_sector_client (radio pri vstupe do sektora, docs/named-sectors.md 9.1)
local boss_outbox, boss_promise = nil, nil  -- reporty o zabitych bossoch -> sb2.universe.bossReport (docs/bosses.md 11.4)

local function log(msg, level)
  if level == "error" then sb.logError(((msg):gsub("%%", "%%%%")))
  elseif level == "warn" then sb.logWarn(((msg):gsub("%%", "%%%%")))
  else sb.logInfo(((msg):gsub("%%", "%%%%"))) end
end

-- Internal: identita aktualneho sveta (zmena = novy hello)
local function worldKey()
  local ok, id = pcall(player.worldId)
  if ok and type(id) == "string" then return id end
  return "unknown"
end

-- Internal: je k dispozicii OpenStarbound universe API na klientovi?
local function universeApi()
  return type(universe) == "table" and type(universe.sendServerUniverseMessage) == "function"
end

-- Internal: handler spravy; chyba sa vrati ako { ok = false } namiesto zhodenia hosta.
-- V probing/standby odpoveda "use_universe" (stav je na serveri, pane sa pyta servera sama).
local function guarded(name, fn)
  message.setHandler(name, function(_, _, args)
    if mode == "probing" or mode == "standby" then
      return { ok = false, reason = sb2_host_protocol.REASON_USE_UNIVERSE }
    end
    if host == nil then
      return { ok = false, reason = "host_unavailable", detail = init_error }
    end
    local ok, reply = pcall(fn, args or {})
    if not ok then
      log("[SB2] host: " .. name .. " failed: " .. tostring(reply), "error")
      return { ok = false, reason = "error", detail = tostring(reply) }
    end
    return reply
  end)
end

-- Internal: handlery `sb2.mirror.*` (broadcast servera) a `sb2.host.mirror` (pane). Chyba v
-- handleri sa zaloguje, nikdy nezhodi host.
local function setupMirror()
  mirror_client = sb2_mirror.newClient({ log = log, cooldown_seconds = cfg.mirror_resync_cooldown_seconds,
    initial_wait_seconds = cfg.mirror_initial_wait_seconds })
  local MIRROR = sb2_host_protocol.MIRROR
  local function handler(method)
    return function(_, _, args)
      local ok, err = pcall(function() mirror_client[method](mirror_client, args) end)
      if not ok then log("[SB2] host: mirror " .. method .. " failed: " .. tostring(err), "error") end
    end
  end
  message.setHandler(MIRROR.full, handler("onFull"))
  message.setHandler(MIRROR.delta, handler("onDelta"))
  message.setHandler(MIRROR.reset, handler("onReset"))
  message.setHandler(sb2_host_protocol.MSG.mirror, function(_, _, args)
    if mode ~= "standby" then return { ok = false, reason = "no_mirror" } end
    local ok, v = pcall(function() return mirror_client:view(type(args) == "table" and args.station_id or nil) end)
    if ok then return v end
    log("[SB2] host: mirror view failed: " .. tostring(v), "error")
    return { ok = false, reason = "error" }
  end)
  -- zalozky Konvoje / Denik: vyber kluca zrkadla podla prefixov (`c/`, `l/`, `lm`); rovnake brany
  -- konzistencie ako view (ziadny ciastocny/zastaraly snapshot sa panelu nevydava)
  message.setHandler(sb2_host_protocol.MSG.mirrorKeys, function(_, _, args)
    if mode ~= "standby" then return { ok = false, reason = "no_mirror" } end
    local ok, reply = pcall(function()
      local v = mirror_client:view(nil)
      if v.ok ~= true then return v end
      local picked = sb2_convoy_view.selectEntries(mirror_client.entries, type(args) == "table" and args.prefixes or nil)
      return { ok = true, source = "mirror", seq = v.seq, day = v.day, economy_day = v.economy_day, entries = picked }
    end)
    if ok then return reply end
    log("[SB2] host: mirror keys failed: " .. tostring(reply), "error")
    return { ok = false, reason = "error", detail = tostring(reply) }
  end)
end

-- Internal: resync request mirror klienta (diera v seq, chyba prvy snapshot); odpoved sa spracuje v mirrorStep
local function mirrorStep(dt)
  if mirror_promise ~= nil then
    if mirror_promise:finished() then
      local p = mirror_promise
      mirror_promise = nil
      if p:succeeded() then mirror_client:onResyncReply(true, p:result()) else mirror_client:onResyncReply(false, p:error()) end
    end
    return
  end
  local req = mirror_client:poll(dt)
  if req == nil then return end
  local id = nil
  if type(universe.connectionId) == "function" then
    local ok, v = pcall(universe.connectionId)
    if ok and type(v) == "number" then id = v end
  end
  mirror_promise = universe.sendServerUniverseMessage(UMSG.mirrorResync,
    { client_id = id, reason = req.reason, seq = req.seq, epoch = req.epoch })
end

-- Internal: S-B host (standalone)
local function startStandalone()
  mode = "standalone"
  local ok, err = pcall(function()
    local backend = sb2_storage.newUniverseBackend(sb2_storage.newPlayerPropertyBackend())
    host = sb2_host_core.new({ backend = backend, ctx = ctx, cfg = cfg, auto_cfg = auto_cfg, log = log,
      make_seed = function() return sb.makeUuid() end,
      make_uid = function() return string.sub(sb.makeUuid(), 1, cfg.universe_id_length) end })
    if ctx.day_cfg.host_update_delta > 1 and type(script) == "table" and script.setUpdateDelta then
      script.setUpdateDelta(ctx.day_cfg.host_update_delta)
    end
    host:init()
    log("[SB2] event log: disabled in the player-script (S-B) host, it needs the universe host and its own storage; economy unaffected")
  end)
  if not ok then
    init_error = tostring(err)
    log("[SB2] P0 host init failed, economy disabled this session: " .. init_error, "error")
  end
end

-- Internal: uuid hraca pre overenie, ze ide o admin klienta (server porovna s uuidForClient)
local function collectUuids()
  local out = {}
  if type(player) == "table" and type(player.uniqueId) == "function" then out[#out + 1] = player.uniqueId() end
  if type(universe.clientUuid) == "function" then out[#out + 1] = universe.clientUuid() end
  if type(universe.originalPlayerUuid) == "function" then out[#out + 1] = universe.originalPlayerUuid() end
  return out
end

-- Internal: ponukne serveru S-B stav hraca (iba raz, iba ked server stav nema). Poskodeny
-- alebo polovicny S-B stav sa neposiela (zostane nedotknuty, P0 v logu).
local function offerMigration()
  local ok, err = pcall(function()
    local backend = sb2_storage.newUniverseBackend(sb2_storage.newPlayerPropertyBackend())
    local u, f = sb2_economy_day.load(backend, ctx, { log = function(m) log(m) end })
    local args = { uuids = collectUuids() }
    if u == nil and f == nil then
      args.decision = "none"
    else
      sb2_util.require(u ~= nil and f ~= nil, "S-B universe and faction state out of sync")
      args.decision, args.universe, args.faction = "state", u, f
    end
    migrate_promise = universe.sendServerUniverseMessage(UMSG.migrate, args)
  end)
  if not ok then
    log("[SB2] host: P0 cannot read S-B state for migration, it is left untouched and the server will start "
      .. "a new universe after the grace period: " .. tostring(err), "error")
  end
end

-- Internal: suhrn pri prichode na stanicu (docs/station-gossip.md 6). Chyba configu iba vypne suhrn.
local function setupVisitSummary()
  visit_summary = sb2_visit_summary.new({
    cfg = sb2_gossip.loadConfig(), types = sb2_event_log.loadTypes(), log = log,
    get_property = function(key) local v = player.getProperty(key); return v end,
    set_property = function(key, value) player.setProperty(key, value) end,
    request = function(msg, args) return universe.sendServerUniverseMessage(msg, args) end,
    radio = function(payload) player.radioMessage(payload) end,
    planet_name = function(coord) local name = celestial.planetName(coord); return name end,
    item_name = function(item)
      if sb2_commodity_groups.groupOfEntry(item) ~= nil then
        sb2_i18n.load(sb2_i18n.resolveLanguage(nil))
        return sb2_commodity_groups.displayName(item, sb2_i18n.t)
      end
      local c = root.itemConfig(item)
      return c and c.config and c.config.shortdescription or nil
    end,
    player_name = function()
      local ok, name = pcall(function() return world.entityName(player.id()) end)
      return ok and name or nil
    end,
    mirror_entry = function(key) return mirror_client ~= nil and mirror_client.entries[key] or nil end,
  })
end

-- Internal: colna kontrola (docs/smuggling.md). Chyba configu iba vypne pasovanie.
local function setupCustoms()
  local ccfg, scfg = sb2_contraband.load()
  if not scfg.enabled then return end
  local function T(key, ...)
    sb2_i18n.load(sb2_i18n.resolveLanguage(nil))  -- hrac mohol prepnut jazyk v terminali
    return sb2_i18n.t(key, ...)
  end
  customs = sb2_customs_client.new(sb2_customs_client.engineEnv(ccfg, scfg,
    sb2_config.load("/configs/sb2_economy_tags.config"), T, log))
  local function handler(fn)
    return function(_, is_local, args)
      if customs == nil then return { closed = true } end
      local ok, res = pcall(fn, args, is_local)
      if ok then return res end
      log("[SB2_SMUGGLING] message failed: " .. tostring(res), "error")
      return { closed = true }
    end
  end
  message.setHandler("sb2.customs.state", handler(function(_, is_local) return is_local and customs:paneState() or nil end))
  message.setHandler("sb2.customs.choose", handler(function(choice, is_local) return is_local and customs:choose(choice) or nil end))
  -- od colnika (NPC na serveri), preto nie iba lokalne
  message.setHandler("sb2.customs.officerKilled", handler(function(args) customs:officerKilled(args) end))
end

-- Internal: radio sektorov (docs/named-sectors.md 9.1). Chyba configu iba vypne radio.
local function setupSectors()
  local scfg = sb2_sector_config.load()
  if not scfg.enabled then return end
  sector_watch = sb2_sector_client.new({
    cfg = scfg, names = sb2_sector_config.loadNames(), log = log,
    mirror_entry = function(key) return mirror_client ~= nil and mirror_client.entries[key] or nil end,
    system = function()
      local ok, sys = pcall(function() return celestial.currentSystem() end)
      return ok and type(sys) == "table" and sys.location or nil
    end,
    request = function(msg, args) return universe.sendServerUniverseMessage(msg, args) end,
    radio = function(payload) player.radioMessage(payload) end,
    T = function(key, ...)
      sb2_i18n.load(sb2_i18n.resolveLanguage(nil))
      return sb2_i18n.t(key, ...)
    end,
    get_property = function(key) local v = player.getProperty(key); return v end,
    set_property = function(key, value) player.setProperty(key, value) end,
    -- pamat radia v nastennom case (prezije restart hry); bez os.time iba cas relacie
    now = (type(os) == "table" and type(os.time) == "function") and function() return os.time() end or nil,
    player_name = function()
      local ok, name = pcall(function() return world.entityName(player.id()) end)
      return ok and name or nil
    end })
end

-- Internal
local function enterStandby(status)
  mode = "standby"
  local vok, verr = pcall(setupVisitSummary)
  if not vok then
    visit_summary = nil
    log("[SB2_GOSSIP] disabled: " .. tostring(verr), "error")
  end
  local fok, fres = pcall(sb2_fleet_radio.new, {
    mirror_entry = function(key) return mirror_client ~= nil and mirror_client.entries[key] or nil end,
    uuid = function() local ok, u = pcall(player.uniqueId); return ok and u or nil end,
    radio = function(payload) player.radioMessage(payload) end,
    T = function(key, ...)
      sb2_i18n.load(sb2_i18n.resolveLanguage(nil))
      return sb2_i18n.t(key, ...)
    end,
    get_property = function(key) local v = player.getProperty(key); return v end,
    set_property = function(key, value) player.setProperty(key, value) end })
  fleet_radio = fok and fres or nil
  if not fok then log("[SB2_FLEET] radio disabled: " .. tostring(fres), "error") end
  local sok, serr = pcall(setupSectors)
  if not sok then
    sector_watch = nil
    log("[SB2_SECTORS] radio disabled: " .. tostring(serr), "error")
  end
  local cuok, cuerr = pcall(setupCustoms)
  if not cuok then
    customs = nil
    log("[SB2_SMUGGLING] customs disabled on this client: " .. tostring(cuerr), "error")
  end
  relay = sb2_agent_relay.new({ cfg = cfg, log = log, on_station = function(station_id, day, world_key)
    if visit_summary ~= nil then visit_summary:arrive(station_id, day, world_key) end
    if customs ~= nil then
      local ok, err = pcall(customs.arrive, customs, station_id, world_key)
      if not ok then log("[SB2_SMUGGLING] arrival failed: " .. tostring(err), "warn") end
    end
  end })
  log("[SB2] host: universe host active (since " .. tostring(status.since) .. ", day " .. tostring(status.day)
    .. ", backend " .. tostring(status.backend) .. ", state " .. tostring(status.host_state)
    .. "), player host in standby: no clock, no S-B state, agent relay only")
  if status.awaiting_migration then offerMigration() end
  -- server ma F4 zrkadlo (status.mirror) a klient ho vie prijat -> sledovat snapshot
  if mirror_client ~= nil and type(status.mirror) == "table" and universeApi() then
    mirror_client:arm()
    log("[SB2] host: server mirror available (v" .. tostring(status.mirror.version) .. ", seq " .. tostring(status.mirror.seq) .. ")")
  end
end

-- Internal: odpoved servera na probe (status)
local function probeStep(dt)
  probe.t = probe.t + dt
  if probe.promise:finished() then
    local p = probe.promise
    probe = nil
    if p:succeeded() then
      local r = p:result()
      if type(r) == "table" and r.ok == true and r.context == "universe" then enterStandby(r); return end
      log("[SB2] host: unexpected universe status reply, using player host (S-B)", "warn")
    else
      log("[SB2] host: universe host not reachable (" .. tostring(p:error()) .. "), using player host (S-B)")
    end
    startStandalone()
  elseif probe.t > cfg.probe_timeout_seconds then
    probe = nil
    log("[SB2] host: universe host did not answer in " .. cfg.probe_timeout_seconds .. " s, using player host (S-B)", "warn")
    startStandalone()
  end
end

-- Internal
local function standbyStep(dt)
  if migrate_promise ~= nil and migrate_promise:finished() then
    local p = migrate_promise
    migrate_promise = nil
    local r = p:succeeded() and p:result() or nil
    if type(r) == "table" and r.ok == true then
      log("[SB2] host: migration offer answered: migrated=" .. tostring(r.migrated) .. " " .. tostring(r.reason or ""))
    else
      log("[SB2] host: migration offer failed: " .. tostring(p:succeeded() and (type(r) == "table" and r.reason) or p:error()), "warn")
    end
  end
  if promise ~= nil then
    if relay:inflightId() ~= promise_id then
      promise = nil
    elseif promise:finished() then
      local pr, id = promise, promise_id
      promise, promise_id = nil, nil
      if pr:succeeded() then relay:onResponse(id, true, pr:result()) else relay:onResponse(id, false, pr:error()) end
    end
  end
  if mirror_client ~= nil then
    local mok, merr = pcall(mirrorStep, dt)
    if not mok then
      mirror_promise = nil
      log("[SB2] host: mirror step failed: " .. tostring(merr), "warn")
    end
  end
  local key = worldKey()
  if visit_summary ~= nil then
    local sok, serr = pcall(visit_summary.step, visit_summary, dt, key)
    if not sok then
      visit_summary = nil
      log("[SB2_GOSSIP] disabled: summary step failed: " .. tostring(serr), "warn")
    end
  end
  if fleet_radio ~= nil then
    local rok, rerr = pcall(fleet_radio.step, fleet_radio, dt)
    if not rok then
      fleet_radio = nil
      log("[SB2_FLEET] radio disabled this session: " .. tostring(rerr), "warn")
    end
  end
  if sector_watch ~= nil then
    local wok, werr = pcall(sector_watch.step, sector_watch, dt)
    if not wok then
      sector_watch = nil
      log("[SB2_SECTORS] radio disabled this session: " .. tostring(werr), "warn")
    end
  end
  if customs ~= nil then
    local cok, cerr = pcall(customs.step, customs, dt, key)
    if not cok then
      customs = nil
      log("[SB2_SMUGGLING] customs disabled this session: " .. tostring(cerr), "error")
    end
  end
  local req = relay:poll(dt, key)
  if req ~= nil then
    if req.via == "universe" then
      promise = universe.sendServerUniverseMessage(req.message, req.args)
    else
      promise = world.sendEntityMessage(req.target, req.message, req.args)
    end
    promise_id = req.id
  end
end

-- Internal: `sb2.host.bossReport` od encounteru bossa: zaradi report do outboxu (retry, dedupe podla report_id).
-- Bez universe hosta (S-B) denník nie je, report ostane iba vo world property encounteru.
local function setupBossReports()
  boss_outbox = sb2_boss_report.newOutbox({ log = log })
  message.setHandler(sb2_host_protocol.MSG.bossReport, function(_, _, report)
    if mode == "standalone" or mode == "failed" then return { ok = false, reason = "no_event_log" } end
    local coords = nil
    local cok, sys = pcall(function() return celestial.currentSystem() end)
    if cok and type(sys) == "table" and type(sys.location) == "table" and #sys.location >= 3 then
      coords = { sys.location[1], sys.location[2], sys.location[3] }
    end
    local status, why = boss_outbox:add(report, coords)
    if status == nil then
      log("[SB2] host: boss report refused: " .. tostring(why), "warn")
      return { ok = false, reason = "bad_report", detail = why }
    end
    return { ok = true, status = status }
  end)
end

-- Internal: odosle dalsi report serveru (po jednom); odpoved { ok } vyhodi report, chyba = retry
local function bossStep(dt)
  if boss_promise ~= nil then
    if not boss_promise.p:finished() then return end
    local bp = boss_promise
    boss_promise = nil
    local good = false
    if bp.p:succeeded() then
      local r = bp.p:result()
      good = type(r) == "table" and r.ok == true  -- aj accepted = false (denník vypnutý): server rozhodol, nezasielat znova
      if good and r.accepted == false then log("[SB2] host: boss report " .. bp.id .. " not logged (event log disabled)", "info") end
    else
      log("[SB2] host: boss report " .. bp.id .. " failed: " .. tostring(bp.p:error()) .. ", retrying later", "warn")
    end
    boss_outbox:onReply(bp.id, good)
    return
  end
  local req = boss_outbox:poll(dt)
  if req == nil then return end
  boss_promise = { id = req.report.report_id, p = universe.sendServerUniverseMessage(UMSG.bossReport,
    { report = req.report, system = req.system }) }
end

-- Internal: ohlasi hraca reputacii (uuid, meno, rasa pre start domovskej frakcie); raz za session, pri strate
-- spravy najviac 3 pokusy. Odpoved { ok = false } (reputacia vypnuta) sa neopakuje.
local rep_hello = { tries = 0, promise = nil, done = false }
local function repHelloStep()
  if rep_hello.done then return end
  if rep_hello.promise ~= nil then
    if not rep_hello.promise:finished() then return end
    rep_hello.done = rep_hello.promise:succeeded() or rep_hello.tries >= 3
    rep_hello.promise = nil
    return
  end
  if type(player) ~= "table" or type(player.uniqueId) ~= "function" then rep_hello.done = true; return end
  rep_hello.tries = rep_hello.tries + 1
  local name = nil
  pcall(function() name = world.entityName(player.id()) end)
  local race = nil
  pcall(function() race = player.species() end)
  rep_hello.promise = universe.sendServerUniverseMessage(UMSG.repHello,
    { v = 1, uuid = player.uniqueId(), name = name, race = race })
  if rep_hello.promise == nil then rep_hello.done = true end
end

function init()
  sb2_fu_check.assertPresent() -- tvrda zavislost na FU, viz sb2_fu_check.lua
  local ok, err = pcall(function()
    cfg = sb2_host_protocol.loadConfig()
    ctx = sb2_economy_day.buildContext({ log = log })
    auto_cfg = sb2_auto_station.loadConfig()
  end)
  guarded(sb2_host_protocol.MSG.register, function(args) return host:registerStation(args) end)
  guarded(sb2_host_protocol.MSG.status, function(args) return host:statusReply(args.station_id) end)
  guarded(sb2_host_protocol.MSG.factions, function() return host:factionsView() end)
  local bok, berr = pcall(setupBossReports)
  if not bok then
    boss_outbox = nil
    log("[SB2] host: boss reports disabled, setup failed: " .. tostring(berr), "warn")
  end
  if ok and cfg.mirror_enabled == true then
    local mok, merr = pcall(setupMirror)
    if not mok then
      mirror_client = nil
      log("[SB2] host: mirror disabled, setup failed: " .. tostring(merr), "warn")
    end
  end
  if not ok then
    mode = "failed"
    init_error = tostring(err)
    log("[SB2] P0 host init failed, economy disabled this session: " .. init_error, "error")
    return
  end
  if universeApi() then
    local sok, p = pcall(function() return universe.sendServerUniverseMessage(UMSG.status) end)
    if sok and p ~= nil then
      probe = { promise = p, t = 0 }
      return
    end
    log("[SB2] host: cannot query the universe host (" .. tostring(p) .. "), using player host (S-B)", "warn")
  end
  startStandalone()
end

function update(dt)
  if boss_outbox ~= nil and mode == "standby" and universeApi() then
    local bok, berr = pcall(bossStep, dt)
    if not bok then
      boss_promise = nil
      log("[SB2] host: boss report step failed: " .. tostring(berr), "warn")
    end
  end
  if mode == "probing" then
    local ok, err = pcall(probeStep, dt)
    if not ok then
      probe = nil
      log("[SB2] host: universe probe failed (" .. tostring(err) .. "), using player host (S-B)", "warn")
      startStandalone()
    end
  elseif mode == "standby" then
    local hok, herr = pcall(repHelloStep)
    if not hok then
      rep_hello.done = true
      log("[SB2] host: reputation hello failed: " .. tostring(herr), "warn")
    end
    local ok, err = pcall(standbyStep, dt)
    if not ok then
      mode = "failed"
      log("[SB2] host: P0 agent relay stopped: " .. tostring(err), "error")
    end
  elseif mode == "standalone" and host ~= nil and host.state == "running" then
    local ok, err = pcall(function()
      if promise ~= nil then
        if host:inflightId() ~= promise_id then
          promise = nil  -- host request vyprsal, neskora odpoved by sa aj tak ignorovala
        elseif promise:finished() then
          local p, id = promise, promise_id
          promise, promise_id = nil, nil
          if p:succeeded() then host:onResponse(id, true, p:result()) else host:onResponse(id, false, p:error()) end
        end
      end
      local req = host:poll(dt, worldKey())
      if req ~= nil then
        promise = world.sendEntityMessage(req.target, req.message, req.args)
        promise_id = req.id
      end
    end)
    if not ok then host:fail("update failed: " .. tostring(err)) end
  end
end

function uninit()
  if mode == "standalone" and host ~= nil and host.state == "running" then host:flush() end
end

_G["sb2_economy_host"] = sb2_economy_host
return sb2_economy_host
