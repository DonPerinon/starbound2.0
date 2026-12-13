-- mod/tests/sb2_mirror_test.lua – co-op zrkadlenie (F4): snapshot/delta, delenie na casti,
-- seq/gap/resync, reset marker, orezane/prilis velke data, integracia s sb2_universe_host
-- (fake universe.broadcast/sendToClient) a klientsky cache pohlad.
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local storage = require("sb2_storage")
local proto = require("sb2_host_protocol")
local ed = require("sb2_economy_day")
local mirror = require("sb2_mirror")
local host_mod = require("sb2_universe_host")

local MIRROR = proto.MIRROR
local logs = {}
local function log(m, level) logs[#logs + 1] = (level or "info") .. ": " .. m end
local function count(needle)
  local n = 0
  for _, l in ipairs(logs) do if l:find(needle, 1, true) then n = n + 1 end end
  return n
end

-- protocol / config
t.check(MIRROR.full == "sb2.mirror.full" and MIRROR.delta == "sb2.mirror.delta" and MIRROR.reset == "sb2.mirror.reset",
  "mirror message names use the sb2.mirror. prefix")
t.check(proto.UMSG.mirrorResync == "sb2.universe.mirrorResync" and proto.MSG.mirror == "sb2.host.mirror", "mirror UMSG/MSG names")
local cfg = proto.loadConfig()
t.check(cfg.mirror_max_bytes <= 65536 and cfg.mirror_enabled == true, "host config: mirror limit under the engine default")
local bad = {}
for k, v in pairs(cfg) do bad[k] = v end
bad.mirror_max_bytes = 70000
t.expectError(function() proto.validateConfig(bad) end, "mirror_max_bytes", "mirror_max_bytes above the engine limit is refused")

-- synteticky stav
local function makeState(nstations, day, extra_inf)
  local u = { economy_last_day = day, universe_id = "uid00001", known_stations = {} }
  local f = { schema_version = 1, day = day, factions = { a = { aggression = 1 }, b = { aggression = 2, at_war_with = "a" } },
    influence = {}, events = {}, next_event_seq = 1, migration_history = {} }
  for i = 1, nstations do
    local sid = "st" .. i
    u.known_stations[i] = { station_id = sid, world_coords = { i, 0, 0 }, snapshot_day = day, category_snapshot = { ore = 0.41234 + i / 100 } }
    f.influence[sid] = { a = 5 + i, b = 3, pad = extra_inf }
  end
  f.events[1] = { id = "ev_0001", type = "blockade", faction = "a", expires_day = day + 3 }
  f.events[2] = { id = "ev_0002", type = "blockade", faction = "b", expires_day = day - 1 }  -- expirovany
  return u, f
end

local entries = mirror.collect(makeState(3, 5))
t.check(entries["m"].d == 5 and entries["s/st2"].c[1] == 2 and entries["s/st1"].p.ore == 0.422, "collect: meta, station coords, rounded price summary")
t.check(entries["e/ev_0001"] ~= nil and entries["e/ev_0002"] == nil, "collect: only active events")
t.check(entries["i/st3"].a == 8 and entries["f/b"].at_war_with == "a", "collect: influence and factions")
local view = mirror.toFactionsView(entries)
t.check(view.day == 5 and #view.stations == 3 and view.stations[1].station_id == "st1" and #view.state.events == 1
  and view.state.schema_version == 1, "toFactionsView: shape for sb2_faction_view")
t.expectError(function() mirror.collect({ known_stations = {} }, {}) end, "faction state required", "collect validates input")

-- server + klient: zakladny tok
local function newServer(o)
  o = o or {}
  return mirror.newServer({ epoch = "e1", max_bytes = o.max_bytes or 56000, max_delta_parts = o.dp or 8,
    max_full_parts = o.fp or 32, log = log })
end
local function newClient(o)
  return mirror.newClient({ log = log, cooldown_seconds = 10, initial_wait_seconds = 15, max_pending = (o and o.max_pending) or 64 })
end
local function deliver(c, msgs)
  for _, m in ipairs(msgs) do
    if m.name == MIRROR.full then c:onFull(m.args) elseif m.name == MIRROR.delta then c:onDelta(m.args) else c:onReset(m.args) end
  end
end
local function maxSize(msgs)
  local mx = 0
  for _, m in ipairs(msgs) do mx = math.max(mx, #m.name + storage.estimateJsonSize(m.args)) end
  return mx
end

local s, c = newServer(), newClient()
local u, f = makeState(3, 5)
s:baseline(mirror.collect(u, f))
t.check(#s:publish(mirror.collect(u, f)) == 0, "no change -> no message")
c:arm()
t.check(c:view().reason == "no_snapshot", "client without snapshot: no_snapshot")
local full = s:fullMessages()
t.check(#full == 1 and full[1].args.seq == 0 and full[1].args.kind == "full" and full[1].args.v == 1, "full snapshot message, seq = server seq")
deliver(c, full)
local v = c:view("st2")
t.check(v.ok and v.source == "mirror" and v.seq == 0 and #v.stations == 3 and v.station.registered and v.station.snapshot_day == 5,
  "client view after full snapshot (station info)")
t.check(c:view("nope").station.registered == false, "unknown station is not registered in the mirror")

-- zmena: nova stanica, zmena vplyvu, zmazany event
u, f = makeState(3, 6)
u.known_stations[4] = { station_id = "st4", world_coords = { 9, 9, 9 }, snapshot_day = 6 }
f.influence.st4 = { a = 1 }
f.influence.st1.a = 50
f.events = {}
local d = s:publish(mirror.collect(u, f))
t.check(#d == 1 and d[1].name == MIRROR.delta and d[1].args.seq == 1 and d[1].args.set["s/st4"] ~= nil
  and d[1].args.set["i/st1"].a == 50, "delta carries only changed keys, seq 1")
t.check(d[1].args.set["f/a"] == nil and d[1].args.set["i/st2"] == nil, "unchanged keys are not in the delta")
t.check(d[1].args.del ~= nil and d[1].args.del[1] == "e/ev_0001", "expired event is sent as del")
deliver(c, d)
v = c:view()
t.check(v.ok and v.seq == 1 and #v.stations == 4 and v.state.influence.st1.a == 50 and #v.state.events == 0,
  "client applied the delta (new station, influence, removed event)")

-- duplikat / starsie sa ignoruju
deliver(c, d)
t.check(c:view().seq == 1 and c:stats().applied == 1, "duplicate delta is ignored")

-- diera v seq -> resync
local d2 = s:publish((function() local a, b = makeState(3, 7); return mirror.collect(a, b) end)())
local d3 = s:publish((function() local a, b = makeState(3, 8); return mirror.collect(a, b) end)())
t.check(d2[1].args.seq == 2 and d3[1].args.seq == 3, "seq grows by one per message")
logs = {}
deliver(c, d3)  -- d2 sa stratil
t.check(c:view().reason == "stale" and c:stats().need ~= nil and count("gap 1->3") == 1, "sequence gap marks the mirror stale and logs it")
local req = c:poll(0)
t.check(req ~= nil and req.reason:find("gap", 1, true) ~= nil and req.seq == 1, "gap -> resync request on the next poll")
t.check(c:poll(1) == nil, "no second request while one is in flight")
c:onResyncReply(true, { ok = false, reason = "throttled" })
t.check(c:poll(5) == nil, "retry waits for the backoff")
t.check(c:poll(15) ~= nil, "retry after the (doubled) cooldown")
deliver(c, d2)  -- stary delta po stale sa ignoruje
t.check(c:view().reason == "stale", "deltas are ignored while a full snapshot is awaited")
deliver(c, s:fullMessages())
v = c:view()
t.check(v.ok and v.seq == 3 and v.day == 8 and c:stats().need == nil, "full snapshot heals the gap")
t.check(c:poll(100) == nil, "no request after recovery")

-- novy server (epoch) -> resync
local s2 = mirror.newServer({ epoch = "e2", max_bytes = 56000, max_delta_parts = 8, max_full_parts = 32, log = log })
local a, b = makeState(3, 9)
s2:baseline(mirror.collect(a, b))
a, b = makeState(3, 10)
deliver(c, s2:publish(mirror.collect(a, b)))
t.check(c:view().reason == "stale" and c:stats().need == "epoch_changed", "different epoch (server restart) -> resync")

-- delta pred snapshotom sa bufferuje a prehra
local c2 = newClient()
s = newServer()
u, f = makeState(2, 1)
s:baseline(mirror.collect(u, f))
local fullA = s:fullMessages()
u, f = makeState(2, 2)
local dA = s:publish(mirror.collect(u, f))
deliver(c2, dA)
t.check(c2:view().reason == "no_snapshot", "delta before snapshot is buffered, not shown")
deliver(c2, fullA)
t.check(c2:view().ok and c2:view().seq == 1 and c2:view().day == 2, "buffered delta replayed after the snapshot")

-- verzia
local c3 = newClient()
logs = {}
t.check(c3:onFull({ v = 99, epoch = "x", seq = 1, part = 1, parts = 1, set = {} }) == false and c3:view().reason == "unsupported_version"
  and count("not supported") == 1, "unknown schema version disables the mirror (logged)")
c3:arm()
t.check(c3:poll(100) == nil, "unsupported version never requests resync")
logs = {}
local c4 = newClient()
t.check(c4:onDelta({ v = 1, epoch = "x", seq = "z", part = 1, parts = 1 }) == false and count("bad delta") == 1, "malformed delta is logged and refused")

-- prvy snapshot sa neozval -> pripomenutie po initial_wait
local c5 = newClient()
t.check(c5:poll(100) == nil, "unarmed client does not request")
c5:arm()
t.check(c5:poll(5) == nil, "no request before initial_wait")
local r5 = c5:poll(11)
t.check(r5 ~= nil and r5.reason == "no_snapshot", "no snapshot within initial_wait -> resync request")

-- delenie na casti: velky stav, maly limit
s, c = newServer({ max_bytes = 1024, dp = 100, fp = 200 }), newClient()
u, f = makeState(40, 1, string.rep("x", 40))
s:baseline(mirror.collect(u, f))
full = s:fullMessages()
t.check(#full > 5, "full snapshot is split into parts (" .. #full .. ")")
t.check(maxSize(full) <= 1024, "every full part is under the limit (max " .. maxSize(full) .. ")")
t.check(full[1].args.part == 1 and full[#full].args.parts == #full and full[#full].args.more == false and full[1].args.more == true, "part/parts/more fields")
for i = 1, #full - 1 do deliver(c, { full[i] }) end
t.check(c:view().reason == "no_snapshot", "partial full snapshot is not shown")
deliver(c, { full[#full] })
v = c:view()
t.check(v.ok and #v.stations == 40 and v.state.influence.st40.a == 45, "split snapshot applied atomically after the last part")
u, f = makeState(40, 2, string.rep("x", 40))
local dd = s:publish(mirror.collect(u, f))
t.check(#dd >= 1 and maxSize(dd) <= 1024, "delta parts are under the limit")
for i, m in ipairs(dd) do t.check(m.args.seq == i and m.args.part == i, "delta part " .. i .. " has its own seq") end
deliver(c, { dd[1] })
if #dd > 1 then t.check(c:view().reason == "partial", "multi-part delta in progress is reported as partial") end
for i = 2, #dd do deliver(c, { dd[i] }) end
t.check(c:view().ok and c:view().day == 2 and c:view().seq == #dd, "multi-part delta complete")

-- prilis velky delta -> reset marker, klient si vypyta full
s = newServer({ max_bytes = 1024, dp = 2, fp = 200 })
c = newClient()
u, f = makeState(40, 1, string.rep("x", 40))
s:baseline(mirror.collect(u, f))
deliver(c, s:fullMessages())
u, f = makeState(40, 2, string.rep("x", 40))
logs = {}
local rm = s:publish(mirror.collect(u, f))
t.check(#rm == 1 and rm[1].name == MIRROR.reset and rm[1].args.reason == "delta_too_large" and count("resync marker") == 1,
  "delta over max_delta_parts -> single reset marker, logged")
c:arm()
deliver(c, rm)
t.check(c:view().reason == "stale" and c:poll(0) ~= nil, "reset marker makes the client ask for a resync")
deliver(c, s:fullMessages())
t.check(c:view().ok and c:view().day == 2, "client healed by a full snapshot after reset")

-- full nad max_full_parts -> truncated + error, klient pouzije request cestu
s = newServer({ max_bytes = 1024, dp = 100, fp = 2 })
c = newClient()
u, f = makeState(40, 1, string.rep("x", 40))
s:baseline(mirror.collect(u, f))
logs = {}
full = s:fullMessages()
t.check(#full == 2 and full[2].args.truncated == true and count("error: full snapshot does not fit") == 1, "oversized full is truncated and logged")
deliver(c, full)
t.check(c:view().reason == "truncated", "truncated snapshot is not used by the panel")

-- jedna polozka nad limit -> error, nie ticho
s = newServer({ max_bytes = 1024, dp = 100, fp = 200 })
c = newClient()
u, f = makeState(2, 1)
f.influence.st1.pad = string.rep("y", 3000)
logs = {}
s:baseline(mirror.collect(u, f))
t.check(count("entry 'i/st1' is too large") == 1, "oversized entry is logged as an error")
deliver(c, s:fullMessages())
t.check(c:view().reason == "incomplete", "dropped entry marks the mirror incomplete (request path)")
s:publish(mirror.collect(u, f))
t.check(count("entry 'i/st1' is too large") == 1, "oversized entry is logged once")

-- ---------------------------------------------------------------------------------------------
-- Integracia: sb2_universe_host + fake sietove API
-- ---------------------------------------------------------------------------------------------
local function deepCopy(x)
  if type(x) ~= "table" then return x end
  local o = {}
  for k, y in pairs(x) do o[k] = deepCopy(y) end
  return o
end
local function newApi()
  local files = {}
  return { files = files, get = function(k) return deepCopy(files[k]) end, set = function(k, v) files[k] = deepCopy(v) end,
    keys = function() local o = {}; for k in pairs(files) do o[#o + 1] = k end; return o end, flush = function() end }
end
local ctx = ed.buildContext({ log = log })
local day_seconds = ctx.ecfg.tick_realtime_seconds
local wall = 1000000
local net_state
local function newNet(clients)
  net_state = { broadcasts = {}, sent = {}, clients = clients or {}, reject = false }
  return {
    broadcast = function(name, args)
      if net_state.reject then return 0 end
      net_state.broadcasts[#net_state.broadcasts + 1] = { name = name, args = args }
      local n = 0
      for _, supports in pairs(net_state.clients) do if supports then n = n + 1 end end
      return n
    end,
    sendToClient = function(id, name, args)
      if not net_state.clients[id] then return false end
      net_state.sent[#net_state.sent + 1] = { id = id, name = name, args = args }
      return true
    end,
    supports = function(id) return net_state.clients[id] == true end,
    isConnected = function(id) return net_state.clients[id] ~= nil end,
  }
end
local function newHost(net, cfg_over)
  local api = newApi()
  local cell = { v = nil }
  local inner = storage.newModStorageBackend({ api = api, log = log,
    marker = host_mod.newConfigMarker({ get = function() return deepCopy(cell.v) end, set = function(_, v) cell.v = deepCopy(v) end }) })
  local c2 = deepCopy(cfg)
  for k, v in pairs(cfg_over or {}) do c2[k] = v end
  local seq = 0
  return host_mod.new({ inner = inner, backend = storage.newUniverseBackend(inner), ctx = ctx, cfg = c2, log = log,
    make_seed = function() seq = seq + 1; return "seed" .. seq end, make_uid = function() return "uid00001" end,
    clock = function() return wall end, net = net })
end
local function tick(h, seconds) for _ = 1, seconds do wall = wall + 1; h:update() end end

-- bez net: zrkadlo vypnute, vsetko ostatne ako predtym
logs = {}
local hn = newHost(nil)
t.check(hn:init() and hn.mirror == nil and hn:statusReply().mirror == nil, "no net API -> mirror disabled, status has no mirror")
tick(hn, day_seconds + 5)
hn:acceptConnection(1)
t.check(hn.state == "running", "host without net API works as before")

-- s net: vanilla klient 2 nedostane nic
logs = {}
local net = newNet({ [1] = true, [2] = false })
local h = newHost(net)
t.check(h:init() and h.mirror ~= nil and h:statusReply().mirror.seq == 0 and h:statusReply().mirror.version == 1, "net API -> mirror running, status advertises it")
h:acceptConnection(1)
h:acceptConnection(2)
t.check(#net_state.sent == 1 and net_state.sent[1].id == 1 and net_state.sent[1].name == MIRROR.full, "joining OSB client gets a full snapshot, vanilla client none")
t.check(count("client 2 does not support broadcast") == 1 and count("mirror full snapshot to client 1") == 1, "join logged")
local jc = newClient()
deliver(jc, { { name = net_state.sent[1].name, args = net_state.sent[1].args } })
t.check(jc:view().ok and #jc:view().stations == 0, "join snapshot is a valid empty mirror")

-- register stanice -> dirty, throttle, potom delta
local reg = h:handleMessage(proto.UMSG.register, { station_id = "stA", info = { world_coords = { 1, 2, 3 } } })
t.check(reg.ok and reg.new, "station registered")
tick(h, 1)
t.check(#net_state.broadcasts == 1 and net_state.broadcasts[1].name == MIRROR.delta, "first change is broadcast right away")
h:handleMessage(proto.UMSG.register, { station_id = "stB", info = { world_coords = { 4, 5, 6 } } })
tick(h, 3)
t.check(#net_state.broadcasts == 1, "next change is throttled (no broadcast inside the throttle window)")
tick(h, cfg.mirror_throttle_seconds)
t.check(#net_state.broadcasts == 2, "throttled delta broadcast after the window")
deliver(jc, { net_state.broadcasts[1], net_state.broadcasts[2] })
t.check(jc:view().ok and #jc:view().stations == 2 and jc:view("stA").station.registered, "client mirror knows the new station")
local nb = #net_state.broadcasts
tick(h, cfg.mirror_throttle_seconds * 3)
t.check(#net_state.broadcasts == nb, "no change -> no broadcast (idle ticks cost nothing)")

-- denny krok -> okamzity delta, klientsky pohlad zodpoveda serveru
tick(h, day_seconds)
t.check(#net_state.broadcasts > nb, "daily step broadcasts a delta")
for i = nb + 1, #net_state.broadcasts do deliver(jc, { net_state.broadcasts[i] }) end
local sv = h.core:factionsView()
v = jc:view()
t.check(v.ok and v.day == sv.day and #v.stations == #sv.stations and v.state.day == sv.state.day, "client view matches the server after the day step")
local same = true
for sid, row in pairs(sv.state.influence) do
  for fid, x in pairs(row) do if v.state.influence[sid][fid] ~= x then same = false end end
end
for fid, fr in pairs(sv.state.factions) do
  if v.state.factions[fid].aggression ~= fr.aggression then same = false end
end
t.check(same, "mirrored influence and factions equal the server state")
t.check(count("mirror seq") >= 1, "mirror publish logged")

-- resync handler
logs = {}
net_state.sent = {}
local rr = h:handleMessage(proto.UMSG.mirrorResync, { client_id = 1, reason = "gap" })
t.check(rr.ok and rr.parts == #net_state.sent and net_state.sent[1].args.seq == h.mirror.seq, "resync -> full snapshot at the current seq")
rr = h:handleMessage(proto.UMSG.mirrorResync, { client_id = 1 })
t.check(rr.ok == false and rr.reason == "throttled", "repeated resync is throttled")
wall = wall + cfg.mirror_server_resync_cooldown_seconds + 1
t.check(h:handleMessage(proto.UMSG.mirrorResync, { client_id = 1 }).ok, "resync allowed after the cooldown")
t.check(h:handleMessage(proto.UMSG.mirrorResync, { client_id = 77 }).reason == "unknown_client", "resync for an unknown client refused")
t.check(h:handleMessage(proto.UMSG.mirrorResync, { client_id = 2 }).reason == "unsupported_client", "resync for a vanilla client refused")
t.check(h:handleMessage(proto.UMSG.mirrorResync, {}, 1).ok == false and h:handleMessage(proto.UMSG.mirrorResync, {}).reason == "bad_request",
  "client id falls back to the calling connection")
h:doDisconnection(1)
t.check(h.mirror_clients[1] == nil, "disconnect forgets the client")

-- broadcast odmietnuty enginom -> error + reset marker (nie ticho)
logs = {}
net = newNet({ [5] = true })
h = newHost(net)
h:init()
h:acceptConnection(5)
net_state.reject = true
tick(h, day_seconds + 2)
t.check(count("mirror broadcast seq") >= 1 and count("was rejected") >= 1, "rejected broadcast logged as an error")
net_state.reject = false

-- vypnute cez config
local hd = newHost(newNet({ [1] = true }), { mirror_enabled = false })
hd:init()
t.check(hd.mirror == nil and hd:statusReply().mirror == nil and hd:handleMessage(proto.UMSG.mirrorResync, { client_id = 1 }).reason == "mirror_off",
  "mirror_enabled=false disables everything")

-- start po cakani na migraciu: uz pripojeny klient dostane full
net = newNet({ [3] = true })
local ha = newHost(net, { migration_grace_seconds = 5 })
ha.env.await_migration = true
local ha2 = host_mod.new({ inner = ha.env.inner, backend = ha.env.backend, ctx = ctx, cfg = ha.env.cfg, log = log,
  make_seed = ha.env.make_seed, make_uid = ha.env.make_uid, clock = function() return wall end, net = net, await_migration = true })
t.check(ha2:init() and ha2.state == "awaiting", "host awaits migration")
ha2:acceptConnection(3)
t.check(#net_state.sent == 0, "no snapshot while awaiting migration")
tick(ha2, 6)
t.check(ha2.state == "running" and #net_state.sent >= 1 and net_state.sent[1].id == 3, "connected client gets a full snapshot when the host starts")

t.finish()
