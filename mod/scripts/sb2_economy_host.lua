-- mod/scripts/sb2_economy_host.lua
-- Host ekonomiky: player generic script context (mod/player.config.patch, kluc
-- genericScriptContexts.sb2_host). Variant S-B (docs/m4-decision-options.md 2.2): drzi
-- universe + faction stav v player property (sekciovany backend), posuva odohrany cas,
-- doruca denne udalosti agentovi stanice na aktualnom svete (terminal sb2_market) a
-- obsluhuje spravy z panelu terminalu. Vsetka logika je v sb2_host_core (testovana
-- standalone); tento subor je tenky engine glue.
-- Used by: engine (player init/update/uninit)
-- Performance: update() je akumulacia casu + jedno porovnanie; skutocna praca raz za herny den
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
local sb2_economy_day = sb2_load("sb2_economy_day")
local sb2_host_protocol = sb2_load("sb2_host_protocol")
local sb2_host_core = sb2_load("sb2_host_core")
local sb2_fu_check = sb2_load("sb2_fu_check")

local sb2_economy_host = {}  -- registracia modulu (load test); stav hosta je lokalny nizsie

local host = nil          -- sb2_host_core instance (nil = init zlyhal)
local init_error = nil
local promise, promise_id = nil, nil

local function log(msg, level)
  if level == "error" then sb.logError(msg)
  elseif level == "warn" then sb.logWarn(msg)
  else sb.logInfo(msg) end
end

-- Internal: identita aktualneho sveta (zmena = novy hello)
local function worldKey()
  local ok, id = pcall(player.worldId)
  if ok and type(id) == "string" then return id end
  return "unknown"
end

-- Internal: handler spravy; chyba sa vrati ako { ok = false } namiesto zhodenia hosta
local function guarded(name, fn)
  message.setHandler(name, function(_, _, args)
    if host == nil then
      return { ok = false, reason = "host_unavailable", detail = init_error }
    end
    local ok, reply = pcall(fn, args or {})
    if not ok then
      log("[SB2] host: " .. name .. " failed: " .. tostring(reply), "error")
      return { ok = false, reason = "error", detail = tostring(reply) }
    end
    return reply
  end)
end

function init()
  sb2_fu_check.assertPresent() -- tvrda zavislost na FU, viz sb2_fu_check.lua
  local ok, err = pcall(function()
    local cfg = sb2_host_protocol.loadConfig()
    local ctx = sb2_economy_day.buildContext({ log = log })
    local backend = sb2_storage.newUniverseBackend(sb2_storage.newPlayerPropertyBackend())
    host = sb2_host_core.new({ backend = backend, ctx = ctx, cfg = cfg, log = log,
      make_seed = function() return sb.makeUuid() end,
      make_uid = function() return string.sub(sb.makeUuid(), 1, cfg.universe_id_length) end })
    if ctx.day_cfg.host_update_delta > 1 and type(script) == "table" and script.setUpdateDelta then
      script.setUpdateDelta(ctx.day_cfg.host_update_delta)
    end
    host:init()
  end)
  if not ok then
    init_error = tostring(err)
    log("[SB2] P0 host init failed, economy disabled this session: " .. init_error, "error")
  end
  guarded(sb2_host_protocol.MSG.register, function(args) return host:registerStation(args) end)
  guarded(sb2_host_protocol.MSG.status, function(args) return host:statusReply(args.station_id) end)
  guarded(sb2_host_protocol.MSG.factions, function() return host:factionsView() end)
end

function update(dt)
  if host == nil or host.state ~= "running" then return end
  local ok, err = pcall(function()
    if promise ~= nil then
      if host:inflightId() ~= promise_id then
        promise = nil  -- host request vyprsal, neskora odpoved by sa aj tak ignorovala
      elseif promise:finished() then
        local p, id = promise, promise_id
        promise, promise_id = nil, nil
        if p:succeeded() then host:onResponse(id, true, p:result()) else host:onResponse(id, false, p:error()) end
      end
    end
    local req = host:poll(dt, worldKey())
    if req ~= nil then
      promise = world.sendEntityMessage(req.target, req.message, req.args)
      promise_id = req.id
    end
  end)
  if not ok then host:fail("update failed: " .. tostring(err)) end
end

function uninit()
  if host ~= nil and host.state == "running" then host:flush() end
end

_G["sb2_economy_host"] = sb2_economy_host
return sb2_economy_host
