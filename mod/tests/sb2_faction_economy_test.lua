-- mod/tests/sb2_faction_economy_test.lua – FIS -> DPS eventy: blokada, vojna, dovody (i18n),
-- idempotencia, expiracia, lazy stanice, chybove stavy, validacia configu
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local sb2_config = require("sb2_config")
local fe = require("sb2_faction_economy")
local fs = require("sb2_faction_state")
local ms = require("sb2_market_state")
local tags = require("sb2_economy_tags")
local i18n = require("sb2_i18n")
local util = require("sb2_util")

local ecfg = sb2_config.load("/configs/sb2_economy.config")
local tc = sb2_config.load("/configs/sb2_economy_tags.config")
local fcfg = sb2_config.load("/configs/sb2_factions.config")
local cfg = fe.loadConfig()
t.check(fe.validateConfig(cfg) == true, "shipped config validates")

-- svet: dve stanice v systeme 1_1_1 (cielovy), jedna inde
local function universe()
  return { schema_version = 1, world_seed = "s", known_stations = {
    { station_id = "hub", world_coords = { 1, 1, 1 } },
    { station_id = "hub2", system_key = "system_1_1_1" },
    { station_id = "far", world_coords = { 9, 9, 9 } },
  } }
end

local function stateWithBlockade(day, expires)
  local st = fs.new(day, fcfg)
  fs.addEvent(st, { type = "blockade", faction = "apex", target_station = "hub",
    regional_key = "system_1_1_1", started_day = day, expires_day = expires or (day + 14), cause = "R4" })
  return st
end

local function byStation(list)
  local m = {}
  for i = 1, #list do m[list[i].station_id] = list[i].event end
  return m
end

-- 1. blokada: iba stanice v systeme, spravny label, magnituda, dovod ako kluc + parametre
local u, st = universe(), stateWithBlockade(10)
local out = fe.eventsForDay(10, u, st, cfg)
local m = byStation(out)
t.check(#out == 2 and m.hub and m.hub2 and not m.far, "blockade hits only stations in the blockaded system")
t.check(m.hub.type == "regional_event" and m.hub.label == "blockade_apex", "blockade label + type")
t.approx(m.hub.magnitude, 0.30, 1e-9, "blockade magnitude +0.30")
t.check(m.hub.expires_day == 24 and m.hub.day == 10, "blockade expiry from faction event")
t.check(m.hub.reason.key == "faction_econ.blockade" and m.hub.reason.params[1].i18n == "faction.apex",
  "reason is i18n key + params, not text")
t.check(m.hub.categories[1] == "*", "categories carried")
t.check(out[1].station_id == "hub" and out[2].station_id == "hub2", "deterministic order by station_id")

-- 2. cena: blokada zdvihne cenu cez sb2_market_state a dovod sa objavi v top_reasons
local s = ms.new("hub", { 1, 1, 1 }, 10)
ms.ensureItem(s, "corefragment", 100, tags.getItemParams("corefragment", "ore", tc, ecfg))
ms.recomputeAll(s, ecfg)
local before = s.items.corefragment.last_final_price
ms.queueEvent(s, m.hub)
ms.applyPendingEvents(s, 10)
ms.recomputeAll(s, ecfg)
local after = s.items.corefragment.last_final_price
t.check(after > before, "blockade raises price (" .. before .. " -> " .. after .. ")")
local found = false
for _, r in ipairs(s.items.corefragment.top_reasons_cache) do
  if r.label == "blockade_apex" and r.delta_pct == 30 then found = true end
end
t.check(found, "top_reasons carries blockade_apex +30")

-- 3. idempotencia: druhe volanie v ten isty den aj dalsi den = nic nove
t.check(#fe.eventsForDay(10, u, st, cfg) == 0, "same day second call emits nothing")
t.check(#fe.eventsForDay(11, u, st, cfg) == 0, "next day same event not re-emitted")
t.check(u.faction_event_ledger.schema_version == 1 and u.faction_event_ledger.applied.hub["blockade:ev_0001"] == 24,
  "ledger records source key and expiry (schema 1)")

-- 4. predlzenie blokady (CONTINUE_WAR) = refresh, rovnaka expiracia = nie
st.events[1].expires_day = 30
local refreshed = fe.eventsForDay(12, u, st, cfg)
t.check(#refreshed == 2 and refreshed[1].event.expires_day == 30, "extended blockade re-emitted once")
t.check(#fe.eventsForDay(12, u, st, cfg) == 0, "extended blockade not emitted twice")

-- 5. expiracia: po expires_day ziadne eventy, ledger sa po retencii vycisti
t.check(#fe.eventsForDay(30, u, st, cfg) == 0, "expired blockade emits nothing")
fe.eventsForDay(40, u, st, cfg)
t.check(u.faction_event_ledger.applied.hub == nil, "expired ledger entries pruned after retention")

-- 6. vojna: global event na vsetky stanice, label zoradeny, expiracia z max_war_days
u = universe()
st = fs.new(5, fcfg)
st.factions.floran.at_war_with = "apex"; st.factions.floran.war_days = 4
st.factions.apex.at_war_with = "floran"; st.factions.apex.war_days = 4
out = fe.eventsForDay(5, u, st, cfg)
m = byStation(out)
t.check(#out == 3 and m.far.type == "global_event" and m.far.label == "war_apex_floran", "war is one global event per station, pair once")
t.approx(m.far.magnitude, 1.05, 1e-9, "war magnitude x1.05")
t.check(m.far.expires_day == 5 + 20 - 4, "war expiry = day + max_war_days - war_days")
t.check(m.far.reason.key == "faction_econ.war" and m.far.reason.params[1].i18n == "faction.apex"
  and m.far.reason.params[2].i18n == "faction.floran", "war reason params ordered")
-- idempotentne aj ked den aj war_days rastu spolu
st.factions.floran.war_days = 5; st.factions.apex.war_days = 5
t.check(#fe.eventsForDay(6, u, st, cfg) == 0, "war advancing a day is not re-emitted")
-- mier a nova vojna = novy event
st.factions.floran.at_war_with = nil; st.factions.apex.at_war_with = nil
st.factions.floran.war_days = 0; st.factions.apex.war_days = 0
t.check(#fe.eventsForDay(7, u, st, cfg) == 0, "peace emits nothing (decay is DPS job)")
st.factions.floran.at_war_with = "apex"; st.factions.apex.at_war_with = "floran"
t.check(#fe.eventsForDay(8, u, st, cfg) == 3, "new war of same pair is a new event")

-- 7. lazy stanice: only_ids + eventsForStation
u, st = universe(), stateWithBlockade(10)
out = fe.eventsForDay(10, u, st, cfg, { "far" })
t.check(#out == 0, "only_ids restricts to loaded stations")
local later = fe.eventsForStation(12, u, st, "hub", cfg)
t.check(#later == 1 and later[1].label == "blockade_apex" and later[1].expires_day == 24, "unloaded station gets still-active event later")
t.check(#fe.eventsForStation(12, u, st, "hub", cfg) == 0, "eventsForStation idempotent")
t.expectError(function() fe.eventsForStation(12, u, st, "nope", cfg) end, "not registered", "eventsForStation unknown station errors")

-- 8. hook (ctx.faction_events)
u, st = universe(), stateWithBlockade(10)
local hook = fe.makeHook(cfg)
t.check(#hook(10, u, st) == 2 and #hook(10, u, st) == 0, "hook = eventsForDay with bound config")

-- 9. dovod -> text cez i18n vo vsetkych jazykoch
for _, lang in ipairs({ "en", "sk", "cs" }) do
  i18n.reset(); i18n.load(lang)
  local text = fe.formatReason(m.far.reason, i18n.t)
  t.check(not string.find(text, "reason.faction", 1, true) and string.find(text, "%", 1, true) == nil, "war reason text resolved in " .. lang .. ": " .. text)
  local bev = fe.eventsForStation(11, universe(), stateWithBlockade(10), "hub", cfg)[1]
  local btext = fe.formatReason(bev.reason, i18n.t)
  t.check(not string.find(btext, "reason.faction", 1, true), "blockade reason text resolved in " .. lang .. ": " .. btext)
end
i18n.reset()

-- 10. chyby: neznama frakcia / neznamy typ eventu / zly stav
u = universe()
st = fs.new(10, fcfg)
fs.addEvent(st, { type = "blockade", faction = "ghost", regional_key = "system_1_1_1", expires_day = 20 })
t.expectError(function() fe.eventsForDay(10, u, st, cfg) end, "unknown faction 'ghost'", "unknown faction in blockade errors")
st = fs.new(10, fcfg)
fs.addEvent(st, { type = "alliance", faction = "apex", expires_day = 20 })
t.expectError(function() fe.eventsForDay(10, u, st, cfg) end, "unknown faction event type 'alliance'", "unknown event type errors")
st = fs.new(10, fcfg)
st.factions.apex.at_war_with = "ghost"
t.expectError(function() fe.eventsForDay(10, u, st, cfg) end, "unknown faction 'ghost'", "war with unknown faction errors")
st = fs.new(10, fcfg)
fs.addEvent(st, { type = "blockade", faction = "apex", expires_day = 20 })
t.expectError(function() fe.eventsForDay(10, u, st, cfg) end, "regional_key", "blockade without regional_key errors")
t.expectError(function() fe.eventsForDay(10, u, { schema_version = 9 }, cfg) end, "schema_version", "bad faction state schema errors")
t.expectError(function() fe.eventsForDay("x", u, fs.new(1, fcfg), cfg) end, "day must be a number", "non-numeric day errors")
u = universe(); u.faction_event_ledger = { schema_version = 2, applied = {} }
t.expectError(function() fe.eventsForDay(10, u, fs.new(10, fcfg), cfg) end, "faction_event_ledger", "bad ledger schema errors")
t.expectError(function() fe.eventsForDay(10, { schema_version = 1 }, fs.new(10, fcfg), cfg) end, "known_stations", "universe without stations errors")

-- 11. enabled=false vypne efekt, validacia configu
local off = util.deepCopy(cfg); off.effects.blockade.enabled = false
t.check(#fe.eventsForDay(10, universe(), stateWithBlockade(10), off) == 0, "disabled blockade effect emits nothing")
local function bad(mut, pat, label)
  local c = util.deepCopy(cfg); mut(c)
  t.expectError(function() fe.validateConfig(c) end, pat, label)
end
bad(function(c) c.schema_version = 2 end, "schema_version", "config wrong schema refuses")
bad(function(c) c.effects.alliance = c.effects.war end, "no implementation", "config effect without implementation refuses")
bad(function(c) c.effects.war.event_type = "x" end, "event_type", "config bad event_type refuses")
bad(function(c) c.effects.war.scope = "galaxy" end, "scope", "config bad scope refuses")
bad(function(c) c.effects.war.magnitude = "1.05" end, "magnitude", "config non-numeric magnitude refuses")
bad(function(c) c.effects.war.reason_params = { "bogus" } end, "unknown reason param", "config unknown reason param refuses")
bad(function(c) c.effects.war.categories = {} end, "categories", "config empty categories refuses")
bad(function(c) c.factions_cfg = nil end, "factions_cfg", "config without factions_cfg refuses")
bad(function(c) c.ledger_retention_days = -1 end, "ledger_retention_days", "config negative retention refuses")

-- 12. determinizmus: dva identicke vstupy = identicke eventy
local a = fe.eventsForDay(10, universe(), stateWithBlockade(10), cfg)
local b = fe.eventsForDay(10, universe(), stateWithBlockade(10), cfg)
local same = #a == #b
for i = 1, #a do
  same = same and a[i].station_id == b[i].station_id and a[i].event.label == b[i].event.label
    and a[i].event.expires_day == b[i].event.expires_day
end
t.check(same, "identical inputs give identical events")

t.finish()
