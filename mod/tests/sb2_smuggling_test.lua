-- mod/tests/sb2_smuggling_test.lua - colnica, faza A (docs/smuggling.md 20.1): config, kontraband, riziko,
-- uplatok, notorieta, host (prichod, volby, utek, stav), klient (sken, vykonanie, okno), svet (zakaz, colnici),
-- universe host dispatch, pane glue a texty vo vsetkych jazykoch.
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local util = require("sb2_util")
local storage = require("sb2_storage")
local ed = require("sb2_economy_day")
local contraband = require("sb2_contraband")
local rules = require("sb2_customs_rules")
local view = require("sb2_customs_view")
local scan_m = require("sb2_customs_scan")
local client_m = require("sb2_customs_client")
local world_m = require("sb2_customs_world")
local host_m = require("sb2_smuggling_host")
local rep_m = require("sb2_rep_host")
local rcfg_m = require("sb2_rep_config")
local fstate = require("sb2_faction_state")
local elog_m = require("sb2_event_log")
local proto = require("sb2_host_protocol")
local i18n = require("sb2_i18n")

local logs = {}
local function log(m, level) logs[#logs + 1] = (level or "info") .. ": " .. tostring(m) end
local ctx = ed.buildContext({ log = log })
local ccfg, scfg = contraband.load()

-- 1) config
t.check(contraband.validate(ccfg) and contraband.validateSmuggling(scfg), "configs valid")
local function broken(base, check, fn, pat, label)
  local c = util.deepCopy(base); fn(c)
  t.expectError(function() check(c) end, pat, label)
end
broken(ccfg, contraband.validate, function(c) c.default_rules[1] = "@nothing" end, "default_rules", "unknown list rejected")
broken(ccfg, contraband.validate, function(c) c.dynamic.war_regime.categories = { "junk" } end, "war_regime", "unknown category rejected")
broken(ccfg, contraband.validate, function(c) c.dynamic.war_regime.exempt_min_tier = "friend" end, "exempt_min_tier", "unknown tier rejected")
broken(scfg, contraband.validateSmuggling, function(c) c.customs.p_max = 1.5 end, "p_max", "p_max over 1 rejected")
broken(scfg, contraband.validateSmuggling, function(c) c.customs.tier_mod.friend = 0 end, "tier_mod.friend", "unknown tier_mod rejected")

-- 2) listFor / match
local function ids(list) local o = {}; for i = 1, #list do o[#o + 1] = list[i].id end; return table.concat(o, ",") end
t.check(ids(contraband.listFor(ccfg, "apex", {})) == "narcotics,fu_contraband,black_tech,apex_forbidden", "apex rules")
t.check(ids(contraband.listFor(ccfg, "floran", {})) == "narcotics,fu_contraband", "floran default rules")
t.check(ids(contraband.listFor(ccfg, "floran", { war = "apex", tier = "neutral" })) == "narcotics,fu_contraband,war_regime", "war regime")
t.check(ids(contraband.listFor(ccfg, "floran", { war = "apex", tier = "trusted" })) == "narcotics,fu_contraband", "permit from trusted")
local lawless = util.deepCopy(ccfg); lawless.factions.floran = { lawless = true }
t.check(#contraband.listFor(lawless, "floran", {}) == 0 and #contraband.listFor(ccfg, nil, {}) == 0, "lawless / no owner: nothing")
local war_rules = contraband.listFor(ccfg, "floran", { war = "apex", tier = "neutral" })
t.check(contraband.match(war_rules, { k = "item", name = "thesauce" }).id == "narcotics", "match by name")
t.check(contraband.match(war_rules, { k = "item", name = "x", tags = { "weapon" } }).id == "war_regime", "match by tag")
t.check(contraband.match(war_rules, { k = "item", name = "x", cat = "fuel" }).id == "war_regime", "match by category")
t.check(contraband.match(war_rules, { k = "item", name = "bossgun", tags = { "weapon" }, rarity = "legendary" }) == nil, "war regime skips legendary weapons")
t.check(contraband.match(war_rules, { k = "item", name = "bossgun", tags = { "weapon" }, rarity = "Essential" }) == nil, "war regime skips essential weapons (case-insensitive)")
t.check(contraband.match(war_rules, { k = "item", name = "rifle", tags = { "weapon" }, rarity = "rare" }).id == "war_regime", "war regime still takes rare weapons")
t.check(contraband.match(war_rules, { k = "cur", name = "fucontrabandgoods" }).id == "fu_contraband", "match currency")
t.check(contraband.match(war_rules, { k = "item", name = "dirt" }) == nil, "legal item")
local tags_cfg = require("sb2_config").load("/configs/sb2_economy_tags.config")
local cand = contraband.candidates(ccfg, tags_cfg)
local fuel_item = nil
for name, cat in pairs(cand.items) do if cat == "fuel" then fuel_item = fuel_item or name end end
t.check(cand.items.thesauce == false and fuel_item ~= nil and cand.tags[1] == "weapon"
  and cand.currencies[1] == "fucontrabandgoods", "candidates cover lists, categories, tags, currencies")

-- 3) risk, bribe, fine
local p, lines = rules.inspectRisk(scfg, { faction = "floran", tier = "suspect", war = "apex", corruption = 0.4, notoriety = 1 })
t.approx(p, 0.34, 1e-9, "risk example 4.3")
t.check(#lines == 4, "base + tier + war + corruption lines")
t.approx(rules.inspectRisk(scfg, { tier = "nemesis" }), 1, 1e-9, "nemesis is always inspected")
t.approx(rules.inspectRisk(scfg, { tier = "ally", base = 0.01 }), 0.02, 1e-9, "p_min clamp")
t.approx(rules.inspectRisk(scfg, { tier = "hostile", war = "x", notoriety = 4, marked = true, base = 0.3 }), 0.9, 1e-9, "p_max clamp")
t.approx(rules.inspectRisk(scfg, { forced = true }), 1, 1e-9, "admin force")
local bp = rules.bribeChance(scfg, { tier = "suspect", corruption = 0.4, notoriety = 1, value = 1700 })
t.approx(bp, 0.55, 1e-9, "bribe example 4.5")
t.approx(rules.bribeChance(scfg, { tier = "neutral", value = 15000 }), 0.45, 1e-9, "large cargo malus")
t.check(rules.bribeChance(scfg, { tier = "nemesis" }) == nil, "nemesis takes no bribe")
t.check(rules.value({ { count = 3, unit = 500 }, { count = 2, unit = 100 } }) == 1700, "value")
t.check(rules.fine(scfg, { { count = 1, unit = 1000 }, { count = 1, unit = 1000, regime = true } }) == 750, "fine 50 % + 25 %")
t.check(rules.fine(scfg, { { count = 1, unit = 10 } }) == 100, "fine minimum")
t.check(rules.bribeCost(scfg, 1700) == 680 and rules.bribeCost(scfg, 10) == 150, "bribe cost")
t.check(rules.roll(1, "u", "s") == rules.roll(1, "u", "s"), "roll deterministic")
local below = 0
for i = 1, 2000 do if rules.roll(i, "uid", "customs", "uuid", "station") < 0.3 then below = below + 1 end end
t.check(below > 500 and below < 700, "consecutive arrivals roll independently (" .. below .. "/2000 below 0.3)")

-- 4) notoriety
local rec = { n = 0, d = 10, by = {} }
rules.addNotoriety(scfg, rec, 10, 20, "floran")
rules.addNotoriety(scfg, rec, 10, 58, "apex")
t.check(rec.n == 78 and rec.l == 4 and rec.by.apex == 58, "wanted at 75+")
t.check(rules.effective(scfg, rec, 13) == 78 and rules.effective(scfg, rec, 18) == 73, "decay after 3 days")
t.check(rules.level(scfg, 61, 4) == 4 and rules.level(scfg, 59, 4) == 3, "wanted holds down to 60")
t.check(rules.level(scfg, 23, 2) == 2 and rules.level(scfg, 21, 2) == 1, "hysteresis 3")
rules.addNotoriety(scfg, rec, 18, 500)
t.check(rec.n == 100, "capped at max")

-- 5) host
local function universeStub()
  return { universe_id = "uid00001", known_stations = {
    { station_id = "st1", display_name = "Fenrir Hub", world_coords = { 1, 2, 3 } },
    { station_id = "free", world_coords = { 9, 9, 9 } } } }
end
local function factionStub()
  local fs = fstate.new(10, ctx.factions)
  fs.influence.st1 = { floran = 0.8 }
  return fs
end
local function newElog()
  local l = elog_m.new({ backend = storage.newMemoryBackend(), types = elog_m.loadTypes(), cfg = elog_m.loadConfig(),
    limits = elog_m.loadConfig().own, mode = "own", log = log, strict = true })
  l:open("uid00001")
  return l
end
local wall = 1000
local function newHosts(inner, elog)
  local rep = rep_m.new({ inner = inner, cfg = rcfg_m.load(), factions = ctx.factions, tags = ctx.tags, log = log })
  rep:init()
  local h = host_m.new({ inner = inner, ccfg = ccfg, scfg = scfg, factions = ctx.factions, log = log,
    clock = function() return wall end, get_log = function() return elog end, reputation = function() return rep end })
  h:init()
  return h, rep
end
local inner = storage.newMemoryBackend()
local elog = newElog()
local h, rep = newHosts(inner, elog)
local u, fs = universeStub(), factionStub()
local function repValue(uuid) local e = rep.state.players[uuid] and rep.state.players[uuid].r.floran; return e and e.v or 0 end
local drugs = { { k = "item", name = "powderednarcotics", count = 3, unit = 500 }, { k = "item", name = "dirt", count = 1, unit = 1 } }
local n = 0
local function arrive(uuid, station, manifest, seen)
  n = n + 1
  return h:arrival(u, fs, 10, { v = 1, uuid = uuid, name = "Gamma", arrival_id = "a" .. n, station_id = station or "st1",
    manifest = manifest or drugs, seen = seen }), "a" .. n
end
local function resolve(uuid, arrival_id, choice, money)
  return h:resolve(u, fs, 10, { v = 1, uuid = uuid, arrival_id = arrival_id, choice = choice, money = money })
end
t.check(arrive("p0", "nowhere").result == "none" and arrive("p0", "free").result == "none", "unknown / ownerless station: no customs")
h:admin(u, fs, 10, { v = 1, uuid = "p1", force = true })
t.check(arrive("p1", "st1", {}).result == "clean", "forced inspection of a clean player: clean")
local r, id = arrive("p1")
t.check(r.result == "found" and r.faction == "floran" and #r.inspection.rows == 1 and r.inspection.value == 1500, "found: only contraband rows")
t.check(r.inspection.fine_px == 750 and r.inspection.bribe_px == 600, "fine and bribe price offered")
local again = arrive("p1", "st1", {}, id)
t.check(again.result == "found" and again.inspection.arrival_id == id, "reconnect on the same station reopens the same inspection")
local res = resolve("p1", id, "pay", 10000)
t.check(res.ok and res.outcome.confiscate and res.outcome.fine_px == 750, "pay: confiscate + fine")
t.check(repValue("p1") == -15 and h.state.players.p1.n == 5, "pay: reputation -15, notoriety +5")
t.check(resolve("p1", id, "resist", 0).outcome.choice == "pay" and repValue("p1") == -15, "second choice returns the first outcome")
t.check(h:done(u, fs, 10, { v = 1, uuid = "p1", arrival_id = id, unpaid_px = 250 }).debt_points == 10, "debt 250 px = 10 points")
t.check(repValue("p1") == -25 and h:done(u, fs, 10, { v = 1, uuid = "p1", arrival_id = id, unpaid_px = 250 }).duplicate, "debt applied once")
local seized = elog:query({ limit = 20 })
t.check(#seized >= 1, "customs.seized logged")

r, id = arrive("p2")
t.check(resolve("p2", id, "bribe", 100).reason == "no_money", "bribe without money refused, inspection stays open")
res = resolve("p2", id, "bribe", 10000)
t.check(res.ok and res.outcome.pay_px == 600, "bribe paid up front")
if res.outcome.success then
  t.check(not res.outcome.confiscate and repValue("p2") == 0, "bribe success keeps goods")
else
  t.check(res.outcome.confiscate and res.outcome.fine_px == 1125 and repValue("p2") == -25, "bribe failure: confiscation, fine x1.5")
end
local ok_n, fail_n = 0, 0
for i = 1, 12 do
  local rr, aid = arrive("p3")
  local o = resolve("p3", aid, "bribe", 10000).outcome
  if o.success then ok_n = ok_n + 1 else fail_n = fail_n + 1 end
  h:done(u, fs, 10, { v = 1, uuid = "p3", arrival_id = aid, unpaid_px = 0 })
end
t.check(ok_n > 0 and fail_n > 0, "bribe succeeds and fails across arrivals")

r, id = arrive("p4")
res = resolve("p4", id, "resist", 0)
t.check(res.outcome.ban_until == 13 and res.outcome.officers >= 2 and res.outcome.officers <= 3, "resist: ban 3 days, 2-3 officers")
t.check(repValue("p4") == -60 and h.state.players.p4.n == 20, "resist: reputation -60, notoriety +20")
t.check(arrive("p4").ban_until == 13, "ban reported on the next arrival")
h:officerKill(u, fs, 10, { v = 1, uuid = "p4", faction = "floran", officer_id = "x:1" })
h:officerKill(u, fs, 10, { v = 1, uuid = "p4", faction = "floran", officer_id = "x:1" })
t.check(repValue("p4") == -100 and h.state.players.p4.n == 25, "officer kill counted once")

r, id = arrive("p5")
t.check(resolve("p5", id, "flee").outcome.ban_until == 13 and repValue("p5") == -40 and h.state.players.p5.n == 10, "flee: -40, notoriety +10")
r, id = arrive("p6")
r = arrive("p6", "free", drugs, id)
t.check(r.fled ~= nil and r.fled.station_id == "st1" and repValue("p6") == -40, "seen inspection + other station = flight")
arrive("p7")
r = arrive("p7", "free", drugs, nil)
t.check(r.fled == nil and repValue("p7") == 0 and h.state.players.p7.pending == nil, "never seen (lost reply): no penalty")
arrive("p8")
wall = wall + 601
r = arrive("p8", "st1", drugs, nil)
t.check(r.fled == nil and r.result == "found", "expired unseen inspection is replaced")

t.check(h:trade(u, fs, 10, { kind = "sell", report_id = "r1", station_id = "st1", player = { uuid = "p9", name = "Z" },
  rep_lines = { { item = "thesauce", count = 4, total = 2500, tag = "contraband" } } }).px == 2500, "legal contraband sale")
t.check(repValue("p9") == -4 and h.state.players.p9.n == 4, "sale: -2 reputation and +2 notoriety per 1000 px")

r = h:risk(u, fs, 10, { v = 1, uuid = "p1", station_id = "st1" })
t.check(r.ok and #r.stations == 1 and r.force and #r.others > 0 and r.factions.apex ~= nil, "risk query for a station")
t.check(#h:risk(u, fs, 10, { v = 1, uuid = "p1", system = { 1, 2, 3 } }).stations == 1, "risk query for a system")
t.check(h:mirrorEntries(10)["sm/p4"].v == 25, "mirror sm/<uuid>")
t.check(h:save() == true, "state saved")
local h2 = newHosts(inner, elog)
t.check(h2:isEnabled() and h2.state.players.p4.n == 25 and h2.state.force == true, "state survives a restart")

local bad = storage.newMemoryBackend()
bad.save(host_m.KEY, { schema_version = 99 })
local hb = newHosts(bad, elog)
t.check(not hb:isEnabled() and hb:save() == false and bad.load(host_m.KEY).schema_version == 99, "unknown schema: off, not overwritten")
t.check(hb:arrival(u, fs, 10, {}).error == host_m.ERR_UNAVAILABLE, "disabled host answers with an i18n key")

-- 6) scanner and client
local function playerStub(inv, cur)
  local pl = { inv = inv, cur = cur, props = {} }
  pl.hasCountOfItem = function(d) return pl.inv[d.name] or 0 end
  pl.itemsWithTag = function(tag)
    if tag == "weapon" and pl.inv.sword then return { { name = "sword", count = pl.inv.sword } } end
    return {}
  end
  pl.currency = function(name) return pl.cur[name] or 0 end
  pl.consumeItem = function(d)
    if (pl.inv[d.name] or 0) < d.count then return false end
    pl.inv[d.name] = pl.inv[d.name] - d.count
    return true
  end
  pl.consumeCurrency = function(name, k)
    if (pl.cur[name] or 0) < k then return false end
    pl.cur[name] = pl.cur[name] - k
    return true
  end
  pl.getProperty = function(k) return util.deepCopy(pl.props[k]) end
  pl.setProperty = function(k, v) pl.props[k] = util.deepCopy(v) end
  return pl
end
local item_cfgs = { powderednarcotics = { price = 500 }, sword = { price = 2000, itemTags = { "weapon" } }, thesauce = { price = 100 } }
local function itemConfig(name) return item_cfgs[name] end
local pl = playerStub({ powderednarcotics = 3, sword = 1 }, { money = 10000, fucontrabandgoods = 2 })
local scanner = scan_m.new({ player = pl, item_config = itemConfig, candidates = cand,
  currency_prices = ccfg.currency_prices, max_rows = 64 })
local rows = scanner:scan()
t.check(#rows == 3 and rows[1].name == "fucontrabandgoods" and rows[1].unit == 1000 and rows[2].name == "sword"
  and rows[2].tags[1] == "weapon", "scan: items, tagged weapons and currency, by value")
pl.inventoryItems = function() return { { name = "sword", count = 1 }, { name = "thesauce", count = 2 }, { name = "dirt", count = 9 } } end
rows = scanner:scan()
t.check(#rows == 3 and rows[2].name == "sword" and rows[3].name == "thesauce" and rows[3].count == 2,
  "scan through F31 inventoryItems when the engine has it")
pl.inventoryItems = nil

local rep_exec = client_m.execute(playerStub({ powderednarcotics = 1 }, { money = 300 }), { confiscate = true, fine_px = 750 },
  { { k = "item", name = "powderednarcotics", count = 3, unit = 500 } })
t.check(rep_exec.missing_px == 1000 and rep_exec.paid_px == 300 and rep_exec.unpaid_px == 1450, "missing goods + short money become debt")

-- client <-> host end to end, with a fresh player context per world
local hi, repi = newHosts(storage.newMemoryBackend(), newElog())
hi:admin(u, fs, 10, { v = 1, uuid = "c1", force = true })
local cpl = playerStub({ powderednarcotics = 3 }, { money = 5000 })
local agent_msgs, radios, opened, offline = {}, {}, 0, false
local function promise(v) return { finished = function() return true end, succeeded = function() return v ~= nil end,
  result = function() return v end } end
local methods = { [proto.UMSG.customsArrival] = "arrival", [proto.UMSG.customsResolve] = "resolve",
  [proto.UMSG.customsDone] = "done", [proto.UMSG.customsRisk] = "risk", [proto.UMSG.customsOfficerKill] = "officerKill" }
local arrivals, on_ship, seq = 0, false, 0
local function newClient()
  return client_m.new({ player = cpl, scfg = scfg, ccfg = ccfg, tags_cfg = tags_cfg, T = i18n.t, log = log,
    item_config = itemConfig, item_name = function(v) return v end,
    send = function(msg, args) if offline then return promise(nil) end
      return promise(hi[methods[msg]](hi, u, fs, 10, util.deepCopy(args))) end,
    agent = function(msg, args) agent_msgs[#agent_msgs + 1] = { msg = msg, args = args } end,
    open_pane = function() opened = opened + 1 end, radio = function(s) radios[#radios + 1] = s end,
    uuid = function() return "c1" end, name = function() return "Cecil" end, entity_id = function() return 7 end,
    new_id = function() seq = seq + 1; return "ca" .. seq end, on_ship = function() return on_ship end,
    current_system = function() return { 1, 2, 3 } end })
end
i18n.load("en")
local c = newClient()
c:arrive("st1", "w1")
c:step(0.1, "w1")
t.check(opened == 1 and cpl.props.sb2_customs_open ~= nil, "found: pane opened, open inspection persisted")
local v = c:paneState()
t.check(v.pay ~= nil and v.bribe ~= nil and v.resist ~= nil and v.body:find("powderednarcotics", 1, true) ~= nil, "window content")
c:arrive("st1", "w1")
t.check(opened == 1, "one arrival per stay")
for _ = 1, 80 do c:step(0.1, "w1") end
t.check(opened >= 2, "closed window reopens")
c:choose("pay")
c:step(0.1, "w1")
c:step(0.1, "w1")
t.check(cpl.inv.powderednarcotics == 0 and cpl.cur.money == 4250, "pay: goods and fine taken once")
t.check(cpl.props.sb2_customs_open == nil and cpl.props.sb2_customs_player.sent == true, "done acknowledged")
v = c:paneState()
t.check(v.done and v.pay == nil, "window shows the result without buttons")
t.check(hi.state.players.c1.pending == nil, "host closed the inspection")

-- flight: warp with an open inspection (the player script is recreated)
cpl.inv.powderednarcotics = 2
c = newClient(); c:arrive("st1", "w2"); c:step(0.1, "w2")
local ship = newClient()
ship:step(0.1, "ship")
ship:step(0.1, "ship")
t.check(cpl.props.sb2_customs_open == nil and repi.state.players.c1.r.floran.v == -55, "leaving the world = flight, applied once")
t.check(cpl.inv.powderednarcotics == 2 and cpl.cur.money == 4250, "flight takes nothing")

-- refusal: agent gets ban + officers
c = newClient(); c:arrive("st1", "w3"); c:step(0.1, "w3"); c:choose("resist"); c:step(0.1, "w3")
local sent = {}
for _, m in ipairs(agent_msgs) do sent[m.msg] = m.args end
t.check(sent[world_m.MSG.ban] ~= nil and sent[world_m.MSG.officers] ~= nil and sent[world_m.MSG.officers].count >= 2,
  "resist: ban and officers requested from the station agent")

-- no answer from the host: nothing happens
offline = true
local before = opened
c = newClient(); c:arrive("st1", "w4"); c:step(20, "w4")
t.check(opened == before and cpl.inv.powderednarcotics == 2, "host offline: no inspection, nothing taken")
offline = false

-- radio on system entry, once per system
on_ship = true
local nr = #radios
ship = newClient(); ship:step(0.1, "ship"); ship:step(0.1, "ship")
t.check(#radios == nr + 1 and radios[#radios]:find("Fenrir Hub", 1, true) ~= nil, "system radio with the inspection chance")
ship = newClient(); ship:step(0.1, "ship"); ship:step(0.1, "ship")
t.check(#radios == nr + 1, "same system: no repeat")

-- 7) world side
local props = {}
local spawned = {}
local wenv = { get = function(k) return props[k] end, set = function(k, val) props[k] = val end,
  position = function() return { 100, 50 } end, resolve = function(pos) return pos end,
  spawn = function(pos, species, npc, level, seed, params) spawned[#spawned + 1] = { species, npc, params } end,
  level = function() return 3 end, home_race = function(f) return f end, log = log }
local oargs = { v = 1, arrival_id = "a1", player_id = 7, uuid = "c1", faction = "floran", count = 3 }
t.check(world_m.spawnOfficers(wenv, oargs).spawned == 3 and world_m.spawnOfficers(wenv, oargs).duplicate and #spawned == 3,
  "officers spawned once per arrival")
t.check(spawned[1][1] == "floran" and spawned[1][3].scriptConfig.sb2_customs.faction == "floran", "faction race and params")
t.check(world_m.addBan(wenv, { v = 1, uuid = "c1", faction = "floran", until_day = 13 }).ok, "ban stored")
t.check(world_m.banFor(props.sb2_customs_bans, "c1", 12) ~= nil and world_m.banFor(props.sb2_customs_bans, "c1", 13) == nil
  and world_m.banFor(props.sb2_customs_bans, "other", 12) == nil, "ban active until the day, per player")

-- 8) texts in every language format without errors
for _, lang in ipairs({ "en", "sk", "cs" }) do
  i18n.load(lang)
  local _, all_lines = rules.inspectRisk(scfg, { faction = "floran", tier = "suspect", war = "apex", blockaded = true,
    notoriety = 3, marked = true, corruption = 0.4, forced = true })
  local _, blines = rules.bribeChance(scfg, { tier = "trusted", corruption = 0.5, notoriety = 2, value = 20000 })
  local ins = { faction = "floran", station = "Fenrir Hub", value = 1500, p = 0.34, lines = all_lines, fine_px = 750,
    bribe_px = 600, bribe_p = 0.5, bribe_lines = blines, rows = { { name = "x", count = 3, reason = "smug.reason.war_regime", enemy = "apex" } },
    rep = { bribe_fail = -25, resist = -60, flee = -40 } }
  local w = view.window(i18n.t, ins, 100, function(s) return s end, nil, "note")
  local info = view.info(i18n.t, { stations = { { station_id = "st1", station = "Fenrir Hub", faction = "floran", p = 0.3,
      lines = all_lines, rules = war_rules } }, others = { { name = "B", p = 0.2 } }, notoriety = { level = 2, value = 30 },
      factions = { floran = war_rules } }, "st1", { { k = "item", name = "thesauce", count = 1, unit = 100 } },
    function(s) return s end, contraband.match, function(rr) return rules.fine(scfg, rr) end)
  local text = w.body .. w.pay .. w.bribe .. table.concat(info, "\n")
  t.check(text:find("smug.", 1, true) == nil and text:find("rep.tier.", 1, true) == nil and #info > 8, lang .. ": window and info render")
end
i18n.load("en")

-- 9) universe host: messages reach the smuggling host, state is saved, admin switch is guarded
local uhost = require("sb2_universe_host")
local files, marker = {}, nil
local api = { get = function(k) return util.deepCopy(files[k]) end, set = function(k, val) files[k] = util.deepCopy(val) end,
  keys = function() local o = {}; for k in pairs(files) do o[#o + 1] = k end; return o end, flush = function() end }
local minner = storage.newModStorageBackend({ api = api, log = log, marker = uhost.newConfigMarker({
  get = function() return marker end, set = function(_, val) marker = val end }) })
local uh = uhost.new({ inner = minner, backend = storage.newUniverseBackend(minner), ctx = ctx, cfg = proto.loadConfig(), log = log,
  make_seed = function() return "s" end, make_uid = function() return "uid00001" end, clock = function() return wall end,
  is_admin_uuid = function(list) return list ~= nil and list[1] == "admin" end,
  make_reputation = function() return rep_m.new({ inner = minner, cfg = rcfg_m.load(), factions = ctx.factions,
    tags = ctx.tags, log = log }) end,
  make_smuggling = function(get_log, get_rep) return host_m.new({ inner = minner, ccfg = ccfg, scfg = scfg,
    factions = ctx.factions, log = log, get_log = get_log, reputation = get_rep, clock = function() return wall end }) end })
t.check(uh:init() == true and uh.smuggling ~= nil, "universe host starts smuggling")
t.check(uh:handleMessage(proto.UMSG.customsArrival, { v = 1, uuid = "u1", arrival_id = "z1", station_id = "nowhere",
  manifest = {} }).result == "none", "customsArrival dispatched")
t.check(uh:handleMessage(proto.UMSG.customsAdmin, { v = 1, uuid = "u1", force = true }).reason == "not_admin",
  "test switch needs an admin")
t.check(uh:handleMessage(proto.UMSG.customsAdmin, { v = 1, uuid = "u1", uuids = { "admin" }, force = true }).force == true
  and files["sb2/universe/" .. host_m.KEY] ~= nil, "admin switch saved to mod storage")
t.check(uh:handleMessage(proto.UMSG.customsRisk, { v = 1, uuid = "u1" }).ok == true, "customsRisk dispatched")

-- pane scripts run against stubs
local texts, dismissed, sent_msgs = {}, false, {}
widget = { setText = function(k, val) texts[k] = val end, setVisible = function() end }
pane = { setTitle = function() end, dismiss = function() dismissed = true end }
local pane_view = { title = "T", body = "B", pay = "Pay 1", done = false }
player = { id = function() return 1 end, uniqueId = function() return "c1" end, isAdmin = function() return true end,
  getProperty = function() return nil end, setProperty = function() end, hasCountOfItem = function() return 0 end,
  itemsWithTag = function() return {} end, currency = function() return 0 end, consumeItem = function() end,
  consumeCurrency = function() end, worldId = function() return "w" end }
world = { sendEntityMessage = function(_, name, a) sent_msgs[#sent_msgs + 1] = { name, a }; return promise(pane_view) end }
dofile("mod/interface/scripted/sb2_customs/sb2_customs.lua")
init(); update(0.1); update(0.1); pay()
t.check(texts.bodyLabel == "B" and texts.payButton == "Pay 1" and sent_msgs[#sent_msgs][2] == "pay", "window pane: shows state, sends the choice")
pane_view = { closed = true }; update(0.1); update(0.1)
t.check(dismissed, "window pane closes when there is no inspection")
sb = { logInfo = function(m) log(m) end, logError = function(m) log(m, "error") end }
root = { itemConfig = function() return nil end }
config = { getParameter = function() return "st1" end }
universe = { sendServerUniverseMessage = function(msg, a) sent_msgs[#sent_msgs + 1] = { msg, a }
  return promise(hi[msg == proto.UMSG.customsAdmin and "admin" or "risk"](hi, u, fs, 10, a)) end }
require = function() end  -- pane pouziva require("/scripts/..."); moduly su uz nacitane
dofile("mod/interface/scripted/sb2_customs_info/sb2_customs_info.lua")
init(); update(0.1)
t.check(texts.bodyLabel:find("Fenrir Hub", 1, true) ~= nil, "info pane renders the station")
togglePage()
t.check(texts.bodyLabel:find("Floran", 1, true) ~= nil, "info pane second page")
toggleForce(); update(0.1); update(0.1)
t.check(hi.state.force == nil and texts.forceButton == i18n.t("smug.info.force.off"), "admin test switch toggles")

-- 9) review 5: tranzitny priepis sa spotrebuje iba platny (podla dna servera), najskor vyprsavajuci
do
  local PERMIT_TAG = "sb2_transit_permit"  -- sb2_content_items.PERMIT
  local function permit(faction, owner, expires) return { name = "sb2_transit_permit", count = 1,
    parameters = { sb2 = { faction = faction, owner = owner, expires_day = expires } } } end
  local ppl = playerStub({}, { money = 0 })
  local held = { permit("floran", "c9", 8), permit("floran", "c9", 30), permit("apex", "c9", 12),
    permit("floran", "other", 11), permit("floran", "c9", 14) }
  local consumed = {}
  ppl.itemsWithTag = function(tag) return tag == PERMIT_TAG and held or {} end
  ppl.consumeItem = function(d) consumed[#consumed + 1] = d; return true end
  local reply = { ok = true, result = "permit", permit = "floran", day = 10, station = "S" }
  local pc = client_m.new({ player = ppl, scfg = scfg, ccfg = ccfg, tags_cfg = tags_cfg, T = i18n.t, log = log,
    item_config = itemConfig, item_name = function(x) return x end,
    send = function() return promise(util.deepCopy(reply)) end, agent = function() end, open_pane = function() end,
    radio = function() end, uuid = function() return "c9" end, name = function() return "Pia" end,
    entity_id = function() return 9 end, new_id = function() return "pa1" end, on_ship = function() return false end,
    current_system = function() return { 1, 2, 3 } end })
  pc:arrive("st1", "wp")
  pc:step(0.1, "wp")
  t.check(#consumed == 1 and consumed[1].parameters.sb2.expires_day == 14 and consumed[1].count == 1,
    "the valid permit expiring soonest is consumed, not the expired one (day 10)")
  consumed, reply.day = {}, nil
  pc = client_m.new({ player = ppl, scfg = scfg, ccfg = ccfg, tags_cfg = tags_cfg, T = i18n.t, log = log,
    item_config = itemConfig, item_name = function(x) return x end,
    send = function() return promise(util.deepCopy(reply)) end, agent = function() end, open_pane = function() end,
    radio = function() end, uuid = function() return "c9" end, name = function() return "Pia" end,
    entity_id = function() return 9 end, new_id = function() return "pa2" end, on_ship = function() return false end,
    current_system = function() return { 1, 2, 3 } end })
  pc:arrive("st1", "wq")
  pc:step(0.1, "wq")
  t.check(#consumed == 0, "a reply without the server day consumes nothing (logged)")
end

t.finish()
