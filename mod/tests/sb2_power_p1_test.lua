-- mod/tests/sb2_power_p1_test.lua – mocnost hracov P1 (docs/player-power.md 5.2, 6, 7, 8): vlastnik stanice,
-- migracia v2 -> v3 so zalohou, clo (cenovy event, prijem, riadky), obliehanie a strata, kvadranty, krivda,
-- pravidla C1-C9, reakcie frakcii cez admin prikazy, diplomacia, determinizmus.
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
t.compactGalaxy()
local util = require("sb2_util")
local storage = require("sb2_storage")
local ed = require("sb2_economy_day")
local tflow = require("sb2_trade_flow")
local fstate = require("sb2_faction_state")
local frules = require("sb2_faction_rules")
local pcfg_m = require("sb2_power_config")
local pstate = require("sb2_power_state")
local rules = require("sb2_power_rules")
local pst = require("sb2_power_station")
local terr = require("sb2_power_territory")
local host_m = require("sb2_power_host")
local view = require("sb2_power_view")
local elog_m = require("sb2_event_log")
local mstate = require("sb2_market_state")
local diag = require("sb2_diag")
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

-- 1) config P1
t.check(pcfg_m.validate(cfg), "P1 config valid")
local function broken(fn, pat, label)
  local c = util.deepCopy(cfg); fn(c)
  t.expectError(function() pcfg_m.validate(c) end, pat, label)
end
broken(function(c) c.takeover.siege_loss_to = 0.5 end, "siege_loss_to", "siege floor above the loss threshold rejected")
broken(function(c) c.station.tariff_steps = { 0.05, 0.1 } end, "tariff_steps", "tariff steps must start at 0")
broken(function(c) c.rules.order = { "C1", "C2", "C1", "C4", "C5", "C6", "C7", "C8", "C9" } end, "order",
  "rule order must be a permutation")
broken(function(c) c.rules.tariff_release = 0.5 end, "tariff_release", "tariff release above the trigger rejected")
broken(function(c) c.rules.gangs = { "Bad Gang" } end, "gangs", "gang ids must be ids")

-- 2) pravidla (ciste)
local function stance(g)
  local s = rules.newStance(); s.grievance = g; return s
end
local function ev(fid, v)
  v.day = v.day or 50
  v.company_enemy = v.company_enemy or {}
  v.cap_left = v.cap_left or 2
  if v.gangs == nil then v.gangs = true end
  return rules.evaluate(cfg, fid, v)
end
local a = ev("apex", { st = stance(0.9), ratio = 1.0, target = "st1" })
t.check(a.rule == "C5" and a.type == "WAR_CO" and a.station == "st1" and a.new, "C5 war on high grievance and strength")
a = ev("apex", { st = stance(0.9), ratio = 0.6, target = "st1" })
t.check(a.rule == "C6" and a.type == "BLOCKADE_CO", "C6 blockade when not strong enough for war")
a = ev("apex", { st = stance(0.55), ratio = 0.2, target = "st1" })
t.check(a.rule == "C7" and a.type == "HIRE_GANG", "C7 weak faction hires a gang")
a = ev("apex", { st = stance(0.55), ratio = 0.2, target = "st1", gangs = false })
t.check(a.rule == "C8" and a.type == "TARIFF_CO", "C8 tariff when no gang is available")
local w = stance(0.9); w.war = { since = 45 }
a = ev("apex", { st = w, ratio = 0.9, target = "st1" })
t.check(a.rule == "C2" and a.type == "CONTINUE_WAR_CO" and not a.new, "C2 war goes on")
a = ev("apex", { st = w, ratio = 0.2, target = "st1" })
t.check(a.rule == "C1" and a.type == "PEACE_OFFER", "C1 losing faction offers peace")
w.war.since = 50 - cfg.rules.max_co_war_days
a = ev("apex", { st = w, ratio = 0.9, target = "st1", cap_left = 0 })
t.check(a.rule == "C1" and a.type == "PEACE_CO" and not a.new, "C1 automatic peace after max_co_war_days, not capped")
a = ev("apex", { st = stance(0.1), ratio = 0.3, fis_enemy = "floran", company_enemy = { floran = true }, rep_ok = true })
t.check(a.rule == "C4" and a.type == "ALLIANCE_OFFER" and a.enemy == "floran", "C4 alliance against a common enemy")
a = ev("apex", { st = stance(0.1), ratio = 0.3, quadrant = { id = "q_0_0", ratio = 0.2 }, rep_ok = true })
t.check(a.rule == "C3" and a.type == "SUBMIT" and a.quadrant == "q_0_0", "C3 weak faction with good standing offers a pact")
a = ev("apex", { st = stance(0.1), ratio = 0.3, quadrant = { id = "q_0_0", ratio = 0.2 }, rep_ok = false })
t.check(a.rule == "C3" and a.type == "WITHDRAW", "C3 weak faction with bad standing withdraws")
a = ev("apex", { st = stance(0.1), ratio = 0.3 })
t.check(a.rule == "C9" and a.type == "HOLD", "C9 holds")
a = ev("apex", { st = stance(0.9), ratio = 1.0, target = "st1", cap_left = 0 })
t.check(a.type == "HOLD" and a.capped == "C5", "daily cap turns a new action into HOLD")
local friendly = stance(0.9); friendly.pact = { since = 1 }
a = ev("apex", { st = friendly, ratio = 1.0, target = "st1" })
t.check(a.type ~= "WAR_CO" and a.type ~= "BLOCKADE_CO" and a.type ~= "HIRE_GANG", "pact prevents hostile actions")
local truce = stance(0.9); truce.cooldowns.truce = 60
a = ev("apex", { st = truce, ratio = 1.0, target = "st1" })
t.check(a.type ~= "WAR_CO" and a.type ~= "BLOCKADE_CO", "truce prevents war and blockade")
local tf = stance(0.2); tf.tariff = true
t.check(not rules.tariffHeld(cfg, tf), "tariff released below tariff_release")
tf.grievance = 0.27
t.check(rules.tariffHeld(cfg, tf), "tariff held by hysteresis")
local g = stance(0)
rules.addGrievance(cfg, g, 1, "takeover", 0.3)
rules.addGrievance(cfg, g, 2, "betrayal", 0.9)
t.check(g.grievance == 1 and #g.inputs == 2 and g.inputs[2].v == 0.7, "grievance clamped at 1, input records the real change")
rules.decay(cfg, g)
t.approx(g.grievance, 1 - cfg.grievance.decay, 1e-9, "daily grievance decay")
t.check(rules.quadrantOf(cfg, { 10, 17, 0 }) == "q_1_2" and rules.quadrantOf(cfg, { -1, 0 }) == "q_-1_0",
  "grid quadrant from coordinates")
local r1 = {}
for d = 1, 20 do r1[d] = rules.raidRoll(cfg, "seed", "apex", "st1", d) end
local same_rolls, hits = true, 0
for d = 1, 20 do
  if rules.raidRoll(cfg, "seed", "apex", "st1", d) ~= r1[d] then same_rolls = false end
  if r1[d] then hits = hits + 1 end
end
t.check(same_rolls and hits > 0 and hits < 20, "raid rolls are deterministic and mixed (" .. hits .. "/20)")
t.check(rules.pickGang(cfg, "seed", "apex", 5) == rules.pickGang(cfg, "seed", "apex", 5), "gang pick deterministic")

-- 3) clo (ciste)
t.check(pst.tariffStep(cfg, 0.1) == 0.1 and pst.tariffStep(cfg, 0.07) == nil, "tariff steps only")
t.approx(pst.routeWeight(cfg, 0.2), 0.6, 1e-9, "convoy weight 1 - 2 x tariff")
local imports = pst.imports({ "ore", "food", "medical" }, { "ore" })
t.check(#imports == 2 and imports[1] == "food", "imports = tracked categories minus exports")
local pe = pst.priceEvent(cfg, "st1", 0.2, 10, "Stardust", imports)
t.check(pe.type == "regional_event" and pe.label == "co_tariff" and math.abs(pe.magnitude - 0.1) < 1e-9
  and pe.expires_day == 10 + cfg.station.tariff_event_days and pe.reason.key == "reason.power_tariff", "tariff price event")
local zero = pst.priceEvent(cfg, "st1", 0, 10, "Stardust", imports)
t.check(zero.magnitude == 0 and zero.expires_day == 11 and zero.reason == nil, "tariff 0 sends a zero event")
t.check(pst.priceEvent(cfg, "st1", 0.2, 10, "S", {}) == nil, "no imports, no event")
local convoys = {
  { dest_station = "st1", arrive_day = 10, status = "arrived", faction = "apex", items = { ore = 10 } },
  { dest_station = "st1", arrive_day = 10, status = "lost", faction = "apex", items = { ore = 10 } },
  { dest_station = "st1", arrive_day = 9, faction = "apex", items = { ore = 10 } },
  { dest_station = "st1", arrive_day = 10, faction = "floran", items = { ore = 10 } },
  { dest_station = "st2", arrive_day = 10, faction = "apex", items = { ore = 10 } },
}
local per, total = pst.tariffIncome(cfg, convoys, { st1 = { tariff = 0.2, blockaded = false } }, 10,
  function(n) return n == "ore" and 50 or nil end, { floran = true })
t.check(total == 25 and per.st1.n == 1, "tariff income: only arrived, not lost, not allied (500 x 0.2 x 0.25 = 25)")
local _, t0 = pst.tariffIncome(cfg, convoys, { st1 = { tariff = 0.2, blockaded = true } }, 10, nil, {})
t.check(t0 == 0, "blockaded station collects no tariff")

-- 4) kvadranty (ciste)
local quads = {}
local list = { { q = "q_1_0", tier = 2, owned = true }, { q = "q_1_0", tier = 1, owned = true },
  { q = "q_1_0", tier = 1, owned = false } }
local evs = terr.quadrantStep(cfg, quads, list, 5)
t.check(#evs == 1 and evs[1].kind == "taken" and quads.q_1_0 ~= nil, "quadrant taken at 75 % weight with 2 stations")
list[2].owned = false
for d = 6, 5 + cfg.quadrant.loss_days - 1 do
  t.check(#terr.quadrantStep(cfg, quads, list, d) == 0, "quadrant kept during hysteresis day " .. d)
end
evs = terr.quadrantStep(cfg, quads, list, 5 + cfg.quadrant.loss_days)
t.check(#evs == 1 and evs[1].kind == "lost" and quads.q_1_0 == nil, "quadrant lost after loss_days below")
local inc = terr.income(cfg, { { station_id = "a", tier = 2, co = 0.6, facility = false, blockaded = false, mult = 1.1 } })
local inc0 = terr.income(cfg, { { station_id = "a", tier = 2, co = 0.6, facility = false, blockaded = false } })
t.check(inc.stations.a[1] > inc0.stations.a[1], "income multiplier raises the gross income")

-- 5) FIS: blokady firmy
local fs = fstate.new(10, fcfg)
fs.influence.st1 = { apex = 0.3, [CO] = 0.6 }
local applied = frules.applyExternal(fs, { reports = { { id = "power:x:10", power = true, blockades = {
  { faction = "apex", station_id = "st1", regional_key = "sys1", days = 5, cause = "C6" } } } } }, fcfg, 10)
local bl = fstate.activeEvents(fs, 10, "blockade")
t.check(#bl == 1 and bl[1].co == true and bl[1].faction == "apex" and bl[1].expires_day == 15
  and applied.co_blockades ~= nil, "co blockade added through applyExternal")
frules.applyExternal(fs, { reports = { { id = "power:x:11", power = true, blockades = {
  { faction = "apex", station_id = "st1", regional_key = "sys1", days = 5, cause = "C2" } } } } }, fcfg, 11)
bl = fstate.activeEvents(fs, 11, "blockade")
t.check(#bl == 1 and bl[1].expires_day == 16, "same faction and station extends the blockade")
frules.applyExternal(fs, { reports = { { id = "power:x:12", power = true, end_blockades = {
  { faction = "apex", cause = "co_peace" } } } } }, fcfg, 12)
t.check(#fstate.activeEvents(fs, 12, "blockade") == 0, "end_blockades ends the co blockade")
frules.applyExternal(fs, { reports = { { id = "other:y", blockades = {
  { faction = "apex", station_id = "st1", days = 5 } } } } }, fcfg, 13)
t.check(#fstate.activeEvents(fs, 13, "blockade") == 0, "blockades only from power reports")
-- blokada firmy nedava NPC frakcii vojensky vplyv (tlak je iba `besieged` v power module)
do
  local fs2 = fstate.new(20, fcfg)
  fs2.influence.st1 = { apex = 0.3, [CO] = 0.6 }
  local ctx2 = { stations = { st1 = { system_key = "sys1", world_coords = { 0, 0, 0 } } } }
  frules.applyExternal(fs2, { reports = { { id = "power:z:20", power = true, blockades = {
    { faction = "apex", station_id = "st1", regional_key = "sys1", days = 5, cause = "C6" } } } } }, fcfg, 20)
  local before_apex = fs2.influence.st1.apex
  frules.updateInfluence(fs2, ctx2, fcfg, 20)
  t.check(fs2.influence.st1.apex <= before_apex + 1e-9, "co blockade gives the faction no military influence")
end

-- 6) market state: osobne riadky
local ms = mstate.new("st1", { 3, 0, 0 }, 1)
t.check(mstate.setPowerRows(ms, { home = { pct = 0.05, uuids = { "uA" } } }) == true, "power rows set")
t.check(mstate.setPowerRows(ms, { home = { pct = 0.05, uuids = { "uA" } } }) == false, "same rows: no change")
t.check(mstate.setPowerRows(ms, nil) == true and ms.power_rows == nil, "rows cleared")

-- 6b) obchodnik: osobny riadok domovskej stanice a cla frakcie (sb2_merchant_glue)
do
  local glue = require("sb2_merchant_glue")
  local hook = require("sb2_merchant_hook")
  local hcfg = require("sb2_host_protocol").loadConfig()
  local props = {}
  local m2 = mstate.new("w1", {}, 1)
  mstate.setPowerRows(m2, { home = { pct = 0.05, uuids = { "u1" } }, tariff = { faction = "apex", pct = 0.10, uuids = { "u2" } } })
  t.check(mstate.validate(m2), "market state with power rows validates")
  props[hcfg.agent_uid_property] = "uid00001"
  props[storage.marketKey("w1", "uid00001")] = m2
  local uuids = { [1] = "u1", [2] = "u2", [3] = "u3" }
  local p = glue.new({ cfg = require("sb2_config").load(hook.CONFIG_PATH), hcfg = hcfg,
    rep_cfg = require("sb2_rep_config").load(), now = function() return 0 end, get_property = function(k) return props[k] end,
    world_id = function() return "w1" end, unit_price = function() return 100 end, log = log,
    player_uuid = function(id) return uuids[id] end,
    item_info = function() return { tags = {} } end })
  if require("sb2_station").resolveStationId(nil, "w1") == "w1" then
    local cfg_in = { items = { { item = "cannedfood" } } }
    local r1 = p:decorate(cfg_in, "npc", "x", 1)
    t.check(r1.items[1].price == 95 and r1.items[1].priceReason ~= nil, "glue: member gets the home discount")
    local r2 = p:decorate(cfg_in, "npc", "x", 2)
    t.check(r2.items[1].price == 110, "glue: member pays the faction tariff")
    local r3 = p:decorate(cfg_in, "npc", "x", 3)
    t.check(r3.items[1].price == nil, "glue: non-member unchanged")
  end
end

-- 7) host s fake firmou
local function fakeCompany()
  local members = { uA = true, uB = true }
  local api = {
    exists = function(s) return s.founded == true end,
    id = function() return CO end,
    realId = function(s) return s.id or "co_1" end,
    name = function() return "Stardust" end,
    members = function() return { "uA", "uB" } end,
    isMember = function(_, uuid) return members[uuid] == true end,
  }
  local host = { state = { founded = true }, balance = 1000000, refs = {}, book = {} }
  local function book(self, sign, amount, kind, ref)
    if type(amount) ~= "number" or amount < 1 or amount ~= math.floor(amount) or #ref > 96 then return false, "bad_request" end
    local key = kind .. "|" .. ref
    if self.refs[key] ~= nil then
      if self.refs[key] ~= sign * amount then return false, "ref_conflict" end
      return true, nil, "duplicate"
    end
    if self.balance + sign * amount < 0 then return false, "insufficient" end
    self.refs[key] = sign * amount
    self.balance = self.balance + sign * amount
    self.book[#self.book + 1] = { amount = sign * amount, kind = kind, ref = ref }
    return true
  end
  function host:getState() return self.state end
  function host:credit(x, kind, ref) return book(self, 1, x, kind, ref) end
  function host:debit(x, kind, ref) return book(self, -1, x, kind, ref) end
  return api, host
end
local function newLog()
  local l = elog_m.new({ backend = storage.newMemoryBackend(), types = elog_m.loadTypes(), cfg = elog_m.loadConfig(),
    limits = elog_m.loadConfig().own, mode = "own", log = log, strict = true })
  l:open("uid")
  return l
end
local function newPower(opts)
  local h = host_m.new({ inner = opts.inner or storage.newMemoryBackend(), cfg = opts.cfg or cfg, factions = fcfg,
    chain_rules = ctx.chain_rules, log = log, company_api = opts.api,
    get_log = function() return opts.elog end, get_contracts = function() return nil end,
    get_company_host = function() return opts.company end, categories = ctx.tags.tracked_fu_tags,
    base_price = function() return 40 end, rep_ok = opts.rep_ok })
  h:init()
  return h
end
local function world()
  local universe = tflow.newUniverse("seed1", 0)
  local faction = ed.newFactionState(0, ctx)
  local races = { "apex", "apex", "floran", "floran", "human", "human", "hylotl", "apex" }
  for i = 1, 8 do
    ed.registerStation(universe, faction, "st" .. i, { world_coords = { i * 3, 0, 0 }, home_race = races[i],
      exports = { "ore" }, display_name = "Station " .. i }, ctx)
  end
  return universe, faction
end
local function records(elog)
  local seen = {}
  local q = elog:query({ limit = 200 })
  for _, r in ipairs(q.records or q) do seen[r.t] = (seen[r.t] or 0) + 1 end
  return seen
end

-- 7a) migracia v2 -> v3 so zalohou
do
  local api, company = fakeCompany()
  local old = pstate.new("co_1")
  old.schema_version = 2
  old.stance, old.offers, old.next_offer_seq, old.quadrants, old.pending_external, old.last_station =
    nil, nil, nil, nil, nil, nil
  old.stations.st1 = { owned_since = 3, lead_days = 0, loss_days = 0 }
  old.stations.st2 = { lead_days = 2, loss_days = 0 }
  local bk = storage.newMemoryBackend()
  bk.save(pstate.KEY, old)
  local p = newPower({ inner = bk, api = api, company = company })
  local backup = bk.load(pstate.backupKey(2))
  t.check(p:isEnabled() and p.state.schema_version == pstate.SCHEMA_VERSION, "v2 state migrated to the current schema")
  t.check(backup ~= nil and backup.schema_version == 2 and backup.stations.st1.owned_since == 3,
    "backup of the v2 state saved under " .. pstate.backupKey(2))
  t.check(p.state.stations.st1.owner == "co_1" and p.state.stations.st1.tariff == 0 and p.state.stations.st2.owner == nil,
    "owned station gets the owner record and tariff 0")
  t.check(type(p.state.stance) == "table" and type(p.state.offers) == "table" and p.state.next_offer_seq == 1,
    "new tables added")
  t.check(logged("state migrated from schema 2 to " .. pstate.SCHEMA_VERSION), "migration logged")
  t.check(p:save() and bk.load(pstate.KEY).schema_version == pstate.SCHEMA_VERSION and pstate.validate(bk.load(pstate.KEY)), "migrated state saved")
  -- poskodena zaloha = migracia sa nespusti, host sa vypne (no silent corruption)
  local bad = storage.newMemoryBackend()
  bad.save(pstate.KEY, util.deepCopy(old))
  local real_save = bad.save
  bad.save = function(key, v) if key == pstate.backupKey(2) then return end return real_save(key, v) end
  local pb = newPower({ inner = bad, api = api, company = company })
  t.check(not pb:isEnabled() and bad.load(pstate.KEY).schema_version == 2, "unverified backup: no migration, power disabled")
  -- v1 -> v3: vlastnik sa doplni az pri prevzati id firmy
  local v1 = util.deepCopy(old); v1.schema_version = 1; v1.company_id = nil
  local b1 = storage.newMemoryBackend()
  b1.save(pstate.KEY, v1)
  local p1 = newPower({ inner = b1, api = api, company = company })
  t.check(p1.state.schema_version == pstate.SCHEMA_VERSION and b1.load(pstate.backupKey(1)) ~= nil, "v1 migrated with a v1 backup")
  local u1, f1 = world()
  p1:status(u1, f1, 1, { uuid = "uA" })
  t.check(p1.state.company_id == "co_1" and p1.state.stations.st1.owner == "co_1", "owner set when the company id is adopted")
end

-- 7b) hra: prevzatie (admin take), clo, prijem, riadky, reakcie
local elog = newLog()
local api, company = fakeCompany()
local power = newPower({ api = api, company = company, elog = elog, rep_ok = function() return true end })
local c = ed.buildContext({ log = log })
c.power = power
local u, f = world()
ed.universeDay(u, f, 1, c)
local now = 1
local function day(d) now = d; ed.universeDay(u, f, d, c) end
local function cmd(words, who, admin)
  return power:command(u, f, now, { uuid = who or "uA", admin = admin ~= false, words = words })
end
t.check(cmd({ "influence", "50" }).key == "power.cmd.nostation", "admin command needs the current station")
power:status(u, f, 1, { uuid = "uA", station_id = "st2" })
t.check(power.state.last_station.uA == "st2", "status remembers the member's station")
local r = cmd({ "influence", "55" })
t.check(r.key == "power.cmd.influence" and math.abs(f.influence.st2[CO] - 0.55) < 0.01, "admin influence sets 55 % at st2")
local sum = 0
for _, v in pairs(f.influence.st2) do sum = sum + v end
t.check(sum <= 1.0001, "influence row still sums to <= 1")
t.check(cmd({ "influence", "50" }, "uA", false).key == "diag.error.notAdmin", "influence is admin only")
r = cmd({ "take" })
t.check(power.state.stations.st2.owned_since == 1 and power.state.stations.st2.owner == "co_1"
  and f.power_owned and f.power_owned.st2, "admin take: owned with owner record")
local rival = nil
for fid, st in pairs(power.state.stance) do if st.grievance > 0 then rival = fid end end
t.check(rival ~= nil and power.state.stance[rival].inputs[1].k == "takeover", "takeover raises the rival's grievance")
-- clo
t.check(cmd({ "tariff", "7" }).key == "power.error.bad_tariff", "tariff must be a step")
t.check(cmd({ "tariff", "10" }, "guest").key == "power.error.not_member", "tariff for members only")
r = cmd({ "tariff", "20" })
t.check(r.key == "power.cmd.tariff" and power.state.stations.st2.tariff == 0.2, "member sets a 20 % tariff")
local rows = power:rowsFor("st2", f)
t.check(rows and rows.home and rows.home.pct == cfg.station.home_discount and #rows.home.uuids == 2, "home discount rows for members")
day(2)
local box = u.station_event_inbox.st2 or {}
local tariff_ev = nil
for _, e in ipairs(box) do if e.label == "co_tariff" then tariff_ev = e end end
t.check(tariff_ev ~= nil and math.abs(tariff_ev.magnitude - 0.1) < 1e-9, "tariff price event in the st2 inbox")
local rec2 = nil
for _, rec in ipairs(u.known_stations) do if rec.station_id == "st2" then rec2 = rec end end
t.approx(rec2.power_route_weight, 0.6, 1e-9, "convoy route weight lowered by the tariff")
local last = power.state.income_days[#power.state.income_days]
t.check(last.d == 2 and type(last.tariff) == "number", "income day records the tariff income")
do
  local refs_ok, n = true, 0
  for _, b in ipairs(company.book) do
    if b.kind == "tariff_income" or b.kind == "territory_income" then
      n = n + 1
      refs_ok = refs_ok and b.ref:match("^c:[^:]+:day:%d+$") ~= nil
    end
  end
  t.check(n > 0 and refs_ok, "tariff / territory income refs carry the company id (c:<id>:day:<d>)")
end
-- obchodnik: riadky v doruceni
local delivery = ed.prepareDelivery and ed.prepareDelivery(u, f, "st2", 2, c) or nil
if delivery ~= nil then
  t.check(delivery.power_rows and delivery.power_rows.home ~= nil, "delivery carries the company price rows")
end
-- reakcie frakcie cez admin
local target = "apex"
t.check(cmd({ "react", "nobody", "tariff" }).key == "power.cmd.nofaction", "unknown faction rejected")
r = cmd({ "react", target, "tariff" })
t.check(r.key == "power.cmd.react" and power.state.stance.apex.tariff == true, "react tariff: apex tariff on")
local apex_station = nil
for _, sid in ipairs({ "st1", "st8" }) do
  if fstate.sphereOwner(f, sid, fcfg) == "apex" then apex_station = sid end
end
if apex_station ~= nil then
  local tr = power:rowsFor(apex_station, f)
  t.check(tr and tr.tariff and tr.tariff.faction == "apex" and tr.tariff.pct == cfg.rules.tariff_pct,
    "members pay the faction tariff at apex stations")
end
r = cmd({ "react", target, "blockade" })
t.check(#power.state.pending_external == 1 and power.state.pending_external[1].kind == "blockade", "blockade queued for FIS")
day(3)
local co_bl = nil
for _, e in ipairs(fstate.activeEvents(f, 3, "blockade")) do if e.co and e.faction == "apex" then co_bl = e end end
t.check(co_bl ~= nil and co_bl.target_station == "st2", "apex blockade of st2 is a FIS blockade event")
t.check(power.state.today.raided ~= nil, "today table carries raided")
r = cmd({ "react", target, "war" })
t.check(power.state.stance.apex.war ~= nil, "react war: company at war with apex")
-- obliehanie: kratke siege_loss_days v kopii configu nepotrebne - posunieme dni
local siege_day = nil
for d = 4, 4 + cfg.takeover.siege_loss_days + 3 do
  day(d)
  if siege_day == nil and power.state.stations.st2.owned_since == nil then siege_day = d end
end
t.check(siege_day ~= nil, "station lost to the siege on day " .. tostring(siege_day))
t.check(power.state.stations.st2.owner == nil and power.state.stations.st2.tariff == 0, "lost station drops owner and tariff")
t.check((f.influence.st2[CO] or 0) <= cfg.takeover.siege_loss_to + 0.02, "company influence pushed down to the siege floor")
-- mier
r = cmd({ "react", target, "peace" })
t.check(power.state.stance.apex.war == nil and power.state.stance.apex.cooldowns.truce ~= nil, "react peace: war ended, truce")
day(20)
local still = false
for _, e in ipairs(fstate.activeEvents(f, 20, "blockade")) do if e.co and e.faction == "apex" then still = true end end
t.check(not still, "peace ends the co blockades")
-- gang
power:status(u, f, 20, { uuid = "uA", station_id = "st3" })
cmd({ "influence", "60" }); cmd({ "take" })
t.check(power.state.stations.st3.owned_since ~= nil, "second station taken")
r = cmd({ "react", "floran", "gang" })
local gang = nil
for _, a2 in ipairs(power.state.stance.floran.actions) do if a2.type == "raid" then gang = a2 end end
t.check(gang ~= nil and gang.gang ~= nil and gang.station == "st3", "react gang: raid action against st3")
local raided = 0
for d = 21, 21 + cfg.rules.hire_days + 1 do
  day(d)
  for _, l in ipairs(logs) do end
end
for _, l in ipairs(logs) do if l:find("raided st3", 1, true) then raided = raided + 1 end end
t.check(raided > 0 and raided <= cfg.rules.hire_days, "hired gang raided st3 on " .. raided .. " days")
-- pakt, aliancia, ustup
r = cmd({ "react", "human", "pact" })
local offer = power.state.offers[#power.state.offers]
t.check(offer ~= nil and offer.kind == "pact" and offer.faction == "human", "react pact: pact offer open")
t.check(cmd({ "accept", "of_999" }).key == "power.error.no_offer", "unknown offer rejected")
r = cmd({ "accept", offer.id })
t.check(r.key == "power.cmd.offer" and power.state.stance.human.pact ~= nil and #power.state.offers == 0, "pact accepted")
r = cmd({ "react", "hylotl", "alliance" })
offer = power.state.offers[#power.state.offers]
t.check(offer.kind == "alliance", "alliance offer open")
r = cmd({ "decline", offer.id })
t.check(power.state.stance.hylotl.alliance == nil and #power.state.offers == 0, "alliance declined")
r = cmd({ "react", "floran", "withdraw" })
local wd = nil
for _, a2 in ipairs(power.state.stance.floran.actions) do if a2.type == "withdraw" then wd = a2 end end
t.check(wd ~= nil, "react withdraw: withdraw action")
local day_now = 21 + cfg.rules.hire_days + 2
local before_w = 0
for _, row in pairs(f.influence) do before_w = before_w + (row.floran or 0) end
day(day_now)
day(day_now + 1)
local after_w = 0
for _, row in pairs(f.influence) do after_w = after_w + (row.floran or 0) end
t.check(after_w < before_w or before_w == 0, "withdrawing faction loses influence in the quadrant")
-- zrada: prevzatie stanice frakcie s paktom
power.state.stance.human.pact = { since = 1 }
local human_st = nil
for _, sid in ipairs({ "st5", "st6" }) do if (f.influence[sid] or {}).human then human_st = sid end end
power:status(u, f, day_now + 1, { uuid = "uA", station_id = human_st or "st5" })
cmd({ "take" })
if human_st ~= nil then
  t.check(power.state.stance.human.pact == nil and power.state.stance.human.inputs[#power.state.stance.human.inputs].k == "takeover",
    "taking a pact partner's station breaks the pact")
end
-- dennik
local seen = records(elog)
for _, tname in ipairs({ "faction.co_tariff", "faction.co_blockade", "faction.co_war", "faction.co_peace",
    "faction.co_hired_gang", "faction.co_raid", "faction.co_submit", "faction.co_alliance_offer", "faction.co_withdraw",
    "power.tariff_set", "power.station_lost_siege", "power.pact_accepted" }) do
  t.check((seen[tname] or 0) >= 1, "journal has " .. tname)
end
-- stav sa da ulozit a validuje
t.check(power:save() and pstate.validate(power.state), "P1 state saves and validates")
-- status + pohlad
local st_reply = power:status(u, f, day_now + 1, { uuid = "uA" })
t.check(type(st_reply.stance) == "table" and #st_reply.stance >= 1, "status carries faction stance rows")
i18n.load("en")
local v = view.build(st_reply, i18n.t, function(id) return id end)
local has_faction = false
for _, l in ipairs(v.rows) do if l.section == "faction" then has_faction = true end end
t.check(has_faction, "territory view lists faction stance rows")
-- citatelne mena stanic (nikdy surova id) a dalsi krok reakcie frakcie
local RAW = "CelestialWorld_-892964345_-59075223_-284841483_1"
local short = view.shortStation(RAW, i18n.t)
t.check(not short:find("CelestialWorld", 1, true) and short:find("1", 1, true) ~= nil, "raw world id becomes a short label: " .. short)
t.check(view.stationLabel({ station_id = RAW, name = RAW }, i18n.t, function(id) return id end) == short
  and view.stationLabel({ station_id = RAW, name = RAW:sub(1, 40) }, i18n.t, function() return "Kessel" end) == "Kessel"
  and view.stationLabel({ station_id = RAW, name = "Fenrir Hub" }, i18n.t, nil) == "Fenrir Hub"
  and not view.stationLabel({ station_id = "ClientShipWorld:abcdef1234567890", name = "ClientShipWorld:abcdef1234567890" },
    i18n.t, nil):find("ClientShipWorld", 1, true), "station label: server name > pane resolver > short form")
local pc = SB2_TEST_CONFIGS["/configs/sb2_power.config"]
local calm = view.stanceRow({ faction = "human", grievance = 0.30, actions = {}, inputs = {} }, i18n.t, function(id) return id end,
  { T = i18n.t, colors = { muted = "b9b5b2", neutral = "b9b5b2", warn = "ffb42f", bad = "ff6056", good = "9be3d6" }, cfg = pc })
t.check(calm.info:find(i18n.t("power.action.TARIFF_CO"), 1, true) ~= nil and calm.info:find("50", 1, true) ~= nil
  and #calm.bar.ticks == 4 and calm.detail:find("\n", 1, true) ~= nil,
  "stance row explains what the faction may do now and the next reaction with its threshold")
local sr = cmd({})
t.check(sr.key == "power.cmd.status" and #sr.params == 7, "/sb2 power status reply")
t.check(i18n.t(sr.key, (table.unpack or unpack)(sr.params)):find("Stardust", 1, true) ~= nil, "status text renders")

-- 8) /sb2 power parse
local req = diag.parse({ "power", "react", "Apex", "war" })
t.check(req.sub == "power" and req.words[1] == "react" and req.words[2] == "apex" and diag.ROUTE.power == "universe",
  "/sb2 power parses words")
t.check(diag.parse({ "power", string.rep("x", 40) }) == nil, "overlong word rejected")

-- 9) determinizmus: dva rovnake behy = rovnaky stav
local function sim()
  local el = newLog()
  local a3, co3 = fakeCompany()
  local p3 = newPower({ api = a3, company = co3, elog = el, rep_ok = function() return true end })
  local c3 = ed.buildContext({ log = log })
  c3.power = p3
  local u3, f3 = world()
  ed.universeDay(u3, f3, 1, c3)
  p3:status(u3, f3, 1, { uuid = "uA", station_id = "st4" })
  p3:command(u3, f3, 1, { uuid = "uA", admin = true, words = { "take" } })
  p3:command(u3, f3, 1, { uuid = "uA", admin = true, words = { "grievance", "floran", "70" } })
  for d = 2, 30 do ed.universeDay(u3, f3, d, c3) end
  return p3.state, f3, co3.balance
end
local s1, fa, b1 = sim()
local s2, fb, b2 = sim()
local function same(x, y)
  if type(x) ~= "table" or type(y) ~= "table" then return x == y end
  for k, val in pairs(x) do if not same(val, y[k]) then return false end end
  for k in pairs(y) do if x[k] == nil then return false end end
  return true
end
t.check(same(s1, s2) and same(fa, fb) and b1 == b2, "same seed and inputs: identical power state, factions and fund")
t.check(s1.stance.floran ~= nil and s1.stance.floran.last_rule ~= nil, "rules evaluated for the aggrieved faction ("
  .. tostring(s1.stance.floran and s1.stance.floran.last_rule) .. ")")

-- 10) review 5: admin id po restarte, pad medzi commitom dna a ulozenim stavu mocnosti, migracia v3 -> v4
do
  -- v3 -> v4 so zalohou
  local api3, co3 = fakeCompany()
  local old = pstate.new("co_1")
  old.schema_version, old.admin_seq = 3, nil
  local bk3 = storage.newMemoryBackend()
  bk3.save(pstate.KEY, old)
  local p3 = newPower({ inner = bk3, api = api3, company = co3 })
  t.check(p3:isEnabled() and p3.state.schema_version == 4 and p3.state.admin_seq == 0 and p3.state.before_day == nil
    and bk3.load(pstate.backupKey(3)) ~= nil and bk3.load(pstate.backupKey(3)).schema_version == 3,
    "v3 state migrated to v4 (admin_seq 0, before_day unknown) with a v3 backup")
  local bad = pstate.new("co_1"); bad.admin_seq = "x"
  t.expectError(function() pstate.validate(bad) end, "admin_seq", "admin_seq must be a number")

  -- admin prikaz po restarte v ten isty den: id sa neopakuje (FIS dedupe by ho zahodil)
  local a, co = fakeCompany()
  local bk = storage.newMemoryBackend()
  local uu, ff = world()
  local p = newPower({ inner = bk, api = a, company = co })
  p:status(uu, ff, 1, { uuid = "uA", station_id = "st2" })
  local r1 = p:command(uu, ff, 1, { uuid = "uA", admin = true, words = { "influence", "40" } })
  t.check(r1.key == "power.cmd.influence" and p:save(), "admin influence before the restart")
  local q = newPower({ inner = bk, api = a, company = co })
  local r2 = q:command(uu, ff, 1, { uuid = "uA", admin = true, words = { "influence", "30" } })
  t.check(r2.key == "power.cmd.influence" and math.abs(ff.influence.st2[CO] - 0.30) < 0.01,
    "the first admin command after a restart on the same day is applied (id " .. tostring(q.state.admin_seq) .. ")")
  -- ak by sa id predsa zopakovalo, odpoved je chyba, nie uspech
  q.state.admin_seq = 0
  local before = ff.influence.st2[CO]
  local r3 = q:command(uu, ff, 1, { uuid = "uA", admin = true, words = { "influence", "70" } })
  t.check(r3.key == "power.cmd.duplicate" and ff.influence.st2[CO] == before and logged("was already applied"),
    "a deduplicated admin report replies with an error and changes nothing")

  -- pad po ulozeni faction state, pred ulozenim stavu mocnosti
  local function run(crash)
    local ac, cc2 = fakeCompany()
    local store = storage.newMemoryBackend()
    local pw = newPower({ inner = store, api = ac, company = cc2, rep_ok = function() return true end })
    local cx = ed.buildContext({ log = log })
    cx.power = pw
    local u2, f2 = world()
    ed.universeDay(u2, f2, 1, cx)
    pw:status(u2, f2, 1, { uuid = "uA", station_id = "st2" })
    pw:command(u2, f2, 1, { uuid = "uA", admin = true, words = { "take" } })
    local victim = nil
    for _, fid in ipairs(util.sortedKeys(f2.influence.st2)) do if fid ~= CO and victim == nil then victim = fid end end
    pw.state.pending_external[#pw.state.pending_external + 1] = { kind = "delta", faction = victim, station_id = "st2",
      delta = -0.2 }
    pw.dirty = true
    pw:save()
    ed.universeDay(u2, f2, 2, cx)  -- spotrebuje pending_external, faction state "ulozeny" s dnom 2
    if not crash then pw:save() end
    local pr = newPower({ inner = store, api = ac, company = cc2, rep_ok = function() return true end })
    local dropped = pr:reconcile(f2)
    local seen = nil
    local real = pr.beforeFaction
    pr.beforeFaction = function(self, d, uni, fs)
      local ext = real(self, d, uni, fs)
      seen = 0
      for _, rep in ipairs(ext and ext.reports or {}) do
        for _, dl in ipairs(rep.influence_deltas or {}) do
          if dl.faction == victim and dl.station_id == "st2" and dl.delta == -0.2 then seen = seen + 1 end
        end
      end
      return ext
    end
    cx.power = pr
    ed.universeDay(u2, f2, 3, cx)
    return dropped, seen, pr
  end
  local d_ok, seen_ok, p_ok = run(false)
  local d_crash, seen_crash, p_crash = run(true)
  t.check(d_ok == false and seen_ok == 0 and p_ok.state.before_day == 3, "no crash: nothing to reconcile")
  t.check(d_crash == true and seen_crash == 0 and logged("were already applied by the factions and are dropped"),
    "crash window: yesterday's pending adjustments are dropped, not applied twice")
  t.check(p_crash.state.before_day == 3, "before_day follows the day step")
end

-- 11) obliehanie: dve blokady, prva (podla id) od frakcie v mieri, druha od frakcie vo vojne s firmou
do
  local a, co = fakeCompany()
  local pw = newPower({ api = a, company = co, rep_ok = function() return true end })
  local cx = ed.buildContext({ log = log })
  cx.power = pw
  local u2, f2 = world()
  ed.universeDay(u2, f2, 1, cx)
  pw:status(u2, f2, 1, { uuid = "uA", station_id = "st2" })
  pw:command(u2, f2, 1, { uuid = "uA", admin = true, words = { "take" } })
  pw:command(u2, f2, 1, { uuid = "uA", admin = true, words = { "react", "apex", "war" } })
  t.check(pw.state.stance.apex and pw.state.stance.apex.war ~= nil and (pw.state.stance.floran == nil
    or pw.state.stance.floran.war == nil), "apex at war with the company, floran not")
  fstate.addEvent(f2, { type = "blockade", faction = "floran", target_station = "st2", started_day = 1, expires_day = 99 })
  fstate.addEvent(f2, { type = "blockade", faction = "apex", target_station = "st2", started_day = 1, expires_day = 99 })
  ed.universeDay(u2, f2, 2, cx)
  ed.universeDay(u2, f2, 3, cx)
  t.check(pw.state.stations.st2.owned_since ~= nil and pw.state.stations.st2.siege_days == 2,
    "siege counts a blockader at war even when an earlier blockade is by a faction at peace (siege days "
    .. tostring(pw.state.stations.st2.siege_days) .. ")")
end

t.finish()
