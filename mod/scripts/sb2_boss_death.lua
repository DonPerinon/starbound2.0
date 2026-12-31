-- mod/scripts/sb2_boss_death.lua
-- Zaznam smrti bossov (vsetkych, nie len summonov) do Galaxy Event Logu cez engine hook `entityDeath`
-- (fork F12, docs/bosses.md 12). Dve polovice, obe cisty kod bez engine API (vsetko cez `env`):
--   * world strana: newForwarder(...) -> :onDeath(event) (lacny filter, potom sb2.universe.bossDeath), :update(dt)
--   * universe strana: check(payload), toReport(index, payload) -> report pre sb2_event_emit:onBossReport
-- Dedupe: report_id = "death:<entity unique id>" alebo "death:<world>:<entity id>:<typ>:<cas>"; druhu
-- ochranu dava zoznam reportov v dennik manifeste (sb2_event_log:seenReport, prezije restart).
-- Used by: sb2_world_deaths (world), sb2_universe_host (universe), testy
-- Performance: onDeath pre ne-bossa = jedno hashovanie (<0.01 ms); boss = cold path (raz za zabity boss)
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_boss_registry = sb2_load("sb2_boss_registry")
local sb2_util = sb2_load("sb2_util")

local sb2_boss_death = {}

sb2_boss_death.PAYLOAD_VERSION = 1
sb2_boss_death.MAX_PLAYERS = 4      -- event log: najviac 4 subjekty, jeden je system
sb2_boss_death.MAX_PENDING = 8
local MAX_ID = 96  -- ako sb2_boss_report

-- Internal
local function _str(v, max)
  if type(v) ~= "string" or v == "" then return nil end
  return sb2_util.truncateUtf8(v, max)
end
local function _num(v) return type(v) == "number" and v == v and v > -1e9 and v < 1e9 and v or nil end

-- Public API (stable)
-- Overi payload od world skriptu (prichadza z cudzieho kontextu); true alebo false + dovod. Nehadze.
function sb2_boss_death.check(payload)
  if type(payload) ~= "table" then return false, "payload must be a table" end
  if payload.v ~= sb2_boss_death.PAYLOAD_VERSION then return false, "payload.v must be 1" end
  if type(payload.type_name) ~= "string" or payload.type_name == "" then return false, "type_name must be a string" end
  if type(payload.world_id) ~= "string" or payload.world_id == "" then return false, "world_id must be a string" end
  if payload.unique_id ~= nil and type(payload.unique_id) ~= "string" then return false, "unique_id must be a string" end
  if payload.system ~= nil and (type(payload.system) ~= "table" or #payload.system < 3) then
    return false, "system must be {x, y, z}"
  end
  if payload.players ~= nil and type(payload.players) ~= "table" then return false, "players must be a list" end
  return true
end

-- Public API (stable)
-- Kluc dedupe jednej smrti (max 96 znakov, report_id).
function sb2_boss_death.reportId(payload)
  local key
  if type(payload.unique_id) == "string" and payload.unique_id ~= "" then
    key = "death:" .. payload.unique_id
  else
    key = string.format("death:%s:%s:%s:%d", payload.world_id, tostring(payload.entity_id or "?"), payload.type_name,
      math.floor(tonumber(payload.at) or 0))
  end
  return sb2_util.truncateUtf8(key, MAX_ID)
end

-- Public API (stable)
-- Payload -> { report, system } pre sb2_event_emit:onBossReport (rovnaka cesta ako summon report, takze
-- `boss.defeated` ostava jeden typ). Typ musi byt v registri (universe nedoveruje world skriptu);
-- neznamy typ = nil + dovod. boss = id mena, context = src kategorie, sub = max 4 mena hracov.
function sb2_boss_death.toReport(index, payload)
  local ok, why = sb2_boss_death.check(payload)
  if not ok then return nil, why end
  local e = sb2_boss_registry.lookup(index, payload.type_name)
  if e == nil then return nil, "type_name '" .. payload.type_name .. "' is not in the boss registry" end
  local sub = {}
  local names = payload.players or {}
  for i = 1, #names do
    local n = _str(names[i], 77)
    if n ~= nil and #sub < sb2_boss_death.MAX_PLAYERS then sub[#sub + 1] = "pl:" .. n end
  end
  local count = _num(payload.player_count) or #sub
  local report = { v = 1, report_id = sb2_boss_death.reportId(payload),
    event = { t = "boss.defeated", s = 2,
      p = { boss = e.id, level = math.floor(_num(payload.level) or 0), context = e.src, players = math.floor(count) },
      sub = sub } }
  return { report = report, system = payload.system }
end

local Forwarder = {}
Forwarder.__index = Forwarder

-- Public API (stable)
-- opts = { index (sb2_boss_registry.build), send(name, payload) -> promise|nil, message = UMSG.bossDeath,
--   notifyEncounter(event) (volitelne: smrt entity summon encounteru, povie jeho stagehandu),
--   worldId() -> string|nil, time() -> number|nil, threat() -> number|nil,
--   players() -> { {id, name}, ... } (hraci na svete), nameOf(entity_id) -> string|nil,
--   log(msg, level), retry_seconds = 15, max_attempts = 4 }
function sb2_boss_death.newForwarder(opts)
  assert(type(opts) == "table" and type(opts.index) == "table", "boss death forwarder: index required")
  assert(type(opts.send) == "function" and type(opts.message) == "string", "boss death forwarder: send + message required")
  return setmetatable({ o = opts, pending = {}, t = 0, seen = 0, sent = 0, skipped_encounter = 0, no_world = 0,
    warned_send = false }, Forwarder)
end

-- Internal: bezpecne volanie voliteleneho gettera z `env`
local function _try(f, ...)
  if type(f) ~= "function" then return nil end
  local ok, v = pcall(f, ...)
  if ok then return v end
  return nil
end

-- Internal: hraci na svete, zabijak prvy; max MAX_PLAYERS mien bez duplicit
local function _players(self, event)
  local names, seen = {}, {}
  local function add(n)
    if type(n) == "string" and n ~= "" and not seen[n] and #names < sb2_boss_death.MAX_PLAYERS then
      seen[n] = true
      names[#names + 1] = n
    end
  end
  if event.killerType == "player" and event.killerId ~= nil then add(_try(self.o.nameOf, event.killerId)) end
  local list = _try(self.o.players) or {}
  for i = 1, #list do
    if type(list[i]) == "table" then add(list[i].name) end
  end
  return names, #list
end

-- Public API (stable)
-- Handler hooku `entityDeath(event)`; vrati true ak sa smrt preposlala. Nikdy nehadze (chyba = log).
function Forwarder:onDeath(event)
  if type(event) ~= "table" then return false end
  local e = sb2_boss_registry.lookup(self.o.index, event.typeName, event.entityType)
  if e == nil then return false end  -- lacny filter: vacsina smrti konci tu
  self.seen = self.seen + 1
  if sb2_boss_registry.isEncounterEntity(self.o.index, event.uniqueId) then
    self.skipped_encounter = self.skipped_encounter + 1  -- hlasi ho encounter sam (sb2.universe.bossReport)
    if type(self.o.notifyEncounter) == "function" then
      local ok, err = pcall(self.o.notifyEncounter, event)
      if not ok then self.o.log("[SB2_DEATHS] encounter notification failed: " .. tostring(err), "error") end
    end
    return false
  end
  local ok, err = pcall(function()
    local world_id = _str(event.worldId, 128) or _str(_try(self.o.worldId), 128)
    if world_id == nil then
      self.no_world = self.no_world + 1
      error("boss death of " .. e.type .. " without a world id, not recorded", 0)
    end
    local names, world_players = _players(self, event)
    local pos = type(event.position) == "table" and { _num(event.position[1] or event.position.x),
      _num(event.position[2] or event.position.y) } or nil
    local threat = _try(self.o.threat)
    local payload = { v = sb2_boss_death.PAYLOAD_VERSION, type_name = e.type, category = e.category,
      world_id = world_id, entity_id = _num(event.entityId), unique_id = _str(event.uniqueId, 64),
      killer_uuid = _str(event.killerUniqueId, 64), killer_type = _str(event.killerType, 32),
      position = pos, at = math.floor(_num(_try(self.o.time)) or 0),
      system = sb2_boss_registry.worldSystem(world_id), level = threat and math.floor(threat + 0.5) or 0,
      players = names, player_count = math.max(world_players, #names) }
    self:_enqueue({ payload = payload, attempts = 0, due = 0 })
  end)
  if not ok then self.o.log("[SB2_DEATHS] " .. tostring(err), "error") return false end
  return true
end

-- Internal: jeden pokus o odoslanie; nastavi item.promise, alebo nil (API chyba = jedno varovanie, bez retry)
function Forwarder:_send(item)
  item.attempts = item.attempts + 1
  item.promise = nil
  local ok, promise = pcall(self.o.send, self.o.message, item.payload)
  if not ok then error("sendOwnUniverseMessage failed: " .. tostring(promise), 0) end
  if promise == nil then
    if not self.warned_send then
      self.warned_send = true
      self.o.log("[SB2_DEATHS] universe.sendOwnUniverseMessage is not available, boss deaths are not recorded", "warn")
    end
    return
  end
  self.sent = self.sent + 1
  item.promise = promise
end

-- Internal: prvy pokus a zaradenie do fronty cakajucich odpovedi
function Forwarder:_enqueue(item)
  self:_send(item)
  if item.promise == nil then return end
  if #self.pending >= sb2_boss_death.MAX_PENDING then
    local dropped = table.remove(self.pending, 1)
    self.o.log("[SB2_DEATHS] pending queue full, dropped the oldest death " .. tostring(dropped.payload.type_name), "warn")
  end
  self.pending[#self.pending + 1] = item
end

-- Internal: vyhodnoti hotovu odpoved; vrati true ak je item vybavene (ok alebo vzdane)
function Forwarder:_settle(it)
  local good = _try(it.promise.succeeded, it.promise)
  local reply = good and _try(it.promise.result, it.promise) or nil
  if good and type(reply) == "table" and reply.ok == true then return true end
  local why = good and ("reply " .. tostring(type(reply) == "table" and (reply.error or reply.reason) or reply))
    or ("message failed: " .. tostring(_try(it.promise.error, it.promise)))
  if it.attempts >= (self.o.max_attempts or 4) then
    self.o.log("[SB2_DEATHS] boss death " .. tostring(it.payload.type_name) .. " dropped after " .. it.attempts
      .. " attempts (" .. why .. ")", "error")
    return true
  end
  it.promise, it.due = nil, self.t + (self.o.retry_seconds or 15)
  return false
end

-- Public API (stable)
-- Vyhodnoti odpovede universe hosta (volat z world update, staci niekolko krat za sekundu):
-- zlyhanie alebo ok=false -> retry (dedupe na serveri je idempotentny), po max_attempts hlasny error.
function Forwarder:update(dt)
  self.t = self.t + (dt or 0)
  local keep = {}
  for i = 1, #self.pending do
    local it = self.pending[i]
    local done = false
    if it.promise ~= nil then
      if _try(it.promise.finished, it.promise) == true then done = self:_settle(it) end
    elseif it.due <= self.t then
      local ok, err = pcall(self._send, self, it)
      if not ok then self.o.log("[SB2_DEATHS] " .. tostring(err), "error") end
      done = (not ok) or it.promise == nil
    end
    if not done then keep[#keep + 1] = it end
  end
  self.pending = keep
end

-- Public API (stable)
function Forwarder:stats()
  return { seen = self.seen, sent = self.sent, skipped_encounter = self.skipped_encounter, pending = #self.pending }
end

_G["sb2_boss_death"] = sb2_boss_death
return sb2_boss_death
