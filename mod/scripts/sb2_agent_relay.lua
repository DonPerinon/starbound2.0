-- mod/scripts/sb2_agent_relay.lua
-- Player host v rezime "standby" (universe host bezi na serveri, sb2_universe_host): stav
-- ekonomiky je na serveri, hracov skript uz nema hodiny ani denny krok. Zostava mu to, co
-- potrebuje svet hraca: dorucit denne udalosti agentovi stanice na aktualnom svete. Tento
-- stavovy stroj je cisty (bez enginu): poll() vracia request, glue ho odosle bud ako entity
-- message agentovi ("entity") alebo ako universe message serveru ("universe") a odpoved
-- vrati cez onResponse(). Jeden request naraz, timeout + retry; opakovane doruceni je
-- bezpecne (server drzi zmrazene doruceni, agent dedupuje).
-- Cyklus: status -> hello (agent) -> relayHello (server) -> deliver (agent) -> relayCommit (server).
-- Used by: sb2_economy_host (standby), testy
-- Performance: poll() je jedno porovnanie casu; cyklus raz za hello_interval_seconds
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
local sb2_host_protocol = sb2_load("sb2_host_protocol")

local sb2_agent_relay = {}
local Relay = {}
Relay.__index = Relay

local MSG, UMSG = sb2_host_protocol.MSG, sb2_host_protocol.UMSG

-- Public API (stable)
-- env = { cfg = sb2_host_protocol config, log = fn(msg, level),
--   on_station = fn(station_id, day, world_key) (volitelne: server potvrdil stanicu na tomto svete) }
function sb2_agent_relay.new(env)
  sb2_util.require(type(env) == "table" and type(env.log) == "function", "agent relay: env.log required")
  sb2_host_protocol.validateConfig(env.cfg)
  return setmetatable({ env = env, cfg = env.cfg, now = 0, due = 0, seq = 0, world_key = nil,
    inflight = nil, next_kind = nil, carry = {}, info = nil, warned = {} }, Relay)
end

-- Internal
local function _log(self, msg, level) self.env.log("[SB2] relay: " .. msg, level) end

-- Internal: hotovy cyklus / chyba -> pauza do dalsieho cyklu
local function _finish(self, seconds)
  self.next_kind, self.carry = nil, {}
  self.due = self.now + seconds
end

-- Internal
local function _request(self, kind)
  local c = self.carry
  local req
  if kind == "status" then
    req = { via = "universe", message = UMSG.status, args = {} }
  elseif kind == "hello" then
    req = { via = "entity", target = self.cfg.agent_unique_id, message = MSG.hello,
      args = { protocol = self.cfg.protocol_version, uid = self.info.uid, day = self.info.day } }
  elseif kind == "relayHello" then
    req = { via = "universe", message = UMSG.relayHello, args = { reply = c.hello } }
  elseif kind == "deliver" then
    req = { via = "entity", target = self.cfg.agent_unique_id, message = MSG.deliver, args = c.deliver_args }
  else  -- commit
    req = { via = "universe", message = UMSG.relayCommit, args = { station_id = c.station_id,
      delivery_id = c.delivery_id, reply = c.deliver_reply } }
  end
  self.seq = self.seq + 1
  req.id, req.kind = self.seq, kind
  self.inflight = { id = req.id, kind = kind, t0 = self.now }
  self.next_kind = nil
  return req
end

-- Public API (stable)
-- Volaj z update(dt). Vrati request { id, kind, via, target?, message, args } alebo nil.
-- world_key = identita aktualneho sveta (zmena = novy cyklus po hello_after_warp_seconds).
function Relay:poll(dt, world_key)
  self.now = self.now + dt
  if world_key ~= self.world_key then
    self.world_key, self.inflight, self.next_kind, self.carry = world_key, nil, nil, {}
    self.due = self.now + self.cfg.hello_after_warp_seconds
    self.warned = {}
  end
  if self.inflight ~= nil then
    if self.now - self.inflight.t0 <= self.cfg.request_timeout_seconds then return nil end
    _log(self, "warning: " .. self.inflight.kind .. " request timed out, retrying later", "warn")
    self.inflight = nil
    _finish(self, self.cfg.retry_seconds)
    return nil
  end
  if self.next_kind ~= nil then return _request(self, self.next_kind) end
  if self.now >= self.due then return _request(self, "status") end
  return nil
end

-- Internal
local function _retry(self, what)
  _log(self, "warning: " .. what .. ", retrying later", "warn")
  _finish(self, self.cfg.retry_seconds)
end

-- Public API (stable)
-- Odpoved na request (ok = promise uspel, payload = result alebo text chyby). Stary id sa ignoruje.
function Relay:onResponse(id, ok, payload)
  local inf = self.inflight
  if inf == nil or inf.id ~= id then return end
  self.inflight = nil
  local kind = inf.kind
  local good = ok and type(payload) == "table"
  if kind == "status" then
    if good and payload.ok == true and payload.host_state == "running" and type(payload.uid) == "string" then
      self.info = { uid = payload.uid, day = payload.day }
      self.next_kind = "hello"
    elseif good and payload.ok == true then
      _finish(self, self.cfg.retry_seconds)  -- universe host caka na migraciu / zlyhal: nic na doruceni
      if not self.warned.status then
        self.warned.status = true
        _log(self, "universe host is " .. tostring(payload.host_state) .. ", deliveries wait", "info")
      end
    else
      _retry(self, "universe status failed (" .. tostring(good and payload.reason or payload) .. ")")
    end
  elseif kind == "hello" then
    if not ok then  -- na svete nie je terminal
      _finish(self, self.cfg.hello_interval_seconds)
      if not self.warned.noagent then
        self.warned.noagent = true
        _log(self, "no station agent on this world (" .. tostring(payload) .. ")", "info")
      end
    elseif good then
      self.carry.hello = payload
      self.next_kind = "relayHello"
    else
      _retry(self, "bad hello reply")
    end
  elseif kind == "relayHello" then
    if good and payload.ok == true then
      local hello = self.carry.hello
      if self.env.on_station ~= nil and hello ~= nil and type(hello.station_id) == "string" then
        local ok_cb, err = pcall(self.env.on_station, hello.station_id, self.info.day, self.world_key)
        if not ok_cb then _log(self, "warning: station callback failed: " .. tostring(err), "warn") end
      end
      if payload.deliver == true and type(payload.args) == "table" then
        self.carry.deliver_args = payload.args
        self.carry.station_id = payload.args.delivery and payload.args.delivery.station_id
        self.carry.delivery_id = payload.args.delivery and payload.args.delivery.delivery_id
        self.next_kind = "deliver"
      else
        _finish(self, self.cfg.hello_interval_seconds)
      end
    elseif good and payload.reason == "busy" then
      _finish(self, self.cfg.retry_seconds)  -- server prave pocita ekonomicky den; nic sa nestalo
    else
      _retry(self, "relayHello failed (" .. tostring(good and payload.reason or payload) .. ")")
    end
  elseif kind == "deliver" then
    if not ok then _retry(self, "deliver to agent failed (" .. tostring(payload) .. ")"); return end
    -- aj odmietnutie agenta ide na server (oznaci stanicu ako blokovanu, zaloguje P0)
    self.carry.deliver_reply = payload
    self.next_kind = "commit"
  else  -- commit
    if good and payload.ok == true then
      _finish(self, self.cfg.hello_interval_seconds)
    else
      _retry(self, "relayCommit failed (" .. tostring(good and payload.reason or payload) .. ")")
    end
  end
end

-- Public API (stable)
function Relay:inflightId()
  return self.inflight and self.inflight.id or nil
end

_G["sb2_agent_relay"] = sb2_agent_relay
return sb2_agent_relay
