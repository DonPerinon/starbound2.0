-- mod/scripts/sb2_assault_host.lua
-- Universe host utoku na stanicu, faza A0 (docs/station-assault.md): drzi `sb2_assault_state`, odpovida na
-- assaultPreview / assaultStart / assaultCheckin / assaultRetreat / assaultGarrison / assaultStatus, prijima
-- reporty directora (assaultReport: field, countdown, progress, result), strazi casovace (preparing, odpocet,
-- heartbeat, grace -> abstraktne dokoncenie) a v dennom kroku: 2c preFaction (externals pre FIS), 3b afterFaction
-- (nepokoje, vzbura, koniec okupacie, reakcie frakcii, cenove eventy). Vysledok: vlastnictvo cez API mocnosti
-- (markOccupied / endOccupation / loseStation), reputacia cez rep host, platby cez knihu firmy.
-- Zapis do mod storage iba v hlavnom vlakne (spravy, tick); denny krok meni iba pamat, plati sa v ticku.
-- Used by: sb2_universe_host (make_assault), testy
-- Performance: spravy O(stanice); tick O(1) + inbox; denny krok O(okupacie + frakcie)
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
local sb2_station = sb2_load("sb2_station")
local sb2_faction_state = sb2_load("sb2_faction_state")
local sb2_power_rules = sb2_load("sb2_power_rules")
local sb2_power_station = sb2_load("sb2_power_station")
local sb2_assault_config = sb2_load("sb2_assault_config")
local sb2_assault_rules = sb2_load("sb2_assault_rules")
local sb2_assault_state = sb2_load("sb2_assault_state")

local sb2_assault_host = {}

sb2_assault_host.ERR_UNAVAILABLE = "assault.error.unavailable"
sb2_assault_host.PROTOCOL = 1
sb2_assault_host.WMSG = { survey = "sb2.asl.survey", begin = "sb2.asl.begin", join = "sb2.asl.join", stop = "sb2.asl.end" }
sb2_assault_host.PRICE_BATTLE = "assault_battle"
sb2_assault_host.PRICE_UNREST = "assault_unrest"

local CO = sb2_faction_state.POWER_ID
local EPS = 1e-9

local Host = {}
Host.__index = Host

local function _log(self, msg, level) self.env.log("[SB2_ASSAULT] " .. msg, level or "info") end
local function _pct(v) return math.floor((v or 0) * 100 + 0.5) end
local function _short(s) return sb2_util.truncateUtf8(tostring(s), 48) end

-- Public API (stable)
-- env = { inner, cfg?, factions (FIS config), log, get_log, get_power, get_reputation, get_company, clock,
--   send_world(world_id, name, args), world_active(world_id)?, client_world(cid)?, uuid_for_client(cid)?,
--   is_admin_uuid?, categories?, chain_rules?, list_backups(world_id)?, restore_backup(world_id, file)?,
--   delete_backup(file)?, make_token() }
function sb2_assault_host.new(env)
  sb2_util.require(type(env) == "table" and type(env.inner) == "table" and type(env.inner.load) == "function"
    and type(env.inner.save) == "function", "assault host: env.inner needs load/save")
  for _, k in ipairs({ "log", "get_power", "get_reputation", "get_company", "clock", "send_world", "make_token" }) do
    sb2_util.require(type(env[k]) == "function", "assault host: env." .. k .. " must be a function")
  end
  sb2_util.require(type(env.factions) == "table", "assault host: env.factions required")
  return setmetatable({ env = env, cfg = nil, state = nil, disabled = nil, dirty = false, inbox = {}, previews = {},
    emitted = { day = -1, n = 0 }, changed = false }, Host)
end

local function _disable(self, why)
  if self.disabled == nil then _log(self, "station assault disabled this session: " .. why, "error") end
  self.disabled = why
  self.dirty = false
end

-- Public API (stable): nacita config a stav; false = vypnute (stav sa neprepise, fail-closed)
function Host:init()
  local okc, cfg = pcall(function() return self.env.cfg and sb2_assault_config.validate(self.env.cfg) or sb2_assault_config.load() end)
  if not okc then _disable(self, "config error: " .. tostring(cfg)) return false end
  self.cfg = cfg
  if not cfg.enabled then
    self.disabled = "disabled in config"
    _log(self, "disabled in sb2_assault.config")
    return false
  end
  local ok, res = pcall(function()
    local raw = self.env.inner.load(sb2_assault_state.KEY)
    if raw == nil then return sb2_assault_state.new() end
    if sb2_assault_state.needsMigration(raw) then
      local from = raw.schema_version
      local bak = sb2_assault_state.backupKey(from)
      self.env.inner.save(bak, raw)
      local back = self.env.inner.load(bak)
      sb2_util.require(type(back) == "table" and back.schema_version == from, "backup '" .. bak .. "' not verified")
      sb2_assault_state.migrate(raw)
      self.dirty = true
    end
    sb2_assault_state.validate(raw)
    return raw
  end)
  if not ok then
    _disable(self, "cannot load '" .. sb2_assault_state.KEY .. "', the stored state is left untouched: " .. tostring(res))
    return false
  end
  self.state = res
  -- start hosta: casovace (heartbeat, grace, preparing) nemeraju vypadok servera (7)
  self.started_at = self.env.clock()
  _log(self, "running" .. (res.active and (", active assault " .. res.active.id .. " (" .. res.active.state .. ")") or ""))
  return true
end

-- Public API (stable)
function Host:isEnabled() return self.state ~= nil and self.disabled == nil end

-- Public API (stable): zapise stav ak sa zmenil; true = zapisane
function Host:save()
  if not self:isEnabled() or not self.dirty then return false end
  local ok, err = pcall(function()
    sb2_assault_state.trim(self.state, self.cfg)
    sb2_assault_state.validate(self.state)
    self.env.inner.save(sb2_assault_state.KEY, self.state)
  end)
  if not ok then
    _log(self, "error: cannot save '" .. sb2_assault_state.KEY .. "': " .. tostring(err) .. " (kept in memory)", "error")
    return false
  end
  self.dirty = false
  return true
end

-- ---------------------------------------------------------------------------------------------
-- Pomocne
-- ---------------------------------------------------------------------------------------------

-- Internal: dennik; s >= 2 vzdy, ostatne do stropu. Chyba vypne dennik, nezhodi utok.
local function _emit(self, draft, severity, cause_key, note_key)
  local L = self.env.get_log and self.env.get_log() or nil
  if L == nil or not L:isEnabled() then return nil end
  if self.emitted.day ~= draft.d then self.emitted = { day = draft.d, n = 0 } end
  if severity < 2 and self.emitted.n >= self.cfg.limits.max_events_per_day then return nil end
  self.emitted.n = self.emitted.n + 1
  local ok, n = pcall(function()
    if cause_key ~= nil then
      local c = L:cause(cause_key, draft.d)
      if c ~= nil then draft.c = { c } end
    end
    local id = L:append(draft)
    if note_key ~= nil and id ~= nil and type(L.note) == "function" then L:note(note_key, id, draft.d) end
    return id
  end)
  if not ok then
    L:disable("assault emitter failed: " .. tostring(n))
    return nil
  end
  return n
end

local function _known(universe, sid)
  for i = 1, #universe.known_stations do
    if universe.known_stations[i].station_id == sid then return universe.known_stations[i] end
  end
  return nil
end

local function _stationName(rec, sid) return _short(rec and rec.display_name or sid) end

local function _seed(universe) return universe.world_seed or universe.universe_id or "sb2" end

-- Internal: stanica z argumentov. world_id ma prednost (id ako agent stanice), aby sa utok nedal namierit na inu
-- stanicu, nez na ktorej svete hrac stoji; station_id iba bez sveta (posadka, stav).
local function _sidFrom(args)
  if type(args.world_id) == "string" and args.world_id ~= "" then return sb2_station.resolveStationId(nil, args.world_id) end
  if type(args.station_id) == "string" and args.station_id ~= "" then return sb2_station.sanitize(args.station_id) end
  return nil
end

local function _member(co, uuid) return co ~= nil and type(uuid) == "string" and co.is_member(uuid) end

-- Internal: susedne frakcie (sfera do neighbour_distance od stanice), bez `except`
local function _neighbours(self, universe, fs, sid, except)
  local rec = _known(universe, sid)
  local out, seen = {}, {}
  if rec == nil or type(rec.world_coords) ~= "table" then return out end
  local dist = self.env.factions.thresholds.neighbour_distance
  for i = 1, #universe.known_stations do
    local r = universe.known_stations[i]
    if type(r.world_coords) == "table" and sb2_power_rules.dist(rec.world_coords, r.world_coords) <= dist then
      local owner = sb2_faction_state.sphereOwner(fs, r.station_id, self.env.factions)
      if owner ~= nil and owner ~= except and not seen[owner] then
        seen[owner] = true
        out[#out + 1] = owner
      end
    end
  end
  table.sort(out)
  return out
end

-- Internal: hlavna stanica frakcie (config capital_station alebo najvyssi tier x vplyv)
local function _capital(self, universe, fs, fid)
  local power = self.env.get_power()
  local list = {}
  for i = 1, #universe.known_stations do
    local r = universe.known_stations[i]
    local row = fs.influence[r.station_id] or {}
    list[#list + 1] = { id = r.station_id, tier = power and power:stationTier(r.station_id) or 1, inf = row[fid] or 0,
      sphere = sb2_faction_state.sphereOwner(fs, r.station_id, self.env.factions) }
  end
  local fc = self.env.factions.factions[fid]
  return sb2_assault_rules.capitalOf(fid, fc and fc.capital_station or nil, list)
end

-- Internal: domovska frakcia rasy
local function _homeOf(self, race)
  if type(race) ~= "string" then return nil end
  return sb2_faction_state.factionForRace(race, self.env.factions)
end

-- Internal: je frakcia F blokuje stanicu? (FIS event)
local function _blockaded(fs, sid, fid, day)
  for _, ev in ipairs(sb2_faction_state.activeEvents(fs, day, "blockade")) do
    if ev.target_station == sid and (fid == nil or ev.faction == fid) then return true end
  end
  return false
end

-- Internal: F ma aktivny najaty gang (C7) proti tejto stanici
local function _gang(stance, sid, day)
  for _, a in ipairs(stance.actions or {}) do
    if a.type == "raid" and a.station == sid and a.start <= day + 1 and a.expires > day then return a end
  end
  return nil
end

-- Internal: cenovy event (regional) do fronty na najblizsi denny krok
local function _queuePrice(self, sid, label, magnitude, days, reason_key)
  local q = self.state.pending_prices or {}
  self.state.pending_prices = q
  q[#q + 1] = { station_id = sid, label = label, magnitude = magnitude, days = days, reason = reason_key }
  self.dirty = true
end

-- Internal: externals pre FIS (2c); kazda polozka s vlastnym id (FIS external_applied ju zapocita raz)
local function _queueExternal(self, id, sid, deltas, aggression)
  local q = self.state.pending_external
  for i = 1, #q do if q[i].id == id then return end end
  q[#q + 1] = { id = id, station_id = sid, deltas = deltas or {}, aggression = aggression }
  self.dirty = true
end

-- Internal: reputacia jedneho hraca (id dedupe, bez podielu skupiny)
local function _rep(self, universe, fs, day, uuid, name, faction, src, delta, id)
  local rep = self.env.get_reputation()
  if rep == nil or type(rep.external) ~= "function" or delta == 0 then return 0 end
  local ok, applied = pcall(rep.external, rep, universe, fs, day, { uuid = uuid, name = name, faction = faction, src = src,
    delta = delta, id = id, no_party = true })
  if not ok then _log(self, "reputation change " .. src .. " failed: " .. tostring(applied), "warn") return 0 end
  return applied or 0
end

-- Internal: hraci, ktorych sa tyka reputacia (clenovia firmy + dobrovolnici z check-inu)
local function _repTargets(co, a)
  local set, out = {}, {}
  for _, u in ipairs(co and co.members or {}) do if not set[u] then set[u] = true out[#out + 1] = u end end
  for u, c in pairs(a and a.checkins or {}) do
    if not set[u] then set[u] = true out[#out + 1] = u end
  end
  table.sort(out)
  return out
end

-- ---------------------------------------------------------------------------------------------
-- Nahlad (7.1) a podmienky (4.1)
-- ---------------------------------------------------------------------------------------------

-- Internal: cely vypocet karty pre stanicu; bez zmeny stavu. Vrati tabulku alebo nil, dovod.
function Host:_compute(universe, fs, day, args)
  local cfg = self.cfg
  local sid = _sidFrom(args)
  if sid == nil then return nil, "bad_request" end
  local rec = _known(universe, sid)
  if rec == nil then return nil, "unknown_station" end
  local power = self.env.get_power()
  if power == nil or not power:isEnabled() then return nil, "power_disabled" end
  local co = power:companyInfo()
  local uuid = args.uuid
  local test = self.state.test == true
  local owner = sb2_faction_state.sphereOwner(fs, sid, self.env.factions)
  local ours = power:ownerOf(sid) == CO
  local tier = power:stationTier(sid)
  local row = fs.influence[sid] or {}
  local f = owner and fs.factions[owner] or nil
  local stance = owner and power:stanceOf(owner) or { grievance = 0 }
  local capital = owner ~= nil and _capital(self, universe, fs, owner) == sid
  -- P4: config + mocnost + tagy sveta (peacekeeper, playerstation)
  local untakeable = false
  for _, id in ipairs(cfg.preconditions.untakeable) do if id == sid then untakeable = true end end
  for _, id in ipairs(power.cfg.takeover.untakeable or {}) do if id == sid then untakeable = true end end
  local wid = (type(args.world_id) == "string" and args.world_id or sid):lower()
  for _, tag in ipairs(cfg.preconditions.untakeable_tags) do
    if wid:find(tag:lower(), 1, true) then untakeable = true end
  end
  -- P5: hlavna stanica domovskej frakcie niektoreho clena, firma pod Koncernom
  local home_capital = false
  local rep = self.env.get_reputation()
  if co ~= nil and rep ~= nil and rep.state ~= nil then
    for _, m in ipairs(co.members) do
      local p = rep.state.players and rep.state.players[m]
      local home = p and _homeOf(self, p.race) or nil
      if home ~= nil and home == owner and capital then home_capital = true end
    end
  end
  local tier_ok = (power:tierIndex(nil) or 1) >= (power:tierIndex(cfg.preconditions.home_capital_min_tier) or 1)
  -- P6: hrac je na svete stanice (ak engine povie jeho svet)
  local here = true
  if type(args.client_world) == "string" then here = args.client_world == args.world_id end
  if type(args.world_id) ~= "string" then here = false end
  -- obrana
  local emb = self.state.emboldened[sid]
  local gang = owner and _gang(stance, sid, day) or nil
  local defence = sb2_assault_rules.defence(cfg, { tier = tier, influence = owner and row[owner] or 0,
    aggression = f and f.aggression or 0, capital = capital, role = nil, at_war = f ~= nil and f.at_war_with ~= nil,
    blockade_days = 0, emboldened = emb ~= nil and emb.faction == owner and emb.until_day > day,
    gang_strength = gang and 0.5 or nil })
  local plan = sb2_assault_rules.plan(cfg, defence.d, tier, capital)
  local mercs = math.floor(sb2_util.clamp(tonumber(args.mercs) or 0, 0, cfg.cost.merc_max))
  local cost = sb2_assault_rules.cost(cfg, tier, mercs)
  local cd = self.state.cooldowns
  local rows, first, war_decl = sb2_assault_rules.preconditions(cfg, {
    enabled = true, company = co ~= nil, member = _member(co, uuid), politics = true, owner = owner, ours = ours,
    untakeable = untakeable, home_capital = home_capital, tier_ok = tier_ok, here = here,
    active = self.state.active ~= nil, day = day, galaxy_next_day = cd.galaxy_next_day,
    station_until = cd.stations[sid], faction_until = owner and cd.factions[owner] or nil,
    cost = test and 0 or cost.total, treasury = co and co.pool or nil,
    co_war = stance.war ~= nil, group_rep = (rep ~= nil and co ~= nil and owner ~= nil) and rep:groupStanding(co.members, owner) or nil })
  if test and first ~= nil and first.id ~= "P1" and first.id ~= "P3" and not (first.id == "P7" and first.reason == "busy") then
    -- admin test: podmienky okrem firmy, vlastnika a behu iba zobrazene
    first = nil
  end
  local field = self.state.fields[sid]
  local consequences = sb2_assault_rules.consequences(cfg, { influence = owner and row[owner] or 0,
    co_influence = row[CO] or 0, capital = capital, tariff = 0 })
  local seq = tostring(sb2_prng.hash(sid, math.floor(defence.d * 10 + 0.5), first and first.id or "ok", cost.total,
    war_decl and 1 or 0, mercs))
  return { sid = sid, rec = rec, co = co, owner = owner, tier = tier, capital = capital, row = row, defence = defence,
    plan = plan, cost = cost, mercs = mercs, rows = rows, first = first, war_decl = war_decl, field = field,
    consequences = consequences, seq = seq, stance = stance, f = f, test = test, gang = gang }
end

-- Internal: verdikt bojiska pre kartu (3.6, 3.8): station | instance (s dovodom) | pending | unknown
local function _fieldView(self, c)
  local f = c.field
  if self.state.test_field_reason ~= nil then return { mode = "refused", reason = self.state.test_field_reason } end
  if f == nil then return { mode = "unknown" } end
  if f.caps ~= nil and f.caps.f64 == false and self.cfg.field.dormancy.required then return { mode = "refused", reason = "no_dormancy" } end
  if f.caps ~= nil and f.caps.f66 == false and self.cfg.field.backup.required then return { mode = "refused", reason = "no_backup" } end
  for _, id in ipairs(self.cfg.field.instance_only) do if id == c.sid then return { mode = "refused", reason = "forced" } end end
  if f.verdict ~= "station" then return { mode = "refused", reason = f.reason or "few_anchors" } end
  return { mode = "station", point_kind = f.point_kind, anchors = f.anchors_n or 0, day = f.day }
end

-- Internal: pozadat svet o prieskum (iba ak je nacitany)
local function _askSurvey(self, universe, c, args, day, force)
  if type(args.world_id) ~= "string" then return false end
  if self.env.world_active ~= nil and not self.env.world_active(args.world_id) then return false end
  local ok, err = pcall(self.env.send_world, args.world_id, sb2_assault_host.WMSG.survey,
    { station_id = c.sid, uuid = args.uuid, dock = args.dock, day = day, force = force })
  if not ok then _log(self, "survey request to " .. tostring(args.world_id) .. " failed: " .. tostring(err), "warn") end
  return ok
end

-- Public API (stable)
-- assaultPreview { v, uuid, world_id, mercs, tier?, dock?, client_world? } -> { ok, station, pre, defence, battle,
-- field, cost, consequences, peaceful, war_declaration, seq, start_ok } | { ok = false, reason }
function Host:preview(universe, fs, day, args)
  if not self:isEnabled() then return { ok = false, error = sb2_assault_host.ERR_UNAVAILABLE, reason = "disabled" } end
  local c, why = self:_compute(universe, fs, day, args)
  if c == nil then return { ok = false, reason = why } end
  local field = _fieldView(self, c)
  local stale = c.field == nil or (c.field.day ~= nil and day - c.field.day > self.cfg.field.scan.ttl_days)
  if stale or args.rescan == true then
    if _askSurvey(self, universe, c, args, day, args.rescan == true) then field.pending = true end
  end
  local pre = {}
  for i, r in ipairs(c.rows) do pre[i] = { r.id, r.ok, r.reason, r.param } end
  local power = self.env.get_power()
  local pcfg = power.cfg.takeover
  local peaceful = sb2_assault_rules.peacefulDays({ co = c.row[CO] or 0, threshold = pcfg.threshold,
    margin = pcfg.margin, lead_days = pcfg.days })
  self.previews[args.uuid or "?"] = { seq = c.seq, d = c.defence.d, sid = c.sid }
  local battle = { waves = c.plan.waves, budget = c.plan.budget, budget2 = sb2_assault_rules.waveBudget(self.cfg, c.plan.budget, 2),
    garrison = c.plan.garrison, hold_s = c.plan.hold_s, limit_s = c.plan.limit_s, commander = c.plan.commander }
  local reactions = {}
  if c.owner ~= nil then
    for _, g in ipairs(_neighbours(self, universe, fs, c.sid, c.owner)) do
      reactions[#reactions + 1] = { g, "alarm", self.cfg.reactions.neighbour_grievance.none }
    end
    for _, fid in ipairs(sb2_faction_state.activeIds(fs, self.env.factions)) do
      local g = fs.factions[fid]
      if fid ~= c.owner and g ~= nil and g.at_war_with == c.owner then
        reactions[#reactions + 1] = { fid, "enemy_of_enemy", self.cfg.reactions.enemy_rep.none }
      end
    end
  end
  return { ok = true, v = sb2_assault_host.PROTOCOL, station = { id = c.sid, name = _stationName(c.rec, c.sid),
      tier = c.tier, owner = c.owner, influence = c.owner and c.row[c.owner] or 0, capital = c.capital,
      co = c.row[CO] or 0 },
    pre = pre, first = c.first and c.first.id or nil, defence = { d = c.defence.d, rows = c.defence.rows },
    battle = battle, field = field, cost = c.cost, mercs = c.mercs, consequences = c.consequences, peaceful = peaceful,
    war_declaration = c.war_decl, war = c.war_decl and { grievance = self.cfg.war_declaration.grievance_min,
      rep = self.cfg.war_declaration.rep_set, neighbours = self.cfg.war_declaration.neighbour_grievance } or nil,
    reactions = reactions, seq = c.seq, test = c.test or nil,
    start_ok = c.first == nil and field.mode == "station",
    active = self.state.active ~= nil and self:_activeView(args.uuid) or nil }
end

-- ---------------------------------------------------------------------------------------------
-- Start (3.3 krok 1, 4.2)
-- ---------------------------------------------------------------------------------------------

local function _remember(self, op_id, reply)
  if type(op_id) ~= "string" then return end
  local ring = self.state.op_ring
  ring[#ring + 1] = { id = op_id, r = reply }
  while #ring > self.cfg.limits.op_ring do table.remove(ring, 1) end
  self.dirty = true
end

local function _replay(self, op_id)
  if type(op_id) ~= "string" then return nil end
  for _, e in ipairs(self.state.op_ring) do if e.id == op_id then return e.r end end
  return nil
end

-- Internal: vyhlasenie vojny (4.2)
function Host:_declareWar(universe, fs, day, c, id, initiator_name)
  local cfg, power = self.cfg, self.env.get_power()
  power:declareWar(c.owner, day, c.sid, cfg.war_declaration.grievance_min)
  local rep = self.env.get_reputation()
  if rep ~= nil and type(rep.standing) == "function" then
    for _, u in ipairs(c.co.members) do
      local v = rep:standing(u, c.owner)
      if v ~= nil and v > cfg.war_declaration.rep_set then
        _rep(self, universe, fs, day, u, nil, c.owner, "assault_declared", cfg.war_declaration.rep_set - v,
          "assault:" .. id .. ":declared:" .. u)
      end
    end
  end
  for _, g in ipairs(_neighbours(self, universe, fs, c.sid, c.owner)) do
    power:addGrievance(g, day, "assault_neighbour", cfg.war_declaration.neighbour_grievance)
  end
  _emit(self, { t = "assault.war_declared", d = day, p = { station = c.sid, faction = c.owner,
    player = _short(initiator_name or "?") } }, 3, nil, "asl:" .. id .. ":war")
end

-- Public API (stable)
-- assaultStart { v, op_id, uuid, name?, world_id, mercs, preview_seq, confirm_war, tier?, client_world? }
-- -> { ok, assault_id } | { ok = false, reason, preview? }
function Host:start(universe, fs, day, args)
  if not self:isEnabled() then return { ok = false, error = sb2_assault_host.ERR_UNAVAILABLE, reason = "disabled" } end
  local old = _replay(self, args.op_id)
  if old ~= nil then return old end
  local c, why = self:_compute(universe, fs, day, args)
  if c == nil then return { ok = false, reason = why } end
  if c.first ~= nil then return { ok = false, reason = "precondition", pre = c.first.id, detail = c.first.reason } end
  if self.state.active ~= nil then return { ok = false, reason = "busy" } end
  local last = self.previews[args.uuid or "?"]
  if args.preview_seq ~= c.seq or last == nil or last.sid ~= c.sid
      or math.abs(last.d - c.defence.d) > self.cfg.preconditions.seq_tolerance_d then
    return { ok = false, reason = "odds_changed", preview = self:preview(universe, fs, day, args) }
  end
  if c.war_decl and args.confirm_war ~= true then return { ok = false, reason = "confirm_war" } end
  local field = _fieldView(self, c)
  if field.mode ~= "station" then return { ok = false, reason = "field", detail = field.reason or field.mode } end
  if self.env.world_active ~= nil and not self.env.world_active(args.world_id) then return { ok = false, reason = "world_not_loaded" } end
  local id = "as_" .. self.state.next_seq
  self.state.next_seq = self.state.next_seq + 1
  self.dirty = true
  -- platba (jedina cesta pixelov, kniha firmy); zoldnieri zvlast, pri chybe sa vysadok vrati
  local co = c.co
  local actor = { uuid = args.uuid, name = _short(args.name or "?") }
  local paid = 0
  local ref = "station:" .. c.sid .. ":" .. id
  if not c.test and c.cost.drop > 0 then
    local ok, err = co.co.host:debit(c.cost.drop, "assault_cost", ref, _stationName(c.rec, c.sid), actor)
    if not ok then return { ok = false, reason = err == "insufficient" and "insufficient" or "payment", detail = err } end
    paid = c.cost.drop
  end
  if not c.test and c.cost.mercs > 0 then
    local ok, err = co.co.host:debit(c.cost.mercs, "assault_mercs", ref, _stationName(c.rec, c.sid), actor)
    if not ok then
      if paid > 0 then co.co.host:credit(paid, "assault_refund", ref, "merc payment failed", actor) end
      return { ok = false, reason = err == "insufficient" and "insufficient" or "payment", detail = err }
    end
    paid = paid + c.cost.mercs
  end
  -- po platbe atomicky: chyba = vratenie ceny a zapamatana odpoved (opakovanie s rovnakym op_id neplati znova)
  local okp, reply = pcall(self._startPaid, self, universe, fs, day, args, c, id, actor, paid, ref)
  if okp then return reply end
  self.state.active = nil
  if paid > 0 then
    local okr, err = co.co.host:credit(paid, "assault_refund", ref, "start failed", actor)
    if not okr then _log(self, "refund of " .. id .. " (" .. paid .. " px) failed: " .. tostring(err), "error") end
  end
  _log(self, "assault " .. id .. " start failed after payment, " .. paid .. " px refunded: " .. tostring(reply), "error")
  local fail = { ok = false, reason = "internal" }
  _remember(self, args.op_id, fail)
  return fail
end

-- Internal: zvysok startu po platbe (vojna, zaznam, dennik, begin); chybu zachyti Host:start
function Host:_startPaid(universe, fs, day, args, c, id, actor, paid, ref)
  if c.war_decl then self:_declareWar(universe, fs, day, c, id, args.name) end
  local now = self.env.clock()
  local races = {}
  local fc = self.env.factions.factions[c.owner]
  for _, r in ipairs(fc and fc.home_races or {}) do races[#races + 1] = r end
  local hold_s, limit_s, countdown = c.plan.hold_s, c.plan.limit_s, nil
  if self.state.test then
    hold_s = self.state.test_hold or self.cfg.admin.test_hold_seconds
    limit_s = self.cfg.admin.test_time_limit_seconds
    countdown = self.cfg.admin.test_countdown_seconds
  end
  local a = { id = id, station_id = c.sid, world_id = args.world_id, faction = c.owner, initiator = args.uuid,
    initiator_name = actor.name, state = "preparing", declared_war = c.war_decl, day = day, created = now,
    token = self.env.make_token(), level = c.tier, test = self.state.test or nil,
    spec = { d = c.defence.d, rows = c.defence.rows, waves = c.plan.waves, budget = c.plan.budget,
      garrison = c.plan.garrison, hold_s = hold_s, limit_s = limit_s, commander = c.plan.commander, mercs = c.mercs,
      races = races, faction = c.owner, station_name = _stationName(c.rec, c.sid), tier = c.tier, capital = c.capital,
      influence_before = c.row[c.owner] or 0, countdown_s = countdown, initiator = args.uuid },
    field = { mode = "station", point_kind = c.field and c.field.point_kind or nil, reason = nil, backup = nil },
    progress = { wave = 0, cleared = 0, hold = 0, players = {}, mercs_alive = c.mercs, last_heartbeat = now,
      empty_since = nil, elapsed = 0 },
    checkins = { [args.uuid] = { first = now } }, cost_paid = paid, cost_ref = ref, op_id = args.op_id }
  self.state.active = a
  _emit(self, { t = "assault.started", d = day, p = { station = c.sid, faction = c.owner, d = math.floor(c.defence.d * 10 + 0.5) / 10,
    waves = c.plan.waves, mercs = c.mercs, player = actor.name } }, 2,
    c.war_decl and ("asl:" .. id .. ":war") or ("fac:" .. c.owner .. ":co"), "asl:" .. id .. ":started")
  _log(self, "assault " .. id .. " on " .. c.sid .. " (" .. c.owner .. ") started by " .. actor.name .. ": D "
    .. string.format("%.1f", c.defence.d) .. ", " .. c.plan.waves .. " waves, cost " .. paid .. " px"
    .. (self.state.test and " [admin test mode]" or ""))
  self:_begin(a, nil)
  local reply = { ok = true, assault_id = id }
  _remember(self, args.op_id, reply)
  self.changed = true
  return reply
end

-- Internal: sb2.asl.begin na svet stanice
function Host:_begin(a, resume)
  local joined = {}
  for u in pairs(a.checkins) do joined[#joined + 1] = u end
  table.sort(joined)
  local ok, p = pcall(self.env.send_world, a.world_id, sb2_assault_host.WMSG.begin, { assault_id = a.id, token = a.token,
    spec = a.spec, joined = joined, resume = resume, seed = tostring(a.id) .. ":" .. tostring(a.token),
    countdown_s = a.spec.countdown_s, hold_s = a.spec.hold_s, limit_s = a.spec.limit_s })
  if not ok then _log(self, "begin of " .. a.id .. " not sent: " .. tostring(p), "warn") end
  -- odpoved sveta (promise) sa skontroluje v ticku: odmietnutie bez reportu = prerusenie (4)
  self.begin_promise = (ok and p ~= nil and type(p) ~= "boolean") and { id = a.id, p = p, resume = resume ~= nil } or nil
end

-- Internal: stav promise bez chyby: nil (caka) | true, vysledok | false, chyba
local function _promise(p)
  local okf, fin = pcall(function() return p:finished() end)
  if not okf then return false, "bad promise" end
  if not fin then return nil end
  local oks, succ = pcall(function() return p:succeeded() end)
  if oks and succ then return true, p:result() end
  local oke, err = pcall(function() return p:error() end)
  return false, oke and err or "failed"
end

-- Internal: svet odpovedal na sb2.asl.begin (odmietnutie bez directora = host by inak cakal preparing_timeout)
function Host:_checkBegin(universe, fs, day)
  local b = self.begin_promise
  if b == nil then return end
  local st, res = _promise(b.p)
  if st == nil then return end
  self.begin_promise = nil
  local a = self.state.active
  if a == nil or a.id ~= b.id then return end
  if st == true and type(res) == "table" and res.ok == true then return end
  local why = st and type(res) == "table" and tostring(res.reason or "refused") or ("begin_failed: " .. tostring(res))
  _log(self, "station world refused the " .. (b.resume and "resume" or "start") .. " of " .. a.id .. ": " .. why, "warn")
  self:_abort(universe, fs, day, why)
end

-- ---------------------------------------------------------------------------------------------
-- Vysledky (6.1, 6.2), prerusenie, abstraktne dokoncenie (5.7)
-- ---------------------------------------------------------------------------------------------

-- Internal: strop zaloh utokov sveta (field.backup.keep, max_mb): najstarsie `asl_` zalohy sa zmazu, najnovsia a
-- zalohy cakajuce na navrat nikdy. Bez F66 list/delete nic.
function Host:_pruneBackups(world_id)
  if self.env.list_backups == nil or self.env.delete_backup == nil then return 0 end
  local okl, list = pcall(self.env.list_backups, world_id)
  if not okl or type(list) ~= "table" then return 0 end
  local mine = {}
  for _, e in ipairs(list) do
    if type(e) == "table" and type(e.tag) == "string" and e.tag:sub(1, 4) == "asl_" and type(e.file) == "string" then mine[#mine + 1] = e end
  end
  table.sort(mine, function(x, y) return (x.timeMs or 0) > (y.timeMs or 0) end)
  local held = {}
  for _, r in ipairs(self.state.restore_pending or {}) do held[r.file] = true end
  local bk = self.cfg.field.backup
  local total, removed = 0, 0
  for i, e in ipairs(mine) do
    total = total + (tonumber(e.bytes) or 0)
    if i > 1 and not held[e.file] and (i > bk.keep or total > bk.max_mb * 1048576) then
      local okd, res, err = pcall(self.env.delete_backup, e.file)
      if okd and res ~= false and not (res == nil and err ~= nil) then
        removed = removed + 1
        total = total - (tonumber(e.bytes) or 0)
      else
        _log(self, "world backup " .. e.file .. " not deleted: " .. tostring(okd and err or res), "warn")
      end
    end
  end
  if removed > 0 then _log(self, "world backups of " .. tostring(world_id) .. ": " .. removed .. " old assault backup(s) deleted") end
  return removed
end

local function _closeActive(self, a, result, mode, day)
  local h = self.state.history
  h[#h + 1] = { id = a.id, station_id = a.station_id, faction = a.faction, day = day, result = result, mode = mode,
    hold = math.floor((a.progress.hold or 0) * 100 + 0.5) / 100 }
  self.state.active = nil
  self.dirty, self.changed = true, true
  if a.world_id ~= nil then
    pcall(self.env.send_world, a.world_id, sb2_assault_host.WMSG.stop, { assault_id = a.id, outcome = result })
    self:_pruneBackups(a.world_id)
  end
end

-- Internal: prerusenie. Pred bojom (zaloha zlyhala, svet odmietol, director neprisiel) sa cena vrati (jediny
-- pripad); ak boj uz bezal (started_clock), dokonci sa abstraktne (5.7), admin reset iba zrusi bez vratenia.
function Host:_abort(universe, fs, day, reason)
  local a = self.state.active
  if a == nil then return end
  if a.started_clock ~= nil then
    if reason ~= "admin_reset" then
      _log(self, "assault " .. a.id .. " interrupted after the battle started (" .. tostring(reason) .. "), finishing abstractly", "warn")
      return self:_abstract(universe, fs, day)
    end
    _emit(self, { t = "assault.aborted", d = day, p = { station = a.station_id, reason = _short(reason) } }, 2, "asl:" .. a.id .. ":started")
    _log(self, "assault " .. a.id .. " cancelled by admin after the battle started, nothing refunded", "warn")
    _closeActive(self, a, "aborted", "live", day)
    return
  end
  local power = self.env.get_power()
  local co = power and power:companyInfo() or nil
  if a.cost_paid > 0 and co ~= nil then
    local ok, err = co.co.host:credit(a.cost_paid, "assault_refund", a.cost_ref, tostring(reason),
      { uuid = a.initiator, name = a.initiator_name or "?" })
    if not ok then _log(self, "refund of " .. a.id .. " (" .. a.cost_paid .. " px) failed: " .. tostring(err), "error") end
  end
  _emit(self, { t = "assault.aborted", d = day, p = { station = a.station_id, reason = _short(reason) } }, 2, "asl:" .. a.id .. ":started")
  _log(self, "assault " .. a.id .. " aborted (" .. tostring(reason) .. "), " .. a.cost_paid .. " px refunded", "warn")
  _closeActive(self, a, "aborted", "live", day)
end

-- Public API (stable)
-- Vysledok utoku: outcome = won | lost | retreated | expired, mode = live | abstract. Aplikuje nasledky 6.1/6.2.
function Host:resolve(universe, fs, day, outcome, mode)
  local a = self.state.active
  if a == nil then return false end
  local cfg, o = self.cfg, self.cfg.outcome
  local power = self.env.get_power()
  local co = power and power:companyInfo() or nil
  local sid, F = a.station_id, a.faction
  local targets = _repTargets(co, a)
  local scd = cfg.preconditions.station_cooldown_days
  local cds = self.state.cooldowns
  cds.galaxy_next_day = day + cfg.preconditions.min_days_between_assaults
  cds.factions[F] = day + cfg.preconditions.faction_cooldown_days
  local players_n = 0
  for _ in pairs(a.checkins) do players_n = players_n + 1 end
  local cause = "asl:" .. a.id .. ":started"
  local p_common = { station = sid, faction = F, mode = mode, hold = _pct(a.progress.hold), players = players_n }
  if outcome == "won" then
    local row = fs.influence[sid] or {}
    local current = sb2_faction_state.sphereOwner(fs, sid, self.env.factions) or F
    local seized = o.seize_share * (row[current] or 0)
    if power ~= nil then
      power:markOccupied(universe, fs, sid, day)
      power:declareWar(F, day, sid, 1.0)
    end
    _queueExternal(self, "assault:" .. a.id .. ":seize", sid, { { current, -seized }, { CO, seized } },
      a.spec.capital and { { F, cfg.outcome.capital_aggression } } or nil)
    for _, u in ipairs(targets) do _rep(self, universe, fs, day, u, nil, F, "assault_won", o.rep_won, "assault:" .. a.id .. ":won:" .. u) end
    _queuePrice(self, sid, sb2_assault_host.PRICE_BATTLE, o.battle_price.won[1], o.battle_price.won[2], "reason.assault_battle")
    local u0 = sb2_assault_rules.u0(cfg, a.spec.influence_before, a.spec.capital)
    self.state.occupations[sid] = { since = day, from_faction = F, u = u0, garrison = 0, u_log = { { day, u0, {} } },
      revolt_last = nil, counter = nil, assault_id = a.id }
    cds.stations[sid] = day + scd.won
    self.state.pending_reactions[#self.state.pending_reactions + 1] = { assault_id = a.id, target = F, station_id = sid,
      capital_fall = a.spec.capital == true, result = "won" }
    _emit(self, { t = "assault.won", d = day, p = p_common }, 3, cause, "asl:" .. a.id .. ":won")
    _emit(self, { t = "assault.occupation_started", d = day, p = { station = sid, u = math.floor(u0 + 0.5) } }, 2,
      "asl:" .. a.id .. ":won", "asl:occ:" .. sid)
  elseif outcome == "lost" or outcome == "retreated" then
    local t = outcome == "lost" and o.lost or o.retreat
    local rep_v = outcome == "lost" and o.rep_lost or o.rep_retreat
    local src = outcome == "lost" and "assault_lost" or "assault_retreat"
    for _, u in ipairs(targets) do _rep(self, universe, fs, day, u, nil, F, src, rep_v, "assault:" .. a.id .. ":" .. outcome .. ":" .. u) end
    local deltas = { { CO, t.co_influence } }
    if outcome == "lost" then deltas[#deltas + 1] = { F, t.owner_influence } end
    _queueExternal(self, "assault:" .. a.id .. ":" .. outcome, sid, deltas, { { F, t.aggression } })
    if power ~= nil then power:addGrievance(F, day, "assault_" .. outcome, t.grievance) end
    if outcome == "lost" then
      self.state.emboldened[sid] = { faction = F, until_day = day + cfg.defence.emboldened_days }
      _queuePrice(self, sid, sb2_assault_host.PRICE_BATTLE, o.battle_price.lost[1], o.battle_price.lost[2], "reason.assault_battle")
    end
    cds.stations[sid] = day + (outcome == "lost" and scd.lost or scd.retreat)
    _emit(self, { t = outcome == "lost" and "assault.lost" or "assault.retreated", d = day, p = p_common },
      outcome == "lost" and 3 or 2, cause)
  else
    -- expired: nikto neprisiel, cena prepada, bez reputacie navyse
    cds.stations[sid] = day + scd.retreat
    _emit(self, { t = "assault.retreated", d = day, p = p_common }, 2, cause)
  end
  _log(self, "assault " .. a.id .. " on " .. sid .. " resolved: " .. outcome .. " (" .. mode .. "), hold "
    .. _pct(a.progress.hold) .. " %, waves cleared " .. tostring(a.progress.cleared) .. "/" .. tostring(a.spec.waves))
  _closeActive(self, a, outcome, mode, day)
  return true
end

-- Internal: abstraktne dokoncenie (5.7) s aktualnym stavom
function Host:_abstract(universe, fs, day)
  local a = self.state.active
  local p = sb2_assault_rules.abstractChance(self.cfg, { hold = a.progress.hold, mercs_alive = a.progress.mercs_alive,
    d = a.spec.d, cleared = a.progress.cleared, waves = a.spec.waves })
  local outcome, u = sb2_assault_rules.abstractRoll(_seed(universe), a.id, p)
  _log(self, "assault " .. a.id .. " finished abstractly: p " .. string.format("%.2f", p) .. ", roll "
    .. string.format("%.3f", u) .. " -> " .. outcome)
  return self:resolve(universe, fs, day, outcome, "abstract")
end

-- ---------------------------------------------------------------------------------------------
-- Reporty directora (world -> host)
-- ---------------------------------------------------------------------------------------------

-- Public API (stable): report odlozeny pocas rozrobeneho dna (spracuje ho tick)
-- Povinne reporty (vysledok, prerusenie, odmietnutie) sa nezaraduju: `busy` = director ich zopakuje po dni, takze
-- odmietnutie v ticku sa nestrati. Plny inbox = busy.
function Host:queueReport(args)
  local must = type(args) == "table" and (args.kind == "result" or (args.kind == "countdown"
    and (args.phase == "aborted" or args.phase == "refused")))
  if must or #self.inbox >= 64 then return { ok = false, reason = "busy" } end
  self.inbox[#self.inbox + 1] = args
  return { ok = true, queued = true }
end

-- Public API (stable)
-- assaultReport { v, kind = field|countdown|progress|result, assault_id?, token?, ... } -> { ok } | { ok = false, reason }
function Host:report(universe, fs, day, args)
  if not self:isEnabled() then return { ok = false, reason = "disabled" } end
  if type(args) ~= "table" or args.v ~= 1 then return { ok = false, reason = "bad_request" } end
  local now = self.env.clock()
  if args.kind == "field" then
    local sid = type(args.station_id) == "string" and args.station_id or nil
    local f = args.field
    if sid == nil or type(f) ~= "table" or type(f.verdict) ~= "string" then return { ok = false, reason = "bad_request" } end
    self.state.fields[sid] = { verdict = f.verdict, reason = f.reason, point_kind = f.point_kind,
      anchors_n = type(f.anchors) == "table" and #f.anchors or 0, day = day,
      caps = type(args.caps) == "table" and { f64 = args.caps.f64 == true, f66 = args.caps.f66 == true } or nil }
    self.dirty, self.changed = true, true
    return { ok = true }
  end
  local a = self.state.active
  if a == nil or args.assault_id ~= a.id then
    -- neskory vysledok uz uzavreteho utoku: duplicita (prvy vyhral)
    for _, id in ipairs(self.state.results_seen) do if id == args.result_id then return { ok = true, duplicate = true } end end
    for _, h in ipairs(self.state.history) do if h.id == args.assault_id then return { ok = true, duplicate = true } end end
    return { ok = false, reason = "unknown_assault" }
  end
  if args.token ~= a.token then
    _log(self, "report for " .. a.id .. " with a bad token refused", "warn")
    return { ok = false, reason = "bad_token" }
  end
  if args.kind == "countdown" then
    if args.phase == "started" then
      a.state, a.countdown_started = "countdown", now
      a.countdown_s = tonumber(args.seconds) or self.cfg.field.countdown_seconds
    elseif args.phase == "backup_done" then
      a.field.backup = type(args.backup) == "string" and args.backup:sub(1, 200) or nil
    elseif args.phase == "running" then
      a.state, a.started_clock = "running", a.started_clock or now
      a.progress.last_heartbeat, a.progress.empty_since = now, nil
      a.field.dormant_n = tonumber(args.dormant_n) or 0
      if type(args.backup) == "string" then a.field.backup = args.backup:sub(1, 200) end
    elseif args.phase == "aborted" or args.phase == "refused" then
      self:_abort(universe, fs, day, tostring(args.reason or args.phase))
    end
    self.dirty, self.changed = true, true
    return { ok = true }
  end
  if args.kind == "progress" then
    local p = a.progress
    p.wave = math.floor(sb2_util.clamp(tonumber(args.wave) or p.wave, 0, a.spec.waves))
    p.cleared = math.floor(sb2_util.clamp(tonumber(args.cleared) or p.cleared, 0, a.spec.waves))
    p.hold = sb2_util.clamp(tonumber(args.hold) or p.hold, 0, 1)
    p.mercs_alive = math.floor(sb2_util.clamp(tonumber(args.mercs_alive) or p.mercs_alive, 0, self.cfg.cost.merc_max))
    p.elapsed = tonumber(args.elapsed) or p.elapsed
    if type(args.players) == "table" then p.players = args.players end
    p.last_heartbeat = now
    if args.empty == true then p.empty_since = p.empty_since or now else p.empty_since = nil end
    if a.state ~= "running" then a.state, a.started_clock = "running", a.started_clock or now end
    self.dirty, self.changed = true, true
    return { ok = true }
  end
  if args.kind == "result" then
    for _, id in ipairs(self.state.results_seen) do if id == args.result_id then return { ok = true, duplicate = true } end end
    local okr, why = sb2_assault_rules.checkResult(self.cfg, args, a, tonumber(args.elapsed))
    if not okr then
      _log(self, "result for " .. a.id .. " refused: " .. why, "warn")
      return { ok = false, reason = why }
    end
    local seen = self.state.results_seen
    seen[#seen + 1] = args.result_id
    a.progress.hold, a.progress.cleared = args.hold, args.waves_cleared
    a.progress.mercs_alive = tonumber(args.mercs_alive) or a.progress.mercs_alive
    self:resolve(universe, fs, day, args.outcome, "live")
    return { ok = true }
  end
  return { ok = false, reason = "bad_request" }
end

-- ---------------------------------------------------------------------------------------------
-- Hraci: check-in, ustup, posadka, stav
-- ---------------------------------------------------------------------------------------------

-- Internal: stav aktivneho utoku pre klienta (bez tokenu)
function Host:_activeView(uuid)
  local a = self.state.active
  if a == nil then return nil end
  local p = sb2_assault_rules.abstractChance(self.cfg, { hold = a.progress.hold, mercs_alive = a.progress.mercs_alive,
    d = a.spec.d, cleared = a.progress.cleared, waves = a.spec.waves })
  return { id = a.id, station_id = a.station_id, world_id = a.world_id, station = a.spec.station_name, faction = a.faction,
    state = a.state, wave = a.progress.wave, waves = a.spec.waves, hold = a.progress.hold, cleared = a.progress.cleared,
    empty = a.progress.empty_since ~= nil, abstract_p = p, joined = uuid ~= nil and a.checkins[uuid] ~= nil,
    join_open = a.progress.hold < self.cfg.battle.join_close_hold and a.progress.wave < a.spec.waves,
    hold_s = a.spec.hold_s, limit_s = a.spec.limit_s }
end

-- Public API (stable)
-- assaultCheckin { v, uuid, assault_id?, client_world? } -> { ok, assault_id, resume? } | { ok = false, reason }
function Host:checkin(universe, fs, day, args)
  if not self:isEnabled() then return { ok = false, reason = "disabled" } end
  local a = self.state.active
  if a == nil or (args.assault_id ~= nil and args.assault_id ~= a.id) then return { ok = false, reason = "finished" } end
  if type(args.uuid) ~= "string" then return { ok = false, reason = "bad_request" } end
  if type(args.client_world) == "string" and args.client_world ~= a.world_id then return { ok = false, reason = "wrong_system" } end
  if a.checkins[args.uuid] ~= nil then
    self:_sendJoin(a, args.uuid)
    return { ok = true, assault_id = a.id, already = true, resume = self:_maybeResume(a) or nil }
  end
  if a.progress.hold >= self.cfg.battle.join_close_hold or a.progress.wave >= a.spec.waves then
    return { ok = false, reason = "join_closed" }
  end
  local power = self.env.get_power()
  local co = power and power:companyInfo() or nil
  a.checkins[args.uuid] = { first = self.env.clock(), guest = not _member(co, args.uuid) or nil }
  self.dirty, self.changed = true, true
  self:_sendJoin(a, args.uuid)
  if self:_maybeResume(a) then return { ok = true, assault_id = a.id, resume = true } end
  return { ok = true, assault_id = a.id }
end

-- Internal: navrat hraca bez zivého directora (svet sa uvolnil, heartbeat chyba): novy director s resume (3.7.5).
-- Plati pre novy aj uz prihlaseny check-in; svet so zivym directorom odpovie `already`.
function Host:_maybeResume(a)
  if a.state ~= "running" then return false end
  if self.env.clock() - self:_since(a.progress.last_heartbeat) <= self.cfg.battle.heartbeat_timeout then return false end
  self:_begin(a, { wave = a.progress.wave, cleared = a.progress.cleared, hold = a.progress.hold, elapsed = a.progress.elapsed })
  return true
end

-- Internal: cas udalosti pre casovace, najskor start hosta (vypadok servera sa nepocita, 7)
function Host:_since(t) return math.max(t or 0, self.started_at or 0) end

function Host:_sendJoin(a, uuid)
  pcall(self.env.send_world, a.world_id, sb2_assault_host.WMSG.join, { assault_id = a.id, uuid = uuid })
end

-- Public API (stable): assaultRetreat { v, op_id, uuid, assault_id } -> { ok } | { ok = false, reason }
function Host:retreat(universe, fs, day, args)
  if not self:isEnabled() then return { ok = false, reason = "disabled" } end
  local a = self.state.active
  if a == nil or args.assault_id ~= a.id then return { ok = false, reason = "finished" } end
  local c = a.checkins[args.uuid]
  if c == nil or c.guest then return { ok = false, reason = "not_participant" } end
  if a.state == "preparing" then return { ok = false, reason = "not_started" } end
  self:resolve(universe, fs, day, "retreated", "live")
  return { ok = true }
end

-- Public API (stable): assaultGarrison { v, uuid, station_id, level } -> { ok, px_per_day } | { ok = false, reason }
function Host:garrison(universe, fs, day, args)
  if not self:isEnabled() then return { ok = false, reason = "disabled" } end
  local power = self.env.get_power()
  local co = power and power:companyInfo() or nil
  if not _member(co, args.uuid) then return { ok = false, reason = "not_member" } end
  local sid = _sidFrom(args)
  local o = sid and self.state.occupations[sid] or nil
  if o == nil then return { ok = false, reason = "not_occupied" } end
  local lvl = tonumber(args.level)
  if lvl == nil or lvl ~= math.floor(lvl) or lvl < 0 or lvl > self.cfg.occupation.garrison_max then return { ok = false, reason = "bad_level" } end
  o.garrison = lvl
  self.dirty, self.changed = true, true
  return { ok = true, level = lvl, px_per_day = lvl * self.cfg.occupation.garrison_px_per_tier * power:stationTier(sid) }
end

-- Internal: riadok okupacie pre UI (zajtrajsie sance)
function Host:_occupationView(universe, fs, sid, o, day)
  local power = self.env.get_power()
  local F = o.from_faction
  local st = power and power:stanceOf(F) or { grievance = 0 }
  local pinfo = power and power:stationInfo(sid) or nil
  local v = { garrison = o.garrison, co_influence = (fs.influence[sid] or {})[CO] or 0, co_war = st.war ~= nil,
    blockaded = _blockaded(fs, sid, F, day), tariff = pinfo and pinfo.tariff or 0, hired_gang = _gang(st, sid, day) ~= nil }
  local delta, rows = sb2_assault_rules.unrestDelta(self.cfg, v)
  local f = fs.factions[F]
  local p_hold, G, R = sb2_assault_rules.revoltHold(self.cfg, o.garrison, 0, o.u, f and f.aggression or 0)
  return { station_id = sid, station = _stationName(_known(universe, sid), sid), since = o.since, u = o.u, garrison = o.garrison,
    from = F, delta = delta, rows = rows, p_revolt = sb2_assault_rules.revoltChance(self.cfg, o.u),
    p_hold = p_hold, g = G, r = R, px_per_day = o.garrison * self.cfg.occupation.garrison_px_per_tier * (power and power:stationTier(sid) or 1),
    days = sb2_assault_rules.occupationDays(self.cfg, o.u, o.garrison, v, 60) }
end

-- Public API (stable)
-- assaultStatus { v, uuid, world_id? } -> { ok, enabled, active?, occupations, cooldowns, history, fields? }
function Host:status(universe, fs, day, args)
  if not self:isEnabled() then
    return { ok = false, error = sb2_assault_host.ERR_UNAVAILABLE, reason = "disabled", detail = self.disabled }
  end
  local occ = {}
  for _, sid in ipairs(sb2_util.sortedKeys(self.state.occupations)) do
    occ[#occ + 1] = self:_occupationView(universe, fs, sid, self.state.occupations[sid], day)
  end
  local h = {}
  for i = math.max(1, #self.state.history - 4), #self.state.history do h[#h + 1] = self.state.history[i] end
  return { ok = true, day = day, active = self:_activeView(args.uuid), occupations = occ, history = h,
    cooldowns = self.state.cooldowns, test = self.state.test or nil }
end

-- Public API (stable)
-- Firemna pritomnost pre dorucenie stanice (docs/content-v05.md C1, station-assault.md 6.1): stanicu drzi firma ->
-- { name, color, species, status = occupied|owned, garrison?, u?, tariff }, inak nil. Iba citanie (denny krok).
-- garrison/u iba pocas okupacie z utoku (pocet firemnych stráží = uroven posadky).
function Host:presenceRow(station_id)
  if not self:isEnabled() then return nil end
  local power = self.env.get_power()
  if power == nil or power:ownerOf(station_id) ~= CO then return nil end
  local co = power:companyInfo()
  if co == nil then return nil end
  local cst = co.co and type(co.co.state) == "table" and co.co.state.company or nil
  if type(cst) ~= "table" then cst = {} end
  local founder = type(cst.founder) == "string" and cst.founder or co.members[1]
  local rep = self.env.get_reputation()
  local p = founder and rep ~= nil and type(rep.state) == "table" and type(rep.state.players) == "table"
    and rep.state.players[founder] or nil
  local info = power:stationInfo(station_id) or {}
  local o = self.state.occupations[station_id]
  return { name = co.name, color = type(cst.color) == "string" and cst.color or nil,
    species = p and type(p.race) == "string" and p.race or nil, status = info.status == "occupied" and "occupied" or "owned",
    garrison = o and o.garrison or nil, u = o and math.floor(o.u + 0.5) or nil, tariff = tonumber(info.tariff) or 0 }
end

-- ---------------------------------------------------------------------------------------------
-- Tick hosta (hlavne vlakno): inbox, casovace, platby posadky, navrat zalohy
-- ---------------------------------------------------------------------------------------------

-- Public API (stable): tick z universe hosta (nie pocas rozrobeneho dna). now = os.time().
function Host:tick(universe, fs, day, now)
  if not self:isEnabled() then return end
  if self.inbox[1] ~= nil then
    local box = self.inbox
    self.inbox = {}
    for i = 1, #box do
      local ok, err = pcall(self.report, self, universe, fs, day, box[i])
      if not ok then _log(self, "queued report failed: " .. tostring(err), "error") end
    end
  end
  self:_checkBegin(universe, fs, day)
  local a = self.state.active
  local b = self.cfg.battle
  if a ~= nil then
    if a.state == "preparing" and now - self:_since(a.created) > b.prepare_timeout_seconds then
      -- svet nikdy neodpovedal (16.1 bod 13): expired, cena prepada (vracia sa iba pri zlyhanej zalohe)
      _log(self, "assault " .. a.id .. ": the station world never confirmed the countdown, expired", "warn")
      self:resolve(universe, fs, day, "expired", "live")
    elseif a.state == "countdown" and now - self:_since(a.countdown_started or a.created)
        > (a.countdown_s or self.cfg.field.countdown_seconds) + self.cfg.field.backup.timeout_seconds + 60 then
      self:_abort(universe, fs, day, "countdown_timeout")
    elseif a.state == "running" then
      local p = a.progress
      local beat = self:_since(p.last_heartbeat)
      if now - beat > b.heartbeat_timeout and p.empty_since == nil then
        p.empty_since = beat
        self.dirty = true
        _log(self, "assault " .. a.id .. ": no heartbeat from the station for " .. (now - beat) .. " s, grace started")
      end
      if p.empty_since ~= nil and now - self:_since(p.empty_since) >= b.rejoin_grace_seconds then
        self:_abstract(universe, fs, day)
      end
    end
  end
  self:_payGarrisons(universe, fs, day)
  self:_restores()
end

-- Internal: posadky okupovanych stanic (naplanovane v dennom kroku, platene tu)
function Host:_payGarrisons(universe, fs, day)
  local q = self.state.pending_charges
  if q == nil or q[1] == nil then return end
  self.state.pending_charges = {}
  self.dirty = true
  local power = self.env.get_power()
  local co = power and power:companyInfo() or nil
  for _, ch in ipairs(q) do
    local o = self.state.occupations[ch.station_id]
    if co ~= nil and o ~= nil and ch.px > 0 then
      local ok, err = co.co.host:debit(ch.px, "garrison", "day:" .. ch.day .. ":" .. ch.station_id, nil)
      if not ok and err ~= "ref_conflict" then
        o.garrison = math.max(0, o.garrison - 1)
        _emit(self, { t = "assault.garrison_unpaid", d = day, p = { station = ch.station_id, level = o.garrison } }, 2)
        _log(self, "garrison at " .. ch.station_id .. " not paid (" .. tostring(err) .. "), level lowered to " .. o.garrison, "warn")
      end
    end
  end
end

-- Internal: navrat zalohy cakajuci na uvolnenie sveta (3.7.3)
function Host:_restores()
  local q = self.state.restore_pending
  if q == nil or q[1] == nil or self.env.restore_backup == nil then return end
  local keep = {}
  for _, r in ipairs(q) do
    if self.env.world_active ~= nil and self.env.world_active(r.world_id) then
      keep[#keep + 1] = r
    else
      local ok, res, err = pcall(self.env.restore_backup, r.world_id, r.file)
      if ok and res then _log(self, "world backup " .. r.file .. " restored for " .. r.world_id)
      else _log(self, "world backup restore of " .. tostring(r.file) .. " failed: " .. tostring(ok and err or res), "error") end
    end
  end
  self.state.restore_pending = keep
  self.dirty = true
end

-- ---------------------------------------------------------------------------------------------
-- Denny krok (8.6): 2c preFaction, 3b afterFaction. Iba pamat, nic sa neuklada (zapis robi universe host).
-- ---------------------------------------------------------------------------------------------

-- Public API (stable): ctx.assault.beforeFaction -> external { reports } | nil
function Host:beforeFaction(day, universe, fs)
  if not self:isEnabled() then return nil end
  local q = self.state.pending_external
  if q[1] == nil then return nil end
  local reports = {}
  for _, e in ipairs(q) do
    local deltas = {}
    for _, d in ipairs(e.deltas) do
      if math.abs(d[2]) > EPS then deltas[#deltas + 1] = { station_id = e.station_id, faction = d[1], delta = d[2] } end
    end
    local agg = nil
    for _, g in ipairs(e.aggression or {}) do
      agg = agg or {}
      agg[#agg + 1] = { faction = g[1], delta = g[2] }
    end
    reports[#reports + 1] = { id = e.id, power = true, influence_deltas = deltas, aggression_deltas = agg }
  end
  self.sent_external = #q
  return { reports = reports }
end

-- Internal: nepokoje jednej okupacie (5.4, 5.5); vrati true, ak okupacia skoncila
function Host:_occupationDay(universe, fs, day, sid, o, seed, events)
  local cfg, oc = self.cfg, self.cfg.occupation
  local power = self.env.get_power()
  if _known(universe, sid) == nil or power == nil or power:ownerOf(sid) ~= CO then
    local why = _known(universe, sid) == nil and "station_gone" or "lost"
    _emit(self, { t = "assault.occupation_ended", d = day, p = { station = sid, days = day - o.since } }, 2, "asl:occ:" .. sid)
    _log(self, "occupation of " .. sid .. " ended: " .. why)
    return true
  end
  local view = self:_occupationView(universe, fs, sid, o, day)
  local u_before = o.u
  o.u = sb2_util.clamp(o.u + view.delta, 0, 100)
  o.u_log[#o.u_log + 1] = { day, math.floor(o.u * 10 + 0.5) / 10, view.rows }
  -- posadka: platba v ticku; zdroj vplyvu `occupation`
  local tier = power:stationTier(sid)
  if o.garrison > 0 then
    local q = self.state.pending_charges or {}
    self.state.pending_charges = q
    q[#q + 1] = { station_id = sid, day = day, px = o.garrison * oc.garrison_px_per_tier * tier }
    local inf = math.min(oc.occupation_influence_cap, oc.occupation_influence_per_level * o.garrison)
    _queueExternal(self, "assault:occ:" .. sid .. ":" .. day, sid, { { CO, inf } })
  end
  if o.u >= oc.unrest_price_min - EPS then
    events[#events + 1] = { station_id = sid, label = sb2_assault_host.PRICE_UNREST, magnitude = oc.unrest_price, days = 1,
      reason = "reason.assault_unrest" }
  end
  if o.u <= oc.unrest_end + EPS then
    power:endOccupation(sid, day)
    _emit(self, { t = "assault.occupation_ended", d = day, p = { station = sid, days = day - o.since } }, 2, "asl:occ:" .. sid)
    _log(self, "occupation of " .. sid .. " ended after " .. (day - o.since) .. " days (unrest " .. string.format("%.1f", o.u) .. ")")
    return true
  end
  -- vzbura: hod s nepokojmi zo vcerajska (karta ukazovala p_revolt na dnes)
  local p = sb2_assault_rules.revoltChance(cfg, u_before)
  if p > 0 and sb2_assault_rules.unit(seed, "revolt", sid .. ":" .. day) < p then
    local f = fs.factions[o.from_faction]
    local p_hold = sb2_assault_rules.revoltHold(cfg, o.garrison, 0, o.u, f and f.aggression or 0)
    o.revolt_last = day
    if sb2_assault_rules.unit(seed, "revolt_hold", sid .. ":" .. day) < p_hold then
      o.u = sb2_util.clamp(o.u + oc.revolt_crushed_u, 0, 100)
      _emit(self, { t = "assault.revolt_crushed", d = day, p = { station = sid, u = math.floor(o.u + 0.5), p_hold = _pct(p_hold) } }, 2, "asl:occ:" .. sid)
    else
      power:loseStation(universe, fs, sid, day, "revolt")
      _queueExternal(self, "assault:revolt:" .. sid .. ":" .. day, sid, { { o.from_faction, oc.revolt_owner_influence },
        { CO, oc.revolt_co_influence } })
      self.state.cooldowns.stations[sid] = day + cfg.preconditions.station_cooldown_days.lost
      _emit(self, { t = "assault.revolt_succeeded", d = day, p = { station = sid, u = math.floor(o.u + 0.5), p_hold = _pct(p_hold) } }, 3, "asl:occ:" .. sid)
      _log(self, "revolt at " .. sid .. " succeeded, the station returns to " .. o.from_faction)
      return true
    end
  end
  return false
end

-- Internal: reakcie ostatnych frakcii po vyhre (6.3)
function Host:_reactionsDay(universe, fs, day, r)
  local cfg = self.cfg
  local power = self.env.get_power()
  local co = power and power:companyInfo() or nil
  local near = {}
  for _, g in ipairs(_neighbours(self, universe, fs, r.station_id, r.target)) do near[g] = true end
  local list = {}
  for _, fid in ipairs(sb2_faction_state.activeIds(fs, self.env.factions)) do
    local g = fs.factions[fid]
    list[#list + 1] = { id = fid, personality = g and g.personality or nil, at_war_with_target = g ~= nil and g.at_war_with == r.target,
      neighbour = near[fid] == true }
  end
  local out = sb2_assault_rules.reactions(cfg, { target = r.target, factions = list, capital_fall = r.capital_fall })
  local agg = {}
  for _, e in ipairs(out) do
    local items = e.kind == "more" and e.rest or { e }
    for _, x in ipairs(items) do
      if x.rep ~= nil and co ~= nil then
        for _, u in ipairs(co.members) do
          _rep(self, universe, fs, day, u, nil, x.faction, "assault_enemy_of_enemy", x.rep, "assault:" .. r.assault_id .. ":eoe:" .. x.faction .. ":" .. u)
        end
      end
      if x.grievance ~= nil and x.grievance ~= 0 and power ~= nil then power:addGrievance(x.faction, day, "assault_" .. x.kind, x.grievance) end
      if x.fear ~= nil then self.state.fear[x.faction] = day + x.fear.days end
      if x.aggression ~= nil then agg[#agg + 1] = { x.faction, x.aggression } end
    end
    if e.kind == "more" then
      _emit(self, { t = "faction.co_assault_reaction_more", d = day, p = { n = e.n } }, 2, "asl:" .. r.assault_id .. ":won")
    else
      _emit(self, { t = "faction.co_assault_reaction", d = day, p = { faction = e.faction, kind = e.kind,
        grievance = _pct(e.grievance or 0), rep = e.rep or 0 } }, 2, "asl:" .. r.assault_id .. ":won")
    end
  end
  if #agg > 0 then _queueExternal(self, "assault:" .. r.assault_id .. ":react", r.station_id, {}, agg) end
end

-- Public API (stable): ctx.assault.afterFaction -> cenove eventy pre hook-inbox alebo nil
function Host:afterFaction(day, universe, fs)
  if not self:isEnabled() then return nil end
  -- externals odoslane v 2c ma FIS (dedupe external_applied); nove z tohto kroku ostanu na zajtra
  if (self.sent_external or 0) > 0 then
    local q = self.state.pending_external
    local keep = {}
    for i = self.sent_external + 1, #q do keep[#keep + 1] = q[i] end
    self.state.pending_external = keep
    self.sent_external = 0
  end
  local seed = _seed(universe)
  local prices = {}
  for _, sid in ipairs(sb2_util.sortedKeys(self.state.occupations)) do
    local o = self.state.occupations[sid]
    local ok, ended = pcall(self._occupationDay, self, universe, fs, day, sid, o, seed, prices)
    if not ok then _log(self, "occupation step of " .. sid .. " failed: " .. tostring(ended), "error")
    elseif ended then self.state.occupations[sid] = nil end
  end
  local reactions = self.state.pending_reactions
  self.state.pending_reactions = {}
  for _, r in ipairs(reactions) do
    local ok, err = pcall(self._reactionsDay, self, universe, fs, day, r)
    if not ok then _log(self, "reactions of " .. tostring(r.assault_id) .. " failed: " .. tostring(err), "error") end
  end
  for _, p in ipairs(self.state.pending_prices or {}) do prices[#prices + 1] = p end
  self.state.pending_prices = {}
  self.dirty, self.changed = true, true
  local events = {}
  for _, p in ipairs(prices) do
    local rec = _known(universe, p.station_id)
    if rec ~= nil then
      local cats = sb2_power_station.imports(self.env.categories, rec.exports)
      if #cats == 0 then cats = { "*" } end
      events[#events + 1] = { type = "regional_event", day = day, station_id = p.station_id, label = p.label,
        magnitude = p.magnitude, categories = cats, expires_day = day + p.days,
        reason = { key = p.reason, params = { { value = math.floor(p.magnitude * 100 + 0.5) } } } }
    end
  end
  if #events == 0 then return nil end
  return events
end

-- ---------------------------------------------------------------------------------------------
-- Admin /sb2 assault (test pomocky, docs/in-game-test-checklist.md blok 24)
-- ---------------------------------------------------------------------------------------------

-- Public API (stable)
-- /sb2 assault [status|retreat] (clen); admin: test on|off, hold <s>, abstract, win, lose, unrest <0-100>,
-- field <reason|off>, restore, reset. args = { uuid, admin, words, world_id }. Vrati { key, params }.
function Host:command(universe, fs, day, args)
  if not self:isEnabled() then return { key = "assault.cmd.disabled", params = { tostring(self.disabled) } } end
  local w = args.words or {}
  local sub = w[1] or "status"
  local a = self.state.active
  if sub == "status" then
    local occ = {}
    for _, sid in ipairs(sb2_util.sortedKeys(self.state.occupations)) do
      local o = self.state.occupations[sid]
      occ[#occ + 1] = sid .. " U=" .. string.format("%.1f", o.u) .. " g=" .. o.garrison
    end
    return { key = "assault.cmd.status", params = { a and (a.id .. " " .. a.station_id .. " " .. a.state .. " wave "
      .. a.progress.wave .. "/" .. a.spec.waves .. " hold " .. _pct(a.progress.hold) .. "%") or "-",
      #occ > 0 and table.concat(occ, ", ") or "-", self.state.test and "on" or "off",
      tostring(self.state.cooldowns.galaxy_next_day) } }
  end
  if sub == "retreat" then
    if a == nil then return { key = "assault.cmd.none" } end
    local r = self:retreat(universe, fs, day, { uuid = args.uuid, assault_id = a.id })
    return { key = r.ok and "assault.cmd.done" or "assault.cmd.failed", params = { r.ok and "retreated" or tostring(r.reason) } }
  end
  if not args.admin then return { key = "diag.error.notAdmin", params = { "assault " .. sub } } end
  if sub == "test" then
    self.state.test = w[2] == "on" or nil
    if w[2] ~= "on" then self.state.test_hold, self.state.test_field_reason = nil, nil end
    self.dirty = true
    _log(self, "admin: test mode " .. (self.state.test and "on" or "off"))
    return { key = "assault.cmd.test", params = { self.state.test and "on" or "off" } }
  elseif sub == "hold" then
    local s = tonumber(w[2])
    if s == nil or s < 1 or s > 3600 then return { key = "assault.cmd.usage" } end
    self.state.test_hold = math.floor(s)
    self.dirty = true
    return { key = "assault.cmd.done", params = { "hold " .. self.state.test_hold .. " s (test mode)" } }
  elseif sub == "field" then
    -- simulacia chybajuceho engine riadku / zleho prieskumu: karta ukaze odmietnutie (9b checklistu)
    local r = w[2]
    self.state.test_field_reason = (r ~= nil and r ~= "off") and r or nil
    self.dirty = true
    return { key = "assault.cmd.done", params = { "field " .. tostring(self.state.test_field_reason or "off") } }
  elseif sub == "abstract" or sub == "win" or sub == "lose" then
    if a == nil then return { key = "assault.cmd.none" } end
    if sub == "abstract" then
      a.progress.empty_since = self.env.clock() - self.cfg.battle.rejoin_grace_seconds
      self:_abstract(universe, fs, day)
    else
      if sub == "win" then a.progress.hold = 1 end
      self:resolve(universe, fs, day, sub == "win" and "won" or "lost", "live")
    end
    _log(self, "admin: assault forced " .. sub)
    return { key = "assault.cmd.done", params = { sub } }
  elseif sub == "unrest" then
    local u = tonumber(w[2])
    local sid = w[3] or (type(args.world_id) == "string" and sb2_station.resolveStationId(nil, args.world_id)) or nil
    local o = sid and self.state.occupations[sid] or nil
    if u == nil or o == nil then return { key = "assault.cmd.noOccupation" } end
    o.u = sb2_util.clamp(u, 0, 100)
    self.dirty = true
    return { key = "assault.cmd.done", params = { "unrest " .. sid .. " = " .. o.u } }
  elseif sub == "restore" then
    local wid = args.world_id
    if type(wid) ~= "string" or self.env.list_backups == nil then return { key = "assault.cmd.noBackup" } end
    local okl, list = pcall(self.env.list_backups, wid)
    local best = nil
    for _, e in ipairs(okl and type(list) == "table" and list or {}) do
      if type(e.tag) == "string" and e.tag:sub(1, 4) == "asl_" and (best == nil or (e.timeMs or 0) > (best.timeMs or 0)) then best = e end
    end
    if best == nil then return { key = "assault.cmd.noBackup" } end
    local q = self.state.restore_pending or {}
    self.state.restore_pending = q
    q[#q + 1] = { world_id = wid, file = best.file }
    self.dirty = true
    _log(self, "admin: restore of " .. tostring(best.file) .. " queued until " .. wid .. " is unloaded", "warn")
    return { key = "assault.cmd.restore", params = { tostring(best.file) } }
  elseif sub == "reset" then
    if a ~= nil then self:_abort(universe, fs, day, "admin_reset") end
    self.state.cooldowns = { stations = {}, factions = {}, galaxy_next_day = 0 }
    self.dirty = true
    return { key = "assault.cmd.done", params = { "reset cooldowns" } }
  end
  return { key = "assault.cmd.usage" }
end

_G["sb2_assault_host"] = sb2_assault_host
return sb2_assault_host
