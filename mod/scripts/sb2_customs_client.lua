-- mod/scripts/sb2_customs_client.lua
-- Klientska strana colnej kontroly (docs/smuggling.md 4.4-4.7), bezi v player hostovi (standby): sken pri
-- prichode na stanicu, okno kontroly (pane sb2_customs cez spravy), vykonanie vysledku (konfiskacia, pixely),
-- utek pri odchode zo sveta, radio pri vstupe do systemu. Vsetko engine cez env.
-- Player skript sa pri kazdom warpe zalozi nanovo, preto otvorena kontrola zije v property `sb2_customs_open`
-- (svet, riadky); na inom svete z nej vznikne utek.
-- Inventar aj property `sb2_customs_player` su v tom istom player subore, preto vykonanie vysledku a jeho
-- zaznam sa ulozia spolu (alebo vobec); opakuje sa iba odoslanie potvrdenia hostovi. F42 (player.saveToDisk, ak je):
-- po vykonani sa subor hraca zapise a potvrdenie odide az po SAVE_SETTLE_SECONDS (docs/trading-company.md 4.6).
-- Bez odpovede hosta nikdy ziadna konfiskacia.
-- Used by: sb2_economy_host, testy
-- Performance: step() = porovnania casu; sken raz za prichod / vstup do systemu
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
local sb2_host_protocol = sb2_load("sb2_host_protocol")
local sb2_contraband = sb2_load("sb2_contraband")
local sb2_customs_scan = sb2_load("sb2_customs_scan")
local sb2_customs_view = sb2_load("sb2_customs_view")
local sb2_customs_world = sb2_load("sb2_customs_world")

local sb2_content_items = sb2_load("sb2_content_items")

local sb2_customs_client = {}
local Client = {}
Client.__index = Client

sb2_customs_client.PROPERTY = "sb2_customs_player"
sb2_customs_client.OPEN_PROPERTY = "sb2_customs_open"
sb2_customs_client.RADIO_PROPERTY = "sb2_customs_radio"  -- false = vypnute radio pri vstupe do systemu
sb2_customs_client.SYSTEM_PROPERTY = "sb2_customs_system"  -- posledny system, pre ktory zaznelo radio
local RETRY_SECONDS = 5
sb2_customs_client.SAVE_SETTLE_SECONDS = 2.5  -- throttle enginu pre saveToDisk je max 2 s
local UMSG = sb2_host_protocol.UMSG

-- Public API (stable)
-- env = { player = { getProperty, setProperty, hasCountOfItem, itemsWithTag, currency, consumeItem, consumeCurrency,
--         inventoryItems? }, scfg, ccfg, tags_cfg, item_config(name), item_name(name), send(msg, args) -> promise,
--         agent(msg, args), open_pane(), radio(text), uuid(), name(), entity_id(), new_id(), current_system() -> {x,y,z}|nil,
--         on_ship() -> bool, T(key, ...), log(msg, level) }
function sb2_customs_client.new(env)
  sb2_util.require(type(env) == "table" and type(env.player) == "table" and type(env.send) == "function"
    and type(env.T) == "function" and type(env.log) == "function", "customs client: env needs player, send, T, log")
  sb2_contraband.validate(env.ccfg)
  sb2_contraband.validateSmuggling(env.scfg)
  local scanner = sb2_customs_scan.new({ player = env.player, item_config = env.item_config,
    candidates = sb2_contraband.candidates(env.ccfg, env.tags_cfg), currency_prices = env.ccfg.currency_prices,
    max_rows = env.scfg.limits.max_manifest_rows })
  return setmetatable({ env = env, scanner = scanner, now = 0, waiting = {}, world_key = nil, arrived = nil,
    inspection = nil, last_ping = 0, done_due = 0, done_inflight = false, open_due = 0, warned = {} }, Client)
end

local function _log(self, msg, level) self.env.log("[SB2_SMUGGLING] " .. msg, level or "info") end

-- Internal: odoslanie s callbackom; callback(reply|nil) - nil = chyba / timeout
local function _send(self, msg, args, callback)
  args.v, args.uuid = 1, self.env.uuid()
  local promise = self.env.send(msg, args)
  if promise == nil then
    callback(nil)
    return
  end
  self.waiting[#self.waiting + 1] = { promise = promise, cb = callback, t0 = self.now, msg = msg }
end

local function _pollWaiting(self)
  local i = 1
  while i <= #self.waiting do
    local w = self.waiting[i]
    local finished = w.promise:finished()
    if finished or self.now - w.t0 > self.env.scfg.customs.reply_timeout_seconds then
      table.remove(self.waiting, i)
      local reply = nil
      if finished and w.promise:succeeded() then reply = w.promise:result()
      else _log(self, w.msg .. " got no answer, nothing is inspected or confiscated", "info") end
      w.cb(type(reply) == "table" and reply or nil)
    else
      i = i + 1
    end
  end
end

local function _faction(self, id) return sb2_customs_view.factionName(self.env.T, id) end

local function _open_record(self)
  local r = self.env.player.getProperty(sb2_customs_client.OPEN_PROPERTY)
  if type(r) == "table" and type(r.arrival_id) == "string" and type(r.rows) == "table" then return r end
  return nil
end

local function _clearOpen(self)
  self.env.player.setProperty(sb2_customs_client.OPEN_PROPERTY, nil)
end

local function _sendBan(self, faction, until_day)
  if until_day == nil or faction == nil then return end
  self.env.agent(sb2_customs_world.MSG.ban, { v = 1, uuid = self.env.uuid(), faction = faction, until_day = until_day })
end

-- Internal: ulozeny zaznam o vykonanom vysledku (nil = nic)
local function _record(self)
  local r = self.env.player.getProperty(sb2_customs_client.PROPERTY)
  if r == nil then return nil end
  if type(r) ~= "table" or r.schema_version ~= 1 or type(r.arrival_id) ~= "string" then
    if not self.warned.record then
      self.warned.record = true
      _log(self, "property '" .. sb2_customs_client.PROPERTY .. "' is not readable, it is ignored", "error")
    end
    return nil
  end
  return r
end

-- Public API (stable)
-- Vykona vysledok hosta: skonfiskuje, co este ma (zvysok = pixely podla hodnoty z manifestu), zaplati, kolko
-- ma, nezaplatene ide hostovi ako dlh. Vrati { taken = riadky, missing_px, paid_px, unpaid_px }.
function sb2_customs_client.execute(player, outcome, rows)
  local rep = { missing_px = 0, taken = {} }
  if outcome.confiscate then
    for i = 1, #rows do
      local row = rows[i]
      local have
      if row.k == "cur" then have = player.currency(row.name)
      else have = player.hasCountOfItem({ name = row.name }, false) end
      local take = math.max(0, math.min(have or 0, row.count))
      if take > 0 then
        local ok
        if row.k == "cur" then ok = player.consumeCurrency(row.name, take)
        else ok = player.consumeItem({ name = row.name, count = take }, false, false) end
        if not ok then take = 0 end
      end
      if take > 0 then rep.taken[#rep.taken + 1] = { name = row.name, count = take } end
      rep.missing_px = rep.missing_px + (row.count - take) * row.unit
    end
  end
  local due = (outcome.pay_px or 0) + (outcome.fine_px or 0) + rep.missing_px
  local paid = math.max(0, math.min(player.currency("money") or 0, due))
  if paid > 0 and not player.consumeCurrency("money", paid) then paid = 0 end
  rep.paid_px, rep.unpaid_px = paid, due - paid
  return rep
end

local function _resultText(self, outcome, rep)
  local T = self.env.T
  local key = outcome.choice
  if key == "bribe" then key = outcome.success and "bribeOk" or "bribeFail" end
  local text = T("smug.result." .. key, rep.paid_px)
  if rep.missing_px > 0 then text = text .. " " .. T("smug.result.missing", rep.missing_px) end
  if rep.unpaid_px > 0 then text = text .. " " .. T("smug.result.debt", rep.unpaid_px) end
  return text
end

-- Internal: F42 vynutene ulozenie suboru hraca. true = engine zapis naplanoval (do ~2 s).
local function _flushPlayer(self)
  if type(self.env.player.saveToDisk) ~= "function" then return false end
  local ok, res = pcall(self.env.player.saveToDisk)
  if not ok then
    _log(self, "forced player save failed: " .. tostring(res), "warn")
    return false
  end
  return res == true
end

-- Internal: vysledok rozhodnutia (raz za arrival_id), potom nasledky vo svete
local function _apply(self, outcome)
  local ins = self.inspection
  local rec = _record(self)
  local settle = 0
  if rec == nil or rec.arrival_id ~= ins.arrival_id then
    local rep = sb2_customs_client.execute(self.env.player, outcome, ins.rows)
    rec = { schema_version = 1, arrival_id = ins.arrival_id, unpaid_px = rep.unpaid_px, sent = false,
      text = _resultText(self, outcome, rep) }
    self.env.player.setProperty(sb2_customs_client.PROPERTY, rec)
    if _flushPlayer(self) then settle = sb2_customs_client.SAVE_SETTLE_SECONDS end
    _sendBan(self, ins.faction, outcome.ban_until)
    if outcome.officers ~= nil and outcome.officers > 0 then
      self.env.agent(sb2_customs_world.MSG.officers, { v = 1, arrival_id = ins.arrival_id, player_id = self.env.entity_id(),
        uuid = self.env.uuid(), faction = ins.faction, count = outcome.officers,
        timeout = self.env.scfg.customs.officers.timeout_seconds })
    end
  end
  _clearOpen(self)
  ins.result = rec.text
  self.done_due = self.now + settle  -- potvrdenie hostovi az po zapise suboru hraca
end

local function _open(self)
  self.last_ping = self.now
  self.env.open_pane()
end

-- Internal: doklady obsahu v inventari (docs/content-v05.md 5.9); bez nich prazdne zoznamy
local function _documents(self)
  local function list(name)
    local ok, items = pcall(self.env.player.itemsWithTag, name)
    return ok and sb2_content_items.documents(items) or {}
  end
  return { licenses = list(sb2_content_items.LICENSE), permits = list(sb2_content_items.PERMIT) }
end

-- Internal: priepustka plati raz: po prejdenej kontrole sa spotrebuje
-- Internal: spotrebuje platny tranzitny priepis frakcie (ten, ktory vyprsi najskor). day = den servera z odpovede
-- (host priepis overil tym istym sb2_content_items.valid); prepadnute ani cudzie sa nespotrebuju.
local function _consumePermit(self, faction, day)
  if type(day) ~= "number" then
    _log(self, "transit permit not consumed: the host reply has no day", "warn")
    return
  end
  local ok, err = pcall(function()
    local uuid, best, best_doc = self.env.uuid(), nil, nil
    for _, d in ipairs(self.env.player.itemsWithTag(sb2_content_items.PERMIT) or {}) do
      local doc = sb2_content_items.documents({ d })[1]
      if sb2_content_items.valid(doc, faction, uuid, day) and (best_doc == nil or doc.expires_day < best_doc.expires_day) then
        best, best_doc = d, doc
      end
    end
    if best == nil then
      _log(self, "transit permit of " .. tostring(faction) .. " not found in the inventory (day " .. day .. ")", "warn")
      return
    end
    self.env.player.consumeItem({ name = best.name, count = 1, parameters = best.parameters }, true, true)
  end)
  if not ok then _log(self, "cannot consume the transit permit: " .. tostring(err), "warn") end
end

-- Public API (stable): host hraca potvrdil stanicu na svete `world_key` (agent relay). Raz za pobyt.
function Client:arrive(station_id, world_key)
  if world_key == self.arrived then return end
  self.arrived, self.world_key = world_key, world_key
  local open = _open_record(self)
  _send(self, UMSG.customsArrival, { name = self.env.name(), arrival_id = self.env.new_id(), station_id = station_id,
    manifest = self.scanner:scan(), documents = _documents(self), seen = open and open.arrival_id or nil }, function(r)
    if r == nil or r.ok ~= true or self.world_key ~= world_key then return end
    local T = self.env.T
    if r.fled ~= nil then
      self.env.radio(T("smug.radio.fled", _faction(self, r.fled.faction), r.fled.station))
    end
    _sendBan(self, r.faction or (r.inspection and r.inspection.faction), r.ban_until)
    if r.result == "permit" then
      _consumePermit(self, r.permit, r.day)
      self.env.radio(T("smug.radio.permit", _faction(self, r.permit)))
    elseif r.result == "clean" then
      self.env.radio(T("smug.radio.clean", _faction(self, r.faction)))
    elseif r.result == "found" or r.result == "decided" then
      self.inspection = r.inspection
      self.inspection.world_key = world_key
      self.note = nil
      self.env.player.setProperty(sb2_customs_client.OPEN_PROPERTY, { arrival_id = r.inspection.arrival_id,
        world_key = world_key, station = r.inspection.station, faction = r.inspection.faction, rows = r.inspection.rows })
      if r.result == "decided" then _apply(self, r.outcome) end
      _open(self)
    end
  end)
end

-- Public API (stable): volba z okna (pay|bribe|resist)
function Client:choose(choice)
  local ins = self.inspection
  if ins == nil or ins.result ~= nil or ins.resolving then return false end
  if choice ~= "pay" and choice ~= "bribe" and choice ~= "resist" then return false end
  local money = self.env.player.currency("money") or 0
  if choice == "bribe" and (ins.bribe_px == nil or money < ins.bribe_px) then
    self.note = self.env.T("smug.window.noMoney", money)
    return false
  end
  ins.resolving, self.note = true, nil
  _send(self, UMSG.customsResolve, { arrival_id = ins.arrival_id, choice = choice, money = money }, function(r)
    ins.resolving = nil
    if self.inspection ~= ins then return end
    if r == nil or r.ok ~= true then
      self.note = self.env.T("smug.window.error")
      return
    end
    _apply(self, r.outcome)
  end)
  return true
end

-- Public API (stable): stav pre pane (kazde volanie je aj heartbeat okna)
function Client:paneState()
  self.last_ping = self.now
  local ins = self.inspection
  if ins == nil then return { closed = true } end
  local view = sb2_customs_view.window(self.env.T, ins, self.env.player.currency("money") or 0, self.env.item_name,
    ins.result, self.note)
  if ins.result ~= nil then ins.seen = true end
  return view
end

-- Public API (stable): colnik zabity tymto hracom (sprava od NPC)
function Client:officerKilled(args)
  if type(args) ~= "table" then return end
  _send(self, UMSG.customsOfficerKill, { name = self.env.name(), faction = args.faction, officer_id = args.officer_id },
    function() end)
end

-- Internal: potvrdenie vykonaneho vysledku hostovi (opakuje sa)
local function _doneStep(self)
  if self.done_inflight or self.now < self.done_due then return end
  self.done_due = self.now + RETRY_SECONDS
  local rec = _record(self)
  if rec == nil or rec.sent then return end
  self.done_inflight = true
  _send(self, UMSG.customsDone, { arrival_id = rec.arrival_id, unpaid_px = rec.unpaid_px }, function(r)
    self.done_inflight = false
    if r ~= nil and r.ok == true then
      rec.sent = true
      self.env.player.setProperty(sb2_customs_client.PROPERTY, rec)
    end
  end)
end

-- Internal: otvorena kontrola z ineho sveta = utek (4.5). Ak host medzitym uz rozhodol (odchod hned po volbe),
-- vrati vysledok a ten sa vykona.
local function _openStep(self, world_key)
  if self.inspection ~= nil or self.flee_inflight or self.now < self.open_due or world_key == "unknown" then return end
  self.open_due = self.now + RETRY_SECONDS
  local rec = _open_record(self)
  if rec == nil or rec.world_key == world_key then return end
  self.flee_inflight = true
  _send(self, UMSG.customsResolve, { arrival_id = rec.arrival_id, choice = "flee" }, function(r)
    self.flee_inflight = false
    if r == nil or r.ok == nil then return end
    if r.ok ~= true then
      if r.reason == "no_inspection" then _clearOpen(self) end
      return
    end
    if r.outcome.choice == "flee" then
      _clearOpen(self)
      self.env.radio(self.env.T("smug.radio.fled", _faction(self, rec.faction), rec.station))
    else
      self.inspection = { arrival_id = rec.arrival_id, rows = rec.rows, faction = rec.faction, station = rec.station }
      _apply(self, r.outcome)
      self.env.radio(self.inspection.result)
      self.inspection = nil
    end
  end)
end

-- Internal: radio pri vstupe do systemu s kontrabandom (11.2), raz za system
local function _systemStep(self)
  if not self.env.on_ship() or self.env.player.getProperty(sb2_customs_client.RADIO_PROPERTY) == false then return end
  local sys = self.env.current_system()
  if sys == nil then return end
  local key = sys[1] .. ":" .. sys[2] .. ":" .. sys[3]
  if self.env.player.getProperty(sb2_customs_client.SYSTEM_PROPERTY) == key then return end
  self.env.player.setProperty(sb2_customs_client.SYSTEM_PROPERTY, key)
  local carried = self.scanner:scan()
  if #carried == 0 then return end
  _send(self, UMSG.customsRisk, { system = sys, documents = _documents(self) }, function(r)
    if r == nil or r.ok ~= true then return end
    for i = 1, #r.stations do
      local st, n = r.stations[i], 0
      for j = 1, #carried do
        if sb2_contraband.match(st.rules, carried[j]) ~= nil then n = n + 1 end
      end
      if n > 0 then
        self.env.radio(self.env.T("smug.radio.system", st.station, _faction(self, st.faction),
          math.floor(st.p * 100 + 0.5), n))
        return
      end
    end
  end)
end

-- Public API (stable): volaj z update(dt); world_key = identita aktualneho sveta
function Client:step(dt, world_key)
  self.now = self.now + dt
  self.world_key = world_key
  _pollWaiting(self)
  local ins = self.inspection
  if ins ~= nil and self.now - self.last_ping > self.env.scfg.customs.pane_reopen_seconds then
    if ins.result ~= nil and ins.seen then self.inspection = nil  -- vysledok videny, okno zatvorene
    else _open(self) end
  end
  _openStep(self, world_key)
  _doneStep(self)
  if self.now >= (self.system_due or 0) then
    self.system_due = self.now + RETRY_SECONDS
    _systemStep(self)
  end
end

-- Public API (stable): env nad enginom (player kontext); open_pane cita config okna z assetov
function sb2_customs_client.engineEnv(ccfg, scfg, tags_cfg, T, log)
  local api = { getProperty = function(k) local v = player.getProperty(k); return v end,
    setProperty = function(k, v) player.setProperty(k, v) end }
  for _, name in ipairs({ "hasCountOfItem", "itemsWithTag", "currency", "consumeItem", "consumeCurrency" }) do
    api[name] = function(...) return player[name](...) end
  end
  -- F42: NIE player.save (ten iba vracia JSON hraca, nic nezapise)
  if type(player.saveToDisk) == "function" then api.saveToDisk = function() return player.saveToDisk() end end
  if type(player.inventoryItems) == "function" then api.inventoryItems = function() return player.inventoryItems() end end
  local function itemConfig(name)
    local ok, c = pcall(root.itemConfig, name)
    return ok and type(c) == "table" and c.config or nil
  end
  return { player = api, ccfg = ccfg, scfg = scfg, tags_cfg = tags_cfg, T = T, log = log, item_config = itemConfig,
    item_name = function(name)
      local ok, v = pcall(function()
        if ccfg.currency_prices[name] then return T("smug.currency." .. name) end
        local c = itemConfig(name)
        return c and c.shortdescription or name
      end)
      return ok and (tostring(v):gsub("%^[^;^]*;", "")) or name
    end,
    send = function(msg, args) return universe.sendServerUniverseMessage(msg, args) end,
    agent = function(msg, args)
      local host_cfg = sb2_host_protocol.loadConfig()
      return world.sendEntityMessage(host_cfg.agent_unique_id, msg, args)
    end,
    open_pane = function()
      if type(player.interact) ~= "function" then log("[SB2_SMUGGLING] this engine cannot open the customs window", "error"); return end
      player.interact("ScriptPane", root.assetJson("/interface/scripted/sb2_customs/sb2_customs.config"), player.id())
    end,
    radio = function(text)
      player.radioMessage({ messageId = "sb2_customs_" .. sb.makeUuid(), unique = false, text = text,
        senderName = T("smug.sender") })
    end,
    uuid = function() return player.uniqueId() end,
    name = function()
      local ok, n = pcall(function() return world.entityName(player.id()) end)
      return ok and n or nil
    end,
    entity_id = function() return player.id() end,
    new_id = function() return "a_" .. sb.makeUuid() end,
    on_ship = function() return player.worldId() == player.ownShipWorldId() end,
    current_system = function()
      local ok, sys = pcall(celestial.currentSystem)
      local l = ok and type(sys) == "table" and sys.location or nil
      return type(l) == "table" and #l >= 3 and { l[1], l[2], l[3] } or nil
    end }
end

_G["sb2_customs_client"] = sb2_customs_client
return sb2_customs_client
