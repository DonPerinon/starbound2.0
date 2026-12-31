-- mod/tests/sb2_event_log_test.lua – Galaxy Event Log: store (segmenty, kompakcia, stropy, poskodenie),
-- emittery (priciny, hystereza), mirror, i18n parita, history store probe. docs/event-log.md 12.1.
package.path = "./mod/scripts/?.lua;./mod_history/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local util = require("sb2_util")
local storage = require("sb2_storage")
local elog = require("sb2_event_log")
local emit = require("sb2_event_emit")
local fstate = require("sb2_faction_state")
local ed = require("sb2_economy_day")
local mirror = require("sb2_mirror")

local logs = {}
local function log(m, level) logs[#logs + 1] = (level or "info") .. ": " .. m end
local function count(needle)
  local n = 0
  for _, l in ipairs(logs) do if l:find(needle, 1, true) then n = n + 1 end end
  return n
end

local types = elog.loadTypes()
local base_cfg = elog.loadConfig()
local function cfgWith(over, lim)
  local c = util.deepCopy(base_cfg)
  for k, v in pairs(over or {}) do c[k] = v end
  for k, v in pairs(lim or {}) do c.own[k] = v end
  return c
end

-- backend s pocitadlom zapisov
local function newBackend()
  local mem = storage.newMemoryBackend()
  local b = { saves = 0, deletes = 0, saved_keys = {}, mem = mem }
  b.load = mem.load
  b.keys = mem.keys
  b.save = function(k, v) b.saves = b.saves + 1; b.saved_keys[#b.saved_keys + 1] = k; mem.save(k, v) end
  b.delete = function(k) b.deletes = b.deletes + 1; mem.delete(k) end
  b.flush = function() b.flushed = (b.flushed or 0) + 1 end
  return b
end
local function newLog(b, cfg, strict, uid)
  cfg = cfg or base_cfg
  local l = elog.new({ backend = b, types = types, cfg = cfg, limits = util.deepCopy(cfg.own), mode = "own", log = log,
    strict = strict })
  local ok = l:open(uid or "u1")
  return l, ok
end
local function pressure(st, d, item) return { t = "market.player_pressure", d = d,
  p = { item = item or "ironore", pct = 12, player = "Bob", station = st } } end
local function filler(d) return { t = "market.price_shock", d = d,
  p = { item = "a", pct = 30, reason = "blockade", station = "st1" } } end
local function blockade(d, c) return { t = "faction.blockade_start", d = d, c = c,
  p = { faction = "apex", station = "st1", until_day = d + 3 } } end

-- 1) register typov: validacia + i18n parita (kazdy typ ma vetu v en/sk/cs, rovnaky pocet %s ako parametrov)
t.check(types.cfg.schema_version == 1, "types config has schema_version")
t.expectError(function() elog.validateTypes({ schema_version = 1, types = { ["x.y"] = { severity = 9, params = {},
  subjects = {}, mirror = true } } }) end, "severity", "registry rejects bad severity")
t.expectError(function() elog.validateTypes({ schema_version = 1, types = { ["x.y"] = { severity = 1,
  params = { a = "wat" }, subjects = {}, mirror = true } } }) end, "unknown kind", "registry rejects unknown kind")
local function countPlaceholders(s) local n = 0; for _ in s:gmatch("%%s") do n = n + 1 end; return n end
for _, lang in ipairs({ "en", "sk", "cs" }) do
  local strings = require("sb2_config").load("/configs/lang/" .. lang .. ".config").strings
  local bad = {}
  for name, def in pairs(types.cfg.types) do
    local text = strings[elog.textKey(name)]
    local np = 0
    for _ in pairs(def.params) do np = np + 1 end
    if text == nil or countPlaceholders(text) ~= np then bad[#bad + 1] = name end
    for pname, kind in pairs(def.params) do
      local prefix = kind:match("^lang:(.+)$")
      if prefix then
        -- kazda hodnota lang druhu musi mat kluc; kontrolujeme zname hodnoty
        local values = ({ category = { "ore", "food", "fuel", "refined_metal", "medicine", "advanced_component" },
          ended_by = { "expired", "peace", "faction_retired", "bounty" } })[pname]
        for _, v in ipairs(values or {}) do if strings[prefix .. "." .. v] == nil then bad[#bad + 1] = prefix .. "." .. v end end
      end
    end
  end
  for _, key in ipairs({ "event.unknown", "event.log_disabled", "event.error.bad_request", "event.error.unavailable",
    "event.error.not_admin" }) do if strings[key] == nil then bad[#bad + 1] = key end end
  t.check(#bad == 0, lang .. " pack has every event sentence with matching placeholders: " .. table.concat(bad, ", "))
end

-- 2) append: validacia (strict = error, hra = drop + stats)
local b = newBackend()
local L = newLog(b, nil, true)
t.expectError(function() L:append({ t = "nope.unknown", p = {} }) end, "unknown event type", "strict: unknown type is an error")
t.expectError(function() L:append({ t = "market.shortage", p = { station = "x" } }) end, "missing", "strict: missing param is an error")
t.expectError(function() L:append({ t = "market.shortage", p = { category = "food", station = "x", value = 0.2, extra = 1 } }) end,
  "unexpected param", "strict: extra param is an error")
t.expectError(function() L:append({ t = "faction.peace", c = { 5 }, p = { enemy = "a", faction = "b", war_days = 3 } }) end,
  "existing older n", "strict: cause must be an older existing n")
L:setDay(10)
local n1 = L:append(pressure("st1", 10))
t.check(n1 == 1, "first record has n = 1")
local rec = L:get(1)
t.check(rec ~= nil and rec.t == "market.player_pressure" and rec.s == 2 and rec.d == 10, "record has registry severity and day")
t.check(rec.sub ~= nil and rec.sub[1] == "st:st1" and rec.sub[2] == "pl:Bob", "subjects derived from the registry")
local gl = {}
local L2 = newLog(newBackend(), nil, false)
t.check(L2:append({ t = "nope.unknown", p = {} }) == nil, "game mode: invalid draft is dropped")
t.check(L2:stats().dropped_invalid == 1 and count("invalid draft 'nope.unknown'") == 1, "dropped_invalid counted, warned once")
L2:append({ t = "nope.unknown", p = {} })
t.check(count("invalid draft 'nope.unknown'") == 1, "second invalid draft of a type is silent")

-- 3) segmentacia: 51. zaznam otvori novy segment, flush zapisuje iba otvoreny segment + manifest
local b3 = newBackend()
local L3 = newLog(b3)
L3:setDay(1)
for i = 1, 50 do L3:append(filler(1)) end
L3:flush()
t.check(L3:stats().hot_segments == 1, "50 records fit one segment")
b3.saves, b3.saved_keys = 0, {}
L3:append(filler(1))
t.check(L3:stats().hot_segments == 2, "51st record opens a new segment")
L3:flush()
local seg_writes = 0
for _, k in ipairs(b3.saved_keys) do if k:find("__seg_", 1, true) then seg_writes = seg_writes + 1 end end
t.check(seg_writes == 2 and b3.saves == 3, "rotation writes closed + open segment + manifest (" .. b3.saves .. " saves)")
b3.saves, b3.saved_keys = 0, {}
L3:append(filler(1))
L3:flush()
t.check(b3.saves == 2, "later flush writes only the open segment and the manifest (" .. b3.saves .. ")")
b3.saves = 0
L3:flush()
t.check(b3.saves == 0, "flush without changes writes nothing")
-- n je monotonne aj po restarte
local L3b = newLog(b3)
t.check(L3b:append(filler(2)) == 53 and L3b:count() == 53, "n continues after reload (next record is 53)")

-- 4) kompakcia: s=3 a ich priciny do hlbky 3 prezijú, zvysok zmizne
local small = cfgWith({ segment_events = 5 }, { hot_segments = 2, chronicle_segment_events = 4 })
local b4 = newBackend()
local L4 = newLog(b4, small)
L4:setDay(3)
local p1 = L4:append(pressure("st1", 3))
local sh = L4:append({ t = "market.shortage", d = 3, c = { p1 }, p = { category = "food", station = "st1", value = 0.2 } })
local ag = L4:append({ t = "faction.aggression_raised", d = 3, c = { sh }, p = { aggression = 2, faction = "apex", hunger = 0.6 } })
local bl = L4:append(blockade(3, { ag }))
for i = 1, 40 do L4:append(filler(4)) end
t.check(L4:get(bl) ~= nil and L4:get(ag) ~= nil and L4:get(sh) ~= nil and L4:get(p1) ~= nil,
  "s=3 record and its causes (depth 3) survive compaction")
local gone, reason = L4:get(10)
t.check(gone == nil and reason == "compacted", "plain record is compacted away (get -> compacted)")
local st4 = L4:stats()
t.check(st4.promoted == 3 and st4.compacted > 0 and st4.chronicle_count == 4, "stats: 3 promoted, others compacted, 4 in chronicle")
t.check(L4:get(999) == nil and select(2, L4:get(999)) == "unknown", "future n is unknown")
local q = L4:query({ limit = 100 })
local seen_chronicle = false
for _, r in ipairs(q) do if r.n == p1 then seen_chronicle = true end end
t.check(seen_chronicle and q[1].n > q[#q].n, "query pages through chronicle, newest first")
L4:flush()
local L4b = newLog(b4, small)
t.check(L4b:get(bl) ~= nil and L4b:get(p1) ~= nil, "chronicle survives reload")

-- 5) bajtovy strop: 5000 syntetickych zaznamov nikdy neprekroci log_max_bytes
local cap = cfgWith({}, { hot_segments = 100, log_max_bytes = 60000, chronicle_max_bytes = 20000 })
local b5 = newBackend()
local L5 = newLog(b5, cap)
local worst = 0
for i = 1, 5000 do
  L5:setDay(math.floor(i / 20))
  L5:append(i % 7 == 0 and blockade(math.floor(i / 20), nil) or filler(math.floor(i / 20)))
  if i % 50 == 0 then L5:flush() end
  local s = L5:stats()
  if s.bytes > worst then worst = s.bytes end
end
t.check(worst <= 60000 + 15000, "5000 records stay near the byte cap (worst " .. worst .. ")")
local total_keys = 0
for _, k in ipairs(b5.keys()) do total_keys = total_keys + 1 end
t.check(total_keys < 60, "old segments are really deleted from storage (" .. total_keys .. " keys)")
local shrunk = newLog(newBackend(), cap)
for i = 1, 400 do shrunk:setDay(i); shrunk:append(filler(i)) end
local before_segs = shrunk:stats().hot_segments
shrunk:shrink("test")
t.check(shrunk:stats().hot_segments < before_segs, "shrink() reduces the hot ring")

-- 6) denny strop: 100 draftov -> max + 1 system.events_truncated, s=3 vzdy
local capd = cfgWith({ max_events_per_day = 10 })
local L6 = newLog(newBackend(), capd)
L6:setDay(5)
for i = 1, 100 do L6:append(pressure("st1", 5)) end
for i = 1, 3 do L6:append(blockade(5, nil)) end
L6:endDay(5)
local all = L6:query({ limit = 100 })
local trunc, s3 = nil, 0
for _, r in ipairs(all) do
  if r.t == "system.events_truncated" then trunc = r end
  if r.t == "faction.blockade_start" then s3 = s3 + 1 end
end
t.check(#all == 14 and s3 == 3, "10 capped + 3 blockades written + 1 summary (" .. #all .. ")")
t.check(trunc ~= nil and trunc.p.dropped == 90 and trunc.p.top_type == "market.player_pressure" and trunc.p.day == 5,
  "events_truncated carries the dropped count and the top type")
t.check(L6:stats().dropped_cap == 90, "dropped_cap counted")

-- 7) retaz prici: player_pressure -> shortage -> aggression -> blockade -> war (emittery)
local fcfg = require("sb2_config").load("/configs/sb2_factions.config")
local tfcfg = require("sb2_trade_flow").loadConfig()
local b7 = newBackend()
local L7 = newLog(b7)
local E7 = emit.new({ log = L7, cfg = base_cfg, factions = fcfg, tfcfg = tfcfg, food_category = "food" })
local fs = fstate.new(20, fcfg)
fstate.seedStation(fs, "st1", "apex", fcfg)
fs.factions.apex.aggression, fs.factions.apex.hunger = 2, 0.6
E7:onDelivery("st1", { snapshot = { food = 0.2, ore = 1.0 }, notable = {
  { kind = "player_pressure", item = "ironore", pct = 15, player = "Bob" },
  { kind = "price_shock", item = "ironore", pct = 40, reason = "player_pressure_x" } } }, 20)
local recs = L7:query({})
local by = {}
for _, r in ipairs(recs) do by[r.t] = r end
t.check(by["market.player_pressure"] ~= nil and by["market.player_pressure"].p.player == "Bob", "pressure record names the player")
t.check(by["market.shortage"] ~= nil and by["market.shortage"].c[1] == by["market.player_pressure"].n,
  "shortage cites the player pressure as a cause")
t.check(#recs == 3 and L7:flag("st1", "food") == "low" and L7:flag("st1", "ore") == nil, "only food is in shortage (hysteresis flag low)")
E7:onDelivery("st1", { snapshot = { food = 0.45 } }, 20)
t.check(L7:flag("st1", "food") == "low" and L7:count() == 3, "0.45 is inside the hysteresis band: no event")
E7:onDelivery("st1", { snapshot = { food = 0.6 } }, 21)
local end_rec = L7:query({ limit = 1 })[1]
t.check(end_rec.t == "market.shortage_end" and end_rec.c[1] == by["market.shortage"].n and L7:flag("st1", "food") == nil,
  "shortage_end after crossing the upper threshold, cites the start")
E7:onDelivery("st1", { snapshot = { food = 0.2 }, notable = {}, duplicate = true }, 21)
t.check(L7:count() == 4, "duplicate delivery logs nothing")
E7:onDelivery("st1", { snapshot = { food = 0.2 } }, 22)
local first_seq = fs.next_event_seq
E7:onDay({ day = 22, actions = { apex = { rule = "R3", type = "RAISE_AGGRESSION" } }, faction_state = fs, first_event_seq = first_seq })
local aggr = L7:query({ limit = 1 })[1]
t.check(aggr.t == "faction.aggression_raised" and #aggr.c == 1, "aggression cites the food shortage on the sphere station")
fs.factions.apex.at_war_with = "human"
fs.factions.human.at_war_with = "apex"
first_seq = fs.next_event_seq
local ev = fstate.addEvent(fs, { type = "blockade", faction = "apex", target_station = "st1", regional_key = "k",
  started_day = 23, expires_day = 26, cause = "R4" })
E7:onDay({ day = 23, actions = { apex = { rule = "R4", type = "BLOCKADE", target = "st1", war = true, expires_day = 26 } },
  faction_state = fs, first_event_seq = first_seq })
local war = L7:query({ limit = 1 })[1]
t.check(war.t == "faction.war_declared" and war.p.enemy == "human", "war_declared follows the blockade")
local tree = L7:causes(war.n)
local depth, node = 0, tree
while node ~= nil do depth = depth + 1; node = node.causes[1] end
t.check(depth == 5, "causes(war) walks war > blockade > aggression > shortage > pressure (depth " .. depth .. ")")
local cons = L7:consequences(by["market.player_pressure"].n)
t.check(#cons >= 2, "consequences(pressure) finds the shortage and later records")
-- blokada skonci mierom
fs.factions.apex.at_war_with, fs.factions.human.at_war_with = nil, nil
ev.expires_day, ev.ended_by = 25, "peace"
E7:onDay({ day = 25, actions = { apex = { rule = "R1", type = "PEACE", target = "human" } }, faction_state = fs, first_event_seq = fs.next_event_seq })
local recs25 = L7:query({ since = war.n + 1 })
local kinds25 = {}
for _, r in ipairs(recs25) do kinds25[r.t] = r end
t.check(kinds25["faction.peace"] ~= nil and kinds25["faction.blockade_end"] ~= nil
  and kinds25["faction.blockade_end"].p.ended_by == "peace", "peace and blockade_end (ended_by peace) are logged")
t.check(#kinds25["faction.blockade_end"].c >= 1, "blockade_end cites the start")
-- ostatne druhy
E7:onDay({ day = 30, actions = {}, faction_state = fs, first_event_seq = fs.next_event_seq,
  convoys = { { source_station = "st1", dest_station = "st2" } }, universe = { trade_flows = {} },
  delayed = { { id = "convoy_000001", source_station = "st1", dest_station = "st2", category = "ore", blocked_by = "apex" } },
  skipped = { from = 27, to = 28 } })
local s30 = L7:query({ since = by["market.player_pressure"].n, limit = 100 })
local types30 = {}
for _, r in ipairs(s30) do types30[r.t] = r end
t.check(types30["system.catchup_skipped"] ~= nil and types30["convoy.delayed"] ~= nil and types30["trade.day_summary"] ~= nil,
  "catch-up, delayed convoy and the daily summary are logged")
E7:onRegister({ station_id = "st9", world_coords = { 1, 2, 3 } }, 31)
t.check(L7:query({ limit = 1 })[1].t == "station.registered", "station.registered is logged")
t.check(L7:isEnabled() and count("DISABLED") == 0, "no emitter failed")

-- 8) query: since inclusive, before exclusive, prefix, limit
local L8 = newLog(newBackend())
L8:setDay(1)
for i = 1, 30 do L8:append(i % 2 == 0 and filler(1) or pressure("st1", 1)) end
local qa = L8:query({ since = 10, before = 13 })
t.check(#qa == 3 and qa[1].n == 12 and qa[3].n == 10, "since inclusive, before exclusive, newest first")
local one = L8:query({ since = 7, before = 8, limit = 1 })
t.check(#one == 1 and one[1].n == 7, "single record fetch {since = n, before = n + 1}")
t.check(#L8:query({ prefix = "market.price" }) == 15, "prefix filter")
t.check(#L8:query({ limit = 1000 }) == 30 and #L8:query({ limit = 7 }) == 7, "limit is clamped and honoured")
local page2 = L8:query({ before = 24, limit = 5 })
t.check(#page2 == 5 and page2[1].n == 23, "paging with before = oldest_n")
t.check(L8:latestFor("st:st1").n == 30, "latestFor returns the newest record of a subject")

-- 9) determinizmus: rovnake vstupy = rovnake kluce a hodnoty
local function runScenario()
  local bb = newBackend()
  local l = newLog(bb, small)
  for i = 1, 60 do
    l:setDay(i)
    l:append(i % 9 == 0 and blockade(i, nil) or filler(i))
  end
  l:flush()
  local snap = {}
  for _, k in ipairs(bb.keys()) do snap[k] = bb.load(k) end
  return storage.fingerprint(snap)
end
t.check(runScenario() == runScenario(), "identical inputs give identical stored data")

-- 10) poskodenie
local b10 = newBackend()
local L10 = newLog(b10)
for i = 1, 120 do L10:setDay(i); L10:append(filler(i)) end
L10:flush()
local seg1 = b10.load("sb2_event_log__seg_1")
seg1.events[3].p.pct = 99
b10.mem.save("sb2_event_log__seg_1", seg1)
logs = {}
local L10b = newLog(b10)
local qd, info = L10b:query({ limit = 100 })
t.check(info.damaged == 1 and #qd == 70, "checksum mismatch: only that segment is skipped (" .. #qd .. " readable)")
t.check(count("is damaged (checksum mismatch)") == 1 and L10b:isEnabled(), "damaged segment is logged as error, log stays enabled")
t.check(L10b:append(filler(200)) == 121, "writing continues after a damaged segment")
b10.mem.delete("sb2_event_log__seg_2")
local L10c = newLog(b10)
t.check(L10c:isEnabled() and select(2, L10c:query({})).damaged == 2, "missing segment is damaged too")
-- manifest cudzej verzie: disabled, nic sa nezapise
local b11 = newBackend()
b11.mem.save("sb2_event_log", { schema_version = 99, log_uid = "x" })
local L11, ok11 = newLog(b11)
t.check(ok11 == false and L11.state == "disabled" and b11.saves == 0 and b11.deletes == 0,
  "newer manifest schema: disabled, no write, no delete")
t.check(L11:append(filler(1)) == nil, "disabled log accepts nothing")
t.check(L11:mirrorMeta().disabled == true and #L11:mirrorTail() == 0, "disabled log reports it in the mirror meta")
local b12 = newBackend()
b12.mem.save("sb2_event_log__seg_1", { events = {} })
local L12, ok12 = newLog(b12)
t.check(ok12 == false and b12.saves == 0 and b12.deletes == 0 and L12.reason:find("manifest is missing", 1, true) ~= nil,
  "missing manifest with segments present: disabled, nothing touched")
-- reset (admin) je jedina cesta z disabled; zaloha sa premenuje, nie skopiruje
local okr, rinfo = L12:reset(40, "u1")
t.check(okr and L12:isEnabled() and rinfo.backed_up == 1, "reset enables a new log")
t.check(b12.load("sb2_event_log_bak_40__seg_1") ~= nil and b12.load("sb2_event_log__seg_1") == nil, "old keys were renamed to the backup")
t.check(L12:logUid() == "u1_e1" or L12:logUid():match("_e%d+$") ~= nil, "new log has a log_uid " .. tostring(L12:logUid()))
local old_uid = L10b:logUid()
L10b:reset(41, "u1")
t.check(L10b:logUid() ~= old_uid and L10b:count() == 0 and L10b:append(filler(201)) == 1, "reset starts a new epoch with n = 1")

-- 11) vyjimka v sinku pocas universeDay: den sa dokonci, stav ekonomiky je rovnaky, dennik disabled
local function dayWorld(sink)
  local c = ed.buildContext({ log = log, event_sink = sink })
  local u = require("sb2_trade_flow").newUniverse("seed-x", 0)
  local f = ed.newFactionState(0, c)
  ed.registerStation(u, f, "s_a", { home_race = "human", world_coords = { 1, 1, 1 }, exports = { "ore" } }, c)
  ed.registerStation(u, f, "s_b", { home_race = "apex", world_coords = { 2, 1, 1 }, exports = { "food" } }, c)
  local r = ed.universeDay(u, f, 6, c)
  return u, f, r
end
local u0, f0, r0 = dayWorld(nil)
local Lx = newLog(newBackend())
local Ex = emit.new({ log = Lx, cfg = base_cfg, factions = fcfg, tfcfg = tfcfg })
local calls = 0
local u1, f1, r1 = dayWorld(function(info)
  calls = calls + 1
  Ex:onDay(info)
end)
t.check(calls == r1.ran and r1.ran == r0.ran, "event sink is called once per simulated day (" .. calls .. ")")
t.check(storage.fingerprint(u0) == storage.fingerprint(u1) and storage.fingerprint(f0) == storage.fingerprint(f1),
  "event log does not change the economy state")
local u2, f2, r2 = dayWorld(function() error("boom") end)
t.check(r2.ran == r0.ran and storage.fingerprint(u0) == storage.fingerprint(u2), "throwing sink: the day completes, state unchanged")
t.check(count("event sink failed") >= 1, "throwing sink is logged as error")
local Ly = newLog(newBackend())
local Ey = emit.new({ log = Ly, cfg = base_cfg, factions = fcfg, tfcfg = tfcfg })
Ey:onDay({ day = 1, actions = { apex = { type = "RAISE_AGGRESSION" } }, faction_state = { factions = {} }, first_event_seq = 1 })
t.check(not Ly:isEnabled() and count("DISABLED") >= 1, "emitter exception disables the log loudly")
t.check(Ey:reply({}).disabled == true, "disabled log answers with disabled = true")
-- reply.compacted: starsia historia mohla byt zahodena (prehlad bossov ukaze pocty ako ">=")
local Ec = emit.new({ log = L4, cfg = base_cfg, factions = fcfg, tfcfg = tfcfg })
t.check(Ec:reply({}).compacted == true, "reply reports compacted = true after records were compacted away")
t.check(Ex:reply({}).compacted == false, "reply reports compacted = false for a log that never compacted")

-- 12) result.notable z kroku stanice
local mstate = require("sb2_market_state")
local ctxn = ed.buildContext({ log = log })
t.check(ctxn.notable_cfg ~= nil and ctxn.notable_cfg.price_shock_pct == 25, "ctx carries notable thresholds from the config")
local ms = mstate.new("s_n", { 1, 1, 1 }, 0)
mstate.ensureItem(ms, "ironore", 10, { category = "ore", daily_turnover_baseline = 100, decay_factor = 0.85, jitter_amplitude = 0.0 })
mstate.recomputeAll(ms, ctxn.ecfg)
ms.items.ironore.player_pressure = 0.2
ms.items.ironore.pressure_player = "Eve"
local delivery = { station_id = "s_n", delivery_id = nil, world_seed = "w", trade_events = {}, hook_events = {},
  faction_mods = {}, ack_outbound = 0 }
local res = ed.stationStepWorld(ms, delivery, 1, ctxn)
t.check(res.notable ~= nil and res.notable[1].kind == "player_pressure" and res.notable[1].pct == 20
  and res.notable[1].player == "Eve", "player pressure over 10% is reported with the player name")
local res2 = ed.stationStepWorld(ms, delivery, 1, ctxn)
t.check(res2.notable == nil, "no notable without a day advance")

-- 12b) KI-018: realna cesta applyTransaction(.., player) -> day tick -> notable ma meno (pressure_player sa pri kroku nuluje)
local ms2 = mstate.new("s_n2", { 1, 1, 1 }, 0)
mstate.ensureItem(ms2, "ironore", 10, { category = "ore", daily_turnover_baseline = 100, decay_factor = 0.85, jitter_amplitude = 0.0 })
mstate.recomputeAll(ms2, ctxn.ecfg)
mstate.applyTransaction(ms2, "ironore", 100, false, ctxn.ecfg, "Zed")
local d2 = { station_id = "s_n2", delivery_id = nil, world_seed = "w", trade_events = {}, hook_events = {}, faction_mods = {}, ack_outbound = 0 }
local res3 = ed.stationStepWorld(ms2, d2, 1, ctxn)
t.check(res3.notable ~= nil and res3.notable[1].kind == "player_pressure" and res3.notable[1].player == "Zed",
  "notable carries the player recorded by applyTransaction even though the step resets it")
t.check(ms2.items.ironore.pressure_player == nil, "attribution is cleared after the day step")

-- 13) mirror: tail 40, lm, disabled
local Lm = newLog(newBackend())
Lm:setDay(1)
for i = 1, 60 do Lm:append(i % 2 == 0 and pressure("st1", 1) or filler(1)) end
local uni = { known_stations = {}, economy_last_day = 1, trade_flows = {} }
local fac = { influence = {}, factions = {}, events = {}, day = 1 }
local e1 = mirror.collect(uni, fac, Lm)
local lcount = 0
for k in pairs(e1) do if k:sub(1, 2) == "l/" then lcount = lcount + 1 end end
t.check(lcount == 30 and e1["lm"].last == 60 and e1["lm"].disabled == false,
  "mirror carries the mirror-flagged records (price_shock is not mirrored) and lm (" .. lcount .. ")")
t.check(e1["l/60"] ~= nil and e1["l/60"].t == "market.player_pressure", "l/<n> holds the record")
for i = 1, 100 do Lm:append(pressure("st1", 2 + i, "i" .. i)) end
local e2 = mirror.collect(uni, fac, Lm)
lcount = 0
for k in pairs(e2) do if k:sub(1, 2) == "l/" then lcount = lcount + 1 end end
t.check(lcount == 40 and e2["l/160"] ~= nil and e2["l/121"] ~= nil and e2["l/120"] == nil, "tail is the last 40 records")
local srv = mirror.newServer({ epoch = "e1", max_bytes = 56000, max_delta_parts = 8, max_full_parts = 32, log = log })
srv:baseline(e1)
local msgs = srv:publish(e2)
local sets, dels = 0, 0
for _, m in ipairs(msgs) do
  for _ in pairs(m.args.set or {}) do sets = sets + 1 end
  dels = dels + #(m.args.del or {})
end
t.check(sets >= 40 and dels > 0 and #msgs <= 8, "delta sends new records and deletes old ones (" .. sets .. " set, " .. dels .. " del)")
Lm:disable("test")
local e3 = mirror.collect(uni, fac, Lm)
local any = false
for k in pairs(e3) do if k:sub(1, 2) == "l/" then any = true end end
t.check(not any and e3["lm"].disabled == true, "disabled log: no l/ keys and lm.disabled")
t.check(#srv:fullMessages() >= 1, "full snapshot works with the log keys")

-- 14) formatArgs: poradie podla abecedy, druhy parametrov
local fr = { t = "market.price_shock", p = { item = "ironore", pct = 30, reason = "blockade", station = "st1" } }
local args = elog.formatArgs(types, fr, { station = function(v) return "Hub" end, lang = function(k) return "[" .. k .. "]" end })
t.check(args[1] == "ironore" and args[2] == "+30" and args[3] == "[reason.blockade]" and args[4] == "Hub",
  "formatArgs: key order, signed percent, lang and station resolvers")

-- 15) history store: probe oddeleneho storage
local store = require("sb2_history_store")
local data = {}
root = { getModStorage = function(k) local v = data[k]; return v end, setModStorage = function(k, v) data[k] = v end,
  modStorageKeys = function() local o = {}; for k in pairs(data) do o[#o + 1] = k end; return o end }
t.check(store.available() == true, "history store sees the OpenStarbound API")
t.check(store.probeSeparate(function() return {} end) == true and next(data) == nil, "separate container: probe passes and cleans up")
local sep, why = store.probeSeparate(function() return root.modStorageKeys() end)
t.check(sep == false and why ~= nil and next(data) == nil, "shared container: probe fails (falls back), cleans up")
root = nil
t.check(store.available() == false, "no API: not available")
local backend_api = storage.newModStorageBackend({ api = { get = function(k) return data[k] end, set = function(k, v) data[k] = v end,
  keys = function() local o = {}; for k in pairs(data) do o[#o + 1] = k end; return o end }, marker = false })
local Lh = newLog(backend_api)
Lh:append(filler(1))
Lh:flush()
t.check(data["sb2/universe/sb2_event_log"] ~= nil and data["sb2/universe/sb2_event_log__seg_1"] ~= nil,
  "log runs on the mod storage backend with the standard key prefix")

-- 16) boss report outbox (strana hraca) a draft
local br = require("sb2_boss_report")
local ob = br.newOutbox({ max = 2, retry_seconds = 10, max_attempts = 2, log = log })
local rep = { report_id = "boss:w:1", event = { t = "boss.defeated", p = { boss = "b", level = 1, context = "summon", players = 1 } } }
t.check(ob:add(rep, { 1, 2, 3 }) == "queued" and ob:add(rep) == "duplicate", "outbox dedupes by report_id")
t.check(ob:add({ report_id = "x", event = { t = "faction.peace", p = {} } }) == nil, "outbox refuses other event types")
local req = ob:poll(0)
t.check(req ~= nil and req.system[1] == 1 and ob:poll(0) == nil, "one report in flight at a time")
ob:onReply("boss:w:1", false)
t.check(ob:poll(1) == nil and ob:poll(10) ~= nil, "failed send is retried after the delay")
ob:onReply("boss:w:1", false)
t.check(ob:pending() == 0 and count("dropped after 2 failed attempts") == 1, "report is dropped loudly after max attempts")
ob:add(rep)
ob:poll(0)
ob:onReply("boss:w:1", true)
t.check(ob:pending() == 0 and ob:add(rep) == "duplicate", "accepted report is removed and not re-queued")
local draft = br.buildDraft({ event = { p = { boss = "b", level = 3, context = "raid", players = 5 },
  sub = { "pl:A", "pl:B", "pl:C", "pl:D", "pl:E" } } }, { 1, 2, 3 }, 7)
t.check(draft.p.system == "system_1_2_3" and #draft.sub == 4 and draft.sub[1] == "sys:system_1_2_3" and draft.d == 7,
  "draft: system key, at most 4 subjects")

-- review 2: pri plnom ulozisku sa najprv uvolnia segmenty, na ktore novy manifest neodkazuje
do
  local bf = newBackend()
  local Lf = newLog(bf)
  for i = 1, 60 do Lf:setDay(i); Lf:append(filler(i)) end
  Lf:flush()
  bf.mem.save("sb2_event_log__seg_900", { events = {} })
  local Lg = newLog(bf)  -- osirely kluc sa naplanuje na zmazanie
  local plain_save = bf.save
  bf.save = function(k, v)
    if bf.load("sb2_event_log__seg_900") ~= nil then error("P0: mod storage would exceed 4194304 bytes", 0) end
    plain_save(k, v)
  end
  Lg:append(filler(61))
  t.check(Lg:flush() == true and Lg:isEnabled(), "full storage: flush frees unreferenced keys first and keeps the log")
  t.check(bf.load("sb2_event_log__seg_900") == nil and newLog(bf):count() == Lg:count(), "new data is written")
end
-- review 2: admin reset odomkne vlastne storage zamknute markerom
do
  local br = newBackend()
  local locked = true
  local load, keys = br.load, br.keys
  br.load = function(k) if locked then error("P0: mod storage is empty but state existed before", 0) end return load(k) end
  br.keys = function() if locked then error("P0: locked", 0) end return keys() end
  br.resetMarker = function() locked = false end
  local Lr, okr = newLog(br)
  t.check(okr == false and not Lr:isEnabled() and br.saves == 0, "lost history file: log disabled, nothing written")
  t.check(Lr:reset(5, "u1") and Lr:isEnabled(), "admin reset unlocks and starts a new log")
end

t.finish()
