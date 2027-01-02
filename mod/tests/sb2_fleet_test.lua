-- mod/tests/sb2_fleet_test.lua – flotila firmy, faza P2 (docs/player-power.md 9, 10, 15, 16.4): config, stav a fail-closed
-- nacitanie, matematika rozkazov (priklad 74/17/9), deterministicky hod, nasledky a pravidla strat, nakup / predaj / oprava,
-- posadka a dostojnici, udrzba cez knihu (idempotentne ref), dezercia, zaloha, kazdy rozkaz a jeho ucinok, kryt konvoja,
-- admin prikazy, texty pultu a radio.
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local util = require("sb2_util")
local storage = require("sb2_storage")
local ed = require("sb2_economy_day")
local tflow = require("sb2_trade_flow")
local fstate = require("sb2_faction_state")
local risk = require("sb2_convoy_risk")
local sbconfig = require("sb2_config")
local pcfg_m = require("sb2_power_config")
local host_m = require("sb2_power_host")
local fcfg_m = require("sb2_fleet_config")
local fst = require("sb2_fleet_state")
local ord = require("sb2_fleet_orders")
local fview = require("sb2_fleet_view")
local fradio = require("sb2_fleet_radio")
local elog_m = require("sb2_event_log")
local i18n = require("sb2_i18n")

local logs = {}
local function log(m, level) logs[#logs + 1] = (level or "info") .. ": " .. tostring(m) end
local function logged(needle)
  for _, l in ipairs(logs) do if l:find(needle, 1, true) then return true end end
  return false
end
local ctx = ed.buildContext({ log = log })
local fcfg = ctx.factions
local pcfg = pcfg_m.load()
local CO = fstate.POWER_ID
local TIERS = {}
for i, x in ipairs(pcfg.tiers) do TIERS[i] = x.id end
local shipped = sbconfig.load(fcfg_m.PATH)

-- 1) config
t.check(fcfg_m.validate(util.deepCopy(shipped), TIERS), "shipped fleet config validates")
t.check(shipped.slots.guild == 2 and shipped.slots.firm == 3 and shipped.slots.concern == 5 and shipped.slots.power == 8
  and shipped.slots.dominant == 12 and shipped.slots.hegemon == 15, "slots per tier 2/3/5/8/12/15 (9.1)")
local function broken(fn, pat, label)
  local c = util.deepCopy(shipped); fn(c)
  t.expectError(function() fcfg_m.validate(c, TIERS) end, pat, label)
end
broken(function(c) c.slots.firm = 1 end, "slots", "slots must not decrease with the tier")
broken(function(c) c.slots.emperor = 20 end, "emperor", "unknown tier in slots rejected")
broken(function(c) c.types.patrol.slot = 0.7 end, "types.patrol.slot", "slot must be 0.5 or 1")
broken(function(c) c.types.escort.crew = { 10, 6 } end, "types.escort.crew", "full crew below minimum rejected")
broken(function(c) c.types.heavy.role_mult.dance = 2 end, "role_mult.dance", "role multiplier only for known orders")
broken(function(c) c.orders.types.escort = nil end, "orders.types.escort", "every order type must be configured")
broken(function(c) c.officers.roles.pilot = {} end, "pilot", "unknown officer role rejected")
broken(function(c) c.crew.xp_levels = { 3, 3, 15 } end, "xp_levels", "xp levels must increase")
broken(function(c) c.orders.p_min = 0.99 end, "p_min", "p_min below p_max")

-- 2) matematika rozkazov (10.2): priklad z dizajnu 74/17/9
local cfg = util.deepCopy(shipped)
local odds = ord.odds(cfg, { { k = "gang", p = 0.25, s = 7.58 }, { k = "war", p = 0.12, s = 4 }, { k = "blockade", p = 0.15, s = 4 } }, 10.60)
t.approx(odds.p_enc, 1 - 0.75 * 0.88 * 0.85, 1e-9, "encounter = 1 - product of (1 - p)")
t.approx(odds.s_threat, 7.58 + 0.25 * 8, 1e-9, "threat = main + 0.25 x the others")
t.approx(odds.p_win, 1 / (1 + math.exp(-(10.60 - 9.58) / 3)), 1e-9, "win chance = logistic((S_fleet - S_threat) / k)")
t.check(math.floor(odds.ok * 100 + 0.5) == 74 and math.floor(odds.damaged * 100 + 0.5) == 17
  and math.floor(odds.lost * 100 + 0.5) == 9, "design example gives 74 / 17 / 9 %")
t.approx(odds.ok + odds.damaged + odds.lost, 1, 1e-12, "outcomes sum to 1")
t.check(odds.main.k == "gang", "main source = biggest probability")
local calm = ord.odds(cfg, {}, 5)
t.check(calm.p_enc == 0 and calm.ok == 1 and calm.lost == 0, "no source = certain ok")
local capped = ord.odds(cfg, { { k = "war", p = 0.99, s = 100 } }, 0)
t.check(capped.p_enc == cfg.orders.max_encounter and math.abs(capped.p_win - cfg.orders.p_min) < 1e-12,
  "encounter capped at max_encounter, win chance floored at p_min")
local forced = ord.odds(cfg, { { k = "station_defense", p = 1, tier = 3, share = 0.5 } }, 30, true)
t.check(forced.p_enc == 1 and math.abs(forced.s_threat - (2 + 1.5 * 3 + 6 * 0.5)) < 1e-9, "blockade: contact always, station defence threat")
t.approx(ord.threatOf(cfg, { k = "gang", strength = 0.5 }), 2 + 6 * 0.5, 1e-9, "gang threat 2 + 6 x strength")
t.approx(ord.threatOf(cfg, { k = "war", aggression = 0.5 }), 3.25, 1e-9, "war threat 3 + 0.5 x aggression")
-- sila lode
local esc = { id = "a", type = "escort", crew = 10, xp = 0, condition = 100 }
t.approx(ord.shipStrength(cfg, esc, "escort"), 3.0 * 1.2, 1e-9, "full crew escort frigate on escort: 3.0 x role 1.2")
esc.crew = 6
t.approx(ord.shipStrength(cfg, esc, "patrol"), 3.0 * 0.6, 1e-9, "minimum crew = x0.6")
esc.crew = 5
t.check(ord.shipStrength(cfg, esc, "patrol") == 0, "under minimum crew = no strength")
esc.crew, esc.xp, esc.condition = 10, 8, 40
t.approx(ord.shipStrength(cfg, esc, "haul"), 3.0 * (1 + 0.1 * 2) * (0.5 + 0.4), 1e-9, "veteran level 2 and weak hull")
esc.condition, esc.xp, esc.officer = 100, 0, { role = "soldier" }
t.approx(ord.shipStrength(cfg, esc, "haul"), 3.0 * 1.15, 1e-9, "soldier officer x1.15")
local sf, _, m = ord.fleetStrength(cfg, { esc, { id = "b", type = "patrol", crew = 5, xp = 0, condition = 100,
  officer = { role = "captain" } } }, "patrol", { ally = true, own_quadrant = true })
t.approx(sf, (3.0 * 1.15 + 1.8 * 1.25) * 1.05 * 1.25 * 1.2, 1e-9, "order strength: captain, ally, own quadrant patrol")
t.check(m.captain == 1.05 and m.ally == 1.25 and m.quadrant == 1.2, "order multipliers reported for reasons")
t.check(ord.travelDays(cfg, 1.5, 0.7, 2) == 0 and ord.travelDays(cfg, 9, 0.8, 2) == 3, "travel: 0 nearby, ceil(dist / (4 x speed))")
local rc, rd = ord.repairCost(cfg, { condition = 60 }, 28000)
t.check(rc == 3360 and rd == 1, "repair 40 points = 30 % x price x 40 % in 1 day")
t.approx(ord.upkeep(cfg, { type = "escort", crew = 10, status = "idle" }), 180 + 100, 1e-9, "upkeep = hull + crew wages")
t.approx(ord.upkeep(cfg, { type = "escort", crew = 10, status = "reserve" }), 280 * 0.25, 1e-9, "reserve costs 1/4")
t.approx(ord.upkeep(cfg, { type = "escort", crew = 10, status = "idle", officer = { role = "engineer" } }), 180 * 0.85 + 100 + 40,
  1e-9, "engineer -15 % hull, officer wage")

-- 3) deterministicky hod s rozdelenim podla sanci
local o1 = ord.odds(cfg, { { k = "gang", p = 0.6, s = 6 } }, 5)
t.check(ord.roll(cfg, "seed", "or_1", 5, o1) == ord.roll(cfg, "seed", "or_1", 5, o1), "same seed, order and day = same result")
local n, got = 3000, { ok = 0, damaged = 0, lost = 0 }
for i = 1, n do
  local res = ord.roll(cfg, "seed", "or_" .. i, 7, o1)
  got[res] = got[res] + 1
end
t.approx(got.ok / n, o1.ok, 0.03, "rolled share of ok matches the odds")
t.approx(got.damaged / n, o1.damaged, 0.03, "rolled share of damaged matches the odds")
t.approx(got.lost / n, o1.lost, 0.03, "rolled share of lost matches the odds")
local contacts = 0
for i = 1, 500 do
  local _, contact = ord.roll(cfg, "seed", "or_" .. i, 9, calm)
  if contact then contacts = contacts + 1 end
end
t.check(contacts == 0, "no threat = never a contact")

-- 4) nasledky a straty (9.3, 9.4)
local ships = { { id = "a", type = "escort", crew = 10, condition = 100 }, { id = "b", type = "patrol", crew = 5, condition = 60 } }
local r = ord.applyResult(cfg, ships, "damaged")
t.check(ships[1].condition == 75 and ships[2].condition == 35 and ships[1].crew == 9 and ships[2].crew == 4 and r.hit == nil,
  "damaged: -25 hull and -10 % crew on every ship")
r = ord.applyResult(cfg, ships, "lost")
t.check(r.hit == "b" and ships[2].condition == 0 and #r.wrecked == 1 and r.wrecked[1] == "b" and ships[1].condition == 50,
  "lost: the weakest ship -70 (wreck at 0), the others -25")
local mech = { { id = "m", type = "escort", crew = 10, condition = 100, officer = { role = "mechanic" } } }
ord.applyResult(cfg, mech, "damaged")
t.check(mech[1].condition == 80, "mechanic -20 % damage")
local med = { { id = "d", type = "escort", crew = 10, condition = 100, officer = { role = "medic" } } }
ord.applyResult(cfg, med, "lost")
t.check(med[1].crew == 8 and med[1].condition == 30, "medic halves crew losses (40 % -> 20 %)")
t.check(#ord.applyResult(cfg, ships, "ok").wrecked == 0 and ships[1].condition == 50, "ok changes nothing")

-- 5) stav
local s0 = fst.new("co_1")
t.check(fst.validate(s0), "new fleet state validates")
local bad = util.deepCopy(s0); bad.ships.sh_1 = { type = "escort" }
t.expectError(function() fst.validate(bad) end, "sh_1", "malformed ship rejected")
bad = util.deepCopy(s0)
bad.ships.sh_1 = { type = "escort", name = "X", status = "order", location = "st1", condition = 100, crew = 6, xp = 0, seq = 1,
  order = "or_9" }
t.expectError(function() fst.validate(bad) end, "missing order", "ship on a missing order rejected")
bad = util.deepCopy(s0); bad.schema_version = 2
t.expectError(function() fst.validate(bad) end, "schema_version", "newer schema rejected")

-- 6) host s fake firmou
local function fakeCompany(balance)
  local members = { uA = true, uB = true }
  local api = {
    exists = function(s) return s.founded == true end,
    id = function() return CO end,
    realId = function(s) return s.id or "co_1" end,
    name = function() return "Stardust" end,
    members = function() return { "uA", "uB" } end,
    isMember = function(_, uuid) return members[uuid] == true end,
  }
  local host = { state = { founded = true, balances = { pool = balance or 1000000 } }, refs = {}, book = {} }
  local function book(self, sign, amount, kind, ref)
    if type(amount) ~= "number" or amount < 1 or amount ~= math.floor(amount) or #ref > 96 then return false, "bad_request" end
    local key = kind .. "|" .. ref
    if self.refs[key] ~= nil then
      if self.refs[key] ~= sign * amount then return false, "ref_conflict" end
      return true, nil, "duplicate"
    end
    if self.state.balances.pool + sign * amount < 0 then return false, "insufficient" end
    self.refs[key] = sign * amount
    self.state.balances.pool = self.state.balances.pool + sign * amount
    self.book[#self.book + 1] = { amount = sign * amount, kind = kind, ref = ref }
    return true
  end
  function host:getState() return self.state end
  function host:credit(x, kind, ref) return book(self, 1, x, kind, ref) end
  function host:debit(x, kind, ref) return book(self, -1, x, kind, ref) end
  return api, host
end
local function rows(company, kind)
  local out = {}
  for _, b in ipairs(company.book) do if b.kind == kind then out[#out + 1] = b end end
  return out
end
local function newLog()
  local l = elog_m.new({ backend = storage.newMemoryBackend(), types = elog_m.loadTypes(), cfg = elog_m.loadConfig(),
    limits = elog_m.loadConfig().own, mode = "own", log = log, strict = true })
  l:open("uid")
  return l
end
local function testCfg(fn)
  local c = util.deepCopy(shipped)
  -- power tier ostava v teste guild (bez stanic): sloty a urovne otvorene, aby sa dali skusat vsetky typy
  for _, id in ipairs(TIERS) do c.slots[id] = 10 end
  for _, x in pairs(c.types) do x.min_tier = "guild" end
  for _, x in pairs(c.orders.types) do x.min_tier = "guild" end
  c.orders.max_active_blockades.guild = 1
  if fn then fn(c) end
  return c
end
local function newPower(opts)
  local h = host_m.new({ inner = opts.inner or storage.newMemoryBackend(), cfg = pcfg, factions = fcfg,
    chain_rules = ctx.chain_rules, log = log, company_api = opts.api,
    get_log = function() return opts.elog end, get_contracts = function() return nil end,
    get_company_host = function() return opts.company end, categories = ctx.tags.tracked_fu_tags,
    base_price = function() return 40 end, rep_ok = function() return true end,
    fleet_cfg = opts.fleet_cfg ~= false and (opts.fleet_cfg or testCfg()) or nil })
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

-- 6a) fail-closed nacitanie
do
  local api, company = fakeCompany()
  local bk = storage.newMemoryBackend()
  local newer = fst.new("co_1"); newer.schema_version = 9
  bk.save(fst.KEY, newer)
  local p = newPower({ inner = bk, api = api, company = company })
  t.check(p:isEnabled() and p:fleet() == nil and bk.load(fst.KEY).schema_version == 9,
    "newer fleet schema: fleet off, power on, stored state untouched")
  t.check(logged("P2 fleet disabled this session"), "fleet disable logged")
  p:save()
  t.check(bk.load(fst.KEY).schema_version == 9, "power save does not overwrite the unknown fleet state")
  local bk2 = storage.newMemoryBackend()
  bk2.save(fst.KEY, { schema_version = 1, ships = "x" })
  t.check(newPower({ inner = bk2, api = api, company = company }):fleet() == nil, "corrupt fleet state: fleet off")
  local bk3 = storage.newMemoryBackend()
  local p3 = newPower({ inner = bk3, api = api, company = company })
  t.check(p3:fleet() ~= nil and bk3.load(fst.KEY) == nil, "absent key: new empty fleet (nothing written until a change)")
  local off = testCfg(function(c) c.enabled = false end)
  t.check(newPower({ api = api, company = company, fleet_cfg = off }):fleet() == nil, "enabled=false: no fleet")
  local broken_cfg = testCfg(function(c) c.slots = nil end)
  local pb = newPower({ api = api, company = company, fleet_cfg = broken_cfg })
  t.check(pb:isEnabled() and pb:fleet() == nil and logged("P2 fleet not available"), "bad fleet config: power keeps running")
end

-- 6b) hra
local elog = newLog()
local api, company = fakeCompany(500000)
local power = newPower({ api = api, company = company, elog = elog })
local fleet = power:fleet()
local co = { api = api, state = company.state, host = company, exists = true }
local c = ed.buildContext({ log = log })
c.power = power
local u, f = world()
power.state.tiers_known.st1 = 4   -- lodenica (tier >= 4)
power.state.tiers_known.st2 = 3   -- dostojnici (tier >= 3), bez lodenice
ed.universeDay(u, f, 1, c)
local now = 1
local function day(d) now = d; ed.universeDay(u, f, d, c) end
local seq = 0
local function msg(kind, args, who)
  seq = seq + 1
  args.v, args.uuid = 1, args.uuid or who or "uA"
  if args.op_id == nil and kind ~= "list" and kind ~= "preview" then args.op_id = "op" .. seq end
  return power:fleetMessage(kind, u, f, now, args)
end

-- nakup
local r = msg("buy", { type = "escort", world_id = "st1" }, "uZ")
t.check(not r.ok and r.reason == "not_member", "non-member cannot buy")
r = msg("buy", { type = "escort", world_id = "st2" })
t.check(not r.ok and r.reason == "no_shipyard", "no shipyard at a small station without refinery or factory")
r = msg("buy", { type = "escort", world_id = "nowhere" })
t.check(not r.ok and r.reason == "no_station", "unknown station refused")
local bal0 = company.state.balances.pool
r = msg("buy", { type = "escort", world_id = "st1", op_id = "buy-1" })
t.check(r.ok and r.ship_id == "sh_1" and r.ready_day == 1 + shipped.types.escort.build_days, "escort frigate bought at a shipyard")
local buy_rows = rows(company, "ship_buy")
t.check(#buy_rows == 1 and -buy_rows[1].amount == r.px and company.state.balances.pool == bal0 - r.px, "purchase booked as ship_buy")
local again = msg("buy", { type = "escort", world_id = "st1", op_id = "buy-1" })
t.check(again.ok and again.ship_id == "sh_1" and #rows(company, "ship_buy") == 1, "same op_id replays, no second purchase")
t.check(fleet.state.ships.sh_1.status == "building" and fleet.state.ships.sh_1.crew == shipped.types.escort.crew[1],
  "new ship in the yard with minimum crew")
-- cena: kovy a vlastna stanica
local rec1 = nil
for _, rec in ipairs(u.known_stations) do if rec.station_id == "st1" then rec1 = rec end end
rec1.category_snapshot = rec1.category_snapshot or {}
rec1.category_snapshot.refined_metal = 0.5
local px_scarce = fleet:price("patrol", rec1)
rec1.category_snapshot.refined_metal = 2
local px_rich = fleet:price("patrol", rec1)
t.check(px_scarce > shipped.types.patrol.price and px_rich < shipped.types.patrol.price
  and px_scarce <= math.floor(shipped.types.patrol.price * shipped.shipyard.price_max + 0.5), "ship price follows metal availability, clamped")
rec1.category_snapshot.refined_metal = 1
local poor_api, poor = fakeCompany(100)
local r_poor = fleet:message("buy", u, f, now, { v = 1, op_id = "p1", uuid = "uA", type = "heavy", world_id = "st1" },
  { api = poor_api, state = poor.state, host = poor, exists = true })
t.check(not r_poor.ok and r_poor.reason == "insufficient" and #poor.book == 0, "not enough money: refused, nothing booked")
fleet.state.company_id = "co_1"

-- posadka a dostojnik
r = msg("ship", { ship_id = "sh_1", action = "crew" })
t.check(r.ok and r.count == 4 and fleet.state.ships.sh_1.crew == 10 and rows(company, "crew_hire")[1].amount == -4 * shipped.crew.hire_px,
  "crew hired from the station pool to full, booked as crew_hire")
power.state.tiers_known.st1 = 2
r = msg("ship", { ship_id = "sh_1", action = "officer", role = "captain" })
t.check(not r.ok and r.reason == "station_tier", "officers only at station tier 3+ (the ship stands where it was bought)")
power.state.tiers_known.st1 = 4
r = msg("ship", { ship_id = "sh_1", action = "officer", role = "captain" })
t.check(r.ok and fleet.state.ships.sh_1.officer.role == "captain" and type(r.name) == "string", "captain hired (tier 4 station)")
r = msg("ship", { ship_id = "sh_1", action = "officer", role = "medic" })
t.check(not r.ok and r.reason == "has_officer", "one officer per ship")

-- udrzba: jeden riadok za den
day(2)
day(3)
local up = rows(company, "fleet_upkeep")
t.check(#up >= 1 and up[#up].ref == "c:co_1:day:3",
  "daily fleet upkeep booked once per day as fleet_upkeep c:<company>:day:<d> (re-founded company: new ref)")
local expect3 = math.floor(ord.upkeep(shipped, { type = "escort", crew = 10, status = "idle", officer = { role = "captain" } }) + 0.5)
t.check(-up[#up].amount == expect3, "upkeep = hull + wages + officer (" .. tostring(-up[#up].amount) .. " px)")
t.check(fleet.state.ships.sh_1.status == "idle", "ship ready after build days")
local n_up = #rows(company, "fleet_upkeep")
fleet.state.upkeep_day = nil  -- prepis ochrany: druhe volanie toho isteho dna cez knihu (ref) nezaplati znova
power:fleetAfter(3, u, f, co)
t.check(#rows(company, "fleet_upkeep") == n_up, "same day twice: ledger ref makes upkeep idempotent")

-- druha lod (naklad) a hliadka
r = msg("buy", { type = "freighter", world_id = "st1" })
local fr_id = r.ship_id
r = msg("buy", { type = "patrol", world_id = "st1" })
local pa_id = r.ship_id
msg("ship", { ship_id = pa_id, action = "crew" })
day(4)
t.check(fleet.state.ships[fr_id].status == "idle" and fleet.state.ships[pa_id].status == "idle", "freighter and patrol boat ready")

-- rozkaz: nahlad a vydanie (tolerancia sanci)
local pv = msg("preview", { type = "escort", ships = { "sh_1" }, from = "st1", to = "st3", days = 3 })
t.check(pv.ok and pv.travel == 0 and pv.start_day == now + 1 and pv.end_day == now + 3, "escort preview: on site, days")
t.check(pv.odds.p_enc == 0 and math.abs(pv.odds.ok - 1) < 1e-12, "peaceful route: no threat, certain ok")
r = msg("issue", { type = "escort", ships = { "sh_1" }, from = "st1", to = "st3", days = 3, odds = { ok = 0.5, damaged = 0.3, lost = 0.2 } })
t.check(not r.ok and r.reason == "odds_changed" and r.preview.ok, "issue with stale odds returns odds_changed with a new preview")
r = msg("issue", { type = "escort", ships = { "sh_1" }, from = "st1", to = "st3", days = 3, odds = pv.odds })
t.check(r.ok and r.order_id == "or_1", "escort order issued")
t.check(fleet.state.ships.sh_1.order == "or_1" and fleet.state.ships.sh_1.status == "order", "ship on the order")
r = msg("issue", { type = "patrol", ships = { "sh_1" }, target = "st1", days = 2, odds = pv.odds })
t.check(not r.ok and r.reason == "ship_busy", "a ship on an order cannot take another (one order per ship)")
r = msg("preview", { type = "haul", ships = { pa_id }, from = "st1", to = "st2" })
t.check(not r.ok and r.reason == "needs_cargo", "cargo run needs a freighter")
r = msg("preview", { type = "escort", ships = { fr_id }, from = "st1", to = "st2" })
t.check(not r.ok and r.reason == "needs_combat", "escort needs a combat ship")
r = msg("preview", { type = "guard", ships = { pa_id }, target = "st2" })
t.check(not r.ok and r.reason == "not_owned", "guard only at an owned station")

-- eskorta: kryt konvoja (10.1) a trade flow hook
day(5)
local o1r = fleet.state.orders.or_1
t.check(o1r.status == "active" and o1r.last_result == "ok" and o1r.days_done == 1, "escort resolved on its first day")
t.check(fleet:escortCover({ source_station = "st3", dest_station = "st1" }, 6) and
  not fleet:escortCover({ source_station = "st3", dest_station = "st2" }, 6), "escort covers its route in both directions only")
t.check(power:fleetEscortCover({ source_station = "st1", dest_station = "st3" }, 6), "power exposes the escort cover")
do
  local rcfg = risk.loadConfig()
  local orig = risk.evaluate
  risk.evaluate = function() return true, 1, { k = "war", f = "floran" } end
  local function convoys(cover)
    local uu = tflow.newUniverse("s", 0)
    uu.trade_flows = {}
    for i = 1, 2 do
      uu.trade_flows[i] = { id = "convoy_00000" .. i, source_station = "st1", dest_station = "st3", faction = "apex",
        category = "ore", items = { ironore = 60 }, depart_day = 10, arrive_day = 12, magnitude = 0.12, status = "departed",
        arrival_deferred = true, risk = { p = 1, src = { { k = "war", f = "floran", p = 1 } } } }
    end
    local lost = tflow.resolveArrivals(uu, 12, { cfg = ctx.tfcfg, risk_cfg = rcfg, log = log, escort_cover = cover })
    return uu, lost
  end
  local ok_e, res_e = pcall(function()
    local uu, lost = convoys(function(cv, d) return cv.dest_station == "st3" and d == 12 end)
    local _, lost2 = convoys(nil)
    return { saved = #lost == 0 and uu.trade_flows[1].escorted == true, lost_without = #lost2 }
  end)
  risk.evaluate = orig
  t.check(ok_e and res_e.saved and res_e.lost_without > 0, "trade flow: escorted convoy arrives instead of being lost "
    .. tostring(ok_e and res_e.lost_without or res_e))
end
t.check(logged("order or_1 escort -> ok"), "order resolution logged with odds")
local rep_keys = {}
for _, e in ipairs(fleet.state.reports) do rep_keys[e.k] = true end
t.check(rep_keys["fleet.report.calm"] and rep_keys["fleet.report.issued"] and rep_keys["fleet.report.bought"], "reports written")
day(6); day(7)
t.check(fleet.state.orders.or_1 == nil and fleet.state.ships.sh_1.order == nil and fleet.state.ships.sh_1.location == "st3",
  "escort ends after its days, ship at the destination")
t.check(fleet.state.order_history[#fleet.state.order_history].id == "or_1", "finished order in the history")

-- hliadka: zabrani napadu najateho gangu v kvadrante (10.1)
local q1 = power.env.sector_of and power.env.sector_of(rec1) or require("sb2_power_rules").quadrantOf(pcfg, rec1.world_coords)
r = msg("preview", { type = "patrol", ships = { pa_id }, target = "st1", days = 2 })
r = msg("issue", { type = "patrol", ships = { pa_id }, target = "st1", days = 2, odds = r.odds })
t.check(r.ok, "patrol issued")
day(8)
t.check(fleet.state.covers.patrol[q1] == true and fleet:raidBlocked("st1", q1, 8) and not fleet:raidBlocked("st1", q1, 9),
  "patrol ok covers its quadrant for that day")
-- hired gang raid stopped: owned station in the quadrant, raid action active today
power.state.stations.st1 = { owned_since = 1, lead_days = 0, loss_days = 0, owner = "co_1", tariff = 0 }
t.check(power:fleetRaidBlocked("st1", q1, 8, "apex", "steel_snakes") and logged("stopped by the company fleet"),
  "power raid check asks the fleet")
power.state.stations.st1 = nil

-- preprava: cenovy event v cieli a vplyv
r = msg("preview", { type = "haul", ships = { fr_id }, from = "st1", to = "st2", days = 1 })
t.check(r.ok and r.category == "ore", "cargo run picks the first export of the source")
r = msg("issue", { type = "haul", ships = { fr_id }, from = "st1", to = "st2", days = 1, odds = r.odds })
t.check(r.ok, "cargo run issued")
local hook_events = {}
local orig_after = power.fleetAfter
power.fleetAfter = function(self, ...)
  local ev = orig_after(self, ...)
  for _, e in ipairs(ev) do hook_events[#hook_events + 1] = e end
  return ev
end
day(9)
power.fleetAfter = orig_after
local haul_ev = nil
for _, e in ipairs(hook_events) do if e.label == "co_haul" then haul_ev = e end end
t.check(haul_ev ~= nil and haul_ev.station_id == "st2" and haul_ev.magnitude < 0 and haul_ev.categories[1] == "ore"
  and haul_ev.reason.key == "reason.power_haul", "cargo run: negative price event at the destination with a reason")
t.check((f.influence.st2 and f.influence.st2[CO] or 0) > 0, "cargo run adds company influence at the destination")

-- straz na vlastnej stanici: prelomi blokadu po 2 dnoch ok
power.state.stations.st3 = { owned_since = 1, lead_days = 0, loss_days = 0, owner = "co_1", tariff = 0 }
fstate.addEvent = fstate.addEvent
f.events[#f.events + 1] = { id = "ev_test_bl", type = "blockade", faction = "floran", target_station = "st3", co = true,
  started_day = 9, expires_day = 30 }
r = msg("preview", { type = "guard", ships = { "sh_1" }, target = "st3" })
t.check(r.ok and r.odds.p_enc > 0, "guard under blockade sees the blockade as a threat")
r = msg("issue", { type = "guard", ships = { "sh_1" }, target = "st3", odds = r.odds })
t.check(r.ok, "guard issued")
local guard_ok = false
for d = 10, 16 do
  day(d)
  local gr = fleet:guardAt("st3")
  if gr == "ok" then guard_ok = true end
  if power.state.pending_external[1] and power.state.pending_external[1].kind == "end_blockade" then break end
end
local last_r, defence = fleet:guardAt("st3")
t.check(guard_ok and (defence == shipped.effects.guard_defence or last_r ~= "ok"), "guard API: last result and defence points")

-- blokada: potvrdenie vojny, krivda, cenovy event, A1 API
fleet.state.ships.sh_1.condition = 100
for oid, o in pairs(fleet.state.orders) do
  if o.type == "guard" then
    for _, sid in ipairs(o.ships) do fleet.state.ships[sid].order, fleet.state.ships[sid].status = nil, "idle" end
    fleet.state.orders[oid] = nil
  end
end
r = msg("buy", { type = "heavy", world_id = "st1" })
local hv = r.ship_id
msg("ship", { ship_id = hv, action = "crew" })
msg("ship", { ship_id = hv, action = "crew" })
for d = 17, 21 do day(d) end
local target = nil
for _, sid in ipairs({ "st4", "st5", "st6", "st7", "st8" }) do
  if target == nil and fstate.sphereOwner(f, sid, fcfg) ~= nil then target = sid end
end
if target == nil then
  f.influence.st5 = { human = 0.9 }
  target = "st5"
end
local tfac = fstate.sphereOwner(f, target, fcfg)
r = msg("preview", { type = "blockade", ships = { hv }, target = target })
t.check(r.ok and r.war == true and r.faction == tfac and r.odds.p_enc == 1, "blockade preview: contact always, declares war")
local bo = r.odds
r = msg("issue", { type = "blockade", ships = { hv }, target = target, odds = bo })
t.check(not r.ok and r.reason == "confirm_war", "blockade without war needs confirmation")
local g0 = power.state.stance[tfac] and power.state.stance[tfac].grievance or 0
r = msg("issue", { type = "blockade", ships = { hv }, target = target, odds = bo, confirm_war = true })
t.check(r.ok and power.state.stance[tfac].war ~= nil, "confirmed blockade declares war (company stance)")
local bl_events = {}
power.fleetAfter = function(self, ...)
  local ev = orig_after(self, ...)
  for _, e in ipairs(ev) do bl_events[#bl_events + 1] = e end
  return ev
end
local start_b = fleet.state.orders[r.order_id].start_day
local orig_roll = ord.roll
ord.roll = function() return "ok", true end  -- ucinky blokady pri ubranenom dni (hod je testovany vyssie)
for d = 22, start_b + 1 do day(d) end
ord.roll = orig_roll
power.fleetAfter = orig_after
local bl_ev = nil
for _, e in ipairs(bl_events) do if e.label == "co_blockade" then bl_ev = e end end
t.check(bl_ev ~= nil and bl_ev.magnitude == shipped.effects.blockade_price and bl_ev.station_id == target
  and bl_ev.reason.key == "reason.power_blockade", "blockade: +30 % price event at the station with a reason")
t.check(power.state.stance[tfac].grievance > g0, "blockade counts as faction grievance")
t.check(fleet:blockadeDays(target) >= 1 and fleet:strengthAt(target) > 0, "A1 API: blockade days and fleet strength at the station")
ord.roll = function() return "lost", true end
day(start_b + 2)
ord.roll = orig_roll
t.check(fleet.state.orders[r.order_id] == nil and fleet:blockadeDays(target) == 0, "lost blockade ends the order")
t.check(fleet:blockadeDays("st1") == 0 and fleet:strengthAt("st1") == 0, "A1 API: nothing at a station without orders")

-- strata: najviac jedna za den, vrak = salvage
do
  local s_before = #rows(company, "salvage")
  local fl = fleet.state
  -- stav 40: nad hranicou `cond_return_only` (inak ich denna kontrola z rozkazu odvola), `lost` (-70) = vrak
  fl.ships.zz_1 = { type = "patrol", name = "W1", seq = 900, status = "idle", location = "st1", condition = 40, crew = 5, xp = 0 }
  fl.ships.zz_2 = { type = "patrol", name = "W2", seq = 901, status = "idle", location = "st1", condition = 40, crew = 5, xp = 0 }
  fl.orders.zo_1 = { type = "patrol", status = "active", ships = { "zz_1" }, issued_day = now, start_day = now, quadrant = "qX", label = "x" }
  fl.orders.zo_2 = { type = "patrol", status = "active", ships = { "zz_2" }, issued_day = now, start_day = now, quadrant = "qX", label = "y" }
  fl.ships.zz_1.order, fl.ships.zz_1.status = "zo_1", "order"
  fl.ships.zz_2.order, fl.ships.zz_2.status = "zo_2", "order"
  local orig_roll = ord.roll
  ord.roll = function() return "lost", true end
  local known = {}
  for _, rec in ipairs(u.known_stations) do known[rec.station_id] = rec end
  local D = now + 50
  fl.losses = { d = -1, n = 0 }
  local okb, errb = pcall(function()
    fleet:beforeFaction(D, u, f, co, {}, {})
  end)
  if not okb then print("loss test error: " .. tostring(errb)) end
  ord.roll = orig_roll
  local wrecked = (fl.ships.zz_1 == nil and 1 or 0) + (fl.ships.zz_2 == nil and 1 or 0)
  t.check(okb and wrecked == 1, "at most one ship loss per day (second lost result becomes damage)")
  t.check(#rows(company, "salvage") == s_before + 1, "wreck books 10 % salvage")
  local capped_rep = false
  for _, e in ipairs(fl.reports) do if e.k == "fleet.report.capped" then capped_rep = true end end
  t.check(capped_rep, "capped loss is reported")
  for _, id in ipairs({ "zz_1", "zz_2" }) do
    if fl.ships[id] then fl.ships[id].order, fl.ships[id].status = nil, "idle"; fl.ships[id] = nil end
  end
  fl.orders.zo_1, fl.orders.zo_2 = nil, nil
end

-- dezercia: bez penazi
do
  local papi, pco = fakeCompany(0)
  local pw = newPower({ api = papi, company = pco })
  local fl = pw:fleet()
  local uu, ff = world()
  local cc = ed.buildContext({ log = log })
  cc.power = pw
  ed.universeDay(uu, ff, 1, cc)
  local pco_co = { api = papi, state = pco.state, host = pco, exists = true }
  fl:command(uu, ff, 1, { admin = true, uuid = "uA", words = { "fleet", "give", "escort" } }, pco_co)
  local id = next(fl.state.ships)
  t.check(id ~= nil and fl.state.ships[id] ~= nil, "admin give creates a ready ship")
  for d = 2, 2 + shipped.crew.unpaid_grace_days + 1 do ed.universeDay(uu, ff, d, cc) end
  local s = fl.state.ships[id]
  t.check(s.crew < shipped.types.escort.crew[2] and (s.unpaid_days or 0) > shipped.crew.unpaid_grace_days,
    "unpaid wages: crew deserts after the grace days")
  t.check(pco.state.balances.pool >= 0 and #rows(pco, "fleet_upkeep") == 0, "empty fund: nothing booked, never negative")
end

-- zaloha: nad limit slotov
do
  local sapi, sco = fakeCompany()
  local small = testCfg(function(c) for _, id in ipairs(TIERS) do c.slots[id] = 1 end end)
  local pw = newPower({ api = sapi, company = sco, fleet_cfg = small })
  local fl = pw:fleet()
  local uu, ff = world()
  local cc = ed.buildContext({ log = log })
  cc.power = pw
  ed.universeDay(uu, ff, 1, cc)
  local sco_co = { api = sapi, state = sco.state, host = sco, exists = true }
  fl:command(uu, ff, 1, { admin = true, uuid = "uA", words = { "fleet", "give", "patrol" } }, sco_co)
  fl:command(uu, ff, 1, { admin = true, uuid = "uA", words = { "fleet", "give", "patrol" } }, sco_co)
  ed.universeDay(uu, ff, 2, cc)
  local reserve, active = 0, 0
  for _, s in pairs(fl.state.ships) do if s.status == "reserve" then reserve = reserve + 1 else active = active + 1 end end
  t.check(reserve == 1 and active == 1, "over the slot limit the newest ship goes to the reserve")
  local up = rows(sco, "fleet_upkeep")
  local full = ord.upkeep(shipped, { type = "patrol", crew = 5, status = "idle" })
  t.check(#up == 1 and -up[1].amount == math.floor(full + full * 0.25 + 0.5), "reserve ship pays 1/4 upkeep")
  -- admin peniaze a resolve
  local rr = fl:command(uu, ff, 2, { admin = true, uuid = "uA", words = { "fleet", "money", "5000" } }, sco_co)
  t.check(rr.key == "fleet.cmd.money" and #rows(sco, "admin_grant") == 1, "admin money booked as admin_grant")
  rr = fl:command(uu, ff, 2, { admin = false, uuid = "uA", words = { "fleet", "give", "heavy" } }, sco_co)
  t.check(rr.key == "diag.error.notAdmin", "admin commands need admin")
  rr = fl:command(uu, ff, 2, { admin = true, uuid = "uA", words = { "fleet", "resolve" } }, sco_co)
  t.check(rr.key == "fleet.cmd.resolve", "admin resolve answers")
  t.check(pw:command(uu, ff, 2, { uuid = "uA", admin = true, words = { "fleet" } }).key == "fleet.cmd.status",
    "/sb2 power fleet routes to the fleet status")
end

-- determinizmus: dva rovnake svety = rovnake vysledky
do
  local function run()
    local a2, c2 = fakeCompany()
    local pw = newPower({ api = a2, company = c2 })
    local fl = pw:fleet()
    local uu, ff = world()
    ff.influence.st4 = { floran = 0.5 }
    ff.factions.floran.at_war_with, ff.factions.apex.at_war_with = "apex", "floran"
    local cc = ed.buildContext({ log = log })
    cc.power = pw
    ed.universeDay(uu, ff, 1, cc)
    local cco = { api = a2, state = c2.state, host = c2, exists = true }
    fl:command(uu, ff, 1, { admin = true, uuid = "uA", words = { "fleet", "give", "patrol" } }, cco)
    local id = next(fl.state.ships)
    fl.state.ships[id].location = "st4"
    local pvw = fl:message("preview", uu, ff, 1, { v = 1, uuid = "uA", type = "patrol", ships = { id }, target = "st4", days = 7 }, cco)
    fl:message("issue", uu, ff, 1, { v = 1, uuid = "uA", op_id = "x", type = "patrol", ships = { id }, target = "st4", days = 7,
      odds = pvw.odds }, cco)
    local out = {}
    for d = 2, 9 do
      ed.universeDay(uu, ff, d, cc)
      local o = fl.state.orders.or_1
      out[#out + 1] = o and tostring(o.last_result) or "end"
    end
    return table.concat(out, ","), pvw
  end
  local a1, pv1 = run()
  local a2 = run()
  t.check(a1 == a2, "same world and orders give the same results (" .. a1 .. ")")
  t.check(pv1.ok and #pv1.sources >= 1 and pv1.odds.p_enc > 0, "war in the patrol area shows up as a threat with a reason")
end

-- ulozenie a opatovne nacitanie
do
  local bk = storage.newMemoryBackend()
  local a3, c3 = fakeCompany()
  local pw = newPower({ inner = bk, api = a3, company = c3 })
  local uu, ff = world()
  pw:fleet():command(uu, ff, 1, { admin = true, uuid = "uA", words = { "fleet", "give", "escort" } },
    { api = a3, state = c3.state, host = c3, exists = true })
  pw:save()
  local stored = bk.load(fst.KEY)
  t.check(stored ~= nil and fst.validate(stored) and next(stored.ships) ~= nil, "fleet saved under its own key")
  local pw2 = newPower({ inner = bk, api = a3, company = c3 })
  t.check(pw2:fleet() ~= nil and next(pw2:fleet().state.ships) ~= nil, "fleet reloads from storage")
end

-- texty pultu a radio
do
  local T = function(key, ...)
    i18n.load("en")
    return i18n.t(key, ...)
  end
  local m = fleet:list(u, f, now, { uuid = "uA", world_id = "st1" }, co)
  t.check(m.ok and m.member and m.here == "st1" and m.shipyard and #m.types == 4 and #m.ships >= 3, "console list model")
  local head = fview.header(T, m)
  t.check(head:find("Fund", 1, true) ~= nil and head:find("shipyard", 1, true) ~= nil, "console header text")
  for _, s in ipairs(m.ships) do
    local row = fview.shipRow(T, s)
    t.check(type(row.name) == "string" and row.type:find("fleet.type", 1, true) == nil, "ship row text for " .. s.id)
  end
  local pvt = fview.previewText(T, { ok = true, odds = odds, sources = { { k = "gang", p = 0.25, s = 7.58, id = "steel_snakes", main = true } },
    travel = 1, start_day = 5, end_day = 7, upkeep = 280 })
  t.check(pvt:find("74", 1, true) ~= nil and pvt:find("Threats", 1, true) ~= nil, "preview text shows odds and threats")
  for _, rep in ipairs(fleet.state.reports) do
    local txt = fview.reportText(T, rep)
    if txt == rep.k or txt:find("fleet.", 1, true) == 1 then t.check(false, "report text translated: " .. rep.k) end
  end
  t.check(fview.errorText(T, { reason = "cap", cap = 3 }):find("3", 1, true) ~= nil, "error text with params")
  -- radio
  local sent, props = {}, {}
  local entry = { n = 5, m = { "uA" }, r = { { n = 4, d = 1, k = "fleet.report.sold", p = { "A", 10 } }, { n = 5, d = 1, k = "fleet.report.repaired", p = { "B" } } } }
  local rd = fradio.new({ mirror_entry = function(k) return k == "fr" and entry or nil end, uuid = function() return "uA" end,
    radio = function(p) sent[#sent + 1] = p end, T = T, get_property = function(k) return props[k] end,
    set_property = function(k, v) props[k] = v end, check = 0 })
  rd:step(1)
  t.check(#sent == 0 and props[fradio.PROPERTY].u["-"] == 5, "radio: first sight does not replay old reports")
  entry = { n = 7, m = { "uA" }, r = { { n = 5, d = 1, k = "fleet.report.repaired", p = { "B" } },
    { n = 6, d = 2, k = "fleet.report.sold", p = { "C", 7 } }, { n = 7, d = 2, k = "fleet.report.repaired", p = { "D" } } } }
  rd:step(1)
  t.check(#sent == 1 and sent[1].text:find("2 fleet reports", 1, true) ~= nil, "radio merges new reports into one message")
  entry = { n = 8, m = { "uA" }, r = { { n = 8, d = 3, k = "fleet.report.repaired", p = { "E" } } } }
  rd:step(1)
  t.check(#sent == 1, "radio waits for the interval")
  rd:step(61)
  t.check(#sent == 2 and sent[2].text:find("E is repaired", 1, true) ~= nil, "radio sends after the interval")
  entry = { n = 9, m = { "uB" }, r = { { n = 9, d = 3, k = "fleet.report.repaired", p = { "F" } } } }
  rd:step(61)
  t.check(#sent == 2, "radio only for company members")
  local me = fleet:mirrorEntries()
  t.check(type(me.fr) == "table" and type(me.fr.n) == "number" and #me.fr.r <= shipped.limits.radio, "mirror entry fr for the radio")
end

-- dennik: udalosti flotily
do
  local seen = {}
  local q = elog:query({ limit = 200 })
  for _, rr in ipairs(q.records or q) do seen[rr.t] = (seen[rr.t] or 0) + 1 end
  t.check((seen["fleet.ship_bought"] or 0) >= 1, "Deník: fleet.ship_bought recorded")
  t.check(elog:isEnabled(), "event log still enabled (fleet events valid)")
end

-- 6c) skutocny host firmy v dennom kroku (ledger perf): sb2_economy_day obali krok mocnosti do Host:batch a riadky
-- dna (udrzba flotily) zapise jednym Host:commit v samostatnej jednotke
do
  local company_m, ch_m = require("sb2_company"), require("sb2_company_host")
  local mem = storage.newMemoryBackend()
  local writes = {}
  local sp = {}
  for k, v in pairs(mem) do sp[k] = v end
  sp.save = function(k, v) writes[#writes + 1] = k; mem.save(k, v) end
  local dn = 1
  local ch = ch_m.new({ inner = sp, cfg = company_m.loadConfig(), log = log, day = function() return dn end,
    clock = function() return 1000 end })
  t.check(ch:init(), "real company host for the day step")
  local cc = company_m.loadConfig()
  company_m.create(ch.state, cc, { uuid = "uA", name = "Gamma" }, { name = "Stardust", emblem = cc.emblems[1], color = cc.colors[1] },
    { day = 1, clock = 1000, events = {} })
  t.check(ch:credit(500000, "adjust", "seed", "") == true, "fund seeded")
  local p = newPower({ inner = sp, api = company_m, company = ch })
  local cx = ed.buildContext({ log = log })
  cx.power, cx.company = p, ch
  local u2, f2 = world()
  p.state.tiers_known.st1 = 4
  ed.universeDay(u2, f2, 1, cx)
  local co2 = { api = company_m, state = ch.state, host = ch, exists = true }
  p:fleet():command(u2, f2, 1, { uuid = "uA", admin = true, words = { "fleet", "give", "escort" } }, co2)
  t.check(next(p:fleet().state.ships) ~= nil, "ship given")
  local pool = ch.state.balances.pool
  for i = #writes, 1, -1 do writes[i] = nil end
  dn = 2
  ed.universeDay(u2, f2, 2, cx)
  local row = nil
  for _, r in ipairs(ch.state.ledger.open) do if r.t == "fleet_upkeep" and r.ref:match(":day:2$") then row = r end end
  local company_writes = 0
  for _, k in ipairs(writes) do if k == company_m.KEY then company_writes = company_writes + 1 end end
  t.check(row ~= nil and ch.state.balances.pool == pool + row.px and not ch.pending and company_writes == 1,
    "day step: upkeep booked and written once (" .. company_writes .. " company writes)")
  t.check(ch_m.new({ inner = mem, cfg = cc, log = log, day = function() return dn end, clock = function() return 1000 end })
    :init() and mem.load(company_m.KEY).balances.pool == ch.state.balances.pool, "the day's rows are durable after the step")
end

-- ---------------------------------------------------------------------------------------------
-- review P2 (regresie): kazdy blok zlyha bez opravy
-- ---------------------------------------------------------------------------------------------
local function scene(cfg_fn)
  local sapi, sco = fakeCompany()
  sco.state.id = "co_1"
  local pw = newPower({ api = sapi, company = sco, fleet_cfg = testCfg(cfg_fn) })
  local S = { pw = pw, fl = pw:fleet(), company = sco, api = sapi, n = 0 }
  S.u, S.f = world()
  S.c = ed.buildContext({ log = log })
  S.c.power = pw
  S.co = { api = sapi, state = sco.state, host = sco, exists = true }
  S.d = 1
  ed.universeDay(S.u, S.f, 1, S.c)
  function S.day(d) S.d = d; ed.universeDay(S.u, S.f, d, S.c) end
  function S.give(type_id)
    S.fl:command(S.u, S.f, S.d, { admin = true, uuid = "uA", words = { "fleet", "give", type_id } }, S.co)
    local best, id = -1, nil
    for sid, s in pairs(S.fl.state.ships) do if s.seq > best then best, id = s.seq, sid end end
    return id
  end
  function S.msg(kind, args)
    S.n = S.n + 1
    args.v, args.uuid = 1, args.uuid or "uA"
    if args.op_id == nil and kind ~= "list" and kind ~= "preview" then args.op_id = "rv" .. S.n end
    return S.fl:message(kind, S.u, S.f, S.d, args, S.co)
  end
  function S.issue(args)
    local pvw = S.msg("preview", util.deepCopy(args))
    if not pvw.ok then return pvw end
    args.odds = pvw.odds
    return S.msg("issue", args)
  end
  function S.reported(key)
    for _, e in ipairs(S.fl.state.reports) do if e.k == key then return true end end
    return false
  end
  function S.lastHistory() local h = S.fl.state.order_history; return h[#h] end
  return S
end
local function withRoll(res, fn)
  local orig = ord.roll
  ord.roll = function() return res, true end
  local ok, err = pcall(fn)
  ord.roll = orig
  if not ok then error(err, 0) end
end
local function blockadeTarget(S)
  for _, sid in ipairs({ "st4", "st5", "st6", "st7", "st8" }) do
    local owner = fstate.sphereOwner(S.f, sid, fcfg)
    if owner ~= nil then return sid, owner end
  end
  S.f.influence.st5 = { human = 0.9 }
  return "st5", fstate.sphereOwner(S.f, "st5", fcfg)
end

-- blok regresie: chyba vo vnutri (napr. stary kod) = FAIL s hlaskou, ostatne bloky bezia dalej
local function review(fn)
  local ok, err = pcall(fn)
  if not ok then t.check(false, "review block failed: " .. tostring(err)) end
end

-- 1) ref knihy po zmene firmy: predaj / salvage / admin peniaze nesmu narazit na stare ref
review(function()
  local S = scene()
  local id = S.give("patrol")
  local r1 = S.msg("ship", { ship_id = id, action = "sell" })
  t.check(r1.ok and r1.px > 0 and #rows(S.company, "ship_sell") == 1, "sale of the first company's ship booked")
  local seq0 = S.pw.state.admin_seq or 0
  S.fl:command(S.u, S.f, S.d, { admin = true, uuid = "uA", words = { "fleet", "money", "777" } }, S.co)
  -- zrusenie a nove zalozenie: nove id firmy, kniha (host_refs) ostava, flotila aj admin_seq zacinaju od 1
  S.company.state.id = "co_2"
  S.pw.state.admin_seq = seq0
  local id2 = S.give("patrol")
  t.check(id2 == id, "the new company's fleet numbers ships from 1 again (" .. tostring(id2) .. ")")
  local bal = S.company.state.balances.pool
  local r2 = S.msg("ship", { ship_id = id2, action = "sell" })
  t.check(r2.ok and S.company.state.balances.pool == bal + r2.px and #rows(S.company, "ship_sell") == 2,
    "sale after a company switch is credited (ref carries the company id)")
  local rr = S.fl:command(S.u, S.f, S.d, { admin = true, uuid = "uA", words = { "fleet", "money", "777" } }, S.co)
  t.check(rr.key == "fleet.cmd.money" and #rows(S.company, "admin_grant") == 2, "admin money after a company switch is credited")
  -- kniha uz ref pozna (duplicate): lod sa nepreda a odpoved nehlasi peniaze
  local id3 = S.give("patrol")
  local px3 = math.floor(shipped.types.patrol.price * shipped.shipyard.sell_pct + 0.5)
  S.company.refs["ship_sell|c:co_2:ship:" .. id3] = px3
  local bal3 = S.company.state.balances.pool
  local r3 = S.msg("ship", { ship_id = id3, action = "sell" })
  t.check(not r3.ok and r3.px == nil and S.fl.state.ships[id3] ~= nil and S.company.state.balances.pool == bal3,
    "duplicate ledger ref: sale refused, ship kept, no px reported")
  S.company.refs["ship_sell|c:co_2:ship:" .. id3] = px3 + 1
  r3 = S.msg("ship", { ship_id = id3, action = "sell" })
  t.check(not r3.ok and S.fl.state.ships[id3] ~= nil, "ref_conflict: sale refused, ship kept")
  -- salvage pri vraku: duplicate = 0 px v hlaseni
  local s3 = S.fl.state.ships[id3]
  local salv = math.floor(shipped.types.patrol.price * shipped.orders.salvage_pct + 0.5)
  S.company.refs["salvage|c:co_2:ship:" .. id3] = salv
  s3.condition = 40
  local sv = S.issue({ type = "patrol", ships = { id3 }, target = "st1", days = 3 })
  t.check(sv.ok, "patrol for the wreck test issued")
  withRoll("lost", function() S.day(2); S.day(3) end)
  local wreck = nil
  for _, e in ipairs(S.fl.state.reports) do if e.k == "fleet.report.wrecked" then wreck = e end end
  t.check(S.fl.state.ships[id3] == nil and wreck ~= nil and wreck.p[2] == 0 and #rows(S.company, "salvage") == 0,
    "duplicate salvage ref: the wreck reports 0 px")
end)

-- 2) + 7) Blokada: mier ju ukonci, rovnako vlastna stanica v cieli; Straz na stratenej stanici skonci
review(function()
  local S = scene()
  local hv = S.give("heavy")
  local target, tfac = blockadeTarget(S)
  local r = S.issue({ type = "blockade", ships = { hv }, target = target, confirm_war = true })
  t.check(r.ok and S.pw.state.stance[tfac].war ~= nil, "review: blockade issued with war")
  local oid = r.order_id
  withRoll("ok", function()
    local d = S.d
    while S.fl.state.orders[oid] ~= nil and (S.fl.state.orders[oid].days_done or 0) < 1 and d < 20 do d = d + 1; S.day(d) end
  end)
  t.check(S.fl.state.orders[oid] ~= nil and S.fl.state.orders[oid].days_done >= 1, "review: blockade running")
  S.pw.state.stance[tfac].war = nil  -- ako _peace v sb2_power_host
  local done = S.fl.state.orders[oid].days_done
  withRoll("ok", function() S.day(S.d + 1) end)
  t.check(S.fl.state.orders[oid] == nil and S.lastHistory().result == "peace" and S.reported("fleet.report.blockade_peace"),
    "peace ends the fleet blockade (result peace, report) " .. tostring(done))
  t.check(S.fl.state.ships[hv].order == nil and S.fl.state.ships[hv].status == "idle", "blockade ships free after peace")
  -- znova vojna, ciel sa stane vlastnou stanicou firmy
  S.pw.state.stance[tfac].war = { since = S.d }
  r = S.issue({ type = "blockade", ships = { hv }, target = target })
  t.check(r.ok, "review: second blockade issued " .. tostring(r.reason))
  S.pw.state.stations[target] = { owned_since = S.d, lead_days = 0, loss_days = 0, owner = "co_1", tariff = 0 }
  withRoll("ok", function() S.day(S.d + 1) end)
  t.check(S.fl.state.orders[r.order_id] == nil and S.lastHistory().result == "target_changed"
    and S.reported("fleet.report.blockade_void"), "blockade ends when the target becomes company-owned")
  -- Straz: stanica uz nie je vlastna
  r = S.issue({ type = "guard", ships = { hv }, target = target })
  t.check(r.ok, "review: guard issued at the owned station " .. tostring(r.reason))
  S.pw.state.stations[target] = nil
  withRoll("ok", function() S.day(S.d + 1) end)
  t.check(S.fl.state.orders[r.order_id] == nil and S.lastHistory().result == "not_owned"
    and S.reported("fleet.report.guard_void"), "guard ends when the station is no longer owned")
end)

-- 7) lod pod 30 % alebo pod minimom posadky odide z rozkazu
review(function()
  local S = scene()
  local a, b = S.give("patrol"), S.give("patrol")
  local r = S.issue({ type = "patrol", ships = { a, b }, target = "st1", days = 5 })
  t.check(r.ok, "review: patrol with two ships")
  withRoll("ok", function() S.day(2) end)
  S.fl.state.ships[a].condition = 20
  withRoll("ok", function() S.day(3) end)
  local o = S.fl.state.orders[r.order_id]
  t.check(o ~= nil and #o.ships == 1 and o.ships[1] == b and S.fl.state.ships[a].order == nil
    and S.fl.state.ships[a].status == "idle" and S.reported("fleet.report.detached"), "ship below 30 % leaves the order")
  S.fl.state.ships[b].crew = shipped.types.patrol.crew[1] - 1
  withRoll("ok", function() S.day(4) end)
  t.check(S.fl.state.orders[r.order_id] == nil and S.lastHistory().result == "detached",
    "undercrewed last ship: the single-ship order ends")
end)

-- 3) aktivacia zo zalohy drzi cas stavby
review(function()
  local S = scene()
  local id = S.give("patrol")
  local s = S.fl.state.ships[id]
  s.status, s.ready_day = "reserve", S.d + 3
  local r = S.msg("ship", { ship_id = id, action = "activate" })
  t.check(r.ok and r.status == "building" and s.status == "building", "activate before ready_day keeps the ship building")
  S.day(2)
  t.check(s.status == "building", "still building before ready_day")
  S.day(4)
  t.check(s.status == "idle", "ready on ready_day")
  s.status = "reserve"
  r = S.msg("ship", { ship_id = id, action = "activate" })
  t.check(r.ok and s.status == "idle", "activate after ready_day = idle")
end)

-- 4) chyba flotily v kryte eskorty / nahlade najazdu vypne iba flotilu
review(function()
  local S = scene()
  S.fl.escortCover = function() error("boom escort") end
  local ok_e, res_e = pcall(function() return S.pw:fleetEscortCover({ source_station = "st1", dest_station = "st2" }, 2) end)
  t.check(ok_e and res_e == false and S.pw:fleet() == nil and S.pw:isEnabled(), "escort cover error: fleet off, neutral answer")
  local S2 = scene()
  S2.fl.raidBlocked = function() error("boom raid") end
  local ok_r, res_r = pcall(function() return S2.pw:fleetRaidBlocked("st1", "q", 2, "apex", "g") end)
  t.check(ok_r and res_r == false and S2.pw:fleet() == nil and S2.pw:isEnabled(), "raid check error: fleet off, neutral answer")
end)

-- 6) Straz prelomi iba blokadu frakcie vo vojne s firmou
review(function()
  local S = scene()
  local g = S.give("escort")
  S.pw.state.stations.st3 = { owned_since = 1, lead_days = 0, loss_days = 0, owner = "co_1", tariff = 0 }
  S.f.events[#S.f.events + 1] = { id = "ev_npc_bl", type = "blockade", faction = "floran", target_station = "st3",
    started_day = 1, expires_day = 40 }
  local r = S.issue({ type = "guard", ships = { g }, target = "st3" })
  t.check(r.ok, "review: guard issued")
  local function ended()
    for _, e in ipairs(S.pw.state.pending_external) do
      if e.kind == "end_blockade" and e.cause == "fleet_guard" then return true end
    end
    return false
  end
  local hit = false
  local function hold(d)  -- stanica ostane firme (vysoky vplyv), aby Straz bezala
    S.f.influence.st3 = { [CO] = 0.95 }
    S.pw.state.stations.st3 = S.pw.state.stations.st3 or { owned_since = 1, lead_days = 0, loss_days = 0, owner = "co_1", tariff = 0 }
    S.day(d)
  end
  withRoll("ok", function()
    for d = 2, 2 + shipped.effects.guard_unblock_days + 1 do hold(d); hit = hit or ended() end
  end)
  t.check(S.fl.state.orders[r.order_id] ~= nil and S.fl.state.orders[r.order_id].last_result == "ok",
    "review: guard still running at the owned station")
  t.check(not hit and not S.reported("fleet.report.unblocked"), "guard ignores a blockade by a faction not at war with the company")
  local st = S.pw.state.stance.floran
  if st == nil then
    S.pw:fleetDeclareWar("floran", S.d, "st3")
    st = S.pw.state.stance.floran
  else
    st.war = { since = S.d }
  end
  withRoll("ok", function()
    for d = S.d + 1, S.d + shipped.effects.guard_unblock_days + 1 do hold(d); hit = hit or ended() end
  end)
  t.check(hit or S.reported("fleet.report.unblocked"), "guard breaks the blockade of a faction at war with the company")
end)

-- nity: strop Prepravy, admin resolve nestrati eventy, trim drzi op_ring, count, krivda raiders, zrada / primerie,
-- dirty po list, radio po vesmiroch
review(function()
  local S = scene()
  local ids = {}
  for i = 1, 4 do
    ids[i] = S.give("freighter")
    local r = S.issue({ type = "haul", ships = { ids[i] }, from = "st1", to = "st2", days = 3 })
    t.check(r.ok, "review: haul " .. i .. " issued")
  end
  local captured = {}
  local orig_after = S.pw.fleetAfter
  S.pw.fleetAfter = function(self, ...)
    local ev = orig_after(self, ...)
    for _, e in ipairs(ev) do captured[#captured + 1] = e end
    return ev
  end
  local day_out = nil
  local orig_before = S.pw.fleetBefore
  S.pw.fleetBefore = function(self, d, uu, ff, cco, out, ls)
    local res = orig_before(self, d, uu, ff, cco, out, ls)
    day_out = out
    return res
  end
  withRoll("ok", function() S.day(2) end)
  S.pw.fleetBefore = orig_before
  local hauls = {}
  for _, e in ipairs(captured) do if e.label == "co_haul" and e.station_id == "st2" then hauls[#hauls + 1] = e end end
  t.check(#hauls == 1 and math.abs(hauls[1].magnitude + shipped.effects.haul_magnitude_cap) < 1e-9,
    "four cargo runs: one price event, magnitude summed up to the cap (" .. #hauls .. ")")
  local src = day_out and day_out.st2 or nil
  local haul_infl = 0
  for _, x in ipairs(src and src.src or {}) do if x[1] == "fleet_haul" then haul_infl = haul_infl + x[2] end end
  t.check(haul_infl > 0 and haul_infl <= shipped.effects.haul_cap + 1e-9, "cargo run influence capped by haul_cap ("
    .. tostring(haul_infl) .. ")")
  -- admin resolve: eventy pockaju na dalsi krok 3b
  captured = {}
  withRoll("ok", function()
    S.fl:command(S.u, S.f, S.d, { admin = true, uuid = "uA", words = { "fleet", "resolve" } }, S.co)
  end)
  local admin_day = S.d
  withRoll("ok", function() S.day(3) end)
  local from_admin = false
  for _, e in ipairs(captured) do if e.label == "co_haul" and e.day == admin_day then from_admin = true end end
  t.check(from_admin, "price events of an admin resolve are applied with the next day")
  S.pw.fleetAfter = orig_after
  -- count
  local docked = S.give("escort")
  S.fl.state.ships[docked].crew = shipped.types.escort.crew[1]
  local r = S.msg("ship", { ship_id = docked, action = "crew", count = 0 })
  t.check(not r.ok and r.reason == "bad_count", "crew count 0 refused")
  r = S.msg("ship", { ship_id = docked, action = "crew", count = 1.5 })
  t.check(not r.ok and r.reason == "bad_count", "crew count 1.5 refused")
  r = S.msg("ship", { ship_id = docked, action = "crew", count = "2" })
  t.check(not r.ok and r.reason == "bad_count", "crew count as text refused")
  t.check(fview.errorText(function(k) return k end, { reason = "bad_count" }) == "fleet.error.bad_count", "bad_count has a text")
  -- trim: op_ring ostava
  local st = fst.new("co_1")
  for i = 1, 20 do st.op_ring[i] = { "op" .. i, { ok = true } } end
  for i = 1, 400 do st.reports[i] = { n = i, d = 1, k = "fleet.report.calm", p = { string.rep("x", 60) }, s = 1 } end
  st.crew_pool.st1 = { d = 1, n = 5 }
  fst.trim(st, { limits = { state_max_bytes = 600 } })
  t.check(#st.op_ring == 20 and next(st.crew_pool) == nil and #st.reports == 0, "trim keeps op_ring, drops pool and reports first")
end)

review(function()
  local S = scene()
  local id = S.give("escort")
  local o = { id = "zo_r", type = "patrol", status = "active", ships = { id }, issued_day = 1, start_day = 1, quadrant = "qX", label = "x" }
  S.fl.state.orders.zo_r = o
  S.fl.state.ships[id].order, S.fl.state.ships[id].status = "zo_r", "order"
  S.fl.odds = function() return { main = { k = "war", f = "floran", p = 0.5 }, ok = 0.5, damaged = 0.3, lost = 0.2,
    p_enc = 0.5, p_win = 0.5 }, {} end
  local function raiders(d)
    local st = S.pw.state.stance.floran
    for _, x in ipairs(st and st.inputs or {}) do if x.k == "raiders" and x.d == d then return true end end
    return false
  end
  withRoll("damaged", function() S.day(2) end)
  t.check(not raiders(2), "damaged fight adds no raiders grievance")
  withRoll("ok", function() S.day(3) end)
  t.check(raiders(3), "won fight adds raiders grievance")
  S.fl.odds = nil
end)

review(function()
  local S = scene()
  local hv = S.give("heavy")
  local target, tfac = blockadeTarget(S)
  local st = S.pw.state.stance[tfac]
  if st == nil then
    S.pw:fleetGrievance(tfac, 1, "test", 0)
    st = S.pw.state.stance[tfac]
  end
  st.pact = { since = 1 }
  local pvw = S.msg("preview", { type = "blockade", ships = { hv }, target = target })
  t.check(pvw.ok and pvw.war and pvw.betray == "pact", "blockade preview names the broken pact")
  local r = S.msg("issue", { type = "blockade", ships = { hv }, target = target, odds = pvw.odds })
  i18n.load("en")
  local txt = fview.errorText(i18n.t, r)
  t.check(r.reason == "confirm_war" and r.betray == "pact" and txt:find("pact", 1, true) ~= nil,
    "war confirmation mentions the broken pact: " .. txt)
  t.check(fview.previewText(i18n.t, pvw):find("pact", 1, true) ~= nil, "preview text mentions the broken pact")
  st.pact = nil
  st.cooldowns = st.cooldowns or {}
  st.cooldowns.truce = S.d + 5
  pvw = S.msg("preview", { type = "blockade", ships = { hv }, target = target })
  t.check(not pvw.ok and pvw.reason == "truce" and pvw.until_day == S.d + 5, "no blockade war during the truce")
  t.check(fview.errorText(i18n.t, pvw):find(tostring(S.d + 5), 1, true) ~= nil, "truce error names the day")
end)

review(function()
  local S = scene()
  S.pw:save()
  S.fl.dirty = false
  S.fl.state.crew_pool = {}
  S.fl:list(S.u, S.f, S.d, { uuid = "uA", world_id = "st4" }, S.co)
  t.check(S.fl.state.crew_pool.st4 ~= nil and S.fl.dirty == true, "list creating a crew pool entry marks the state dirty")
end)

review(function()
  local T = function(key, ...) i18n.load("en"); return i18n.t(key, ...) end
  local entries = { m = { u = "uniA" }, fr = { n = 50, m = { "uA" }, r = {} } }
  local sent, props = {}, {}
  local rd = fradio.new({ mirror_entry = function(k) return entries[k] end, uuid = function() return "uA" end,
    radio = function(p) sent[#sent + 1] = p end, T = T, get_property = function(k) return util.deepCopy(props[k]) end,
    set_property = function(k, v) props[k] = util.deepCopy(v) end, check = 0 })
  rd:step(1)
  -- iny vesmir s vyssim cislom: stare hlasenia sa pri prvom videni neohlasia
  entries = { m = { u = "uniB" }, fr = { n = 90, m = { "uA" }, r = { { n = 89, d = 1, k = "fleet.report.repaired", p = { "OLD" } },
    { n = 90, d = 1, k = "fleet.report.repaired", p = { "OLD2" } } } } }
  rd:step(61)
  t.check(#sent == 0, "radio: first sight of another universe does not replay its reports")
  -- spat vo vesmire A s novym hlasenim: posle sa (cislo A sa nemeria cislom B)
  entries = { m = { u = "uniA" }, fr = { n = 51, m = { "uA" }, r = { { n = 51, d = 2, k = "fleet.report.repaired", p = { "NEW" } } } } }
  rd:step(61)
  t.check(#sent == 1 and sent[1].text:find("NEW", 1, true) ~= nil and props[fradio.PROPERTY].u.uniA == 51
    and props[fradio.PROPERTY].u.uniB == 90, "radio: last seen counter kept per universe")
end)

-- 5) pult: opakovany klik na vybranu lod ju odznaci (list vola callback iba pri zmene vyberu, ako engine)
local function consoleRun(strict)
  local sel, owner, n = {}, {}, 0
  local S = scene()
  local id = S.give("patrol")
  local model = S.fl:list(S.u, S.f, S.d, { uuid = "uA", world_id = "st1" }, S.co)
  local sent_args = nil
  local function reply(r)
    return { finished = function() return true end, succeeded = function() return true end, result = function() return r end }
  end
  local stub = {
    getListSelected = function(l) return sel[l] end,
    -- strict: meno, ktore v liste nie je, engine odmietne (vyber sa potom zrusi prestavbou listu)
    setListSelected = function(l, item)
      if owner[item] ~= l then
        if strict then error("no such list item") end
        sel[l] = nil
      else
        sel[l] = item
      end
    end,
    clearListItems = function(l)
      sel[l] = nil
      for it, ll in pairs(owner) do if ll == l then owner[it] = nil end end
    end,
    addListItem = function(l) n = n + 1; owner["it" .. n] = l; return "it" .. n end,
  }
  _G.widget = setmetatable(stub, { __index = function() return function() end end })
  local pcfg_pane = SB2_TEST_CONFIGS["/objects/sb2_command_console/sb2_command_console_pane.config"]
  _G.config = { getParameter = function() return pcfg_pane.sb2 end }
  _G.pane = { setTitle = function() end, sourceEntity = function() return 1 end }
  _G.world = { sendEntityMessage = function() return nil end, entityName = function() return "A" end }
  _G.player = { uniqueId = function() return "uA" end, id = function() return 1 end }
  _G.celestial = { currentSystem = function() return nil end }
  _G.sb = { makeUuid = function() n = n + 1; return "u" .. n end, logInfo = function() end }
  _G.universe = { sendServerUniverseMessage = function(_, a)
    if a.op_id == nil and a.ships ~= nil then sent_args = a; return reply({ ok = false, reason = "bad_request" }) end
    return reply(model)
  end }
  local real_require = require
  require = function(name) if name:sub(1, 9) == "/scripts/" then return real_require(name:sub(10, -5)) end return real_require(name) end
  local ok_load, err_load = pcall(dofile, "mod/objects/sb2_command_console/sb2_command_console_pane.lua")
  require = real_require
  if not ok_load then return false, err_load end
  init(); update(1)
  tabOrders()
  local function pickItem()
    local best = nil
    for it, l in pairs(owner) do
      if l == "picks.list" and (best == nil or tonumber(it:sub(3)) > tonumber(best:sub(3))) then best = it end
    end
    return best
  end
  local function click()
    local it = pickItem()
    if sel["picks.list"] ~= it then sel["picks.list"] = it; pickSelected() end
  end
  local function picked()
    sent_args = nil
    btnPreview(); update(0)
    return sent_args ~= nil and sent_args.ships ~= nil and sent_args.ships[1] == id
  end
  click()
  local first = picked()
  click()
  local second = picked()
  click()
  local third = picked()
  return first and not second and third, "pick " .. tostring(first) .. ", unpick " .. tostring(not second)
    .. ", pick again " .. tostring(third)
end
for _, strict in ipairs({ false, true }) do
  local ok_c, res_c, why = pcall(consoleRun, strict)
  t.check(ok_c and res_c == true, "console: a second click on a picked ship unpicks it (strict=" .. tostring(strict) .. ") "
    .. tostring(ok_c and why or res_c))
end

-- ---------------------------------------------------------------------------------------------
-- 9.4.1: ciastocna platba udrzby po lodiach
-- ---------------------------------------------------------------------------------------------
do
  local function E(id, group, cost, seq) return { id = id, group = group, cost = cost, seq = seq } end
  local list = { E("res", 3, 10, 1), E("dockB", 2, 100, 5), E("dockA", 2, 100, 2), E("dear", 1, 300, 3), E("cheap", 1, 120, 4) }
  local pay, total = ord.upkeepPlan(list, 630)
  local function order_of(l) local out = {}; for i, e in ipairs(l) do out[i] = e.id .. (e.paid and "+" or "-") end
    return table.concat(out, " ") end
  t.check(order_of(list) == "cheap+ dear+ dockA+ dockB+ res+" and pay == 630 and total == 630,
    "priority: on orders, docked, reserve; cheapest first, then older. Exact treasury pays all: " .. order_of(list))
  pay = ord.upkeepPlan(list, 629)
  t.check(order_of(list) == "cheap+ dear+ dockA+ dockB+ res-" and pay == 620, "1 px short: only the last ship unpaid")
  pay = ord.upkeepPlan(list, 430)
  t.check(order_of(list) == "cheap+ dear+ dockA- dockB- res+" and pay == 430,
    "a ship that does not fit is skipped, a cheaper later one is still paid: " .. order_of(list))
  pay = ord.upkeepPlan(list, 119)
  t.check(order_of(list) == "cheap- dear- dockA+ dockB- res+" and pay == 110, "order ships too dear: the rest is paid")
  pay = ord.upkeepPlan(list, 0)
  t.check(order_of(list) == "cheap- dear- dockA- dockB- res-" and pay == 0, "zero treasury: nobody paid")
end

do
  -- patrol (cost `a`) na rozkaze, escort (drahsia) v pristave
  local S = scene()
  local pa, es = S.give("patrol"), S.give("escort")
  local sh = S.fl.state.ships
  local cp = math.floor(ord.upkeep(shipped, sh[pa]) + 0.5)
  local ce = math.floor(ord.upkeep(shipped, sh[es]) + 0.5)
  local r = S.issue({ type = "escort", ships = { es }, from = "st1", to = "st3", days = 5 })
  t.check(r.ok, "escort order for the dearer ship")
  local function day_with(d, fund)
    S.company.state.balances.pool = fund
    S.day(d)
  end
  day_with(2, ce)
  t.check(sh[es].unpaid_days == 0 and sh[pa].unpaid_days == 1 and S.company.state.balances.pool == 0,
    "ship on an order is paid before a cheaper docked one")
  t.check(S.reported("fleet.report.unpaid") and S.fl.state.last_upkeep.unpaid == 1
    and S.fl.state.last_upkeep.paid == ce and S.fl.state.last_upkeep.px == cp + ce, "shortage reported with the numbers")
  r = S.msg("preview", { type = "patrol", ships = { pa }, target = "st1", days = 2 })
  t.check(not r.ok and r.reason == "unpaid" and r.ship == sh[pa].name, "an unpaid ship takes no order")
  local model = S.fl:list(S.u, S.f, S.d, { uuid = "uA" }, S.co)
  local T = function(k, ...) return k .. " " .. table.concat({ ... }, ",") end
  local row
  for _, x in ipairs(model.ships) do if x.id == pa then row = x end end
  t.check(fview.shipState(T, row):find("fleet.state.unpaid", 1, true) ~= nil
    and fview.shipDetail(T, row):find("fleet.detail.desert_in 2", 1, true) ~= nil
    and (fview.shortageText(T, model) or ""):find("fleet.upkeep.short 2," .. ce, 1, true) ~= nil,
    "console: state, reason with days to desertion, shortage summary")

  -- replay toho isteho dna (pad medzi knihou a stavom flotily): ziadne dvojite zauctovanie, rovnaky vysledok
  local n_rows = #rows(S.company, "fleet_upkeep")
  S.company.booked = function(self, kind, ref) return self.refs[kind .. "|" .. ref] end
  sh[es].unpaid_days, sh[pa].unpaid_days = 0, 0
  S.fl.state.upkeep_day = nil
  S.company.state.balances.pool = 100000
  S.pw:fleetAfter(2, S.u, S.f, S.co)
  t.check(#rows(S.company, "fleet_upkeep") == n_rows and S.company.state.balances.pool == 100000
    and sh[es].unpaid_days == 0 and sh[pa].unpaid_days == 1,
    "replayed day: nothing charged again, the booked amount decides who was paid")

  -- nula v pokladnici: rozkaz stoji (ziadny kryt), po grace dnoch dezercia
  day_with(3, 0)
  t.check(sh[es].unpaid_days == 1 and sh[pa].unpaid_days == 2 and #rows(S.company, "fleet_upkeep") == n_rows
    and S.company.state.balances.pool == 0, "zero treasury: nothing booked, never negative")
  t.check(not S.fl:escortCover({ source_station = "st1", dest_station = "st3" }, 4), "unpaid escort gives no cover")
  local crew_pa, xp, done = sh[pa].crew, sh[es].xp, S.fl.state.orders[r.order_id or "or_1"].days_done
  day_with(4, 0)
  local o = S.fl.state.orders.or_1
  t.check(o ~= nil and o.days_done == done and sh[es].xp == xp and S.reported("fleet.report.on_hold"),
    "order with unpaid ships is on hold: no roll, no experience")
  t.check(sh[pa].crew < crew_pa and sh[es].crew == shipped.types.escort.crew[2],
    "third unpaid day: crew leaves the ship that was unpaid longest, not yet the other")
  local m2 = S.fl:list(S.u, S.f, S.d, { uuid = "uA" }, S.co)
  t.check(m2.orders[1].on_hold == true and fview.orderRow(T, m2.orders[1]).status:find("fleet.ostate.on_hold", 1, true),
    "order row shows the hold")

  -- peniaze sa vratia
  day_with(5, 100000)
  t.check(sh[es].unpaid_days == 0 and sh[pa].unpaid_days == 0 and S.reported("fleet.report.repaid")
    and S.fl.state.last_upkeep.unpaid == 0, "money back: everyone paid, reported")
  t.check(S.fl:escortCover({ source_station = "st1", dest_station = "st3" }, 6), "the escort covers again")
  day_with(6, 100000)
  t.check(S.fl.state.orders.or_1 == nil or S.fl.state.orders.or_1.days_done == done + 1, "the order works again")
end

do
  -- denik: prechod do neplatenia a spat, iba raz
  local sapi, sco = fakeCompany(0)
  local log2 = newLog()
  local pw = newPower({ api = sapi, company = sco, elog = log2 })
  local uu, ff = world()
  local cc = ed.buildContext({ log = log })
  cc.power = pw
  ed.universeDay(uu, ff, 1, cc)
  local cco = { api = sapi, state = sco.state, host = sco, exists = true }
  pw:fleet():command(uu, ff, 1, { admin = true, uuid = "uA", words = { "fleet", "give", "patrol" } }, cco)
  ed.universeDay(uu, ff, 2, cc)
  ed.universeDay(uu, ff, 3, cc)
  sco.state.balances.pool = 100000
  ed.universeDay(uu, ff, 4, cc)
  ed.universeDay(uu, ff, 5, cc)
  local seen = {}
  local q = log2:query({ limit = 200 })
  for _, rr in ipairs(q.records or q) do seen[rr.t] = (seen[rr.t] or 0) + 1 end
  t.check(seen["fleet.upkeep_unpaid"] == 1 and seen["fleet.upkeep_restored"] == 1,
    "Deník: one unpaid and one restored event (" .. tostring(seen["fleet.upkeep_unpaid"]) .. ", "
    .. tostring(seen["fleet.upkeep_restored"]) .. ")")
end

do
  -- skutocny host firmy: booked() vidi aj odlozeny aj ulozeny riadok
  local company_m, ch_m = require("sb2_company"), require("sb2_company_host")
  local mem = storage.newMemoryBackend()
  local ch = ch_m.new({ inner = mem, cfg = company_m.loadConfig(), log = log, day = function() return 1 end,
    clock = function() return 1000 end })
  ch:init()
  local ccfg = company_m.loadConfig()
  company_m.create(ch.state, ccfg, { uuid = "uA", name = "G" }, { name = "Stardust", emblem = ccfg.emblems[1],
    color = ccfg.colors[1] }, { day = 1, clock = 1000, events = {} })
  ch:credit(1000, "adjust", "seed", "")
  t.check(ch:booked("fleet_upkeep", "c:x:day:1") == nil, "booked: unknown ref is nil")
  ch:batch(function() ch:debit(300, "fleet_upkeep", "c:x:day:1", "") end)
  t.check(ch:booked("fleet_upkeep", "c:x:day:1") == -300, "booked: deferred row visible")
  ch:commit()
  local again = ch_m.new({ inner = mem, cfg = ccfg, log = log, day = function() return 1 end, clock = function() return 1000 end })
  again:init()
  t.check(again:booked("fleet_upkeep", "c:x:day:1") == -300, "booked: survives a restart")
end

t.finish()
