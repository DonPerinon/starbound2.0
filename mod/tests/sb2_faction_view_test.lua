-- mod/tests/sb2_faction_view_test.lua – frakcny panel: kontrola/spor systemov, blokady, vojny,
-- dovody, poradie, limity, en/sk/cs texty, chybove stavy
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local sb2_config = require("sb2_config")
local fs = require("sb2_faction_state")
local view = require("sb2_faction_view")
local i18n = require("sb2_i18n")

local fcfg = sb2_config.load("/configs/sb2_factions.config")
local vcfg = view.loadConfig()
t.check(view.validateConfig(vcfg) == true, "shipped config validates")

local stations = {
  { station_id = "hub_b", world_coords = { 2, 2, 2 } },
  { station_id = "hub_a", world_coords = { 1, 1, 1 } },
  { station_id = "hub_a2", system_key = "system_1_1_1" },
  { station_id = "hub_c", world_coords = { 3, 3, 3 } },
  { station_id = "hub_d", world_coords = { 4, 4, 4 } },
}

local function makeState()
  local st = fs.new(10, fcfg)
  st.influence.hub_a = { apex = 0.6 }
  st.influence.hub_a2 = { apex = 0.6, human = 0.2 }       -- system_1_1_1: apex 0.60, human 0.10
  st.influence.hub_b = { floran = 0.45, human = 0.40 }    -- system_2_2_2: spor
  st.influence.hub_c = { avian = 0.2, glitch = 0.1 }      -- system_3_3_3: nikto
  st.influence.ghost = { apex = 0.5 }                     -- stanica mimo known_stations
  fs.addEvent(st, { type = "blockade", faction = "apex", target_station = "hub_b",
    regional_key = "system_2_2_2", started_day = 8, expires_day = 22, cause = "R4" })
  fs.addEvent(st, { type = "blockade", faction = "human", target_station = "hub_c",
    regional_key = "system_3_3_3", started_day = 9, expires_day = 15 })
  fs.addEvent(st, { type = "blockade", faction = "floran", target_station = "hub_a",
    regional_key = "system_1_1_1", started_day = 1, expires_day = 10, cause = "R4" }) -- expirovana
  st.factions.apex.at_war_with = "floran"; st.factions.apex.war_days = 5
  st.factions.floran.at_war_with = "apex"; st.factions.floran.war_days = 6
  return st
end

local function build(state, translate, day, c)
  return view.build(state or makeState(), stations, day or 10, fcfg, c or vcfg, translate or i18n.t)
end

i18n.reset(); i18n.load("en")
local r = build()

-- systemy
t.check(#r.systems == 4, "four systems (got " .. #r.systems .. ")")
t.check(r.skipped_stations == 1, "influence of unknown station counted as skipped")
t.check(r.systems[1].system_key == "system_2_2_2" and r.systems[1].contested, "contested system first")
t.check(r.systems[1].text == "system_2_2_2 contested: Floran 45% vs Human 40% [blockaded by Apex]",
  "contested text with blockade (got '" .. r.systems[1].text .. "')")
local by = {}
for i = 1, #r.systems do by[r.systems[i].system_key] = r.systems[i] end
local a = by.system_1_1_1
t.check(a.controller == "apex" and not a.contested, "apex controls system_1_1_1")
t.check(a.shares[1].pct == 60 and a.shares[2].faction == "human" and a.shares[2].pct == 10, "mean share over 2 stations")
t.check(a.text == "Apex controls system_1_1_1 (60% influence, needs 40%)", "controlled text with threshold (got '" .. a.text .. "')")
t.check(#a.blockaded_by == 0, "expired blockade not shown on system")
local n = by.system_3_3_3
t.check(n.controller == nil and n.text:find("unclaimed: no faction reaches 40%", 1, true) ~= nil, "neutral system explains threshold")
t.check(n.blockaded_by[1] == "human", "blockaded_by lists faction id")
t.check(by.system_4_4_4 ~= nil and by.system_4_4_4.controller == nil and #by.system_4_4_4.shares == 0, "station without influence record gives neutral system with no shares")

-- blokady
t.check(#r.blockades == 2, "two active blockades")
t.check(r.blockades[1].event_id == "ev_0002" and r.blockades[1].days_left == 5, "soonest-ending blockade first, days left 5")
t.check(r.blockades[1].text == "Human blockades system_3_3_3, 5 days left (prices +30%)", "blockade text (got '" .. r.blockades[1].text .. "')")
t.check(r.blockades[1].reason == "Why: cause not recorded", "blockade without cause says so")
t.check(r.blockades[2].days_left == 12 and r.blockades[2].reason == "Why: aggressive, blockades a rival hub", "blockade reason from rule R4")
t.check(r.blockades[2].target_station == "hub_b", "blockade keeps target station")
t.check(build(nil, nil, 20).blockades[1].days_left == 2, "days left follows day")

-- vojny
t.check(#r.wars == 1, "pair listed once")
t.check(r.wars[1].faction_a == "apex" and r.wars[1].faction_b == "floran" and r.wars[1].war_days == 6 and r.wars[1].days_left == 14,
  "war days = max of both, days left = max_war_days - days")
t.check(r.wars[1].text == "Apex vs Floran: day 6, 14 days left (prices +5%)", "war text (got '" .. r.wars[1].text .. "')")
t.check(r.wars[1].reason == "Why: war ends after 20 days at the latest (rule R1)", "war reason")
local st_long = makeState(); st_long.factions.apex.war_days = 40
t.check(build(st_long).wars[1].days_left == 1, "days left never below 1 (as price event)")

-- determinizmus
local r2 = build()
local same = #r2.systems == #r.systems
for i = 1, #r.systems do same = same and r.systems[i].text == r2.systems[i].text end
t.check(same, "identical input gives identical order")
local rev = {}
for i = #stations, 1, -1 do rev[#rev + 1] = stations[i] end
local r3 = view.build(makeState(), rev, 10, fcfg, vcfg, i18n.t)
local same3 = #r3.systems == #r.systems
for i = 1, #r.systems do same3 = same3 and r.systems[i].system_key == r3.systems[i].system_key end
t.check(same3, "station list order does not change row order")
local kcfg = { schema_version = 1, limits = vcfg.limits, contested = vcfg.contested, sort = { systems = "key" },
  list_separator = vcfg.list_separator, text_keys = vcfg.text_keys }
t.check(build(nil, nil, 10, kcfg).systems[1].system_key == "system_1_1_1", "sort=key orders by system key")

-- limity
local lcfg = { schema_version = 1, limits = { max_system_rows = 2, max_blockade_rows = 1, max_war_rows = 1, max_shares_per_row = 1 },
  contested = vcfg.contested, sort = vcfg.sort, list_separator = vcfg.list_separator, text_keys = vcfg.text_keys }
local rl = build(nil, nil, 10, lcfg)
t.check(#rl.systems == 2 and rl.hidden.systems == 2 and rl.hidden_texts.systems == "+2 more", "system limit + hidden text")
t.check(#rl.blockades == 1 and rl.hidden.blockades == 1 and #rl.systems[1].shares == 1, "blockade limit and share limit")

-- jazyky
local expected = {
  en = "Apex vs Floran: day 6, 14 days left (prices +5%)",
  sk = "Apex proti Florani: deň 6, zostáva 14 dní (ceny +5 %)",
  cs = "Apex proti Florani: den 6, zbývá 14 dní (ceny +5 %)",
}
local expected_block = {
  en = "Why: aggressive, blockades a rival hub",
  sk = "Prečo: agresívna, blokuje hub rivala",
  cs = "Proč: agresivní, blokuje hub rivala",
}
for _, lang in ipairs({ "en", "sk", "cs" }) do
  i18n.reset(); i18n.load(lang)
  local rr = build()
  t.check(rr.wars[1].text == expected[lang], "war text " .. lang .. " (got '" .. rr.wars[1].text .. "')")
  t.check(rr.blockades[2].reason == expected_block[lang], "blockade reason " .. lang .. " (got '" .. rr.blockades[2].reason .. "')")
  for _, row in ipairs({ rr.systems[1], rr.systems[2], rr.blockades[1], rr.wars[1] }) do
    t.check(row.text:find("factionview", 1, true) == nil and row.text:find("faction.", 1, true) == nil,
      "no raw key in " .. lang .. " row")
  end
end
i18n.reset(); i18n.load("sk")
t.check(build().systems[1].text:find("je sporný", 1, true) ~= nil, "sk contested text")

-- chyby
i18n.reset(); i18n.load("en")
t.expectError(function() view.build(makeState(), stations, 10, fcfg, vcfg, nil) end, "translate function required", "missing translate")
t.expectError(function() view.build(makeState(), stations, "x", fcfg, vcfg, i18n.t) end, "day must be a number", "bad day")
t.expectError(function() view.build(makeState(), nil, 10, fcfg, vcfg, i18n.t) end, "stations must be a list", "no stations")
t.expectError(function() view.build({}, stations, 10, fcfg, vcfg, i18n.t) end, "schema_version", "bad state")
t.expectError(function() view.build(makeState(), { { station_id = "x" } }, 10, fcfg, vcfg, i18n.t) end, "no system_key or world_coords", "station without system")
t.expectError(function() view.build(makeState(), { { world_coords = { 1, 1, 1 } } }, 10, fcfg, vcfg, i18n.t) end, "no station_id", "station without id")
t.expectError(function()
  local st = makeState(); st.influence.hub_a = { zorg = 0.5 }
  build(st)
end, "unknown faction 'zorg'", "unknown faction in influence")
t.expectError(function()
  local st = makeState(); st.influence.hub_a = { apex = -1 }
  build(st)
end, "bad influence value", "negative influence")
t.expectError(function()
  local st = makeState(); fs.addEvent(st, { type = "mystery", expires_day = 30 })
  build(st)
end, "unknown faction event type", "unknown event type")
t.expectError(function()
  local st = makeState(); fs.addEvent(st, { type = "blockade", faction = "zorg", regional_key = "s", expires_day = 30 })
  build(st)
end, "unknown faction 'zorg'", "blockade by unknown faction")
t.expectError(function()
  local st = makeState(); st.factions.apex.at_war_with = "zorg"
  build(st)
end, "unknown faction 'zorg'", "war with unknown faction")
t.expectError(function()
  local bad = { schema_version = 1, limits = vcfg.limits, contested = vcfg.contested, sort = { systems = "random" },
    list_separator = ", ", text_keys = vcfg.text_keys }
  view.validateConfig(bad)
end, "sort.systems", "bad sort config")
t.expectError(function()
  local bad = { schema_version = 2 }
  view.validateConfig(bad)
end, "schema_version", "bad config schema")
t.expectError(function()
  local keys = {}
  for k, v in pairs(vcfg.text_keys) do keys[k] = v end
  keys.war_row = nil
  view.validateConfig({ schema_version = 1, limits = vcfg.limits, contested = vcfg.contested, sort = vcfg.sort,
    list_separator = ", ", text_keys = keys })
end, "text_keys.war_row", "missing text key")

t.finish()
