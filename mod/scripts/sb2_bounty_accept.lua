-- mod/scripts/sb2_bounty_accept.lua
-- Prijatie frakcnej zakazky na klientovi (docs/bounty-integration.md 3.3): arc cez vanilla BountyGenerator
-- (potrebuje `celestial`, preto iba ScriptPane), v coroutine; seed = hash(offer id, event id), obtiaznost podla
-- vanilla ranku, odmena = zaklad z assignment.config x FU nasobok x reward_scale, vyplaca quest sb2_bounty_report.
-- Jeden kod pre nastenku Peacekeeperov aj nastenku zakaziek (docs/quests-bosses-arenas.md, otazka 4).
-- Used by: interface/scripted/sb2_bounty_contracts, sb2_job_panel
-- Performance: cold path (klik na Prijat); step() raz za update panelu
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
local sb2_prng = sb2_load("sb2_prng")
local sb2_bounty_config = sb2_load("sb2_bounty_config")
local sb2_bounty_client = sb2_load("sb2_bounty_client")

local sb2_bounty_accept = {}
-- stepCountRange a systemCount arcu (rovnake pre obe nastenky)
sb2_bounty_accept.PANE_CONFIG = "/interface/scripted/sb2_bounty_contracts/sb2_bounty_contracts.config"

-- Internal: vanilla generator az pri prijati (nacitanie panelu ho nepotrebuje)
local function _requireGenerator()
  if type(BountyGenerator) == "table" then return end
  require("/scripts/util.lua")
  require("/scripts/vec2.lua")
  require("/scripts/bountygeneration.lua")
end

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
  _requireGenerator()
  local pane_cfg = root.assetJson(sb2_bounty_accept.PANE_CONFIG .. ":sb2")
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
  local steps = pane_cfg.stepCountRange
  generator.stepCount = { steps[1], steps[2] }
  generator.level = cfg.contracts.level_by_rank[math.min(rank, #cfg.contracts.level_by_rank)]
  generator.systemCount = pane_cfg.systemCount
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

-- Public API (stable): odhad odmien pre zobrazenie { offer_id = { money, credits } }; chyba = prazdna tabulka
function sb2_bounty_accept.previewRewards(offers, bounty_cfg)
  local out = {}
  local ok = pcall(function()
    local ranks = root.assetJson("/quests/bounty/assignment.config:bountyRanks")
    local types = root.assetJson("/quests/bounty/assignment.config:bountyTypes")
    local rank = _playerRank(ranks)
    for _, o in ipairs(offers) do
      local kcfg = bounty_cfg.contracts.kinds[o.kind]
      if kcfg ~= nil then out[o.id] = _rewards(kcfg, rank, ranks, types) end
    end
  end)
  if not ok then return {} end
  return out
end

local Job = {}
Job.__index = Job

-- Public API (stable): zacne stavat arc ponuky; volaj :step() z update, kym nevrati vysledok
function sb2_bounty_accept.start(offer)
  local self = setmetatable({ offer = offer }, Job)
  self.co = coroutine.create(function()
    self.arc = _buildArc(offer)
    return true
  end)
  return self
end

-- Public API (stable): nil = este bezi; "started" | "failed" (dovod je v logu)
function Job:step()
  local ok, done = coroutine.resume(self.co)
  if not ok then
    sb.logError((("[SB2_BOUNTY] pane: contract build failed: " .. tostring(done)):gsub("%%", "%%%%")))
    return "failed"
  end
  if done ~= true then return nil end
  local sok, serr = pcall(function()
    local ids = {}
    for i = 1, #self.arc.quests do ids[i] = self.arc.quests[i].questId end
    sb2_bounty_client.noteAccepted(self.offer.id, ids)
    player.startQuest(self.arc, player.serverUuid())
  end)
  if sok then return "started" end
  sb.logError((("[SB2_BOUNTY] pane: cannot start the contract quest: " .. tostring(serr)):gsub("%%", "%%%%")))
  return "failed"
end

_G["sb2_bounty_accept"] = sb2_bounty_accept
return sb2_bounty_accept
