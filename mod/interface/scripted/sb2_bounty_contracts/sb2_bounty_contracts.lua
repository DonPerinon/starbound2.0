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

require("/scripts/util.lua")
require("/scripts/vec2.lua")
require("/scripts/bountygeneration.lua")
require("/scripts/sb2_util.lua")
require("/scripts/sb2_config.lua")
require("/scripts/sb2_prng.lua")
require("/scripts/sb2_i18n.lua")
require("/scripts/sb2_host_protocol.lua")
require("/scripts/sb2_bounty_config.lua")
require("/scripts/sb2_bounty_client.lua")

local ui = { rows = {}, promise = nil, gen = nil, busy_row = nil, shown = {} }
local MAX_ROWS = 6

-- Internal
local function T(key, ...) return sb2_i18n.t(key, ...) end

-- Internal
local function _status(text) widget.setText("statusLabel", text or "") end

-- Internal: vanilla rank hraca z bountyPoints (ako bountyboardgui.getPlayerRank)
local function _playerRank(ranks)
  local points = player.getProperty("bountyPoints") or 0
  local rank = 1
  for i, r in ipairs(ranks) do if points >= r.threshold then rank = i end end
  return rank
end

-- Internal: zjednotenie systemTypes vsetkych rankov (FU pridava dalsie typy hviezd)
local function _allSystemTypes(ranks)
  local seen, out = {}, {}
  for _, r in ipairs(ranks) do
    for _, st in ipairs(r.systemTypes or {}) do
      if not seen[st] then seen[st] = true; out[#out + 1] = st end
    end
  end
  return out
end

-- Internal: odmena zakazky z vanilla/FU configu (iba cislo, nic sa nekopiruje do modu)
local function _rewards(kcfg, rank, ranks, types)
  local bt = types[kcfg.reward_type]
  if bt == nil then error("bounty type '" .. tostring(kcfg.reward_type) .. "' is missing in assignment.config:bountyTypes") end
  local base = bt.questConfig.rewards
  local mult = ranks[rank].rewardMultipliers.money
  return { money = math.floor(base.money * mult * kcfg.reward_scale), rank = 0, credits = base.credits }
end

-- Internal: vybere koniec arcu z end_steps (deterministicky podla seedu), alebo nil = lubovolny
local function _endStep(kcfg, seed)
  if #kcfg.end_steps == 0 then return nil end
  return kcfg.end_steps[(seed % #kcfg.end_steps) + 1]
end

-- Internal: portret ciela (ako vanilla posterPortrait, bez vlastnych casti odevu); nil pri chybe
local function _portrait(target, level)
  local ok, p = pcall(function()
    return root.npcPortrait("bust", target.species, target.typeName, level, target.seed, target.parameters)
  end)
  return ok and p or nil
end

-- Internal: postavi arc zakazky (v coroutine; findAssignmentArea / celestialWrap yielduju)
local function _buildArc(offer)
  local ranks = root.assetJson("/quests/bounty/assignment.config:bountyRanks")
  local types = root.assetJson("/quests/bounty/assignment.config:bountyTypes")
  local cfg = sb2_bounty_config.load()
  local kcfg = cfg.contracts.kinds[offer.kind]
  if kcfg == nil then error("unknown contract kind '" .. tostring(offer.kind) .. "'") end
  local rank = _playerRank(ranks)
  local rewards = _rewards(kcfg, rank, ranks, types)
  local seed = sb2_prng.hash("bounty", offer.id, tostring(offer.event_id))
  local coords = offer.world_coords
  if type(coords) ~= "table" or type(coords[1]) ~= "number" or type(coords[2]) ~= "number" then
    error("offer " .. offer.id .. " has no world coordinates")
  end
  local position = { coords[1], coords[2] }
  local system_types = _allSystemTypes(ranks)
  local _, worlds = findAssignmentArea(position, system_types, sb.makeRandomSource(seed))
  local generator = BountyGenerator.new(seed, position, system_types, kcfg.categories, _endStep(kcfg, seed))
  local steps = ui.cfg.stepCountRange
  generator.stepCount = { steps[1], steps[2] }
  generator.level = cfg.contracts.level_by_rank[math.min(rank, #cfg.contracts.level_by_rank)]
  generator.systemCount = ui.cfg.systemCount
  generator.preBountyQuest = "pre_bounty"
  generator.rewards = rewards
  local gang = generateGang(seed)
  local target = generator:generateBountyNpc(gang, gang.majorColor, true)
  target.gang = target.gang or gang
  generator.targetPortrait = _portrait(target, generator.level)
  local arc = generator:generateBountyArc(target, worlds)
  if arc == nil or type(arc.quests) ~= "table" or #arc.quests == 0 then error("BountyGenerator returned no arc") end
  -- posledny quest arcu: vyplata + report (sekcia 4.4); `text` parameter brani padu kodu, co prechadza vsetky questy arcu
  arc.quests[#arc.quests + 1] = { templateId = "sb2_bounty_report", questId = sb.makeUuid(),
    parameters = { sb2 = { type = "json", offer_id = offer.id, rewards = { money = rewards.money, credits = rewards.credits } },
      text = { type = "json", tags = {} } } }
  return arc
end

-- Internal: riadky podla odpovede servera
local function _render()
  local offers = ui.rows
  for i = 1, MAX_ROWS do
    local o = offers[i]
    local vis = o ~= nil
    for _, suffix in ipairs({ "Head", "Info", "Accept" }) do widget.setVisible("row" .. i .. suffix, vis) end
    if vis then
      local cfg = ui.bounty_cfg
      local kcfg = cfg.contracts.kinds[o.kind]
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

-- Internal: odhad odmeny pre zobrazenie (vanilla zaklad x FU nasobok pre aktualny rank)
local function _previewRewards(offers)
  ui.rewards = {}
  local ok = pcall(function()
    local ranks = root.assetJson("/quests/bounty/assignment.config:bountyRanks")
    local types = root.assetJson("/quests/bounty/assignment.config:bountyTypes")
    local rank = _playerRank(ranks)
    for _, o in ipairs(offers) do
      local kcfg = ui.bounty_cfg.contracts.kinds[o.kind]
      if kcfg ~= nil then ui.rewards[o.id] = _rewards(kcfg, rank, ranks, types) end
    end
  end)
  if not ok then ui.rewards = {} end
end

function init()
  sb2_i18n.load(nil)
  widget.setText("titleLabel", T("bounty.pane.title"))
  widget.setText("subtitleLabel", T("bounty.pane.subtitle"))
  ui.cfg = config.getParameter("sb2")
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
      _previewRewards(r.offers)
      _status(#r.offers == 0 and T("bounty.pane.empty") or "")
      _render()
    else
      _status(T("bounty.pane.unavailable"))
    end
  end
  if ui.gen ~= nil then
    local ok, done, err = coroutine.resume(ui.gen.co)
    if not ok then
      sb.logError((("[SB2_BOUNTY] pane: contract build failed: " .. tostring(done)):gsub("%%", "%%%%")))
      ui.gen = nil
      _status(T("bounty.pane.failed"))
      _render()
    elseif done == true then
      local offer = ui.gen.offer
      local arc = ui.gen.arc
      ui.gen = nil
      local sok, serr = pcall(function()
        local ids = {}
        for i = 1, #arc.quests do ids[i] = arc.quests[i].questId end
        sb2_bounty_client.noteAccepted(offer.id, ids)
        player.startQuest(arc, player.serverUuid())
      end)
      if sok then _status(T("bounty.pane.started")) else
        sb.logError((("[SB2_BOUNTY] pane: cannot start the contract quest: " .. tostring(serr)):gsub("%%", "%%%%")))
        _status(T("bounty.pane.failed"))
      end
      _render()
    end
  end
end

-- Internal: spustenie generovania pre riadok i
local function _accept(i)
  local offer = ui.rows[i]
  if offer == nil or ui.gen ~= nil or sb2_bounty_client.isAccepted(offer.id) then return end
  local state = { offer = offer }
  state.co = coroutine.create(function()
    state.arc = _buildArc(offer)
    return true
  end)
  ui.gen = state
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
