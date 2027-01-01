-- mod/scripts/sb2_asl_probe_player.lua
-- Generic script kontext hraca `sb2_asl_probe` (mod/player.config.patch), klientska cast sond /sb2 probe
-- (sb2_asl_probe): ukaze riadky sond v chate (a verdikt radiom), kresli debug znacky bodov bojiska, odpovie
-- svetu polohou priletu hraca (dok pre dock_clearance) a spusti PC-P1 `/sb2 probe dungeons`:
-- celestial.visitableParameters planet aktualneho systemu (vzor FU kukagps) -> zoznamy dungeonov a kandidati
-- z katalogu (sb2_site_survey.candidates). Riadky "[SB2_ASL_PROBE] PC-P1 ..." do logu aj chatu.
-- Used by: engine (player init/update), testy (runDungeons nad falosnym env)
-- Performance: idle = dve porovnania za tick; znacky iba show_seconds po prieskume
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_asl_probe = sb2_load("sb2_asl_probe")
local sb2_site_survey = sb2_load("sb2_site_survey")

local sb2_asl_probe_player = {}

local job = nil
local marks = nil     -- { points, left }
local arrival = nil   -- { world, pos } prva poloha hraca vo svete
local radio_n = 0

-- Public API (stable)
-- CelestialWorld id -> suradnica { location = {x, y, z}, planet, satellite } alebo nil (vzor kukagps).
function sb2_asl_probe_player.parseCelestialWorld(s)
  if type(s) ~= "string" then return nil end
  local parts = {}
  for p in (s .. ":"):gmatch("([^:]*):") do parts[#parts + 1] = p end
  if parts[1] ~= "CelestialWorld" then return nil end
  local x, y, z, pl = tonumber(parts[2]), tonumber(parts[3]), tonumber(parts[4]), tonumber(parts[5])
  if x == nil or y == nil or z == nil or pl == nil then return nil end
  return { location = { x, y, z }, planet = pl, satellite = tonumber(parts[6]) or 0 }
end

-- Public API (stable): kluc suradnice planety "x:y:z:planet[:sat]"
function sb2_asl_probe_player.coordKey(c)
  if type(c) ~= "table" or type(c.location) ~= "table" then return "?" end
  local k = string.format("%d:%d:%d:%d", c.location[1], c.location[2], c.location[3], c.planet or 0)
  if (c.satellite or 0) ~= 0 then k = k .. ":" .. c.satellite end
  return k
end

-- Internal: zapis riadku
local function _line(env, results, verdict, detail, radio)
  local line = string.format("%s PC-P1 %s %s", sb2_asl_probe.TAG, verdict, detail)
  results[#results + 1] = verdict
  env.log(line, verdict == "FAIL" and "warn" or "info")
  env.chat(line)
  if radio then env.radio(line) end
end

-- Internal: cakanie na parametre (klientska celestial DB ich dotiahne zo servera)
local function _params(env, coord, seconds)
  local t = 0
  while true do
    local ok, p = pcall(env.visitableParameters, coord)
    if ok and type(p) == "table" then return p end
    if t >= seconds then return nil end
    t = t + (coroutine.yield() or 0)
  end
end

-- Public API (stable)
-- PC-P1 ako coroutine funkcia. env = { log, chat, radio, worldId(), currentSystem(), children(coord),
-- visitableParameters(coord), planetName(coord) }, cfg = sb2_probes.config.
function sb2_asl_probe_player.runDungeons(env, cfg)
  local results = {}
  local dc, sc = cfg.dungeons, cfg.site
  local current = sb2_asl_probe_player.parseCelestialWorld(env.worldId())
  local sys = nil
  if current ~= nil then sys = { location = current.location } else
    local ok, s = pcall(env.currentSystem)
    if ok and type(s) == "table" and type(s.location) == "table" then sys = { location = s.location } end
  end
  if sys == nil then
    _line(env, results, "FAIL", "not in a star system (on a planet or on the ship in orbit)", true)
    return results
  end
  local planets = {}
  local okc, kids = pcall(env.children, sys)
  if okc and type(kids) == "table" then
    for i = 1, #kids do
      planets[#planets + 1] = kids[i]
      local okm, moons = pcall(env.children, kids[i])
      if okm and type(moons) == "table" then for k = 1, #moons do planets[#planets + 1] = moons[k] end end
    end
  end
  local cur_key = current and sb2_asl_probe_player.coordKey(current) or nil
  if current ~= nil then
    local found = false
    for i = 1, #planets do if sb2_asl_probe_player.coordKey(planets[i]) == cur_key then found = true end end
    if not found then table.insert(planets, 1, current) end
  end
  local n_params, n_lists, n_hits, n_other = 0, 0, 0, 0
  for i = 1, math.min(#planets, dc.max_planets) do
    local c = planets[i]
    local key = sb2_asl_probe_player.coordKey(c)
    local p = _params(env, c, dc.params_wait_seconds)
    local okn, name = pcall(env.planetName, c)
    name = okn and name or "?"
    if p == nil then
      _line(env, results, "INFO", string.format("planet %s (%s) current=%s params=none (gas giant, asteroid field or not delivered in %ss)",
        tostring(name), key, tostring(key == cur_key), tostring(dc.params_wait_seconds)))
    else
      n_params = n_params + 1
      local all, hits, layers = sb2_site_survey.candidates(p, sc.catalog, sc.catalog_prefixes)
      if layers > 0 then
        n_lists = n_lists + 1
        if key ~= cur_key then n_other = n_other + 1 end
      end
      n_hits = n_hits + #hits
      local hs = {}
      for k = 1, #hits do hs[#hs + 1] = hits[k].name .. "(" .. hits[k].kind .. ")" end
      local shown = {}
      for k = 1, math.min(#all, dc.max_listed) do shown[#shown + 1] = all[k] end
      _line(env, results, "INFO", string.format("planet %s (%s) current=%s type=%s layers_with_dungeons=%d dungeons=%d catalog=[%s] all=[%s]%s",
        tostring(name), key, tostring(key == cur_key), tostring(p.typeName), layers, #all, table.concat(hs, ","),
        table.concat(shown, ","), #all > #shown and ",..." or ""))
    end
  end
  local verdict = (n_lists > 0 and (n_other > 0 or cur_key == nil)) and "PASS" or "FAIL"
  _line(env, results, verdict, string.format("system %d:%d:%d planets=%d with_params=%d with_dungeon_lists=%d other_than_current=%d catalog_hits=%d (unvisited check: run it in orbit of a system you never landed in)",
    sys.location[1], sys.location[2], sys.location[3], #planets, n_params, n_lists, n_other, n_hits), true)
  local c = { PASS = 0, FAIL = 0, INFO = 0 }
  for i = 1, #results do c[results[i]] = (c[results[i]] or 0) + 1 end
  env.log(string.format("%s summary dungeons pass=%d fail=%d info=%d pending=0", sb2_asl_probe.TAG, c.PASS, c.FAIL, c.INFO),
    c.FAIL > 0 and "warn" or "info")
  return results
end

-- Internal: engine env klienta
local function _env()
  return {
    log = function(line, level)
      if level == "error" then sb.logError("%s", line) elseif level == "warn" then sb.logWarn("%s", line) else sb.logInfo("%s", line) end
    end,
    chat = function(line)
      if type(chat) == "table" and type(chat.addMessage) == "function" then pcall(chat.addMessage, line) end -- sb2-compat-ignore (OpenStarbound)
    end,
    radio = function(line)
      radio_n = radio_n + 1
      pcall(player.radioMessage, { messageId = "sb2_asl_probe_" .. radio_n, unique = false, text = line })
    end,
    worldId = function() local v = player.worldId(); return v end,
    currentSystem = function() local v = celestial.currentSystem(); return v end,
    children = function(c) local v = celestial.children(c); return v end,
    visitableParameters = function(c) local v = celestial.visitableParameters(c); return v end,
    planetName = function(c) local v = celestial.planetName(c); return v end,
  }
end

-- Engine callback
function init()
  arrival = nil
  message.setHandler(sb2_asl_probe.SAY_MESSAGE, function(_, _, args)
    if type(args) ~= "table" or type(args.line) ~= "string" then return false end
    local env = _env()
    env.chat(args.line)
    if args.radio then env.radio(args.line) end
    return true
  end)
  message.setHandler(sb2_asl_probe.MARKS_MESSAGE, function(_, _, args)
    if type(args) ~= "table" or type(args.points) ~= "table" then return false end
    marks = { points = args.points, left = tonumber(args.seconds) or 60 }
    return true
  end)
  message.setHandler(sb2_asl_probe.ARRIVAL_MESSAGE, function()
    if arrival == nil then return nil end
    return arrival
  end)
  message.setHandler(sb2_asl_probe.RUN_MESSAGE, function(_, _, args)
    if type(args) ~= "table" or args.probe ~= "dungeons" then return "aslprobe: unknown client probe" end
    if job ~= nil then return "aslprobe: a client probe is still running" end
    local okc, cfg = pcall(sb2_asl_probe.loadConfig, sb2_load("sb2_config").load)
    if not okc then
      sb.logError("%s", sb2_asl_probe.TAG .. " PC-P1 FAIL config: " .. tostring(cfg))
      return "aslprobe: config failed"
    end
    local env = _env()
    job = coroutine.create(function() sb2_asl_probe_player.runDungeons(env, cfg) end)
    return "aslprobe: dungeons started"
  end)
end

-- Engine callback
function update(dt)
  if arrival == nil then
    local okp, pos = pcall(entity.position)
    if okp and type(pos) == "table" then arrival = { world = player.worldId(), pos = pos } end
  end
  if job ~= nil then
    local ok, err = coroutine.resume(job, dt)
    if not ok then sb.logError("%s", sb2_asl_probe.TAG .. " PC-P1 FAIL probe error: " .. tostring(err)) end
    if not ok or coroutine.status(job) == "dead" then job = nil end
  end
  if marks ~= nil then
    marks.left = marks.left - (dt or 0)
    if marks.left <= 0 then marks = nil return end
    for i = 1, #marks.points do
      local p = marks.points[i]
      if type(p) == "table" and type(p[1]) == "number" then
        pcall(world.debugPoint, { p[1], p[2] }, (p[3] == "point" or p[3] == "heart") and "red" or "green")
        pcall(world.debugText, tostring(p[3] or ""), { p[1], p[2] + 1 }, "white")
      end
    end
  end
end

_G["sb2_asl_probe_player"] = sb2_asl_probe_player
return sb2_asl_probe_player
