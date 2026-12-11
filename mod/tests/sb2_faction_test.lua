-- mod/tests/sb2_faction_test.lua – FIS v0.1: vplyv, hunger, strom R1..R6, determinizmus,
-- toModifiers, success criterion (influence-system.md 9.1)
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local sb2_config = require("sb2_config")
local fs = require("sb2_faction_state")
local rules = require("sb2_faction_rules")
local util = require("sb2_util")

local cfg = sb2_config.load("/configs/sb2_factions.config")

local function station(system, coords, food, turnover)
  return { system_key = system, world_coords = coords, food_availability = food, turnover = turnover }
end

-- 1. normalizacia
local row = fs.normalize({ apex = 0.5, floran = 0.5, human = 0.5 })
t.approx(row.apex, 1 / 3, 1e-9, "normalize three equal to 1/3")
t.check(fs.normalize({ apex = 0.3, human = 0.2 }).apex == 0.3, "normalize leaves sum <= 1 untouched")

-- seed + sphere owner
local s = fs.new(0, cfg)
fs.validate(s)
t.check(fs.seedStation(s, "st_a", "apex", cfg) == true, "seed new station")
t.check(fs.seedStation(s, "st_a", "apex", cfg) == false, "seed twice is no-op")
t.check(s.influence.st_a.apex == 0.6, "initial influence by race")
t.check(fs.sphereOwner(s, "st_a", cfg) == "apex", "sphere owner apex")
fs.seedStation(s, "st_x", "unknownrace", cfg)
t.check(fs.sphereOwner(s, "st_x", cfg) == nil, "unknown race -> no owner")
s.influence.st_tie = { apex = 0.5, floran = 0.5 }
t.check(fs.sphereOwner(s, "st_tie", cfg) == "apex", "tie resolved by faction_id")
t.check(fs.factionForRace("floran", cfg) == "floran", "factionForRace")

-- 2. hunger
local s2 = fs.new(0, cfg)
fs.seedStation(s2, "f1", "floran", cfg)
local ctx2 = { stations = { f1 = station("sys_1", { 0, 0, 0 }, 0.25, 100) } }
t.approx(rules.hunger(s2, "floran", ctx2, cfg), 0.75, 1e-9, "hunger from food availability 0.25 (sd 0.5)")
t.check(rules.hunger(s2, "apex", ctx2, cfg) == 0, "faction without stations -> hunger 0")

-- 3. strom
local function world()
  local st = fs.new(0, cfg)
  fs.seedStation(st, "apex_hub", "apex", cfg)
  fs.seedStation(st, "floran_hub", "floran", cfg)
  fs.seedStation(st, "floran_farm", "floran", cfg)
  local ctx = { stations = {
    apex_hub = station("sys_apex", { 0, 0, 1 }, 0.3, 500),
    floran_hub = station("sys_floran", { 1, 1, 1 }, 0.9, 800),
    floran_farm = station("sys_farm", { 1, 2, 1 }, 0.9, 200),
  } }
  return st, ctx
end
local s3, ctx3 = world()
local a = rules.evaluate(s3, "apex", ctx3, cfg, 1)
t.check(a.rule == "R3" and s3.factions.apex.aggression == 1, "hungry apex -> R3 raises aggression")
t.check(s3.factions.apex.next_rule_preview.rule == "R4", "R3 preview is R4")
s3.factions.apex.aggression = 3
a = rules.evaluate(s3, "apex", ctx3, cfg, 2)
t.check(a.rule == "R4" and a.type == "BLOCKADE" and a.target == "floran_hub", "aggressive apex blockades highest-turnover rival hub (got " .. tostring(a.rule) .. "/" .. tostring(a.target) .. ")")
t.check(a.war == true and s3.factions.apex.at_war_with == "floran" and s3.factions.floran.at_war_with == "apex", "blockade on sphere owner -> war both sides")
local ev = fs.activeEvents(s3, 2, "blockade")[1]
t.check(ev ~= nil and ev.regional_key == "sys_floran" and ev.expires_day == 2 + cfg.thresholds.blockade_days, "blockade event has system key and expiry")
a = rules.evaluate(s3, "apex", ctx3, cfg, 3)
t.check(a.rule == "R2" and a.type == "CONTINUE_WAR", "at war -> R2")
s3.factions.apex.war_days = cfg.thresholds.max_war_days
a = rules.evaluate(s3, "apex", ctx3, cfg, 10)
t.check(a.rule == "R1" and a.type == "PEACE", "war_days >= max -> R1 peace")
t.check(s3.factions.apex.at_war_with == nil and s3.factions.floran.at_war_with == nil and s3.factions.apex.aggression == 0, "peace resets both")
t.check(#fs.activeEvents(s3, 10, "blockade") == 0, "peace ends blockades")
-- R5 / R6
local s5 = fs.new(0, cfg); fs.seedStation(s5, "h", "human", cfg)
s5.factions.human.aggression = 2
local ctx5 = { stations = { h = station("sys_h", { 0, 0, 0 }, 0.9, 10) } }
t.check(rules.evaluate(s5, "human", ctx5, cfg, 1).rule == "R5" and s5.factions.human.aggression == 1, "fed + aggression -> R5 calm down")
s5.factions.human.aggression = 0
t.check(rules.evaluate(s5, "human", ctx5, cfg, 2).rule == "R6", "nothing to do -> R6 hold")
-- R4 bez ciela mimo susedstva
local s4, ctx4 = world()
ctx4.stations.floran_hub.world_coords = { 9, 9, 1 }
ctx4.stations.floran_farm.world_coords = { 9, 8, 1 }
s4.factions.apex.aggression = 3
t.check(rules.evaluate(s4, "apex", ctx4, cfg, 1).rule == "R3", "no neighbour target -> R4 skipped (R3 while hungry)")

-- 4. determinizmus
local function run(days)
  local st, ctx = world()
  local log = {}
  for d = 1, days do
    local acts = rules.dayTick(st, ctx, cfg, d)
    for _, id in ipairs(util.sortedKeys(acts)) do
      log[#log + 1] = d .. ":" .. id .. ":" .. acts[id].rule .. ":" .. tostring(acts[id].target)
    end
  end
  return table.concat(log, ","), st
end
local log_a, st_a = run(12)
local log_b, st_b = run(12)
t.check(log_a == log_b, "two identical runs give identical action logs")
t.check(#st_a.events == #st_b.events and (st_a.events[1] == nil or st_a.events[1].id == st_b.events[1].id), "identical events")

-- 5. toModifiers
local s6, ctx6 = world()
s6.factions.apex.aggression = 3
rules.evaluate(s6, "apex", ctx6, cfg, 5)
local mods = fs.toModifiers(s6, "sys_floran", 5, cfg)
local has_block, has_war = false, false
for _, m in ipairs(mods) do
  if m.type == "regional_event" and m.label == "blockade_apex" and m.magnitude == 0.30 then has_block = true end
  if m.type == "global_event" and m.label == "war_apex_floran" and m.magnitude == 1.05 then has_war = true end
end
t.check(has_block, "blockaded system gets regional_event blockade_apex +0.30")
t.check(has_war, "war gives global_event war_apex_floran x1.05")
local other = fs.toModifiers(s6, "sys_apex", 5, cfg)
local other_block = false
for _, m in ipairs(other) do if m.type == "regional_event" then other_block = true end end
t.check(not other_block, "other system has no blockade modifier")

-- status kontrakt
local status = fs.status(s6, "apex", cfg)
t.check(status.faction_id == "apex" and status.motivation.rule == "R4" and status.planned_action.type == "BLOCKADE", "status contract has motivation and planned action")
t.check(type(status.sphere) == "table" and status.sphere[1] == "apex_hub", "status has sphere list")

-- vplyv: blokada + populacia
local s7, ctx7 = world()
s7.factions.apex.aggression = 3
rules.evaluate(s7, "apex", ctx7, cfg, 1)
local before_apex = s7.influence.floran_hub.apex or 0
local before_floran = s7.influence.floran_hub.floran
for d = 2, 6 do rules.updateInfluence(s7, ctx7, cfg, d) end
t.check((s7.influence.floran_hub.apex or 0) > before_apex, "blockading faction gains influence at target")
t.check(s7.influence.floran_hub.floran < before_floran, "defender loses influence after population penalty kicks in")
local s8, ctx8 = world()
ctx8.trade_presence = { apex_hub = { floran = 1.0 } }
rules.updateInfluence(s8, ctx8, cfg, 1)
t.approx(s8.influence.apex_hub.floran, cfg.weights.w_trade, 1e-9, "trade presence adds w_trade")

-- 6. success criterion: 3 frakcie, 6 stanic, 10 tickov, jedna stanica s food sd 0.4 -> aspon 1 vojna
local s9 = fs.new(0, cfg)
local ctx9 = { stations = {} }
local defs = { { "a1", "apex", "sys_a1", { 0, 0, 1 }, 0.2, 300 }, { "a2", "apex", "sys_a2", { 0, 1, 1 }, 0.2, 100 },
  { "f1", "floran", "sys_f1", { 1, 0, 1 }, 0.9, 400 }, { "f2", "floran", "sys_f2", { 1, 1, 1 }, 0.9, 150 },
  { "h1", "human", "sys_h1", { 2, 0, 1 }, 0.9, 350 }, { "h2", "human", "sys_h2", { 2, 1, 1 }, 0.9, 120 } }
for _, d in ipairs(defs) do
  fs.seedStation(s9, d[1], d[2], cfg)
  ctx9.stations[d[1]] = station(d[3], d[4], d[5], d[6])
end
local wars = 0
for day = 1, 10 do
  local acts = rules.dayTick(s9, ctx9, cfg, day)
  for _, act in pairs(acts) do if act.rule == "R4" and act.war then wars = wars + 1 end end
end
t.check(wars >= 1, "success criterion: at least one war in 10 days (got " .. wars .. ")")
fs.validate(s9)

-- validate odmietne zlu schemu
t.expectError(function() fs.validate({ schema_version = 99, day = 1, factions = {}, influence = {}, events = {} }) end, "schema_version", "validate rejects wrong schema")

t.finish()
