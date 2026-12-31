-- mod/scripts/sb2_customs_view.lua
-- Texty colnice (docs/smuggling.md 11): riadky rizika a uplatku, kontraband, manifest, okno kontroly a informacny
-- panel. Ciste funkcie nad datami hosta a T = sb2_i18n.t; ziadne engine API.
-- Used by: sb2_customs_client, sb2_customs_info, testy
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local sb2_customs_view = {}

local function _pct(v) return math.floor(v * 100 + 0.5) end
local function _signed(v)
  local p = _pct(v)
  return p >= 0 and ("+" .. p) or tostring(p)
end

local function _faction(T, id)
  if id == nil then return "?" end
  local key = "faction." .. id
  local text = T(key)
  if text == key then return id end
  return text
end
sb2_customs_view.factionName = _faction

local NOTORIETY_IDS = { "clean", "suspect", "known", "wanted" }

-- Public API (stable): nazov urovne notoriety podla indexu 1..4 alebo id
function sb2_customs_view.notorietyName(T, level)
  local id = type(level) == "number" and (NOTORIETY_IDS[level] or "clean") or level
  return T("smug.noto." .. id)
end

-- Public API (stable): riadky rizika z sb2_customs_rules { id, v, a } -> zoznam textov
function sb2_customs_view.riskLines(T, lines)
  local out = {}
  for i = 1, #(lines or {}) do
    local l = lines[i]
    local text
    if l.id == "base" then
      text = l.a and T("smug.risk.base", _faction(T, l.a), _pct(l.v)) or T("smug.bribe.base", _pct(l.v))
    elseif l.id == "tier" then text = T("smug.risk.tier", T("rep.tier." .. l.a), _signed(l.v))
    elseif l.id == "war" then text = T("smug.risk.war", _faction(T, l.a), _signed(l.v))
    elseif l.id == "notoriety" then text = T("smug.risk.notoriety", sb2_customs_view.notorietyName(T, l.a), _signed(l.v))
    elseif l.id == "forced" then text = T("smug.risk.forced")
    else text = T("smug.risk." .. l.id, _signed(l.v)) end
    out[#out + 1] = text
  end
  return out
end

-- Public API (stable): "narkotika (powderednarcotics, ...)" pre riadok pravidla
function sb2_customs_view.ruleText(T, rule, item_name)
  local parts = {}
  for _, v in ipairs(rule.items or {}) do parts[#parts + 1] = item_name(v) end
  for _, v in ipairs(rule.currencies or {}) do parts[#parts + 1] = item_name(v) end
  for _, v in ipairs(rule.categories or {}) do parts[#parts + 1] = T("smug.cat." .. v) end
  for _, v in ipairs(rule.tags or {}) do parts[#parts + 1] = T("smug.tag." .. v) end
  local text = T(rule.reason, _faction(T, rule.enemy)) .. ": " .. table.concat(parts, ", ")
  if rule.exempt_tier ~= nil then text = text .. " " .. T("smug.permit", T("rep.tier." .. rule.exempt_tier)) end
  return text
end

-- Public API (stable): "Bigraxian Hellpowder x3 (narkotika)" pre riadky manifestu
function sb2_customs_view.goodsText(T, rows, item_name)
  local parts = {}
  for i = 1, #rows do
    local r = rows[i]
    parts[#parts + 1] = T("smug.goods", item_name(r.name), r.count, T(r.reason, _faction(T, r.enemy)))
  end
  return table.concat(parts, ", ")
end

-- Public API (stable)
-- Okno kontroly. ins = inspection z hosta, money = pixely hraca, result = text po rozhodnuti|nil, note = chyba|nil.
-- Vrati { title, body, pay, bribe, resist (caption|nil = skryte), done }.
function sb2_customs_view.window(T, ins, money, item_name, result, note)
  local view = { title = T("smug.window.title", _faction(T, ins.faction), ins.station), done = result ~= nil }
  local lines = { T("smug.window.found", sb2_customs_view.goodsText(T, ins.rows, item_name), ins.value),
    T("smug.window.why", _pct(ins.p), table.concat(sb2_customs_view.riskLines(T, ins.lines), ", ")) }
  if result ~= nil then
    lines[#lines + 1] = result
  else
    local rep = ins.rep or {}
    view.pay = T("smug.window.pay", ins.fine_px)
    lines[#lines + 1] = T("smug.window.payNote", rep.fine or 0)
    if ins.bribe_px ~= nil then
      view.bribe = T("smug.window.bribe", ins.bribe_px, _pct(ins.bribe_p))
      lines[#lines + 1] = T("smug.window.bribeNote", table.concat(sb2_customs_view.riskLines(T, ins.bribe_lines), ", "),
        rep.bribe_fail or 0)
      if money < ins.bribe_px then lines[#lines + 1] = T("smug.window.noMoney", money) end
    end
    view.resist = T("smug.window.resist")
    lines[#lines + 1] = T("smug.window.resistNote", rep.resist or 0)
    lines[#lines + 1] = T("smug.window.fleeNote", rep.flee or 0)
  end
  if note ~= nil then lines[#lines + 1] = note end
  view.body = table.concat(lines, "\n")
  return view
end

-- Public API (stable)
-- Informacny panel. reply = customsRisk, station_id = stanica terminalu, carried = riadky inventara
-- { k, name, count, unit, tags, cat }, match = sb2_contraband.match, fine = fn(rows) -> px.
function sb2_customs_view.info(T, reply, station_id, carried, item_name, match, fine)
  local out = {}
  local here = nil
  for i = 1, #reply.stations do
    if reply.stations[i].station_id == station_id then here = reply.stations[i] end
  end
  if here == nil then
    out[#out + 1] = T("smug.info.noCustoms")
  else
    out[#out + 1] = T("smug.info.header", here.station, _faction(T, here.faction), _pct(here.p))
    for _, l in ipairs(sb2_customs_view.riskLines(T, here.lines)) do out[#out + 1] = "  " .. l end
    out[#out + 1] = T("smug.info.contraband")
    for i = 1, #here.rules do out[#out + 1] = "  " .. sb2_customs_view.ruleText(T, here.rules[i], item_name) end
    local rows = {}
    for i = 1, #carried do
      local rule = match(here.rules, carried[i])
      if rule ~= nil then
        local r = carried[i]
        rows[#rows + 1] = { name = r.name, count = r.count, unit = r.unit, reason = rule.reason, enemy = rule.enemy,
          regime = rule.regime }
      end
    end
    if #rows == 0 then
      out[#out + 1] = T("smug.info.clean")
    else
      local value = 0
      for i = 1, #rows do value = value + rows[i].count * rows[i].unit end
      out[#out + 1] = T("smug.info.carried", sb2_customs_view.goodsText(T, rows, item_name))
      out[#out + 1] = T("smug.info.odds", _pct(here.p), math.floor(value), fine(rows))
    end
    for i = 1, #(reply.others or {}) do
      out[#out + 1] = T("smug.info.other", reply.others[i].name, _pct(reply.others[i].p))
    end
  end
  out[#out + 1] = T("smug.info.notoriety", sb2_customs_view.notorietyName(T, reply.notoriety.level),
    math.floor(reply.notoriety.value))
  out[#out + 1] = T("smug.info.factions")
  local ids = {}
  for f in pairs(reply.factions) do ids[#ids + 1] = f end
  table.sort(ids)
  for _, f in ipairs(ids) do
    local rules = reply.factions[f]
    local parts = {}
    for i = 1, #rules do parts[#parts + 1] = T(rules[i].reason, _faction(T, rules[i].enemy)) end
    out[#out + 1] = "  " .. _faction(T, f) .. ": " .. table.concat(parts, ", ")
  end
  return out
end

_G["sb2_customs_view"] = sb2_customs_view
return sb2_customs_view
