-- mod/tests/sb2_boss_glue_test.lua – engine glue bossov so stubmi enginu: oltar (object), encounter stagehand a
-- world death hook. Pokryva: smash(true), potvrdenie tym istym hracom, telo bossa v terene, cooldown sveta,
-- unique id bossa, porazka cez death hook (nie "fled") a despawn pri uteku, ktory porazkou nie je.
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local util = require("sb2_util")
require("sb2_config")
local bcfg = require("sb2_boss_config")
local logic = require("sb2_boss_logic")

local cfg = bcfg.load()
package.loaded["sb2_fu_check"] = { assertPresent = function() end }
_G["sb2_fu_check"] = nil

local saved = {}
for _, k in ipairs({ "sb", "root", "world", "object", "config", "storage", "message", "stagehand", "init", "update",
  "onInteraction", "jarray" }) do saved[k] = _G[k] end

local props, sent, spawned, smashed, calls, handlers, items
local now_world, terrain_top, poly_ms
local players = { 1, 2 }

local function reset()
  props, sent, spawned, smashed, calls, handlers, items = {}, {}, {}, {}, {}, {}, {}
  now_world, terrain_top = 100, nil
  poly_ms = { standingPoly = { { -13, -13.5 }, { -13, 7 }, { 13, 7 }, { 13, -13.5 } } }
end

_G.sb = { logInfo = function() end, logWarn = function() end, logError = function() end,
  makeUuid = function() return "u" end, jsonQuery = function() return 500 end }
_G.root = {
  monsterParameters = function() return { statusSettings = { stats = { maxHealth = { baseValue = 500 } } } } end,
  monsterMovementSettings = function() return poly_ms end,
}
_G.world = {
  id = function() return "w1" end,
  getProperty = function(k) return props[k] and util.deepCopy(props[k]) end,
  setProperty = function(k, v) props[k] = v and util.deepCopy(v) end,
  time = function() return now_world end,
  threatLevel = function() return 5 end,
  terrestrial = function() return true end,
  underground = function() return false end,
  rectTileCollision = function() return false end,
  -- teren: vsetko pod terrain_top je plne; telo bossa koliduje, ak jeho spodok zasahuje do terenu
  polyCollision = function(poly, pos)
    if terrain_top == nil then return false end
    local low = math.huge
    for _, p in ipairs(poly) do low = math.min(low, p[2] + pos[2]) end
    return low < terrain_top
  end,
  objectQuery = function() return {} end,
  entityQuery = function() return players end,
  entityName = function(id) return "P" .. id end,
  entityExists = function(id) return id ~= "boss_gone" end,
  entityPosition = function() return { 10, 40 } end,
  entityHealth = function() return { 400, 500 } end,
  loadUniqueEntity = function() return 900 end,
  spawnStagehand = function(_, type_, params) spawned[#spawned + 1] = { type = type_, params = params }; return 500 end,
  spawnMonster = function(type_, pos, params) spawned[#spawned + 1] = { type = type_, pos = pos, params = params }; return 700 end,
  spawnProjectile = function() end,
  spawnTreasure = function() items[#items + 1] = "treasure" end,
  spawnItem = function(item) items[#items + 1] = item end,
  callScriptedEntity = function(id, fn, a) calls[#calls + 1] = { id = id, fn = fn, arg = a } end,
  sendEntityMessage = function(pid, msg, payload)
    sent[#sent + 1] = { to = pid, msg = msg, payload = payload }
    if msg == cfg.messages.language then
      return { finished = function() return true end, succeeded = function() return true end, result = function() return "en" end }
    end
  end,
}
_G.object = {
  setInteractive = function() end,
  position = function() return { 0, 0 } end,
  toAbsolutePosition = function(o) return { o[1], o[2] } end,
  smash = function(arg) smashed[#smashed + 1] = tostring(arg) end,
}
_G.jarray = function() return {} end

local function radioCount(to)
  local n = 0
  for _, m in ipairs(sent) do if m.msg == cfg.messages.radio and m.to == to then n = n + 1 end end
  return n
end
local function lastRadio(to)
  local text = nil
  for _, m in ipairs(sent) do if m.msg == cfg.messages.radio and m.to == to then text = m.payload.text end end
  return text
end

-- Kazdy objekt/stagehand ma vlastny kontext: cerstvo nacitany skript
local function loadScript(name)
  package.loaded[name] = nil
  _G[name] = nil
  require(name)
  return { init = _G.init, update = _G.update, onInteraction = _G.onInteraction }
end

local function newSummon(boss)
  _G.config = { getParameter = function() return boss end }
  local s = loadScript("sb2_boss_summon")
  s.init()
  return s
end
local function use(s, pid)
  s.onInteraction({ sourceId = pid })
  s.update(0.1)
end

-- 1) potvrdenie: iba ten isty hrac, smash(true) (oltar sa nevrati ako predmet)
reset()
local s = newSummon("bonedragon")
use(s, 1)
t.check(#smashed == 0 and radioCount(1) >= 1, "first interaction only asks for confirmation")
use(s, 2)
t.check(#smashed == 0 and radioCount(2) >= 1, "another player cannot confirm; he gets his own confirmation")
use(s, 1)
t.check(#smashed == 0, "the confirmation now belongs to player 2")
use(s, 1)
t.check(#smashed == 1 and smashed[1] == "true", "same player confirms; object.smash(true)")
t.check(spawned[1].type == cfg.encounter.stagehand_type and spawned[1].params.sb2_encounter.spawn_position[2] == 30,
  "open sky: boss spawns at spawn_offset")

-- 2) telo bossa v terene: o par dlazdic vyssie, inak odmietnutie
reset()
terrain_top = 30 - 13.5 + 3  -- spodok draka je 3 dlazdice v terene
s = newSummon("bonedragon")
use(s, 1); use(s, 1)
t.check(#smashed == 1 and spawned[1].params.sb2_encounter.spawn_position[2] == 33, "spawn moves up out of the terrain")
reset()
terrain_top = 1000
s = newSummon("bonedragon")
use(s, 1); use(s, 1)
t.check(#smashed == 0 and #spawned == 0 and lastRadio(1):find("sky", 1, true) ~= nil, "no room for the body: refused (no_sky)")
reset()
poly_ms = {}
s = newSummon("bonedragon")
use(s, 1); use(s, 1)
t.check(#smashed == 0 and #spawned == 0, "monster without a readable collision poly is refused, not spawned blind")
t.check(logic.findSpawn({ { 0, 0 } }, { 1, 2 }, 2, function(_, p) return p[2] < 4 end)[2] == 4, "findSpawn takes the first free tile up")
t.check(logic.findSpawn({ { 0, 0 } }, { 1, 2 }, 1, function() return true end) == nil, "findSpawn returns nil when nothing fits")

-- 3) encounter: unique id bossa, porazka cez death hook
local function newEncounter()
  reset()
  local summon = newSummon("bonedragon")
  use(summon, 1); use(summon, 1)
  local enc = spawned[1].params.sb2_encounter
  local state = { died = false }
  _G.config = { getParameter = function() return enc end }
  _G.storage = {}
  _G.message = { setHandler = function(name, fn) handlers[name] = fn end }
  _G.stagehand = { die = function() state.died = true end }
  local e = loadScript("sb2_boss_encounter")
  e.init()
  e.update(1.0)
  return e, enc, state
end
local function reports()
  local out = {}
  for _, m in ipairs(sent) do if m.msg == cfg.messages.report then out[#out + 1] = m.payload end end
  return out
end

local e, enc = newEncounter()
local uid_call = nil
for _, c in ipairs(calls) do if c.fn == "monster.setUniqueId" then uid_call = c end end
t.check(uid_call ~= nil and uid_call.id == 700 and uid_call.arg == enc.entity_unique_id, "boss gets the encounter unique id after spawn")
local on_death = handlers[cfg.encounter.death_message]
t.check(type(on_death) == "function", "encounter listens for the death message")
t.check(on_death(nil, false, { entity_unique_id = enc.entity_unique_id }) == false and #reports() == 0, "a client cannot fake the death")
t.check(on_death(nil, true, { entity_unique_id = "other" }) == false and #reports() == 0, "death of another entity is ignored")
t.check(on_death(nil, true, { entity_unique_id = enc.entity_unique_id, position = { 5, 6 } }) == true, "death message accepted")
t.check(#reports() >= 1 and reports()[1].outcome == "defeated" and #items >= 1,
  "boss that vanished between two samples counts as defeated, with rewards")
local n_reports = #reports()
t.check(on_death(nil, true, { entity_unique_id = enc.entity_unique_id }) == false and #reports() == n_reports, "handled only once")
t.check(props[cfg.world.state_property].active == nil, "world state cleared")

-- 4) utek: despawn zabije bossa, to nie je porazka
e, enc = newEncounter()
players = {}
for _ = 1, cfg.limits.leash_seconds + 1 do e.update(1.0) end
players = { 1, 2 }
local despawned = false
for _, c in ipairs(calls) do if c.arg == cfg.encounter.despawn_effect then despawned = true end end
t.check(despawned, "flee despawns the boss")
t.check(handlers[cfg.encounter.death_message](nil, true, { entity_unique_id = enc.entity_unique_id }) == false
  and #reports() == 0 and #items == 0, "death caused by the flee despawn is not a defeat")

-- 5) cooldown sveta (world_cooldown_minutes)
t.check(logic.cooldownUntil(cfg, "defeated", 100) == nil, "cooldown 0 = none")
cfg.limits.world_cooldown_minutes = 10
t.check(logic.cooldownUntil(cfg, "lost", 100) == nil and logic.cooldownUntil(cfg, "fled", 100) == 700, "lost encounter has no cooldown")
e, enc = newEncounter()
handlers[cfg.encounter.death_message](nil, true, { entity_unique_id = enc.entity_unique_id })
t.check(props[cfg.world.state_property].cooldown_until == 700, "defeat starts the world cooldown")
s = newSummon("bonedragon")
sent = {}
use(s, 1); use(s, 1)
t.check(#smashed == 1 and lastRadio(1):find("recovering", 1, true) ~= nil, "summon refused during the cooldown")
now_world = 701
use(s, 1); use(s, 1)
t.check(#smashed == 2, "summon allowed after the cooldown")
cfg.limits.world_cooldown_minutes = 0

for _, k in ipairs({ "sb", "root", "world", "object", "config", "storage", "message", "stagehand", "init", "update",
  "onInteraction", "jarray" }) do _G[k] = saved[k] end
package.loaded["sb2_fu_check"] = nil
_G["sb2_fu_check"] = nil

t.finish()
