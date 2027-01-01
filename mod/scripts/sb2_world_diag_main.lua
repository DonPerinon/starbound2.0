-- sb2_world_diag_main.lua
-- Internal: vstupny skript world kontextu sb2_world_diag (worldserver.config scriptContexts, mod/worldserver.config.patch).
-- Zaregistruje handler spravy sb2.world.diag (/sb2 station|price|trades|probe); update posuva iba bezucu sondu /sb2 probe.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011)
local diag = _G["sb2_world_diag"]
if diag == nil then
  local ok, mod = pcall(require, "sb2_world_diag")
  if ok and type(mod) == "table" then diag = mod else require("/scripts/sb2_world_diag.lua"); diag = _G["sb2_world_diag"] end
end

function init() diag.init() end
function update(dt) diag.update(dt) end
function uninit() diag.uninit() end

-- Internal: registracia ako ostatne moduly (tools/test_no_global_G.py)
_G["sb2_world_diag_main"] = { diag = diag }
return _G["sb2_world_diag_main"]
