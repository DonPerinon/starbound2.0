-- mod/tests/sb2_balance_test.lua – KI-031..KI-035: ustaleny stav ponuky bez hraca (8 a 30 stanic,
-- 60 dni, realne universeDay + konvoje + FIS + dennik), denny strop dennika vs. priznaky nedostatku,
-- zlucenie snapshotu z dorucenia, validacia player_stock, obchod hraca podla obratu kategorie, primerie.
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local util = require("sb2_util")
local storage = require("sb2_storage")
local supply = require("sb2_supply")
local ms = require("sb2_market_state")
local tags = require("sb2_economy_tags")
local tf = require("sb2_trade_flow")
local ed = require("sb2_economy_day")
local elog = require("sb2_event_log")
local emit = require("sb2_event_emit")
local rules = require("sb2_faction_rules")
local fstate = require("sb2_faction_state")

local ctx = ed.buildContext({})
local cats = util.sortedKeys(ctx.tags.category_defaults)
local types, ecfg = elog.loadTypes(), elog.loadConfig()
local races = { "apex", "floran", "human", "hylotl" }

local function newLog(cfg)
  local mem = storage.newMemoryBackend()
  mem.flush = function() end
  local log = elog.new({ backend = mem, types = types, cfg = cfg, limits = util.deepCopy(cfg.own), mode = "own",
    log = function() end, strict = true })
  log:open("u1")
  return log, emit.new({ log = log, cfg = cfg, factions = ctx.factions, tfcfg = ctx.tfcfg, food_category = "food",
    chain_rules = ctx.chain_rules })
end

local function count(log, kind)
  local n = 0
  for _, e in ipairs(log:query({ limit = 100 })) do if e.t == kind then n = n + 1 end end
  return n
end

-- (1) ustaleny stav
local function simulate(seed, n)
  local universe = tf.newUniverse(seed, 0)
  local factions = ed.newFactionState(0, ctx)
  local side = math.ceil(math.sqrt(n))
  for i = 1, n do
    local id = "st" .. i
    ed.registerStation(universe, factions, id, { world_coords = { 10 * ((i - 1) % side), 10 * math.floor((i - 1) / side), 0 },
      home_race = races[(i - 1) % 4 + 1],
      exports = tf.assignExports(seed, id, cats, ctx.tfcfg.export_categories_per_station,
        ctx.tfcfg.export_bonus_categories) }, ctx)
  end
  local log, emitter = newLog(ecfg)
  local chain_events_written, append = 0, log.append
  log.append = function(self, draft, force)
    local n = append(self, draft, force)
    if n ~= nil and string.find(draft.t, "^market%.chain_shortage") then chain_events_written = chain_events_written + 1 end
    return n
  end
  local c = ed.buildContext({ event_sink = function(info) emitter:onDay(info) end })
  local out = { low = {}, longest_peace = 0, lost = 0, risky = 0, cuts = 0, station_days = 0, convoys = 0, max_day = 0, unexplained = 0, max_p = 0 }
  local seen = {}
  local run = {}
  for d = 1, 60 do
    local r = ed.universeDay(universe, factions, d, c)
    -- straty konvojov (convoy-escort 3): kazda ma pomenovanu pricinu, strop za den
    local today = 0
    for _, v in ipairs(universe.trade_flows) do
      if not seen[v.id] then
        seen[v.id] = true
        out.convoys = out.convoys + 1
        if v.risk then
          out.risky = out.risky + 1
          out.max_p = math.max(out.max_p, v.risk.p)
        end
      end
      if v.lost and v.lost.day == d then
        today = today + 1
        if v.lost.by == nil or v.lost.by.k == "base" or v.risk == nil then out.unexplained = out.unexplained + 1 end
      end
    end
    out.lost = out.lost + today
    -- industrial chains: share of station-days with a production cut below the event threshold
    for _, rec in ipairs(universe.known_stations) do
      out.station_days = out.station_days + 1
      for _, ratio in pairs(rec.chain_cut or {}) do
        if ratio < ctx.chain_rules.events.cut_threshold then out.cuts = out.cuts + 1 break end
      end
    end
    out.max_day = math.max(out.max_day, today)
    for _, a in pairs(r.actions) do if a.war and not out.war_day then out.war_day = d end end
    for fid, f in pairs(factions.factions) do
      if f.at_war_with then run[fid] = 0
      elseif run[fid] then
        run[fid] = run[fid] + 1
        if run[fid] > out.longest_peace then out.longest_peace = run[fid] end
      end
    end
    if d == 30 or d == 60 then
      local low, total = 0, 0
      for _, rec in ipairs(universe.known_stations) do
        for _, v in pairs(rec.category_snapshot) do
          total = total + 1
          if v < ecfg.thresholds.shortage_low then low = low + 1 end
        end
      end
      out.low[d] = 100 * low / total
    end
  end
  out.dropped = log.m.stats.dropped_cap
  out.chain_events = chain_events_written
  return out
end

for _, n in ipairs({ 8, 30 }) do
  local wars, lows, worst, dropped, peace = 0, 0, 0, 0, 0
  local lost, risky, convoys, max_day, unexplained, max_p = 0, 0, 0, 0, 0, 0
  local cuts, station_days, chain_events = 0, 0, 0
  for i = 1, 4 do
    local s = simulate("seed" .. (i * 7919), n)
    if s.war_day and s.war_day <= 10 then wars = wars + 1 end
    lows = lows + s.low[30] + s.low[60]
    cuts, station_days, chain_events = cuts + s.cuts, station_days + s.station_days, chain_events + s.chain_events
    worst = math.max(worst, s.low[30], s.low[60])
    dropped = dropped + s.dropped
    peace = math.max(peace, s.longest_peace)
    lost, risky, convoys = lost + s.lost, risky + s.risky, convoys + s.convoys
    max_day, unexplained, max_p = math.max(max_day, s.max_day), unexplained + s.unexplained, math.max(max_p, s.max_p)
  end
  print(string.format("INFO  %d stations: shortage share day 30/60 mean %.1f %%, worst %.1f %%; production cut (< 50 %%) on %.1f %% of station-days, chain events written %d",
    n, lows / 8, worst, 100 * cuts / station_days, chain_events))
  t.check(cuts < 0.15 * station_days, n .. " stations: chain production cuts stay the exception")
  t.check(worst < 20, n .. " stations: day 30/60 shortage share under 20 % in every galaxy (worst " .. worst .. ")")
  t.check(lows > 0, n .. " stations: shortages still exist in the steady state")
  t.check(wars >= 3, n .. " stations: war within 10 days in " .. wars .. "/4 galaxies")
  t.check(peace >= 8, n .. " stations: peace periods last (longest " .. peace .. " days)")
  t.check(dropped == 0, n .. " stations: no event is dropped by the daily cap (" .. dropped .. ")")
  print(string.format("INFO  %d stations, 4 galaxies x 60 days: convoys %d, with risk %d, lost %d (%.1f %%), worst day %d, max risk %.0f %%",
    n, convoys, risky, lost, 100 * lost / convoys, max_day, 100 * max_p))
  t.check(lost > 0 and lost < 0.08 * convoys, n .. " stations: convoy losses happen but are rare (" .. lost .. "/" .. convoys .. ")")
  t.check(unexplained == 0, n .. " stations: every lost convoy has a named reason")
  t.check(max_day <= 2, n .. " stations: at most 2 losses per day")
end

-- (2) kapacita odchodov rastie so stanicami
local tfcfg = ctx.tfcfg
t.check(tf.departureLimit(4, tfcfg) == tfcfg.max_departures_per_day, "small galaxy keeps the base departures")
t.check(tf.departureLimit(30, tfcfg) == math.ceil(30 / tfcfg.stations_per_departure), "departures scale with stations")
t.check(tf.departureLimit(10000, tfcfg) == tfcfg.max_departures_cap, "departures are capped")
local bad = util.deepCopy(tfcfg)
bad.stations_per_departure = 0
t.expectError(function() tf.validateConfig(bad) end, "stations_per_departure", "bad scaling config errors")

-- (3) denny strop: zahodeny zaznam nenastavi priznak, dalsi den sa zapise
local tight = util.deepCopy(ecfg)
tight.max_events_per_day = 1
local log, emitter = newLog(tight)
local function emitDay(d, list)
  emitter:onDay({ day = d, actions = {}, faction_state = { factions = {}, events = {} }, universe = { known_stations = list } })
end
local function st(id, snapshot) return { station_id = id, availability = {}, category_snapshot = snapshot } end
local two = { st("a", { food = 0.2 }), st("b", { food = 0.2 }) }
emitDay(1, two)
t.check(log:flag("a", "food") == "low" and log:flag("b", "food") == nil, "dropped shortage leaves no flag")
emitDay(2, two)
t.check(log:flag("b", "food") == "low" and count(log, "market.shortage") == 2, "dropped shortage is logged the next day")

-- (4) vela stanic naraz = jeden sumarny zaznam na kategoriu
log, emitter = newLog(ecfg)
local many = {}
for i = 1, 12 do many[i] = st("s" .. i, { food = (i == 7) and 0.1 or 0.2, fuel = 1.8 }) end
emitDay(1, many)
t.check(count(log, "market.shortage_wide") == 1 and count(log, "market.surplus_wide") == 1 and count(log, "market.shortage") == 0,
  "12 stations: one summary per category and kind")
local rec = log:query({ limit = 100, types = { "market.shortage_wide" } })
for _, e in ipairs(log:query({ limit = 100 })) do if e.t == "market.shortage_wide" then rec = e end end
t.check(rec.p.count == 12 and rec.p.station == "s7", "summary names the count and the worst station")
t.check(log:flag("s12", "food") == "low" and log:cause("st:s12:food", 1) == rec.n, "every summarised station keeps flag and cause")
for i = 1, 12 do many[i].category_snapshot = { food = 1.0, fuel = 1.8 } end
emitDay(2, many)
local ended
for _, e in ipairs(log:query({ limit = 100 })) do if e.t == "market.shortage_end_wide" then ended = e end end
t.check(ended ~= nil and ended.c[1] == rec.n and log:flag("s3", "food") == nil, "summary end is chained to the summary start")

-- (5) commit: svet hlasi iba kategorie, ktore predava
local u = tf.newUniverse("merge", 100)
local f = ed.newFactionState(100, ctx)
ed.registerStation(u, f, "B", { world_coords = { 0, 0, 0 }, home_race = "apex", exports = { "ore" } }, ctx)
ed.universeDay(u, f, 101, ctx)
ed.universeDay(u, f, 102, ctx)
local st_rec = u.known_stations[1]
local medicine = st_rec.availability.medicine
local lines = {}
local lctx = ed.buildContext({ log = function(msg) lines[#lines + 1] = msg end })
ed.commitDelivery(u, "B", nil, { station_id = "B", day = 102, snapshot = { food = 0.5 },
  player_stock = { food = -0.1, fuel = 0 / 0, ore = "x", [1] = 0.2 } }, lctx)
t.check(st_rec.category_snapshot.food == 0.5, "world value wins for a sold category")
t.approx(st_rec.category_snapshot.medicine, medicine, 1e-9, "categories the market does not sell are kept")
t.check(st_rec.player_stock.food == -0.1 and st_rec.player_stock.fuel == nil and st_rec.player_stock.ore == nil
  and st_rec.player_stock[1] == nil, "bad player_stock entries are skipped")
local errors = 0
for i = 1, #lines do if string.find(lines[i], "bad player_stock", 1, true) then errors = errors + 1 end end
t.check(errors == 3, "each bad player_stock entry is logged (" .. errors .. ")")

-- (6) vzacny predmet nehybe celou kategoriou
local m = ms.new("B", {}, 1)
ms.ensureItem(m, "aichip", 100, tags.getItemParams("aichip", "advanced_component", ctx.tags, ctx.ecfg))
ms.applyTransaction(m, "aichip", 4, true, ctx.ecfg)
local cfg = supply.config()
local baseline = ctx.tags.category_defaults.advanced_component.daily_turnover_baseline
t.approx(tf.computeSnapshot(m).advanced_component, 1 + cfg.player_coefficient * 4 / baseline, 1e-9,
  "4 rare items move the category by the category turnover")

-- (7) primerie po mieri: ziadna nova agresia ani vojna
local fs = ed.newFactionState(0, ctx)
local days = ctx.factions.thresholds.peace_cooldown_days
local hungry = { stations = { x = { system_key = "s", world_coords = { 0, 0, 0 }, food_availability = 0.1, turnover = 1 } } }
fs.influence.x = { apex = 0.9 }
fs.factions.apex.peace_day = 10
t.check(rules.evaluate(fs, "apex", hungry, ctx.factions, 10 + days - 1).type ~= "RAISE_AGGRESSION", "truce blocks new aggression")
t.check(rules.evaluate(fs, "apex", hungry, ctx.factions, 10 + days).type == "RAISE_AGGRESSION", "aggression resumes after the truce")

t.finish()
