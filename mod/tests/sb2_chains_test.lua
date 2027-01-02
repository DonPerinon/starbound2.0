-- mod/tests/sb2_chains_test.lua – industrial chains phase I1 (docs/industrial-chains.md 12.1, body 5-12)
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local util = require("sb2_util")
local config = require("sb2_config")
local storage = require("sb2_storage")
local supply = require("sb2_supply")
local ms = require("sb2_market_state")
local pricing = require("sb2_pricing")
local tags_mod = require("sb2_economy_tags")
local chains = require("sb2_chains")
local ed = require("sb2_economy_day")
local tf = require("sb2_trade_flow")
local agent = require("sb2_station_agent")
local view = require("sb2_market_view")
local i18n = require("sb2_i18n")

local ecfg = config.load("/configs/sb2_economy.config")
local tags = config.load("/configs/sb2_economy_tags.config")
local rules = chains.rules()
local real = config.load("/configs/sb2_chains.config")

local function build(data, env)
  return chains.build(rules, data, env or {})
end

local function data_of(edges)
  return { schema_version = 1, fu_fingerprint = "sha1:test", sentinels = {}, edges = edges, consumers = {} }
end

local function edge(inputs, safe_ratio, count)
  return { ["in"] = inputs, safe_ratio = safe_ratio or 5, count = count or 1 }
end

local simple = data_of({ titaniumbar = edge({ { "titaniumore", 1.0, 2 } }, 4.7) })

local function newState(names, base)
  local s = ms.new("st1", {}, 1)
  for i = 1, #names do
    local n = names[i]
    ms.ensureItem(s, n, base and base[n] or 100, tags_mod.getItemParams(n, tags.item_overrides[n].category, tags, ecfg))
    s.items[n].params.jitter_amplitude = 0
  end
  return s
end

local function step(s, c, exports)
  local prev = chains.snapshot(s, c, ecfg)
  ms.dayTick(s, ecfg, "seed")
  s.chain_station = { exports = exports }
  chains.apply(s, c, ecfg, prev, function(n) ms.recomputeItem(s, n, ecfg) end)
end

local function factor(s, n) return chains.cleanFactor(s.items[n], ecfg) end

-- (5) priklad 5.1: ruda +30 % -> tyc +15 % az nasledujuci den
do
  local c = build(simple)
  t.check(c.active, "chains active with valid data")
  local s = newState({ "titaniumore", "titaniumbar" })
  s.items.titaniumore.regional_modifiers_cached.blockade_apex = 0.3
  s.items.titaniumore.active_sources.blockade_apex = 20
  s.items.titaniumore.jitter = 0
  ms.recomputeAll(s, ecfg)
  t.check(s.items.titaniumbar.local_modifiers.chain_input == nil, "day 0: the bar does not react yet")
  step(s, c, {})
  t.approx(factor(s, "titaniumbar"), 1.15, 0.02, "day 1: bar +15 % from ore +30 %")
  local r = s.items.titaniumbar.chain_reason
  t.check(r ~= nil and r.input == "titaniumore" and r.pct == 30 and r.cause.label == "blockade_apex",
    "reason names the input, its change and its own cause")
  -- hrac a sum vstupu sa do retazca nepocitaju
  local s2 = newState({ "titaniumore", "titaniumbar" })
  s2.items.titaniumore.player_pressure = 0.5
  s2.items.titaniumore.jitter = 0.05
  step(s2, c, {})
  t.check(s2.items.titaniumbar.local_modifiers.chain_input == nil, "player pressure and jitter of the input are ignored")
  -- refinery pass through 0.6
  local s3 = newState({ "titaniumore", "titaniumbar" })
  s3.items.titaniumore.local_modifiers.station_specialization = 1.3
  step(s3, c, { "refined_metal" })
  local decayed = 1 + 0.3
  t.approx(s3.items.titaniumbar.local_modifiers.chain_input, 1 + 0.6 * (decayed - 1), 0.02, "refinery passes 0.6 of the change")
  -- clamp
  local s4 = newState({ "titaniumore", "titaniumbar" })
  s4.items.titaniumore.local_modifiers.station_specialization = 3.0
  step(s4, c, {})
  t.approx(s4.items.titaniumbar.local_modifiers.chain_input, 1.3, 1e-9, "upper bound 1.3")
  s4.items.titaniumore.local_modifiers.station_specialization = 0.2
  step(s4, c, {})
  t.approx(s4.items.titaniumbar.local_modifiers.chain_input, 0.8, 1e-9, "lower bound 0.8")
  -- chybajuci vstup = dostupnost kategorie
  local s5 = newState({ "titaniumbar" })
  s5.supply = { ore = { base = 0.5, player = 0, today = 0 } }
  step(s5, c, {})
  t.approx(s5.items.titaniumbar.local_modifiers.chain_input, 1.1, 0.01, "input not stocked: category shortage is used")
end

-- (6) kontrakcia s umelym cyklom
do
  local cyc = data_of({ titaniumbar = edge({ { "ironbar", 1.0, 1 } }), ironbar = edge({ { "titaniumbar", 1.0, 1 } }) })
  local c = build(cyc)
  local s = newState({ "titaniumbar", "ironbar" })
  s.items.titaniumbar.local_modifiers.station_specialization = 1.5
  local ok = true
  for _ = 1, 60 do
    step(s, c, {})
    local v = s.items.ironbar.local_modifiers.chain_input or 1
    if v < 0.8 or v > 1.3 then ok = false end
  end
  t.check(ok, "cycle: chain_input never leaves the bounds")
  t.approx(factor(s, "ironbar"), 1.0, 0.01, "cycle: the change dies out")
end

-- (7) anti-exploit: realne hrany, nahodne nasobitele v medziach
do
  local prng = require("sb2_prng").new(12345)
  local guard, h = rules.anti_exploit.guard, rules.anti_exploit.min_headroom
  local bad, n = 0, 0
  for name, e in pairs(real.edges) do
    for _ = 1, 50 do
      local m, used = 0, 0
      for i = 1, #e["in"] do
        m = m + e["in"][i][2] * (0.1 + 3 * prng:next())
        used = used + e["in"][i][2]
      end
      m = m + math.max(0, 1 - used)
      local out = chains.capFactor(m, e.safe_ratio, guard, h)
      -- sell output = 0.2 * price * factor; buying the inputs = safe_ratio * that sell price * inputs factor
      if e.safe_ratio >= 1 and out > m * e.safe_ratio + 1e-9 then bad = bad + 1 end
      if e.safe_ratio < 1 and out > m * (1 + h) + 1e-9 then bad = bad + 1 end
      n = n + 1
    end
  end
  t.check(n > 1000 and bad == 0, "cap: no new buy-craft-sell loop, FU's own loops bounded (" .. n .. " samples)")
  -- strop v behu: recept s tesnym pomerom
  local c = build(data_of({ titaniumbar = edge({ { "titaniumore", 1.0, 2 } }, 1.0) }))
  local s = newState({ "titaniumore", "titaniumbar" })
  s.items.titaniumore.local_modifiers.station_specialization = 0.8
  s.items.titaniumbar.local_modifiers.station_specialization = 1.4
  ms.recomputeAll(s, ecfg)
  step(s, c, {})
  t.check(s.items.titaniumbar.local_modifiers.chain_cap ~= nil, "cap applied")
  t.check(factor(s, "titaniumbar") <= factor(s, "titaniumore") + 1e-6, "tight recipe: product factor never above the inputs")
  local found = false
  for _, r in ipairs(pricing.topReasons(s.items.titaniumbar, ecfg)) do if r.label == "chain_cap" then found = true end end
  t.check(found, "cap is a visible reason")
end

-- (7b) tesne recepty (safe_ratio < 1.2): vystup moze zdraziet, a slucka kup-vyrob-predaj sa neoplati
do
  local guard, h = rules.anti_exploit.guard, rules.anti_exploit.min_headroom
  local tight = {}
  for _, name in ipairs(util.sortedKeys(real.edges)) do
    if real.edges[name].safe_ratio < 1.2 then tight[#tight + 1] = name end
  end
  t.check(#tight >= 8, "tight recipes in the generated data (" .. #tight .. ")")
  for _, name in ipairs(tight) do
    local sr = real.edges[name].safe_ratio
    local neutral = chains.capFactor(1.0, sr, guard, h)
    local short = chains.capFactor(1.3, sr, guard, h)
    t.check(neutral >= 1.1, name .. ": may rise above the base price at neutral inputs (cap " .. neutral .. ")")
    t.approx(short, neutral * 1.3, 1e-9, name .. ": the cap rises with an input shortage")
    -- profit of one craft on the station ~ sale factor - safe_ratio * input factor
    if sr >= 1 then
      t.check(neutral - sr <= 1e-9 and short - sr * 1.3 <= 1e-9, name .. ": buy, craft, sell never profits")
    else
      t.check(neutral <= 1 + h + 1e-9, name .. ": FU's own margin grows by the headroom at most")
    end
  end
  -- v behu: nedostatok samotneho vystupu aj vstupu cenu zdvihne, strop drzi slucku
  for _, case in ipairs({ { out = "nuclearcore", sr = 1.196 }, { out = "battery", sr = 0.92 } }) do
    local input = "goldbar"
    local c = build(data_of({ [case.out] = edge({ { input, 1.0, 1 } }, case.sr) }))
    local s = newState({ input, case.out })
    s.items[case.out].local_modifiers.station_specialization = 1.5
    ms.recomputeAll(s, ecfg)
    step(s, c, {})
    local limit = chains.capFactor(1.0, case.sr, guard, h)
    t.approx(factor(s, case.out), limit, 0.01, case.out .. ": own shortage raises the price up to the cap")
    t.check(factor(s, case.out) > 1.1, case.out .. ": the price did rise")
    s.items[input].local_modifiers.station_specialization = 1.3
    ms.recomputeAll(s, ecfg)
    step(s, c, {})
    t.approx(factor(s, case.out), math.min(1.5 * (s.items[case.out].local_modifiers.chain_input or 1),
      limit * factor(s, input)), 0.01, case.out .. ": input shortage lifts price and cap")
  end
end

-- (8) validacia
do
  local function bad(change, pattern, label)
    local copy = util.deepCopy(rules)
    change(copy)
    t.expectError(function() chains.validateRules(copy, tags) end, pattern, label)
  end
  bad(function(r) r.schema_version = 2 end, "schema_version", "bad rules version")
  bad(function(r) r.anti_exploit.min_headroom = nil end, "min_headroom", "missing min_headroom")
  bad(function(r) r.pass_through.default = 1 end, "pass_through.default", "pass_through >= 1")
  bad(function(r) r.category_chains[1]["in"] = "gems" end, "unknown category", "unknown category")
  local s = newState({ "titaniumbar" })
  t.check(ms.validate(s), "additive fields may be missing")
  s.items.titaniumbar.local_modifiers.chain_input = "x"
  t.expectError(function() ms.validate(s) end, "chain_input", "bad chain_input type")
  s.items.titaniumbar.local_modifiers.chain_input = nil
  s.items.titaniumbar.chain_reason = { input = 1 }
  t.expectError(function() ms.validate(s) end, "chain_reason", "bad chain_reason")
  t.check(chains.validateData(real), "generated data is valid")
  t.check(not build(nil).active and build(nil).status == "broken", "no data: chains off")
end

-- (11) odtlacky
do
  local function recipes_for(bad)
    return function(out)
      for i, s in ipairs(real.sentinels) do
        if s.out == out then
          local input = {}
          for name, count in pairs(s["in"]) do input[#input + 1] = { name = name, count = i <= bad and count + 1 or count } end
          return { { input = input, output = { name = out, count = s.count } } }
        end
      end
      return {}
    end
  end
  t.check(#real.sentinels == 20, "20 sentinels")
  t.check(build(real, { recipes_for = recipes_for(0) }).status == "ok", "0/20: chains on")
  t.check(build(real, { recipes_for = recipes_for(3) }).status == "ok", "3/20: chains on with a log")
  local drift = build(real, { recipes_for = recipes_for(5) })
  t.check(drift.status == "drift" and not drift.active, "5/20: chains off")
  local missing = build(simple, { item_exists = function(n) return n ~= "titaniumore" end })
  t.check(missing.active and missing.data.edges.titaniumbar == nil, "edge with a missing item is skipped")
  t.check(simple.edges.titaniumbar ~= nil, "the loaded data is not mutated")
  -- chains off: stary modifikator sa odstrani
  local s = newState({ "titaniumore", "titaniumbar" })
  s.items.titaniumbar.local_modifiers.chain_input = 1.2
  chains.apply(s, drift, ecfg, nil, function(n) ms.recomputeItem(s, n, ecfg) end)
  t.check(s.items.titaniumbar.local_modifiers.chain_input == nil, "chains off clears old modifiers")
end

-- (9) dostupnost: rez vyroby huty
do
  local cats = util.sortedKeys(tags.category_defaults)
  local function stationStep(ore, r, blockaded)
    local rec = { station_id = "h", exports = { "refined_metal" }, availability = { ore = ore }, supply_day = 0 }
    supply.stepStation(rec, cats, 1, {}, blockaded or false, 1, supply.config(), r)
    return rec
  end
  local full = stationStep(1.0, rules)
  t.check(full.chain_cut == nil, "input available: full production")
  local low = stationStep(0.2, rules, "apex")
  t.approx(low.chain_cut.refined_metal, rules.supply.floor, 1e-9, "no ore: production at the floor")
  t.check(low.chain_cause.refined_metal["in"] == "ore" and low.chain_cause.refined_metal.kind == "blockade"
    and low.chain_cause.refined_metal.faction == "apex", "cause: blockade of the Apex")
  local plain = stationStep(0.2, nil)
  t.check(low.availability.refined_metal < plain.availability.refined_metal, "less is produced")
  t.check(full.availability.ore < stationStep(1.0, nil).availability.ore, "production draws the input")
end

-- (10) roly
do
  t.check(chains.roleOf({ "ore" }, rules) == "mine" and chains.roleOf({ "food" }, rules) == nil, "roleOf")
  t.check(chains.roleOf({ "ore", "refined_metal" }, rules) == "refinery", "refinery before mine")
  local p = chains.producerRole({ "advanced_component" }, rules)
  t.check(p.name == "factory" and p.category == "advanced_component", "producerRole")
  t.check(chains.producerRole({ "ore" }, rules) == nil, "a mine needs no input")
end

-- ulozene stanice: nova kategoria nemeni exports; nove itemy sa doplnia do ulozeneho trhu
do
  local ctx = ed.buildContext({})
  -- saved universe from before the 7th category, then a host start and a repeated registration
  local u = tf.newUniverse("saved", 0)
  local f = ed.newFactionState(0, ctx)
  ed.registerStation(u, f, "old", { world_coords = { 0, 0, 0 }, home_race = "apex", exports = { "food", "ore" } }, ctx)
  local inner = storage.newMemoryBackend()
  local host_cfg = require("sb2_host_protocol").loadConfig()
  local function host()
    local h = require("sb2_host_core").new({ backend = storage.newUniverseBackend(inner), ctx = ctx, cfg = host_cfg,
      log = function() end, make_seed = function() return "saved" end, make_uid = function() return "uid00001" end })
    h:init()
    return h
  end
  local h = host()
  local reply = h:registerStation({ station_id = "fresh", info = { world_coords = { 1, 1, 1 } } })
  h:flush()
  local before = {}
  for _, rec in ipairs(h.universe.known_stations) do before[rec.station_id] = table.concat(rec.exports, "+") end
  h = host()
  h:registerStation({ station_id = "fresh", info = { world_coords = { 1, 1, 1 } } })
  local same = true
  for _, rec in ipairs(h.universe.known_stations) do
    if before[rec.station_id] ~= table.concat(rec.exports, "+") then same = false end
  end
  t.check(reply.ok and same and #h.universe.known_stations == 1, "saved exports stay after a reload and re-registration")
  ed.universeDay(u, f, 3, ctx)
  local rec = u.known_stations[1]
  t.check(table.concat(rec.exports, "+") == "food+ore", "explicit exports stay")
  t.check(rec.availability.crafting_material ~= nil, "the new category is simulated on saved stations")
  local state = newState({ "titaniumore" })
  local env = { ctx = ctx, hcfg = { agent_default_base_price = 50 }, base_price = function() return nil end }
  local added = agent.ensureTracked(env, state)
  t.check(added == util.count(ctx.tags.item_overrides) - 1 + 9 and state.items.leather ~= nil and state.items.sb2grp_crop ~= nil, "new items and commodity groups are added")
  t.check(agent.ensureTracked(env, state) == 0, "only once")
  t.check(state.items.titaniumore.base_price == 100, "existing items untouched")
end

-- krok stanice cez sb2_economy_day: jeden den oneskorenia, druha dodavka v ten isty den nic nemeni
do
  local ctx = ed.buildContext({ chains = build(simple) })
  local s = newState({ "titaniumore", "titaniumbar" })
  s.items.titaniumore.local_modifiers.station_specialization = 1.3
  local delivery = { station_id = "st1", world_seed = "seed", chain = { exports = { "refined_metal" } } }
  ed.stationStepWorld(s, delivery, 2, ctx)
  local v = s.items.titaniumbar.local_modifiers.chain_input
  t.check(v ~= nil and v > 1.1 and s.chain_station.exports[1] == "refined_metal", "station step applies the chain")
  ed.stationStepWorld(s, delivery, 2, ctx)
  t.approx(s.items.titaniumbar.local_modifiers.chain_input, v, 1e-9, "same day: no second propagation")
  t.check(ms.validate(s), "state stays valid")
  local rows = ms.breakdownRows(s, ecfg)
  local byName = {}
  for i = 1, #rows do byName[rows[i].item] = rows[i] end
  -- texty dovodov a blok terminalu vo vsetkych jazykoch
  for _, lang in ipairs({ "en", "sk", "cs" }) do
    i18n.load(lang)
    local reasons = view.detailReasons(byName.titaniumbar, i18n.section("reason"), i18n.section("faction"), i18n.t,
      function(id) return "<" .. id .. ">" end)
    local text = reasons[1].text
    t.check(string.find(text, "<titaniumore>", 1, true) ~= nil and string.find(text, "chain.", 1, true) == nil,
      lang .. ": chain reason names the input (" .. text .. ")")
    local tctx = { translate = i18n.t, max = 4, name = function(id) return id end,
      int = tostring, percent = function(n) return n .. " %" end, reason = function() return "why" end }
    local info = { role = { name = "refinery", category = "refined_metal" }, cut = { refined_metal = 0.4 },
      cause = { refined_metal = { ["in"] = "ore", kind = "blockade", faction = "apex" } } }
    local lines = chains.blockLines("titaniumbar", byName, simple, info, tctx)
    local joined = ""
    for i = 1, #lines do joined = joined .. lines[i].text .. "\n" end
    t.check(#lines == 2 and lines[1].pct >= 20 and string.find(joined, "chain.", 1, true) == nil
      and string.find(joined, "40 %", 1, true) ~= nil, lang .. ": chain block of a bar with role line")
    local process = chains.blockLines("titaniumore", byName, simple, {}, tctx)
    t.check(#process == 3 and string.find(process[2].text, "20x titaniumore", 1, true) ~= nil
      and string.find(process[3].text, "10x titaniumbar (2:1)", 1, true) ~= nil, lang .. ": processing here")
  end
  local rows2 = { titaniumore = { item = "titaniumore", final = 10 }, titaniumbar = { item = "titaniumbar", final = 30 } }
  local p = chains.processRows("titaniumore", rows2, simple)
  t.check(p.value == 200 and p.options[1].value == 300 and p.best == 1, "processing: bars pay better")
  -- velkost stavu huty
  local all = newState(util.sortedKeys(tags.item_overrides))
  for _, it in pairs(all.items) do
    it.local_modifiers.chain_input = 1.0512345
    it.chain_reason = { input = "titaniumore", pct = 30, cause = { label = "blockade_apex" } }
  end
  local size = storage.estimateJsonSize(all)
  t.check(size < 90000, "full market state with chain fields stays small (" .. size .. " B)")
end

-- udalosti dennika: zaciatok a koniec rezu s hysterezou, strop za den = suhrnny zaznam
do
  local elog = require("sb2_event_log")
  local emit = require("sb2_event_emit")
  local ctx = ed.buildContext({})
  local types, lcfg = elog.loadTypes(), elog.loadConfig()
  local mem = storage.newMemoryBackend()
  mem.flush = function() end
  local log = elog.new({ backend = mem, types = types, cfg = lcfg, limits = util.deepCopy(lcfg.own), mode = "own",
    log = function() end, strict = true })
  log:open("u1")
  local emitter = emit.new({ log = log, cfg = lcfg, factions = ctx.factions, tfcfg = ctx.tfcfg,
    chain_rules = ctx.chain_rules })
  local function rec(id, ratio)
    return { station_id = id, chain_cut = ratio and { refined_metal = ratio } or nil,
      chain_cause = ratio and { refined_metal = { ["in"] = "ore", kind = "blockade", faction = "apex" } } or nil }
  end
  local function day(d, list)
    emitter:onDay({ day = d, actions = {}, faction_state = { factions = {}, events = {} },
      universe = { known_stations = list } })
  end
  local function count(kind)
    local n = 0
    for _, e in ipairs(log:query({ limit = 100 })) do if e.t == kind then n = n + 1 end end
    return n
  end
  day(1, { rec("a", 0.3) })
  day(2, { rec("a", 0.6) })
  t.check(count("market.chain_shortage") == 1 and count("market.chain_shortage_end") == 0, "one start, hysteresis")
  day(3, { rec("a", nil) })
  t.check(count("market.chain_shortage_end") == 1, "end of the cut")
  local many = {}
  for i = 1, 6 do many[i] = rec("m" .. i, 0.3) end
  day(4, many)
  t.check(count("market.chain_shortage_wide") == 1 and count("market.chain_shortage") == 1, "6 stations: one summary")
end

t.finish()
