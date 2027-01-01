-- mod/scripts/sb2_orbital_config.lua
-- Nacitanie a validacia `sb2_orbital.config` (docs/orbital-events.md 11.1), vratane podmienky okna 6.1.
-- Chyba pomenuje pole (no silent failures); volajuci pri chybe vypne iba orbitalne udalosti.
-- Used by: sb2_orbital_host, sb2_oe_probe (sekcia probes), testy
-- Performance: one-time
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

local sb2_orbital_config = {}

sb2_orbital_config.CONFIG_PATH = "/configs/sb2_orbital.config"
sb2_orbital_config.DEFAULT_DAY_SECONDS = 1800

-- druh -> skupina stropov (limits.max_open) a rozpocet sceny (scene.budget_seconds)
sb2_orbital_config.GROUP = { wreck_convoy = "wreck", wreck_battle = "wreck", wreck_fleet = "wreck",
  rescue_convoy = "rescue", rescue_outpost = "rescue", anomaly = "anomaly" }
sb2_orbital_config.BUDGET = { wreck = "salvage", rescue = "rescue", anomaly = "anomaly" }

local function _req(ok, what) sb2_util.require(ok, "orbital config: " .. what) end
local function _num(v, min, max) return type(v) == "number" and v == v and v >= min and (max == nil or v <= max) end
local function _int(v, min) return _num(v, min) and v == math.floor(v) end
local function _obj(t, k, where)
  _req(type(t[k]) == "table", "'" .. where .. k .. "' must be an object")
  return t[k]
end
local function _field(t, k, min, max, where)
  _req(_num(t[k], min, max), "'" .. where .. "." .. k .. "' must be a number >= " .. min .. (max and (" and <= " .. max) or ""))
end
local function _range(v, where, min)
  _req(type(v) == "table" and #v == 2 and _int(v[1], min) and _int(v[2], min) and v[1] <= v[2],
    "'" .. where .. "' must be [low, high] integers >= " .. min .. " with low <= high")
end

-- Internal: zoznam itemov; chybajuce vypadnu s upozornenim, prazdny vysledok = chyba (16)
local function _items(list, where, exists, warnings)
  _req(type(list) == "table" and #list > 0, "'" .. where .. "' must be a non-empty item list")
  local out = {}
  for i = 1, #list do
    local name = list[i]
    _req(type(name) == "string" and name ~= "", "'" .. where .. "' must contain item names")
    if exists == nil or exists(name) then out[#out + 1] = name
    else warnings[#warnings + 1] = "item '" .. name .. "' of '" .. where .. "' does not exist, dropped" end
  end
  _req(#out > 0, "'" .. where .. "' has no existing item")
  return out
end

-- Public API (stable)
-- Overi config (vrati kopiu bez chybajucich itemov) a zoznam upozorneni. opts = { item_exists = fn(name) -> bool,
-- day_seconds = number }. Vyhodi chybu s menom pola.
function sb2_orbital_config.validate(raw, opts)
  opts = opts or {}
  local day_seconds = opts.day_seconds or sb2_orbital_config.DEFAULT_DAY_SECONDS
  _req(type(raw) == "table" and raw.schema_version == 1, "schema_version must be 1")
  local cfg = sb2_util.deepCopy(raw)
  local warnings = {}
  _req(type(cfg.enabled) == "boolean", "'enabled' must be a boolean")
  _req(type(cfg.auto_spawn) == "boolean", "'auto_spawn' must be a boolean")

  local scene = _obj(cfg, "scene", "")
  local budgets = _obj(scene, "budget_seconds", "scene.")
  for _, k in ipairs({ "rescue", "salvage", "anomaly" }) do _field(budgets, k, 1, nil, "scene.budget_seconds") end
  _field(scene, "rejoin_grace_seconds", 0, nil, "scene")
  _field(scene, "safety_seconds", 0, nil, "scene")

  local scenarios = _obj(cfg, "scenarios", "")
  for _, id in ipairs(sb2_util.sortedKeys(scenarios)) do
    local s = scenarios[id]
    _req(type(s) == "table" and type(s.template) == "string" and s.template ~= "" and s.mode == "hazard",
      "'scenarios." .. id .. "' needs a template and mode \"hazard\"")
  end

  local kinds = _obj(cfg, "kinds", "")
  for _, name in ipairs(sb2_util.sortedKeys(kinds)) do
    local k, where = kinds[name], "kinds." .. name
    local group = sb2_orbital_config.GROUP[name]
    _req(group ~= nil, "unknown kind '" .. name .. "'")
    _req(type(k) == "table" and type(k.enabled) == "boolean", "'" .. where .. ".enabled' must be a boolean")
    _req(_num(k.priority, 0), "'" .. where .. ".priority' must be a number >= 0")
    _req(_int(k.window_days, 1), "'" .. where .. ".window_days' must be an integer >= 1")
    -- 6.1: join_close = due - (rozpocet + grace + safety) musi lezat po vzniku
    local need = budgets[sb2_orbital_config.BUDGET[group]] + scene.rejoin_grace_seconds + scene.safety_seconds
    _req(k.window_days * day_seconds >= need, "'" .. where .. ".window_days' is shorter than scene budget + grace + safety ("
      .. need .. " s)")
    if name ~= "anomaly" then
      _req(type(scenarios[k.scenario]) == "table", "'" .. where .. ".scenario' is not in 'scenarios'")
    end
    if group == "wreck" then _field(k, "decay_per_day", 0, 1, where) end
    if group == "rescue" then _range(k.survivors, where .. ".survivors", 1) end
    if name == "wreck_convoy" then _field(k, "p_spawn", 0, 1, where); _field(k, "cargo_survival", 0, 1, where)
    elseif name == "wreck_battle" then _field(k, "p_per_day", 0, 1, where); _field(k, "min_war_days", 0, nil, where)
    elseif name == "rescue_convoy" then _field(k, "p_max", 0, 1, where)
    elseif name == "rescue_outpost" then
      _field(k, "p_per_day", 0, 1, where); _field(k, "max_availability", 0, 1, where); _field(k, "min_days", 1, nil, where)
    elseif name == "anomaly" then
      _field(k, "p_base", 0, 1, where)
      _req(type(k.subtypes) == "table" and next(k.subtypes) ~= nil, "'" .. where .. ".subtypes' must be a non-empty object")
      for _, sub in ipairs(sb2_util.sortedKeys(k.subtypes)) do
        local s, sw = k.subtypes[sub], where .. ".subtypes." .. sub
        _req(type(s) == "table" and _num(s.weight, 0) and s.weight > 0, "'" .. sw .. ".weight' must be a number > 0")
        _req(type(scenarios[s.scenario]) == "table", "'" .. sw .. ".scenario' is not in 'scenarios'")
      end
    end
  end
  for name in pairs(sb2_orbital_config.GROUP) do _req(type(kinds[name]) == "table", "'kinds." .. name .. "' missing") end

  local ds = _obj(cfg, "disabled_sources", "")
  _field(_obj(ds, "fuel_shortage", "disabled_sources."), "p", 0, 1, "disabled_sources.fuel_shortage")
  _field(ds.fuel_shortage, "below", 0.01, 1, "disabled_sources.fuel_shortage")
  _field(_obj(ds, "war", "disabled_sources."), "p", 0, 1, "disabled_sources.war")
  _field(_obj(ds, "gang", "disabled_sources."), "p_per_strength", 0, 1, "disabled_sources.gang")
  _field(_obj(ds, "anomaly", "disabled_sources."), "p", 0, 1, "disabled_sources.anomaly")

  local l = _obj(cfg, "limits", "")
  for _, k in ipairs({ "max_new_per_day", "max_new_rescue_per_day", "per_system_open", "system_cooldown_days",
      "keep_closed", "notable_cargo_items" }) do
    _req(_int(l[k], 0), "'limits." .. k .. "' must be an integer >= 0")
  end
  _req(_int(l.state_max_bytes, 1024), "'limits.state_max_bytes' must be an integer >= 1024")
  local mo = _obj(l, "max_open", "limits.")
  for _, k in ipairs({ "wreck", "rescue", "anomaly" }) do _req(_int(mo[k], 0), "'limits.max_open." .. k .. "' must be an integer >= 0") end

  local decay = _obj(cfg, "decay", "")
  _field(decay, "survivor_decay", 0, 1, "decay"); _field(decay, "timer_decay", 0, 1, "decay")
  _req(_int(decay.min_survivors, 0), "'decay.min_survivors' must be an integer >= 0")

  local surv = _obj(cfg, "survivors", "")
  _field(surv, "injured_share", 0, 1, "survivors")
  surv.medical_items = _items(surv.medical_items, "survivors.medical_items", opts.item_exists, warnings)

  local salv = _obj(cfg, "salvage", "")
  _range(salv.nodes, "salvage.nodes", 1)
  local parts = _obj(salv, "parts_by_tier", "salvage.")
  _req(type(parts["1"]) == "table", "'salvage.parts_by_tier.1' missing")
  for _, t in ipairs(sb2_util.sortedKeys(parts)) do
    parts[t] = _items(parts[t], "salvage.parts_by_tier." .. t, opts.item_exists, warnings)
  end
  local war = _obj(salv, "war_material_by_tier", "salvage.")
  for _, t in ipairs(sb2_util.sortedKeys(war)) do
    war[t] = _items(war[t], "salvage.war_material_by_tier." .. t, opts.item_exists, warnings)
  end
  _req(type(salv.sample_cargo) == "table" and next(salv.sample_cargo) ~= nil, "'salvage.sample_cargo' must be a non-empty object")

  local p = _obj(cfg, "probes", "")
  for _, k in ipairs({ "item", "currency", "npc_type", "npc_species" }) do
    _req(type(p[k]) == "string" and p[k] ~= "", "'probes." .. k .. "' must be a string")
  end
  for _, k in ipairs({ "item_count", "currency_amount", "air_hold_seconds", "tool_wait_seconds", "npc_wait_seconds", "sample_step" }) do
    _req(_int(p[k], 1), "'probes." .. k .. "' must be an integer >= 1")
  end
  _req(type(p.sample_half) == "table" and _int(p.sample_half[1], 1) and _int(p.sample_half[2], 1),
    "'probes.sample_half' must be [half width, half height] integers >= 1")
  return cfg, warnings
end

-- Public API (stable): nacita config z assetov a overi ho
function sb2_orbital_config.load(opts)
  return sb2_orbital_config.validate(sb2_config.load(sb2_orbital_config.CONFIG_PATH), opts)
end

_G["sb2_orbital_config"] = sb2_orbital_config
return sb2_orbital_config
