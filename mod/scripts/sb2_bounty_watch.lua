-- mod/scripts/sb2_bounty_watch.lua
-- Generic script kontext hraca `sb2_bounty` (mod/player.config.patch): pocuva vysledky vanilla bounty (docs/bounty-integration.md 3.2)
-- bez zasahu do vanilla/FU. Kazdych `watch.poll_interval_seconds` precita `newBountyEvents` (pri nezmenenej mnozine kluov
-- jedno porovnanie), nove vysledky zmeni na reporty a posiela ich serveru (sb2.universe.bountyReport) s retry. Do vanilla
-- properties nikdy nepise. Bez universe hosta (vanilla/S-B) reporty ostavaju v outboxe hraca (strop outbox_max).
-- Chyba v skripte bounty sa iba zaloguje; vanilla nastenka a quest idu dalej.
-- Used by: engine (player init/update), sb2_bounty_client
-- Performance: update() = akumulacia casu a jedno porovnanie; praca raz za poll interval
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_bounty_client = sb2_load("sb2_bounty_client")
local sb2_i18n = sb2_load("sb2_i18n")

local sb2_bounty_watch = {}  -- registracia modulu (load test); stav je lokalny nizsie

local acc = 0
local failures = 0
local MAX_FAILURES = 5  -- po opakovanych chybach sa watcher na session vypne (hlasne), vanilla bounty ide dalej

-- Internal: sprava pre hraca pri odpovedi `already_resolved` (iny hrac uz zakazku vyriesil)
local function _notifyAlreadyResolved()
  sb2_i18n.load(nil)
  player.radioMessage({ messageId = "sb2_bounty_already", unique = false, text = sb2_i18n.t("bounty.quest.already"),
    senderName = "Peacekeeper", portraitImage = "/interface/chatbubbles/captain.png:<frame>" })
end

-- Engine callback
function init()
  local ok, res = pcall(sb2_bounty_client.init)
  if not ok then
    sb.logError((("[SB2_BOUNTY] watcher init failed: " .. tostring(res)):gsub("%%", "%%%%")))
    return
  end
  if res then sb.logInfo((("[SB2_BOUNTY] watcher running"):gsub("%%", "%%%%"))) else sb.logInfo((("[SB2_BOUNTY] watcher off: " .. tostring(sb2_bounty_client.disabledReason())):gsub("%%", "%%%%"))) end
end

-- Engine callback
function update(dt)
  local cfg = sb2_bounty_client.config()
  if cfg == nil or sb2_bounty_client.disabledReason() ~= nil then return end
  -- odosielanie reportov je lacne (jedno porovnanie, ked outbox nema co)
  local sok, serr = pcall(sb2_bounty_client.sendStep, dt, _notifyAlreadyResolved)
  if not sok then
    failures = failures + 1
    sb.logWarn((("[SB2_BOUNTY] send step failed: " .. tostring(serr)):gsub("%%", "%%%%")))
  end
  acc = acc + dt
  if acc < cfg.watch.poll_interval_seconds then return end
  acc = 0
  local ok, err = pcall(sb2_bounty_client.scan)
  if not ok then
    failures = failures + 1
    sb.logWarn((("[SB2_BOUNTY] scan failed: " .. tostring(err)):gsub("%%", "%%%%")))
  end
  if failures >= MAX_FAILURES then
    sb.logError((("[SB2_BOUNTY] watcher switched off for this session after " .. failures .. " failures"):gsub("%%", "%%%%")))
    sb2_bounty_client.reset()
    cfg = nil
    failures = 0
  end
end

_G["sb2_bounty_watch"] = sb2_bounty_watch
return sb2_bounty_watch
