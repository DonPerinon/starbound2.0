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

-- ---------------------------------------------------------------------------
-- Backend mod_storage (S-D): stub root.*ModStorage, ktory emuluje pravidlo enginu
-- "mod = priamy volajuci" (volanie cez C funkciu ako pcall zlyha)
local function js(v) -- hruba serializacia pre stub (iba na porovnanie hodnot)
  if type(v) ~= "table" then return tostring(v) end
  local out = {}
  for _, k in ipairs(require("sb2_util").sortedKeys(v)) do out[#out + 1] = tostring(k) .. "=" .. js(v[k]) end
  return "{" .. table.concat(out, ",") .. "}"
end
local function newRootStub()
  local files, calls = {}, { flush = 0 }
  local function guard()
    local info = debug.getinfo(3, "S")
    if info == nil or info.what == "C" or not string.find(info.source, "sb2_storage", 1, true) then
      error("Mod storage is only available to scripts loaded from assets")
    end
  end
  local r = { files = files, calls = calls }
  r.setModStorage = function(k, v) guard(); files[k] = v end
  r.getModStorage = function(k) guard(); return files[k] end
  r.modStorageKeys = function() guard(); local o = {}; for k in pairs(files) do o[#o + 1] = k end; return o end
  r.flushModStorage = function() guard(); calls.flush = calls.flush + 1 end
  return r
end
local function newMarker()
  local box = { value = nil }
  return { get = function() return box.value end, set = function(v) box.value = v end, box = box }
end

-- detekcia: bez OSB sa mod_storage nikdy nevybere
root = nil
t.check(storage.detectUniverseBackend() == "playerProperty", "no root -> playerProperty")
root = { assetJson = function() end }
t.check(storage.detectUniverseBackend() == "playerProperty", "vanilla root without setModStorage -> playerProperty")
t.expectError(function() storage.newModStorageBackend({ marker = false }) end, "OpenStarbound", "mod_storage backend refuses to build without OSB API")
root = { setModStorage = function() end }
t.check(storage.detectUniverseBackend() == "playerProperty", "partial OSB API (no get/keys) -> playerProperty")
root = newRootStub()
t.check(storage.detectUniverseBackend() == "mod_storage", "full OSB API -> mod_storage")
t.expectError(function() storage.newModStorageBackend({}) end, "marker", "marker option is mandatory")

-- get/set/keys/delete + prefixy; volanie cez nasu funkciu (nie pcall(root.setModStorage))
local mk = newMarker()
local logs = {}
local ms = storage.newModStorageBackend({ marker = mk, log = function(msg, lvl) logs[#logs + 1] = msg end })
t.check(ms.name == "mod_storage", "backend name")
t.check(ms.load("sb2_economy_global") == nil, "missing key loads nil")
ms.save("sb2_economy_global", { schema_version = 1, x = { 1, 2 } })
ms.save(storage.marketKey("st1"), { schema_version = 1, day_index = 3 })
t.check(root.files["sb2/universe/sb2_economy_global"] ~= nil, "universe key prefixed sb2/universe/")
t.check(root.files["sb2/station/st1"] ~= nil, "market key mapped to sb2/station/<id>")
t.check(ms.load("sb2_economy_global").x[2] == 2 and ms.load(storage.marketKey("st1")).day_index == 3, "roundtrip through stub")
local ks = ms.keys()
t.check(#ks == 2 and ks[1] == "sb2_economy_global" and ks[2] == "sb2_market_state_st1", "keys() returns unprefixed keys")
ms.delete("sb2_economy_global")
t.check(ms.load("sb2_economy_global") == nil and #ms.keys() == 1, "delete removes key")
t.expectError(function() ms.save("k", "str") end, "must be table", "non-table save errors")
ms.flush()
t.check(root.calls.flush == 1, "flush calls root.flushModStorage")
storage.flush(storage.newMemoryBackend())  -- backend bez flush: no-op, bez chyby
storage.flush(ms)
t.check(root.calls.flush == 2, "storage.flush forwards to backend")
t.check(mk.box.value ~= nil and mk.box.value.had_state == true, "marker set after first write")

-- sekciovany obal nad mod_storage (ako v hoste)
root = newRootStub()
local ub2 = storage.newUniverseBackend(storage.newModStorageBackend({ marker = newMarker() }))
ub2.save("sb2_economy_global", { schema_version = 2, world_seed = "s", known_stations = { { station_id = "A" } },
  trade_flows = {}, station_inbox = {}, station_event_inbox = {}, clock_seconds = 7 })
t.check(ub2.load("sb2_economy_global").known_stations[1].station_id == "A", "sectioned universe backend over mod_storage")

-- velkost a limity
t.check(storage.estimateJsonSize("ab") == 4 and storage.estimateJsonSize({}) == 2 and storage.estimateJsonSize({ 1, 2 }) == 5,
  "json size estimate (string, empty table, array)")
t.check(storage.estimateJsonSize({ a = true }) == 10, "json size estimate (object)")
root = newRootStub()
local wlog = {}
local lim = storage.newModStorageBackend({ marker = false, soft_limit_bytes = 100, hard_limit_bytes = 200,
  log = function(msg) wlog[#wlog + 1] = msg end })
lim.save("a", { s = string.rep("x", 40) })
t.check(#wlog == 0, "no warning below soft limit")
lim.save("b", { s = string.rep("x", 60) })
t.check(#wlog == 1 and wlog[1]:find("soft limit", 1, true), "warning once above soft limit")
local before = js(root.files)
t.expectError(function() lim.save("c", { s = string.rep("x", 100) }) end, "P0", "write over hard limit raises P0")
t.check(js(root.files) == before, "over-limit write changes nothing")
lim.save("a", { s = "y" })  -- prepis mensou hodnotou uvolni miesto
t.check(lim.usage().bytes < 200, "overwrite with smaller value frees budget")
t.check(lim.usage().hard == 200 and lim.usage().soft == 100, "usage reports limits")
t.expectError(function() storage.newModStorageBackend({ marker = false, soft_limit_bytes = 300, hard_limit_bytes = 200 }) end, "soft limit", "soft > hard rejected")

-- chyba enginu pri zapise (napr. nad limit v enginu) = P0, nie ticho
root = newRootStub()
local failing = storage.newModStorageBackend({ marker = false, api = {
  get = function() return nil end, keys = function() return {} end,
  set = function() error("Mod storage limit exceeded") end } })
t.expectError(function() failing.save("k", { a = 1 }) end, "P0: mod storage set failed", "engine set error becomes P0")

-- volanie iba cez nase closure: pcall(root.setModStorage, ...) by zlyhalo
local direct_ok = pcall(root.setModStorage, "k", {})
t.check(direct_ok == false, "stub rejects direct pcall(root.setModStorage) like the engine")

-- poskodeny subor = prazdne uloziste + marker -> P0, odmietne citat aj zapisovat
root = newRootStub()
local mk2 = newMarker()
local s1 = storage.newModStorageBackend({ marker = mk2 })
s1.save("sb2_economy_global", { schema_version = 1 })
root.files = nil
root = newRootStub()  -- subor sa "poskodil": engine ho nacital ako prazdny
local s2 = storage.newModStorageBackend({ marker = mk2 })
t.expectError(function() s2.load("sb2_economy_global") end, "empty but state existed", "empty storage with marker -> P0 on load")
t.expectError(function() s2.save("sb2_economy_global", { schema_version = 1 }) end, "empty but state existed", "refuses to write over suspected corruption")
t.check(next(root.files) == nil, "nothing was written")
s2.resetMarker()
s2.save("sb2_economy_global", { schema_version = 1 })
t.check(root.files["sb2/universe/sb2_economy_global"] ~= nil, "after resetMarker a new universe may be written")
-- prazdne uloziste bez markera je novy vesmir; neprazdne uloziste bez markera marker doplni (upgrade)
root = newRootStub()
local mk3 = newMarker()
local s3 = storage.newModStorageBackend({ marker = mk3 })
t.check(s3.load("sb2_economy_global") == nil and mk3.box.value == nil, "empty storage + no marker = new universe, marker untouched until write")
root = newRootStub()
root.files["sb2/universe/sb2_economy_global"] = { schema_version = 1 }
local s4 = storage.newModStorageBackend({ marker = mk3 })
s4.load("sb2_economy_global")
t.check(mk3.box.value ~= nil and mk3.box.value.had_state, "existing state without marker back-fills marker")

-- kontext: klient nesmie zapisovat
world = { isServer = function() return false end }
t.check(storage.contextKind() == "client", "contextKind client")
t.expectError(function() storage.newModStorageBackend({ marker = false }) end, "server/universe", "client context refused")
world = { isServer = function() return true end }
t.check(storage.contextKind() == "server", "contextKind server")
t.check(storage.newModStorageBackend({ marker = false }) ~= nil, "server context accepted")
world = {}
t.check(storage.contextKind() == "unknown", "vanilla world without isServer = unknown")
t.expectError(function() storage.newModStorageBackend({ marker = false }) end, "server/universe", "unknown context refused")
world = nil
t.check(storage.contextKind() == "universe", "no world API = universe context")

-- migracia S-B -> S-D
root = newRootStub()
local src = storage.newMemoryBackend()
src.save("sb2_economy_global", { schema_version = 1, a = 1 })
local dst = storage.newModStorageBackend({ marker = newMarker() })
local mlog = {}
local done = storage.migrateBackendState(src, dst, { "sb2_economy_global", "sb2_faction_state" }, function(msg) mlog[#mlog + 1] = msg end)
t.check(#done == 1 and done[1] == "sb2_economy_global" and #mlog == 1, "migration copies only keys present in source, logs")
t.check(dst.load("sb2_economy_global").a == 1 and dst.load("sb2_economy_global_bak_from_player").a == 1, "migrated state and _bak_from_player backup present")
src.save("sb2_economy_global", { schema_version = 1, a = 99 })
t.check(#storage.migrateBackendState(src, dst, { "sb2_economy_global" }) == 0 and dst.load("sb2_economy_global").a == 1,
  "migration never overwrites existing mod storage state")
-- migracia nesmie prepisat podozrivo prazdne uloziste
root = newRootStub()
local mk5 = newMarker()
mk5.set({ schema_version = 1, had_state = true })
local dst5 = storage.newModStorageBackend({ marker = mk5 })
t.expectError(function() storage.migrateBackendState(src, dst5, { "sb2_economy_global" }) end, "empty but state existed", "migration refuses when marker says state existed")
root = nil

-- sekciovany backend: kind podkladu a forward flush
do
  local flushes = 0
  local inner_f = storage.newMemoryBackend()
  inner_f.flush = function() flushes = flushes + 1 end
  local sec = storage.newUniverseBackend(inner_f)
  t.check(sec.kind == "memory", "sectioned backend exposes the kind of its inner backend")
  storage.flush(sec)
  t.check(flushes == 1, "sb2_storage.flush on a sectioned backend reaches the inner flush")
  local plain = storage.newUniverseBackend(storage.newMemoryBackend())
  storage.flush(plain)  -- inner bez flush: no-op, bez chyby
  t.check(true, "flush without inner flush is a no-op")
  root = newRootStub()
  local mod_inner = storage.newModStorageBackend({ marker = false })
  t.check(storage.newUniverseBackend(mod_inner).kind == "mod_storage", "kind of a mod_storage backend is mod_storage")
  root = nil
end

-- KI-019: engine ulozi pole zalozene ako prazdny JSON objekt ako {"1": ...}; load ho musi vratit ako pole
do
  local n1 = storage.normalizeLoaded({ ["1"] = "a", ["2"] = "b" })
  t.check(#n1 == 2 and n1[1] == "a" and n1[2] == "b", "normalizeLoaded turns '1'..'n' keys back into an array")
  local n2 = storage.normalizeLoaded({ ["1"] = "a", ["3"] = "c" })
  t.check(n2["1"] == "a" and n2["3"] == "c" and #n2 == 0, "normalizeLoaded keeps maps with gaps as maps")
  local n3 = storage.normalizeLoaded({ station = { ["1"] = { id = "x" } }, by_station = {} })
  t.check(#n3.station == 1 and n3.station[1].id == "x" and next(n3.by_station) == nil, "normalizeLoaded works recursively")
  t.check(getmetatable(storage.normalizeLoaded(setmetatable({}, { __typehint = 2 }))) == nil, "normalizeLoaded drops engine metatables")

  root = newRootStub()
  local ms_k = storage.newModStorageBackend({ marker = false })
  local sec_k = storage.newUniverseBackend(ms_k)
  local st = { schema_version = 2, known_stations = { { station_id = "s1" } }, trade_flows = {},
    station_inbox = {}, station_event_inbox = {} }
  sec_k.save("sb2_economy_global", st)
  local touched = 0
  for k, v in pairs(root.files) do
    if type(v) == "table" and type(v.data) == "table" and type(v.data.known_stations) == "table" then
      v.data.known_stations = { ["1"] = v.data.known_stations[1] }  -- tak to ulozi engine
      touched = touched + 1
    end
  end
  t.check(touched == 1, "regression setup found the stations section part")
  local loaded
  local ok, err = pcall(function() loaded = storage.newUniverseBackend(storage.newModStorageBackend({ marker = false })).load("sb2_economy_global") end)
  t.check(ok, "sectioned load accepts an array stored as an engine object (no checksum P0): " .. tostring(err))
  t.check(ok and #loaded.known_stations == 1 and loaded.known_stations[1].station_id == "s1",
    "known_stations comes back as an array after the engine round trip")
  root = nil
end

m.reset()
-- review 2: checksum sa pocita z tvaru, ktory prezije reload (engine: diery / zmiesane kluce = objekt)
do
  local fp = storage.fingerprint
  t.check(fp({ [5] = "a" }) == fp({ ["5"] = "a" }), "sparse number keys fingerprint like the reloaded object")
  t.check(fp({ [1] = "a", x = 2 }) == fp({ ["1"] = "a", x = 2 }), "mixed keys fingerprint like the reloaded object")
  t.check(fp({ [1] = "a", [3] = "c" }) == fp(storage.normalizeLoaded({ ["1"] = "a", ["3"] = "c" })), "list with a hole")
  t.check(fp({ "a", "b" }) == fp(storage.normalizeLoaded({ ["1"] = "a", ["2"] = "b" })), "sequence stays a sequence")
  local nan = 0 / 0
  t.expectError(function() storage.checkSaveable({ a = { b = nan } }, "k") end, "non-finite", "NaN is refused")
  t.expectError(function() storage.checkSaveable({ math.huge }) end, "non-finite", "inf is refused")
  t.expectError(function() storage.checkSaveable({ [1] = "a", ["1"] = "b" }) end, "colliding", "keys 1 and \"1\" are refused")
  local mem = storage.newMemoryBackend()
  local sec = storage.newUniverseBackend(mem)
  t.expectError(function() sec.save("sb2_economy_global", { schema_version = 1, known_stations = {}, clock = -math.huge }) end,
    "non-finite", "sectioned save refuses inf in core")
  t.check(mem.load("sb2_economy_global") == nil and #mem.keys() == 0, "nothing was written")
  local util = require("sb2_util")
  t.check(util.truncateUtf8("ab\195\161c", 3) == "ab" and util.truncateUtf8("ab\195\161c", 4) == "ab\195\161",
    "truncation never splits a UTF-8 character")
  t.check(util.truncateUtf8("abc", 8) == "abc" and util.truncateUtf8("\226\130\172", 2) == "", "short and too small limits")
  local proto = require("sb2_host_protocol")
  t.expectError(function() proto.validateStationInfo({ world_coords = { 1, 2, 3, [5] = 1 } }) end, "world_coords",
    "world_coords with a hole is rejected")
  t.expectError(function() proto.validateStationInfo({ exports = { "ore", [3] = "food" } }) end, "exports", "exports with a hole")
  t.expectError(function() proto.validateStationInfo({ export_items = { ore = { [2] = "x" } } }) end, "export_items",
    "export_items with a hole")
  t.check(proto.validateStationInfo({ world_coords = { 1, 2, 3 }, export_items = { ore = { "a" } } }), "valid info passes")
end

-- fingerprint a checkSaveable po optimalizacii: rovnaky vysledok ako hash po jednom bajte, rovnaka cesta v chybe
do
  local function byByte(s)
    local h = 5381
    for i = 1, #s do h = (h * 33 + string.byte(s, i)) % 4294967296 end
    return string.format("%08x", h) .. "-" .. #s
  end
  local all = true
  for len = 0, 9 do
    local text = string.rep("\255", len)
    all = all and storage.fingerprint(text) == byByte(#text .. ":" .. text)
  end
  t.check(all, "fingerprint equals the byte-wise hash for every tail length")
  t.expectError(function() storage.checkSaveable({ a = { b = { 1, 0 / 0 } } }, "k") end, "at k.a.b.2", "error names the path")
  t.expectError(function() storage.checkSaveable({ a = { [1] = 1, ["1"] = 2 } }, "k") end,
    "colliding keys 1 (number and string) at k.a", "collision names key and path")
end

-- rychlejsi odhad velkosti, checkSaveable a poradie klucov odtlacku (ledger perf): presne ako povodne vzorce
do
  local function oldSize(v)
    local tv = type(v)
    if tv == "string" then return #v + select(2, v:gsub('[%c"\\]', "")) + 2
    elseif tv == "number" then return #string.format("%.14g", v)
    elseif tv == "boolean" then return v and 4 or 5
    elseif tv == "table" then
      local n, count = 0, 0
      for _ in pairs(v) do count = count + 1 end
      if count == 0 then return 2 end
      if #v == count then
        for i = 1, #v do n = n + oldSize(v[i]) end
        return n + (count - 1) + 2
      end
      for k, val in pairs(v) do n = n + oldSize(tostring(k)) + 1 + oldSize(val) end
      return n + (count - 1) + 2
    end
    return 4
  end
  local function oldSortedKeys(tbl)
    local keys = {}
    for k in pairs(tbl) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    return keys
  end
  local function oldSerialize(v, out)
    local tv = type(v)
    if tv == "table" then
      out[#out + 1] = "{"
      local keys = oldSortedKeys(v)
      local arr = true
      for i = 1, #keys do if v[i] == nil and v[tostring(i)] == nil then arr = false end end
      local label = arr and "number:" or "string:"
      for i = 1, #keys do
        out[#out + 1] = label .. tostring(keys[i]) .. "="
        oldSerialize(v[keys[i]], out)
        out[#out + 1] = ";"
      end
      out[#out + 1] = "}"
    elseif tv == "number" then
      if v == 0 then v = 0 end
      out[#out + 1] = string.format("%.17g", v)
    elseif tv == "string" then out[#out + 1] = #v .. ":" .. v
    else out[#out + 1] = tostring(v) end
  end
  local function oldFingerprint(v)
    local parts = {}
    oldSerialize(v, parts)
    local text = table.concat(parts)
    local h = 5381
    for i = 1, #text do h = (h * 33 + string.byte(text, i)) % 4294967296 end
    return string.format("%08x", h) .. "-" .. #text
  end
  local rows = {}
  for i = 1, 120 do
    rows[i] = { n = i, d = i % 7, t = "fleet_upkeep", a = "uuid" .. i, an = 'Na"me\\' .. i, acct = "pool", px = -i * 13,
      bal = 1e6 - i * 13.5, ref = "day:" .. i, f = i % 3 == 0 and { "large" } or nil }
  end
  local samples = {
    rows, { 0, -0.0, 1, 9, 10, 99, 100, 123456789, 99999999999999, 1e14, 1e15, 2 ^ 53, -1, -10, 0.5, 1 / 3, 1e-9, -2.5e20 },
    { [1] = "a", [2] = "b", [10] = "c", [11] = "d", [100] = "e" }, { [1] = "a", x = 2, [3] = { y = "\n\t" } },
    { a = {}, b = { {} }, c = "", ["k\"q"] = true, [true] = false }, { [0.5] = 1, [1.5] = 2, [-3] = 3 },
    { schema_version = 1, k = 4, rows = rows }, { ["10"] = 1, ["9"] = 2, ["x"] = 3, ["1e3"] = 4 },
  }
  local size_ok, fp_ok = true, true
  for i = 1, #samples do
    size_ok = size_ok and storage.estimateJsonSize(samples[i]) == oldSize(samples[i])
    fp_ok = fp_ok and storage.fingerprint(samples[i]) == oldFingerprint(samples[i])
  end
  t.check(size_ok, "json size estimate equals the original formula (strings with escapes, numbers, arrays, objects)")
  t.check(fp_ok, "fingerprint key order equals sortedKeys (arrays past 9, string maps, mixed and fractional keys)")
  t.check(pcall(storage.checkSaveable, { rows = rows, m = { [1] = 1, x = 2 } }, "k"), "plain values and mixed keys without collision pass")
  t.expectError(function() storage.checkSaveable({ deep = { { [2] = 1, ["2"] = 1, z = 0 } } }, "k") end,
    "colliding keys 2", "collision among mixed keys is still found")
end

t.finish()
