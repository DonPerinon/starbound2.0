-- mod/tests/sb2_convoy_wiring_test.lua – M7: konvoje bezia v dennom kroku hosta a menia ceny
-- cez inbox/doruceni (end-to-end host core + agenti svetov), determinizmus, strop konvojov a
-- inboxov, bajtovy rozpocet, dovody v breakdown, co-op mirror kluce, export assignment.
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local core = require("sb2_host_core")
local agent = require("sb2_station_agent")
local proto = require("sb2_host_protocol")
local storage = require("sb2_storage")
local ed = require("sb2_economy_day")
local tf = require("sb2_trade_flow")
local ms = require("sb2_market_state")
local mirror = require("sb2_mirror")
local fe = require("sb2_faction_economy")
local util = require("sb2_util")

local function eq(a, b)
  if type(a) ~= type(b) then return false end
  if type(a) ~= "table" then return a == b end
  for k, v in pairs(a) do if not eq(v, b[k]) then return false end end
  for k in pairs(b) do if a[k] == nil then return false end end
  return true
end

local cfg = proto.loadConfig()
local day_seconds
local function newCtx(logs)
  return ed.buildContext({ log = function(m) logs[#logs + 1] = m end })
end

-- Simulacia: host + svety (A, B, C), hrac sa pohybuje medzi nimi. exporters = A, C (ore), B je ciel.
local function simulate(seed, days_away)
  local logs = {}
  local ctx = newCtx(logs)
  day_seconds = ctx.ecfg.tick_realtime_seconds
  local inner = storage.newMemoryBackend()
  local h = core.new({ backend = storage.newUniverseBackend(inner), ctx = ctx, cfg = cfg,
    log = function(m) logs[#logs + 1] = m end,
    make_seed = function() return seed end, make_uid = function() return "uid00001" end })
  h:init()
  local worlds = {}
  for _, sid in ipairs({ "world_A", "world_B", "world_C" }) do
    local props = storage.newMemoryBackend()
    worlds[sid] = { props = props, env = { station_id = sid, backend = props, ctx = ctx, hcfg = cfg,
      log = function(m) logs[#logs + 1] = m end, base_price = function() return 20 end } }
  end
  local coords = { world_A = { 0, 0, 0 }, world_B = { 1, 0, 0 }, world_C = { 0, 1, 0 } }
  for sid, c in pairs(coords) do
    local info = { world_coords = c, display_name = "Station " .. sid:sub(-1) }
    if sid ~= "world_B" then
      info.exports = { "ore" }
      info.export_items = { ore = { "corefragment" } }
    else
      info.exports = {}   -- iba ciel (importer)
    end
    h:registerStation({ station_id = sid, info = info })
  end
  local function step(world_id, seconds)
    local w = worlds[world_id]
    local elapsed = 0
    while elapsed < seconds do
      local req = h:poll(30, world_id)
      elapsed = elapsed + 30
      if req ~= nil then
        local reply
        if req.message == proto.MSG.hello then reply = agent.handleHello(w.env, req.args)
        else reply = agent.handleDeliver(w.env, req.args) end
        h:onResponse(req.id, true, reply)
      end
    end
  end
  -- den 0: bootstrap trhov (A, B, C)
  for _, sid in ipairs({ "world_A", "world_B", "world_C" }) do step(sid, 150) end
  local sim = { h = h, worlds = worlds, logs = logs, ctx = ctx, step = step }
  sim.market = function(sid) return worlds[sid].props.load(storage.marketKey(sid, "uid00001")) end
  return sim
end

local sim = simulate("m7seed")
local h, B = sim.h, "world_B"
local before = util.deepCopy(sim.market(B))
local price0 = before.items.corefragment.last_final_price
-- hrac ostane `days_away` dni na svete C; A a B su nenacitane
sim.step("world_C", day_seconds * 5)
t.check(h:day() >= 5, "five economy days passed on world C")
local u = h.universe
t.check(#u.trade_flows >= 3, "convoys were scheduled by the daily step (" .. #u.trade_flows .. ")")
local arrivals_B, departures_A = 0, 0
for _, ev in ipairs(u.station_inbox[B] or {}) do if ev.type == "trade_flow_arrival" then arrivals_B = arrivals_B + 1 end end
for _, ev in ipairs(u.station_inbox["world_A"] or {}) do if ev.type == "trade_flow_departure" then departures_A = departures_A + 1 end end
t.check(arrivals_B >= 1, "arrival events wait in the inbox of the unloaded station B (" .. arrivals_B .. ")")
t.check(departures_A >= 1, "departure events wait in the inbox of the unloaded station A (" .. departures_A .. ")")
t.check(eq(sim.market(B), before), "no direct write into the world property of an unloaded station")
-- day log: one line with convoy summary
local day_lines = 0
for _, l in ipairs(sim.logs) do
  if l:find("host: day ", 1, true) and l:find("convoys +", 1, true) and l:find("arriving", 1, true) then day_lines = day_lines + 1 end
end
t.check(day_lines >= 5, "one summary log line per day with convoy counts (" .. day_lines .. ")")

-- catch-up pri navsteve: B dostane arrival eventy, cena klesne, dovod je citatelny
sim.step(B, 150)
local after = sim.market(B)
local item = after.items.corefragment
t.check(#(u.station_inbox[B] or {}) == 0 or u.station_inbox[B] == nil, "inbox of B drained after the visit")
t.check(item.regional_modifiers_cached.trade_flow < 0, "arrivals lower the trade_flow modifier on B ("
  .. string.format("%.3f", item.regional_modifiers_cached.trade_flow) .. ")")
t.check(item.last_final_price < price0, "price on B is lower after convoys arrived ("
  .. string.format("%.2f < %.2f", item.last_final_price, price0) .. ")")
local rows = ms.breakdownRows(after, sim.ctx.ecfg)
local reason_text
for _, r in ipairs(rows) do
  if r.item == "corefragment" then
    for _, tr in ipairs(r.top_reasons) do
      if tr.label == "trade_flow" then reason_text = tr.reason end
    end
  end
end
t.check(reason_text ~= nil and reason_text.key == "econ_convoy.arrival", "breakdown carries a convoy arrival reason")
local text = fe.formatReason(reason_text, function(k, ...) return k .. "|" .. table.concat({ ... }, ",") end)
t.check(text:find("econ_convoy.arrival|Station", 1, true) ~= nil, "reason names the source station: " .. text)

-- A: odchody zdvihli cenu (po navsteve)
local a_before = sim.market("world_A").items.corefragment.last_final_price
sim.step("world_A", 150)
local a_item = sim.market("world_A").items.corefragment
t.check(a_item.regional_modifiers_cached.trade_flow > 0, "departures raise the trade_flow modifier on source A")

-- determinizmus: rovnaky seed = rovnaky stav
local sim2 = simulate("m7seed")
sim2.step("world_C", day_seconds * 5)
sim2.step(B, 150)
t.check(#sim2.h.universe.trade_flows == #sim.h.universe.trade_flows,
  "same seed gives the same number of convoys")
local flows1, flows2 = {}, {}
for _, c in ipairs(sim.h.universe.trade_flows) do flows1[#flows1 + 1] = c.id .. c.source_station .. c.dest_station .. c.arrive_day end
for _, c in ipairs(sim2.h.universe.trade_flows) do flows2[#flows2 + 1] = c.id .. c.source_station .. c.dest_station .. c.arrive_day end
t.check(#flows1 > 0 and table.concat(flows1) == table.concat(flows2), "same seed: identical convoys")
t.check(eq(sim.market(B).items.corefragment.regional_modifiers_cached, sim2.market(B).items.corefragment.regional_modifiers_cached)
  or math.abs(sim.market(B).items.corefragment.regional_modifiers_cached.trade_flow
    - sim2.market(B).items.corefragment.regional_modifiers_cached.trade_flow) < 1e-9, "same seed: same price effect on B")

-- export assignment (host core): bez explicitnych exports deterministicky, rozne stanice, explicit ostava
local logs = {}
local ctx = newCtx(logs)
local function newHost()
  local hh = core.new({ backend = storage.newUniverseBackend(storage.newMemoryBackend()), ctx = ctx, cfg = cfg,
    log = function(m) logs[#logs + 1] = m end, make_seed = function() return "seedX" end, make_uid = function() return "uid00002" end })
  hh:init()
  return hh
end
-- bonus categories (crafting_material) come on top of the base slots
local function baseCount(exports)
  local n = 0
  for i = 1, #exports do
    if not ctx.tfcfg.export_bonus_categories[exports[i]] then n = n + 1 end
  end
  return n
end
local hx = newHost()
local seen = {}
for i = 1, 12 do
  hx:registerStation({ station_id = "world_x" .. i })
end
for i = 1, #hx.universe.known_stations do
  local rec = hx.universe.known_stations[i]
  t.check(baseCount(rec.exports) == ctx.tfcfg.export_categories_per_station and rec.exports_source == "assigned",
    "station " .. rec.station_id .. " got " .. #rec.exports .. " assigned exports")
  seen[table.concat(rec.exports, "+")] = true
end
t.check(util.count(seen) >= 3, "assigned exports differ across stations (" .. util.count(seen) .. " variants)")
local hy = newHost()
for i = 1, 12 do hy:registerStation({ station_id = "world_x" .. i }) end
t.check(eq(hx.universe.known_stations, hy.universe.known_stations), "export assignment is deterministic")
hx:registerStation({ station_id = "world_ex", info = { exports = { "medicine" } } })
local ex = hx.universe.known_stations[#hx.universe.known_stations]
t.check(ex.exports[1] == "medicine" and #ex.exports == 1 and ex.exports_source == "explicit", "explicit exports are kept")
t.expectError(function() tf.assignExports("s", "x", {}, 1) end, "categories", "assignExports needs categories")

-- a bonus category never takes a slot from the others: same base exports with and without it
local base_cats, all_cats = { "food", "fuel", "medicine", "ore" }, { "extra", "food", "fuel", "medicine", "ore" }
local with_bonus, same_base = 0, true
for i = 1, 60 do
  local plain = tf.assignExports("s", "st" .. i, base_cats, 2)
  local bonus = tf.assignExports("s", "st" .. i, all_cats, 2, { extra = 0.3 })
  local rest = {}
  for k = 1, #bonus do
    if bonus[k] == "extra" then with_bonus = with_bonus + 1 else rest[#rest + 1] = bonus[k] end
  end
  if table.concat(rest, "+") ~= table.concat(plain, "+") then same_base = false end
end
t.check(same_base, "bonus category does not change the other exports")
t.check(with_bonus > 6 and with_bonus < 30, "bonus category reaches about the configured share (" .. with_bonus .. "/60)")

-- reconcile stareho stavu (default {"ore"} u vsetkych stanic) pri init
local inner_old = storage.newMemoryBackend()
local backend_old = storage.newUniverseBackend(inner_old)
local hz = core.new({ backend = backend_old, ctx = ctx, cfg = cfg, log = function(m) logs[#logs + 1] = m end,
  make_seed = function() return "seedZ" end, make_uid = function() return "uid00003" end })
hz:init()
for i = 1, 6 do
  hz:registerStation({ station_id = "world_o" .. i, info = { exports = { "ore" } } })
  hz.universe.known_stations[i].exports_source = nil   -- stary zaznam bez zdroja
end
hz.universe.known_stations[6].exports = { "medicine", "ore" }
hz.dirty.stations = true; hz:flush()
local hz2 = core.new({ backend = backend_old, ctx = ctx, cfg = cfg, log = function(m) logs[#logs + 1] = m end,
  make_seed = function() return "x" end, make_uid = function() return "uid00003" end })
hz2:init()
local legacy_ok = true
for i = 1, 5 do
  local rec = hz2.universe.known_stations[i]
  if rec.exports_source ~= "assigned" or baseCount(rec.exports) ~= ctx.tfcfg.export_categories_per_station then legacy_ok = false end
end
t.check(legacy_ok, "legacy default exports are reassigned on init")
t.check(hz2.universe.known_stations[6].exports_source == "explicit" and hz2.universe.known_stations[6].exports[1] == "medicine",
  "non-default legacy exports are kept as explicit")

-- galaxia ulozena pred kategoriou crafting_material: raz sa doplni prideleným staniciam
do
  local inner = storage.newMemoryBackend()
  local backend = storage.newUniverseBackend(inner)
  local function open()
    local h = core.new({ backend = backend, ctx = ctx, cfg = cfg, log = function(m) logs[#logs + 1] = m end,
      make_seed = function() return "seedP" end, make_uid = function() return "uid00004" end })
    h:init()
    return h
  end
  local old = open()
  for i = 1, 20 do old:registerStation({ station_id = "world_p" .. i }) end
  old:registerStation({ station_id = "world_pex", info = { exports = { "medicine" } } })
  -- stav spred chains: ziadny exporter novej kategorie, ziadny zaznam o doplneni
  for _, rec in ipairs(old.universe.known_stations) do
    for k = #rec.exports, 1, -1 do
      if rec.exports[k] == "crafting_material" then table.remove(rec.exports, k) end
    end
  end
  old.universe.export_bonus_applied = nil
  old.dirty.stations, old.dirty.core = true, true
  old:flush()
  local function exporters(h)
    local out = {}
    for _, rec in ipairs(h.universe.known_stations) do
      if table.concat(rec.exports, "+"):find("crafting_material", 1, true) then out[#out + 1] = rec.station_id end
    end
    return table.concat(out, ",")
  end
  local first = open()
  local added = exporters(first)
  t.check(added ~= "" and not added:find("world_pex", 1, true), "old save gets exporters of the new category (" .. added .. ")")
  t.check(first.universe.export_bonus_applied.crafting_material == true, "the reconcile is recorded")
  local rec = first.universe.known_stations[1]
  for k = #rec.exports, 1, -1 do
    if rec.exports[k] == "crafting_material" then table.remove(rec.exports, k) end
  end
  first.dirty.stations = true
  first:flush()
  local before = exporters(first)
  t.check(exporters(open()) == before, "the reconcile runs only once")
end

-- stropy: max_departures_per_day, max_active_convoys, inbox
local function bigWorld(count, seed)
  local lg = {}
  local c = newCtx(lg)
  local u = tf.newUniverse(seed or "cap", 0)
  local f = ed.newFactionState(0, c)
  local cats = util.sortedKeys(c.tags.category_defaults)
  for i = 1, count do
    local sid = string.format("w%03d", i)
    ed.registerStation(u, f, sid, { world_coords = { i % 7, math.floor(i / 7) % 5, 0 }, home_race = "human",
      exports = tf.assignExports(u.world_seed, sid, cats, c.tfcfg.export_categories_per_station, c.tfcfg.export_bonus_categories) }, c)
  end
  return u, f, c
end
local u56, f56, c56 = bigWorld(56)
local max_dep, max_active, inbox_over = 0, 0, nil
for d = 1, 40 do
  local r = ed.universeDay(u56, f56, d, c56)
  local created = r.convoys
  if created > max_dep then max_dep = created end
  if r.active_convoys > max_active then max_active = r.active_convoys end
  if r.inbox_total > c56.day_cfg.max_inbox_total then inbox_over = d end
end
t.check(inbox_over == nil, "inbox total stays within the global cap every day")
local dep_limit = tf.departureLimit(56, c56.tfcfg)
t.check(max_dep > 0 and max_dep <= dep_limit, "convoys per day capped (" .. max_dep .. " <= " .. dep_limit .. ")")
t.check(max_active <= c56.tfcfg.max_active_convoys, "convoys en route within max_active_convoys (" .. max_active .. ")")
for sid, list in pairs(u56.station_inbox) do
  if #list > c56.tfcfg.max_inbox_per_station then t.check(false, "inbox of " .. sid .. " over per-station cap") end
end
-- bajtovy rozpocet: konvoje + inboxy ohranicene (mod storage 4 MiB zdielane so ~56 stanicami)
local flows_bytes = storage.estimateJsonSize(u56.trade_flows)
local inbox_bytes = storage.estimateJsonSize(u56.station_inbox) + storage.estimateJsonSize(u56.station_event_inbox)
print(string.format("INFO  56 stations, 40 days: flows %d B (%d convoys), inbox %d B", flows_bytes, #u56.trade_flows, inbox_bytes))
t.check(flows_bytes <= 40000, "convoy state stays small (<= 40 KB), got " .. flows_bytes)
-- 410 KB since the 7th category (crafting_material) lengthens some inbox entries
t.check(inbox_bytes <= 410000, "inbox state stays bounded (<= 410 KB), got " .. inbox_bytes)
local sample = u56.trade_flows[1]
t.check(sample ~= nil and sample.items ~= nil and util.count(sample.items) <= c56.tfcfg.items_per_convoy, "convoy carries at most items_per_convoy items")

-- globalny strop inboxov sa vynuti a zapocita (nikdy ticho)
local u20, f20, c20 = bigWorld(20, "tight")
c20.day_cfg.max_inbox_total = 40
for d = 1, 15 do ed.universeDay(u20, f20, d, c20) end
t.check(tf.inboxTotal(u20) <= 40, "global inbox cap enforced (" .. tf.inboxTotal(u20) .. " <= 40)")
t.check(u20.inbox_dropped.total > 0, "dropped events are counted (" .. u20.inbox_dropped.total .. ")")

-- mirror: konvoje su kompaktne kluce c/<id> a menia sa iba zmenene
local entries = mirror.collect(u56, f56)
local nconv = 0
for k, v in pairs(entries) do
  if k:sub(1, 2) == "c/" then
    nconv = nconv + 1
    t.check(type(v.s) == "string" and type(v.d) == "string" and type(v.a) == "number" and type(v.r) == "number" and v.items == nil,
      "mirror convoy entry is compact: " .. k)
  end
end
t.check(nconv == #u56.trade_flows and nconv > 0, "mirror has one c/ entry per convoy (" .. nconv .. ")")
t.check(storage.estimateJsonSize(entries) < cfg.mirror_max_bytes * 6, "mirror full stays within a few parts")
local server = mirror.newServer({ epoch = "e1", max_bytes = cfg.mirror_max_bytes, max_delta_parts = cfg.mirror_max_delta_parts,
  max_full_parts = cfg.mirror_max_full_parts, log = function() end })
server:baseline(entries)
ed.universeDay(u56, f56, 41, c56)
local msgs = server:publish(mirror.collect(u56, f56))
local delta_has_convoy = false
for _, m in ipairs(msgs) do
  for k in pairs(m.args.set or {}) do if k:sub(1, 2) == "c/" then delta_has_convoy = true end end
end
t.check(delta_has_convoy, "a new day sends convoy deltas to co-op clients")
local view_ok = pcall(mirror.toFactionsView, entries)
t.check(view_ok, "factions view ignores convoy keys")

-- i18n: dovody v tychto tvaroch existuju vo vsetkych baliccich
local config = require("sb2_config")
for _, lang in ipairs({ "en", "sk", "cs" }) do
  local pack = config.load("/configs/lang/" .. lang .. ".config")
  local keys = pack.strings or pack
  local found = 0
  local function scan(tbl)
    for k, v in pairs(tbl) do
      if k == "econ_convoy.arrival" or k == "econ_convoy.departure" then found = found + 1
      elseif type(v) == "table" then scan(v) end
    end
  end
  scan(pack)
  t.check(found == 2, lang .. " language pack has the convoy reason keys")
end

t.finish()
