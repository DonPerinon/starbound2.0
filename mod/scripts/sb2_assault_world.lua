-- mod/scripts/sb2_assault_world.lua
-- Svetova cast utoku na stanicu (docs/station-assault.md 3.3-3.7, 8.2a): prieskum bojiska (cache sb2_asl_field),
-- denník sveta sb2_asl_world a idempotentne upratanie (aj pri init sveta), vyber NPC na uspatie (F64) so snimkou,
-- zaloha sveta (F66) pocas odpoctu a director boja (mod `hold`: posadka bodu, vlny mimo dohladu, drzanie 1 Hz,
-- zufaly protiuder, limit, pauza bez hracov, vysledok hostovi s opakovanim).
-- Vsetko nad injektovanym `env` (engine v sb2_assault_world_main, falosny v testoch).
-- Used by: sb2_assault_world_main (world kontext sb2_world_assault), testy
-- Performance: necinny svet = jedno porovnanie za tick; director tazka praca 1 Hz, spawn 1 / spawn_interval,
--   HUD hracom raz za hud_seconds; prieskum po castiach s rozpoctom (units + ms)
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_util = sb2_load("sb2_util")
local sb2_prng = sb2_load("sb2_prng")
local sb2_asl_field = sb2_load("sb2_asl_field")
local sb2_assault_rules = sb2_load("sb2_assault_rules")

local sb2_assault_world = {}

sb2_assault_world.V = 1
sb2_assault_world.FIELD = "sb2_asl_field"
sb2_assault_world.JOURNAL = "sb2_asl_world"
sb2_assault_world.ACTIVE = "sb2_asl_active"
sb2_assault_world.REPORT = "sb2.universe.assaultReport"   -- = sb2_host_protocol.UMSG.assaultReport (test)
sb2_assault_world.HUD_MESSAGE = "sb2.asl.hud"
sb2_assault_world.EXPEL_MESSAGE = "sb2.asl.expel"
sb2_assault_world.F64 = "world.setEntitiesDormant"
sb2_assault_world.F66 = "world.backupWorld"

local function _log(env, msg, level) env.log("[SB2_ASSAULT] " .. msg, level or "info") end

-- Public API (stable): prefix tagu uspatia (F64 `tag`) pre utok
function sb2_assault_world.tagFor(assault_id) return "sb2_asl_" .. tostring(assault_id) end

-- Public API (stable): tag zalohy sveta (F66 ho zredukuje na [a-z0-9_-], max 32)
function sb2_assault_world.backupTag(assault_id) return ("asl_" .. tostring(assault_id)):lower():gsub("[^%w_%-]", "_"):sub(1, 32) end

-- Public API (stable)
-- Chyba engine riadok? Vrati nil (vsetko je) alebo dovod `no_dormancy` | `no_backup` (karta, 3.8).
function sb2_assault_world.engineReason(cfg, has)
  local f = cfg.field
  if f.dormancy.required and not has(sb2_assault_world.F64) then return "no_dormancy" end
  if f.backup.required and not has(sb2_assault_world.F66) then return "no_backup" end
  return nil
end

-- ---------------------------------------------------------------------------------------------
-- Vyber NPC na uspatie a snimka (3.7.2)
-- ---------------------------------------------------------------------------------------------

local function _set(list)
  local s = {}
  for i = 1, #(list or {}) do s[list[i]] = true end
  return s
end

local function _prefixed(t, prefixes)
  for i = 1, #prefixes do
    if type(t) == "string" and t:sub(1, #prefixes[i]) == prefixes[i] then return true end
  end
  return false
end

-- Public API (stable)
-- npcs = { { id, type } } (vsetky NPC sveta). Vrati sleep = {ids}, despawn = {ids}, snapshot = { [typ] = pocet }
-- (iba uspane; na porovnanie po prebudeni). keep_types a keep_prefixes (posadka hraca `crewmember*`) ostanu bdele.
function sb2_assault_world.selectDormant(cfg, npcs)
  local d = cfg.field.dormancy
  local keep, despawn = _set(d.keep_types), _set(d.despawn_types)
  local sleep, gone, snap = {}, {}, {}
  for i = 1, #(npcs or {}) do
    local n = npcs[i]
    if type(n) == "table" and type(n.id) == "number" then
      if despawn[n.type] then
        gone[#gone + 1] = n.id
      elseif not keep[n.type] and not _prefixed(n.type, d.keep_prefixes) then
        sleep[#sleep + 1] = n.id
        local t = tostring(n.type)
        snap[t] = (snap[t] or 0) + 1
      end
    end
  end
  table.sort(sleep)
  table.sort(gone)
  return sleep, gone, snap
end

-- Public API (stable)
-- Porovnanie snimky po prebudeni. after = { [typ] = pocet } (vratane uspanych). Vrati zoznam { type, missing }.
function sb2_assault_world.compareSnapshot(before, after)
  local out = {}
  for _, t in ipairs(sb2_util.sortedKeys(before or {})) do
    local miss = before[t] - ((after or {})[t] or 0)
    if miss > 0 then out[#out + 1] = { type = t, missing = miss } end
  end
  return out
end

-- Internal: pocty typov zo zoznamu NPC
local function _counts(npcs)
  local c = {}
  for i = 1, #(npcs or {}) do
    local t = tostring(npcs[i].type)
    c[t] = (c[t] or 0) + 1
  end
  return c
end

-- ---------------------------------------------------------------------------------------------
-- Dennik sveta a upratanie (3.7.6)
-- ---------------------------------------------------------------------------------------------

-- Public API (stable): novy dennik pre utok
function sb2_assault_world.newJournal(assault_id, clock)
  return { v = sb2_assault_world.V, assault_id = assault_id, state = "countdown", started_clock = clock or 0,
    dormant = {}, dormant_tag = sb2_assault_world.tagFor(assault_id), snapshot = {}, spawned = {}, backup = nil,
    presence = "hidden", outcome = nil }
end

-- Public API (stable)
-- Nacita dennik; vrati journal | nil, dovod ("none" | "bad_version" | "malformed").
function sb2_assault_world.readJournal(env)
  local j = env.get(sb2_assault_world.JOURNAL)
  if j == nil then return nil, "none" end
  if type(j) ~= "table" then return nil, "malformed" end
  if j.v ~= sb2_assault_world.V then return nil, "bad_version" end
  if type(j.assault_id) ~= "string" or type(j.state) ~= "string" then return nil, "malformed" end
  j.dormant, j.spawned, j.snapshot = j.dormant or {}, j.spawned or {}, j.snapshot or {}
  return j
end

-- Public API (stable)
-- Idempotentne upratanie podla denníka: 1. despawn spawnutych (obrancovia, zoldnieri), 2. prebudenie uspanych
-- (ids + tag), porovnanie snimky, 3. (prezentacia: A0 nic, vlastnika cita presence vrstva), 4. dennik `closed`,
-- sb2_asl_active zmazany. Pri `closed` nerobi nic. Vrati { done, missing = {...}, despawned, woken }.
function sb2_assault_world.cleanup(env, cfg, journal, why)
  local rep = { done = false, missing = {}, despawned = 0, woken = 0 }
  if journal == nil or journal.state == "closed" then return rep end
  journal.state = "cleanup"
  env.set(sb2_assault_world.JOURNAL, journal)
  for i = 1, #journal.spawned do
    local id = journal.spawned[i]
    if type(id) == "number" and env.exists(id) then
      local ok = pcall(env.dismiss, id)
      if ok then rep.despawned = rep.despawned + 1 end
    end
  end
  journal.spawned = {}
  if env.has(sb2_assault_world.F64) then
    local ids = {}
    for i = 1, #journal.dormant do ids[#ids + 1] = journal.dormant[i] end
    local okt, tagged = pcall(env.dormant, journal.dormant_tag)
    if okt and type(tagged) == "table" then
      local seen = _set(ids)
      for i = 1, #tagged do if not seen[tagged[i]] then ids[#ids + 1] = tagged[i] end end
    end
    if #ids > 0 then
      local okw, res = pcall(env.wake, ids)
      if okw and type(res) == "table" and type(res.ok) == "table" then rep.woken = #res.ok
      elseif not okw then _log(env, "wake failed for " .. journal.assault_id .. ": " .. tostring(res), "error") end
    end
    if next(journal.snapshot) ~= nil then
      local okn, npcs = pcall(env.npcs, true)
      if okn then
        rep.missing = sb2_assault_world.compareSnapshot(journal.snapshot, _counts(npcs))
        for i = 1, #rep.missing do
          _log(env, "sb2_asl_npc_missing assault=" .. journal.assault_id .. " type=" .. rep.missing[i].type
            .. " missing=" .. rep.missing[i].missing .. " (offer: /sb2 assault restore)", "error")
        end
      end
    end
  end
  journal.dormant = {}
  journal.state = "closed"
  journal.closed_why = why
  env.set(sb2_assault_world.JOURNAL, journal)
  env.set(sb2_assault_world.ACTIVE, nil)
  rep.done = true
  _log(env, "cleanup of " .. journal.assault_id .. " done (" .. tostring(why) .. "): despawned " .. rep.despawned
    .. ", woken " .. rep.woken .. ", missing types " .. #rep.missing)
  return rep
end

-- Public API (stable)
-- Krok pri kazdom init sveta: dennik, ktory nie je `closed` (pad, uvolneny svet), sa uprace. Neznama verzia =
-- utok sa tu nespusti (zaloguje sa), ostatne kluce sa nemenia. Vrati report cleanup alebo nil.
function sb2_assault_world.cleanupOnInit(env, cfg)
  local j, why = sb2_assault_world.readJournal(env)
  if j == nil then
    if why == "bad_version" or why == "malformed" then
      _log(env, "world journal " .. sb2_assault_world.JOURNAL .. " has an unknown shape (" .. why
        .. "), assaults on this world are refused until it is fixed", "error")
    end
    return nil
  end
  if j.state == "closed" then return nil end
  return sb2_assault_world.cleanup(env, cfg, j, "world_init")
end

-- ---------------------------------------------------------------------------------------------
-- Prieskum bojiska (3.6), cache sb2_asl_field
-- ---------------------------------------------------------------------------------------------

-- Public API (stable): odtlacok field configu (cache sa zahodi pri zmene cisel)
function sb2_assault_world.configHash(cfg)
  local s = cfg.field.scan
  return tostring(sb2_prng.hash(s.half_w, s.half_h, s.cell, s.cells_max, s.spawn_min_path, s.spawn_max_path,
    s.edge_margin, s.dock_clearance, s.anchor_spacing, s.anchors_max, s.min_anchors, s.min_flood_cells,
    cfg.field.point_min_standing, cfg.battle.point_radius))
end

-- Public API (stable)
-- Platna cache? field = world property, day = dnesny ekonomicky den (nil = nevieme, berie sa ako platna).
function sb2_assault_world.fieldFresh(cfg, field, day)
  if type(field) ~= "table" or field.v ~= sb2_assault_world.V then return false end
  if field.config_hash ~= sb2_assault_world.configHash(cfg) then return false end
  if day ~= nil and type(field.scanned_day) == "number" and day - field.scanned_day > cfg.field.scan.ttl_days then return false end
  return type(field.verdict) == "string"
end

-- Internal: kandidati riadiaceho bodu (3.6.1) v poradi configu
local function _pointCandidates(env, cfg, near)
  local fc = cfg.field
  local out = {}
  for i = 1, #fc.point_candidates do
    local kind = fc.point_candidates[i]
    local cand = { kind = kind }
    if kind == "sb2_market" then
      local ids = env.objects(near, fc.object_query_radius, fc.market_object) or {}
      if ids[1] ~= nil then cand.pos = env.pos(ids[1]) end
    elseif kind == "merchant_object" then
      local ids = env.objects(near, fc.object_query_radius, nil) or {}
      for k = 1, #ids do
        local okp, act = pcall(env.object_param, ids[k], "interactAction")
        if okp and act == fc.merchant_interact_action then cand.pos = env.pos(ids[k]) break end
      end
    elseif kind == "agent" then
      local id = env.agent_uid and env.load_unique(env.agent_uid) or nil
      if id ~= nil then cand.pos = env.pos(id) end
    end
    out[#out + 1] = cand
  end
  return out
end

-- Public API (stable)
-- Novy prieskum. args = { near = {x,y} (poloha hraca), dock = {x,y}|nil, day, station_id }. Vrati job s
-- :step(dt) -> done; job.field = vysledok (zapisany do sb2_asl_field) po dokonceni.
function sb2_assault_world.newSurvey(env, cfg, args)
  local fc, sc = cfg.field, cfg.field.scan
  local job = { field = nil, t = 0 }
  local tiles = env.tiles()
  local near = args.near
  local function finish(f)
    f.v, f.config_hash, f.scanned_day, f.station_id = sb2_assault_world.V, sb2_assault_world.configHash(cfg), args.day, args.station_id
    job.field = f
    env.set(sb2_assault_world.FIELD, f)
    _log(env, "field survey of " .. tostring(args.station_id) .. ": verdict " .. f.verdict .. " reason "
      .. tostring(f.reason) .. " anchors " .. #(f.anchors or {}))
  end
  function job:step(dt)
    if self.field ~= nil then return true end
    if self.scan == nil then
      if type(near) ~= "table" then finish({ verdict = "instance", reason = "no_point", anchors = {} }) return true end
      local cands = _pointCandidates(env, cfg, near)
      local point = sb2_asl_field.pickPoint(cands, fc.point_min_standing, function(pos)
        return sb2_asl_field.countStanding(tiles, pos, cfg.battle.point_radius, sc.cell)
      end)
      if point == nil then finish({ verdict = "instance", reason = "no_point", anchors = {} }) return true end
      self.point = point
      self.protected = env.protected(point.pos[1], point.pos[2])
      self.scan = sb2_asl_field.newScan(sc, point.pos, tiles, { dock = args.dock, search_cells = fc.point_search_cells })
      self.budget = { units = sc.units_per_tick, clock = env.clock, seconds = sc.ms_per_tick / 1000 }
      return false
    end
    local done = self.scan:step(self.budget)
    if not done then return false end
    local res = self.scan.result
    local verdict, reason = sb2_asl_field.verdict(res, sc, { protected = self.protected })
    local anchors = {}
    for i = 1, #(res.anchors or {}) do anchors[i] = { res.anchors[i].x, res.anchors[i].y } end
    local p0 = res.p0 or self.point.pos
    finish({ verdict = verdict, reason = reason, point = { p0[1], p0[2] }, point_kind = self.point.kind,
      anchors = anchors, flood_cells = res.cells })
    return true
  end
  return job
end

-- ---------------------------------------------------------------------------------------------
-- Director (3.3 krok 2 az 3.4 krok 7)
-- ---------------------------------------------------------------------------------------------

local Director = {}
Director.__index = Director

-- Public API (stable)
-- Vytvori director (este nic nerobi). a = sb2.asl.begin { assault_id, token, spec, joined = {uuid}, resume?,
-- countdown_s?, hold_s?, limit_s?, seed }. field = platna cache (verdict station). Vrati director | nil, dovod.
function sb2_assault_world.newDirector(env, cfg, a, field)
  if type(a) ~= "table" or type(a.assault_id) ~= "string" or type(a.token) ~= "string" or type(a.spec) ~= "table" then
    return nil, "bad_request"
  end
  local why = sb2_assault_world.engineReason(cfg, env.has)
  if why ~= nil then return nil, why end
  if type(field) ~= "table" or field.verdict ~= "station" or type(field.point) ~= "table" then
    return nil, field and field.reason or "no_field"
  end
  local spec = a.spec
  local self = setmetatable({ env = env, cfg = cfg, id = a.assault_id, token = a.token, spec = spec, field = field,
    point = field.point, anchors = field.anchors or {}, phase = "countdown", t = 0, acc = 0, hud_acc = 0,
    beat_acc = 0, spawn_acc = 0, joined = _set(a.joined), presence = {}, hold = 0, hold_state = "free",
    wave = 0, cleared = 0, queue = {}, units = {}, waves = {}, mercs = {}, elapsed = 0, empty = false,
    seq = 0, result = nil, expel_left = nil, anchor_next = 1, resume = a.resume, backup = nil,
    seed = a.seed or a.assault_id, hold_s = a.hold_s or spec.hold_s, limit_s = a.limit_s or spec.limit_s,
    last_wave_at = 0, pending_reports = {} }, Director)
  if type(a.resume) == "table" then
    self.hold = sb2_util.clamp(tonumber(a.resume.hold) or 0, 0, 1)
    self.cleared = math.floor(tonumber(a.resume.cleared) or 0)
    self.wave = self.cleared
    self.elapsed = tonumber(a.resume.elapsed) or 0
  end
  -- odpocet: 60 s pri nepripojenych hracoch na svete, 20 s pri iba pripojenych (3.3); resume kratky
  local others = false
  for _, pid in ipairs(env.players()) do
    local u = env.uuid(pid)
    if u ~= nil and not self.joined[u] then others = true end
  end
  local f = cfg.field
  self.countdown = a.countdown_s or (others and f.countdown_seconds or f.countdown_participants_only_seconds)
  if type(a.resume) == "table" then self.countdown = cfg.battle.resume_countdown_seconds end
  self.journal = sb2_assault_world.newJournal(a.assault_id, 0)
  return self
end

-- Internal: report hostovi (s opakovanim pre vysledok)
function Director:_report(kind, extra, must)
  local args = { v = 1, kind = kind, assault_id = self.id, token = self.token }
  for k, v in pairs(extra or {}) do args[k] = v end
  local ok, p = pcall(self.env.report, sb2_assault_world.REPORT, args)
  if must then self.pending_reports[#self.pending_reports + 1] = { args = args, promise = ok and p or nil, t = 0, n = 1 } end
  if not ok then _log(self.env, "report " .. kind .. " not sent: " .. tostring(p), "warn") end
end

-- Internal: opakovanie povinnych reportov (vysledok) kym host neodpovie ok
function Director:_retryReports(dt)
  local keep = {}
  for _, r in ipairs(self.pending_reports) do
    local p = r.promise
    local done = false
    if p ~= nil and p:finished() then
      if p:succeeded() and type(p:result()) == "table" and p:result().ok == true then done = true end
      r.promise = nil
    end
    if not done then
      r.t = r.t + dt
      if r.promise == nil and r.t >= 5 then
        r.t, r.n = 0, r.n + 1
        if r.n > 24 then
          _log(self.env, "result of " .. self.id .. " never acknowledged by the host; the host closes it abstractly", "error")
          done = true
        else
          local ok, np = pcall(self.env.report, sb2_assault_world.REPORT, r.args)
          r.promise = ok and np or nil
        end
      end
    end
    if not done then keep[#keep + 1] = r end
  end
  self.pending_reports = keep
end

function Director:_saveJournal() self.env.set(sb2_assault_world.JOURNAL, self.journal) end

-- Public API (stable): start (zapis denníka, zaloha). Vrati true | false, dovod.
function Director:start()
  local env = self.env
  local old = sb2_assault_world.readJournal(env)
  if old ~= nil and old.state ~= "closed" then sb2_assault_world.cleanup(env, self.cfg, old, "new_assault") end
  self.journal.started_clock = 0
  self:_saveJournal()
  env.set(sb2_assault_world.ACTIVE, { assault_id = self.id, phase = "countdown" })
  if type(self.resume) ~= "table" and self.cfg.field.backup.required then
    local ok, h, err = pcall(env.backup, sb2_assault_world.backupTag(self.id))
    if not ok or h == nil then
      self:_abort("backup_failed: " .. tostring(ok and err or h))
      return false, "backup_failed"
    end
    self.backup = { handle = h, t = 0, status = "pending" }
  else
    self.backup = { status = "done", t = 0 }
  end
  self:_report("countdown", { phase = "started", seconds = self.countdown })
  _log(env, "assault " .. self.id .. " countdown " .. self.countdown .. " s" .. (self.resume and " (resume)" or ""))
  return true
end

-- Internal: prerusenie pred bojom (zaloha): nic sa neuspalo ani nespawnlo; host vrati cenu
function Director:_abort(reason)
  self.phase = "done"
  self:_report("countdown", { phase = "aborted", reason = reason }, true)
  self.journal.state = "closed"
  self.journal.closed_why = reason
  self:_saveJournal()
  self.env.set(sb2_assault_world.ACTIVE, nil)
  _log(self.env, "assault " .. self.id .. " aborted: " .. tostring(reason), "error")
end

-- Internal: uspi NPC stanice (koniec odpoctu)
function Director:_sleep()
  local env, cfg = self.env, self.cfg
  local npcs = env.npcs(false)
  local sleep, gone, snap = sb2_assault_world.selectDormant(cfg, npcs)
  for i = 1, #gone do pcall(env.dismiss, gone[i]) end
  if #sleep == 0 then return true, 0 end
  local wake_after = math.min(3600, self.limit_s + cfg.field.dormancy.wake_margin_seconds)
  local ok, res = pcall(env.sleep, sleep, { wakeAfter = wake_after, tag = self.journal.dormant_tag, hidden = true })
  if not ok or type(res) ~= "table" or type(res.ok) ~= "table" then
    return false, "dormancy_failed: " .. tostring(ok and res or res)
  end
  self.journal.dormant = res.ok
  local slept = _set(res.ok)
  local s2 = {}
  for i = 1, #npcs do
    if slept[npcs[i].id] then local t = tostring(npcs[i].type) s2[t] = (s2[t] or 0) + 1 end
  end
  self.journal.snapshot = s2
  self:_saveJournal()
  return true, #res.ok, snap
end

-- Internal: hraci sveta { id, uuid, pos, joined }
function Director:_players()
  local out = {}
  for _, pid in ipairs(self.env.players()) do
    local u = self.env.uuid(pid)
    local p = self.env.pos(pid)
    if p ~= nil then out[#out + 1] = { id = pid, uuid = u, pos = p, joined = u ~= nil and self.joined[u] == true } end
  end
  return out
end

-- Internal: druh jednotky vlny (deterministicky podla seed, vlna, index)
function Director:_role(wave, i)
  local n = self.cfg.npcs
  local total = 0
  for _, r in ipairs(n.roles) do total = total + n.role_weights[r] end
  local u = sb2_prng.new(sb2_prng.hash(tostring(self.seed), "wave", wave, i)):next() * total
  for _, r in ipairs(n.roles) do
    u = u - n.role_weights[r]
    if u < 0 then return r end
  end
  return n.roles[#n.roles]
end

-- Internal: species obrancu z rasy vlastnika
function Director:_species(i)
  local races = self.spec.races
  if type(races) ~= "table" or #races == 0 then return self.cfg.npcs.fallback_species end
  return races[((i - 1) % #races) + 1]
end

-- Internal: spawn jednej NPC (id alebo nil), zapise do denníka
function Director:_spawn(pos, npc_type, species, team, wave, tag)
  local env = self.env
  local params = { scriptConfig = { sb2_assault = { assault_id = self.id, point = { self.point[1], self.point[2] },
    team = team, role = tag, faction = self.spec.faction, radius = self.cfg.battle.point_radius } } }
  local at = env.resolve and env.resolve(pos) or pos
  local ok, id = pcall(env.spawn, at or pos, species, npc_type, env.level(), sb2_prng.hash(self.id, npc_type, #self.journal.spawned + 1), params)
  if not ok or type(id) ~= "number" then
    _log(env, "cannot spawn " .. tostring(npc_type) .. " (" .. tostring(species) .. "): " .. tostring(id), "warn")
    return nil
  end
  self.journal.spawned[#self.journal.spawned + 1] = id
  self.journal_dirty = true
  return id
end

-- Internal: posadka bodu pri starte (3.4 krok 2)
function Director:_garrison()
  local n = self.spec.garrison or 0
  for i = 1, n do
    local dx = ((i % 2 == 0) and 1 or -1) * (1 + math.floor(i / 2) * 2)
    local id = self:_spawn({ self.point[1] + dx, self.point[2] + 1 }, self.cfg.npcs.type_prefix .. self:_role(0, i),
      self:_species(i), "defender", 0, "garrison")
    if id ~= nil then self.units[#self.units + 1] = { id = id, wave = 0, pos = nil } end
  end
end

-- Internal: zoldnieri pri prvom hracovi (dok, 3.5)
function Director:_mercs(players)
  local n = self.spec.mercs or 0
  if n <= 0 then return end
  local at = players[1] and players[1].pos or self.point
  for i = 1, n do
    local id = self:_spawn({ at[1] + i - (n + 1) / 2, at[2] + 1 }, self.cfg.npcs.merc, self.cfg.npcs.fallback_species,
      "ally", 0, "merc")
    if id ~= nil then self.mercs[#self.mercs + 1] = id end
  end
end

-- Internal: zaradi vlnu k spawnu
function Director:_startWave(k, players_n)
  self.wave = k
  self.last_wave_at = self.elapsed
  local n = sb2_assault_rules.waveBudget(self.cfg, self.spec.budget, players_n)
  self.waves[k] = { total = n, spawned = 0 }
  for i = 1, n do self.queue[#self.queue + 1] = { wave = k, role = self:_role(k, i), i = i } end
  if k == self.spec.waves and self.spec.commander and not self.commander_sent then
    self.commander_sent = true
    self.queue[#self.queue + 1] = { wave = k, commander = true, i = n + 1 }
    self.waves[k].total = n + 1
  end
  _log(self.env, "assault " .. self.id .. " wave " .. k .. "/" .. self.spec.waves .. " (" .. n .. " units, players " .. players_n .. ")")
end

-- Internal: zivi obrancovia (odfiltruje mrtvych), vycistene vlny
function Director:_alive()
  local env = self.env
  local keep = {}
  for _, u in ipairs(self.units) do
    if env.exists(u.id) then keep[#keep + 1] = u end
  end
  self.units = keep
  local alive_by = {}
  for _, u in ipairs(keep) do alive_by[u.wave] = (alive_by[u.wave] or 0) + 1 end
  local cleared = 0
  for k = 1, self.wave do
    local w = self.waves[k]
    local done = w == nil or (w.spawned >= w.total and (alive_by[k] or 0) == 0)
    if w == nil and k <= (self.resume and self.resume.cleared or 0) then done = true end
    if done then cleared = k else break end
  end
  if cleared > self.cleared then self.cleared = cleared end
  local mk = {}
  for _, id in ipairs(self.mercs) do if env.exists(id) then mk[#mk + 1] = id end end
  self.mercs = mk
  return #keep
end

-- Internal: jeden spawn z fronty na kotve mimo dohladu
function Director:_spawnOne(players)
  local item = table.remove(self.queue, 1)
  if item == nil then return end
  local pts = {}
  for _, p in ipairs(players) do pts[#pts + 1] = p.pos end
  local env = self.env
  local idx = sb2_assault_rules.pickSpawn(self.cfg, self.anchors, pts, function(a, p) return env.line_clear(a, p) end,
    self.anchor_next)
  local w = self.waves[item.wave]
  if w ~= nil then w.spawned = w.spawned + 1 end
  if idx == nil then return end
  self.anchor_next = idx % math.max(1, #self.anchors) + 1
  local a = self.anchors[idx]
  local npc_type = item.commander and self.cfg.npcs.commander or (self.cfg.npcs.type_prefix .. item.role)
  local id = self:_spawn({ a[1], a[2] + 1 }, npc_type, self:_species(item.i), "defender", item.wave, item.commander and "commander" or "wave")
  if id ~= nil then self.units[#self.units + 1] = { id = id, wave = item.wave } end
end

-- Internal: pocty v okruhu bodu
function Director:_inPoint(players)
  local r2 = self.cfg.battle.point_radius ^ 2
  local pl, def = 0, 0
  for _, p in ipairs(players) do
    local dx, dy = p.pos[1] - self.point[1], p.pos[2] - self.point[2]
    if p.joined and dx * dx + dy * dy <= r2 then pl = pl + 1 end
  end
  for _, u in ipairs(self.units) do
    local pos = self.env.pos(u.id)
    if pos ~= nil then
      local dx, dy = pos[1] - self.point[1], pos[2] - self.point[2]
      if dx * dx + dy * dy <= r2 then def = def + 1 end
    end
  end
  return pl, def
end

-- Internal: HUD stav pre hracov
function Director:hud()
  local p = nil
  if self.phase == "running" or self.phase == "briefing" then
    p = sb2_assault_rules.abstractChance(self.cfg, { hold = self.hold, mercs_alive = #self.mercs, d = self.spec.d,
      cleared = self.cleared, waves = self.spec.waves })
  end
  return { assault_id = self.id, phase = self.phase, station = self.spec.station_name, wave = self.wave,
    waves = self.spec.waves, hold = self.hold, hold_state = self.hold_state, defenders = #self.units,
    allies = #self.mercs, countdown = self.phase == "countdown" and math.max(0, math.ceil(self.countdown - self.t)) or nil,
    backup = self.backup and self.backup.status or nil, left = math.max(0, math.floor(self.limit_s - self.elapsed)),
    point_kind = self.field.point_kind, abstract_p = p, outcome = self.result, expel = self.expel_left,
    hold_s = self.hold_s, join_open = self:joinOpen() }
end

-- Public API (stable): je este mozne sa pripojit (pred join_close_hold a poslednou vlnou)?
function Director:joinOpen()
  return self.hold < self.cfg.battle.join_close_hold and self.wave < self.spec.waves
end

-- Public API (stable): hrac sa pripojil (host overil check-in)
function Director:join(uuid)
  if type(uuid) == "string" then self.joined[uuid] = true end
end

-- Internal: ucastnici = pripojeni s >= min_presence_seconds
function Director:_participants()
  local out = {}
  for _, u in ipairs(sb2_util.sortedKeys(self.joined)) do
    if (self.presence[u] or 0) >= self.cfg.battle.min_presence_seconds then out[#out + 1] = u end
  end
  return out
end

-- Internal: koniec boja (won | lost | retreated | forced): vysledok hostovi, upratanie
function Director:_finish(outcome, report)
  self.result = outcome
  self.seq = self.seq + 1
  if report then
    self:_report("result", { result_id = self.id .. ":" .. outcome, outcome = outcome, hold = self.hold,
      waves_cleared = self.cleared, waves_total = self.spec.waves, participants = self:_participants(),
      mercs_alive = #self.mercs, elapsed = self.elapsed }, true)
  end
  _log(self.env, "assault " .. self.id .. " " .. outcome .. " (hold " .. math.floor(self.hold * 100 + 0.5)
    .. " %, waves cleared " .. self.cleared .. "/" .. self.spec.waves .. ")")
  if outcome == "won" then
    self:_cleanup("won")
  else
    -- prehra/ustup: obrancovia ostanu expel_seconds v pozore, utocnici dostanu cas na odchod (3.2)
    self.expel_left = self.cfg.field.expel_seconds
    self.phase = "expel"
    for _, p in ipairs(self:_players()) do
      if p.joined then pcall(self.env.send, p.id, sb2_assault_world.EXPEL_MESSAGE, { seconds = self.expel_left, assault_id = self.id }) end
    end
  end
end

function Director:_cleanup(why)
  if self.journal_dirty then self:_saveJournal() self.journal_dirty = false end
  sb2_assault_world.cleanup(self.env, self.cfg, self.journal, why)
  self.phase = "done"
end

-- Public API (stable)
-- Prikaz od hosta: koniec (ustup, abstraktne dokoncenie, admin). outcome = retreated | won | lost | aborted.
-- Vysledok uz ma host, director iba uprace (bez reportu).
function Director:stop(outcome)
  if self.phase == "done" then return end
  if self.phase == "countdown" and self.backup and self.backup.status ~= "done" then
    self.journal.state = "closed"
    self:_saveJournal()
    self.env.set(sb2_assault_world.ACTIVE, nil)
    self.phase = "done"
    return
  end
  if self.result == nil then
    self.result = outcome
    if outcome == "won" then self:_cleanup("host_" .. outcome) return end
    self.expel_left = self.cfg.field.expel_seconds
    self.phase = "expel"
  end
end

-- Internal: krok odpoctu
function Director:_countdown(dt)
  local env, b = self.env, self.backup
  if b.status == "pending" then
    b.t = b.t + dt
    local ok, st, detail = pcall(env.backup_status, b.handle)
    if ok and st == "done" then
      b.status, b.path = "done", detail
      self.journal.backup = detail
      self:_saveJournal()
      self:_report("countdown", { phase = "backup_done", backup = detail })
    elseif not ok or st == "failed" then
      self:_abort("backup_failed: " .. tostring(ok and detail or st))
      return
    elseif b.t >= self.cfg.field.backup.timeout_seconds then
      self:_abort("backup_timeout")
      return
    end
  end
  self.t = self.t + dt
  if self.t < self.countdown then return end
  if b.status ~= "done" then
    if b.t >= self.cfg.field.backup.timeout_seconds then self:_abort("backup_timeout") end
    return
  end
  local ok, n, why = self:_sleep()
  if not ok then self:_abort(n) return end
  local players = self:_players()
  self:_garrison()
  self:_mercs(players)
  self.journal.state = "running"
  self:_saveJournal()
  env.set(sb2_assault_world.ACTIVE, { assault_id = self.id, phase = "running" })
  self.phase = "briefing"
  self.t = 0
  self:_report("countdown", { phase = "running", backup = b.path, dormant_n = n or 0 })
end

-- Public API (stable)
-- Krok directora (volat z world update s dt). Vrati false, ked je director hotovy (mozno zahodit).
function Director:update(dt)
  if self.pending_reports[1] ~= nil then self:_retryReports(dt) end
  if self.phase == "done" then return self.pending_reports[1] ~= nil end
  if self.phase == "countdown" then
    self.acc = self.acc + dt
    if self.acc >= 0.5 then self:_countdown(self.acc) self.acc = 0 end
    self:_hudTick(dt)
    return true
  end
  if self.phase == "expel" then
    self.expel_left = self.expel_left - dt
    if self.expel_left <= 0 then self:_cleanup(self.result or "lost") end
    self:_hudTick(dt)
    return true
  end
  if self.phase == "briefing" then
    self.t = self.t + dt
    if self.t >= self.cfg.battle.briefing_seconds then self.phase = "running" self.t = 0 end
    self:_hudTick(dt)
    return true
  end
  -- running
  self.spawn_acc = self.spawn_acc + dt
  if self.spawn_acc >= self.cfg.battle.spawn_interval_seconds and self.queue[1] ~= nil and not self.empty then
    self.spawn_acc = 0
    if #self.units < sb2_assault_rules.aliveCap(self.cfg, self.players_n or 1) then self:_spawnOne(self.last_players or {}) end
  end
  self.acc = self.acc + dt
  if self.acc >= 1 then
    self:_second(self.acc)
    self.acc = 0
  end
  self:_hudTick(dt)
  return true
end

-- Internal: 1 Hz logika boja
function Director:_second(dt)
  local players = self:_players()
  self.last_players = players
  local joined_n = 0
  for _, p in ipairs(players) do
    if p.joined then
      joined_n = joined_n + 1
      self.presence[p.uuid] = (self.presence[p.uuid] or 0) + dt
    end
  end
  self.players_n = math.max(1, #players)
  local was_empty = self.empty
  self.empty = joined_n == 0
  if self.empty ~= was_empty then self:_report("progress", self:_progress()) end
  if self.empty then return end  -- pauza: bez casu, bez spawnu; host po grace dokonci abstraktne
  self.elapsed = self.elapsed + dt
  local alive = self:_alive()
  -- vlny: prva hned, dalsia pri zivych < ratio alebo po intervale; zufaly protiuder od last_wave_hold
  local b = self.cfg.battle
  if self.wave < self.spec.waves then
    local w = self.waves[self.wave]
    local low = w == nil or alive < math.max(1, b.next_wave_alive_ratio * (w.total or 1))
    if self.wave == 0 or self.cleared >= self.wave or (self.queue[1] == nil and low)
        or self.elapsed - self.last_wave_at >= b.wave_interval_seconds then
      self:_startWave(self.wave + 1, #players)
    end
    if self.hold >= b.last_wave_hold and self.wave < self.spec.waves then self:_startWave(self.spec.waves, #players) end
  end
  local pl, def = self:_inPoint(players)
  self.hold, self.hold_state = sb2_assault_rules.holdStep(self.cfg, self.hold, self.hold_s, pl, def, dt)
  if self.journal_dirty then self:_saveJournal() self.journal_dirty = false end
  self.beat_acc = self.beat_acc + dt
  if self.beat_acc >= b.heartbeat_seconds then
    self.beat_acc = 0
    self:_report("progress", self:_progress())
  end
  if self.hold >= 1 then self:_finish("won", true) return end
  if self.elapsed >= self.limit_s then self:_finish("lost", true) return end
end

function Director:_progress()
  return { wave = self.wave, cleared = self.cleared, hold = self.hold, players = self:_participants(),
    mercs_alive = #self.mercs, empty = self.empty, elapsed = self.elapsed, phase = self.phase }
end

-- Internal: HUD hracom sveta raz za hud_seconds
function Director:_hudTick(dt)
  self.hud_acc = self.hud_acc + dt
  if self.hud_acc < self.cfg.battle.hud_seconds then return end
  self.hud_acc = 0
  local h = self:hud()
  for _, pid in ipairs(self.env.players()) do
    local u = self.env.uuid(pid)
    h.joined = u ~= nil and self.joined[u] == true
    pcall(self.env.send, pid, sb2_assault_world.HUD_MESSAGE, h)
  end
end

_G["sb2_assault_world"] = sb2_assault_world
return sb2_assault_world
