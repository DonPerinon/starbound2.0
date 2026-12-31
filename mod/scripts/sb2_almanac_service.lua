-- mod/scripts/sb2_almanac_service.lua
-- Planovanie predpovede v universe hostovi (docs/galactic-almanac.md 6.2): job po dennom kroku (jeden
-- krok na update), cache vysledku, `rev`, obmedzenie prepoctov, odpoved na sb2.universe.almanac a
-- diag udaje. Forecast zije iba v pamati. Chyba jobu = "failed" pre dany den, ekonomika bezi dalej.
-- Used by: sb2_universe_host
-- Performance: cold path; tick bez prace = dve porovnania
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
local sb2_config = sb2_load("sb2_config")
local sb2_supply = sb2_load("sb2_supply")
local sb2_almanac = sb2_load("sb2_almanac")

local sb2_almanac_service = {}
local Service = {}
Service.__index = Service

local function _log(self, msg, level)
  if self.env.log then self.env.log(msg, level or "info") end
end

-- Public API (stable)
-- env = { log(msg, level), now() -> sekundy (os.time), clock() -> sekundy CPU (os.clock) | nil,
--         contracts() -> contract host | nil }. Chybny config = almanach vypnuty s jasnou chybou.
function sb2_almanac_service.new(env)
  sb2_util.require(type(env) == "table" and type(env.now) == "function", "almanac service: env.now required")
  local self = setmetatable({ env = env, rev = 0, job = nil, forecast = nil, last_start = nil, failed_day = nil,
    restarts = 0 },
    Service)
  local ok, err = pcall(function()
    self.cfg = sb2_almanac.loadConfig()
    local th = sb2_config.load("/configs/sb2_event_log.config").thresholds
    self.thresholds = { shortage_low = th.shortage_low, surplus_high = th.surplus_high }
  end)
  if not ok then
    self.cfg = nil
    _log(self, "[SB2_ALMANAC] disabled, bad config: " .. tostring(err), "error")
  elseif self.cfg.enabled then
    _log(self, "[SB2_ALMANAC] running, horizon " .. self.cfg.horizon_days .. " days")
  end
  return self
end

function Service:isEnabled() return self.cfg ~= nil and self.cfg.enabled end

-- Public API (stable): stav sa zmenil (obchod, report, zmluva...), najblizsia poziadavka prepocita
function Service:bump() self.rev = self.rev + 1 end

local function _start(self, core)
  self.last_start = self.env.now()
  local ok, job = pcall(sb2_almanac.newJob, core.universe, core.faction, core.ctx, self.cfg,
    { log = self.env.log, clock = self.env.clock, rev = self.rev })
  if ok then self.job = job
  else
    self.failed_day = core:day()
    _log(self, "[SB2_ALMANAC] error: forecast could not start on day " .. core:day() .. ": " .. tostring(job), "error")
  end
end

-- Public API (stable)
-- Volane z update hosta: jeden krok jobu, pripadne start po novom dni (eager_after_day).
function Service:tick(core)
  if not self:isEnabled() then return end
  local day = core:day()
  local job = self.job
  -- den alebo cely universe sa zmenil pocas jobu: tien sa zahodi (zije iba v coroutine jobu)
  if job ~= nil and (job.day ~= day or job.universe ~= core.universe) then job, self.job = nil, nil end
  -- zmena stavu pocas kopirovania: odznova, nech kopia nemieša stary a novy stav (najviac 3x)
  if job ~= nil and job.copying and job.rev ~= self.rev and self.restarts < 3 then
    self.restarts = self.restarts + 1
    self.job = nil
    _start(self, core)
    return
  end
  if job == nil then
    if self.cfg.eager_after_day and self.failed_day ~= day and (self.forecast == nil or self.forecast.day ~= day)
        and core.universe.economy_last_day ~= nil then
      _start(self, core)
    end
    return
  end
  local ok, done = pcall(job.step)
  if not ok then
    self.job, self.failed_day = nil, day
    _log(self, "[SB2_ALMANAC] error: forecast failed on day " .. day .. " in phase " .. tostring(job.phase) .. ": " .. tostring(done), "error")
  elseif done then
    self.job, self.forecast, self.restarts = nil, job.forecast, 0
  end
end

-- Public API (stable): odpoved na sb2.universe.almanac { v, station_id }
function Service:request(core, args)
  if not self:isEnabled() then return { ok = false, reason = "disabled" } end
  if type(args) ~= "table" or args.v ~= sb2_almanac.PROTOCOL_VERSION or type(args.station_id) ~= "string" then
    return { ok = false, reason = "bad_request" }
  end
  if core.universe.economy_last_day == nil then return { ok = false, reason = "computing" } end
  local day = core:day()
  local f = self.forecast
  local fresh = f ~= nil and f.day == day
  local stale = fresh and f.rev ~= self.rev
  if (not fresh or stale) and self.job == nil and self.failed_day ~= day
      and (not fresh or self.env.now() - (self.last_start or -1e18) >= self.cfg.min_recompute_seconds) then
    _start(self, core)
  end
  if not fresh then
    if self.failed_day == day then return { ok = false, reason = "failed" } end
    return { ok = false, reason = "computing" }
  end
  local contracts = self.env.contracts and self.env.contracts() or nil
  local scfg = core.ctx.supply_cfg
  local reply = sb2_almanac.slice(f, args.station_id, self.cfg, {
    factions = core.ctx.factions, thresholds = self.thresholds, universe = core.universe, log = self.env.log,
    price_factor = function(level) return sb2_supply.priceFactor(level, scfg) end,
    contracts = contracts and contracts.state and { cfg = contracts.env.cfg, state = contracts.state } or nil })
  if reply.ok then
    reply.stale = stale or nil
  end
  return reply
end

-- Public API (stable): riadok /sb2 status alebo nil (este nic)
function Service:diagInfo()
  if not self:isEnabled() then return { disabled = true } end
  local f = self.forecast
  if f == nil then return { pending = true } end
  local days = {}
  for i = 1, #f.computed.days_ms do days[i] = string.format("%.1f", f.computed.days_ms[i]) end
  return { copy = f.computed.copy_ms and string.format("%.1f", f.computed.copy_ms) or "?",
    days = #days > 0 and table.concat(days, " ") or "?",
    index = f.computed.index_ms and string.format("%.1f", f.computed.index_ms) or "?",
    kb = math.ceil(f.bytes / 1024), day = f.day, rev = f.rev, slices = f.computed.slices,
    max = string.format("%.1f", f.computed.max_slice_ms) }
end

_G["sb2_almanac_service"] = sb2_almanac_service
return sb2_almanac_service
