-- mod/scripts/sb2_asl_probe.lua
-- Sondy utoku na stanicu a dobyvania planet pred kodom (docs/station-assault.md 14, docs/planet-conquest.md 18):
-- admin `/sb2 probe <field [here] | site | guard [s] | caps | stop>` na svete hraca (sb2_world_diag),
-- `/sb2 probe dungeons` ide hracovi (sb2_asl_probe_player, PC-P1 cez celestial na klientovi).
--   field  S-A5 prieskum bojiska (sb2_asl_field, skutocny algoritmus po castiach) + S-A2 ochrana dlazdic bodu
--   site   PC-P3 prieskum osady (srdce, hranice, pocty NPC) + bojisko od srdca s povrchovym profilom
--   guard  PC-P2 prepnutie timu najblizsej straze cez world.callScriptedEntity(npc.setDamageTeam), drzanie, navrat
--   caps   riadky enginu F64/F66/F67/F68/F69 (je funkcia v engine?) a sondy, ktore na ne cakaju (S-A6, S-A7, PC-P4, PC-P5)
-- Kazdy vysledok = jeden riadok logu "[SB2_ASL_PROBE] <sonda> PASS|FAIL|INFO|PENDING <detail>" (diagnostika, surova
-- anglictina) a ten isty riadok hracovi do chatu; verdikt aj radiom. Nic vo svete nemeni natrvalo: prieskumy iba
-- citaju, straz sa vrati do povodneho timu (dennik vo world property, navrat aj pri dalsom nacitani sveta).
-- Engine cez env (engineEnv v sb2_world_diag), takze testy bezia nad falosnym svetom.
-- Used by: sb2_world_diag (handle + update + init), testy
-- Performance: bez ulohy nic; prieskumy po castiach (units_per_tick a ms_per_tick z sb2_probes.config)
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_asl_field = sb2_load("sb2_asl_field")
local sb2_site_survey = sb2_load("sb2_site_survey")

local sb2_asl_probe = {}

sb2_asl_probe.CONFIG_PATH = "/configs/sb2_probes.config"
sb2_asl_probe.TAG = "[SB2_ASL_PROBE]"
sb2_asl_probe.WORLD_PROBES = { field = true, site = true, guard = true, caps = true, stop = true }
sb2_asl_probe.CLIENT_PROBES = { dungeons = true }
sb2_asl_probe.SAY_MESSAGE = "sb2.aslprobe.say"           -- svet -> hrac: { line, radio? }
sb2_asl_probe.MARKS_MESSAGE = "sb2.aslprobe.marks"       -- svet -> hrac: { points = { {x, y, label} }, seconds }
sb2_asl_probe.ARRIVAL_MESSAGE = "sb2.aslprobe.arrival"   -- svet -> hrac, odpoved { world, pos } (dok, prilet hraca)
sb2_asl_probe.RUN_MESSAGE = "sb2.aslprobe.run"           -- svet -> hrac: { probe = "dungeons", lang }
sb2_asl_probe.GUARD_JOURNAL = "sb2_asl_probe_guard"      -- world property: dennik PC-P2 (sb2_world_diag.init ho cita bez configu)

local job = nil     -- bezna uloha sveta
local marks = nil   -- { points, left } debug znacky po prieskume

-- Public API (stable)
-- Rozparsuje slova za `/sb2 probe`. Vrati { probe, opt? } alebo nil, i18n kluc chyby.
function sb2_asl_probe.parseArgs(words)
  local name = type(words[1]) == "string" and string.lower(words[1]) or nil
  if name == nil or (not sb2_asl_probe.WORLD_PROBES[name] and not sb2_asl_probe.CLIENT_PROBES[name]) then
    return nil, "diag.aslprobe.usage"
  end
  local out = { probe = name }
  local opt = words[2]
  if opt ~= nil then
    opt = type(opt) == "string" and string.lower(opt) or ""
    if name == "field" and opt == "here" then
      out.opt = "here"
    elseif name == "guard" and tonumber(opt) ~= nil and tonumber(opt) >= 1 and tonumber(opt) == math.floor(tonumber(opt)) then
      out.opt = tonumber(opt)
    else
      return nil, "diag.aslprobe.usage"
    end
  end
  if words[3] ~= nil then return nil, "diag.aslprobe.usage" end
  return out
end

-- Public API (stable)
-- Nacita a overi config sond. load(path) -> tabulka (sb2_config.load). Vyhodi chybu s menom pola.
function sb2_asl_probe.loadConfig(load)
  local cfg = load(sb2_asl_probe.CONFIG_PATH)
  if type(cfg) ~= "table" or cfg.schema_version ~= 1 then error("sb2_probes.config: schema_version must be 1", 2) end
  for _, k in ipairs({ "field", "site", "guard", "dungeons", "caps" }) do
    if type(cfg[k]) ~= "table" then error("sb2_probes.config: section '" .. k .. "' missing", 2) end
  end
  sb2_asl_field.validateScan(cfg.field.scan)
  sb2_asl_field.validateScan(sb2_asl_probe.planetScan(cfg))
  return cfg
end

-- Public API (stable)
-- Scan config s povrchovym profilom planety (planet_scan prepise polia scan).
function sb2_asl_probe.planetScan(cfg)
  local out = {}
  for k, v in pairs(cfg.field.scan) do out[k] = v end
  for k, v in pairs(cfg.field.planet_scan or {}) do out[k] = v end
  return out
end

-- Internal: formatovanie cisla
local function _n(v, d)
  if type(v) ~= "number" then return tostring(v) end
  if v == math.floor(v) and not d then return string.format("%d", v) end
  return string.format("%." .. tostring(d or 2) .. "f", v)
end
local function _pos(p) if type(p) ~= "table" then return "unknown" end return "(" .. _n(p[1], 1) .. "," .. _n(p[2], 1) .. ")" end
sb2_asl_probe.fmtPos = _pos

-- Internal: zapis vysledku (log + chat hraca; radio iba pre verdikt)
local function _report(j, id, verdict, detail, radio)
  local line = string.format("%s %s %s %s", sb2_asl_probe.TAG, id, verdict, tostring(detail or ""))
  j.results[#j.results + 1] = { id = id, verdict = verdict, detail = detail }
  j.env.log(line, verdict == "FAIL" and "warn" or "info")
  if j.player ~= nil then pcall(j.env.say, j.player, line, radio == true) end
end
sb2_asl_probe._report = _report

-- Internal: cakanie v coroutine
local function _sleep(seconds)
  local t = 0
  while t < seconds do t = t + (coroutine.yield() or 0) end
end

-- Internal: pocka na promise (finished) najviac seconds
local function _await(promise, seconds)
  local t = 0
  while promise ~= nil and not promise:finished() do
    if t >= seconds then return nil end
    t = t + (coroutine.yield() or 0)
  end
  return promise
end

-- Internal: adapter dlazdic pre sb2_asl_field nad env (pocita dotazy)
local function _tiles(env, counter)
  local size = env.world_size()
  return {
    solid = function(x, y) counter.q = counter.q + 1 return env.solid(x, y) end,
    floor = function(x, y) counter.q = counter.q + 1 return env.floor(x, y) end,
    liquid = function(x, y) counter.q = counter.q + 1 return env.liquid(x, y) end,
    dungeon = function(x, y) counter.q = counter.q + 1 return env.dungeon(x, y) end,
    world_w = type(size) == "table" and size[1] or nil,
    world_h = type(size) == "table" and size[2] or nil,
  }
end

-- Internal: nacitanie oblasti (loadRegion) a cakanie najviac seconds; vrati true ak je aktivna
local function _loadRegion(env, rect, seconds)
  local t = 0
  while true do
    local ok = env.load_region(rect)
    if ok or env.region_active(rect) then return true end
    if t >= seconds then return false end
    t = t + (coroutine.yield() or 0)
  end
end

-- Internal: prieskum po castiach s meranim casu; vrati result, timing
local function _runScan(j, scan_cfg, p0, adapter, opts)
  local env, cfg = j.env, j.cfg
  local scan = sb2_asl_field.newScan(scan_cfg, p0, adapter, opts)
  local budget = { units = scan_cfg.units_per_tick or 150, clock = env.clock, seconds = (scan_cfg.ms_per_tick or 0.5) / 1000 }
  local tm = { ticks = 0, cpu = 0, max = 0, elapsed = 0, max_units = 0, clock = env.clock ~= nil }
  while true do
    local t0 = env.clock and env.clock() or 0
    local done, units = scan:step(budget)
    local dt_cpu = env.clock and (env.clock() - t0) or 0
    tm.ticks = tm.ticks + 1
    tm.cpu = tm.cpu + dt_cpu
    if dt_cpu > tm.max then tm.max = dt_cpu end
    if units > tm.max_units then tm.max_units = units end
    if done then break end
    tm.elapsed = tm.elapsed + (coroutine.yield() or 0)
  end
  tm.avg_ms = tm.ticks > 0 and tm.cpu * 1000 / tm.ticks or 0
  tm.max_ms = tm.max * 1000
  tm.over_budget = tm.clock and tm.avg_ms > (cfg.field.hard_ms_per_tick or 1.0)
  tm.f67 = tm.elapsed > (cfg.field.f67_seconds or 3) or tm.over_budget
  return scan.result, tm
end

-- Internal: riadok casovania
local function _timingLine(tm, res, q)
  return string.format("ticks=%d elapsed_s=%s cpu_ms=%s avg_ms_per_tick=%s max_ms_per_tick=%s units=%d max_units_per_tick=%d queries=%d clock=%s f67=%s",
    tm.ticks, _n(tm.elapsed, 2), _n(tm.cpu * 1000, 2), _n(tm.avg_ms, 3), _n(tm.max_ms, 3), res.units or 0, tm.max_units,
    q, tm.clock and "os.clock" or "none", tm.f67 and "needed" or "not_needed")
end

-- Internal: znacky (debug body) pre vysledok prieskumu
local function _marksFrom(p0, res, extra)
  local pts = { { p0[1], p0[2], "point" } }
  for i = 1, #(res.anchors or {}) do
    local a = res.anchors[i]
    pts[#pts + 1] = { a.x, a.y, "anchor " .. i .. " d=" .. _n(a.d) }
  end
  for i = 1, #(extra or {}) do pts[#pts + 1] = extra[i] end
  return pts
end

-- Internal: zobraz znacky (server debug + klient)
local function _showMarks(j, pts)
  local sec = j.cfg.field.show_seconds or 60
  marks = { points = pts, left = sec }
  if j.player ~= nil then pcall(j.env.send, j.player, sb2_asl_probe.MARKS_MESSAGE, { points = pts, seconds = sec }) end
end

-- Internal: kandidati riadiaceho bodu (3.6.1) v poradi configu
local function _pointCandidates(j, ppos)
  local env, fc = j.env, j.cfg.field
  local out = {}
  if j.opt == "here" then out[#out + 1] = { kind = "here", pos = { ppos[1], ppos[2] } } end
  local r = fc.object_query_radius or 300
  for i = 1, #fc.point_candidates do
    local kind = fc.point_candidates[i]
    local cand = { kind = kind }
    if kind == "sb2_market" then
      local ids = env.objects(ppos, r, fc.market_object) or {}
      if ids[1] ~= nil then cand.pos = env.entity_pos(ids[1]) cand.id = ids[1] end
    elseif kind == "merchant_object" then
      local ids = env.objects(ppos, r, nil) or {}
      for k = 1, #ids do
        local okp, act = pcall(env.object_param, ids[k], "interactAction")
        if okp and act == fc.merchant_interact_action then
          cand.pos = env.entity_pos(ids[k]); cand.id = ids[k]; cand.name = env.object_name(ids[k])
          break
        end
      end
    elseif kind == "agent" then
      local id = env.load_unique(j.agent_uid)
      if id ~= nil then cand.pos = env.entity_pos(id) cand.id = id end
    end
    out[#out + 1] = cand
  end
  return out
end

-- Internal: prilet hraca (dok) z klienta
local function _arrival(j)
  local env = j.env
  local okp, p = pcall(env.send, j.player, sb2_asl_probe.ARRIVAL_MESSAGE, {})
  if not okp or p == nil then return nil end
  p = _await(p, j.cfg.field.arrival_wait_seconds or 3)
  if p == nil or not p:succeeded() then return nil end
  local r = p:result()
  if type(r) == "table" and type(r.pos) == "table" and type(r.pos[1]) == "number" then return r.pos end
  return nil
end

-- Internal: S-A5 (+ S-A2)
local function _probeField(j)
  local env, cfg = j.env, j.cfg
  local fc, sc = cfg.field, cfg.field.scan
  local ppos = env.position(j.player)
  if ppos == nil then _report(j, "S-A5", "FAIL", "player position unknown") return end
  local pad = math.max(sc.half_w, sc.half_h) + 20
  local loaded = _loadRegion(env, { ppos[1] - pad, ppos[2] - pad, ppos[1] + pad, ppos[2] + pad }, fc.region_wait_seconds or 5)
  local counter = { q = 0 }
  local tiles = _tiles(env, counter)
  local cands = _pointCandidates(j, ppos)
  local point, tried = sb2_asl_field.pickPoint(cands, fc.point_min_standing, function(pos)
    return sb2_asl_field.countStanding(tiles, pos, fc.point_radius, sc.cell)
  end)
  local tried_s = {}
  for i = 1, #tried do
    tried_s[#tried_s + 1] = tried[i].kind .. ":" .. tried[i].why .. (tried[i].standing and ("(" .. tried[i].standing .. ")") or "")
  end
  if point == nil then
    _report(j, "S-A5", "FAIL", "verdict=instance reason=no_point region_loaded=" .. tostring(loaded) .. " tried=" ..
      table.concat(tried_s, ",") .. " (stand in the market hall and run /sb2 probe field here)", true)
    return
  end
  local prot = env.protected(point.pos[1], point.pos[2])
  local d0 = env.dungeon(math.floor(point.pos[1]), math.floor(point.pos[2]))
  _report(j, "S-A2", prot and "PASS" or "INFO", "tile_protected=" .. tostring(prot) .. " dungeon_id=" .. tostring(d0) ..
    " at point " .. _pos(point.pos) .. " (digging/placing by hand is the manual half of S-A2)")
  local dock = _arrival(j)
  local res, tm = _runScan(j, sc, point.pos, tiles, { dock = dock, search_cells = fc.point_search_cells })
  local verdict, reason = sb2_asl_field.verdict(res, sc, { protected = prot })
  local detail = string.format("verdict=%s reason=%s point=%s%s p0=%s tried=%s anchors=%d left=%d right=%d cells=%d hit_edge=%s capped=%s other_dungeon_cells=%d dock=%s dock_rejected=%d region_loaded=%s",
    verdict, tostring(reason or "-"), point.kind, point.name and ("(" .. point.name .. ")") or "", _pos(point.pos),
    table.concat(tried_s, ","), #res.anchors, res.left, res.right, res.cells, tostring(res.hit_edge), tostring(res.capped),
    res.other_dungeon, _pos(dock), res.dock_rejected, tostring(loaded))
  local v = "INFO"
  if verdict == "station" then v = "PASS" end
  if res.no_point or not loaded or tm.over_budget then v = "FAIL" end
  for i = 1, #res.anchors do
    local a = res.anchors[i]
    _report(j, "S-A5", "INFO", string.format("anchor %d at %s path=%d side=%s offset_from_point=(%+d,%+d)", i, _pos({ a.x, a.y }),
      a.d, a.side, math.floor(a.x - point.pos[1] + 0.5), math.floor(a.y - point.pos[2] + 0.5)))
  end
  _report(j, "S-A5", tm.over_budget and "FAIL" or "INFO", "timing " .. _timingLine(tm, res, counter.q))
  _report(j, "S-A5", v, detail, true)
  _showMarks(j, _marksFrom(point.pos, res, dock and { { dock[1], dock[2], "dock" } } or nil))
end

-- Internal: NPC okolo bodu ako zaznamy pre sb2_site_survey
local function _npcRecords(env, pos, r)
  local out = {}
  local ids = env.npcs(pos, r) or {}
  for i = 1, #ids do
    local id = ids[i]
    local p = env.entity_pos(id)
    if p ~= nil then
      out[#out + 1] = { id = id, type = env.npc_type(id), pos = p, species = env.species(id),
        dungeon = env.dungeon(math.floor(p[1]), math.floor(p[2])) }
    end
  end
  return out
end

-- Internal: mapa typov do textu (zoradene)
local function _byType(t)
  local keys = {}
  for k in pairs(t) do keys[#keys + 1] = k end
  table.sort(keys)
  local parts = {}
  for i = 1, #keys do parts[#parts + 1] = keys[i] .. "=" .. t[keys[i]] end
  return "{" .. table.concat(parts, ",") .. "}"
end

-- Internal: PC-P3
local function _probeSite(j)
  local env, sc = j.env, j.cfg.site
  local ppos = env.position(j.player)
  if ppos == nil then _report(j, "PC-P3", "FAIL", "player position unknown") return end
  local near = sb2_site_survey.classify(_npcRecords(env, ppos, sc.radius), sc.npc_types)
  if #near.site < sc.min_npcs then
    _report(j, "PC-P3", "FAIL", string.format("only %d settlement NPCs within %d blocks (need %d): walk into a village and rerun",
      #near.site, sc.radius, sc.min_npcs), true)
    return
  end
  local d, dn, dt = sb2_site_survey.majorityDungeon(near.site)
  if d == nil then
    _report(j, "PC-P3", "FAIL", "settlement NPCs stand on no real dungeon (dungeon ids are meta/none)", true)
    return
  end
  local center = sb2_site_survey.centroid(near.site)
  local hw, hh = sc.bounds_half[1], sc.bounds_half[2]
  local loaded = _loadRegion(env, { center[1] - hw - 10, center[2] - hh - 10, center[1] + hw + 10, center[2] + hh + 10 },
    j.cfg.field.region_wait_seconds or 5)
  local all = _npcRecords(env, center, sc.query_radius)
  local in_d = {}
  for i = 1, #all do if all[i].dungeon == d then in_d[#in_d + 1] = all[i] end end
  local cls = sb2_site_survey.classify(in_d, sc.npc_types)
  -- hranice po castiach
  local counter = { q = 0 }
  local b = sb2_site_survey.newBounds(center, sc.bounds_half, sc.bounds_step)
  local ticks, cpu = 0, 0
  while true do
    local t0 = env.clock and env.clock() or 0
    local done = b:step(sc.units_per_tick or 60, function(x, y) counter.q = counter.q + 1 return env.dungeon(x, y) end)
    cpu = cpu + (env.clock and (env.clock() - t0) or 0)
    ticks = ticks + 1
    if done then break end
    coroutine.yield()
  end
  local rect = b:rect(d)
  local trackers = {}
  local sh = env.stagehands(center, math.max(hw, hh) + 40) or {}
  for i = 1, #sh do
    local okt, tname = pcall(env.stagehand_type, sh[i])
    if okt and tname == sc.tracker_stagehand then
      local p = env.entity_pos(sh[i])
      local oka, area = pcall(env.stagehand_area, sh[i])
      if p ~= nil and oka and type(area) == "table" and #area == 4 then
        trackers[#trackers + 1] = { p[1] + area[1], p[2] + area[2], p[1] + area[3], p[2] + area[4] }
      end
    end
  end
  local merged, used = sb2_site_survey.mergeTrackers(rect, trackers)
  -- srdce: obchodnik NPC v D, inak objekt obchodnika v D, inak tazisko obyvatelov
  local merchants = {}
  for i = 1, #cls.merchants do merchants[#merchants + 1] = cls.merchants[i] end
  if #merchants == 0 then
    local ids = env.objects(center, sc.query_radius, nil) or {}
    for i = 1, #ids do
      local okp, act = pcall(env.object_param, ids[i], "interactAction")
      local p = env.entity_pos(ids[i])
      if okp and act == j.cfg.field.merchant_interact_action and p ~= nil and env.dungeon(math.floor(p[1]), math.floor(p[2])) == d then
        merchants[#merchants + 1] = { id = ids[i], pos = p }
      end
    end
  end
  local tiles = _tiles(env, counter)
  local cell = j.cfg.field.scan.cell
  local heart, why = sb2_site_survey.pickHeart(merchants, cls.civil_list, function(pos)
    return sb2_asl_field.snapToStanding(tiles, pos, sc.heart_snap_cells, cell)
  end)
  local race = sb2_site_survey.majoritySpecies(cls.civil_list) or sb2_site_survey.majoritySpecies(cls.site)
  local box = merged or rect
  local detail = string.format("dungeon=%s (%d of %d nearby NPCs) race=%s guards=%d civil=%d merchants=%d by_type=%s bounds=%s size=%s samples=%d trackers=%d/%d heart=%s %s bounds_cpu_ms=%s ticks=%d region_loaded=%s",
    tostring(d), dn, dt, tostring(race), cls.guard, cls.civil, cls.merchant, _byType(cls.by_type),
    box and (_pos({ box[1], box[2] }) .. "-" .. _pos({ box[3], box[4] })) or "none",
    box and (_n(box[3] - box[1]) .. "x" .. _n(box[4] - box[2])) or "-", b.i, used, #trackers,
    heart and heart.kind or ("none:" .. tostring(why)), heart and _pos(heart.pos) or "", _n(cpu * 1000, 2), ticks, tostring(loaded))
  local ok = heart ~= nil and box ~= nil and cls.guard + cls.civil + cls.merchant >= sc.min_npcs
  _report(j, "PC-P3", ok and "PASS" or "FAIL", detail, true)
  if heart == nil then return end
  -- bojisko od srdca s povrchovym profilom (planet-conquest.md 5.2: nastupne body ako na stanici)
  local pscan = sb2_asl_probe.planetScan(j.cfg)
  local res, tm = _runScan(j, pscan, heart.pos, tiles, { search_cells = j.cfg.field.point_search_cells })
  local verdict, reason = sb2_asl_field.verdict(res, pscan, {})
  _report(j, "PC-P3-field", "INFO", string.format("verdict=%s reason=%s anchors=%d left=%d right=%d cells=%d hit_edge=%s capped=%s %s",
    verdict, tostring(reason or "-"), #res.anchors, res.left, res.right, res.cells, tostring(res.hit_edge), tostring(res.capped),
    _timingLine(tm, res, counter.q)))
  local extra = { { heart.pos[1], heart.pos[2], "heart" } }
  if box then
    extra[#extra + 1] = { box[1], box[2], "bounds" }
    extra[#extra + 1] = { box[3], box[4], "bounds" }
    extra[#extra + 1] = { box[1], box[4], "bounds" }
    extra[#extra + 1] = { box[3], box[2], "bounds" }
  end
  _showMarks(j, _marksFrom(heart.pos, res, extra))
end

-- Internal: rovnaky tim
local function _sameTeam(a, b)
  return type(a) == "table" and type(b) == "table" and a.type == b.type and (a.team or 0) == (b.team or 0)
end
local function _teamStr(t) if type(t) ~= "table" then return "none" end return tostring(t.type) .. ":" .. tostring(t.team or 0) end

-- Internal: PC-P2
local function _probeGuard(j)
  local env, gc = j.env, j.cfg.guard
  if env.get_prop(sb2_asl_probe.GUARD_JOURNAL) ~= nil then
    local n = sb2_asl_probe.cleanupJournal(env, j.cfg)
    _report(j, "PC-P2", "INFO", "a previous guard probe journal was found and cleaned up (restored " .. n .. ")")
  end
  local ppos = env.position(j.player)
  if ppos == nil then _report(j, "PC-P2", "FAIL", "player position unknown") return end
  local guards = {}
  for i = 1, #j.cfg.site.npc_types.guard do guards[j.cfg.site.npc_types.guard[i]] = true end
  local best, bd = nil, nil
  local ids = env.npcs(ppos, gc.radius) or {}
  for i = 1, #ids do
    local t = env.npc_type(ids[i])
    local p = env.entity_pos(ids[i])
    if guards[t] and p ~= nil then
      local d = (p[1] - ppos[1]) ^ 2 + (p[2] - ppos[2]) ^ 2
      if bd == nil or d < bd or (d == bd and ids[i] < best.id) then best, bd = { id = ids[i], type = t, pos = p }, d end
    end
  end
  if best == nil then
    _report(j, "PC-P2", "FAIL", "no village guard within " .. gc.radius .. " blocks (walk to a guard and rerun)", true)
    return
  end
  local orig = env.team(best.id)
  if type(orig) ~= "table" then _report(j, "PC-P2", "FAIL", "world.entityDamageTeam gave nothing for npc " .. best.id, true) return end
  local test = gc.test_team
  env.set_prop(sb2_asl_probe.GUARD_JOURNAL, { v = 1, id = best.id, type = best.type, pos = best.pos, team = orig, test = test,
    unique = env.unique_id(best.id) })
  j.guard = { id = best.id, orig = orig }
  local okset, err = pcall(env.set_team, best.id, test)
  local after = env.team(best.id)
  local held, samples, can_dmg = 0, 0, nil
  if okset then
    local hold = math.min(j.opt or gc.hold_seconds, gc.hold_max_seconds)
    for _ = 1, hold do
      _sleep(1)
      samples = samples + 1
      local now = env.team(best.id)
      if now == nil then break end
      if _sameTeam(now, test) then held = held + 1 end
      if can_dmg == nil then
        local okc, c = pcall(env.can_damage, best.id, j.player)
        if okc then can_dmg = c end
      end
    end
  end
  -- navrat (vzdy)
  local restored = sb2_asl_probe.restoreGuard(env, j.cfg, best.id, orig)
  j.guard = nil
  local detail = string.format("npc=%d type=%s team %s -> %s (set=%s%s) held=%d/%d can_damage_player=%s restored=%s",
    best.id, best.type, _teamStr(orig), _teamStr(after), tostring(okset), okset and "" or (" error=" .. tostring(err)),
    held, samples, tostring(can_dmg), tostring(restored))
  local pass = okset and _sameTeam(after, test) and samples > 0 and held == samples and restored
  if not restored then env.log(sb2_asl_probe.TAG .. " PC-P2 restore FAILED for npc " .. best.id .. ", journal kept for the next world load", "error") end
  _report(j, "PC-P2", pass and "PASS" or "FAIL", detail .. (pass and "" or " (held<samples = behavior resets the team -> F69)"), true)
end

-- Public API (stable)
-- Vrati straz do povodneho timu a zmaze dennik, ak sa navrat podaril. Vrati true/false.
function sb2_asl_probe.restoreGuard(env, cfg, id, orig)
  local ok = pcall(env.set_team, id, orig)
  local now = env.team(id)
  local restored = ok and _sameTeam(now, orig)
  if restored then env.set_prop(sb2_asl_probe.GUARD_JOURNAL, nil) end
  return restored
end

-- Public API (stable)
-- Upratanie po prerusenej sonde PC-P2 (pad, zatvorenie hry, uvolnenie sveta): najde NPC typu z dennika pri
-- ulozenej polohe, ktore ma testovaci tim, a vrati mu povodny. Vrati pocet vratenych a stav: "restored" | "absent" (v aktivnej
-- oblasti nie je NPC toho typu v testovacom time) | "cleared" (poskodeny dennik) | "timeout" (opts.final) |
-- "waiting" (opts.wait: oblast este nie je nacitana) | "failed" (opts.wait: vratenie zlyhalo). Dennik sa zmaze
-- iba pri restored / absent / cleared / timeout; pri waiting / failed ostava na dalsi pokus.
-- opts = { wait = true (init sveta: NPC sa este nemusia nacitat), final = true (posledny pokus po timeoute) }
function sb2_asl_probe.cleanupJournal(env, cfg, opts)
  opts = opts or {}
  local jr = env.get_prop(sb2_asl_probe.GUARD_JOURNAL)
  if type(jr) ~= "table" or type(jr.pos) ~= "table" then
    env.set_prop(sb2_asl_probe.GUARD_JOURNAL, nil)
    env.log(string.format("%s PC-P2 cleanup: malformed guard journal removed", sb2_asl_probe.TAG), "warn")
    return 0, "cleared"
  end
  local retry = opts.wait == true and opts.final ~= true
  if retry then
    local rect = { jr.pos[1] - 40, jr.pos[2] - 40, jr.pos[1] + 40, jr.pos[2] + 40 }
    local ok = env.load_region(rect)
    if not (ok or env.region_active(rect)) then return 0, "waiting" end
  end
  local n, found, seen = 0, 0, {}
  local function restore(id)
    if seen[id] or env.npc_type(id) ~= jr.type or not _sameTeam(env.team(id), jr.test) then return end
    seen[id] = true
    found = found + 1
    pcall(env.set_team, id, jr.team)
    if _sameTeam(env.team(id), jr.team) then n = n + 1 end
  end
  local ids = env.npcs(jr.pos, 40) or {}
  for i = 1, #ids do restore(ids[i]) end
  if found == 0 and retry and type(jr.unique) == "string" and type(env.load_unique) == "function" then
    local uok, id = pcall(env.load_unique, jr.unique)
    if uok and id ~= nil then restore(id) end
  end
  if retry and found > n then
    return n, "failed"
  end
  env.set_prop(sb2_asl_probe.GUARD_JOURNAL, nil)
  local status = n > 0 and "restored" or (opts.final and "timeout" or "absent")
  if status == "timeout" then
    env.log(string.format("%s PC-P2 cleanup: gave up, %d of %d guard(s) of type %s restored to %s, journal removed", sb2_asl_probe.TAG,
      n, found, tostring(jr.type), _teamStr(jr.team)), "warn")
  else
    env.log(string.format("%s PC-P2 cleanup: restored %d guard(s) of type %s to %s", sb2_asl_probe.TAG, n, tostring(jr.type),
      _teamStr(jr.team)) .. (found == 0 and " (no guard in the test team near the journal position)" or ""), "info")
  end
  return n, status
end

-- Public API (stable)
-- Upratanie dennika PC-P2 po starte sveta: NPC okolo dennika sa nacitaju az po init, preto sa pokus opakuje
-- z update (raz za `every` s) az do `timeout` s. env = ako cleanupJournal. Vrati objekt so :step(dt) -> true (hotovo).
function sb2_asl_probe.newJournalCleanup(env, cfg, timeout, every)
  local c = { env = env, cfg = cfg, left = timeout or 60, every = every or 1, t = 0, done = false, tries = 0 }
  function c:step(dt)
    if self.done then return true end
    self.t = self.t + (type(dt) == "number" and dt or 1 / 60)
    if self.tries > 0 and self.t < self.every then return false end
    self.left, self.t, self.tries = self.left - self.t, 0, self.tries + 1
    local final = self.left <= 0
    local _, status = sb2_asl_probe.cleanupJournal(self.env, self.cfg, { wait = true, final = final })
    self.status = status
    self.done = status ~= "waiting" and status ~= "failed"
    return self.done
  end
  return c
end

-- Internal: caps
local function _probeCaps(j)
  local env = j.env
  local rows = j.cfg.caps.rows
  for i = 1, #rows do
    local r = rows[i]
    local has = env.has(r.api) == true
    _report(j, "CAPS", "INFO", string.format("%s %s=%s", r.row, r.api, has and "yes" or "no"))
    for k = 1, #r.probes do
      _report(j, r.probes[k], "PENDING", string.format("needs %s (%s in this engine: %s); probe not implemented yet", r.row, r.api, has and "yes" or "no"))
    end
  end
end

local RUNNERS = { field = _probeField, site = _probeSite, guard = _probeGuard, caps = _probeCaps }

-- Internal: suhrn
local function _summary(j)
  local c = { PASS = 0, FAIL = 0, INFO = 0, PENDING = 0 }
  for i = 1, #j.results do c[j.results[i].verdict] = (c[j.results[i].verdict] or 0) + 1 end
  j.env.log(string.format("%s summary %s pass=%d fail=%d info=%d pending=%d", sb2_asl_probe.TAG, j.probe, c.PASS, c.FAIL, c.INFO, c.PENDING),
    c.FAIL > 0 and "warn" or "info")
end

-- Public API (stable)
-- Nova uloha. env = engine (pozri engineEnv v sb2_world_diag), cfg = loadConfig, player = entity id hraca.
function sb2_asl_probe.newJob(env, cfg, probe, opt, player, agent_uid)
  local j = { env = env, cfg = cfg, probe = probe, opt = opt, player = player, agent_uid = agent_uid, results = {}, done = false }
  j.co = coroutine.create(function()
    RUNNERS[probe](j)
  end)
  function j:tick(dt)
    if self.done then return false end
    local ok, err = coroutine.resume(self.co, dt)
    if not ok then
      if self.guard ~= nil then
        local r = false
        pcall(function() r = sb2_asl_probe.restoreGuard(self.env, self.cfg, self.guard.id, self.guard.orig) end)
        self.guard = nil
        if not r then self.env.log(sb2_asl_probe.TAG .. " PC-P2 restore after error FAILED, journal kept", "error") end
      end
      _report(self, self.probe == "field" and "S-A5" or (self.probe == "site" and "PC-P3" or (self.probe == "guard" and "PC-P2" or "CAPS")),
        "FAIL", "probe error: " .. tostring(err))
    end
    if not ok or coroutine.status(self.co) == "dead" then
      self.done = true
      _summary(self)
      return false
    end
    return true
  end
  -- stop: navrat straze a koniec
  function j:cancel()
    if self.done then return end
    if self.guard ~= nil then
      pcall(sb2_asl_probe.restoreGuard, self.env, self.cfg, self.guard.id, self.guard.orig)
      self.guard = nil
    end
    _report(self, "STOP", "INFO", "probe '" .. self.probe .. "' cancelled")
    self.done = true
    _summary(self)
  end
  return j
end

-- Public API (stable)
-- Spusti sondu z /sb2 probe (sb2_world_diag.handle). args = { probe, opt, player = uuid }. env ako newJob +
-- players(), unique_id(id), config_load(path), agent_uid. Vrati text odpovede (i18n).
function sb2_asl_probe.start(env, args, T)
  local probe = args.probe
  if probe == "stop" then
    if job == nil or job.done then return T("diag.aslprobe.none") end
    job:cancel()
    job = nil
    return T("diag.aslprobe.stopped")
  end
  local target = nil
  local list = env.players and env.players() or {}
  for i = 1, #list do
    if args.player ~= nil and env.unique_id(list[i]) == args.player then target = list[i] break end
  end
  if target == nil then return T("diag.aslprobe.noPlayer") end
  if sb2_asl_probe.CLIENT_PROBES[probe] then
    env.send(target, sb2_asl_probe.RUN_MESSAGE, { probe = probe, lang = args.lang })
    return T("diag.aslprobe.sent", probe)
  end
  if job ~= nil and not job.done then return T("diag.aslprobe.busy", job.probe) end
  local cfg = sb2_asl_probe.loadConfig(env.config_load)
  job = sb2_asl_probe.newJob(env, cfg, probe, args.opt, target, env.agent_uid)
  job:tick(0)
  if job.done then job = nil end
  return T("diag.aslprobe.started", probe)
end

-- Public API (stable)
-- Kazdy tick world kontextu sb2_world_diag: posunie ulohu a kresli znacky. Bez ulohy a znaciek nic.
function sb2_asl_probe.update(env, dt)
  if job ~= nil then
    if not job:tick(dt) then job = nil end
  end
  if marks ~= nil then
    marks.left = marks.left - (dt or 0)
    if marks.left <= 0 then marks = nil return end
    for i = 1, #marks.points do
      local p = marks.points[i]
      pcall(env.debug_point, { p[1], p[2] }, p[3] == "point" and "red" or (p[3] == "heart" and "red" or "green"))
      pcall(env.debug_text, p[3], { p[1], p[2] + 1 }, "white")
    end
  end
end

-- Public API (stable): je nieco na robotu v update?
function sb2_asl_probe.active() return job ~= nil or marks ~= nil end

-- Internal: pre testy
function sb2_asl_probe._reset() job, marks = nil, nil end
function sb2_asl_probe._job() return job end
function sb2_asl_probe._marks() return marks end

_G["sb2_asl_probe"] = sb2_asl_probe
return sb2_asl_probe
