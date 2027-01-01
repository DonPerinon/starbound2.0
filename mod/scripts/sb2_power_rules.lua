-- mod/scripts/sb2_power_rules.lua
-- Reakcie NPC frakcii na firmu (docs/player-power.md 8, faza P1): krivda (grievance) so vstupmi, sila v okoli
-- (ratio) a strom pravidiel C1-C9 v poradi z configu. Cisty modul nad tabulkami: rozhoduje, CO frakcia urobi;
-- nasledky (blokada cez FIS external, prijem, dennik) aplikuje sb2_power_host.
-- Used by: sb2_power_host, testy
-- Performance: cold path (raz za den), O(frakcie x stanice v susedstve)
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

local sb2_power_rules = {}

local EPS = 1e-9
sb2_power_rules.RULES = { "C1", "C2", "C3", "C4", "C5", "C6", "C7", "C8", "C9" }
-- pravidla, ktore vytvoria NOVU akciu (strop za den); C2 a C9 nie
sb2_power_rules.NEW_ACTION = { C1 = true, C3 = true, C4 = true, C5 = true, C6 = true, C7 = true, C8 = true }

-- Public API (stable)
function sb2_power_rules.newStance()
  return { grievance = 0, inputs = {}, war = nil, actions = {}, tariff = false, cooldowns = {}, pact = nil,
    alliance = nil, last_rule = nil, motivation = nil }
end

-- Public API (stable)
-- Validacia jednej krivdy (pre sb2_power_state.validate).
function sb2_power_rules.validStance(s)
  return type(s) == "table" and type(s.grievance) == "number" and s.grievance >= 0 and s.grievance <= 1
    and type(s.inputs) == "table" and type(s.actions) == "table" and type(s.cooldowns) == "table"
    and type(s.tariff) == "boolean" and (s.war == nil or (type(s.war) == "table" and type(s.war.since) == "number"))
end

-- Public API (stable)
-- Prida krivdu (kladnu alebo zapornu), zapise vstup (pre vysvetlenie a priciny dennika). Vrati skutocnu zmenu.
function sb2_power_rules.addGrievance(cfg, st, day, key, value)
  local before = st.grievance
  st.grievance = sb2_util.clamp(before + value, 0, 1)
  local delta = st.grievance - before
  if math.abs(delta) > EPS then
    st.inputs[#st.inputs + 1] = { d = day, k = key, v = math.floor(delta * 1000 + 0.5) / 1000 }
    while #st.inputs > cfg.grievance.inputs_keep do table.remove(st.inputs, 1) end
  end
  return delta
end

-- Public API (stable)
-- Denny pokles krivdy (bez zapisu vstupu).
function sb2_power_rules.decay(cfg, st)
  st.grievance = math.max(0, st.grievance - cfg.grievance.decay)
end

-- Public API (stable): Chebyshev vzdialenost systemov (rovnaka ako FIS _dist)
function sb2_power_rules.dist(a, b)
  if type(a) ~= "table" or type(b) ~= "table" or #a < 2 or #b < 2 then return math.huge end
  return math.max(math.abs(a[1] - b[1]), math.abs(a[2] - b[2]))
end

-- Public API (stable)
-- Kvadrant stanice: mriezkovy nahradnik pomenovanych sektorov (7.1), "q_<x>_<y>"; nil bez suradnic.
-- Sektory ho neskor nahradia funkciou sector_of(rec) s rovnakym vystupom (id retazec).
function sb2_power_rules.quadrantOf(cfg, coords)
  if type(coords) ~= "table" or type(coords[1]) ~= "number" or type(coords[2]) ~= "number" then return nil end
  local g = cfg.quadrant.grid_units
  return "q_" .. math.floor(coords[1] / g) .. "_" .. math.floor(coords[2] / g)
end

-- Public API (stable)
-- Sila v okoli (8.2): ratio = local_power(F) / local_power(firmy) cez stanice v susedstve vlastnenych stanic.
-- w = { stations = { [sid] = { coords, tier, row = { [fid] = vplyv } } }, owned = { sid, ... }, co_key, distance }.
-- Vrati { [fid] = ratio } (bez vlastnenych stanic firmy = prazdne; firma bez sily = math.huge).
function sb2_power_rules.ratios(w)
  local near = {}
  for _, sid in ipairs(sb2_util.sortedKeys(w.stations)) do
    local st = w.stations[sid]
    for i = 1, #w.owned do
      local own = w.stations[w.owned[i]]
      if own ~= nil and (sid == w.owned[i] or sb2_power_rules.dist(own.coords, st.coords) <= w.distance) then
        near[#near + 1] = sid
        break
      end
    end
  end
  local co, per = 0, {}
  for _, sid in ipairs(near) do
    local st = w.stations[sid]
    for fid, v in pairs(st.row) do
      if fid == w.co_key then co = co + v * st.tier else per[fid] = (per[fid] or 0) + v * st.tier end
    end
  end
  local out = {}
  for fid, p in pairs(per) do out[fid] = co > EPS and p / co or math.huge end
  return out
end

-- Internal: je pravidlo zapnute v poradi configu
local function _order(cfg) return cfg.rules.order end

-- Internal: cooldown uplynul?
local function _cool(st, name, day)
  local until_day = st.cooldowns[name]
  return until_day == nil or until_day <= day
end

local function _hasAction(st, kind, day)
  for i = 1, #st.actions do
    local a = st.actions[i]
    if a.type == kind and a.expires > day then return a end
  end
  return nil
end
sb2_power_rules.activeAction = _hasAction

-- Public API (stable)
-- Rozhodnutie frakcie F na den (8.3). v = {
--   day, st (krivda F), ratio (sila F proti firme v okoli), fis_war (F je vo vojne R-pravidiel), target (vlastnena
--   stanica firmy v susedstve F alebo nil), rep_ok (reputacia firmy u F >= Neutralny), fis_enemy (G alebo nil),
--   company_enemy = { [G] = true } (frakcie nepriatelske firme), quadrant = { id, ratio } | nil (kvadrant firmy,
--   kde ma F stanicu s vplyvom >= submit_min_influence), open_offer = bool, cap_left = n (nove akcie dnes),
--   gangs = bool (je koho najat) }.
-- Vrati akciu { rule, type, station?, enemy?, quadrant?, new = bool, inputs = { ... } } a nic nemutuje.
function sb2_power_rules.evaluate(cfg, fid, v)
  local r, st, day = cfg.rules, v.st, v.day
  local g = st.grievance
  local inputs = { grievance = math.floor(g * 100 + 0.5) / 100,
    ratio = v.ratio == math.huge and -1 or math.floor((v.ratio or 0) * 100 + 0.5) / 100 }
  local friendly = st.pact ~= nil or st.alliance ~= nil
  local checks = {
    C1 = function()
      if st.war == nil then return nil end
      local days = day - st.war.since
      if days >= r.max_co_war_days then return { type = "PEACE_CO", auto = true } end
      if (v.ratio or 0) < r.peace_ratio and not v.open_offer and _cool(st, "peace_offer", day) then
        return { type = "PEACE_OFFER" }
      end
      return nil
    end,
    C2 = function()
      if st.war == nil then return nil end
      return { type = "CONTINUE_WAR_CO", station = v.target }
    end,
    C5 = function()
      if friendly or v.fis_war or v.target == nil or not _cool(st, "truce", day) then return nil end
      if g >= r.war_grievance - EPS and (v.ratio or 0) >= r.war_ratio - EPS then
        return { type = "WAR_CO", station = v.target }
      end
      return nil
    end,
    C6 = function()
      if friendly or v.target == nil or not _cool(st, "blockade", day) or not _cool(st, "truce", day) then return nil end
      if g >= r.blockade_grievance - EPS and (v.ratio or 0) >= r.blockade_ratio - EPS then
        return { type = "BLOCKADE_CO", station = v.target }
      end
      return nil
    end,
    C7 = function()
      if friendly or v.target == nil or not v.gangs or not _cool(st, "hire", day) then return nil end
      if g >= r.hire_grievance - EPS and _hasAction(st, "raid", day) == nil then
        return { type = "HIRE_GANG", station = v.target }
      end
      return nil
    end,
    C4 = function()
      if st.alliance ~= nil or v.open_offer or v.fis_enemy == nil or not v.company_enemy[v.fis_enemy] then return nil end
      if g < r.alliance_grievance_max - EPS and v.rep_ok and _cool(st, "alliance_offer", day) then
        return { type = "ALLIANCE_OFFER", enemy = v.fis_enemy }
      end
      return nil
    end,
    C3 = function()
      local q = v.quadrant
      if q == nil or st.war ~= nil or st.pact ~= nil or g >= r.submit_grievance_max - EPS then return nil end
      if q.ratio >= r.submit_ratio - EPS then return nil end
      if v.rep_ok then
        if v.open_offer or not _cool(st, "pact_offer", day) then return nil end
        return { type = "SUBMIT", quadrant = q.id }
      end
      if _hasAction(st, "withdraw", day) ~= nil then return nil end
      return { type = "WITHDRAW", quadrant = q.id }
    end,
    C8 = function()
      if friendly or st.tariff then return nil end
      if g >= r.tariff_grievance - EPS then return { type = "TARIFF_CO" } end
      return nil
    end,
    C9 = function() return { type = "HOLD" } end,
  }
  for _, rule in ipairs(_order(cfg)) do
    local a = checks[rule]()
    if a ~= nil then
      a.rule = rule
      a.new = sb2_power_rules.NEW_ACTION[rule] == true and not a.auto
      if a.new and (v.cap_left or 0) <= 0 then
        a = { rule = "C9", type = "HOLD", capped = rule, new = false }
      end
      a.inputs = inputs
      return a
    end
  end
  return { rule = "C9", type = "HOLD", new = false, inputs = inputs }
end

-- Public API (stable)
-- Clo frakcie trva s hysterezou (8.3): zapnute pravidlom C8, vypne sa az pod tariff_release (alebo pakt / aliancia).
function sb2_power_rules.tariffHeld(cfg, st)
  if not st.tariff then return false end
  if st.pact ~= nil or st.alliance ~= nil then return false end
  return st.grievance >= cfg.rules.tariff_release - EPS
end

-- Public API (stable)
-- Deterministicky hod najateho gangu na den (sb2_prng): true = napadol vlastnenu stanicu.
function sb2_power_rules.raidRoll(cfg, seed, fid, station_id, day)
  local p = sb2_prng.new(sb2_prng.hash(seed, "co_raid", fid, station_id, day))
  p:next()
  return p:next() < cfg.rules.raid_chance
end

-- Public API (stable)
-- Gang na najatie (deterministicky podla seedu, frakcie a dna). nil = prazdny zoznam.
function sb2_power_rules.pickGang(cfg, seed, fid, day)
  local list = cfg.rules.gangs
  if #list == 0 then return nil end
  local p = sb2_prng.new(sb2_prng.hash(seed, "co_gang", fid, day))
  p:next()
  return list[p:nextInt(1, #list)]
end

_G["sb2_power_rules"] = sb2_power_rules
return sb2_power_rules
