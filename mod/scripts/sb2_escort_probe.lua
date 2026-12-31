-- mod/scripts/sb2_escort_probe.lua
-- Sondy S1-S8 navrhu docs/convoy-escort-b.md 11.1 (eskorta B, "Pripojit sa"): co sa neda rozhodnut citanim
-- zdrojov enginu, overi v hre admin prikaz `/sb2 escortprobe [all|warp|home] [deploy|beam]`. Prikaz ide
-- cez sb2_world_diag spravou hracovi (sb2_escort_probe_player), ktory spusti ulohu (coroutine) nad env.
-- Kazdy vysledok je jeden riadok logu "[SB2_ESCORT_PROBE] <sonda> PASS|FAIL|SKIP|INFO <detail>" (diagnostika,
-- surova anglictina) a rovnaky riadok do chatu, ak engine ma chat API. Vysledky zo zdrojov su v docs 11.3.
-- Bezpecnost: docasny objekt systemu `sb2_probe_contact` zije 300 s (lifeTime v type), stagehand
-- `sb2_escort_probe_director` sa po 60 s sam odstrani, instancia `merchantastroship:<uuid>` je docasna
-- (tempWorldDeleteTime 10 min); vlastnost hraca `sb2_escort_probe` sa zmaze po vyhodnoteni priletu.
-- Used by: sb2_escort_probe_player, sb2_escort_probe_director (konstanty), testy
-- Performance: iba po prikaze admina; bez ulohy update nic nerobi
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local sb2_escort_probe = {}

sb2_escort_probe.TAG = "[SB2_ESCORT_PROBE]"
sb2_escort_probe.CONTACT_TYPE = "sb2_probe_contact"          -- mod/system_objects.config.patch
sb2_escort_probe.INSTANCE = "merchantastroship"              -- warpAction typu (vanilla: gravitacia 0 + lod s gravitaciou 80)
sb2_escort_probe.DIRECTOR = "sb2_escort_probe_director"      -- mod/stagehands/sb2_escort_probe_director.stagehand
sb2_escort_probe.PROPERTY = "sb2_escort_probe"               -- vlastnost hraca: posledny kontakt a cakajuci prilet
sb2_escort_probe.RUN_MESSAGE = "sb2.escortprobe.run"         -- world diag -> hrac
sb2_escort_probe.PING_MESSAGE = "sb2.escortprobe.ping"       -- hrac -> director
sb2_escort_probe.DIE_MESSAGE = "sb2.escortprobe.die"
sb2_escort_probe.STEPS = { all = true, warp = true, home = true }
sb2_escort_probe.MODES = { deploy = true, beam = true }
sb2_escort_probe.WAIT_OBJECT = 10      -- s, kym sa objekt systemu objavi u klienta
sb2_escort_probe.WAIT_PARAMS = 5       -- s, kym klientska celestial DB vrati parametre systemu
sb2_escort_probe.WAIT_UNIQUE = 10      -- s, kym server najde stagehand podla unique id
sb2_escort_probe.ARRIVAL_DELAY = 3     -- s po init vo svete (vanilla deployment caka deployTicks)
sb2_escort_probe.GRID_RADIUS = 48      -- bloky okolo hraca pre vzorky gravitacie (S4)
sb2_escort_probe.GRID_STEP = 8

-- Public API (stable)
-- Rozparsuje InstanceWorld id ("InstanceWorld:<name>:<uuid|->:<level|->"). Vrati { instance, uuid?, level? } alebo nil.
function sb2_escort_probe.parseInstanceWorldId(s)
  if type(s) ~= "string" then return nil end
  local rest = s:match("^[Ii][Nn][Ss][Tt][Aa][Nn][Cc][Ee][Ww][Oo][Rr][Ll][Dd]:(.*)$")
  if rest == nil or rest == "" then return nil end
  local parts = {}
  for p in (rest .. ":"):gmatch("([^:]*):") do parts[#parts + 1] = p end
  if #parts == 0 or #parts > 3 or parts[1] == "" then return nil end
  local out = { instance = parts[1] }
  if parts[2] ~= nil and parts[2] ~= "" and parts[2] ~= "-" then out.uuid = string.lower(parts[2]) end
  if parts[3] ~= nil and parts[3] ~= "" and parts[3] ~= "-" then out.level = tonumber(parts[3]) end
  return out
end

-- Public API (stable)
-- Rovnaka instancia ako v engine (InstanceWorldId::operator== porovna instance, uuid a level ako float).
function sb2_escort_probe.sameInstance(a, b)
  local pa, pb = sb2_escort_probe.parseInstanceWorldId(a), sb2_escort_probe.parseInstanceWorldId(b)
  if pa == nil or pb == nil then return false end
  return pa.instance == pb.instance and pa.uuid == pb.uuid and pa.level == pb.level
end

-- Public API (stable)
-- Id instancie, ktore engine da objektu systemu bez vlastneho threatLevel (SystemWorld::objectWarpAction):
-- level = spaceThreatLevel systemu; bez neho "-" (nie default_level, inak by priamy skok viedol inde).
function sb2_escort_probe.expectedWorldId(instance, uuid, level)
  local lv = type(level) == "number" and tostring(level) or "-"
  return "InstanceWorld:" .. tostring(instance) .. ":" .. string.lower(tostring(uuid)) .. ":" .. lv
end

-- Public API (stable)
-- Verdikt S4 zo vzoriek gravitacie a dychatelnosti okolo hraca: lod (gravitacia > 0 a vzduch) aj vakuum (0)
-- v jednom svete. samples = { { g, b }, ... }. Vrati verdict, detail.
function sb2_escort_probe.zoneVerdict(samples)
  local gmin, gmax, air, vac = nil, nil, 0, 0
  for i = 1, #samples do
    local g, b = samples[i][1], samples[i][2]
    if type(g) == "number" then
      if gmin == nil or g < gmin then gmin = g end
      if gmax == nil or g > gmax then gmax = g end
    end
    if b == true then air = air + 1 elseif b == false then vac = vac + 1 end
  end
  local detail = string.format("samples=%d gravity_min=%s gravity_max=%s breathable=%d airless=%d", #samples,
    tostring(gmin), tostring(gmax), air, vac)
  if gmin == nil then return "FAIL", detail .. " (no gravity samples)" end
  if gmin == 0 and gmax > 0 and air > 0 and vac > 0 then return "PASS", detail end
  return "INFO", detail .. " (only one zone in reach: move between deck and open space and rerun warp)"
end

-- Internal: cakanie v coroutine (tick posiela dt)
local function _sleep(seconds)
  local t = 0
  while t < seconds do t = t + (coroutine.yield() or 0) end
end

-- Internal: pocka na promise (finished) najviac seconds; vrati promise alebo nil pri timeoute
local function _await(promise, seconds)
  local t = 0
  while promise ~= nil and not promise:finished() do
    if t >= seconds then return nil end
    t = t + (coroutine.yield() or 0)
  end
  return promise
end

-- Internal: zapis vysledku
local function _report(job, id, verdict, detail)
  local line = string.format("%s %s %s %s", sb2_escort_probe.TAG, id, verdict, tostring(detail or ""))
  job.results[#job.results + 1] = { id = id, verdict = verdict, detail = detail }
  job.env.log(line, verdict == "FAIL" and "warn" or "info")
  job.env.chat(line)
end

-- Internal: S7 system a level
local function _probeSystem(job)
  local env = job.env
  local ok, sys = pcall(env.currentSystem)
  if not ok or type(sys) ~= "table" or type(sys.location) ~= "table" then
    _report(job, "S7", "SKIP", "celestial.currentSystem() gave no system (in hyperspace?): " .. tostring(sys))
    return nil
  end
  local params, t = nil, 0
  while true do
    local pok, p = pcall(env.planetParameters, sys)
    if pok and type(p) == "table" then params = p break end
    if t >= sb2_escort_probe.WAIT_PARAMS then break end
    _sleep(0.5); t = t + 0.5
  end
  local loc = table.concat({ tostring(sys.location[1]), tostring(sys.location[2]), tostring(sys.location[3]) }, ",")
  if params == nil then
    _report(job, "S7", "FAIL", "system " .. loc .. ": planetParameters stayed nil for " .. sb2_escort_probe.WAIT_PARAMS .. " s")
    return { system = sys, level = nil }
  end
  local level = params.spaceThreatLevel
  local verdict = type(level) == "number" and "PASS" or "FAIL"
  _report(job, "S7", verdict, string.format("player script: system %s type=%s spaceThreatLevel=%s (ScriptPane has the same celestial table, StarScriptPane.cpp)",
    loc, tostring(params.typeName), tostring(level)))
  return { system = sys, level = type(level) == "number" and level or nil }
end

-- Internal: S6 radio
local function _probeRadio(job)
  local ok, err = pcall(job.env.radio, {
    messageId = "sb2_escortprobe_" .. job.env.makeUuid(), unique = false, text = job.env.T("escortprobe.radio"),
    senderName = "SB2", portraitImage = "/interface/chatbubbles/captain.png:<frame>" })
  if ok then _report(job, "S6", "PASS", "player.radioMessage accepted a translated text; check that the radio box showed it")
  else _report(job, "S6", "FAIL", "player.radioMessage error: " .. tostring(err)) end
end

-- Internal: S1, S1 duplicate, S1b (static)
local function _probeContact(job, sysinfo)
  local env = job.env
  if sysinfo == nil then
    _report(job, "S1", "SKIP", "no current system; run on your ship in a star system")
    return
  end
  local uuid = string.lower(env.makeUuid())
  if env.objectPosition(uuid) ~= nil then
    _report(job, "S1", "FAIL", "fresh uuid already exists: " .. uuid)
    return
  end
  local sok, ret = pcall(env.spawnObject, sb2_escort_probe.CONTACT_TYPE, uuid, { displayName = env.T("escortprobe.contact.name") })
  if not sok then
    _report(job, "S1", "FAIL", "celestial.systemSpawnObject error: " .. tostring(ret))
    return
  end
  local pos, t = nil, 0
  while t < sb2_escort_probe.WAIT_OBJECT do
    pos = env.objectPosition(uuid)
    if pos ~= nil then break end
    _sleep(0.5); t = t + 0.5
  end
  if pos == nil then
    _report(job, "S1", "FAIL", "object " .. uuid .. " did not appear in " .. sb2_escort_probe.WAIT_OBJECT .. " s (returned " .. tostring(ret) .. ")")
    return
  end
  local otype = env.objectType(uuid)
  local params = env.objectParameters(uuid) or {}
  local warp = env.objectWarpActionWorld(uuid)
  local ok1 = otype == sb2_escort_probe.CONTACT_TYPE and string.lower(tostring(ret)) == uuid and type(warp) == "string"
  _report(job, "S1", ok1 and "PASS" or "FAIL", string.format("uuid=%s returned=%s type=%s name=%s pos=%.0f,%.0f warp=%s (lifeTime 300 s, other players in the system get the same object: server broadcast, SystemWorldServer::addObject)",
    uuid, tostring(ret), tostring(otype), tostring(params.displayName), pos[1] or 0, pos[2] or 0, tostring(warp)))
  if not ok1 then return end

  -- dvojity spawn s rovnakym uuid (dvaja hraci naraz): zdroj hovori "nahradi" (novy cas a poloha), nie duplikat
  pcall(env.spawnObject, sb2_escort_probe.CONTACT_TYPE, uuid, { displayName = env.T("escortprobe.contact.name") })
  _sleep(3)
  local pos2 = env.objectPosition(uuid)
  local count = 0
  local list = env.systemObjects() or {}
  for i = 1, #list do if string.lower(tostring(list[i])) == uuid then count = count + 1 end end
  local moved = pos2 ~= nil and (math.abs(pos2[1] - pos[1]) > 0.5 or math.abs(pos2[2] - pos[2]) > 0.5)
  _report(job, "S1dup", count == 1 and "PASS" or "FAIL", string.format("second spawn with the same uuid: copies=%d %s (source: replaced, lifetime restarts)",
    count, moved and "object moved" or "object kept its position"))

  local expected = sb2_escort_probe.expectedWorldId(sb2_escort_probe.INSTANCE, uuid, sysinfo.level)
  local same = sb2_escort_probe.sameInstance(warp, expected)
  _report(job, "S1b", same and "PASS" or "FAIL", "object warp " .. tostring(warp) .. (same and " == " or " ~= ") .. "direct-jump id " .. expected)
  env.setProp(sb2_escort_probe.PROPERTY, { version = 1, uuid = uuid, world = warp, expected = expected, level = sysinfo.level })
end

-- Internal: S3 + S5 (stagehand s konfiguraciou a tryUniqueId, universe v jeho kontexte)
local function _probeDirector(job)
  local env = job.env
  local short = string.sub(env.makeUuid(), 1, 12)
  local uid = "sb2_escortprobe_" .. short
  local tok_a, tok_b = "A" .. short, "B" .. short
  local ok, err = pcall(env.spawnStagehand, sb2_escort_probe.DIRECTOR, { tryUniqueId = uid, probe_token = tok_a })
  if not ok then
    _report(job, "S3", "FAIL", "world.spawnStagehand error: " .. tostring(err))
    return
  end
  _sleep(2)
  pcall(env.spawnStagehand, sb2_escort_probe.DIRECTOR, { tryUniqueId = uid, probe_token = tok_b })
  _sleep(1)
  local found, t = false, 0
  while t < sb2_escort_probe.WAIT_UNIQUE do
    local p = _await(env.findUnique(uid), 3)
    if p ~= nil and p:succeeded() and p:result() ~= nil then found = true break end
    _sleep(1); t = t + 1
  end
  if not found then
    _report(job, "S3", "FAIL", "client-spawned stagehand never registered unique id " .. uid)
    return
  end
  local p = _await(env.send(uid, sb2_escort_probe.PING_MESSAGE), 5)
  local r = p ~= nil and p:succeeded() and p:result() or nil
  if type(r) ~= "table" then
    _report(job, "S3", "FAIL", "ping to " .. uid .. " failed: " .. tostring(p and p:error()))
    return
  end
  _report(job, "S3", r.token == tok_a and "PASS" or "FAIL", string.format("unique=%s token=%s (first spawn %s keeps the id, second exits) world=%s master=server",
    tostring(r.unique_id), tostring(r.token), tok_a, tostring(r.world_id)))
  _report(job, "S5", r.has_send_own and "PASS" or "FAIL", "stagehand context: universe=" .. tostring(r.has_universe)
    .. " universe.sendOwnUniverseMessage=" .. tostring(r.has_send_own))
  env.send(uid, sb2_escort_probe.DIE_MESSAGE)
end

-- Internal: S2 + S1b live + S4 po prilete
local function _probeArrival(job, pending)
  local env = job.env
  _sleep(sb2_escort_probe.ARRIVAL_DELAY)
  local here = env.worldId()
  local same = sb2_escort_probe.sameInstance(here, pending.expected)
  _report(job, "S1b-live", same and "PASS" or "FAIL", "arrived in " .. tostring(here) .. (same and " == " or " ~= ") .. tostring(pending.expected)
    .. " (object warp was " .. tostring(pending.world) .. ")")
  if pending.mode == "deploy" then
    local dep = env.isDeployed()
    _report(job, "S2", dep and "PASS" or "FAIL", "player.warp(id, \"deploy\", true) from a script: isDeployed=" .. tostring(dep))
  else
    _report(job, "S2", "SKIP", "warp used beam (no mech or 'beam' asked); rerun with a mech: /sb2 escortprobe warp deploy")
  end
  local pos = env.position()
  local samples = {}
  if type(pos) == "table" then
    local r, s = sb2_escort_probe.GRID_RADIUS, sb2_escort_probe.GRID_STEP
    for dx = -r, r, s do
      for dy = -r, r, s do
        local q = { pos[1] + dx, pos[2] + dy }
        local gok, g = pcall(env.gravity, q)
        local bok, b = pcall(env.breathable, q)
        local sg, sb_ = nil, nil
        if gok then sg = g end
        if bok then sb_ = b end -- `bok and b or nil` by stratilo false (vakuum)
        samples[#samples + 1] = { sg, sb_ }
      end
    end
    local hg, hb = env.gravity(pos), env.breathable(pos)
    _report(job, "S4here", "INFO", string.format("at player %.0f,%.0f gravity=%s breathable=%s", pos[1], pos[2], tostring(hg), tostring(hb)))
  end
  local verdict, detail = sb2_escort_probe.zoneVerdict(samples)
  _report(job, "S4", verdict, detail .. " (NPC/monster behaviour: vanilla pirateship precedent, check by eye)")
end

-- Public API (stable)
-- Pri init hraca vo svete: ak caka vyhodnotenie priletu, vrati pending { expected, world, mode } a hned ho
-- zo stavu zmaze (vyhodnotenie bezi najviac raz, aj ked uloha spadne). Inak nil.
function sb2_escort_probe.takeArrival(getProp, setProp)
  local prop = getProp(sb2_escort_probe.PROPERTY)
  if type(prop) ~= "table" or type(prop.arrival) ~= "table" then return nil end
  local pending = { expected = prop.expected, world = prop.world, mode = prop.arrival.mode }
  prop.arrival = nil
  setProp(sb2_escort_probe.PROPERTY, prop)
  return pending
end

-- Internal: telo ulohy
local function _run(job)
  local env = job.env
  if job.step == "all" then
    env.log(sb2_escort_probe.TAG .. " start all (S7, S6, S1, S1dup, S1b, S3, S5); S8 answered from source, see docs/convoy-escort-b.md 11.3", "info")
    local sysinfo = _probeSystem(job)
    _probeRadio(job)
    _probeContact(job, sysinfo)
    _probeDirector(job)
    _report(job, "S8", "INFO", "from source: unknown system object type does not crash; the whole system file is renamed *.fail and the system re-created (see docs 11.3)")
    local prop = env.getProp(sb2_escort_probe.PROPERTY)
    if type(prop) == "table" and prop.expected ~= nil then
      env.chat(sb2_escort_probe.TAG .. " next: /sb2 escortprobe warp [deploy|beam] (lands in " .. prop.expected .. ")")
    end
  elseif job.step == "warp" then
    local prop = env.getProp(sb2_escort_probe.PROPERTY)
    if type(prop) ~= "table" or type(prop.expected) ~= "string" then
      _report(job, "S2", "SKIP", "no probe contact yet: run /sb2 escortprobe first (on your ship in a star system)")
      return
    end
    local mode = job.mode
    if mode == nil then mode = env.canDeploy() and "deploy" or "beam" end
    if mode == "deploy" and not env.canDeploy() then
      _report(job, "S2", "SKIP", "player.canDeploy() is false (no mech); use /sb2 escortprobe warp beam")
      return
    end
    prop.arrival = { mode = mode }
    env.setProp(sb2_escort_probe.PROPERTY, prop)
    env.log(sb2_escort_probe.TAG .. " warp " .. mode .. " -> " .. prop.expected, "info")
    env.warp(prop.expected, mode == "deploy" and "deploy" or "beam", mode == "deploy")
    return
  elseif job.step == "home" then
    env.log(sb2_escort_probe.TAG .. " home -> OwnShip", "info")
    env.warp("OwnShip", "beam", false)
    return
  elseif job.step == "arrival" then
    _probeArrival(job, job.pending)
  end
  local n = { PASS = 0, FAIL = 0, SKIP = 0, INFO = 0 }
  for i = 1, #job.results do n[job.results[i].verdict] = (n[job.results[i].verdict] or 0) + 1 end
  local line = string.format("%s summary %s pass=%d fail=%d skip=%d info=%d", sb2_escort_probe.TAG, job.step, n.PASS, n.FAIL, n.SKIP, n.INFO)
  env.log(line, n.FAIL > 0 and "warn" or "info")
  env.chat(line)
end

-- Public API (stable)
-- Nova uloha. step = all|warp|home|arrival; opts = { mode = deploy|beam|nil, pending = {..} pri arrival }.
-- env: log(line, level), chat(line), T(key), makeUuid(), currentSystem(), planetParameters(sys), radio(cfg),
-- spawnObject(type, uuid, params), objectPosition/objectType/objectParameters/objectWarpActionWorld(uuid),
-- systemObjects(), spawnStagehand(type, cfg), findUnique(uid) -> promise, send(uid, msg) -> promise,
-- getProp(k), setProp(k, v), warp(action, anim, deploy), canDeploy(), isDeployed(), worldId(), position(),
-- gravity(pos), breathable(pos). Vrati job s metodou tick(dt) -> true, kym bezi.
function sb2_escort_probe.newJob(env, step, opts)
  opts = opts or {}
  local job = { env = env, step = step, mode = opts.mode, pending = opts.pending, results = {}, done = false }
  job.co = coroutine.create(function() _run(job) end)
  function job.tick(self, dt)
    if self.done then return false end
    local ok, err = coroutine.resume(self.co, dt or 0)
    if not ok then
      self.done = true
      self.env.log(sb2_escort_probe.TAG .. " " .. tostring(self.step) .. " ERROR " .. tostring(err), "error")
      self.env.chat(sb2_escort_probe.TAG .. " " .. tostring(self.step) .. " ERROR " .. tostring(err))
      return false
    end
    if coroutine.status(self.co) == "dead" then self.done = true end
    return not self.done
  end
  return job
end

-- Public API (stable)
-- Argumenty spravy RUN_MESSAGE -> step, mode alebo nil, chyba.
function sb2_escort_probe.parseArgs(args)
  args = type(args) == "table" and args or {}
  local step = type(args.action) == "string" and string.lower(args.action) or "all"
  if not sb2_escort_probe.STEPS[step] then return nil, nil, "bad step " .. tostring(args.action) end
  local mode = type(args.mode) == "string" and string.lower(args.mode) or nil
  if mode ~= nil and not sb2_escort_probe.MODES[mode] then return nil, nil, "bad mode " .. tostring(args.mode) end
  return step, mode
end

_G["sb2_escort_probe"] = sb2_escort_probe
return sb2_escort_probe
