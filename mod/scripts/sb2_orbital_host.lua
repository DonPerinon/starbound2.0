-- mod/scripts/sb2_orbital_host.lua
-- Universe host orbitalnych udalosti, faza O0 (docs/orbital-events.md 4, 11, 15): drzi `sb2_orbital_state`,
-- denny krok (ctx.orbital v sb2_economy_day, po FIS a pred zmluvami), dennik, zrkadlo `oe/<id>`, zoznam kariet
-- (`sb2.universe.orbitalList`) a admin `/sb2 oe list|spawn|expire|auto`. Sceny, objekty v navigacii a dosledky
-- (konvoj, ceny, reputacia) pridu v O1-O3.
-- Denny krok meni iba pamat (moze bezat v rozrezanom dni); mod storage a dennik iba v hlavnom vlakne
-- (init / save / flushEvents / spravy).
-- Public API pre ine moduly (nastenka zakaziek): Host:cards(clock), Host:isEnabled(); ostatne je interne.
-- Used by: sb2_universe_host (make_orbital), testy
-- Performance: denny krok < 1 ms (cisty vypocet nad znamymi stanicami), inak iba pri sprave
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
local sb2_budget = sb2_load("sb2_budget")
local sb2_storage = sb2_load("sb2_storage")
local sb2_faction_state = sb2_load("sb2_faction_state")
local sb2_orbital_config = sb2_load("sb2_orbital_config")
local sb2_orbital_state = sb2_load("sb2_orbital_state")
local sb2_orbital_rules = sb2_load("sb2_orbital_rules")
local sb2_orbital_view = sb2_load("sb2_orbital_view")

local sb2_orbital_host = {}

sb2_orbital_host.MIRROR_PREFIX = "oe/"
sb2_orbital_host.MIRROR_MAX_BYTES = 160
sb2_orbital_host.MAX_PENDING_DRAFTS = 24
sb2_orbital_host.KIND_SHORT = { wreck_convoy = "wc", wreck_battle = "wb", wreck_fleet = "wf", rescue_convoy = "rc",
  rescue_outpost = "ro", anomaly = "an" }
sb2_orbital_host.STATE_SHORT = { open = "o", engaged = "e", resolved = "r", expired = "x", cancelled = "x" }

-- druhy, ktorych pricina je konvoj (cv v zrkadle)
local GROUP_CONVOY = { wreck_convoy = true, rescue_convoy = true }

local Host = {}
Host.__index = Host

local function _log(self, msg, level) self.env.log("[SB2_ORBITAL] " .. msg, level or "info") end

-- Public API (stable)
-- env = { inner, log(msg, level), factions (FIS config), day_seconds, get_log?, cfg? (testy), item_exists?(name),
--         tier_of?(station_id) -> 1..6|nil (zname tiery stanic z mocnosti; anomalie s min_tier, napr. precursor_echo) }
function sb2_orbital_host.new(env)
  sb2_util.require(type(env) == "table" and type(env.inner) == "table" and type(env.inner.load) == "function"
    and type(env.inner.save) == "function", "orbital host: env.inner needs load/save")
  sb2_util.require(type(env.log) == "function", "orbital host: env.log must be a function")
  sb2_util.require(type(env.factions) == "table", "orbital host: env.factions required")
  sb2_util.require(type(env.day_seconds) == "number" and env.day_seconds > 0, "orbital host: env.day_seconds required")
  return setmetatable({ env = env, cfg = nil, state = nil, disabled = nil, dirty = false, pending = {} }, Host)
end

local function _disable(self, why)
  if self.disabled == nil then _log(self, "error: orbital events disabled this session: " .. why, "error") end
  self.disabled = why
  self.dirty = false
end

-- Public API (stable): nacita config a stav; false = vypnute (stav sa neprepise, fail-closed)
function Host:init()
  local okc, cfg, warnings = pcall(function()
    local opts = { day_seconds = self.env.day_seconds, item_exists = self.env.item_exists }
    if self.env.cfg then return sb2_orbital_config.validate(self.env.cfg, opts) end
    return sb2_orbital_config.load(opts)
  end)
  if not okc then _disable(self, "config error: " .. tostring(cfg)) return false end
  self.cfg = cfg
  for i = 1, #warnings do _log(self, "warning: " .. warnings[i], "warn") end
  if not cfg.enabled then
    self.disabled = "disabled in config"
    _log(self, "disabled in sb2_orbital.config")
    return false
  end
  local ok, res = pcall(function()
    local raw = self.env.inner.load(sb2_orbital_state.KEY)
    if raw == nil then return sb2_orbital_state.new() end
    if sb2_orbital_state.needsMigration(raw) then
      local from = raw.schema_version
      local bak = sb2_orbital_state.backupKey(from)
      self.env.inner.save(bak, raw)
      local back = self.env.inner.load(bak)
      sb2_util.require(type(back) == "table" and back.schema_version == from, "backup '" .. bak .. "' not verified")
      raw = sb2_orbital_state.migrate(raw)
      self.dirty = true
    end
    sb2_orbital_state.validate(raw)
    return raw
  end)
  if not ok then
    _disable(self, "cannot load '" .. sb2_orbital_state.KEY .. "', the stored state is left untouched: " .. tostring(res))
    return false
  end
  self.state = res
  _log(self, "running, " .. #sb2_orbital_state.ids(res, function(e) return sb2_orbital_state.OPEN[e.state] end)
    .. " open event(s), auto spawn " .. (self:autoSpawn() and "on" or "off"))
  return true
end

-- Public API (stable)
function Host:isEnabled() return self.state ~= nil and self.disabled == nil end

-- Public API (stable): admin prepinac prebije config (pamata sa v stave)
function Host:autoSpawn()
  if self.state ~= nil and self.state.auto_spawn ~= nil then return self.state.auto_spawn == true end
  return self.cfg ~= nil and self.cfg.auto_spawn == true
end

-- Public API (stable): zapise stav ak sa zmenil; true = zapisane. Iba z hlavneho vlakna.
function Host:save()
  if not self:isEnabled() or not self.dirty then return false end
  local ok, err = pcall(function()
    local size, dropped = sb2_orbital_state.trim(self.state, self.cfg)
    if size > self.cfg.limits.state_max_bytes then
      _log(self, "warning: state is " .. size .. " B over limits.state_max_bytes, open events are never dropped", "warn")
    end
    sb2_orbital_state.validate(self.state)
    self.env.inner.save(sb2_orbital_state.KEY, self.state)
    return dropped
  end)
  if not ok then
    _log(self, "error: cannot save '" .. sb2_orbital_state.KEY .. "': " .. tostring(err) .. " (kept in memory)", "error")
    return false
  end
  self.dirty = false
  return true
end

-- Internal
-- Internal: tier systemu = najvyssi zname tier stanic v nom (env.tier_of, z mocnosti); bez neho 1
local function _tierFor(self, universe)
  local tier_of = self.env.tier_of
  if tier_of == nil then return nil end
  return function(key)
    local best = 1
    for i = 1, #universe.known_stations do
      local rec = universe.known_stations[i]
      if sb2_orbital_rules.systemKeyOf(rec) == key then
        local ok, t = pcall(tier_of, rec.station_id)
        if ok and type(t) == "number" and t > best then best = t end
      end
    end
    return best
  end
end

local function _ctx(self, universe, faction_state, info)
  return { cfg = self.cfg, day_seconds = self.env.day_seconds,
    world_seed = universe.world_seed or universe.universe_id or "sb2", universe = universe,
    faction_state = faction_state, factions = self.env.factions, lost = info.lost, catchup = info.catchup == true,
    auto = self:autoSpawn(), tick = sb2_budget.tick, tier_for = _tierFor(self, universe) }
end

local function _queue(self, drafts)
  for i = 1, #drafts do self.pending[#self.pending + 1] = drafts[i] end
  while #self.pending > sb2_orbital_host.MAX_PENDING_DRAFTS do table.remove(self.pending, 1) end
end

-- Public API (stable)
-- Denny krok dna d (ctx.orbital). info = { lost = dnes stratene konvoje, catchup = bool }. Iba pamat.
function Host:dayStep(d, universe, faction_state, info)
  if not self:isEnabled() then return end
  local res = sb2_orbital_rules.dayStep(self.state, _ctx(self, universe, faction_state, info or {}), d)
  self.dirty = true
  _queue(self, res.drafts)
  for i = 1, #res.created do
    local e = res.created[i]
    _log(self, "spawned " .. e.id .. " " .. e.kind .. " at " .. e.system_key .. " (cause " .. e.cause.t .. ", due day " .. e.due_day .. ")")
  end
  for i = 1, #res.expired do _log(self, "expired " .. res.expired[i].id .. " " .. res.expired[i].kind .. " on day " .. d) end
  if #res.skipped > 0 then _log(self, "day " .. d .. ": " .. #res.skipped .. " candidate(s) over limits (" .. res.skipped[1].reason .. ")") end
end

-- Public API (stable): zapis cakajucich zaznamov do dennika (hlavne vlakno, po commite dna)
function Host:flushEvents()
  if #self.pending == 0 then return 0 end
  local L = self.env.get_log and self.env.get_log() or nil
  local list = self.pending
  self.pending = {}
  if L == nil or not L:isEnabled() then return 0 end
  local written = 0
  for i = 1, #list do
    local draft = list[i]
    local ok, err = pcall(function()
      local cause_key, note_key = draft.cause_key, draft.note_key
      local rec = { t = draft.t, d = draft.d, p = draft.p }
      if cause_key ~= nil then
        local c = L:cause(cause_key, draft.d)
        if c ~= nil then rec.c = { c } end
      end
      local n = L:append(rec)
      if n ~= nil then
        written = written + 1
        if note_key ~= nil then L:note(note_key, n, draft.d) end
      end
    end)
    if not ok then
      L:disable("orbital emitter failed: " .. tostring(err))
      break
    end
  end
  return written
end

-- Public API (stable): karty otvorenych udalosti v case `clock` (sekundy universe hodin), v poradi vzniku
function Host:cards(clock)
  local out = {}
  if not self:isEnabled() then return out end
  local ids = sb2_orbital_state.ids(self.state, function(e) return sb2_orbital_state.OPEN[e.state] end)
  for i = 1, #ids do out[i] = sb2_orbital_rules.card(self.state.events[ids[i]], self.cfg, clock) end
  return out
end

-- Public API (stable): zaznamy zrkadla oe/<id> (11.5), kazdy <= MIRROR_MAX_BYTES.
-- Casy su ABSOLUTNE (sekundy universe hodin: due, jc, ca = vznik) a sv = pociatocni prezivsi, aby sa riadok
-- nemenil s kazdym publikovanim (inak by zastaral a posielal sa stale znova); klient si zvysok spocita
-- rovnakymi vzorcami (sb2_orbital_rules.survivorsAt s `created_clock = ca`, `due_clock = due`).
function Host:mirrorEntries(clock)
  local out = {}
  local cards = self:cards(clock)
  for i = 1, #cards do
    local c = cards[i]
    local ev = self.state.events[c.id]
    local row = { k = sb2_orbital_host.KIND_SHORT[c.kind], sub = c.subtype, s = c.system_key,
      st = sb2_orbital_host.STATE_SHORT[c.state], u = c.uuid, due = math.floor(ev.due_clock),
      jc = math.floor(ev.join_close_clock), ca = math.floor(ev.created_clock),
      sv = c.survivors_total, nl = c.nodes_left, cv = ev.cause.t ~= "admin" and GROUP_CONVOY[c.kind] and ev.cause.ref or nil }
    if sb2_storage.estimateJsonSize(row) > sb2_orbital_host.MIRROR_MAX_BYTES then row.cv, row.sub = nil, nil end
    out[sb2_orbital_host.MIRROR_PREFIX .. c.id] = row
  end
  return out
end

-- Internal: znama stanica podla id, nazvu alebo system_key (bez rozlisenia velkosti pismen)
local function _target(universe, name)
  local list = {}
  for i = 1, #universe.known_stations do
    local r = universe.known_stations[i]
    if sb2_orbital_rules.systemKeyOf(r) ~= nil then list[#list + 1] = r end
  end
  table.sort(list, function(a, b) return a.station_id < b.station_id end)
  if name == nil then return list[1] end
  name = string.lower(name)
  for i = 1, #list do
    local r = list[i]
    if string.lower(r.station_id) == name or string.lower(tostring(r.display_name or "")) == name
        or sb2_orbital_rules.systemKeyOf(r) == name then
      return r
    end
  end
  return nil
end

-- Internal: mena pre karty na serveri (planetName nie je, iba nazov stanice v systeme)
local function _names(universe, T)
  return {
    system = function(key)
      local r = _target(universe, key)
      return r and tostring(r.display_name or r.station_id) or key
    end,
    faction = function(id) return T("faction." .. id) end,
  }
end

-- Public API (stable)
-- /sb2 oe ... (admin, overil volajuci). args = { words = {...}, clock }. Vrati text odpovede.
function Host:command(universe, faction_state, day, args, T)
  if not self:isEnabled() then return T("oe.cmd.disabled", tostring(self.disabled or "-")) end
  local words = args.words or {}
  local sub = words[1] and string.lower(words[1]) or "list"
  local clock = math.max(args.clock or 0, day * self.env.day_seconds)
  if sub == "list" then
    local cards = self:cards(clock)
    local lines = { T("oe.cmd.list", #cards, self:autoSpawn() and T("oe.cmd.on") or T("oe.cmd.off")) }
    local names = _names(universe, T)
    for i = 1, #cards do
      local part = sb2_orbital_view.cardLines(cards[i], self.env.day_seconds, T, names)
      for k = 1, #part do lines[#lines + 1] = part[k] end
    end
    return table.concat(lines, "\n")
  elseif sub == "auto" then
    local v = words[2] and string.lower(words[2]) or ""
    if v ~= "on" and v ~= "off" then return T("oe.cmd.usage") end
    self.state.auto_spawn = (v == "on")
    self.dirty = true
    _log(self, "auto spawn " .. v .. " (admin)")
    return T("oe.cmd.auto", T("oe.cmd." .. v))
  elseif sub == "expire" then
    local id = words[2] and string.lower(words[2]) or ""
    if not sb2_orbital_rules.close(self.state, self.cfg, id, "expired", day) then return T("oe.cmd.unknownId", id) end
    self.dirty = true
    _queue(self, { sb2_orbital_rules.draftExpired(self.state.events[id], day) })
    _log(self, "expired " .. id .. " " .. self.state.events[id].kind .. " on day " .. day .. " (admin)")
    return T("oe.cmd.expired", id)
  elseif sub == "spawn" then
    local kind = words[2] and string.lower(words[2]) or ""
    if self.cfg.kinds[kind] == nil then return T("oe.cmd.usage") end
    local subtype, target = nil, words[3]
    if kind == "anomaly" and words[3] ~= nil and self.cfg.kinds.anomaly.subtypes[string.lower(words[3])] ~= nil then
      subtype, target = string.lower(words[3]), words[4]
    end
    local rec = _target(universe, target)
    if rec == nil then return T("oe.cmd.noStation", tostring(target or "-")) end
    local owner = kind ~= "anomaly" and faction_state
      and sb2_faction_state.sphereOwner(faction_state, rec.station_id, self.env.factions) or nil
    local ctx = _ctx(self, universe, faction_state, {})
    local ev, why = sb2_orbital_rules.spawnManual(self.state, ctx, day, { kind = kind, subtype = subtype,
      system_key = sb2_orbital_rules.systemKeyOf(rec), station_id = rec.station_id, owner = owner })
    if ev == nil then return T("oe.cmd.refused", kind, why) end
    self.dirty = true
    _queue(self, { sb2_orbital_rules.draftCreated(ev) })
    _log(self, "spawned " .. ev.id .. " " .. ev.kind .. " at " .. ev.system_key .. " (cause admin, due day " .. ev.due_day .. ")")
    return T("oe.cmd.spawned", ev.id, T("oe.kind." .. kind), tostring(rec.display_name or rec.station_id))
  end
  return T("oe.cmd.usage")
end

_G["sb2_orbital_host"] = sb2_orbital_host
return sb2_orbital_host
