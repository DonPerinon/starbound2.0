-- mod/scripts/sb2_company_client.lua
-- Klientska strana vkladu a vyberu (docs/trading-company.md 4.3): outbox v player property pred pohybom pixelov,
-- potvrdenie hostom, opakovanie. Pouziva ju pane Firma aj player skript (zvysok po zatvoreni / restarte).
-- Stavy zaznamu:
--   vklad:  consuming -> sending -> (prijaty: prec) | (konecne odmietnuty: refund -> pixely spat -> prec)
--   vyber:  requested -> (prijaty: approved -> pixely do penazenky -> prec) | (konecne odmietnuty: prec)
-- Zmena zaznamu a pohyb pixelov su vzdy v tom istom volani (ulozia sa do suboru hraca spolu). Pixely sa nikdy
-- nepripisu nad strop penazenky: zaznam pocka. F42 (vynutene ulozenie, env.player.saveToDisk) sa pouzije, ak je:
-- po pohybe pixelov sa subor hraca zapise a zaznam dostane save_wait, takze ziadost odide hostovi az po
-- SAVE_SETTLE_SECONDS (throttle enginu je max 2 s), z ktorehokolvek kontextu (pane aj player skript).
-- Engine API iba cez env.
-- Vesmir: zaznam nesie id vesmiru hosta (`u`) a stav knihy (`n`), v ktorom vznikol. Host ineho vesmiru odpovie
-- `wrong_universe`; konecne odmietnutie sa vykona iba od hosta toho isteho vesmiru. Zaznam bez `u` (schema 1):
-- konecne odmietnutie iba ak host operaciu pozna (`known`), nikdy pri no_company.
-- Used by: sb2_company_pane, sb2_company_player, testy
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
local sb2_company = sb2_load("sb2_company")
local sb2_host_protocol = sb2_load("sb2_host_protocol")

local sb2_company_client = {}
local Client = {}
Client.__index = Client

sb2_company_client.PROPERTY = "sb2_company_player"
sb2_company_client.SCHEMA_VERSION = 2  -- 2: zaznamy maju u (vesmir) a n; verzia 1 necha property tak pre stary kod
local IDLE_SECONDS = 5
-- F42: engine zapise subor hraca najneskor ~2 s po player.saveToDisk() (throttle); posielame az potom
sb2_company_client.SAVE_SETTLE_SECONDS = 2.5

function sb2_company_client.new(env)
  sb2_util.require(type(env) == "table" and type(env.player) == "table" and type(env.send) == "function"
    and type(env.cfg) == "table" and type(env.make_id) == "function" and type(env.log) == "function",
    "company client: env needs player, send, cfg, make_id, log")
  return setmetatable({ env = env, now = 0, next_check = 0, inflight = nil, due = {}, disabled = false }, Client)
end

local function _log(self, msg, level) self.env.log("[SB2_COMPANY] " .. msg, level or "info") end

-- Public API (stable): necitatelna property = operacie s pixelmi sa vypnu, property sa neprepise
function Client:load()
  if self.disabled then return nil end
  local raw = self.env.player.getProperty(sb2_company_client.PROPERTY)
  local version = sb2_company_client.SCHEMA_VERSION
  if raw == nil then return { schema_version = version, outbox = {}, seen_alert_seq = 0 } end
  if type(raw) ~= "table" or (raw.schema_version ~= 1 and raw.schema_version ~= version)
      or (raw.outbox ~= nil and type(raw.outbox) ~= "table") then
    self.disabled = true
    _log(self, "property '" .. sb2_company_client.PROPERTY .. "' is not readable, it is left untouched and money "
      .. "operations are off this session", "error")
    return nil
  end
  raw.outbox = raw.outbox or {}
  if raw.schema_version == 1 then  -- zaznamy bez `u` sa beru ako legacy, obsah sa nemeni
    raw.schema_version = version
    self.env.player.setProperty(sb2_company_client.PROPERTY, raw)
    _log(self, "outbox migrated to schema " .. version .. ", " .. #raw.outbox .. " older record(s) kept")
  end
  return raw
end

local function _save(self, st) self.env.player.setProperty(sb2_company_client.PROPERTY, st) end

local function _index(st, op_id)
  for i = 1, #st.outbox do
    if st.outbox[i].op_id == op_id then return i end
  end
  return nil
end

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

-- Internal: zaznam ulozeny s save_wait sa posle az po ulozeni suboru hraca (oba konteksty cakaju od prveho videnia)
local function _settle(self, op_id)
  self.due[op_id] = self.now + sb2_company_client.SAVE_SETTLE_SECONDS
  self.next_check = math.min(self.next_check, self.due[op_id])
end

-- Public API (stable): pocet nevybavenych operacii
function Client:pendingCount()
  local st = self:load()
  return st and #st.outbox or 0
end

-- Internal: zaznamy, ktore sa tykaju tohto vesmiru (cudzie cakaju a nezaberaju limity)
local function _here(e, universe) return e.u == nil or e.u == universe end

local function _start(self, amount, account, host)
  local st = self:load()
  if st == nil then return nil, "client_disabled" end
  if type(host) ~= "table" or type(host.universe) ~= "string" then return nil, "unavailable" end
  local open = 0
  for i = 1, #st.outbox do
    if _here(st.outbox[i], host.universe) then open = open + 1 end
  end
  if open >= self.env.cfg.treasury.outbox_max then return nil, "outbox_full" end
  if type(amount) ~= "number" or amount ~= math.floor(amount) or amount < 1 or amount > self.env.cfg.treasury.op_max_px
      or (account ~= "pool" and account ~= "mine") then
    return nil, "bad_amount"
  end
  return st
end

-- Public API (stable): who = { uuid, name }, host = posledna odpoved companyStatus ({ universe, ledger_n }).
-- true | false, kod pre "company.error.<kod>"
function Client:deposit(account, amount, who, host)
  local st, why = _start(self, amount, account, host)
  if st == nil then return false, why end
  if (self.env.player.currency("money") or 0) < amount then return false, "no_pixels" end
  local op_id = self.env.make_id(who.uuid)
  st.outbox[#st.outbox + 1] = { op_id = op_id, kind = "deposit", account = account, amount = amount, who = who,
    state = "consuming", tries = 0, u = host.universe, n = host.ledger_n }
  _save(self, st)
  if not self.env.player.consumeCurrency("money", amount) then
    table.remove(st.outbox, _index(st, op_id))
    _save(self, st)
    return false, "no_pixels"
  end
  local e = st.outbox[_index(st, op_id)]
  e.state = "sending"
  e.save_wait = type(self.env.player.saveToDisk) == "function" or nil
  _save(self, st)
  self.next_check = self.now
  if e.save_wait and _flushPlayer(self) then _settle(self, op_id) end
  return true
end

function Client:withdraw(account, amount, who, host)
  local st, why = _start(self, amount, account, host)
  if st == nil then return false, why end
  local max = self.env.cfg.treasury.wallet_max_px
  local incoming = 0
  for i = 1, #st.outbox do
    if st.outbox[i].kind == "withdraw" and _here(st.outbox[i], host.universe) then incoming = incoming + st.outbox[i].amount end
  end
  if (self.env.player.currency("money") or 0) + incoming + amount > max then return false, "wallet_cap" end
  local op_id = self.env.make_id(who.uuid)
  st.outbox[#st.outbox + 1] = { op_id = op_id, kind = "withdraw", account = account,
    amount = amount, who = who, state = "requested", tries = 0, u = host.universe, n = host.ledger_n,
    save_wait = type(self.env.player.saveToDisk) == "function" or nil }
  _save(self, st)
  self.next_check = self.now
  if _flushPlayer(self) then _settle(self, op_id) end
  return true
end

-- Internal: pripise pixely (vyber / vratenie) a zmaze zaznam; nad stropom penazenky zaznam ostane
local function _pay(self, st, i)
  local e = st.outbox[i]
  if (self.env.player.currency("money") or 0) + e.amount > self.env.cfg.treasury.wallet_max_px then
    self.due[e.op_id] = self.now + 60
    return { type = "held", amount = e.amount }
  end
  table.remove(st.outbox, i)
  _save(self, st)  -- zaznam prec a pixely v tom istom volani
  self.env.player.addCurrency("money", e.amount)
  _flushPlayer(self)
  _log(self, e.kind .. " " .. e.op_id .. ": " .. e.amount .. " px paid to the wallet")
  return { type = e.state == "refund" and "refunded" or "withdrawn", amount = e.amount, reason = e.reason }
end

local function _retry(self, st, i, why)
  local e = st.outbox[i]
  e.tries = (e.tries or 0) + 1
  _save(self, st)
  local list = self.env.cfg.treasury.retry_seconds
  local wait = list[math.min(e.tries, #list)]
  self.due[e.op_id] = self.now + wait
  _log(self, e.kind .. " " .. e.op_id .. " not confirmed (" .. tostring(why) .. "), retry in " .. wait .. " s",
    e.tries == 100 and "error" or "warn")
  return { type = "retry", reason = why }
end

local function _onReply(self, item)
  local promise = item.promise
  local reply = promise:succeeded() and promise:result() or nil
  local st = self:load()
  if st == nil then return nil end
  local i = _index(st, item.op_id)
  if i == nil then return nil end  -- uz vybavene inym kontextom
  local e = st.outbox[i]
  if e.state ~= "sending" and e.state ~= "requested" then return nil end
  if type(reply) == "table" and reply.ok == true then
    if e.kind == "deposit" then
      table.remove(st.outbox, i)
      _save(self, st)
      return { type = "deposited", amount = e.amount }
    end
    if reply.amount ~= e.amount then return _retry(self, st, i, "bad reply") end
    e.state = "approved"
    _save(self, st)
    return _pay(self, st, i)
  end
  local reason = type(reply) == "table" and reply.reason or "no reply"
  -- konecne odmietnutie plati iba od hosta, u ktoreho zaznam vznikol; inak by sa pixely zdvojili alebo stratili
  local trusted = false
  if type(reply) == "table" then
    if e.u ~= nil then trusted = reply.universe == e.u
    else trusted = reply.known == true and reason ~= "no_company" end
  end
  if trusted and sb2_company.FINAL_REASONS[reason] then
    if e.kind == "withdraw" then
      table.remove(st.outbox, i)
      _save(self, st)
      return { type = "refused", reason = reason }
    end
    e.state, e.reason = "refund", reason
    _save(self, st)
    return _pay(self, st, i)
  end
  return _retry(self, st, i, reason)
end

-- Public API (stable)
-- Volaj z update(dt). Vrati udalost { type = deposited|withdrawn|refunded|refused|retry|held, amount?, reason? } | nil
function Client:step(dt)
  self.now = self.now + dt
  if self.inflight ~= nil then
    if not self.inflight.promise:finished() then return nil end
    local item = self.inflight
    self.inflight = nil
    self.next_check = self.now
    return _onReply(self, item)
  end
  if self.now < self.next_check then return nil end
  self.next_check = self.now + IDLE_SECONDS
  local st = self:load()
  if st == nil then return nil end
  for i = 1, #st.outbox do
    local e = st.outbox[i]
    if e.save_wait and self.due[e.op_id] == nil and (e.state == "sending" or e.state == "requested") then
      _settle(self, e.op_id)  -- iny kontext zaznam vytvoril: pockaj, kym engine zapise subor hraca
    elseif (self.due[e.op_id] or 0) <= self.now then
      if e.state == "approved" or e.state == "refund" then return _pay(self, st, i) end
      if e.state == "consuming" then  -- prerusene medzi pohybom a zapisom: posle sa s oznacenim v knihe
        e.state, e.uncertain = "sending", true
        _save(self, st)
      end
      local msg = e.kind == "deposit" and sb2_host_protocol.UMSG.companyDeposit or sb2_host_protocol.UMSG.companyWithdraw
      local wallet = math.floor((self.env.player.currency("money") or 0))
      local promise = self.env.send(msg, { v = 1, op_id = e.op_id, account = e.account, amount = e.amount,
        uncertain = e.uncertain or (e.u == nil and e.kind == "deposit") or nil, wallet = wallet, player = e.who,
        universe = e.u, since = e.n, legacy = e.u == nil or nil })
      if promise ~= nil then self.inflight = { promise = promise, op_id = e.op_id } end
      return nil
    else
      self.next_check = math.min(self.next_check, self.due[e.op_id])  -- cakajuci zaznam (F42 / retry) sa nezmeska
    end
  end
  return nil
end

-- Public API (stable): posledne videne oznamenie o velkom vybere
function Client:seenAlert()
  local st = self:load()
  return st and st.seen_alert_seq or 0
end
function Client:markAlert(seq)
  local st = self:load()
  if st == nil or (st.seen_alert_seq or 0) >= seq then return end
  st.seen_alert_seq = seq
  _save(self, st)
end

-- Public API (stable): env nad enginom (pane aj player skript)
function sb2_company_client.engineEnv(cfg)
  local adapter = { getProperty = player.getProperty, setProperty = player.setProperty, currency = player.currency,
    consumeCurrency = player.consumeCurrency, addCurrency = player.addCurrency }
  -- F42: NIE player.save (ten v enginu iba vracia JSON hraca, nic nezapise)
  if type(player.saveToDisk) == "function" then adapter.saveToDisk = player.saveToDisk end
  return { player = adapter, cfg = cfg,
    send = function(name, args)
      if type(universe) ~= "table" or type(universe.sendServerUniverseMessage) ~= "function" then return nil end
      return universe.sendServerUniverseMessage(name, args)
    end,
    make_id = function(uuid) return string.sub(tostring(uuid), 1, 8) .. "_" .. sb.makeUuid() end,
    log = function(msg, level)
      if level == "error" then sb.logError((msg:gsub("%%", "%%%%")))
      elseif level == "warn" then sb.logWarn((msg:gsub("%%", "%%%%")))
      else sb.logInfo((msg:gsub("%%", "%%%%"))) end
    end }
end

_G["sb2_company_client"] = sb2_company_client
return sb2_company_client
