-- sb2_test_terminal_server.lua
-- Server-side half of the Q1/Q2 test terminal. The pane (client) only sends an entity
-- message; the test functions run here, in the world's server context, which is where
-- the real economy will read and write world properties. On the client,
-- world.setProperty is forwarded to the server asynchronously, so an immediate
-- world.getProperty returns nil (first in-game run, 2026-12-12: every size "failed").
-- Used by: sb2_test_terminal.object ("scripts")
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011)

local MODULES = {
  sb2TestWorldProperty = "/scripts/sb2_test_world_property.lua",
  sb2TestAtomicWrite = "/scripts/sb2_test_atomic_write.lua",
  sb2TestModStorage = "/scripts/sb2_test_mod_storage.lua",
}

local function run(tbl_name, fn_name)
  local path = MODULES[tbl_name]
  if not path then
    sb.logInfo("[SB2_TERMINAL] server: unknown test table '" .. tostring(tbl_name) .. "'")
    return "FAIL"
  end
  if _G[tbl_name] == nil then
    local ok, err = pcall(require, path)
    if not ok then
      sb.logInfo("[SB2_TERMINAL] server: require failed for '" .. path .. "': " .. tostring(err))
      return "FAIL"
    end
  end
  local tbl = _G[tbl_name]
  local fn = tbl and tbl[fn_name]
  if type(fn) ~= "function" then
    sb.logInfo("[SB2_TERMINAL] server: '" .. tbl_name .. "." .. tostring(fn_name) .. "' is not a function")
    return "FAIL"
  end
  sb.logInfo("[SB2_TERMINAL] server: running " .. tbl_name .. "." .. fn_name)
  local ok, err = pcall(fn)
  if not ok then
    sb.logInfo("[SB2_TERMINAL] server: ERROR in " .. tbl_name .. "." .. fn_name .. ": " .. tostring(err))
    return "FAIL"
  end
  return "SEE LOG"
end

function init()
  message.setHandler("sb2_test.run", function(_, _, tbl_name, fn_name)
    return run(tbl_name, fn_name)
  end)
end
