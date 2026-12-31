-- mod/scripts/sb2_contraband.lua
-- Kontraband (docs/smuggling.md 3, 13): nacitanie a validacia sb2_contraband.config + sb2_smuggling.config,
-- pravidla platne pre frakciu (staticke zoznamy + vojnovy rezim) a zhoda riadku manifestu. Ciste, ziadne engine API.
-- Used by: sb2_smuggling_host, sb2_customs_client, sb2_customs_info, sb2_merchant_glue, testy
-- Performance: cold path (raz za prichod / otvorenie panelu)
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

local sb2_contraband = {}

sb2_contraband.PATH = "/configs/sb2_contraband.config"
sb2_contraband.SMUGGLING_PATH = "/configs/sb2_smuggling.config"
sb2_contraband.TIERS = { "nemesis", "hostile", "suspect", "neutral", "trusted", "honored", "ally" }
local CATEGORIES = { ore = true, food = true, fuel = true, refined_metal = true, medicine = true, advanced_component = true }
local MATCH_FIELDS = { "items", "currencies", "tags", "categories", "exempt_rarities" }

-- Public API (stable): poradie urovne reputacie (1 = nemesis) alebo nil
function sb2_contraband.tierRank(tier)
  for i = 1, #sb2_contraband.TIERS do
    if sb2_contraband.TIERS[i] == tier then return i end
  end
  return nil
end

local function R(cond, file, field, why) sb2_util.require(cond, file .. ": '" .. field .. "' " .. why) end
local function _num(v) return type(v) == "number" and v == v and v > -1e12 and v < 1e12 end
local function _prob(v) return _num(v) and v >= 0 and v <= 1 end

local function _strings(v)
  if not sb2_util.isSequence(v) then return false end
  for i = 1, #v do
    if type(v[i]) ~= "string" or v[i] == "" then return false end
  end
  return true
end

local function _rule(file, field, rule)
  R(type(rule) == "table" and type(rule.reason) == "string", file, field .. ".reason", "must be an i18n key")
  for _, f in ipairs(MATCH_FIELDS) do
    if rule[f] ~= nil then R(_strings(rule[f]), file, field .. "." .. f, "must be a list of strings") end
  end
  for _, c in ipairs(rule.categories or {}) do
    R(CATEGORIES[c] == true, file, field .. ".categories", "has unknown category " .. c)
  end
end

-- Public API (stable): sb2_contraband.config, chyba = error s nazvom pola
function sb2_contraband.validate(cfg)
  local F = "sb2_contraband.config"
  R(type(cfg) == "table" and cfg.schema_version == 1, F, "schema_version", "must be 1")
  R(type(cfg.lists) == "table", F, "lists", "must be a table")
  for id, list in pairs(cfg.lists) do _rule(F, "lists." .. tostring(id), list) end
  local function refs(v, field)
    R(_strings(v), F, field, "must be a list of @list references")
    for i = 1, #v do
      R(v[i]:sub(1, 1) == "@" and cfg.lists[v[i]:sub(2)] ~= nil, F, field, "has unknown list " .. v[i])
    end
  end
  refs(cfg.default_rules, "default_rules")
  R(type(cfg.factions) == "table", F, "factions", "must be a table")
  for fid, f in pairs(cfg.factions) do
    local field = "factions." .. tostring(fid)
    R(type(f) == "table", F, field, "must be a table")
    if f.rules ~= nil then refs(f.rules, field .. ".rules") end
    if f.customs ~= nil then
      R(type(f.customs) == "table" and _prob(f.customs.base), F, field .. ".customs.base", "must be in 0..1")
    end
  end
  R(type(cfg.currency_prices) == "table", F, "currency_prices", "must be a table")
  for name, v in pairs(cfg.currency_prices) do
    R(_num(v) and v >= 0, F, "currency_prices." .. tostring(name), "must be >= 0")
  end
  R(type(cfg.dynamic) == "table", F, "dynamic", "must be a table")
  local w = cfg.dynamic.war_regime
  if w ~= nil then
    R(type(w.enabled) == "boolean", F, "dynamic.war_regime.enabled", "must be a boolean")
    _rule(F, "dynamic.war_regime", w)
    R(sb2_contraband.tierRank(w.exempt_min_tier) ~= nil, F, "dynamic.war_regime.exempt_min_tier", "is not a known tier")
  end
  return true
end

-- Public API (stable): sb2_smuggling.config
function sb2_contraband.validateSmuggling(cfg)
  local F = "sb2_smuggling.config"
  R(type(cfg) == "table" and cfg.schema_version == 1, F, "schema_version", "must be 1")
  R(type(cfg.enabled) == "boolean", F, "enabled", "must be a boolean")
  local c = cfg.customs
  R(type(c) == "table", F, "customs", "is required")
  for _, k in ipairs({ "base", "p_min", "p_max", "fine_pct", "fine_pct_regime" }) do R(_prob(c[k]), F, "customs." .. k, "must be in 0..1") end
  R(c.p_min <= c.p_max, F, "customs.p_min", "must not exceed p_max")
  for _, k in ipairs({ "war_mod", "blockade_mod", "marked_mod", "corruption_per_strength" }) do
    R(_num(c[k]) and c[k] >= -1 and c[k] <= 1, F, "customs." .. k, "must be in -1..1")
  end
  for _, k in ipairs({ "fine_min", "ban_days", "pending_ttl_seconds", "reply_timeout_seconds", "pane_reopen_seconds" }) do
    R(_num(c[k]) and c[k] >= 0, F, "customs." .. k, "must be >= 0")
  end
  R(_num(c.debt_px_per_point) and c.debt_px_per_point > 0, F, "customs.debt_px_per_point", "must be > 0")
  local function tiers(map, field)
    R(type(map) == "table", F, field, "must be a map tier -> number")
    for id, v in pairs(map) do
      R(sb2_contraband.tierRank(id) ~= nil, F, field .. "." .. tostring(id), "is not a known tier")
      R(_num(v), F, field .. "." .. tostring(id), "must be a number")
    end
  end
  tiers(c.tier_mod, "customs.tier_mod")
  local b = c.bribe
  R(type(b) == "table", F, "customs.bribe", "is required")
  for _, k in ipairs({ "pct", "min", "base", "fail_fine_mult", "min_p", "max_p", "corruption_per_strength", "value_step_px", "value_step_malus" }) do
    R(_num(b[k]) and b[k] >= 0, F, "customs.bribe." .. k, "must be >= 0")
  end
  R(b.min_p <= b.max_p and b.max_p <= 1, F, "customs.bribe.min_p/max_p", "must be 0 <= min_p <= max_p <= 1")
  R(b.value_step_px > 0, F, "customs.bribe.value_step_px", "must be > 0")
  tiers(b.tier_bonus, "customs.bribe.tier_bonus")
  local o = c.officers
  R(type(o) == "table" and type(o.npc_type) == "string" and sb2_util.isSequence(o.count) and #o.count == 2
    and _num(o.count[1]) and _num(o.count[2]) and o.count[1] >= 0 and o.count[1] <= o.count[2] and o.count[2] <= 8,
    F, "customs.officers", "needs npc_type and count = [min, max] (max 8)")
  R(_num(o.timeout_seconds) and o.timeout_seconds > 0, F, "customs.officers.timeout_seconds", "must be > 0")
  local n = cfg.notoriety
  R(type(n) == "table" and _num(n.max) and n.max > 0, F, "notoriety.max", "must be > 0")
  R(sb2_util.isSequence(n.tiers) and #n.tiers >= 1 and n.tiers[1].min == 0, F, "notoriety.tiers", "must start at min 0")
  for i = 2, #n.tiers do
    R(_num(n.tiers[i].min) and n.tiers[i].min > n.tiers[i - 1].min, F, "notoriety.tiers", "must be sorted by min")
  end
  R(_num(n.hysteresis) and n.hysteresis >= 0, F, "notoriety.hysteresis", "must be >= 0")
  R(_num(n.wanted_clear_below), F, "notoriety.wanted_clear_below", "must be a number")
  R(type(n.decay) == "table" and _num(n.decay.grace_days) and _num(n.decay.per_day) and n.decay.per_day >= 0,
    F, "notoriety.decay", "needs grace_days and per_day")
  for _, k in ipairs({ "inspect_mod", "bribe_malus" }) do
    R(sb2_util.isSequence(n[k]) and #n[k] == #n.tiers, F, "notoriety." .. k, "needs one value per tier")
  end
  R(type(n.gains) == "table", F, "notoriety.gains", "is required")
  for _, k in ipairs({ "seized", "bribe_ok", "bribe_fail", "resist", "flee", "officer_kill", "legal_sale_per_1000px", "legal_sale_daily_cap" }) do
    R(_num(n.gains[k]), F, "notoriety.gains." .. k, "must be a number")
  end
  R(type(cfg.limits) == "table" and _num(cfg.limits.max_players) and _num(cfg.limits.applied_ring)
    and _num(cfg.limits.max_manifest_rows), F, "limits", "needs max_players, applied_ring, max_manifest_rows")
  return true
end

-- Public API (stable): oba configy naraz (chyba = pasovanie sa nespusti)
function sb2_contraband.load()
  local ccfg = sb2_config.load(sb2_contraband.PATH)
  sb2_contraband.validate(ccfg)
  local scfg = sb2_config.load(sb2_contraband.SMUGGLING_PATH)
  sb2_contraband.validateSmuggling(scfg)
  return ccfg, scfg
end

-- Public API (stable): frakcia bez colnic (lawless) alebo bez vlastnika = ziadna kontrola
function sb2_contraband.hasCustoms(ccfg, faction)
  if faction == nil then return false end
  local f = ccfg.factions[faction]
  return not (f ~= nil and f.lawless == true)
end

-- Public API (stable)
-- Zoradene riadky kontrabandu (3.4). ctx = { war = nepriatel vlastnika|nil, tier = uroven hraca u frakcie|nil }.
-- Riadok = { id, reason, items?, currencies?, tags?, categories?, regime? (dynamicke), enemy?, exempt_tier? }.
-- Staticke pravidla su prve, takze zhoda s nimi ma prednost pred vojnovym rezimom.
function sb2_contraband.listFor(ccfg, faction, ctx)
  local out = {}
  if not sb2_contraband.hasCustoms(ccfg, faction) then return out end
  local seen = {}
  local function add(refs)
    for i = 1, #(refs or {}) do
      local id = refs[i]:sub(2)
      if not seen[id] then
        seen[id] = true
        local l = ccfg.lists[id]
        out[#out + 1] = { id = id, reason = l.reason, items = l.items, currencies = l.currencies, tags = l.tags,
          categories = l.categories }
      end
    end
  end
  add(ccfg.default_rules)
  add(ccfg.factions[faction] and ccfg.factions[faction].rules)
  local w = ccfg.dynamic.war_regime
  if w ~= nil and w.enabled and ctx ~= nil and ctx.war ~= nil then
    local rank = sb2_contraband.tierRank(ctx.tier or "neutral") or 0
    if rank < sb2_contraband.tierRank(w.exempt_min_tier) then
      out[#out + 1] = { id = "war_regime", reason = w.reason, tags = w.tags, categories = w.categories, regime = true,
        exempt_rarities = w.exempt_rarities,
        enemy = ctx.war, exempt_tier = w.exempt_min_tier }
    end
  end
  return out
end

local function _has(list, v)
  for i = 1, #(list or {}) do
    if list[i] == v then return true end
  end
  return false
end

-- Public API (stable)
-- Prvy riadok pravidiel, ktory zodpoveda riadku manifestu { k = "item"|"cur", name, tags?, cat?, rarity? }, alebo nil.
-- Pravidlo s exempt_rarities preskoci predmet tej vzacnosti (napr. vojnovy rezim neberie legendarne zbrane).
function sb2_contraband.match(rules, row)
  for i = 1, #rules do
    local r = rules[i]
    local exempt = row.k ~= "cur" and type(row.rarity) == "string" and _has(r.exempt_rarities, string.lower(row.rarity))
    if exempt then
      -- vynimka z tohto pravidla; dalsie pravidla sa skusaju normalne
    elseif row.k == "cur" then
      if _has(r.currencies, row.name) then return r end
    else
      if _has(r.items, row.name) or (row.cat ~= nil and _has(r.categories, row.cat)) then return r end
      for _, tag in ipairs(row.tags or {}) do
        if _has(r.tags, tag) then return r end
      end
    end
  end
  return nil
end

-- Public API (stable)
-- Vsetko, co moze byt niekde kontraband (co ma klient hladat v inventari):
-- { items = { [name] = cat|false }, currencies = { name.. }, tags = { tag.. } } (zoradene zoznamy bez duplikatov).
-- tags_cfg = sb2_economy_tags.config (sledovane predmety kategorii).
function sb2_contraband.candidates(ccfg, tags_cfg)
  local items, currencies, tags, categories = {}, {}, {}, {}
  local function collect(r)
    for _, v in ipairs(r.items or {}) do items[v] = false end
    for _, v in ipairs(r.currencies or {}) do currencies[v] = true end
    for _, v in ipairs(r.tags or {}) do tags[v] = true end
    for _, v in ipairs(r.categories or {}) do categories[v] = true end
  end
  for _, l in pairs(ccfg.lists) do collect(l) end
  local w = ccfg.dynamic.war_regime
  if w ~= nil and w.enabled then collect(w) end
  for name, row in pairs(tags_cfg.item_overrides or {}) do
    if row.category ~= nil and categories[row.category] then items[name] = row.category end
  end
  return { items = items, currencies = sb2_util.sortedKeys(currencies), tags = sb2_util.sortedKeys(tags) }
end

_G["sb2_contraband"] = sb2_contraband
return sb2_contraband
