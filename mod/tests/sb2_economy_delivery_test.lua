-- mod/tests/sb2_economy_delivery_test.lua – M5 groundwork (m4 doc 2.0.3-2.0.5, 2.2, 2.4):
-- prepareDelivery / stationStepWorld / commitDelivery, dedupe, outbound_events, globalny
-- strop inboxu, odohrany cas (playedStep), migracia universe v1 -> v2, sekciovany universe
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
t.compactGalaxy()
local ed = require("sb2_economy_day")
local tf = require("sb2_trade_flow")
local ms = require("sb2_market_state")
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

local function newCtx(over, day_over)
  local logs = {}
  local o = { log = function(m) logs[#logs + 1] = m end }
  for k, v in pairs(over or {}) do o[k] = v end
  local probe = ed.buildContext(o)
  if day_over then
    o.day_cfg = util.deepCopy(probe.day_cfg)
    for k, v in pairs(day_over) do o.day_cfg[k] = v end
  end
  local ctx = ed.buildContext(o)
  ctx.logs = logs
  return ctx
end

local function logged(ctx, needle)
  for i = 1, #ctx.logs do
    if string.find(ctx.logs[i], needle, 1, true) then return true end
  end
  return false
end

local function world(ctx, seed, day)
  local u = tf.newUniverse(seed or "seed1", day or 100)
  local f = ed.newFactionState(day or 100, ctx)
  ed.registerStation(u, f, "A", { world_coords = { 0, 0, 0 }, exports = { "ore" }, home_race = "apex" }, ctx)
  ed.registerStation(u, f, "B", { world_coords = { 1, 0, 0 }, home_race = "floran" }, ctx)
  ed.registerStation(u, f, "C", { world_coords = { 1, 1, 0 }, home_race = "human" }, ctx)
  ed.registerStation(u, f, "D", { world_coords = { 9, 9, 0 }, home_race = "human" }, ctx)
  u.known_stations[2].category_snapshot = { ore = 0.2 }
  u.known_stations[3].category_snapshot = { ore = 0.8 }
  return u, f
end

local function market(ctx, id, day)
  local s = ms.new(id, { 0, 0, 0 }, day)
  ms.ensureItem(s, "corefragment", 100, tags.getItemParams("corefragment", "ore", ctx.tags, ctx.ecfg))
  ms.ensureItem(s, "ironore", 50, tags.getItemParams("ironore", "ore", ctx.tags, ctx.ecfg))
  ms.recomputeAll(s, ctx.ecfg)
  return s
end

local ctx = newCtx()
t.check(ed.validateConfig(ctx.day_cfg) == true, "extended day config validates")
for _, name in ipairs({ "max_inbox_total", "max_clock_step_seconds", "delivered_ids_max" }) do
  local bad = util.deepCopy(ctx.day_cfg); bad[name] = 0
  t.expectError(function() ed.validateConfig(bad) end, name, name .. " must be positive")
end

-- 1. rozdelenie kroku stanice == stary stationStep (rovnaky stav po oboch cestach)
local u1, f1 = world(ctx); ed.universeDay(u1, f1, 101, ctx)
local u2, f2 = world(ctx); ed.universeDay(u2, f2, 101, ctx)
local mA, mB = market(ctx, "B", 100), market(ctx, "B", 100)
ed.stationStep(u1, f1, mA, 102, ctx)
local d = ed.prepareDelivery(u2, f2, "B", 102, ctx)
local res = ed.stationStepWorld(mB, d, 102, ctx)
ed.commitDelivery(u2, "B", d.delivery_id, res, ctx)
t.check(d.delivery_id == "B#1" and #d.trade_events >= 1 and d.station_id == "B" and d.world_seed == "seed1", "prepareDelivery builds a delivery with an id")
t.check(eq(mA, mB) and eq(u1, u2), "split steps give the same state as the wrapper")
t.check(u2.station_inbox.B == nil and u2.pending_deliveries.B == nil and u2.delivery_seq.B == 1, "commit drains inbox and clears the pending delivery")
t.check(mB.delivered_ids[1] == "B#1", "world side recorded the delivery id")
t.check(res.days_advanced == 2 and res.delivered_trade == #d.trade_events and res.duplicate == false and res.snapshot.ore ~= nil, "world result carries counts and snapshot")

-- 2. world strana nepotrebuje universe: delivery je cisty datovy balik (kopie)
local u3, f3 = world(ctx); ed.universeDay(u3, f3, 101, ctx)
local d3 = ed.prepareDelivery(u3, f3, "B", 102, ctx)
d3.trade_events[1].magnitude = 999
t.check(u3.station_inbox.B[1].magnitude ~= 999, "delivery holds copies, not inbox references")
t.expectError(function() ed.prepareDelivery(u3, f3, "ZZ", 102, ctx) end, "not registered", "unknown station errors")
t.expectError(function() ed.prepareDelivery(u3, f3, "B", 102.5, ctx) end, "integer", "fractional day errors")
t.expectError(function() ed.stationStepWorld(market(ctx, "C", 100), d3, 102, ctx) end, "different station", "delivery for another station refused")
local badd = ed.prepareDelivery(u3, f3, "B", 102, ctx)
badd.trade_events[1].item = nil
local mbad = market(ctx, "B", 100)
local snapshot_bad = util.deepCopy(mbad)
t.expectError(function() ed.stationStepWorld(mbad, badd, 102, ctx) end, "malformed", "malformed trade event refused")
t.check(eq(mbad, snapshot_bad), "malformed delivery leaves the market untouched")

-- 3. stratena odpoved: opakovane prepare = to iste doruceni, world dedupe, commit nic nestrati
local u4, f4 = world(ctx); ed.universeDay(u4, f4, 101, ctx)
local m4 = market(ctx, "B", 100)
local first = ed.prepareDelivery(u4, f4, "B", 102, ctx)
local r1 = ed.stationStepWorld(m4, first, 102, ctx)           -- world aplikoval, odpoved sa strati (warp)
local after_first = util.deepCopy(m4)
local late = { type = "trade_flow_arrival", item = "corefragment", magnitude = 0.2, day = 102, convoy_id = "late" }
late.eid = tf.nextEventId(u4)
u4.station_inbox.B[#u4.station_inbox.B + 1] = late          -- novy event po prvom prepare
local again = ed.prepareDelivery(u4, f4, "B", 102, ctx)
t.check(again.delivery_id == first.delivery_id and again.resumed and #again.trade_events == #first.trade_events, "retry returns the frozen delivery (late event waits)")
local r2 = ed.stationStepWorld(m4, again, 102, ctx)
t.check(r2.duplicate == true and r2.delivered_trade == 0 and #m4.delivered_ids == 1, "duplicate delivery is not applied twice")
t.check(eq(m4, after_first), "duplicate delivery leaves the market state unchanged")
t.check(logged(ctx, "duplicate delivery"), "duplicate is logged")
ed.commitDelivery(u4, "B", again.delivery_id, r2, ctx)
t.check(#u4.station_inbox.B == 1 and u4.station_inbox.B[1].convoy_id == "late" and u4.pending_deliveries.B == nil, "commit removes only the delivered events")
local snap_u4 = util.deepCopy(u4)
ed.commitDelivery(u4, "B", again.delivery_id, r2, ctx)
t.check(eq(u4, snap_u4), "committing twice is a no-op")
local next_d = ed.prepareDelivery(u4, f4, "B", 102, ctx)
t.check(next_d.delivery_id == "B#2" and #next_d.trade_events == 1 and not next_d.resumed, "next delivery carries only the late event")
local r3 = ed.stationStepWorld(m4, next_d, 102, ctx)
t.check(r3.delivered_trade == 1 and not r3.duplicate and #m4.delivered_ids == 2, "late event delivered once")
t.expectError(function() ed.commitDelivery(u4, "B", "B#9", { station_id = "B", delivery_id = "B#9", snapshot = {}, day = 102 }, ctx) end,
  "not the pending", "commit of an unknown delivery refused")
t.expectError(function() ed.commitDelivery(u4, "B", next_d.delivery_id, r1, ctx) end, "does not belong", "result of another delivery refused")

-- 4. delivered_ids je omedzeny
local small = newCtx(nil, { delivered_ids_max = 2 })
local u5, f5 = world(small)
local m5 = market(small, "B", 100)
for day = 101, 104 do
  ed.universeDay(u5, f5, day, small)
  u5.station_inbox.B = u5.station_inbox.B or {}   -- zaruci doruceni kazdy den
  u5.station_inbox.B[#u5.station_inbox.B + 1] = { type = "trade_flow_arrival", item = "corefragment", magnitude = 0.01, day = day, eid = tf.nextEventId(u5) }
  ed.stationStep(u5, f5, m5, day, small)
end
t.check(#m5.delivered_ids == 2 and m5.delivered_ids[2] == "B#" .. u5.delivery_seq.B, "delivered_ids bounded, newest kept")
t.check(logged(small, "delivered_ids pruned"), "pruning is logged")

-- 5. outbound_events: extreme_glut sa rozleje na susedov (nie na vzdialene), ack je idempotentny
local uo, fo = world(ctx)
local mSrc = market(ctx, "A", 100)
local tx = ms.applyTransaction(mSrc, "corefragment", 100000, true, ctx.ecfg)
t.check(tx.extreme ~= nil, "test setup: extreme glut created")
ed.stationStep(uo, fo, mSrc, 101, ctx)
t.check(uo.outbound_acked.A == 1, "outbound event acknowledged on the universe")
t.check(#(uo.station_event_inbox.B or {}) == 1 and #(uo.station_event_inbox.C or {}) == 1 and uo.station_event_inbox.D == nil
  and uo.station_event_inbox.A == nil, "glut routed to neighbors in range only")
local ev = uo.station_event_inbox.B[1]
t.check(ev.type == "regional_event" and ev.label == "extreme_glut_A" and ev.items[1] == "corefragment" and ev.magnitude < 0
  and ev.categories[1] == "*" and ev.eid ~= nil, "neighbor event is an item-scoped regional_event")
t.check(#mSrc.outbound_events == 1, "source keeps the event until the next delivery acks it")
local before_u = util.deepCopy(uo)
ed.stationStep(uo, fo, mSrc, 101, ctx)
t.check(eq(uo.station_event_inbox, before_u.station_event_inbox) and uo.outbound_acked.A == 1, "same outbound event is not routed twice")
ed.stationStep(uo, fo, mSrc, 102, ctx)
t.check(#mSrc.outbound_events == 0, "acked outbound event dropped from the market on the next delivery")
local mNb = market(ctx, "B", 100)
local price_before = mNb.items.corefragment.last_final_price
ed.stationStep(uo, fo, mNb, 101, ctx)
t.check(mNb.items.corefragment.regional_modifiers_cached.extreme_glut_A == ev.magnitude
  and mNb.items.ironore.regional_modifiers_cached.extreme_glut_A == nil, "neighbor market applies the glut to that item only")
t.check(mNb.items.corefragment.last_final_price < price_before, "glut lowers the neighbor price")
-- stratena odpoved s outbound eventom: druhy commit s tym istym eventom nic nezdvoji
local uo2, fo2 = world(ctx)
local mSrc2 = market(ctx, "A", 100)
ms.applyTransaction(mSrc2, "corefragment", 100000, true, ctx.ecfg)
local dl = ed.prepareDelivery(uo2, fo2, "A", 101, ctx)
local rs = ed.stationStepWorld(mSrc2, dl, 101, ctx)
ed.commitDelivery(uo2, "A", dl.delivery_id, rs, ctx)
ed.commitDelivery(uo2, "A", dl.delivery_id, rs, ctx)
t.check(#uo2.station_event_inbox.B == 1, "re-committing the same result routes nothing new")
local bad_out = util.deepCopy(rs); bad_out.outbound_events = { { seq = 5, item = "x" } }
t.expectError(function() ed.commitDelivery(uo2, "A", dl.delivery_id, bad_out, ctx) end, "malformed outbound", "malformed outbound event refused")

-- 6. globalny strop inboxov: najstarsie preč, pocitane a logovane
local cap = newCtx({ faction_events = function(day)
  local out = {}
  for i = 1, 4 do
    out[#out + 1] = { type = "regional_event", label = "spam" .. i, magnitude = 0.1, categories = { "*" }, day = day, expires_day = day + 3 }
  end
  return out
end }, { max_inbox_total = 6 })
local uc, fc = world(cap)
local rc = ed.universeDay(uc, fc, 101, cap)
local total = 0
for _, kind in ipairs({ "station_inbox", "station_event_inbox" }) do
  for _, list in pairs(uc[kind]) do total = total + #list end
end
t.check(total == 6, "inboxes capped at max_inbox_total")
t.check(rc.inbox_dropped > 0 and uc.inbox_dropped.total == rc.inbox_dropped, "drops are counted in result and universe state")
local per = 0
for _, n in pairs(uc.inbox_dropped.by_station) do per = per + n end
t.check(per == uc.inbox_dropped.total and uc.inbox_dropped.last_day == 101, "drops are attributed per station with the day")
t.check(logged(cap, "global inbox cap"), "cap drop is logged (not silent)")
local min_kept = math.huge
for _, kind in ipairs({ "station_inbox", "station_event_inbox" }) do
  for _, list in pairs(uc[kind]) do for _, e in ipairs(list) do if e.eid < min_kept then min_kept = e.eid end end end
end
t.check(min_kept > 1, "oldest events (lowest eid) were dropped first")
-- zmrazene doruceni sa nezahadzuje
local uf, ff = world(cap); ed.universeDay(uf, ff, 101, cap)
local fr = ed.prepareDelivery(uf, ff, "B", 101, cap)
local frozen = {}
for _, e in ipairs(fr.hook_events) do frozen[e.eid] = true end
tf.enforceInboxCap(uf, 1, cap)
local still = 0
for _, e in ipairs(uf.station_event_inbox.B or {}) do if frozen[e.eid] then still = still + 1 end end
t.check(#fr.hook_events + #fr.trade_events > 0 and still == #fr.hook_events, "events of a pending delivery are never dropped by the cap")
t.expectError(function() tf.enforceInboxCap(uf, 0, cap) end, "max_total", "bad cap refused")
-- per-station drop is counted as well
local ps = newCtx({ faction_events = function(day)
  return { { type = "regional_event", station_id = "B", label = "e", magnitude = 0.1, categories = { "*" }, day = day, expires_day = day + 1 } }
end }, { max_hook_inbox_per_station = 1 })
local up, fp = world(ps)
ed.universeDay(up, fp, 101, ps); ed.universeDay(up, fp, 102, ps)
t.check(up.inbox_dropped.by_station.B == 1 and up.inbox_dropped.total == 1, "per-station overflow is counted too")

-- 7. odohrany cas: playedStep
local up2, fp2 = world(ctx, "seed1", 100)
local pr = ed.playedStep(up2, fp2, 1, ctx)
t.check(pr.ran == 1 and pr.clock.day == 100 and up2.clock_seconds == 100 * 1800 + 1 and up2.economy_last_day == 100, "first step seeds the clock at the universe day")
pr = ed.playedStep(up2, fp2, 1, ctx)
t.check(pr.ran == 0 and pr.reason == "already_done", "same day: only the clock moves")
local days_ran = 0
for _ = 1, 361 do days_ran = days_ran + ed.playedStep(up2, fp2, 5, ctx).ran end
t.check(days_ran == 1 and up2.economy_last_day == 101, "crossing 1800 s runs exactly one economy day")
pr = ed.playedStep(up2, fp2, 100000, ctx)
t.check(pr.clock.reason == "clamped" and logged(ctx, "clamped"), "dt spike is clamped and logged")
t.expectError(function() ed.playedStep(up2, fp2, 0 / 0, ctx) end, "dt", "NaN dt errors")
local ua, fa = world(ctx, "seedP", 0)
local ub, fb = world(ctx, "seedP", 0)
for _ = 1, 1500 do ed.playedStep(ua, fa, 5, ctx) end
for _ = 1, 1500 do ed.playedStep(ub, fb, 5, ctx) end
t.check(eq(ua, ub) and eq(fa, fb) and ua.economy_last_day == 4, "played-time run is deterministic (7500 s = day 4)")
local ur, fr2 = world(ctx, "seedP", 0)
ur.economy_last_day = 50; ur.clock_seconds = 10 * 1800
pr = ed.playedStep(ur, fr2, 1, ctx)
t.check(pr.reason == "clock_backwards" and logged(ctx, "backwards"), "restored older clock is a logged no-op, never rewinds the universe")

-- 8. migracia universe v1 -> v2 s backupom
local old = { schema_version = 1, world_seed = "s", current_day = 7, economy_last_day = 7, next_convoy_seq = 3,
  known_stations = { { station_id = "A" }, { station_id = "B" } },
  station_inbox = { B = { { type = "trade_flow_arrival", item = "x", magnitude = 0.1, day = 8 }, { type = "trade_flow_arrival", item = "y", magnitude = 0.1, day = 9 } },
    A = { { type = "trade_flow_departure", item = "x", magnitude = 0.1, day = 7 } } },
  station_event_inbox = { A = { { type = "regional_event", label = "l", magnitude = 0.1, day = 7, categories = { "*" } } } } }
local mem = storage.newMemoryBackend()
mem.save(tf.UNIVERSE_KEY, old)
local mlog = {}
local mu = tf.loadUniverse(mem, { log = function(m) mlog[#mlog + 1] = m end, now = function() return "T" end })
t.check(mu.schema_version == 2 and #mu.migration_history == 1 and mu.migration_history[1].from == 1, "universe migrated v1 -> v2")
t.check(mem.load(tf.UNIVERSE_KEY .. "_bak_v1").schema_version == 1 and mem.load(tf.UNIVERSE_KEY).schema_version == 2, "v1 backup taken before the migration")
local seen, n = {}, 0
for _, kind in ipairs({ "station_inbox", "station_event_inbox" }) do
  for _, list in pairs(mu[kind]) do for _, e in ipairs(list) do t.check(e.eid ~= nil and not seen[e.eid], "migrated event has a unique eid"); seen[e.eid] = true; n = n + 1 end end
end
t.check(n == 4 and mu.next_event_seq == 5 and mu.inbox_dropped.total == 0 and mu.delivery_seq ~= nil and mu.pending_deliveries ~= nil, "counters and maps added")
t.check(mu.clock_seconds == nil, "clock is seeded lazily, not by the migration")
local mu_ctx = newCtx()
local mf = ed.newFactionState(7, mu_ctx)
ed.universeDay(mu, mf, 8, mu_ctx)
t.check(mu.economy_last_day == 8, "migrated universe runs")
local fut = storage.newMemoryBackend()
fut.save(tf.UNIVERSE_KEY, { schema_version = 3, world_seed = "s" })
t.expectError(function() tf.loadUniverse(fut) end, "P0", "newer universe schema still refuses")
t.check(fut.load(tf.UNIVERSE_KEY).schema_version == 3, "refusal leaves the stored state untouched")

-- 9. sekciovany universe + faction state cez ed.save / ed.load / runClock
local inner = storage.newMemoryBackend()
local ub2 = storage.newUniverseBackend(inner)
local us, fs2 = world(ctx)
ed.universeDay(us, fs2, 101, ctx)
ed.save(ub2, us, fs2, ctx)
local lu, lf = ed.load(ub2, ctx)
t.check(eq(lu, us) and eq(lf, fs2), "universe round trips through the sectioned backend")
t.check(inner.load("sb2_economy_global").sb2_sectioned == true and inner.load("sb2_economy_global__flows__g1") ~= nil, "universe is stored as manifest + parts")
ed.universeDay(us, fs2, 102, ctx)
ed.save(ub2, us, fs2, ctx)
t.check(ub2.lastSave.gen == 2 and eq(ed.load(ub2, ctx), us), "second save round trips")
local skipped = table.concat(ub2.lastSave.skipped, ",")
t.check(#ub2.lastSave.written >= 1 and #ub2.lastSave.written + #ub2.lastSave.skipped == 3, "save reports written and skipped sections (" .. skipped .. ")")
local r_a = ed.runClock(ub2, 103, ctx)
t.check(r_a.ran == 1 and ed.load(ub2, ctx).economy_last_day == 103, "runClock works on a sectioned backend")
local part_key = nil
for _, k in ipairs(inner.keys()) do if string.find(k, "__flows__", 1, true) then part_key = k end end
inner.delete(part_key)
t.expectError(function() ed.load(ub2, ctx) end, "is missing", "damaged universe is not loaded (fail-closed)")
t.expectError(function() ed.runClock(ub2, 104, ctx) end, "is missing", "runClock refuses to run on a damaged universe")

t.finish()
