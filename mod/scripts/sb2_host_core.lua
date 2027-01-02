-- mod/scripts/sb2_host_core.lua
-- Cisty stavovy stroj hosta ekonomiky (variant S-B, m4 doc 2.2): drzi universe + faction
-- stav v pamati, posuva odohrany cas (playedStep), uklada iba dirty sekcie a riadi
-- hello/deliver/commit s agentom stanice na aktualnom svete. Ziadne engine API: transport
-- (world.sendEntityMessage) robi glue sb2_economy_host.lua cez requesty z poll().
-- Chyby: stav sa nacita alebo sa hned zlyha (state "failed", NIC sa nezapise); novy
-- vesmir vznika iba ked neexistuje universe AJ faction stav. Strata odpovede = timeout +
-- retry; opakovane doruceni je to iste zmrazene (prepareDelivery) a agent ho dedupuje.
-- env = { backend (sectioned universe backend), ctx (sb2_economy_day ctx), cfg (host config),
--         log = fn(msg, level), make_seed = fn()->string, make_uid = fn()->string,
--         allow_create = bool (default true; false = bez stavu cakaj v stave "awaiting", viz
--         createNew / adoptMigrated: universe host tak da hracovi sancu migrovat S-B stav)
--         slice_days = bool (denny krok po rezoch cez sb2_budget, viz docs/performance-baseline.md
--         "Oprava sekani: navrh" B), slice_clock = fn()->sekundy|nil (os.clock; bez neho rez podla jednotiek) }
-- Host simuluje najviac jeden ekonomicky den na jeden beh (dobehnutie po dnoch, ulozene po kazdom).
-- Relay API (relayHello/relayCommit) obsluhuje agentov na svetoch hracov z universe kontextu:
-- bezstavove, host drzi stav; hrac iba preposiela spravy agentovi (sb2_agent_relay).
-- Used by: sb2_economy_host (player generic script), testy
-- Performance: poll() je v jednom dni par aritmetickych operacii; vsetko ostatne cold path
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
local sb2_trade_flow = sb2_load("sb2_trade_flow")
local sb2_faction_state = sb2_load("sb2_faction_state")
local sb2_economy_day = sb2_load("sb2_economy_day")
local sb2_auto_station = sb2_load("sb2_auto_station")
local sb2_host_protocol = sb2_load("sb2_host_protocol")
local sb2_economy_clock = sb2_load("sb2_economy_clock")
local sb2_budget = sb2_load("sb2_budget")

local sb2_host_core = {}
local Host = {}
Host.__index = Host

local MSG = sb2_host_protocol.MSG

-- Internal
local function _log(self, msg, level)
  self.env.log("[SB2] host: " .. msg, level)
end

-- Internal: tvrda chyba: host sa zastavi, nic sa uz nezapise (no silent failures)
local function _fail(self, msg)
  self.state = "failed"
  self.error = msg
  self.inflight = nil
  self.day_job = nil  -- rozrobeny den po poruche sa zahodi, nic sa nezapise
  _log(self, "P0 " .. msg, "error")
end

-- Public API (stable)
function sb2_host_core.new(env)
  sb2_util.require(type(env) == "table", "host core: env required")
  sb2_util.require(type(env.backend) == "table" and type(env.backend.saveSections) == "function",
    "host core: env.backend must be a sectioned universe backend")
  for _, name in ipairs({ "log", "make_seed", "make_uid" }) do
    sb2_util.require(type(env[name]) == "function", "host core: env." .. name .. " must be a function")
  end
  sb2_host_protocol.validateConfig(env.cfg)
  sb2_economy_day.validateContext(env.ctx)
  -- auto_cfg = sb2_auto_station config; bez neho host odmieta registracie s origin = "auto" (loguje)
  if env.auto_cfg ~= nil then sb2_auto_station.validateConfig(env.auto_cfg) end
  return setmetatable({ env = env, cfg = env.cfg, ctx = env.ctx, backend = env.backend, auto_cfg = env.auto_cfg,
    state = "new", error = nil, allow_create = env.allow_create ~= false, now = 0, acc = 0, last_save = 0, request_seq = 0, inflight = nil,
    hello_due = 0, retry_until = 0, world_key = nil, agent = nil, blocked = {}, warned = {},
    dirty = {}, faction_dirty = false, universe = nil, faction = nil,
    day_job = nil, catchup = 0 }, Host)
end

-- Internal: exportne kategorie pre stanicu (M7): deterministicky podla world_seed + station_id
local function _assignExports(self, station_id)
  local cats = sb2_util.sortedKeys(self.ctx.tags.category_defaults)
  return sb2_trade_flow.assignExports(self.universe.world_seed, station_id, cats,
    self.ctx.tfcfg.export_categories_per_station, self.ctx.tfcfg.export_bonus_categories)
end

-- Internal: stanice bez `exports_source` (stary stav pred M7) dostanu zdroj exportov. Stary default
-- bol kazdej stanici {"ore"}, vtedy ziadny konvoj nemal cielovu stanicu; presne tento default
-- (alebo chybajuci zoznam) sa prepise priradenim, vsetko ostatne je explicitne (admin/hook).
local function _reconcileExports(self)
  local changed, assigned = 0, 0
  for i = 1, #self.universe.known_stations do
    local rec = self.universe.known_stations[i]
    if rec.exports_source == nil then
      local ex = rec.exports
      if ex == nil or #ex == 0 or (#ex == 1 and ex[1] == "ore") then
        rec.exports, rec.exports_source = _assignExports(self, rec.station_id), "assigned"
        assigned = assigned + 1
      else
        rec.exports_source = "explicit"
      end
      changed = changed + 1
    end
  end
  if changed > 0 then
    self.dirty.stations = true
    _log(self, "exports reconciled for " .. changed .. " station(s), " .. assigned
      .. " assigned from the seed (legacy default 'ore' replaced)")
  end
end

-- Internal: kategoria pridana po vzniku galaxie (cfg.export_bonus_categories) nema v ulozenom stave
-- ziadneho exportera. Raz na kategoriu ju dostanu pridelene stanice rovnakym hodom ako nove
-- registracie; explicitne exporty sa nemenia. Zaznam: universe.export_bonus_applied (manifest core).
local function _reconcileBonusExports(self)
  local u, bonus = self.universe, self.ctx.tfcfg.export_bonus_categories or {}
  for _, category in ipairs(sb2_util.sortedKeys(bonus)) do
    local applied = u.export_bonus_applied or {}
    if not applied[category] and self.ctx.tags.category_defaults[category] ~= nil then
      local added = 0
      for i = 1, #u.known_stations do
        local rec = u.known_stations[i]
        local has = false
        for k = 1, #(rec.exports or {}) do has = has or rec.exports[k] == category end
        if rec.exports_source == "assigned" and not has
          and sb2_trade_flow.hasBonusExport(u.world_seed, rec.station_id, category, bonus[category]) then
          rec.exports[#rec.exports + 1] = category
          table.sort(rec.exports)
          added = added + 1
        end
      end
      applied[category] = true
      u.export_bonus_applied = applied
      self.dirty.core = true
      if added > 0 then
        self.dirty.stations = true
        _log(self, "export category " .. category .. " added to " .. added .. " existing station(s)")
      end
    end
  end
end

-- Public API (stable)
-- Pripoji Galaxy Event Log (sb2_event_emit instancia): sink dennych udalosti, hooky registracie a
-- dorucenia, flush spolu so stavom. Bez volania sa host spravuje ako doteraz (S-B hrac: bez dennika).
function Host:attachEvents(events)
  sb2_util.require(type(events) == "table" and type(events.onDay) == "function", "attachEvents: event emitter required")
  self.events = events
  self.ctx.event_sink = function(info) events:onDay(info) end
end

-- Public API (stable)
-- Nacita stav z backendu alebo zalozi novy vesmir. Vrati true (running) / false (failed).
function Host:init()
  local ok, err = pcall(function()
    local hooks = { log = function(m) _log(self, m) end }
    local universe, faction = sb2_economy_day.load(self.backend, self.ctx, hooks)
    if universe == nil and faction == nil and not self.allow_create then
      self.awaiting = true  -- ziadny stav a vytvorenie je zakazane (migracia?), nic sa nezapise
      return
    end
    self.awaiting = nil
    if universe == nil and faction == nil then
      universe = sb2_trade_flow.newUniverse(self.env.make_seed(), 0)
      universe.universe_id = self.env.make_uid()
      faction = sb2_economy_day.newFactionState(0, self.ctx)
      self.created = true
      _log(self, "new universe " .. universe.universe_id)
    end
    sb2_util.require(universe ~= nil and faction ~= nil,
      "universe and faction state out of sync in storage (one is missing), refusing to continue")
    sb2_trade_flow.ensureUniverse(universe)
    if universe.universe_id == nil then
      universe.universe_id = self.env.make_uid()
      self.dirty.core = true
      _log(self, "universe_id assigned " .. universe.universe_id)
    end
    sb2_host_protocol.validateUid(universe.universe_id)
    -- druh ulozista je vidiet v stave (migracia medzi backendmi nesmie byt neviditelna)
    if self.backend.kind ~= nil and universe.backend ~= self.backend.kind then
      universe.backend = self.backend.kind
      self.dirty.core = true
    end
    self.universe, self.faction = universe, faction
    _reconcileExports(self)
    _reconcileBonusExports(self)
  end)
  if not ok then
    _fail(self, "cannot load economy state, nothing will be written: " .. tostring(err))
    return false
  end
  if self.awaiting then
    self.state = "awaiting"
    _log(self, "no economy state in storage, waiting for migration decision before creating a new universe")
    return false
  end
  self.state = "running"
  if self.created or self.dirty.core then
    self.dirty.stations, self.dirty.flows, self.dirty.inbox = true, true, true
    self.faction_dirty = true
    self:flush()
  end
  _log(self, "running, uid " .. self.universe.universe_id .. ", day " .. self:day() .. ", "
    .. #self.universe.known_stations .. " stations")
  return self.state == "running"
end

-- Public API (stable)
-- Z stavu "awaiting" (alebo po init bez stavu) vytvori novy vesmir. Vrati true (running).
function Host:createNew()
  sb2_util.require(self.state == "awaiting" or self.state == "new", "createNew: host is " .. tostring(self.state))
  self.allow_create = true
  return self:init()
end

-- Public API (stable)
-- Jednorazova migracia S-B (player property hraca) -> storage tohto hosta. Iba zo stavu "awaiting"
-- (v storage nic nie je, nikdy neprepisuje existujuci stav). Kopia ide cez
-- sb2_storage.migrateBackendState (backup `<kluc>_bak_from_player` + spatne citanie); po nacitani
-- sa porovnaju kluce identity (uid, den, hodiny, pocet stanic, den frakcii); nezhoda = P0 a stop.
function Host:adoptMigrated(universe, faction)
  sb2_util.require(self.state == "awaiting", "adoptMigrated: host is " .. tostring(self.state) .. ", not awaiting")
  local ok, err = pcall(function()
    sb2_trade_flow.validateUniverse(universe)
    sb2_faction_state.validate(faction)
    local fkey = self.ctx.day_cfg.faction_state_key
    local mem = sb2_storage.newMemoryBackend()
    mem.save(sb2_trade_flow.UNIVERSE_KEY, universe)
    mem.save(fkey, faction)
    local done = sb2_storage.migrateBackendState(mem, self.backend, { sb2_trade_flow.UNIVERSE_KEY, fkey },
      function(m, level) self.env.log(m, level) end)
    sb2_util.require(#done == 2, "P0: migration copied " .. #done .. " of 2 state keys, refusing to continue")
  end)
  if not ok then
    _fail(self, "migration from player state failed, nothing more will be written: " .. tostring(err))
    return false
  end
  self.allow_create = true
  if not self:init() then return false end
  local u, f = self.universe, self.faction
  local bad = nil
  if universe.universe_id ~= nil and u.universe_id ~= universe.universe_id then bad = "universe_id" end
  if u.economy_last_day ~= universe.economy_last_day then bad = "economy_last_day" end
  if (u.clock_seconds or 0) ~= (universe.clock_seconds or 0) then bad = "clock_seconds" end
  if #u.known_stations ~= #(universe.known_stations or {}) then bad = "known_stations" end
  if f.day ~= faction.day then bad = "faction day" end
  if bad ~= nil then
    _fail(self, "P0 migration mismatch after reload (" .. bad .. "), original is kept in player property and in "
      .. sb2_trade_flow.UNIVERSE_KEY .. "_bak_from_player")
    return false
  end
  _log(self, "migrated S-B state: uid " .. u.universe_id .. ", day " .. self:day() .. ", "
    .. #u.known_stations .. " stations")
  return true
end

-- Public API (stable)
function Host:day()
  return self.universe and self.universe.economy_last_day or 0
end

-- Public API (stable)
-- Zapise dirty sekcie (a faction ak je dirty); sekcie bez zmeny sa nezapisuju, manifest
-- (hodiny) sa zapise vzdy. Po zlyhani hosta je to no-op (nikdy neprepisuje nenacitany stav).
function Host:flush()
  self:finishDay()  -- rozrobeny den sa nikdy neuklada
  if self.state ~= "running" then return false end
  local ok, err = pcall(function()
    sb2_trade_flow.validateUniverse(self.universe)
    self.backend.saveSections(sb2_trade_flow.UNIVERSE_KEY, self.universe, self.dirty)
    if self.faction_dirty then
      sb2_faction_state.validate(self.faction)
      sb2_storage.saveState(self.backend, self.ctx.day_cfg.faction_state_key, self.faction)
    end
  end)
  if not ok then
    _fail(self, "save failed: " .. tostring(err))
    return false
  end
  self.dirty, self.faction_dirty, self.last_save = {}, false, self.now
  if self.events ~= nil then self.events:flush() end  -- chyba dennika ho iba vypne, nikdy nezhodi host
  return true
end

-- Internal
local function _findStation(self, station_id)
  local list = self.universe.known_stations
  for i = 1, #list do
    if list[i].station_id == station_id then return list[i] end
  end
  return nil
end

-- Internal: po dokoncenom dni: log, dirty flagy, ulozenie
local function _commitDay(self, res)
  if res.ran > 0 then
    _log(self, string.format("day %d (ran %d, skipped %d, convoys +%d, arriving %d, active %d, inbox %d, dropped %d, clock %.0f s)",
      res.day, res.ran, res.skipped, res.convoys, res.arrivals or 0, res.active_convoys or 0,
      res.inbox_total or 0, self.universe.inbox_dropped.total, self.universe.clock_seconds))
    if res.pending > 0 and self.catchup == 0 then
      _log(self, "catching up " .. (res.pending + res.ran) .. " days, one day at a time")
    elseif res.pending > 0 then
      _log(self, "catching up, " .. res.pending .. " day(s) left")
    elseif self.catchup > 0 then
      _log(self, "catch-up finished at day " .. res.day)
    end
    self.catchup = res.pending
    self.dirty.stations, self.dirty.flows, self.dirty.inbox = true, true, true
    self.faction_dirty = true
    if self:flush() then sb2_storage.flush(self.backend) end  -- mod_storage: na disk hned po dni
    if self.events ~= nil then self.events:sync() end
  else
    self.catchup = res.pending or 0
  end
end

-- Internal: jeden rez rozrobeneho dna; po poslednom reze sa den v DALSOM volani zapise (commit)
local function _stepJob(self)
  local job = self.day_job
  -- hook denneho kroku nesmie den dokoncovat (napr. cez flush): coroutine by sa obnovila sama zo seba
  sb2_util.require(not job.stepping, "day step is re-entrant: a day hook must not flush or finish the day")
  if job.result ~= nil then
    self.day_job = nil
    _commitDay(self, job.result)
    return
  end
  job.stepping = true
  local ok, err = pcall(job.slicer.step)
  job.stepping = false
  if not ok then
    self.day_job = nil
    _fail(self, "day step failed: " .. tostring(err))
  end
end

-- Internal: posunie hodiny o dt a ak je co simulovat, spusti den (po rezoch, alebo hned)
local function _dayStep(self, dt)
  local opts = { max_days = 1 }
  local ok, clock, due = pcall(sb2_economy_day.advanceClock, self.universe, dt, self.ctx)
  if not ok then _fail(self, "day step failed: " .. tostring(clock)); return end
  if not due then self.catchup = 0; return end
  local universe, faction, ctx = self.universe, self.faction, self.ctx
  -- hodiny pozadu (nic sa nesimuluje, iba varovanie) nepotrebuju rezy
  if not self.env.slice_days or (universe.economy_last_day ~= nil and clock.day < universe.economy_last_day) then
    local rok, res = pcall(sb2_economy_day.universeDay, universe, faction, clock.day, ctx, opts)
    if not rok then _fail(self, "day step failed: " .. tostring(res)); return end
    _commitDay(self, res)
    return
  end
  local job = {}
  job.slicer = sb2_budget.new(function()
    job.result = sb2_economy_day.universeDay(universe, faction, clock.day, ctx, opts)
  end, { clock = self.env.slice_clock, ms = ctx.day_cfg.day_slice_budget_ms })
  self.day_job = job
  _stepJob(self)
end

-- Public API (stable): je rozrobeny den (stav v pamati je neuplny, nesmie sa citat na zapis ani ulozit)?
function Host:dayInProgress()
  return self.day_job ~= nil
end

-- Public API (stable): dokonci rozrobeny den naraz a ulozi ho. No-op bez rozrobeneho dna.
function Host:finishDay()
  while self.day_job ~= nil do _stepJob(self) end
end

-- Public API (stable)
-- Admin "Dalsi den" (docs/player-trade-loop.md 4.4): posunie hodiny na zaciatok dalsieho ekonomickeho dna
-- a spusti TEN ISTY krok ako planovany den (_dayStep s dt = 0). Stanice dobehnu den pri dalsom doruceni
-- (relay / player host), rovnako ako po beznom dni. Vrati day_before, den po kroku, pending (bool: den sa
-- este pocita po rezoch) alebo nil + dovod.
function Host:advanceDay()
  self:finishDay()
  if self.state ~= "running" then return nil, "host_" .. tostring(self.state) end
  local ccfg = { tick_realtime_seconds = self.ctx.ecfg.tick_realtime_seconds,
    max_clock_step_seconds = self.ctx.day_cfg.max_clock_step_seconds }
  local u = self.universe
  local seconds = sb2_economy_clock.ensure(u, ccfg)
  local before = u.economy_last_day or sb2_economy_clock.dayFromSeconds(seconds, ccfg)
  local start = sb2_economy_clock.secondsAtDay(before + 1, ccfg)
  if u.clock_seconds < start then u.clock_seconds = start end
  self.dirty.core = true
  _dayStep(self, 0)
  if self.state ~= "running" then return nil, "host_" .. tostring(self.state) end
  if self.day_job ~= nil then return before, before + 1, true end
  return before, self:day(), false
end

-- Internal: potrebuje stanica (agent `a`) doruceni?
local function _wantsDeliveryFor(self, a)
  if a == nil or not a.known or not a.state_ok or self.blocked[a.station_id] then return false end
  local sid, u = a.station_id, self.universe
  if not a.has_state or a.market_day == nil or a.market_day < self:day() then return true end
  -- zmenil sa zoznam otvorenych zmluv stanice (skrytie itemu u obchodnikov)
  local rec = _findStation(self, sid)
  if rec ~= nil and (rec.contract_rev or 0) > (rec.contract_ack or 0) then return true end
  -- zmenila sa uroven reputacie niekoho u vlastnika stanice (rep_tiers)
  if rec ~= nil and (rec.rep_rev or 0) > (rec.rep_ack or 0) then return true end
  if u.pending_deliveries[sid] ~= nil then return true end
  return #(u.station_inbox[sid] or {}) > 0 or #(u.station_event_inbox[sid] or {}) > 0
end

-- Internal
local function _wantsDelivery(self) return _wantsDeliveryFor(self, self.agent) end

-- Internal: zmrazene doruceni pre stanicu sid (persistuje sa PRED odoslanim). nil + fail pri chybe.
local function _prepare(self, sid)
  local ok, delivery = pcall(sb2_economy_day.prepareDelivery, self.universe, self.faction, sid, self:day(), self.ctx)
  if not ok then _fail(self, "prepareDelivery failed: " .. tostring(delivery)); return nil end
  if delivery.delivery_id ~= nil and not delivery.resumed then
    self.dirty.inbox = true
    if not self:flush() then return nil end
  end
  return delivery
end

-- Internal
local function _newRequest(self, kind, message, args, extra)
  self.request_seq = self.request_seq + 1
  local req = { id = self.request_seq, kind = kind, target = self.cfg.agent_unique_id, message = message, args = args }
  self.inflight = { id = req.id, kind = kind, t0 = self.now, delivery = extra }
  return req
end

-- Public API (stable)
-- Volaj z update(dt) hosta. Vrati request { id, target, message, args } na odoslanie
-- (world.sendEntityMessage) alebo nil. world_key = identita aktualneho sveta (zmena = novy hello).
function Host:poll(dt, world_key)
  if self.state ~= "running" then return nil end
  self.now = self.now + dt
  self.acc = self.acc + dt
  if world_key ~= self.world_key then
    self.world_key, self.agent, self.inflight = world_key, nil, nil
    self.hello_due = self.now + self.cfg.hello_after_warp_seconds
    self.warned = {}
  end
  if self.day_job ~= nil then
    _stepJob(self)
    if self.state ~= "running" or self.day_job ~= nil then return nil end
  else
    local wait = self.cfg.step_seconds
    if self.catchup > 0 then wait = self.ctx.day_cfg.catchup_step_seconds end
    if self.acc >= wait then
      local step = self.acc
      self.acc = 0
      _dayStep(self, step)
      if self.state ~= "running" or self.day_job ~= nil then return nil end
      if self.now - self.last_save >= self.cfg.autosave_seconds then self:flush() end
    end
  end
  -- world_key nil = universe host (server, bez sveta): iba denny krok, ziadny hello/deliver na agenta.
  -- Inak by sa vytvoril request, ktory nikto neposle, a kazdych 10 s by sa logoval timeout (2026-12-31).
  if world_key == nil then return nil end
  if self.inflight ~= nil then
    if self.now - self.inflight.t0 <= self.cfg.request_timeout_seconds then return nil end
    _log(self, "warning: " .. self.inflight.kind .. " request timed out, retrying later", "warn")
    self.inflight = nil
    self.retry_until = self.now + self.cfg.retry_seconds
    return nil
  end
  if self.now < self.retry_until then return nil end
  if _wantsDelivery(self) then
    local delivery = _prepare(self, self.agent.station_id)  -- persistuje sa PRED odoslanim
    if delivery == nil then return nil end
    return _newRequest(self, "deliver", MSG.deliver, { protocol = self.cfg.protocol_version,
      uid = self.universe.universe_id, day = self:day(), delivery = delivery }, delivery)
  end
  if self.now >= self.hello_due and self.universe.economy_last_day ~= nil then
    return _newRequest(self, "hello", MSG.hello, { protocol = self.cfg.protocol_version,
      uid = self.universe.universe_id, day = self:day() })
  end
  return nil
end

-- Internal: odpoved na hello
local function _onHello(self, payload)
  local ok, valid = pcall(sb2_host_protocol.validateHelloReply, payload)
  if not ok then _log(self, "warning: bad hello reply: " .. tostring(valid), "warn"); return end
  self.hello_due = self.now + self.cfg.hello_interval_seconds
  if not valid then
    _log(self, "warning: hello rejected: " .. tostring(payload.reason) .. " " .. tostring(payload.detail), "warn")
    return
  end
  local sid = payload.station_id
  self.agent = { station_id = sid, has_state = payload.has_state, state_ok = payload.state_ok ~= false,
    market_day = payload.market_day, known = _findStation(self, sid) ~= nil }
  if not self.agent.state_ok and not self.blocked[sid] then
    self.blocked[sid] = "invalid_state"
    _log(self, "P0 market state of " .. sid .. " is damaged (" .. tostring(payload.detail)
      .. "), deliveries paused, state left untouched", "error")
  elseif not self.agent.known and not self.warned[sid] then
    self.warned[sid] = true
    _log(self, "station " .. sid .. " is not registered in the economy, open its terminal")
  end
end

-- Internal: spolocne vyhodnotenie odpovede agenta na deliver (player host S-B aj relay).
-- Vrati "ok" | "retry" | "blocked" | "failed".
local function _applyDeliverReply(self, payload, sid, delivery_id)
  local ok, valid = pcall(sb2_host_protocol.validateDeliverReply, payload, sid, delivery_id)
  if not ok then
    _log(self, "warning: bad deliver reply, will retry: " .. tostring(valid), "warn")
    return "retry"
  end
  if not valid then
    if payload.reason == "invalid_state" then
      self.blocked[sid] = "invalid_state"
      _log(self, "P0 station " .. sid .. " refused delivery, market state damaged: " .. tostring(payload.detail), "error")
      return "blocked"
    end
    _log(self, "warning: delivery to " .. sid .. " failed (" .. tostring(payload.reason) .. "): "
      .. tostring(payload.detail), "warn")
    return "retry"
  end
  local cok, cerr = pcall(sb2_economy_day.commitDelivery, self.universe, sid, delivery_id, payload.result, self.ctx)
  if not cok then _fail(self, "commitDelivery failed: " .. tostring(cerr)); return "failed" end
  self.dirty.stations, self.dirty.inbox = true, true
  if self.events ~= nil then self.events:onDelivery(sid, payload.result, self:day()) end
  _log(self, string.format("station %s delivered, day %d (trade %d, events %d, advanced %d%s)", sid,
    payload.result.day, payload.result.delivered_trade or 0, payload.result.delivered_events or 0,
    payload.result.days_advanced or 0, payload.result.duplicate and ", duplicate" or ""))
  self:flush()
  return "ok"
end

-- Internal: odpoved na deliver
local function _onDeliver(self, payload, inflight)
  local delivery = inflight.delivery
  local sid = delivery.station_id
  local res = _applyDeliverReply(self, payload, sid, delivery.delivery_id)
  if res == "retry" then
    self.retry_until = self.now + self.cfg.retry_seconds
  elseif res == "ok" then
    if self.agent then self.agent.has_state, self.agent.market_day = true, payload.result.day end
    self.hello_due = self.now + self.cfg.hello_interval_seconds
  end
end

-- Public API (stable)
-- Odpoved na request (ok = promise uspel, payload = result alebo text chyby). Neznamy/stary
-- id (po timeoute) sa ignoruje.
function Host:onResponse(id, ok, payload)
  local inflight = self.inflight
  if inflight == nil or inflight.id ~= id or self.state ~= "running" then return end
  self.inflight = nil
  if not ok then
    if inflight.kind == "hello" then
      self.hello_due = self.now + self.cfg.hello_interval_seconds  -- na svete nie je terminal
      if not self.warned.noagent then
        self.warned.noagent = true
        _log(self, "no station agent on this world (" .. tostring(payload) .. ")")
      end
    else
      _log(self, "warning: deliver failed: " .. tostring(payload) .. ", retrying later", "warn")
      self.retry_until = self.now + self.cfg.retry_seconds
    end
    return
  end
  if inflight.kind == "hello" then _onHello(self, payload) else _onDeliver(self, payload, inflight) end
end

-- Public API (stable)
function Host:inflightId()
  return self.inflight and self.inflight.id or nil
end

-- Public API (stable)
-- Vonkajsia porucha (glue): host sa zastavi, nic sa nezapise.
function Host:fail(msg)
  _fail(self, msg)
end

-- Public API (stable)
-- Relay: odpoved agenta na hello (z sveta hraca) -> { ok, deliver = bool, args }. args je
-- payload pre sb2.agent.deliver (zmrazene doruceni je persistovane a flushnute pred odpoved).
function Host:relayHello(reply)
  self:finishDay()
  if self.state ~= "running" then return { ok = false, reason = "host_" .. self.state, detail = self.error } end
  local ok, valid = pcall(sb2_host_protocol.validateHelloReply, reply)
  if not ok then return { ok = false, reason = "bad_hello", detail = tostring(valid) } end
  if not valid then return { ok = false, reason = "agent_refused", detail = type(reply) == "table" and reply.reason or nil } end
  local sid = reply.station_id
  local a = { station_id = sid, has_state = reply.has_state, state_ok = reply.state_ok ~= false,
    market_day = reply.market_day, known = _findStation(self, sid) ~= nil }
  if not a.state_ok then
    if not self.blocked[sid] then
      self.blocked[sid] = "invalid_state"
      _log(self, "P0 market state of " .. sid .. " is damaged (" .. tostring(reply.detail)
        .. "), deliveries paused, state left untouched", "error")
    end
    return { ok = true, deliver = false, reason = "blocked" }
  end
  if not a.known then
    if not self.warned[sid] then
      self.warned[sid] = true
      _log(self, "station " .. sid .. " is not registered in the economy, open its terminal")
    end
    return { ok = true, deliver = false, reason = "unknown_station" }
  end
  if not _wantsDeliveryFor(self, a) then return { ok = true, deliver = false } end
  local delivery = _prepare(self, sid)
  if delivery == nil then return { ok = false, reason = "host_" .. self.state, detail = self.error } end
  return { ok = true, deliver = true, args = { protocol = self.cfg.protocol_version,
    uid = self.universe.universe_id, day = self:day(), delivery = delivery } }
end

-- Public API (stable)
-- Relay: odpoved agenta na deliver { station_id, delivery_id, reply } -> { ok, committed, day }.
function Host:relayCommit(args)
  self:finishDay()
  if self.state ~= "running" then return { ok = false, reason = "host_" .. self.state, detail = self.error } end
  -- delivery_id moze byt nil (prve doruceni stanice bez stavu nema co zmrazit)
  if type(args) ~= "table" or type(args.station_id) ~= "string" then
    return { ok = false, reason = "bad_request", detail = "station_id required" }
  end
  local res = _applyDeliverReply(self, args.reply, args.station_id, args.delivery_id)
  if res == "ok" then return { ok = true, committed = true, day = self:day() } end
  return { ok = false, reason = res == "failed" and ("host_" .. self.state) or res, detail = self.error }
end

-- Public API (stable)
-- Stavovy reply pre terminal (sb2.host.status / register).
function Host:statusReply(station_id)
  if self.state ~= "running" then
    return { ok = false, reason = "host_" .. self.state, detail = self.error }
  end
  local rec = station_id and _findStation(self, station_id) or nil
  return { ok = true, host_state = self.state, uid = self.universe.universe_id, day = self:day(),
    clock_seconds = self.universe.clock_seconds, stations = #self.universe.known_stations,
    registered = rec ~= nil, last_delivery_day = rec and rec.snapshot_day or nil,
    blocked = station_id and self.blocked[station_id] or nil }
end

-- Public API (stable)
-- Registracia stanice terminalom. Idempotentne: znama stanica sa neprepisuje. Vrati status reply (+ new).
function Host:registerStation(args)
  if type(args) ~= "table" or self.universe == nil or _findStation(self, args.station_id) == nil then
    self:finishDay()  -- nova stanica meni stav; znama je iba citanie
  end
  if self.state ~= "running" then return self:statusReply(nil) end
  local ok, err = pcall(sb2_host_protocol.validateRegisterArgs, args)
  if not ok then return { ok = false, reason = "bad_request", detail = tostring(err) } end
  local sid, isnew = args.station_id, false
  local is_auto = args.origin == sb2_auto_station.ORIGIN
  if is_auto and _findStation(self, sid) == nil then
    -- automaticka stanica (merchant hook): strop a validacia id na serveri, odmietnutie sa vzdy zaloguje
    local why = sb2_auto_station.refusal(self.auto_cfg, self.universe.known_stations, sid)
    if why ~= nil then
      if not self.warned["auto:" .. sid .. ":" .. why] then
        self.warned["auto:" .. sid .. ":" .. why] = true
        _log(self, "automatic station " .. tostring(sid) .. " refused (" .. why .. "), stations: "
          .. #self.universe.known_stations .. ", merchants on that world keep FU prices", "warn")
      end
      local reply = self:statusReply(sid)
      reply.ok, reply.reason, reply.detail = false, sb2_auto_station.REFUSED, why
      return reply
    end
  end
  if _findStation(self, sid) == nil then
    local info = sb2_util.deepCopy(self.cfg.default_station_info)
    for k, v in pairs(args.info or {}) do info[k] = sb2_util.deepCopy(v) end
    if is_auto and self.auto_cfg.assign_faction then
      info.home_race = sb2_auto_station.homeRace(self.ctx.factions, self.universe.world_seed, sid,
        args.info ~= nil and args.info.home_race or nil)
    end
    -- exports: explicitne (admin parameter / hook / specializacia) ostanu, inak deterministicke priradenie (M7)
    local exports_source = "explicit"
    if info.exports == nil then
      info.exports, exports_source = _assignExports(self, sid), "assigned"
    end
    local rok, rerr = pcall(sb2_economy_day.registerStation, self.universe, self.faction, sid, info, self.ctx)
    if not rok then _fail(self, "registerStation failed: " .. tostring(rerr)); return self:statusReply(nil) end
    if is_auto then _findStation(self, sid).origin = sb2_auto_station.ORIGIN end
    _findStation(self, sid).exports_source = exports_source
    isnew = true
    if self.events ~= nil then self.events:onRegister(_findStation(self, sid), self:day()) end
    self.dirty.stations, self.faction_dirty = true, true
    self:flush()
    _log(self, "station " .. sid .. " registered (" .. tostring(info.home_race) .. ", exports "
      .. table.concat(info.exports, "+") .. " " .. exports_source .. ")" .. (is_auto and " [auto]" or ""))
  end
  self.hello_due, self.retry_until = self.now, 0
  if self.agent and self.agent.station_id == sid then self.agent.known = true end
  local reply = self:statusReply(sid)
  reply.new = isnew
  return reply
end

-- Public API (stable)
-- Data pre zalozku Frakcie terminalu (kopia stavu + zoznam stanic).
function Host:factionsView()
  if self.state ~= "running" then return self:statusReply(nil) end
  local stations = {}
  for i, rec in ipairs(self.universe.known_stations) do
    stations[i] = { station_id = rec.station_id, world_coords = rec.world_coords }
  end
  return { ok = true, day = self.faction.day, state = sb2_util.deepCopy(self.faction), stations = stations }
end

_G["sb2_host_core"] = sb2_host_core
return sb2_host_core
