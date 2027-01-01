-- mod/scripts/sb2_assault_player.lua
-- Player script utoku na stanicu (genericScriptContexts sb2_assault, docs/station-assault.md 7.2): prijima HUD
-- directora (sb2.asl.hud), pri zaciatku odpoctu raz otvori panel boja, odpoveda panelu (sb2.asl.hudGet),
-- pri vyhosteni (sb2.asl.expel) po case teleportuje na vlastnu lod a pamata si miesto prichodu na svet (dok
-- pre prieskum bojiska, sb2.asl.arrival).
-- Performance: update = dve porovnania, kym nebezi vyhostenie
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local sb2_assault_player = {}

sb2_assault_player.HUD_MESSAGE = "sb2.asl.hud"
sb2_assault_player.HUD_GET = "sb2.asl.hudGet"
sb2_assault_player.EXPEL_MESSAGE = "sb2.asl.expel"
sb2_assault_player.ARRIVAL_MESSAGE = "sb2.asl.arrival"
sb2_assault_player.PANE = "/interface/scripted/sb2_assault/sb2_assault_pane.config"
sb2_assault_player.AUTO_OPEN = { countdown = true, briefing = true, running = true }

local hud, opened_for, expel, arrival = nil, nil, nil, nil

-- Internal: panel boja (ScriptPane), mod hud
local function _openPane(h)
  local ok, err = pcall(function()
    local cfg = root.assetJson(sb2_assault_player.PANE)
    cfg.sb2Mode = "hud"
    cfg.sb2AssaultId = h.assault_id
    if type(player.interact) ~= "function" then error("player.interact is not available on this engine") end
    player.interact("ScriptPane", cfg, player.id())
  end)
  if not ok then sb.logWarn("%s", "[SB2_ASSAULT] cannot open the battle panel: " .. tostring(err)) end
end

-- Public API (stable): spracovanie HUD spravy (testovatelne bez enginu cez open)
function sb2_assault_player.onHud(h, open)
  if type(h) ~= "table" then return false end
  hud = h
  if opened_for ~= h.assault_id and sb2_assault_player.AUTO_OPEN[h.phase] then
    opened_for = h.assault_id
    open(h)
    return true
  end
  return false
end

-- Public API (stable): posledny HUD
function sb2_assault_player.lastHud() return hud end

-- Engine callback
function init()
  message.setHandler(sb2_assault_player.HUD_MESSAGE, function(_, _, h) sb2_assault_player.onHud(h, _openPane) return true end)
  message.setHandler(sb2_assault_player.HUD_GET, function() return hud end)
  message.setHandler(sb2_assault_player.EXPEL_MESSAGE, function(_, _, args)
    if type(args) ~= "table" then return false end
    expel = { left = tonumber(args.seconds) or 30, world = player.worldId() }
    pcall(player.radioMessage, { messageId = "sb2_asl_expel", unique = false,
      text = sb2_assault_player.expelText(expel.left) })
    return true
  end)
  message.setHandler(sb2_assault_player.ARRIVAL_MESSAGE, function() return arrival end)
end

-- Internal: text vyhostenia (i18n, bez nacitania ak chyba modul)
function sb2_assault_player.expelText(seconds)
  local ok, t = pcall(function()
    require("/scripts/sb2_i18n.lua")
    sb2_i18n.load(sb2_i18n.resolveLanguage(nil))
    return sb2_i18n.t("assault.expel.radio", tostring(math.ceil(seconds)))
  end)
  return ok and t or ("Leave the station: " .. tostring(math.ceil(seconds)) .. " s")
end

-- Engine callback
function update(dt)
  if arrival == nil then
    local okp, pos = pcall(entity.position)
    if okp and type(pos) == "table" then arrival = { world = player.worldId(), pos = pos } end
  end
  if expel ~= nil then
    expel.left = expel.left - (dt or 0)
    if expel.left <= 0 then
      local here = player.worldId() == expel.world
      expel = nil
      if here then pcall(player.warp, "OwnShip", "beam") end
    end
  end
end

_G["sb2_assault_player"] = sb2_assault_player
return sb2_assault_player
