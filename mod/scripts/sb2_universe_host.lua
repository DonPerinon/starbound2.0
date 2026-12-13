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
--         log(msg, level), make_seed(), make_uid(), clock() -> sekundy (os.time), set_update_delta(n)|nil }
function sb2_universe_host.new(env)
  sb2_util.require(type(env) == "table", "universe host: env required")
  for _, name in ipairs({ "inner", "backend", "ctx", "cfg" }) do
    sb2_util.require(type(env[name]) == "table", "universe host: env." .. name .. " required")
  end
  for _, name in ipairs({ "log", "make_seed", "make_uid", "clock" }) do
    sb2_util.require(type(env[name]) == "function", "universe host: env." .. name .. " must be a function")
  end
  local core = sb2_host_core.new({ backend = env.backend, ctx = env.ctx, cfg = env.cfg, log = env.log,
    make_seed = env.make_seed, make_uid = env.make_uid })
  return setmetatable({ env = env, core = core, state = "new", last_clock = nil,
    clients = {}, client_count = 0, warned_negative = false }, UniverseHost)
end

-- Internal: zapis small kluca; chyba nezhodi server (hooky su len diagnostika)
local function _saveInfo(self, key, value)
  local ok, err = pcall(self.env.inner.save, key, value)
  if not ok then _log(self, "[SB2_UNIVERSE] warning: cannot save '" .. key .. "': " .. tostring(err), "warn") end
  return ok
end

-- Public API (stable)
-- Nacita/vytvori universe stav, nastavi clock_source = "universe" a zapise host_active.
-- Vrati true (running) / false (zlyhalo, nic sa nezapisuje).
function UniverseHost:init()
  local core = self.core
  if not core:init() then
    _log(self, "[SB2_UNIVERSE] P0 init failed, economy disabled this session: " .. tostring(core.error)
      .. " (if the storage file was deleted on purpose, remove key '" .. sb2_universe_host.MARKER_CONFIG_KEY
      .. "' from storage/starbound.config)", "error")
    self.state = "failed"
    return false
  end
  if core.universe.clock_source ~= sb2_universe_host.CONTEXT then
    core.universe.clock_source = sb2_universe_host.CONTEXT
    core.dirty.core = true
    core:flush()
  end
  self.last_clock = self.env.clock()
  self.state = "running"
  _saveInfo(self, sb2_universe_host.HOST_ACTIVE_KEY, { schema_version = sb2_universe_host.SCHEMA_VERSION,
    since = self.last_clock, context = sb2_universe_host.CONTEXT, day = core:day() })
  sb2_storage.flush(self.env.inner)
  if self.env.set_update_delta and core.ctx.day_cfg.host_update_delta > 1 then
    self.env.set_update_delta(core.ctx.day_cfg.host_update_delta)
  end
  _log(self, "[SB2_UNIVERSE] running, day " .. core:day(), "info")
  return true
end

-- Public API (stable)
-- Volane enginom (bez argumentu): dt = delta os.time(). Krok ekonomiky aj flush mod storage
-- iba ked sa v hoste nieco zapisalo (den alebo autosave).
function UniverseHost:update(dt)
  if self.state ~= "running" then return end
  local now = self.env.clock()
  if type(dt) ~= "number" then dt = now - self.last_clock end
  self.last_clock = now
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
  if core:day() ~= day_before then
    _log(self, "[SB2_UNIVERSE] day " .. core:day(), "info")
    _saveInfo(self, sb2_universe_host.HOST_ACTIVE_KEY, { schema_version = sb2_universe_host.SCHEMA_VERSION,
      since = self.host_since or now, context = sb2_universe_host.CONTEXT, day = core:day() })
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
  if self.state ~= "running" then return end
  if not self.clients[client_id] then
    self.clients[client_id] = true
    self.client_count = self.client_count + 1
  end
  _log(self, "[SB2_UNIVERSE] client " .. tostring(client_id) .. " connected, clients " .. self.client_count, "info")
  _saveClients(self)
end

-- Public API (stable)
function UniverseHost:doDisconnection(client_id)
  if self.state ~= "running" then return end
  if self.clients[client_id] then
    self.clients[client_id] = nil
    self.client_count = self.client_count - 1
  end
  _log(self, "[SB2_UNIVERSE] client " .. tostring(client_id) .. " disconnected, clients " .. self.client_count, "info")
  _saveClients(self)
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

local function engineInit()
  if not engineAvailable() then
    if not warned_unavailable then
      warned_unavailable = true
      engineLog("[SB2_UNIVERSE] mod storage / universe API not available (vanilla engine?), universe tick disabled", "info")
    end
    return
  end
  local ok, err = pcall(function()
    local cfg = sb2_host_protocol.loadConfig()
    local ctx = sb2_economy_day.buildContext({ log = engineLog })
    local inner = sb2_storage.newModStorageBackend({ marker = sb2_universe_host.newConfigMarker(), log = engineLog,
      soft_limit_bytes = cfg.mod_storage_soft_limit_bytes })
    instance = sb2_universe_host.new({ inner = inner, backend = sb2_storage.newUniverseBackend(inner),
      ctx = ctx, cfg = cfg, log = engineLog,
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

-- Globalne hooky enginu sa instaluju iba v serverovom universe kontexte (inak by require
-- z player skriptu prepisal jeho init/update).
if type(universe) == "table" and type(universe.clientIds) == "function" then
  _G["init"] = engineInit
  _G["update"] = function(dt) if instance ~= nil then instance:update(dt) end end
  _G["uninit"] = function() if instance ~= nil then instance:uninit() end end
  _G["acceptConnection"] = function(id) if instance ~= nil then instance:acceptConnection(id) end end
  _G["doDisconnection"] = function(id) if instance ~= nil then instance:doDisconnection(id) end end
end

_G["sb2_universe_host"] = sb2_universe_host
return sb2_universe_host
