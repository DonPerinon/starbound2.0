-- interface/scripted/sb2_assault/sb2_assault_pane.lua
-- Panel utoku na stanicu (docs/station-assault.md 7.1-7.4): karta utoku z terminalu (nahlad, zoldnieri,
-- Zautocit s dvojitym potvrdenim vojny), pocas boja HUD (odpocet, vlna, drzanie bodu, Pripojit sa, Odletiet,
-- Ustup s dvojitym klikom) a okupacie (posadka). Otvara ho tlacidlo terminalu sb2_market (mod card) alebo player
-- script pri zaciatku odpoctu (mod hud).
-- Performance: jedna sprava na akciu, HUD raz za sekundu (lokalna sprava vlastnemu hracovi)
-- Lua 5.1 striktne.
require("/scripts/sb2_util.lua")
require("/scripts/sb2_config.lua")
require("/scripts/sb2_i18n.lua")
require("/scripts/sb2_host_protocol.lua")
require("/scripts/sb2_company_view.lua")
require("/scripts/sb2_assault_view.lua")
require("/scripts/sb2_assault_player.lua")

local M = sb2_host_protocol.UMSG
local mode = "card"
local preview, status_reply, hud = nil, nil, nil
local pending = {}
local mercs = 0
local armed = nil   -- "war" | "retreat" (druhy klik potvrdi)
local status_text = ""
local hud_acc, op_n = 0, 0
local garrison_level = nil
local merc_max, garrison_max = 4, 3   -- z sb2_assault.config (cost.merc_max, occupation.garrison_max) v init

local function T(key, ...) return sb2_i18n.t(key, ...) end
local px = sb2_company_view.px

local function _worldId() local ok, w = pcall(player.worldId) return ok and w or nil end

local function _captions()
  if type(pane.setTitle) == "function" then pane.setTitle(T("assault.title"), "") end
  widget.setText("attackButton", T(armed == "war" and "assault.button.confirmWar" or "assault.button.attack"))
  widget.setText("joinButton", T("assault.button.join"))
  widget.setText("leaveButton", T("assault.button.leave"))
  widget.setText("retreatButton", T(armed == "retreat" and "assault.button.confirmRetreat" or "assault.button.retreat"))
  widget.setText("garrisonButton", T("assault.button.garrison", tostring(garrison_level or 0)))
  widget.setText("mercMinus", "-")
  widget.setText("mercPlus", "+" .. tostring(mercs))
  widget.setText("refreshButton", T("assault.button.refresh"))
  widget.setVisible("attackButton", mode == "card")
  widget.setVisible("mercMinus", mode == "card")
  widget.setVisible("mercPlus", mode == "card")
end

local function _render()
  _captions()
  local lines
  if mode == "hud" then
    lines = sb2_assault_view.hud(T, hud)
  else
    lines = sb2_assault_view.card(T, preview, px)
  end
  for _, l in ipairs(sb2_assault_view.occupations(T, status_reply, px)) do lines[#lines + 1] = l end
  widget.setText("bodyLabel", table.concat(lines, "\n"))
  widget.setText("statusLabel", status_text)
end

local function _send(kind, msg, args)
  if type(universe) ~= "table" or type(universe.sendServerUniverseMessage) ~= "function" then
    status_text = T("assault.error.unavailable")
    return
  end
  args.v, args.uuid = 1, player.uniqueId()
  local ok, p = pcall(universe.sendServerUniverseMessage, msg, args)
  if ok then pending[#pending + 1] = { kind = kind, p = p } else status_text = T("assault.error.unavailable") end
end

local function _opId()
  op_n = op_n + 1
  return tostring(player.uniqueId()) .. ":" .. tostring(os.time()) .. ":" .. op_n
end

function refresh()
  if mode == "card" then _send("preview", M.assaultPreview, { world_id = _worldId(), mercs = mercs }) end
  _send("status", M.assaultStatus, { world_id = _worldId() })
end

function mercMinus() mercs = math.max(0, mercs - 1) armed = nil refresh() end
function mercPlus() mercs = math.min(merc_max, mercs + 1) armed = nil refresh() end

function attack()
  if preview == nil or preview.ok ~= true then return end
  if not preview.start_ok then status_text = T("assault.status.cannot") _render() return end
  if preview.war_declaration and armed ~= "war" then
    armed = "war"
    status_text = T("assault.status.confirmWar")
    _render()
    return
  end
  _send("start", M.assaultStart, { op_id = _opId(), world_id = _worldId(), mercs = mercs, preview_seq = preview.seq,
    confirm_war = armed == "war" })
  armed = nil
end

function join()
  local a = (status_reply and status_reply.active) or (preview and preview.active)
  _send("checkin", M.assaultCheckin, { assault_id = a and a.id or nil })
end

function leave()
  pcall(player.warp, "OwnShip", "beam")
  pane.dismiss()
end

function retreat()
  local a = status_reply and status_reply.active
  if a == nil then return end
  if armed ~= "retreat" then
    armed = "retreat"
    status_text = T("assault.status.confirmRetreat")
    _render()
    return
  end
  armed = nil
  _send("retreat", M.assaultRetreat, { op_id = _opId(), assault_id = a.id })
end

function garrison()
  if status_reply == nil or status_reply.occupations == nil or status_reply.occupations[1] == nil then
    status_text = T("assault.occ.none")
    _render()
    return
  end
  local sid = preview and preview.ok and preview.station and preview.station.id or nil
  local here = nil
  for _, o in ipairs(status_reply.occupations) do if o.station_id == sid then here = o end end
  here = here or status_reply.occupations[1]
  garrison_level = ((here.garrison or 0) + 1) % (garrison_max + 1)
  _send("garrison", M.assaultGarrison, { station_id = here.station_id, level = garrison_level })
end

-- Internal: odpoved universe hosta
local function _handle(kind, r)
  if type(r) ~= "table" then status_text = T("assault.error.unavailable") return end
  if kind == "preview" then
    preview = r
  elseif kind == "status" then
    status_reply = r
  elseif kind == "start" then
    if r.ok then
      status_text = T("assault.status.started", tostring(r.assault_id))
      mode = "hud"
    else
      if r.reason == "odds_changed" and type(r.preview) == "table" then preview = r.preview end
      status_text = T("assault.error." .. tostring(r.reason), tostring(r.pre or r.detail or ""))
    end
  elseif kind == "checkin" then
    status_text = r.ok and T("assault.status.joined") or T("assault.error." .. tostring(r.reason), "")
  elseif kind == "retreat" then
    status_text = r.ok and T("assault.status.retreated") or T("assault.error." .. tostring(r.reason), "")
  elseif kind == "garrison" then
    status_text = r.ok and T("assault.status.garrison", tostring(r.level), px(r.px_per_day)) or T("assault.error." .. tostring(r.reason), "")
  end
  if kind ~= "preview" and kind ~= "status" then refresh() end
end

function init()
  sb2_i18n.load(sb2_i18n.resolveLanguage(nil))
  local okc, acfg = pcall(sb2_config.load, "/configs/sb2_assault.config")
  if okc and type(acfg) == "table" then
    merc_max = tonumber(acfg.cost and acfg.cost.merc_max) or merc_max
    garrison_max = tonumber(acfg.occupation and acfg.occupation.garrison_max) or garrison_max
  else
    sb.logWarn("%s", "[SB2_ASSAULT] pane: config not loaded, default limits: " .. tostring(acfg))
  end
  mode = config.getParameter("sb2Mode") or "card"
  _render()
  refresh()
end

function update(dt)
  hud_acc = hud_acc + (dt or 0)
  if hud_acc >= 1 then
    hud_acc = 0
    local ok, p = pcall(world.sendEntityMessage, player.id(), sb2_assault_player.HUD_GET)
    if ok and p ~= nil then pending[#pending + 1] = { kind = "hud", p = p } end
  end
  local keep, changed = {}, false
  local done = {}
  for _, e in ipairs(pending) do
    if e.p:finished() then done[#done + 1] = e else keep[#keep + 1] = e end
  end
  pending = keep
  for _, e in ipairs(done) do
    changed = true
    local r = e.p:succeeded() and e.p:result() or nil
    if e.kind == "hud" then
      if type(r) == "table" then hud = r end
      if hud ~= nil and mode == "card" and (hud.phase == "countdown" or hud.phase == "running") then mode = "hud" end
    else
      local ok, err = pcall(_handle, e.kind, r)
      if not ok then sb.logError("%s", "[SB2_ASSAULT] pane: " .. tostring(err)) end
    end
  end
  if changed then
    local ok, err = pcall(_render)
    if not ok then sb.logError("%s", "[SB2_ASSAULT] pane render: " .. tostring(err)) end
  end
end
