-- mod/scripts/sb2_customs_rules.lua
-- Ciste pravidla colnej kontroly (docs/smuggling.md 4.3-4.5, 8): riziko s riadkami, sanca uplatku, hodnota,
-- pokuta, deterministicky hod a notorieta. Ziadne engine API.
-- Used by: sb2_smuggling_host, testy
-- Performance: O(riadky manifestu)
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

local sb2_customs_rules = {}

-- Internal
local function _line(lines, id, value, arg)
  lines[#lines + 1] = { id = id, v = value, a = arg }
end

-- Public API (stable)
-- inp = { faction, base (frakcna zakladna alebo nil), tier, war = nepriatel|nil, blockaded = bool,
--         notoriety = index urovne (1 = cisty), license = bool (platna licencia), marked = bool, corruption = sila gangu 0..1|nil, forced = bool }
-- Vrati p (0..1) a riadky { id, v (prispevok), a (argument) }. nemesis: vzdy kontrola (ignoruje p_max).
function sb2_customs_rules.inspectRisk(cfg, inp)
  local c, lines = cfg.customs, {}
  local base = inp.base or c.base
  _line(lines, "base", base, inp.faction)
  local p = base
  local function add(id, v, arg)
    if v ~= nil and v ~= 0 then
      p = p + v
      _line(lines, id, v, arg)
    end
  end
  local tier = inp.tier or "neutral"
  add("tier", c.tier_mod[tier], tier)
  if inp.war ~= nil then add("war", c.war_mod, inp.war) end
  if inp.blockaded then add("blockade", c.blockade_mod) end
  if inp.license then add("license", c.license_mod, inp.faction) end
  add("notoriety", cfg.notoriety.inspect_mod[inp.notoriety or 1], inp.notoriety or 1)
  if inp.marked then add("marked", c.marked_mod, inp.faction) end
  if inp.corruption ~= nil then add("corruption", -inp.corruption * c.corruption_per_strength) end
  if tier == "nemesis" then
    p = 1
  else
    p = sb2_util.clamp(p, c.p_min, c.p_max)
  end
  if inp.forced then
    p = 1
    _line(lines, "forced", 1)
  end
  return p, lines
end

-- Public API (stable)
-- Sanca uplatku (4.5): nil = uplatok nejde (nemesis). inp = { tier, notoriety, corruption, value }.
function sb2_customs_rules.bribeChance(cfg, inp)
  local b = cfg.customs.bribe
  local tier = inp.tier or "neutral"
  if tier == "nemesis" then return nil end
  local lines, p = {}, b.base
  _line(lines, "base", b.base)
  local function add(id, v, arg)
    if v ~= nil and v ~= 0 then
      p = p + v
      _line(lines, id, v, arg)
    end
  end
  add("tier", b.tier_bonus[tier], tier)
  if inp.corruption ~= nil then add("corruption", inp.corruption * b.corruption_per_strength) end
  add("notoriety", -(cfg.notoriety.bribe_malus[inp.notoriety or 1] or 0), inp.notoriety or 1)
  local steps = math.floor(math.max(0, (inp.value or 0) - b.value_step_px) / b.value_step_px)
  add("value", -steps * b.value_step_malus)
  return sb2_util.clamp(p, b.min_p, b.max_p), lines
end

-- Public API (stable): deterministicky hod v [0,1). `seq` ide do hashu prvy, aby susedne prichody
-- davali nezavisle cisla (posledny argument hashu by menil iba nizke bity).
function sb2_customs_rules.roll(seq, ...)
  local rng = sb2_prng.new(sb2_prng.hash(seq, ...))
  rng:next()
  return rng:next()
end

-- Public API (stable): hodnota riadkov manifestu { count, unit, regime? }
function sb2_customs_rules.value(rows)
  local v = 0
  for i = 1, #rows do v = v + rows[i].count * rows[i].unit end
  return math.floor(v)
end

-- Public API (stable): pokuta = fine_pct x hodnota (rezimovy tovar fine_pct_regime), min fine_min
function sb2_customs_rules.fine(cfg, rows)
  local c, sum = cfg.customs, 0
  for i = 1, #rows do
    sum = sum + rows[i].count * rows[i].unit * (rows[i].regime and c.fine_pct_regime or c.fine_pct)
  end
  return math.max(c.fine_min, sb2_util.round(sum))
end

-- Public API (stable)
function sb2_customs_rules.bribeCost(cfg, value)
  local b = cfg.customs.bribe
  return math.max(b.min, sb2_util.round(value * b.pct))
end

-- Public API (stable): pocet colnikov (deterministicky v rozsahu count)
function sb2_customs_rules.officerCount(cfg, roll)
  local r = cfg.customs.officers.count
  return r[1] + math.floor(roll * (r[2] - r[1] + 1))
end

-- Public API (stable): notorieta po vyhasinani (lenivy vypocet; rec = { n, d = den poslednej zmeny })
function sb2_customs_rules.effective(cfg, rec, day)
  local decay = cfg.notoriety.decay
  local days = math.max(0, day - rec.d - decay.grace_days)
  return math.max(0, rec.n - days * decay.per_day)
end

-- Public API (stable)
-- Index urovne notoriety s hysterezou voci `prev`. Najvyssia uroven drzi, kym n neklesne pod wanted_clear_below.
function sb2_customs_rules.level(cfg, n, prev)
  local nc, raw = cfg.notoriety, 1
  for i = 1, #nc.tiers do
    if n >= nc.tiers[i].min then raw = i end
  end
  if prev == nil or raw >= prev then return raw end
  local cur = math.min(prev, #nc.tiers)
  while cur > raw do
    local hold
    if cur == #nc.tiers then hold = n >= nc.wanted_clear_below
    else hold = n >= nc.tiers[cur].min - nc.hysteresis end
    if hold then break end
    cur = cur - 1
  end
  return cur
end

-- Public API (stable): zmena notoriety (rec = { n, d, l, by }); faction = komu sa pripise
function sb2_customs_rules.addNotoriety(cfg, rec, day, delta, faction)
  local now = sb2_customs_rules.effective(cfg, rec, day)
  local prev = sb2_customs_rules.level(cfg, now, rec.l)
  rec.n = sb2_util.clamp(now + delta, 0, cfg.notoriety.max)
  rec.d = day
  rec.l = sb2_customs_rules.level(cfg, rec.n, prev)
  if faction ~= nil then
    rec.by = rec.by or {}
    rec.by[faction] = math.max(0, (rec.by[faction] or 0) + delta)
  end
  return rec.n
end

_G["sb2_customs_rules"] = sb2_customs_rules
return sb2_customs_rules
