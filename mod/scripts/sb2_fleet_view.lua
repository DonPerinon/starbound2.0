-- mod/scripts/sb2_fleet_view.lua
-- Texty Velitelskeho pultu a radia flotily (docs/player-power.md 9, 10, 16.8): riadky lodi, rozkazov a hlaseni,
-- nahlad sanci s dovodmi. Cisto z dat servera (sb2_fleet_host:list / preview), preklad cez T (sb2_i18n.t).
-- Used by: sb2_command_console_pane.lua, sb2_fleet_radio, testy
-- Performance: iba pri zmene dat (panel otvoreny)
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

local sb2_fleet_view = {}
local unpack = unpack or table.unpack -- luacheck: ignore (Lua 5.1 global, 5.3+ table.unpack)

sb2_fleet_view.ORDER_TYPES = { "escort", "patrol", "haul", "guard", "blockade", "return" }
sb2_fleet_view.ROUTE = { escort = true, haul = true }
sb2_fleet_view.OFFICER_ROLES = { "soldier", "engineer", "mechanic", "medic", "captain" }

local function _pct(v) return math.floor((v or 0) * 100 + 0.5) end

-- Public API (stable): parameter hlasenia -> text ({ k = kluc } sa prelozi, inak tostring)
function sb2_fleet_view.param(T, v)
  if type(v) == "table" and type(v.k) == "string" then return T(v.k) end
  if v == nil then return "" end
  return tostring(v)
end

-- Public API (stable): text hlasenia { k, p } v jazyku hraca
function sb2_fleet_view.reportText(T, r)
  local args = {}
  for i = 1, #(r.p or {}) do args[i] = sb2_fleet_view.param(T, r.p[i]) end
  return T(r.k, unpack(args))
end

local function _color(cond)
  if cond < 30 then return "^red;" end
  if cond < 50 then return "^orange;" end
  if cond < 100 then return "^yellow;" end
  return "^green;"
end

-- Public API (stable): stav lode (text)
function sb2_fleet_view.shipState(T, s)
  if s.status == "building" then return T("fleet.state.building", s.ready_day or "?") end
  if s.repair_until ~= nil then return T("fleet.state.repair", s.repair_until) end
  if (s.unpaid_days or 0) > 0 then return "^red;" .. T("fleet.state.unpaid") .. "^reset;" end
  if s.status == "reserve" then return T("fleet.state.reserve") end
  if s.order_type ~= nil then return T("fleet.order." .. s.order_type) end
  if s.crew < (s.crew_min or 0) then return "^orange;" .. T("fleet.state.undercrewed") .. "^reset;" end
  return T("fleet.state.idle")
end

-- Public API (stable): riadok zoznamu lodi { name, type, state, cond, crew }
function sb2_fleet_view.shipRow(T, s)
  return { id = s.id, name = s.name, type = T("fleet.type." .. s.type), state = sb2_fleet_view.shipState(T, s),
    cond = _color(s.condition) .. s.condition .. " %^reset;",
    crew = (s.crew < (s.crew_min or 0) and "^orange;" or "") .. s.crew .. "/" .. (s.crew_full or s.crew)
      .. (s.crew < (s.crew_min or 0) and "^reset;" or "") }
end

-- Public API (stable): detail vybranej lode (viac riadkov)
function sb2_fleet_view.shipDetail(T, s)
  local lines = { T("fleet.detail.ship", s.name, T("fleet.type." .. s.type), s.location_name or s.location or "-",
    string.format("%.1f", s.s or 0), s.level or 0, s.xp or 0) }
  lines[#lines + 1] = T("fleet.detail.upkeep", s.upkeep or 0, s.crew, s.crew_min or 0, s.crew_full or 0)
  if s.officer ~= nil then
    lines[#lines + 1] = T("fleet.detail.officer", s.officer.name, T("fleet.officer." .. s.officer.role))
  end
  if s.order ~= nil then lines[#lines + 1] = T("fleet.detail.order", T("fleet.order." .. (s.order_type or "return")),
    s.order_label or "") end
  if (s.unpaid_days or 0) > 0 then
    local left = (s.grace or 0) + 1 - s.unpaid_days
    lines[#lines + 1] = "^red;" .. T("fleet.detail.unpaid", s.unpaid_days) .. " "
      .. (left > 0 and T("fleet.detail.desert_in", left) or T("fleet.detail.deserting")) .. "^reset;"
  end
  return table.concat(lines, "\n")
end

-- Public API (stable): vysvetlenie nedoplatku poslednej udrzby (s poradim platenia) alebo nil
function sb2_fleet_view.shortageText(T, m)
  local u = m.upkeep
  if u == nil or (u.unpaid or 0) == 0 then return nil end
  return "^red;" .. T("fleet.upkeep.short", u.d, u.paid, u.px, u.unpaid) .. "^reset;\n" .. T("fleet.upkeep.rule")
end

-- Public API (stable): typ lode na kupu { id, label } (cena s dovodom alebo zamknuta uroven)
function sb2_fleet_view.typeLine(T, t)
  if not t.allowed then return T("fleet.buy.locked", T("fleet.type." .. t.id), T("power.tier." .. t.min_tier)) end
  local why = ""
  if t.metal ~= nil and math.abs(t.metal - 1) > 0.005 then why = " " .. T("fleet.buy.metal", string.format("%+d", _pct(t.metal - 1))) end
  if t.own ~= nil and t.own < 1 then why = why .. " " .. T("fleet.buy.own", _pct(1 - t.own)) end
  return T("fleet.buy.line", T("fleet.type." .. t.id), t.price, t.upkeep, t.crew[1], t.crew[2], string.format("%.1f", t.s)) .. why
end

-- Public API (stable): riadok aktivneho rozkazu
function sb2_fleet_view.orderRow(T, o)
  local status
  if o.on_hold then status = "^red;" .. T("fleet.ostate.on_hold") .. "^reset;"
  elseif o.status == "travel" then status = T("fleet.ostate.travel", o.start_day or "?")
  elseif o.last_result ~= nil then status = T("fleet.result." .. o.last_result)
  else status = T("fleet.ostate.active") end
  local odds = o.preview and T("fleet.odds.short", _pct(o.preview.ok), _pct(o.preview.damaged), _pct(o.preview.lost)) or ""
  return { id = o.id, label = T("fleet.order." .. o.type) .. " " .. (o.label or ""), status = status, odds = odds,
    days = o.end_day and T("fleet.ostate.until", o.end_day) or "" }
end

-- Internal: zdroj hrozby -> text
local function _source(T, s)
  local who = s.f and T("faction." .. s.f) or tostring(s.id or "")
  return T("fleet.src." .. s.k, who, _pct(s.p), string.format("%.1f", s.s or 0))
end

-- Public API (stable)
-- Nahlad rozkazu (10.2): sance, sila, hlavny a vedlajsie zdroje, cesta, udrzba. Vrati text (viac riadkov).
function sb2_fleet_view.previewText(T, pv)
  if pv == nil then return "" end
  if pv.ok ~= true then return "^orange;" .. sb2_fleet_view.errorText(T, pv) .. "^reset;" end
  local o = pv.odds
  local lines = { T("fleet.odds.line", _pct(o.ok), _pct(o.damaged), _pct(o.lost)) }
  if o.p_enc > 0 then
    lines[#lines + 1] = T("fleet.odds.contact", _pct(o.p_enc), string.format("%.1f", o.s_fleet), string.format("%.1f", o.s_threat),
      _pct(o.p_win))
  else
    lines[#lines + 1] = T("fleet.odds.calm", string.format("%.1f", o.s_fleet))
  end
  local src = {}
  for _, s in ipairs(pv.sources or {}) do
    src[#src + 1] = (s.main and "^yellow;" or "") .. _source(T, s) .. (s.main and "^reset;" or "")
  end
  if #src > 0 then lines[#lines + 1] = T("fleet.odds.sources", table.concat(src, ", ")) end
  lines[#lines + 1] = T("fleet.odds.time", pv.travel or 0, pv.start_day or "?", pv.end_day or "-", pv.upkeep or 0)
  if pv.war then lines[#lines + 1] = "^red;" .. T("fleet.odds.war", T("faction." .. tostring(pv.faction))) .. "^reset;" end
  if pv.war and (pv.betray == "pact" or pv.betray == "alliance") then
    lines[#lines + 1] = "^red;" .. T("fleet.odds.betray." .. pv.betray, T("faction." .. tostring(pv.faction))) .. "^reset;"
  end
  return table.concat(lines, "\n")
end

-- Public API (stable): chyba spravy (reason + extra) -> text
function sb2_fleet_view.errorText(T, r)
  local why = tostring(r.reason or "failed")
  if why == "tier" then return T("fleet.error.tier", T("power.tier." .. tostring(r.need))) end
  if why == "cap" then return T("fleet.error.cap", r.cap or 0) end
  if why == "insufficient" then return T("fleet.error.insufficient", r.px or 0) end
  if why == "refused_war" then return T("fleet.error.refused_war", T("faction." .. tostring(r.faction))) end
  if why == "undercrewed" then return T("fleet.error.undercrewed", tostring(r.ship), r.crew or 0, r.min or 0) end
  if why == "too_damaged" then return T("fleet.error.too_damaged", tostring(r.ship), r.cond or 0) end
  if why == "ship_busy" then return T("fleet.error.ship_busy", tostring(r.ship or "")) end
  if why == "blockade_cap" then return T("fleet.error.blockade_cap", r.max or 0) end
  if why == "confirm_war" then
    local text = T("fleet.error.confirm_war", T("faction." .. tostring(r.faction)))
    if r.betray == "pact" or r.betray == "alliance" then
      text = text .. " " .. T("fleet.odds.betray." .. r.betray, T("faction." .. tostring(r.faction)))
    end
    return text
  end
  if why == "truce" then return T("fleet.error.truce", T("faction." .. tostring(r.faction)), r.until_day or "?") end
  return T("fleet.error." .. why)
end

-- Public API (stable): hlavicka pultu (pokladnica, sloty, aktualna stanica)
function sb2_fleet_view.header(T, m)
  local here = m.here_name and (m.here_name .. (m.shipyard and (" " .. T("fleet.head.shipyard")) or "")) or T("fleet.head.nowhere")
  return T("fleet.head.line", math.floor(m.treasury or 0), string.format("%g", m.used or 0), m.cap or 0,
    T("power.tier." .. tostring(m.tier)), here)
end

-- Public API (stable): riadky hlaseni (najnovsie hore) { day, text, sev }
function sb2_fleet_view.reportRows(T, reports)
  local rows = {}
  for i = #(reports or {}), 1, -1 do
    local r = reports[i]
    local color = r.s >= 3 and "^red;" or (r.s == 2 and "^yellow;" or "")
    rows[#rows + 1] = { n = r.n, day = T("fleet.report.day", r.d), text = color .. sb2_fleet_view.reportText(T, r)
      .. (color ~= "" and "^reset;" or ""), sev = r.s }
  end
  return rows
end

-- Public API (stable): zlucena radiova sprava pre nove hlasenia (1 = text hlasenia, viac = pocet + posledne)
function sb2_fleet_view.radioText(T, fresh)
  if #fresh == 0 then return nil end
  local last = sb2_fleet_view.reportText(T, fresh[#fresh])
  if #fresh == 1 then return T("fleet.radio.one", last) end
  return T("fleet.radio.many", #fresh, last)
end

-- Public API (stable): zoznam kategorii nakladu pre Prepravu (exporty zdrojovej stanice)
function sb2_fleet_view.cargoOf(stations, sid)
  for _, s in ipairs(stations or {}) do
    if s.id == sid then return sb2_util.deepCopy(s.exports or {}) end
  end
  return {}
end

_G["sb2_fleet_view"] = sb2_fleet_view
return sb2_fleet_view
