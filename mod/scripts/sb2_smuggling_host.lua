-- mod/scripts/sb2_smuggling_host.lua
-- Serverova strana pasovania, faza A "Colnica" (docs/smuggling.md 4, 8, 13): prichod (manifest -> hod),
-- volby pri najdeni (zaplatit / uplatit / odmietnut / utek), zakaz obchodu, notorieta, nasledky do reputacie
-- a dennika, zrkadlo `sm/<uuid>`. Vsetko engine cez env (testovatelne). Co-op je trust-based: host overuje
-- tvar, pravidla a stav, nie pravdivost inventara.
-- Fail-closed: poskodeny / neznamy stav = pasovanie vypnute a subor sa NEPREPISE; ekonomika bezi dalej.
-- Notorieta vyhasina lenivo pri citani, preto pasovanie nema denny krok.
-- Used by: sb2_universe_host (make_smuggling)
-- Performance: sprava = O(riadky manifestu <= 64); ziadny update tick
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
local sb2_contraband = sb2_load("sb2_contraband")
local sb2_customs_rules = sb2_load("sb2_customs_rules")
local sb2_faction_state = sb2_load("sb2_faction_state")
local sb2_contract_board = sb2_load("sb2_contract_board")
local sb2_content_items = sb2_load("sb2_content_items")
local sb2_station = sb2_load("sb2_station")

local sb2_smuggling_host = {}
local Host = {}
Host.__index = Host

sb2_smuggling_host.KEY = "sb2_smuggling_state"
sb2_smuggling_host.SCHEMA_VERSION = 1
sb2_smuggling_host.ERR_UNAVAILABLE = "smug.error.disabled"
local PROTOCOL = 1
local MAX_STATION_ROWS = 12

local function _log(self, msg, level) self.env.log("[SB2_SMUGGLING] " .. msg, level or "info") end
local function _uuid(v) return type(v) == "string" and v ~= "" and v ~= "?" and #v <= 64 end
local function _short(s, n) return sb2_util.truncateUtf8(tostring(s or "?"), n or 48) end
local function _count(v) return type(v) == "number" and v == v and v == math.floor(v) and v >= 1 and v <= 1000000 end
local function _px(v) return type(v) == "number" and v == v and v >= 0 and v <= 1e9 end

-- Public API (stable)
-- env = { inner = { load, save }, ccfg, scfg (validovane configy), factions = sb2_factions.config,
--         log(msg, level), get_log() -> sb2_event_log|nil, reputation() -> sb2_rep_host|nil, clock() -> sekundy }
function sb2_smuggling_host.new(env)
  sb2_util.require(type(env) == "table" and type(env.inner) == "table" and type(env.inner.load) == "function"
    and type(env.inner.save) == "function", "smuggling host: env.inner needs load/save")
  sb2_util.require(type(env.log) == "function" and type(env.clock) == "function", "smuggling host: env.log and env.clock required")
  sb2_util.require(type(env.factions) == "table" and type(env.factions.factions) == "table", "smuggling host: env.factions required")
  sb2_contraband.validate(env.ccfg)
  sb2_contraband.validateSmuggling(env.scfg)
  return setmetatable({ env = env, state = nil, disabled = nil, dirty = false, changed = false }, Host)
end

local function _validState(s)
  sb2_util.require(type(s) == "table" and s.schema_version == sb2_smuggling_host.SCHEMA_VERSION,
    "smuggling state: unknown schema_version")
  sb2_util.require(type(s.players) == "table" and type(s.applied) == "table", "smuggling state: players/applied missing")
  for uuid, p in pairs(s.players) do
    sb2_util.require(type(p) == "table" and type(p.n) == "number" and type(p.d) == "number" and type(p.seq) == "number"
      and type(p.ban) == "table", "smuggling state: broken player " .. tostring(uuid))
  end
end

local function _disable(self, why)
  if self.disabled == nil then _log(self, "P1 smuggling disabled this session: " .. why, "error") end
  self.disabled, self.dirty = why, false
end

-- Public API (stable): true / false (vypnute, stav sa neprepise)
function Host:init()
  if not self.env.scfg.enabled then
    self.disabled = "disabled in config"
    _log(self, "disabled in sb2_smuggling.config")
    return false
  end
  local ok, res = pcall(function()
    local raw = self.env.inner.load(sb2_smuggling_host.KEY)
    if raw == nil then return { schema_version = sb2_smuggling_host.SCHEMA_VERSION, players = {}, applied = {} } end
    _validState(raw)
    return raw
  end)
  if not ok then
    _disable(self, "cannot load '" .. sb2_smuggling_host.KEY .. "', the stored state is left untouched: " .. tostring(res))
    return false
  end
  self.state = res
  _log(self, "running, " .. sb2_util.count(self.state.players) .. " player(s)")
  return true
end

function Host:isEnabled() return self.state ~= nil and self.disabled == nil end

-- Public API (stable): zapise stav ak sa zmenil; true = zapisane
function Host:save()
  if not self:isEnabled() or not self.dirty then return false end
  local ok, err = pcall(function()
    _validState(self.state)
    self.env.inner.save(sb2_smuggling_host.KEY, self.state)
  end)
  if not ok then
    _log(self, "error: cannot save '" .. sb2_smuggling_host.KEY .. "': " .. tostring(err) .. " (kept in memory)", "error")
    return false
  end
  self.dirty = false
  return true
end

local function _dirty(self) self.dirty, self.changed = true, true end

-- Internal: zaznam hraca; `create` = zalozit (strop max_players)
local function _player(self, uuid, name, day, create)
  local p = self.state.players[uuid]
  if p == nil and create then
    if sb2_util.count(self.state.players) >= self.env.scfg.limits.max_players then return nil end
    p = { n = 0, d = day, seq = 0, ban = {}, by = {} }
    self.state.players[uuid] = p
    _dirty(self)
  end
  if p ~= nil and type(name) == "string" and name ~= "" then p.name = _short(name) end
  return p
end

local function _level(self, p, day)
  if p == nil then return 1, 0 end
  local n = sb2_customs_rules.effective(self.env.scfg, p, day)
  return sb2_customs_rules.level(self.env.scfg, n, p.l), n
end

local function _repTier(self, uuid, faction)
  local rep = self.env.reputation and self.env.reputation() or nil
  local e = rep and faction and rep:effectsFor(uuid, faction) or nil
  return e and e.tier or "neutral"
end

local function _station(universe, station_id)
  for i = 1, #universe.known_stations do
    if universe.known_stations[i].station_id == station_id then return universe.known_stations[i] end
  end
  return nil
end

local function _stationName(rec) return _short(rec.display_name or rec.station_id, 32) end

-- Internal: colny kontext stanice pre hraca (nil = stanica bez colnice)
local function _context(self, fs, day, rec, uuid, p, docs)
  local owner = sb2_faction_state.sphereOwner(fs, rec.station_id, self.env.factions)
  if not sb2_contraband.hasCustoms(self.env.ccfg, owner) then return nil end
  local war = fs.factions[owner] and fs.factions[owner].at_war_with or nil
  local tier = _repTier(self, uuid, owner)
  local level = _level(self, p, day)
  local f = self.env.ccfg.factions[owner]
  -- doklady obsahu (docs/content-v05.md 5.9): licencia vlastnika stanice, priepustka blokujucej frakcie
  local blockade = sb2_contract_board.blockadeOf(fs, rec, day, self.env.factions)
  local licenses = type(docs) == "table" and docs.licenses or nil
  local chance, lines = sb2_customs_rules.inspectRisk(self.env.scfg, { faction = owner,
    license = sb2_content_items.find(licenses, owner, uuid, day) ~= nil,
    base = f and f.customs and f.customs.base or nil, tier = tier, war = war,
    blockaded = blockade ~= nil,
    notoriety = level, forced = self.state.force == true })
  local permit = blockade ~= nil and type(docs) == "table"
    and sb2_content_items.find(docs.permits, blockade.faction, uuid, day) ~= nil and blockade.faction or nil
  return { faction = owner, war = war, tier = tier, level = level, p = chance, lines = lines, permit = permit,
    rules = sb2_contraband.listFor(self.env.ccfg, owner, { war = war, tier = tier }) }
end

-- Internal: zmena reputacie cez rep host (bez nej nic)
local function _rep(self, universe, fs, day, uuid, p, faction, src, delta, station)
  local rep = self.env.reputation and self.env.reputation() or nil
  if rep == nil or faction == nil or delta == 0 then return end
  rep:external(universe, fs, day, { uuid = uuid, name = p.name, faction = faction, src = src, delta = delta, st = station })
end

local function _points(self, src)
  local rep = self.env.reputation and self.env.reputation() or nil
  local row = rep and rep.cfg.sources[src] or nil
  return row and row.points or 0
end

local function _notoriety(self, p, day, gain, faction)
  sb2_customs_rules.addNotoriety(self.env.scfg, p, day, self.env.scfg.notoriety.gains[gain], faction)
  _dirty(self)
end

local function _event(self, day, type_name, params)
  local L = self.env.get_log and self.env.get_log() or nil
  if L == nil or not L:isEnabled() then return end
  local ok, err = pcall(L.append, L, { t = type_name, d = day, p = params })
  if not ok then L:disable("customs emitter failed: " .. tostring(err)) end
end

-- Internal: dennik najviac raz za (hrac, stanica, typ, den)
local function _eventOnce(self, p, day, type_name, params)
  if p.logged == nil or p.logged.day ~= day then p.logged = { day = day, k = {} } end
  local key = type_name .. "|" .. tostring(params.station)
  if p.logged.k[key] then return end
  p.logged.k[key] = true
  _event(self, day, type_name, params)
end

local function _ban(self, p, station_id, day)
  local until_day = day + self.env.scfg.customs.ban_days
  p.ban[station_id] = until_day
  _dirty(self)
  return until_day
end

-- Internal: utek z otvorenej kontroly (4.5): bez konfiskacie, zakaz obchodu
local function _flee(self, universe, fs, day, uuid, p)
  local pend = p.pending
  p.pending = nil
  _rep(self, universe, fs, day, uuid, p, pend.faction, "customs_flee", _points(self, "customs_flee"), pend.station_name)
  _notoriety(self, p, day, "flee", pend.faction)
  local until_day = _ban(self, p, pend.station_id, day)
  _log(self, _short(p.name) .. " left " .. pend.station_name .. " with an open inspection (flight)")
  return { faction = pend.faction, station_id = pend.station_id, station = pend.station_name, ban_until = until_day }
end

local function _pendingReply(pend)
  return { arrival_id = pend.arrival_id, station_id = pend.station_id, station = pend.station_name, faction = pend.faction,
    rows = sb2_util.deepCopy(pend.rows), p = pend.p, lines = sb2_util.deepCopy(pend.lines), value = pend.value,
    fine_px = pend.fine_px, bribe_px = pend.bribe_px, bribe_p = pend.bribe_p,
    bribe_lines = pend.bribe_lines and sb2_util.deepCopy(pend.bribe_lines) or nil,
    rep = sb2_util.deepCopy(pend.rep_preview) }
end

-- Internal: overene riadky manifestu (iba kontraband podla pravidiel stanice)
local function _rows(self, rules, manifest)
  local rows = {}
  for i = 1, math.min(#manifest, self.env.scfg.limits.max_manifest_rows) do
    local m = manifest[i]
    if type(m) == "table" and (m.k == "item" or m.k == "cur") and type(m.name) == "string" and m.name ~= ""
        and #m.name <= 64 and _count(m.count) then
      local rule = sb2_contraband.match(rules, m)
      if rule ~= nil then
        local unit = m.k == "cur" and self.env.ccfg.currency_prices[m.name] or (_px(m.unit) and math.floor(m.unit) or 0)
        rows[#rows + 1] = { k = m.k, name = m.name, count = m.count, unit = unit or 0, rule = rule.id,
          reason = rule.reason, enemy = rule.enemy, regime = rule.regime or nil }
      end
    end
  end
  return rows
end

local function _guard(self, what, fn)
  if not self:isEnabled() then return { ok = false, reason = "disabled", error = sb2_smuggling_host.ERR_UNAVAILABLE } end
  local ok, res = pcall(fn)
  if not ok then
    _disable(self, what .. " failed: " .. tostring(res))
    return { ok = false, reason = "disabled", error = sb2_smuggling_host.ERR_UNAVAILABLE }
  end
  return res
end

local function _valid(args) return type(args) == "table" and args.v == PROTOCOL and _uuid(args.uuid) end

-- Public API (stable)
-- sb2.universe.customsArrival { v, uuid, name, arrival_id, station_id, manifest = { { k, name, count, unit, tags, cat } } }
-- seen = arrival_id okna, ktore hrac videl (iba potom sa odchod z neho rata ako utek)
-- -> { ok, result = none|clean|found|decided|permit, station, faction, p, lines, inspection?, outcome?, ban_until?, fled?,
--      permit? + day? (result permit: frakcia priepisu a den servera) }
function Host:arrival(universe, fs, day, args)
  return _guard(self, "arrival", function()
    if not _valid(args) or type(args.arrival_id) ~= "string" or args.arrival_id == "" or #args.arrival_id > 96
        or type(args.station_id) ~= "string" or type(args.manifest) ~= "table" then
      return { ok = false, reason = "bad_request" }
    end
    local rec = _station(universe, args.station_id)
    if rec == nil then return { ok = true, result = "none" } end
    local p = _player(self, args.uuid, args.name, day, true)
    if p == nil then return { ok = true, result = "none", reason = "player_limit" } end
    local reply = { ok = true, result = "none", station = _stationName(rec) }
    local pend = p.pending
    reply.ban_until = p.ban[args.station_id] and p.ban[args.station_id] > day and p.ban[args.station_id] or nil
    if pend ~= nil then
      if pend.station_id == args.station_id then reply.faction = pend.faction end
      local expired = self.env.clock() - pend.at > self.env.scfg.customs.pending_ttl_seconds
      if pend.station_id == args.station_id and pend.status == "decided" then
        reply.result, reply.outcome, reply.inspection = "decided", sb2_util.deepCopy(pend.outcome), _pendingReply(pend)
        return reply
      elseif pend.station_id == args.station_id and not expired then
        reply.result, reply.inspection = "found", _pendingReply(pend)
        return reply
      elseif pend.status ~= "decided" and args.seen == pend.arrival_id then
        reply.fled = _flee(self, universe, fs, day, args.uuid, p)
      else
        -- rozhodnute (nasledky su zapisane), alebo klient okno nikdy nevidel (stratena odpoved): bez trestu
        _log(self, "pending inspection of " .. _short(p.name) .. " at " .. pend.station_name .. " dropped")
        p.pending = nil
        _dirty(self)
      end
    end
    for sid, until_day in pairs(p.ban) do
      if until_day <= day then p.ban[sid] = nil; _dirty(self) end
    end
    reply.ban_until = p.ban[args.station_id]
    local ctx = _context(self, fs, day, rec, args.uuid, p, args.documents)
    if ctx == nil then return reply end
    p.seq = p.seq + 1
    _dirty(self)
    reply.faction, reply.p, reply.lines = ctx.faction, ctx.p, ctx.lines
    local roll = sb2_customs_rules.roll(p.seq, universe.universe_id, "customs", args.uuid, args.station_id)
    if roll >= ctx.p then return reply end
    local rows = _rows(self, ctx.rules, args.manifest)
    if #rows == 0 then
      reply.result = "clean"
      return reply
    end
    if ctx.permit ~= nil then
      reply.result, reply.permit, reply.day = "permit", ctx.permit, day  -- klient podla dna vyberie platny priepis
      _log(self, _short(p.name) .. " passed the blockade with a transit permit of " .. ctx.permit)
      return reply
    end
    local value = sb2_customs_rules.value(rows)
    local bribe_p, bribe_lines = sb2_customs_rules.bribeChance(self.env.scfg,
      { tier = ctx.tier, notoriety = ctx.level, value = value })
    p.pending = { arrival_id = args.arrival_id, station_id = args.station_id, station_name = _stationName(rec),
      faction = ctx.faction, rows = rows, p = ctx.p, lines = ctx.lines, value = value,
      fine_px = sb2_customs_rules.fine(self.env.scfg, rows),
      bribe_px = bribe_p and sb2_customs_rules.bribeCost(self.env.scfg, value) or nil,
      bribe_p = bribe_p, bribe_lines = bribe_lines, at = self.env.clock(), status = "open",
      rep_preview = { fine = _points(self, "customs_fine"), bribe_fail = _points(self, "customs_bribe_fail"),
        resist = _points(self, "customs_resist"), flee = _points(self, "customs_flee") } }
    reply.result, reply.inspection = "found", _pendingReply(p.pending)
    _log(self, "inspection at " .. p.pending.station_name .. " (" .. ctx.faction .. "): " .. #rows .. " contraband row(s), value " .. value)
    return reply
  end)
end

-- Public API (stable)
-- sb2.universe.customsResolve { v, uuid, arrival_id, choice = pay|bribe|resist|flee, money }
-- -> { ok, outcome = { choice, success, confiscate, pay_px, fine_px, ban_until?, officers? } } | { ok=false, reason }
-- Opakovana ziadost po rozhodnuti vrati ten isty vysledok.
function Host:resolve(universe, fs, day, args)
  return _guard(self, "resolve", function()
    if not _valid(args) or type(args.arrival_id) ~= "string" then return { ok = false, reason = "bad_request" } end
    local p = self.state.players[args.uuid]
    local pend = p and p.pending or nil
    if pend == nil or pend.arrival_id ~= args.arrival_id then return { ok = false, reason = "no_inspection" } end
    if pend.status == "decided" then return { ok = true, outcome = sb2_util.deepCopy(pend.outcome) } end
    local cfg, choice = self.env.scfg, args.choice
    local out = { choice = choice, success = false, confiscate = false, pay_px = 0, fine_px = 0 }
    local faction, station = pend.faction, pend.station_name
    if choice == "flee" then
      local fled = _flee(self, universe, fs, day, args.uuid, p)
      out.ban_until = fled.ban_until
      return { ok = true, outcome = out }
    elseif choice == "pay" then
      out.success, out.confiscate, out.fine_px = true, true, pend.fine_px
      _rep(self, universe, fs, day, args.uuid, p, faction, "customs_fine", _points(self, "customs_fine"), station)
      _notoriety(self, p, day, "seized", faction)
      _eventOnce(self, p, day, "customs.seized", { player = _short(p.name), faction = faction,
        station = _short(pend.station_id), value = pend.value, items = #pend.rows })
    elseif choice == "bribe" then
      if pend.bribe_p == nil then return { ok = false, reason = "bribe_unavailable" } end
      if not _px(args.money) or args.money < pend.bribe_px then return { ok = false, reason = "no_money" } end
      out.pay_px = pend.bribe_px
      out.success = sb2_customs_rules.roll(p.seq, args.arrival_id, "bribe") < pend.bribe_p
      if out.success then
        _notoriety(self, p, day, "bribe_ok", faction)
        _eventOnce(self, p, day, "customs.bribed", { player = _short(p.name), faction = faction, station = _short(pend.station_id) })
      else
        out.confiscate = true
        out.fine_px = sb2_util.round(pend.fine_px * cfg.customs.bribe.fail_fine_mult)
        _rep(self, universe, fs, day, args.uuid, p, faction, "customs_bribe_fail", _points(self, "customs_bribe_fail"), station)
        _notoriety(self, p, day, "bribe_fail", faction)
        _eventOnce(self, p, day, "customs.seized", { player = _short(p.name), faction = faction,
          station = _short(pend.station_id), value = pend.value, items = #pend.rows })
      end
    elseif choice == "resist" then
      out.success = true
      out.ban_until = _ban(self, p, pend.station_id, day)
      out.officers = sb2_customs_rules.officerCount(cfg, sb2_customs_rules.roll(p.seq, args.arrival_id, "officers"))
      _rep(self, universe, fs, day, args.uuid, p, faction, "customs_resist", _points(self, "customs_resist"), station)
      _notoriety(self, p, day, "resist", faction)
      _eventOnce(self, p, day, "customs.resisted", { player = _short(p.name), faction = faction, station = _short(pend.station_id) })
    else
      return { ok = false, reason = "bad_request" }
    end
    pend.status, pend.outcome = "decided", out
    _dirty(self)
    _log(self, _short(p.name) .. " at " .. station .. ": " .. choice .. (out.success and " (ok)" or " (failed)"))
    return { ok = true, outcome = sb2_util.deepCopy(out) }
  end)
end

-- Public API (stable)
-- sb2.universe.customsDone { v, uuid, arrival_id, unpaid_px }: klient vykonal vysledok; nezaplatene -> reputacia.
function Host:done(universe, fs, day, args)
  return _guard(self, "done", function()
    if not _valid(args) or type(args.arrival_id) ~= "string" then return { ok = false, reason = "bad_request" } end
    local p = self.state.players[args.uuid]
    local pend = p and p.pending or nil
    if pend == nil or pend.arrival_id ~= args.arrival_id or pend.status ~= "decided" then
      return { ok = true, duplicate = true }
    end
    local unpaid = _px(args.unpaid_px) and math.min(args.unpaid_px, 1e7) or 0
    local points = math.floor(unpaid / self.env.scfg.customs.debt_px_per_point)
    if points > 0 then
      _rep(self, universe, fs, day, args.uuid, p, pend.faction, "customs_debt", points * _points(self, "customs_debt"),
        pend.station_name)
    end
    p.pending = nil
    _dirty(self)
    return { ok = true, debt_points = points }
  end)
end

-- Internal: raz za id (kruhovy zoznam)
local function _once(self, id)
  local ring = self.state.applied
  for i = 1, #ring do
    if ring[i] == id then return false end
  end
  ring[#ring + 1] = id
  while #ring > self.env.scfg.limits.applied_ring do table.remove(ring, 1) end
  _dirty(self)
  return true
end

-- Public API (stable): sb2.universe.customsOfficerKill { v, uuid, name, faction, officer_id }
function Host:officerKill(universe, fs, day, args)
  return _guard(self, "officer kill", function()
    if not _valid(args) or type(args.officer_id) ~= "string" or #args.officer_id > 96
        or self.env.factions.factions[args.faction] == nil then
      return { ok = false, reason = "bad_request" }
    end
    if not _once(self, "kill:" .. args.officer_id) then return { ok = true, duplicate = true } end
    local p = _player(self, args.uuid, args.name, day, true)
    if p == nil then return { ok = true } end
    _rep(self, universe, fs, day, args.uuid, p, args.faction, "customs_officer_kill", _points(self, "customs_officer_kill"))
    _notoriety(self, p, day, "officer_kill", args.faction)
    return { ok = true }
  end)
end

-- Public API (stable)
-- Legalny predaj kontrabandu obchodnikovi (rep_lines s tagom "contraband" z TradeReportu): reputacia u vlastnika
-- stanice (contraband_sale) a notorieta s dennym stropom.
function Host:trade(universe, fs, day, args)
  return _guard(self, "trade", function()
    if type(args) ~= "table" or args.kind ~= "sell" or type(args.rep_lines) ~= "table" then return { ok = true } end
    local player = args.player
    if type(player) ~= "table" or not _uuid(player.uuid) or type(args.report_id) ~= "string" then return { ok = true } end
    local px = 0
    for i = 1, math.min(#args.rep_lines, 16) do
      local l = args.rep_lines[i]
      if type(l) == "table" and l.tag == "contraband" and _px(l.total) then px = px + l.total end
    end
    if px <= 0 or not _once(self, "trade:" .. args.report_id) then return { ok = true } end
    local rec = _station(universe, args.station_id)
    local owner = rec and sb2_faction_state.sphereOwner(fs, rec.station_id, self.env.factions) or nil
    local p = _player(self, player.uuid, player.name, day, true)
    if owner == nil or p == nil then return { ok = true } end
    if p.sale == nil or p.sale.day ~= day then p.sale = { day = day, carry = 0, n = 0 } end
    local rep = self.env.reputation and self.env.reputation() or nil
    local per = rep and rep.cfg.sources.contraband_sale and rep.cfg.sources.contraband_sale.px_per_point or 1000
    local total = p.sale.carry + px
    local units = math.floor(total / per)
    p.sale.carry = total - units * per
    if units > 0 then
      local g = self.env.scfg.notoriety.gains
      local gain = math.max(0, math.min(units * g.legal_sale_per_1000px, g.legal_sale_daily_cap - p.sale.n))
      p.sale.n = p.sale.n + gain
      if gain > 0 then sb2_customs_rules.addNotoriety(self.env.scfg, p, day, gain, owner) end
      _rep(self, universe, fs, day, player.uuid, p, owner, "contraband_sale", units * _points(self, "contraband_sale"),
        _stationName(rec))
    end
    _dirty(self)
    return { ok = true, px = px }
  end)
end

-- Public API (stable)
-- sb2.universe.customsRisk { v, uuid, station_id? , system = {x,y,z}? }
-- -> { ok, day, stations = { { station_id, station, faction, war, p, lines, rules } }, others = { { name, p } },
--      notoriety = { value, level }, factions = { [f] = rules }, force }
function Host:risk(universe, fs, day, args)
  return _guard(self, "risk", function()
    if not _valid(args) then return { ok = false, reason = "bad_request" } end
    local p = self.state.players[args.uuid]
    local level, value = _level(self, p, day)
    local out = { ok = true, day = day, stations = {}, others = {}, notoriety = { value = value, level = level },
      factions = {}, force = self.state.force == true }
    local key = nil
    if type(args.system) == "table" then key = sb2_station.systemKey(args.system) end
    for i = 1, #universe.known_stations do
      local rec = universe.known_stations[i]
      local match = rec.station_id == args.station_id
      if not match and key ~= nil then
        match = (rec.system_key or (type(rec.world_coords) == "table" and sb2_station.systemKey(rec.world_coords))) == key
      end
      if match and #out.stations < MAX_STATION_ROWS then
        local ctx = _context(self, fs, day, rec, args.uuid, p, args.documents)
        if ctx ~= nil then
          out.stations[#out.stations + 1] = { station_id = rec.station_id, station = _stationName(rec),
            faction = ctx.faction, war = ctx.war, p = ctx.p, lines = ctx.lines, rules = ctx.rules }
          if rec.station_id == args.station_id then
            for _, uuid in ipairs(sb2_util.sortedKeys(self.state.players)) do
              if uuid ~= args.uuid then
                local o = self.state.players[uuid]
                local oc = _context(self, fs, day, rec, uuid, o)
                out.others[#out.others + 1] = { name = o.name or "?", p = oc.p }
              end
            end
          end
        end
      end
    end
    for _, f in ipairs(sb2_util.sortedKeys(self.env.factions.factions)) do
      local war = fs.factions[f] and fs.factions[f].at_war_with or nil
      local rules = sb2_contraband.listFor(self.env.ccfg, f, { war = war, tier = _repTier(self, args.uuid, f) })
      if #rules > 0 then out.factions[f] = rules end
    end
    return out
  end)
end

-- Public API (stable): admin test (docs 20.2): { v, uuid, name, force = bool?, notoriety = 0..100? }
function Host:admin(universe, fs, day, args)
  return _guard(self, "admin", function()
    if not _valid(args) then return { ok = false, reason = "bad_request" } end
    if type(args.force) == "boolean" then self.state.force = args.force or nil; _dirty(self) end
    if type(args.notoriety) == "number" and args.notoriety >= 0 and args.notoriety <= self.env.scfg.notoriety.max then
      local p = _player(self, args.uuid, args.name, day, true)
      if p ~= nil then
        p.n, p.d = math.floor(args.notoriety), day
        p.l = sb2_customs_rules.level(self.env.scfg, p.n)
        _dirty(self)
      end
    end
    _log(self, "admin: force inspection " .. tostring(self.state.force == true))
    return { ok = true, force = self.state.force == true }
  end)
end

-- Public API (stable): zrkadlo `sm/<uuid>` { n, v, t }
function Host:mirrorEntries(day)
  local out = {}
  if not self:isEnabled() then return out end
  for uuid, p in pairs(self.state.players) do
    local level, value = _level(self, p, day)
    out["sm/" .. uuid] = { n = p.name, v = value, t = self.env.scfg.notoriety.tiers[level].id }
  end
  return out
end

_G["sb2_smuggling_host"] = sb2_smuggling_host
return sb2_smuggling_host
