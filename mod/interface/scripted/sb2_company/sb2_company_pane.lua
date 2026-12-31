-- mod/interface/scripted/sb2_company/sb2_company_pane.lua
-- ScriptPane "Firma" (docs/trading-company.md 11), otvara ho tlacidlo v termináli sb2_market. Obsah sklada
-- sb2_company_view, pohyb pixelov robi sb2_company_client; vsetko ostatne su priame spravy hostovi.
-- Performance: update() polluje jeden RpcPromise a krok outboxu
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

require("/scripts/sb2_util.lua")
require("/scripts/sb2_config.lua")
require("/scripts/sb2_i18n.lua")
require("/scripts/sb2_fu_check.lua")
require("/scripts/sb2_host_protocol.lua")
require("/scripts/sb2_company.lua")
require("/scripts/sb2_company_client.lua")
require("/scripts/sb2_company_view.lua")

local T = nil
local cfg, client = nil, nil
local reply = nil                 -- posledna odpoved companyStatus
local pending, pending_kind = nil, nil
local screen = nil
local selected = nil              -- id vybraneho riadku
local confirm = nil               -- tlacidlo cakajuce na druhe stlacenie
local note = nil                  -- posledna sprava v patke
local ui = { view = "money", emblem = nil, color = nil, is_admin = false, ledger = nil }
local emblem_i, color_i = 1, 1
local BUTTONS = 8

local function log(msg) sb.logInfo((("[SB2_COMPANY] pane: " .. tostring(msg)):gsub("%%", "%%%%"))) end

local function who()
  local uuid = player.uniqueId()
  local ok, name = pcall(world.entityName, player.id())
  return { uuid = uuid, name = ok and name or "?" }
end

local function status(text)
  note = text
  widget.setText("statusLabel", text or "")
end

local function errorText(reason)
  local key = "company.error." .. tostring(reason)
  local text = T(key)
  if text == key then return T("company.error.generic", tostring(reason)) end
  return text
end

local function send(kind, msg, args)
  args = args or {}
  args.v, args.player = 1, who()
  if type(universe) ~= "table" or type(universe.sendServerUniverseMessage) ~= "function" then
    status(errorText("unavailable"))
    return false
  end
  pending = universe.sendServerUniverseMessage(msg, args)
  pending_kind = kind
  return true
end

local function requestStatus() send("status", sb2_host_protocol.UMSG.companyStatus, {}) end

local function requestLedger(before)
  send("ledger", sb2_host_protocol.UMSG.companyLedger, { before = before, limit = 50 })
  ui.ledger = { before = before, entries = {} }
end

local function render()
  for i = 1, BUTTONS do pcall(widget.setVisible, "b" .. i, false) end
  for _, name in ipairs({ "viewMoney", "viewMembers", "viewSettings", "viewLedger" }) do
    pcall(widget.setVisible, name, false)
  end
  widget.clearListItems("rowArea.rowList")
  if reply == nil then
    widget.setText("bodyLabel", T("market.loading"))
    return
  end
  ui.pending = client and client:pendingCount() or 0
  ui.seen_alert = client and client:seenAlert() or 0
  screen = sb2_company_view.screen(T, reply, ui)
  widget.setText("bodyLabel", table.concat(screen.body, "\n"))
  widget.setText("detailLabel", screen.detail)
  widget.setText("emptyLabel", #screen.rows == 0 and screen.empty or "")
  local still = false
  for _, row in ipairs(screen.rows) do
    local base = "rowArea.rowList." .. widget.addListItem("rowArea.rowList")
    widget.setText(base .. ".text", row.text)
    widget.setData(base, row.id)
    if row.id == selected then
      still = true
      widget.setListSelected("rowArea.rowList", base:match("[^%.]+$"))
    end
  end
  if not still then selected = nil end
  for i = 1, math.min(#screen.buttons, BUTTONS) do
    local b = screen.buttons[i]
    widget.setVisible("b" .. i, true)
    widget.setText("b" .. i, confirm == b.id and T("company.button.confirm") or b.label)
  end
  if screen.tabs then
    for _, name in ipairs({ "viewMoney", "viewMembers", "viewSettings", "viewLedger" }) do widget.setVisible(name, true) end
  end
  if client ~= nil and reply.company ~= nil and reply.company.alert ~= nil and ui.view == "money" and screen.tabs then
    client:markAlert(reply.company.alert.seq)
  end
end

local function show(view)
  ui.view, selected, confirm = view, nil, nil
  if view == "ledger" then
    requestLedger(nil)
    render()
  else
    render()
    requestStatus()
  end
end

function viewMoney() show("money") end
function viewMembers() show("members") end
function viewSettings() show("settings") end
function viewLedger() show("ledger") end
function refresh() show(ui.view) end

function rowSelected()
  local item = widget.getListSelected("rowArea.rowList")
  if item == nil then return end
  local id = widget.getData("rowArea.rowList." .. item)
  if id ~= selected then selected, confirm = id, nil end
end

local function amount()
  return sb2_company_view.parseAmount(widget.getText("amountBox"))
end
local function text() return widget.getText("textBox") end

local function selectedOf(prefix)
  if selected ~= nil and selected:sub(1, #prefix) == prefix then return selected:sub(#prefix + 1) end
  return nil
end

local function op(msg, args) send("op", sb2_host_protocol.UMSG[msg], args) end
local function opId() return client.env.make_id(player.uniqueId()) end

local function money(kind, account)
  local n = amount()
  if n == nil or n < 1 then return status(errorText("bad_amount")) end
  local ok, why
  if kind == "deposit" then ok, why = client:deposit(account, n, who(), reply) else ok, why = client:withdraw(account, n, who(), reply) end
  status(ok and T("company.sent") or errorText(why))
  render()
end

local function transfer(from, to)
  local n = amount()
  if n == nil or n < 1 then return status(errorText("bad_amount")) end
  op("companyTransfer", { op_id = opId(), from = from, to = to, amount = n })
end

-- Nebezpecne akcie sa potvrdzuju druhym stlacenim
local CONFIRM = { leave = true, kick = true, dissolve = true, adjust = true }

local ACTIONS = {
  create = function() op("companyCreate", { name = text(), emblem = ui.emblem, color = ui.color }) end,
  emblem = function()
    emblem_i = emblem_i % #cfg.emblems + 1
    ui.emblem = cfg.emblems[emblem_i]
    render()
  end,
  color = function()
    color_i = color_i % #cfg.colors + 1
    ui.color = cfg.colors[color_i]
    render()
  end,
  look = function() op("companySettings", { emblem = ui.emblem, color = ui.color }) end,
  join = function() op("companyJoin", { invite_id = selectedOf("invite:") or (reply.invites[1] or {}).id }) end,
  decline = function() op("companyDecline", { invite_id = selectedOf("invite:") or (reply.invites[1] or {}).id }) end,
  wake = function() op("companyWake", {}) end,
  claim = function() op("companyClaimFounder", {}) end,
  dep_pool = function() money("deposit", "pool") end,
  dep_mine = function() money("deposit", "mine") end,
  wd_pool = function() money("withdraw", "pool") end,
  wd_mine = function()
    -- bez zadanej sumy: cely podúcet (odchadzajuci clen)
    if amount() == nil and reply.me.sub > 0 then widget.setText("amountBox", string.format("%.0f", reply.me.sub)) end
    money("withdraw", "mine")
  end,
  to_mine = function() transfer("pool", "mine") end,
  to_pool = function() transfer("mine", "pool") end,
  admin_grant = function() op("companyAdmin", { op_id = opId(), amount = 10000, uuids = { player.uniqueId() } }) end,
  invite = function()
    local uuid = selectedOf("player:")
    if uuid == nil then return status(T("company.pick.player")) end
    op("companyInvite", { target = uuid })
  end,
  give = function()
    local uuid = selectedOf("member:")
    if uuid == nil or uuid == reply.me.uuid then return status(T("company.pick.member")) end
    transfer("mine", "m:" .. uuid)
  end,
  kick = function()
    local uuid = selectedOf("member:")
    if uuid == nil then return status(T("company.pick.member")) end
    op("companyKick", { uuid = uuid, why = text() })
  end,
  leave = function() op("companyLeave", {}) end,
  tithe = function()
    local n = amount()
    if n == nil then return status(errorText("bad_tithe")) end
    op("companySettings", { tithe_pct = n / 100 })
  end,
  limit = function()
    local n = amount()
    if n == nil then return status(errorText("bad_amount")) end
    op("companySettings", { pool_daily_limit = n })
  end,
  rename = function() op("companySettings", { name = text() }) end,
  adjust = function()
    local account, n = selectedOf("account:"), amount()
    if account == nil then return status(T("company.pick.account")) end
    if n == nil or n == 0 then return status(errorText("bad_amount")) end
    op("companyAdjust", { op_id = opId(), account = account, amount = n, why = text() })
  end,
  dissolve = function() op("companyDissolve", {}) end,
  older = function()
    local e = ui.ledger.entries
    if #e > 0 then requestLedger(e[#e].n); render() end
  end,
  newest = function() requestLedger(nil); render() end,
}

local function press(i)
  if reply == nil or screen == nil or pending ~= nil or client == nil then return end
  local b = screen.buttons[i]
  if b == nil then return end
  if CONFIRM[b.id] and confirm ~= b.id then
    confirm = b.id
    return render()
  end
  confirm = nil
  local ok, err = pcall(ACTIONS[b.id])
  if not ok then
    log("action " .. b.id .. " failed: " .. tostring(err))
    status(errorText("generic"))
  end
end

function b1() press(1) end
function b2() press(2) end
function b3() press(3) end
function b4() press(4) end
function b5() press(5) end
function b6() press(6) end
function b7() press(7) end
function b8() press(8) end

function init()
  sb2_fu_check.assertPresent()
  T = sb2_i18n.t
  sb2_i18n.load(nil)
  if type(pane.setTitle) == "function" then pane.setTitle(T("company.title"), "") end
  for name, key in pairs({ viewMoney = "company.view.money", viewMembers = "company.view.members",
    viewSettings = "company.view.settings", viewLedger = "company.view.ledger", refresh = "company.button.refresh",
    amountLabel = "company.input.amount", textLabel = "company.input.text" }) do
    widget.setText(name, T(key))
  end
  local ok, err = pcall(function()
    cfg = sb2_company.loadConfig()
    client = sb2_company_client.new(sb2_company_client.engineEnv(cfg))
  end)
  if not ok then
    log("disabled: " .. tostring(err))
    widget.setText("bodyLabel", errorText("disabled"))
    return
  end
  ui.emblem, ui.color = cfg.emblems[1], cfg.colors[1]
  local aok, a = pcall(function() return player.isAdmin() end)
  ui.is_admin = aok and a == true
  render()
  requestStatus()
end

local function onStatus(r)
  if r.ok ~= true then
    reply = nil
    widget.setText("bodyLabel", errorText(r.reason))
    return
  end
  reply = r
  render()
end

function update(dt)
  if client == nil then return end
  local ok, ev = pcall(client.step, client, dt)
  if not ok then
    log("outbox step failed, money operations are off for this pane: " .. tostring(ev))
    client = nil
    return
  end
  if ev ~= nil then
    if ev.type == "deposited" then status(T("company.deposited", sb2_company_view.px(ev.amount)))
    elseif ev.type == "withdrawn" then status(T("company.withdrawn", sb2_company_view.px(ev.amount)))
    elseif ev.type == "refunded" then status(T("company.refunded", sb2_company_view.px(ev.amount), errorText(ev.reason)))
    elseif ev.type == "refused" then status(errorText(ev.reason))
    elseif ev.type == "held" then status(errorText("wallet_cap"))
    elseif ev.type == "retry" then
      if ev.reason == "wrong_universe" or ev.reason == "stale" then status(errorText(ev.reason))
      else status(T("company.retry")) end
    end
    if pending == nil and ev.type ~= "retry" and ui.view ~= "ledger" then requestStatus() end
  end
  if pending == nil or not pending:finished() then return end
  local promise, kind = pending, pending_kind
  pending, pending_kind = nil, nil
  local r = promise:succeeded() and promise:result() or nil
  if type(r) ~= "table" then
    status(errorText("unavailable"))
    return
  end
  local dok, derr = pcall(function()
    if kind == "status" then
      onStatus(r)
    elseif kind == "ledger" then
      if r.ok == true then
        ui.ledger = { entries = r.entries, more = r.more, damaged = r.damaged, before = ui.ledger and ui.ledger.before }
        if reply ~= nil then render() end
      else
        status(errorText(r.reason))
      end
    else
      status(r.ok == true and T("company.done") or errorText(r.reason))
      requestStatus()
    end
  end)
  if not dok then log("reply handling failed: " .. tostring(derr)) end
end
