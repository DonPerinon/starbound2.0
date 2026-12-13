-- sb2_test_mod_storage.lua
-- Prototype Q1d (E0): OpenStarbound mod storage (root.getModStorage / setModStorage) as the
-- optional universe backend S-D (docs/m4-decision-options.md 2.6).
-- One button ([9]) walks a three-stage flow; the stage is kept in mod storage itself:
--   stage 0 (world A): AVAILABLE, write marker, read back, size sweep, keep a 1 MB value, flush
--   stage 1 (world B, after a warp): read marker -> SCOPE
--   stage 2 (after quitting and restarting the game): read marker + 1 MB value -> RELOAD, cleanup
-- On vanilla Starbound the API does not exist: the test logs AVAILABLE: no and stops.
-- Every OSB call is behind a type(...) == "function" guard (tools/check_engine_compat.py).
-- Used by: sb2_test_terminal_server.lua (server side of the test terminal)
-- Performance: one-time, admin test only (the sweep writes up to ~4 MB once)
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011)

sb2TestModStorage = {}

local TAG = "[SB2_TEST_Q1D] "
local KEY_STAGE = "sb2_test_osb_stage"
local KEY_MARKER = "sb2_test_osb_marker"
local KEY_SWEEP = "sb2_test_osb_sweep"
local KEY_KEEP = "sb2_test_osb_keep_1mb"
local WORLD_ID_PROP = "sb2_test_world_id"
-- KB; the documented limit is 4 MiB of serialized data per mod (key + value + 4 bytes each)
local SWEEP_KB = {1, 10, 100, 512, 1024, 2048, 3072, 4000, 4090, 4200}
local KEEP_KB = 1024

local function log(msg)
  sb.logInfo(TAG .. msg)
end

local function available()
  return type(root) == "table"
    and type(root.getModStorage) == "function"
    and type(root.setModStorage) == "function"
end

-- Identity of the current world. OpenStarbound has world.id(); otherwise a generated id is
-- stored as a world property on first use (vanilla has no world.id, KI-013).
local function worldId()
  if type(world.id) == "function" then
    local ok, id = pcall(world.id)
    if ok and type(id) == "string" and id ~= "" then return id end
  end
  local id = world.getProperty(WORLD_ID_PROP)
  if type(id) ~= "string" or id == "" then
    id = "world_" .. sb.makeUuid()
    world.setProperty(WORLD_ID_PROP, id)
  end
  return id
end

local function now()
  if type(os) == "table" and type(os.time) == "function" then return os.time() end
  return -1
end

local function clock()
  if type(os) == "table" and type(os.clock) == "function" then return os.clock() end
  return -1
end

-- Deterministic payload of n bytes, so integrity is a plain string comparison.
local function payload(kb, salt)
  local unit = "0123456789abcdef" .. salt
  local n = kb * 1024
  local s = string.rep(unit, math.floor(n / #unit) + 1)
  return string.sub(s, 1, n)
end

-- The engine picks the mod from the Lua function that calls the binding directly
-- (debugInfo level 1). pcall(root.getModStorage, key) makes pcall (a C function) the
-- caller and fails with "only available to scripts loaded from assets", so every call
-- goes through a closure defined in this file.
local function get(key)
  local ok, v = pcall(function() return root.getModStorage(key) end)
  if not ok then return nil, tostring(v) end
  return v, nil
end

local function set(key, value)
  local ok, err = pcall(function() root.setModStorage(key, value) end)
  if not ok then return false, tostring(err) end
  return true, nil
end

local function flush()
  if type(root.flushModStorage) == "function" then
    local ok, err = pcall(function() root.flushModStorage() end)
    log("FLUSH: " .. (ok and "ok" or ("error " .. tostring(err))))
  else
    log("FLUSH: root.flushModStorage missing")
  end
end

local function sweep()
  local last_ok, first_fail = 0, nil
  for _, kb in ipairs(SWEEP_KB) do
    local data = payload(kb, "s")
    local okw, errw = set(KEY_SWEEP, data)
    local read, integrity = "N/A", "N/A"
    if okw then
      local got, errr = get(KEY_SWEEP)
      read = errr and ("FAIL " .. errr) or "OK"
      integrity = (got == data) and "PASS" or "FAIL"
    end
    log(string.format("%4d KB -> write: %s | read: %s | integrity: %s",
      kb, okw and "OK" or ("FAIL (" .. tostring(errw) .. ")"), read, integrity))
    if okw and integrity == "PASS" then
      last_ok = kb
    elseif not first_fail then
      first_fail = kb
    end
  end
  set(KEY_SWEEP, nil)
  if first_fail then
    log(string.format("LIMIT: between %d KB and %d KB (last ok %d KB, first fail %d KB)",
      last_ok, first_fail, last_ok, first_fail))
  else
    log(string.format("LIMIT: none found up to %d KB", last_ok))
  end
end

local function stage0()
  local wid = worldId()
  log("STAGE 0 on world " .. wid)
  local marker = {world = wid, t = now(), c = clock()}
  local okw, errw = set(KEY_MARKER, marker)
  local got = get(KEY_MARKER)
  local same = okw and type(got) == "table" and got.world == wid and got.t == marker.t
  log("WRITE: " .. (same and "PASS" or ("FAIL " .. tostring(errw))) .. " (marker world=" .. wid .. ")")
  sweep()
  local okk, errk = set(KEY_KEEP, payload(KEEP_KB, "k"))
  log("KEEP_1MB: " .. (okk and "written" or ("FAIL " .. tostring(errk))))
  set(KEY_STAGE, 1)
  flush()
  log("NEXT: warp to another world (ship or planet), place the terminal there and press [9]")
end

local function stage1()
  local wid = worldId()
  local marker = get(KEY_MARKER)
  if type(marker) ~= "table" then
    log("SCOPE: NOT_SHARED (marker missing on world " .. wid .. ")")
  elseif marker.world == wid then
    log("STAGE 1 still on world A (" .. wid .. "): warp to another world first, nothing changed")
    return
  else
    log("SCOPE: SHARED (marker from world " .. tostring(marker.world) .. " read on world " .. wid .. ")")
  end
  marker = type(marker) == "table" and marker or {}
  marker.stage1_clock = clock()
  set(KEY_MARKER, marker)
  set(KEY_STAGE, 2)
  flush()
  log("NEXT: quit the game completely, start it again, load the character, open the terminal and press [9]")
end

local function cleanup()
  local removed, failed = 0, 0
  local keys = {}
  if type(root.modStorageKeys) == "function" then
    local ok, list = pcall(function() return root.modStorageKeys() end)
    if ok and type(list) == "table" then keys = list end
  end
  for _, k in ipairs({KEY_STAGE, KEY_MARKER, KEY_SWEEP, KEY_KEEP}) do keys[#keys + 1] = k end
  local seen = {}
  for _, k in ipairs(keys) do
    if type(k) == "string" and not seen[k] and string.sub(k, 1, 9) == "sb2_test_" then
      seen[k] = true
      local ok = set(k, nil)
      if ok then removed = removed + 1 else failed = failed + 1 end
    end
  end
  flush()
  log(string.format("CLEANUP: removed=%d failed=%d", removed, failed))
end

local function stage2()
  local marker = get(KEY_MARKER)
  local keep = get(KEY_KEEP)
  local marker_ok = type(marker) == "table" and type(marker.world) == "string"
  local keep_ok = keep == payload(KEEP_KB, "k")
  local restarted = "unknown"
  if marker_ok and type(marker.stage1_clock) == "number" and marker.stage1_clock >= 0 and clock() >= 0 then
    -- os.clock is CPU time of this process: lower than before means a new process
    restarted = (clock() < marker.stage1_clock) and "yes" or "probably not"
  end
  log("RESTART_DETECTED: " .. restarted)
  log(string.format("RELOAD: %s (marker %s, 1 MB value %s)",
    (marker_ok and keep_ok) and "CONFIRMED" or "LOST",
    marker_ok and "present" or "missing", keep_ok and "intact" or "missing or changed"))
  cleanup()
  log("Q1d COMPLETE")
end

-- stable test entry point (called by the terminal server script)
function sb2TestModStorage.runQ1d()
  if not available() then
    log("AVAILABLE: no (vanilla engine, root.setModStorage missing)")
    return
  end
  log("AVAILABLE: yes")
  local stage = get(KEY_STAGE)
  if stage == 1 then
    stage1()
  elseif stage == 2 then
    stage2()
  else
    stage0()
  end
end

return sb2TestModStorage
