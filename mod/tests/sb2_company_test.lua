-- mod/tests/sb2_company_test.lua – obchodna firma (docs/trading-company.md 22.1, bez skladov)
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local util = require("sb2_util")
local storage = require("sb2_storage")
local company = require("sb2_company")
local ledger = require("sb2_company_ledger")
local host_mod = require("sb2_company_host")
local client_mod = require("sb2_company_client")
local view = require("sb2_company_view")
local elog_m = require("sb2_event_log")
local proto = require("sb2_host_protocol")
local i18n = require("sb2_i18n")

local logs = {}
local function log(m, level) logs[#logs + 1] = (level or "info") .. ": " .. tostring(m) end
local cfg = company.loadConfig()
t.check(company.validateConfig(cfg), "config valid")
local function broken(fn, pat)
  local c = util.deepCopy(cfg); fn(c)
  t.expectError(function() company.validateConfig(c) end, pat, "config rejects " .. pat)
end
broken(function(c) c.treasury.tithe_max_pct = 1.5 end, "tithe_max_pct")
broken(function(c) c.emblems = {} end, "emblems")
broken(function(c) c.treasury.retry_seconds = {} end, "retry_seconds")

local G = { uuid = "gamma", name = "Gamma" }
local B = { uuid = "beta", name = "Beta" }
local D = { uuid = "delta", name = "Delta" }
local function env(day, clock) return { day = day or 10, clock = clock or 100 } end
local function invariant(st) local ok, why = ledger.verify(st.ledger, st.balances); if not ok then print(why) end; return ok end

-- ---- zalozenie a clenstvo ----
local st = company.newState()
t.check(not company.exists(st) and company.name(st) == nil and #company.members(st) == 0 and company.id(st) == "@co",
  "stable API without a company")
local create = { name = "Test Co", emblem = "anchor", color = "gold" }
t.check(company.create(st, cfg, G, { name = "ab", emblem = "anchor", color = "gold" }, env()).reason == "bad_name", "short name")
t.check(company.create(st, cfg, G, { name = string.rep("x", 33), emblem = "anchor", color = "gold" }, env()).reason == "bad_name",
  "long name")
t.check(company.create(st, cfg, G, { name = "^red;Hack", emblem = "anchor", color = "gold" }, env()).reason == "bad_name",
  "colour codes refused")
t.check(company.create(st, cfg, G, create, env()).ok, "company created")
t.check(company.create(st, cfg, B, create, env()).reason == "exists", "one company per universe")
t.check(company.exists(st) and company.name(st) == "Test Co" and company.isMember(st, "gamma")
  and not company.isMember(st, "beta"), "stable API with a company")

local inv = company.invite(st, cfg, G, { target = "beta", target_name = "Beta" }, env(10, 100))
t.check(inv.ok and company.join(st, cfg, D, { invite_id = inv.invite_id }, env()).reason == "no_invite",
  "only the invited player can join")
t.check(company.join(st, cfg, B, { invite_id = inv.invite_id }, env(10, 100 + 3 * 3600)).reason == "no_invite", "invite expires")
inv = company.invite(st, cfg, G, { target = "beta", target_name = "Beta" }, env(10, 100))
t.check(company.join(st, cfg, B, { invite_id = inv.invite_id }, env(11, 200)).ok, "join")
t.check(table.concat(company.members(st), ",") == "beta,gamma", "members sorted")
t.check(company.kick(st, cfg, B, { uuid = "gamma", why = "x" }, env()).reason == "not_founder", "only founder kicks")
t.check(company.kick(st, cfg, G, { uuid = "beta" }, env()).reason == "need_reason", "kick needs a reason")

-- ---- pokladnica ----
local function dep(actor, id, account, amount, extra)
  local a = { op_id = id, account = account, amount = amount }
  for k, v in pairs(extra or {}) do a[k] = v end
  return company.deposit(st, cfg, actor, a, env(11))
end
local function wd(actor, id, account, amount, wallet, day)
  return company.withdraw(st, cfg, actor, { op_id = id, account = account, amount = amount, wallet = wallet or 0 }, env(day or 11))
end
t.check(dep(G, "op-g1", "pool", 5000).result == "accepted" and st.balances.pool == 5000, "deposit to pool")
t.check(dep(G, "op-g1", "pool", 5000).result == "duplicate" and st.balances.pool == 5000, "retry is not booked twice")
t.check(dep(G, "op-g1", "pool", 6000).reason == "op_conflict", "same id, other amount")
t.check(dep(B, "op-b1", "mine", 1000).ok and st.balances["m:beta"] == 1000, "deposit to own account")
t.check(dep(D, "op-d1", "pool", 100).reason == "not_member", "guest cannot deposit")
t.check(dep(B, "op-b2", "pool", 100, { uncertain = true }).ok and st.ledger.open[#st.ledger.open].f[1] == "uncertain",
  "uncertain flag in the ledger")
t.check(wd(B, "w1", "pool", 99999).reason == "insufficient", "insufficient")
t.check(wd(B, "w2", "pool", 1000, 9999000).reason == "wallet_cap", "wallet cap")
t.check(wd(G, "w3", "mine", 1).reason == "insufficient", "mine is only the caller's account")
local before = st.balances.pool
t.check(wd(B, "w4", "pool", 100).ok and st.alert == nil, "small withdrawal: no notice")
t.check(wd(B, "w5", "pool", 2000).ok and st.alert ~= nil and st.alert.px == 2000 and st.ledger.open[#st.ledger.open].f[1] == "large",
  "25 % of the fund raises a notice")
t.check(wd(B, "w5", "pool", 2000).result == "duplicate" and st.balances.pool == before - 2100, "withdraw retry pays once")
-- dedupe pred kontrolou clenstva: opakovanie po odchode
t.check(company.transfer(st, cfg, B, { op_id = "t1", from = "mine", to = "m:gamma", amount = 100 }, env(11)).ok
  and st.balances["m:gamma"] == 100, "send to another member")
t.check(company.transfer(st, cfg, B, { op_id = "t2", from = "pool", to = "m:gamma", amount = 1 }, env(11)).reason == "bad_request",
  "fund cannot go to someone else's account")
-- denny limit, aj cez prevod fond -> vlastny ucet
t.check(company.settings(st, cfg, G, { pool_daily_limit = 500 }, env(12)).ok, "daily limit set")
t.check(wd(B, "w6", "pool", 400, 0, 12).ok, "within the limit")
t.check(company.transfer(st, cfg, B, { op_id = "t3", from = "pool", to = "mine", amount = 200 }, env(12)).reason == "daily_limit",
  "transfer to own account counts into the limit")
t.check(wd(B, "w7", "pool", 200, 0, 13).ok, "next day resets the limit")
t.check(company.settings(st, cfg, B, { tithe_pct = 0.1 }, env(13)).reason == "not_founder", "settings are founder only")
t.check(company.settings(st, cfg, G, { tithe_pct = 0.6 }, env(13)).reason == "bad_tithe", "tithe above 50 %")
-- oprava
t.check(company.adjust(st, cfg, B, { op_id = "a1", account = "pool", amount = 10, why = "x" }, env(13)).reason == "not_founder",
  "adjust is founder only")
t.check(company.adjust(st, cfg, G, { op_id = "a2", account = "m:beta", amount = -10 }, env(13)).reason == "need_reason",
  "adjust needs a reason")
t.check(company.adjust(st, cfg, G, { op_id = "a3", account = "m:beta", amount = -100000, why = "x" }, env(13)).reason
  == "insufficient", "adjust never goes negative")
t.check(company.adjust(st, cfg, G, { op_id = "a4", account = "m:beta", amount = -10, why = "typo" }, env(13)).ok, "correction entry")
t.check(invariant(st), "ledger matches balances")

-- ---- desiatok ----
company.settings(st, cfg, G, { tithe_pct = 0.1 }, env(13))
local pool = st.balances.pool
local function tithe(actor, claim, payout, fresh)
  return company.tithe(st, cfg, actor, { claim_id = claim, contract_id = "ct_1", payout = payout, fresh = fresh }, env(13))
end
t.check(tithe(B, "c1", 4480, true) == 448 and st.balances.pool == pool + 448, "10 % tithe")
t.check(tithe(B, "c1", 4480, false) == 448 and st.balances.pool == pool + 448, "retried delivery: same tithe, booked once")
t.check(tithe(D, "c2", 4480, true) == 0 and tithe(B, "c3", 4480, false) == 0 and tithe(B, "c4", 5, true) == 0,
  "no tithe for guests, unknown duplicates and tiny payouts")

-- ---- odchod, podúcet, forfeit ----
local left = company.leave(st, cfg, B, {}, env(14))
t.check(left.ok and left.sub == st.balances["m:beta"] and not company.isMember(st, "beta"), "leave keeps the own account")
t.check(wd(B, "w8", "pool", 1, 0, 14).reason == "not_member", "former member cannot touch the fund")
t.check(wd(B, "w9", "mine", 100, 0, 14).ok, "former member takes the own account")
t.check(dep(B, "op-b1", "mine", 1000).result == "duplicate", "accepted deposit retried after leaving is not refused")
local rest, pool2 = st.balances["m:beta"], st.balances.pool
company.daily(st, cfg, env(43))
t.check(st.balances["m:beta"] == rest, "hold period not over")
company.daily(st, cfg, env(44)); company.daily(st, cfg, env(45))
t.check(st.balances["m:beta"] == 0 and st.balances.pool == pool2 + rest and invariant(st), "forfeit moves it to the fund once")
-- zakladatel odide: nastupca, potom spiaca firma
inv = company.invite(st, cfg, G, { target = "delta", target_name = "Delta" }, env(45, 0))
company.join(st, cfg, D, { invite_id = inv.invite_id }, env(45, 1))
t.check(company.claimFounder(st, cfg, D, {}, env(46)).ok and st.company.founder == "delta", "absent founder can be replaced")
st.company.founder = "gamma"
company.seen(st, G, env(46))
t.check(company.claimFounder(st, cfg, D, {}, env(46)).reason == "founder_present", "founder is present")
company.leave(st, cfg, G, {}, env(46))
t.check(st.company.founder == "delta", "founder role passes on")
company.leave(st, cfg, D, {}, env(46))
t.check(st.company.status == "dormant" and company.exists(st), "last member leaves: dormant")
t.check(wd(D, "w10", "pool", 1, 0, 46).reason == "not_member", "dormant fund is locked")
t.check(company.wake(st, cfg, G, {}, env(47)).ok and st.company.founder == "gamma" and st.company.status == "active", "revive")
t.check(company.dissolve(st, cfg, G, {}, env(47)).reason == "not_empty", "dissolve needs empty accounts")
for _, acct in ipairs(util.sortedKeys(st.balances)) do
  if st.balances[acct] > 0 then
    company.adjust(st, cfg, G, { op_id = "end-" .. acct, account = acct, amount = -st.balances[acct], why = "end" }, env(47))
  end
end
t.check(company.dissolve(st, cfg, G, {}, env(47)).ok and not company.exists(st) and invariant(st), "dissolved")

-- ---- hostitelske credit / debit ----
local inner = storage.newMemoryBackend()
local day = 20
local elog = elog_m.new({ backend = storage.newMemoryBackend(), types = elog_m.loadTypes(), cfg = elog_m.loadConfig(), limits = elog_m.loadConfig().own, mode = "own", log = log,
  strict = true })
elog:open("uid00001")
local connected = { { id = 1, uuid = "gamma", name = "Gamma" }, { id = 2, uuid = "beta", name = "Beta" } }
local function newHost(backend, c)
  local h = host_mod.new({ inner = backend or inner, cfg = c or cfg, log = log, day = function() return day end,
    universe = function() return "uid00001" end,
    clock = function() return 1000 end, get_log = function() return elog end, connected = function() return connected end,
    is_admin_uuid = function(u) return type(u) == "table" and u[1] == "gamma" end })
  h:init()
  return h
end
local h = newHost()
local ok, err = h:credit(100, "territory_income", "day:20", "Fenrir")
t.check(not ok and err == "no_company", "credit without a company")
local function msg(name, actor, args, caller)
  local a = { v = 1, player = actor }
  for k, v in pairs(args or {}) do a[k] = v end
  return h:message(name, a, caller or name)
end
t.check(msg("companyCreate", G, create).ok, "create through message")
t.check(msg("companyCreate", D, create).reason == "bad_sender", "payload uuid must be a connected player")
t.check(h:message("companyCreate", { player = D, name = "x" }, 2).reason == "exists", "verified sender (F41) wins over the payload")
t.check(msg("companyAdmin", B, { op_id = "adm0", amount = 10000, uuids = { "beta" } }).reason == "not_admin", "admin only")
t.check(msg("companyAdmin", G, { op_id = "adm1", amount = 10000, uuids = { "gamma" } }).ok, "admin grant")
t.check(msg("companyDeposit", G, { op_id = "h-dep1", account = "pool", amount = 500, admin = true }).ok, "deposit")
t.check(h:credit(100, "territory_income", "day:20", "Fenrir") == true, "credit")
local r1, r2, r3 = h:credit(100, "territory_income", "day:20")
t.check(r1 == true and r2 == nil and r3 == "duplicate" and h.state.balances.pool == 10600, "credit idempotent by kind+ref")
ok, err = h:credit(101, "territory_income", "day:20")
t.check(not ok and err == "ref_conflict", "same ref, other amount")
t.check(h:debit(100, "fleet_upkeep", "day:20") == true and h.state.balances.pool == 10500, "other kind, same ref")
local dok, derr, detail = h:debit(999999, "invest", "station:a:1")
t.check(not dok and derr == "insufficient" and detail:find("10500", 1, true), "debit refused with a readable reason")
t.check(h:debit(0, "invest", "x") == false and h:debit(5, "Bad Kind", "x") == false, "bad arguments")
t.check(elog:count() > 0, "events written")
local h2 = newHost()
t.check(h2.state.balances.pool == 10500 and h2.readonly == nil and select(3, h2:debit(100, "fleet_upkeep", "day:20")) == "duplicate",
  "state, ledger and dedupe survive a restart")

-- zapis zlyha: nic sa nezmeni, odpoved je prechodna chyba
local failing = storage.newMemoryBackend()
h = newHost(failing)
msg("companyCreate", G, create)
local real_save = failing.save
failing.save = function() error("disk full") end
local r = msg("companyDeposit", G, { op_id = "f-dep1", account = "pool", amount = 500 })
t.check(r.reason == "save_failed" and (h.state.balances.pool or 0) == 0 and #h.state.ops == 0 and not company.FINAL_REASONS.save_failed,
  "failed save rolls back")
failing.save = real_save
t.check(msg("companyDeposit", G, { op_id = "f-dep1", account = "pool", amount = 500 }).result == "accepted", "retry after failure")

-- konecne odmietnutie sa pamata aj po restarte (klient uz mohol pixely vratit)
r = msg("companyDeposit", B, { op_id = "f-dep2", account = "pool", amount = 10 })
t.check(r.reason == "not_member" and r.error == "company.error.not_member", "refusal with i18n key")
h.state.company.members.beta = { name = "Beta", joined_day = day }
h = (function() failing.save(company.KEY, h.state); return newHost(failing) end)()
t.check(msg("companyDeposit", B, { op_id = "f-dep2", account = "pool", amount = 10 }).reason == "not_member",
  "a refused operation stays refused")

-- poskodena kniha / neznamy stav
local bad = storage.newMemoryBackend()
local bs = util.deepCopy(h.state); bs.balances.pool = 123456
bad.save(company.KEY, bs)
local hb = newHost(bad)
t.check(hb.readonly ~= nil and select(2, hb:credit(1, "x", "y")) == "readonly" and bad.load(company.KEY).balances.pool == 123456,
  "broken invariant: read only, nothing written")
bad.save(company.KEY, { schema_version = 99 })
hb = newHost(bad)
t.check(not hb:isEnabled() and select(2, hb:debit(1, "x", "y")) == "disabled" and bad.load(company.KEY).schema_version == 99,
  "unknown schema: disabled, file untouched")

-- ---- segmenty a uzavierky ----
local small = util.deepCopy(cfg)
small.ledger = { segment = 10, hot_segments = 2, closings_max = 2 }
small.treasury.ops_per_minute = 1000
local lb = storage.newMemoryBackend()
h = newHost(lb, small)
msg("companyCreate", G, create)
for i = 1, 105 do h:credit(i, "territory_income", "n" .. i) end
local L = h.state.ledger
t.check(#L.sealed == 2 and #L.closings == 2 and L.next_n == 106, "old segments folded into closings")
local sum, count = 0, 0
for _, c in ipairs(L.closings) do sum = sum + c.sums.pool.territory_income.px; count = count + c.sums.pool.territory_income.count end
for _, m in ipairs(L.sealed) do
  for _, row in ipairs(ledger.readSegment(m, lb.load)) do sum = sum + row.px; count = count + 1 end
end
for _, row in ipairs(L.open) do sum = sum + row.px; count = count + 1 end
t.check(sum == 105 * 106 / 2 and count == 105 and newHost(lb, small).readonly == nil, "totals preserved across compaction")
local page = msg("companyLedger", G, { limit = 8 })
t.check(page.ok and #page.entries == 8 and page.entries[1].n == 105 and page.more, "newest first")
local older = msg("companyLedger", G, { before = page.entries[8].n, limit = 8 })
t.check(older.entries[1].n == 97 and #older.entries == 8, "older page crosses into a sealed segment")
t.check(msg("companyLedger", B, {}).reason == "not_member", "ledger is for members")
local seg = lb.load(ledger.segmentKey(L.sealed[1].k)); seg.rows[1].px = 1; lb.save(ledger.segmentKey(L.sealed[1].k), seg)
t.check(#msg("companyLedger", G, { before = 90, limit = 50 }).damaged == 1, "damaged segment is reported")

-- ---- klient: outbox, pad, opakovanie ----
h = newHost(storage.newMemoryBackend())
msg("companyCreate", G, create)
local props, money, down, lose = {}, 10000, false, false
local player = {
  getProperty = function(k) return util.deepCopy(props[k]) end,
  setProperty = function(k, v) props[k] = util.deepCopy(v) end,
  currency = function() return money end,
  consumeCurrency = function(_, n) if money < n then return false end money = money - n; return true end,
  addCurrency = function(_, n) money = money + n end,
}
local function send(name, args)
  if down then return nil end
  local reply = h:message(name:match("(company%a+)$"), util.deepCopy(args), name)
  local lost = lose
  return { finished = function() return true end, succeeded = function() return not lost end, result = function() return reply end }
end
local seq = 0
local function newClient()
  local c = client_mod.new({ player = player, send = send, cfg = cfg, log = log,
    make_id = function() seq = seq + 1; return "cl-" .. seq end })
  local dep, wdr = c.deposit, c.withdraw
  local info = { universe = "uid00001", ledger_n = 1 }
  c.deposit = function(self, a, n, who, i) return dep(self, a, n, who, i or info) end
  c.withdraw = function(self, a, n, who, i) return wdr(self, a, n, who, i or info) end
  return c
end
local function run(cl, n)
  local last
  for _ = 1, n or 4 do last = cl:step(1000) or last end
  return last
end
local cl = newClient()
t.check(select(2, cl:deposit("pool", 20000, G)) == "no_pixels" and money == 10000, "cannot deposit what you do not have")
down = true
t.check(cl:deposit("pool", 3000, G) and money == 7000, "pixels taken once, record waits")
run(cl)
down = false
lose = true  -- host prijal, odpoved sa stratila
run(newClient(), 4)
t.check(h.state.balances.pool == 3000 and #props[client_mod.PROPERTY].outbox == 1, "host booked, client still waiting")
lose = false
t.check(run(newClient(), 4).type == "deposited" and h.state.balances.pool == 3000 and money == 7000
  and #props[client_mod.PROPERTY].outbox == 0, "after restart: confirmed, booked once")
-- vyber: stratena odpoved, restart, vyplata presne raz
cl = newClient()
lose = true
cl:withdraw("pool", 1000, G)
run(cl)
t.check(money == 7000 and h.state.balances.pool == 2000, "withdrawal booked, not yet paid")
lose = false
local a, b = newClient(), newClient()  -- panel aj player skript naraz
a:step(0); b:step(0); a:step(1); b:step(1); run(a); run(b)
t.check(money == 8000 and h.state.balances.pool == 2000 and #props[client_mod.PROPERTY].outbox == 0, "paid exactly once")
-- konecne odmietnutie vkladu = pixely spat
h.state.company.members.gamma = nil
cl = newClient()
cl:deposit("pool", 500, G)
local ev = run(cl)
t.check(ev.type == "refunded" and money == 8000 and h.state.balances.pool == 2000, "refused deposit refunds the pixels")
h.state.company.members.gamma = { name = "Gamma", joined_day = day }
-- penazenka plna: schvaleny vyber pocka
cl = newClient()
cl:withdraw("pool", 1000, G)
cl:step(0)
money = 9999500
t.check(cl:step(1).type == "held" and money == 9999500, "approved payout waits for room in the wallet")
money = 0
run(cl)
t.check(money == 1000 and #props[client_mod.PROPERTY].outbox == 0, "then paid")
-- prerusenie medzi konzumaciou a zapisom stavu
props[client_mod.PROPERTY] = { schema_version = 1, outbox = { { op_id = "cl-crash", kind = "deposit", account = "pool",
  amount = 50, who = G, state = "consuming" } } }
run(newClient())
local last_row = h.state.ledger.open[#h.state.ledger.open]
t.check(last_row.ref == "cl-crash" and last_row.f[1] == "uncertain", "interrupted deposit is sent and marked uncertain")
props[client_mod.PROPERTY] = "garbage"
cl = newClient()
t.check(not cl:deposit("pool", 1, G) and props[client_mod.PROPERTY] == "garbage", "unreadable property is left alone")
-- F42: s player.saveToDisk ziadost odide hostovi az po zapise suboru hraca (aj z druheho kontextu)
props[client_mod.PROPERTY] = nil
do
  local saves = 0
  player.saveToDisk = function() saves = saves + 1; return true end
  local before = h.state.balances.pool
  local c1, c2 = newClient(), newClient()
  money = 1000
  t.check(c1:deposit("pool", 100, G) and saves == 1 and money == 900, "F42: deposit forces a save")
  t.check(props[client_mod.PROPERTY].outbox[1].save_wait == true, "F42: record waits for the save")
  c1:step(1); c2:step(1); c2:step(1)
  t.check(h.state.balances.pool == before, "F42: nothing sent before the save settles")
  c1:step(1); c1:step(1); c1:step(0)
  t.check(h.state.balances.pool == before + 100 and #props[client_mod.PROPERTY].outbox == 0, "F42: sent after the settle")
  local m0 = money
  t.check(c1:withdraw("pool", 50, G) and saves == 2, "F42: withdrawal request forces a save")
  c1:step(1)
  t.check(h.state.balances.pool == before + 100, "F42: withdrawal waits for the save")
  for _ = 1, 4 do c1:step(1) end
  t.check(money == m0 + 50 and saves == 3 and h.state.balances.pool == before + 50, "F42: payout is saved too")
  player.saveToDisk = function() return false end
  t.check(newClient():deposit("pool", 10, G), "F42: unscheduled save still deposits")
  player.saveToDisk = nil
end

-- ---- review: outbox v inom vesmire ----
do
  local function hostFor(uid)
    local x = host_mod.new({ inner = storage.newMemoryBackend(), cfg = cfg, log = log, day = function() return day end,
      clock = function() return 1000 end, connected = function() return connected end, universe = function() return uid end })
    x:init()
    return x
  end
  local A, C = hostFor("uidaaaaa"), hostFor("uidccccc")
  local function call(x, name, args) args.v, args.player = 1, G; return x:message(name, args, name) end
  call(A, "companyCreate", util.deepCopy(create))
  local current, lost_reply = A, true
  props, money = {}, 1000
  local function route(name, args)
    local reply = current:message(name:match("(company%a+)$"), util.deepCopy(args), name)
    local lost = lost_reply
    return { finished = function() return true end, succeeded = function() return not lost end, result = function() return reply end }
  end
  local n = 0
  local function cli()
    return client_mod.new({ player = player, send = route, cfg = cfg, log = log,
      make_id = function() n = n + 1; return "uv-" .. n end })
  end
  local status = call(A, "companyStatus", {})
  t.check(status.universe == "uidaaaaa" and status.ledger_n == 1, "status names the universe and the ledger position")
  t.check(select(2, cli():deposit("pool", 1, G)) == "unavailable", "no operation without a known universe")
  cli():deposit("pool", 300, G, status)
  run(cli())
  t.check(A.state.balances.pool == 300 and money == 700, "booked on host A, reply lost")
  current, lost_reply = C, false
  run(cli(), 6)
  t.check(money == 700 and #props[client_mod.PROPERTY].outbox == 1, "another universe without a company: held, not refunded")
  call(C, "companyCreate", util.deepCopy(create))
  local r = run(cli(), 6)
  t.check(r.reason == "wrong_universe" and money == 700 and (C.state.balances.pool or 0) == 0, "not booked in the other universe")
  current = A
  t.check(run(cli(), 6).type == "deposited" and money == 700 and A.state.balances.pool == 300, "back home: confirmed once")
  -- stary zaznam bez vesmiru (schema 1)
  props[client_mod.PROPERTY] = { schema_version = 1, outbox = {
    { op_id = "old-dep", kind = "deposit", account = "pool", amount = 50, who = G, state = "sending" },
    { op_id = "old-wd", kind = "withdraw", account = "pool", amount = 40, who = G, state = "requested" } } }
  C = hostFor("uidddddd")
  current = C
  run(cli(), 8)
  t.check(props[client_mod.PROPERTY].schema_version == 2 and #props[client_mod.PROPERTY].outbox == 2 and money == 700,
    "legacy records: migrated, never refunded on no_company")
  call(C, "companyCreate", util.deepCopy(create))
  C.state.company.members.gamma = nil
  run(cli(), 8)
  t.check(#props[client_mod.PROPERTY].outbox == 2 and money == 700 and #C.state.ops == 0,
    "legacy records: a stranger's refusal is neither trusted nor remembered")
  current = A
  run(cli(), 8); run(cli(), 8)
  t.check(#props[client_mod.PROPERTY].outbox == 0 and A.state.balances.pool == 310 and money == 740,
    "legacy records finish on the host that has the company")
end

-- ---- review: duplikat po orezani ringu operacii ----
do
  local small = util.deepCopy(cfg)
  small.treasury.op_ring = 64
  small.ledger = { segment = 10, hot_segments = 3, closings_max = 4 }
  local s = company.newState()
  local mem = storage.newMemoryBackend()
  local e = { day = 1, clock = 1, load = mem.load }
  company.create(s, small, G, create, e)
  local function op(id, since)
    local r = company.deposit(s, small, G, { op_id = id, account = "pool", amount = 1, since = since }, e)
    local seg = ledger.seal(s.ledger, small.ledger)
    if seg then
      mem.save(seg.key, seg.value)
      for _, k in ipairs((ledger.fold(s.ledger, small.ledger, mem.load))) do mem.delete(k) end
    end
    return r
  end
  local first = s.ledger.next_n
  op("first", first)
  for i = 1, 70 do op("fill" .. i, s.ledger.next_n) end  -- prvy zaznam uz nie je v ringu ani v hot segmentoch
  t.check(#s.ops == 64 and #s.ledger.closings > 0, "ring trimmed, old rows folded")
  local pool = s.balances.pool
  local r = op("first", first)
  t.check(r.reason == "stale" and s.balances.pool == pool and not company.FINAL_REASONS.stale,
    "op older than what can be checked: stale, not booked")
  t.check(op("first", nil).reason == "stale", "same without a ledger position")
  t.check(op("never-seen", s.ledger.next_n).result == "accepted", "a fresh op is accepted")
  local n = s.ledger.next_n
  op("mid", n)
  for i = 1, 64 do
    company.kick(s, small, G, {}, e)
    company.deposit(s, small, D, { op_id = "guest" .. i, account = "pool", amount = 1 }, e)  -- odmietnutia plnia ring
  end
  pool = s.balances.pool
  local again = op("mid", n)
  t.check(again.result == "duplicate" and s.balances.pool == pool, "evicted from the ring, found in the ledger")
  t.check(company.deposit(s, small, G, { op_id = "mid", account = "pool", amount = 2, since = n }, e).reason == "op_conflict",
    "found in the ledger with another amount")
end

-- ---- pohlad a texty ----
for _, lang in ipairs({ "en", "sk", "cs" }) do
  i18n.reset(); i18n.load(lang)
  local T = i18n.t
  local reply = msg("companyStatus", G, {})
  local ui = { view = "money", emblem = "anchor", color = "gold", is_admin = true }
  for _, v in ipairs({ "money", "members", "settings", "ledger" }) do
    ui.view = v
    ui.ledger = { entries = h.state.ledger.open }
    local s = view.screen(T, reply, ui)
    t.check(#s.body > 0 and #s.buttons <= view.MAX_BUTTONS, lang .. " view " .. v)
  end
  local guest = view.screen(T, msg("companyStatus", B, {}), ui)
  t.check(guest.tabs == false and guest.rows[1].text:find("Gamma", 1, true) and not guest.rows[1].text:find("px", 1, true),
    lang .. " guest sees names, no money")
  local records = elog:query({ limit = 50 })
  t.check(type(records) == "table", lang .. " event log readable")
  for name in pairs(elog_m.loadTypes().cfg.types) do
    if name:find("^company%.") then t.check(T("event." .. name) ~= "event." .. name, lang .. " text for " .. name) end
  end
  for _, key in pairs(proto.UMSG) do assert(type(key) == "string") end
end
t.check(view.px(-48210) == "-48 210" and view.px(999) == "999" and view.parseAmount("5 000") == 5000
  and view.parseAmount("1.5") == nil and view.parseAmount("abc") == nil, "amount formatting and parsing")

-- ---- universe host: desiatok cez contractDeliver ----
do
  local uh = require("sb2_universe_host")
  local ed = require("sb2_economy_day")
  local ccfg = require("sb2_contract_config").load()
  local contract_host = require("sb2_contract_host")
  local cstate = require("sb2_contract_state")
  local U = proto.UMSG
  local ctx = ed.buildContext({ log = log })
  local inner = storage.newMemoryBackend()
  local host = uh.new({ inner = inner, backend = storage.newUniverseBackend(inner), ctx = ctx, cfg = proto.loadConfig(),
    log = log, make_seed = function() return "seed" end, make_uid = function() return "uid00001" end,
    clock = function() return 1000 end,
    make_contracts = function(get_log)
      return contract_host.new({ inner = inner, cfg = ccfg, tags = ctx.tags, factions = ctx.factions,
        supply_cfg = ctx.supply_cfg, base_price = function() return 10 end, clock = function() return 1000 end,
        day_seconds = 1800, log = log, get_log = get_log })
    end,
    make_company = function(get_log, get_day, get_clock, get_universe)
      return host_mod.new({ inner = inner, cfg = cfg, log = log, get_log = get_log, day = get_day, clock = get_clock,
        universe = get_universe })
    end })
  t.check(host:init() and host.company ~= nil and host.core.ctx.company == host.company, "universe host with company")
  local function send_(name, actor, args)
    local a = { v = 1, player = actor }
    for k, v in pairs(args or {}) do a[k] = v end
    return host:handleMessage(U[name], a, U[name])
  end
  t.check(send_("companyCreate", G, create).ok, "company through the universe host")
  t.check(send_("companySettings", G, { tithe_pct = 0.1 }).ok, "tithe set")
  local args = { v = 1, claim_id = "claim-1", report_id = "r1", contract_id = "ct_9999", count = 10, unit_reward = 448,
    player = G }
  local first = host:handleMessage(U.contractDeliver, util.deepCopy(args))
  t.check(first.ok and first.payout == 4032 and first.company_part == 448, "payout minus the tithe")
  local again = host:handleMessage(U.contractDeliver, util.deepCopy(args))
  t.check(again.result == "duplicate" and again.payout == 4032 and host.company.state.balances.pool == 448,
    "retried delivery: same payout, tithe booked once")
  local guest = util.deepCopy(args)
  guest.claim_id, guest.player = "claim-2", D
  t.check(host:handleMessage(U.contractDeliver, guest).payout == 4480, "guests pay no tithe")
  t.check(send_("companyStatus", G).company.pool == 448, "status reports the fund")
  t.check(send_("companyStatus", G).universe == "uid00001", "the universe host passes its universe id on")
  host:update(1)
  host:uninit()
  t.check(cstate ~= nil and inner.load(company.KEY).balances.pool == 448, "persisted")
end

-- ---- panel: kazdy pohlad a tlacidlo so stubmi widget API ----
do
  local texts, visible, rows, selected_row = {}, {}, {}, nil
  local boxes = { amountBox = "100", textBox = "Test Co" }
  local n = 0
  widget = {
    setText = function(k, v) texts[k] = v end, getText = function(k) return boxes[k] or "" end,
    setVisible = function(k, v) visible[k] = v end,
    clearListItems = function() rows = {} end,
    addListItem = function() n = n + 1; rows[#rows + 1] = "i" .. n; return "i" .. n end,
    setData = function(k, v) rows[k] = v end, getData = function(k) return rows[k] end,
    getListSelected = function() return selected_row end, setListSelected = function() end,
  }
  local h = newHost(storage.newMemoryBackend())
  local money, props = 5000, {}
  _G.player = { uniqueId = function() return "gamma" end, id = function() return 1 end, isAdmin = function() return true end,
    getProperty = function(k) return util.deepCopy(props[k]) end, setProperty = function(k, v) props[k] = util.deepCopy(v) end,
    currency = function() return money end,
    consumeCurrency = function(_, v) money = money - v; return true end, addCurrency = function(_, v) money = money + v end }
  world = { entityName = function() return "Gamma" end }
  pane = { setTitle = function() end }
  sb = { makeUuid = function() n = n + 1; return "uuid" .. n end, logInfo = function() end, logWarn = function() end,
    logError = function(m) error(m) end }
  universe = { sendServerUniverseMessage = function(name, args)
    local r = h:message(name:match("(company%a+)$"), util.deepCopy(args), name)
    return { finished = function() return true end, succeeded = function() return true end, result = function() return r end }
  end }
  root = { assetJson = function(path) return util.deepCopy(SB2_TEST_CONFIGS[path]) end }
  require = require
  local real_require = require
  require = function(name) if name:sub(1, 9) == "/scripts/" then return real_require(name:sub(10, -5)) end return real_require(name) end
  local fu = real_require("sb2_fu_check")
  fu.assertPresent = function() return true end
  dofile("mod/interface/scripted/sb2_company/sb2_company_pane.lua")
  require = real_require
  local function tick() for _ = 1, 6 do update(1) end end
  local function press(label_key)
    local T = i18n.t
    for i = 1, 8 do
      if visible["b" .. i] and texts["b" .. i] == T(label_key) then _G["b" .. i](); tick(); return true end
    end
    return false
  end
  i18n.reset()
  init(); tick()
  t.check(press("company.button.emblem") and press("company.button.color") and press("company.button.create")
    and h.state.company ~= nil, "pane: create")
  t.check(press("company.button.depPool") and h.state.balances.pool == 100 and money == 4900, "pane: deposit")
  t.check(press("company.button.depMine") and press("company.button.wdPool") and press("company.button.wdMine")
    and press("company.button.toMine") and press("company.button.toPool") and press("company.button.adminGrant"),
    "pane: money actions")
  viewMembers(); tick()
  t.check(press("company.button.invite") and press("company.button.give"), "pane: member actions without a selection")
  viewSettings(); tick()
  boxes.amountBox = "10"
  t.check(press("company.button.tithe") and h.state.company.settings.tithe_pct == 0.1, "pane: tithe")
  t.check(press("company.button.limit") and h.state.company.settings.pool_daily_limit == 10, "pane: limit")
  selected_row = rows[1]; rowSelected()
  boxes.textBox = "test fix"
  local before = h.state.balances.pool
  press("company.button.adjust")
  t.check(h.state.balances.pool == before and press("company.button.confirm") and h.state.balances.pool == before + 10,
    "pane: correction needs a second press")
  viewLedger(); tick()
  t.check(#rows > 0, "pane: ledger rows")
  viewMembers(); tick()
  t.check(press("company.button.leave") and press("company.button.confirm") and h.state.company.status == "dormant",
    "pane: leave")
  t.check(press("company.button.wake") and h.state.company.status == "active", "pane: revive")
end

t.finish()
