-- mod/scripts/sb2_event_log.lua
-- Galaxy Event Log (docs/event-log.md): append-only dennik udalosti galaxie. Cisty modul, ziadne
-- engine API; storage je injectovany backend (load/save/delete/keys/flush), v hre je to vlastne
-- 4 MiB mod storage (mod_history, `sb2_history_store`) alebo namespace v hlavnom mod storage.
-- Zaznam: { n, d, t, s, p = {parametre}, c = {priciny n}, sub = {subjekty} }; text sa neuklada,
-- vykresli ho klient z i18n kluca `event.<t>` (formatArgs). Zapisovatel je jedine universe host
-- (sb2_event_emit). Denník nie je zdroj pravdy: ziadne herne rozhodnutie z neho necita.
-- Ulozenie: manifest `sb2_event_log` + segmenty `sb2_event_log__seg_<k>` (hot ring) a
-- `sb2_event_log__chr_<k>` (dlhodoba vrstva, kronika). Zapis iba otvoreneho segmentu a manifestu.
-- Chyby: denník sa pri poruche VYPNE (disabled, hlasny error), ekonomiku nikdy nezastavi.
-- Used by: sb2_event_emit, sb2_universe_host, sb2_mirror (cez mirrorTail), testy
-- Performance: append desiatky us; kompakcia raz za ~50 zaznamov; query iba pri otvoreni panelu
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
local sb2_config = sb2_load("sb2_config")
local sb2_storage = sb2_load("sb2_storage")

local sb2_event_log = {}

sb2_event_log.SCHEMA_VERSION = 1
sb2_event_log.TYPES_PATH = "/configs/sb2_event_types.config"
sb2_event_log.CONFIG_PATH = "/configs/sb2_event_log.config"
sb2_event_log.MANIFEST_KEY = "sb2_event_log"
sb2_event_log.UNKNOWN_PLAYER = "?"  -- hodnota `player`, ked merchant hook meno neposlal

local SEG_PREFIX = "sb2_event_log__seg_"
local CHR_PREFIX = "sb2_event_log__chr_"
local OWN_PREFIX = "sb2_event_log__"
local BAK_PREFIX = "sb2_event_log_bak_"
local SEG_OVERHEAD = 64      -- schema_version, k, events obal (odhad bajtov)
local MAX_STRING = 64
local MAX_PARAMS = 8
local MAX_CAUSES = 3
local MAX_SUBJECTS = 4

local SIMPLE_KINDS = { faction = true, station = true, system = true, item = true, player = true,
  text = true, number = true, percent = true, day = true,
  sector_title = true }  -- spec titulu sektora (sb2_sector_view.titleText)
local SUBJECT_PREFIX = { station = "st:", faction = "fac:", system = "sys:", player = "pl:" }

-- Internal
local function _isInt(v) return type(v) == "number" and v == v and v == math.floor(v) and v > -1e15 and v < 1e15 end
local function _isFinite(v) return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge end
local function _round(v, places)
  local m = 10 ^ (places or 0)
  return math.floor(v * m + 0.5) / m
end

-- ---------------------------------------------------------------------------------------------
-- Register typov a config
-- ---------------------------------------------------------------------------------------------

-- Internal: rozparsuje druh parametra -> { base, values = set, prefix }
local function _parseKind(kind)
  if type(kind) ~= "string" then return nil end
  if SIMPLE_KINDS[kind] then return { base = kind } end
  if kind:sub(1, 5) == "enum:" then
    local set, n = {}, 0
    for v in kind:sub(6):gmatch("[^|]+") do set[v] = true; n = n + 1 end
    if n > 0 then return { base = "enum", values = set } end
  elseif kind:sub(1, 5) == "lang:" and #kind > 5 then
    return { base = "lang", prefix = kind:sub(6) }
  end
  return nil
end

-- Public API (stable)
-- Validuje register typov (sb2_event_types.config). Vrati ho spolu so zparsovanymi druhmi
-- (`_kinds[typ][param]`); chyba = error (no silent failures).
function sb2_event_log.validateTypes(cfg)
  sb2_util.require(type(cfg) == "table" and cfg.schema_version == 1, "event types config: schema_version must be 1")
  sb2_util.require(type(cfg.types) == "table" and next(cfg.types) ~= nil, "event types config: types required")
  local kinds = {}
  for _, t in ipairs(sb2_util.sortedKeys(cfg.types)) do
    local def = cfg.types[t]
    local where = "event type '" .. tostring(t) .. "': "
    sb2_util.require(type(t) == "string" and t:match("^[%l%d_]+%.[%l%d_%.]+$"), where .. "name must be <domain>.<event>")
    sb2_util.require(type(def) == "table" and _isInt(def.severity) and def.severity >= 1 and def.severity <= 3,
      where .. "severity must be 1..3")
    sb2_util.require(type(def.params) == "table", where .. "params table required")
    sb2_util.require(type(def.mirror) == "boolean", where .. "mirror must be boolean")
    sb2_util.require(type(def.subjects) == "table", where .. "subjects list required")
    kinds[t] = {}
    local n = 0
    for _, pname in ipairs(sb2_util.sortedKeys(def.params)) do
      n = n + 1
      local parsed = _parseKind(def.params[pname])
      sb2_util.require(type(pname) == "string" and parsed ~= nil, where .. "param '" .. tostring(pname) .. "' has unknown kind")
      kinds[t][pname] = parsed
    end
    sb2_util.require(n <= MAX_PARAMS, where .. "at most " .. MAX_PARAMS .. " params")
    for i = 1, #def.subjects do
      local pn = def.subjects[i]
      sb2_util.require(kinds[t][pn] ~= nil and SUBJECT_PREFIX[kinds[t][pn].base] ~= nil,
        where .. "subject '" .. tostring(pn) .. "' must be a station/faction/system/player param")
    end
    sb2_util.require(#def.subjects <= MAX_SUBJECTS, where .. "at most " .. MAX_SUBJECTS .. " subjects")
  end
  return { cfg = cfg, kinds = kinds }
end

-- Public API (stable)
function sb2_event_log.loadTypes()
  return sb2_event_log.validateTypes(sb2_config.load(sb2_event_log.TYPES_PATH))
end

local CONFIG_NUMBERS = { "segment_events", "max_events_per_day", "cause_window_days", "cause_index_max",
  "pins_max", "segment_cache_max", "mirror_tail", "query_max", "query_max_bytes" }
local LIMIT_NUMBERS = { "hot_segments", "chronicle_segment_events", "log_max_bytes", "chronicle_max_bytes" }

-- Public API (stable)
function sb2_event_log.validateConfig(cfg)
  sb2_util.require(type(cfg) == "table" and cfg.schema_version == 1, "event log config: schema_version must be 1")
  for _, name in ipairs(CONFIG_NUMBERS) do
    sb2_util.require(_isInt(cfg[name]) and cfg[name] >= 1, "event log config: '" .. name .. "' must be an integer >= 1")
  end
  sb2_util.require(cfg.query_max <= 100, "event log config: query_max must be <= 100")
  sb2_util.require(type(cfg.thresholds) == "table", "event log config: thresholds required")
  for _, name in ipairs({ "price_shock_pct", "player_pressure_pct", "shortage_low", "shortage_end",
    "surplus_high", "surplus_end", "max_notable", "supply_individual_max" }) do
    sb2_util.require(_isFinite(cfg.thresholds[name]) and cfg.thresholds[name] > 0,
      "event log config: thresholds." .. name .. " must be a positive number")
  end
  sb2_util.require(cfg.thresholds.shortage_low < cfg.thresholds.shortage_end
    and cfg.thresholds.surplus_end < cfg.thresholds.surplus_high,
    "event log config: hysteresis needs shortage_low < shortage_end and surplus_end < surplus_high")
  for _, mode in ipairs({ "own", "shared", "main" }) do
    local lim = cfg[mode]
    sb2_util.require(type(lim) == "table", "event log config: '" .. mode .. "' limits required")
    for _, name in ipairs(LIMIT_NUMBERS) do
      sb2_util.require(_isInt(lim[name]) and lim[name] >= 1, "event log config: " .. mode .. "." .. name .. " must be an integer >= 1")
    end
    sb2_util.require(lim.chronicle_max_bytes < lim.log_max_bytes, "event log config: " .. mode
      .. ".chronicle_max_bytes must be below log_max_bytes")
  end
  local main = cfg.main
  sb2_util.require(_isInt(main.min_storage_bytes) and main.min_storage_bytes > 4194304,
    "event log config: main.min_storage_bytes must be an integer above 4 MiB")
  sb2_util.require(_isFinite(main.trim_above) and _isFinite(main.trim_target) and main.trim_target > 0
    and main.trim_target < main.trim_above and main.trim_above < 1,
    "event log config: main needs 0 < trim_target < trim_above < 1")
  sb2_util.require(_isInt(main.trim_keep_segments) and main.trim_keep_segments >= 1,
    "event log config: main.trim_keep_segments must be an integer >= 1")
  return true
end

-- Public API (stable)
function sb2_event_log.loadConfig()
  local cfg = sb2_config.load(sb2_event_log.CONFIG_PATH)
  sb2_event_log.validateConfig(cfg)
  return cfg
end

-- Public API (stable)
-- i18n kluc vety zaznamu: "event." .. typ
function sb2_event_log.textKey(t) return "event." .. tostring(t) end

-- Internal: cislo bez zbytocnych nul
local function _fmtNumber(v)
  if v == math.floor(v) then return string.format("%d", v) end
  local s = string.format("%.2f", v)
  s = s:gsub("0+$", ""):gsub("%.$", "")
  return s
end

-- Public API (stable)
-- Hodnoty parametrov zaznamu v poradi kluca p (zoradene abecedne = poradie %s v `event.<t>`),
-- predformatovane podla druhu z registra. resolvers (volitelne) = { faction, station, system,
-- item, player, day, text = fn(value)->string, lang = fn(i18n_key)->string }.
function sb2_event_log.formatArgs(types, record, resolvers)
  resolvers = resolvers or {}
  local kinds = types.kinds[record.t]
  local out = {}
  local keys = sb2_util.sortedKeys(record.p or {})
  for i = 1, #keys do
    local v = record.p[keys[i]]
    local kind = kinds and kinds[keys[i]]
    local base = kind and kind.base or "text"
    local text
    if base == "percent" and type(v) == "number" then
      text = string.format("%+d", math.floor(v + 0.5))
    elseif base == "number" and type(v) == "number" then
      text = _fmtNumber(v)
    elseif base == "lang" then
      local key = kind.prefix .. "." .. tostring(v)
      text = resolvers.lang and resolvers.lang(key) or tostring(v)
    elseif base == "sector_title" and resolvers.lang then
      local function T(key, a)
        local s = resolvers.lang(key)
        if a ~= nil then return string.format(s, a) end
        return s
      end
      text = sb2_load("sb2_sector_view").titleText(v, T)
    elseif resolvers[base] ~= nil then
      text = resolvers[base](v)
    else
      text = tostring(v)
    end
    out[i] = tostring(text)
  end
  return out
end

-- ---------------------------------------------------------------------------------------------
-- Zaznam: validacia
-- ---------------------------------------------------------------------------------------------

-- Internal: skontroluje jednu hodnotu parametra; vrati nil alebo text chyby
local function _checkParam(kind, v)
  local base = kind.base
  if base == "number" or base == "percent" then
    if not _isFinite(v) then return "must be a finite number" end
  elseif base == "day" then
    if not (_isInt(v) and v >= 0) then return "must be an integer day >= 0" end
  elseif base == "enum" then
    if type(v) ~= "string" or not kind.values[v] then return "not an allowed enum value" end
  else
    if type(v) ~= "string" or #v < 1 or #v > MAX_STRING then return "must be a string of 1.." .. MAX_STRING .. " chars" end
  end
  return nil
end

-- ---------------------------------------------------------------------------------------------
-- Instancia
-- ---------------------------------------------------------------------------------------------
local Log = {}
Log.__index = Log

-- Public API (stable)
-- opts = { backend, types (loadTypes), cfg (loadConfig), limits = cfg.own | cfg.shared,
--          mode = "own"|"shared" (iba pre diagnostiku), log = fn(msg, level),
--          strict = bool (neplatny draft = error, pre testy) }
function sb2_event_log.new(opts)
  sb2_util.require(type(opts) == "table", "event log: opts required")
  local b = opts.backend
  sb2_util.require(type(b) == "table" and type(b.load) == "function" and type(b.save) == "function"
    and type(b.delete) == "function" and type(b.keys) == "function", "event log: backend needs load/save/delete/keys")
  sb2_util.require(type(opts.types) == "table" and type(opts.types.kinds) == "table", "event log: types required")
  sb2_event_log.validateConfig(opts.cfg)
  sb2_util.require(type(opts.limits) == "table", "event log: limits required")
  sb2_util.require(type(opts.log) == "function", "event log: log function required")
  local lim = {}
  for k, v in pairs(opts.limits) do lim[k] = v end
  return setmetatable({ backend = b, types = opts.types, cfg = opts.cfg, lim = lim, mode = opts.mode or "own",
    logf = opts.log, strict = opts.strict == true, state = "new", reason = nil, m = nil,
    cache = {}, cache_order = {}, verified = {}, dirty = {}, deletes = {}, damaged = {}, pins = {}, pin_count = 0,
    manifest_dirty = false, hot_bytes = 0, chr_bytes = 0, drops = {}, warned = {}, day = 0,
    mc_n = nil, mc = nil, ci_count = 0, flush_retry = false }, Log)
end

-- Internal
local function _say(self, msg, level) self.logf("[SB2] event log: " .. msg, level or "info") end

-- Internal: raz za kluc varovanie
local function _warnOnce(self, key, msg)
  if self.warned[key] then return end
  self.warned[key] = true
  _say(self, msg, "warn")
end

-- Public API (stable)
-- Vypne denník pre session (hlasny error); uz nic nezapisuje ani nemaze. Jedina cesta spat: reset().
function Log:disable(reason)
  if self.state == "disabled" then return end
  self.state, self.reason = "disabled", tostring(reason)
  self.mc, self.mc_n = nil, nil
  _say(self, "DISABLED for this session, economy is not affected: " .. self.reason, "error")
end

-- Public API (stable)
function Log:isEnabled() return self.state == "ok" end

-- Internal
local function _newManifest(uid, epoch)
  return { schema_version = sb2_event_log.SCHEMA_VERSION, log_uid = tostring(uid) .. "_e" .. epoch, next_n = 1,
    next_seg_k = 1, next_chr_k = 1, segments = {}, chronicle = { segments = {}, count = 0, bytes = 0 },
    cause_index = {}, shortage_flags = {}, pins = {}, reports = {}, daily = { day = 0, count = 0 },
    stats = { appended = 0, dropped_invalid = 0, dropped_cap = 0, compacted = 0, promoted = 0,
      chronicle_dropped = 0, damaged_lost = 0, shrinks = 0 }, migration_history = {} }
end

-- Internal: rozhodne o tvare manifestu; nil = OK, inak dovod vypnutia
local function _checkManifest(m)
  if type(m) ~= "table" or type(m.schema_version) ~= "number" then return "manifest is malformed (no schema_version)" end
  if m.schema_version > sb2_event_log.SCHEMA_VERSION then
    return "event log written by newer mod version (schema " .. m.schema_version .. " > "
      .. sb2_event_log.SCHEMA_VERSION .. "), nothing is read or overwritten"
  end
  if m.schema_version < 1 then return "manifest schema_version is invalid" end
  if type(m.segments) ~= "table" or type(m.chronicle) ~= "table" or type(m.chronicle.segments) ~= "table"
    or type(m.cause_index) ~= "table" or type(m.shortage_flags) ~= "table" or type(m.stats) ~= "table"
    or type(m.daily) ~= "table" or not _isInt(m.next_n) or m.next_n < 1 or type(m.log_uid) ~= "string" then
    return "manifest is malformed (missing fields)"
  end
  m.pins = type(m.pins) == "table" and m.pins or {}
  m.migration_history = type(m.migration_history) == "table" and m.migration_history or {}
  m.reports = type(m.reports) == "table" and m.reports or {}
  m.next_seg_k = m.next_seg_k or 1
  m.next_chr_k = m.next_chr_k or 1
  for _, name in ipairs({ "appended", "dropped_invalid", "dropped_cap", "compacted", "promoted",
    "chronicle_dropped", "damaged_lost", "shrinks" }) do m.stats[name] = m.stats[name] or 0 end
  for _, list in ipairs({ m.segments, m.chronicle.segments }) do
    for i = 1, #list do
      local s = list[i]
      if type(s) ~= "table" or not _isInt(s.k) or not _isInt(s.first_n) or not _isInt(s.last_n)
        or not _isInt(s.count) or not _isInt(s.bytes) then
        return "manifest is malformed (bad segment entry #" .. i .. ")"
      end
    end
  end
  return nil
end

-- Internal: pocitadla bajtov z manifestu
local function _recountBytes(self)
  local hot, chr = 0, 0
  for i = 1, #self.m.segments do hot = hot + self.m.segments[i].bytes end
  for i = 1, #self.m.chronicle.segments do chr = chr + self.m.chronicle.segments[i].bytes end
  self.hot_bytes, self.chr_bytes = hot, chr
  self.m.chronicle.count, self.m.chronicle.bytes = 0, chr
  for i = 1, #self.m.chronicle.segments do self.m.chronicle.count = self.m.chronicle.count + self.m.chronicle.segments[i].count end
  local ci = 0
  for _ in pairs(self.m.cause_index) do ci = ci + 1 end
  self.ci_count = ci
  self.pins, self.pin_count = {}, 0
  for i = 1, #self.m.pins do
    if not self.pins[self.m.pins[i]] then self.pins[self.m.pins[i]] = true; self.pin_count = self.pin_count + 1 end
  end
end

-- Public API (stable)
-- Nacita alebo zalozi dennik. universe_uid = id vesmiru (do log_uid). Vrati true (ok) / false
-- (disabled: dovod v self.reason, nic sa nezapisalo). Chyba backendu sa nezhadzuje.
function Log:open(universe_uid)
  sb2_util.require(self.state == "new", "event log: open() called twice")
  sb2_util.require(type(universe_uid) == "string" and #universe_uid > 0, "event log: universe uid required")
  self.uid = universe_uid
  local ok, err = pcall(function()
    local m = self.backend.load(sb2_event_log.MANIFEST_KEY)
    local have = {}
    for _, k in ipairs(self.backend.keys() or {}) do
      if k:sub(1, #OWN_PREFIX) == OWN_PREFIX then have[k] = true end
    end
    if m == nil then
      if next(have) ~= nil then
        self:disable("manifest is missing but event log segments exist in storage (file damaged or restored "
          .. "partially); nothing is written or deleted. Admin: reset the event log to start a new one (a backup is kept)")
        return
      end
      self.m = _newManifest(universe_uid, 1)
      self.state = "ok"
      self.manifest_dirty = true
      return
    end
    local bad = _checkManifest(m)
    if bad ~= nil then self:disable(bad); return end
    self.m = m
    self.state = "ok"
    _recountBytes(self)
    local referenced = {}
    for i = 1, #m.segments do
      local key = SEG_PREFIX .. m.segments[i].k
      referenced[key] = true
      if not have[key] then
        self.damaged[key] = "segment is missing from storage"
        _say(self, "segment " .. key .. " is missing, marked damaged, the rest of the log keeps working", "error")
      end
    end
    for i = 1, #m.chronicle.segments do
      local key = CHR_PREFIX .. m.chronicle.segments[i].k
      referenced[key] = true
      if not have[key] then
        self.damaged[key] = "segment is missing from storage"
        _say(self, "chronicle segment " .. key .. " is missing, marked damaged", "error")
      end
    end
    local orphans = 0
    for key in pairs(have) do
      if not referenced[key] then self.deletes[key] = true; orphans = orphans + 1 end
    end
    if orphans > 0 then _say(self, "removing " .. orphans .. " orphaned segment key(s) from an interrupted write") end
    self.day = m.daily.day or 0
  end)
  if not ok then
    if self.state ~= "disabled" then self:disable("cannot open storage: " .. tostring(err)) end
    return false
  end
  if self.state ~= "ok" then return false end
  if self.manifest_dirty or next(self.deletes) ~= nil then self:flush() end
  _say(self, "open (" .. self.mode .. " storage), uid " .. self.m.log_uid .. ", " .. self:count() .. " record(s), next n "
    .. self.m.next_n)
  return self.state == "ok"
end

-- Public API (stable)
function Log:logUid() return self.m and self.m.log_uid or nil end

-- Public API (stable)
-- Pocet citatelnych zaznamov (hot ring + dlhodoba vrstva; poskodene segmenty sa nepocitaju).
function Log:count()
  if self.m == nil then return 0 end
  local n = 0
  for i = 1, #self.m.segments do
    if not self.damaged[SEG_PREFIX .. self.m.segments[i].k] then n = n + self.m.segments[i].count end
  end
  for i = 1, #self.m.chronicle.segments do
    if not self.damaged[CHR_PREFIX .. self.m.chronicle.segments[i].k] then n = n + self.m.chronicle.segments[i].count end
  end
  return n
end

-- ---------------------------------------------------------------------------------------------
-- Segmenty: nacitanie (lazy, cache s limitom), overenie
-- ---------------------------------------------------------------------------------------------

-- Internal: je kluc chraneny pred vyhodenim z cache? (otvoreny segment, necommitnute zmeny)
local function _protected(self, key)
  if self.dirty[key] then return true end
  local segs = self.m.segments
  return #segs > 0 and key == SEG_PREFIX .. segs[#segs].k
end

-- Internal
local function _cachePut(self, key, events)
  if self.cache[key] == nil then self.cache_order[#self.cache_order + 1] = key end
  self.cache[key] = events
  local i = 1
  while #self.cache_order > self.cfg.segment_cache_max and i <= #self.cache_order do
    local victim = self.cache_order[i]
    if victim ~= key and not _protected(self, victim) then
      self.cache[victim] = nil
      table.remove(self.cache_order, i)
    else
      i = i + 1
    end
  end
end

-- Internal: udalosti segmentu `meta` z kluca `key`; nil ak poskodeny/chyba (oznaci sa damaged)
local function _events(self, key, meta)
  if self.cache[key] ~= nil then return self.cache[key] end
  if self.damaged[key] then return nil end
  local ok, seg = pcall(self.backend.load, key)
  local why = nil
  if not ok then why = "read failed: " .. tostring(seg)
  elseif type(seg) ~= "table" or type(seg.events) ~= "table" then why = "segment is missing or malformed"
  elseif #seg.events < meta.count then why = "segment has " .. #seg.events .. " records, manifest says " .. meta.count
  end
  if why == nil then
    while #seg.events > meta.count do seg.events[#seg.events] = nil end  -- zaznamy za poslednym flushom manifestu
    -- kazdy segment sa overuje raz za beh procesu (po vyhodeni z cache sa uz nehashuje)
    if meta.sum ~= nil and self.verified[key] ~= meta.sum then
      if sb2_storage.fingerprint(seg.events) ~= meta.sum then why = "checksum mismatch"
      else self.verified[key] = meta.sum end
    end
  end
  if why ~= nil then
    self.damaged[key] = why
    _say(self, "segment " .. key .. " is damaged (" .. why .. "), skipped; the rest of the log keeps working", "error")
    return nil
  end
  _cachePut(self, key, seg.events)
  return seg.events
end

-- Internal: typy udalosti segmentu v manifeste (meta.types = mnozina, meta.types_n = pre kolko zaznamov
-- plati). Ak pocet nesedi (stary dennik, zapis staršou verziou modu), zoznam sa neberie do uvahy.
local function _typesValid(meta)
  return type(meta.types) == "table" and meta.types_n == meta.count
end

-- Internal: pred zvysenim meta.count pri pripisani zaznamu typu t
local function _addType(meta, t)
  if _typesValid(meta) then
    meta.types[t] = true
    meta.types_n = meta.count + 1
  end
end

-- Internal: doplni chybajuci zoznam typov z nacitanych zaznamov (zapise sa pri dalsom flushi)
local function _indexTypes(self, meta, events)
  if _typesValid(meta) or #events ~= meta.count then return end
  local types = {}
  for i = 1, #events do types[events[i].t] = true end
  meta.types, meta.types_n = types, meta.count
  self.manifest_dirty = true
end

-- Internal: moze segment obsahovat typ s prefixom? (bez platneho zoznamu typov: ano)
local function _mayMatch(meta, prefix)
  if not _typesValid(meta) then return true end
  for t in pairs(meta.types) do
    if t:sub(1, #prefix) == prefix then return true end
  end
  return false
end

-- Internal: oznaci segment na zapis pri dalsom flushi
local function _markDirty(self, key, meta, chronicle)
  self.dirty[key] = { meta = meta, chronicle = chronicle }
  self.manifest_dirty = true
end

-- Internal: odstrani kluc zo storage pri dalsom flushi
local function _scheduleDelete(self, key)
  self.cache[key], self.dirty[key], self.damaged[key], self.verified[key] = nil, nil, nil, nil
  for i = 1, #self.cache_order do
    if self.cache_order[i] == key then table.remove(self.cache_order, i); break end
  end
  self.deletes[key] = true
  self.manifest_dirty = true
end

-- Internal: najde segment v zozname podla n; vrati meta, index
local function _findMeta(list, n)
  for i = #list, 1, -1 do
    local s = list[i]
    if n >= s.first_n and n <= s.last_n and s.count > 0 then return s, i end
    if n > s.last_n then break end
  end
  return nil, nil
end

-- Internal: prvy n v hot ringu (next_n ak je prazdny)
local function _hotFirst(self)
  local s = self.m.segments[1]
  return s and s.first_n or self.m.next_n
end

-- Public API (stable)
-- Zaznam n alebo nil + dovod ("unknown" | "compacted" | "damaged").
function Log:get(n)
  if self.m == nil or not _isInt(n) or n < 1 or n >= self.m.next_n then return nil, "unknown" end
  local meta = _findMeta(self.m.segments, n)
  local key
  if meta ~= nil then key = SEG_PREFIX .. meta.k else
    meta = _findMeta(self.m.chronicle.segments, n)
    if meta ~= nil then key = CHR_PREFIX .. meta.k end
  end
  if meta == nil then return nil, "compacted" end
  local events = _events(self, key, meta)
  if events == nil then return nil, "damaged" end
  local idx = n - meta.first_n + 1
  if events[idx] ~= nil and events[idx].n == n then return events[idx] end
  for i = 1, #events do  -- chronicle ma diery (povysene zaznamy), v hot ringu sa to nestane
    if events[i].n == n then return events[i] end
  end
  return nil, "compacted"
end

-- ---------------------------------------------------------------------------------------------
-- Kompakcia a kronika
-- ---------------------------------------------------------------------------------------------

-- Internal: zaznam do dlhodobej vrstvy
local function _toChronicle(self, rec, size)
  local chr = self.m.chronicle
  local meta = chr.segments[#chr.segments]
  local events = nil
  if meta ~= nil and meta.count < self.lim.chronicle_segment_events then
    events = _events(self, CHR_PREFIX .. meta.k, meta)
  end
  if events == nil then
    if meta ~= nil and meta.sum == nil then  -- uzavriem predosly kronikovy segment (odtlacok + zapis)
      local old = _events(self, CHR_PREFIX .. meta.k, meta)
      if old ~= nil then
        meta.sum = sb2_storage.fingerprint(old)
        _markDirty(self, CHR_PREFIX .. meta.k, meta, true)
      end
    end
    meta = { k = self.m.next_chr_k, first_n = rec.n, last_n = rec.n - 1, count = 0, bytes = SEG_OVERHEAD,
      types = {}, types_n = 0 }
    self.m.next_chr_k = self.m.next_chr_k + 1
    chr.segments[#chr.segments + 1] = meta
    events = {}
    _cachePut(self, CHR_PREFIX .. meta.k, events)
    self.chr_bytes = self.chr_bytes + SEG_OVERHEAD
  end
  events[#events + 1] = rec
  _addType(meta, rec.t)
  meta.count, meta.last_n = meta.count + 1, rec.n
  meta.bytes = meta.bytes + size
  self.chr_bytes = self.chr_bytes + size
  chr.count = chr.count + 1
  _markDirty(self, CHR_PREFIX .. meta.k, meta, true)
end

-- Internal: odtlacok sa nastavuje pri zapise segmentu (otvoreny hot / posledny kronikovy segment
-- ostava bez `sum`, kym sa neuzavrie); uzavrety segment ho ma vzdy.
local function _seal(meta, events)
  meta.sum = sb2_storage.fingerprint(events)
end

-- Internal: zahodi najstarsi segment kroniky
local function _dropOldestChronicle(self)
  local chr = self.m.chronicle
  local meta = table.remove(chr.segments, 1)
  if meta == nil then return false end
  self.chr_bytes = self.chr_bytes - meta.bytes
  chr.count = chr.count - meta.count
  self.m.stats.chronicle_dropped = self.m.stats.chronicle_dropped + meta.count
  _scheduleDelete(self, CHR_PREFIX .. meta.k)
  return true
end

-- Internal: odstrani z cause_index a pins vsetko, co uz nie je v hot ringu
local function _pruneIndexes(self)
  local first = _hotFirst(self)
  local ci = self.m.cause_index
  local count = 0
  for key, e in pairs(ci) do
    if e.n < first then ci[key] = nil else count = count + 1 end
  end
  self.ci_count = count
  for n in pairs(self.pins) do
    if n < first then self.pins[n] = nil; self.pin_count = self.pin_count - 1 end
  end
end

-- Internal: najstarsi hot segment -> povysi s=3 a ich priciny do kroniky, zvysok zahodi
local function _compactOldest(self)
  local meta = table.remove(self.m.segments, 1)
  local key = SEG_PREFIX .. meta.k
  self.hot_bytes = self.hot_bytes - meta.bytes
  local events = _events(self, key, meta)
  if events == nil then
    self.m.stats.damaged_lost = self.m.stats.damaged_lost + meta.count
    _say(self, "dropping damaged segment " .. key .. " (" .. meta.count .. " records lost)", "warn")
  else
    for i = 1, #events do
      local rec = events[i]
      local keep = rec.s >= 3
      if not keep and self.pins[rec.n] then
        keep = true
        self.m.stats.promoted = self.m.stats.promoted + 1
      end
      if keep then
        _toChronicle(self, rec, sb2_storage.estimateJsonSize(rec) + 1)
      else
        self.m.stats.compacted = self.m.stats.compacted + 1
      end
    end
  end
  _scheduleDelete(self, key)
  _pruneIndexes(self)
end

-- Internal: celkovy odhad bajtov denniku (manifest sa zapocita rezervou 8 KiB + cause_index)
local function _totalBytes(self)
  return self.hot_bytes + self.chr_bytes + 8192 + self.ci_count * 64
end

-- Internal: udrzi hot_segments a bajtovy strop
local function _compact(self)
  local segs = self.m.segments
  while #segs > 1 and (#segs > self.lim.hot_segments or _totalBytes(self) > self.lim.log_max_bytes) do
    _compactOldest(self)
  end
  while self.m.chronicle.segments[1] ~= nil
    and (self.chr_bytes > self.lim.chronicle_max_bytes or _totalBytes(self) > self.lim.log_max_bytes) do
    _dropOldestChronicle(self)
  end
end

-- Public API (stable)
-- Zniz hot ring na polovicu a skompaktuj (spolocne storage sa blizi k limitu, alebo zapis zlyhal).
function Log:shrink(why)
  if self.state ~= "ok" then return false end
  local before = self.lim.hot_segments
  self.lim.hot_segments = math.max(2, math.floor(self.lim.hot_segments / 2))
  self.lim.log_max_bytes = math.max(32768, math.floor(self.lim.log_max_bytes * 0.75))
  self.lim.chronicle_max_bytes = math.min(self.lim.chronicle_max_bytes, math.floor(self.lim.log_max_bytes / 2))
  self.m.stats.shrinks = self.m.stats.shrinks + 1
  _say(self, "shrinking (hot segments " .. before .. " -> " .. self.lim.hot_segments .. "): " .. tostring(why), "warn")
  _compact(self)
  self.manifest_dirty = true
  return true
end

-- Public API (stable)
-- Uvolni aspon `need` bajtov (odhad) od najstarsich zaznamov: najprv najstarsie segmenty kroniky,
-- potom kompakcia najstarsieho hot segmentu (ponecha `keep` segmentov). Vrati pocet zahodenych
-- zaznamov; kluce sa zmazu pri dalsom flushi.
function Log:trim(need, keep)
  if self.state ~= "ok" or not (need > 0) then return 0 end
  keep = math.max(1, keep or 2)
  local stats = self.m.stats
  local dropped = stats.compacted + stats.chronicle_dropped + stats.damaged_lost
  local before = self.hot_bytes + self.chr_bytes
  while before - (self.hot_bytes + self.chr_bytes) < need do
    if self.m.chronicle.segments[1] ~= nil then
      _dropOldestChronicle(self)
    elseif #self.m.segments > keep then
      _compactOldest(self)
    else
      break
    end
  end
  dropped = stats.compacted + stats.chronicle_dropped + stats.damaged_lost - dropped
  if dropped > 0 then
    self.manifest_dirty, self.mc_n = true, nil
    _say(self, "storage nearly full, trimmed the " .. dropped .. " oldest record(s)", "warn")
  end
  return dropped
end

-- ---------------------------------------------------------------------------------------------
-- Zapis: append
-- ---------------------------------------------------------------------------------------------

-- Internal: neplatny draft (v testoch error, v hre drop + raz za typ varovanie)
local function _invalid(self, t, msg)
  if self.strict then error("event log: invalid draft '" .. tostring(t) .. "': " .. msg, 0) end
  self.m.stats.dropped_invalid = self.m.stats.dropped_invalid + 1
  self.manifest_dirty = true
  _warnOnce(self, "invalid:" .. tostring(t), "invalid draft '" .. tostring(t) .. "' dropped (" .. msg .. "), emitter bug; "
    .. "further drafts of this type are dropped silently into stats.dropped_invalid")
  return nil
end

-- Internal: skontroluje draft; vrati (def, kinds, sub, c) alebo nil (uz zapocitane)
local function _validate(self, draft)
  if type(draft) ~= "table" then return _invalid(self, "?", "draft must be a table") end
  local t = draft.t
  local def = type(t) == "string" and self.types.cfg.types[t] or nil
  if def == nil then return _invalid(self, t, "unknown event type (not in the registry)") end
  local kinds = self.types.kinds[t]
  local p = draft.p
  if type(p) ~= "table" then return _invalid(self, t, "p must be a table") end
  for name in pairs(p) do
    if kinds[name] == nil then return _invalid(self, t, "unexpected param '" .. tostring(name) .. "'") end
  end
  for name, kind in pairs(kinds) do
    local err = p[name] == nil and "is missing" or _checkParam(kind, p[name])
    if err ~= nil then return _invalid(self, t, "param '" .. name .. "' " .. err) end
  end
  if draft.d ~= nil and not (_isInt(draft.d) and draft.d >= 0) then return _invalid(self, t, "d must be an integer day >= 0") end
  if draft.s ~= nil and not (_isInt(draft.s) and draft.s >= 1 and draft.s <= 3) then return _invalid(self, t, "s must be 1..3") end
  local c = nil
  if draft.c ~= nil then
    if type(draft.c) ~= "table" then return _invalid(self, t, "c must be a list") end
    c = {}
    local seen = {}
    for i = 1, #draft.c do
      local cn = draft.c[i]
      if not (_isInt(cn) and cn >= 1 and cn < self.m.next_n) then
        return _invalid(self, t, "cause #" .. i .. " must be an existing older n")
      end
      if not seen[cn] then seen[cn] = true; c[#c + 1] = cn end
    end
    if #c > MAX_CAUSES then return _invalid(self, t, "at most " .. MAX_CAUSES .. " causes") end
    if #c == 0 then c = nil end
  end
  local sub = nil
  if draft.sub ~= nil then
    if type(draft.sub) ~= "table" or #draft.sub > MAX_SUBJECTS then return _invalid(self, t, "sub must be a list of <= " .. MAX_SUBJECTS) end
    sub = {}
    for i = 1, #draft.sub do
      if type(draft.sub[i]) ~= "string" or #draft.sub[i] < 1 or #draft.sub[i] > 80 then return _invalid(self, t, "bad subject #" .. i) end
      sub[i] = draft.sub[i]
    end
  else
    sub = {}  -- odvodene z registra (subjects = mena parametrov)
    for i = 1, #def.subjects do
      local pn = def.subjects[i]
      local v = p[pn]
      if not (kinds[pn].base == "player" and v == sb2_event_log.UNKNOWN_PLAYER) then
        sub[#sub + 1] = SUBJECT_PREFIX[kinds[pn].base] .. v
      end
    end
  end
  if #sub == 0 then sub = nil end
  return def, kinds, sub, c
end

-- Internal: zaznam do otvoreneho segmentu
local function _write(self, rec, size)
  local segs = self.m.segments
  local meta = segs[#segs]
  local events = nil
  if meta ~= nil and meta.count < self.cfg.segment_events then events = _events(self, SEG_PREFIX .. meta.k, meta) end
  if events == nil then
    if meta ~= nil then
      local old = _events(self, SEG_PREFIX .. meta.k, meta)
      if old ~= nil then _seal(meta, old) end
      _markDirty(self, SEG_PREFIX .. meta.k, meta, false)
    end
    meta = { k = self.m.next_seg_k, first_n = rec.n, last_n = rec.n - 1, count = 0, bytes = SEG_OVERHEAD,
      types = {}, types_n = 0 }
    self.m.next_seg_k = self.m.next_seg_k + 1
    segs[#segs + 1] = meta
    events = {}
    _cachePut(self, SEG_PREFIX .. meta.k, events)
    self.hot_bytes = self.hot_bytes + SEG_OVERHEAD
  end
  events[#events + 1] = rec
  _addType(meta, rec.t)
  meta.count, meta.last_n = meta.count + 1, rec.n
  meta.sum = nil  -- otvoreny segment nema odtlacok; doplni sa pri uzavreti
  meta.bytes = meta.bytes + size
  self.hot_bytes = self.hot_bytes + size
  _markDirty(self, SEG_PREFIX .. meta.k, meta, false)
end

-- Internal: pripne rec a jeho priciny (do hlbky 3) do pins, aby prezili kompakciu
local function _pin(self, rec)
  local frontier, seen, depth = rec.c or {}, {}, 1
  local first = _hotFirst(self)
  while depth <= 3 and #frontier > 0 do
    local nxt = {}
    for i = 1, #frontier do
      local cn = frontier[i]
      if not seen[cn] and cn >= first and cn < rec.n then
        seen[cn] = true
        if not self.pins[cn] then self.pins[cn] = true; self.pin_count = self.pin_count + 1 end
        local cr = self:get(cn)
        if cr ~= nil and cr.c ~= nil then
          for j = 1, #cr.c do nxt[#nxt + 1] = cr.c[j] end
        end
      end
    end
    frontier, depth = nxt, depth + 1
  end
  while self.pin_count > self.cfg.pins_max do  -- strop: zahod najstarsi pin
    local oldest = nil
    for n in pairs(self.pins) do if oldest == nil or n < oldest then oldest = n end end
    self.pins[oldest] = nil
    self.pin_count = self.pin_count - 1
  end
end

-- Internal: denny strop; zhrnutie zahodenych udalosti ako jeden zaznam
local function _summarizeDrops(self, day)
  local total, top, topn = 0, nil, 0
  for _, t in ipairs(sb2_util.sortedKeys(self.drops)) do
    total = total + self.drops[t]
    if self.drops[t] > topn then top, topn = t, self.drops[t] end
  end
  self.drops = {}
  if total == 0 then return end
  self:append({ t = "system.events_truncated", d = day, p = { day = day, dropped = total, top_type = top } }, true)
end

-- Internal: prechod na novy den (denne pocitadlo; zhrnutie zahodenych za predosly den)
local function _rollDay(self, d)
  local daily = self.m.daily
  if d > daily.day then
    _summarizeDrops(self, daily.day)
    daily.day, daily.count = d, 0
    self.manifest_dirty = true
  end
end

-- Public API (stable)
-- Nastavi "aktualny den" pre drafty bez `d`.
function Log:setDay(d)
  if _isInt(d) and d >= 0 then self.day = d end
end

-- Public API (stable)
-- Prida udalost. draft = { t, p, d?, s?, c?, sub? } (viz docs/event-log.md 3). `force` obchadza denny
-- strop (iba interne pre system.events_truncated). Vrati n alebo nil (disabled / zahodene / neplatne;
-- v strict rezime neplatny draft vyhodi chybu).
function Log:append(draft, force)
  if self.state ~= "ok" then return nil end
  local def, _, sub, c = _validate(self, draft)
  if def == nil then return nil end
  local d = draft.d or self.day
  if not force then _rollDay(self, d) end
  local s = math.max(def.severity, draft.s or 0)
  local daily = self.m.daily
  if not force and s < 3 and daily.count >= self.cfg.max_events_per_day then
    self.drops[draft.t] = (self.drops[draft.t] or 0) + 1
    self.m.stats.dropped_cap = self.m.stats.dropped_cap + 1
    self.manifest_dirty = true
    return nil
  end
  local p = {}
  for k, v in pairs(draft.p) do p[k] = v end
  local rec = { n = self.m.next_n, d = d, t = draft.t, s = s, p = p, c = c, sub = sub }
  local size = sb2_storage.estimateJsonSize(rec) + 1
  self.m.next_n = rec.n + 1
  if not force then daily.count = daily.count + 1 end
  self.m.stats.appended = self.m.stats.appended + 1
  _write(self, rec, size)
  self.manifest_dirty = true
  self.mc_n = nil
  if s >= 3 and c ~= nil then _pin(self, rec) end
  if #self.m.segments > self.lim.hot_segments or _totalBytes(self) > self.lim.log_max_bytes then _compact(self) end
  return rec.n
end

-- Public API (stable)
-- Konec simulovaneho dna: zapise zhrnutie zahodenych udalosti (system.events_truncated).
function Log:endDay(d)
  if self.state ~= "ok" then return end
  if next(self.drops) ~= nil then _summarizeDrops(self, _isInt(d) and d or self.m.daily.day) end
end

-- ---------------------------------------------------------------------------------------------
-- cause_index a shortage_flags (stav emitterov, patri do manifestu)
-- ---------------------------------------------------------------------------------------------

-- Internal: kluce cause_index su max 80 znakov (dlhsie id stanic sa orezu rovnako pri zapise aj citani)
local function _ckey(key)
  sb2_util.require(type(key) == "string" and #key > 0, "event log: cause key must be a non-empty string")
  return key:sub(1, 80)
end

-- Public API (stable)
-- Posledna relevantna udalost pre kluc (napr. "fac:apex:aggr"); nil ak chyba, je starsia ako
-- cause_window_days alebo uz nie je v hot ringu.
function Log:cause(key, day)
  if self.state ~= "ok" then return nil end
  local e = self.m.cause_index[_ckey(key)]
  if e == nil or e.n < _hotFirst(self) then return nil end
  if day ~= nil and day - e.d > self.cfg.cause_window_days then return nil end
  return e.n
end

-- Public API (stable)
function Log:note(key, n, day)
  if self.state ~= "ok" or n == nil then return end
  key = _ckey(key)
  local ci = self.m.cause_index
  if ci[key] == nil then
    self.ci_count = self.ci_count + 1
    if self.ci_count > self.cfg.cause_index_max then  -- strop: zahod najstarsi zaznam
      local ok_key, ok_d = nil, nil
      for k, e in pairs(ci) do
        if ok_d == nil or e.d < ok_d or (e.d == ok_d and k < ok_key) then ok_key, ok_d = k, e.d end
      end
      ci[ok_key] = nil
      self.ci_count = self.ci_count - 1
    end
  end
  ci[key] = { n = n, d = day or self.day }
  self.manifest_dirty = true
end

-- Public API (stable)
function Log:clearCause(key)
  if self.state ~= "ok" then return end
  key = _ckey(key)
  if self.m.cause_index[key] == nil then return end
  self.m.cause_index[key] = nil
  self.ci_count = self.ci_count - 1
  self.manifest_dirty = true
end

-- Public API (stable)
-- Dedupe externych reportov (boss report_id): posledne REPORT_RING id v manifeste (preziju restart).
local REPORT_RING = 64
function Log:seenReport(id)
  if self.m == nil then return false end
  for i = 1, #self.m.reports do if self.m.reports[i] == id then return true end end
  return false
end

-- Public API (stable)
function Log:markReport(id)
  if self.state ~= "ok" then return end
  self.m.reports[#self.m.reports + 1] = id
  while #self.m.reports > REPORT_RING do table.remove(self.m.reports, 1) end
  self.manifest_dirty = true
end

-- Public API (stable)
-- Hysteraza nedostatku/prebytku: "low" | "high" | nil
function Log:flag(station_id, category)
  if self.state ~= "ok" then return nil end
  local row = self.m.shortage_flags[station_id]
  return row and row[category] or nil
end

-- Public API (stable)
function Log:setFlag(station_id, category, value)
  if self.state ~= "ok" then return end
  local flags = self.m.shortage_flags
  if value ~= nil then
    flags[station_id] = flags[station_id] or {}
    flags[station_id][category] = value
  elseif flags[station_id] ~= nil then
    flags[station_id][category] = nil
    if next(flags[station_id]) == nil then flags[station_id] = nil end
  end
  self.manifest_dirty = true
end

-- ---------------------------------------------------------------------------------------------
-- Citanie
-- ---------------------------------------------------------------------------------------------

-- Internal: vyhovuje zaznam filtru?
local function _matches(rec, f)
  if f.prefix ~= nil and rec.t:sub(1, #f.prefix) ~= f.prefix then return false end
  if f.min_severity ~= nil and rec.s < f.min_severity then return false end
  if f.day_from ~= nil and rec.d < f.day_from then return false end
  if f.day_to ~= nil and rec.d > f.day_to then return false end
  if f.subject ~= nil then
    local hit = false
    for i = 1, #(rec.sub or {}) do if rec.sub[i] == f.subject then hit = true; break end end
    if not hit then return false end
  end
  return true
end

-- Public API (stable)
-- filter = { since? (n >= since, inclusive), before? (n < before, exclusive), limit (<= query_max), prefix?, subject?, min_severity?, day_from?,
-- day_to?, tier = "all"|"hot" }. Vrati (zoznam od najnovsieho, info = { damaged = n, truncated = bool }).
-- Zaznam sa vracia ako kopia (volajuci ho smie menit).
function Log:query(filter)
  filter = filter or {}
  local limit = math.min(filter.limit or self.cfg.query_max, self.cfg.query_max)
  local out, info, bytes = {}, { damaged = 0, truncated = false }, 0
  if self.state ~= "ok" then return out, info end
  local lists = { { self.m.segments, SEG_PREFIX } }
  if filter.tier ~= "hot" then lists[2] = { self.m.chronicle.segments, CHR_PREFIX } end
  for li = 1, #lists do
    local metas, prefix = lists[li][1], lists[li][2]
    for mi = #metas, 1, -1 do
      local meta = metas[mi]
      if filter.since ~= nil and meta.last_n < filter.since then return out, info end
      if meta.count > 0 and (filter.before == nil or meta.first_n < filter.before)
          -- segment bez hladaneho typu sa ani nenacita (poskodeny sa stale pocita)
          and (filter.prefix == nil or self.damaged[prefix .. meta.k] or _mayMatch(meta, filter.prefix)) then
        local events = _events(self, prefix .. meta.k, meta)
        if events == nil then
          info.damaged = info.damaged + 1
        else
          _indexTypes(self, meta, events)
          for i = #events, 1, -1 do
            local rec = events[i]
            if filter.since ~= nil and rec.n < filter.since then return out, info end
            if (filter.before == nil or rec.n < filter.before) and _matches(rec, filter) then
              local size = sb2_storage.estimateJsonSize(rec) + 1
              if #out >= limit or (self.cfg.query_max_bytes and bytes + size > self.cfg.query_max_bytes) then
                info.truncated = true
                return out, info
              end
              bytes = bytes + size
              out[#out + 1] = sb2_util.deepCopy(rec)
            end
          end
        end
      end
    end
  end
  return out, info
end

-- Public API (stable)
-- Posledna udalost, ktora ma dany subjekt ("st:<id>", "fac:<id>"...); nil ak ziadna v hot ringu.
function Log:latestFor(subject)
  local recs = self:query({ subject = subject, limit = 1, tier = "hot" })
  return recs[1]
end

-- Public API (stable)
-- Strom prici zaznamu n: { n, record?, missing? = dovod, causes = {...} }. depth <= 8, uzly <= 64.
function Log:causes(n, depth)
  depth = math.min(depth or 8, 8)
  local budget = { left = 64 }
  local function build(cn, d)
    budget.left = budget.left - 1
    local rec, why = self:get(cn)
    local node = { n = cn, record = rec and sb2_util.deepCopy(rec) or nil, missing = (rec == nil) and why or nil, causes = {} }
    if rec ~= nil and rec.c ~= nil and d < depth then
      for i = 1, #rec.c do
        if budget.left > 0 then node.causes[#node.causes + 1] = build(rec.c[i], d + 1) end
      end
    end
    return node
  end
  return build(n, 1)
end

-- Public API (stable)
-- Zaznamy, ktore (do hlbky depth <= 4) odkazuju na n; O(N) sken hot ringu, iba pre UI.
function Log:consequences(n, depth)
  depth = math.min(depth or 4, 4)
  local wanted, out = { [n] = true }, {}
  if self.state ~= "ok" then return out end
  for level = 1, depth do
    local found = {}
    local metas = self.m.segments
    for mi = 1, #metas do
      local events = _events(self, SEG_PREFIX .. metas[mi].k, metas[mi])
      for i = 1, #(events or {}) do
        local rec = events[i]
        for j = 1, #(rec.c or {}) do
          if wanted[rec.c[j]] and not wanted[rec.n] then found[rec.n] = rec end
        end
      end
    end
    local keys = {}
    for k in pairs(found) do keys[#keys + 1] = k end
    table.sort(keys)
    if #keys == 0 then break end
    for _, k in ipairs(keys) do
      wanted[k] = true
      if #out < 100 then out[#out + 1] = sb2_util.deepCopy(found[k]) end
    end
  end
  return out
end

-- Public API (stable)
function Log:stats()
  local m = self.m
  local out = { state = self.state, reason = self.reason, mode = self.mode }
  if m == nil then return out end
  local damaged = 0
  for _ in pairs(self.damaged) do damaged = damaged + 1 end
  local hot_count = 0
  for i = 1, #m.segments do hot_count = hot_count + m.segments[i].count end
  out.log_uid, out.next_n, out.hot_count, out.chronicle_count = m.log_uid, m.next_n, hot_count, m.chronicle.count
  out.hot_segments, out.chronicle_segments = #m.segments, #m.chronicle.segments
  out.bytes, out.hot_bytes, out.chronicle_bytes = _totalBytes(self), self.hot_bytes, self.chr_bytes
  out.first_n, out.damaged_segments = _hotFirst(self), damaged
  for k, v in pairs(m.stats) do out[k] = v end
  return out
end

-- Public API (stable)
-- Poslednych `mirror_tail` zaznamov typov s mirror = true (najnovsie prve); cache podla next_n.
function Log:mirrorTail()
  if self.state ~= "ok" then return {} end
  if self.mc_n == self.m.next_n and self.mc ~= nil then return self.mc end
  local out = {}
  local tail = self.cfg.mirror_tail
  local metas = self.m.segments
  for mi = #metas, 1, -1 do
    local events = _events(self, SEG_PREFIX .. metas[mi].k, metas[mi])
    for i = #(events or {}), 1, -1 do
      local def = self.types.cfg.types[events[i].t]
      if def ~= nil and def.mirror then
        out[#out + 1] = events[i]
        if #out >= tail then break end
      end
    end
    if #out >= tail then break end
  end
  self.mc, self.mc_n = out, self.m.next_n
  return out
end

-- Public API (stable)
-- { last, disabled } pre kluc `lm` zrkadla.
function Log:mirrorMeta()
  return { last = self.m and (self.m.next_n - 1) or 0, disabled = self.state ~= "ok" }
end

-- ---------------------------------------------------------------------------------------------
-- Flush, reset
-- ---------------------------------------------------------------------------------------------

-- Internal: pomocna kontrola kapacity "spolocne storage" (prekrocenie limitu = skus zmensit)
local function _isLimitError(err) return tostring(err):find("would exceed", 1, true) ~= nil end

-- Public API (stable)
-- Zapise zmenene segmenty a manifest (v tomto poradi), potom zmaze stare kluce. Vrati true/false.
-- Poradie drzi atomickost: kym nie je zapisany novy manifest, stary ukazuje na existujuce kluce. Vynimka:
-- ak zapis narazi na strop uloziska, najprv sa uvolnia kluce, na ktore novy manifest neodkazuje (inak by
-- "nove + este nezmazane stare" prekrocilo 4 MiB a dennik by sa vypol). Pad medzi mazanim a manifestom
-- necha stary manifest s chybajucim zahadzovanym segmentom: ten sa len oznaci ako poskodeny.
-- Chyba zapisu: najprv zmensenie a jeden retry, potom vypnutie denniku (nikdy nezhodi ekonomiku).
function Log:flush()
  if self.state ~= "ok" then return true end
  if not self.manifest_dirty and next(self.dirty) == nil and next(self.deletes) == nil then return true end
  local function writeAll()
    for _, key in ipairs(sb2_util.sortedKeys(self.dirty)) do
      local info = self.dirty[key]
      local events = _events(self, key, info.meta)
      if events ~= nil then
        local list = info.chronicle and self.m.chronicle.segments or self.m.segments
        if info.meta ~= list[#list] and info.meta.sum == nil then _seal(info.meta, events) end
        self.backend.save(key, { schema_version = sb2_event_log.SCHEMA_VERSION, k = info.meta.k, events = events })
      end
    end
    local pins = {}
    for n in pairs(self.pins) do pins[#pins + 1] = n end
    table.sort(pins)
    self.m.pins = pins
    self.m.chronicle.bytes = self.chr_bytes
    self.backend.save(sb2_event_log.MANIFEST_KEY, self.m)
  end
  local function deleteAll()
    for _, key in ipairs(sb2_util.sortedKeys(self.deletes)) do
      if self.dirty[key] == nil then self.backend.delete(key) end
    end
  end
  local ok, err = pcall(function()
    local wok, werr = pcall(writeAll)
    if not wok then
      if not _isLimitError(werr) or next(self.deletes) == nil then error(werr, 0) end
      _say(self, "storage is full, removing unreferenced segments before writing", "warn")
      deleteAll()
      writeAll()
    end
    deleteAll()
  end)
  if ok then
    self.dirty, self.deletes, self.manifest_dirty, self.flush_retry = {}, {}, false, false
    return true
  end
  _say(self, "flush failed: " .. tostring(err), "error")
  if not self.flush_retry then
    self.flush_retry = true
    self:shrink("storage write failed")
    return self:flush()
  end
  self:disable("storage write failed twice: " .. tostring(err))
  return false
end

-- Public API (stable)
-- Zapise mod storage na disk hned (ak backend vie); volat po dennom kroku a pri uninit.
function Log:sync()
  if self.state ~= "ok" or type(self.backend.flush) ~= "function" then return true end
  local ok, err = pcall(self.backend.flush)
  if not ok then
    _say(self, "storage sync failed: " .. tostring(err), "error")
    return false
  end
  return true
end

-- Public API (stable)
-- Admin reset: kluce dennika sa PREMENUJU na `sb2_event_log_bak_<den>...` (jedna zaloha, predosla sa
-- zmaze; kopia by pri velkom dennik mohla prekrocit strop storage) a zacne novy dennik s novym
-- log_uid. Jedina cesta z `disabled`. Pouzivatela (admin) overuje volajuci (host). Vrati true, info.
function Log:reset(day, universe_uid)
  sb2_util.require(_isInt(day) and day >= 0, "event log reset: day required")
  local uid = universe_uid or self.uid
  sb2_util.require(type(uid) == "string" and #uid > 0, "event log reset: universe uid required")
  local epoch = 1
  if self.m ~= nil then epoch = tonumber((self.m.log_uid or ""):match("_e(%d+)$")) or 1 end
  local backed, lost = 0, 0
  local ok, err = pcall(function()
    -- admin reset je vedomy novy zaciatok: odomkne vlastne storage zamknute markerom (spolocne nie, to je
    -- marker celeho vesmiru)
    if self.mode == "own" and type(self.backend.resetMarker) == "function" then self.backend.resetMarker() end
    local prefix = BAK_PREFIX .. day
    local keys = self.backend.keys() or {}
    for _, k in ipairs(keys) do  -- jedna zaloha: stare zalohy prec
      if k:sub(1, #BAK_PREFIX) == BAK_PREFIX and k:sub(1, #prefix) ~= prefix then self.backend.delete(k) end
    end
    for _, k in ipairs(keys) do
      if k == sb2_event_log.MANIFEST_KEY or k:sub(1, #OWN_PREFIX) == OWN_PREFIX then
        local target = prefix .. k:sub(#sb2_event_log.MANIFEST_KEY + 1)
        local rok, value = pcall(self.backend.load, k)
        if rok and type(value) == "table" then
          self.backend.save(target, value)
          backed = backed + 1
        else
          lost = lost + 1
        end
        self.backend.delete(k)
      end
    end
  end)
  if not ok then
    self:disable("reset failed, the old log is kept as it was: " .. tostring(err))
    return false, { error = tostring(err) }
  end
  self.cache, self.cache_order, self.dirty, self.deletes, self.damaged = {}, {}, {}, {}, {}
  self.verified = {}
  self.drops, self.mc, self.mc_n = {}, nil, nil
  self.m = _newManifest(uid, epoch + 1)
  self.state, self.reason, self.manifest_dirty = "ok", nil, true
  _recountBytes(self)
  _say(self, "RESET by admin on day " .. day .. ": " .. backed .. " key(s) backed up as " .. BAK_PREFIX .. day
    .. (lost > 0 and (", " .. lost .. " unreadable key(s) not backed up") or "") .. ", new log " .. self.m.log_uid, "warn")
  self:flush()
  return true, { log_uid = self.m.log_uid, backed_up = backed, unreadable = lost, backup_prefix = BAK_PREFIX .. day }
end

_G["sb2_event_log"] = sb2_event_log
return sb2_event_log
