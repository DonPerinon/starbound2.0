-- mod/scripts/sb2_eventlog_view.lua
-- Prezentacna logika zalozky "Denik" terminalu sb2_market (docs/event-log.md, UI cast). Zaznam
-- { n, d, t, s, p, c } z `sb2.universe.eventLog` sa zmeni na riadok: den, zavaznost (prugy), text
-- z i18n kluca "event."..t s parametrami p v poradi. Filtre (vse / trh / frakce / bounty), skryte
-- konvoje jednym prepinacom, retaz pricin (c) a validacia odpovede. Cisty modul – ziadne
-- widget/world API; zaznam nikdy nezhodi UI (chybajuci kluc = surovy typ).
-- Used by: objects/sb2_market/sb2_market_pane.lua
-- Performance: cold path (otvorenie, filter, vyber riadku); O(zaznamy) pri max ~100-200 poloziek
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
local unpack = unpack or table.unpack -- Lua 5.1 vs 5.2+

local sb2_eventlog_view = {}

sb2_eventlog_view.FILTERS = { "all", "market", "factions", "bounty" }
sb2_eventlog_view.MAX_LIMIT = 100       -- strop `limit` v rozhrani servera
sb2_eventlog_view.MAX_CHAIN_NODES = 8   -- retaz pricin: najviac tolko uzlov (ochrana pred velkym stromom)
sb2_eventlog_view.MAX_CHAIN_DEPTH = 4

-- domena (cast typu pred prvou bodkou) -> skupina filtra
local DOMAIN_GROUP = { market = "market", station = "market", contract = "market", faction = "factions", bounty = "bounty",
  convoy = "convoys", trade = "convoys", rep = "factions", grid = "grid", terraform = "terraform",
  customs = "factions", power = "factions", sector = "sector", orbital = "orbital" }
-- skupiny bez vlastneho tlacidla filtra: pod ktorym filtrom sa ukazu (hlavicka riadku ostava vlastna)
local FILTER_GROUP = { sector = "factions", orbital = "bounty" }

-- Public API (stable)
-- Text orezany na max_chars UTF-8 znakov (Lua 5.1 nema utf8 kniznicu); orezany text konci "..".
function sb2_eventlog_view.truncate(text, max_chars)
  local count, i = 0, 1
  while i <= #text do
    local c = string.byte(text, i)
    if c < 128 or c >= 192 then
      count = count + 1
      if count > max_chars then
        -- vratime prvych (max_chars - 2) znakov + ".."
        local keep, j = 0, 1
        while j <= #text do
          local b = string.byte(text, j)
          if b < 128 or b >= 192 then
            keep = keep + 1
            if keep > max_chars - 2 then break end
          end
          j = j + 1
        end
        return string.sub(text, 1, j - 1) .. ".."
      end
    end
    i = i + 1
  end
  return text
end

-- Public API (stable)
-- Skupina zaznamu: "market" | "factions" | "bounty" | "convoys" | "grid" | "terraform" | "sector" | "orbital" | "other".
-- Filter: sektory pod "frakcie", orbitalne udalosti (SOS, vraky, anomalie) pod "bounty" (FILTER_GROUP).
function sb2_eventlog_view.group(t)
  local domain = string.match(tostring(t), "^([^.]+)")
  return DOMAIN_GROUP[domain or ""] or "other"
end

-- Public API (stable)
-- Je zaznam viditelny? Konvoje iba ked show_convoys; filter "all" ukaze ostatne skupiny.
function sb2_eventlog_view.visible(rec, filter, show_convoys)
  local group = sb2_eventlog_view.group(rec.t)
  -- strata konvoja hybe cenou, preto ju prepinac dennych konvojov neskryva
  if group == "convoys" and not show_convoys and rec.t ~= "convoy.lost" then return false end
  if filter == nil or filter == "all" then return true end
  return (FILTER_GROUP[group] or group) == filter
end

-- Public API (stable)
-- Overi odpoved servera a vrati normalizovanu { disabled, total, records } alebo (nil, i18n kluc chyby).
-- { ok = false, error = <kluc> } -> nil, kluc. Znetvorena odpoved = error (zachyti volajuci).
function sb2_eventlog_view.parseReply(reply)
  sb2_util.require(type(reply) == "table", "eventlog reply must be a table")
  if reply.ok ~= true then
    return nil, type(reply.error) == "string" and reply.error or "eventlog.error"
  end
  sb2_util.require(type(reply.records) == "table", "eventlog reply: records must be a list")
  local records = {}
  for i = 1, #reply.records do
    local r = reply.records[i]
    sb2_util.require(type(r) == "table" and type(r.n) == "number" and type(r.d) == "number"
      and type(r.t) == "string", "eventlog reply: malformed record #" .. i)
    local s = r.s
    if type(s) ~= "number" or s < 1 then s = 1 elseif s > 3 then s = 3 end
    records[i] = { n = r.n, d = r.d, t = r.t, s = math.floor(s), p = r.p, c = r.c,
      sub = type(r.sub) == "table" and r.sub or nil }   -- sub: subjekty (hraci "pl:<meno>"), cita prehlad bossov
  end
  return { disabled = reply.disabled == true, total = tonumber(reply.total) or #records, records = records,
    compacted = reply.compacted == true, storage = type(reply.storage) == "table" and reply.storage or nil }
end

-- Public API (stable)
-- Text vyuzitia uloziska pre paticku ("" ak host udaj neposlal). storage = { bytes, limit }.
function sb2_eventlog_view.storageText(storage, T)
  if type(storage) ~= "table" or type(storage.bytes) ~= "number" or type(storage.limit) ~= "number"
    or storage.limit <= 0 then return "" end
  local function mb(v) return string.format("%.1f", v / 1048576) end
  return T("eventlog.storage", mb(storage.bytes), mb(storage.limit),
    tostring(math.floor(storage.bytes / storage.limit * 100 + 0.5)))
end

-- Internal: parametre v poradi: pole = ako je, mapa = podla zoradenych klucov (deterministicky)
local function _paramList(p)
  local out = {}
  if type(p) ~= "table" then return out end
  if #p > 0 then
    for i = 1, #p do out[i] = p[i] end
    return out
  end
  local keys = sb2_util.sortedKeys(p)
  for i = 1, #keys do out[i] = p[keys[i]] end
  return out
end

-- Public API (stable)
-- Text zaznamu: translate("event."..t, params...). Chybajuci kluc alebo nesedi format ->
-- surovy typ (+ parametre), nikdy error a nikdy prazdny riadok.
-- format_args (volitelne): function(rec) -> zoznam uz naformatovanych parametrov v poradi
-- zoradenych klucov p (sb2_event_log.formatArgs); pri chybe sa pouziju surove hodnoty.
function sb2_eventlog_view.text(rec, translate, format_args)
  local key = "event." .. rec.t
  local params = _paramList(rec.p)
  if format_args ~= nil then
    local okf, formatted = pcall(format_args, rec)
    if okf and type(formatted) == "table" and #formatted == #params then params = formatted end
  end
  local ok, text = pcall(translate, key, unpack(params, 1, #params))
  if ok and type(text) == "string" and text ~= key then return text end
  local shown = {}
  for i = 1, #params do shown[i] = tostring(params[i]) end
  if #shown == 0 then return rec.t end
  return rec.t .. " (" .. table.concat(shown, ", ") .. ")"
end

-- Public API (stable)
-- Riadok zoznamu: { n, day, severity, group, head, text }. head = "den 157  BLOKADA" (domena z i18n
-- kluca "eventlog.group.<skupina>"), text = veta zaznamu.
function sb2_eventlog_view.formatRecord(rec, translate, format_args)
  local group = sb2_eventlog_view.group(rec.t)
  return { n = rec.n, day = rec.d, severity = rec.s, group = group,
    head = translate("eventlog.head", rec.d, translate("eventlog.group." .. group)),
    text = sb2_eventlog_view.text(rec, translate, format_args) }
end

-- Public API (stable)
-- Zlucenie novych zaznamov do `known` (mapa n -> zaznam, nemenne zaznamy sa neprepisuju).
-- Vrati { oldest = najmensie n zo zlucenych, count }.
function sb2_eventlog_view.merge(known, records)
  local oldest, count = nil, 0
  for i = 1, #records do
    local r = records[i]
    if known[r.n] == nil then known[r.n] = r end
    count = count + 1
    if oldest == nil or r.n < oldest then oldest = r.n end
  end
  return { oldest = oldest, count = count }
end

-- Public API (stable)
-- Zoradeny (n zostupne) zoznam viditelnych zaznamov z `known`.
function sb2_eventlog_view.visibleList(known, filter, show_convoys)
  local out = {}
  for _, rec in pairs(known) do
    if sb2_eventlog_view.visible(rec, filter, show_convoys) then out[#out + 1] = rec end
  end
  table.sort(out, function(a, b) return a.n > b.n end)
  return out
end

-- Public API (stable)
-- Retaz pricin zaznamu n: strom podla `c` (max 3 priciny na zaznam), hlbka <= MAX_CHAIN_DEPTH,
-- <= MAX_CHAIN_NODES uzlov, bez cyklov. Vrati { nodes = { { rec, depth } }, missing = { n } };
-- missing = id pricin, ktore nie su v `known` (volajuci ich dotiahne a zavola znova).
function sb2_eventlog_view.causeChain(known, n)
  local nodes, missing, seen = {}, {}, {}
  local function walk(id, depth)
    if seen[id] then return end
    seen[id] = true
    local rec = known[id]
    if rec == nil then
      missing[#missing + 1] = id
      return
    end
    if #nodes >= sb2_eventlog_view.MAX_CHAIN_NODES then return end
    nodes[#nodes + 1] = { rec = rec, depth = depth }
    if depth < sb2_eventlog_view.MAX_CHAIN_DEPTH and type(rec.c) == "table" then
      for i = 1, #rec.c do
        if type(rec.c[i]) == "number" then walk(rec.c[i], depth + 1) end
      end
    end
  end
  walk(n, 0)
  return { nodes = nodes, missing = missing }
end

-- Public API (stable)
-- Text panelu "Proc se to stalo": riadok na uzol, odsadenie podla hlbky, farba pruhu podla zavaznosti
-- (^colour; tagy Starbound labelu). missing_unknown = mnozina id, ktore sa nepodarilo dotiahnut.
-- wrap (volitelne): function(text, first_prefix, cont_prefix) -> zoznam riadkov (napr. sb2_market_view.wrapText
-- s metrikou fontu); zalomene riadky drzia odsadenie urovne (visiace odsadenie), farba sa da na kazdy riadok.
-- Bez wrap jeden riadok na uzol (zalomi engine podla wrapWidth, bez odsadenia).
local SEV_COLOR = { "^gray;", "^yellow;", "^red;" }
function sb2_eventlog_view.chainText(chain, translate, unresolved, format_args, wrap)
  local lines = {}
  local function add(depth, color, text)
    local indent = string.rep("  ", depth)
    local first = indent .. (depth > 0 and "< " or "")
    local cont = indent .. (depth > 0 and "   " or "  ")
    local parts = wrap and wrap(text, first, cont) or { first .. text }
    for k = 1, #parts do
      -- odsadenie pred farbou (medzery farbu nepotrebuju), farba na kazdom riadku zvlast
      local lead, rest = string.match(parts[k], "^( *<? ?)(.*)$")
      lines[#lines + 1] = lead .. color .. rest .. "^reset;"
    end
  end
  for i = 1, #chain.nodes do
    local node = chain.nodes[i]
    local f = sb2_eventlog_view.formatRecord(node.rec, translate, format_args)
    add(node.depth, SEV_COLOR[node.rec.s], translate("eventlog.chainLine", f.day, f.text))
  end
  for i = 1, #chain.missing do
    local id = chain.missing[i]
    if unresolved ~= nil and unresolved[id] then
      add(1, "^gray;", translate("eventlog.chainMissing", id))
    end
  end
  return table.concat(lines, "\n")
end

-- Public API (stable)
-- Argumenty dalsej (starsej) strany: before = najstarsie znamen, limit orezany na MAX_LIMIT.
function sb2_eventlog_view.olderArgs(oldest_n, page_size)
  sb2_util.require(type(oldest_n) == "number", "olderArgs: oldest_n required")
  return { before = oldest_n, limit = math.min(page_size, sb2_eventlog_view.MAX_LIMIT) }
end

-- Public API (stable)
-- Argumenty dotiahnutia jednej chybajucej priciny (id n).
function sb2_eventlog_view.singleArgs(n)
  return { since = n, before = n + 1, limit = 1 }
end

_G["sb2_eventlog_view"] = sb2_eventlog_view
return sb2_eventlog_view
