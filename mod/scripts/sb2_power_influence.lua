-- mod/scripts/sb2_power_influence.lua
-- Zdroje vplyvu firmy (docs/player-power.md 4.2, 4.4, 4.5): obchod clenov, zmluvy, eskorty, investicia,
-- zanedbanie, nezaplatena sprava; cena investicie a predpoved. Cisty modul nad tabulkami.
-- Vplyv sam NEZAPISUJE: vracia delty, ktore aplikuje FIS (sb2_faction_rules.applyExternal).
-- Used by: sb2_power_host, testy
-- Performance: cold path; O(stanice s aktivitou firmy)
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

local sb2_power_influence = {}

local EPS = 1e-9
sb2_power_influence.SOURCE_ORDER = { "trade", "contract", "escort", "invest", "neglect", "unpaid_garrison", "besieged",
  "raided" }

local function _int(v) return type(v) == "number" and v == v and v == math.floor(v) and v >= 0 and v < 1e12 end

-- Public API (stable)
-- Cisty objem obchodu clena (rovnake pravidlo ako reputacia 4.2): na (hrac, stanica, predmet) sa pocita iba
-- prirastok |nakup - predaj|, takze nakup a spatny predaj nic nedaju. `acct` je dnesny ucet, vrati pridane px.
function sb2_power_influence.tradeVolume(acct, uuid, station_id, kind, lines)
  if type(lines) ~= "table" or #lines > 16 or (kind ~= "buy" and kind ~= "sell") then return nil end
  for i = 1, #lines do
    local l = lines[i]
    if type(l) ~= "table" or type(l.item) ~= "string" or l.item == "" or not _int(l.total) then return nil end
  end
  local volume = 0
  for i = 1, #lines do
    local key = uuid .. "|" .. station_id .. "|" .. lines[i].item
    local a = acct[key]
    if a == nil then a = { 0, 0, 0 }; acct[key] = a end
    local side = kind == "buy" and 1 or 2
    a[side] = a[side] + lines[i].total
    local gain = math.max(0, math.abs(a[1] - a[2]) - a[3])
    a[3] = a[3] + gain
    volume = volume + gain
  end
  return volume
end

-- Public API (stable)
-- Podiel clenov na uzavretej zmluve (0..1): ich kusy / max(mnozstvo, sucet dodavok).
function sb2_power_influence.contractShare(c, is_member)
  local delivered, mine = 0, 0
  for _, n in pairs(c.contributions or {}) do delivered = delivered + n end
  for uuid, n in pairs(c.contrib_uuid or {}) do
    if is_member(uuid) then mine = mine + n end
  end
  local denom = math.max(c.quantity or 0, delivered, 1)
  return math.min(1, mine / denom)
end

-- Public API (stable)
-- Delty vplyvu jedneho dna. inputs = {
--   day, known = { [sid] = true }, co = { [sid] = vplyv firmy }, owned = { [sid] = true },
--   unpaid = { [sid] = true }, last_src = { [sid] = den } (MUTUJE sa),
--   trade = { [sid] = px }, contracts = { [sid] = { share_delta, ... } }, escort = { [sid] = pocet },
--   invest = { [sid] = delta }, besieged = { [sid] = true }, raided = { [sid] = true } }
-- Vrati { [sid] = { total = delta, src = { {key, delta}, ... } } }.
function sb2_power_influence.sources(cfg, inputs)
  local inf = cfg.influence
  local out = {}
  local function add(sid, key, delta)
    if not inputs.known[sid] or math.abs(delta) < EPS then return end
    local e = out[sid]
    if e == nil then e = { total = 0, src = {} }; out[sid] = e end
    e.total = e.total + delta
    e.src[#e.src + 1] = { key, delta }
    if delta > 0 then inputs.last_src[sid] = inputs.day end
  end
  for _, sid in ipairs(sb2_util.sortedKeys(inputs.trade or {})) do
    add(sid, "trade", math.min(inf.trade_cap, inputs.trade[sid] / 1000 * inf.trade_per_1000px))
  end
  for _, sid in ipairs(sb2_util.sortedKeys(inputs.contracts or {})) do
    local sum = 0
    for _, d in ipairs(inputs.contracts[sid]) do sum = sum + d end
    add(sid, "contract", math.min(inf.contract_cap, sum))
  end
  for _, sid in ipairs(sb2_util.sortedKeys(inputs.escort or {})) do
    add(sid, "escort", math.min(inf.escort_cap, inputs.escort[sid] * inf.escort_contract))
  end
  for _, sid in ipairs(sb2_util.sortedKeys(inputs.invest or {})) do
    add(sid, "invest", math.min(inf.invest_cap, inputs.invest[sid]))
  end
  -- zanedbanie: stanica s vplyvom firmy, na ktorej neds_days nebol ziadny kladny zdroj
  for _, sid in ipairs(sb2_util.sortedKeys(inputs.co or {})) do
    if inputs.co[sid] > 0 and inputs.known[sid] then
      if inputs.last_src[sid] == nil then
        inputs.last_src[sid] = inputs.day
      elseif inputs.day - inputs.last_src[sid] >= inf.neglect_days then
        add(sid, "neglect", -(inputs.owned[sid] and inf.neglect_owned or inf.neglect))
      end
    end
  end
  for _, sid in ipairs(sb2_util.sortedKeys(inputs.unpaid or {})) do
    add(sid, "unpaid_garrison", -inf.unpaid_garrison)
  end
  -- P1: obliehana vlastnena stanica (blokada NPC frakcie) a napad najateho gangu z predosleho dna
  for _, sid in ipairs(sb2_util.sortedKeys(inputs.besieged or {})) do
    add(sid, "besieged", -inf.besieged)
  end
  for _, sid in ipairs(sb2_util.sortedKeys(inputs.raided or {})) do
    add(sid, "raided", -inf.raided)
  end
  return out
end

-- Public API (stable)
-- Cena za 0.01 vplyvu (4.4): zaklad x tier x (1 + 2 x vplyv firmy).
function sb2_power_influence.investPointPrice(cfg, tier, co)
  return cfg.influence.invest_px_per_point * tier * (1 + 2 * co)
end

-- Public API (stable)
-- Investicia `px` pri uz zaradenom `pending` (dnesny strop). Vrati pct (delta 0..1) a skutocne uctovane px
-- (pri strope sa uctuje iba to, co sa pouzije). pct 0 = strop vycerpany.
function sb2_power_influence.invest(cfg, px, tier, co, pending)
  local room = cfg.influence.invest_cap - pending
  if room <= EPS then return 0, 0 end
  local price = sb2_power_influence.investPointPrice(cfg, tier, co + pending)
  local pct = px / price * 0.01
  if pct > room then
    return room, math.min(px, math.ceil(room / 0.01 * price - EPS))
  end
  return pct, px
end

-- Internal: priemerna zmena hodnoty za posledne (max) 3 dni logu
local function _rate(log, field)
  local n = #log
  if n < 2 then return nil end
  local first = math.max(1, n - 3)
  return (log[n][field] - log[first][field]) / (n - first)
end

-- Public API (stable)
-- Priemerne denne tempo firmy a najsilnejsieho supera (nil = malo dat).
function sb2_power_influence.rates(log)
  if log == nil then return nil, nil end
  return _rate(log, "co"), _rate(log, "rival")
end

-- Public API (stable)
-- Predpoved (4.5). st = { owned, lead_days, loss_days }. Vrati { kind, days } kde kind =
-- "unknown" | "takeover_in" | "takeover_never" | "held" | "loss_in".
function sb2_power_influence.forecast(cfg, st, log)
  local tk = cfg.takeover
  if st.owned then
    if (st.loss_days or 0) > 0 then return { kind = "loss_in", days = math.max(tk.loss_days - st.loss_days, 1) } end
    return { kind = "held" }
  end
  if log == nil or #log == 0 then return { kind = "unknown" } end
  local last = log[#log]
  local need_co = tk.threshold - last.co
  local need_lead = tk.margin - (last.co - last.rival)
  if need_co <= EPS and need_lead <= EPS then
    return { kind = "takeover_in", days = math.max(tk.days - (st.lead_days or 0), 1) }
  end
  local rate, rival_rate = sb2_power_influence.rates(log)
  if rate == nil then return { kind = "unknown" } end
  local d = 0
  if need_co > EPS then
    if rate <= EPS then return { kind = "takeover_never" } end
    d = math.ceil(need_co / rate - EPS)
  end
  if need_lead > EPS then
    local lead_rate = rate - rival_rate
    if lead_rate <= EPS then return { kind = "takeover_never" } end
    d = math.max(d, math.ceil(need_lead / lead_rate - EPS))
  end
  return { kind = "takeover_in", days = d + tk.days - 1 }
end

_G["sb2_power_influence"] = sb2_power_influence
return sb2_power_influence
