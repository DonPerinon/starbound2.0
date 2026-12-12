-- mod/tests/sb2_economy_day_test.lua – sb2_economy_day: determinizmus, idempotencia,
-- catch-up cap, poradie krokov, inbox nenacitanej stanice, storage round trip, chyby
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local ed = require("sb2_economy_day")
local tf = require("sb2_trade_flow")
local ms = require("sb2_market_state")
local fs = require("sb2_faction_state")
local storage = require("sb2_storage")
local tags = require("sb2_economy_tags")
local util = require("sb2_util")

local function eq(a, b)
  if type(a) ~= type(b) then return false end
  if type(a) ~= "table" then return a == b end
  for k, v in pairs(a) do if not eq(v, b[k]) then return false end end
  for k in pairs(b) do if a[k] == nil then return false end end
  return true
end

local function newCtx(over)
  local logs = {}
  local o = { log = function(m) logs[#logs + 1] = m end }
  for k, v in pairs(over or {}) do o[k] = v end
  local ctx = ed.buildContext(o)
  ctx.logs = logs
  return ctx
end

-- svet: A exportuje ore (apex), B a C maju dopyt
local function world(ctx, seed, day)
  local u = tf.newUniverse(seed or "seed1", day or 100)
  local f = ed.newFactionState(day or 100, ctx)
  ed.registerStation(u, f, "A", { world_coords = { 0, 0, 0 }, exports = { "ore" }, home_race = "apex" }, ctx)
  ed.registerStation(u, f, "B", { world_coords = { 1, 0, 0 }, home_race = "floran" }, ctx)
  ed.registerStation(u, f, "C", { world_coords = { 1, 1, 0 }, home_race = "human" }, ctx)
  u.known_stations[2].category_snapshot = { ore = 0.2 }
  u.known_stations[3].category_snapshot = { ore = 0.8 }
  return u, f
end

local function market(ctx, id, day)
  local s = ms.new(id, { 0, 0, 0 }, day)
  ms.ensureItem(s, "corefragment", 100, tags.getItemParams("corefragment", "ore", ctx.tags, ctx.ecfg))
  ms.recomputeAll(s, ctx.ecfg)
  return s
end

-- 1. config + hodiny + chyby
local ctx = newCtx()
t.check(ed.validateConfig(ctx.day_cfg) == true, "shipped config validates")
t.check(ed.dayFromClock(12.9) == 12 and ed.dayFromClock(0) == 0, "dayFromClock floors")
t.expectError(function() ed.dayFromClock(-1) end, "clock", "negative clock errors")
t.expectError(function() ed.dayFromClock("5") end, "clock", "string clock errors")
t.expectError(function() ed.dayFromClock(0 / 0) end, "clock", "NaN clock errors")
t.expectError(function() ed.validateConfig({ schema_version = 2 }) end, "schema_version", "bad config schema errors")
t.expectError(function() ed.validateContext({}) end, "config", "empty ctx errors")
local u0, f0 = world(ctx)
t.expectError(function() ed.universeDay(u0, f0, 101.5, ctx) end, "integer", "fractional day errors")
t.expectError(function() ed.universeDay(u0, { schema_version = 9 }, 101, ctx) end, "schema_version", "bad faction state errors")
t.expectError(function() ed.universeDay({ schema_version = 99 }, f0, 101, ctx) end, "schema_version", "bad universe errors")
t.expectError(function()
  ed.universeDay(u0, f0, 101, newCtx({ faction_events = function() return { { type = "x" } } end }))
end, "event #1", "malformed hook event errors")
t.expectError(function() ed.stationStep(u0, f0, market(ctx, "ZZ", 100), 101, ctx) end, "not registered", "unregistered station errors")

-- 2. jeden den: konvoj + FIS bezi, idempotencia
local u, f = world(ctx)
local r = ed.universeDay(u, f, 101, ctx)
t.check(r.ran == 1 and r.convoys >= 1 and r.skipped == 0, "one day runs scheduler")
t.check(f.day == 101 and u.economy_last_day == 101, "FIS day and universe day advanced")
local snapshot = util.deepCopy(u)
local fsnap = util.deepCopy(f)
local r2 = ed.universeDay(u, f, 101, ctx)
t.check(r2.ran == 0 and r2.reason == "already_done", "same day again is a no-op")
t.check(eq(u, snapshot) and eq(f, fsnap), "no-op leaves state untouched")
local r3 = ed.universeDay(u, f, 100, ctx)
t.check(r3.ran == 0 and r3.reason == "clock_backwards", "backwards clock ignored")
local warned = false
for i = 1, #ctx.logs do if string.find(ctx.logs[i], "backwards", 1, true) then warned = true end end
t.check(warned, "backwards clock is logged")

-- 3. determinizmus
local ua, fa = world(newCtx())
local ub, fb = world(newCtx())
ed.universeDay(ua, fa, 103, newCtx())
ed.universeDay(ub, fb, 103, newCtx())
t.check(eq(ua, ub) and eq(fa, fb), "identical inputs give identical state")

-- 4. catch-up cap (threshold 5)
local uc, fc = world(ctx)
ed.universeDay(uc, fc, 101, ctx)
local rc = ed.universeDay(uc, fc, 101 + 30, ctx)
t.check(rc.ran == ctx.ecfg.inactivity_threshold_days, "catch-up simulates only threshold days")
t.check(rc.skipped == 30 - ctx.ecfg.inactivity_threshold_days, "catch-up reports skipped days")
t.check(uc.economy_last_day == 131, "catch-up lands on target day")
local cl = false
for i = 1, #ctx.logs do if string.find(ctx.logs[i], "catch-up", 1, true) then cl = true end end
t.check(cl, "catch-up skip is logged")
local ud, fd = world(ctx)
ed.universeDay(ud, fd, 101, ctx)
local rd = ed.universeDay(ud, fd, 103, ctx)
t.check(rd.ran == 2 and rd.skipped == 0, "short gap simulates every missed day")
-- prvy beh iba cielovy den
local ue, fe = world(ctx)
t.check(ed.universeDay(ue, fe, 500, ctx).ran == 1, "first run simulates only the target day")

-- 5. poradie: scheduler pred FIS, hook po FIS vidi cerstvy faction state a konvoje
local order = {}
local uo, fo = world(ctx)
local hook = function(day, universe, fstate)
  order[#order + 1] = { day = day, fday = fstate.day, convoys = #universe.trade_flows }
  return nil
end
ed.universeDay(uo, fo, 101, newCtx({ faction_events = hook }))
t.check(#order == 1 and order[1].day == 101 and order[1].fday == 101 and order[1].convoys >= 1,
  "hook runs after scheduler and FIS in the same day")
ed.universeDay(uo, fo, 102, newCtx({ faction_events = hook }))
ed.universeDay(uo, fo, 102, newCtx({ faction_events = hook }))
t.check(#order == 2, "hook not re-run on idempotent repeat")

-- 6. inbox nenacitanej stanice + hook eventy + stationStep
local hctx = newCtx({ faction_events = function(day)
  return { { type = "regional_event", station_id = "B", label = "test_embargo", magnitude = 0.25, categories = { "*" },
    day = day, expires_day = day + 5 } }
end })
local us, fsx = world(hctx)
ed.universeDay(us, fsx, 101, hctx)
local boxed = #(us.station_inbox["B"] or {})
t.check(boxed >= 1, "unloaded station B accumulates inbox events")
t.check(#us.station_event_inbox["B"] == 1 and us.station_event_inbox["C"] == nil, "hook event routed to named station only")
local mB = market(hctx, "B", 100)
local before = mB.items.corefragment.last_final_price
local out = ed.stationStep(us, fsx, mB, 102, hctx)
t.check(out.days_advanced == 2 and out.delivered_trade == boxed and out.delivered_events == 1, "station step delivers both inboxes")
t.check(us.station_inbox["B"] == nil and us.station_event_inbox["B"] == nil, "inboxes drained")
t.check(mB.day_index == 102 and mB.last_recompute_day == 102, "station advanced and recomputed")
t.check(mB.items.corefragment.regional_modifiers_cached.test_embargo ~= nil, "hook event applied to prices")
t.check(us.known_stations[2].snapshot_day == 102 and us.known_stations[2].category_snapshot.ore ~= nil, "snapshot recorded")
t.check(mB.items.corefragment.last_final_price ~= before, "price changed by delivered events")
-- idempotencia stationStep
local mBsnap = util.deepCopy(mB)
local usnap = util.deepCopy(us)
local out2 = ed.stationStep(us, fsx, mB, 102, hctx)
t.check(out2.days_advanced == 0 and out2.delivered_trade == 0 and out2.delivered_events == 0, "second station step delivers nothing")
t.check(eq(mB, mBsnap) and eq(us, usnap), "station step twice in a day is a no-op")

-- 7. blokada z FIS sa prejavi cez toModifiers
local ub2, fb2 = world(ctx)
local ev = fs.addEvent(fb2, { type = "blockade", faction = "apex", regional_key = "system_1_0_0",
  target_station = "B", started_day = 100, expires_day = 114 })
local mB2 = market(ctx, "B", 100)
ed.stationStep(ub2, fb2, mB2, 101, ctx)
t.approx(mB2.items.corefragment.regional_modifiers_cached.blockade_apex, ctx.factions.effects.blockade_price_modifier, 1e-9,
  "blockade modifier reaches station market")
ed.stationStep(ub2, nil, market(ctx, "C", 100), 101, ctx)
t.check(true, "stationStep works without faction state")

-- 8. storage round trip (memory backend)
local backend = storage.newMemoryBackend()
local r1 = ed.runClock(backend, 101.4, ctx, "seedX")
t.check(r1.created and r1.ran == 1, "runClock creates a new universe")
local lu, lf = ed.load(backend, ctx)
t.check(lu ~= nil and lf ~= nil and lu.economy_last_day == 101 and lu.world_seed == "seedX", "state round trips through backend")
local r2b = ed.runClock(backend, 101.9, ctx, "seedX")
t.check(r2b.ran == 0 and r2b.reason == "already_done" and not r2b.created, "runClock same day is a no-op")
local lu2 = ed.load(backend, ctx)
t.check(eq(lu, lu2), "no-op does not alter stored state")
local r3b = ed.runClock(backend, 104, ctx, "ignored")
t.check(r3b.ran == 3 and ed.load(backend, ctx).economy_last_day == 104, "runClock continues from stored state")
-- mem vs priamy beh: rovnaky vysledok
local um, fm = world(ctx)
local b2 = storage.newMemoryBackend()
ed.save(b2, um, fm, ctx)
ed.runClock(b2, 101, ctx)
local um2, fm2 = world(ctx)
ed.universeDay(um2, fm2, 101, ctx)
local lm = ed.load(b2, ctx)
t.check(eq(lm, um2), "stored-and-resumed run equals direct run")

-- 9. chyby storage
t.expectError(function() ed.runClock(storage.newMemoryBackend(), 5, ctx, nil) end, "world_seed", "new universe without seed errors")
local bad = storage.newMemoryBackend()
bad.save("sb2_economy_global", util.deepCopy(lu))
t.expectError(function() ed.runClock(bad, 105, ctx, "x") end, "out of sync", "missing faction state refuses")
local future = storage.newMemoryBackend()
local fu = util.deepCopy(lu); fu.schema_version = 99
future.save("sb2_economy_global", fu)
future.save("sb2_faction_state", util.deepCopy(lf))
t.expectError(function() ed.runClock(future, 105, ctx, "x") end, "schema", "newer universe schema refuses to load")

t.finish()
