-- mod/scripts/sb2_almanac.lua
-- Galakticky almanach (docs/galactic-almanac.md): predpoved na `horizon_days` ekonomickych dni.
-- Tienovy krok = TEN ISTY sb2_economy_day.universeDay nad KOPIOU universe a faction stavu (bez hookov
-- a bez hodu prepadu: ctx.forecast), po jednom dni na krok jobu. Vysledok zije iba v pamati, nic sa
-- neuklada a zivy stav sa nemeni. Vysek pre jednu stanicu = odpoved sb2.universe.almanac.
-- Used by: sb2_universe_host (job po dennom kroku, sprava almanac); cenovu cast robi sb2_almanac_price
-- Performance: cold path; jeden krok jobu na jeden update hosta (kopia | den | index), update bez jobu
-- = jedno porovnanie
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_budget = sb2_load("sb2_budget")
local sb2_util = sb2_load("sb2_util")
local sb2_config = sb2_load("sb2_config")
local sb2_station = sb2_load("sb2_station")
local sb2_faction_state = sb2_load("sb2_faction_state")
local sb2_economy_day = sb2_load("sb2_economy_day")

local sb2_almanac = {}

sb2_almanac.CONFIG_PATH = "/configs/sb2_almanac.config"
sb2_almanac.PROTOCOL_VERSION = 1

local KNOWN = { schema_version = true, enabled = true, horizon_days = true, eager_after_day = true,
  min_recompute_seconds = true, price_threshold_pct = true, jitter_band = true, near_threshold = true,
  limits = true, slice_ms = true, slice_units = true, _comment = true }

-- Public API (stable)
-- Validacia configu; chyba pomenuje pole.
function sb2_almanac.validateConfig(cfg)
  local R = sb2_util.require
  R(type(cfg) == "table" and cfg.schema_version == 1, "almanac config: schema_version must be 1")
  for name in pairs(cfg) do R(KNOWN[name], "almanac config: unknown field '" .. tostring(name) .. "'") end
  for _, name in ipairs({ "enabled", "eager_after_day", "jitter_band" }) do
    R(type(cfg[name]) == "boolean", "almanac config: '" .. name .. "' must be a boolean")
  end
  local h = cfg.horizon_days
  R(type(h) == "number" and h == math.floor(h) and h >= 1 and h <= 5, "almanac config: 'horizon_days' must be an integer 1..5")
  for _, name in ipairs({ "slice_ms", "slice_units" }) do
    R(type(cfg[name]) == "number" and cfg[name] > 0, "almanac config: '" .. name .. "' must be a number > 0")
  end
  for _, name in ipairs({ "min_recompute_seconds", "price_threshold_pct" }) do
    R(type(cfg[name]) == "number" and cfg[name] >= 0, "almanac config: '" .. name .. "' must be a number >= 0")
  end
  local near = cfg.near_threshold
  R(type(near) == "table" and type(near.aggression_steps) == "number" and type(near.availability) == "number",
    "almanac config: 'near_threshold' needs aggression_steps and availability")
  local lim = cfg.limits
  R(type(lim) == "table", "almanac config: 'limits' must be an object")
  for _, name in ipairs({ "reply_max_bytes", "max_headlines", "max_convoy_rows" }) do
    R(type(lim[name]) == "number" and lim[name] >= 1, "almanac config: 'limits." .. name .. "' must be a number >= 1")
  end
  return true
end

-- Public API (stable)
function sb2_almanac.loadConfig()
  local cfg = sb2_config.load(sb2_almanac.CONFIG_PATH)
  sb2_almanac.validateConfig(cfg)
  return cfg
end

-- Internal: cislo z id "convoy_000012"
local function _seq(id) return tonumber(string.match(tostring(id), "(%d+)$")) or 0 end

local function _copy(v)
  if v == nil then return nil end
  return sb2_util.deepCopy(v)
end

local function _systemKey(rec)
  if rec.system_key ~= nil then return rec.system_key end
  if type(rec.world_coords) == "table" and #rec.world_coords >= 3 then return sb2_station.systemKey(rec.world_coords) end
  return nil
end

-- Internal: kopia universe s maskou (6.2): inboxy a doruceni prazdne, nove eventy tiena sa do nich zachytia.
-- Zoznamy stanic a konvojov sa zachytia naraz (referencie), prvky sa kopiruju po jednom medzi rezmi.
local function _maskedUniverse(u)
  local stations, flows = {}, {}
  for i = 1, #u.known_stations do stations[i] = u.known_stations[i] end
  for i = 1, #(u.trade_flows or {}) do flows[i] = u.trade_flows[i] end
  return {
    schema_version = u.schema_version, world_seed = u.world_seed, economy_last_day = u.economy_last_day,
    current_day = u.current_day, trade_flow_last_day = u.trade_flow_last_day,
    next_convoy_seq = u.next_convoy_seq, next_event_seq = u.next_event_seq,
    known_stations = stations, trade_flows = flows,
    station_inbox = {}, station_event_inbox = {}, pending_deliveries = {}, outbound_acked = {}, delivery_seq = {},
    inbox_dropped = { total = 0, by_station = {} },
  }
end

-- Internal: hostitelia a hooky s vedlajsimi ucinkami (zivy stav, storage, Dennik); tien ich nesmie volat (KI-082).
-- Novy hostitel v ctx patri sem; sb2_economy_day.universeDay ich pri ctx.forecast aj tak preskoci.
sb2_almanac.SHADOW_STRIPPED = { "bounty", "contracts", "reputation", "power", "company", "assault", "jobs",
  "sectors", "orbital", "event_sink", "faction_events", "add_hook_event" }

-- Internal: tienovy ctx = produkcny bez vsetkeho, co ma vedlajsie ucinky
local function _shadowCtx(ctx, log)
  local out = {}
  for k, v in pairs(ctx) do out[k] = v end
  for _, name in ipairs(sb2_almanac.SHADOW_STRIPPED) do
    out[name] = nil
  end
  out.log = log and function(m) log("[SB2_ALMANAC] shadow " .. tostring(m), "debug") end or nil
  out.forecast = { uncertain = {}, explain = {} }
  return out
end

-- Internal: udaje stanic pre jeden den (dnes aj d+k)
local function _stationDay(universe, fs, factions)
  local out = {}
  for i = 1, #universe.known_stations do
    sb2_budget.tick()
    local rec = universe.known_stations[i]
    out[rec.station_id] = {
      supply = _copy(rec.availability) or {}, level = _copy(rec.category_snapshot) or {},
      cut = _copy(rec.chain_cut), cause = _copy(rec.chain_cause),
      owner = sb2_faction_state.sphereOwner(fs, rec.station_id, factions),
    }
  end
  return out
end

-- Internal: odhad velkosti (JSON) s tickom; vysledok jobu sa meria raz, nie pri kazdom /sb2 status
local function _bytes(v)
  local t = type(v)
  if t == "string" then return #v + 2 end
  if t ~= "table" then return 8 end
  local n = 2
  for k, x in pairs(v) do
    if type(k) == "string" then n = n + #k + 3 end
    n = n + _bytes(x) + 1
  end
  sb2_budget.tick()
  return n
end

-- Public API (stable)
-- Novy job predpovede pre den universe.economy_last_day. Zivy stav sa iba cita.
-- opts = { log(msg, level)?, clock = fn() -> sekundy (os.clock)? , rev? }.
-- job.step() spravi JEDEN rez (cfg.slice_ms) a vrati true ked je job.forecast hotovy.
-- job.copying = este sa cita zivy stav (zmena vtedy = dovod zacat odznova).
function sb2_almanac.newJob(universe, faction_state, ctx, cfg, opts)
  sb2_util.require(type(universe) == "table" and type(universe.economy_last_day) == "number",
    "almanac: universe with economy_last_day required")
  sb2_util.require(type(faction_state) == "table" and type(ctx) == "table", "almanac: faction state and ctx required")
  sb2_almanac.validateConfig(cfg)
  opts = opts or {}
  local day, H = universe.economy_last_day, cfg.horizon_days
  local job = { day = day, done = false, rev = opts.rev or 0, universe = universe, copying = true, phase = "copy" }
  local computed = { days_ms = {}, copy_ms = 0, index_ms = 0, max_slice_ms = 0, slices = 0 }

  local function work()
    -- zoznamy a frakcny stav naraz v prvom reze, aby boli konzistentne
    local su = _maskedUniverse(universe)
    local sf = _copy(faction_state)
    local sctx = _shadowCtx(ctx, opts.log)
    local f = { v = sb2_almanac.PROTOCOL_VERSION, day = day, horizon = H, rev = job.rev, stations = {}, convoys = {},
      new_convoys = {}, uncertain = sctx.forecast.uncertain, fs = {}, actions = {}, explain = {},
      computed = computed }
    f.first_seq = su.next_convoy_seq or 1
    for i = 1, #su.known_stations do su.known_stations[i] = sb2_budget.copy(su.known_stations[i]) end
    for i = 1, #su.trade_flows do su.trade_flows[i] = sb2_budget.copy(su.trade_flows[i]) end
    job.copying = false
    f.info = {}
    for i = 1, #su.known_stations do
      sb2_budget.tick()
      local r = su.known_stations[i]
      f.info[r.station_id] = { name = r.display_name, system_key = _systemKey(r),
        coords = _copy(r.world_coords), snapshot_day = r.snapshot_day }
    end
    f.convoys = sb2_budget.copy(su.trade_flows)
    f.stations[0] = _stationDay(su, sf, ctx.factions)
    f.fs[0] = sb2_budget.copy(sf)
    for k = 1, H do
      sb2_budget.cut()
      job.phase = k
      sctx.forecast.explain = {}
      local result = sb2_economy_day.universeDay(su, sf, day + k, sctx)
      sb2_budget.tick()
      f.stations[k] = _stationDay(su, sf, ctx.factions)
      f.fs[k] = sb2_budget.copy(sf)
      f.explain[k] = sctx.forecast.explain
      f.actions[k] = result.actions or {}
    end
    sb2_budget.cut()
    job.phase = "index"
    for i = 1, #su.trade_flows do
      sb2_budget.tick()
      local c = su.trade_flows[i]
      if _seq(c.id) >= f.first_seq then f.new_convoys[#f.new_convoys + 1] = c end
    end
    -- eventy z tienovych inboxov: iba konvoje, ktore UZ odisli (polozky novych su "hod", 4.1)
    f.inbox = {}
    for sid, list in pairs(su.station_inbox) do
      for i = 1, #list do
        sb2_budget.tick()
        local ev = list[i]
        if ev.convoy_id ~= nil and _seq(ev.convoy_id) < f.first_seq then
          local box = f.inbox[sid] or {}
          f.inbox[sid] = box
          box[#box + 1] = ev
        end
      end
    end
    f.bytes = _bytes(f)
    job.forecast = f
  end

  local slicer = sb2_budget.new(work, { clock = opts.clock, ms = cfg.slice_ms, units = cfg.slice_units })

  function job.step()
    if job.done then return true end
    local phase, t0 = job.phase, opts.clock and opts.clock() or nil
    local done = slicer.step()
    computed.slices = slicer.slices
    if t0 then
      local spent = (opts.clock() - t0) * 1000
      computed.max_slice_ms = math.max(computed.max_slice_ms, spent)
      if phase == "copy" then computed.copy_ms = computed.copy_ms + spent
      elseif phase == "index" then computed.index_ms = computed.index_ms + spent
      else computed.days_ms[phase] = (computed.days_ms[phase] or 0) + spent end
    end
    job.done = done
    return done
  end

  return job
end

-- Public API (stable): vsetky kroky naraz (testy, meranie)
function sb2_almanac.run(universe, faction_state, ctx, cfg, opts)
  local job = sb2_almanac.newJob(universe, faction_state, ctx, cfg, opts)
  while not job.step() do end
  return job.forecast
end

-- ------------------------------------------------------------------ vysek pre stanicu

-- Internal: odhad velkosti odpovede (JSON)
local function _size(v)
  local t = type(v)
  if t == "string" then return #v + 2 end
  if t ~= "table" then return 8 end
  local n = 2
  for k, x in pairs(v) do
    if type(k) == "string" then n = n + #k + 3 end
    n = n + _size(x) + 1
  end
  return n
end
sb2_almanac.approxSize = _size

local function _dist(a, b)
  if type(a) ~= "table" or type(b) ~= "table" or type(a[1]) ~= "number" or type(b[1]) ~= "number" then return math.huge end
  return math.max(math.abs(a[1] - b[1]), math.abs((a[2] or 0) - (b[2] or 0)))
end

-- Internal: prichodiace (odisle aj nove) a nove odchadzajuce konvoje stanice
local function _convoys(f, sid)
  local out = {}
  local d, last = f.day, f.day + f.horizon
  local risk = {}
  for i = 1, #f.uncertain do risk[f.uncertain[i].convoy_id] = f.uncertain[i] end
  local function riskOf(c)
    local u = risk[c.id]
    if u == nil and c.risk == nil then return nil end
    return { p0 = c.risk and c.risk.p or (u and u.p) or 0, p = u and u.p or 0, src = u and u.src or nil,
      loss = u and u.loss_magnitude or nil }
  end
  for i = 1, #f.convoys do
    local c = f.convoys[i]
    if c.dest_station == sid and c.status ~= "lost" and c.arrive_day > d and c.arrive_day <= last then
      local r = riskOf(c)
      out[#out + 1] = { dir = "in", known = true, partner = c.source_station, faction = c.faction,
        category = c.category, day = c.arrive_day, magnitude = c.magnitude, blocked_by = c.blocked_by,
        items = sb2_util.sortedKeys(c.items or {}), risk = r, conf = (r and r.p > 0) and "possible" or "sure" }
    end
  end
  for i = 1, #f.new_convoys do
    local c = f.new_convoys[i]
    local dir = (c.dest_station == sid and "in") or (c.source_station == sid and "out") or nil
    if dir ~= nil then
      -- bez id a bez poloziek: ktore itemy povezie buduci konvoj je hod
      out[#out + 1] = { dir = dir, known = false, partner = dir == "in" and c.source_station or c.dest_station,
        faction = c.faction, category = c.category, day = dir == "in" and c.arrive_day or c.depart_day,
        depart_day = c.depart_day, arrive_day = c.arrive_day, magnitude = c.magnitude, blocked_by = c.blocked_by,
        risk = riskOf(c), conf = "likely" }
    end
  end
  table.sort(out, function(a, b)
    if a.day ~= b.day then return a.day < b.day end
    if a.dir ~= b.dir then return a.dir < b.dir end
    if a.category ~= b.category then return a.category < b.category end
    return tostring(a.partner) < tostring(b.partner)
  end)
  return out
end

-- Internal: zasoby kategorii: urovne dnes..d+H, rozpis prveho dna, prahy
local function _supply(f, sid, th, factor)
  local out = {}
  local now = f.stations[0][sid]
  local cats = {}
  for c in pairs(f.stations[f.horizon][sid].level) do cats[#cats + 1] = c end
  table.sort(cats)
  for i = 1, #cats do
    local c = cats[i]
    local levels = {}
    for k = 0, f.horizon do
      local row = f.stations[k][sid]
      levels[k + 1] = sb2_util.round((row and row.level[c] or now.level[c] or 1.0) * 100) / 100
    end
    local e = { category = c, levels = levels, why = f.explain[1] and f.explain[1][sid] and f.explain[1][sid][c] or nil,
      conf = "likely" }
    for k = 1, f.horizon do
      if not e.shortage_day and levels[k + 1] < th.shortage_low then e.shortage_day = f.day + k end
      if not e.surplus_day and levels[k + 1] > th.surplus_high then e.surplus_day = f.day + k end
    end
    e.shortage_now = levels[1] < th.shortage_low or nil
    e.surplus_now = levels[1] > th.surplus_high or nil
    if factor then
      local a, b = factor(levels[1]), factor(levels[f.horizon + 1])
      e.price_pct = sb2_util.round((b / a - 1) * 100)
    end
    out[#out + 1] = e
  end
  return out
end

-- Internal: politika okolia stanice (blokady, vojny, prahy frakcii)
local function _politics(f, sid, factions, cfg)
  local out = {}
  local info = f.info[sid]
  local th = factions.thresholds
  local fs0 = f.fs[0]
  local relevant, owner = {}, f.stations[0][sid].owner
  if owner then relevant[owner] = true end
  for other, i in pairs(f.info) do
    if _dist(info.coords, i.coords) <= th.neighbour_distance then
      local o = f.stations[0][other] and f.stations[0][other].owner
      if o then relevant[o] = true end
    end
  end
  local enemies = {}
  for k = 0, f.horizon do
    for fid in pairs(relevant) do
      local x = f.fs[k].factions[fid]
      if x and x.at_war_with then enemies[x.at_war_with] = true end
    end
  end
  for fid in pairs(enemies) do relevant[fid] = true end

  -- blokady: co plati dnes + co pribudne v tieni; koniec = posledny videny expires_day
  local seen = {}
  for k = 0, f.horizon do
    for _, ev in ipairs(f.fs[k].events) do
      if ev.type == "blockade" then
        local s = seen[ev.id]
        if s == nil then
          if ev.expires_day > f.day + k then
            seen[ev.id] = { ev = ev, first = k, ends = ev.expires_day, was = k == 0 and ev.expires_day or nil }
          end
        else
          s.ends, s.ev = ev.expires_day, ev
        end
      end
    end
  end
  for _, id in ipairs(sb2_util.sortedKeys(seen)) do
    local s = seen[id]
    local ev = s.ev
    local here = (ev.target_station == sid or ev.regional_key == info.system_key) and ev.faction ~= owner
    local target = f.info[ev.target_station]
    local near = target and _dist(info.coords, target.coords) <= th.neighbour_distance
    if here or ev.faction == owner or (s.first > 0 and near) then
      local x = fs0.factions[ev.faction]
      local at_war = x ~= nil and x.at_war_with ~= nil
      out[#out + 1] = { kind = "blockade", faction = ev.faction, station = ev.target_station, here = here or nil,
        start_day = ev.started_day, ends = s.ends, is_new = s.first > 0 or nil,
        extended = (s.was and s.ends > s.was) or nil, peace = ev.ended_by == "peace" or nil,
        conf = (s.first > 0 or at_war) and "likely" or "sure" }
    end
  end

  -- vojny: dnesne (R1 = mier najneskor) a nove z tiena
  local pairs_seen = {}
  local function pairKey(a, b) if a < b then return a .. "|" .. b end return b .. "|" .. a end
  for _, fid in ipairs(sb2_util.sortedKeys(relevant)) do
    for k = 0, f.horizon do
      local x = f.fs[k].factions[fid]
      local enemy = x and x.at_war_with
      if enemy and not pairs_seen[pairKey(fid, enemy)] then
        pairs_seen[pairKey(fid, enemy)] = true
        local row = { kind = "war", a = fid, b = enemy, war_days = x.war_days, max_war_days = th.max_war_days }
        if k == 0 then
          row.peace_by = f.day + math.max(1, th.max_war_days - x.war_days)
          row.conf = "sure"
          for j = 1, f.horizon do
            if f.fs[j].factions[fid] and f.fs[j].factions[fid].at_war_with ~= enemy then
              row.peace_day = f.day + j
              break
            end
          end
        else
          row.start_day, row.conf = f.day + k, "likely"
        end
        out[#out + 1] = row
      end
    end
  end

  -- prahy pravidiel: hlad / agresia a blokada, ktoru tien naozaj vyhlasi
  for _, fid in ipairs(sb2_util.sortedKeys(relevant)) do
    local x = f.fs[1].factions[fid]
    if x then
      local aggression = {}
      for k = 0, f.horizon do aggression[k + 1] = f.fs[k].factions[fid] and f.fs[k].factions[fid].aggression or 0 end
      local action
      for k = 1, f.horizon do
        local a = f.actions[k][fid]
        if a and a.type == "BLOCKADE" then action = { day = f.day + k, target = a.target }; break end
      end
      local hungry = (x.hunger or 0) > th.hunger_threshold
      local near = aggression[f.horizon + 1] >= th.blockade_threshold - cfg.near_threshold.aggression_steps
      if action or (hungry and x.at_war_with == nil) or (near and aggression[f.horizon + 1] > 0) then
        out[#out + 1] = { kind = "threshold", faction = fid, hunger = sb2_util.round((x.hunger or 0) * 100) / 100,
          aggression = aggression, needed = th.blockade_threshold, target = action and action.target or nil,
          day = action and action.day or nil, conf = action and "likely" or "possible" }
      end
    end
  end
  return out
end

-- Internal: pravdepodobne nove zmluvy (P4): iba citanie stavu zmluv
local function _contracts(f, sid, supply, politics, contracts)
  local out = {}
  if contracts == nil or contracts.cfg.enabled ~= true or f.info[sid].snapshot_day == nil then return out end
  local state, ccfg = contracts.state, contracts.cfg
  local open, per_station, total, cooldown = {}, 0, 0, state and state.cooldowns or {}
  for _, c in pairs(state and state.contracts or {}) do
    if c.status == "open" then
      total = total + 1
      if c.station_id == sid then per_station, open[c.category] = per_station + 1, true end
    end
  end
  if total >= ccfg.limits.max_open_total or per_station >= ccfg.limits.max_open_per_station then return out end
  local blockade_from = nil
  for i = 1, #politics do
    local p = politics[i]
    if p.kind == "blockade" and p.here and p.ends > f.day + 1 then blockade_from = p.start_day end
  end
  local done = {}
  local function add(category, day, reason)
    local until_day = cooldown[sid .. "|" .. category]
    if done[category] or open[category] or (until_day and until_day > day) then return end
    done[category] = true
    out[#out + 1] = { category = category, day = day, reason = reason, conf = "possible" }
  end
  local levels = {}
  for i = 1, #supply do levels[supply[i].category] = supply[i].levels end
  for _, tid in ipairs(sb2_util.sortedKeys(ccfg.templates)) do
    local t = ccfg.templates[tid]
    if t.enabled then
      for _, category in ipairs(t.categories) do
        for k = 1, f.horizon do
          if t.trigger.type == "shortage" and levels[category] and levels[category][k + 1] <= t.trigger.max_level then
            add(category, f.day + k, "shortage"); break
          elseif t.trigger.type == "blockade" and blockade_from
              and f.day + k - blockade_from >= t.trigger.min_event_days then
            add(category, f.day + k, "blockade"); break
          end
        end
      end
    end
  end
  return out
end

-- Internal: hlavicky galaxie (P10): nove vojny a mier v tieni
local function _headlines(f, limit)
  local out = {}
  for k = 1, f.horizon do
    for _, fid in ipairs(sb2_util.sortedKeys(f.actions[k])) do
      local a = f.actions[k][fid]
      if #out < limit and a.type == "BLOCKADE" and a.war then
        out[#out + 1] = { day = f.day + k, kind = "war", faction = fid, station = a.target }
      elseif #out < limit and a.type == "PEACE" then
        out[#out + 1] = { day = f.day + k, kind = "peace", faction = fid, enemy = a.target }
      end
    end
  end
  return out
end

-- Internal: skopiruje iba polia cenoveho eventu (nic o hodoch)
local function _events(list, keep)
  local out = {}
  for i = 1, #(list or {}) do
    if keep == nil or keep(list[i]) then out[#out + 1] = _copy(list[i]) end
  end
  return out
end

-- Public API (stable)
-- Vysek predpovede pre stanicu. env = { factions, thresholds = { shortage_low, surplus_high },
-- price_factor = fn(level) | nil, universe = zivy universe (IBA citanie inboxov) | nil,
-- contracts = { cfg, state } | nil, log? }. Vrati reply { ok, ... } alebo { ok = false, reason }.
function sb2_almanac.slice(f, sid, cfg, env)
  if f.info[sid] == nil then return { ok = false, reason = "unknown_station" } end
  local convoys = _convoys(f, sid)
  while #convoys > cfg.limits.max_convoy_rows do table.remove(convoys) end
  local supply = _supply(f, sid, env.thresholds, env.price_factor)
  local politics = _politics(f, sid, env.factions, cfg)
  local reply = { ok = true, v = f.v, day = f.day, horizon = f.horizon, rev = f.rev, station_id = sid,
    threshold_pct = cfg.price_threshold_pct, jitter_band = cfg.jitter_band, thresholds = env.thresholds,
    convoys = convoys, supply = supply, politics = politics,
    contracts = _contracts(f, sid, supply, politics, env.contracts),
    headlines = _headlines(f, cfg.limits.max_headlines), chain = {}, days = {}, names = {} }
  local key = f.info[sid].system_key
  for k = 0, f.horizon do
    local row = f.stations[k][sid]
    reply.days[k + 1] = { supply = _copy(row.supply),
      chain = { exports = nil, cut = _copy(row.cut), cause = _copy(row.cause) },
      mods = sb2_faction_state.toModifiers(f.fs[k], key, f.day + k, env.factions),
      trade = k > 0 and _events(f.inbox[sid], function(ev) return ev.day == f.day + k end) or {} }
    for category, ratio in pairs(row.cut or {}) do
      if k > 0 and reply.chain[category] == nil then
        local cause = row.cause and row.cause[category]
        reply.chain[category] = { day = f.day + k, ratio = sb2_util.round(ratio * 100) / 100, input = cause and cause["in"] }
      end
    end
  end
  -- eventy uz pre stanicu pripravene, ale este nedorucene: iste
  local u = env.universe
  if u ~= nil then
    local pend = u.pending_deliveries and u.pending_deliveries[sid]
    local frozen = {}
    for _, list in ipairs({ pend and pend.trade or {}, pend and pend.hook or {} }) do
      for i = 1, #list do frozen[#frozen + 1] = list[i] end
    end
    reply.queued = { delivery_id = pend and pend.id or nil, eids = frozen,
      trade = _events(u.station_inbox and u.station_inbox[sid]),
      hook = _events(u.station_event_inbox and u.station_event_inbox[sid]) }
    for i = 1, #u.known_stations do
      if u.known_stations[i].station_id == sid then reply.exports = _copy(u.known_stations[i].exports) end
    end
  end
  for k = 1, #reply.days do reply.days[k].chain.exports = reply.exports end
  local function name(id)
    local i = id and f.info[id]
    if i and i.name then reply.names[id] = i.name end
  end
  name(sid)
  for i = 1, #convoys do name(convoys[i].partner) end
  for i = 1, #politics do name(politics[i].station); name(politics[i].target) end
  for i = 1, #reply.headlines do name(reply.headlines[i].station) end
  -- strop velkosti: najprv hlavicky, potom politika mimo stanice
  if _size(reply) > cfg.limits.reply_max_bytes then
    reply.headlines = {}
    for i = #reply.politics, 1, -1 do
      if _size(reply) <= cfg.limits.reply_max_bytes then break end
      if not reply.politics[i].here then table.remove(reply.politics, i) end
    end
    reply.trimmed = true
    if env.log then env.log("[SB2_ALMANAC] reply for " .. sid .. " trimmed to the size limit", "error") end
  end
  return reply
end

_G["sb2_almanac"] = sb2_almanac
return sb2_almanac
