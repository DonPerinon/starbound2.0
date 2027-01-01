-- mod/scripts/sb2_power_station.lua
-- Co robi vlastnena stanica (docs/player-power.md 6, faza P1): clo na dovoz (cenovy event s dovodom, vaha
-- konvojov, prijem z prichodov NPC konvojov) a osobne cenove riadky clenov (6.5). Cisty modul nad tabulkami.
-- Vyvozna politika a embargo (6.2) su zatial mimo (zavisia od reazcov I1, docs/player-power.md Status).
-- Used by: sb2_power_host, testy
-- Performance: cold path (raz za den), O(konvoje + vlastnene stanice)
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

local sb2_power_station = {}

local EPS = 1e-9
sb2_power_station.PRICE_LABEL = "co_tariff"

-- Public API (stable)
-- Povolena sadzba cla (presne jedna z tariff_steps, tolerancia 0.001) -> hodnota zo zoznamu alebo nil.
function sb2_power_station.tariffStep(cfg, pct)
  if type(pct) ~= "number" or pct ~= pct then return nil end
  for _, step in ipairs(cfg.station.tariff_steps) do
    if math.abs(step - pct) < 0.001 then return step end
  end
  return nil
end

-- Public API (stable)
-- Nasobok vahy ciela v scheduleri konvojov (6.1): 1 - factor x clo, najmenej 0.
function sb2_power_station.routeWeight(cfg, tariff)
  return math.max(0, 1 - cfg.station.tariff_convoy_factor * (tariff or 0))
end

-- Public API (stable)
-- Kategorie, ktore stanica dovaza (vsetky sledovane okrem `exports`). Prazdny zoznam = nic.
function sb2_power_station.imports(categories, exports)
  local out, skip = {}, {}
  for _, c in ipairs(exports or {}) do skip[c] = true end
  for _, c in ipairs(categories or {}) do
    if not skip[c] then out[#out + 1] = c end
  end
  table.sort(out)
  return out
end

-- Public API (stable)
-- Cenovy event cla do hook-inboxu stanice (regional event `co_tariff`, dovod reason.power_tariff). Clo 0 = event
-- s magnitudou 0 na 1 den (zrusi predosly). nil = stanica nic nedovaza.
function sb2_power_station.priceEvent(cfg, station_id, tariff, day, company, imports)
  if #imports == 0 then return nil end
  local s = cfg.station
  local magnitude = tariff * s.tariff_pass
  local ev = { type = "regional_event", day = day, station_id = station_id, label = sb2_power_station.PRICE_LABEL,
    magnitude = magnitude, categories = sb2_util.deepCopy(imports),
    expires_day = day + (tariff > 0 and s.tariff_event_days or 1) }
  if tariff > 0 then
    ev.reason = { key = "reason.power_tariff", params = { { value = sb2_util.round(magnitude * 100) },
      { value = tostring(company) }, { value = sb2_util.round(tariff * 100) } } }
  end
  return ev
end

-- Public API (stable)
-- Hodnota nakladu konvoja: sum(kusy x cena FU); bez ceny cargo_unit_px za kus.
function sb2_power_station.cargoValue(cfg, convoy, base_price)
  local total = 0
  for _, name in ipairs(sb2_util.sortedKeys(convoy.items or {})) do
    local count = convoy.items[name]
    local price = base_price ~= nil and base_price(name) or nil
    if type(price) ~= "number" or price ~= price or price <= 0 then price = cfg.station.cargo_unit_px end
    if type(count) == "number" and count > 0 then total = total + count * price end
  end
  return total
end

-- Public API (stable)
-- Prijem z cla za den (6.1): NPC konvoje s cielom na vlastnenej stanici, ktore dnes dorazili (nie stratene,
-- nie odlozene bez vyhodnotenia). owned = { [sid] = { tariff, blockaded } }, exempt = { [faction] = true }
-- (aliancia). Vrati { [sid] = { px, n } } a celkovu sumu.
function sb2_power_station.tariffIncome(cfg, convoys, owned, day, base_price, exempt)
  local out, total = {}, 0
  for i = 1, #(convoys or {}) do
    local c = convoys[i]
    local o = owned[c.dest_station]
    if o ~= nil and c.arrive_day == day and c.status ~= "lost" and not (c.arrival_deferred and not c.resolved)
        and o.tariff > EPS and not o.blockaded and not (exempt and exempt[c.faction]) and c.operator == nil then
      local px = math.floor(sb2_power_station.cargoValue(cfg, c, base_price) * o.tariff * cfg.station.tariff_collect + 0.5)
      if px > 0 then
        local e = out[c.dest_station]
        if e == nil then e = { px = 0, n = 0 }; out[c.dest_station] = e end
        e.px, e.n = e.px + px, e.n + 1
        total = total + px
      end
    end
  end
  return out, total
end

_G["sb2_power_station"] = sb2_power_station
return sb2_power_station
