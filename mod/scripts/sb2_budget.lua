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
  function slicer.step()
    if coroutine.status(co) == "dead" then return true end
    s.units, s.t0 = 0, s.clock and s.clock() or 0
    current = s
    local ok, err = coroutine.resume(co)
    current = nil
    if not ok then error(err, 0) end
    slicer.slices = slicer.slices + 1
    return coroutine.status(co) == "dead"
  end
  return slicer
end

_G["sb2_budget"] = sb2_budget
return sb2_budget
