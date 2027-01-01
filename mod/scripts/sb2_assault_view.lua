-- mod/scripts/sb2_assault_view.lua
-- Texty panela utoku (docs/station-assault.md 7.1-7.4): karta utoku z assaultPreview, HUD boja z directora
-- a okupacie z assaultStatus. Vsetko cez T(kluc, ...) (sb2_i18n), ziadne engine API.
-- Used by: interface/scripted/sb2_assault (panel), testy
-- Performance: O(riadky karty)
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local sb2_assault_view = {}

local function pct(v) return math.floor((v or 0) * 100 + 0.5) end
local function num1(v) return string.format("%.1f", v or 0) end
local function signed(v, f) local s = f(v) if (v or 0) >= 0 then return "+" .. s end return s end

-- Public API (stable): riadky podmienok P1-P11. Splnene P1-P10 v jednom riadku, kazda nesplnena samostatne s
-- dovodom, P11 vzdy (vyhlasenie vojny je upozornenie, nie chyba).
function sb2_assault_view.preconditions(T, pre)
  local out, ok_ids = {}, {}
  local p11 = nil
  for _, r in ipairs(pre or {}) do
    local id, ok, reason, param = r[1], r[2], r[3], r[4]
    if id == "P11" then
      p11 = r
    elseif ok then
      ok_ids[#ok_ids + 1] = id
    else
      local line = T("assault.mark.fail") .. " " .. id .. " " .. T("assault.pre." .. id)
      if reason ~= nil then line = line .. ": " .. T("assault.reason." .. reason, param ~= nil and tostring(param) or "") end
      out[#out + 1] = line
    end
  end
  if #ok_ids > 0 then table.insert(out, 1, T("assault.mark.ok") .. " " .. table.concat(ok_ids, " ")) end
  if p11 ~= nil then
    if p11[2] then
      out[#out + 1] = T("assault.mark.ok") .. " P11 " .. T("assault.pre.P11")
    else
      out[#out + 1] = T("assault.mark.warn") .. " P11 " .. T("assault.pre.P11") .. ": " .. T("assault.reason.war_declaration")
    end
  end
  return out
end

-- Public API (stable): rozpis obrany (scitance a nasobky, 5.1)
function sb2_assault_view.defence(T, defence)
  local parts = {}
  for _, r in ipairs(defence.rows or {}) do
    local key, v = r[1], r[2]
    if key == "tier" or key == "influence" or key == "aggression" or key == "gang" then
      parts[#parts + 1] = T("assault.def." .. key, signed(v, num1))
    else
      parts[#parts + 1] = T("assault.def." .. key, "x" .. string.format("%.2f", v))
    end
  end
  return T("assault.card.defence", num1(defence.d)) .. " = " .. table.concat(parts, ", ")
end

-- Public API (stable): cela karta utoku (7.1)
function sb2_assault_view.card(T, r, fmt_px)
  fmt_px = fmt_px or tostring
  if r == nil then return { T("assault.card.loading") } end
  if r.ok ~= true then return { T("assault.error." .. tostring(r.reason or "unavailable")) } end
  local s = r.station
  local lines = {}
  lines[#lines + 1] = T("assault.card.title", s.name, tostring(s.owner or "-"), tostring(s.tier),
    tostring(pct(s.influence)), s.capital and T("assault.card.capital") or "")
  if r.test then lines[#lines + 1] = T("assault.card.test") end
  for _, l in ipairs(sb2_assault_view.preconditions(T, r.pre)) do lines[#lines + 1] = l end
  lines[#lines + 1] = ""
  lines[#lines + 1] = sb2_assault_view.defence(T, r.defence)
  local b = r.battle
  lines[#lines + 1] = T("assault.card.battle", tostring(b.waves), tostring(b.budget), tostring(b.budget2),
    tostring(b.garrison), tostring(b.hold_s), tostring(math.floor(b.limit_s / 60)))
  if b.commander then lines[#lines + 1] = T("assault.card.commander") end
  local f = r.field or {}
  if f.mode == "station" then
    lines[#lines + 1] = T("assault.card.field.station", T("assault.point." .. tostring(f.point_kind or "agent")))
  elseif f.mode == "refused" then
    lines[#lines + 1] = T("assault.card.field.refused", T("assault.field." .. tostring(f.reason)))
  else
    lines[#lines + 1] = T(f.pending and "assault.card.field.pending" or "assault.card.field.unknown")
  end
  lines[#lines + 1] = T("assault.card.cost", fmt_px(r.cost.drop), tostring(r.cost.n), fmt_px(r.cost.mercs), fmt_px(r.cost.total))
  local c = r.consequences
  lines[#lines + 1] = T("assault.card.won", tostring(c.won.rep), tostring(math.floor(c.won.u0 + 0.5)),
    tostring(pct(c.won.seized)), tostring(c.won.days[1] or -1), tostring(c.won.days[#c.won.days] or -1))
  lines[#lines + 1] = T("assault.card.lost", tostring(c.lost.rep), tostring(c.lost.aggression), tostring(c.lost.cooldown))
  lines[#lines + 1] = T("assault.card.retreat", tostring(c.retreat.rep), tostring(c.retreat.cooldown))
  if r.war_declaration and r.war then
    lines[#lines + 1] = T("assault.card.war", tostring(pct(r.war.grievance)), tostring(r.war.rep), tostring(pct(r.war.neighbours)))
  end
  if r.reactions and #r.reactions > 0 then
    local names = {}
    for _, x in ipairs(r.reactions) do names[#names + 1] = tostring(x[1]) .. " (" .. T("assault.react." .. x[2]) .. ")" end
    lines[#lines + 1] = T("assault.card.reactions", table.concat(names, ", "))
  end
  lines[#lines + 1] = T("assault.card.peaceful", tostring(r.peaceful))
  if r.active then lines[#lines + 1] = sb2_assault_view.activeLine(T, r.active) end
  return lines
end

-- Public API (stable): jeden riadok s aktivnym utokom (assaultStatus / karta)
function sb2_assault_view.activeLine(T, a)
  return T("assault.active", tostring(a.station), T("assault.phase." .. tostring(a.state)), tostring(a.wave),
    tostring(a.waves), tostring(pct(a.hold)), tostring(pct(a.abstract_p)))
end

-- Public API (stable): HUD boja (7.2)
function sb2_assault_view.hud(T, h)
  if h == nil then return { T("assault.hud.none") } end
  local lines = { T("assault.hud.title", tostring(h.station), T("assault.phase." .. tostring(h.phase))) }
  if h.phase == "countdown" then
    lines[#lines + 1] = T("assault.hud.countdown", tostring(h.countdown or 0), T("assault.backup." .. tostring(h.backup or "pending")))
    lines[#lines + 1] = T(h.joined and "assault.hud.joined" or "assault.hud.notJoined")
  elseif h.phase == "running" or h.phase == "briefing" then
    lines[#lines + 1] = T("assault.hud.wave", tostring(h.wave), tostring(h.waves), tostring(h.defenders), tostring(h.allies))
    lines[#lines + 1] = T("assault.hud.hold", tostring(pct(h.hold)), T("assault.hold." .. tostring(h.hold_state)),
      tostring(h.hold_s), T("assault.point." .. tostring(h.point_kind or "agent")))
    lines[#lines + 1] = T("assault.hud.left", tostring(math.floor((h.left or 0) / 60)), string.format("%02d", (h.left or 0) % 60),
      tostring(pct(h.abstract_p)))
    if not h.joined then lines[#lines + 1] = T(h.join_open and "assault.hud.notJoined" or "assault.hud.joinClosed") end
  elseif h.phase == "expel" then
    lines[#lines + 1] = T("assault.hud.expel", T("assault.outcome." .. tostring(h.outcome)), tostring(math.ceil(h.expel or 0)))
  elseif h.phase == "done" then
    lines[#lines + 1] = T("assault.hud.done", T("assault.outcome." .. tostring(h.outcome)))
  end
  return lines
end

-- Public API (stable): okupacie (7.4)
function sb2_assault_view.occupations(T, st, fmt_px)
  fmt_px = fmt_px or tostring
  local lines = {}
  if st == nil or st.ok ~= true then return lines end
  if st.active then lines[#lines + 1] = sb2_assault_view.activeLine(T, st.active) end
  for _, o in ipairs(st.occupations or {}) do
    lines[#lines + 1] = T("assault.occ.line", tostring(o.station), tostring(o.from), num1(o.u), signed(o.delta, num1),
      tostring(o.garrison), fmt_px(o.px_per_day), tostring(o.days or "-"))
    local parts = {}
    for _, r in ipairs(o.rows or {}) do parts[#parts + 1] = T("assault.unrest." .. r[1], signed(r[2], num1)) end
    if #parts > 0 then lines[#lines + 1] = "  " .. table.concat(parts, ", ") end
    if (o.p_revolt or 0) > 0 then
      lines[#lines + 1] = "  " .. T("assault.occ.revolt", tostring(pct(o.p_revolt)), tostring(pct(o.p_hold)))
    end
  end
  if #lines == 0 then lines[#lines + 1] = T("assault.occ.none") end
  return lines
end

_G["sb2_assault_view"] = sb2_assault_view
return sb2_assault_view
