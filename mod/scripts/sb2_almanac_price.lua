-- mod/scripts/sb2_almanac_price.lua
-- Cenova cast predpovede (docs/galactic-almanac.md 3.3, 5.2, 5.3): nad KOPIOU market stavu bezi skutocny
-- krok stanice (sb2_economy_day.stationStepWorld) den po dni, bez jitteru; vstupy (eventy, zasoby,
-- frakcne modifikatory) su z vyseku universe predpovede. Cisty modul, ziadne engine API.
-- Used by: sb2_almanac_panel (klient)
-- Performance: klient, jeden den na krok (~200 poloziek x recompute)
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_budget = sb2_load("sb2_budget")
local sb2_util = sb2_load("sb2_util")
local sb2_pricing = sb2_load("sb2_pricing")
local sb2_market_state = sb2_load("sb2_market_state")
local sb2_price_history = sb2_load("sb2_price_history")
local sb2_economy_day = sb2_load("sb2_economy_day")

local sb2_almanac_price = {}

-- Public API (stable): ctx pre predpoved (produkcny ctx bez jitteru a bez udalosti dennika)
function sb2_almanac_price.context(log)
  local ctx = sb2_economy_day.buildContext({ log = log })
  ctx.jitter, ctx.notable_cfg = false, nil
  return ctx
end

-- Internal: prispevky modifikatorov v percentach podla labelu
local function _parts(item)
  local out = {}
  local function add(label, v) out[label] = (out[label] or 0) + v end
  for label, v in pairs(item.local_modifiers or {}) do add(label, (v - 1) * 100) end
  for label, v in pairs(item.global_modifiers_cached or {}) do add(label, (v - 1) * 100) end
  for label, v in pairs(item.regional_modifiers_cached or {}) do add(label, v * 100) end
  add("player_pressure", (item.player_pressure or 0) * 100)
  add("jitter", (item.jitter or 0) * 100)
  return out
end

local function _diff(before, after)
  local labels = {}
  for l in pairs(before) do labels[l] = true end
  for l in pairs(after) do labels[l] = true end
  local out = {}
  for l in pairs(labels) do
    local d = (after[l] or 0) - (before[l] or 0)
    if math.abs(d) >= 0.5 then out[#out + 1] = { label = l, pct = sb2_util.round(d) } end
  end
  table.sort(out, function(a, b)
    if math.abs(a.pct) ~= math.abs(b.pct) then return math.abs(a.pct) > math.abs(b.pct) end
    return a.label < b.label
  end)
  while #out > 3 do table.remove(out) end
  return out
end

local function _contains(list, value)
  for i = 1, #(list or {}) do
    if list[i] == value then return true end
  end
  return false
end

-- Internal: nahodne vetvy (prepad) a buduce konvoje s neznamym nakladom -> pasmo, nikdy stred
local function _band(row, item, reply, ecfg)
  local last = reply.day + reply.horizon
  local lo, hi = row.price, row.price
  if reply.jitter_band then
    local amp = item.params.jitter_amplitude or ecfg.default_jitter_amplitude
    lo, hi = lo * (1 - amp), hi * (1 + amp)
    row.jitter_amp = amp
  end
  local a = 0
  for _, v in pairs(item.regional_modifiers_cached) do a = a + v end
  local factor = item.params.decay_factor or ecfg.default_decay_factor
  local unit = row.price / math.max(0.1, 1 + a)
  for i = 1, #reply.convoys do
    local c = reply.convoys[i]
    local day = c.dir == "in" and (c.arrive_day or c.day) or c.depart_day
    if day ~= nil and day <= last then
      local w = factor ^ (last - day)
      local risky = c.dir == "in" and c.risk ~= nil and c.risk.p > 0
      local loss = risky and (c.risk.loss or 0) or 0
      if c.known and risky and _contains(c.items, row.item) then
        hi = hi + unit * (c.magnitude + loss) * w
        row.branches[#row.branches + 1] = { partner = c.partner, p = c.risk.p,
          pct = sb2_util.round((c.magnitude + loss) * w * 100) }
      elseif not c.known and c.category == item.params.category then
        if c.dir == "in" then lo, hi = lo - unit * c.magnitude * w, hi + unit * loss * w
        else hi = hi + unit * c.magnitude * w end
        row.candidate = true
      end
    end
  end
  row.lo, row.hi = math.max(1, sb2_util.round(lo)), sb2_util.round(hi)
end

local function _row(name, item, p0, parts0, series, reply, ecfg)
  local final = series[#series]
  local row = { item = name, category = item.params.category, today = p0, price = final, series = series,
    pct = p0 > 0 and sb2_util.round((final - p0) / p0 * 100) or 0, branches = {}, reasons = _diff(parts0, _parts(item)) }
  _band(row, item, reply, ecfg)
  local t = reply.threshold_pct
  local dir = row.pct >= t and "up" or (row.pct <= -t and "down" or "flat")
  -- "nejasne": nahodna vetva alebo neznamy naklad prehadzuje smer cez oba prahy (samotny jitter nie)
  if (#row.branches > 0 or row.candidate) and p0 > 0
      and (row.lo - p0) / p0 * 100 <= -t and (row.hi - p0) / p0 * 100 >= t then
    dir = "unclear"
  end
  row.dir = dir
  local driver = row.reasons[1] and row.reasons[1].label or ""
  if dir == "unclear" or #row.branches > 0 then row.conf = "possible"
  elseif driver == "supply_demand" or driver == "trade_flow" or driver:find("blockade", 1, true)
      or driver:find("war", 1, true) or driver:find("chain", 1, true) then row.conf = "likely"
  else row.conf = "sure" end
  return row
end

-- Public API (stable)
-- Job: state = market stav zo sb2_market.getForecastInputs, reply = vysek universe predpovede.
-- opts = { clock?, ms?, units? } (sb2_budget). job.step() = jeden rez prace; po poslednom
-- job.result = { rows (zmenene, zoradene), unchanged, behind }.
function sb2_almanac_price.newJob(state, reply, ctx, opts)
  sb2_util.require(type(state) == "table" and type(state.items) == "table", "almanac price: market state required")
  sb2_util.require(type(reply) == "table" and type(reply.days) == "table" and #reply.days == reply.horizon + 1,
    "almanac price: forecast days missing")
  local job = { done = false, slices = 0 }

  local function work()
    local s = sb2_budget.copy(state)
    s.history = sb2_price_history.new()
    s.outbound_events = s.outbound_events or {}
    local p0, parts0, series, behind = {}, {}, {}, s.day_index < reply.day

    local function delivery(k, trade, hook)
      local d = reply.days[k + 1]
      return { station_id = s.station_id, trade_events = trade, hook_events = hook, faction_mods = d.mods,
        supply = d.supply, chain = d.chain, world_seed = "" }
    end

    local function snapshot()
      for name, item in pairs(s.items) do
        sb2_budget.tick()
        p0[name], parts0[name], series[name] = item.last_final_price, _parts(item), { item.last_final_price }
      end
    end

    local q = reply.queued or { trade = {}, hook = {} }
    -- doruceni, ktore svet uz aplikoval (stratena odpoved), sa nezapocita druhy raz
    local skip = {}
    if q.delivery_id ~= nil and sb2_market_state.hasDelivered(s, q.delivery_id) then
      for i = 1, #(q.eids or {}) do skip[q.eids[i]] = true end
    end
    local function fresh(list)
      local out = {}
      for i = 1, #(list or {}) do
        if list[i].eid == nil or not skip[list[i].eid] then out[#out + 1] = list[i] end
      end
      return out
    end
    if not behind then snapshot() end
    sb2_economy_day.stationStepWorld(s, delivery(0, fresh(q.trade), fresh(q.hook)),
      math.max(s.day_index, reply.day), ctx)
    if behind then snapshot() end

    for k = 1, reply.horizon do
      sb2_budget.tick()
      local d = reply.days[k + 1]
      sb2_economy_day.stationStepWorld(s, delivery(k, d.trade or {}, {}), math.max(s.day_index, reply.day + k), ctx)
      for name, item in pairs(s.items) do
        if series[name] then series[name][k + 1] = item.last_final_price end
      end
    end

    local rows, unchanged = {}, 0
    local names = sb2_util.sortedKeys(s.items)
    for i = 1, #names do
      sb2_budget.tick()
      local name = names[i]
      if series[name] then
        local row = _row(name, s.items[name], p0[name], parts0[name], series[name], reply, ctx.ecfg)
        if row.dir == "flat" then unchanged = unchanged + 1 else rows[#rows + 1] = row end
      end
    end
    sb2_budget.cut()
    table.sort(rows, function(a, b)
      if math.abs(a.pct) ~= math.abs(b.pct) then return math.abs(a.pct) > math.abs(b.pct) end
      return a.item < b.item
    end)
    job.result = { rows = rows, unchanged = unchanged, behind = behind or nil }
  end

  local slicer = sb2_budget.new(work, opts)

  function job.step()
    if job.done then return true end
    job.done = slicer.step()
    job.slices = slicer.slices
    return job.done
  end

  return job
end

_G["sb2_almanac_price"] = sb2_almanac_price
return sb2_almanac_price
