-- mod/scripts/sb2_contract_view.lua
-- Data pre UI a zrkadlo (docs/delivery-contracts.md 4.2, 8): zoznam zmluv s casom v sekundach hrania, konvoje
-- na ceste, predpoved efektu, kompaktny zrkadlovy zaznam `k/<id>`. Cisty modul.
-- Used by: sb2_contract_host, sb2_market_pane, testy
-- Performance: cold path (otvorenie zalozky, publish zrkadla)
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
local sb2_contract_state = sb2_load("sb2_contract_state")

local sb2_contract_view = {}

-- Internal: konvoje s tovarom zmluvy, ktore este len pridu
local function _convoys(universe, c, day)
  local out = {}
  for i = 1, #(universe.trade_flows or {}) do
    local v = universe.trade_flows[i]
    local n = v.items and v.items[c.item]
    if n and v.status ~= "lost" and v.dest_station == c.station_id and v.arrive_day > day then
      out[#out + 1] = { from = v.source_station, day = v.arrive_day, count = n,
        risk = v.risk and sb2_util.round(100 * v.risk.p) or nil }
    end
  end
  table.sort(out, function(a, b) return a.day < b.day end)
  return out
end

-- Internal: posledny konvoj s tovarom zmluvy, prepadnuty od jej vypisania (alebo nil)
local function _lostConvoy(universe, c, names)
  local best = nil
  for i = 1, #(universe.trade_flows or {}) do
    local v = universe.trade_flows[i]
    local n = v.items and v.items[c.item]
    if n and v.status == "lost" and v.dest_station == c.station_id and v.lost.day > c.posted_day
        and (best == nil or v.lost.day > best.day) then
      best = { from = names[v.source_station] or v.source_station, day = v.lost.day, count = n }
    end
  end
  return best
end

-- Public API (stable)
-- Zoznam zmluv pre klienta: otvorene (podla terminu), potom uzavrete (najnovsie prve).
-- clock = { day_seconds = dlzka ekonomickeho dna, now = universe.clock_seconds }
function sb2_contract_view.list(state, universe, day, clock)
  local names = {}
  for i = 1, #(universe.known_stations or {}) do
    local rec = universe.known_stations[i]
    names[rec.station_id] = rec.display_name
  end
  local out = {}
  local ids = sb2_contract_state.ids(state)
  for i = 1, #ids do
    local c = state.contracts[ids[i]]
    local left = nil
    if c.status == "open" then left = math.max(0, c.expires_day * clock.day_seconds - clock.now) end
    out[#out + 1] = { id = c.id, template = c.template, station_id = c.station_id,
      station_name = c.station_name or names[c.station_id], category = c.category, item = c.item,
      quantity = c.quantity, remaining = c.remaining, reserved = sb2_contract_state.reserved(state, c.id),
      unit_reward = c.unit_reward, ref_price = c.ref_price, issuer = c.issuer, expires_day = c.expires_day,
      posted_day = c.posted_day, seconds_left = left, status = c.status, why = sb2_util.deepCopy(c.why),
      effects = sb2_util.deepCopy(c.effects), baseline = c.baseline, delivered = c.price_effect.delivered_total,
      contributions = sb2_util.deepCopy(c.contributions),
      convoys = c.status == "open" and _convoys(universe, c, day) or {},
      lost_convoy = c.status == "open" and _lostConvoy(universe, c, names) or nil }
  end
  table.sort(out, function(a, b)
    local ao, bo = a.status == "open", b.status == "open"
    if ao ~= bo then return ao end
    if ao and a.expires_day ~= b.expires_day then return a.expires_day < b.expires_day end
    return sb2_contract_state.idLess(b.id, a.id)
  end)
  return out
end

-- Public API (stable)
-- Predpoved po dodani dalsich `count` kusov: { price_pct (zaporne), days, influence_pct }.
function sb2_contract_view.predict(c, count)
  local e = c.effects
  local total = (c.delivered or 0) + count
  return { price_pct = -sb2_util.round(100 * math.min(e.price_max, e.price_per_baseline * total / math.max(1, c.baseline))),
    days = e.price_days,
    influence_pct = sb2_util.round(1000 * e.influence_issuer * math.min(1, total / math.max(1, c.quantity))) / 10 }
end

-- Public API (stable): sekundy hrania -> hodiny, minuty (zaokruhlene na minuty hore)
function sb2_contract_view.playTime(seconds)
  local minutes = math.ceil(math.max(0, seconds) / 60)
  return math.floor(minutes / 60), minutes % 60
end

-- Public API (stable)
-- Zrkadlove zaznamy `k/<id>` (kompaktne, ~150 B).
function sb2_contract_view.mirrorEntries(state, universe, day)
  local out = {}
  for id, c in pairs(state.contracts) do
    local cv = {}
    if c.status == "open" then
      local list = _convoys(universe, c, day)
      for i = 1, math.min(2, #list) do cv[i] = { a = list[i].day, n = list[i].count } end
    end
    out["k/" .. id] = { st = c.station_id, it = c.item, q = c.quantity, r = c.remaining, rw = c.unit_reward,
      ex = c.expires_day, f = c.issuer, w = c.why.key:match("([^.]+)$"), cv = #cv > 0 and cv or nil, s = c.status }
  end
  return out
end

_G["sb2_contract_view"] = sb2_contract_view
return sb2_contract_view
