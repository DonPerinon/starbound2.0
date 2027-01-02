-- mod/tests/sb2_power_test.lua – mocnost hracov P0 (docs/player-power.md 24.1): config, FIS zmeny,
-- zdroje vplyvu, hystereza, prijem, urovne, host s fake firmou, spiaci stav, pohlad a panel.
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
t.compactGalaxy()
local util = require("sb2_util")
local storage = require("sb2_storage")
local ed = require("sb2_economy_day")
local tflow = require("sb2_trade_flow")
local fstate = require("sb2_faction_state")
local frules = require("sb2_faction_rules")
local fview = require("sb2_faction_view")
local pcfg_m = require("sb2_power_config")
local pstate = require("sb2_power_state")
local inf = require("sb2_power_influence")
local terr = require("sb2_power_territory")
local host_m = require("sb2_power_host")
local view = require("sb2_power_view")
local panel_m = require("sb2_power_panel")
local elog_m = require("sb2_event_log")
local evview = require("sb2_eventlog_view")
local market_view = require("sb2_market_view")
local i18n = require("sb2_i18n")

local logs = {}
local function log(m, level) logs[#logs + 1] = (level or "info") .. ": " .. tostring(m) end
local function logged(needle)
  for _, l in ipairs(logs) do if l:find(needle, 1, true) then return true end end
  return false
end
local ctx = ed.buildContext({ log = log })
local fcfg = ctx.factions
local cfg = pcfg_m.load()
local CO = fstate.POWER_ID

-- 1) config
t.check(pcfg_m.validate(cfg), "config valid")
local function broken(fn, pat, label)
  local c = util.deepCopy(cfg); fn(c)
  t.expectError(function() pcfg_m.validate(c) end, pat, label)
end
broken(function(c) c.influence.id = "co" end, "influence.id", "influence id without @ rejected")
broken(function(c) c.tiers[3].p = 0 end, "sorted", "unsorted tiers rejected")
broken(function(c) c.takeover.loss_threshold = 0.6 end, "loss_threshold", "loss threshold above takeover rejected")
broken(function(c) c.influence.trade_cap = 1.5 end, "trade_cap", "out of range rejected with the field name")

-- 2) FIS
local bad_fcfg = util.deepCopy(fcfg)
bad_fcfg.factions["@x"] = { name_key = "faction.apex" }
t.expectError(function() fstate.validateFactionIds(bad_fcfg) end, "@x", "faction id starting with @ rejected")
t.expectError(function()
  ed.validateContext(setmetatable({ factions = bad_fcfg }, { __index = ctx }))
end, "@x", "economy day context rejects it")

local fs = fstate.new(10, fcfg)
fs.influence.fenrir = { apex = 0.484, human = 0.08, [CO] = 0.41 }
local res = frules.applyExternal(fs, { reports = { { id = "power:a", power = true,
  influence_deltas = { { station_id = "fenrir", faction = CO, delta = 0.0315 } } } } }, fcfg, 10)
t.check(res ~= nil, "applyExternal ran")
t.approx(fs.influence.fenrir.apex, 0.481, 0.001, "example 4.3: apex normalized")
t.approx(fs.influence.fenrir[CO], 0.439, 0.001, "example 4.3: company normalized")
t.approx(fs.influence.fenrir.human, 0.080, 0.001, "example 4.3: human normalized")
local warned = nil
frules.log = function(m) warned = m end
local before = fs.influence.fenrir[CO]
frules.applyExternal(fs, { reports = { { id = "other:a",
  influence_deltas = { { station_id = "fenrir", faction = CO, delta = 0.2 } } } } }, fcfg, 10)
t.check(fs.influence.fenrir[CO] == before and warned ~= nil, "@co delta from a non-power report is dropped with a warning")
frules.log = nil
frules.applyExternal(fs, { reports = { { id = "power:b", power = true,
  influence_deltas = { { station_id = "new_st", faction = CO, delta = 0.01 } } } } }, fcfg, 10)
t.check(fs.influence.new_st and fs.influence.new_st[CO] == 0.01, "power delta creates a missing station row")

fs.influence.fenrir = { apex = 0.42, [CO] = 0.55 }
t.check(fstate.sphereOwner(fs, "fenrir", fcfg) == "apex", "sphereOwner ignores the company")
t.check(fstate.sphereOwnerAny(fs, "fenrir", fcfg) == CO, "sphereOwnerAny returns the stronger company")
fstate.setPowerOwned(fs, "fenrir", true)
t.check(fstate.sphereOwner(fs, "fenrir", fcfg) == nil, "owned station has no NPC sphere owner")
t.check(fstate.sphereOwnerAny(fs, "fenrir", fcfg) == CO, "owned station: company")
t.check(fstate.validate(fs), "state with power_owned validates")

-- R4 never targets a company station
fs.influence = { a = { apex = 0.8 }, b = { floran = 0.8 }, c = { floran = 0.8 } }
fs.power_owned = nil
local context = { stations = {
  a = { system_key = "s1", world_coords = { 0, 0 }, turnover = 1 },
  b = { system_key = "s2", world_coords = { 1, 0 }, turnover = 50 },
  c = { system_key = "s3", world_coords = { 2, 0 }, turnover = 10 } } }
t.check(frules.blockadeTarget(fs, "apex", context, fcfg, 10).station_id == "b", "R4 picks the richest neighbour")
fstate.setPowerOwned(fs, "b", true)
t.check(frules.blockadeTarget(fs, "apex", context, fcfg, 10).station_id == "c", "R4 skips the company station")
fstate.setPowerOwned(fs, "b", false)
t.check(fs.power_owned == nil, "empty ownership mark table removed")

-- the faction view (and the map layer that uses it) tolerates @co rows
local shares = fview.systemShares({ factions = fs.factions, influence = { a = { apex = 0.5, [CO] = 0.4 } } },
  { { station_id = "a", world_coords = { 1, 1, 1 } } }, fcfg)
local key = next(shares)
t.check(shares[key].shares.apex == 0.5 and shares[key].shares[CO] == nil, "faction view skips the company key")

-- 3) sources
local function src(extra)
  local inputs = { day = 20, known = { a = true, b = true }, co = {}, owned = {}, unpaid = {}, last_src = {} }
  for k, v in pairs(extra) do inputs[k] = v end
  return inf.sources(cfg, inputs), inputs
end
t.approx(src({ trade = { a = 9000 } }).a.total, 0.009, 1e-9, "trade 9000 px")
t.approx(src({ trade = { a = 90000 } }).a.total, 0.010, 1e-9, "trade cap")
t.approx(inf.contractShare({ quantity = 100, contributions = { x = 100 }, contrib_uuid = { u = 100 } },
  function() return true end), 1, 1e-9, "contract share 100 %")
t.approx(inf.contractShare({ quantity = 100, contributions = { x = 50, y = 50 }, contrib_uuid = { u = 50, v = 50 } },
  function(id) return id == "u" end), 0.5, 1e-9, "contract share of members only")
t.approx(src({ contracts = { a = { 0.75 * 0.03 } } }).a.total, 0.0225, 1e-9, "blockade relief contract")
t.check(src({ co = { a = 0.3 }, last_src = { a = 16 } }).a == nil, "4 idle days: no neglect")
t.approx(src({ co = { a = 0.3 }, last_src = { a = 15 } }).a.total, -0.010, 1e-9, "5 idle days: neglect")
t.approx(src({ co = { a = 0.3 }, last_src = { a = 15 }, owned = { a = true } }).a.total, -0.005, 1e-9, "owned neglect is half")
t.check(src({ trade = { zzz = 5000 } }).zzz == nil, "unknown station ignored")
local pct, px = inf.invest(cfg, 20000, 4, 0.44, 0)
t.approx(pct, 0.0266, 0.0001, "invest 20000 px at 0.44, tier 4")
t.check(px == 20000, "charged in full under the cap")
local pct2, px2 = inf.invest(cfg, 100000, 4, 0.44, 0)
t.approx(pct2, 0.03, 1e-9, "daily cap 3 %")
t.check(px2 >= 22560 and px2 <= 22561, "only the used part is charged (" .. px2 .. ")")
t.check(inf.invest(cfg, 100, 4, 0.44, 0.03) == 0, "nothing left today")
local acct = {}
t.check(inf.tradeVolume(acct, "u", "a", "buy", { { item = "ore", total = 1000 } }) == 1000, "buy counts")
t.check(inf.tradeVolume(acct, "u", "a", "sell", { { item = "ore", total = 1000 } }) == 0, "selling back gives nothing")
t.check(inf.tradeVolume(acct, "u", "a", "sell", { { item = "ore", total = "x" } }) == nil, "bad lines refused")

-- 4) hysteresis
local function step(st, day, co, rival, blocked) return terr.step(cfg, st, { day = day, co = co, rival = rival, blocked = blocked }) end
local st = {}
t.check(step(st, 1, 0.50, 0.45) == nil and st.lead_days == 1, "one day of lead is not enough")
t.check(step(st, 2, 0.50, 0.45) == "taken", "two days take the station")
local s2 = {}
step(s2, 1, 0.55, 0.52)
t.check(s2.lead_days == 0, "margin below 5 points does not count")
step(s2, 2, 0.55, 0.3, true)
t.check(s2.lead_days == 0, "blockaded station is not taken over")
for d = 3, 7 do step(st, d, 0.10, 0.6) end
t.check(st.owned_since == 2, "consolidation protects 5 days")
step(st, 8, 0.45, 0.30)
t.check(st.loss_days == 0, "0.45 is inside the hysteresis band")
step(st, 9, 0.39, 0.30)
step(st, 10, 0.39, 0.30)
t.check(st.owned_since == 2 and st.loss_days == 2, "two weak days keep it")
t.check(step(st, 11, 0.39, 0.30) == "lost" and st.owned_since == nil, "third weak day loses it")
local s3 = { owned_since = 1, consolidated_until = 1 }
step(s3, 2, 0.45, 0.46); step(s3, 3, 0.45, 0.46)
t.check(step(s3, 4, 0.45, 0.46) == "lost", "overtaken for 3 days loses it")

-- 5) income, power, tiers
local income = terr.income(cfg, { { station_id = "f", tier = 4, co = 0.55 } })
t.check(income.income == 630 and income.upkeep == 240 and income.net == 390, "Fenrir: 630 - 240 (tariffs are P1)")
t.check(terr.income(cfg, { { station_id = "f", tier = 4, co = 0.55, blockaded = true } }).income == 315, "blockade halves income")
t.check(terr.income(cfg, { { station_id = "f", tier = 4, co = 0.55, facility = true } }).income == 788, "facility x1.25")
t.approx(terr.adminMult(cfg, 9), 1.05, 1e-9, "9th holding raises upkeep by 5 %")
t.check(terr.power(cfg, { 4, 4, 4, 3 }, 0, 0) == 15, "P = sum of tiers")
t.check(terr.power(cfg, { 4 }, 1, 16) == 18, "quadrant +4, mining capped at 10")
t.check(terr.tier(cfg, "guild", 0, 0, 0) == "guild", "guild")
t.check(terr.tier(cfg, "guild", 1, 0, 0) == "firm", "firm at P 1")
t.check(terr.tier(cfg, "firm", 8, 0, 0) == "concern", "concern at P 8")
t.check(terr.tier(cfg, "concern", 25, 0, 0) == "concern", "regional power needs a quadrant")
t.check(terr.tier(cfg, "concern", 20, 1, 0) == "power", "regional power")
t.check(terr.tier(cfg, "concern", 7, 0, 5) == "concern", "0.85 x 8 = 6.8: concern kept at P 7")
local id, below = terr.tier(cfg, "concern", 6, 0, 0)
t.check(id == "concern" and below == 1, "first day below")
id, below = terr.tier(cfg, "concern", 6, 0, 2)
t.check(id == "firm" and below == 0, "third day below drops the tier")

-- 6) host with a fake company (agreed interface only)
local function fakeCompany(founded)
  local members = { uA = true, uB = true }
  local api = {
    exists = function(s) return s.founded == true end,
    id = function() return CO end,
    realId = function(s) return s.id or "co_1" end,
    name = function() return "Stardust" end,
    members = function() return { "uA", "uB" } end,
    isMember = function(_, uuid) return members[uuid] == true end,
  }
  local host = { state = { founded = founded }, balance = 1000000, refs = {}, book = {} }
  -- navratove hodnoty a idempotencia (kind, ref) ako sb2_company_host
  local function book(self, sign, a, kind, ref)
    if type(a) ~= "number" or a < 1 or a ~= math.floor(a) or not kind:match("^%l[%l%d_]*$") or #ref > 96 then
      return false, "bad_request", "bad_request"
    end
    local amount, key = sign * a, kind .. "|" .. ref
    if self.refs[key] ~= nil then
      if self.refs[key] ~= amount then return false, "ref_conflict", "ref_conflict" end
      return true, nil, "duplicate"
    end
    if self.balance + amount < 0 then return false, "insufficient", "the pool is too low" end
    self.refs[key] = amount
    self.balance = self.balance + amount
    self.book[#self.book + 1] = { amount = amount, kind = kind, ref = ref }
    return true
  end
  function host:getState() return self.state end
  function host:credit(a, kind, ref) return book(self, 1, a, kind, ref) end
  function host:debit(a, kind, ref) return book(self, -1, a, kind, ref) end
  return api, host
end
local function newLog()
  local l = elog_m.new({ backend = storage.newMemoryBackend(), types = elog_m.loadTypes(), cfg = elog_m.loadConfig(),
    limits = elog_m.loadConfig().own, mode = "own", log = log, strict = true })
  l:open("uid")
  return l
end
local function newPower(opts)
  local host = host_m.new({ inner = opts.inner or storage.newMemoryBackend(), cfg = cfg, factions = fcfg,
    chain_rules = ctx.chain_rules, log = log, company_api = opts.api,
    get_log = function() return opts.elog end, get_contracts = function() return opts.contracts end,
    get_company_host = function() return opts.company end })
  host:init()
  return host
end
local function world()
  local universe = tflow.newUniverse("seed1", 0)
  local faction = ed.newFactionState(0, ctx)
  local races = { "apex", "apex", "floran", "floran", "human", "human", "hylotl", "apex" }
  for i = 1, 8 do
    ed.registerStation(universe, faction, "st" .. i, { world_coords = { i * 10, 0, 0 }, home_race = races[i],
      exports = { "ore" }, display_name = "Station " .. i }, ctx)
  end
  return universe, faction
end

-- dormant: no module, then no company; no @co, nothing written
local universe, faction = world()
local inner = storage.newMemoryBackend()
local none = newPower({ inner = inner })
t.check(none:beforeFaction(1, universe, faction) == nil, "no module: no influence")
none:afterFaction(1, universe, faction)
t.check(none:status(universe, faction, 1, {}).dormant == "no_module", "status says module missing")
t.check(logged("dormant: the trading company is not available"), "dormant is logged")
t.check(not none:save() and inner.load(pstate.KEY) == nil, "dormant power writes nothing")
local api, company = fakeCompany(false)
local unfounded = newPower({ inner = inner, api = api, company = company })
t.check(unfounded:status(universe, faction, 1, {}).dormant == "no_company", "no company founded")
t.check(unfounded:beforeFaction(1, universe, faction) == nil and unfounded:invest(universe, faction, 1,
  { v = 1 }).reason == "no_company", "nothing happens without a company")
t.check(not unfounded:trade(universe, 1, {}) and not unfounded:save(), "no trade counted, nothing saved")

-- existing NPC behaviour is unchanged when no company exists
local function run(power, days)
  local c2 = ed.buildContext({ log = log })
  c2.power = power
  local u, f = world()
  for d = 1, days do ed.universeDay(u, f, d, c2) end
  return u, f
end
local function same(a, b)
  if type(a) ~= "table" or type(b) ~= "table" then return a == b end
  for k, v in pairs(a) do if not same(v, b[k]) then return false end end
  for k in pairs(b) do if a[k] == nil then return false end end
  return true
end
local u_base, f_base = run(nil, 30)
local api0, company0 = fakeCompany(false)
local u_dorm, f_dorm = run(newPower({ api = api0, company = company0 }), 30)
t.check(same(f_base, f_dorm), "30 days: faction state identical with dormant power")
t.check(same(u_base, u_dorm), "30 days: universe identical with dormant power")
local _, f_nomod = run(newPower({}), 30)
t.check(same(f_base, f_nomod), "30 days: identical without the company module")

-- simulation: trade and a contract every day at one station -> takeover between day 8 and 20
local elog = newLog()
local api1, company1 = fakeCompany(true)
local contracts = { state = { contracts = {} }, isEnabled = function() return true end }
local power_inner = storage.newMemoryBackend()
local power = newPower({ inner = power_inner, api = api1, company = company1, elog = elog, contracts = contracts })
local c3 = ed.buildContext({ log = log })
c3.power = power
local u, f = world()
local taken_day = nil
ed.universeDay(u, f, 1, c3)
for d = 2, 40 do
  power:trade(u, d - 1, { report_id = "r" .. d, station_id = "st1", kind = "sell", player = { uuid = "uA" },
    lines = { { item = "ore", total = 6000 + d } } })
  power:trade(u, d - 1, { report_id = "x" .. d, station_id = "st2", kind = "sell", player = { uuid = "guest" },
    lines = { { item = "ore", total = 6000 } } })
  contracts.state.contracts["ct_" .. d] = { id = "ct_" .. d, station_id = "st1", status = "completed", quantity = 10,
    contributions = { A = 10 }, contrib_uuid = { uA = 10 }, effects = { influence_issuer = 0.03 } }
  ed.universeDay(u, f, d, c3)
  if taken_day == nil and power.state.stations.st1 and power.state.stations.st1.owned_since then taken_day = d end
end
-- st1 startuje s 0.6 apex (najtazsi pripad): s obchodom 6000 px a zmluvou denne to trva dlhsie ako 3 tyzdne
t.check(taken_day ~= nil and taken_day >= 20 and taken_day <= 28, "faction-held station taken over on day " .. tostring(taken_day))
do
  local api_n, company_n = fakeCompany(true)
  local cn = { state = { contracts = {} }, isEnabled = function() return true end }
  local pn = newPower({ api = api_n, company = company_n, contracts = cn })
  local cx = ed.buildContext({ log = log })
  cx.power = pn
  local un, fn = world()
  fn.influence.st1 = {}
  local day_n = nil
  ed.universeDay(un, fn, 1, cx)
  for d = 2, 60 do
    pn:trade(un, d - 1, { report_id = "n" .. d, station_id = "st1", kind = "sell", player = { uuid = "uA" },
      lines = { { item = "ore", total = 6000 + d } } })
    cn.state.contracts["ct_" .. d] = { id = "ct_" .. d, station_id = "st1", status = "completed", quantity = 10,
      contributions = { A = 10 }, contrib_uuid = { uA = 10 }, effects = { influence_issuer = 0.03 } }
    ed.universeDay(un, fn, d, cx)
    if day_n == nil and pn.state.stations.st1 and pn.state.stations.st1.owned_since then day_n = d end
  end
  t.check(day_n ~= nil and day_n >= 8 and day_n <= 20, "open station taken over on day " .. tostring(day_n))
  local api_i, company_i = fakeCompany(true)
  local pi = newPower({ api = api_i, company = company_i })
  local ci = ed.buildContext({ log = log })
  ci.power = pi
  local ui_, fi = world()
  for d = 1, 60 do ed.universeDay(ui_, fi, d, ci) end
  t.check(next(ui_.known_stations) ~= nil and fi.power_owned == nil and (fi.influence.st1[CO] or 0) == 0,
    "without activity the company takes over nothing")
end
t.check((f.influence.st2[CO] or 0) == 0, "a guest's trade gives the company nothing")
t.check(u.known_stations[1].power_owner == CO and f.power_owned.st1, "ownership marks set")
t.check(fstate.sphereOwner(f, "st1", fcfg) == nil, "no NPC sphere on the owned station")
t.check(power.state.power_p == 1 and power.state.tier == "firm", "P 1 (tier 1 unknown world): territorial company")
t.check(company1.balance > 1000000, "territory income credited")
t.check(company1.book[1].kind == "territory_income" and company1.book[1].ref:match("^c:co_1:day:%d+$") ~= nil,
  "ledger ref is company + day (a company re-founded the same day does not hit the old ref)")
local seen = {}
for _, r in ipairs(elog:query({ limit = 100 }).records or elog:query({ limit = 100 })) do seen[r.t] = (seen[r.t] or 0) + 1 end
t.check(seen["power.station_taken"] == 1, "one takeover event")
t.check((seen["power.influence"] or 0) >= 2, "influence milestones in the journal")
t.check(seen["power.tier_changed"] == 1, "tier change event")
t.check(power:save() and power_inner.load(pstate.KEY).stations.st1.owned_since == taken_day, "state saved")
t.check(pstate.validate(power_inner.load(pstate.KEY)), "saved state validates")

-- reload keeps ownership
local power2 = newPower({ inner = power_inner, api = api1, company = company1, elog = elog, contracts = contracts })
t.check(power2.state.stations.st1.owned_since == taken_day and next(power2.state.counted_contracts) ~= nil, "reload")

-- status, invest, idempotence
local rep = power:status(u, f, 40, { uuid = "uA", station_id = "st1", tier = 4.7 })
t.check(rep.ok and rep.member and rep.rows[1].station_id == "st1" and rep.rows[1].tier == 4, "status: this station first, tier 4")
t.check(rep.rows[1].forecast.kind == "held" and #rep.rows[1].src >= 1, "status: held, reasons of the last day")
local bal = company1.balance
local args = { v = 1, op_id = "op1", uuid = "uA", station_id = "st1", px = 5000, name = "Gamma" }
local r1 = power:invest(u, f, 40, args)
t.check(r1.ok and company1.balance == bal - r1.px, "investment debits the treasury")
local r2 = power:invest(u, f, 40, args)
t.check(r2.ok and company1.balance == bal - r1.px, "same op_id is not charged twice")
t.check(power:invest(u, f, 40, { v = 1, op_id = "op2", uuid = "guest", station_id = "st1", px = 5 }).reason == "not_member",
  "guest cannot invest")
t.check(power:invest(u, f, 40, { v = 1, op_id = "op3", uuid = "uA", station_id = "nope", px = 5 }).reason == "unknown_station",
  "unknown station")
t.check(power:invest(u, f, 40, { v = 1, op_id = "op4", uuid = "uA", station_id = "st7", px = 5 }).reason == "not_eligible",
  "no influence and no visit: not eligible")
company1.balance = 0
t.check(power:invest(u, f, 40, { v = 1, op_id = "op5", uuid = "uA", station_id = "st1", px = 5000 }).reason == "insufficient",
  "empty fund")
company1.balance = 1000000
local co_before = f.influence.st1[CO]
ed.universeDay(u, f, 41, c3)
local last = power.state.influence_log.st1
last = last[#last]
local has_invest = false
for _, s in ipairs(last.src) do if s[1] == "invest" then has_invest = true end end
t.check(has_invest and f.influence.st1[CO] >= co_before - 0.05, "investment applied with its reason on the next day")

t.check(company1.book[#company1.book].kind == "territory_income", "income booked after the investment day")
do
  local invest_ref = nil
  for _, row in ipairs(company1.book) do if row.kind == "invest" then invest_ref = row.ref end end
  t.check(invest_ref == "station:st1:op1", "investment ref is unique per operation")
end

-- loss: the company stops doing anything, a faction overtakes it
for d = 42, 140 do ed.universeDay(u, f, d, c3) end
t.check(power.state.stations.st1.owned_since == nil and u.known_stations[1].power_owner == nil and f.power_owned == nil,
  "neglected station is lost and the marks cleared")

-- company dissolved: ownership released, leftover influence decays
local u4, f4 = world()
local api4, company4 = fakeCompany(true)
local p4 = newPower({ api = api4, company = company4 })
p4.state.company_id = CO
p4.state.stations.st1 = { owned_since = 1, consolidated_until = 6 }
f4.influence.st1 = { apex = 0.3, [CO] = 0.6 }
fstate.setPowerOwned(f4, "st1", true)
company4.state.founded = false
local ext = p4:beforeFaction(9, u4, f4)
t.check(ext.reports[1].influence_deltas[1].delta == -cfg.influence.neglect, "orphan influence decays")
p4:afterFaction(9, u4, f4)
t.check(f4.power_owned == nil and next(p4.state.stations) == nil, "dissolved company releases its stations")

-- review: dissolve and found again within one economy day: nothing is inherited
do
  local u7, f7 = world()
  local api7, company7 = fakeCompany(true)
  local p7 = newPower({ api = api7, company = company7 })
  p7.state.company_id, p7.state.tier = "co_1", "firm"
  p7.state.stations.st1 = { owned_since = 1, consolidated_until = 6, unpaid = true }
  p7.state.today.invest.st1 = { pct = 0.02, px = 100 }
  f7.influence.st1 = { apex = 0.3, [CO] = 0.6 }
  fstate.setPowerOwned(f7, "st1", true)
  company7.state.id = "co_2"
  p7:beforeFaction(9, u7, f7)
  t.check(p7.state.company_id == "co_2" and (p7.state.stations.st1 or {}).owned_since == nil
    and (p7.state.stations.st1 or {}).unpaid == nil and p7.state.tier == "guild"
    and f7.power_owned == nil and next(p7.state.today.invest) == nil, "new company inherits no territory")
  -- v1 -> v2: "@co" sa raz prevezme, stanice ostanu
  local old = pstate.new(CO)
  old.schema_version = 1
  old.stations.st1 = { owned_since = 1, lead_days = 0, loss_days = 0 }
  local bk = storage.newMemoryBackend()
  bk.save(pstate.KEY, old)
  local p8 = newPower({ inner = bk, api = api7, company = company7 })
  t.check(p8:isEnabled() and p8.state.schema_version == pstate.SCHEMA_VERSION and p8.state.company_id == nil, "v1 state migrated")
  local u8, f8 = world()
  p8:beforeFaction(9, u8, f8)
  t.check(p8.state.company_id == "co_2" and p8.state.stations.st1.owned_since == 1, "current company adopts it once")
  -- dissolved before the adoption: the stations are still released
  local p9 = newPower({ inner = bk, api = api7, company = company7 })
  company7.state.founded = false
  p9:afterFaction(9, u8, f8)
  t.check(next(p9.state.stations) == nil, "migrated state of a dissolved company is released")
end

-- fail closed
local broken_inner = storage.newMemoryBackend()
broken_inner.save(pstate.KEY, { schema_version = 9 })
local p5 = newPower({ inner = broken_inner, api = api1, company = company1 })
t.check(not p5:isEnabled() and p5:beforeFaction(1, u, f) == nil and not p5:save(), "unknown schema disables, no write")
t.check(broken_inner.load(pstate.KEY).schema_version == 9, "stored state untouched")
t.check(p5:status(u, f, 1, {}).error == "power.error.disabled", "status reports disabled")

-- 6b) skutocny host obchodnej firmy (sb2_company_host): rovnake volania ako v hre
do
  local company_m = require("sb2_company")
  local company_host_m = require("sb2_company_host")
  local inner_c = storage.newMemoryBackend()
  local day = 1
  local ch = company_host_m.new({ inner = inner_c, cfg = company_m.loadConfig(), log = log,
    day = function() return day end, clock = function() return 1000 end })
  t.check(ch:init(), "real company host starts")
  local pr = host_m.new({ inner = inner_c, cfg = cfg, factions = fcfg, chain_rules = ctx.chain_rules, log = log,
    get_log = function() return nil end, get_contracts = function() return nil end,
    get_company_host = function() return ch end })
  t.check(pr:init(), "power host starts next to it")
  local ur, fr = world()
  t.check(pr:status(ur, fr, 1, {}).dormant == "no_company", "real module: dormant before founding")
  local cc = company_m.loadConfig()
  t.check(company_m.create(ch.state, cc, { uuid = "uA", name = "Gamma" },
    { name = "Stardust", emblem = cc.emblems[1], color = cc.colors[1] }, { day = 1, clock = 1000, events = {} }).ok,
    "company founded")
  t.check(pr:status(ur, fr, 1, { uuid = "uA" }).member == true, "founder is a member")
  t.check(pr:status(ur, fr, 1, {}).color == cc.colors[1], "status carries the company colour name")
  t.check(ch:credit(50000, "adjust", "seed:1", "") == true, "fund seeded")
  local args = { v = 1, op_id = "r1", uuid = "uA", station_id = "st1", px = 5000, name = "Gamma", tier = 4 }
  pr:trade(ur, 1, { report_id = "t1", station_id = "st1", kind = "sell", player = { uuid = "uA" },
    lines = { { item = "ore", total = 6000 } } })
  local first = pr:invest(ur, fr, 1, args)
  t.check(first.ok and ch:getState().balances.pool == 50000 - first.px, "real treasury debited once")
  pr:invest(ur, fr, 1, args)
  t.check(ch:getState().balances.pool == 50000 - first.px, "replay charges nothing")
  -- denny prijem z drzanej stanice
  pr.state.stations.st1 = { owned_since = 1, consolidated_until = 6 }
  fr.influence.st1 = { [CO] = 0.6 }
  fstate.setPowerOwned(fr, "st1", true)
  local pool = ch:getState().balances.pool
  day = 2
  pr:afterFaction(2, ur, fr)
  local after = ch:getState().balances.pool
  t.check(after ~= pool, "territory income or upkeep booked in the real treasury (" .. (after - pool) .. " px)")
  pr:afterFaction(2, ur, fr)
  t.check(ch:getState().balances.pool == after, "the same day is not booked twice")
  t.check(require("sb2_company_ledger").verify(ch.state.ledger, ch.state.balances), "company ledger stays consistent")
  -- odlozeny zapis dna (sb2_economy_day: company Host:batch, potom Host:commit): riadky dna v pamati,
  -- power:save ich zapise PRED svojim stavom (stav mocnosti ich povazuje za zauctovane)
  local order, real_save = {}, inner_c.save
  inner_c.save = function(k, v) order[#order + 1] = k; real_save(k, v) end
  day = 3
  local pool3 = ch:getState().balances.pool
  ch:batch(pr.afterFaction, pr, 3, ur, fr)
  t.check(ch:getState().balances.pool ~= pool3 and ch.pending and #order == 0, "day rows booked in memory, nothing written yet")
  pr.dirty = true
  t.check(pr:save() and order[1] == company_m.KEY and order[#order] == pstate.KEY and not ch.pending,
    "power save writes the company rows first, then its own state")
  inner_c.save = real_save
end

-- 7) view, texts, panel
for _, lang in ipairs({ "en", "sk", "cs" }) do
  i18n.reset(); i18n.load(lang)
  local opts = { config = SB2_TEST_CONFIGS["/configs/sb2_power.config"],
    faction_color = function(f_id) local d = SB2_TEST_CONFIGS["/configs/sb2_factions.config"].factions[f_id]; return d and d.color end }
  local v = view.build(rep, i18n.t, function(f_id) return i18n.t("faction." .. f_id) end, opts)
  local st_line, head_line = nil, nil
  for _, l in ipairs(v.rows) do
    if l.kind == "station" and st_line == nil then st_line = l end
    if l.kind == "head" and head_line == nil then head_line = l end
  end
  t.check(v.rows[1].kind == "head" and st_line ~= nil and head_line.hint ~= nil and head_line.detail ~= nil,
    lang .. ": sections start with a header row (title, hint, detail)")
  local text = v.header .. "\n" .. v.summary .. "\n" .. v.status .. "\n" .. st_line.title .. "\n" .. st_line.state .. "\n"
    .. st_line.info .. "\n" .. st_line.detail .. "\n" .. head_line.head .. "\n" .. head_line.hint .. "\n" .. head_line.detail
  t.check(not text:find("power.", 1, true) and not text:find("%%", 1, true), lang .. ": view fully translated")
  t.check(st_line.bar ~= nil and st_line.bar.left.share == rep.rows[1].co and #st_line.bar.ticks == 1,
    lang .. ": station row has an influence bar with the takeover threshold")
  for _, dormant in ipairs({ "no_module", "no_company", "disabled" }) do
    t.check(view.build({ ok = true, dormant = dormant }, i18n.t).note:sub(1, 6) ~= "power.", lang .. ": dormant " .. dormant)
  end
  for _, r in ipairs(elog:query({ limit = 100 }).records or elog:query({ limit = 100 })) do
    if r.t:sub(1, 6) == "power." then
      local line = evview.text(r, i18n.t)
      t.check(line:sub(1, #r.t) ~= r.t, lang .. ": journal text " .. r.t)
    end
  end
  for _, k in ipairs({ "power.note", "power.invest.locked", "power.error.disabled", "power.hint" }) do
    t.check(i18n.t(k, "") ~= k, lang .. ": " .. k)
  end
end
t.check(evview.group("power.station_taken") == "factions", "journal group")

i18n.reset(); i18n.load("en")
local texts, visible, items, sent = {}, {}, {}, {}
local widget = { clearListItems = function() items = {} end,
  addListItem = function() items[#items + 1] = {}; return "i" .. #items end,
  setData = function(p, v) items[tonumber(p:match("i(%d+)$"))].data = v end,
  setText = function(n, v) texts[n] = v end,
  setImage = function(n, v) texts[n] = v end,
  getListSelected = function() return "i1" end,
  getData = function() return 1 end }
local ui = SB2_TEST_CONFIGS["/objects/sb2_market/sb2_market_pane.config"].sb2
local reply = rep
local panel = panel_m.new({ T = i18n.t, ui = ui, metrics = market_view.newMetrics(ui.textMetrics), widget = widget,
  log = log, set_text = function(n, v) texts[n] = v end, set_empty = function(v) texts.empty = v end,
  set_visible = function(n, v) visible[n] = v end,
  send = function(kind, a)
    sent[#sent + 1] = { kind = kind, args = a }
    local answer = kind == "invest" and { ok = true, pct = 0.02, px = a.px } or reply
    return { finished = function() return true end, succeeded = function() return true end,
      result = function() return answer end, error = function() return nil end }
  end,
  station_id = function() return "st1" end, uuid = function() return "uA" end, player_name = function() return "Gamma" end,
  tier = function() return 4 end, new_id = function() return "op-x" end,
  faction_name = function(f_id) return f_id end, is_active = function() return true end })
panel.on = true
panel:request()
panel:step()
local station_items = 0
for _, it in ipairs(items) do if it.data and panel.view.rows[it.data].kind == "station" then station_items = station_items + 1 end end
t.check(station_items == #reply.rows and texts.formulaLabel:find("Stardust", 1, true) ~= nil
  and texts.statusLabel:find(tostring(reply.day), 1, true) ~= nil, "panel lists stations, company summary above the footer")
local station_index = nil
for i, l in ipairs(panel.view.rows) do if l.kind == "station" and station_index == nil then station_index = i end end
widget.getData = function() return station_index end
local bar_img = texts["facArea.facList.i" .. station_index .. ".barL"] or ""
t.check(bar_img:find("?crop=", 1, true) ~= nil and bar_img:find("multiply=" .. ui.terrColors.company, 1, true) ~= nil,
  "station row draws the company share as a coloured bar segment")
-- company colour: reply.color -> bar and labels; missing / unknown / not a string -> white; dark -> lightened
do
  for _, name in ipairs(SB2_TEST_CONFIGS["/configs/sb2_company.config"].colors) do
    t.check(view.hex(ui.terrCompanyColors[name]) ~= nil, "bar colour defined for company colour " .. name)
  end
  local function built(color, map)
    local r = util.deepCopy(rep)
    r.color = color
    local v = view.build(r, i18n.t, nil, { colors = ui.terrColors, company_colors = map or ui.terrCompanyColors })
    for _, l in ipairs(v.rows) do
      if l.kind == "station" then return l.bar.left.color, v.summary end
    end
  end
  local hex, summary = built("orange")
  t.check(hex == ui.terrCompanyColors.orange and summary:find("^#" .. hex .. ";", 1, true) ~= nil,
    "company bar and name use the company colour")
  for _, bad in ipairs({ "nil", "pink", 7 }) do
    t.check(built(bad ~= "nil" and bad or nil) == ui.terrColors.company, "fallback white: " .. tostring(bad))
  end
  t.check(built("x", { x = "zz" }) == ui.terrColors.company, "invalid configured hex falls back to white")
  local dark = built("x", { x = "000080" })
  local r, g, b = tonumber(dark:sub(1, 2), 16), tonumber(dark:sub(3, 4), 16), tonumber(dark:sub(5, 6), 16)
  t.check(0.299 * r + 0.587 * g + 0.114 * b >= 110 and b > r, "too dark colour is lightened, hue kept")
  reply = util.deepCopy(rep)
  reply.color = "orange"
  panel:request()
  panel:step()
  for i, l in ipairs(panel.view.rows) do
    if l.kind == "station" then
      t.check((texts["facArea.facList.i" .. i .. ".barL"] or ""):find("multiply=" .. ui.terrCompanyColors.orange, 1, true) ~= nil,
        "panel passes the colour table to the view")
      break
    end
  end
  reply = rep
  panel:request()
  panel:step()
  for i = #sent, 2, -1 do sent[i] = nil end
end
panel:select()
t.check(visible.terrInvestA == true and texts.reasonLabel:find("Invest", 1, true) ~= nil, "selected row offers investing")
panel:invest(1)
t.check(#sent == 1 and texts.reasonLabel:find("again", 1, true) ~= nil, "first click only asks to confirm")
panel:invest(1)
t.check(sent[2].kind == "invest" and sent[2].args.px == 5000 and sent[2].args.op_id == "op-x", "second click pays")
panel:step()
t.check(panel.message:find("5000", 1, true) ~= nil and sent[3].kind == "status", "result shown, view refreshed")
panel:step()
reply = { ok = true, dormant = "no_company" }
panel:request()
panel:step()
t.check(texts.empty == i18n.t("power.dormant.no_company", ""), "dormant message")

t.finish()
