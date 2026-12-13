-- sb2_world_deaths_main.lua
-- Internal: vstupny skript world kontextu (worldserver.config scriptContexts, mod/worldserver.config.patch).
-- Engine vola globalne funkcie init/update/uninit a hook entityDeath (fork F12); bez hooku sa entityDeath nevola.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011)
local deaths = _G["sb2_world_deaths"]
if deaths == nil then
  local ok, mod = pcall(require, "sb2_world_deaths")
  if ok and type(mod) == "table" then deaths = mod else require("/scripts/sb2_world_deaths.lua"); deaths = _G["sb2_world_deaths"] end
end

function init() deaths.init() end
function update(dt) deaths.update(dt) end
function entityDeath(event) deaths.onEntityDeath(event) end

-- Internal: registracia ako ostatne moduly (tools/test_no_global_G.py)
_G["sb2_world_deaths_main"] = { deaths = deaths }
return _G["sb2_world_deaths_main"]
