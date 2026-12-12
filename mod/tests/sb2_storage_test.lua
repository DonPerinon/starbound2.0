-- mod/tests/sb2_storage_test.lua – memory backend + load s migraciou a backupom (8.2)
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local storage = require("sb2_storage")
local m = require("sb2_migrations")

local b = storage.newMemoryBackend()
t.check(b.load("nothing") == nil, "missing key loads nil")
b.save("k", { schema_version = 1, x = { 1, 2 } })
local v = b.load("k")
t.check(v.x[2] == 2, "roundtrip keeps nested data")
v.x[2] = 99
t.check(b.load("k").x[2] == 2, "load returns a copy, not a reference")
t.expectError(function() b.save("k", "string") end, "must be table", "non-table save errors")

m.reset()
m.register("market_state", 1, function(s) s.schema_version = 2; s.added = true; return s end)
local key = storage.marketKey("outpost_terramart_01")
t.check(key == "sb2_market_state_outpost_terramart_01", "market key prefix")
b.save(key, { schema_version = 1, station_id = "outpost_terramart_01", day_index = 3 })

local logged = {}
local state = storage.loadState(b, key, "market_state", 2, { now = function() return "T" end, log = function(msg) logged[#logged + 1] = msg end })
t.check(state.schema_version == 2 and state.added == true, "loadState migrates to current version")
t.check(b.load(key).schema_version == 2, "migrated state written back")
t.check(b.load(key .. "_bak_v1") ~= nil and b.load(key .. "_bak_v1").schema_version == 1, "backup key holds the v1 original")
t.check(#logged == 1, "migration logged once")
t.check(storage.loadState(b, "absent", "market_state", 2) == nil, "loadState returns nil for absent key")
t.expectError(function() storage.saveState(b, "bad", { no_version = true }) end, "schema_version", "saveState refuses state without schema_version")
t.expectError(function() storage.newWorldPropertyBackend() end, "world API", "worldProperty backend errors outside world context")

-- ---------------------------------------------------------------------------
-- Sekciovany backend (vrstva K)
local function counting(inner)
  local c = { writes = {}, deletes = {} }
  local w = { name = "counting", load = inner.load, keys = inner.keys }
  w.save = function(k, v) c.writes[#c.writes + 1] = k; inner.save(k, v) end
  w.delete = function(k) c.deletes[#c.deletes + 1] = k; inner.delete(k) end
  return w, c
end
local function has(list, key)
  for i = 1, #list do if list[i] == key then return true end end
  return false
end
local layout = { key = "U", layout_version = 1, sections = { big = { "a" }, other = { "b", "c" } } }
local function state(a, b)
  return { schema_version = 1, scalar = 5, a = a or { 1, 2, 3 }, b = b or { x = 1 }, c = { "k" } }
end

t.expectError(function() storage.newSectionedBackend(b, { key = "U", layout_version = 1, sections = {} }) end, "sections", "empty layout errors")
t.expectError(function() storage.newSectionedBackend(b, { key = "U", layout_version = 1, sections = { s = { "a" }, t = { "a" } } }) end, "duplicate", "field in two sections errors")
t.expectError(function() storage.newSectionedBackend(b, { layout_version = 1, sections = { s = { "a" } } }) end, "key", "layout without key errors")

local mem = storage.newMemoryBackend()
local inner, calls = counting(mem)
local sb = storage.newSectionedBackend(inner, layout)
t.check(sb.load("U") == nil, "missing sectioned key loads nil")
sb.save("U", state())
local back = sb.load("U")
t.check(back.scalar == 5 and back.a[3] == 3 and back.b.x == 1 and back.c[1] == "k" and back.schema_version == 1, "sectioned round trip")
t.check(has(calls.writes, "U__big__g1") and has(calls.writes, "U__other__g1") and calls.writes[#calls.writes] == "U",
  "parts are written first, manifest last")
local man = mem.load("U")
t.check(man.sb2_sectioned == true and man.gen == 1 and man.core.scalar == 5 and man.core.a == nil, "manifest holds core, not section fields")
back.a[1] = 99
t.check(sb.load("U").a[1] == 1, "load returns a copy")

-- only changed sections are rewritten, old part removed after the manifest
calls.writes, calls.deletes = {}, {}
sb.save("U", state({ 1, 2, 3, 4 }))
t.check(has(calls.writes, "U__big__g2") and not has(calls.writes, "U__other__g2") and calls.writes[#calls.writes] == "U",
  "only the changed section gets a new part")
t.check(sb.lastSave.gen == 2 and sb.lastSave.written[1] == "big" and sb.lastSave.skipped[1] == "other", "lastSave reports written/skipped")
t.check(has(calls.deletes, "U__big__g1") and mem.load("U__big__g1") == nil and mem.load("U__other__g1") ~= nil, "replaced part deleted, unchanged part kept")
t.check(sb.load("U").a[4] == 4, "load after partial save sees the change")
calls.writes = {}
sb.save("U", state({ 1, 2, 3, 4 }))
t.check(#calls.writes == 1 and calls.writes[1] == "U" and sb.lastSave.gen == 3, "no section change: only the manifest is written")
-- dirty hint skips fingerprinting: section not marked dirty is trusted
calls.writes = {}
sb.saveSections("U", state({ 1, 2, 3, 4 }, { x = 2 }), { other = true })
t.check(has(calls.writes, "U__other__g4") and not has(calls.writes, "U__big__g4") and sb.load("U").b.x == 2, "dirty set selects sections")
-- scalar-only change lives in the manifest core
calls.writes = {}
local s2 = state({ 1, 2, 3, 4 }, { x = 2 }); s2.scalar = 6
sb.save("U", s2)
t.check(#calls.writes == 1 and sb.load("U").scalar == 6, "core change writes only the manifest")

-- fail-closed: missing part, tampered part, newer layout, malformed manifest
local function fresh()
  local m = storage.newMemoryBackend()
  local s = storage.newSectionedBackend(m, layout)
  s.save("U", state())
  return m, s
end
local m1, s1 = fresh()
m1.delete("U__other__g1")
t.expectError(function() s1.load("U") end, "is missing", "missing part is detected and not loaded")
local m2, s2b = fresh()
local part = m2.load("U__big__g1"); part.data.a[1] = 42; m2.save("U__big__g1", part)
t.expectError(function() s2b.load("U") end, "checksum", "tampered part is detected")
local m3, s3 = fresh()
local part3 = m3.load("U__big__g1"); part3.gen = 7; m3.save("U__big__g1", part3)
t.expectError(function() s3.load("U") end, "does not match", "part from another generation is detected")
local m4, s4 = fresh()
local man4 = m4.load("U"); man4.layout_version = 2; m4.save("U", man4)
t.expectError(function() s4.load("U") end, "newer", "newer layout refuses to load")
local m5, s5 = fresh()
local man5 = m5.load("U"); man5.sections = nil; m5.save("U", man5)
t.expectError(function() s5.load("U") end, "malformed", "malformed manifest refuses to load")
t.expectError(function() s5.save("U", state()) end, "malformed", "save refuses to overwrite a damaged manifest")

-- crash between the parts and the manifest leaves the previous consistent state
local crash_mem = storage.newMemoryBackend()
local crash_on = false
local crash = { name = "crash", load = crash_mem.load, keys = crash_mem.keys, delete = crash_mem.delete,
  save = function(k, v) if crash_on and k == "U" then error("simulated crash") end crash_mem.save(k, v) end }
local cs = storage.newSectionedBackend(crash, layout)
cs.save("U", state())
crash_on = true
t.expectError(function() cs.save("U", state({ 9, 9 })) end, "simulated crash", "crash surfaces as an error")
crash_on = false
t.check(storage.newSectionedBackend(crash_mem, layout).load("U").a[1] == 1, "after a crash the old state still loads")
cs.save("U", state({ 9, 9 }))
t.check(cs.load("U").a[1] == 9 and crash_mem.load("U__big__g2") ~= nil, "next save overwrites orphan parts and succeeds")

-- legacy single-key state is read as a whole and converted with a backup
local lmem = storage.newMemoryBackend()
lmem.save("U", state())
local ls = storage.newSectionedBackend(lmem, layout)
t.check(ls.load("U").scalar == 5 and ls.load("U").a[2] == 2, "legacy single-key state loads as a whole")
ls.save("U", state({ 7 }))
t.check(lmem.load("U_bak_layout0") ~= nil and lmem.load("U_bak_layout0").a[1] == 1, "legacy state backed up before the first sectioned save")
t.check(lmem.load("U").sb2_sectioned == true and ls.load("U").a[1] == 7, "converted to sectioned layout")

-- keys without a layout pass through; delete removes manifest and parts
ls.save("plain", { schema_version = 1, z = 1 })
t.check(lmem.load("plain").z == 1, "unlisted key passes through")
ls.delete("U")
t.check(lmem.load("U") == nil and lmem.load("U__big__g2") == nil and lmem.load("U__other__g2") == nil, "delete removes manifest and all parts")

-- loadState + migration over a sectioned backend (backup is a plain key)
m.reset()
m.register("U_type", 1, function(st) st.schema_version = 2; st.added = true; return st end)
local ms2 = storage.newMemoryBackend()
local ss = storage.newSectionedBackend(ms2, layout)
ss.save("U", state())
local mig = storage.loadState(ss, "U", "U_type", 2, {})
t.check(mig.schema_version == 2 and mig.added and ss.load("U").added == true, "loadState migrates a sectioned state and saves it back sectioned")
t.check(ms2.load("U_bak_v1") ~= nil and ms2.load("U_bak_v1").schema_version == 1, "migration backup taken")

-- universe layout shipped with the mod
local ub = storage.newUniverseBackend(storage.newMemoryBackend())
ub.save("sb2_economy_global", { schema_version = 2, world_seed = "s", known_stations = { { station_id = "A" } }, trade_flows = {},
  station_inbox = { A = { { eid = 1, day = 1 } } }, station_event_inbox = {}, clock_seconds = 12 })
local lu = ub.load("sb2_economy_global")
t.check(lu.known_stations[1].station_id == "A" and lu.station_inbox.A[1].eid == 1 and lu.clock_seconds == 12, "universe layout round trip")

m.reset()
t.finish()
