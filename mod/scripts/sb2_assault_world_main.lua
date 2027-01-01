-- mod/scripts/sb2_assault_world_main.lua
-- Vstupny skript world kontextu sb2_world_assault (mod/worldserver.config.patch scriptContexts): engine env pre
-- sb2_assault_world, handlery sprav sb2.asl.* od universe hosta (universe.sendWorldMessage) a update, ktory
-- posuva prieskum bojiska a director. Pri init sveta uprace nedokonceny dennik utoku (3.7.6).
-- Engine API F64/F66 sa iba detekuje (bez nich boj na stanici nezacne, host to povie na karte).
-- Used by: engine (world init/update/uninit), testy (engineEnv iba cez falosne globaly)
-- Performance: necinny svet = dve porovnania za tick
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_assault_world_main = {}

sb2_assault_world_main.MSG = {
  survey = "sb2.asl.survey",
  begin = "sb2.asl.begin",
  join = "sb2.asl.join",
  stop = "sb2.asl.end",
  status = "sb2.asl.status",
}

local SOLID = { "Block", "Slippery", "Null" }
local FLOOR = { "Block", "Slippery", "Platform" }

local W, cfg, env = nil, nil, nil
local director, survey = nil, nil
local draining = {}        -- stare directory s neodoslanymi povinnymi reportmi (nahradene novym)
local compare_in = nil     -- odlozena kontrola snimky po upratani pri init sveta (s)

local function _log(msg, level)
  if level == "error" then sb.logError("%s", msg) elseif level == "warn" then sb.logWarn("%s", msg) else sb.logInfo("%s", msg) end
end

-- Internal: je API enginu (napr. "world.setEntitiesDormant")?
local function _hasApi(path)
  local t = _G
  for part in string.gmatch(path, "[^%.]+") do
    if type(t) ~= "table" then return false end
    t = t[part]
  end
  return type(t) == "function"
end

-- Internal: cely svet ako oblast dotazu
local function _whole()
  local s = world.size()
  local w, h = (type(s) == "table" and s[1] or 4000), (type(s) == "table" and s[2] or 2000)
  return { w / 2, h / 2 }, math.max(w, h)
end

-- Public API (stable): engine env pre sb2_assault_world (iba v hre)
function sb2_assault_world_main.engineEnv()
  local hcfg = nil
  local okh, hc = pcall(function() return sb2_load("sb2_host_protocol").loadConfig() end)
  if okh then hcfg = hc end
  return {
    log = _log,
    clock = (type(os) == "table" and type(os.clock) == "function") and os.clock or nil,
    get = function(k) local v = world.getProperty(k); return v end,
    set = function(k, v) world.setProperty(k, v) end,
    has = _hasApi,
    players = function() local l = world.players(); return l end,
    uuid = function(id) local u = world.entityUniqueId(id); return u end,
    pos = function(id) local p = world.entityPosition(id); return p end,
    exists = function(id) local e = world.entityExists(id); return e end,
    npcs = function(include_dormant)
      local c, r = _whole()
      local opts = include_dormant and { includeDormant = true } or {}
      local out = {}
      for _, id in ipairs(world.npcQuery(c, r, opts)) do
        out[#out + 1] = { id = id, type = world.npcType(id), pos = world.entityPosition(id) }
      end
      return out
    end,
    region_active = type(world.regionActive) == "function"
      and function(rect) local v = world.regionActive(rect); return v end or nil,
    sleep = function(ids, opts) local r = world.setEntitiesDormant(ids, true, opts); return r end, -- sb2-compat-ignore (F64)
    wake = function(ids) local r = world.setEntitiesDormant(ids, false); return r end, -- sb2-compat-ignore (F64)
    dormant = function(tag) local r = world.dormantEntities(tag); return r end, -- sb2-compat-ignore (F64)
    backup = function(tag) local h, err = world.backupWorld(tag); return h, err end, -- sb2-compat-ignore (F66)
    backup_status = function(h) local s, d = world.backupStatus(h); return s, d end, -- sb2-compat-ignore (F66)
    spawn = function(pos, species, npc_type, level, seed, params)
      local id = world.spawnNpc(pos, species, npc_type, level, seed, params)
      return id
    end,
    resolve = function(pos)
      local p = world.resolvePolyCollision({ { -0.75, -2.5 }, { 0.75, -2.5 }, { 0.75, 1.5 }, { -0.75, 1.5 } }, pos, 6)
      return p
    end,
    dismiss = function(id) world.callScriptedEntity(id, "sb2_asl_dismiss") end,
    -- frakcna straz / uradnik (sb2_presence_npc): true = prijal, nil = NPC bez tejto funkcie
    enlist = function(id, info) local r = world.callScriptedEntity(id, "sb2_asl_enlist", info); return r end,
    release = function(id, outcome) world.callScriptedEntity(id, "sb2_asl_release", outcome) end,
    line_clear = function(a, b) return not world.lineTileCollision(a, b) end,
    send = function(id, name, args) world.sendEntityMessage(id, name, args) end,
    report = function(name, args) local p = universe.sendOwnUniverseMessage(name, args); return p end,
    level = function() local l = world.threatLevel(); return l end,
    tiles = function()
      local s = world.size()
      return {
        solid = function(x, y) local v = world.pointTileCollision({ x + 0.5, y + 0.5 }, SOLID); return v end,
        floor = function(x, y) local v = world.pointTileCollision({ x + 0.5, y + 0.5 }, FLOOR); return v end,
        liquid = function(x, y) local l = world.liquidAt({ x, y }); return type(l) == "table" and l[2] or 0 end,
        dungeon = function(x, y) local d = world.dungeonId({ x, y }); return d end,
        world_w = type(s) == "table" and s[1] or nil, world_h = type(s) == "table" and s[2] or nil,
      }
    end,
    protected = function(x, y) local v = world.isTileProtected({ x, y }); return v end,
    objects = function(pos, r, name)
      local list = world.objectQuery(pos, r, name and { name = name, order = "nearest" } or { order = "nearest" })
      return list
    end,
    object_param = function(id, key) local v = world.getObjectParameter(id, key); return v end,
    load_unique = function(uid) local id = world.loadUniqueEntity(uid); if id == 0 then return nil end return id end,
    agent_uid = hcfg and hcfg.agent_unique_id or nil,
  }
end

-- Internal: hrac podla uuid
local function _playerByUuid(uuid)
  for _, id in ipairs(world.players()) do
    if world.entityUniqueId(id) == uuid then return id end
  end
  return nil
end

-- Internal: config a moduly az pri prvej potrebe (necinny svet ich nenacita)
local function _ready()
  if W ~= nil then return true end
  W = sb2_load("sb2_assault_world")
  cfg = sb2_load("sb2_assault_config").load()
  env = sb2_assault_world_main.engineEnv()
  return true
end

-- Internal: report prieskumu hostovi
local function _reportField(station_id, f)
  pcall(env.report, W.REPORT, { v = 1, kind = "field", station_id = station_id, field = f,
    caps = { f64 = env.has(W.F64), f66 = env.has(W.F66) } })
end

-- Internal: handlery (world spravy posiela iba server: universe.sendWorldMessage, vzor sb2_world_diag)
-- Internal: odmietnutie zaciatku boja hostovi; opakuje sa ako povinny report (host inak caka 300 s)
local function _refuse(args, why)
  local a = type(args) == "table" and args or {}
  if type(a.assault_id) ~= "string" or type(a.token) ~= "string" then return end
  local report = { v = 1, kind = "countdown", phase = "refused", reason = why, assault_id = a.assault_id, token = a.token }
  local ok, p = pcall(env.report, W.REPORT, report)
  draining[#draining + 1] = W.newReporter(env, report, ok and p or nil)
end

-- Internal: novy director; stary s cakajucimi reportmi dobehne v `draining`
local function _setDirector(d)
  if director ~= nil and director ~= d and director.pending_reports[1] ~= nil then draining[#draining + 1] = director end
  director = d
end

local function _handlers()
  message.setHandler(sb2_assault_world_main.MSG.survey, function(_, _, args)
    _ready()
    args = type(args) == "table" and args or {}
    local cached = env.get(W.FIELD)
    if not args.force and W.fieldFresh(cfg, cached, args.day) then
      _reportField(args.station_id, cached)
      return { ok = true, field = cached }
    end
    if survey ~= nil then return { ok = true, pending = true } end
    local pid = type(args.uuid) == "string" and _playerByUuid(args.uuid) or nil
    local near = pid and env.pos(pid) or nil
    survey = { job = W.newSurvey(env, cfg, { near = near, dock = args.dock, day = args.day, station_id = args.station_id }),
      station_id = args.station_id }
    return { ok = true, pending = true }
  end)
  message.setHandler(sb2_assault_world_main.MSG.begin, function(_, _, args)
    _ready()
    if director ~= nil and director.phase ~= "done" then
      if type(args) == "table" and director.id == args.assault_id then return { ok = true, already = true } end
      _refuse(args, "busy")
      return { ok = false, reason = "busy" }
    end
    local field = env.get(W.FIELD)
    local d, why = W.newDirector(env, cfg, args, field)
    if d == nil then
      _refuse(args, why)
      return { ok = false, reason = why }
    end
    local ok, why2 = d:start()
    -- aj zlyhany start ostane: jeho povinny report (aborted) sa opakuje v update, kym ho host neprijme
    _setDirector(d)
    return { ok = ok, reason = why2 }
  end)
  message.setHandler(sb2_assault_world_main.MSG.join, function(_, _, args)
    if director == nil or type(args) ~= "table" or args.assault_id ~= director.id then return { ok = false } end
    director:join(args.uuid)
    return { ok = true }
  end)
  message.setHandler(sb2_assault_world_main.MSG.stop, function(_, _, args)
    if type(args) ~= "table" then return { ok = false } end
    _ready()
    if director ~= nil and director.id == args.assault_id then
      director:stop(args.outcome)
      return { ok = true }
    end
    -- bez directora (reload sveta): dennik tohto utoku sa uprace
    local j = W.readJournal(env)
    if j ~= nil and j.assault_id == args.assault_id and j.state ~= "closed" then W.cleanup(env, cfg, j, "host_" .. tostring(args.outcome)) end
    return { ok = true }
  end)
  message.setHandler(sb2_assault_world_main.MSG.status, function(_, _, _)
    if director == nil then return { ok = true, active = false } end
    return { ok = true, active = director.phase ~= "done", hud = director:hud() }
  end)
end

-- Public API (stable): engine init
function sb2_assault_world_main.init()
  if type(message) ~= "table" or type(message.setHandler) ~= "function" then return end
  _handlers()
  -- upratanie po pade / uvolnenom svete (3.7.6): iba ak dennik existuje (jedno citanie property)
  if world.getProperty("sb2_asl_world") ~= nil then
    local ok, err = pcall(function()
      _ready()
      local rep = W.cleanupOnInit(env, cfg)
      if rep ~= nil and rep.deferred then compare_in = cfg.field.dormancy.init_compare_delay_seconds end
    end)
    if not ok then sb.logError("[SB2_ASSAULT] cleanup on world init failed: %s", tostring(err)) end
  end
end

-- Public API (stable): engine update
function sb2_assault_world_main.update(dt)
  if director == nil and survey == nil and compare_in == nil and draining[1] == nil then return end
  dt = type(dt) == "number" and dt or (1 / 60)
  if compare_in ~= nil then
    compare_in = compare_in - dt
    if compare_in <= 0 then
      compare_in = nil
      local ok, err = pcall(W.compareDeferred, env, cfg)
      if not ok then sb.logError("[SB2_ASSAULT] deferred snapshot check failed: %s", tostring(err)) end
    end
  end
  if draining[1] ~= nil then
    local keep = {}
    for _, r in ipairs(draining) do
      local ok, more = pcall(r.update, r, dt)
      if ok and more then keep[#keep + 1] = r end
    end
    draining = keep
  end
  if survey ~= nil then
    local ok, done = pcall(survey.job.step, survey.job, dt)
    if not ok then
      sb.logError("[SB2_ASSAULT] field survey failed: %s", tostring(done))
      survey = nil
    elseif done then
      _reportField(survey.station_id, survey.job.field)
      survey = nil
    end
  end
  if director ~= nil then
    local ok, alive = pcall(director.update, director, dt)
    if not ok then
      sb.logError("[SB2_ASSAULT] director failed, cleaning up: %s", tostring(alive))
      pcall(W.cleanup, env, cfg, director.journal, "director_error")
      director = nil
    elseif not alive then
      director = nil
    end
  end
end

_G["sb2_assault_world_main"] = sb2_assault_world_main

function init() sb2_assault_world_main.init() end
function update(dt) sb2_assault_world_main.update(dt) end

return sb2_assault_world_main
