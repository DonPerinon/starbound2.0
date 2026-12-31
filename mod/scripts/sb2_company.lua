-- mod/scripts/sb2_company.lua
-- Obchodna firma co-op skupiny (docs/trading-company.md, faza C1 bez skladov): stav, clenstvo, pokladnica,
-- desiatok. Cisty modul, ziadne engine API; zapis a spravy riesi sb2_company_host.
-- Used by: sb2_company_host, sb2_company_client/view, sb2_universe_host (cez host), buduci Player Power, testy
-- Performance: cold path (akcia hraca, raz za den)
-- Lua 5.1 striktne.
--
-- STABLE API pre ine moduly (`state` = tabulka zo sb2_company_host:getState(), iba citat):
--   sb2_company.exists(state) -> bool          firma je zalozena (aj spiaca)
--   sb2_company.id(state) -> "@co"             konstanta (aj sb2_company.ID), kluc v tabulke vplyvu
--   sb2_company.realId(state) -> "co_<n>"|nil  identita konkretnej firmy (po zruseni a zalozeni ina)
--   sb2_company.name(state) -> string|nil
--   sb2_company.members(state) -> { uuid, ... } zoradene podla uuid; prazdny zoznam bez firmy
--   sb2_company.isMember(state, uuid) -> bool
-- Peniaze z inych host modulov: sb2_company_host:credit / :debit (viz tam).
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_util = sb2_load("sb2_util")
local sb2_config = sb2_load("sb2_config")
local sb2_company_ledger = sb2_load("sb2_company_ledger")

local sb2_company = {}

sb2_company.SCHEMA_VERSION = 1
sb2_company.KEY = "sb2_company_state"
sb2_company.CONFIG_PATH = "/configs/sb2_company.config"
sb2_company.ID = "@co"

-- Odmietnutia, po ktorych sa uz nic nezmeni: klient smie vratit pixely / zahodit ziadost. Ulozia sa do ringu,
-- takze opakovanie tej istej operacie dostane vzdy rovnaku odpoved.
sb2_company.FINAL_REASONS = { bad_request = true, not_member = true, no_company = true, dormant = true,
  balance_cap = true, insufficient = true, daily_limit = true, wallet_cap = true }

local function _int(v) return type(v) == "number" and v == v and v == math.floor(v) and v > -1e14 and v < 1e14 end

-- ---------------------------------------------------------------------------------------------
-- Config a stav
-- ---------------------------------------------------------------------------------------------

local function _num(section, cfg, name, min, max, int)
  local v = type(cfg) == "table" and cfg[name] or nil
  sb2_util.require(type(v) == "number" and v >= min and v <= max and (not int or v == math.floor(v)),
    "company config: " .. section .. "." .. name .. " must be " .. (int and "an integer" or "a number")
    .. " in " .. min .. ".." .. max)
end

-- Public API (stable): chyba pomenuje pole
function sb2_company.validateConfig(cfg)
  sb2_util.require(type(cfg) == "table" and cfg.schema_version == 1, "company config: schema_version must be 1")
  sb2_util.require(type(cfg.enabled) == "boolean", "company config: enabled must be a boolean")
  local c, t, l = cfg.company, cfg.treasury, cfg.ledger
  _num("company", c, "name_min", 1, 32, true)
  _num("company", c, "name_max", c.name_min, 32, true)
  _num("company", c, "found_fee_px", 0, 9999999, true)
  _num("company", c, "rename_cooldown_days", 0, 1000, true)
  _num("company", c, "invite_hours", 0.1, 1000)
  _num("company", c, "max_open_invites", 1, 16, true)
  _num("company", c, "max_members", 1, 16, true)
  _num("company", c, "leaver_hold_days", 1, 1000, true)
  _num("company", c, "founder_absent_days", 1, 1000, true)
  _num("company", c, "state_max_bytes", 16384, 1048576, true)
  _num("treasury", t, "op_max_px", 1, 9999999, true)
  _num("treasury", t, "balance_cap", 1000, 1e13, true)
  _num("treasury", t, "wallet_max_px", 1000, 9999999, true)
  _num("treasury", t, "notice_px", 1, 1e13, true)
  _num("treasury", t, "notice_pct", 0.01, 1)
  _num("treasury", t, "pool_daily_limit_per_member", 0, 1e13, true)
  _num("treasury", t, "tithe_max_pct", 0, 0.5)
  _num("treasury", t, "tithe_default_pct", 0, t.tithe_max_pct)
  _num("treasury", t, "ops_per_minute", 1, 1000, true)
  _num("treasury", t, "outbox_max", 1, 32, true)
  _num("treasury", t, "op_ring", 64, 4096, true)
  sb2_util.require(sb2_util.isSequence(t.retry_seconds) and #t.retry_seconds >= 1,
    "company config: treasury.retry_seconds must be a non-empty list")
  _num("ledger", l, "segment", 4, 500, true)
  _num("ledger", l, "hot_segments", 1, 500, true)
  _num("ledger", l, "closings_max", 2, 1000, true)
  for _, name in ipairs({ "emblems", "colors" }) do
    sb2_util.require(sb2_util.isSequence(cfg[name]) and #cfg[name] >= 1, "company config: " .. name .. " must be a non-empty list")
    for i = 1, #cfg[name] do
      sb2_util.require(type(cfg[name][i]) == "string" and #cfg[name][i] > 0, "company config: " .. name .. " entries must be strings")
    end
  end
  _num("(root)", cfg, "max_company_events_per_day", 1, 100, true)
  return true
end

-- Public API (stable)
function sb2_company.loadConfig()
  local cfg = sb2_config.load(sb2_company.CONFIG_PATH)
  sb2_company.validateConfig(cfg)
  return cfg
end

-- Public API (stable)
function sb2_company.newState()
  return { schema_version = sb2_company.SCHEMA_VERSION, company_seq = 0, balances = {},
    ledger = sb2_company_ledger.new(), ops = {}, host_refs = {}, tithes = {}, journal = {}, journal_n = 0,
    daily_out = { day = 0, by = {} }, alert_seq = 0, last_day = 0, invite_seq = 0 }
end

-- Public API (stable): tvar stavu; chyba = error (volajuci firmu vypne a subor neprepise)
function sb2_company.validateState(st)
  sb2_util.require(type(st) == "table" and st.schema_version == sb2_company.SCHEMA_VERSION,
    "company state: unknown schema_version " .. tostring(type(st) == "table" and st.schema_version))
  for _, name in ipairs({ "balances", "ledger", "ops", "host_refs", "tithes", "journal", "daily_out" }) do
    sb2_util.require(type(st[name]) == "table", "company state: " .. name .. " missing")
  end
  local L = st.ledger
  sb2_util.require(_int(L.next_n) and _int(L.next_k) and type(L.open) == "table" and type(L.sealed) == "table"
    and type(L.tips) == "table" and type(L.closings) == "table", "company state: ledger is malformed")
  for acct, bal in pairs(st.balances) do
    sb2_util.require(type(acct) == "string" and _int(bal) and bal >= 0, "company state: bad balance " .. tostring(acct))
  end
  local c = st.company
  if c ~= nil then
    sb2_util.require(type(c) == "table" and type(c.name) == "string" and type(c.settings) == "table"
      and type(c.members) == "table" and type(c.former) == "table" and type(c.invites) == "table",
      "company state: company is malformed")
  end
  return true
end

-- ---------------------------------------------------------------------------------------------
-- Stable API pre ine moduly
-- ---------------------------------------------------------------------------------------------

function sb2_company.exists(state) return type(state) == "table" and type(state.company) == "table" end
function sb2_company.id(_) return sb2_company.ID end
function sb2_company.realId(state)
  if not sb2_company.exists(state) then return nil end
  return state.company.id
end
function sb2_company.name(state)
  if not sb2_company.exists(state) then return nil end
  return state.company.name
end
function sb2_company.members(state)
  if not sb2_company.exists(state) then return {} end
  return sb2_util.sortedKeys(state.company.members)
end
function sb2_company.isMember(state, uuid)
  return sb2_company.exists(state) and type(uuid) == "string" and state.company.members[uuid] ~= nil
end

-- ---------------------------------------------------------------------------------------------
-- Pomocne
-- ---------------------------------------------------------------------------------------------

local function _no(reason) return { ok = false, reason = reason } end

local function _day(env) return math.floor(env.day or 0) end

local function _journal(st, env, t, actor, p)
  st.journal_n = (st.journal_n or 0) + 1
  st.journal[#st.journal + 1] = { n = st.journal_n, d = _day(env), t = t, a = actor, p = p }
  while #st.journal > 100 do table.remove(st.journal, 1) end
end

-- Internal: udalost pre dennik (host ju zapise po uspesnom ulozeni)
local function _event(env, t, p)
  env.events = env.events or {}
  env.events[#env.events + 1] = { t = t, p = p }
end

local function _nameOf(st, uuid)
  local c = st.company
  local rec = c and (c.members[uuid] or c.former[uuid])
  return rec and rec.name or "?"
end
sb2_company.nameOf = _nameOf

-- Internal: jediny sposob, ako sa meni zostatok = jeden riadok knihy
local function _post(st, env, acct, px, t, actor, ref, extra)
  local bal = (st.balances[acct] or 0) + px
  sb2_util.require(bal >= 0, "company: account " .. acct .. " would go negative")
  st.balances[acct] = bal
  local row = { d = _day(env), t = t, a = actor.uuid, an = actor.name, acct = acct, px = px, bal = bal, ref = ref }
  if extra ~= nil then
    row.why, row.f = extra.why, extra.f
  end
  return sb2_company_ledger.append(st.ledger, row)
end

local function _ring(list, entry, max)
  list[#list + 1] = entry
  local trimmed = false
  while #list > max do table.remove(list, 1); trimmed = true end
  return trimmed
end

local function _find(list, id)
  for i = #list, 1, -1 do
    if list[i].id == id then return list[i] end
  end
  return nil
end

local function _text(v, max)
  if type(v) ~= "string" then return nil end
  local s = v:gsub("%c", " "):gsub("^%s+", ""):gsub("%s+$", "")
  if s == "" or s:find("^", 1, true) then return nil end  -- ^ = farebne kody Starboundu
  return sb2_util.truncateUtf8(s, max)
end

local function _chars(s)
  local n = 0
  for i = 1, #s do
    local b = string.byte(s, i)
    if b < 128 or b >= 192 then n = n + 1 end
  end
  return n
end

local function _validName(cfg, v)
  local s = _text(v, 256)
  if s == nil or #s > 64 then return nil end
  local n = _chars(s)
  if n < cfg.company.name_min or n > cfg.company.name_max then return nil end
  return s
end

local function _has(list, v)
  for i = 1, #list do
    if list[i] == v then return true end
  end
  return false
end

local function _member(st, actor)
  return st.company and st.company.members[actor.uuid] or nil
end

local function _founder(st, actor)
  return st.company ~= nil and st.company.founder == actor.uuid and _member(st, actor) ~= nil
end

local function _join(st, env, actor)
  local c = st.company
  c.former[actor.uuid] = nil
  c.members[actor.uuid] = { name = actor.name, joined_day = _day(env), last_seen_day = _day(env) }
  _journal(st, env, "joined", actor.uuid)
  _event(env, "company.member_joined", { company = c.name, player = actor.name })
end

-- ---------------------------------------------------------------------------------------------
-- Zivotny cyklus a clenstvo (kazda funkcia: st, cfg, actor = {uuid, name}, args, env = {day, clock, events})
-- ---------------------------------------------------------------------------------------------

function sb2_company.create(st, cfg, actor, args, env)
  if st.company ~= nil then return _no("exists") end
  local name = _validName(cfg, args.name)
  if name == nil then return _no("bad_name") end
  if not _has(cfg.emblems, args.emblem) then return _no("bad_emblem") end
  if not _has(cfg.colors, args.color) then return _no("bad_color") end
  st.company_seq = (st.company_seq or 0) + 1
  st.company = { id = "co_" .. st.company_seq, name = name, emblem = args.emblem, color = args.color,
    status = "active", founded_day = _day(env), founder = actor.uuid,
    settings = { tithe_pct = cfg.treasury.tithe_default_pct,
      pool_daily_limit = cfg.treasury.pool_daily_limit_per_member },
    members = { [actor.uuid] = { name = actor.name, joined_day = _day(env), last_seen_day = _day(env) } },
    former = {}, invites = {} }
  st.last_day = _day(env)
  _journal(st, env, "founded", actor.uuid, { name })
  _event(env, "company.founded", { company = name, player = actor.name })
  return { ok = true }
end

local function _expireInvites(st, env)
  if st.company == nil then return false end
  local changed = false
  for id, inv in pairs(st.company.invites) do
    if inv.expires_clock <= (env.clock or 0) then
      st.company.invites[id], changed = nil, true
    end
  end
  return changed
end

-- args.target = uuid, args.target_name = meno pripojeneho hraca (dodava host)
function sb2_company.invite(st, cfg, actor, args, env)
  if _member(st, actor) == nil then return _no("not_member") end
  local c = st.company
  local target = args.target
  if type(target) ~= "string" or target == "" or #target > 64 or args.target_name == nil then return _no("not_connected") end
  if c.members[target] ~= nil then return _no("already_member") end
  if sb2_util.count(c.members) >= cfg.company.max_members then return _no("full") end
  _expireInvites(st, env)
  for id, inv in pairs(c.invites) do
    if inv.to == target then c.invites[id] = nil end
  end
  if sb2_util.count(c.invites) >= cfg.company.max_open_invites then return _no("too_many_invites") end
  st.invite_seq = (st.invite_seq or 0) + 1
  local id = "inv_" .. st.invite_seq
  c.invites[id] = { to = target, to_name = args.target_name, by = actor.uuid,
    expires_clock = (env.clock or 0) + cfg.company.invite_hours * 3600 }
  _journal(st, env, "invited", actor.uuid, { args.target_name })
  return { ok = true, invite_id = id }
end

function sb2_company.join(st, cfg, actor, args, env)
  local c = st.company
  if c == nil then return _no("no_company") end
  _expireInvites(st, env)
  local inv = type(args.invite_id) == "string" and c.invites[args.invite_id] or nil
  if inv == nil or inv.to ~= actor.uuid then return _no("no_invite") end
  if c.members[actor.uuid] ~= nil then return _no("already_member") end
  if sb2_util.count(c.members) >= cfg.company.max_members then return _no("full") end
  c.invites[args.invite_id] = nil
  _join(st, env, actor)
  if c.status == "dormant" then c.status, c.founder = "active", actor.uuid end
  return { ok = true }
end

function sb2_company.decline(st, _, actor, args)
  local c = st.company
  local inv = c and type(args.invite_id) == "string" and c.invites[args.invite_id] or nil
  if inv == nil or inv.to ~= actor.uuid then return _no("no_invite") end
  c.invites[args.invite_id] = nil
  return { ok = true }
end

local function _newFounder(st, env)
  local c, best = st.company, nil
  for _, uuid in ipairs(sb2_util.sortedKeys(c.members)) do
    if best == nil or c.members[uuid].joined_day < c.members[best].joined_day then best = uuid end
  end
  if best == nil then
    c.status = "dormant"
    _journal(st, env, "dormant", "system")
    return
  end
  c.founder = best
  _journal(st, env, "founder_changed", best)
  _event(env, "company.founder_changed", { company = c.name, player = c.members[best].name })
end

local function _remove(st, cfg, env, uuid, kicked)
  local c = st.company
  local rec = c.members[uuid]
  c.members[uuid] = nil
  c.former[uuid] = { name = rec.name, left_day = _day(env), hold_until_day = _day(env) + cfg.company.leaver_hold_days,
    kicked = kicked == true }
  for id, inv in pairs(c.invites) do
    if inv.by == uuid then c.invites[id] = nil end
  end
  if c.founder == uuid then _newFounder(st, env) end
end

-- Podiel odchadzajuceho ostava na jeho podúcte (vyberie si ho); reply.sub = kolko tam ma
function sb2_company.leave(st, cfg, actor, _, env)
  if _member(st, actor) == nil then return _no("not_member") end
  _journal(st, env, "left", actor.uuid)
  _event(env, "company.member_left", { company = st.company.name, player = actor.name })
  _remove(st, cfg, env, actor.uuid, false)
  return { ok = true, sub = st.balances["m:" .. actor.uuid] or 0 }
end

function sb2_company.kick(st, cfg, actor, args, env)
  if not _founder(st, actor) then return _no("not_founder") end
  if args.uuid == actor.uuid or st.company.members[args.uuid] == nil then return _no("bad_target") end
  local why = _text(args.why, 64)
  if why == nil then return _no("need_reason") end
  _journal(st, env, "kicked", actor.uuid, { _nameOf(st, args.uuid), why })
  _event(env, "company.member_kicked", { company = st.company.name, player = _nameOf(st, args.uuid), by = actor.name,
    why = why })
  _remove(st, cfg, env, args.uuid, true)
  return { ok = true }
end

-- Byvaly (nevyluceny) clen prebudi spiacu firmu a stane sa zakladatelom
function sb2_company.wake(st, _, actor, _, env)
  local c = st.company
  if c == nil then return _no("no_company") end
  if c.status ~= "dormant" then return _no("not_dormant") end
  local rec = c.former[actor.uuid]
  if rec == nil or rec.kicked then return _no("not_member") end
  c.status, c.founder = "active", actor.uuid
  _join(st, env, actor)
  return { ok = true }
end

function sb2_company.founderAbsent(st, cfg, day)
  local c = st.company
  local f = c and c.members[c.founder]
  return f ~= nil and day - (f.last_seen_day or f.joined_day) >= cfg.company.founder_absent_days
end

function sb2_company.claimFounder(st, cfg, actor, _, env)
  if _member(st, actor) == nil then return _no("not_member") end
  if st.company.founder == actor.uuid or not sb2_company.founderAbsent(st, cfg, _day(env)) then return _no("founder_present") end
  st.company.founder = actor.uuid
  _journal(st, env, "founder_changed", actor.uuid)
  _event(env, "company.founder_changed", { company = st.company.name, player = actor.name })
  return { ok = true }
end

-- args: name?, emblem?, color?, tithe_pct?, pool_daily_limit?  (vsetko volitelne, overi sa pred zmenou)
function sb2_company.settings(st, cfg, actor, args, env)
  if not _founder(st, actor) then return _no("not_founder") end
  local c, changed = st.company, {}
  local name = nil
  if args.name ~= nil then
    name = _validName(cfg, args.name)
    if name == nil then return _no("bad_name") end
    if name == c.name then name = nil
    elseif c.renamed_day ~= nil and _day(env) - c.renamed_day < cfg.company.rename_cooldown_days then
      return _no("rename_cooldown")
    end
  end
  if args.emblem ~= nil and not _has(cfg.emblems, args.emblem) then return _no("bad_emblem") end
  if args.color ~= nil and not _has(cfg.colors, args.color) then return _no("bad_color") end
  local pct = args.tithe_pct
  if pct ~= nil and not (type(pct) == "number" and pct == pct and pct >= 0 and pct <= cfg.treasury.tithe_max_pct) then
    return _no("bad_tithe")
  end
  local limit = args.pool_daily_limit
  if limit ~= nil and not (_int(limit) and limit >= 0 and limit <= cfg.treasury.balance_cap) then return _no("bad_amount") end
  if name ~= nil then
    _event(env, "company.renamed", { old = c.name, new = name })
    _journal(st, env, "renamed", actor.uuid, { c.name, name })
    c.name, c.renamed_day, changed.name = name, _day(env), name
  end
  for key, value in pairs({ emblem = args.emblem, color = args.color }) do
    if c[key] ~= value then c[key], changed[key] = value, value end
  end
  if pct ~= nil and pct ~= c.settings.tithe_pct then
    c.settings.tithe_pct, changed.tithe_pct = pct, pct
    _journal(st, env, "settings", actor.uuid, { "tithe_pct", pct })
  end
  if limit ~= nil and limit ~= c.settings.pool_daily_limit then
    c.settings.pool_daily_limit, changed.pool_daily_limit = limit, limit
    _journal(st, env, "settings", actor.uuid, { "pool_daily_limit", limit })
  end
  return { ok = true, changed = changed }
end

-- Iba zakladatel a iba s prazdnou pokladnicou. Kniha ostava (append-only), ops ring ostava.
function sb2_company.dissolve(st, _, actor, _, env)
  if not _founder(st, actor) then return _no("not_founder") end
  for _, bal in pairs(st.balances) do
    if bal ~= 0 then return _no("not_empty") end
  end
  local name = st.company.name
  _event(env, "company.dissolved", { company = name, player = actor.name })
  _journal(st, env, "dissolved", actor.uuid, { name })
  st.company = nil
  return { ok = true }
end

-- ---------------------------------------------------------------------------------------------
-- Pokladnica
-- ---------------------------------------------------------------------------------------------

local function _account(actor, v)
  if v == "pool" then return "pool" end
  if v == "mine" then return "m:" .. actor.uuid end
  return nil
end

local function _dailyOut(st, env)
  if st.daily_out.day ~= _day(env) then st.daily_out = { day = _day(env), by = {} } end
  return st.daily_out.by
end

local function _limitLeft(st, env, uuid, amount)
  local limit = st.company.settings.pool_daily_limit or 0
  if limit <= 0 then return true end
  return (_dailyOut(st, env)[uuid] or 0) + amount <= limit
end

local function _spent(st, env, uuid, amount)
  local by = _dailyOut(st, env)
  by[uuid] = (by[uuid] or 0) + amount
end

local function _isLarge(cfg, amount, before)
  return amount >= cfg.treasury.notice_px or (before > 0 and amount >= cfg.treasury.notice_pct * before)
end

local function _alert(st, env, name, amount, before)
  local pct = before > 0 and math.floor(amount / before * 100 + 0.5) or 100
  st.alert_seq = (st.alert_seq or 0) + 1
  st.alert = { seq = st.alert_seq, day = _day(env), name = name, px = amount, pct = pct }
  _event(env, "company.withdraw_large", { player = name, px = amount, pct = pct })
end

-- typ riadku knihy, ktorym sa prijata operacia zapise
local ROW_TYPE = { deposit = "deposit", withdraw = "withdraw", transfer = "transfer_out", adjust = "adjust" }

-- Internal: operacia najdena iba v knihe (ring ju uz zabudol) -> duplicate | op_conflict
local function _booked(st, actor, args, kind, rows)
  local from, to = args.account, nil
  if kind == "transfer" then from, to = args.from, args.to end
  if from == "mine" then from = "m:" .. actor.uuid end
  if to == "mine" then to = "m:" .. actor.uuid end
  local main, other = nil, to == nil
  for i = 1, #rows do
    if rows[i].t == ROW_TYPE[kind] then main = rows[i] end
    if rows[i].t == "transfer_in" and rows[i].acct == to then other = true end
  end
  local px = (kind == "withdraw" or kind == "transfer") and -args.amount or args.amount
  if main == nil or not other or main.a ~= actor.uuid or main.px ~= px or main.acct ~= from then
    return _no("op_conflict")
  end
  return { ok = true, result = "duplicate", known = true, amount = args.amount, bal = st.balances[main.acct] or 0 }
end

-- Internal
-- Dedupe podla op_id PRED akoukolvek kontrolou clenstva: opakovana ziadost prijateho vkladu po odchode clena
-- musi dostat "duplicate", nie odmietnutie (inak by klient pixely vratil a firma by ich mala tiez).
local function _operation(st, cfg, actor, args, env, kind, fn)
  if type(args.op_id) ~= "string" or #args.op_id < 2 or #args.op_id > 96 or not _int(args.amount)
      or args.amount == 0 or (kind ~= "adjust" and args.amount < 0) then
    return _no("bad_request")
  end
  local acct_arg = tostring(args.account or args.from) .. ">" .. tostring(args.to or "")
  local old = _find(st.ops, args.op_id)
  if old ~= nil then
    if old.u ~= actor.uuid or old.k ~= kind or old.px ~= args.amount or old.a ~= acct_arg then return _no("op_conflict") end
    if old.r ~= "accepted" then return { ok = false, reason = old.r, known = true } end
    return { ok = true, result = "duplicate", known = true, amount = old.px, bal = st.balances[old.acct or ""] or 0 }
  end
  -- ring uz niekedy orezal stare zaznamy: prijata operacia ostava v knihe pod ref = op_id
  if st.ops_trimmed or #st.ops >= cfg.treasury.op_ring then
    local since = _int(args.since) and args.since or nil
    local rows, conclusive = sb2_company_ledger.findRef(st.ledger, env.load, args.op_id, since)
    if rows[1] ~= nil then return _booked(st, actor, args, kind, rows) end
    -- opakuju sa iba vklady a vybery (outbox); ked uz sa neda overit, nezauctuje sa (oprava: adjust)
    if not conclusive and (kind == "deposit" or kind == "withdraw") then return _no("stale") end
  end
  local reply, acct = fn()
  -- odmietnutie zaznamu bez oznacenia vesmiru (legacy) sa nepamata: klient mu veri iba z povodneho hosta
  if reply.ok or (sb2_company.FINAL_REASONS[reply.reason] and args.legacy ~= true) then
    if _ring(st.ops, { id = args.op_id, u = actor.uuid, k = kind, px = args.amount, a = acct_arg, acct = acct,
        r = reply.ok and "accepted" or reply.reason }, cfg.treasury.op_ring) then
      st.ops_trimmed = true
    end
  end
  return reply
end

function sb2_company.deposit(st, cfg, actor, args, env)
  return _operation(st, cfg, actor, args, env, "deposit", function()
    if st.company == nil then return _no("no_company") end
    if _member(st, actor) == nil then return _no("not_member") end
    local acct = _account(actor, args.account)
    if acct == nil or args.amount > cfg.treasury.op_max_px then return _no("bad_request") end
    if (st.balances[acct] or 0) + args.amount > cfg.treasury.balance_cap then return _no("balance_cap") end
    _post(st, env, acct, args.amount, "deposit", actor, args.op_id, args.uncertain == true and { f = { "uncertain" } } or nil)
    return { ok = true, result = "accepted", amount = args.amount, bal = st.balances[acct] }, acct
  end)
end

function sb2_company.withdraw(st, cfg, actor, args, env)
  return _operation(st, cfg, actor, args, env, "withdraw", function()
    local c = st.company
    if c == nil then return _no("no_company") end
    local acct = _account(actor, args.account)
    if acct == nil or args.amount > cfg.treasury.op_max_px or not _int(args.wallet) then return _no("bad_request") end
    -- byvaly clen smie iba svoj podúcet; spiaca firma neuvolni fond
    local member = _member(st, actor) ~= nil
    if not member and not (acct ~= "pool" and c.former[actor.uuid] ~= nil) then return _no("not_member") end
    if acct == "pool" and c.status ~= "active" then return _no("dormant") end
    if args.wallet + args.amount > cfg.treasury.wallet_max_px then return _no("wallet_cap") end
    local before = st.balances[acct] or 0
    if before < args.amount then return { ok = false, reason = "insufficient", bal = before } end
    if acct == "pool" and not _limitLeft(st, env, actor.uuid, args.amount) then return _no("daily_limit") end
    local large = acct == "pool" and _isLarge(cfg, args.amount, before)
    _post(st, env, acct, -args.amount, "withdraw", actor, args.op_id, large and { f = { "large" } } or nil)
    if acct == "pool" then _spent(st, env, actor.uuid, args.amount) end
    if large then _alert(st, env, actor.name, args.amount, before) end
    return { ok = true, result = "accepted", amount = args.amount, bal = st.balances[acct] }, acct
  end)
end

-- args.from = "pool"|"mine", args.to = "pool"|"mine"|"m:<uuid clena>". Z fondu iba na vlastny podúcet (rata sa
-- do denneho limitu a oznameni, inak by sa limit obisiel), na cudzi podúcet iba z vlastneho.
function sb2_company.transfer(st, cfg, actor, args, env)
  return _operation(st, cfg, actor, args, env, "transfer", function()
    local c = st.company
    if c == nil then return _no("no_company") end
    if _member(st, actor) == nil then return _no("not_member") end
    local from = _account(actor, args.from)
    local to = _account(actor, args.to)
    if to == nil and from ~= "pool" and type(args.to) == "string" and args.to:sub(1, 2) == "m:"
        and c.members[args.to:sub(3)] ~= nil then
      to = args.to
    end
    if from == nil or to == nil or from == to or args.amount > cfg.treasury.op_max_px then return _no("bad_request") end
    local before = st.balances[from] or 0
    if before < args.amount then return { ok = false, reason = "insufficient", bal = before } end
    if (st.balances[to] or 0) + args.amount > cfg.treasury.balance_cap then return _no("balance_cap") end
    if from == "pool" and not _limitLeft(st, env, actor.uuid, args.amount) then return _no("daily_limit") end
    local large = from == "pool" and _isLarge(cfg, args.amount, before)
    _post(st, env, from, -args.amount, "transfer_out", actor, args.op_id, large and { f = { "large" } } or nil)
    _post(st, env, to, args.amount, "transfer_in", actor, args.op_id)
    if from == "pool" then _spent(st, env, actor.uuid, args.amount) end
    if large then _alert(st, env, actor.name, args.amount, before) end
    return { ok = true, result = "accepted", amount = args.amount, bal = st.balances[from] }, from
  end)
end

-- Oprava v knihe (storno): zakladatel (alebo admin test cez args.admin od hosta), lubovolny ucet, povinny dovod.
function sb2_company.adjust(st, cfg, actor, args, env)
  return _operation(st, cfg, actor, args, env, "adjust", function()
    local c = st.company
    if c == nil then return _no("no_company") end
    if args.admin ~= true and not _founder(st, actor) then return _no("not_founder") end
    local acct = args.account == "mine" and "m:" .. actor.uuid or args.account
    local known = acct == "pool"
    if type(acct) == "string" and acct:sub(1, 2) == "m:" then
      local uuid = acct:sub(3)
      known = c.members[uuid] ~= nil or c.former[uuid] ~= nil
    end
    if not known or math.abs(args.amount) > cfg.treasury.op_max_px then return _no("bad_request") end
    local why = _text(args.why, 64)
    if why == nil then return _no("need_reason") end
    local bal = (st.balances[acct] or 0) + args.amount
    if bal < 0 then return { ok = false, reason = "insufficient", bal = st.balances[acct] or 0 } end
    if bal > cfg.treasury.balance_cap then return _no("balance_cap") end
    _post(st, env, acct, args.amount, "adjust", actor, args.op_id, { why = why })
    _event(env, "company.adjust", { player = actor.name, px = args.amount, why = why })
    return { ok = true, result = "accepted", amount = args.amount, bal = bal }, acct
  end)
end

-- ---------------------------------------------------------------------------------------------
-- Vstupy pre ine host moduly (stable cez sb2_company_host)
-- ---------------------------------------------------------------------------------------------

-- sign = +1 (credit) | -1 (debit) na fond. Idempotentne podla dvojice (kind, ref): rovnake opakovanie nic
-- nezauctuje (reply.duplicate), ina suma pod rovnakym klucom = "ref_conflict". `ref` musi byt unikatny pre
-- kazdy pohyb (napr. "station:x:<op>", nie iba "station:x").
function sb2_company.hostPost(st, cfg, sign, args, env)
  if not _int(args.amount) or args.amount < 1 or args.amount > cfg.treasury.balance_cap
      or type(args.kind) ~= "string" or not args.kind:match("^[%l][%l%d_]*$") or #args.kind > 32
      or type(args.ref) ~= "string" or #args.ref < 1 or #args.ref > 96 then
    return _no("bad_request")
  end
  if st.company == nil then return _no("no_company") end
  local key, px = args.kind .. "|" .. args.ref, sign * args.amount
  local old = _find(st.host_refs, key)
  if old ~= nil then
    if old.px ~= px then return _no("ref_conflict") end
    return { ok = true, duplicate = true, bal = st.balances.pool or 0 }
  end
  local before = st.balances.pool or 0
  if px < 0 and before < args.amount then return { ok = false, reason = "insufficient", bal = before } end
  if before + px > cfg.treasury.balance_cap then return _no("balance_cap") end
  local actor = args.actor or { uuid = "system", name = "system" }
  local large = px < 0 and args.amount >= cfg.treasury.notice_px
  local extra = { why = args.note ~= nil and _text(args.note, 64) or nil, f = large and { "large" } or nil }
  _post(st, env, "pool", px, args.kind, actor, args.ref, extra)
  _ring(st.host_refs, { id = key, px = px }, cfg.treasury.op_ring)
  if large then _alert(st, env, actor.name, args.amount, before) end
  return { ok = true, bal = st.balances.pool }
end

-- Desiatok zo zmluvy (docs 4.4): iba clen aktivnej firmy. Idempotentne podla claim_id: vrati vzdy tu istu
-- sumu, aj pri opakovanej dodavke. `fresh` = dodavka je prave prijata (nie duplicate). Vrati px (0 = nic).
function sb2_company.tithe(st, cfg, actor, args, env)
  if type(args.claim_id) ~= "string" or #args.claim_id < 1 or #args.claim_id > 96 then return 0 end
  local old = _find(st.tithes, args.claim_id)
  if old ~= nil then return old.px end
  local c = st.company
  if not args.fresh or c == nil or c.status ~= "active" or _member(st, actor) == nil then return 0 end
  if not _int(args.payout) or args.payout < 1 then return 0 end
  local px = math.floor(args.payout * (c.settings.tithe_pct or 0))
  if px < 1 or (st.balances.pool or 0) + px > cfg.treasury.balance_cap then return 0 end
  _post(st, env, "pool", px, "tithe", actor, "contract:" .. tostring(args.contract_id))
  _ring(st.tithes, { id = args.claim_id, px = px }, cfg.treasury.op_ring)
  return px
end

-- ---------------------------------------------------------------------------------------------
-- Denny krok a pohlad
-- ---------------------------------------------------------------------------------------------

-- Vyprsane pozvanky a lehota byvalych clenov (podúcet -> fond riadkom forfeit). Opakovanie nic neurobi.
function sb2_company.daily(st, cfg, env)
  local changed = _expireInvites(st, env)
  local c = st.company
  st.last_day = _day(env)
  if c == nil or c.status ~= "active" then return changed end
  for _, uuid in ipairs(sb2_util.sortedKeys(c.former)) do
    local rec, acct = c.former[uuid], "m:" .. uuid
    local bal = st.balances[acct] or 0
    if bal > 0 and _day(env) >= rec.hold_until_day and (st.balances.pool or 0) + bal <= cfg.treasury.balance_cap then
      local actor = { uuid = uuid, name = rec.name }
      local ref = "forfeit:" .. uuid .. ":" .. _day(env)
      _post(st, env, acct, -bal, "forfeit", actor, ref)
      _post(st, env, "pool", bal, "forfeit", actor, ref)
      _event(env, "company.forfeit", { player = rec.name, px = bal })
      changed = true
    end
  end
  return changed
end

-- Pohlad pre jedneho hraca: host (nec len) vidi hlavicku a mena clenov, nie peniaze (docs otazka 2).
function sb2_company.view(st, cfg, actor, env)
  local me = { uuid = actor.uuid, role = "guest", sub = 0 }
  local out = { ok = true, day = _day(env), me = me, invites = {}, wallet_max = cfg.treasury.wallet_max_px,
    options = { emblems = cfg.emblems, colors = cfg.colors, tithe_max_pct = cfg.treasury.tithe_max_pct } }
  local c = st.company
  if c == nil then return out end
  if c.members[actor.uuid] ~= nil then
    me.role = c.founder == actor.uuid and "founder" or "member"
  elseif c.former[actor.uuid] ~= nil then
    me.role = "former"
    me.can_wake = c.status == "dormant" and not c.former[actor.uuid].kicked
    me.hold_until_day = c.former[actor.uuid].hold_until_day
  end
  me.sub = st.balances["m:" .. actor.uuid] or 0
  local inside = me.role == "founder" or me.role == "member"
  local company = { name = c.name, emblem = c.emblem, color = c.color, status = c.status, members = {} }
  for _, uuid in ipairs(sb2_util.sortedKeys(c.members)) do
    local m = c.members[uuid]
    company.members[#company.members + 1] = { uuid = uuid, name = m.name,
      role = c.founder == uuid and "founder" or "member",
      sub = inside and (st.balances["m:" .. uuid] or 0) or nil,
      last_seen_day = inside and m.last_seen_day or nil }
  end
  if inside then
    company.pool = st.balances.pool or 0
    company.tithe_pct = c.settings.tithe_pct
    company.pool_daily_limit = c.settings.pool_daily_limit
    company.alert = sb2_util.deepCopy(st.alert)
    company.founder_absent = sb2_company.founderAbsent(st, cfg, _day(env))
  end
  out.company = company
  for id, inv in pairs(c.invites) do
    if inv.to == actor.uuid and inv.expires_clock > (env.clock or 0) then
      out.invites[#out.invites + 1] = { id = id, company = c.name, by = _nameOf(st, inv.by) }
    end
  end
  return out
end

-- Public API (stable): aktualizuje meno a "naposledy videny"; true = zmena stavu
function sb2_company.seen(st, actor, env)
  local rec = _member(st, actor)
  if rec == nil or (rec.name == actor.name and rec.last_seen_day == _day(env)) then return false end
  rec.name, rec.last_seen_day = actor.name, _day(env)
  return true
end

_G["sb2_company"] = sb2_company
return sb2_company
