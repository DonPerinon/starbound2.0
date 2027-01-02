-- mod/scripts/sb2_fleet_orders.lua
-- Cista matematika rozkazov flotily (docs/player-power.md 9.4, 9.5, 10.2): sila lode a rozkazu, sila hrozby
-- podla zdroja, sance ok / damaged / lost, deterministicky dvojity hod (kontakt, potom vysledok), poskodenie
-- a straty posadky, skusenost, cas cesty. Nic nezapisuje okrem lodi, ktore dostane (applyResult).
-- Used by: sb2_fleet_host, testy
-- Performance: O(lode rozkazu + zdroje), jeden rozkaz = desiatky operacii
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

local sb2_fleet_orders = {}

-- poradie pri remize hlavneho zdroja (ako sb2_convoy_risk.mainSource)
local KIND_ORDER = { gang = 1, war = 2, co_war = 3, blockade = 4, station_defense = 5 }

-- Public API (stable): uroven skusenosti 0..#xp_levels
function sb2_fleet_orders.level(fcfg, xp)
  local lvl = 0
  for i, need in ipairs(fcfg.crew.xp_levels) do
    if (xp or 0) >= need then lvl = i end
  end
  return lvl
end

-- Public API (stable): nasobok posadky (9.4); pod minimom 0
function sb2_fleet_orders.crewFactor(t, crew)
  local min, full = t.crew[1], t.crew[2]
  if crew < min then return 0 end
  if full <= min then return 1 end
  return 0.6 + 0.4 * (math.min(crew, full) - min) / (full - min)
end

-- Public API (stable)
-- Sila lode S v rozkaze `order_type` (10.2) a jej nasobky { base, crew, vet, officer, role, cond } pre dovody.
function sb2_fleet_orders.shipStrength(fcfg, ship, order_type)
  local t = fcfg.types[ship.type]
  if t == nil then return 0, {} end
  local f = { base = t.s, crew = sb2_fleet_orders.crewFactor(t, ship.crew),
    vet = 1 + fcfg.crew.xp_mult * sb2_fleet_orders.level(fcfg, ship.xp), officer = 1,
    role = t.role_mult[order_type] or 1, cond = 1 }
  if ship.officer ~= nil and ship.officer.role == "soldier" then f.officer = fcfg.officers.roles.soldier.s_mult end
  if ship.condition < fcfg.orders.cond_weak then f.cond = 0.5 + ship.condition / 100 end
  return f.base * f.crew * f.vet * f.officer * f.role * f.cond, f
end

-- Public API (stable)
-- Sila rozkazu: sucet lodi x kapitan (jeden na rozkaz) x spojenec (sfera spojenca) x hliadka v kvadrante firmy.
-- mods = { ally = bool, own_quadrant = bool }. Vrati S, riadky { id, s }, nasobky.
function sb2_fleet_orders.fleetStrength(fcfg, ships, order_type, mods)
  mods = mods or {}
  local total, rows, captain = 0, {}, false
  for _, sh in ipairs(ships) do
    local s = sb2_fleet_orders.shipStrength(fcfg, sh, order_type)
    rows[#rows + 1] = { id = sh.id, name = sh.name, s = s }
    total = total + s
    if sh.officer ~= nil and sh.officer.role == "captain" then captain = true end
  end
  local m = { captain = captain and fcfg.officers.roles.captain.order_s_mult or 1,
    ally = mods.ally and fcfg.orders.ally_mult or 1,
    quadrant = (mods.own_quadrant and order_type == "patrol") and fcfg.orders.quadrant_patrol_mult or 1 }
  return total * m.captain * m.ally * m.quadrant, rows, m
end

-- Public API (stable)
-- Sila hrozby zdroja (10.2): gang { strength }, war / co_war { aggression }, blockade, station_defense { tier, share }.
function sb2_fleet_orders.threatOf(fcfg, src)
  local th = fcfg.orders.threat
  local k = src.k
  if k == "gang" then return th.gang[1] + th.gang[2] * (src.strength or 0) end
  if k == "war" then return th.war[1] + th.war[2] * (src.aggression or 0) end
  if k == "co_war" then return th.co_war[1] + th.co_war[2] * (src.aggression or 0) end
  if k == "blockade" then return th.blockade end
  if k == "station_defense" then
    return th.station_defense[1] + th.station_defense[2] * (src.tier or 1) + th.station_defense[3] * (src.share or 0)
  end
  return 0
end

-- Public API (stable): hlavny zdroj (najvacsia pravdepodobnost, remiza podla druhu, potom id)
function sb2_fleet_orders.mainSource(sources)
  local best = nil
  for _, s in ipairs(sources) do
    if best == nil or s.p > best.p + 1e-12 or (math.abs(s.p - best.p) <= 1e-12
        and ((KIND_ORDER[s.k] or 9) < (KIND_ORDER[best.k] or 9)
          or ((KIND_ORDER[s.k] or 9) == (KIND_ORDER[best.k] or 9) and tostring(s.id or s.f) < tostring(best.id or best.f)))) then
      best = s
    end
  end
  return best
end

-- Public API (stable)
-- Sance rozkazu (10.2). sources = { { k, p, s? (inak threatOf), id?, f? } }, s_fleet = sila rozkazu,
-- forced = kontakt vzdy (Blokada). Vrati { p_enc, p_win, s_fleet, s_threat, ok, damaged, lost, main }.
-- Sucet ok + damaged + lost je presne 1 (lost je doplnok).
function sb2_fleet_orders.odds(fcfg, sources, s_fleet, forced)
  local o = fcfg.orders
  local survive = 1
  for _, s in ipairs(sources) do
    if s.s == nil then s.s = sb2_fleet_orders.threatOf(fcfg, s) end
    survive = survive * (1 - sb2_util.clamp(s.p, 0, 1))
  end
  local p_enc = forced and 1 or math.min(o.max_encounter, 1 - survive)
  if #sources == 0 and not forced then p_enc = 0 end
  local main = sb2_fleet_orders.mainSource(sources)
  local s_threat = 0
  if main ~= nil then
    s_threat = main.s
    for _, s in ipairs(sources) do
      if s ~= main then s_threat = s_threat + o.secondary_weight * s.s end
    end
  end
  local p_win = 1
  if p_enc > 0 then
    p_win = sb2_util.clamp(1 / (1 + math.exp(-(s_fleet - s_threat) / o.k)), o.p_min, o.p_max)
  end
  local ok = (1 - p_enc) + p_enc * p_win * (1 - o.w_scratch)
  local damaged = p_enc * (p_win * o.w_scratch + (1 - p_win) * (1 - o.w_loss))
  return { p_enc = p_enc, p_win = p_win, s_fleet = s_fleet, s_threat = s_threat, ok = ok, damaged = damaged,
    lost = math.max(0, 1 - ok - damaged), main = main }
end

-- Internal: deterministicky [0, 1) zo seedu; sucin dvoch zahriatych vystupov (ako sb2_convoy_risk.roll)
local function _unit(a, b)
  local function draw(seed)
    local prng = sb2_prng.new(seed)
    prng:next(); prng:next(); prng:next()
    return prng:next()
  end
  return (draw(a) * draw(b) * 1000) % 1
end

-- Public API (stable)
-- Dvojfazovy hod (10.3 bez okna Pripojit sa): u1 < p_enc = kontakt, pri kontakte u2 rozhodne podmieneny vysledok
-- (ok | kontakt = p_win x (1 - w_scratch)). Celkove rozdelenie je presne `odds`. Vrati result, contact.
function sb2_fleet_orders.roll(fcfg, world_seed, order_id, day, odds, salt)
  local o = fcfg.orders
  salt = salt or ""
  local u1 = _unit(sb2_prng.hash(world_seed, "fleet_enc", order_id, day, salt), sb2_prng.hash(order_id, day, "enc2", world_seed, salt))
  if u1 >= odds.p_enc then return "ok", false end
  local u2 = _unit(sb2_prng.hash(world_seed, "fleet", order_id, day, salt), sb2_prng.hash(day, order_id, "res2", world_seed, salt))
  local c_ok = odds.p_win * (1 - o.w_scratch)
  local c_dmg = odds.p_win * o.w_scratch + (1 - odds.p_win) * (1 - o.w_loss)
  if u2 < c_ok then return "ok", true end
  if u2 < c_ok + c_dmg then return "damaged", true end
  return "lost", true
end

local function _officer(ship, role) return ship.officer ~= nil and ship.officer.role == role end

-- Internal: strata posadky (zaokruhlene nahor, min 1), medik polovica
local function _crewLoss(fcfg, ship, pct)
  if ship.crew <= 0 or pct <= 0 then return 0 end
  if _officer(ship, "medic") then pct = pct * fcfg.officers.roles.medic.crew_loss_mult end
  local n = math.max(1, math.ceil(ship.crew * pct - 1e-9))
  n = math.min(n, ship.crew)
  ship.crew = ship.crew - n
  return n
end

local function _damage(fcfg, ship, points)
  if _officer(ship, "mechanic") then points = points * fcfg.officers.roles.mechanic.damage_mult end
  ship.condition = math.max(0, ship.condition - math.floor(points + 0.5))
end

-- Public API (stable)
-- Nasledky vysledku na lode rozkazu (9.3, 9.4): damaged = -25 stavu a -10 % posadky vsetkym; lost = lod
-- s najnizsim stavom -70 a -40 %, ostatne ako damaged. Stav 0 = vrak (volajuci lod odstrani). Vrati
-- { hit = id najslabsej pri lost, wrecked = { id }, crew_lost = n }.
function sb2_fleet_orders.applyResult(fcfg, ships, result)
  local out = { wrecked = {}, crew_lost = 0 }
  if result ~= "damaged" and result ~= "lost" then return out end
  local o = fcfg.orders
  local weakest = nil
  if result == "lost" then
    for _, sh in ipairs(ships) do
      if weakest == nil or sh.condition < weakest.condition
          or (sh.condition == weakest.condition and sh.id < weakest.id) then
        weakest = sh
      end
    end
    out.hit = weakest.id
  end
  for _, sh in ipairs(ships) do
    if sh == weakest then
      _damage(fcfg, sh, o.damage.lost)
      out.crew_lost = out.crew_lost + _crewLoss(fcfg, sh, o.crew_loss.lost)
    else
      _damage(fcfg, sh, o.damage.damaged)
      out.crew_lost = out.crew_lost + _crewLoss(fcfg, sh, o.crew_loss.damaged)
    end
    if sh.condition <= 0 then out.wrecked[#out.wrecked + 1] = sh.id end
  end
  return out
end

-- Public API (stable): dni cesty (10.1): v susedstve 0, inak ceil(vzdialenost / (units_per_day x rychlost))
function sb2_fleet_orders.travelDays(fcfg, dist, speed, neighbour)
  if dist <= neighbour then return 0 end
  return math.ceil(dist / (fcfg.orders.travel_units_per_day * math.max(speed, 0.05)) - 1e-9)
end

-- Public API (stable): cena opravy do 100 (9.3) a dni (40 bodov za den, mechanik 1,5x rychlejsie)
function sb2_fleet_orders.repairCost(fcfg, ship, price)
  local missing = 100 - ship.condition
  if missing <= 0 then return 0, 0 end
  local per_day = fcfg.shipyard.repair_points_per_day
  if _officer(ship, "mechanic") then per_day = per_day * fcfg.officers.roles.mechanic.repair_mult end
  return math.floor(price * fcfg.shipyard.repair_pct * missing / 100 + 0.5), math.ceil(missing / per_day - 1e-9)
end

-- Public API (stable): denna udrzba lode (9.3): lod + posadka + dostojnik; inzinier -15 % z lode; zaloha 25 %
function sb2_fleet_orders.upkeep(fcfg, ship, mult)
  local t = fcfg.types[ship.type]
  if t == nil then return 0 end
  local hull = t.upkeep
  if _officer(ship, "engineer") then hull = hull * fcfg.officers.roles.engineer.upkeep_mult end
  local total = hull + ship.crew * fcfg.crew.wage_px + (ship.officer and fcfg.officers.wage_px or 0)
  if ship.status == "reserve" then total = total * fcfg.reserve_upkeep end
  return total * (mult or 1)
end

-- Public API (stable)
-- Poradie platenia udrzby, ked fond nestaci (docs/player-power.md 9.4.1): 1) lode na rozkaze, 2) lode v pristave
-- (aj vo stavbe a oprave), 3) zaloha; v skupine najlacnejsia prva, pri zhode starsia (seq). entries =
-- { { id, seq, group = 1|2|3, cost = px/den (aj desatinne) } }; zoradi ich NA MIESTE a kazdemu nastavi `paid`.
-- Lod sa plati cela alebo vobec; na co zvysok nestaci, sa preskoci a skusa sa dalsia. Vrati pay, total (cele px).
function sb2_fleet_orders.upkeepPlan(entries, budget)
  table.sort(entries, function(a, b)
    if a.group ~= b.group then return a.group < b.group end
    if a.cost ~= b.cost then return a.cost < b.cost end
    if a.seq ~= b.seq then return a.seq < b.seq end
    return a.id < b.id
  end)
  local total, paid = 0, 0
  for _, e in ipairs(entries) do
    total = total + e.cost
    e.paid = math.floor(paid + e.cost + 0.5) <= budget
    if e.paid then paid = paid + e.cost end
  end
  return math.floor(paid + 0.5), math.floor(total + 0.5)
end

-- Public API (stable): lod s nezaplatenou udrzbou nepracuje (9.4.1)
function sb2_fleet_orders.isPaid(ship) return (ship.unpaid_days or 0) == 0 end

-- Public API (stable): moze rozkaz dnes pracovat? Aspon jedna zaplatena lod, ktora plni `needs` typu rozkazu.
function sb2_fleet_orders.canWork(fcfg, order_type, ships)
  local needs = fcfg.orders.types[order_type] and fcfg.orders.types[order_type].needs or "any"
  for _, s in ipairs(ships) do
    local t = fcfg.types[s.type]
    if t ~= nil and sb2_fleet_orders.isPaid(s)
        and (needs == "any" or (needs == "cargo") == (t.cargo == true)) then
      return true
    end
  end
  return false
end

_G["sb2_fleet_orders"] = sb2_fleet_orders
return sb2_fleet_orders
