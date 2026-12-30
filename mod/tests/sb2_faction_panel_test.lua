-- mod/tests/sb2_faction_panel_test.lua – demo frakcny stav, validacia dat, riadky listu (en/sk/cs)
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local sb2_config = require("sb2_config")
local fs = require("sb2_faction_state")
local view = require("sb2_faction_view")
local panel = require("sb2_faction_panel")
local i18n = require("sb2_i18n")

local fcfg = sb2_config.load("/configs/sb2_factions.config")
local vcfg = view.loadConfig()

local state, stations = panel.buildDemo(fcfg)
t.check(fs.validate(state) and state.schema_version == fs.SCHEMA_VERSION, "demo state valid and schema-versioned")
t.check(#stations == 4, "four demo stations")
t.check(panel.validateData({ state = state, stations = stations, day = state.day }), "demo data validates")
t.expectError(function() panel.validateData({ state = state, stations = {}, day = "x" }) end, "day", "bad day rejected")
t.expectError(function() panel.validateData({ state = {}, stations = {}, day = 1 }) end, "schema_version", "bad state rejected")
t.expectError(function() panel.validateData(nil) end, "table", "nil data rejected")

for _, lang in ipairs({ "en", "sk", "cs" }) do
  i18n.reset(); i18n.load(lang)
  local r = view.build(state, stations, state.day, fcfg, vcfg, i18n.t)
  t.check(#r.systems == 4 and #r.blockades == 1 and #r.wars == 1, lang .. ": 4 systems, 1 blockade, 1 war")
  t.check(r.systems[1].contested and r.systems[1].system_key == "system_2_2_2", lang .. ": contested system first")
  local lines = panel.toLines(r, i18n.t)
  t.check(#lines == 3 + 4 + 1 + 1, lang .. ": 3 headers + 6 rows (got " .. #lines .. ")")
  t.check(lines[1].kind == "header" and lines[2].kind == "system" and lines[6].kind == "header", lang .. ": layout")
  t.check(lines[7].kind == "blockade" and lines[7].reason ~= nil, lang .. ": blockade has reason")
  t.check(lines[9].kind == "war" and lines[9].reason ~= nil, lang .. ": war has reason")
  for i = 1, #lines do
    t.check(not string.find(lines[i].text, "factionpanel.", 1, true) and not string.find(lines[i].text, "factionview.", 1, true),
      lang .. ": line " .. i .. " translated")
  end
  local rows = panel.toRows(r, i18n.t)
  t.check(#rows == 6 and rows[1].section == "systems" and rows[5].section == "blockades" and rows[6].section == "wars"
    and rows[5].reason ~= nil and rows[6].tag == i18n.t("factionpanel.tag.wars") and not rows[1].tag:find("factionpanel.", 1, true),
    lang .. ": toRows drops the header rows, section is a tag on each row")
end

i18n.reset(); i18n.load("en")
local empty = view.build(fs.new(1, fcfg), {}, 1, fcfg, vcfg, i18n.t)
local el = panel.toLines(empty, i18n.t)
t.check(#el == 6 and el[2].kind == "empty" and el[2].text == "none", "empty state shows 'none' per section (got " .. tostring(el[2].text) .. ")")
local er = panel.toRows(empty, i18n.t)
t.check(#er == 3 and er[1].kind == "empty" and er[3].tag == "WARS", "toRows: empty sections keep one 'none' row with the tag")
t.expectError(function() panel.toLines({}, i18n.t) end, "bad view", "bad view rejected")
t.finish()
