-- mod/scripts/sb2_event_emit.lua
-- Emittery Galaxy Event Logu (docs/event-log.md 2.1, 4.1): meni vysledky systemov (universeDay,
-- registracia stanice, commit dorucenia) na drafty a zapisuje ich do sb2_event_log. Jedine miesto,
-- kde sa denník plni; systemy samy dostanu iba sink a vracaju data. Kazde volanie je v pcall:
-- vyjimka VYPNE dennik (hlasny error), ekonomika pokracuje (doc 8).
-- Used by: sb2_host_core (sink + hooky), sb2_universe_host (otazky panelu)
-- Performance: raz za ekonomicky den a pri commite dorucenia/registracii, O(akcie + nove eventy)
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_util = sb2_load("sb2_util")
local sb2_event_log = sb2_load("sb2_event_log")
local sb2_faction_state = sb2_load("sb2_faction_state")
local sb2_station = sb2_load("sb2_station")
local sb2_boss_report = sb2_load("sb2_boss_report")
local sb2_grid_events = sb2_load("sb2_grid_events")
local sb2_tf_events = sb2_load("sb2_tf_events")

local sb2_event_emit = {}
local Emit = {}
Emit.__index = Emit

-- i18n kluce chyb odpovede (sb2.universe.eventLog)
sb2_event_emit.ERR_BAD_REQUEST = "event.error.bad_request"
sb2_event_emit.ERR_UNAVAILABLE = "event.error.unavailable"
sb2_event_emit.ERR_NOT_ADMIN = "event.error.not_admin"

-- Public API (stable)
-- opts = { log = sb2_event_log instance (po open), cfg = sb2_event_log config, factions = factions
--          config (ctx.factions), tfcfg = trade flow config, food_category = string,
--          pressure = fn()->bool|nil (spolocne storage: true = blizi sa k limitu),
--          trim = fn()->number|nil (hlavne storage: bajty, ktore treba uvolnit), trim_keep = number,
--          chain_rules = sb2_chains rules|nil (udalosti market.chain_shortage) }
function sb2_event_emit.new(opts)
  sb2_util.require(type(opts) == "table" and type(opts.log) == "table", "event emit: log required")
  sb2_util.require(type(opts.cfg) == "table" and type(opts.cfg.thresholds) == "table", "event emit: cfg required")
  sb2_util.require(type(opts.factions) == "table", "event emit: factions config required")
  sb2_util.require(type(opts.tfcfg) == "table" and type(opts.tfcfg.blockade_delay_days) == "number",
    "event emit: trade flow config required")
  return setmetatable({ log = opts.log, cfg = opts.cfg, factions = opts.factions, tfcfg = opts.tfcfg,
    food = opts.food_category or "food", pressure = opts.pressure, last_shrink_day = -1,
    trim = opts.trim, trim_keep = opts.trim_keep, last_trim_day = -1,
    chain = opts.chain_rules }, Emit)
end

-- Internal: pcall okolo emittera; vyjimka vypne dennik, nikdy nepusti chybu do ekonomiky
local function _guard(self, name, fn, ...)
  if not self.log:isEnabled() then return end
  local ok, err = pcall(fn, self, ...)
  if not ok then self.log:disable("emitter '" .. name .. "' failed: " .. tostring(err)) end
end

-- Internal
local function _round2(v) return math.floor(v * 100 + 0.5) / 100 end
local function _short(s) return sb2_util.truncateUtf8(tostring(s), 64) end
local function _pair(a, b) if a < b then return a .. "|" .. b end return b .. "|" .. a end

-- Internal: zoznam priciny bez dier (nil hodnoty sa vynechaju)
local function _causes(...)
  local out = {}
  for i = 1, select("#", ...) do
    local v = select(i, ...)
    if v ~= nil then out[#out + 1] = v end
  end
  return out
end

-- Internal: cislo z id eventu "ev_0031"
local function _evSeq(id) return tonumber(tostring(id):match("^ev_(%d+)$")) end

-- Internal: druhy den: nove blokady frakcie, ktore vznikli v dnesnom dni (id >= first_seq)
local function _newBlockades(fs, fid, first_seq)
  local out = {}
  for i = 1, #fs.events do
    local ev = fs.events[i]
    local seq = _evSeq(ev.id)
    if ev.type == "blockade" and ev.faction == fid and seq ~= nil and seq >= first_seq then out[#out + 1] = ev end
  end
  return out
end

-- Internal: blokada zacala (+ pripadne vojna)
local function _blockadeStart(self, fs, fid, ev, a, d)
  local L = self.log
  local causes = {}
  local c1 = L:cause(a.rule == "R2" and ("war:" .. _pair(fid, fs.factions[fid].at_war_with or "?"))
    or ("fac:" .. fid .. ":aggr"), d)
  if c1 then causes[1] = c1 end
  local n = L:append({ t = "faction.blockade_start", d = d, c = causes,
    p = { faction = fid, station = _short(ev.target_station), until_day = ev.expires_day } })
  L:note("fev:" .. ev.id, n, d)
  L:note("fac:" .. fid .. ":blk", n, d)
  L:note("st:" .. ev.target_station .. ":blk", n, d)
  return n
end

-- Internal: hysteresis transition of one station category; nil = no change
local function _transition(flag, v, th)
  if flag == nil then
    if v < th.shortage_low then return "market.shortage", "low" end
    if v > th.surplus_high then return "market.surplus", "high" end
  elseif flag == "low" and v > th.shortage_end then return "market.shortage_end", nil
  elseif flag == "high" and v < th.surplus_end then return "market.surplus_end", nil end
  return nil
end

local SUPPLY_KINDS = { "market.shortage", "market.shortage_end", "market.surplus", "market.surplus_end" }
local SUPPLY_START = { ["market.shortage"] = true, ["market.surplus"] = true }

-- Internal: up to 3 distinct causes of the grouped changes
local function _supplyCauses(L, list, start, d)
  local out, seen = {}, {}
  local function add(c)
    if c ~= nil and not seen[c] and #out < 3 then seen[c] = true; out[#out + 1] = c end
  end
  for i = 1, #list do
    local sid = list[i].sid
    if start then
      for _, suffix in ipairs({ "press", "blk", "delay" }) do add(L:cause("st:" .. sid .. ":" .. suffix, d)) end
    else
      add(L:cause("st:" .. sid .. ":" .. list[i].cat, d))
    end
  end
  return out
end

-- Internal: flags and cause keys move ONLY when the record was written (daily cap: retried next day)
local function _supplyWritten(L, list, n, d)
  if n == nil then return end
  for i = 1, #list do
    local e = list[i]
    local key = "st:" .. e.sid .. ":" .. e.cat
    if e.newflag ~= nil then L:note(key, n, d) else L:clearCause(key) end
    L:setFlag(e.sid, e.cat, e.newflag)
  end
end

-- Internal: snapshoty stanic -> shortage/surplus udalosti s hysterezou. rows = { { sid, snapshot } }.
-- Per category and kind: up to thresholds.supply_individual_max stations get their own record, more
-- are summarised in one `<kind>_wide` record so supply news cannot push other events out of the day.
local function _supply(self, rows, d)
  local L, th = self.log, self.cfg.thresholds
  local groups = {}  -- [kind][category] = { { sid, cat, value, newflag } }
  for i = 1, #rows do
    local sid, snapshot = rows[i].sid, rows[i].snapshot
    for _, cat in ipairs(sb2_util.sortedKeys(snapshot)) do
      local v = snapshot[cat]
      if type(v) == "number" and v == v then
        local kind, newflag = _transition(L:flag(sid, cat), v, th)
        if kind ~= nil then
          groups[kind] = groups[kind] or {}
          local list = groups[kind][cat]
          if list == nil then list = {}; groups[kind][cat] = list end
          list[#list + 1] = { sid = sid, cat = cat, value = v, newflag = newflag }
        end
      end
    end
  end
  for _, kind in ipairs(SUPPLY_KINDS) do
    for _, cat in ipairs(sb2_util.sortedKeys(groups[kind] or {})) do
      local list = groups[kind][cat]
      local start = SUPPLY_START[kind]
      if #list <= th.supply_individual_max then
        for i = 1, #list do
          local one = { list[i] }
          local n = L:append({ t = kind, d = d, c = _supplyCauses(L, one, start, d),
            p = { category = _short(cat), station = _short(list[i].sid), value = _round2(list[i].value) } })
          _supplyWritten(L, one, n, d)
        end
      else
        local best = list[1]  -- most extreme station names the record
        for i = 2, #list do
          local v = list[i].value
          if (kind == "market.shortage" and v < best.value) or (kind ~= "market.shortage" and v > best.value) then best = list[i] end
        end
        local subjects = { "st:" .. _short(best.sid) }
        for i = 1, #list do
          if #subjects >= 4 then break end
          if list[i] ~= best then subjects[#subjects + 1] = "st:" .. _short(list[i].sid) end
        end
        local n = L:append({ t = kind .. "_wide", d = d, c = _supplyCauses(L, list, start, d), sub = subjects,
          p = { category = _short(cat), count = #list, station = _short(best.sid) } })
        _supplyWritten(L, list, n, d)
      end
    end
  end
end

-- Internal: industrial chains: production cut of an exported category starts / ends (hysteresis flag
-- "chain:<category>"). More changes than chain.chain_events_per_day = one summary per category.
local function _chainShortages(self, stations, d)
  local rules, L = self.chain, self.log
  if rules == nil then return end
  local groups = { start = {}, stop = {} }
  local total = { start = 0, stop = 0 }
  local out_of = {}
  for i = 1, #rules.category_chains do out_of[rules.category_chains[i]["out"]] = true end
  local cats = sb2_util.sortedKeys(out_of)
  for i = 1, #stations do
    local rec = stations[i]
    for k = 1, #cats do
      local cat = cats[k]
      local ratio = (rec.chain_cut and rec.chain_cut[cat]) or 1
      local flag = L:flag(rec.station_id, "chain:" .. cat)
      local side = nil
      if flag == nil and ratio < rules.events.cut_threshold then side = "start"
      elseif flag ~= nil and ratio >= rules.events.end_threshold then side = "stop" end
      if side ~= nil then
        local list = groups[side][cat]
        if list == nil then list = {}; groups[side][cat] = list end
        list[#list + 1] = { sid = rec.station_id, cat = cat, cause = rec.chain_cause and rec.chain_cause[cat] or nil }
        total[side] = total[side] + 1
      end
    end
  end
  local function written(list, n, start)
    if n == nil then return end
    for i = 1, #list do
      local key = "st:" .. list[i].sid .. ":chain:" .. list[i].cat
      if start then L:note(key, n, d) else L:clearCause(key) end
      L:setFlag(list[i].sid, "chain:" .. list[i].cat, start and "low" or nil)
    end
  end
  for _, side in ipairs({ "start", "stop" }) do
    local start = side == "start"
    local kind = start and "market.chain_shortage" or "market.chain_shortage_end"
    local single = total[side] <= rules.events.chain_events_per_day
    for _, cat in ipairs(sb2_util.sortedKeys(groups[side])) do
      local list = groups[side][cat]
      local first = list[1]
      local causes = {}
      if start then
        causes = _causes(L:cause("st:" .. first.sid .. ":" .. (first.cause and first.cause["in"] or ""), d),
          L:cause("st:" .. first.sid .. ":blk", d))
      else
        causes = _causes(L:cause("st:" .. first.sid .. ":chain:" .. cat, d))
      end
      local function params(e)
        local p = { cat = _short(cat), station = _short(e.sid) }
        if start then
          p.in_cat = _short(e.cause and e.cause["in"] or "?")
          p.cause = e.cause and e.cause.kind or "use"
        end
        return p
      end
      if single then
        for i = 1, #list do
          local n = L:append({ t = kind, d = d, c = i == 1 and causes or {}, p = params(list[i]) })
          written({ list[i] }, n, start)
        end
      else
        local p = params(first)
        p.count = #list
        local n = L:append({ t = kind .. "_wide", d = d, c = causes, p = p, sub = { "st:" .. _short(first.sid) } })
        written(list, n, start)
      end
    end
  end
end

-- Internal: jeden simulovany den (sink z sb2_economy_day.universeDay)
local function _day(self, info)
  local L, d = self.log, info.day
  L:setDay(d)
  if info.skipped ~= nil then
    L:append({ t = "system.catchup_skipped", d = d, p = { from_day = info.skipped.from, to_day = info.skipped.to } })
  end
  -- 1) trade flow: oneskorene konvoje, denny suhrn
  for i = 1, #(info.delayed or {}) do
    local c = info.delayed[i]
    local cause = c.blocked_by and L:cause("fac:" .. c.blocked_by .. ":blk", d) or nil
    local n = L:append({ t = "convoy.delayed", d = d, c = _causes(cause),
      p = { category = _short(c.category), convoy = _short(c.id), days = self.tfcfg.blockade_delay_days,
        from = _short(c.source_station), to = _short(c.dest_station) } })
    L:note("st:" .. c.dest_station .. ":delay", n, d)
  end
  -- stratene konvoje (convoy-escort 7): pricina = vojna / blokada v denniku
  for i = 1, #(info.lost or {}) do
    local c = info.lost[i]
    local by = c.lost.by or { k = "base" }
    local cause = nil
    if by.k == "war" then cause = L:cause("war:" .. _pair(c.faction, by.f), d)
    elseif by.k == "blockade" then cause = L:cause("fac:" .. by.f .. ":blk", d) end
    local n = L:append({ t = "convoy.lost", d = d, c = _causes(cause),
      p = { category = _short(c.category), convoy = _short(c.id), from = _short(c.source_station),
        odds = math.floor(100 * (c.risk.now or c.risk.p) + 0.5), to = _short(c.dest_station), via = by.k,
        who = _short(by.f or by.id or "-") } })
    L:note("conv:" .. c.id, n, d)  -- pricina vraku konvoja (orbital.wreck)
  end
  local created = info.convoys or {}
  if #created > 0 then
    local arrivals = 0
    for i = 1, #(info.universe and info.universe.trade_flows or {}) do
      local c = info.universe.trade_flows[i]
      if c.arrive_day == d and c.status ~= "lost" then arrivals = arrivals + 1 end
    end
    local first = created[1]
    L:append({ t = "trade.day_summary", d = d, p = { arrivals = arrivals, convoys = #created,
      top_route = _short(string.sub(first.source_station, 1, 30) .. ">" .. string.sub(first.dest_station, 1, 30)) } })
  end
  -- 1b) nedostatok / prebytok vsetkych stanic s dennym signalom (aj nenacitanych), pred FIS kvoli pricinam
  local rows = {}
  for _, rec in ipairs(info.universe and info.universe.known_stations or {}) do
    if rec.availability ~= nil then rows[#rows + 1] = { sid = rec.station_id, snapshot = rec.category_snapshot } end
  end
  _supply(self, rows, d)
  _chainShortages(self, info.universe and info.universe.known_stations or {}, d)
  -- 2) FIS akcie v poradi frakcii
  local fs = info.faction_state
  local first_seq = info.first_event_seq or 1
  for _, fid in ipairs(sb2_util.sortedKeys(info.actions or {})) do
    local a, f = info.actions[fid], fs.factions[fid]
    if a.type == "RAISE_AGGRESSION" then
      local causes = {}
      local sphere = sb2_faction_state.sphere(fs, fid, self.factions)
      for i = 1, #sphere do
        local c = L:cause("st:" .. sphere[i] .. ":" .. self.food, d)
        if c then causes[#causes + 1] = c end
        if #causes >= 3 then break end
      end
      local n = L:append({ t = "faction.aggression_raised", d = d, c = causes,
        p = { aggression = f.aggression, faction = fid, hunger = _round2(f.hunger or 0) } })
      L:note("fac:" .. fid .. ":aggr", n, d)
    elseif a.type == "CALM_DOWN" then
      L:append({ t = "faction.calmed", d = d,
        p = { aggression = f.aggression, faction = fid, hunger = _round2(f.hunger or 0) } })
      if f.aggression == 0 then L:clearCause("fac:" .. fid .. ":aggr") end
    elseif a.type == "BLOCKADE" or a.type == "CONTINUE_WAR" then
      local evs = _newBlockades(fs, fid, first_seq)
      local last_n = nil
      for i = 1, #evs do last_n = _blockadeStart(self, fs, fid, evs[i], a, d) end
      if a.type == "BLOCKADE" and a.war and last_n ~= nil and f.at_war_with ~= nil then
        local n = L:append({ t = "faction.war_declared", d = d, c = { last_n }, p = { enemy = f.at_war_with, faction = fid } })
        L:note("war:" .. _pair(fid, f.at_war_with), n, d)
      end
    elseif a.type == "PEACE" then
      local enemy = a.target
      local inputs = f.motivation and f.motivation.inputs or {}
      local war_key = "war:" .. _pair(fid, enemy)
      local n = L:append({ t = "faction.peace", d = d, c = _causes(L:cause(war_key, d)),
        p = { enemy = enemy, faction = fid, war_days = inputs.war_days or 0 } })
      L:note("fac:" .. fid .. ":peace", n, d)
      L:note("fac:" .. enemy .. ":peace", n, d)
      L:clearCause(war_key)
    end
  end
  -- 3) skoncene blokady (expirovali dnes, alebo ich ukoncil mier / zanik frakcie)
  for i = 1, #fs.events do
    local ev = fs.events[i]
    if ev.type == "blockade" and ev.expires_day == d then
      local ended = ev.ended_by or "expired"
      local causes = _causes(L:cause("fev:" .. ev.id, d), ended == "peace" and L:cause("fac:" .. ev.faction .. ":peace", d) or nil)
      L:append({ t = "faction.blockade_end", d = d, c = causes,
        p = { ended_by = _short(ended), faction = ev.faction, station = _short(ev.target_station) } })
      L:clearCause("fev:" .. ev.id)
    end
  end
  L:endDay(d)
end

-- Public API (stable)
-- Sink pre ctx.event_sink (sb2_economy_day.universeDay): po kazdom simulovanom dni.
-- info = { day, actions, faction_state, first_event_seq, convoys, delayed, universe, skipped? }
function Emit:onDay(info)
  _guard(self, "onDay", _day, info)
end

-- Public API (stable)
-- Nova stanica (host registerStation). rec = zaznam known_stations.
function Emit:onRegister(rec, day)
  _guard(self, "onRegister", function(s)
    s.log:setDay(day)
    local system = rec.system_key
    if system == nil and type(rec.world_coords) == "table" and #rec.world_coords >= 3 then
      system = sb2_station.systemKey(rec.world_coords)
    end
    local draft = { t = "station.registered", d = day, p = { station = _short(rec.station_id), system = _short(system or "?") } }
    if system == nil then draft.sub = { "st:" .. _short(rec.station_id) } end
    s.log:append(draft)
  end)
end

-- Internal: dovod ceny -> kratky kluc pre lang `reason.<x>` (blockade_apex -> blockade)
local function _reason(label)
  label = tostring(label or "supply_demand")
  local head = label:match("^(%a+)_")
  if head == "blockade" or head == "war" or head == "convoy" then return head end
  return _short(label)
end

-- Internal: `result.notable` od agenta stanice (max max_notable polozek, tolerantne: zla polozka sa preskoci)
local function _notable(self, sid, list, d)
  local L = self.log
  for i = 1, math.min(#list, self.cfg.thresholds.max_notable) do
    local e = list[i]
    if type(e) == "table" and type(e.item) == "string" and type(e.pct) == "number" and e.pct == e.pct then
      local pct = math.floor(e.pct + 0.5)
      if e.kind == "player_pressure" then
        local who = (type(e.player) == "string" and #e.player > 0) and _short(e.player) or sb2_event_log.UNKNOWN_PLAYER
        local n = L:append({ t = "market.player_pressure", d = d,
          p = { item = _short(e.item), pct = pct, player = who, station = _short(sid) } })
        L:note("st:" .. sid .. ":press", n, d)
      elseif e.kind == "price_shock" then
        local reason = _reason(e.reason)
        local cause = nil
        if reason == "blockade" then cause = L:cause("st:" .. sid .. ":blk", d)
        elseif reason == "player_pressure" then cause = L:cause("st:" .. sid .. ":press", d) end
        L:append({ t = "market.price_shock", d = d, c = _causes(cause),
          p = { item = _short(e.item), pct = pct, reason = reason, station = _short(sid) } })
      end
    end
  end
end

-- Public API (stable)
-- Po commite dorucenia (host): result = vysledok agenta (snapshot, notable, duplicate).
function Emit:onDelivery(sid, result, day)
  _guard(self, "onDelivery", function(s)
    if type(result) ~= "table" or result.duplicate then return end
    s.log:setDay(day)
    if type(result.notable) == "table" then _notable(s, sid, result.notable, day) end
    if type(result.snapshot) == "table" then _supply(s, { { sid = sid, snapshot = result.snapshot } }, day) end
  end)
end

-- Public API (stable)
-- Report o zabitom bossovi od hraca (sb2.universe.bossReport). Dedupe podla report_id (aj po restarte),
-- `system` zo suradnic hraca. Vrati { ok, accepted, duplicate?, n? }; vypnuty dennik = accepted = false
-- (hrac report zahodi, ostava vo world property); neplatny report = { ok = false, error }.
function Emit:onBossReport(report, coords, day)
  local good = sb2_boss_report.check(report)
  if not good then return { ok = false, error = sb2_event_emit.ERR_BAD_REQUEST } end
  if not self.log:isEnabled() then return { ok = true, accepted = false } end
  if self.log:seenReport(report.report_id) then return { ok = true, accepted = true, duplicate = true } end
  local out = { ok = true, accepted = true }
  _guard(self, "onBossReport", function(s)
    s.log:setDay(day)
    local n = s.log:append(sb2_boss_report.buildDraft(report, coords, day))
    s.log:markReport(report.report_id)
    out.n = n
  end)
  if not self.log:isEnabled() then return { ok = true, accepted = false } end
  return out
end

-- Public API (stable)
-- Hlasenie monitora siete (sb2.universe.gridReport). Vrati { ok, accepted, n? }; accepted = false pri
-- vypnutom denniku alebo ked ho zahodil limiter; neplatne hlasenie = { ok = false, error }.
function Emit:onGridReport(report, day)
  if not sb2_grid_events.check(report) then return { ok = false, error = sb2_event_emit.ERR_BAD_REQUEST } end
  if not self.log:isEnabled() then return { ok = true, accepted = false } end
  local out = { ok = true, accepted = false }
  _guard(self, "onGridReport", function(s)
    if s.grid_limiter == nil then s.grid_limiter = sb2_grid_events.newLimiter(sb2_grid_events.loadConfig()) end
    s.log:setDay(day)
    if not s.grid_limiter:allow(report, day) then return end
    local draft = sb2_grid_events.buildDraft(report, day)
    local key = "grid:" .. report.world_id
    if report.kind == "restored" then draft.c = _causes(s.log:cause(key, day)) end
    out.n = s.log:append(draft)
    out.accepted = out.n ~= nil
    if report.kind == "blackout" then s.log:note(key, out.n, day) end
  end)
  return out
end

-- Public API (stable)
-- Terraforming core report (sb2.universe.terraformReport). The core already caps the events per day.
function Emit:onTerraformReport(report, day)
  if not sb2_tf_events.check(report) then return { ok = false, error = sb2_event_emit.ERR_BAD_REQUEST } end
  if not self.log:isEnabled() then return { ok = true, accepted = false } end
  local out = { ok = true, accepted = false }
  _guard(self, "onTerraformReport", function(s)
    s.log:setDay(day)
    out.n = s.log:append(sb2_tf_events.buildDraft(report, day))
    out.accepted = out.n ~= nil
  end)
  return out
end

-- Public API (stable)
-- Zapis dennika (vola Host:flush). Pri blizeacom sa limite spolocneho storage zmensi (max 1x za den).
function Emit:flush()
  -- orezanie PRED zapisom (nad ~90 % limitu), aby zapis nikdy nenarazil na strop
  if self.trim ~= nil and self.log:isEnabled() then
    local tok, err = pcall(function()
      local need = self.trim()
      if need == nil then return end
      local dropped = self.log:trim(need, self.trim_keep)
      if dropped > 0 and self.last_trim_day ~= self.log.day then
        self.last_trim_day = self.log.day
        self.log:append({ t = "system.history_trimmed", d = self.log.day,
          p = { day = self.log.day, dropped = dropped } }, true)
      end
    end)
    if not tok then self.log:disable("trimming failed: " .. tostring(err)) end
  end
  if not self.log:isEnabled() then return false end
  local ok = self.log:flush()
  if ok and self.pressure ~= nil and self.log:isEnabled() and self.last_shrink_day ~= self.log.day then
    local pok, high = pcall(self.pressure)
    if pok and high == true then
      self.last_shrink_day = self.log.day
      self.log:shrink("mod storage is near its soft limit")
      ok = self.log:flush()
    end
  end
  return ok
end

-- Public API (stable)
function Emit:sync() return self.log:sync() end

-- Public API (stable)
-- Odpoved na sb2.universe.eventLog: args = { since?, before?, limit?, prefix? }; since inclusive (n >= since),
-- before exclusive (n < before), od najnovsieho. -> { ok, disabled, total, records, compacted } | { ok = false, error = i18n key }
function Emit:reply(args)
  args = args or {}
  if type(args) ~= "table" then return { ok = false, error = sb2_event_emit.ERR_BAD_REQUEST } end
  local function intOrNil(v) return v == nil or (type(v) == "number" and v == math.floor(v) and v >= 0) end
  if not (intOrNil(args.since) and intOrNil(args.before) and intOrNil(args.limit)
    and (args.prefix == nil or (type(args.prefix) == "string" and #args.prefix <= 64))) then
    return { ok = false, error = sb2_event_emit.ERR_BAD_REQUEST }
  end
  local L = self.log
  if not L:isEnabled() then return { ok = true, disabled = true, total = 0, records = {} } end
  local limit = math.min(args.limit or 50, self.cfg.query_max)
  if limit < 1 then limit = 1 end
  local ok, recs = pcall(function()
    local r = L:query({ since = args.since, before = args.before, limit = limit, prefix = args.prefix })
    return r
  end)
  if not ok then
    L:disable("query failed: " .. tostring(recs))
    return { ok = true, disabled = true, total = 0, records = {} }
  end
  -- compacted: dennik uz niekedy zahodil / skompaktoval zaznamy (hot ring sa otocil), takze starsia historia
  -- moze chybat (prehlad bossov podla toho ukaze pocty ako ">="); je to hruba, konzervativna informacia
  local st = L.m.stats
  local compacted = ((st.compacted or 0) + (st.chronicle_dropped or 0) + (st.damaged_lost or 0)) > 0
  return { ok = true, disabled = false, total = L:count(), records = recs, log_uid = L:logUid(),
    last = L.m.next_n - 1, compacted = compacted }
end

_G["sb2_event_emit"] = sb2_event_emit
return sb2_event_emit
