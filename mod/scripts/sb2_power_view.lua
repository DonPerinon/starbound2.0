-- mod/scripts/sb2_power_view.lua
-- Prezentacia pohladu Uzemie (docs/player-power.md 12.2): z odpovede sb2.universe.powerStatus postavi
-- riadky listu (sekcie s hlavickami, stanice s pruhom vplyvu, reakcie frakcii s pruhom nevole, ponuky)
-- a detail vybraneho riadku. Cisty modul, texty cez translate, farby z opts. Used by: sb2_power_panel, testy
-- Performance: cold path (otvorenie / obnovenie pohladu), O(riadky <= ui.max_rows)
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_market_view = sb2_load("sb2_market_view")

local sb2_power_view = {}

-- Rebrik reakcii frakcie podla nevole (docs/player-power.md 8.3): kluc pravidla v configu -> akcia
local LADDER = {
  { key = "tariff_grievance", action = "TARIFF_CO" },
  { key = "hire_grievance", action = "HIRE_GANG" },
  { key = "blockade_grievance", action = "BLOCKADE_CO" },
  { key = "war_grievance", action = "WAR_CO" },
}

local DEFAULT_COLORS = { company = "f2f2f2", neutral = "b9b5b2", head = "ffd65c", here = "ffd65c",
  owned = "8fd46a", good = "9be3d6", bad = "ff6056", warn = "ffb42f", muted = "b9b5b2" }

local function _pct(v) return math.floor((v or 0) * 100 + 0.5) end

-- Public API (stable): "+2.9" (percentualne body s desatinou a znamienkom), nil -> "?"
function sb2_power_view.signed(v)
  if v == nil then return "?" end
  return string.format("%+.1f", v * 100)
end

local function _dec(v) return string.format("%.1f", v * 100) end

local function _faction(names, id) return (names and names(id)) or tostring(id) end

local function _num(v) return type(v) == "number" and v == v end

-- Internal: farba ako kod textu "^#rrggbb;"
local function _code(hex) return "^#" .. hex .. ";" end

local function _paint(hex, text) return _code(hex) .. text .. "^reset;" end

-- Public API (stable): {r,g,b} alebo "rrggbb" -> "rrggbb" (nil pri zlom vstupe)
function sb2_power_view.hex(color)
  if type(color) == "string" and color:match("^%x%x%x%x%x%x$") then return color:lower() end
  if type(color) ~= "table" then return nil end
  local out = {}
  for i = 1, 3 do
    local c = color[i]
    if not _num(c) then return nil end
    out[i] = string.format("%02x", math.max(0, math.min(255, math.floor(c + 0.5))))
  end
  return table.concat(out)
end

-- Internal: minimalny jas (0-255, Rec. 601) farby firmy, aby bola citatelna na tmavom pozadi terminalu
local MIN_LUMA = 110

-- Internal: prilis tmavu "rrggbb" primiesa k bielej tak, aby mala jas aspon MIN_LUMA
local function _readable(hex)
  local r, g, b = tonumber(hex:sub(1, 2), 16), tonumber(hex:sub(3, 4), 16), tonumber(hex:sub(5, 6), 16)
  local luma = 0.299 * r + 0.587 * g + 0.114 * b
  if luma >= MIN_LUMA then return hex end
  local t = (MIN_LUMA - luma) / (255 - luma)
  local function mix(v) return math.min(255, math.ceil(v + (255 - v) * t)) end
  return string.format("%02x%02x%02x", mix(r), mix(g), mix(b))
end

-- Internal: kontext kreslenia (farby, mena, config mocnosti); opts su volitelne
local function _ctx(reply, T, names, opts)
  opts = opts or {}
  local colors = {}
  for k, v in pairs(DEFAULT_COLORS) do colors[k] = v end
  for k, v in pairs(opts.colors or {}) do
    local h = sb2_power_view.hex(v)
    if h ~= nil then colors[k] = h end
  end
  -- farba firmy z odpovede (nazov) cez opts.company_colors; bez nej alebo pri neznamej ostava colors.company
  local own = type(reply.color) == "string" and type(opts.company_colors) == "table"
    and sb2_power_view.hex(opts.company_colors[reply.color]) or nil
  if own ~= nil then colors.company = _readable(own) end
  local cfg = type(opts.config) == "table" and opts.config or nil
  return { T = T, names = names, colors = colors, cfg = cfg, day = reply.day,
    company = tostring(reply.company or "?"), threshold = reply.threshold or 0.5,
    station_name = opts.station_name, faction_color = opts.faction_color }
end

local function _factionHex(ctx, id)
  local h = ctx.faction_color and sb2_power_view.hex(ctx.faction_color(id)) or nil
  return h or ctx.colors.neutral
end

-- Public API (stable)
-- Citatelna nahrada surovej id stanice: "CelestialWorld_x_y_z_p[_s]" -> "Planeta 1 (4345-5223)",
-- ine id -> "Stanica <8 znakov>". Nikdy nevrati surovu id.
function sb2_power_view.shortStation(station_id, T)
  local id = tostring(station_id)
  local c = sb2_market_view.stationCoordinate(id)
  if c ~= nil then
    local num = tostring(c.planet) .. ((c.satellite or 0) > 0 and ("." .. tostring(c.satellite)) or "")
    local tag = string.format("%04d-%04d", math.abs(c.location[1]) % 10000, math.abs(c.location[2]) % 10000)
    return T("power.station.planet", num, tag)
  end
  local tail = id:match("[:_]([^:_]+)$") or id
  return T("power.station.other", tail:sub(1, 8))
end

-- Internal: true, ak je meno zo servera iba (skratena) surova id
local function _isRaw(name, sid)
  if type(name) ~= "string" or name == "" then return true end
  if name == sid or name:match("^CelestialWorld_") then return true end
  return #name >= 24 and sid:sub(1, #name) == name
end

-- Public API (stable)
-- Zobrazovane meno stanice: meno zo servera (display_name) > resolver pane (celestial.planetName, cache) >
-- shortStation. opts_station_name = fn(id) -> meno | id | nil.
function sb2_power_view.stationLabel(row, T, opts_station_name)
  local sid = tostring(row.station_id)
  if not _isRaw(row.name, sid) then return row.name end
  if opts_station_name ~= nil then
    local ok, n = pcall(opts_station_name, sid)
    if ok and type(n) == "string" and n ~= "" and n ~= sid and not n:match("^CelestialWorld_") then return n end
  end
  return sb2_power_view.shortStation(sid, T)
end

-- Internal: rebrik { {g, action} } z configu mocnosti (rules.*_grievance), zoradeny; nil bez configu
local function _ladder(cfg)
  local rules = cfg and cfg.rules
  if type(rules) ~= "table" then return nil end
  local out = {}
  for _, step in ipairs(LADDER) do
    if _num(rules[step.key]) then out[#out + 1] = { g = rules[step.key], action = step.action } end
  end
  table.sort(out, function(a, b) return a.g < b.g end)
  return #out > 0 and out or nil
end

-- Internal: "30 % clo · 50 % najatý gang · ..." (prose = oddelovac ", " pre zalamovany detail)
local function _ladderText(ladder, T, prose)
  local parts = {}
  for _, s in ipairs(ladder) do
    parts[#parts + 1] = T("power.ladder.step", _pct(s.g), T("power.action." .. s.action, ""))
  end
  return table.concat(parts, prose and ", " or T("power.sep", ""))
end

-- Internal: dovody posledneho dna "obchod clenov +0.9 %, zmluva +2.3 %"
local function _sources(row, T)
  local parts = {}
  for _, s in ipairs(row.src or {}) do
    parts[#parts + 1] = T("power.src." .. s[1]) .. " " .. sb2_power_view.signed(s[2]) .. " %"
  end
  if #parts == 0 then return T("power.detail.nosrc", "") end
  return T("power.detail.src", table.concat(parts, ", "))
end

local function _tierText(row, T)
  return T("power.row.tierText", tostring(row.tier or "?") .. (row.tier_known == false and "?" or ""))
end

-- Internal: "BBB 60 % · Lidé 40 %" (farebne podla vlastnika)
local function _shares(ctx, r)
  local T = ctx.T
  local co = _paint(ctx.colors.company, T("power.row.rival", ctx.company, _pct(r.co)))
  local rival = r.rival and _paint(_factionHex(ctx, r.rival), T("power.row.rival", _faction(ctx.names, r.rival),
    _pct(r.rival_share))) or T("power.row.norival", "")
  return co .. T("power.sep", "") .. rival
end

-- Internal: stav stanice vpravo v riadku (vlastnime / prevzatie / prah / blokada)
local function _stationState(ctx, r)
  local T, c = ctx.T, ctx.colors
  local f = r.forecast or { kind = "unknown" }
  local parts = {}
  if r.blockaded_by ~= nil then
    parts[#parts + 1] = _paint(c.bad, T("power.state.blockade", _faction(ctx.names, r.blockaded_by)))
  end
  if r.owned_since ~= nil then
    if f.kind == "loss_in" and f.days then
      parts[#parts + 1] = _paint(c.warn, T("power.state.loss", f.days))
    elseif _num(ctx.day) and ctx.day >= r.owned_since then
      parts[#parts + 1] = _paint(c.owned, T("power.state.owned", ctx.day - r.owned_since))
    else
      parts[#parts + 1] = _paint(c.owned, T("power.row.owned", r.owned_since))
    end
  elseif f.kind == "takeover_in" and f.days then
    parts[#parts + 1] = _paint(c.good, T("power.state.takeover", f.days))
  elseif f.kind == "takeover_never" then
    parts[#parts + 1] = _paint(c.muted, T("power.state.never", ""))
  else
    parts[#parts + 1] = _paint(c.muted, T("power.row.target", _pct(ctx.threshold)))
  end
  return table.concat(parts, T("power.sep", ""))
end

-- Internal: druhy riadok stanice (podiely, naskok, tempo, clo)
local function _stationInfo(ctx, r)
  local T = ctx.T
  local parts = { _shares(ctx, r) }
  if r.rival ~= nil then
    parts[#parts + 1] = T("power.info.lead", string.format("%+d", _pct(r.co) - _pct(r.rival_share)))
  end
  if r.rate ~= nil then parts[#parts + 1] = T("power.row.rate", sb2_power_view.signed(r.rate)) end
  if r.owned_since and (r.tariff or 0) > 0 then parts[#parts + 1] = T("power.row.tariff", _pct(r.tariff)) end
  return table.concat(parts, T("power.sep", ""))
end

-- Public API (stable)
-- Detail stanice: najviac 5 riadkov (hlavicka, dovody, tempo + predpoved, drzba/blokada, investicia).
-- ctx_or_T: kontext z build (alebo translate pre spatnu kompatibilitu).
function sb2_power_view.detail(row, ctx_or_T)
  local ctx = type(ctx_or_T) == "table" and ctx_or_T or _ctx({}, ctx_or_T, nil, nil)
  local T = ctx.T
  local f = row.forecast or { kind = "unknown" }
  local forecast = f.days and T("power.forecast." .. f.kind, f.days) or T("power.forecast." .. f.kind, "")
  local name = row.label or sb2_power_view.stationLabel(row, T, ctx.station_name)
  local rival = row.rival and T("power.row.rival", _faction(ctx.names, row.rival), _pct(row.rival_share))
    or T("power.row.norival", "")
  local src = _sources(row, T)
  if row.pending and row.pending > 0 then src = src .. " " .. T("power.detail.pending", _dec(row.pending)) end
  local lines = { T("power.detail.head", name, _tierText(row, T), ctx.company, _pct(row.co), rival), src,
    T("power.detail.rates", sb2_power_view.signed(row.rate), sb2_power_view.signed(row.rival_rate)) .. " " .. forecast }
  if row.blockaded_by ~= nil or (row.owned_since ~= nil and row.siege_days ~= nil) then
    lines[#lines + 1] = T("power.detail.siege", _faction(ctx.names, row.blockaded_by or "?"), tostring(row.siege_days or 0))
  elseif row.owned_since ~= nil then
    lines[#lines + 1] = T("power.detail.owned", _pct(row.tariff or 0))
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

-- Internal: hlavicka sekcie (dvojriadkova: nazov + vysvetlivka), detail = dlhsie vysvetlenie
local function _head(ctx, section, count, hint, detail)
  local T = ctx.T
  return { kind = "head", section = "head", tag = "", head = _paint(ctx.colors.head, T("power.section." .. section, count)),
    text = T("power.section." .. section, count), hint = hint, detail = detail }
end

local function _takeoverNums(ctx)
  local tk = ctx.cfg and ctx.cfg.takeover
  if type(tk) ~= "table" or not (_num(tk.margin) and _num(tk.days) and _num(tk.loss_threshold) and _num(tk.loss_days)) then
    return nil
  end
  return tk
end

local function _stationHeads(ctx)
  local T, tk = ctx.T, _takeoverNums(ctx)
  local th = _pct(ctx.threshold)
  local rules = tk and T("power.section.rules", th, _pct(tk.margin), tk.days, _pct(tk.loss_threshold), tk.loss_days)
    or T("power.section.rulesShort", th)
  local contested = tk and T("power.section.contested.hint", th, _pct(tk.margin), tk.days)
    or T("power.section.contested.hintShort", th)
  local owned = tk and T("power.section.owned.hint", _pct(tk.loss_threshold), tk.loss_days)
    or T("power.section.owned.hintShort", "")
  return owned, contested, rules
end

-- Public API (stable)
-- Riadok postoja frakcie voci firme: meno + nevola, stav (vojna, clo, blokada...), pruh nevole s prahmi
-- reakcii, dalsi krok a detail (posledne rozhodnutie, co nevolu zvysilo, rebrik reakcii).
-- opts/ctx: kontext z build; bez neho (stare volanie) iba texty bez farieb a rebrika.
function sb2_power_view.stanceRow(s, T, names, ctx)
  ctx = ctx or _ctx({}, T, names, nil)
  local c = ctx.colors
  local flags = {}
  if s.war_since ~= nil then flags[#flags + 1] = _paint(c.bad, T("power.stance.war", s.war_since)) end
  for _, a in ipairs(s.actions or {}) do
    flags[#flags + 1] = _paint(a.type == "withdraw" and c.good or c.warn, T("power.stance.action." .. a.type, a.expires))
  end
  if s.tariff then flags[#flags + 1] = _paint(c.warn, T("power.stance.tariff", "")) end
  if s.pact then flags[#flags + 1] = _paint(c.good, T("power.stance.pact", "")) end
  if s.alliance then flags[#flags + 1] = _paint(c.good, T("power.stance.alliance", "")) end
  local active = { TARIFF_CO = s.tariff == true, WAR_CO = s.war_since ~= nil }
  for _, a in ipairs(s.actions or {}) do
    if a.type == "blockade" then active.BLOCKADE_CO = true elseif a.type == "raid" then active.HIRE_GANG = true end
  end
  local g = s.grievance or 0
  local ladder = _ladder(ctx.cfg)
  local info
  local ticks = {}
  if ladder ~= nil then
    local reached, nxt = nil, nil
    for _, step in ipairs(ladder) do
      ticks[#ticks + 1] = step.g
      if step.g <= g + 1e-9 then reached = step elseif nxt == nil then nxt = step end
    end
    local parts = {}
    if reached == nil then
      parts[#parts + 1] = T("power.stance.below", _pct(ladder[1].g))
    elseif not active[reached.action] then
      parts[#parts + 1] = T("power.stance.can", T("power.action." .. reached.action, ""), _pct(reached.g))
    end
    if nxt ~= nil then
      parts[#parts + 1] = T("power.stance.next", T("power.action." .. nxt.action, ""), _pct(nxt.g), _pct(nxt.g) - _pct(g))
    else
      parts[#parts + 1] = T("power.stance.top", "")
    end
    info = table.concat(parts, T("power.sep", ""))
  else
    info = T("power.stance.rule", tostring(s.rule or "-"), T("power.action." .. tostring(s.type or "HOLD"), ""))
  end
  local inputs = {}
  for _, e in ipairs(s.inputs or {}) do
    inputs[#inputs + 1] = T("power.grievance." .. e.k, "") .. " " .. string.format("%+d", _pct(e.v)) .. " %"
  end
  local name = _faction(names, s.faction)
  local decay = ctx.cfg and type(ctx.cfg.grievance) == "table" and ctx.cfg.grievance.decay or nil
  local detail = { _num(decay) and T("power.stance.detail.head", name, _pct(g), _pct(decay))
    or T("power.stance.detail.headShort", name, _pct(g)),
    T("power.stance.rule", tostring(s.rule or "-"), T("power.action." .. tostring(s.type or "HOLD"), "")) }
  if #inputs > 0 then detail[#detail + 1] = T("power.stance.inputs", table.concat(inputs, ", ")) end
  if ladder ~= nil then detail[#detail + 1] = T("power.stance.ladder", _ladderText(ladder, T, true)) end
  local hex = _factionHex(ctx, s.faction)
  local state = #flags > 0 and table.concat(flags, T("power.sep", "")) or _paint(c.muted, T("power.stance.calm", ""))
  return { kind = "stance", tag = T("power.tag.faction", ""), section = "faction",
    title = _paint(hex, name) .. T("power.sep", "") .. T("power.stance.level", _pct(g)),
    state = state, info = info,
    bar = { left = { share = g, color = hex }, ticks = ticks },
    text = T("power.stance.row", name, _pct(g)), reason = state, detail = table.concat(detail, "\n") }
end

-- Public API (stable)
-- reply = odpoved powerStatus (ok, rows). names = fn(faction_id) -> meno.
-- opts (volitelne) = { station_name = fn(id) -> meno|id, faction_color = fn(id) -> {r,g,b}|nil,
--   config = sb2_power.config (prahy pre vysvetlivky), colors = { company, head, ... } (hex / {r,g,b}),
--   company_colors = { <nazov farby firmy> = hex } pre volitelne reply.color (inak colors.company) }.
-- Vrati { note | nil, header, summary, status, hint, rows = { { kind, section, head/hint | title, state, info, bar,
--   text, reason, detail, station } } }. kind: head | station | stance | offer | more.
function sb2_power_view.build(reply, T, names, opts)
  if reply.dormant ~= nil then return { note = T("power.dormant." .. reply.dormant, ""), rows = {} } end
  local ctx = _ctx(reply, T, names, opts)
  local c = ctx.colors
  local out = { rows = {}, ctx = ctx }
  out.header = T("power.header", ctx.company, T("power.tier." .. reply.tier), reply.p,
    string.format("%+d", reply.income or 0))
  local next_part = reply.next_p and T("power.summary.next", reply.next_p) or ""
  out.summary = T("power.summary", _paint(c.company, ctx.company), T("power.tier." .. reply.tier), reply.p, next_part,
    string.format("%+d", reply.income or 0))
  if (reply.tariff_income or 0) > 0 then
    out.header = out.header .. " " .. T("power.header.tariff", tostring(reply.tariff_income))
    out.summary = out.summary .. T("power.sep", "") .. T("power.summary.tariff", tostring(reply.tariff_income))
  end
  out.status = T("power.status", reply.day or 0, #reply.rows + (reply.hidden or 0))
  out.hint = T("power.hint")

  local owned_rows, other_rows = {}, {}
  for i = 1, #reply.rows do
    local r = reply.rows[i]
    r.label = sb2_power_view.stationLabel(r, T, ctx.station_name)
    local title = r.label .. T("power.sep", "") .. _tierText(r, T)
    if r.here then title = title .. T("power.sep", "") .. _paint(c.here, T("power.tag.here", "")) end
    local tag = r.owned_since and "owned" or (r.here and "here" or "station")
    local bar = { left = { share = r.co, color = c.company }, ticks = { ctx.threshold } }
    if r.rival ~= nil then bar.right = { share = r.rival_share, color = _factionHex(ctx, r.rival) } end
    local line = { kind = "station", tag = T("power.tag." .. tag, ""), section = tag,
      title = title, state = _stationState(ctx, r), info = _stationInfo(ctx, r), bar = bar,
      text = title, reason = _stationInfo(ctx, r), detail = sb2_power_view.detail(r, ctx), station = r }
    if r.owned_since ~= nil then owned_rows[#owned_rows + 1] = line else other_rows[#other_rows + 1] = line end
  end
  local owned_hint, contested_hint, rules = _stationHeads(ctx)
  if #owned_rows > 0 then
    out.rows[#out.rows + 1] = _head(ctx, "owned", #owned_rows, owned_hint, rules)
    for _, l in ipairs(owned_rows) do out.rows[#out.rows + 1] = l end
  end
  if #other_rows > 0 or (reply.hidden or 0) > 0 then
    out.rows[#out.rows + 1] = _head(ctx, "contested", #other_rows + (reply.hidden or 0), contested_hint, rules)
    for _, l in ipairs(other_rows) do out.rows[#out.rows + 1] = l end
    if (reply.hidden or 0) > 0 then
      out.rows[#out.rows + 1] = { kind = "more", tag = "", section = "station", text = T("power.more", reply.hidden) }
    end
  end
  -- P1: postoj frakcii (nevola, reakcie) a otvorene ponuky
  local stance = reply.stance or {}
  if #stance > 0 then
    local ladder = _ladder(ctx.cfg)
    local decay = ctx.cfg and type(ctx.cfg.grievance) == "table" and ctx.cfg.grievance.decay or nil
    local take = ctx.cfg and type(ctx.cfg.grievance) == "table" and ctx.cfg.grievance.takeover or nil
    local hint = ladder and T("power.section.factions.hint", _ladderText(ladder, T))
      or T("power.section.factions.hintShort", "")
    local detail = (ladder and _num(decay) and _num(take))
      and T("power.section.factions.detail", _pct(take), _pct(decay), _ladderText(ladder, T, true))
      or T("power.section.factions.hintShort", "")
    out.rows[#out.rows + 1] = _head(ctx, "factions", #stance, hint, detail)
    for _, s in ipairs(stance) do
      out.rows[#out.rows + 1] = sb2_power_view.stanceRow(s, T, names, ctx)
    end
  end
  local offers = reply.offers or {}
  if #offers > 0 then
    out.rows[#out.rows + 1] = _head(ctx, "offers", #offers, T("power.section.offers.hint", ""), nil)
    for _, o in ipairs(offers) do
      local hex = _factionHex(ctx, o.faction)
      out.rows[#out.rows + 1] = { kind = "offer", tag = T("power.tag.offer", ""), section = "offer",
        title = _paint(hex, T("power.offer." .. o.kind, _faction(names, o.faction))),
        state = _paint(c.muted, T("power.offer.until", o.expires_day, o.id)),
        info = T("power.offer.how", o.id, o.id),
        text = T("power.offer." .. o.kind, _faction(names, o.faction)),
        reason = T("power.offer.until", o.expires_day, o.id),
        detail = T("power.offer.how", o.id, o.id) }
    end
  end
  if #reply.rows == 0 then
    out.note = T("power.empty", "")
    if #out.rows > 0 then
      table.insert(out.rows, 1, { kind = "more", tag = "", section = "station", text = T("power.empty", "") })
      out.note = nil
    end
  end
  return out
end

_G["sb2_power_view"] = sb2_power_view
return sb2_power_view
