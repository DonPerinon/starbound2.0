-- mod/scripts/sb2_contract_client.lua
-- Klientska strana odovzdania zmluvy (docs/delivery-contracts.md 4.3, 9.4): rezervacia -> outbox v player property
-- -> konzumacia itemu -> dorucenie (retry) -> vyplata pixelov presne raz. Pouziva ju ScriptPane terminalu (claim)
-- aj player skript (dorucenie zvysku po zatvoreni panelu / restarte). Engine API iba cez env.
-- F42 (player.saveToDisk, ak je): po konzumacii itemu sa subor hraca zapise a dorucenie (save_wait) odide az po
-- SAVE_SETTLE_SECONDS; po vyplate sa subor zapise znova (docs/trading-company.md 4.6).
-- env = { player = { getProperty, setProperty, consumeItem, giveItem }, send = fn(msg, args) -> promise|nil,
--         cfg = sb2_contract_config, make_id = fn() -> string, log = fn(msg, level) }
-- Used by: sb2_market_pane, sb2_contract_player, testy
-- Performance: step() cita property iba ked je co robit, inak raz za IDLE_SECONDS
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

local sb2_contract_client = {}
local Client = {}
Client.__index = Client

sb2_contract_client.PROPERTY = "sb2_contract_player"
local IDLE_SECONDS = 5
sb2_contract_client.SAVE_SETTLE_SECONDS = 2.5  -- throttle enginu pre saveToDisk je max 2 s
local STUCK_TRIES = 300  -- ~24 h hrania pri poslednom intervale: hlasny error, zaznam ostava

function sb2_contract_client.new(env)
  sb2_util.require(type(env) == "table" and type(env.player) == "table" and type(env.send) == "function"
    and type(env.cfg) == "table" and type(env.make_id) == "function" and type(env.log) == "function",
    "contract client: env needs player, send, cfg, make_id, log")
  return setmetatable({ env = env, now = 0, next_check = 0, inflight = nil, pending = nil, due = {}, disabled = false }, Client)
end

local function _log(self, msg, level) self.env.log("[SB2_CONTRACTS] " .. msg, level or "info") end

-- Internal: nacita property; necitatelna = vypnutie odovzdavania (nikdy sa neprepise)
function Client:load()
  if self.disabled then return nil end
  local raw = self.env.player.getProperty(sb2_contract_client.PROPERTY)
  if raw == nil then return { schema_version = 1, outbox = {} } end
  if type(raw) ~= "table" or raw.schema_version ~= 1 or (raw.outbox ~= nil and type(raw.outbox) ~= "table") then
    self.disabled = true
    _log(self, "property '" .. sb2_contract_client.PROPERTY .. "' is not readable, it is left untouched and hand-in is off this session", "error")
    return nil
  end
  raw.outbox = raw.outbox or {}
  return raw
end

local function _save(self, st) self.env.player.setProperty(sb2_contract_client.PROPERTY, st) end

local function _index(st, claim_id)
  for i = 1, #st.outbox do
    if st.outbox[i].claim_id == claim_id then return i end
  end
  return nil
end

function Client:busy() return self.pending ~= nil end

-- Internal: F42 vynutene ulozenie suboru hraca. true = engine zapis naplanoval (do ~2 s).
local function _flushPlayer(self)
  if type(self.env.player.saveToDisk) ~= "function" then return false end
  local ok, res = pcall(self.env.player.saveToDisk)
  if not ok then
    _log(self, "forced player save failed: " .. tostring(res), "warn")
    return false
  end
  return res == true
end

local function _settle(self, claim_id)
  self.due[claim_id] = self.now + sb2_contract_client.SAVE_SETTLE_SECONDS
  self.next_check = math.min(self.next_check, self.due[claim_id])
end

-- Public API (stable)
-- Zacne odovzdanie: rezervacia u hosta. contract = zaznam zo zoznamu. Vrati true | false + dovod.
function Client:handIn(contract, station_id, count, who)
  if self.pending ~= nil then return false, "busy" end
  local st = self:load()
  if st == nil then return false, "disabled" end
  if #st.outbox >= self.env.cfg.claims.outbox_max then return false, "outbox_full" end
  if type(count) ~= "number" or count < 1 then return false, "no_items" end
  local claim_id = self.env.make_id()
  local promise = self.env.send(sb2_host_protocol.UMSG.contractClaim, { v = 1, contract_id = contract.id,
    station_id = station_id, count = count, claim_id = claim_id, player = who })
  if promise == nil then return false, "unavailable" end
  self.pending = { promise = promise, claim_id = claim_id, contract = contract, who = who }
  return true
end

-- Internal: odpoved na rezervaciu -> outbox, konzumacia, dorucenie. Vrati udalost pre UI.
local function _onClaim(self, p)
  local promise = p.promise
  if not promise:succeeded() then return { type = "refused", reason = "unavailable" } end
  local r = promise:result()
  if type(r) ~= "table" or r.ok ~= true or type(r.granted) ~= "number" then
    return { type = "refused", reason = type(r) == "table" and r.reason or "unavailable" }
  end
  local st = self:load()
  if st == nil then return { type = "refused", reason = "disabled" } end
  -- outbox PRED konzumaciou: pad medzi nimi nesmie stratit dorucenie
  st.outbox[#st.outbox + 1] = { claim_id = p.claim_id, contract_id = p.contract.id, item = p.contract.item,
    granted = r.granted, unit_reward = r.unit_reward, who = p.who, tries = 0 }
  _save(self, st)
  local ok, consumed = pcall(self.env.player.consumeItem, { name = p.contract.item, count = r.granted }, false, false)  -- exactMatch=false
  if not ok or not consumed then
    table.remove(st.outbox, _index(st, p.claim_id))
    _save(self, st)
    self.env.send(sb2_host_protocol.UMSG.contractRelease, { v = 1, claim_id = p.claim_id })
    return { type = "refused", reason = "no_items" }
  end
  self.next_check = self.now
  if type(self.env.player.saveToDisk) == "function" then
    local i = _index(st, p.claim_id)
    st.outbox[i].save_wait = true
    _save(self, st)
    if _flushPlayer(self) then _settle(self, p.claim_id) end
  end
  return { type = "consumed", count = r.granted }
end

local function _onDeliver(self, item)
  local promise = item.promise
  local reply = promise:succeeded() and promise:result() or nil
  local st = self:load()
  if st == nil then return nil end
  local i = _index(st, item.claim_id)
  if i == nil then return nil end  -- uz vybavene inym kontextom: ziadna druha vyplata
  local entry = st.outbox[i]
  if type(reply) == "table" and reply.ok == true and type(reply.payout) == "number" then
    table.remove(st.outbox, i)
    _save(self, st)  -- najprv zaznam prec, potom peniaze (rovnaky update)
    if reply.payout >= 1 then self.env.player.giveItem({ name = "money", count = math.floor(reply.payout) }) end
    _flushPlayer(self)
    _log(self, "delivery " .. item.claim_id .. " paid " .. reply.payout .. " px (" .. tostring(reply.result) .. ")")
    return { type = "paid", payout = reply.payout, remaining = reply.remaining, company_part = reply.company_part }
  end
  entry.tries = (entry.tries or 0) + 1
  _save(self, st)
  local retry = self.env.cfg.claims.retry_seconds
  local wait = retry[math.min(entry.tries, #retry)]
  self.due[item.claim_id] = self.now + wait
  local why = type(reply) == "table" and (reply.error or reply.reason) or "no reply"
  _log(self, "delivery " .. item.claim_id .. " not confirmed (" .. tostring(why) .. "), retry in " .. wait .. " s",
    entry.tries == STUCK_TRIES and "error" or "warn")
  return { type = "retry" }
end

-- Public API (stable)
-- Volaj z update(dt). Vrati udalost { type = refused|consumed|paid|retry, ... } alebo nil.
function Client:step(dt)
  self.now = self.now + dt
  if self.pending ~= nil and self.pending.promise:finished() then
    local p = self.pending
    self.pending = nil
    return _onClaim(self, p)
  end
  if self.inflight ~= nil then
    if not self.inflight.promise:finished() then return nil end
    local item = self.inflight
    self.inflight = nil
    self.next_check = self.now
    return _onDeliver(self, item)
  end
  if self.now < self.next_check then return nil end
  self.next_check = self.now + IDLE_SECONDS
  local st = self:load()
  if st == nil then return nil end
  for i = 1, #st.outbox do
    local e = st.outbox[i]
    if e.save_wait and self.due[e.claim_id] == nil then
      _settle(self, e.claim_id)  -- iny kontext zaznam vytvoril: pockaj, kym engine zapise subor hraca
    elseif (self.due[e.claim_id] or 0) <= self.now then
      local who = e.who or { name = "?", uuid = "?" }
      local promise = self.env.send(sb2_host_protocol.UMSG.contractDeliver, { v = 1, claim_id = e.claim_id,
        report_id = tostring(who.uuid) .. ":" .. e.claim_id, contract_id = e.contract_id, count = e.granted,
        unit_reward = e.unit_reward, player = who })
      if promise ~= nil then self.inflight = { promise = promise, claim_id = e.claim_id } end
      return nil
    else
      self.next_check = math.min(self.next_check, self.due[e.claim_id])  -- cakajuci zaznam (F42 / retry) sa nezmeska
    end
  end
  return nil
end

-- Public API (stable): env nad enginom (pane aj player skript)
function sb2_contract_client.engineEnv(cfg)
  return { player = player, cfg = cfg,
    send = function(name, args)
      if type(universe) ~= "table" or type(universe.sendServerUniverseMessage) ~= "function" then return nil end
      return universe.sendServerUniverseMessage(name, args)
    end,
    make_id = function() return "c_" .. sb.makeUuid() end,
    log = function(msg, level)
      if level == "error" then sb.logError((msg:gsub("%%", "%%%%")))
      elseif level == "warn" then sb.logWarn((msg:gsub("%%", "%%%%")))
      else sb.logInfo((msg:gsub("%%", "%%%%"))) end
    end }
end

_G["sb2_contract_client"] = sb2_contract_client
return sb2_contract_client
