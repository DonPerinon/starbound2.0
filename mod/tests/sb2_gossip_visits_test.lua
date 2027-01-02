-- mod/tests/sb2_gossip_visits_test.lua – navstevy stanic, vyber zaznamov, text suhrnu, plural, sonda G0.
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
t.compactGalaxy()
local gossip = require("sb2_gossip")
local visits = require("sb2_gossip_visits")
local summary = require("sb2_visit_summary")
local i18n = require("sb2_i18n")
local event_log = require("sb2_event_log")
local mview = require("sb2_market_view")
local probe = require("sb2_gossip_probe")

local cfg = gossip.loadConfig()
local types = event_log.loadTypes()

local HERE, NEAR, REGION, FAR = "CelestialWorld_0_0_0_1", "CelestialWorld_3_0_0_1",
  "CelestialWorld_7_0_0_1", "CelestialWorld_50_0_0_1"
local function rec(n, d, type_, s, p, sub)
  if sub == nil and p.station then sub = { "st:" .. p.station } end
  return { n = n, d = d, t = type_, s = s, p = p, sub = sub }
end
local function short(n, d, st, cat) return rec(n, d, "market.shortage", 2, { station = st, category = cat or "food", value = 0.5 }) end
local function ctx(extra)
  local c = { cfg = cfg, station_id = HERE, economy_day = 20, coordinate = mview.stationCoordinate }
  for k, v in pairs(extra or {}) do c[k] = v end
  return c
end
local function ids(list)
  local out = {}
  for i = 1, #list do out[i] = tostring((list[i].rec or list[i]).n) end
  return table.concat(out, ",")
end

-- config
t.expectError(function() gossip.validateConfig({ schema_version = 2 }) end, "schema_version", "unknown schema refused")
t.expectError(function() gossip.validateConfig({ schema_version = 1, enabled = true }) end, "select.radius", "missing limits refused")

-- sanitizacia a vzdialenost
t.check(gossip.sanitize("^red;Fenrir<x>^reset;", 24) == "Fenrirx", "color codes and angle brackets stripped")
t.check(gossip.sanitize("^red;", 24) == nil and gossip.sanitize(nil) == nil, "empty name is nil")
t.check(gossip.dominantFaction({ apex = 20, avian = 60 }) == "avian" and gossip.dominantFaction({}) == nil, "dominant faction")
t.check(gossip.dominantFaction({ ["@co"] = 90, avian = 10 }) == "avian" and gossip.dominantFaction({ ["@co"] = 90 }) == nil,
  "player power is not a faction")

-- dosah, platnost, poradie
local list = gossip.select({ short(1, 19, HERE), short(2, 19, NEAR), short(3, 19, REGION), short(4, 19, FAR),
  rec(5, 19, "trade.day_summary", 1, {}), rec(6, 25, "market.shortage", 2, { station = HERE, category = "ore" }) }, ctx())
t.check(ids(list) == "1,2", "local scope: this station and radius only, unknown types and future out (" .. ids(list) .. ")")
list = gossip.select({ rec(1, 19, "faction.blockade_start", 3, { station = REGION, faction = "apex" }),
  rec(2, 19, "faction.blockade_start", 3, { station = FAR, faction = "apex" }) }, ctx())
t.check(ids(list) == "1", "regional reaches 2x radius")
list = gossip.select({ rec(1, 19, "faction.blockade_start", 3, { station = FAR, faction = "apex" }, { "st:" .. FAR, "fac:apex" }) },
  ctx({ faction = "apex" }))
t.check(ids(list) == "1", "regional reaches through the dominant faction")
list = gossip.select({ rec(1, 18, "faction.blockade_start", 3, { station = HERE, faction = "apex" }),
  rec(2, 19, "faction.blockade_end", 3, { station = HERE, faction = "apex", ended_by = "expired" }),
  short(3, 18, HERE, "food"), rec(4, 19, "market.shortage_end", 2, { station = HERE, category = "ore" }),
  rec(5, 18, "faction.war_declared", 3, { faction = "apex", enemy = "avian" }, {}),
  rec(6, 19, "faction.peace", 3, { faction = "avian", enemy = "apex" }, {}) }, ctx())
t.check(ids(list) == "2,6,3,4" or ids(list) == "2,6,4,3", "started states replaced by their end, other category kept (" .. ids(list) .. ")")
list = gossip.select({ rec(1, 19, "market.price_shock", 1, { station = HERE, item = "a", pct = -40 }),
  rec(2, 19, "market.price_shock", 1, { station = HERE, item = "b", pct = 20 }) }, ctx())
t.check(ids(list) == "1", "price shocks of one station merged to the largest")
list = gossip.select({ short(1, 19, HERE, "ore"),
  rec(2, 19, "market.player_pressure", 2, { station = HERE, item = "x", player = "Ann" }, { "st:" .. HERE, "pl:Ann" }) },
  ctx({ player = "Ann" }))
t.check(ids(list) == "2,1", "news about the listening player scores higher")
list = gossip.select({ rec(1, 19, "boss.defeated", 2, { boss = "x", players = 0 }, {}),
  rec(2, 19, "boss.defeated", 2, { boss = "x", players = 2 }, {}) }, ctx())
t.check(ids(list) == "2", "boss news needs a player")

-- property
t.check(visits.load(nil).seq == 0, "no property = empty state")
t.expectError(function() visits.load({ version = 2, stations = {}, seq = 0 }) end, "version", "unknown version refused")
t.expectError(function() visits.load({ version = 1, stations = { a = { n = 1 } }, seq = 1 }) end, "malformed entry", "bad entry refused")
local st = visits.load(nil)
for i = 1, 50 do visits.put(st, "s" .. i, i, 1, 48) end
t.check(st.stations.s1 == nil and st.stations.s2 == nil and st.stations.s3 ~= nil and st.stations.s50 ~= nil, "LRU keeps 48 stations")
t.check(visits.touch(st, "s50", 5) and st.stations.s50.d == 5 and st.stations.s50.n == 50 and not visits.touch(st, "nope", 9),
  "touch moves only the day")

-- plan
local function reply(records, last, compacted, uid)
  return { log_uid = uid or "u_e1", last = last, records = records, compacted = compacted == true }
end
st = visits.load(nil)
local p = visits.plan(st, reply({ short(1, 19, HERE) }, 1), ctx())
t.check(p.kind == "none" and st.stations[HERE].n == 1 and st.stations[HERE].d == 20, "first visit without severity 3: baseline only")
st = visits.load(nil)
p = visits.plan(st, reply({ rec(1, 19, "faction.blockade_start", 3, { station = HERE, faction = "apex", until_day = 25 }),
  short(2, 19, HERE) }, 2), ctx())
t.check(p.kind == "first" and ids(p.records) == "1", "first visit: one severity 3 line")
p = visits.plan(st, reply({ short(3, 20, HERE) }, 3), ctx())
t.check(p.kind == "none" and st.stations[HERE].n == 3, "same day: nothing shown, seen n advances")
local five = {}
for i = 4, 8 do five[#five + 1] = short(i, 22, HERE, "c" .. i) end
p = visits.plan(st, reply(five, 8), ctx({ economy_day = 26 }))
t.check(p.kind == "summary" and #p.records == 3 and p.more == 2 and p.days_ago == 6 and not p.gap, "3 lines, +2 more, no gap")
p = visits.plan(st, reply({ short(20, 29, HERE) }, 20), ctx({ economy_day = 30 }))
t.check(p.gap, "missing records reported")
p = visits.plan(st, reply({ short(21, 30, HERE), short(20, 29, HERE) }, 21, true), ctx({ economy_day = 31 }))
t.check(not p.gap, "compacted log without a hole in the window: no warning")
p = visits.plan(st, reply({ short(24, 31, HERE), short(21, 30, HERE) }, 24, true), ctx({ economy_day = 32 }))
t.check(p.gap, "compacted log with a hole in the window: warning")
p = visits.plan(st, reply({ short(1, 1, HERE) }, 1, false, "u_e2"), ctx({ economy_day = 33 }))
t.check(p.reset and p.kind == "none" and st.log_uid == "u_e2", "new log_uid clears the visits")

-- plural
local forms = { sk = { "pred 1 dňom", "pred 2 dňami", "pred 5 dňami" }, cs = { "před 1 dnem", "před 2 dny", "před 5 dny" },
  en = { "1 day ago", "2 days ago", "5 days ago" } }
for lang, want in pairs(forms) do
  i18n.load(lang)
  t.check(i18n.plural("gossip.ago", 1) == want[1] and i18n.plural("gossip.ago", 2) == want[2]
    and i18n.plural("gossip.ago", 5) == want[3], lang .. " plural 1/2/5")
end
i18n.load("sk")
local asked = {}
local real_t = i18n.t
i18n.t = function(key) asked[#asked + 1] = key; return real_t(key) end
for _, n in ipairs({ 4, 21, 22, 25 }) do i18n.plural("gossip.ago", n) end
i18n.t = real_t
t.check(table.concat(asked, " ") == "gossip.ago.few gossip.ago.many gossip.ago.many gossip.ago.many", "sk 4 few, 21/22/25 many")

-- kazdy typ ma vetu vo vsetkych balikoch
for _, lang in ipairs(i18n.languages()) do
  i18n.load(lang)
  local missing = {}
  for type_ in pairs(cfg.types) do
    if i18n.t("event." .. type_) == "event." .. type_ then missing[#missing + 1] = type_ end
  end
  t.check(#missing == 0, lang .. ": every gossip type has an event sentence " .. table.concat(missing, " "))
end

-- glue: prichod -> request -> radio -> property
local props, radios, requests, logs, answer = {}, {}, {}, {}, nil
local function promise(value)
  return { finished = function() return value ~= nil end, succeeded = function() return true end,
    result = function() return value end, error = function() return nil end }
end
local function newGlue()
  return summary.new({ cfg = cfg, types = types,
    get_property = function(k) return props[k] end, set_property = function(k, v) props[k] = v end,
    request = function(msg, args) requests[#requests + 1] = { msg = msg, args = args }; return promise(answer) end,
    radio = function(m) radios[#radios + 1] = m end,
    planet_name = function(c) return "^orange;Fenrir " .. c.location[1] end,
    item_name = function(id) if id == "gone" then return nil end return "^green;Bread" end,
    player_name = function() return "Ann" end, mirror_entry = function() return nil end,
    log = function(m) logs[#logs + 1] = m end })
end
local function run(glue, key) for _ = 1, 8 do glue:step(1, key) end end
props["sb2_language"] = "en"
SB2_TEST_LANGUAGE = "en"
local glue = newGlue()
answer = { ok = true, log_uid = "u_e1", last = 1, records = { short(1, 1, HERE) } }
glue:arrive(HERE, 2, "w1")
glue:step(1, "w1")
t.check(#requests == 0, "waits before asking")
run(glue, "w1")
t.check(#requests == 1 and requests[1].msg == "sb2.universe.eventLog" and requests[1].args.limit == 100, "one request per arrival")
glue:arrive(HERE, 3, "w1")
run(glue, "w1")
t.check(#requests == 1 and #radios == 0 and props.sb2_station_visits.stations[HERE].d == 3, "staying: no new request, day touched")
answer = { ok = true, log_uid = "u_e1", last = 6, records = {
  rec(6, 8, "market.price_shock", 1, { station = HERE, item = "gone", pct = 80, reason = "blockade" }),
  rec(5, 8, "market.player_pressure", 2, { station = HERE, item = "bread", pct = 20, player = "Bob^red;<x>" }),
  short(4, 7, HERE), short(3, 7, HERE, "ore"),
  rec(2, 6, "faction.blockade_start", 3, { station = HERE, faction = "apex", until_day = 15 }) } }
glue:step(1, "w2")
glue:arrive(HERE, 9, "w3")
run(glue, "w3")
local text = radios[1] and radios[1].text or ""
t.check(#radios == 1 and text:find("Since your last visit (6 days ago):", 1, true) == 1, "summary header")
t.check(text:find("- day 6: Apex blockades Fenrir 0 until day 15", 1, true) ~= nil, "blockade line shown")
t.check(not text:find("^", 1, true) and not text:find("<", 1, true) and not text:find("CelestialWorld", 1, true),
  "no color codes, tags or technical ids")
t.check(text:find("(+2 more in the Log)", 1, true) ~= nil, "rest counted")
t.check(props.sb2_station_visits.stations[HERE].n == 6 and props.sb2_station_visits.stations[HERE].d == 9, "visit saved")

-- odchod zrusi cakanie; vypnuty prepinac; necitatelna property sa neprepise
requests, radios = {}, {}
glue:arrive(NEAR, 9, "w4"); glue:step(1, "w5"); run(glue, "w5")
t.check(#requests == 0, "leaving before the delay cancels")
props.sb2_gossip_settings = { version = 1, summary = false, ambient = true }
glue:arrive(HERE, 12, "w6"); run(glue, "w6")
t.check(#requests == 0, "summary switched off: no request")
props.sb2_gossip_settings = nil
props.sb2_station_visits = { version = 9 }
glue:arrive(HERE, 12, "w7"); run(glue, "w7")
t.check(#radios == 0 and props.sb2_station_visits.version == 9, "unreadable property is left untouched")
props.sb2_station_visits = nil
answer = { ok = true, disabled = true, records = {}, total = 0 }
glue = newGlue()
glue:arrive(HERE, 12, "w8"); run(glue, "w8")
t.check(#radios == 0 and props.sb2_station_visits == nil, "disabled event log: nothing")

-- sonda G0
i18n.load("en")
local said, plog = {}, {}
local env = { players = function() return { 1 } end, position = function() return { 0, 0 } end,
  npcs = function() return { 77 } end, say = function(id, line) said[#said + 1] = { id, line }; return true end,
  log = function(m) plog[#plog + 1] = m end }
probe.run(env, i18n.t)
t.check(said[1][1] == 77 and plog[1] == "[SB2_GOSSIP] probe: CALLED npc=77 returned=true", "probe speaks and logs")
env.say = function() error("boom") end
probe.run(env, i18n.t)
t.check(plog[2]:find("probe: FAILED", 1, true) ~= nil, "probe failure logged")
env.npcs = function() return {} end
probe.run(env, i18n.t)
t.check(plog[3]:find("probe: NO_NPC", 1, true) ~= nil, "no npc logged")

t.finish()
