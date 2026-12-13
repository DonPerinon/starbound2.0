-- mod/scripts/sb2_bounty_contracts.lua
-- Ponuky frakcnych zakaziek (docs/bounty-integration.md 3.3): z faction_state vyrobi/zrusi ponuky
-- "Kapitan blokady" (aktivna blokada trvajuca >= min_event_days) a "Vojnovy najazdnik" (aktivna vojna).
-- Cisty modul: faction_state iba CITA (zapisuje ho vyhradne sb2_faction_rules), meni iba bounty stav.
-- Deterministicky (zoradene iteracie, id z next_offer_seq), bez PRNG. Ponuka je maly datovy zaznam bez quest arcu;
-- arc sa vyrobi az pri prijati na klientovi.
-- Used by: sb2_bounty_host (denny krok po FIS), testy
-- Performance: raz za ekonomicky den, O(eventy + frakcie + ponuky), < 1 ms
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

local sb2_bounty_contracts = {}

-- Internal: suradnice {x, y, z} z kluca "system_x_y_z" (alebo nil)
local function _coordsOf(system_key)
  local x, y, z = tostring(system_key):match("^system_(%-?%d+)_(%-?%d+)_(%-?%d+)$")
  if x == nil then return nil end
  return { tonumber(x), tonumber(y), tonumber(z) }
end
sb2_bounty_contracts.coordsOf = _coordsOf

-- Internal: pocet ponuk daneho eventu (vsetky stavy) a otvorena ponuka eventu
local function _eventOffers(state, kind, event_id)
  local total, open = 0, nil
  for _, id in ipairs(sb2_util.sortedKeys(state.offers)) do
    local o = state.offers[id]
    if o.kind == kind and o.event_id == event_id then
      total = total + 1
      if o.status == "open" then open = o end
    end
  end
  return total, open
end

-- Internal: je blokada eventu stale aktivna a ma silu?
local function _blockadeAlive(fs, ev_id, day)
  for i = 1, #fs.events do
    local ev = fs.events[i]
    if ev.id == ev_id then
      return ev.type == "blockade" and ev.expires_day > day and (ev.strength == nil or ev.strength > 0.0001), ev
    end
  end
  return false, nil
end

-- Internal: sleduje zaciatok vojny dvojice (kluc pair "a|b"), cisti ukoncene
local function _trackWars(state, fs, fcfg, day)
  local active = {}
  for _, id in ipairs(fstate.activeIds(fs, fcfg)) do
    local enemy = fs.factions[id].at_war_with
    if enemy ~= nil and fstate.isActive(fs, enemy, fcfg) then
      local a, b = id, enemy
      if b < a then a, b = b, a end
      active[a .. "|" .. b] = true
    end
  end
  for _, pair in ipairs(sb2_util.sortedKeys(active)) do
    if state.wars[pair] == nil then state.wars[pair] = { first_day = day } end
  end
  for _, pair in ipairs(sb2_util.sortedKeys(state.wars)) do
    if not active[pair] then state.wars[pair] = nil end
  end
  return active
end

-- Internal: je dvojica `pair` stale vo vojne?
local function _warAlive(fs, a, b)
  local fa, fb = fs.factions[a], fs.factions[b]
  return fa ~= nil and fb ~= nil and fa.at_war_with == b and fb.at_war_with == a
end

-- Internal: nova ponuka (zapise do stavu); vrati ju
local function _post(state, kind, fields, day)
  local id = string.format("bo_%04d", state.next_offer_seq)
  state.next_offer_seq = state.next_offer_seq + 1
  local offer = { id = id, kind = kind, created_day = day, status = "open" }
  for k, v in pairs(fields) do offer[k] = v end
  state.offers[id] = offer
  return offer
end

-- Public API (stable)
-- Denny krok (4): zanikle ponuky + nove. Vrati { posted = {offer...}, expired = {offer...} } (pre Event Log).
-- universe = sb2_trade_flow universe (known_stations pre suradnice); cfg = sb2_bounty_config; fcfg = sb2_factions.config.
function sb2_bounty_contracts.refresh(state, fs, universe, day, cfg, fcfg)
  local result = { posted = {}, expired = {} }
  local c = cfg.contracts
  -- 1) expiracia + obnova expires_day podla zivej udalosti
  for _, id in ipairs(sb2_util.sortedKeys(state.offers)) do
    local o = state.offers[id]
    if o.status == "open" then
      local alive = false
      if o.kind == "blockade_captain" then
        local ok, ev = _blockadeAlive(fs, o.event_id, day)
        alive = ok
        if ok then o.expires_day = ev.expires_day end
      elseif o.kind == "war_raider" then
        alive = _warAlive(fs, o.faction, o.victim)
      end
      if not alive then
        o.status, o.expired_day = "expired", day
        result.expired[#result.expired + 1] = o
      end
    end
  end
  local active_wars = _trackWars(state, fs, fcfg, day)
  if not cfg.enabled then return result end
  -- 2) nove ponuky; pocet otvorenych ponuk je strop
  local open_count = 0
  for _, o in pairs(state.offers) do if o.status == "open" then open_count = open_count + 1 end end
  local station_coords = {}
  for i = 1, #(universe.known_stations or {}) do
    local rec = universe.known_stations[i]
    station_coords[rec.station_id] = rec.world_coords
  end
  local k = c.kinds.blockade_captain
  if k ~= nil and k.enabled then
    for _, ev in ipairs(fstate.activeEvents(fs, day, "blockade")) do
      if open_count >= c.max_open_offers then break end
      local alive = ev.strength == nil or ev.strength > 0.0001
      if alive and fstate.isActive(fs, ev.faction, fcfg) and day - ev.started_day >= c.min_event_days
        and type(ev.regional_key) == "string" then
        local total, open = _eventOffers(state, "blockade_captain", ev.id)
        if open == nil and total < k.max_per_event then
          local offer = _post(state, "blockade_captain", { faction = ev.faction, victim = fstate.sphereOwner(fs, ev.target_station, fcfg) or "",
            event_id = ev.id, target_station = ev.target_station, system_key = ev.regional_key,
            world_coords = station_coords[ev.target_station] or _coordsOf(ev.regional_key), expires_day = ev.expires_day }, day)
          result.posted[#result.posted + 1] = offer
          open_count = open_count + 1
        end
      end
    end
  end
  k = c.kinds.war_raider
  if k ~= nil and k.enabled then
    for _, pair in ipairs(sb2_util.sortedKeys(active_wars)) do
      if open_count >= c.max_open_offers then break end
      local a, b = pair:match("^(.-)|(.+)$")
      local w = state.wars[pair]
      -- najazdnik = frakcia s aktivnou blokadou (skor vznikla); bez blokady nie je kam poslat hraca
      local chosen = nil
      for _, ev in ipairs(fstate.activeEvents(fs, day, "blockade")) do
        if (ev.faction == a or ev.faction == b) and type(ev.regional_key) == "string"
          and (chosen == nil) then chosen = ev end
      end
      local event_id = "war:" .. pair .. ":" .. tostring(w.first_day)
      if chosen ~= nil and day - w.first_day >= c.min_event_days then
        local total, open = _eventOffers(state, "war_raider", event_id)
        if open == nil and total < k.max_per_event then
          local victim = (chosen.faction == a) and b or a
          local offer = _post(state, "war_raider", { faction = chosen.faction, victim = victim, event_id = event_id,
            target_station = chosen.target_station, system_key = chosen.regional_key,
            world_coords = station_coords[chosen.target_station] or _coordsOf(chosen.regional_key),
            expires_day = chosen.expires_day }, day)
          result.posted[#result.posted + 1] = offer
          open_count = open_count + 1
        end
      end
    end
  end
  return result
end

-- Public API (stable)
-- Otvorene ponuky zoradene podla id (pre pane / odpoved sb2.universe.bountyOffers); station_names = { id = display_name }.
function sb2_bounty_contracts.openOffers(state, station_names)
  local out = {}
  for _, id in ipairs(sb2_util.sortedKeys(state.offers)) do
    local o = state.offers[id]
    if o.status == "open" then
      local copy = sb2_util.deepCopy(o)
      copy.station_name = station_names and station_names[o.target_station] or nil
      out[#out + 1] = copy
    end
  end
  return out
end

_G["sb2_bounty_contracts"] = sb2_bounty_contracts
return sb2_bounty_contracts
