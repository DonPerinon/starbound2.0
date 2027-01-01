-- mod/scripts/sb2_presence_client.lua
-- Generic script kontext hraca (player.config patch, sb2_content): handlery sb2.presence.react a
-- sb2.presence.official nad sb2_presence_desk. Chyba iba zaloguje, NPC potom mlci.
-- Performance: update bez cakajuceho dialogu = jedno porovnanie
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_config = sb2_load("sb2_config")
local sb2_i18n = sb2_load("sb2_i18n")
local sb2_presence = sb2_load("sb2_presence")
local sb2_presence_desk = sb2_load("sb2_presence_desk")
local sb2_content_items = sb2_load("sb2_content_items")
local sb2_rep_config = sb2_load("sb2_rep_config")
local sb2_gossip = sb2_load("sb2_gossip")
local sb2_eventlog_view = sb2_load("sb2_eventlog_view")
local sb2_event_log = sb2_load("sb2_event_log")
local sb2_visit_summary = sb2_load("sb2_visit_summary")
local sb2_market_view = sb2_load("sb2_market_view")

local sb2_presence_client = {}
local desk = nil

local function _log(msg, level)
  local text = ("[SB2_PRESENCE] " .. msg):gsub("%%", "%%%%")
  if level == "warn" then sb.logWarn(text) else sb.logInfo(text) end
end

-- Internal: jazyk hraca sa moze prepnut kedykolvek
local function T(key, ...)
  sb2_i18n.load(sb2_i18n.resolveLanguage(nil))
  return sb2_i18n.t(key, ...)
end

-- Internal: jeden riadok klebety z odpovede dennika (rovnaky vyber ako suhrn pri prichode)
local function _gossipLine(reply, args)
  local ok, line = pcall(function()
    if type(reply) ~= "table" or reply.ok ~= true or reply.disabled then return nil end
    local cfg = sb2_gossip.loadConfig()
    if not cfg.enabled then return nil end
    local parsed = sb2_eventlog_view.parseReply(reply)
    local picked = sb2_gossip.select(parsed.records, { cfg = cfg, station_id = args.station_id,
      economy_day = args.day or 0, use_max_age = true, coordinate = sb2_market_view.stationCoordinate,
      faction = args.faction })
    if picked[1] == nil then return nil end
    sb2_i18n.load(sb2_i18n.resolveLanguage(nil))
    return sb2_visit_summary.sentence({ cfg = cfg, types = sb2_event_log.loadTypes(),
      planet_name = function(c) return celestial.planetName(c) end,
      item_name = function(item)
        local c = root.itemConfig(item)
        return c and c.config and c.config.shortdescription or nil
      end }, picked[1].rec)
  end)
  if not ok then _log("gossip line failed: " .. tostring(line), "warn") return nil end
  return line
end

local function _engineEnv(cfg)
  local rep_cfg = sb2_rep_config.load()
  return {
    cfg = cfg, items = sb2_content_items.load(), T = T, log = _log,
    license_mod = sb2_config.load("/configs/sb2_smuggling.config").customs.license_mod,
    item_text = function(name)
      local ok, item = pcall(root.itemConfig, name)
      if ok and type(item) == "table" then return item.config end
      _log("no item config for " .. tostring(name), "warn")
      return nil
    end,
    faction_color = function(f)
      local row = sb2_config.load("/configs/sb2_factions.config").factions[f]
      return row and row.color or nil
    end,
    tier_index = function(tier) return sb2_rep_config.tierIndex(rep_cfg, tier) end,
    get_property = function(k) local v = player.getProperty(k); return v end,
    set_property = function(k, v) player.setProperty(k, v) end,
    uuid = function() return player.uniqueId() end,
    pay = function(px) return px == 0 or player.consumeCurrency("money", px) == true end,
    give = function(descriptor) player.giveItem(descriptor) end,
    documents = function(id) return sb2_content_items.documents(player.itemsWithTag(id)) end,
    blueprint_known = function(item) return player.blueprintKnown({ name = item }) end,
    give_blueprint = function(item) player.giveBlueprint({ name = item }) end,
    confirm = function(dialog) return player.confirm(dialog) end,
    radio = function(text)
      player.radioMessage({ messageId = "sb2_desk_" .. sb.makeUuid(), unique = false, text = text,
        senderName = T("presence.sender") })
    end,
    request_gossip = function()
      if type(universe) ~= "table" or type(universe.sendServerUniverseMessage) ~= "function" then return nil end
      return universe.sendServerUniverseMessage("sb2.universe.eventLog", { limit = 40 })
    end,
    gossip_line = _gossipLine,
    open_board = function(args)
      if type(player.interact) ~= "function" then return _log("player.interact is not available, no job board", "warn") end
      local pane_cfg = root.assetJson("/interface/scripted/sb2_jobs/sb2_jobs.config")
      pane_cfg.sb2_job_context = { faction = args.faction, station_id = args.station_id }
      player.interact("ScriptPane", pane_cfg, player.id())
    end,
  }
end

-- Engine callback
function init()
  if type(message) ~= "table" or type(message.setHandler) ~= "function" then return end
  local ok, err = pcall(function()
    local cfg = sb2_presence.loadConfig()
    if cfg == nil then return end
    desk = sb2_presence_desk.new(_engineEnv(cfg))
  end)
  if not ok then _log("disabled on this client: " .. tostring(err), "warn") end
  local function handler(method)
    return function(_, _, args)
      if desk == nil then return nil end
      local hok, res = pcall(desk[method], desk, args)
      if hok then return res end
      _log(method .. " failed: " .. tostring(res), "warn")
      return nil
    end
  end
  message.setHandler(sb2_presence.MSG_REACT, handler("react"))
  message.setHandler(sb2_presence.MSG_DESK, handler("official"))
  message.setHandler("sb2.presence.flag", handler("flag"))
end

-- Engine callback
function update(dt)
  if desk == nil or not desk:busy() then return end
  local ok, err = pcall(desk.step, desk)
  if not ok then
    _log("update failed: " .. tostring(err), "warn")
    desk.confirm, desk.gossip = nil, {}
  end
end

_G["sb2_presence_client"] = sb2_presence_client
return sb2_presence_client
