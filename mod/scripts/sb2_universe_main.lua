-- sb2_universe_main.lua
-- Internal: vstupny skript serveroveho universe kontextu (universe_server.config scriptContexts).
-- OpenStarbound pridava callbacky (`sb`, `universe`, `root`) az pred init, nie pocas nacitania
-- chunku, preto hooky instalujeme bezpodmienecne tu a nie podmienene v sb2_universe_host.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011)
local host = _G["sb2_universe_host"]
if host == nil then
  local ok, mod = pcall(require, "sb2_universe_host")
  if ok and type(mod) == "table" then host = mod else require("/scripts/sb2_universe_host.lua"); host = _G["sb2_universe_host"] end
end

local hooks = host.engineHooks

function init() hooks.init() end
function update(dt) hooks.update(dt) end
function uninit() hooks.uninit() end
function acceptConnection(id) hooks.acceptConnection(id) end
function doDisconnection(id) hooks.doDisconnection(id) end

-- Internal: registracia ako ostatne moduly (tools/test_no_global_G.py)
_G["sb2_universe_main"] = { hooks = hooks }
return _G["sb2_universe_main"]
