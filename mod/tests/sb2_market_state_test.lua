-- mod/tests/sb2_market_state_test.lua – 2.1, 4.1, 6.1–6.3
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local sb2_config = require("sb2_config")
local ms = require("sb2_market_state")
local tags = require("sb2_economy_tags")

local cfg = sb2_config.load("/configs/sb2_economy.config")
local tc = sb2_config.load("/configs/sb2_economy_tags.config")
tags.validate(tc)

local function fresh()
  local s = ms.new("outpost_terramart_01", { 123, 456, 7 }, 145)
  ms.ensureItem(s, "liquidwater", 5, tags.getItemParams("liquidwater", "food", tc, cfg))
  ms.ensureItem(s, "corefragment", 30, tags.getItemParams("corefragment", "ore", tc, cfg))
  ms.ensureItem(s, "titaniumbar", 12, tags.getItemParams("titaniumbar", "refined_metal", tc, cfg))
  ms.recomputeAll(s, cfg)
  return s
end

local s = fresh()
t.check(ms.validate(s) == true, "fresh state validates")
t.check(s.schema_version == 2 and s.day_index == 145, "schema v2, day index kept")
t.check(s.items.liquidwater.params.daily_turnover_baseline == 600, "item carries its params")
t.check(s.items.liquidwater.last_final_price == 5, "fresh item price equals base")
t.expectError(function() ms.ensureItem(s, "newitem", nil, {}) end, "base_price", "ensureItem without base errors")
t.expectError(function() ms.validate({ schema_version = 1 }) end, "schema_version", "wrong schema refuses")

-- recompute with universe context refreshes caches and reasons
local r = ms.recomputeItem(s, "corefragment", cfg, { regional = { regional_blockade_apex = 0.30 }, global = { faction_floran_hunger = 1.18 } })
t.check(r.final_price == 46, "blockade + hunger price 30*1.3*1.18 = 46 (got " .. r.final_price .. ")")
t.check(s.items.corefragment.top_reasons_cache[1].label == "regional_blockade_apex", "top reason cached after recompute")
t.check(s.last_recompute_day == 145, "recompute stamps day")
t.check(ms.isStale(s, cfg) == false, "not stale right after recompute")

-- transaction: sell 500 water (baseline 600) -> share 0.83, pressure ~ -0.335, price 5 -> 3
s = fresh()
local tx = ms.applyTransaction(s, "liquidwater", 500, true, cfg)
t.approx(tx.share, 500 / 600, 1e-9, "share computed against item baseline")
t.approx(tx.pressure, -0.15 * math.log(1 + (500 / 600) * 10), 1e-9, "sell pressure matches formula")
t.check(s.items.liquidwater.last_final_price == 3, "price drops after big sell (got " .. s.items.liquidwater.last_final_price .. ")")
t.check(s.daily_turnover.liquidwater == 500, "daily turnover accumulates")
t.check(tx.extreme == nil, "no extreme event below 5x baseline")
-- cumulative: splitting into small sells still accumulates (no exploit)
for _ = 1, 10 do ms.applyTransaction(s, "liquidwater", 500, true, cfg) end
t.approx(s.items.liquidwater.player_pressure, -0.5, 1e-9, "pressure caps at -0.5 over many sells")

-- extreme glut: > 5x baseline in one go -> outbound neighbor event
s = fresh()
tx = ms.applyTransaction(s, "corefragment", 500, true, cfg)   -- baseline 80 -> share 6.25
t.check(tx.extreme ~= nil and tx.extreme.type == "extreme_glut", "extreme glut event created")
t.approx(tx.extreme.magnitude, -0.10, 1e-9, "neighbor modifier -10%")
t.check(tx.extreme.expires_day == 145 + 1 + 3 and tx.extreme.target == "neighbors", "event targets neighbors for 3 days")
t.check(#s.outbound_events == 1, "outbound event queued on state")
tx = ms.applyTransaction(s, "corefragment", 500, false, cfg)
t.check(tx.extreme.type == "extreme_scarcity" and tx.extreme.magnitude > 0, "extreme buy creates scarcity event")
t.expectError(function() ms.applyTransaction(s, "ghost", 1, true, cfg) end, "unknown item", "transaction on unknown item errors")

-- KI-018: player attribution (biggest gross volume wins, tie keeps leader, name only, daily reset)
s = fresh()
ms.applyTransaction(s, "liquidwater", 100, true, cfg, "Ann")
t.check(s.items.liquidwater.pressure_player == "Ann", "first named transaction sets pressure_player")
ms.applyTransaction(s, "liquidwater", 100, true, cfg, "Bob")
t.check(s.items.liquidwater.pressure_player == "Ann", "tie keeps the current leader")
ms.applyTransaction(s, "liquidwater", 50, false, cfg, "Bob")
t.check(s.items.liquidwater.pressure_player == "Bob" and s.items.liquidwater.pressure_by_player.Bob == 150, "biggest gross volume (buy + sell) leads")
ms.applyTransaction(s, "liquidwater", 10, true, cfg)
t.check(s.items.liquidwater.pressure_player == "Bob", "anonymous transaction does not change attribution")
t.expectError(function() ms.applyTransaction(s, "liquidwater", 1, true, cfg, 42) end, "player must be", "non-string player is an error")
t.expectError(function() ms.applyTransaction(s, "liquidwater", 1, true, cfg, "") end, "player must be", "empty player is an error")
for i = 1, 12 do ms.applyTransaction(s, "liquidwater", 1, true, cfg, "P" .. i) end
local nn = 0
for _ in pairs(s.items.liquidwater.pressure_by_player) do nn = nn + 1 end
t.check(nn == ms.PLAYER_TRACK_CAP, "attribution tracks at most PLAYER_TRACK_CAP names")
t.check(ms.validate(s) == true, "state with attribution validates")
ms.dayTick(s, cfg, "w")
t.check(s.items.liquidwater.pressure_player == nil and s.items.liquidwater.pressure_by_player == nil, "day tick clears attribution")

-- day tick: resets, decays, jitters deterministically, applies events
s = fresh()
s.items.corefragment.local_modifiers.supply_demand = 1.5
ms.applyTransaction(s, "liquidwater", 100, true, cfg)
ms.queueEvent(s, { type = "trade_flow_arrival", item = "titaniumbar", magnitude = 0.12, day = 146 })
ms.queueEvent(s, { type = "regional_event", label = "regional_blockade_apex", magnitude = 0.30, day = 146, expires_day = 148, categories = { "*" } })
ms.queueEvent(s, { type = "trade_flow_arrival", item = "titaniumbar", magnitude = 0.50, day = 150 })
ms.dayTick(s, cfg, "seedA")
t.check(s.day_index == 146, "day advances")
t.check(s.items.liquidwater.player_pressure == 0 and s.daily_turnover.liquidwater == 0, "pressure and turnover reset")
t.approx(s.items.corefragment.local_modifiers.supply_demand, 1.0 + 0.5 * 0.85, 1e-9, "local modifier decays by category factor")
t.approx(s.items.titaniumbar.regional_modifiers_cached.trade_flow, -0.12, 1e-9, "arrival lowers price via trade_flow")
t.approx(s.items.titaniumbar.regional_modifiers_cached.regional_blockade_apex, 0.30, 1e-9, "regional event applied to all items")
t.check(#s.pending_events == 1 and s.pending_events[1].day == 150, "future event stays pending")
local jittered = 0
for _, item in pairs(s.items) do if item.jitter ~= 0 then jittered = jittered + 1 end end
t.check(jittered == 1, "exactly one item gets jitter per day")
local s2 = fresh(); s2.items.corefragment.local_modifiers.supply_demand = 1.5
ms.applyTransaction(s2, "liquidwater", 100, true, cfg)
ms.queueEvent(s2, { type = "trade_flow_arrival", item = "titaniumbar", magnitude = 0.12, day = 146 })
ms.queueEvent(s2, { type = "regional_event", label = "regional_blockade_apex", magnitude = 0.30, day = 146, expires_day = 148, categories = { "*" } })
ms.dayTick(s2, cfg, "seedA")
local same = true
for name, item in pairs(s.items) do if item.jitter ~= s2.items[name].jitter then same = false end end
t.check(same, "jitter is deterministic for same seed/station/day (co-op)")
local s3 = fresh(); ms.dayTick(s3, cfg, "seedB")
local differs = false
for name, item in pairs(s.items) do if item.jitter ~= s3.items[name].jitter then differs = true end end
t.check(differs, "different world seed gives different jitter")

-- active source keeps blockade flat until expiry, then decays
ms.dayTick(s, cfg, "seedA")   -- 147
t.approx(s.items.titaniumbar.regional_modifiers_cached.regional_blockade_apex, 0.30, 1e-9, "active blockade does not decay (day 147 < 148)")
ms.dayTick(s, cfg, "seedA")   -- 148 (expires)
t.approx(s.items.titaniumbar.regional_modifiers_cached.regional_blockade_apex, 0.30 * 0.90, 1e-9, "blockade decays after expiry")
t.check(s.items.titaniumbar.active_sources.regional_blockade_apex == nil, "expired source cleared")

-- catch-up 6.1: batch decay equals n single ticks for modifiers (jitter aside)
local a = fresh(); a.items.corefragment.local_modifiers.supply_demand = 1.8
local b = fresh(); b.items.corefragment.local_modifiers.supply_demand = 1.8
t.check(ms.advanceTo(a, 145, cfg, "s") == 0, "advanceTo same day is a no-op")
ms.advanceTo(a, 150, cfg, "s")      -- 5 days: loop
ms.advanceTo(b, 165, cfg, "s")      -- 20 days: batch
t.check(a.day_index == 150 and b.day_index == 165, "both states reach target day")
t.approx(a.items.corefragment.local_modifiers.supply_demand, 1.0 + 0.8 * 0.85 ^ 5, 1e-9, "5 looped ticks decay 0.85^5")
t.approx(b.items.corefragment.local_modifiers.supply_demand, 1.0 + 0.8 * 0.85 ^ 20, 1e-9, "20-day batch decays 0.85^20 in one step")
t.check(b.items.corefragment.local_modifiers.supply_demand < 1.04, "after ~20 idle days modifier is near base")

-- KI-006: event.categories filtruje itemy podla item.params.category ("*" = vsetky)
local c1 = fresh()
ms.queueEvent(c1, { type = "regional_event", label = "embargo_ore", magnitude = 0.20, day = 146, expires_day = 150, categories = { "ore" } })
ms.queueEvent(c1, { type = "global_event", label = "boom_food_metal", magnitude = 1.10, day = 146, categories = { "food", "refined_metal" } })
ms.dayTick(c1, cfg, "seedC")
t.approx(c1.items.corefragment.regional_modifiers_cached.embargo_ore, 0.20, 1e-9, "category event hits matching item (ore)")
t.check(c1.items.liquidwater.regional_modifiers_cached.embargo_ore == nil and c1.items.titaniumbar.regional_modifiers_cached.embargo_ore == nil, "category event skips other categories")
t.check(c1.items.corefragment.active_sources.embargo_ore == 150 and c1.items.liquidwater.active_sources.embargo_ore == nil, "active source only on matched item")
t.approx(c1.items.liquidwater.global_modifiers_cached.boom_food_metal, 1.10, 1e-9, "multi-category global event hits food")
t.approx(c1.items.titaniumbar.global_modifiers_cached.boom_food_metal, 1.10, 1e-9, "multi-category global event hits refined_metal")
t.check(c1.items.corefragment.global_modifiers_cached.boom_food_metal == nil, "multi-category global event skips ore")
local c2 = fresh()
ms.queueEvent(c2, { type = "regional_event", label = "all_hit", magnitude = 0.10, day = 146, categories = { "*" } })
ms.queueEvent(c2, { type = "regional_event", label = "none_hit", magnitude = 0.10, day = 146, categories = { "no_such_category" } })
ms.dayTick(c2, cfg, "seedC")
local all_ok = true
for _, item in pairs(c2.items) do
  if item.regional_modifiers_cached.all_hit ~= 0.10 or item.regional_modifiers_cached.none_hit ~= nil then all_ok = false end
end
t.check(all_ok, '"*" hits every item; unknown category hits none')
t.expectError(function() ms.queueEvent(fresh(), { type = "regional_event", label = "x", magnitude = 0.1, day = 146 }) end, "categories", "regional event without categories errors")
t.expectError(function() ms.queueEvent(fresh(), { type = "global_event", label = "x", magnitude = 1.1, day = 146, categories = {} }) end, "categories", "empty categories errors")
t.expectError(function() ms.queueEvent(fresh(), { type = "global_event", label = "x", magnitude = 1.1, day = 146, categories = "*" }) end, "categories", "non-list categories errors")
t.expectError(function() ms.queueEvent(fresh(), { type = "regional_event", label = "x", magnitude = 0.1, day = 146, categories = { 5 } }) end, "categories", "non-string category errors")
-- primo vlozeny (obisiel queueEvent) event bez categories padne pri aplikacii
local c3 = fresh()
c3.pending_events[1] = { type = "regional_event", label = "raw", magnitude = 0.1, day = 146 }
t.expectError(function() ms.dayTick(c3, cfg, "seedC") end, "categories", "apply of event without categories errors")

-- migracia v1 -> v2: stare pending eventy dostanu {"*"} (povodne spravanie), reason sa prenasa
local mig = require("sb2_migrations")
local old = fresh()
old.schema_version = 1
old.pending_events = { { type = "regional_event", label = "old_block", magnitude = 0.3, day = 146 }, { type = "trade_flow_arrival", item = "titaniumbar", magnitude = 0.1, day = 146 } }
local res = mig.migrate(ms.STATE_TYPE, old, ms.SCHEMA_VERSION, { backup = function() return true end })
t.check(res.migrated and res.state.schema_version == 2 and res.state.pending_events[1].categories[1] == "*", "v1 -> v2 migration adds categories {*}")
t.check(res.state.pending_events[2].categories == nil and old.pending_events[1].categories == nil, "migration leaves trade_flow alone and input untouched")
ms.validate(res.state)
ms.dayTick(res.state, cfg, "seedC")
t.approx(res.state.items.corefragment.regional_modifiers_cached.old_block, 0.3, 1e-9, "migrated event applies to all items")

-- reason ({key, params}) event sa prenesie do breakdown riadkov (KI-007)
local c4 = fresh()
local war_reason = { key = "faction_econ.war", params = { { i18n = "faction.apex" }, { i18n = "faction.floran" } } }
ms.queueEvent(c4, { type = "global_event", label = "war_apex_floran", magnitude = 1.05, day = 146, expires_day = 160, categories = { "*" }, reason = war_reason })
ms.dayTick(c4, cfg, "seedC")
local found = nil
for _, r in ipairs(ms.breakdownRows(c4, cfg)[1].top_reasons) do if r.label == "war_apex_floran" then found = r end end
t.check(found ~= nil and found.reason ~= nil and found.reason.key == "faction_econ.war", "event reason travels to breakdown top_reasons")

-- breakdown rows for sb2_market terminal (5.4)
local rows = ms.breakdownRows(s, cfg)
t.check(#rows == 3 and rows[1].item == "corefragment" and rows[3].item == "titaniumbar", "breakdown rows sorted by item name")
t.check(type(rows[1].m_local) == "number" and type(rows[1].delta_pct) == "number", "rows carry layer values and delta")

-- M5 groundwork: delivered_ids (bounded), outbound seq/ack, item-filtered events
s = fresh()
t.check(ms.hasDelivered(s, "x#1") == false, "no delivered ids on fresh state")
t.check(ms.markDelivered(s, "x#1", 3) == 0 and ms.hasDelivered(s, "x#1"), "markDelivered records id")
t.check(ms.markDelivered(s, "x#1", 3) == 0 and #s.delivered_ids == 1, "markDelivered is idempotent")
ms.markDelivered(s, "x#2", 3); ms.markDelivered(s, "x#3", 3)
t.check(ms.markDelivered(s, "x#4", 3) == 1 and #s.delivered_ids == 3, "list is bounded, one pruned")
t.check(not ms.hasDelivered(s, "x#1") and ms.hasDelivered(s, "x#4"), "oldest id pruned first")
t.expectError(function() ms.markDelivered(s, "", 3) end, "delivery_id", "empty delivery id errors")
t.expectError(function() ms.markDelivered(s, "y", 0) end, "max_ids", "bad max errors")
t.check(ms.validate(s) == true, "state with delivered_ids validates")
s.delivered_ids = { 5 }
t.expectError(function() ms.validate(s) end, "delivered_ids", "non-string delivered id refused")
s = fresh()
tx = ms.applyTransaction(s, "corefragment", 500, true, cfg)
t.check(tx.extreme.seq == 1 and s.outbound_seq == 1 and tx.extreme.category == "ore", "outbound event gets seq and category")
ms.applyTransaction(s, "corefragment", 500, false, cfg)
t.check(s.outbound_events[2].seq == 2, "outbound seq increases")
local pend = ms.pendingOutbound(s, 1)
t.check(#pend == 1 and pend[1].seq == 2 and #s.outbound_events == 1, "acked outbound events are dropped from state")
pend[1].item = "mutated"
t.check(s.outbound_events[1].item == "corefragment", "pendingOutbound returns copies")
s.outbound_events = { { type = "extreme_glut", item = "corefragment" } }
s.outbound_seq = 7
t.check(ms.pendingOutbound(s, 0)[1].seq == 8, "legacy outbound event without seq gets one lazily")
t.expectError(function() ms.pendingOutbound(s, nil) end, "ack_seq", "missing ack errors")
s = fresh()
ms.queueEvent(s, { type = "regional_event", label = "only_core", magnitude = 0.2, day = 145, categories = { "*" }, items = { "corefragment" } })
ms.applyPendingEvents(s, 145)
t.check(s.items.corefragment.regional_modifiers_cached.only_core == 0.2 and s.items.liquidwater.regional_modifiers_cached.only_core == nil,
  "event with items filter touches only the named items")

t.finish()
