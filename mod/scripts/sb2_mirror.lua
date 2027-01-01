-- mod/scripts/sb2_mirror.lua
-- Co-op zrkadlenie stavu (OpenStarbound F4, universe.broadcast): server posiela klientom kompaktny
-- verzovany snapshot/delta frakcneho stavu a prehladu stanic; klient ho drzi v pamati (ziadny zapis
-- do storage servera) a panel z neho kresli okamzite (fallback zostava request cesta).
-- Cisty modul, ziadne engine API (transport robi sb2_universe_host / sb2_economy_host).
-- Model: stav = ploska mapa kluc -> hodnota ("m" meta, "f/<frakcia>", "e/<event>", "i/<stanica>",
-- "s/<stanica>"). Server drzi podpis (kanonicka serializacia) kazdeho kluca; publish() posle iba zmenene
-- kluce (set) a zmazane (del). Kazda sprava ma seq (+1 na spravu), epoch (id serverovej session),
-- version v. Sprava nad limit (mirror_max_bytes) sa deli na casti (part/parts, more); nikdy sa ticho
-- nezahodi: priliš velky delta -> `reset` marker (klient si vypyta full), priliš velka polozka ->
-- error v logu + meta.dropped (klient pouzije request cestu), priliš velky full -> truncated flag.
-- Klient: full ma seq = seq servera v case snapshotu, deltas s seq <= to sa ignoruju, seq+1 sa
-- aplikuje, vacsie = diera -> resync (backoff). Ciastocne (partial) data sa panelu nevydavaju.
-- Wire schema (prefix `sb2.mirror.`): viz docs/coop-mirror.md.
-- Used by: sb2_universe_host (server), sb2_economy_host (klient), testy
-- Performance: publish() O(stanice) raz za throttle interval (cold path); klient O(zmenene kluce)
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
local sb2_host_protocol = sb2_load("sb2_host_protocol")

local sb2_mirror = {}

sb2_mirror.SCHEMA_VERSION = 1
local MIRROR = sb2_host_protocol.MIRROR
local FACTION_STATE_SCHEMA = 1  -- sb2_faction_state.SCHEMA_VERSION (mirror drzi iba pohlad, nie persistentny stav)

-- Internal: poradie klucov v spravach (dolezite prve, aby orezany full stratil najmenej)
local function _prio(key)
  if key == "m" then return 0 end
  local p = key:sub(1, 2)
  if p == "f/" then return 1 elseif p == "e/" then return 2 elseif p == "i/" then return 3 end
  if key == "lm" or p == "l/" then return 5 end  -- dennik udalosti: pri orezanom full snapshote odpadne ako prvy
  return 4
end

local function _sortedKeys(set)
  local keys = {}
  for k in pairs(set) do keys[#keys + 1] = k end
  table.sort(keys, function(a, b)
    local pa, pb = _prio(a), _prio(b)
    if pa ~= pb then return pa < pb end
    return a < b
  end)
  return keys
end

-- Internal: kanonicka serializacia (zoradene kluce) na porovnanie hodnot
local function _sigInto(v, buf)
  local t = type(v)
  if t == "table" then
    buf[#buf + 1] = "{"
    local keys = sb2_util.sortedKeys(v)
    for i = 1, #keys do
      buf[#buf + 1] = tostring(keys[i])
      buf[#buf + 1] = ":"
      _sigInto(v[keys[i]], buf)
      buf[#buf + 1] = ","
    end
    buf[#buf + 1] = "}"
  elseif t == "string" then
    buf[#buf + 1] = string.format("%q", v)
  else
    buf[#buf + 1] = tostring(v)
  end
end
local function _sig(v)
  local buf = {}
  _sigInto(v, buf)
  return table.concat(buf)
end

local function _round3(x)
  if type(x) ~= "number" then return x end
  return math.floor(x * 1000 + 0.5) / 1000
end

local function _isInt(v) return type(v) == "number" and v == math.floor(v) and v == v end

-- Public API (stable)
-- Ploska mapa kluc -> hodnota zo serverovho universe + faction stavu. Kopie (server si ju smie
-- ponechat). Ceny stanic: `s/<id>.p` = availability per kategoria (1.0 = normal, < 1 = nedostatok; denny krok a dorucenia).
-- Volitelny treti argument `event_log` (sb2_event_log instancia): pridava `l/<n>` (poslednych mirror_tail
-- zaznamov s mirror = true) a `lm` = { last, disabled } (docs/event-log.md 6.2).
function sb2_mirror.collect(universe, faction, event_log, extra)
  sb2_util.require(type(universe) == "table" and type(universe.known_stations) == "table",
    "mirror.collect: universe state required")
  sb2_util.require(type(faction) == "table" and type(faction.influence) == "table"
    and type(faction.factions) == "table" and type(faction.events) == "table" and type(faction.day) == "number",
    "mirror.collect: faction state required")
  local e = {}
  e["m"] = { d = universe.economy_last_day or 0, fd = faction.day, u = universe.universe_id }
  for i = 1, #universe.known_stations do
    local rec = universe.known_stations[i]
    sb2_util.require(type(rec.station_id) == "string", "mirror.collect: station without station_id")
    local s = { d = rec.snapshot_day }
    if type(rec.world_coords) == "table" then s.c = sb2_util.deepCopy(rec.world_coords) end
    if type(rec.category_snapshot) == "table" then
      s.p = {}
      for category, v in pairs(rec.category_snapshot) do s.p[category] = _round3(v) end
    end
    e["s/" .. rec.station_id] = s
  end
  -- konvoje (M7, kompaktne): c/<id> = { s = zdroj, d = ciel, f = frakcia, c = kategoria, a = odchod,
  -- r = prichod, m = sila, b = blokada, [k, kn, rs, x = riziko a strata] }; stav (na ceste/dorazil) si klient odvodi z m.d. Pocet je
  -- ohraniceny max_active_convoys + retenciou, zmazane konvoje zmiznu cez del.
  for i = 1, #(universe.trade_flows or {}) do
    local c = universe.trade_flows[i]
    sb2_util.require(type(c.id) == "string", "mirror.collect: convoy without id")
    local row = { s = c.source_station, d = c.dest_station, f = c.faction, c = c.category,
      a = c.depart_day, r = c.arrive_day, m = _round3(c.magnitude), b = c.blocked_by }
    -- convoy-escort 8.5: k = riziko v %, kn = riziko pri prichode (ak kleslo), x = "l" prepadnuty,
    -- rs = dovody rizika (iba rizikove konvoje)
    if c.risk then
      row.k = sb2_util.round(100 * c.risk.p)
      if c.risk.now then row.kn = sb2_util.round(100 * c.risk.now) end
      row.rs = {}
      for n = 1, #c.risk.src do
        local s = c.risk.src[n]
        row.rs[n] = { s = s.k, f = s.f or s.id, p = sb2_util.round(100 * s.p) }
      end
    end
    if c.status == "lost" then row.x = "l" end
    e["c/" .. c.id] = row
  end
  for sid, row in pairs(faction.influence) do e["i/" .. sid] = sb2_util.deepCopy(row) end
  for fid, f in pairs(faction.factions) do e["f/" .. fid] = sb2_util.deepCopy(f) end
  for i = 1, #faction.events do
    local ev = faction.events[i]
    -- iba aktivne eventy (ako sb2_faction_state.activeEvents); expirovane zmiznu cez del
    if ev.expires_day > faction.day then
      sb2_util.require(type(ev.id) == "string", "mirror.collect: event without id")
      e["e/" .. ev.id] = sb2_util.deepCopy(ev)
    end
  end
  if event_log ~= nil then
    local tail = event_log:mirrorTail()
    for i = 1, #tail do e["l/" .. tail[i].n] = sb2_util.deepCopy(tail[i]) end
    e["lm"] = event_log:mirrorMeta()
  end
  for k, v in pairs(extra or {}) do
    if k == "m.sg" then e["m"].sg = v  -- geometria sektorov je pole meta (named-sectors.md 11.4)
    else e[k] = v end                  -- zmluvy `k/<id>` (sb2_contract_view.mirrorEntries)
  end
  return e
end

-- Public API (stable)
-- Z mapy klucov postavi { state, stations, day } pre sb2_faction_view.build (rovnaky tvar ako
-- sb2_host_core:factionsView). Chyba pri znetvorenych datach = error.
function sb2_mirror.toFactionsView(entries)
  local m = entries["m"]
  sb2_util.require(type(m) == "table" and type(m.fd) == "number", "mirror: meta entry missing")
  local state = { schema_version = FACTION_STATE_SCHEMA, day = m.fd, factions = {}, influence = {},
    events = {}, next_event_seq = 1, migration_history = {} }
  local sids = {}
  for key, v in pairs(entries) do
    local p, id = key:sub(1, 2), key:sub(3)
    if p == "f/" then state.factions[id] = v
    elseif p == "i/" then state.influence[id] = v
    elseif p == "e/" then state.events[#state.events + 1] = v
    elseif p == "s/" then sids[#sids + 1] = id end
  end
  table.sort(state.events, function(a, b) return a.id < b.id end)
  table.sort(sids)
  local stations = {}
  for i = 1, #sids do
    stations[i] = { station_id = sids[i], world_coords = entries["s/" .. sids[i]].c }
  end
  return { state = state, stations = stations, day = m.fd }
end

-- ---------------------------------------------------------------------------------------------
-- Server
-- ---------------------------------------------------------------------------------------------
local Server = {}
Server.__index = Server

local function _jsonSize(v) return sb2_storage.estimateJsonSize(v) end

-- Public API (stable)
-- opts = { epoch = string, max_bytes, max_delta_parts, max_full_parts, log(msg, level) }
function sb2_mirror.newServer(opts)
  sb2_util.require(type(opts) == "table", "mirror server: opts required")
  sb2_util.require(type(opts.epoch) == "string" and #opts.epoch > 0, "mirror server: epoch required")
  for _, name in ipairs({ "max_bytes", "max_delta_parts", "max_full_parts" }) do
    sb2_util.require(_isInt(opts[name]) and opts[name] >= 1, "mirror server: " .. name .. " must be an integer >= 1")
  end
  sb2_util.require(opts.max_bytes >= 1024, "mirror server: max_bytes must be >= 1024")
  sb2_util.require(type(opts.log) == "function", "mirror server: log required")
  return setmetatable({ o = opts, epoch = opts.epoch, seq = 0, entries = {}, sigs = {}, baselined = false,
    logged_oversize = {} }, Server)
end

-- Internal: pevna rezia spravy bez poloziek (header + slack na cisla)
local function _overhead(self, name)
  return #name + _jsonSize({ v = 1, epoch = self.epoch, seq = 999999999, kind = "delta", day = 99999999,
    part = 999, parts = 999, more = true, truncated = true, set = {}, del = {} }) + 16
end

-- Internal: rozdeli polozky na chunky pod limit. items = { {set=key,value=v,size=n} | {del=key,size=n} }
-- Vrati chunks, oversize_count (polozky sa nikdy nedostanu do chunku, volajuci ich uz odfiltroval).
local function _pack(self, name, items)
  local budget = self.o.max_bytes - _overhead(self, name)
  local chunks, cur, used = {}, nil, 0
  for i = 1, #items do
    local it = items[i]
    if cur == nil or used + it.size > budget then
      cur, used = { set = {}, del = {} }, 0
      chunks[#chunks + 1] = cur
    end
    if it.del ~= nil then cur.del[#cur.del + 1] = it.del else cur.set[it.set] = it.value end
    used = used + it.size
  end
  return chunks
end

-- Internal: polozka, ktora sama nevojde do limitu, sa nezrkadli (log + meta.dropped)
local function _dropOversize(self, entries)
  local budget = self.o.max_bytes - _overhead(self, MIRROR.delta) - 8
  local dropped = 0
  for k, v in pairs(entries) do
    if _jsonSize(k) + _jsonSize(v) + 2 > budget then
      entries[k] = nil
      dropped = dropped + 1
      if not self.logged_oversize[k] then
        self.logged_oversize[k] = true
        self.o.log("[SB2_MIRROR] error: entry '" .. k .. "' is too large for one message (limit "
          .. self.o.max_bytes .. " B), not mirrored; clients use the request path for it", "error")
      end
    end
  end
  if dropped > 0 then entries["m"].dropped = dropped end
  return dropped
end

-- Public API (stable)
-- Nastavi vychodiskovy stav bez sprav (start servera: ziadny klient nema co dostat).
function Server:baseline(entries)
  _dropOversize(self, entries)
  self.sigs = {}
  for k, v in pairs(entries) do self.sigs[k] = _sig(v) end
  self.entries, self.baselined = entries, true
end

-- Internal
local function _resetMessage(self, reason, extra)
  self.seq = self.seq + 1
  local args = { v = sb2_mirror.SCHEMA_VERSION, epoch = self.epoch, seq = self.seq, reason = reason }
  for k, v in pairs(extra or {}) do args[k] = v end
  return { name = MIRROR.reset, args = args }
end

-- Public API (stable)
-- Porovna nove entries s poslednym stavom a vrati zoznam sprav { name, args } na broadcast
-- (prazdny = ziadna zmena). Velky delta (> max_delta_parts casti) sa nahradi `reset` markerom
-- (klienti si vypytaju full) a zaloguje; stav servera sa aj tak posunie.
function Server:publish(entries)
  if not self.baselined then self:baseline(entries); return {} end
  _dropOversize(self, entries)
  local new_sigs, set, nset, del = {}, {}, 0, {}
  for k, v in pairs(entries) do
    local s = _sig(v)
    new_sigs[k] = s
    if self.sigs[k] ~= s then set[k] = v; nset = nset + 1 end
  end
  for k in pairs(self.sigs) do
    if entries[k] == nil then del[#del + 1] = k end
  end
  table.sort(del)
  self.sigs, self.entries = new_sigs, entries
  if nset == 0 and #del == 0 then return {} end
  local items = {}
  for i = 1, #del do items[#items + 1] = { del = del[i], size = _jsonSize(del[i]) + 1 } end
  local keys = _sortedKeys(set)
  for i = 1, #keys do
    items[#items + 1] = { set = keys[i], value = set[keys[i]], size = _jsonSize(keys[i]) + _jsonSize(set[keys[i]]) + 2 }
  end
  local chunks = _pack(self, MIRROR.delta, items)
  if #chunks > self.o.max_delta_parts then
    self.o.log("[SB2_MIRROR] warning: delta needs " .. #chunks .. " parts (max " .. self.o.max_delta_parts
      .. "), sending a resync marker instead", "warn")
    return { _resetMessage(self, "delta_too_large", { parts = #chunks }) }
  end
  local out, day = {}, entries["m"].d
  for i = 1, #chunks do
    self.seq = self.seq + 1
    local args = { v = sb2_mirror.SCHEMA_VERSION, epoch = self.epoch, seq = self.seq, kind = "delta", day = day,
      part = i, parts = #chunks, more = i < #chunks }
    if next(chunks[i].set) ~= nil then args.set = chunks[i].set end
    if #chunks[i].del > 0 then args.del = chunks[i].del end
    if #MIRROR.delta + _jsonSize(args) > self.o.max_bytes then
      -- poistka (odhad velkosti sa nesmie rozist so skutocnostou): radsej resync nez zahodena sprava
      self.o.log("[SB2_MIRROR] error: delta part " .. i .. " exceeds " .. self.o.max_bytes
        .. " B after packing, sending a resync marker", "error")
      return { _resetMessage(self, "size_estimate") }
    end
    out[#out + 1] = { name = MIRROR.delta, args = args }
  end
  return out
end

-- Public API (stable)
-- Full snapshot pre jedneho klienta: zoznam sprav (casti) so seq = aktualne seq servera.
-- Viac casti ako max_full_parts: orezane, posledna cast ma truncated = true a zaloguje sa error.
function Server:fullMessages()
  local keys = _sortedKeys(self.entries)
  local items = {}
  for i = 1, #keys do
    local v = self.entries[keys[i]]
    items[i] = { set = keys[i], value = v, size = _jsonSize(keys[i]) + _jsonSize(v) + 2 }
  end
  local chunks = _pack(self, MIRROR.full, items)
  local truncated = false
  if #chunks > self.o.max_full_parts then
    truncated = true
    for i = #chunks, self.o.max_full_parts + 1, -1 do chunks[i] = nil end
    self.o.log("[SB2_MIRROR] error: full snapshot does not fit in " .. self.o.max_full_parts
      .. " parts, sending it truncated (clients fall back to the request path)", "error")
  end
  local out, day = {}, self.entries["m"].d
  for i = 1, #chunks do
    local args = { v = sb2_mirror.SCHEMA_VERSION, epoch = self.epoch, seq = self.seq, kind = "full", day = day,
      part = i, parts = #chunks, more = i < #chunks, set = chunks[i].set }
    if truncated and i == #chunks then args.truncated = true end
    out[i] = { name = MIRROR.full, args = args }
  end
  return out
end

-- Public API (stable)
-- Samostatny marker "potrebny resync" (napr. broadcast bol odmietnuty enginom).
function Server:resetMessage(reason)
  return _resetMessage(self, reason)
end

-- ---------------------------------------------------------------------------------------------
-- Klient
-- ---------------------------------------------------------------------------------------------
local Client = {}
Client.__index = Client

-- Public API (stable)
-- opts = { log, cooldown_seconds, initial_wait_seconds, max_pending (default 64) }
function sb2_mirror.newClient(opts)
  sb2_util.require(type(opts) == "table" and type(opts.log) == "function", "mirror client: opts.log required")
  sb2_util.require(type(opts.cooldown_seconds) == "number" and opts.cooldown_seconds > 0,
    "mirror client: cooldown_seconds must be > 0")
  sb2_util.require(type(opts.initial_wait_seconds) == "number" and opts.initial_wait_seconds >= 0,
    "mirror client: initial_wait_seconds must be >= 0")
  return setmetatable({ o = opts, epoch = nil, seq = nil, entries = {}, staging = nil, pending = {},
    partial = false, truncated = false, need = nil, t = 0, armed_at = nil, last_req = nil, inflight = false,
    tries = 0, unsupported = false, applied = 0 }, Client)
end

-- Internal
local function _need(self, reason)
  if self.need == nil then
    self.need = reason
    self.last_req = nil
    self.tries = 0
    self.o.log("[SB2_MIRROR] warning: mirror out of sync (" .. reason .. "), asking the server for a snapshot", "warn")
  end
end

-- Internal: overi hlavicku; vrati true alebo false + dovod (nikdy ticho: volajuci loguje)
local function _check(self, args, with_parts)
  if type(args) ~= "table" then return false, "payload is not a table" end
  if args.v ~= sb2_mirror.SCHEMA_VERSION then
    if not self.unsupported then
      self.unsupported = true
      self.o.log("[SB2_MIRROR] warning: server mirror schema v" .. tostring(args.v) .. " is not supported (client v"
        .. sb2_mirror.SCHEMA_VERSION .. "), mirror disabled, request path is used", "warn")
    end
    return false, nil
  end
  if type(args.epoch) ~= "string" or #args.epoch == 0 then return false, "epoch missing" end
  if not _isInt(args.seq) or args.seq < 0 then return false, "seq must be an integer >= 0" end
  if with_parts then
    if not (_isInt(args.part) and _isInt(args.parts) and args.part >= 1 and args.part <= args.parts) then
      return false, "part/parts invalid"
    end
    if args.set ~= nil and type(args.set) ~= "table" then return false, "set must be a table" end
  end
  return true
end

-- Public API (stable)
-- Spusti sledovanie (klient je v standby a server ma mirror): odtial bezi lehota na prvy snapshot.
function Client:arm()
  if self.armed_at == nil then self.armed_at = self.t end
end

-- Internal: aplikuje delta (seq uz overene)
local function _apply(self, args)
  if type(args.set) == "table" then
    for k, v in pairs(args.set) do self.entries[k] = v end
  end
  if type(args.del) == "table" then
    for i = 1, #args.del do self.entries[args.del[i]] = nil end
  end
  self.seq = args.seq
  self.partial = args.more == true
  self.applied = self.applied + 1
end

-- Internal: delta po overeni stavu (seq pravidlo)
local function _deltaNow(self, args)
  if args.epoch ~= self.epoch then _need(self, "epoch_changed"); return end
  if args.seq <= self.seq then return end  -- duplikat / starsie ako snapshot
  if args.seq ~= self.seq + 1 then _need(self, "gap " .. self.seq .. "->" .. args.seq); return end
  _apply(self, args)
end

-- Public API (stable)
-- Handler pre `sb2.mirror.full` (jedna cast). Vrati true ak sprava bola prijata.
function Client:onFull(args)
  local ok, why = _check(self, args, true)
  if not ok then
    if why then self.o.log("[SB2_MIRROR] warning: bad full snapshot ignored: " .. why, "warn"); _need(self, "bad_payload") end
    return false
  end
  if args.part == 1 then
    self.staging = { epoch = args.epoch, seq = args.seq, parts = args.parts, got = 0, entries = {}, t0 = self.t }
  end
  local st = self.staging
  if st == nil or st.epoch ~= args.epoch or st.seq ~= args.seq or st.parts ~= args.parts or args.part ~= st.got + 1 then
    self.staging = nil
    _need(self, "full_part_gap")
    return false
  end
  if args.set then for k, v in pairs(args.set) do st.entries[k] = v end end
  st.got = args.part
  if args.part < st.parts then return true end
  -- posledna cast: atomicky vymena stavu
  self.entries, self.epoch, self.seq = st.entries, st.epoch, st.seq
  self.staging, self.partial, self.truncated = nil, false, args.truncated == true
  self.need, self.last_req, self.tries = nil, nil, 0
  local pend = self.pending
  self.pending = {}
  table.sort(pend, function(a, b) return a.seq < b.seq end)
  for i = 1, #pend do
    if self.need == nil then _deltaNow(self, pend[i]) end
  end
  if self.truncated then
    self.o.log("[SB2_MIRROR] warning: server snapshot is truncated, request path is used for the panel", "warn")
  end
  return true
end

-- Public API (stable)
-- Handler pre `sb2.mirror.delta`. Pred prvym snapshotom (alebo pocas jeho skladania) sa
-- deltas drzia v malom buffri (max_pending) a prehraju sa po snapshote.
function Client:onDelta(args)
  local ok, why = _check(self, args, true)
  if not ok then
    if why then self.o.log("[SB2_MIRROR] warning: bad delta ignored: " .. why, "warn"); _need(self, "bad_payload") end
    return false
  end
  if self.need ~= nil then return false end  -- cakame na full, delty by boli zastarale
  if self.seq == nil or self.staging ~= nil then
    local p = self.pending
    p[#p + 1] = args
    local cap = self.o.max_pending or 64
    while #p > cap do table.remove(p, 1) end
    return true
  end
  _deltaNow(self, args)
  return true
end

-- Public API (stable)
-- Handler pre `sb2.mirror.reset` (server: "potrebny resync").
function Client:onReset(args)
  local ok, why = _check(self, args, false)
  if not ok then
    if why then self.o.log("[SB2_MIRROR] warning: bad reset ignored: " .. why, "warn"); _need(self, "bad_payload") end
    return false
  end
  self.pending, self.staging = {}, nil
  _need(self, "server_reset:" .. tostring(args.reason))
  return true
end

-- Public API (stable)
-- Volaj z update(dt). Vrati nil alebo { reason, seq, epoch } = posli `UMSG.mirrorResync` serveru
-- (potom onResyncReply). Opakuje s backoffom (cooldown * 2^tries, max x8), kym nepride full.
function Client:poll(dt)
  self.t = self.t + dt
  if self.unsupported or self.armed_at == nil then return nil end
  local wait = self.o.initial_wait_seconds
  if self.staging ~= nil and self.t - self.staging.t0 > wait then
    self.staging = nil
    _need(self, "full_stalled")
  end
  if self.seq == nil and self.need == nil and self.staging == nil and self.t - self.armed_at >= wait then
    _need(self, "no_snapshot")
  end
  if self.need == nil or self.inflight then return nil end
  local gap = self.o.cooldown_seconds * math.min(2 ^ self.tries, 8)
  if self.last_req ~= nil and self.t - self.last_req < gap then return nil end
  self.last_req, self.inflight = self.t, true
  self.tries = self.tries + 1
  return { reason = self.need, seq = self.seq, epoch = self.epoch }
end

-- Public API (stable)
-- Odpoved servera na resync request (ok = promise uspel, reply = vysledok alebo text chyby).
function Client:onResyncReply(ok, reply)
  self.inflight = false
  if ok and type(reply) == "table" and reply.ok == true then return true end
  local why = ok and (type(reply) == "table" and tostring(reply.reason) or "bad reply") or tostring(reply)
  self.o.log("[SB2_MIRROR] warning: resync request not accepted (" .. why .. "), will retry", "warn")
  return false
end

-- Public API (stable)
-- Pohlad pre panel: { ok, source, seq, epoch, day, state, stations, station } alebo
-- { ok = false, reason } (ziadny/ciastocny/zastaraly/orezany snapshot = panel pouzije request cestu).
-- station_id (volitelne) doplni `station = { registered, snapshot_day, day }`.
function Client:view(station_id)
  if self.unsupported then return { ok = false, reason = "unsupported_version" } end
  if self.seq == nil then return { ok = false, reason = "no_snapshot" } end
  if self.need ~= nil then return { ok = false, reason = "stale" } end
  if self.partial or self.staging ~= nil then return { ok = false, reason = "partial" } end
  if self.truncated then return { ok = false, reason = "truncated" } end
  local m = self.entries["m"]
  if type(m) ~= "table" then return { ok = false, reason = "no_meta" } end
  if (m.dropped or 0) > 0 then return { ok = false, reason = "incomplete" } end
  local ok, v = pcall(sb2_mirror.toFactionsView, self.entries)
  if not ok then
    self.o.log("[SB2_MIRROR] warning: mirror data cannot be shown: " .. tostring(v), "warn")
    return { ok = false, reason = "bad_data" }
  end
  local out = { ok = true, source = "mirror", seq = self.seq, epoch = self.epoch, day = v.day,
    economy_day = m.d, state = v.state, stations = v.stations }
  if type(station_id) == "string" then
    local s = self.entries["s/" .. station_id]
    out.station = { registered = s ~= nil, snapshot_day = s and s.d or nil, day = m.d }
  end
  return out
end

-- Public API (stable)
function Client:stats()
  local n = 0
  for _ in pairs(self.entries) do n = n + 1 end
  return { seq = self.seq, epoch = self.epoch, entries = n, need = self.need, applied = self.applied }
end

_G["sb2_mirror"] = sb2_mirror
return sb2_mirror
