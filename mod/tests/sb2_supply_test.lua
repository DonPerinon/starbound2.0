-- mod/tests/sb2_supply_test.lua – KI-021: signal dostupnosti (sb2_supply): nedostatok bez konvojov,
-- ulava konvojom, obchody hraca, udalosti market.shortage s hysterezou, hlad vo FIS -> R3 -> vojna.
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

local cfg = supply.config()
local ctx = ed.buildContext({})
local cats = util.sortedKeys(ctx.tags.category_defaults)

t.expectError(function() supply.validateConfig({ schema_version = 2 }) end, "schema_version", "bad supply config errors")
t.check(supply.priceFactor(1, cfg) == 1 and supply.priceFactor(0.2, cfg) > 1 and supply.priceFactor(1.8, cfg) < 1,
  "sign: shortage is dearer, surplus is cheaper")

-- (a) bez konvojov: dovoz klesa do nedostatku, vyvoz rastie do prebytku
local function run(rec, days, flows, blockaded)
  local first_low
  for d = 1, days do
    supply.stepStation(rec, cats, d, flows, blockaded, ctx.tfcfg.base_magnitude, cfg)
    if not first_low and rec.category_snapshot.food < 0.35 then first_low = d end
  end
  return first_low
end
local imp = { station_id = "B", exports = { "ore" } }
run(imp, 2)
t.check(imp.category_snapshot.food < 0.8, "importer: hunger level (food < 0.8) after 2 days (" .. imp.category_snapshot.food .. ")")
local imp2 = { station_id = "B", exports = { "ore" } }
local day_short = run(imp2, 20)
t.check(day_short ~= nil and day_short <= 10, "(a) food shortage (< 0.35) without convoys on day " .. tostring(day_short))
t.check(imp2.category_snapshot.ore > 1.65, "export category drifts into surplus (" .. imp2.category_snapshot.ore .. ")")
t.check(imp2.category_snapshot.food >= cfg.min_availability and imp2.category_snapshot.ore <= cfg.max_availability, "bounded")
local again = util.deepCopy(imp2)
supply.stepStation(imp2, cats, 20, {}, false, ctx.tfcfg.base_magnitude, cfg)
t.check(imp2.availability.food == again.availability.food, "same day twice is a no-op")
local free, blk = { station_id = "B" }, { station_id = "B" }
run(free, 6); run(blk, 6, nil, true)
t.check(blk.category_snapshot.food < free.category_snapshot.food, "blockade deepens the shortage")

-- (b) konvoj ulavi
local a, b = { station_id = "B" }, { station_id = "B" }
run(a, 5); run(b, 4)
local flows = { { source_station = "A", dest_station = "B", category = "food", magnitude = 0.12, depart_day = 4, arrive_day = 5 } }
supply.stepStation(b, cats, 5, flows, false, ctx.tfcfg.base_magnitude, cfg)
t.approx(b.category_snapshot.food - a.category_snapshot.food, cfg.convoy_arrival_relief, 1e-9, "(b) convoy arrival relieves the shortage")
local src = { station_id = "A", exports = { "food" } }
supply.stepStation(src, cats, 4, flows, false, ctx.tfcfg.base_magnitude, cfg)
t.approx(src.category_snapshot.food, 1 + cfg.categories.food.production - cfg.convoy_departure_cost, 1e-9, "departure takes goods from the source")

-- (c) obchody hraca: signal hned, cena az od dalsieho dna (dnes iba player_pressure)
local function market()
  local s = ms.new("B", {}, 1)
  ms.ensureItem(s, "carrot", 100, tags.getItemParams("carrot", "food", ctx.tags, ctx.ecfg))
  s.items.carrot.params.jitter_amplitude = 0
  ms.recomputeAll(s, ctx.ecfg)
  return s
end
local m = market()
ms.applyTransaction(m, "carrot", 400, false, ctx.ecfg)
t.check(tf.computeSnapshot(m).food < 1, "(c) buying lowers availability")
t.check(m.items.carrot.local_modifiers.supply_demand == 1.0 and m.items.carrot.player_pressure > 0, "same day: only pressure prices the trade")
local bought = tf.computeSnapshot(m).food
ms.dayTick(m, ctx.ecfg, "seed")
t.approx(tf.computeSnapshot(m).food, bought, 1e-9, "the stock effect survives the day boundary")
t.check(m.items.carrot.player_pressure == 0 and m.items.carrot.local_modifiers.supply_demand > 1, "next day the missing stock raises the price")
local reasons = m.items.carrot.top_reasons_cache
t.check(reasons[1] and reasons[1].label == "shortage", "price reason reads shortage")
local m2 = market()
ms.applyTransaction(m2, "carrot", 400, true, ctx.ecfg)
ms.dayTick(m2, ctx.ecfg, "seed")
t.check(tf.computeSnapshot(m2).food > 1 and m2.items.carrot.top_reasons_cache[1].label == "surplus", "selling raises availability, reason surplus")
for _ = 1, 20 do ms.applyTransaction(m2, "carrot", 4000, true, ctx.ecfg) end
t.check(tf.computeSnapshot(m2).food <= 1 + cfg.player_max_total + 1e-9, "player effect is capped")
local m3 = util.deepCopy(m2)
ms.advanceTo(m3, m3.day_index + 30, ctx.ecfg, "seed")
t.check(tf.computeSnapshot(m3).food < 1.1, "player effect decays (batch catch-up)")
t.check(ms.validate(m) == true, "market state with supply validates")
m.supply.food.base = "x"
t.expectError(function() ms.validate(m) end, "supply.food", "damaged supply field errors")

-- (c2) zaklad z universe cez dorucenie a spat (commit ulozi hracov posun)
local u = tf.newUniverse("seedC", 100)
local f = ed.newFactionState(100, ctx)
ed.registerStation(u, f, "B", { world_coords = { 0, 0, 0 }, home_race = "apex", exports = { "ore" } }, ctx)
ed.universeDay(u, f, 101, ctx)
ed.universeDay(u, f, 102, ctx)
local mb = ms.new("B", {}, 101)
ms.ensureItem(mb, "carrot", 100, tags.getItemParams("carrot", "food", ctx.tags, ctx.ecfg))
ed.stationStep(u, f, mb, 102, ctx)
local rec = u.known_stations[1]
t.approx(rec.category_snapshot.food, rec.availability.food, 1e-9, "delivery and universe agree on the signal")
t.check(mb.items.carrot.local_modifiers.supply_demand > 1, "delivered shortage is priced")
ms.applyTransaction(mb, "carrot", 400, false, ctx.ecfg)
ed.stationStep(u, f, mb, 102, ctx)
t.check(rec.player_stock.food < 0 and rec.category_snapshot.food < rec.availability.food, "player buy-out reaches the universe")

-- (d) + (e) simulacia bez hraca: 8 stanic, pridelene exporty, realne konvoje, FIS a dennik
local types, ecfg = elog.loadTypes(), elog.loadConfig()
local races = { "apex", "floran", "human", "hylotl" }
local function simulate(seed, days)
  local universe = tf.newUniverse(seed, 0)
  local factions = ed.newFactionState(0, ctx)
  for i = 1, 8 do
    local id = "st" .. i
    ed.registerStation(universe, factions, id, { world_coords = { (i - 1) % 4, math.floor((i - 1) / 4), 0 },
      home_race = races[(i - 1) % 4 + 1],
      exports = tf.assignExports(seed, id, cats, ctx.tfcfg.export_categories_per_station, ctx.tfcfg.export_bonus_categories) }, ctx)
  end
  local mem = storage.newMemoryBackend()
  mem.flush = function() end
  local log = elog.new({ backend = mem, types = types, cfg = ecfg, limits = util.deepCopy(ecfg.own), mode = "own",
    log = function() end, strict = true })
  log:open("u1")
  local emitter = emit.new({ log = log, cfg = ecfg, factions = ctx.factions, tfcfg = ctx.tfcfg, food_category = "food" })
  local c = ed.buildContext({ event_sink = function(info) emitter:onDay(info) end })
  local out = { universe = universe, log = log }
  for d = 1, days do
    local r = ed.universeDay(universe, factions, d, c)
    for _, act in pairs(r.actions) do
      if act.type == "RAISE_AGGRESSION" and not out.hunger_day then out.hunger_day = d end
      if act.type == "BLOCKADE" and not out.blockade_day then out.blockade_day = d end
      if act.war and not out.war_day then out.war_day = d end
    end
    for _, e in ipairs(log:query({ limit = 100 })) do
      if e.t == "market.shortage" and e.p.category == "food" and not out.shortage_day then out.shortage_day = e.d end
      if e.t == "market.surplus" and not out.surplus_day then out.surplus_day = e.d end
    end
  end
  return out
end
-- 20 galaxii: seed urcuje exporty. Galaxia, kde si kazda frakcia jedlo vyraba sama, hladuje neskor
-- (hunger = priemer sfery), preto 10 dni plati pre vacsinu a 20 dni pre vsetky.
local by10, by20, events, days = 0, 0, 0, {}
for i = 1, 20 do
  local s = simulate("seed" .. (i * 7919), 20)
  if s.war_day and s.war_day <= 10 then by10 = by10 + 1 end
  if s.war_day then by20 = by20 + 1 end
  if s.shortage_day then events = events + 1 end
  days[#days + 1] = tostring(s.hunger_day) .. "/" .. tostring(s.war_day) .. "/" .. tostring(s.shortage_day)
end
print("R3 day / war day / first food shortage event day: " .. table.concat(days, " "))
t.check(by10 >= 16, "(e) emergent war within 10 days in " .. by10 .. "/20 galaxies (>= 16)")
-- about 95 % of galaxies reach a war by day 20 (measured on 300 seeds), so a 20-seed sample needs room for two
t.check(by20 >= 18, "(e) hunger -> R3 -> blockade -> war within 20 days in " .. by20 .. "/20 galaxies (>= 18)")
t.check(events >= 16, "(d) market.shortage (food) reaches the event log in " .. events .. "/20 galaxies")

-- (d) hysterezia: udalost raz, koniec az nad shortage_end
local mem = storage.newMemoryBackend()
mem.flush = function() end
local log = elog.new({ backend = mem, types = types, cfg = ecfg, limits = util.deepCopy(ecfg.own), mode = "own",
  log = function() end, strict = true })
log:open("u1")
local emitter = emit.new({ log = log, cfg = ecfg, factions = ctx.factions, tfcfg = ctx.tfcfg, food_category = "food" })
local st = { station_id = "st1", exports = { "ore" } }
local function day(d, flow)
  supply.stepStation(st, cats, d, flow, false, ctx.tfcfg.base_magnitude, cfg)
  emitter:onDay({ day = d, actions = {}, faction_state = { factions = {}, events = {} }, universe = { known_stations = { st } } })
end
local function foodEvents(kind)
  local n = 0
  for _, e in ipairs(log:query({ limit = 100 })) do if e.t == kind and e.p.category == "food" then n = n + 1 end end
  return n
end
for d = 1, 15 do day(d) end
t.check(foodEvents("market.shortage") == 1 and foodEvents("market.shortage_end") == 0, "(d) shortage logged once while it lasts")
local d = 15
while foodEvents("market.shortage_end") == 0 and d < 30 do
  d = d + 1
  day(d, { { source_station = "A", dest_station = "st1", category = "food", magnitude = 0.12, depart_day = d - 1, arrive_day = d } })
end
t.check(foodEvents("market.shortage_end") == 1 and st.category_snapshot.food > ecfg.thresholds.shortage_end,
  "(d) convoys end the shortage above the hysteresis threshold")

-- a bonus export category without a single exporter in the galaxy is neutral (no permanent shortage)
do
  local function run(exports)
    local universe = tf.newUniverse("dormant", 0)
    local factions = ed.newFactionState(0, ctx)
    ed.registerStation(universe, factions, "a", { world_coords = { 0, 0, 0 }, home_race = "apex", exports = { "ore" } }, ctx)
    ed.registerStation(universe, factions, "b", { world_coords = { 9, 9, 0 }, home_race = "apex", exports = exports }, ctx)
    for d = 1, 20 do supply.universeDay(universe, factions, d, ctx) end
    return universe.known_stations[1].availability
  end
  local none = run({ "food" })
  t.check(none.crafting_material > 0.9, "no exporter: crafting material stays normal (" .. none.crafting_material .. ")")
  t.check(none.fuel < 0.7, "other categories without an exporter are still consumed")
  t.check(run({ "crafting_material" }).crafting_material < 0.7, "with an exporter it is consumed")
end

t.finish()
