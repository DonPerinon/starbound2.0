-- mod/scripts/sb2_assault_rules.lua
-- Ciste pravidla utoku na stanicu (docs/station-assault.md 4-6, 9): podmienky P1-P11, sila obrany D s riadkami
-- dovodov, plan boja z D, cena, drzanie bodu (mod `hold` wave jadra), vyber nastupneho bodu mimo dohladu,
-- abstraktne dokoncenie a deterministicky hod, okupacia (U0, denna zmena s rozpisom, vzbura), reakcie frakcii
-- a nahlad nasledkov. Ziadne engine API, ziadny stav: vsetko z argumentov.
-- Used by: sb2_assault_host, sb2_assault_world (director), testy
-- Performance: O(1) / O(kotvy x hraci) / O(frakcie)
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

local sb2_assault_rules = {}

local clamp, round, floor = sb2_util.clamp, sb2_util.round, math.floor
local EPS = 1e-9

-- Poradie podmienok (4.1). P10 vyplyva z P6 (hrac na stanici), riadok sa aj tak ukaze.
sb2_assault_rules.PRE_ORDER = { "P1", "P2", "P3", "P4", "P5", "P6", "P7", "P8", "P9", "P10", "P11" }
sb2_assault_rules.PERSONALITIES = { "aggressor", "defender", "trader", "isolationist", "opportunist" }

-- Public API (stable): logisticka funkcia
function sb2_assault_rules.logistic(x) return 1 / (1 + math.exp(-x)) end

-- Public API (stable)
-- Index urovne firmy v zozname tierov mocnosti (sb2_power.config tiers); nil = neznama.
function sb2_assault_rules.tierIndex(tiers, id)
  for i = 1, #tiers do if tiers[i].id == id then return i end end
  return nil
end

-- Public API (stable)
-- Podmienky 4.1. v = { enabled, company, member, politics, owner (frakcia|nil), ours (firma stanicu drzi),
--   untakeable, home_capital (stanica je hlavna stanica domovskej frakcie clena), tier_ok (firma >= Koncern),
--   here (iniciator je na stanici / v systeme), active (bezi iny utok), day, galaxy_next_day, station_until,
--   faction_until, cost, treasury (nil = nevieme), co_war, group_rep }.
-- Vrati rows = { { id, ok, reason?, param? } }, first_fail (row|nil), war_declaration (bool: P11 neplati).
function sb2_assault_rules.preconditions(cfg, v)
  local rows, first = {}, nil
  local function row(id, ok, reason, param)
    local r = { id = id, ok = ok, reason = (not ok) and reason or nil, param = param }
    rows[#rows + 1] = r
    if not ok and first == nil then first = r end
  end
  local disabled = not (v.enabled and cfg.enabled)
  row("P1", v.company and v.member and not disabled, disabled and "disabled" or "no_company")
  row("P2", v.politics ~= false, "politics")
  if v.ours then row("P3", false, "already_ours") else row("P3", v.owner ~= nil, "no_owner") end
  row("P4", not v.untakeable, "untakeable")
  row("P5", not (v.home_capital and not v.tier_ok), "home_capital", v.owner)
  row("P6", v.here == true, "wrong_system")
  if v.active then
    row("P7", false, "busy")
  else
    local next_day = v.galaxy_next_day or 0
    row("P7", v.day >= next_day, "galaxy_cooldown", next_day)
  end
  if (v.station_until or 0) > v.day then
    row("P8", false, "station_cooldown", v.station_until)
  else
    row("P8", (v.faction_until or 0) <= v.day, "faction_cooldown", v.faction_until)
  end
  row("P9", v.treasury == nil or v.treasury >= v.cost, "insufficient", v.cost)
  row("P10", v.here == true, "wrong_system")
  local hostile = v.co_war == true or (v.group_rep ~= nil and v.group_rep <= cfg.preconditions.hostile_rep_max)
  -- P11 nie je zlyhanie: bez vojny a nepriatelstva je to vyhlasenie vojny (4.2)
  rows[#rows + 1] = { id = "P11", ok = hostile, war_declaration = not hostile }
  return rows, first, not hostile
end

-- Public API (stable)
-- Sila obrany 5.1. v = { tier, influence (0..1), aggression (0..5), capital, role, at_war (FIS vojna F),
--   blockade_days (A1, inak 0), emboldened, gang_strength (nil = bez gangu) }.
-- Vrati { d, d_base, rows = { {kluc, hodnota} } } (riadky: tier/influence/aggression su scitance, ostatne nasobky,
-- gang scitanec).
function sb2_assault_rules.defence(cfg, v)
  local c = cfg.defence
  local tier_v = c.base + c.per_tier * v.tier
  local inf_v = c.per_influence * (v.influence or 0)
  local agg_v = c.per_aggression * (v.aggression or 0)
  local base = tier_v + inf_v + agg_v
  local rows = { { "tier", tier_v }, { "influence", inf_v }, { "aggression", agg_v } }
  local m = 1
  local function mult(key, value)
    if value ~= 1 then
      m = m * value
      rows[#rows + 1] = { key, value }
    end
  end
  mult("capital", v.capital and c.capital_mult or 1)
  mult("role", (v.role ~= nil and c.role_mult[v.role]) or 1)
  mult("war", v.at_war and c.war_mult or 1)
  mult("blockade", math.max(c.blockade_floor, 1 - c.blockade_per_day * (v.blockade_days or 0)))
  mult("emboldened", v.emboldened and c.emboldened_mult or 1)
  local d = base * m
  if v.gang_strength ~= nil then
    local g = c.gang_share * (c.gang_base + c.gang_per_strength * v.gang_strength)
    d = d + g
    rows[#rows + 1] = { "gang", g }
  end
  return { d = d, d_base = base, rows = rows }
end

-- Public API (stable)
-- Plan boja z D 5.2. Vrati { waves, budget, garrison, hold_s, limit_s, commander }.
function sb2_assault_rules.plan(cfg, d, tier, capital)
  local b = cfg.battle
  return {
    waves = clamp(b.waves_base + round(d * b.waves_per_d), b.waves_min, b.waves_max),
    budget = b.budget_base + round(d * b.budget_per_d),
    garrison = b.point_garrison_base + floor(tier / 2),
    hold_s = b.hold_base_seconds + b.hold_per_tier_seconds * tier,
    limit_s = b.time_base_seconds + b.time_per_tier_seconds * tier,
    commander = d >= b.commander_min_d - EPS or capital == true,
  }
end

-- Public API (stable): strop zivych obrancov pre pocet hracov na stanici
function sb2_assault_rules.aliveCap(cfg, players)
  local b = cfg.battle
  return math.min(b.alive_cap_max, b.alive_cap + b.alive_cap_per_player * math.max(0, (players or 1) - 1))
end

-- Public API (stable)
-- Rozpocet vlny pri jej starte: budget x (1 + coop_scale x (hraci - 1)), strop aliveCap.
function sb2_assault_rules.waveBudget(cfg, budget, players)
  local p = math.max(1, players or 1)
  local n = round(budget * (1 + cfg.battle.coop_scale * (p - 1)))
  return math.max(1, math.min(n, sb2_assault_rules.aliveCap(cfg, p)))
end

-- Public API (stable): cena utoku 5.3 (px)
function sb2_assault_rules.cost(cfg, tier, mercs)
  local c = cfg.cost
  local m = clamp(floor(mercs or 0), 0, c.merc_max)
  return { total = c.px_per_tier * tier + c.merc_px * m, drop = c.px_per_tier * tier, mercs = c.merc_px * m, n = m }
end

-- Public API (stable)
-- Drzanie bodu (3.4 bod 4, mod `hold`): players = pripojeni hraci v okruhu (zoldnieri sa nepocitaju),
-- defenders = obrancovia v okruhu. Vrati novy hold (0..1) a stav free|capturing|contested|losing.
function sb2_assault_rules.holdStep(cfg, hold, hold_s, players, defenders, dt)
  if players > 0 and defenders == 0 then
    return math.min(1, hold + dt / hold_s), "capturing"
  elseif players > 0 then
    return hold, "contested"
  elseif defenders > 0 then
    return math.max(0, hold - cfg.battle.hold_decay_ratio * dt / hold_s), "losing"
  end
  return hold, "free"
end

-- Internal: vzdialenost^2
local function _d2(a, b)
  local dx, dy = a[1] - b[1], a[2] - b[2]
  return dx * dx + dy * dy
end

-- Public API (stable)
-- Vyber nastupneho bodu (3.4 bod 3, test 13d). anchors = { {x, y} }, players = { {x, y} },
-- clear(a, p) -> true ak je medzi kotvou a hracom volna ciara (bez kolizie). start = index, od ktoreho sa skusa
-- (rozlozenie vln). Vrati index kotvy alebo nil (ziadna nie je dost daleko).
function sb2_assault_rules.pickSpawn(cfg, anchors, players, clear, start)
  local s = cfg.field.spawn_sight
  local n = #anchors
  if n == 0 then return nil end
  start = start or 1
  local min2, hard2 = s.min_player_distance ^ 2, s.hard_min_distance ^ 2
  for k = 0, n - 1 do
    local i = ((start - 1 + k) % n) + 1
    local a = anchors[i]
    local ok = true
    for j = 1, #players do
      if _d2(a, players[j]) < min2 or (clear ~= nil and clear(a, players[j])) then ok = false break end
    end
    if ok then return i end
  end
  -- vsetky su v dohlade: najvzdialenejsi od najblizsieho hraca, nikdy blizsie ako hard_min_distance
  local best, best_d = nil, -1
  for i = 1, n do
    local near = math.huge
    for j = 1, #players do near = math.min(near, _d2(anchors[i], players[j])) end
    if near >= hard2 and near > best_d then best, best_d = i, near end
  end
  return best
end

-- Public API (stable)
-- Abstraktne dokoncenie 5.7. v = { hold, mercs_alive, fleet (A1, 0), d, cleared, waves }. Vrati p, A, D_rem.
function sb2_assault_rules.abstractChance(cfg, v)
  local a = cfg.abstract
  local A = a.hold_weight * clamp(v.hold or 0, 0, 1) + cfg.cost.merc_s * (v.mercs_alive or 0) + (v.fleet or 0)
  local waves = math.max(1, v.waves or 1)
  local D_rem = (v.d or 0) * (1 - clamp(v.cleared or 0, 0, waves) / waves)
  local p = clamp(sb2_assault_rules.logistic((A - D_rem) / a.k), a.p_min, a.p_max)
  return p, A, D_rem
end

-- Public API (stable): deterministicky hod [0, 1) pre (seed, kind, id). Lehmer generator je linearny v seede,
-- takze blizke vstupy (po sebe iduce dni) by dali aritmeticku postupnost; prvy vystup sa preto znova zahashuje
-- cez svoje desatinne cifry (nelinearne premiesanie), az potom sa hodi.
function sb2_assault_rules.unit(seed, kind, id)
  local x = sb2_prng.new(sb2_prng.hash(tostring(seed), kind, tostring(id))):next()
  local p = sb2_prng.new(sb2_prng.hash(string.format("%.9f", x), kind))
  p:next()
  return p:next()
end

-- Public API (stable): hod abstraktneho dokoncenia -> "won" | "lost", u
function sb2_assault_rules.abstractRoll(seed, assault_id, p)
  local u = sb2_assault_rules.unit(seed, "assault_abandon", assault_id)
  return u < p and "won" or "lost", u
end

-- Public API (stable): nepokoje pri zaciatku okupacie 5.4
function sb2_assault_rules.u0(cfg, influence_before, capital)
  local o = cfg.occupation
  return clamp(o.u_base + o.u_per_influence * (influence_before or 0) + (capital and o.u_capital or 0), 0, 100)
end

-- Public API (stable)
-- Denna zmena nepokojov 5.4. v = { garrison (0-3), guard_ok (A1), co_influence, co_war, blockaded, tariff (0..1),
-- hired_gang }. Vrati delta, rows = { {kluc, hodnota} } (iba nenulove).
function sb2_assault_rules.unrestDelta(cfg, v)
  local o = cfg.occupation
  local rows, sum = {}, 0
  local function add(key, value)
    if math.abs(value) > EPS then
      rows[#rows + 1] = { key, value }
      sum = sum + value
    end
  end
  add("decay", -o.decay)
  add("garrison", -o.per_garrison * (v.garrison or 0))
  add("guard", v.guard_ok and -o.guard_ok or 0)
  add("co", -o.per_co_influence * (v.co_influence or 0))
  add("co_war", v.co_war and o.co_war or 0)
  add("blockade", v.blockaded and o.blockade or 0)
  local steps = floor(math.max(0, (v.tariff or 0) - 0.05) / 0.05 + EPS)
  add("tariff", o.per_tariff_step * steps)
  add("gang", v.hired_gang and o.hired_gang or 0)
  return sum, rows
end

-- Public API (stable): sanca vzbury na dalsi den pri nepokojoch u (5.5)
function sb2_assault_rules.revoltChance(cfg, u)
  local o = cfg.occupation
  if u < o.revolt_min - EPS then return 0 end
  return math.min(o.revolt_p_max, (u - o.revolt_min) / o.revolt_div)
end

-- Public API (stable): sanca udrzat vzburu (5.5). Vrati p_hold, G, R.
function sb2_assault_rules.revoltHold(cfg, garrison, fleet, u, aggression)
  local G = cfg.occupation.revolt_garrison_s * (garrison or 0) + (fleet or 0)
  local R = u / 10 + 0.5 * (aggression or 0)
  return clamp(sb2_assault_rules.logistic((G - R) / 3), 0.05, 0.95), G, R
end

-- Public API (stable)
-- Odhad dni okupacie pre uroven posadky (UI karty): simulacia unrestDelta az do unrest_end, najviac max_days.
-- v = vstupy unrestDelta bez garrison. Vrati pocet dni alebo nil (nepokoje neklesaju).
function sb2_assault_rules.occupationDays(cfg, u0, garrison, v, max_days)
  local input = {}
  for k, x in pairs(v or {}) do input[k] = x end
  input.garrison = garrison
  local delta = sb2_assault_rules.unrestDelta(cfg, input)
  if delta >= 0 then return nil end
  local u, days = u0, 0
  while u > cfg.occupation.unrest_end + EPS do
    u = u + delta
    days = days + 1
    if days > (max_days or 60) then return nil end
  end
  return days
end

-- Public API (stable)
-- Hlavna stanica frakcie fid: configured (capital_station) ak je medzi stanicami, inak najvyssi tier x vplyv F
-- medzi stanicami so sferou F (remiza podla id). stations = { { id, tier, inf = vplyv F, sphere } }.
function sb2_assault_rules.capitalOf(fid, configured, stations)
  if type(configured) == "string" then
    for i = 1, #stations do if stations[i].id == configured then return configured end end
  end
  local best, key = nil, -1
  for i = 1, #stations do
    local s = stations[i]
    if s.sphere == fid then
      local k = (s.tier or 1) * (s.inf or 0)
      if k > key + EPS or (math.abs(k - key) <= EPS and best ~= nil and s.id < best) then best, key = s.id, k end
    end
  end
  return best
end

-- Public API (stable)
-- Reakcie ostatnych frakcii 6.3 (po vyhre). v = { target, factions = { { id, personality|nil, at_war_with_target,
-- neighbour, ratio } }, capital_fall }. Vrati list { faction, kind, rep?, grievance?, fear?, offer? } (strop
-- max_reaction_events; zvysok zluceny do jedneho zaznamu { kind = "more", n }), zoradene podla id.
function sb2_assault_rules.reactions(cfg, v)
  local r = cfg.reactions
  local out = {}
  local list = {}
  for i = 1, #(v.factions or {}) do list[i] = v.factions[i] end
  table.sort(list, function(a, b) return a.id < b.id end)
  for i = 1, #list do
    local g = list[i]
    if g.id ~= v.target then
      local p = g.personality or "none"
      if r.enemy_rep[p] == nil then p = "none" end
      local e = nil
      if g.at_war_with_target then
        e = { faction = g.id, kind = "enemy_of_enemy", rep = r.enemy_rep[p], grievance = r.enemy_grievance }
        if p == "opportunist" then e.offer = "alliance" end
      elseif g.neighbour then
        local kinds = { none = "alarm", aggressor = "challenge", defender = "alarm", trader = "alarm",
          isolationist = "fear", opportunist = "alarm" }
        e = { faction = g.id, kind = kinds[p], grievance = r.neighbour_grievance[p] }
        if p == "isolationist" then e.fear = { mult = r.fear_ratio_mult, days = r.fear_days } end
        if p == "trader" then e.tariff_at = r.trader_tariff_grievance end
        if p == "opportunist" and (g.ratio or 1) < 0.7 then e.kind, e.offer = "respect", "pact" end
      end
      if e ~= nil then
        if v.capital_fall and g.at_war_with_target then e.aggression = 1 end
        out[#out + 1] = e
      end
    end
  end
  local max = r.max_reaction_events
  if #out > max then
    local kept = {}
    for i = 1, max - 1 do kept[i] = out[i] end
    local rest = {}
    for i = max, #out do rest[#rest + 1] = out[i] end
    kept[max] = { kind = "more", n = #rest, rest = rest }
    out = kept
  end
  return out
end

-- Public API (stable)
-- Nahlad nasledkov pre kartu (7.1 bod 5, 6.1, 6.2). v = { influence (vplyv F pred utokom), co_influence, capital,
-- co_war, tariff }. Vrati { won = {...}, lost = {...}, retreat = {...} }.
function sb2_assault_rules.consequences(cfg, v)
  local o = cfg.outcome
  local u0 = sb2_assault_rules.u0(cfg, v.influence, v.capital)
  local seized = o.seize_share * (v.influence or 0)
  local co_after = (v.co_influence or 0) + seized
  local days = {}
  for level = 0, cfg.occupation.garrison_max do
    days[level + 1] = sb2_assault_rules.occupationDays(cfg, u0, level, { co_influence = co_after, co_war = true,
      tariff = v.tariff or 0 }, 30) or -1
  end
  local scd = cfg.preconditions.station_cooldown_days
  return {
    won = { rep = o.rep_won, u0 = u0, seized = seized, co_after = co_after, days = days,
      price = o.battle_price.won[1], price_days = o.battle_price.won[2], war = true },
    lost = { rep = o.rep_lost, aggression = o.lost.aggression, owner_influence = o.lost.owner_influence,
      co_influence = o.lost.co_influence, grievance = o.lost.grievance, cooldown = scd.lost,
      price = o.battle_price.lost[1], price_days = o.battle_price.lost[2], emboldened = cfg.defence.emboldened_days },
    retreat = { rep = o.rep_retreat, aggression = o.retreat.aggression, co_influence = o.retreat.co_influence,
      grievance = o.retreat.grievance, cooldown = scd.retreat },
  }
end

-- Public API (stable)
-- Pokojna cesta (sekcia 10) pre kartu: odhad dni do prevzatia vplyvom. v = { co, rate (denny prirastok, nil =
-- 0.025), threshold, margin, lead_days }. Vrati dni (cele cislo).
function sb2_assault_rules.peacefulDays(v)
  local rate = (v.rate ~= nil and v.rate > 0.001) and v.rate or 0.025
  local need = math.max(0, (v.threshold or 0.5) + (v.margin or 0) - (v.co or 0))
  return math.ceil(need / rate - EPS) + (v.lead_days or 2)
end

-- Public API (stable)
-- Validacia vysledku z directora (9: falosny vysledok). r = assaultResult, a = aktivny zaznam. Vrati true | false, dovod.
function sb2_assault_rules.checkResult(cfg, r, a, elapsed)
  if type(r) ~= "table" or r.assault_id ~= a.id then return false, "unknown_assault" end
  if r.token ~= a.token then return false, "bad_token" end
  if type(r.result_id) ~= "string" or r.result_id == "" or #r.result_id > 96 then return false, "bad_result_id" end
  if r.outcome ~= "won" and r.outcome ~= "lost" and r.outcome ~= "retreated" then return false, "bad_outcome" end
  if type(r.hold) ~= "number" or r.hold ~= r.hold or r.hold < 0 or r.hold > 1 then return false, "bad_hold" end
  local waves = a.spec and a.spec.waves or 0
  if type(r.waves_cleared) ~= "number" or r.waves_cleared < 0 or r.waves_cleared > waves then return false, "bad_waves" end
  if r.outcome == "won" and (r.hold < 1 - EPS or (elapsed ~= nil and a.spec and elapsed + 1 < a.spec.hold_s)) then
    return false, "too_fast"
  end
  for _, uuid in ipairs(type(r.participants) == "table" and r.participants or {}) do
    if a.checkins == nil or a.checkins[uuid] == nil then return false, "participant_without_checkin" end
  end
  return true
end

_G["sb2_assault_rules"] = sb2_assault_rules
return sb2_assault_rules
