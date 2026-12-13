-- mod_history/scripts/sb2_history_store.lua
-- Vlastne mod storage pre Galaxy Event Log (docs/event-log.md 5, rozhodnutie autora 2026-12-13):
-- OpenStarbound pocita limit 4 MiB podla modu PRIAMEHO volajuceho `root.*ModStorage`
-- (prototypes/results/q1d_osb_api.md), takze volania zo suboru v tomto samostatnom mode
-- ("starbound-2.0-history") maju vlastny 4 MiB a nezaberaju miesto staniciam hlavneho modu.
-- Tento subor MUSI ostat v mode sb2_history: bindingy sa volaju z lokalnych closures nizsie
-- (nie ako tail call, nie cez pcall(root.x)), inak by engine nasiel ineho volajuceho.
-- Subor nema ziadnu zavislost na hlavnom mode (ten ho nacita cez require a pri chybe pouzije
-- zdielane storage). Pozor: nesmie ho nacitat nic mimo universe kontextu (zapis iba na serveri).
-- Used by: sb2_universe_host (engine glue), sb2_event_log (cez backend nad api())
-- Performance: cold path (denny krok, otvorenie panelu)
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local sb2_history_store = {}

sb2_history_store.PROBE_KEY = "sb2/history_probe"

-- Internal: tenke obaly (volat priamo, nie ako tail call)
local function _get(key) local v = root.getModStorage(key); return v end
local function _set(key, value) root.setModStorage(key, value) end
local function _keys() local v = root.modStorageKeys(); return v end
local function _flush()
  if type(root.flushModStorage) == "function" then root.flushModStorage() end
end

-- Public API (stable)
-- true ak engine ma OpenStarbound mod storage API (inak vanilla: ziadne historie).
function sb2_history_store.available()
  return type(root) == "table" and type(root.getModStorage) == "function"
    and type(root.setModStorage) == "function" and type(root.modStorageKeys) == "function"
end

-- Public API (stable)
-- Rozhranie { get, set, keys, flush } pre sb2_storage.newModStorageBackend({ api = ... }).
function sb2_history_store.api()
  return { get = _get, set = _set, keys = _keys, flush = _flush }
end

-- Public API (stable)
-- Overi, ze toto storage je naozaj ODDELENE od storage hlavneho modu: zapise probe kluc tu a
-- pozrie, ci ho vidi `other_keys()` (closure z hlavneho modu, vracia kluce jeho storage).
-- Vrati true (oddelene), false (spolocny kontajner: engine nepocita podla modu) alebo
-- false + dovod pri chybe. Probe kluc po sebe vzdy upratuje.
function sb2_history_store.probeSeparate(other_keys)
  if type(other_keys) ~= "function" then return false, "other_keys function required" end
  if not sb2_history_store.available() then return false, "mod storage API not available" end
  local key = sb2_history_store.PROBE_KEY
  local wok, werr = pcall(function() _set(key, { schema_version = 1, probe = true }) end)
  if not wok then return false, "probe write failed: " .. tostring(werr) end
  local seen_here, seen_there = false, false
  local ok, err = pcall(function()
    for _, k in ipairs(_keys() or {}) do if k == key then seen_here = true end end
    for _, k in ipairs(other_keys() or {}) do if k == key then seen_there = true end end
  end)
  pcall(function() _set(key, nil) end)  -- uprataj (v spolocnom kontajneri je to ten isty kluc)
  if not ok then return false, "probe read failed: " .. tostring(err) end
  if not seen_here then return false, "probe key not readable back from the history storage" end
  return not seen_there, seen_there and "same container as the main mod storage" or nil
end

_G["sb2_history_store"] = sb2_history_store
return sb2_history_store
