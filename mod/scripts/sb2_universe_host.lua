-- mod/scripts/sb2_universe_host.lua
-- Serverovy universe skriptovy kontext (OpenStarbound `universe_server.config` ->
-- `scriptContexts`, docs/engine-fork.md F2): denny krok ekonomiky bezi bez ohladu na to,
-- v akom svete su hraci. Stav je v mod storage (backend S-D). Logiku drzi sb2_host_core
-- (ten isty kod ako player host S-B, len bez agenta stanice: poll() bez sveta robi iba
-- hodiny + denny krok + autosave). Tento subor je engine glue: backend, marker, hooky.
-- Marker poskodeneho/zmazaneho storage: universe kontext nema player ani world, preto
-- zije v `root.get/setConfiguration` (storage/starbound.config), t.j. v inom subore nez
-- storage/modstorage/*.json (rozhodnutie v PR "e2-universe-tick").
-- Na vanille sa skript nenacita (patch je guardovany na /scriptContexts); ak by sa predsa
-- nacital bez mod storage API, raz zaloguje a nerobi nic.
-- Spravy (message.setHandler v universe kontexte, volane z player hosta a panelu cez
-- universe.sendServerUniverseMessage): status, register, factions, relayHello, relayCommit,
-- migrate (sb2_host_protocol.UMSG). Migracia S-B -> mod storage: ak storage nema ziadny
-- stav, host chvilu caka (migration_grace_seconds) na rozhodnutie admin klienta; potom vytvori
-- novy vesmir. Existujuci stav v mod storage sa nikdy neprepise.
-- Co-op zrkadlo (F4, sb2_mirror): po dennom kroku a po zmene (register, doruceni) server s
-- throttlom broadcastne delta (`sb2.mirror.*`), novemu klientovi posle full cez sendToClient
-- (acceptConnection) a na `sb2.universe.mirrorResync` aj dalsie full. Vyzaduje env.net
-- (universe.broadcast/sendToClient/clientSupportsBroadcast); bez nej (vanilla, stary engine) sa nic nedeje.
-- Used by: OpenStarbound UniverseServer (init/update/uninit/acceptConnection/doDisconnection)
-- Performance: update() bez prace = jedno os.time() a porovnanie; ziadny prechod stanic per tick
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
local sb2_mirror = sb2_load("sb2_mirror")

local sb2_universe_host = {}

sb2_universe_host.SCHEMA_VERSION = 1
sb2_universe_host.CONTEXT = "universe"
-- mod storage kluce (backend pridava prefix sb2/universe/)
sb2_universe_host.HOST_ACTIVE_KEY = "host_active"
sb2_universe_host.SERVER_INFO_KEY = "universe_server"
-- kluc v storage/starbound.config (marker, nezavisly od mod storage)
sb2_universe_host.MARKER_CONFIG_KEY = "sb2_universe_marker"

local UniverseHost = {}
UniverseHost.__index = UniverseHost

-- Public API (stable)
-- Marker nad root.get/setConfiguration (OSB). `api` = { get, set } iba pre testy.
-- Zapis sa preskoci, ak je hodnota rovnaka (backend ho vola pri kazdom save).
function sb2_universe_host.newConfigMarker(api)
  if api == nil then
    sb2_util.require(type(root) == "table" and type(root.getConfiguration) == "function"
      and type(root.setConfiguration) == "function",
      "universe marker requires root.get/setConfiguration (OpenStarbound)")
    -- Internal: binding sa vola z lokalnych closures (nie ako tail call)
    api = {
      get = function(k) local v = root.getConfiguration(k); return v end,
      set = function(k, v) root.setConfiguration(k, v) end,
    }
  end
  local key = sb2_universe_host.MARKER_CONFIG_KEY
  local last = nil
  return {
    get = function() return api.get(key) end,
    set = function(v)
      if v ~= nil and last ~= nil and last.had_state == v.had_state and last.backend == v.backend then return end
      api.set(key, v)
      last = v
    end,
  }
end

-- Public API (stable)
-- Cita znacku "universe host je aktivny" z mod storage (player host cez nu ustupi).
-- `inner` = mod storage backend (sb2_storage.newModStorageBackend). Vrati tabulku
-- { schema_version, since, context, day } alebo nil.
function sb2_universe_host.readHostActive(inner)
  sb2_util.require(type(inner) == "table" and type(inner.load) == "function", "readHostActive: backend required")
  local rec = inner.load(sb2_universe_host.HOST_ACTIVE_KEY)
  if type(rec) == "table" and rec.context == sb2_universe_host.CONTEXT then return rec end
  return nil
end

-- Internal
local function _log(self, msg, level) self.env.log(msg, level) end

-- Public API (stable)
-- env = { inner = mod storage backend (load/save/flush), backend = sectioned universe backend
--         nad inner, ctx = sb2_economy_day context, cfg = sb2_host_protocol config,
--         log(msg, level), make_seed(), make_uid(), clock() -> sekundy (os.time), set_update_delta(n)|nil,
--         await_migration = bool (bez stavu cakaj cfg.migration_grace_seconds na migraciu),
--         is_admin_uuid(uuids) -> bool (kto smie migrovat; bez neho sa migracia odmietne) }
function sb2_universe_host.new(env)
  sb2_util.require(type(env) == "table", "universe host: env required")
  for _, name in ipairs({ "inner", "backend", "ctx", "cfg" }) do
    sb2_util.require(type(env[name]) == "table", "universe host: env." .. name .. " required")
  end
  for _, name in ipairs({ "log", "make_seed", "make_uid", "clock" }) do
    sb2_util.require(type(env[name]) == "function", "universe host: env." .. name .. " must be a function")
  end
  local core = sb2_host_core.new({ backend = env.backend, ctx = env.ctx, cfg = env.cfg, log = env.log,
    make_seed = env.make_seed, make_uid = env.make_uid, allow_create = not env.await_migration,
    auto_cfg = env.auto_cfg })
  if env.net ~= nil then
    sb2_util.require(type(env.net) == "table" and type(env.net.broadcast) == "function"
      and type(env.net.sendToClient) == "function" and type(env.net.supports) == "function"
      and type(env.net.isConnected) == "function", "universe host: env.net needs broadcast/sendToClient/supports/isConnected")
  end
  return setmetatable({ env = env, core = core, state = "new", last_clock = nil, await_left = 0,
    clients = {}, client_count = 0, warned_negative = false, mirror = nil, mirror_dirty = false,
    mirror_wait = 0, mirror_clients = {}, mirror_resync_at = {}, mirror_stats = { broadcasts = 0, fulls = 0 } }, UniverseHost)
end

-- Internal: zapis small kluca; chyba nezhodi server (hooky su len diagnostika)
local function _saveInfo(self, key, value)
  local ok, err = pcall(self.env.inner.save, key, value)
  if not ok then _log(self, "[SB2_UNIVERSE] warning: cannot save '" .. key .. "': " .. tostring(err), "warn") end
  return ok
end

-- Internal: odosle zoznam sprav broadcastom; vrati pocet klientov (min), ktorym to prislo.
-- Odmietnuty broadcast (0 pri pripojenych klientoch s podporou) = error + marker `reset`.
local function _mirrorBroadcast(self, messages, allow_reset)
  local net, delivered = self.env.net, nil
  for i = 1, #messages do
    local m = messages[i]
    local ok, res = pcall(net.broadcast, m.name, m.args)
    if not ok then _log(self, "[SB2_UNIVERSE] error: mirror broadcast failed: " .. tostring(res), "error") end
    local n = ok and tonumber(res) or 0
    delivered = delivered == nil and n or math.min(delivered, n)
    self.mirror_stats.broadcasts = self.mirror_stats.broadcasts + 1
    local capable = 0
    for _ in pairs(self.mirror_clients) do capable = capable + 1 end
    if n == 0 and capable > 0 then
      _log(self, "[SB2_UNIVERSE] error: mirror broadcast seq " .. tostring(m.args.seq) .. " was rejected ("
        .. #messages .. " messages, clients " .. capable .. "), sending a resync marker", "error")
      if allow_reset then
        local r = self.mirror:resetMessage("broadcast_rejected")
        pcall(net.broadcast, r.name, r.args)
      end
      return 0
    end
  end
  return delivered or 0
end

-- Internal: prestavba entries z aktualneho stavu a publish; broadcast zmien (volaj iba pri dirty)
local function _mirrorPublish(self)
  local core = self.core
  self.mirror_dirty = false
  self.mirror_wait = self.env.cfg.mirror_throttle_seconds
  local entries = sb2_mirror.collect(core.universe, core.faction)
  local messages = self.mirror:publish(entries)
  if #messages == 0 then return end
  local n = _mirrorBroadcast(self, messages, true)
  if core:day() ~= self.mirror_logged_day then
    self.mirror_logged_day = core:day()
    _log(self, "[SB2_UNIVERSE] mirror seq " .. self.mirror.seq .. " day " .. core:day() .. ": " .. #messages
      .. " message(s) to " .. n .. " client(s)", "info")
  end
end

-- Internal: dirty -> publish (volane pred full snapshotom, aby bol aktualny)
local function _mirrorSync(self)
  if self.mirror ~= nil and self.mirror_dirty then
    local ok, err = pcall(_mirrorPublish, self)
    if not ok then
      _log(self, "[SB2_UNIVERSE] error: mirror publish failed, clients will use the request path: " .. tostring(err), "error")
    end
  end
end

-- Internal: full snapshot jednemu klientovi; vrati true, pocet casti
local function _mirrorSendFull(self, client_id)
  local net = self.env.net
  local messages = self.mirror:fullMessages()
  for i = 1, #messages do
    local ok, sent = pcall(net.sendToClient, client_id, messages[i].name, messages[i].args)
    if not ok or sent ~= true then
      _log(self, "[SB2_UNIVERSE] warning: mirror full snapshot part " .. i .. "/" .. #messages .. " to client "
        .. tostring(client_id) .. " was not sent (" .. tostring(sent) .. ")", "warn")
      return false, #messages
    end
  end
  self.mirror_stats.fulls = self.mirror_stats.fulls + 1
  _log(self, "[SB2_UNIVERSE] mirror full snapshot to client " .. tostring(client_id) .. ": seq " .. self.mirror.seq
    .. ", " .. #messages .. " part(s)", "info")
  return true, #messages
end

-- Internal: je klient schopny prijat broadcast? (vanilla klient: nie, pouziva request cestu)
local function _mirrorRegisterClient(self, client_id)
  local ok, sup = pcall(self.env.net.supports, client_id)
  if ok and sup == true then
    self.mirror_clients[client_id] = true
    return true
  end
  _log(self, "[SB2_UNIVERSE] client " .. tostring(client_id) .. " does not support broadcast (vanilla), "
    .. "no mirror, it uses the request path", "info")
  return false
end

-- Internal: start zrkadla po tom, co core bezi (baseline bez sprav + full pre uz pripojenych)
local function _mirrorStart(self)
  if self.env.net == nil or self.env.cfg.mirror_enabled ~= true then return end
  local cfg = self.env.cfg
  self.mirror = sb2_mirror.newServer({ epoch = "e" .. tostring(self.env.clock()), max_bytes = cfg.mirror_max_bytes,
    max_delta_parts = cfg.mirror_max_delta_parts, max_full_parts = cfg.mirror_max_full_parts, log = self.env.log })
  self.mirror:baseline(sb2_mirror.collect(self.core.universe, self.core.faction))
  self.mirror_dirty, self.mirror_wait = false, 0
  for id in pairs(self.clients) do
    if _mirrorRegisterClient(self, id) then _mirrorSendFull(self, id) end
  end
end

-- Internal: spolocny start po tom, co core bezi (init, migracia, koniec cakania)
local function _start(self)
  local core = self.core
  if core.universe.clock_source ~= sb2_universe_host.CONTEXT then
    core.universe.clock_source = sb2_universe_host.CONTEXT
    core.dirty.core = true
    core:flush()
  end
  self.last_clock = self.env.clock()
  self.host_since = self.last_clock
  self.state = "running"
  _saveInfo(self, sb2_universe_host.HOST_ACTIVE_KEY, { schema_version = sb2_universe_host.SCHEMA_VERSION,
    since = self.host_since, context = sb2_universe_host.CONTEXT, day = core:day() })
  sb2_storage.flush(self.env.inner)
  if self.env.set_update_delta and core.ctx.day_cfg.host_update_delta > 1 then
    self.env.set_update_delta(core.ctx.day_cfg.host_update_delta)
  end
  _log(self, "[SB2_UNIVERSE] running, day " .. core:day() .. ", backend " .. tostring(core.universe.backend), "info")
  local mok, merr = pcall(_mirrorStart, self)
  if not mok then
    self.mirror = nil
    _log(self, "[SB2_UNIVERSE] error: mirror disabled, start failed: " .. tostring(merr), "error")
  end
end

-- Internal
local function _failed(self)
  _log(self, "[SB2_UNIVERSE] P0 init failed, economy disabled this session: " .. tostring(self.core.error)
    .. " (if the storage file was deleted on purpose, remove key '" .. sb2_universe_host.MARKER_CONFIG_KEY
    .. "' from storage/starbound.config)", "error")
  self.state = "failed"
end

-- Public API (stable)
-- Nacita/vytvori universe stav, nastavi clock_source = "universe" a zapise host_active.
-- Vrati true (running alebo awaiting migration) / false (zlyhalo, nic sa nezapisuje).
-- Bez stavu a s await_migration ostane v "awaiting" (host_active sa nezapisuje, tick nebezi).
function UniverseHost:init()
  local core = self.core
  local ok = core:init()
  if core.state == "awaiting" then
    self.state = "awaiting"
    self.await_left = self.env.cfg.migration_grace_seconds
    self.last_clock = self.env.clock()
    _log(self, "[SB2_UNIVERSE] no economy state in mod storage, waiting up to " .. self.await_left
      .. " s for a migration decision from the host player", "info")
    return true
  end
  if not ok then _failed(self); return false end
  _start(self)
  return true
end

-- Public API (stable)
-- Volane enginom (bez argumentu): dt = delta os.time(). Krok ekonomiky aj flush mod storage
-- iba ked sa v hoste nieco zapisalo (den alebo autosave).
function UniverseHost:update(dt)
  if self.state ~= "running" and self.state ~= "awaiting" then return end
  local now = self.env.clock()
  if type(dt) ~= "number" then dt = now - self.last_clock end
  self.last_clock = now
  if self.state == "awaiting" then
    -- bez rozhodnutia o migracii do konca lehoty: novy vesmir (S-B stav hraca ostane nedotknuty)
    self.await_left = self.await_left - math.max(dt, 0)
    if self.await_left <= 0 then
      _log(self, "[SB2_UNIVERSE] warning: no migration decision in time, creating a new universe "
        .. "(an existing S-B state in the player property is left untouched and ignored)", "warn")
      if self.core:createNew() then _start(self) else _failed(self) end
    end
    return
  end
  if dt < 0 then
    if not self.warned_negative then
      self.warned_negative = true
      _log(self, "[SB2_UNIVERSE] warning: wall clock went backwards, ignoring negative delta", "warn")
    end
    dt = 0
  end
  local core = self.core
  local day_before, saved_before = core:day(), core.last_save
  core:poll(dt, nil)
  if core.state ~= "running" then
    self.state = "failed"
    _log(self, "[SB2_UNIVERSE] P0 economy stopped: " .. tostring(core.error), "error")
    return
  end
  if core.last_save ~= saved_before then sb2_storage.flush(self.env.inner) end
  if self.mirror ~= nil then
    -- hot path: iba dekrement a porovnanie; prace je az pri zmene (den = ihned, inak throttle)
    if self.mirror_wait > 0 then self.mirror_wait = self.mirror_wait - dt end
    if core:day() ~= day_before then self.mirror_dirty, self.mirror_wait = true, 0 end
    if self.mirror_dirty and self.mirror_wait <= 0 then _mirrorSync(self) end
  end
  if core:day() ~= day_before then
    _log(self, "[SB2_UNIVERSE] day " .. core:day(), "info")
    _saveInfo(self, sb2_universe_host.HOST_ACTIVE_KEY, { schema_version = sb2_universe_host.SCHEMA_VERSION,
      since = self.host_since, context = sb2_universe_host.CONTEXT, day = core:day() })
  end
end

-- Public API (stable)
function UniverseHost:uninit()
  if self.state == "running" then
    self.core:flush()
    sb2_storage.flush(self.env.inner)
    -- hostitel uz nebezi: player host sa moze vratit (znacka sa maze, nie prepisuje)
    pcall(self.env.inner.delete, sb2_universe_host.HOST_ACTIVE_KEY)
    sb2_storage.flush(self.env.inner)
  end
  self.state = "stopped"
end

-- Internal
local function _saveClients(self)
  _saveInfo(self, sb2_universe_host.SERVER_INFO_KEY, { schema_version = sb2_universe_host.SCHEMA_VERSION,
    clients = self.client_count })
end

-- Public API (stable)
-- Hook enginu: iba zaloguje a ulozi pocet klientov (pre buduci Trading Company).
function UniverseHost:acceptConnection(client_id)
  if self.state ~= "running" and self.state ~= "awaiting" then return end
  if not self.clients[client_id] then
    self.clients[client_id] = true
    self.client_count = self.client_count + 1
  end
  -- pocas cakania na migraciu iba evidencia; mirror full dostane klient pri starte (_mirrorStart)
  if self.state ~= "running" then return end
  _log(self, "[SB2_UNIVERSE] client " .. tostring(client_id) .. " connected, clients " .. self.client_count, "info")
  _saveClients(self)
  if self.mirror ~= nil and _mirrorRegisterClient(self, client_id) then
    _mirrorSync(self)
    _mirrorSendFull(self, client_id)
  end
end

-- Public API (stable)
function UniverseHost:doDisconnection(client_id)
  if self.state ~= "running" and self.state ~= "awaiting" then return end
  if self.clients[client_id] then
    self.clients[client_id] = nil
    self.client_count = self.client_count - 1
  end
  self.mirror_clients[client_id], self.mirror_resync_at[client_id] = nil, nil
  _log(self, "[SB2_UNIVERSE] client " .. tostring(client_id) .. " disconnected, clients " .. self.client_count, "info")
  _saveClients(self)
end

-- Public API (stable)
-- Odpoved na sb2.universe.status. Player host podla nej vie, ze universe host bezi (aj ked
-- zlyhal: vtedy S-B NEMA nastupit, vznikla by druha ekonomika).
function UniverseHost:statusReply()
  local u = self.core.universe
  return { ok = true, context = sb2_universe_host.CONTEXT, host_state = self.state, since = self.host_since,
    day = u and self.core:day() or nil, backend = u and u.backend or "mod_storage",
    uid = u and u.universe_id or nil, protocol = self.env.cfg.protocol_version,
    awaiting_migration = self.state == "awaiting",
    mirror = self.mirror ~= nil and { version = sb2_mirror.SCHEMA_VERSION, epoch = self.mirror.epoch,
      seq = self.mirror.seq } or nil }
end

-- Public API (stable)
-- Klient (pri diere v seq, po restarte servera, ...) si vypyta full snapshot. client_id z args
-- (klient posiela universe.connectionId()) alebo z volajuceho spojenia; musi byt pripojeny a
-- schopny prijat broadcast. Opakovane ziadosti sa tlmia (mirror_server_resync_cooldown_seconds).
-- args = { client_id, reason, seq, epoch }; vrati { ok, seq, parts } | { ok = false, reason }.
function UniverseHost:mirrorResync(args, caller_id)
  if self.mirror == nil or self.state ~= "running" then return { ok = false, reason = "mirror_off" } end
  local id = type(args) == "table" and type(args.client_id) == "number" and args.client_id or caller_id
  if type(id) ~= "number" then return { ok = false, reason = "bad_request", detail = "client_id required" } end
  local cok, connected = pcall(self.env.net.isConnected, id)
  if not cok or connected ~= true then return { ok = false, reason = "unknown_client" } end
  if not _mirrorRegisterClient(self, id) then return { ok = false, reason = "unsupported_client" } end
  local now = self.env.clock()
  local last = self.mirror_resync_at[id]
  local cooldown = self.env.cfg.mirror_server_resync_cooldown_seconds
  if last ~= nil and now - last < cooldown then
    return { ok = false, reason = "throttled", retry_after = cooldown - (now - last) }
  end
  self.mirror_resync_at[id] = now
  _log(self, "[SB2_UNIVERSE] mirror resync requested by client " .. tostring(id) .. " ("
    .. tostring(type(args) == "table" and args.reason or nil) .. ")", "info")
  _mirrorSync(self)
  local sent, parts = _mirrorSendFull(self, id)
  if not sent then return { ok = false, reason = "send_failed" } end
  return { ok = true, seq = self.mirror.seq, parts = parts }
end

-- Public API (stable)
-- Migracia S-B stavu z player hosta (iba z "awaiting", iba od admin klienta, iba raz).
-- args = { uuids, decision = "state"|"none", universe, faction }
function UniverseHost:migrate(args)
  if type(args) ~= "table" or (args.decision ~= "state" and args.decision ~= "none") then
    return { ok = false, reason = "bad_request", detail = "decision must be 'state' or 'none'" }
  end
  if self.state ~= "awaiting" then
    return { ok = true, migrated = false, reason = "has_state", host_state = self.state }
  end
  if type(self.env.is_admin_uuid) ~= "function" or not self.env.is_admin_uuid(args.uuids) then
    _log(self, "[SB2_UNIVERSE] warning: migration offer refused, sender is not a connected admin client", "warn")
    return { ok = false, reason = "not_admin" }
  end
  if args.decision == "none" then
    if self.core:createNew() then _start(self) else _failed(self); return { ok = false, reason = "host_failed" } end
    return { ok = true, migrated = false, reason = "no_state" }
  end
  if not self.core:adoptMigrated(args.universe, args.faction) then
    self.state = "failed"
    _log(self, "[SB2_UNIVERSE] P0 migration failed: " .. tostring(self.core.error), "error")
    return { ok = false, reason = "migration_failed", detail = self.core.error }
  end
  _start(self)
  return { ok = true, migrated = true, day = self.core:day() }
end

-- Public API (stable)
-- Dispatcher sprav (UMSG). Chyba v handleri sa vrati ako { ok = false } (server nespadne).
function UniverseHost:handleMessage(name, args, caller_id)
  local M = sb2_host_protocol.UMSG
  args = args or {}
  local ok, reply = pcall(function()
    if name == M.status then return self:statusReply() end
    if name == M.migrate then return self:migrate(args) end
    if name == M.mirrorResync then return self:mirrorResync(args, caller_id) end
    if name == M.register then
      local r = self.core:registerStation(args)
      if r.new then sb2_storage.flush(self.env.inner); self.mirror_dirty = true end
      return r
    end
    if name == M.factions then return self.core:factionsView() end
    if name == M.relayHello then return self.core:relayHello(args.reply) end
    if name == M.relayCommit then
      local r = self.core:relayCommit(args)
      if r.committed then sb2_storage.flush(self.env.inner); self.mirror_dirty = true end
      return r
    end
    return { ok = false, reason = "unknown_message", detail = tostring(name) }
  end)
  if not ok then
    _log(self, "[SB2_UNIVERSE] message " .. tostring(name) .. " failed: " .. tostring(reply), "error")
    return { ok = false, reason = "error", detail = tostring(reply) }
  end
  return reply
end

-- Internal: engine glue --------------------------------------------------------------
local instance = nil
local warned_unavailable = false

local function engineLog(msg, level)
  if level == "error" then sb.logError(msg) elseif level == "warn" then sb.logWarn(msg) else sb.logInfo(msg) end
end

-- Internal: true ak ide o serverovy universe kontext s mod storage (OSB)
local function engineAvailable()
  return type(universe) == "table" and type(universe.clientIds) == "function"
    and sb2_storage.detectUniverseBackend() == "mod_storage"
end

-- Internal: je medzi pripojenymi admin klientmi niekto s jednou z tychto uuid? (migracia S-B)
local function engineIsAdminUuid(uuids)
  if type(uuids) ~= "table" then return false end
  for _, id in ipairs(universe.clientIds()) do
    if universe.isAdmin(id) then
      local uuid = universe.uuidForClient(id)
      for _, candidate in pairs(uuids) do
        if candidate == uuid then return true end
      end
    end
  end
  return false
end

-- Internal: handlery sprav z player hosta / panelu; bez instancie (setup zlyhal) odpovie status "failed",
-- aby player host nespustil druhu (S-B) ekonomiku.
local function engineSetHandlers()
  if type(message) ~= "table" or type(message.setHandler) ~= "function" then
    engineLog("[SB2_UNIVERSE] warning: message.setHandler not available, player hosts cannot reach the universe host", "warn")
    return
  end
  for _, name in pairs(sb2_host_protocol.UMSG) do
    message.setHandler(name, function(conn, _, args)
      if instance ~= nil then return instance:handleMessage(name, args, conn) end
      if name == sb2_host_protocol.UMSG.status then
        return { ok = true, context = sb2_universe_host.CONTEXT, host_state = "failed", awaiting_migration = false }
      end
      return { ok = false, reason = "host_failed" }
    end)
  end
end

-- Internal: F4 sietove API (OpenStarbound); nil = bez zrkadla (vanilla / stary engine)
local function engineNet()
  if type(universe) ~= "table" or type(universe.broadcast) ~= "function" or type(universe.sendToClient) ~= "function"
    or type(universe.clientSupportsBroadcast) ~= "function" or type(universe.isConnectedClient) ~= "function" then
    return nil
  end
  return {
    broadcast = function(name, args) local n = universe.broadcast(name, args); return n end,
    sendToClient = function(id, name, args) local ok = universe.sendToClient(id, name, args); return ok end,
    supports = function(id) local ok = universe.clientSupportsBroadcast(id); return ok end,
    isConnected = function(id) local ok = universe.isConnectedClient(id); return ok end,
  }
end

local function engineInit()
  if not engineAvailable() then
    if not warned_unavailable then
      warned_unavailable = true
      engineLog("[SB2_UNIVERSE] mod storage / universe API not available (vanilla engine?), universe tick disabled", "info")
    end
    return
  end
  engineSetHandlers()
  local ok, err = pcall(function()
    local cfg = sb2_host_protocol.loadConfig()
    local auto_cfg = sb2_auto_station.loadConfig()
    local ctx = sb2_economy_day.buildContext({ log = engineLog })
    local inner = sb2_storage.newModStorageBackend({ marker = sb2_universe_host.newConfigMarker(), log = engineLog,
      soft_limit_bytes = cfg.mod_storage_soft_limit_bytes })
    local admin_api = type(universe.isAdmin) == "function" and type(universe.uuidForClient) == "function"
    instance = sb2_universe_host.new({ inner = inner,
      await_migration = admin_api and cfg.migration_grace_seconds > 0,
      is_admin_uuid = admin_api and engineIsAdminUuid or nil, net = engineNet(), backend = sb2_storage.newUniverseBackend(inner),
      ctx = ctx, cfg = cfg, auto_cfg = auto_cfg, log = engineLog,
      make_seed = function() return sb.makeUuid() end,
      make_uid = function() return string.sub(sb.makeUuid(), 1, cfg.universe_id_length) end,
      clock = function()
        sb2_util.require(type(os) == "table" and type(os.time) == "function", "os.time not available")
        return os.time()
      end,
      set_update_delta = (type(script) == "table" and type(script.setUpdateDelta) == "function")
        and function(n) script.setUpdateDelta(n) end or nil })
  end)
  if not ok then
    instance = nil
    engineLog("[SB2_UNIVERSE] P0 setup failed, economy disabled this session: " .. tostring(err), "error")
    return
  end
  instance:init()
end

-- Internal: hooky enginu pre serverovy universe kontext. Instaluje ich vstupny skript
-- /scripts/sb2_universe_main.lua: na OpenStarbound nie su `sb` ani `universe` dostupne pocas
-- nacitania chunku (pribudnu az pred init), preto podmienka nizsie v hre neplati.
sb2_universe_host.engineHooks = {
  init = engineInit,
  update = function(dt) if instance ~= nil then instance:update(dt) end end,
  uninit = function() if instance ~= nil then instance:uninit() end end,
  acceptConnection = function(id) if instance ~= nil then instance:acceptConnection(id) end end,
  doDisconnection = function(id) if instance ~= nil then instance:doDisconnection(id) end end,
}

-- Ak je universe API dostupne uz pri nacitani (testy, buduce enginy), hooky sa nainstaluju hned;
-- v player kontexte sa neinstaluju (require z player skriptu nesmie prepisat jeho init/update).
if type(universe) == "table" and type(universe.clientIds) == "function" then
  for name, fn in pairs(sb2_universe_host.engineHooks) do _G[name] = fn end
end

_G["sb2_universe_host"] = sb2_universe_host
return sb2_universe_host
