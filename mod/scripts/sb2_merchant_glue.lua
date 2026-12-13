-- mod/scripts/sb2_merchant_glue.lua
-- Spolocna strana merchant hooku (M6) pre NPC aj objekty: najde trh stanice sveta, drzi
-- cache snapshotu cien a jazyka hraca a dekoruje merchant config cez sb2_merchant_hook.
-- Bezi v serverovom world kontexte (NPC / objekt), kde je market stav v world property
-- (zapisuje ho agent stanice, sb2_station_agent). Nic nezapisuje, nic neblokuje.
-- Bezpecnost: ked cokolvek zlyha (chybajuci stav, poskodeny stav, chyba v kode), vrati sa
-- NEUPRAVENY FU config a chyba sa zaloguje raz (no silent failures, ziadny pad).
-- Engine nezavisle jadro je v `new(env)` (testy), engine env vyrobi `engineProvider()`.
-- Used by: sb2_merchant_npc.lua, sb2_merchant_object.lua
-- Performance: decorate() = cache hit v cache_ttl_seconds (default 20 s); inak jedno
--   world.getProperty (~13 KB) + zlozenie snapshotu; ziadny JSON parse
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
local sb2_station = sb2_load("sb2_station")
local sb2_storage = sb2_load("sb2_storage")
local sb2_market_state = sb2_load("sb2_market_state")
local sb2_host_protocol = sb2_load("sb2_host_protocol")
local sb2_i18n = sb2_load("sb2_i18n")
local sb2_merchant_hook = sb2_load("sb2_merchant_hook")
local sb2_auto_station = sb2_load("sb2_auto_station")

local sb2_merchant_glue = {}

sb2_merchant_glue.LANGUAGE_MESSAGE = "sb2.merchant.language"
sb2_merchant_glue.WORLD_ID_PROPERTY = "sb2_world_id"  -- rovnaky kluc ako objects/sb2_market (read-only tu)

local Provider = {}
Provider.__index = Provider

-- Public API (stable)
-- env = { cfg (merchant config), hcfg (sb2_host config), ecfg (economy config, nepouzite zatial),
--         now() -> sekundy, get_property(key), world_id() -> string|nil, unit_price(name) -> number|nil,
--         log(msg, level), request_language(source_id) -> promise|nil, i18n = sb2_i18n (volitelne),
--         auto = sb2_auto_station requester (volitelne; bez neho sa stanica nezaklada automaticky) }
function sb2_merchant_glue.new(env)
  sb2_util.require(type(env) == "table", "merchant glue: env required")
  sb2_merchant_hook.validateConfig(env.cfg)
  sb2_util.require(type(env.hcfg) == "table" and type(env.hcfg.agent_uid_property) == "string", "merchant glue: env.hcfg required")
  for _, name in ipairs({ "now", "get_property", "world_id", "unit_price", "log" }) do
    sb2_util.require(type(env[name]) == "function", "merchant glue: env." .. name .. " must be a function")
  end
  return setmetatable({ env = env, i18n = env.i18n or sb2_i18n, cache = nil, warned = {}, last_day = nil,
    langs = {}, pending = {} }, Provider)
end

-- Internal: log raz na (kluc); level warn/error/info
local function _logOnce(self, key, msg, level)
  if self.warned[key] then return end
  self.warned[key] = true
  self.env.log("[SB2_MERCHANT] " .. msg, level)
end

-- Internal: nacita a zvaliduje market stav stanice tohto sveta. Vrati state, station_id | nil, reason, detail.
local function _loadState(self)
  local env = self.env
  local uid = env.get_property(env.hcfg.agent_uid_property)
  if type(uid) ~= "string" or uid == "" then return nil, "no_uid" end
  local wid = env.world_id()
  if type(wid) ~= "string" or wid == "" then return nil, "no_world_id" end
  local station_id = sb2_station.resolveStationId(nil, wid)
  local raw = env.get_property(sb2_storage.marketKey(station_id, uid))
  if raw == nil then return nil, "no_state", station_id end
  local ok, err = pcall(sb2_market_state.validate, raw)
  if not ok then return nil, "invalid_state", station_id .. ": " .. tostring(err) end
  return raw, station_id
end

-- Internal: cache vstupu (stav + snapshoty per jazyk); obnova po cache_ttl_seconds
local function _entry(self)
  local now = self.env.now()
  local c = self.cache
  if c ~= nil and now - c.at < self.env.cfg.cache_ttl_seconds and now >= c.at then return c end
  local ok, state, a, b = pcall(_loadState, self)
  c = { at = now, snaps = {} }
  if not ok then
    c.reason = "error"
    _logOnce(self, "load_error", "cannot read market state, merchants keep FU prices: " .. tostring(state), "error")
  elseif state == nil then
    c.reason = a
    local key = tostring(a) .. ":" .. tostring(b)
    if a == "invalid_state" then
      _logOnce(self, key, "market state is invalid, merchants keep FU prices (agent will not overwrite it): " .. tostring(b), "warn")
    else
      _logOnce(self, key, "no market state for this world (" .. tostring(a) .. (b and (", station " .. tostring(b)) or "")
        .. "), merchants keep FU prices; " .. (self.env.auto ~= nil
          and "an automatic station is requested for this world (docs/auto-stations.md)"
          or "place an sb2_market terminal so the host can bootstrap the station"), "info")
    end
  else
    c.state, c.station_id = state, a
  end
  self.cache = c
  return c
end

-- Internal: snapshot pre jazyk (lazy, v cache vstupu)
local function _snapshot(self, lang)
  lang = lang or self.i18n.resolveLanguage(nil)
  local c = _entry(self)
  if c.state == nil then return nil end
  local snap = c.snaps[lang]
  if snap == nil then
    local i18n = self.i18n
    i18n.load(lang)
    snap = sb2_merchant_hook.buildSnapshot(c.state, { cfg = self.env.cfg, labels = i18n.section("reason"),
      suffix_labels = i18n.section("faction"), translate = i18n.t })
    c.snaps[lang] = snap
    if self.last_day ~= c.state.day_index or self.last_station ~= c.station_id then
      self.last_day, self.last_station = c.state.day_index, c.station_id
      self.env.log("[SB2_MERCHANT] price snapshot for station " .. c.station_id .. ", day " .. tostring(c.state.day_index)
        .. ", " .. sb2_util.count(snap.items) .. " of " .. sb2_util.count(c.state.items) .. " tracked items differ from FU prices", "info")
    end
  end
  return snap
end

-- Internal: jazyk hraca z cache; asynchronne si vyziada jeho aktualnu hodnotu pre dalsie otvorenie.
-- Server nepozna jazyk klienta, preto sa pyta hraca (sb2_merchant_client.lua); prve otvorenie
-- pouzije default jazyk.
local function _language(self, source_id)
  if source_id == nil then return nil end
  local now = self.env.now()
  local p = self.pending[source_id]
  if p ~= nil then
    local fin_ok, finished = pcall(p.finished, p)
    if fin_ok and finished then
      self.pending[source_id] = nil
      local succ_ok, succeeded = pcall(p.succeeded, p)
      if succ_ok and succeeded then
        local rok, lang = pcall(p.result, p)
        if rok and type(lang) == "string" and self.i18n.isSupported(lang) then
          self.langs[source_id] = { lang = lang, at = now }
        end
      end
    end
  end
  local cached = self.langs[source_id]
  if (cached == nil or now - cached.at >= self.env.cfg.language_cache_seconds) and self.pending[source_id] == nil
    and type(self.env.request_language) == "function" then
    local ok, promise = pcall(self.env.request_language, source_id)
    if ok and promise ~= nil then self.pending[source_id] = promise end
  end
  return cached and cached.lang or nil
end

-- Internal: svet este nema market stav -> pozadaj o automaticku stanicu (sb2_auto_station). Dedupe,
-- kvalifikacia a stropy riesi requester a host; tu iba zachytime chybu (obchodnik sa musi otvorit).
-- "invalid_state" sa nikdy nezaklada znova (agent poskodeny stav neprepise).
local function _requestStation(self, kind, name, source_id)
  local auto = self.env.auto
  local c = self.cache
  if auto == nil or c == nil or c.reason == "invalid_state" or c.reason == "error" then return end
  local ok, err = pcall(auto.consider, auto, { kind = kind, name = name, source_id = source_id })
  if not ok then _logOnce(self, "auto_error", "automatic station request failed: " .. tostring(err), "error") end
end

-- Public API (stable)
-- Zdekoruje config obchodnika. Nikdy nehodi chybu; pri problemoch vrati ten isty `trading`.
-- kind = "npc" | "object", name = npcType / objectName (pre log), source_id = entity id hraca.
function Provider:decorate(trading, kind, name, source_id)
  if not self.env.cfg.enabled or type(trading) ~= "table" then return trading end
  local ok, result, stats = pcall(function()
    local lang = _language(self, source_id)
    local snap = _snapshot(self, lang)
    if snap == nil then
      _requestStation(self, kind, name, source_id)
      return trading, nil
    end
    return sb2_merchant_hook.decorate(trading, snap, { cfg = self.env.cfg, unit_price = self.env.unit_price })
  end)
  if not ok then
    _logOnce(self, "decorate_error", "decorate failed, opening the merchant with unmodified FU config: " .. tostring(result), "error")
    return trading
  end
  if stats ~= nil and (stats.priced > 0 or stats.sell > 0) then
    self.env.log("[SB2_MERCHANT] " .. tostring(kind) .. " " .. tostring(name) .. ": " .. stats.priced .. " entries repriced ("
      .. stats.reasons .. " with reason), " .. stats.sell .. " sell prices", "info")
  end
  return result
end

-- Public API (stable)
-- Zahodi cache (testy, zmena jazyka)
function Provider:reset()
  self.cache, self.langs, self.pending = nil, {}, {}
end

-- Internal: engine log
local function engineLog(msg, level)
  if level == "error" then sb.logError(msg) elseif level == "warn" then sb.logWarn(msg) else sb.logInfo(msg) end
end

local engine_provider = nil
local engine_failed = false

-- Public API (stable)
-- Provider nad skutocnym enginom (world/root API), jeden na script kontext. Pri chybe nastavenia
-- (zly config, chybajuce API) vrati nil a zaloguje raz; volajuci pouzije FU config.
function sb2_merchant_glue.engineProvider()
  if engine_provider ~= nil then return engine_provider end
  if engine_failed then return nil end
  local ok, result = pcall(function()
    sb2_util.require(type(world) == "table" and type(world.getProperty) == "function", "world.getProperty not available")
    sb2_util.require(type(root) == "table" and type(root.itemConfig) == "function", "root.itemConfig not available")
    local unit_cache = {}
    local hcfg = sb2_host_protocol.loadConfig()
    local auto, auto_why = sb2_auto_station.engineRequester(hcfg, engineLog)
    if auto == nil then
      engineLog("[SB2_MERCHANT] automatic stations off: " .. tostring(auto_why), "info")
    end
    return sb2_merchant_glue.new({
      auto = auto,
      cfg = sb2_config.load(sb2_merchant_hook.CONFIG_PATH),
      hcfg = hcfg,
      now = function() return os.time() end,
      get_property = function(key) return world.getProperty(key) end,
      world_id = function()
        if type(world.id) == "function" then return world.id() end
        return world.getProperty(sb2_merchant_glue.WORLD_ID_PROPERTY)
      end,
      unit_price = function(name)
        local cached = unit_cache[name]
        if cached == nil then
          local ok2, cfg = pcall(root.itemConfig, name)
          cached = false
          if ok2 and type(cfg) == "table" and type(cfg.config) == "table" and type(cfg.config.price) == "number" then cached = cfg.config.price end
          unit_cache[name] = cached
        end
        return cached or nil
      end,
      log = engineLog,
      request_language = function(source_id)
        if type(world.sendEntityMessage) ~= "function" then return nil end
        return world.sendEntityMessage(source_id, sb2_merchant_glue.LANGUAGE_MESSAGE)
      end,
    })
  end)
  if not ok then
    engine_failed = true
    engineLog("[SB2_MERCHANT] setup failed, merchants keep FU prices: " .. tostring(result), "error")
    return nil
  end
  engine_provider = result
  return result
end

_G["sb2_merchant_glue"] = sb2_merchant_glue
return sb2_merchant_glue
