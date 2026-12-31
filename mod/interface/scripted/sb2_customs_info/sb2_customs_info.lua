-- interface/scripted/sb2_customs_info/sb2_customs_info.lua
-- Informacny panel colnice (docs/smuggling.md 11.1): riziko na stanici terminalu s riadkami, kontraband, co
-- hrac nesie, notorieta, zoznamy frakcii; vypinac radia a testovaci prepinac 100 % (iba admin).
-- Otvara ho tlacidlo v termináli sb2_market; station id ide v configu panelu (sb2StationId).
-- Performance: jedna sprava pri otvoreni / Refresh
-- Lua 5.1 striktne.
require("/scripts/sb2_util.lua")
require("/scripts/sb2_config.lua")
require("/scripts/sb2_i18n.lua")
require("/scripts/sb2_contraband.lua")
require("/scripts/sb2_customs_rules.lua")
require("/scripts/sb2_customs_scan.lua")
require("/scripts/sb2_customs_view.lua")
require("/scripts/sb2_customs_client.lua")
require("/scripts/sb2_host_protocol.lua")

local ccfg, scfg, scanner, env = nil, nil, nil, nil
local promise, reply = nil, nil
local page = 1
local is_admin = false

local function T(key, ...) return sb2_i18n.t(key, ...) end

local function _captions()
  if type(pane.setTitle) == "function" then pane.setTitle(T("smug.info.title"), "") end
  widget.setText("pageButton", T(page == 1 and "smug.info.page.factions" or "smug.info.page.station"))
  local radio = player.getProperty(sb2_customs_client.RADIO_PROPERTY) ~= false
  widget.setText("radioButton", T(radio and "smug.info.radio.on" or "smug.info.radio.off"))
  widget.setText("refreshButton", T("smug.info.refresh"))
  widget.setVisible("forceButton", is_admin)
  widget.setText("forceButton", T(reply and reply.force and "smug.info.force.on" or "smug.info.force.off"))
end

local function _render()
  _captions()
  if reply == nil then widget.setText("bodyLabel", T("smug.info.loading")); return end
  if reply.ok ~= true then widget.setText("bodyLabel", T("smug.error.disabled")); return end
  local lines = sb2_customs_view.info(T, reply, config.getParameter("sb2StationId"), scanner:scan(), env.item_name,
    sb2_contraband.match, function(rows) return sb2_customs_rules.fine(scfg, rows) end)
  -- strana 1 = stanica, strana 2 = notorieta a frakcie
  local split = #lines
  for i = 1, #lines do
    if lines[i] == T("smug.info.factions") then split = i - 2 end
  end
  local from, to = 1, split
  if page == 2 then from, to = split + 1, #lines end
  local out = {}
  for i = from, to do out[#out + 1] = lines[i] end
  widget.setText("bodyLabel", table.concat(out, "\n"))
end

local function _request(msg, args)
  if type(universe) ~= "table" or type(universe.sendServerUniverseMessage) ~= "function" then
    reply = { ok = false }
    _render()
    return
  end
  args.v, args.uuid = 1, player.uniqueId()
  promise = universe.sendServerUniverseMessage(msg, args)
end

function refresh()
  _request(sb2_host_protocol.UMSG.customsRisk, { station_id = config.getParameter("sb2StationId") })
end

function init()
  sb2_i18n.load(sb2_i18n.resolveLanguage(nil))
  local ok, err = pcall(function()
    ccfg, scfg = sb2_contraband.load()
    env = sb2_customs_client.engineEnv(ccfg, scfg, sb2_config.load("/configs/sb2_economy_tags.config"), T,
      function(m) sb.logInfo((m:gsub("%%", "%%%%"))) end)
    scanner = sb2_customs_scan.new({ player = env.player, item_config = env.item_config,
      candidates = sb2_contraband.candidates(ccfg, env.tags_cfg), currency_prices = ccfg.currency_prices,
      max_rows = scfg.limits.max_manifest_rows })
  end)
  if not ok then
    sb.logError((("[SB2_SMUGGLING] info pane disabled: " .. tostring(err)):gsub("%%", "%%%%")))
    widget.setText("bodyLabel", T("smug.error.disabled"))
    return
  end
  local aok, a = pcall(function() return player.isAdmin() end)
  is_admin = aok and a == true
  _render()
  refresh()
end

function update(dt)
  if promise == nil or not promise:finished() then return end
  local p = promise
  promise = nil
  local r = p:succeeded() and p:result() or nil
  if type(r) == "table" and r.ok == true and r.stations == nil then refresh(); return end  -- po admin prepinaci
  reply = type(r) == "table" and r or { ok = false }
  local ok, err = pcall(_render)
  if not ok then sb.logError((("[SB2_SMUGGLING] info pane: " .. tostring(err)):gsub("%%", "%%%%"))) end
end

function togglePage()
  page = 3 - page
  if scanner ~= nil then _render() end
end

function toggleRadio()
  local on = player.getProperty(sb2_customs_client.RADIO_PROPERTY) ~= false
  player.setProperty(sb2_customs_client.RADIO_PROPERTY, not on)
  if scanner ~= nil then _render() end
end

function toggleForce()
  if not is_admin then return end
  local uuids = { player.uniqueId() }
  _request(sb2_host_protocol.UMSG.customsAdmin, { uuids = uuids, force = not (reply and reply.force) })
end
