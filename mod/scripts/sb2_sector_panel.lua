-- mod/scripts/sb2_sector_panel.lua
-- Zalozka Sektor terminalu sb2_market (docs/named-sectors.md 9.2): pyta sb2.universe.sectorInfo a kresli
-- kartu sektora. Vlastny promise, nezavisly od `pending` panelu.
-- Used by: objects/sb2_market/sb2_market_pane.lua
-- Performance: update bez prace = dve porovnania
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
local sb2_market_view = sb2_load("sb2_market_view")
local sb2_sector_view = sb2_load("sb2_sector_view")

local sb2_sector_panel = {}
local Panel = {}
Panel.__index = Panel

local LIST = "secArea.secList"

-- Public API (stable)
-- env = { T, ui, metrics, widget, log, set_text, set_empty(text|nil), send(args) -> promise|nil,
--         station_id() -> string|nil, system_key() -> string|nil, station_name(id), is_active() }
function sb2_sector_panel.new(env)
  sb2_util.require(type(env) == "table" and type(env.T) == "function" and type(env.send) == "function",
    "sector panel: incomplete env")
  return setmetatable({ env = env, reply = nil, note = nil, promise = nil, rows = {}, waiting = false }, Panel)
end

local function _note(self, key)
  self.rows = {}
  self.env.widget.clearListItems(LIST)
  self.env.set_empty(self.env.T(key))
  self.env.set_text("reasonLabel", "")
  self.env.set_text("statusLabel", self.env.T(key))
end

-- Public API (stable)
function Panel:render()
  local env, T = self.env, self.env.T
  if not env.is_active() then return end
  if self.reply == nil then _note(self, self.note or "sector.pane.loading"); return end
  local ok, rows = pcall(sb2_sector_view.card, self.reply, T, { station_name = env.station_name })
  if not ok then
    env.log("sector card failed: " .. tostring(rows))
    _note(self, "sector.pane.failed")
    return
  end
  self.rows = rows
  env.widget.clearListItems(LIST)
  env.set_empty(nil)
  local last = nil
  for i = 1, #rows do
    local r = rows[i]
    local base = LIST .. "." .. env.widget.addListItem(LIST)
    env.widget.setData(base, i)
    -- nazov sekcie iba pri jej prvom riadku
    local tag = r.tag ~= last and T("sector.section." .. r.tag) or ""
    last = r.tag
    local two = r.sub ~= nil
    local width = env.ui.facReasonPx
    env.widget.setText(base .. ".tag", two and tag or "")
    env.widget.setText(base .. ".tagSingle", two and "" or tag)
    env.widget.setText(base .. ".label", two and sb2_market_view.fitText(r.text, width, env.metrics) or "")
    env.widget.setText(base .. ".reason", two and sb2_market_view.fitText(r.sub, width, env.metrics) or "")
    env.widget.setText(base .. ".single", two and "" or sb2_market_view.fitText(r.text, width, env.metrics))
  end
  env.set_text("reasonLabel", sb2_market_view.fitText(rows[1].text, env.ui.almanacDetailPx, env.metrics))
  env.set_text("statusLabel", rows[1].text)
end

local function _send(self)
  self.waiting = false
  local station_id, system_key = self.env.station_id(), self.env.system_key()
  if station_id == nil and system_key == nil then
    -- breakdown este nedosiel: pocka sa v step()
    self.reply, self.note, self.waiting = nil, "sector.pane.loading", true
  else
    self.promise = self.env.send({ station_id = station_id, system_key = system_key })
    if self.promise == nil then
      self.reply, self.note = nil, "sector.pane.noHost"
    else
      self.note = "sector.pane.loading"
    end
  end
  self:render()
end

-- Public API (stable): otvorenie zalozky / Obnovit
function Panel:request()
  if self.promise ~= nil then return end
  _send(self)
end

-- Public API (stable): volane z update panelu
function Panel:step()
  if self.waiting and self.env.is_active() and (self.env.station_id() ~= nil or self.env.system_key() ~= nil) then
    _send(self)
  end
  local p = self.promise
  if p == nil or not p:finished() then return end
  self.promise = nil
  local reply = p:succeeded() and p:result() or nil
  if type(reply) == "table" and reply.ok == true then
    self.reply = reply
  else
    self.reply = nil
    self.note = (type(reply) == "table" and reply.error) or "sector.pane.failed"
  end
  self:render()
end

-- Public API (stable): vybrany riadok sa ukaze cely v detaile
function Panel:select()
  local selected = self.env.widget.getListSelected(LIST)
  if selected == nil then return end
  local row = self.rows[tonumber(self.env.widget.getData(LIST .. "." .. selected))]
  if row == nil then return end
  local env = self.env
  local lines = {}
  for _, text in ipairs({ row.text, row.sub }) do
    if sb2_market_view.wrapText then
      for _, line in ipairs(sb2_market_view.wrapText(text, env.ui.almanacDetailPx, env.metrics)) do lines[#lines + 1] = line end
    else
      lines[#lines + 1] = sb2_market_view.fitText(text, env.ui.almanacDetailPx, env.metrics)
    end
  end
  while #lines > env.ui.almanacDetailRows do lines[#lines] = nil end
  env.set_text("reasonLabel", table.concat(lines, "\n"))
end

_G["sb2_sector_panel"] = sb2_sector_panel
return sb2_sector_panel
