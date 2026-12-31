-- mod/tests/sb2_reputation_test.lua - reputacia hraca (docs/faction-reputation.md 15.1)
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local util = require("sb2_util")
local storage = require("sb2_storage")
local ed = require("sb2_economy_day")
local rcfg_m = require("sb2_rep_config")
local rstate = require("sb2_rep_state")
local rules = require("sb2_rep_rules")
local host_mod = require("sb2_rep_host")
local view = require("sb2_rep_view")
local ccfg_m = require("sb2_contract_config")
local cstate = require("sb2_contract_state")
local claims = require("sb2_contract_claims")
local chost_mod = require("sb2_contract_host")
local fstate = require("sb2_faction_state")
local market = require("sb2_market_state")
local hook = require("sb2_merchant_hook")
local glue = require("sb2_merchant_glue")
local trade = require("sb2_trade_report")
local elog_m = require("sb2_event_log")
local i18n = require("sb2_i18n")

local logs = {}
local function log(m, level) logs[#logs + 1] = (level or "info") .. ": " .. tostring(m) end
local ctx = ed.buildContext({ log = log })
local cfg = rcfg_m.load()

-- 1) config
t.check(rcfg_m.validate(cfg), "config valid")
local function broken(fn, pat, label)
  local c = util.deepCopy(cfg); fn(c)
  t.expectError(function() rcfg_m.validate(c) end, pat, label)
end
broken(function(c) c.tiers[2].max = -200 end, "tiers[3].min", "overlapping tiers rejected")
broken(function(c) c.tiers[3].min = -298 end, "tiers[3].min", "gap in tiers rejected")
broken(function(c) c.effects.price.friend = 1 end, "effects.price.friend", "unknown tier rejected")
broken(function(c) c.party.party_share = 1.5 end, "party.party_share", "party share over 1 rejected")
broken(function(c) c.sources.trade.px_per_point = -1 end, "sources.trade.px_per_point", "negative px_per_point rejected")

-- 2) tiers and hysteresis
local function tf(v, prev) return rcfg_m.tierFor(cfg, v, prev) end
t.check(tf(299) == "trusted" and tf(300, "trusted") == "honored", "+299 trusted, +300 honored")
t.check(tf(285, "honored") == "honored" and tf(279, "honored") == "trusted", "drop holds honored down to +280")
t.check(tf(-299, "neutral") == "suspect" and tf(-300, "suspect") == "hostile", "-300 hostile")
t.check(tf(-285, "hostile") == "hostile" and tf(-279, "hostile") == "suspect", "recovery holds hostile up to -280")
t.check(tf(-690, "nemesis") == "hostile", "nemesis has no hysteresis")
t.check(tf(90, "neutral") == "neutral" and tf(85, "trusted") == "trusted" and tf(79, "trusted") == "neutral", "trusted boundary")
t.check(tf(1000, "nemesis") == "ally" and tf(-1000, "ally") == "nemesis", "jumps across the scale")

local function env()
  return { cfg = cfg, log = log, active = function(f) return ctx.factions.factions[f] ~= nil and f ~= "gone" end,
    home = function(race) return fstate.factionForRace(race, ctx.factions) end }
end
local function v(state, uuid, f) local e = state.players[uuid].r[f]; return e and e.v or 0 end
local function apply(state, e, day, change)
  local out = rules.newOut()
  local d = rules.apply(state, change, day, e, out)
  return d, out
end
local function ch(uuid, faction, delta, extra)
  local c = { uuid = uuid, name = uuid, faction = faction, src = "test", delta = delta }
  for k, val in pairs(extra or {}) do c[k] = val end
  return c
end
local function set(state, uuid, f, value, day)
  apply(state, env(), day or 1, ch(uuid, f, value - (state.players[uuid] and v(state, uuid, f) or 0), { raw = true }))
end

-- 4) caps
do
  local s, e = rstate.new(), env()
  t.check(apply(s, e, 5, ch("a", "floran", 15, { src = "trade", cap = 10, ceiling = 299 })) == 10, "daily source cap 10")
  t.check(apply(s, e, 5, ch("a", "floran", 3, { src = "trade", cap = 10 })) == 0, "cap used up")
  t.check(apply(s, e, 6, ch("a", "floran", 3, { src = "trade", cap = 10 })) == 3, "new day, new cap")
  set(s, "a", "apex", 295, 6)
  t.check(apply(s, e, 6, ch("a", "apex", 10, { src = "trade", cap = 10, ceiling = 299 })) == 4, "source ceiling +299")
  t.check(apply(s, e, 7, ch("a", "human", 100, { src = "x" })) == 100 and apply(s, e, 7, ch("a", "human", 100, { src = "y" })) == 50,
    "total positive cap 150 per faction and day")
  t.check(apply(s, e, 7, ch("a", "avian", 50, { id = "i1" })) == 50 and apply(s, e, 7, ch("a", "avian", 50, { id = "i1" })) == 0,
    "same change id applies once")
  set(s, "a", "glitch", -500, 7)
  t.check(apply(s, e, 8, ch("a", "glitch", -60)) == -60, "negative change without diminishing returns")
  t.check(apply(s, e, 8, ch("a", "gone", 5)) == 0 and s.players.a.r.gone == nil, "inactive faction skipped")
end

-- 5) diminishing returns
do
  local s, e = rstate.new(), env()
  set(s, "a", "floran", 400); set(s, "a", "apex", 800)
  t.check(apply(s, e, 2, ch("a", "floran", 60)) == 36, "honored gains 60 %")
  t.check(apply(s, e, 2, ch("a", "apex", 60)) == 18, "ally gains 30 %")
end

-- 10) party share
do
  local s, e, out = rstate.new(), env(), rules.newOut()
  for _, id in ipairs({ "b", "c" }) do rules.seenPlayer(s, id, id, nil, 20, e, out) end
  rules.seenPlayer(s, "d", "d", nil, 10, e, out)
  apply(s, e, 20, ch("a", "floran", -30))
  t.check(v(s, "a", "floran") == -30 and v(s, "b", "floran") == -8 and v(s, "c", "floran") == -8, "party share 25 %")
  t.check(s.players.d.r.floran == nil, "player inactive for 10 days gets nothing")
  t.check(s.players.b.h[1].by == "a", "share history names the causer")
  t.check(apply(s, e, 20, ch("b", "floran", 150)) == 150, "share does not consume the recipient's caps")
  t.check(rules.groupStanding(s, "floran", 20, cfg) ~= nil, "group standing")
end

-- 11) decay
do
  local s, e = rstate.new(), env()
  set(s, "a", "floran", 412, 10); set(s, "a", "apex", -355, 10); set(s, "a", "human", 1, 10)
  local function decay(day) rules.decay(s, day, e, rules.newOut()) end
  decay(11); decay(13)
  t.check(v(s, "a", "floran") == 412, "no decay during 3 quiet days")
  decay(14)
  t.check(v(s, "a", "floran") == 403 and v(s, "a", "apex") == -351, "4th day: +403 / -351")
  t.check(v(s, "a", "human") == 0, "never crosses zero")
  decay(14)
  t.check(v(s, "a", "floran") == 403, "same day is not decayed twice")
  for d = 15, 24 do decay(d) end
  t.check(v(s, "a", "floran") < 340, "catch-up runs every day")
  local r = rstate.new()
  set(r, "a", "floran", 200, 1)
  rules.decay(r, 20, { cfg = cfg, log = log, active = function() return false end, home = e.home }, rules.newOut())
  t.check(v(r, "a", "floran") == 200, "19) retired faction does not decay")
end

-- 12) amnesty
do
  local s, e = rstate.new(), env()
  set(s, "a", "apex", -355, 10)
  apply(s, e, 10, ch("a", "floran", 5))
  set(s, "b", "apex", 50, 10)
  s.helped["b|floran"] = 10
  local b_before = v(s, "b", "apex")
  rules.amnesty(s, "apex", "floran", 15, e, rules.newOut())
  t.check(v(s, "a", "apex") == -255, "amnesty +100 after helping the other side")
  t.check(v(s, "b", "apex") == b_before, "positive standing unchanged")
  rules.amnesty(s, "apex", "floran", 15, e, rules.newOut())
  t.check(v(s, "a", "apex") == -255, "same peace applies once")
end

-- 15) no uuid, home race
do
  local s, e, out = rstate.new(), env(), rules.newOut()
  t.check(apply(s, e, 1, ch("?", "floran", 5)) == 0 and s.stats.skipped_no_uuid == 1, "no uuid: not recorded")
  t.check(rules.seenPlayer(s, "a", "Gamma", "floran", 1, e, out) and v(s, "a", "floran") == 100
    and s.players.a.r.floran.t == "trusted", "home race starts at +100 trusted")
  rules.seenPlayer(s, "a", "Gamma", "floran", 2, e, out)
  t.check(v(s, "a", "floran") == 100, "home bonus only once")
end

-- ---------------------------------------------------------------- host: trade sources
local function files()
  local f = {}
  return f, { load = function(k) return util.deepCopy(f[k]) end, save = function(k, val) f[k] = util.deepCopy(val) end }
end
local function newLog()
  local l = elog_m.new({ backend = storage.newMemoryBackend(), types = elog_m.loadTypes(), cfg = elog_m.loadConfig(),
    limits = elog_m.loadConfig().own, mode = "own", log = log, strict = true })
  l:open("uid00001")
  return l
end
local function newHost(inner, elog, contracts)
  local h = host_mod.new({ inner = inner, cfg = cfg, factions = ctx.factions, tags = ctx.tags, log = log,
    get_log = function() return elog end, contracts = function() return contracts end })
  return h
end
local function world()
  local universe = { world_seed = "s", trade_flows = {}, known_stations = {
    { station_id = "st", display_name = "Fenrir", system_key = "system_1_1_1", world_coords = { 1, 1, 1 } },
    { station_id = "nt", display_name = "Neutral", system_key = "system_9_9_9", world_coords = { 9, 9, 9 } } } }
  local fs = ed.newFactionState(10, ctx)
  fs.influence.st = { floran = 0.9 }
  return universe, fs
end
local seq = 0
local function msg(kind, lines, extra)
  seq = seq + 1
  local m = { v = 1, report_id = "r" .. seq, station_id = "st", kind = kind, player = { uuid = "a", name = "Gamma" },
    lines = lines }
  for k, val in pairs(extra or {}) do m[k] = val end
  return m
end
local function L(item, total) return { item = item, total = total } end

do
  local _, inner = files()
  local h = newHost(inner, newLog())
  t.check(h:init(), "host init")
  local u, fs = world()
  t.check(fstate.sphereOwner(fs, "st", ctx.factions) == "floran", "station owned by floran")
  local function st(f) local p = h.state.players.a; return p and p.r[f] and p.r[f].v or 0 end
  -- 3) net volume
  h:trade(u, fs, 10, msg("buy", { L("cannedfood", 2000) }))
  t.check(st("floran") == 2, "buy 2000 px = +2")
  h:trade(u, fs, 10, msg("sell", { L("cannedfood", 2000) }))
  t.check(st("floran") == 2, "selling it back adds nothing")
  h:trade(u, fs, 11, msg("buy", { L("cannedfood", 2000) }))
  h:trade(u, fs, 11, msg("sell", { L("cannedfood", 600) }))
  t.check(st("floran") == 4, "new day, new ledger")
  h:trade(u, fs, 12, msg("buy", { L("cannedfood", 600) }))
  h:trade(u, fs, 12, msg("buy", { L("medicine_x", 600) }))
  t.check(st("floran") == 5, "two items add up through the carry")
  h:trade(u, fs, 13, msg("buy", { L("cannedfood", 900) }))
  t.check(st("floran") == 5, "carry does not survive the day")
  h:trade(u, fs, 14, msg("buy", { L("cannedfood", 15000) }))
  t.check(st("floran") == 15, "daily trade cap +10")
  local m = msg("buy", { L("corefragment", 1000) })
  h:trade(u, fs, 15, m)
  t.check(h:trade(u, fs, 15, m).result == "duplicate" and st("floran") == 16, "same report id counts once")
  t.check(h:trade(u, fs, 15, msg("buy", { L("cannedfood", 5000) }, { station_id = "nt" })).ok and st("floran") == 16,
    "neutral station: no effect")
  t.check(h:trade(u, fs, 15, msg("buy", { L("cannedfood", 5000) }, { player = { name = "x" } })).reason == "no_uuid",
    "no uuid: skipped")
  -- 6) strategic sale: floran at war with apex
  fs.factions.floran.at_war_with = "apex"; fs.factions.apex.at_war_with = "floran"
  local before = st("floran")
  h:trade(u, fs, 16, msg("sell", { L("liquidfuel", 3000) }))
  t.check(st("apex") == -6 and st("floran") == before + 3 + 3, "fuel sale: apex -2/1000, floran +1/1000 on top of trade")
  h:trade(u, fs, 17, msg("sell", { L("cannedfood", 3000) }))
  t.check(st("apex") == -6, "food is not strategic")
  before = st("floran")
  h:trade(u, fs, 18, msg("sell", {}, { rep_lines = { { item = "pistol", total = 2000, count = 1, tag = "weapon" } } }))
  t.check(st("apex") == -10 and st("floran") == before + 2, "weapon rep_line: strategic only, no trade points")
  -- 7) blockade run
  fs.factions.floran.at_war_with = nil; fs.factions.apex.at_war_with = nil
  fstate.addEvent(fs, { type = "blockade", faction = "apex", target_station = "st", regional_key = "system_1_1_1",
    started_day = 18, expires_day = 40, cause = "R4" })
  before = st("floran")
  local apex = st("apex")
  h:trade(u, fs, 19, msg("sell", { L("cannedfood", 2000) }))
  t.check(st("floran") == before + 2 + 6 and st("apex") == apex - 6, "blockade run: owner +3, blockader -3 per 1000")
  before, apex = st("floran"), st("apex")
  h:trade(u, fs, 20, msg("buy", { L("cannedfood", 2000) }))
  t.check(st("apex") == apex, "buying at a blockaded station is no blockade run")
  t.check(h:save(20), "state saved")
  -- tiersFor / mirror
  local tiers = h:tiersFor("st", fs)
  t.check(tiers.owner == "floran" and h:tiersFor("nt", fs).owner == nil, "rep_tiers: owner / none")
  local mirror = h:mirrorEntries()
  t.check(mirror["r/a"] ~= nil and mirror["r/a"].n == "Gamma" and #mirror["r/a"].h <= 5, "mirror entry")
  t.check(storage.estimateJsonSize(mirror["r/a"]) < 700, "mirror entry is small ("
    .. storage.estimateJsonSize(mirror["r/a"]) .. " B)")
  -- admin
  t.check(h:admin(u, fs, 20, { v = 1, uuid = "a", name = "Gamma", faction = "floran", delta = 400 }).ok, "admin change")
  t.check(h:effectsFor("a", "floran").tier == "honored" and h:tiersFor("st", fs).by_uuid.a == "honored", "tier delivered")
  t.check((u.known_stations[1].rep_rev or 0) > 0 and u.known_stations[2].rep_rev == nil, "owner's station marked for delivery")
  -- sphere moves to another faction without any tier change -> new delivery with the new owner's tiers
  local function step(day) h:afterFaction(day, u, fs, {}, {}) end
  local rev = u.known_stations[1].rep_rev
  h:hello(u, fs, 20, { v = 1, uuid = "a", name = "Gamma" })
  t.check(u.known_stations[1].rep_rev == rev, "same owner, no tier change: no new delivery")
  fs.influence.st = { apex = 0.9 }
  step(20)
  t.check(u.known_stations[1].rep_rev > rev and h:tiersFor("st", fs).owner == "apex", "owner change marks the station")
  rev = u.known_stations[1].rep_rev
  fs.influence.st = {}
  step(20)
  t.check(u.known_stations[1].rep_rev > rev and h:tiersFor("st", fs).owner == nil, "losing the owner marks it too")
  t.check(u.known_stations[2].rep_rev == nil, "never owned station stays unmarked")
end

-- 17) event log
do
  local _, inner = files()
  local elog = newLog()
  local h = newHost(inner, elog)
  h:init()
  local u, fs = world()
  local function tiers()
    local n, last = 0, nil
    local r = elog:query({ since = 0, limit = 50 })
    for _, rec in ipairs(r) do
      if rec.t == "rep.tier_changed" then n, last = n + 1, rec end
    end
    return n, last
  end
  h:admin(u, fs, 5, { v = 1, uuid = "a", name = "Gamma", faction = "floran", delta = 800 })
  local n, rec = tiers()
  t.check(n == 1 and rec.s == 3 and rec.p.level == "ally", "tier change logged, severity 3 for ally")
  h:admin(u, fs, 5, { v = 1, uuid = "a", name = "Gamma", faction = "floran", delta = -800 })
  t.check(tiers() == 1, "at most once per player, faction and day")
end

-- 16) fail-closed
do
  local f, inner = files()
  f[rstate.KEY] = { schema_version = 99 }
  local h = newHost(inner)
  t.check(h:init() == false and not h:isEnabled() and f[rstate.KEY].schema_version == 99, "unknown schema: disabled")
  t.check(h:save(1) == false and f[rstate.KEY].schema_version == 99, "stored state is not overwritten")
  t.check(h:tiersFor("st", ed.newFactionState(1, ctx)) == nil, "disabled: no tiers")
  local boom = ed.buildContext({ log = log })
  boom.reputation = { afterFaction = function() error("boom") end, tiersFor = function() return nil end }
  local flow = require("sb2_trade_flow")
  local u1, u2 = flow.newUniverse("seed", 10), flow.newUniverse("seed", 10)
  local f1, f2 = ed.newFactionState(10, ctx), ed.newFactionState(10, ctx)
  local plain = ed.buildContext({ log = log })
  ed.universeDay(u1, f1, 11, boom)
  ed.universeDay(u2, f2, 11, plain)
  t.check(u1.economy_last_day == 11 and f1.day == f2.day, "exception in the reputation step does not stop the day")
end

-- 8) contracts, 14) claim gate and payout bonus, 9) bounty
do
  local ccfg = ccfg_m.load()
  local _, inner = files()
  local ch_host = chost_mod.new({ inner = inner, cfg = ccfg, tags = ctx.tags, factions = ctx.factions,
    supply_cfg = ctx.supply_cfg, base_price = function() return 10 end, clock = function() return 0 end,
    day_seconds = 1800, log = log })
  ch_host:init()
  local h = newHost(inner, nil, ch_host)
  h:init()
  ch_host.env.reputation = h
  local u, fs = world()
  u.known_stations[1].category_snapshot = { medicine = 0.2 }
  u.known_stations[1].snapshot_day = 10
  ch_host:afterFaction(10, u, fs, nil, { last = true })
  local c = ch_host.state.contracts.ct_0001
  t.check(c ~= nil and c.issuer == "floran", "contract issued by floran")
  h:admin(u, fs, 10, { v = 1, uuid = "bad", name = "Bad", faction = "floran", delta = -500 })
  h:admin(u, fs, 10, { v = 1, uuid = "friend", name = "Friend", faction = "floran", delta = 800 })
  local function claim(uuid, id, count)
    return ch_host:claim({ v = 1, contract_id = c.id, station_id = "st", count = count, claim_id = id,
      player = { name = uuid, uuid = uuid } })
  end
  t.check(claim("bad", "c1", 5).reason == "standing", "hostile player cannot claim")
  local list = ch_host:listReply(u, 10, { uuid = "friend" }).contracts
  t.check(list[1].rep_bonus == 0.10 and list[1].rep_points.issuer == 40, "card data: bonus and points")
  t.check(ch_host:listReply(u, 10, { uuid = "bad" }).contracts[1].rep_blocked == "hostile", "card data: blocked")
  local count = math.floor(c.quantity * 0.6 + 0.5)
  local granted = claim("friend", "c2", count)
  local function deliver()
    return ch_host:deliver(u, { v = 1, claim_id = "c2", report_id = "friend:c2", contract_id = c.id, count = granted.granted,
      unit_reward = granted.unit_reward, player = { name = "friend", uuid = "friend" } }, 10)
  end
  local r = deliver()
  local base = granted.granted * granted.unit_reward
  t.check(r.payout_bonus == math.floor(base * 0.1 + 0.5) and r.payout == base + r.payout_bonus
    and c.unit_reward == granted.unit_reward, "ally bonus 10 % on top, unit_reward unchanged")
  local dup = deliver()
  t.check(dup.result == "duplicate" and dup.payout == r.payout, "duplicate delivery repeats the same payout")
  t.check(c.contrib_uuid.friend == granted.granted, "contrib_uuid recorded")
  set(h.state, "friend", "floran", 0, 10)
  local share = granted.granted / c.quantity
  cstate.close(ch_host.state, c, "expired", 11, ccfg)
  h:afterFaction(11, u, fs, {}, {})
  t.check(c.rep_done == true and h.state.players.friend.r.floran.v == math.floor(40 * share + 0.5),
    "shortage contract: issuer +40 x share")
  local value = h.state.players.friend.r.floran.v
  c.rep_done = nil
  h:afterFaction(12, u, fs, {}, {})
  t.check(h.state.players.friend.r.floran.v == value, "the same contract applies once")
  -- blockade_relief: blockader loses
  local b = util.deepCopy(c)
  b.id, b.template, b.status, b.rep_done = "ct_0009", "blockade_relief", "completed", nil
  b.why = { key = "contract.why.blockade", params = { faction = "apex", since = 9 } }
  b.contrib_uuid, b.contributions = { p = 60 }, { p = 60 }
  b.quantity = 100
  ch_host.state.contracts.ct_0009 = b
  h:afterFaction(13, u, fs, {}, {})
  t.check(h.state.players.p.r.floran.v == 36 and h.state.players.p.r.apex.v == -18, "blockade relief +36 / -18")
  -- amnesty through the FIS actions
  set(h.state, "p", "apex", -355, 13)
  h:afterFaction(14, u, fs, {}, { apex = { type = "PEACE", target = "floran" } })
  t.check(h.state.players.p.r.apex.v == -255, "amnesty from a PEACE action")
  -- 9) bounty
  local offer = { faction = "apex", victim = "floran", target_station = "st" }
  h:queueBounty("sb2:bo_1:q1", "x", offer, 14)
  h:queueBounty("sb2:bo_2:q2", "y", offer, 14)
  h:queueBounty("sb2:bo_1:q1", "x", offer, 14)
  t.check(h.state.players.x == nil, "bounty waits for the day step")
  h:afterFaction(15, u, fs, {}, {})
  local x, y = h.state.players.x.r, h.state.players.y.r
  t.check(x.apex.v < 0 and y.apex.v < 0 and x.floran.v > 0 and y.floran.v > 0, "both players get the bounty change")
  local own_apex = 0
  for _, e in ipairs(h.state.players.x.h) do
    if e.f == "apex" and e.by == nil then own_apex = own_apex + e.dv end
  end
  t.check(own_apex == -120, "bounty: target faction -120, same report once")
end

-- 13) merchant effects
do
  local trading = { items = { { item = "cannedfood", price = 100 }, { item = "liquidfuel" }, { item = "pistol" } },
    sellPrices = { cannedfood = 95, liquidfuel = 20 }, sellFactor = 0.2, buyFactor = 1 }
  local prices = { cannedfood = 100, liquidfuel = 50, pistol = 400 }
  local function opts(tier)
    local e = rcfg_m.effects(cfg, tier)
    return { price = e.price, reason = "R", hide_strategic = e.refuse_strategic,
      is_strategic = function(n) return n == "liquidfuel" or n == "pistol" end, unit_price = function(n) return prices[n] end,
      tracked = function(n) return n ~= "pistol" end, max_sell_ratio = 0.9, buy_factor = 1 }
  end
  local out = hook.applyReputation(trading, opts("honored"))
  t.check(out.items[1].price == 94 and out.items[1].priceReason == "R" and trading.items[1].price == 100,
    "honored: buy -6 %, source config untouched")
  t.check(out.sellPrices.liquidfuel == 21, "honored: sell +6 %")
  t.check(out.sellPrices.cannedfood == math.floor(94 * 0.9), "sell never above 90 % of buy")
  t.check(out.sellPrices.pistol == nil, "untracked items get no sell override")
  local same = hook.applyReputation(trading, opts("neutral"))
  t.check(same == trading, "neutral: nothing changes")
  local hostile, stats = hook.applyReputation(trading, opts("hostile"))
  t.check(#hostile.items == 1 and stats.hidden == 2 and hostile.items[1].price == 115, "hostile: no strategic goods, +15 %")
  t.check(rcfg_m.effects(cfg, "nemesis").refuse_all, "nemesis refuses all")
  local _, only = hook.applyReputation({ items = { { item = "pistol" } } }, opts("hostile"))
  t.check(only.empty == true, "hostile: empty offer is reported")

  -- glue: tier from market_state.rep_tiers and the player uuid
  local props = {}
  local mstate = market.new("w1", {}, 1)
  market.setRepTiers(mstate, { owner = "floran", by_uuid = { u1 = "honored", u2 = "nemesis" } })
  t.check(market.setRepTiers(mstate, { owner = "floran", by_uuid = { u1 = "honored", u2 = "nemesis" } }) == false
    and market.validate(mstate), "rep_tiers stored and valid")
  local hcfg = require("sb2_host_protocol").loadConfig()
  props[hcfg.agent_uid_property] = "uid00001"
  props[storage.marketKey("w1", "uid00001")] = mstate
  local uuids = { [1] = "u1", [2] = "u2", [3] = "u3" }
  local function provider(player_uuid)
    return glue.new({ cfg = require("sb2_config").load(hook.CONFIG_PATH), hcfg = hcfg, rep_cfg = cfg,
      now = function() return 0 end, get_property = function(k) return props[k] end, world_id = function() return "w1" end,
      unit_price = function() return 100 end, log = log, player_uuid = player_uuid,
      item_info = function(n) return { category = n == "liquidfuel" and "fuel" or nil, tags = {} } end })
  end
  local resolve = function(id) return uuids[id] end
  if require("sb2_station").resolveStationId(nil, "w1") == "w1" then
    local p = provider(resolve)
    local cfg_in = { items = { { item = "cannedfood" } } }
    local r1, refuse1 = p:decorate(cfg_in, "npc", "x", 1)
    t.check(refuse1 == nil and r1.items[1].price == 94 and r1.items[1].priceReason ~= nil, "glue: honored discount")
    local r2, refuse2 = p:decorate(cfg_in, "npc", "x", 2)
    t.check(refuse2 ~= nil and type(refuse2.message) == "string" and r2 == cfg_in, "glue: nemesis is refused")
    local r3, refuse3 = p:decorate(cfg_in, "npc", "x", 3)
    t.check(refuse3 == nil and r3.items[1].price == nil, "glue: unknown player is neutral")
    local r4, refuse4 = provider(function() return nil end):decorate(cfg_in, "npc", "x", 2)
    t.check(refuse4 == nil and r4.items[1].price == nil, "glue: no uuid, no effect")
  else
    t.check(false, "glue fixture: unexpected station id " .. require("sb2_station").resolveStationId(nil, "w1"))
  end

  -- TradeReport rep_lines
  local rep, why = trade.build("sell", { items = { { name = "pistol", count = 1 } }, total = 80,
    player = { name = "G", uuid = "u1" } }, { world_id = "w", entity_id = 1, seq = 1, station_id = "st",
    tracked = function() return false end, unit_price = function() return 400 end, rep_tag = function() return "weapon" end })
  t.check(rep ~= nil and why == nil and #rep.lines == 0 and rep.rep_lines[1].total == 80 and trade.check(rep),
    "report with only rep_lines")
  local none, reason = trade.build("sell", { items = { { name = "rock", count = 1 } }, total = 1 },
    { world_id = "w", entity_id = 1, seq = 2, station_id = "st", tracked = function() return false end,
      rep_tag = function() return nil end })
  t.check(none == nil and reason == "no_tracked_items", "nothing tracked, no tag: no report")
end

-- 18) size
do
  local s, e = rstate.new(), env()
  local factions = util.sortedKeys(ctx.factions.factions)
  for i = 1, 16 do
    local uuid = string.format("%032d", i)
    rules.seenPlayer(s, uuid, "Player number " .. i, nil, 1, e, rules.newOut())
    for d = 1, 20 do
      apply(s, e, d, { uuid = uuid, faction = factions[(d % #factions) + 1], src = "trade", delta = 3, st = "Some station name",
        id = "trade:world:entity:" .. i .. ":" .. d })
    end
  end
  local info = rstate.trim(s, 20, cfg)
  t.check(info.size <= cfg.limits.state_max_bytes and rstate.validate(s), "16 players stay under 32 KiB (" .. info.size .. " B)")
end

-- view + 20) i18n
do
  local keys = { "reason.reputation", "reason.reputation_tariff", "rep.refused.all", "rep.panel.tag", "contract.error.standing",
    "contract.card.rep_bonus", "event.rep.tier_changed", "rep.error.disabled" }
  for _, tier in ipairs(cfg.tiers) do keys[#keys + 1] = "rep.tier." .. tier.id end
  for _, src in ipairs({ "trade", "strategic_sale", "blockade_run", "contract", "bounty_contract", "amnesty", "admin", "home",
    "decay", "npc_kill", "fine", "convoy_raid", "raid_repelled", "gang_capture", "envoy", "marque" }) do
    keys[#keys + 1] = "rep.src." .. src
  end
  for _, lang in ipairs({ "en", "sk", "cs" }) do
    i18n.reset(); i18n.load(lang)
    local missing = {}
    for _, k in ipairs(keys) do
      if i18n.t(k) == k then missing[#missing + 1] = k end
    end
    t.check(#missing == 0, lang .. " reputation keys " .. table.concat(missing, " "))
    local rows = view.rows({ cfg = cfg, translate = i18n.t, uuid = "a", day = 9, factions = { "apex", "floran" },
      faction_name = function(id) return id end, entries = {
        ["r/a"] = { n = "Gamma", v = { floran = 412, apex = -355 }, t = { floran = "honored", apex = "hostile" },
          h = { { d = 9, f = "floran", dv = 14, src = "contract", st = "Fenrir", n = 18 },
            { d = 8, f = "apex", dv = -3, src = "strategic_sale", by = "Miro" } } },
        ["r/b"] = { n = "Miro", v = { floran = 120 }, t = { floran = "trusted" }, h = {} } } })
    t.check(rows[1].faction == "floran" and rows[2].faction == "apex", lang .. " rows sorted by standing")
    t.check(rows[1].text:find("+412", 1, true) ~= nil and rows[1].text:find("+14", 1, true) ~= nil
      and rows[1].detail:find("Miro", 1, true) ~= nil and rows[2].reason:find("+15", 1, true) ~= nil,
      lang .. " row texts and detail")
  end
  i18n.reset()
end

t.finish()
