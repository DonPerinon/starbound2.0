-- mod/tests/sb2_map_tooltip_test.lua – SB2 riadky tooltipu systemu a zarovnanie mapy (galaxy-map.md 1.2)
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local T = require("sb2_map_tooltip")
local M = require("sb2_map_layers")
local i18n = require("sb2_i18n")
i18n.reset()
i18n.load("en")

local cfg = SB2_TEST_CONFIGS["/configs/sb2_map.config"]
local fcfg = SB2_TEST_CONFIGS["/configs/sb2_factions.config"]

local effects = T.priceEffects(SB2_TEST_CONFIGS["/configs/sb2_faction_economy.config"])
t.check(effects.blockade == 30 and effects.war == 5, "effects: blockade +30 %, war +5 %")
t.check(next(T.priceEffects(nil)) == nil, "effects: missing config = none")

local market = T.marketFromEntries({ ["s/a"] = { d = 9, p = { ore = 0.4, food = 0.2, fuel = 1.1 } },
  ["s/b"] = { d = 1, p = { medicine = 0.1 } }, ["s/c"] = { d = 9 }, m = { d = 10 } }, 10)
t.check(market.stations.a.day == 9 and market.stations.c == nil and market.stations.m == nil,
  "market: only station entries with a snapshot")

local function built(entry, wars) return { summary = { k = entry }, wars = wars or {} } end
local function rows(b, active, m)
  return T.rows(b, "k", { active = active or { factions = true, conflicts = true }, fcfg = fcfg, cfg = cfg,
    translate = i18n.t, effects = effects, market = m })
end
local function joined(list)
  local out = {}
  for i = 1, #list do out[i] = list[i].text end
  return table.concat(out, "\n")
end

local apex, floran = i18n.t(fcfg.factions.apex.name_key), i18n.t(fcfg.factions.floran.name_key)
local owned = { owner = "apex", contested = false, shares = { { faction = "apex", pct = 60 } },
  blockades = { { faction = "floran", days = 9 } }, station_ids = { "a", "b" } }
local r = rows(built(owned, { { a = "apex", b = "floran", days = 6 } }), nil, market)
local text = joined(r)
t.check(#r == 5, "rows: owner, blockade, war, shortage, stations")
t.check(r[1].text == "Held by " .. apex .. ", influence 60 %" and r[1].color == fcfg.factions.apex.color,
  "rows: owner and share in the faction colour")
t.check(r[2].text == floran .. " blockade, days left: 9, prices +30 %", "rows: blockade with days and price effect")
t.check(r[3].text == "War " .. apex .. " × " .. floran .. ", day 6 of " .. fcfg.thresholds.max_war_days
  .. ", prices +5 %", "rows: war with price effect")
t.check(r[4].text == "Shortage: " .. i18n.t("event.category.food") .. " 20 %, "
  .. i18n.t("event.category.ore") .. " 40 %", "rows: worst shortages first, stale station b ignored")
t.check(r[5].text == "Known stations: 2, data days old: 1", "rows: station count and data age")

t.check(#rows(built(owned), { factions = false, conflicts = false }) == 0, "rows: no layer, no rows")
t.check(joined(rows(built(owned), { conflicts = true })):find("Held by", 1, true) == nil, "rows: factions off")
t.check(joined(rows(built(owned), { factions = true })):find("blockade", 1, true) == nil, "rows: conflicts off")
t.check(#T.rows(built(owned), "other", { active = { factions = true }, fcfg = fcfg, cfg = cfg,
  translate = i18n.t }) == 0, "rows: unknown system")

local contested = { contested = true, shares = { { faction = "apex", pct = 45 }, { faction = "floran", pct = 40 } },
  blockades = {}, station_ids = { "b" } }
text = joined(rows(built(contested), nil, market))
t.check(text:find("Contested: " .. apex .. " 45 %, " .. floran .. " 40 %", 1, true) ~= nil, "rows: contested")
t.check(text:find("Market data too old, days: 9", 1, true) ~= nil and text:find("Shortage", 1, true) == nil,
  "rows: stale market data is not shown as a shortage")
text = joined(rows(built(contested)))
t.check(text:find("data", 1, true) == nil and text:find("Known stations: 1", 1, true) ~= nil,
  "rows: without market data only the station count")
text = joined(rows(built({ contested = false, shares = { { faction = "apex", pct = 30 } }, blockades = {},
  station_ids = { "x" } })))
t.check(text:find("No owner, strongest: " .. apex .. " 30 %", 1, true) ~= nil, "rows: neutral system")
r = rows(built({ contested = false, shares = {}, blockades = { { faction = "apex", days = 2 } }, station_ids = {} },
  { { a = "floran", b = "human", days = 1 } }))
t.check(#r == 1 and r[1].text:find("blockade", 1, true) ~= nil,
  "rows: blockaded system without a station has no control row and no unrelated war")

local many = { contested = false, shares = {}, station_ids = { "x" }, blockades = {} }
for i = 1, 9 do many.blockades[i] = { faction = "apex", days = i } end
t.check(#rows(built(many)) == cfg.tooltip_max_rows, "rows: capped at tooltip_max_rows")

-- zalomenie
local w = T.wrap("aaa bbb ccc ddd", 7)
t.check(#w == 2 and w[1] == "aaa bbb" and w[2] == "ccc ddd", "wrap: by words")
t.check(#T.wrap("čččč čččč", 9) == 1, "wrap: counts UTF-8 characters, not bytes")
t.check(#T.wrap("abcdefghij", 4) == 1, "wrap: a long word stays whole")

-- rozsirenie vanilla configu
local tip = { background = { type = "background", fileBody = "/interface/cockpit/systemtooltip.png" },
  name = { position = { 64, 3 } }, type = { position = { 4, 21 } }, explored = { position = { 124, 21 } } }
t.check(T.extend(tip, {}, cfg) == tip, "extend: no rows keeps the vanilla tooltip")
local out = T.extend(tip, { { text = "one", color = { 1, 2, 3 } }, { text = "two", color = { 4, 5, 6 } } }, cfg)
t.check(out.background.fileFooter == "/interface/sb2/map/tooltiprows.png?crop;0;0;176;22"
  and out.background.fileBody == "/interface/sb2/map/tooltiptop.png", "extend: panel grows by the rows")
t.check(out.name.position[2] == 25 and out.name.position[1] == 88 and out.type.position[2] == 43
  and out.explored.position[1] == 172, "extend: vanilla labels move above the rows")
t.check(out.sb2_row1.position[2] == 21 and out.sb2_row2.position[2] == 12 and out.sb2_row2.value == "two",
  "extend: rows top down")
t.check(tip.name.position[2] == 3 and tip.sb2_row1 == nil, "extend: input untouched")
local long = {}
for i = 1, 30 do long[i] = { text = "row", color = { 1, 1, 1 } } end
out = T.extend(tip, long, cfg)
t.check(out.sb2_row17 ~= nil and out.sb2_row18 == nil, "extend: never taller than the panel image")

-- zarovnanie: fallback/F14 zaokruhlenie vs View:uToScreen (FU cockpitview.lua)
local size, scale = { 394, 321 }, 3.0
local worst = 0
for _, camera in ipairs({ { 0, 0 }, { 101.37, -55.81 }, { -1234567.5, 7654321.25 } }) do
  for _, u in ipairs({ { 0, 0 }, { 13, -7 }, { 100, 100 } }) do
    local world = { camera[1] - camera[1] % 1 + u[1], camera[2] - camera[2] % 1 + u[2] }
    for axis = 1, 2 do
      local vanilla = (world[axis] - camera[axis]) * scale + size[axis] * 0.5
      local layer = math.floor(world[axis] * scale + 0.5) + math.floor(size[axis] / 2 - camera[axis] * scale + 0.5)
      worst = math.max(worst, math.abs(layer - vanilla))
    end
  end
end
t.check(worst <= 1, "alignment: layer pixels within 1 px of the star position (" .. worst .. ")")

-- stitky, ktore by sa prekryli, sa rozlozia pod seba; build nesie stanice systemu a vojny
local panel = require("sb2_faction_panel")
local state, stations = panel.buildDemo(fcfg)
for i = 1, #stations do stations[i].world_coords = { 2, 2, 1 } end
state.events = {}
for i = 1, 3 do
  state.events[i] = { id = "ev_" .. i, type = "blockade", faction = "apex", regional_key = "system_2_2_1",
    expires_day = state.day + i }
end
local b = M.build({ state = state, stations = stations, day = state.day }, nil, cfg,
  { active = { factions = true, conflicts = true }, fcfg = fcfg, translate = i18n.t, scale = 3 })
t.check(#b.summary.system_2_2_1.station_ids == #stations, "build: summary lists the stations of the system")
t.check(type(b.wars) == "table", "build: wars returned for the tooltip")
local ys, seen = {}, true
for _, layer in ipairs(b.layers) do
  for _, l in ipairs(layer.spec.labels or {}) do
    local y = l.at[2] * 3 + l.offset[2]
    for _, other in ipairs(ys) do if math.abs(other - y) < 12 then seen = false end end
    ys[#ys + 1] = y
  end
end
t.check(#ys >= 3 and seen, "labels: stacked blockade labels do not overlap")

t.finish()
