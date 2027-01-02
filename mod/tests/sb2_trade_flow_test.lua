-- mod/tests/sb2_trade_flow_test.lua – trade-flow-v01.md 8.1: scheduler, inbox, znamienko,
-- blokada, retencia, trade_presence, schema, chybove stavy
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
t.compactGalaxy()
local sb2_config = require("sb2_config")
local tf = require("sb2_trade_flow")
local ms = require("sb2_market_state")
local fs = require("sb2_faction_state")
local tags = require("sb2_economy_tags")
local util = require("sb2_util")

local ecfg = sb2_config.load("/configs/sb2_economy.config")
-- Fixture: scheduler tests pin the three original items; the shipped list (commodities) is much larger and
-- convoy item selection is weighted-random (see section 15 below); here every category has <= items_per_convoy items.
local tc_shipped = sb2_config.load("/configs/sb2_economy_tags.config")
local tc = {}
for k, v in pairs(tc_shipped) do tc[k] = v end
tc.item_overrides = {}
for _, n in ipairs({ "liquidwater", "corefragment", "titaniumbar" }) do tc.item_overrides[n] = tc_shipped.item_overrides[n] end
local fcfg = sb2_config.load("/configs/sb2_factions.config")
local tfcfg = tf.loadConfig()
t.check(tf.validateConfig(tfcfg) == true, "shipped config validates")

local function newCtx(overrides)
  local cfg = util.deepCopy(tfcfg)
  for k, v in pairs(overrides or {}) do cfg[k] = v end
  local logs = {}
  return { cfg = cfg, tags = tc, factions = fcfg, log = function(m) logs[#logs + 1] = m end, logs = logs }
end

-- svet: A (ore export), B (dopyt 0.8), C (dopyt 0.2)
local function world(seed)
  local u = tf.newUniverse(seed or "seed1", 100)
  tf.registerStation(u, "A", { world_coords = { 0, 0, 0 }, exports = { "ore" }, home_race = "apex" })
  tf.registerStation(u, "B", { world_coords = { 1, 0, 0 } })
  tf.registerStation(u, "C", { world_coords = { 1, 1, 0 } })
  u.known_stations[2].category_snapshot = { ore = 0.2 }
  u.known_stations[3].category_snapshot = { ore = 0.8 }
  return u
end

local function marketFor(id, day)
  local s = ms.new(id, { 0, 0, 0 }, day)
  ms.ensureItem(s, "corefragment", 100, tags.getItemParams("corefragment", "ore", tc, ecfg))
  ms.recomputeAll(s, ecfg)
  return s
end

-- 1. schema + validacia
local u0 = world()
t.check(tf.validateUniverse(u0) == true and u0.schema_version == 2, "universe schema v2")
t.expectError(function() tf.validateUniverse({ schema_version = 99, world_seed = "x" }) end, "schema_version", "wrong universe schema refuses")
t.expectError(function() tf.validateUniverse({ schema_version = 2 }) end, "world_seed", "missing world_seed refuses")
t.expectError(function() tf.validateConfig({ schema_version = 1 }) end, "must be a number", "incomplete config refuses")
t.expectError(function() tf.newUniverse(nil) end, "world_seed", "newUniverse without seed errors")
t.expectError(function() tf.scheduleDay(u0, 101, { }) end, "ctx.cfg", "scheduleDay without cfg errors")
t.expectError(function() tf.scheduleDay(u0, "x", newCtx()) end, "day must be a number", "scheduleDay non-numeric day errors")
t.expectError(function() tf.registerStation(u0, "", {}) end, "station_id", "registerStation empty id errors")

-- 2. vyber trasy: A->B (dopyt 0.8) pred A->C (0.2)
local u = world()
local ctx = newCtx({ max_departures_per_day = 1 })
local made = tf.scheduleDay(u, 101, ctx)
t.check(#made == 1 and made[1].source_station == "A" and made[1].dest_station == "B", "first convoy goes A -> B (high demand)")
local c = made[1]
t.check(c.id == "convoy_000001" and c.category == "ore" and c.status == "departed" and c.created_by == "scheduler", "convoy record fields")
t.check(c.depart_day == 101 and c.arrive_day == 101 + 1 + 1, "travel_days = 1 + floor(dist 1 / 1)")
t.approx(c.magnitude, 0.12 * 1.3, 1e-9, "magnitude = base * clamp(0.5 + demand 0.8)")
t.check(c.items.corefragment ~= nil and c.items.corefragment >= 50 and c.items.corefragment <= 150, "items from tags fallback")
t.check(c.faction == "apex", "faction from home_race fallback")
t.check(u.next_convoy_seq == 2, "next_convoy_seq advanced")

-- 3. limity: max 1 konvoj za den, zdroj max raz, ciel max raz
u = world()
tf.registerStation(u, "D", { world_coords = { 0, 1, 0 }, exports = { "ore" } })
u.known_stations[4].category_snapshot = {}
ctx = newCtx({ max_departures_per_day = 5 })
made = tf.scheduleDay(u, 101, ctx)
local srcs, dsts, dup = {}, {}, false
for i = 1, #made do
  if srcs[made[i].source_station] or dsts[made[i].dest_station] then dup = true end
  srcs[made[i].source_station], dsts[made[i].dest_station] = true, true
end
t.check(#made == 2 and not dup, "one departure per source and per dest per day (got " .. #made .. ")")
u = world()
made = tf.scheduleDay(u, 101, newCtx({ max_departures_per_day = 1 }))
t.check(#made == 1, "max_departures_per_day = 1 gives one convoy")
u = world()
made = tf.scheduleDay(u, 101, newCtx({ max_active_convoys = 1 }))
tf.scheduleDay(u, 102, newCtx({ max_active_convoys = 1 }))
t.check(#u.trade_flows == 1, "max_active_convoys caps new convoys")

-- 4. determinizmus: dva identicke svety -> identicke konvoje a inboxy; iny seed sa smie lisit
local function snapshot(seed)
  local w = world(seed)
  tf.registerStation(w, "E", { world_coords = { 2, 0, 0 }, exports = { "ore" } })
  local cx = newCtx()
  tf.runDays(w, 100, cx)
  for d = 101, 105 do tf.runDays(w, d, cx) end
  return w
end
local w1, w2 = snapshot("seedX"), snapshot("seedX")
local function serialize(v)
  if type(v) ~= "table" then return tostring(v) end
  local parts = {}
  for _, k in ipairs(util.sortedKeys(v)) do parts[#parts + 1] = tostring(k) .. "=" .. serialize(v[k]) end
  return "{" .. table.concat(parts, ",") .. "}"
end
t.check(#w1.trade_flows > 0, "scheduler produced convoys over 5 days")
t.check(serialize(w1.trade_flows) == serialize(w2.trade_flows), "same state + seed = identical trade_flows")
t.check(serialize(w1.station_inbox) == serialize(w2.station_inbox), "same state + seed = identical inboxes")

-- 5. inbox: nenacitany svet, doruci sa pri nacitani, idempotentne, znamienko ceny
u = world()
tf.scheduleDay(u, 101, newCtx({ max_departures_per_day = 1 }))   -- A->B, arrive 103
t.check(#u.station_inbox.A == 1 and u.station_inbox.A[1].type == "trade_flow_departure" and u.station_inbox.A[1].day == 101, "departure queued in source inbox")
t.check(#u.station_inbox.B == 1 and u.station_inbox.B[1].type == "trade_flow_arrival" and u.station_inbox.B[1].day == 103, "arrival queued in dest inbox")
t.check(u.station_inbox.C == nil, "uninvolved station has no inbox")

local stateA = marketFor("A", 100)
stateA.day_index = 101
local before = stateA.items.corefragment.last_final_price
t.check(tf.deliverInbox(u, stateA, 101) == 1, "source inbox delivered on load")
ms.recomputeAll(stateA, ecfg)
t.check(stateA.items.corefragment.last_final_price > before, "departure raises source price (" .. before .. " -> " .. stateA.items.corefragment.last_final_price .. ")")
t.check(u.station_inbox.A == nil, "inbox drained")
local afterFirst = stateA.items.corefragment.last_final_price
t.check(tf.deliverInbox(u, stateA, 101) == 0, "second delivery is a no-op")
ms.recomputeAll(stateA, ecfg)
t.check(stateA.items.corefragment.last_final_price == afterFirst, "delivery idempotent: price unchanged")

local stateB = marketFor("B", 100)
-- hrac pride az v den 105: arrival (den 103) je uz minuly -> aplikuje sa tiez
t.check(tf.deliverInbox(u, stateB, 105) == 1, "stale inbox event still delivered")
ms.recomputeAll(stateB, ecfg)
t.check(stateB.items.corefragment.last_final_price < 100, "arrival lowers dest price (got " .. stateB.items.corefragment.last_final_price .. ")")

-- eventy z buducnosti ostanu v pending_events
u = world()
tf.scheduleDay(u, 101, newCtx({ max_departures_per_day = 1 }))
stateB = marketFor("B", 101)
tf.deliverInbox(u, stateB, 101)
t.check(#stateB.pending_events == 1 and stateB.pending_events[1].day == 103, "future arrival waits in pending_events")
ms.recomputeAll(stateB, ecfg)
t.check(stateB.items.corefragment.last_final_price == 100, "no price change before arrival day")
ms.applyPendingEvents(stateB, 103)
ms.recomputeAll(stateB, ecfg)
t.check(stateB.items.corefragment.last_final_price < 100, "price drops once arrival day is reached")
t.expectError(function() tf.deliverInbox(u, { station_id = nil }, 1) end, "station_id", "deliverInbox without station errors")
u.station_inbox.X = { { type = "trade_flow_arrival", item = "corefragment" } }
t.expectError(function() tf.deliverInbox(u, marketFor("X", 1), 1) end, "malformed", "malformed inbox event errors")
t.check(#u.station_inbox.X == 1, "malformed inbox is kept (not lost)")

-- 6. limit inboxu: najstarsie sa zahadzuju s logom
u = world()
ctx = newCtx({ max_inbox_per_station = 3, max_departures_per_day = 1, items_per_convoy = 1 })
for d = 1, 6 do
  u.trade_flows = {}
  tf.scheduleDay(u, d, ctx)
end
t.check(#u.station_inbox.A <= 3 and #u.station_inbox.B <= 3, "inbox capped at max_inbox_per_station")
local dropped = false
for i = 1, #ctx.logs do if string.find(ctx.logs[i], "dropped oldest", 1, true) then dropped = true end end
t.check(dropped, "dropping logs at info level")

-- 7. stary stav bez exports / station_inbox -> no-op bez chyby
local old = { schema_version = 2, world_seed = "s", known_stations = { { station_id = "A" }, { station_id = "B" } } }
t.check(#tf.scheduleDay(old, 5, newCtx()) == 0, "old state without exports is a no-op")
t.check(old.station_inbox ~= nil and old.next_convoy_seq == 1, "missing fields created lazily")
local lone = { schema_version = 2, world_seed = "s" }
t.check(#tf.scheduleDay(lone, 5, newCtx()) == 0, "state without stations is a no-op")
u = world()
u = tf.newUniverse("s", 0)
tf.registerStation(u, "A", { world_coords = { 0, 0, 0 }, exports = { "ore" } })
tf.registerStation(u, "Far", { world_coords = { 50, 0, 0 } })
t.check(#tf.scheduleDay(u, 1, newCtx()) == 0, "all routes beyond max_route_distance = no-op")

-- 8. blokada: aktivny FIS event v systeme ciela
u = world()
tf.registerStation(u, "B", { system_key = "system_1_0_0" })
local fstate = fs.new(100, fcfg)
fs.addEvent(fstate, { type = "blockade", faction = "floran", regional_key = "system_1_0_0", expires_day = 120 })
ctx = newCtx({ max_departures_per_day = 1 })
ctx.faction_state = fstate
made = tf.scheduleDay(u, 101, ctx)
t.check(made[1].blocked_by == "floran", "blockade by another faction sets blocked_by")
t.check(made[1].arrive_day == 101 + 2 + 2, "blockade delays arrival by 2 days")
t.approx(made[1].magnitude, 0.12 * 1.3 * 0.5, 1e-9, "blockade halves magnitude")
u = world()
tf.registerStation(u, "B", { system_key = "system_1_0_0" })
fstate = fs.new(100, fcfg)
fs.addEvent(fstate, { type = "blockade", faction = "apex", regional_key = "system_1_0_0", expires_day = 120 })
ctx.faction_state = fstate
made = tf.scheduleDay(u, 101, ctx)
t.check(made[1].blocked_by == nil and made[1].arrive_day == 103, "own-faction blockade does not delay")

-- 9. retencia + trade_presence
u = world()
ctx = newCtx({ max_departures_per_day = 1 })
tf.scheduleDay(u, 101, ctx)   -- arrive 103
t.check(#u.trade_flows == 1, "convoy stored")
t.approx(tf.tradePresence(u, "apex", "B", 103, tfcfg), 1.0, 1e-9, "trade_presence counts arrived apex convoy")
t.approx(tf.tradePresence(u, "floran", "B", 103, tfcfg), 0.0, 1e-9, "other faction has zero presence")
t.approx(tf.tradePresence(u, "apex", "B", 102, tfcfg), 0.0, 1e-9, "not arrived yet = no presence")
t.approx(tf.tradePresence(u, "apex", "B", 108, tfcfg), 0.0, 1e-9, "presence window is 5 days")
do  -- presenceByStation (denny krok) = tradePresence po dvojiciach
  local same = true
  for day = 100, 109 do
    local shares = tf.presenceByStation(u, day, tfcfg)
    for _, faction in ipairs({ "apex", "floran" }) do
      for _, sid in ipairs({ "A", "B" }) do
        local share = (shares[sid] or {})[faction] or 0
        same = same and share == tf.tradePresence(u, faction, sid, day, tfcfg)
      end
    end
  end
  t.check(same, "presenceByStation equals tradePresence for every station, faction and day")
end
u.trade_flows[1].arrive_day = 103
tf.refreshConvoys(u, 110, tfcfg)
t.check(#u.trade_flows == 1 and u.trade_flows[1].status == "arrived", "arrived convoy kept within retention")
tf.refreshConvoys(u, 111, tfcfg)
t.check(#u.trade_flows == 0, "arrived convoy older than retention_days removed")

-- 10. catch-up: najviac inactivity_threshold_days
u = world()
ctx = newCtx({ max_departures_per_day = 1, max_active_convoys = 100 })
ctx.inactivity_threshold_days = 5
tf.runDays(u, 100, ctx)
local ran = tf.runDays(u, 200, ctx)
t.check(ran == 5, "catch-up simulates at most 5 days (got " .. ran .. ")")
t.check(u.trade_flow_last_day == 200 and tf.runDays(u, 200, ctx) == 0, "runDays same day twice is a no-op")
local skipped = false
for i = 1, #ctx.logs do if string.find(ctx.logs[i], "skipped scheduling", 1, true) then skipped = true end end
t.check(skipped, "skipped days logged")

-- 11. storage: universe cez memory backend, schema version zachovana
local storage = require("sb2_storage")
local backend = storage.newMemoryBackend()
u = world()
tf.scheduleDay(u, 101, newCtx())
tf.saveUniverse(backend, u)
local loaded = tf.loadUniverse(backend)
t.check(loaded.schema_version == 2 and serialize(loaded.trade_flows) == serialize(u.trade_flows), "universe round-trips through storage")
t.check(tf.loadUniverse(storage.newMemoryBackend()) == nil, "missing universe loads as nil")
backend.save(tf.UNIVERSE_KEY, { schema_version = 9, world_seed = "s" })
t.expectError(function() tf.loadUniverse(backend) end, "schema", "newer universe schema refuses to load")

-- 12. success criterion: 4 stanice, 2 exporty, 5 dni, aspon jeden item o >= 30 % bez hraca
u = tf.newUniverse("success", 0)
tf.registerStation(u, "s1", { world_coords = { 0, 0, 0 }, exports = { "ore" } })
tf.registerStation(u, "s2", { world_coords = { 0, 1, 0 }, exports = { "ore" } })
tf.registerStation(u, "d1", { world_coords = { 1, 0, 0 } })
tf.registerStation(u, "d2", { world_coords = { 1, 1, 0 } })
ctx = newCtx({ items_per_convoy = 1 })
local ids = { "s1", "s2", "d1", "d2" }
local states = {}
for i = 1, #ids do states[ids[i]] = marketFor(ids[i], 0) end
local maxMove = 0
for day = 1, 5 do
  tf.runDays(u, day, ctx)
  for i = 1, #ids do
    local st = states[ids[i]]
    ms.dayTick(st, ecfg, u.world_seed)
    tf.deliverInbox(u, st, day)
    ms.recomputeAll(st, ecfg)
    local move = math.abs(st.items.corefragment.last_final_price - 100) / 100
    if move > maxMove then maxMove = move end
  end
end
t.check(maxMove >= 0.30, "price moves >= 30 percent within 5 days without player (max " .. maxMove .. ")")

-- 15. Item selection: deterministic, varied, weighted (trade-flow-v01.md 2.3a)
local function bigWorld(seed, count)
  local u = tf.newUniverse(seed, 100)
  tf.registerStation(u, "A", { world_coords = { 0, 0, 0 }, exports = { "ore" }, home_race = "apex" })
  tf.registerStation(u, "B", { world_coords = { 1, 0, 0 } })
  return u
end
local function itemKey(c)
  local names = {}
  for n in pairs(c.items) do names[#names + 1] = n end
  table.sort(names)
  return table.concat(names, ",")
end
local function convoyOn(seed, day, cctx)
  local u = bigWorld(seed)
  local made = tf.scheduleDay(u, day, cctx)
  t.check(#made == 1, "one convoy created on day " .. day)
  return made[1]
end
local shipped = newCtx({ items_per_convoy = 3 })
shipped.tags = tc_shipped
local first = convoyOn("seedX", 100, shipped)
t.check(itemKey(convoyOn("seedX", 100, shipped)) == itemKey(first), "same seed+day gives same items")
local distinct, always_alpha = {}, true
for day = 100, 129 do
  local k = itemKey(convoyOn("seedX", day, shipped))
  distinct[k] = true
  if k ~= "aegisaltore,coalore,corefragment" then always_alpha = false end
end
local ndistinct = 0
for _ in pairs(distinct) do ndistinct = ndistinct + 1 end
t.check(ndistinct >= 10, "30 days give varied item sets (" .. ndistinct .. ")")
t.check(not always_alpha, "no longer always the alphabetical first three")
t.check(itemKey(convoyOn("seedY", 100, shipped)) ~= itemKey(first) or itemKey(convoyOn("seedY", 101, shipped)) ~= itemKey(convoyOn("seedX", 101, shipped)),
  "different world seed changes selection")

-- weighting: heavy item picked far more often than light one (count 1)
local wctx = newCtx({ items_per_convoy = 1 })
wctx.tags = { category_defaults = { ore = { daily_turnover_baseline = 10 } },
  item_overrides = { heavyore = { category = "ore", daily_turnover_baseline = 900 },
                     lightore = { category = "ore", daily_turnover_baseline = 10 } } }
local heavy, light = 0, 0
for day = 1, 200 do
  local c = convoyOn("wseed", day, wctx)
  if c.items.heavyore then heavy = heavy + 1 else light = light + 1 end
end
t.check(heavy > light * 5, "weighting favours high turnover items (" .. heavy .. " vs " .. light .. ")")

-- small category (fewer items than count): all items, no error
local sctx = newCtx({ items_per_convoy = 3 })
sctx.tags = { category_defaults = { ore = { daily_turnover_baseline = 10 } },
  item_overrides = { onlyore = { category = "ore" }, twoore = { category = "ore" } } }
t.check(itemKey(convoyOn("s", 5, sctx)) == "onlyore,twoore", "small category carries all its items")

-- empty category: route skipped with info log, no convoy, no error
local ectx = newCtx({ items_per_convoy = 3 })
ectx.tags = { category_defaults = { ore = { daily_turnover_baseline = 10 } }, item_overrides = {} }
local eu = bigWorld("e")
t.check(#tf.scheduleDay(eu, 5, ectx) == 0, "empty category creates no convoy")
t.check(#ectx.logs > 0, "empty category logged")

-- selection cost: 124-item category stays well under 1 ms per route
local clock0 = os.clock()
for day = 1, 200 do bigWorld("perf"); convoyOn("perf", day, shipped) end
t.check((os.clock() - clock0) / 200 < 0.005, "item selection is cheap")

t.finish()
