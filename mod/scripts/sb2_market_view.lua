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
  name = string.gsub(name, "^%s+", "")
  name = string.gsub(name, "%s+$", "")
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

-- Public API (stable)
-- Text dovodov pre vybrany riadok: "+30% Blokada Apexov" per riadok.
-- labels: mapa label -> zobrazeny text (sb2_i18n.section("reason")), chybajuci
-- label sa zobrazi ako surovy kluc (vidno, ze chyba preklad, nie ticho).
-- suffix_labels (volitelne): preklad dynamickeho sufixu, napr. frakcie
-- (sb2_i18n.section("faction")) -> "Blokada Apex" namiesto "Blokada apex".
-- translate (volitelne, sb2_i18n.t): ak riadok nesie `reason` ({key, params}, z eventu),
-- text sa zlozi cez sb2_faction_economy.formatReason (napr. vojna Apex-Floran, KI-007);
-- inak plati label lookup vyssie. `reason` bez `translate` = error (no silent fallback).
function sb2_market_view.reasonLines(top_reasons, labels, line_fmt, suffix_labels, translate)
  line_fmt = line_fmt or "%+d%% %s"
  suffix_labels = suffix_labels or {}
  local lines = {}
  for i = 1, #(top_reasons or {}) do
    local reason = top_reasons[i]
    local text = nil
    if reason.reason ~= nil then
      sb2_util.require(type(translate) == "function", "reasonLines: reason for '" .. tostring(reason.label) .. "' needs translate function")
      text = sb2_faction_economy.formatReason(reason.reason, translate)
    else
      text = labels[reason.label]
    end
    if text == nil then
      -- label moze mat dynamicky suffix (blockade_apex): skus prefix pred poslednym '_'
      local prefix, suffix = string.match(reason.label, "^(.-)_([^_]+)$")
      if prefix and labels[prefix] then
        text = labels[prefix] .. " " .. (suffix_labels[suffix] or suffix)
      else
        text = reason.label
      end
    end
    lines[#lines + 1] = string.format(line_fmt, reason.delta_pct, text)
  end
  return lines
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

_G["sb2_market_view"] = sb2_market_view
return sb2_market_view
