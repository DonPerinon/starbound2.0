-- mod/scripts/sb2_economy_clock.lua
-- Ekonomicke hodiny z odohraneho casu (docs/m4-decision-options.md 2.0.3), nezavisle od
-- world.day() (to je per svet). Universe stav drzi `clock_seconds`; host pripocitava `dt`
-- z update a z hodin dostane den = floor(clock_seconds / tick_realtime_seconds).
-- Pomenovanie (m4 doc 6 bod 2): config kluc ostava `tick_realtime_seconds`
-- (sb2_economy.config, "sekund odohraneho casu na jeden ekonomicky den"). Clamp dt
-- je `max_clock_step_seconds` (sb2_economy_day.config).
-- Used by: sb2_economy_day.playedStep, engine day tick host (M5)
-- Performance: hot-ish (volane z update raz za ~sekundu): par aritmetickych operacii, bez alokacii
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

-- Internal: nacita zavislost v Starbounde (asset cesta, modul sa registruje ako
-- global) aj v standalone Lua (package.path, modul vracia tabulku).
local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_util = sb2_load("sb2_util")

local sb2_economy_clock = {}

-- horna hranica hodin v dnoch (rovnaka ako sb2_economy_day.dayFromClock)
local MAX_DAYS = 1e9

-- Internal
local function _isNumber(v)
  return type(v) == "number" and v == v and v > -math.huge and v < math.huge
end

-- Public API (stable)
-- cfg = { tick_realtime_seconds (> 0), max_clock_step_seconds (> 0) }
function sb2_economy_clock.validateConfig(cfg)
  sb2_util.require(type(cfg) == "table", "clock config must be a table")
  for _, name in ipairs({ "tick_realtime_seconds", "max_clock_step_seconds" }) do
    sb2_util.require(_isNumber(cfg[name]) and cfg[name] > 0,
      "clock config: '" .. name .. "' must be a number > 0")
  end
  return true
end

-- Public API (stable)
-- Ekonomicky den z odohranych sekund (cele cislo >= 0).
function sb2_economy_clock.dayFromSeconds(seconds, cfg)
  sb2_economy_clock.validateConfig(cfg)
  sb2_util.require(_isNumber(seconds) and seconds >= 0 and seconds / cfg.tick_realtime_seconds < MAX_DAYS,
    "dayFromSeconds: seconds must be a finite number >= 0, got " .. tostring(seconds))
  return math.floor(seconds / cfg.tick_realtime_seconds)
end

-- Public API (stable)
-- Sekundy od zaciatku daneho dna (cele cislo dna) – pre seed starych universe a debug.
function sb2_economy_clock.secondsAtDay(day, cfg)
  sb2_economy_clock.validateConfig(cfg)
  sb2_util.require(_isNumber(day) and day >= 0 and day == math.floor(day), "secondsAtDay: day must be an integer >= 0")
  return day * cfg.tick_realtime_seconds
end

-- Public API (stable)
-- Zabezpeci universe.clock_seconds. Chybajuce (stary stav, novy svet) sa zaseje z
-- economy_last_day / current_day, aby hodiny nikdy nesli pod uz odsimulovany den.
function sb2_economy_clock.ensure(universe, cfg)
  sb2_util.require(type(universe) == "table", "clock.ensure: universe must be a table")
  if universe.clock_seconds == nil then
    local day = universe.economy_last_day or universe.current_day or 0
    universe.clock_seconds = sb2_economy_clock.secondsAtDay(day, cfg)
  end
  sb2_util.require(_isNumber(universe.clock_seconds) and universe.clock_seconds >= 0,
    "universe.clock_seconds must be a finite number >= 0")
  return universe.clock_seconds
end

-- Public API (stable)
-- Posunie hodiny o `dt` sekund odohraneho casu. dt mimo rozsahu sa neignoruje ticho:
--   dt nie je konecne cislo -> error; dt < 0 -> posun 0, reason "negative_dt";
--   dt > max_clock_step_seconds -> clamp, reason "clamped" (skok po lagu / pauze).
-- Vrati { day, seconds, applied, reason = nil|"negative_dt"|"clamped" }.
function sb2_economy_clock.advance(universe, dt, cfg)
  sb2_economy_clock.validateConfig(cfg)
  sb2_util.require(_isNumber(dt), "clock.advance: dt must be a finite number, got " .. tostring(dt))
  sb2_economy_clock.ensure(universe, cfg)
  local applied, reason = dt, nil
  if dt < 0 then
    applied, reason = 0, "negative_dt"
  elseif dt > cfg.max_clock_step_seconds then
    applied, reason = cfg.max_clock_step_seconds, "clamped"
  end
  universe.clock_seconds = universe.clock_seconds + applied
  return { day = sb2_economy_clock.dayFromSeconds(universe.clock_seconds, cfg),
    seconds = universe.clock_seconds, applied = applied, reason = reason }
end

-- Public API (stable)
-- Kolko sekund zostava do dalsieho ekonomickeho dna (pre UI / debug).
function sb2_economy_clock.secondsToNextDay(universe, cfg)
  local seconds = sb2_economy_clock.ensure(universe, cfg)
  local tick = cfg.tick_realtime_seconds
  return tick - (seconds - math.floor(seconds / tick) * tick)
end

_G["sb2_economy_clock"] = sb2_economy_clock
return sb2_economy_clock
