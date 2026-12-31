-- mod/scripts/sb2_contract_host.lua
-- Serverovy stavovy obal zmluv (docs/delivery-contracts.md 10): drzi `sb2_contract_state`, zapaja sa do denneho
-- kroku cez `ctx.contracts` (beforeFaction/afterFaction, watchFor), obsluhuje spravy sb2.universe.contract* a pise
-- udalosti `contract.*`. Ziadne engine API (vsetko injectovane).
-- Fail-closed: poskodeny / neznamy stav = zmluvy vypnute (P1 log), subor sa NEPREPISE; ekonomika bezi dalej.
-- Used by: sb2_universe_host (make_contracts), testy
-- Performance: raz za ekonomicky den + raz za spravu; zapis iba pri zmene (dirty)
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
local sb2_contract_config = sb2_load("sb2_contract_config")
local sb2_contract_state = sb2_load("sb2_contract_state")
local sb2_contract_board = sb2_load("sb2_contract_board")
local sb2_contract_claims = sb2_load("sb2_contract_claims")
local sb2_contract_view = sb2_load("sb2_contract_view")

local sb2_contract_host = {}
local Host = {}
Host.__index = Host

sb2_contract_host.ERR_UNAVAILABLE = "contract.error.disabled"
local MAX_WATCH = 4

local function _log(self, msg, level) self.env.log("[SB2_CONTRACTS] " .. msg, level or "info") end
local function _short(s) return sb2_util.truncateUtf8(tostring(s), 64) end

-- Public API (stable)
-- env = { inner = load/save(key), cfg = sb2_contract_config, tags, factions, supply_cfg,
--         base_price = fn(item) -> number|nil, clock = fn() -> s, day_seconds = number,
--         log = fn(msg, level), get_log = fn() -> sb2_event_log|nil, reputation = sb2_rep_host (volitelne) }
function sb2_contract_host.new(env)
  sb2_util.require(type(env) == "table" and type(env.inner) == "table" and type(env.inner.load) == "function"
    and type(env.inner.save) == "function", "contract host: env.inner needs load/save")
  for _, name in ipairs({ "base_price", "clock", "log" }) do
    sb2_util.require(type(env[name]) == "function", "contract host: env." .. name .. " must be a function")
  end
  for _, name in ipairs({ "cfg", "tags", "factions", "supply_cfg" }) do
    sb2_util.require(type(env[name]) == "table", "contract host: env." .. name .. " required")
  end
  sb2_util.require(type(env.day_seconds) == "number" and env.day_seconds > 0, "contract host: env.day_seconds required")
  sb2_contract_config.validate(env.cfg)
  return setmetatable({ env = env, cfg = env.cfg, state = nil, disabled = nil, dirty = false, sent = {},
    changed = false, board_env = nil }, Host)
end

local function _disable(self, why)
  if self.disabled == nil then _log(self, "P1 delivery contracts disabled this session: " .. why, "error") end
  self.disabled = why
  self.dirty = false
end

-- Public API (stable): true / false (vypnute, stav sa neprepise)
function Host:init()
  if not self.cfg.enabled then
    self.disabled = "disabled in config"
    _log(self, "disabled in sb2_contracts.config")
    return false
  end
  local ok, res = pcall(function()
    local raw = self.env.inner.load(sb2_contract_state.KEY)
    if raw == nil then return sb2_contract_state.new() end
    sb2_contract_state.validate(raw)
    return raw
  end)
  if not ok then
    _disable(self, "cannot load '" .. sb2_contract_state.KEY .. "', the stored state is left untouched: " .. tostring(res))
    return false
  end
  self.state = res
  _log(self, "running, " .. sb2_contract_state.openCount(self.state) .. " open contract(s)")
  return true
end

function Host:isEnabled() return self.state ~= nil and self.disabled == nil end

local function _boardEnv(self, universe)
  if self.board_env == nil or self.board_env.world_seed ~= universe.world_seed then
    local e = self.env
    self.board_env = { cfg = self.cfg, tags = e.tags, factions = e.factions, supply_cfg = e.supply_cfg,
      base_price = e.base_price, world_seed = universe.world_seed, log = function(m, level) _log(self, m, level) end }
  end
  return self.board_env
end

-- Internal: dennik (chyba vypne dennik, nikdy nezhodi ekonomiku)
local function _emit(self, draft, note_key)
  local L = self.env.get_log and self.env.get_log() or nil
  if L == nil or not L:isEnabled() then return nil end
  local ok, n = pcall(function()
    local num = L:append(draft)
    if note_key ~= nil and num ~= nil then L:note(note_key, num, draft.d) end
    return num
  end)
  if not ok then
    L:disable("contract emitter failed: " .. tostring(n))
    return nil
  end
  return n
end

local function _causeList(self, key, day)
  local L = self.env.get_log and self.env.get_log() or nil
  if L == nil or not L:isEnabled() or key == nil then return nil end
  local ok, n = pcall(L.cause, L, key, day)
  if ok and n ~= nil then return { n }, L:logUid() end
  return nil
end

local function _posted(self, c, cause_key, day)
  local causes, log_uid = _causeList(self, cause_key, day)
  if causes ~= nil then c.why.cause = { log_uid = log_uid, n = causes[1] } end
  c.log_n = _emit(self, { t = "contract.posted", d = day, s = c.severity, c = causes,
    p = { station = _short(c.station_id), item = _short(c.item), qty = c.quantity, reward = c.unit_reward,
      template = c.template } }, "ct:" .. c.id)
  _log(self, "posted " .. c.id .. " (" .. c.template .. ") at " .. c.station_id .. ": " .. c.item .. " x" .. c.quantity
    .. " for " .. c.unit_reward .. " px, until day " .. c.expires_day)
end

-- Internal: udalost naviazana na posted
local function _follow(self, c, t, day, p)
  local causes = _causeList(self, "ct:" .. c.id, day)
  p.station = _short(c.station_id)
  p.item = _short(c.item)
  _emit(self, { t = t, d = day, c = causes, p = p })
end

-- Internal: stanica potrebuje nove dorucenie (zmenil sa zoznam otvorenych zmluv)
local function _touch(universe, station_id)
  for i = 1, #universe.known_stations do
    local rec = universe.known_stations[i]
    if rec.station_id == station_id then rec.contract_rev = (rec.contract_rev or 0) + 1 end
  end
end

-- Public API (stable): ctx.contracts.beforeFaction -> external pre FIS | nil
function Host:beforeFaction(day, universe, fs)
  self.sent = {}
  if not self:isEnabled() or #self.state.pending_external == 0 then return nil end
  local reports = {}
  for i = 1, #self.state.pending_external do
    local p = self.state.pending_external[i]
    self.sent[p.id] = true
    reports[i] = { id = p.id, influence_deltas = { { station_id = p.station_id, faction = p.faction, delta = p.delta } } }
  end
  return { reports = reports }
end

-- Public API (stable): ctx.contracts.afterFaction; opts.last = posledny den okna (iba vtedy nove zmluvy)
function Host:afterFaction(day, universe, fs, applied, opts)
  if not self:isEnabled() then return nil end
  local ok, err = pcall(function()
    local keep = {}
    for i = 1, #self.state.pending_external do
      local p = self.state.pending_external[i]
      if not self.sent[p.id] then keep[#keep + 1] = p end
    end
    self.state.pending_external, self.sent = keep, {}
    sb2_contract_claims.expire(self.state, self.env.clock())
    local out = sb2_contract_board.day(self.state, _boardEnv(self, universe), universe, fs, day,
      { post = opts == nil or opts.last ~= false })
    for i = 1, #out.events do
      local e = out.events[i]
      local c = e.contract
      if e.type == "posted" then
        _posted(self, c, e.cause_key, day)
      elseif e.type == "expired" then
        _follow(self, c, "contract.expired", day, { delivered = c.price_effect.delivered_total, qty = c.quantity })
      else
        _follow(self, c, "contract.reduced", day, { count = e.count, remaining = c.remaining })
      end
    end
    for sid in pairs(out.touched) do _touch(universe, sid) end
    self.dirty, self.changed = true, true
  end)
  if not ok then _disable(self, "day step failed on day " .. day .. ": " .. tostring(err)) end
  return nil
end

-- Public API (stable)
-- contract_watch stanice pre dorucenie (najviac 4); nil = zmluvy vypnute (svet necha posledny zoznam).
function Host:watchFor(station_id)
  if not self:isEnabled() then return nil end
  local out = {}
  local ids = sb2_contract_state.ids(self.state)
  for i = 1, #ids do
    local c = self.state.contracts[ids[i]]
    if c.status == "open" and c.station_id == station_id and #out < MAX_WATCH then
      out[#out + 1] = { id = c.id, item = c.item, posted_day = c.posted_day, expires_day = c.expires_day, hide = c.hide == true }
    end
  end
  return out
end

local function _clock(self, universe)
  return { day_seconds = self.env.day_seconds, now = universe.clock_seconds or 0 }
end

-- Internal: reputacne efekty hraca u vydavatela (nil = reputacia nie je / neutralna zmluva)
local function _repEffects(self, uuid, faction)
  local rep = self.env.reputation
  if rep == nil or type(uuid) ~= "string" then return nil end
  return rep:effectsFor(uuid, faction)
end

-- Internal: doplni do zoznamu body frakcii pri 100 % podiele a (pre `uuid`) bonus / zakaz prevzatia
local function _decorate(self, list, uuid)
  local rep = self.env.reputation
  if rep == nil or not rep:isEnabled() then return end
  for i = 1, #list do
    local e = list[i]
    if e.status == "open" then
      local c = self.state.contracts[e.id]
      local row = rep.cfg.sources.contract.by_template[c.template]
      if row ~= nil and c.issuer ~= nil then
        e.rep_points = { issuer = row.issuer, blockader = row.blockader,
          faction = row.blockader and type(c.why.params) == "table" and c.why.params.faction or nil }
      end
      local eff = _repEffects(self, uuid, c.issuer)
      if eff ~= nil then
        if eff.bonus > 0 then e.rep_bonus = eff.bonus end
        if not eff.can_claim then e.rep_blocked = eff.tier end
      end
    end
  end
end

-- Public API (stable): sb2.universe.contracts { uuid? }
function Host:listReply(universe, day, args)
  if not self:isEnabled() then return { ok = false, error = sb2_contract_host.ERR_UNAVAILABLE } end
  if sb2_contract_claims.expire(self.state, self.env.clock()) > 0 then self.dirty = true end
  local list = sb2_contract_view.list(self.state, universe, day, _clock(self, universe))
  _decorate(self, list, type(args) == "table" and args.uuid or nil)
  return { ok = true, day = day, contracts = list }
end

-- Public API (stable): sb2.universe.contractClaim
function Host:claim(args)
  if not self:isEnabled() then return { ok = false, reason = "disabled" } end
  -- reputacia: vydavatel hracovi s prilis nizkou urovnou zmluvu neda (docs/faction-reputation.md 6.3)
  local c = type(args) == "table" and type(args.contract_id) == "string" and self.state.contracts[args.contract_id] or nil
  local eff = c and type(args.player) == "table" and _repEffects(self, args.player.uuid, c.issuer) or nil
  if eff ~= nil and not eff.can_claim then
    _log(self, "claim on " .. c.id .. " refused: standing " .. eff.tier .. " with " .. c.issuer)
    return { ok = false, reason = "standing" }
  end
  local r = sb2_contract_claims.claim(self.state, self.cfg, args, self.env.clock())
  if r.ok then
    self.dirty = true
    _log(self, "claim " .. _short(args.claim_id) .. " granted " .. r.granted .. " of " .. args.contract_id)
  else
    _log(self, "claim on " .. _short(type(args) == "table" and args.contract_id or "?") .. " refused: " .. r.reason)
  end
  return r
end

-- Public API (stable): sb2.universe.contractRelease
function Host:release(args)
  if not self:isEnabled() then return { ok = false, reason = "disabled" } end
  local r = sb2_contract_claims.release(self.state, args)
  if r.ok then self.dirty = true end
  return r
end

-- Public API (stable): sb2.universe.contractDeliver. Vrati reply a (volitelne) cenovy event { station_id, event }.
function Host:deliver(universe, args, day)
  if not self:isEnabled() then return { ok = false, error = sb2_contract_host.ERR_UNAVAILABLE } end
  local r, info = sb2_contract_claims.deliver(self.state, self.cfg, args, day, function(uuid, issuer)
    local eff = _repEffects(self, uuid, issuer)
    return eff and eff.bonus or 0
  end)
  if not r.ok then
    _log(self, "delivery refused: " .. tostring(r.reason), "warn")
    return r
  end
  if r.result == "duplicate" then
    _log(self, "delivery " .. _short(args.claim_id) .. " already accepted, not booked again")
    return r
  end
  self.dirty, self.changed = true, true
  local c = info.contract
  _log(self, "deliver " .. _short(args.claim_id) .. " accepted: " .. info.count .. " units, payout " .. info.payout .. " px")
  if c == nil then
    _log(self, "delivery for unknown contract " .. _short(args.contract_id) .. " paid anyway", "warn")
    return r
  end
  if self.state.daily.day ~= day then self.state.daily = { day = day, logged = {} } end
  local key = c.id .. "|" .. info.player
  if not self.state.daily.logged[key] then
    self.state.daily.logged[key] = true
    _follow(self, c, "contract.delivered", day, { count = info.count, player = info.player })
  end
  if info.completed then
    _follow(self, c, "contract.completed", day, { qty = c.quantity, players = sb2_util.count(c.contributions) })
    _touch(universe, c.station_id)
  end
  return r, { station_id = c.station_id, event = info.price_event }
end

-- Public API (stable)
-- Admin "testovacia zmluva" pre stanicu: sablona shortage_relief, kategoria s najnizsou dostupnostou.
-- Obchadza trigger, no_state a cooldown, drzi stropy. { ok, id } | { ok = false, reason }
function Host:postTest(universe, fs, station_id, day)
  if not self:isEnabled() then return { ok = false, reason = "disabled" } end
  local rec = nil
  for i = 1, #universe.known_stations do
    if universe.known_stations[i].station_id == station_id then rec = universe.known_stations[i] end
  end
  if rec == nil then return { ok = false, reason = "unknown_station" } end
  local tpl = self.cfg.templates.shortage_relief
  if tpl == nil or not tpl.enabled then return { ok = false, reason = "no_template" } end
  if sb2_contract_state.openCount(self.state) >= self.cfg.limits.max_open_total
      or sb2_contract_state.openCount(self.state, station_id) >= self.cfg.limits.max_open_per_station then
    return { ok = false, reason = "limit" }
  end
  local best, best_level = nil, nil
  for i = 1, #tpl.categories do
    local cat = tpl.categories[i]
    local level = (rec.category_snapshot and rec.category_snapshot[cat]) or 1
    if not sb2_contract_state.hasOpen(self.state, station_id, cat) and (best == nil or level < best_level) then
      best, best_level = cat, level
    end
  end
  if best == nil then return { ok = false, reason = "limit" } end
  local c = sb2_contract_board.post(self.state, _boardEnv(self, universe), fs, { template_id = "shortage_relief",
    rec = rec, category = best, day = day, why = { key = "contract.why.test", params = {} } })
  if c == nil then return { ok = false, reason = "no_item" } end
  _posted(self, c, nil, day)
  _touch(universe, station_id)
  self.dirty, self.changed = true, true
  return { ok = true, id = c.id }
end

-- Public API (stable): zrkadlove zaznamy k/<id> (prazdne ak vypnute)
function Host:mirrorEntries(universe, day)
  if not self:isEnabled() then return {} end
  return sb2_contract_view.mirrorEntries(self.state, universe, day)
end

-- Public API (stable): zapise stav ak sa zmenil; true = zapisane
function Host:save(day)
  if not self:isEnabled() or not self.dirty then return false end
  local ok, err = pcall(function()
    local t = sb2_contract_state.trim(self.state, day or 0, self.cfg)
    if t.size > self.cfg.limits.state_max_bytes then _log(self, "warning: state still " .. t.size .. " B over the limit", "warn") end
    sb2_contract_state.validate(self.state)
    self.env.inner.save(sb2_contract_state.KEY, self.state)
  end)
  if not ok then
    _log(self, "error: cannot save '" .. sb2_contract_state.KEY .. "': " .. tostring(err) .. " (kept in memory)", "error")
    return false
  end
  self.dirty = false
  return true
end

_G["sb2_contract_host"] = sb2_contract_host
return sb2_contract_host
