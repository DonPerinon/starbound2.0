-- mod/interface/scripted/sb2_bounty_board/sb2_bounty_board_ext.lua
-- Priklad k nastenke Peacekeeperov (docs/bounty-integration.md 2.6, 3.3): pripoji sa na koniec `scripts` vanilla
-- bountyboardgui.config (append patch, ziadny prepis). Robi dve veci:
--  1) pred vanilla `init` raz prezrie `newBountyEvents` (sb2_bounty_client.scan), takze vysledok bounty sa nestrati ani ked
--     hrac otvori nastenku skor, nez ho stihol watcher (vanilla ich spotrebuje az v coroutine v update);
--  2) tlacidlo "Frakcne zakazky (N)" otvori pane sb2_bounty_contracts (N z sb2.universe.bountyOffers).
-- Obali vanilla `init` a `update` (rovnaky vzor ako FU `bounty_asra.lua`); vanilla funkcie vola vzdy a bez zmeny.
-- Chyba v rozsireni sa iba zaloguje, nastenka funguje ako predtym.
-- Used by: interface/scripted/bountyboard/bountyboardgui.config (patch)
-- Performance: jeden request pri otvoreni nastenky; update = porovnanie
-- Lua 5.1 striktne.
local _G = _G or _ENV

require("/scripts/sb2_util.lua")
require("/scripts/sb2_config.lua")
require("/scripts/sb2_i18n.lua")
require("/scripts/sb2_host_protocol.lua")
require("/scripts/sb2_bounty_client.lua")

local sb2_orig_init, sb2_orig_update = init, update
local sb2_board = { promise = nil, done = false }

-- Internal
local function _setCaption(offers)
  local text = offers ~= nil and sb2_i18n.t("bounty.board.button", offers) or sb2_i18n.t("bounty.board.button_unknown")
  widget.setText("sb2ContractsButton", text)  -- FU pouziva rovnako widget.setText pre captiony tlacidiel
end

function init()
  local sok, serr = pcall(function()
    sb2_bounty_client.init()
    sb2_bounty_client.scan(true)
  end)
  if not sok then sb.logWarn((("[SB2_BOUNTY] board: early scan failed: " .. tostring(serr)):gsub("%%", "%%%%"))) end
  if sb2_orig_init then sb2_orig_init() end
  local ok, err = pcall(function()
    sb2_i18n.load(nil)
    _setCaption(nil)
    if type(universe) == "table" and type(universe.sendServerUniverseMessage) == "function" then
      sb2_board.promise = universe.sendServerUniverseMessage(sb2_host_protocol.UMSG.bountyOffers)
    end
  end)
  if not ok then sb.logWarn((("[SB2_BOUNTY] board: button setup failed: " .. tostring(err)):gsub("%%", "%%%%"))) end
end

function update(dt)
  if sb2_orig_update then sb2_orig_update(dt) end
  local p = sb2_board.promise
  if p ~= nil and p:finished() then
    sb2_board.promise = nil
    local ok, err = pcall(function()
      local r = p:succeeded() and p:result() or nil
      if type(r) == "table" and r.ok == true then _setCaption(#r.offers) end
    end)
    if not ok then sb.logWarn((("[SB2_BOUNTY] board: offers reply failed: " .. tostring(err)):gsub("%%", "%%%%"))) end
  end
end

-- widget callback (scriptWidgetCallbacks)
function sb2OpenContracts()
  local ok, err = pcall(function()
    -- player.interact pouziva FU (fu_bootship.lua) na otvorenie ScriptPane; overene iba tam, preto guard
    if type(player.interact) ~= "function" then error("player.interact is not available") end
    player.interact("ScriptPane", "/interface/scripted/sb2_bounty_contracts/sb2_bounty_contracts.config", pane.sourceEntity())
  end)
  if not ok then sb.logWarn((("[SB2_BOUNTY] board: cannot open the contracts pane: " .. tostring(err)):gsub("%%", "%%%%"))) end
end
