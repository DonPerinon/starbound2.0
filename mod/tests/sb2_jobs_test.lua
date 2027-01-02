-- mod/tests/sb2_jobs_test.lua – nastenka zakaziek a zakazky zo stavu, faza Q0
-- (docs/quests-bosses-arenas.md 14.1 body 1-6, 13, 14)
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
t.compactGalaxy()
local storage = require("sb2_storage")
local util = require("sb2_util")
local ed = require("sb2_economy_day")
local jcfg_m = require("sb2_job_config")
local jstate = require("sb2_job_state")
local board = require("sb2_job_board")
local envelope = require("sb2_job_envelope")
local host_mod = require("sb2_job_host")
local panel_m = require("sb2_job_panel")
local ccfg_m = require("sb2_contract_config")
local cstate = require("sb2_contract_state")
local cboard = require("sb2_contract_board")
local cview = require("sb2_contract_view")
local bcfg = require("sb2_bounty_config").load()
local rcfg = require("sb2_rep_config").load()
local i18n = require("sb2_i18n")

local logs = {}
local function log(m, level) logs[#logs + 1] = (level or "info") .. ": " .. tostring(m) end
local ctx = ed.buildContext({ log = log })
local cfg = jcfg_m.load()

-- 1) config
t.check(jcfg_m.validate(cfg), "jobs config valid")
local function broken(fn, pat, label)
  local c = util.deepCopy(cfg); fn(c)
  t.expectError(function() jcfg_m.validate(c) end, pat, label)
end
broken(function(c) c.kinds.market_survey.trigger.type = "nope" end, "trigger.type", "unknown trigger rejected")
broken(function(c) c.kinds.market_survey.exec = "nope" end, "exec", "unknown exec rejected")
broken(function(c) c.limits.max_open_total = 0 end, "max_open_total", "max_open_total < 1 rejected")
broken(function(c) c.kinds.market_survey.band = nil end, "band", "kind without band rejected")

-- world
local function world(list)
  local universe = { known_stations = {}, trade_flows = {}, clock_seconds = 0 }
  local fs = ed.newFactionState(0, ctx)
  for _, s in ipairs(list) do
    universe.known_stations[#universe.known_stations + 1] = { station_id = s[1], display_name = s[1],
      world_coords = { s[2], 0, 0 }, last_seen_day = s[3], tier = s[4] }
  end
  return universe, fs
end
local money = function(tier) return tier == 3 and 2 or 1 end
local function env(c) return { cfg = c or cfg, factions = ctx.factions, money_mult = money } end

-- 2) signal stale_prices: 4 dni nic, 5 dni zakazka
local u, fs = world({ { "a", 0, 10 }, { "b", 1, 6 } })
local st = jstate.new()
board.day(st, env(), u, fs, 10, { last = true })
t.check(next(st.jobs) == nil, "4 days old prices: no job")
local out = board.day(st, env(), u, fs, 11, { last = true })
local j = st.jobs.jb_0001
t.check(#out.events == 1 and j ~= nil and j.station_id == "b" and j.sig == "stale:b" and j.expires_day == 15,
  "5 days old prices: market_survey posted")
t.check(j.reward_px == 158, "reward = 350 x tier mult 1 x 0.4 x (1 + 0.25 x 0.5) = 158 (got " .. tostring(j.reward_px) .. ")")
t.check(board.reward(env(), cfg.kinds.market_survey, 3, 1) == 350, "reward scales with the tier money multiplier")
board.day(st, env(), u, fs, 12, { last = true })
t.check(util.count(st.jobs) == 1, "one signal = one job")

-- 3) stanica bez last_seen_day (stary save) sa rata ako prave videna; dosah; stropy; determinizmus; catch-up
local u2, fs2 = world({ { "a", 0 } })
local st2 = jstate.new()
board.day(st2, env(), u2, fs2, 100, { last = true })
t.check(next(st2.jobs) == nil and u2.known_stations[1].last_seen_day == 100, "old save: no avalanche, last_seen seeded")
local u3, fs3 = world({ { "a", 0, 20 }, { "far", 500, 1 }, { "near", 3, 1 } })
local st3 = jstate.new()
board.day(st3, env(), u3, fs3, 20, { last = true })
t.check(util.count(st3.jobs) == 1 and st3.jobs.jb_0001.station_id == "near", "only stations within max_jumps")
local many = {}
for i = 1, 12 do many[i] = { string.format("s%02d", i), i, 1 } end
local function run(days)
  local un, f = world(many)
  local s = jstate.new()
  for d = 1, days do board.day(s, env(), un, f, 20 + d, { last = d == days }) end
  return s
end
local r1, r2 = run(10), run(10)
t.check(util.count(r1.jobs) == 3 and r1.stats.posted == 3, "max_per_kind caps and catch-up posts only on the last day")
t.check(storage.estimateJsonSize(r1) == storage.estimateJsonSize(r2) and r1.jobs.jb_0001.station_id == r2.jobs.jb_0001.station_id,
  "same state = same jobs")

-- expiracia + cooldown
local un, f = world({ { "b", 0, 1 } })
local se = jstate.new()
board.day(se, env(), un, f, 10, { last = true })
out = board.day(se, env(), un, f, 14, { last = true })
t.check(se.jobs.jb_0001.status == "expired" and out.events[1].type == "expired" and util.count(se.jobs) == 1,
  "expired after duration_days, cooldown blocks a new one")
board.day(se, env(), un, f, 17, { last = true })
t.check(se.jobs.jb_0002 ~= nil, "new job after the cooldown")
board.noteVisit(un, "b", 18, 4.6)
t.check(un.known_stations[1].tier == 4, "visit records the station tier")
board.day(se, env(), un, f, 19, { last = true })
t.check(se.jobs.jb_0002.status == "void" and se.jobs.jb_0002.close_reason == "seen", "signal gone: void with reason")

-- 6) report: prvy riesi, duplicate, denny strop, nie na stanici
local uw, fw = world({ { "b", 0, 1 }, { "c", 1, 1 } })
local sr = jstate.new()
board.day(sr, env(), uw, fw, 10, { last = true })
local function rep(uuid, job, station, rid) return board.report(sr, env(), { job_id = job, report_id = rid or ("job:" .. job .. ":" .. uuid),
  uuid = uuid, name = uuid, station_id = station }, 10) end
t.check(rep("u1", "jb_0001", "c").reason == "not_there", "survey report needs the station")
local ok = rep("u1", "jb_0001", "b")
t.check(ok.ok and ok.result == "accepted" and ok.reward_px == sr.jobs.jb_0001.reward_px, "report accepted")
local dup = rep("u1", "jb_0001", "b")
t.check(dup.result == "duplicate" and dup.reward_px == ok.reward_px, "same report_id: duplicate")
local late = rep("u2", "jb_0001", "b")
t.check(late.reason == "taken" and late.by == "u1", "second player: taken")
local capc = util.deepCopy(cfg); capc.limits.max_rewarded_per_player_day = 1
local capped = board.report(sr, env(capc), { job_id = "jb_0002", report_id = "x", uuid = "u1", station_id = "c" }, 10)
t.check(capped.ok and capped.reward_px == 0 and capped.capped, "daily reward cap")

-- accept: commit bez pokuty, open sa neprijima
local ua, fa = world({ { "b", 0, 1 } })
local sa = jstate.new()
board.day(sa, env(), ua, fa, 10, { last = true })
t.check(board.accept(sa, cfg, { job_id = "jb_0001", uuid = "u1", name = "Miro" }).reason == "open", "open kind has no accept")
local cm = util.deepCopy(cfg); cm.kinds.market_survey.accept = "commit"
t.check(board.accept(sa, cm, { job_id = "jb_0001", uuid = "u1", name = "Miro" }).ok
  and board.accept(sa, cm, { job_id = "jb_0001", uuid = "u2", name = "Gamma" }).ok
  and sa.jobs.jb_0001.status == "accepted", "commit: more players may accept, nothing is reserved")

-- 4) obalka: zmluva (vratane war_supply), bounty ponuka, job, cudzi zdroj
local ccfg = ccfg_m.load()
local cu, cfs = world({ { "hub", 0, 1 } })
cu.known_stations[1].snapshot_day = 9
cu.known_stations[1].category_snapshot = { medicine = 0.55 }
cfs.influence.hub = { floran = 0.9 }
cfs.factions.floran.at_war_with, cfs.factions.apex.at_war_with = "apex", "floran"
cfs.factions.floran.war_days = 3
local cs = cstate.new()
cboard.day(cs, { cfg = ccfg, tags = ctx.tags, factions = ctx.factions, supply_cfg = ctx.supply_cfg,
  base_price = function() return 10 end, world_seed = "s", log = log }, cu, cfs, 10, { post = true })
local ct = cs.contracts.ct_0001
t.check(ct ~= nil and ct.template == "war_supply" and ct.why.params.faction == "apex" and ct.why.params.owner == "floran",
  "war_supply posted for a war hub short on medicine")
cfs.factions.floran.war_days = 1
local cs2 = cstate.new()
cboard.day(cs2, { cfg = ccfg, tags = ctx.tags, factions = ctx.factions, supply_cfg = ctx.supply_cfg,
  base_price = function() return 10 end, world_seed = "s", log = log }, cu, cfs, 10, { post = true })
t.check(next(cs2.contracts) == nil, "war younger than min_war_days: no war_supply")
local view = cview.list(cs, cu, 10, { day_seconds = 1800, now = 18000 })[1]
local card = envelope.fromContract(view)
t.check(envelope.check(card) and card.kind == "war_supply" and card.accept == "open" and card.why.key == "job.why.war_supply",
  "contract adapter")
local offer = { id = "bo_0001", kind = "blockade_captain", faction = "apex", victim = "floran", event_id = "e1",
  target_station = "hub", station_name = "Hub", created_day = 8, expires_day = 14 }
local bcard = envelope.fromBounty(offer, { cfg = bcfg, rep = rcfg.sources.bounty_contract,
  cause = function(key) if key == "fev:e1" then return 42, "u_x" end end })
t.check(envelope.check(bcard) and bcard.accept == "commit" and bcard.why.chain[1].n == 42 and #bcard.effects == 3,
  "bounty adapter with why chain and reputation")
local jcard = envelope.fromJob(sa.jobs.jb_0001, cm.kinds.market_survey, 10, "u_x")
t.check(envelope.check(jcard) and jcard.competition[1].args[1] == "Gamma, Miro", "job adapter shows who accepted")
t.expectError(function() envelope.check({ v = 1, id = "x" }) end, "src", "foreign card is validated")

-- 14) vsetky riadky sa daju zlozit vo vsetkych jazykoch
local names = { faction = function(v) return v end, category = function(v) return v end, item = function(v) return v end,
  station = function(v) return v end }
for _, lang in ipairs({ "en", "sk", "cs" }) do
  i18n.load(lang)
  local bad = {}
  for _, c in ipairs({ card, bcard, jcard }) do
    local all = { c.why }
    for _, list in ipairs({ c.effects, c.unattended, c.competition }) do
      for i = 1, #list do all[#all + 1] = list[i] end
    end
    for _, l in ipairs(all) do
      local okl, text = pcall(panel_m.line, i18n.t, names, l)
      if not okl or text == l.key or text:find("%%[ds]") then bad[#bad + 1] = l.key end
    end
  end
  t.check(#bad == 0, lang .. ": every card line formats (" .. table.concat(bad, ",") .. ")")
end
i18n.load("en")

-- select: davatelia, poradie, strop
local function c(id, sid, issuer, exp) return { id = id, station_id = sid, issuer = issuer, expires_day = exp } end
local cards = { c("z", "far", "apex", 5), c("b", "near", "floran", 9), c("a", "here", nil, 20) }
local function sel(giver, faction)
  local copy = util.deepCopy(cards)
  local ids = {}
  for i, x in ipairs(envelope.select(copy, { giver = giver, station_id = "here", faction = faction, max_cards = 40,
    distance = function(s) return s == "near" and 1 or 9 end })) do ids[i] = x.id end
  return table.concat(ids, "")
end
t.check(sel("terminal") == "abz", "terminal: everything, this station first then by distance")
t.check(sel("merchant") == "a", "merchant: this station only")
t.check(sel("official", "apex") == "az", "official: own faction or this station")
t.check(#envelope.select(util.deepCopy(cards), { giver = "terminal", max_cards = 2 }) == 2, "max_cards")

-- 13) host: fail-closed, adapter zlyha, denny krok pod pcall, vynimka neprepise stav
local function makeHost(inner, sources)
  return host_mod.new({ inner = inner, cfg = cfg, factions = ctx.factions, log = log, money_mult = money,
    sources = function() return sources or {} end })
end
local mem = storage.newMemoryBackend()
mem.save(jstate.KEY, { schema_version = 99 })
local hb = makeHost(mem)
t.check(hb:init() == false and mem.load(jstate.KEY).schema_version == 99, "unknown schema: disabled, file untouched")
local r = hb:list(uw, fw, 10, { giver = "terminal" })
t.check(r.ok and r.unavailable[1] == "job", "board still answers, source 'job' reported unavailable")

local broken_contracts = { listReply = function() error("shape changed") end }
local mem2 = storage.newMemoryBackend()
local h = makeHost(mem2, { contracts = broken_contracts })
t.check(h:init(), "job host runs")
local uh, fh = world({ { "b", 0, 1 } })
h:afterFaction(10, uh, fh, { last = true })
local reply, visited = h:list(uh, fh, 10, { giver = "terminal", station_id = "b", visit = true })
t.check(reply.ok and #reply.cards == 1 and reply.unavailable[1] == "contract" and visited and uh.known_stations[1].last_seen_day == 10,
  "broken adapter hides only its source; the visit is recorded")
local rr, info = h:report({ job_id = "jb_0001", report_id = "job:jb_0001:u1", uuid = "u1", name = "Miro", station_id = "b" }, 10)
t.check(rr.ok and info.issuer == nil and info.mirror_refresh and rr.job == nil, "report accepted, neutral station: no reputation")
t.check(h:save(10) and mem2.load(jstate.KEY).jobs.jb_0001.status == "resolved", "state saved")
local h2 = makeHost(mem2)
t.check(h2:init() and next(h2:mirrorEntries()) == nil, "state reloads; closed jobs are not mirrored")
t.check(jstate.validate(h2.state), "saved state validates")

-- panel: vyplata iba raz
local props, paid, sent = {}, 0, {}
local pnl = panel_m.new({ T = i18n.t, ui = { conDetailPx = 344, conTextPx = 428, stationWidth = 14 }, items = { name = function(v) return v end },
  set_text = function() end, set_empty = function() end, log = log, is_active = function() return false end,
  faction_name = function(v) return v end, station_id = function() return "b" end, giver = "terminal",
  uuid = function() return "u1" end, pay = function(px) paid = paid + px end,
  get_property = function(k) return props[k] end, set_property = function(k, v) props[k] = v end,
  send = function(msg, args)
    sent[#sent + 1] = msg
    local res = msg == "sb2.universe.jobs" and { ok = true, day = 10, cards = { { src = "job", exec = "visit", ref = "jb_0009",
      station_id = "b", status = "open" } } } or { ok = true, result = "accepted", reward_px = 140 }
    return { finished = function() return true end, succeeded = function() return true end, result = function() return res end }
  end })
for _ = 1, 2 do
  pnl:request()
  for _ = 1, 4 do pnl:step(0.1) end
end
t.check(paid == 140 and sent[2] == "sb2.universe.jobReport", "survey is reported automatically and paid once")
t.check(props.sb2_job_player.done.jb_0009 == true, "tracking quest is told the job is done")

-- orbitalne udalosti: prazdny zoznam, karta, vypnuty modul
do
  local cards_now, on = {}, true
  local orbital = { isEnabled = function() return on end, cards = function() return cards_now end }
  local ho = makeHost(storage.newMemoryBackend(), { orbital = orbital })
  t.check(ho:init(), "job host with orbital")
  local uo, fo = world({ { "b", 0, 1 } })
  local function list() return ho:list(uo, fo, 1, { giver = "terminal", station_id = "b" }) end
  local r = list()
  t.check(r.ok and #r.cards == 0 and #r.unavailable == 0, "empty orbital list is fine")
  cards_now = { { id = "oe_0001", kind = "rescue_convoy", system_key = "system_0_0_0", station_id = "b", cause = "fuel_shortage",
    due_in = 600, survivors = 5, survivors_later = 3 }, { id = "oe_0002", kind = "anomaly", subtype = "ion_storm",
    system_key = "system_0_0_0", cause = "anomaly", due_in = 900 } }
  r = list()
  t.check(#r.cards == 2 and r.cards[1].src == "orbital" and envelope.check(r.cards[2]), "orbital cards on the board")
  local raw_keys = false
  for _, c in ipairs(r.cards) do
    if tostring(c.station_name):find("system_", 1, true) then raw_keys = true end
    for _, a in ipairs(c.why and c.why.args or {}) do if tostring(a):find("system_", 1, true) then raw_keys = true end end
  end
  t.check(not raw_keys and r.cards[2].station_name == "b", "orbital cards name the station / system, not system_x_y_z")
  local onames = { cause = function(v) return v end }
  t.check(panel_m.line(i18n.t, onames, r.cards[1].unattended[1]):find("5") ~= nil, "survivors shown")
  on = false
  t.check(list().unavailable[1] == "orbital", "disabled orbital module is reported")
end

-- universe host: spravy nastenky, denny krok, reputacia zdroja `job`, zrkadlo
do
  local uh, proto = require("sb2_universe_host"), require("sb2_host_protocol")
  local rep_m = require("sb2_rep_host")
  local U = proto.UMSG
  local inner = storage.newMemoryBackend()
  local host = uh.new({ inner = inner, backend = storage.newUniverseBackend(inner), ctx = ed.buildContext({ log = log }),
    cfg = proto.loadConfig(), log = log, make_seed = function() return "seed" end, make_uid = function() return "uid00001" end,
    clock = function() return 1000 end, is_admin_uuid = function() return true end,
    make_reputation = function(get_log, get_contracts)
      return rep_m.new({ inner = inner, cfg = rcfg, factions = ctx.factions, tags = ctx.tags, log = log, get_log = get_log,
        contracts = get_contracts })
    end,
    make_jobs = function(get_log, get_sources)
      return host_mod.new({ inner = inner, cfg = cfg, factions = ctx.factions, log = log, money_mult = money,
        get_log = get_log, sources = get_sources })
    end })
  t.check(host:init(), "universe host with the job board")
  t.check(host:handleMessage(U.register, { station_id = "st1", info = { world_coords = { 0, 0, 0 }, home_race = "floran" } }).ok,
    "station registered")
  for _ = 1, 8 do t.check(host:handleMessage(U.advanceDay, { uuids = { "admin" } }).ok, "day") end
  local uuid = "0123456789abcdef0123456789abcdef"
  local r = host:handleMessage(U.jobs, { giver = "terminal", station_id = "st1", uuid = uuid, visit = true })
  t.check(r.ok and #r.cards >= 1 and r.cards[#r.cards].v == 1, "board through the universe message")
  local card = nil
  for _, c in ipairs(r.cards) do if c.src == "job" then card = c end end
  t.check(card ~= nil and card.station_id == "st1", "unvisited station got a price survey")
  if card ~= nil then
    local rr = host:handleMessage(U.jobReport, { v = 1, job_id = card.ref, report_id = "job:" .. card.ref .. ":" .. uuid,
      uuid = uuid, name = "Miro", station_id = "st1" })
    t.check(rr.ok and rr.reward_px > 0, "survey report through the universe message")
    local p = host.reputation.state.players[uuid]
    t.check(card.issuer == nil or (p ~= nil and p.r[card.issuer] ~= nil), "reputation source 'job' applied")
    t.check(inner.load(jstate.KEY).jobs[card.ref].status == "resolved", "job state saved by the universe host")
  end
end

t.finish()
