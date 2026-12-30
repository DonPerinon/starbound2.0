-- mod/scripts/sb2_faction_panel.lua
-- Pomocny modul frakcneho pohladu terminalu sb2_market: (1) kluce world property pre
-- frakcny stav a zoznam stanic, (2) demo stav pre Seed demo (cez realne sb2_faction_state API),
-- (3) validacia dat prijatych z entity message, (4) prevod vystupu sb2_faction_view.build
-- na riadky listu { kind, text, reason }. Cisty modul – ziadne widget/world API.
-- Used by: objects/sb2_market/sb2_market.lua (demo, kluce), sb2_market_pane.lua (riadky)
-- Performance: cold path (otvorenie / obnovenie pohladu Factions)
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

-- Internal: nacita zavislost v Starbounde aj v standalone Lua (vzor sb2_load)
local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_util = sb2_load("sb2_util")
local sb2_faction_state = sb2_load("sb2_faction_state")

local sb2_faction_panel = {}

sb2_faction_panel.SCHEMA_VERSION = 1
sb2_faction_panel.STATE_KEY = "sb2_faction_state"
sb2_faction_panel.STATIONS_KEY = "sb2_faction_stations"
sb2_faction_panel.DEMO_DAY = 10

-- Public API (stable)
-- Demo frakcny stav: 4 systemy (ovlada Apex, ovlada Human, sporny Floran/Human, Hylotl),
-- blokada Apexu na sporny system (pravidlo R4) a vojna Apex proti Human.
-- Vracia state (sb2_faction_state) a stations (zoznam { station_id, world_coords }).
function sb2_faction_panel.buildDemo(fcfg)
  sb2_util.require(type(fcfg) == "table" and type(fcfg.factions) == "table", "faction demo: factions config required")
  local day = sb2_faction_panel.DEMO_DAY
  local state = sb2_faction_state.new(day, fcfg)
  local stations = {
    { station_id = "demo_apex_hub", race = "apex", world_coords = { 1, 1, 1 } },
    { station_id = "demo_floran_hub", race = "floran", world_coords = { 2, 2, 2 } },
    { station_id = "demo_human_hub", race = "human", world_coords = { 3, 3, 3 } },
    { station_id = "demo_hylotl_hub", race = "hylotl", world_coords = { 4, 4, 4 } },
  }
  local list = {}
  for i = 1, #stations do
    local s = stations[i]
    sb2_util.require(sb2_faction_state.seedStation(state, s.station_id, s.race, fcfg), "faction demo: duplicate station " .. s.station_id)
    list[i] = { station_id = s.station_id, world_coords = s.world_coords }
  end
  -- sporny system: Floran a Human skoro vyrovnani
  state.influence.demo_floran_hub = sb2_faction_state.normalize({ floran = 0.45, human = 0.40 })
  state.influence.demo_hylotl_hub.avian = 0.15
  sb2_faction_state.addEvent(state, { type = "blockade", faction = "apex", target_station = "demo_floran_hub",
    regional_key = "system_2_2_2", started_day = day - 2, expires_day = day + 12, cause = "R4" })
  state.factions.apex.at_war_with = "human"; state.factions.apex.war_days = 6
  state.factions.human.at_war_with = "apex"; state.factions.human.war_days = 5
  sb2_faction_state.validate(state)
  return state, list
end

-- Public API (stable)
-- Overi data z entity message { state, stations, day }; chyba = error.
function sb2_faction_panel.validateData(data)
  sb2_util.require(type(data) == "table", "faction panel: data must be a table")
  sb2_util.require(type(data.day) == "number", "faction panel: data.day must be a number")
  sb2_util.require(type(data.stations) == "table", "faction panel: data.stations must be a list")
  for i = 1, #data.stations do
    sb2_util.require(type(data.stations[i]) == "table" and type(data.stations[i].station_id) == "string",
      "faction panel: station #" .. i .. " has no station_id")
  end
  sb2_faction_state.validate(data.state)
  return true
end

-- Internal: pocet viditelnych + skrytych
local function _count(rows, hidden) return #rows + (hidden or 0) end

-- Public API (stable)
-- view: vystup sb2_faction_view.build; translate: sb2_i18n.t.
-- Vrati zoznam riadkov { kind = "header"|"system"|"blockade"|"war"|"empty"|"more", text, reason|nil }.
function sb2_faction_panel.toLines(view, translate)
  sb2_util.require(type(view) == "table" and type(view.systems) == "table" and type(view.blockades) == "table"
    and type(view.wars) == "table" and type(view.hidden) == "table", "faction panel: bad view result")
  sb2_util.require(type(translate) == "function", "faction panel: translate function required")
  local lines = {}
  local function section(name, rows, kind)
    lines[#lines + 1] = { kind = "header", text = translate("factionpanel.section." .. name, _count(rows, view.hidden[name])) }
    if #rows == 0 then
      lines[#lines + 1] = { kind = "empty", text = translate("factionpanel.none") }
    end
    for i = 1, #rows do
      lines[#lines + 1] = { kind = kind, text = rows[i].text, reason = rows[i].reason }
    end
    if view.hidden_texts and view.hidden_texts[name] then
      lines[#lines + 1] = { kind = "more", text = view.hidden_texts[name] }
    end
  end
  section("systems", view.systems, "system")
  section("blockades", view.blockades, "blockade")
  section("wars", view.wars, "war")
  return lines
end

-- Public API (stable)
-- Riadky listu terminalu bez riadkov hlavicky (2026-12-30): sekcia je stitok na zaciatku riadku
-- ("BLOKADY  Apex blokuje ..."), pocty su v patke. List v Starbounde ma pevnu vysku riadku
-- (memberSize), takze hlavicka sekcie by zabrala cely dvojriadkovy riadok.
-- Vrati { { kind, section = "systems"|"blockades"|"wars", tag, text, reason|nil } }; kind ako toLines
-- (bez "header"). tag = translate("factionpanel.tag.<sekcia>").
function sb2_faction_panel.toRows(view, translate)
  local lines = sb2_faction_panel.toLines(view, translate)
  local names = { "systems", "blockades", "wars" }
  local rows, section = {}, 0
  for i = 1, #lines do
    local l = lines[i]
    if l.kind == "header" then
      section = section + 1
    else
      local name = names[section]
      sb2_util.require(name ~= nil, "faction panel: row before the first section header")
      rows[#rows + 1] = { kind = l.kind, section = name, tag = translate("factionpanel.tag." .. name),
        text = l.text, reason = l.reason }
    end
  end
  return rows
end

_G["sb2_faction_panel"] = sb2_faction_panel
return sb2_faction_panel
