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
-- Galaxy Event Log (docs/event-log.md): host je jediny zapisovatel; env.make_events(universe_uid) -> emitter|nil
-- (engine glue ho sklada nad vlastnym 4 MiB storage mod_history alebo nad spolocnym). Sprava
-- sb2.universe.eventLog cita dennik, sb2.universe.eventLogReset (admin) ho zalohuje a zacne novy.
-- Diagnostika `/sb2` (docs/diagnostics.md): lokalna sprava sb2.universe.diag z command processora (sb2_commands)
-- vracia hotovy text (status, day, export); export kroniky ide cez universe.writeExport (fork F9).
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
local sb2_event_log = sb2_load("sb2_event_log")
local sb2_history_storage = sb2_load("sb2_history_storage")
local sb2_event_emit = sb2_load("sb2_event_emit")
local sb2_boss_registry = sb2_load("sb2_boss_registry")
local sb2_boss_death = sb2_load("sb2_boss_death")
local sb2_bounty_host = sb2_load("sb2_bounty_host")
local sb2_bounty_config = sb2_load("sb2_bounty_config")
local sb2_contract_host = sb2_load("sb2_contract_host")
local sb2_contract_config = sb2_load("sb2_contract_config")
local sb2_job_host = sb2_load("sb2_job_host")
local sb2_job_config = sb2_load("sb2_job_config")
local sb2_rep_host = sb2_load("sb2_rep_host")
local sb2_rep_config = sb2_load("sb2_rep_config")
local sb2_smuggling_host = sb2_load("sb2_smuggling_host")
local sb2_contraband = sb2_load("sb2_contraband")
local sb2_diag = sb2_load("sb2_diag")
local sb2_company = sb2_load("sb2_company")
local sb2_company_host = sb2_load("sb2_company_host")
local sb2_i18n = sb2_load("sb2_i18n")
local sb2_power_host = sb2_load("sb2_power_host")
local sb2_power_config = sb2_load("sb2_power_config")
local sb2_assault_host = sb2_load("sb2_assault_host")
local sb2_almanac_service = sb2_load("sb2_almanac_service")
local sb2_orbital_host = sb2_load("sb2_orbital_host")
local sb2_convoy_risk = sb2_load("sb2_convoy_risk")
local sb2_sector_host = sb2_load("sb2_sector_host")
local sb2_sector_config = sb2_load("sb2_sector_config")
local sb2_sector_rules = sb2_load("sb2_sector_rules")

local sb2_universe_host = {}

sb2_universe_host.SCHEMA_VERSION = 1
sb2_universe_host.CONTEXT = "universe"
-- mod storage kluce (backend pridava prefix sb2/universe/)
sb2_universe_host.HOST_ACTIVE_KEY = "host_active"
sb2_universe_host.SERVER_INFO_KEY = "universe_server"
-- kluc v storage/starbound.config (marker, nezavisly od mod storage)
sb2_universe_host.MARKER_CONFIG_KEY = "sb2_universe_marker"
-- marker vlastneho storage dennika udalosti (poskodeny subor sa nacita ako prazdny = fail closed)
sb2_universe_host.HISTORY_MARKER_CONFIG_KEY = "sb2_history_marker"

local UniverseHost = {}
UniverseHost.__index = UniverseHost

-- Public API (stable)
-- Marker nad root.get/setConfiguration (OSB). `api` = { get, set } iba pre testy.
-- Zapis sa preskoci, ak je hodnota rovnaka (backend ho vola pri kazdom save).
function sb2_universe_host.newConfigMarker(api, config_key)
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
  local key = config_key or sb2_universe_host.MARKER_CONFIG_KEY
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
--         is_admin_uuid(uuids) -> bool (kto smie migrovat; bez neho sa migracia odmietne),
--         write_export(name, text) -> path | nil, err (universe.writeExport, fork F9; bez neho /sb2 export hlasi nepodporu),
--         slice_days = bool (denny krok po rezoch), slice_clock = fn() -> sekundy CPU | nil }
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
    auto_cfg = env.auto_cfg, slice_days = env.slice_days, slice_clock = env.slice_clock })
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

-- Internal: aditivne zrkadlove zaznamy zmluv (k/<id>) a reputacie (r/<uuid>)
local function _mirrorExtra(self, core)
  local extra = self.contracts and self.contracts:mirrorEntries(core.universe, core:day()) or nil
  if self.reputation ~= nil then
    extra = extra or {}
    for k, v in pairs(self.reputation:mirrorEntries()) do extra[k] = v end
  end
  if self.smuggling ~= nil then
    extra = extra or {}
    for k, v in pairs(self.smuggling:mirrorEntries(core:day())) do extra[k] = v end
  end
  if self.power ~= nil then  -- P2: radio flotily (kluc fr)
    extra = extra or {}
    for k, v in pairs(self.power:fleetMirror()) do extra[k] = v end
  end
  if self.jobs ~= nil then  -- nastenka: kluce j/<id>
    extra = extra or {}
    for k, v in pairs(self.jobs:mirrorEntries()) do extra[k] = v end
  end
  if self.orbital ~= nil then  -- orbitalne udalosti (kluc oe/<id>)
    extra = extra or {}
    for k, v in pairs(self.orbital:mirrorEntries(core.universe.clock_seconds or 0)) do extra[k] = v end
  end
  if self.sectors ~= nil then
    extra = extra or {}
    for k, v in pairs(self.sectors:mirrorEntries()) do extra[k] = v end
  end
  return extra
end

-- Internal: prestavba entries z aktualneho stavu a publish; broadcast zmien (volaj iba pri dirty)
local function _mirrorPublish(self)
  local core = self.core
  self.mirror_dirty = false
  self.mirror_wait = self.env.cfg.mirror_throttle_seconds
  local entries = sb2_mirror.collect(core.universe, core.faction, self.events and self.events.log or nil,
    _mirrorExtra(self, core))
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
  -- pocas rozrobeneho dna sa nepublikuje; novy klient dostane posledny publikovany snapshot
  if self.mirror ~= nil and self.mirror_dirty and not self.core:dayInProgress() then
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
  self.mirror:baseline(sb2_mirror.collect(self.core.universe, self.core.faction, self.events and self.events.log or nil,
    _mirrorExtra(self, self.core)))
  self.mirror_dirty, self.mirror_wait = false, 0
  for id in pairs(self.clients) do
    if _mirrorRegisterClient(self, id) then _mirrorSendFull(self, id) end
  end
end

-- Internal: spolocny start po tom, co core bezi (init, migracia, koniec cakania)
local function _start(self)
  local core = self.core
  -- Event Log: chyba pri otvarani ho iba vypne (ekonomika ide dalej)
  if type(self.env.make_events) == "function" then
    local eok, events = pcall(self.env.make_events, core.universe.universe_id)
    if eok and events ~= nil then
      self.events = events
      core:attachEvents(events)
    elseif not eok then
      _log(self, "[SB2_UNIVERSE] error: event log disabled, setup failed: " .. tostring(events), "error")
    end
  end
  -- Bounty Integration (docs/bounty-integration.md): chyba pri nacitani stavu ju iba vypne (ekonomika ide dalej)
  core.ctx.bounty = nil
  if type(self.env.make_bounty) == "function" then
    local bok, bounty = pcall(self.env.make_bounty, function() return self.events and self.events.log or nil end)
    if bok and bounty ~= nil then
      if bounty:init() then
        self.bounty = bounty
        core.ctx.bounty = bounty
      end
    elseif not bok then
      _log(self, "[SB2_UNIVERSE] error: bounty integration disabled, setup failed: " .. tostring(bounty), "error")
    end
  end
  -- Zmluvy na dodavky (docs/delivery-contracts.md): chyba ich iba vypne (ekonomika ide dalej)
  core.ctx.contracts = nil
  if type(self.env.make_contracts) == "function" then
    local cok, contracts = pcall(self.env.make_contracts, function() return self.events and self.events.log or nil end)
    if cok and contracts ~= nil then
      if contracts:init() then
        self.contracts = contracts
        core.ctx.contracts = contracts
      end
    elseif not cok then
      _log(self, "[SB2_UNIVERSE] error: delivery contracts disabled, setup failed: " .. tostring(contracts), "error")
    end
  end
  -- Reputacia (docs/faction-reputation.md): chyba ju iba vypne (ekonomika ide dalej)
  core.ctx.reputation, self.reputation = nil, nil
  if type(self.env.make_reputation) == "function" then
    local rok, rep = pcall(self.env.make_reputation, function() return self.events and self.events.log or nil end,
      function() return self.contracts end)
    if rok and rep ~= nil then
      if rep:init() then
        self.reputation = rep
        core.ctx.reputation = rep
        if self.contracts ~= nil then self.contracts.env.reputation = rep end
        if self.bounty ~= nil then self.bounty.env.reputation = rep end
      end
    elseif not rok then
      _log(self, "[SB2_UNIVERSE] error: reputation disabled, setup failed: " .. tostring(rep), "error")
    end
  end
  -- Nastenka zakaziek (docs/quests-bosses-arenas.md): chyba ju iba vypne; zdroje cita lazy
  core.ctx.jobs, self.jobs = nil, nil
  if type(self.env.make_jobs) == "function" then
    local jok, jobs = pcall(self.env.make_jobs, function() return self.events and self.events.log or nil end,
      function() return { contracts = self.contracts, bounty = self.bounty, reputation = self.reputation,
        escort = self.escort, orbital = self.orbital, arena = self.arena } end)
    if jok and jobs ~= nil then
      self.jobs = jobs  -- nastenka ukazuje ostatne zdroje aj ked je vlastny stav `job` vypnuty
      if jobs:init() then core.ctx.jobs = jobs end
    elseif not jok then
      _log(self, "[SB2_UNIVERSE] error: job board disabled, setup failed: " .. tostring(jobs), "error")
    end
  end
  -- Pasovanie (docs/smuggling.md): chyba ho iba vypne (ekonomika ide dalej); po reputacii, lebo ju cita
  self.smuggling = nil
  if type(self.env.make_smuggling) == "function" then
    local sok, smug = pcall(self.env.make_smuggling, function() return self.events and self.events.log or nil end,
      function() return self.reputation end)
    if sok and smug ~= nil then
      if smug:init() then self.smuggling = smug end
    elseif not sok then
      _log(self, "[SB2_UNIVERSE] error: smuggling disabled, setup failed: " .. tostring(smug), "error")
    end
  end
  -- Obchodna firma (docs/trading-company.md): chyba ju iba vypne (ekonomika ide dalej).
  -- self.company (a core.ctx.company) pouzivaju aj ine moduly: credit / debit / getState
  core.ctx.company, self.company = nil, nil
  if type(self.env.make_company) == "function" then
    local ok, company = pcall(self.env.make_company, function() return self.events and self.events.log or nil end,
      function() return core:day() end, function() return core.universe.clock_seconds or 0 end,
      function() return core.universe.universe_id end)
    if ok and company ~= nil then
      if company:init() then
        self.company = company
        core.ctx.company = company
      end
    elseif not ok then
      _log(self, "[SB2_UNIVERSE] error: trading company disabled, setup failed: " .. tostring(company), "error")
    end
  end
  -- Mocnost hracov (docs/player-power.md P0): bez firmy spi; chyba ju iba vypne (ekonomika ide dalej).
  -- self.company = host obchodnej firmy (docs/trading-company.md), zisti sa lazy pri kazdom pouziti.
  core.ctx.power, self.power = nil, nil
  if type(self.env.make_power) == "function" then
    local pok, power = pcall(self.env.make_power, function() return self.events and self.events.log or nil end,
      function() return self.contracts end, function() return self.company end,
      function() return self.reputation end)
    if pok and power ~= nil then
      if power:init() then
        self.power = power
        core.ctx.power = power
        -- pad medzi commitom dna a ulozenim stavu mocnosti: uz uplatnene upravy sa nezopakuju
        if power:reconcile(core.faction) and power:save() then sb2_storage.flush(self.env.inner) end
      end
    elseif not pok then
      _log(self, "[SB2_UNIVERSE] error: player power disabled, setup failed: " .. tostring(power), "error")
    end
  end
  -- Utok na stanicu (docs/station-assault.md A0): po mocnosti (pouziva jej API); chyba ho iba vypne
  core.ctx.assault, self.assault = nil, nil
  if self.power ~= nil and type(self.env.make_assault) == "function" then
    local aok, asl = pcall(self.env.make_assault, function() return self.events and self.events.log or nil end,
      function() return self.power end, function() return self.reputation end, function() return self.company end)
    if aok and asl ~= nil then
      if asl:init() then
        self.assault = asl
        core.ctx.assault = asl
      end
    elseif not aok then
      _log(self, "[SB2_UNIVERSE] error: station assault disabled, setup failed: " .. tostring(asl), "error")
    end
  end
  -- Orbitalne udalosti (docs/orbital-events.md O0): chyba ich iba vypne (ekonomika ide dalej)
  core.ctx.orbital, self.orbital = nil, nil
  if type(self.env.make_orbital) == "function" then
    local ook, orbital = pcall(self.env.make_orbital, function() return self.events and self.events.log or nil end,
      function() return self.power end)
    if ook and orbital ~= nil then
      if orbital:init() then
        self.orbital = orbital
        core.ctx.orbital = orbital
      end
    elseif not ook then
      _log(self, "[SB2_UNIVERSE] error: orbital events disabled, setup failed: " .. tostring(orbital), "error")
    end
  end
  -- Galakticke sektory (docs/named-sectors.md S0, S1): po mocnosti (tiery, kvadranty firmy); chyba ich iba vypne
  core.ctx.sectors, self.sectors = nil, nil
  if type(self.env.make_sectors) == "function" then
    local sok, sec = pcall(self.env.make_sectors, function() return self.events and self.events.log or nil end,
      function() return self.power end)
    if sok and sec ~= nil then
      if sec:init(core.universe, core.faction, core:day()) then
        self.sectors = sec
        core.ctx.sectors = sec
        if sec:save() then sb2_storage.flush(self.env.inner) end
      end
    elseif not sok then
      _log(self, "[SB2_UNIVERSE] error: galaxy sectors disabled, setup failed: " .. tostring(sec), "error")
    end
  end
  -- Galakticky almanach (docs/galactic-almanac.md): iba citanie, chyba ho iba vypne
  self.almanac = nil
  local aok, almanac = pcall(sb2_almanac_service.new, { log = self.env.log, now = self.env.clock,
    clock = (type(os) == "table" and type(os.clock) == "function") and os.clock or nil,
    contracts = function() return self.contracts end })
  if aok then self.almanac = almanac
  else _log(self, "[SB2_UNIVERSE] error: almanac disabled, setup failed: " .. tostring(almanac), "error") end
  if core.universe.clock_source ~= sb2_universe_host.CONTEXT then
    core.universe.clock_source = sb2_universe_host.CONTEXT
    core.dirty.core = true
    core:flush()
  end
  self.last_clock = self.env.clock()
  self.host_since = self.last_clock
  self.persisted_day = core:day()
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

-- Internal: po kroku jadra: ulozenie subsystemov v P0 poradi a sluzobne zaznamy noveho dna.
-- saved_before = core.last_save pred krokom. Novy den sa pozna podla self.persisted_day: pri kroku po
-- rezoch sa core:day() zmeni uz o update skor, nez sa den ulozi.
local function _persist(self, saved_before)
  local core = self.core
  -- odlozene riadky knihy firmy (Host:batch v dennom kroku) pred ulozenim subsystemov, ktore na ne odkazuju
  if self.company ~= nil then self.company:commit() end
  local bounty_saved = self.bounty ~= nil and self.bounty:save(core:day())
  -- reputacia PRED zmluvami: zmluvy nesu `rep_done`; pad medzi zapismi nesmie reputaciu stratit
  -- (opakovanie je bezpecne, id `contract:<id>:<uuid>` sa zapocita raz)
  local rep_saved = self.reputation ~= nil and self.reputation:save(core:day())
  local contracts_saved = self.contracts ~= nil and self.contracts:save(core:day())
  local smug_saved = self.smuggling ~= nil and self.smuggling:save()
  local power_saved = self.power ~= nil and self.power:save()
  power_saved = (self.assault ~= nil and self.assault:save()) or power_saved
  power_saved = (self.jobs ~= nil and self.jobs:save(core:day())) or power_saved
  if self.orbital ~= nil then
    self.orbital:flushEvents()
    power_saved = self.orbital:save() or power_saved
  end
  power_saved = (self.sectors ~= nil and self.sectors:save()) or power_saved
  if core.last_save ~= saved_before or bounty_saved or contracts_saved or rep_saved or smug_saved or power_saved then
    sb2_storage.flush(self.env.inner)
  end
  if core:day() ~= self.persisted_day then
    self.persisted_day = core:day()
    self.mirror_dirty, self.mirror_wait = true, 0
    _log(self, "[SB2_UNIVERSE] day " .. core:day(), "info")
    _saveInfo(self, sb2_universe_host.HOST_ACTIVE_KEY, { schema_version = sb2_universe_host.SCHEMA_VERSION,
      since = self.host_since, context = sb2_universe_host.CONTEXT, day = core:day() })
  end
end

-- Internal: ako casto engine vola update. Slucka universe servera ma ~100 ms (mainWakeupInterval), delta je
-- v jej obehoch: rozrobeny den = kazdy obeh, dobehnutie = ~1 s, inak host_update_delta (~6 s).
local PACE_BUSY, PACE_CATCHUP = 1, 10
local function _setPace(self, pace)
  if not self.env.set_update_delta then return end
  local idle = math.max(self.core.ctx.day_cfg.host_update_delta, 1)
  local delta = pace and math.min(pace, idle) or idle
  if delta == (self.delta or idle) then return end
  self.delta = delta
  self.env.set_update_delta(delta)
end

-- Internal: dokonci rozrobeny den naraz a hned ho ulozi (rovnako ako update). false = ekonomika zlyhala.
local function _finishDayNow(self, why)
  local core = self.core
  if not core:dayInProgress() then return true end
  local saved_before = core.last_save
  core:finishDay()
  if core.state ~= "running" then
    self.state = "failed"
    _log(self, "[SB2_UNIVERSE] P0 economy stopped: " .. tostring(core.error), "error")
    return false
  end
  _persist(self, saved_before)
  _setPace(self, nil)
  _log(self, "[SB2_UNIVERSE] day " .. core:day() .. " finished early for " .. tostring(why), "info")
  return true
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
  local saved_before = core.last_save
  core:poll(dt, nil)
  if core.state ~= "running" then
    self.state = "failed"
    _log(self, "[SB2_UNIVERSE] P0 economy stopped: " .. tostring(core.error), "error")
    return
  end
  if core:dayInProgress() then
    -- rozrobeny den: nic sa neuklada, netika firma ani almanach, zrkadlo sa nepublikuje
    _setPace(self, PACE_BUSY)
    return
  end
  -- hot path zrkadla: iba dekrement a porovnanie; prace je az pri zmene (den = ihned, inak throttle)
  if self.mirror ~= nil and self.mirror_wait > 0 then self.mirror_wait = self.mirror_wait - dt end
  local committed = core:day() ~= self.persisted_day
  _persist(self, saved_before)
  -- po rozrezanom dni idu firma a zrkadlo az do dalsieho update (nie su sucastou ulozenia dna)
  if committed and self.env.slice_days then
    _setPace(self, PACE_BUSY)
    return
  end
  _setPace(self, core.catchup > 0 and PACE_CATCHUP or nil)
  -- firma: praca iba pri novom dni (pozvanky, lehoty byvalych clenov); zapis si riesi sama
  if self.company ~= nil then self.company:tick(core:day()) end
  if self.assault ~= nil then self:assaultTick() end
  if self.almanac ~= nil and core.catchup == 0 then self.almanac:tick(core) end
  if self.mirror ~= nil and self.mirror_dirty and self.mirror_wait <= 0 then _mirrorSync(self) end
end

-- Public API (stable)
function UniverseHost:uninit()
  if self.state == "running" then _finishDayNow(self, "shutdown") end
  if self.state == "running" then
    if self.company ~= nil then self.company:commit() end
    self.core:flush()
    if self.bounty ~= nil then self.bounty:save(self.core:day()) end
    if self.reputation ~= nil then self.reputation:save(self.core:day()) end
    if self.contracts ~= nil then self.contracts:save(self.core:day()) end
    if self.smuggling ~= nil then self.smuggling:save() end
    if self.power ~= nil then self.power:save() end
    if self.assault ~= nil then self.assault:save() end
    if self.jobs ~= nil then self.jobs:save(self.core:day()) end
    if self.orbital ~= nil then self.orbital:flushEvents(); self.orbital:save() end
    if self.sectors ~= nil then self.sectors:save() end
    sb2_storage.flush(self.env.inner)
    if self.events ~= nil then self.events:flush(); self.events:sync() end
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
-- Odpoved na sb2.universe.eventLog (viz sb2_event_emit:reply). Bez dennika (vanilla, zlyhane otvorenie)
-- je to { ok, disabled = true }; host, ktory nebezi, vrati chybu s i18n klucom.
function UniverseHost:eventLogReply(args)
  if self.state ~= "running" then return { ok = false, error = sb2_event_emit.ERR_UNAVAILABLE } end
  if self.events == nil then return { ok = true, disabled = true, total = 0, records = {} } end
  local r = self.events:reply(args)
  -- vyuzitie mod storage pre paticku Denika (usage je lacne, hodnotu drzi engine / backend)
  if r.ok == true and type(self.env.inner.usage) == "function" then
    local ok, u = pcall(self.env.inner.usage)
    if ok and type(u) == "table" then r.storage = { bytes = u.bytes, limit = u.hard } end
  end
  return r
end

-- Public API (stable)
-- Report o zabitom bossovi od hraca (docs/bosses.md 11.4): zapise `boss.defeated` do dennika.
-- args = { report, system = {x,y,z}|nil }; chyba = { ok = false, error = i18n key }.
function UniverseHost:bossReport(args)
  if self.state ~= "running" then return { ok = false, error = sb2_event_emit.ERR_UNAVAILABLE } end
  if type(args) ~= "table" then return { ok = false, error = sb2_event_emit.ERR_BAD_REQUEST } end
  if self.events == nil then return { ok = true, accepted = false } end
  local r = self.events:onBossReport(args.report, args.system, self.core:day())
  if r.ok and r.accepted and not r.duplicate then
    sb2_storage.flush(self.env.inner)
    self.core:flush()  -- vola aj flush dennika
    self.mirror_dirty = true
  end
  return r
end

-- Public API (stable)
-- Hlasenie monitora elektrickej siete (docs/power-grid-pipes.md 5.4): zapise `grid.*` do dennika.
-- args = sb2_grid_events.check report; chyba = { ok = false, error = i18n key }.
function UniverseHost:gridReport(args)
  if self.state ~= "running" then return { ok = false, error = sb2_event_emit.ERR_UNAVAILABLE } end
  if self.events == nil then return { ok = true, accepted = false } end
  local r = self.events:onGridReport(args, self.core:day())
  if r.ok and r.accepted and r.n ~= nil then
    sb2_storage.flush(self.env.inner)
    self.core:flush()  -- vola aj flush dennika
    self.mirror_dirty = true
  end
  return r
end

-- Public API (stable)
-- Terraforming core report (docs/terraforming.md 10.4): writes `terraform.*` into the journal.
function UniverseHost:terraformReport(args)
  if self.state ~= "running" then return { ok = false, error = sb2_event_emit.ERR_UNAVAILABLE } end
  if self.events == nil then return { ok = true, accepted = false } end
  local r = self.events:onTerraformReport(args, self.core:day())
  if r.ok and r.accepted then
    sb2_storage.flush(self.env.inner)
    self.core:flush()
    self.mirror_dirty = true
  end
  return r
end

-- Public API (stable)
-- Smrt bossa z world skriptu (hook entityDeath, docs/bosses.md 12): prevedie payload na report a zapise
-- `boss.defeated` rovnakou cestou ako summon report (dedupe cez report_id = unique id entity / world+entity+cas).
-- Typ musi byt v registri bossov (config sa nacita pri prvom pouziti; chybny = error v logu, odpoved chyba).
-- args = payload sb2_boss_death.check; chyba = { ok = false, error = i18n key }.
function UniverseHost:bossDeath(args)
  if self.state ~= "running" then return { ok = false, error = sb2_event_emit.ERR_UNAVAILABLE } end
  if self.events == nil then return { ok = true, accepted = false } end
  if self.boss_index == nil then self.boss_index = sb2_boss_registry.load() end
  local req, why = sb2_boss_death.toReport(self.boss_index, args)
  if req == nil then
    _log(self, "[SB2_UNIVERSE] warning: boss death refused: " .. tostring(why), "warn")
    return { ok = false, error = sb2_event_emit.ERR_BAD_REQUEST }
  end
  return self:bossReport(req)
end

-- Public API (stable)
-- Report o vysledku bounty od hraca (docs/bounty-integration.md 3.4): stav a dennik zapisuje iba host; efekt sa aplikuje v
-- dalsom ekonomickom dni. args = { report }. Bez bounty (vypnute, poskodeny stav) = { ok = false, error = i18n key }.
function UniverseHost:bountyReport(args)
  if self.state ~= "running" or self.bounty == nil then return { ok = false, error = sb2_bounty_host.ERR_UNAVAILABLE } end
  local r = self.bounty:handleReport(args, self.core:day())
  if r.ok and r.result == "accepted" then
    if self.bounty:save(self.core:day()) then sb2_storage.flush(self.env.inner) end
    self.core:flush()  -- vola aj flush dennika
  end
  return r
end

-- Public API (stable)
-- Otvorene frakcne zakazky (pane nastenky): { ok, day, offers, recent, stats } | { ok = false, error }.
function UniverseHost:bountyOffers()
  if self.state ~= "running" or self.bounty == nil then return { ok = false, error = sb2_bounty_host.ERR_UNAVAILABLE } end
  return self.bounty:offersReply(self.core.universe, self.core:day())
end

-- Internal: ulozi stav zmluv (a ekonomiku ak treba) po zmene zo spravy
local function _contractsChanged(self, flush_core)
  if self.contracts:save(self.core:day()) then sb2_storage.flush(self.env.inner) end
  if flush_core then self.core:flush() end
  self.mirror_dirty = true
end

-- Public API (stable)
-- Nastenka zakaziek (docs/quests-bosses-arenas.md 9.7): jobs / jobAccept / jobReport.
function UniverseHost:jobMessage(name, args)
  local M = sb2_host_protocol.UMSG
  if self.state ~= "running" or self.jobs == nil then return { ok = false, error = sb2_job_host.ERR_UNAVAILABLE, reason = "disabled" } end
  local core, h = self.core, self.jobs
  if name == M.jobs then
    local r, visited = h:list(core.universe, core.faction, core:day(), args)
    if visited then core.dirty.stations = true; core:flush() end
    return r
  end
  local r, info
  if name == M.jobAccept then r = h:accept(args) else r, info = h:report(args, core:day()) end
  if h:save(core:day()) then sb2_storage.flush(self.env.inner) end
  if info ~= nil then
    local rep = self.reputation
    if rep ~= nil and info.issuer ~= nil and info.delta ~= nil then
      local ok, err = pcall(function()
        rep:external(core.universe, core.faction, core:day(), { uuid = args.uuid, name = args.name, faction = info.issuer,
          src = "job", delta = info.delta, st = info.station_name or info.station_id, id = "job:" .. args.report_id })
        if rep:save(core:day()) then sb2_storage.flush(self.env.inner) end
      end)
      if not ok then _log(self, "[SB2_UNIVERSE] error: job reputation failed: " .. tostring(err), "error") end
    end
    core:flush()  -- vola aj flush dennika
  end
  if name == M.jobReport or r.ok then self.mirror_dirty = true end
  return r
end

-- P2 flotila: sprava -> druh pre sb2_fleet_host:message
local FLEET_MSG = { [sb2_host_protocol.UMSG.fleetList] = "list", [sb2_host_protocol.UMSG.fleetBuy] = "buy",
  [sb2_host_protocol.UMSG.fleetShip] = "ship", [sb2_host_protocol.UMSG.orderPreview] = "preview",
  [sb2_host_protocol.UMSG.orderIssue] = "issue", [sb2_host_protocol.UMSG.orderCancel] = "cancel" }

-- Public API (stable)
-- Mocnost hracov (docs/player-power.md 16.8, P0): powerStatus / powerInvest. Autor zo spojenia, ak ho engine pozna.
function UniverseHost:powerMessage(name, args, caller_id)
  if self.state ~= "running" or self.power == nil then
    return { ok = false, error = sb2_power_host.ERR_UNAVAILABLE, reason = "disabled" }
  end
  -- caller_id je ConnectionId (cislo) iba ked ho engine posle; inak ho nepouzijeme (uuidForClient by spadol na konverzii)
  if type(self.env.uuid_for_client) == "function" and type(caller_id) == "number" then
    local okc, uuid = pcall(self.env.uuid_for_client, caller_id)
    if not okc then uuid = nil end  -- napr. id mimo rozsahu ConnectionId: pouzije sa uuid z args
    if type(uuid) == "string" then
      args = sb2_util.deepCopy(args)
      args.uuid = uuid
    end
  end
  local core, h = self.core, self.power
  local r
  if name == sb2_host_protocol.UMSG.powerInvest then
    r = h:invest(core.universe, core.faction, core:day(), args)
  elseif name == sb2_host_protocol.UMSG.powerPolicy then
    r = h:policy(core.universe, core.faction, core:day(), args)
  elseif name == sb2_host_protocol.UMSG.powerDiplomacy then
    r = h:diplomacy(core.universe, core.faction, core:day(), args)
  elseif FLEET_MSG[name] ~= nil then
    r = h:fleetMessage(FLEET_MSG[name], core.universe, core.faction, core:day(), args)
    if r.ok and FLEET_MSG[name] ~= "list" and FLEET_MSG[name] ~= "preview" then self.mirror_dirty = true end
  else
    r = h:status(core.universe, core.faction, core:day(), args)
  end
  if h:save() then sb2_storage.flush(self.env.inner) end
  return r
end

-- Public API (stable)
-- Utok na stanicu (docs/station-assault.md 8.5). Autor a jeho svet zo spojenia; report directora pocas
-- rozrobeneho dna ide do inboxu (spracuje ho tick po dni), nic ineho den nedokoncuje zbytocne.
function UniverseHost:assaultMessage(name, args, caller_id)
  local M = sb2_host_protocol.UMSG
  if self.state ~= "running" or self.assault == nil then
    return { ok = false, error = sb2_assault_host.ERR_UNAVAILABLE, reason = "disabled" }
  end
  local h, core = self.assault, self.core
  if name == M.assaultReport and core:dayInProgress() then return h:queueReport(args) end
  args = sb2_util.deepCopy(type(args) == "table" and args or {})
  if caller_id ~= nil and name ~= M.assaultReport then
    if type(self.env.uuid_for_client) == "function" then
      local uuid = self.env.uuid_for_client(caller_id)
      if uuid ~= nil then args.uuid = uuid end
    end
    if type(self.env.client_world) == "function" then
      local okw, w = pcall(self.env.client_world, caller_id)
      if okw and type(w) == "string" then args.client_world = w end
    end
  end
  local method = ({ [M.assaultPreview] = "preview", [M.assaultStart] = "start", [M.assaultCheckin] = "checkin",
    [M.assaultRetreat] = "retreat", [M.assaultGarrison] = "garrison", [M.assaultStatus] = "status",
    [M.assaultReport] = "report" })[name]
  local r = h[method](h, core.universe, core.faction, core:day(), args)
  local saved = h:save()
  if self.power ~= nil and self.power:save() then saved = true end
  -- reputacia (vojna, vysledok) spolu s platbou, nie az v dalsom ukladani (11)
  if self.reputation ~= nil and self.reputation:save(core:day()) then saved = true end
  if saved then sb2_storage.flush(self.env.inner) end
  if h.changed then
    h.changed = false
    core.faction_dirty, core.dirty.stations = true, true
    self.mirror_dirty = true
  end
  return r
end

-- Internal: tick utoku (casovace, inbox reportov, posadky) mimo rozrobeneho dna
function UniverseHost:assaultTick()
  local core, h = self.core, self.assault
  local ok, err = pcall(h.tick, h, core.universe, core.faction, core:day(), self.env.clock())
  if not ok then _log(self, "[SB2_UNIVERSE] error: station assault tick failed: " .. tostring(err), "error") end
  -- necinny tick = dve porovnania; mocnost a reputacia sa ukladaju iba, ked utok nieco zmenil
  if not h.dirty and not h.changed then return end
  local saved = h:save()
  if self.power ~= nil and self.power:save() then saved = true end
  if self.reputation ~= nil and self.reputation:save(core:day()) then saved = true end
  if saved then sb2_storage.flush(self.env.inner) end
  if h.changed then
    h.changed = false
    core.faction_dirty, core.dirty.stations = true, true
    self.mirror_dirty = true
  end
end

-- Public API (stable)
-- /sb2 assault (docs/station-assault.md, admin test pomocky v docs/in-game-test-checklist.md blok 24)
function UniverseHost:diagAssault(args, T)
  if self.state ~= "running" then return T("diag.error.noHost", tostring(self.state)) end
  if self.assault == nil then return T("assault.cmd.disabled", "-") end
  local core = self.core
  if core:dayInProgress() then _finishDayNow(self, "assault") end
  local r = self.assault:command(core.universe, core.faction, core:day(), { uuid = args.uuid, admin = args.admin == true,
    words = args.words, world_id = args.world })
  self:assaultTick()
  return T(r.key, (table.unpack or unpack)(r.params or {}))
end

-- Public API (stable)
-- Galakticke sektory (docs/named-sectors.md 11.5). Meno objavitela zo spojenia, ak ho engine pozna.
function UniverseHost:sectorMessage(name, args, caller_id)
  if self.state ~= "running" or self.sectors == nil then
    return { ok = false, error = sb2_sector_host.ERR_UNAVAILABLE, reason = "disabled" }
  end
  local core, h = self.core, self.sectors
  if name == sb2_host_protocol.UMSG.sectorInfo then return h:info(core.universe, core.faction, args) end
  args = sb2_util.deepCopy(type(args) == "table" and args or {})
  if type(caller_id) == "number" and type(self.env.uuid_for_client) == "function" then
    local okc, uuid = pcall(self.env.uuid_for_client, caller_id)
    if okc and type(uuid) == "string" then args.uuid = uuid end
  end
  local r = h:enter(core.universe, core:day(), args)
  -- rozrobeny den: objavenie ostane dirty a ulozi ho _persist po dni (DAY_READ_ONLY.sectorEnter)
  if core:dayInProgress() then return r end
  if h:save() then
    sb2_storage.flush(self.env.inner)
    self.mirror_dirty = true
  end
  return r
end

-- Public API (stable)
-- `/sb2 sectors [stats]` (named-sectors.md 9.6). Vrati text odpovede.
function UniverseHost:diagSectors(args, T)
  if self.state ~= "running" then return T("diag.error.noHost", tostring(self.state)) end
  if self.sectors == nil then return T(sb2_sector_host.ERR_UNAVAILABLE) end
  return self.sectors:command(self.core.universe, args, T)
end

-- Public API (stable)
-- Reputacia (docs/faction-reputation.md 8). Bez nej (vypnuta, poskodeny stav) = chyba s i18n klucom.
function UniverseHost:reputationMessage(name, args)
  local M = sb2_host_protocol.UMSG
  -- obchod clena firmy je aj zdroj vplyvu mocnosti (aj ked je reputacia vypnuta)
  if name == M.repTrade and self.state == "running" and self.power ~= nil then
    local pok, perr = pcall(self.power.trade, self.power, self.core.universe, self.core:day(), args, self.core.faction)
    if not pok then _log(self, "[SB2_UNIVERSE] error: player power trade failed: " .. tostring(perr), "error") end
    if self.power:save() then sb2_storage.flush(self.env.inner) end
  end
  if self.state ~= "running" or self.reputation == nil then
    return { ok = false, error = sb2_rep_host.ERR_UNAVAILABLE, reason = "disabled" }
  end
  local core, h = self.core, self.reputation
  if name == M.reputation then return h:view(core:day()) end
  local r
  if name == M.repTrade and self.smuggling ~= nil then
    self.smuggling:trade(core.universe, core.faction, core:day(), args)
    if self.smuggling:save() then sb2_storage.flush(self.env.inner) end
  end
  if name == M.repHello then
    r = h:hello(core.universe, core.faction, core:day(), args)
  elseif name == M.repTrade then
    r = h:trade(core.universe, core.faction, core:day(), args)
  else
    if type(self.env.is_admin_uuid) ~= "function" or not self.env.is_admin_uuid(args.uuids) then
      _log(self, "[SB2_UNIVERSE] warning: reputation change refused, sender is not a connected admin client", "warn")
      return { ok = false, reason = "not_admin" }
    end
    r = h:admin(core.universe, core.faction, core:day(), args)
  end
  if h:save(core:day()) then sb2_storage.flush(self.env.inner) end
  if h.changed then
    h.changed = false
    self.mirror_dirty = true
  end
  return r
end

-- Pasovanie (docs/smuggling.md 13.5). Bez neho (vypnute, poskodeny stav) = chyba s i18n klucom.
function UniverseHost:smugglingMessage(name, args)
  local M = sb2_host_protocol.UMSG
  if self.state ~= "running" or self.smuggling == nil then
    return { ok = false, error = sb2_smuggling_host.ERR_UNAVAILABLE, reason = "disabled" }
  end
  local core, h = self.core, self.smuggling
  local method = ({ [M.customsArrival] = "arrival", [M.customsResolve] = "resolve", [M.customsDone] = "done",
    [M.customsOfficerKill] = "officerKill", [M.customsRisk] = "risk", [M.customsAdmin] = "admin" })[name]
  if name == M.customsAdmin and (type(self.env.is_admin_uuid) ~= "function" or not self.env.is_admin_uuid(args.uuids)) then
    _log(self, "[SB2_UNIVERSE] warning: customs test switch refused, sender is not a connected admin client", "warn")
    return { ok = false, reason = "not_admin" }
  end
  local r = h[method](h, core.universe, core.faction, core:day(), args)
  local saved = h:save()
  local rep = self.reputation
  if rep ~= nil and rep:save(core:day()) then saved = true end
  if saved then sb2_storage.flush(self.env.inner) end
  if h.changed or (rep ~= nil and rep.changed) then
    h.changed = false
    if rep ~= nil then rep.changed = false end
    self.mirror_dirty = true
  end
  return r
end

-- Obchodna firma (docs/trading-company.md 15.4). Bez nej (vypnuta, poskodeny stav) = chyba s i18n klucom.
function UniverseHost:companyMessage(name, args, caller_id)
  if self.state ~= "running" or self.company == nil then
    return { ok = false, error = sb2_company_host.ERR_UNAVAILABLE, reason = "disabled" }
  end
  return self.company:message(name, args, caller_id)
end

-- Zmluvy na dodavky (docs/delivery-contracts.md 9.3). Bez nich (vypnute, poskodeny stav) = chyba s i18n klucom.
function UniverseHost:contractMessage(name, args)
  local M = sb2_host_protocol.UMSG
  if self.state ~= "running" or self.contracts == nil then
    return { ok = false, error = sb2_contract_host.ERR_UNAVAILABLE, reason = "disabled" }
  end
  local core, h = self.core, self.contracts
  if name == M.contracts then
    local r = h:listReply(core.universe, core:day(), args)
    local pct = r.ok and self.company ~= nil and type(args.uuid) == "string" and self.company:titheRate(args.uuid) or 0
    if pct > 0 then
      for i = 1, #r.contracts do
        if r.contracts[i].status == "open" then r.contracts[i].company_tithe = pct end
      end
    end
    return r
  end
  if name == M.contractClaim then
    local r = h:claim(args)
    if r.ok then _contractsChanged(self, false) end
    return r
  end
  if name == M.contractRelease then
    local r = h:release(args)
    if r.ok then _contractsChanged(self, false) end
    return r
  end
  if name == M.contractDeliver then
    local r, effect = h:deliver(core.universe, args, core:day())
    -- desiatok firmy (docs/trading-company.md 4.4): aj pri opakovanej dodavke ta ista suma; pred zapisom zmluv
    if r.ok and self.company ~= nil then
      local part = self.company:tithe(args, r)
      if part > 0 then
        r.company_part = part
        r.payout = r.payout - part
      end
    end
    if r.ok and r.result == "accepted" then
      if effect ~= nil and effect.event ~= nil then
        sb2_economy_day.addHookEvent(core.universe, effect.station_id, effect.event, core.ctx)
        core.dirty.inbox, core.dirty.stations = true, true
      end
      _contractsChanged(self, true)
    end
    return r
  end
  if name == M.contractPost then
    if type(self.env.is_admin_uuid) ~= "function" or not self.env.is_admin_uuid(args.uuids) then
      _log(self, "[SB2_UNIVERSE] warning: test contract refused, sender is not a connected admin client", "warn")
      return { ok = false, reason = "not_admin" }
    end
    local r = h:postTest(core.universe, core.faction, args.station_id, core:day())
    if r.ok then
      core.dirty.stations = true
      _contractsChanged(self, true)
    end
    return r
  end
  return { ok = false, reason = "unknown_message" }
end

-- Public API (stable)
-- Admin reset dennika (so zalohou). args = { uuids } ako pri migracii; ostatni dostanu `not_admin`.
function UniverseHost:eventLogReset(args)
  if self.state ~= "running" then return { ok = false, error = sb2_event_emit.ERR_UNAVAILABLE } end
  if self.events == nil then return { ok = false, error = sb2_event_emit.ERR_UNAVAILABLE } end
  if type(self.env.is_admin_uuid) ~= "function" or type(args) ~= "table" or not self.env.is_admin_uuid(args.uuids) then
    _log(self, "[SB2_UNIVERSE] warning: event log reset refused, sender is not a connected admin client", "warn")
    return { ok = false, error = sb2_event_emit.ERR_NOT_ADMIN }
  end
  local ok, info = self.events.log:reset(self.core:day(), self.core.universe.universe_id)
  if not ok then return { ok = false, error = sb2_event_emit.ERR_UNAVAILABLE } end
  self.events:sync()
  self.mirror_dirty, self.mirror_wait = true, 0
  return { ok = true, log_uid = info.log_uid, backed_up = info.backed_up }
end

-- Public API (stable)
-- Admin "Dalsi den" z terminalu (docs/player-trade-loop.md 4.4): jeden ekonomicky den hned, rovnakou cestou ako
-- planovany krok (sb2_host_core:advanceDay). args = { uuids } ako pri migracii; ostatni dostanu `not_admin`.
-- Vrati { ok = true, day_before, day } | { ok = false, reason }.
function UniverseHost:advanceDay(args)
  if self.state ~= "running" then return { ok = false, reason = "host_" .. tostring(self.state) } end
  if type(self.env.is_admin_uuid) ~= "function" or type(args) ~= "table" or not self.env.is_admin_uuid(args.uuids) then
    _log(self, "[SB2_UNIVERSE] warning: advance day refused, sender is not a connected admin client", "warn")
    return { ok = false, reason = "not_admin" }
  end
  return self:advanceDayChecked()
end

-- Internal: jeden den po overeni admina (advanceDay z terminalu, /sb2 day z command processora)
function UniverseHost:advanceDayChecked()
  if self.state ~= "running" then return { ok = false, reason = "host_" .. tostring(self.state) } end
  if not _finishDayNow(self, "admin advance day") then return { ok = false, reason = "host_failed" } end
  local saved_before = self.core.last_save
  local before, after, pending = self.core:advanceDay()
  if before == nil then
    _log(self, "[SB2_UNIVERSE] error: admin advance day failed: " .. tostring(after), "error")
    if self.core.state ~= "running" then self.state = "failed" end
    return { ok = false, reason = tostring(after) }
  end
  _log(self, "[SB2_UNIVERSE] admin advance day " .. before .. " -> " .. after, "info")
  if pending then
    _setPace(self, PACE_BUSY)  -- den sa dopocita v update(), tam sa aj ulozi
    return { ok = true, day_before = before, day = after, pending = true }
  end
  sb2_storage.flush(self.env.inner)
  _persist(self, saved_before)
  return { ok = true, day_before = before, day = after }
end

-- Internal: preklad pre odpoved /sb2 v jazyku volajuceho (nepodporovany = default jazyk)
local function _diagTranslate(lang)
  sb2_i18n.load(type(lang) == "string" and lang or nil)
  return sb2_i18n.t
end

-- Public API (stable)
-- Data pre /sb2 status (vsetky casti volitelne: host bez stavu ma iba host_state).
function UniverseHost:diagStatus()
  local info = { host_state = self.state, clients = self.client_count }
  local u = self.core.universe
  if u ~= nil then
    info.day, info.backend, info.uid = self.core:day(), u.backend, u.universe_id
    info.stations = type(u.known_stations) == "table" and #u.known_stations or nil
  end
  if type(self.env.inner.usage) == "function" then
    local ok, usage = pcall(self.env.inner.usage)
    if ok and type(usage) == "table" then info.storage = usage end
  end
  if self.events ~= nil and self.events.log ~= nil then
    local L = self.events.log
    local ev = { state = L.state, reason = L.reason, mode = L.mode, count = 0 }
    local ok, st = pcall(function() return L:stats() end)
    if ok and type(st) == "table" then ev.bytes = st.bytes end
    local cok, n = pcall(function() return L:count() end)
    if cok then ev.count = n end
    info.events = ev
  end
  if self.almanac ~= nil then info.almanac = self.almanac:diagInfo() end
  if self.core.catchup > 0 then info.catchup = self.core.catchup end
  return info
end

-- Public API (stable)
-- Cely dennik do textoveho suboru (universe.writeExport, fork F9). Vrati hotovy text odpovede.
function UniverseHost:diagExport(T, lang)
  if self.state ~= "running" then return T("diag.error.noHost", tostring(self.state)) end
  if self.events == nil or self.events.log == nil or not self.events.log:isEnabled() then return T("diag.export.noLog") end
  if type(self.env.write_export) ~= "function" then return T("diag.export.unsupported") end
  local L = self.events.log
  local records, info = sb2_diag.collectRecords(function(filter) return L:query(filter) end, L.cfg.query_max, 100000)
  local resolvers = { lang = function(key) return T(key) end }
  local function formatArgs(rec) return sb2_event_log.formatArgs(L.types, rec, resolvers) end
  local day = self.core:day()
  local uid = self.core.universe.universe_id
  local text = sb2_diag.exportText(records, { uid = uid, log_uid = L:logUid(), day = day, lang = lang,
    damaged = info.damaged, truncated = info.truncated }, T, formatArgs)
  local ok, path, err = pcall(self.env.write_export, sb2_diag.exportName(uid, day), text)
  if not ok then path, err = nil, path end
  if path ~= nil then
    _log(self, "[SB2_UNIVERSE] chronicle exported: " .. #records .. " records, " .. #text .. " bytes -> " .. tostring(path), "info")
  else
    _log(self, "[SB2_UNIVERSE] error: chronicle export failed: " .. tostring(err), "error")
  end
  return sb2_diag.exportReply(path, err, #records, T)
end

-- Public API (stable)
-- `/sb2 power ...` (docs/player-power.md P1, checklist blok 22): prehlad, clo a ponuky pre clena, admin testy.
-- args = { uuid, admin, words, name }. Vrati text odpovede.
function UniverseHost:diagPower(args, T)
  if self.state ~= "running" then return T("diag.error.noHost", tostring(self.state)) end
  if self.power == nil then return T("power.error.disabled") end
  -- prikaz cita aj uklada stav sily: rozrobeny den (medzi beforeFaction a afterFaction) najprv dokoncit,
  -- inak by sa ulozil stav uprostred dna
  if not _finishDayNow(self, "power command") then return T("diag.error.noHost", tostring(self.state)) end
  local core = self.core
  local r = self.power:command(core.universe, core.faction, core:day(), { uuid = args.uuid, admin = args.admin == true,
    words = args.words, name = args.name, clock = type(self.env.clock) == "function" and self.env.clock() or 0 })
  if self.power:save() then sb2_storage.flush(self.env.inner) end
  -- admin prikazy menia faction state (vplyv) a znacky vlastnictva v universe: ulozit pri dalsom save
  core.faction_dirty, core.dirty.stations = true, true
  self.mirror_dirty = true
  return T(r.key, (table.unpack or unpack)(r.params or {}))
end

-- Public API (stable): `/sb2 oe list|spawn|expire|auto` (docs/orbital-events.md O0, admin). args = { words }
function UniverseHost:diagOrbital(args, T)
  if self.state ~= "running" then return T("diag.error.noHost", tostring(self.state)) end
  if self.orbital == nil then return T("oe.cmd.disabled", "-") end
  if not _finishDayNow(self, "orbital command") then return T("diag.error.noHost", tostring(self.state)) end
  local core = self.core
  local r = self.orbital:command(core.universe, core.faction, core:day(),
    { words = args.words, clock = core.universe.clock_seconds or 0 }, T)
  self.orbital:flushEvents()
  if self.orbital:save() then sb2_storage.flush(self.env.inner) end
  self.mirror_dirty = true
  return r
end

-- Public API (stable)
-- Lokalna sprava sb2.universe.diag z command processora (sb2_commands; admin overil command processor cez
-- CommandProcessor.adminCheck, sprava je iba lokalna). args = { sub = status|day|export, lang, admin }.
-- Vrati vzdy string (odpoved do chatu); chyba sa nikdy nepropaguje do servera.
function UniverseHost:diag(args)
  args = type(args) == "table" and args or {}
  local lang = args.lang
  local okT, T = pcall(_diagTranslate, lang)
  if not okT then return "sb2 diag: language packs failed to load: " .. tostring(T) end
  local ok, reply = pcall(function()
    local sub = args.sub
    if sub == "status" then return sb2_diag.status(self:diagStatus(), T) end
    if sb2_diag.ADMIN[sub] and args.admin ~= true then return T("diag.error.notAdmin", tostring(sub)) end
    if sub == "day" then return sb2_diag.dayReply(self:advanceDayChecked(), T) end
    if sub == "power" then return self:diagPower(args, T) end
    if sub == "assault" then return self:diagAssault(args, T) end
    if sub == "oe" then return self:diagOrbital(args, T) end
    if sub == "sectors" then return self:diagSectors(args, T) end
    if sub == "export" then
      if self.state == "running" then _finishDayNow(self, "export") end  -- dennik iba s celymi dnami
      return self:diagExport(T, sb2_i18n.getLanguage())
    end
    return T("diag.error.unknownSub", tostring(sub))
  end)
  if not ok then
    _log(self, "[SB2_UNIVERSE] /sb2 " .. tostring(args.sub) .. " failed: " .. tostring(reply), "error")
    return "sb2 diag error: " .. tostring(reply)
  end
  return reply
end

-- Internal: spravy, ktore menia stav, z ktoreho sa pocita predpoved (almanach si ju pri dalsej poziadavke prepocita)
local function _almanacDirty(name, reply)
  local M = sb2_host_protocol.UMSG
  if type(reply) ~= "table" or reply.ok ~= true then return false end
  if name == M.register then return reply.new == true end
  if name == M.relayCommit then return reply.committed == true end
  return name == M.bountyReport or name == M.contractDeliver or name == M.contractPost or name == M.powerInvest
    or name == M.powerPolicy or name == M.powerDiplomacy or name == M.repAdmin
end

-- Public API (stable)
-- Dispatcher sprav (UMSG). Chyba v handleri sa vrati ako { ok = false } (server nespadne).
function UniverseHost:handleMessage(name, args, caller_id)
  local reply = self:dispatchMessage(name, args, caller_id)
  if self.almanac ~= nil and _almanacDirty(name, reply) then self.almanac:bump() end
  return reply
end

-- Spravy pocas rozrobeneho dna (docs/performance-baseline.md "Oprava sekani: navrh" B). Vsetko, co tu
-- nie je, den najprv dokonci.
local DAY_READ_ONLY = { status = true, mirrorResync = true, eventLog = true, assaultReport = true,
  orbitalList = true,  -- iba citanie kariet
  advanceDay = true, sectorInfo = true,  -- advanceDay overi admina, potom dokonci sam
  -- vstup do sektora pocas dna: iba objavenie (discovered_day/by, prazdny zaznam) a last_system; jednotky dna
  -- sektorov tieto polia necitaju ani nepisu, zoznam sektorov dna je vopred spocitany (job.ids) a entry() je
  -- idempotentne; ulozenie sa odlozi na koniec dna (_persist), aby sa nezapisal stav sektorov v polovici dna
  sectorEnter = true }
-- automaticke spravy, ktore odosielatel po { ok = false } zopakuje: nic sa nezmeni
local DAY_BUSY = { relayHello = true, repTrade = true }

-- Internal: jedna sprava (chyby zachytene)
function UniverseHost:dispatchMessage(name, args, caller_id)
  local M = sb2_host_protocol.UMSG
  args = args or {}
  local ok, reply = pcall(function()
    if self.state == "running" and self.core:dayInProgress() then
      local key = nil
      for k, v in pairs(M) do if v == name then key = k; break end end
      if DAY_BUSY[key] then return { ok = false, reason = "busy" } end
      if key == "almanac" then return { ok = false, reason = "computing" } end
      -- register znamej stanice je iba citanie; nova stanica meni stav
      local read = DAY_READ_ONLY[key]
        or (key == "register" and self.core:statusReply(args.station_id).registered == true)
      if key ~= nil and not read and not _finishDayNow(self, key) then return { ok = false, reason = "host_failed" } end
    end
    if name == M.status then return self:statusReply() end
    if name == M.migrate then return self:migrate(args) end
    if name == M.mirrorResync then return self:mirrorResync(args, caller_id) end
    if name == M.register then
      local r = self.core:registerStation(args)
      if r.new then
        if self.sectors ~= nil then
          self.sectors:onStation(self.core.universe, self.core.faction, self.core:day())
          self.sectors:save()
        end
        sb2_storage.flush(self.env.inner)
        self.mirror_dirty = true
      end
      return r
    end
    if name == M.sectorEnter or name == M.sectorInfo then return self:sectorMessage(name, args, caller_id) end
    if name == M.eventLog then return self:eventLogReply(args) end
    if name == M.eventLogReset then return self:eventLogReset(args) end
    if name == M.bossReport then return self:bossReport(args) end
    if name == M.bossDeath then return self:bossDeath(args) end
    if name == M.gridReport then return self:gridReport(args) end
    if name == M.terraformReport then return self:terraformReport(args) end
    if name == M.bountyReport then return self:bountyReport(args) end
    if name == M.bountyOffers then return self:bountyOffers() end
    if name == M.advanceDay then return self:advanceDay(args) end
    if name == M.jobs or name == M.jobAccept or name == M.jobReport then return self:jobMessage(name, args) end
    if name == M.contracts or name == M.contractClaim or name == M.contractRelease or name == M.contractDeliver
        or name == M.contractPost then
      return self:contractMessage(name, args)
    end
    if name == M.repHello or name == M.repTrade or name == M.reputation or name == M.repAdmin then
      return self:reputationMessage(name, args)
    end
    if name == M.customsArrival or name == M.customsResolve or name == M.customsDone or name == M.customsOfficerKill
        or name == M.customsRisk or name == M.customsAdmin then
      return self:smugglingMessage(name, args)
    end
    local company_message = name:match("^sb2%.universe%.(company%a+)$")
    if company_message ~= nil then return self:companyMessage(company_message, args, caller_id) end
    if name == M.powerStatus or name == M.powerInvest or name == M.powerPolicy or name == M.powerDiplomacy
        or FLEET_MSG[name] ~= nil then
      return self:powerMessage(name, args, caller_id)
    end
    if name == M.assaultPreview or name == M.assaultStart or name == M.assaultCheckin or name == M.assaultRetreat
        or name == M.assaultGarrison or name == M.assaultStatus or name == M.assaultReport then
      return self:assaultMessage(name, args, caller_id)
    end
    if name == M.factions then return self.core:factionsView() end
    if name == M.orbitalList then
      if self.state ~= "running" or self.orbital == nil then return { ok = false, reason = "disabled" } end
      return { ok = true, day = self.core:day(), events = self.orbital:cards(self.core.universe.clock_seconds or 0) }
    end
    if name == M.almanac then
      if self.state ~= "running" or self.almanac == nil then return { ok = false, reason = "disabled" } end
      return self.almanac:request(self.core, args)
    end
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
  if level == "error" then sb.logError(((msg):gsub("%%", "%%%%"))) elseif level == "warn" then sb.logWarn(((msg):gsub("%%", "%%%%"))) else sb.logInfo(((msg):gsub("%%", "%%%%"))) end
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

-- Internal: pripojeni hraci { id, uuid, name } pre firmu (pozvanky, overenie autora)
local function engineConnected()
  local out = {}
  for _, id in ipairs(universe.clientIds()) do
    local uuid = universe.uuidForClient(id)
    local name = type(universe.clientNick) == "function" and universe.clientNick(id) or nil
    if uuid ~= nil then out[#out + 1] = { id = id, uuid = uuid, name = name } end
  end
  return out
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
  -- /sb2 z command processora: iba lokalne spravy (klient ju poslat nemoze, admin overil command processor)
  message.setHandler(sb2_host_protocol.LOCAL_UMSG.diag, function(_, is_local, args)
    if is_local ~= true then return "sb2 diag: local message only" end
    if instance ~= nil then return instance:diag(args) end
    return "sb2 diag: economy host failed to start this session, see starbound.log"
  end)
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

-- Internal: kluce storage HLAVNEHO modu; closure musi zit v subore hlavneho modu (engine pocita mod
-- podla priameho volajuceho), preto ho tu nepozyvame zo sb2_history_store. Pouziva ho probe.
local function engineMainKeys()
  if type(root) ~= "table" or type(root.modStorageKeys) ~= "function" then return {} end
  local v = root.modStorageKeys()
  return v
end

-- Internal: zdroj pre starsi dennik (vlastne 4 MiB, mod starbound-2.0-history, subor
-- sb2_history_store.lua); nil ak mod chyba alebo probe ukaze spolocny kontajner.
local function engineHistorySource(ecfg)
  local okm, store = pcall(sb2_load, "sb2_history_store")
  if not (okm and type(store) == "table" and store.available()) then
    engineLog("[SB2_UNIVERSE] event log: mod starbound-2.0-history is not installed", "info")
    return nil
  end
  local sep, why = store.probeSeparate(engineMainKeys)
  if not sep then
    engineLog("[SB2_UNIVERSE] warning: event log: mod starbound-2.0-history is loaded but its storage is not separate ("
      .. tostring(why) .. ")", "warn")
    return nil
  end
  return sb2_storage.newModStorageBackend({ api = store.api(),
    marker = sb2_universe_host.newConfigMarker(nil, sb2_universe_host.HISTORY_MARKER_CONFIG_KEY), log = engineLog,
    soft_limit_bytes = ecfg.own.soft_limit_bytes })
end

-- Internal: kam ide dennik (hlavne storage s migraciou, alebo doterajsie delenie), viz sb2_history_storage
local function engineHistory(inner, ecfg)
  local limit, has_api = sb2_storage.modStorageLimit()
  return sb2_history_storage.select({ inner = inner, ecfg = ecfg, limit = limit, has_api = has_api, log = engineLog,
    open_source = function() return engineHistorySource(ecfg) end,
    source_marker = function()
      local v = root.getConfiguration(sb2_universe_host.HISTORY_MARKER_CONFIG_KEY)
      return v
    end })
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
      make_events = function(uid)
        local ecfg = sb2_event_log.loadConfig()
        local sel = engineHistory(inner, ecfg)
        local elog = sb2_event_log.new({ backend = sel.backend, types = sb2_event_log.loadTypes(), cfg = ecfg,
          limits = sel.limits, mode = sel.mode, log = engineLog })
        elog:open(uid)  -- zlyhanie = disabled (hlasny error); emitter ostava, panel dostane disabled = true
        return sb2_event_emit.new({ log = elog, cfg = ecfg, factions = ctx.factions, tfcfg = ctx.tfcfg,
          food_category = ctx.day_cfg.food_category, pressure = sel.pressure, trim = sel.trim,
          trim_keep = ecfg.main.trim_keep_segments, chain_rules = ctx.chain_rules })
      end,
      make_bounty = function(get_log)
        local bcfg = sb2_bounty_config.load()
        return sb2_bounty_host.new({ inner = inner, cfg = bcfg, fcfg = ctx.factions, log = engineLog, get_log = get_log })
      end,
      make_contracts = function(get_log)
        return sb2_contract_host.new({ inner = inner, cfg = sb2_contract_config.load(), tags = ctx.tags,
          factions = ctx.factions, supply_cfg = ctx.supply_cfg, day_seconds = ctx.ecfg.tick_realtime_seconds,
          log = engineLog, get_log = get_log, clock = function() return os.time() end,
          base_price = function(name)
            local ok2, icfg = pcall(root.itemConfig, name)
            if ok2 and type(icfg) == "table" and type(icfg.config) == "table" then return icfg.config.price end
            return nil
          end })
      end,
      make_jobs = function(get_log, get_sources)
        return sb2_job_host.new({ inner = inner, cfg = sb2_job_config.load(), factions = ctx.factions, log = engineLog,
          get_log = get_log, sources = get_sources,
          -- FU nasobok penazi podla tieru sveta stanice (pasma vanilla bounty, docs 3.6); cita sa za behu
          money_mult = function(tier)
            local ok2, ranks = pcall(root.assetJson, "/quests/bounty/assignment.config:bountyRanks")
            if not ok2 or type(ranks) ~= "table" or #ranks == 0 then return 1 end
            local r = ranks[math.max(1, math.min(#ranks, math.floor(tonumber(tier) or 1)))]
            return r.rewardMultipliers and r.rewardMultipliers.money or 1
          end })
      end,
      make_reputation = function(get_log, get_contracts)
        return sb2_rep_host.new({ inner = inner, cfg = sb2_rep_config.load(), factions = ctx.factions, tags = ctx.tags,
          log = engineLog, get_log = get_log, contracts = get_contracts })
      end,
      make_company = function(get_log, get_day, get_clock, get_universe)
        return sb2_company_host.new({ inner = inner, cfg = sb2_company.loadConfig(), log = engineLog, get_log = get_log,
          universe = get_universe,
          day = get_day, clock = get_clock, connected = admin_api and engineConnected or nil,
          is_admin_uuid = admin_api and engineIsAdminUuid or nil })
      end,
      make_smuggling = function(get_log, get_reputation)
        local ccfg, scfg = sb2_contraband.load()
        return sb2_smuggling_host.new({ inner = inner, ccfg = ccfg, scfg = scfg, factions = ctx.factions,
          log = engineLog, get_log = get_log, reputation = get_reputation, clock = function() return os.time() end })
      end,
      make_power = function(get_log, get_contracts, get_company_host, get_reputation)
        return sb2_power_host.new({ inner = inner, cfg = sb2_power_config.load(), factions = ctx.factions,
          chain_rules = ctx.chain_rules, log = engineLog, get_log = get_log, get_contracts = get_contracts,
          get_company_host = get_company_host, categories = ctx.tags.tracked_fu_tags,
          base_price = function(name)
            local ok2, icfg = pcall(root.itemConfig, name)
            if ok2 and type(icfg) == "table" and type(icfg.config) == "table" then return icfg.config.price end
            return nil
          end,
          rep_ok = sb2_power_host.repOkFrom(get_reputation),
          load_fleet_cfg = function() return sb2_load("sb2_config").load("/configs/sb2_fleet.config") end })
      end,
      make_orbital = function(get_log, get_power)
        return sb2_orbital_host.new({ inner = inner, factions = ctx.factions, log = engineLog, get_log = get_log,
          day_seconds = ctx.ecfg.tick_realtime_seconds,
          -- tier stanice z mocnosti (tiers_known); bez mocnosti tier 1 (precursor_echo potrebuje min_tier 4)
          tier_of = function(sid)
            local p = get_power and get_power() or nil
            local st = p ~= nil and p.state or nil
            return st ~= nil and st.tiers_known and st.tiers_known[sid] or nil
          end,
          item_exists = function(name)
            local ok2, icfg = pcall(root.itemConfig, name)
            return ok2 and icfg ~= nil
          end })
      end,
      make_sectors = function(get_log, get_power)
        local scfg = sb2_sector_config.load()
        local function power_state()
          local p = get_power()
          return p ~= nil and p.state or nil, p
        end
        return sb2_sector_host.new({ inner = inner, cfg = scfg, names = sb2_sector_config.loadNames(),
          factions = ctx.factions, risk_cfg = sb2_sector_rules.riskConfig(sb2_convoy_risk.loadConfig()),
          log = engineLog, get_log = get_log,
          tier_of = function(sid)
            local st = power_state()
            return st ~= nil and st.tiers_known and st.tiers_known[sid] or nil
          end,
          -- kvadranty firmy su sektory az po S2 (player-power 7.1); mriezkove q_* sa ignoruju
          company = function()
            local st, p = power_state()
            local out = { sectors = {}, name = p and p.company_name or nil }
            for q in pairs(st and st.quadrants or {}) do
              if string.sub(q, 1, 3) == "sc_" then out.sectors[q] = true end
            end
            return out
          end,
          law = function(faction)
            local ccfg = sb2_contraband.load()
            local rules = sb2_contraband.listFor(ccfg, faction, {})
            return { faction = faction, count = #rules }
          end,
          neighbour_limits = { neighbour = ctx.factions.thresholds.neighbour_distance,
            route = ctx.tfcfg.max_route_distance } })
      end,
      make_assault = function(get_log, get_power, get_reputation, get_company)
        local has = function(n) return type(universe[n]) == "function" end
        return sb2_assault_host.new({ inner = inner, factions = ctx.factions, log = engineLog, get_log = get_log,
          get_power = get_power, get_reputation = get_reputation, get_company = get_company,
          categories = ctx.tags.tracked_fu_tags, clock = function() return os.time() end,
          make_token = function() return sb.makeUuid() end,
          send_world = function(world_id, name, args) local p = universe.sendWorldMessage(world_id, name, args); return p end,
          world_active = has("isWorldActive") and function(w) local v = universe.isWorldActive(w); return v end or nil,
          list_backups = has("listWorldBackups") and function(w) local l = universe.listWorldBackups(w); return l end or nil,
          restore_backup = has("restoreWorldBackup") and function(w, f) local ok, err = universe.restoreWorldBackup(w, f); return ok, err end or nil,
          delete_backup = has("deleteWorldBackup") and function(f) local ok, err = universe.deleteWorldBackup(f); return ok, err end or nil })
      end,
      client_world = admin_api and type(universe.clientWorld) == "function"
        and function(id) local w = universe.clientWorld(id); return w end or nil,
      uuid_for_client = admin_api and function(id) local u = universe.uuidForClient(id); return u end or nil,
      write_export = type(universe.writeExport) == "function" and function(name, text)
        local path, err = universe.writeExport(name, text)
        return path, err
      end or nil,
      make_seed = function() return sb.makeUuid() end,
      make_uid = function() return string.sub(sb.makeUuid(), 1, cfg.universe_id_length) end,
      clock = function()
        sb2_util.require(type(os) == "table" and type(os.time) == "function", "os.time not available")
        return os.time()
      end,
      set_update_delta = (type(script) == "table" and type(script.setUpdateDelta) == "function")
        and function(n) script.setUpdateDelta(n) end or nil,
      slice_days = type(coroutine) == "table",
      slice_clock = (type(os) == "table" and type(os.clock) == "function") and os.clock or nil })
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
