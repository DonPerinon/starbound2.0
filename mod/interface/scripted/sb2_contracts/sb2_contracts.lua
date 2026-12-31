-- mod/interface/scripted/sb2_contracts/sb2_contracts.lua
-- ScriptPane "Zmluvy" otvoreny tlacidlom v okne obchodnika (fork F15, docs/delivery-contracts.md 4.1).
-- Zmluvy stanice tohto sveta + odovzdanie; zoznam a odovzdanie su spolocne so zalozkou terminalu
-- (sb2_contract_panel, sb2_contract_client). Stanicu povie obchodnik (pane.sourceEntity()).
-- Performance: update() iba polluje RpcPromise a krok odovzdania
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

require("/scripts/sb2_util.lua")
require("/scripts/sb2_config.lua")
require("/scripts/sb2_market_view.lua")
require("/scripts/sb2_i18n.lua")
require("/scripts/sb2_fu_check.lua")
require("/scripts/sb2_host_protocol.lua")
require("/scripts/sb2_eventlog_view.lua")
require("/scripts/sb2_contract_config.lua")
require("/scripts/sb2_contract_view.lua")
require("/scripts/sb2_contract_client.lua")
require("/scripts/sb2_contract_panel.lua")

local STATION_MESSAGE = "sb2.merchant.station"  -- rovnaky text ako sb2_merchant_glue.STATION_MESSAGE
local STATUS_WIDTH = 96

local ui, T, panel = nil, nil, nil
local station_id = nil
local pending, pending_kind = nil, nil
local refresh_queued = false

local function log(msg) sb.logInfo((("[SB2_CONTRACTS] pane: " .. tostring(msg)):gsub("%%", "%%%%"))) end

local function setText(name, text)
  if name == "statusLabel" and type(text) == "string" then text = sb2_eventlog_view.truncate(text, STATUS_WIDTH) end
  local ok, err = pcall(widget.setText, name, text)
  if not ok then log("setText " .. name .. " failed: " .. tostring(err)) end
end

-- Internal: text = poznamka namiesto prazdneho listu, nil = list ma riadky
local function setEmpty(text)
  setText("conEmpty", text or "")
  pcall(widget.setVisible, "conArea", text == nil)
  pcall(widget.setVisible, "conEmpty", text ~= nil)
end

local function fail(key)
  panel:onReply({ ok = false, error = key })
  panel:render()
end

local function requestContracts()
  local ok, promise = false, nil
  if type(universe) == "table" and type(universe.sendServerUniverseMessage) == "function" then
    ok, promise = pcall(universe.sendServerUniverseMessage, sb2_host_protocol.UMSG.contracts,
      { uuid = type(player.uniqueId) == "function" and player.uniqueId() or nil })
  end
  if not ok or promise == nil then return fail("contract.error.unavailable") end
  pending, pending_kind = promise, "contracts"
  setText("statusLabel", T("market.loading"))
end

local function requestStation()
  pending, pending_kind = world.sendEntityMessage(pane.sourceEntity(), STATION_MESSAGE), "station"
end

local function onStation(reply)
  if type(reply) ~= "table" or reply.ok ~= true or type(reply.station_id) ~= "string" then
    log("merchant did not say which station this is")
    return fail("contract.error.unavailable")
  end
  station_id = reply.station_id
  if type(pane.setTitle) == "function" then
    pcall(pane.setTitle, T("merchant.contracts_button"),
      sb2_eventlog_view.truncate(station_id, ui.subtitleStationWidth))
  end
  requestContracts()
end

function init()
  sb2_fu_check.assertPresent() -- tvrda zavislost na FU, viz sb2_fu_check.lua
  ui = config.getParameter("sb2")
  sb2_util.require(type(ui) == "table", "sb2_contracts: missing 'sb2' section in pane config")
  T = sb2_i18n.t
  sb2_i18n.load(nil)
  local cok, client = pcall(function()
    return sb2_contract_client.new(sb2_contract_client.engineEnv(sb2_contract_config.load()))
  end)
  if not cok then log("contract hand-in disabled: " .. tostring(client)); client = nil end
  local faction_labels = sb2_i18n.section("faction")
  panel = sb2_contract_panel.new({ T = T, ui = ui, metrics = sb2_market_view.newMetrics(ui.textMetrics),
    items = sb2_contract_panel.newItemCatalog(ui, log), client = client, only_station = true,
    set_text = setText, set_empty = setEmpty, log = log, is_active = function() return true end,
    station_id = function() return station_id end,
    faction_name = function(id) return faction_labels[id] or tostring(id) end })
  if type(pane.setTitle) == "function" then pcall(pane.setTitle, T("merchant.contracts_button"), "") end
  setText("refreshButton", T("market.refresh"))
  setText("formulaLabel", T("contract.note"))
  setText("conDetail", "")
  pcall(widget.setVisible, "conHandIn", false)
  setEmpty(T("market.loading"))
  requestStation()
end

function update(dt)
  if panel:step(dt) then refresh_queued = true end
  if pending == nil then
    if refresh_queued then
      refresh_queued = false
      requestContracts()
    end
    return
  end
  if not pending:finished() then return end
  local promise, kind = pending, pending_kind
  pending, pending_kind = nil, nil
  if not promise:succeeded() then
    log(kind .. " request failed: " .. tostring(promise:error()))
    return fail("contract.error.unavailable")
  end
  if kind == "station" then return onStation(promise:result()) end
  panel:onReply(promise:result())
  panel:render()
end

-- PUBLIC CALLBACKS (widget callbacks z pane configu)
function conSelected() panel:select() end
function conHandIn() panel:handIn() end

function refresh()
  if pending ~= nil then return end
  if station_id == nil then return requestStation() end
  requestContracts()
end
