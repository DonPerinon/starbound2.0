-- mod/tests/sb2_assault_test.lua – utok na stanicu A0 (docs/station-assault.md 16.1): config, podmienky P1-P11,
-- sila obrany a riadky, plan boja, drzanie bodu, nastupne body, abstraktne dokoncenie a determinizmus, nepokoje,
-- vzbura, reakcie, nasledky; world director s falosnymi engine API (chybajuce F64/F66, zlyhana zaloha -> abort,
-- pad a dennik, odchod hracov -> pauza); universe host (nahlad, start, platba, vojna, reporty, anti-exploit,
-- vyhra -> okupacia -> denny krok, prehra, ustup, abstraktne dokoncenie, expired, refund), schema a cena za tick.
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local util = require("sb2_util")
local storage = require("sb2_storage")
local ed = require("sb2_economy_day")
local tflow = require("sb2_trade_flow")
local fstate = require("sb2_faction_state")
local pcfg_m = require("sb2_power_config")
local phost_m = require("sb2_power_host")
local elog_m = require("sb2_event_log")
local acfg_m = require("sb2_assault_config")
local R = require("sb2_assault_rules")
local S = require("sb2_assault_state")
local W = require("sb2_assault_world")
local H = require("sb2_assault_host")
local V = require("sb2_assault_view")
local P = require("sb2_assault_player")
local proto = require("sb2_host_protocol")
local i18n = require("sb2_i18n")

local logs = {}
local function log(m, level) logs[#logs + 1] = (level or "info") .. ": " .. tostring(m) end
local function logged(needle)
  for _, l in ipairs(logs) do if l:find(needle, 1, true) then return true end end
  return false
end

local cfg = acfg_m.load()
local CO = fstate.POWER_ID

-- ---------------------------------------------------------------------------------------------
-- 0) config a protokol
-- ---------------------------------------------------------------------------------------------
t.check(cfg.enabled == true and cfg.cost.px_per_tier == 1500, "assault config loads and validates")
do
  local bad = util.deepCopy(cfg); bad.battle.waves_min = 9
  t.expectError(function() acfg_m.validate(bad) end, "waves", "waves_min > waves_max is refused with the field name")
  local bad2 = util.deepCopy(cfg); bad2.field.dormancy.wake_margin_seconds = -1
  t.expectError(function() acfg_m.validate(bad2) end, "wake_margin", "negative wake margin is refused")
  local tc = acfg_m.withTest(cfg)
  t.check(tc.field.countdown_seconds == cfg.admin.test_countdown_seconds and cfg.field.countdown_seconds == 60,
    "withTest shortens the countdown on a copy")
end
t.check(proto.UMSG.assaultReport == W.REPORT, "world report name = UMSG.assaultReport")
for _, n in ipairs({ "assaultPreview", "assaultStart", "assaultCheckin", "assaultRetreat", "assaultGarrison", "assaultStatus" }) do
  t.check(type(proto.UMSG[n]) == "string", "UMSG." .. n .. " exists")
end

-- ---------------------------------------------------------------------------------------------
-- 1) podmienky P1-P11 (16.1 bod 1, 2)
-- ---------------------------------------------------------------------------------------------
local function okInputs()
  return { enabled = true, company = true, member = true, politics = true, owner = "apex", ours = false,
    untakeable = false, home_capital = false, tier_ok = false, here = true, active = false, day = 20,
    galaxy_next_day = 0, station_until = nil, faction_until = nil, cost = 6000, treasury = 10000, co_war = false,
    group_rep = -400 }
end
do
  local rows, first, war = R.preconditions(cfg, okInputs())
  t.check(first == nil and #rows == 11 and not war, "all preconditions pass (hostile reputation -400: no war declaration)")
  local cases = {
    { "member", false, "P1", "no_company" }, { "politics", false, "P2", "politics" }, { "owner", nil, "P3", "no_owner" },
    { "ours", true, "P3", "already_ours" }, { "untakeable", true, "P4", "untakeable" },
    { "home_capital", true, "P5", "home_capital" }, { "here", false, "P6", "wrong_system" },
    { "active", true, "P7", "busy" }, { "galaxy_next_day", 22, "P7", "galaxy_cooldown" },
    { "station_until", 30, "P8", "station_cooldown" }, { "faction_until", 21, "P8", "faction_cooldown" },
    { "treasury", 100, "P9", "insufficient" },
  }
  for _, c in ipairs(cases) do
    local v = okInputs()
    v[c[1]] = c[2]
    local _, f = R.preconditions(cfg, v)
    t.check(f ~= nil and f.id == c[3] and f.reason == c[4], "precondition " .. c[3] .. " fails with " .. c[4] .. " (" .. c[1] .. ")")
  end
  local v = okInputs(); v.home_capital, v.tier_ok = true, true
  local _, f = R.preconditions(cfg, v)
  t.check(f == nil, "home capital is allowed from company level Concern")
  v = okInputs(); v.group_rep = 0
  local rows2, f2, war2 = R.preconditions(cfg, v)
  t.check(f2 == nil and war2 and rows2[11].war_declaration == true and rows2[11].ok == false,
    "P11 without hostility = war declaration, not a failure")
  v.co_war = true
  local _, _, war3 = R.preconditions(cfg, v)
  t.check(not war3, "running company war = no declaration")
  local off = util.deepCopy(cfg); off.enabled = false
  local _, f4 = R.preconditions(off, okInputs())
  t.check(f4.id == "P1" and f4.reason == "disabled", "disabled assaults fail P1 with disabled")
  -- hlavna stanica: config ma prednost
  local list = { { id = "a", tier = 4, inf = 0.6, sphere = "apex" }, { id = "b", tier = 2, inf = 0.9, sphere = "apex" },
    { id = "c", tier = 6, inf = 0.9, sphere = "floran" } }
  t.check(R.capitalOf("apex", nil, list) == "a", "capital = highest tier x influence in the sphere")
  t.check(R.capitalOf("apex", "b", list) == "b", "configured capital_station wins")
  t.check(R.capitalOf("apex", "zz", list) == "a", "unknown configured capital falls back to the computed one")
end

-- ---------------------------------------------------------------------------------------------
-- 2) sila obrany, plan, cena (16.1 bod 3, 4)
-- ---------------------------------------------------------------------------------------------
local fenrir = { tier = 4, influence = 0.48, aggression = 3, at_war = true }
local d = R.defence(cfg, fenrir)
t.approx(d.d, 10.52, 0.01, "example 5.1: D = 10.5")
t.check(d.rows[1][1] == "tier" and d.rows[4][1] == "war" and #d.rows == 4, "reason rows: tier, influence, aggression, war")
local dg = R.defence(cfg, { tier = 4, influence = 0.48, aggression = 3, at_war = true, gang_strength = 0.93 })
t.approx(dg.d, 14.3, 0.05, "with a hired gang of strength 0.93: D = 14.3")
local db = R.defence(cfg, { tier = 4, influence = 0.48, aggression = 3, at_war = true, blockade_days = 5 })
t.approx(db.d, 6.85, 0.05, "five days of blockade: D = 6.8")
local dc = R.defence(cfg, { tier = 4, influence = 0.48, aggression = 3, capital = true })
t.approx(dc.d, 12.4 * 1.3, 0.05, "capital multiplies by 1.3")
local de = R.defence(cfg, { tier = 4, influence = 0.48, aggression = 3, emboldened = true })
t.approx(de.d, 12.4 * 1.15, 0.05, "emboldened multiplies by 1.15")
local plan = R.plan(cfg, d.d, 4, false)
t.check(plan.waves == 5 and plan.budget == 5 and plan.garrison == 4 and plan.hold_s == 210 and plan.limit_s == 840
  and not plan.commander, "example 5.2: 5 waves of 5, garrison 4, hold 210 s, limit 840 s, no commander")
t.check(R.plan(cfg, 0, 1, false).waves == 3 and R.plan(cfg, 40, 6, false).waves == 6, "waves clamp 3-6")
t.check(R.plan(cfg, 12, 4, false).commander and R.plan(cfg, 1, 1, true).commander, "commander from D 12 or at a capital")
t.check(R.waveBudget(cfg, 5, 2) == 8 and R.waveBudget(cfg, 5, 8) == 20 and R.waveBudget(cfg, 30, 1) == 12,
  "co-op wave budget: 2 players 7-8, 8 players capped at 20, alive cap 12 solo")
local cost = R.cost(cfg, 4, 2)
t.check(cost.total == 8400 and cost.drop == 6000 and cost.mercs == 2400 and R.cost(cfg, 4, 9).n == 4,
  "cost 4 x 1500 + 2 x 1200 = 8400, mercenaries capped at 4")

-- ---------------------------------------------------------------------------------------------
-- 3) drzanie bodu, nastupne body (16.1 bod 5, 13d)
-- ---------------------------------------------------------------------------------------------
do
  local h, st = R.holdStep(cfg, 0, 100, 1, 0, 10)
  t.check(math.abs(h - 0.1) < 1e-9 and st == "capturing", "hold grows with players and no defenders")
  h, st = R.holdStep(cfg, 0.5, 100, 1, 2, 10)
  t.check(h == 0.5 and st == "contested", "contested point does not move")
  h, st = R.holdStep(cfg, 0.02, 100, 0, 1, 10)
  t.check(h == 0 and st == "losing", "losing never goes below 0")
  h, st = R.holdStep(cfg, 0.4, 100, 0, 0, 10)
  t.check(h == 0.4 and st == "free", "empty point keeps its value (mercenaries do not count)")
  local anchors = { { 0, 0 }, { 100, 0 }, { 200, 0 } }
  t.check(R.pickSpawn(cfg, anchors, { { 10, 0 } }, function() return false end, 1) == 2,
    "anchor within 30 tiles of a player is skipped")
  t.check(R.pickSpawn(cfg, anchors, { { 150, 0 } }, function(a) return a[1] == 200 end, 3) == 1,
    "anchor with a free line of sight is skipped")
  t.check(R.pickSpawn(cfg, { { 0, 0 }, { 20, 0 } }, { { 0, 0 } }, nil, 1) == 2,
    "all anchors in sight: farthest one at least 15 tiles away")
  t.check(R.pickSpawn(cfg, { { 0, 0 }, { 10, 0 } }, { { 0, 0 } }, nil, 1) == nil, "nothing farther than 15: no spawn point")
end

-- ---------------------------------------------------------------------------------------------
-- 4) abstraktne dokoncenie (16.1 bod 6)
-- ---------------------------------------------------------------------------------------------
do
  local p, A, Drem = R.abstractChance(cfg, { hold = 0.6, mercs_alive = 2, d = 10.5, cleared = 3, waves = 5 })
  t.approx(A, 7.8, 1e-9, "A = 8 x 0.6 + 1.5 x 2 = 7.8")
  t.approx(Drem, 4.2, 1e-9, "D_rem = 10.5 x 0.4 = 4.2")
  t.approx(p, 0.77, 0.005, "example 5.7: 77 %")
  t.check(R.abstractChance(cfg, { hold = 0, d = 40, cleared = 0, waves = 5 }) == cfg.abstract.p_min
    and R.abstractChance(cfg, { hold = 1, mercs_alive = 4, d = 0, waves = 5 }) == cfg.abstract.p_max, "p clamped to p_min/p_max")
  local a1, u1 = R.abstractRoll("seed1", "as_3", 0.5)
  local a2, u2 = R.abstractRoll("seed1", "as_3", 0.5)
  local _, u3 = R.abstractRoll("seed2", "as_3", 0.5)
  t.check(a1 == a2 and u1 == u2 and u1 ~= u3, "abstract roll is deterministic per seed and assault")
  local hits, prev, same_step = 0, nil, 0
  for day = 1, 2000 do
    local u = R.unit("s", "revolt", "st2:" .. day)
    if u < 0.3 then hits = hits + 1 end
    if prev ~= nil and math.abs((u - prev) - 0.12) < 0.02 then same_step = same_step + 1 end
    prev = u
  end
  t.check(math.abs(hits / 2000 - 0.3) < 0.04 and same_step < 100, "daily rolls are uniform and not a progression ("
    .. hits .. "/2000 below 0.3)")
end

-- ---------------------------------------------------------------------------------------------
-- 5) nepokoje, vzbura (16.1 bod 9, 10)
-- ---------------------------------------------------------------------------------------------
do
  t.approx(R.u0(cfg, 0.48, false), 54, 1e-9, "U0 = 30 + 50 x 0.48 = 54")
  local delta, rows = R.unrestDelta(cfg, { garrison = 2, co_influence = 0.44, co_war = true, blockaded = true })
  t.approx(delta, -8.4, 1e-9, "example 5.4: dU = -8.4 per day")
  t.check(#rows == 5 and rows[1][1] == "decay", "unrest rows: decay, garrison, company, war, blockade")
  t.check(R.occupationDays(cfg, 54, 2, { co_influence = 0.44, co_war = true, blockaded = true }) == 5,
    "occupation ends on day 5 (54 -> 12)")
  local d0 = R.unrestDelta(cfg, { garrison = 0, co_influence = 0.44, co_war = true, blockaded = true })
  t.approx(d0, 1.6, 1e-9, "without garrison: +1.6 per day")
  t.check(R.occupationDays(cfg, 54, 0, { co_influence = 0.44, co_war = true, blockaded = true }) == nil,
    "without garrison the occupation never ends")
  local _, tr = R.unrestDelta(cfg, { tariff = 0.2 })
  t.check(tr[2][1] == "tariff" and tr[2][2] == 2 * 3, "tariff 20 %: three 5 % steps over 5 %")
  t.check(R.revoltChance(cfg, 59) == 0 and math.abs(R.revoltChance(cfg, 70) - 0.125) < 1e-9
    and R.revoltChance(cfg, 100) == 0.5, "p_revolt at 59/70/100")
  local ph, G, Rr = R.revoltHold(cfg, 2, 0, 70, 3)
  t.check(G == 8 and Rr == 8.5 and ph > 0.4 and ph < 0.5, "p_hold from G and R")
end

-- ---------------------------------------------------------------------------------------------
-- 6) reakcie a nasledky (16.1 bod 11)
-- ---------------------------------------------------------------------------------------------
do
  local facs = {
    { id = "floran", personality = "opportunist", at_war_with_target = true },
    { id = "hylotl", personality = "isolationist", neighbour = true },
    { id = "glitch", personality = "aggressor", neighbour = true },
    { id = "avian", personality = nil, neighbour = true },
    { id = "novakid", personality = "opportunist", neighbour = true, ratio = 0.5 },
    { id = "apex" },
  }
  local out = R.reactions(cfg, { target = "apex", factions = facs, capital_fall = true })
  local by = {}
  for _, e in ipairs(out) do by[e.faction or "more"] = e end
  t.check(by.floran.kind == "enemy_of_enemy" and by.floran.rep == 80 and by.floran.offer == "alliance" and by.floran.aggression == 1,
    "enemy of the enemy (opportunist): rep +80, alliance offer, capital fall aggression")
  t.check(by.hylotl.kind == "fear" and by.hylotl.fear ~= nil, "isolationist neighbour: fear")
  t.check(by.glitch.kind == "challenge" and by.avian.kind == "alarm", "aggressor challenge, no personality alarm")
  t.check(by.novakid.kind == "respect" and by.novakid.offer == "pact", "weak opportunist neighbour: respect and pact")
  t.check(by.apex == nil, "the target does not react to itself")
  local many = {}
  for i = 1, 9 do many[i] = { id = "f" .. i, neighbour = true } end
  local capped = R.reactions(cfg, { target = "apex", factions = many })
  t.check(#capped == cfg.reactions.max_reaction_events and capped[#capped].kind == "more"
    and capped[#capped].n == 9 - cfg.reactions.max_reaction_events + 1, "reaction cap merges the rest")
  local c = R.consequences(cfg, { influence = 0.48, co_influence = 0.20, capital = false })
  t.check(c.won.rep == -1000 and math.abs(c.won.u0 - 54) < 1e-9 and math.abs(c.won.co_after - 0.44) < 1e-9,
    "consequences preview: win -1000, U0 54, company 0.44")
  t.check(c.lost.aggression == 1 and c.lost.cooldown == 14 and c.retreat.cooldown == 10, "loss and retreat table 6.2")
  t.check(R.peacefulDays({ co = 0.2, threshold = 0.5, margin = 0.05, lead_days = 2 }) == 16, "peaceful path estimate")
end

-- ---------------------------------------------------------------------------------------------
-- 7) world: vyber NPC na uspatie, dennik, upratanie (16.1 bod 13b, 13c)
-- ---------------------------------------------------------------------------------------------
local function promise(result)
  return { finished = function() return true end, succeeded = function() return true end, result = function() return result end }
end
local function fakeWorld(opts)
  opts = opts or {}
  local w = { props = {}, npcs = {}, players = {}, next_id = 100, sent = {}, reports = {}, logs = {}, backups = 0,
    backup_state = opts.backup_state or "done", reply = { ok = true } }
  local env = {}
  env.log = function(m, l) w.logs[#w.logs + 1] = tostring(l) .. ": " .. m; log(m, l) end
  env.get = function(k) return util.deepCopy(w.props[k]) end
  env.set = function(k, v) w.props[k] = util.deepCopy(v) end
  env.has = function(path)
    if path == W.F64 then return not opts.no_f64 end
    if path == W.F66 then return not opts.no_f66 end
    return false
  end
  env.players = function() local ids = {} for id in pairs(w.players) do ids[#ids + 1] = id end table.sort(ids) return ids end
  env.uuid = function(id) return w.players[id] and w.players[id].uuid or nil end
  env.pos = function(id)
    local e = w.players[id] or w.npcs[id]
    return e and { e.pos[1], e.pos[2] } or nil
  end
  env.exists = function(id) return w.npcs[id] ~= nil end
  env.npcs = function(include_dormant)
    local out = {}
    for _, id in ipairs(util.sortedKeys(w.npcs)) do
      local n = w.npcs[id]
      if include_dormant or not n.dormant then out[#out + 1] = { id = id, type = n.type, pos = { n.pos[1], n.pos[2] } } end
    end
    return out
  end
  w.sleep_calls = 0
  env.sleep = function(ids, o)
    w.sleep_opts = o
    w.sleep_calls = w.sleep_calls + 1
    local ok, skipped = {}, {}
    for _, id in ipairs(ids) do
      if w.npcs[id] then w.npcs[id].dormant = o.tag ok[#ok + 1] = id else skipped[#skipped + 1] = { id, "not_found" } end
    end
    return { ok = ok, skipped = skipped }
  end
  -- frakcna straz (sb2_presence_npc): prijme iba NPC s presence skriptom
  env.enlist = function(id, info)
    local n = w.npcs[id]
    if n == nil or not n.presence then return nil end
    n.enlisted = util.deepCopy(info)
    return true
  end
  env.release = function(id, outcome)
    w.npcs[id].released = outcome
    w.npcs[id].enlisted = nil
    if outcome == "won" then w.npcs[id] = nil end
  end
  env.region_active = opts.region_active
  env.wake = function(ids)
    local ok = {}
    for _, id in ipairs(ids) do if w.npcs[id] and w.npcs[id].dormant then w.npcs[id].dormant = nil ok[#ok + 1] = id end end
    return { ok = ok, skipped = {} }
  end
  env.dormant = function(tag)
    local out = {}
    for _, id in ipairs(util.sortedKeys(w.npcs)) do if w.npcs[id].dormant == tag then out[#out + 1] = id end end
    return out
  end
  env.backup = function(tag)
    w.backups = w.backups + 1
    w.backup_tag = tag
    if opts.backup_fail then return nil, "disk full" end
    return 7
  end
  env.backup_status = function() return w.backup_state, w.backup_state == "done" and "backups/x_asl.world" or "io" end
  env.spawn = function(pos, species, npc_type, level, seed, params)
    w.next_id = w.next_id + 1
    w.npcs[w.next_id] = { type = npc_type, pos = { pos[1], pos[2] }, species = species, params = params, spawned = true }
    return w.next_id
  end
  env.resolve = function(p) return p end
  env.dismiss = function(id) w.npcs[id] = nil end
  env.line_clear = function() return false end
  env.send = function(id, name, args) w.sent[#w.sent + 1] = { id = id, name = name, args = util.deepCopy(args) } end
  env.report = function(name, args) w.reports[#w.reports + 1] = util.deepCopy(args) return promise(w.reply) end
  env.level = function() return 4 end
  env.clock = os.clock
  w.env = env
  function w:addNpc(ty, x, y)
    self.next_id = self.next_id + 1
    self.npcs[self.next_id] = { type = ty, pos = { x or 0, y or 0 }, presence = ty:sub(1, 12) == "sb2_faction_" or nil }
    return self.next_id
  end
  function w:lastReport(kind, phase)
    for i = #self.reports, 1, -1 do
      local r = self.reports[i]
      if r.kind == kind and (phase == nil or r.phase == phase) then return r end
    end
    return nil
  end
  return w
end

do
  local sleep, gone, snap, enlist = W.selectDormant(cfg, { { id = 1, type = "villager" }, { id = 2, type = "sb2_faction_guard" },
    { id = 3, type = "crewmemberengineer" }, { id = 4, type = "sb2_defender_trooper" }, { id = 5, type = "villager" },
    { id = 6, type = "sb2_assault_merc" }, { id = 7, type = "sb2_faction_official" }, { id = 8, type = "sb2_customs_officer" } })
  t.check(#sleep == 3 and sleep[1] == 1 and sleep[2] == 5 and sleep[3] == 8 and #gone == 0 and snap.villager == 2,
    "keep_types and crew stay awake, station NPCs and the customs officer sleep")
  t.check(#enlist == 2 and enlist[1] == 2 and enlist[2] == 7, "faction guard and official are enlisted, not slept")
  local c2 = util.deepCopy(cfg); c2.field.dormancy.despawn_types = { "sb2_faction_official" }
  local _, g2 = W.selectDormant(c2, { { id = 9, type = "sb2_faction_official" } })
  t.check(#g2 == 1 and g2[1] == 9, "despawn_types are dismissed instead of slept")
  local miss = W.compareSnapshot({ villager = 2, merchant = 1 }, { villager = 2 })
  t.check(#miss == 1 and miss[1].type == "merchant" and miss[1].missing == 1, "snapshot compare finds a missing merchant")
  t.check(W.engineReason(cfg, function() return false end) == "no_dormancy"
    and W.engineReason(cfg, function(p) return p == W.F64 end) == "no_backup"
    and W.engineReason(cfg, function() return true end) == nil, "engine feature detect: F64 then F66")
  t.check(W.backupTag("as_12") == "asl_as_12" and W.tagFor("as_12") == "sb2_asl_as_12", "backup and dormancy tags")
  -- dennik
  local w = fakeWorld()
  t.check(W.cleanupOnInit(w.env, cfg) == nil, "no journal: nothing to clean")
  w.props[W.JOURNAL] = { v = 99, assault_id = "as_1", state = "running" }
  t.check(W.cleanupOnInit(w.env, cfg) == nil and logged("unknown shape (bad_version)"), "unknown journal version is refused and logged")
  local a = w:addNpc("villager", 5)
  local sp = w:addNpc("sb2_defender_trooper", 6)
  w.npcs[a].dormant = "sb2_asl_as_1"
  local j = W.newJournal("as_1", 0)
  j.state, j.dormant, j.spawned, j.snapshot = "running", { a }, { sp }, { villager = 1, merchant = 1 }
  w.props[W.JOURNAL] = j
  w.props[W.ACTIVE] = { assault_id = "as_1" }
  local rep = W.cleanupOnInit(w.env, cfg)
  t.check(rep.done and rep.despawned == 1 and rep.woken == 1 and w.npcs[sp] == nil and not w.npcs[a].dormant,
    "cleanup after a crash: spawned dismissed, slept woken")
  -- review 5: pri init sveta este nie su nacitane sektory -> snimka sa porovna az neskor
  t.check(rep.deferred and #rep.missing == 0 and not logged("sb2_asl_npc_missing assault=as_1")
    and w.props[W.JOURNAL].compare_pending == true, "world init: snapshot check deferred, no false missing error")
  local miss0 = W.compareDeferred(w.env, cfg)
  t.check(#miss0 == 1 and logged("sb2_asl_npc_missing assault=as_1 type=merchant") and not w.props[W.JOURNAL].compare_pending,
    "deferred check later logs the missing NPC type")
  t.check(W.compareDeferred(w.env, cfg) == nil, "deferred check runs once")
  t.check(w.props[W.JOURNAL].state == "closed" and w.props[W.ACTIVE] == nil, "journal closed, active flag removed")
  local again = W.cleanup(w.env, cfg, w.props[W.JOURNAL], "again")
  t.check(not again.done and W.cleanupOnInit(w.env, cfg) == nil, "cleanup is idempotent")
end

-- ---------------------------------------------------------------------------------------------
-- 8) director s falosnym svetom (16.1 bod 12, 13, per-tick cena)
-- ---------------------------------------------------------------------------------------------
local FIELD = { v = 1, verdict = "station", point = { 100, 50 }, point_kind = "sb2_market",
  anchors = { { 40, 50 }, { 160, 50 }, { 100, 90 }, { 60, 20 } } }
local function beginArgs(extra)
  local a = { assault_id = "as_1", token = "tok", seed = "s", joined = { "uA" },
    spec = { d = 10.5, waves = 3, budget = 4, garrison = 2, hold_s = 20, limit_s = 600, commander = true, mercs = 2,
      races = { "apex" }, faction = "apex", station_name = "Fenrir Hub" } }
  for k, v in pairs(extra or {}) do a[k] = v end
  return a
end
local function stepDirector(dir, seconds, each)
  local n = math.floor(seconds * 10 + 0.5)
  for _ = 1, n do
    if each then each() end
    if not dir:update(0.1) then return false end
  end
  return true
end
do
  local w = fakeWorld({ no_f64 = true })
  local dnil, why = W.newDirector(w.env, cfg, beginArgs(), FIELD)
  t.check(dnil == nil and why == "no_dormancy", "director refuses without F64")
  w = fakeWorld({ no_f66 = true })
  dnil, why = W.newDirector(w.env, cfg, beginArgs(), FIELD)
  t.check(dnil == nil and why == "no_backup", "director refuses without F66")
  w = fakeWorld()
  dnil, why = W.newDirector(w.env, cfg, beginArgs(), { v = 1, verdict = "instance", reason = "open_space" })
  t.check(dnil == nil and why == "open_space", "director refuses an unsuitable battlefield with its reason")
  -- zlyhana zaloha pri starte
  w = fakeWorld({ backup_fail = true })
  w.players[1] = { uuid = "uA", pos = { 100, 50 } }
  local d1 = W.newDirector(w.env, cfg, beginArgs(), FIELD)
  local ok = d1:start()
  local ab = w:lastReport("countdown", "aborted")
  t.check(not ok and ab ~= nil and ab.reason:find("backup_failed", 1, true) and ab.token == "tok",
    "backup that cannot start: aborted report, nothing slept")
  -- zaloha zlyha pocas odpoctu
  w = fakeWorld({ backup_state = "pending" })
  w.players[1] = { uuid = "uA", pos = { 100, 50 } }
  local v1 = w:addNpc("villager", 90)
  local d2 = W.newDirector(w.env, cfg, beginArgs(), FIELD)
  t.check(d2:start() and d2.countdown == cfg.field.countdown_participants_only_seconds, "participants only: 20 s countdown")
  stepDirector(d2, 2)
  w.backup_state = "failed"
  stepDirector(d2, 2)
  t.check(w:lastReport("countdown", "aborted") ~= nil and d2.phase == "done" and not w.npcs[v1].dormant
    and w.props[W.JOURNAL].state == "closed", "backup failed in the countdown: abort, no NPC slept, journal closed")
  -- plny boj
  w = fakeWorld()
  w.players[1] = { uuid = "uA", pos = { 100, 50 } }
  w.players[2] = { uuid = "uZ", pos = { 300, 50 } }
  local villager = w:addNpc("villager", 90, 50)
  local guard = w:addNpc("sb2_faction_guard", 30, 50)
  local crew = w:addNpc("crewmembertailor", 20)
  local dir = W.newDirector(w.env, cfg, beginArgs(), FIELD)
  t.check(dir.countdown == cfg.field.countdown_seconds, "a non-joined player on the world: 60 s countdown")
  t.check(dir:start() and w.backup_tag == "asl_as_1" and w.props[W.JOURNAL].state == "countdown"
    and w.props[W.ACTIVE].assault_id == "as_1", "start: journal, active flag and backup")
  t.check(w:lastReport("countdown", "started").seconds == 60, "countdown started report")
  stepDirector(dir, 30)
  local hud_msgs = 0
  for _, s in ipairs(w.sent) do if s.name == W.HUD_MESSAGE then hud_msgs = hud_msgs + 1 end end
  t.check(hud_msgs >= 50 and w.sent[1].args.countdown ~= nil, "HUD sent each second to every player on the world")
  stepDirector(dir, 31)
  t.check(w.npcs[villager].dormant == "sb2_asl_as_1" and not w.npcs[guard].dormant and not w.npcs[crew].dormant,
    "countdown end: station NPCs sleep, the faction guard and the player crew stay awake")
  local en = w.npcs[guard].enlisted
  t.check(en ~= nil and en.role == "guard" and en.point[1] == 100 and en.health_mult == cfg.npcs.health_mult.guard
    and en.faction == "apex" and dir.units[1].id == guard and dir.units[1].enlisted, "faction guard joins the defenders at the point")
  t.check(w.props[W.JOURNAL].enlisted[1] == guard and w.props[W.JOURNAL].snapshot.villager == 1
    and w.props[W.JOURNAL].snap_rect ~= nil, "journal: enlisted guard, snapshot of the battlefield")
  t.check(w.sleep_opts.hidden == true and w.sleep_opts.wakeAfter == 1200, "sleep is hidden with wakeAfter = limit + margin")
  local run = w:lastReport("countdown", "running")
  t.check(run ~= nil and run.dormant_n == 1 and run.backup == "backups/x_asl.world", "running report with backup path")
  local spawned_garrison, mercs = 0, 0
  for _, n in pairs(w.npcs) do
    if n.spawned and n.params.scriptConfig.sb2_assault.team == "defender" then spawned_garrison = spawned_garrison + 1 end
    if n.type == "sb2_assault_merc" then mercs = mercs + 1 end
  end
  t.check(spawned_garrison == 1 and mercs == 2, "point garrison 2 = faction guard + 1 spawned, 2 mercenaries")
  -- join: druhy hrac
  dir:join("uZ")
  t.check(dir.joined.uZ == true, "host-verified join adds a player")
  -- boj: kazdu sekundu zabijeme obrancov; hraci stoja na bode
  local function killDefenders()
    for id, n in pairs(w.npcs) do
      if n.spawned and n.params.scriptConfig.sb2_assault.team == "defender" then w.npcs[id] = nil end
    end
  end
  w.players[2].pos = { 102, 50 }
  stepDirector(dir, 31, killDefenders)   -- brifing 30 s
  local t0 = os.clock()
  local ticks = 0
  local alive = true
  local guard_n = 0
  while alive and dir.phase ~= "done" and guard_n < 20000 do
    guard_n = guard_n + 1
    if guard_n % 10 == 0 then killDefenders() end
    ticks = ticks + 1
    alive = dir:update(1 / 60)
  end
  local per_tick_ms = (os.clock() - t0) * 1000 / math.max(1, ticks)
  local res = w:lastReport("result")
  t.check(res ~= nil and res.outcome == "won" and res.hold == 1 and res.result_id == "as_1:won" and res.waves_total == 3,
    "point held: won result with id and token")
  t.check(res.elapsed >= 20 and res.waves_cleared >= 1, "result after at least hold_s of running time")
  t.check(w.props[W.JOURNAL].state == "closed" and not w.npcs[villager].dormant and w.npcs[guard] == nil,
    "won: cleanup wakes the station, the faction guard leaves (company takes over)")
  local left = 0
  for _, n in pairs(w.npcs) do if n.spawned then left = left + 1 end end
  t.check(left == 0, "won: all spawned NPCs dismissed")
  t.check(per_tick_ms < 1.0, string.format("director per-tick cost %.4f ms over %d ticks (< 1 ms)", per_tick_ms, ticks))
  print(string.format("[bench] assault director: %.4f ms per tick (%d ticks, 2 players, waves of 4)", per_tick_ms, ticks))
  -- ucastnici bez min_presence (60 s) sa neposlu
  t.check(type(res.participants) == "table", "participants listed")
end
do
  -- hraci odidu: pauza, progress empty; navrat pokracuje
  local w = fakeWorld()
  w.players[1] = { uuid = "uA", pos = { 100, 50 } }
  local dir = W.newDirector(w.env, cfg, beginArgs({ countdown_s = 1 }), FIELD)
  dir:start()
  stepDirector(dir, 2)
  stepDirector(dir, 31)
  t.check(dir.phase == "running", "briefing over")
  local e0 = dir.elapsed
  w.players[1] = nil
  stepDirector(dir, 5)
  local pr = w:lastReport("progress")
  t.check(dir.empty and pr ~= nil and pr.empty == true and dir.elapsed <= e0 + 1.01, "all players gone: paused, empty progress report")
  w.players[1] = { uuid = "uA", pos = { 100, 50 } }
  stepDirector(dir, 3)
  t.check(not dir.empty and w:lastReport("progress").empty == false, "player back: battle continues")
  -- host prikaz: ustup -> vyhostenie a upratanie
  dir:stop("retreated")
  t.check(dir.phase == "expel", "host stop: expel phase")
  stepDirector(dir, cfg.field.expel_seconds + 1)
  t.check(dir.phase == "done" and w.props[W.JOURNAL].state == "closed", "after expel the world is cleaned up")
  -- obnova (resume) nerobi novu zalohu
  local w2 = fakeWorld()
  w2.players[1] = { uuid = "uA", pos = { 100, 50 } }
  local rd = W.newDirector(w2.env, cfg, beginArgs({ resume = { wave = 2, cleared = 1, hold = 0.4, elapsed = 100 } }), FIELD)
  t.check(rd.countdown == cfg.battle.resume_countdown_seconds and rd.hold == 0.4 and rd.cleared == 1, "resume keeps progress")
  rd:start()
  t.check(w2.backups == 0, "resume does not take a second backup")
end

-- ---------------------------------------------------------------------------------------------
-- 9) player script a view
-- ---------------------------------------------------------------------------------------------
do
  local opened = 0
  local function open() opened = opened + 1 end
  t.check(not P.onHud({ assault_id = "as_1", phase = "expel" }, open) and opened == 0, "HUD in expel does not open the pane")
  t.check(P.onHud({ assault_id = "as_1", phase = "countdown" }, open) and opened == 1, "first countdown HUD opens the pane")
  t.check(not P.onHud({ assault_id = "as_1", phase = "running" }, open) and opened == 1, "the pane opens once per assault")
  t.check(P.lastHud().phase == "running", "last HUD kept for the pane")
end

-- ---------------------------------------------------------------------------------------------
-- 10) universe host
-- ---------------------------------------------------------------------------------------------
local ctx = ed.buildContext({ log = log })
local fcfg = ctx.factions
local pcfg = pcfg_m.load()

local function fakeCompany()
  local members = { uA = true, uB = true }
  local api = {
    exists = function(s) return s.founded == true end,
    id = function() return CO end,
    realId = function(s) return s.id or "co_1" end,
    name = function() return "Stardust" end,
    members = function() return { "uA", "uB" } end,
    isMember = function(_, uuid) return members[uuid] == true end,
  }
  local host = { state = { founded = true, balances = { pool = 50000 } }, balance = 50000, refs = {}, book = {} }
  local function book(self, sign, amount, kind, ref)
    if type(amount) ~= "number" or amount < 1 or amount ~= math.floor(amount) or #ref > 96 then return false, "bad_request" end
    local key = kind .. "|" .. ref
    if self.refs[key] ~= nil then
      if self.refs[key] ~= sign * amount then return false, "ref_conflict" end
      return true, nil, "duplicate"
    end
    if self.balance + sign * amount < 0 then return false, "insufficient" end
    self.refs[key] = sign * amount
    self.balance = self.balance + sign * amount
    self.state.balances.pool = self.balance
    self.book[#self.book + 1] = { amount = sign * amount, kind = kind, ref = ref }
    return true
  end
  function host:getState() return self.state end
  function host:credit(x, kind, ref) return book(self, 1, x, kind, ref) end
  function host:debit(x, kind, ref) return book(self, -1, x, kind, ref) end
  return api, host
end
local function fakeRep()
  local r = { state = { players = { uA = { race = "human" }, uB = { race = "floran" } } }, v = {}, seen = {}, calls = {} }
  function r:external(_, _, _, a)
    if a.id ~= nil and self.seen[a.id] then return 0 end
    if a.id ~= nil then self.seen[a.id] = true end
    local k = a.uuid .. "|" .. a.faction
    self.v[k] = (self.v[k] or 0) + a.delta
    self.calls[#self.calls + 1] = util.deepCopy(a)
    return a.delta
  end
  function r:standing(uuid, f) return self.v[uuid .. "|" .. f] or 0 end
  function r:groupStanding(uuids, f)
    local m = nil
    for _, u in ipairs(uuids) do local s = self:standing(u, f) if m == nil or s < m then m = s end end
    return m
  end
  return r
end
local function newLog()
  local l = elog_m.new({ backend = storage.newMemoryBackend(), types = elog_m.loadTypes(), cfg = elog_m.loadConfig(),
    limits = elog_m.loadConfig().own, mode = "own", log = log, strict = true })
  l:open("uid")
  return l
end
local function world()
  local universe = tflow.newUniverse("seed1", 0)
  local faction = ed.newFactionState(0, ctx)
  local races = { "apex", "apex", "floran", "floran", "human", "human", "hylotl", "apex" }
  for i = 1, 8 do
    ed.registerStation(universe, faction, "st" .. i, { world_coords = { i * 3, 0, 0 }, home_race = races[i],
      exports = { "ore" }, display_name = "Station " .. i }, ctx)
  end
  return universe, faction
end
local function records(elog)
  local seen = {}
  local q = elog:query({ limit = 300 })
  for _, r in ipairs(q.records or q) do seen[r.t] = (seen[r.t] or 0) + 1 end
  return seen
end

local function setup(opts)
  opts = opts or {}
  local G = { now = 1000, sent = {}, elog = newLog(), rep = fakeRep(), inner = opts.inner or storage.newMemoryBackend() }
  G.api, G.company = fakeCompany()
  G.power = phost_m.new({ inner = storage.newMemoryBackend(), cfg = pcfg, factions = fcfg, chain_rules = ctx.chain_rules,
    log = log, company_api = G.api, get_log = function() return G.elog end, get_contracts = function() return nil end,
    get_company_host = function() return G.company end, categories = ctx.tags.tracked_fu_tags,
    base_price = function() return 40 end, rep_ok = function() return true end })
  G.power:init()
  G.power.state.tiers_known.st2 = 4
  local tok = 0
  G.host = H.new({ inner = G.inner, cfg = opts.cfg, factions = fcfg, log = log, get_log = function() return G.elog end,
    get_power = function() return G.power end, get_reputation = function() return G.rep end,
    get_company = function() return G.company end, categories = ctx.tags.tracked_fu_tags,
    clock = function() return G.now end, make_token = function()
      if G.token_error then G.token_error = nil error("token source broken") end
      tok = tok + 1 return "tok" .. tok end,
    send_world = function(wid, name, args)
      G.sent[#G.sent + 1] = { world = wid, name = name, args = util.deepCopy(args) }
      if G.world_reply ~= nil and name == "sb2.asl.begin" then return G.world_reply end
      return true
    end,
    world_active = function() return opts.world_active ~= false end,
    list_backups = opts.backups and function() return util.deepCopy(G.backups) end or nil,
    delete_backup = opts.backups and function(f) G.deleted[#G.deleted + 1] = f return true end or nil })
  G.ok = G.host:init()
  G.u, G.f = world()
  -- Apex drzi st2 so 48 %, vojna Apex - Floran, agresia 3
  G.f.influence.st2 = { apex = 0.48, floran = 0.12, [CO] = 0.20 }
  -- hlavna stanica Apexu je st1 (tier 6, 90 %), st2 nie je hlavna
  G.f.influence.st1 = { apex = 0.9 }
  G.power.state.tiers_known.st1 = 6
  G.f.factions.apex.aggression = 3
  G.f.factions.apex.at_war_with = "floran"
  G.f.factions.floran.at_war_with = "apex"
  G.c = ed.buildContext({ log = log })
  G.c.power, G.c.assault = G.power, G.host
  G.day = 20
  function G:call(method, args) return self.host[method](self.host, self.u, self.f, self.day, args) end
  function G:last(name)
    for i = #self.sent, 1, -1 do if self.sent[i].name == name then return self.sent[i] end end
    return nil
  end
  function G:field(caps)
    return self:call("report", { v = 1, kind = "field", station_id = "st2", caps = caps or { f64 = true, f66 = true },
      field = { verdict = "station", point_kind = "sb2_market", anchors = { { 1, 1 }, { 2, 2 }, { 3, 3 } } } })
  end
  function G:runDay() self.day = self.day + 1 ed.universeDay(self.u, self.f, self.day, self.c) end
  G.deleted, G.backups = {}, {}
  -- utok na st2 az po `running` (vracia aktivny zaznam)
  function G:running(mercs)
    self:field()
    local pv = self:call("preview", { uuid = "uA", world_id = "st2", mercs = mercs or 0 })
    local st = self:call("start", { uuid = "uA", op_id = "run" .. self.now, world_id = "st2", mercs = mercs or 0,
      preview_seq = pv.seq, confirm_war = true })
    local a = self.host.state.active
    if not st.ok or a == nil then return nil, st end
    self:call("report", { v = 1, kind = "countdown", phase = "started", assault_id = a.id, token = a.token, seconds = 5 })
    self:call("report", { v = 1, kind = "countdown", phase = "running", assault_id = a.id, token = a.token })
    return a, st
  end
  return G
end

do
  local G = setup()
  t.check(G.ok and G.host:isEnabled(), "assault host runs")
  t.check(fstate.sphereOwner(G.f, "st2", fcfg) == "apex", "test station st2 belongs to Apex")
  -- karta pred prieskumom
  local pv = G:call("preview", { uuid = "uA", world_id = "st2", mercs = 2 })
  t.check(pv.ok and pv.field.mode == "unknown" and pv.field.pending and not pv.start_ok, "first preview: battlefield not surveyed")
  local sv = G:last("sb2.asl.survey")
  t.check(sv ~= nil and sv.world == "st2" and sv.args.station_id == "st2", "survey requested from the station world")
  t.approx(pv.defence.d, 10.52, 0.01, "card defence = example 5.1 (tier 4 from the terminal)")
  t.check(pv.cost.total == 8400 and pv.battle.waves == 5 and pv.war_declaration == true and pv.war ~= nil,
    "card: cost 8400, 5 waves, war declaration (reputation 0)")
  t.check(pv.station.owner == "apex" and #pv.reactions >= 1, "card names the owner and the expected reactions")
  -- chybajuci engine riadok z prieskumu
  G:field({ f64 = false, f66 = true })
  pv = G:call("preview", { uuid = "uA", world_id = "st2", mercs = 2 })
  t.check(pv.field.mode == "refused" and pv.field.reason == "no_dormancy" and not pv.start_ok, "world without F64: refused on the card")
  local st = G:call("start", { uuid = "uA", op_id = "op1", world_id = "st2", mercs = 2, preview_seq = pv.seq, confirm_war = true })
  t.check(not st.ok and st.reason == "field" and st.detail == "no_dormancy" and G.company.balance == 50000, tostring(st.reason) .. " " .. tostring(st.pre) .. " " .. tostring(st.detail) .. " " ..
    "start refused without F64, nothing paid")
  G:field()
  pv = G:call("preview", { uuid = "uA", world_id = "st2", mercs = 2 })
  t.check(pv.field.mode == "station" and pv.start_ok, "surveyed station: start allowed (" .. tostring(pv.first) .. " " .. tostring(pv.field.mode) .. " " .. tostring(pv.field.reason) .. ")")
  -- anti-exploit pri starte
  st = G:call("start", { uuid = "uA", op_id = "op2", world_id = "st2", mercs = 2, preview_seq = "x", confirm_war = true })
  t.check(not st.ok and st.reason == "odds_changed" and st.preview ~= nil, "stale preview sequence: odds_changed with a new card")
  st = G:call("start", { uuid = "uA", op_id = "op3", world_id = "st2", mercs = 2, preview_seq = pv.seq })
  t.check(not st.ok and st.reason == "confirm_war", "war declaration needs a confirmation")
  st = G:call("start", { uuid = "guest", op_id = "op4", world_id = "st2", mercs = 2, preview_seq = pv.seq, confirm_war = true })
  t.check(not st.ok and st.pre == "P1", "non-member cannot start")
  st = G:call("start", { uuid = "uA", op_id = "op5", world_id = "st2", mercs = 2, preview_seq = pv.seq, confirm_war = true })
  t.check(st.ok and st.assault_id == "as_1", "assault starts")
  t.check(G.company.balance == 50000 - 8400 and G.company.book[1].kind == "assault_cost" and G.company.book[2].kind == "assault_mercs",
    "company pays 6000 drop + 2400 mercenaries through the ledger")
  local again = G:call("start", { uuid = "uA", op_id = "op5", world_id = "st2", mercs = 2, preview_seq = pv.seq, confirm_war = true })
  t.check(again.ok and again.assault_id == "as_1" and G.company.balance == 50000 - 8400, "same op_id: same reply, no second payment")
  local busy = G:call("start", { uuid = "uB", op_id = "op6", world_id = "st2", mercs = 0, preview_seq = pv.seq, confirm_war = true })
  t.check(not busy.ok, "second assault refused while one runs")
  t.check(G.power:stanceOf("apex").war ~= nil and G.power:stanceOf("apex").grievance >= 0.8, "war declared: co_war, grievance 0.8")
  t.check(G.rep:standing("uA", "apex") == -300 and G.rep:standing("uB", "apex") == -300, "members' reputation drops to -300")
  local begin = G:last("sb2.asl.begin")
  t.check(begin ~= nil and begin.args.token == "tok1" and begin.args.spec.waves == 5 and begin.args.joined[1] == "uA",
    "begin sent to the station world with token and battle spec")
  local a = G.host.state.active
  t.check(a.state == "preparing" and a.cost_paid == 8400, "active record preparing")
  -- reporty
  t.check(G:call("report", { v = 1, kind = "countdown", phase = "started", assault_id = "as_1", token = "bad" }).reason == "bad_token",
    "report with a bad token refused")
  t.check(G:call("report", { v = 1, kind = "countdown", phase = "started", assault_id = "as_1", token = "tok1", seconds = 20 }).ok
    and a.state == "countdown", "countdown started")
  G:call("report", { v = 1, kind = "countdown", phase = "running", assault_id = "as_1", token = "tok1", dormant_n = 7, backup = "b.world" })
  t.check(a.state == "running" and a.field.backup == "b.world", "running with the backup path")
  -- check-in a vysledok
  t.check(G:call("checkin", { uuid = "uB", assault_id = "as_1" }).ok and G:last("sb2.asl.join").args.uuid == "uB",
    "second member checks in, world told")
  t.check(G:call("checkin", { uuid = "uC", assault_id = "as_1", client_world = "other" }).reason == "wrong_system",
    "check-in from another world refused")
  G:call("report", { v = 1, kind = "progress", assault_id = "as_1", token = "tok1", wave = 3, cleared = 2, hold = 0.5,
    mercs_alive = 2, elapsed = 100 })
  local bad = { v = 1, kind = "result", assault_id = "as_1", token = "tok1", result_id = "as_1:won", outcome = "won",
    hold = 1, waves_cleared = 5, participants = { "uA", "uX" }, elapsed = 300 }
  t.check(G:call("report", bad).reason == "participant_without_checkin", "participant without check-in refused")
  bad.participants, bad.hold = { "uA" }, 1.5
  t.check(G:call("report", bad).reason == "bad_hold", "hold > 1 refused")
  bad.hold, bad.elapsed = 1, 30
  t.check(G:call("report", bad).reason == "too_fast", "win faster than hold_s refused")
  bad.elapsed = 300
  t.check(G:call("report", bad).ok and G.host.state.active == nil, "valid win resolves the assault")
  t.check(G:call("report", bad).duplicate == true, "the same result twice is a duplicate")
  -- vyhra: nasledky
  t.check(G.power:ownerOf("st2") == CO and G.power:stationInfo("st2").status == "occupied", "won: station occupied by the company at once")
  t.check(fstate.sphereOwner(G.f, "st2", fcfg) == nil and G.f.power_owned.st2, "FIS sees the company as owner")
  local occ = G.host.state.occupations.st2
  t.check(occ ~= nil and math.abs(occ.u - 54) < 1e-9 and occ.from_faction == "apex", "occupation with U0 54")
  t.check(G.rep:standing("uA", "apex") == -1300 and G.rep:standing("uB", "apex") == -1300, "reputation -1000 for the members")
  t.check(G.host.state.cooldowns.stations.st2 == 20 + 14 and G.host.state.cooldowns.galaxy_next_day == 23, "cooldowns set")
  t.check(G.power:stanceOf("apex").grievance >= 1 - 1e-9, "grievance 1.0 after a lost station")
  local ev = records(G.elog)
  t.check(ev["assault.war_declared"] == 1 and ev["assault.started"] == 1 and ev["assault.won"] == 1
    and ev["assault.occupation_started"] == 1, "event log: war, started, won, occupation")
  t.check(G.host:save() and G.inner.load(S.KEY).schema_version == 1, "state saved")
  -- denny krok: prevod vplyvu, cenovy event, reakcie
  local co_before = G.f.influence.st2[CO]
  G:runDay()
  t.approx(G.f.influence.st2[CO] - co_before, 0.24, 0.02, "day step: seized influence 0.24 moves to the company")
  local price = nil
  for _, e in ipairs(G.u.station_event_inbox.st2 or {}) do if e.label == H.PRICE_BATTLE then price = e end end
  t.check(price ~= nil and math.abs(price.magnitude - 0.2) < 1e-9 and price.reason.key == "reason.assault_battle",
    "battle price event in the station inbox")
  local co_after = G.f.influence.st2[CO]
  G.host.state.pending_external[#G.host.state.pending_external + 1] = { id = "assault:as_1:seize", station_id = "st2",
    deltas = { { "apex", -0.24 }, { CO, 0.24 } } }
  G:runDay()
  t.check(math.abs(G.f.influence.st2[CO] - co_after) < 0.05, "the same external id is applied once (FIS dedupe)")
  t.check(records(G.elog)["faction.co_assault_reaction"] ~= nil, "faction reactions after the win")
  -- posadka a nepokoje
  local gr = G:call("garrison", { uuid = "uA", station_id = "st2", level = 3 })
  t.check(gr.ok and gr.px_per_day == 3 * 80 * 4, "garrison 3 costs 960 px per day at tier 4")
  t.check(G:call("garrison", { uuid = "guest", station_id = "st2", level = 1 }).reason == "not_member", "garrison for members only")
  local u_before = G.host.state.occupations.st2.u
  G:runDay()
  local paid_in_day = false
  for _, b in ipairs(G.company.book) do if b.kind == "garrison" then paid_in_day = true end end
  G.host:tick(G.u, G.f, G.day, G.now)
  local gpaid = nil
  for _, b in ipairs(G.company.book) do if b.kind == "garrison" then gpaid = b end end
  t.check(G.host.state.occupations.st2.u < u_before and not paid_in_day and gpaid ~= nil and gpaid.amount == -960,
    "garrison lowers unrest and is paid in the main-thread tick, not in the day step")
  local status = G:call("status", { uuid = "uA" })
  t.check(status.ok and status.occupations[1].station_id == "st2" and #status.occupations[1].rows >= 2, "status lists the occupation with rows")
  local lines = V.occupations(function(k, ...) return k .. "|" .. table.concat({ ... }, ",") end, status)
  t.check(#lines >= 2 and lines[1]:find("assault.occ.line", 1, true), "occupation view lines")
  -- koniec okupacie
  G:call("command", { uuid = "uA", admin = true, words = { "unrest", "1", "st2" } })
  G:runDay()
  t.check(G.host.state.occupations.st2 == nil and G.power:stationInfo("st2").status == "owned"
    and G.power:stationInfo("st2").consolidated_until ~= nil, "unrest <= 20 ends the occupation, consolidation starts")
  -- vzbura na novej okupacii
  G.host.state.occupations.st2 = { since = G.day, from_faction = "apex", u = 100, garrison = 0, u_log = {} }
  G.power.state.stations.st2.status = "occupied"
  local lost_day = nil
  for _ = 1, 12 do
    G:runDay()
    if G.host.state.occupations.st2 == nil then lost_day = G.day break end
  end
  local e2 = records(G.elog)
  t.check(lost_day ~= nil and e2["assault.revolt_succeeded"] == 1 and G.power:ownerOf("st2") == nil,
    "revolt without garrison eventually succeeds and the station returns")
  t.check(G.host.state.cooldowns.stations.st2 >= lost_day, "lost station gets a cooldown")
end

do
  -- prehra, ustup, abstraktne dokoncenie, refund, expired
  local G = setup()
  G.rep.v["uA|apex"], G.rep.v["uB|apex"] = -500, -500
  G:field()
  local function start(op, mercs)
    local pv = G:call("preview", { uuid = "uA", world_id = "st2", mercs = mercs or 0 })
    return G:call("start", { uuid = "uA", op_id = op, world_id = "st2", mercs = mercs or 0, preview_seq = pv.seq }), pv
  end
  local s1, pv1 = start("o1", 0)
  t.check(s1.ok and not pv1.war_declaration, "hostile reputation: no war declaration needed")
  local a = G.host.state.active
  -- zaloha zlyhala -> abort s vratenim ceny
  G:call("report", { v = 1, kind = "countdown", phase = "started", assault_id = a.id, token = a.token })
  G:call("report", { v = 1, kind = "countdown", phase = "aborted", assault_id = a.id, token = a.token, reason = "backup_failed: io" })
  t.check(G.host.state.active == nil and G.company.balance == 50000 and G.company.book[#G.company.book].kind == "assault_refund",
    "failed backup: aborted and refunded (the only refund)")
  t.check(records(G.elog)["assault.aborted"] == 1 and G.host.state.history[1].result == "aborted", "abort logged")
  -- preparing bez sveta -> expired, bez vratenia
  G:call("command", { uuid = "uA", admin = true, words = { "reset" } })
  local s2 = start("o2", 0)
  t.check(s2.ok, "second assault after reset")
  G.now = G.now + cfg.battle.prepare_timeout_seconds + 1
  G.host:tick(G.u, G.f, G.day, G.now)
  t.check(G.host.state.active == nil and G.host.state.history[2].result == "expired" and G.company.balance == 50000 - 6000,
    "world never answered: expired, cost kept")
  -- prehra
  G:call("command", { uuid = "uA", admin = true, words = { "reset" } })
  local s3 = start("o3", 0)
  a = G.host.state.active
  G:call("report", { v = 1, kind = "countdown", phase = "running", assault_id = a.id, token = a.token })
  t.check(G:call("report", { v = 1, kind = "result", assault_id = a.id, token = a.token, result_id = a.id .. ":lost",
    outcome = "lost", hold = 0.3, waves_cleared = 2, participants = { "uA" }, elapsed = 800 }).ok, "lost result accepted")
  t.check(s3.ok and G.host.state.emboldened.st2 and G.host.state.emboldened.st2.faction == "apex"
    and G.rep:standing("uA", "apex") == -700 and G.host.state.cooldowns.stations.st2 == G.day + 14, "loss: emboldened, -200 reputation, 14 days")
  local ext = G.host.state.pending_external[#G.host.state.pending_external]
  t.check(ext.id == a.id:gsub("^", "assault:") .. ":lost" and ext.aggression[1][2] == 1, "loss external: aggression +1, influence changes")
  G:runDay()
  local emb = G:call("preview", { uuid = "uA", world_id = "st2", mercs = 0 })
  local has_emb = false
  for _, r in ipairs(emb.defence.rows) do if r[1] == "emboldened" then has_emb = true end end
  t.check(has_emb and (emb.first == "P7" or emb.first == "P8") and emb.pre[8][2] == false, "emboldened row on the card, station cooldown blocks")
  -- ustup (retreat) a abstraktne dokoncenie na inej stanici: admin reset cooldownov
  G:call("command", { uuid = "uA", admin = true, words = { "reset" } })
  G.host.state.emboldened = {}
  local s4 = start("o4", 2)
  a = G.host.state.active
  t.check(G:call("retreat", { uuid = "uA", assault_id = a.id }).reason == "not_started", "retreat needs a started battle")
  G:call("report", { v = 1, kind = "countdown", phase = "running", assault_id = a.id, token = a.token })
  t.check(G:call("retreat", { uuid = "guest", assault_id = a.id }).reason == "not_participant", "guests cannot retreat")
  t.check(s4.ok and G:call("retreat", { uuid = "uA", assault_id = a.id }).ok and G.host.state.history[#G.host.state.history].result == "retreated"
    and G:last("sb2.asl.end").args.outcome == "retreated", "retreat resolves and tells the world")
  -- abstraktne
  G:call("command", { uuid = "uA", admin = true, words = { "reset" } })
  G.host.state.emboldened = {}
  start("o5", 0)
  a = G.host.state.active
  G:call("report", { v = 1, kind = "progress", assault_id = a.id, token = a.token, wave = 2, cleared = 1, hold = 0.6, mercs_alive = 0 })
  G.now = G.now + cfg.battle.heartbeat_timeout + 1
  G.host:tick(G.u, G.f, G.day, G.now)
  t.check(G.host.state.active ~= nil and a.progress.empty_since ~= nil, "no heartbeat: grace starts")
  G.now = G.now + cfg.battle.rejoin_grace_seconds
  G.host:tick(G.u, G.f, G.day, G.now)
  local h = G.host.state.history[#G.host.state.history]
  local p = R.abstractChance(cfg, { hold = 0.6, mercs_alive = 0, d = a.spec.d, cleared = 1, waves = a.spec.waves })
  local expect = R.abstractRoll(G.u.world_seed or G.u.universe_id or "sb2", a.id, p)
  t.check(G.host.state.active == nil and h.mode == "abstract" and h.result == expect,
    "players gone past the grace: abstract result from the deterministic roll (" .. tostring(h.result) .. ")")
end

do
  -- report pocas rozrobeneho dna ide do inboxu; tick ho spracuje
  local G = setup()
  G:field()
  local q = G.host:queueReport({ v = 1, kind = "field", station_id = "st3", field = { verdict = "instance", reason = "too_small" } })
  t.check(q.queued and G.host.state.fields.st3 == nil, "report queued during a day")
  G.host:tick(G.u, G.f, G.day, G.now)
  t.check(G.host.state.fields.st3 ~= nil and G.host.state.fields.st3.reason == "too_small", "tick processes the queued report")
  -- admin test rezim
  local r = G:call("command", { uuid = "uA", admin = true, words = { "test", "on" } })
  t.check(r.key == "assault.cmd.test" and G.host.state.test, "admin test mode on")
  G.company.balance, G.company.state.balances.pool = 0, 0
  local pv = G:call("preview", { uuid = "uA", world_id = "st2", mercs = 0 })
  t.check(pv.test and pv.start_ok, "test mode: cost and cooldowns ignored")
  G:call("command", { uuid = "uA", admin = true, words = { "hold", "15" } })
  local s = G:call("start", { uuid = "uA", op_id = "t1", world_id = "st2", mercs = 0, preview_seq = pv.seq, confirm_war = true })
  t.check(s.ok and G.company.balance == 0 and G.host.state.active.spec.hold_s == 15
    and G.host.state.active.spec.countdown_s == cfg.admin.test_countdown_seconds, "test start: free, short hold and countdown")
  t.check(G:call("command", { uuid = "uB", admin = false, words = { "win" } }).key == "diag.error.notAdmin", "win is admin only")
  r = G:call("command", { uuid = "uA", admin = true, words = { "win" } })
  t.check(r.key == "assault.cmd.done" and G.power:ownerOf("st2") == CO, "admin win forces the result")
  G:call("command", { uuid = "uA", admin = true, words = { "field", "no_backup" } })
  pv = G:call("preview", { uuid = "uA", world_id = "st3", mercs = 0 })
  t.check(pv.ok == true and pv.field.mode == "refused" and pv.field.reason == "no_backup", "admin field simulates a missing engine row")
  t.check(G:call("command", { uuid = "uA", words = { "status" } }).key == "assault.cmd.status", "status for everyone")
end

-- ---------------------------------------------------------------------------------------------
-- 11) schema, migracia, vypnutie
-- ---------------------------------------------------------------------------------------------
do
  local st = S.new()
  t.check(S.validate(st) and not S.needsMigration(st), "new state valid, no migration for schema 1")
  local inner = storage.newMemoryBackend()
  local future = S.new(); future.schema_version = 2
  inner.save(S.KEY, future)
  local G = setup({ inner = inner })
  t.check(not G.ok and not G.host:isEnabled() and inner.load(S.KEY).schema_version == 2 and logged("stored state is left untouched"),
    "unknown schema: fail-closed, state untouched")
  local r = G.host:preview(G.u, G.f, 1, { uuid = "uA", world_id = "st2" })
  t.check(not r.ok and r.error == H.ERR_UNAVAILABLE, "disabled host answers unavailable")
  local broken = S.new(); broken.occupations.st1 = { since = "x" }
  t.expectError(function() S.validate(broken) end, "occupation", "malformed occupation refused")
  local big = S.new()
  for i = 1, 60 do big.history[i] = { id = "as_" .. i, result = "lost", station_id = "st" .. i } end
  big.occupations.st1 = { since = 1, from_faction = "apex", u = 50, garrison = 1, u_log = {} }
  for i = 1, 30 do big.occupations.st1.u_log[i] = { i, 50, {} } end
  S.trim(big, cfg)
  t.check(#big.history == cfg.limits.history and #big.occupations.st1.u_log == cfg.limits.u_log_days and big.occupations.st1 ~= nil,
    "trim keeps occupations, cuts history and u_log")
  -- reload
  local G2 = setup()
  G2:field()
  G2.host:save()
  local H2 = H.new({ inner = G2.inner, factions = fcfg, log = log, get_power = function() return G2.power end,
    get_reputation = function() return G2.rep end, get_company = function() return G2.company end, clock = function() return 0 end,
    send_world = function() end, make_token = function() return "t" end })
  t.check(H2:init() and H2.state.fields.st2 ~= nil, "state survives a reload")
end

-- ---------------------------------------------------------------------------------------------
-- 12) view a i18n
-- ---------------------------------------------------------------------------------------------
do
  local langs = {}
  for _, l in ipairs({ "en", "sk", "cs" }) do langs[l] = SB2_TEST_CONFIGS["/configs/lang/" .. l .. ".config"].strings end
  local missing = {}
  local G = setup()
  G:field()
  local pv = G:call("preview", { uuid = "uA", world_id = "st2", mercs = 1 })
  local used = {}
  local function T(key, ...)
    used[key] = true
    local s = langs.en[key]
    if s == nil then missing[#missing + 1] = key return key end
    return string.format(s, ...)
  end
  local card = V.card(T, pv, tostring)
  local hud = V.hud(T, { assault_id = "as_1", phase = "running", station = "Fenrir Hub", wave = 2, waves = 5, hold = 0.62,
    hold_state = "contested", defenders = 7, allies = 2, left = 521, abstract_p = 0.77, point_kind = "sb2_market", hold_s = 210,
    joined = true })
  V.hud(T, { phase = "countdown", station = "x", countdown = 12, backup = "done", joined = false })
  V.hud(T, { phase = "expel", station = "x", outcome = "lost", expel = 12 })
  t.check(#card >= 10 and #card <= 22 and #hud == 4, "card (compact, <= 22 lines) and HUD render (" .. #card .. ")")
  t.check(#missing == 0, "all rendered keys exist in en (" .. table.concat(missing, ", ") .. ")")
  local diff = {}
  for key in pairs(langs.en) do
    if key:sub(1, 8) == "assault." or key:sub(1, 14) == "event.assault." then
      for _, l in ipairs({ "sk", "cs" }) do
        local a, b = langs.en[key], langs[l][key]
        local _, na = a:gsub("%%s", "")
        local nb = b and select(2, b:gsub("%%s", "")) or -1
        if na ~= nb then diff[#diff + 1] = l .. ":" .. key end
      end
    end
  end
  t.check(#diff == 0, "assault keys in sk/cs with the same placeholders (" .. table.concat(diff, ", ") .. ")")

end

-- ---------------------------------------------------------------------------------------------
-- 13) review A0: regresne testy nalezov (kazdy by bez opravy zlyhal)
-- ---------------------------------------------------------------------------------------------
do
  -- (1) uz prihlaseny hrac po uvolneni sveta: check-in spusti resume
  local G = setup()
  local a = G:running()
  G:call("report", { v = 1, kind = "progress", assault_id = a.id, token = a.token, wave = 2, cleared = 1, hold = 0.3, elapsed = 90 })
  local n0 = #G.sent
  G.now = G.now + cfg.battle.heartbeat_timeout + 5
  local r = G:call("checkin", { uuid = "uA", assault_id = a.id })
  local b = G:last("sb2.asl.begin")
  t.check(r.ok and r.already and r.resume == true and #G.sent > n0 and b.args.resume ~= nil and b.args.resume.cleared == 1
    and b.args.resume.elapsed == 90, "returning participant (already checked in) starts the resume director")
  G.now = G.now + 1
  G:call("report", { v = 1, kind = "progress", assault_id = a.id, token = a.token, wave = 2, cleared = 1, hold = 0.3, elapsed = 91 })
  t.check(G:call("checkin", { uuid = "uA", assault_id = a.id }).resume == nil, "no resume while the director reports")
end
do
  -- (2) po zaciatku boja sa cena nevracia: stale `refused` s platnym tokenom = abstraktne dokoncenie
  local G = setup()
  G.rep.v["uA|apex"], G.rep.v["uB|apex"] = -500, -500
  local a = G:running(1)
  local paid = 50000 - G.company.balance
  G:call("report", { v = 1, kind = "countdown", phase = "refused", assault_id = a.id, token = a.token, reason = "busy" })
  local h = G.host.state.history[#G.host.state.history]
  t.check(paid > 0 and G.company.balance == 50000 - paid and G.host.state.active == nil and h.mode == "abstract",
    "refusal after the battle started: no refund, finished abstractly")
  -- dormancy_failed / aborted pred behom: vrati sa
  G = setup()
  G.rep.v["uA|apex"], G.rep.v["uB|apex"] = -500, -500
  G:field()
  local pv = G:call("preview", { uuid = "uA", world_id = "st2", mercs = 0 })
  G:call("start", { uuid = "uA", op_id = "x2", world_id = "st2", mercs = 0, preview_seq = pv.seq })
  local a2 = G.host.state.active
  local before = G.company.balance
  G:call("report", { v = 1, kind = "countdown", phase = "aborted", assault_id = a2.id, token = a2.token, reason = "dormancy_failed: x" })
  t.check(G.company.balance > before and G.host.state.history[#G.host.state.history].result == "aborted",
    "abort before the battle started is still refunded")
  -- admin reset pocas boja: zrusi, nevracia
  G = setup()
  local a3 = G:running(0)
  local bal = G.company.balance
  G:call("command", { uuid = "uA", admin = true, words = { "reset" } })
  t.check(a3 ~= nil and G.host.state.active == nil and G.company.balance == bal, "admin reset of a running battle refunds nothing")
end
do
  -- (3) uspatie sa obnovuje (pauza neposuva cas boja, wakeAfter by vyprsalo)
  local w = fakeWorld()
  w.players[1] = { uuid = "uA", pos = { 100, 50 } }
  w:addNpc("villager", 90, 50)
  local dir = W.newDirector(w.env, cfg, beginArgs({ countdown_s = 1, limit_s = 600 }), FIELD)
  dir:start()
  stepDirector(dir, 2)
  t.check(w.sleep_calls == 1, "slept once at the end of the countdown")
  w.players[1] = nil
  stepDirector(dir, cfg.field.dormancy.refresh_seconds * 3 + 5)
  t.check(w.sleep_calls >= 4 and w.sleep_opts.wakeAfter >= cfg.field.dormancy.refresh_seconds * 3,
    "paused battle renews the sleep every refresh_seconds (" .. w.sleep_calls .. " calls)")
  local calls = w.sleep_calls
  w.players[1] = { uuid = "uA", pos = { 100, 50 } }
  stepDirector(dir, 1.5)
  t.check(w.sleep_calls == calls + 1, "back from the pause: the sleep is renewed at once")
  -- (5) NPC zo sektora nacitaneho pocas boja sa uspi (nie do snimky)
  local late = w:addNpc("villager", 110, 50)
  local lguard = w:addNpc("sb2_faction_guard", 105, 50)
  stepDirector(dir, cfg.field.dormancy.sweep_seconds + 1)
  local j = w.props[W.JOURNAL]
  local has = false
  for _, id in ipairs(j.dormant) do if id == late then has = true end end
  t.check(w.npcs[late].dormant == j.dormant_tag and has and j.snapshot.villager == 1, "newly loaded station NPC is slept, snapshot unchanged")
  t.check(w.npcs[lguard].enlisted ~= nil and not w.npcs[lguard].dormant, "newly loaded faction guard joins the defenders")
  -- (6) brifing posiela progress (heartbeat_timeout 25 s < brifing 30 s)
  local w2 = fakeWorld()
  w2.players[1] = { uuid = "uA", pos = { 100, 50 } }
  local d2 = W.newDirector(w2.env, cfg, beginArgs({ countdown_s = 1 }), FIELD)
  d2:start()
  stepDirector(d2, 1.5)
  local n_before = 0
  for _, rr in ipairs(w2.reports) do if rr.kind == "progress" then n_before = n_before + 1 end end
  stepDirector(d2, cfg.battle.briefing_seconds - 2)
  local n_brief = 0
  for _, rr in ipairs(w2.reports) do if rr.kind == "progress" then n_brief = n_brief + 1 end end
  t.check(d2.phase == "briefing" and n_brief - n_before >= 2 and w2:lastReport("progress").phase == "briefing",
    "briefing sends progress heartbeats (" .. (n_brief - n_before) .. ")")
  -- nit: zastavenie hostom vyhosti hracov ako vlastny koniec
  d2:stop("lost")
  local expel = nil
  for _, m in ipairs(w2.sent) do if m.name == W.EXPEL_MESSAGE then expel = m end end
  t.check(d2.phase == "expel" and expel ~= nil and expel.args.assault_id == "as_1", "host stop sends sb2.asl.expel to the players")
  -- (5) region bojiska nenacitany: odlozena kontrola sa preskoci
  local w3 = fakeWorld({ region_active = function() return false end })
  local j3 = W.newJournal("as_9", 0)
  j3.state, j3.snapshot, j3.snap_rect = "running", { merchant = 2 }, { 0, 0, 10, 10 }
  w3.props[W.JOURNAL] = j3
  W.cleanupOnInit(w3.env, cfg)
  local m3 = W.compareDeferred(w3.env, cfg)
  t.check(#m3 == 0 and not logged("sb2_asl_npc_missing assault=as_9") and logged("snapshot check of as_9 skipped"),
    "battlefield region not loaded: no false missing error")
end
do
  -- (4) svet odmietne begin bez reportu (busy / zlyhany start): host prerusi s vratenim, nie expired o 300 s
  local G = setup()
  G.rep.v["uA|apex"], G.rep.v["uB|apex"] = -500, -500
  G.world_reply = promise({ ok = false, reason = "busy" })
  G:field()
  local pv = G:call("preview", { uuid = "uA", world_id = "st2", mercs = 0 })
  local st = G:call("start", { uuid = "uA", op_id = "b1", world_id = "st2", mercs = 0, preview_seq = pv.seq })
  t.check(st.ok and G.company.balance < 50000, "assault paid")
  G.host:tick(G.u, G.f, G.day, G.now)
  t.check(G.host.state.active == nil and G.company.balance == 50000 and G.host.state.history[1].result == "aborted",
    "world refused the begin: aborted and refunded at once")
  -- world: odmietnutie je povinny report, opakuje sa kym ho host neprijme
  local w = fakeWorld()
  w.reply = { ok = false, reason = "busy" }
  local rp = W.newReporter(w.env, { v = 1, kind = "countdown", phase = "refused", assault_id = "as_5", token = "t" },
    promise(w.reply))
  t.check(rp:update(0.1) == true, "refusal waits for the host")
  w.reply = { ok = true }
  local n = #w.reports
  for _ = 1, 60 do rp:update(0.1) end
  t.check(#w.reports == n + 1 and not rp:update(0.1), "refusal resent after 5 s and acknowledged")
  -- zlyhany start directora: povinny report ostava (world main director neodhodi)
  local w2 = fakeWorld({ backup_fail = true })
  w2.reply = { ok = false, reason = "busy" }
  w2.players[1] = { uuid = "uA", pos = { 100, 50 } }
  local d = W.newDirector(w2.env, cfg, beginArgs(), FIELD)
  t.check(not d:start() and d.phase == "done" and d:update(0.1) == true, "failed start keeps its aborted report pending")
end
do
  -- (7) restart hosta s vypadkom > grace: grace od startu hosta, nie okamzite abstraktne dokoncenie
  local G = setup()
  local a = G:running()
  G.host:save()
  G.now = G.now + cfg.battle.rejoin_grace_seconds + 600
  local H2 = H.new({ inner = G.inner, factions = fcfg, log = log, get_log = function() return G.elog end,
    get_power = function() return G.power end, get_reputation = function() return G.rep end,
    get_company = function() return G.company end, clock = function() return G.now end,
    send_world = function() return true end, make_token = function() return "t" end })
  t.check(H2:init() and H2.state.active ~= nil and H2.started_at == G.now, "host restarted with a running assault")
  H2:tick(G.u, G.f, G.day, G.now + cfg.battle.heartbeat_timeout + 1)
  t.check(H2.state.active ~= nil and H2.state.active.progress.empty_since == G.now, "downtime does not count: grace starts at the host start")
  H2:tick(G.u, G.f, G.day, G.now + cfg.battle.rejoin_grace_seconds + 1)
  t.check(H2.state.active == nil, "after the grace from the host start: finished abstractly")
  t.check(a ~= nil, "assault ran before the restart")
end
do
  -- (8) plny inbox / povinny report pocas dna = busy (director zopakuje)
  local G = setup()
  t.check(G.host:queueReport({ v = 1, kind = "result", assault_id = "as_1" }).reason == "busy", "result is never queued (busy)")
  t.check(G.host:queueReport({ v = 1, kind = "countdown", phase = "aborted" }).reason == "busy", "abort report is never queued")
  for i = 1, 64 do G.host:queueReport({ v = 1, kind = "progress", n = i }) end
  local full = G.host:queueReport({ v = 1, kind = "progress" })
  t.check(full.ok == false and full.reason == "busy" and #G.host.inbox == 64, "full inbox answers busy")
end
do
  -- (10) start po platbe atomicky: chyba vrati cenu, rovnaky op_id neplati znova
  local G = setup()
  G.rep.v["uA|apex"], G.rep.v["uB|apex"] = -500, -500
  G:field()
  local pv = G:call("preview", { uuid = "uA", world_id = "st2", mercs = 2 })
  G.token_error = true
  local st = G:call("start", { uuid = "uA", op_id = "atom", world_id = "st2", mercs = 2, preview_seq = pv.seq })
  t.check(not st.ok and st.reason == "internal" and G.company.balance == 50000 and G.host.state.active == nil,
    "error after the payment: refunded, no active assault")
  local again = G:call("start", { uuid = "uA", op_id = "atom", world_id = "st2", mercs = 2, preview_seq = pv.seq })
  t.check(again.reason == "internal" and G.company.balance == 50000 and #G.company.book == 3, "retry with the same op_id: same reply, no charge")
  -- mercs pri iniciatorovi, spec.initiator
  local st2 = G:call("start", { uuid = "uA", op_id = "atom2", world_id = "st2", mercs = 2, preview_seq = pv.seq })
  t.check(st2.ok and G.host.state.active.spec.initiator == "uA", "spec carries the initiator (mercenaries spawn at them)")
end
do
  -- (nit) zoldnieri pri iniciatorovi, nie pri prvom hracovi
  local w = fakeWorld()
  w.players[1] = { uuid = "uZ", pos = { 300, 50 } }
  w.players[2] = { uuid = "uA", pos = { 100, 50 } }
  local dir = W.newDirector(w.env, cfg, beginArgs({ countdown_s = 1, spec = { d = 5, waves = 3, budget = 2, garrison = 0,
    hold_s = 20, limit_s = 600, mercs = 1, races = { "apex" }, faction = "apex", station_name = "X", initiator = "uA" } }), FIELD)
  dir:start()
  stepDirector(dir, 2)
  local merc = nil
  for _, n in pairs(w.npcs) do if n.type == "sb2_assault_merc" then merc = n end end
  t.check(merc ~= nil and math.abs(merc.pos[1] - 100) < 2, "mercenary spawns at the initiator")
  -- (nit) spawn pri neplatnom mieste: fallback na riadiaci bod
  local w2 = fakeWorld()
  w2.players[1] = { uuid = "uA", pos = { 100, 50 } }
  w2.env.resolve = function(p) if p[1] == 100 then return { 100, 51 } end return nil end
  local d2 = W.newDirector(w2.env, cfg, beginArgs({ countdown_s = 1 }), FIELD)
  d2:start()
  stepDirector(d2, 2)
  local at_point = 0
  for _, n in pairs(w2.npcs) do if n.spawned and n.params.scriptConfig.sb2_assault.role == "garrison" and n.pos[1] == 100 then at_point = at_point + 1 end end
  t.check(at_point == 2, "garrison spawn falls back to the control point when the spot is blocked")
end
do
  -- (nit) zaloha: strop keep / max_mb, najnovsia a cakajuca na navrat ostanu
  local G = setup({ backups = true })
  G.backups = {
    { file = "a.world", tag = "asl_as_1", timeMs = 1, bytes = 10 }, { file = "b.world", tag = "asl_as_2", timeMs = 2, bytes = 10 },
    { file = "c.world", tag = "asl_as_3", timeMs = 3, bytes = 10 }, { file = "d.world", tag = "asl_as_4", timeMs = 4, bytes = 10 },
    { file = "e.world", tag = "asl_as_5", timeMs = 5, bytes = 10 }, { file = "tf.world", tag = "tf_x", timeMs = 0, bytes = 10 } }
  G.host.state.restore_pending = { { world_id = "st2", file = "a.world" } }
  local n = G.host:_pruneBackups("st2")
  t.check(n == 1 and G.deleted[1] == "b.world", "backup cap: keep 3 newest, restore-pending and foreign tags stay")
  local small = util.deepCopy(cfg); small.field.backup.max_mb = 1
  G.host.cfg = small
  G.deleted = {}
  G.backups = { { file = "n.world", tag = "asl_as_9", timeMs = 9, bytes = 2 * 1048576 }, { file = "o.world", tag = "asl_as_8", timeMs = 8, bytes = 10 } }
  G.host.state.restore_pending = {}
  t.check(G.host:_pruneBackups("st2") == 1 and G.deleted[1] == "o.world", "over max_mb: older deleted, the newest never")
end
do
  -- (11) universe host uklada reputaciu spolu s utokom (vojna, vysledok), nie az neskor
  local uhost = require("sb2_universe_host")
  local inner = storage.newMemoryBackend()
  local uh = uhost.new({ inner = inner, backend = storage.newUniverseBackend(inner), ctx = ctx, cfg = proto.loadConfig(),
    log = log, make_seed = function() return "s" end, make_uid = function() return "u" end, clock = function() return 0 end })
  local saves = 0
  uh.state = "running"
  uh.core = { dayInProgress = function() return false end, day = function() return 5 end, universe = {}, faction = {}, dirty = {} }
  uh.assault = { changed = true, save = function() return true end, status = function() return { ok = true } end }
  uh.reputation = { save = function() saves = saves + 1 return true end }
  local r = uh:assaultMessage(proto.UMSG.assaultStatus, { v = 1 }, nil)
  t.check(r.ok and saves == 1, "assault message also saves the reputation")
end
do
  -- (9) obranca: zdravie po nasobku plne, ciel (bod) pred bmain init
  local rec = {}
  local E = _G
  local saved = { init = E.init, npc = E.npc, status = E.status, config = E.config, storage = E.storage, root = E.root,
    world = E.world, sb = E.sb }
  E.init = function() rec.spawn_at_base = E.storage.spawnPosition and { E.storage.spawnPosition[1], E.storage.spawnPosition[2] } end
  E.storage = {}
  E.npc = { setDamageTeam = function(tm) rec.team = tm end, npcType = function() return "sb2_defender_commander" end,
    setItemSlot = function() end }
  E.status = { setPersistentEffects = function(_, e) rec.effects = e end, setResourcePercentage = function(r2, p) rec.health = { r2, p } end,
    addEphemeralEffect = function(e) rec.ephemeral = e end, clearPersistentEffects = function(c) rec.cleared = c end }
  E.config = { getParameter = function(k) if k == "scriptConfig.sb2_assault" then return { point = { 7, 8 }, team = "defender",
    role = "commander", faction = "apex" } end return nil end }
  E.root = { itemConfig = function() return nil end }
  E.world = { threatLevel = function() return 4 end }
  E.sb = { logWarn = function(_, m) log(m, "warn") end, logError = function(_, m) log(m, "error") end, logInfo = function() end }
  dofile("mod/scripts/sb2_defender_npc.lua")
  E.init()
  t.check(rec.spawn_at_base ~= nil and rec.spawn_at_base[1] == 7 and rec.spawn_at_base[2] == 8,
    "control point is the spawn position before bmain init (hostileguard reads it there)")
  t.check(rec.effects ~= nil and rec.effects[1].effectiveMultiplier == cfg.npcs.health_mult.commander and rec.health ~= nil
    and rec.health[1] == "health" and rec.health[2] == 1.0 and rec.team.type == "enemy", "commander x3 health starts full")
  -- B1: frakcna straz prejde k obrancom a vrati sa
  rec = {}
  local board = { setPosition = function(_, k, p) rec.board = { k, p[1], p[2] } end }
  E.self = { board = board }
  E.storage = { spawnPosition = { 1, 2 } }
  E.init = function() end
  E.update, E.die = nil, nil
  E.npc = { setDamageTeam = function(tm) rec.team = tm end, npcType = function() return "sb2_faction_guard" end,
    setItemSlot = function(sl, it) rec.items = rec.items or {} rec.items[sl] = it end, say = function() end }
  E.config = { getParameter = function(k) if k == "sb2_presence" then return { faction = "apex" } end return nil end }
  E.root = { itemConfig = function() return {} end }
  E.world = { threatLevel = function() return 4 end, getProperty = function() return nil end, time = function() return 0 end }
  dofile("mod/scripts/sb2_presence_npc.lua")
  E.init()
  t.check(rec.team.type == "friendly", "faction guard starts friendly")
  t.check(sb2_asl_enlist({ assault_id = "as_1", point = { 50, 60 }, health_mult = 1.5, role = "guard" }) == true
    and rec.team.type == "enemy" and rec.health[2] == 1.0 and E.storage.spawnPosition[1] == 50 and rec.board[2] == 50,
    "enlisted guard: hostile to attackers, full health, guards the control point")
  sb2_asl_release("lost")
  t.check(rec.team.type == "friendly" and rec.cleared == "sb2_assault" and E.storage.spawnPosition[1] == 1,
    "after a lost assault the guard returns to normal (friendly, own post)")
  sb2_asl_enlist({ assault_id = "as_2", point = { 50, 60 }, role = "guard" })
  sb2_asl_release("won")
  t.check(rec.ephemeral == "beamoutanddie", "after a won assault the faction guard leaves")
  E.init, E.npc, E.status, E.config, E.storage, E.root, E.world, E.sb = saved.init, saved.npc, saved.status, saved.config,
    saved.storage, saved.root, saved.world, saved.sb
  E.self, E.update, E.die = nil, nil, nil
end
do
  -- B1/B2: pritomnost pocas utoku stoji; po vyhre firemne stráže podla posadky; strata stanice = spat frakcia
  local presence = require("sb2_presence")
  local desk_mod = require("sb2_presence_desk")
  local sb2_config = require("sb2_config")
  local mstate = require("sb2_market_state")
  local pc = presence.validateConfig(sb2_config.load(presence.CONFIG_PATH))
  t.check(presence.ASSAULT_PROPERTY == W.ACTIVE, "presence pause property = world assault flag")
  local wp = { props = {}, npcs = {}, next = 0, dismissed = {} }
  local penv = {
    get = function(k) return wp.props[k] end, set = function(k, v) wp.props[k] = v end, now = function() return 100 end,
    world_id = function() return "CelestialWorld:1:2:3:4" end, alive = function(id, ty) return wp.npcs[id] == ty end,
    dismiss = function(id) wp.dismissed[#wp.dismissed + 1] = id wp.npcs[id] = nil end,
    position = function() return { 10, 10 } end, player_built = function() return false end, resolve = function(p) return p end,
    spawn = function(pos, species, ty, level, seed, params)
      wp.next = wp.next + 1 wp.npcs[wp.next] = ty wp.species, wp.params = species, params return wp.next end,
    level = function() return 2 end, home_race = function(f) return f end, log = function() end }
  local function count(ty) local n = 0 for _, v in pairs(wp.npcs) do if ty == nil or v == ty then n = n + 1 end end return n end
  t.check(presence.spawn(penv, pc, { owner = "apex", tiers = {}, day = 1 }) == 2, "faction guard and official before the assault")
  wp.props[W.ACTIVE] = { assault_id = "as_1" }
  local n, why = presence.spawn(penv, pc, { owner = "floran", tiers = {}, day = 1 })
  t.check(n == 0 and why == "assault" and #wp.dismissed == 0 and count() == 2, "during an assault presence neither spawns nor dismisses")
  wp.props[W.ACTIVE] = nil
  -- dorucenie po vyhre: power_rows.home + co (posadka 2)
  local G = setup()
  local a = G:running()
  G:call("report", { v = 1, kind = "result", assault_id = a.id, token = a.token, result_id = a.id .. ":won", outcome = "won",
    hold = 1, waves_cleared = 5, participants = { "uA" }, elapsed = 400 })
  G.company.state.company = { founder = "uB", color = "red", name = "Stardust" }
  G.host.state.occupations.st2.garrison = 2
  local row = G.host:presenceRow("st2")
  t.check(row ~= nil and row.name == "Stardust" and row.status == "occupied" and row.garrison == 2 and row.color == "red"
    and row.species == "floran" and row.u ~= nil, "presence row of a company station (founder species, colour, garrison)")
  t.check(G.host:presenceRow("st3") == nil, "no presence row for a faction station")
  local ms = { }
  mstate.setPowerRows(ms, { home = { pct = 0.1, uuids = { "uA", "uB" } }, co = row })
  local info = presence.stationInfo(ms)
  t.check(info.owner == presence.COMPANY and info.members.uA and info.company.garrison == 2, "station info: company owner and members")
  wp.dismissed = {}
  local added = presence.spawn(penv, pc, info)
  t.check(added == 3 and #wp.dismissed == 2 and count("sb2_company_guard") == 2 and count("sb2_company_official") == 1
    and wp.species == "floran" and wp.params.scriptConfig.sb2_presence.company.color == "red",
    "company NPCs replace the faction ones: 2 guards (garrison 2) + official, founder species, company colour")
  info.company.garrison = 0
  presence.spawn(penv, pc, info)
  t.check(count("sb2_company_guard") == 0 and count("sb2_company_official") == 1, "garrison 0: only the official stays")
  info.company.garrison = 9
  presence.spawn(penv, pc, info)
  t.check(count() <= pc.max_npcs.foreign_world and count("sb2_company_guard") == 3, "at most 3 guards, cap of 4 per world")
  local mo = {}
  mstate.setPowerRows(mo, { home = { pct = 0.1, uuids = { "uA" } }, co = { name = "X", species = "zzz", status = "owned" } })
  wp.npcs, wp.props = {}, {}
  presence.spawn(penv, pc, presence.stationInfo(mo))
  t.check(wp.species == pc.company.species and count("sb2_company_guard") == pc.company.default_guards,
    "owned (not occupied): default guards, neutral species for a non-vanilla founder")
  -- strata stanice: dorucenie bez co -> frakcia
  presence.spawn(penv, pc, { owner = "apex", tiers = {}, day = 3 })
  t.check(count("sb2_company_guard") == 0 and count("sb2_faction_guard") == 1, "station lost: faction NPCs come back")
  -- reci firemnej straze a uradnika (en/sk/cs)
  local radios = {}
  for _, l in ipairs({ "en", "sk", "cs" }) do
    local strings = SB2_TEST_CONFIGS["/configs/lang/" .. l .. ".config"].strings
    local miss = {}
    local function T(key, ...)
      if strings[key] == nil then miss[#miss + 1] = key return key end
      return string.format(strings[key], ...)
    end
    local dk = desk_mod.new({ cfg = pc, items = {}, T = T, radio = function(x) radios[#radios + 1] = x end })
    local m1 = dk:react({ v = 1, role = "guard", faction = presence.COMPANY, tier = "member", company = "Stardust", day = 2 })
    local m2 = dk:react({ v = 1, role = "guard", faction = presence.COMPANY, tier = "outsider", company = "Stardust", day = 2 })
    local o1 = dk:official({ v = 1, role = "official", faction = presence.COMPANY, tier = "member", company = "Stardust",
      status = "occupied", u = 54, garrison = 2, tariff = 0.1 })
    local o2 = dk:official({ v = 1, role = "official", faction = presence.COMPANY, tier = "outsider", company = "Stardust" })
    dk:flag({ faction = presence.COMPANY, company = "Stardust" })
    t.check(#miss == 0 and m1.text:find("Stardust", 1, true) and m2.text ~= m1.text and o1.text:find("Stardust", 1, true)
      and o2.text ~= o1.text and radios[#radios]:find("Stardust", 1, true), l .. ": company guard greets members, warns others, official and flag ("
      .. table.concat(miss, ", ") .. ")")
    t.check(radios[#radios - 1]:find("54", 1, true) ~= nil and radios[#radios - 1]:find("10", 1, true) ~= nil,
      l .. ": official radios the station status (unrest, garrison, tariff), no faction shop")
  end
end

t.finish()
