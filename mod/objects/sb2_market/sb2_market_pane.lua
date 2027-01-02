-- objects/sb2_market/sb2_market_pane.lua
-- Klientsky ScriptPane skript terminalu sb2_market (economy-system.md 5.4).
-- Styri zalozky (tab row): "market" (rozpis cien), "factions" (frakcny panel, data z servera ako
-- surovy stav, riadky sa stavaju lazy az pri otvoreni/obnoveni pohladu), "convoys" (konvoje
-- dotykajuce sa stanice z mirror kluca `c/` + dopad na ceny, sb2_convoy_view) a "log" (denik udalosti
-- z `sb2.universe.eventLog`, sb2_eventlog_view; bez dostupneho serveroveho deniku "Denik nie je
-- dostupny"; prepinac "bossove" v nom ukaze Prehled bossu zo zaznamov `boss.defeated`, sb2_boss_overview_view).
-- Zalozky sa plnia lazy pri otvoreni / obnoveni, nie v update().
-- Pyta si riadky od objektu (server) cez entity message, filtruje a formatuje
-- ich cez sb2_market_view. Read-only, ziadny obchod. Vsetky texty cez sb2_i18n
-- (jazykove baliky /configs/lang/), tlacidlo langButton prepina jazyk za behu.
-- Used by: sb2_market_pane.config
-- Co-op zrkadlo (sb2_mirror): frakcny pohlad a riadok stavu hosta sa najprv pytaju lokalnej cache
-- player hosta (`sb2.host.mirror`, okamzite, bez cesty na server); ked zrkadlo nie je ok
-- (vanilla, ziadny snapshot, diera), pokracuje povodna request cesta.
-- Performance: update() iba polluje jeden RpcPromise, inak nic
-- Vzhlad (2026-12-13): nepriehladne okno v style vanilla (hlavicka s titulkom a zatvaracim X, patka so
-- stavom), stlpce trhu ako samostatne labely, prazdny list = poznamka namiesto scroll area (setEmpty).
-- Rozlozenie: sb2_market_pane.config; nahlad bez hry: tools/render_pane_preview.py.
-- Lua 5.1 striktne.
local _G = _G or _ENV

require("/scripts/sb2_util.lua")
require("/scripts/sb2_config.lua")
require("/scripts/sb2_market_view.lua")
require("/scripts/sb2_chains.lua")
require("/scripts/sb2_i18n.lua")
require("/scripts/sb2_fu_check.lua")
require("/scripts/sb2_faction_state.lua")
require("/scripts/sb2_faction_view.lua")
require("/scripts/sb2_faction_panel.lua")
require("/scripts/sb2_rep_config.lua")
require("/scripts/sb2_rep_view.lua")
require("/scripts/sb2_host_protocol.lua")
require("/scripts/sb2_convoy_view.lua")
require("/scripts/sb2_convoy_risk.lua")
require("/scripts/sb2_eventlog_view.lua")
require("/scripts/sb2_gossip_visits.lua")
require("/scripts/sb2_boss_registry.lua")
require("/scripts/sb2_boss_overview_view.lua")
require("/scripts/sb2_contract_config.lua")
require("/scripts/sb2_contract_view.lua")
require("/scripts/sb2_contract_client.lua")
require("/scripts/sb2_contract_panel.lua")
require("/scripts/sb2_job_panel.lua")
require("/scripts/sb2_price_graph_panel.lua")
require("/scripts/sb2_power_panel.lua")
require("/scripts/sb2_storage.lua")
require("/scripts/sb2_migrations.lua")
require("/scripts/sb2_station.lua")
require("/scripts/sb2_pricing.lua")
require("/scripts/sb2_market_state.lua")
require("/scripts/sb2_trade_flow.lua")
require("/scripts/sb2_economy_day.lua")
require("/scripts/sb2_almanac_panel.lua")
require("/scripts/sb2_sector_view.lua")
require("/scripts/sb2_sector_watch.lua")
require("/scripts/sb2_sector_config.lua")
require("/scripts/sb2_sector_panel.lua")

local ui = nil            -- parametre z pane configu (sekcia "sb2")
local pending = nil       -- RpcPromise cakajuci na odpoved objektu
local pending_kind = nil  -- "breakdown" | "factions" | "seed" | "advanceday" | ...
local all_rows = {}
local shown_rows = {}
local filter_category = "all"
local changed_only = false
-- Reťazec (industrial chains): prepinac detailu, data zo sb2_chains.config, stav stanice z breakdownu
local chain = { on = false, data = nil, info = nil, row = nil, note = nil }
local breakdown_on = false   -- Trh: prepinac Rozpis (nasobitele ceny), stav iba pre toto otvorenie panelu
local shown_reasons = {}     -- dovody zobrazenych riadkov trhu (sb2_market_view.detailReasons), pre detail
local metrics = nil          -- metrika fontu (sb2_market_view.newMetrics z ui.textMetrics): orezanie / zalomenie podla px
local reason_labels = {}
local faction_labels = {}
local show_font_check = false
local current_view = "market"  -- "market" | "factions" | "convoys" | "log"
local fac_data = nil        -- posledne data z sb2_market.getFactions (alebo nil)
local fac_lines = {}        -- riadky listu z sb2_faction_panel.toLines
-- Internal: uuid tohto hraca alebo nil
local function ownUuid()
  local ok, uuid = pcall(function() return player.uniqueId() end)
  if ok then return uuid end
  return nil
end

-- reputacia (docs/faction-reputation.md 7.1): vlastny promise, nezavisly od `pending`
local rep = { promise = nil, reply = nil, cfg = nil, faction = nil }
local fac_configs = nil     -- { fcfg, vcfg } nacitane lazy pri prvom otvoreni Factions
local T = nil             -- sb2_i18n.t (skratka)
local MSG = nil           -- sb2_host_protocol.MSG
local host_line = nil     -- text stavu ekonomiky hosta (po odpovedi na register), nil = ziadny
local register_sent = false  -- registracia stanice u hosta sa posiela raz za otvorenie panelu
local auto_refresh_in = nil  -- sekundy do automatickeho obnovenia po registracii (stav este nevznikol)
local auto_refresh_left = 3  -- najviac tolko automatickych obnoveni
local pending_args = nil  -- args posledneho host requestu (pre presmerovanie na server)
local rerouted = false    -- host request uz bol presmerovany na universe host (jednorazovo)
local fac_mirror_seq = nil  -- seq zrkadla, ak je aktualny frakcny pohlad z neho (inak nil)
local register_args = nil   -- args registracie stanice (odoslu sa po dotaze na zrkadlo)
local registerWithHost   -- forward declaration (definovana nizsie, volana z onBreakdown)
local requestLogFirst, safeRenderLog, onLogReply, applyViewVisibility  -- forward declarations (zalozka Denik, tab row)
local requestBossFirst, onBossReply, applyLogMode  -- forward declarations (Prehled bossu)
local queued_fn = nil       -- akcia, ktora sa spusti, ked skonci rozpracovany request (prepnutie zalozky pocas loadu)
local my_station_id, my_info, my_day = nil, nil, nil  -- z posledneho breakdownu (stanica tohto terminalu, den)
local is_admin = false
local convoy_mirror = nil   -- posledna odpoved `sb2.host.mirrorKeys` (alebo nil = zrkadlo nie je k dispozicii)
local convoy_checked = false  -- odpoved na mirrorKeys uz prisla (rozlisi "nacitavam" od "nedostupne")
local convoy_lines = {}     -- riadky konvojov (pre convSelected)
local escort_cfg = false    -- sb2_escort.config (lazy; nil = chybny, detail bez predpovede)
local log_state = { known = {}, filter = "all", show_convoys = false, hidden = false, oldest = nil, total = 0,
  disabled = false, unavailable = false, error_key = nil, more = false, loaded = false, shown = {},
  selected = nil, unresolved = {}, cause_asked = {}, cause_fetches = 0, cause_pending = nil }
-- Prehled bossu (prepinac v zalozke Denik): zber stran `boss.defeated` (collect), hotovy pohlad (view), zoradenie
local boss_state = { on = false, sort = "count", collect = nil, view = nil, loaded = false, registry = nil,
  registry_error = false }
-- Zalozka Zakazky = nastenka vsetkych zdrojov (docs/quests-bosses-arenas.md 3.1, sb2_job_panel)
local contracts = { panel = nil, sold_out = {} }
local item_catalog = nil      -- sb2_contract_panel.newItemCatalog (nazvy a ikony itemov)
local requestContracts, safeRenderContracts  -- forward declarations
local territory = nil         -- pohlad Uzemie v zalozke Frakcie (sb2_power_panel, docs/player-power.md)
local almanac = nil           -- zalozka Vyhlad (sb2_almanac_panel, docs/galactic-almanac.md)
local sector = nil            -- zalozka Sektor (sb2_sector_panel, docs/named-sectors.md 9.2)
local graph = nil             -- graf historie ceny (sb2_price_graph_panel, docs/price-history.md)
local MAX_CAUSE_FETCHES = 6  -- najviac tolko dotiahnuti chybajucich pricin na jeden vyber riadku
local STATUS_WIDTH = 80      -- znakov v riadku stavu (patka okna ma jeden riadok, dlhsie id stanic sa skratia)
-- Prazdne stavy: scroll area s prazdnym listom sa skryje a namiesto nej sa ukaze poznamka (label z
-- ui.emptyNotes); scroll bar prazdneho listu ani "riadok" s poznamkou pod hlavickou stlpcov uz nie su.
local empty_text = {}       -- scroll area -> text poznamky (nil = list ma riadky)
local view_shown = {}       -- widgety aktualnej zalozky / rezimu (z applyViewVisibility)
local market_empty_key = "market.loading"  -- poznamka prazdneho trhu (loading / noState / error)

local function log(msg)
  sb.logInfo((("[SB2_MARKET_PANE] " .. msg):gsub("%%", "%%%%")))
end

local function setText(name, text)
  if name == "statusLabel" and type(text) == "string" then
    text = sb2_eventlog_view.truncate(text, STATUS_WIDTH)
  end
  local ok, err = pcall(widget.setText, name, text)
  if not ok then log("setText " .. name .. " failed: " .. tostring(err)) end
end

-- Internal: obrazky tlacidla podla stavu (aktivny filter / prepinac = zlte tlacidlo ako vo vanilla);
-- bez widget.setButtonImages ostava text so zatvorkami (updateTabs, eventlog.filterActive)
local function setButtonState(name, active, images, active_images)
  if type(widget.setButtonImages) ~= "function" or images == nil or active_images == nil then return end
  local ok, err = pcall(widget.setButtonImages, name, active and active_images or images)
  if not ok then log("setButtonImages " .. name .. " failed: " .. tostring(err)) end
end

-- Internal: zobrazi / skryje scroll area a jej poznamku podla empty_text a aktualnej zalozky
local function refreshEmpty(area)
  local note = ui.emptyNotes[area]
  local on = view_shown[area] == true
  pcall(widget.setVisible, area, on and empty_text[area] == nil)
  if note then pcall(widget.setVisible, note, on and empty_text[area] ~= nil) end
end

-- Internal: text = poznamka prazdneho listu (zobrazi sa namiesto scroll area), nil = list ma riadky
local function setEmpty(area, text)
  empty_text[area] = text
  if ui.emptyNotes[area] then setText(ui.emptyNotes[area], text or "") end
  refreshEmpty(area)
end

-- Internal: zobrazovane meno stanice: meno planety (celestial.planetName) namiesto technickeho id;
-- cache, fallback surove id (nikdy pad UI). Hra pise meno planety s farebnymi kodmi ^...; -> odstranit.
local station_names = {}
local function stationName(station_id)
  if type(station_id) ~= "string" then return tostring(station_id) end
  local cached = station_names[station_id]
  if cached ~= nil then return cached end
  local coord = sb2_market_view.stationCoordinate(station_id)
  if coord ~= nil and type(celestial) == "table" and type(celestial.planetName) == "function" then
    local ok, pn = pcall(celestial.planetName, coord)
    if ok and type(pn) == "string" and pn ~= "" then
      local name = pn:gsub("%^[^;]*;", "")
      station_names[station_id] = name   -- cache iba uspech: celestial data mozu prist neskor
      return name
    end
  end
  return station_id
end

-- Internal: meno hviezdneho systemu z kluca "system_x_y_z" (celestial.planetName na suradnici systemu);
-- cache iba uspech, inak surovy kluc
local system_names = {}
local function systemName(system_key)
  if type(system_key) ~= "string" then return tostring(system_key) end
  local cached = system_names[system_key]
  if cached ~= nil then return cached end
  local x, y, z = system_key:match("^system_(%-?%d+)_(%-?%d+)_(%-?%d+)$")
  if x ~= nil and type(celestial) == "table" and type(celestial.planetName) == "function" then
    local ok, pn = pcall(celestial.planetName, { location = { tonumber(x), tonumber(y), tonumber(z) }, planet = 0, satellite = 0 })
    if ok and type(pn) == "string" and pn ~= "" then
      local name = pn:gsub("%^[^;]*;", "")
      system_names[system_key] = name
      return name
    end
  end
  return system_key
end

-- Internal: farba frakcie {r,g,b} z sb2_factions.config (lazy, nil = neznama frakcia / chybny config)
local faction_colors = nil
local function factionColor(faction_id)
  if faction_colors == nil then
    local ok, cfg = pcall(root.assetJson, "/configs/sb2_factions.config")
    faction_colors = {}
    if ok and type(cfg) == "table" and type(cfg.factions) == "table" then
      for id, def in pairs(cfg.factions) do
        if type(def) == "table" then faction_colors[id] = def.color end
      end
    else
      log("faction colors unavailable: " .. tostring(cfg))
    end
  end
  return faction_colors[faction_id]
end

-- Internal: titulok okna (hlavicka ako vanilla okna): "Market Terminal" + stanica a den
local function updateTitle()
  if type(pane.setTitle) ~= "function" then return end
  local subtitle = ""
  if my_station_id ~= nil then
    local shown_id = sb2_eventlog_view.truncate(stationName(my_station_id), ui.subtitleStationWidth)
    subtitle = my_day and T("market.subtitle", shown_id, my_day) or shown_id
  end
  local ok, err = pcall(pane.setTitle, T("market.title"), subtitle)
  if not ok then log("pane.setTitle failed: " .. tostring(err)) end
end

local function requestBreakdown()
  local entity = pane.sourceEntity()
  pending = world.sendEntityMessage(entity, "sb2_market.getBreakdown")
  pending_kind = "breakdown"
  setText("statusLabel", T("market.loading"))
end

-- Internal: request na host ekonomiky. Player host v rezime standby (universe host bezi na
-- serveri) odpovie reason "use_universe"; update() potom ten isty request posle serveru.
local function sendHost(kind, msg, args)
  pending = world.sendEntityMessage(player.id(), msg, args)
  pending_kind, pending_args, rerouted = kind, args, false
end

-- Internal: odpoved hosta "use_universe" -> posli request serveru (universe.sendServerUniverseMessage).
-- Vrati true ak sa presmerovalo (pending je novy promise).
local function rerouteToUniverse(kind, reply)
  if rerouted or type(reply) ~= "table" or reply.reason ~= sb2_host_protocol.REASON_USE_UNIVERSE then return false end
  if type(universe) ~= "table" or type(universe.sendServerUniverseMessage) ~= "function" then return false end
  local umsg = (kind == "register") and sb2_host_protocol.UMSG.register or sb2_host_protocol.UMSG.factions
  pending = universe.sendServerUniverseMessage(umsg, pending_args)
  pending_kind, rerouted = kind, true
  return true
end

-- Internal: standing hracov z universe hostu (bez neho / vypnuta reputacia = sekcia sa neukaze)
local function requestReputation()
  if rep.promise ~= nil or type(universe) ~= "table" or type(universe.sendServerUniverseMessage) ~= "function" then return end
  local ok, promise = pcall(universe.sendServerUniverseMessage, sb2_host_protocol.UMSG.reputation, {})
  if ok then rep.promise = promise end
end

-- Internal: admin tlacidla +-100 iba na zalozke frakcii s vybranym riadkom reputacie
local function updateRepButtons()
  local show = is_admin and current_view == "factions" and rep.faction ~= nil
    and not (territory ~= nil and territory.on)
  pcall(widget.setVisible, "repPlus", show)
  pcall(widget.setVisible, "repMinus", show)
end

local function requestFactions()
  requestReputation()
  -- najprv zrkadlo (lokalna cache, okamzite); potom host (realny stav); ak nebezi alebo nema
  -- stanice, objekt (demo z Seed demo)
  pending = world.sendEntityMessage(player.id(), MSG.mirror, {})
  pending_kind = "mirrorfactions"
  setText("statusLabel", T("market.loading"))
end

local function requestCurrent()
  if current_view == "factions" then requestFactions()
  elseif current_view == "log" then requestLogFirst()
  elseif current_view == "contracts" then requestContracts()
  elseif current_view == "almanac" then if almanac ~= nil then almanac:request() end
  elseif current_view == "sector" then if sector ~= nil then sector:request() end
  else requestBreakdown() end   -- market; convoys (zrkadlo nasleduje po breakdowne)
end

-- Internal: postavi riadky frakcneho pohladu z fac_data (lazy, iba ked je pohlad otvoreny).
-- Chyba v datach = error (zachytena volajucim, zobrazi market.error + log).
local function renderFactions()
  if territory ~= nil and territory.on then territory:render() return end
  widget.clearListItems("facArea.facList")
  fac_lines = {}
  if fac_data == nil then
    setEmpty("facArea", T("market.loading"))
    return
  end
  if fac_configs == nil then
    fac_configs = { fcfg = sb2_config.load("/configs/sb2_factions.config"), vcfg = sb2_faction_view.loadConfig() }
  end
  local r = sb2_faction_view.build(fac_data.state, fac_data.stations, fac_data.day,
    fac_configs.fcfg, fac_configs.vcfg, T)
  local rep_rows = {}
  if rep.reply ~= nil then
    local rok, res = pcall(function()
      rep.cfg = rep.cfg or sb2_rep_config.load()
      return sb2_rep_view.rows({ cfg = rep.cfg, translate = T, uuid = ownUuid(), day = rep.reply.day,
        entries = rep.reply.entries, factions = sb2_util.sortedKeys(fac_configs.fcfg.factions),
        faction_name = function(id) return faction_labels[id] or tostring(id) end })
    end)
    if rok then rep_rows = res else log("reputation view failed: " .. tostring(res)) end
  end
  -- bez riadkov hlavicky: sekcia je farebny stitok vlavo (list ma pevnu vysku riadku), pocty su v patke
  fac_lines = sb2_faction_panel.toRows(r, T)
  for i = #rep_rows, 1, -1 do table.insert(fac_lines, 1, rep_rows[i]) end
  for i = 1, #fac_lines do
    local l = fac_lines[i]
    local item = widget.addListItem("facArea.facList")
    local base = "facArea.facList." .. item
    widget.setData(base, i)
    local tag = (ui.facTagColors[l.section] or "") .. l.tag .. "^reset;"
    local text = sb2_market_view.fitText(l.text, ui.facTextPx, metrics)
    if l.kind == "empty" or l.kind == "more" then text = ui.colors.flat .. text .. "^reset;" end
    -- riadok bez dovodu je zvisle v strede riadku, s dovodom dva riadky; dlhy text sa oreze, cely je v detaile
    local two = l.reason ~= nil
    widget.setText(base .. ".tag", two and tag or "")
    widget.setText(base .. ".tagSingle", two and "" or tag)
    widget.setText(base .. ".label", two and text or "")
    widget.setText(base .. ".reason", two and sb2_market_view.fitText(l.reason, ui.facReasonPx, metrics) or "")
    widget.setText(base .. ".single", two and "" or text)
  end
  setEmpty("facArea", nil)
  setText("reasonLabel", T("factionpanel.selectHint"))
  setText("statusLabel", T("factionpanel.status", fac_data.day, #r.systems + r.hidden.systems,
    #r.blockades + r.hidden.blockades, #r.wars + r.hidden.wars)
    .. (fac_mirror_seq and ("  |  " .. T("factionpanel.mirror", fac_mirror_seq)) or ""))
  if r.skipped_stations > 0 then log("faction view: " .. r.skipped_stations .. " influence records for unknown stations") end
end

-- Internal: renderFactions s pcall – chyba sa zaloguje a ukaze ako market.error
local function safeRenderFactions()
  local ok, err = pcall(renderFactions)
  if not ok then
    log("faction view failed: " .. tostring(err))
    setText("statusLabel", T("market.error"))
  end
end

local function onFactions(result)
  -- odpoved frakcii, ktora dorazila pocas pohladu Uzemie, nesmie prepisat jeho prazdny stav ani patku
  if territory ~= nil and territory.on then
    if type(result) == "table" and result.ok == true then
      fac_data = { state = result.state, stations = result.stations, day = result.day }
      fac_mirror_seq = result.source == "mirror" and result.seq or nil
    end
    return
  end
  if type(result) ~= "table" then
    setText("statusLabel", T("market.error"))
    return
  end
  if result.ok ~= true then
    fac_data = nil
    safeRenderFactions()
    local note = result.reason == "no_state" and T("factionpanel.noState") or T("market.error")
    if result.reason ~= "no_state" then log("factions error: " .. tostring(result.detail)) end
    setText("statusLabel", note)
    setEmpty("facArea", note)
    return
  end
  fac_data = { state = result.state, stations = result.stations, day = result.day }
  fac_mirror_seq = result.source == "mirror" and result.seq or nil
  safeRenderFactions()
end

local function itemName(item_id) return item_catalog.name(item_id) end

-- Internal: ikona riadku trhu (cesta, mierka alebo nil)
local function itemIcon(item_id) return item_catalog.icon(item_id) end

-- Internal: stlpce trhu (aktivne, ostatne) podla prepinaca Rozpis (pane config marketColumns / breakdownColumns)
local function marketColumnSets()
  if breakdown_on then return ui.breakdownColumns, ui.marketColumns end
  return ui.marketColumns, ui.breakdownColumns
end

-- Internal: hlavicky stlpcov aktivneho rezimu; hlavicky druheho rezimu dostanu prazdny text
local function applyColumnHeaders()
  local active, other = marketColumnSets()
  local used = {}
  for i = 1, #active do
    used[active[i].header] = true
    setText(active[i].header, T(active[i].key))
  end
  for i = 1, #other do
    if not used[other[i].header] then setText(other[i].header, "") end
  end
end

-- Internal: poznamka pod detailom trhu: predvolene vysvetlenie stlpcov, v Rozpise vzorec + legenda nasobitelov
local function marketNote()
  if breakdown_on then return T("market.formula") .. "\n" .. T("market.legend") end
  return T("market.note")
end

-- Internal: detail vybraneho riadku trhu (hlavicka + riadky dovodov); title nil = prazdny detail
local function setDetail(title, lines)
  setText("detailTitle", title or "")
  for k = 1, ui.detailRows do
    local l = lines and lines[k] or nil
    setText("detailPct" .. k, l and l.pct or "")
    setText("detailText" .. k, l and l.text or "")
  end
end

-- Internal: generated chain data (client asset); nil when the station runs without chains or on a
-- different version than this client (co-op, design 8.3)
local function chainData(reply)
  chain.note = nil
  if type(reply) ~= "table" or reply.status == "disabled" then return nil end
  if reply.status == "drift" then chain.note = "chain.disabled" return nil end
  if reply.status == "broken" then chain.note = "chain.broken" return nil end
  local ok, data = pcall(sb2_config.load, sb2_chains.DATA_PATH)
  if not ok or not pcall(sb2_chains.validateData, data) then
    chain.note = "chain.broken"
    log("chain data unusable: " .. tostring(data))
    return nil
  end
  if reply.fingerprint ~= nil and reply.fingerprint ~= data.fu_fingerprint then return nil end
  return data
end

-- Internal: lines of the chain block for one row ({} = no chain)
local function chainLines(row)
  if chain.data == nil then return {} end
  local rows = {}
  for i = 1, #all_rows do rows[all_rows[i].item] = all_rows[i] end
  local th = T("num.thousands")
  local ok, lines = pcall(sb2_chains.blockLines, row.item, rows, chain.data, chain.info, {
    translate = T, max = ui.detailRows, name = itemName,
    int = function(n) return sb2_market_view.formatInt(n, th) end,
    percent = function(n) return sb2_market_view.formatPct(n, T) end,
    reason = function(r)
      local reasons = sb2_market_view.detailReasons(r, reason_labels, faction_labels, T, itemName)
      return reasons[1] and reasons[1].text or nil
    end })
  if not ok then
    log("chain block failed: " .. tostring(lines))
    return {}
  end
  return lines
end

local function render()
  shown_rows = sb2_market_view.filterRows(all_rows, filter_category, changed_only)
  shown_reasons = {}
  widget.clearListItems("scrollArea.rowList")
  local active, other = marketColumnSets()
  local thousands = T("num.thousands")
  for i = 1, #shown_rows do
    local row = shown_rows[i]
    local item = widget.addListItem("scrollArea.rowList")
    local base = "scrollArea.rowList." .. item
    widget.setData(base, i)
    local reasons = sb2_market_view.detailReasons(row, reason_labels, faction_labels, T, itemName)
    shown_reasons[i] = reasons
    local cells = sb2_market_view.marketCells(row, { translate = T, metrics = metrics, colors = ui.colors,
      thousands = thousands, name = itemName(row.item), name_px = ui.itemPx,
      reason_text = contracts.sold_out[row.item] and T("market.sold_out_contract")
        or (reasons[1] and reasons[1].text or nil), reason_px = ui.reasonPx })
    local used = {}
    for c = 1, #active do
      used[active[c].cell] = true
      widget.setText(base .. "." .. active[c].cell, cells[active[c].value])
    end
    for c = 1, #other do
      if not used[other[c].cell] then widget.setText(base .. "." .. other[c].cell, "") end
    end
    local icon, scale = itemIcon(row.item)
    widget.setImage(base .. ".icon", icon)
    if scale then widget.setImageScale(base .. ".icon", scale) end
  end
  if #shown_rows > 0 then
    setEmpty("scrollArea", nil)
  else
    setEmpty("scrollArea", #all_rows > 0 and T("market.emptyFilter") or T(market_empty_key))
  end
  for widget_name, category in pairs(ui.categoryButtons) do
    setButtonState(widget_name, category == filter_category, ui.catImages, ui.catActiveImages)
  end
  setButtonState("changedToggle", changed_only, ui.toggleImages, ui.toggleActiveImages)
  setButtonState("breakdownToggle", breakdown_on, ui.toggleImages, ui.toggleActiveImages)
  setDetail(nil)
  chain.row = nil
  widget.setVisible("chainToggle", false)
  graph:select(nil)
  setText("reasonLabel", T("market.selectHint") .. (host_line and ("  |  " .. host_line) or ""))
end

-- Internal: line z odpovede hosta na register (alebo chyba)
local function hostLineFrom(reply)
  if type(reply) ~= "table" then return T("market.hostOff") end
  if reply.ok ~= true then
    if reply.reason == "host_failed" or reply.reason == "host_unavailable" then return T("market.hostFailed") end
    return T("market.hostOff")
  end
  if reply.blocked then return T("market.hostBlocked") end
  if reply.new then return T("market.hostRegistered") end
  if reply.last_delivery_day ~= nil then return T("market.hostLine", reply.day, reply.last_delivery_day) end
  return T("market.hostLineNone", reply.day)
end

local requestConvoysMirror, safeRenderConvoys  -- forward declarations (definovane nizsie)

local function onBreakdown(result)
  if type(result) ~= "table" then
    setText("statusLabel", T("market.error"))
    return
  end
  my_station_id, my_info, my_day = result.station_id, result.info, result.day_index
  updateTitle()
  if current_view == "convoys" then queued_fn = requestConvoysMirror end  -- po breakdowne (stanica, dopad) zrkadlo konvojov
  if result.ok ~= true then
    all_rows = {}
    graph:setData(nil, result.station_id, all_rows)
    market_empty_key = result.reason == "no_state" and "market.noState" or "market.error"
    render()
    if result.reason == "no_state" then
      setText("statusLabel", T("market.noState"))
      if not register_sent then registerWithHost(result.station_id, result.info) end
      if auto_refresh_left > 0 then auto_refresh_in = 6 end  -- host vytvori stav po registracii
    else
      setText("statusLabel", T("market.error"))
      log("breakdown error: " .. tostring(result.detail))
    end
    return
  end
  all_rows = result.rows or {}
  chain.data, chain.info = chainData(result.chains), result.chains or {}
  contracts.sold_out = type(result.sold_out) == "table" and result.sold_out or {}
  market_empty_key = "market.empty"
  auto_refresh_in = nil
  graph:setData(result.history, result.station_id, all_rows)
  render()
  if not register_sent then registerWithHost(result.station_id, result.info) end
  -- stanica a den su v titulku okna; patka nesie iba to, co inde nie je
  local status = T("market.statusLine", result.last_recompute_day, #all_rows)
  if chain.note ~= nil then status = status .. "  |  " .. T(chain.note) end
  if show_font_check then
    -- po Seed demo: diakritika aktivneho jazyka, overi ci ju vanilla font vykresli
    show_font_check = false
    status = status .. "  (" .. T("market.fontCheck") .. ")"
  end
  setText("statusLabel", status)
end

-- Internal: svetove suradnice systemu (celestial) pre registraciu, nil ak API nie je k dispozicii
local function systemCoords()
  local ok, sys = pcall(celestial.currentSystem)
  if ok and type(sys) == "table" and type(sys.location) == "table" and #sys.location >= 3 then
    return { sys.location[1], sys.location[2], sys.location[3] }
  end
  return nil
end

-- Internal: zaregistruje stanicu u hosta (raz); odpoved ukaze stav ekonomiky
registerWithHost = function(station_id, info)
  register_sent = true
  local args = { station_id = station_id, info = {} }
  for k, v in pairs(type(info) == "table" and info or {}) do args.info[k] = v end
  args.info.world_coords = args.info.world_coords or systemCoords()
  register_args = args
  -- najprv zrkadlo: ak server stanicu uz pozna, riadok stavu je hned; register ide hned potom
  pending = world.sendEntityMessage(player.id(), MSG.mirror, { station_id = station_id })
  pending_kind = "mirrorhost"
end

local updateTabs, updateLogTexts  -- forward declarations (definovane nizsie)

-- Internal: paticka Denika (s vyuzitim uloziska, ak ho host poslal)
local function logFooter()
  local usage = sb2_eventlog_view.storageText(log_state.storage, T)
  if usage == "" then return T("eventlog.footer") end
  return T("eventlog.footer") .. "  " .. usage
end

-- Internal: nastavi vsetky staticke texty podla aktivneho jazyka
local function applyLanguage()
  reason_labels = sb2_i18n.section("reason")
  faction_labels = sb2_i18n.section("faction")
  applyColumnHeaders()
  updateTitle()
  setText("formulaLabel", (current_view == "convoys" and T("convoy.note"))
    or (current_view == "log" and logFooter())
    or (current_view == "factions" and ((territory ~= nil and territory.on) and T("power.note", "") or T("factionpanel.note")))
    or (current_view == "contracts" and T("job.note"))
    or (current_view == "almanac" and T("almanac.footer"))
    or (current_view == "sector" and T("sector.footer"))
    or marketNote())
  setText("changedToggle", changed_only and T("market.changedOn") or T("market.changedOff"))
  setText("breakdownToggle", breakdown_on and T("market.breakdownOn") or T("market.breakdownOff"))
  setText("refreshButton", T("market.refresh"))
  setText("customsButton", T("smug.info.button"))
  setText("assaultButton", T("assault.button.open"))
  setText("seedButton", T("market.seedDemo"))
  setText("graphToggle", T("graph.button"))
  setText("conPostTest", T("contract.postTest"))
  setText("terrToggle", T((territory ~= nil and territory.on) and "power.button.off" or "power.button.on"))
  setText("advanceDayButton", T("market.advanceDay"))
  setText("companyButton", T("company.button.open"))
  for widget_name, filter in pairs(ui.almanacButtons) do
    setText(widget_name, T("almanac.filter." .. filter))
  end
  setText("repPlus", T("rep.panel.adminPlus"))
  setText("repMinus", T("rep.panel.adminMinus"))
  setText("convHdrId", T("convoy.col.id"))
  setText("convHdrRoute", T("convoy.col.route"))
  setText("convHdrCargo", T("convoy.col.cargo"))
  setText("convHdrRisk", T("convoy.col.risk"))
  setText("convHdrStatus", T("convoy.col.status"))
  setText("convHdrArrive", T("convoy.col.arrive"))
  setText("impactHeader", T("convoy.impactHeader"))
  setText("causeHeader", T("eventlog.causeHeader"))
  updateTabs()
  updateLogTexts()
  setText("langButton", T("market.language", string.upper(sb2_i18n.getLanguage())))
  for widget_name, category in pairs(ui.categoryButtons) do
    setText(widget_name, T("market.cat." .. category))
  end
end

-- ---------------------------------------------------------------------------------------------
-- Zalozka KONVOJE: mirror `c/` (host sprava sb2.host.mirrorKeys) + dopad na ceny z breakdownu
-- ---------------------------------------------------------------------------------------------
requestConvoysMirror = function()
  pending = world.sendEntityMessage(player.id(), MSG.mirrorKeys, { prefixes = ui.mirrorKeysConvoys })
  pending_kind = "convmirror"
  setText("statusLabel", T("market.loading"))
end

-- spodny zoznam zalozky: dopad na ceny, po vybere rizikoveho konvoja detail jeho rizika
local function renderImpact(detail)
  widget.clearListItems("impactArea.impactList")
  local function add(pct, item, reason)
    local base = "impactArea.impactList." .. widget.addListItem("impactArea.impactList")
    widget.setText(base .. ".pct", pct)
    widget.setText(base .. ".item", item)
    widget.setText(base .. ".reason", reason)
  end
  if detail then
    setText("impactHeader", detail.title)
    setEmpty("impactArea", nil)
    for i = 1, #detail.lines do add(detail.lines[i].pct_text, detail.lines[i].name, detail.lines[i].text) end
    return
  end
  setText("impactHeader", T("convoy.impactHeader"))
  local impact = sb2_convoy_view.impactLines(all_rows, T, itemName)
  setEmpty("impactArea", #impact == 0 and T("convoy.noImpact") or nil)
  for i = 1, #impact do
    local l = impact[i]
    add(sb2_market_view.colorize(sb2_market_view.formatPct(l.delta_pct, T, true), l.delta_pct, ui.colors), l.name, l.text)
  end
end

local function renderConvoys()
  widget.clearListItems("convArea.convList")
  widget.clearListItems("impactArea.impactList")
  convoy_lines = {}
  if convoy_mirror == nil then
    setText("convTradeLabel", "")
    setEmpty("convArea", convoy_checked and T("convoy.unavailable") or T("market.loading"))
    setEmpty("impactArea", "")
    setText("statusLabel", convoy_checked and T("convoy.unavailable") or T("market.loading"))
    return
  end
  local day = convoy_mirror.economy_day or convoy_mirror.day
  local view = sb2_convoy_view.build(convoy_mirror.entries, my_station_id, day, T,
    { station_width = ui.stationWidth, explicit_exports = my_info and my_info.exports or nil, station_name = stationName })
  setText("convTradeLabel", sb2_convoy_view.tradeLine(view, T))
  setEmpty("convArea", #view.rows == 0 and T("convoy.empty") or nil)
  for i = 1, #view.rows do
    local r = view.rows[i]
    local item = widget.addListItem("convArea.convList")
    local base = "convArea.convList." .. item
    widget.setData(base, i)
    -- rovnaky vyznam farieb ako na trhu: cervena = horsie pre hraca (zdrzanie), zelena = lepsie (dorucene)
    local color = (r.status == "delayed" or r.status == "lost") and ui.colors.up
      or (r.status == "delivered" and ui.colors.down or "")
    widget.setText(base .. ".id", r.short_id)
    widget.setText(base .. ".route", r.route_text)
    widget.setText(base .. ".cargo", r.category_text)
    widget.setText(base .. ".risk", r.risk_text)
    widget.setText(base .. ".status", color .. r.status_text .. "^reset;")
    widget.setText(base .. ".arrive", color .. r.arrive_text .. "^reset;")
    convoy_lines[i] = r
  end
  renderImpact(nil)
  setText("statusLabel", T("convoy.statusLine", day, #view.rows, view.total)
    .. (convoy_mirror.seq and ("  |  " .. T("factionpanel.mirror", convoy_mirror.seq)) or ""))
end

safeRenderConvoys = function()
  local ok, err = pcall(renderConvoys)
  if not ok then
    log("convoy view failed: " .. tostring(err))
    setText("statusLabel", T("market.error"))
  end
end

function convSelected()
  local selected = widget.getListSelected("convArea.convList")
  if selected == nil then return end
  local index = tonumber(widget.getData("convArea.convList." .. selected))
  local r = index and convoy_lines[index] or nil
  if r == nil then return end
  -- cele id stanic (v liste su skratene); dovod zdrzania ak je
  setText("statusLabel", T("convoy.detail", r.id, r.from, r.to)
    .. (r.blocked_by and ("  |  " .. T("convoy.blockedBy", r.blocked_by)) or ""))
  if escort_cfg == false then
    local ok, cfg = pcall(sb2_convoy_risk.loadConfig)
    if not ok then log("escort config: " .. tostring(cfg)) end
    escort_cfg = ok and cfg or nil
  end
  local ok, err = pcall(function() renderImpact(sb2_convoy_view.riskDetail(r, T, escort_cfg)) end)
  if not ok then log("convoy risk detail failed: " .. tostring(err)) end
end

-- ---------------------------------------------------------------------------------------------
-- Zalozka DENIK: `sb2.universe.eventLog` (server), skryvanie per hrac v player property
-- ---------------------------------------------------------------------------------------------
local function logSend(kind, args)
  if type(universe) ~= "table" or type(universe.sendServerUniverseMessage) ~= "function" then
    log_state.unavailable = true   -- bez universe API (vanilla) denik nie je k dispozicii
    return false
  end
  local ok, promise = pcall(universe.sendServerUniverseMessage, ui.eventLogMessage, args)
  if not ok or promise == nil then
    log("event log send failed: " .. tostring(promise))
    log_state.unavailable = true
    return false
  end
  pending, pending_kind = promise, kind
  return true
end

requestLogFirst = function()
  if log_state.hidden then return end
  if boss_state.on then return requestBossFirst() end   -- Prehled bossu si zbiera vlastne strany
  log_state.known, log_state.oldest, log_state.unresolved, log_state.cause_asked = {}, nil, {}, {}
  log_state.unavailable, log_state.error_key, log_state.disabled, log_state.loaded = false, nil, false, false
  if logSend("logfirst", { limit = math.min(ui.logPageSize, sb2_eventlog_view.MAX_LIMIT) }) then
    setText("statusLabel", T("market.loading"))
  else
    safeRenderLog()
  end
end

-- Internal: dalsia chybajuca pricina vybraneho zaznamu (max MAX_CAUSE_FETCHES na vyber)
local function fetchNextCause(chain)
  if pending ~= nil or log_state.cause_fetches >= MAX_CAUSE_FETCHES then return end
  for i = 1, #chain.missing do
    local id = chain.missing[i]
    if not log_state.unresolved[id] and not log_state.cause_asked[id] then
      log_state.cause_asked[id] = true
      log_state.cause_fetches = log_state.cause_fetches + 1
      log_state.cause_pending = id
      if not logSend("logcause", sb2_eventlog_view.singleArgs(id)) then
        log_state.cause_pending = nil
        log_state.unresolved[id] = true
      end
      return
    end
  end
end

-- Formatovanie parametrov udalosti podla registra typov (percenta so znamienkom, lang hodnoty);
-- register sa nacita raz, chyba = surove hodnoty (nikdy pad UI).
local _log_types = nil
local function logFormatArgs(rec)
  if _log_types == nil then
    local ok_mod, mod = pcall(require, "/scripts/sb2_event_log.lua")
    local log_mod = _G["sb2_event_log"] or (ok_mod and mod) or nil
    local ok, types = pcall(function() return log_mod.loadTypes() end)
    _log_types = (ok and type(types) == "table") and { mod = log_mod, types = types } or false
  end
  if not _log_types then return nil end
  return _log_types.mod.formatArgs(_log_types.types, rec, { lang = function(key) return T(key) end,
    item = function(v) return itemName(v) end, station = function(v) return stationName(v) end,
    system = function(v) return systemName(v) end,
    faction = function(v)   -- meno frakcie z jazykoveho balika, neznama frakcia ostane ako id
      local k = "faction." .. tostring(v)
      local t = T(k)
      if t == k then return tostring(v) end
      return t
    end })
end

local function renderCause()
  local rec = log_state.selected and log_state.known[log_state.selected] or nil
  if rec == nil then
    setText("causeLabel", T("eventlog.selectHint"))
    return
  end
  local chain = sb2_eventlog_view.causeChain(log_state.known, rec.n)
  for i = 1, #chain.missing do   -- pricina, ktoru uz nedotiahneme (strop / neodpovedala), sa ukaze ako chybajuca
    if log_state.cause_asked[chain.missing[i]] and not log_state.unresolved[chain.missing[i]] and pending == nil then
      log_state.unresolved[chain.missing[i]] = true
    end
  end
  if log_state.cause_fetches >= MAX_CAUSE_FETCHES then
    for i = 1, #chain.missing do log_state.unresolved[chain.missing[i]] = true end
  end
  -- visiace odsadenie: zalomene riadky priciny drzia odsadenie svojej urovne (zalamuje sa tu podla metriky fontu)
  local function wrap(text, first, cont) return sb2_market_view.wrapText(text, ui.causeWrapPx, metrics, first, cont) end
  setText("causeLabel", sb2_eventlog_view.chainText(chain, T, log_state.unresolved, logFormatArgs, wrap))
  fetchNextCause(chain)
end

local function renderLog()
  widget.clearListItems("logArea.logList")
  log_state.shown = {}
  updateLogTexts()
  setText("formulaLabel", logFooter())
  local function note(text)
    setEmpty("logArea", text)
    setText("statusLabel", text)
    setText("causeLabel", "")
  end
  if log_state.hidden then return note(T("eventlog.hiddenNote")) end
  if log_state.unavailable then return note(T("eventlog.unavailable")) end
  if log_state.error_key ~= nil then return note(T(log_state.error_key)) end
  if log_state.disabled then return note(T("eventlog.disabled")) end
  if not log_state.loaded then return note(T("market.loading")) end
  local list = sb2_eventlog_view.visibleList(log_state.known, log_state.filter, log_state.show_convoys)
  for i = 1, #list do
    local f = sb2_eventlog_view.formatRecord(list[i], T, logFormatArgs)
    local item = widget.addListItem("logArea.logList")
    local base = "logArea.logList." .. item
    widget.setData(base, i)
    widget.setText(base .. ".head", f.head)
    widget.setText(base .. ".label", sb2_market_view.fitText(f.text, ui.logTextPx, metrics))
    pcall(widget.setImage, base .. ".stripe", string.format(ui.logStripeImage, f.severity))
    log_state.shown[i] = list[i].n
  end
  setEmpty("logArea", #list == 0 and T("eventlog.empty") or nil)
  setText("statusLabel", T("eventlog.status", log_state.total, #list)
    .. (log_state.show_convoys and "" or ("  |  " .. T("eventlog.convoysHiddenNote"))))
  renderCause()
end

-- Internal: Prehled bossu (jeden riadok na bossa); rovnake poznamky ako Denik pri skrytom / nedostupnom / vypnutom logu.
-- Pohlad sa stavia lazy po dokonceni zberu (onBossReply), tu sa iba zoradi a vykresli.
local function renderBosses()
  widget.clearListItems("bossArea.bossList")
  updateLogTexts()
  local function note(text)
    setEmpty("bossArea", text)
    setText("statusLabel", text)
    setText("formulaLabel", logFooter())
  end
  if log_state.hidden then return note(T("eventlog.hiddenNote")) end
  if log_state.unavailable then return note(T("eventlog.unavailable")) end
  if log_state.error_key ~= nil then return note(T(log_state.error_key)) end
  if log_state.disabled then return note(T("eventlog.disabled")) end
  if boss_state.registry_error then return note(T("bossov.registryError")) end
  if not boss_state.loaded or boss_state.view == nil then return note(T("market.loading")) end
  local view = boss_state.view
  local rows = sb2_boss_overview_view.sorted(view.rows, boss_state.sort, T)
  setEmpty("bossArea", #rows == 0 and T("bossov.registryError") or nil)
  for i = 1, #rows do
    local f = sb2_boss_overview_view.formatRow(rows[i], T, view.truncated)
    local base = "bossArea.bossList." .. widget.addListItem("bossArea.bossList")
    widget.setText(base .. ".name", f.name)
    widget.setText(base .. ".origin", f.origin)
    widget.setText(base .. ".count", f.count)
    widget.setText(base .. ".detail", f.detail)
    pcall(widget.setImage, base .. ".icon", f.icon)
  end
  local kills = tostring(view.kills)
  if view.truncated then kills = T("bossov.atLeast", kills) end
  setText("statusLabel", T("bossov.status", kills))
  setText("formulaLabel", sb2_boss_overview_view.footer(view, T))
end

safeRenderLog = function()
  local ok, err = pcall(boss_state.on and renderBosses or renderLog)
  if not ok then
    log("event log view failed: " .. tostring(err))
    setText("statusLabel", T("market.error"))
  end
end

-- Internal: nacita data aktivneho rezimu Deniku (zaznamy / Prehled bossu), ak este nie su
local function ensureModeData()
  if log_state.hidden or log_state.unavailable then return end
  if boss_state.on then
    if not boss_state.loaded then requestBossFirst() end
  elseif not log_state.loaded then
    requestLogFirst()
  end
end

requestBossFirst = function()
  if log_state.hidden then return end
  boss_state.collect, boss_state.view, boss_state.loaded = sb2_boss_overview_view.newState(), nil, false
  log_state.unavailable, log_state.error_key, log_state.disabled = false, nil, false
  if logSend("bossfirst", sb2_boss_overview_view.pageArgs(nil)) then
    setText("statusLabel", T("market.loading"))
  else
    safeRenderLog()
  end
end

-- Internal: prepinace klebiet hraca; necitatelna property = nil (neprepisuje sa)
local function gossipSettings()
  local ok, settings = pcall(function()
    return sb2_gossip_visits.loadSettings(player.getProperty(sb2_gossip_visits.SETTINGS_PROPERTY))
  end)
  if ok then return settings end
  log("cannot read " .. sb2_gossip_visits.SETTINGS_PROPERTY .. ": " .. tostring(settings))
  return nil
end

-- Internal: dokonci zber (registry + agregacia); chyba registra = jasna poznamka, nie pad
local function finishBosses()
  if boss_state.registry == nil and not boss_state.registry_error then
    local ok, reg = pcall(sb2_boss_registry.load)
    if ok then
      boss_state.registry = reg
    else
      boss_state.registry_error = true
      log("boss registry failed: " .. tostring(reg))
      return
    end
  end
  boss_state.view = sb2_boss_overview_view.build(boss_state.registry, boss_state.collect)
  boss_state.loaded = true
end

-- Odpoved na stranu zberu: dalsia strana ide hned (bez update polling), po poslednej sa postavi pohlad
onBossReply = function(kind, reply)
  local ok, parsed, key = pcall(sb2_eventlog_view.parseReply, reply)
  local more = false
  if not ok then
    log("boss overview reply invalid: " .. tostring(parsed))
    log_state.error_key = "eventlog.badReply"
  elseif parsed == nil then
    log_state.error_key = key
  elseif parsed.disabled then
    log_state.disabled = true
  else
    local added_ok, added = pcall(sb2_boss_overview_view.addPage, boss_state.collect, parsed)
    if not added_ok then
      log("boss overview page failed: " .. tostring(added))
      log_state.error_key = "eventlog.badReply"
    else
      more = added
    end
  end
  if more then
    if logSend("bossolder", sb2_boss_overview_view.pageArgs(boss_state.collect.oldest)) then return end
    more = false   -- odoslanie zlyhalo: log_state.unavailable je nastavene, vykresli sa poznamka
  end
  if log_state.error_key == nil and not log_state.disabled and not log_state.unavailable then
    local fok, ferr = pcall(finishBosses)
    if not fok then
      log("boss overview failed: " .. tostring(ferr))
      log_state.error_key = "eventlog.badReply"
    end
  end
  if current_view == "log" then safeRenderLog() end
end

onLogReply = function(kind, reply)
  local ok, parsed, key = pcall(sb2_eventlog_view.parseReply, reply)
  if not ok then
    log("event log reply invalid: " .. tostring(parsed))
    log_state.error_key = "eventlog.badReply"
  elseif parsed == nil then
    log_state.error_key = key   -- { ok=false, error=<i18n kluc> }
  else
    local merged = sb2_eventlog_view.merge(log_state.known, parsed.records)
    log_state.loaded, log_state.disabled, log_state.total = true, parsed.disabled, parsed.total
    log_state.storage = parsed.storage or log_state.storage
    if kind ~= "logcause" then
      local page = math.min(ui.logPageSize, sb2_eventlog_view.MAX_LIMIT)
      if merged.oldest ~= nil and (log_state.oldest == nil or merged.oldest < log_state.oldest) then
        log_state.oldest = merged.oldest
      end
      log_state.more = merged.count >= page and (log_state.oldest or 0) > 1
    end
  end
  if kind == "logcause" then
    local id = log_state.cause_pending
    log_state.cause_pending = nil
    if id ~= nil and log_state.known[id] == nil then log_state.unresolved[id] = true end
  end
  if current_view == "log" then safeRenderLog() end
end

updateLogTexts = function()
  local f = log_state.filter
  local function cap(name, key, active) setText(name, active and T("eventlog.filterActive", T(key)) or T(key)) end
  cap("logAll", "eventlog.filter.all", f == "all")
  cap("logMarket", "eventlog.filter.market", f == "market")
  cap("logFactions", "eventlog.filter.factions", f == "factions")
  cap("logBounty", "eventlog.filter.bounty", f == "bounty")
  setText("logConvoys", log_state.show_convoys and T("eventlog.convoysShown") or T("eventlog.convoysHidden"))
  setText("logHide", log_state.hidden and T("eventlog.hideOn") or T("eventlog.hideOff"))
  setText("logOlder", T("eventlog.older"))
  local gossip = gossipSettings()
  setText("logSummary", (gossip == nil or gossip.summary) and T("eventlog.summaryOn") or T("eventlog.summaryOff"))
  setText("logBosses", boss_state.on and T("eventlog.filterActive", T("bossov.toggle")) or T("bossov.toggle"))
  setText("logSort", T("bossov.sort." .. boss_state.sort))
  setButtonState("logAll", f == "all", ui.filterImages, ui.filterActiveImages)
  setButtonState("logMarket", f == "market", ui.filterImages, ui.filterActiveImages)
  setButtonState("logFactions", f == "factions", ui.filterImages, ui.filterActiveImages)
  setButtonState("logBounty", f == "bounty", ui.filterImages, ui.filterActiveImages)
  setButtonState("logBosses", boss_state.on, ui.filterImages, ui.filterActiveImages)
  setButtonState("logConvoys", log_state.show_convoys, ui.wideImages, ui.wideActiveImages)
  setButtonState("logHide", log_state.hidden, ui.wideImages, ui.wideActiveImages)
  pcall(widget.setVisible, "logOlder", current_view == "log" and log_state.more and not log_state.hidden
    and not log_state.unavailable and log_state.error_key == nil and not boss_state.on)
end

function logSelected()
  local selected = widget.getListSelected("logArea.logList")
  if selected == nil then return end
  local index = tonumber(widget.getData("logArea.logList." .. selected))
  local n = index and log_state.shown[index] or nil
  if n == nil then return end
  log_state.selected, log_state.cause_fetches = n, 0
  renderCause()
end

local function setLogFilter(filter)
  log_state.filter = filter
  safeRenderLog()
end
function logFilterAll() setLogFilter("all") end
function logFilterMarket() setLogFilter("market") end
function logFilterFactions() setLogFilter("factions") end
function logFilterBounty() setLogFilter("bounty") end

function logToggleConvoys()
  log_state.show_convoys = not log_state.show_convoys
  safeRenderLog()
end

-- Per-hrac skrytie: ulozene v player property, nemeni nic ostatnym v co-ope (event-log.md 11, rozhodnutie 6)
function logToggleHide()
  log_state.hidden = not log_state.hidden
  local ok, err = pcall(player.setProperty, ui.eventLogHiddenProperty, log_state.hidden)
  if not ok then log("cannot store " .. ui.eventLogHiddenProperty .. ": " .. tostring(err)) end
  if not log_state.hidden and pending == nil then ensureModeData() end
  safeRenderLog()
end

-- Per-hrac: suhrn "od poslednej navstevy" pri prichode na stanicu (docs/station-gossip.md 6.3)
function logToggleSummary()
  local settings = gossipSettings()
  if settings == nil then return end
  settings.summary = not settings.summary
  local ok, err = pcall(player.setProperty, sb2_gossip_visits.SETTINGS_PROPERTY, settings)
  if not ok then log("cannot store " .. sb2_gossip_visits.SETTINGS_PROPERTY .. ": " .. tostring(err)) end
  local on = settings.summary
  setText("logSummary", on and T("eventlog.summaryOn") or T("eventlog.summaryOff"))
end

-- Prepinac Prehled bossu v zalozke Denik; data sa dotiahnu lazy (pocas rozpracovaneho requestu az po nom)
function logToggleBosses()
  boss_state.on = not boss_state.on
  applyLogMode()
  updateLogTexts()
  safeRenderLog()
  if pending ~= nil then queued_fn = ensureModeData else ensureModeData() end
end

-- Zoradenie Prehledu bossu: pocet -> nazov -> posledne porazenie; bez noveho requestu
function bossSort()
  boss_state.sort = sb2_boss_overview_view.nextSort(boss_state.sort)
  updateLogTexts()
  if boss_state.on then safeRenderLog() end
end

function logOlder()
  if pending ~= nil or log_state.oldest == nil then return end
  if logSend("logolder", sb2_eventlog_view.olderArgs(log_state.oldest, ui.logPageSize)) then
    setText("statusLabel", T("market.loading"))
  else
    safeRenderLog()
  end
end

-- ---------------------------------------------------------------------------------------------
-- Tab row
-- ---------------------------------------------------------------------------------------------
-- Widgety zaloziek su v pane configu (sb2.viewWidgets, sb2.logRecordWidgets, sb2.logBossWidgets),
-- aby nahlad rozlozenia (tools/render_pane_preview.py) kreslil presne to iste.

-- Internal: v rezime Prehled bossu sa filtre, zoznam zaznamov a panel pricin skryju, ukaze sa bossArea + zoradenie
applyLogMode = function()
  if current_view ~= "log" then return end
  applyViewVisibility()
end

-- Internal: tlacidlo aktivnej zalozky ma svetlejsi obrazok; bez widget.setButtonImages sa aktivna
-- zalozka oznaci zatvorkami v texte (nikdy ticho bez vyznacenia)
updateTabs = function()
  for widget_name, view in pairs(ui.tabs) do
    local active = view == current_view
    local images = active and ui.tabActiveImages or ui.tabImages
    local ok = type(widget.setButtonImages) == "function" and pcall(widget.setButtonImages, widget_name, images)
    local caption = T("tabs." .. view)
    setText(widget_name, (active and not ok) and ("[" .. caption .. "]") or caption)
  end
end

applyViewVisibility = function()
  view_shown = {}
  for _, name in ipairs(ui.viewWidgets[current_view]) do view_shown[name] = true end
  if current_view == "log" then
    local off = boss_state.on and ui.logRecordWidgets or ui.logBossWidgets
    for _, name in ipairs(off) do view_shown[name] = nil end
  end
  for _, widgets in pairs(ui.viewWidgets) do
    for i = 1, #widgets do
      local name = widgets[i]
      if ui.emptyNotes[name] then refreshEmpty(name) else pcall(widget.setVisible, name, view_shown[name] == true) end
    end
  end
  widget.setVisible("seedButton", is_admin and (current_view == "market" or current_view == "factions"))
  widget.setVisible("advanceDayButton", is_admin and current_view == "market")
  widget.setVisible("conPostTest", is_admin and current_view == "contracts")
  if territory ~= nil then
    territory:hideButtons()
    if territory.on and current_view == "factions" then widget.setVisible("seedButton", false) end
  end
  if current_view == "market" and (chain.row == nil or graph.on) then widget.setVisible("chainToggle", false) end
  rep.faction = nil
  updateRepButtons()
  widget.setVisible("conHandIn", false)  -- ukaze ho az detail vybranej zakazky
  widget.setVisible("logOlder", current_view == "log" and log_state.more and not log_state.hidden and not boss_state.on)
  graph:applyView(current_view == "market")
end

-- Internal: naplni zalozku po prepnuti (cache hned, data lazy)
local function enterView()
  if current_view == "market" then
    render()
    requestBreakdown()
  elseif current_view == "factions" then
    requestFactions()
    if territory ~= nil and territory.on then territory:render(); territory:request() end
  elseif current_view == "contracts" then
    safeRenderContracts()
    requestContracts()
  elseif current_view == "almanac" then
    if almanac ~= nil then
      -- stanica terminalu je z breakdownu; bez neho (zalozka otvorena hned) ho najprv nacitaj
      if my_station_id == nil then requestBreakdown() end
      almanac:request()
    end
  elseif current_view == "sector" then
    if sector ~= nil then
      if my_station_id == nil then requestBreakdown() end
      sector:request()
    end
  elseif current_view == "convoys" then
    safeRenderConvoys()
    requestBreakdown()   -- stanica + dopad na ceny; po odpovedi (onBreakdown) nasleduje zrkadlo konvojov
  else
    safeRenderLog()
    ensureModeData()
  end
end

local function switchTab(view)
  if view == current_view then return end
  current_view = view
  applyViewVisibility()
  applyLanguage()
  if pending ~= nil then queued_fn = enterView else enterView() end   -- pocas loadu sa prepnutie odlozi
end
-- Uzemie: prepinac v zalozke Frakcie
function toggleTerritory()
  if current_view ~= "factions" or territory == nil then return end
  territory.on = not territory.on
  applyViewVisibility()
  applyLanguage()
  if territory.on then
    territory:render()
    territory:request()
  else
    safeRenderFactions()
    if fac_data == nil and pending == nil then requestCurrent() end
  end
  updateRepButtons()
end
function terrInvestA() if territory ~= nil then territory:invest(1) end end
function terrInvestB() if territory ~= nil then territory:invest(2) end end

function tabMarket() switchTab("market") end
function tabFactions() switchTab("factions") end
function tabConvoys() switchTab("convoys") end
function tabLog() switchTab("log") end
function tabContracts() switchTab("contracts") end
function tabAlmanac() switchTab("almanac") end
function tabSector() switchTab("sector") end
function secSelected() if sector ~= nil then sector:select() end end

-- Internal: prepinac radia sektorov v Denniku (player property; cita ho sb2_sector_watch hosta hraca)
-- Nenastavena property = radio.enabled_default zo sb2_sectors.config (ako sb2_sector_watch hraca)
local sector_radio_default = nil
local function sectorRadioEnabled()
  if sector_radio_default == nil then
    local cok, scfg = pcall(sb2_sector_config.load)
    sector_radio_default = not (cok and type(scfg) == "table" and scfg.radio.enabled_default == false)
    if not cok then log("sector config not loaded, radio default on: " .. tostring(scfg)) end
  end
  local ok, v = pcall(player.getProperty, sb2_sector_watch.ENABLED_PROPERTY)
  if not ok then v = nil end
  return sb2_sector_watch.enabledFrom(v, sector_radio_default)
end

local function updateSectorRadio()
  setText("sectorRadio", T(sectorRadioEnabled() and "sector.radioToggle.on" or "sector.radioToggle.off"))
end

function sectorRadioToggle()
  local ok, err = pcall(player.setProperty, sb2_sector_watch.ENABLED_PROPERTY, not sectorRadioEnabled())
  if not ok then log("sector radio toggle failed: " .. tostring(err)) end
  updateSectorRadio()
end

-- Vyhlad: vyber riadku a filtre
function almSelected() if almanac ~= nil then almanac:select() end end
local function almFilter(filter)
  if almanac == nil then return end
  almanac:setFilter(filter)
  for widget_name, f in pairs(ui.almanacButtons) do
    setButtonState(widget_name, f == filter, ui.catImages, ui.catActiveImages)
  end
end
function almAll() almFilter("all") end
function almPrices() almFilter("prices") end
function almConvoys() almFilter("convoys") end
function almSupply() almFilter("supply") end
function almPolitics() almFilter("politics") end

-- Firma (docs/trading-company.md 11): samostatny panel, zalozky terminalu sa nemenia
function openCompany()
  local ok, err = pcall(function()
    if type(player.interact) ~= "function" then error("player.interact is not available on this engine") end
    player.interact("ScriptPane", root.assetJson("/interface/scripted/sb2_company/sb2_company_pane.config"), player.id())
  end)
  if not ok then log("cannot open the company panel: " .. tostring(err)) end
end

-- Utok na stanicu (docs/station-assault.md 7.1): samostatny panel s kartou utoku a okupaciami
function openAssault()
  local ok, err = pcall(function()
    local cfg = root.assetJson("/interface/scripted/sb2_assault/sb2_assault_pane.config")
    cfg.sb2StationId = my_station_id
    if type(player.interact) ~= "function" then error("player.interact is not available on this engine") end
    player.interact("ScriptPane", cfg, player.id())
  end)
  if not ok then log("cannot open the assault panel: " .. tostring(err)) end
end

-- Colnica (docs/smuggling.md 11.1): samostatny panel, aby sa zalozky terminalu nemenili
function openCustoms()
  local ok, err = pcall(function()
    local cfg = root.assetJson("/interface/scripted/sb2_customs_info/sb2_customs_info.config")
    cfg.sb2StationId = my_station_id
    if type(player.interact) ~= "function" then error("player.interact is not available on this engine") end
    player.interact("ScriptPane", cfg, player.id())
  end)
  if not ok then log("cannot open the customs panel: " .. tostring(err)) end
end

-- ---------------------------------------------------------------------------------------------
-- Zalozka ZAKAZKY: nastenka (`sb2.universe.jobs`, sb2_job_panel; zmluvy docs/delivery-contracts.md 4)
-- ---------------------------------------------------------------------------------------------
-- Internal: request na universe host; false = bez universe API
local function sendContracts(kind, msg, args)
  local ok, promise = false, nil
  if type(universe) == "table" and type(universe.sendServerUniverseMessage) == "function" then
    ok, promise = pcall(universe.sendServerUniverseMessage, msg, args)
  end
  if not ok or promise == nil then return false end
  pending, pending_kind = promise, kind
  return true
end

requestContracts = function() contracts.panel:request() end

safeRenderContracts = function() contracts.panel:render() end

function conSelected() contracts.panel:select() end

function conHandIn() contracts.panel:handIn() end

function conFilter() contracts.panel:cycleFilter() end

function conPostTest()
  if pending ~= nil then return end
  local uuids = {}
  pcall(function() uuids[1] = player.uniqueId() end)
  if sendContracts("contractpost", sb2_host_protocol.UMSG.contractPost, { uuids = uuids, station_id = my_station_id }) then
    setText("statusLabel", T("market.loading"))
  else
    setText("statusLabel", T("contract.error.unavailable"))
  end
end

-- Internal: krok nastenky (vlastne promisy, nezavisle od `pending`); prva znama stanica = hrac videl jej ceny
local function stepContracts(dt)
  if not contracts.visited and my_station_id ~= nil then
    contracts.visited = true
    contracts.panel:request()
  end
  contracts.panel:step(dt)
end

function init()
  sb2_fu_check.assertPresent() -- tvrda zavislost na FU, viz sb2_fu_check.lua
  ui = config.getParameter("sb2")
  sb2_util.require(type(ui) == "table", "sb2_market_pane: missing 'sb2' section in pane config")
  T = sb2_i18n.t
  MSG = sb2_host_protocol.MSG
  metrics = sb2_market_view.newMetrics(ui.textMetrics)
  sb2_i18n.load(nil)   -- player property sb2_language -> default z sb2_i18n.config
  item_catalog = sb2_contract_panel.newItemCatalog(ui, log)
  graph = sb2_price_graph_panel.new({ T = T, ui = ui, metrics = metrics, log = log,
    canvas = function() return widget.bindCanvas("priceGraph") end,
    set_visible = function(name, on) pcall(widget.setVisible, name, on) end,
    send = function(args)
      if type(universe) ~= "table" or type(universe.sendServerUniverseMessage) ~= "function" then return nil end
      return universe.sendServerUniverseMessage(ui.eventLogMessage, args)
    end,
    faction_name = function(id) return faction_labels[id] or tostring(id) end })
  applyLanguage()

  pcall(function() is_admin = player.isAdmin() end)
  pcall(widget.setVisible, "seedButton", is_admin)
  pcall(widget.setVisible, "advanceDayButton", is_admin)
  local pok, hidden = pcall(player.getProperty, ui.eventLogHiddenProperty, false)
  log_state.hidden = pok and hidden == true
  setEmpty("scrollArea", T("market.loading"))   -- trh este nema riadky: poznamka namiesto prazdneho listu
  applyViewVisibility()

  local cok, cres = pcall(function()
    return sb2_contract_client.new(sb2_contract_client.engineEnv(sb2_contract_config.load()))
  end)
  if not cok then log("contract hand-in disabled: " .. tostring(cres)); cres = nil end
  contracts.panel = sb2_job_panel.new(sb2_job_panel.engineEnv({ T = T, ui = ui, metrics = metrics, items = item_catalog,
    client = cres, giver = "terminal", set_text = setText, set_empty = function(text) setEmpty("conArea", text) end,
    log = log, is_active = function() return current_view == "contracts" end,
    station_id = function() return my_station_id end,
    faction_name = function(id) return faction_labels[id] or tostring(id) end }))

  territory = sb2_power_panel.new({ T = T, ui = ui, metrics = metrics, widget = widget, log = log,
    set_text = setText, set_empty = function(text) setEmpty("facArea", text) end,
    set_visible = function(name, on) pcall(widget.setVisible, name, on) end,
    send = function(kind, args)
      if type(universe) ~= "table" or type(universe.sendServerUniverseMessage) ~= "function" then return nil end
      local msg = kind == "invest" and sb2_host_protocol.UMSG.powerInvest or sb2_host_protocol.UMSG.powerStatus
      return universe.sendServerUniverseMessage(msg, args)
    end,
    station_id = function() return my_station_id end,
    uuid = ownUuid,
    player_name = function() local ok, n = pcall(world.entityName, player.id()); return ok and n or nil end,
    tier = function() local ok, v = pcall(world.threatLevel); return ok and v or nil end,
    new_id = function() return sb.makeUuid() end,
    faction_name = function(id) return faction_labels[id] or tostring(id) end,
    station_name = stationName,
    faction_color = factionColor,
    power_config = function()
      local ok, cfg = pcall(root.assetJson, "/configs/sb2_power.config")
      if not ok then log("power config unavailable: " .. tostring(cfg)) return nil end
      return cfg
    end,
    is_active = function() return current_view == "factions" end })

  almanac = sb2_almanac_panel.new({ T = T, ui = ui, metrics = metrics, widget = widget, log = log,
    set_text = setText, set_empty = function(text) setEmpty("almArea", text) end,
    send_universe = function(args)
      if type(universe) ~= "table" or type(universe.sendServerUniverseMessage) ~= "function" then return nil end
      local ok, promise = pcall(universe.sendServerUniverseMessage, sb2_host_protocol.UMSG.almanac, args)
      return ok and promise or nil
    end,
    send_object = function() return world.sendEntityMessage(pane.sourceEntity(), "sb2_market.getForecastInputs") end,
    station_id = function() return my_station_id end,
    item_name = itemName, station_name = stationName,
    faction_name = function(id) return faction_labels[id] or T("almanac.faction.neutral") end,
    is_active = function() return current_view == "almanac" end,
    set_fast = function(on)
      if type(script) == "table" and script.setUpdateDelta then
        script.setUpdateDelta(on and 1 or config.getParameter("scriptDelta", 5))
      end
    end })

  sector = sb2_sector_panel.new({ T = T, ui = ui, metrics = metrics, widget = widget, log = log,
    set_text = setText, set_empty = function(text) setEmpty("secArea", text) end,
    send = function(args)
      if type(universe) ~= "table" or type(universe.sendServerUniverseMessage) ~= "function" then return nil end
      local ok, promise = pcall(universe.sendServerUniverseMessage, sb2_host_protocol.UMSG.sectorInfo, args)
      return ok and promise or nil
    end,
    station_id = function() return my_station_id end,
    system_key = function()
      local coords = systemCoords()
      return coords and sb2_station.systemKey(coords) or nil
    end,
    station_name = stationName,
    is_active = function() return current_view == "sector" end })
  updateSectorRadio()

  requestBreakdown()
end

-- Internal: odpoved sb2.universe.reputation -> prekresli zalozku frakcii
local function stepReputation()
  if rep.promise == nil or not rep.promise:finished() then return end
  local p = rep.promise
  rep.promise = nil
  local reply = p:succeeded() and p:result() or nil
  if type(reply) == "table" and reply.ok == true and type(reply.entries) == "table" then
    rep.reply = reply
    if current_view == "factions" and fac_data ~= nil then safeRenderFactions() end
  elseif type(reply) ~= "table" then
    log("reputation request failed: " .. tostring(p:error()))
  end
end

-- Internal: admin +-100 pre vybranu frakciu (server overi, ze je to admin)
local function repAdmin(delta)
  if not is_admin or rep.faction == nil or type(universe) ~= "table"
      or type(universe.sendServerUniverseMessage) ~= "function" then return end
  local uuid = ownUuid()
  if uuid == nil then return end
  local name = nil
  pcall(function() name = world.entityName(player.id()) end)
  local ok, promise = pcall(universe.sendServerUniverseMessage, sb2_host_protocol.UMSG.repAdmin,
    { v = 1, uuid = uuid, uuids = { uuid }, name = name, faction = rep.faction, delta = delta })
  if ok and promise ~= nil then requestReputation() end
end
function repPlus() repAdmin(100) end
function repMinus() repAdmin(-100) end

function update(dt)
  stepContracts(dt)
  graph:step()
  stepReputation()
  if territory ~= nil then territory:step() end
  if almanac ~= nil then almanac:step(dt) end
  if sector ~= nil then sector:step() end
  if pending == nil then
    if queued_fn ~= nil then
      local fn = queued_fn
      queued_fn = nil
      fn()
      return
    end
    if auto_refresh_in ~= nil then
      auto_refresh_in = auto_refresh_in - dt
      if auto_refresh_in <= 0 then
        auto_refresh_in, auto_refresh_left = nil, auto_refresh_left - 1
        requestCurrent()
      end
    end
    return
  end
  if not pending:finished() then return end
  local promise, kind = pending, pending_kind
  pending, pending_kind = nil, nil
  if not promise:succeeded() then
    if kind == "contractpost" then
      log("contract request failed: " .. tostring(promise:error()))
      setText("statusLabel", T("contract.error.unavailable"))
      return
    elseif kind == "convmirror" then
      convoy_mirror, convoy_checked = nil, true   -- host nema zrkadlo (vanilla / stary engine)
      log("convoy mirror request failed: " .. tostring(promise:error()))
      if current_view == "convoys" then safeRenderConvoys() end
      return
    elseif kind == "logfirst" or kind == "logolder" or kind == "bossfirst" or kind == "bossolder" then
      -- sprava nie je obsluzena (denik nie je nainstalovany / vanilla S-B cesta) -> jasny stav, nie error
      log_state.unavailable = true
      log("event log request failed: " .. tostring(promise:error()))
      if current_view == "log" then safeRenderLog() end
      return
    elseif kind == "advanceday" then
      -- universe host nebezi / sprava nie je obsluzena (vanilla, S-B): jasny stav
      setText("statusLabel", T("market.advanceDayUnavailable"))
      log("advance day request failed: " .. tostring(promise:error()))
      return
    elseif kind == "logcause" then
      log_state.unresolved[log_state.cause_pending or 0] = true
      log_state.cause_pending = nil
      if current_view == "log" then safeRenderLog() end
      return
    end
    if kind == "mirrorfactions" then
      sendHost("hostfactions", MSG.factions, nil)  -- host nema zrkadlo (vanilla / stary engine)
      return
    elseif kind == "mirrorhost" then
      sendHost("register", MSG.register, register_args)
      return
    elseif kind == "register" then
      host_line = T("market.hostOff")   -- host skript nebezi (patch player.config nenacitany?)
      log("host register failed: " .. tostring(promise:error()))
      if current_view == "market" then render() end
      return
    elseif kind == "hostfactions" then
      -- host neodpoveda: pokracuj objektom (demo)
      pending = world.sendEntityMessage(pane.sourceEntity(), "sb2_market.getFactions")
      pending_kind = "factions"
      return
    end
    setText("statusLabel", T("market.error"))
    log("entity message failed: " .. tostring(promise:error()))
    return
  end
  if kind == "contractpost" then
    local r = promise:result()
    if type(r) == "table" and r.ok == true then
      requestContracts()
    else
      setText("statusLabel", T("contract.error." .. tostring(type(r) == "table" and r.reason or "unavailable")))
    end
    return
  end
  if kind == "convmirror" then
    local reply = promise:result()
    convoy_checked = true
    if type(reply) == "table" and reply.ok == true and type(reply.entries) == "table" then
      convoy_mirror = reply
    else
      convoy_mirror = nil
      log("convoy mirror not ready: " .. tostring(type(reply) == "table" and reply.reason or reply))
    end
    if current_view == "convoys" then safeRenderConvoys() end
    return
  elseif kind == "logfirst" or kind == "logolder" or kind == "logcause" then
    onLogReply(kind, promise:result())
    return
  elseif kind == "bossfirst" or kind == "bossolder" then
    onBossReply(kind, promise:result())
    return
  end
  if kind == "mirrorfactions" then
    local reply = promise:result()
    if type(reply) == "table" and reply.ok == true and type(reply.stations) == "table" and #reply.stations > 0 then
      onFactions(reply)
    else
      sendHost("hostfactions", MSG.factions, nil)  -- zrkadlo nie je pripravene: request cesta
    end
    return
  elseif kind == "mirrorhost" then
    local reply = promise:result()
    local st = type(reply) == "table" and reply.ok == true and reply.station or nil
    if type(st) == "table" and st.registered then
      host_line = st.snapshot_day ~= nil and T("market.hostLine", st.day, st.snapshot_day) or T("market.hostLineNone", st.day)
      if current_view == "market" then render() end
    end
    sendHost("register", MSG.register, register_args)
    return
  end
  if (kind == "register" or kind == "hostfactions") and rerouteToUniverse(kind, promise:result()) then return end
  if kind == "register" then
    local reply = promise:result()
    host_line = hostLineFrom(reply)
    if current_view == "market" then render() end
  elseif kind == "hostfactions" then
    local reply = promise:result()
    if type(reply) == "table" and reply.ok == true and type(reply.stations) == "table" and #reply.stations > 0 then
      onFactions(reply)
    else
      pending = world.sendEntityMessage(pane.sourceEntity(), "sb2_market.getFactions")
      pending_kind = "factions"
    end
  elseif kind == "breakdown" then
    onBreakdown(promise:result())
  elseif kind == "factions" then
    onFactions(promise:result())
  elseif kind == "advanceday" then
    local r = promise:result()
    if type(r) == "table" and r.ok == true and type(r.day) == "number" then
      local wait = 30
      pcall(function() wait = sb2_host_protocol.loadConfig().hello_interval_seconds end)
      setText("statusLabel", T("market.advancedDay", r.day_before or (r.day - 1), r.day, wait))
      -- stanica dobehne den pri dalsom doruceni (relay hraca): obnov trh raz po intervale
      auto_refresh_in, auto_refresh_left = wait + 2, math.max(auto_refresh_left, 1)
    else
      setText("statusLabel", T("market.advanceDayFailed", tostring(type(r) == "table" and (r.reason or r.error) or r)))
    end
  elseif kind == "seed" then
    local result = promise:result()
    if type(result) == "table" and result.ok then
      setText("statusLabel", T("market.seeded"))
      show_font_check = true
      requestCurrent()
    else
      setText("statusLabel", T("market.error"))
    end
  end
end

-- Internal: nastavi filter kategorie a prekresli
local function setFilter(category)
  filter_category = category
  render()
end

-- PUBLIC CALLBACKS (widget callbacks z pane configu)
function filterAll()   setFilter("all") end
function filterOre()   setFilter("ore") end
function filterFood()  setFilter("food") end
function filterFuel()  setFilter("fuel") end
function filterMetal() setFilter("refined_metal") end
function filterMed()   setFilter("medicine") end
function filterAdv()   setFilter("advanced_component") end

function toggleChanged()
  changed_only = not changed_only
  setText("changedToggle", changed_only and T("market.changedOn") or T("market.changedOff"))
  render()
end

-- Prepinac Rozpis (Trh): nasobitele ceny namiesto hlavneho dovodu, vzorec a legenda v poznamke; bez requestu
function toggleBreakdown()
  breakdown_on = not breakdown_on
  setText("breakdownToggle", breakdown_on and T("market.breakdownOn") or T("market.breakdownOff"))
  applyColumnHeaders()
  if current_view == "market" then setText("formulaLabel", marketNote()) end
  render()
end

-- Prepinac Graf (Trh): graf historie ceny vybraneho riadku namiesto dovodov (docs/price-history.md)
function toggleGraph()
  local on = graph:toggle()
  widget.setVisible("chainToggle", not on and chain.row ~= nil)
  setButtonState("graphToggle", on, ui.filterImages, ui.filterActiveImages)
end

function cycleLanguage()
  sb2_i18n.setLanguage(sb2_i18n.nextLanguage())
  applyLanguage()
  render()
  if current_view == "factions" then safeRenderFactions() end
  if current_view == "factions" and territory ~= nil and territory.on then territory:request() end  -- texty vznikaju pri odpovedi
  if current_view == "convoys" then safeRenderConvoys() end
  if current_view == "log" then safeRenderLog() end
  if current_view == "contracts" then safeRenderContracts() end
  if current_view == "almanac" and almanac ~= nil then almanac:render() end
  if current_view == "sector" and sector ~= nil then sector:render() end
  updateSectorRadio()
end

function refresh()
  if current_view == "factions" and territory ~= nil and territory.on then territory:request() return end
  if pending == nil then requestCurrent() end
end

function seedDemo()
  if pending ~= nil then return end
  pending = world.sendEntityMessage(pane.sourceEntity(), "sb2_market.seedDemo")
  pending_kind = "seed"
  setText("statusLabel", T("market.loading"))
end

-- Admin "Dalsi den" (docs/player-trade-loop.md 4.4): jeden ekonomicky den hned na universe hostovi.
-- Admin sa overuje na serveri (uuid hraca medzi pripojenymi admin klientmi), tlacidlo je iba pre adminov.
function advanceDay()
  if pending ~= nil then return end
  if type(universe) ~= "table" or type(universe.sendServerUniverseMessage) ~= "function" then
    setText("statusLabel", T("market.advanceDayUnavailable"))
    return
  end
  local uuids = {}
  pcall(function() uuids[1] = player.uniqueId() end)
  local ok, promise = pcall(universe.sendServerUniverseMessage, sb2_host_protocol.UMSG.advanceDay, { uuids = uuids })
  if not ok or promise == nil then
    log("advance day send failed: " .. tostring(promise))
    setText("statusLabel", T("market.advanceDayUnavailable"))
    return
  end
  pending, pending_kind = promise, "advanceday"
  setText("statusLabel", T("market.loading"))
end

-- Vyber riadku vo Factions: cely text + dovod do reasonLabel
function facSelected()
  if territory ~= nil and territory.on then territory:select() return end
  local selected = widget.getListSelected("facArea.facList")
  if selected == nil then return end
  local index = tonumber(widget.getData("facArea.facList." .. selected))
  local line = index and fac_lines[index] or nil
  if line == nil then return end
  rep.faction = line.faction
  updateRepButtons()
  if line.detail ~= nil then
    setText("reasonLabel", line.detail)
    return
  end
  setText("reasonLabel", line.reason and (line.text .. "\n" .. line.reason) or line.text)
end

function rowSelected()
  local selected = widget.getListSelected("scrollArea.rowList")
  if selected == nil then return end
  -- list vracia nazov polozky; index zistime porovnanim s poradim pridania
  local index = nil
  local ok = pcall(function() index = tonumber(widget.getData("scrollArea.rowList." .. selected)) end)
  if not ok or index == nil then
    -- fallback: Starbound list itemy su cislovane od 0 v poradi pridania
    index = tonumber(string.match(selected, "(%d+)$"))
    if index ~= nil then index = index + 1 end
  end
  local row = index and shown_rows[index] or nil
  if row == nil then return end
  -- detail: hlavicka (nazov, cena, zaklad, zmena) + jeden riadok na dovod, percento v stlpci vpravo zarovnane;
  -- hracsky tlak je zluceny do dovodov s menom hraca (docs/player-trade-loop.md 4.3, KI-018)
  local reasons = shown_reasons[index] or sb2_market_view.detailReasons(row, reason_labels, faction_labels, T, itemName)
  local th = T("num.thousands")
  local change = (row.base and row.base > 0) and ((row.final - row.base) / row.base * 100) or 0
  local title = T("market.detailHeader", sb2_market_view.fitText(itemName(row.item), ui.itemPx, metrics),
    sb2_market_view.formatInt(row.final, th), sb2_market_view.formatInt(row.base, th),
    sb2_market_view.colorize(sb2_market_view.formatPct(change, T, true), sb2_util.round(change), ui.colors))
  local n = ui.detailRows
  local shown = #reasons > n and (n - 1) or #reasons
  local lines = {}
  for k = 1, shown do
    local r = reasons[k]
    lines[k] = { pct = sb2_market_view.colorize(sb2_market_view.formatPct(r.delta_pct, T, true), r.delta_pct, ui.colors),
      text = sb2_market_view.fitText(r.text, ui.detailTextPx, metrics) }
  end
  if #reasons > n then lines[n] = { pct = "", text = ui.colors.flat .. T("market.moreReasons", #reasons - shown) .. "^reset;" } end
  if #reasons == 0 then lines[1] = { pct = "", text = T("market.noReasons") } end
  -- industrial chains: the toggle shows the recipe chain instead of the reasons
  local block = chainLines(row)
  local title_px = #block > 0 and ui.chainTitlePx or ui.detailTitlePx
  if chain.on and #block > 0 then
    lines = {}
    for k = 1, math.min(#block, n) do
      local b = block[k]
      lines[k] = { pct = b.pct and sb2_market_view.colorize(sb2_market_view.formatPct(b.pct, T, true),
          sb2_util.round(b.pct), ui.colors) or "",
        text = sb2_market_view.fitText(b.text, ui.detailTextPx, metrics) }
    end
  end
  chain.row = #block > 0 and index or nil
  widget.setVisible("chainToggle", #block > 0 and not graph.on)
  setText("chainToggle", chain.on and T("chain.toggleBack") or T("chain.toggle"))
  setText("reasonLabel", "")
  setDetail(sb2_market_view.fitText(title, title_px, metrics), lines)
  graph:select(row.item)
end

function toggleChain()
  if chain.row == nil then return end
  chain.on = not chain.on
  rowSelected()
end
