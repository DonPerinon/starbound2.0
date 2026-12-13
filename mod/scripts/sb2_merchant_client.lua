-- mod/scripts/sb2_merchant_client.lua
-- Klientska strana merchant hooku (M6): generic script kontext hraca (player.config patch).
-- Server (NPC / objekt obchodnika) nepozna jazyk hraca, preto sa ho pyta entity spravou
-- "sb2.merchant.language"; odpoved je kod jazyka z sb2_i18n (player property sb2_language).
-- Used by: sb2_merchant_glue (world.sendEntityMessage)
-- Performance: event-driven (jedna sprava per otvorenie obchodnika)
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_i18n = sb2_load("sb2_i18n")

local sb2_merchant_client = {}

-- Engine callback
function init()
  if type(message) ~= "table" or type(message.setHandler) ~= "function" then return end
  message.setHandler("sb2.merchant.language", function()
    local ok, lang = pcall(function()
      sb2_i18n.load(nil)
      return sb2_i18n.getLanguage()
    end)
    if ok then return lang end
    return nil
  end)
end

_G["sb2_merchant_client"] = sb2_merchant_client
return sb2_merchant_client
