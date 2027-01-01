-- mod/scripts/sb2_power_host.lua
-- Serverovy obal mocnosti hracov, fazy P0 + P1 (docs/player-power.md): drzi `sb2_power_state`, zapaja sa do
-- denneho kroku cez `ctx.power` (beforeFaction -> vplyv @co a odlozene reakcie frakcii pre FIS, afterFaction ->
-- prevzatie, obliehanie, kvadranty, uroven, prijem a clo, krivda a pravidla C1-C9, cenove eventy cla), prijima
-- obchod clenov a spravy powerStatus / powerInvest / powerPolicy / powerDiplomacy, admin prikazy `/sb2 power`,
-- osobne cenove riadky pre dorucenie stanice (rowsFor) a pise udalosti `power.*` a `faction.co_*`.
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
local sb2_power_rules = sb2_load("sb2_power_rules")
local sb2_power_station = sb2_load("sb2_power_station")
local sb2_faction_rules = sb2_load("sb2_faction_rules")

local sb2_power_host = {}
local Host = {}
Host.__index = Host

local PROTOCOL = 1
local CO = sb2_faction_state.POWER_ID
sb2_power_host.ERR_UNAVAILABLE = "power.error.disabled"

local function _log(self, msg, level) self.env.log("[SB2_POWER] " .. msg, level or "info") end
local function _short(s) return sb2_util.truncateUtf8(tostring(s), 32) end
-- Internal: ref denneho riadku knihy s id firmy ("c:<id>:day:<d>"); host_refs prezije zrusenie a nove zalozenie
-- firmy v ten isty den, bez id by nova firma narazila na ref starej (duplicate / ref_conflict = nic sa neuctuje)
local function _dayRef(co, day) return "c:" .. sb2_util.truncateUtf8(tostring(co.api.realId(co.state) or "-"), 24) .. ":day:" .. day end
local function _pct(v) return math.floor(v * 100 + 0.5) end

-- Public API (stable)
-- env = { inner = load/save(key), cfg = sb2_power_config, factions = sb2_factions.config, chain_rules (volitelne),
--         log = fn(msg, level), get_log = fn() -> sb2_event_log|nil, get_contracts = fn() -> contract host|nil,
--         get_company_host = fn() -> company host|nil, company_api = modul sb2_company (volitelne, inak sa nacita),
--         P1 (vsetko volitelne): categories = { kategorie } (dovoz pre clo; bez nich clo nemeni ceny),
--         base_price = fn(item) -> px|nil (hodnota nakladu konvoja), rep_ok = fn(faction, uuids) -> bool|nil
--         (reputacia firmy u frakcie >= Neutralny; nil = nevieme, berie sa ako ano),
--         sector_of = fn(station_rec) -> id|nil (pomenovane sektory; bez neho mriezka 7.1) }
-- Public API (stable)
-- rep_ok pre env z getteru hostu reputacie (engine glue): fn(faction, uuids clenov) -> reputacia firmy u frakcie
-- >= Neutralny; nil = nevieme (reputacia vypnuta).
function sb2_power_host.repOkFrom(get_reputation)
  return function(faction, uuids)
    local rep = get_reputation and get_reputation() or nil
    if rep == nil or type(rep.groupAtLeastNeutral) ~= "function" then return nil end
    return rep:groupAtLeastNeutral(uuids, faction)
  end
end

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
    if sb2_power_state.needsMigration(raw) then
      -- zaloha PRED migraciou (ako layout migracia ulozista): overi sa spatnym citanim, inak sa nemigruje
      local from = raw.schema_version
      local bak = sb2_power_state.backupKey(from)
      self.env.inner.save(bak, raw)
      local back = self.env.inner.load(bak)
      sb2_util.require(type(back) == "table" and back.schema_version == from,
        "backup '" .. bak .. "' could not be verified, migration aborted")
      sb2_power_state.migrate(raw)
      sb2_power_state.validate(raw)
      self.dirty = true
      _log(self, "state migrated from schema " .. from .. " to " .. raw.schema_version .. ", backup in '" .. bak .. "'")
      return raw
    end
    sb2_power_state.validate(raw)
    return raw
  end)
  if not ok then
    _disable(self, "cannot load '" .. sb2_power_state.KEY .. "', the stored state is left untouched: " .. tostring(res))
    return false
  end
  self.state = res
  _log(self, "running")
  self:fleetInit()
  return true
end

function Host:isEnabled() return self.state ~= nil and self.disabled == nil end

-- Internal: posledny den, ktoreho report mocnosti (`power:<firma>:<den>`, beforeFaction) FIS uplatnil, alebo nil
local function _lastAppliedDay(fs, company_id)
  if type(fs.external_applied) ~= "table" or company_id == nil then return nil end
  local prefix, best = "power:" .. tostring(company_id) .. ":", nil
  for _, id in ipairs(fs.external_applied) do
    if type(id) == "string" and id:sub(1, #prefix) == prefix then
      local rest = id:sub(#prefix + 1)
      local d = rest:match("^%d+$") and tonumber(rest) or nil
      if d ~= nil and (best == nil or d > best) then best = d end
    end
  end
  return best
end

-- Public API (stable): po init, s nacitanym faction state. Faction state sa uklada s dnom (commit), stav mocnosti
-- az po nom: pad medzi zapismi necha stav mocnosti pred dnom, ktoreho report (dnesne akumulatory a odlozene
-- upravy `pending_external`) FIS uz uplatnil a ulozil. Tie sa potom zahodia, inak by ich dalsi den uplatnil druhy
-- raz (vyber firmy dvakrat, obchod dvakrat). Dokaz: id `power:<firma>:<den>` v `fs.external_applied` pre den
-- novsi ako `before_day`. Vrati true, ak sa nieco zahodilo.
function Host:reconcile(fs)
  if not self:isEnabled() or type(fs) ~= "table" then return false end
  local state = self.state
  if state.before_day == nil then return false end  -- nezname (stav zo schemy 3): nic sa neda overit
  local applied = _lastAppliedDay(fs, state.company_id)
  if applied == nil or applied <= state.before_day then return false end
  local trades, pend = 0, #state.pending_external
  for _ in pairs(state.today.trade or {}) do trades = trades + 1 end
  _log(self, "warning: power state was not saved after day " .. applied .. " (last saved day " .. state.before_day
    .. "): its accumulators (" .. trades .. " trade stations) and " .. pend .. " pending faction adjustments were "
    .. "already applied by the factions and are dropped; power changes of that day are lost", "warn")
  state.today = sb2_power_state.newToday()
  state.pending_external = {}
  state.before_day = applied
  self.dirty = true
  return true
end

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

local function _systemKey(rec)
  local sys = rec.system_key
  if sys == nil and type(rec.world_coords) == "table" and #rec.world_coords >= 3 then
    sys = sb2_station.systemKey(rec.world_coords)
  end
  return sys
end

-- Internal: je stanica blokovana? Vrati true/false a frakciu blokady (prva podla id eventu). S `pick(faction)`
-- vrati ako druhu hodnotu prvu blokujucu frakciu, pre ktoru pick plati (obliehanie: ktorakolvek vo vojne s firmou).
local function _blockaded(fs, rec, day, pick)
  local sys = _systemKey(rec)
  local blocked, first = false, nil
  for _, ev in ipairs(sb2_faction_state.activeEvents(fs, day, "blockade")) do
    if ev.target_station == rec.station_id or (sys ~= nil and ev.regional_key == sys) then
      if pick == nil then return true, ev.faction end
      blocked = true
      if first == nil and pick(ev.faction) then first = ev.faction end
    end
  end
  return blocked, first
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
  local shares, owned, unpaid, last_src, besieged = {}, {}, {}, {}, {}
  for sid in pairs(fs.influence) do
    if _share(fs, sid) > 0 then shares[sid] = _share(fs, sid) end
  end
  for sid, st in pairs(state.stations) do
    last_src[sid] = st.last_src
    if st.owned_since ~= nil then
      owned[sid] = true
      -- obliehanie (P1): NPC blokada vlastnenej stanice tlaci vplyv firmy dole
      if known[sid] ~= nil and _blockaded(fs, known[sid], day) then besieged[sid] = true end
    end
    if st.unpaid then unpaid[sid] = true end
  end
  local contracts, causes = _contractShares(self, co)
  local invest = {}
  for sid, e in pairs(state.today.invest) do invest[sid] = e.pct end
  local out = sb2_power_influence.sources(self.cfg, { day = day, known = known, co = shares, owned = owned,
    unpaid = unpaid, last_src = last_src, trade = state.today.trade, contracts = contracts,
    escort = state.today.escort, invest = invest, besieged = besieged, raided = state.today.raided or {} })
  local fleet_deltas = self:fleetBefore(day, universe, fs, co, out, last_src)  -- P2 flotila (krok 2c)
  for sid, d in pairs(last_src) do _station(self, sid).last_src = d end
  state.today = sb2_power_state.newToday()
  -- den, ktory spotreboval `today` a `pending_external` (ulozi sa s nimi; reconcile po pade, schema 4)
  state.before_day = day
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
  for _, d in ipairs(fleet_deltas) do deltas[#deltas + 1] = d end
  self.day_log = { day = day, src = out, causes = causes_by }
  -- odlozene nasledky reakcii frakcii z predosleho dna (blokady, ukoncenia, ustup, pad obliehanim): FIS ich zapise
  local report = { id = "power:" .. tostring(id) .. ":" .. day, power = true, influence_deltas = deltas }
  for _, e in ipairs(state.pending_external) do
    if e.kind == "blockade" and known[e.station_id] ~= nil then
      report.blockades = report.blockades or {}
      report.blockades[#report.blockades + 1] = { faction = e.faction, station_id = e.station_id,
        regional_key = _systemKey(known[e.station_id]), days = e.days, cause = e.cause }
    elseif e.kind == "end_blockade" then
      report.end_blockades = report.end_blockades or {}
      report.end_blockades[#report.end_blockades + 1] = { faction = e.faction, station_id = e.station_id, cause = e.cause }
    elseif e.kind == "delta" and known[e.station_id] ~= nil then
      deltas[#deltas + 1] = { station_id = e.station_id, faction = e.faction, delta = e.delta }
    end
  end
  state.pending_external = {}
  if #deltas == 0 and report.blockades == nil and report.end_blockades == nil then return nil end
  return { reports = { report } }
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
      rec.power_owner, rec.power_since, rec.power_route_weight = nil, nil, nil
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
    -- migrovany stav (v1 -> v3): zaznam vlastnika dostanu drzane stanice az teraz
    for _, st in pairs(self.state.stations) do
      if st.owned_since ~= nil and st.owner == nil then st.owner = id end
    end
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
  local ok, err = fn(co.host, math.abs(income.net), "territory_income", _dayRef(co, day), "")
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

-- ---------------------------------------------------------------------------------------------
-- P1: reakcie frakcii, clo, kvadranty (docs/player-power.md 5.2, 6, 7, 8)
-- ---------------------------------------------------------------------------------------------

local function _stance(self, fid)
  local s = self.state.stance[fid]
  if s == nil then s = sb2_power_rules.newStance(); self.state.stance[fid] = s end
  return s
end

local function _queue(self, e)
  local q = self.state.pending_external
  q[#q + 1] = e
end

-- Internal: udalost frakcie voci firme (dennik, s >= 2 ide vzdy)
local function _coEvent(self, t, day, fid, p, severity)
  p = p or {}
  p.faction = fid
  _emit(self, { t = t, d = day, p = p }, severity)
end

local function _addAction(self, st, a, day)
  local keep = {}
  for _, x in ipairs(st.actions) do
    if x.expires > day then keep[#keep + 1] = x end
  end
  keep[#keep + 1] = a
  while #keep > self.cfg.limits.actions_per_faction do table.remove(keep, 1) end
  st.actions = keep
end

local function _dropOffers(self, fid, kind)
  local keep = {}
  for _, o in ipairs(self.state.offers) do
    if not (o.faction == fid and (kind == nil or o.kind == kind)) then keep[#keep + 1] = o end
  end
  self.state.offers = keep
end

local function _openOffer(self, fid)
  for _, o in ipairs(self.state.offers) do
    if o.faction == fid then return o end
  end
  return nil
end

local function _offer(self, fid, kind, day, extra)
  local state = self.state
  local o = { id = "of_" .. state.next_offer_seq, faction = fid, kind = kind, day = day,
    expires_day = day + self.cfg.rules.offer_days }
  for k, v in pairs(extra or {}) do o[k] = v end
  state.next_offer_seq = state.next_offer_seq + 1
  state.offers[#state.offers + 1] = o
  while #state.offers > self.cfg.limits.offers do table.remove(state.offers, 1) end
  return o
end

-- Internal: koniec vojny / blokad frakcie s firmou (mier): blokady ukonci FIS dalsi den, krivda klesne, primerie
local function _peace(self, fid, st, day)
  _queue(self, { kind = "end_blockade", faction = fid, cause = "co_peace" })
  st.war = nil
  for _, a in ipairs(st.actions) do
    if a.type == "blockade" and a.expires > day then a.expires = day end
  end
  sb2_power_rules.addGrievance(self.cfg, st, day, "peace", -self.cfg.grievance.peace)
  st.cooldowns.truce = day + self.cfg.rules.truce_days
  _dropOffers(self, fid, "peace")
end

-- Internal: pakt / aliancia s frakciou porusene (firma prevzala jej stanicu)
local function _betray(self, fid, st, day)
  if st.pact == nil and st.alliance == nil then return end
  st.pact, st.alliance = nil, nil
  sb2_power_rules.addGrievance(self.cfg, st, day, "betrayal", self.cfg.grievance.betrayal)
  _coEvent(self, "power.alliance_broken", day, fid, { company = self.company_name }, 3)
end

-- Internal: aplikuje rozhodnutie pravidla (8.4). Nasledky vo FIS idu cez pending_external (dalsi den).
local function _applyAction(self, fid, st, a, day, seed)
  local r = self.cfg.rules
  local g = _pct(st.grievance)
  local t = a.type
  if t == "PEACE_CO" then
    _peace(self, fid, st, day)
    _coEvent(self, "faction.co_peace", day, fid, {}, 2)
  elseif t == "PEACE_OFFER" then
    _offer(self, fid, "peace", day)
    st.cooldowns.peace_offer = day + r.offer_cooldown_days
    _coEvent(self, "faction.co_peace_offer", day, fid, {}, 2)
  elseif t == "CONTINUE_WAR_CO" then
    if a.station ~= nil then
      _queue(self, { kind = "blockade", faction = fid, station_id = a.station, days = r.blockade_days, cause = "C2" })
      st.war.station = a.station
    end
  elseif t == "WAR_CO" then
    st.war = { since = day, station = a.station }
    _queue(self, { kind = "blockade", faction = fid, station_id = a.station, days = r.blockade_days, cause = "C5" })
    st.cooldowns.blockade = day + r.blockade_days + r.blockade_cooldown_days
    _coEvent(self, "faction.co_war", day, fid, { grievance = g, station = a.station }, 3)
  elseif t == "BLOCKADE_CO" then
    _queue(self, { kind = "blockade", faction = fid, station_id = a.station, days = r.blockade_days, cause = "C6" })
    _addAction(self, st, { type = "blockade", station = a.station, start = day + 1, expires = day + 1 + r.blockade_days }, day)
    st.cooldowns.blockade = day + r.blockade_days + r.blockade_cooldown_days
    _coEvent(self, "faction.co_blockade", day, fid, { grievance = g, station = a.station }, 3)
  elseif t == "HIRE_GANG" then
    local gang = sb2_power_rules.pickGang(self.cfg, seed, fid, day)
    if gang == nil then return end  -- prazdny zoznam gangov (config): nie je koho najat
    _addAction(self, st, { type = "raid", station = a.station, gang = gang, start = day + 1,
      expires = day + 1 + r.hire_days }, day)
    st.cooldowns.hire = day + r.hire_days + r.hire_cooldown_days
    _coEvent(self, "faction.co_hired_gang", day, fid, { gang = gang, grievance = g, station = a.station }, 3)
  elseif t == "ALLIANCE_OFFER" then
    _offer(self, fid, "alliance", day, { enemy = a.enemy })
    st.cooldowns.alliance_offer = day + r.offer_cooldown_days
    _coEvent(self, "faction.co_alliance_offer", day, fid, { enemy = a.enemy }, 2)
  elseif t == "SUBMIT" then
    _offer(self, fid, "pact", day, { quadrant = a.quadrant })
    st.cooldowns.pact_offer = day + r.offer_cooldown_days
    _coEvent(self, "faction.co_submit", day, fid, { quadrant = a.quadrant }, 2)
  elseif t == "WITHDRAW" then
    _addAction(self, st, { type = "withdraw", quadrant = a.quadrant, start = day + 1,
      expires = day + 1 + r.withdraw_days }, day)
    _coEvent(self, "faction.co_withdraw", day, fid, { quadrant = a.quadrant }, 2)
  elseif t == "TARIFF_CO" then
    st.tariff = true
    _coEvent(self, "faction.co_tariff", day, fid, { grievance = g, pct = _pct(r.tariff_pct) }, 2)
  end
end

-- Internal: svet pre pravidla (iba citanie): stanice, susedstva vlastnenych stanic, sfery, kvadranty
local function _world(self, universe, fs, known, owned)
  local dist = self.env.factions.thresholds.neighbour_distance
  local stations, by_q = {}, {}
  local sids = sb2_util.sortedKeys(known)
  for _, sid in ipairs(sids) do
    local rec = known[sid]
    local q = self.env.sector_of and self.env.sector_of(rec) or sb2_power_rules.quadrantOf(self.cfg, rec.world_coords)
    stations[sid] = { coords = rec.world_coords, tier = _tierOf(self, sid), row = fs.influence[sid] or {}, q = q }
    if q ~= nil then
      local l = by_q[q]
      if l == nil then l = {}; by_q[q] = l end
      l[#l + 1] = sid
    end
  end
  local near = {}  -- [owned sid] = { sid, ... } zname stanice v susedstve (vratane nej); sfera iba pre ne
  for _, o in ipairs(owned) do
    local list = {}
    for _, sid in ipairs(sids) do
      if sid == o or sb2_power_rules.dist(stations[o].coords, stations[sid].coords) <= dist then
        list[#list + 1] = sid
        local st = stations[sid]
        if st.sphere == nil then st.sphere = sb2_faction_state.sphereOwner(fs, sid, self.env.factions) or false end
      end
    end
    near[o] = list
  end
  return { stations = stations, by_q = by_q, near = near, owned = owned, distance = dist,
    ratios = sb2_power_rules.ratios({ stations = stations, owned = owned, co_key = CO, distance = dist }) }
end

-- Internal: cielova vlastnena stanica pre frakciu F (najvyssi tier, potom vplyv F, potom id); nil = F nie je blizko
local function _target(self, w, fid)
  local best, best_key = nil, nil
  local min = self.cfg.rules.submit_min_influence
  for _, o in ipairs(w.owned) do
    local close = false
    for _, sid in ipairs(w.near[o]) do
      local st = w.stations[sid]
      if st.sphere == fid or (st.row[fid] or 0) >= min then close = true; break end
    end
    if close then
      local key = { w.stations[o].tier, w.stations[o].row[fid] or 0 }
      if best == nil or key[1] > best_key[1] or (key[1] == best_key[1] and key[2] > best_key[2]) then
        best, best_key = o, key
      end
    end
  end
  return best
end

-- Internal: kvadrant firmy, kde ma F stanicu s vplyvom >= submit_min_influence (pre C3); { id, ratio } | nil
local function _quadrantFor(self, w, fid)
  local min = self.cfg.rules.submit_min_influence
  for _, q in ipairs(sb2_util.sortedKeys(self.state.quadrants)) do
    local f_pow, co_pow, present = 0, 0, false
    for _, sid in ipairs(w.by_q[q] or {}) do
      local st = w.stations[sid]
      do
        f_pow = f_pow + (st.row[fid] or 0) * st.tier
        co_pow = co_pow + (st.row[CO] or 0) * st.tier
        if (st.row[fid] or 0) >= min then present = true end
      end
    end
    if present then return { id = q, ratio = co_pow > 0 and f_pow / co_pow or math.huge } end
  end
  return nil
end

-- Internal: denna krivda (8.2): pokles, rozpinavost, clo
local function _grievanceDay(self, w, fs, day)
  local gcfg = self.cfg.grievance
  for _, fid in ipairs(sb2_faction_state.activeIds(fs, self.env.factions)) do
    local expansion, tariff = 0, false
    for _, o in ipairs(w.owned) do
      local sphere_near, present = false, false
      for _, sid in ipairs(w.near[o]) do
        local st = w.stations[sid]
        if st.sphere == fid then sphere_near = true end
        if (st.row[fid] or 0) >= self.cfg.rules.submit_min_influence then present = true end
      end
      if sphere_near then expansion = expansion + gcfg.expansion_per_station end
      local so = self.state.stations[o]
      if present and (so.tariff or 0) >= gcfg.tariff_min - 1e-9 then tariff = true end
    end
    local st = self.state.stance[fid]
    if st ~= nil then sb2_power_rules.decay(self.cfg, st) end
    if expansion > 0 or tariff then
      st = _stance(self, fid)
      if expansion > 0 then sb2_power_rules.addGrievance(self.cfg, st, day, "expansion", math.min(gcfg.expansion_cap, expansion)) end
      if tariff then sb2_power_rules.addGrievance(self.cfg, st, day, "tariff", gcfg.tariff) end
    end
  end
end

-- Internal: pravidla C1-C9 pre vsetky frakcie so zaznamom krivdy (poradie podla id), strop novych akcii za den
local function _rulesDay(self, w, fs, day, seed)
  local cap = self.cfg.rules.max_new_co_actions_per_day
  local enemies = {}
  for fid, st in pairs(self.state.stance) do
    if st.war ~= nil or st.grievance >= self.cfg.rules.alliance_enemy_grievance then enemies[fid] = true end
  end
  for _, fid in ipairs(sb2_util.sortedKeys(self.state.stance)) do
    local st = self.state.stance[fid]
    if sb2_faction_state.isActive(fs, fid, self.env.factions) then
      local f = fs.factions[fid]
      local rep_ok = true
      if self.env.rep_ok ~= nil then
        local ok, v = pcall(self.env.rep_ok, fid, self.members or {})
        if ok and v == false then rep_ok = false end
      end
      local a = sb2_power_rules.evaluate(self.cfg, fid, { day = day, st = st, ratio = w.ratios[fid] or 0,
        fis_war = f ~= nil and f.at_war_with ~= nil, fis_enemy = f and f.at_war_with or nil, target = _target(self, w, fid),
        rep_ok = rep_ok, company_enemy = enemies, quadrant = _quadrantFor(self, w, fid),
        open_offer = _openOffer(self, fid) ~= nil, cap_left = cap, gangs = #self.cfg.rules.gangs > 0 })
      if a.new then cap = cap - 1 end
      _applyAction(self, fid, st, a, day, seed)
      if not sb2_power_rules.tariffHeld(self.cfg, st) and st.tariff and a.type ~= "TARIFF_CO" then
        st.tariff = false
        _log(self, "day " .. day .. ": " .. fid .. " lifts its tariff against the company")
      end
      st.last_rule = a.rule
      st.motivation = { rule = a.rule, type = a.type, capped = a.capped, inputs = a.inputs }
      if a.type ~= "HOLD" and a.type ~= "CONTINUE_WAR_CO" then
        _log(self, "day " .. day .. ": " .. fid .. " " .. a.rule .. " " .. a.type .. " (grievance "
          .. _pct(st.grievance) .. " %)")
      end
    end
  end
end

-- Internal: akcie v behu: najaty gang (hod), ustup z kvadrantu (delty vplyvu). Vrati { [sid] = nasobok prijmu }.
local function _actionsDay(self, w, day, seed)
  local mult = {}
  local r = self.cfg.rules
  for _, fid in ipairs(sb2_util.sortedKeys(self.state.stance)) do
    local st = self.state.stance[fid]
    for _, a in ipairs(st.actions) do
      if a.start <= day and a.expires > day then
        if a.type == "raid" then
          local so = self.state.stations[a.station]
          if so ~= nil and so.owned_since ~= nil and sb2_power_rules.raidRoll(self.cfg, seed, fid, a.station, day)
              and not self:fleetRaidBlocked(a.station, w.stations[a.station] and w.stations[a.station].q, day, fid, a.gang) then
            self.state.today.raided[a.station] = true
            mult[a.station] = r.raid_income_mult
            _coEvent(self, "faction.co_raid", day, fid, { gang = a.gang, station = a.station }, 2)
            _log(self, "day " .. day .. ": gang " .. tostring(a.gang) .. " hired by " .. fid .. " raided " .. a.station)
          end
        elseif a.type == "withdraw" then
          for _, sid in ipairs(w.by_q[a.quadrant] or {}) do
            local s = w.stations[sid]
            if (s.row[fid] or 0) > 0 then
              _queue(self, { kind = "delta", faction = fid, station_id = sid, delta = -r.withdraw_delta })
            end
          end
        end
      end
    end
  end
  return mult
end

-- Internal: cenove eventy cla (6.1) a vaha konvojov; vrati zoznam hook eventov
local function _tariffEvents(self, known, day)
  local out = {}
  for _, sid in ipairs(sb2_util.sortedKeys(self.state.stations)) do
    local st = self.state.stations[sid]
    local rec = known[sid]
    local tariff = st.owned_since ~= nil and (st.tariff or 0) or 0
    if rec ~= nil then
      rec.power_route_weight = tariff > 0 and sb2_power_station.routeWeight(self.cfg, tariff) or nil
      if tariff > 0 or (st.tariff_pushed or 0) > 0 then
        local ev = sb2_power_station.priceEvent(self.cfg, sid, tariff, day, self.company_name,
          sb2_power_station.imports(self.env.categories, rec.exports))
        if ev ~= nil then out[#out + 1] = ev end
        st.tariff_pushed = tariff > 0 and tariff or nil
      end
    end
  end
  return out
end

local function _day(self, day, universe, fs)
  local co, why, gone = _active(self)
  local state = self.state
  if co == nil then
    -- firma zanikla (api je, ale neexistuje): uvolni jej stanice. Bez modulu nemenime nic.
    if why == "no_company" and gone ~= nil and (state.company_id ~= nil or next(state.stations) ~= nil) then
      _reset(self, universe, fs, nil)
    end
    return nil
  end
  _sync(self, co, universe, fs)
  state = self.state
  self.company_name = _short(co.api.name(co.state))
  self.members = co.api.members(co.state) or {}
  local seed = universe.world_seed or "sb2"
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
      state.stations[sid].owner, state.stations[sid].tariff = nil, 0
      sb2_faction_state.setPowerOwned(fs, sid, false)
      _stationEvent(self, co, "power.station_lost", day, sid, 0, nil, 0)
    end
  end
  local tk = self.cfg.takeover
  for _, sid in ipairs(sb2_util.sortedKeys(ids)) do
    local rec, st = known[sid], _station(self, sid)
    local share = _share(fs, sid)
    local rival, rival_share = _rival(self, fs, sid)
    _logDay(self, sid, day, share, rival, rival_share)
    _milestone(self, co, st, sid, day, share)
    -- obliehatel = ktorakolvek blokujuca frakcia vo vojne s firmou (nie iba prva blokada podla id)
    local blocked, by = _blockaded(fs, rec, day, function(fid) return state.stance[fid] ~= nil and state.stance[fid].war ~= nil end)
    -- strata obliehanim (5.2): frakcia vo vojne s firmou drzi blokadu siege_loss_days, upevnenie nechrani
    local sieged = false
    if st.owned_since ~= nil then
      st.siege_days = (blocked and by ~= nil) and (st.siege_days or 0) + 1 or nil
      if (st.siege_days or 0) >= tk.siege_loss_days then
        sieged = true
        sb2_power_territory.release(st)
        st.owner, st.tariff, st.siege_days = nil, 0, nil
        if share > tk.siege_loss_to then
          _queue(self, { kind = "delta", faction = CO, station_id = sid, delta = tk.siege_loss_to - share })
        end
        _emit(self, { t = "power.station_lost_siege", d = day, p = { company = self.company_name, rival = by,
          station = sid, days = tk.siege_loss_days } }, 3, "fac:" .. by .. ":blk")
        _log(self, "day " .. day .. ": station " .. sid .. " lost to the siege of " .. by)
      end
    end
    local result = nil
    if not sieged then
      result = sb2_power_territory.step(self.cfg, st, { day = day, co = share, rival = rival_share,
        blocked = blocked, untakeable = untakeable[sid] == true })
    end
    if result ~= nil then
      local cause = self.day_log and self.day_log.causes[sid] or nil
      _stationEvent(self, co, result == "taken" and "power.station_taken" or "power.station_lost", day, sid, share,
        rival, rival_share, result == "taken" and cause or nil)
      _log(self, "day " .. day .. ": station " .. sid .. " " .. result .. " (company " .. _pct(share) .. " %)")
      if result == "taken" then
        st.owner, st.tariff = state.company_id, 0
        -- krivda predosleho vlastnika (najsilnejsia NPC frakcia na stanici), zrada paktu / aliancie
        if rival ~= nil then
          local fst = _stance(self, rival)
          _betray(self, rival, fst, day)
          sb2_power_rules.addGrievance(self.cfg, fst, day, "takeover", self.cfg.grievance.takeover)
        end
      else
        st.owner, st.tariff = nil, 0
      end
    end
  end
  for sid in pairs(state.influence_log) do
    if not ids[sid] then state.influence_log[sid] = nil end
  end
  _syncMarks(self, universe, fs)
  local owned = {}
  for _, sid in ipairs(sb2_util.sortedKeys(state.stations)) do
    if state.stations[sid].owned_since ~= nil and known[sid] then owned[#owned + 1] = sid end
  end
  -- kvadranty (7.2, mriezkovy nahradnik sektorov)
  local w = _world(self, universe, fs, known, owned)
  local qlist = {}
  for _, sid in ipairs(sb2_util.sortedKeys(known)) do
    local s = w.stations[sid]
    qlist[#qlist + 1] = { q = s.q, tier = s.tier, owned = state.stations[sid] ~= nil and state.stations[sid].owned_since ~= nil }
  end
  for _, e in ipairs(sb2_power_territory.quadrantStep(self.cfg, state.quadrants, qlist, day)) do
    _emit(self, { t = "power.quadrant_" .. e.kind, d = day, p = { company = self.company_name, quadrant = e.q,
      share = _pct(e.share) } }, 3)
    _log(self, "day " .. day .. ": quadrant " .. e.q .. " " .. e.kind .. " (share " .. _pct(e.share) .. " %)")
  end
  -- moc a uroven
  local tiers = {}
  for i = 1, #owned do tiers[i] = _tierOf(self, owned[i]) end
  local nq = sb2_util.count(state.quadrants)
  local p = sb2_power_territory.power(self.cfg, tiers, nq, 0)
  local tier, below = sb2_power_territory.tier(self.cfg, state.tier, p, nq, state.tier_below_days)
  if tier ~= state.tier then
    _emit(self, { t = "power.tier_changed", d = day,
      p = { company = self.company_name, level = tier, p = p, prev = state.tier } }, 2)
  end
  state.power_p, state.tier, state.tier_below_days = p, tier, below
  -- krivda a reakcie frakcii (8), akcie v behu (najaty gang, ustup)
  _grievanceDay(self, w, fs, day)
  _rulesDay(self, w, fs, day, seed)
  for _, o in ipairs(state.offers) do
    if o.expires_day <= day then _log(self, "day " .. day .. ": offer " .. o.id .. " of " .. o.faction .. " expired") end
  end
  local open = {}
  for _, o in ipairs(state.offers) do
    if o.expires_day > day then open[#open + 1] = o end
  end
  state.offers = open
  local raid_mult = _actionsDay(self, w, day, seed)
  -- prijem, sprava a clo
  local owned_map, exempt, pact_q = {}, {}, {}
  for fid, st in pairs(state.stance) do
    if st.alliance ~= nil then exempt[fid] = true end
    if st.pact ~= nil and st.pact.quadrant ~= nil then pact_q[st.pact.quadrant] = true end
  end
  local list = {}
  for i = 1, #owned do
    local sid = owned[i]
    local rec = known[sid]
    local blocked = _blockaded(fs, rec, day)
    local q = w.stations[sid].q
    local mult = 1
    if q ~= nil and state.quadrants[q] ~= nil then mult = mult * self.cfg.quadrant.income_mult end
    if q ~= nil and pact_q[q] then mult = mult * (1 + self.cfg.rules.pact_income_bonus) end
    if raid_mult[sid] ~= nil then mult = mult * raid_mult[sid] end
    list[i] = { station_id = sid, tier = tiers[i], co = _share(fs, sid), facility = _facility(self, rec),
      blockaded = blocked, mult = mult ~= 1 and mult or nil }
    owned_map[sid] = { tariff = state.stations[sid].tariff or 0, blockaded = blocked }
  end
  if #list > 0 then
    local income = sb2_power_territory.income(self.cfg, list)
    local paid = _settle(self, co, day, income)
    for i = 1, #owned do state.stations[owned[i]].unpaid = (not paid and income.net < 0) or nil end
    local per, tariff_total = sb2_power_station.tariffIncome(self.cfg, universe.trade_flows, owned_map, day,
      self.env.base_price, exempt)
    if tariff_total > 0 then
      local ok, err = co.host:credit(tariff_total, "tariff_income", _dayRef(co, day), "")
      if not ok and err ~= "ref_conflict" then
        _log(self, "warning: tariff income of day " .. day .. " (" .. tariff_total .. " px) not booked: " .. tostring(err), "warn")
        tariff_total = 0
      else
        _log(self, "day " .. day .. ": tariff income " .. tariff_total .. " px")
      end
    end
    for sid, e in pairs(per) do
      local row = income.stations[sid]
      if row ~= nil then row[3] = e.px end
    end
    state.income_days[#state.income_days + 1] = { d = day, net = paid and income.net or 0, tariff = tariff_total,
      stations = income.stations }
    while #state.income_days > self.cfg.limits.income_days do table.remove(state.income_days, 1) end
  end
  local events = _tariffEvents(self, known, day)
  for _, e in ipairs(self:fleetAfter(day, universe, fs, co)) do events[#events + 1] = e end  -- P2 flotila (krok 3b)
  self.dirty = true
  if #events == 0 then return nil end
  return events
end

-- Public API (stable): ctx.power.afterFaction (po FIS). Vrati zoznam cenovych eventov pre hook-inbox alebo nil.
function Host:afterFaction(day, universe, fs)
  if not self:isEnabled() then return nil end
  local ok, res = pcall(_day, self, day, universe, fs)
  self.day_log = nil
  if not ok then
    _disable(self, "day step failed on day " .. day .. ": " .. tostring(res))
    return nil
  end
  return res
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
  -- posledna stanica clena (admin prikazy `/sb2 power` bez id stanice), P1
  if member and type(args.uuid) == "string" and self.state.last_station[args.uuid] ~= args.station_id then
    self.state.last_station[args.uuid] = args.station_id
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
          loss_days = st.loss_days }, log),
        tariff = st.owned_since and (st.tariff or 0) or nil, siege_days = st.siege_days,
        blockaded_by = select(2, _blockaded(fs, known[sid], day)) }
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
  local company = type(co.state.company) == "table" and co.state.company or {}
  return { ok = true, color = type(company.color) == "string" and company.color or nil,
    day = day, company = co.api.name(co.state), member = member == true, tier = state.tier,
    p = state.power_p, next_p = next_p, income = last and last.d == day and last.net or 0,
    tariff_income = last and last.d == day and last.tariff or 0, quadrants = sb2_util.count(state.quadrants),
    threshold = self.cfg.takeover.threshold, rows = rows, hidden = hidden,
    stance = sb2_power_host.stanceRows(self, fs, day), offers = sb2_util.deepCopy(state.offers) }
end

-- Public API (stable)
-- Postoj frakcii voci firme pre UI a `/sb2 power` (iba frakcie s krivdou, akciou alebo paktom), zoradene podla
-- krivdy. Riadok { faction, grievance, rule, type, war_since?, tariff, pact, alliance, actions = { {type, station?,
-- quadrant?, gang?, expires} }, inputs = posledne 3 vstupy krivdy }.
function sb2_power_host.stanceRows(self, fs, day)
  local out = {}
  for _, fid in ipairs(sb2_util.sortedKeys(self.state.stance)) do
    local st = self.state.stance[fid]
    local actions = {}
    for _, a in ipairs(st.actions) do
      if a.expires > day then
        actions[#actions + 1] = { type = a.type, station = a.station, quadrant = a.quadrant, gang = a.gang,
          expires = a.expires }
      end
    end
    if st.grievance > 0.0005 or #actions > 0 or st.war ~= nil or st.tariff or st.pact ~= nil or st.alliance ~= nil then
      local inputs = {}
      for i = math.max(1, #st.inputs - 2), #st.inputs do inputs[#inputs + 1] = st.inputs[i] end
      out[#out + 1] = { faction = fid, grievance = st.grievance, rule = st.last_rule,
        type = st.motivation and st.motivation.type or nil, war_since = st.war and st.war.since or nil,
        tariff = st.tariff, pact = st.pact ~= nil, alliance = st.alliance ~= nil, actions = actions, inputs = inputs }
    end
  end
  table.sort(out, function(a, b)
    if a.grievance ~= b.grievance then return a.grievance > b.grievance end
    return a.faction < b.faction
  end)
  return out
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

-- Public API (stable)
-- Osobne cenove riadky pre dorucenie stanice (docs/player-power.md 6.5): na stanici firmy -home_discount pre
-- clenov, na stanici frakcie s clom proti firme (C8) +tariff_pct (vo vojne tariff_pct_war). nil = ziadny riadok.
function Host:rowsFor(station_id, fs)
  local co = _active(self)
  if co == nil or type(station_id) ~= "string" then return nil end
  local members = {}
  for _, uuid in ipairs(co.api.members(co.state) or {}) do
    if #members < self.cfg.limits.row_members then members[#members + 1] = uuid end
  end
  if #members == 0 then return nil end
  local st = self.state.stations[station_id]
  if st ~= nil and st.owned_since ~= nil then
    return { home = { pct = self.cfg.station.home_discount, uuids = members } }
  end
  local owner = sb2_faction_state.sphereOwner(fs, station_id, self.env.factions)
  local s = owner and self.state.stance[owner] or nil
  if s ~= nil and s.tariff then
    local r = self.cfg.rules
    return { tariff = { faction = owner, pct = s.war and r.tariff_pct_war or r.tariff_pct, uuids = members } }
  end
  return nil
end

local function _member(self, args)
  local co, why = _active(self)
  if co == nil then return nil, why end
  if type(args) ~= "table" or type(args.uuid) ~= "string" or not co.api.isMember(co.state, args.uuid) then
    return nil, "not_member"
  end
  return co
end

local function _replay(self, op_id)
  for i = 1, #self.state.op_ring do
    if self.state.op_ring[i][1] == op_id then return self.state.op_ring[i][2] end
  end
  return nil
end

-- Public API (stable): sb2.universe.powerPolicy { v, op_id, uuid, station_id, tariff }
-- Clo na vlastnenej stanici (6.1). Plati od dalsieho ekonomickeho dna (cenovy event ide dennym krokom).
function Host:policy(universe, fs, day, args)
  if not self:isEnabled() then return { ok = false, reason = "disabled" } end
  if type(args) ~= "table" or args.v ~= PROTOCOL or type(args.op_id) ~= "string" or args.op_id == "" or #args.op_id > 80
      or type(args.station_id) ~= "string" then
    return { ok = false, reason = "bad_request" }
  end
  local co, why = _member(self, args)
  if co == nil then return { ok = false, reason = why } end
  _sync(self, co, universe, fs)
  local old = _replay(self, args.op_id)
  if old ~= nil then return old end
  local st = self.state.stations[args.station_id]
  if st == nil or st.owned_since == nil then return { ok = false, reason = "not_owned" } end
  local tariff = sb2_power_station.tariffStep(self.cfg, args.tariff)
  if tariff == nil then return { ok = false, reason = "bad_tariff" } end
  st.tariff = tariff
  local reply = { ok = true, tariff = tariff }
  _remember(self, args.op_id, reply)
  self.dirty = true
  _emit(self, { t = "power.tariff_set", d = day, p = { company = _short(co.api.name(co.state)), station = args.station_id,
    pct = _pct(tariff), player = _short(args.name or args.uuid) } }, 1)
  _log(self, "tariff at " .. args.station_id .. " set to " .. _pct(tariff) .. " %")
  return reply
end

-- Internal: prijatie ponuky (C1 mier, C3 pakt, C4 aliancia)
local function _accept(self, o, day, who)
  local st = _stance(self, o.faction)
  if o.kind == "peace" then
    _peace(self, o.faction, st, day)
    _coEvent(self, "faction.co_peace", day, o.faction, {}, 2)
  elseif o.kind == "pact" then
    st.pact = { since = day, quadrant = o.quadrant }
    st.tariff = false
    for _, a in ipairs(st.actions) do
      if a.expires > day and (a.type == "withdraw" or a.type == "raid") then a.expires = day end
    end
    _emit(self, { t = "power.pact_accepted", d = day, p = { company = self.company_name, faction = o.faction,
      player = who } }, 2)
  elseif o.kind == "alliance" then
    st.alliance = { since = day, enemy = o.enemy }
    st.tariff = false
    _emit(self, { t = "power.alliance_accepted", d = day, p = { company = self.company_name, faction = o.faction,
      player = who } }, 2)
  end
end

-- Public API (stable): sb2.universe.powerDiplomacy { v, op_id, uuid, offer_id, action = accept|decline }
function Host:diplomacy(universe, fs, day, args)
  if not self:isEnabled() then return { ok = false, reason = "disabled" } end
  if type(args) ~= "table" or args.v ~= PROTOCOL or type(args.op_id) ~= "string" or args.op_id == "" or #args.op_id > 80
      or type(args.offer_id) ~= "string" or (args.action ~= "accept" and args.action ~= "decline") then
    return { ok = false, reason = "bad_request" }
  end
  local co, why = _member(self, args)
  if co == nil then return { ok = false, reason = why } end
  _sync(self, co, universe, fs)
  local old = _replay(self, args.op_id)
  if old ~= nil then return old end
  self.company_name = _short(co.api.name(co.state))
  local found = nil
  for _, o in ipairs(self.state.offers) do
    if o.id == args.offer_id and o.expires_day > day then found = o end
  end
  if found == nil then return { ok = false, reason = "no_offer" } end
  _dropOffers(self, found.faction, found.kind)
  if args.action == "accept" then _accept(self, found, day, _short(args.name or args.uuid)) end
  local reply = { ok = true, kind = found.kind, faction = found.faction, action = args.action }
  _remember(self, args.op_id, reply)
  self.dirty = true
  _log(self, "offer " .. found.id .. " (" .. found.kind .. ") of " .. found.faction .. " " .. args.action .. "ed")
  return reply
end

-- Internal: stanica pre `/sb2 power`: posledna, kde clen otvoril Uzemie / obchodoval; inak prva vlastnena
local function _currentStation(self, uuid, known)
  local sid = type(uuid) == "string" and self.state.last_station[uuid] or nil
  if sid ~= nil and known[sid] ~= nil then return sid end
  return nil
end

local function _firstOwned(self, known)
  for _, sid in ipairs(sb2_util.sortedKeys(self.state.stations)) do
    if self.state.stations[sid].owned_since ~= nil and known[sid] ~= nil then return sid end
  end
  return nil
end

-- Internal: admin nastavi vplyv firmy na stanici na `target` (0..1) cez FIS (report mocnosti): NPC frakcie sa
-- najprv pomerne znizia, aby sucet ostal <= 1 (normalizacia by inak znizila aj firmu).
-- Vrati true / false (report uz bol uplatneny, FIS ho zahodil; nic sa nezmenilo).
local function _nextAdminSeq(self)
  self.state.admin_seq = (self.state.admin_seq or 0) + 1  -- perzistentne (schema 4): id nesmie kolidovat po restarte
  self.dirty = true
  return self.state.admin_seq
end

local function _setInfluence(self, fs, sid, target, day)
  local row = fs.influence[sid] or {}
  local others = 0
  for fid, v in pairs(row) do
    if fid ~= CO then others = others + v end
  end
  local deltas = {}
  local k = others > 0 and math.min(1, (1 - target) / others) or 1
  for _, fid in ipairs(sb2_util.sortedKeys(row)) do
    if fid ~= CO and k < 1 then deltas[#deltas + 1] = { station_id = sid, faction = fid, delta = row[fid] * (k - 1) } end
  end
  deltas[#deltas + 1] = { station_id = sid, faction = CO, delta = target - (row[CO] or 0) }
  local id = "power:admin:" .. day .. ":" .. _nextAdminSeq(self) .. ":" .. sid
  local applied = sb2_faction_rules.applyExternal(fs, { reports = { { id = id, power = true, influence_deltas = deltas } } },
    self.env.factions, day)
  if #applied.skipped > 0 then
    _log(self, "error: admin influence report '" .. id .. "' was already applied, command ignored", "error")
    return false
  end
  return true
end

local REACTIONS = { tariff = "TARIFF_CO", blockade = "BLOCKADE_CO", gang = "HIRE_GANG", war = "WAR_CO",
  peace = "PEACE_CO", pact = "SUBMIT", withdraw = "WITHDRAW", alliance = "ALLIANCE_OFFER", peaceoffer = "PEACE_OFFER" }
sb2_power_host.REACTIONS = REACTIONS

-- Public API (stable)
-- `/sb2 power ...` z command processora (docs/in-game-test-checklist.md blok 22). args = { uuid, admin, words }.
-- Vrati { key, params } pre i18n odpoved (volajuci prelozi). Admin prikazy: influence <0-100>, take, grievance
-- <frakcia> <0-100>, react <frakcia> <reakcia>. Clen: tariff <0-20>, accept|decline <ponuka>. Bez slova: prehlad.
function Host:command(universe, fs, day, args)
  if not self:isEnabled() then return { key = "power.cmd.disabled" } end
  local co, why = _active(self)
  if co == nil then return { key = "power.dormant." .. tostring(why) } end
  _sync(self, co, universe, fs)
  self.company_name = _short(co.api.name(co.state))
  local words = type(args.words) == "table" and args.words or {}
  local sub = type(words[1]) == "string" and string.lower(words[1]) or "status"
  local known = _known(universe)
  local member = type(args.uuid) == "string" and co.api.isMember(co.state, args.uuid)
  local here = _currentStation(self, args.uuid, known)
  if sub == "fleet" then return self:fleetCommand(universe, fs, day, args, co) end
  if sub == "status" then
    local owned, stance = {}, {}
    for _, sid in ipairs(sb2_util.sortedKeys(self.state.stations)) do
      local st = self.state.stations[sid]
      if st.owned_since ~= nil then
        owned[#owned + 1] = sid .. " " .. _pct(_share(fs, sid)) .. "% t" .. _pct(st.tariff or 0)
          .. (st.siege_days and (" siege " .. st.siege_days) or "")
      end
    end
    for _, r in ipairs(sb2_power_host.stanceRows(self, fs, day)) do
      stance[#stance + 1] = r.faction .. " " .. _pct(r.grievance) .. "% " .. tostring(r.rule) .. ":" .. tostring(r.type)
        .. (r.war_since and " WAR" or "") .. (r.tariff and " TARIFF" or "") .. (r.pact and " PACT" or "")
        .. (r.alliance and " ALLY" or "")
    end
    local offers = {}
    for _, o in ipairs(self.state.offers) do offers[#offers + 1] = o.id .. "=" .. o.kind .. ":" .. o.faction end
    return { key = "power.cmd.status", params = { self.company_name, self.state.tier, self.state.power_p,
      tostring(here or "-"), #owned > 0 and table.concat(owned, ", ") or "-",
      #stance > 0 and table.concat(stance, "; ") or "-", #offers > 0 and table.concat(offers, ", ") or "-" } }
  end
  if sub == "tariff" or sub == "accept" or sub == "decline" then
    if not member then return { key = "power.error.not_member" } end
    local op = "cmd:" .. day .. ":" .. _nextAdminSeq(self) .. ":" .. tostring(args.clock or 0)
    if sub == "tariff" then
      local sid = here or _firstOwned(self, known)
      local n = tonumber(words[2])
      if sid == nil or n == nil then return { key = "power.cmd.usage" } end
      local r = self:policy(universe, fs, day, { v = PROTOCOL, op_id = op, uuid = args.uuid, name = args.name,
        station_id = sid, tariff = n / 100 })
      if not r.ok then return { key = "power.error." .. tostring(r.reason) } end
      return { key = "power.cmd.tariff", params = { sid, _pct(r.tariff) } }
    end
    local r = self:diplomacy(universe, fs, day, { v = PROTOCOL, op_id = op, uuid = args.uuid, name = args.name,
      offer_id = tostring(words[2]), action = sub })
    if not r.ok then return { key = "power.error." .. tostring(r.reason) } end
    return { key = "power.cmd.offer", params = { r.kind, r.faction, r.action } }
  end
  if args.admin ~= true then return { key = "diag.error.notAdmin", params = { "power " .. sub } } end
  if sub == "influence" or sub == "take" then
    local sid = here
    if sid == nil then return { key = "power.cmd.nostation" } end
    local n = sub == "take" and math.max(60, _pct(self.cfg.takeover.threshold + self.cfg.takeover.margin))
      or tonumber(words[2])
    if n == nil or n < 0 or n > 100 then return { key = "power.cmd.usage" } end
    if not _setInfluence(self, fs, sid, n / 100, day) then return { key = "power.cmd.duplicate" } end
    if sub == "take" then
      local st = _station(self, sid)
      if st.owned_since == nil then
        st.owned_since, st.consolidated_until = day, day + self.cfg.takeover.consolidation_days
        st.lead_days, st.loss_days, st.owner, st.tariff = 0, 0, self.state.company_id, 0
        local rival = _rival(self, fs, sid)
        _stationEvent(self, co, "power.station_taken", day, sid, _share(fs, sid), rival, rival and fs.influence[sid][rival] or 0)
        if rival ~= nil then
          local fst = _stance(self, rival)
          _betray(self, rival, fst, day)
          sb2_power_rules.addGrievance(self.cfg, fst, day, "takeover", self.cfg.grievance.takeover)
        end
        _syncMarks(self, universe, fs)
      end
    end
    self.dirty = true
    _log(self, "admin: " .. sub .. " at " .. sid .. " -> company " .. _pct(_share(fs, sid)) .. " %")
    return { key = "power.cmd.influence", params = { sid, _pct(_share(fs, sid)) } }
  end
  local fid = type(words[2]) == "string" and string.lower(words[2]) or nil
  if fid == nil or not sb2_faction_state.isActive(fs, fid, self.env.factions) then
    return { key = "power.cmd.nofaction", params = { tostring(words[2]) } }
  end
  if sub == "grievance" then
    local n = tonumber(words[3])
    if n == nil or n < 0 or n > 100 then return { key = "power.cmd.usage" } end
    local st = _stance(self, fid)
    sb2_power_rules.addGrievance(self.cfg, st, day, "admin", n / 100 - st.grievance)
    self.dirty = true
    _log(self, "admin: grievance of " .. fid .. " set to " .. _pct(st.grievance) .. " %")
    return { key = "power.cmd.grievance", params = { fid, _pct(st.grievance) } }
  end
  if sub == "react" then
    local kind = REACTIONS[type(words[3]) == "string" and string.lower(words[3]) or ""]
    if kind == nil then return { key = "power.cmd.usage" } end
    local st = _stance(self, fid)
    local station = nil
    if here ~= nil and self.state.stations[here] ~= nil and self.state.stations[here].owned_since ~= nil then station = here end
    station = station or _firstOwned(self, known)
    local needs = { BLOCKADE_CO = true, HIRE_GANG = true, WAR_CO = true }
    if needs[kind] and station == nil then return { key = "power.cmd.noowned" } end
    if (kind == "PEACE_CO" or kind == "PEACE_OFFER") and st.war == nil then return { key = "power.cmd.nowar", params = { fid } } end
    local a = { rule = "admin", type = kind, station = station, enemy = fs.factions[fid].at_war_with or fid,
      quadrant = (station and (self.env.sector_of and self.env.sector_of(known[station])
        or sb2_power_rules.quadrantOf(self.cfg, known[station].world_coords))) or "-" }
    _applyAction(self, fid, st, a, day, universe.world_seed or "sb2")
    st.last_rule, st.motivation = "admin", { rule = "admin", type = kind, inputs = {} }
    self.dirty = true
    _log(self, "admin: reaction " .. kind .. " of " .. fid .. (station and (" at " .. station) or ""))
    return { key = "power.cmd.react", params = { fid, kind, tostring(station or "-") } }
  end
  return { key = "power.cmd.usage" }
end

-- ---------------------------------------------------------------------------------------------
-- Utok na stanicu (docs/station-assault.md 6.1, 8.3): stable API pre sb2_assault_host. Citanie a zmeny v pamati;
-- volane zo sprav a ticku hosta, endOccupation / loseStation / addGrievance aj z denneho kroku 3b (afterFaction,
-- moze byt rozrezany). Zapis do mod storage robi iba hlavne vlakno (Host:save).
-- ---------------------------------------------------------------------------------------------

-- Public API (stable): "@co", ak stanicu drzi firma (vlastnictvo alebo okupacia), inak nil
function Host:ownerOf(sid)
  local st = self.state ~= nil and self.state.stations[sid] or nil
  if st ~= nil and st.owned_since ~= nil then return CO end
  return nil
end

-- Public API (stable): stav stanice { owned, status, acquired, tariff, since } (kopia) alebo nil
function Host:stationInfo(sid)
  local st = self.state ~= nil and self.state.stations[sid] or nil
  if st == nil then return nil end
  return { owned = st.owned_since ~= nil, status = st.status, acquired = st.acquired, tariff = st.tariff or 0,
    since = st.owned_since, consolidated_until = st.consolidated_until }
end

-- Public API (stable): aktivna firma { id, name, members = {uuid}, pool = px, tier, p, co } alebo nil, dovod
function Host:companyInfo()
  local co, why = _active(self)
  if co == nil then return nil, why end
  local balances = type(co.state.balances) == "table" and co.state.balances or {}
  return { id = co.api.realId(co.state), name = _short(co.api.name(co.state)), members = co.api.members(co.state) or {},
    pool = balances.pool or 0, tier = self.state.tier, p = self.state.power_p, co = co,
    is_member = function(uuid) return co.api.isMember(co.state, uuid) end }
end

-- Public API (stable): krivda a vojna frakcie voci firme { grievance, war = {since, station}|nil, tariff } (kopia)
function Host:stanceOf(fid)
  local st = self.state ~= nil and self.state.stance[fid] or nil
  if st == nil then return { grievance = 0, war = nil, tariff = false } end
  return { grievance = st.grievance, war = st.war and { since = st.war.since, station = st.war.station } or nil,
    tariff = st.tariff == true, actions = sb2_util.deepCopy(st.actions) }
end

-- Public API (stable)
-- Vojna firmy s frakciou (co_war) zacne hned (4.2, 6.1); krivda aspon `grievance_min`. Vrati true, ak vojna
-- zacala teraz (nie uz bezala).
function Host:declareWar(fid, day, sid, grievance_min)
  local st = _stance(self, fid)
  local started = st.war == nil
  if started then st.war = { since = day, station = sid } end
  if grievance_min ~= nil and st.grievance < grievance_min then
    sb2_power_rules.addGrievance(self.cfg, st, day, "assault", grievance_min - st.grievance)
  end
  self.dirty = true
  return started
end

-- Public API (stable): krivda frakcie +/- (zdroj `key`); vrati skutocnu zmenu
function Host:addGrievance(fid, day, key, value)
  local d = sb2_power_rules.addGrievance(self.cfg, _stance(self, fid), day, key, value)
  self.dirty = true
  return d
end

-- Public API (stable)
-- Stanica je okupovana firmou hned po vyhre (6.1): owned_since = day, status occupied, acquired force. Znacky
-- vlastnictva v universe a FIS sa nastavia hned (UI, obchodnik, pravidla). Vrati true.
function Host:markOccupied(universe, fs, sid, day)
  local st = _station(self, sid)
  st.owned_since, st.status, st.acquired = day, "occupied", "force"
  st.consolidated_until, st.lead_days, st.loss_days, st.siege_days = nil, 0, 0, nil
  st.owner, st.tariff = self.state.company_id, st.tariff or 0
  _syncMarks(self, universe, fs)
  self.dirty = true
  return true
end

-- Public API (stable)
-- Koniec okupacie (U <= unrest_end): stav owned, zacne upevnenie (consolidation_days). Vrati true, ak stanica
-- bola okupovana.
function Host:endOccupation(sid, day)
  local st = self.state ~= nil and self.state.stations[sid] or nil
  if st == nil or st.status ~= "occupied" or st.owned_since == nil then return false end
  st.status = "owned"
  st.consolidated_until = day + self.cfg.takeover.consolidation_days
  self.dirty = true
  return true
end

-- Public API (stable)
-- Strata stanice mimo pravidiel vplyvu (vzbura, protiutok, admin). Vrati true, ak ju firma drzala.
function Host:loseStation(universe, fs, sid, day, reason)
  local st = self.state ~= nil and self.state.stations[sid] or nil
  if st == nil or st.owned_since == nil then return false end
  sb2_power_territory.release(st)
  st.owner, st.tariff, st.siege_days = nil, 0, nil
  _syncMarks(self, universe, fs)
  _log(self, "day " .. day .. ": station " .. sid .. " lost (" .. tostring(reason) .. ")")
  self.dirty = true
  return true
end

-- Public API (stable): tier stanice (hlasenie z terminalu, inak default_tier)
function Host:stationTier(sid)
  if self.state == nil then return self.cfg.station.default_tier end
  return _tierOf(self, sid)
end

-- Public API (stable): index urovne mocnosti firmy v configu (id = nil -> aktualna uroven)
function Host:tierIndex(id)
  for i, t in ipairs(self.cfg.tiers) do if t.id == (id or (self.state and self.state.tier)) then return i end end
  return nil
end

-- Public API (stable): zapise stav ak sa zmenil; true = zapisane
function Host:save()
  -- odlozene riadky knihy dna (clo, udrzba) PRED stavom, ktory ich povazuje za zauctovane (docs/trading-company.md 5.6)
  local co = self.env.get_company_host()
  if co ~= nil and type(co.commit) == "function" then co:commit() end
  if self.fleet_host ~= nil then self.fleet_host:save() end  -- P2: vlastny kluc, vlastna chyba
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

-- ---------------------------------------------------------------------------------------------
-- P2 flotila (docs/player-power.md 9, 10): modul sb2_fleet_host, env.fleet_cfg = sb2_fleet.config alebo
-- env.load_fleet_cfg = fn() -> config (bez nich flotila nie je). Chyba flotily vypne iba flotilu (vlastny stav, vlastny kluc), mocnost bezi dalej.
-- ---------------------------------------------------------------------------------------------

-- Internal: vytvori a nacita flotilu (volane z init)
function Host:fleetInit()
  if self.env.fleet_cfg == nil and type(self.env.load_fleet_cfg) ~= "function" then return false end
  local ok, res = pcall(function()
    local mod = sb2_load("sb2_fleet_host")
    local cfg = self.env.fleet_cfg or self.env.load_fleet_cfg()
    local fleet = mod.new({ inner = self.env.inner, cfg = cfg, power_cfg = self.cfg,
      factions = self.env.factions, log = self.env.log, power = self, chain_rules = self.env.chain_rules,
      categories = self.env.categories, risk_cfg = self.env.fleet_risk_cfg })
    fleet:init()
    return fleet
  end)
  if not ok then
    self.env.log("[SB2_FLEET] P2 fleet not available: " .. tostring(res), "error")
    return false
  end
  self.fleet_host = res
  return true
end

-- Public API (stable): flotila (sb2_fleet_host) alebo nil; pre utok na stanicu (A1) a trade flow (kryt eskortou)
function Host:fleet()
  local f = self.fleet_host
  if f ~= nil and f:isEnabled() then return f end
  return nil
end

-- Public API (stable): konvoj na trase aktivnej Eskorty flotily neprepadne (volane z trade flow, iba citanie)
-- Chyba flotily (pcall) vypne iba flotilu, konvoj sa vyhodnoti bez krytu.
function Host:fleetEscortCover(convoy, day)
  local f = self:fleet()
  if f == nil then return false end
  local ok, res = pcall(f.escortCover, f, convoy, day)
  if not ok then
    f:fail("escort cover check failed on day " .. tostring(day) .. ": " .. tostring(res))
    return false
  end
  return res == true
end

-- Internal: krok 2c flotily; vrati delty vplyvu NPC frakcii (blokada) pre dnesny report
function Host:fleetBefore(day, universe, fs, co, out, last_src)
  local f = self:fleet()
  if f == nil then return {} end
  local ok, res = pcall(f.beforeFaction, f, day, universe, fs, co, out, last_src)
  if not ok then
    f:fail("day step (before factions) failed on day " .. day .. ": " .. tostring(res))
    return {}
  end
  return res or {}
end

-- Internal: krok 3b flotily (zaloha, udrzba, dezercia); vrati cenove eventy
function Host:fleetAfter(day, universe, fs, co)
  local f = self:fleet()
  if f == nil then return {} end
  local ok, res = pcall(f.afterFaction, f, day, universe, fs, co)
  if not ok then
    f:fail("day step (after factions) failed on day " .. day .. ": " .. tostring(res))
    return {}
  end
  return res or {}
end

-- Internal: napad najateho gangu zastaveny flotilou (Straz na stanici / Hliadka v kvadrante)
function Host:fleetRaidBlocked(station_id, quadrant, day, fid, gang)
  local f = self:fleet()
  if f == nil then return false end
  local ok, res = pcall(f.raidBlocked, f, station_id, quadrant, day)
  if not ok then
    f:fail("raid check failed on day " .. tostring(day) .. ": " .. tostring(res))  -- iba flotila, najazd sa vyhodnoti bez nej
    return false
  end
  if res ~= true then return false end
  _log(self, "day " .. day .. ": raid of gang " .. tostring(gang) .. " hired by " .. tostring(fid) .. " on " .. station_id
    .. " stopped by the company fleet")
  return true
end

-- Public API (stable): sprava pultu (sb2_universe_host); kind = list|buy|ship|preview|issue|cancel
function Host:fleetMessage(kind, universe, fs, day, args)
  local f = self:fleet()
  if f == nil then return { ok = false, reason = "disabled" } end
  local co = _active(self)
  if co ~= nil then self.company_name = _short(co.api.name(co.state)) end
  local ok, res = pcall(f.message, f, kind, universe, fs, day, args, co)
  if not ok then
    self.env.log("[SB2_FLEET] error: message " .. tostring(kind) .. " failed: " .. tostring(res), "error")
    return { ok = false, reason = "failed" }
  end
  return res
end

-- Internal: `/sb2 power fleet ...`
function Host:fleetCommand(universe, fs, day, args, co)
  local f = self:fleet()
  if f == nil then return { key = "fleet.cmd.disabled" } end
  return f:command(universe, fs, day, args, co)
end

-- Public API (stable): zrkadlo radia flotily (kluc `fr`)
function Host:fleetMirror()
  local f = self:fleet()
  if f == nil then return {} end
  return f:mirrorEntries()
end

-- Internal (pre flotilu): dennik
function Host:fleetEmit(draft, severity) return _emit(self, draft, severity) end

-- Internal (pre flotilu): krivda frakcie voci firme (blokada flotilou, porazeni utocnici)
function Host:fleetGrievance(fid, day, key, value)
  if fid == nil or fid == CO then return 0 end
  self.dirty = true
  return sb2_power_rules.addGrievance(self.cfg, _stance(self, fid), day, key, value)
end

-- Internal (pre flotilu): firma vyhlasi vojnu frakcii rozkazom Blokada (9.5: potvrdenie v pulte)
function Host:fleetDeclareWar(fid, day, station_id)
  local st = _stance(self, fid)
  if st.war ~= nil then return false end
  _betray(self, fid, st, day)
  st.war = { since = day }
  self.dirty = true
  _log(self, "day " .. day .. ": the company declared war on " .. fid .. " (fleet blockade of " .. tostring(station_id) .. ")")
  return true
end

-- Internal (pre flotilu): Straz prelomila blokadu frakcie na vlastnej stanici (FIS ju ukonci dalsi den)
function Host:fleetEndBlockade(fid, station_id)
  _queue(self, { kind = "end_blockade", faction = fid, station_id = station_id, cause = "fleet_guard" })
  self.dirty = true
end

-- Internal (pre flotilu): delta vplyvu do dalsieho dna (admin vyhodnotenie mimo dna)
function Host:fleetQueueDelta(station_id, faction, delta)
  _queue(self, { kind = "delta", faction = faction, station_id = station_id, delta = delta })
  self.dirty = true
end

-- Internal (pre flotilu): perzistentne poradove cislo admin prikazu
function Host:fleetAdminSeq() return _nextAdminSeq(self) end

_G["sb2_power_host"] = sb2_power_host
return sb2_power_host
