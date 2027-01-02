-- mod/scripts/sb2_contract_panel.lua
-- Spolocna UI logika zoznamu zmluv (widgety conArea.conList, conDetail, conHandIn): zoznam, detail s dovodom
-- a predpovedou, odovzdanie cez sb2_contract_client. Requesty (sb2.universe.contracts) posiela volajuci panel.
-- Used by: objects/sb2_market/sb2_market_pane.lua, interface/scripted/sb2_contracts/sb2_contracts.lua
-- Performance: cold path (odpoved servera, klik v zozname)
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
local sb2_eventlog_view = sb2_load("sb2_eventlog_view")
local sb2_i18n = sb2_load("sb2_i18n")
local sb2_commodity_groups = sb2_load("sb2_commodity_groups")

local sb2_contract_panel = {}
local Panel = {}
Panel.__index = Panel

-- Public API (stable)
-- Nazvy a ikony itemov s cache. ui = { itemIconFallback, itemIconMax }. Vrati { name(id), icon(id) -> path, scale|nil }.
function sb2_contract_panel.newItemCatalog(ui, log)
  local cache = {}
  -- zaznam skupiny komodit ("sb2grp_*") nie je item: ikona zastupcu, nazov z i18n (podla aktualneho jazyka)
  local function groupIconItem(group)
    local gok, data = pcall(sb2_commodity_groups.data)
    return gok and data.cfg.groups[group] and data.cfg.groups[group].icon or nil
  end
  local function info(item_id)
    local e = cache[item_id]
    if e ~= nil then return e end
    local group = sb2_commodity_groups.groupOfEntry(item_id)
    local ok, cfg = pcall(root.itemConfig, group and groupIconItem(group) or item_id)
    if not ok or type(cfg) ~= "table" then cfg = nil end
    local raw = cfg and type(cfg.config) == "table" and cfg.config.shortdescription or nil
    local icon, found = sb2_market_view.itemIconPath(cfg, ui.itemIconFallback)
    e = { name = sb2_market_view.cleanName(raw, item_id), icon = icon, found = found, sized = false, scale = nil }
    cache[item_id] = e
    return e
  end
  return {
    name = function(item_id)
      return sb2_commodity_groups.displayName(item_id, sb2_i18n.t) or info(item_id).name
    end,
    -- velkost obrazka sa overi raz na polozku
    icon = function(item_id)
      local e = info(item_id)
      if not e.sized then
        e.sized = true
        if e.found then
          local size_ok, size = pcall(root.imageSize, e.icon)
          if size_ok then
            e.scale = sb2_market_view.iconScale(size, ui.itemIconMax)
          else
            e.found, e.icon = false, ui.itemIconFallback
          end
        end
        if not e.found then log("no inventory icon for item " .. tostring(item_id) .. ", using generic icon") end
      end
      return e.icon, e.scale
    end,
  }
end

-- Public API (stable)
-- env = { T(key, ...), ui = { conTextPx, conDetailPx, stationWidth }, metrics, items (catalog),
--         set_text(widget, text), set_empty(text|nil), log(msg), is_active() -> bool, station_id() -> string|nil,
--         faction_name(id) -> string, client (sb2_contract_client|nil), only_station (bool) }
function sb2_contract_panel.new(env)
  sb2_util.require(type(env) == "table" and type(env.T) == "function" and type(env.ui) == "table"
    and type(env.items) == "table" and type(env.set_text) == "function" and type(env.set_empty) == "function"
    and type(env.log) == "function" and type(env.is_active) == "function" and type(env.station_id) == "function"
    and type(env.faction_name) == "function", "contract panel: incomplete env")
  return setmetatable({ env = env, client = env.client, list = nil, day = 0, rows = {}, selected = nil,
    error_key = nil }, Panel)
end

-- Public API (stable): odpoved sb2.universe.contracts (alebo { ok = false, error = kluc })
function Panel:onReply(reply)
  if type(reply) == "table" and reply.ok == true and type(reply.contracts) == "table" then
    self.list, self.day, self.error_key = reply.contracts, reply.day or 0, nil
  else
    self.list = nil
    self.error_key = type(reply) == "table" and reply.error or "contract.error.unavailable"
  end
end

-- Public API (stable): kolko kusov moze hrac odovzdat (0 = nic / ina stanica / uzavreta)
function Panel:handInCount(c)
  if c == nil or c.status ~= "open" or c.station_id ~= self.env.station_id() or self.client == nil then return 0 end
  -- exactMatch=false: jedlo z buildfood.lua ma vzdy parameters.timeToRot; musi sediet s consumeItem v kliente
  local ok, have = pcall(player.hasCountOfItem, { name = c.item, count = 1 }, false)
  if not ok or type(have) ~= "number" then return 0 end
  return math.max(0, math.min(have, c.remaining - (c.reserved or 0), self.client.env.cfg.claims.max_units_per_claim))
end

function Panel:whyText(why)
  local T, p = self.env.T, why.params or {}
  local category = p.category and T("event.category." .. p.category) or ""
  if why.key == "contract.why.shortage" then return T(why.key, category, p.pct or 0) end
  if why.key == "contract.why.shortage_blockade" then return T(why.key, self.env.faction_name(p.faction), category, p.pct or 0) end
  if why.key == "contract.why.blockade" then return T(why.key, self.env.faction_name(p.faction), p.since or 0) end
  if why.key == "contract.why.war_supply" then
    return T(why.key, self.env.faction_name(p.owner), self.env.faction_name(p.faction), category, p.pct or 0)
  end
  return T(why.key)
end

local function _stationName(self, c)
  return sb2_eventlog_view.truncate(tostring(c.station_name or c.station_id), self.env.ui.stationWidth)
end

-- Internal: detail vybranej zmluvy + tlacidlo odovzdania
local function _renderDetail(self)
  local env, T = self.env, self.env.T
  local c = self.selected and self.rows[self.selected] or nil
  local count = self:handInCount(c)
  pcall(widget.setVisible, "conHandIn", env.is_active() and count > 0)
  if count > 0 then env.set_text("conHandIn", T("contract.handIn", count)) end
  if c == nil then
    env.set_text("conDetail", T("contract.selectHint"))
    return
  end
  local lines = { self:whyText(c.why) }
  lines[#lines + 1] = c.issuer and T("contract.card.issuer", env.faction_name(c.issuer)) or T("contract.card.neutral")
  -- reputacia (docs/faction-reputation.md 6.3): zakaz / bonus k vyplate a predpoved bodov za moj podiel
  if c.status == "open" then
    local rep = {}
    if c.company_tithe then rep[#rep + 1] = T("contract.card.tithe", sb2_util.round(c.company_tithe * 100)) end
    if c.rep_blocked then rep[#rep + 1] = T("contract.error.standing") end
    if c.rep_bonus then rep[#rep + 1] = T("contract.card.rep_bonus", sb2_util.round(c.rep_bonus * 100)) end
    local p = c.rep_points
    if p ~= nil then
      local share = math.min(1, (count > 0 and count or c.remaining) / math.max(1, c.quantity))
      local function points(faction, value)
        local n = value and faction and sb2_util.round(value * share) or 0
        if n ~= 0 then rep[#rep + 1] = T("contract.card.rep_effect", env.faction_name(faction), n) end
      end
      points(c.issuer, p.issuer)
      points(p.faction, p.blockader)
    end
    if #rep > 0 then lines[#lines] = lines[#lines] .. "  |  " .. table.concat(rep, ", ") end
  end
  if c.status == "open" then
    local p = sb2_contract_view.predict(c, count > 0 and count or c.remaining)
    lines[#lines + 1] = T("contract.card.effect", count > 0 and count or c.remaining, p.price_pct, p.days)
      .. (c.issuer and T("contract.card.influence", env.faction_name(c.issuer), tostring(p.influence_pct)) or "")
  end
  if c.lost_convoy then
    lines[#lines + 1] = T("contract.card.convoy_lost", c.lost_convoy.from, c.lost_convoy.count)
  end
  if c.convoys and c.convoys[1] then
    local v = c.convoys[1]
    lines[#lines + 1] = v.risk and T("contract.card.convoy_risk", v.count, v.day, v.risk)
      or T("contract.card.convoy", v.count, v.day)
  elseif c.status == "open" and c.station_id ~= env.station_id() then
    lines[#lines + 1] = T("contract.card.elsewhere", _stationName(self, c))
  end
  local names = sb2_util.sortedKeys(c.contributions or {})
  if #names > 0 then
    for i = 1, #names do names[i] = names[i] .. " " .. c.contributions[names[i]] end
    lines[#lines + 1] = T("contract.card.delivered", table.concat(names, ", "))
  end
  local out = {}
  for i = 1, math.min(#lines, 5) do out[i] = sb2_market_view.fitText(lines[i], env.ui.conDetailPx, env.metrics) end
  env.set_text("conDetail", table.concat(out, "\n"))
end

local function _render(self)
  local env, T = self.env, self.env.T
  widget.clearListItems("conArea.conList")
  self.rows = {}
  self.selected = nil
  pcall(widget.setVisible, "conHandIn", false)
  if self.list == nil then
    local note = self.error_key and T(self.error_key) or T("market.loading")
    env.set_empty(note)
    env.set_text("conDetail", "")
    env.set_text("statusLabel", note)
    return
  end
  -- stanica tohto panelu prva, potom poradie servera (otvorene podla terminu)
  local station = env.station_id()
  local rows, rest = {}, {}
  for _, c in ipairs(self.list) do
    if c.station_id == station then
      rows[#rows + 1] = c
    elseif not env.only_station then
      rest[#rest + 1] = c
    end
  end
  for i = 1, #rest do rows[#rows + 1] = rest[i] end
  local open, closed = 0, 0
  for i = 1, #rows do
    local c = rows[i]
    local base = "conArea.conList." .. widget.addListItem("conArea.conList")
    widget.setData(base, i)
    local state
    if c.status == "open" then
      open = open + 1
      state = T("contract.card.time", sb2_contract_view.playTime(c.seconds_left or 0))
    else
      closed = closed + 1
      state = T("contract.status." .. c.status)
    end
    local over = c.ref_price > 0 and sb2_util.round((c.unit_reward / c.ref_price - 1) * 100) or 0
    local title = T("contract.card.title", _stationName(self, c), env.items.name(c.item), c.quantity, c.remaining)
    widget.setText(base .. ".title", sb2_market_view.fitText(title, env.ui.conTextPx, env.metrics))
    widget.setText(base .. ".sub", sb2_market_view.fitText(
      T("contract.card.sub", c.unit_reward, over, c.ref_price, state), env.ui.conTextPx, env.metrics))
    local icon, scale = env.items.icon(c.item)
    widget.setImage(base .. ".icon", icon)
    if scale then widget.setImageScale(base .. ".icon", scale) end
  end
  self.rows = rows
  env.set_empty(#rows == 0 and T("contract.empty") or nil)
  _renderDetail(self)
  env.set_text("statusLabel", T("contract.statusLine", self.day, open, closed))
end

-- Public API (stable): prekresli zoznam; chyba v datach = log + market.error, panel nespadne
function Panel:render()
  local ok, err = pcall(_render, self)
  if not ok then
    self.env.log("contract view failed: " .. tostring(err))
    self.env.set_text("statusLabel", self.env.T("market.error"))
  end
end

-- Public API (stable): callback zoznamu
function Panel:select()
  local selected = widget.getListSelected("conArea.conList")
  if selected == nil then return end
  self.selected = tonumber(widget.getData("conArea.conList." .. selected))
  local ok, err = pcall(_renderDetail, self)
  if not ok then self.env.log("contract detail failed: " .. tostring(err)) end
end

-- Public API (stable): callback tlacidla odovzdania
function Panel:handIn()
  local env, T = self.env, self.env.T
  local c = self.selected and self.rows[self.selected] or nil
  local count = self:handInCount(c)
  if count < 1 then return end
  local who = { name = "?", uuid = "?" }
  pcall(function() who.uuid = player.uniqueId(); who.name = world.entityName(player.id()) or "?" end)
  local ok, started, why = pcall(self.client.handIn, self.client, c, env.station_id(), count, who)
  if not ok then
    env.log("hand-in failed: " .. tostring(started))
    env.set_text("statusLabel", T("market.error"))
  elseif not started then
    env.set_text("statusLabel", T("contract.error." .. tostring(why)))
  else
    env.set_text("statusLabel", T("market.loading"))
  end
end

-- Public API (stable): volaj z update(dt); true = dodavka vyplatena (volajuci obnovi zoznam)
function Panel:step(dt)
  if self.client == nil then return false end
  local env, T = self.env, self.env.T
  local ok, ev = pcall(self.client.step, self.client, dt)
  if not ok then
    env.log("contract hand-in step failed, off for this pane: " .. tostring(ev))
    self.client = nil
    return false
  end
  if ev == nil then return false end
  if ev.type == "consumed" then env.set_text("statusLabel", T("contract.consumed", ev.count))
  elseif ev.type == "refused" then env.set_text("statusLabel", T("contract.error." .. tostring(ev.reason)))
  elseif ev.type == "retry" then env.set_text("statusLabel", T("contract.retry"))
  elseif ev.type == "paid" then
    env.set_text("statusLabel", ev.company_part and T("contract.paidCompany", ev.payout, ev.company_part)
      or T("contract.paid", ev.payout))
    return true
  end
  return false
end

_G["sb2_contract_panel"] = sb2_contract_panel
return sb2_contract_panel
