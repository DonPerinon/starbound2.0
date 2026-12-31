-- mod/scripts/sb2_boss_logic.lua
-- Cista logika summonovatelnych bossov (docs/bosses.md 3.1, 3.3-3.5, 4.2): rozhodnutie o privolani
-- (odmietnutia), level z threatu planety, co-op HP nasobok, parametre spawnu, stavovy automat
-- sledovania suboja (defeated/fled/lost), odmeny a report. Engine glue (objekt, stagehand) iba
-- zbiera fakty a vykonava vysledok; vsetko rozhodovanie je tu, aby sa dalo testovat bez enginu.
-- Used by: sb2_boss_summon, sb2_boss_encounter, testy
-- Performance: cold path (interakcia) + 1 Hz krok sledovania (par porovnani)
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

local sb2_boss_logic = {}

sb2_boss_logic.STATE_SCHEMA = 1
sb2_boss_logic.REPORT_VERSION = 1
-- Dovody odmietnutia = i18n kluce boss.refuse.<reason>
sb2_boss_logic.REASONS = { "disabled", "unknown_boss", "boss_disabled", "not_planet", "no_combat", "bad_state", "fight_active",
  "cooldown", "underground", "no_sky", "colony_near", "unavailable" }
sb2_boss_logic.OUTCOMES = { "defeated", "escaped", "fled", "lost" }

-- Public API (stable)
-- Level bossa = zaokruhleny threat planety v rozsahu [min, max]. threat nil -> min.
function sb2_boss_logic.levelFor(def, threat)
  local lv = def.level
  if type(threat) ~= "number" then return lv.min end
  return sb2_util.clamp(sb2_util.round(threat), lv.min, lv.max)
end

-- Public API (stable)
-- Pocet hracov zapocitanych do skalovania (min 1, max coop.max_players_counted).
function sb2_boss_logic.countedPlayers(cfg, n)
  return sb2_util.clamp(math.floor(tonumber(n) or 1), 1, cfg.coop.max_players_counted)
end

-- Public API (stable)
-- HP nasobok: 1 + hp_per_extra_player * (n - 1) (docs/bosses.md 3.5). Pocita sa raz pri spawne.
function sb2_boss_logic.hpMult(cfg, n)
  return 1 + cfg.coop.hp_per_extra_player * (sb2_boss_logic.countedPlayers(cfg, n) - 1)
end

-- Public API (stable)
-- Pocet hodov odmeny: 1 na ucastnika, strop coop.max_reward_rolls.
function sb2_boss_logic.rewardRolls(cfg, n)
  return sb2_util.clamp(math.floor(tonumber(n) or 1), 1, cfg.coop.max_reward_rolls)
end

-- Public API (stable)
-- Stav world property sb2_boss_encounter -> "none" | "active" | "corrupt" (+ stav). nil/chybajuci = "none".
function sb2_boss_logic.stateKind(state)
  if state == nil then return "none", nil end
  if type(state) ~= "table" or state.schema_version ~= sb2_boss_logic.STATE_SCHEMA or type(state.seq) ~= "number" then
    return "corrupt", nil
  end
  local a = state.active
  if a == nil then return "none", state end
  if type(a) ~= "table" or type(a.encounter_id) ~= "string" or type(a.boss_id) ~= "string" then return "corrupt", nil end
  return "active", state
end

-- Public API (stable)
-- Rozhodnutie o privolani. facts = { terrestrial, no_combat, state_kind, underground, sky_clear, colony_near,
-- monster_available, players, threat, cooldown_left (s) }. Vrati { ok=false, reason } alebo { ok=true, plan }.
-- Poradie kontrol je pevne (prvy dovod vyhrava), aby bola odpoved cital'na a testovatelna.
function sb2_boss_logic.evaluate(cfg, boss_id, facts)
  local def = cfg.bosses[boss_id]
  if not cfg.enabled then return { ok = false, reason = "disabled" } end
  if def == nil then return { ok = false, reason = "unknown_boss" } end
  if not def.enabled then return { ok = false, reason = "boss_disabled" } end
  if facts.terrestrial ~= true then return { ok = false, reason = "not_planet" } end
  if facts.no_combat == true then return { ok = false, reason = "no_combat" } end
  if facts.state_kind == "corrupt" then return { ok = false, reason = "bad_state" } end
  if facts.state_kind == "active" then return { ok = false, reason = "fight_active" } end
  if (facts.cooldown_left or 0) > 0 then return { ok = false, reason = "cooldown" } end
  if facts.underground == true then return { ok = false, reason = "underground" } end
  if facts.sky_clear ~= true then return { ok = false, reason = "no_sky" } end
  if facts.colony_near == true then return { ok = false, reason = "colony_near" } end
  if facts.monster_available ~= true then return { ok = false, reason = "unavailable" } end
  local players = sb2_boss_logic.countedPlayers(cfg, facts.players)
  local level = sb2_boss_logic.levelFor(def, facts.threat)
  return { ok = true, plan = {
    boss_id = boss_id, level = level, players = players, hp_mult = sb2_boss_logic.hpMult(cfg, players),
    min_level = def.level.min, threat_below_min = type(facts.threat) == "number" and sb2_util.round(facts.threat) < def.level.min,
    destroys_blocks = def.destroys_blocks, rolls = sb2_boss_logic.rewardRolls(cfg, players),
  } }
end

-- Public API (stable)
-- Parametre pre world.spawnMonster: prepisy z configu + level + uniqueId + co-op HP.
-- base_health = statusSettings.stats.maxHealth.baseValue pri n > 1 (inak sa nepouziva); chyba = error.
function sb2_boss_logic.buildSpawnParams(cfg, boss_id, plan, unique_id, base_health)
  local def = cfg.bosses[boss_id]
  sb2_util.require(def ~= nil, "buildSpawnParams: unknown boss " .. tostring(boss_id))
  local params = sb2_util.deepCopy(def.spawn_overrides)
  params.level = plan.level
  params.uniqueId = unique_id
  if plan.hp_mult > 1 then
    sb2_util.require(type(base_health) == "number" and base_health > 0,
      "buildSpawnParams: " .. def.monster_type .. " has no readable maxHealth.baseValue (needed for co-op HP scaling)")
    params.statusSettings = { stats = { maxHealth = { baseValue = base_health * plan.hp_mult } } }
  end
  return params
end

-- Public API (stable)
-- Novy stav sledovania suboja.
function sb2_boss_logic.newWatch()
  return { elapsed = 0, empty = 0, last_frac = nil }
end

-- Public API (stable)
-- Jeden krok sledovania (1 Hz). obs = { exists = bool, frac = number|nil (HP 0..1), players_near = bool }.
-- Vrati nil (pokracuj) alebo vysledok "defeated" | "fled" | "lost" (docs/bosses.md 3.3).
function sb2_boss_logic.step(cfg, w, obs, dt)
  local lim = cfg.limits
  w.elapsed = w.elapsed + dt
  if obs.exists then
    if type(obs.frac) == "number" then w.last_frac = obs.frac end
    if obs.players_near then w.empty = 0 else w.empty = w.empty + dt end
    -- umiera (HP ~ 0): cakame na zmiznutie entity, nezrusime to ako utek
    if w.last_frac ~= nil and w.last_frac <= lim.defeat_health_epsilon then return nil end
    if w.empty >= lim.leash_seconds then return "fled" end
    if w.elapsed >= lim.max_duration_seconds then return "fled" end
    return nil
  end
  if w.last_frac == nil then return "lost" end  -- boss sa nikdy neobjavil: spawn zlyhal
  if w.last_frac <= lim.defeat_health_epsilon then return "defeated" end
  return "fled"  -- zmizol s HP nad prahom (despawn / uvolnenie sektora)
end

-- Public API (stable)
-- Posiela sa hostovi iba defeated/escaped (docs/bosses.md 3.3); fled a lost su iba log.
function sb2_boss_logic.shouldReport(outcome)
  return outcome == "defeated" or outcome == "escaped"
end

-- Public API (stable)
-- Report v1 (docs/bosses.md 3.3) + navrh zaznamu pre denník udalosti `event` (docs/event-log.md 3,
-- typ boss.defeated / boss.escaped, iba skalary). enc = { encounter_id, boss_id, level, players = {mena},
-- system_key? }; clock = herny cas pre dedupe/diagnostiku.
function sb2_boss_logic.buildReport(cfg, enc, outcome, clock)
  sb2_util.require(sb2_boss_logic.shouldReport(outcome), "buildReport: outcome '" .. tostring(outcome) .. "' is not reportable")
  local def = cfg.bosses[enc.boss_id]
  sb2_util.require(def ~= nil, "buildReport: unknown boss " .. tostring(enc.boss_id))
  sb2_util.require(type(enc.encounter_id) == "string" and enc.encounter_id ~= "", "buildReport: encounter_id required")
  local ctx = cfg.contexts[def.kind]
  local names, sub = {}, {}
  for i, n in ipairs(enc.players or {}) do
    if i > cfg.limits.max_participants then break end
    names[#names + 1] = n
    if #sub < 4 then sub[#sub + 1] = "pl:" .. n end
  end
  local report = {
    v = sb2_boss_logic.REPORT_VERSION, report_id = enc.encounter_id, boss_id = enc.boss_id,
    context = { kind = def.kind }, outcome = outcome, level = enc.level, players = names,
    system_key = enc.system_key, reported_clock = clock,
  }
  local etype = outcome == "defeated" and ctx.event_type or "boss.escaped"
  report.event = { t = etype, s = ctx.severity,
    p = { boss = enc.boss_id, level = enc.level, context = def.kind, players = #names }, sub = sub }
  return report
end

-- Public API (stable)
-- Plan odmeny: pool + level + pocet hodov + zaruceny predmety (napr. dragonbone 1-3), deterministicky
-- zo seedu encounter_id (sb2_prng, nie math.random).
function sb2_boss_logic.rewardPlan(cfg, boss_id, level, players, encounter_id)
  local def = cfg.bosses[boss_id]
  sb2_util.require(def ~= nil, "rewardPlan: unknown boss " .. tostring(boss_id))
  local rolls = sb2_boss_logic.rewardRolls(cfg, players)
  local items = {}
  for i, g in ipairs(def.rewards.guaranteed) do
    local rng = sb2_prng.new(sb2_prng.hash(encounter_id, "guaranteed", i, g.item))
    items[#items + 1] = { item = g.item, count = rng:nextInt(g.min, g.max) }
  end
  return { pool = def.rewards.pool, level = level, rolls = rolls, guaranteed = items,
    seed = sb2_prng.hash(encounter_id, "treasure") }
end

-- Public API (stable)
-- Dalsie poradove cislo suboja na svete (stav nil/poskodeny -> 1; poskodeny stav sa tak ci tak nepíše).
function sb2_boss_logic.nextSeq(state)
  return (type(state) == "table" and type(state.seq) == "number" and state.seq or 0) + 1
end

-- Public API (stable)
-- Stav sveta: active = zaznam z activeRecord alebo nil (ziadny suboj). cooldown_until = world.time(), do ktoreho
-- sa dalsi boss neprivola (limits.world_cooldown_minutes; nil = bez cooldownu).
function sb2_boss_logic.makeState(seq, active, cooldown_until)
  return { schema_version = sb2_boss_logic.STATE_SCHEMA, seq = seq, active = active, cooldown_until = cooldown_until }
end

-- Public API (stable)
-- Cooldown sveta po suboji s vysledkom outcome: nil = ziadny (vypnuty config, "lost" = suboj neprebehol).
function sb2_boss_logic.cooldownUntil(cfg, outcome, clock)
  local minutes = cfg.limits.world_cooldown_minutes
  if minutes <= 0 or outcome == "lost" or type(clock) ~= "number" then return nil end
  return clock + minutes * 60
end

-- Public API (stable)
-- Zostavajuce sekundy cooldownu sveta (0 = mozno privolat).
function sb2_boss_logic.cooldownLeft(state, clock)
  if type(state) ~= "table" or type(state.cooldown_until) ~= "number" or type(clock) ~= "number" then return 0 end
  return math.max(0, state.cooldown_until - clock)
end

-- Public API (stable)
-- Bod spawnu: prvy z base, base+1, ... base+search_tiles (hore), kde sa telo bossa (poly relativne k pozicii)
-- nepretina s terenom. collides(poly, pos) -> bool (world.polyCollision). Nic nevyhovuje = nil.
function sb2_boss_logic.findSpawn(poly, base, search_tiles, collides)
  for dy = 0, search_tiles do
    local pos = { base[1], base[2] + dy }
    if not collides(poly, pos) then return pos end
  end
  return nil
end

-- Public API (stable)
function sb2_boss_logic.activeRecord(seq, enc, clock)
  return { encounter_id = enc.encounter_id, boss_id = enc.boss_id, entity_unique_id = enc.entity_unique_id,
    stagehand_unique_id = enc.stagehand_unique_id, context = { kind = "summon" }, level = enc.level,
    hp_mult = enc.hp_mult, players = enc.players, started_clock = clock, seq = seq }
end

-- Public API (stable)
-- Prida report do kruhoveho bufra (stropovane) - kopia. ring = zoznam reportov alebo nil.
function sb2_boss_logic.appendRing(cfg, ring, report)
  local out = {}
  if type(ring) == "table" then for i, r in ipairs(ring) do out[i] = r end end
  out[#out + 1] = report
  while #out > cfg.world.report_ring do table.remove(out, 1) end
  return out
end

_G["sb2_boss_logic"] = sb2_boss_logic
return sb2_boss_logic
