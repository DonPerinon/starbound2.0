-- mod/scripts/sb2_almanac_panel.lua
-- Zalozka Vyhlad terminalu sb2_market (docs/galactic-almanac.md 8): pyta vysek predpovede od universe hostu a
-- market stav od objektu, cenovu cast pocita po jednom dni na update a kresli zoznam. Vlastne promisy,
-- nezavisle od `pending` panelu.
-- Used by: objects/sb2_market/sb2_market_pane.lua
-- Performance: update bez prace = dve porovnania; projekcia iba po otvoreni / obnoveni zalozky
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
local sb2_config = sb2_load("sb2_config")
local sb2_market_view = sb2_load("sb2_market_view")
local sb2_almanac_view = sb2_load("sb2_almanac_view")
local sb2_almanac_price = sb2_load("sb2_almanac_price")

local sb2_almanac_panel = {}
local Panel = {}
Panel.__index = Panel

local LIST = "almArea.almList"
local RETRY_SECONDS = 2
local MAX_RETRIES = 15
local ROWS_PER_UPDATE = 20  -- zoznam sa plni po castiach, nech jeden frame nenesie stovky widget volani

-- Internal: rozpocet rezu projekcie z configu almanachu
local function _budget()
  local cfg = sb2_config.load("/configs/sb2_almanac.config")
  return { clock = (type(os) == "table" and os.clock) or nil, ms = cfg.slice_ms, units = cfg.slice_units }
end

-- Internal: pocas projekcie bezi panel kazdy tik (inak by 30 rezov trvalo sekundy)
local function _fast(self, on)
  if self.env.set_fast then self.env.set_fast(on) end
end

-- Public API (stable)
-- env = { T, ui, metrics, widget, log, set_text, set_empty(text|nil), send_universe(args) -> promise|nil,
--         send_object() -> promise|nil, station_id() -> string|nil, item_name(id), station_name(id),
--         faction_name(id), is_active() }
function sb2_almanac_panel.new(env)
  sb2_util.require(type(env) == "table" and type(env.T) == "function" and type(env.send_universe) == "function",
    "almanac panel: incomplete env")
  return setmetatable({ env = env, filter = "all", reply = nil, state = nil, price = nil, rows = {}, job = nil,
    retry_in = nil, retries = 0 }, Panel)
end

local function _viewCtx(self)
  local env = self.env
  return { T = env.T, item = env.item_name, faction = env.faction_name, colors = env.ui.colors,
    -- bez surovych id: meno planety, inak meno z registracie, inak vseobecny popis
    station = function(id, display)
      local name = env.station_name(id)
      if name == id then name = display or env.T("almanac.unknownStation") end
      return name
    end }
end

local function _note(self, key)
  self.fill = nil
  self.env.widget.clearListItems(LIST)
  self.rows = {}
  self.env.set_empty(self.env.T(key))
  self.env.set_text("reasonLabel", "")
  self.env.set_text("statusLabel", self.env.T(key))
end

-- Public API (stable)
function Panel:render()
  if not self.env.is_active() then return end
  local reply = self.reply
  if reply == nil then _note(self, self.note_key or "almanac.state.computing"); return end
  local env, T = self.env, self.env.T
  local ok, rows = pcall(sb2_almanac_view.rows, reply, self.price, _viewCtx(self), self.filter)
  if not ok then
    env.log("almanac view failed: " .. tostring(rows))
    _note(self, "almanac.state.failed")
    return
  end
  env.widget.clearListItems(LIST)
  self.rows, self.fill = rows, 1
  _fast(self, true)
  env.set_empty(nil)
  env.set_text("reasonLabel", T("almanac.selectHint"))
  local status = T("almanac.title", reply.day, reply.day + reply.horizon)
  if reply.stale then status = T("almanac.state.stale") end
  env.set_text("statusLabel", status)
end

-- Internal: dalsia davka riadkov zoznamu
local function _fill(self)
  local env, T, rows = self.env, self.env.T, self.rows
  local last = math.min(#rows, self.fill + ROWS_PER_UPDATE - 1)
  for i = self.fill, last do
    local r = rows[i]
    local base = LIST .. "." .. env.widget.addListItem(LIST)
    env.widget.setData(base, i)
    local tag = (env.ui.almanacTagColors[r.section] or "") .. T("almanac.tag." .. r.section) .. "^reset;"
    local text = sb2_market_view.fitText(r.label, env.ui.facTextPx, env.metrics)
    if r.note then text = env.ui.colors.flat .. text .. "^reset;" end
    local two = r.reason ~= nil
    env.widget.setText(base .. ".tag", two and tag or "")
    env.widget.setText(base .. ".tagSingle", two and "" or tag)
    env.widget.setText(base .. ".label", two and text or "")
    env.widget.setText(base .. ".reason", two and sb2_market_view.fitText(r.reason, env.ui.facReasonPx, env.metrics) or "")
    env.widget.setText(base .. ".single", two and "" or text)
  end
  self.fill = last < #rows and last + 1 or nil
  if self.fill == nil and self.job == nil then _fast(self, false) end
end

-- Internal: odosle obe ziadosti; bez id stanice (breakdown este nedosiel) sa pocka v step()
local function _send(self)
  self.note_key, self.price, self.job, self.state, self.waiting = nil, nil, nil, nil, nil
  _fast(self, false)
  self.universe_promise, self.object_promise = nil, nil
  local station_id = self.env.station_id()
  if station_id == nil then
    self.reply, self.note_key, self.waiting = nil, "almanac.state.computing", true
  else
    self.universe_promise = self.env.send_universe({ v = 1, station_id = station_id })
    if self.universe_promise == nil then
      self.reply, self.note_key = nil, "almanac.state.no_host"
    else
      self.object_promise = self.env.send_object()
    end
  end
  self:render()
end

-- Public API (stable): otvorenie zalozky / Obnovit
function Panel:request()
  self.retries, self.retry_in = 0, nil
  _send(self)
end

local function _onForecast(self, reply)
  if type(reply) == "table" and reply.ok == true and type(reply.supply) == "table" then
    self.reply, self.retries = reply, 0
    return
  end
  local reason = type(reply) == "table" and reply.reason or "no_host"
  self.reply = nil
  if reason ~= "disabled" and reason ~= "computing" and reason ~= "unknown_station" and reason ~= "failed" then
    reason = reason == "no_host" and "no_host" or "failed"
  end
  self.note_key = "almanac.state." .. reason
  if reason == "computing" and self.retries < MAX_RETRIES then
    self.retries, self.retry_in = self.retries + 1, RETRY_SECONDS
  end
end

local function _done(promise)
  if promise == nil or not promise:finished() then return false end
  return true, promise:succeeded() and promise:result() or nil
end

-- Internal: cenova cast, ked su obe odpovede
local function _startJob(self)
  if self.reply == nil or self.state == nil or self.price ~= nil or self.job ~= nil then return end
  if self.state.ok ~= true then
    self.price = { error = "almanac.price.no_market" }
    self:render()
    return
  end
  local ok, job = pcall(function()
    self.ctx = self.ctx or sb2_almanac_price.context(self.env.log)
    return sb2_almanac_price.newJob(self.state.state, self.reply, self.ctx, _budget())
  end)
  if ok then
    self.job = job
    _fast(self, true)
  else
    self.env.log("almanac price projection failed: " .. tostring(job))
    self.price = { error = "almanac.price.failed" }
    self:render()
  end
end

-- Public API (stable): volane z update panelu
function Panel:step(dt)
  if self.waiting and self.env.station_id() ~= nil and self.env.is_active() then _send(self) end
  if self.retry_in ~= nil then
    self.retry_in = self.retry_in - (dt or 0)
    if self.retry_in <= 0 then
      self.retry_in = nil
      if self.env.is_active() then _send(self) end
    end
  end
  local changed = false
  local done, value = _done(self.universe_promise)
  if done then
    self.universe_promise = nil
    _onForecast(self, value)
    changed = true
  end
  done, value = _done(self.object_promise)
  if done then
    self.object_promise = nil
    self.state = type(value) == "table" and value or { ok = false }
  end
  if changed then self:render()
  elseif self.fill ~= nil then
    if self.env.is_active() then _fill(self) else self.fill = nil end
  end
  if self.job ~= nil then
    local ok, finished = pcall(self.job.step)
    if not ok then
      self.env.log("almanac price projection failed: " .. tostring(finished))
      self.job, self.price = nil, { error = "almanac.price.failed" }
      _fast(self, false)
      self:render()
    elseif finished then
      self.price, self.job = self.job.result, nil
      _fast(self, false)
      self:render()
    end
  else
    _startJob(self)
  end
end

-- Public API (stable)
function Panel:select()
  local selected = self.env.widget.getListSelected(LIST)
  if selected == nil then return end
  local index = tonumber(self.env.widget.getData(LIST .. "." .. selected))
  local row = index and self.rows[index] or nil
  if row == nil then return end
  local lines = {}
  local width = self.env.ui.almanacDetailPx
  for line in ((row.detail or row.label) .. "\n"):gmatch("(.-)\n") do
    if #lines < self.env.ui.almanacDetailRows then
      lines[#lines + 1] = sb2_market_view.fitText(line, width, self.env.metrics)
    end
  end
  self.env.set_text("reasonLabel", table.concat(lines, "\n"))
end

-- Public API (stable)
function Panel:setFilter(filter)
  self.filter = filter
  self:render()
end

_G["sb2_almanac_panel"] = sb2_almanac_panel
return sb2_almanac_panel
