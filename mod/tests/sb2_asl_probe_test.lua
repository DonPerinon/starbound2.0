-- mod/tests/sb2_asl_probe_test.lua – sondy utoku na stanicu a dobyvania planet (/sb2 probe): prieskum bojiska
-- sb2_asl_field nad syntetickymi mriezkami (chodba, otvoreny priestor, mala miestnost, dok, parita podlahy,
-- rovnaky dungeon, po castiach = naraz, rozpocet hodin), riadiaci bod, sb2_site_survey (kandidati z orbity,
-- triedenie NPC, vacsinovy dungeon, hranice, srdce), parsovanie a smerovanie prikazu, ulohy sond nad
-- falosnym svetom (S-A5, PC-P2 s navratom, PC-P3, caps) a PC-P1 na falosnom klientovi.
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local field = require("sb2_asl_field")
local survey = require("sb2_site_survey")
local probe = require("sb2_asl_probe")
local pplayer = require("sb2_asl_probe_player")
local diag = require("sb2_diag")
local i18n = require("sb2_i18n")
local wdiag = require("sb2_world_diag")
local commands = require("sb2_commands")
local sb2_config = require("sb2_config")

i18n.reset()
i18n.load("en")
local T = i18n.t
local function has(text, needle) return type(text) == "string" and text:find(needle, 1, true) ~= nil end

-- ---------------------------------------------------------------------------------------------
-- syntheticka mriezka w x h: '#' blok, '.' vzduch, '=' plosina, '~' voda, 'o' vzduch ineho dungeonu; mimo mriezky
-- `outside` (predvolene skala). Svet nema vysku (world_h nil), aby okraj sveta neorezal R pri malych mriezkach.
local function grid(w, h, paint, outside)
  local cells = {}
  for y = 0, h - 1 do cells[y] = {} for x = 0, w - 1 do cells[y][x] = "#" end end
  paint(function(x0, y0, x1, y1, ch)
    for y = y0, y1 do for x = x0, x1 do if cells[y] ~= nil and x >= 0 and x < w then cells[y][x] = ch end end end
  end)
  local function at(x, y)
    if y < 0 or y >= h or x < 0 or x >= w then return outside or "#" end
    return cells[y][x]
  end
  local q = { n = 0 }
  return {
    world_w = w, world_h = nil, q = q, at = at,
    solid = function(x, y) q.n = q.n + 1 return at(x, y) == "#" end,
    floor = function(x, y) q.n = q.n + 1 local c = at(x, y) return c == "#" or c == "=" end,
    liquid = function(x, y) q.n = q.n + 1 return at(x, y) == "~" and 1.0 or 0 end,
    dungeon = function(x, y) q.n = q.n + 1 return at(x, y) == "o" and 65535 or 7 end,
  }
end

local real = sb2_config.load("/configs/sb2_probes.config")
local cfg = probe.loadConfig(sb2_config.load)
t.check(cfg == real and cfg.field.scan.cells_max == 12000 and cfg.field.scan.spawn_min_path == 25, "config loads and validates")
local function scanCfg(over)
  local c = {}
  for k, v in pairs(cfg.field.scan) do c[k] = v end
  for k, v in pairs(over or {}) do c[k] = v end
  return c
end

-- hala 220 x 9 dlazdic (y 10..18), podlaha y 9, uzavreta stenami, svet 260 x 40
local function hall(floor_y)
  floor_y = floor_y or 9
  return grid(260, 40, function(fill) fill(20, floor_y + 1, 239, floor_y + 9, ".") end)
end

-- 1) chodba/hala: stanica, body na oboch stranach, cesta v rozsahu, rozostup, stojne
local g = hall()
local res = field.scanAll(scanCfg(), { 130, 10 }, g)
t.check(res.verdict == "station" and res.reason == nil, "hall: verdict station (got " .. tostring(res.verdict) .. "/" .. tostring(res.reason) .. ")")
t.check(#res.anchors == 6 and res.left == 3 and res.right == 3, "hall: 6 anchors, 3 per side (got " .. #res.anchors .. ")")
t.check(res.cells >= 400 and not res.hit_edge and not res.capped, "hall: flood " .. res.cells .. " cells, closed")
do
  local ok_d, ok_sp, ok_st = true, true, true
  for i = 1, #res.anchors do
    local a = res.anchors[i]
    if a.d < 25 or a.d > 90 then ok_d = false end
    if not field.isStanding(g, math.floor(a.x - 1), a.y, 2) then ok_st = false end
    for k = 1, i - 1 do
      local b = res.anchors[k]
      if (a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 < 15 * 15 then ok_sp = false end
    end
  end
  t.check(ok_d and ok_sp and ok_st, "hall: anchors within path 25..90, spacing >= 15, standing")
  t.check(res.anchors[1].d == 90 and res.anchors[1].side ~= res.anchors[2].side, "hall: farthest first, sides alternate")
end

-- 2) otvoreny priestor: podlaha bez stien -> zaplava narazi na okraj R
local open = grid(400, 60, function(fill) fill(0, 10, 399, 59, ".") end, ".")
res = field.scanAll(scanCfg(), { 200, 10 }, open)
t.check(res.verdict == "instance" and res.reason == "open_space" and res.hit_edge, "open space -> instance/open_space")
res = field.scanAll(scanCfg({ open_space_check = false }), { 200, 10 }, open)
t.check(res.reason ~= "open_space", "planet profile ignores the open edge")

-- 3) mala miestnost
local room = grid(100, 40, function(fill) fill(40, 10, 59, 18, ".") end)
res = field.scanAll(scanCfg(), { 50, 10 }, room)
t.check(res.verdict == "instance" and res.reason == "too_small", "small room -> too_small")

-- 4) dok: body blizsie ako 20 od priletu sa vyradia
res = field.scanAll(scanCfg(), { 130, 10 }, hall(), { dock = { 40, 10 } })
do
  local near = false
  for i = 1, #res.anchors do if (res.anchors[i].x - 40) ^ 2 < 400 then near = true end end
  t.check(not near and res.dock_rejected > 0, "dock clearance removes anchors near the arrival point")
end

-- 5) parita podlahy: podlaha na neparnom riadku dava rovnaky pocet bodov
res = field.scanAll(scanCfg(), { 130, 11 }, hall(10))
t.check(res.verdict == "station" and #res.anchors == 6, "floor on the other parity still gives 6 anchors")

-- 6) rovnaky dungeon: diera v strope do vakua ineho dungeonu
local leak = grid(260, 80, function(fill)
  fill(20, 10, 239, 18, ".")
  fill(128, 19, 131, 79, "o")
end, "o")
res = field.scanAll(scanCfg(), { 130, 10 }, leak)
t.check(res.verdict == "station" and not res.hit_edge and res.other_dungeon > 0, "same_dungeon keeps the flood inside the station")
res = field.scanAll(scanCfg({ same_dungeon = false }), { 130, 10 }, leak)
t.check(res.reason == "open_space" and res.hit_edge, "without same_dungeon the flood leaks to space")

-- 7) kvapalina blokuje zaplavu
local wet = grid(260, 40, function(fill) fill(20, 10, 239, 18, ".") fill(100, 10, 101, 18, "~") end)
res = field.scanAll(scanCfg(), { 130, 10 }, wet)
t.check(res.left == 0 or res.right == 0 or res.cells < 440, "liquid column splits the hall")

-- 8) po castiach = naraz; rozpocet hodin
do
  local a = field.scanAll(scanCfg(), { 130, 10 }, hall())
  local s = field.newScan(scanCfg(), { 130, 10 }, hall())
  local steps, max_units = 0, 0
  while true do
    local done, u = s:step({ units = 7 })
    steps = steps + 1
    if u > max_units then max_units = u end
    if done then break end
  end
  local same = #a.anchors == #s.result.anchors and a.cells == s.result.cells
  for i = 1, #a.anchors do same = same and a.anchors[i].key == s.result.anchors[i].key end
  t.check(same and steps > 50, "chunked scan gives the same result (" .. steps .. " slices)")
  t.check(max_units <= 7 + 4, "slice stays near the unit budget (max " .. max_units .. ")")
  local now = 0
  local clock = function() now = now + 0.0001 return now end  -- 0.1 ms na volanie
  local s2 = field.newScan(scanCfg(), { 130, 10 }, hall())
  local done, u = s2:step({ units = 100000, clock = clock, seconds = 0.0005 })
  t.check(not done and u > 0 and u < 100, "clock budget cuts the slice early (" .. u .. " units)")
end

-- 9) strop buniek
res = field.scanAll(scanCfg({ cells_max = 500 }), { 200, 10 }, open)
t.check(res.capped and res.cells == 500 and res.reason == "open_space", "cells_max caps the flood")
res = field.scanAll(scanCfg({ cells_max = 100 }), { 200, 10 }, open)
t.check(res.capped and res.reason == "too_small", "a flood capped below min_flood_cells is too_small first")

-- 10) ziadny bod: p0 v stene
res = field.scanAll(scanCfg(), { 5, 30 }, hall())
t.check(res.verdict == "instance" and res.reason == "no_point", "p0 inside rock -> no_point")
t.check(select(2, field.verdict({ cells = 500, anchors = { 1, 2, 3 }, left = 3, right = 0 }, scanCfg(), {})) == "few_anchors",
  "3 anchors on one side -> few_anchors")
t.check(field.verdict({ cells = 500, anchors = { 1, 2, 3, 4 }, left = 4, right = 0 }, scanCfg(), {}) == "station",
  "4 anchors on one side -> station")
t.check(select(2, field.verdict({ cells = 500, anchors = {}, left = 0, right = 0 }, scanCfg(), { protected = false })) == "unprotected",
  "unprotected station -> unprotected")

-- 11) validacia
t.expectError(function() field.validateScan(scanCfg({ spawn_min_path = 95 })) end, "spawn_min_path", "min path >= max path")
t.expectError(function() field.validateScan(scanCfg({ min_anchors = 9 })) end, "min_anchors", "min_anchors > anchors_max")
t.expectError(function() field.validateScan(scanCfg({ cell = 0 })) end, "cell", "cell 0")
t.expectError(function() field.validateScan(scanCfg({ half_w = "x" })) end, "half_w", "half_w not a number")

-- 12) riadiaci bod: poradie a min stojnych
do
  local gh = hall()
  local count = function(pos) return field.countStanding(gh, pos, 8, 2) end
  local p, tried = field.pickPoint({ { kind = "sb2_market", pos = { 100, 10 } }, { kind = "merchant_object", pos = { 150, 10 } } }, 6, count)
  t.check(p.kind == "sb2_market" and tried[1].why == "ok" and tried[1].standing >= 6, "market terminal wins")
  p, tried = field.pickPoint({ { kind = "sb2_market" }, { kind = "merchant_object", pos = { 5, 30 } }, { kind = "agent", pos = { 130, 10 } } }, 6, count)
  t.check(p.kind == "agent" and tried[1].why == "missing" and tried[2].why == "few_standing", "missing and rock-bound candidates skipped")
  p = field.pickPoint({ { kind = "agent", pos = { 5, 30 } } }, 6, count)
  t.check(p == nil, "no candidate with standing cells -> nil")
  local sp = field.snapToStanding(gh, { 130, 15 }, 5, 2)
  t.check(sp ~= nil and sp[2] == 10, "snap to the floor below")
  t.check(field.snapToStanding(gh, { 130, 30 }, 3, 2) == nil, "snap fails inside rock")
end

-- ---------------------------------------------------------------------------------------------
-- 13) sb2_site_survey
do
  local params = {
    surfaceLayer = { dungeons = { "avianvillage", "ruins" } },
    subsurfaceLayer = { dungeons = { "ruins" } },
    undergroundLayers = { { dungeons = { "hylotloceancity2" } }, { dungeons = {} } },
    coreLayer = { dungeons = { "apexbase" } },
    atmosphereLayer = {},
  }
  local all, hits, layers = survey.candidates(params, cfg.site.catalog, cfg.site.catalog_prefixes)
  t.check(#all == 4 and all[1] == "avianvillage" and all[2] == "ruins" and all[3] == "hylotloceancity2", "candidates: union in layer order, no duplicates")
  t.check(#hits == 3 and hits[1].name == "apexbase" and hits[1].kind == "base" and hits[3].name == "hylotloceancity2", "catalog hits incl. prefix, sorted")
  t.check(layers == 5, "layers with a dungeons field counted")
  local a2, h2, l2 = survey.candidates(nil, cfg.site.catalog)
  t.check(#a2 == 0 and #h2 == 0 and l2 == 0, "no params -> nothing")

  local npcs = {
    { id = 1, type = "villageguard", pos = { 10, 10 }, dungeon = 3, species = "avian" },
    { id = 2, type = "villager", pos = { 20, 10 }, dungeon = 3, species = "avian" },
    { id = 3, type = "villager", pos = { 30, 10 }, dungeon = 3, species = "human" },
    { id = 4, type = "merchant", pos = { 40, 10 }, dungeon = 3, species = "avian" },
    { id = 5, type = "crewmember", pos = { 50, 10 }, dungeon = 65535 },
    { id = 6, type = "villageguard", pos = { 60, 10 }, dungeon = 65535 },
  }
  local c = survey.classify(npcs, cfg.site.npc_types)
  t.check(c.guard == 2 and c.civil == 2 and c.merchant == 1 and c.other == 1 and c.by_type.villager == 2, "classify counts")
  t.check(#c.civil_list == 3 and #c.merchants == 1, "civil list includes merchants")
  local d, n, tot = survey.majorityDungeon(c.site)
  t.check(d == 3 and n == 4 and tot == 4, "majority dungeon ignores meta ids")
  t.check(survey.majorityDungeon({ { dungeon = 9 }, { dungeon = 4 } }) == 4, "tie -> smaller id")
  t.check(survey.isRealDungeon(0) and not survey.isRealDungeon(65520) and not survey.isRealDungeon(65535), "dungeon 0 is real, meta ids are not")
  t.check(survey.majoritySpecies(c.civil_list) == "avian", "race = majority species")

  local b = survey.newBounds({ 100, 100 }, { 32, 16 }, 8)
  local slices = 0
  while not b:step(10, function(x, y) return (x >= 84 and x <= 116 and y >= 92 and y <= 108) and 3 or 65535 end) do slices = slices + 1 end
  local r = b:rect(3)
  t.check(b.i == 9 * 5 and slices == 4, "bounds grid sampled in slices")
  t.check(r ~= nil and r[1] == 80 and r[3] == 120 and r[2] == 88 and r[4] == 112, "bounds rect of matching samples +- step/2")
  local m, used = survey.mergeTrackers(r, { { 70, 90, 110, 110 }, { 500, 500, 510, 510 } })
  t.check(used == 1 and m[1] == 70 and m[3] == 120, "trackers inside extend the bounds, far ones ignored")

  local gh = hall()
  local heart = survey.pickHeart(c.merchants, c.civil_list, function(p) return field.snapToStanding(gh, p, 10, 2) end)
  t.check(heart.kind == "merchant" and heart.pos[1] == 40, "heart = merchant")
  heart = survey.pickHeart({}, { { pos = { 120, 14 } }, { pos = { 140, 14 } } }, function(p) return field.snapToStanding(gh, p, 10, 2) end)
  t.check(heart.kind == "centroid" and heart.pos[2] == 10, "heart = centroid snapped to a standing cell")
  local h3, why = survey.pickHeart({}, {}, function() return nil end)
  t.check(h3 == nil and why == "no_civilians", "no heart without civilians")
end

-- ---------------------------------------------------------------------------------------------
-- 14) parsovanie a smerovanie
do
  local p = probe.parseArgs({ "Field", "HERE" })
  t.check(p.probe == "field" and p.opt == "here", "parse field here")
  p = probe.parseArgs({ "guard", "5" })
  t.check(p.probe == "guard" and p.opt == 5, "parse guard seconds")
  t.check(probe.parseArgs({ "guard", "x" }) == nil and probe.parseArgs({ "guard", "1.5" }) == nil, "bad guard seconds")
  t.check(probe.parseArgs({ "nope" }) == nil and probe.parseArgs({}) == nil and probe.parseArgs({ "site", "x" }) == nil
    and probe.parseArgs({ "field", "here", "x" }) == nil, "unknown probe / extra words")
  local req = diag.parse({ "probe", "guard", "3" })
  t.check(req.sub == "probe" and req.probe == "guard" and req.opt == 3 and diag.ADMIN.probe and diag.ROUTE.probe == "world", "diag parse")
  local r1, e1 = diag.parse({ "probe" })
  t.check(r1 == nil and e1 == "diag.aslprobe.usage", "bare /sb2 probe -> usage")
  t.check(has(diag.help(T, true), "/sb2 probe") and not has(diag.help(T, false), "/sb2 probe"), "help lists probe for admins only")
  commands.reset()
  local sent = {}
  local cenv = {
    is_admin = function(cid) return cid == 1 end,
    uuid = function(cid) return "uuid-" .. cid end,
    client_world = function() return "CelestialWorld:1:2:3:4" end,
    send_universe = function() return "PROMISE_U" end,
    send_world = function(wid, name, payload) sent[#sent + 1] = { payload = payload }; return "PROMISE_W" end,
  }
  t.check(has(commands.handle(cenv, 2, { "probe", "field" }), "Only an admin") and #sent == 0, "non-admin refused")
  t.check(commands.handle(cenv, 1, { "probe", "field", "here" }) == "PROMISE_W" and sent[1].payload.probe == "field"
    and sent[1].payload.opt == "here" and sent[1].payload.player == "uuid-1", "admin -> world message with probe, opt, player")
  commands.reset()
  t.check(wdiag.GUARD_JOURNAL == probe.GUARD_JOURNAL, "world diag init reads the same journal property")
end

-- ---------------------------------------------------------------------------------------------
-- 15) falosny svet pre ulohy
local function promise(value)
  return { finished = function() return true end, succeeded = function() return true end, result = function() return value end }
end
local function fakeWorld(gr, opts)
  opts = opts or {}
  local w = { logs = {}, said = {}, props = {}, sent = {}, teams = opts.teams or {}, set_calls = 0 }
  local npcs = opts.npcs or {}
  w.env = {
    log = function(line, level) w.logs[#w.logs + 1] = { line = line, level = level } end,
    clock = nil,
    config_load = sb2_config.load,
    agent_uid = "sb2_station_agent",
    players = function() return { 42 } end,
    unique_id = function(id) return id == 42 and "uuid-1" or nil end,
    position = function(id) return opts.player_pos or { 130, 10 } end,
    entity_pos = function(id)
      if opts.positions and opts.positions[id] then return opts.positions[id] end
      for i = 1, #npcs do if npcs[i].id == id then return npcs[i].pos end end
      return nil
    end,
    say = function(id, line, radio) w.said[#w.said + 1] = { line = line, radio = radio } end,
    send = function(id, name, payload)
      w.sent[#w.sent + 1] = { id = id, name = name, payload = payload }
      if name == probe.ARRIVAL_MESSAGE then return promise(opts.arrival and { pos = opts.arrival } or nil) end
      return promise(true)
    end,
    world_size = function() return { gr.world_w, gr.world_h } end,
    solid = gr.solid, floor = gr.floor, liquid = gr.liquid,
    dungeon = function(x, y) if opts.dungeon then return opts.dungeon(x, y) end return gr.dungeon(x, y) end,
    protected = function() return opts.protected ~= false end,
    load_region = function() return true end,
    region_active = function() return true end,
    objects = function(pos, r, name)
      local out = {}
      for i = 1, #(opts.objects or {}) do
        local o = opts.objects[i]
        if name == nil or o.name == name then out[#out + 1] = o.id end
      end
      return out
    end,
    object_name = function(id) for i = 1, #(opts.objects or {}) do if opts.objects[i].id == id then return opts.objects[i].name end end end,
    object_param = function(id, key) for i = 1, #(opts.objects or {}) do if opts.objects[i].id == id then return opts.objects[i][key] end end end,
    load_unique = function(uid) return opts.agent_id end,
    npcs = function() local out = {} for i = 1, #npcs do out[#out + 1] = npcs[i].id end return out end,
    npc_type = function(id) for i = 1, #npcs do if npcs[i].id == id then return npcs[i].type end end end,
    species = function(id) for i = 1, #npcs do if npcs[i].id == id then return npcs[i].species end end end,
    team = function(id) return w.teams[id] end,
    set_team = function(id, team)
      w.set_calls = w.set_calls + 1
      if opts.set_error then error("no npc script") end
      w.teams[id] = { type = team.type, team = team.team }
    end,
    can_damage = function() return true end,
    stagehands = function() return opts.stagehands or {} end,
    stagehand_type = function(id) return "objecttracker" end,
    stagehand_area = function(id) return { -16, -16, 16, 16 } end,
    get_prop = function(k) return w.props[k] end,
    set_prop = function(k, v) w.props[k] = v end,
    debug_point = function() w.drawn = (w.drawn or 0) + 1 end,
    debug_text = function() end,
    has = function(api) return api == "world.setEntitiesDormant" end,
  }
  return w
end
local function runJob(w, probe_name, opt, ticks, on_tick)
  probe._reset()
  local reply = probe.start(w.env, { probe = probe_name, opt = opt, player = "uuid-1", lang = "en" }, T)
  for i = 1, ticks or 2000 do
    if on_tick then on_tick(i) end
    if not probe.active() then break end
    probe.update(w.env, 1 / 60)
  end
  return reply
end
local function logHas(w, needle)
  for i = 1, #w.logs do if has(w.logs[i].line, needle) then return w.logs[i].line end end
  return nil
end

-- S-A5 na hale s agentom
do
  local w = fakeWorld(hall(), { agent_id = 900, positions = { [900] = { 130, 10 } }, arrival = { 40, 10 } })
  local reply = runJob(w, "field", nil, 600)
  t.check(reply == T("diag.aslprobe.started", "field"), "field: start reply")
  local line = logHas(w, "[SB2_ASL_PROBE] S-A5 PASS verdict=station")
  t.check(line ~= nil and has(line, "point=agent") and has(line, "dock=(40.0,10.0)"), "field: S-A5 PASS with agent point and dock")
  t.check(logHas(w, "[SB2_ASL_PROBE] S-A2 PASS tile_protected=true") ~= nil, "field: S-A2 line")
  t.check(logHas(w, "S-A5 INFO timing ticks=") ~= nil and logHas(w, "S-A5 INFO anchor 1 at") ~= nil, "field: timing and anchor lines")
  t.check(logHas(w, "summary field pass=2 fail=0") ~= nil, "field: summary")
  t.check(#w.said >= 3 and w.said[#w.said].radio == true, "field: lines sent to the player, verdict by radio")
  local marks_sent = false
  for i = 1, #w.sent do if w.sent[i].name == probe.MARKS_MESSAGE and #w.sent[i].payload.points >= 4 then marks_sent = true end end
  t.check(marks_sent and (w.drawn or 0) > 0, "field: marks sent to the client and drawn on the server")
  t.check(w.props[probe.GUARD_JOURNAL] == nil, "field: nothing written to the world")
end
-- S-A5 bez kandidatov -> FAIL no_point; "here" pouzije polohu hraca; neschranena stanica
do
  local w = fakeWorld(hall())
  runJob(w, "field", nil, 100)
  t.check(logHas(w, "S-A5 FAIL verdict=instance reason=no_point") ~= nil, "field: no candidates -> FAIL no_point")
  w = fakeWorld(hall(), { objects = { { id = 5, name = "stationvendingmachine", interactAction = "OpenMerchantInterface" } },
    positions = { [5] = { 100, 10 } }, protected = false })
  runJob(w, "field", nil, 600)
  local line = logHas(w, "S-A5 INFO verdict=instance reason=unprotected")
  t.check(line ~= nil and has(line, "point=merchant_object(stationvendingmachine)"), "field: merchant object point, unprotected -> INFO instance")
  w = fakeWorld(hall(), { player_pos = { 130, 10 } })
  runJob(w, "field", "here", 600)
  t.check(logHas(w, "S-A5 PASS verdict=station reason=- point=here") ~= nil, "field here: player position as point")
end

-- PC-P2 straz: prepnutie, drzanie, navrat
local guard_npcs = {
  { id = 11, type = "villager", pos = { 131, 10 } },
  { id = 12, type = "villageguard", pos = { 140, 10 } },
  { id = 13, type = "villageguard", pos = { 135, 10 } },
}
do
  local w = fakeWorld(hall(), { npcs = guard_npcs, teams = { [12] = { type = "friendly", team = 0 }, [13] = { type = "friendly", team = 0 } } })
  local journal_seen = false
  runJob(w, "guard", 3, 1000, function() if w.props[probe.GUARD_JOURNAL] ~= nil then journal_seen = true end end)
  local line = logHas(w, "PC-P2 PASS npc=13 type=villageguard team friendly:0 -> enemy:1")
  t.check(line ~= nil and has(line, "held=3/3") and has(line, "restored=true"), "guard: nearest guard switched, held, restored")
  t.check(w.teams[13].type == "friendly" and w.teams[12].type == "friendly", "guard: team restored in the world")
  t.check(journal_seen and w.props[probe.GUARD_JOURNAL] == nil, "guard: journal written during the hold and cleared")
end
do -- behavior prepise tim -> FAIL (F69), aj tak navrat
  local w = fakeWorld(hall(), { npcs = guard_npcs, teams = { [13] = { type = "friendly", team = 0 } } })
  local n = 0
  runJob(w, "guard", 4, 1000, function()
    n = n + 1
    if n == 30 and w.teams[13].type == "enemy" then w.teams[13] = { type = "friendly", team = 0 } end
  end)
  local line = logHas(w, "PC-P2 FAIL")
  t.check(line ~= nil and has(line, "held=0/4") and has(line, "F69") and w.teams[13].type == "friendly", "guard: behavior reset -> FAIL F69")
end
do -- chyba volania -> FAIL, tim nezmeneny, dennik zmazany
  local w = fakeWorld(hall(), { npcs = guard_npcs, set_error = true, teams = { [13] = { type = "friendly", team = 0 } } })
  runJob(w, "guard", nil, 100)
  local line = logHas(w, "PC-P2 FAIL")
  t.check(line ~= nil and has(line, "set=false") and w.props[probe.GUARD_JOURNAL] ~= nil, "guard: set error -> FAIL, journal kept (restore failed)")
  local cleaned = probe.cleanupJournal(w.env, cfg)
  t.check(cleaned == 0 and w.props[probe.GUARD_JOURNAL] == nil, "cleanup clears the journal")
end
do -- stop pocas drzania vrati straz
  local w = fakeWorld(hall(), { npcs = guard_npcs, teams = { [13] = { type = "friendly", team = 0 } } })
  probe._reset()
  probe.start(w.env, { probe = "guard", opt = 8, player = "uuid-1" }, T)
  for _ = 1, 30 do probe.update(w.env, 1 / 60) end
  t.check(w.teams[13].type == "enemy", "guard: switched during the hold")
  t.check(probe.start(w.env, { probe = "site", player = "uuid-1" }, T) == T("diag.aslprobe.busy", "guard"), "second probe refused while busy")
  t.check(probe.start(w.env, { probe = "stop", player = "uuid-1" }, T) == T("diag.aslprobe.stopped"), "stop reply")
  t.check(w.teams[13].type == "friendly" and w.props[probe.GUARD_JOURNAL] == nil and not probe.active(), "stop restores the guard")
  t.check(probe.start(w.env, { probe = "stop", player = "uuid-1" }, T) == T("diag.aslprobe.none"), "stop without a probe")
end
do -- upratanie po pade: dennik na svete, straz v testovacom time
  local w = fakeWorld(hall(), { npcs = guard_npcs, teams = { [13] = { type = "enemy", team = 1 }, [12] = { type = "friendly", team = 0 } } })
  w.props[probe.GUARD_JOURNAL] = { v = 1, id = 999, type = "villageguard", pos = { 135, 10 }, team = { type = "friendly", team = 0 },
    test = { type = "enemy", team = 1 } }
  t.check(probe.cleanupJournal(w.env, cfg) == 1 and w.teams[13].type == "friendly" and w.props[probe.GUARD_JOURNAL] == nil,
    "cleanup on world init restores the guard found by type and test team")
  t.check(logHas(w, "PC-P2 cleanup: restored 1 guard") ~= nil, "cleanup logs")
end
do -- upratanie pri init sveta: okolie dennika este nie je nacitane -> dennik ostava, pokus sa opakuje z update
  local w = fakeWorld(hall(), { npcs = {}, teams = { [13] = { type = "enemy", team = 1 } } })
  local active = false
  w.env.load_region = function() return false end
  w.env.region_active = function() return active end
  w.props[probe.GUARD_JOURNAL] = { v = 1, id = 999, type = "villageguard", pos = { 135, 10 }, team = { type = "friendly", team = 0 },
    test = { type = "enemy", team = 1 } }
  local c = probe.newJournalCleanup(w.env, cfg, 60, 1)
  t.check(c:step(0) == false and c.status == "waiting" and w.props[probe.GUARD_JOURNAL] ~= nil,
    "init before the region is loaded: journal kept, no NPC touched")
  for _ = 1, 30 do c:step(1 / 60) end
  t.check(c.tries == 1, "retries at most once per second")
  active = true
  for _ = 1, 70 do c:step(1 / 60) end
  t.check(c.done and c.status == "absent" and w.props[probe.GUARD_JOURNAL] == nil,
    "region active, no guard in the test team: journal removed")
  -- okolie nacitane neskor, straz sa objavi s nim
  local w2 = fakeWorld(hall(), { npcs = guard_npcs, teams = { [13] = { type = "enemy", team = 1 }, [12] = { type = "friendly", team = 0 } } })
  local act2 = false
  w2.env.load_region = function() return false end
  w2.env.region_active = function() return act2 end
  w2.props[probe.GUARD_JOURNAL] = { v = 1, id = 999, type = "villageguard", pos = { 135, 10 }, team = { type = "friendly", team = 0 },
    test = { type = "enemy", team = 1 } }
  local c2 = probe.newJournalCleanup(w2.env, cfg, 60, 1)
  c2:step(0)
  for _ = 1, 3 * 60 do c2:step(1 / 60) end
  t.check(not c2.done and w2.teams[13].type == "enemy" and w2.props[probe.GUARD_JOURNAL] ~= nil, "still waiting for the region")
  act2 = true
  for _ = 1, 70 do c2:step(1 / 60) end
  t.check(c2.done and c2.status == "restored" and w2.teams[13].type == "friendly" and w2.props[probe.GUARD_JOURNAL] == nil
    and logHas(w2, "PC-P2 cleanup: restored 1 guard") ~= nil, "guard restored once its region is active, journal removed")
  -- vratenie zlyha: dennik ostava, po timeoute sa zmaze s varovanim
  local w3 = fakeWorld(hall(), { npcs = guard_npcs, set_error = true, teams = { [13] = { type = "enemy", team = 1 } } })
  w3.props[probe.GUARD_JOURNAL] = { v = 1, id = 999, type = "villageguard", pos = { 135, 10 }, team = { type = "friendly", team = 0 },
    test = { type = "enemy", team = 1 } }
  local c3 = probe.newJournalCleanup(w3.env, cfg, 5, 1)
  c3:step(0)
  t.check(c3.status == "failed" and w3.props[probe.GUARD_JOURNAL] ~= nil, "failed restore keeps the journal for a retry")
  for _ = 1, 7 * 60 do c3:step(1 / 60) end
  t.check(c3.done and c3.status == "timeout" and w3.props[probe.GUARD_JOURNAL] == nil and logHas(w3, "gave up") ~= nil,
    "timeout removes the journal with a warning")
end
do -- bez straze
  local w = fakeWorld(hall(), { npcs = { { id = 11, type = "villager", pos = { 131, 10 } } } })
  runJob(w, "guard", nil, 50)
  t.check(logHas(w, "PC-P2 FAIL no village guard") ~= nil, "guard: none near -> FAIL")
end

-- PC-P3 osada: dungeon 3 v hale, obyvatelia, straze, tracker
do
  local vnpcs = {
    { id = 21, type = "villageguard", pos = { 100, 10 }, species = "avian" },
    { id = 22, type = "villager", pos = { 120, 10 }, species = "avian" },
    { id = 23, type = "villager", pos = { 140, 10 }, species = "avian" },
    { id = 24, type = "villageguardcaptain", pos = { 160, 10 }, species = "avian" },
    { id = 25, type = "crewmember", pos = { 150, 10 }, species = "human" },
  }
  local dung = function(x, y) if x >= 60 and x <= 200 and y >= 0 and y <= 30 then return 3 end return 65535 end
  local w = fakeWorld(hall(), { npcs = vnpcs, dungeon = dung, stagehands = { 70 }, positions = { [70] = { 190, 10 } } })
  runJob(w, "site", nil, 3000)
  local line = logHas(w, "PC-P3 PASS dungeon=3")
  t.check(line ~= nil and has(line, "race=avian") and has(line, "guards=2 civil=2 merchants=0") and has(line, "heart=centroid")
    and has(line, "trackers=1/1"), "site: PASS with counts, race, centroid heart, tracker")
  t.check(line ~= nil and has(line, "by_type={villageguard=1,villageguardcaptain=1,villager=2}"), "site: by type")
  t.check(logHas(w, "PC-P3-field INFO verdict=") ~= nil and logHas(w, "summary site pass=1 fail=0") ~= nil, "site: battlefield line and summary")
  local w2 = fakeWorld(hall(), { npcs = { vnpcs[1] } })
  runJob(w2, "site", nil, 50)
  t.check(logHas(w2, "PC-P3 FAIL only 1 settlement NPCs") ~= nil, "site: too few NPCs -> FAIL")
end

-- caps
do
  local w = fakeWorld(hall())
  runJob(w, "caps", nil, 10)
  t.check(logHas(w, "CAPS INFO F64 world.setEntitiesDormant=yes") ~= nil and logHas(w, "CAPS INFO F66 world.backupWorld=no") ~= nil, "caps rows")
  t.check(logHas(w, "S-A6 PENDING needs F64") ~= nil and logHas(w, "PC-P5 PENDING needs F66") ~= nil, "pending probes listed")
  t.check(logHas(w, "summary caps pass=0 fail=0 info=5 pending=4") ~= nil, "caps summary")
end

-- klientska sonda: svet ju iba posle hracovi
do
  local w = fakeWorld(hall())
  probe._reset()
  local reply = probe.start(w.env, { probe = "dungeons", player = "uuid-1", lang = "en" }, T)
  t.check(reply == T("diag.aslprobe.sent", "dungeons") and w.sent[1].name == probe.RUN_MESSAGE and w.sent[1].id == 42, "dungeons forwarded to the client")
  t.check(probe.start(w.env, { probe = "field", player = "uuid-x" }, T) == T("diag.aslprobe.noPlayer"), "unknown player")
  local wr = wdiag.handle({ asl = w.env }, { sub = "probe", probe = "caps", player = "uuid-1", lang = "en" })
  t.check(wr == T("diag.aslprobe.started", "caps"), "world diag handle routes /sb2 probe")
  probe._reset()
end

-- 16) PC-P1 na falosnom klientovi
do
  local function coord(p, s) return { location = { 1, 2, 3 }, planet = p, satellite = s or 0 } end
  local params = {
    ["1:2:3:1"] = { typeName = "garden", surfaceLayer = { dungeons = { "avianvillage" } } },
    ["1:2:3:2"] = { typeName = "desert", surfaceLayer = { dungeons = { "ruins" } }, coreLayer = { dungeons = { "apexbase" } } },
  }
  local lines = {}
  local calls = 0
  local env = {
    log = function(l) lines[#lines + 1] = l end, chat = function() end, radio = function() end,
    worldId = function() return "CelestialWorld:1:2:3:1" end,
    currentSystem = function() return { location = { 1, 2, 3 } } end,
    children = function(c) if c.planet == nil then return { coord(1), coord(2), coord(3) } end return {} end,
    visitableParameters = function(c)
      calls = calls + 1
      local k = pplayer.coordKey(c)
      if k == "1:2:3:2" and calls < 4 then return nil end  -- prichadza oneskorene
      return params[k]
    end,
    planetName = function(c) return "P" .. c.planet end,
  }
  local co = coroutine.create(function() pplayer.runDungeons(env, cfg) end)
  for _ = 1, 2000 do
    if coroutine.status(co) == "dead" then break end
    local ok, err = coroutine.resume(co, 0.1)
    if not ok then print(err) break end
  end
  local all = table.concat(lines, "\n")
  t.check(has(all, "PC-P1 INFO planet P1 (1:2:3:1) current=true type=garden") and has(all, "catalog=[avianvillage(settlement)]"), "PC-P1 current planet")
  t.check(has(all, "planet P2 (1:2:3:2) current=false type=desert layers_with_dungeons=2 dungeons=2 catalog=[apexbase(base)]"), "PC-P1 other planet after delayed params")
  t.check(has(all, "planet P3 (1:2:3:3) current=false params=none"), "PC-P1 planet without params")
  t.check(has(all, "PC-P1 PASS system 1:2:3 planets=3 with_params=2 with_dungeon_lists=2 other_than_current=1 catalog_hits=2"), "PC-P1 verdict")
  t.check(has(all, "summary dungeons pass=1 fail=0"), "PC-P1 summary")
  lines = {}
  env.visitableParameters = function() return nil end
  env.worldId = function() return "ClientShipWorld:abc" end
  co = coroutine.create(function() pplayer.runDungeons(env, cfg) end)
  for _ = 1, 5000 do if coroutine.status(co) == "dead" then break end coroutine.resume(co, 0.5) end
  t.check(has(table.concat(lines, "\n"), "PC-P1 FAIL system 1:2:3 planets=3 with_params=0"), "PC-P1 FAIL without params (ship in orbit)")
  t.check(pplayer.parseCelestialWorld("CelestialWorld:1:2:3:4:2").satellite == 2 and pplayer.parseCelestialWorld("InstanceWorld:x") == nil,
    "parse CelestialWorld id")
end

t.finish()
