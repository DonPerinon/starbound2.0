-- mod/scripts/sb2_power_territory.lua
-- Prevzatie a strata stanice s hysterezou (docs/player-power.md 5.1), moc P a urovne (7.3), prijem a
-- sprava stanic (6.3; clo pocita sb2_power_station), kvadranty s mriezkovym nahradnikom sektorov (7.2, P1).
-- Cisty modul nad tabulkami.
-- Used by: sb2_power_host, testy
-- Performance: cold path (raz za den), O(stanice)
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

local sb2_power_territory = {}

local EPS = 1e-9

-- Public API (stable)
-- Jeden den pre stanicu; MUTUJE st = { owned_since, consolidated_until, lead_days, loss_days }.
-- v = { day, co, rival (najsilnejsi NPC vplyv), blocked, untakeable }. Vrati "taken" | "lost" | nil.
function sb2_power_territory.step(cfg, st, v)
  local tk = cfg.takeover
  if st.owned_since == nil then
    local lead = v.co >= tk.threshold - EPS and v.co - v.rival >= tk.margin - EPS
      and not v.blocked and not v.untakeable
    st.lead_days = lead and (st.lead_days or 0) + 1 or 0
    if st.lead_days >= tk.days then
      st.owned_since, st.consolidated_until = v.day, v.day + tk.consolidation_days
      st.lead_days, st.loss_days = 0, 0
      return "taken"
    end
    return nil
  end
  local losing = v.co < tk.loss_threshold - EPS or v.rival > v.co + EPS
  if v.day <= (st.consolidated_until or 0) then losing = false end
  -- okupacia po utoku (docs/station-assault.md 5.4): stanicu drzi sila, strata poklesom vplyvu neplati
  if st.status == "occupied" then losing = false end
  st.loss_days = losing and (st.loss_days or 0) + 1 or 0
  if st.loss_days >= tk.loss_days then
    sb2_power_territory.release(st)
    return "lost"
  end
  return nil
end

-- Public API (stable)
function sb2_power_territory.release(st)
  st.owned_since, st.consolidated_until, st.unpaid = nil, nil, nil
  st.status, st.acquired = nil, nil
  st.lead_days, st.loss_days = 0, 0
end

-- Public API (stable)
-- P = sucet tierov vlastnenych stanic + body za kvadranty + min(strop, tazba). V P0 su kvadranty aj tazba 0.
function sb2_power_territory.power(cfg, tiers, quadrants, mining_p)
  local p = 0
  for i = 1, #tiers do p = p + tiers[i] end
  return p + cfg.quadrant_power_points * (quadrants or 0) + math.min(cfg.mining_p_cap, mining_p or 0)
end

local function _index(cfg, id)
  for i = 1, #cfg.tiers do
    if cfg.tiers[i].id == id then return i end
  end
  return 1
end

local function _highest(cfg, p, quadrants)
  local best = 1
  for i = 1, #cfg.tiers do
    if p >= cfg.tiers[i].p and quadrants >= cfg.tiers[i].quadrants then best = i end
  end
  return best
end

-- Public API (stable)
-- Uroven s hysterezou: hore hned, dole az ked P < 0.85 x prah (alebo chybaju kvadranty) `tier_drop_days` po sebe.
-- Vrati id urovne, novy pocet dni pod prahom.
function sb2_power_territory.tier(cfg, current_id, p, quadrants, below_days)
  quadrants = quadrants or 0
  local cur, target = _index(cfg, current_id), _highest(cfg, p, quadrants)
  if target >= cur then return cfg.tiers[target].id, 0 end
  local t = cfg.tiers[cur]
  if p >= cfg.tier_hysteresis * t.p - EPS and quadrants >= t.quadrants then return t.id, 0 end
  below_days = (below_days or 0) + 1
  if below_days >= cfg.tier_drop_days then return cfg.tiers[target].id, 0 end
  return t.id, below_days
end

-- Public API (stable)
-- Nasobitel spravy za velke uzemie (6.3).
function sb2_power_territory.adminMult(cfg, holdings)
  return 1 + cfg.station.upkeep_growth * math.max(0, holdings - cfg.station.upkeep_growth_after)
end

-- Public API (stable)
-- Prijem a sprava vlastnenych stanic. list = { { station_id, tier, co, facility, blockaded, mult? } }.
-- Vrati { net, income, upkeep, stations = { [sid] = { income, upkeep } } } v celych px.
function sb2_power_territory.income(cfg, list)
  local s = cfg.station
  local admin = sb2_power_territory.adminMult(cfg, #list)
  local out = { net = 0, income = 0, upkeep = 0, stations = {} }
  for i = 1, #list do
    local e = list[i]
    local income = s.base_income * e.tier * (0.5 + e.co)
    if e.facility then income = income * s.facility_income_mult end
    if e.blockaded then income = income * s.blockaded_income_mult end
    if type(e.mult) == "number" then income = income * e.mult end  -- kvadrant, pakt, najaty gang (P1)
    income = math.floor(income + 0.5)
    local upkeep = math.floor(s.upkeep * e.tier * admin + 0.5)
    out.stations[e.station_id] = { income, upkeep }
    out.income, out.upkeep = out.income + income, out.upkeep + upkeep
  end
  out.net = out.income - out.upkeep
  return out
end

-- Public API (stable)
-- Vlastnictvo kvadrantov (7.2). quads = state.quadrants (MUTUJE) { [qid] = { since, share, below_days } },
-- list = { { q, tier, owned } } (zname stanice s kvadrantom). Pocitaju sa iba kvadranty s vlastnenou stanicou
-- alebo uz drzane. Vrati { { kind = "taken"|"lost", q, share } } v poradi qid.
function sb2_power_territory.quadrantStep(cfg, quads, list, day)
  local qc, agg = cfg.quadrant, {}
  for i = 1, #list do
    local e = list[i]
    if e.q ~= nil then
      local a = agg[e.q]
      if a == nil then a = { total = 0, owned = 0, n = 0 }; agg[e.q] = a end
      a.total = a.total + e.tier
      if e.owned then a.owned, a.n = a.owned + e.tier, a.n + 1 end
    end
  end
  local ids = {}
  for q, a in pairs(agg) do if a.n > 0 then ids[q] = true end end
  for q in pairs(quads) do ids[q] = true end
  local events = {}
  for _, q in ipairs(sb2_util.sortedKeys(ids)) do
    local a = agg[q] or { total = 0, owned = 0, n = 0 }
    local share = a.total > 0 and a.owned / a.total or 0
    local cur = quads[q]
    if cur == nil then
      if a.n >= qc.min_stations and share >= qc.share - EPS then
        quads[q] = { since = day, share = share, below_days = 0 }
        events[#events + 1] = { kind = "taken", q = q, share = share }
      end
    else
      cur.share = share
      if a.n < qc.min_stations or share < qc.share_loss - EPS then
        cur.below_days = (cur.below_days or 0) + 1
      else
        cur.below_days = 0
      end
      if cur.below_days >= qc.loss_days then
        quads[q] = nil
        events[#events + 1] = { kind = "lost", q = q, share = share }
      end
    end
  end
  return events
end

_G["sb2_power_territory"] = sb2_power_territory
return sb2_power_territory
