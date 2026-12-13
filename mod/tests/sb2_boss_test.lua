-- mod/tests/sb2_boss_test.lua – summonovatelni bossovia (docs/bosses.md): validacia configu, level z threatu,
-- co-op HP, odmietnutia, parametre spawnu, stavovy automat suboja, report, odmeny, lokalizovane spravy a
-- konzistencia dat (objekty, recepty, treasure pooly, blueprinty, i18n kluce vo vsetkych baliciach).
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local util = require("sb2_util")
local config = require("sb2_config")
local bcfg = require("sb2_boss_config")
local logic = require("sb2_boss_logic")
local sayMod = require("sb2_boss_say")
local i18n = require("sb2_i18n")

local cfg = bcfg.load()
t.check(cfg.enabled == true and cfg.schema_version == 1, "sb2_bosses.config loads and validates")
local ids = bcfg.bossIds(cfg)
t.check(#ids == 3 and ids[1] == "bonedragon" and ids[2] == "dreadwing" and ids[3] == "shockhopper", "three bosses: " .. table.concat(ids, ","))

-- 1. validacia: chyba s nazvom pola
local function mutated(fn)
  local c = util.deepCopy(cfg)
  fn(c)
  return c
end
t.expectError(function() bcfg.validate(mutated(function(c) c.schema_version = 2 end)) end, "schema_version", "wrong schema_version")
t.expectError(function() bcfg.validate(mutated(function(c) c.bosses.dreadwing.level.min = 9; c.bosses.dreadwing.level.max = 3 end)) end,
  "bosses.dreadwing.level", "min > max")
t.expectError(function() bcfg.validate(mutated(function(c) c.bosses.dreadwing.level.max = 11 end)) end,
  "bosses.dreadwing.level.max", "max above FU threat cap 10.4")
t.expectError(function() bcfg.validate(mutated(function(c) c.bosses.dreadwing.kind = "raid_commander" end)) end,
  "bosses.dreadwing.kind", "unknown kind")
t.expectError(function() bcfg.validate(mutated(function(c) c.bosses.dreadwing.monster_type = nil end)) end,
  "bosses.dreadwing.monster_type", "missing monster_type")
t.expectError(function() bcfg.validate(mutated(function(c) c.bosses.dreadwing.spawn_overrides.level = 5 end)) end,
  "spawn_overrides", "overrides must not set level")
t.expectError(function() bcfg.validate(mutated(function(c) c.bosses.bonedragon.rewards.guaranteed[1].min = 5 end)) end,
  "rewards.guaranteed", "guaranteed min > max")
t.expectError(function() bcfg.validate(mutated(function(c) c.limits.leash_radius = 10 end)) end, "limits.leash_radius", "leash < arena")
t.expectError(function() bcfg.validate(mutated(function(c) c.bosses.bonedragon.clearance = { 0, 5 } end)) end, "clearance", "non-positive clearance")
t.expectError(function() bcfg.validate(mutated(function(c) c.contexts.summon = nil end)) end, "contexts.summon", "missing context")

-- 2. level z threatu planety (clamp podla min/max bossa)
local dw, sh, bd = cfg.bosses.dreadwing, cfg.bosses.shockhopper, cfg.bosses.bonedragon
t.check(logic.levelFor(bd, 1.2) == 4 and logic.levelFor(bd, 4) == 4 and logic.levelFor(bd, 10.4) == 10, "bone dragon level 4 / 4 / 10")
t.check(logic.levelFor(bd, 6.4) == 6 and logic.levelFor(bd, nil) == 4, "bone dragon level 6 for 6.4, min without threat")
t.check(logic.levelFor(dw, 1.2) == 2 and logic.levelFor(dw, 3) == 3 and logic.levelFor(sh, 1) == 3, "dreadwing min 2, shockhopper min 3")

-- 3. co-op
t.approx(logic.hpMult(cfg, 1), 1.0, 1e-9, "hp mult n=1")
t.approx(logic.hpMult(cfg, 2), 1.5, 1e-9, "hp mult n=2")
t.approx(logic.hpMult(cfg, 4), 2.5, 1e-9, "hp mult n=4")
t.approx(logic.hpMult(cfg, 6), 2.5, 1e-9, "hp mult n=6 capped at 4 players")
t.approx(logic.hpMult(cfg, 0), 1.0, 1e-9, "hp mult n=0 treated as 1")
t.check(logic.rewardRolls(cfg, 1) == 1 and logic.rewardRolls(cfg, 3) == 3 and logic.rewardRolls(cfg, 8) == 4, "reward rolls 1 / 3 / cap 4")

-- 4. rozhodnutie o privolani: poradie odmietnuti
local good = { terrestrial = true, no_combat = false, state_kind = "none", underground = false, sky_clear = true,
  colony_near = false, monster_available = true, players = 3, threat = 6.2 }
local function eval(boss, patch, c)
  local f = {}
  for k, v in pairs(good) do f[k] = v end
  for k, v in pairs(patch or {}) do f[k] = v end
  return logic.evaluate(c or cfg, boss, f)
end
local ok = eval("bonedragon")
t.check(ok.ok and ok.plan.level == 6 and ok.plan.players == 3 and math.abs(ok.plan.hp_mult - 2.0) < 1e-9 and ok.plan.rolls == 3
  and ok.plan.destroys_blocks == true, "good world: level 6, 3 players, HP x2.0")
t.check(eval("shockhopper", { threat = 1 }).plan.threat_below_min == true, "threat below minimum is reported (tooltip)")
t.check(eval("bonedragon", { threat = 7 }).plan.threat_below_min == false, "no below-min flag when threat is enough")
local function reason(patch, boss, c) local r = eval(boss or "dreadwing", patch, c); return r.ok and "ok" or r.reason end
t.check(reason({ terrestrial = false }) == "not_planet", "ship / outpost / mission -> not_planet")
t.check(reason({ no_combat = true }) == "no_combat", "nonCombat world refused")
t.check(reason({ state_kind = "corrupt" }) == "bad_state", "corrupt state refused")
t.check(reason({ state_kind = "active" }) == "fight_active", "second fight refused")
t.check(reason({ underground = true }) == "underground", "underground refused")
t.check(reason({ sky_clear = false }) == "no_sky", "no open sky refused")
t.check(reason({ colony_near = true }) == "colony_near", "colony near refused")
t.check(reason({ monster_available = false }) == "unavailable", "missing monster type refused")
t.check(reason({ terrestrial = false, underground = true, colony_near = true }) == "not_planet", "first failing reason wins")
t.check(reason(nil, "nobody") == "unknown_boss", "unknown boss")
t.check(reason(nil, "dreadwing", mutated(function(c) c.enabled = false end)) == "disabled", "module disabled")
t.check(reason(nil, "dreadwing", mutated(function(c) c.bosses.dreadwing.enabled = false end)) == "boss_disabled", "single boss disabled")
t.check(reason({ players = 9 }) == "ok" and eval("dreadwing", { players = 9 }).plan.players == 4, "players counted capped at 4")

-- 5. parametre spawnu (prepisy, level, uniqueId, co-op HP); config sa nemeni
local plan2 = eval("dreadwing", { players = 2, threat = 5 }).plan
local params = logic.buildSpawnParams(cfg, "dreadwing", plan2, "sb2_boss_7", 750)
t.check(params.level == 5 and params.uniqueId == "sb2_boss_7", "spawn params: level and uniqueId")
t.check(type(params.universeFlagOnDeath) == "string" and params.universeFlagOnDeath ~= "outpost_beakeasy",
  "summoned Dreadwing does not set outpost_beakeasy")
t.check(type(params.dropPools) == "table" and params.dropPools[1].default == "sb2_boss_nodrop", "vanilla drop pool replaced by empty pool")
t.approx(params.statusSettings.stats.maxHealth.baseValue, 1125, 1e-9, "co-op HP: 750 x 1.5")
t.check(dw.spawn_overrides.level == nil and dw.spawn_overrides.statusSettings == nil, "config overrides were not mutated")
local solo = logic.buildSpawnParams(cfg, "dreadwing", eval("dreadwing", { players = 1 }).plan, "sb2_boss_8", nil)
t.check(solo.statusSettings == nil, "solo fight does not touch maxHealth (no base value needed)")
t.expectError(function() logic.buildSpawnParams(cfg, "dreadwing", plan2, "x", nil) end, "maxHealth", "co-op without readable base health fails loudly")
t.check(logic.buildSpawnParams(cfg, "bonedragon", eval("bonedragon").plan, "u", 500).aggressive == true, "dragon spawned aggressive like the vanilla mission")

-- 6. stavovy automat suboja
local function run(obs_list)
  local w = logic.newWatch()
  for _, o in ipairs(obs_list) do
    local r = logic.step(cfg, w, o, 1)
    if r then return r, w end
  end
  return nil, w
end
local alive = { exists = true, frac = 0.8, players_near = true }
t.check(run({ alive, alive, { exists = false } }) == "fled", "vanished above epsilon -> fled")
t.check(run({ alive, { exists = true, frac = 0.01, players_near = true }, { exists = false } }) == "defeated", "vanished at low hp -> defeated")
t.check(run({ alive, { exists = true, frac = 0.0, players_near = false }, { exists = true, frac = 0.0, players_near = false } }) == nil,
  "dying boss is not counted as fled")
t.check(run({ { exists = false } }) == "lost", "never seen -> lost (spawn failed)")
local gone = {}
for i = 1, 59 do gone[i] = { exists = true, frac = 0.9, players_near = false } end
t.check(run(gone) == nil, "59 s without players: still fighting")
gone[60] = { exists = true, frac = 0.9, players_near = false }
t.check(run(gone) == "fled", "60 s without players -> fled")
local flicker = {}
for i = 1, 200 do flicker[i] = { exists = true, frac = 0.9, players_near = (i % 30) ~= 0 } end
t.check(run(flicker) == nil, "players returning reset the leash timer")
local long = {}
for i = 1, 901 do long[i] = { exists = true, frac = 0.9, players_near = true } end
t.check(run(long) == "fled", "max duration 900 s -> fled")
t.check(logic.shouldReport("defeated") and logic.shouldReport("escaped") and not logic.shouldReport("fled") and not logic.shouldReport("lost"),
  "only defeated/escaped are reported")

-- 7. report + kruhovy buffer
local enc = { encounter_id = "boss:world_x:3", boss_id = "bonedragon", level = 6, players = { "Rasto", "Miro", "A", "B", "C" } }
local rep = logic.buildReport(cfg, enc, "defeated", 12.5)
t.check(rep.v == 1 and rep.report_id == "boss:world_x:3" and rep.boss_id == "bonedragon" and rep.outcome == "defeated", "report shape")
t.check(rep.context.kind == "summon" and rep.level == 6 and #rep.players == 5 and rep.reported_clock == 12.5, "report context and players")
t.check(rep.event.t == "boss.defeated" and rep.event.s == 2 and rep.event.p.boss == "bonedragon" and rep.event.p.players == 5,
  "event draft boss.defeated severity 2")
t.check(#rep.event.sub == 4 and rep.event.sub[1] == "pl:Rasto", "event subjects capped at 4")
t.check(logic.buildReport(cfg, enc, "escaped", 1).event.t == "boss.escaped", "escaped -> boss.escaped draft")
t.expectError(function() logic.buildReport(cfg, enc, "fled", 1) end, "not reportable", "fled is not reportable")
local ring = nil
for i = 1, 20 do ring = logic.appendRing(cfg, ring, { n = i }) end
t.check(#ring == 16 and ring[1].n == 5 and ring[16].n == 20, "report ring capped at 16, oldest dropped")

-- 8. odmeny: zaruceny dragonbone 1-3, deterministicky
local seen = {}
for i = 1, 40 do
  local p = logic.rewardPlan(cfg, "bonedragon", 6, 2, "boss:w:" .. i)
  local g = p.guaranteed[1]
  t.check(g.item == "dragonbone" and g.count >= 1 and g.count <= 3, "dragonbone count in 1..3 (" .. i .. ")")
  seen[g.count] = true
  local again = logic.rewardPlan(cfg, "bonedragon", 6, 2, "boss:w:" .. i)
  if again.guaranteed[1].count ~= g.count or again.seed ~= p.seed then t.check(false, "reward plan not deterministic") end
end
t.check(seen[1] and seen[2] and seen[3], "all dragonbone counts 1, 2 and 3 occur")
local dwp = logic.rewardPlan(cfg, "dreadwing", 4, 9, "boss:w:1")
t.check(dwp.pool == "sb2_boss_dreadwing" and #dwp.guaranteed == 0 and dwp.rolls == 4 and dwp.level == 4, "dreadwing plan: own pool, 4 rolls cap")

-- 9. stav sveta
local k1 = logic.stateKind(nil)
t.check(k1 == "none", "no state = none")
t.check(logic.stateKind({ schema_version = 1, seq = 3 }) == "none", "idle state")
t.check(logic.stateKind({ schema_version = 1, seq = 3, active = { encounter_id = "e", boss_id = "b" } }) == "active", "active state")
t.check(logic.stateKind({ schema_version = 9, seq = 3 }) == "corrupt", "unknown schema = corrupt")
t.check(logic.stateKind("garbage") == "corrupt", "non-table state = corrupt")
t.check(logic.stateKind({ schema_version = 1, seq = 3, active = { boss_id = "b" } }) == "corrupt", "active without encounter_id = corrupt")
t.check(logic.nextSeq(nil) == 1 and logic.nextSeq({ schema_version = 1, seq = 3 }) == 4, "sequence numbers")

-- 10. lokalizovane spravy (jazyk hraca, cakanie, default)
local function fakePromise(lang, finished)
  return { finished = function() return finished end, succeeded = function() return true end, result = function() return lang end }
end
local function newSay(promises, now_ref)
  local sent, logs = {}, {}
  local say = sayMod.new({ cfg = cfg, i18n = i18n, now = function() return now_ref.t end,
    log = function(m, l) logs[#logs + 1] = (l or "info") .. ": " .. m end,
    request_language = function(pid) return promises[pid] end,
    send = function(pid, msg, payload) sent[#sent + 1] = { pid = pid, msg = msg, payload = payload } end })
  return say, sent, logs
end
local clock = { t = 0 }
local say, sent = newSay({ [11] = fakePromise("sk", true), [12] = fakePromise("cs", false) }, clock)
say:say(11, "boss.refuse.no_sky")
say:say(12, "boss.confirm.line", { key = "boss.name.bonedragon" }, 6, 4, 2, "1.5", 20)
say:update()
t.check(#sent == 1 and sent[1].pid == 11 and sent[1].msg == "queueRadioMessage", "ready language -> message sent at once")
t.check(sent[1].payload.text == "Nad objektom nie je dosť voľného neba. Uvoľni priestor nad ním.", "message localized to Slovak")
t.check(say:busy(), "player 12 still waits for the language")
clock.t = 4
say:update()
t.check(#sent == 2 and sent[2].pid == 12 and not say:busy(), "language timeout -> default language")
t.check(sent[2].payload.text:find("Bone Dragon", 1, true) and sent[2].payload.text:find("level 6", 1, true), "fallback text is English with translated boss name")
local clock2 = { t = 0 }
local say2, sent2 = newSay({ [21] = fakePromise("cs", true) }, clock2)
say2:say(21, "boss.confirm.line", { key = "boss.name.bonedragon" }, 6, 4, 2, "1.5", 20)
say2:update()
t.check(sent2[1].payload.text:find("Kostěný drak", 1, true) ~= nil and sent2[1].payload.text:find("úroveň 6", 1, true) ~= nil,
  "confirm line in Czech with localized boss name")
t.check(type(sent2[1].payload.senderName) == "string" and sent2[1].payload.unique == false, "radio payload has sender and is not unique")
local say3, sent3, logs3 = newSay({}, { t = 0 })
say3:say(31, "boss.no_such_key")
say3:update()
t.check(#sent3 == 1 and sent3[1].payload.text == "boss.no_such_key", "missing key is visible (key as text), not silent")

-- 11. konzistencia dat
local function readFile(path)
  local f = io.open(path, "rb")
  if f == nil then return nil end
  local s = f:read("*a")
  f:close()
  return s
end
local treasure = readFile("mod/treasure/sb2_bosses.treasurepools")
local blueprints = readFile("mod/player.config.patch")
t.check(treasure ~= nil and blueprints ~= nil, "treasure pool file and player.config.patch exist")
t.check(treasure:find('"sb2_boss_nodrop"', 1, true) ~= nil, "empty drop pool defined")
local packs = {}
for _, lang in ipairs({ "en", "sk", "cs" }) do packs[lang] = config.load("/configs/lang/" .. lang .. ".config").strings end
local function haveKey(key)
  for _, lang in ipairs({ "en", "sk", "cs" }) do
    if packs[lang][key] == nil then return false, lang end
  end
  return true
end
for _, id in ipairs(ids) do
  local b = cfg.bosses[id]
  local obj = readFile("mod/objects/sb2_bosses/" .. b.summon_object .. "/" .. b.summon_object .. ".object")
  t.check(obj ~= nil and obj:find('"objectName" : "' .. b.summon_object .. '"', 1, true) ~= nil, id .. ": object file with matching objectName")
  t.check(obj ~= nil and obj:find('"sb2_boss_id" : "' .. id .. '"', 1, true) ~= nil, id .. ": object carries sb2_boss_id")
  t.check(obj ~= nil and obj:find('"printable" : false', 1, true) ~= nil, id .. ": object is not printable")
  local rec = readFile("mod/recipes/sb2_bosses/" .. b.summon_object .. ".recipe")
  t.check(rec ~= nil and rec:find('"item" : "' .. b.summon_object .. '"', 1, true) ~= nil, id .. ": recipe outputs the summon object")
  t.check(blueprints:find('"item": "' .. b.summon_object .. '"', 1, true) ~= nil, id .. ": blueprint known by default")
  t.check(treasure:find('"' .. b.rewards.pool .. '"', 1, true) ~= nil, id .. ": reward pool " .. b.rewards.pool .. " defined")
  t.check(haveKey(b.name_key), id .. ": name key in all packs")
  t.check(readFile("mod/stagehands/sb2_boss_encounter.stagehand") ~= nil, "encounter stagehand file exists")
end
for _, r in ipairs(logic.REASONS) do
  local present, lang = haveKey("boss.refuse." .. r)
  t.check(present, "refusal text boss.refuse." .. r .. " in all packs" .. (present and "" or (" (missing " .. tostring(lang) .. ")")))
end
for _, k in ipairs({ "boss.sender", "boss.refuse.error", "boss.confirm.line", "boss.confirm.destroys", "boss.started",
  "boss.outcome.defeated", "boss.outcome.fled", "boss.outcome.escaped" }) do
  t.check(haveKey(k), "key " .. k .. " in all packs")
end
t.check(readFile("mod/stagehands/sb2_boss_marker.stagehand") ~= nil, "marker stagehand file exists")
-- lang blok zacina markerom "// bosses" (suvisly blok kluc, merge-friendly)
for _, lang in ipairs({ "en", "sk", "cs" }) do
  t.check(packs[lang]["// bosses"] ~= nil, lang .. " pack has the '// bosses' block marker")
end

t.finish()
