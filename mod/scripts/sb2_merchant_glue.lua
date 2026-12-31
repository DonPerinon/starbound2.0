-- mod/scripts/sb2_merchant_glue.lua
-- Spolocna strana merchant hooku (M6) pre NPC aj objekty: najde trh stanice sveta, drzi
-- cache snapshotu cien a jazyka hraca a dekoruje merchant config cez sb2_merchant_hook.
-- Hlavna slucka obchodu (docs/player-trade-loop.md 4): engine spravy `onBuy` / `onSell` od MerchantPane
-- zmeni na TradeReport v1 (sb2_trade_report) a posle ich agentovi stanice na tom istom svete
-- (`sb2.agent.trade`, world.sendEntityMessage na agent_unique_id), ktory zapise hracsky tlak a hned
-- prepocita cenu. Cache snapshotu sa zahodi po zapise (vlastna) a pri zmene world property
-- sb2_market_rev (ostatni obchodnici na svete).
-- Bezi v serverovom world kontexte (NPC / objekt), kde je market stav v world property
-- (zapisuje ho agent stanice, sb2_station_agent). Nic nezapisuje, nic neblokuje.
-- Bezpecnost: ked cokolvek zlyha (chybajuci stav, poskodeny stav, chyba v kode), vrati sa
-- NEUPRAVENY FU config a chyba sa zaloguje raz (no silent failures, ziadny pad).
-- Engine nezavisle jadro je v `new(env)` (testy), engine env vyrobi `engineProvider()`.
-- Used by: sb2_merchant_npc.lua, sb2_merchant_object.lua
-- Performance: decorate() = jedno male world.getProperty (revizia) + cache hit v cache_ttl_seconds (default 20 s);
--   inak jedno world.getProperty (~13 KB) + zlozenie snapshotu; ziadny JSON parse. onTrade = raz za obchod.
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
local sb2_trade_report = sb2_load("sb2_trade_report")

local sb2_merchant_glue = {}

sb2_merchant_glue.LANGUAGE_MESSAGE = "sb2.merchant.language"
-- pane zmluv (klient) -> obchodnik: id stanice tohto sveta
sb2_merchant_glue.STATION_MESSAGE = "sb2.merchant.station"
sb2_merchant_glue.WORLD_ID_PROPERTY = "sb2_world_id"  -- rovnaky kluc ako objects/sb2_market (read-only tu)
sb2_merchant_glue.TAGS_CONFIG_PATH = "/configs/sb2_economy_tags.config"  -- sledovane predmety = item_overrides
-- engine spravy MerchantPane (source/frontend/StarMerchantInterface.cpp) -> druh obchodu z pohladu hraca
sb2_merchant_glue.TRADE_MESSAGES = { onBuy = "buy", onSell = "sell" }

local Provider = {}
Provider.__index = Provider

-- Public API (stable)
-- env = { cfg (merchant config), hcfg (sb2_host config), ecfg (economy config, nepouzite zatial),
--         now() -> sekundy, get_property(key), world_id() -> string|nil, unit_price(name) -> number|nil,
--         log(msg, level), request_language(source_id) -> promise|nil, i18n = sb2_i18n (volitelne),
--         auto = sb2_auto_station requester (volitelne; bez neho sa stanica nezaklada automaticky),
--         obchod (volitelne, bez nich onTrade nic nerobi): trade_cfg (sb2_trade_report config), tracked(name) -> bool,
--         entity_id() -> number, next_seq() -> int (monotonne per entita), world_time() -> number,
--         send_agent(message, args) -> promise|nil }
function sb2_merchant_glue.new(env)
  sb2_util.require(type(env) == "table", "merchant glue: env required")
  sb2_merchant_hook.validateConfig(env.cfg)
  sb2_util.require(type(env.hcfg) == "table" and type(env.hcfg.agent_uid_property) == "string", "merchant glue: env.hcfg required")
  for _, name in ipairs({ "now", "get_property", "world_id", "unit_price", "log" }) do
    sb2_util.require(type(env[name]) == "function", "merchant glue: env." .. name .. " must be a function")
  end
  return setmetatable({ env = env, i18n = env.i18n or sb2_i18n, cache = nil, warned = {}, last_day = nil,
    langs = {}, pending = {}, trade_pending = {} }, Provider)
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
  -- revizia market stavu (agent ju zvysi po hracovom obchode): zmena = cache sa zahodi hned, nie az po TTL
  local rok, rev = pcall(self.env.get_property, sb2_trade_report.REV_PROPERTY)
  if not rok then rev = nil end
  if c ~= nil and c.rev == rev and now - c.at < self.env.cfg.cache_ttl_seconds and now >= c.at then return c end
  local ok, state, a, b = pcall(_loadState, self)
  c = { at = now, snaps = {}, rev = rev }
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
    snap.contracts_caption = i18n.t("merchant.contracts_button")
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
    if #self.trade_pending > 0 then self:pumpTrades() end
    local lang = _language(self, source_id)
    local snap = _snapshot(self, lang)
    if snap == nil then
      _requestStation(self, kind, name, source_id)
      return trading, nil
    end
    local state = self.cache and self.cache.state
    local hidden = state and sb2_market_state.hiddenItems(state, state.day_index) or nil
    local out, st = sb2_merchant_hook.decorate(trading, snap, { cfg = self.env.cfg, unit_price = self.env.unit_price,
      hidden = hidden })
    local open = state and sb2_market_state.openContracts(state, state.day_index) or 0
    return sb2_merchant_hook.withContractButton(out, open, snap.contracts_caption), st
  end)
  if not ok then
    _logOnce(self, "decorate_error", "decorate failed, opening the merchant with unmodified FU config: " .. tostring(result), "error")
    return trading
  end
  if stats ~= nil and (stats.hidden or 0) > 0 then
    self.env.log("[SB2_MERCHANT] " .. tostring(kind) .. " " .. tostring(name) .. ": " .. stats.hidden
      .. " item(s) hidden, sold out (delivery contract)", "info")
  end
  if stats ~= nil and (stats.priced > 0 or stats.sell > 0) then
    self.env.log("[SB2_MERCHANT] " .. tostring(kind) .. " " .. tostring(name) .. ": " .. stats.priced .. " entries repriced ("
      .. stats.reasons .. " with reason), " .. stats.sell .. " sell prices", "info")
  end
  return result
end

-- Public API (stable): odpoved na STATION_MESSAGE; { ok, station_id } | { ok = false }
function Provider:stationReply()
  local ok, wid = pcall(self.env.world_id)
  if not ok or type(wid) ~= "string" or wid == "" then return { ok = false } end
  return { ok = true, station_id = sb2_station.resolveStationId(nil, wid) }
end

-- Internal: vyhodnoti odpoved agenta na trade report; vrati true ak je report vybaveny
local function _settleTrade(self, it)
  local p = it.promise
  local fok, finished = pcall(p.finished, p)
  if not fok or not finished then return false end
  local sok, succeeded = pcall(p.succeeded, p)
  local id = it.report.report_id
  if sok and succeeded then
    local _, reply = pcall(p.result, p)
    if type(reply) == "table" and reply.ok == true then
      if reply.result == "applied" then self.cache = nil end  -- dalsie otvorenie tohto obchodnika = nova cena
      return true
    end
    local reason = type(reply) == "table" and reply.reason or tostring(reply)
    if reason == "no_state" or reason == "disabled" then
      _logOnce(self, "trade_" .. tostring(reason), "trades are not counted on this world (station agent: " .. tostring(reason) .. ")", "info")
    else
      self.env.log("[SB2_TRADE] error: trade " .. id .. " refused by the station agent: " .. tostring(reason) .. " "
        .. tostring(type(reply) == "table" and reply.detail or ""), "error")
    end
    return true
  end
  local _, err = pcall(p.error, p)
  if it.attempts < 3 then
    it.promise = nil  -- znova pri dalsom obchode / otvoreni (agent deduplikuje podla report_id)
    self.env.log("[SB2_TRADE] warning: trade " .. id .. " not delivered to the station agent (" .. tostring(err)
      .. "), will retry", "warn")
    return false
  end
  self.env.log("[SB2_TRADE] error: trade " .. id .. " dropped after " .. it.attempts .. " attempts (" .. tostring(err) .. ")", "error")
  return true
end

-- Internal: jeden pokus o odoslanie reportu agentovi (it.promise alebo nil)
local function _sendTrade(self, it)
  it.attempts = it.attempts + 1
  local ok, promise = pcall(self.env.send_agent, sb2_host_protocol.MSG.trade, it.args)
  if ok and promise ~= nil then it.promise = promise; return true end
  self.env.log("[SB2_TRADE] warning: trade " .. it.report.report_id .. " cannot be sent to the station agent ("
    .. tostring(promise) .. "), attempt " .. it.attempts, "warn")
  return false
end

-- Internal: odoslanie zlyhalo hned (bez promise): po 3 pokusoch report zahodit s chybou, inak ponechat
local function _sendFailedDone(self, it)
  if it.attempts < 3 then return false end
  self.env.log("[SB2_TRADE] error: trade " .. it.report.report_id .. " dropped after " .. it.attempts
    .. " attempts (cannot be sent to the station agent)", "error")
  return true
end

-- Internal: dorucenie cakajucich reportov (bez update ticku: vola sa pri obchode a otvoreni obchodnika).
-- Na serveri je sprava agentovi na tom istom svete synchronna, takze fronta je takmer vzdy prazdna.
local function _pumpTrades(self)
  local keep = {}
  for i = 1, #self.trade_pending do
    local it = self.trade_pending[i]
    local done
    if it.promise == nil then
      if _sendTrade(self, it) then done = _settleTrade(self, it) else done = _sendFailedDone(self, it) end
    else
      done = _settleTrade(self, it)
    end
    if not done then keep[#keep + 1] = it end
  end
  self.trade_pending = keep
end

-- Internal (metoda kvoli poradiu definicii): dorucenie cakajucich reportov
function Provider:pumpTrades()
  _pumpTrades(self)
end

-- Public API (stable)
-- Hracov obchod u tohto obchodnika: kind = "buy" | "sell", summary = engine summary onBuy/onSell
-- (fork F13 pridava player = {name, uuid}; bez neho meno "?"). Postavi TradeReport v1 a posle ho agentovi
-- stanice. Nikdy nehadze. Vrati report alebo nil + dovod (disabled, no_uid, no_world_id, no_tracked_items, bad_summary, error).
function Provider:onTrade(kind, summary)
  local env = self.env
  local tcfg = env.trade_cfg
  if not env.cfg.enabled or type(tcfg) ~= "table" or tcfg.enabled ~= true or type(env.send_agent) ~= "function" then
    return nil, "disabled"
  end
  local ok, report, why = pcall(function()
    _pumpTrades(self)
    local uid = env.get_property(env.hcfg.agent_uid_property)
    if type(uid) ~= "string" or uid == "" then return nil, "no_uid" end
    local wid = env.world_id()
    if type(wid) ~= "string" or wid == "" then return nil, "no_world_id" end
    local r, w, truncated = sb2_trade_report.build(kind, summary, { world_id = wid, entity_id = env.entity_id(),
      seq = env.next_seq(), station_id = sb2_station.resolveStationId(nil, wid), at = env.world_time(),
      tracked = env.tracked, unit_price = env.unit_price, max_lines = tcfg.max_lines })
    if r == nil then return nil, w end
    if truncated and truncated > 0 then
      env.log("[SB2_TRADE] warning: report " .. r.report_id .. " had more than " .. tcfg.max_lines
        .. " tracked items, " .. truncated .. " smallest lines dropped", "warn")
    end
    env.log(sb2_trade_report.reportLog(r), "info")
    local it = { report = r, attempts = 0, args = { protocol = env.hcfg.protocol_version, uid = uid, report = r } }
    local settled
    if _sendTrade(self, it) then settled = _settleTrade(self, it) else settled = _sendFailedDone(self, it) end
    if not settled then
      if #self.trade_pending >= tcfg.max_pending then
        local dropped = table.remove(self.trade_pending, 1)
        env.log("[SB2_TRADE] error: pending trade queue full, report " .. dropped.report.report_id .. " dropped", "error")
      end
      self.trade_pending[#self.trade_pending + 1] = it
    end
    return r
  end)
  if not ok then
    _logOnce(self, "trade_error", "trade report failed, trade not counted: " .. tostring(report), "error")
    return nil, "error"
  end
  if report == nil then
    if why == "no_uid" or why == "no_world_id" then
      _logOnce(self, "trade_" .. why, "trades are not counted on this world (" .. why .. ", no station economy yet)", "info")
    elseif why == "bad_summary" then
      _logOnce(self, "trade_bad_" .. tostring(kind), "malformed " .. tostring(kind) .. " summary from the merchant pane, trade not counted", "error")
    end
  end
  return report, why
end

-- Public API (stable)
-- Zahodi cache (testy, zmena jazyka)
function Provider:reset()
  self.cache, self.langs, self.pending = nil, {}, {}
end

-- Internal: engine log
local function engineLog(msg, level)
  if level == "error" then sb.logError(((msg):gsub("%%", "%%%%"))) elseif level == "warn" then sb.logWarn(((msg):gsub("%%", "%%%%"))) else sb.logInfo(((msg):gsub("%%", "%%%%"))) end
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
    -- obchodny report: chybny config vypne iba zapocitanie obchodov (hlasne), ceny idu dalej
    local tok, trade_cfg = pcall(sb2_trade_report.loadConfig)
    if not tok then
      engineLog("[SB2_TRADE] error: trade config invalid, player trades are not counted: " .. tostring(trade_cfg), "error")
      trade_cfg = nil
    end
    local tracked_set = nil
    return sb2_merchant_glue.new({
      auto = auto,
      trade_cfg = trade_cfg,
      tracked = function(name)
        if tracked_set == nil then tracked_set = sb2_config.load(sb2_merchant_glue.TAGS_CONFIG_PATH).item_overrides or {} end
        return tracked_set[name] ~= nil
      end,
      entity_id = function() return entity.id() end,
      next_seq = function()
        -- monotonne per entita: pocitadlo v storage entity (prezije reload), prvy start z os.time()
        local s = type(storage) == "table" and storage.sb2_trade_seq or nil
        if type(s) ~= "number" then s = os.time() end
        s = s + 1
        if type(storage) == "table" then storage.sb2_trade_seq = s end
        return s
      end,
      world_time = function() return type(world.time) == "function" and world.time() or 0 end,
      send_agent = function(name, args)
        if type(world.sendEntityMessage) ~= "function" then return nil end
        return world.sendEntityMessage(hcfg.agent_unique_id, name, args)
      end,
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

-- Internal: zavola cudzi handler s jeho konvenciou argumentov (message.setHandler: string = passName,
-- config { name, passName, localOnly }); engine handler dostane (meno, isLocal, args...) pri passName.
local function _callForeign(h, msg_name, is_local, ...)
  if h.local_only then
    if not is_local then return nil end
    if h.pass_name then return h.fn(msg_name, ...) end
    return h.fn(...)
  end
  if h.pass_name then return h.fn(msg_name, is_local, ...) end
  return h.fn(is_local, ...)
end

-- Public API (stable)
-- Zaregistruje handlery `onBuy` / `onSell` v kontexte entity obchodnika (raz na kontext). `msg` = tabulka
-- `message` (engine), `on_trade(kind, summary)` = spracovanie (nikdy nesmie zhodit cudzi handler).
-- message.setHandler nahradza handler s rovnakym menom a engine nema getter, preto sa setHandler obali:
-- ak ine skripty entity neskor zaregistruju onBuy/onSell, ich handler sa zretazi (zavola sa PRED nasim
-- a jeho navratova hodnota sa vrati). Handler zaregistrovany PRED nami sa zistit neda (vanilla ani FU
-- onBuy/onSell nespracuvaju, overene grepom 2026-12-20). Vrati true | false + dovod.
function sb2_merchant_glue.installTradeHandlers(msg, on_trade, log)
  if type(msg) ~= "table" or type(msg.setHandler) ~= "function" then return false, "message.setHandler not available" end
  if msg.sb2_trade_installed then return true end
  local original = msg.setHandler
  local foreign = {}
  for name, kind in pairs(sb2_merchant_glue.TRADE_MESSAGES) do
    original(name, function(msg_name, is_local, ...)
      local result = nil
      local h = foreign[name]
      if h ~= nil then
        local fok, fres = pcall(_callForeign, h, msg_name, is_local, ...)
        if fok then result = fres elseif log then log("[SB2_TRADE] error: chained " .. name .. " handler failed: " .. tostring(fres), "error") end
      end
      local summary = ...
      local ok, err = pcall(on_trade, kind, summary)
      if not ok and log then log("[SB2_TRADE] error: " .. name .. " handler failed, trade not counted: " .. tostring(err), "error") end
      return result
    end)
  end
  msg.setHandler = function(spec, fn)
    local name, pass_name, local_only = spec, true, false
    if type(spec) == "table" then
      name, pass_name, local_only = spec.name, spec.passName == true, spec.localOnly == true
    end
    if sb2_merchant_glue.TRADE_MESSAGES[name] ~= nil then
      foreign[name] = (fn ~= nil) and { fn = fn, pass_name = pass_name, local_only = local_only } or nil
      return
    end
    return original(spec, fn)
  end
  msg.sb2_trade_installed = true
  return true
end

-- Public API (stable)
-- Engine glue: handlery onBuy/onSell nad engineProvider (vola sb2_merchant_npc / sb2_merchant_object pri nacitani).
function sb2_merchant_glue.engineInstallTrade()
  local ok, why = sb2_merchant_glue.installTradeHandlers(message, function(kind, summary)
    local provider = sb2_merchant_glue.engineProvider()
    if provider ~= nil then provider:onTrade(kind, summary) end
  end, engineLog)
  if not ok then engineLog("[SB2_TRADE] warning: trade handlers not installed: " .. tostring(why), "warn") end
  if type(message) == "table" and type(message.setHandler) == "function" then
    message.setHandler(sb2_merchant_glue.STATION_MESSAGE, function()
      local provider = sb2_merchant_glue.engineProvider()
      if provider == nil then return { ok = false } end
      return provider:stationReply()
    end)
  end
  return ok
end

_G["sb2_merchant_glue"] = sb2_merchant_glue
return sb2_merchant_glue
