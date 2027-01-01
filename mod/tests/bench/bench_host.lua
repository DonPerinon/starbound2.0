-- mod/tests/bench/bench_host.lua – universe host: ticks, day step and phases, catch-up,
-- messages, serialization, station agent (tools/bench_lua.py).
package.path = "./mod/tests/bench/?.lua;" .. package.path
local B = require("bench_common")
B.build(BENCH_STATIONS, BENCH_WARMUP)

local clock = B.clock
local host, core, ctx = B.host, B.host.core, B.ctx
local N = BENCH_STATIONS
local storage = require("sb2_storage")
local days = N >= 100 and 12 or 30

-- ---------------------------------------------------------------------------------------------
-- Phase instrumentation: wrap public functions, accumulate seconds per measured day
-- ---------------------------------------------------------------------------------------------
local acc, order, restore = {}, {}, {}
local function wrap(label, tbl, name)
  if tbl == nil or type(tbl[name]) ~= "function" then return end
  local own, fn = rawget(tbl, name), tbl[name]
  if acc[label] == nil then acc[label] = 0; order[#order + 1] = label end
  tbl[name] = function(...)
    local b0, t0 = B.boundary, clock()
    local r = { fn(...) }
    acc[label] = acc[label] + (clock() - t0 - (B.boundary - b0))
    return (table.unpack or unpack)(r, 1, 4)
  end
  restore[#restore + 1] = function() tbl[name] = own end
end

local function instrument()
  local tf, supply, rules, fs = require("sb2_trade_flow"), require("sb2_supply"), require("sb2_faction_rules"),
    require("sb2_faction_state")
  wrap("trade flow (scheduleDay)", tf, "scheduleDay")
  wrap("  of it: arrivals", tf, "resolveArrivals")
  wrap("  of it: inbox cap", tf, "enforceInboxCap")
  wrap("  trade presence (FIS context)", tf, "tradePresence")
  wrap("supply + chains", supply, "universeDay")
  wrap("factions (FIS dayTick)", rules, "dayTick")
  wrap("faction event prune", fs, "prune")
  wrap("contracts: before FIS", ctx.contracts, "beforeFaction")
  wrap("contracts: after FIS", ctx.contracts, "afterFaction")
  wrap("reputation", ctx.reputation, "afterFaction")
  wrap("bounty: before FIS", ctx.bounty, "beforeFaction")
  wrap("bounty: after FIS", ctx.bounty, "afterFaction")
  wrap("player power: before FIS", ctx.power, "beforeFaction")
  wrap("player power: after FIS", ctx.power, "afterFaction")
  local fleet = ctx.power ~= nil and ctx.power.fleet and ctx.power:fleet() or nil
  wrap("  of it: fleet orders (P2, before FIS)", fleet, "beforeFaction")
  wrap("  of it: fleet upkeep (P2, after FIS)", fleet, "afterFaction")
  wrap("company: day ledger rows (one commit)", host.company, "commit")
  wrap("event log: day emit", ctx, "event_sink")
  wrap("event log: flush", host.events, "flush")
  wrap("event log: sync", host.events, "sync")
  wrap("save: economy + factions (core:flush)", core, "flush")
  wrap("save: bounty", host.bounty, "save")
  wrap("save: reputation", host.reputation, "save")
  wrap("save: contracts", host.contracts, "save")
  wrap("save: smuggling", host.smuggling, "save")
  wrap("save: power", host.power, "save")
  wrap("  of it: save fleet (P2)", fleet, "save")
  wrap("company tick", host.company, "tick")
  wrap("almanac tick", host.almanac, "tick")
  wrap("mirror publish (collect + delta)", host.mirror, "publish")
  wrap("  mirror collect", require("sb2_mirror"), "collect")
end

local function visitThird(d)
  for i = 1, N do
    if (i + d) % 3 == 0 then B.visit(B.station_ids[i]) end
  end
end

-- whole day update, no instrumentation
for _, gc in ipairs({ "stop", "run" }) do
  B.measureDay("day", "host update on a new day", days, nil, { gc = gc, prepare = function(i)
    visitThird(i)
    B.nextDay(1)
  end })
end

-- phases (instrumented run)
do
  instrument()
  local samples = {}
  for i = 1, days do
    visitThird(i)
    B.nextDay(1)
    for k in pairs(acc) do acc[k] = 0 end
    collectgarbage("collect")
    collectgarbage("stop")
    B.tickDay()
    collectgarbage("restart")
    for _, label in ipairs(order) do
      samples[label] = samples[label] or {}
      table.insert(samples[label], acc[label])
    end
  end
  for i = #restore, 1, -1 do restore[i]() end
  for _, label in ipairs(order) do B.add("phase", label, "stop", samples[label]) end
end

B.measureDay("day", "catch-up: 5 days", N >= 100 and 5 or 10, nil, { prepare = function() B.nextDay(5) end })
B.measureDay("day", "catch-up: 100 days away (window 5)", 4, nil, { prepare = function() B.nextDay(100) end })
B.measureDay("day", "admin advance day (/sb2 day)", days, function()
  assert(B.send("advanceDay", { uuids = { B.players[1].uuid } }).ok)
end, { gc = "run" })

-- ---------------------------------------------------------------------------------------------
-- Ticks without a new day
-- ---------------------------------------------------------------------------------------------
-- finish the almanac job first
for _ = 1, 3000 do B.tick(); if host.almanac.job == nil then break end end
local function midDay()
  local seconds = ctx.ecfg.tick_realtime_seconds
  core.universe.clock_seconds = core:day() * seconds + 100
end
midDay()
B.measure("tick", "host update, idle (no day, no autosave)", 300, B.tick, { collect_every = 50,
  prepare = function() midDay(); core.last_save = core.now + 1000; host.mirror_dirty = false end })
B.measure("tick", "host update, autosave tick (every 60 s)", 60, B.tick, {
  prepare = function() midDay(); core.last_save = -1e9 end })
B.measure("tick", "host update, mirror publish tick (dirty)", 60, B.tick, {
  prepare = function() midDay(); core.last_save = core.now + 1000; host.mirror_dirty, host.mirror_wait = true, 0 end })

-- almanac: one forecast job, one slice per update
do
  local slices, jobs = {}, N >= 100 and 3 or 6
  local almanac = host.almanac
  for _ = 1, jobs do
    almanac.forecast, almanac.failed_day, almanac.job = nil, nil, nil
    midDay()
    almanac:request(core, { v = 1, station_id = B.station_ids[1] })
    local guard = 0
    while almanac.job ~= nil and guard < 100000 do
      local t0 = clock()
      almanac:tick(core)
      slices[#slices + 1] = clock() - t0
      guard = guard + 1
    end
  end
  B.add("tick", "almanac forecast slice (budget 1 ms)", "run", slices,
    "slices per job: " .. math.floor(#slices / jobs))
end

-- ---------------------------------------------------------------------------------------------
-- Messages (player actions, handled on the universe server)
-- ---------------------------------------------------------------------------------------------
local sid = B.station_ids[1]
local function msg(label, name, args, n, caller)
  B.measure("message", label, n or 40, function(i)
    B.send(name, type(args) == "function" and args(i) or args, caller)
  end, { gc = "run", prepare = function() B.wall = B.wall + 3 end })
end
msg("getFactions", "factions", {})
msg("register (known station)", "register", { station_id = sid, info = {} })
msg("eventLog first page (limit 40)", "eventLog", { limit = 40 })
msg("eventLog boss page (prefix)", "eventLog", { prefix = "boss.", limit = 100 })
msg("eventLog faction page (prefix)", "eventLog", { prefix = "faction.", limit = 100 })
msg("contracts list", "contracts", { uuid = B.players[1].uuid })
msg("reputation view", "reputation", {})
msg("repTrade (player trade)", "repTrade", function(i)
  return { v = 1, report_id = "bench-msg-" .. i .. "-" .. B.wall, station_id = sid, kind = "sell",
    player = { uuid = B.players[2].uuid, name = "Player2" }, lines = { { item = "titaniumore", total = 300 } },
    rep_lines = {} }
end)
msg("bountyOffers", "bountyOffers", {})
msg("powerStatus (territory view)", "powerStatus", { v = 1, uuid = B.players[1].uuid, station_id = sid })
msg("powerInvest", "powerInvest", function(i)
  return { v = 1, op_id = "bm" .. i .. ":" .. B.wall, uuid = B.players[1].uuid, station_id = sid, px = 100 }
end)
msg("fleetList (command console)", "fleetList", { v = 1, uuid = B.players[1].uuid, world_id = sid })
msg("orderPreview (command console)", "orderPreview", { v = 1, uuid = B.players[1].uuid, type = "patrol", ships = { "sh_8" },
  target = sid, days = 3 })
msg("companyStatus", "companyStatus", { v = 1, player = B.who(1) }, 40)
msg("companyLedger (50 rows)", "companyLedger", { v = 1, player = B.who(1), limit = 50 }, 40)
msg("companyDeposit", "companyDeposit", function(i)
  return { v = 1, player = B.who(2), op_id = "dep" .. i .. ":" .. B.wall, account = "pool", amount = 10 }
end, 20, 2)
msg("customsArrival", "customsArrival", function(i)
  return { v = 1, uuid = B.players[3].uuid, name = "Player3", station_id = sid, arrival_id = "a" .. i .. ":" .. B.wall,
    manifest = { { k = "item", name = "titaniumore", count = 50, unit = 10, tags = {} } } }
end)
msg("almanac slice for a station (cached forecast)", "almanac", { v = 1, station_id = sid })
-- one world visit split by the context that pays for it (each part is a separate engine message)
do
  local agent = require("sb2_station_agent")
  local parts = { {}, {}, {}, {} }
  local total = math.max(8, math.floor((N >= 100 and 60 or 40) * BENCH_SCALE))
  for i = 1, total do
    if (i - 1) % N == 0 then B.nextDay(1); B.tickDay() end
    local s = B.station_ids[(i % N) + 1]
    local env = B.agentEnv(s)
    collectgarbage("collect")
    local function timed(k, fn)
      local b0, t0 = B.boundary, clock()
      local r = fn()
      table.insert(parts[k], clock() - t0 - (B.boundary - b0))
      return r
    end
    local hello = timed(1, function()
      return agent.handleHello(env, { protocol = B.hcfg.protocol_version, uid = core.universe.universe_id, day = core:day() })
    end)
    local r = timed(2, function() return B.send("relayHello", { reply = hello }) end)
    if r.ok and r.deliver then
      local reply = timed(3, function() return agent.handleDeliver(env, r.args) end)
      assert(reply.ok, tostring(reply.detail))
      timed(4, function()
        return B.send("relayCommit", { station_id = s, delivery_id = r.args.delivery.delivery_id, reply = reply })
      end)
    end
  end
  B.add("visit", "1. agent hello (world server)", "run", parts[1])
  B.add("visit", "2. relayHello = prepareDelivery + flush (universe)", "run", parts[2])
  B.add("visit", "3. agent deliver = load, step, save (world server)", "run", parts[3])
  B.add("visit", "4. relayCommit = commit + flush (universe)", "run", parts[4])
end
B.measure("message", "mirrorResync (full snapshot)", 20, function()
  B.send("mirrorResync", { client_id = 1, reason = "bench" })
end, { gc = "run", prepare = function() B.wall = B.wall + 60; host.mirror_dirty = false end })

-- ---------------------------------------------------------------------------------------------
-- Station agent on the world server
-- ---------------------------------------------------------------------------------------------
do
  local agent = require("sb2_station_agent")
  local env = B.agentEnv(sid)
  local uid = core.universe.universe_id
  local key = storage.marketKey(sid, uid)
  local proto = B.hcfg.protocol_version
  B.measure("agent", "hello (load + validate market state)", 100, function()
    agent.handleHello(env, { protocol = proto, uid = uid, day = core:day() })
  end, { collect_every = 10 })
  B.measure("agent", "trade (load, apply, save)", 100, function(i)
    local line = { item = "titaniumore", count = 3, total = 120 }
    local r = agent.handleTrade(env, { protocol = proto, uid = uid, report = { v = 1,
      report_id = "w:1:" .. i .. ":" .. B.wall, station_id = sid, kind = "buy", at = i,
      player = { uuid = "uuid01", name = "P" }, lines = { line } } })
    assert(r.ok, tostring(r.reason) .. " " .. tostring(r.detail))
  end, { collect_every = 10, prepare = function() B.wall = B.wall + 1 end })
  local state = B.worlds[sid][key]
  local ed = require("sb2_economy_day")
  local step_state
  B.measure("agent", "stationStepWorld, 1 day (on visit)", 60, function()
    ed.stationStepWorld(step_state, { station_id = sid, world_seed = core.universe.world_seed, faction_mods = {},
      trade_events = {}, hook_events = {} }, step_state.day_index + 1, B.agent_ctx)
  end, { prepare = function() step_state = storage.normalizeLoaded(B.deepCopy(state)) end })
  B.measure("agent", "stationStepWorld, 5 days (on visit)", 40, function()
    ed.stationStepWorld(step_state, { station_id = sid, world_seed = core.universe.world_seed, faction_mods = {},
      trade_events = {}, hook_events = {} }, step_state.day_index + 5, B.agent_ctx)
  end, { prepare = function() step_state = storage.normalizeLoaded(B.deepCopy(state)) end })
  B.size("world property: market state of one station", state)
end

-- ---------------------------------------------------------------------------------------------
-- Serialization (universe storage, event log, ledger)
-- ---------------------------------------------------------------------------------------------
do
  local u = core.universe
  local backend = core.backend
  local key = require("sb2_trade_flow").UNIVERSE_KEY
  local tf = require("sb2_trade_flow")
  B.measure("storage", "validateUniverse", 40, function() tf.validateUniverse(u) end)
  B.measure("storage", "checkSaveable(universe)", 40, function() storage.checkSaveable(u, key) end)
  B.measure("storage", "save universe, nothing dirty (manifest only)", 40, function()
    backend.saveSections(key, u, {})
  end)
  B.measure("storage", "save universe, all sections dirty", 30, function()
    backend.saveSections(key, u, { stations = true, flows = true, inbox = true })
  end)
  B.measure("storage", "load universe (checksum verify)", 15, function() backend.load(key) end)
  B.measure("storage", "save faction state", 30, function()
    storage.saveState(backend, ctx.day_cfg.faction_state_key, core.faction)
  end)
  B.measure("storage", "mod storage size estimate of universe (only near limit)", 30, function()
    storage.estimateJsonSize(u)
  end)
  if host.events and host.events.log then
    local L = host.events.log
    B.measure("storage", "event log: append one record", 100, function(i)
      L:append({ t = "station.registered", d = core:day(), s = 1, p = { station = "Bench " .. i, race = "human" } }, true)
    end, { gc = "run" })
    B.measure("storage", "event log: flush after one append", 30, function() L:flush() end,
      { gc = "run", prepare = function(i)
        L:append({ t = "station.registered", d = core:day(), s = 1, p = { station = "B" .. i, race = "human" } }, true)
      end })
    B.measure("storage", "event log: query 40 newest", 40, function() L:query({ limit = 40 }) end, { gc = "run" })
  end

  -- sizes
  B.size("universe state (all)", u)
  B.size("  known_stations", u.known_stations)
  B.size("  trade_flows", u.trade_flows)
  B.size("  inboxes", { u.station_inbox, u.station_event_inbox })
  B.size("faction state", core.faction)
  local total, groups = 0, {}
  for k, v in pairs(B.storage) do
    local bytes = storage.estimateJsonSize(v) + #k
    total = total + bytes
    local name = k:match("^sb2/universe/(.-)__") or k:match("^sb2/universe/([%a_]+/?[%a_]*)") or k
    name = (name:gsub("[%d_/]+$", ""))
    groups[name] = (groups[name] or 0) + bytes
  end
  B.size("mod storage total (all keys)", total)
  local names = {}
  for name in pairs(groups) do names[#names + 1] = name end
  table.sort(names, function(a, b) return groups[a] > groups[b] end)
  for i = 1, math.min(12, #names) do B.size("  key group " .. names[i], groups[names[i]]) end
  if host.mirror then
    local mirror = require("sb2_mirror")
    B.measure("storage", "mirror: collect entries", 30, function()
      mirror.collect(core.universe, core.faction, host.events and host.events.log or nil, nil)
    end)
    B.size("mirror full snapshot (to a client)", host.mirror:fullMessages())
  end
end

return B
