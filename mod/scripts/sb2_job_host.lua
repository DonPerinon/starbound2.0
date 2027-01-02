-- mod/scripts/sb2_job_host.lua
-- Universe host zakaziek a nastenky (docs/quests-bosses-arenas.md 3, 8, 9.7): drzi `sb2_job_state`, zapaja sa do
-- denneho kroku cez `ctx.jobs.afterFaction`, odpoveda na sb2.universe.jobs / jobAccept / jobReport, sklada karty
-- zo vsetkych zdrojov (sb2_job_envelope) a pise udalosti `job.*`. Ziadne engine API (vsetko injectovane).
-- Fail-closed: poskodeny / neznamy stav = zakazky zdroja `job` vypnute, subor sa NEPREPISE; nastenka dalej
-- ukazuje ostatne zdroje a ekonomika bezi.
-- Denny krok bezi v rezanej coroutine: NIKDY tu necita ani nezapisuje storage (iba init / save z main threadu).
-- Used by: sb2_universe_host (make_jobs), testy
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
local sb2_job_config = sb2_load("sb2_job_config")
local sb2_job_state = sb2_load("sb2_job_state")
local sb2_job_board = sb2_load("sb2_job_board")
local sb2_job_envelope = sb2_load("sb2_job_envelope")
local sb2_station = sb2_load("sb2_station")

local sb2_job_host = {}
local Host = {}
Host.__index = Host

sb2_job_host.ERR_UNAVAILABLE = "job.error.disabled"
local GIVERS = { terminal = true, merchant = true, official = true }

local function _log(self, msg, level) self.env.log("[SB2_JOBS] " .. msg, level or "info") end

-- Public API (stable)
-- env = { inner = load/save(key), cfg = sb2_job_config, factions, log = fn(msg, level),
--         money_mult = fn(tier) -> number, get_log = fn() -> sb2_event_log|nil,
--         sources = fn() -> { contracts, bounty, reputation, escort, orbital, arena } }
function sb2_job_host.new(env)
  sb2_util.require(type(env) == "table" and type(env.inner) == "table" and type(env.inner.load) == "function"
    and type(env.inner.save) == "function", "job host: env.inner needs load/save")
  for _, name in ipairs({ "log", "money_mult", "sources" }) do
    sb2_util.require(type(env[name]) == "function", "job host: env." .. name .. " must be a function")
  end
  sb2_util.require(type(env.cfg) == "table" and type(env.factions) == "table", "job host: env.cfg and env.factions required")
  sb2_job_config.validate(env.cfg)
  return setmetatable({ env = env, cfg = env.cfg, state = nil, disabled = nil, dirty = false, warned = {},
    board_env = { cfg = env.cfg, factions = env.factions, money_mult = env.money_mult } }, Host)
end

local function _disable(self, why)
  if self.disabled == nil then _log(self, "P1 jobs disabled this session: " .. why, "error") end
  self.disabled = why
  self.dirty = false
end

-- Public API (stable): true / false (vypnute, stav sa neprepise)
function Host:init()
  if not self.cfg.enabled then
    self.disabled = "disabled in config"
    _log(self, "disabled in sb2_jobs.config")
    return false
  end
  local ok, res = pcall(function()
    local raw = self.env.inner.load(sb2_job_state.KEY)
    if raw == nil then return sb2_job_state.new() end
    sb2_job_state.validate(raw)
    return raw
  end)
  if not ok then
    _disable(self, "cannot load '" .. sb2_job_state.KEY .. "', the stored state is left untouched: " .. tostring(res))
    return false
  end
  self.state = res
  _log(self, "running")
  return true
end

function Host:isEnabled() return self.state ~= nil and self.disabled == nil end

local function _eventLog(self)
  local L = self.env.get_log and self.env.get_log() or nil
  if L == nil or not L:isEnabled() then return nil end
  return L
end

-- Internal: dennik (chyba vypne dennik, nikdy nezhodi ekonomiku)
local function _emit(self, j, t, day, p)
  local L = _eventLog(self)
  if L == nil then return nil end
  local ok, n = pcall(function()
    local causes = nil
    if t ~= "job.posted" and j.log_n ~= nil then causes = { j.log_n } end
    p.kind, p.station = j.kind, sb2_util.truncateUtf8(tostring(j.station_name or j.station_id), 64)
    local num = L:append({ t = t, d = day, c = causes, p = p })
    if num ~= nil then L:note("jb:" .. j.id, num, day) end
    return num
  end)
  if not ok then
    L:disable("job emitter failed: " .. tostring(n))
    return nil
  end
  return n
end

-- Public API (stable): ctx.jobs.afterFaction; opts.last = posledny den okna (iba vtedy nove zakazky)
function Host:afterFaction(day, universe, fs, opts)
  if not self:isEnabled() then return nil end
  local ok, err = pcall(function()
    local out = sb2_job_board.day(self.state, self.board_env, universe, fs, day,
      { last = opts == nil or opts.last ~= false })
    for i = 1, #out.events do
      local e = out.events[i]
      local j = e.job
      if e.type == "posted" then
        j.log_n = _emit(self, j, "job.posted", day, { reward = j.reward_px })
        _log(self, "posted " .. j.id .. " (" .. j.kind .. ") at " .. j.station_id .. " for " .. j.reward_px
          .. " px, until day " .. j.expires_day)
      elseif e.type == "expired" then _emit(self, j, "job.expired", day, {})
      elseif e.type == "void" then _emit(self, j, "job.void", day, { reason = j.close_reason }) end
    end
    self.dirty = true
  end)
  if not ok then _disable(self, "day step failed on day " .. day .. ": " .. tostring(err)) end
  return nil
end

-- Internal: raz za (zdroj) warning
local function _warnSource(self, src, why)
  if not self.warned[src] then
    self.warned[src] = true
    _log(self, "warning: board source '" .. src .. "' unavailable: " .. tostring(why), "warn")
  end
end

-- Internal: adaptery zdrojov; kazdy vlozi karty do `cards`
local function _adapters(self, universe, fs, day, args, sources, cards)
  local list = {}
  list.contract = sources.contracts and function()
    local r = sources.contracts:listReply(universe, day, { uuid = args.uuid })
    sb2_util.require(r.ok == true, r.error or "contracts off")
    for i = 1, #r.contracts do
      local e = r.contracts[i]
      if e.status == "open" then
        e.company_tithe = args.company_tithe
        cards[#cards + 1] = sb2_job_envelope.fromContract(e)
      end
    end
  end
  list.bounty = sources.bounty and function()
    local r = sources.bounty:offersReply(universe, day)
    sb2_util.require(r.ok == true, r.error or "bounty off")
    local L = _eventLog(self)
    local rep = sources.reputation
    local env = { cfg = sources.bounty.cfg,
      rep = rep ~= nil and rep:isEnabled() and rep.cfg.sources.bounty_contract or nil,
      cause = L ~= nil and function(key)
        local n = L:cause(key, day)
        if n ~= nil then return n, L:logUid() end
      end or nil }
    for i = 1, #r.offers do cards[#cards + 1] = sb2_job_envelope.fromBounty(r.offers[i], env) end
  end
  list.job = function()
    sb2_util.require(self:isEnabled(), "jobs off")
    local L = _eventLog(self)
    local uid = L and L:logUid() or nil
    for _, id in ipairs(sb2_job_state.ids(self.state)) do
      local j = self.state.jobs[id]
      local kind = self.cfg.kinds[j.kind]
      if kind ~= nil and sb2_job_state.isLive(j) then
        cards[#cards + 1] = sb2_job_envelope.fromJob(j, kind, day, uid)
      end
    end
  end
  local orbital = sources.orbital
  list.orbital = orbital and function()
    sb2_util.require(orbital:isEnabled(), "orbital events off")
    -- mena stanic a systemov (system = meno stanice v nom, prva podla id), nie surove system_x_y_z
    local names, systems = {}, {}
    for _, rec in ipairs(universe.known_stations or {}) do
      local name = rec.display_name or rec.station_id
      names[rec.station_id] = name
      local key = rec.system_key or (type(rec.world_coords) == "table" and #rec.world_coords >= 3
        and sb2_station.systemKey(rec.world_coords)) or nil
      if key ~= nil and (systems[key] == nil or rec.station_id < systems[key].id) then
        systems[key] = { id = rec.station_id, name = name }
      end
    end
    local found = orbital:cards(universe.clock_seconds or 0) -- prazdne, kym je auto_spawn vypnuty
    for i = 1, #found do
      local sys = systems[found[i].system_key]
      cards[#cards + 1] = sb2_job_envelope.fromOrbital(found[i], names[found[i].station_id], sys and sys.name or nil)
    end
  end
  for _, src in ipairs({ "escort", "arena" }) do
    local provider = sources[src]
    if provider ~= nil then
      list[src] = function()
        local found = provider:jobCards(universe, day)
        for i = 1, #found do
          sb2_job_envelope.check(found[i])
          cards[#cards + 1] = found[i]
        end
      end
    end
  end
  return list
end

-- Public API (stable)
-- sb2.universe.jobs { giver, station_id?, faction?, uuid?, visit? } -> reply, visited (true = zmenil sa universe).
-- `visit` = hrac otvoril nastenku na tejto stanici (videl jej ceny).
function Host:list(universe, fs, day, args)
  args = type(args) == "table" and args or {}
  local giver = GIVERS[args.giver] and args.giver or "terminal"
  local station_id = type(args.station_id) == "string" and args.station_id or nil
  local sources = self.env.sources()
  if giver == "official" and type(args.faction) == "string" and sources.reputation ~= nil then
    local eff = sources.reputation:effectsFor(args.uuid, args.faction)
    if eff ~= nil and eff.tier == "nemesis" then return { ok = false, error = "job.error.nemesis" }, false end
  end
  local cards, unavailable = {}, {}
  local adapters = _adapters(self, universe, fs, day, args, sources, cards)
  for _, src in ipairs(sb2_job_envelope.SOURCES) do
    if adapters[src] ~= nil then
      local before = #cards
      local ok, err = pcall(adapters[src])
      if not ok then
        while #cards > before do table.remove(cards) end
        unavailable[#unavailable + 1] = src
        _warnSource(self, src, err)
      end
    end
  end
  local here = station_id and sb2_job_board.station(universe, station_id) or nil
  local selected = sb2_job_envelope.select(cards, { giver = giver, station_id = station_id,
    faction = type(args.faction) == "string" and args.faction or nil, max_cards = self.cfg.board.max_cards,
    distance = here and function(sid) return sb2_job_board.distance(here, sb2_job_board.station(universe, sid)) end })
  local visited = false
  if args.visit == true and station_id ~= nil then visited = sb2_job_board.noteVisit(universe, station_id, day, args.tier) end
  return { ok = true, day = day, cards = selected, unavailable = unavailable }, visited
end

-- Public API (stable): sb2.universe.jobAccept { v = 1, job_id, uuid, name }
function Host:accept(args)
  if not self:isEnabled() then return { ok = false, reason = "disabled" } end
  local r = sb2_job_board.accept(self.state, self.cfg, args)
  if not r.ok then return r end
  self.dirty = true
  local j = r.job
  _log(self, j.id .. " accepted by " .. j.accepted_by[args.uuid])
  return { ok = true, track = { job_id = j.id, kind = j.kind, station_name = j.station_name, coords = j.coords } }
end

-- Public API (stable)
-- sb2.universe.jobReport { v = 1, job_id, report_id, uuid, name, station_id }. Vrati reply a (pri prijati)
-- { issuer, delta, station_id, mirror_refresh } pre reputaciu a zrkadlo.
function Host:report(args, day)
  if not self:isEnabled() then return { ok = false, reason = "disabled" } end
  local r = sb2_job_board.report(self.state, self.board_env, args, day)
  if not r.ok then
    _log(self, "report refused: " .. tostring(r.reason))
    return r
  end
  if r.result == "duplicate" then return r end
  local j, info = r.job, nil
  r.job = nil
  self.dirty = true
  local kind = self.cfg.kinds[j.kind]
  _emit(self, j, "job.resolved", day, { player = j.resolved.by })
  _log(self, j.id .. " resolved by " .. j.resolved.by .. ", " .. r.reward_px .. " px")
  info = { issuer = j.issuer, delta = kind.rep.issuer, station_id = j.station_id,
    station_name = j.station_name, mirror_refresh = kind.effects ~= nil and kind.effects.mirror_refresh == true }
  return r, info
end

-- Public API (stable): zrkadlove zaznamy j/<id> (kompaktne, <= 180 B)
function Host:mirrorEntries()
  if not self:isEnabled() then return {} end
  local out = {}
  for id, j in pairs(self.state.jobs) do
    if sb2_job_state.isLive(j) then
      out["j/" .. id] = { k = j.kind, st = j.station_id, s = j.status, ex = j.expires_day, rw = j.reward_px }
    end
  end
  return out
end

-- Public API (stable): zapise stav ak sa zmenil (iba z main threadu); true = zapisane
function Host:save(day)
  if not self:isEnabled() or not self.dirty then return false end
  local ok, err = pcall(function()
    local size = sb2_job_state.trim(self.state, day or 0, self.cfg)
    if size > self.cfg.limits.state_max_bytes then _log(self, "warning: state still " .. size .. " B over the limit", "warn") end
    sb2_job_state.validate(self.state)
    self.env.inner.save(sb2_job_state.KEY, self.state)
  end)
  if not ok then
    _log(self, "error: cannot save '" .. sb2_job_state.KEY .. "': " .. tostring(err) .. " (kept in memory)", "error")
    return false
  end
  self.dirty = false
  return true
end

_G["sb2_job_host"] = sb2_job_host
return sb2_job_host
