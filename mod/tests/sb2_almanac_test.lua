-- mod/tests/sb2_almanac_test.lua – docs/galactic-almanac.md: tienovy krok je iba citanie, zhoduje sa so
-- skutocnym krokom, neunikaju hody, vysek / sluzba / riadky / ceny, meranie CPU pre 8 a 30 stanic.
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
t.compactGalaxy()
local util = require("sb2_util")
local ed = require("sb2_economy_day")
local tf = require("sb2_trade_flow")
local risk = require("sb2_convoy_risk")
local ms = require("sb2_market_state")
local tags = require("sb2_economy_tags")
local alm = require("sb2_almanac")
local service = require("sb2_almanac_service")
local price = require("sb2_almanac_price")
local view = require("sb2_almanac_view")
local i18n = require("sb2_i18n")

local function dump(v)
  if type(v) ~= "table" then return type(v) == "number" and string.format("%.12g", v) or tostring(v) end
  local keys = {}
  for k in pairs(v) do keys[#keys + 1] = k end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  local out = {}
  for i = 1, #keys do out[i] = tostring(keys[i]) .. "=" .. dump(v[keys[i]]) end
  return "{" .. table.concat(out, ",") .. "}"
end

local cfg = alm.loadConfig()
local ctx = ed.buildContext({})
local RACES = { "apex", "floran", "human", "hylotl", "avian", "glitch", "novakid" }
local EXPORTS = { "ore", "food", "fuel", "refined_metal", "medicine" }
local DEMAND_ITEMS = { ore = { "ironore", "copperore", "titaniumore" }, food = { "bread", "cannedfood" },
  fuel = { "liquidfuel" }, medicine = { "bandage", "medkit" }, refined_metal = { "ironbar" } }

-- galaxia s n stanicami, odohrana `days` dni skutocnym krokom
local function galaxy(n, days, seed)
  local u = tf.newUniverse(seed or "almanac-seed", 0)
  local f = ed.newFactionState(0, ctx)
  for i = 1, n do
    local id = string.format("st_%02d", i)
    ed.registerStation(u, f, id, { world_coords = { (i - 1) % 6, math.floor((i - 1) / 6), 0 },
      display_name = "Station " .. i, home_race = RACES[(i - 1) % #RACES + 1],
      exports = { EXPORTS[(i - 1) % #EXPORTS + 1] }, export_items = DEMAND_ITEMS and {
        [EXPORTS[(i - 1) % #EXPORTS + 1]] = util.deepCopy(DEMAND_ITEMS[EXPORTS[(i - 1) % #EXPORTS + 1]]) } }, ctx)
  end
  u.economy_last_day = 0
  for d = 1, days do ed.universeDay(u, f, d, ctx) end
  return u, f
end

local function market(u, sid, day)
  local s = ms.new(sid, { 0, 0, 0 }, day)
  for _, cat in ipairs(util.sortedKeys(DEMAND_ITEMS)) do
    for _, name in ipairs(DEMAND_ITEMS[cat]) do
      ms.ensureItem(s, name, 100, tags.getItemParams(name, cat, ctx.tags, ctx.ecfg))
    end
  end
  ms.recomputeAll(s, ctx.ecfg)
  return s
end

local envs = { factions = ctx.factions, thresholds = { shortage_low = 0.35, surplus_high = 1.65 },
  price_factor = function(l) return require("sb2_supply").priceFactor(l, ctx.supply_cfg) end }

-- 1) config
t.check(alm.validateConfig(cfg) == true, "almanac config is valid")
for _, case in ipairs({ { "horizon_days", 0 }, { "horizon_days", 6 }, { "bogus", 1 }, { "price_threshold_pct", -1 } }) do
  local bad = util.deepCopy(cfg)
  bad[case[1]] = case[2]
  t.expectError(function() alm.validateConfig(bad) end, case[1], "bad config " .. case[1] .. " = " .. case[2] .. " names the field")
end

-- 2) izolacia: forecast nemeni zivy stav a skutocny den po nom je rovnaky ako bez neho
local u1, f1 = galaxy(8, 12)
local u2, f2 = galaxy(8, 12)
local before_u, before_f = dump(u1), dump(f1)
local roll_calls, real_roll = 0, risk.roll
risk.roll = function(...) roll_calls = roll_calls + 1; return real_roll(...) end
local fc = alm.run(u1, f1, ctx, cfg)
risk.roll = real_roll
t.check(dump(u1) == before_u, "live universe unchanged by the forecast")
t.check(dump(f1) == before_f, "live faction state unchanged by the forecast")
t.check(roll_calls == 0, "the forecast never rolls a raid")
ed.universeDay(u1, f1, 13, ctx)
ed.universeDay(u2, f2, 13, ctx)
t.check(dump(u1) == dump(u2) and dump(f1) == dump(f2), "real day after a forecast == real day without one (PRNG untouched)")

-- 3) parita: tien pre d+1 == skutocny den d+1 (bez rizika)
local quiet = ed.buildContext({})
quiet.escort_cfg = util.deepCopy(quiet.escort_cfg)
quiet.escort_cfg.enabled = false
local u3, f3 = galaxy(8, 12)
local fq = alm.run(u3, f3, quiet, cfg)
local u4, f4 = util.deepCopy(u3), util.deepCopy(f3)
ed.universeDay(u4, f4, 13, quiet)
local same = true
for _, rec in ipairs(u4.known_stations) do
  if dump(fq.stations[1][rec.station_id].supply) ~= dump(rec.availability) then same = false end
end
t.check(same, "shadow day +1 supply equals the real day +1")
local real_new, shadow_new = {}, {}
for _, c in ipairs(u4.trade_flows) do if c.depart_day == 13 then real_new[#real_new + 1] = c end end
for _, c in ipairs(fq.new_convoys) do if c.depart_day == 13 then shadow_new[#shadow_new + 1] = c end end
local function route(list)
  local out = {}
  for i, c in ipairs(list) do out[i] = c.source_station .. ">" .. c.dest_station .. ":" .. c.category .. ":" .. c.arrive_day end
  table.sort(out)
  return table.concat(out, " ")
end
t.check(#real_new > 0 and route(real_new) == route(shadow_new), "shadow convoys of day +1 match the real ones")
local same_actions = true
for fid, x in pairs(f4.factions) do
  local y = fq.fs[1].factions[fid]
  if x.aggression ~= y.aggression or x.at_war_with ~= y.at_war_with then same_actions = false end
end
t.check(same_actions, "shadow faction step equals the real one")

-- 4) vysek: bez poloziek buducich konvojov, bez seedu, nazvy, neznama stanica
local u5, f5 = galaxy(8, 12)
local full = alm.run(u5, f5, ctx, cfg)
local slices, convoy_rows, unknown_items = {}, 0, 0
for _, rec in ipairs(u5.known_stations) do
  local envx = util.deepCopy(envs)
  envx.price_factor, envx.universe = envs.price_factor, u5
  local r = alm.slice(full, rec.station_id, cfg, envx)
  t.check(r.ok == true and r.station_id == rec.station_id, "slice for " .. rec.station_id)
  slices[rec.station_id] = r
  for _, c in ipairs(r.convoys) do
    convoy_rows = convoy_rows + 1
    if not c.known then
      unknown_items = unknown_items + 1
      if c.items ~= nil or c.id ~= nil then t.check(false, "future convoy leaks items or id") end
    end
  end
  for k = 2, #r.days do
    for _, ev in ipairs(r.days[k].trade) do
      if tonumber(ev.convoy_id:match("%d+$")) >= full.first_seq then t.check(false, "future convoy event leaks an item") end
    end
  end
  t.check(alm.approxSize(r) <= cfg.limits.reply_max_bytes, "slice of " .. rec.station_id .. " fits the reply limit ("
    .. alm.approxSize(r) .. " B)")
  t.check(dump(r):find("almanac-seed", 1, true) == nil, "slice carries no world seed")
end
t.check(convoy_rows > 0 and unknown_items > 0, "slices show incoming convoys (" .. convoy_rows .. ", " .. unknown_items .. " future)")
t.check(alm.slice(full, "nope", cfg, envs).reason == "unknown_station", "unknown station")
local tiny = util.deepCopy(cfg)
tiny.limits.reply_max_bytes = 200
t.check(alm.slice(full, "st_01", tiny, envs).trimmed == true, "over the size limit the reply is trimmed, not dropped")

-- 5) zmluvy: nedostatok pod prahom = mozna zmluva; otvorena zmluva ju potlaci
local u6, f6 = galaxy(8, 12)
local contract_cfg = require("sb2_config").load("/configs/sb2_contracts.config")
for _, rec in ipairs(u6.known_stations) do rec.snapshot_day = 12 end
local f6c = alm.run(u6, f6, ctx, cfg)
local hit_sid, hit_cat
for _, rec in ipairs(u6.known_stations) do
  local envx = { factions = ctx.factions, thresholds = envs.thresholds, price_factor = envs.price_factor,
    contracts = { cfg = contract_cfg, state = { contracts = {}, cooldowns = {} } } }
  local r = alm.slice(f6c, rec.station_id, cfg, envx)
  if r.contracts[1] and not hit_sid then hit_sid, hit_cat = rec.station_id, r.contracts[1].category end
end
t.check(hit_sid ~= nil, "a short station gets a possible contract")
if hit_sid then
  local r = alm.slice(f6c, hit_sid, cfg, { factions = ctx.factions, thresholds = envs.thresholds,
    contracts = { cfg = contract_cfg, state = { cooldowns = {},
      contracts = { a = { status = "open", station_id = hit_sid, category = hit_cat } } } } })
  local found = false
  for _, c in ipairs(r.contracts) do if c.category == hit_cat then found = true end end
  t.check(not found, "an open contract for that category is not predicted again")
end

-- 6) vojna: mier najneskor (R1)
local u7, f7 = galaxy(8, 12)
f7.factions.apex.at_war_with, f7.factions.floran.at_war_with = "floran", "apex"
f7.factions.apex.war_days, f7.factions.floran.war_days = 17, 17
local r7 = alm.slice(alm.run(u7, f7, ctx, cfg), "st_01", cfg, envs)
local war
for _, p in ipairs(r7.politics) do if p.kind == "war" then war = p end end
t.check(war ~= nil and war.conf == "sure" and war.peace_by == 12 + 3 and war.peace_day == 15, "war shows peace at the latest in 3 days")

-- 7) ceny: projekcia d+1 == skutocny krok stanice (bez jitteru), bez hodu a bez zmeny vstupu
local function priceRun(sid, u, f, c)
  local fcx = alm.run(u, f, c, cfg)
  local envx = { factions = c.factions, thresholds = envs.thresholds, price_factor = envs.price_factor, universe = u }
  local reply = alm.slice(fcx, sid, cfg, envx)
  local m = market(u, sid, fcx.day)
  local pctx = price.context()
  pctx.escort_cfg = c.escort_cfg
  local input = dump(m)
  local job = price.newJob(m, reply, pctx)
  local steps = 0
  while not job.step() do steps = steps + 1 end
  t.check(dump(m) == input, "price projection does not modify the market state (" .. sid .. ")")
  return job.result, reply, m, fcx
end
local u8, f8 = galaxy(8, 12)
local result, reply8, m8 = priceRun("st_02", u8, f8, quiet)
local u9, f9 = util.deepCopy(u8), util.deepCopy(f8)
local real = util.deepCopy(m8)
local step_ctx = ed.buildContext({})
step_ctx.escort_cfg, step_ctx.jitter = quiet.escort_cfg, false
ed.stationStep(u9, f9, real, 12, step_ctx)       -- dnesne cakajuce eventy
local first_new = u9.next_convoy_seq
ed.universeDay(u9, f9, 13, step_ctx)
-- polozky konvojov, ktore este neodisli, predpoved zamerne neuvadza v strede (4.1): parita je bez nich
local dropped = 0
for _, list in pairs(u9.station_inbox) do
  for i = #list, 1, -1 do
    if tonumber(list[i].convoy_id:match("%d+$")) >= first_new then table.remove(list, i); dropped = dropped + 1 end
  end
end
t.check(dropped > 0, "the real day created new convoys that the centre leaves out")
ed.stationStep(u9, f9, real, 13, step_ctx)
local job = price.newJob(m8, reply8, step_ctx)
job.step(); job.step()
local rows_by = {}
local parity, compared = true, 0
while not job.step() do end
for _, row in ipairs(job.result.rows) do rows_by[row.item] = row end
for name, item in pairs(real.items) do
  local row = rows_by[name]
  if row then
    compared = compared + 1
    if row.series[2] ~= item.last_final_price then parity = false; print(name, row.series[2], item.last_final_price) end
  end
end
t.check(parity and compared > 0, "projected day +1 price equals the real station step (" .. compared .. " moving items)")
t.check(#result.rows + result.unchanged == 9, "every tracked item is either listed or counted as unchanged")
for _, row in ipairs(result.rows) do
  if not (row.lo <= row.price and row.price <= row.hi and #row.series == 4) then t.check(false, "band contains the centre") end
end

-- 8) rizikovy konvoj: pravdepodobnost, stred "dorazi", strata iba v pasme
local u10, f10 = galaxy(8, 12)
f10.factions.apex.at_war_with, f10.factions.floran.at_war_with = "floran", "apex"
local found
for d = 13, 40 do
  ed.universeDay(u10, f10, d, ctx)
  local fx = alm.run(u10, f10, ctx, cfg)
  for _, rec in ipairs(u10.known_stations) do
    local r = alm.slice(fx, rec.station_id, cfg, envs)
    for _, c in ipairs(r.convoys) do
      if c.known and c.risk and c.risk.p > 0 then found = { r = r, c = c, sid = rec.station_id }; break end
    end
    if found then break end
  end
  if found then break end
end
t.check(found ~= nil, "a risky convoy shows up with odds")
if found then
  t.check(found.c.conf == "possible" and found.c.risk.p <= ctx.escort_cfg.risk.max_risk + 1e-9
    and found.c.risk.loss > 0, "risk is a probability with a loss branch")
  local arrival = false
  for k = 2, #found.r.days do
    for _, ev in ipairs(found.r.days[k].trade) do
      if ev.type == "trade_flow_arrival" and ev.item == found.c.items[1] then arrival = true end
    end
  end
  t.check(arrival, "the centre of the forecast assumes the convoy arrives")
end

-- 9) riadky: vsetky jazyky bez chyby formatu, bez surovych id
local function rows(lang, rep, res, filter)
  i18n.reset(); i18n.load(lang)
  return view.rows(rep, res, { T = i18n.t, item = function(id) return "Item " .. id:upper() end,
    station = function(_, name) return name or "?" end, faction = function(id) return i18n.t("faction." .. tostring(id)) end,
    colors = { up = "^red;", down = "^green;", flat = "^gray;" } }, filter)
end
for _, lang in ipairs({ "en", "sk", "cs" }) do
  local total, bad = 0, nil
  local samples = { r7, found and found.r or reply8, reply8 }
  for _, r in pairs(slices) do samples[#samples + 1] = r end
  for _, r in ipairs(samples) do
    local ok, out = pcall(rows, lang, r, result, "all")
    if not ok then bad = out; break end
    for _, row in ipairs(out) do
      total = total + 1
      local text = row.label .. (row.reason or "") .. (row.detail or "")
      if text:find("st_%d%d") or text:find("almanac%.") or text:find("market%.cat") then bad = text end
      if not row.note and not row.conf then bad = "row without confidence: " .. row.label end
    end
  end
  t.check(bad == nil and total > 10, "rows render in " .. lang .. " (" .. total .. " rows) " .. tostring(bad or ""))
end
t.check(#rows("en", reply8, nil, "prices") == 1, "price filter shows the loading note until prices exist")

-- 10) sluzba: job po krokoch, cache, stale, prepocet najskor po min_recompute_seconds, zlyhanie
local u11, f11 = galaxy(8, 12)
local now = 1000
local logs = {}
local svc = service.new({ now = function() return now end, clock = os.clock, log = function(m, l) logs[#logs + 1] = (l or "") .. " " .. m end })
local core = { universe = u11, faction = f11, ctx = ctx, day = function() return u11.economy_last_day end }
t.check(svc:request(core, { v = 1, station_id = "st_01" }).reason == "computing", "first request: computing")
local ticks = 0
while svc.forecast == nil and ticks < 2000 do svc:tick(core); ticks = ticks + 1 end
t.check(svc.forecast ~= nil and ticks >= cfg.horizon_days + 2 and ticks == svc.forecast.computed.slices,
  "one slice per tick, phases start on their own slice: " .. ticks)
local r11 = svc:request(core, { v = 1, station_id = "st_01" })
t.check(r11.ok == true and r11.stale == nil, "cached reply")
svc:bump()
now = now + 10
local r12 = svc:request(core, { v = 1, station_id = "st_01" })
t.check(r12.ok == true and r12.stale == true and svc.job == nil, "stale reply, no recompute before the cooldown")
now = now + cfg.min_recompute_seconds
svc:request(core, { v = 1, station_id = "st_01" })
t.check(svc.job ~= nil, "recompute after the cooldown")
ed.universeDay(u11, f11, 13, ctx)
svc:tick(core)
t.check(svc.job == nil or svc.job.day == 13, "a day change drops the running job")
for _ = 1, 2000 do if svc.job == nil then break end svc:tick(core) end
t.check(svc.forecast.day == 13, "eager recompute after the new day")
t.check(svc:request(core, { v = 2 }).reason == "bad_request", "bad request refused")
local info = svc:diagInfo()
t.check(info.copy ~= nil and info.kb > 0, "diag info has timings and size")
local broken = { universe = u11, faction = { bogus = true }, ctx = ctx, day = function() return 14 end }
u11.economy_last_day = 14
for _ = 1, 20 do svc:tick(broken) end
t.check(svc:request(broken, { v = 1, station_id = "st_01" }).reason == "failed", "a failing job reports failed")
u11.economy_last_day = 13

-- 12) krajanie: rez po KAZDEJ jednotke (Lua 5.1 nesmie yieldovat cez pcall) da rovnaky vysledok
local function strip(f) local c = util.deepCopy(f); c.computed, c.bytes = nil, nil; return dump(c) end
local every = util.deepCopy(cfg)
every.slice_units = 1
local ua, fa = galaxy(8, 12)
fa.factions.apex.at_war_with, fa.factions.floran.at_war_with = "floran", "apex"
local whole = util.deepCopy(cfg)
whole.slice_units = 1e9
local ref = alm.run(ua, fa, ctx, whole)
local job1 = alm.newJob(ua, fa, ctx, every)
local n1 = 0
while not job1.step() do n1 = n1 + 1 end
t.check(n1 > 100 and strip(job1.forecast) == strip(ref), "slicing at every unit gives the same forecast (" .. n1 .. " slices)")

-- 13) skutocny den uprostred rozrobenej predpovede: rovnaky ako bez predpovede, na kazdej hranici rezu
local ub, fb = galaxy(8, 12)
ed.universeDay(ub, fb, 13, ctx)
local want_u, want_f = dump(ub), dump(fb)
local clean = true
for _, stop in ipairs({ 1, 5, 20, 60, 120, 200, 300 }) do
  local u, f = galaxy(8, 12)
  local j = alm.newJob(u, f, ctx, every)
  for _ = 1, stop do j.step() end
  ed.universeDay(u, f, 13, ctx)
  if dump(u) ~= want_u or dump(f) ~= want_f then clean = false; print("differs after slice", stop) end
end
t.check(clean, "a real day in the middle of a forecast is unaffected, whatever the slice")

-- sluzba: den uprostred jobu ho zahodi a vysledok je z noveho dna; zmena stavu pocas kopie restartuje
local uc, fc13 = galaxy(8, 12)
local ctx_day = { universe = uc, faction = fc13, ctx = ctx, day = function() return uc.economy_last_day end }
local svc2 = service.new({ now = function() return 5000 end })
svc2.cfg = every
svc2:tick(ctx_day); svc2:tick(ctx_day)
svc2:bump()
svc2:tick(ctx_day)
t.check(svc2.restarts == 1 and svc2.job ~= nil and svc2.job.rev == svc2.rev, "a change during the copy restarts the job")
for _ = 1, 60 do svc2:tick(ctx_day) end
t.check(svc2.job ~= nil and svc2.forecast == nil, "job is still in progress")
ed.universeDay(uc, fc13, 13, ctx)
for _ = 1, 5000 do svc2:tick(ctx_day); if svc2.forecast then break end end
t.check(svc2.forecast ~= nil and svc2.forecast.day == 13 and strip(svc2.forecast) == strip((function()
  local c = util.deepCopy(whole)
  local j = alm.newJob(uc, fc13, ctx, c, { rev = svc2.forecast.rev })
  while not j.step() do end
  return j.forecast
end)()), "after the real day the forecast is rebuilt from the new day only")

-- cena: rez po kazdej jednotke = rovnaky vysledok
do
  local u, f = galaxy(8, 12)
  local fx = alm.run(u, f, ctx, cfg)
  local rep13 = alm.slice(fx, "st_02", cfg, envs)
  local m = market(u, "st_02", fx.day)
  local a = price.newJob(m, rep13, price.context(), { units = 1e9 })
  local b = price.newJob(m, rep13, price.context(), { units = 1 })
  while not a.step() do end
  while not b.step() do end
  t.check(b.slices > 50 and dump(a.result) == dump(b.result), "sliced price projection equals the whole one (" .. b.slices .. " slices)")
end

-- 11) meranie (design A0)
for _, n in ipairs({ 8, 30 }) do
  local u, f = galaxy(n, 25)
  local rounds, ticks, worst_tick, slice_ms, bytes = 20, 0, 0, 0, 0
  local fx
  for _ = 1, rounds do
    fx = alm.run(u, f, ctx, cfg, { clock = os.clock })
    ticks = ticks + fx.computed.slices
    worst_tick = math.max(worst_tick, fx.computed.max_slice_ms)
  end
  local t0 = os.clock()
  local reply
  for _ = 1, rounds do
    reply = alm.slice(fx, "st_01", cfg, { factions = ctx.factions, thresholds = envs.thresholds,
      price_factor = envs.price_factor, universe = u })
  end
  slice_ms = (os.clock() - t0) * 1000 / rounds
  -- 200 poloziek: cenova cast na klientovi
  local m = market(u, "st_01", fx.day)
  for i = 1, 191 do
    local name = "sb2_bulk_" .. i
    ms.ensureItem(m, name, 100, tags.getItemParams(name, EXPORTS[i % 5 + 1], ctx.tags, ctx.ecfg))
  end
  ms.recomputeAll(m, ctx.ecfg)
  local pctx = price.context()
  local frames, worst_frame = 0, 0
  for _ = 1, 5 do
    local j = price.newJob(m, reply, pctx, { clock = os.clock, ms = cfg.slice_ms })
    local done = false
    while not done do
      local a = os.clock()
      done = j.step()
      worst_frame = math.max(worst_frame, (os.clock() - a) * 1000)
    end
    frames = frames + j.slices
  end
  bytes = fx.bytes
  print(string.format("MEASURE %2d stations: forecast ticks %d, worst tick %.0f ms, slice %.2f ms, reply %d B, forecast %d KB, "
    .. "client 200 items %d frames, worst frame %.0f ms", n, math.floor(ticks / rounds), worst_tick, slice_ms,
    alm.approxSize(reply), math.ceil(bytes / 1024), math.floor(frames / 5), worst_frame))
  t.check(alm.approxSize(reply) <= cfg.limits.reply_max_bytes, n .. " stations: reply within the limit")
end

-- 9) KI-082: predpoved s pripojenymi VSETKYMI hostitelmi nemeni zivy stav, nepise eventy ani storage.
-- Skutocny host sektorov (hysterezia, historia, Dennik) + spioni na ostatnych hostoch a hookoch.
do
  local sector_host = require("sb2_sector_host")
  local sector_config = require("sb2_sector_config")
  local sector_rules = require("sb2_sector_rules")
  local calls = {}
  local function spy(name)
    return setmetatable({}, { __index = function(_, k)
      return function() calls[#calls + 1] = name .. "." .. tostring(k) end
    end })
  end
  local function hosted(base)
    local c = {}
    for k, v in pairs(base) do c[k] = v end
    for _, name in ipairs({ "bounty", "contracts", "reputation", "power", "company", "assault", "jobs", "orbital" }) do
      c[name] = spy(name)
    end
    c.event_sink = function() calls[#calls + 1] = "event_sink" end
    c.faction_events = function() calls[#calls + 1] = "faction_events"; return nil end
    c.add_hook_event = function() calls[#calls + 1] = "add_hook_event" end
    return c
  end
  local u, f = galaxy(8, 12)
  local mem, saves, appended = {}, 0, 0
  local inner = { load = function(k) return util.deepCopy(mem[k]) end,
    save = function(k, v) saves = saves + 1; mem[k] = util.deepCopy(v) end }
  local L = { isEnabled = function() return true end, cause = function() return nil end,
    append = function() appended = appended + 1; return appended end, note = function() end,
    disable = function() end }
  local sec = sector_host.new({ inner = inner, cfg = sector_config.load(), names = sector_config.loadNames(),
    factions = ctx.factions, risk_cfg = sector_rules.riskConfig(ctx.escort_cfg), log = function() end,
    get_log = function() return L end })
  t.check(sec:init(u, f, 12), "9: real sector host starts")
  sec:save()
  -- skutocne dni pripravia hysterezne kandidaty (inak by predpoved nemala co posunut)
  local hctx = hosted(ctx)
  hctx.sectors = sec
  for d = 13, 16 do ed.universeDay(u, f, d, hctx) end
  sec:save()
  calls, saves, appended = {}, 0, 0
  local su, sf, ssec = dump(u), dump(f), dump(sec.state)
  alm.run(u, f, hctx, cfg)
  sec:save()
  t.check(#calls == 0, "9: the forecast calls no host hook (" .. table.concat(calls, ", ") .. ")")
  t.check(dump(u) == su and dump(f) == sf, "9: live universe and faction state unchanged")
  t.check(dump(sec.state) == ssec, "9: live sector state (hysteresis, history) unchanged")
  t.check(saves == 0 and appended == 0, "9: no storage write and no Deník event (" .. saves .. " saves, "
    .. appended .. " events)")
  -- druha poistka: universeDay s ctx.forecast preskoci hooky, aj keby ich tien neodstrihol
  local raw = hosted(ctx)
  raw.sectors = sec
  raw.forecast = { uncertain = {}, explain = {} }
  calls = {}
  local uc, fc2 = util.deepCopy(u), util.deepCopy(f)
  ed.universeDay(uc, fc2, 17, raw)
  sec:save()
  t.check(#calls == 0 and dump(sec.state) == ssec and saves == 0 and appended == 0,
    "9: universeDay with ctx.forecast skips every host hook (" .. table.concat(calls, ", ") .. ")")
  for _, name in ipairs({ "bounty", "contracts", "reputation", "power", "company", "assault", "jobs", "sectors",
    "orbital", "event_sink", "faction_events", "add_hook_event" }) do
    local found = false
    for _, x in ipairs(alm.SHADOW_STRIPPED or {}) do found = found or x == name end
    t.check(found, "9: shadow ctx strips " .. name)
  end
end

t.finish()
