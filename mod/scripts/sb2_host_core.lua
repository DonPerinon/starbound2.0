-- mod/scripts/sb2_host_core.lua
-- Cisty stavovy stroj hosta ekonomiky (variant S-B, m4 doc 2.2): drzi universe + faction
-- stav v pamati, posuva odohrany cas (playedStep), uklada iba dirty sekcie a riadi
-- hello/deliver/commit s agentom stanice na aktualnom svete. Ziadne engine API: transport
-- (world.sendEntityMessage) robi glue sb2_economy_host.lua cez requesty z poll().
-- Chyby: stav sa nacita alebo sa hned zlyha (state "failed", NIC sa nezapise); novy
-- vesmir vznika iba ked neexistuje universe AJ faction stav. Strata odpovede = timeout +
-- retry; opakovane doruceni je to iste zmrazene (prepareDelivery) a agent ho dedupuje.
-- env = { backend (sectioned universe backend), ctx (sb2_economy_day ctx), cfg (host config),
--         log = fn(msg, level), make_seed = fn()->string, make_uid = fn()->string }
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
local sb2_host_protocol = sb2_load("sb2_host_protocol")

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
  return setmetatable({ env = env, cfg = env.cfg, ctx = env.ctx, backend = env.backend,
    state = "new", error = nil, now = 0, acc = 0, last_save = 0, request_seq = 0, inflight = nil,
    hello_due = 0, retry_until = 0, world_key = nil, agent = nil, blocked = {}, warned = {},
    dirty = {}, faction_dirty = false, universe = nil, faction = nil }, Host)
end

-- Public API (stable)
-- Nacita stav z backendu alebo zalozi novy vesmir. Vrati true (running) / false (failed).
function Host:init()
  local ok, err = pcall(function()
    local hooks = { log = function(m) _log(self, m) end }
    local universe, faction = sb2_economy_day.load(self.backend, self.ctx, hooks)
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
    self.universe, self.faction = universe, faction
  end)
  if not ok then
    _fail(self, "cannot load economy state, nothing will be written: " .. tostring(err))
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
function Host:day()
  return self.universe and self.universe.economy_last_day or 0
end

-- Public API (stable)
-- Zapise dirty sekcie (a faction ak je dirty); sekcie bez zmeny sa nezapisuju, manifest
-- (hodiny) sa zapise vzdy. Po zlyhani hosta je to no-op (nikdy neprepisuje nenacitany stav).
function Host:flush()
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

-- Internal: denny krok z odohraneho casu
local function _dayStep(self, dt)
  local ok, res = pcall(sb2_economy_day.playedStep, self.universe, self.faction, dt, self.ctx)
  if not ok then _fail(self, "day step failed: " .. tostring(res)); return end
  if res.ran > 0 then
    _log(self, string.format("day %d (ran %d, skipped %d, convoys %d, clock %.0f s)",
      res.clock.day, res.ran, res.skipped, res.convoys, res.clock.seconds))
    self.dirty.stations, self.dirty.flows, self.dirty.inbox = true, true, true
    self.faction_dirty = true
    self:flush()
  end
end

-- Internal: potrebuje stanica doruceni?
local function _wantsDelivery(self)
  local a = self.agent
  if a == nil or not a.known or not a.state_ok or self.blocked[a.station_id] then return false end
  local sid, u = a.station_id, self.universe
  if not a.has_state or a.market_day == nil or a.market_day < self:day() then return true end
  if u.pending_deliveries[sid] ~= nil then return true end
  return #(u.station_inbox[sid] or {}) > 0 or #(u.station_event_inbox[sid] or {}) > 0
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
  if self.acc >= self.cfg.step_seconds then
    local step = self.acc
    self.acc = 0
    _dayStep(self, step)
    if self.state ~= "running" then return nil end
    if self.now - self.last_save >= self.cfg.autosave_seconds then self:flush() end
  end
  if self.inflight ~= nil then
    if self.now - self.inflight.t0 <= self.cfg.request_timeout_seconds then return nil end
    _log(self, "warning: " .. self.inflight.kind .. " request timed out, retrying later", "warn")
    self.inflight = nil
    self.retry_until = self.now + self.cfg.retry_seconds
    return nil
  end
  if self.now < self.retry_until then return nil end
  if _wantsDelivery(self) then
    local a = self.agent
    local ok, delivery = pcall(sb2_economy_day.prepareDelivery, self.universe, self.faction,
      a.station_id, self:day(), self.ctx)
    if not ok then _fail(self, "prepareDelivery failed: " .. tostring(delivery)); return nil end
    if delivery.delivery_id ~= nil and not delivery.resumed then
      -- zmrazene doruceni sa persistuje PRED odoslanim (inak by po reloade id kolidovalo)
      self.dirty.inbox = true
      if not self:flush() then return nil end
    end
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

-- Internal: odpoved na deliver
local function _onDeliver(self, payload, inflight)
  local delivery = inflight.delivery
  local sid = delivery.station_id
  local ok, valid = pcall(sb2_host_protocol.validateDeliverReply, payload, sid, delivery.delivery_id)
  if not ok then
    _log(self, "warning: bad deliver reply, will retry: " .. tostring(valid), "warn")
    self.retry_until = self.now + self.cfg.retry_seconds
    return
  end
  if not valid then
    if payload.reason == "invalid_state" then
      self.blocked[sid] = "invalid_state"
      _log(self, "P0 station " .. sid .. " refused delivery, market state damaged: " .. tostring(payload.detail), "error")
    else
      _log(self, "warning: delivery to " .. sid .. " failed (" .. tostring(payload.reason) .. "): "
        .. tostring(payload.detail), "warn")
      self.retry_until = self.now + self.cfg.retry_seconds
    end
    return
  end
  local cok, cerr = pcall(sb2_economy_day.commitDelivery, self.universe, sid, delivery.delivery_id, payload.result, self.ctx)
  if not cok then _fail(self, "commitDelivery failed: " .. tostring(cerr)); return end
  self.dirty.stations, self.dirty.inbox = true, true
  if self.agent then self.agent.has_state, self.agent.market_day = true, payload.result.day end
  self.hello_due = self.now + self.cfg.hello_interval_seconds
  _log(self, string.format("station %s delivered, day %d (trade %d, events %d, advanced %d%s)", sid,
    payload.result.day, payload.result.delivered_trade or 0, payload.result.delivered_events or 0,
    payload.result.days_advanced or 0, payload.result.duplicate and ", duplicate" or ""))
  self:flush()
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
  if self.state ~= "running" then return self:statusReply(nil) end
  local ok, err = pcall(sb2_host_protocol.validateRegisterArgs, args)
  if not ok then return { ok = false, reason = "bad_request", detail = tostring(err) } end
  local sid, isnew = args.station_id, false
  if _findStation(self, sid) == nil then
    local info = sb2_util.deepCopy(self.cfg.default_station_info)
    for k, v in pairs(args.info or {}) do info[k] = sb2_util.deepCopy(v) end
    local rok, rerr = pcall(sb2_economy_day.registerStation, self.universe, self.faction, sid, info, self.ctx)
    if not rok then _fail(self, "registerStation failed: " .. tostring(rerr)); return self:statusReply(nil) end
    isnew = true
    self.dirty.stations, self.faction_dirty = true, true
    self:flush()
    _log(self, "station " .. sid .. " registered (" .. tostring(info.home_race) .. ")")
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
