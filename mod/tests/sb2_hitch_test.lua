-- mod/tests/sb2_hitch_test.lua – docs/performance-baseline.md "Oprava sekani: navrh": dobehnutie po
-- jednom dni, denny krok po rezoch (spravy sa nestracaju ani nezdvojuju), inbox po staniciach
-- (migracia layoutu 1 -> 2), typy udalosti v manifeste dennika.
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local util = require("sb2_util")
local storage = require("sb2_storage")
local proto = require("sb2_host_protocol")
local ed = require("sb2_economy_day")
local tf = require("sb2_trade_flow")
local elog = require("sb2_event_log")
local host_mod = require("sb2_universe_host")

local logs = {}
local function log(m, level) logs[#logs + 1] = (level or "info") .. ": " .. m end
local function count(needle)
  local n = 0
  for _, l in ipairs(logs) do if l:find(needle, 1, true) then n = n + 1 end end
  return n
end

local copy = util.deepCopy
local function same(a, b)
  return storage.fingerprint(a) == storage.fingerprint(b)
end

local cfg = proto.loadConfig()
local ctx = ed.buildContext({ log = log })
ctx.day_cfg = copy(ctx.day_cfg)
local day_seconds = ctx.ecfg.tick_realtime_seconds
local window = ctx.ecfg.inactivity_threshold_days

local function newApi(files)
  files = files or {}
  local api = { files = files }
  api.get = function(k) return copy(files[k]) end
  api.set = function(k, v) files[k] = copy(v) end
  api.keys = function() local o = {}; for k in pairs(files) do o[#o + 1] = k end; return o end
  api.flush = function() end
  return api
end
local function newMarker(cell)
  return host_mod.newConfigMarker({ get = function() return copy(cell.v) end, set = function(_, v) cell.v = copy(v) end })
end

local wall = 2000000
local function newHost(api, cell, slice)
  local inner = storage.newModStorageBackend({ api = api, marker = newMarker(cell), log = log })
  local h = host_mod.new({ inner = inner, backend = storage.newUniverseBackend(inner),
    ctx = setmetatable({}, { __index = ctx }), cfg = cfg, log = log,
    make_seed = function() return "hitchseed" end, make_uid = function() return "uid00001" end,
    clock = function() return wall end, set_update_delta = function() end, slice_days = slice,
    is_admin_uuid = function() return true end })
  -- ctx musi byt obycajna tabulka (host si do nej zapisuje hooky)
  h.core.ctx = copy(ctx)
  h.core.ctx.log = log
  return h
end
local function tick(h) wall = wall + 1; h:update() end
local RACES = { "apex", "floran", "human", "avian" }
local function register(h, i)
  return h:handleMessage(proto.UMSG.register, { station_id = "st_" .. i,
    info = { home_race = RACES[(i % 4) + 1], world_coords = { i % 7, math.floor(i / 7), 0 } } })
end
local function fill(h, n) for i = 1, n do register(h, i) end end
local function savedDay(api)
  return api.files["sb2/universe/sb2_economy_global"].core.economy_last_day
end

-- ---------------------------------------------------------------------------------------------
-- 1) universeDay po jednom dni = universeDay naraz
-- ---------------------------------------------------------------------------------------------
do
  local function world()
    local u = tf.newUniverse("hitch-u", 0)
    u.universe_id = "uid00001"
    local f = ed.newFactionState(0, ctx)
    for i = 1, 12 do
      ed.registerStation(u, f, "st_" .. i, { home_race = RACES[(i % 4) + 1], world_coords = { i % 5, i % 3, 0 },
        exports = { (i % 2 == 0) and "ore" or "food" } }, ctx)
    end
    ed.universeDay(u, f, 3, ctx)
    return u, f
  end
  local u1, f1 = world()
  local u2, f2 = world()
  local target = 3 + window + 4
  local r1 = ed.universeDay(u1, f1, target, ctx)
  local steps, skipped, last = 0, 0, u2.economy_last_day
  local monotonic = true
  repeat
    local r = ed.universeDay(u2, f2, target, ctx, { max_days = 1 })
    steps = steps + 1
    skipped = skipped + r.skipped
    monotonic = monotonic and r.ran == 1 and u2.economy_last_day == r.day and r.day > last
    last = r.day
  until u2.economy_last_day == target or steps > 50
  t.check(steps == window and r1.ran == window, "one day per call, " .. steps .. " calls for a window of " .. window)
  t.check(monotonic, "economy_last_day moves with every call")
  t.check(skipped == r1.skipped and skipped == 4, "older days are skipped exactly once (" .. skipped .. ")")
  t.check(same(u1, u2) and same(f1, f2), "state after day-by-day catch-up equals the one-shot catch-up")
  t.expectError(function() ed.universeDay(u2, f2, target + 1, ctx, { max_days = 0 }) end, "max_days", "max_days 0 refused")
end

-- ---------------------------------------------------------------------------------------------
-- 2) host: dobehnutie po dnoch, ulozene po kazdom, pad uprostred pokracuje
-- ---------------------------------------------------------------------------------------------
do
  local function behind(api, cell)
    local h = newHost(api, cell, false)
    h:init()
    fill(h, 8)
    tick(h)
    h.core.universe.clock_seconds = (h.core:day() + window) * day_seconds + 5
    return h
  end
  local api_a, cell_a = newApi(), { v = nil }
  local a = behind(api_a, cell_a)
  local start = a.core:day()
  logs = {}
  local per_update, saved_each = true, true
  for i = 1, window do
    tick(a)
    per_update = per_update and a.core:day() == start + i
    saved_each = saved_each and savedDay(api_a) == start + i
  end
  t.check(per_update, "host runs exactly one day per update while catching up")
  t.check(saved_each, "every catch-up day is saved before the next one")
  t.check(count("catching up " .. window .. " days") == 1 and count("catch-up finished") == 1, "catch-up is logged")
  for _ = 1, 5 do tick(a) end
  t.check(a.core:day() == start + window and a.core.catchup == 0, "catch-up stops at the clock day")

  local api_b, cell_b = newApi(), { v = nil }
  local b = behind(api_b, cell_b)
  tick(b); tick(b)
  -- pad: ziadny uninit, novy host nad tym istym storage
  local c = newHost(api_b, cell_b, false)
  c:init()
  t.check(c.core:day() == start + 2, "restart mid catch-up resumes after the last saved day")
  for _ = 1, window do tick(c) end
  t.check(c.core:day() == start + window, "catch-up completes after the restart")
  t.check(same(c.core.universe.trade_flows, a.core.universe.trade_flows) and same(c.core.faction, a.core.faction),
    "crash and resume gives the same result as an uninterrupted catch-up")
  local d = newHost(api_b, cell_b, false)
  d:init()
  t.check(d.core.universe.clock_seconds >= d.core:day() * day_seconds, "clock and day counter stay consistent")
end

-- ---------------------------------------------------------------------------------------------
-- 3) denny krok po rezoch
-- ---------------------------------------------------------------------------------------------
local STATIONS = 40
local function prepared(slice)
  local api, cell = newApi(), { v = nil }
  local h = newHost(api, cell, slice)
  h:init()
  fill(h, STATIONS)
  tick(h)
  while h.core:dayInProgress() do tick(h) end
  h.core.universe.clock_seconds = (h.core:day() + 1) * day_seconds - 1
  return h, api, cell
end
local function runDay(h)
  local day, updates = h.core:day(), 0
  repeat tick(h); updates = updates + 1 until (h.core:day() > day and not h.core:dayInProgress()) or updates > 5000
  return updates
end
do
  local sync = prepared(false)
  local sliced, api = prepared(true)
  local order = {}
  local function stub(name)
    return { save = function() order[#order + 1] = name return true end, mirrorEntries = function() return {} end }
  end
  sliced.reputation, sliced.contracts = stub("reputation"), stub("contracts")
  local trades = 0
  sliced.reputation.trade = function() trades = trades + 1 return { ok = true } end
  local day = sliced.core:day()
  local published = sliced.mirror
  tick(sliced)
  t.check(sliced.core:dayInProgress() and sliced.core:day() == day, "a day runs over more than one update")
  local files_before = storage.fingerprint(api.files)
  order = {}
  tick(sliced)
  t.check(sliced.core:dayInProgress() and #order == 0 and storage.fingerprint(api.files) == files_before,
    "nothing is saved while a day is in progress")
  t.check(published == nil, "no mirror in this fixture")
  local hello = sliced:handleMessage(proto.UMSG.relayHello, { reply = { ok = true, station_id = "st_1" } })
  local trade = sliced:handleMessage(proto.UMSG.repTrade, { v = 1 })
  t.check(hello.reason == "busy" and trade.reason == "busy" and trades == 0,
    "automatic messages get 'busy' and change nothing")
  t.check(sliced:handleMessage(proto.UMSG.status).ok == true and sliced:handleMessage(proto.UMSG.eventLog, {}).ok == true
    and register(sliced, 1).ok == true and sliced.core:dayInProgress(), "read-only messages do not finish the day")
  -- vstup do sektora pocas dna: den sa nedokonci, objavenie sa ulozi az s dnom
  local entered, sec_saves, sec_mid_saves = 0, 0, 0
  sliced.sectors = { enter = function() entered = entered + 1; return { ok = true, discovered = true } end,
    save = function()
      sec_saves = sec_saves + 1
      if sliced.core:dayInProgress() then sec_mid_saves = sec_mid_saves + 1 end
      return false
    end, mirrorEntries = function() return {} end }
  local se = sliced:handleMessage(proto.UMSG.sectorEnter, { v = 1, system_key = "system_1_2_3" })
  t.check(se.ok == true and entered == 1 and sliced.core:dayInProgress() and sec_mid_saves == 0,
    "sectorEnter during a sliced day does not finish the day and does not save mid-day")
  runDay(sync)
  local updates = runDay(sliced)
  t.check(updates > 1, "the day took " .. (updates + 2) .. " updates")
  t.check(same(sync.core.universe.trade_flows, sliced.core.universe.trade_flows)
    and same(sync.core.universe.station_inbox, sliced.core.universe.station_inbox)
    and same(sync.core.faction, sliced.core.faction) and sync.core:day() == sliced.core:day(),
    "a sliced day gives the same state as a synchronous one")
  t.check(savedDay(api) == sliced.core:day(), "the sliced day is saved")
  t.check(api.files["sb2/universe/host_active"].day == sliced.core:day(), "host_active carries the new day")
  t.check(table.concat(order, ",", 1, 2) == "reputation,contracts", "reputation is saved before contracts")
  t.check(sec_saves >= 1 and sec_mid_saves == 0, "the sector discovery is saved with the finished day")
  sliced.sectors = nil
  trade = sliced:handleMessage(proto.UMSG.repTrade, { v = 1 })
  t.check(trade.ok == true and trades == 1, "the retried report is applied exactly once")

  -- zapisujuca sprava pocas dna: den sa dokonci, sprava sa aplikuje raz
  sliced.core.universe.clock_seconds = (sliced.core:day() + 1) * day_seconds - 1
  tick(sliced)
  day = sliced.core:day()
  t.check(sliced.core:dayInProgress(), "second day in progress")
  order = {}
  local n = #sliced.core.universe.known_stations
  local r = register(sliced, STATIONS + 1)
  t.check(r.new == true and not sliced.core:dayInProgress() and sliced.core:day() == day + 1,
    "a new station finishes the day first")
  t.check(#sliced.core.universe.known_stations == n + 1 and savedDay(api) == day + 1
    and table.concat(order, ",", 1, 2) == "reputation,contracts", "day and message are both saved, in P0 order")
  local reloaded = storage.newUniverseBackend(storage.newModStorageBackend({ api = api, marker = false,
    allow_client = true })).load(tf.UNIVERSE_KEY)
  t.check(#reloaded.known_stations == n + 1 and reloaded.economy_last_day == day + 1, "reload sees both")

  -- /sb2 day a tlacidlo: ta ista cesta, nie v jednom update
  day = sliced.core:day()
  local adv = sliced:handleMessage(proto.UMSG.advanceDay, { uuids = { "a" } })
  t.check(adv.ok == true and adv.pending == true and adv.day == day + 1 and sliced.core:dayInProgress(),
    "advance day starts a sliced day")
  local guard = 0
  while sliced.core:dayInProgress() and guard < 5000 do tick(sliced); guard = guard + 1 end
  t.check(sliced.core:day() == day + 1 and savedDay(api) == day + 1, "advance day finishes in later updates")

  -- uninit uprostred dna dokonci a ulozi
  sliced.core.universe.clock_seconds = (sliced.core:day() + 1) * day_seconds - 1
  tick(sliced)
  day = sliced.core:day()
  sliced:uninit()
  t.check(savedDay(api) == day + 1, "uninit finishes the running day before saving")
end
do -- pad uprostred dna: na disku je predchadzajuci den, krok sa zopakuje rovnako
  local a, api_a = prepared(true)
  local b, api_b, cell_b = prepared(true)
  local day = b.core:day()
  tick(b); tick(b)
  t.check(b.core:dayInProgress() and savedDay(api_b) == day, "crash point: disk still has the previous day")
  local c = newHost(api_b, cell_b, true)
  c:init()
  c.core.universe.clock_seconds = (day + 1) * day_seconds - 1
  runDay(a); runDay(c)
  t.check(same(a.core.faction, c.core.faction) and same(a.core.universe.trade_flows, c.core.universe.trade_flows)
    and savedDay(api_a) == savedDay(api_b), "the repeated day matches an uninterrupted one")
end

-- ---------------------------------------------------------------------------------------------
-- 4) inbox po staniciach: migracia layoutu 1 -> 2
-- ---------------------------------------------------------------------------------------------
do
  local key = "sb2_economy_global"
  local old_layout = storage.universeLayout()
  old_layout.layout_version, old_layout.split = 1, nil
  local mem = storage.newMemoryBackend()
  local written = {}
  local inner = { load = mem.load, keys = mem.keys, delete = mem.delete,
    save = function(k, v) written[#written + 1] = k; mem.save(k, v) end }
  local state = { schema_version = 2, known_stations = { { station_id = "a" } }, trade_flows = {}, clock_seconds = 7,
    station_inbox = { a = { { eid = 1, type = "x" } }, b = { { eid = 2, type = "y" } } },
    station_event_inbox = { a = { { eid = 3, type = "z" } } } }
  storage.newSectionedBackend(inner, old_layout).save(key, state)
  local v1 = mem.load(key)
  local old_part = v1.sections.inbox.part
  local backend = storage.newUniverseBackend(inner)
  t.check(same(backend.load(key), state), "layout 1 state loads under layout 2")
  backend.saveSections(key, state, {})
  local v2 = mem.load(key)
  local bak = mem.load(key .. "_bak_layout1")
  t.check(v2.layout_version == 2 and v2.sections.inbox.parts.a ~= nil and v2.sections.inbox.parts.b ~= nil,
    "first save splits the inbox per station")
  t.check(bak ~= nil and bak.record.sum == v1.sections.inbox.sum and storage.fingerprint(bak.part.data) == bak.record.sum,
    "the old inbox section is backed up")
  t.check(mem.load(old_part) == nil, "the old single part is removed")
  -- zaloha layoutu 1 sa zmaze az po LAYOUT_BACKUP_KEEP_LOADS overenych nacitaniach (pocitadlo nesie zaloha)
  local bak_logs = {}
  local counted = { load = mem.load, keys = mem.keys, delete = mem.delete, save = mem.save,
    log = function(m) bak_logs[#bak_logs + 1] = m end }
  local keep = storage.LAYOUT_BACKUP_KEEP_LOADS
  for i = 1, keep - 1 do storage.newUniverseBackend(counted).load(key) end
  t.check(mem.load(key .. "_bak_layout1") ~= nil and mem.load(key .. "_bak_layout1").ok_loads == keep - 1,
    "layout 1 backup kept for the first " .. (keep - 1) .. " loads")
  local saved_manifest = mem.load(key)
  local bad_m = copy(saved_manifest); bad_m.sections.stations.sum = "00000000-0"
  mem.save(key, bad_m)
  t.expectError(function() storage.newUniverseBackend(counted).load(key) end, "checksum", "a damaged state fails to load")
  t.check(mem.load(key .. "_bak_layout1").ok_loads == keep - 1, "a failed load does not count")
  mem.save(key, saved_manifest)
  storage.newUniverseBackend(counted).load(key)
  t.check(mem.load(key .. "_bak_layout1") == nil and #bak_logs == 1 and bak_logs[1]:find("removed after " .. keep, 1, true) ~= nil,
    "layout 1 backup removed (and logged) after " .. keep .. " verified loads")
  t.check(same(storage.newUniverseBackend(inner).load(key), state), "migrated state reloads identically")
  t.expectError(function() storage.newSectionedBackend(inner, old_layout).load(key) end, "newer",
    "a layout 1 reader refuses layout 2")

  written = {}
  state.station_inbox.b[2] = { eid = 4, type = "y" }
  backend.saveSections(key, state, { inbox = true })
  local parts = {}
  for _, k in ipairs(written) do if k:find("__inbox__", 1, true) then parts[#parts + 1] = k end end
  t.check(#parts == 1 and parts[1]:find("__inbox__b__", 1, true) ~= nil, "only the changed station is rewritten")
  written = {}
  backend.saveSections(key, state, nil)
  t.check(#written == 1 and written[1] == key, "an unchanged state writes only the manifest")
  local fresh = storage.newUniverseBackend(inner)
  written = {}
  fresh.saveSections(key, state, { inbox = true })
  t.check(#written == 1, "without a cache the fingerprint avoids the rewrite too")

  state.station_inbox.b = nil
  local b_part = mem.load(key).sections.inbox.parts.b.part
  backend.saveSections(key, state, { inbox = true })
  t.check(mem.load(key).sections.inbox.parts.b == nil and mem.load(b_part) == nil, "an emptied inbox drops its part")
  t.check(same(storage.newUniverseBackend(inner).load(key), state), "state after removal reloads identically")

  -- pad pred manifestom: stary stav ostane citatelny, osirela cast sa pri nacitani zmaze
  local before = copy(state)
  state.station_inbox.a[2] = { eid = 5, type = "x" }
  local failing = storage.newUniverseBackend({ load = mem.load, keys = mem.keys, delete = mem.delete,
    save = function(k, v) if k == key then error("disk full") end mem.save(k, v) end })
  t.expectError(function() failing.saveSections(key, state, { inbox = true }) end, "disk full", "manifest write fails")
  local gen = mem.load(key).gen
  t.check(same(storage.newUniverseBackend(inner).load(key), before), "the previous state is intact")
  local orphans = 0
  for _, k in ipairs(mem.keys()) do if (tonumber(k:match("__g(%d+)$")) or 0) > gen then orphans = orphans + 1 end end
  t.check(orphans == 0, "parts of the aborted save are removed at load")
  local part = mem.load(key).sections.inbox.parts.a.part
  mem.delete(part)
  t.expectError(function() storage.newUniverseBackend(inner).load(key) end, "missing", "a missing station part is P0")
  t.expectError(function()
    local bad = copy(state)
    bad.station_inbox.a[1].n = 0 / 0
    backend.save(key, bad)
  end, "non-finite", "checkSaveable still refuses the whole state before any write")
end

-- ---------------------------------------------------------------------------------------------
-- 5) dennik: dotaz s prefixom preskoci segmenty bez zhody, checksum raz za proces
-- ---------------------------------------------------------------------------------------------
do
  local types = elog.loadTypes()
  local lcfg = util.deepCopy(elog.loadConfig())
  lcfg.segment_events, lcfg.segment_cache_max = 10, 2
  local mem = storage.newMemoryBackend()
  local loads = 0
  local b = { keys = mem.keys, save = mem.save, delete = mem.delete,
    load = function(k) if k:find("__seg_", 1, true) then loads = loads + 1 end return mem.load(k) end }
  local function open()
    local l = elog.new({ backend = b, types = types, cfg = lcfg, limits = util.deepCopy(lcfg.own), mode = "own",
      log = log })
    l:open("u1")
    return l
  end
  local L = open()
  for i = 1, 60 do
    if i == 15 or i == 16 then
      L:append({ t = "faction.blockade_start", d = i, p = { faction = "apex", station = "st1", until_day = i + 3 } }, true)
    else
      L:append({ t = "market.price_shock", d = i,
        p = { item = "a", pct = 30, reason = "blockade", station = "st1" } }, true)
    end
  end
  L:flush()
  local function ask(log_, filter)
    local records, info = log_:query(filter)
    local out = {}
    for i = 1, #records do out[i] = records[i].n end
    return table.concat(out, ",") .. "|" .. tostring(info.truncated) .. "|" .. info.damaged
  end
  local filters = { { prefix = "faction." }, { prefix = "market.", limit = 7 }, { prefix = "boss." },
    { prefix = "faction.", since = 16 }, { prefix = "faction.", before = 16 }, { limit = 5 } }
  local plain = {}
  do  -- referencia: stary manifest bez typov nacita vsetko
    local m = mem.load(elog.MANIFEST_KEY)
    local stripped = util.deepCopy(m)
    for _, s in ipairs(stripped.segments) do s.types, s.types_n = nil, nil end
    mem.save(elog.MANIFEST_KEY, stripped)
    local old = open()
    loads = 0
    ask(old, { prefix = "boss." })
    t.check(loads > 0, "a journal without type lists still loads its segments")
    for i = 1, #filters do plain[i] = ask(old, filters[i]) end
    old:flush()
    local back = mem.load(elog.MANIFEST_KEY)
    t.check(back.segments[1].types ~= nil and back.segments[1].types_n == back.segments[1].count,
      "type lists are filled in and saved")
  end
  local fresh = open()
  loads = 0
  t.check(ask(fresh, { prefix = "boss." }) == plain[3] and loads == 0, "a prefix with no match loads no segment")
  local all = true
  for i = 1, #filters do all = all and ask(fresh, filters[i]) == plain[i] end
  t.check(all, "filtered results are identical to loading every segment")
  local m = mem.load(elog.MANIFEST_KEY)
  m.segments[1].types_n = m.segments[1].types_n - 1
  m.segments[1].types = {}
  mem.save(elog.MANIFEST_KEY, m)
  t.check(ask(open(), { prefix = "market.", limit = 200 }) == ask(fresh, { prefix = "market.", limit = 200 }),
    "a stale type list (older mod version appended) is ignored")

  local hashed, real = 0, storage.fingerprint
  local once = open()
  storage.fingerprint = function(v) hashed = hashed + 1 return real(v) end
  once:query({ limit = 200 })
  local first = hashed
  once:query({ limit = 200 })
  storage.fingerprint = real
  t.check(first > 0 and hashed == first, "each sealed segment is verified once per process (" .. first .. ")")
end

-- ---------------------------------------------------------------------------------------------
-- 6) relay: "busy" nie je chyba, cyklus sa zopakuje
-- ---------------------------------------------------------------------------------------------
do
  local warned = 0
  local relay = require("sb2_agent_relay").new({ cfg = cfg, log = function(_, level)
    if level == "warn" then warned = warned + 1 end
  end })
  local req = relay:poll(cfg.hello_after_warp_seconds, "world")
  req = relay:poll(cfg.hello_after_warp_seconds + 1, "world") or req
  relay:onResponse(req.id, true, { ok = true, host_state = "running", uid = "uid00001", day = 1 })
  req = relay:poll(0, "world")
  relay:onResponse(req.id, true, { ok = true, station_id = "st_1" })
  req = relay:poll(0, "world")
  t.check(req.kind == "relayHello", "relay asks the server")
  relay:onResponse(req.id, true, { ok = false, reason = "busy" })
  t.check(warned == 0 and relay:poll(1, "world") == nil, "busy is quiet and waits")
  local again = relay:poll(cfg.retry_seconds, "world")
  t.check(again ~= nil and again.kind == "status", "the relay starts a new cycle afterwards")
end

-- ---------------------------------------------------------------------------------------------
-- 7) hooky denneho kroku bezia na hlavnom vlakne (engine urcuje mod pre mod storage z neho)
-- ---------------------------------------------------------------------------------------------
do
  local budget = require("sb2_budget")
  local function onMain()
    local co, main = coroutine.running()
    return co == nil or main == true
  end
  local seen = {}
  local function hook(x, y)
    seen[#seen + 1] = onMain()
    budget.tick()
    budget.cut()  -- vnutri jednotky sa nereze
    return x + y, nil, "z"
  end
  local got
  local slicer = budget.new(function()
    for _ = 1, 3 do budget.tick() end
    local ok, sum, none, z = budget.pcall(hook, 2, 3)
    local bad, err = budget.pcall(error, "kaboom")
    got = { ok, sum, none, z, bad, tostring(err):find("kaboom") ~= nil, onMain() }
  end, { units = 1 })
  local steps, done = 0, false
  while not done and steps < 100 do done, steps = slicer.step(), steps + 1 end
  t.check(done and steps > 3 and seen[1] == true and #seen == 1, "a hook runs once, on the main thread")
  t.check(got[1] == true and got[2] == 5 and got[3] == nil and got[4] == "z" and got[5] == false and got[6]
    and got[7] == false, "budget.pcall returns what pcall returns, then the slice goes on in the coroutine")

  local api = newApi()
  local inner = storage.newModStorageBackend({ api = api, marker = false, allow_client = true })
  local inside
  local s2 = budget.new(function() inside = { pcall(inner.load, "x") } end, {})
  s2.step()
  t.check(inside[1] == false and tostring(inside[2]):find("coroutine", 1, true) ~= nil,
    "mod storage inside a slice is refused loudly")

  -- cely hostitel: hooky rozrezaneho dna citaju a pisu mod storage, vysledok je ako pri synchronnom dni
  local function run(slice)
    local h, files = prepared(slice)
    local calls, main_only = {}, true
    local store = storage.newModStorageBackend({ api = files, marker = false, allow_client = true })
    local function note(name, d)
      calls[#calls + 1] = name .. ":" .. d
      main_only = main_only and onMain()
      store.save("probe/" .. name, { day = d })
    end
    h.core.ctx.contracts = { beforeFaction = function(_, d) note("before", d) end,
      afterFaction = function(_, d) note("after", d) end, watchFor = function() return {} end }
    h.core.ctx.power = { beforeFaction = function(_, d) note("pbefore", d) end,
      afterFaction = function(_, d) note("pafter", d) end }
    h.core.ctx.event_sink = function(info) note("sink", info.day) end
    local updates = runDay(h)
    return table.concat(calls, " "), main_only, updates, h
  end
  local a_calls, a_main, _, a = run(false)
  local b_calls, b_main, updates, b = run(true)
  t.check(a_main and b_main and updates > 1, "hooks of a sliced day run on the main thread")
  t.check(a_calls == b_calls and a_calls ~= "" and same(a.core.faction, b.core.faction)
    and same(a.core.universe.station_inbox, b.core.universe.station_inbox), "same hooks, same order, same state")
end

-- ---------------------------------------------------------------------------------------------
-- 8) /sb2 power pocas rozrezaneho dna: den sa najprv dokonci, stav sily sa neulozi uprostred dna
-- ---------------------------------------------------------------------------------------------
do
  local h = prepared(true)
  local day = h.core:day()
  local updates = 0
  repeat tick(h); updates = updates + 1 until h.core:dayInProgress() or updates > 50
  t.check(h.core:dayInProgress(), "a sliced day is half-computed before the command")
  local mid_calls, mid_saves, calls, saves = 0, 0, 0, 0
  h.power = {
    command = function() calls = calls + 1; if h.core:dayInProgress() then mid_calls = mid_calls + 1 end
      return { key = "power.cmd.usage" } end,
    save = function() saves = saves + 1; if h.core:dayInProgress() then mid_saves = mid_saves + 1 end; return true end }
  logs = {}
  local reply = h:diag({ sub = "power", words = { "status" }, admin = true, lang = "en" })
  t.check(type(reply) == "string" and reply:find("sb2 diag error", 1, true) == nil, "the power command replies")
  t.check(calls == 1 and mid_calls == 0, "power:command runs only after the day is finished")
  t.check(saves >= 1 and mid_saves == 0, "no power save happens mid-day")
  t.check(not h.core:dayInProgress() and h.core:day() == day + 1 and count("finished early for power command") == 1,
    "the day was finished (and logged) by the power command")
end

t.finish()
