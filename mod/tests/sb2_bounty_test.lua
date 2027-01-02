-- mod/tests/sb2_bounty_test.lua – Bounty Integration (docs/bounty-integration.md 10.1): config, report z fixture vanilla dat,
-- dedupe/stropy, ponuky, efekty (FIS external), cena (max, dosah), fail-closed, i18n parita.
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
t.compactGalaxy()
local util = require("sb2_util")
local bcfg = require("sb2_bounty_config")
local breport = require("sb2_bounty_report")
local bstate = require("sb2_bounty_state")
local bcontracts = require("sb2_bounty_contracts")
local beffects = require("sb2_bounty_effects")
local rules = require("sb2_faction_rules")
local fstate = require("sb2_faction_state")
local ed = require("sb2_economy_day")
local tf = require("sb2_trade_flow")
local config = require("sb2_config")

local cfg = bcfg.load()
local fcfg = config.load("/configs/sb2_factions.config")

-- 1) config
t.check(cfg.enabled == true and cfg.schema_version == 1, "shipped bounty config validates")
local function withCfg(mut) local c = util.deepCopy(cfg); mut(c); return c end
t.expectError(function() bcfg.validate(withCfg(function(c) c.contracts.kinds.blockade_captain.end_steps = nil end)) end, "end_steps", "missing end_steps names the field")
t.expectError(function() bcfg.validate(withCfg(function(c) c.caps.pending_max = -1 end)) end, "caps.pending_max", "negative cap names the field")
t.expectError(function() bcfg.validate(withCfg(function(c) c.contracts.kinds.war_raider.trigger = "heat" end)) end, "trigger", "unknown trigger errors")
t.expectError(function() bcfg.validate(withCfg(function(c) c.vanilla_effects.major.price_magnitude = 0.5 end)) end, "price_magnitude", "price bonus must not raise prices")
t.expectError(function() bcfg.validate(withCfg(function(c) c.schema_version = 2 end)) end, "schema_version", "bad schema errors")

-- 2) report z fixture (bountyData + newBountyEvents)
local function poster(category, stagehand, quest_ids, over)
  local quests = {}
  for i, id in ipairs(quest_ids) do quests[i] = { questId = id, templateId = "x" } end
  local p = { category = category, questConfig = { endStep = nil, rewards = { money = 1000 } },
    target = { type = "npc", name = "Slick Hawkins", species = "apex", gang = { name = "Rowdy Peace Disturbers" } },
    arc = { quests = quests, stagehandUniqueId = stagehand },
    worlds = { { location = { 120, 455, 7 }, planet = 3, satellite = 0 }, { location = { 120, 455, 7 }, planet = 4, satellite = 0 },
      { location = { 121, 455, 3 }, planet = 1, satellite = 0 } } }
  for k, v in pairs(over or {}) do p[k] = v end
  return p
end
local posters = { poster("major", "stage-1", { "q1a", "q1b" }), poster("minor", "stage-2", { "q2" }),
  poster("capstone", "stage-3", { "q3" }), poster("minor", "stage-4", { "q4" }, { questConfig = { endStep = "cultist_mission" } }) }
local input = { events = { q1b = { status = "Captured" }, q2 = { status = "Failed" }, q3 = { status = "Captured" },
  q4 = { status = "Captured" }, qx = { status = "Captured" } }, posters = posters, assignment = {}, seen = {}, accepted = {},
  player = "uuid-1", clock = 100 }
local built = breport.build(input, cfg)
local by = {}
for _, r in ipairs(built.reports) do by[r.report_id] = r end
t.check(#built.reports == 3, "three reports built (one excluded by end step, one unknown quest)")
t.check(by["van:stage-1"] ~= nil and by["van:stage-1"].category == "major" and by["van:stage-1"].status == "captured",
  "major poster: report_id van:<stagehandUniqueId>, category, status")
t.check(by["van:stage-1"].target.name == "Slick Hawkins" and by["van:stage-1"].target.gang == "Rowdy Peace Disturbers",
  "report carries target name and gang")
t.check(#by["van:stage-1"].systems == 2 and by["van:stage-1"].systems[1] == "system_120_455_7"
  and by["van:stage-1"].systems[2] == "system_121_455_3", "systems are unique system keys from poster.worlds")
t.check(by["van:stage-2"].status == "failed" and by["van:stage-3"].category == "capstone", "failed and capstone reports")
t.check(#built.seen == 5 and #built.notes >= 2, "every handled quest id is marked seen, unknown ones leave a note")
local again = breport.build({ events = input.events, posters = posters, assignment = {}, seen = built.seen, accepted = {}, player = "p" }, cfg)
t.check(#again.reports == 0, "seen quest ids are not reported again")
local final = breport.build({ events = { q1b = { status = "Captured" } }, posters = posters, assignment = { final = true }, seen = {},
  accepted = {}, player = "p" }, cfg)
t.check(#final.reports == 0, "final assignment (Occasus line) is not reported")
local tut = breport.build({ events = { q1b = { status = "Captured" } }, posters = posters, assignment = { tutorial = true }, seen = {},
  accepted = {}, player = "p" }, cfg)
t.check(#tut.reports == 0, "tutorial assignment is not reported")
local acc = breport.build({ events = { cq = { status = "Failed" } }, posters = {}, assignment = {}, seen = {},
  accepted = { bo_0001 = { quest_ids = { "cq", "cq2" } } }, player = "p" }, cfg)
t.check(#acc.reports == 0 and acc.dropped_offers[1] == "bo_0001", "failed contract quest releases the accepted offer")

-- 2b) overenie reportu na serveri
t.check(breport.check(by["van:stage-1"]) == true, "built report passes the server check")
local function bad(mut) local r = util.deepCopy(by["van:stage-1"]); mut(r); return (breport.check(r)) end
t.check(bad(function(r) r.v = 2 end) == false, "wrong version is refused")
t.check(bad(function(r) r.systems = { "evil" } end) == false, "system key shape is checked")
t.check(bad(function(r) r.status = "dead" end) == false, "unknown status is refused")
t.check(bad(function(r) r.report_id = "sb2:x:y" end) == false, "report_id prefix must match the source")
t.check(bad(function(r) r.report_id = string.rep("a", 120) end) == false, "overlong report_id is refused")
t.check(breport.check("nope") == false and breport.check(nil) == false, "non-table report is refused without raising")
local creport = breport.contractReport("bo_0001", "quest-uuid", "uuid-1", 5)
t.check(creport.report_id == "sb2:bo_0001:quest-uuid" and breport.check(creport) == true, "contract report passes the check")

-- 2c) outbox hracskeho stavu
local ps = breport.newPlayerState()
t.check(breport.checkPlayerState(ps) == true, "fresh player state is valid")
t.check(breport.checkPlayerState({ schema_version = 9, seen = {}, outbox = {}, accepted = {} }) == false, "unknown player schema is refused")
t.check(breport.addToOutbox(ps, by["van:stage-1"], cfg) == "queued" and breport.addToOutbox(ps, by["van:stage-1"], cfg) == "duplicate",
  "outbox dedupes by report_id")
t.check(breport.onReply(ps, "van:stage-1", "captured", { ok = false, error = "x" }, cfg) == "retry" and ps.outbox[1].tries == 1,
  "temporary error keeps the report with tries + 1")
t.check(breport.retryDelay(cfg, 1) == 5 and breport.retryDelay(cfg, 3) == 60 and breport.retryDelay(cfg, 99) == 300,
  "retry backoff follows retry_seconds and repeats the last value")
t.check(breport.onReply(ps, "van:stage-1", "captured", { ok = true, result = "accepted" }, cfg) == "sent" and #ps.outbox == 0,
  "accepted reply removes the report")
breport.addToOutbox(ps, by["van:stage-2"], cfg)
t.check(breport.onReply(ps, "van:stage-2", "failed", { ok = false, result = "rejected", reason = "daily_cap" }, cfg) == "dropped"
  and #ps.outbox == 0, "permanent rejection drops the report")
for i = 1, cfg.watch.outbox_max + 3 do
  local r = util.deepCopy(creport); r.report_id = "sb2:bo_0001:q" .. i
  breport.addToOutbox(ps, r, cfg)
end
t.check(#ps.outbox == cfg.watch.outbox_max, "outbox is capped at outbox_max")
breport.markSeen(ps, { "a", "b" }, cfg)
for i = 1, cfg.watch.seen_ring + 5 do breport.markSeen(ps, { "s" .. i }, cfg) end
t.check(#ps.seen == cfg.watch.seen_ring, "seen list is a ring")

-- 3) stav: dedupe, stropy, zakazky
local st = bstate.new()
t.check(bstate.validate(st) == true, "new state validates")
t.expectError(function() bstate.validate({ schema_version = 99 }) end, "schema_version", "unknown state schema fails closed")
local rv = bstate.submit(st, by["van:stage-1"], 10, cfg)
t.check(rv.ok and rv.result == "accepted" and rv.effect == "pending" and rv.apply_day == 11 and #st.pending == 1, "captured vanilla report is pending for the next day")
local rv2 = bstate.submit(st, by["van:stage-1"], 10, cfg)
t.check(rv2.ok and rv2.result == "duplicate" and #st.pending == 1, "same report_id from a second player is a duplicate (co-op)")
t.check(bstate.submit(st, by["van:stage-2"], 10, cfg).effect == "none" and st.stats.failed == 1, "failed report only counts")
t.check(bstate.submit(st, { v = 1 }, 10, cfg).result == "rejected", "bad report is rejected, not raised")
local cap_state = bstate.new()
local lim = withCfg(function(c) c.caps.max_reports_per_day = 2 end)
for i = 1, 3 do
  local r = util.deepCopy(by["van:stage-1"]); r.report_id = "van:cap" .. i
  local res = bstate.submit(cap_state, r, 5, lim)
  if i == 3 then t.check(res.ok == false and res.reason == "daily_cap", "33rd report of the day: daily_cap") end
end
local r_next = util.deepCopy(by["van:stage-1"]); r_next.report_id = "van:cap9"
t.check(bstate.submit(cap_state, r_next, 6, lim).ok == true, "daily counter resets on the next day")
local pend_lim = withCfg(function(c) c.caps.pending_max = 1 end)
local ps_state = bstate.new()
bstate.submit(ps_state, by["van:stage-1"], 1, pend_lim)
local full = util.deepCopy(by["van:stage-3"])
t.check(bstate.submit(ps_state, full, 1, pend_lim).reason == "pending_full", "pending list is capped")
-- dedupe ring ostava obmedzeny
local ring_cfg = withCfg(function(c) c.caps.resolved_ring = 3 end)
local ring_state = bstate.new()
for i = 1, 6 do bstate.markResolved(ring_state, "id" .. i, 1, ring_cfg) end
t.check(#ring_state.resolved == 3 and not bstate.isResolved(ring_state, "id1") and bstate.isResolved(ring_state, "id6"), "resolved ring drops the oldest")
-- trim: velkost
local big = bstate.new()
for i = 1, 60 do
  big.offers["bo_" .. string.format("%04d", i)] = { id = "bo_" .. string.format("%04d", i), kind = "war_raider", status = "resolved",
    resolved_day = 1, faction = "apex", victim = "floran", event_id = "war:a|b:1", target_station = string.rep("s", 40) }
end
local tiny = withCfg(function(c) c.caps.state_max_bytes = 2000; c.caps.stale_report_days = 1000 end)
local tr = bstate.trim(big, 2, tiny)
t.check(tr.trimmed > 0 and tr.size <= 2000, "trim removes resolved offers to fit state_max_bytes")
local old = bstate.new()
old.offers.bo_0001 = { id = "bo_0001", kind = "war_raider", status = "expired", expired_day = 1 }
bstate.trim(old, 100, cfg)
t.check(next(old.offers) == nil, "old ended offers are removed after stale_report_days")

-- 4) ponuky z faction_state
local ctx = ed.buildContext({ log = function() end })
local function world()
  local u = tf.newUniverse("seed1", 100)
  local f = ed.newFactionState(100, ctx)
  ed.registerStation(u, f, "A", { world_coords = { 0, 0, 0 }, home_race = "apex", display_name = "Apex Hub" }, ctx)
  ed.registerStation(u, f, "B", { world_coords = { 1, 0, 0 }, home_race = "floran" }, ctx)
  ed.registerStation(u, f, "FAR", { world_coords = { 40, 40, 0 }, home_race = "human" }, ctx)
  return u, f
end
local u, f = world()
local ev = fstate.addEvent(f, { type = "blockade", faction = "apex", target_station = "B", regional_key = "system_1_0_0",
  started_day = 100, expires_day = 114, cause = "R4" })
local b = bstate.new()
local r1 = bcontracts.refresh(b, f, u, 101, cfg, fcfg)
t.check(#r1.posted == 0, "blockade of 1 day: no offer yet")
local r2 = bcontracts.refresh(b, f, u, 102, cfg, fcfg)
t.check(#r2.posted == 1 and r2.posted[1].kind == "blockade_captain" and r2.posted[1].id == "bo_0001" and r2.posted[1].event_id == ev.id,
  "blockade of 2 days: one blockade_captain offer")
local o1 = r2.posted[1]
t.check(o1.faction == "apex" and o1.victim == "floran" and o1.target_station == "B" and o1.system_key == "system_1_0_0"
  and o1.world_coords[1] == 1 and o1.expires_day == 114, "offer carries faction, victim, station, system and coordinates")
t.check(#bcontracts.refresh(b, f, u, 102, cfg, fcfg).posted == 0, "at most one open offer per event")
local open = bcontracts.openOffers(b, { B = "Floran Port" })
t.check(#open == 1 and open[1].station_name == "Floran Port", "openOffers carries the station display name")
-- determinizmus
local b_det = bstate.new()
local rd = bcontracts.refresh(b_det, f, u, 102, cfg, fcfg)
t.check(rd.posted[1].id == o1.id and rd.posted[1].event_id == o1.event_id, "same input: same offer id and order")
-- expiracia
ev.expires_day = 102
local r3 = bcontracts.refresh(b, f, u, 103, cfg, fcfg)
t.check(#r3.expired == 1 and b.offers.bo_0001.status == "expired", "offer expires with the blockade")
-- strop poctu otvorenych ponuk
local lim_open = withCfg(function(c) c.contracts.max_open_offers = 1 end)
local u2, f2 = world()
for _, k in ipairs({ "A", "B" }) do
  fstate.addEvent(f2, { type = "blockade", faction = k == "A" and "floran" or "apex", target_station = k, regional_key = k == "A" and "system_0_0_0" or "system_1_0_0",
    started_day = 100, expires_day = 114, cause = "R4" })
end
t.check(#bcontracts.refresh(bstate.new(), f2, u2, 102, lim_open, fcfg).posted == 1, "open offers are capped by max_open_offers")
-- vojna
local u3, f3 = world()
f3.factions.apex.at_war_with, f3.factions.floran.at_war_with = "floran", "apex"
fstate.addEvent(f3, { type = "blockade", faction = "apex", target_station = "B", regional_key = "system_1_0_0",
  started_day = 100, expires_day = 114, cause = "R2" })
local b3 = bstate.new()
local w1 = bcontracts.refresh(b3, f3, u3, 100, cfg, fcfg)
t.check(#w1.posted == 0 and b3.wars["apex|floran"].first_day == 100, "war start is tracked, no offer on day 0")
local w2 = bcontracts.refresh(b3, f3, u3, 102, cfg, fcfg)
local kinds = {}
for _, o in ipairs(w2.posted) do kinds[o.kind] = o end
t.check(kinds.war_raider ~= nil and kinds.war_raider.faction == "apex" and kinds.war_raider.victim == "floran"
  and kinds.war_raider.event_id == "war:apex|floran:100", "war for 2 days: a war_raider offer (raider = blockading faction)")
f3.factions.apex.at_war_with, f3.factions.floran.at_war_with = nil, nil
local w3 = bcontracts.refresh(b3, f3, u3, 103, cfg, fcfg)
t.check(b3.offers[kinds.war_raider.id].status == "expired" and b3.wars["apex|floran"] == nil, "peace expires the war offer and clears the war tracker")

-- 5) FIS external: sila blokady, cooldown, vplyv, agresia, dni vojny, idempotencia
local u4, f4 = world()
local ev4 = fstate.addEvent(f4, { type = "blockade", faction = "apex", target_station = "B", regional_key = "system_1_0_0",
  started_day = 100, expires_day = 114, cause = "R4" })
f4.factions.apex.aggression = 3
local function ext(id)
  return { reports = { { id = id, event_adjustments = { { event_id = ev4.id, strength_delta = -0.5, cooldown_days = 5, cause = "bounty:" .. id } },
    influence_deltas = { { station_id = "B", faction = "apex", delta = -0.05 }, { station_id = "B", faction = "floran", delta = 0.03 } },
    aggression_deltas = { { faction = "apex", delta = -1 } }, war_day_bonus = {} } } }
end
local infl_before = f4.influence.B.floran
local a1 = rules.applyExternal(f4, ext("r1"), fcfg, 102)
t.approx(ev4.strength, 0.5, 1e-9, "first capture: strength 1.0 -> 0.5")
t.check(#a1.broken == 0 and ev4.expires_day == 114, "blockade survives one capture")
t.approx(f4.influence.B.floran - infl_before, 0.03, 1e-9, "victim influence rises by the effect")
t.check(f4.influence.B.apex == nil, "aggressor influence clamps at 0")
t.check(f4.factions.apex.aggression == 2, "aggressor aggression -1")
local a1b = rules.applyExternal(f4, ext("r1"), fcfg, 102)
t.check(a1b.skipped[1] == "r1" and ev4.strength == 0.5 and f4.factions.apex.aggression == 2, "the same report id is never applied twice (crash safety)")
local a2 = rules.applyExternal(f4, ext("r2"), fcfg, 103)
t.check(#a2.broken == 1 and a2.broken[1].cause == "bounty:r2" and ev4.expires_day == 103 and ev4.ended_by == "bounty"
  and ev4.cause_end == "bounty:r2" and ev4.strength == 0, "second capture ends the blockade today with cause_end")
t.check(f4.cooldowns.B.blockade_until == 108, "target station is quiet for 5 days")
t.check(#fstate.activeEvents(f4, 103, "blockade") == 0, "the broken blockade is no longer active")
-- R4 stanicu v cooldowne nevyberie
local cctx = { stations = {
  A = { system_key = "system_0_0_0", world_coords = { 0, 0, 0 }, turnover = 1 },
  B = { system_key = "system_1_0_0", world_coords = { 1, 0, 0 }, turnover = 50 } } }
f4.influence.A = { apex = 0.6 }
f4.influence.B = { floran = 0.6 }
local tgt = rules.blockadeTarget(f4, "apex", cctx, fcfg, 104)
t.check(tgt == nil, "R4 does not pick a station in blockade cooldown")
f4.cooldowns.B.blockade_until = 104
tgt = rules.blockadeTarget(f4, "apex", cctx, fcfg, 104)
t.check(tgt ~= nil and tgt.station_id == "B", "after the cooldown R4 can pick the station again")
-- dayTick uprace cooldown a vrati applied
local f5 = fstate.new(100, fcfg)
f5.cooldowns = { X = { blockade_until = 101 }, Y = { blockade_until = 150 } }
local _, applied = rules.dayTick(f5, { stations = {} }, fcfg, 101, { reports = {} })
t.check(f5.cooldowns.X == nil and f5.cooldowns.Y ~= nil and applied ~= nil, "dayTick prunes expired cooldowns and returns the external result")
-- vojna: war_days bonus
local f6 = fstate.new(100, fcfg)
f6.factions.apex.at_war_with, f6.factions.floran.at_war_with = "floran", "apex"
f6.factions.apex.war_days, f6.factions.floran.war_days = 5, 5
local aw = rules.applyExternal(f6, { reports = { { id = "w1", war_day_bonus = { { faction = "apex", enemy = "floran", days = 2 } } } } }, fcfg, 110)
t.check(f6.factions.apex.war_days == 7 and f6.factions.floran.war_days == 7 and #aw.war == 1, "war_raider shortens the war by adding war_days to both sides")
local f7 = fstate.new(100, fcfg)
rules.applyExternal(f7, { reports = { { id = "w2", war_day_bonus = { { faction = "apex", enemy = "floran", days = 2 } } } } }, fcfg, 110)
t.check(f7.factions.apex.war_days == 0, "no bonus when the factions are not at war any more")

-- 6) efekty: cena (dosah, max, bez stanice)
local uP = tf.newUniverse("s", 100)
local fP = ed.newFactionState(100, ctx)
ed.registerStation(uP, fP, "NEAR", { world_coords = { 10, 10, 0 }, home_race = "apex" }, ctx)
ed.registerStation(uP, fP, "NEAR2", { world_coords = { 11, 11, 0 }, home_race = "human" }, ctx)
ed.registerStation(uP, fP, "FAR", { world_coords = { 30, 30, 0 }, home_race = "human" }, ctx)
t.check(table.concat(beffects.stationsInRange(uP, { "system_10_10_5" }, 2), ",") == "NEAR,NEAR2", "stations in range: Chebyshev X/Y, sorted")
local bp = bstate.new()
local major = { report_id = "van:m", source = "vanilla", category = "major", systems = { "system_10_10_5" }, target = "Boss", gang = "Gang",
  apply_day = 101, received_day = 100 }
local minor = { report_id = "van:n", source = "vanilla", category = "minor", systems = { "system_10_10_5" }, target = "Thief", gang = "",
  apply_day = 101, received_day = 100 }
bp.pending = { minor, major }
local c1 = beffects.collect(bp, fP, uP, 101, cfg, fcfg)
t.check(#c1.price_events == 4 and #bp.pending == 0, "two reports x two stations in range -> four events, pending emptied")
local final_mag = {}
for _, e in ipairs(c1.price_events) do final_mag[e.station_id] = e end
t.approx(final_mag.NEAR.magnitude, -0.05, 1e-9, "stack = max: the larger discount wins over a smaller one")
t.check(final_mag.NEAR.expires_day == 106 and final_mag.NEAR.label == "bounty_peacekeepers" and final_mag.NEAR.type == "regional_event"
  and final_mag.NEAR.categories[1] == "*", "event: regional_event, label, expires day + 5 for major")
t.check(final_mag.FAR == nil, "stations out of range get nothing")
t.check(c1.log[1].kind == "captured" or c1.log[2].kind == "captured", "captured logs carry the station count")
local bp2 = bstate.new()
bp2.pending = { { report_id = "van:z", source = "vanilla", category = "minor", systems = { "system_99_99_1" }, target = "X", gang = "", apply_day = 5 } }
local c2 = beffects.collect(bp2, fP, uP, 5, cfg, fcfg)
t.check(#c2.price_events == 0 and c2.log[1].stations == 0, "no known station in range: no event, the log says 0 stations")
t.check(beffects.collect(bstate.new(), fP, uP, 5, cfg, fcfg).external == nil, "nothing pending: no external")
-- skladanie cez dni: neskorsia mensia zlava nezhorsi vacsiu
local bp3 = bstate.new()
bp3.pending = { { report_id = "van:a", source = "vanilla", category = "major", systems = { "system_10_10_5" }, target = "A", gang = "", apply_day = 10 } }
beffects.collect(bp3, fP, uP, 10, cfg, fcfg)
bp3.pending = { { report_id = "van:b", source = "vanilla", category = "minor", systems = { "system_10_10_5" }, target = "B", gang = "", apply_day = 11 } }
local c3 = beffects.collect(bp3, fP, uP, 11, cfg, fcfg)
t.approx(c3.price_events[1].magnitude, -0.05, 1e-9, "a later small bounty does not weaken the active larger discount")
t.check(c3.price_events[1].expires_day == 15, "the later expiry is kept")

-- 7) i18n: kluce vo vsetkych troch balikoch
local needed = { "reason.bounty_peacekeepers", "event.bounty_kind.blockade_captain", "event.bounty_kind.war_raider", "bounty.error.unavailable",
  "bounty.board.button", "bounty.pane.title", "bounty.pane.accept", "bounty.quest.paid", "bounty.pane.row_info" }
local function keyset(lang)
  local out = {}
  for k in pairs(config.load("/configs/lang/" .. lang .. ".config").strings) do if k:find("^bounty") or k:find("^event%.bounty") then out[k] = true end end
  return out
end
local en_keys = keyset("en")
for _, lang in ipairs({ "sk", "cs" }) do
  local other, missing = keyset(lang), {}
  for k in pairs(en_keys) do if not other[k] then missing[#missing + 1] = k end end
  for k in pairs(other) do if not en_keys[k] then missing[#missing + 1] = k end end
  t.check(#missing == 0, lang .. " pack has the same bounty keys as en: " .. table.concat(missing, ", "))
end
local en = config.load("/configs/lang/en.config").strings
for _, k in ipairs(needed) do t.check(en[k] ~= nil, "en has " .. k) end
t.check(en["// bounty"] ~= nil, "bounty block marker key is present")

-- review 2: sendStep necita hracsku property kazdy frame
do
  local client = require("sb2_bounty_client")
  local old_player, old_universe, old_root = player, universe, root
  local reads = 0
  player = { getProperty = function() reads = reads + 1 return nil end, setProperty = function() end }
  universe = { sendServerUniverseMessage = function() error("nothing to send") end }
  root = { assetJson = function() return { majorGang = {} } end }
  client.reset()
  t.check(client.init() == true, "client initialises")
  for _ = 1, 600 do client.sendStep(1 / 60) end  -- 10 s
  t.check(reads >= 1 and reads <= 6, "outbox is read once per poll interval, got " .. reads)
  client.reset()
  player, universe, root = old_player, old_universe, old_root
end

t.finish()
