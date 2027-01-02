-- mod/tests/sb2_living_galaxy_test.lua - cerstva hra bez admin prikazov: dodavane configy, tri auto
-- stanice z obchodnikov (bez rasy) v systemoch bezne vzdialenych (~9-30 jednotiek), iba odohrany cas.
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local storage = require("sb2_storage")
local proto = require("sb2_host_protocol")
local ed = require("sb2_economy_day")
local auto = require("sb2_auto_station")
local host_mod = require("sb2_universe_host")
local job_host = require("sb2_job_host")
local job_config = require("sb2_job_config")
local orbital_host = require("sb2_orbital_host")

local function deepCopy(v)
  if type(v) ~= "table" then return v end
  local o = {}
  for k, x in pairs(v) do o[k] = deepCopy(x) end
  return o
end

local errors = {}
local function log(m, level) if level == "error" then errors[#errors + 1] = m end end

local auto_cfg = auto.loadConfig()
local ctx = ed.buildContext({ log = log })
local day_seconds = ctx.ecfg.tick_realtime_seconds

-- species obchodnika -> rasa stanice
t.check(auto.stationInfo(auto_cfg, { species = "apex" }).home_race == "apex", "merchant species becomes home_race")
t.check(auto.homeRace(ctx.factions, "s", "st", "floran") == "floran", "faction race is kept")
local picked = auto.homeRace(ctx.factions, "s", "st", "penguin")
t.check(picked == auto.homeRace(ctx.factions, "s", "st", nil), "unknown race: same seeded pick as no race")
local races = {}
for i = 1, 60 do races[auto.homeRace(ctx.factions, "seed", "st_" .. i, nil)] = true end
local n_races = 0
for _ in pairs(races) do n_races = n_races + 1 end
t.check(n_races >= 5, "seeded pick spreads over factions (" .. n_races .. ")")

local files, marker = {}, {}
local api = { get = function(k) return deepCopy(files[k]) end, set = function(k, v) files[k] = deepCopy(v) end,
  keys = function() local o = {}; for k in pairs(files) do o[#o + 1] = k end; return o end, flush = function() end }
local inner = storage.newModStorageBackend({ api = api, log = log, marker = host_mod.newConfigMarker(
  { get = function() return deepCopy(marker.v) end, set = function(_, v) marker.v = deepCopy(v) end }) })
local wall = 1000000
local h = host_mod.new({ inner = inner, backend = storage.newUniverseBackend(inner), ctx = ctx, cfg = proto.loadConfig(),
  auto_cfg = auto_cfg, log = log, make_seed = function() return "living-seed" end,
  make_uid = function() return "uid00001" end, clock = function() return wall end,
  make_jobs = function(get_log, get_sources)
    return job_host.new({ inner = inner, cfg = job_config.load(), factions = ctx.factions, log = log,
      get_log = get_log, sources = get_sources, money_mult = function() return 1 end })
  end,
  make_orbital = function(get_log, get_power)
    return orbital_host.new({ inner = inner, factions = ctx.factions, log = log, get_log = get_log,
      day_seconds = day_seconds, tier_of = function() return nil end, item_exists = function() return true end })
  end })
t.check(h:init() == true and h.orbital ~= nil and h.jobs ~= nil, "fresh host with job board and orbital events")
t.check(h.orbital:autoSpawn() == true, "orbital events spawn by default")

-- tri navstivene obchody; ziadny admin prikaz od tohto bodu
local coords = { { 0, 0, 0 }, { 11, 4, 0 }, { -6, 27, 0 } }
for i = 1, 3 do
  local r = h:handleMessage(proto.UMSG.register, { station_id = "world_" .. i, origin = auto.ORIGIN,
    info = { world_coords = coords[i] } })
  t.check(r.ok == true, "merchant station " .. i .. " registered")
end
local u = h.core.universe
for i = 1, #u.known_stations do u.known_stations[i].snapshot_day = h.core:day() end  -- obchodnik = dorucenie
h.core.dirty.stations = true

local function play(days)
  for _ = 1, math.floor(days * day_seconds) do wall = wall + 1; h:update() end
  h.core:finishDay()
end
play(2.1)  -- prva hodina hry
t.check(h.core:day() == 2, "two economy days in the first hour")
t.check(#u.trade_flows >= 1, "convoys leave on their own (" .. #u.trade_flows .. ")")
local between = false
for i = 1, #u.trade_flows do
  if u.trade_flows[i].source_station ~= u.trade_flows[i].dest_station then between = true end
end
t.check(between, "convoys run between systems")
local jobs = h.jobs.state.jobs
t.check(next(jobs) ~= nil, "job board posts on its own")
play(8)
local cards = 0
for _ in pairs(h.orbital.state.events) do cards = cards + 1 end
t.check(cards >= 1, "an orbital event appears without /sb2 oe (" .. cards .. ")")
t.check(#errors == 0, "no errors: " .. tostring(errors[1]))

t.finish()
