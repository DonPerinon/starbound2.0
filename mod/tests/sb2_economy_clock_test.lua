-- mod/tests/sb2_economy_clock_test.lua – odohrany cas -> ekonomicky den (m4 doc 2.0.3)
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local clock = require("sb2_economy_clock")
local config = require("sb2_config")

local ecfg = config.load("/configs/sb2_economy.config")
local dcfg = config.load("/configs/sb2_economy_day.config")
local cfg = { tick_realtime_seconds = ecfg.tick_realtime_seconds, max_clock_step_seconds = dcfg.max_clock_step_seconds }
t.check(clock.validateConfig(cfg) == true, "shipped configs give a valid clock config")
t.check(cfg.tick_realtime_seconds == 1800 and cfg.max_clock_step_seconds > 0, "tick_realtime_seconds is the day length (1800 s)")
t.expectError(function() clock.validateConfig({ tick_realtime_seconds = 0, max_clock_step_seconds = 1 }) end, "tick_realtime_seconds", "zero day length errors")
t.expectError(function() clock.validateConfig({ tick_realtime_seconds = 10 }) end, "max_clock_step_seconds", "missing step clamp errors")

-- seconds -> day
t.check(clock.dayFromSeconds(0, cfg) == 0 and clock.dayFromSeconds(1799.9, cfg) == 0, "day 0 until the first full day")
t.check(clock.dayFromSeconds(1800, cfg) == 1 and clock.dayFromSeconds(3600 * 5, cfg) == 10, "day boundaries")
t.expectError(function() clock.dayFromSeconds(-1, cfg) end, "seconds", "negative seconds error")
t.expectError(function() clock.dayFromSeconds(0 / 0, cfg) end, "seconds", "NaN seconds error")
t.expectError(function() clock.dayFromSeconds(math.huge, cfg) end, "seconds", "infinite seconds error")
t.check(clock.secondsAtDay(3, cfg) == 5400, "secondsAtDay")
t.expectError(function() clock.secondsAtDay(1.5, cfg) end, "integer", "fractional day errors")

-- ensure: new universe starts at 0, old state is seeded from its last simulated day
local u = {}
t.check(clock.ensure(u, cfg) == 0 and u.clock_seconds == 0, "empty universe starts at 0 s")
local old = { economy_last_day = 100, current_day = 90 }
t.check(clock.ensure(old, cfg) == 100 * 1800, "old universe seeded from economy_last_day (never below simulated day)")
local only_current = { current_day = 7 }
t.check(clock.ensure(only_current, cfg) == 7 * 1800, "falls back to current_day")
t.expectError(function() clock.ensure({ clock_seconds = -5 }, cfg) end, "clock_seconds", "negative stored clock errors")
t.expectError(function() clock.ensure({ clock_seconds = "x" }, cfg) end, "clock_seconds", "non-number stored clock errors")

-- advance
u = { clock_seconds = 1799 }
local r = clock.advance(u, 1, cfg)
t.check(r.day == 1 and r.seconds == 1800 and r.applied == 1 and r.reason == nil, "advance crosses the day boundary")
r = clock.advance(u, 0.5, cfg)
t.check(r.day == 1 and u.clock_seconds == 1800.5, "advance inside a day keeps the day")
r = clock.advance(u, cfg.max_clock_step_seconds * 100, cfg)
t.check(r.reason == "clamped" and r.applied == cfg.max_clock_step_seconds, "huge dt is clamped and reported")
local before = u.clock_seconds
r = clock.advance(u, -3, cfg)
t.check(r.reason == "negative_dt" and r.applied == 0 and u.clock_seconds == before, "negative dt moves nothing and is reported")
t.expectError(function() clock.advance(u, 0 / 0, cfg) end, "dt", "NaN dt errors")
t.expectError(function() clock.advance(u, "1", cfg) end, "dt", "string dt errors")
t.expectError(function() clock.advance(u, math.huge, cfg) end, "dt", "infinite dt errors")
r = clock.advance({}, 2, cfg)
t.check(r.seconds == 2 and r.day == 0, "advance on a fresh universe seeds the clock")

-- long run: 1 s steps for 100000 s = day 55, deterministic and drift free
local a, b = { clock_seconds = 0 }, { clock_seconds = 0 }
for _ = 1, 100000 do clock.advance(a, 1, cfg) end
for _ = 1, 100000 do clock.advance(b, 1, cfg) end
t.check(a.clock_seconds == 100000 and clock.dayFromSeconds(a.clock_seconds, cfg) == 55, "100000 s is economy day 55")
t.check(a.clock_seconds == b.clock_seconds, "same inputs give the same clock")
local c = { clock_seconds = 0 }
for _ = 1, 200000 do clock.advance(c, 0.5, cfg) end
t.check(c.clock_seconds == 100000, "0.5 s steps accumulate exactly")

-- secondsToNextDay
t.check(clock.secondsToNextDay({ clock_seconds = 0 }, cfg) == 1800, "full day left at the start")
t.check(clock.secondsToNextDay({ clock_seconds = 1799 }, cfg) == 1, "one second left")
t.check(clock.secondsToNextDay({ clock_seconds = 1800 }, cfg) == 1800, "a boundary starts a fresh day")

t.finish()
