-- mod/interface/scripted/sb2_bounty_contracts/sb2_bounty_contracts.lua
-- ScriptPane "Frakcne zakazky" (docs/bounty-integration.md 3.3): zoznam otvorenych ponuk zo servera
-- (sb2.universe.bountyOffers) a prijatie zakazky. Arc sa stavia az pri prijati, na klientovi (BountyGenerator potrebuje `celestial`),
-- ako vo vanille v coroutine: seed = hash(offer id, event id) (rovnaky cielovy NPC pre vsetkych hracov), obtiaznost podla vanilla ranku,
-- cielovy koniec a kategorie podla druhu zakazky (sb2_bounty.config). Odmena = vanilla zaklad z assignment.config:bountyTypes x
-- rewardMultipliers.money (FU hodnoty) x reward_scale; vyplaca ju quest sb2_bounty_report (nie nastenka), bountyPoints sa nemenia.
-- Nic sa nepise do vanilla properties okrem `player.startQuest` (vanilla API) a nasho `sb2_bounty_player`.
-- Used by: sb2_bounty_board_ext (tlacidlo na nastenke)
-- Performance: jeden request pri otvoreni; generovanie arcu bezi v coroutine (resume v update), nie v ticku entity
-- Lua 5.1 striktne.
local _G = _G or _ENV

require("/scripts/sb2_util.lua")
require("/scripts/sb2_config.lua")
require("/scripts/sb2_prng.lua")
require("/scripts/sb2_i18n.lua")
require("/scripts/sb2_host_protocol.lua")
require("/scripts/sb2_bounty_config.lua")
require("/scripts/sb2_bounty_client.lua")
require("/scripts/sb2_bounty_accept.lua")

local ui = { rows = {}, promise = nil, gen = nil }
local MAX_ROWS = 6

-- Internal
local function T(key, ...) return sb2_i18n.t(key, ...) end

-- Internal
local function _status(text) widget.setText("statusLabel", text or "") end

-- Internal: riadky podla odpovede servera
local function _render()
  local offers = ui.rows
  for i = 1, MAX_ROWS do
    local o = offers[i]
    local vis = o ~= nil
    for _, suffix in ipairs({ "Head", "Info", "Accept" }) do widget.setVisible("row" .. i .. suffix, vis) end
    if vis then
      local kcfg = ui.bounty_cfg.contracts.kinds[o.kind]
      local fname = T("faction." .. tostring(o.faction))
      widget.setText("row" .. i .. "Head", T("bounty.pane.row_head", fname, T("event.bounty_kind." .. o.kind)))
      -- blockade_captain text nema %d (iba literal -50%), preto sa mu argument nepodava
      local effect = (o.kind == "war_raider") and T("bounty.pane.effect.war_raider", kcfg and kcfg.effects.war_days or 0)
        or T("bounty.pane.effect." .. o.kind)
      local reward = ui.rewards[o.id] or { money = 0, credits = 0 }
      local station = o.station_name or o.target_station
      widget.setText("row" .. i .. "Info", T("bounty.pane.row_info", station, ui.day or o.created_day, o.expires_day or o.created_day,
        reward.money, reward.credits) .. "\n" .. effect)
      local accepted = sb2_bounty_client.isAccepted(o.id)
      widget.setText("row" .. i .. "Accept", accepted and T("bounty.pane.accepted") or T("bounty.pane.accept"))
      widget.setButtonEnabled("row" .. i .. "Accept", not accepted and ui.gen == nil)
    end
  end
end

function init()
  sb2_i18n.load(nil)
  widget.setText("titleLabel", T("bounty.pane.title"))
  widget.setText("subtitleLabel", T("bounty.pane.subtitle"))
  local ok, cfg = pcall(sb2_bounty_config.load)
  if not ok then
    sb.logError((("[SB2_BOUNTY] pane: bounty config invalid: " .. tostring(cfg)):gsub("%%", "%%%%")))
    _status(T("bounty.error.unavailable"))
    return
  end
  ui.bounty_cfg = cfg
  sb2_bounty_client.init()
  if type(universe) ~= "table" or type(universe.sendServerUniverseMessage) ~= "function" then
    _status(T("bounty.pane.unavailable"))
    return
  end
  _status(T("bounty.pane.loading"))
  ui.promise = universe.sendServerUniverseMessage(sb2_host_protocol.UMSG.bountyOffers)
end

function update(dt)
  if ui.promise ~= nil and ui.promise:finished() then
    local p = ui.promise
    ui.promise = nil
    local r = p:succeeded() and p:result() or nil
    if type(r) == "table" and r.ok == true then
      ui.rows = r.offers
      ui.day = r.day
      local open = {}
      for _, o in ipairs(r.offers) do open[o.id] = true end
      pcall(sb2_bounty_client.pruneAccepted, open)
      ui.rewards = sb2_bounty_accept.previewRewards(r.offers, ui.bounty_cfg)
      _status(#r.offers == 0 and T("bounty.pane.empty") or "")
      _render()
    else
      _status(T("bounty.pane.unavailable"))
    end
  end
  if ui.gen ~= nil then
    local result = ui.gen:step()
    if result ~= nil then
      ui.gen = nil
      _status(T(result == "started" and "bounty.pane.started" or "bounty.pane.failed"))
      _render()
    end
  end
end

-- Internal: spustenie generovania pre riadok i
local function _accept(i)
  local offer = ui.rows[i]
  if offer == nil or ui.gen ~= nil or sb2_bounty_client.isAccepted(offer.id) then return end
  ui.gen = sb2_bounty_accept.start(offer)
  _status(T("bounty.pane.working"))
  _render()
end

-- widget callbacks (scriptWidgetCallbacks)
function sb2Accept1() _accept(1) end
function sb2Accept2() _accept(2) end
function sb2Accept3() _accept(3) end
function sb2Accept4() _accept(4) end
function sb2Accept5() _accept(5) end
function sb2Accept6() _accept(6) end
