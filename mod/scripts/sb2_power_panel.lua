-- mod/scripts/sb2_power_panel.lua
-- ScriptPane cast pohladu Uzemie v zalozke Frakcie terminalu sb2_market (prepinac). Vlastny promise,
-- nezavisly od `pending` panelu. Investicia: prvy klik ukaze potvrdenie s nahladom, druhy plati.
-- Used by: objects/sb2_market/sb2_market_pane.lua
-- Performance: update() iba polluje jeden RpcPromise
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_power_view = sb2_load("sb2_power_view")
local sb2_market_view = sb2_load("sb2_market_view")

local sb2_power_panel = {}
local Panel = {}
Panel.__index = Panel

local LIST = "facArea.facList"
local BUTTONS = { "terrInvestA", "terrInvestB" }

-- Public API (stable)
-- env = { T, ui, metrics, widget, set_text(name, text), set_empty(text|nil), set_visible(name, on), log(msg),
--         send(kind, args) -> promise|nil (kind "status"|"invest"), station_id(), uuid(), player_name(),
--         tier() -> number|nil, new_id() -> string, faction_name(id), is_active() -> bool }
function sb2_power_panel.new(env)
  return setmetatable({ env = env, on = false, promise = nil, kind = nil, view = nil, selected = nil, confirm = nil,
    message = nil, pix = {} }, Panel)
end

local function _buttons(self, row)
  local r = row and row.station or nil
  local show = self.on and r ~= nil and r.eligible == true
  for i, name in ipairs(BUTTONS) do
    local p = show and r.invest[i] or nil
    local visible = p ~= nil and p.pct > 0
    self.env.set_visible(name, visible)
    if visible then
      self.pix[i] = self.env.ui.investPx[i]
      self.env.set_text(name, self.env.T("power.button.invest", tostring(self.env.ui.investPx[i])))
    end
  end
end

function Panel:hideButtons()
  self.confirm = nil
  for _, name in ipairs(BUTTONS) do self.env.set_visible(name, false) end
end

local function _send(self, kind, args)
  local p = self.env.send(kind, args)
  if p == nil then
    self.env.set_empty(self.env.T("power.error.unavailable"))
    return
  end
  self.promise, self.kind = p, kind
end

local function _args(self)
  return { v = 1, uuid = self.env.uuid(), name = self.env.player_name(), station_id = self.env.station_id(),
    tier = self.env.tier() }
end

-- Public API (stable): vyziada stav (otvorenie pohladu, Obnovit)
function Panel:request()
  self.confirm = nil
  if self.promise ~= nil then return end
  if self.view == nil then self.env.set_empty(self.env.T("power.loading")) end
  _send(self, "status", _args(self))
end

function Panel:render()
  local env, T = self.env, self.env.T
  env.widget.clearListItems(LIST)
  self:hideButtons()
  if self.view == nil then
    env.set_empty(T("power.loading"))
    return
  end
  local v = self.view
  if v.note ~= nil and #v.rows == 0 then
    env.set_empty(v.note)
    env.set_text("reasonLabel", "")
    return
  end
  local ui = env.ui
  for i = 1, #v.rows do
    local l = v.rows[i]
    local base = LIST .. "." .. env.widget.addListItem(LIST)
    env.widget.setData(base, i)
    local tag = (ui.terrTagColors[l.section] or "") .. l.tag .. "^reset;"
    local text = sb2_market_view.fitText(l.text, ui.facTextPx, env.metrics)
    local two = l.reason ~= nil
    env.widget.setText(base .. ".tag", two and tag or "")
    env.widget.setText(base .. ".tagSingle", two and "" or tag)
    env.widget.setText(base .. ".label", two and text or "")
    env.widget.setText(base .. ".reason", two and sb2_market_view.fitText(l.reason, ui.facReasonPx, env.metrics) or "")
    env.widget.setText(base .. ".single", two and "" or text)
  end
  env.set_empty(nil)
  env.set_text("reasonLabel", self.message or T("power.hint"))
  env.set_text("statusLabel", v.header)
  for _, l in ipairs(v.rows) do
    if l.station ~= nil and l.station.station_id == self.selected then self:show(l) end
  end
end

function Panel:show(line)
  _buttons(self, line)
  self.env.set_text("reasonLabel", self.message or line.detail or line.text)
end

-- Public API (stable): vyber riadku listu
function Panel:select()
  local sel = self.env.widget.getListSelected(LIST)
  if sel == nil or self.view == nil then return end
  local line = self.view.rows[tonumber(self.env.widget.getData(LIST .. "." .. sel)) or 0]
  if line == nil then return end
  if line.station == nil then
    -- riadok postoja frakcie / ponuky (P1): iba detail, bez investicie
    if line.detail == nil then return end
    self.selected, self.confirm, self.message = nil, nil, nil
    self:show(line)
    return
  end
  self.selected, self.confirm, self.message = line.station.station_id, nil, nil
  self:show(line)
end

-- Public API (stable): tlacidlo investicie i = 1|2
function Panel:invest(i)
  if self.promise ~= nil or self.view == nil or self.selected == nil then return end
  local T = self.env.T
  for _, line in ipairs(self.view.rows) do
    local r = line.station
    if r ~= nil and r.station_id == self.selected then
      local p = r.invest[i]
      if p == nil or p.pct <= 0 then return end
      if self.confirm ~= i then
        self.confirm = i
        self.env.set_text("reasonLabel", T("power.invest.confirm", tostring(p.px), string.format("%.1f", p.pct * 100)))
        return
      end
      self.confirm = nil
      local args = _args(self)
      args.station_id, args.px, args.op_id = r.station_id, self.pix[i], self.env.new_id()
      if args.station_id ~= self.env.station_id() then args.tier = nil end
      _send(self, "invest", args)
      return
    end
  end
end

local function _onReply(self, kind, reply)
  local T = self.env.T
  if type(reply) ~= "table" then
    self.env.set_empty(T("power.error.unavailable"))
    return
  end
  if kind == "invest" then
    if reply.ok == true then
      self.message = T("power.invest.done", tostring(reply.px), string.format("%.1f", reply.pct * 100))
    else
      local reason = tostring(reply.reason)
      local known = { not_member = true, cap = true, insufficient = true, not_eligible = true, unknown_station = true,
        disabled = true }
      self.message = T("power.error." .. (known[reason] and reason or "failed"), "")
    end
    self:request()
    return
  end
  if reply.ok ~= true then
    self.env.set_empty(T(reply.error or "power.error.unavailable", ""))
    return
  end
  self.view = sb2_power_view.build(reply, T, self.env.faction_name)
  if self.env.is_active() then self:render() end
end

-- Public API (stable): vrati nic; volat z update()
function Panel:step()
  local p = self.promise
  if p == nil or not p:finished() then return end
  local kind = self.kind
  self.promise, self.kind = nil, nil
  local reply = p:succeeded() and p:result() or nil
  if reply == nil then self.env.log("power request failed: " .. tostring(p:error())) end
  if not self.on then return end
  local ok, err = pcall(_onReply, self, kind, reply)
  if not ok then
    self.env.log("territory view failed: " .. tostring(err))
    self.env.set_empty(self.env.T("power.error.unavailable"))
  end
end

_G["sb2_power_panel"] = sb2_power_panel
return sb2_power_panel
