-- mod/scripts/sb2_boss_config.lua
-- Nacitanie a validacia /configs/sb2_bosses.config (docs/bosses.md 4.1): summonovatelni bossovia
-- (Dreadwing, Shockhopper, Bone Dragon). Chybny config = chyba s nazvom pola (no silent failures);
-- boss modul sa potom nespusti, zvysok modu bezi. Cisty modul, ziadne engine API.
-- Used by: sb2_boss_logic, sb2_boss_summon, sb2_boss_encounter
-- Performance: one-time pri init (vysledok je v cache sb2_config)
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
local sb2_config = sb2_load("sb2_config")

local sb2_boss_config = {}

sb2_boss_config.CONFIG_PATH = "/configs/sb2_bosses.config"
sb2_boss_config.SCHEMA_VERSION = 1
sb2_boss_config.MAX_THREAT = 10.4  -- FU terrestrial_worlds.config.patch threatRange maximum (docs/bosses.md 2.3)

-- Internal
local function _req(cond, field, what)
  if not cond then error("[SB2] sb2_bosses.config: " .. field .. " " .. what, 0) end
end

local function _isNum(v) return type(v) == "number" and v == v end
local function _isStr(v) return type(v) == "string" and v ~= "" end

local function _checkNums(tbl, field, names, min)
  _req(type(tbl) == "table", field, "must be an object")
  for _, n in ipairs(names) do
    _req(_isNum(tbl[n]) and tbl[n] >= (min or 0), field .. "." .. n, "must be a number >= " .. tostring(min or 0))
  end
end

local function _checkPair(v, field, positive)
  _req(type(v) == "table" and #v == 2 and _isNum(v[1]) and _isNum(v[2]), field, "must be [x, y] numbers")
  if positive then _req(v[1] > 0 and v[2] > 0, field, "must be positive") end
end

local function _checkStrings(tbl, field)
  _req(type(tbl) == "table", field, "must be a list of strings")
  for i, s in ipairs(tbl) do _req(_isStr(s), field .. "[" .. i .. "]", "must be a non-empty string") end
end

-- Internal: jeden boss
local function _validateBoss(id, b, contexts)
  local f = "bosses." .. id
  _req(type(b) == "table", f, "must be an object")
  _req(b.enabled == true or b.enabled == false, f .. ".enabled", "must be boolean")
  _req(b.kind == "summon", f .. ".kind", "unknown kind '" .. tostring(b.kind) .. "' (only 'summon' in v0.5)")
  _req(contexts[b.kind] ~= nil, "contexts." .. tostring(b.kind), "missing")
  _req(_isStr(b.monster_type), f .. ".monster_type", "must be a non-empty string")
  _req(_isStr(b.name_key), f .. ".name_key", "must be an i18n key")
  _req(_isStr(b.summon_object), f .. ".summon_object", "must be a non-empty string")
  _req(type(b.level) == "table" and b.level.source == "world_threat", f .. ".level.source", "must be 'world_threat'")
  _req(_isNum(b.level.min) and _isNum(b.level.max), f .. ".level", "min and max must be numbers")
  _req(b.level.min >= 0 and b.level.min <= b.level.max, f .. ".level", "needs 0 <= min <= max")
  _req(b.level.max <= sb2_boss_config.MAX_THREAT, f .. ".level.max", "must be <= " .. sb2_boss_config.MAX_THREAT)
  _checkPair(b.spawn_offset, f .. ".spawn_offset", false)
  _checkPair(b.clearance, f .. ".clearance", true)
  _req(b.start_projectile == nil or _isStr(b.start_projectile), f .. ".start_projectile", "must be a string")
  _req(type(b.spawn_overrides) == "table", f .. ".spawn_overrides", "must be an object (may be empty)")
  _req(b.spawn_overrides.level == nil and b.spawn_overrides.uniqueId == nil, f .. ".spawn_overrides",
    "must not set level/uniqueId (the encounter owns them)")
  _req(type(b.support_stagehands) == "table", f .. ".support_stagehands", "must be a list")
  for i, s in ipairs(b.support_stagehands) do
    local sf = f .. ".support_stagehands[" .. i .. "]"
    _req(type(s) == "table" and s.type == "marker", sf .. ".type", "must be 'marker'")
    _req(_isStr(s.unique_id), sf .. ".unique_id", "must be a non-empty string")
    _checkPair(s.offset, sf .. ".offset", false)
  end
  _checkStrings(b.music, f .. ".music")
  _req(type(b.rewards) == "table" and _isStr(b.rewards.pool), f .. ".rewards.pool", "must be a treasure pool name")
  _req(type(b.rewards.guaranteed) == "table", f .. ".rewards.guaranteed", "must be a list")
  for i, g in ipairs(b.rewards.guaranteed) do
    local gf = f .. ".rewards.guaranteed[" .. i .. "]"
    _req(type(g) == "table" and _isStr(g.item), gf .. ".item", "must be an item name")
    _req(_isNum(g.min) and _isNum(g.max) and g.min >= 1 and g.min <= g.max and g.min == math.floor(g.min)
      and g.max == math.floor(g.max), gf, "needs integer 1 <= min <= max")
  end
  _req(b.destroys_blocks == true or b.destroys_blocks == false, f .. ".destroys_blocks", "must be boolean")
  _req(b.despawn_on_flee == true or b.despawn_on_flee == false, f .. ".despawn_on_flee", "must be boolean")
end

-- Public API (stable)
-- Validuje cely config; pri chybe error s nazvom pola. Vrati cfg.
function sb2_boss_config.validate(cfg)
  _req(type(cfg) == "table", "config", "must be an object")
  _req(cfg.schema_version == sb2_boss_config.SCHEMA_VERSION, "schema_version",
    "must be " .. sb2_boss_config.SCHEMA_VERSION .. ", got " .. tostring(cfg.schema_version))
  _req(cfg.enabled == true or cfg.enabled == false, "enabled", "must be boolean")
  _checkNums(cfg.limits, "limits", { "max_active_per_world", "monitor_interval_seconds", "arena_radius", "leash_radius",
    "leash_seconds", "max_duration_seconds", "colony_guard_radius", "defeat_health_epsilon", "confirm_window_seconds",
    "language_wait_seconds", "world_cooldown_minutes", "spawn_search_tiles", "max_participants" })
  _req(cfg.limits.spawn_search_tiles == math.floor(cfg.limits.spawn_search_tiles), "limits.spawn_search_tiles",
    "must be a whole number")
  _req(cfg.limits.monitor_interval_seconds > 0, "limits.monitor_interval_seconds", "must be > 0")
  _req(cfg.limits.max_active_per_world == 1, "limits.max_active_per_world", "only 1 is supported in v0.5")
  _req(cfg.limits.leash_radius >= cfg.limits.arena_radius, "limits.leash_radius", "must be >= arena_radius")
  _req(cfg.limits.defeat_health_epsilon < 1, "limits.defeat_health_epsilon", "must be < 1")
  _checkNums(cfg.coop, "coop", { "hp_per_extra_player", "max_players_counted", "max_reward_rolls" })
  _req(cfg.coop.max_players_counted >= 1 and cfg.coop.max_reward_rolls >= 1, "coop", "max_* must be >= 1")
  local w = cfg.world
  _req(type(w) == "table", "world", "must be an object")
  for _, n in ipairs({ "state_property", "report_ring_property", "world_id_property", "no_combat_property" }) do
    _req(_isStr(w[n]), "world." .. n, "must be a non-empty string")
  end
  _req(_isNum(w.report_ring) and w.report_ring >= 1, "world.report_ring", "must be >= 1")
  _checkStrings(w.sky_collision_kinds, "world.sky_collision_kinds")
  _checkStrings(w.colony_object_names, "world.colony_object_names")
  local m = cfg.messages
  _req(type(m) == "table", "messages", "must be an object")
  for _, n in ipairs({ "language", "radio", "music", "report" }) do _req(_isStr(m[n]), "messages." .. n, "must be a non-empty string") end
  local e = cfg.encounter
  _req(type(e) == "table", "encounter", "must be an object")
  for _, n in ipairs({ "stagehand_type", "marker_type", "marker_die_message", "despawn_effect", "death_message" }) do _req(_isStr(e[n]), "encounter." .. n, "must be a non-empty string") end
  _checkPair(e.start_projectile_offset, "encounter.start_projectile_offset", false)
  _req(type(cfg.contexts) == "table", "contexts", "must be an object")
  for k, c in pairs(cfg.contexts) do
    _req(type(c) == "table" and _isNum(c.severity) and _isStr(c.event_type), "contexts." .. tostring(k), "needs severity and event_type")
  end
  _req(type(cfg.bosses) == "table" and next(cfg.bosses) ~= nil, "bosses", "must be a non-empty object")
  for _, id in ipairs(sb2_util.sortedKeys(cfg.bosses)) do _validateBoss(id, cfg.bosses[id], cfg.contexts) end
  return cfg
end

-- Public API (stable)
-- Nacita a validuje config (cache v sb2_config; validacia sa opakuje len pri prvom volani).
local validated = nil
function sb2_boss_config.load()
  if validated == nil then validated = sb2_boss_config.validate(sb2_config.load(sb2_boss_config.CONFIG_PATH)) end
  return validated
end

-- Public API (stable)
-- Definicia bossa alebo nil. Zoznam zoradeny podla id: sb2_boss_config.bossIds(cfg).
function sb2_boss_config.boss(cfg, id)
  return cfg.bosses[id]
end

function sb2_boss_config.bossIds(cfg)
  return sb2_util.sortedKeys(cfg.bosses)
end

-- Public API (stable)
-- Pre testy: zabudne cache validacie.
function sb2_boss_config.reset()
  validated = nil
end

_G["sb2_boss_config"] = sb2_boss_config
return sb2_boss_config
