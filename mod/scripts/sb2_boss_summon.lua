-- mod/scripts/sb2_boss_summon.lua
-- Skript summon objektov (sb2_ironbeacon, sb2_inactiverobot, sb2_decoyprincess; docs/bosses.md 3.1).
-- Prva interakcia: skontroluje podmienky (planeta, povrch a volne nebo, ziadna kolonia do
-- colony_guard_radius, ziadny iny sb2 suboj na svete) a hracovi povie, aky boss, aky level, kolko
-- hracov a HP nasobok (potvrdenie); druha interakcia do confirm_window_seconds zalozi stagehand
-- sb2_boss_encounter a objekt sa znici. Odmietnutie = radio sprava s dovodom, objekt ostava.
-- Texty idu cez sb2_boss_say (jazyk hraca). Objekt je event-driven: update() je iba hodiny
-- potvrdenia a odosielanie cakajucich sprav.
-- Used by: mod/objects/sb2_bosses/**/*.object (parameter sb2_boss_id)
-- Performance: cold path (interakcia); update bez cakajucich sprav = par porovnani
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_fu_check = sb2_load("sb2_fu_check")
local sb2_i18n = sb2_load("sb2_i18n")
local sb2_boss_config = sb2_load("sb2_boss_config")
local sb2_boss_logic = sb2_load("sb2_boss_logic")
local sb2_boss_say = sb2_load("sb2_boss_say")

local sb2_boss_summon = {}

local cfg = nil        -- validovany sb2_bosses.config (nil = boss modul vypnuty)
local boss_id = nil
local say = nil
local now = 0          -- sekundy od init objektu (z update dt)
local armed_until = nil
local armed_by = nil   -- hrac, ktory potvrdenie zacal; potvrdit ho moze iba on
-- Pouzije sa iba ked sb2_bosses.config je neplatny: hracovi sa aj tak vie povedat "bossovia vypnuti"
local FALLBACK_CFG = { limits = { language_wait_seconds = 3 }, messages = { radio = "queueRadioMessage", language = "sb2.merchant.language" } }

-- Internal
local function _log(msg, level)
  if level == "error" then sb.logError((("[SB2_BOSS] " .. msg):gsub("%%", "%%%%")))
  elseif level == "warn" then sb.logWarn((("[SB2_BOSS] " .. msg):gsub("%%", "%%%%")))
  else sb.logInfo((("[SB2_BOSS] " .. msg):gsub("%%", "%%%%"))) end
end

-- Internal: stabilne id sveta (world.id() ma iba OpenStarbound; inak generovane id vo world property, ako sb2_market)
local function _worldId()
  if type(world.id) == "function" then return world.id() end
  local key = cfg.world.world_id_property
  local id = world.getProperty(key)
  if type(id) ~= "string" or id == "" then
    id = "world_" .. sb.makeUuid()
    world.setProperty(key, id)
    _log("new world id " .. id)
  end
  return id
end

-- Internal: stav suboja sveta (+ upratanie zastaraneho zaznamu: stagehand uz neexistuje)
local function _readState()
  local ok, raw = pcall(world.getProperty, cfg.world.state_property)
  if not ok then return "corrupt", nil end
  local kind, state = sb2_boss_logic.stateKind(raw)
  if kind == "corrupt" then
    _log("world property " .. cfg.world.state_property .. " is unreadable, summons are refused here (admin must clear it)", "error")
    return kind, nil
  end
  if kind == "active" then
    local uid = state.active.stagehand_unique_id
    local sid = type(uid) == "string" and world.loadUniqueEntity(uid) or nil
    if sid == nil or not world.entityExists(sid) then
      _log("stale encounter " .. state.active.encounter_id .. " cleared (stagehand is gone)", "warn")
      state = sb2_boss_logic.makeState(state.seq, nil, state.cooldown_until)
      world.setProperty(cfg.world.state_property, state)
      return "none", state
    end
  end
  return kind, state
end

-- Internal: je nad objektom volny priestor (clearance [w, h])?
local function _skyClear(def)
  local w, h = def.clearance[1], def.clearance[2]
  local ll = object.toAbsolutePosition({ -w / 2, 1.0 })
  local tr = object.toAbsolutePosition({ w / 2, h })
  return not world.rectTileCollision({ ll[1], ll[2], tr[1], tr[2] }, cfg.world.sky_collision_kinds)
end

-- Internal: bod, kde sa zmesti telo bossa (collision poly z monster typu pri spawn_offset, pripadne o par
-- dlazdic vyssie). Vrati pos | nil (nezmesti sa); druhy vysledok false = typ nema citatelny poly.
local function _spawnPoint(def)
  local ok, ms = pcall(root.monsterMovementSettings, def.monster_type)
  -- fork (StarLuaGameConverters) vracia standingPoly; "collisionPoly" je iba synonymum v configu
  local poly = ok and type(ms) == "table" and (ms.standingPoly or ms.collisionPoly) or nil
  if type(poly) ~= "table" or #poly < 3 then
    _log("monster " .. def.monster_type .. " has no readable collision poly: " .. tostring(ms), "error")
    return nil, false
  end
  local pos = sb2_boss_logic.findSpawn(poly, object.toAbsolutePosition(def.spawn_offset), cfg.limits.spawn_search_tiles,
    function(p, at) return world.polyCollision(p, at, cfg.world.sky_collision_kinds) end)
  return pos, true
end

-- Internal: kolonia (deed) v colony_guard_radius?
local function _colonyNear(pos)
  for _, name in ipairs(cfg.world.colony_object_names) do
    local found = world.objectQuery(pos, cfg.limits.colony_guard_radius, { name = name })
    if type(found) == "table" and #found > 0 then return true end
  end
  return false
end

-- Internal: hraci v arene (entity ids)
local function _playersNear(pos)
  local ids = world.entityQuery(pos, cfg.limits.arena_radius, { includedTypes = { "player" } })
  return type(ids) == "table" and ids or {}
end

-- Internal: fakty o svete pre sb2_boss_logic.evaluate
local function _facts(def, pos)
  local state_kind, state = _readState()
  local ok, params = pcall(root.monsterParameters, def.monster_type)
  local spawn_pos, poly_ok = _spawnPoint(def)
  return {
    terrestrial = world.terrestrial(), no_combat = world.getProperty(cfg.world.no_combat_property) == true,
    state_kind = state_kind, state = state, underground = world.underground(pos),
    sky_clear = _skyClear(def) and (spawn_pos ~= nil or not poly_ok), spawn_position = spawn_pos,
    cooldown_left = sb2_boss_logic.cooldownLeft(state, world.time()),
    colony_near = _colonyNear(pos), monster_available = poly_ok and ok and type(params) == "table",
    monster_params = ok and params or nil, players = #_playersNear(pos), threat = world.threatLevel(),
  }
end

-- Internal: zalozi suboj (stagehand + stav + efekt), objekt sa znici
local function _summon(def, pos, facts, plan, pid)
  local seq = sb2_boss_logic.nextSeq(facts.state)
  local encounter_id = "boss:" .. _worldId() .. ":" .. seq
  local base_health = nil
  if plan.hp_mult > 1 then
    base_health = sb.jsonQuery(facts.monster_params, "statusSettings.stats.maxHealth.baseValue")
  end
  local params = sb2_boss_logic.buildSpawnParams(cfg, boss_id, plan, "sb2_boss_" .. seq, base_health)
  local names = {}
  for i, id in ipairs(_playersNear(pos)) do
    if i > cfg.limits.max_participants then break end
    names[#names + 1] = world.entityName(id) or "?"
  end
  local enc = { encounter_id = encounter_id, boss_id = boss_id, level = plan.level, hp_mult = plan.hp_mult, players = names,
    seq = seq, origin = pos, spawn_position = facts.spawn_position, spawn_params = params,
    entity_unique_id = "sb2_boss_" .. seq, stagehand_unique_id = "sb2_boss_enc_" .. seq, counted_players = plan.players }
  local sid = world.spawnStagehand(pos, cfg.encounter.stagehand_type, { uniqueId = enc.stagehand_unique_id, sb2_encounter = enc })
  if sid == nil then error("world.spawnStagehand returned nil for " .. cfg.encounter.stagehand_type) end
  world.setProperty(cfg.world.state_property, sb2_boss_logic.makeState(seq, sb2_boss_logic.activeRecord(seq, enc, world.time()),
    facts.state and facts.state.cooldown_until))
  _log(string.format("summon boss=%s level=%d players=%d hp_mult=%.2f encounter=%s by=%s", boss_id, plan.level, plan.players,
    plan.hp_mult, encounter_id, tostring(pid)))
  if def.start_projectile ~= nil then
    pcall(world.spawnProjectile, def.start_projectile, object.toAbsolutePosition(cfg.encounter.start_projectile_offset))
  end
  -- smash(true): health 0, bez smashDropPool nevypadne nic; smash() by vratil oltar ako predmet (farmenie)
  object.smash(true)
end

-- Internal: jedna interakcia
local function _interact(pid)
  if cfg == nil then say:say(pid, "boss.refuse.disabled"); return end
  local def = cfg.bosses[boss_id]
  if def == nil then say:say(pid, "boss.refuse.unknown_boss"); return end
  local pos = object.position()
  local facts = _facts(def, pos)
  local verdict = sb2_boss_logic.evaluate(cfg, boss_id, facts)
  if not verdict.ok then
    armed_until, armed_by = nil, nil
    _log("refused boss=" .. boss_id .. " reason=" .. verdict.reason)
    say:say(pid, "boss.refuse." .. verdict.reason)
    return
  end
  local plan = verdict.plan
  if armed_until ~= nil and now <= armed_until and armed_by == pid then
    armed_until, armed_by = nil, nil
    _summon(def, pos, facts, plan, pid)
    return
  end
  armed_until, armed_by = now + cfg.limits.confirm_window_seconds, pid
  say:say(pid, "boss.confirm.line", { key = def.name_key }, plan.level, plan.min_level, plan.players,
    string.format("%.1f", plan.hp_mult), cfg.limits.confirm_window_seconds)
  if plan.destroys_blocks then say:say(pid, "boss.confirm.destroys") end
end

-- Engine callback
function init()
  sb2_fu_check.assertPresent() -- tvrda zavislost na FU, viz sb2_fu_check.lua
  object.setInteractive(true)
  boss_id = config.getParameter("sb2_boss_id")
  local ok, err = pcall(function() cfg = sb2_boss_config.load() end)
  if not ok then
    cfg = nil
    _log("sb2_bosses.config invalid, boss summons disabled: " .. tostring(err), "error")
  end
  local env = {
    cfg = cfg or FALLBACK_CFG,
    i18n = sb2_i18n, now = function() return now end, log = _log,
    request_language = function(pid) return world.sendEntityMessage(pid, (cfg or FALLBACK_CFG).messages.language) end,
    send = function(pid, message, payload) world.sendEntityMessage(pid, message, payload) end,
  }
  say = sb2_boss_say.new(env)
end

-- Engine callback
function update(dt)
  now = now + dt
  if armed_until ~= nil and now > armed_until then armed_until, armed_by = nil, nil end
  if say ~= nil then say:update() end
end

-- Engine callback
function onInteraction(args)
  local pid = type(args) == "table" and args.sourceId or nil
  local ok, err = pcall(_interact, pid)
  if not ok then
    _log("interaction failed: " .. tostring(err), "error")
    if say ~= nil then say:say(pid, "boss.refuse.error") end
  end
end

_G["sb2_boss_summon"] = sb2_boss_summon
return sb2_boss_summon
