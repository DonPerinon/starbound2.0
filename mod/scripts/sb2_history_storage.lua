-- mod/scripts/sb2_history_storage.lua
-- Kde byva Galaxy Event Log a jednorazovy presun z vlastneho uloziska mod_history do hlavneho mod
-- storage (engine fork F34, limit mod storage >= main.min_storage_bytes). docs/event-log.md 5.5.
-- Cisty modul: backendy a zdroj su injectovane (sb2_storage.newModStorageBackend).
-- Bezpecnost presunu:
--  * kluce dennika v zdroji (mod_history) sa NIKDY neprepisuju ani nemazu; zdroj plati, kym zaznam presunu nie je "done";
--  * pred prepisom: zaloha zdroja v hlavnom storage (BACKUP_PREFIX), zaloha pripadneho stareho
--    zdielaneho denniku (STALE_PREFIX), kazdy zapis overeny spatnym citanim;
--  * kluce sa kopiruju 1:1 (ziadne duplicity), manifest posledny, "done" az po overeni vsetkeho;
--    pad kedykolvek = opakovanie od zaciatku s rovnakym vysledkom.
-- Used by: sb2_universe_host (engine glue), testy
-- Performance: one-time / cold path (start servera)
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_util = sb2_load("sb2_util")
local sb2_storage = sb2_load("sb2_storage")

local sb2_history_storage = {}

sb2_history_storage.SCHEMA_VERSION = 1
sb2_history_storage.RECORD_KEY = "history_migration"
sb2_history_storage.BACKUP_PREFIX = "history_backup__"
sb2_history_storage.STALE_PREFIX = "history_stale__"

local MANIFEST_KEY = "sb2_event_log"

-- Public API (stable)
-- Kluce denniku (manifest, segmenty, zalohy po admin resete)
function sb2_history_storage.isLogKey(key)
  return key == MANIFEST_KEY or key:sub(1, 15) == "sb2_event_log__" or key:sub(1, 18) == "sb2_event_log_bak_"
end

-- Internal: kluce denniku v backende, manifest posledny
local function _logKeys(backend)
  local out, manifest = {}, false
  for _, k in ipairs(backend.keys()) do
    if k == MANIFEST_KEY then manifest = true
    elseif sb2_history_storage.isLogKey(k) then out[#out + 1] = k end
  end
  table.sort(out)
  if manifest then out[#out + 1] = MANIFEST_KEY end
  return out, manifest
end

-- Public API (stable)
-- Rozhodnutie bez vedlajsich ucinkov. s = { large (bool: engine ma API a limit staci), record
-- (zaznam presunu|nil), source = "keys"|"no_manifest"|"empty"|"unavailable", had_history (marker
-- mod_history) }. Vrati "main" (hlavne storage, hotovo), "migrate", "mark" (hlavne storage, nie je
-- co presuvat), "split" (doterajsie spravanie) alebo "off" + dovod (denník vypnut, nic nemenit).
function sb2_history_storage.plan(s)
  local rec = s.record
  if rec ~= nil then
    if type(rec) ~= "table" or rec.schema_version ~= sb2_history_storage.SCHEMA_VERSION
      or (rec.state ~= "done" and rec.state ~= "copying") then
      return "off", "unknown history migration record (written by a newer mod version?)"
    end
    if rec.state == "done" then
      if s.large then return "main" end
      return "off", "the event log was moved to the main mod storage, which needs the sb2 engine fork "
        .. "with a large enough mod storage limit"
    end
  end
  local copying = rec ~= nil
  if s.source == "unavailable" then
    if copying then return "off", "the move of the event log was interrupted, install the mod sb2_history to finish it" end
    if not s.large or s.had_history then return "split" end
    return "mark"
  end
  if not s.large then return "split" end
  if s.source == "keys" then return "migrate" end
  -- prazdny/poskodeny zdroj s historiou: nic neoznacit, doterajsie cesty to ohlasia (fail closed)
  if s.source == "no_manifest" or s.had_history or copying then return "split" end
  return "mark"
end

-- Internal: zapis s overenim spatnym citanim
local function _copy(dst, key, value)
  dst.save(key, value)
  local back = dst.load(key)
  sb2_util.require(back ~= nil and sb2_storage.fingerprint(back) == sb2_storage.fingerprint(value),
    "history migration: read-back of '" .. key .. "' failed")
end

-- Public API (stable)
-- Presunie dennik zo `src` do `dst`. Idempotentne; chyba = error, `src` ostava nedotknuty.
-- Vrati pocet presunutych klucov.
function sb2_history_storage.migrate(src, dst, log)
  local rec = dst.load(sb2_history_storage.RECORD_KEY)
  if rec ~= nil and rec.state == "done" then return 0 end
  local keys, has_manifest = _logKeys(src)
  sb2_util.require(has_manifest, "history migration: source has no event log manifest")
  local values, bytes = {}, 0
  for _, k in ipairs(keys) do
    values[k] = src.load(k)
    sb2_util.require(values[k] ~= nil, "history migration: cannot read '" .. k .. "' from the history storage")
    bytes = bytes + sb2_storage.estimateJsonSize(values[k]) + #k + 32
  end
  local u = dst.usage()
  sb2_util.require(u.bytes + 2 * bytes <= u.hard * 0.9, "history migration: not enough room in the main mod storage ("
    .. u.bytes .. " of " .. u.hard .. " bytes used, need about " .. 2 * bytes .. ")")
  if rec == nil then
    -- denník, ktory v hlavnom storage ostal zo zdielaneho rezimu: odlozit, nez ho prepiseme
    for _, k in ipairs(_logKeys(dst)) do _copy(dst, sb2_history_storage.STALE_PREFIX .. k, dst.load(k)) end
  end
  local record = { schema_version = sb2_history_storage.SCHEMA_VERSION, state = "copying",
    from = "starbound-2.0-history", keys = #keys }
  dst.save(sb2_history_storage.RECORD_KEY, record)
  for _, k in ipairs(keys) do _copy(dst, sb2_history_storage.BACKUP_PREFIX .. k, values[k]) end
  for _, k in ipairs(_logKeys(dst)) do
    if values[k] == nil then dst.delete(k) end
  end
  for _, k in ipairs(keys) do _copy(dst, k, values[k]) end  -- manifest posledny
  record.state = "done"
  dst.save(sb2_history_storage.RECORD_KEY, record)
  dst.flush(true)  -- jediny vynuteny zapis, raz za zivot savu
  log("[SB2] event log: moved " .. #keys .. " key(s), about " .. bytes .. " bytes, from the history storage to the "
    .. "main mod storage (backup keys '" .. sb2_history_storage.BACKUP_PREFIX .. "*', the old sb2_history data is "
    .. "left untouched)", "info")
  return #keys
end

-- Internal
local function _splitSelection(env, source)
  if source ~= nil then
    env.log("[SB2_UNIVERSE] event log storage: OWN 4 MiB (mod starbound-2.0-history)", "info")
    return { backend = source, mode = "own", limits = env.ecfg.own }
  end
  env.log("[SB2_UNIVERSE] event log storage: using the main mod storage with a small cap (KI-017)", "info")
  local inner = env.inner
  return { backend = inner, mode = "shared", limits = env.ecfg.shared,
    pressure = function() local u = inner.usage(); return u.bytes > u.soft end }
end

-- Internal
local function _mainSelection(env)
  local m, inner = env.ecfg.main, env.inner
  local limits = {}
  for k, v in pairs(env.ecfg.main) do limits[k] = v end
  limits.log_max_bytes = math.min(m.log_max_bytes, math.floor(env.limit / 2))
  limits.chronicle_max_bytes = math.min(m.chronicle_max_bytes, math.floor(limits.log_max_bytes * 0.75))
  env.log("[SB2_UNIVERSE] event log storage: MAIN mod storage (limit " .. env.limit .. " bytes, log cap "
    .. limits.log_max_bytes .. ")", "info")
  return { backend = inner, mode = "main", limits = limits, trim = function()
    local u = inner.usage()
    if u.bytes <= u.hard * m.trim_above then return nil end
    return u.bytes - math.floor(u.hard * m.trim_target)
  end }
end

-- Public API (stable)
-- env = { inner = backend hlavneho storage, ecfg = sb2_event_log config, limit, has_api,
--   open_source = fn() -> backend vlastneho storage | nil, source_marker = fn() -> table|nil, log }.
-- Vrati { backend, mode, limits, pressure?, trim? } pre sb2_event_log / sb2_event_emit; error = denník
-- sa v tejto session nepouzije (ekonomika bezi dalej).
function sb2_history_storage.select(env)
  local large = env.has_api and env.limit >= env.ecfg.main.min_storage_bytes
  local record = env.inner.load(sb2_history_storage.RECORD_KEY)
  if record ~= nil and record.state == "done" then
    -- po presune sa stary subor uz ani neotvara
    local action, why = sb2_history_storage.plan({ large = large, record = record })
    sb2_util.require(action == "main", "event log: " .. tostring(why))
    return _mainSelection(env)
  end
  local source = env.open_source()
  local state = "unavailable"
  if source ~= nil then
    local ok, keys, manifest = pcall(_logKeys, source)
    if not ok then state = "empty"  -- marker zdroja: P0, ohlasi ho otvorenie denniku
    elseif #keys == 0 then state = "empty"
    elseif not manifest then state = "no_manifest"
    else state = "keys" end
  end
  local marker = env.source_marker()
  local action, why = sb2_history_storage.plan({ large = large, record = record, source = state,
    had_history = marker ~= nil and marker.had_state == true })
  if action == "migrate" then
    local ok, err = pcall(sb2_history_storage.migrate, source, env.inner, env.log)
    if ok then return _mainSelection(env) end
    env.log("[SB2_UNIVERSE] error: moving the event log failed, staying on the old storage (nothing is lost, "
      .. "it is retried on the next start): " .. tostring(err), "error")
    action = "split"
  elseif action == "mark" then
    env.inner.save(sb2_history_storage.RECORD_KEY, { schema_version = sb2_history_storage.SCHEMA_VERSION,
      state = "done", from = "none", keys = 0 })
    return _mainSelection(env)
  end
  sb2_util.require(action == "split", "event log: " .. tostring(why))
  return _splitSelection(env, source)
end

_G["sb2_history_storage"] = sb2_history_storage
return sb2_history_storage
