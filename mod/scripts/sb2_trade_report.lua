-- mod/scripts/sb2_trade_report.lua
-- Hlavna slucka hracovho obchodu (docs/player-trade-loop.md 4): cisty modul bez engine API.
--  * strana obchodnika (entita NPC / objekt): z engine summary `onBuy {item, total[, player]}` /
--    `onSell {items, total[, player]}` (MerchantPane, fork F13 pridava player = {name, uuid})
--    zostavi TradeReport v1 (`build`);
--  * strana agenta stanice (svet stanice, jediny zapisovatel market stavu): overi report (`check`),
--    dedupe podla report_id (kruh v market stave, prezije restart), strop kusov na hraca, polozku a
--    den (clamp + warn) a zapise hracsky tlak cez sb2_market_state.applyTransaction (`apply`), ktory
--    hned prepocita cenu dotknutej polozky.
-- TradeReport v1 = { v = 1, report_id = "<world_id>:<entity_id>:<seq>", station_id, kind = "buy"|"sell",
--   player = { name, uuid } | nil, lines = { { item, count >= 1, total >= 0 } } (max 16), at = world time,
--   rep_lines = nil | { { item, count, total, tag } } (max 16) -- nesledovane strategicke predmety iba pre reputaciu,
--   nikdy nejdu do market stavu; report smie mat prazdne `lines`, ak ma rep_lines }
-- Aditivne pole market stavu (bez bumpu schemy): state.player_trades = { day, ids = {report_id}, units = { ["<hrac>|<item>"] = n } }
-- Used by: sb2_merchant_glue (build), sb2_station_agent (check, apply), testy
-- Performance: cold path (raz za nakup / predaj u obchodnika), nic v update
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
local sb2_market_state = sb2_load("sb2_market_state")

local sb2_trade_report = {}

sb2_trade_report.VERSION = 1
sb2_trade_report.CONFIG_PATH = "/configs/sb2_trade.config"
sb2_trade_report.MAX_LINES = 16          -- pevna horna hranica rozhrania (config ju moze iba znizit)
sb2_trade_report.MAX_ID = 160
sb2_trade_report.MAX_NAME = 64
-- world property s pocitadlom zmien market stavu: merchant glue podla nej zahodi cache snapshotu
sb2_trade_report.REV_PROPERTY = "sb2_market_rev"
local KINDS = { buy = true, sell = true }

-- Internal
local function _isInt(v) return type(v) == "number" and v == math.floor(v) and v == v end

-- Public API (stable)
function sb2_trade_report.validateConfig(cfg)
  sb2_util.require(type(cfg) == "table", "trade config must be a table")
  sb2_util.require(cfg.schema_version == 1, "trade config schema_version must be 1")
  sb2_util.require(type(cfg.enabled) == "boolean", "trade config: 'enabled' must be a boolean")
  sb2_util.require(_isInt(cfg.max_lines) and cfg.max_lines >= 1 and cfg.max_lines <= sb2_trade_report.MAX_LINES,
    "trade config: 'max_lines' must be an integer in 1.." .. sb2_trade_report.MAX_LINES)
  for _, name in ipairs({ "max_units_per_line", "max_units_per_player_item_day", "max_cap_keys_per_day",
    "dedupe_ring", "max_pending" }) do
    sb2_util.require(_isInt(cfg[name]) and cfg[name] >= 1, "trade config: '" .. name .. "' must be an integer >= 1")
  end
  return true
end

-- Public API (stable)
function sb2_trade_report.loadConfig()
  local cfg = sb2_config.load(sb2_trade_report.CONFIG_PATH)
  sb2_trade_report.validateConfig(cfg)
  return cfg
end

-- Public API (stable)
-- Meno a pocet z item descriptora (engine toJson: { name, count, parameters }; tolerujeme aj
-- string "name" a pole { name, count, parameters }). Vrati name, count alebo nil.
function sb2_trade_report.descriptorOf(d)
  if type(d) == "string" and #d > 0 then return d, 1 end
  if type(d) ~= "table" then return nil end
  local name, count = d.name, d.count
  if name == nil then name, count = d[1], d[2] end
  if type(name) ~= "string" or #name == 0 then return nil end
  if count == nil then count = 1 end
  if type(count) ~= "number" or count ~= count then return nil end
  count = math.floor(count)
  if count < 1 then return nil end
  return name, count
end

-- Public API (stable)
-- Hrac zo summary (F13: { name, uuid }); bez neho / s prazdnym menom nil.
function sb2_trade_report.playerOf(summary)
  local p = type(summary) == "table" and summary.player or nil
  if type(p) ~= "table" or type(p.name) ~= "string" or #p.name == 0 then return nil end
  local out = { name = sb2_util.truncateUtf8(p.name, sb2_trade_report.MAX_NAME) }
  if type(p.uuid) == "string" and #p.uuid > 0 then out.uuid = sb2_util.truncateUtf8(p.uuid, sb2_trade_report.MAX_NAME) end
  return out
end

-- Internal: pripocita predmet do skupiny komodit (docs/commodities.md 6). Objem skupiny je hodnota
-- (cena FU x kusy) / referencna cena skupiny, aby lacne hromadne aj drahe predmety tlacili primerane.
local function _addGroup(ctx, groups, name, count, value, total)
  local info = ctx.group and ctx.group(name) or nil
  if info == nil then return end
  if not (value > 0) then value = info.price * count end
  local g = groups[info.id]
  if g == nil then g = { value = 0, total = 0, ref = info.ref_price }; groups[info.id] = g end
  g.value = g.value + value
  g.total = g.total + total
end

-- Internal: riadky skupin (deterministicke poradie), najmenej 1 jednotka
local function _groupLines(lines, groups)
  local ids = {}
  for id in pairs(groups) do ids[#ids + 1] = id end
  table.sort(ids)
  for i = 1, #ids do
    local g = groups[ids[i]]
    lines[#lines + 1] = { item = ids[i], count = math.max(1, math.floor(g.value / g.ref + 0.5)), total = g.total }
  end
end

-- Internal: riadky predaja (sucet kusov po predmetoch, total podla podielu ceny kusu)
local function _sellLines(items, total, ctx)
  local per, order, weight_all, count_all = {}, {}, 0, 0
  -- ItemBag::toJson je pole s JSON null na prazdnych slotoch; v Lua su to diery, takze #items nie je spolahlive
  -- (prazdny slot 1 -> #items moze byt 0). Prechadzame vsetky kladne celociselne kluce po najvacsi.
  local n = 0
  if type(items) == "table" then
    for k in pairs(items) do
      if type(k) == "number" and k >= 1 and k == math.floor(k) and k > n then n = k end
    end
  end
  for i = 1, n do
    local name, count = sb2_trade_report.descriptorOf(items[i])
    if name ~= nil then
      local unit = ctx.unit_price and ctx.unit_price(name) or nil
      if type(unit) ~= "number" or unit < 0 or unit ~= unit then unit = 0 end
      weight_all = weight_all + unit * count
      count_all = count_all + count
      local p = per[name]
      if p == nil then
        p = { count = 0, weight = 0 }
        per[name] = p
        order[#order + 1] = name
      end
      p.count = p.count + count
      p.weight = p.weight + unit * count
    end
  end
  local lines, rep_lines, groups = {}, {}, {}
  for i = 1, #order do
    local name = order[i]
    local p = per[name]
    local share
    if weight_all > 0 then share = p.weight / weight_all else share = p.count / math.max(1, count_all) end
    if ctx.tracked(name) then
      lines[#lines + 1] = { item = name, count = p.count, total = math.floor(total * share) }
    else
      _addGroup(ctx, groups, name, p.count, p.weight, math.floor(total * share))
      local tag = ctx.rep_tag and ctx.rep_tag(name) or nil
      if tag ~= nil then rep_lines[#rep_lines + 1] = { item = name, count = p.count, total = math.floor(total * share), tag = tag } end
    end
  end
  _groupLines(lines, groups)
  return lines, rep_lines
end

-- Public API (stable)
-- Zostavi TradeReport v1. kind = "buy" | "sell", summary = engine summary.
-- ctx = { world_id, entity_id, seq, station_id, at, tracked = fn(name) -> bool, unit_price = fn(name) -> number|nil,
--         group = fn(name) -> { id, ref_price, price }|nil (volitelne: nesledovane predmety skupiny komodit),
--         max_lines (default MAX_LINES), rep_tag = fn(name) -> tag|nil (volitelne), max_rep_lines }.
-- Vrati report alebo nil + dovod: "bad_summary" (zly tvar od enginu), "no_tracked_items" (iba nesledovane
-- predmety, FU compatibility first: ziadny report). Pure: nic nemeni.
function sb2_trade_report.build(kind, summary, ctx)
  sb2_util.require(KINDS[kind] == true, "trade build: kind must be buy or sell")
  sb2_util.require(type(ctx) == "table" and type(ctx.tracked) == "function", "trade build: ctx.tracked required")
  sb2_util.require(type(ctx.station_id) == "string" and #ctx.station_id > 0, "trade build: ctx.station_id required")
  if type(summary) ~= "table" then return nil, "bad_summary" end
  local total = tonumber(summary.total)
  if total == nil or total ~= total or total < 0 then return nil, "bad_summary" end
  total = math.floor(total)
  local lines, rep_lines
  if kind == "buy" then
    local name, count = sb2_trade_report.descriptorOf(summary.item)
    if name == nil then return nil, "bad_summary" end
    lines, rep_lines = {}, {}
    if ctx.tracked(name) then
      lines[1] = { item = name, count = count, total = total }
    else
      local tag = ctx.rep_tag and ctx.rep_tag(name) or nil
      if tag ~= nil then rep_lines[1] = { item = name, count = count, total = total, tag = tag } end
      local groups = {}
      local unit = ctx.unit_price and ctx.unit_price(name) or nil
      _addGroup(ctx, groups, name, count, type(unit) == "number" and unit > 0 and unit * count or 0, total)
      _groupLines(lines, groups)
    end
  else
    if type(summary.items) ~= "table" then return nil, "bad_summary" end
    lines, rep_lines = _sellLines(summary.items, total, ctx)
  end
  local max_rep = math.min(ctx.max_rep_lines or sb2_trade_report.MAX_LINES, sb2_trade_report.MAX_LINES)
  while #rep_lines > max_rep do rep_lines[#rep_lines] = nil end
  if #lines == 0 and #rep_lines == 0 then return nil, "no_tracked_items" end
  local max_lines = math.min(ctx.max_lines or sb2_trade_report.MAX_LINES, sb2_trade_report.MAX_LINES)
  local truncated = 0
  if #lines > max_lines then
    -- najvacsie objemy maju prednost (deterministicke: potom podla mena)
    table.sort(lines, function(a, b)
      if a.count ~= b.count then return a.count > b.count end
      return a.item < b.item
    end)
    truncated = #lines - max_lines
    while #lines > max_lines do lines[#lines] = nil end
  end
  local report = { v = sb2_trade_report.VERSION,
    report_id = (tostring(ctx.world_id) .. ":" .. tostring(ctx.entity_id) .. ":" .. tostring(ctx.seq)):sub(1, sb2_trade_report.MAX_ID),
    station_id = ctx.station_id, kind = kind, player = sb2_trade_report.playerOf(summary), lines = lines,
    at = tonumber(ctx.at) or 0 }
  if #rep_lines > 0 then report.rep_lines = rep_lines end
  return report, nil, truncated
end

-- Public API (stable)
-- Overi tvar reportu (prichadza z ineho skriptu). Vrati true | false + dovod; nikdy nehadze.
function sb2_trade_report.check(report)
  if type(report) ~= "table" then return false, "report must be a table" end
  if report.v ~= sb2_trade_report.VERSION then return false, "unsupported report version " .. tostring(report.v) end
  local id = report.report_id
  if type(id) ~= "string" or #id < 1 or #id > sb2_trade_report.MAX_ID then
    return false, "report_id must be a string of 1.." .. sb2_trade_report.MAX_ID .. " chars"
  end
  if type(report.station_id) ~= "string" or #report.station_id == 0 then return false, "station_id required" end
  if not KINDS[report.kind] then return false, "kind must be buy or sell" end
  local p = report.player
  if p ~= nil and (type(p) ~= "table" or type(p.name) ~= "string" or #p.name == 0 or #p.name > sb2_trade_report.MAX_NAME
    or (p.uuid ~= nil and type(p.uuid) ~= "string")) then
    return false, "player must be nil or { name, uuid }"
  end
  local lines = report.lines
  local rl = report.rep_lines
  if rl ~= nil then
    if type(rl) ~= "table" or #rl > sb2_trade_report.MAX_LINES then return false, "rep_lines must be a short list" end
    for i = 1, #rl do
      local l = rl[i]
      if type(l) ~= "table" or type(l.item) ~= "string" or #l.item == 0 or not _isInt(l.total) or l.total < 0 then
        return false, "rep_lines[" .. i .. "] must be { item, count, total, tag }"
      end
    end
  end
  local min_lines = (rl ~= nil and #rl > 0) and 0 or 1
  if type(lines) ~= "table" or #lines < min_lines or #lines > sb2_trade_report.MAX_LINES then
    return false, "lines must be a list of 1.." .. sb2_trade_report.MAX_LINES
  end
  for i = 1, #lines do
    local l = lines[i]
    if type(l) ~= "table" or type(l.item) ~= "string" or #l.item == 0 or not _isInt(l.count) or l.count < 1
      or not _isInt(l.total) or l.total < 0 then
      return false, "lines[" .. i .. "] must be { item, count >= 1, total >= 0 } (integers)"
    end
  end
  if type(report.at) ~= "number" then return false, "at must be a number" end
  return true
end

-- Internal: aditivne pole market stavu; novy den = nove pocitadla stropu (dedupe kruh ostava)
local function _book(state)
  local b = state.player_trades
  if b == nil then
    b = { day = state.day_index, ids = {}, units = {} }
    state.player_trades = b
  end
  if b.day ~= state.day_index then b.day, b.units = state.day_index, {} end
  return b
end

-- Public API (stable)
function sb2_trade_report.seen(state, report_id)
  local b = state.player_trades
  if b == nil then return false end
  for i = #b.ids, 1, -1 do
    if b.ids[i] == report_id then return true end
  end
  return false
end

-- Public API (stable)
-- Kluc stropu: uuid (F13), inak meno, inak "?" (vanilla engine: vsetci hraci zdielaju jeden strop).
function sb2_trade_report.capKey(report, item)
  local p = report.player
  local who = (p and (p.uuid or p.name)) or "?"
  return who .. "|" .. item
end

-- Public API (stable)
-- Zapise report do market stavu (agent stanice). cfg = trade config, ecfg = economy config.
-- Vrati { result = "applied" | "duplicate" | "ignored", lines = {...}, warnings = {text} } kde riadok je
-- { item, count, applied, clamped, skipped = nil|"unknown_item"|"cap", pressure_before, pressure_after,
--   price_before, price_after }. "ignored" = ziadny riadok sa nezapisal (nezname predmety, strop), report_id sa
-- aj tak zapamata (opakovanie by dopadlo rovnako). Chybny report = error (volajuci ho overi cez check).
function sb2_trade_report.apply(state, report, cfg, ecfg)
  local ok, why = sb2_trade_report.check(report)
  sb2_util.require(ok, "trade apply: " .. tostring(why))
  sb2_util.require(report.station_id == state.station_id, "trade apply: report for station " .. tostring(report.station_id)
    .. " applied to " .. tostring(state.station_id))
  local out = { result = "applied", lines = {}, warnings = {} }
  if sb2_trade_report.seen(state, report.report_id) then
    out.result = "duplicate"
    return out
  end
  local book = _book(state)
  local is_sell = report.kind == "sell"
  local player = report.player and report.player.name or nil
  local keys = sb2_util.count(book.units)
  local any = false
  for i = 1, #report.lines do
    local l = report.lines[i]
    local line = { item = l.item, count = l.count, applied = 0, clamped = false }
    local item = state.items[l.item]
    if item == nil then
      line.skipped = "unknown_item"
    else
      local units = l.count
      if units > cfg.max_units_per_line then
        units, line.clamped = cfg.max_units_per_line, true
        out.warnings[#out.warnings + 1] = l.item .. ": " .. l.count .. " units over max_units_per_line, clamped to " .. units
      end
      local key = sb2_trade_report.capKey(report, l.item)
      local used = book.units[key]
      if used == nil and keys >= cfg.max_cap_keys_per_day then
        -- strop pamate pocitadiel: dalsi hrac/predmet dnes uz neprejde (tlak by sa inak dal tlacit bez limitu)
        units = 0
        out.warnings[#out.warnings + 1] = l.item .. ": max_cap_keys_per_day reached, trade not counted"
      else
        local left = cfg.max_units_per_player_item_day - (used or 0)
        if units > left then
          out.warnings[#out.warnings + 1] = l.item .. ": daily cap " .. cfg.max_units_per_player_item_day .. " for "
            .. tostring(player or "?") .. " reached, " .. units .. " units clamped to " .. math.max(left, 0)
          units, line.clamped = math.max(left, 0), true
        end
      end
      if units <= 0 then
        line.skipped = "cap"
      else
        if used == nil then keys = keys + 1 end
        book.units[key] = (used or 0) + units
        line.pressure_before, line.price_before = item.player_pressure or 0, item.last_final_price
        sb2_market_state.applyTransaction(state, l.item, units, is_sell, ecfg, player)
        line.pressure_after, line.price_after = item.player_pressure or 0, item.last_final_price
        line.applied = units
        any = true
      end
    end
    out.lines[#out.lines + 1] = line
  end
  book.ids[#book.ids + 1] = report.report_id
  while #book.ids > cfg.dedupe_ring do table.remove(book.ids, 1) end
  if not any then out.result = "ignored" end
  return out
end

-- Internal
local function _pct(v) return string.format("%+.1f%%", (v or 0) * 100) end
local function _price(v) return type(v) == "number" and string.format("%.2f", v) or "?" end

-- Public API (stable)
-- Text pre log entity: "<count>x<item>, ..." (max 4 riadky, potom "+N").
function sb2_trade_report.linesText(report)
  local parts = {}
  for i = 1, math.min(#report.lines, 4) do parts[i] = report.lines[i].count .. "x" .. report.lines[i].item end
  if #report.lines > 4 then parts[#parts + 1] = "+" .. (#report.lines - 4) end
  return table.concat(parts, ", ")
end

-- Public API (stable)
-- Riadok logu entity: [SB2_TRADE] report <id> <kind> <count>x<item> station <sid> player <name|?>
function sb2_trade_report.reportLog(report)
  return "[SB2_TRADE] report " .. report.report_id .. " " .. report.kind .. " " .. sb2_trade_report.linesText(report)
    .. " station " .. report.station_id .. " player " .. (report.player and report.player.name or "?")
end

-- Public API (stable)
-- Riadky logu agenta po apply (jeden na riadok reportu).
function sb2_trade_report.applyLog(report, res)
  local out = {}
  if res.result == "duplicate" then
    out[1] = "[SB2_TRADE] trade " .. report.report_id .. " duplicate, ignored"
    return out
  end
  for i = 1, #res.lines do
    local l = res.lines[i]
    if l.skipped ~= nil then
      out[#out + 1] = "[SB2_TRADE] trade " .. report.report_id .. " skipped: " .. l.item .. " (" .. l.skipped .. ")"
    else
      out[#out + 1] = "[SB2_TRADE] trade " .. report.report_id .. " applied: " .. l.item .. " " .. report.kind .. " "
        .. l.applied .. (l.clamped and (" of " .. l.count) or "") .. ", pressure " .. _pct(l.pressure_before) .. " -> "
        .. _pct(l.pressure_after) .. ", price " .. _price(l.price_before) .. " -> " .. _price(l.price_after)
        .. ", player " .. (report.player and report.player.name or "?")
    end
  end
  return out
end

_G["sb2_trade_report"] = sb2_trade_report
return sb2_trade_report
