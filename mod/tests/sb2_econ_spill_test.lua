-- mod/tests/sb2_econ_spill_test.lua – dovod ceny pre rozliate outbound eventy (KI-007 dodatok):
-- extreme_glut stanice s "_" v id prejde commitDelivery -> stationStepWorld -> breakdown a
-- reasonLines ho zlozi z reason ({key, params}) v en/sk/cs, nie z suroveho labelu.
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local ed = require("sb2_economy_day")
local tf = require("sb2_trade_flow")
local ms = require("sb2_market_state")
local tags = require("sb2_economy_tags")
local view = require("sb2_market_view")
local i18n = require("sb2_i18n")

local ctx = ed.buildContext({})
local function market(id, day)
  local s = ms.new(id, { 0, 0, 0 }, day)
  ms.ensureItem(s, "corefragment", 100, tags.getItemParams("corefragment", "ore", ctx.tags, ctx.ecfg))
  ms.recomputeAll(s, ctx.ecfg)
  return s
end

local SRC, DST = "world_ab12cd34", "world_ef56ab78"
local function run(display_name)
  local u = tf.newUniverse("seed", 100)
  local f = ed.newFactionState(100, ctx)
  ed.registerStation(u, f, SRC, { world_coords = { 0, 0, 0 }, home_race = "apex", display_name = display_name }, ctx)
  ed.registerStation(u, f, DST, { world_coords = { 1, 0, 0 }, home_race = "human" }, ctx)
  ed.universeDay(u, f, 101, ctx)
  local src, dst = market(SRC, 100), market(DST, 100)
  t.check(ms.applyTransaction(src, "corefragment", 100000, true, ctx.ecfg).extreme ~= nil, "setup: extreme glut")
  local d1 = ed.prepareDelivery(u, f, SRC, 101, ctx)
  local r1 = ed.stationStepWorld(src, d1, 101, ctx)
  ed.commitDelivery(u, SRC, d1.delivery_id, r1, ctx)
  local ev = u.station_event_inbox[DST][1]
  t.check(ev.reason ~= nil and ev.reason.key == "econ_spill.extreme_glut", "routed event carries reason key")
  local d2 = ed.prepareDelivery(u, f, DST, 101, ctx)
  local r2 = ed.stationStepWorld(dst, d2, 101, ctx)
  ed.commitDelivery(u, DST, d2.delivery_id, r2, ctx)
  local rows = ms.breakdownRows(dst, ctx.ecfg)
  for _, row in ipairs(rows) do
    if row.item == "corefragment" then return row end
  end
  error("no corefragment row")
end

local function lines(row, lang)
  i18n.load(lang)
  return view.reasonLines(row.top_reasons, i18n.section("reason"), "%+d%% %s", i18n.section("faction"), i18n.t)
end
local function joined(row, lang) return table.concat(lines(row, lang), " | ") end
local function has(str, needle) return string.find(str, needle, 1, true) ~= nil end

local row = run(nil)
t.check(has(joined(row, "en"), "Glut at " .. SRC), "en line names the source station (id fallback): " .. joined(row, "en"))
t.check(has(joined(row, "sk"), "Prebytok na stanici " .. SRC), "sk line: " .. joined(row, "sk"))
t.check(has(joined(row, "cs"), "Přebytek na stanici " .. SRC), "cs line: " .. joined(row, "cs"))
t.check(not has(joined(row, "en"), "extreme"), "no raw label leaks into the line")

local named = run("Kepler Hub")
t.check(has(joined(named, "en"), "Glut at Kepler Hub"), "display_name preferred over station id: " .. joined(named, "en"))

-- scarcity ma vlastny kluc vo vsetkych baliciach
for _, lang in ipairs({ "en", "sk", "cs" }) do
  i18n.load(lang)
  t.check(i18n.t("econ_spill.extreme_scarcity", "X") ~= "econ_spill.extreme_scarcity", lang .. " has scarcity text")
end
t.finish()
