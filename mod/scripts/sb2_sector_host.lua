-- mod/scripts/sb2_sector_host.lua
-- Serverovy stavovy obal sektorov (docs/named-sectors.md): drzi `sb2_sector_state`, zapaja sa do denneho
-- kroku cez `ctx.sectors` (newDayJob / finishDay), obsluhuje sb2.universe.sectorEnter / sectorInfo, pise
-- udalosti `sector.*`, sklada zrkadlo (`sc/<id>`, `m.sg`) a odpovede /sb2 sectors. Ziadne engine API.
-- Fail-closed: poskodeny / neznamy stav = sektory vypnute (P1 log), subor sa NEPREPISE; ekonomika bezi dalej.
-- Used by: sb2_universe_host (make_sectors), sb2_economy_day (ctx.sectors), testy
-- Performance: denny krok po jednotkach (rezy 4 ms); spravy cold path; zapis iba pri zmene (dirty),
-- vyhradne z hlavneho vlakna (save() vola host po dni / sprave)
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
local sb2_storage = sb2_load("sb2_storage")
local sb2_sectors = sb2_load("sb2_sectors")
local sb2_sector_config = sb2_load("sb2_sector_config")
local sb2_sector_state = sb2_load("sb2_sector_state")
local sb2_sector_rules = sb2_load("sb2_sector_rules")
local sb2_sector_view = sb2_load("sb2_sector_view")
local sb2_faction_state = sb2_load("sb2_faction_state")

local sb2_sector_host = {}
local Host = {}
Host.__index = Host

sb2_sector_host.ERR_UNAVAILABLE = "sector.error.disabled"
local MAX_EMPTY_MIRRORED = 150
local MIRROR_BYTES = 12 * 1024  -- rozpocet riadkov sektorov so stanicami vo full snapshote (11.4)
local MAX_SECTOR_STATIONS = 12  -- stanic v odpovedi sectorInfo

local function _log(self, msg, level) self.env.log("[SB2_SECTORS] " .. msg, level or "info") end
local function _short(s) return sb2_util.truncateUtf8(tostring(s), 64) end

-- Public API (stable)
-- env = { inner = load/save(key), cfg = sectors config, names = names config, factions = factions config,
--         risk_cfg = sb2_sector_rules.riskConfig(escort cfg), log(msg, level), get_log() -> sb2_event_log|nil,
--         tier_of(sid) -> 1..6|nil, company() -> { sectors = { [id]=true }, name = string|nil } | nil,
--         law(faction) -> { faction, count } | nil, neighbour_limits = { neighbour, route } }
function sb2_sector_host.new(env)
  sb2_util.require(type(env) == "table" and type(env.inner) == "table" and type(env.inner.load) == "function"
    and type(env.inner.save) == "function", "sector host: env.inner needs load/save")
  sb2_util.require(type(env.log) == "function", "sector host: env.log must be a function")
  for _, name in ipairs({ "cfg", "names", "factions", "risk_cfg" }) do
    sb2_util.require(type(env[name]) == "table", "sector host: env." .. name .. " required")
  end
  sb2_sector_config.validate(env.cfg)
  sb2_sector_config.validateNames(env.names)
  return setmetatable({ env = env, cfg = env.cfg, names = env.names, state = nil, disabled = nil,
    dirty = false, cache = {}, last_system = {} }, Host)
end

local function _disable(self, why)
  if self.disabled == nil then _log(self, "P1 galaxy sectors disabled this session: " .. why, "error") end
  self.disabled, self.dirty = why, false
end

local function _company(self)
  local c = self.env.company and self.env.company() or nil
  return c or { sectors = {} }
end

local function _args(self, universe, faction_state, day)
  local company = _company(self)
  return { state = self.state, universe = universe, faction_state = faction_state, day = day, cfg = self.cfg,
    factions = self.env.factions, names = self.names, risk_cfg = self.env.risk_cfg, cache = self.cache,
    company_sectors = company.sectors, company_name = company.name, tier_of = self.env.tier_of }
end

-- Public API (stable): true / false (vypnute, stav sa neprepise)
function Host:init(universe, faction_state, day)
  if not self.cfg.enabled then
    self.disabled = "disabled in config"
    _log(self, "disabled in sb2_sectors.config")
    return false
  end
  local ok, res = pcall(function()
    local state = sb2_sector_state.load(self.env.inner, { log = function(m) _log(self, m) end })
    if state ~= nil then return state end
    state = sb2_sector_state.new(universe.world_seed, self.cfg, self.names, day)
    sb2_sector_state.validate(state)
    self.fresh = true
    return state
  end)
  if not ok then
    _disable(self, "cannot load '" .. sb2_sector_state.KEY .. "', the stored state is left untouched: " .. tostring(res))
    return false
  end
  self.state = res
  -- KI-082: jednorazova oprava stavu, ktory predpoved (eb57797) posunula do buducnosti; chyba = sektory vypnute
  local rok, fixed = pcall(sb2_sector_state.repairForecast, res, day)
  if not rok then
    _disable(self, "forecast repair failed, the stored state is left untouched: " .. tostring(fixed))
    return false
  end
  if fixed ~= nil then
    self.dirty = true
    _log(self, "forecast repair (KI-082): " .. fixed.rows .. " future history row(s) removed, " .. fixed.clamped
      .. " future day(s) clamped to day " .. day .. ", hysteresis candidates reset in " .. fixed.sectors
      .. " sector(s)", "warn")
  end
  local G, g = res.geometry, self.cfg.geometry
  if G.cell ~= g.cell_units or G.margin ~= g.margin or G.culture_scale ~= g.culture_scale or G.v ~= g.v then
    _log(self, "config geometry differs from locked geometry, using locked", "warn")
  end
  local names_hash = sb2_sectors.namesHash(self.names)
  if G.names_hash ~= names_hash then
    _log(self, "sector name tables changed since the geometry lock; discovered names stay as stored")
  end
  if self.fresh then
    self.dirty = true
    local pok, perr = pcall(self.peek, self, universe, faction_state, day)
    if not pok then _disable(self, "first summary failed: " .. tostring(perr)); return false end
  end
  _log(self, "running, " .. sb2_util.count(res.sectors) .. " known sector(s), cell " .. G.cell)
  return true
end

function Host:isEnabled() return self.state ~= nil and self.disabled == nil end

-- Public API (stable): suhrn znamych stanic bez posunu hysterezie (novy stav, registracia stanice)
function Host:peek(universe, faction_state, day)
  if not self:isEnabled() then return end
  local args = _args(self, universe, faction_state, day)
  args.peek = true
  sb2_sector_rules.run(args)
  self.dirty = true
end

-- Public API (stable): nova stanica (chyba sektory vypne, registraciu nezastavi)
function Host:onStation(universe, faction_state, day)
  if not self:isEnabled() then return end
  local ok, err = pcall(self.peek, self, universe, faction_state, day)
  if not ok then _disable(self, "station summary failed: " .. tostring(err)) end
end

-- Public API (stable): job denneho kroku 3c (jednotky v job.units), nil ak vypnute
function Host:newDayJob(day, universe, faction_state, last)
  if not self:isEnabled() then return nil end
  local args = _args(self, universe, faction_state, day)
  args.last = last
  return sb2_sector_rules.newDayJob(args)
end

-- Internal: dennik; chyba ho vypne, nikdy nezhodi ekonomiku
local function _emit(self, ev)
  local L = self.env.get_log and self.env.get_log() or nil
  if L == nil or not L:isEnabled() then return nil end
  local ok, n = pcall(function()
    local causes, seen = {}, {}
    for i = 1, #(ev.causes or {}) do
      local c = L:cause(ev.causes[i], ev.d)
      if c ~= nil and not seen[c] and #causes < 3 then seen[c] = true; causes[#causes + 1] = c end
    end
    local num = L:append({ t = ev.t, d = ev.d, s = ev.s, p = ev.p, sub = ev.sub, c = #causes > 0 and causes or nil })
    if ev.note ~= nil and num ~= nil then L:note(ev.note, num, ev.d) end
    return num
  end)
  if not ok then
    L:disable("sector emitter failed: " .. tostring(n))
    return nil
  end
  return n
end

-- Public API (stable): po commit jednotke: udalosti, cisla do historie, dirty
function Host:finishDay(job)
  for i = 1, #job.events do
    local ev = job.events[i]
    ev.p.name = _short(ev.p.name)
    local n = _emit(self, ev)
    if n ~= nil and ev.hist ~= nil then ev.hist.n = n end
    _log(self, "day " .. job.day .. ": " .. ev.t .. " " .. tostring(ev.sub[1]))
  end
  self.dirty = true
end

-- Public API (stable): zapis (iba pri zmene; vola sa z hlavneho vlakna)
function Host:save()
  if not self.dirty or not self:isEnabled() then return false end
  local ok, err = pcall(function()
    if sb2_sector_state.trim(self.state, self.cfg) then
      _log(self, "state over " .. self.cfg.limits.state_max_bytes .. " B, trimmed history / summaries", "warn")
    end
    self.env.inner.save(sb2_sector_state.KEY, self.state)
  end)
  if not ok then
    _disable(self, "save failed: " .. tostring(err))
    return false
  end
  self.dirty = false
  return true
end

-- Public API (stable): zaznam sektora pre zrkadlo a klienta (nil = o sektore nic nevieme)
function Host:row(id)
  local e = self:isEnabled() and self.state.sectors[id] or nil
  if e == nil then return nil end
  local row = { n = e.name, dd = e.discovered_day }
  if e.stations == nil and e.title == nil then return row end
  row.t, row.o, row.st, row.dg = e.title, e.owner, e.stations, e.danger
  row.sh, row.ds, row.g = e.presence, e.danger_src, e.goods
  if e.tend ~= nil then row.ch, row.dr = e.tend.cheap, e.tend.dear end
  local co = e.owner == "@co"
  for i = 1, #(e.presence or {}) do co = co or e.presence[i][1] == "@co" end
  if co then row.co = _company(self).name end
  return row
end

-- Internal: skrateny riadok zrkadla (radio a tooltip): 2 mocnosti, 2 dovody, iba id kategorii
local function _compact(row)
  local function first(list, n, fields)
    if list == nil then return nil end
    local out = {}
    for i = 1, math.min(n, #list) do
      local e = {}
      for k = 1, fields do e[k] = list[i][k] end
      out[i] = e
    end
    return out
  end
  row.sh, row.ds = first(row.sh, 2, 2), first(row.ds, 2, 2)
  row.ch, row.dr = first(row.ch, 2, 1), first(row.dr, 2, 1)
  row.dd = nil
  return row
end

local function _minimal(row)
  return { n = row.n, t = row.t, o = row.o, st = row.st, dg = row.dg, co = row.co }
end

-- Public API (stable): aditivne zaznamy zrkadla (F4): `m.sg` a `sc/<id>`
function Host:mirrorEntries()
  if not self:isEnabled() then return {} end
  local G = self.state.geometry
  local out = { ["m.sg"] = { v = G.v, s = G.seed, c = G.cell, mg = G.margin, cs = G.culture_scale } }
  local full, empty = {}, {}
  for id, e in pairs(self.state.sectors) do
    if (e.stations or 0) > 0 then full[#full + 1] = id
    elseif e.discovered_day ~= nil then empty[#empty + 1] = id end
  end
  local sectors = self.state.sectors
  local function newest(key)
    return function(a, b)
      local x, y = sectors[a][key] or 0, sectors[b][key] or 0
      if x ~= y then return x > y end
      return a < b
    end
  end
  table.sort(full, newest("upd"))
  table.sort(empty, newest("discovered_day"))
  -- kazdy zo sektorov dostane aspon zaklad; najnovsie aj podrobnosti, kym sa zmestia do rozpoctu
  local count = math.min(#full, self.cfg.limits.mirror_max_sectors)
  local rows, bytes = {}, 0
  local function size(id, row) return sb2_storage.estimateJsonSize(row) + #id + 8 end
  for i = 1, count do
    rows[i] = self:row(full[i])
    local minimal = _minimal(rows[i])
    out["sc/" .. full[i]] = minimal
    bytes = bytes + size(full[i], minimal)
  end
  for i = 1, count do
    local minimal = out["sc/" .. full[i]]
    local compact = _compact(rows[i])
    local extra = size(full[i], compact) - size(full[i], minimal)
    if bytes + extra > MIRROR_BYTES then break end
    out["sc/" .. full[i]] = compact
    bytes = bytes + extra
  end
  for i = 1, math.min(#empty, MAX_EMPTY_MIRRORED) do out["sc/" .. empty[i]] = self:row(empty[i]) end
  if (#full > self.cfg.limits.mirror_max_sectors or #empty > MAX_EMPTY_MIRRORED) and not self.logged_mirror_cap then
    self.logged_mirror_cap = true
    _log(self, "more sectors than the mirror carries, older ones are left out (clients name them themselves)", "warn")
  end
  return out
end

-- Internal: id sektora z args { sector_id?, system_key?, station_id? }
local function _resolve(self, universe, args)
  local G = self.state.geometry
  if type(args.station_id) == "string" then
    for i = 1, #universe.known_stations do
      local rec = universe.known_stations[i]
      if rec.station_id == args.station_id then
        local id = sb2_sector_rules.stationSector(G, rec, self.cache)
        if id ~= nil then return id end
      end
    end
  end
  if args.system_key ~= nil then return sb2_sectors.sectorOfKey(G, args.system_key) end
  if type(args.sector_id) == "string" and sb2_sectors.parseId(args.sector_id) ~= nil then return args.sector_id end
  return nil
end

-- Public API (stable)
-- sb2.universe.sectorEnter { v, sector_id, system_key, uuid, player }: objavenie zdielane skupinkou,
-- prvy vyhrava (idempotentne). Vrati { ok, discovered, sector_id, name, sector }.
function Host:enter(universe, day, args)
  if not self:isEnabled() then return { ok = false, reason = "disabled" } end
  local id = type(args) == "table" and args.system_key ~= nil
    and sb2_sectors.sectorOfKey(self.state.geometry, args.system_key) or nil
  if id == nil then return { ok = false, reason = "bad_key" } end
  if args.sector_id ~= nil and args.sector_id ~= id then
    _log(self, "client sector " .. tostring(args.sector_id) .. " differs from host " .. id .. " for "
      .. tostring(args.system_key) .. " (mod versions differ?)", "warn")
  end
  if type(args.uuid) == "string" then self.last_system[args.uuid] = args.system_key end
  local discovered = false
  local e, why = sb2_sector_state.entry(self.state, self.names, self.cfg, id, true)
  if e == nil then
    if not self.logged_limit then
      self.logged_limit = true
      _log(self, "sector limit reached (" .. tostring(why) .. "), new empty sectors are not stored", "warn")
    end
    local name = sb2_sectors.displayName(self.state.sectors, self.state.geometry, self.names, id)
    return { ok = true, discovered = false, sector_id = id, name = name }
  end
  if e.discovered_day == nil then
    discovered = true
    e.discovered_day = day
    e.discovered_by = type(args.player) == "string" and _short(args.player) or "?"
    self.dirty = true
    _log(self, "sector " .. id .. " (" .. e.name .. ") discovered on day " .. day .. " by " .. e.discovered_by)
    _emit(self, { t = "sector.discovered", d = day, p = { name = _short(e.name), player = e.discovered_by },
      sub = { "sec:" .. id } })
  end
  return { ok = true, discovered = discovered, sector_id = id, name = e.name, sector = self:row(id) }
end

-- Public API (stable)
-- sb2.universe.sectorInfo { station_id?, system_key?, sector_id? } -> karta terminalu (9.2).
function Host:info(universe, faction_state, args)
  if not self:isEnabled() then return { ok = false, error = sb2_sector_host.ERR_UNAVAILABLE } end
  local id = _resolve(self, universe, type(args) == "table" and args or {})
  if id == nil then return { ok = false, error = "sector.error.noPosition" } end
  local G, sectors = self.state.geometry, self.state.sectors
  local e = sectors[id]
  local name = sb2_sectors.displayName(sectors, G, self.names, id)
  local row = self:row(id) or { n = name }
  row.n = name
  if e ~= nil then
    row.since = e.title_since
    if e.tend then row.tn, row.td = e.tend.n, e.tend.d else row.tn = 0 end
    for i = 1, #(e.share or {}) do
      if e.share[i][1] == e.owner then row.os = e.share[i][2] end
    end
  end
  local stations = {}
  for i = 1, #universe.known_stations do
    local rec = universe.known_stations[i]
    if #stations < MAX_SECTOR_STATIONS and sb2_sector_rules.stationSector(G, rec, self.cache) == id then
      stations[#stations + 1] = { id = rec.station_id,
        tier = (self.env.tier_of and self.env.tier_of(rec.station_id)) or rec.tier or 1,
        owner = sb2_faction_state.sphereOwnerAny(faction_state, rec.station_id, self.env.factions) }
    end
  end
  table.sort(stations, function(a, b) return a.id < b.id end)
  local neighbours = {}
  for _, n in ipairs(sb2_sectors.neighbours(G, id)) do
    local ne = sectors[n]
    if ne ~= nil then neighbours[#neighbours + 1] = { id = n, name = ne.name, title = ne.title, owner = ne.owner } end
  end
  local law = nil
  if e ~= nil and e.owner ~= nil and e.owner ~= "@co" and self.env.law ~= nil then
    local ok, res = pcall(self.env.law, e.owner)
    if ok then law = res else _log(self, "law summary failed: " .. tostring(res), "warn") end
  end
  return { ok = true, sector_id = id, sector = row, stations = stations, neighbours = neighbours,
    history = e and e.history or {}, law = law, owner_share = self.cfg.ownership.share,
    owner_min_stations = self.cfg.ownership.min_stations }
end

-- Internal
local function _median(list)
  table.sort(list)
  return list[math.floor((#list + 1) / 2)] or 0
end

-- Public API (stable): /sb2 sectors stats (9.6): stanice na sektor a vzdialenosti registrovanych stanic
function Host:stats(universe, T)
  local G = self.state.geometry
  local per, without, coords = {}, {}, {}
  for i = 1, #universe.known_stations do
    local rec = universe.known_stations[i]
    local id = sb2_sector_rules.stationSector(G, rec, self.cache)
    if id == nil then without[#without + 1] = rec.station_id
    else per[id] = (per[id] or 0) + 1 end
    if type(rec.world_coords) == "table" and #rec.world_coords >= 2 then coords[#coords + 1] = rec.world_coords end
  end
  local counts = {}
  for _, n in pairs(per) do counts[#counts + 1] = n end
  table.sort(counts)
  local lines = { T("sector.stats.sectors", #counts, sb2_util.count(self.state.sectors), G.cell) }
  if #counts > 0 then
    lines[#lines + 1] = T("sector.stats.perSector", counts[1], _median(counts), counts[#counts])
  end
  local dist = {}
  local limits = self.env.neighbour_limits or { neighbour = 2, route = 4 }
  local near, route = 0, 0
  for i = 1, #coords do
    for j = i + 1, #coords do
      local d = math.max(math.abs(coords[i][1] - coords[j][1]), math.abs(coords[i][2] - coords[j][2]))
      dist[#dist + 1] = d
      if d <= limits.neighbour then near = near + 1 end
      if d <= limits.route then route = route + 1 end
    end
  end
  if #dist > 0 then
    lines[#lines + 1] = T("sector.stats.distance", _median(dist), math.floor(100 * near / #dist + 0.5),
      limits.neighbour, math.floor(100 * route / #dist + 0.5), limits.route)
  end
  if #without > 0 then lines[#lines + 1] = T("sector.stats.without", #without, table.concat(without, ", ", 1, math.min(#without, 5))) end
  return table.concat(lines, "\n")
end

-- Public API (stable)
-- /sb2 sectors [stats]. args = { words, uuid, world (world id klienta) }. Vrati text.
function Host:command(universe, args, T)
  if not self:isEnabled() then return T(sb2_sector_host.ERR_UNAVAILABLE) end
  local word = args.words and args.words[1] or nil
  if word == "stats" then return self:stats(universe, T) end
  if word ~= nil then return T("sector.cmd.usage") end
  local key = args.uuid and self.last_system[args.uuid] or nil
  local x, y, z = string.match(tostring(args.world), "^CelestialWorld:(%-?%d+):(%-?%d+):(%-?%d+):")
  if x ~= nil then key = "system_" .. x .. "_" .. y .. "_" .. z end
  local id = key and sb2_sectors.sectorOfKey(self.state.geometry, key) or nil
  if id == nil then return T("sector.cmd.unknownPosition") end
  local i, j = sb2_sectors.parseId(id)
  local e = self.state.sectors[id]
  local name = sb2_sectors.displayName(self.state.sectors, self.state.geometry, self.names, id)
  local culture = e and e.culture or sb2_sectors.cultureOf(self.state.geometry, self.names, i, j)
  local row = self:row(id)
  local lines = { T("sector.cmd.where", id, name, culture),
    (row and row.t) and sb2_sector_view.titleText(row.t, T) or T("sector.unexplored") }
  local parts = {}
  for k = 1, #(row and row.sh or {}) do
    parts[k] = sb2_sector_view.factionName(row.sh[k][1], T, row.co) .. " "
      .. T("sector.pct", math.floor(row.sh[k][2] * 100 + 0.5))
  end
  if #parts > 0 then lines[#lines + 1] = table.concat(parts, " · ") end
  return table.concat(lines, "\n")
end

_G["sb2_sector_host"] = sb2_sector_host
return sb2_sector_host
