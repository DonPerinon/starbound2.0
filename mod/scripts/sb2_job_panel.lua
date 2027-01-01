-- mod/scripts/sb2_job_panel.lua
-- UI nastenky zakaziek (docs/quests-bosses-arenas.md 3.1-3.5): zoznam kariet zo vsetkych zdrojov, detail s
-- "Preco / Po splneni / Bez zasahu", jedno akcne tlacidlo (odovzdat / prijat / sledovat) a filter. Widgety su
-- rovnake ako mal zoznam zmluv (conArea.conList, conDetail, conHandIn) + conFilter; odovzdanie robi
-- sb2_contract_panel, prijatie bounty sb2_bounty_accept, prieskum cien report sb2.universe.jobReport.
-- Used by: objects/sb2_market/sb2_market_pane.lua (zalozka Zakazky), interface/scripted/sb2_jobs (obchodnik F15, uradnik)
-- Performance: cold path (odpoved servera, klik); step() bez prace = niekolko porovnani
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
local sb2_contract_view = sb2_load("sb2_contract_view")
local sb2_contract_panel = sb2_load("sb2_contract_panel")
local sb2_eventlog_view = sb2_load("sb2_eventlog_view")
local sb2_host_protocol = sb2_load("sb2_host_protocol")

local sb2_job_panel = {}
local Panel = {}
Panel.__index = Panel

sb2_job_panel.PLAYER_PROPERTY = "sb2_job_player" -- { paid = { report_id }, done = { job_id = true } }
sb2_job_panel.PAID_RING = 64
sb2_job_panel.TRACK_QUEST = "sb2_job_track"
sb2_job_panel.FILTERS = { "all", "here", "trade", "combat" }
local DETAIL_MAX_LINES = 9
local unpack = unpack or table.unpack -- Lua 5.1 global vs 5.2+ table.unpack

-- Public API (stable)
-- Text jedneho riadku karty v jazyku hraca: { key, args } -> string.
-- names = { faction = fn(id), category = fn(id), item = fn(id), station = fn(id) }
function sb2_job_panel.line(T, names, l)
  local args = {}
  for i = 1, #(l.args or {}) do
    local a = l.args[i]
    if type(a) == "table" then
      local resolve = names[a.t]
      args[i] = tostring(resolve and resolve(a.v) or a.v)
    else
      args[i] = a
    end
  end
  return T(l.key, unpack(args))
end

-- Public API (stable): karty po filtri (poradie servera ostava)
function sb2_job_panel.filter(cards, filter)
  local out = {}
  for i = 1, #cards do
    local c = cards[i]
    local keep = filter == "all" or (filter == "here" and c.here == true)
    if not keep then
      for _, tag in ipairs(c.tags or {}) do
        if tag == filter then keep = true end
      end
    end
    if keep then out[#out + 1] = c end
  end
  return out
end

-- Public API (stable)
-- env = { T, ui = { conTextPx, conDetailPx, stationWidth }, metrics, items, set_text, set_empty, log, is_active,
--   station_id() -> string|nil, faction_name(id), client (sb2_contract_client|nil), giver, faction?,
--   send(msg, args) -> promise|nil, uuid(), player_name(), bounty = { preview(offers), accept(offer) -> job with
--   :step(), is_accepted(id) } | nil, pay(px), track = { start(params), has(job_id) } | nil,
--   get_property(k), set_property(k, v) }
function sb2_job_panel.new(env)
  sb2_util.require(type(env) == "table" and type(env.T) == "function" and type(env.ui) == "table"
    and type(env.send) == "function" and type(env.set_text) == "function" and type(env.set_empty) == "function"
    and type(env.log) == "function" and type(env.station_id) == "function", "job panel: incomplete env")
  local self = setmetatable({ env = env, cards = nil, day = 0, rows = {}, selected = nil, selected_id = nil,
    error_key = nil, filter_index = 1, pending = nil, queue = {}, gen = nil, rewards = {}, unavailable = {} }, Panel)
  self.contract = sb2_contract_panel.new({ T = env.T, ui = env.ui, metrics = env.metrics, items = env.items,
    client = env.client, set_text = env.set_text, set_empty = env.set_empty, log = env.log,
    is_active = env.is_active, station_id = env.station_id, faction_name = env.faction_name })
  return self
end

-- Internal: spravy idu po jednej (vlastny promise, nezavisly od panela)
local function _send(self, kind, msg, args, extra)
  self.queue[#self.queue + 1] = { kind = kind, msg = msg, args = args, extra = extra }
end

local function _pump(self)
  if self.pending ~= nil or self.queue[1] == nil then return end
  local item = table.remove(self.queue, 1)
  local ok, promise = pcall(self.env.send, item.msg, item.args)
  if not ok or promise == nil then
    if item.kind == "list" then self:onReply({ ok = false, error = "job.error.unavailable" }); return "render" end
    return
  end
  item.promise = promise
  self.pending = item
end

-- Public API (stable): vyziadaj karty (hrac je na stanici panelu, preto visit = videl jej ceny)
function Panel:request()
  for i = 1, #self.queue do
    if self.queue[i].kind == "list" then return end
  end
  self.error_key = nil
  local env = self.env
  _send(self, "list", sb2_host_protocol.UMSG.jobs, { giver = env.giver, faction = env.faction,
    station_id = env.station_id(), uuid = env.uuid and env.uuid() or nil, visit = env.station_id() ~= nil,
    tier = env.tier and env.tier() or nil })
  _pump(self)
end

local function _playerState(self)
  local s = self.env.get_property and self.env.get_property(sb2_job_panel.PLAYER_PROPERTY) or nil
  if type(s) ~= "table" then s = {} end
  s.paid = type(s.paid) == "table" and s.paid or {}
  s.done = type(s.done) == "table" and s.done or {}
  return s
end

-- Internal: prieskum cien na tejto stanici = nahlas splnenie (host deduplikuje podla report_id)
local function _autoReport(self)
  local env = self.env
  local uuid, station = env.uuid and env.uuid() or nil, env.station_id()
  if uuid == nil or station == nil or env.pay == nil then return end
  for _, c in ipairs(self.cards) do
    if c.src == "job" and c.exec == "visit" and c.station_id == station and c.status ~= "closed" then
      local report_id = "job:" .. c.ref .. ":" .. uuid
      _send(self, "report", sb2_host_protocol.UMSG.jobReport, { v = 1, job_id = c.ref, report_id = report_id, uuid = uuid,
        name = env.player_name and env.player_name() or nil, station_id = station }, { job_id = c.ref, report_id = report_id })
    end
  end
end

-- Internal: odpoved na report: vyplata raz (kruh report_id v property hraca)
local function _onReport(self, reply, extra)
  local env, T = self.env, self.env.T
  if type(reply) ~= "table" or reply.ok ~= true then
    local reason = type(reply) == "table" and reply.reason or nil
    env.log("job report refused: " .. tostring(reason))
    if reason == "taken" or reason == "closed" then env.set_text("statusLabel", T("job.error." .. reason)) end
    return
  end
  local state = _playerState(self)
  for i = 1, #state.paid do
    if state.paid[i] == extra.report_id then return end
  end
  state.paid[#state.paid + 1] = extra.report_id
  while #state.paid > sb2_job_panel.PAID_RING do table.remove(state.paid, 1) end
  state.done[extra.job_id] = true
  env.set_property(sb2_job_panel.PLAYER_PROPERTY, state) -- najprv znacka, potom vyplata
  local px = math.max(0, math.floor(tonumber(reply.reward_px) or 0))
  if px > 0 then env.pay(px) end
  env.set_text("statusLabel", reply.capped and T("job.capped") or T("job.paid", px))
end

-- Public API (stable): odpoved sb2.universe.jobs
function Panel:onReply(reply)
  if type(reply) == "table" and reply.ok == true and type(reply.cards) == "table" then
    self.cards, self.day, self.error_key = reply.cards, reply.day or 0, nil
    self.unavailable = reply.unavailable or {}
    local offers = {}
    for _, c in ipairs(self.cards) do
      if c.src == "bounty" then offers[#offers + 1] = c.offer end
    end
    self.rewards = (#offers > 0 and self.env.bounty) and self.env.bounty.preview(offers) or {}
    _autoReport(self)
  else
    self.cards = nil
    self.error_key = type(reply) == "table" and reply.error or "job.error.unavailable"
  end
end

local function _names(self)
  local env, T = self.env, self.env.T
  return { faction = env.faction_name, category = function(id) return T("event.category." .. id) end,
    item = env.items.name, station = function(v) return v end, cause = function(id) return T("oe.cause." .. id) end }
end

local function _lines(self, list)
  local parts = {}
  for i = 1, #list do parts[#parts + 1] = sb2_job_panel.line(self.env.T, _names(self), list[i]) end
  return table.concat(parts, "; ")
end

local function _stationName(self, c)
  return sb2_eventlog_view.truncate(tostring(c.station_name or c.station_id), self.env.ui.stationWidth)
end

local function _title(self, c)
  local T = self.env.T
  local tag = (c.tags and (c.tags[1] == "trade" or c.tags[1] == "combat")) and c.tags[1] or "other"
  return T("job.title", T("job.tag." .. tag), T("job.kind." .. c.kind), _stationName(self, c))
end

local function _time(self, c)
  local T = self.env.T
  if c.seconds_left then return T("job.time", sb2_contract_view.playTime(c.seconds_left)) end
  return c.expires_day and T("job.until", c.expires_day) or ""
end

local function _reward(self, c)
  local T, r = self.env.T, c.reward or {}
  if r.preview == "bounty" then
    local p = self.rewards[c.ref]
    return p and T("job.reward.bounty", p.money, p.credits or 0) or T("job.reward.unknown")
  end
  if r.preview == "none" then return T("job.reward.none") end
  if r.unit then return T("job.reward.unit", r.px) end
  return T("job.reward.total", r.px or 0)
end

local function _payer(self, c)
  local T, r = self.env.T, c.reward or {}
  if r.paid_by == "issuer" and c.issuer then return T("job.payer.issuer", self.env.faction_name(c.issuer)) end
  return T(r.paid_by == "bounty" and "job.payer.bounty" or "job.payer.neutral")
end

local function _accepted(self, c)
  return c.src == "bounty" and self.env.bounty ~= nil and self.env.bounty.is_accepted(c.ref)
end

-- Public API (stable): akcia karty -> "hand_in"|"accept"|"track"|nil a pocet kusov pre odovzdanie
function Panel:action(c)
  if c == nil then return nil end
  if c.src == "contract" then
    local n = self.contract:handInCount(c.contract)
    if n > 0 then return "hand_in", n end
    return nil
  end
  if c.src == "bounty" then
    if self.env.bounty ~= nil and self.gen == nil and not _accepted(self, c) then return "accept" end
    return nil
  end
  if c.src == "job" then
    if c.accept == "commit" and c.status == "open" then return "accept" end
    local track = self.env.track
    if track ~= nil and c.station_id ~= self.env.station_id() and type(c.coords) == "table" and not track.has(c.ref) then
      return "track"
    end
  end
  return nil
end

local function _renderDetail(self)
  local env, T = self.env, self.env.T
  local c = self.selected and self.rows[self.selected] or nil
  local action, count = self:action(c)
  pcall(widget.setVisible, "conHandIn", env.is_active() and action ~= nil)
  if action == "hand_in" then env.set_text("conHandIn", T("contract.handIn", count))
  elseif action ~= nil then env.set_text("conHandIn", T("job.button." .. action)) end
  if c == nil then
    local hint = { T("job.selectHint") }
    for _, src in ipairs(self.unavailable) do hint[#hint + 1] = T("job.unavailable", T("job.src." .. src)) end
    env.set_text("conDetail", table.concat(hint, "\n"))
    return
  end
  local why = sb2_job_panel.line(T, _names(self), c.why)
  if c.why.chain and c.why.chain[1] and c.why.chain[1].n then why = why .. " " .. T("job.card.log", c.why.chain[1].n) end
  local blocks = { why }
  if #c.effects > 0 then blocks[#blocks + 1] = T("job.card.effect", _lines(self, c.effects)) end
  if #c.unattended > 0 then blocks[#blocks + 1] = T("job.card.unattended", _lines(self, c.unattended)) end
  local competition = {}
  if #c.competition > 0 then competition[1] = _lines(self, c.competition) end
  if _accepted(self, c) then competition[#competition + 1] = T("job.comp.you") end
  if c.src == "contract" and c.contract.rep_blocked then competition[#competition + 1] = T("contract.error.standing") end
  if #competition > 0 then blocks[#blocks + 1] = T("job.card.competition", table.concat(competition, "; ")) end
  local footer = c.src == "orbital" and { _reward(self, c), _time(self, c) }
    or { _reward(self, c), _payer(self, c), _time(self, c) }
  blocks[#blocks + 1] = table.concat(footer, "  |  ")
  -- kazdy blok dostane aspon jeden riadok; co sa nezmesti, skrati sa na konci bloku
  local out = {}
  for i = 1, #blocks do
    local wrapped = sb2_market_view.wrapText(blocks[i], env.ui.conDetailPx, env.metrics, "", "  ")
    local room = DETAIL_MAX_LINES - #out - (#blocks - i)
    for k = 1, math.min(#wrapped, room) do
      local line = wrapped[k]
      if k == room and wrapped[k + 1] then
        line = sb2_market_view.fitText(line .. " " .. wrapped[k + 1], env.ui.conDetailPx, env.metrics)
      end
      out[#out + 1] = line
    end
  end
  env.set_text("conDetail", table.concat(out, "\n"))
end

local function _render(self)
  local env, T = self.env, self.env.T
  widget.clearListItems("conArea.conList")
  self.rows, self.selected = {}, nil
  pcall(widget.setVisible, "conHandIn", false)
  env.set_text("conFilter", T("job.filter." .. sb2_job_panel.FILTERS[self.filter_index]))
  if self.cards == nil then
    local note = self.error_key and T(self.error_key) or T("market.loading")
    env.set_empty(note)
    env.set_text("conDetail", "")
    env.set_text("statusLabel", note)
    return
  end
  local rows = sb2_job_panel.filter(self.cards, sb2_job_panel.FILTERS[self.filter_index])
  local selected_item = nil
  for i = 1, #rows do
    local c = rows[i]
    local item = widget.addListItem("conArea.conList")
    local base = "conArea.conList." .. item
    widget.setData(base, i)
    widget.setText(base .. ".title", sb2_market_view.fitText(_title(self, c), env.ui.conTextPx, env.metrics))
    local reward = c.src == "bounty" and not self.rewards[c.ref] and T("job.row.bounty_reward") or _reward(self, c)
    widget.setText(base .. ".sub", sb2_market_view.fitText(
      T("job.row.sub", reward, c.here and T("job.row.here") or _time(self, c)), env.ui.conTextPx, env.metrics))
    if c.item then
      local icon, scale = env.items.icon(c.item)
      widget.setImage(base .. ".icon", icon)
      if scale then widget.setImageScale(base .. ".icon", scale) end
    end
    if c.id == self.selected_id then self.selected, selected_item = i, item end
  end
  self.rows = rows
  if selected_item ~= nil and type(widget.setListSelected) == "function" then
    pcall(widget.setListSelected, "conArea.conList", selected_item)
  end
  env.set_empty(#rows == 0 and T("job.empty") or nil)
  _renderDetail(self)
  env.set_text("statusLabel", T("job.statusLine", self.day, #rows))
end

-- Public API (stable): prekresli; chyba v datach = log + market.error, panel nespadne
function Panel:render()
  local ok, err = pcall(_render, self)
  if not ok then
    self.env.log("job board view failed: " .. tostring(err))
    self.env.set_text("statusLabel", self.env.T("market.error"))
  end
end

local function _safeDetail(self)
  local ok, err = pcall(_renderDetail, self)
  if not ok then self.env.log("job detail failed: " .. tostring(err)) end
end

-- Public API (stable): callback zoznamu
function Panel:select()
  local item = widget.getListSelected("conArea.conList")
  if item == nil then return end
  self.selected = tonumber(widget.getData("conArea.conList." .. item))
  self.selected_id = self.selected and self.rows[self.selected] and self.rows[self.selected].id or nil
  _safeDetail(self)
end

-- Public API (stable): callback tlacidla filtra
function Panel:cycleFilter()
  self.filter_index = self.filter_index % #sb2_job_panel.FILTERS + 1
  self:render()
end

-- Internal: sledovaci quest (titul, text a ciel v jazyku hraca)
local function _startTrack(self, job_id, kind, station_name, coords)
  local T = self.env.T
  if self.env.track == nil then return end
  local ok, err = pcall(self.env.track.start, { job_id = job_id, title = T("job.kind." .. kind) .. ": " .. station_name,
    text = T("job.track.text", station_name), objective = T("job.track.objective", station_name), system = coords })
  if not ok then
    self.env.log("cannot start the tracking quest: " .. tostring(err))
    self.env.set_text("statusLabel", T("job.error.failed"))
    return false
  end
  return true
end

-- Public API (stable): callback akcneho tlacidla
function Panel:handIn()
  local env, T = self.env, self.env.T
  local c = self.selected and self.rows[self.selected] or nil
  local action = self:action(c)
  if action == "hand_in" then
    self.contract.rows, self.contract.selected = { c.contract }, 1
    self.contract:handIn()
    return
  end
  if action == "accept" and c.src == "bounty" then
    local ok, job = pcall(env.bounty.accept, c.offer)
    if not ok then
      env.log("cannot accept the bounty: " .. tostring(job))
      env.set_text("statusLabel", T("job.error.failed"))
      return
    end
    self.gen = job
    env.set_text("statusLabel", T("job.working"))
  elseif action == "accept" then
    _send(self, "accept", sb2_host_protocol.UMSG.jobAccept, { v = 1, job_id = c.ref, uuid = env.uuid(),
      name = env.player_name and env.player_name() or nil })
    _pump(self)
  elseif action == "track" then
    if _startTrack(self, c.ref, c.kind, _stationName(self, c), c.coords) then env.set_text("statusLabel", T("job.tracking")) end
  end
  _safeDetail(self)
end

-- Internal: odpoved na rozpracovanu spravu; true = prekresli zoznam
local function _finish(self)
  local p = self.pending
  if p == nil or not p.promise:finished() then return false end
  self.pending = nil
  local reply
  if p.promise:succeeded() then reply = p.promise:result()
  else self.env.log(p.kind .. " request failed: " .. tostring(p.promise:error())) end
  if p.kind == "list" then
    self:onReply(reply or { ok = false, error = "job.error.unavailable" })
    return true
  elseif p.kind == "report" then
    _onReport(self, reply, p.extra)
  elseif p.kind == "accept" then
    local T = self.env.T
    if type(reply) ~= "table" or reply.ok ~= true then
      self.env.set_text("statusLabel", T("job.error.failed"))
    else
      local t = reply.track
      _startTrack(self, t.job_id, t.kind, t.station_name, t.coords)
      self.env.set_text("statusLabel", T("job.accepted"))
      self:request()
    end
  end
  return false
end

-- Public API (stable): volaj z update(dt)
function Panel:step(dt)
  if self.contract:step(dt) then self:request() end
  if self.gen ~= nil then
    local result = self.gen:step()
    if result ~= nil then
      self.gen = nil
      self.env.set_text("statusLabel", self.env.T(result == "started" and "job.accepted" or "job.error.failed"))
      if self.env.is_active() then _safeDetail(self) end
    end
  end
  local redraw = _finish(self)
  if _pump(self) == "render" then redraw = true end
  if redraw and self.env.is_active() then self:render() end
end

-- Public API (stable)
-- Cast env, ktora je v kazdom ScriptPane rovnaka (engine API); `env` dostane chybajuce polia.
function sb2_job_panel.engineEnv(env)
  env.send = env.send or function(msg, args)
    if type(universe) ~= "table" or type(universe.sendServerUniverseMessage) ~= "function" then return nil end
    return universe.sendServerUniverseMessage(msg, args)
  end
  env.uuid = function() local ok, v = pcall(player.uniqueId); return ok and v or nil end
  env.player_name = function() local ok, v = pcall(function() return world.entityName(player.id()) end); return ok and v or nil end
  env.pay = function(px) player.addCurrency("money", px) end
  env.tier = function() local ok, v = pcall(world.threatLevel); return ok and v or nil end
  env.get_property = function(k) local v = player.getProperty(k); return v end
  env.set_property = function(k, v) player.setProperty(k, v) end
  env.track = {
    has = function(job_id) local ok, v = pcall(player.hasQuest, "sb2jt_" .. job_id); return ok and v == true end,
    start = function(p)
      player.startQuest({ questId = "sb2jt_" .. p.job_id, templateId = sb2_job_panel.TRACK_QUEST,
        parameters = { sb2 = { type = "json", job_id = p.job_id, title = p.title, text = p.text, objective = p.objective,
          system = p.system }, text = { type = "json", tags = {} } } }, player.serverUuid())
    end,
  }
  local ok, err = pcall(function()
    require("/scripts/sb2_bounty_config.lua")
    require("/scripts/sb2_bounty_client.lua")
    require("/scripts/sb2_bounty_accept.lua")
    local cfg = _G.sb2_bounty_config.load()
    if not _G.sb2_bounty_client.init() then return end
    env.bounty = {
      preview = function(offers) return _G.sb2_bounty_accept.previewRewards(offers, cfg) end,
      accept = _G.sb2_bounty_accept.start,
      is_accepted = _G.sb2_bounty_client.isAccepted,
    }
  end)
  if not ok then env.log("accepting faction bounties is off here: " .. tostring(err)) end
  return env
end

_G["sb2_job_panel"] = sb2_job_panel
return sb2_job_panel
