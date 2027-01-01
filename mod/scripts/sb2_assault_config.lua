-- mod/scripts/sb2_assault_config.lua
-- Config utoku na stanicu (docs/station-assault.md 8.1): nacitanie a validacia. Chyba = utoky vypnute s jasnou
-- spravou (fail-closed), zvysok modu bezi.
-- Used by: sb2_assault_host, sb2_assault_world_main, testy
-- Performance: raz pri starte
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
local sb2_asl_field = sb2_load("sb2_asl_field")

local sb2_assault_config = {}

sb2_assault_config.PATH = "/configs/sb2_assault.config"

local function _fail(field, why) error("sb2_assault.config: " .. field .. " " .. why, 0) end
local function _num(v) return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge end

-- Internal: cislo v rozsahu
local function _range(tbl, name, lo, hi, where)
  local v = type(tbl) == "table" and tbl[name] or nil
  if not _num(v) or (lo ~= nil and v < lo) or (hi ~= nil and v > hi) then
    _fail(where .. "." .. name, "must be a number" .. (lo and (" >= " .. lo) or "") .. (hi and (" <= " .. hi) or ""))
  end
  return v
end

local function _obj(tbl, name, where)
  if type(tbl[name]) ~= "table" then _fail(where .. name, "must be an object") end
  return tbl[name]
end

local function _strings(list, where)
  if type(list) ~= "table" then _fail(where, "must be a list of strings") end
  for i = 1, #list do
    if type(list[i]) ~= "string" or list[i] == "" then _fail(where, "must be a list of non-empty strings") end
  end
end

-- Public API (stable)
-- Overi config; vyhodi chybu s menom pola (bez traceback prefixu). Vrati cfg.
function sb2_assault_config.validate(cfg)
  if type(cfg) ~= "table" then _fail("root", "must be an object") end
  if cfg.schema_version ~= 1 then _fail("schema_version", "must be 1") end
  if type(cfg.enabled) ~= "boolean" then _fail("enabled", "must be a boolean") end
  local pre = _obj(cfg, "preconditions", "")
  _strings(pre.untakeable_tags, "preconditions.untakeable_tags")
  _strings(pre.untakeable, "preconditions.untakeable")
  if type(pre.home_capital_min_tier) ~= "string" then _fail("preconditions.home_capital_min_tier", "must be a tier id") end
  _range(pre, "min_days_between_assaults", 0, 365, "preconditions")
  _range(pre, "max_active_assaults", 1, 1, "preconditions")
  local scd = _obj(pre, "station_cooldown_days", "preconditions.")
  for _, k in ipairs({ "won", "lost", "retreat" }) do _range(scd, k, 0, 365, "preconditions.station_cooldown_days") end
  _range(pre, "faction_cooldown_days", 0, 365, "preconditions")
  _range(pre, "hostile_rep_max", -1000, 0, "preconditions")
  _range(pre, "seq_tolerance_d", 0, 100, "preconditions")
  local wd = _obj(cfg, "war_declaration", "")
  _range(wd, "grievance_min", 0, 1, "war_declaration")
  _range(wd, "rep_set", -1000, 0, "war_declaration")
  _range(wd, "neighbour_grievance", 0, 1, "war_declaration")
  local d = _obj(cfg, "defence", "")
  for _, k in ipairs({ "base", "per_tier", "per_influence", "per_aggression", "blockade_per_day", "gang_base",
      "gang_per_strength", "gang_share" }) do _range(d, k, 0, 100, "defence") end
  for _, k in ipairs({ "capital_mult", "war_mult", "emboldened_mult" }) do
    if not _num(d[k]) or d[k] <= 0 then _fail("defence." .. k, "must be > 0") end
  end
  _range(d, "blockade_floor", 0.01, 1, "defence")
  _range(d, "emboldened_days", 0, 365, "defence")
  for role, m in pairs(_obj(d, "role_mult", "defence.")) do
    if type(role) ~= "string" or not _num(m) or m <= 0 then _fail("defence.role_mult", "values must be > 0") end
  end
  local b = _obj(cfg, "battle", "")
  for _, k in ipairs({ "briefing_seconds", "waves_per_d", "waves_base", "budget_base", "budget_per_d", "coop_scale",
      "wave_interval_seconds", "next_wave_alive_ratio", "spawn_interval_seconds", "point_radius", "point_garrison_base",
      "hold_base_seconds", "hold_per_tier_seconds", "hold_decay_ratio", "time_base_seconds", "time_per_tier_seconds",
      "commander_min_d", "rejoin_grace_seconds", "heartbeat_seconds", "heartbeat_timeout", "sync_seconds",
      "min_presence_seconds", "gang_wave_share", "prepare_timeout_seconds", "resume_countdown_seconds", "hud_seconds",
      "alive_cap", "alive_cap_per_player" }) do
    _range(b, k, 0, 100000, "battle")
  end
  _range(b, "waves_min", 1, 6, "battle")
  _range(b, "waves_max", b.waves_min, 6, "battle")
  _range(b, "alive_cap_max", 1, 24, "battle")
  _range(b, "join_close_hold", 0, 1, "battle")
  _range(b, "last_wave_hold", 0, 1, "battle")
  if b.hold_base_seconds < 1 then _fail("battle.hold_base_seconds", "must be >= 1") end
  if b.sync_seconds <= 0 or b.hud_seconds <= 0 then _fail("battle.sync_seconds/hud_seconds", "must be > 0") end
  local f = _obj(cfg, "field", "")
  if f.mode ~= "station_first" and f.mode ~= "instance_only" then _fail("field.mode", "must be station_first or instance_only") end
  _strings(f.instance_only, "field.instance_only")
  _strings(f.point_candidates, "field.point_candidates")
  if _range(f, "countdown_seconds", 20, 600, "field") < 20 then _fail("field.countdown_seconds", "must be >= 20") end
  _range(f, "countdown_participants_only_seconds", 5, f.countdown_seconds, "field")
  _range(f, "expel_seconds", 0, 600, "field")
  _range(f, "point_min_standing", 0, 1000, "field")
  _range(f, "point_search_cells", 0, 100, "field")
  _range(f, "object_query_radius", 1, 10000, "field")
  _range(f, "world_query_radius", 1, 100000, "field")
  _range(f, "region_wait_seconds", 0, 120, "field")
  local ok, err = pcall(sb2_asl_field.validateScan, _obj(f, "scan", "field."))
  if not ok then _fail("field.scan", tostring(err)) end
  _range(f.scan, "ttl_days", 1, 3650, "field.scan")
  _range(f.scan, "units_per_tick", 1, 100000, "field.scan")
  local ss = _obj(f, "spawn_sight", "field.")
  _range(ss, "min_player_distance", 0, 1000, "field.spawn_sight")
  _range(ss, "hard_min_distance", 0, ss.min_player_distance, "field.spawn_sight")
  local dm = _obj(f, "dormancy", "field.")
  if dm.fallback ~= "instance" and dm.fallback ~= "invulnerable" then _fail("field.dormancy.fallback", "must be instance or invulnerable") end
  if type(dm.required) ~= "boolean" then _fail("field.dormancy.required", "must be a boolean") end
  _range(dm, "wake_margin_seconds", 1, 3600, "field.dormancy")
  _range(dm, "snapshot_seconds", 0, 60, "field.dormancy")
  _strings(dm.keep_types, "field.dormancy.keep_types")
  _strings(dm.despawn_types, "field.dormancy.despawn_types")
  _strings(dm.keep_prefixes, "field.dormancy.keep_prefixes")
  -- frakcne stráže a uradnik (sb2_presence) sa neuspia, prejdu k obrancom (station-assault.md 3.2)
  _strings(dm.enlist_types, "field.dormancy.enlist_types")
  _range(dm, "refresh_seconds", 10, 1200, "field.dormancy")
  _range(dm, "sweep_seconds", 1, 120, "field.dormancy")
  _range(dm, "init_compare_delay_seconds", 0, 600, "field.dormancy")
  local bk = _obj(f, "backup", "field.")
  if type(bk.required) ~= "boolean" then _fail("field.backup.required", "must be a boolean") end
  _range(bk, "timeout_seconds", 1, 600, "field.backup")
  _range(bk, "keep", 1, 50, "field.backup")
  _range(bk, "max_mb", 1, 100000, "field.backup")
  local n = _obj(cfg, "npcs", "")
  _strings(n.roles, "npcs.roles")
  if #n.roles == 0 then _fail("npcs.roles", "must not be empty") end
  for _, r in ipairs(n.roles) do
    if not _num(n.role_weights[r]) or n.role_weights[r] <= 0 then _fail("npcs.role_weights." .. r, "must be > 0") end
  end
  for _, k in ipairs({ "type_prefix", "commander", "merc", "fallback_species" }) do
    if type(n[k]) ~= "string" or n[k] == "" then _fail("npcs." .. k, "must be a non-empty string") end
  end
  _obj(n, "equipment", "npcs.")
  for _, k in ipairs({ "guard", "official" }) do _range(_obj(n, "health_mult", "npcs."), k, 0.1, 10, "npcs.health_mult") end
  local c = _obj(cfg, "cost", "")
  _range(c, "px_per_tier", 0, 1e7, "cost")
  _range(c, "merc_px", 0, 1e7, "cost")
  _range(c, "merc_max", 0, 4, "cost")
  _range(c, "merc_s", 0, 100, "cost")
  local a = _obj(cfg, "abstract", "")
  _range(a, "hold_weight", 0, 100, "abstract")
  if not _num(a.k) or a.k <= 0 then _fail("abstract.k", "must be > 0") end
  _range(a, "p_min", 0, 1, "abstract")
  _range(a, "p_max", a.p_min, 1, "abstract")
  local o = _obj(cfg, "outcome", "")
  _range(o, "seize_share", 0, 0.8, "outcome")
  for _, k in ipairs({ "rep_won", "rep_lost", "rep_retreat" }) do _range(o, k, -1000, 0, "outcome") end
  local bp = _obj(o, "battle_price", "outcome.")
  for _, k in ipairs({ "won", "lost" }) do
    local p = bp[k]
    if type(p) ~= "table" or not _num(p[1]) or not _num(p[2]) or p[1] < 0 or p[2] < 1 then
      _fail("outcome.battle_price." .. k, "must be [magnitude, days >= 1]")
    end
  end
  for _, k in ipairs({ "lost", "retreat" }) do
    local t = _obj(o, k, "outcome.")
    _range(t, "aggression", 0, 5, "outcome." .. k)
    _range(t, "co_influence", -1, 0, "outcome." .. k)
    _range(t, "grievance", 0, 1, "outcome." .. k)
  end
  _range(o.lost, "owner_influence", 0, 1, "outcome.lost")
  _range(o, "capital_aggression", 0, 5, "outcome")
  local oc = _obj(cfg, "occupation", "")
  for _, k in ipairs({ "u_base", "u_per_influence", "u_capital", "unrest_end", "decay", "per_garrison", "guard_ok",
      "per_co_influence", "co_war", "blockade", "per_tariff_step", "hired_gang", "garrison_px_per_tier",
      "occupation_influence_per_level", "occupation_influence_cap", "unrest_price_min", "unrest_price",
      "revolt_min", "revolt_div", "revolt_garrison_s", "revolt_owner_influence" }) do
    _range(oc, k, 0, 100000, "occupation")
  end
  _range(oc, "garrison_max", 0, 3, "occupation")
  _range(oc, "revolt_p_max", 0, 0.5, "occupation")
  _range(oc, "revolt_crushed_u", -100, 0, "occupation")
  _range(oc, "revolt_co_influence", -1, 0, "occupation")
  if oc.revolt_div <= 0 then _fail("occupation.revolt_div", "must be > 0") end
  local co = _obj(cfg, "counter", "")
  if type(co.enabled) ~= "boolean" then _fail("counter.enabled", "must be a boolean") end
  local r = _obj(cfg, "reactions", "")
  for _, k in ipairs({ "none", "aggressor", "defender", "trader", "isolationist", "opportunist" }) do
    _range(_obj(r, "enemy_rep", "reactions."), k, -1000, 1000, "reactions.enemy_rep")
    _range(_obj(r, "neighbour_grievance", "reactions."), k, 0, 1, "reactions.neighbour_grievance")
  end
  _range(r, "enemy_grievance", -1, 0, "reactions")
  _range(r, "fear_ratio_mult", 0, 1, "reactions")
  _range(r, "fear_days", 0, 365, "reactions")
  _range(r, "trader_tariff_grievance", 0, 1, "reactions")
  _range(r, "max_reaction_events", 1, 20, "reactions")
  local ad = _obj(cfg, "admin", "")
  _range(ad, "test_hold_seconds", 1, 3600, "admin")
  _range(ad, "test_countdown_seconds", 1, 600, "admin")
  _range(ad, "test_time_limit_seconds", 10, 36000, "admin")
  local l = _obj(cfg, "limits", "")
  for _, k in ipairs({ "state_max_bytes", "history", "u_log_days", "op_ring", "results_seen", "max_events_per_day" }) do
    _range(l, k, 1, 1e7, "limits")
  end
  return cfg
end

-- Public API (stable): nacita a overi config (vyhodi chybu)
function sb2_assault_config.load()
  return sb2_assault_config.validate(sb2_config.load(sb2_assault_config.PATH))
end

-- Public API (stable)
-- Cely config ako kopia s admin testovacim rezimom (kratsie drzanie, odpocet a limit). Iba pre testy a admin.
function sb2_assault_config.withTest(cfg)
  local c = sb2_util.deepCopy(cfg)
  c.field.countdown_seconds = c.admin.test_countdown_seconds
  c.field.countdown_participants_only_seconds = c.admin.test_countdown_seconds
  c.battle.briefing_seconds = math.min(c.battle.briefing_seconds, 5)
  return c
end

_G["sb2_assault_config"] = sb2_assault_config
return sb2_assault_config
