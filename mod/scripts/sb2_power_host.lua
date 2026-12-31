-- mod/scripts/sb2_power_host.lua
-- Serverovy obal mocnosti hracov, faza P0 (docs/player-power.md): drzi `sb2_power_state`, zapaja sa do
-- denneho kroku cez `ctx.power` (beforeFaction -> vplyv @co pre FIS, afterFaction -> prevzatie, uroven,
-- prijem), prijima obchod clenov a spravy powerStatus / powerInvest, pise udalosti `power.*`.
-- Firma (docs/trading-company.md) sa iba DETEKUJE: bez modulu / hostitela / firmy je mocnost spiaca,
-- nic nezapisuje a nemeni. Ziadne engine API (vsetko injectovane).
-- Ocakavane rozhranie: sb2_company.exists/id/name/members/isMember(state, ...), company_host:getState()
-- (inak company_host.state), company_host:credit/debit(amount_px, kind, ref, note) -> ok, reason, detail
-- (idempotentne podla dvojice kind + ref).
-- Used by: sb2_universe_host (make_power), testy
-- Performance: raz za ekonomicky den + raz za spravu; obchod O(riadky <= 16)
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
local sb2_station = sb2_load("sb2_station")
local sb2_chains = sb2_load("sb2_chains")
local sb2_faction_state = sb2_load("sb2_faction_state")
local sb2_power_config = sb2_load("sb2_power_config")
local sb2_power_state = sb2_load("sb2_power_state")
local sb2_power_influence = sb2_load("sb2_power_influence")
local sb2_power_territory = sb2_load("sb2_power_territory")

local sb2_power_host = {}
local Host = {}
Host.__index = Host

local PROTOCOL = 1
local CO = sb2_faction_state.POWER_ID
sb2_power_host.ERR_UNAVAILABLE = "power.error.disabled"

local function _log(self, msg, level) self.env.log("[SB2_POWER] " .. msg, level or "info") end
local function _short(s) return sb2_util.truncateUtf8(tostring(s), 32) end
local function _pct(v) return math.floor(v * 100 + 0.5) end

-- Public API (stable)
-- env = { inner = load/save(key), cfg = sb2_power_config, factions = sb2_factions.config, chain_rules (volitelne),
--         log = fn(msg, level), get_log = fn() -> sb2_event_log|nil, get_contracts = fn() -> contract host|nil,
--         get_company_host = fn() -> company host|nil, company_api = modul sb2_company (volitelne, inak sa nacita) }
function sb2_power_host.new(env)
  sb2_util.require(type(env) == "table" and type(env.inner) == "table" and type(env.inner.load) == "function"
    and type(env.inner.save) == "function", "power host: env.inner needs load/save")
  sb2_util.require(type(env.log) == "function", "power host: env.log must be a function")
  sb2_util.require(type(env.get_company_host) == "function", "power host: env.get_company_host must be a function")
  sb2_util.require(type(env.factions) == "table", "power host: env.factions required")
  sb2_power_config.validate(env.cfg)
  return setmetatable({ env = env, cfg = env.cfg, state = nil, disabled = nil, dirty = false, dormant = nil,
    api = env.company_api, day_log = nil, emitted = { day = -1, n = 0 } }, Host)
end

local function _disable(self, why)
  if self.disabled == nil then _log(self, "P1 player power disabled this session: " .. why, "error") end
  self.disabled = why
  self.dirty = false
end

-- Public API (stable): true / false (vypnute, stav sa neprepise)
function Host:init()
  if not self.cfg.enabled then
    self.disabled = "disabled in config"
    _log(self, "disabled in sb2_power.config")
    return false
  end
  local ok, res = pcall(function()
    local raw = self.env.inner.load(sb2_power_state.KEY)
    if raw == nil then return sb2_power_state.new(nil) end
    sb2_power_state.migrate(raw)
    sb2_power_state.validate(raw)
    return raw
  end)
  if not ok then
    _disable(self, "cannot load '" .. sb2_power_state.KEY .. "', the stored state is left untouched: " .. tostring(res))
    return false
  end
  self.state = res
  _log(self, "running")
  return true
end

function Host:isEnabled() return self.state ~= nil and self.disabled == nil end

-- Internal: firma. Vrati { api, state, host, exists } alebo nil, dovod ("no_module" = nic o firme nevieme).
local function _company(self)
  if self.api == nil then
    local ok, mod = pcall(sb2_load, "sb2_company")
    if ok and type(mod) == "table" then self.api = mod end
  end
  local host = self.api ~= nil and self.env.get_company_host() or nil
  local state = nil
  if host ~= nil then
    -- getState() vrati nil aj pri vypnutej (poskodenej) firme: vtedy sa stanice NEuvolnuju
    if type(host.getState) == "function" then state = host:getState() else state = host.state end
  end
  if state == nil then return nil, "no_module" end
  return { api = self.api, state = state, host = host, exists = self.api.exists(state) == true }
end

-- Internal: aktivna firma alebo nil; zmenu dovodu spania zaloguje raz
local function _active(self)
  if not self:isEnabled() then return nil, "disabled" end
  local co, why = _company(self)
  if co ~= nil and not co.exists then why = "no_company" end
  local reason = why or "active"
  if reason ~= self.dormant then
    self.dormant = reason
    if why == "no_module" then
      _log(self, "dormant: the trading company is not available (module or host missing)")
    elseif why == "no_company" then
      _log(self, "dormant: no company has been founded")
    else
      _log(self, "active for company " .. _short(co.api.realId(co.state)))
    end
  end
  if why ~= nil then return nil, why, co end
  return co
end

-- Internal: dennik; s >= 2 vzdy, ostatne do stropu. Chyba vypne dennik, nezhodi ekonomiku.
local function _emit(self, draft, severity, cause_key)
  local L = self.env.get_log and self.env.get_log() or nil
  if L == nil or not L:isEnabled() then return nil end
  if self.emitted.day ~= draft.d then self.emitted = { day = draft.d, n = 0 } end
  if severity < 2 and self.emitted.n >= self.cfg.limits.max_events_per_day then return nil end
  self.emitted.n = self.emitted.n + 1
  local ok, n = pcall(function()
    if cause_key ~= nil then
      local c = L:cause(cause_key, draft.d)
      if c ~= nil then draft.c = { c } end
    end
    return L:append(draft)
  end)
  if not ok then
    L:disable("power emitter failed: " .. tostring(n))
    return nil
  end
  return n
end

local function _known(universe)
  local set = {}
  for i = 1, #universe.known_stations do set[universe.known_stations[i].station_id] = universe.known_stations[i] end
  return set
end

local function _station(self, sid)
  local st = self.state.stations[sid]
  if st == nil then st = { lead_days = 0, loss_days = 0 }; self.state.stations[sid] = st end
  return st
end

local function _tierOf(self, sid) return self.state.tiers_known[sid] or self.cfg.station.default_tier end

local function _share(fs, sid)
  local row = fs.influence[sid]
  return row and row[CO] or 0
end

-- Internal: najsilnejsia aktivna NPC frakcia na stanici (id alebo nil, podiel)
local function _rival(self, fs, sid)
  local best, value = nil, 0
  for _, fid in ipairs(sb2_util.sortedKeys(fs.influence[sid] or {})) do
    if sb2_faction_state.isActive(fs, fid, self.env.factions) and fs.influence[sid][fid] > value then
      best, value = fid, fs.influence[sid][fid]
    end
  end
  return best, value
end

local function _blockaded(fs, rec, day)
  local sys = rec.system_key
  if sys == nil and type(rec.world_coords) == "table" and #rec.world_coords >= 3 then
    sys = sb2_station.systemKey(rec.world_coords)
  end
  for _, ev in ipairs(sb2_faction_state.activeEvents(fs, day, "blockade")) do
    if ev.target_station == rec.station_id or (sys ~= nil and ev.regional_key == sys) then return true end
  end
  return false
end

local function _stationName(rec, sid) return sb2_util.truncateUtf8(tostring(rec and rec.display_name or sid), 48) end

-- Internal: udalost prevzatia / straty (rival = frakcia alebo nil -> variant `_open`)
local function _stationEvent(self, co, t, day, sid, share, rival, rival_share, cause_key)
  local p = { station = sid, company = _short(co.api.name(co.state)), co_pct = _pct(share) }
  local kind = t
  if rival ~= nil then p.rival, p.rival_pct = rival, _pct(rival_share) else kind = t .. "_open" end
  _emit(self, { t = kind, d = day, p = p }, 3, cause_key)
end

-- Internal: zmluvy uzavrete s dodanim, ktore mocnost este nezapocitala
local function _contractShares(self, co)
  local out = {}
  local host = self.env.get_contracts and self.env.get_contracts() or nil
  if host == nil or not host:isEnabled() then return out, nil end
  local contracts, causes = host.state.contracts, {}
  for _, id in ipairs(sb2_util.sortedKeys(contracts)) do
    local c = contracts[id]
    if c.status ~= "open" and c.status ~= "cancelled" and not self.state.counted_contracts[id] then
      self.state.counted_contracts[id] = true
      self.dirty = true
      local share = sb2_power_influence.contractShare(c, function(uuid) return co.api.isMember(co.state, uuid) end)
      local weight = c.effects and c.effects.influence_issuer or 0
      if share > 0 and weight > 0 then
        local list = out[c.station_id]
        if list == nil then list = {}; out[c.station_id] = list end
        list[#list + 1] = self.cfg.influence.contract_factor * weight * share
        causes[c.station_id] = "ct:" .. id
      end
    end
  end
  for id in pairs(self.state.counted_contracts) do
    if contracts[id] == nil then self.state.counted_contracts[id] = nil end
  end
  return out, causes
end

-- Internal: bez firmy (zanikla) zvysny vplyv @co vyprcha zanedbanim; bez @co (nikdy nebola) sa nedeje nic
local function _orphanDecay(self, day, fs)
  local deltas = {}
  for _, sid in ipairs(sb2_util.sortedKeys(fs.influence)) do
    if _share(fs, sid) > 0 then
      deltas[#deltas + 1] = { station_id = sid, faction = CO, delta = -self.cfg.influence.neglect }
    end
  end
  if #deltas == 0 then return nil end
  return { reports = { { id = "power:none:" .. day, power = true, influence_deltas = deltas } } }
end

local _sync  -- definovane nizsie (potrebuje _reset)

-- Public API (stable): ctx.power.beforeFaction -> external pre FIS | nil
function Host:beforeFaction(day, universe, fs)
  self.day_log = nil
  local co, why = _active(self)
  if why == "no_company" then return _orphanDecay(self, day, fs) end
  if co == nil then return nil end
  _sync(self, co, universe, fs)
  local state = self.state
  local id = state.company_id
  local known = _known(universe)
  local shares, owned, unpaid, last_src = {}, {}, {}, {}
  for sid in pairs(fs.influence) do
    if _share(fs, sid) > 0 then shares[sid] = _share(fs, sid) end
  end
  for sid, st in pairs(state.stations) do
    last_src[sid] = st.last_src
    if st.owned_since ~= nil then owned[sid] = true end
    if st.unpaid then unpaid[sid] = true end
  end
  local contracts, causes = _contractShares(self, co)
  local invest = {}
  for sid, e in pairs(state.today.invest) do invest[sid] = e.pct end
  local out = sb2_power_influence.sources(self.cfg, { day = day, known = known, co = shares, owned = owned,
    unpaid = unpaid, last_src = last_src, trade = state.today.trade, contracts = contracts,
    escort = state.today.escort, invest = invest })
  for sid, d in pairs(last_src) do _station(self, sid).last_src = d end
  state.today = sb2_power_state.newToday()
  self.dirty = true
  local deltas, causes_by = {}, {}
  for _, sid in ipairs(sb2_util.sortedKeys(out)) do
    deltas[#deltas + 1] = { station_id = sid, faction = CO, delta = out[sid].total }
    local best = nil
    for _, s in ipairs(out[sid].src) do
      if s[2] > 0 and (best == nil or s[2] > best[2]) then best = s end
    end
    if best ~= nil and best[1] == "contract" and causes ~= nil then causes_by[sid] = causes[sid] end
  end
  self.day_log = { day = day, src = out, causes = causes_by }
  if #deltas == 0 then return nil end
  return { reports = { { id = "power:" .. tostring(id) .. ":" .. day, power = true, influence_deltas = deltas } } }
end

-- Internal: znacka vlastnictva v universe a vo faction state podla stavu mocnosti (zdroj pravdy)
local function _syncMarks(self, universe, fs)
  for i = 1, #universe.known_stations do
    local rec = universe.known_stations[i]
    local st = self.state.stations[rec.station_id]
    local owned = st ~= nil and st.owned_since ~= nil
    if owned then
      rec.power_owner, rec.power_since = CO, st.owned_since
    else
      rec.power_owner, rec.power_since = nil, nil
    end
    sb2_faction_state.setPowerOwned(fs, rec.station_id, owned)
  end
end

-- Internal: firma zanikla alebo je ina -> uvolni stanice a zacni cisty stav
local function _reset(self, universe, fs, id)
  local had = false
  for sid, st in pairs(self.state.stations) do
    if st.owned_since ~= nil then
      had = true
      _log(self, "station " .. sid .. " released, its company no longer exists", "warn")
    end
  end
  self.state = sb2_power_state.new(id)
  if had then _syncMarks(self, universe, fs) end
  self.dirty = true
end

-- Internal: stav patri prave jednej firme (skutocne id, nie vplyvovy kluc "@co"). Prazdny stav ju prevezme,
-- iny pred nim uvolni stanice, dlhy, investicie aj uroven.
function _sync(self, co, universe, fs)
  local id = co.api.realId(co.state)
  if self.state.company_id == nil then
    self.state.company_id = id
    self.dirty = true
  elseif self.state.company_id ~= id then
    _reset(self, universe, fs, id)
  end
end

local function _logDay(self, sid, day, co_share, rival, rival_share)
  local log = self.state.influence_log[sid]
  if log == nil then log = {}; self.state.influence_log[sid] = log end
  local src = self.day_log and self.day_log.day == day and self.day_log.src[sid] or nil
  log[#log + 1] = { d = day, co = co_share, rival = rival_share, rival_id = rival, src = src and src.src or {} }
  while #log > self.cfg.limits.log_days do table.remove(log, 1) end
end

local function _milestone(self, co, st, sid, day, share)
  local reached = 0
  for _, m in ipairs(self.cfg.milestones) do
    if share >= m and m > reached then reached = m end
  end
  local prev = st.milestone or 0
  if reached > prev then
    st.milestone = reached
    _emit(self, { t = "power.influence", d = day,
      p = { station = sid, company = _short(co.api.name(co.state)), co_pct = _pct(reached) } }, 1)
  elseif share < prev - 0.05 then
    st.milestone = reached
  end
end

-- Internal: kredit/debit denneho cisteho prijmu; idempotentne cez (kind, ref "day:<d>"). "ref_conflict" =
-- den uz je zauctovany inou sumou (opakovany krok po strate stavu): nic sa neuctuje znova, nie je to dlh.
local function _settle(self, co, day, income)
  if income.net == 0 then return true end
  local fn = income.net > 0 and co.host.credit or co.host.debit
  local ok, err = fn(co.host, math.abs(income.net), "territory_income", "day:" .. day, "")
  if not ok and err == "ref_conflict" then
    _log(self, "warning: territory income of day " .. day .. " was already booked with another amount", "warn")
    return true
  end
  if not ok then
    _log(self, "warning: territory income of day " .. day .. " (" .. income.net .. " px) not booked: " .. tostring(err), "warn")
    return false
  end
  return true
end

local function _facility(self, rec)
  if self.env.chain_rules == nil or type(rec.exports) ~= "table" then return false end
  local role = sb2_chains.roleOf(rec.exports, self.env.chain_rules)
  for _, r in ipairs(self.cfg.station.facility_roles) do
    if r == role then return true end
  end
  return false
end

local function _day(self, day, universe, fs)
  local co, why, gone = _active(self)
  local state = self.state
  if co == nil then
    -- firma zanikla (api je, ale neexistuje): uvolni jej stanice. Bez modulu nemenime nic.
    if why == "no_company" and gone ~= nil and (state.company_id ~= nil or next(state.stations) ~= nil) then
      _reset(self, universe, fs, nil)
    end
    return
  end
  _sync(self, co, universe, fs)
  state = self.state
  local known = _known(universe)
  local untakeable = {}
  for _, sid in ipairs(self.cfg.takeover.untakeable) do untakeable[sid] = true end
  local ids = {}
  for sid in pairs(known) do
    local st = state.stations[sid]
    if _share(fs, sid) > 0 or (st and (st.owned_since or (st.lead_days or 0) > 0)) then ids[sid] = true end
  end
  for _, sid in ipairs(sb2_util.sortedKeys(state.stations)) do
    if known[sid] == nil and state.stations[sid].owned_since ~= nil then
      sb2_power_territory.release(state.stations[sid])
      sb2_faction_state.setPowerOwned(fs, sid, false)
      _stationEvent(self, co, "power.station_lost", day, sid, 0, nil, 0)
    end
  end
  for _, sid in ipairs(sb2_util.sortedKeys(ids)) do
    local rec, st = known[sid], _station(self, sid)
    local share = _share(fs, sid)
    local rival, rival_share = _rival(self, fs, sid)
    _logDay(self, sid, day, share, rival, rival_share)
    _milestone(self, co, st, sid, day, share)
    local result = sb2_power_territory.step(self.cfg, st, { day = day, co = share, rival = rival_share,
      blocked = _blockaded(fs, rec, day), untakeable = untakeable[sid] == true })
    if result ~= nil then
      local cause = self.day_log and self.day_log.causes[sid] or nil
      _stationEvent(self, co, result == "taken" and "power.station_taken" or "power.station_lost", day, sid, share,
        rival, rival_share, result == "taken" and cause or nil)
      _log(self, "day " .. day .. ": station " .. sid .. " " .. result .. " (company " .. _pct(share) .. " %)")
    end
  end
  for sid in pairs(state.influence_log) do
    if not ids[sid] then state.influence_log[sid] = nil end
  end
  _syncMarks(self, universe, fs)
  -- moc a uroven (kvadranty a tazba pridu v P1 / M-A)
  local owned = {}
  for _, sid in ipairs(sb2_util.sortedKeys(state.stations)) do
    if state.stations[sid].owned_since ~= nil and known[sid] then owned[#owned + 1] = sid end
  end
  local tiers = {}
  for i = 1, #owned do tiers[i] = _tierOf(self, owned[i]) end
  local p = sb2_power_territory.power(self.cfg, tiers, 0, 0)
  local tier, below = sb2_power_territory.tier(self.cfg, state.tier, p, 0, state.tier_below_days)
  if tier ~= state.tier then
    _emit(self, { t = "power.tier_changed", d = day,
      p = { company = _short(co.api.name(co.state)), level = tier, p = p, prev = state.tier } }, 2)
  end
  state.power_p, state.tier, state.tier_below_days = p, tier, below
  -- prijem a sprava
  local list = {}
  for i = 1, #owned do
    local rec = known[owned[i]]
    list[i] = { station_id = owned[i], tier = tiers[i], co = _share(fs, owned[i]), facility = _facility(self, rec),
      blockaded = _blockaded(fs, rec, day) }
  end
  if #list > 0 then
    local income = sb2_power_territory.income(self.cfg, list)
    local paid = _settle(self, co, day, income)
    for i = 1, #owned do state.stations[owned[i]].unpaid = (not paid and income.net < 0) or nil end
    state.income_days[#state.income_days + 1] = { d = day, net = paid and income.net or 0, stations = income.stations }
    while #state.income_days > self.cfg.limits.income_days do table.remove(state.income_days, 1) end
  end
  self.dirty = true
end

-- Public API (stable): ctx.power.afterFaction (po FIS)
function Host:afterFaction(day, universe, fs)
  if not self:isEnabled() then return end
  local ok, err = pcall(_day, self, day, universe, fs)
  self.day_log = nil
  if not ok then _disable(self, "day step failed on day " .. day .. ": " .. tostring(err)) end
end

-- Public API (stable)
-- Obchod hraca (ten isty TradeReport ako sb2.universe.repTrade). Pocita sa iba clen firmy.
function Host:trade(universe, day, msg, fs)
  local co = _active(self)
  if co == nil or type(msg) ~= "table" then return false end
  local player = msg.player
  if type(player) ~= "table" or type(player.uuid) ~= "string" or not co.api.isMember(co.state, player.uuid) then return false end
  if type(msg.report_id) ~= "string" or msg.report_id == "" or #msg.report_id > 160
      or type(msg.station_id) ~= "string" or _known(universe)[msg.station_id] == nil then return false end
  -- po zmene firmy: bez fs sa stanice nedaju uvolnit, hlasenie sa nepocita do stareho stavu
  if self.state.company_id ~= nil and self.state.company_id ~= co.api.realId(co.state) and fs == nil then return false end
  _sync(self, co, universe, fs)
  local state = self.state
  for i = 1, #state.trade_ring do
    if state.trade_ring[i] == msg.report_id then return false end
  end
  local volume = sb2_power_influence.tradeVolume(state.today.acct, player.uuid, msg.station_id, msg.kind, msg.lines)
  if volume == nil then
    _log(self, "warning: trade report refused: bad lines", "warn")
    return false
  end
  state.trade_ring[#state.trade_ring + 1] = msg.report_id
  while #state.trade_ring > self.cfg.limits.trade_ring do table.remove(state.trade_ring, 1) end
  if volume > 0 then state.today.trade[msg.station_id] = (state.today.trade[msg.station_id] or 0) + volume end
  state.visits[msg.station_id] = day
  self.dirty = true
  return true
end

-- Public API (stable)
-- Eskortna zakazka vyhrata na stanici (docs/convoy-escort.md, faza B). Zatial nema volajuceho.
function Host:escortWon(universe, station_id, uuids)
  local co = _active(self)
  if co == nil or _known(universe)[station_id] == nil then return false end
  if self.state.company_id ~= nil and self.state.company_id ~= co.api.realId(co.state) then return false end
  for _, uuid in ipairs(uuids or {}) do
    if co.api.isMember(co.state, uuid) then
      self.state.today.escort[station_id] = (self.state.today.escort[station_id] or 0) + 1
      self.dirty = true
      return true
    end
  end
  return false
end

-- Internal: hlasenie tieru stanice z terminalu (tier sveta = world.threatLevel, trust-based)
local function _noteStation(self, universe, day, args, member)
  if type(args.station_id) ~= "string" or _known(universe)[args.station_id] == nil then return end
  if type(args.tier) == "number" and args.tier == args.tier then
    local tier = math.floor(sb2_util.clamp(args.tier, 1, 6))
    if self.state.tiers_known[args.station_id] ~= tier then
      self.state.tiers_known[args.station_id] = tier
      self.dirty = true
    end
  end
  if member and self.state.visits[args.station_id] ~= day then
    self.state.visits[args.station_id] = day
    self.dirty = true
  end
end

local function _eligible(self, sid, share, day)
  local inf = self.cfg.influence
  local visit = self.state.visits[sid]
  return share >= inf.invest_min_influence or (visit ~= nil and day - visit <= inf.invest_visit_days)
end

-- Public API (stable): sb2.universe.powerStatus { v, uuid, station_id?, tier? }
function Host:status(universe, fs, day, args)
  if not self:isEnabled() then return { ok = false, error = sb2_power_host.ERR_UNAVAILABLE } end
  args = type(args) == "table" and args or {}
  local co, why = _active(self)
  if co == nil then return { ok = true, dormant = why } end
  _sync(self, co, universe, fs)
  local member = type(args.uuid) == "string" and co.api.isMember(co.state, args.uuid)
  _noteStation(self, universe, day, args, member)
  local state = self.state
  local known = _known(universe)
  local rows = {}
  for _, sid in ipairs(sb2_util.sortedKeys(known)) do
    local st = state.stations[sid] or {}
    local share = _share(fs, sid)
    local here = sid == args.station_id
    if share > 0 or st.owned_since ~= nil or here then
      local log = state.influence_log[sid]
      local rate, rival_rate = sb2_power_influence.rates(log)
      local rival, rival_share = _rival(self, fs, sid)
      local tier = _tierOf(self, sid)
      local pending = state.today.invest[sid]
      local pct_pending = pending and pending.pct or 0
      local preview = {}
      for i, px in ipairs(self.cfg.ui.invest_px) do
        local pct, charged = sb2_power_influence.invest(self.cfg, px, tier, share, pct_pending)
        preview[i] = { px = charged, pct = pct }
      end
      rows[#rows + 1] = { station_id = sid, name = _stationName(known[sid], sid), tier = tier, here = here or nil,
        tier_known = state.tiers_known[sid] ~= nil, co = share, rival = rival, rival_share = rival_share,
        rate = rate, rival_rate = rival_rate, owned_since = st.owned_since,
        src = log and log[#log] and log[#log].src or {}, pending = pct_pending, invest = preview,
        eligible = _eligible(self, sid, share, day),
        forecast = sb2_power_influence.forecast(self.cfg, { owned = st.owned_since ~= nil, lead_days = st.lead_days,
          loss_days = st.loss_days }, log) }
    end
  end
  table.sort(rows, function(a, b)
    if (a.here == true) ~= (b.here == true) then return a.here == true end
    if (a.owned_since ~= nil) ~= (b.owned_since ~= nil) then return a.owned_since ~= nil end
    if a.co ~= b.co then return a.co > b.co end
    return a.station_id < b.station_id
  end)
  local hidden = 0
  while #rows > self.cfg.ui.max_rows do table.remove(rows); hidden = hidden + 1 end
  local next_p = nil
  for _, t in ipairs(self.cfg.tiers) do
    if t.p > state.power_p and next_p == nil then next_p = t.p end
  end
  local last = state.income_days[#state.income_days]
  return { ok = true, day = day, company = co.api.name(co.state), member = member == true, tier = state.tier,
    p = state.power_p, next_p = next_p, income = last and last.d == day and last.net or 0,
    threshold = self.cfg.takeover.threshold, rows = rows, hidden = hidden }
end

local function _remember(self, op_id, reply)
  local ring = self.state.op_ring
  ring[#ring + 1] = { op_id, reply }
  while #ring > self.cfg.limits.op_ring do table.remove(ring, 1) end
end

-- Public API (stable): sb2.universe.powerInvest { v, op_id, uuid, station_id, px, tier? }
-- Pixely z pokladnice firmy (company_host:debit), vplyv sa prejavi v dalsom ekonomickom dni cez FIS.
function Host:invest(universe, fs, day, args)
  if not self:isEnabled() then return { ok = false, reason = "disabled" } end
  local co, why = _active(self)
  if co == nil then return { ok = false, reason = why } end
  if type(args) ~= "table" or args.v ~= PROTOCOL or type(args.op_id) ~= "string" or args.op_id == "" or #args.op_id > 80
      or type(args.station_id) ~= "string" or type(args.px) ~= "number" or args.px ~= math.floor(args.px)
      or args.px <= 0 or args.px > 9999999 then
    return { ok = false, reason = "bad_request" }
  end
  if type(args.uuid) ~= "string" or not co.api.isMember(co.state, args.uuid) then return { ok = false, reason = "not_member" } end
  _sync(self, co, universe, fs)
  local state = self.state
  for i = 1, #state.op_ring do
    if state.op_ring[i][1] == args.op_id then return state.op_ring[i][2] end
  end
  if _known(universe)[args.station_id] == nil then return { ok = false, reason = "unknown_station" } end
  _noteStation(self, universe, day, args, false)  -- investicia sama nie je navsteva
  local sid = args.station_id
  local share = _share(fs, sid)
  if not _eligible(self, sid, share, day) then return { ok = false, reason = "not_eligible" } end
  local entry = state.today.invest[sid]
  local pct, px = sb2_power_influence.invest(self.cfg, args.px, _tierOf(self, sid), share, entry and entry.pct or 0)
  if pct <= 0 then return { ok = false, reason = "cap" } end
  -- ref unikatny pre kazdy pohyb (idempotencia kind + ref, najviac 96 znakov)
  local ref = "station:" .. sid .. ":" .. args.op_id
  if #ref > 96 then ref = "op:" .. args.op_id end
  local ok, err, detail = co.host:debit(px, "invest", ref, "station:" .. sid)
  if not ok then
    _log(self, "investment at " .. sid .. " refused by the treasury: " .. tostring(err))
    return { ok = false, reason = err == "insufficient" and "insufficient" or "failed", detail = tostring(detail or err) }
  end
  if entry == nil then entry = { pct = 0, px = 0 }; state.today.invest[sid] = entry end
  entry.pct, entry.px = entry.pct + pct, entry.px + px
  local reply = { ok = true, pct = pct, px = px }
  _remember(self, args.op_id, reply)
  self.dirty = true
  _emit(self, { t = "power.invest", d = day, p = { company = _short(co.api.name(co.state)), station = sid, px = px,
    player = _short(args.name or args.uuid) } }, 1)
  _log(self, "invest " .. px .. " px at " .. sid .. " (+" .. string.format("%.2f", pct * 100) .. " %)")
  return reply
end

-- Public API (stable): zapise stav ak sa zmenil; true = zapisane
function Host:save()
  if not self:isEnabled() or not self.dirty then return false end
  local ok, err = pcall(function()
    local size = sb2_power_state.trim(self.state, self.cfg)
    if size > self.cfg.limits.state_max_bytes then _log(self, "warning: state still " .. size .. " B over the limit", "warn") end
    sb2_power_state.validate(self.state)
    self.env.inner.save(sb2_power_state.KEY, self.state)
  end)
  if not ok then
    _log(self, "error: cannot save '" .. sb2_power_state.KEY .. "': " .. tostring(err) .. " (kept in memory)", "error")
    return false
  end
  self.dirty = false
  return true
end

_G["sb2_power_host"] = sb2_power_host
return sb2_power_host
