-- mod/scripts/sb2_convoy_view.lua
-- Prezentacna logika zalozky "Konvoje" terminalu sb2_market: z mirror kluca `c/<id>`
-- ({ s, d, f, c, a, r, m, b }, viz trade-flow-v01.md 2.8) postavi riadky konvojov dotykajucich sa
-- tejto stanice, riadok exportov/importov a riadky "Dopad na ceny zde" z event_reasons
-- (econ_convoy.arrival / econ_convoy.departure) breakdownu. Cisty modul – ziadne widget/world API.
-- Used by: objects/sb2_market/sb2_market_pane.lua, sb2_economy_host (selectEntries)
-- Performance: cold path (otvorenie zalozky / obnovenie), O(konvoje) s ohranicenym poctom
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
local sb2_faction_economy = sb2_load("sb2_faction_economy")

local sb2_convoy_view = {}

sb2_convoy_view.STATUS_ENROUTE = "enroute"
sb2_convoy_view.STATUS_DELAYED = "delayed"
sb2_convoy_view.STATUS_DELIVERED = "delivered"
sb2_convoy_view.STATUS_LOST = "lost"
sb2_convoy_view.MAX_PREFIXES = 4

-- Public API (stable)
-- Vyber kluce zrkadla podla prefixov: prefix konciaci "/" = vsetky kluce s tym zaciatkom ("c/"),
-- inak presna zhoda ("lm"). Validuje vstup (chybny prefix = error, nie prazdny vysledok).
-- Pouziva ho host handler `sb2.host.mirrorKeys`. Vrati novu tabulku kluc -> hodnota.
function sb2_convoy_view.selectEntries(entries, prefixes)
  sb2_util.require(type(entries) == "table", "selectEntries: entries must be a table")
  sb2_util.require(type(prefixes) == "table" and #prefixes >= 1 and #prefixes <= sb2_convoy_view.MAX_PREFIXES,
    "selectEntries: prefixes must be a list of 1.." .. sb2_convoy_view.MAX_PREFIXES .. " strings")
  for i = 1, #prefixes do
    sb2_util.require(type(prefixes[i]) == "string" and #prefixes[i] >= 1 and #prefixes[i] <= 8,
      "selectEntries: prefix #" .. i .. " must be a string of 1..8 chars")
  end
  local out = {}
  for key, value in pairs(entries) do
    for i = 1, #prefixes do
      local p = prefixes[i]
      local hit
      if string.sub(p, -1) == "/" then hit = string.sub(key, 1, #p) == p else hit = key == p end
      if hit then out[key] = value; break end
    end
  end
  return out
end

-- Internal: zobrazene id konvoja ("convoy_000123" -> "#000123"), max 8 znakov
local function _shortId(id)
  local tail = string.match(id, "([^_]+)$") or id
  if #tail > 7 then tail = string.sub(tail, -7) end
  return "#" .. tail
end

-- Internal: id stanice skratene na max_len znakov ("world_<uuid>" je dlhe)
local function _shortStation(id, max_len)
  if #id > max_len then return string.sub(id, 1, max_len - 2) .. ".." end
  return id
end

-- Internal: preklad kategorie, nezname -> surovy nazov (viditelne, nie ticho)
local function _categoryText(category, translate)
  local key = "market.cat." .. tostring(category)
  local text = translate(key)
  if text == key then return tostring(category) end
  return text
end

-- Internal: zoradeny zoznam kategorii z mnoziny
local function _sortedList(set) return sb2_util.sortedKeys(set) end

-- Public API (stable)
-- Stav konvoja: dorazil (arrive_day <= day) / zdrzany blokadou (b) / na ceste.
function sb2_convoy_view.status(c, day)
  if c.x == "l" then return sb2_convoy_view.STATUS_LOST end
  if c.r <= day then return sb2_convoy_view.STATUS_DELIVERED end
  if c.b ~= nil then return sb2_convoy_view.STATUS_DELAYED end
  return sb2_convoy_view.STATUS_ENROUTE
end

-- Public API (stable): uzavrety konvoj (dorazil alebo prepadnuty)
function sb2_convoy_view.finished(status)
  return status == sb2_convoy_view.STATUS_DELIVERED or status == sb2_convoy_view.STATUS_LOST
end

-- Public API (stable)
-- entries: mapa kluc -> hodnota (iba `c/...` sa pouzije). station_id: tato stanica (nil = vsetky
-- konvoje, nic nie je "zde"). day: aktualny ekonomicky den. translate: sb2_i18n.t.
-- opts (volitelne): { station_width = 14, explicit_exports = {kategorie} }.
-- Vrati { rows, exports, imports, total }; rows: { id, short_id, from, to, from_text, to_text,
-- route_text, category, category_text, status, status_text, arrive_day, arrive_text, faction, blocked_by }.
-- Poskodeny zaznam konvoja = error (pane ho zachyti, zobrazi market.error a zaloguje).
function sb2_convoy_view.build(entries, station_id, day, translate, opts)
  sb2_util.require(type(entries) == "table", "convoy view: entries must be a table")
  sb2_util.require(type(day) == "number", "convoy view: day must be a number")
  sb2_util.require(type(translate) == "function", "convoy view: translate function required")
  opts = opts or {}
  local width = opts.station_width or 14
  local here = translate("convoy.here")
  local rows, exports, imports, total = {}, {}, {}, 0
  if type(opts.explicit_exports) == "table" then
    for i = 1, #opts.explicit_exports do exports[opts.explicit_exports[i]] = true end
  end
  for key, c in pairs(entries) do
    if string.sub(key, 1, 2) == "c/" then
      local id = string.sub(key, 3)
      sb2_util.require(type(c) == "table" and type(c.s) == "string" and type(c.d) == "string"
        and type(c.a) == "number" and type(c.r) == "number" and type(c.c) == "string",
        "convoy view: malformed convoy record " .. key)
      total = total + 1
      local from_here = station_id ~= nil and c.s == station_id
      local to_here = station_id ~= nil and c.d == station_id
      if station_id == nil or from_here or to_here then
        if from_here then exports[c.c] = true end
        if to_here then imports[c.c] = true end
        local status = sb2_convoy_view.status(c, day)
        local namer = type(opts.station_name) == "function" and opts.station_name or nil  -- volitelne: id -> meno
        local from_text = from_here and here or _shortStation(namer and namer(c.s) or c.s, width)
        local to_text = to_here and here or _shortStation(namer and namer(c.d) or c.d, width)
        rows[#rows + 1] = {
          id = id, short_id = _shortId(id), from = c.s, to = c.d, from_text = from_text, to_text = to_text,
          route_text = translate("convoy.route", from_text, to_text),
          category = c.c, category_text = _categoryText(c.c, translate),
          status = status, status_text = translate("convoy.status." .. status),
          arrive_day = c.r, arrive_text = translate("convoy.day", c.r),
          faction = c.f, blocked_by = c.b,
          risk_pct = c.k, risk_now = c.kn, risk_sources = c.rs, magnitude = c.m, depart_day = c.a,
          risk_text = c.k and translate("convoy.risk.pct", c.k) or "",
        }
      end
    end
  end
  -- aktivne prve (podla prichodu), potom dorucene (najnovsie prve); id rozhoduje remizu
  table.sort(rows, function(a, b)
    local ad, bd = sb2_convoy_view.finished(a.status), sb2_convoy_view.finished(b.status)
    if ad ~= bd then return bd end
    if a.arrive_day ~= b.arrive_day then
      if ad then return a.arrive_day > b.arrive_day end
      return a.arrive_day < b.arrive_day
    end
    return a.id < b.id
  end)
  return { rows = rows, exports = _sortedList(exports), imports = _sortedList(imports), total = total }
end

-- Public API (stable)
-- Riadok "Vyvazi: ... Dovazi: ..." z zoznamov kategorii (view.exports / view.imports).
function sb2_convoy_view.tradeLine(view, translate)
  local function list(categories)
    if #categories == 0 then return translate("convoy.none") end
    local names = {}
    for i = 1, #categories do names[i] = _categoryText(categories[i], translate) end
    return table.concat(names, ", ")
  end
  return translate("convoy.exports", list(view.exports)) .. "    " .. translate("convoy.imports", list(view.imports))
end

-- Internal: meno zdroja rizika: { item = co, reason = kto/kde }
local function _sourceName(s, translate)
  local who = ""
  if s.s == "war" or s.s == "blockade" then who = translate("faction." .. tostring(s.f))
  elseif s.f then who = tostring(s.f) end
  return translate("risk.src." .. tostring(s.s)), who
end

-- Public API (stable)
-- Detail rizika riadku (convoy-escort 6.1): { title, lines = { { pct_text, name, text } } } alebo nil
-- (konvoj bez rizika). cfg = sb2_escort config (volitelne: predpoved ceny pri prepade).
function sb2_convoy_view.riskDetail(row, translate, cfg)
  if row.risk_pct == nil then return nil end
  local lines = {}
  local function add(pct_text, name, text) lines[#lines + 1] = { pct_text = pct_text, name = name, text = text or "" } end
  for i = 1, #(row.risk_sources or {}) do
    local s = row.risk_sources[i]
    local name, who = _sourceName(s, translate)
    add(translate("convoy.risk.pct", s.p), name, who)
  end
  if row.risk_now then
    add(translate("convoy.risk.pct", row.risk_now), translate("convoy.risk.atArrival"), "")
  end
  if row.status ~= sb2_convoy_view.STATUS_LOST and row.status ~= sb2_convoy_view.STATUS_DELIVERED and row.magnitude then
    local category = row.category_text
    add(string.format("%+d %%", -sb2_util.round(100 * row.magnitude)), translate("convoy.risk.ifArrives"), category)
    if cfg then
      local up = math.min(cfg.losses.lost_price_max, row.magnitude * cfg.losses.lost_price_factor)
      add(string.format("%+d %%", sb2_util.round(100 * up)), translate("convoy.risk.ifLost", cfg.losses.lost_price_days), category)
    end
  end
  return { title = translate("convoy.risk.title", row.short_id, row.risk_pct, row.depart_day or 0), lines = lines }
end

-- Public API (stable)
-- Riadky "Dopad na ceny zde": z breakdown riadkov (sb2_market_state.breakdownRows) iba top_reasons,
-- ktore nesu `reason` s klucom econ_convoy.* alebo reason.convoy_lost*. name_fn(item_id) -> zobrazeny nazov polozky.
-- Vrati { { item, name, delta_pct, pct_text, text } } zoradene podla |delta| zostupne, potom item.
function sb2_convoy_view.impactLines(market_rows, translate, name_fn)
  sb2_util.require(type(market_rows) == "table", "impactLines: rows must be a table")
  local out = {}
  for i = 1, #market_rows do
    local row = market_rows[i]
    local reasons = row.top_reasons or {}
    for j = 1, #reasons do
      local r = reasons[j]
      if type(r.reason) == "table" and type(r.reason.key) == "string"
        and (string.sub(r.reason.key, 1, 12) == "econ_convoy." or string.sub(r.reason.key, 1, 18) == "reason.convoy_lost") then
        out[#out + 1] = { item = row.item, name = name_fn and name_fn(row.item) or row.item,
          delta_pct = r.delta_pct, pct_text = string.format("%+d %%", r.delta_pct),
          text = sb2_faction_economy.formatReason(r.reason, translate) }
      end
    end
  end
  table.sort(out, function(a, b)
    if math.abs(a.delta_pct) ~= math.abs(b.delta_pct) then return math.abs(a.delta_pct) > math.abs(b.delta_pct) end
    return a.item < b.item
  end)
  return out
end

_G["sb2_convoy_view"] = sb2_convoy_view
return sb2_convoy_view
