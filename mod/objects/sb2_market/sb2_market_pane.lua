-- objects/sb2_market/sb2_market_pane.lua
-- Klientsky ScriptPane skript terminalu sb2_market (economy-system.md 5.4).
-- Dva pohlady: "market" (rozpis cien) a "factions" (frakcny panel, data z servera ako
-- surovy stav, riadky sa stavaju lazy az pri otvoreni/obnoveni pohladu).
-- Pyta si riadky od objektu (server) cez entity message, filtruje a formatuje
-- ich cez sb2_market_view. Read-only, ziadny obchod. Vsetky texty cez sb2_i18n
-- (jazykove baliky /configs/lang/), tlacidlo langButton prepina jazyk za behu.
-- Used by: sb2_market_pane.config
-- Co-op zrkadlo (sb2_mirror): frakcny pohlad a riadok stavu hosta sa najprv pytaju lokalnej cache
-- player hosta (`sb2.host.mirror`, okamzite, bez cesty na server); ked zrkadlo nie je ok
-- (vanilla, ziadny snapshot, diera), pokracuje povodna request cesta.
-- Performance: update() iba polluje jeden RpcPromise, inak nic
-- Lua 5.1 striktne.

require("/scripts/sb2_util.lua")
require("/scripts/sb2_config.lua")
require("/scripts/sb2_market_view.lua")
require("/scripts/sb2_i18n.lua")
require("/scripts/sb2_fu_check.lua")
require("/scripts/sb2_faction_state.lua")
require("/scripts/sb2_faction_view.lua")
require("/scripts/sb2_faction_panel.lua")
require("/scripts/sb2_host_protocol.lua")

local ui = nil            -- parametre z pane configu (sekcia "sb2")
local pending = nil       -- RpcPromise cakajuci na odpoved objektu
local pending_kind = nil  -- "breakdown" | "factions" | "seed"
local all_rows = {}
local shown_rows = {}
local filter_category = "all"
local changed_only = false
local reason_labels = {}
local faction_labels = {}
local show_font_check = false
local current_view = "market"  -- "market" | "factions"
local fac_data = nil        -- posledne data z sb2_market.getFactions (alebo nil)
local fac_lines = {}        -- riadky listu z sb2_faction_panel.toLines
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

local function log(msg)
  sb.logInfo("[SB2_MARKET_PANE] " .. msg)
end

local function setText(name, text)
  local ok, err = pcall(widget.setText, name, text)
  if not ok then log("setText " .. name .. " failed: " .. tostring(err)) end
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

local function requestFactions()
  -- najprv zrkadlo (lokalna cache, okamzite); potom host (realny stav); ak nebezi alebo nema
  -- stanice, objekt (demo z Seed demo)
  pending = world.sendEntityMessage(player.id(), MSG.mirror, {})
  pending_kind = "mirrorfactions"
  setText("statusLabel", T("market.loading"))
end

local function requestCurrent()
  if current_view == "factions" then requestFactions() else requestBreakdown() end
end

-- Internal: postavi riadky frakcneho pohladu z fac_data (lazy, iba ked je pohlad otvoreny).
-- Chyba v datach = error (zachytena volajucim, zobrazi market.error + log).
local function renderFactions()
  widget.clearListItems("facArea.facList")
  fac_lines = {}
  if fac_data == nil then return end
  if fac_configs == nil then
    fac_configs = { fcfg = sb2_config.load("/configs/sb2_factions.config"), vcfg = sb2_faction_view.loadConfig() }
  end
  local r = sb2_faction_view.build(fac_data.state, fac_data.stations, fac_data.day,
    fac_configs.fcfg, fac_configs.vcfg, T)
  fac_lines = sb2_faction_panel.toLines(r, T)
  for i = 1, #fac_lines do
    local item = widget.addListItem("facArea.facList")
    widget.setData("facArea.facList." .. item, i)
    widget.setText("facArea.facList." .. item .. ".label", fac_lines[i].text)
    widget.setText("facArea.facList." .. item .. ".reason", fac_lines[i].reason or "")
  end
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
  if type(result) ~= "table" then
    setText("statusLabel", T("market.error"))
    return
  end
  if result.ok ~= true then
    fac_data = nil
    safeRenderFactions()
    if result.reason == "no_state" then
      setText("statusLabel", T("factionpanel.noState"))
    else
      setText("statusLabel", T("market.error"))
      log("factions error: " .. tostring(result.detail))
    end
    return
  end
  fac_data = { state = result.state, stations = result.stations, day = result.day }
  fac_mirror_seq = result.source == "mirror" and result.seq or nil
  safeRenderFactions()
end

-- Internal: herny nazov polozky (shortdescription, po instalacii sb2_fu_cs cesky).
-- Nazov je v jazyku hry, nie v jazyku terminalu: preklad predmetov robia patche.
local item_names = {}
local function itemName(item_id)
  if item_names[item_id] == nil then
    local ok, cfg = pcall(root.itemConfig, item_id)
    local raw = ok and type(cfg) == "table" and type(cfg.config) == "table" and cfg.config.shortdescription or nil
    item_names[item_id] = sb2_market_view.cleanName(raw, item_id)
  end
  return item_names[item_id]
end

local function render()
  shown_rows = sb2_market_view.filterRows(all_rows, filter_category, changed_only)
  widget.clearListItems("scrollArea.rowList")
  for i = 1, #shown_rows do
    local item = widget.addListItem("scrollArea.rowList")
    widget.setText("scrollArea.rowList." .. item .. ".label",
      sb2_market_view.formatRow(shown_rows[i], ui.rowFormat, ui.itemWidth, itemName(shown_rows[i].item)))
  end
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

local function onBreakdown(result)
  if type(result) ~= "table" then
    setText("statusLabel", T("market.error"))
    return
  end
  if result.ok ~= true then
    all_rows = {}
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
  auto_refresh_in = nil
  render()
  if not register_sent then registerWithHost(result.station_id, result.info) end
  -- generovane id sveta (world_<uuid>) je dlhe a zalomilo riadok cez tlacidla; staci zaciatok
  local shown_id = tostring(result.station_id)
  if #shown_id > 16 then shown_id = shown_id:sub(1, 14) .. ".." end
  local status = T("market.stationDay", shown_id, result.day_index, result.last_recompute_day, #all_rows)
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

-- Internal: nastavi vsetky staticke texty podla aktivneho jazyka
local function applyLanguage()
  reason_labels = sb2_i18n.section("reason")
  faction_labels = sb2_i18n.section("faction")
  local cols = {}
  for i = 1, 8 do cols[i] = T(ui.columnKeys[i]) end
  setText("headerLabel", string.format(ui.headerFormat,
    cols[1], cols[2], cols[3], cols[4], cols[5], cols[6], cols[7], cols[8]))
  setText("formulaLabel", ui.formulaText)
  setText("changedToggle", changed_only and T("market.changedOn") or T("market.changedOff"))
  setText("refreshButton", T("market.refresh"))
  setText("seedButton", T("market.seedDemo"))
  setText("viewButton", current_view == "factions" and T("market.viewMarket") or T("market.viewFactions"))
  setText("langButton", T("market.language", string.upper(sb2_i18n.getLanguage())))
  for widget_name, category in pairs(ui.categoryButtons) do
    setText(widget_name, T("market.cat." .. category))
  end
end

function init()
  sb2_fu_check.assertPresent() -- tvrda zavislost na FU, viz sb2_fu_check.lua
  ui = config.getParameter("sb2")
  sb2_util.require(type(ui) == "table", "sb2_market_pane: missing 'sb2' section in pane config")
  T = sb2_i18n.t
  MSG = sb2_host_protocol.MSG
  sb2_i18n.load(nil)   -- player property sb2_language -> default z sb2_i18n.config
  applyLanguage()

  local is_admin = false
  pcall(function() is_admin = player.isAdmin() end)
  pcall(widget.setVisible, "seedButton", is_admin)

  requestBreakdown()
end

function update(dt)
  if pending == nil then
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

function cycleLanguage()
  sb2_i18n.setLanguage(sb2_i18n.nextLanguage())
  applyLanguage()
  render()
  if current_view == "factions" then safeRenderFactions() end
end

function refresh()
  if pending == nil then requestCurrent() end
end

function seedDemo()
  if pending ~= nil then return end
  pending = world.sendEntityMessage(pane.sourceEntity(), "sb2_market.seedDemo")
  pending_kind = "seed"
  setText("statusLabel", T("market.loading"))
end

-- Internal: prepne viditelnost widgetov podla pohladu
local function applyViewVisibility()
  local market = current_view == "market"
  for widget_name in pairs(ui.categoryButtons) do widget.setVisible(widget_name, market) end
  for _, widget_name in ipairs({ "changedToggle", "headerLabel", "formulaLabel", "scrollArea" }) do
    widget.setVisible(widget_name, market)
  end
  widget.setVisible("facArea", not market)
end

function toggleView()
  if pending ~= nil then return end
  current_view = current_view == "market" and "factions" or "market"
  applyViewVisibility()
  applyLanguage()
  if current_view == "factions" then
    requestFactions()   -- lazy: data aj riadky az teraz
  else
    render()
    requestBreakdown()
  end
end

-- Vyber riadku vo Factions: cely text + dovod do reasonLabel
function facSelected()
  local selected = widget.getListSelected("facArea.facList")
  if selected == nil then return end
  local index = tonumber(widget.getData("facArea.facList." .. selected))
  local line = index and fac_lines[index] or nil
  if line == nil then return end
  setText("reasonLabel", line.reason and (line.text .. "  |  " .. line.reason) or line.text)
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
  local lines = sb2_market_view.reasonLines(row.top_reasons, reason_labels, ui.reasonFormat, faction_labels, T)
  if #lines == 0 then
    setText("reasonLabel", row.item .. ": " .. T("market.noReasons"))
  else
    setText("reasonLabel", row.item .. ": " .. table.concat(lines, "  |  "))
  end
end
