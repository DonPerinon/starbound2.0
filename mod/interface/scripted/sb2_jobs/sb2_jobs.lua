-- mod/interface/scripted/sb2_jobs/sb2_jobs.lua
-- ScriptPane "Nastenka zakaziek" (docs/quests-bosses-arenas.md 3.1.2): od obchodnika (fork F15, tlacidlo
-- "Zakazky (N)"; stanicu povie obchodnik cez pane.sourceEntity()) a od uradnika frakcie (sb2_presence_desk,
-- parameter `sb2_job_context`). Zoznam, detail a akcie su spolocne so zalozkou terminalu (sb2_job_panel).
-- Performance: update() iba polluje RpcPromise a krok panelu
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
require("/scripts/sb2_job_panel.lua")

local STATION_MESSAGE = "sb2.merchant.station"  -- rovnaky text ako sb2_merchant_glue.STATION_MESSAGE
local STATUS_WIDTH = 96

local ui, T, panel = nil, nil, nil
local station_id = nil
local station_promise = nil

local function log(msg) sb.logInfo((("[SB2_JOBS] pane: " .. tostring(msg)):gsub("%%", "%%%%"))) end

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

local function setStation(id)
  station_id = id
  if type(pane.setTitle) == "function" then
    pcall(pane.setTitle, T("job.pane.title"), sb2_eventlog_view.truncate(id, ui.subtitleStationWidth))
  end
  panel:request()
end

function init()
  sb2_fu_check.assertPresent() -- tvrda zavislost na FU, viz sb2_fu_check.lua
  ui = config.getParameter("sb2")
  sb2_util.require(type(ui) == "table", "sb2_jobs: missing 'sb2' section in pane config")
  T = sb2_i18n.t
  sb2_i18n.load(nil)
  local context = config.getParameter("sb2_job_context")
  context = type(context) == "table" and context or nil
  local cok, client = pcall(function()
    return sb2_contract_client.new(sb2_contract_client.engineEnv(sb2_contract_config.load()))
  end)
  if not cok then log("contract hand-in disabled: " .. tostring(client)); client = nil end
  local faction_labels = sb2_i18n.section("faction")
  panel = sb2_job_panel.new(sb2_job_panel.engineEnv({ T = T, ui = ui, metrics = sb2_market_view.newMetrics(ui.textMetrics),
    items = sb2_contract_panel.newItemCatalog(ui, log), client = client, giver = context and "official" or "merchant",
    faction = context and context.faction or nil,
    set_text = setText, set_empty = setEmpty, log = log, is_active = function() return true end,
    station_id = function() return station_id end,
    faction_name = function(id) return faction_labels[id] or tostring(id) end }))
  if type(pane.setTitle) == "function" then pcall(pane.setTitle, T("job.pane.title"), "") end
  setText("refreshButton", T("market.refresh"))
  setText("formulaLabel", T("job.note"))
  setText("conDetail", "")
  setText("conFilter", T("job.filter.all"))
  pcall(widget.setVisible, "conHandIn", false)
  setEmpty(T("market.loading"))
  if context ~= nil and type(context.station_id) == "string" then
    setStation(context.station_id)
  else
    station_promise = world.sendEntityMessage(pane.sourceEntity(), STATION_MESSAGE)
  end
end

function update(dt)
  panel:step(dt)
  if station_promise == nil or not station_promise:finished() then return end
  local p = station_promise
  station_promise = nil
  local reply = p:succeeded() and p:result() or nil
  if type(reply) ~= "table" or reply.ok ~= true or type(reply.station_id) ~= "string" then
    log("merchant did not say which station this is")
    return fail("job.error.unavailable")
  end
  setStation(reply.station_id)
end

-- PUBLIC CALLBACKS (widget callbacks z pane configu)
function conSelected() panel:select() end
function conHandIn() panel:handIn() end
function conFilter() panel:cycleFilter() end

function refresh()
  if station_id ~= nil then panel:request() end
end
