-- mod/scripts/sb2_price_history.lua
-- Kruh dennych cien stanice (docs/price-history.md 1): ciste funkcie nad `state.history`
-- = { days, prices = {item = {..}}, arrivals = {item = {day}}, departures = {item = {day}} }.
-- Rad cien je zarovnany na KONIEC `days` (polozka pridana neskor ma kratsi rad).
-- Used by: sb2_market_state (zapis), sb2_price_graph (citanie)
-- Performance: cold path (denny krok, dorucenie, obchod); O(polozky * WINDOW_DAYS)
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

local sb2_price_history = {}

sb2_price_history.WINDOW_DAYS = 20
sb2_price_history.FLOW_KINDS = { "arrivals", "departures" }

-- Public API (stable)
function sb2_price_history.new()
  return { days = {}, prices = {}, arrivals = {}, departures = {} }
end

-- Internal: vyhodi dni starsie ako okno a zodpovedajuce ceny / konvoje
local function _prune(history, last_day)
  local oldest = last_day - sb2_price_history.WINDOW_DAYS + 1
  local days = history.days
  while days[1] ~= nil and days[1] < oldest do table.remove(days, 1) end
  for name, series in pairs(history.prices) do
    while #series > #days do table.remove(series, 1) end
    if #series == 0 then history.prices[name] = nil end
  end
  for _, kind in ipairs(sb2_price_history.FLOW_KINDS) do
    for name, list in pairs(history[kind]) do
      while list[1] ~= nil and list[1] < oldest do table.remove(list, 1) end
      if #list == 0 then history[kind][name] = nil end
    end
  end
end

-- Public API (stable)
-- Upsert cien dna `day`; prices = { item = cislo }. Den sa nesmie vratit dozadu.
function sb2_price_history.record(history, day, prices)
  sb2_util.require(type(day) == "number", "price history: day must be a number")
  local days = history.days
  local last = days[#days]
  sb2_util.require(last == nil or day >= last,
    "price history: day " .. day .. " is older than the last record " .. tostring(last))
  local append = last ~= day
  if append then days[#days + 1] = day end
  if append then
    -- polozka bez ceny v novom dni by sa posunula o den: jej rad sa zahodi
    for name in pairs(history.prices) do
      if prices[name] == nil then history.prices[name] = nil end
    end
  end
  for name, price in pairs(prices) do
    local series = history.prices[name]
    if series == nil then series = {}; history.prices[name] = series end
    local value = sb2_util.round(price)
    if append or #series == 0 then series[#series + 1] = value else series[#series] = value end
  end
  _prune(history, day)
end

-- Public API (stable): konvoj s polozkou `item` v den `day`; kind = "arrivals" | "departures"
function sb2_price_history.addFlow(history, kind, item, day)
  sb2_util.require(kind == "arrivals" or kind == "departures", "price history: bad flow kind " .. tostring(kind))
  local list = history[kind][item]
  if list == nil then list = {}; history[kind][item] = list end
  if list[#list] ~= day then list[#list + 1] = day end
  while #list > sb2_price_history.WINDOW_DAYS do table.remove(list, 1) end
end

-- Public API (stable): body polozky { { day, price } } od najstarsieho; bez historie prazdny zoznam
function sb2_price_history.series(history, item)
  local out = {}
  if type(history) ~= "table" then return out end
  local days, values = history.days or {}, history.prices and history.prices[item] or {}
  local offset = #days - #values
  for i = 1, #values do
    if days[offset + i] ~= nil then out[#out + 1] = { day = days[offset + i], price = values[i] } end
  end
  return out
end

-- Internal
local function _numberList(list, what)
  sb2_util.require(type(list) == "table", what .. " must be a list")
  for i = 1, #list do sb2_util.require(type(list[i]) == "number", what .. " must contain numbers") end
end

-- Public API (stable): strukturalna validacia (no silent failures)
function sb2_price_history.validate(history)
  sb2_util.require(type(history) == "table", "validate: history missing")
  _numberList(history.days, "validate: history.days")
  for _, field in ipairs({ "prices", "arrivals", "departures" }) do
    sb2_util.require(type(history[field]) == "table", "validate: history." .. field .. " missing")
    for name, list in pairs(history[field]) do
      _numberList(list, "validate: history." .. field .. "." .. tostring(name))
    end
  end
  return true
end

_G["sb2_price_history"] = sb2_price_history
return sb2_price_history
