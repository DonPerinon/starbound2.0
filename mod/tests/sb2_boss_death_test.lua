-- mod/tests/sb2_boss_death_test.lua – zaznam smrti bossov: register, world forwarder (filter, encounter, retry,
-- vanilla bez API) a universe handler sb2.universe.bossDeath (dedupe, sub, system). docs/bosses.md 12.
package.path = "./mod/scripts/?.lua;./mod_history/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local registry = require("sb2_boss_registry")
local death = require("sb2_boss_death")
local storage = require("sb2_storage")
local proto = require("sb2_host_protocol")
local ed = require("sb2_economy_day")
local elog = require("sb2_event_log")
local emit = require("sb2_event_emit")
local host_mod = require("sb2_universe_host")
local config = require("sb2_config")

local logs = {}
local function log(m, level) logs[#logs + 1] = (level or "info") .. ": " .. m end
local function count(needle)
  local n = 0
  for _, l in ipairs(logs) do if l:find(needle, 1, true) then n = n + 1 end end
  return n
end

-- 1) register: obsah, validacia, i18n
local idx = registry.load()
t.check(idx.count == 37 and idx.by_category.summoned == 3 and idx.by_category.fu == 22, "registry loads: " .. idx.count .. " bosses")
t.check(registry.lookup(idx, "dragonboss", "monster").id == "bonedragon", "lookup by type + kind")
t.check(registry.lookup(idx, "dragonboss").src == "summon", "lookup without kind; category summoned has src summon")
t.check(registry.lookup(idx, "dragonboss", "npc") == nil and registry.lookup(idx, "nurufight", "monster") == nil,
  "kind mismatch is not a boss")
t.check(registry.lookup(idx, "penguintrooper", "monster") == nil and registry.lookup(idx, nil) == nil
  and registry.lookup(idx, 5) == nil, "minions, nil and non-strings are not bosses")
for _, lang in ipairs({ "en", "sk", "cs" }) do
  local strings = config.load("/configs/lang/" .. lang .. ".config").strings
  local bad = {}
  for _, e in pairs(idx.by_type) do
    if strings[e.name_key] == nil then bad[#bad + 1] = e.name_key end
  end
  for _, src in pairs(idx.categories) do
    if strings["boss.src." .. src] == nil then bad[#bad + 1] = "boss.src." .. src end
  end
  if strings["// boss deaths"] == nil then bad[#bad + 1] = "// boss deaths" end
  t.check(#bad == 0, lang .. " pack has every boss name and src label: " .. table.concat(bad, ", "))
end
-- summon bossovia z sb2_bosses.config su v registri pod rovnakym id (event param boss = kluc configu)
local bcfg = config.load("/configs/sb2_bosses.config")
for id, def in pairs(bcfg.bosses) do
  local e = registry.lookup(idx, def.monster_type, "monster")
  t.check(e ~= nil and e.id == id and e.category == "summoned", "summon boss " .. id .. " is in the registry as summoned")
end
-- prefix unique id encounteru = to co pouziva sb2_boss_summon
local fh = io.open("mod/scripts/sb2_boss_summon.lua", "rb")
local src = fh and fh:read("*a") or ""
if fh then fh:close() end
t.check(src:find('entity_unique_id = "sb2_boss_" .. seq', 1, true) ~= nil, "encounter entity unique id still starts with sb2_boss_")
t.check(registry.isEncounterEntity(idx, "sb2_boss_12") and not registry.isEncounterEntity(idx, "other_12")
  and not registry.isEncounterEntity(idx, nil), "encounter prefix detection")

local function cfgWith(mutate)
  local c = config.load(registry.CONFIG_PATH)
  local copy = { schema_version = c.schema_version, categories = c.categories, encounter_unique_id_prefixes = c.encounter_unique_id_prefixes,
    bosses = { { type = "a", kind = "monster", id = "a", name_key = "boss.name.a", category = "fu" } } }
  mutate(copy)
  return copy
end
t.check(pcall(registry.build, cfgWith(function() end)), "minimal valid config builds")
t.expectError(function() registry.build(cfgWith(function(c) c.schema_version = 2 end)) end, "schema_version", "bad schema_version names the field")
t.expectError(function() registry.build(cfgWith(function(c) c.bosses[1].kind = "boss" end)) end, "bosses[1] (a).kind", "bad kind names the field")
t.expectError(function() registry.build(cfgWith(function(c) c.bosses[1].category = "nope" end)) end, ".category", "unknown category")
t.expectError(function() registry.build(cfgWith(function(c) c.bosses[1].name_key = "x" end)) end, ".name_key", "name_key must match id")
t.expectError(function() registry.build(cfgWith(function(c) c.bosses[2] = c.bosses[1] end)) end, "listed twice", "duplicate type")
t.expectError(function() registry.build(cfgWith(function(c) c.bosses[1].id = "A b" end)) end, ".id", "bad id")
t.expectError(function() registry.build(cfgWith(function(c) c.bosses = {} end)) end, "bosses", "empty list")
t.expectError(function() registry.build(cfgWith(function(c) c.encounter_unique_id_prefixes = { "" } end)) end,
  "encounter_unique_id_prefixes[1]", "empty prefix")
t.check(registry.worldSystem("CelestialWorld:-12:30:4:7:2")[1] == -12 and registry.worldSystem("CelestialWorld:1:2:3:4")[3] == 3,
  "system from a celestial world id")
t.check(registry.worldSystem("ClientShipWorld:abc") == nil and registry.worldSystem(nil) == nil, "no system for ships/instances")

-- 2) world forwarder
local sent, promises = {}, {}
local function newPromise() return { done = false, ok = false, reply = nil,
  finished = function(self) return self.done end, succeeded = function(self) return self.ok end,
  result = function(self) return self.reply end, error = function(self) return "boom" end } end
local function newFwd(overrides)
  local o = { index = idx, message = proto.UMSG.bossDeath, log = log, retry_seconds = 10, max_attempts = 3,
    send = function(name, payload) local p = newPromise(); sent[#sent + 1] = { name = name, payload = payload }; promises[#promises + 1] = p; return p end,
    time = function() return 1234.7 end, threat = function() return 5.4 end,
    players = function() return { { id = 1, name = "Rasto" }, { id = 2, name = "Miro" }, { id = 3, name = "Eva" }, { id = 4, name = "Jan" }, { id = 5, name = "Ota" } } end,
    nameOf = function(id) return ({ [2] = "Miro" })[id] end }
  for k, v in pairs(overrides or {}) do o[k] = v end
  return death.newForwarder(o)
end
local f = newFwd()
t.check(f:onDeath({ entityType = "monster", typeName = "snaunt", worldId = "CelestialWorld:1:2:3:4" }) == false and #sent == 0,
  "non-boss death sends nothing")
t.check(f:onDeath("garbage") == false and f:onDeath({}) == false and #sent == 0, "malformed events are ignored")
t.check(f:onDeath({ entityType = "monster", typeName = "sb2_boss_x" }) == false, "unknown type")
local ev = { entityId = 77, entityType = "monster", typeName = "apeboss", uniqueId = "ape-uid", position = { 10, 20 },
  worldId = "CelestialWorld:-5:6:7:3:1", killerId = 2, killerType = "player", killerUniqueId = "uuid-miro", damageSourceKind = "default" }
t.check(f:onDeath(ev) == true and #sent == 1, "boss death is forwarded")
local p = sent[1].payload
t.check(sent[1].name == "sb2.universe.bossDeath" and p.v == 1 and p.type_name == "apeboss" and p.category == "mission"
  and p.world_id == ev.worldId and p.entity_id == 77 and p.unique_id == "ape-uid" and p.killer_uuid == "uuid-miro"
  and p.killer_type == "player" and p.position[1] == 10 and p.at == 1234 and p.level == 5, "payload fields")
t.check(p.system[1] == -5 and p.system[2] == 6 and p.system[3] == 7, "payload carries the system of the world")
t.check(#p.players == 4 and p.players[1] == "Miro" and p.players[2] == "Rasto" and p.player_count == 5,
  "killer first, at most 4 names, count of players on the world")
t.check(death.check(p) == true, "payload passes the universe-side check")
t.check(f:onDeath({ entityType = "monster", typeName = "apeboss", uniqueId = "sb2_boss_3", worldId = "w" }) == false
  and f:stats().skipped_encounter == 1 and #sent == 1, "boss spawned by our summon encounter is skipped (it reports itself)")
t.check(f:onDeath({ entityType = "npc", typeName = "apeboss", worldId = "w" }) == false, "npc with a monster boss name is not a boss")
logs = {}
t.check(f:onDeath({ entityType = "monster", typeName = "apeboss" }) == false and count("without a world id") == 1, "no world id: loud error")
-- vanilla / stary engine: ziadne API
local fv = newFwd({ send = function() return nil end, players = function() error("no world api") end,
  nameOf = function() error("no api") end, threat = function() error("no api") end, time = function() return nil end })
logs = {}
t.check(fv:onDeath(ev) == true and fv:onDeath(ev) == true, "missing send API never throws")
t.check(count("sendOwnUniverseMessage is not available") == 1 and fv:stats().pending == 0, "one warning, nothing queued")
local fe = newFwd({ send = function() error("engine said no") end })
logs = {}
t.check(fe:onDeath(ev) == false and count("engine said no") == 1, "send error is logged, not thrown")
-- retry a vzdanie
sent, promises = {}, {}
local fr = newFwd()
fr:onDeath(ev)
t.check(fr:stats().pending == 1, "reply is awaited")
promises[1].done, promises[1].ok, promises[1].reply = true, true, { ok = false, error = "event.error.unavailable" }
fr:update(1)
t.check(#sent == 1 and fr:stats().pending == 1, "failed reply is retried only after the delay")
fr:update(10)
t.check(#sent == 2 and sent[2].payload.unique_id == "ape-uid", "retry resends the same payload")
promises[2].done, promises[2].ok, promises[2].reply = true, true, { ok = true, accepted = true }
fr:update(0)
t.check(fr:stats().pending == 0, "accepted reply clears the queue")
fr:onDeath(ev)
logs = {}
for i = 1, 8 do
  local pr = promises[#promises]
  pr.done, pr.ok = true, false
  fr:update(11)
end
t.check(fr:stats().pending == 0 and count("dropped after 3 attempts") == 1, "dropped loudly after max attempts")
local fq = newFwd()
logs = {}
for i = 1, death.MAX_PENDING + 2 do fq:onDeath(ev) end
t.check(fq:stats().pending == death.MAX_PENDING and count("pending queue full") == 2, "pending queue is bounded")

-- 3) universe strana
local function deepCopy(v)
  if type(v) ~= "table" then return v end
  local o = {}
  for k, x in pairs(v) do o[k] = deepCopy(x) end
  return o
end
local function newApi() local files = {}
  local api = { files = files }
  api.get = function(k) return deepCopy(files[k]) end
  api.set = function(k, v) files[k] = deepCopy(v) end
  api.keys = function() local o = {}; for k in pairs(files) do o[#o + 1] = k end; return o end
  api.flush = function() end
  return api end
local main_api, hist_api = newApi(), newApi()
local cfg = proto.loadConfig()
local ctx = ed.buildContext({ log = log })
local function newHost()
  local inner = storage.newModStorageBackend({ api = main_api, marker = false, log = log })
  local ecfg = elog.loadConfig()
  return host_mod.new({ inner = inner, backend = storage.newUniverseBackend(inner), ctx = ctx, cfg = cfg, log = log,
    make_seed = function() return "seed1" end, make_uid = function() return "uid00001" end, clock = function() return 2000000 end,
    make_events = function(uid)
      local backend = storage.newModStorageBackend({ api = hist_api, marker = false, log = log })
      local l = elog.new({ backend = backend, types = elog.loadTypes(), cfg = ecfg, limits = ecfg.own, mode = "own", log = log })
      l:open(uid)
      return emit.new({ log = l, cfg = ecfg, factions = ctx.factions, tfcfg = ctx.tfcfg, food_category = "food" })
    end })
end
local h = newHost()
h:init()
local M = proto.UMSG
local function kills() return h:handleMessage(M.eventLog, { prefix = "boss." }) end
t.check(M.bossDeath == "sb2.universe.bossDeath", "UMSG.bossDeath name")
local r = h:handleMessage(M.bossDeath, p)
t.check(r.ok == true and r.accepted == true and r.n ~= nil, "boss death is logged")
local rec = kills().records[1]
t.check(rec.t == "boss.defeated" and rec.s == 2 and rec.p.boss == "bigape" and rec.p.context == "mission" and rec.p.players == 5
  and rec.p.level == 5 and rec.p.system == "system_-5_6_7", "record: boss id, src, level, players, system")
t.check(#rec.sub == 4 and rec.sub[1] == "sys:system_-5_6_7" and rec.sub[2] == "pl:Miro" and rec.sub[3] == "pl:Rasto"
  and rec.sub[4] == "pl:Eva", "subjects: system + killer + players, max 4")
local dup = h:handleMessage(M.bossDeath, deepCopy(p))
t.check(dup.ok == true and dup.duplicate == true and #kills().records == 1, "same entity unique id is recorded once (co-op, retry)")
local noid = deepCopy(p)
noid.unique_id, noid.entity_id, noid.at = nil, 9, 100
t.check(h:handleMessage(M.bossDeath, noid).accepted == true and h:handleMessage(M.bossDeath, deepCopy(noid)).duplicate == true,
  "no unique id: world + entity id + time is the key")
noid.at = 5000
t.check(h:handleMessage(M.bossDeath, noid).duplicate ~= true and #kills().records == 3, "same entity id much later is a new kill")
local summoned = deepCopy(p)
summoned.unique_id, summoned.type_name = "u-dragon", "dragonboss"
h:handleMessage(M.bossDeath, summoned)
t.check(kills().records[1].p.context == "summon" and kills().records[1].p.boss == "bonedragon", "src of a summoned boss is summon")
local nosys = deepCopy(p)
nosys.unique_id, nosys.system, nosys.players, nosys.player_count, nosys.world_id = "u-ship", nil, nil, nil, "ClientShipWorld:x"
h:handleMessage(M.bossDeath, nosys)
local last = kills().records[1]
t.check(last.p.system == "?" and last.p.players == 0 and #(last.sub or {}) == 0, "no system, no players")
logs = {}
local bad = deepCopy(p)
bad.type_name, bad.unique_id = "snaunt", "u-bad"
t.check(h:handleMessage(M.bossDeath, bad).error == "event.error.bad_request" and count("not in the boss registry") == 1,
  "type outside the registry is refused")
t.check(h:handleMessage(M.bossDeath, "x").error == "event.error.bad_request" and h:handleMessage(M.bossDeath, { v = 2 }).ok == false,
  "malformed payloads are refused")
-- dedupe prezije restart
h:uninit()
local h2 = newHost()
h2:init()
t.check(h2:handleMessage(M.bossDeath, deepCopy(p)).duplicate == true, "dedupe survives a restart")
-- review 2: smrt encounter entity sa povie encounteru (nepreposiela sa universe hostu)
do
  local bd = require("sb2_boss_death")
  local reg = require("sb2_boss_registry")
  local told, sent_n = {}, 0
  local f = bd.newForwarder({ index = reg.load(), message = "m", log = function() end,
    send = function() sent_n = sent_n + 1 end, notifyEncounter = function(ev) told[#told + 1] = ev.uniqueId end })
  local ok = f:onDeath({ typeName = "dragonboss", entityType = "monster", uniqueId = "sb2_boss_4", worldId = "w" })
  t.check(ok == false and sent_n == 0 and told[1] == "sb2_boss_4", "encounter death: stagehand notified, not logged twice")
end

t.finish()
