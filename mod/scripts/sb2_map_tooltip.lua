-- mod/scripts/sb2_map_tooltip.lua
-- SB2 riadky tooltipu systemu na mape galaxie (docs/galaxy-map.md 1.2): kto system drzi a s akym
-- podielom, blokady (zostavajuce dni a vplyv na ceny), vojny, nedostatok na znamych staniciach a vek
-- dat. Cisty modul: vstup je vystup sb2_map_layers.build, vystup riadky a config tooltipu.
-- Used by: mod/interface/cockpit/sb2_map_overlay.lua, testy
-- Performance: cold path (hover nad hviezdou so SB2 datami)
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
local sb2_map_marks = sb2_load("sb2_map_marks")

local sb2_map_tooltip = {}

local floor, max = math.floor, math.max

local PANEL_TOP = "/interface/sb2/map/tooltiptop.png"
local PANEL_ROWS = "/interface/sb2/map/tooltiprows.png"
local PANEL_ROWS_HEIGHT = 160   -- vyska obrazka PANEL_ROWS (prototypes/sprites/draw_map_tooltip.py)
local PANEL_WIDTH = 176
local LINE_HEIGHT = 9
local FONT_SIZE = 7

local COLOR_NEUTRAL = { 170, 170, 170 }
local COLOR_CONTESTED = { 240, 200, 90 }
local COLOR_CONFLICT = { 255, 96, 80 }
local COLOR_SHORTAGE = { 255, 170, 80 }
local COLOR_INFO = { 136, 136, 136 }

local function _fill(template, values)
  return (template:gsub("{(%w+)}", function(name) return tostring(values[name]) end))
end

-- Public API (stable)
-- Percentualna zmena cien z configu sb2_faction_economy: { blockade = 30, war = 5 }. Vypnuty alebo
-- chybajuci efekt v tabulke nie je. regional_event: magnitude je prirastok, global_event: nasobic.
function sb2_map_tooltip.priceEffects(economy_cfg)
  local out = {}
  local effects = type(economy_cfg) == "table" and economy_cfg.effects
  if type(effects) ~= "table" then return out end
  for id, e in pairs(effects) do
    if type(e) == "table" and e.enabled and type(e.magnitude) == "number" then
      if e.event_type == "regional_event" then
        out[id] = sb2_util.round(100 * e.magnitude)
      elseif e.event_type == "global_event" then
        out[id] = sb2_util.round(100 * (e.magnitude - 1))
      end
    end
  end
  return out
end

-- Public API (stable)
-- Trhove snapshoty z klucov zrkadla `s/<id>` ({ d = den, p = { kategoria = dostupnost } }).
function sb2_map_tooltip.marketFromEntries(entries, economy_day)
  sb2_util.require(type(entries) == "table", "map tooltip: mirror entries must be a table")
  local stations = {}
  for key, v in pairs(entries) do
    if string.sub(key, 1, 2) == "s/" and type(v) == "table" and type(v.p) == "table" and type(v.d) == "number" then
      stations[string.sub(key, 3)] = { day = v.d, levels = v.p }
    end
  end
  return { today = economy_day, stations = stations }
end

-- Internal: cerstvost a nedostatok cez stanice systemu. Vrati age (najcerstvejsi snapshot), stale,
-- zoradene { category, level } (najhorsie prve) z cerstvych snapshotov; nil = o trhu nic nevieme
local function _market(station_ids, market, cfg)
  if market == nil or type(market.today) ~= "number" then return nil end
  local worst, age, oldest_fresh = {}, nil, nil
  for _, sid in ipairs(station_ids) do
    local s = market.stations[sid]
    if s then
      local a = max(0, market.today - s.day)
      if age == nil or a < age then age = a end
      if a <= cfg.stale_days then
        oldest_fresh = max(oldest_fresh or a, a)
        for category, level in pairs(s.levels) do
          if type(level) == "number" and level < cfg.shortage_level
              and (worst[category] == nil or level < worst[category]) then
            worst[category] = level
          end
        end
      end
    end
  end
  if age == nil then return nil end
  local list = {}
  for _, category in ipairs(sb2_util.sortedKeys(worst)) do
    list[#list + 1] = { category = category, level = worst[category] }
  end
  table.sort(list, function(a, b)
    if a.level ~= b.level then return a.level < b.level end
    return a.category < b.category
  end)
  return { age = oldest_fresh or age, stale = oldest_fresh == nil, shortages = list }
end

-- Internal: farby urovni rizika (low, medium, high)
local RISK_COLORS = { { 190, 190, 190 }, { 214, 176, 40 }, COLOR_CONFLICT }

-- Internal: meno stanice pre riadok (opts.station_name); kym meno nie je zname, lokalizovany zastupny text
local function _station(id, opts)
  local name = opts.station_name and sb2_map_marks.cleanName(opts.station_name(id), opts.cfg.name_max_chars)
  return name or opts.translate("map.tooltip.unknown_station")
end

-- Internal: cargo konvoja
local function _cargo(category, tr)
  local key = "market.cat." .. tostring(category)
  local text = tr(key)
  if text == key then return tostring(category) end
  return text
end

-- Internal: riadky jedneho konvoja: kto/co/kedy a preco je riskantny (dovody zo zrkadla)
local function _convoyRows(add, info, opts)
  local tr = opts.translate
  local color = info.lost and COLOR_CONFLICT or RISK_COLORS[info.level]
  local values = { from = _station(info.from, opts), to = _station(info.to, opts),
    cargo = _cargo(info.category, tr), day = info.arrive_day }
  add(_fill(tr(info.lost and "map.tooltip.convoy_lost" or "map.tooltip.convoy"), values), color)
  if info.lost then return end
  if info.status == "delayed" and info.blocked_by then
    add(_fill(tr("map.tooltip.delayed"), { faction = tr(opts.fcfg.factions[info.blocked_by]
      and opts.fcfg.factions[info.blocked_by].name_key or "faction." .. tostring(info.blocked_by)) }), COLOR_CONFLICT)
  end
  local reasons = {}
  for _, s in ipairs(info.sources or {}) do
    local text = tr("risk.src." .. tostring(s.s))
    if (s.s == "war" or s.s == "blockade") and s.f then text = text .. " (" .. tr("faction." .. tostring(s.f)) .. ")" end
    reasons[#reasons + 1] = text
  end
  if info.pct > 0 then
    add(_fill(tr("map.tooltip.risk"), { pct = info.pct .. " %", reasons = table.concat(reasons, ", ") }), color)
  else
    add(tr("map.tooltip.no_risk"), color)
  end
end

-- Public API (stable)
-- Riadky tooltipu trasy (hover mimo hviezd): konvoje na trase od najrizikovejsieho.
-- route = polozka built.routes; opts = { fcfg, cfg, translate, station_name }.
function sb2_map_tooltip.routeRows(route, opts)
  local rows = {}
  local function add(text, color)
    if #rows < opts.cfg.tooltip_max_rows then rows[#rows + 1] = { text = text, color = color } end
  end
  local list = {}
  for i = 1, #route.convoys do list[i] = route.convoys[i] end
  table.sort(list, function(a, b)
    if a.pct ~= b.pct then return a.pct > b.pct end
    return a.id < b.id
  end)
  for i = 1, #list do _convoyRows(add, list[i], opts) end
  return rows
end

-- Public API (stable)
-- Riadky { text, color } pre system `key`, najviac cfg.tooltip_max_rows, v poradi dolezitosti:
-- drzitel, blokady, vojny, nedostatok, vek dat. Prazdny zoznam = vanilla tooltip bez zmeny.
-- built = vystup sb2_map_layers.build; opts = { active, fcfg, cfg, translate, effects, market, station_name }.
function sb2_map_tooltip.rows(built, key, opts)
  local entry = built.summary[key]
  if entry == nil then return {} end
  local tr, fcfg, cfg, effects = opts.translate, opts.fcfg, opts.cfg, opts.effects or {}
  local factions_on, conflicts_on = opts.active.factions == true, opts.active.conflicts == true
  local trade_on = opts.active.trade == true
  if not factions_on and not conflicts_on and not trade_on then return {} end
  local rows = {}
  local function add(text, color)
    if #rows < cfg.tooltip_max_rows then rows[#rows + 1] = { text = text, color = color } end
  end
  local function name(id) return tr(fcfg.factions[id].name_key) end
  local function priceSuffix(id)
    local pct = effects[id]
    if pct == nil or pct == 0 then return "" end
    return _fill(tr("map.tooltip.price_effect"), { pct = string.format("%+d %%", pct) })
  end

  local stations = entry.station_ids or {}
  if factions_on and #stations > 0 then
    local a, b = entry.shares[1], entry.shares[2]
    if entry.contested then
      add(_fill(tr("map.tooltip.contested"), { a = name(a.faction), apct = a.pct .. " %",
        b = name(b.faction), bpct = b.pct .. " %" }), COLOR_CONTESTED)
    elseif entry.owner then
      add(_fill(tr("map.tooltip.owner"), { faction = name(entry.owner), pct = a.pct .. " %" }),
        fcfg.factions[entry.owner].color)
    elseif a then
      add(_fill(tr("map.tooltip.neutral"), { faction = name(a.faction), pct = a.pct .. " %" }), COLOR_NEUTRAL)
    else
      add(tr("map.tooltip.no_influence"), COLOR_NEUTRAL)
    end
  end

  if conflicts_on then
    for _, bl in ipairs(entry.blockades) do
      add(_fill(tr("map.tooltip.blockade"), { faction = name(bl.faction), days = bl.days })
        .. priceSuffix("blockade"), COLOR_CONFLICT)
    end
    -- vojna je globalny cenovy efekt: ukaze sa pri kazdej znamej stanici a pri uzemi bojujucej frakcie
    local involved = {}
    if entry.owner then involved[entry.owner] = true end
    if entry.contested then involved[entry.shares[1].faction], involved[entry.shares[2].faction] = true, true end
    for pass = 1, 2 do
      for _, war in ipairs(built.wars) do
        local mine = involved[war.a] or involved[war.b] or false
        if (pass == 1 and mine) or (pass == 2 and not mine and #stations > 0) then
          add(_fill(tr("map.tooltip.war"), { a = name(war.a), b = name(war.b), day = war.days,
            max = fcfg.thresholds.max_war_days }) .. priceSuffix("war"), COLOR_CONFLICT)
        end
      end
    end
  end

  local convoys = built.convoys_by_system and built.convoys_by_system[key] or {}
  if conflicts_on then
    local here = {}
    for _, sid in ipairs(stations) do here[sid] = true end
    for _, info in ipairs(convoys) do
      if info.lost and here[info.to] then
        add(_fill(tr("map.tooltip.raided"), { from = _station(info.from, opts), day = info.arrive_day }), COLOR_CONFLICT)
        break
      end
    end
  end
  if trade_on then
    local worst = nil
    for _, info in ipairs(convoys) do
      if not info.lost and (worst == nil or info.pct > worst.pct) then worst = info end
    end
    if worst then
      _convoyRows(add, worst, opts)
      local others = -1
      for _, info in ipairs(convoys) do if not info.lost then others = others + 1 end end
      if others > 0 then add(_fill(tr("map.tooltip.more_convoys"), { n = others }), COLOR_INFO) end
    end
  end

  if #stations > 0 and opts.station_name then
    local names = {}
    for _, sid in ipairs(stations) do
      local name = sb2_map_marks.cleanName(opts.station_name(sid), opts.cfg.name_max_chars)
      if name and #names < 3 then names[#names + 1] = name end
    end
    if #names > 0 then add(_fill(tr("map.tooltip.station_names"), { list = table.concat(names, ", ") }), COLOR_INFO) end
  end

  if #stations > 0 then
    local m = _market(stations, opts.market, cfg)
    if m and m.stale then
      add(_fill(tr("map.tooltip.stale"), { age = m.age }), COLOR_INFO)
    elseif m and #m.shortages > 0 then
      local parts = {}
      for i = 1, math.min(#m.shortages, cfg.tooltip_max_shortages) do
        local s = m.shortages[i]
        parts[i] = tr("event.category." .. s.category) .. " " .. floor(100 * s.level + 0.5) .. " %"
      end
      add(_fill(tr("map.tooltip.shortage"), { list = table.concat(parts, ", ") }), COLOR_SHORTAGE)
    end
    local info = _fill(tr("map.tooltip.stations"), { n = #stations })
    if m and not m.stale then
      info = info .. _fill(tr(m.age == 0 and "map.tooltip.age_today" or "map.tooltip.age_days"), { age = m.age })
    end
    add(info, COLOR_INFO)
  end
  return rows
end

-- Internal: pocet znakov UTF-8 (bajty 0x80..0xBF su pokracovacie)
local function _length(s)
  local _, extra = string.gsub(s, "[\128-\191]", "")
  return #s - extra
end

-- Public API (stable)
-- Zalomenie po slovach na riadky <= limit znakov (engine tooltipu nezalamuje podla vysky).
function sb2_map_tooltip.wrap(text, limit)
  local lines, line = {}, nil
  for word in string.gmatch(text, "%S+") do
    if line == nil then
      line = word
    elseif _length(line) + 1 + _length(word) <= limit then
      line = line .. " " .. word
    else
      lines[#lines + 1] = line
      line = word
    end
  end
  lines[#lines + 1] = line
  return lines
end

-- Public API (stable)
-- Kopia vanilla/FU systemTooltipConfig rozsirena o riadky: sirsi panel SB2 (rovnake farby ako
-- vanilla), povodne labely posunute nad riadky. Vstup sa nemeni.
function sb2_map_tooltip.extend(tip, rows, cfg)
  local lines = {}
  for _, row in ipairs(rows) do
    for _, text in ipairs(sb2_map_tooltip.wrap(row.text, cfg.tooltip_row_chars)) do
      lines[#lines + 1] = { text = text, color = row.color }
    end
  end
  if #lines == 0 then return tip end
  local max_lines = floor((PANEL_ROWS_HEIGHT - 4) / LINE_HEIGHT)
  while #lines > max_lines do lines[#lines] = nil end
  local height = #lines * LINE_HEIGHT + 4
  local out = sb2_util.deepCopy(tip)
  out.background.fileBody = PANEL_TOP
  out.background.fileFooter = PANEL_ROWS .. "?crop;0;0;" .. PANEL_WIDTH .. ";" .. height
  for _, k in ipairs({ "name", "type", "explored" }) do
    out[k].position = { out[k].position[1], out[k].position[2] + height }
  end
  out.name.position[1] = PANEL_WIDTH / 2
  out.explored.position[1] = PANEL_WIDTH - 4
  for i, line in ipairs(lines) do
    out["sb2_row" .. i] = { type = "label", position = { 4, height - 1 - (i - 1) * LINE_HEIGHT },
      hAnchor = "left", vAnchor = "top", fontSize = FONT_SIZE, value = line.text,
      color = { line.color[1], line.color[2], line.color[3] }, mouseTransparent = true }
  end
  return out
end

-- Public API (stable)
-- Samostatny tooltip (trasa konvoja, vanilla tam ziadny nema): panel SB2 s riadkami; nil = nic.
function sb2_map_tooltip.panel(rows, cfg)
  local lines = {}
  for _, row in ipairs(rows) do
    for _, text in ipairs(sb2_map_tooltip.wrap(row.text, cfg.tooltip_row_chars)) do
      lines[#lines + 1] = { text = text, color = row.color }
    end
  end
  if #lines == 0 then return nil end
  local max_lines = floor((PANEL_ROWS_HEIGHT - 4) / LINE_HEIGHT)
  while #lines > max_lines do lines[#lines] = nil end
  local height = #lines * LINE_HEIGHT + 4
  local out = { background = { type = "background", zlevel = 0,
    fileBody = PANEL_ROWS .. "?crop;0;0;" .. PANEL_WIDTH .. ";" .. height } }
  for i, line in ipairs(lines) do
    out["sb2_row" .. i] = { type = "label", position = { 4, height - 1 - (i - 1) * LINE_HEIGHT },
      hAnchor = "left", vAnchor = "top", fontSize = FONT_SIZE, value = line.text,
      color = { line.color[1], line.color[2], line.color[3] }, mouseTransparent = true }
  end
  return out
end

_G["sb2_map_tooltip"] = sb2_map_tooltip
return sb2_map_tooltip
