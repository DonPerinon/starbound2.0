-- mod/scripts/sb2_almanac_view.lua
-- Riadky zalozky Vyhlad (docs/galactic-almanac.md 8.1) z vyseku predpovede a cenoveho vysledku: kazdy riadok
-- ma dovod, mieru istoty (sure / likely / possible) a text detailu. Ziadne surove id: nazvy dodava ctx.
-- Cisty modul.
-- Used by: sb2_almanac_panel
-- Performance: cold path (odpoved servera, prepnutie filtra / jazyka)
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local sb2_almanac_view = {}

sb2_almanac_view.FILTERS = { "all", "prices", "convoys", "supply", "politics" }
local MAX_ITEMS = 3

local function _num(v) return string.format("%.2f", v) end

local function _colorPct(ctx, pct)
  local c = pct > 0 and ctx.colors.up or (pct < 0 and ctx.colors.down or ctx.colors.flat)
  return c .. ctx.T("num.pct", string.format("%+d", pct)) .. "^reset;"
end

local function _round(v) return math.floor(v + 0.5) end

local function _category(ctx, c)
  local key = "market.cat." .. tostring(c)
  local text = ctx.T(key)
  if text == key then return ctx.T("almanac.category.other") end
  return text
end

local function _conf(ctx, conf) return ctx.T("almanac.conf." .. conf) end

local function _convoyRows(reply, ctx, out)
  local T = ctx.T
  for i = 1, #reply.convoys do
    local c = reply.convoys[i]
    local partner = ctx.station(c.partner, reply.names[c.partner])
    local head = T(c.dir == "in" and "almanac.convoy.in" or "almanac.convoy.out", c.day, partner, ctx.faction(c.faction))
    local cargo
    if c.known then
      local names = {}
      for k = 1, math.min(#c.items, MAX_ITEMS) do names[k] = ctx.item(c.items[k]) end
      cargo = table.concat(names, ", ")
      if #c.items > MAX_ITEMS then cargo = cargo .. " +" .. (#c.items - MAX_ITEMS) end
    else
      cargo = T("almanac.convoy.unknown_items", _category(ctx, c.category))
    end
    local effect = _round(c.magnitude * 100) * (c.dir == "in" and -1 or 1)
    local parts = { cargo, _colorPct(ctx, effect) }
    local detail = { head, cargo, T("almanac.convoy.effect", _category(ctx, c.category), string.format("%+d", effect)) }
    if c.risk and c.risk.p0 > 0 then
      parts[#parts + 1] = T("almanac.convoy.risk", _round(c.risk.p * 100))
      if _round(c.risk.p * 100) ~= _round(c.risk.p0 * 100) then
        detail[#detail + 1] = T("almanac.convoy.risk_change", _round(c.risk.p0 * 100), _round(c.risk.p * 100))
      end
      if c.risk.p > 0 then
        detail[#detail + 1] = T("almanac.convoy.loss", _round(c.risk.p * 100), _round((c.risk.loss or 0) * 100),
          T("almanac.risk." .. (c.risk.src or "base")))
      end
    end
    if c.blocked_by then detail[#detail + 1] = T("almanac.convoy.blocked", ctx.faction(c.blocked_by)) end
    if c.dir == "out" then detail[#detail + 1] = T("almanac.convoy.arrives", c.arrive_day) end
    out[#out + 1] = { section = "convoys", conf = c.conf, label = head,
      reason = table.concat(parts, "  ") .. "  " .. _conf(ctx, c.conf), detail = table.concat(detail, "\n") }
  end
end

local function _supplyRows(reply, ctx, out)
  local T = ctx.T
  local contract = {}
  for i = 1, #reply.contracts do contract[reply.contracts[i].category] = reply.contracts[i] end
  local quiet = 0
  for i = 1, #reply.supply do
    local e = reply.supply[i]
    local pct = e.price_pct or 0
    local interesting = e.shortage_day or e.surplus_day or e.shortage_now or e.surplus_now or contract[e.category]
      or math.abs(pct) >= reply.threshold_pct
    if not interesting then
      quiet = quiet + 1
    else
      local levels = {}
      for k = 1, #e.levels do levels[k] = _num(e.levels[k]) end
      local status
      if e.shortage_now then status = T("almanac.supply.shortage_now")
      elseif e.shortage_day then status = T("almanac.supply.shortage_in", e.shortage_day - reply.day)
      elseif e.surplus_now then status = T("almanac.supply.surplus_now")
      elseif e.surplus_day then status = T("almanac.supply.surplus_in", e.surplus_day - reply.day)
      elseif e.levels[#e.levels] < e.levels[1] then status = T("almanac.supply.falling")
      else status = T("almanac.supply.rising") end
      local parts = { status, T("almanac.supply.price", _colorPct(ctx, pct)) }
      local detail = { T("almanac.supply.title", _category(ctx, e.category), table.concat(levels, " > ")) }
      local why = e.why
      if why then
        for _, k in ipairs({ "cons", "prod", "convoy", "blockade", "chain", "recovery" }) do
          if why[k] and math.abs(why[k]) >= 0.005 then
            detail[#detail + 1] = T("almanac.supply.explain." .. k, string.format("%+.2f", why[k]))
          end
        end
      end
      local c = contract[e.category]
      if c then
        parts[#parts + 1] = T("almanac.supply.contract")
        detail[#detail + 1] = T("almanac.supply.contract_" .. c.reason, c.day)
      end
      out[#out + 1] = { section = "supply", conf = e.conf,
        label = T("almanac.supply.label", _category(ctx, e.category), table.concat(levels, " > ")),
        reason = table.concat(parts, "  ") .. "  " .. _conf(ctx, e.conf), detail = table.concat(detail, "\n") }
    end
  end
  local cats = {}
  for c in pairs(reply.chain or {}) do cats[#cats + 1] = c end
  table.sort(cats)
  for i = 1, #cats do
    local e = reply.chain[cats[i]]
    local label = T("almanac.chain.label", _category(ctx, cats[i]), _round(e.ratio * 100))
    local reason = T("almanac.chain.reason", e.input and _category(ctx, e.input) or "?", e.day) .. "  " .. _conf(ctx, "likely")
    out[#out + 1] = { section = "supply", conf = "likely", label = label, reason = reason, detail = label .. "\n" .. reason }
  end
  if quiet > 0 then
    out[#out + 1] = { section = "supply", note = true, label = T("almanac.supply.quiet", quiet) }
  end
end

local function _politicsRows(reply, ctx, out)
  local T = ctx.T
  local function add(conf, label, reason, detail)
    reason = reason .. "  " .. _conf(ctx, conf)
    out[#out + 1] = { section = "politics", conf = conf, label = label, reason = reason,
      detail = detail or (label .. "\n" .. reason) }
  end
  for i = 1, #reply.politics do
    local p = reply.politics[i]
    if p.kind == "blockade" then
      local station = ctx.station(p.station, reply.names[p.station])
      local label = T(p.is_new and "almanac.pol.blockade_possible" or "almanac.pol.blockade", ctx.faction(p.faction), station)
      local reason
      if p.peace then reason = T("almanac.pol.blockade_peace", p.ends)
      elseif p.is_new then reason = T("almanac.pol.blockade_from", p.start_day, p.ends)
      elseif p.extended then reason = T("almanac.pol.blockade_extended", p.ends)
      else reason = T("almanac.pol.blockade_ends", p.ends) end
      if p.here then reason = reason .. "  " .. T("almanac.pol.here") end
      add(p.conf, label, reason)
    elseif p.kind == "war" then
      local label = T("almanac.pol.war", ctx.faction(p.a), ctx.faction(p.b))
      local reason
      if p.start_day then reason = T("almanac.pol.war_possible", p.start_day)
      elseif p.peace_day then reason = T("almanac.pol.peace_on", p.peace_day)
      else reason = T("almanac.pol.peace_by", p.peace_by, p.war_days, p.max_war_days) end
      add(p.conf, label, reason)
    else
      local steps = {}
      for k = 1, #p.aggression do steps[k] = tostring(p.aggression[k]) end
      local label = T("almanac.pol.threshold", ctx.faction(p.faction), _num(p.hunger), table.concat(steps, " > "), p.needed)
      local reason = p.target and T("almanac.pol.blockade_next", ctx.station(p.target, reply.names[p.target]), p.day)
        or T("almanac.pol.threshold_note")
      add(p.conf, label, reason)
    end
  end
  for i = 1, #reply.headlines do
    local h = reply.headlines[i]
    if h.kind == "war" then
      add("likely", T("almanac.head.war", h.day, ctx.faction(h.faction)),
        T("almanac.head.war_reason", ctx.station(h.station, reply.names[h.station])))
    else
      add("likely", T("almanac.head.peace", h.day, ctx.faction(h.faction), ctx.faction(h.enemy)),
        T("almanac.head.elsewhere"))
    end
  end
end

-- Internal: text dovodu ceny z labelu modifikatora
function sb2_almanac_view.reasonText(label, ctx)
  local kind = "other"
  if label == "supply_demand" then kind = "supply"
  elseif label == "trade_flow" then kind = "convoy"
  elseif label == "player_pressure" then kind = "pressure"
  elseif label == "jitter" then kind = "jitter"
  elseif label:find("chain", 1, true) then kind = "chain"
  elseif label:find("convoy_lost", 1, true) then kind = "loss"
  elseif label:find("blockade", 1, true) then kind = "blockade"
  elseif label:find("war", 1, true) then kind = "war"
  elseif label:find("extreme_", 1, true) then kind = "spill" end
  return ctx.T("almanac.reason." .. kind)
end

local function _priceRows(reply, price, ctx, out)
  local T = ctx.T
  if price == nil then
    out[#out + 1] = { section = "prices", note = true, label = T("almanac.price.loading") }
    return
  end
  if price.error then
    out[#out + 1] = { section = "prices", note = true, label = T(price.error) }
    return
  end
  if price.behind then out[#out + 1] = { section = "prices", note = true, label = T("almanac.price.behind") } end
  for i = 1, #price.rows do
    local r = price.rows[i]
    local label = T("almanac.price.row", ctx.item(r.item), r.today, r.price, _colorPct(ctx, r.pct))
    local parts = {}
    if r.dir == "unclear" then parts[#parts + 1] = T("almanac.price.unclear") end
    parts[#parts + 1] = T("almanac.price.band", r.lo, r.hi)
    local top = r.reasons[1]
    if top then parts[#parts + 1] = sb2_almanac_view.reasonText(top.label, ctx) end
    local detail = { label }
    for k = 1, #r.reasons do
      detail[#detail + 1] = T("num.pct", string.format("%+d", r.reasons[k].pct)) .. "  "
        .. sb2_almanac_view.reasonText(r.reasons[k].label, ctx)
    end
    for k = 1, #r.branches do
      local b = r.branches[k]
      detail[#detail + 1] = T("almanac.price.branch", ctx.station(b.partner, reply.names[b.partner]), _round(b.p * 100), b.pct)
    end
    if r.candidate then detail[#detail + 1] = T("almanac.price.candidate") end
    if r.jitter_amp then detail[#detail + 1] = T("almanac.legend.jitter", _round(r.jitter_amp * 100)) end
    out[#out + 1] = { section = "prices", conf = r.conf, label = label,
      reason = table.concat(parts, "  ") .. "  " .. _conf(ctx, r.conf), detail = table.concat(detail, "\n") }
  end
  if price.unchanged > 0 then
    out[#out + 1] = { section = "prices", note = true, label = T("almanac.price.more", price.unchanged, reply.threshold_pct) }
  end
end

-- Public API (stable)
-- ctx = { T, item(id), station(id, display_name), faction(id), colors = { up, down, flat } }.
-- price = nil (pocita sa) | { rows, unchanged } | { error = i18n kluc }. Vrati riadky
-- { section, label, reason?, detail?, conf?, note? } v poradi konvoje, zasoby, politika, ceny.
function sb2_almanac_view.rows(reply, price, ctx, filter)
  local out = {}
  local want = filter or "all"
  local function on(name) return want == "all" or want == name end
  local function section(name, build)
    if not on(name) then return end
    local n = #out
    build()
    if #out == n then out[#out + 1] = { section = name, note = true, label = ctx.T("almanac.none." .. name) } end
  end
  section("convoys", function() _convoyRows(reply, ctx, out) end)
  section("supply", function() _supplyRows(reply, ctx, out) end)
  section("politics", function() _politicsRows(reply, ctx, out) end)
  section("prices", function() _priceRows(reply, price, ctx, out) end)
  return out
end

_G["sb2_almanac_view"] = sb2_almanac_view
return sb2_almanac_view
