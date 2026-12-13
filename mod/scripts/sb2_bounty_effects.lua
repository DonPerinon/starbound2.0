-- mod/scripts/sb2_bounty_effects.lua
-- Denny krok (2) Bounty Integration (docs/bounty-integration.md 3.4, 3.5): cakajuce reporty (`pending`, apply_day <= den)
-- sa menia na (a) `external` pre FIS (sb2_faction_rules.applyExternal: sila blokady, vplyv, agresia, dni vojny; FIS je
-- jediny zapisovatel faction_state), (b) cenove eventy `bounty_peacekeepers` pre zname stanice v dosahu (regional_event,
-- neskladaju sa: max magnitudy, najneskorsia expiracia) a (c) zaznamy pre Event Log. Cisty modul, nemeni faction_state.
-- Used by: sb2_bounty_host (beforeFaction), testy
-- Performance: raz za ekonomicky den, O(pending x stanice), pending <= pending_max (64)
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
local fstate = sb2_load("sb2_faction_state")
local sb2_bounty_contracts = sb2_load("sb2_bounty_contracts")

local sb2_bounty_effects = {}

-- Internal: znama stanica -> { id, x, y } (iba so suradnicami)
local function _stationPoints(universe)
  local out = {}
  for i = 1, #(universe.known_stations or {}) do
    local rec = universe.known_stations[i]
    local c = rec.world_coords
    if type(c) == "table" and type(c[1]) == "number" and type(c[2]) == "number" then
      out[#out + 1] = { id = rec.station_id, x = c[1], y = c[2] }
    end
  end
  table.sort(out, function(a, b) return a.id < b.id end)
  return out
end

-- Public API (stable)
-- Stanice v dosahu `radius` (Chebyshev v X/Y, ako FIS) od niektoreho zo systemov (system_key). Zoradene podla id.
function sb2_bounty_effects.stationsInRange(universe, systems, radius)
  local centers = {}
  for i = 1, #systems do
    local c = sb2_bounty_contracts.coordsOf(systems[i])
    if c ~= nil then centers[#centers + 1] = c end
  end
  local out = {}
  for _, st in ipairs(_stationPoints(universe)) do
    for i = 1, #centers do
      if math.max(math.abs(st.x - centers[i][1]), math.abs(st.y - centers[i][2])) <= radius then
        out[#out + 1] = st.id
        break
      end
    end
  end
  return out
end

-- Internal: zlucenie cenoveho efektu na stanici (stack = max): vyssia magnitude (zaporna = vacsia zlava) a neskorsia expiracia
local function _mergePrice(state, sid, magnitude, expires_day, day, cfg)
  local cur = state.price_active[sid]
  if cur ~= nil and cur.expires_day > day then
    magnitude = math.min(magnitude, cur.magnitude)
    expires_day = math.max(expires_day, cur.expires_day)
  end
  state.price_active[sid] = { magnitude = magnitude, expires_day = expires_day }
  return magnitude, expires_day
end

-- Internal: zmaze skoncene cenove efekty a drzi strop price_active_max (najstarsia expiracia prva)
local function _prunePrice(state, day, cfg)
  for sid, p in pairs(state.price_active) do
    if p.expires_day <= day - 1 then state.price_active[sid] = nil end
  end
  local n = sb2_util.count(state.price_active)
  if n > cfg.caps.price_active_max then
    local ids = sb2_util.sortedKeys(state.price_active)
    table.sort(ids, function(a, b)
      local x, y = state.price_active[a].expires_day, state.price_active[b].expires_day
      if x ~= y then return x < y end
      return a < b
    end)
    for i = 1, n - cfg.caps.price_active_max do state.price_active[ids[i]] = nil end
  end
end

-- Internal: vanilla report -> cenove eventy + log
local function _vanilla(state, p, universe, day, cfg, fcfg, out)
  local eff = cfg.vanilla_effects[p.category] or cfg.vanilla_effects.minor
  local radius = cfg.price.effect_radius > 0 and cfg.price.effect_radius or fcfg.thresholds.neighbour_distance
  local stations = sb2_bounty_effects.stationsInRange(universe, p.systems or {}, radius)
  local expires = day + eff.price_days
  for i = 1, #stations do
    if not cfg.price.price_via_heat then
      local mag, exp = _mergePrice(state, stations[i], eff.price_magnitude, expires, day, cfg)
      out.price_events[#out.price_events + 1] = { type = "regional_event", label = cfg.price.label, magnitude = mag,
        day = day, expires_day = exp, categories = sb2_util.deepCopy(cfg.price.categories), station_id = stations[i] }
    end
  end
  out.log[#out.log + 1] = { kind = "captured", report_id = p.report_id, target = p.target or "?", gang = p.gang or "",
    system = (p.systems or {})[1] or "?", stations = cfg.price.price_via_heat and 0 or #stations,
    pct = eff.price_magnitude * 100, days = eff.price_days }
end

-- Internal: zakazka -> external pre FIS + log. Ponuka je uz `resolved` (vyriesil ju prvy hrac), tu sa iba overi,
-- ze udalost stale trva (inak void s dovodom, docs 7).
local function _contract(state, p, fs, day, cfg, fcfg, out)
  local offer = state.offers[p.offer_id]
  local k = offer and cfg.contracts.kinds[offer.kind] or nil
  if offer == nil or k == nil then
    out.log[#out.log + 1] = { kind = "void", report_id = p.report_id, faction = offer and offer.faction or "unknown",
      offer_kind = p.kind or "unknown", station = offer and offer.target_station or "?" }
    return
  end
  local e = k.effects
  local item = { id = p.report_id, event_adjustments = {}, influence_deltas = {}, aggression_deltas = {}, war_day_bonus = {} }
  local alive = false
  if offer.kind == "blockade_captain" then
    for i = 1, #fs.events do
      local ev = fs.events[i]
      if ev.id == offer.event_id and ev.type == "blockade" and ev.expires_day > day then alive = true end
    end
    if alive then
      item.event_adjustments[1] = { event_id = offer.event_id, strength_delta = e.blockade_strength,
        cooldown_days = e.blockade_cooldown_days, cause = "bounty:" .. offer.id }
      item.influence_deltas[#item.influence_deltas + 1] = { station_id = offer.target_station, faction = offer.faction,
        delta = e.influence_aggressor }
      if offer.victim ~= nil and offer.victim ~= "" then
        item.influence_deltas[#item.influence_deltas + 1] = { station_id = offer.target_station, faction = offer.victim,
          delta = e.influence_victim }
      end
      item.aggression_deltas[1] = { faction = offer.faction, delta = e.aggression }
    end
  elseif offer.kind == "war_raider" then
    alive = fs.factions[offer.faction] ~= nil and fs.factions[offer.faction].at_war_with == offer.victim
    if alive then
      item.war_day_bonus[1] = { faction = offer.faction, enemy = offer.victim, days = e.war_days }
      item.influence_deltas[1] = { station_id = offer.target_station, faction = offer.faction, delta = e.influence_aggressor }
    end
  end
  if not alive then
    out.log[#out.log + 1] = { kind = "void", report_id = p.report_id, faction = offer.faction, offer_kind = offer.kind,
      station = offer.target_station }
    return
  end
  out.reports[#out.reports + 1] = item
  out.log[#out.log + 1] = { kind = "resolved_effect", report_id = p.report_id, offer_id = offer.id, offer_kind = offer.kind,
    faction = offer.faction, victim = offer.victim, station = offer.target_station,
    days = (offer.kind == "war_raider") and e.war_days or 0 }
end

-- Public API (stable)
-- Zoberie z `pending` vsetko s apply_day <= day (poradie apply_day, report_id), vrati
-- { external = { reports = {...} } | nil, price_events = {...}, log = {...} }. Mutuje iba bounty stav (pending, price_active,
-- stats). faction_state ostava nedotknuty (iba cita eventy).
function sb2_bounty_effects.collect(state, fs, universe, day, cfg, fcfg)
  local out = { reports = {}, price_events = {}, log = {} }
  local due, keep = {}, {}
  for i = 1, #state.pending do
    local p = state.pending[i]
    if p.apply_day <= day then due[#due + 1] = p else keep[#keep + 1] = p end
  end
  table.sort(due, function(a, b)
    if a.apply_day ~= b.apply_day then return a.apply_day < b.apply_day end
    return a.report_id < b.report_id
  end)
  state.pending = keep
  for i = 1, #due do
    local p = due[i]
    if p.source == "vanilla" then _vanilla(state, p, universe, day, cfg, fcfg, out)
    else _contract(state, p, fs, day, cfg, fcfg, out) end
  end
  _prunePrice(state, day, cfg)
  local events = out.price_events
  if #events > cfg.caps.hook_events_max then
    local dropped = #events - cfg.caps.hook_events_max
    for i = #events, cfg.caps.hook_events_max + 1, -1 do events[i] = nil end
    out.log[#out.log + 1] = { kind = "price_truncated", dropped = dropped }
  end
  return { external = (#out.reports > 0) and { reports = out.reports } or nil, price_events = out.price_events, log = out.log }
end

_G["sb2_bounty_effects"] = sb2_bounty_effects
return sb2_bounty_effects
