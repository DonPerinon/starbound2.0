-- mod/scripts/sb2_rep_config.lua
-- Nacitanie a validacia `sb2_reputation.config` (docs/faction-reputation.md 8.1) a pomocne funkcie nad urovnami
-- (poradie, hysterezia, efekty). Cisty modul, ziadne engine API.
-- Used by: sb2_rep_rules, sb2_rep_host, sb2_rep_view, sb2_merchant_glue
-- Performance: validacia raz pri init; tierIndex / nextTier su O(pocet urovni = 7)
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

local sb2_rep_config = {}

sb2_rep_config.PATH = "/configs/sb2_reputation.config"

local function _num(v) return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge end
local function _int(v) return _num(v) and v == math.floor(v) end

-- Public API (stable): validuje config; chyba = error s nazvom pola (no silent failures)
function sb2_rep_config.validate(cfg)
  local function R(cond, field, what) sb2_util.require(cond, "reputation config: '" .. field .. "' " .. what) end
  R(type(cfg) == "table" and cfg.schema_version == 1, "schema_version", "must be 1")
  R(type(cfg.enabled) == "boolean", "enabled", "must be a boolean")
  local s = cfg.scale
  R(type(s) == "table" and _int(s.min) and _int(s.max) and s.min < s.max, "scale.min/max", "must be integers, min < max")
  R(_int(s.start) and s.start >= s.min and s.start <= s.max, "scale.start", "must be in the scale")
  R(_int(s.start_home_race), "scale.start_home_race", "must be an integer")
  R(type(cfg.tiers) == "table" and #cfg.tiers >= 2, "tiers", "needs at least two tiers")
  local ids = {}
  for i = 1, #cfg.tiers do
    local t, f = cfg.tiers[i], "tiers[" .. i .. "]"
    R(type(t) == "table" and type(t.id) == "string" and not ids[t.id], f .. ".id", "must be a unique string")
    R(_int(t.min) and _int(t.max) and t.min <= t.max, f .. ".min/max", "must be integers, min <= max")
    R(i == 1 and t.min == s.min or i > 1 and t.min == cfg.tiers[i - 1].max + 1, f .. ".min",
      "tiers must be sorted and contiguous from scale.min")
    ids[t.id] = i
  end
  R(cfg.tiers[#cfg.tiers].max == s.max, "tiers", "must cover the scale up to scale.max")
  R(_int(cfg.tier_hysteresis) and cfg.tier_hysteresis >= 0, "tier_hysteresis", "must be an integer >= 0")
  local function tierMap(map, field, check)
    R(type(map) == "table", field, "must be a map tier -> value")
    for id, v in pairs(map) do
      R(ids[id] ~= nil, field .. "." .. tostring(id), "is not a known tier")
      R(check(v), field .. "." .. tostring(id), "has an invalid value")
    end
  end
  tierMap(cfg.tier_gain_mult, "tier_gain_mult", function(v) return _num(v) and v >= 0 end)
  local d = cfg.decay
  R(type(d) == "table" and _int(d.grace_days) and d.grace_days >= 0, "decay.grace_days", "must be an integer >= 0")
  R(_num(d.positive_pct) and d.positive_pct >= 0 and d.positive_pct <= 1, "decay.positive_pct", "must be in 0..1")
  R(_num(d.negative_pct) and d.negative_pct >= 0 and d.negative_pct <= 1, "decay.negative_pct", "must be in 0..1")
  R(_int(d.min_step) and d.min_step >= 0, "decay.min_step", "must be an integer >= 0")
  R(type(cfg.party) == "table" and _num(cfg.party.party_share) and cfg.party.party_share >= 0 and cfg.party.party_share <= 1,
    "party.party_share", "must be in 0..1")
  R(_int(cfg.party.active_window_days) and cfg.party.active_window_days >= 0, "party.active_window_days", "must be >= 0")
  R(_int(cfg.daily_positive_cap) and cfg.daily_positive_cap >= 0, "daily_positive_cap", "must be an integer >= 0")
  local src = cfg.sources
  R(type(src) == "table", "sources", "must be a table")
  local function need(name, fields)
    R(type(src[name]) == "table", "sources." .. name, "is required")
    for i = 1, #fields do R(_num(src[name][fields[i]]), "sources." .. name .. "." .. fields[i], "must be a number") end
    if src[name].px_per_point ~= nil then R(src[name].px_per_point > 0, "sources." .. name .. ".px_per_point", "must be > 0") end
    if src[name].ceiling ~= nil then
      R(src[name].ceiling >= s.min and src[name].ceiling <= s.max, "sources." .. name .. ".ceiling", "must be in the scale")
    end
  end
  need("trade", { "px_per_point", "per_point", "daily_cap", "ceiling" })
  need("strategic_sale", { "px_per_point", "enemy_per_point", "owner_per_point", "daily_cap_enemy", "daily_cap_owner", "ceiling" })
  need("blockade_run", { "px_per_point", "owner_per_point", "blockader_per_point", "daily_cap_owner", "daily_cap_blockader", "ceiling" })
  need("contract", { "daily_cap", "ceiling" })
  R(type(src.contract.by_template) == "table", "sources.contract.by_template", "must be a table")
  for tpl, row in pairs(src.contract.by_template) do
    R(type(row) == "table" and _num(row.issuer) and (row.blockader == nil or _num(row.blockader)),
      "sources.contract.by_template." .. tostring(tpl), "needs a number 'issuer' (and optional 'blockader')")
  end
  need("job", { "daily_cap", "ceiling" })
  need("bounty_contract", { "beneficiary", "target_faction", "daily_cap", "ceiling" })
  need("amnesty", { "points", "helped_window_days" })
  local st = cfg.strategic
  R(type(st) == "table" and sb2_util.isSequence(st.categories) and sb2_util.isSequence(st.item_tags),
    "strategic.categories/item_tags", "must be lists")
  R(_int(st.max_rep_lines) and st.max_rep_lines >= 0 and st.max_rep_lines <= 16, "strategic.max_rep_lines", "must be in 0..16")
  local e = cfg.effects
  R(type(e) == "table", "effects", "must be a table")
  tierMap(e.price, "effects.price", function(v) return _num(v) and v > -1 and v < 1 end)
  for _, field in ipairs({ "refuse_all", "refuse_strategic" }) do
    R(sb2_util.isSequence(e[field]), "effects." .. field, "must be a list of tiers")
    for i = 1, #e[field] do R(ids[e[field][i]] ~= nil, "effects." .. field, "has unknown tier " .. tostring(e[field][i])) end
  end
  R(_num(e.max_sell_ratio) and e.max_sell_ratio > 0 and e.max_sell_ratio <= 1, "effects.max_sell_ratio", "must be in (0,1]")
  R(ids[e.contract_claim_min_tier] ~= nil, "effects.contract_claim_min_tier", "is not a known tier")
  tierMap(e.contract_bonus, "effects.contract_bonus", function(v) return _num(v) and v >= 0 end)
  local l = cfg.limits
  R(type(l) == "table", "limits", "must be a table")
  for _, field in ipairs({ "history_per_player", "applied_ring", "ledger_max_keys", "max_players", "state_max_bytes" }) do
    R(_int(l[field]) and l[field] >= 1, "limits." .. field, "must be an integer >= 1")
  end
  return true
end

-- Public API (stable)
function sb2_rep_config.load()
  local cfg = sb2_config.load(sb2_rep_config.PATH)
  sb2_rep_config.validate(cfg)
  return cfg
end

-- Public API (stable): poradie urovne (1 = najhorsia) alebo nil
function sb2_rep_config.tierIndex(cfg, id)
  for i = 1, #cfg.tiers do
    if cfg.tiers[i].id == id then return i end
  end
  return nil
end

-- Internal: uroven bez hysterezie
local function _raw(cfg, v)
  for i = 1, #cfg.tiers do
    if v <= cfg.tiers[i].max then return i end
  end
  return #cfg.tiers
end

-- Public API (stable)
-- Uroven pre hodnotu `v` s hysterezou voci doterajsej urovni (3.2): kladna uroven drzi pri pade, kym v nie je
-- pod min - h; zaporna (okrem najhorsej) drzi pri navrate, kym v nie je nad max + h. Bez `prev` = bez hysterezie.
function sb2_rep_config.tierFor(cfg, v, prev)
  local raw, cur = _raw(cfg, v), prev and sb2_rep_config.tierIndex(cfg, prev) or nil
  if cur == nil then return cfg.tiers[raw].id end
  local h = cfg.tier_hysteresis
  while cur < raw do
    local t = cfg.tiers[cur]
    if cur > 1 and t.max < 0 and v <= t.max + h then break end
    cur = cur + 1
  end
  while cur > raw do
    local t = cfg.tiers[cur]
    if t.min > 0 and v >= t.min - h then break end
    cur = cur - 1
  end
  return cfg.tiers[cur].id
end

local function _has(list, v)
  for i = 1, #list do
    if list[i] == v then return true end
  end
  return false
end

-- Public API (stable)
-- Efekty urovne: { price (prirazka nakupu), refuse_all, refuse_strategic, bonus (zmluvy), can_claim }
function sb2_rep_config.effects(cfg, tier)
  local e = cfg.effects
  local i = sb2_rep_config.tierIndex(cfg, tier)
  sb2_util.require(i ~= nil, "reputation: unknown tier " .. tostring(tier))
  return { price = e.price[tier] or 0, refuse_all = _has(e.refuse_all, tier), refuse_strategic = _has(e.refuse_strategic, tier),
    bonus = e.contract_bonus[tier] or 0, can_claim = i >= sb2_rep_config.tierIndex(cfg, e.contract_claim_min_tier) }
end

-- Public API (stable): zaokruhlenie od nuly (+-.5), aby -7.5 bolo -8
function sb2_rep_config.round(x)
  if x < 0 then return -math.floor(-x + 0.5) end
  return math.floor(x + 0.5)
end

_G["sb2_rep_config"] = sb2_rep_config
return sb2_rep_config
