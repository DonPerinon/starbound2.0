-- mod/tests/sb2_price_history_test.lua – historia cien (kruh), migracia v2 -> v3, vyber znaciek,
-- mierka na pixely a panel grafu (docs/price-history.md).
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local ph = require("sb2_price_history")
local pg = require("sb2_price_graph")
local ms = require("sb2_market_state")
local mig = require("sb2_migrations")
local tags = require("sb2_economy_tags")
local cfg = require("sb2_config").load("/configs/sb2_economy.config")
local tags_cfg = require("sb2_config").load("/configs/sb2_economy_tags.config")

-- ---- kruh ----
local h = ph.new()
ph.record(h, 1, { a = 10.4 })
ph.record(h, 1, { a = 12, b = 5 })
t.check(#h.days == 1 and h.prices.a[1] == 12 and h.prices.b[1] == 5, "record: same day is an upsert")
for d = 2, 30 do ph.record(h, d, { a = d, b = 5 }) end
t.check(#h.days == 20 and h.days[1] == 11 and h.days[20] == 30 and #h.prices.a == 20 and h.prices.a[1] == 11,
  "record: ring keeps the last 20 days")
ph.record(h, 31, { a = 1, b = 5, c = 7 })
local c = ph.series(h, "c")
t.check(#c == 1 and c[1].day == 31 and c[1].price == 7, "series: late item is aligned to the end")
ph.record(h, 100, { a = 2 })
t.check(#h.days == 1 and h.days[1] == 100 and h.prices.b == nil and #h.prices.a == 1, "record: day window prunes a long gap")
t.check(#ph.series(h, "zzz") == 0 and #ph.series(nil, "a") == 0, "series: unknown item / no history is empty")
t.expectError(function() ph.record(h, 99, {}) end, "older", "record: going back in time errors")
ph.addFlow(h, "arrivals", "a", 100)
ph.addFlow(h, "arrivals", "a", 100)
t.check(#h.arrivals.a == 1, "flow: one entry per day")
ph.record(h, 125, { a = 2 })
t.check(h.arrivals.a == nil, "flow: pruned with the window")
t.expectError(function() ph.addFlow(h, "x", "a", 1) end, "flow kind", "flow: bad kind errors")
t.check(ph.validate(h), "validate ok")
t.expectError(function() ph.validate({ days = { "1" }, prices = {}, arrivals = {}, departures = {} }) end, "numbers", "validate: bad day")

-- ---- market state ----
local function fresh(n)
  local s = ms.new("st1", {}, 1)
  local names = require("sb2_util").sortedKeys(tags_cfg.item_overrides)
  for i = 1, n or 3 do
    local name = names[i]
    ms.ensureItem(s, name, 1000, tags.getItemParams(name, tags_cfg.item_overrides[name].category, tags_cfg, cfg))
  end
  ms.recomputeAll(s, cfg)
  return s, names
end
local s, names = fresh()
ms.recordHistory(s)
ms.queueEvent(s, { type = "trade_flow_arrival", item = names[1], magnitude = 0.2, day = 3 })
ms.dayTick(s, cfg, "seed")
ms.dayTick(s, cfg, "seed")
t.check(#s.history.days == 3 and s.history.days[3] == 3 and s.history.prices[names[1]][3] == s.items[names[1]].last_final_price,
  "market state: one record per day tick")
t.check(s.history.arrivals[names[1]][1] == 3, "market state: convoy arrival day remembered")
local before = s.history.prices[names[2]][3]
ms.applyTransaction(s, names[2], 500, false, cfg)
t.check(#s.history.days == 3 and s.history.prices[names[2]][3] == s.items[names[2]].last_final_price
  and s.history.prices[names[2]][3] > before, "market state: a player trade updates today's point")
ms.advanceTo(s, 60, cfg, "seed")
t.check(#s.history.days == 1 and s.history.days[1] == 60, "market state: batch catch-up leaves one point, old days dropped")
ms.validate(s)

local old = fresh()
old.schema_version, old.history = 2, nil
local res = mig.migrate(ms.STATE_TYPE, old, ms.SCHEMA_VERSION, { backup = function() return true end })
t.check(res.migrated and res.state.schema_version == 3 and #res.state.history.days == 0, "migration v2 -> v3: empty history")
ms.validate(res.state)

-- velkost: plny kruh pre vsetky sledovane polozky (docs/price-history.md 1)
local count = require("sb2_util").count(tags_cfg.item_overrides)
local big = fresh(count)
for _ = 1, 25 do ms.dayTick(big, cfg, "seed") end
local bytes = #"{\"days\":[],\"prices\":{},\"arrivals\":{},\"departures\":{}}" + #big.history.days * 6
for name, series in pairs(big.history.prices) do
  bytes = bytes + #name + 6
  for i = 1, #series do bytes = bytes + #tostring(series[i]) + 1 end
end
print("history JSON size: " .. bytes .. " B for " .. count .. " items")
t.check(bytes < 24 * 1024, "size budget: history of all tracked items stays under 24 KB")

-- ---- znacky ----
local pane = SB2_TEST_CONFIGS["/objects/sb2_market/sb2_market_pane.config"].sb2
local gcfg = pane.priceGraph
local function rec(n, d, ty, p, sub) return { n = n, d = d, t = ty, s = 2, p = p, sub = sub } end
local records = {
  rec(1, 5, "faction.blockade_start", { faction = "apex", station = "st1" }),
  rec(2, 5, "faction.blockade_start", { faction = "floran", station = "other" }),
  rec(3, 6, "market.shortage", { category = "ore", station = "st1" }),
  rec(4, 6, "market.shortage", { category = "food", station = "st1" }),
  rec(5, 7, "market.player_pressure", { item = "iron", station = "st1", pct = 12, player = "Gamma" }),
  rec(6, 7, "market.player_pressure", { item = "gold", station = "st1", pct = 12, player = "Gamma" }),
  rec(7, 8, "market.shortage_wide", { category = "ore", station = "other" }, { "st:other", "st:st1" }),
  rec(8, 9, "convoy.delayed", { category = "ore", to = "st1", from = "other" }),
  rec(9, 30, "market.price_shock", { item = "iron", station = "st1", pct = 30 }),
  rec(10, 9, "system.catchup_skipped", { from_day = 1, to_day = 2 }),
}
local q = { records = records, station_id = "st1", item = "iron", category = "ore", from_day = 1, to_day = 20,
  arrivals = { 6 }, departures = {}, kinds = gcfg.kinds, max = 10 }
local list, omitted = pg.markers(q)
local got = {}
for i = 1, #list do got[i] = list[i].kind .. "@" .. list[i].day end
t.check(table.concat(got, " ") == "blockade_start@5 shortage@6 arrival@6 pressure@7 shortage@8 delayed@9" and omitted == 0,
  "markers: station/item/category/window filter, sorted by day: " .. table.concat(got, " "))
q.max = 2
list, omitted = pg.markers(q)
t.check(#list == 2 and omitted == 4 and list[1].kind == "blockade_start" and list[2].kind == "pressure",
  "markers: cap keeps the most important ones")

-- ---- mierka ----
local rect = { left = 10, right = 110, bottom = 0, top = 50 }
local sc = pg.scale({ { day = 1, price = 10 }, { day = 3, price = 30 } }, 20, rect)
t.check(sc.x(1) == 10 and sc.x(2) == 60 and sc.x(3) == 110 and sc.y(10) == 0 and sc.y(20) == 25 and sc.y(30) == 50, "scale: linear days and prices")
sc = pg.scale({ { day = 4, price = 7 } }, 7, rect)
t.check(sc.x(4) == 60 and sc.y(7) == 25 and sc.lo == 6 and sc.hi == 8, "scale: single flat point is centred")
sc = pg.scale({ { day = 1, price = 10 } }, 40, rect)
t.check(sc.hi == 40 and sc.y(40) == 50, "scale: base price is always inside the range")
local col = pg.rgb("^#ff6056;")
t.check(col[1] == 255 and col[2] == 96 and col[3] == 86 and col[4] == 255, "rgb from color code")
t.expectError(function() pg.rgb("^red;") end, "#rrggbb", "rgb: other codes error")

-- ---- layout ----
local i18n = require("sb2_i18n")
i18n.reset()
i18n.load("cs")
local view = require("sb2_market_view")
local model = { cfg = gcfg, colors = pane.colors, metrics = view.newMetrics(pane.textMetrics), translate = i18n.t,
  faction_name = function(id) return id end, thousands = " ", base = 20, markers = pg.markers(q), omitted = 4,
  points = { { day = 1, price = 20 }, { day = 2, price = 30 }, { day = 3, price = 25 }, { day = 4, price = 25 } } }
local ops = pg.layout(model)
local up, down, flat = 0, 0, 0
for i = 1, #ops do
  local o = ops[i]
  if o.kind == "line" and o.width == 2 then
    if o.color[1] == 255 and o.color[2] == 96 then up = up + 1
    elseif o.color[2] == 224 then down = down + 1 else flat = flat + 1 end
  end
  if o.kind == "text" then
    assert(o.position[1] >= 0 and o.position[1] <= gcfg.size[1] and o.position[2] >= 0 and o.position[2] <= gcfg.size[2], "text outside canvas: " .. o.text)
  end
end
t.check(up == 1 and down == 1 and flat == 1, "layout: up red, down green, flat grey segments; texts inside the canvas")
ops = pg.layout({ cfg = gcfg, translate = i18n.t, message = "x" })
t.check(#ops == 2 and ops[2].text == "x", "layout: message only")
t.check(pg.markerCapacity(gcfg, false) == 6 and pg.markerCapacity(gcfg, true) == 5, "legend capacity")

-- ---- panel: denik po stranach, chyby ----
local panel_mod = require("sb2_price_graph_panel")
local function promise(ok, v) return { finished = function() return true end, succeeded = function() return ok end,
  result = function() return v end, error = function() return v end } end
local drawn, sends, logged = {}, {}, 0
local reply_fn
local panel = panel_mod.new({ T = i18n.t, ui = pane, metrics = model.metrics, log = function() logged = logged + 1 end,
  canvas = function() return { clear = function() drawn = {} end, drawRect = function() end, drawLine = function() end,
    drawText = function(_, s) drawn[s] = true end } end,
  set_visible = function() end, faction_name = function(id) return id end,
  send = function(args) sends[#sends + 1] = args; return reply_fn(args) end })
reply_fn = function(args)
  local n = args.before and (args.before - 1) or 40
  return promise(true, { ok = true, total = 40, records = { rec(n, n > 38 and 3 or 1, "faction.blockade_start", { faction = "apex", station = "st1" }) } })
end
local history = { days = { 2, 3 }, prices = { iron = { 10, 12 } }, arrivals = {}, departures = {} }
panel:setData(history, "st1", { { item = "iron", category = "ore", base = 10 } })
panel:toggle()
panel:select("iron")
for _ = 1, 8 do panel:step() end
t.check(#sends == 3 and sends[2].before == 40 and sends[3].before == 39 and sends[1].limit == 100,
  "panel: pages back until the first graph day is covered")
t.check(drawn[i18n.t("graph.day", 3, i18n.t("graph.marker.blockade_start", "apex"))] == true, "panel: blockade in the legend")
panel:select("iron")
t.check(#sends == 3, "panel: records are cached until the next breakdown")
reply_fn = function() return promise(false, "unhandled") end
panel:setData(history, "st1", { { item = "iron", category = "ore", base = 10 } })
panel:step()
t.check(drawn[i18n.t("graph.markersUnavailable")] == true and logged == 1, "panel: no event log -> graph stays, note in the legend")
panel:select("gold")
t.check(drawn[i18n.t("graph.selectHint")] == true, "panel: item not in the market -> hint")

t.finish()
