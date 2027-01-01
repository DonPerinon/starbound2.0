-- mod/scripts/sb2_power_view.lua
-- Prezentacia pohladu Uzemie (docs/player-power.md 12.2): z odpovede sb2.universe.powerStatus postavi
-- riadky listu a detail stanice (dovody po dnoch, tempo, predpoved, investicia). Cisty modul, texty cez
-- translate. Used by: sb2_power_panel, testy
-- Performance: cold path (otvorenie / obnovenie pohladu), O(riadky <= ui.max_rows)
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local sb2_power_view = {}

local function _pct(v) return math.floor(v * 100 + 0.5) end

-- Public API (stable): "+2.9" (percentualne body s desatinou a znamienkom), nil -> "?"
function sb2_power_view.signed(v)
  if v == nil then return "?" end
  return string.format("%+.1f", v * 100)
end

local function _dec(v) return string.format("%.1f", v * 100) end

local function _faction(names, id) return names(id) or tostring(id) end

-- Internal: dovody posledneho dna "obchod clenov +0.9 %, zmluva +2.3 %"
local function _sources(row, T)
  local parts = {}
  for _, s in ipairs(row.src or {}) do
    parts[#parts + 1] = T("power.src." .. s[1]) .. " " .. sb2_power_view.signed(s[2]) .. " %"
  end
  if #parts == 0 then return T("power.detail.nosrc", "") end
  return T("power.detail.src", table.concat(parts, ", "))
end

-- Public API (stable)
-- Detail stanice: najviac 4 riadky (dovody, tempo, predpoved, investicia).
function sb2_power_view.detail(row, T)
  local f = row.forecast or { kind = "unknown" }
  local forecast = f.days and T("power.forecast." .. f.kind, f.days) or T("power.forecast." .. f.kind, "")
  local lines = { _sources(row, T),
    T("power.detail.rates", sb2_power_view.signed(row.rate), sb2_power_view.signed(row.rival_rate)) .. " " .. forecast }
  if row.pending and row.pending > 0 then lines[#lines + 1] = T("power.detail.pending", _dec(row.pending)) end
  if row.owned_since ~= nil and (row.blockaded_by ~= nil or row.siege_days ~= nil) then
    lines[#lines + 1] = T("power.detail.siege", tostring(row.blockaded_by or "?"), tostring(row.siege_days or 0))
  end
  if not row.eligible then
    lines[#lines + 1] = T("power.invest.locked", "")
  else
    local a, b = row.invest[1], row.invest[2]
    if a.pct > 0 then
      lines[#lines + 1] = T("power.invest.preview", tostring(a.px), _dec(a.pct), tostring(b.px), _dec(b.pct))
    else
      lines[#lines + 1] = T("power.error.cap", "")
    end
  end
  return table.concat(lines, "\n")
end

-- Public API (stable)
-- reply = odpoved powerStatus (ok, rows). names = fn(faction_id) -> meno.
-- Vrati { note (prazdny stav / spiaca firma) | nil, header, rows = { { tag, text, reason, detail, station } } }.
function sb2_power_view.build(reply, T, names)
  if reply.dormant ~= nil then return { note = T("power.dormant." .. reply.dormant, ""), rows = {} } end
  local out = { rows = {} }
  out.header = T("power.header", reply.company, T("power.tier." .. reply.tier), reply.p,
    string.format("%+d", reply.income or 0))
  for i = 1, #reply.rows do
    local r = reply.rows[i]
    local rival = r.rival and T("power.row.rival", _faction(names, r.rival), _pct(r.rival_share))
      or T("power.row.norival", "")
    local status = r.owned_since and T("power.row.owned", r.owned_since)
      or T("power.row.target", _pct(reply.threshold))
    if r.rate ~= nil then status = status .. ", " .. T("power.row.rate", sb2_power_view.signed(r.rate)) end
    if r.owned_since and (r.tariff or 0) > 0 then status = status .. ", " .. T("power.row.tariff", _pct(r.tariff)) end
    local tag = r.owned_since and "owned" or (r.here and "here" or "station")
    out.rows[i] = { tag = T("power.tag." .. tag, ""), section = tag,
      text = T("power.row", r.name, tostring(r.tier) .. (r.tier_known and "" or "?"), _pct(r.co), rival),
      reason = status, detail = sb2_power_view.detail(r, T), station = r }
  end
  if #out.rows == 0 then out.note = T("power.empty", "") end
  if (reply.hidden or 0) > 0 then
    out.rows[#out.rows + 1] = { tag = "", section = "station", text = T("power.more", reply.hidden) }
  end
  -- P1: postoj frakcii (krivda, posledne pravidlo, akcie) a otvorene ponuky
  for _, s in ipairs(reply.stance or {}) do
    out.rows[#out.rows + 1] = sb2_power_view.stanceRow(s, T, names)
  end
  for _, o in ipairs(reply.offers or {}) do
    out.rows[#out.rows + 1] = { tag = T("power.tag.offer", ""), section = "offer",
      text = T("power.offer." .. o.kind, _faction(names, o.faction)),
      reason = T("power.offer.until", o.expires_day, o.id),
      detail = T("power.offer.how", o.id, o.id) }
  end
  if out.note ~= nil and #out.rows > 0 then out.note = nil end
  if (reply.tariff_income or 0) > 0 then
    out.header = out.header .. " " .. T("power.header.tariff", tostring(reply.tariff_income))
  end
  return out
end

-- Public API (stable)
-- Riadok postoja frakcie voci firme: "Apex: krivda 45 %" + stav (vojna, clo, pakt) + detail (pravidlo, vstupy).
function sb2_power_view.stanceRow(s, T, names)
  local flags = {}
  if s.war_since ~= nil then flags[#flags + 1] = T("power.stance.war", s.war_since) end
  if s.tariff then flags[#flags + 1] = T("power.stance.tariff", "") end
  if s.pact then flags[#flags + 1] = T("power.stance.pact", "") end
  if s.alliance then flags[#flags + 1] = T("power.stance.alliance", "") end
  for _, a in ipairs(s.actions or {}) do
    flags[#flags + 1] = T("power.stance.action." .. a.type, a.expires)
  end
  local inputs = {}
  for _, e in ipairs(s.inputs or {}) do
    inputs[#inputs + 1] = T("power.grievance." .. e.k, "") .. " " .. string.format("%+d", _pct(e.v)) .. " %"
  end
  local detail = T("power.stance.rule", tostring(s.rule or "-"), T("power.action." .. tostring(s.type or "HOLD"), ""))
  if #inputs > 0 then detail = detail .. "\n" .. T("power.stance.inputs", table.concat(inputs, ", ")) end
  return { tag = T("power.tag.faction", ""), section = "faction",
    text = T("power.stance.row", _faction(names, s.faction), _pct(s.grievance)),
    reason = #flags > 0 and table.concat(flags, ", ") or T("power.stance.calm", ""), detail = detail }
end

_G["sb2_power_view"] = sb2_power_view
return sb2_power_view
