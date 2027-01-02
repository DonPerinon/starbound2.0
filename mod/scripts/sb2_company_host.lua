-- mod/scripts/sb2_company_host.lua
-- Serverovy stavovy obal firmy (docs/trading-company.md): drzi stav, obsluhuje spravy sb2.universe.company*,
-- zapisuje knihu a udalosti `company.*`. Ziadne engine API (vsetko injectovane).
-- Atomickost: zostatky, dedupe ring a otvoreny segment knihy su JEDEN kluc; zapecateny segment sa zapise pred
-- stavom, mazanie az po nom. Ked zapis zlyha, zmena sa v pamati vrati a odpoved je `save_failed`.
-- Fail-closed: neznamy / poskodeny stav = firma vypnuta (subor sa neprepise); nesuhlas knihy a zostatkov =
-- iba citanie.
-- Autor operacie: ak engine da handleru id klienta (fork F41), berie sa zo spojenia; inak plati trust-based
-- fallback: uuid z payloadu, ktore musi patrit pripojenemu klientovi.
-- Odlozeny zapis dna (docs/trading-company.md 5.6): v Host:batch sa credit/debit/tithe iba zauctuju v pamati,
-- Host:commit ich zapise jednym zapisom; commit musi prebehnut pred ulozenim stavu, ktory na riadky odkazuje.
-- Used by: sb2_universe_host (make_company), sb2_economy_day (batch/commit), Player Power (credit/debit/getState), testy
-- Performance: raz za spravu / den; zapis iba pri zmene; credit/debit bez kopie celeho stavu (lacna zaloha)
-- Lua 5.1 striktne.
--
-- STABLE API:
--   host:getState() -> state | nil            (iba citat; pre sb2_company.exists/name/members/isMember)
--   host:booked(kind, ref) -> px | nil        (uz zauctovana suma so znamienkom pod tymto klucom)
--   host:credit(amount_px, kind, ref, note [, actor]) -> ok, err, info
--   host:debit(amount_px, kind, ref, note [, actor]) -> ok, err, info
--     amount_px kladne cele cislo, fond (`pool`); kind [a-z0-9_] <= 32 = typ riadku knihy; ref <= 96 znakov.
--     Idempotentne podla (kind, ref): opakovanie vrati true, nil, "duplicate" a nic nezauctuje; ina suma pod tym
--     istym klucom = false, "ref_conflict". Odmietnutie: false, kod ("insufficient", "no_company", "disabled",
--     "readonly", "bad_request", "balance_cap", "save_failed"), citatelny popis. UI text = "company.error.<kod>".
--   host:batch(fn, ...) -> vysledky fn        (zapisy credit/debit/tithe vo fn sa odlozia, viz vyssie)
--   host:commit() -> true | false, chyba       (zapise odlozene riadky; hlavne vlakno, nie v coroutine)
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
local sb2_company = sb2_load("sb2_company")
local sb2_company_ledger = sb2_load("sb2_company_ledger")

local unpack = unpack or table.unpack -- Lua 5.1 global vs 5.2+ table.unpack
local function _pack(...) return { n = select("#", ...), ... } end

local sb2_company_host = {}
local Host = {}
Host.__index = Host

sb2_company_host.ERR_UNAVAILABLE = "company.error.disabled"

-- sprava -> operacia modulu; `true` = zapisova (rate limit)
local OPS = { companyCreate = "create", companyInvite = "invite", companyJoin = "join", companyDecline = "decline",
  companyLeave = "leave", companyKick = "kick", companyWake = "wake", companyClaimFounder = "claimFounder",
  companySettings = "settings", companyDissolve = "dissolve", companyDeposit = "deposit",
  companyWithdraw = "withdraw", companyTransfer = "transfer", companyAdjust = "adjust" }

local function _log(self, msg, level) self.env.log("[SB2_COMPANY] " .. msg, level or "info") end

-- Public API (stable)
-- env = { inner = mod storage backend, cfg = sb2_company config, log(msg, level),
--         day = fn() -> ekonomicky den, clock = fn() -> sekundy hrania,
--         universe = fn() -> id vesmiru (volitelne; klient bez zhody nic nevrati), get_log = fn() -> sb2_event_log|nil, connected = fn() -> {{id, uuid, name}}|nil,
--         is_admin_uuid = fn(uuids) -> bool }
function sb2_company_host.new(env)
  sb2_util.require(type(env) == "table" and type(env.inner) == "table" and type(env.inner.load) == "function"
    and type(env.inner.save) == "function", "company host: env.inner needs load/save")
  for _, name in ipairs({ "log", "day", "clock" }) do
    sb2_util.require(type(env[name]) == "function", "company host: env." .. name .. " must be a function")
  end
  sb2_company.validateConfig(env.cfg)
  return setmetatable({ env = env, cfg = env.cfg, state = nil, disabled = nil, readonly = nil, rate = {},
    events_day = { day = -1, count = 0 }, batching = nil, pending = nil, pending_events = {} }, Host)
end

-- Public API (stable): true / false (vypnuta, ulozeny stav sa neprepise)
function Host:init()
  if not self.cfg.enabled then
    self.disabled = "disabled in config"
    _log(self, "disabled in sb2_company.config")
    return false
  end
  local ok, res = pcall(function()
    local raw = self.env.inner.load(sb2_company.KEY)
    if raw == nil then return sb2_company.newState() end
    sb2_company.validateState(raw)
    return raw
  end)
  if not ok then
    self.disabled = tostring(res)
    _log(self, "P1 trading company disabled this session, '" .. sb2_company.KEY .. "' is left untouched: "
      .. tostring(res), "error")
    return false
  end
  self.state = res
  local sound, why = sb2_company_ledger.verify(res.ledger, res.balances)
  if not sound then
    self.readonly = why
    _log(self, "P1 ledger does not match the balances, the treasury is read only: " .. why, "error")
  end
  _log(self, sb2_company.exists(res) and ("running, company '" .. res.company.name .. "', pool "
    .. string.format("%.0f", res.balances.pool or 0) .. " px") or "running, no company yet")
  return true
end

function Host:isEnabled() return self.state ~= nil and self.disabled == nil end
function Host:getState() return self:isEnabled() and self.state or nil end

-- Internal: ulozi stav (segment pred stavom, mazanie po nom); chyba = error. no_flush = zapis dna (flush
-- spravi universe host po ulozeni dna).
local function _persist(self, force, no_flush)
  local inner, st = self.env.inner, self.state
  local seg = sb2_company_ledger.seal(st.ledger, self.cfg.ledger)
  local deletes = {}
  if seg ~= nil then
    inner.save(seg.key, seg.value)
    self.fold_blocked = nil
  elseif #st.ledger.sealed > self.cfg.ledger.hot_segments and not self.fold_blocked then
    -- uzavierka az v dalsom zapise po zapecateni: jeden zapis cita / odtlaca najviac jeden segment (rozpocet rezu);
    -- poskodeny segment sa znova skusi az po dalsom zapecateni (ako predtym)
    local why
    deletes, why = sb2_company_ledger.fold(st.ledger, self.cfg.ledger, inner.load)
    if why ~= nil then
      self.fold_blocked = true
      _log(self, "error: old ledger rows cannot be summarised, kept as they are: " .. why, "error")
    end
  end
  -- orezanie dennika: velkost sa pocita raz, odobraty zaznam odpocita svoju cast (zaznam + ciarka)
  if #st.journal > 20 then
    local size, cap = sb2_storage.estimateJsonSize(st), self.cfg.company.state_max_bytes
    while #st.journal > 20 and size > cap do
      size = size - sb2_storage.estimateJsonSize(table.remove(st.journal, 1)) - 1
    end
  end
  inner.save(sb2_company.KEY, st)
  for i = 1, #deletes do
    if inner.delete then pcall(inner.delete, deletes[i]) end
  end
  self.pending = nil  -- ulozeny je cely stav v pamati, aj odlozene riadky dna
  if not no_flush then sb2_storage.flush(inner, force) end
end

-- Internal: udalosti do dennika (strop za den; velke vybery a opravy vzdy)
local function _emit(self, events, day)
  local L = self.env.get_log and self.env.get_log() or nil
  if events == nil or L == nil or not L:isEnabled() then return end
  if self.events_day.day ~= day then self.events_day = { day = day, count = 0 } end
  for i = 1, #events do
    local e = events[i]
    local always = e.t == "company.withdraw_large" or e.t == "company.adjust"
    if always or self.events_day.count < self.cfg.max_company_events_per_day then
      self.events_day.count = self.events_day.count + 1
      local sub = { "co" }
      if e.p.player ~= nil then sub[2] = "pl:" .. sb2_util.truncateUtf8(e.p.player, 60) end
      local ok, err = pcall(L.append, L, { t = e.t, d = day, p = e.p, sub = sub })
      if not ok then _log(self, "error: event log write failed: " .. tostring(err), "error") end
    end
  end
end

-- Internal: udalosti odlozenych riadkov dna (az po ich zapise)
local function _flushEvents(self)
  local q = self.pending_events
  if q[1] == nil then return end
  self.pending_events = {}
  for i = 1, #q do _emit(self, q[i].events, q[i].day) end
end

-- Internal: lacna zaloha pre sb2_company.hostPost a .tithe. Tie iba pridavaju: zostatky (hodnoty), riadok do
-- ledger.open (+ next_n), zaznam do ringov host_refs / tithes (orezanie zo zaciatku), alert; _persist orezava
-- journal. Existujuce riadky ani zaznamy ringov sa na mieste nemenia, staci plytka kopia tychto tabuliek.
-- Zapecatenie segmentu (meni sealed, tips, closings na mieste) sa kryje plnou kopiou, viz _transaction.
local POST_TABLES = { "balances", "host_refs", "tithes", "journal" }

local function _shallow(t)
  local o = {}
  for k, v in pairs(t) do o[k] = v end
  return o
end

-- Internal: obsah tabulky `t` nahradi kopiou (na mieste: ine moduly drzia odkaz na tabulky stavu)
local function _refill(t, copy)
  for k in pairs(t) do t[k] = nil end
  for k, v in pairs(copy) do t[k] = v end
end

local function _postBackup(st)
  local b = { top = _shallow(st), ledger = _shallow(st.ledger), open = _shallow(st.ledger.open) }
  for i = 1, #POST_TABLES do b[POST_TABLES[i]] = _shallow(st[POST_TABLES[i]]) end
  return b
end

local function _postRestore(st, b)
  for i = 1, #POST_TABLES do _refill(b.top[POST_TABLES[i]], b[POST_TABLES[i]]) end
  _refill(b.ledger.open, b.open)
  _refill(b.top.ledger, b.ledger)
  _refill(st, b.top)
end

-- Internal
-- Zmena stavu ako transakcia: fn(env) -> vysledok, changed. Pri chybe zapisu sa stav v pamati vrati.
-- light = fn je sb2_company.hostPost / .tithe (lacna zaloha, viz _postBackup). Pocas self.batching (denny krok,
-- Host:batch) sa light zmena iba zapamata (self.pending) a zapise ju Host:commit jednym zapisom.
local function _transaction(self, force, fn, light)
  local st = self.state
  local deferred = light and self.batching
  -- plna kopia, ked _persist moze zapecatit segment alebo zlozit uzavierku (menia sealed / closings na mieste)
  local L, lcfg = st.ledger, self.cfg.ledger
  local full = not light or (not deferred and (#L.open + 1 >= lcfg.segment
    or (#L.sealed > lcfg.hot_segments and not self.fold_blocked)))
  local backup = full and sb2_util.deepCopy(st) or _postBackup(st)
  local env = { day = self.env.day(), clock = self.env.clock(), load = self.env.inner.load }
  local ok, res, changed = pcall(fn, env)
  if ok and changed and not deferred then ok, res = pcall(function() _persist(self, force); return res end) end
  if not ok then
    if full then self.state = backup else _postRestore(st, backup) end
    _log(self, "error: change rolled back: " .. tostring(res), "error")
    return nil, tostring(res)
  end
  if changed and deferred then
    self.pending = true
    if env.events ~= nil then self.pending_events[#self.pending_events + 1] = { events = env.events, day = env.day } end
  elseif changed then
    _flushEvents(self)
    _emit(self, env.events, env.day)
  end
  return res
end

local function _hostPost(self, sign, amount, kind, ref, note, actor)
  if not self:isEnabled() then return false, "disabled", "trading company is disabled: " .. tostring(self.disabled) end
  if self.readonly ~= nil then return false, "readonly", "treasury is read only: " .. self.readonly end
  local r, err = _transaction(self, false, function(env)
    local r = sb2_company.hostPost(self.state, self.cfg, sign,
      { amount = amount, kind = kind, ref = ref, note = note, actor = actor }, env)
    return r, r.ok and not r.duplicate
  end, true)
  if r == nil then return false, "save_failed", err end
  if r.ok then
    if r.duplicate then return true, nil, "duplicate" end
    return true
  end
  local detail = r.reason
  if r.reason == "insufficient" then
    detail = string.format("the pool holds %.0f px, %.0f px are needed", r.bal, amount)
  end
  _log(self, (sign > 0 and "credit" or "debit") .. " " .. tostring(kind) .. " " .. tostring(ref) .. " refused: " .. detail, "warn")
  return false, r.reason, detail
end

-- Public API (stable), viz hlavicka
function Host:credit(amount_px, kind, ref, note, actor) return _hostPost(self, 1, amount_px, kind, ref, note, actor) end
function Host:debit(amount_px, kind, ref, note, actor) return _hostPost(self, -1, amount_px, kind, ref, note, actor) end

-- Public API (stable): suma (so znamienkom) uz zauctovana pod (kind, ref) v dedupe ringu, inak nil
function Host:booked(kind, ref)
  local st = self:getState()
  if st == nil then return nil end
  local key = tostring(kind) .. "|" .. tostring(ref)
  for i = #st.host_refs, 1, -1 do
    if st.host_refs[i].id == key then return st.host_refs[i].px end
  end
  return nil
end

-- Public API (stable)
-- Desiatok zo zmluvy: args = contractDeliver args, reply = odpoved zmluv. Vrati px zadrzane pre firmu.
-- Volat PRED zapisom stavu zmluv (pad medzi zapismi potom desiatok nezauctuje dvakrat ani nestrati).
function Host:tithe(args, reply)
  if not self:isEnabled() or self.readonly ~= nil then return 0 end
  local p = type(args) == "table" and type(args.player) == "table" and args.player or nil
  if p == nil or type(p.uuid) ~= "string" then return 0 end
  local r = _transaction(self, false, function(env)
    local before = self.state.ledger.next_n
    local px = sb2_company.tithe(self.state, self.cfg, { uuid = p.uuid, name = type(p.name) == "string" and p.name or "?" },
      { claim_id = args.claim_id, contract_id = args.contract_id, payout = reply.payout, fresh = reply.result == "accepted" }, env)
    return px, self.state.ledger.next_n ~= before
  end, true)
  return r or 0
end

-- Public API (stable): tithe podiel pre kartu zmluvy (0 ak hrac neplati)
function Host:titheRate(uuid)
  local st = self:getState()
  if st == nil or self.readonly ~= nil or not sb2_company.isMember(st, uuid) or st.company.status ~= "active" then return 0 end
  return st.company.settings.tithe_pct or 0
end

-- Public API (stable)
-- Zapisy dna jednym zapisom: fn(...) bezi s odlozenym zapisom credit/debit/tithe (stav v pamati hned, zapis
-- az Host:commit). Vracia presne to, co fn; chyba fn sa propaguje (uz zauctovane riadky ostavaju odlozene).
-- Pravidlo (docs/trading-company.md 5.6): commit PRED ulozenim stavu, ktory na tieto riadky odkazuje.
function Host:batch(fn, ...)
  local outer = self.batching
  self.batching = true
  local res = _pack(pcall(fn, ...))
  self.batching = outer
  if not res[1] then error(res[2], 0) end
  return unpack(res, 2, res.n)
end

-- Public API (stable)
-- Zapise odlozene riadky (Host:batch). true = nic necaka; false, chyba = zapis zlyhal, stav ostava v pamati
-- a zapise ho dalsi commit alebo dalsia zmena firmy (zostatky a kniha v pamati sedia). Iba hlavne vlakno.
function Host:commit()
  if not self.pending or not self:isEnabled() then return true end
  local ok, err = pcall(_persist, self, false, true)
  if not ok then
    _log(self, "P1 error: company state of the day could not be saved, kept in memory and retried: " .. tostring(err), "error")
    return false, tostring(err)
  end
  _flushEvents(self)
  return true
end

-- Public API (stable): denny krok; volat lubovolne casto, pracuje iba pri novom dni
function Host:tick(day)
  if not self:isEnabled() or self.readonly ~= nil or self.state.last_day == day then return end
  _transaction(self, false, function(env)
    local had = self.state.company ~= nil
    local changed = sb2_company.daily(self.state, self.cfg, env)
    return true, changed or had
  end)
end

local function _connected(self)
  if self.env.connected == nil then return nil end
  local ok, list = pcall(self.env.connected)
  if ok and type(list) == "table" then return list end
  _log(self, "warning: connected player list failed: " .. tostring(list), "warn")
  return nil
end

-- Internal: kto posiela spravu -> actor | nil, dovod
local function _actor(self, args, caller_id, connected)
  local p = type(args.player) == "table" and args.player or {}
  local uuid, name = p.uuid, p.name
  if type(caller_id) == "number" and connected ~= nil then  -- fork F41: overeny odosielatel
    uuid = nil
    for i = 1, #connected do
      if connected[i].id == caller_id then uuid, name = connected[i].uuid, connected[i].name or name end
    end
    if uuid == nil then return nil, "bad_sender" end
  elseif connected ~= nil then
    local found = false
    for i = 1, #connected do
      if connected[i].uuid == uuid then found = true end
    end
    if not found then return nil, "bad_sender" end
  end
  if type(uuid) ~= "string" or not uuid:match("^[%w%-_]+$") or #uuid > 64 then return nil, "no_uuid" end
  name = type(name) == "string" and name:gsub("%^[^;]*;", ""):gsub("%c", "") or ""
  if name == "" then name = "?" end
  return { uuid = uuid, name = sb2_util.truncateUtf8(name, 48) }
end

local function _rateLimited(self, uuid)
  local now = os.time()
  local r = self.rate[uuid]
  if r == nil or now - r.from >= 60 then r = { from = now, n = 0 }; self.rate[uuid] = r end
  r.n = r.n + 1
  return r.n > self.cfg.treasury.ops_per_minute
end

local function _status(self, actor, connected)
  _transaction(self, false, function(env)
    return true, self.readonly == nil and sb2_company.seen(self.state, actor, env)
  end)
  local env = { day = self.env.day(), clock = self.env.clock() }
  local out = sb2_company.view(self.state, self.cfg, actor, env)
  out.readonly = self.readonly ~= nil
  out.ledger_n = self.state.ledger.next_n  -- klient si ho zapise do outboxu (dedupe po orezani ringu)
  local role = out.me.role
  if (role == "founder" or role == "member") and connected ~= nil then
    out.players = {}
    for i = 1, #connected do
      local p = connected[i]
      if not sb2_company.isMember(self.state, p.uuid) then out.players[#out.players + 1] = { uuid = p.uuid, name = p.name } end
    end
  end
  return out
end

-- Public API (stable): name = posledna cast nazvu spravy ("companyDeposit"), args = payload, caller_id podla enginu
function Host:message(name, args, caller_id)
  local uid = nil
  local function fail(reason) return { ok = false, reason = reason, error = "company.error." .. reason, universe = uid } end
  if not self:isEnabled() then return fail("disabled") end
  if type(args) ~= "table" then return fail("bad_request") end
  if self.env.universe ~= nil then uid = self.env.universe() end
  -- penazna operacia vytvorena v inom vesmire: nic sa neuctuje, klient ju drzi (odmietnutie nie je konecne)
  if (name == "companyDeposit" or name == "companyWithdraw") and args.universe ~= nil and args.universe ~= uid then
    return fail(uid ~= nil and "wrong_universe" or "disabled")
  end
  local connected = _connected(self)
  local actor, why = _actor(self, args, caller_id, connected)
  if actor == nil then return fail(why) end
  if name == "companyStatus" then
    local out = _status(self, actor, connected)
    out.universe = uid
    return out
  end
  if name == "companyLedger" then
    if not sb2_company.isMember(self.state, actor.uuid) then return fail("not_member") end
    local r = sb2_company_ledger.query(self.state.ledger, self.env.inner.load,
      { before = tonumber(args.before), limit = args.limit })
    r.ok = true
    return r
  end
  local op, a = OPS[name], {}
  for k, v in pairs(args) do a[k] = v end
  a.admin, a.target_name = nil, nil  -- tieto pole nastavuje iba host
  if name == "companyAdmin" then
    if type(self.env.is_admin_uuid) ~= "function" or not self.env.is_admin_uuid(args.uuids) then
      _log(self, "warning: admin grant refused, sender is not a connected admin client", "warn")
      return fail("not_admin")
    end
    op, a.admin, a.account, a.why = "adjust", true, "pool", "admin test"
  end
  if op == nil then return fail("bad_request") end
  if self.readonly ~= nil then return fail("readonly") end
  if _rateLimited(self, actor.uuid) then return fail("rate_limited") end
  if op == "invite" and connected ~= nil then
    for i = 1, #connected do
      if connected[i].uuid == a.target then a.target_name = connected[i].name end
    end
  end
  local money = op == "deposit" or op == "withdraw"
  local r, err = _transaction(self, money, function(env)
    local before = sb2_company.exists(self.state) and self.state.company.name or nil
    sb2_company.seen(self.state, actor, env)  -- aktivita clena (prevzatie vedenia po founder_absent_days)
    local reply = sb2_company[op](self.state, self.cfg, actor, a, env)
    -- zapis aj pri konecnom odmietnuti vkladu/vyberu: ring musi prezit restart
    local changed = reply.ok == true and reply.result ~= "duplicate"
      or (a.op_id ~= nil and reply.ok ~= true and sb2_company.FINAL_REASONS[reply.reason] == true)
    if reply.ok then
      _log(self, op .. " by " .. actor.name .. (a.amount and (" " .. string.format("%.0f", tonumber(a.amount) or 0) .. " px") or "")
        .. " -> " .. tostring(reply.result or "ok") .. " (" .. tostring(before or self.state.company and self.state.company.name) .. ")")
    end
    return reply, changed
  end)
  if r == nil then return { ok = false, reason = "save_failed", error = "company.error.save_failed", detail = err } end
  if r.ok ~= true then r.error = "company.error." .. tostring(r.reason) end
  r.universe = uid
  return r
end

_G["sb2_company_host"] = sb2_company_host
return sb2_company_host
