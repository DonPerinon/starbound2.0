-- mod/scripts/sb2_diag.lua
-- Diagnostika `/sb2` (chat prikaz, docs/diagnostics.md): cisty modul bez engine API. Rozparsuje argumenty
-- prikazu, rozhodne kam ide (universe host / svet hraca / lokalne) a naformatuje odpovede (status hosta,
-- stanica, cena polozky, hracske obchody, dalsi den, export kroniky). Texty pre hraca idu cez translate
-- (sb2_i18n.t), cisla a identifikatory ostavaju surove (je to diagnostika, nie UI).
-- Engine glue: sb2_commands (command processor), sb2_universe_host (diag sprava), sb2_world_diag (svet).
-- Used by: sb2_commands, sb2_universe_host, sb2_world_diag, testy
-- Performance: cold path (jeden prikaz hraca); export O(zaznamy dennika)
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
local sb2_eventlog_view = sb2_load("sb2_eventlog_view")

local sb2_diag = {}

sb2_diag.SCHEMA_VERSION = 1
sb2_diag.COMMAND = "sb2"
-- kde sa podprikaz vybavuje: local = command processor, universe = universe host, world = svet hraca
sb2_diag.ROUTE = { help = "local", lang = "local", status = "universe", day = "universe", export = "universe",
  station = "world", price = "world", trades = "world", gossipprobe = "world", tf = "world", escortprobe = "world",
  power = "universe", probe = "world", assault = "universe", oe = "universe", sectors = "universe" }
sb2_diag.ADMIN = { day = true, export = true, gossipprobe = true, tf = true, escortprobe = true, probe = true, oe = true }
sb2_diag.TOP_CHANGES = 5        -- /sb2 station: kolko najvacsich zmien cien
sb2_diag.MAX_REASONS = 3        -- dovody na riadok
sb2_diag.DEFAULT_TRADES = 10    -- /sb2 trades bez N
sb2_diag.MAX_TRADES = 50
sb2_diag.MAX_UNIT_LINES = 20    -- /sb2 trades: riadkov dnesnych pocitadiel
sb2_diag.MAX_ITEM_ARG = 128
sb2_diag.MAX_POWER_WORDS = 4    -- /sb2 power <slovo> [arg] [arg] (docs/player-power.md P1)
sb2_diag.MAX_WORD_ARG = 32

-- Internal
local function _isInt(v) return type(v) == "number" and v == math.floor(v) and v == v end

-- Internal: cislo ceny bez zbytocnych desatinnych miest
local function _num(v)
  if type(v) ~= "number" or v ~= v then return "?" end
  if v == math.floor(v) then return string.format("%d", v) end
  local s = string.format("%.2f", v)
  s = s:gsub("0+$", ""):gsub("%.$", "")
  return s
end

-- Internal: percento ceny proti zakladu (zaokruhlene); nil ak zaklad nie je kladny
local function _vsBase(row)
  if type(row.base) ~= "number" or row.base <= 0 or type(row.final) ~= "number" then return nil end
  return sb2_util.round((row.final - row.base) / row.base * 100)
end

-- Public API (stable)
-- Rozparsuje tokeny za `/sb2` (uz rozdelene enginom). Vrati { sub, item?, n?, lang? } alebo nil, i18n kluc chyby
-- a parameter pre nu. Prazdny prikaz = help. Podprikaz bez rozlisenia velkosti pismen.
function sb2_diag.parse(args)
  if type(args) ~= "table" then args = {} end
  local sub = type(args[1]) == "string" and string.lower(args[1]) or "help"
  if sb2_diag.ROUTE[sub] == nil then return nil, "diag.error.unknownSub", tostring(args[1]) end
  local out = { sub = sub }
  if sub == "price" then
    local item = args[2]
    if type(item) ~= "string" or item == "" then return nil, "diag.error.needItem", nil end
    if #item > sb2_diag.MAX_ITEM_ARG then return nil, "diag.error.badItem", string.sub(item, 1, 32) end
    out.item = item
  elseif sub == "trades" then
    out.n = sb2_diag.DEFAULT_TRADES
    if args[2] ~= nil then
      local n = tonumber(args[2])
      if not _isInt(n) or n < 1 then return nil, "diag.error.badCount", tostring(args[2]) end
      out.n = math.min(n, sb2_diag.MAX_TRADES)
    end
  elseif sub == "tf" then
    out.action = type(args[2]) == "string" and string.lower(args[2]) or "status"
    if out.action ~= "status" and out.action ~= "day" and out.action ~= "revert" then return nil, "diag.tf.usage", nil end
  elseif sub == "escortprobe" then
    -- sondy eskorty B (docs/convoy-escort-b.md 11.1): all | warp [deploy|beam] | home
    out.action = type(args[2]) == "string" and string.lower(args[2]) or "all"
    if out.action ~= "all" and out.action ~= "warp" and out.action ~= "home" then return nil, "diag.escortprobe.usage", nil end
    if args[3] ~= nil then
      out.mode = type(args[3]) == "string" and string.lower(args[3]) or ""
      if out.action ~= "warp" or (out.mode ~= "deploy" and out.mode ~= "beam") then return nil, "diag.escortprobe.usage", nil end
    end
  elseif sub == "probe" then
    -- sondy utoku na stanicu a dobyvania planet (sb2_asl_probe): probe <meno> [volba]
    local words = {}
    for i = 2, #args do words[#words + 1] = args[i] end
    local p, perr = sb2_load("sb2_asl_probe").parseArgs(words)
    if p == nil then return nil, perr, nil end
    out.probe, out.opt = p.probe, p.opt
  elseif sub == "oe" then
    -- orbitalne udalosti: list|spawn|expire|auto -> universe host; probe -> svet hraca (sb2_oe_probe)
    local words = {}
    for i = 2, #args do
      if type(args[i]) ~= "string" or #args[i] > sb2_diag.MAX_ITEM_ARG or i > 6 then return nil, "oe.cmd.usage", nil end
      words[#words + 1] = args[i]
    end
    if words[1] ~= nil and string.lower(words[1]) == "probe" then
      local p, perr = sb2_load("sb2_oe_probe").parseArgs({ words[2], words[3], words[4] })
      if p == nil then return nil, perr, nil end
      out.route, out.action, out.probe, out.opt = "world", "probe", p.probe, p.opt
    else
      out.words = words
    end
  elseif sub == "lang" then
    if type(args[2]) == "string" then out.lang = string.lower(args[2]) end
  elseif sub == "power" or sub == "assault" or sub == "sectors" then
    -- prava vyhodnoti universe host (clen firmy / admin podla slova), tu iba tvar
    out.words = {}
    for i = 2, 1 + sb2_diag.MAX_POWER_WORDS do
      local w = args[i]
      if w == nil then break end
      if type(w) ~= "string" or #w > sb2_diag.MAX_WORD_ARG then return nil, sub .. ".cmd.usage", nil end
      out.words[#out.words + 1] = string.lower(w)
    end
  end
  return out
end

-- Public API (stable)
-- Text pomoci. is_admin = ukazat aj admin podprikazy.
function sb2_diag.help(T, is_admin)
  local lines = { T("diag.help.title") }
  local order = { "status", "station", "price", "trades", "lang", "power", "assault", "sectors" }
  for i = 1, #order do lines[#lines + 1] = "  " .. T("diag.help." .. order[i]) end
  if is_admin then
    lines[#lines + 1] = T("diag.help.adminTitle")
    lines[#lines + 1] = "  " .. T("diag.help.day")
    lines[#lines + 1] = "  " .. T("diag.help.export")
    lines[#lines + 1] = "  " .. T("diag.help.gossipprobe")
    lines[#lines + 1] = "  " .. T("diag.help.tf")
    lines[#lines + 1] = "  " .. T("diag.help.escortprobe")
    lines[#lines + 1] = "  " .. T("diag.help.probe")
    lines[#lines + 1] = "  " .. T("diag.help.poweradmin")
    lines[#lines + 1] = "  " .. T("diag.help.assaultadmin")
    lines[#lines + 1] = "  " .. T("diag.help.oe")
  end
  return table.concat(lines, "\n")
end

-- Public API (stable)
-- /sb2 status. info = { host_state, day?, backend?, uid?, stations?, clients?, storage = { bytes, hard }?,
--   events = { state, mode, count, bytes? }? }. Chybajuce casti sa ukazu ako "?" / "nie je".
function sb2_diag.status(info, T)
  sb2_util.require(type(info) == "table", "diag status: info required")
  local lines = { T("diag.status.title") }
  lines[#lines + 1] = "  " .. T("diag.status.host", tostring(info.host_state or "?"))
  if info.day ~= nil then
    lines[#lines + 1] = "  " .. T("diag.status.day", tostring(info.day), tostring(info.backend or "?"), tostring(info.uid or "?"))
  end
  if info.catchup ~= nil then
    lines[#lines + 1] = "  " .. T("diag.status.catchup", tostring(info.catchup))
  end
  if info.stations ~= nil then
    lines[#lines + 1] = "  " .. T("diag.status.stations", tostring(info.stations), tostring(info.clients or "?"))
  end
  local s = info.storage
  if type(s) == "table" and type(s.bytes) == "number" and type(s.hard) == "number" and s.hard > 0 then
    lines[#lines + 1] = "  " .. T("diag.status.storage", math.ceil(s.bytes / 1024), math.floor(s.hard / 1024),
      sb2_util.round(s.bytes / s.hard * 100))
  else
    lines[#lines + 1] = "  " .. T("diag.status.storageUnknown")
  end
  local e = info.events
  if type(e) ~= "table" then
    lines[#lines + 1] = "  " .. T("diag.status.eventsOff")
  elseif e.state ~= "ok" then
    lines[#lines + 1] = "  " .. T("diag.status.eventsDisabled", tostring(e.state), tostring(e.reason or "-"))
  else
    local kb = type(e.bytes) == "number" and math.ceil(e.bytes / 1024) or "?"
    lines[#lines + 1] = "  " .. T("diag.status.events", tostring(e.count or 0), tostring(e.mode or "?"), tostring(kb))
  end
  local a = info.almanac
  if type(a) == "table" then
    if a.disabled then lines[#lines + 1] = "  " .. T("diag.status.almanacOff")
    elseif a.pending then lines[#lines + 1] = "  " .. T("diag.status.almanacPending")
    else
      lines[#lines + 1] = "  " .. T("diag.status.almanac", a.copy, a.days, a.index, tostring(a.kb), tostring(a.day), tostring(a.rev),
        tostring(a.slices), a.max)
    end
  end
  return table.concat(lines, "\n")
end

-- Internal: dovody riadku ("+30% Blokada Apex; -5% Konvoje"), najviac MAX_REASONS
local function _reasonText(row, T, labels, suffix_labels, item_name)
  local reasons = sb2_market_view.detailReasons(row, labels or {}, suffix_labels or {}, T, item_name)
  local parts = {}
  for i = 1, math.min(#reasons, sb2_diag.MAX_REASONS) do
    parts[#parts + 1] = string.format("%+d%% %s", reasons[i].delta_pct, reasons[i].text)
  end
  if #parts == 0 then return T("diag.noReasons") end
  return table.concat(parts, "; ")
end

-- Internal: jeden riadok ceny polozky
local function _priceLine(row, T, labels, suffix_labels, item_name)
  local vs = _vsBase(row)
  return T("diag.priceLine", row.item, _num(row.final), _num(row.base), vs and string.format("%+d", vs) or "?",
    string.format("%+d", row.delta_pct or 0), _reasonText(row, T, labels, suffix_labels, item_name))
end

-- Public API (stable)
-- Poradie riadkov podla velkosti zmeny ceny proti zakladu (|%|), pri zhode podla nazvu. Nemeni rows.
function sb2_diag.topChanges(rows, n)
  local list = {}
  for i = 1, #rows do
    local vs = _vsBase(rows[i])
    if vs ~= nil and vs ~= 0 then list[#list + 1] = { row = rows[i], abs = math.abs(vs) } end
  end
  table.sort(list, function(a, b)
    if a.abs ~= b.abs then return a.abs > b.abs end
    return a.row.item < b.row.item
  end)
  local out = {}
  for i = 1, math.min(#list, n or sb2_diag.TOP_CHANGES) do out[i] = list[i].row end
  return out
end

-- Public API (stable)
-- /sb2 station. state = market stav, rows = sb2_market_state.breakdownRows(state, ecfg),
-- labels = sb2_i18n.section("reason"), suffix_labels = sb2_i18n.section("faction"),
-- item_name(id) -> zobrazovane meno (vstupy v dovodoch retazcov; nil = surove id).
function sb2_diag.station(state, rows, T, labels, suffix_labels, item_name)
  sb2_util.require(type(state) == "table" and type(rows) == "table", "diag station: state and rows required")
  local lines = { T("diag.station.title", tostring(state.station_id)) }
  lines[#lines + 1] = "  " .. T("diag.station.days", tostring(state.day_index), tostring(state.last_recompute_day), #rows)
  local top = sb2_diag.topChanges(rows, sb2_diag.TOP_CHANGES)
  if #top == 0 then
    lines[#lines + 1] = "  " .. T("diag.station.noChanges")
  else
    lines[#lines + 1] = "  " .. T("diag.station.top", #top)
    for i = 1, #top do lines[#lines + 1] = "   " .. _priceLine(top[i], T, labels, suffix_labels, item_name) end
  end
  return table.concat(lines, "\n")
end

-- Public API (stable)
-- /sb2 price <item>. Bez riadku pre polozku vrati text "polozka nie je na trhu stanice".
function sb2_diag.price(state, rows, item, T, labels, suffix_labels, item_name)
  sb2_util.require(type(state) == "table" and type(rows) == "table", "diag price: state and rows required")
  for i = 1, #rows do
    if rows[i].item == item then
      local row = rows[i]
      local lines = { T("diag.price.title", item, tostring(state.station_id)) }
      lines[#lines + 1] = "  " .. _priceLine(row, T, labels, suffix_labels, item_name)
      local reasons = sb2_market_view.detailReasons(row, labels or {}, suffix_labels or {}, T, item_name)
      -- riadok ceny ukaze prvych MAX_REASONS dovodov; ak ich je viac, nasleduje cely zoznam
      if #reasons > sb2_diag.MAX_REASONS then
        for j = 1, #reasons do
          lines[#lines + 1] = "   " .. string.format("%+d%% %s", reasons[j].delta_pct, reasons[j].text)
        end
      end
      lines[#lines + 1] = "  " .. T("diag.price.factors", string.format("%.3f", row.m_local or 0),
        string.format("%.3f", row.a_regional or 0), string.format("%.3f", row.m_global or 0),
        string.format("%+.3f", row.p_pressure or 0))
      return table.concat(lines, "\n")
    end
  end
  return T("diag.price.notTracked", item, tostring(state.station_id))
end

-- Public API (stable)
-- /sb2 trades [N]. state.player_trades = { day, ids = {report_id}, units = { ["<hrac>|<item>"] = n } } (sb2_trade_report);
-- cfg = trade config (strop max_units_per_player_item_day), cfg nil = obchody sa nepocitaju.
function sb2_diag.trades(state, cfg, n, T)
  sb2_util.require(type(state) == "table", "diag trades: state required")
  n = n or sb2_diag.DEFAULT_TRADES
  local lines = { T("diag.trades.title", tostring(state.station_id)) }
  if type(cfg) ~= "table" or cfg.enabled ~= true then lines[#lines + 1] = "  " .. T("diag.trades.disabled") end
  local b = state.player_trades
  if type(b) ~= "table" or type(b.ids) ~= "table" or #b.ids == 0 then
    lines[#lines + 1] = "  " .. T("diag.trades.none")
    return table.concat(lines, "\n")
  end
  local shown = math.min(n, #b.ids)
  lines[#lines + 1] = "  " .. T("diag.trades.reports", shown, #b.ids)
  for i = #b.ids, #b.ids - shown + 1, -1 do lines[#lines + 1] = "   " .. tostring(b.ids[i]) end
  local cap = type(cfg) == "table" and cfg.max_units_per_player_item_day or nil
  local keys = sb2_util.sortedKeys(b.units or {})
  if b.day ~= state.day_index or #keys == 0 then
    lines[#lines + 1] = "  " .. T("diag.trades.noUnits", tostring(state.day_index))
  else
    lines[#lines + 1] = "  " .. T("diag.trades.units", tostring(b.day), cap and tostring(cap) or "?")
    for i = 1, math.min(#keys, sb2_diag.MAX_UNIT_LINES) do
      local used = b.units[keys[i]]
      local mark = (cap and type(used) == "number" and used >= cap) and (" " .. T("diag.trades.capped")) or ""
      lines[#lines + 1] = "   " .. keys[i] .. ": " .. tostring(used) .. "/" .. (cap and tostring(cap) or "?") .. mark
    end
    if #keys > sb2_diag.MAX_UNIT_LINES then
      lines[#lines + 1] = "   " .. T("diag.more", #keys - sb2_diag.MAX_UNIT_LINES)
    end
  end
  return table.concat(lines, "\n")
end

-- Public API (stable)
-- Odpoved svetu bez stanice / bez stavu: why = no_uid | no_world_id | no_state | invalid_state | error.
function sb2_diag.worldProblem(why, detail, T)
  local text = T("diag.world." .. tostring(why))
  if detail ~= nil and detail ~= "" then text = text .. " (" .. tostring(detail) .. ")" end
  return text
end

-- Public API (stable)
-- /sb2 day: reply z UniverseHost:advanceDay ({ ok, day_before, day } | { ok = false, reason }).
function sb2_diag.dayReply(reply, T)
  if type(reply) == "table" and reply.ok == true then
    return T("diag.day.done", tostring(reply.day_before), tostring(reply.day))
  end
  return T("diag.day.failed", tostring(type(reply) == "table" and reply.reason or "?"))
end

-- Public API (stable)
-- Nazov exportu (engine ho zredukuje na [a-z0-9_-]): chronicle_<uid>_day<den>.
function sb2_diag.exportName(uid, day)
  local safe = string.lower(string.gsub(tostring(uid or "universe"), "[^%w]", ""))
  if safe == "" then safe = "universe" end
  return "chronicle_" .. safe .. "_day" .. tostring(_isInt(day) and day or 0)
end

-- Public API (stable)
-- Jeden riadok exportu: "#14 | day 12 | MARKET | <veta> | causes: #3, #5". format_args ako v paneli Denik.
function sb2_diag.exportLine(rec, T, format_args)
  local group = sb2_eventlog_view.group(rec.t)
  local parts = { "#" .. tostring(rec.n), T("diag.export.day", tostring(rec.d)), T("eventlog.group." .. group),
    sb2_eventlog_view.text(rec, T, format_args) }
  if type(rec.c) == "table" and #rec.c > 0 then
    local causes = {}
    for i = 1, #rec.c do causes[i] = "#" .. tostring(rec.c[i]) end
    parts[#parts + 1] = T("diag.export.causes", table.concat(causes, ", "))
  end
  local text = table.concat(parts, " | ")
  -- riadok exportu je jeden riadok suboru: zalomenia z prekladu/parametrov sa nahradia medzerou
  text = string.gsub(text, "[\r\n]+", " ")
  return text
end

-- Public API (stable)
-- Cely text exportu. records = zaznamy v lubovolnom poradi (zoradia sa podla n vzostupne),
-- meta = { uid, log_uid, day, lang, total, damaged?, truncated? }. Riadky oddelene "\n", na konci "\n".
function sb2_diag.exportText(records, meta, T, format_args)
  sb2_util.require(type(records) == "table" and type(meta) == "table", "diag export: records and meta required")
  local sorted = {}
  for i = 1, #records do sorted[i] = records[i] end
  table.sort(sorted, function(a, b) return a.n < b.n end)
  local lines = { "# " .. T("diag.export.header"),
    "# " .. T("diag.export.meta", tostring(meta.uid or "?"), tostring(meta.log_uid or "?"), tostring(meta.day or "?"),
      #sorted, tostring(meta.lang or "?")) }
  if (meta.damaged or 0) > 0 or meta.truncated then
    lines[#lines + 1] = "# " .. T("diag.export.incomplete", tostring(meta.damaged or 0))
  end
  for i = 1, #sorted do lines[#lines + 1] = sb2_diag.exportLine(sorted[i], T, format_args) end
  return table.concat(lines, "\n") .. "\n"
end

-- Public API (stable)
-- Vsetky citatelne zaznamy dennika cez query (strankovanie podla `before`, query vracia od najnovsieho).
-- query(filter) -> list, info (sb2_event_log Log:query). Vrati list, { damaged, truncated }. Ochrana proti
-- zacykleniu: najviac max_pages stran; strana bez postupu skonci.
function sb2_diag.collectRecords(query, page_size, max_pages)
  local out, info = {}, { damaged = 0, truncated = false }
  local before = nil
  for _ = 1, max_pages or 1000 do
    local recs, qinfo = query({ before = before, limit = page_size })
    if type(qinfo) == "table" then info.damaged = math.max(info.damaged, qinfo.damaged or 0) end
    if type(recs) ~= "table" or #recs == 0 then return out, info end
    local oldest = before
    for i = 1, #recs do
      out[#out + 1] = recs[i]
      if oldest == nil or recs[i].n < oldest then oldest = recs[i].n end
    end
    if oldest == before or oldest <= 1 then return out, info end
    before = oldest
  end
  info.truncated = true
  return out, info
end

-- Public API (stable)
-- Odpoved /sb2 export: path = cesta zo engine (universe.writeExport) alebo nil + err.
function sb2_diag.exportReply(path, err, count, T)
  if type(path) == "string" and path ~= "" then return T("diag.export.done", count, path) end
  return T("diag.export.failed", tostring(err or "?"))
end

_G["sb2_diag"] = sb2_diag
return sb2_diag
