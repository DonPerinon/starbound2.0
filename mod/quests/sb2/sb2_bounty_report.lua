-- mod/quests/sb2/sb2_bounty_report.lua
-- Posledny quest arcu frakcnej zakazky Bounty Integration (docs/bounty-integration.md 4.4). Capture quest uz nie je
-- posledny, takze vanilla `bounty.lua` nezapise `newBountyEvents` a nastenka nic nevyplati ani nezmaze; jedina vyplata je tu:
-- money + peacecredit z parametra `sb2.rewards` (spocitane pri prijati zakazky z assignment.config, vanilla/FU cisla),
-- potom report do outboxu hraca (sb2_bounty_client) a hned quest.complete(). Odmena sa vyplati najviac raz (storage.paid),
-- aj ked server uz zakazku vyriesil iny hrac (v co-ope dostane plnu odmenu kazdy, efekt na galaxiu iba prvy).
-- Used by: Starbound quest system (arc zo sb2_bounty_contracts pane)
-- Performance: jednorazovo (jeden update po starte questu)
-- Lua 5.1 striktne.
local _G = _G or _ENV

require("/scripts/sb2_util.lua")
require("/scripts/sb2_config.lua")
require("/scripts/sb2_i18n.lua")
require("/scripts/sb2_bounty_client.lua")

-- Internal: sprava hracovi cez radio (pcall: nikdy nezhodi vyplatu)
local function _say(text)
  pcall(function()
    player.radioMessage({ messageId = "sb2_bounty_report", unique = false, text = text, senderName = "Peacekeeper",
      portraitImage = "/interface/chatbubbles/captain.png:<frame>" })
  end)
end

function init()
  storage.paid = storage.paid or false
end

function update(dt)
  if storage.paid then return end
  storage.paid = true  -- najprv znacka, potom vyplata: pad uprostred nikdy nevyplati dvakrat
  local params = quest.parameters().sb2
  local ok, err = pcall(function()
    sb2_util.require(type(params) == "table" and type(params.offer_id) == "string" and type(params.rewards) == "table",
      "sb2_bounty_report: quest parameter 'sb2' needs offer_id and rewards")
    local money = math.max(0, math.floor(tonumber(params.rewards.money) or 0))
    local credits = math.max(0, math.floor(tonumber(params.rewards.credits) or 0))
    if money > 0 then player.giveItem({ "money", money }) end
    if credits > 0 then player.giveItem({ "peacecredit", credits }) end
    sb2_bounty_client.init()
    local status = sb2_bounty_client.queueContract(params.offer_id, quest.questId())
    if status == nil then
      sb.logWarn((("[SB2_BOUNTY] contract " .. params.offer_id .. " paid, but the report could not be queued: " .. tostring(sb2_bounty_client.disabledReason())):gsub("%%", "%%%%")))
    end
    sb2_i18n.load(nil)
    _say(sb2_i18n.t("bounty.quest.paid", money, credits))
  end)
  if not ok then sb.logError((("[SB2_BOUNTY] contract payout failed: " .. tostring(err)):gsub("%%", "%%%%"))) end
  quest.complete()
end
