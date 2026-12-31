-- mod/scripts/sb2_bounty_client.lua
-- Klientska kniznica Bounty Integration (docs/bounty-integration.md 3.2, 3.3, 4.5): iba CITA vanilla properties
-- `newBountyEvents` a `bountyData[serverUuid]` (nikdy do nich nepise), drzi hracsky stav `sb2_bounty_player`
-- (seen ring, outbox, prijate zakazky) a odosiela reporty serveru (`sb2.universe.bountyReport`) s retry/backoffom.
-- Pouzivaju ju: generic script sb2_bounty_watch (kazdych poll_interval_seconds), skript nastenky (jednorazovy scan pred
-- vanilla init, zatvara okno, kym nastenka spotrebuje udalosti) a quest sb2_bounty_report (zakazka do outboxu).
-- Nic nepredpoklada o kontexte okrem `player`, `root`, `sb` (a `universe` iba pre odoslanie).
-- Nepodarene nacitanie hracskeho stavu (cudzia schema) = error, property sa NEPREPISE a watcher sa vypne (vanilla bounty ide dalej).
-- Used by: sb2_bounty_watch, sb2_bounty_board_ext, sb2_bounty_report quest, sb2_bounty_contracts pane
-- Performance: scan pri nezmenenej mnozine klucov newBountyEvents = jedno porovnanie signatury; inak cold path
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
local sb2_bounty_config = sb2_load("sb2_bounty_config")
local sb2_bounty_report = sb2_load("sb2_bounty_report")
local sb2_host_protocol = sb2_load("sb2_host_protocol")

local sb2_bounty_client = {}

sb2_bounty_client.PLAYER_PROPERTY = "sb2_bounty_player"
local EVENTS_PROPERTY = "newBountyEvents"   -- vanilla: iba citame
local DATA_PROPERTY = "bountyData"          -- vanilla: iba citame

local cfg = nil
local disabled = nil        -- dovod vypnutia pre session (nil = bezi)
local last_signature = nil  -- signatura kluov newBountyEvents pri poslednom scane
local inflight = nil        -- { report_id, status, promise }
local due = {}              -- report_id..status -> cas (s) najskor dalsieho pokusu v tejto session
local now = 0
local next_check = 0        -- cas (s), do ktoreho sendStep property vobec necita

-- Internal
local function _log(msg, level)
  if type(sb) ~= "table" then return end
  if level == "error" and sb.logError then sb.logError((("[SB2_BOUNTY] " .. msg):gsub("%%", "%%%%")))
  elseif level == "warn" and sb.logWarn then sb.logWarn((("[SB2_BOUNTY] " .. msg):gsub("%%", "%%%%")))
  elseif sb.logInfo then sb.logInfo((("[SB2_BOUNTY] " .. msg):gsub("%%", "%%%%"))) end
end

-- Internal: vanilla assety, na ktorych integracia stoji (docs 7: chybajuce = jasna sprava, nespusti sa)
local function _checkVanillaAssets()
  local ok, err = pcall(function()
    local t = root.assetJson("/quests/bounty/assignment.config:bountyTypes")
    sb2_util.require(type(t) == "table" and t.majorGang ~= nil, "assignment.config:bountyTypes.majorGang missing")
    root.assetJson("/quests/bounty/generator.config:ends")
  end)
  return ok, err
end

-- Public API (stable)
-- Nacita config a overi vanilla assety. Vrati true | false (vypnute, dovod v log + sb2_bounty_client.disabledReason()).
function sb2_bounty_client.init()
  if cfg ~= nil then return disabled == nil end
  local ok, res = pcall(sb2_bounty_config.load)
  if not ok then
    disabled = "config invalid: " .. tostring(res)
    _log(disabled, "error")
    return false
  end
  cfg = res
  if not cfg.enabled then disabled = "disabled in sb2_bounty.config"; return false end
  local aok, aerr = _checkVanillaAssets()
  if not aok then
    disabled = "vanilla bounty assets not available (" .. tostring(aerr) .. "), the integration does not start"
    _log(disabled, "error")
    return false
  end
  return true
end

-- Public API (stable)
function sb2_bounty_client.disabledReason() return disabled end

-- Public API (stable)
function sb2_bounty_client.config() return cfg end

-- Internal: nacita hracsky stav; poskodeny/cudzi = vypnutie (nikdy prepis)
local function _loadState()
  local raw = player.getProperty(sb2_bounty_client.PLAYER_PROPERTY)
  if raw == nil then return sb2_bounty_report.newPlayerState() end
  local ok, why = sb2_bounty_report.checkPlayerState(raw)
  if not ok then
    disabled = "property '" .. sb2_bounty_client.PLAYER_PROPERTY .. "' is not readable (" .. tostring(why)
      .. "), it is left untouched and the bounty watcher is off this session"
    _log(disabled, "error")
    return nil
  end
  return raw
end

-- Internal
local function _saveState(ps)
  player.setProperty(sb2_bounty_client.PLAYER_PROPERTY, ps)
  next_check = 0
end

-- Internal: signatura mnoziny klucov (poradie nezavisle), bez alokacie pre prazdnu tabulku
local function _signature(events)
  if type(events) ~= "table" or next(events) == nil then return "" end
  local keys = {}
  for k in pairs(events) do keys[#keys + 1] = tostring(k) end
  table.sort(keys)
  return table.concat(keys, "|")
end

-- Public API (stable)
-- Prezrie `newBountyEvents` a vlozi nove reporty do outboxu. Vrati pocet novych reportov (alebo nil ak je watcher vypnuty).
-- Pri nezmenenej mnozine klucov skonci hned (jedno porovnanie). `force` = ignoruj signaturu.
function sb2_bounty_client.scan(force)
  if disabled ~= nil or cfg == nil then return nil end
  local events = player.getProperty(EVENTS_PROPERTY)
  local sig = _signature(events)
  if not force and sig == last_signature then return 0 end
  last_signature = sig
  if sig == "" then return 0 end
  local ps = _loadState()
  if ps == nil then return nil end
  local all = player.getProperty(DATA_PROPERTY)
  local data = type(all) == "table" and all[player.serverUuid()] or nil
  data = type(data) == "table" and data or {}
  local clock = (type(os) == "table" and type(os.time) == "function") and os.time() or 0
  local built = sb2_bounty_report.build({ events = events, posters = data.posters, assignment = data.assignment, seen = ps.seen,
    accepted = ps.accepted, player = player.uniqueId and player.uniqueId() or "?", clock = clock }, cfg)
  for i = 1, #built.reports do
    local status, dropped = sb2_bounty_report.addToOutbox(ps, built.reports[i], cfg)
    if dropped ~= nil then _log("outbox full, dropped report " .. tostring(dropped.report.report_id), "warn") end
    _log("report " .. built.reports[i].report_id .. " (" .. built.reports[i].status .. ") " .. status, "info")
  end
  for i = 1, #built.dropped_offers do ps.accepted[built.dropped_offers[i]] = nil end
  for i = 1, #built.notes do _log(built.notes[i], "info") end
  sb2_bounty_report.markSeen(ps, built.seen, cfg)
  _saveState(ps)
  return #built.reports
end

-- Public API (stable)
-- Zakazka dokoncena (quest sb2_bounty_report): vlozi report do outboxu. Vrati "queued" | "duplicate" | nil (vypnute).
function sb2_bounty_client.queueContract(offer_id, quest_id)
  if disabled ~= nil or cfg == nil then return nil end
  local ps = _loadState()
  if ps == nil then return nil end
  local clock = (type(os) == "table" and type(os.time) == "function") and os.time() or 0
  local report = sb2_bounty_report.contractReport(offer_id, quest_id, player.uniqueId and player.uniqueId() or "?", clock)
  local status = sb2_bounty_report.addToOutbox(ps, report, cfg)
  ps.accepted[offer_id] = nil
  _saveState(ps)
  return status
end

-- Public API (stable)
-- Zapamata prijatu zakazku (quest ids celeho arcu), aby sa jej zlyhanie dalo uvolnit.
function sb2_bounty_client.noteAccepted(offer_id, quest_ids)
  if disabled ~= nil or cfg == nil then return false end
  local ps = _loadState()
  if ps == nil then return false end
  ps.accepted[offer_id] = { quest_ids = quest_ids }
  _saveState(ps)
  return true
end

-- Public API (stable)
-- Je zakazka uz prijata (a nie dokoncena/zlyhana)?
function sb2_bounty_client.isAccepted(offer_id)
  if disabled ~= nil or cfg == nil then return false end
  local raw = player.getProperty(sb2_bounty_client.PLAYER_PROPERTY)
  return type(raw) == "table" and type(raw.accepted) == "table" and raw.accepted[offer_id] ~= nil
end

-- Public API (stable)
-- Zapomenie prijatu zakazku, ktorej ponuka na serveri uz nie je otvorena (upratanie pri otvoreni pane).
function sb2_bounty_client.pruneAccepted(open_ids)
  if disabled ~= nil or cfg == nil then return end
  local ps = _loadState()
  if ps == nil then return end
  local keep, changed = {}, false
  for id, v in pairs(ps.accepted) do
    if open_ids[id] then keep[id] = v else changed = true end
  end
  if changed then ps.accepted = keep; _saveState(ps) end
end

-- Public API (stable)
-- Odosielanie (volaj z update generic scriptu): najviac jeden rozpracovany request. `dt` v sekundach.
-- notify(effect) sa zavola pri odpovedi servera `already_resolved`.
function sb2_bounty_client.sendStep(dt, notify)
  if disabled ~= nil or cfg == nil then return end
  now = now + dt
  if type(universe) ~= "table" or type(universe.sendServerUniverseMessage) ~= "function" then return end
  if inflight ~= nil then
    local p = inflight.promise
    if not p:finished() then return end
    local ps = _loadState()
    local item = inflight
    inflight = nil
    if ps == nil then return end
    local reply = p:succeeded() and p:result() or { ok = false, error = tostring(p:error()) }
    local verdict = sb2_bounty_report.onReply(ps, item.report_id, item.status, reply, cfg)
    if verdict == "retry" then
      local tries = 1
      for i = 1, #ps.outbox do
        if ps.outbox[i].report.report_id == item.report_id then tries = ps.outbox[i].tries end
      end
      due[item.report_id .. item.status] = now + sb2_bounty_report.retryDelay(cfg, tries)
      _log("report " .. item.report_id .. " not delivered (" .. tostring(type(reply) == "table" and (reply.error or reply.reason) or reply)
        .. "), retry in " .. sb2_bounty_report.retryDelay(cfg, tries) .. " s", "warn")
    elseif verdict == "dropped" then
      _log("report " .. item.report_id .. " rejected by the server (" .. tostring(reply.reason) .. "), dropped", "warn")
    else
      _log("report " .. item.report_id .. " delivered (" .. tostring(reply.result) .. ", effect " .. tostring(reply.effect) .. ")", "info")
      if reply.effect == "already_resolved" and type(notify) == "function" then pcall(notify, reply.effect) end
    end
    _saveState(ps)
    return
  end
  -- citanie property kopiruje cely stav: iba raz za poll interval (outbox moze plnit aj iny kontext, napr. quest)
  if now < next_check then return end
  next_check = now + cfg.watch.poll_interval_seconds
  local ps = _loadState()
  if ps == nil or #ps.outbox == 0 then return end
  for i = 1, #ps.outbox do
    local it = ps.outbox[i]
    local key = it.report.report_id .. it.report.status
    if (due[key] or 0) <= now then
      inflight = { report_id = it.report.report_id, status = it.report.status,
        promise = universe.sendServerUniverseMessage(sb2_host_protocol.UMSG.bountyReport, { report = it.report }) }
      return
    end
  end
end

-- Public API (stable)
-- Pocet reportov v outboxe (diagnostika / testy).
function sb2_bounty_client.outboxSize()
  local raw = player.getProperty(sb2_bounty_client.PLAYER_PROPERTY)
  return type(raw) == "table" and type(raw.outbox) == "table" and #raw.outbox or 0
end

-- Public API (stable)
-- Iba pre testy: vynuluje stav modulu (cfg, signatura, rozpracovany request).
function sb2_bounty_client.reset()
  cfg, disabled, last_signature, inflight, due, now, next_check = nil, nil, nil, nil, {}, 0, 0
end

_G["sb2_bounty_client"] = sb2_bounty_client
return sb2_bounty_client
