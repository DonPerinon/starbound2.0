-- mod/scripts/sb2_market_view.lua
-- Prezentacna logika breakdown panelu sb2_market (economy-system.md 5.4):
-- filter podla kategorie / len zmenene dnes, formatovanie riadkov, texty dovodov.
-- Cisty modul – ziadne widget/world API, testovatelny mimo hry.
-- Used by: objects/sb2_market/sb2_market_pane.lua
-- Performance: cold path (pri otvoreni panelu a zmene filtra)
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

-- Internal: nacita zavislost v Starbounde (asset cesta, modul sa registruje ako
-- global) aj v standalone Lua (package.path, modul vracia tabulku).
local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_util = sb2_load("sb2_util")
local sb2_faction_economy = sb2_load("sb2_faction_economy")

local sb2_market_view = {}

-- Public API (stable)
-- rows: vystup sb2_market_state.breakdownRows. category: string alebo "all".
-- changed_only: true = iba riadky s delta_pct ~= 0.
function sb2_market_view.filterRows(rows, category, changed_only)
  local out = {}
  for i = 1, #rows do
    local row = rows[i]
    local cat_ok = (category == nil or category == "all" or row.category == category)
    local chg_ok = (not changed_only) or (row.delta_pct ~= 0)
    if cat_ok and chg_ok then
      out[#out + 1] = row
    end
  end
  return out
end

-- Public API (stable)
-- Zoznam kategorii pritomnych v riadkoch (zoradeny), pre filter tlacidla.
function sb2_market_view.categories(rows)
  local seen = {}
  for i = 1, #rows do
    if rows[i].category then seen[rows[i].category] = true end
  end
  return sb2_util.sortedKeys(seen)
end

-- Internal: pocet UTF-8 znakov (Lua 5.1 nema utf8 kniznicu; %-14s pocita bajty).
local function utf8Len(s)
  local _, n = string.gsub(s, "[^\128-\191]", "")
  return n
end

-- Internal: prvych n UTF-8 znakov (nerozreze viacbajtovy znak).
local function utf8Sub(s, n)
  local count, i = 0, 1
  while i <= #s do
    local c = string.byte(s, i)
    if c < 128 or c >= 192 then
      count = count + 1
      if count > n then return string.sub(s, 1, i - 1) end
    end
    i = i + 1
  end
  return s
end

-- Public API (stable)
-- Zobrazovany nazov polozky: farebne tagy (^orange;) prec, prazdny -> item id.
function sb2_market_view.cleanName(name, fallback)
  if type(name) ~= "string" then return fallback end
  name = string.gsub(name, "%^[^;]*;", "")
  name = string.gsub(name, "^[ \t\r\n]+", "")
  name = string.gsub(name, "[ \t\r\n]+$", "")
  if name == "" then return fallback end
  return name
end

-- Public API (stable)
-- Jeden riadok tabulky podla formatu z pane configu.
-- fmt ma 8 miest: item, base, M_local, A_regional, M_global, tlak %, final, delta %
-- display_name (volitelne): herny nazov polozky (napr. z root.itemConfig); inak row.item.
-- Sirka sa pocita v znakoch, nie bajtoch, aby cesky nazov nerozbil stlpce.
function sb2_market_view.formatRow(row, fmt, item_width, display_name)
  item_width = item_width or 14
  local name = display_name or row.item
  if utf8Len(name) > item_width then
    name = utf8Sub(name, item_width - 1) .. "~"
  end
  -- dorovnanie na sirku v znakoch; %-Ns v fmt potom uz nic neprida
  name = name .. string.rep(" ", item_width - utf8Len(name))
  return string.format(fmt,
    name, row.base, row.m_local, row.a_regional, row.m_global,
    sb2_util.round(row.p_pressure * 100), row.final, row.delta_pct)
end

-- Public API (stable)
-- Bunky jedneho riadku tabulky pre stlpcovy list (jeden label na stlpec, font hry nie je
-- monospace, takze zarovnanie medzerami v jednom labeli nesedi s hlavickou).
-- formats: 8 formatov v poradi item, base, M_local, A_regional, M_global, tlak %, final, delta %
-- (z pane configu, sekcia sb2.marketColumns). Nazov sa skrati na item_width znakov (UTF-8).
-- Vrati pole 8 retazcov. Chybajuci format = error (no silent fallback).
function sb2_market_view.formatCells(row, formats, item_width, display_name)
  sb2_util.require(type(formats) == "table" and #formats == 8, "formatCells: 8 column formats required")
  item_width = item_width or 14
  local name = display_name or row.item
  if utf8Len(name) > item_width then
    name = utf8Sub(name, item_width - 1) .. "~"
  end
  local values = { name, row.base, row.m_local, row.a_regional, row.m_global,
    sb2_util.round(row.p_pressure * 100), row.final, row.delta_pct }
  local cells = {}
  for i = 1, 8 do cells[i] = string.format(formats[i], values[i]) end
  return cells
end

-- Public API (stable)
-- Cesta k ikone polozky z vysledku root.itemConfig ({ directory, config, parameters }).
-- inventoryIcon: absolutna cesta ("/items/x.png") alebo relativna k directory (ako vanilla
-- util.absolutePath); zoznam drawables -> prvy `image`. Chybajuca / nepouzitelna ikona -> fallback.
-- Vrati (cesta, true) pre ikonu polozky, (fallback, false) inak.
function sb2_market_view.itemIconPath(item_cfg, fallback)
  if type(item_cfg) ~= "table" or type(item_cfg.config) ~= "table" then return fallback, false end
  local icon = item_cfg.config.inventoryIcon
  if type(icon) == "table" then
    icon = type(icon[1]) == "table" and icon[1].image or nil
  end
  if type(icon) ~= "string" or icon == "" then return fallback, false end
  if string.sub(icon, 1, 1) == "/" then return icon, true end
  local dir = item_cfg.directory
  if type(dir) ~= "string" or dir == "" then return fallback, false end
  if string.sub(dir, -1) ~= "/" then dir = dir .. "/" end
  return dir .. icon, true
end

-- Public API (stable)
-- Mierka ikony, aby sa zmestila do stvorca max_px (riadok trhu ma 16x16): nil = netreba menit
-- (ikona je mensia alebo rovnaka), inak max_px / dlhsia strana. size = {w, h} z root.imageSize.
function sb2_market_view.iconScale(size, max_px)
  if type(size) ~= "table" or type(size[1]) ~= "number" or type(size[2]) ~= "number" then return nil end
  local longest = math.max(size[1], size[2])
  if longest <= max_px then return nil end
  return max_px / longest
end

-- Internal: text jedneho dovodu (label lookup, dynamicky sufix, reason z eventu); spolocne pre
-- reasonLines a detailReasons
local function reasonText(reason, labels, suffix_labels, translate, item_name)
  local text = nil
  if reason.chain ~= nil then
    -- industrial chains: "input: <item> <its change> (<root cause of the input>)"
    sb2_util.require(type(translate) == "function", "reasonLines: chain reason needs translate function")
    local c = reason.chain
    local name = item_name and item_name(c.input) or c.input
    local pct = sb2_market_view.formatPct(c.pct, translate, true)
    if c.cause == nil then return translate("chain.reason", name, pct) end
    local cause = reasonText({ label = c.cause.label, reason = c.cause.reason }, labels, suffix_labels, translate)
    return translate("chain.reasonCause", name, pct, cause)
  end
  if reason.reason ~= nil then
    sb2_util.require(type(translate) == "function", "reasonLines: reason for '" .. tostring(reason.label) .. "' needs translate function")
    text = sb2_faction_economy.formatReason(reason.reason, translate)
  else
    text = labels[reason.label]
  end
  if text == nil then
    local prefix, suffix = string.match(reason.label, "^(.-)_([^_]+)$")
    if prefix and labels[prefix] then
      text = labels[prefix] .. " " .. (suffix_labels[suffix] or suffix)
    else
      text = reason.label
    end
  end
  return text
end

-- Internal: meno hraca, ktory dnes najviac tlacil (KI-018), alebo nil
local function pressureWho(row)
  return (type(row.pressure_player) == "string" and #row.pressure_player > 0) and row.pressure_player or nil
end

-- Public API (stable)
-- Text dovodov pre vybrany riadok: "+30% Blokada Apexov" per riadok.
-- labels: mapa label -> zobrazeny text (sb2_i18n.section("reason")), chybajuci
-- label sa zobrazi ako surovy kluc (vidno, ze chyba preklad, nie ticho).
-- suffix_labels (volitelne): preklad dynamickeho sufixu, napr. frakcie
-- (sb2_i18n.section("faction")) -> "Blokada Apex" namiesto "Blokada apex".
-- translate (volitelne, sb2_i18n.t): ak riadok nesie `reason` ({key, params}, z eventu),
-- text sa zlozi cez sb2_faction_economy.formatReason (napr. vojna Apex-Floran, KI-007);
-- inak plati label lookup vyssie. `reason` bez `translate` = error (no silent fallback).
function sb2_market_view.reasonLines(top_reasons, labels, line_fmt, suffix_labels, translate, item_name)
  line_fmt = line_fmt or "%+d%% %s"
  suffix_labels = suffix_labels or {}
  local lines = {}
  for i = 1, #(top_reasons or {}) do
    local reason = top_reasons[i]
    -- label moze mat dynamicky suffix (blockade_apex): reasonText skusi prefix pred poslednym '_'
    local text = reasonText(reason, labels, suffix_labels, translate, item_name)
    lines[#lines + 1] = string.format(line_fmt, reason.delta_pct, text)
  end
  return lines
end

-- ---------------------------------------------------------------------------------------------
-- Citatelnost terminalu (2026-12-30, docs/terminal-ui.md "Trh: citatelnost"): sirka textu podla
-- metriky fontu, orezanie a zalomenie podla pixelov, formatovanie cisel podla jazyka, farby smeru.
-- ---------------------------------------------------------------------------------------------

-- Internal: iteracia UTF-8 znakov (Lua 5.1 nema utf8 kniznicu)
local UTF8_CHAR = "[\1-\127\194-\244][\128-\191]*"
local COLOR_CODE = "%^[^;^]*;"

-- Public API (stable)
-- Metrika fontu z pane configu (sb2.textMetrics): { default = px, slack = nasobok, ellipsis = "..",
-- widths = { { px, "znaky" }, ... } }. Sirky su advance hobo.ttf pri fontSize 8 (interface px), slack
-- pokryva, ze engine meria o par % sirsie nez nahlad (tools/render_pane_preview.py DEFAULT_TEXT_SLACK).
-- Chybna metrika = error (no silent fallback).
function sb2_market_view.newMetrics(cfg)
  sb2_util.require(type(cfg) == "table" and type(cfg.default) == "number" and cfg.default > 0,
    "textMetrics: default width required")
  sb2_util.require(type(cfg.widths) == "table", "textMetrics: widths list required")
  local m = { map = {}, default = cfg.default, slack = cfg.slack or 1, ellipsis = cfg.ellipsis or ".." }
  for i = 1, #cfg.widths do
    local entry = cfg.widths[i]
    sb2_util.require(type(entry) == "table" and type(entry[1]) == "number" and type(entry[2]) == "string",
      "textMetrics: widths entry #" .. i .. " must be [px, chars]")
    for ch in string.gmatch(entry[2], UTF8_CHAR) do m.map[ch] = entry[1] end
  end
  return m
end

-- Internal: sirka jedneho znaku bez slacku
local function charWidth(m, ch) return m.map[ch] or m.default end

-- Public API (stable)
-- Odhad sirky textu v interface px (farebne kody ^...; sa nepocitaju), vratane slacku.
function sb2_market_view.textWidth(text, m)
  local w = 0
  for ch in string.gmatch((string.gsub(text, COLOR_CODE, "")), UTF8_CHAR) do w = w + charWidth(m, ch) end
  return w * m.slack
end

-- Internal: rozdeli text na tokeny { s, w } (znak alebo farebny kod so sirkou 0)
local function tokens(text, m)
  local out, i = {}, 1
  while i <= #text do
    local s, e = string.find(text, "^" .. COLOR_CODE, i)
    if s then
      out[#out + 1] = { string.sub(text, s, e), 0 }
      i = e + 1
    else
      local ch = string.match(text, "^" .. UTF8_CHAR, i) or string.sub(text, i, i)
      out[#out + 1] = { ch, charWidth(m, ch) * m.slack }
      i = i + #ch
    end
  end
  return out
end

-- Public API (stable)
-- Text orezany tak, aby sa zmestil do max_px; orezany konci m.ellipsis (font nema znak "...").
-- Farebne kody ostavaju zachovane.
function sb2_market_view.fitText(text, max_px, m)
  if sb2_market_view.textWidth(text, m) <= max_px then return text end
  local budget = max_px - sb2_market_view.textWidth(m.ellipsis, m)
  local parts, w = {}, 0
  local list = tokens(text, m)
  for i = 1, #list do
    if w + list[i][2] > budget then break end
    w = w + list[i][2]
    parts[#parts + 1] = list[i][1]
  end
  local out = string.gsub(table.concat(parts), "[ \t]+$", "")
  return out .. m.ellipsis
end

-- Public API (stable)
-- Zalomenie textu po slovach na max_px. first_prefix ide pred prvy riadok, cont_prefix pred kazdy dalsi
-- (visiace odsadenie: zalomene riadky drzia odsadenie urovne). Slovo dlhsie nez riadok sa rozdeli.
-- Vrati zoznam riadkov (bez "\n").
function sb2_market_view.wrapText(text, max_px, m, first_prefix, cont_prefix)
  first_prefix, cont_prefix = first_prefix or "", cont_prefix or ""
  local lines = {}
  local cur, cur_w, has_word = first_prefix, sb2_market_view.textWidth(first_prefix, m), false
  local cont_w = sb2_market_view.textWidth(cont_prefix, m)
  local space_w = charWidth(m, " ") * m.slack
  local function newLine()
    lines[#lines + 1] = cur
    cur, cur_w, has_word = cont_prefix, cont_w, false
  end
  -- ASCII medzery explicitne: %s/%S zavisi od locale (0xA0 z UTF-8 U+00A0 nesmie rozdelit znak)
  for word in string.gmatch(text, "[^ \t\r\n]+") do
    local ww = sb2_market_view.textWidth(word, m)
    if has_word and cur_w + space_w + ww > max_px then newLine() end
    if ww > max_px - cur_w then
      -- slovo sa nezmesti ani na prazdny riadok: po znakoch
      local list = tokens(word, m)
      for i = 1, #list do
        if has_word and cur_w + list[i][2] > max_px then newLine() end
        cur, cur_w, has_word = cur .. list[i][1], cur_w + list[i][2], true
      end
    else
      if has_word then cur, cur_w = cur .. " ", cur_w + space_w end
      cur, cur_w, has_word = cur .. word, cur_w + ww, true
    end
  end
  if has_word or #lines == 0 then lines[#lines + 1] = cur end
  return lines
end

-- Public API (stable)
-- Cele cislo s oddelovacom tisicov (sep z jazyka, kluc num.thousands): 125000 -> "125 000".
function sb2_market_view.formatInt(n, sep)
  n = sb2_util.round(n)
  local s = tostring(math.abs(n))
  local out = string.gsub(string.reverse(s), "(%d%d%d)", "%1\1")
  out = string.reverse(out)
  out = string.gsub(out, "^\1", "")
  out = string.gsub(out, "\1", sep or "")
  return (n < 0 and "-" or "") .. out
end

-- Public API (stable)
-- Percento podla jazyka (kluc num.pct: en "+30%", cs/sk "+30 %" s nezlomitelnou medzerou).
-- signed = true: "+N" / "-N", nula bez znamienka.
function sb2_market_view.formatPct(n, translate, signed)
  n = sb2_util.round(n)
  local text = (signed and n ~= 0) and string.format("%+d", n) or tostring(n)
  return translate("num.pct", text)
end

-- Public API (stable)
-- Farba podla smeru zmeny ceny (pane config sb2.colors): n > 0 = "up" (cena hore = horsie pre hraca),
-- n < 0 = "down", inak "flat". Vrati text obaleny farbou a ^reset;.
function sb2_market_view.colorize(text, n, colors)
  local code = (n > 0 and colors.up) or (n < 0 and colors.down) or colors.flat or ""
  if code == "" then return text end
  return code .. text .. "^reset;"
end

-- Public API (stable)
-- Dovody vybraneho riadku trhu pre detail: { { delta_pct, text } } podla |delta| zostupne.
-- Hracsky tlak je jeden riadok: dovod `player_pressure` dostane meno hraca ("Hracsky tlak (Gamma)",
-- kluc market.pressureReason); ak v top dovodoch nie je, ale riadok tlak ma (p_pressure), prida sa.
-- translate = sb2_i18n.t (povinne).
function sb2_market_view.detailReasons(row, labels, suffix_labels, translate, item_name)
  sb2_util.require(type(translate) == "function", "detailReasons: translate function required")
  suffix_labels = suffix_labels or {}
  local out, has_pressure = {}, false
  local who = pressureWho(row)
  local reasons = row.top_reasons or {}
  for i = 1, #reasons do
    local r = reasons[i]
    local text
    if r.label == "player_pressure" then
      has_pressure = true
      text = who and translate("market.pressureReason", who) or reasonText(r, labels, suffix_labels, translate)
    else
      text = reasonText(r, labels, suffix_labels, translate, item_name)
    end
    out[#out + 1] = { delta_pct = r.delta_pct, text = text, order = i }
  end
  local p = row.p_pressure
  if not has_pressure and type(p) == "number" and p == p and sb2_util.round(p * 100) ~= 0 then
    out[#out + 1] = { delta_pct = sb2_util.round(p * 100),
      text = who and translate("market.pressureReason", who) or (labels.player_pressure or "player_pressure"),
      order = #out + 1 }
  end
  table.sort(out, function(a, b)
    local da, db = math.abs(a.delta_pct), math.abs(b.delta_pct)
    if da ~= db then return da > db end
    return a.order < b.order
  end)
  return out
end

-- Public API (stable)
-- Bunky jedneho riadku trhu podla hodnot stlpcov (pane config sb2.marketColumns / breakdownColumns,
-- pole `value`): name, base, final, change (cena proti zakladu), delta (proti vcerajsku), reason
-- (hlavny dovod), mloc, areg, mglob, press. ctx = { translate, metrics, colors, thousands, name,
-- name_px, reason_text, reason_px }. Vrati mapu value -> text (s farebnymi kodmi).
function sb2_market_view.marketCells(row, ctx)
  local T, m, colors = ctx.translate, ctx.metrics, ctx.colors
  sb2_util.require(type(T) == "function" and type(m) == "table" and type(colors) == "table",
    "marketCells: translate, metrics and colors required")
  local function pct(n) return sb2_market_view.colorize(sb2_market_view.formatPct(n, T, true), sb2_util.round(n), colors) end
  local function mult(x)
    local n = sb2_util.round((x - 1) * 100)
    return sb2_market_view.colorize(string.format("%.2f", x), n, colors)
  end
  local change = (row.base and row.base > 0) and ((row.final - row.base) / row.base * 100) or 0
  local reason = ctx.reason_text or T("market.noReasons")
  -- cena sa (po zaokruhleni) nezmenila: dovod by mátol ("Nedostatek" pri 0 %), ukaz "bez zmeny" (in-game 2026-12-31)
  if sb2_util.round(change) == 0 and sb2_util.round(row.delta_pct or 0) == 0 and row.final == row.base then reason = T("market.noReasons") end
  return {
    name = sb2_market_view.fitText(ctx.name or row.item, ctx.name_px or 124, m),
    base = sb2_market_view.formatInt(row.base, ctx.thousands),
    final = sb2_market_view.formatInt(row.final, ctx.thousands),
    change = pct(change),
    delta = pct(row.delta_pct or 0),
    reason = sb2_market_view.fitText(reason, ctx.reason_px or 140, m),
    mloc = mult(row.m_local),
    areg = pct((row.a_regional or 0) * 100),
    mglob = mult(row.m_global),
    press = pct((row.p_pressure or 0) * 100),
  }
end

-- Public API (stable)
-- Riadok detailu "Hracsky tlak: +N % (meno)" pre vybrany riadok trhu (docs/player-trade-loop.md 4.3) alebo nil,
-- ak tlak po zaokruhleni nie je (|N| < 1). Meno = row.pressure_player (KI-018), bez neho "?" (vanilla engine).
-- translate = sb2_i18n.t (kluc market.playerPressure, argumenty "+N", meno).
function sb2_market_view.pressureLine(row, translate)
  sb2_util.require(type(translate) == "function", "pressureLine: translate function required")
  local p = type(row) == "table" and row.p_pressure or nil
  if type(p) ~= "number" or p ~= p then return nil end
  local pct = sb2_util.round(p * 100)
  if pct == 0 then return nil end
  local who = (type(row.pressure_player) == "string" and #row.pressure_player > 0) and row.pressure_player or "?"
  return translate("market.playerPressure", string.format("%+d", pct), who)
end

-- Public API (stable)
-- Id stanice nebeskeho sveta "CelestialWorld_x_y_z_planet[_satellite]" -> celestial koordinat
-- { location = {x,y,z}, planet = p, satellite = s } pre celestial.planetName; iny tvar -> nil.
function sb2_market_view.stationCoordinate(station_id)
  if type(station_id) ~= "string" then return nil end
  local rest = station_id:match("^CelestialWorld_(.+)$")
  if rest == nil then return nil end
  local nums = {}
  for part in (rest .. "_"):gmatch("([^_]*)_") do
    local n = tonumber(part)
    if n == nil or n ~= math.floor(n) then return nil end
    nums[#nums + 1] = n
  end
  if #nums < 4 or #nums > 5 then return nil end
  return { location = { nums[1], nums[2], nums[3] }, planet = nums[4], satellite = nums[5] or 0 }
end

_G["sb2_market_view"] = sb2_market_view
return sb2_market_view
