-- mod/scripts/sb2_boss_encounter.lua
-- Stagehand sb2_boss_encounter (docs/bosses.md 3.3): jeden suboj = jeden stagehand. Pri init spawne
-- znacky (bosshoverposition pre Bone Dragona), bossa (original monster typ + parametre z
-- sb2_boss_logic), pusti hudbu a oznami level / pocet hracov / HP nasobok. Potom raz za sekundu
-- sleduje bossa cez sb2_boss_logic.step (defeated / fled / lost), na konci vypise odmeny (vlastne
-- treasure pooly + zarucene predmety), posle report a uprace stav sveta.
-- Report ide ucastnikom entity spravou cfg.messages.report ("sb2.host.bossReport"); hostitelsky
-- handler (outbox -> universe, denník boss.defeated) je mimo tohto modulu (docs/bosses.md Implementacia).
-- Used by: stagehands/sb2_boss_encounter.stagehand (spawnuje ho sb2_boss_summon)
-- Performance: 1 Hz pocas suboja (entityExists + entityHealth + 2 dotazy na hracov), inak nic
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

local sb2_boss_encounter = {}

local FLUSH_SECONDS = 6  -- najviac tolko po konci cakame na dorucenie sprav, potom stagehand zanikne

local cfg, def, enc = nil, nil, nil
local say = nil
local watch = nil
local boss_entity = nil
local last_pos = nil
local participants = {}   -- zoznam mien (max limits.max_participants)
local known = {}          -- entity id hraca -> true (uz dostal hudbu / meno zapisane)
local clock = 0
local accum = 0
local finished = nil      -- { outcome, t } po skonceni (cakanie na flush sprav)
local despawning = false  -- boss sa odstranuje (monsterdespawn = health 0 = smrt), nie je to porazka

-- Internal
local function _log(msg, level)
  if level == "error" then sb.logError((("[SB2_BOSS] " .. msg):gsub("%%", "%%%%")))
  elseif level == "warn" then sb.logWarn((("[SB2_BOSS] " .. msg):gsub("%%", "%%%%")))
  else sb.logInfo((("[SB2_BOSS] " .. msg):gsub("%%", "%%%%"))) end
end

-- Internal: hraci v kruhu (entity ids)
local function _playersIn(pos, radius)
  local ids = world.entityQuery(pos, radius, { includedTypes = { "player" } })
  return type(ids) == "table" and ids or {}
end

-- Internal: hudba pre hraca (prazdny zoznam = koniec hudby, vanilla bossmusic stagehand robi to iste)
local function _music(pid, on)
  local list = on and def.music or (type(jarray) == "function" and jarray() or {})
  pcall(world.sendEntityMessage, pid, cfg.messages.music, list, 2.0)
end

-- Internal: novy hrac v arene -> zapis mena + hudba
local function _noteParticipants(pos)
  for _, pid in ipairs(_playersIn(pos, cfg.limits.arena_radius)) do
    if not known[pid] and #participants < cfg.limits.max_participants then
      known[pid] = true
      participants[#participants + 1] = world.entityName(pid) or "?"
      if #def.music > 0 then _music(pid, true) end
    end
  end
end

-- Internal: oznam vsetkym znamym hracom
local function _sayAll(key, ...)
  for pid in pairs(known) do
    if world.entityExists(pid) then say:say(pid, key, ...) end
  end
end

-- Internal: odmeny (docs/bosses.md 3.4): 1 hod poolu na ucastnika + zarucene predmety, pri bossovi
local function _rewards(pos)
  local plan = sb2_boss_logic.rewardPlan(cfg, enc.boss_id, enc.level, math.max(#participants, 1), enc.encounter_id)
  for i = 1, plan.rolls do
    local ok, err = pcall(world.spawnTreasure, pos, plan.pool, plan.level, plan.seed + i)
    if not ok then _log("treasure pool " .. plan.pool .. " failed: " .. tostring(err), "error") end
  end
  for _, g in ipairs(plan.guaranteed) do
    local ok, err = pcall(world.spawnItem, g.item, pos, g.count)
    if not ok then _log("reward item " .. g.item .. " failed: " .. tostring(err), "error") end
  end
  _log(string.format("rewards boss=%s rolls=%d pool=%s level=%d guaranteed=%d", enc.boss_id, plan.rolls, plan.pool, plan.level, #plan.guaranteed))
end

-- Internal: report ucastnikom + kruhovy buffer vo world property (nic sa nestrati, ak host handler chyba)
local function _report(outcome)
  if not sb2_boss_logic.shouldReport(outcome) then return end
  local report = sb2_boss_logic.buildReport(cfg, { encounter_id = enc.encounter_id, boss_id = enc.boss_id, level = enc.level,
    players = participants }, outcome, world.time())
  local ok, err = pcall(function()
    local ring = world.getProperty(cfg.world.report_ring_property)
    world.setProperty(cfg.world.report_ring_property, sb2_boss_logic.appendRing(cfg, ring, report))
  end)
  if not ok then _log("report ring write failed: " .. tostring(err), "error") end
  local sent = 0
  for pid in pairs(known) do
    if world.entityExists(pid) then
      world.sendEntityMessage(pid, cfg.messages.report, report)
      sent = sent + 1
    end
  end
  _log(string.format("report %s %s boss=%s level=%d players=%d sent_to=%d", report.event.t, report.report_id, enc.boss_id, enc.level,
    #participants, sent))
end

-- Internal: uprace stav sveta, ak patri nam (poskodeny stav sa nikdy neprepisuje)
local function _clearState(outcome)
  local ok, err = pcall(function()
    local kind, state = sb2_boss_logic.stateKind(world.getProperty(cfg.world.state_property))
    if kind == "active" and state.active.encounter_id == enc.encounter_id then
      world.setProperty(cfg.world.state_property, sb2_boss_logic.makeState(math.max(state.seq, enc.seq), nil,
        sb2_boss_logic.cooldownUntil(cfg, outcome, world.time()) or state.cooldown_until))
    elseif kind == "corrupt" then
      _log("world state is corrupt, left untouched", "error")
    end
  end)
  if not ok then _log("clearing world state failed: " .. tostring(err), "error") end
end

-- Internal: koniec suboja s vysledkom outcome
local function _finish(outcome)
  local pos = last_pos or enc.spawn_position
  _log(string.format("encounter %s boss=%s outcome=%s elapsed=%.0fs participants=%d", enc.encounter_id, enc.boss_id, outcome,
    watch and watch.elapsed or 0, #participants))
  for pid in pairs(known) do
    if world.entityExists(pid) and #def.music > 0 then _music(pid, false) end
  end
  if outcome == "fled" and boss_entity ~= nil and def.despawn_on_flee and world.entityExists(boss_entity) then
    despawning = true
    pcall(world.callScriptedEntity, boss_entity, "status.addEphemeralEffect", cfg.encounter.despawn_effect)
  end
  for _, s in ipairs(def.support_stagehands) do
    pcall(world.sendEntityMessage, s.unique_id, cfg.encounter.marker_die_message)
  end
  if outcome == "defeated" then pcall(_rewards, pos) end
  local rok, rerr = pcall(_report, outcome)
  if not rok then _log("report failed: " .. tostring(rerr), "error") end
  if outcome ~= "lost" then _sayAll("boss.outcome." .. outcome, { key = def.name_key }) end
  _clearState(outcome)
  finished = { outcome = outcome, t = 0 }
end

-- Internal: zaciatok suboja (znacky, boss, hudba, oznam)
local function _start()
  watch = sb2_boss_logic.newWatch()
  for _, s in ipairs(def.support_stagehands) do
    local at = { enc.origin[1] + s.offset[1], enc.origin[2] + s.offset[2] }
    local id = world.spawnStagehand(at, cfg.encounter.marker_type, { uniqueId = s.unique_id })
    if id == nil then _log("support stagehand " .. s.unique_id .. " was not created", "error") end
  end
  boss_entity = world.spawnMonster(def.monster_type, enc.spawn_position, enc.spawn_params)
  if boss_entity == nil then
    _log("world.spawnMonster(" .. def.monster_type .. ") returned nil, encounter lost", "error")
    _finish("lost")
    return
  end
  -- fork Monster ignoruje params.uniqueId (nastavuje ho iba bossMonster.lua): bez tohto Bone Dragon nema unique
  -- id, death hook ho neoznaci ako encounter a smrt sa zapise dvakrat
  local uok, uerr = pcall(world.callScriptedEntity, boss_entity, "monster.setUniqueId", enc.entity_unique_id)
  if not uok then _log("could not set the boss unique id: " .. tostring(uerr), "error") end
  last_pos = enc.spawn_position
  _noteParticipants(enc.origin)
  _sayAll("boss.started", { key = def.name_key }, enc.level, enc.counted_players, string.format("%.1f", enc.hp_mult))
  _log(string.format("encounter %s started boss=%s type=%s level=%d hp_mult=%.2f", enc.encounter_id, enc.boss_id, def.monster_type,
    enc.level, enc.hp_mult))
end

-- Internal: sprava od world death hooku (sb2_world_deaths): boss zomrel. Iba zo servera sveta, klient ju
-- nevie podvrhnut. Vysledok "defeated" bez cakania na 1 Hz sledovanie (to ostava ako zaloha).
local function _onEntityDeath(_, is_local, payload)
  if not is_local or finished ~= nil or despawning then return false end
  if type(payload) ~= "table" or payload.entity_unique_id ~= enc.entity_unique_id then return false end
  local p = payload.position
  if type(p) == "table" and type(p[1]) == "number" and type(p[2]) == "number" then last_pos = { p[1], p[2] } end
  local ok, err = pcall(function()
    _noteParticipants(last_pos or enc.spawn_position)
    _finish("defeated")
  end)
  if not ok then _log("death handling failed: " .. tostring(err), "error") end
  return ok
end

-- Internal: jeden krok sledovania (1 Hz)
local function _monitor(dt)
  local exists = world.entityExists(boss_entity)
  local frac = nil
  if exists then
    last_pos = world.entityPosition(boss_entity) or last_pos
    local hp = world.entityHealth(boss_entity)
    if type(hp) == "table" and type(hp[1]) == "number" and type(hp[2]) == "number" and hp[2] > 0 then frac = hp[1] / hp[2] end
  end
  local near = #_playersIn(last_pos, cfg.limits.leash_radius) > 0
  if exists then _noteParticipants(last_pos) end
  local outcome = sb2_boss_logic.step(cfg, watch, { exists = exists, frac = frac, players_near = near }, dt)
  if outcome ~= nil then _finish(outcome) end
end

-- Engine callback
function init()
  sb2_fu_check.assertPresent() -- tvrda zavislost na FU, viz sb2_fu_check.lua
  local ok, err = pcall(function() cfg = sb2_boss_config.load() end)
  if not ok then
    _log("sb2_bosses.config invalid, encounter aborted: " .. tostring(err), "error")
    stagehand.die()
    return
  end
  enc = config.getParameter("sb2_encounter")
  if type(enc) ~= "table" or type(enc.encounter_id) ~= "string" or cfg.bosses[enc.boss_id] == nil then
    _log("encounter stagehand without valid sb2_encounter parameter, removed", "error")
    stagehand.die()
    return
  end
  def = cfg.bosses[enc.boss_id]
  say = sb2_boss_say.new({ cfg = cfg, i18n = sb2_i18n, now = function() return clock end, log = _log,
    request_language = function(pid) return world.sendEntityMessage(pid, cfg.messages.language) end,
    send = function(pid, message, payload) world.sendEntityMessage(pid, message, payload) end })
  if storage.sb2_started then
    -- svet sa medzitym uvolnil: boss nie je persistent, takze zmizol (docs/bosses.md 7)
    _log("encounter " .. enc.encounter_id .. " found after world reload, boss is gone", "warn")
    watch = sb2_boss_logic.newWatch()
    _finish("lost")
    return
  end
  storage.sb2_started = true
  message.setHandler(cfg.encounter.death_message, _onEntityDeath)
  _start()
end

-- Engine callback
function update(dt)
  if cfg == nil or enc == nil then return end
  clock = clock + dt
  say:update()
  if finished ~= nil then
    finished.t = finished.t + dt
    if not say:busy() or finished.t >= FLUSH_SECONDS then stagehand.die() end
    return
  end
  accum = accum + dt
  if accum < cfg.limits.monitor_interval_seconds then return end
  local step_dt = accum
  accum = 0
  local ok, err = pcall(_monitor, step_dt)
  if not ok then
    _log("monitor failed: " .. tostring(err), "error")
    pcall(_finish, "lost")
  end
end

_G["sb2_boss_encounter"] = sb2_boss_encounter
return sb2_boss_encounter
