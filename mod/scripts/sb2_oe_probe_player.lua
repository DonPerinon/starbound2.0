-- mod/scripts/sb2_oe_probe_player.lua
-- Generic script kontext hraca `sb2_oe_probe` (mod/player.config.patch): klientska cast sond `/sb2 oe probe`
-- (sb2_oe_probe): riadky sond v chate, O-S5 evakuacia (player.warp("OwnShip") na spravu sb2.oe.evac a
-- vyhodnotenie po prilete) a O-S7 FU vyskum (player.addCurrency, potom consumeCurrency spat).
-- Used by: engine (player init/update), testy
-- Performance: idle = jedno porovnanie za tick
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_oe_probe = sb2_load("sb2_oe_probe")
local sb2_orbital_config = sb2_load("sb2_orbital_config")

local sb2_oe_probe_player = {}

sb2_oe_probe_player.EVAC_PROPERTY = "sb2_oe_probe_evac"  -- { from = world id } kym neprileti
sb2_oe_probe_player.EVAC_TIMEOUT = 10

local waiting = nil  -- sekundy od player.warp

local function _say(env, probe, verdict, detail)
  local line = string.format("%s %s %s %s", sb2_oe_probe.TAG, probe, verdict, detail)
  env.log(line, verdict == "FAIL" and "warn" or "info")
  env.chat(line)
end

-- Public API (stable): po init vo svete; env = { log, chat, worldId(), ownShipWorldId(), getProp, setProp }
function sb2_oe_probe_player.arrival(env)
  local pending = env.getProp(sb2_oe_probe_player.EVAC_PROPERTY)
  if type(pending) ~= "table" then return false end
  local here = env.worldId()
  if here == pending.from then return false end
  env.setProp(sb2_oe_probe_player.EVAC_PROPERTY, nil)
  local home = here == env.ownShipWorldId()
  _say(env, "O-S5", home and "PASS" or "FAIL", "warp from " .. tostring(pending.from) .. " arrived in " .. tostring(here)
    .. (home and " (own ship)" or " (not the own ship)"))
  return true
end

-- Public API (stable): sprava sb2.oe.evac
function sb2_oe_probe_player.evac(env)
  local from = env.worldId()
  if from == env.ownShipWorldId() then
    _say(env, "O-S5", "SKIP", "already on the own ship; run it from an instance or a station")
    return false
  end
  env.setProp(sb2_oe_probe_player.EVAC_PROPERTY, { from = from })
  env.warp("OwnShip")
  return true
end

-- Public API (stable): O-S7; keep = ponechat (pre kontrolu v S.A.I.L.)
function sb2_oe_probe_player.currency(env, cfg, keep)
  local name, n = cfg.currency, cfg.currency_amount
  local before = env.currency(name)
  env.addCurrency(name, n)
  local after = env.currency(name)
  local final = after
  if not keep and after >= before + n then
    env.consumeCurrency(name, n)
    final = env.currency(name)
  end
  local ok = after == before + n and (keep or final == before)
  _say(env, "O-S7", ok and "PASS" or "FAIL", string.format("%s before=%s after_add_%d=%s final=%s%s", name, tostring(before),
    n, tostring(after), tostring(final), keep and " (kept, check S.A.I.L. research)" or ""))
  return ok
end

local function _env()
  return {
    log = function(line, level) if level == "warn" then sb.logWarn("%s", line) else sb.logInfo("%s", line) end end,
    chat = function(line)
      if type(chat) == "table" and type(chat.addMessage) == "function" then pcall(chat.addMessage, line) end -- sb2-compat-ignore (OpenStarbound)
    end,
    worldId = function() local v = player.worldId(); return v end,
    ownShipWorldId = function() local v = player.ownShipWorldId(); return v end,
    getProp = function(k) local v = player.getProperty(k); return v end,
    setProp = function(k, v) player.setProperty(k, v) end,
    warp = function(action) player.warp(action) end,
    currency = function(name) local v = player.currency(name); return v end,
    addCurrency = function(name, n) player.addCurrency(name, n) end,
    consumeCurrency = function(name, n) local v = player.consumeCurrency(name, n); return v end,
  }
end

-- Engine callback
function init()
  waiting = nil
  message.setHandler(sb2_oe_probe.SAY_MESSAGE, function(_, _, args)
    if type(args) ~= "table" or type(args.line) ~= "string" then return false end
    _env().chat(args.line)
    return true
  end)
  message.setHandler(sb2_oe_probe.EVAC_MESSAGE, function()
    if sb2_oe_probe_player.evac(_env()) then waiting = 0 end
    return true
  end)
  message.setHandler(sb2_oe_probe.RUN_MESSAGE, function(_, _, args)
    if type(args) ~= "table" or args.probe ~= "currency" then return false end
    local ok, err = pcall(function() sb2_oe_probe_player.currency(_env(), sb2_orbital_config.load().probes, args.keep == true) end)
    if not ok then _say(_env(), "O-S7", "FAIL", "probe error: " .. tostring(err)) end
    return true
  end)
  local ok, err = pcall(sb2_oe_probe_player.arrival, _env())
  if not ok then sb.logError("%s", sb2_oe_probe.TAG .. " O-S5 arrival check failed: " .. tostring(err)) end
end

-- Engine callback
function update(dt)
  if waiting == nil then return end
  waiting = waiting + (dt or 0)
  if waiting >= sb2_oe_probe_player.EVAC_TIMEOUT then
    waiting = nil
    local env = _env()
    env.setProp(sb2_oe_probe_player.EVAC_PROPERTY, nil)
    _say(env, "O-S5", "FAIL", "still in " .. tostring(env.worldId()) .. " after " .. sb2_oe_probe_player.EVAC_TIMEOUT .. " s")
  end
end

_G["sb2_oe_probe_player"] = sb2_oe_probe_player
return sb2_oe_probe_player
