-- mod/scripts/sb2_commands.lua
-- Chat prikaz `/sb2` (docs/diagnostics.md). OpenStarbound nacita skripty z universe_server.config
-- `commandProcessorScripts` do Lua kontextu command processora a pre kazdy prikaz, ktory engine nepozna,
-- zavola globalnu funkciu command(name, connectionId, args) (args = tokeny). Skripty v tom kontexte zdielaju
-- globaly, preto predchadzajuci `command` (OpenStarbound servercommands.lua, ine mody) zretazime.
-- Smerovanie (sb2_diag.ROUTE): help/lang tu, status/day/export lokalnou spravou universe hostu
-- (sb2.universe.diag, odpoved je promise so stringom), station/price/trades spravou svetu hraca
-- (sb2.world.diag, sb2_world_diag). Admin podprikazy overi CommandProcessor.adminCheck.
-- Jazyk odpovede: /sb2 lang <kod> per hrac (uuid) na dobu behu servera, inak default jazyk.
-- Used by: OpenStarbound CommandProcessor (mod/universe_server.config.patch)
-- Performance: iba pri prikaze; ziadny update
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_diag = sb2_load("sb2_diag")
local sb2_i18n = sb2_load("sb2_i18n")
local sb2_host_protocol = sb2_load("sb2_host_protocol")

local sb2_commands = {}

local languages = {}  -- uuid (alebo "conn:<id>") -> jazyk odpovedi /sb2

-- Internal
local function _who(env, connection_id)
  local uuid = env.uuid(connection_id)
  if type(uuid) == "string" and uuid ~= "" then return uuid end
  return "conn:" .. tostring(connection_id)
end

-- Public API (stable)
-- Vybavi `/sb2 ...`. env = { is_admin(cid) -> bool, uuid(cid) -> string|nil, name(cid) -> string|nil (volitelne),
-- client_world(cid) -> string|nil,
-- send_universe(name, payload) -> promise, send_world(world_id, name, payload) -> promise }.
-- Vrati string (hotova odpoved) alebo promise (engine pocka na string od universe hostu / sveta).
function sb2_commands.handle(env, connection_id, args)
  local who = _who(env, connection_id)
  local lang = languages[who]
  sb2_i18n.load(lang)
  local T = sb2_i18n.t
  local req, err, param = sb2_diag.parse(args)
  if req == nil then return T(err, param) end
  local route = req.route or sb2_diag.ROUTE[req.sub]
  if req.sub == "help" then return sb2_diag.help(T, env.is_admin(connection_id)) end
  if req.sub == "lang" then
    if req.lang == nil or not sb2_i18n.isSupported(req.lang) then
      return T("diag.lang.usage", table.concat(sb2_i18n.languages(), "|"))
    end
    languages[who] = req.lang
    sb2_i18n.load(req.lang)
    return sb2_i18n.t("diag.lang.set")
  end
  if sb2_diag.ADMIN[req.sub] and not env.is_admin(connection_id) then return T("diag.error.notAdmin", req.sub) end
  if req.sub == "power" or req.sub == "assault" or req.sub == "sectors" then
    -- mocnost hracov (P1) a utok (A0): clen firmy alebo admin (testovacie prikazy); prava overi universe host
    return env.send_universe(sb2_host_protocol.LOCAL_UMSG.diag, { sub = req.sub, lang = sb2_i18n.getLanguage(),
      admin = env.is_admin(connection_id) == true, uuid = env.uuid(connection_id), words = req.words,
      world = (req.sub == "assault" or req.sub == "sectors") and env.client_world(connection_id) or nil,
      name = type(env.name) == "function" and env.name(connection_id) or nil })  -- meno do dennika mocnosti
  end
  if route == "universe" then
    return env.send_universe(sb2_host_protocol.LOCAL_UMSG.diag,
      { sub = req.sub, lang = sb2_i18n.getLanguage(), admin = sb2_diag.ADMIN[req.sub] == true, words = req.words })
  end
  local world_id = env.client_world(connection_id)
  if type(world_id) ~= "string" or world_id == "" or world_id == "Nowhere" then return T("diag.error.noWorld") end
  return env.send_world(world_id, sb2_host_protocol.WMSG.diag,
    { sub = req.sub, item = req.item, n = req.n, action = req.action, mode = req.mode, probe = req.probe, opt = req.opt,
      player = env.uuid(connection_id), lang = sb2_i18n.getLanguage() })
end

-- Internal: engine env v kontexte command processora (OpenStarbound)
local function engineEnv()
  return {
    is_admin = function(cid)
      if type(CommandProcessor) == "table" and type(CommandProcessor.adminCheck) == "function" then
        return CommandProcessor.adminCheck(cid, "use /sb2 admin commands") == nil
      end
      return cid == 0 or universe.isAdmin(cid)
    end,
    uuid = function(cid) if cid == 0 then return nil end local u = universe.uuidForClient(cid); return u end,
    name = function(cid)
      if cid == 0 or type(universe.clientNick) ~= "function" then return nil end
      local n = universe.clientNick(cid)
      return type(n) == "string" and n or nil
    end,
    client_world = function(cid) if cid == 0 then return nil end local w = universe.clientWorld(cid); return w end,
    send_universe = function(name, payload) local p = universe.sendOwnUniverseMessage(name, payload); return p end,
    send_world = function(world_id, name, payload) local p = universe.sendWorldMessage(world_id, name, payload); return p end,
  }
end

-- Engine hook: zretazenie s predchadzajucim `command` (ten ma prednost pre svoje prikazy)
local previous_command = type(command) == "function" and command or nil
function command(name, connection_id, args)
  if type(name) == "string" and string.lower(name) == sb2_diag.COMMAND then
    local ok, reply = pcall(sb2_commands.handle, engineEnv(), connection_id, args)
    if not ok then
      sb.logError("[SB2_DIAG] /sb2 failed: %s", tostring(reply))
      return "sb2 diag error: " .. tostring(reply)
    end
    return reply
  end
  if previous_command ~= nil then return previous_command(name, connection_id, args) end
  return nil
end

-- Internal: pre testy (zabudne jazyky hracov)
function sb2_commands.reset() languages = {} end

_G["sb2_commands"] = sb2_commands
return sb2_commands
