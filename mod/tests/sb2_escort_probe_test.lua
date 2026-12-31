-- mod/tests/sb2_escort_probe_test.lua – sondy eskorty B (docs/convoy-escort-b.md 11.1, sb2_escort_probe):
-- parsovanie InstanceWorld id, ocakavany id priameho skoku, verdikt zon S4, uloha all/warp/arrival nad
-- falosnym enginom a smerovanie /sb2 escortprobe (sb2_diag, sb2_commands, sb2_world_diag).
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local probe = require("sb2_escort_probe")
local diag = require("sb2_diag")
local i18n = require("sb2_i18n")
local wdiag = require("sb2_world_diag")
local commands = require("sb2_commands")

i18n.reset()
i18n.load("en")
local T = i18n.t
local function has(text, needle) return type(text) == "string" and text:find(needle, 1, true) ~= nil end

-- 1) InstanceWorld id
local p = probe.parseInstanceWorldId("InstanceWorld:merchantastroship:0123456789ABCDEF0123456789abcdef:4")
t.check(p ~= nil and p.instance == "merchantastroship" and p.uuid == "0123456789abcdef0123456789abcdef" and p.level == 4, "parse full id")
p = probe.parseInstanceWorldId("InstanceWorld:outpost")
t.check(p ~= nil and p.instance == "outpost" and p.uuid == nil and p.level == nil, "parse bare id")
t.check(probe.parseInstanceWorldId("CelestialWorld:1:2:3:4") == nil and probe.parseInstanceWorldId(nil) == nil, "non-instance ids")
t.check(probe.sameInstance("InstanceWorld:a:ABCDEF:4", "instanceworld:a:abcdef:4.0"), "same instance: case of uuid, float level")
t.check(not probe.sameInstance("InstanceWorld:a:abcdef:4", "InstanceWorld:a:abcdef:3"), "different level = different instance")
t.check(not probe.sameInstance("InstanceWorld:a:abcdef:-", "InstanceWorld:a:abcdef:3"), "no level vs default level differ (design 4.2 caveat)")
t.check(probe.expectedWorldId("x", "ABC", 5) == "InstanceWorld:x:abc:5" and probe.expectedWorldId("x", "abc", nil) == "InstanceWorld:x:abc:-",
  "expected direct-jump id")

-- 2) S4 verdikt
local v = probe.zoneVerdict({ { 80, true }, { 0, false }, { 0, false } })
t.check(v == "PASS", "deck + vacuum = PASS")
t.check(probe.zoneVerdict({ { 0, false } }) == "INFO", "only vacuum in reach = INFO")
t.check(probe.zoneVerdict({}) == "FAIL", "no samples = FAIL")

-- 3) uloha nad falosnym enginom
local function promise(value, ok)
  return { finished = function() return true end, succeeded = function() return ok ~= false end,
    result = function() return value end, error = function() return ok == false and "err" or nil end }
end
local function fakeEnv(opts)
  opts = opts or {}
  local e = { lines = {}, props = {}, objects = {}, order = {}, stagehands = {}, warps = {}, deployed = false }
  local n = 0
  e.log = function(line) e.lines[#e.lines + 1] = line end
  e.chat = function() end
  e.T = T
  e.makeUuid = function() n = n + 1; return string.format("%032X", n) end
  e.currentSystem = function() if opts.no_system then return nil end return { location = { 1, 2, 3 }, planet = 0, satellite = 0 } end
  e.planetParameters = function() return { typeName = "yellowstar", spaceThreatLevel = opts.level or 4 } end
  e.radio = function(cfg) e.radio_cfg = cfg end
  e.spawnObject = function(_, uuid, params)
    if e.objects[uuid] == nil then e.order[#e.order + 1] = uuid end
    e.objects[uuid] = { pos = { 10 + #e.order, 20 }, params = params }
    return uuid
  end
  e.objectPosition = function(uuid) local o = e.objects[uuid]; return o and o.pos or nil end
  e.objectType = function(uuid) return e.objects[uuid] and probe.CONTACT_TYPE or nil end
  e.objectParameters = function(uuid) return e.objects[uuid] and e.objects[uuid].params or nil end
  e.objectWarpActionWorld = function(uuid)
    if e.objects[uuid] == nil then return nil end
    return "InstanceWorld:" .. probe.INSTANCE .. ":" .. uuid .. ":" .. tostring(opts.object_level or opts.level or 4)
  end
  e.systemObjects = function() return e.order end
  e.spawnStagehand = function(_, cfg) e.stagehands[#e.stagehands + 1] = cfg end
  e.findUnique = function() return promise({ 0, 0 }) end
  e.send = function(uid, msg)
    if msg == probe.PING_MESSAGE then
      return promise({ token = e.stagehands[1].probe_token, unique_id = uid, has_universe = true, has_send_own = true })
    end
    e.died = true
    return promise(true)
  end
  e.getProp = function(k) return e.props[k] end
  e.setProp = function(k, val) e.props[k] = val end
  e.warp = function(a, anim, dep) e.warps[#e.warps + 1] = { a, anim, dep } end
  e.canDeploy = function() return opts.mech == true end
  e.isDeployed = function() return e.deployed end
  e.worldId = function() return e.world_id end
  e.position = function() return { 100, 100 } end
  e.gravity = function(pos) return pos[1] < 100 and 0 or 80 end
  e.breathable = function(pos) return pos[1] >= 100 end
  return e
end
local function runJob(job)
  for _ = 1, 400 do if not job:tick(0.5) then break end end
  return job
end
local function verdict(job, id)
  for i = 1, #job.results do if job.results[i].id == id then return job.results[i].verdict end end
  return nil
end

local env = fakeEnv({ level = 4, mech = true })
local job = runJob(probe.newJob(env, "all"))
t.check(job.done, "all job finishes")
t.check(verdict(job, "S7") == "PASS" and verdict(job, "S6") == "PASS" and env.radio_cfg.text == T("escortprobe.radio"), "S7 + S6 pass")
t.check(verdict(job, "S1") == "PASS" and verdict(job, "S1dup") == "PASS" and verdict(job, "S1b") == "PASS", "S1, duplicate and S1b pass")
t.check(verdict(job, "S3") == "PASS" and verdict(job, "S5") == "PASS" and #env.stagehands == 2 and env.died, "S3/S5 pass, director told to die")
t.check(verdict(job, "S8") == "INFO", "S8 is a source answer")
local prop = env.props[probe.PROPERTY]
t.check(type(prop) == "table" and prop.version == 1 and has(prop.expected, ":4") and prop.arrival == nil, "contact stored for warp")
local summary = env.lines[#env.lines]
t.check(has(summary, "[SB2_ESCORT_PROBE] summary all pass=") and has(summary, "fail=0"), "summary line")

-- warp: mech -> deploy
job = runJob(probe.newJob(env, "warp"))
t.check(env.warps[1][1] == prop.expected and env.warps[1][2] == "deploy" and env.warps[1][3] == true, "warp deploys with a mech")
t.check(env.props[probe.PROPERTY].arrival.mode == "deploy", "arrival pending")
-- prilet: takeArrival raz
local pending = probe.takeArrival(env.getProp, env.setProp)
t.check(pending ~= nil and pending.mode == "deploy" and probe.takeArrival(env.getProp, env.setProp) == nil, "arrival taken once")
env.world_id, env.deployed = prop.expected, true
job = runJob(probe.newJob(env, "arrival", { pending = pending }))
t.check(verdict(job, "S1b-live") == "PASS" and verdict(job, "S2") == "PASS" and verdict(job, "S4") == "PASS", "arrival: same instance, mech, zones")
env.world_id = "InstanceWorld:" .. probe.INSTANCE .. ":ffff:3"
job = runJob(probe.newJob(env, "arrival", { pending = pending }))
t.check(verdict(job, "S1b-live") == "FAIL", "other instance = FAIL")

-- warp bez mechu a bez kontaktu
local env2 = fakeEnv({ mech = false })
job = runJob(probe.newJob(env2, "warp"))
t.check(verdict(job, "S2") == "SKIP" and #env2.warps == 0, "warp without contact skips")
env2.props[probe.PROPERTY] = { version = 1, expected = "InstanceWorld:x:abc:4" }
job = runJob(probe.newJob(env2, "warp", { mode = "deploy" }))
t.check(verdict(job, "S2") == "SKIP" and #env2.warps == 0, "deploy without mech skips")
job = runJob(probe.newJob(env2, "warp"))
t.check(env2.warps[1][2] == "beam" and env2.warps[1][3] == false, "no mech -> beam")

-- bez systemu (hyperpriestor)
local env3 = fakeEnv({ no_system = true })
job = runJob(probe.newJob(env3, "all"))
t.check(verdict(job, "S7") == "SKIP" and verdict(job, "S1") == "SKIP" and env3.order[1] == nil, "no system: nothing spawned")
-- level objektu iny ako systemu -> S1b FAIL
local env4 = fakeEnv({ level = 4, object_level = 3 })
job = runJob(probe.newJob(env4, "all"))
t.check(verdict(job, "S1b") == "FAIL", "object level differs -> S1b FAIL")
-- chyba v engine API nezhodi hru, zaloguje ERROR
local env5 = fakeEnv()
env5.radio = function() error("boom") end
env5.currentSystem = function() error("celestial gone") end
job = runJob(probe.newJob(env5, "all"))
t.check(job.done and verdict(job, "S6") == "FAIL" and verdict(job, "S7") == "SKIP", "engine errors are reported, not thrown")

-- 4) argumenty spravy
local s, m = probe.parseArgs({ action = "WARP", mode = "Beam" })
t.check(s == "warp" and m == "beam", "parseArgs normalises")
t.check(probe.parseArgs({}) == "all" and probe.parseArgs({ action = "nope" }) == nil, "parseArgs default and error")

-- 5) /sb2 escortprobe: parse, admin, smerovanie, svet najde hraca
local req = diag.parse({ "escortprobe" })
t.check(req.sub == "escortprobe" and req.action == "all" and diag.ADMIN.escortprobe and diag.ROUTE.escortprobe == "world", "parse default")
req = diag.parse({ "escortprobe", "warp", "beam" })
t.check(req.action == "warp" and req.mode == "beam", "parse warp beam")
local r1, e1 = diag.parse({ "escortprobe", "fly" })
local r2, e2 = diag.parse({ "escortprobe", "all", "beam" })
t.check(r1 == nil and e1 == "diag.escortprobe.usage" and r2 == nil and e2 == "diag.escortprobe.usage", "bad step / mode only with warp")
t.check(has(diag.help(T, true), "/sb2 escortprobe") and not has(diag.help(T, false), "escortprobe"), "help lists it for admins only")
do
  commands.reset()
  local sent = {}
  local cenv = {
    is_admin = function(cid) return cid == 1 end,
    uuid = function(cid) return "uuid-" .. cid end,
    client_world = function() return "ClientShipWorld:abc" end,
    send_universe = function() return "PROMISE_U" end,
    send_world = function(wid, name, payload) sent[#sent + 1] = { to = wid, name = name, payload = payload }; return "PROMISE_W" end,
  }
  t.check(has(commands.handle(cenv, 2, { "escortprobe" }), "Only an admin") and #sent == 0, "non-admin refused")
  t.check(commands.handle(cenv, 1, { "escortprobe", "warp", "deploy" }) == "PROMISE_W" and sent[1].payload.player == "uuid-1"
    and sent[1].payload.action == "warp" and sent[1].payload.mode == "deploy", "admin -> world message with player uuid")
  commands.reset()
end
local msgs = {}
local wenv = { escort = {
  players = function() return { 7, 9 } end,
  unique_id = function(id) return id == 9 and "uuid-1" or "other" end,
  send = function(id, name, payload) msgs[#msgs + 1] = { id = id, name = name, payload = payload } end,
} }
local reply = wdiag.handle(wenv, { sub = "escortprobe", action = "all", player = "uuid-1", lang = "en" })
t.check(has(reply, "[SB2_ESCORT_PROBE]") and msgs[1].id == 9 and msgs[1].name == probe.RUN_MESSAGE and msgs[1].payload.action == "all",
  "world diag forwards to the right player")
reply = wdiag.handle(wenv, { sub = "escortprobe", action = "all", player = "uuid-x", lang = "en" })
t.check(reply == T("diag.escortprobe.noPlayer") and #msgs == 1, "unknown player -> message, nothing sent")

-- 6) system object typ: kratka zivotnost, bez vlastneho threatLevel (level zo systemu, ako navrh 4.2)
do
  local f = io.open("mod/system_objects.config.patch", "r")
  local text = f and f:read("*a") or ""
  if f then f:close() end
  t.check(has(text, '"/sb2_probe_contact"') and has(text, '"lifeTime" : [300, 300]') and not has(text, "threatLevel")
    and has(text, '"InstanceWorld:' .. probe.INSTANCE .. '"'), "probe contact type: 300 s, no threatLevel, warp to the probe instance")
end

t.finish()
