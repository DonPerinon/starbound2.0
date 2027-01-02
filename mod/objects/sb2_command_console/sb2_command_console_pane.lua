-- objects/sb2_command_console/sb2_command_console_pane.lua
-- Klientsky ScriptPane Velitelskeho pultu (docs/player-power.md 9.5, faza P2). Zalozky Flotila (lode, oprava,
-- posadka, dostojnici, nakup), Rozkazy (typ, lode, ciel, dni, nahlad sanci s dovodmi, vydanie, zrusenie) a
-- Hlasenia. Stav drzi universe host (sb2.universe.fleet* / order*); panel iba zobrazuje a posiela rozhodnutia.
-- Ziadne ovladanie lodi v realnom case: iba strategicke rozkazy na dni.
-- Used by: sb2_command_console_pane.config
-- Performance: dotaz raz za `refreshSeconds`, iba kym je panel otvoreny; jedna sprava naraz
-- Lua 5.1 striktne.
local _G = _G or _ENV

require("/scripts/sb2_util.lua")
require("/scripts/sb2_config.lua")
require("/scripts/sb2_i18n.lua")
require("/scripts/sb2_host_protocol.lua")
require("/scripts/sb2_eventlog_view.lua")
require("/scripts/sb2_market_view.lua")
require("/scripts/sb2_fleet_view.lua")

local UMSG = nil
local ui = nil
local T = nil
local view = "fleet"
local model = nil
local pending, pending_kind = nil, nil
local wait = 0
local where = { world_id = nil, promise = nil }
local sel_ship = nil            -- id vybranej lode (Flotila)
local buy_type = nil            -- vybrany typ na kupu
local order = { type = "escort", ships = {}, from = nil, to = nil, target = nil, days = 3, cargo = 1 }
local sel_station = nil
local sel_active = nil
local preview = nil             -- posledny nahlad (odpoved orderPreview)
local confirm_war = false
local rows = { ships = {}, picks = {}, stations = {}, active = {}, reports = {} }
local rebuilding = false
local metrics = nil             -- metrika fontu (sb2_market_view.newMetrics): orezanie riadkov podla px

local function log(msg) sb.logInfo((("[SB2_CONSOLE] " .. msg):gsub("%%", "%%%%"))) end

local function setStatus(text) widget.setText("statusLabel", text or "") end

local function uuid()
  local ok, u = pcall(player.uniqueId)
  return ok and u or nil
end

local function systemCoords()
  local ok, sys = pcall(celestial.currentSystem)
  if ok and type(sys) == "table" and type(sys.location) == "table" and #sys.location >= 3 then
    return { sys.location[1], sys.location[2], sys.location[3] }
  end
  return nil
end

local function baseArgs(extra)
  local args = { v = 1, uuid = uuid(), world_id = where.world_id, system = systemCoords() }
  local ok, name = pcall(function() return world.entityName(player.id()) end)
  if ok then args.name = name end
  for k, v in pairs(extra or {}) do args[k] = v end
  return args
end

local function send(msg, kind, args)
  if pending ~= nil then
    setStatus(T("console.busy"))
    return false
  end
  if type(universe) ~= "table" or type(universe.sendServerUniverseMessage) ~= "function" then
    setStatus(T("fleet.error.noUniverse"))
    return false
  end
  local ok, promise = pcall(universe.sendServerUniverseMessage, msg, args)
  if not ok or promise == nil then
    setStatus(T("fleet.error.failed"))
    log("send failed: " .. tostring(promise))
    return false
  end
  pending, pending_kind = promise, kind
  return true
end

local function opId() return sb.makeUuid() end

local function refresh()
  wait = ui.refreshSeconds
  send(UMSG.fleetList, "list", baseArgs())
end

-- ---------------------------------------------------------------------------------------------
-- zobrazenie
-- ---------------------------------------------------------------------------------------------

local orderVisibility  -- nizsie (potrebuje stav rozkazu)

local function showView(name)
  view = name
  for v, list in pairs(ui.views) do
    for _, w in ipairs(list) do widget.setVisible(w, v == name) end
  end
  widget.setButtonImages("tabFleet", name == "fleet" and ui.toggleActive or ui.toggle)
  widget.setButtonImages("tabOrders", name == "orders" and ui.toggleActive or ui.toggle)
  widget.setButtonImages("tabReports", name == "reports" and ui.toggleActive or ui.toggle)
  if name == "orders" then orderVisibility() end
end

local function shipById(id)
  for _, s in ipairs(model and model.ships or {}) do
    if s.id == id then return s end
  end
  return nil
end

local function stationName(id)
  for _, s in ipairs(model and model.stations or {}) do
    if s.id == id then return s.name end
  end
  return id or "-"
end

-- Internal: naplni list; prestavba iba pri zmene poctu riadkov (inak skace na zaciatok)
local function fillList(key, list_path, data, fill)
  rebuilding = true
  local items = rows[key]
  if #items ~= #data then
    widget.clearListItems(list_path)
    items = {}
    for i = 1, #data do items[i] = { item = widget.addListItem(list_path) } end
    rows[key] = items
  end
  for i = 1, #data do
    items[i].id = data[i].id
    fill(list_path .. "." .. items[i].item, data[i], items[i].item)
  end
  rebuilding = false
end

local function renderFleet()
  local data = {}
  for _, s in ipairs(model.ships) do data[#data + 1] = sb2_fleet_view.shipRow(T, s) end
  fillList("ships", "ships.list", data, function(base, r, item)
    widget.setText(base .. ".name", sb2_eventlog_view.truncate(r.name, ui.nameChars))
    widget.setText(base .. ".type", r.type)
    widget.setText(base .. ".state", r.state)
    widget.setText(base .. ".cond", r.cond)
    widget.setText(base .. ".crew", r.crew)
    if r.id == sel_ship then widget.setListSelected("ships.list", item) end
  end)
  local s = shipById(sel_ship)
  if s == nil then sel_ship = nil end
  widget.setText("detailLabel", s and sb2_fleet_view.shipDetail(T, s) or (#model.ships == 0 and T("console.fleet.empty")
    or sb2_fleet_view.shortageText(T, model) or T("console.fleet.hint")))
  for _, b in ipairs({ "btnRepair", "btnCrew", "btnReserve", "btnSell" }) do widget.setButtonEnabled(b, s ~= nil and model.member) end
  widget.setText("btnReserve", T(s and s.status == "reserve" and "console.btn.activate" or "console.btn.reserve"))
  widget.setText("offLabel", model.officer_ok and T("console.officer.header") or T("console.officer.no_station"))
  for _, r in ipairs(sb2_fleet_view.OFFICER_ROLES) do
    widget.setButtonEnabled("off_" .. r, s ~= nil and s.officer == nil and model.officer_ok == true and model.member)
  end
  widget.setText("buyHeader", model.shipyard and T("console.buy.header", model.here_name or "-")
    or T("console.buy.no_shipyard"))
  local line = nil
  for _, t in ipairs(model.types) do
    widget.setButtonImages("buy_" .. t.id, t.id == buy_type and ui.toggleActive or ui.toggle)
    if t.id == buy_type then line = sb2_fleet_view.typeLine(T, t) end
  end
  widget.setText("buyLabel", line or T("console.buy.hint"))
  widget.setButtonEnabled("btnBuy", buy_type ~= nil and model.shipyard == true and model.member)
end

local function orderNeedsRoute() return sb2_fleet_view.ROUTE[order.type] == true end

local function routeText()
  local cargo = ""
  if order.type == "haul" then
    local cats = sb2_fleet_view.cargoOf(model.stations, order.from)
    local c = cats[((order.cargo - 1) % math.max(#cats, 1)) + 1]
    cargo = c and (" · " .. T("console.order.cargo", T("market.cat." .. c))) or (" · " .. T("fleet.error.no_cargo"))
  end
  if orderNeedsRoute() then
    return T("console.order.route", stationName(order.from), stationName(order.to)) .. cargo
  end
  return T("console.order.target", stationName(order.target))
end

-- Internal: tlacidla podla typu rozkazu (trasa, naklad, dni)
function orderVisibility()
  local route = orderNeedsRoute()
  widget.setVisible("btnFrom", route)
  widget.setVisible("btnTo", route)
  widget.setVisible("btnCargo", order.type == "haul")
  local has_days = order.type ~= "return" and order.type ~= "guard" and order.type ~= "blockade"
  for _, w in ipairs({ "btnDaysMinus", "btnDaysPlus", "daysLabel" }) do widget.setVisible(w, has_days) end
end

local function renderOrders()
  for _, t in ipairs(sb2_fleet_view.ORDER_TYPES) do
    widget.setButtonImages("ot_" .. t, t == order.type and ui.catActive or ui.cat)
  end
  local picks = {}
  for _, s in ipairs(model.ships) do
    if s.status ~= "reserve" and s.status ~= "building" then
      picks[#picks + 1] = { id = s.id, mark = order.ships[s.id] and "^green;x^reset;" or "", name = s.name,
        cond = (s.unpaid_days or 0) > 0 and ("^red;" .. T("fleet.state.unpaid") .. "^reset;")
          or s.order_type and T("fleet.order." .. s.order_type) or (s.condition .. " %") }
    end
  end
  fillList("picks", "picks.list", picks, function(base, r)
    widget.setText(base .. ".mark", r.mark)
    widget.setText(base .. ".name", sb2_eventlog_view.truncate(r.name, 16))
    widget.setText(base .. ".cond", r.cond)
  end)
  local st = {}
  for _, s in ipairs(model.stations) do
    st[#st + 1] = { id = s.id, name = (s.owned and "^green;" or "") .. sb2_eventlog_view.truncate(s.name, 20)
      .. (s.owned and "^reset;" or ""), dist = s.d and tostring(s.d) or "" }
  end
  fillList("stations", "stations.list", st, function(base, r, item)
    widget.setText(base .. ".name", r.name)
    widget.setText(base .. ".dist", r.dist)
    if r.id == sel_station then widget.setListSelected("stations.list", item) end
  end)
  if view == "orders" then orderVisibility() end
  widget.setText("daysLabel", T("console.order.days", order.days))
  widget.setText("routeLabel", routeText())
  widget.setText("previewLabel", preview and sb2_fleet_view.previewText(T, preview) or T("console.order.hint"))
  widget.setText("btnIssue", T(confirm_war and "console.btn.confirm_war" or "console.btn.issue"))
  widget.setButtonEnabled("btnIssue", preview ~= nil and preview.ok == true and model.member)
  local act = {}
  for _, o in ipairs(model.orders) do act[#act + 1] = sb2_fleet_view.orderRow(T, o) end
  fillList("active", "active.list", act, function(base, r, item)
    widget.setText(base .. ".label", sb2_market_view.fitText(r.label, ui.activeLabelPx, metrics))
    widget.setText(base .. ".status", sb2_market_view.fitText(r.status .. " " .. r.days, ui.activeStatusPx, metrics))
    widget.setText(base .. ".odds", r.odds)
    if r.id == sel_active then widget.setListSelected("active.list", item) end
  end)
  widget.setButtonEnabled("btnCancel", sel_active ~= nil and model.member)
end

local function renderReports()
  local data = sb2_fleet_view.reportRows(T, model.reports)
  for _, r in ipairs(data) do r.id = r.n end
  fillList("reports", "reports.list", data, function(base, r)
    widget.setText(base .. ".day", r.day)
    widget.setText(base .. ".text", sb2_market_view.fitText(r.text, ui.reportTextPx, metrics))
  end)
  if #data == 0 then widget.setText("reportDetail", T("console.reports.empty")) end
end

local function render()
  if model == nil then return end
  widget.setText("headLabel", sb2_fleet_view.header(T, model) .. (model.member and "" or ("  ^orange;" .. T("fleet.error.not_member") .. "^reset;")))
  renderFleet()
  renderOrders()
  renderReports()
  showView(view)
end

-- ---------------------------------------------------------------------------------------------
-- odpovede
-- ---------------------------------------------------------------------------------------------

local function onReply(kind, r)
  if type(r) ~= "table" then
    setStatus(T("fleet.error.failed"))
    return
  end
  if kind == "list" then
    if r.ok then
      model = r
      setStatus("")
      render()
    else
      setStatus(sb2_fleet_view.errorText(T, r))
    end
    return
  end
  if kind == "preview" then
    preview = r
    confirm_war = false
    render()
    return
  end
  if not r.ok then
    if r.reason == "odds_changed" and type(r.preview) == "table" then
      preview = r.preview
      setStatus(T("fleet.error.odds_changed"))
    elseif r.reason == "confirm_war" then
      confirm_war = true
      setStatus(sb2_fleet_view.errorText(T, r))
    else
      setStatus(sb2_fleet_view.errorText(T, r))
    end
    render()
    return
  end
  if kind == "issue" then
    preview, confirm_war, order.ships = nil, false, {}
    setStatus(T("console.done.issue", r.start_day or "?"))
  elseif kind == "buy" then
    setStatus(T("console.done.buy", r.name or "", r.px or 0, r.ready_day or "?"))
  elseif kind == "cancel" then
    sel_active = nil
    setStatus(T("console.done.cancel"))
  else
    setStatus(T("console.done.ship"))
  end
  wait = 0  -- obnov prehlad hned
end

-- ---------------------------------------------------------------------------------------------
-- engine hooky
-- ---------------------------------------------------------------------------------------------

function init()
  UMSG = sb2_host_protocol.UMSG
  ui = config.getParameter("sb2")
  sb2_i18n.load(sb2_i18n.resolveLanguage(nil))
  T = sb2_i18n.t
  metrics = sb2_market_view.newMetrics(ui.textMetrics)
  pcall(pane.setTitle, T("console.title"), T("console.subtitle"))
  widget.setText("tabFleet", T("console.tab.fleet"))
  widget.setText("tabOrders", T("console.tab.orders"))
  widget.setText("tabReports", T("console.tab.reports"))
  for _, k in ipairs({ "hName", "hType", "hState", "hCond", "hCrew" }) do widget.setText(k, T("console.col." .. k)) end
  for _, k in ipairs({ "btnRepair", "btnCrew", "btnSell", "btnFrom", "btnTo", "btnCargo", "btnPreview", "btnCancel", "btnBuy" }) do
    widget.setText(k, T("console.btn." .. string.lower(k:sub(4))))
  end
  widget.setText("btnDaysMinus", "-")
  widget.setText("btnDaysPlus", "+")
  for _, r in ipairs(sb2_fleet_view.OFFICER_ROLES) do widget.setText("off_" .. r, T("fleet.officer." .. r)) end
  for _, t in ipairs(ui.shipTypes) do widget.setText("buy_" .. t, T("fleet.type_btn." .. t)) end
  for _, t in ipairs(sb2_fleet_view.ORDER_TYPES) do widget.setText("ot_" .. t, T("fleet.order." .. t)) end
  widget.setText("pickHeader", T("console.order.ships"))
  widget.setText("stationHeader", T("console.order.stations"))
  widget.setText("headLabel", T("console.loading"))
  showView("fleet")
  local ok, p = pcall(world.sendEntityMessage, pane.sourceEntity(), "sb2_console.where")
  if ok then where.promise = p end
  refresh()
end

function update(dt)
  if where.promise ~= nil and where.promise:finished() then
    local p = where.promise
    where.promise = nil
    local r = p:succeeded() and p:result() or nil
    if type(r) == "table" and type(r.world_id) == "string" then where.world_id = r.world_id end
  end
  if pending ~= nil and pending:finished() then
    local p, kind = pending, pending_kind
    pending, pending_kind = nil, nil
    if p:succeeded() then onReply(kind, p:result()) else setStatus(T("fleet.error.failed")); log("reply failed: " .. tostring(p:error())) end
  end
  wait = wait - dt
  if wait <= 0 and pending == nil then refresh() end
end

-- zalozky
function tabFleet() showView("fleet") end
function tabOrders() showView("orders"); render() end
function tabReports() showView("reports") end

local function selectedId(key, list_path)
  local item = widget.getListSelected(list_path)
  for _, r in ipairs(rows[key]) do
    if r.item == item then return r.id end
  end
  return nil
end

function shipSelected()
  if rebuilding then return end
  sel_ship = selectedId("ships", "ships.list")
  if model then renderFleet() end
end

local function shipAction(action, extra)
  if sel_ship == nil then return end
  local args = baseArgs({ op_id = opId(), ship_id = sel_ship, action = action })
  for k, v in pairs(extra or {}) do args[k] = v end
  send(UMSG.fleetShip, "ship", args)
end

function btnRepair() shipAction("repair") end
function btnCrew() shipAction("crew") end
function btnSell() shipAction("sell") end
function btnReserve()
  local s = shipById(sel_ship)
  shipAction(s and s.status == "reserve" and "activate" or "reserve")
end
local function hireOfficer(role) shipAction("officer", { role = role }) end
function off_soldier() hireOfficer("soldier") end
function off_engineer() hireOfficer("engineer") end
function off_mechanic() hireOfficer("mechanic") end
function off_medic() hireOfficer("medic") end
function off_captain() hireOfficer("captain") end

local function pickType(t)
  buy_type = t
  if model then renderFleet() end
end
function buy_freighter() pickType("freighter") end
function buy_patrol() pickType("patrol") end
function buy_escort() pickType("escort") end
function buy_heavy() pickType("heavy") end
function btnBuy()
  if buy_type == nil then return end
  send(UMSG.fleetBuy, "buy", baseArgs({ op_id = opId(), type = buy_type }))
end

-- rozkazy
local function setOrderType(t)
  order.type, preview, confirm_war = t, nil, false
  if model then renderOrders() end
end
function ot_escort() setOrderType("escort") end
function ot_patrol() setOrderType("patrol") end
function ot_haul() setOrderType("haul") end
function ot_guard() setOrderType("guard") end
function ot_blockade() setOrderType("blockade") end
function ot_return() setOrderType("return") end

function pickSelected()
  if rebuilding then return end
  local id = selectedId("picks", "picks.list")
  if id == nil then return end
  order.ships[id] = not order.ships[id] or nil
  preview, confirm_war = nil, false
  -- list vola callback iba pri zmene vyberu: vyber sa zrusi, aby dalsi klik na tu istu lod ju zase odznacil.
  -- setListSelected s neznamym menom vyber zrusi; ak to engine odmietne alebo vyber ostane, list sa prestavi.
  rebuilding = true
  local ok = pcall(widget.setListSelected, "picks.list", "")
  if not ok or widget.getListSelected("picks.list") ~= nil then rows.picks = {} end
  rebuilding = false
  renderOrders()
end

function stationSelected()
  if rebuilding then return end
  sel_station = selectedId("stations", "stations.list")
  if not orderNeedsRoute() then order.target = sel_station end
  preview, confirm_war = nil, false
  renderOrders()
end

function btnFrom() order.from, preview = sel_station, nil; order.cargo = 1; renderOrders() end
function btnTo() order.to, preview = sel_station, nil; renderOrders() end
function btnCargo() order.cargo, preview = order.cargo + 1, nil; renderOrders() end
function btnDaysMinus() order.days, preview = math.max(1, order.days - 1), nil; renderOrders() end
function btnDaysPlus() order.days, preview = math.min(7, order.days + 1), nil; renderOrders() end

local function orderArgs(extra)
  local ships = {}
  for id in pairs(order.ships) do ships[#ships + 1] = id end
  table.sort(ships)
  local args = baseArgs({ type = order.type, ships = ships, days = order.days })
  if orderNeedsRoute() then args.from, args.to = order.from, order.to else args.target = order.target end
  if order.type == "haul" then
    local cats = sb2_fleet_view.cargoOf(model and model.stations, order.from)
    args.category = cats[((order.cargo - 1) % math.max(#cats, 1)) + 1]
  end
  for k, v in pairs(extra or {}) do args[k] = v end
  return args
end

function btnPreview() send(UMSG.orderPreview, "preview", orderArgs()) end

function btnIssue()
  if preview == nil or preview.ok ~= true then return end
  local o = preview.odds
  send(UMSG.orderIssue, "issue", orderArgs({ op_id = opId(), odds = { ok = o.ok, damaged = o.damaged, lost = o.lost },
    confirm_war = confirm_war or nil }))
end

function activeSelected()
  if rebuilding then return end
  sel_active = selectedId("active", "active.list")
  if model then renderOrders() end
end

function btnCancel()
  if sel_active == nil then return end
  send(UMSG.orderCancel, "cancel", baseArgs({ op_id = opId(), order_id = sel_active }))
end

function reportSelected()
  if rebuilding or model == nil then return end
  local n = selectedId("reports", "reports.list")
  for _, r in ipairs(model.reports) do
    if r.n == n then widget.setText("reportDetail", T("fleet.report.day", r.d) .. ": " .. sb2_fleet_view.reportText(T, r)) end
  end
end
