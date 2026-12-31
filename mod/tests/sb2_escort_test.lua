-- mod/tests/sb2_escort_test.lua – docs/convoy-escort.md 17.1, faza A: config, riziko, zmrazenie,
-- deterministicky hod, denny strop, odlozeny prichod, nasledky straty, vypinac, dennik, zrkadlo, UI data
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local util = require("sb2_util")
local storage = require("sb2_storage")
local tf = require("sb2_trade_flow")
local ed = require("sb2_economy_day")
local fstate = require("sb2_faction_state")
local risk = require("sb2_convoy_risk")
local ms = require("sb2_market_state")
local tags = require("sb2_economy_tags")
local mirror = require("sb2_mirror")
local cv = require("sb2_convoy_view")
local ct = require("sb2_contract_view")
local elog = require("sb2_event_log")
local emit = require("sb2_event_emit")
local i18n = require("sb2_i18n")

local unpack = unpack or table.unpack
-- the mechanics below are tested with fixed risk numbers, not with the tuned values of the shipped config
do
  local r = SB2_TEST_CONFIGS["/configs/sb2_escort.config"].risk
  r.war_risk, r.blockade_risk = 0.12, 0.15
end
local cfg = risk.loadConfig()

local function eq(a, b)
  if type(a) ~= type(b) then return false end
  if type(a) ~= "table" then return a == b end
  for k, v in pairs(a) do if not eq(v, b[k]) then return false end end
  for k in pairs(b) do if a[k] == nil then return false end end
  return true
end

-- 1. config
t.check(risk.validateConfig(cfg) == true and risk.active(cfg), "shipped config validates and is on")
local function bad(path, value, needle)
  local c = util.deepCopy(cfg)
  local block, name = path:match("^(%a+)%.([%a_]+)$")
  c[block][name] = value
  t.expectError(function() risk.validateConfig(c) end, needle, "bad config: " .. path)
end
bad("risk.max_risk", 1.5, "risk.max_risk")
bad("risk.war_rsik", 0.1, "risk.war_rsik")
bad("losses.max_losses_per_day", -1, "losses.max_losses_per_day")
bad("losses.enabled", "yes", "losses.enabled")

-- 2. vypocet rizika
local r = risk.compute(cfg, { gangs = { { id = "g_01", raid_chance = 0.3, strength = 0.6, at = "dest" } },
  war = { { f = "floran", at = "dest" } } })
t.approx(r.src[1].p, 0.108, 1e-9, "gang source 0.6 * 0.3 * 0.6")
t.approx(r.p, 1 - (1 - 0.108) * (1 - 0.12), 1e-9, "sources combine as 1 - product")
r = risk.compute(cfg, { gangs = { { id = "g", raid_chance = 1, strength = 1, vendetta = true } }, blocked_by = "apex" })
t.check(r.p == 0.5, "risk is capped at max_risk")
r = risk.compute(cfg, { war = { { f = "a" }, { f = "b" }, { f = "c" } } })
t.check(#r.src == 2, "at most war_max_factions war sources")
t.check(risk.compute(cfg, {}) == nil, "no source = no risk")
t.check(risk.mainSource({ src = { { k = "war", p = 0.12 }, { k = "blockade", p = 0.15 } } }).k == "blockade", "main source = biggest")

-- svet: A (ore export, apex), B (dopyt, floran), C (human)
local function world(opts)
  opts = opts or {}
  local logs, hooks = {}, { log = nil }
  local o = { log = function(m) logs[#logs + 1] = m end }
  for k, v in pairs(opts.ctx or {}) do o[k] = v end
  local ctx = ed.buildContext(o)
  local u = tf.newUniverse(opts.seed or "seed1", 100)
  local f = ed.newFactionState(100, ctx)
  ed.registerStation(u, f, "A", { world_coords = { 0, 0, 0 }, exports = { "ore" }, home_race = "apex" }, ctx)
  ed.registerStation(u, f, "B", { world_coords = { 1, 0, 0 }, home_race = "floran" }, ctx)
  u.known_stations[2].category_snapshot = { ore = 0.2 }
  if opts.war then
    f.factions.apex.at_war_with, f.factions.floran.at_war_with = "floran", "apex"
  end
  return u, f, ctx, logs, hooks
end

local function tfCtx(ctx, f, over)
  local out = { cfg = ctx.tfcfg, tags = ctx.tags, factions = ctx.factions, faction_state = f, log = ctx.log,
    risk_cfg = ctx.escort_cfg }
  for k, v in pairs(over or {}) do out[k] = v end
  return out
end

local function arrivals(u, sid)
  local n = 0
  for _, ev in ipairs(u.station_inbox[sid] or {}) do if ev.type == "trade_flow_arrival" then n = n + 1 end end
  return n
end

-- 3. odlozeny prichod
local u, f, ctx = world({ war = true })
local made = tf.scheduleDay(u, 101, tfCtx(ctx, f))
local c = made[1]
t.check(c ~= nil and c.arrival_deferred == true and c.risk.p > 0 and c.risk.src[1].k == "war" and c.risk.src[1].f == "floran",
  "war convoy has frozen risk with a named source")
t.check(arrivals(u, c.dest_station) == 0 and #u.station_inbox[c.source_station] > 0, "risk convoy writes only the departure")

local u0, f0, ctx0 = world()
local c0 = tf.scheduleDay(u0, 101, tfCtx(ctx0, f0))[1]
t.check(c0.risk == nil and c0.arrival_deferred == nil and arrivals(u0, c0.dest_station) > 0, "no source = no deferred flag, arrival written now")

-- vypinac: identicke s behom bez modulu
local function run(over, war)
  local uu, ff, cc = world({ war = war })
  local x = tfCtx(cc, ff)
  for k, v in pairs(over) do x[k] = v end
  if over.no_risk then x.risk_cfg = nil end
  for d = 101, 106 do tf.scheduleDay(uu, d, x) end
  return uu
end
local baseline = run({ no_risk = true }, true)
local off = util.deepCopy(cfg)
off.losses.enabled = false
t.check(eq(run({ risk_cfg = off }, true), baseline), "losses.enabled = false behaves exactly as without the module")
off = util.deepCopy(cfg)
off.enabled = false
t.check(eq(run({ risk_cfg = off }, true), baseline), "enabled = false behaves exactly as without the module")

-- 4. deterministicky hod
t.check(risk.roll("s", "convoy_000001") == risk.roll("s", "convoy_000001"), "same seed and convoy = same roll")
local sum, below = 0, 0
for i = 1, 2000 do
  local v = risk.roll("seed1", string.format("convoy_%06d", i))
  sum = sum + v
  if v < 0.12 then below = below + 1 end
  if v < 0 or v >= 1 then sum = sum + 1e9 end
end
t.approx(sum / 2000, 0.5, 0.05, "roll is in [0,1) and roughly uniform")
t.approx(below / 2000, 0.12, 0.03, "share of rolls under 0.12 matches the risk")

-- Internal: konvoj s istou stratou (seed, pre ktory hod padne pod riziko)
local function lostWorld()
  for s = 1, 500 do
    local uu, ff, cc = world({ war = true, seed = "s" .. s })
    local conv = tf.scheduleDay(uu, 101, tfCtx(cc, ff))[1]
    if risk.roll(uu.world_seed, conv.id) < conv.risk.p then return uu, ff, cc, conv, "s" .. s end
  end
  error("no losing seed found")
end

-- 5. zmrazene riziko: mier pred prichodom = dorazi; nikdy nestupne
local u5, f5, ctx5, c5 = lostWorld()
f5.factions.apex.at_war_with, f5.factions.floran.at_war_with = nil, nil
local lost = tf.resolveArrivals(u5, c5.arrive_day, tfCtx(ctx5, f5))
t.check(#lost == 0 and c5.risk.now == 0 and arrivals(u5, c5.dest_station) > 0 and c5.resolved, "peace before arrival: risk 0, convoy arrives")
local u5b, f5b, ctx5b, c5b = lostWorld()
local frozen = c5b.risk.p
fstate.addEvent(f5b, { type = "blockade", faction = "floran", target_station = "B", regional_key = "x", expires_day = 999 })
local _, p = risk.evaluate(u5b, c5b, c5b.arrive_day, { risk_cfg = cfg, factions = ctx5b.factions, faction_state = f5b })
t.approx(p, frozen, 1e-9, "resolution never raises the frozen risk")

-- 6. nasledky straty
local u6, f6, ctx6, c6 = lostWorld()
local x6 = tfCtx(ctx6, f6, { add_hook_event = function(sid, ev) ed.addHookEvent(u6, sid, ev, ctx6) end })
local _, _, lost6 = tf.scheduleDay(u6, c6.arrive_day, x6)
t.check(#lost6 == 1 and c6.status == "lost" and c6.lost.by.k == "war" and c6.lost.by.f == "floran", "convoy is lost with a cause")
local from_lost = 0
for _, ev in ipairs(u6.station_inbox[c6.dest_station] or {}) do if ev.convoy_id == c6.id and ev.type == "trade_flow_arrival" then from_lost = from_lost + 1 end end
t.check(from_lost == 0, "lost convoy writes no arrival")
local hook = u6.station_event_inbox[c6.dest_station][1]
t.check(hook.type == "regional_event" and hook.label == "convoy_lost_ore" and hook.day == c6.arrive_day
  and hook.expires_day == c6.arrive_day + 3 and hook.reason.key == "reason.convoy_lost_war", "loss price event")
t.approx(hook.magnitude, math.min(0.20, c6.magnitude), 1e-9, "loss magnitude = min(0.20, convoy magnitude)")
local names = util.sortedKeys(c6.items)
t.check(eq(hook.items, names), "loss event touches only the convoy items")

local function marketB(day)
  local s = ms.new(c6.dest_station, { 1, 0, 0 }, day)
  for _, name in ipairs(names) do ms.ensureItem(s, name, 100, tags.getItemParams(name, "ore", ctx6.tags, ctx6.ecfg)) end
  ms.ensureItem(s, "sb2_other_ore", 100, tags.getItemParams("sb2_other_ore", "ore", ctx6.tags, ctx6.ecfg))
  ms.recomputeAll(s, ctx6.ecfg)
  return s
end
local market = marketB(c6.arrive_day)
local before, other = market.items[names[1]].last_final_price, market.items.sb2_other_ore.last_final_price
ms.queueEvent(market, hook)
ms.applyPendingEvents(market, c6.arrive_day)
ms.recomputeAll(market, ctx6.ecfg)
t.check(market.items[names[1]].last_final_price > before, "price of a lost item rises at the destination")
t.check(market.items.sb2_other_ore.last_final_price == other, "other items are untouched")
t.check(tf.tradePresence(u6, c6.faction, c6.dest_station, c6.arrive_day, ctx6.tfcfg) == 0, "lost convoy gives no trade presence")

-- supply: ziadny prichodovy relief za strateny konvoj
local supply = require("sb2_supply")
local function relief(status)
  local rec = { station_id = "B", availability = { ore = 0.5 } }
  supply.stepStation(rec, { "ore" }, 110, { { dest_station = "B", source_station = "A", arrive_day = 110, depart_day = 100,
    category = "ore", magnitude = 0.12, status = status } }, false, ctx6.tfcfg.base_magnitude, ctx6.supply_cfg)
  return rec.availability.ore
end
t.check(relief("lost") < relief("arrived"), "lost convoy brings no availability")

-- zmluva sa nezmensi a karta ukaze prepad
local board = require("sb2_contract_board")
t.check(type(board) == "table", "contract board loads")
local contract = { id = "c_001", station_id = c6.dest_station, item = names[1], posted_day = 100, status = "open" }
local fake_state = { contracts = { c_001 = util.deepCopy(contract) }, stats = {} }
fake_state.contracts.c_001.price_effect = { delivered_total = 0 }
fake_state.contracts.c_001.why = { key = "contract.why.shortage", params = {} }
fake_state.contracts.c_001.expires_day = 200
fake_state.contracts.c_001.contributions = {}
fake_state.claims = {}
local cstate = require("sb2_contract_state")
local listed = ct.list(fake_state, u6, c6.arrive_day, { day_seconds = 100, now = 0 })[1]
t.check(listed.lost_convoy ~= nil and listed.lost_convoy.count == c6.items[names[1]] and #listed.convoys == 0,
  "contract card data lists the lost convoy")

-- 7. retencia: strateny sa drzi a potom zmaze ako dorazeny
tf.refreshConvoys(u6, c6.arrive_day + 1, ctx6.tfcfg)
t.check(c6.status == "lost", "refresh keeps status lost")
tf.refreshConvoys(u6, c6.arrive_day + ctx6.tfcfg.retention_days + 1, ctx6.tfcfg)
local still = false
for _, v in ipairs(u6.trade_flows) do if v.id == c6.id then still = true end end
t.check(not still, "retention removes lost convoys")

-- denny strop
local function capWorld(max)
  local uu, ff, cc = world({ war = true })
  local capped = util.deepCopy(cfg)
  capped.losses.max_losses_per_day = max
  capped.risk.war_risk, capped.risk.max_risk = 1, 1
  uu.trade_flows = {}
  for i = 1, 5 do
    uu.trade_flows[i] = { id = "convoy_00000" .. i, source_station = "A", dest_station = "B", faction = "apex",
      category = "ore", items = { ironore = 60 }, depart_day = 101, arrive_day = 103, magnitude = 0.12, status = "departed",
      arrival_deferred = true, risk = { p = 1, src = { { k = "war", f = "floran", p = 1 } } } }
  end
  return uu, tf.resolveArrivals(uu, 103, tfCtx(cc, ff, { risk_cfg = capped }))
end
local uc, lc = capWorld(2)
t.check(#lc == 2 and arrivals(uc, "B") == 3, "daily cap: 2 losses, the rest arrive")
local ud, ld = capWorld(0)
t.check(#ld == 0 and arrivals(ud, "B") == 5, "cap 0 = no losses")

-- riziko vypnute az po odchode: prichod bez hodu
local u8, f8, ctx8, c8 = lostWorld()
local n8 = #tf.resolveArrivals(u8, c8.arrive_day, tfCtx(ctx8, f8, { risk_cfg = off }))
t.check(n8 == 0 and c8.resolved and arrivals(u8, c8.dest_station) > 0, "switched off later: deferred convoy arrives")

-- fail-closed
local u9, f9, ctx9, c9 = lostWorld()
local logs9 = {}
local n9 = #tf.resolveArrivals(u9, c9.arrive_day, tfCtx(ctx9, f9, { log = function(m) logs9[#logs9 + 1] = m end,
  gang_sources = function() error("boom") end }))
t.check(n9 == 0 and arrivals(u9, c9.dest_station) > 0 and tostring(logs9[1]):find("raid check failed", 1, true) ~= nil,
  "error in resolution: convoy arrives and the error is logged")
local broken = ed.buildContext({ log = function() end, escort_cfg = nil })
t.check(broken.escort_cfg ~= nil, "context loads the escort config")
local saved = SB2_TEST_CONFIGS["/configs/sb2_escort.config"]
SB2_TEST_CONFIGS["/configs/sb2_escort.config"] = { schema_version = 9 }
require("sb2_config").clearCache()
local msgs = {}
broken = ed.buildContext({ log = function(m) msgs[#msgs + 1] = m end })
SB2_TEST_CONFIGS["/configs/sb2_escort.config"] = saved
require("sb2_config").clearCache()
t.check(broken.escort_cfg == nil and tostring(msgs[1]):find("schema_version", 1, true) ~= nil,
  "broken config: loud error, convoys as without the module")

-- catch-up: stary deferred konvoj sa vyhodnoti s povodnym dnom
local u10, f10, ctx10, c10 = lostWorld()
tf.resolveArrivals(u10, c10.arrive_day + 30, tfCtx(ctx10, f10))
t.check(c10.status == "lost" and c10.lost.day == c10.arrive_day, "catch-up resolves overdue convoys on their own day")

-- cely universe krok: dennik + pricina + zrkadlo
local found
for s = 1, 300 do
  local uu, ff, cc = world({ seed = "u" .. s, war = true })
  local mem = storage.newMemoryBackend()
  mem.flush = function() end
  local ecfg = elog.loadConfig()
  local log = elog.new({ backend = mem, types = elog.loadTypes(), cfg = ecfg, limits = util.deepCopy(ecfg.own),
    mode = "own", log = function() end, strict = true })
  log:open("u1")
  local emitter = emit.new({ log = log, cfg = ecfg, factions = cc.factions, tfcfg = cc.tfcfg, food_category = "food" })
  cc.event_sink = function(info) emitter:onDay(info) end
  log:setDay(100)
  local war_n = log:append({ t = "faction.war_declared", d = 100, p = { enemy = "floran", faction = "apex" } })
  log:note("war:apex|floran", war_n, 100)
  local total = 0
  for d = 101, 104 do
    ff.factions.apex.at_war_with, ff.factions.floran.at_war_with = "floran", "apex"
    total = total + ed.universeDay(uu, ff, d, cc).lost
  end
  if total > 0 then
    local rec
    for _, e in ipairs(log:query({ limit = 100 })) do if e.t == "convoy.lost" then rec = e end end
    found = { u = uu, f = ff, rec = rec, war_n = war_n, log = log, ctx = cc }
    break
  end
end
t.check(found ~= nil and found.rec ~= nil, "universeDay loses a convoy and logs convoy.lost")
local rec = found.rec
t.check(rec.p.via == "war" and rec.p.who == "floran" and rec.p.odds == 12 and rec.c and rec.c[1] == found.war_n,
  "convoy.lost names the cause and links to the war record")

i18n.load("en")
local T = function(k, ...) return i18n.t(k, ...) end
local text = T("event.convoy.lost", unpack(elog.formatArgs(elog.loadTypes(), rec, { lang = T })))
t.check(text:find("Ore", 1, true) and text:find("war", 1, true) and not text:find("%s", 1, true), "event text: " .. text)

-- zrkadlo a zalozka Konvoje
local entries = mirror.collect(found.u, found.f)
local key, row
for k, v in pairs(entries) do if k:sub(1, 2) == "c/" and v.x == "l" then key, row = k, v end end
t.check(row ~= nil and row.k == 12 and row.rs[1].s == "war" and row.rs[1].f == "floran", "mirror: risk, sources and lost flag")
t.check(storage.estimateJsonSize(row) < 260, "mirror record stays small (" .. storage.estimateJsonSize(row) .. " B)")
local view = cv.build(entries, nil, found.u.economy_last_day, T)
local lost_row, risky
for _, x in ipairs(view.rows) do
  if x.status == "lost" then lost_row = x end
  if x.status == "enroute" and x.risk_pct then risky = x end
end
t.check(lost_row ~= nil and lost_row.risk_text == "12 %" and lost_row.status_text == "LOST", "lost row with risk column")
local detail = cv.riskDetail(lost_row, T, cfg)
t.check(detail ~= nil and #detail.lines == 1 and detail.lines[1].text == "Floran", "lost convoy detail: the reason only")
risky = risky or { short_id = "#1", risk_pct = 12, risk_sources = { { s = "war", f = "floran", p = 12 } },
  status = "enroute", magnitude = 0.12, category_text = "Ore", depart_day = 101 }
detail = cv.riskDetail(risky, T, cfg)
t.check(#detail.lines == 3 and detail.lines[2].pct_text:sub(1, 1) == "-" and detail.lines[3].pct_text:sub(1, 1) == "+",
  "en route detail predicts both outcomes")
t.check(cv.riskDetail({ short_id = "#1" }, T, cfg) == nil, "no risk = no detail")

-- 18. i18n: nove kluce vo vsetkych baliki
for _, lang in ipairs({ "en", "sk", "cs" }) do
  local pack = SB2_TEST_CONFIGS["/configs/lang/" .. lang .. ".config"].strings
  for _, k in ipairs({ "gang", "war", "blockade", "base" }) do
    t.check(pack["risk.src." .. k] ~= nil and pack["risk.by." .. k] ~= nil, lang .. ": risk labels " .. k)
  end
end

t.finish()
