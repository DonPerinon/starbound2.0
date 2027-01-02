-- mod/scripts/sb2_fleet_host.lua
-- Flotila firmy, faza P2 (docs/player-power.md 9, 10, 12, 15): stav `sb2_power_fleet`, nakup a predaj lodi na
-- lodenici, zaloha podla urovne mocnosti, posadka (pool staníc, mzda, dezercia), dostojnici s rolami, udrzba
-- z pokladnice (riadky knihy s idempotentnym ref), strategicke rozkazy (eskorta, hliadka, preprava, straz,
-- blokada, navrat) s dennym deterministickym vyhodnotenim a citatelnymi dovodmi, nasledky (poskodenie, strata,
-- vrak, skusenost), ucinky na svet (kryt konvojov, zabraneny napad gangu, preprava tovaru, straz stanice,
-- blokada frakcie s krivdou a vojnou), hlasenia a radio (zrkadlo `fr`).
-- NIE JE to RTS: lod dostane rozkaz na dni, vysledok pocita galaxia.
-- Modul patri mocnosti (sb2_power_host ho vytvori a vola v krokoch 2c / 3b); firma, uzemie, krivda a vojna
-- idu cez `power` (verejne metody fleet* v sb2_power_host). Ziadne engine API (vsetko injectovane).
-- Used by: sb2_power_host, testy
-- Performance: denny krok O(rozkazy <= 20 x (zdroje + lode)) + O(lode), sprava O(lode + stanice)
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
local sb2_prng = sb2_load("sb2_prng")
local sb2_station = sb2_load("sb2_station")
local sb2_chains = sb2_load("sb2_chains")
local sb2_faction_state = sb2_load("sb2_faction_state")
local sb2_convoy_risk = sb2_load("sb2_convoy_risk")
local sb2_power_rules = sb2_load("sb2_power_rules")
local sb2_fleet_config = sb2_load("sb2_fleet_config")
local sb2_fleet_state = sb2_load("sb2_fleet_state")
local sb2_fleet_orders = sb2_load("sb2_fleet_orders")

local sb2_fleet_host = {}
local Host = {}
Host.__index = Host

local PROTOCOL = 1
local CO = sb2_faction_state.POWER_ID
sb2_fleet_host.ACTIONS = { sell = true, repair = true, crew = true, officer = true, reserve = true, activate = true }

local function _log(self, msg, level) self.env.log("[SB2_FLEET] " .. msg, level or "info") end
local function _pct(v) return math.floor(v * 100 + 0.5) end
local function _short(s) return sb2_util.truncateUtf8(tostring(s), 32) end

-- Public API (stable)
-- env = { inner = load/save(key), cfg = sb2_fleet.config, power_cfg = sb2_power.config, factions = sb2_factions.config,
--         log = fn(msg, level), power = sb2_power_host instance (uzemie, krivda, vojna, dennik),
--         chain_rules (volitelne, lodenica podla roly), categories = sledovane kategorie (blokada, preprava),
--         risk_cfg (volitelne; inak sb2_escort.config) }
function sb2_fleet_host.new(env)
  sb2_util.require(type(env) == "table" and type(env.inner) == "table" and type(env.inner.load) == "function"
    and type(env.inner.save) == "function", "fleet host: env.inner needs load/save")
  sb2_util.require(type(env.log) == "function", "fleet host: env.log must be a function")
  sb2_util.require(type(env.power_cfg) == "table" and type(env.factions) == "table", "fleet host: power_cfg and factions required")
  local tier_ids = {}
  for i, t in ipairs(env.power_cfg.tiers) do tier_ids[i] = t.id end
  sb2_fleet_config.validate(env.cfg, tier_ids)
  local risk_cfg = env.risk_cfg or sb2_convoy_risk.loadConfig()
  return setmetatable({ env = env, cfg = env.cfg, tier_ids = tier_ids, risk_cfg = risk_cfg, state = nil,
    disabled = nil, dirty = false, members = {}, emitted = { day = -1, n = 0 } }, Host)
end

local function _disable(self, why)
  if self.disabled == nil then _log(self, "P2 fleet disabled this session: " .. why, "error") end
  self.disabled = why
  self.dirty = false
end

-- Public API (stable): true / false (vypnuta, ulozeny stav sa neprepise)
function Host:init()
  if not self.cfg.enabled then
    self.disabled = "disabled in config"
    _log(self, "disabled in sb2_fleet.config")
    return false
  end
  local ok, res = pcall(function()
    local raw = self.env.inner.load(sb2_fleet_state.KEY)
    if raw == nil then return sb2_fleet_state.new(nil) end
    if sb2_fleet_state.needsMigration(raw) then
      local from = raw.schema_version
      local bak = sb2_fleet_state.backupKey(from)
      self.env.inner.save(bak, raw)
      local back = self.env.inner.load(bak)
      sb2_util.require(type(back) == "table" and back.schema_version == from,
        "backup '" .. bak .. "' could not be verified, migration aborted")
      sb2_fleet_state.migrate(raw)
      self.dirty = true
      _log(self, "state migrated from schema " .. from .. " to " .. tostring(raw.schema_version) .. ", backup in '" .. bak .. "'")
    end
    sb2_fleet_state.validate(raw)
    return raw
  end)
  if not ok then
    _disable(self, "cannot load '" .. sb2_fleet_state.KEY .. "', the stored state is left untouched: " .. tostring(res))
    return false
  end
  self.state = res
  _log(self, "running, " .. sb2_util.count(self.state.ships) .. " ship(s), " .. sb2_util.count(self.state.orders) .. " order(s)")
  return true
end

function Host:isEnabled() return self.state ~= nil and self.disabled == nil end

-- Public API (stable): vypne flotilu po chybe v kroku (volajuci chybu chytil); stav v pamati sa uz neulozi
function Host:fail(why) _disable(self, why) end

-- ---------------------------------------------------------------------------------------------
-- pomocne
-- ---------------------------------------------------------------------------------------------

local function _known(universe)
  local set = {}
  for i = 1, #universe.known_stations do set[universe.known_stations[i].station_id] = universe.known_stations[i] end
  return set
end

local function _coords(rec) return rec and rec.world_coords or nil end

local function _dist(a, b)
  if type(a) ~= "table" or type(b) ~= "table" then return math.huge end
  return sb2_power_rules.dist(a, b)
end

local function _systemKey(rec)
  local sys = rec.system_key
  if sys == nil and type(rec.world_coords) == "table" and #rec.world_coords >= 3 then sys = sb2_station.systemKey(rec.world_coords) end
  return sys
end

local function _stationName(rec, sid) return sb2_util.truncateUtf8(tostring(rec and rec.display_name or sid), 40) end

local function _pstate(self) return self.env.power.state end

local function _tierOfStation(self, sid)
  return _pstate(self).tiers_known[sid] or self.env.power_cfg.station.default_tier
end

local function _tierIndex(self, id) return sb2_fleet_config.tierIndex(self.tier_ids, id) or 1 end

local function _companyTier(self) return _pstate(self).tier or self.tier_ids[1] end

local function _cap(self) return self.cfg.slots[_companyTier(self)] or 0 end

local function _used(self, except)
  local used = 0
  for id, s in pairs(self.state.ships) do
    if s.status ~= "reserve" and id ~= except then used = used + (self.cfg.types[s.type] and self.cfg.types[s.type].slot or 1) end
  end
  return used
end

local function _owned(self, sid)
  local st = _pstate(self).stations[sid]
  return st ~= nil and st.owned_since ~= nil
end

local function _quadrant(self, rec)
  local power = self.env.power
  if power.env.sector_of ~= nil then return power.env.sector_of(rec) end
  return sb2_power_rules.quadrantOf(self.env.power_cfg, rec.world_coords)
end

local function _ships(self, ids)
  local out = {}
  for _, id in ipairs(ids) do
    local s = self.state.ships[id]
    if s ~= nil then
      s.id = id
      out[#out + 1] = s
    end
  end
  return out
end

-- Internal: hlasenie do kruhu (kluc + parametre; text sklada klient). Parameter { k = kluc } sa prelozi.
local function _report(self, day, key, params, sev, ref)
  local st = self.state
  st.report_seq = st.report_seq + 1
  st.reports[#st.reports + 1] = { n = st.report_seq, d = day, k = key, p = params or {}, s = sev or 1, ref = ref }
  while #st.reports > self.cfg.limits.reports do table.remove(st.reports, 1) end
  self.dirty = true
end

-- Internal: dennik cez mocnost (strop za den; s >= 2 vzdy)
local function _emit(self, draft, severity)
  if self.emitted.day ~= draft.d then self.emitted = { day = draft.d, n = 0 } end
  if severity < 2 and self.emitted.n >= self.cfg.limits.max_events_per_day then return end
  self.emitted.n = self.emitted.n + 1
  self.env.power:fleetEmit(draft, severity)
end

local function _company(self) return self.env.power.company_name or "?" end

local function _typeKey(t) return { k = "fleet.type." .. tostring(t) } end
local function _orderKey(t) return { k = "fleet.order." .. tostring(t) } end

-- Internal: lodenica (9.2): rola huta / tovaren alebo tier >= min_tier
local function _shipyard(self, rec)
  if rec == nil then return false end
  if _tierOfStation(self, rec.station_id) >= self.cfg.shipyard.min_tier then return true end
  if self.env.chain_rules ~= nil and type(rec.exports) == "table" then
    local role = sb2_chains.roleOf(rec.exports, self.env.chain_rules)
    for _, r in ipairs(self.cfg.shipyard.roles) do
      if r == role then return true end
    end
  end
  return false
end

-- Internal: frakcia vo vojne s firmou vlastni sferu stanice? -> id alebo nil
local function _hostileOwner(self, fs, sid)
  local owner = sb2_faction_state.sphereOwner(fs, sid, self.env.factions)
  local st = owner and _pstate(self).stance[owner] or nil
  if st ~= nil and st.war ~= nil then return owner end
  return nil
end

-- Public API (stable)
-- Cena lode na stanici (9.2): zaklad x kovy (inverzna dostupnost kategorie kovov, orezane) x vlastna stanica.
-- Vrati px, { metal = nasobok, own = nasobok }. Reputacny nasobok vlastnika nie je (odchylka P2).
function Host:price(type_id, rec)
  local t = self.cfg.types[type_id]
  local sy = self.cfg.shipyard
  local avail = rec and type(rec.category_snapshot) == "table" and rec.category_snapshot[sy.metal_category] or nil
  local metal = 1
  if type(avail) == "number" and avail > 0 then
    metal = sb2_util.clamp(1 - sy.metal_weight + sy.metal_weight / math.max(avail, 0.1), sy.price_min, sy.price_max)
  end
  local own = (rec and _owned(self, rec.station_id)) and sy.own_mult or 1
  return math.floor(t.price * metal * own + 0.5), { metal = metal, own = own }
end

-- Internal: pool posadky na stanici (9.4), lazy obnova
local function _pool(self, sid, day)
  local tier = _tierOfStation(self, sid)
  local max = tier * self.cfg.crew.pool_per_tier
  local p = self.state.crew_pool[sid]
  if p == nil then
    p = { d = day, n = max }
    self.state.crew_pool[sid] = p
    self.dirty = true  -- novy zaznam (aj z citania `list`) sa musi ulozit
  elseif day > p.d then
    p.n = math.min(max, p.n + tier * self.cfg.crew.regen_per_tier * (day - p.d))
    p.d = day
    self.dirty = true
  end
  return p
end

-- Internal: odstrani lod z rozkazu; prazdny rozkaz zmizne (do historie). Lod ostane v poslednej polohe.
local function _leaveOrder(self, ship_id, day, why)
  local s = self.state.ships[ship_id]
  if s == nil or s.order == nil then return end
  local o = self.state.orders[s.order]
  local oid = s.order
  s.order = nil
  if s.status == "order" then s.status = "idle" end
  if o == nil then return end
  local keep = {}
  for _, id in ipairs(o.ships) do if id ~= ship_id then keep[#keep + 1] = id end end
  o.ships = keep
  if #keep == 0 then
    self.state.orders[oid] = nil
    local h = self.state.order_history
    h[#h + 1] = { id = oid, type = o.type, d = day, result = why or "ended", odds = o.preview and
      { o.preview.ok, o.preview.damaged, o.preview.lost } or nil }
    while #h > self.cfg.limits.order_history do table.remove(h, 1) end
  end
  self.dirty = true
end

local function _endOrder(self, oid, day, why, final_location)
  local o = self.state.orders[oid]
  if o == nil then return end
  local ids = {}
  for i, id in ipairs(o.ships) do ids[i] = id end
  for _, id in ipairs(ids) do
    local s = self.state.ships[id]
    if s ~= nil and final_location ~= nil then s.location = final_location end
    _leaveOrder(self, id, day, why)
  end
end

local function _oref(self, op_id, base)
  local ref = base .. ":" .. tostring(op_id)
  if #ref > 96 then ref = "op:" .. sb2_util.truncateUtf8(tostring(op_id), 90) end
  return ref
end

-- Internal: ref riadku knihy viazany na firmu flotily. Cisla lodi (`sh_<n>`) a admin poradie zacinaju po zmene
-- firmy od 1, ale `host_refs` knihy zrusenie a nove zalozenie firmy prezije: bez id firmy by predaj / salvage
-- novej lode s rovnakym cislom narazil na stary ref (duplicate = nic sa nezauctuje).
local function _coRef(self, base)
  return "c:" .. sb2_util.truncateUtf8(tostring(self.state.company_id or "-"), 24) .. ":" .. base
end

-- Internal: vysledok zapisu do knihy -> true | false, dovod. `duplicate` (ref uz bol zauctovany, nic nepribudlo)
-- a `ref_conflict` nie su uspech: volajuci nesmie tvrdit, ze peniaze prisli.
local function _booked(ok, err, note)
  if ok and note ~= "duplicate" and err ~= "duplicate" then return true end
  if ok then return false, "duplicate" end
  return false, err or "failed"
end

local function _remember(self, op_id, reply)
  local ring = self.state.op_ring
  ring[#ring + 1] = { op_id, reply }
  while #ring > self.cfg.limits.op_ring do table.remove(ring, 1) end
end

local function _replay(self, op_id)
  for i = 1, #self.state.op_ring do
    if self.state.op_ring[i][1] == op_id then return self.state.op_ring[i][2] end
  end
  return nil
end

-- ---------------------------------------------------------------------------------------------
-- zdroje hrozby a nahlad (10.2)
-- ---------------------------------------------------------------------------------------------

-- Internal: oblast rozkazu -> mnozina staníc (zdroje) a stanica miesta
local function _area(self, order, known)
  local dist = self.env.factions.thresholds.neighbour_distance
  local set, core = {}, {}
  if order.type == "patrol" then
    for sid, rec in pairs(known) do
      if _quadrant(self, rec) == order.quadrant then set[sid] = true end
    end
    return set
  end
  if order.from ~= nil then core[#core + 1] = order.from end
  if order.to ~= nil then core[#core + 1] = order.to end
  if order.target ~= nil then core[#core + 1] = order.target end
  for _, c in ipairs(core) do
    if known[c] ~= nil then
      set[c] = true
      for sid, rec in pairs(known) do
        if _dist(_coords(rec), _coords(known[c])) <= dist then set[sid] = true end
      end
    end
  end
  return set
end

-- Public API (stable)
-- Zdroje hrozby pre rozkaz v den `day` (10.2). Vrati zoznam { k, p, s, id?, f? } a forced (Blokada).
-- gang = najaty gang (P1 akcia raid) s cielom v oblasti; war = frakcie vo vojne FIS so sferou v oblasti;
-- blockade = NPC blokada v oblasti; co_war = frakcia vo vojne s firmou so sferou v oblasti;
-- station_defense = obrana stanice pri Blokade (kontakt vzdy).
function Host:sources(order, universe, fs, day)
  local known = _known(universe)
  local oc = self.cfg.orders
  if order.type == "blockade" then
    local rec = known[order.target]
    local f = order.faction
    local share = rec and fs.influence[order.target] and fs.influence[order.target][f] or 0
    return { { k = "station_defense", p = 1, f = f, tier = _tierOfStation(self, order.target), share = share } }, true
  end
  if order.type == "return" then return {}, false end
  local area = _area(self, order, known)
  local ids = sb2_util.sortedKeys(area)
  local gangs, war, blocked_by, co_war = {}, {}, nil, {}
  local pstate = _pstate(self)
  for _, fid in ipairs(sb2_util.sortedKeys(pstate.stance)) do
    local st = pstate.stance[fid]
    for _, a in ipairs(st.actions or {}) do
      if a.type == "raid" and a.start <= day and a.expires > day and area[a.station] then
        gangs[#gangs + 1] = { id = tostring(a.gang), raid_chance = oc.hired_gang_raid_chance,
          strength = oc.hired_gang_strength, vendetta = true, at = a.station, f = fid }
      end
    end
  end
  local spheres = {}
  for _, sid in ipairs(ids) do
    local owner = sb2_faction_state.sphereOwner(fs, sid, self.env.factions)
    if owner ~= nil then spheres[owner] = spheres[owner] or sid end
  end
  for _, fid in ipairs(sb2_util.sortedKeys(spheres)) do
    local f = fs.factions[fid]
    if f ~= nil and f.at_war_with ~= nil and sb2_faction_state.isActive(fs, fid, self.env.factions) then
      war[#war + 1] = { f = fid, at = spheres[fid] }
    end
    local st = pstate.stance[fid]
    if st ~= nil and st.war ~= nil then co_war[#co_war + 1] = fid end
  end
  local systems = {}
  for _, sid in ipairs(ids) do systems[_systemKey(known[sid]) or ""] = true end
  for _, ev in ipairs(sb2_faction_state.activeEvents(fs, day, "blockade")) do
    if blocked_by == nil and (area[ev.target_station or ""] or systems[ev.regional_key or "-"]) then blocked_by = ev.faction end
  end
  local out = {}
  local risk = sb2_convoy_risk.compute(self.risk_cfg, { blocked_by = blocked_by, war = war, gangs = gangs })
  for _, s in ipairs(risk and risk.src or {}) do
    if s.k ~= "base" then
      local src = { k = s.k, p = s.p, id = s.id, f = s.f }
      if s.k == "gang" then
        src.strength = oc.hired_gang_strength
        for _, g in ipairs(gangs) do if g.id == s.id then src.f = g.f end end
      elseif s.k == "war" and fs.factions[s.f] ~= nil then
        src.aggression = fs.factions[s.f].aggression or 0
      end
      out[#out + 1] = src
    end
  end
  for _, fid in ipairs(co_war) do
    out[#out + 1] = { k = "co_war", p = oc.co_war_risk, f = fid, aggression = fs.factions[fid] and fs.factions[fid].aggression or 0 }
  end
  return out, false
end

-- Internal: mody sily (spojenec so sferou v cieli, hliadka v kvadrante firmy)
local function _mods(self, order, universe, fs)
  local known = _known(universe)
  local mods = {}
  local site = order.target or order.to or order.from
  if site ~= nil and known[site] ~= nil then
    local owner = sb2_faction_state.sphereOwner(fs, site, self.env.factions)
    local st = owner and _pstate(self).stance[owner] or nil
    if st ~= nil and st.alliance ~= nil then mods.ally = true end
  end
  if order.type == "patrol" and order.quadrant ~= nil and _pstate(self).quadrants[order.quadrant] ~= nil then
    mods.own_quadrant = true
  end
  return mods
end

-- Internal: zaplatene lode zo zoznamu id (nezaplatene nepracuju, 9.4.1)
local function _paidShips(self, ids)
  local out = {}
  for _, s in ipairs(_ships(self, ids)) do
    if sb2_fleet_orders.isPaid(s) then out[#out + 1] = s end
  end
  return out
end

-- Internal: rozkaz ma dnes aspon jednu pracujucu lod potrebneho druhu
local function _canWork(self, o) return sb2_fleet_orders.canWork(self.cfg, o.type, _ships(self, o.ships)) end

-- Public API (stable): sance rozkazu pre dnesny stav galaxie; vrati odds, zdroje, riadky sily
function Host:odds(order, universe, fs, day)
  local sources, forced = self:sources(order, universe, fs, day)
  local ships = _paidShips(self, order.ships)
  local s_fleet, rows, m = sb2_fleet_orders.fleetStrength(self.cfg, ships, order.type, _mods(self, order, universe, fs))
  local odds = sb2_fleet_orders.odds(self.cfg, sources, s_fleet, forced)
  return odds, sources, rows, m
end

-- ---------------------------------------------------------------------------------------------
-- denny krok (2c pred FIS, 3b po FIS)
-- ---------------------------------------------------------------------------------------------

local function _priceEvent(self, day, sid, label, magnitude, categories, days, reason)
  local q = self.state.pending_events
  q[#q + 1] = { type = "regional_event", day = day, station_id = sid, label = label, magnitude = magnitude,
    categories = categories, expires_day = day + days, reason = reason }
  return q[#q]
end

-- Internal: akumulator ucinkov jedneho vyhodnotenia (stropy cez viac rozkazov v ten isty den)
local function _newAcc() return { patrol = {}, haul = {}, haul_ev = {} } end

-- Internal: vrak (9.3): lod zmizne, salvage do pokladnice, posadka polovica do poolu stanice
local function _wreck(self, co, ship_id, day, order_type)
  local s = self.state.ships[ship_id]
  if s == nil then return end
  local t = self.cfg.types[s.type]
  _leaveOrder(self, ship_id, day, "lost")
  local salvage = math.floor((t and t.price or 0) * self.cfg.orders.salvage_pct + 0.5)
  if salvage >= 1 and co ~= nil then
    local ok, err = _booked(co.host:credit(salvage, "salvage", _coRef(self, "ship:" .. ship_id), ""))
    if not ok then
      _log(self, "warning: salvage of " .. ship_id .. " (" .. salvage .. " px) not booked: " .. tostring(err), "warn")
      salvage = 0
    end
  end
  local survivors = s.crew - math.ceil(s.crew * self.cfg.orders.crew_loss.wreck - 1e-9)
  if survivors > 0 then
    local p = _pool(self, s.location, day)
    p.n = p.n + survivors
  end
  self.state.ships[ship_id] = nil
  _report(self, day, "fleet.report.wrecked", { s.name, salvage }, 3, ship_id)
  _emit(self, { t = "fleet.ship_lost", d = day, p = { company = _company(self), order = order_type or "return", ship = s.name } }, 3)
  _log(self, "day " .. day .. ": ship " .. ship_id .. " (" .. s.name .. ") wrecked, salvage " .. salvage .. " px")
end

-- Internal: ucinky dna rozkazu (10.1); deltas = vplyv, co = firma
local function _effects(self, o, res, day, universe, fs, known, deltas, acc)
  local patrol_added = acc.patrol
  local e = self.cfg.effects
  local power = self.env.power
  local held = res ~= "lost"
  local function co_delta(sid, v, key)
    if known[sid] ~= nil and v > 0 then deltas[#deltas + 1] = { station_id = sid, faction = CO, delta = v, key = key } end
  end
  if o.type == "escort" and held then
    co_delta(o.from, e.fleet_escort, "fleet_escort")
    co_delta(o.to, e.fleet_escort, "fleet_escort")
  elseif o.type == "patrol" and res == "ok" then
    self.state.covers.patrol[o.quadrant] = true
    for _, sid in ipairs(sb2_util.sortedKeys(known)) do
      if _quadrant(self, known[sid]) == o.quadrant then
        local room = e.fleet_patrol_cap - (patrol_added[sid] or 0)
        local v = math.min(e.fleet_patrol, room)
        if v > 1e-9 then
          patrol_added[sid] = (patrol_added[sid] or 0) + v
          co_delta(sid, v, "fleet_patrol")
        end
      end
    end
  elseif o.type == "haul" and held then
    local freighters = 0
    for _, s in ipairs(_paidShips(self, o.ships)) do
      if self.cfg.types[s.type] and self.cfg.types[s.type].cargo then freighters = freighters + 1 end
    end
    local mag = math.min(e.haul_magnitude_cap, e.haul_magnitude * freighters)
    if mag > 0 and known[o.to] ~= nil then
      -- dve Prepravy do toho isteho ciela a kategorie: jeden event (rovnaky label by prvy prepisal), sucet so stropom
      local ek = o.to .. "|" .. tostring(o.category)
      local ev = acc.haul_ev[ek]
      if ev ~= nil then mag = math.min(e.haul_magnitude_cap, -ev.magnitude + mag) end
      local reason = { key = "reason.power_haul", params = { { value = _pct(mag) }, { value = _company(self) },
        { value = _stationName(known[o.from], o.from) } } }
      if ev ~= nil then
        ev.magnitude, ev.reason = -mag, reason
      else
        acc.haul_ev[ek] = _priceEvent(self, day, o.to, "co_haul", -mag, { o.category }, e.haul_event_days, reason)
      end
      local room = e.haul_cap - (acc.haul[o.to] or 0)
      local v = math.min(e.haul, room)
      if v > 1e-9 then
        acc.haul[o.to] = (acc.haul[o.to] or 0) + v
        co_delta(o.to, v, "fleet_haul")
      end
      _report(self, day, "fleet.report.haul", { _stationName(known[o.from], o.from), _stationName(known[o.to], o.to),
        { k = "market.cat." .. o.category }, _pct(mag) }, 1, o.id)
    end
  elseif o.type == "guard" and res == "ok" then
    self.state.covers.guard[o.target] = true
    co_delta(o.target, e.fleet_guard, "fleet_guard")
    local rec = known[o.target]
    local blocker = nil
    if rec ~= nil then
      local stance = _pstate(self).stance
      for _, ev in ipairs(sb2_faction_state.activeEvents(fs, day, "blockade")) do
        -- iba blokada frakcie vo vojne s firmou (NPC vojna medzi frakciami Straz neprelomi)
        local at_war = stance[ev.faction] ~= nil and stance[ev.faction].war ~= nil
        if blocker == nil and at_war and (ev.target_station == o.target or ev.regional_key == _systemKey(rec)) then
          blocker = ev.faction
        end
      end
    end
    if blocker ~= nil then
      o.guard_streak = (o.guard_streak or 0) + 1
      if o.guard_streak >= e.guard_unblock_days then
        o.guard_streak = 0
        power:fleetEndBlockade(blocker, o.target)
        _report(self, day, "fleet.report.unblocked", { _stationName(rec, o.target), { k = "faction." .. blocker } }, 2, o.id)
        _emit(self, { t = "fleet.unblocked", d = day, p = { company = _company(self), faction = blocker, station = o.target } }, 2)
        _log(self, "day " .. day .. ": guard at " .. o.target .. " broke the blockade of " .. blocker)
      end
    else
      o.guard_streak = 0
    end
  elseif o.type == "guard" then
    o.guard_streak = 0
  elseif o.type == "blockade" then
    if res == "lost" then return end
    local rec = known[o.target]
    if rec == nil then return end
    _priceEvent(self, day, o.target, "co_blockade", e.blockade_price, sb2_util.deepCopy(self.env.categories or {}),
      e.blockade_event_days, { key = "reason.power_blockade", params = { { value = _pct(e.blockade_price) },
        { value = _company(self) } } })
    if (fs.influence[o.target] and fs.influence[o.target][o.faction] or 0) > 0 then
      deltas[#deltas + 1] = { station_id = o.target, faction = o.faction, delta = -e.blockade_influence }
    end
    power:fleetGrievance(o.faction, day, "fleet_blockade", e.blockade_grievance)
  end
end

-- Internal: vyhodnotenie jedneho aktivneho rozkazu v den `day`
local function _resolve(self, co, o, day, universe, fs, known, deltas, acc, salt)
  if not _canWork(self, o) then
    -- nezaplatene posadky nepracuju: ziadny hod, ucinok, skoda ani skusenost; kalendar rozkazu bezi dalej
    o.last_day, o.guard_streak = day, 0
    _report(self, day, "fleet.report.on_hold", { _orderKey(o.type), o.label or "" }, 1, o.id)
    _log(self, "day " .. day .. ": order " .. o.id .. " " .. o.type .. " on hold, no paid ship to carry it out")
    return nil
  end
  local odds, sources = self:odds(o, universe, fs, day)
  local res, contact = sb2_fleet_orders.roll(self.cfg, universe.world_seed or "sb2", o.id, day, odds, salt)
  local losses = self.state.losses
  if losses.d ~= day then losses.d, losses.n = day, 0 end
  -- najviac max_ship_losses_per_day zniceni lodi za den (9.3): po strate tazky vysledok klesne na poskodenie
  local cap = self.cfg.orders.max_ship_losses_per_day
  local capped = false
  if res == "lost" and losses.n >= cap then res, capped = "damaged", true end
  local ships = _paidShips(self, o.ships)
  local label = { _orderKey(o.type), o.label or "" }
  local main = odds.main
  local threat = "-"
  if main ~= nil then
    if main.k == "gang" then threat = { k = "power.gang." .. tostring(main.id) }
    elseif main.f ~= nil then threat = { k = "faction." .. main.f }
    else threat = { k = "fleet.srcname." .. main.k } end
  end
  if not contact then
    _report(self, day, "fleet.report.calm", label, 1, o.id)
  elseif res == "ok" then
    _report(self, day, "fleet.report.contact_ok", { label[1], label[2], threat, _pct(odds.p_win) }, 2, o.id)
  elseif res == "damaged" then
    _report(self, day, capped and "fleet.report.capped" or "fleet.report.damaged", { label[1], label[2], threat, _pct(odds.p_win) }, 2, o.id)
    _emit(self, { t = "fleet.order_damaged", d = day, p = { order = o.type, ship = ships[1] and ships[1].name or "-",
      threat = main and tostring(main.f or main.id or main.k) or "-" } }, 2)
  end
  local applied = sb2_fleet_orders.applyResult(self.cfg, ships, res)
  local wrecks = {}
  for _, id in ipairs(applied.wrecked) do
    if losses.n < cap then
      losses.n = losses.n + 1
      wrecks[#wrecks + 1] = id
    else
      self.state.ships[id].condition = 1  -- strop strat: lod ostane na troskach, nezanikne
      capped = true
    end
  end
  applied.wrecked = wrecks
  if res == "lost" then
    local hit = self.state.ships[applied.hit]
    _report(self, day, "fleet.report.lost", { label[1], label[2], threat, hit and hit.name or "-" }, 3, o.id)
  end
  if contact and res ~= "lost" then
    for _, s in ipairs(ships) do s.xp = s.xp + 1 end
    if res == "ok" and main ~= nil and main.f ~= nil
        and (main.k == "war" or main.k == "co_war" or main.k == "blockade" or main.k == "gang") then
      self.env.power:fleetGrievance(main.f, day, "raiders", self.cfg.effects.raiders_defeated_grievance)
    end
  end
  o.last_result, o.last_day = res, day
  o.days_done = (o.days_done or 0) + 1
  o.preview = { ok = odds.ok, damaged = odds.damaged, lost = odds.lost, p_enc = odds.p_enc, p_win = odds.p_win }
  _effects(self, o, res, day, universe, fs, known, deltas, acc)
  for _, id in ipairs(applied.wrecked) do _wreck(self, co, id, day, o.type) end
  _log(self, "day " .. day .. ": order " .. o.id .. " " .. o.type .. " -> " .. res .. (contact and " (contact" or " (calm")
    .. ", ok " .. _pct(odds.ok) .. " / damaged " .. _pct(odds.damaged) .. " / lost " .. _pct(odds.lost) .. " %)")
  if o.type == "blockade" and res == "lost" and self.state.orders[o.id] ~= nil then
    _report(self, day, "fleet.report.blockade_broken", { known[o.target] and _stationName(known[o.target], o.target) or o.target }, 2, o.id)
    _endOrder(self, o.id, day, "lost")
  end
  return res
end

-- Internal: stav lodi na zaciatku dna: stavba, oprava, cesta, navrat
local function _startOfDay(self, day, known)
  for _, id in ipairs(sb2_util.sortedKeys(self.state.ships)) do
    local s = self.state.ships[id]
    if s.status == "building" and (s.ready_day or 0) <= day then
      s.status = "idle"
      _report(self, day, "fleet.report.ready", { s.name, _stationName(known[s.location], s.location) }, 2, id)
    end
    if s.repair_until ~= nil and s.repair_until <= day then
      s.repair_until, s.condition = nil, 100
      _report(self, day, "fleet.report.repaired", { s.name }, 1, id)
    end
  end
  for _, oid in ipairs(sb2_util.sortedKeys(self.state.orders)) do
    local o = self.state.orders[oid]
    if o ~= nil and o.status == "travel" and o.start_day <= day then
      if o.type == "return" then
        _report(self, day, "fleet.report.returned", { o.label or "", _stationName(known[o.target], o.target) }, 1, oid)
        _endOrder(self, oid, day, "ok", o.target)
      else
        o.status = "active"
        local site = o.from or o.target
        for _, s in ipairs(_ships(self, o.ships)) do
          if site ~= nil and o.type ~= "patrol" then s.location = site end
        end
        _report(self, day, "fleet.report.arrived", { _orderKey(o.type), o.label or "" }, 1, oid)
      end
    end
  end
end

-- Internal: denna kontrola platnosti rozkazov (pred vyhodnotenim aj po FIS): Straz iba na vlastnej stanici,
-- Blokada iba pocas vojny s frakciou, ktora stale drzi sferu ciela (nie vlastna stanica); lod pod
-- `cond_return_only` alebo pod minimom posadky z rozkazu odide (rozkaz s jedinou lodou tym skonci).
local function _validityStep(self, day, fs, known)
  local pstate = _pstate(self)
  for _, oid in ipairs(sb2_util.sortedKeys(self.state.orders)) do
    local o = self.state.orders[oid]
    local name = o and o.target and _stationName(known[o.target], o.target) or nil
    if o ~= nil and o.type == "guard" and not _owned(self, o.target) then
      _report(self, day, "fleet.report.guard_void", { name }, 2, oid)
      _log(self, "day " .. day .. ": guard " .. oid .. " ended, " .. tostring(o.target) .. " is no longer owned")
      _endOrder(self, oid, day, "not_owned")
    elseif o ~= nil and o.type == "blockade" then
      local st = pstate.stance[o.faction]
      local owner = fs and sb2_faction_state.sphereOwner(fs, o.target, self.env.factions) or o.faction
      if st == nil or st.war == nil then
        _report(self, day, "fleet.report.blockade_peace", { name, { k = "faction." .. tostring(o.faction) } }, 2, oid)
        _log(self, "day " .. day .. ": blockade " .. oid .. " ended, peace with " .. tostring(o.faction))
        _endOrder(self, oid, day, "peace")
      elseif _owned(self, o.target) or owner ~= o.faction then
        _report(self, day, "fleet.report.blockade_void", { name, { k = "faction." .. tostring(o.faction) } }, 2, oid)
        _log(self, "day " .. day .. ": blockade " .. oid .. " ended, " .. tostring(o.target) .. " is no longer held by "
          .. tostring(o.faction))
        _endOrder(self, oid, day, "target_changed")
      end
    end
  end
  local min_cond = self.cfg.orders.cond_return_only
  for _, id in ipairs(sb2_util.sortedKeys(self.state.ships)) do
    local s = self.state.ships[id]
    local o = s.order and self.state.orders[s.order] or nil
    local t = self.cfg.types[s.type]
    if o ~= nil and o.type ~= "return" and t ~= nil and (s.condition < min_cond or s.crew < t.crew[1]) then
      local oid = s.order
      _leaveOrder(self, id, day, "detached")
      _report(self, day, "fleet.report.detached", { s.name, _orderKey(o.type), s.condition, s.crew, t.crew[1] }, 2, id)
      _log(self, "day " .. day .. ": ship " .. id .. " left order " .. oid .. " (condition "
        .. s.condition .. " %, crew " .. s.crew .. "/" .. t.crew[1] .. ")")
    end
  end
end

-- Public API (stable)
-- Krok 2c (pred FIS): stavba, oprava, cesty, vyhodnotenie aktivnych rozkazov. Zdroje vplyvu firmy z flotily
-- pribudnu do `out` (vystup sb2_power_influence.sources, riadky dovodov Uzemia), tlak blokady na frakciu sa
-- vrati ako delty { station_id, faction, delta } pre ten isty report. co = aktivna firma (sb2_power_host).
function Host:beforeFaction(day, universe, fs, co, out, last_src)
  if not self:isEnabled() then return {} end
  self:_adopt(co)
  local known = _known(universe)
  self.state.covers = sb2_fleet_state.newCovers(day)
  -- pending_events sa tu nemazu: cenove eventy admin `resolve` cakaju na najblizsi krok 3b (afterFaction)
  self.state.blockade_days = {}  -- stare pole (nepouzivane, A1 cita days_done rozkazu)
  _startOfDay(self, day, known)
  _validityStep(self, day, fs, known)
  local deltas, acc = {}, _newAcc()
  for _, oid in ipairs(sb2_util.sortedKeys(self.state.orders)) do
    local o = self.state.orders[oid]
    if o ~= nil and o.status == "active" and o.start_day <= day and (o.last_day or -1) < day then
      o.id = oid
      _resolve(self, co, o, day, universe, fs, known, deltas, acc)
      o = self.state.orders[oid]
      if o ~= nil and o.end_day ~= nil and day >= o.end_day then
        _report(self, day, _canWork(self, o) and "fleet.report.order_done" or "fleet.report.order_lapsed",
          { _orderKey(o.type), o.label or "" }, 1, oid)
        _endOrder(self, oid, day, o.last_result or "ok", (o.type == "escort" or o.type == "haul") and o.to or nil)
      end
    end
  end
  local faction_deltas = {}
  for _, d in ipairs(deltas) do
    if d.faction == CO and out ~= nil then
      local e = out[d.station_id]
      if e == nil then e = { total = 0, src = {} }; out[d.station_id] = e end
      e.total = e.total + d.delta
      e.src[#e.src + 1] = { d.key, d.delta }
      if last_src ~= nil then last_src[d.station_id] = day end
    else
      faction_deltas[#faction_deltas + 1] = { station_id = d.station_id, faction = d.faction, delta = d.delta }
    end
  end
  self.dirty = true
  return faction_deltas
end

-- Internal: zaloha podla limitu slotov (7.3): najnovsie lode nad limitom do zalohy, nic nezmizne
local function _reserveStep(self, day)
  local cap = _cap(self)
  local used = _used(self)
  if used <= cap then return end
  local list = {}
  for id, s in pairs(self.state.ships) do
    if s.status ~= "reserve" then list[#list + 1] = { id = id, seq = s.seq } end
  end
  table.sort(list, function(a, b) return a.seq > b.seq end)
  for _, e in ipairs(list) do
    if used <= cap then break end
    local s = self.state.ships[e.id]
    _leaveOrder(self, e.id, day, "reserve")
    s.status = "reserve"
    used = used - (self.cfg.types[s.type] and self.cfg.types[s.type].slot or 1)
    _report(self, day, "fleet.report.reserve", { s.name, cap, { k = "power.tier." .. _companyTier(self) } }, 2, e.id)
    _log(self, "day " .. day .. ": ship " .. e.id .. " moved to the reserve (limit " .. cap .. " slots)")
  end
end

-- Internal: mena lodi do hlasenia (najviac 4, zvysok "+N")
local function _names(list)
  local out = {}
  for i = 1, math.min(#list, 4) do out[i] = list[i] end
  local text = table.concat(out, ", ")
  if #list > 4 then text = text .. " +" .. (#list - 4) end
  return text
end

-- Internal: dezercia po `unpaid_grace_days` dnoch bez platu (9.4)
local function _desert(self, id, s, day)
  if s.unpaid_days <= self.cfg.crew.unpaid_grace_days or s.crew <= 0 then return end
  local n = math.min(s.crew, math.max(1, math.ceil(s.crew * self.cfg.crew.desert_pct - 1e-9)))
  s.crew = s.crew - n
  _report(self, day, "fleet.report.deserted", { s.name, n, s.unpaid_days }, 2, id)
  _emit(self, { t = "fleet.crew_deserted", d = day, p = { count = n, ship = s.name } }, 2)
  _log(self, "day " .. day .. ": " .. n .. " crew deserted from " .. id .. " (unpaid " .. s.unpaid_days .. " days)")
  local t = self.cfg.types[s.type]
  if t ~= nil and s.crew < t.crew[1] and s.order ~= nil then
    _leaveOrder(self, id, day, "undercrewed")
    _report(self, day, "fleet.report.undercrewed", { s.name, s.crew, t.crew[1] }, 2, id)
  end
end

-- Internal: denna udrzba (9.3) jednym riadkom knihy. Ked fond nestaci, plati sa po lodiach v poradi
-- sb2_fleet_orders.upkeepPlan; nezaplatene lode nepracuju a po case ich opusta posadka (9.4.1).
local function _upkeepStep(self, co, day, universe)
  if self.state.upkeep_day == day then return end
  self.state.upkeep_day = day
  if next(self.state.ships) == nil then
    self.state.last_upkeep = nil
    return
  end
  local known = _known(universe)
  local pstate = _pstate(self)
  local entries = {}
  for _, id in ipairs(sb2_util.sortedKeys(self.state.ships)) do
    local s = self.state.ships[id]
    local mult = 1
    local o = s.order and self.state.orders[s.order] or nil
    if o ~= nil and o.status == "active" then
      local site = known[o.target or o.from or ""]
      local q = o.quadrant or (site and _quadrant(self, site)) or nil
      if q ~= nil and pstate.quadrants[q] ~= nil then mult = self.cfg.orders.quadrant_upkeep_mult end
    end
    local group = (o ~= nil and 1) or (s.status == "reserve" and 3) or 2
    entries[#entries + 1] = { id = id, seq = s.seq, group = group, cost = sb2_fleet_orders.upkeep(self.cfg, s, mult) }
  end
  -- opakovany den (pad medzi zapisom knihy a stavu flotily): rozpoctom je uz zauctovana suma, nic sa neplati znova
  local ref = _coRef(self, "day:" .. day)
  local booked = type(co.host.booked) == "function" and co.host:booked("fleet_upkeep", ref) or nil
  local budget = booked and -booked or math.floor(co.state and co.state.balances and co.state.balances.pool or 0)
  local pay, total = sb2_fleet_orders.upkeepPlan(entries, budget)
  if booked == nil and pay >= 1 then
    local ok, err = co.host:debit(pay, "fleet_upkeep", ref, "")
    if not ok and err == "ref_conflict" then
      _log(self, "warning: fleet upkeep of day " .. day .. " was already booked with another amount", "warn")
      return
    end
    if not ok then
      _log(self, "warning: fleet upkeep of day " .. day .. " (" .. pay .. " px) not booked: " .. tostring(err), "warn")
      pay = 0
      for _, e in ipairs(entries) do e.paid = false end
    end
  end
  local unpaid, restored, newly = {}, {}, 0
  for _, e in ipairs(entries) do
    local s = self.state.ships[e.id]
    if e.paid then
      if not sb2_fleet_orders.isPaid(s) then restored[#restored + 1] = s.name end
      s.unpaid_days = 0
    else
      if sb2_fleet_orders.isPaid(s) then newly = newly + 1 end
      s.unpaid_days = (s.unpaid_days or 0) + 1
      unpaid[#unpaid + 1] = s.name
    end
  end
  self.state.last_upkeep = { d = day, px = total, paid = pay, unpaid = #unpaid }
  if #restored > 0 then
    _report(self, day, "fleet.report.repaid", { _names(restored) }, 2)
    _emit(self, { t = "fleet.upkeep_restored", d = day, p = { count = #restored } }, 2)
  end
  if #unpaid == 0 then
    _log(self, "day " .. day .. ": fleet upkeep " .. total .. " px")
    return
  end
  _log(self, "day " .. day .. ": fleet upkeep " .. total .. " px, only " .. pay .. " px paid, " .. #unpaid
    .. " ship(s) unpaid")
  _report(self, day, "fleet.report.unpaid", { pay, total, #unpaid, _names(unpaid) }, 2)
  if newly > 0 then
    _emit(self, { t = "fleet.upkeep_unpaid", d = day, p = { count = #unpaid, paid = pay, total = total } }, 2)
  end
  for _, e in ipairs(entries) do
    if not e.paid then _desert(self, e.id, self.state.ships[e.id], day) end
  end
end

-- Public API (stable)
-- Krok 3b (po FIS, po urovni mocnosti): zaloha podla limitu, udrzba z pokladnice, dezercia. Vrati cenove eventy
-- dna (preprava, blokada firmy) pre hook-inbox.
function Host:afterFaction(day, universe, fs, co)
  if not self:isEnabled() then return nil end
  self:_adopt(co)
  _validityStep(self, day, fs, _known(universe))  -- mier / strata stanice z dnesnych pravidiel ukonci rozkaz hned
  _reserveStep(self, day)
  _upkeepStep(self, co, day, universe)
  self.dirty = true
  local events = self.state.pending_events
  self.state.pending_events = {}
  if #events == 0 then return nil end
  return events
end

-- Internal: stav patri prave jednej firme; nova firma zacina s prazdnou flotilou (stara sa neda prevziat)
function Host:_adopt(co)
  if co == nil then return end
  self.members = co.api.members(co.state) or {}
  local id = co.api.realId(co.state)
  if self.state.company_id == nil then
    self.state.company_id = id
    self.dirty = true
  elseif self.state.company_id ~= id then
    _log(self, "the company changed (" .. _short(self.state.company_id) .. " -> " .. _short(id) .. "), the old fleet ("
      .. sb2_util.count(self.state.ships) .. " ships) is released", "warn")
    self.state = sb2_fleet_state.new(id)
    self.dirty = true
  end
end

-- ---------------------------------------------------------------------------------------------
-- ucinky pre ine moduly (citanie; stable API)
-- ---------------------------------------------------------------------------------------------

-- Public API (stable)
-- Kryt konvoja eskortou (10.1): aktivny rozkaz Eskorta na trase konvoja (oba smery), ktoreho posledny den nebol
-- `lost`. Volane pri vyhodnoteni prichodu konvoja (sb2_trade_flow), preto plati stav rozkazu z predosleho dna.
function Host:escortCover(convoy, day)
  if not self:isEnabled() or type(convoy) ~= "table" then return false end
  for _, o in pairs(self.state.orders) do
    if o.type == "escort" and o.status == "active" and o.start_day <= day and o.last_result ~= "lost"
        and ((o.from == convoy.source_station and o.to == convoy.dest_station)
          or (o.to == convoy.source_station and o.from == convoy.dest_station)) and _canWork(self, o) then
      return true
    end
  end
  return false
end

-- Public API (stable): dnes zabraneny napad najateho gangu na stanicu (Straz ok na stanici, Hliadka ok v kvadrante)
function Host:raidBlocked(station_id, quadrant, day)
  if not self:isEnabled() then return false end
  local c = self.state.covers
  if c.d ~= day then return false end
  return c.guard[station_id] == true or (quadrant ~= nil and c.patrol[quadrant] == true)
end

-- Public API (stable, pre utok na stanicu A1, docs/station-assault.md 5.1): dni blokady stanice flotilou firmy
-- (aktivny rozkaz Blokada; bez neho 0)
function Host:blockadeDays(station_id)
  if not self:isEnabled() then return 0 end
  for _, o in pairs(self.state.orders) do
    if o.type == "blockade" and o.target == station_id and o.status == "active" and _canWork(self, o) then
      return o.days_done or 0
    end
  end
  return 0
end

-- Public API (stable, A1): sila S lodi s aktivnym rozkazom Blokada alebo Straz na stanici (kinds = { blockade = true,
-- guard = true } volitelne)
function Host:strengthAt(station_id, kinds)
  if not self:isEnabled() then return 0 end
  kinds = kinds or { blockade = true, guard = true }
  local total = 0
  for _, o in pairs(self.state.orders) do
    if kinds[o.type] and o.target == station_id and o.status == "active" then
      total = total + (sb2_fleet_orders.fleetStrength(self.cfg, _paidShips(self, o.ships), o.type))
    end
  end
  return total
end

-- Public API (stable, A1 a nájazdy): posledny vysledok Straze na stanici ("ok" | "damaged" | "lost" | nil) a body
-- obrany holdingu pri stanici (raids.md 6.1: +guard_defence pri `ok`)
function Host:guardAt(station_id)
  if not self:isEnabled() then return nil, 0 end
  for _, o in pairs(self.state.orders) do
    if o.type == "guard" and o.target == station_id and o.status == "active" and _canWork(self, o) then
      return o.last_result, o.last_result == "ok" and self.cfg.effects.guard_defence or 0
    end
  end
  return nil, 0
end

-- ---------------------------------------------------------------------------------------------
-- spravy (16.8)
-- ---------------------------------------------------------------------------------------------

-- Internal: stanica, kde clen prave je: svet stanice, potom system (celestial na klientovi), potom posledna
-- stanica z terminalu. Trust-based.
local function _here(self, universe, args)
  local known = _known(universe)
  if type(args.world_id) == "string" and #args.world_id > 0 and #args.world_id < 200 then
    local sid = sb2_station.sanitize(args.world_id)
    if known[sid] ~= nil then return sid end
  end
  if type(args.system) == "table" and type(args.system[1]) == "number" and type(args.system[2]) == "number"
      and type(args.system[3]) == "number" then
    local key = sb2_station.systemKey(args.system)
    for _, sid in ipairs(sb2_util.sortedKeys(known)) do
      if _systemKey(known[sid]) == key then return sid end
    end
  end
  local last = type(args.uuid) == "string" and _pstate(self).last_station[args.uuid] or nil
  if last ~= nil and known[last] ~= nil then return last end
  return nil
end

local function _typesInfo(self, rec)
  local out = {}
  local tier_idx = _tierIndex(self, _companyTier(self))
  for _, id in ipairs(sb2_util.sortedKeys(self.cfg.types)) do
    local t = self.cfg.types[id]
    local px, m = 0, nil
    if rec ~= nil then px, m = self:price(id, rec) end
    out[#out + 1] = { id = id, price = px ~= 0 and px or t.price, base = t.price, metal = m and m.metal or 1,
      own = m and m.own or 1, upkeep = t.upkeep, crew = { t.crew[1], t.crew[2] }, s = t.s, slot = t.slot,
      min_tier = t.min_tier, allowed = _tierIndex(self, t.min_tier) <= tier_idx }
  end
  table.sort(out, function(a, b)
    if a.base ~= b.base then return a.base < b.base end
    return a.id < b.id
  end)
  return out
end

-- Internal: riadok lode pre UI
local function _shipRow(self, id, s, known, day)
  local t = self.cfg.types[s.type]
  local o = s.order and self.state.orders[s.order] or nil
  return { id = id, name = s.name, type = s.type, status = s.status, condition = s.condition, crew = s.crew,
    crew_min = t and t.crew[1] or 0, crew_full = t and t.crew[2] or 0, xp = s.xp,
    level = sb2_fleet_orders.level(self.cfg, s.xp), location = s.location,
    location_name = _stationName(known[s.location], s.location), officer = s.officer and
      { role = s.officer.role, name = s.officer.name } or nil, order = s.order, order_type = o and o.type or nil,
    order_label = o and o.label or nil, ready_day = s.ready_day, repair_until = s.repair_until,
    unpaid_days = s.unpaid_days or 0, grace = self.cfg.crew.unpaid_grace_days, upkeep = math.floor(sb2_fleet_orders.upkeep(self.cfg, s) + 0.5),
    s = (sb2_fleet_orders.shipStrength(self.cfg, s, "escort")) }
end

-- Public API (stable): fleetList { v, uuid, world_id?, system? } -> prehlad pre pult
function Host:list(universe, fs, day, args, co)
  local known = _known(universe)
  local here = _here(self, universe, args)
  local ships = {}
  for _, id in ipairs(sb2_util.sortedKeys(self.state.ships)) do
    ships[#ships + 1] = _shipRow(self, id, self.state.ships[id], known, day)
  end
  local orders = {}
  for _, oid in ipairs(sb2_util.sortedKeys(self.state.orders)) do
    local o = self.state.orders[oid]
    orders[#orders + 1] = { id = oid, type = o.type, label = o.label, status = o.status, ships = sb2_util.deepCopy(o.ships),
      start_day = o.start_day, end_day = o.end_day, on_hold = (o.status == "active" and not _canWork(self, o)) or nil,
      days_done = o.days_done or 0, last_result = o.last_result,
      preview = o.preview and sb2_util.deepCopy(o.preview) or nil, issued_name = o.issued_name }
  end
  local stations = {}
  local here_rec = here and known[here] or nil
  for _, sid in ipairs(sb2_util.sortedKeys(known)) do
    local rec = known[sid]
    stations[#stations + 1] = { id = sid, name = _stationName(rec, sid), owned = _owned(self, sid) or nil,
      sphere = sb2_faction_state.sphereOwner(fs, sid, self.env.factions), exports = rec.exports and sb2_util.deepCopy(rec.exports) or {},
      d = here_rec and math.floor(_dist(_coords(here_rec), _coords(rec)) + 0.5) or nil }
  end
  table.sort(stations, function(a, b)
    if (a.d or 0) ~= (b.d or 0) then return (a.d or 0) < (b.d or 0) end
    return a.id < b.id
  end)
  while #stations > 40 do table.remove(stations) end
  local reports = sb2_util.deepCopy(self.state.reports)
  local pool = nil
  if here ~= nil then pool = _pool(self, here, day).n end
  local member = co ~= nil and type(args.uuid) == "string" and co.api.isMember(co.state, args.uuid) or false
  return { ok = true, day = day, member = member, tier = _companyTier(self), cap = _cap(self), used = _used(self),
    treasury = co and co.state and co.state.balances and co.state.balances.pool or 0,
    here = here, here_name = here_rec and _stationName(here_rec, here) or nil, shipyard = _shipyard(self, here_rec),
    crew_pool = pool, officer_ok = here ~= nil and _tierOfStation(self, here) >= self.cfg.officers.min_station_tier,
    types = _typesInfo(self, here_rec), ships = ships, orders = orders, stations = stations, reports = reports,
    upkeep = self.state.last_upkeep, join = false }
end

local function _nextName(self)
  local used = {}
  for _, s in pairs(self.state.ships) do used[s.name] = true end
  local names = self.cfg.names
  for i = 0, #names * 4 do
    local base = names[(self.state.next_ship_seq + i - 1) % #names + 1]
    local round = math.floor((self.state.next_ship_seq + i - 1) / #names)
    local name = round > 0 and (base .. " " .. (round + 1)) or base
    if not used[name] then return name end
  end
  return "Ship " .. self.state.next_ship_seq
end

-- Internal: nova lod (nakup alebo admin); status building do ready_day
local function _addShip(self, type_id, sid, day, build_days, full_crew)
  local id = "sh_" .. self.state.next_ship_seq
  local t = self.cfg.types[type_id]
  local name = _nextName(self)
  self.state.ships[id] = { type = type_id, name = name, seq = self.state.next_ship_seq, built_day = day,
    ready_day = day + build_days, status = build_days > 0 and "building" or "idle", location = sid, condition = 100,
    crew = full_crew and t.crew[2] or t.crew[1], xp = 0, unpaid_days = 0 }
  self.state.next_ship_seq = self.state.next_ship_seq + 1
  self.dirty = true
  return id, self.state.ships[id]
end

local function _member(self, co, args)
  if co == nil then return false end
  return type(args.uuid) == "string" and co.api.isMember(co.state, args.uuid)
end

local function _baseArgs(args)
  return type(args) == "table" and args.v == PROTOCOL and type(args.op_id) == "string" and args.op_id ~= ""
    and #args.op_id <= 80
end

-- Public API (stable): fleetBuy { v, op_id, uuid, type, world_id?, system? } -> { ok, ship_id, px, ready_day }
function Host:buy(universe, fs, day, args, co)
  if not _baseArgs(args) or type(args.type) ~= "string" then return { ok = false, reason = "bad_request" } end
  if not _member(self, co, args) then return { ok = false, reason = "not_member" } end
  local old = _replay(self, args.op_id)
  if old ~= nil then return old end
  local t = self.cfg.types[args.type]
  if t == nil then return { ok = false, reason = "bad_type" } end
  if _tierIndex(self, t.min_tier) > _tierIndex(self, _companyTier(self)) then
    return { ok = false, reason = "tier", need = t.min_tier }
  end
  if _used(self) + t.slot > _cap(self) + 1e-9 then return { ok = false, reason = "cap", cap = _cap(self) } end
  if sb2_util.count(self.state.ships) >= self.cfg.limits.max_ships then return { ok = false, reason = "cap", cap = _cap(self) } end
  local here = _here(self, universe, args)
  local known = _known(universe)
  if here == nil then return { ok = false, reason = "no_station" } end
  if not _shipyard(self, known[here]) then return { ok = false, reason = "no_shipyard", station = here } end
  local enemy = _hostileOwner(self, fs, here)
  if enemy ~= nil then return { ok = false, reason = "refused_war", faction = enemy } end
  local px = self:price(args.type, known[here])
  local ok, err = co.host:debit(px, "ship_buy", _oref(self, args.op_id, "ship:" .. self.state.next_ship_seq), "")
  if not ok then
    return { ok = false, reason = err == "insufficient" and "insufficient" or "failed", px = px }
  end
  local id, s = _addShip(self, args.type, here, day, t.build_days, false)
  local reply = { ok = true, ship_id = id, name = s.name, px = px, ready_day = s.ready_day }
  _remember(self, args.op_id, reply)
  _report(self, day, "fleet.report.bought", { s.name, _typeKey(args.type), _stationName(known[here], here), s.ready_day }, 1, id)
  _emit(self, { t = "fleet.ship_bought", d = day, p = { company = _company(self), ship = s.name, station = here,
    type = args.type } }, 1)
  _log(self, "bought " .. args.type .. " " .. id .. " (" .. s.name .. ") at " .. here .. " for " .. px .. " px")
  return reply
end

local function _docked(s) return s.status == "idle" and s.order == nil and s.repair_until == nil end

-- Public API (stable): fleetShip { v, op_id, uuid, ship_id, action = sell|repair|crew|officer|reserve|activate,
-- count?, role? } -> { ok, ... } | { ok = false, reason }
function Host:ship(universe, fs, day, args, co)
  if not _baseArgs(args) or type(args.ship_id) ~= "string" or not sb2_fleet_host.ACTIONS[args.action] then
    return { ok = false, reason = "bad_request" }
  end
  if not _member(self, co, args) then return { ok = false, reason = "not_member" } end
  local old = _replay(self, args.op_id)
  if old ~= nil then return old end
  local s = self.state.ships[args.ship_id]
  if s == nil then return { ok = false, reason = "no_ship" } end
  local t = self.cfg.types[s.type]
  local known = _known(universe)
  local id, a = args.ship_id, args.action
  local reply
  if a == "reserve" then
    if not _docked(s) then return { ok = false, reason = "ship_busy" } end
    s.status = "reserve"
    reply = { ok = true, status = "reserve" }
  elseif a == "activate" then
    if s.status ~= "reserve" then return { ok = false, reason = "ship_busy" } end
    if _used(self) + t.slot > _cap(self) + 1e-9 then return { ok = false, reason = "cap", cap = _cap(self) } end
    -- rozostavana lod (zaloha ju vzala zo stavby) sa vrati na lodenicu, cas stavby plati dalej
    s.status = (s.ready_day or 0) > day and "building" or "idle"
    reply = { ok = true, status = s.status }
  elseif a == "sell" then
    if not (_docked(s) or s.status == "reserve") then return { ok = false, reason = "ship_busy" } end
    local px = math.floor(t.price * self.cfg.shipyard.sell_pct * s.condition / 100 + 0.5)
    if px >= 1 then
      local ok, err = _booked(co.host:credit(px, "ship_sell", _coRef(self, "ship:" .. id), ""))
      if not ok then
        -- lod ostava: bez pripisanych penazi sa nepreda (duplicate / ref_conflict = kniha uz ref pozna)
        _log(self, "error: sale of " .. id .. " (" .. px .. " px) not booked: " .. tostring(err) .. ", the ship is kept", "error")
        return { ok = false, reason = "failed" }
      end
    end
    local p = _pool(self, s.location, day)
    p.n = p.n + s.crew
    self.state.ships[id] = nil
    reply = { ok = true, px = px }
    _report(self, day, "fleet.report.sold", { s.name, px }, 1, id)
  elseif a == "repair" then
    if not _docked(s) then return { ok = false, reason = "ship_busy" } end
    if not (_shipyard(self, known[s.location]) or _owned(self, s.location)) then return { ok = false, reason = "no_shipyard" } end
    local px, days = sb2_fleet_orders.repairCost(self.cfg, s, t.price)
    if px <= 0 then return { ok = false, reason = "no_damage" } end
    local ok, err = co.host:debit(px, "ship_repair", _oref(self, args.op_id, "ship:" .. id), "")
    if not ok then return { ok = false, reason = err == "insufficient" and "insufficient" or "failed", px = px } end
    s.repair_until = day + days
    reply = { ok = true, px = px, ready_day = s.repair_until }
    _report(self, day, "fleet.report.repair", { s.name, px, s.repair_until }, 1, id)
  elseif a == "crew" then
    if not (_docked(s) or s.status == "building") then return { ok = false, reason = "ship_busy" } end
    if args.count ~= nil and (type(args.count) ~= "number" or args.count < 1 or args.count ~= math.floor(args.count)) then
      return { ok = false, reason = "bad_count" }
    end
    local want = args.count or (t.crew[2] - s.crew)
    want = math.min(want, t.crew[2] - s.crew)
    if want < 1 then return { ok = false, reason = "crew_full" } end
    local p = _pool(self, s.location, day)
    local n = math.min(want, p.n)
    if n < 1 then return { ok = false, reason = "crew_pool" } end
    local px = n * self.cfg.crew.hire_px
    local ok, err = co.host:debit(px, "crew_hire", _oref(self, args.op_id, "ship:" .. id), "")
    if not ok then return { ok = false, reason = err == "insufficient" and "insufficient" or "failed", px = px } end
    p.n = p.n - n
    s.crew = s.crew + n
    reply = { ok = true, count = n, px = px, crew = s.crew }
    _report(self, day, "fleet.report.crew", { s.name, n, s.crew, t.crew[2] }, 1, id)
  elseif a == "officer" then
    if not (_docked(s) or s.status == "building") then return { ok = false, reason = "ship_busy" } end
    if s.officer ~= nil then return { ok = false, reason = "has_officer" } end
    local role = args.role
    if type(role) ~= "string" or self.cfg.officers.roles[role] == nil then return { ok = false, reason = "bad_role" } end
    if _tierOfStation(self, s.location) < self.cfg.officers.min_station_tier then return { ok = false, reason = "station_tier" } end
    local px = self.cfg.officers.hire_px
    local ok, err = co.host:debit(px, "officer_hire", _oref(self, args.op_id, "ship:" .. id), "")
    if not ok then return { ok = false, reason = err == "insufficient" and "insufficient" or "failed", px = px } end
    local seed = sb2_prng.hash(universe.world_seed or "sb2", "officer", id, day, self.state.next_order_seq)
    local prng = sb2_prng.new(seed)
    local of = self.cfg.officers
    local name = of.first_names[prng:nextInt(1, #of.first_names)] .. " " .. of.last_names[prng:nextInt(1, #of.last_names)]
    s.officer = { role = role, name = name, seed = seed }
    reply = { ok = true, px = px, name = name }
    _report(self, day, "fleet.report.officer", { s.name, name, { k = "fleet.officer." .. role } }, 1, id)
  end
  _remember(self, args.op_id, reply)
  self.dirty = true
  _log(self, "ship " .. id .. " " .. a .. " -> ok")
  return reply
end

-- Internal: rozkaz z argumentov (bez zmeny stavu). Vrati order, nil | nil, reason, extra.
local function _draft(self, universe, fs, day, args, issue)
  local known = _known(universe)
  local kind = args.type
  local ot = self.cfg.orders.types[kind]
  if ot == nil then return nil, "bad_request" end
  if _tierIndex(self, ot.min_tier) > _tierIndex(self, _companyTier(self)) then return nil, "tier", { need = ot.min_tier } end
  if type(args.ships) ~= "table" or #args.ships < 1 or #args.ships > 15 then return nil, "no_ships" end
  local seen, ships, combat, cargo, slowest, heavy = {}, {}, false, false, math.huge, false
  for _, id in ipairs(args.ships) do
    local s = type(id) == "string" and self.state.ships[id] or nil
    if s == nil or seen[id] then return nil, "no_ship", { ship = tostring(id) } end
    seen[id] = true
    if s.order ~= nil then return nil, "ship_busy", { ship = s.name, order = s.order } end
    if kind ~= "return" and not sb2_fleet_orders.isPaid(s) then return nil, "unpaid", { ship = s.name } end
    if s.status ~= "idle" or s.repair_until ~= nil then return nil, "ship_busy", { ship = s.name } end
    local t = self.cfg.types[s.type]
    if t == nil then return nil, "bad_type" end
    if s.crew < t.crew[1] then return nil, "undercrewed", { ship = s.name, crew = s.crew, min = t.crew[1] } end
    if kind ~= "return" and s.condition < self.cfg.orders.cond_return_only then
      return nil, "too_damaged", { ship = s.name, cond = s.condition }
    end
    if t.cargo then cargo = true else combat = true end
    if t.heavy then heavy = true end
    slowest = math.min(slowest, t.speed)
    s.id = id
    ships[#ships + 1] = s
  end
  if ot.needs == "combat" and not combat then return nil, "needs_combat" end
  if ot.needs == "cargo" and not cargo then return nil, "needs_cargo" end
  local o = { type = kind, ships = {} }
  for i, s in ipairs(ships) do o.ships[i] = s.id end
  if ot.route then
    if type(args.from) ~= "string" or type(args.to) ~= "string" or known[args.from] == nil or known[args.to] == nil
        or args.from == args.to then
      return nil, "bad_target"
    end
    o.from, o.to = args.from, args.to
    o.label = _stationName(known[o.from], o.from) .. " > " .. _stationName(known[o.to], o.to)
    if kind == "haul" then
      local exports = known[o.from].exports or {}
      local cat = args.category
      if cat == nil then cat = exports[1] end
      local okc = false
      for _, c in ipairs(exports) do if c == cat then okc = true end end
      if not okc then return nil, "no_cargo" end
      o.category = cat
    end
  else
    if type(args.target) ~= "string" or known[args.target] == nil then return nil, "bad_target" end
    o.target = args.target
    o.label = _stationName(known[o.target], o.target)
    if kind == "patrol" then
      o.quadrant = _quadrant(self, known[o.target])
      if o.quadrant == nil then return nil, "bad_target" end
      o.target = nil
      o.site = args.target
      o.label = tostring(o.quadrant)
    elseif kind == "guard" then
      if not _owned(self, o.target) then return nil, "not_owned" end
    elseif kind == "blockade" then
      if _owned(self, o.target) then return nil, "own_station" end
      local f = sb2_faction_state.sphereOwner(fs, o.target, self.env.factions)
      if f == nil then return nil, "no_owner" end
      o.faction = f
      local active = 0
      for _, x in pairs(self.state.orders) do if x.type == "blockade" then active = active + 1 end end
      local max = self.cfg.orders.max_active_blockades[_companyTier(self)] or 0
      if active >= max then return nil, "blockade_cap", { max = max } end
      if not heavy then
        local s_fleet = sb2_fleet_orders.fleetStrength(self.cfg, ships, "blockade")
        local src = { k = "station_defense", tier = _tierOfStation(self, o.target),
          share = fs.influence[o.target] and fs.influence[o.target][f] or 0 }
        if s_fleet < sb2_fleet_orders.threatOf(self.cfg, src) then return nil, "needs_heavy" end
      end
      local st = _pstate(self).stance[f]
      o.war = not (st ~= nil and st.war ~= nil)
      if o.war and st ~= nil then
        -- primerie po mieri (P1): vojnu blokadou nejde vyhlasit skor
        local truce = st.cooldowns and st.cooldowns.truce or nil
        if type(truce) == "number" and truce > day then return nil, "truce", { faction = f, until_day = truce } end
        -- vyhlasenie vojny porusi pakt / alianciu (sb2_power_host _betray): potvrdenie to musi povedat
        if st.alliance ~= nil then o.betray = "alliance" elseif st.pact ~= nil then o.betray = "pact" end
      end
    end
  end
  local days = nil
  if ot.max_days > 0 then
    days = math.floor(tonumber(args.days) or ot.min_days)
    days = sb2_util.clamp(days, ot.min_days, ot.max_days)
  end
  local site_id = o.from or o.target or o.site
  local travel = 0
  local dist_n = self.env.factions.thresholds.neighbour_distance
  for _, s in ipairs(ships) do
    local d = _dist(_coords(known[s.location]), _coords(known[site_id]))
    if d == math.huge then d = 0 end
    travel = math.max(travel, sb2_fleet_orders.travelDays(self.cfg, d, slowest, dist_n))
  end
  o.travel = travel
  o.days = days
  o.issued_day = day
  o.start_day = day + math.max(1, travel)
  o.end_day = days and (o.start_day + days - 1) or nil
  return o
end

-- Public API (stable): orderPreview { v, uuid, type, ships, from?, to?, target?, days?, category? }
-- -> { ok, odds = { ok, damaged, lost, p_enc, p_win, s_fleet, s_threat }, sources, ships, travel, start_day, end_day,
--    war?, faction?, upkeep } (bez zmeny stavu)
function Host:preview(universe, fs, day, args, co)
  if type(args) ~= "table" then return { ok = false, reason = "bad_request" } end
  local o, why, extra = _draft(self, universe, fs, day, args, false)
  if o == nil then
    local r = { ok = false, reason = why }
    for k, v in pairs(extra or {}) do r[k] = v end
    return r
  end
  local odds, sources, rows = self:odds(o, universe, fs, day)
  local src = {}
  for _, s in ipairs(sources) do
    src[#src + 1] = { k = s.k, p = s.p, s = s.s, id = s.id, f = s.f, main = s == odds.main or nil }
  end
  local upkeep = 0
  for _, s in ipairs(_ships(self, o.ships)) do upkeep = upkeep + sb2_fleet_orders.upkeep(self.cfg, s) end
  return { ok = true, type = o.type, label = o.label, odds = { ok = odds.ok, damaged = odds.damaged, lost = odds.lost,
    p_enc = odds.p_enc, p_win = odds.p_win, s_fleet = odds.s_fleet, s_threat = odds.s_threat }, sources = src,
    ships = rows, travel = o.travel, start_day = o.start_day, end_day = o.end_day, war = o.war or nil,
    betray = o.betray, faction = o.faction, quadrant = o.quadrant, category = o.category, upkeep = math.floor(upkeep + 0.5) }
end

-- Public API (stable): orderIssue { ... ako preview, v, op_id, odds = { ok, damaged, lost } z nahladu, confirm_war? }
-- -> { ok, order_id } | { ok = false, reason = odds_changed, preview } | ship_busy | undercrewed | confirm_war | ...
function Host:issue(universe, fs, day, args, co)
  if not _baseArgs(args) then return { ok = false, reason = "bad_request" } end
  if not _member(self, co, args) then return { ok = false, reason = "not_member" } end
  local old = _replay(self, args.op_id)
  if old ~= nil then return old end
  if sb2_util.count(self.state.orders) >= self.cfg.limits.max_orders then return { ok = false, reason = "order_cap" } end
  local pv = self:preview(universe, fs, day, args, co)
  if not pv.ok then return pv end
  local tol = self.cfg.orders.odds_tolerance_pp / 100
  local seen = type(args.odds) == "table" and args.odds or nil
  if seen == nil or type(seen.ok) ~= "number" or type(seen.lost) ~= "number" or type(seen.damaged) ~= "number"
      or math.abs(seen.ok - pv.odds.ok) > tol + 1e-9 or math.abs(seen.damaged - pv.odds.damaged) > tol + 1e-9
      or math.abs(seen.lost - pv.odds.lost) > tol + 1e-9 then
    return { ok = false, reason = "odds_changed", preview = pv }
  end
  if pv.war and args.confirm_war ~= true then
    return { ok = false, reason = "confirm_war", faction = pv.faction, betray = pv.betray, preview = pv }
  end
  local o = _draft(self, universe, fs, day, args, true)
  o.betray = nil
  local oid = "or_" .. self.state.next_order_seq
  self.state.next_order_seq = self.state.next_order_seq + 1
  o.status = o.travel > 0 and "travel" or "active"
  if o.type == "return" then o.status = "travel" end
  o.issued_by = args.uuid
  o.issued_name = _short(args.name or args.uuid)
  o.days_done = 0
  o.preview = { ok = pv.odds.ok, damaged = pv.odds.damaged, lost = pv.odds.lost, p_enc = pv.odds.p_enc, p_win = pv.odds.p_win }
  self.state.orders[oid] = o
  for _, id in ipairs(o.ships) do
    local s = self.state.ships[id]
    s.order, s.status = oid, "order"
  end
  if o.type == "blockade" and o.war then
    self.env.power:fleetDeclareWar(o.faction, day, o.target)
    _emit(self, { t = "fleet.blockade", d = day, p = { company = _company(self), faction = o.faction, station = o.target } }, 3)
  end
  local reply = { ok = true, order_id = oid, start_day = o.start_day, end_day = o.end_day }
  _remember(self, args.op_id, reply)
  _report(self, day, "fleet.report.issued", { _orderKey(o.type), o.label or "", o.issued_name, _pct(pv.odds.ok),
    _pct(pv.odds.damaged), _pct(pv.odds.lost) }, 1, oid)
  self.dirty = true
  _log(self, "order " .. oid .. " " .. o.type .. " issued by " .. o.issued_name .. " (ok " .. _pct(pv.odds.ok) .. " / damaged "
    .. _pct(pv.odds.damaged) .. " / lost " .. _pct(pv.odds.lost) .. " %, start day " .. o.start_day .. ")")
  return reply
end

-- Public API (stable): orderCancel { v, op_id, uuid, order_id } -> { ok }
function Host:cancel(universe, fs, day, args, co)
  if not _baseArgs(args) or type(args.order_id) ~= "string" then return { ok = false, reason = "bad_request" } end
  if not _member(self, co, args) then return { ok = false, reason = "not_member" } end
  local old = _replay(self, args.op_id)
  if old ~= nil then return old end
  local o = self.state.orders[args.order_id]
  if o == nil then return { ok = false, reason = "no_order" } end
  local known = _known(universe)
  local label = o.label
  _endOrder(self, args.order_id, day, "cancelled", o.status == "active" and o.type == "escort" and o.from or nil)
  local reply = { ok = true }
  _remember(self, args.op_id, reply)
  _report(self, day, "fleet.report.cancelled", { _orderKey(o.type), label or "", _short(args.name or args.uuid) }, 1, args.order_id)
  _log(self, "order " .. args.order_id .. " cancelled")
  local _ = known
  return reply
end

-- Public API (stable)
-- Jedna sprava pultu: kind = list|buy|ship|preview|issue|cancel. co = aktivna firma alebo nil (iba citanie).
function Host:message(kind, universe, fs, day, args, co)
  if not self:isEnabled() then return { ok = false, reason = "disabled" } end
  args = type(args) == "table" and args or {}
  if co ~= nil then self:_adopt(co) end
  if kind == "list" then return self:list(universe, fs, day, args, co) end
  if co == nil then return { ok = false, reason = "no_company" } end
  if kind == "preview" then return self:preview(universe, fs, day, args, co) end
  if kind == "buy" then return self:buy(universe, fs, day, args, co) end
  if kind == "ship" then return self:ship(universe, fs, day, args, co) end
  if kind == "issue" then return self:issue(universe, fs, day, args, co) end
  if kind == "cancel" then return self:cancel(universe, fs, day, args, co) end
  return { ok = false, reason = "bad_request" }
end

-- ---------------------------------------------------------------------------------------------
-- admin (testy v hre) a zrkadlo
-- ---------------------------------------------------------------------------------------------

-- Public API (stable)
-- `/sb2 power fleet ...` (docs/in-game-test-checklist.md blok 24). words = { "fleet", sub, arg }. Vrati { key, params }.
-- Clen: fleet (prehlad). Admin: give <typ> (lod zadarmo, hotova s plnou posadkou na aktualnej stanici),
-- money <px> (kredit do fondu, riadok admin_grant), resolve (vsetky aktivne rozkazy sa vyhodnotia hned este raz).
function Host:command(universe, fs, day, args, co)
  if not self:isEnabled() then return { key = "fleet.cmd.disabled" } end
  local words = args.words or {}
  local sub = type(words[2]) == "string" and string.lower(words[2]) or "status"
  self:_adopt(co)
  if sub == "status" then
    local parts = {}
    for _, id in ipairs(sb2_util.sortedKeys(self.state.ships)) do
      local s = self.state.ships[id]
      parts[#parts + 1] = id .. " " .. s.name .. " " .. s.type .. " " .. s.status .. " c" .. s.condition .. " crew " .. s.crew
        .. (sb2_fleet_orders.isPaid(s) and "" or (" unpaid" .. s.unpaid_days .. "d")) .. " @" .. s.location .. (s.order and (" " .. s.order) or "")
    end
    local orders = {}
    for _, oid in ipairs(sb2_util.sortedKeys(self.state.orders)) do
      local o = self.state.orders[oid]
      orders[#orders + 1] = oid .. " " .. o.type .. " " .. o.status .. " " .. tostring(o.last_result or "-")
    end
    return { key = "fleet.cmd.status", params = { _companyTier(self), string.format("%g", _used(self)), _cap(self),
      #parts > 0 and table.concat(parts, "; ") or "-", #orders > 0 and table.concat(orders, "; ") or "-" } }
  end
  if args.admin ~= true then return { key = "diag.error.notAdmin", params = { "power fleet " .. sub } } end
  if sub == "give" then
    local type_id = type(words[3]) == "string" and string.lower(words[3]) or ""
    if self.cfg.types[type_id] == nil then return { key = "fleet.cmd.usage" } end
    -- aktualna stanica admina, inak prva znama (test bez terminalu)
    local here = _here(self, universe, { uuid = args.uuid }) or sb2_util.sortedKeys(_known(universe))[1]
    if here == nil then return { key = "power.cmd.nostation" } end
    local id, s = _addShip(self, type_id, here, day, 0, true)
    _report(self, day, "fleet.report.ready", { s.name, _stationName(_known(universe)[here], here) }, 2, id)
    _log(self, "admin: give " .. type_id .. " " .. id .. " (" .. s.name .. ") at " .. here)
    return { key = "fleet.cmd.give", params = { s.name, type_id, here } }
  end
  if sub == "money" then
    local n = math.floor(tonumber(words[3]) or 0)
    if n < 1 or n > 10000000 or co == nil then return { key = "fleet.cmd.usage" } end
    local seq = self.env.power:fleetAdminSeq()
    -- admin_seq zacina s novym stavom mocnosti (nova firma) znova od 1: ref nesie id firmy
    local ok, err = _booked(co.host:credit(n, "admin_grant", "admin:" .. _short(co.api.realId(co.state) or "-") .. ":" .. day
      .. ":" .. seq, ""))
    if not ok then return { key = "fleet.cmd.failed", params = { tostring(err) } } end
    _log(self, "admin: money +" .. n .. " px to the company fund")
    return { key = "fleet.cmd.money", params = { n } }
  end
  if sub == "resolve" then
    local known = _known(universe)
    local deltas, acc, n = {}, _newAcc(), 0
    local seq = self.env.power:fleetAdminSeq()
    for _, oid in ipairs(sb2_util.sortedKeys(self.state.orders)) do
      local o = self.state.orders[oid]
      if o ~= nil and o.status == "active" then
        o.id = oid
        _resolve(self, co, o, day, universe, fs, known, deltas, acc, "admin" .. seq)
        n = n + 1
      end
    end
    -- vplyv z admin vyhodnotenia ide do FIS az s dalsim dnom (mocnost ho zaradi ako odlozenu upravu)
    for _, d in ipairs(deltas) do self.env.power:fleetQueueDelta(d.station_id, d.faction, d.delta) end
    self.dirty = true
    _log(self, "admin: resolve " .. n .. " active order(s) now")
    return { key = "fleet.cmd.resolve", params = { n } }
  end
  return { key = "fleet.cmd.usage" }
end

-- Public API (stable)
-- Zrkadlo `fr` (F4) pre radio: { n = posledne cislo hlasenia s >= 2, m = uuid clenov, r = posledne hlasenia s >= 2 }.
function Host:mirrorEntries()
  local out = {}
  if not self:isEnabled() then return out end
  local r = {}
  for i = #self.state.reports, 1, -1 do
    local e = self.state.reports[i]
    if e.s >= 2 then table.insert(r, 1, { n = e.n, d = e.d, k = e.k, p = e.p }) end
    if #r >= self.cfg.limits.radio then break end
  end
  local members = {}
  for i = 1, math.min(#self.members, 16) do members[i] = self.members[i] end
  out["fr"] = { n = r[#r] and r[#r].n or 0, m = members, r = r }
  return out
end

-- Public API (stable): zapise stav ak sa zmenil; true = zapisane
function Host:save()
  if not self:isEnabled() or not self.dirty then return false end
  local ok, err = pcall(function()
    for _, s in pairs(self.state.ships) do s.id = nil end
    for _, o in pairs(self.state.orders) do o.id = nil end
    local size = sb2_fleet_state.trim(self.state, self.cfg)
    if size > self.cfg.limits.state_max_bytes then _log(self, "warning: state still " .. size .. " B over the limit", "warn") end
    sb2_fleet_state.validate(self.state)
    self.env.inner.save(sb2_fleet_state.KEY, self.state)
  end)
  if not ok then
    _log(self, "error: cannot save '" .. sb2_fleet_state.KEY .. "': " .. tostring(err) .. " (kept in memory)", "error")
    return false
  end
  self.dirty = false
  return true
end

_G["sb2_fleet_host"] = sb2_fleet_host
return sb2_fleet_host
