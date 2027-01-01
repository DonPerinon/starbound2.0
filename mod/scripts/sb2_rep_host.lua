-- mod/scripts/sb2_rep_host.lua
-- Serverovy stavovy obal reputacie (docs/faction-reputation.md 8): drzi `sb2_reputation_state`, obsluhuje spravy
-- sb2.universe.rep*, denny krok (ctx.reputation: fronta, zmluvy, amnestia, decay), urovne pre dorucenia stanic
-- (rep_tiers), zrkadlo `r/<uuid>` a dennik `rep.tier_changed`. Ziadne engine API (vsetko injectovane).
-- Fail-closed: poskodeny / neznamy stav = reputacia vypnuta, subor sa NEPREPISE; ekonomika bezi dalej.
-- Used by: sb2_universe_host (make_reputation), sb2_economy_day (ctx.reputation), sb2_contract_host
-- Performance: sprava = O(riadky x hraci <= 16); denny krok O(hraci x frakcie); zapis iba pri zmene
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
local sb2_rep_config = sb2_load("sb2_rep_config")
local sb2_rep_state = sb2_load("sb2_rep_state")
local sb2_rep_rules = sb2_load("sb2_rep_rules")
local sb2_rep_sources = sb2_load("sb2_rep_sources")
local sb2_faction_state = sb2_load("sb2_faction_state")
local sb2_contract_board = sb2_load("sb2_contract_board")
local sb2_contract_state = sb2_load("sb2_contract_state")

local sb2_rep_host = {}
local Host = {}
Host.__index = Host

sb2_rep_host.ERR_UNAVAILABLE = "rep.error.disabled"
local PROTOCOL = 1
local MAX_TIER_ROWS = 16
local MIRROR_HISTORY = 5

local function _log(self, msg, level) self.env.log("[SB2_REP] " .. msg, level or "info") end

-- Public API (stable)
-- env = { inner = load/save(key), cfg = sb2_rep_config, factions = sb2_factions.config, tags = economy tags,
--         log(msg, level), get_log() -> sb2_event_log|nil, contracts() -> sb2_contract_host|nil }
function sb2_rep_host.new(env)
  sb2_util.require(type(env) == "table" and type(env.inner) == "table" and type(env.inner.load) == "function"
    and type(env.inner.save) == "function", "reputation host: env.inner needs load/save")
  sb2_util.require(type(env.log) == "function", "reputation host: env.log must be a function")
  sb2_util.require(type(env.factions) == "table" and type(env.factions.factions) == "table", "reputation host: env.factions required")
  sb2_util.require(type(env.tags) == "table" and type(env.tags.item_overrides) == "table", "reputation host: env.tags required")
  sb2_rep_config.validate(env.cfg)
  local self = setmetatable({ env = env, cfg = env.cfg, state = nil, disabled = nil, dirty = false, changed = false,
    fs = nil, day = 0 }, Host)
  self.rules = { cfg = env.cfg, log = function(m, level) _log(self, m, level) end,
    active = function(f)
      if env.factions.factions[f] == nil then return false end
      return self.fs == nil or sb2_faction_state.isActive(self.fs, f, env.factions)
    end,
    home = function(race) return sb2_faction_state.factionForRace(race, env.factions) end }
  return self
end

local function _disable(self, why)
  if self.disabled == nil then _log(self, "P1 reputation disabled this session: " .. why, "error") end
  self.disabled = why
  self.dirty = false
end

-- Public API (stable): true / false (vypnute, stav sa neprepise)
function Host:init()
  if not self.cfg.enabled then
    self.disabled = "disabled in config"
    _log(self, "disabled in sb2_reputation.config")
    return false
  end
  local ok, res = pcall(function()
    local raw = self.env.inner.load(sb2_rep_state.KEY)
    if raw == nil then return sb2_rep_state.new() end
    sb2_rep_state.validate(raw)
    return raw
  end)
  if not ok then
    _disable(self, "cannot load '" .. sb2_rep_state.KEY .. "', the stored state is left untouched: " .. tostring(res))
    return false
  end
  self.state = res
  _log(self, "running, " .. sb2_util.count(self.state.players) .. " player(s)")
  return true
end

function Host:isEnabled() return self.state ~= nil and self.disabled == nil end

-- Internal: vlastnik sfery stanice
local function _owner(self, fs, station_id)
  return sb2_faction_state.sphereOwner(fs, station_id, self.env.factions)
end

-- Internal: dennik + oznacenie stanic (nove dorucenie s rep_tiers): vlastnik zmenil uroven niekomu, alebo
-- stanica zmenila vlastnika (rec.rep_owner = vlastnik pri poslednej kontrole)
local function _finish(self, out, universe, fs, day)
  for i = 1, #out.tiers do
    local t = out.tiers[i]
    _log(self, t.name .. " is now " .. t.to .. " with " .. t.faction .. " (" .. t.value .. ", was " .. t.from .. ", " .. t.src .. ")")
    local rec = self.state.players[t.uuid]
    local e = rec and rec.r[t.faction]
    local L = self.env.get_log and self.env.get_log() or nil
    if e ~= nil and e.logged ~= day and L ~= nil and L:isEnabled() then
      e.logged = day
      local draft = { t = "rep.tier_changed", d = day, s = (t.to == "nemesis" or t.to == "ally") and 3 or nil,
        c = t.n and { t.n } or nil, p = { actor = sb2_util.truncateUtf8(t.name, 48), bloc = t.faction, level = t.to,
          now = t.value, prev = t.from, reason = t.src } }
      local ok, err = pcall(L.append, L, draft)
      if not ok then L:disable("reputation emitter failed: " .. tostring(err)) end
    end
  end
  if universe ~= nil and fs ~= nil then
    for i = 1, #universe.known_stations do
      local st = universe.known_stations[i]
      local owner = _owner(self, fs, st.station_id)
      if owner ~= st.rep_owner or (owner ~= nil and out.dirty[owner]) then st.rep_rev = (st.rep_rev or 0) + 1 end
      st.rep_owner = owner
    end
  end
  self.dirty, self.changed = true, true
end

-- Internal: chyba v kroku = vypnutie (stav v pamati je mozno polovicny, nezapise sa)
local function _guard(self, what, fn)
  if not self:isEnabled() then return { ok = false, reason = "disabled", error = sb2_rep_host.ERR_UNAVAILABLE } end
  local ok, res = pcall(fn)
  if not ok then
    _disable(self, what .. " failed: " .. tostring(res))
    return { ok = false, reason = "disabled", error = sb2_rep_host.ERR_UNAVAILABLE }
  end
  return res
end

-- Public API (stable): sb2.universe.repHello { v, uuid, name, race }
function Host:hello(universe, fs, day, args)
  return _guard(self, "hello", function()
    if type(args) ~= "table" or args.v ~= PROTOCOL or not sb2_rep_rules.validUuid(args.uuid) then
      return { ok = false, reason = "bad_request" }
    end
    self.fs = fs
    local out = sb2_rep_rules.newOut()
    if not sb2_rep_rules.seenPlayer(self.state, args.uuid, args.name, args.race, day, self.rules, out) then
      return { ok = false, reason = "player_limit" }
    end
    _finish(self, out, universe, fs, day)
    return { ok = true }
  end)
end

-- Public API (stable): sb2.universe.repTrade { v, report_id, station_id, kind, player, lines, rep_lines }
function Host:trade(universe, fs, day, args)
  return _guard(self, "trade", function()
    if type(args) ~= "table" or args.v ~= PROTOCOL or type(args.station_id) ~= "string" then
      return { ok = false, reason = "bad_request" }
    end
    local rec = nil
    for i = 1, #universe.known_stations do
      if universe.known_stations[i].station_id == args.station_id then rec = universe.known_stations[i] end
    end
    if rec == nil then return { ok = true, result = "skipped", reason = "unknown_station" } end
    self.fs = fs
    local owner = _owner(self, fs, args.station_id)
    local blockade = owner and sb2_contract_board.blockadeOf(fs, rec, day, self.env.factions) or nil
    local enemy = owner and fs.factions[owner] and fs.factions[owner].at_war_with or nil
    local categories = self.cfg.strategic.categories
    local ctx = { owner = owner, enemy = enemy, blockader = blockade and blockade.faction or nil,
      station = sb2_util.truncateUtf8(tostring(rec.display_name or args.station_id), 24),
      strategic_item = function(item)
        local row = self.env.tags.item_overrides[item]
        for i = 1, #categories do
          if row ~= nil and row.category == categories[i] then return true end
        end
        return false
      end }
    local out = sb2_rep_rules.newOut()
    local result, reason = sb2_rep_sources.trade(self.state, args, day, self.rules, ctx, out)
    if reason == "bad_request" then
      _log(self, "trade report refused: bad request", "warn")
      return { ok = false, reason = reason }
    end
    if reason == "no_uuid" and not self.rules.warned_no_uuid then
      self.rules.warned_no_uuid = true
      _log(self, "trade without a player uuid is not recorded", "warn")
    end
    _finish(self, out, universe, fs, day)
    return { ok = true, result = result, reason = reason }
  end)
end

-- Public API (stable): frakcna zakazka vyriesena hracom (report_id, uuid, ponuka z bounty stavu)
function Host:queueBounty(report_id, uuid, offer, day)
  return _guard(self, "bounty queue", function()
    sb2_rep_sources.queueBounty(self.state, report_id, uuid, offer, day, self.cfg)
    self.dirty = true
    return { ok = true }
  end)
end

-- Public API (stable): zmena z ineho systemu (pasovanie, docs/smuggling.md 10.2); denny strop zdroja z configu.
-- change = { uuid, name, faction, src, delta, st? }. Vrati skutocne pripisanu hodnotu.
function Host:external(universe, fs, day, change)
  if not self:isEnabled() then return 0 end
  local src = self.cfg.sources[change.src]
  sb2_util.require(type(src) == "table", "reputation: unknown source " .. tostring(change.src))
  self.fs = fs
  local out = sb2_rep_rules.newOut()
  local applied = sb2_rep_rules.apply(self.state, { uuid = change.uuid, name = change.name, faction = change.faction,
    src = change.src, delta = change.delta, cap = src.daily_cap, ceiling = src.ceiling, st = change.st, id = change.id,
    no_party = change.no_party }, day, self.rules, out)
  _finish(self, out, universe, fs, day)
  return applied
end

-- Public API (stable): admin +-N (test); args = { v, uuid, name, faction, delta }
function Host:admin(universe, fs, day, args)
  return _guard(self, "admin change", function()
    if type(args) ~= "table" or args.v ~= PROTOCOL or not sb2_rep_rules.validUuid(args.uuid)
        or type(args.faction) ~= "string" or type(args.delta) ~= "number" or args.delta ~= math.floor(args.delta)
        or math.abs(args.delta) > 2000 then
      return { ok = false, reason = "bad_request" }
    end
    self.fs = fs
    local out = sb2_rep_rules.newOut()
    local applied = sb2_rep_rules.apply(self.state, { uuid = args.uuid, name = args.name, faction = args.faction,
      src = "admin", delta = args.delta, raw = true }, day, self.rules, out)
    _finish(self, out, universe, fs, day)
    local p = self.state.players[args.uuid]
    local e = p and p.r[args.faction]
    _log(self, "admin change " .. args.delta .. " with " .. args.faction .. " -> " .. tostring(e and e.v))
    return { ok = true, applied = applied, value = e and e.v or nil }
  end)
end

-- Public API (stable): ctx.reputation.afterFaction (sb2_economy_day, za zmluvami a bounty)
function Host:afterFaction(day, universe, fs, applied, actions)
  if not self:isEnabled() then return nil end
  _guard(self, "day step on day " .. day, function()
    self.fs, self.day = fs, day
    local out = sb2_rep_rules.newOut()
    local queue = self.state.queue
    self.state.queue = {}
    for i = 1, #queue do sb2_rep_rules.apply(self.state, queue[i], day, self.rules, out) end
    local contracts = self.env.contracts and self.env.contracts() or nil
    if contracts ~= nil and contracts:isEnabled() then
      local cs = contracts.state
      if sb2_rep_sources.contracts(self.state, cs, sb2_contract_state.ids(cs), day, self.rules, out) then
        contracts.dirty = true
      end
    end
    for _, fid in ipairs(sb2_util.sortedKeys(actions or {})) do
      local a = actions[fid]
      if a.type == "PEACE" and type(a.target) == "string" then
        sb2_rep_rules.amnesty(self.state, fid, a.target, day, self.rules, out)
      end
    end
    sb2_rep_rules.decay(self.state, day, self.rules, out)
    for key, last in pairs(self.state.helped) do
      if day - last > self.cfg.sources.amnesty.helped_window_days then self.state.helped[key] = nil end
    end
    _finish(self, out, universe, fs, day)
    return true
  end)
  return nil
end

-- Internal: ulozena uroven; po zmene configu (neznamy / posunuty tier) sa prepocita z hodnoty
local function _current(self, e) return sb2_rep_config.tierFor(self.cfg, e.v, e.t) end

-- Internal: uroven hraca u frakcie (bez zaznamu = neutralny start)
local function _tier(self, uuid, faction)
  local p = sb2_rep_rules.validUuid(uuid) and self.state.players[uuid] or nil
  local e = p and p.r[faction]
  return e and _current(self, e) or sb2_rep_config.tierFor(self.cfg, self.cfg.scale.start)
end

-- Public API (stable)
-- Rozhodnutie pre zmluvy (6.3): nil = reputacia vypnuta / bez vydavatela (nic sa nemeni); inak efekty urovne
-- { price, refuse_all, refuse_strategic, bonus, can_claim, tier }.
function Host:effectsFor(uuid, faction)
  if not self:isEnabled() or faction == nil then return nil end
  local tier = _tier(self, uuid, faction)
  local e = sb2_rep_config.effects(self.cfg, tier)
  e.tier = tier
  return e
end

-- Public API (stable)
-- Hodnota hraca u frakcie (bez zaznamu = start skaly); nil = reputacia vypnuta. docs/station-assault.md 4.2, 6.1.
function Host:standing(uuid, faction)
  if not self:isEnabled() or faction == nil then return nil end
  local p = sb2_rep_rules.validUuid(uuid) and self.state.players[uuid] or nil
  local e = p and p.r[faction]
  return e and e.v or self.cfg.scale.start
end

-- Public API (stable)
-- Priemer hodnot skupiny u frakcie (bez zaznamu = start); nil = reputacia vypnuta alebo bez clenov (P11).
function Host:groupStanding(uuids, faction)
  if not self:isEnabled() or type(uuids) ~= "table" or #uuids == 0 or faction == nil then return nil end
  local sum = 0
  for _, uuid in ipairs(uuids) do sum = sum + self:standing(uuid, faction) end
  return sum / #uuids
end

-- Public API (stable)
-- Stoji firma (zoznam clenov) u frakcie aspon na neutralnej urovni? Priemer hodnot clenov (bez zaznamu = start),
-- docs/player-power.md 8.3 (C4 aliancia). nil = reputacia vypnuta alebo bez clenov.
function Host:groupAtLeastNeutral(uuids, faction)
  if not self:isEnabled() or type(uuids) ~= "table" or #uuids == 0 or faction == nil then return nil end
  local sum = 0
  for _, uuid in ipairs(uuids) do
    local p = sb2_rep_rules.validUuid(uuid) and self.state.players[uuid] or nil
    local e = p and p.r[faction]
    sum = sum + (e and e.v or self.cfg.scale.start)
  end
  local tier = sb2_rep_config.tierFor(self.cfg, sum / #uuids)
  local neutral = sb2_rep_config.tierFor(self.cfg, self.cfg.scale.start)
  return sb2_rep_config.tierIndex(self.cfg, tier) >= sb2_rep_config.tierIndex(self.cfg, neutral)
end

-- Public API (stable)
-- rep_tiers pre dorucenie stanice: { owner = f, by_uuid = { [uuid] = uroven != neutral } } (max 16);
-- {} = stanica bez vlastnika; nil = reputacia vypnuta (svet tiers zmaze).
function Host:tiersFor(station_id, fs)
  if not self:isEnabled() then return nil end
  local owner = _owner(self, fs, station_id)
  if owner == nil then return {} end
  local neutral = sb2_rep_config.tierFor(self.cfg, self.cfg.scale.start)
  local by_uuid, n = {}, 0
  for _, uuid in ipairs(sb2_util.sortedKeys(self.state.players)) do
    local e = self.state.players[uuid].r[owner]
    local tier = e and _current(self, e) or neutral
    if tier ~= neutral and n < MAX_TIER_ROWS then by_uuid[uuid] = tier; n = n + 1 end
  end
  if n == 0 then return { owner = owner } end
  return { owner = owner, by_uuid = by_uuid }
end

-- Public API (stable): zrkadlove zaznamy `r/<uuid>` { n, v, t (bez neutralnych), h (posledne zmeny) }
function Host:mirrorEntries()
  local out = {}
  if not self:isEnabled() then return out end
  local neutral = sb2_rep_config.tierFor(self.cfg, self.cfg.scale.start)
  for uuid, p in pairs(self.state.players) do
    local v, t, h = {}, {}, {}
    for f, e in pairs(p.r) do
      v[f] = e.v
      local tier = _current(self, e)
      if tier ~= neutral then t[f] = tier end
    end
    for i = math.max(1, #p.h - MIRROR_HISTORY + 1), #p.h do h[#h + 1] = sb2_util.deepCopy(p.h[i]) end
    out["r/" .. uuid] = { n = p.name, v = v, t = t, h = h }
  end
  return out
end

-- Public API (stable): sb2.universe.reputation { uuid? } -> rovnaky tvar ako zrkadlo
function Host:view(day)
  if not self:isEnabled() then return { ok = false, error = sb2_rep_host.ERR_UNAVAILABLE } end
  return { ok = true, day = day, entries = self:mirrorEntries() }
end

-- Public API (stable): zapise stav ak sa zmenil; true = zapisane
function Host:save(day)
  if not self:isEnabled() or not self.dirty then return false end
  local ok, err = pcall(function()
    local t = sb2_rep_state.trim(self.state, day or 0, self.cfg)
    if t.trimmed > 0 then _log(self, "warning: state trimmed (" .. t.trimmed .. " entries), size " .. t.size .. " B", "warn") end
    sb2_rep_state.validate(self.state)
    self.env.inner.save(sb2_rep_state.KEY, self.state)
  end)
  if not ok then
    _log(self, "error: cannot save '" .. sb2_rep_state.KEY .. "': " .. tostring(err) .. " (kept in memory)", "error")
    return false
  end
  self.dirty = false
  return true
end

_G["sb2_rep_host"] = sb2_rep_host
return sb2_rep_host
