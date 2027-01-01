-- mod/tests/bench/bench_common.lua – shared part of the CPU benchmark (tools/bench_lua.py).
-- Not a test: fake engine, realistic universe fixture built through the REAL universe host wiring
-- (sb2_universe_host.engineHooks) and the timing helpers. Numbers: docs/performance-baseline.md.
-- Globals provided by the runner: SB2_TEST_CONFIGS, BENCH_CLOCK() -> seconds, BENCH_SCALE (0..1]
-- Lua 5.1 compatible.
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;./mod/tests/bench/?.lua;" .. package.path

local real_require = require
require = function(name)
  local module = string.match(name, "^/scripts/(.-)%.lua$")
  return real_require(module or name)
end

local B = {}
local clock = BENCH_CLOCK
B.clock = clock

-- ---------------------------------------------------------------------------------------------
-- Fake engine. Value copies at the engine boundary are done natively by the game; here they are a Lua
-- deep copy, so their time is measured separately (B.boundary) and subtracted from every sample.
-- ---------------------------------------------------------------------------------------------
B.boundary = 0

local function deepCopy(v)
  if type(v) ~= "table" then return v end
  local o = {}
  for k, x in pairs(v) do o[k] = deepCopy(x) end
  return o
end
B.deepCopy = deepCopy

local function marshal(v)
  local t0 = clock()
  local out = deepCopy(v)
  B.boundary = B.boundary + (clock() - t0)
  return out
end
B.marshal = marshal

B.wall = 1000000
os.time = function() return B.wall end

B.storage, B.config_store, B.handlers, B.log_errors = {}, {}, {}, {}
local uuid_seq = 0

sb = {
  logInfo = function() end,
  logWarn = function() end,
  logError = function(fmt, ...) B.log_errors[#B.log_errors + 1] = tostring(fmt) end,
  makeUuid = function() uuid_seq = uuid_seq + 1; return string.format("%08x%024x", uuid_seq * 2654435761 % 4294967296, uuid_seq) end,
}
root = {
  assetJson = function(p) return SB2_TEST_CONFIGS[p] end,
  assetExists = function() return true end,
  itemConfig = function(name)
    return { directory = "/items/", config = { price = 10 + #tostring(type(name) == "table" and name.name or name) * 7,
      shortdescription = "Item " .. tostring(type(name) == "table" and name.name or name), itemTags = {} } }
  end,
  imageSize = function() return { 16, 16 } end,
  getModStorage = function(k) return marshal(B.storage[k]) end,
  setModStorage = function(k, v) B.storage[k] = marshal(v) end,
  modStorageKeys = function() local o = {}; for k in pairs(B.storage) do o[#o + 1] = k end; return o end,
  flushModStorage = function() end,
  modStorageLimit = function() return 33554432 end,
  modStorageUsage = function() return 2000000 end,
  getConfiguration = function(k) return marshal(B.config_store[k]) end,
  setConfiguration = function(k, v) B.config_store[k] = marshal(v) end,
}

B.players = {}
for i = 1, 8 do B.players[i] = { id = i, uuid = string.format("uuid%02d", i), name = "Player" .. i } end

universe = {
  clientIds = function() local o = {}; for i = 1, 4 do o[i] = i end; return o end,
  uuidForClient = function(id) return B.players[id] and B.players[id].uuid end,
  clientNick = function(id) return B.players[id] and B.players[id].name end,
  isAdmin = function() return true end,
  broadcast = function(_, args) marshal(args); return 4 end,
  sendToClient = function(_, _, args) marshal(args); return true end,
  clientSupportsBroadcast = function() return true end,
  isConnectedClient = function() return true end,
}
message = { setHandler = function(name, fn) B.handlers[name] = fn end }
script = { setUpdateDelta = function() end }

-- ---------------------------------------------------------------------------------------------
-- Timing
-- ---------------------------------------------------------------------------------------------
B.results = {}
local scale = BENCH_SCALE or 1

local function percentile(sorted, p)
  local i = math.ceil(p * #sorted)
  if i < 1 then i = 1 end
  return sorted[i]
end

local function record(group, name, gc, samples, extra)
  table.sort(samples)
  B.results[#B.results + 1] = { group = group, name = name, gc = gc, n = #samples,
    median = percentile(samples, 0.5) * 1000, p99 = percentile(samples, 0.99) * 1000,
    max = samples[#samples] * 1000, note = extra or "" }
end

-- Measures fn() `n` times. opts.prepare(i) runs outside the measured part; opts.gc: "both" (default),
-- "stop" or "run". Very cheap calls are batched (opts.batch) and reported per call.
function B.measure(group, name, n, fn, opts)
  opts = opts or {}
  n = math.max(3, math.floor(n * scale))
  local batch = opts.batch or 1
  for _, gc in ipairs(opts.gc == nil and { "stop", "run" } or { opts.gc }) do
    collectgarbage("collect")
    local samples = {}
    for i = 1, n do
      if opts.prepare then opts.prepare(i) end
      if gc == "stop" then
        if i % (opts.collect_every or 1) == 0 then collectgarbage("collect") end
        collectgarbage("stop")
      end
      local b0 = B.boundary
      local t0 = clock()
      for j = 1, batch do fn(i, j) end
      local t = clock() - t0 - (B.boundary - b0)
      if gc == "stop" then collectgarbage("restart") end
      samples[#samples + 1] = t / batch
    end
    record(group, name, gc, samples, opts.note)
  end
end

-- Records externally collected samples (seconds)
function B.add(group, name, gc, samples, note)
  if #samples > 0 then record(group, name, gc, samples, note) end
end

B.sizes = {}
function B.size(name, value, note)
  local storage = require("sb2_storage")
  local bytes = 0
  if type(value) == "number" then bytes = value
  elseif value ~= nil then bytes = storage.estimateJsonSize(value) end
  B.sizes[#B.sizes + 1] = { name = name, kb = bytes / 1024, note = note or "" }
end

-- ---------------------------------------------------------------------------------------------
-- Fixture: universe host with all subsystems + N visited stations
-- ---------------------------------------------------------------------------------------------
local RACES = { "human", "apex", "floran", "hylotl", "avian", "glitch", "novakid" }

function B.send(name, args, caller)
  local proto = require("sb2_host_protocol")
  local h = B.handlers[proto.UMSG[name]]
  assert(h, "no handler " .. tostring(name))
  return h(caller or 1, false, args)
end

local function agentEnv(sid)
  local store = B.worlds[sid]
  local ctx = B.agent_ctx
  local backend = {
    name = "worldProperty",
    load = function(k) return require("sb2_storage").normalizeLoaded(marshal(store[k])) end,
    save = function(k, v) require("sb2_storage").checkSaveable(v, k); store[k] = marshal(v) end,
    delete = function(k) store[k] = nil end, keys = function() return {} end,
  }
  return { station_id = sid, backend = backend, ctx = ctx, hcfg = B.hcfg, log = function() end,
    trade_cfg = require("sb2_trade_report").loadConfig(), bump_rev = function() end,
    base_price = function(name) return root.itemConfig(name).config.price end }
end
B.agentEnv = agentEnv

-- one world visit: hello -> relayHello -> deliver -> relayCommit (production path of sb2_agent_relay)
function B.visit(sid)
  local agent = require("sb2_station_agent")
  local env = agentEnv(sid)
  local uid = B.host.core.universe.universe_id
  local hello = agent.handleHello(env, { protocol = B.hcfg.protocol_version, uid = uid, day = B.host.core:day() })
  local r = B.send("relayHello", { reply = hello })
  if r.ok and r.deliver then
    local reply = agent.handleDeliver(env, r.args)
    assert(reply.ok, "deliver failed: " .. tostring(reply.detail))
    B.send("relayCommit", { station_id = sid, delivery_id = r.args.delivery.delivery_id, reply = reply })
  end
end

-- advance played time so that the next host update crosses into day+days
function B.nextDay(days)
  local u = B.host.core.universe
  local seconds = B.ctx.ecfg.tick_realtime_seconds
  u.clock_seconds = (B.host.core:day() + (days or 1)) * seconds - 0.5
end

function B.tick()
  B.wall = B.wall + 1
  B.host:update()
end

-- is a day still being computed (sliced day, or catch-up days left)?
local function dayPending()
  local core = B.host.core
  if core.dayInProgress ~= nil and core:dayInProgress() then return true end
  return core:day() < math.floor(core.universe.clock_seconds / B.ctx.ecfg.tick_realtime_seconds)
end

-- run updates until the new day(s) are finished
function B.tickDay()
  local guard = 0
  repeat B.tick(); guard = guard + 1 until not dayPending() or guard > 100000
end

-- like B.measure, but for work spread over several updates: reports the LONGEST single update of each
-- run (the frame hitch), the total CPU time of all its updates and the number of updates
function B.measureDay(group, name, n, start, opts)
  opts = opts or {}
  n = math.max(3, math.floor(n * scale))
  for _, gc in ipairs(opts.gc == nil and { "stop", "run" } or { opts.gc }) do
    collectgarbage("collect")
    local longest, total, updates = {}, {}, 0
    for i = 1, n do
      if opts.prepare then opts.prepare(i) end
      collectgarbage("collect")
      if gc == "stop" then collectgarbage("stop") end
      local max, sum, guard = 0, 0, 0
      local function timed(fn)
        local b0, t0 = B.boundary, clock()
        fn()
        local t = clock() - t0 - (B.boundary - b0)
        sum, updates = sum + t, updates + 1
        if t > max then max = t end
      end
      timed(start or B.tick)
      while dayPending() and guard < 100000 do timed(B.tick); guard = guard + 1 end
      if gc == "stop" then collectgarbage("restart") end
      longest[#longest + 1], total[#total + 1] = max, sum
    end
    record(group, name .. " [longest update]", gc, longest, "updates per run: " .. math.floor(updates / n + 0.5))
    record(group, name .. " [all updates]", gc, total)
  end
end

function B.trade(sid, i)
  local u = B.host.core.universe
  local p = B.players[(i % 4) + 1]
  B.send("repTrade", { v = 1, report_id = "r" .. sid .. ":" .. i, station_id = sid, kind = (i % 2 == 0) and "buy" or "sell",
    player = { uuid = p.uuid, name = p.name }, lines = { { item = "titaniumore", total = 200 + i % 50 } }, rep_lines = {},
    day = u.economy_last_day })
end

function B.build(stations, warmup_days)
  local host_mod = require("sb2_universe_host")
  local orig_new = host_mod.new
  host_mod.new = function(env) B.env = env; B.host = orig_new(env); return B.host end
  local orig_ctx = require("sb2_economy_day").buildContext
  host_mod.engineHooks.init()
  if B.host and B.host.state == "awaiting" then
    B.wall = B.wall + 1000
    B.host:update()
  end
  assert(B.host and B.host.state == "running", "universe host did not start: " .. tostring(B.log_errors[1]))
  B.ctx = B.host.core.ctx
  B.cfg = B.env.cfg
  B.hcfg = B.env.cfg
  B.agent_ctx = orig_ctx({})
  B.worlds, B.station_ids = {}, {}
  for i = 1, stations do
    local x, y = ((i - 1) % 10) * 3, math.floor((i - 1) / 10) * 3
    local sid = string.format("CelestialWorld_%d_%d_-7_%d", x * 1000, y * 1000, (i % 6) + 1)
    B.station_ids[i] = sid
    B.worlds[sid] = {}
    local r = B.send("register", { station_id = sid, info = { home_race = RACES[(i % #RACES) + 1],
      world_coords = { x, y, -7 }, display_name = "Station " .. i } })
    assert(r.ok, "register failed: " .. tostring(r.detail or r.reason))
  end

  -- players, company with a ledger, contracts
  for i = 1, 8 do
    B.send("repHello", { v = 1, uuid = B.players[i].uuid, name = B.players[i].name, race = RACES[(i % #RACES) + 1] })
  end
  local function who(i) return { uuid = B.players[i].uuid, name = B.players[i].name } end
  local r = B.send("companyCreate", { v = 1, player = who(1), name = "Bench Company", emblem = "anchor", color = "gold" }, 1)
  assert(r.ok, "companyCreate: " .. tostring(r.reason))
  for i = 2, 4 do
    local inv = B.send("companyInvite", { v = 1, player = who(1), target = B.players[i].uuid }, 1)
    assert(inv.ok, "invite: " .. tostring(inv.reason))
    local join = B.send("companyJoin", { v = 1, player = who(i), invite_id = inv.invite_id }, i)
    assert(join.ok, "join: " .. tostring(join.reason))
  end
  r = B.send("companyAdmin", { v = 1, player = who(1), op_id = "seed", amount = 9000000, uuids = { B.players[1].uuid } }, 1)
  assert(r.ok, "companyAdmin: " .. tostring(r.reason))
  B.who = who

  for d = 1, warmup_days do
    B.nextDay(1)
    B.tickDay()
    assert(B.host.state == "running", "host failed on warmup day " .. d .. ": " .. tostring(B.host.core.error))
    for i = 1, stations do
      if (i + d) % 3 == 0 then B.visit(B.station_ids[i]) end
    end
    for i = 1, 4 do B.trade(B.station_ids[((d * 7 + i) % stations) + 1], d * 10 + i) end
    -- ledger rows + investments (each day a few money movements of a small co-op group)
    for i = 1, 6 do B.host.company:credit(100 + i, "contract", "bench:" .. d .. ":" .. i, "bench") end
    for i = 1, 4 do
      B.send("powerInvest", { v = 1, op_id = "inv" .. d .. ":" .. i, uuid = B.players[i].uuid, name = B.players[i].name,
        station_id = B.station_ids[((d + i) % stations) + 1], px = 500 }, i)
    end
    if d % 3 == 0 then
      B.send("contractPost", { uuids = { B.players[1].uuid }, station_id = B.station_ids[(d % stations) + 1] })
    end
  end
  -- player power P1 (docs/player-power.md): the company owns a few stations with a 20 % tariff and every active
  -- faction holds a grievance, so the measured days run the rules C1-C9, blockades, raids and tariff events
  local P = B.host.power
  if P ~= nil and type(P.command) == "function" then
    local core = B.host.core
    local admin = { uuid = B.players[1].uuid, admin = true }
    for k = 1, math.min(4, stations) do
      local sid = B.station_ids[(k * 5) % stations + 1]
      P:status(core.universe, core.faction, core:day(), { uuid = B.players[1].uuid, station_id = sid })
      admin.words = { "take" }; P:command(core.universe, core.faction, core:day(), admin)
      admin.words = { "tariff", "20" }; P:command(core.universe, core.faction, core:day(), admin)
    end
    for _, fid in ipairs(require("sb2_faction_state").activeIds(core.faction, B.ctx.factions)) do
      admin.words = { "grievance", fid, "90" }; P:command(core.universe, core.faction, core:day(), admin)
    end
    P:save()
  end
  -- player power P2 (docs/player-power.md 9, 10): a company fleet with active orders of every kind, so the measured
  -- days resolve orders (sources, odds, rolls, effects), pay upkeep and answer the escort cover of arriving convoys
  local F = P ~= nil and type(P.fleet) == "function" and P:fleet() or nil
  if F ~= nil then
    local core = B.host.core
    local admin = { uuid = B.players[1].uuid, admin = true }
    local co_state = B.host.company:getState()
    local co = { api = require("sb2_company"), state = co_state, host = B.host.company, exists = true }
    local types = { "escort", "patrol", "freighter", "heavy", "escort", "patrol", "escort", "patrol" }
    for k = 1, #types do
      admin.words = { "fleet", "give", types[k] }; F:command(core.universe, core.faction, core:day(), admin, co)
    end
    local ids = {}
    for id in pairs(F.state.ships) do ids[#ids + 1] = id end
    table.sort(ids, function(a, b) return F.state.ships[a].seq < F.state.ships[b].seq end)
    local S = B.station_ids
    local owned = nil
    for sid2, st in pairs(P.state.stations) do if st.owned_since ~= nil and owned == nil then owned = sid2 end end
    local plans = {
      { type = "escort", ships = { ids[1] }, from = S[1], to = S[math.min(2, stations)], days = 5 },
      { type = "patrol", ships = { ids[2] }, target = S[math.min(3, stations)], days = 7 },
      { type = "haul", ships = { ids[3] }, from = S[1], to = S[math.min(4, stations)], days = 7 },
      { type = "escort", ships = { ids[5] }, from = S[math.min(5, stations)], to = S[math.min(6, stations)], days = 5 },
      { type = "patrol", ships = { ids[6] }, target = S[math.min(7, stations)], days = 7 },
      owned and { type = "guard", ships = { ids[7] }, target = owned } or nil,
    }
    for k, plan in pairs(plans) do
      plan.v, plan.uuid = 1, B.players[1].uuid
      local pv = F:message("preview", core.universe, core.faction, core:day(), plan, co)
      if pv.ok then
        plan.op_id, plan.odds = "bench-order-" .. k, pv.odds
        F:message("issue", core.universe, core.faction, core:day(), plan, co)
      end
    end
    P:save()
  end
  -- fresh deliveries so that every station has a market state and a snapshot
  for i = 1, stations do B.visit(B.station_ids[i]) end
  return B
end

return B
