-- mod/scripts/sb2_boss_overview_view.lua
-- Prezentacna logika pohladu "Prehled bossu" v zalozke Denik terminalu sb2_market (docs/terminal-ui.md).
-- Cisty modul: z zaznamov `boss.defeated` (sb2.universe.eventLog, prefix "boss.") a registra bossov
-- (sb2_boss_registry) odvodi riadok na bossa: pocet porazeni, prve/posledne porazenie (den + hraci),
-- pôvod (kategoria), neporazeni bossovia ako "? ? ?" s "zatim neporazen". Nic sa nikam neuklada.
-- Zaznamy sa zbieraju po stranach (najnovsie prve) do stavu `newState()`; `finish` urobi agregaciu.
-- Used by: objects/sb2_market/sb2_market_pane.lua
-- Performance: cold path (otvorenie / refresh / zmena zoradenia); O(zaznamy) pri max MAX_PAGES * PAGE_SIZE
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

local sb2_boss_overview_view = {}

sb2_boss_overview_view.PREFIX = "boss."
sb2_boss_overview_view.EVENT_TYPE = "boss.defeated"
sb2_boss_overview_view.PAGE_SIZE = 100   -- strop `limit` rozhrania servera
sb2_boss_overview_view.MAX_PAGES = 10    -- najviac 1000 zaznamov na jedno otvorenie (ochrana pred velkym dennikom)
sb2_boss_overview_view.SORTS = { "count", "name", "last" }
sb2_boss_overview_view.GENERIC_ICON = "/objects/sb2_market/sb2_boss_icon.png"
sb2_boss_overview_view.UNKNOWN_ICON = "/objects/sb2_market/sb2_boss_unknown.png"

-- farba pôvodu (Starbound ^colour; tagy labelu); neznamy pôvod = sedá
local SRC_COLOR = { summon = "^cyan;", mission = "^orange;", quest = "^yellow;", fu = "^green;", other = "^gray;",
  commander = "^red;" }
sb2_boss_overview_view.SRC_COLOR = SRC_COLOR

-- Public API (stable)
-- Argumenty dalsej strany: bez `oldest_n` prva strana, inak starsie (before = exkluzivne).
function sb2_boss_overview_view.pageArgs(oldest_n)
  local args = { prefix = sb2_boss_overview_view.PREFIX, limit = sb2_boss_overview_view.PAGE_SIZE }
  if oldest_n ~= nil then
    sb2_util.require(type(oldest_n) == "number", "pageArgs: oldest_n must be a number")
    args.before = oldest_n
  end
  return args
end

-- Public API (stable)
-- Prazdny stav zberu. compacted = server hlasi, ze dennik niekedy zahodil zaznamy; capped = zber skoncil na
-- MAX_PAGES (je viac starsich zaznamov).
function sb2_boss_overview_view.newState()
  return { records = {}, seen = {}, pages = 0, oldest = nil, compacted = false, capped = false, done = false }
end

-- Public API (stable)
-- Pripocita jednu stranu (parsed = vystup sb2_eventlog_view.parseReply, zaznamy najnovsie prve).
-- Vrati true, ak treba dalsiu stranu (pozri pageArgs(state.oldest)); inak je zber hotovy (state.done).
function sb2_boss_overview_view.addPage(state, parsed)
  sb2_util.require(type(state) == "table" and type(parsed) == "table" and type(parsed.records) == "table",
    "boss overview: addPage needs a state and a parsed reply")
  state.pages = state.pages + 1
  if parsed.compacted then state.compacted = true end
  local count = 0
  for i = 1, #parsed.records do
    local r = parsed.records[i]
    count = count + 1
    if state.oldest == nil or r.n < state.oldest then state.oldest = r.n end
    if r.t == sb2_boss_overview_view.EVENT_TYPE and not state.seen[r.n] then
      state.seen[r.n] = true
      state.records[#state.records + 1] = r
    end
  end
  local full = count >= sb2_boss_overview_view.PAGE_SIZE and (state.oldest or 0) > 1
  if full and state.pages >= sb2_boss_overview_view.MAX_PAGES then
    state.capped, state.done = true, true
    return false
  end
  state.done = not full
  return full
end

-- Internal: hodnota parametra zaznamu; p moze byt mapa {boss=..} alebo pole v poradi zoradenych klucov
-- (boss, context, level, players, system)
local PARAM_ORDER = { boss = 1, context = 2, level = 3, players = 4, system = 5 }
local function _param(rec, name)
  local p = rec.p
  if type(p) ~= "table" then return nil end
  if p[name] ~= nil then return p[name] end
  return p[PARAM_ORDER[name]]
end

-- Internal: mena hracov zo subjektov "pl:<meno>" (poradie ako v zazname)
local function _players(rec)
  local out = {}
  if type(rec.sub) ~= "table" then return out end
  for i = 1, #rec.sub do
    local s = rec.sub[i]
    if type(s) == "string" and s:sub(1, 3) == "pl:" and #s > 3 then out[#out + 1] = s:sub(4) end
  end
  return out
end

-- Public API (stable)
-- Agregacia: registry (sb2_boss_registry.build) + stav zberu -> {
--   rows = { { id, name_key, src, count, defeated, icon?, first = {day, players, n}, last = {...} } v poradi registra
--             + neznami bossovia zo zaznamov },
--   registry_total, defeated, kills, top = { name, kills } | nil, truncated }.
-- first/last = najstarsi/najnovsi VIDENY zaznam (pri skrateni dennika to nemusi byt skutocne prve porazenie).
function sb2_boss_overview_view.build(registry, state)
  sb2_util.require(type(registry) == "table" and type(registry.ids) == "table" and type(registry.by_id) == "table",
    "boss overview: registry index required (sb2_boss_registry.build)")
  sb2_util.require(type(state) == "table" and type(state.records) == "table", "boss overview: collection state required")
  local rows, by_id = {}, {}
  for i = 1, #registry.ids do
    local e = registry.by_id[registry.ids[i]]
    local row = { id = e.id, name_key = e.name_key, src = e.src, count = 0, defeated = false, icon = e.icon,
      registry = true }
    rows[#rows + 1], by_id[e.id] = row, row
  end
  local kills, per_player = 0, {}
  for i = 1, #state.records do
    local r = state.records[i]
    local id = _param(r, "boss")
    if type(id) == "string" and id ~= "" then
      local row = by_id[id]
      if row == nil then  -- boss, ktory uz nie je v registri (stary zaznam): zobrazime ho, do "x z y" sa nepocita
        row = { id = id, name_key = "boss.name." .. id, src = "other", count = 0, defeated = false }
        rows[#rows + 1], by_id[id] = row, row
      end
      local players = _players(r)
      row.count, row.defeated = row.count + 1, true
      local item = { day = r.d, players = players, n = r.n }
      if row.first == nil or r.n < row.first.n then row.first = item end
      if row.last == nil or r.n > row.last.n then
        row.last = item
        local ctx = _param(r, "context")  -- pôvod z posledneho zabitia (ancientguardian ma viac pôvodov)
        if type(ctx) == "string" and ctx ~= "" then row.src = ctx end
      end
      kills = kills + 1
      for k = 1, #players do per_player[players[k]] = (per_player[players[k]] or 0) + 1 end
    end
  end
  local defeated = 0
  for i = 1, #rows do if rows[i].defeated and rows[i].registry then defeated = defeated + 1 end end
  local top = nil
  for name, n in pairs(per_player) do
    if top == nil or n > top.kills or (n == top.kills and name < top.name) then top = { name = name, kills = n } end
  end
  return { rows = rows, registry_total = #registry.ids, defeated = defeated, kills = kills, top = top,
    truncated = state.compacted == true or state.capped == true }
end

-- Internal: lokalizovany nazov bossa; chybajuci kluc = id (nikdy surovy kluc)
local function _name(row, translate)
  local ok, text = pcall(translate, row.name_key)
  if ok and type(text) == "string" and text ~= row.name_key then return text end
  return row.id
end

-- Public API (stable)
-- Zoradenie riadkov (nova tabulka): "count" (pocet zostupne), "name" (abecedne), "last" (posledne porazenie
-- najnovsie prve). Neporazeni su vzdy na konci; zhoda sa rozhoduje nazvom, aby bolo poradie stabilne.
function sb2_boss_overview_view.sorted(rows, sort, translate)
  local names = {}
  for i = 1, #rows do names[rows[i]] = string.lower(_name(rows[i], translate)) end
  local out = {}
  for i = 1, #rows do out[i] = rows[i] end
  table.sort(out, function(a, b)
    if a.defeated ~= b.defeated then return a.defeated end
    if a.defeated then
      if sort == "count" and a.count ~= b.count then return a.count > b.count end
      if sort == "last" and a.last.n ~= b.last.n then return a.last.n > b.last.n end
    end
    if names[a] ~= names[b] then return names[a] < names[b] end
    return a.id < b.id
  end)
  return out
end

-- Public API (stable)
-- Nasledujuce zoradenie v cykle count -> name -> last.
function sb2_boss_overview_view.nextSort(sort)
  local list = sb2_boss_overview_view.SORTS
  for i = 1, #list do
    if list[i] == sort then return list[(i % #list) + 1] end
  end
  return list[1]
end

-- Internal: "Jan, Eva" alebo lokalizovane "neznamy" ked zaznam hracov nenesie
local function _playerText(players, translate)
  if #players == 0 then return translate("bossov.noPlayers") end
  return table.concat(players, ", ")
end

-- Public API (stable)
-- Texty jedneho riadku: { name, origin, count, detail, icon, defeated }. Neporazeny = "? ? ?" (nazov skryty),
-- "zatim neporazen". `truncated` => pocet s predponou z "bossov.atLeast".
function sb2_boss_overview_view.formatRow(row, translate, truncated)
  if not row.defeated then
    return { name = translate("bossov.unknownName"), origin = "", count = "", defeated = false,
      detail = translate("bossov.neverDefeated"), icon = sb2_boss_overview_view.UNKNOWN_ICON }
  end
  local src_label = translate("boss.src." .. tostring(row.src))
  if src_label == "boss.src." .. tostring(row.src) then src_label = tostring(row.src) end
  local n = tostring(row.count)
  if truncated then n = translate("bossov.atLeast", n) end
  local detail
  if row.first.n == row.last.n then
    detail = translate("bossov.once", row.first.day, _playerText(row.first.players, translate))
  else
    detail = translate("bossov.firstLast", row.first.day, _playerText(row.first.players, translate),
      row.last.day, _playerText(row.last.players, translate))
  end
  return { name = _name(row, translate), origin = (SRC_COLOR[row.src] or "^gray;") .. src_label .. "^reset;",
    count = translate("bossov.count", n), detail = detail, defeated = true,
    icon = row.icon or sb2_boss_overview_view.GENERIC_ICON }
end

-- Public API (stable)
-- Patka: "Poraženo 7 z 38 bossu | zabiti: 12 | nejlepsi: Jan (5)".
function sb2_boss_overview_view.footer(view, translate)
  local kills = tostring(view.kills)
  if view.truncated then kills = translate("bossov.atLeast", kills) end
  local text = translate("bossov.footer", view.defeated, view.registry_total, kills)
  if view.top ~= nil then
    text = text .. "  |  " .. translate("bossov.topKiller", view.top.name, view.top.kills)
  end
  if view.truncated then text = text .. "  |  " .. translate("bossov.truncatedNote") end
  return text
end

_G["sb2_boss_overview_view"] = sb2_boss_overview_view
return sb2_boss_overview_view
