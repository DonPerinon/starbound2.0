-- mod/scripts/sb2_bounty_host.lua
-- Serverovy stavovy obal Bounty Integration (docs/bounty-integration.md 3.4, 5): drzi `sb2_bounty_state`, prijima reporty od
-- hracov (sb2.universe.bountyReport), odpoveda na ponuky zakaziek (sb2.universe.bountyOffers) a zapaja sa do dennika
-- ekonomiky cez `ctx.bounty` (sb2_economy_day.universeDay: beforeFaction pred FIS, afterFaction po FIS). Do Galaxy Event Logu
-- pise typy `bounty.*` (host je jediny zapisovatel stavu aj tychto zaznamov). Ziadne engine API: ulozisko (inner.load/save),
-- Event Log (get_log) aj cas sa injectuju.
-- Fail-closed (docs 7): poskodeny alebo neznamy `sb2_bounty_state` = bounty sa vypne (P0 log), subor sa NEPREPISE;
-- ekonomika a FIS bezia dalej. Chyba v dennom kroku vypne bounty pre session (efekty by sa inak mohli aplikovat dvakrat).
-- Used by: sb2_universe_host (make_bounty), testy
-- Performance: raz za ekonomicky den + raz za report; zapis iba pri zmene (dirty)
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
local sb2_bounty_config = sb2_load("sb2_bounty_config")
local sb2_bounty_state = sb2_load("sb2_bounty_state")
local sb2_bounty_contracts = sb2_load("sb2_bounty_contracts")
local sb2_bounty_effects = sb2_load("sb2_bounty_effects")

local sb2_bounty_host = {}
local Host = {}
Host.__index = Host

-- i18n kluce chyb odpovedi (rovnaky vzor ako sb2_event_emit.ERR_*)
sb2_bounty_host.ERR_UNAVAILABLE = "bounty.error.unavailable"
sb2_bounty_host.ERR_BAD_REQUEST = "bounty.error.bad_request"

-- Internal
local function _log(self, msg, level) self.env.log("[SB2_BOUNTY] " .. msg, level) end
local function _short(s, n) return sb2_util.truncateUtf8(tostring(s), n or 64) end

-- Public API (stable)
-- env = { inner = backend s load/save(key), cfg = sb2_bounty_config (validovany), fcfg = sb2_factions.config,
--         log = fn(msg, level), get_log = fn() -> sb2_event_log instance | nil }
function sb2_bounty_host.new(env)
  sb2_util.require(type(env) == "table", "bounty host: env required")
  sb2_util.require(type(env.inner) == "table" and type(env.inner.load) == "function" and type(env.inner.save) == "function",
    "bounty host: env.inner needs load/save")
  sb2_util.require(type(env.log) == "function", "bounty host: env.log must be a function")
  sb2_util.require(type(env.fcfg) == "table" and type(env.fcfg.factions) == "table", "bounty host: env.fcfg (factions config) required")
  sb2_bounty_config.validate(env.cfg)
  return setmetatable({ env = env, cfg = env.cfg, state = nil, disabled = nil, dirty = false, staged = nil }, Host)
end

-- Internal: vypne bounty (hlasne); stav v pamati sa uz nezapisuje
local function _disable(self, why)
  if self.disabled == nil then _log(self, "P0 bounty integration disabled this session: " .. why, "error") end
  self.disabled = why
  self.dirty = false
end

-- Public API (stable)
-- Nacita stav z uloziska (alebo zalozi novy). Vrati true; false = bounty vypnute (stav sa neprepise).
function Host:init()
  if not self.cfg.enabled then
    self.disabled = "disabled in config"
    _log(self, "disabled in sb2_bounty.config", "info")
    return false
  end
  local ok, res = pcall(function()
    local raw = self.env.inner.load(sb2_bounty_state.KEY)
    if raw == nil then
      local fresh = sb2_bounty_state.new()
      self.dirty = true  -- zapisu sa pri prvej zmene (alebo dennom kroku), nie pri kazdom starte
      return fresh
    end
    sb2_bounty_state.validate(raw)
    return raw
  end)
  if not ok then
    _disable(self, "cannot load '" .. sb2_bounty_state.KEY .. "', the stored state is left untouched: " .. tostring(res))
    return false
  end
  self.state = res
  self.dirty = false
  _log(self, "running, " .. sb2_util.count(self.state.offers) .. " offer(s), " .. #self.state.pending .. " pending", "info")
  return true
end

-- Public API (stable)
function Host:isEnabled() return self.state ~= nil and self.disabled == nil end

-- Public API (stable)
function Host:isDirty() return self.dirty end

-- Internal: pcall okolo zapisu do dennika; chyba vypne dennik (ako sb2_event_emit), nikdy nezhodi ekonomiku
local function _emit(self, draft)
  local L = self.env.get_log and self.env.get_log() or nil
  if L == nil or not L:isEnabled() then return nil end
  local ok, n = pcall(L.append, L, draft)
  if not ok then
    L:disable("bounty emitter failed: " .. tostring(n))
    return nil
  end
  return n
end

-- Internal: kratka veta o druhu zakazky pre log: cause = posledny zaznam udalosti
local function _cause(self, key, day)
  local L = self.env.get_log and self.env.get_log() or nil
  if L == nil or not L:isEnabled() then return nil end
  local ok, n = pcall(L.cause, L, key, day)
  return ok and n or nil
end

-- Public API (stable)
-- Report od hraca (sb2.universe.bountyReport). args = { report }; day = aktualny ekonomicky den.
-- Odpoved: { ok = true, result = "accepted"|"duplicate", effect?, apply_day?, resolved_by? } |
--          { ok = false, result = "rejected", reason } (trvale) | { ok = false, error = i18n key } (docasne).
function Host:handleReport(args, day)
  if not self:isEnabled() then return { ok = false, error = sb2_bounty_host.ERR_UNAVAILABLE } end
  if type(args) ~= "table" then return { ok = false, result = "rejected", reason = "bad_request" } end
  local report = args.report
  local reply = sb2_bounty_state.submit(self.state, report, day, self.cfg)
  if reply.result == "accepted" then
    self.dirty = true
    _log(self, "report " .. _short(report.report_id, 96) .. " accepted (" .. tostring(report.status) .. ", effect "
      .. tostring(reply.effect) .. ")", "info")
    if report.source == "sb2" and reply.effect == "pending" then
      local offer = self.state.offers[report.offer_id]
      -- reputacia za frakcnu zakazku (docs/faction-reputation.md 4.1): aplikuje sa v najblizsom dennom kroku
      if self.env.reputation ~= nil then self.env.reputation:queueBounty(report.report_id, report.player, offer, day) end
      local cause = _cause(self, "fev:" .. tostring(offer.event_id), day)
      _emit(self, { t = "bounty.contract_resolved", d = day, c = cause and { cause } or nil,
        p = { faction = offer.faction, kind = offer.kind, station = _short(offer.target_station) } })
    end
  elseif reply.result == "rejected" then
    _log(self, "report " .. _short(type(report) == "table" and report.report_id or "?", 96) .. " rejected: " .. tostring(reply.reason)
      .. (reply.detail and (" (" .. tostring(reply.detail) .. ")") or ""), "warn")
  end
  return reply
end

-- Public API (stable)
-- Odpoved na sb2.universe.bountyOffers: otvorene ponuky + posledne vysledky. Bez stavu (vypnute) = ok = false.
function Host:offersReply(universe, day)
  if not self:isEnabled() then return { ok = false, error = sb2_bounty_host.ERR_UNAVAILABLE } end
  local names = {}
  for i = 1, #(universe and universe.known_stations or {}) do
    local rec = universe.known_stations[i]
    if rec.display_name then names[rec.station_id] = rec.display_name end
  end
  return { ok = true, day = day, offers = sb2_bounty_contracts.openOffers(self.state, names),
    recent = sb2_util.deepCopy(self.state.recent), stats = sb2_util.deepCopy(self.state.stats) }
end

-- Public API (stable)
-- ctx.bounty.beforeFaction: denny krok (2). Vrati external pre FIS | nil. Chyba = bounty sa vypne a krok sa preskoci.
function Host:beforeFaction(day, universe, fs)
  if not self:isEnabled() then return nil end
  local ok, res = pcall(sb2_bounty_effects.collect, self.state, fs, universe, day, self.cfg, self.env.fcfg)
  if not ok then
    _disable(self, "effects step failed on day " .. day .. " (state in memory is not written): " .. tostring(res))
    return nil
  end
  self.staged = res
  self.dirty = true
  return res.external
end

-- Internal: zaznamy dennika z efektov dna (po FIS; `applied` = vysledok sb2_faction_rules.applyExternal)
local function _logEffects(self, staged, day, fs, applied)
  for i = 1, #staged.log do
    local e = staged.log[i]
    if e.kind == "captured" then
      _emit(self, { t = "bounty.captured", d = day, p = { captured = _short(e.target), gang = (e.gang ~= "" and _short(e.gang) or "-"),
        pct = sb2_util.round(e.pct), stations = e.stations, system = _short(e.system) } })
    elseif e.kind == "void" then
      _emit(self, { t = "bounty.contract_void", d = day, p = { faction = tostring(e.faction), kind = tostring(e.offer_kind),
        station = _short(e.station) } })
    elseif e.kind == "price_truncated" then
      _log(self, "warning: " .. e.dropped .. " price event(s) dropped (hook_events_max)", "warn")
    elseif e.kind == "resolved_effect" and e.offer_kind == "blockade_captain" then
      local broken = nil
      for j = 1, #(applied and applied.broken or {}) do
        if applied.broken[j].cause == "bounty:" .. e.offer_id then broken = applied.broken[j] end
      end
      local offer = self.state.offers[e.offer_id]
      local cause = _cause(self, "fev:" .. tostring(offer and offer.event_id), day)
      if broken ~= nil then
        _emit(self, { t = "bounty.blockade_broken", d = day, c = cause and { cause } or nil,
          p = { faction = broken.faction, station = _short(broken.station) } })
      else
        local strength = 0
        for j = 1, #fs.events do if fs.events[j].id == (offer and offer.event_id) then strength = fs.events[j].strength or 1 end end
        _emit(self, { t = "bounty.blockade_weakened", d = day, c = cause and { cause } or nil,
          p = { faction = e.faction, station = _short(e.station), strength = math.floor(strength * 100 + 0.5) } })
      end
    elseif e.kind == "resolved_effect" and e.offer_kind == "war_raider" then
      _emit(self, { t = "bounty.war_shortened", d = day, p = { days = e.days, enemy = tostring(e.victim), faction = e.faction } })
    end
  end
end

-- Public API (stable)
-- ctx.bounty.afterFaction: denny krok (4). Zaznamy dennika, obnova ponuk, cenove eventy pre hook-inbox. Vrati zoznam eventov.
function Host:afterFaction(day, universe, fs, applied)
  if not self:isEnabled() or self.staged == nil then return nil end
  local staged = self.staged
  self.staged = nil
  local ok, res = pcall(function()
    _logEffects(self, staged, day, fs, applied)
    local r = sb2_bounty_contracts.refresh(self.state, fs, universe, day, self.cfg, self.env.fcfg)
    for i = 1, #r.posted do
      local o = r.posted[i]
      local n = _cause(self, "fev:" .. tostring(o.event_id), day)
      _emit(self, { t = "bounty.offer_posted", d = day, c = n and { n } or nil,
        p = { faction = o.faction, kind = o.kind, station = _short(o.target_station) } })
    end
    for i = 1, #r.expired do
      local o = r.expired[i]
      _emit(self, { t = "bounty.offer_expired", d = day, p = { faction = o.faction, kind = o.kind, station = _short(o.target_station) } })
    end
    return r
  end)
  if not ok then
    _disable(self, "contracts step failed on day " .. day .. ": " .. tostring(res))
    return nil
  end
  self.dirty = true
  return staged.price_events
end

-- Public API (stable)
-- Zapise stav, ak sa zmenil (po trim). Vrati true ak sa zapisalo (caller potom flushne uloziste).
function Host:save(day)
  if not self:isEnabled() or not self.dirty then return false end
  local ok, err = pcall(function()
    local d = day or (self.state.daily.day >= 0 and self.state.daily.day or 0)
    local t = sb2_bounty_state.trim(self.state, d, self.cfg)
    if t.trimmed > 0 then _log(self, "warning: state trimmed (" .. t.trimmed .. " record(s)), size " .. t.size .. " B", "warn") end
    sb2_bounty_state.validate(self.state)
    self.env.inner.save(sb2_bounty_state.KEY, self.state)
  end)
  if not ok then
    _log(self, "error: cannot save '" .. sb2_bounty_state.KEY .. "': " .. tostring(err) .. " (kept in memory, retrying)", "error")
    return false
  end
  self.dirty = false
  return true
end

_G["sb2_bounty_host"] = sb2_bounty_host
return sb2_bounty_host
