-- mod/tests/sb2_history_storage_test.lua – velky mod storage (fork F34): detekcia limitu, rezim s
-- vyuzitim od enginu, rozhodnutie o ulozisku, presun dennika z mod_history (aj s padom pri kazdom
-- zapise) a orezavanie pri zaplneni. docs/event-log.md 5.5.
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local storage = require("sb2_storage")
local elog = require("sb2_event_log")
local emit = require("sb2_event_emit")
local hs = require("sb2_history_storage")
local view = require("sb2_eventlog_view")

local MiB = 1048576
local logs = {}
local function log(m, level) logs[#logs + 1] = (level or "info") .. ": " .. m end

local function deepCopy(v)
  if type(v) ~= "table" then return v end
  local o = {}
  for k, x in pairs(v) do o[k] = deepCopy(x) end
  return o
end

-- mod storage jedneho modu; limit = nil -> engine bez F34 (upstream); fail_at = n-ty zapis "spadne"
local function newApi(limit)
  local api = { files = {}, sets = 0, gets = 0, flushes = 0, fail_at = nil }
  api.get = function(k) api.gets = api.gets + 1; return deepCopy(api.files[k]) end
  api.set = function(k, v)
    api.sets = api.sets + 1
    if api.fail_at ~= nil and api.sets >= api.fail_at then error("simulated crash") end
    api.files[k] = deepCopy(v)
  end
  api.keys = function() local o = {}; for k in pairs(api.files) do o[#o + 1] = k end; return o end
  api.flush = function() api.flushes = api.flushes + 1 end
  if limit ~= nil then
    api.limit = function() return limit end
    api.usage = function()
      local n = 0
      for k, v in pairs(api.files) do n = n + storage.estimateJsonSize(v) + #k + 4 end
      return n
    end
  end
  return api
end
local function backend(api) return storage.newModStorageBackend({ api = api, marker = false, log = log }) end

-- ---- detekcia limitu --------------------------------------------------------------------------
root = nil
local limit, has = storage.modStorageLimit()
t.check(limit == 4 * MiB and has == false, "no engine API -> 4 MiB")
root = { modStorageLimit = function() return 32 * MiB end }
limit, has = storage.modStorageLimit()
t.check(limit == 32 * MiB and has == true, "engine limit is used when the API exists")
root = { modStorageLimit = function() return "x" end }
t.expectError(function() storage.modStorageLimit() end, "modStorageLimit", "bad limit is a loud error")
root = nil

local old_u = backend(newApi()).usage()
t.check(old_u.hard == 4 * MiB and old_u.soft == 3 * MiB, "backend without the API keeps 4 MiB / 3 MiB")
local big = newApi(32 * MiB)
local bb = backend(big)
t.check(bb.usage().hard == 32 * MiB and bb.usage().soft == math.floor(32 * MiB * 0.9), "backend takes the engine limit")
big.files["sb2/universe/a"] = { s = string.rep("x", 1000) }
big.gets = 0
bb.save("b", { v = 1 })
t.check(big.gets == 0 and bb.usage().bytes == big.usage(), "engine usage mode reads no values to count usage")
bb.flush()
t.check(big.flushes == 1, "small state is still flushed at once")
big.files["sb2/universe/a"] = { s = string.rep("x", 5 * MiB) }
bb.flush()
storage.flush(storage.newUniverseBackend(bb))
t.check(big.flushes == 1, "large state: flush is left to the engine write-behind")
storage.flush(bb, true)
t.check(big.flushes == 2, "forced flush still writes")
local tight = backend(newApi(5 * MiB))
tight.save("x", { s = string.rep("x", 4 * MiB) })
tight.save("x", { s = string.rep("y", 4 * MiB) })
t.check(tight.load("x").s:sub(1, 1) == "y", "rewriting a key near the limit counts the old size")
t.expectError(function() tight.save("z", { s = string.rep("x", 2 * MiB) }) end, "would exceed", "over the engine limit: P0, nothing written")

-- ---- rozhodnutie ------------------------------------------------------------------------------
local done = { schema_version = 1, state = "done" }
local copying = { schema_version = 1, state = "copying" }
local cases = {
  { { large = false, source = "keys" }, "split", "no API: today's split" },
  { { large = false, source = "unavailable" }, "split", "no API, no history mod" },
  { { large = true, source = "keys" }, "migrate", "large + history -> migrate" },
  { { large = true, source = "empty" }, "mark", "large, fresh install" },
  { { large = true, source = "empty", had_history = true }, "split", "history lost: not marked" },
  { { large = true, source = "no_manifest" }, "split", "damaged history is not moved" },
  { { large = true, source = "unavailable" }, "mark", "large, never had history mod data" },
  { { large = true, source = "unavailable", had_history = true }, "split", "history mod removed: wait for it" },
  { { large = true, source = "keys", record = copying }, "migrate", "interrupted move is repeated" },
  { { large = true, source = "unavailable", record = copying }, "off", "interrupted move, source gone" },
  { { large = false, source = "keys", record = copying }, "split", "interrupted move, downgraded: old storage" },
  { { large = true, record = done }, "main", "moved" },
  { { large = false, record = done }, "off", "moved, then downgraded: log off, nothing rewritten" },
  { { large = true, record = { schema_version = 9, state = "done" } }, "off", "newer record" },
}
for _, c in ipairs(cases) do
  local got = hs.plan(c[1])
  t.check(got == c[2], "plan: " .. c[3] .. " (" .. tostring(got) .. ")")
end

-- ---- presun -----------------------------------------------------------------------------------
local ecfg = elog.loadConfig()
local types = elog.loadTypes()
local function newLog(b, limits, mode)
  local l = elog.new({ backend = b, types = types, cfg = ecfg, limits = limits or ecfg.own, mode = mode, log = log })
  l:open("uid00001")
  return l
end
local function fill(l, n)
  for i = 1, n do
    l:append({ t = "system.catchup_skipped", d = i, p = { from_day = i, to_day = i + 1 } })
  end
  l:flush()
end
local template = newApi()
fill(newLog(backend(template)), 180)
local function count(files, prefix)
  local n = 0
  for k in pairs(files) do if k:find(prefix, 1, true) == 1 then n = n + 1 end end
  return n
end
local src_keys = count(template.files, "sb2/universe/sb2_event_log")
t.check(src_keys == 5, "source has a manifest and 4 segments")

local function world(dst_limit)
  local src = newApi()
  src.files = deepCopy(template.files)
  local dst = newApi(dst_limit or 32 * MiB)
  dst.files["sb2/station/st_a"] = { keep = true }
  return src, dst
end
local function sameAsSource(src, dst)
  for k, v in pairs(src.files) do
    if storage.fingerprint(dst.files[k] or {}) ~= storage.fingerprint(v) then return false end
  end
  return count(dst.files, "sb2/universe/sb2_event_log") == src_keys
end

local src, dst = world()
local moved = hs.migrate(backend(src), backend(dst), log)
t.check(moved == src_keys and sameAsSource(src, dst), "all log keys are copied 1:1")
t.check(count(dst.files, "sb2/universe/history_backup__") == src_keys, "a backup of every key is kept")
t.check(dst.files["sb2/universe/history_migration"].state == "done" and dst.flushes == 1, "marked done and flushed once")
t.check(src.sets == 0, "the source is never written")
t.check(dst.files["sb2/station/st_a"].keep == true, "station data is not touched")
local sets = dst.sets
t.check(hs.migrate(backend(src), backend(dst), log) == 0 and dst.sets == sets, "second run does nothing")
local ml = newLog(backend(dst), ecfg.main, "main")
t.check(ml:isEnabled() and ml:count() == 180 and ml:get(1).d == 1 and ml:get(180).d == 180, "moved log opens with all records")

-- pad pri kazdom zapise, potom opakovanie: ziadne straty ani duplicity, zdroj nedotknuty
local total_sets = sets
local all_ok = true
for k = 1, total_sets do
  local s, d = world()
  d.fail_at = k
  local ok = pcall(hs.migrate, backend(s), backend(d), log)
  d.fail_at = nil
  local ok2 = pcall(hs.migrate, backend(s), backend(d), log)
  local l = ok2 and newLog(backend(d), ecfg.main, "main")
  all_ok = all_ok and not ok and ok2 and sameAsSource(s, d) and s.sets == 0 and l:count() == 180
    and count(d.files, "sb2/universe/history_stale__") == 0
end
t.check(all_ok and total_sets > 10, "a crash at any of the " .. total_sets .. " writes is repaired by the next run")

-- stary zdielany dennik v hlavnom storage sa odlozi, nie prepise naslepo
local s2, d2 = world()
fill(newLog(backend(d2)), 3)
local stale = storage.fingerprint(d2.files["sb2/universe/sb2_event_log__seg_1"])
hs.migrate(backend(s2), backend(d2), log)
t.check(sameAsSource(s2, d2) and storage.fingerprint(d2.files["sb2/universe/history_stale__sb2_event_log__seg_1"]) == stale,
  "a stale shared log in the main storage is backed up and replaced")

local s3, d3 = world(20 * MiB)
d3.files["sb2/station/big"] = { s = string.rep("x", 18 * MiB) }
t.expectError(function() hs.migrate(backend(s3), backend(d3), log) end, "not enough room", "no room: refused")
t.check(count(d3.files, "sb2/universe/") == 0, "refused move writes nothing")

-- ---- select -----------------------------------------------------------------------------------
local function env(src_api, dst_api, over)
  local lim = dst_api.limit and dst_api.limit() or 4 * MiB
  local e = { inner = backend(dst_api), ecfg = ecfg, limit = lim, has_api = dst_api.limit ~= nil, log = log,
    open_source = function() return src_api and backend(src_api) or nil end, source_marker = function() return nil end }
  for k, v in pairs(over or {}) do e[k] = v end
  return e
end
local s4, d4 = world()
local sel = hs.select(env(s4, d4))
t.check(sel.mode == "main" and sel.limits.hot_segments == ecfg.main.hot_segments and sel.trim() == nil
  and sameAsSource(s4, d4), "large engine storage: migrated, main mode")
local opened = false
sel = hs.select(env(nil, d4, { open_source = function() opened = true end }))
t.check(sel.mode == "main" and not opened, "after the move the old storage is not even opened")
t.expectError(function() local d = newApi(); d.files = d4.files; hs.select(env(nil, d)) end, "engine fork",
  "moved log on an engine without the API: refused, not rewritten")
local s5 = world()
local d5 = newApi()
sel = hs.select(env(s5, d5))
t.check(sel.mode == "own" and d5.sets == 0, "no API: the split stays, nothing is written")
sel = hs.select(env(nil, newApi()))
t.check(sel.mode == "shared" and sel.pressure() == false, "no API and no history mod: shared small cap")
local s6, d6 = world(8 * MiB)
t.check(hs.select(env(s6, d6)).mode == "own" and d6.sets == 0, "limit below the threshold: the split stays")
local s7, d7 = world()
d7.fail_at = 3
t.check(hs.select(env(s7, d7)).mode == "own" and s7.sets == 0, "failed move falls back to the old storage")
local d8 = newApi(16 * MiB)
sel = hs.select(env(nil, d8))
t.check(sel.mode == "main" and sel.limits.log_max_bytes == 8 * MiB and d8.files["sb2/universe/history_migration"].from == "none",
  "fresh install on the fork: main storage, marked")

-- ---- orezavanie -------------------------------------------------------------------------------
local ta = newApi(32 * MiB)
local tl = newLog(backend(ta), ecfg.main, "main")
fill(tl, 500)
local before = tl:count()
local dropped = tl:trim(10000, 2)
tl:flush()
t.check(dropped > 0 and tl:count() == before - dropped and tl:get(1) == nil and tl:get(500) ~= nil, "trim drops the oldest records")
t.check(count(ta.files, "sb2/universe/sb2_event_log__seg_") == #tl.m.segments, "trimmed segments are deleted from storage")
tl:trim(1e9, 2)
t.check(#tl.m.segments == 2 and tl:trim(1e9, 2) == 0, "trim keeps the newest segments")

local ta2 = newApi(17 * MiB)
ta2.files["sb2/station/big"] = { s = string.rep("x", math.floor(15.4 * MiB)) }
local e2 = hs.select(env(nil, ta2))
local l2 = newLog(e2.backend, e2.limits, e2.mode)
fill(l2, 400)
t.check(e2.trim() ~= nil and e2.trim() > 0, "above 90 % the selection asks for space")
local em = emit.new({ log = l2, cfg = ecfg, factions = { factions = {} }, tfcfg = { blockade_delay_days = 1 },
  trim = e2.trim, trim_keep = 2 })
l2:setDay(401)
em:flush()
local newest = l2:query({ limit = 1 })[1]
t.check(newest.t == "system.history_trimmed" and newest.p.dropped > 0 and l2:get(1) == nil, "emitter trims and notes it in the log")
local n = l2:count()
em:flush()
t.check(l2:count() <= n, "one notice per day")

-- ---- paticka ----------------------------------------------------------------------------------
local function T(key, a, b, c) return key .. " " .. tostring(a) .. "/" .. tostring(b) .. "/" .. tostring(c) end
t.check(view.storageText({ bytes = 3 * MiB, limit = 32 * MiB }, T) == "eventlog.storage 3.0/32.0/9", "footer usage text")
t.check(view.storageText(nil, T) == "", "no usage sent: empty")

t.finish()
