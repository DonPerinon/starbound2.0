-- mod/scripts/sb2_merchant_npc.lua
-- NPC strana merchant hooku (M6). Nacitava sa cez behavior `merchant` (patch
-- behaviors/npc/merchant.behavior pridava tento skript do "scripts"), cize vzdy v kontexte
-- NPC, ktory ma obchodnicke spravanie (vanilla aj FU obchodnici). Obali globalnu
-- `interact(args)` z /npcs/bmain.lua: ked vrati {"OpenMerchantInterface", config}, config sa
-- zdekoruje cenami ekonomiky; vsetko ostatne (recruit, quest, FU handleInteract) ide nedotknute.
-- Zaregistruje aj handlery onBuy/onSell (hracov obchod -> agent stanice, sb2_merchant_glue.engineInstallTrade).
-- FU subory sa nepatchuju: nic neprepisujeme, iba obalujeme runtime funkciu.
-- Used by: behaviors/npc/merchant.behavior (patch)
-- Performance: per otvorenie obchodnika, cache v sb2_merchant_glue
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_merchant_hook = sb2_load("sb2_merchant_hook")
local sb2_merchant_glue = sb2_load("sb2_merchant_glue")

local sb2_merchant_npc = {}

-- Internal: je tento NPC typ vynaty z hooku? (config npc.exclude_types)
local function excluded(provider)
  local cfg = provider.env.cfg
  if not cfg.npc.enabled then return true end
  local ok, npc_type = pcall(npc.npcType)
  return ok and sb2_merchant_hook.isExcluded(cfg.npc.exclude_types, npc_type)
end

-- Public API (stable)
-- Nainstaluje obal okolo globalnej interact(); idempotentne (require sa vykona raz na kontext).
function sb2_merchant_npc.install()
  if type(interact) ~= "function" then
    if type(sb) == "table" and type(sb.logWarn) == "function" then
      sb.logWarn((("[SB2_MERCHANT] npc: global interact() not found, merchant hook not installed"):gsub("%%", "%%%%")))
    end
    return false
  end
  if sb2_merchant_npc.installed then return true end
  sb2_merchant_npc.installed = true
  -- hracov obchod -> trh stanice (docs/player-trade-loop.md 4.1); chyba iba zaloguje, obchodnik ide dalej
  local tok, terr = pcall(sb2_merchant_glue.engineInstallTrade)
  if not tok then sb.logError((("[SB2_TRADE] npc: trade handlers failed to install: " .. tostring(terr)):gsub("%%", "%%%%"))) end
  local original = interact
  function interact(args)
    local action = original(args)
    if sb2_merchant_hook.isMerchantAction(action) then
      local ok, err = pcall(function()
        local provider = sb2_merchant_glue.engineProvider()
        if provider ~= nil and not excluded(provider) then
          local source = type(args) == "table" and args.sourceId or nil
          local npc_type = nil
          pcall(function() npc_type = npc.npcType() end)
          local trading, refusal = provider:decorate(action[2], "npc", npc_type, source)
          -- reputacia: obchodnik odmietne obchodovat (docs/faction-reputation.md 6.2)
          if refusal ~= nil then action = { "ShowPopup", refusal } else action = { action[1], trading } end
        end
      end)
      if not ok then sb.logError((("[SB2_MERCHANT] npc hook failed, opening FU config: " .. tostring(err)):gsub("%%", "%%%%"))) end
    end
    return action
  end
  return true
end

sb2_merchant_npc.install()

_G["sb2_merchant_npc"] = sb2_merchant_npc
return sb2_merchant_npc
