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
local sb2_commodity_groups = sb2_load("sb2_commodity_groups")
local sb2_presence = sb2_load("sb2_presence")
local sb2_config = sb2_load("sb2_config")
local sb2_station = sb2_load("sb2_station")
local sb2_storage = sb2_load("sb2_storage")
local sb2_market_state = sb2_load("sb2_market_state")
local sb2_host_protocol = sb2_load("sb2_host_protocol")
local sb2_i18n = sb2_load("sb2_i18n")
local sb2_merchant_hook = sb2_load("sb2_merchant_hook")
local sb2_market_view = sb2_load("sb2_market_view")
local sb2_auto_station = sb2_load("sb2_auto_station")
local sb2_trade_report = sb2_load("sb2_trade_report")
local sb2_rep_config = sb2_load("sb2_rep_config")
local sb2_contraband = sb2_load("sb2_contraband")
local sb2_customs_world = sb2_load("sb2_customs_world")

local sb2_merchant_glue = {}

sb2_merchant_glue.LANGUAGE_MESSAGE = "sb2.merchant.language"
-- pane zmluv (klient) -> obchodnik: id stanice tohto sveta
sb2_merchant_glue.STATION_MESSAGE = "sb2.merchant.station"
sb2_merchant_glue.WORLD_ID_PROPERTY = "sb2_world_id"  -- rovnaky kluc ako objects/sb2_market (read-only tu)
sb2_merchant_glue.TAGS_CONFIG_PATH = "/configs/sb2_economy_tags.config"  -- sledovane predmety = item_overrides

-- Internal: display name of an input item for chain reasons; the id when the game cannot tell
local function _itemName(id)
  if type(root) ~= "table" or type(root.itemConfig) ~= "function" then return id end
  local ok, cfg = pcall(root.itemConfig, id)
  local name = ok and type(cfg) == "table" and type(cfg.config) == "table" and cfg.config.shortdescription or nil
  return sb2_market_view.cleanName(name, id)
end
-- engine spravy MerchantPane (source/frontend/StarMerchantInterface.cpp) -> druh obchodu z pohladu hraca
sb2_merchant_glue.TRADE_MESSAGES = { onBuy = "buy", onSell = "sell" }

local Provider = {}
Provider.__index = Provider

-- Public API (stable)
-- env = { cfg (merchant config), hcfg (sb2_host config), ecfg (economy config, nepouzite zatial),
--         now() -> sekundy, get_property(key), world_id() -> string|nil, unit_price(name) -> number|nil,
--         log(msg, level), request_language(source_id) -> promise|nil, i18n = sb2_i18n (volitelne),
--         presence(state) (volitelne: frakcne NPC, sb2_presence),
--         auto = sb2_auto_station requester (volitelne; bez neho sa stanica nezaklada automaticky),
--         obchod (volitelne, bez nich onTrade nic nerobi): trade_cfg (sb2_trade_report config), tracked(name) -> bool,
--         entity_id() -> number, next_seq() -> int (monotonne per entita), world_time() -> number,
--         send_agent(message, args) -> promise|nil
--         reputacia (volitelne, bez nich ziadny efekt): rep_cfg (sb2_reputation config), player_uuid(source_id) -> uuid|nil,
--         item_info(name) -> { category, tags } | nil, buy_factor (default buyFactor enginu) }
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
      suffix_labels = i18n.section("faction"), translate = i18n.t, item_name = _itemName, groups = self.env.groups })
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

-- Internal: strategicky predmet podla configu (kategoria z economy tags alebo item tag)
local function _isStrategic(self, name)
  local rc = self.env.rep_cfg
  if type(self.env.item_info) ~= "function" then return false end
  local info = self.env.item_info(name)
  if info == nil then return false end
  for i = 1, #rc.strategic.categories do
    if info.category == rc.strategic.categories[i] then return true end
  end
  for _, tag in ipairs(info.tags or {}) do
    for i = 1, #rc.strategic.item_tags do
      if tag == rc.strategic.item_tags[i] then return true end
    end
  end
  return false
end

-- Internal: tag predmetu pre rep_lines TradeReportu (iba zoznam z configu)
local function _repTag(self, name)
  -- pasovanie: predaj statickeho kontrabandu stanice sa hlasi ako "contraband" (docs/smuggling.md 8.2)
  if self.env.is_contraband ~= nil then
    local state = self.cache and self.cache.state
    local owner = state and state.rep_tiers and state.rep_tiers.owner or nil
    if owner ~= nil and self.env.is_contraband(owner, name) then return "contraband" end
  end
  local rc = self.env.rep_cfg
  local info = type(rc) == "table" and type(self.env.item_info) == "function" and self.env.item_info(name) or nil
  for _, tag in ipairs(info and info.tags or {}) do
    for i = 1, #rc.strategic.item_tags do
      if tag == rc.strategic.item_tags[i] then return tag end
    end
  end
  return nil
end

-- Internal: urovne hraca u vlastnika stanice (market_state.rep_tiers z dorucenia) -> efekty.
-- Predpoklad P1 (docs/faction-reputation.md 6.1): world.entityUniqueId(source_id) = uuid hraca; bez neho ziadny efekt.
local function _standing(self, source_id)
  local env = self.env
  local state = self.cache and self.cache.state
  local tiers = state and state.rep_tiers or nil
  if type(env.rep_cfg) ~= "table" or env.rep_cfg.enabled ~= true or type(tiers) ~= "table" or tiers.owner == nil
      or type(env.player_uuid) ~= "function" then
    return nil
  end
  local ok, uuid = false, nil
  if source_id ~= nil then ok, uuid = pcall(env.player_uuid, source_id) end
  if not ok or type(uuid) ~= "string" or uuid == "" then
    _logOnce(self, "rep_uuid", "cannot get the player uuid on this server (" .. tostring(uuid)
      .. "), merchants ignore reputation", "warn")
    return nil
  end
  local tier = tiers.by_uuid and tiers.by_uuid[uuid] or sb2_rep_config.tierFor(env.rep_cfg, env.rep_cfg.scale.start)
  local e = sb2_rep_config.effects(env.rep_cfg, tier)
  e.tier, e.owner = tier, tiers.owner
  return e
end

-- Internal: nazov frakcie v jazyku `i18n` (kluc faction.<id>, inak id)
local function _factionName(i18n, id)
  local key = "faction." .. id
  local text = i18n.t(key)
  if text == key then return id end
  return text
end

-- Internal: efekt reputacie na zdekorovany config -> config, popup|nil (obchod sa neotvori)
local function _reputation(self, trading, lang, source_id, snap)
  local e = _standing(self, source_id)
  if e == nil or (e.price == 0 and not e.refuse_all and not e.refuse_strategic) then return trading, nil end
  local i18n = self.i18n
  i18n.load(lang or i18n.resolveLanguage(nil))
  local faction, tier = _factionName(i18n, e.owner), i18n.t("rep.tier." .. e.tier)
  if e.refuse_all then return trading, { message = i18n.t("rep.refused.all", faction, tier) } end
  local reason = nil
  if e.price ~= 0 then
    local pct = sb2_util.round(e.price * 100)
    local key = e.price > 0 and "reason.reputation_tariff" or "reason.reputation"
    local color = e.price > 0 and self.env.cfg.color_price_up or self.env.cfg.color_price_down
    reason = color .. i18n.t(key, pct, tier, faction) .. self.env.cfg.color_reset
  end
  local out, stats = sb2_merchant_hook.applyReputation(trading, { price = e.price, reason = reason,
    hide_strategic = e.refuse_strategic, is_strategic = function(n) return _isStrategic(self, n) end,
    unit_price = self.env.unit_price, tracked = self.env.tracked, buy_factor = self.env.buy_factor,
    sell_factor = self.env.cfg.default_sell_factor, max_sell_ratio = self.env.rep_cfg.effects.max_sell_ratio,
    warn = function(n) _logOnce(self, "rep_sell:" .. n, "reputation sell price of " .. n .. " cut to the buy limit", "warn") end })
  if stats.empty then return trading, { message = i18n.t("rep.refused.strategic", faction, tier) } end
  return out, nil
end

-- Internal: osobne riadky mocnosti hracov (docs/player-power.md 6.5): -5 % clenom firmy na jej stanici, clo frakcie
-- proti clenom firmy na jej staniciach. Cita market_state.power_rows z dorucenia; bez uuid ziadny efekt.
local function _powerRows(self, trading, lang, source_id)
  local env = self.env
  local state = self.cache and self.cache.state
  local rows = state and state.power_rows or nil
  if type(rows) ~= "table" or type(env.player_uuid) ~= "function" or source_id == nil then return trading end
  local ok, uuid = pcall(env.player_uuid, source_id)
  if not ok or type(uuid) ~= "string" or uuid == "" then return trading end
  local i18n = self.i18n
  local out = trading
  for _, kind in ipairs({ "home", "tariff" }) do
    local r = rows[kind]
    local member = false
    for _, u in ipairs(r and r.uuids or {}) do
      if u == uuid then member = true end
    end
    if member and type(r.pct) == "number" and r.pct ~= 0 then
      i18n.load(lang or i18n.resolveLanguage(nil))
      local price = kind == "home" and -math.abs(r.pct) or math.abs(r.pct)
      local pct = sb2_util.round(price * 100)
      local text = kind == "home" and i18n.t("reason.power_home", pct)
        or i18n.t("reason.power_faction_tariff", pct, _factionName(i18n, tostring(r.faction)))
      local color = price > 0 and env.cfg.color_price_up or env.cfg.color_price_down
      out = sb2_merchant_hook.applyReputation(out, { price = price, reason = color .. text .. env.cfg.color_reset,
        unit_price = env.unit_price, tracked = env.tracked, buy_factor = env.buy_factor,
        sell_factor = env.cfg.default_sell_factor,
        max_sell_ratio = type(env.rep_cfg) == "table" and env.rep_cfg.effects.max_sell_ratio or 0.9 })
    end
  end
  return out
end

-- Internal: zakaz obchodu po odmietnutej / opustenej colnej kontrole (world property, docs/smuggling.md 4.6)
local function _customsBan(self, lang, source_id)
  local env = self.env
  local state = self.cache and self.cache.state
  if state == nil or type(env.player_uuid) ~= "function" or source_id == nil then return nil end
  local bans = env.get_property(sb2_customs_world.BAN_PROPERTY)
  if type(bans) ~= "table" then return nil end
  local ok, uuid = pcall(env.player_uuid, source_id)
  local ban = ok and sb2_customs_world.banFor(bans, uuid, state.day_index) or nil
  if ban == nil then return nil end
  self.i18n.load(lang or self.i18n.resolveLanguage(nil))
  return { message = self.i18n.t("smug.banned", _factionName(self.i18n, ban.faction), ban.until_day) }
end

-- Public API (stable)
-- Zdekoruje config obchodnika. Nikdy nehodi chybu; pri problemoch vrati ten isty `trading`.
-- kind = "npc" | "object", name = npcType / objectName (pre log), source_id = entity id hraca.
-- Druha navratova hodnota: nil alebo { message } = reputacia obchod odmieta (volajuci ukaze popup).
function Provider:decorate(trading, kind, name, source_id)
  if not self.env.cfg.enabled or type(trading) ~= "table" then return trading end
  local refusal = nil
  local ok, result, stats = pcall(function()
    if #self.trade_pending > 0 then self:pumpTrades() end
    local lang = _language(self, source_id)
    local snap = _snapshot(self, lang)
    if snap == nil then
      _requestStation(self, kind, name, source_id)
      return trading, nil
    end
    local bok, banned = pcall(_customsBan, self, lang, source_id)
    if not bok then
      _logOnce(self, "ban_error", "customs ban check failed, merchant opens: " .. tostring(banned), "error")
    elseif banned ~= nil then
      refusal = banned
      return trading, nil
    end
    local state = self.cache and self.cache.state
    if self.env.presence ~= nil then
      local pok, perr = pcall(self.env.presence, state)
      if not pok then _logOnce(self, "presence_error", "faction presence failed: " .. tostring(perr), "error") end
    end
    local hidden = state and sb2_market_state.hiddenItems(state, state.day_index) or nil
    local out, st = sb2_merchant_hook.decorate(trading, snap, { cfg = self.env.cfg, unit_price = self.env.unit_price,
      hidden = hidden, sell_max_error = self.env.groups and self.env.groups.cfg.sell_max_error or nil })
    local open = state and sb2_market_state.openContracts(state, state.day_index) or 0
    local rok, priced, popup = pcall(_reputation, self, out, lang, source_id, snap)
    if not rok then
      _logOnce(self, "rep_error", "reputation effect failed, merchant keeps the economy prices: " .. tostring(priced), "error")
    else
      out, refusal = priced, popup
    end
    if refusal == nil then
      local pok, powered = pcall(_powerRows, self, out, lang, source_id)
      if not pok then
        _logOnce(self, "power_error", "player power price rows failed, merchant keeps the prices: " .. tostring(powered), "error")
      else
        out = powered
      end
    end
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
  return result, refusal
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
      tracked = env.tracked, unit_price = env.unit_price, group = env.group, max_lines = tcfg.max_lines,
      rep_tag = function(name) return _repTag(self, name) end,
      max_rep_lines = env.rep_cfg and env.rep_cfg.strategic.max_rep_lines or 0 })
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
    -- reputacia: chybny config vypne iba jej efekty (hlasne)
    local rok, rep_cfg = pcall(sb2_rep_config.load)
    if not rok then
      engineLog("[SB2_REP] error: reputation config invalid, merchants ignore reputation: " .. tostring(rep_cfg), "error")
      rep_cfg = nil
    end
    -- pasovanie: chybny config iba vypne hlasenie legalneho predaja kontrabandu
    local is_contraband = nil
    local cok, ccfg = pcall(sb2_contraband.load)
    if cok then
      local rules_by_owner = {}
      is_contraband = function(owner, name)
        local rules = rules_by_owner[owner]
        if rules == nil then
          rules = sb2_contraband.listFor(ccfg, owner, {})
          rules_by_owner[owner] = rules
        end
        return sb2_contraband.match(rules, { k = "item", name = name }) ~= nil
      end
    else
      engineLog("[SB2_SMUGGLING] error: contraband config invalid, merchants do not report contraband: " .. tostring(ccfg), "error")
    end
    -- skupiny komodit: chybny config vypne iba ich (hlasne), sledovane predmety idu dalej
    local gok, groups = pcall(sb2_commodity_groups.data)
    if not gok then
      engineLog("[SB2_MERCHANT] error: commodity groups invalid, only tracked items are priced: " .. tostring(groups), "error")
      groups = nil
    end
    local mok, mcfg = pcall(root.assetJson, "/merchant.config")
    local info_cache, tag_rows = {}, nil
    local tracked_set = nil
    return sb2_merchant_glue.new({
      rep_cfg = rep_cfg,
      is_contraband = is_contraband,
      buy_factor = mok and type(mcfg) == "table" and mcfg.defaultBuyFactor or 1,
      player_uuid = function(source_id) return world.entityUniqueId(source_id) end,
      item_info = function(name)
        local cached = info_cache[name]
        if cached == nil then
          if tag_rows == nil then tag_rows = sb2_config.load(sb2_merchant_glue.TAGS_CONFIG_PATH).item_overrides or {} end
          local ok3, cfg = pcall(root.itemConfig, name)
          local tags = ok3 and type(cfg) == "table" and type(cfg.config) == "table" and cfg.config.itemTags or nil
          cached = { category = tag_rows[name] and tag_rows[name].category or nil, tags = type(tags) == "table" and tags or {} }
          info_cache[name] = cached
        end
        return cached
      end,
      auto = auto,
      trade_cfg = trade_cfg,
      groups = groups,
      group = groups and function(name)
        local m = sb2_commodity_groups.member(groups, name)
        if m == nil then return nil end
        return { id = sb2_commodity_groups.entryId(m.group), ref_price = groups.cfg.groups[m.group].ref_price, price = m.price }
      end or nil,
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
      -- obsah C1 (docs/content-v05.md 5.2): frakcne NPC pri obchodnikovi; chyba nikdy neovplyvni obchod
      presence = function(state) sb2_presence.onMerchant(state) end,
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
