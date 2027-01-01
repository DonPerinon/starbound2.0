-- mod/tests/sb2_contract_test.lua – zmluvy na dodavky (docs/delivery-contracts.md 15.1)
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local storage = require("sb2_storage")
local ed = require("sb2_economy_day")
local ccfg_m = require("sb2_contract_config")
local cstate = require("sb2_contract_state")
local board = require("sb2_contract_board")
local claims = require("sb2_contract_claims")
local view = require("sb2_contract_view")
local host_mod = require("sb2_contract_host")
local client_mod = require("sb2_contract_client")
local market = require("sb2_market_state")
local supply = require("sb2_supply")
local fstate = require("sb2_faction_state")
local util = require("sb2_util")
local mirror = require("sb2_mirror")
local elog_m = require("sb2_event_log")
local hook = require("sb2_merchant_hook")
local i18n = require("sb2_i18n")

local logs = {}
local function log(m, level) logs[#logs + 1] = (level or "info") .. ": " .. tostring(m) end
local ctx = ed.buildContext({ log = log })
local cfg = ccfg_m.load()
local price = function() return 10 end

-- 1) config
t.check(ccfg_m.validate(cfg), "config valid")
local function broken(fn, pat, label)
  local c = util.deepCopy(cfg); fn(c)
  t.expectError(function() ccfg_m.validate(c) end, pat, label)
end
broken(function(c) c.templates.shortage_relief.trigger.type = "nope" end, "trigger.type", "unknown trigger rejected")
broken(function(c) c.templates.shortage_relief.reward.premium = -1 end, "reward.premium", "negative premium rejected")
broken(function(c) c.templates.shortage_relief.quantity.min = 900 end, "quantity.min", "min > max rejected")
broken(function(c) c.templates.shortage_relief.categories = nil end, "categories", "missing categories rejected")
broken(function(c) c.templates.war_supply.trigger.min_war_days = nil end, "min_war_days", "war template needs min_war_days")

-- world fixture
local function world(levels)
  local universe = { world_seed = "seed1", known_stations = {}, trade_flows = {}, clock_seconds = 0 }
  local fs = ed.newFactionState(10, ctx)
  local i = 0
  for sid, lv in pairs(levels) do
    i = i + 1
    universe.known_stations[#universe.known_stations + 1] = { station_id = sid, snapshot_day = 9,
      category_snapshot = lv, world_coords = { i * 100, 0, 0 } }
  end
  table.sort(universe.known_stations, function(a, b) return a.station_id < b.station_id end)
  return universe, fs
end
local function env() return { cfg = cfg, tags = ctx.tags, factions = ctx.factions, supply_cfg = ctx.supply_cfg,
  base_price = price, world_seed = "seed1", log = log } end

-- 3) selection
local u, fs = world({ a = { medicine = 0.51 } })
board.day(cstate.new(), env(), u, fs, 10, { post = true })
local st = cstate.new()
board.day(st, env(), u, fs, 10, { post = true })
t.check(cstate.openCount(st) == 0, "availability above threshold: nothing")
u.known_stations[1].category_snapshot.medicine = 0.3
local out = board.day(st, env(), u, fs, 10, { post = true })
t.check(cstate.openCount(st) == 1 and out.events[1].type == "posted" and out.touched.a, "shortage posts a contract")
local c = st.contracts.ct_0001
t.check(c.category == "medicine" and c.expires_day == 13 and c.quantity >= 20 and c.quantity <= 400 and c.quantity % 10 == 0,
  "quantity and duration from the template")
local st_b = cstate.new()
board.day(st_b, env(), u, fs, 10, { post = true })
t.check(st_b.contracts.ct_0001.item == c.item and st_b.contracts.ct_0001.quantity == c.quantity, "deterministic selection")
board.day(st, env(), u, fs, 10, { post = true })
t.check(cstate.openCount(st) == 1, "one contract per station and category")
u.known_stations[1].snapshot_day = nil
local st_n = cstate.new()
board.day(st_n, env(), u, fs, 10, { post = true })
t.check(cstate.openCount(st_n) == 0, "station without delivery (no_state) gets no contract")
local many = {}
for i = 1, 10 do many["s" .. (10 + i)] = { food = 0.1, medicine = 0.1, fuel = 0.1 } end
local u2, fs2 = world(many)
local st2 = cstate.new()
board.day(st2, env(), u2, fs2, 10, { post = true })
t.check(cstate.openCount(st2) == cfg.limits.max_open_total, "global cap 12")
t.check(cstate.openCount(st2, "s11") <= 2, "station cap 2")
local u3, fs3 = world({ a = { food = 1.0, medicine = 1.0 } })
fstate.addEvent(fs3, { type = "blockade", faction = "apex", target_station = "a", started_day = 9, expires_day = 12 })
local st3 = cstate.new()
board.day(st3, env(), u3, fs3, 9, { post = true })
t.check(cstate.openCount(st3) == 0, "blockade younger than min_event_days")
board.day(st3, env(), u3, fs3, 10, { post = true })
t.check(cstate.openCount(st3) == 2 and st3.contracts.ct_0001.template == "blockade_relief"
  and st3.contracts.ct_0001.expires_day == 12, "blockade_relief ends with the blockade")

-- 4) reward
local ref = 10 * supply.priceFactor(0.3, ctx.supply_cfg)
t.check(c.unit_reward == math.ceil(math.min(ref * 1.4, 25)), "reward = ceil(min(base x price factor x 1.4, base x 2.5))")
u.known_stations[1].category_snapshot.medicine = 0.1
board.day(st, env(), u, fs, 11, { post = false })
t.check(c.unit_reward == math.ceil(math.min(ref * 1.4, 25)), "reward frozen")
local st_z, ez = cstate.new(), env()
ez.base_price = function() return 0 end
u.known_stations[1].snapshot_day = 9
board.day(st_z, ez, u, fs, 10, { post = true })
t.check(cstate.openCount(st_z) == 0, "price 0 items are never posted")

-- 5) + 6) claims, dedupe
local function claim(state, id, count, uuid, now, sid)
  return claims.claim(state, cfg, { v = 1, contract_id = "ct_0001", station_id = sid or "a", count = count,
    claim_id = id, player = { name = uuid or "Gamma", uuid = uuid or "u1" } }, now or 0)
end
local function deliver(state, id, count, day)
  return claims.deliver(state, cfg, { v = 1, claim_id = id, report_id = "u1:" .. id, contract_id = "ct_0001",
    count = count, unit_reward = c.unit_reward, player = { name = "Gamma", uuid = "u1" } }, day or 11)
end
local q = c.quantity
t.check(claim(st, "k1", q - 5).granted == q - 5, "claim granted")
t.check(claim(st, "k1", q - 5).granted == q - 5, "repeated claim is the same reservation")
t.check(claim(st, "k2", 50, "u2").granted == 5, "second claim gets the rest")
t.check(claim(st, "k3", 1, "u3").reason == "nothing_left", "nothing left")
t.check(claim(st, "k4", 1, "u3", 0, "zzz").reason == "wrong_station", "wrong station")
claims.release(st, { v = 1, claim_id = "k2" })
t.check(cstate.reserved(st, "ct_0001") == q - 5, "release frees the reservation")
claims.expire(st, 1000)
t.check(cstate.reserved(st, "ct_0001") == 0, "claims expire")
local r1, info = deliver(st, "k1", q - 5)
t.check(r1.result == "accepted" and r1.payout == (q - 5) * c.unit_reward and r1.remaining == 5,
  "late delivery (expired claim) still accepted and paid")
t.check(info.price_event.magnitude < 0 and info.price_event.magnitude >= -0.25 and info.price_event.items[1] == c.item,
  "price event negative, capped, one item")
local r2 = deliver(st, "k1", q - 5)
t.check(r2.result == "duplicate" and r2.payout == r1.payout, "duplicate returns the same payout")
local backend = storage.newMemoryBackend()
backend.save(cstate.KEY, st)
local reloaded = backend.load(cstate.KEY)
t.check(deliver(reloaded, "k1", q - 5).result == "duplicate", "dedupe ring survives reload")
local r3, info3 = deliver(st, "k5", 20)
t.check(r3.result == "accepted" and c.status == "completed" and c.overfill == 15 and info3.completed, "overfill paid and completes")
local r4 = deliver(st, "k6", 3)
t.check(r4.result == "accepted" and r4.payout == 3 * c.unit_reward, "delivery after close still paid")
t.check(claim(st, "k7", 1).reason == "closed", "claim on a closed contract refused")

-- 7) price event through the normal delivery path
local ms = market.new("a", {}, 11)
local params = { category = c.category, daily_turnover_baseline = 100, decay_factor = 0.85, jitter_amplitude = 0,
  elasticity = 1 }
local tags = require("sb2_economy_tags")
params = tags.getItemParams(c.item, c.category, ctx.tags, ctx.ecfg)
market.ensureItem(ms, c.item, 100, params)
market.ensureItem(ms, "otherthing", 100, params)
market.recomputeAll(ms, ctx.ecfg)
local p_item, p_other = ms.items[c.item].last_final_price, ms.items.otherthing.last_final_price
ed.stationStepWorld(ms, { station_id = "a", hook_events = { info.price_event }, world_seed = "seed1",
  contracts_open = { { id = "ct_0001", item = c.item, expires_day = 20, hide = true } } }, 11, ctx)
t.check(ms.items[c.item].last_final_price < p_item, "supply lowers the price of that item")
t.check(ms.items.otherthing.last_final_price == p_other, "other items unchanged")
t.check(market.validate(ms) ~= false and market.hiddenItems(ms, 11)[c.item] == true
  and market.hiddenItems(ms, 20)[c.item] == nil, "contract_watch hides the item until expiry")

-- merchant hides the item
local mcfg = require("sb2_config").load(hook.CONFIG_PATH)
local trading = { items = { { item = c.item }, { item = "torch" } } }
local dec, stats = hook.decorate(trading, { items = {} }, { cfg = mcfg, unit_price = price, hidden = { [c.item] = true } })
t.check(#dec.items == 1 and dec.items[1].item == "torch" and stats.hidden == 1 and #trading.items == 2, "merchant hides contracted item")
local only = { items = { { item = c.item } } }
t.check(#hook.decorate(only, { items = {} }, { cfg = mcfg, unit_price = price, hidden = { [c.item] = true } }).items == 1,
  "never leaves an empty offer")

-- 8) convoy
local u4, fs4 = world({ a = { medicine = 0.2 } })
local st4 = cstate.new()
board.day(st4, env(), u4, fs4, 10, { post = true })
local c4 = st4.contracts.ct_0001
u4.trade_flows = { { id = "convoy_1", dest_station = "a", source_station = "b", arrive_day = 11, items = { [c4.item] = 15 } } }
claims.claim(st4, cfg, { v = 1, contract_id = c4.id, station_id = "a", count = 10, claim_id = "z",
  player = { name = "G", uuid = "u" } }, 0)
local o4 = board.day(st4, env(), u4, fs4, 11, { post = false })
t.check(c4.remaining == c4.quantity - 15 and o4.events[1].type == "reduced", "convoy arrival shrinks the contract")
board.day(st4, env(), u4, fs4, 11, { post = false })
t.check(c4.remaining == c4.quantity - 15, "a convoy counts once")
u4.trade_flows[2] = { id = "convoy_2", dest_station = "a", source_station = "b", arrive_day = 12, items = { [c4.item] = 100000 } }
board.day(st4, env(), u4, fs4, 12, { post = false })
t.check(c4.remaining == 10, "reserved units are never taken")
claims.expire(st4, 10000)
u4.trade_flows[3] = { id = "convoy_3", dest_station = "a", source_station = "b", arrive_day = 12, items = { [c4.item] = 100 } }
board.day(st4, env(), u4, fs4, 12, { post = false })
t.check(c4.status == "filled_by_convoy", "filled by convoy")

-- host: 9) influence, 10) catch-up, 11) fail-closed, 12) log, 13) mirror
local function newLog()
  local l = elog_m.new({ backend = storage.newMemoryBackend(), types = elog_m.loadTypes(), cfg = elog_m.loadConfig(),
    limits = elog_m.loadConfig().own, mode = "own", log = log, strict = true })
  l:open("uid00001")
  return l
end
local function newHost(inner, elog)
  local now = 0
  return host_mod.new({ inner = inner, cfg = cfg, tags = ctx.tags, factions = ctx.factions, supply_cfg = ctx.supply_cfg,
    base_price = price, clock = function() return now end, day_seconds = 1800, log = log,
    get_log = function() return elog end })
end
local inner = storage.newMemoryBackend()
local elog = newLog()
local h = newHost(inner, elog)
t.check(h:init(), "host init")
local u5, fs5 = world({ a = { medicine = 0.2 } })
fs5.influence.a = { human = 0.8 }
h:afterFaction(10, u5, fs5, nil, { last = false })
t.check(cstate.openCount(h.state) == 0, "catch-up: no new contracts before the last day")
h:afterFaction(10, u5, fs5, nil, { last = true })
t.check(cstate.openCount(h.state) == 1 and u5.known_stations[1].contract_rev == 1, "posted, station marked for delivery")
local hc = h.state.contracts.ct_0001
t.check(#h:watchFor("a") == 1 and h:watchFor("a")[1].item == hc.item, "watch list for the station")
t.check(h:claim({ v = 1, contract_id = hc.id, station_id = "a", count = 10000, claim_id = "h1",
  player = { name = "Gamma", uuid = "u1" } }).ok, "host claim")
local dargs = { v = 1, claim_id = "h1", report_id = "u1:h1", contract_id = hc.id, count = 1, unit_reward = 1,
  player = { name = "Gamma", uuid = "u1" } }
local dr, effect = h:deliver(u5, dargs, 10)
t.check(dr.ok and dr.payout == math.min(hc.quantity, 1000) * hc.unit_reward and effect.station_id == "a",
  "host deliver pays the reserved amount")
h:claim({ v = 1, contract_id = hc.id, station_id = "a", count = 10000, claim_id = "h2", player = { name = "Gamma", uuid = "u1" } })
if hc.status == "open" then
  h:deliver(u5, { v = 1, claim_id = "h2", contract_id = hc.id, count = 1, unit_reward = 1, player = dargs.player }, 10)
end
t.check(hc.status == "completed" and #h.state.pending_external == 1, "completed: one influence report")
local ext = h:beforeFaction(11, u5, fs5)
t.check(ext.reports[1].id == "contract:" .. hc.id and math.abs(ext.reports[1].influence_deltas[1].delta - 0.02) < 1e-9, "external report")
local rules = require("sb2_faction_rules")
local before = fs5.influence.a.human
rules.applyExternal(fs5, ext, ctx.factions, 11)
local after = fs5.influence.a.human
rules.applyExternal(fs5, ext, ctx.factions, 11)
t.check(after >= before and fs5.influence.a.human == after, "influence applied once")
h:afterFaction(11, u5, fs5, nil, { last = false })
t.check(#h.state.pending_external == 0, "pending report cleared after FIS")
local types = {}
for _, rec in ipairs(elog:query({ limit = 100 })) do types[rec.t] = (types[rec.t] or 0) + 1 end
t.check(types["contract.posted"] == 1 and types["contract.delivered"] == 1 and types["contract.completed"] == 1,
  "event log: posted, delivered once per player and day, completed")
local ents = h:mirrorEntries(u5, 11)
local m = ents["k/" .. hc.id]
t.check(m ~= nil and storage.estimateJsonSize(m) < 200 and m.s == "completed", "mirror entry k/<id> under 200 B")
local col = mirror.collect(u5, fs5, nil, ents)
t.check(col["k/" .. hc.id] ~= nil, "mirror.collect carries contract entries")
h:afterFaction(30, u5, fs5, nil, { last = false })
h:save(30)
t.check(h.state.contracts[hc.id] == nil and h:mirrorEntries(u5, 30)["k/" .. hc.id] == nil, "removed after retention")

-- list / view
local h6 = newHost(storage.newMemoryBackend(), nil)
h6:init()
local u6, fs6 = world({ a = { medicine = 1.0 } })
t.check(h6:postTest(u6, fs6, "nowhere", 10).reason == "unknown_station", "test contract needs a registered station")
t.check(h6:postTest(u6, fs6, "a", 10).ok and h6:postTest(u6, fs6, "a", 10).ok, "admin test contracts")
t.check(h6:postTest(u6, fs6, "a", 10).reason == "limit", "test contracts keep the station cap")
u6.clock_seconds = 10 * 1800
local list = h6:listReply(u6, 10).contracts
t.check(#list == 2 and list[1].seconds_left == 3 * 1800 and list[1].why.key == "contract.why.test", "list reply")
local hh, mm = view.playTime(5400)
t.check(hh == 1 and mm == 30, "play time")
local pred = view.predict(list[1], list[1].quantity)
t.check(pred.price_pct < 0 and pred.days == 3, "effect prediction")

-- 11) fail-closed
local bad = storage.newMemoryBackend()
bad.save(cstate.KEY, { schema_version = 99 })
local hb = newHost(bad, nil)
t.check(hb:init() == false and hb:listReply(u6, 1).ok == false and hb:save(1) == false
  and bad.load(cstate.KEY).schema_version == 99, "unknown schema: disabled, not overwritten")
local universe = require("sb2_trade_flow").newUniverse("seed9", 5)
local fsx = ed.newFactionState(5, ctx)
local broken_ctx = ed.buildContext({ log = log, contracts = {
  beforeFaction = function() error("boom") end, afterFaction = function() error("boom") end,
  watchFor = function() error("boom") end } })
local res = ed.universeDay(universe, fsx, 6, broken_ctx)
t.check(res.ran == 1 and universe.economy_last_day == 6, "exception in contracts does not stop the economy")

-- client: claim -> consume -> deliver -> pay exactly once
local props, items, money, sent = {}, { bandage = 50 }, 0, {}
local reply_ok = true
local function promise(v) return { finished = function() return true end, succeeded = function() return true end, result = function() return v end } end
local player = {
  getProperty = function(k) return util.deepCopy(props[k]) end,
  setProperty = function(k, v) props[k] = util.deepCopy(v) end,
  -- stacky maju parameters (ako jedlo s timeToRot): exactMatch s holym descriptorom nenajde nic
  consumeItem = function(d, _, exact)
    if exact or (items[d.name] or 0) < d.count then return nil end
    items[d.name] = items[d.name] - d.count
    return { name = d.name, count = d.count, parameters = { timeToRot = 100 } }
  end,
  giveItem = function(d) money = money + d.count end,
}
local function send(name, args)
  sent[#sent + 1] = name
  if name:find("contractClaim") then return promise({ ok = true, granted = args.count, unit_reward = 7 }) end
  if name:find("contractDeliver") then
    if reply_ok then return promise({ ok = true, result = "accepted", payout = 70 }) end
    return promise({ ok = false, error = "contract.error.disabled" })
  end
  return promise({ ok = true })
end
local seq = 0
local cl = client_mod.new({ player = player, send = send, cfg = cfg, log = log, make_id = function() seq = seq + 1; return "id" .. seq end })
reply_ok = false
t.check(cl:handIn({ id = "ct_1", item = "bandage" }, "a", 10, { name = "G", uuid = "u" }), "hand-in started")
t.check(cl:step(1).type == "consumed" and items.bandage == 40 and #props[client_mod.PROPERTY].outbox == 1, "consumed, in outbox")
cl:step(1)
t.check(cl:step(1).type == "retry" and money == 0, "unconfirmed delivery is kept")
reply_ok = true
local cl2 = client_mod.new({ player = player, send = send, cfg = cfg, log = log, make_id = function() return "x" end })
cl2:step(1)
t.check(cl2:step(1).type == "paid" and money == 70, "after restart delivered and paid")
for _ = 1, 20 do cl:step(100); cl2:step(100) end
t.check(money == 70 and #props[client_mod.PROPERTY].outbox == 0, "paid exactly once")
items.bandage = 0
cl:handIn({ id = "ct_1", item = "bandage" }, "a", 10, { name = "G", uuid = "u" })
t.check(cl:step(1).reason == "no_items" and #props[client_mod.PROPERTY].outbox == 0 and sent[#sent]:find("contractRelease") ~= nil,
  "failed consume releases the claim")

-- F42: s player.saveToDisk sa dorucenie posle az po zapise suboru hraca, po vyplate sa zapise znova
do
  local saves, delivers = 0, 0
  items.bandage, money = 50, 0
  player.saveToDisk = function() saves = saves + 1; return true end
  local base_send = send
  local function counting(name, args)
    if name:find("contractDeliver") then delivers = delivers + 1 end
    return base_send(name, args)
  end
  local c3 = client_mod.new({ player = player, send = counting, cfg = cfg, log = log, make_id = function() return "f42" end })
  local other = client_mod.new({ player = player, send = counting, cfg = cfg, log = log, make_id = function() return "f42b" end })
  c3:handIn({ id = "ct_1", item = "bandage" }, "a", 10, { name = "G", uuid = "u" })
  t.check(c3:step(0.1).type == "consumed" and saves == 1 and props[client_mod.PROPERTY].outbox[1].save_wait == true,
    "F42: consume is followed by a forced save")
  c3:step(1); other:step(1); other:step(1)
  t.check(delivers == 0, "F42: no delivery before the save settles (both contexts)")
  c3:step(1)
  t.check(delivers == 0, "F42: still waiting at 2.1 s")
  c3:step(1); c3:step(1)
  t.check(delivers == 1 and money == 70 and saves == 2 and #props[client_mod.PROPERTY].outbox == 0,
    "F42: delivered after the settle, payout saved")
  player.saveToDisk = nil
end

-- dedupe prezije pretocenie globalneho kruhu; zoznam zmluvy je ohraniceny
do
  local small = util.deepCopy(cfg)
  small.limits.delivered_ring, small.limits.delivered_per_contract = 2, 6
  local ur, fsr = world({ a = { medicine = 0.2 } })
  local sr = cstate.new()
  board.day(sr, env(), ur, fsr, 10, { post = true })
  local cr = sr.contracts.ct_0001
  local function args(id)
    return { v = 1, claim_id = id, contract_id = cr.id, station_id = "a", count = 1, unit_reward = cr.unit_reward,
      player = { name = "G", uuid = "u" } }
  end
  for i = 1, 5 do
    claims.claim(sr, small, args("w" .. i), 0)
    claims.deliver(sr, small, args("w" .. i), 10)
  end
  local remaining, paid = cr.remaining, sr.stats.paid_total
  local late = claims.deliver(sr, small, args("w1"), 10)
  t.check(late.result == "duplicate" and late.payout == cr.unit_reward and cr.remaining == remaining
    and sr.stats.paid_total == paid, "retry after the ring wrapped is not booked again")
  t.check(claims.claim(sr, small, args("w1"), 0).reason == "closed", "delivered claim id cannot be reused")
  t.check(claims.claim(sr, small, args("w6"), 0).ok, "last delivered slot")
  t.check(claims.claim(sr, small, args("w7"), 0).reason == "nothing_left", "no claim without a delivered slot")
  t.check(cstate.validate(sr), "state with delivered map is valid")
end

-- ciselne poradie id (stare 4-miestne aj dlhsie)
do
  local so = cstate.new()
  so.contracts = { ct_10000 = {}, ct_9999 = {}, ct_0002 = {} }
  local o = cstate.ids(so)
  t.check(o[1] == "ct_0002" and o[2] == "ct_9999" and o[3] == "ct_10000", "contract ids sort numerically")
end

-- 14) i18n
for _, lang in ipairs({ "en", "sk", "cs" }) do
  i18n.reset(); i18n.load(lang)
  t.check(i18n.t("tabs.contracts") ~= "tabs.contracts" and i18n.t("contract.why.blockade", "Apex", 3) ~= "contract.why.blockade",
    lang .. " contract keys")
end

-- integration: universe host messages + real station agent delivery path
do
  local uh = require("sb2_universe_host")
  local proto = require("sb2_host_protocol")
  local agent = require("sb2_station_agent")
  local U = proto.UMSG
  local inner = storage.newModStorageBackend({ api = (function()
    local files = {}
    return { get = function(k) return util.deepCopy(files[k]) end, set = function(k, v) files[k] = util.deepCopy(v) end,
      keys = function() local o = {}; for k in pairs(files) do o[#o + 1] = k end; return o end, flush = function() end }
  end)(), marker = { get = function() return nil end, set = function() end }, log = log })
  local hcfg = proto.loadConfig()
  local wall = 1000
  local host = uh.new({ inner = inner, backend = storage.newUniverseBackend(inner), ctx = ed.buildContext({ log = log }),
    cfg = hcfg, log = log, make_seed = function() return "seed" end, make_uid = function() return "uid00001" end,
    clock = function() return wall end, is_admin_uuid = function(u) return type(u) == "table" and u[1] == "admin" end,
    make_contracts = function(get_log)
      return host_mod.new({ inner = inner, cfg = cfg, tags = ctx.tags, factions = ctx.factions, supply_cfg = ctx.supply_cfg,
        base_price = price, clock = function() return wall end, day_seconds = 1800, log = log, get_log = get_log })
    end })
  t.check(host:init(), "universe host with contracts")
  t.check(host:handleMessage(U.register, { station_id = "st1" }).ok, "station registered")
  local world_backend = storage.newMemoryBackend()
  local aenv = { station_id = "st1", backend = world_backend, ctx = ed.buildContext({ log = log }), hcfg = hcfg, log = log,
    base_price = price }
  local function relay()
    local hello = agent.handleHello(aenv, { protocol = hcfg.protocol_version, uid = "uid00001", day = host.core:day() })
    local r = host:handleMessage(U.relayHello, { reply = hello })
    if not r.deliver then return false end
    local reply = agent.handleDeliver(aenv, r.args)
    local c = host:handleMessage(U.relayCommit, { station_id = "st1", delivery_id = r.args.delivery.delivery_id, reply = reply })
    t.check(c.ok, "relay commit")
    return reply
  end
  relay()
  t.check(relay() == false, "nothing to deliver")
  t.check(host:handleMessage(U.contractPost, { station_id = "st1", uuids = { "x" } }).reason == "not_admin", "post is admin only")
  local posted = host:handleMessage(U.contractPost, { station_id = "st1", uuids = { "admin" } })
  t.check(posted.ok, "admin post through message")
  local reply = relay()
  t.check(reply and reply.result.watch_changed == true, "posting triggers a delivery with contract_watch")
  t.check(relay() == false, "watch acknowledged, no repeated delivery")
  local list = host:handleMessage(U.contracts, {})
  t.check(list.ok and #list.contracts == 1, "list through message")
  local c1 = list.contracts[1]
  local cl1 = host:handleMessage(U.contractClaim, { v = 1, contract_id = c1.id, station_id = "st1", count = 10, claim_id = "m1",
    player = { name = "G", uuid = "u" } })
  t.check(cl1.ok and cl1.granted == 10, "claim through message")
  local d1 = host:handleMessage(U.contractDeliver, { v = 1, claim_id = "m1", report_id = "u:m1", contract_id = c1.id, count = 10,
    unit_reward = cl1.unit_reward, player = { name = "G", uuid = "u" } })
  t.check(d1.ok and d1.payout == 10 * cl1.unit_reward, "deliver through message")
  local dreply = relay()
  t.check(dreply and dreply.result.delivered_events == 1, "price event reaches the station market")
  -- rev > ack a zmluvy nedostupne: prave jedno dorucenie, potom ticho (relay aj poll cesta)
  local function rec() return host.core.universe.known_stations[1] end
  local function pollDeliveries()
    local n = 0
    for _ = 1, hcfg.hello_interval_seconds * 2 + 2 do
      local req = host.core:poll(1, "w1")
      if req ~= nil then
        if req.kind == "deliver" then n = n + 1 end
        local answer = req.kind == "deliver" and agent.handleDeliver(aenv, req.args) or agent.handleHello(aenv, req.args)
        host.core:onResponse(req.id, true, answer)
      end
    end
    return n
  end
  local contracts = host.core.ctx.contracts
  for _, mode in ipairs({ "disabled", "off" }) do
    if mode == "disabled" then contracts.disabled = "test" else host.core.ctx.contracts = nil end
    rec().contract_rev = rec().contract_rev + 1
    t.check(relay() ~= false and rec().contract_ack == rec().contract_rev, mode .. ": relay delivery acknowledges the revision")
    t.check(relay() == false and relay() == false, mode .. ": no repeated relay delivery")
    rec().contract_rev = rec().contract_rev + 1
    t.check(pollDeliveries() == 1, mode .. ": poll path delivers once")
    contracts.disabled, host.core.ctx.contracts = nil, contracts
  end

  local key = storage.marketKey("st1", "uid00001")
  local mstate = world_backend.load(key)
  t.check(mstate.items[c1.item].regional_modifiers_cached.contract_supply < 0, "contract_supply modifier applied")
  t.check(inner.load("sb2_contract_state").contracts[c1.id].price_effect.delivered_total == 10, "contract state persisted")
end

-- 14) F15 button in the merchant window: interact data key only with open contracts
do
  local glue = require("sb2_merchant_glue")
  local state = market.new("world_a", {}, 11)
  market.ensureItem(state, c.item, 100, params)
  market.recomputeAll(state, ctx.ecfg)
  local props = { sb2_uid = "u1" }
  local proto = require("sb2_host_protocol")
  local hcfg = proto.loadConfig()
  props[hcfg.agent_uid_property] = "uid00001"
  local key = storage.marketKey(require("sb2_station").resolveStationId(nil, "world_a"), "uid00001")
  state.station_id = require("sb2_station").resolveStationId(nil, "world_a")
  props[key] = state
  local clock = 0
  local function provider(lang)
    return glue.new({ cfg = mcfg, hcfg = hcfg, now = function() clock = clock + 1000; return clock end,
      get_property = function(k) return props[k] end, world_id = function() return "world_a" end, unit_price = price, log = log,
      request_language = function() return lang and { finished = function() return true end,
        succeeded = function() return true end, result = function() return lang end } or nil end })
  end
  local function open(p)
    p:decorate(trading, "npc", "merchant", 5)  -- first open only asks for the language
    return p:decorate(trading, "npc", "merchant", 5)
  end
  state.contract_watch = {}
  t.check(open(provider("en")).scriptPaneButton == nil, "no contracts: no button")
  state.contract_watch = { { id = "ct_0001", item = c.item, expires_day = 20, hide = false },
    { id = "ct_0002", item = "torch", expires_day = 14, hide = false },
    { id = "ct_0003", item = "torch", expires_day = 11, hide = false } }
  local b = open(provider("en")).scriptPaneButton
  t.check(b ~= nil and b.count == 2 and b.caption == "Contracts" and b.pane == hook.CONTRACTS_PANE, "button counts open contracts")
  t.check(open(provider("sk")).scriptPaneButton.caption == "Zákazky", "caption sk")
  t.check(open(provider("cs")).scriptPaneButton.caption == "Zakázky", "caption cs")
  t.check(trading.scriptPaneButton == nil, "merchant config itself is not modified")
  t.check(hook.withContractButton({ scriptPaneButton = b }, 0, "x").scriptPaneButton == nil, "stale own button removed")
  local foreign = { scriptPaneButton = { caption = "Other", pane = "/x.config" } }
  t.check(hook.withContractButton(foreign, 2, "x") == foreign, "another mod's button is kept")
  local reply = provider("en"):stationReply()
  t.check(reply.ok and reply.station_id == state.station_id, "merchant tells the pane its station")
end

t.finish()
