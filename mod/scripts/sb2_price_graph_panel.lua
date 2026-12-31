-- mod/scripts/sb2_price_graph_panel.lua
-- Glue grafu historie ceny pre pane sb2_market (docs/price-history.md 3, 4): drzi prepinac a vyber,
-- cita Event Log po stranach vlastnym promise (nezavisle od `pending` panelu) a kresli na canvas
-- iba pri zmene (canvas si prikazy pamata, v update sa nekresli).
-- env = { T, ui (pane config sb2), metrics, log, canvas = fn() -> canvas, set_visible = fn(name, bool),
--         send = fn(args) -> promise | nil, faction_name = fn(id) -> text }
-- Used by: objects/sb2_market/sb2_market_pane.lua
-- Performance: step() iba polluje promise; kreslenie event-driven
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
local sb2_price_history = sb2_load("sb2_price_history")
local sb2_price_graph = sb2_load("sb2_price_graph")
local sb2_eventlog_view = sb2_load("sb2_eventlog_view")

local sb2_price_graph_panel = {}
local Panel = {}
Panel.__index = Panel

-- widgety detailu, ktore graf nahradi
local REPLACED = { "detailBox", "formulaLabel", "detailPct1", "detailText1", "detailPct2", "detailText2",
  "detailPct3", "detailText3", "detailPct4", "detailText4" }

-- Public API (stable)
function sb2_price_graph_panel.new(env)
  sb2_util.require(type(env) == "table" and type(env.ui) == "table" and type(env.ui.priceGraph) == "table",
    "price graph panel: pane config sb2.priceGraph required")
  return setmetatable({ env = env, cfg = env.ui.priceGraph, on = false, in_market = true,
    log_status = "idle", records = {} }, Panel)
end

-- Public API: viditelnost podla zalozky (volat po applyViewVisibility)
function Panel:applyView(in_market)
  self.in_market = in_market
  self.env.set_visible("priceGraph", in_market and self.on)
  if not in_market then return end
  for i = 1, #REPLACED do self.env.set_visible(REPLACED[i], not self.on) end
end

function Panel:toggle()
  self.on = not self.on
  self:applyView(self.in_market)
  self:draw()
  return self.on
end

-- Internal: riadok vybranej polozky v poslednom breakdowne
function Panel:_row()
  for i = 1, #(self.rows or {}) do
    if self.rows[i].item == self.item then return self.rows[i] end
  end
  return nil
end

-- Public API: nove data z breakdownu (denik sa nacita znova, az ked je graf otvoreny)
function Panel:setData(history, station_id, rows)
  self.history, self.station_id, self.rows = history, station_id, rows
  self.log_status, self.records, self.promise = "idle", {}, nil
  self:draw()
end

-- Public API: vybrany riadok trhu (nil = ziadny)
function Panel:select(item)
  self.item = item
  self:draw()
end

-- Internal
function Panel:_request(before)
  local args = { limit = sb2_eventlog_view.MAX_LIMIT, before = before }
  local ok, promise = pcall(self.env.send, args)
  if not ok or promise == nil then
    if not ok then self.env.log("price graph: event log send failed: " .. tostring(promise)) end
    self.log_status = "unavailable"
    return
  end
  self.promise, self.log_status = promise, "loading"
end

-- Internal: spracuje stranu denika; dalsiu pyta, kym nepokryje prvy den grafu (max cfg.logPages)
function Panel:_onPage(reply)
  local parsed = sb2_eventlog_view.parseReply(reply)
  if parsed == nil or parsed.disabled then
    self.log_status = "unavailable"
    return
  end
  local oldest_n, oldest_d
  for i = 1, #parsed.records do
    local r = parsed.records[i]
    self.records[#self.records + 1] = r
    if oldest_n == nil or r.n < oldest_n then oldest_n, oldest_d = r.n, r.d end
  end
  self.pages = self.pages + 1
  local first_day = self.history and self.history.days and self.history.days[1]
  if oldest_n ~= nil and oldest_n > 1 and first_day ~= nil and oldest_d >= first_day and self.pages < self.cfg.logPages then
    self:_request(oldest_n)
  else
    self.log_status = "ready"
  end
end

-- Public API: volat z update()
function Panel:step()
  local promise = self.promise
  if promise == nil or not promise:finished() then return end
  self.promise = nil
  if not promise:succeeded() then
    self.env.log("price graph: event log request failed: " .. tostring(promise:error()))
    self.log_status = "unavailable"
  else
    local ok, err = pcall(self._onPage, self, promise:result())
    if not ok then
      self.env.log("price graph: bad event log reply: " .. tostring(err))
      self.log_status = "unavailable"
    end
  end
  if self.promise == nil then self:draw() end
end

-- Internal: model pre sb2_price_graph.layout
function Panel:_model()
  local env, T = self.env, self.env.T
  local model = { cfg = self.cfg, colors = env.ui.colors, metrics = env.metrics, translate = T,
    faction_name = env.faction_name, thousands = T("num.thousands") }
  local row = self:_row()
  if row == nil then
    model.message = T("graph.selectHint")
    return model
  end
  local points = sb2_price_history.series(self.history, row.item)
  if #points == 0 then
    model.message = T("graph.noHistory")
    return model
  end
  if self.log_status == "idle" then
    self.pages, self.records = 0, {}
    self:_request(nil)
  end
  if self.log_status == "loading" then model.status = T("graph.markersLoading") end
  if self.log_status == "unavailable" then model.status = T("graph.markersUnavailable") end
  model.points, model.base = points, row.base
  model.markers, model.omitted = sb2_price_graph.markers({
    records = self.log_status == "ready" and self.records or {}, station_id = self.station_id,
    item = row.item, category = row.category, from_day = points[1].day, to_day = points[#points].day,
    arrivals = self.history.arrivals and self.history.arrivals[row.item],
    departures = self.history.departures and self.history.departures[row.item],
    kinds = self.cfg.kinds, max = sb2_price_graph.markerCapacity(self.cfg, model.status ~= nil) })
  return model
end

-- Internal
function Panel:_paint()
  local ops = sb2_price_graph.layout(self:_model())
  local canvas = self.env.canvas()
  canvas:clear()
  for i = 1, #ops do
    local o = ops[i]
    if o.kind == "rect" then canvas:drawRect(o.rect, o.color)
    elseif o.kind == "line" then canvas:drawLine(o.from, o.to, o.color, o.width)
    else
      canvas:drawText(o.text, { position = o.position, horizontalAnchor = o.h, verticalAnchor = o.v }, o.size, o.color)
    end
  end
end

-- Public API: prekresli (iba ked je graf zapnuty); chyba sa zaloguje, pane bezi dalej
function Panel:draw()
  if not self.on then return end
  local ok, err = pcall(self._paint, self)
  if not ok then self.env.log("price graph draw failed: " .. tostring(err)) end
end

_G["sb2_price_graph_panel"] = sb2_price_graph_panel
return sb2_price_graph_panel
