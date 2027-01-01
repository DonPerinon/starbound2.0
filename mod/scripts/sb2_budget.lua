-- mod/scripts/sb2_budget.lua
-- Rozpoctovane krajanie dlhej prace cez coroutine (docs/galactic-almanac.md 7): kod vola sb2_budget.tick()
-- na hraniciach jednotiek prace; mimo rezu je to no-op, takze zivy ekonomicky krok sa nemeni.
-- tick() sa NESMIE volat z funkcie pod pcall alebo z komparatora (Lua 5.1 neyielduje cez C hranicu).
-- Used by: sb2_almanac, sb2_almanac_price; tick: sb2_economy_day, sb2_trade_flow, sb2_supply,
-- sb2_faction_rules, sb2_market_state, sb2_chains
-- Performance: tick mimo rezu = jedno porovnanie
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local sb2_budget = {}
local unpack = unpack or table.unpack -- Lua 5.1 global vs 5.2+ table.unpack

local current = nil -- prave beziaci rez (iba pocas resume)

-- Public API (stable): hranica jednotky prace
function sb2_budget.tick()
  local s = current
  if s == nil then return end
  s.units = s.units + 1
  if s.clock then
    if s.clock() - s.t0 >= s.seconds then coroutine.yield() end
  elseif s.units >= s.max_units then
    coroutine.yield()
  end
end

-- Public API (stable): vynuteny koniec rezu (hranica fazy)
function sb2_budget.cut()
  if current ~= nil then coroutine.yield() end
end

-- Public API (stable)
-- pcall pre jednu nedelitelnu jednotku prace (hook). Vracia presne to, co pcall. Pocas rezu sa funkcia
-- NEvykona v coroutine: poziada sa o nu a spravi ju slicer.step() na hlavnom vlakne. Dovody: Lua 5.1
-- neyielduje cez pcall a engine (OpenStarbound) urcuje mod pre root.*ModStorage zo zasobnika HLAVNEHO
-- vlakna, takze zapis z coroutine by pristal v ulozisku modu, ktory coroutine spustil (dennik modu
-- starbound-2.0-history by sa citaj/pisal v nespravnom kontajneri).
function sb2_budget.pcall(fn, ...)
  if current == nil then return pcall(fn, ...) end
  local reply = coroutine.yield({ call = fn, args = { n = select("#", ...), ... } })
  return unpack(reply, 1, reply.n)
end

-- Public API (stable): hlboka kopia s tickom po tabulkach; zdroj sa pocas kopie nesmie menit
function sb2_budget.copy(value)
  if type(value) ~= "table" then return value end
  local out = {}
  for k, v in pairs(value) do out[k] = sb2_budget.copy(v) end
  sb2_budget.tick()
  return out
end

-- Public API (stable)
-- opts = { clock = fn() -> sekundy | nil, ms = rozpocet rezu, units = strop jednotiek bez hodin }.
-- slicer.step() spravi jeden rez, vrati true po dokonceni fn; chyba z fn sa propaguje.
function sb2_budget.new(fn, opts)
  opts = opts or {}
  local co = coroutine.create(fn)
  local s = { clock = opts.clock, seconds = (opts.ms or 1) / 1000 - 1e-9, max_units = opts.units or 40,
    units = 0, t0 = 0 }
  local slicer = { slices = 0 }
  local reply = nil -- vysledok poslednej sb2_budget.pcall, ktory este coroutine nedostala
  function slicer.step()
    if coroutine.status(co) == "dead" then return true end
    s.units, s.t0 = 0, s.clock and s.clock() or 0
    while true do
      local value = reply
      reply, current = nil, s
      local ok, request = coroutine.resume(co, value)
      current = nil
      if not ok then error(request, 0) end
      if coroutine.status(co) == "dead" or type(request) ~= "table" then break end -- koniec / rozpocet
      -- nedelitelna jednotka mimo coroutine (sb2_budget.pcall)
      local function pack(...) return { n = select("#", ...), ... } end
      reply = pack(pcall(request.call, unpack(request.args, 1, request.args.n)))
      s.units = s.units + 1
      if s.clock then
        if s.clock() - s.t0 >= s.seconds then break end
      elseif s.units >= s.max_units then
        break
      end
    end
    slicer.slices = slicer.slices + 1
    return coroutine.status(co) == "dead"
  end
  return slicer
end

_G["sb2_budget"] = sb2_budget
return sb2_budget
