-- mod/scripts/sb2_merchant_client.lua
-- Klientska strana merchant hooku (M6): generic script kontext hraca (player.config patch).
-- Server (NPC / objekt obchodnika) nepozna jazyk hraca, preto sa ho pyta entity spravou
-- "sb2.merchant.language"; odpoved je kod jazyka z sb2_i18n (player property sb2_language).
-- Used by: sb2_merchant_glue (world.sendEntityMessage), sb2_auto_station (zadost o automaticku stanicu)
-- Performance: event-driven (sprava per otvorenie obchodnika; update bez zadosti = jedno porovnanie)
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_i18n = sb2_load("sb2_i18n")
local sb2_host_protocol = sb2_load("sb2_host_protocol")
local sb2_auto_station = sb2_load("sb2_auto_station")

local sb2_merchant_client = {}

local REQUEST_TIMEOUT_SECONDS = 15
local MAX_QUEUE = 4
local queue = {}        -- cakajuce zadosti o stanicu (args)
local current = nil     -- { args, promise, stage = "host"|"universe", t }

-- Internal
local function _log(msg, level)
  if type(sb) ~= "table" then return end
  if level == "warn" and type(sb.logWarn) == "function" then sb.logWarn((("[SB2_AUTO_STATION] " .. msg):gsub("%%", "%%%%")))
  elseif type(sb.logInfo) == "function" then sb.logInfo((("[SB2_AUTO_STATION] " .. msg):gsub("%%", "%%%%"))) end
end

-- Internal: svetove suradnice systemu (ako pane terminalu), nil ak API nie je
local function _systemCoords()
  local ok, sys = pcall(function() return celestial.currentSystem() end)
  if ok and type(sys) == "table" and type(sys.location) == "table" and #sys.location >= 3 then
    return { sys.location[1], sys.location[2], sys.location[3] }
  end
  return nil
end

-- Internal: odosle zadost hostu hraca (rovnaka sprava ako pane terminalu)
local function _startRequest(args)
  local info = {}
  for k, v in pairs(type(args.info) == "table" and args.info or {}) do info[k] = v end
  info.world_coords = info.world_coords or _systemCoords()
  local req = { station_id = args.station_id, info = info, origin = sb2_auto_station.ORIGIN }
  current = { args = req, stage = "host", t = 0,
    promise = world.sendEntityMessage(player.id(), sb2_host_protocol.MSG.register, req) }
end

-- Internal: vysledok registracie -> log (server rozhoduje o strope; odmietnutie sa nikdy neignoruje)
local function _report(reply)
  local sid = current.args.station_id
  if type(reply) ~= "table" or reply.ok ~= true then
    local why = type(reply) == "table" and (tostring(reply.reason) .. " " .. tostring(reply.detail or "")) or tostring(reply)
    _log("station " .. sid .. " was not registered: " .. why, "warn")
  elseif reply.new then
    _log("station " .. sid .. " registered, economy prices follow after the first delivery")
  else
    _log("station " .. sid .. " already known to the economy host")
  end
end

-- Internal: jeden krok stavoveho stroja (pcall okolo je vo volajucom update)
local function _step(dt)
  if current == nil then
    local nxt = table.remove(queue, 1)
    if nxt ~= nil then _startRequest(nxt) end
    return
  end
  current.t = current.t + dt
  local p = current.promise
  if p == nil or current.t > REQUEST_TIMEOUT_SECONDS then
    _log("station " .. current.args.station_id .. ": no answer from the economy host in " .. REQUEST_TIMEOUT_SECONDS .. " s", "warn")
    current = nil
    return
  end
  if not p:finished() then return end
  if not p:succeeded() then
    _log("station " .. current.args.station_id .. ": request failed (" .. tostring(p:error()) .. ")", "warn")
    current = nil
    return
  end
  local reply = p:result()
  if current.stage == "host" and type(reply) == "table" and reply.reason == sb2_host_protocol.REASON_USE_UNIVERSE then
    -- stav je na serveri (universe host): ten isty request ide priamo jemu, ako robi pane terminalu
    if type(universe) ~= "table" or type(universe.sendServerUniverseMessage) ~= "function" then
      _log("station " .. current.args.station_id .. ": universe API not available", "warn")
      current = nil
      return
    end
    current.stage, current.t = "universe", 0
    current.promise = universe.sendServerUniverseMessage(sb2_host_protocol.UMSG.register, current.args)
    return
  end
  _report(reply)
  current = nil
end

-- Internal: entity sprava od servera (world skript obchodnika): { station_id, info }
local function _onRegisterRequest(_, _, args)
  if type(args) ~= "table" or type(args.station_id) ~= "string" or args.station_id == "" then
    _log("ignoring a malformed station request", "warn")
    return { ok = false, reason = "bad_request" }
  end
  if current ~= nil and current.args.station_id == args.station_id then return { ok = true, queued = false } end
  for i = 1, #queue do
    if queue[i].station_id == args.station_id then return { ok = true, queued = false } end
  end
  if #queue >= MAX_QUEUE then
    _log("station request queue is full, dropping " .. args.station_id, "warn")
    return { ok = false, reason = "queue_full" }
  end
  queue[#queue + 1] = { station_id = args.station_id, info = args.info }
  return { ok = true, queued = true }
end

-- Engine callback
function init()
  if type(message) ~= "table" or type(message.setHandler) ~= "function" then return end
  message.setHandler("sb2.merchant.language", function()
    local ok, lang = pcall(function()
      sb2_i18n.load(nil)
      return sb2_i18n.getLanguage()
    end)
    if ok then return lang end
    return nil
  end)
  message.setHandler(sb2_auto_station.MESSAGE, _onRegisterRequest)
end

-- Engine callback: bez zadosti je to jedno porovnanie (queue prazdna, current nil)
function update(dt)
  if current == nil and #queue == 0 then return end
  local ok, err = pcall(_step, dt)
  if not ok then
    _log("request failed: " .. tostring(err), "warn")
    current = nil
  end
end

_G["sb2_merchant_client"] = sb2_merchant_client
return sb2_merchant_client
