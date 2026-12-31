-- mod/scripts/sb2_merchant_object.lua
-- Objektova strana merchant hooku (M6): obchodne objekty (automaty, stanky, FU obchody) s
-- interactAction = OpenMerchantInterface. Skript sa pridava do "scripts" objektu patchom
-- (<objekt>.object.patch, generuje tools/gen_merchant_patches.py), definuje onInteraction a
-- vrati {"OpenMerchantInterface", zdekorovany config z interactData}. Ak objekt uz mal vlastny
-- onInteraction, zavola sa najprv (jeho vysledok sa dekoruje, ak je to merchant akcia).
-- Pri akejkolvek chybe vrati nil -> engine otvori povodnu interactAction s FU cenami.
-- Zaregistruje aj handlery onBuy/onSell (hracov obchod -> agent stanice, sb2_merchant_glue.engineInstallTrade).
-- Used by: patchy objektov (mod/objects/**/*.object.patch)
-- Performance: per otvorenie obchodu, cache v sb2_merchant_glue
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

local sb2_merchant_object = {}

-- Internal: povodny onInteraction objektu (ak ho nejaky skript pred nami definoval)
local previous = onInteraction

-- Internal: povodny init objektu. Engine nacita skripty PRED pridanim callbackov (`message`, `world`
-- este neexistuju, StarLuaComponents.cpp LuaBaseComponent::init), preto sa handlery onBuy/onSell
-- registruju az v init. Nase handlery idu PRED povodnym init, aby sa jeho pripadny onBuy/onSell zretazil.
local previous_init = init

-- Engine callback
function init(...)
  -- hracov obchod -> trh stanice (docs/player-trade-loop.md 4.1); chyba iba zaloguje, objekt ide dalej
  local tok, terr = pcall(sb2_merchant_glue.engineInstallTrade)
  if not tok then sb.logError((("[SB2_TRADE] object: trade handlers failed to install: " .. tostring(terr)):gsub("%%", "%%%%"))) end
  if type(previous_init) == "function" then return previous_init(...) end
end

-- Internal: config z interactData (string = cesta k JSON assetu); kopia, original sa nemeni
local function baseAction()
  if config.getParameter("interactAction") ~= sb2_merchant_hook.OPEN_ACTION then return nil end
  local data = config.getParameter("interactData")
  if type(data) == "string" then data = root.assetJson(data) end
  if type(data) ~= "table" then return nil end
  return { sb2_merchant_hook.OPEN_ACTION, data }
end

-- Engine callback
function onInteraction(args)
  local action = nil
  if type(previous) == "function" then action = previous(args) end
  if action == nil then
    local ok, base = pcall(baseAction)
    if not ok then
      sb.logError((("[SB2_MERCHANT] object: cannot read interactData, opening FU config: " .. tostring(base)):gsub("%%", "%%%%")))
      return nil
    end
    action = base
  end
  if not sb2_merchant_hook.isMerchantAction(action) then return action end
  local ok, result = pcall(function()
    local provider = sb2_merchant_glue.engineProvider()
    if provider == nil or not provider.env.cfg.objects.enabled then return nil end
    local name = nil
    if type(object) == "table" and type(object.name) == "function" then name = object.name() end
    if sb2_merchant_hook.isExcluded(provider.env.cfg.objects.exclude_names, name) then return nil end
    local source = type(args) == "table" and args.sourceId or nil
    local trading, refusal = provider:decorate(action[2], "object", name, source)
    if refusal ~= nil then return { "ShowPopup", refusal } end
    return { action[1], trading }
  end)
  if not ok then
    sb.logError((("[SB2_MERCHANT] object hook failed, opening FU config: " .. tostring(result)):gsub("%%", "%%%%")))
    return action
  end
  return result or action
end

_G["sb2_merchant_object"] = sb2_merchant_object
return sb2_merchant_object
