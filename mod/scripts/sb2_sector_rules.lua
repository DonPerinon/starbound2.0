-- mod/scripts/sb2_sector_rules.lua
-- Denny krok sektorov 3c (docs/named-sectors.md 6, 7): podiely, vlastnik s hysterezou, titul,
-- nebezpecenstvo (sb2_convoy_risk.compute), cenove tendencie, typicky tovar, historia, udalosti dennika.
-- Cisty modul. Praca je rozdelena na male jednotky (job.units), aby ju denny krok mohol krajat do 4 ms
-- rezov; stav sa meni az v poslednej (commit) jednotke, takze chyba uprostred necha vcerajsie hodnoty.
-- Used by: sb2_sector_host, testy
-- Performance: cold path (raz za den); O(stanice) + O(sektory so stanicami)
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
local sb2_faction_state = sb2_load("sb2_faction_state")
local sb2_convoy_risk = sb2_load("sb2_convoy_risk")
local sb2_sectors = sb2_load("sb2_sectors")
local sb2_sector_state = sb2_load("sb2_sector_state")

local sb2_sector_rules = {}

local BATCH = 8                 -- sektorov na jednu jednotku prace
local STATION_BATCH = 50        -- stanic na jednu jednotku zoskupenia
local EPS = 1e-9
local MIN_LEVEL = 0.05          -- dostupnost pri 0 by dala nekonecne napatie
local CO = "@co"

local R = sb2_util.require
local floor = math.floor

local function _round2(v) return floor(v * 100 + 0.5) / 100 end

-- Public API (stable): risk config sektorov: rovnaky model ako konvoje, bez zakladneho rizika
function sb2_sector_rules.riskConfig(escort_cfg)
  local r = {}
  for k, v in pairs(escort_cfg.risk) do r[k] = v end
  r.base_risk = 0
  return { risk = r }
end

-- Public API (stable): uroven 0..5 podla prahov
function sb2_sector_rules.dangerLevel(cfg, p)
  local levels = cfg.danger_levels
  for i = 1, #levels do
    if p <= levels[i] + EPS then return i - 1 end
  end
  return #levels
end

-- Public API (stable): id sektora stanice (cache = mapa station_id -> id | false)
function sb2_sector_rules.stationSector(G, rec, cache)
  local hit = cache and cache[rec.station_id]
  if hit ~= nil then return hit or nil end
  local x, y
  if type(rec.world_coords) == "table" and #rec.world_coords >= 2 then
    x, y = rec.world_coords[1], rec.world_coords[2]
  elseif rec.system_key ~= nil then
    local sx, sy = string.match(rec.system_key, "^system_(%-?%d+)_(%-?%d+)_%-?%d+$")
    x, y = tonumber(sx), tonumber(sy)
  end
  local id = (type(x) == "number" and type(y) == "number") and sb2_sectors.sectorOf(G, x, y) or nil
  if cache then cache[rec.station_id] = id or false end
  return id
end

local function _systemKey(rec)
  if rec.system_key then return rec.system_key end
  if type(rec.world_coords) == "table" and #rec.world_coords >= 3 then return sb2_station.systemKey(rec.world_coords) end
  return nil
end

-- Internal: zoradeny zoznam { { id, value } } zostupne (pri remize podla id)
local function _ranked(map, total)
  local list = {}
  for id, v in pairs(map) do list[#list + 1] = { id, _round2(v / total) } end
  table.sort(list, function(a, b)
    if a[2] ~= b[2] then return a[2] > b[2] end
    return a[1] < b[1]
  end)
  return list
end

-- Internal: podiely, pocty a sfery jedneho sektora
local function _stats(job, recs)
  local fs, fcfg = job.faction_state, job.factions
  local total, own_w, own_n, pres, spheres, systems, ids = 0, {}, {}, {}, {}, {}, {}
  for i = 1, #recs do
    local rec = recs[i]
    local sid = rec.station_id
    local w = (job.tier_of and job.tier_of(sid)) or rec.tier or 1
    total = total + w
    ids[i] = sid
    local owner = sb2_faction_state.sphereOwnerAny(fs, sid, fcfg)
    if owner ~= nil then
      own_w[owner] = (own_w[owner] or 0) + w
      own_n[owner] = (own_n[owner] or 0) + 1
      spheres[owner] = true
    end
    local row = fs.influence[sid]
    if row ~= nil then
      for f, v in pairs(row) do
        if v > 0 then pres[f] = (pres[f] or 0) + v * w end
      end
    end
    local sys = _systemKey(rec)
    if sys ~= nil then systems[sys] = true end
  end
  return { recs = recs, n = #recs, total = total, share_w = own_w, count = own_n, spheres = spheres,
    systems = systems, share = _ranked(own_w, total), presence = _ranked(pres, total), ids = ids }
end

local function _shareOf(st, f)
  return f ~= nil and (st.share_w[f] or 0) / st.total or 0
end

-- Internal: dve mocnosti s presence >= contested_min a rozdielom < contested_margin
local function _isContested(cfg, st)
  local a, b = st.presence[1], st.presence[2]
  local t = cfg.titles
  return a ~= nil and b ~= nil and a[2] >= t.contested_min - EPS and b[2] >= t.contested_min - EPS
    and a[2] - b[2] < t.contested_margin - EPS
end

-- Public API (stable)
-- Vlastnik s hysterezou (6.2). entry sa NEmeni; vrati { owner, owner_since, owner_cand, owner_cand_days,
-- loss_days, changed = bool, from }.
function sb2_sector_rules.ownerStep(cfg, entry, st, day, company_owns)
  local o = cfg.ownership
  local old = entry.owner
  local out = { owner = old, owner_since = entry.owner_since, owner_cand = nil, owner_cand_days = 0,
    loss_days = 0, changed = false, from = old }
  local function set(owner)
    out.owner, out.owner_since, out.changed = owner, owner ~= nil and day or nil, owner ~= old
  end
  if company_owns then
    if old ~= CO then set(CO) end
    return out
  end
  if old == CO then  -- firma kvadrant stratila: NPC pravidlo od nuly
    set(nil)
    old = nil
    out.changed = true
    out.from = CO
  end
  if st == nil then return out end
  if old ~= nil and out.owner == old then
    if (st.count[old] or 0) < o.min_stations or _shareOf(st, old) < o.share_loss - EPS then
      out.loss_days = (entry.loss_days or 0) + 1
      if out.loss_days >= o.days then set(nil); out.loss_days = 0 end
    end
  end
  local cand = nil
  for i = 1, #st.share do
    local f = st.share[i][1]
    if f ~= CO and f ~= out.owner and (st.count[f] or 0) >= o.min_stations and _shareOf(st, f) >= o.share - EPS then
      cand = f
      break
    end
  end
  if cand ~= nil then
    local days = (entry.owner_cand == cand and entry.owner_cand_days or 0) + 1
    if days >= o.days then
      set(cand)
      out.loss_days = 0
    else
      out.owner_cand, out.owner_cand_days = cand, days
    end
  end
  return out
end

local function _atWar(fs, fcfg, a, b)
  local fa, fb = fs.factions[a], fs.factions[b]
  if fa == nil or fb == nil then return false end
  if not (sb2_faction_state.isActive(fs, a, fcfg) and sb2_faction_state.isActive(fs, b, fcfg)) then return false end
  return fa.at_war_with == b or fb.at_war_with == a
end

-- Internal: vojny, ktore zasahuju sektor alebo susedov -> { { f, at } }
local function _wars(job, id, st)
  local fs, fcfg = job.faction_state, job.factions
  local present = {}
  local function add(s) if s ~= nil then for f in pairs(s.spheres) do present[f] = true end end end
  add(st)
  for _, n in ipairs(sb2_sectors.neighbours(job.geometry, id)) do add(job.stats[n]) end
  local out, seen = {}, {}
  for _, a in ipairs(sb2_util.sortedKeys(present)) do
    local f = fs.factions[a]
    local b = f and f.at_war_with or nil
    if b == nil then
      for other, o in pairs(fs.factions) do
        if o.at_war_with == a and (b == nil or other < b) then b = other end
      end
    end
    if b ~= nil and _atWar(fs, fcfg, a, b) then
      local key = a < b and (a .. "|" .. b) or (b .. "|" .. a)
      if not seen[key] then
        seen[key] = true
        out[#out + 1] = a < b and { f = a, at = b } or { f = b, at = a }
      end
    end
  end
  return out
end

-- Public API (stable): nebezpecenstvo sektora -> uroven, dovody top 3 { { k, id, p } }
function sb2_sector_rules.danger(job, id, st)
  local blocked = {}
  for _, ev in ipairs(job.blockades) do
    if st.systems[ev.regional_key] then blocked[#blocked + 1] = ev.faction end
  end
  table.sort(blocked)
  local gangs = job.gang_sources and job.gang_sources(id, job.day) or {}
  local risk = sb2_convoy_risk.compute(job.risk_cfg, { blocked_by = blocked[1], war = _wars(job, id, st),
    gangs = gangs })
  if risk == nil then return 0, {}, gangs end
  local src = {}
  for i = 1, #risk.src do
    local s = risk.src[i]
    local who = s.f or s.id or ""
    if s.k == "war" and s.at ~= nil then who = tostring(s.f) .. "|" .. tostring(s.at) end
    src[i] = { s.k, who, _round2(s.p) }
  end
  table.sort(src, function(a, b)
    if a[3] ~= b[3] then return a[3] > b[3] end
    return (a[1] .. a[2]) < (b[1] .. b[2])
  end)
  while #src > 3 do src[#src] = nil end
  return sb2_sector_rules.dangerLevel(job.cfg, risk.p), src, gangs
end

-- Public API (stable): cenove tendencie z cerstvych snapshotov
function sb2_sector_rules.tendencies(job, st)
  local td = job.cfg.tendencies
  local sum, cnt, n, latest, exports = {}, {}, 0, nil, {}
  for i = 1, st.n do
    local rec = st.recs[i]
    for _, c in ipairs(rec.exports or {}) do exports[c] = true end
    local d = rec.supply_day or rec.snapshot_day
    if d ~= nil and d >= job.day - td.stale_days and type(rec.category_snapshot) == "table" then
      n = n + 1
      latest = math.max(latest or d, d)
      for category, level in pairs(rec.category_snapshot) do
        if type(level) == "number" then
          sum[category] = (sum[category] or 0) + (1 / math.max(level, MIN_LEVEL) - 1)
          cnt[category] = (cnt[category] or 0) + 1
        end
      end
    end
  end
  local list = {}
  for category, s in pairs(sum) do list[#list + 1] = { category, _round2(s / cnt[category]) } end
  table.sort(list, function(a, b)
    if a[2] ~= b[2] then return a[2] < b[2] end
    return a[1] < b[1]
  end)
  local blockade = nil
  for _, ev in ipairs(job.blockades) do
    if st.systems[ev.regional_key] and (blockade == nil or ev.faction < blockade) then blockade = ev.faction end
  end
  local cheap, dear = {}, {}
  for i = 1, #list do
    if list[i][2] < -td.min - EPS and #cheap < td.count then
      cheap[#cheap + 1] = { list[i][1], list[i][2], exports[list[i][1]] and "export" or "" }
    end
  end
  for i = #list, 1, -1 do
    if list[i][2] > td.min + EPS and #dear < td.count then
      dear[#dear + 1] = { list[i][1], list[i][2], blockade and ("blockade_" .. blockade) or "" }
    end
  end
  return { cheap = cheap, dear = dear, n = n, d = latest }
end

-- Internal: typicky tovar = kategorie, ktore exportuje najviac stanic
local function _goods(cfg, st)
  local count = {}
  for i = 1, st.n do
    for _, c in ipairs(st.recs[i].exports or {}) do count[c] = (count[c] or 0) + 1 end
  end
  local list = sb2_util.sortedKeys(count)
  table.sort(list, function(a, b)
    if count[a] ~= count[b] then return count[a] > count[b] end
    return a < b
  end)
  while #list > cfg.goods_count do list[#list] = nil end
  return list
end

-- Public API (stable)
-- Kandidat titulu (6.2) ako spec "<id>|<param>". owners = mapa sektor -> novy vlastnik.
function sb2_sector_rules.titleSpec(job, id, st, owners)
  local cfg = job.cfg
  local t = cfg.titles
  local fs, fcfg = job.faction_state, job.factions
  local owner = owners[id]
  local npc = owner ~= nil and owner ~= CO
  local neighbours = sb2_sectors.neighbours(job.geometry, id)
  local function front()
    for _, n in ipairs(neighbours) do
      local o = owners[n]
      if o ~= nil and o ~= CO and _atWar(fs, fcfg, owner, o) then return true end
    end
    if st ~= nil then
      for f in pairs(st.spheres) do
        if f ~= CO and f ~= owner and _atWar(fs, fcfg, owner, f) then return true end
      end
    end
    return false
  end
  local function frontier()
    for _, n in ipairs(neighbours) do
      local s = job.stats[n]
      local o = owners[n]
      if o ~= nil and o ~= owner then return true end
      if o == nil and s ~= nil and _isContested(cfg, s) then return true end
    end
    return false
  end
  local strongest = nil
  for _, g in ipairs(job.gangs[id] or {}) do
    if g.strength >= t.lawless_gang_strength and (strongest == nil or g.strength > strongest.strength) then strongest = g end
  end
  local leader = nil
  if st ~= nil then
    for i = 1, #st.presence do
      if st.presence[i][1] ~= CO then leader = st.presence[i]; break end
    end
  end
  for i = 1, #t.order do
    local rule = t.order[i]
    if rule == "company" and owner == CO then return "company|" .. tostring(job.company_name or "")
    elseif rule == "front" and npc and front() then return "front|" .. owner
    elseif rule == "frontier" and npc and frontier() then return "frontier|" .. owner
    elseif rule == "core" and npc then return "core|" .. owner
    elseif rule == "contested" and owner == nil and st ~= nil and _isContested(cfg, st) then return "contested"
    elseif rule == "lawless" and owner == nil and strongest ~= nil then
      return "lawless|" .. (strongest.known and tostring(strongest.id) or "?")
    elseif rule == "sphere" and owner == nil and leader ~= nil and leader[2] >= t.sphere_threshold - EPS then
      return "sphere|" .. leader[1]
    elseif rule == "wild" then return "wild" end
  end
  return "wild"
end

-- Internal: zapis do historie (kruh)
local function _history(entry, cfg, row)
  entry.history = entry.history or {}
  entry.history[#entry.history + 1] = row
  while #entry.history > cfg.limits.history do table.remove(entry.history, 1) end
  return row
end

-- Internal: udalost pre hosta; `hist` = riadok historie, ktoremu host doplni n
local function _event(job, t, id, p, causes, note, hist)
  local s = t == "sector.owner_changed" and 3 or nil
  if s == nil then
    if job.event_count >= job.cfg.limits.max_sector_events_per_day then return end
    job.event_count = job.event_count + 1
  end
  job.events[#job.events + 1] = { t = t, d = job.day, p = p, sub = { "sec:" .. id }, causes = causes,
    note = note, hist = hist }
end

-- Internal: suhrnne cisla sektora (zobrazenie)
local function _summary(e, st, res, day)
  local function top(list)
    local out = {}
    for i = 1, math.min(3, #list) do out[i] = list[i] end
    return out
  end
  e.share, e.presence = top(st.share), top(st.presence)
  e.stations, e.danger, e.danger_src, e.tend, e.goods = st.n, res.danger, res.danger_src, res.tend, res.goods
  e.upd = day
end

-- Internal: aplikacia jedneho sektora do stavu (commit)
local function _commit(job, id)
  local cfg, res = job.cfg, job.res[id]
  local e = job.state.sectors[id]
  local st = job.stats[id]
  local name = e.name
  if job.peek then  -- registracia stanice: iba suhrn a prvy titul, ziadna hysterezia ani udalosti
    if st ~= nil then
      if e.title == nil then e.title, e.title_since = res.title, job.day end
      _summary(e, st, res, job.day)
    end
    return
  end
  local o = res.owner
  local changed_owner = o.changed
  if changed_owner then
    local hist = _history(e, cfg, { d = job.day, k = "owner", from = o.from or "none", to = o.owner or "none" })
    local causes = {}
    for i = 1, st and math.min(3, st.n) or 0 do causes[#causes + 1] = "st:" .. st.ids[i] .. ":sphere" end
    for _, ev in ipairs(job.blockades) do
      if st and st.systems[ev.regional_key] then causes[#causes + 1] = "fac:" .. ev.faction .. ":blk" end
    end
    _event(job, "sector.owner_changed", id, { name = name, newowner = o.owner or "none", old = o.from or "none",
      share = floor(100 * _shareOf(st or { share_w = {}, total = 1 }, o.owner or o.from) + 0.5) },
      causes, "sec:" .. id .. ":owner", hist)
  end
  e.owner, e.owner_since, e.owner_cand, e.owner_cand_days = o.owner, o.owner_since, o.owner_cand,
    o.owner_cand_days > 0 and o.owner_cand_days or nil
  e.loss_days = o.loss_days > 0 and o.loss_days or nil
  -- titul s hysterezou; novy sektor dostane prvy titul hned a bez udalosti
  local cand = res.title
  if e.title == nil then
    e.title, e.title_since = cand, job.day
  elseif cand == e.title then
    e.title_cand, e.title_cand_days = nil, nil
  else
    local days = (e.title_cand == cand and e.title_cand_days or 0) + 1
    -- firma meni titul hned s vlastnictvom
    if days >= cfg.titles.days or (changed_owner and (o.owner == CO or o.from == CO)) then
      local prev = e.title
      e.title, e.title_since, e.title_cand, e.title_cand_days = cand, job.day, nil, nil
      local hist = _history(e, cfg, { d = job.day, k = "title", from = prev, to = cand })
      if e.title_pending == nil then e.title_pending = prev end
      res.title_hist = hist
    else
      e.title_cand, e.title_cand_days = cand, days
    end
  end
  -- pri dobiehani dni sa zmeny titulu zlucia do jednej udalosti v poslednom dni (7.4)
  if job.last and e.title_pending ~= nil then
    if e.title_pending ~= e.title then
      local causes = { "sec:" .. id .. ":owner" }
      local kind, f = string.match(e.title, "^([^|]+)|?(.*)$")
      if kind == "front" then
        for other, fs in pairs(job.faction_state.factions) do
          if fs.at_war_with == f then
            causes[#causes + 1] = "war:" .. (other < f and (other .. "|" .. f) or (f .. "|" .. other))
          end
        end
        table.sort(causes)
      end
      _event(job, "sector.title_changed", id, { name = name, prev = e.title_pending, to = e.title },
        causes, "sec:" .. id .. ":title", res.title_hist)
    end
    e.title_pending = nil
  end
  -- nebezpecenstvo a suhrny
  if st ~= nil then
    if res.danger >= 4 and (e.danger or 0) < 4 and e.danger ~= nil then
      local main = res.danger_src[1]
      _event(job, "sector.danger_rose", id, { name = name, new = res.danger, src = main and main[1] or "base" },
        main and main[1] == "blockade" and { "fac:" .. main[2] .. ":blk" } or nil)
    end
    _summary(e, st, res, job.day)
  end
end

-- Public API (stable)
-- Pripravi job denneho kroku. args = { state, universe, faction_state, day, cfg, factions, names,
-- risk_cfg (sb2_sector_rules.riskConfig), last = bool (posledny den okna), cache (station_id -> sektor),
-- company_sectors = { [id] = true }, company_name, gang_sources(id, day) -> { { id, strength, raid_chance,
-- vendetta, known } }, tier_of(station_id), peek = bool (registracia: bez hysterezie, vlastnika a udalosti) }.
-- job.units = zoznam funkcii v poradi; po poslednej su v job.events udalosti pre dennik.
function sb2_sector_rules.newDayJob(args)
  R(type(args) == "table" and type(args.state) == "table" and type(args.universe) == "table"
    and type(args.faction_state) == "table" and type(args.cfg) == "table" and type(args.day) == "number",
    "sector day: state, universe, faction_state, cfg and day required")
  local job = { state = args.state, universe = args.universe, faction_state = args.faction_state, day = args.day,
    cfg = args.cfg, factions = args.factions, names = args.names, risk_cfg = args.risk_cfg,
    geometry = args.state.geometry, last = args.last ~= false, gang_sources = args.gang_sources,
    company_name = args.company_name, tier_of = args.tier_of, peek = args.peek == true, events = {}, event_count = 0,
    groups = {}, stats = {}, res = {}, gangs = {}, ids = {} }
  local company = args.company_sectors or {}
  local cache = args.cache or {}
  local units = {}
  job.units = units
  local function more(fn) units[#units + 1] = fn end
  local stations = args.universe.known_stations
  local owners = {}
  local function planSectors()
    job.blockades = sb2_faction_state.activeEvents(job.faction_state, job.day, "blockade")
    local ids = {}
    for id in pairs(job.groups) do ids[id] = true end
    for id, e in pairs(job.state.sectors) do
      if ids[id] or e.owner ~= nil or company[id] then ids[id] = true end
    end
    for id in pairs(company) do ids[id] = true end
    job.ids = sb2_util.sortedKeys(ids)
    for id, e in pairs(job.state.sectors) do owners[id] = e.owner end
    local plan = {}
    local function batched(fn)
      for a = 1, #job.ids, BATCH do
        plan[#plan + 1] = function()
          for k = a, math.min(#job.ids, a + BATCH - 1) do fn(job.ids[k]) end
        end
      end
    end
    batched(function(id)
      local recs = job.groups[id]
      if recs ~= nil then job.stats[id] = _stats(job, recs) end
    end)
    batched(function(id)
      local e, why = sb2_sector_state.entry(job.state, job.names, job.cfg, id, true, job.groups[id] ~= nil)
      R(e ~= nil, "sector day: cannot create " .. id .. " (" .. tostring(why) .. ")")
      if job.peek then
        job.res[id] = { owner = { owner = e.owner, changed = false } }
      else
        job.res[id] = { owner = sb2_sector_rules.ownerStep(job.cfg, e, job.stats[id], job.day, company[id] == true) }
      end
      owners[id] = job.res[id].owner.owner
    end)
    batched(function(id)
      local st, res = job.stats[id], job.res[id]
      if st ~= nil then
        res.danger, res.danger_src, job.gangs[id] = sb2_sector_rules.danger(job, id, st)
        res.tend = sb2_sector_rules.tendencies(job, st)
        res.goods = _goods(job.cfg, st)
      end
    end)
    batched(function(id) job.res[id].title = sb2_sector_rules.titleSpec(job, id, job.stats[id], owners) end)
    -- commit je vsetko alebo nic: chyba v jednom sektore vrati vsetky zaznamy dna a zahodi udalosti dna
    -- (krok 3c potom zaloguje chybu a sektory ostanu na vcerajsich hodnotach, ziadny polovicny den)
    plan[#plan + 1] = function()
      local saved = {}
      for i = 1, #job.ids do
        local id = job.ids[i]
        saved[id] = sb2_util.deepCopy(job.state.sectors[id])
      end
      local ok, err = pcall(function()
        for i = 1, #job.ids do _commit(job, job.ids[i]) end
      end)
      if not ok then
        for id, e in pairs(saved) do job.state.sectors[id] = e end
        job.events, job.event_count = {}, 0
        error("sector commit of day " .. tostring(job.day) .. " rolled back: " .. tostring(err), 0)
      end
    end
    for i = 1, #plan do more(plan[i]) end
  end
  for a = 1, math.max(1, #stations), STATION_BATCH do
    more(function()
      for k = a, math.min(#stations, a + STATION_BATCH - 1) do
        local rec = stations[k]
        local id = sb2_sector_rules.stationSector(job.geometry, rec, cache)
        if id ~= nil then
          local g = job.groups[id]
          if g == nil then g = {}; job.groups[id] = g end
          g[#g + 1] = rec
        end
      end
    end)
  end
  more(planSectors)  -- doplni dalsie jednotky na koniec zoznamu
  return job
end

-- Public API (stable): cely job naraz (testy, registracia stanice); vrati udalosti
function sb2_sector_rules.run(args)
  local job = sb2_sector_rules.newDayJob(args)
  local i = 1
  while i <= #job.units do
    job.units[i]()
    i = i + 1
  end
  return job.events, job
end

_G["sb2_sector_rules"] = sb2_sector_rules
return sb2_sector_rules
