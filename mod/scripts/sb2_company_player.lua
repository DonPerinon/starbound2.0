-- mod/scripts/sb2_company_player.lua
-- Player generic script (player.config patch): dokonci vklady a vybery z outboxu firmy, ak sa panel zatvoril
-- alebo hra restartovala (docs/trading-company.md 4.3). Logika je v sb2_company_client.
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

local sb2_company = sb2_load("sb2_company")
local sb2_company_client = sb2_load("sb2_company_client")

local client = nil

function init()
  local ok, res = pcall(function()
    return sb2_company_client.new(sb2_company_client.engineEnv(sb2_company.loadConfig()))
  end)
  if ok then
    client = res
    script.setUpdateDelta(30)
  else
    sb.logError((("[SB2_COMPANY] player watcher disabled: " .. tostring(res)):gsub("%%", "%%%%")))
  end
end

function update(dt)
  if client == nil then return end
  local ok, err = pcall(client.step, client, dt)
  if not ok then
    sb.logError((("[SB2_COMPANY] player watcher failed, off this session: " .. tostring(err)):gsub("%%", "%%%%")))
    client = nil
  end
end

_G["sb2_company_player"] = { loaded = true }
return _G["sb2_company_player"]
