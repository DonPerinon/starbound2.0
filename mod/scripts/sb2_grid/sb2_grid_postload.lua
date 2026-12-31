-- sb2: F17 postLoad asset script of the sb2 mod
-- (_metadata: "scripts": { "postLoad": ["/scripts/sb2_grid/sb2_grid_postload.lua"] })
--
-- Appends the shim to FU /scripts/fupower.lua when, and only when, the FU
-- file is the one the shim was written for.  On a mismatch nothing changes
-- (FU code runs as is) and the log says why.  postLoad scripts have `sb`
-- and `assets` only.

local FU_PATH = "/scripts/fupower.lua"
local SHIM_PATH = "/scripts/sb2_grid/fupower_shim.lua"
local CONFIG_PATH = "/configs/sb2_grid.config"
local STATUS_PATH = "/sb2_grid_shim.status"

local function status(mode, reason)
  assets.add(STATUS_PATH, sb.printJson({ schema_version = 1, mode = mode, reason = reason }))
end

local function install()
  if not assets.exists(FU_PATH) then
    status("fu", "fupower_missing")
    sb.logWarn("[SB2] grid: %s not found, shim not installed (FU missing?)", FU_PATH)
    return
  end
  if type(sb.sha256) ~= "function" then
    status("fu", "engine_without_sha256")
    sb.logWarn("[SB2] grid: engine has no sb.sha256 (not the sb2 fork), shim not installed, FU power runs unchanged")
    return
  end
  local config = assets.json(CONFIG_PATH)
  local expected = config.fu_fupower_sha256
  local source = assets.bytes(FU_PATH)
  -- line endings differ between the FU pak and git checkouts
  local got = sb.sha256((source:gsub("\r\n", "\n")))
  if got ~= expected then
    status("fu", "fu_fupower_changed")
    sb.logError("[SB2] grid: FU fupower.lua changed (expected %s, got %s), engine grid disabled until sb2 update", tostring(expected), got)
    return
  end
  local shim = assets.bytes(SHIM_PATH)
  assets.add(FU_PATH, source .. "\n\n" .. shim .. "\n")
  status("shim", "ok")
  sb.logInfo("[SB2] grid: fupower.lua shim installed (FU %s)", got)
end

local ok, err = pcall(install)
if not ok then
  sb.logError("[SB2] grid: shim install failed, FU power runs unchanged: %s", tostring(err))
end
