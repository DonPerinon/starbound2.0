-- mod/scripts/sb2_sector_view.lua
-- Texty sektorov (docs/named-sectors.md 5.5, 9): titul so spravnym rodom, riadky radia, karta terminalu,
-- riadok tooltipu mapy. Cisty modul: vsetky texty cez translate(key, ...) (sb2_i18n.t).
-- Vstup `row` = zaznam zrkadla `sc/<id>` (skrateny) / odpovede: { n, t = "<id>|<param>", o, sh = { { f, presence } },
-- dg, ds = { { k, id, p } }, ch, dr = { { category, tension, reason } }, g, st, dd }.
-- Used by: sb2_sector_client, sb2_sector_panel, sb2_map_overlay, sb2_event_log (parametre titulu), testy
-- Performance: cold path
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

local sb2_sector_view = {}

local CO = "@co"
local floor = math.floor
local SEP = " · "

local function _defs()
  return sb2_config.load("/configs/sb2_sectors.config").titles.defs
end

-- Internal: preklad, ktory musi existovat (ziadny tichy fallback)
local function _must(T, key, ...)
  local text = T(key, ...)
  sb2_util.require(text ~= key, "sector view: missing translation key " .. key)
  return text
end

-- Internal: chybajuci preklad, ktory sa da nahradit (prid. meno frakcie z extension modu): jeden warning za kluc
local warned = {}
local function _warnOnce(key)
  if warned[key] then return end
  warned[key] = true
  local msg = "[SB2_SECTORS] warning: missing translation key " .. key .. ", using a fallback"
  if sb2_sector_view.on_warn ~= nil then sb2_sector_view.on_warn(msg)
  elseif type(_G.sb) == "table" and type(_G.sb.logWarn) == "function" then _G.sb.logWarn("%s", msg) end
end

-- Internal: preklad s fallbackom na id (meno frakcie / kategorie z extension modu)
local function _soft(T, key, fallback)
  local text = T(key)
  if text == key then return tostring(fallback) end
  return text
end

-- Public API (stable)
function sb2_sector_view.factionName(f, T, company)
  if f == CO then
    if company ~= nil and company ~= "" then return company end
    return _soft(T, "faction.@co", f)
  end
  return _soft(T, "faction." .. tostring(f), f)
end

function sb2_sector_view.categoryName(c, T)
  return _soft(T, "market.cat." .. tostring(c), c)
end

-- Public API (stable): titul zo spec "<id>|<param>"
function sb2_sector_view.titleText(spec, T)
  local id, param = string.match(tostring(spec or "wild"), "^([^|]+)|?(.*)$")
  local def = id and _defs()[id] or nil
  if def == nil then return tostring(spec) end
  if def.noun ~= nil then
    local gender = _must(T, "sector.noun." .. def.noun .. ".g")
    local noun = _must(T, "sector.noun." .. def.noun)
    local akey = "faction." .. param .. ".adj." .. gender
    local adj = T(akey)
    if adj == akey then
      -- frakcia bez pridavneho mena (extension mod): "<meno frakcie> <podstatne meno>", radio nezhodi
      _warnOnce(akey)
      adj = sb2_sector_view.factionName(param, T)
    end
    return (_must(T, "sector.title.adj_noun"):gsub("{(%a+)}", { adj = adj, noun = noun }))
  end
  if id == "company" then
    -- firma bez mena (zrkadlo bez mena, stary zaznam): prelozene "majetok firmy", nie " holdings"
    if param == "" or param == "?" then return _must(T, "sector.title.companyUnnamed") end
    return _must(T, def.key, param)
  end
  if id == "lawless" then
    if param == "" or param == "?" then return _must(T, def.key_unknown) end
    return _must(T, def.key, param)
  end
  return _must(T, def.key)
end

-- Public API (stable): "Kessel-Vor · Apexske pohranicie"
function sb2_sector_view.heading(name, row, T)
  if row == nil or row.t == nil then return name .. SEP .. T("sector.unexplored") end
  return name .. SEP .. sb2_sector_view.titleText(row.t, T)
end

local function _pct(v) return floor(v * 100 + 0.5) end

-- Internal: "Apex 62 % · Floran 21 %"
local function _presence(row, T, count)
  local parts = {}
  for i = 1, math.min(count or 2, #(row.sh or {})) do
    parts[i] = sb2_sector_view.factionName(row.sh[i][1], T, row.co) .. " " .. _pct(row.sh[i][2]) .. " %"
  end
  return parts
end

-- Public API (stable): dovod nebezpecenstva { k, id, p }
function sb2_sector_view.sourceText(s, T, with_pct)
  local kind, id = s[1], s[2]
  local text
  if kind == "war" then
    local a, b = string.match(id, "^([^|]+)|?(.*)$")
    text = T("sector.src.war", sb2_sector_view.factionName(a, T), sb2_sector_view.factionName(b, T))
  elseif kind == "blockade" then
    text = T("sector.src.blockade", sb2_sector_view.factionName(id, T))
  elseif kind == "gang" then
    text = (id == "" or id == "?") and T("sector.src.pirates") or T("sector.src.gang", id)
  else
    text = T("sector.src.other")
  end
  if with_pct then text = text .. " " .. T("sector.pct", _pct(s[3])) end
  return text
end

-- Internal: "lacne: ruda, jedlo"
local function _categories(list, T)
  local parts = {}
  for i = 1, #(list or {}) do parts[i] = sb2_sector_view.categoryName(list[i][1], T) end
  return table.concat(parts, ", ")
end

local function _goods(row, T)
  local parts = {}
  for i = 1, #(row.g or {}) do parts[i] = sb2_sector_view.categoryName(row.g[i], T) end
  return table.concat(parts, ", ")
end

-- Public API (stable)
-- Riadky radia pri vstupe (9.1). row = nil -> neprebadany sektor. discovered = prvy v skupinke.
function sb2_sector_view.radioLines(name, row, discovered, T)
  local lines = {}
  local first = discovered and T("sector.radio.new", name) or T("sector.radio.enter", name)
  if row == nil or (row.st or 0) == 0 then
    lines[1] = first .. SEP .. T("sector.unexplored") .. SEP .. T("sector.radio.noStations")
    return lines
  end
  lines[1] = first .. SEP .. sb2_sector_view.titleText(row.t, T)
  local parts = _presence(row, T, 2)
  local reasons = {}
  for i = 1, math.min(2, #(row.ds or {})) do reasons[i] = sb2_sector_view.sourceText(row.ds[i], T, false) end
  local danger = T("sector.radio.danger", row.dg or 0)
  if #reasons > 0 then danger = danger .. " (" .. table.concat(reasons, ", ") .. ")" end
  parts[#parts + 1] = danger
  lines[2] = table.concat(parts, SEP)
  local market = {}
  if row.ch and #row.ch > 0 then market[#market + 1] = T("sector.cheap", _categories(row.ch, T)) end
  if row.dr and #row.dr > 0 then market[#market + 1] = T("sector.dear", _categories(row.dr, T)) end
  if row.g and #row.g > 0 then market[#market + 1] = T("sector.goods", _goods(row, T)) end
  if #market > 0 then lines[3] = table.concat(market, SEP) end
  return lines
end

-- Public API (stable): riadok tooltipu systemu na mape
function sb2_sector_view.tooltipLine(name, row, T)
  return sb2_sector_view.heading(name, row, T)
end

local function _reasonText(reason, T)
  if reason == "export" then return T("sector.reason.export") end
  local f = string.match(tostring(reason), "^blockade_(.+)$")
  if f then return T("sector.src.blockade", sb2_sector_view.factionName(f, T)) end
  return nil
end

local function _priceList(list, T)
  local parts = {}
  for i = 1, #(list or {}) do
    local e = list[i]
    local why = _reasonText(e[3], T)
    parts[i] = sb2_sector_view.categoryName(e[1], T) .. (why and (" (" .. why .. ")") or "")
  end
  return table.concat(parts, ", ")
end

-- Public API (stable): riadok historie { d, k, from, to }
function sb2_sector_view.historyText(h, T, company)
  local function owner(f) return f == "none" and T("sector.nobody") or sb2_sector_view.factionName(f, T, company) end
  if h.k == "owner" then return T("sector.history.owner", h.d, owner(h.from), owner(h.to)) end
  return T("sector.history.title", h.d, sb2_sector_view.titleText(h.from, T), sb2_sector_view.titleText(h.to, T))
end

-- Public API (stable)
-- Karta terminalu (9.2). reply = odpoved sb2.universe.sectorInfo. opts = { station_name(id) }.
-- Vrati { { tag = kluc sekcie, text, sub = druhy riadok|nil } }.
function sb2_sector_view.card(reply, T, opts)
  local row = reply.sector
  local rows = {}
  local function add(tag, text, sub) rows[#rows + 1] = { tag = tag, text = text, sub = sub } end
  local since = row.since and T("sector.card.since", row.since) or nil
  add("title", sb2_sector_view.heading(row.n, row, T), since)
  if (row.st or 0) == 0 then
    add("title", T("sector.radio.noStations"))
  else
    local owner = row.o and T("sector.card.owner", sb2_sector_view.factionName(row.o, T, row.co),
      _pct(row.os or 0), _pct(reply.owner_share or 0.6)) or T("sector.card.noOwner", _pct(reply.owner_share or 0.6),
      reply.owner_min_stations or 2)
    local presence = table.concat(_presence(row, T, 3), SEP)
    add("owner", owner, presence ~= "" and T("sector.card.presence", presence) or nil)
    for i = 1, #(reply.stations or {}) do
      local s = reply.stations[i]
      local name = opts.station_name and opts.station_name(s.id) or s.id
      add("stations", T("sector.card.station", name, s.tier),
        s.owner and sb2_sector_view.factionName(s.owner, T, row.co) or T("sector.nobody"))
    end
    local src = {}
    for i = 1, #(row.ds or {}) do src[i] = sb2_sector_view.sourceText(row.ds[i], T, true) end
    add("risk", T("sector.danger." .. tostring(row.dg or 0)) .. " (" .. T("sector.radio.danger", row.dg or 0) .. ")",
      #src > 0 and table.concat(src, SEP) or T("sector.card.noRisk"))
    if (row.tn or 0) == 0 then
      add("market", T("sector.card.staleData"))
    else
      local cheap, dear = _priceList(row.ch, T), _priceList(row.dr, T)
      add("market", T("sector.cheap", cheap ~= "" and cheap or "-"), T("sector.dear", dear ~= "" and dear or "-"))
      add("market", T("sector.card.estimate", row.tn, row.td or 0))
    end
    local goods = _goods(row, T)
    if goods ~= "" then add("goods", goods) end
    if reply.law and reply.law.faction then
      add("law", T("sector.card.law", sb2_sector_view.factionName(reply.law.faction, T), reply.law.count))
    end
  end
  for i = 1, #(reply.neighbours or {}) do
    local n = reply.neighbours[i]
    add("neighbours", n.name .. SEP .. (n.title and sb2_sector_view.titleText(n.title, T) or T("sector.unexplored")))
  end
  local history = reply.history or {}
  for i = #history, math.max(1, #history - 4), -1 do
    add("history", sb2_sector_view.historyText(history[i], T, row.co))
  end
  return rows
end

_G["sb2_sector_view"] = sb2_sector_view
return sb2_sector_view
