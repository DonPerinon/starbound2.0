-- mod/scripts/sb2_contract_player.lua
-- Player generic script (player.config patch): dorucuje zaznamy z outboxu zmluv, ak sa panel zatvoril
-- alebo hra restartovala (docs/delivery-contracts.md 4.3). Logika je v sb2_contract_client.
-- Performance: raz za IDLE_SECONDS jedno citanie property
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_contract_config = sb2_load("sb2_contract_config")
local sb2_contract_client = sb2_load("sb2_contract_client")

local client = nil

function init()
  local ok, res = pcall(function()
    return sb2_contract_client.new(sb2_contract_client.engineEnv(sb2_contract_config.load()))
  end)
  if ok then
    client = res
    script.setUpdateDelta(30)
  else
    sb.logError((("[SB2_CONTRACTS] player watcher disabled: " .. tostring(res)):gsub("%%", "%%%%")))
  end
end

function update(dt)
  if client == nil then return end
  local ok, err = pcall(client.step, client, dt)
  if not ok then
    sb.logError((("[SB2_CONTRACTS] player watcher failed, off this session: " .. tostring(err)):gsub("%%", "%%%%")))
    client = nil
  end
end

_G["sb2_contract_player"] = { loaded = true }
return _G["sb2_contract_player"]
