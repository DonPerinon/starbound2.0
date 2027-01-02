-- mod/tests/sb2_sector_rules_test.lua – denny krok 3c, tituly, nebezpecenstvo, tendencie, stav, zrkadlo,
-- preklady a vykon (docs/named-sectors.md 17.1, body 8-13, 15, 17-19).
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local sb2_sectors = require("sb2_sectors")
local sb2_sector_config = require("sb2_sector_config")
local sb2_sector_state = require("sb2_sector_state")
local sb2_sector_rules = require("sb2_sector_rules")
local sb2_sector_view = require("sb2_sector_view")
local sb2_sector_host = require("sb2_sector_host")
local sb2_faction_state = require("sb2_faction_state")
local sb2_convoy_risk = require("sb2_convoy_risk")
local sb2_storage = require("sb2_storage")
local sb2_event_log = require("sb2_event_log")
local sb2_util = require("sb2_util")
local sb2_i18n = require("sb2_i18n")
local t = require("sb2_test_harness")
local check, expectError = t.check, t.expectError

local cfg = sb2_sector_config.load()
local names = sb2_sector_config.loadNames()
local fcfg = SB2_TEST_CONFIGS["/configs/sb2_factions.config"]
local escort = sb2_convoy_risk.loadConfig()
local risk_cfg = sb2_sector_rules.riskConfig(escort)

local function T(key, ...)
  sb2_i18n.load("en")
  return sb2_i18n.t(key, ...)
end

-- stanica uprostred sektora (i, j): posun od stredu o par jednotiek
local function station(G, sid, i, j, k)
  local x, y = sb2_sectors.site(G, i, j)
  x, y = math.floor(x) + (k or 0), math.floor(y)
  return { station_id = sid, world_coords = { x, y, 5, 1 }, system_key = "system_" .. x .. "_" .. y .. "_5",
    exports = { "ore" }, category_snapshot = { ore = 1.6, medicine = 0.5, food = 1.0 }, snapshot_day = 0 }
end

local function world()
  local state = sb2_sector_state.new("seed-1", cfg, names, 0)
  local fs = sb2_faction_state.new(0, fcfg)
  local universe = { world_seed = "seed-1", known_stations = {} }
  return state, fs, universe, state.geometry
end

local function add(universe, fs, rec, influence)
  universe.known_stations[#universe.known_stations + 1] = rec
  fs.influence[rec.station_id] = influence or {}
end

local function runDay(state, fs, universe, day, extra)
  local args = { state = state, universe = universe, faction_state = fs, day = day, cfg = cfg, factions = fcfg,
    names = names, risk_cfg = risk_cfg, cache = {} }
  for k, v in pairs(extra or {}) do args[k] = v end
  return sb2_sector_rules.run(args)
end

local function ofType(events, name)
  for _, e in ipairs(events) do if e.t == name then return e end end
end

local APEX, FLORAN = { apex = 1.0 }, { floran = 1.0 }
local S = "sc_0_0"

-- 8. vlastnik s hysterezou
do
  local state, fs, universe, G = world()
  add(universe, fs, station(G, "a", 0, 0, 0), APEX)
  add(universe, fs, station(G, "b", 0, 0, 1), APEX)
  add(universe, fs, station(G, "c", 0, 0, 2), FLORAN)
  runDay(state, fs, universe, 1)
  local e = state.sectors[S]
  check(e ~= nil and e.owner == nil and e.owner_cand == "apex", "8: 0.67 for one day is only a candidate")
  local ev = runDay(state, fs, universe, 2)
  check(e.owner == "apex" and e.owner_since == 2, "8: 0.67 for two days gives Apex the sector")
  local oe = ofType(ev, "sector.owner_changed")
  check(oe and oe.p.newowner == "apex" and oe.p.old == "none" and oe.p.share == 67, "8: owner_changed event")
  -- 2 apex, 1 floran, 1 bez sfery -> 0.5: medzi share_loss a share
  add(universe, fs, station(G, "d", 0, 0, 3), {})
  runDay(state, fs, universe, 3)
  runDay(state, fs, universe, 4)
  check(e.owner == "apex", "8: share 0.50 keeps the owner")
  add(universe, fs, station(G, "e", 0, 0, 4), {})  -- 2/5 = 0.4
  runDay(state, fs, universe, 5)
  check(e.owner == "apex", "8: one day below share_loss is not enough")
  runDay(state, fs, universe, 6)
  check(e.owner == nil, "8: two days below share_loss lose the owner")
  local one, f1, u1, G1 = world()
  add(u1, f1, station(G1, "x", 0, 0, 0), APEX)
  for d = 1, 5 do runDay(one, f1, u1, d) end
  check(one.sectors[S].owner == nil, "8: a single station never owns a sector")
end

-- 8b. commit dna je vsetko alebo nic: chyba v jednom sektore vrati aj uz zapisane sektory a zahodi udalosti
do
  local state, fs, universe, G = world()
  add(universe, fs, station(G, "a", 0, 0, 0), APEX)
  add(universe, fs, station(G, "b", 0, 0, 1), APEX)
  add(universe, fs, station(G, "z", 5, 0, 0), FLORAN)
  runDay(state, fs, universe, 1)
  local before = sb2_util.deepCopy(state.sectors)
  local bad = nil
  for id in pairs(state.sectors) do if id ~= S and (bad == nil or id > bad) then bad = id end end
  check(bad ~= nil and bad > S, "8b: a second sector is committed after " .. S)
  local plain = state.sectors[bad]
  state.sectors[bad] = setmetatable({}, { __index = plain, __newindex = function() error("boom") end })
  local ok, err = pcall(runDay, state, fs, universe, 2)
  check(not ok and tostring(err):find("rolled back", 1, true) ~= nil, "8b: the failing commit is reported")
  check(state.sectors[S].owner == nil and state.sectors[S].owner_cand == before[S].owner_cand
    and state.sectors[S].owner_cand_days == before[S].owner_cand_days and state.sectors[S].upd == before[S].upd,
    "8b: the sector committed before the failure is rolled back")
end

-- 9. firma iba z kvadrantov
do
  local state, fs, universe, G = world()
  add(universe, fs, station(G, "a", 0, 0, 0), APEX)
  add(universe, fs, station(G, "b", 0, 0, 1), APEX)
  runDay(state, fs, universe, 1)
  runDay(state, fs, universe, 2)
  local co = { company_sectors = { [S] = true }, company_name = "Acme" }
  runDay(state, fs, universe, 3, co)
  local e = state.sectors[S]
  check(e.owner == "@co" and e.title == "company|Acme", "9: company owns and renames the sector at once")
  for d = 4, 6 do runDay(state, fs, universe, d, co) end
  check(e.owner == "@co", "9: NPC shares never take a company sector")
  runDay(state, fs, universe, 7)
  check(e.owner == nil, "9: losing the quadrant frees the sector, NPC counting restarts")
  runDay(state, fs, universe, 8)
  check(e.owner == "apex", "9: NPC rule takes over again after two days")
  local pure, f2, u2, G2 = world()
  f2.power_owned = { p = true, q = true }
  add(u2, f2, station(G2, "p", 0, 0, 0), {})
  add(u2, f2, station(G2, "q", 0, 0, 1), {})
  for d = 1, 4 do runDay(pure, f2, u2, d) end
  check(pure.sectors[S].owner == nil, "9: company stations without a quadrant do not make the sector company owned")
end

-- 10. tituly
do
  local state, fs, universe, G = world()
  local nb = sb2_sectors.neighbours(G, S)
  local function job(owners, st, extra)
    local j = { cfg = cfg, faction_state = fs, factions = fcfg, geometry = G, stats = {}, gangs = {},
      company_name = "Acme" }
    for k, v in pairs(extra or {}) do j[k] = v end
    return sb2_sector_rules.titleSpec(j, S, st, owners)
  end
  local function st(presence, spheres)
    return { presence = presence or {}, spheres = spheres or {} }
  end
  local n1 = nb[1]
  local ni, nj = sb2_sectors.parseId(n1)
  check(ni ~= nil, "10: neighbour exists")
  check(job({ [S] = "@co" }, st()) == "company|Acme", "10: company")
  check(job({ [S] = "apex" }, st()) == "core|apex", "10: core")
  check(job({ [S] = "apex", [n1] = "floran" }, st()) == "frontier|apex", "10: frontier (other owner next door)")
  fs.factions.apex.at_war_with, fs.factions.floran.at_war_with = "floran", "apex"
  check(job({ [S] = "apex", [n1] = "floran" }, st()) == "front|apex", "10: front beats frontier")
  check(job({ [S] = "apex" }, st(nil, { apex = true, floran = true })) == "front|apex",
    "10: front when an enemy has a station inside")
  fs.factions.apex.at_war_with, fs.factions.floran.at_war_with = nil, nil
  check(job({}, st({ { "apex", 0.4 }, { "floran", 0.35 } })) == "contested", "10: contested")
  check(job({}, st({ { "apex", 0.5 }, { "floran", 0.3 } })) == "sphere|apex", "10: sphere")
  check(job({}, st({ { "apex", 0.2 } })) == "wild", "10: wild")
  local gang = { gangs = { [S] = { { id = "Steel Snakes", strength = 0.8, known = true } } } }
  check(job({}, st({ { "apex", 0.5 } }), gang) == "lawless|Steel Snakes", "10: lawless with gang name beats sphere")
  gang.gangs[S][1].known = false
  check(job({}, st(), gang) == "lawless|?", "10: gang without intel keeps its name hidden")
  check(sb2_sector_view.titleText("lawless|?", T) == T("sector.title.lawless"), "10: nameless lawless title")
  gang.gangs[S][1].strength = 0.4
  check(job({}, st(), gang) == "wild", "10: weak gang does not make a sector lawless")
  -- title_days: novy sektor dostane titul hned bez udalosti, zmena az druhy den
  add(universe, fs, station(G, "a", 0, 0, 0), { apex = 0.5 })
  local ev = runDay(state, fs, universe, 1)
  check(state.sectors[S].title == "sphere|apex" and #ev == 0, "10: first title is set at once without an event")
  fs.influence.a = {}
  runDay(state, fs, universe, 2)
  check(state.sectors[S].title == "sphere|apex", "10: one day does not change the title")
  ev = runDay(state, fs, universe, 3)
  local te = ofType(ev, "sector.title_changed")
  check(state.sectors[S].title == "wild" and te and te.p.prev == "sphere|apex" and te.p.to == "wild",
    "10: two days change the title and log one event")
  -- dobiehanie dni: jedna udalost v poslednom dni
  fs.influence.a = { apex = 0.5 }
  local a = runDay(state, fs, universe, 4, { last = false })
  local b = runDay(state, fs, universe, 5, { last = false })
  fs.influence.a = {}
  local c = runDay(state, fs, universe, 6, { last = false })
  local d = runDay(state, fs, universe, 7, { last = true })
  check(#a == 0 and #b == 0 and #c == 0 and #d == 0 and state.sectors[S].title == "wild",
    "10: catch-up that ends where it started logs nothing")
end

-- 11. nebezpecenstvo
do
  check(sb2_sector_rules.dangerLevel(cfg, 0) == 0 and sb2_sector_rules.dangerLevel(cfg, 0.02) == 0
    and sb2_sector_rules.dangerLevel(cfg, 0.03) == 1 and sb2_sector_rules.dangerLevel(cfg, 0.46) == 5,
    "11: danger thresholds")
  local state, fs, universe, G = world()
  add(universe, fs, station(G, "a", 0, 0, 0), APEX)
  runDay(state, fs, universe, 1)
  local e = state.sectors[S]
  check(e.danger == 0 and #e.danger_src == 0, "11: no war, blockade or gang = level 0 (no base risk)")
  fs.factions.apex.at_war_with, fs.factions.floran.at_war_with = "floran", "apex"
  fs.events[#fs.events + 1] = { id = 1, type = "blockade", faction = "floran",
    regional_key = universe.known_stations[1].system_key, expires_day = 100, start_day = 1 }
  runDay(state, fs, universe, 2)
  local expect = sb2_convoy_risk.compute(risk_cfg, { blocked_by = "floran", war = { { f = "apex", at = "floran" } } })
  check(e.danger == sb2_sector_rules.dangerLevel(cfg, expect.p), "11: same model as convoy risk")
  check(e.danger_src[1][1] == "blockade" and e.danger_src[1][2] == "floran" and e.danger_src[2][1] == "war"
    and e.danger_src[2][2] == "apex|floran", "11: reasons sorted by weight")
  local gangs = function() return { { id = "g1", strength = 1, raid_chance = 1, known = true },
    { id = "g2", strength = 0.9, raid_chance = 1, known = true } } end
  local ev = runDay(state, fs, universe, 3, { gang_sources = gangs })
  check(e.danger == 5 and #e.danger_src == 3, "11: gangs raise the level, top 3 reasons kept")
  local de = ofType(ev, "sector.danger_rose")
  check(de and de.p.new == 5, "11: danger_rose on the transition to 4+")
  ev = runDay(state, fs, universe, 4, { gang_sources = gangs })
  check(ofType(ev, "sector.danger_rose") == nil, "11: not repeated while it stays high")
end

-- 12. tendencie
do
  local state, fs, universe, G = world()
  add(universe, fs, station(G, "a", 0, 0, 0), APEX)
  add(universe, fs, station(G, "b", 0, 0, 1), APEX)
  universe.known_stations[2].snapshot_day = -20
  universe.known_stations[2].category_snapshot = { ore = 0.1 }
  runDay(state, fs, universe, 3)
  local td = state.sectors[S].tend
  check(td.n == 1 and td.d == 0, "12: only fresh snapshots count")
  check(td.cheap[1][1] == "ore" and td.cheap[1][3] == "export" and #td.cheap == 1, "12: surplus = cheap, export reason")
  check(td.dear[1][1] == "medicine" and #td.dear == 1, "12: shortage = expensive; balanced food is neither")
  runDay(state, fs, universe, 30)
  check(state.sectors[S].tend.n == 0 and #state.sectors[S].tend.cheap == 0, "12: old data give no estimate")
  check(state.sectors[S].goods[1] == "ore", "12: typical goods = exported categories")
end

-- 13. gramatika titulov
do
  local sk = function(key, ...) sb2_i18n.load("sk"); return sb2_i18n.t(key, ...) end
  local cs = function(key, ...) sb2_i18n.load("cs"); return sb2_i18n.t(key, ...) end
  check(sb2_sector_view.titleText("frontier|apex", sk) == "Apexské pohraničie", "13: sk neuter")
  check(sb2_sector_view.titleText("front|apex", sk) == "Apexský front", "13: sk masculine")
  check(sb2_sector_view.titleText("front|apex", cs) == "Apexská fronta", "13: cs feminine")
  check(sb2_sector_view.titleText("sphere|floran", T) == "Floran Space", "13: en")
  -- chybajuce pridavne meno (frakcia z extension modu): mäkky fallback na meno frakcie, jeden warning, radio zije
  local warns = {}
  sb2_sector_view.on_warn = function(m) warns[#warns + 1] = m end
  local ok1, a = pcall(sb2_sector_view.titleText, "core|nobodies", T)
  local ok2, b = pcall(sb2_sector_view.titleText, "sphere|nobodies", T)
  sb2_sector_view.on_warn = nil
  check(ok1 and ok2 and a:find("nobodies", 1, true) ~= nil and b:find("nobodies", 1, true) ~= nil,
    "13: missing adjective falls back to the faction name (" .. tostring(a) .. ")")
  check(#warns == 1 and warns[1]:find("faction.nobodies.adj", 1, true) ~= nil, "13: one warning for the missing key")
  local lines = sb2_sector_view.radioLines("Kessel", { t = "core|nobodies", st = 2, o = "nobodies",
    sh = { { "nobodies", 0.7 } }, dg = 1 }, false, T)
  check(#lines >= 1 and lines[1]:find("Kessel", 1, true) ~= nil, "13: radio lines survive an unknown faction")
  local card = sb2_sector_view.card({ sector = { n = "Kessel", st = 2 }, owner_share = 0.6, owner_min_stations = 3,
    stations = {}, neighbours = {}, history = {} }, T, {})
  local text = ""
  for _, r in ipairs(card) do text = text .. r.text .. "\n" end
  check(text:find("60 %", 1, true) ~= nil and text:find("at least 3 stations", 1, true) ~= nil,
    "13: no-owner line uses the configured min_stations")
  check(sb2_sector_view.titleText("company|", T) == "Company holdings"
    and sb2_sector_view.titleText("company|", sk) == "Majetok firmy"
    and sb2_sector_view.titleText("company|Acme", T) == "Acme holdings", "13: company title without a name is translated")
end

-- 15. stav: strop, fail-closed
do
  local state = sb2_sector_state.new("s", cfg, names, 0)
  for i = 1, 300 do
    local e = sb2_sector_state.entry(state, names, cfg, "sc_" .. i .. "_0", true)
    e.owner, e.discovered_day, e.history = "apex", 1, {}
    for k = 1, 10 do e.history[k] = { d = k, k = "title", from = "wild", to = "sphere|apex" } end
  end
  local name = state.sectors.sc_1_0.name
  check(sb2_sector_state.trim(state, cfg), "15: oversize state is trimmed")
  local e = state.sectors.sc_1_0
  check(e.name == name and e.owner == "apex" and e.discovered_day == 1 and state.geometry.cell == 80
    and #(e.history or {}) <= 5, "15: names, owners, discovery and geometry survive the trim")
  local small = { limits = { max_sectors = 300 } }
  check(sb2_sector_state.entry(state, names, small, "sc_999_0", true) == nil, "15: no new empty sector over the limit")
  check(sb2_sector_state.entry(state, names, small, "sc_999_0", true, true) ~= nil, "15: a station forces the entry")

  local function hostWith(stored)
    local mem = { [sb2_sector_state.KEY] = stored }
    local saves, logs = { n = 0 }, {}
    local inner = { load = function(k) return sb2_util.deepCopy(mem[k]) end,
      save = function(k, v) saves.n = saves.n + 1; mem[k] = sb2_util.deepCopy(v) end }
    local h = sb2_sector_host.new({ inner = inner, cfg = cfg, names = names, factions = fcfg, risk_cfg = risk_cfg,
      log = function(m) logs[#logs + 1] = m end })
    return h, mem, saves, logs
  end
  local universe, fs = { world_seed = "s", known_stations = {} }, sb2_faction_state.new(0, fcfg)
  for label, bad in pairs({ ["newer schema"] = { schema_version = 9, geometry = {}, sectors = {} },
    corrupt = { schema_version = 2, geometry = "x", sectors = {} },
    ["corrupt v1"] = { schema_version = 1, geometry = "x", sectors = {} } }) do
    local h, mem, saves = hostWith(bad)
    check(h:init(universe, fs, 1) == false and not h:isEnabled(), "15: " .. label .. " disables sectors")
    h.dirty = true
    h:save()
    check(mem[sb2_sector_state.KEY].schema_version == bad.schema_version
      and type(mem[sb2_sector_state.KEY].geometry) == type(bad.geometry) and saves.n == (label == "corrupt v1" and 1 or 0), "15: " .. label .. " is never overwritten (only a v1 backup)")
  end
  local h, mem, _, logs = hostWith(nil)
  check(h:init(universe, fs, 4), "15: new state is created")
  h:save()
  check(mem[sb2_sector_state.KEY].geometry.locked_day == 4, "15: geometry is locked in the saved state")
  local other = sb2_util.deepCopy(cfg)
  other.geometry.cell_units = 120
  local h2 = sb2_sector_host.new({ inner = h.env.inner, cfg = other, names = names, factions = fcfg,
    risk_cfg = risk_cfg, log = function(m) logs[#logs + 1] = m end })
  h2:init(universe, fs, 9)
  check(h2.state.geometry.cell == 80 and table.concat(logs, "\n"):find("using locked", 1, true) ~= nil,
    "15: changed config geometry keeps the locked one")

  -- objavenie (idempotentne), /sb2, karta
  local r1 = h:enter(universe, 5, { system_key = "system_10_20_0", player = "Ann", uuid = "u1" })
  local r2 = h:enter(universe, 6, { system_key = "system_10_20_0", player = "Bob", uuid = "u2" })
  check(r1.ok and r1.discovered and r2.ok and not r2.discovered and r1.name == r2.name, "15: first discovery wins")
  check(h.state.sectors[r1.sector_id].discovered_by == "Ann", "15: discoverer stored")
  check(h:enter(universe, 5, { system_key = "system_unknown" }).ok == false, "15: unknown system is refused")
  local text = h:command(universe, { words = {}, uuid = "u1" }, T)
  check(text:find(r1.sector_id, 1, true) ~= nil and text:find(r1.name, 1, true) ~= nil, "/sb2 sectors shows the sector")
  add(universe, fs, station(h.state.geometry, "a", 0, 0, 0), APEX)
  add(universe, fs, station(h.state.geometry, "b", 0, 0, 1), APEX)
  h:onStation(universe, fs, 6)
  check(h:command(universe, { words = { "stats" } }, T):find("1", 1, true) ~= nil, "/sb2 sectors stats")
  local info = h:info(universe, fs, { station_id = "a" })
  check(info.ok and #info.stations == 2 and info.sector.st == 2 and info.sector.t ~= nil, "card data for a station")
  check(h.state.sectors[info.sector_id].owner == nil, "registration does not advance the owner hysteresis")
  local rows = sb2_sector_view.card(info, T, {})
  check(#rows > 5, "card rows are built")
  check(h:info(universe, fs, {}).ok == false, "card without a position is an error")
end

-- 17. rozpocet zrkadla
do
  local mem = {}
  local inner = { load = function(k) return mem[k] end, save = function(k, v) mem[k] = v end }
  local h = sb2_sector_host.new({ inner = inner, cfg = cfg, names = names, factions = fcfg, risk_cfg = risk_cfg,
    log = function() end })
  h:init({ world_seed = "m", known_stations = {} }, sb2_faction_state.new(0, fcfg), 0)
  for i = 1, 90 do
    local e = sb2_sector_state.entry(h.state, names, cfg, "sc_" .. i .. "_3", true)
    e.title, e.owner, e.stations, e.danger, e.upd = "frontier|novakid", "novakid", 8, 3, i
    e.presence = { { "novakid", 0.62 }, { "floran", 0.21 }, { "apex", 0.12 } }
    e.danger_src = { { "blockade", "floran", 0.09 }, { "war", "floran|novakid", 0.07 }, { "gang", "g", 0.05 } }
    e.goods = { "refined_metal", "advanced_component", "medicine" }
    e.tend = { cheap = { { "ore", -0.4, "export" }, { "fuel", -0.2, "" } },
      dear = { { "medicine", 0.6, "blockade_floran" }, { "food", 0.3, "" } }, n = 3, d = 5 }
  end
  local ent = h:mirrorEntries()
  local full, size, newest = 0, 0, ent["sc/sc_90_3"] ~= nil and ent["sc/sc_1_3"] == nil
  for k, v in pairs(ent) do
    if k:sub(1, 3) == "sc/" then full = full + 1; size = size + sb2_storage.estimateJsonSize(v) + #k + 4 end
  end
  check(full == 60 and newest, "17: at most 60 newest sectors with stations")
  print(string.format("      mirror: 60 sectors = %d B", size))
  check(size <= 12 * 1024 + 60 * 8, "17: 60 sector rows within 12 KB")
  check(ent["sc/sc_90_3"].sh ~= nil and ent["sc/sc_31_3"] ~= nil and ent["sc/sc_31_3"].t ~= nil,
    "17: newest sectors carry details, every row keeps name and title")
  check(ent["m.sg"].c == 80 and ent["m.sg"].s == h.state.geometry.seed, "17: m.sg carries the locked geometry")
  local mirror = require("sb2_mirror").collect({ economy_last_day = 1, universe_id = "u", known_stations = {} },
    sb2_faction_state.new(0, fcfg), nil, ent)
  check(mirror.m.sg ~= nil and mirror["m.sg"] == nil, "17: geometry is a field of the meta entry")
end

-- 18. preklady: vsetky kluce pouzite modulmi existuju v en/sk/cs; udalosti sa sformatuju
do
  local packs = {}
  for _, lang in ipairs({ "en", "sk", "cs" }) do packs[lang] = SB2_TEST_CONFIGS["/configs/lang/" .. lang .. ".config"].strings end
  local missing = {}
  for _, path in ipairs({ "sector_view", "sector_host", "sector_client", "sector_panel" }) do
    local f = io.open("mod/scripts/sb2_" .. path .. ".lua")
    local src = f:read("*a")
    f:close()
    for key in src:gmatch('"(sector%.[%w_%.]+[%w_])"') do
      if not key:match("%.$") and key ~= "sector.title.adj_noun" and key ~= "sector.discovered" then
        for lang, p in pairs(packs) do
          if p[key] == nil and p[key .. ".g"] == nil then missing[#missing + 1] = lang .. ":" .. key end
        end
      end
    end
  end
  for key in pairs(packs.en) do
    if key:match("sector") then
      for _, lang in ipairs({ "sk", "cs" }) do if packs[lang][key] == nil then missing[#missing + 1] = lang .. ":" .. key end end
    end
  end
  check(#missing == 0, "18: sector keys exist in en/sk/cs " .. table.concat(missing, " "))
  for i = 0, 5 do check(packs.cs["sector.danger." .. i] ~= nil, "18: danger word " .. i) end
  local types = sb2_event_log.loadTypes()
  local samples = {
    ["sector.discovered"] = { name = "Kesova", player = "Ann" },
    ["sector.owner_changed"] = { name = "Kesova", newowner = "apex", old = "none", share = 67 },
    ["sector.title_changed"] = { name = "Kesova", prev = "wild", to = "frontier|apex" },
    ["sector.danger_rose"] = { name = "Kesova", new = 4, src = "war" },
  }
  for name, p in pairs(samples) do
    local args = sb2_event_log.formatArgs(types, { t = name, p = p },
      { lang = function(key) return T(key) end, faction = function(f) return T("faction." .. f) end })
    local text = T("event." .. name, (table.unpack or unpack)(args))
    check(text:find("Kesova", 1, true) ~= nil and not text:find("%s", 1, true), "18: " .. name .. ": " .. text)
  end
end

-- 19. vykon denneho kroku: 200 stanic, 60 sektorov
do
  local state, fs, universe, G = world()
  local owners = { APEX, FLORAN, { human = 0.5, apex = 0.3 } }
  for k = 1, 200 do
    local s = (k - 1) % 60
    add(universe, fs, station(G, "st" .. k, s % 10, math.floor(s / 10), k % 3), owners[1 + k % 3])
  end
  fs.factions.apex.at_war_with, fs.factions.floran.at_war_with = "floran", "apex"
  local cache = {}
  runDay(state, fs, universe, 1, { cache = cache })
  -- najhorsia jednotka = max cez poradie jednotiek z minima cez behy (bez nahodnych pauz casovaca / GC)
  local t0, runs, best = os.clock(), 20, {}
  for d = 2, 1 + runs do
    local job = sb2_sector_rules.newDayJob({ state = state, universe = universe, faction_state = fs, day = d,
      cfg = cfg, factions = fcfg, names = names, risk_cfg = risk_cfg, cache = cache })
    local i = 1
    while i <= #job.units do
      local u0 = os.clock()
      job.units[i]()
      local dt = os.clock() - u0
      if best[i] == nil or dt < best[i] then best[i] = dt end
      i = i + 1
    end
  end
  local ms = (os.clock() - t0) * 1000 / runs
  local worst = 0
  for i = 1, #best do worst = math.max(worst, best[i]) end
  print(string.format("      sector day, 200 stations / 60 sectors: %.2f ms total, worst unit %.2f ms", ms, worst * 1000))
  check(ms < 25, "19: sector day total stays far below one slice budget per frame")
  check(worst * 1000 < 4 + 2, "19: every unit fits the 4 ms slice (timer resolution)")
end

-- 20. KI-082: stav v1 s buducimi riadkami z predpovede almanachu -> migracia v2 so zalohou + oprava v init
do
  local G0 = sb2_sector_state.new("seed-r", cfg, names, 0).geometry
  local v1 = { schema_version = 1, geometry = G0, migration_history = {}, sectors = {
    sc_0_0 = { name = "Alpha", owner = "apex", owner_since = 12, owner_cand = "floran", owner_cand_days = 2,
      title = "sphere|apex", title_since = 11, title_cand = "frontier|apex", title_cand_days = 1, loss_days = 2, upd = 12,
      history = { { d = 4, k = "owner", from = "none", to = "apex" }, { d = 11, k = "title", from = "wild", to = "sphere|apex" },
        { d = 12, k = "owner", from = "floran", to = "apex" } } },
    sc_1_0 = { name = "Beta", owner = "floran", owner_since = 3, upd = 10, history = { { d = 3, k = "owner", from = "none", to = "floran" } } },
  } }
  local mem = { [sb2_sector_state.KEY] = sb2_util.deepCopy(v1) }
  local logs = {}
  local inner = { load = function(k) return sb2_util.deepCopy(mem[k]) end, save = function(k, v) mem[k] = sb2_util.deepCopy(v) end }
  local h = sb2_sector_host.new({ inner = inner, cfg = cfg, names = names, factions = fcfg, risk_cfg = risk_cfg,
    log = function(m) logs[#logs + 1] = m end })
  local universe = { world_seed = "seed-r", known_stations = {} }
  check(h:init(universe, sb2_faction_state.new(0, fcfg), 10), "20: v1 state with future rows loads")
  local bak = mem[sb2_sector_state.KEY .. "_bak_v1"]
  check(bak ~= nil and bak.schema_version == 1 and #bak.sectors.sc_0_0.history == 3, "20: verified v1 backup kept as stored")
  local a, b = h.state.sectors.sc_0_0, h.state.sectors.sc_1_0
  check(#a.history == 1 and a.history[1].d == 4, "20: history rows after the current day are removed")
  check(a.owner_since == 10 and a.title_since == 10 and a.upd == 10, "20: future days are clamped to the current day")
  check(a.owner_cand == nil and a.owner_cand_days == nil and a.title_cand == nil and a.title_cand_days == nil
    and a.loss_days == nil, "20: hysteresis candidates reset")
  check(a.owner == "apex" and a.title == "sphere|apex" and a.name == "Alpha", "20: owner, title and name are kept")
  check(b.owner_since == 3 and b.upd == 10 and #b.history == 1, "20: sectors without future data are untouched")
  check(h.state.schema_version == 2 and h.state.forecast_repair == nil, "20: repair runs once, marker cleared")
  check(table.concat(logs, "\n"):find("forecast repair (KI-082): 2 future history row(s) removed", 1, true) ~= nil,
    "20: repair is logged")
  check(h:save() and mem[sb2_sector_state.KEY].forecast_repair == nil, "20: repaired state is saved")
  check(sb2_sector_state.repairForecast(h.state, 10) == nil, "20: a second repair is a no-op")
end

t.finish()
