-- mod/tests/sb2_orbital_test.lua – orbitalne udalosti O0 (docs/orbital-events.md 18.1): config, stav,
-- pravidla (determinizmus, stropy, rozpad, ubytok, karty), host (fail-closed, admin, dennik, zrkadlo),
-- universe host a sondy /sb2 oe probe nad falosnym enginom.
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local util = require("sb2_util")
local storage = require("sb2_storage")
local ed = require("sb2_economy_day")
local fs = require("sb2_faction_state")
local tf = require("sb2_trade_flow")
local config = require("sb2_orbital_config")
local state = require("sb2_orbital_state")
local rules = require("sb2_orbital_rules")
local view = require("sb2_orbital_view")
local ohost = require("sb2_orbital_host")
local probe = require("sb2_oe_probe")
local pprobe = require("sb2_oe_probe_player")
local diag = require("sb2_diag")
local i18n = require("sb2_i18n")

i18n.reset()
i18n.load("en")
local T = i18n.t
local function has(text, needle) return type(text) == "string" and text:find(needle, 1, true) ~= nil end

local raw = require("sb2_config").load(config.CONFIG_PATH)
local ctx = ed.buildContext({ log = function() end })
local DAY = ctx.ecfg.tick_realtime_seconds

-- 1) config
local cfg, warnings = config.validate(raw, { day_seconds = DAY })
t.check(cfg.schema_version == 1 and #warnings == 0 and cfg.auto_spawn == false, "shipped config validates, auto spawn off in O0")
local function broken(mutate, pattern, label)
  local c = util.deepCopy(raw)
  mutate(c)
  t.expectError(function() config.validate(c, { day_seconds = DAY }) end, pattern, label)
end
broken(function(c) c.schema_version = 2 end, "schema_version", "wrong schema")
broken(function(c) c.kinds.rescue_outpost.window_days = 0 end, "window_days", "window below one day")
broken(function(c) c.scene.budget_seconds.salvage = 100000 end, "window_days", "window shorter than scene budget (6.1)")
broken(function(c) c.kinds.wreck_convoy.scenario = "nope" end, "kinds.wreck_convoy.scenario", "unknown scenario")
broken(function(c) c.kinds.anomaly.subtypes.ion_storm.scenario = "nope" end, "subtypes.ion_storm.scenario", "subtype scenario")
broken(function(c) c.kinds.rescue_convoy.survivors = { 6, 3 } end, "survivors", "survivors range reversed")
broken(function(c) c.kinds.wreck_convoy.p_spawn = 1.2 end, "p_spawn", "probability above 1")
broken(function(c) c.salvage.parts_by_tier["1"] = {} end, "parts_by_tier", "empty parts table")
broken(function(c) c.limits.max_open.rescue = nil end, "max_open.rescue", "missing cap")
broken(function(c) c.kinds.anomaly = nil end, "kinds.anomaly", "missing kind")
local c2, w2 = config.validate(raw, { day_seconds = DAY, item_exists = function(n) return n ~= "nanowrap" end })
t.check(#w2 == 1 and #c2.survivors.medical_items == 2, "missing item is dropped with a warning")
t.expectError(function() config.validate(raw, { item_exists = function() return false end }) end, "no existing item",
  "all items missing = error")

-- 2) vzorce (6.2, 3.2, 4.3)
local ev = { created_clock = 0, due_clock = 1000, content = { survivors0 = 6 } }
t.check(rules.survivorsAt(ev, cfg, 0) == 6 and rules.survivorsAt(ev, cfg, 500) == 5 and rules.survivorsAt(ev, cfg, 1000) == 3,
  "survivors 6 -> 5 -> 3")
t.check(rules.survivorsAt({ created_clock = 0, due_clock = 10, content = { survivors0 = 5 } }, cfg, 10) == 2,
  "no float overshoot in ceil")
t.check(rules.survivorsAt({ created_clock = 0, due_clock = 10, content = { survivors0 = 1 } }, cfg, 999) == 1, "min survivors")
t.approx(rules.hazardTimer(ev, cfg, 300, 500), 240, 1e-6, "hazard timer at half window")
local n1 = rules.decayNodes(9, 0.34); local n2 = rules.decayNodes(n1, 0.34); local n3 = rules.decayNodes(n2, 0.34)
t.check(n1 == 6 and n2 == 4 and n3 == 3, "node decay 9 -> 6 -> 4 -> 3")
local p, src = rules.disabledChance(cfg, { fuel = 0.18 })
t.approx(p, 0.0384, 1e-9, "fuel shortage part of the disabled chance")
p, src = rules.disabledChance(cfg, { fuel = 0.18, war = true, gang_strength = 0.93 })
t.approx(p, 0.0384 + 0.04 + 0.0465, 1e-9, "sources add up")
t.check(#src == 3 and rules.disabledChance(cfg, {}) == 0, "three named sources, none = 0")
t.check(rules.disabledChance(cfg, { fuel = 0, war = true, gang_strength = 1, ion_storm = true }) <= cfg.kinds.rescue_convoy.p_max
  + 1e-9, "capped at p_max")

-- 3) stav
local st = state.new()
t.check(state.validate(st) == true and st.schema_version == 1, "new state validates")
t.expectError(function() state.validate({ schema_version = 2 }) end, "schema_version", "newer schema refused")
t.expectError(function() local s = state.new(); s.events = nil; state.validate(s) end, "events", "missing table refused")
t.expectError(function() local s = state.new(); s.events.oe_1 = { id = "oe_1" }; state.validate(s) end, "oe_1", "bad event refused")

-- svet: dve frakcie vo vojne, konvoje, nedostatok paliva
local function world(seed, stations)
  local u = tf.newUniverse(seed or "oe_seed", 10)
  local f = ed.newFactionState(10, ctx)
  ed.registerStation(u, f, "A", { world_coords = { 0, 0, 0 }, home_race = "apex", display_name = "Kepler" }, ctx)
  ed.registerStation(u, f, "B", { world_coords = { 1, 0, 0 }, home_race = "floran", display_name = "Fenrir" }, ctx)
  for i = 1, stations or 0 do
    ed.registerStation(u, f, "S" .. i, { world_coords = { i * 3, 5, 0 }, home_race = "human" }, ctx)
  end
  return u, f
end
local function convoy(id, arrive, extra)
  local c = { id = id, source_station = "A", dest_station = "B", faction = "apex", category = "ore",
    items = { ironore = 100 }, depart_day = arrive - 2, arrive_day = arrive, magnitude = -0.1, status = "departed" }
  for k, v in pairs(extra or {}) do c[k] = v end
  return c
end
local function rctx(u, f, c, over)
  local o = { cfg = c or cfg, day_seconds = DAY, world_seed = u.world_seed, universe = u, faction_state = f,
    factions = ctx.factions, lost = {}, auto = true, catchup = false }
  for k, v in pairs(over or {}) do o[k] = v end
  return o
end

-- 4) vrak konvoja: p_spawn 1 -> vznik v mieste straty; obsah 40 %
local sure = util.deepCopy(cfg)
sure.kinds.wreck_convoy.p_spawn = 1
sure.kinds.anomaly.enabled, sure.kinds.wreck_battle.enabled = false, false
sure.kinds.rescue_convoy.enabled, sure.kinds.rescue_outpost.enabled = false, false
local u, f = world()
local lost = convoy("cv_1", 11, { status = "lost", lost = { day = 11, by = { k = "war", f = "floran" } },
  risk = { p = 0.2, src = { { k = "war", f = "floran", p = 0.2, at = "source" } } } })
st = state.new()
local res = rules.dayStep(st, rctx(u, f, sure, { lost = { lost } }), 11)
local w = res.created[1]
t.check(w ~= nil and w.kind == "wreck_convoy" and w.station_id == "A" and w.content.cargo.items.ironore == 40, "wreck at the loss source, 40 % cargo")
t.check(w.due_day == 14 and w.content.blackbox == true and w.cause.ref == "cv_1" and #w.uuid == 32, "window, black box, cause, uuid")
t.check(w.join_close_clock == w.due_clock - (600 + 180 + 30), "join close (6.1)")
t.check(w.content.nodes_total >= 4 and w.content.nodes_total <= 9, "node count within range")
t.check(res.drafts[1].t == "orbital.wreck" and res.drafts[1].cause_key == "conv:cv_1", "log draft with cause")
t.check(#rules.dayStep(st, rctx(u, f, sure, { lost = { lost } }), 11).created == 0, "same day twice is a no-op")
local order = rules.nodeOrder(w, u.world_seed)
t.check(#order == w.content.nodes_total and table.concat(order, ",") == table.concat(rules.nodeOrder(w, u.world_seed), ","),
  "node loss order is deterministic")
-- p_spawn 0.6 rozhoduje seed konvoja: rovnaky seed = rovnaky vysledok, v priemere ~60 %
local hits = 0
for i = 1, 400 do
  local s = state.new()
  local c = convoy("cv_" .. i, 11, { status = "lost", lost = { day = 11, by = { k = "base" } } })
  local only = util.deepCopy(sure); only.kinds.wreck_convoy.p_spawn = 0.6
  local a = #rules.dayStep(s, rctx(u, f, only, { lost = { c } }), 11).created
  local b = #rules.dayStep(state.new(), rctx(u, f, only, { lost = { c } }), 11).created
  if a ~= b then t.check(false, "spawn not deterministic for " .. c.id) break end
  hits = hits + a
end
t.check(hits > 200 and hits < 280, "about 60 % of lost convoys leave a wreck (" .. hits .. "/400)")

-- 5) rozpad a expiracia
local before = w.content.nodes_left
rules.dayStep(st, rctx(u, f, sure), 12)
t.check(st.events[w.id].content.nodes_left == rules.decayNodes(before, 0.34), "one decay per day")
res = rules.dayStep(st, rctx(u, f, sure), 14)
t.check(st.events[w.id].state == "expired" and res.drafts[1].t == "orbital.expired" and st.cooldowns[w.system_key] == 17,
  "expires at due day, cooldown set")
local pruned = util.deepCopy(st)
rules.dayStep(pruned, rctx(u, f, sure), 16)
t.check(pruned.cooldowns[w.system_key] == 17, "cooldown kept while it still blocks")
rules.dayStep(pruned, rctx(u, f, sure), 17)
t.check(pruned.cooldowns[w.system_key] == nil, "expired cooldown is pruned from the state")

-- 6) stropy
local many = util.deepCopy(cfg)
many.kinds.wreck_convoy.p_spawn, many.kinds.anomaly.p_base = 1, 1
many.kinds.rescue_convoy.p_max = 1
many.disabled_sources.fuel_shortage.p = 1
many.kinds.wreck_battle.enabled, many.kinds.rescue_outpost.enabled = false, false
local u3, f3 = world("caps", 6)
u3.known_stations[1].availability = { fuel = 0 }
u3.trade_flows = { convoy("cv_a", 12), convoy("cv_b", 12) }
local far = convoy("cv_w", 11, { source_station = "S1", dest_station = "S2", status = "lost", lost = { day = 11, by = { k = "base" } } })
st = state.new()
res = rules.dayStep(st, rctx(u3, f3, many, { lost = { far } }), 11)
t.check(#res.created == 2 and res.created[1].kind == "rescue_convoy" and res.created[2].kind == "wreck_convoy",
  "2 new per day, rescue before wreck before anomaly")
t.check(#res.skipped >= 2, "the rest is only counted as skipped")
local reasons = {}
for i = 1, #res.skipped do reasons[res.skipped[i].reason] = true end
t.check(reasons.max_new == true, "skip reason max_new")
t.check(st.daily.new_rescue == 1, "one rescue per day")
local ok, why = rules.canCreate(st, many, "anomaly", res.created[1].system_key, 12, false)
t.check(ok == false and why == "per_system", "one open event per system")
st.cooldowns["system_99_9_0"] = 20
ok, why = rules.canCreate(st, many, "anomaly", "system_99_9_0", 12, false)
t.check(ok == false and why == "cooldown", "cooldown blocks")
t.check(rules.canCreate(st, many, "anomaly", "system_99_9_0", 12, true) == true, "admin spawn ignores the cooldown")
ok, why = rules.canCreate(st, cfg, "wreck_fleet", "x", 12, false)
t.check(ok == false and why == "disabled", "disabled kind")
local s4 = state.new()
for i = 1, 6 do rules.spawnManual(s4, rctx(u3, f3, many), 11, { kind = "anomaly", system_key = "system_" .. i .. "_0_0" }) end
local open = #state.ids(s4, function(e) return e.state == "open" end)
t.check(open == 2, "max_open anomaly = 2 (" .. open .. ")")

-- 7) auto off = ziadne nove udalosti; catch-up = ziadne SOS ani anomalie
st = state.new()
t.check(#rules.dayStep(st, rctx(u3, f3, many, { auto = false, lost = { far } }), 11).created == 0, "auto off: nothing spawns")
st = state.new()
res = rules.dayStep(st, rctx(u3, f3, many, { catchup = true, lost = { far } }), 11)
t.check(#res.created == 1 and res.created[1].kind == "wreck_convoy", "catch-up: only wrecks")

-- 8) bojisko a stanica
local war = util.deepCopy(cfg)
war.kinds.wreck_battle.p_per_day = 1
war.kinds.anomaly.enabled, war.kinds.rescue_convoy.enabled = false, false
war.kinds.rescue_outpost.p_per_day = 1
local u5, f5 = world("war")
f5.factions.apex.at_war_with, f5.factions.floran.at_war_with = "floran", "apex"
f5.factions.apex.war_days, f5.factions.floran.war_days = 2, 2
u5.known_stations[1].availability = { medicine = 0.2 }
st = state.new()
res = rules.dayStep(st, rctx(u5, f5, war), 11)
local kinds = {}
for i = 1, #res.created do kinds[res.created[i].kind] = res.created[i] end
t.check(kinds.wreck_battle ~= nil and kinds.wreck_battle.cause.ref == "apex|floran", "battlefield from an active war")
t.check(kinds.rescue_outpost == nil, "outpost needs the shortage on 2 days in a row")
res = rules.dayStep(st, rctx(u5, f5, war), 12)
local outpost = nil
for _, e in pairs(st.events) do if e.kind == "rescue_outpost" then outpost = e end end
t.check(outpost ~= nil and outpost.cause.t == "shortage" and outpost.cause.category == "medicine" and outpost.due_day == 14,
  "outpost SOS after 2 days of shortage")
t.check(#state.ids(st, function(e) return e.kind == "wreck_battle" end) == 1, "one open battlefield per war")

-- 8b) SOS posadky z blokady: blokada nesie started_day (sb2_faction_rules), nie day
do
  local blk = util.deepCopy(cfg)
  for name, k in pairs(blk.kinds) do k.enabled = name == "rescue_outpost" end
  blk.kinds.rescue_outpost.p_per_day = 1
  local ub, fb = world("blk")
  local recA = ub.known_stations[1]
  local keyA = recA.system_key or require("sb2_station").systemKey(recA.world_coords)
  fs.addEvent(fb, { type = "blockade", faction = "floran", target_station = "A", regional_key = keyA,
    started_day = 10, expires_day = 20 })
  local sb = state.new()
  local function outpostOf()
    for _, e in pairs(sb.events) do if e.kind == "rescue_outpost" then return e end end
  end
  rules.dayStep(sb, rctx(ub, fb, blk), 11)
  t.check(outpostOf() == nil, "8b: blockade SOS waits for min_days")
  rules.dayStep(sb, rctx(ub, fb, blk), 12)
  local e = outpostOf()
  t.check(e ~= nil and e.station_id == "A" and e.cause.t == "blockade" and e.cause.f == "floran",
    "8b: blockade of 2 days spawns the station crew SOS (started_day)")
end

-- 9) karta a text
local card = rules.card(outpost, cfg, outpost.created_clock)
t.check(card.survivors == card.survivors_total and card.survivors_later <= card.survivors and card.due_in == 2 * DAY,
  "card now / in 10 min")
local text = table.concat(view.cardLines(card, DAY, T), "\n")
t.check(has(text, "SOS: station crew") and has(text, "long shortage") and has(text, "window 2 d 0:00"), "card text: " .. text)
for _, lang in ipairs({ "sk", "cs" }) do
  i18n.load(lang)
  t.check(not has(table.concat(view.cardLines(card, DAY, i18n.t), "\n"), "oe."), lang .. " card has no raw keys")
end
i18n.load("en")

-- 10) orezanie
st = state.new()
local tc = util.deepCopy(cfg); tc.limits.keep_closed = 2
for i = 1, 5 do
  local e = rules.spawnManual(st, rctx(u3, f3, tc), 11, { kind = "anomaly", system_key = "system_t" .. i .. "_0_0" })
  rules.close(st, tc, e.id, "expired", 11)
end
rules.spawnManual(st, rctx(u3, f3, tc), 11, { kind = "anomaly", system_key = "system_o_0_0" })
local size, dropped = state.trim(st, tc)
t.check(dropped == 3 and #state.ids(st) == 3 and st.events.oe_6 ~= nil and size < 16384, "trim keeps open + 2 newest closed")

-- 11) denny krok v rozpocte: 60 systemov, 20 konvojov
local ub, fb = world("perf", 60)
for i = 1, 20 do ub.trade_flows[i] = convoy("cv_p" .. i, 12) end
st = state.new()
local clock = os.clock()
for d = 11, 40 do rules.dayStep(st, rctx(ub, fb, cfg), d) end
local ms = (os.clock() - clock) * 1000 / 30
t.check(ms < 20, string.format("day step %.3f ms on average (60 systems, 20 convoys)", ms))

-- 12) host: fail-closed, migracia/backup kluc, admin, dennik, zrkadlo
local function inner(files)
  files = files or {}
  return { files = files, load = function(k) return util.deepCopy(files[k]) end,
    save = function(k, v) files[k] = util.deepCopy(v) end }
end
local logs = {}
local function log(m) logs[#logs + 1] = m end
local function fakeLog()
  local L = { records = {}, notes = {} }
  L.isEnabled = function() return true end
  L.append = function(_, r) L.records[#L.records + 1] = r; return #L.records end
  L.cause = function(_, k) return L.notes[k] end
  L.note = function(_, k, n) L.notes[k] = n end
  L.disable = function(_, why) L.disabled = why end
  return L
end
local elog = fakeLog()
local function newOHost(files, c)
  local i = inner(files)
  return ohost.new({ inner = i, log = log, factions = ctx.factions, day_seconds = DAY, cfg = c or raw,
    get_log = function() return elog end }), i
end
local h, hi = newOHost()
t.check(h:init() == true and h:autoSpawn() == false and hi.files[state.KEY] == nil, "host starts, nothing written yet")
-- precursor_echo (min_tier 4): host dostane tier systemu z mocnosti (tier_of), inak nikdy nevznikne
do
  local pc = util.deepCopy(raw)
  pc.auto_spawn = true
  for name, k in pairs(pc.kinds) do k.enabled = name == "anomaly" end
  pc.kinds.anomaly.p_base = 1
  for name, sub in pairs(pc.kinds.anomaly.subtypes) do
    if name ~= "precursor_echo" then sub.min_tier = 6 end
  end
  local function precursors(tier_of)
    local i = inner()
    local hp = ohost.new({ inner = i, log = log, factions = ctx.factions, day_seconds = DAY, cfg = pc, tier_of = tier_of })
    hp:init()
    local up, fp = world("precursor")
    hp:dayStep(12, up, fp, {})
    local n, tier = 0, nil
    for _, e in pairs(hp.state.events) do
      if e.subtype == "precursor_echo" then n, tier = n + 1, e.tier end
    end
    return n, tier
  end
  t.check(precursors(nil) == 0, "precursor_echo: no station tier, no precursor anomaly")
  local n, tier = precursors(function(sid) if sid == "A" then return 5 end end)
  t.check(n >= 1 and tier == 5, "precursor_echo spawns in a system with a known tier 5 station (tier_of)")
end
local bad, bi = newOHost({ [state.KEY] = { schema_version = 7 } })
t.check(bad:init() == false and bad:isEnabled() == false and bi.files[state.KEY].schema_version == 7,
  "unknown schema: disabled, stored state untouched")
bad:dayStep(11, u, f, {})
t.check(bad:save() == false and #bad:cards(0) == 0, "disabled host does nothing")
local badcfg = util.deepCopy(raw); badcfg.limits = nil
t.check(newOHost({}, badcfg):init() == false, "bad config disables only the host")

local u6, f6 = world("host")
local reply = h:command(u6, f6, 11, { words = { "spawn", "wreck_convoy", "kepler" }, clock = 11 * DAY }, T)
t.check(has(reply, "Created oe_1") and has(reply, "Kepler"), "spawn reply: " .. reply)
h:command(u6, f6, 11, { words = { "spawn", "anomaly", "ion_storm", "Fenrir" } }, T)
reply = h:command(u6, f6, 11, { words = { "spawn", "anomaly", "Fenrir" } }, T)
t.check(has(reply, "per_system"), "second event in one system refused")
t.check(has(h:command(u6, f6, 11, { words = { "spawn", "wreck_convoy", "nowhere" } }, T), "No known station"), "unknown station")
t.check(has(h:command(u6, f6, 11, { words = { "spawn", "bogus" } }, T), "Usage"), "unknown kind = usage")
reply = h:command(u6, f6, 11, { words = { "list" } }, T)
t.check(has(reply, "Open orbital events: 2") and has(reply, "Ion storm") and has(reply, "black box"), "list: " .. reply)
t.check(h:flushEvents() == 2 and elog.records[1].t == "orbital.wreck" and elog.records[2].p.risk_pct == 8, "log records")
t.check(h:save() == true and hi.files[state.KEY].seq == 2, "state saved")
local mirror = h:mirrorEntries(11 * DAY)
t.check(mirror["oe/oe_1"] ~= nil and mirror["oe/oe_1"].k == "wc" and mirror["oe/oe_2"].k == "an", "mirror rows")
local later = h:mirrorEntries(11 * DAY + 900)
local same_rows = true
for k, v in pairs(mirror) do
  for f, x in pairs(v) do if later[k][f] ~= x then same_rows = false end end
end
t.check(same_rows, "mirror rows carry absolute times and do not change with the clock (no re-send every publish)")
t.check(mirror["oe/oe_1"].due == math.floor(h.state.events.oe_1.due_clock) and mirror["oe/oe_1"].due > 11 * DAY,
  "mirror due is the absolute universe clock of the deadline")
for k, v in pairs(mirror) do
  local bytes = storage.estimateJsonSize(v)
  t.check(bytes <= ohost.MIRROR_MAX_BYTES, k .. " mirror row " .. bytes .. " B")
end
t.check(has(h:command(u6, f6, 11, { words = { "expire", "oe_1" } }, T), "expired"), "expire")
t.check(has(h:command(u6, f6, 11, { words = { "expire", "oe_1" } }, T), "No open event"), "expire twice")
h:flushEvents()
t.check(elog.records[3].t == "orbital.expired" and elog.records[3].c[1] == 1, "expired record points to its cause")
h:command(u6, f6, 11, { words = { "auto", "on" } }, T)
h:save()
local again = newOHost(hi.files)
t.check(again:init() == true and again:autoSpawn() == true and #again:cards(0) == 1, "auto switch and events survive a restart")

-- 13) ctx.orbital v universeDay: raz za den, po konvojoch; predpoved ho nevola
local calls = {}
local dctx = ed.buildContext({ log = log, orbital = { dayStep = function(_, d, _, _, info) calls[#calls + 1] = { d, info.catchup } end } })
local u7, f7 = world("ctx")
u7.economy_last_day = 10
ed.universeDay(u7, f7, 12, dctx)
t.check(#calls == 2 and calls[1][1] == 11 and calls[1][2] == true and calls[2][2] == false, "called per day, backlog flagged")
local fctx = ed.buildContext({ log = log, orbital = { dayStep = function() calls[#calls + 1] = true end }, forecast = { uncertain = {} } })
ed.universeDay(u7, f7, 13, fctx)
t.check(#calls == 2, "forecast does not create events")
t.expectError(function() ed.validateContext(ed.buildContext({ orbital = {} })) end, "dayStep", "ctx.orbital shape checked")

-- 14) /sb2 oe: parsovanie
local req = diag.parse({ "oe", "spawn", "wreck_convoy", "Kepler" })
t.check(req.sub == "oe" and req.route == nil and req.words[3] == "Kepler", "oe spawn goes to the universe host")
req = diag.parse({ "oe", "probe", "currency", "keep" })
t.check(req.route == "world" and req.probe == "currency" and req.opt == "keep" and req.action == "probe", "oe probe goes to the world")
local pr, err = diag.parse({ "oe", "probe", "bogus" })
t.check(pr == nil and err == "diag.oeprobe.usage", "unknown probe = usage")
t.check(diag.ADMIN.oe == true, "oe is admin only")

-- 15) sondy nad falosnym svetom
local function fakeWorld(o)
  o = o or {}
  local e = { lines = {}, sent = {}, props = {}, air = true, g = 80, alive = {}, drops = {} }
  e.log = function(l) e.lines[#e.lines + 1] = l end
  e.send = function(_, name, payload) e.sent[#e.sent + 1] = { name, payload } end
  e.players = function() return { 7 } end
  e.unique_id = function() return "uuid-1" end
  e.position = function() return { o.x or 100, 100 } end
  e.world_id = function() return o.world or "InstanceWorld:merchantastroship:abc:-" end
  e.dungeon = function(x) if x > 110 then return 65535 end return 3 end
  e.gravity = function() return e.g end
  e.breathable = function() return e.air end
  -- nil = prepis dungeonu zruseny (navrat k povodnej hodnote sveta); o.no_maybe = engine nil odmietne
  e.set_gravity = function(_, g)
    if g == nil and o.no_maybe then error("bad argument: nil") end
    e.g_override = g
    e.g = g == nil and 80 or g
  end
  e.set_breathable = function(_, b)
    if b == nil and o.no_maybe then error("bad argument: nil") end
    e.air_override = b
    if b == nil then e.air = true else e.air = b end
  end
  e.protected = function() return o.protected ~= false end
  e.spawn_item = function() e.alive[50] = true; return 50 end
  e.take_item = function(id) e.alive[id] = nil; e.taken = (e.taken or 0) + 1 end
  e.despawn_npc = function(id) e.alive[id] = nil; e.despawned = (e.despawned or 0) + 1 end
  e.entity_exists = function(id) return e.alive[id] == true end
  e.item_exists = function() return true end
  e.item_type = function(n) return n == "beamaxe" and "beamminingtool" or "object" end
  e.hand_item = function(_, hand) if hand == "primary" then return o.hand end end
  e.spawn_npc = function() e.alive[60] = true; return 60 end
  e.item_drops = function() return e.drops end
  e.get_prop = function(k) return e.props[k] end
  e.set_prop = function(k, v) e.props[k] = v end
  e.config = function() return cfg.probes end
  return e
end
local function line(e, needle) for _, l in ipairs(e.lines) do if has(l, needle) then return true end end return false end
local function run(e, name, steps, hook)
  probe._reset()
  local r = probe.start(e, { probe = name, player = "uuid-1" }, T)
  for i = 1, steps or 40 do
    if not probe.active() then break end
    if hook then hook(i) end
    probe.update(1)
  end
  return r
end
local e = fakeWorld()
t.check(has(run(e, "env"), "started") and line(e, "[SB2_OE_PROBE] O-S2 PASS"), "O-S2 two dungeon ids")
e = fakeWorld()
run(e, "air")
t.check(line(e, "O-S1 PASS") and e.air == true and e.g == 80, "O-S1 passes and restores air and gravity")
t.check(e.air_override == nil and e.g_override == nil and line(e, "restore air=cleared gravity=cleared"),
  "O-S1 clears the dungeon overrides instead of pinning the read values")
e = fakeWorld({ no_maybe = true })
run(e, "air")
t.check(line(e, "O-S1 PASS") and e.air_override == true and e.g_override == 80 and line(e, "restore air=pinned"),
  "O-S1 falls back to the read values when the engine refuses nil")
e = fakeWorld({ x = 200 })
run(e, "air")
t.check(line(e, "O-S1 SKIP no real dungeon") and e.air_override == nil, "O-S1 refuses a meta dungeon id")
e = fakeWorld({ world = "CelestialWorld:1:2:3:4" })
run(e, "air")
t.check(line(e, "O-S1 SKIP") and e.air == true, "O-S1 refuses a persistent world")
e = fakeWorld()
probe._reset()
probe.start(e, { probe = "air", player = "uuid-1" }, T)
probe.update(1); probe.update(1)
t.check(e.air == false and has(probe.start(e, { probe = "env", player = "uuid-1" }, T), "still running"), "busy while running")
probe.abort("test")
t.check(e.air == true and e.air_override == nil and not probe.active(), "abort restores the air")
e = fakeWorld()
run(e, "items")
t.check(line(e, "O-S3 PASS") and e.taken == 1 and not e.alive[50] and line(e, "drop removed"),
  "O-S3 item in a protected dungeon, the probe drop is removed")
e = fakeWorld({ protected = false })
run(e, "items")
t.check(line(e, "O-S3 INFO"), "O-S3 unprotected = INFO")
e = fakeWorld({ hand = "beamaxe" })
run(e, "tool")
t.check(line(e, "O-S4 PASS"), "O-S4 manipulator seen")
e = fakeWorld({ hand = "torch" })
run(e, "tool")
t.check(line(e, "O-S4 INFO no beamminingtool"), "O-S4 timeout lists what was held")
e = fakeWorld()
run(e, "npc", 40, function(i) if i == 3 then e.props[probe.NPC_PROPERTY] = { id = 60 }; e.alive[60] = nil end end)
t.check(line(e, "O-S6 PASS"), "O-S6 interaction and clean removal")
e = fakeWorld()
run(e, "npc", 100)
t.check(line(e, "O-S6 INFO nobody interacted") and e.despawned == 1 and not e.alive[60], "O-S6 no interaction: npc sent away")
e = fakeWorld()
probe._reset()
probe.start(e, { probe = "npc", player = "uuid-1" }, T)
probe.update(1); probe.update(1)
probe.abort("stop")
t.check(e.despawned == 1 and not e.alive[60] and not probe.active(), "O-S6 stop sends the probe npc away")
e = fakeWorld()
run(e, "evac")
t.check(e.sent[#e.sent][1] == probe.EVAC_MESSAGE, "O-S5 sends sb2.oe.evac")
e = fakeWorld()
run(e, "currency")
t.check(e.sent[#e.sent][1] == probe.RUN_MESSAGE and e.sent[#e.sent][2].probe == "currency", "O-S7 runs on the player")
probe._reset()
t.check(has(probe.start(fakeWorld(), { probe = "env", player = "nobody" }, T), "not found"), "no player")

-- 16) hracska cast
local function fakePlayer(o)
  local p = { lines = {}, props = {}, money = 10, here = o.here or "InstanceWorld:x:1:-" }
  p.log = function(l) p.lines[#p.lines + 1] = l end
  p.chat = function() end
  p.worldId = function() return p.here end
  p.ownShipWorldId = function() return "ClientShipWorld:abc" end
  p.getProp = function(k) return p.props[k] end
  p.setProp = function(k, v) p.props[k] = v end
  p.warp = function(a) p.warped = a end
  p.currency = function() return p.money end
  p.addCurrency = function(_, n) p.money = p.money + n end
  p.consumeCurrency = function(_, n) p.money = p.money - n; return true end
  return p
end
local pl = fakePlayer({})
t.check(pprobe.evac(pl) == true and pl.warped == "OwnShip", "evac warps to the ship")
t.check(pprobe.arrival(pl) == false, "same world: not arrived yet")
pl.here = "ClientShipWorld:abc"
t.check(pprobe.arrival(pl) == true and line(pl, "O-S5 PASS") and pl.props[pprobe.EVAC_PROPERTY] == nil, "arrival reports once")
t.check(pprobe.evac(pl) == false and line(pl, "O-S5 SKIP"), "evac on the own ship = SKIP")
pl = fakePlayer({})
t.check(pprobe.currency(pl, cfg.probes, false) == true and pl.money == 10 and line(pl, "O-S7 PASS"), "currency added and taken back")
t.check(pprobe.currency(pl, cfg.probes, true) == true and pl.money == 15, "currency keep")

-- 17) universe host: /sb2 oe cez diag, orbitalList, stav v mod storage, restart
local proto = require("sb2_host_protocol")
local host_mod = require("sb2_universe_host")
local files, marker, wall, seq = {}, { v = nil }, 1000000, 0
local api = { get = function(k) return util.deepCopy(files[k]) end, set = function(k, v) files[k] = util.deepCopy(v) end,
  keys = function() local o = {}; for k in pairs(files) do o[#o + 1] = k end return o end, flush = function() end }
local function newUniverseHost()
  local binner = storage.newModStorageBackend({ api = api, log = log, marker = host_mod.newConfigMarker({
    get = function() return util.deepCopy(marker.v) end, set = function(_, v) marker.v = util.deepCopy(v) end }) })
  return host_mod.new({ inner = binner, backend = storage.newUniverseBackend(binner), ctx = ed.buildContext({ log = log }),
    cfg = proto.loadConfig(), log = log, make_seed = function() seq = seq + 1; return "seed" .. seq end,
    make_uid = function() return "uid00001" end, clock = function() return wall end,
    make_orbital = function(get_log)
      return ohost.new({ inner = binner, log = log, factions = ctx.factions, day_seconds = DAY, get_log = get_log })
    end })
end
local uh = newUniverseHost()
t.check(uh:init() == true and uh.orbital ~= nil and uh.core.ctx.orbital == uh.orbital, "universe host wires ctx.orbital")
uh:handleMessage(proto.UMSG.register, { station_id = "A", info = { world_coords = { 0, 0, 0 }, display_name = "Kepler" } })
reply = uh:diag({ sub = "oe", lang = "en", admin = true, words = { "spawn", "wreck_convoy" } })
t.check(has(reply, "Created oe_1"), "diag oe spawn: " .. tostring(reply))
t.check(has(uh:diag({ sub = "oe", lang = "en", admin = false, words = {} }), "admin"), "oe refused without admin")
local list = uh:handleMessage(proto.UMSG.orbitalList, {})
t.check(list.ok == true and #list.events == 1 and list.events[1].kind == "wreck_convoy", "orbitalList returns cards")
local start_day = uh.core:day()
for _ = 1, 3 do uh:diag({ sub = "day", lang = "en", admin = true }) end
t.check(uh.core:day() == start_day + 3 and #uh:handleMessage(proto.UMSG.orbitalList, {}).events == 0,
  "the wreck expires after 3 days")
uh:uninit()
local uh2 = newUniverseHost()
t.check(uh2:init() == true and uh2.orbital.state.events.oe_1.state == "expired", "state survives a restart")

t.finish()
