-- mod/scripts/sb2_orbital_rules.lua
-- Pravidla orbitalnych udalosti bez scen (docs/orbital-events.md 4, 6, faza O0): kandidati, porucha konvoja,
-- stropy a cooldowny, expiracia, rozpad vraku, ubytok prezivsich, data karty. Cisty modul bez engine API,
-- deterministicky (sb2_prng). Meni iba odovzdany `sb2_orbital_state`; nic nezapisuje na disk.
-- Used by: sb2_orbital_host, testy
-- Performance: 1x za ekonomicky den, O(znamé stanice + konvoje + otvorene udalosti); ziadny hot path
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
local sb2_prng = sb2_load("sb2_prng")
local sb2_station = sb2_load("sb2_station")
local sb2_faction_state = sb2_load("sb2_faction_state")
local sb2_orbital_config = sb2_load("sb2_orbital_config")
local sb2_orbital_state = sb2_load("sb2_orbital_state")

local sb2_orbital_rules = {}

local EPS = 1e-9
local GROUP, BUDGET = sb2_orbital_config.GROUP, sb2_orbital_config.BUDGET

-- Internal: hod [0,1); sucin nie je potrebny, seed uz obsahuje nazov kandidata
local function _prng(...)
  local prng = sb2_prng.new(sb2_prng.hash(...))
  prng:next(); prng:next(); prng:next()
  return prng
end

local function _systemKey(rec)
  if rec == nil then return nil end
  if rec.system_key then return rec.system_key end
  if type(rec.world_coords) == "table" and #rec.world_coords >= 3 then return sb2_station.systemKey(rec.world_coords) end
  return nil
end
sb2_orbital_rules.systemKeyOf = _systemKey

local function _station(universe, sid)
  for i = 1, #(universe.known_stations or {}) do
    if universe.known_stations[i].station_id == sid then return universe.known_stations[i] end
  end
  return nil
end

local function _near(a, b, limit)
  local x, y = a.world_coords, b.world_coords
  if type(x) ~= "table" or type(y) ~= "table" then return false end
  return math.max(math.abs(x[1] - y[1]), math.abs(x[2] - y[2])) <= limit
end

local function _sphere(ctx, sid)
  if ctx.faction_state == nil then return nil end
  return sb2_faction_state.sphereOwner(ctx.faction_state, sid, ctx.factions)
end

local function _atWar(ctx, fid)
  local f = fid and ctx.faction_state and ctx.faction_state.factions[fid] or nil
  return f ~= nil and f.at_war_with ~= nil
end

-- Public API (stable): 32 hex znakov, znamych od vzniku (7.1: uuid instancie a objektu v navigacii)
function sb2_orbital_rules.uuid(world_seed, id)
  local out = {}
  for i = 1, 4 do out[i] = string.format("%08x", sb2_prng.hash(world_seed, "orbital", id, i)) end
  return table.concat(out)
end

-- Public API (stable): pocet prezivsich v case `clock` (6.2)
function sb2_orbital_rules.survivorsAt(ev, cfg, clock)
  local n0 = ev.content.survivors0
  if n0 == nil or n0 == 0 then return 0 end
  local f = sb2_util.clamp((clock - ev.created_clock) / math.max(ev.due_clock - ev.created_clock, 1), 0, 1)
  local left = math.ceil(n0 * (1 - cfg.decay.survivor_decay * f) - EPS)
  return math.max(math.min(n0, cfg.decay.min_survivors), left)
end

-- Public API (stable): casovac nebezpecenstva pri prvom check-ine v case `clock` (6.2)
function sb2_orbital_rules.hazardTimer(ev, cfg, base, clock)
  local f = sb2_util.clamp((clock - ev.created_clock) / math.max(ev.due_clock - ev.created_clock, 1), 0, 1)
  return base * (1 - cfg.decay.timer_decay * f)
end

-- Public API (stable): zvysok uzlov po jednom dennom rozpade
function sb2_orbital_rules.decayNodes(left, per_day)
  return math.max(0, math.floor(left * (1 - per_day) + 0.5))
end

-- Public API (stable)
-- Poradie, v akom uzly miznu (permutacia 1..nodes_total zo seedu udalosti); prvych (total - left) je prec.
function sb2_orbital_rules.nodeOrder(ev, world_seed)
  local order = {}
  for i = 1, ev.content.nodes_total do order[i] = i end
  local prng = _prng(world_seed, "oe_nodes", ev.id)
  for i = #order, 2, -1 do
    local j = prng:nextInt(1, i)
    order[i], order[j] = order[j], order[i]
  end
  return order
end

-- Public API (stable)
-- Porucha konvoja (4.3). inp = { fuel = availability|nil, war = bool, gang_strength = n|nil, ion_storm = bool }.
-- Vrati p (orezane na p_max) a zdroje { {name, p} }.
function sb2_orbital_rules.disabledChance(cfg, inp)
  local ds, sources, sum = cfg.disabled_sources, {}, 0
  local function add(name, p)
    if p > 0 then sources[#sources + 1] = { name, p }; sum = sum + p end
  end
  if type(inp.fuel) == "number" and inp.fuel < ds.fuel_shortage.below then
    add("fuel_shortage", ds.fuel_shortage.p * (1 - inp.fuel / ds.fuel_shortage.below))
  end
  if inp.war then add("war", ds.war.p) end
  if type(inp.gang_strength) == "number" then add("gang", ds.gang.p_per_strength * inp.gang_strength) end
  if inp.ion_storm then add("anomaly", ds.anomaly.p) end
  return math.min(cfg.kinds.rescue_convoy.p_max, sum), sources
end

-- Public API (stable): nebezpecenstvo systemu 0..1 pre anomalie (4.3); gang uzemie zatial neexistuje (feature 27)
function sb2_orbital_rules.systemDanger(ctx, recs)
  local war, best = 0, 0
  for i = 1, #recs do
    local sid = recs[i].station_id
    if _atWar(ctx, _sphere(ctx, sid)) then war = 1 end
    local row = ctx.faction_state and ctx.faction_state.influence[sid] or nil
    for _, v in pairs(row or {}) do if type(v) == "number" and v > best then best = v end end
  end
  return sb2_util.clamp((war + (1 - sb2_util.clamp(best, 0, 1))) / 3, 0, 1)
end

-- Internal: zoznam otvorenych udalosti
local function _open(state)
  return sb2_orbital_state.ids(state, function(e) return sb2_orbital_state.OPEN[e.state] == true end)
end

-- Public API (stable): otvorena udalost s pricinou `ref` (konvoj, vojna, stanica)
function sb2_orbital_rules.openByRef(state, ref)
  for _, e in pairs(state.events) do
    if sb2_orbital_state.OPEN[e.state] and e.cause.ref == ref then return e end
  end
  return nil
end

-- Internal
local function _daily(state, d)
  if state.daily.day ~= d then state.daily = { day = d, new = 0, new_rescue = 0 } end
  return state.daily
end

-- Public API (stable)
-- Smie vzniknut udalost druhu `kind` v systeme? manual = admin spawn (bez denneho stropu a cooldownu).
-- Vrati true alebo false, dovod (disabled|max_new|max_new_rescue|max_open|per_system|cooldown).
function sb2_orbital_rules.canCreate(state, cfg, kind, system_key, d, manual)
  local k, l = cfg.kinds[kind], cfg.limits
  if k == nil or not k.enabled then return false, "disabled" end
  local group = GROUP[kind]
  if not manual then
    local daily = _daily(state, d)
    if daily.new >= l.max_new_per_day then return false, "max_new" end
    if group == "rescue" and daily.new_rescue >= l.max_new_rescue_per_day then return false, "max_new_rescue" end
    local cd = state.cooldowns[system_key]
    if cd ~= nil and d < cd then return false, "cooldown" end
  end
  local same_group, same_system = 0, 0
  local ids = _open(state)
  for i = 1, #ids do
    local e = state.events[ids[i]]
    if GROUP[e.kind] == group then same_group = same_group + 1 end
    if e.system_key == system_key then same_system = same_system + 1 end
  end
  if same_group >= l.max_open[group] then return false, "max_open" end
  if same_system >= l.per_system_open then return false, "per_system" end
  return true
end

-- Internal: najvyssi tier tabulky <= tier
local function _byTier(tbl, tier)
  local best, out = 0, nil
  for k, v in pairs(tbl) do
    local t = tonumber(k)
    if t ~= nil and t <= tier and t > best then best, out = t, v end
  end
  return out
end

-- Internal: naklad a uzly vraku
local function _wreckContent(cfg, cand, prng)
  local content = { survivors0 = 0, injured = 0, blackbox = cand.blackbox == true, cargo = nil }
  local stacks = 0
  if cand.items ~= nil then
    local k = cfg.kinds[cand.kind]
    local items = {}
    local names = sb2_util.sortedKeys(cand.items)
    for i = 1, math.min(#names, cfg.limits.notable_cargo_items) do
      local n = math.floor(cand.items[names[i]] * (k.cargo_survival or 1))
      if n > 0 then items[names[i]] = n; stacks = stacks + 1 end
    end
    if stacks > 0 then content.cargo = { items = items } end
  end
  local lo, hi = cfg.salvage.nodes[1], cfg.salvage.nodes[2]
  content.nodes_total = sb2_util.clamp(stacks + prng:nextInt(2, 3), lo, hi)
  content.nodes_left = content.nodes_total
  return content
end

-- Internal: zaznam z kandidata
local function _create(state, ctx, d, cand)
  local cfg, k = ctx.cfg, ctx.cfg.kinds[cand.kind]
  state.seq = state.seq + 1
  local id = "oe_" .. state.seq
  local prng = _prng(ctx.world_seed, "oe_content", id)
  local due_day = cand.due_day or (d + k.window_days)
  local created_clock, due_clock = d * ctx.day_seconds, due_day * ctx.day_seconds
  local budget = cfg.scene.budget_seconds[BUDGET[GROUP[cand.kind]]]
  local content
  if GROUP[cand.kind] == "wreck" then
    content = _wreckContent(cfg, cand, prng)
  elseif GROUP[cand.kind] == "rescue" then
    local n = prng:nextInt(k.survivors[1], k.survivors[2])
    content = { survivors0 = n, injured = math.floor(n * cfg.survivors.injured_share + 0.5), nodes_total = 0, nodes_left = 0,
      blackbox = false }
  else
    content = { survivors0 = 0, injured = 0, nodes_total = 0, nodes_left = 0, blackbox = false }
  end
  local scenario = k.scenario
  if cand.subtype ~= nil then scenario = k.subtypes[cand.subtype].scenario end
  local ev = { id = id, kind = cand.kind, subtype = cand.subtype, scenario = scenario, system_key = cand.system_key,
    station_id = cand.station_id, owner = cand.owner, cause = cand.cause, uuid = sb2_orbital_rules.uuid(ctx.world_seed, id),
    tier = cand.tier or 1, created_day = d, created_clock = created_clock, due_day = due_day, due_clock = due_clock,
    join_close_clock = due_clock - (budget + cfg.scene.rejoin_grace_seconds + cfg.scene.safety_seconds),
    content = content, decay_day = d, state = "open" }
  if cand.subtype ~= nil then ev.risk_pct = math.floor(100 * (k.subtypes[cand.subtype].risk_p or 0) + 0.5) end
  state.events[id] = ev
  return ev
end

-- Public API (stable)
-- Uzavrie udalost (resolved|expired|cancelled) a nastavi cooldown systemu. false ak uz nie je otvorena.
function sb2_orbital_rules.close(state, cfg, id, new_state, d)
  local e = state.events[id]
  if e == nil or not sb2_orbital_state.OPEN[e.state] then return false end
  sb2_util.require(sb2_orbital_state.CLOSED[new_state] == true, "orbital close: bad state " .. tostring(new_state))
  e.state, e.closed_day = new_state, d
  state.cooldowns[e.system_key] = d + cfg.limits.system_cooldown_days
  return true
end

-- Internal: drafty dennika
local function _draftCreated(ev)
  local t, p
  if GROUP[ev.kind] == "wreck" then
    t, p = "orbital.wreck", { system = ev.system_key, owner = ev.owner or "-", kind = ev.kind, nodes = ev.content.nodes_total }
  elseif GROUP[ev.kind] == "rescue" then
    t, p = "orbital.sos", { system = ev.system_key, owner = ev.owner or "-", survivors = ev.content.survivors0,
      cause = ev.cause.t }
  else
    t, p = "orbital.anomaly", { system = ev.system_key, subtype = ev.subtype, risk_pct = ev.risk_pct or 0 }
  end
  return { t = t, d = ev.created_day, p = p, cause_key = ev.cause.key, note_key = "oe:" .. ev.id }
end
sb2_orbital_rules.draftCreated = _draftCreated

local function _draftExpired(ev, d)
  return { t = "orbital.expired", d = d, p = { system = ev.system_key, kind = ev.kind }, cause_key = "oe:" .. ev.id }
end
sb2_orbital_rules.draftExpired = _draftExpired

-- Internal: postupne dni nedostatku paliva / mediciny pri stanici
local function _trackShortage(state, ctx)
  local limit = ctx.cfg.kinds.rescue_outpost.max_availability
  local out = {}
  for i = 1, #ctx.universe.known_stations do
    local rec = ctx.universe.known_stations[i]
    local a = rec.availability or {}
    local low = (a.fuel ~= nil and a.fuel <= limit and "fuel") or (a.medicine ~= nil and a.medicine <= limit and "medicine")
    if low then
      local streak = (state.shortage[rec.station_id] or 0) + 1
      state.shortage[rec.station_id] = math.min(streak, 99)
      out[rec.station_id] = low
    else
      state.shortage[rec.station_id] = nil
    end
  end
  return out
end

-- Internal: kandidati vrakov z dnes stratenych konvojov
local function _wreckConvoy(ctx, out)
  local k = ctx.cfg.kinds.wreck_convoy
  if not k.enabled then return end
  for i = 1, #(ctx.lost or {}) do
    local c = ctx.lost[i]
    if _prng(ctx.world_seed, "oe_wreck", c.id):next() < k.p_spawn then
      local by = c.lost and c.lost.by or nil
      -- miesto straty ako mainSource.at: zdroj, ktory stratu sposobil
      local at = "dest"
      for n = 1, #(c.risk and c.risk.src or {}) do
        local s = c.risk.src[n]
        if by ~= nil and s.k == by.k and s.f == by.f and s.id == by.id and s.at ~= nil then at = s.at end
      end
      local sid = at == "source" and c.source_station or c.dest_station
      local key = _systemKey(_station(ctx.universe, sid))
      if key ~= nil then
        local named = by ~= nil and by.k ~= "base"
        out[#out + 1] = { kind = "wreck_convoy", system_key = key, station_id = sid, owner = c.faction, items = c.items,
          blackbox = k.blackbox and named, sort = c.id,
          cause = { t = "convoy_lost", ref = c.id, key = "conv:" .. c.id, by = by and by.k or nil, f = by and by.f or nil } }
      end
    end
  end
end

-- Internal: kandidati bojisk (jeden na vojnu)
local function _wreckBattle(state, ctx, d, out)
  local k, fs = ctx.cfg.kinds.wreck_battle, ctx.faction_state
  if not k.enabled or fs == nil then return end
  local limit = ctx.factions.thresholds.neighbour_distance
  local ids = sb2_util.sortedKeys(fs.factions)
  for i = 1, #ids do
    local a = ids[i]
    local f = fs.factions[a]
    local b = f.at_war_with
    if b ~= nil and a < b and (f.war_days or 0) >= k.min_war_days then
      local war_key = a .. "|" .. b
      if sb2_orbital_rules.openByRef(state, war_key) == nil
          and _prng(ctx.world_seed, "oe_battle", war_key, d):next() < k.p_per_day then
        local border = {}
        for s = 1, #ctx.universe.known_stations do
          local rec = ctx.universe.known_stations[s]
          ctx.tick()
          local owner = _sphere(ctx, rec.station_id)
          if owner == a or owner == b then
            for n = 1, #ctx.universe.known_stations do
              local other = ctx.universe.known_stations[n]
              local o = _near(rec, other, limit) and _sphere(ctx, other.station_id) or nil
              if o ~= nil and o ~= owner then border[#border + 1] = { rec = rec, owner = owner } break end
            end
          end
        end
        table.sort(border, function(x, y) return x.rec.station_id < y.rec.station_id end)
        if #border > 0 then
          local pick = border[_prng(ctx.world_seed, "oe_battle_at", war_key, d):nextInt(1, #border)]
          local key = _systemKey(pick.rec)
          if key ~= nil then
            out[#out + 1] = { kind = "wreck_battle", system_key = key, station_id = pick.rec.station_id, owner = pick.owner,
              blackbox = k.blackbox, sort = war_key,
              cause = { t = "war", ref = war_key, key = "war:" .. war_key } }
          end
        end
      end
    end
  end
end

-- Internal: otvorena ionova burka v systeme?
local function _ionStorm(state, key)
  for _, e in pairs(state.events) do
    if sb2_orbital_state.OPEN[e.state] and e.subtype == "ion_storm" and e.system_key == key then return true end
  end
  return false
end

-- Internal: porucha lode: konvoje s prichodom zajtra (hod fazy A pride az v den prichodu; O2 pri strate SOS zrusi)
local function _rescueConvoy(state, ctx, d, out)
  if not ctx.cfg.kinds.rescue_convoy.enabled then return end
  for i = 1, #(ctx.universe.trade_flows or {}) do
    local c = ctx.universe.trade_flows[i]
    if c.arrive_day == d + 1 and c.status ~= "lost" and not c.resolved and not c.escorted then
      ctx.tick()
      local src, dst = _station(ctx.universe, c.source_station), _station(ctx.universe, c.dest_station)
      local key = _systemKey(src) or _systemKey(dst)
      if key ~= nil then
        local p, sources = sb2_orbital_rules.disabledChance(ctx.cfg, {
          fuel = src and src.availability and src.availability.fuel or nil,
          war = _atWar(ctx, _sphere(ctx, c.source_station)) or _atWar(ctx, _sphere(ctx, c.dest_station)),
          ion_storm = _ionStorm(state, key) or _ionStorm(state, _systemKey(dst)) })
        if p > 0 and _prng(ctx.world_seed, "oe_disabled", c.id):next() < p then
          table.sort(sources, function(x, y) if x[2] ~= y[2] then return x[2] > y[2] end return x[1] < y[1] end)
          out[#out + 1] = { kind = "rescue_convoy", system_key = key, station_id = src and src.station_id or c.dest_station,
            owner = c.faction, due_day = c.arrive_day, sort = c.id,
            cause = { t = sources[1][1], ref = c.id, sources = sources } }
        end
      end
    end
  end
end

-- Internal: posadky stanic: dlhy nedostatok alebo blokada
local function _rescueOutpost(ctx, state, low, d, out)
  local k = ctx.cfg.kinds.rescue_outpost
  if not k.enabled then return end
  local blockades = {}
  if ctx.faction_state ~= nil then
    local list = sb2_faction_state.activeEvents(ctx.faction_state, d, "blockade")
    for i = 1, #list do
      -- blokada nesie started_day (sb2_faction_rules); `day` iba ako zaloha pre stare zaznamy
      local since = list[i].started_day or list[i].day or d
      if d - since >= k.min_days then blockades[list[i].regional_key] = list[i].faction end
    end
  end
  for i = 1, #ctx.universe.known_stations do
    local rec = ctx.universe.known_stations[i]
    ctx.tick()
    local key = _systemKey(rec)
    local sid = rec.station_id
    local category = low[sid] ~= nil and (state.shortage[sid] or 0) >= k.min_days and low[sid] or nil
    local blocker = key and blockades[key] or nil
    if key ~= nil and (category ~= nil or blocker ~= nil)
        and _prng(ctx.world_seed, "oe_outpost", sid, d):next() < k.p_per_day then
      out[#out + 1] = { kind = "rescue_outpost", system_key = key, station_id = sid, owner = _sphere(ctx, sid), sort = sid,
        cause = category and { t = "shortage", ref = sid, key = "st:" .. sid .. ":" .. category, category = category }
          or { t = "blockade", ref = sid, key = "st:" .. sid .. ":blk", f = blocker } }
    end
  end
end

-- Internal: vazeny vyber podtypu anomalie
local function _subtype(k, tier, prng)
  local names, total = {}, 0
  for _, name in ipairs(sb2_util.sortedKeys(k.subtypes)) do
    if tier >= (k.subtypes[name].min_tier or 1) then
      names[#names + 1] = name
      total = total + k.subtypes[name].weight
    end
  end
  if #names == 0 then return nil end
  local r = prng:next() * total
  for i = 1, #names do
    r = r - k.subtypes[names[i]].weight
    if r < 0 then return names[i] end
  end
  return names[#names]
end

-- Internal: anomalie v znamych systemoch
local function _anomaly(ctx, d, out)
  local k = ctx.cfg.kinds.anomaly
  if not k.enabled then return end
  local systems = {}
  for i = 1, #ctx.universe.known_stations do
    local rec = ctx.universe.known_stations[i]
    local key = _systemKey(rec)
    if key ~= nil then
      systems[key] = systems[key] or {}
      table.insert(systems[key], rec)
    end
  end
  for _, key in ipairs(sb2_util.sortedKeys(systems)) do
    ctx.tick()
    local prng = _prng(ctx.world_seed, "oe_anomaly", key, d)
    if prng:next() < k.p_base * (1 + sb2_orbital_rules.systemDanger(ctx, systems[key])) then
      local tier = ctx.tier_for and ctx.tier_for(key) or 1
      local sub = _subtype(k, tier, prng)
      if sub ~= nil then
        out[#out + 1] = { kind = "anomaly", subtype = sub, system_key = key, tier = tier, sort = key,
          cause = { t = "anomaly", ref = key } }
      end
    end
  end
end

-- Public API (stable)
-- Denny krok dna `d` (4.1). ctx = { cfg, day_seconds, world_seed, universe, faction_state, factions, lost = dnesne
-- stratene konvoje, catchup = bool, auto = bool, tick? = fn (rozpocet rezu), tier_for? = fn(system_key) }.
-- Idempotentne (d <= state.last_day = nic). Vrati { created, expired, skipped = { {kind, system_key, reason} }, drafts }.
function sb2_orbital_rules.dayStep(state, ctx, d)
  local out = { created = {}, expired = {}, skipped = {}, drafts = {} }
  if state.last_day ~= nil and d <= state.last_day then return out end
  local cfg = ctx.cfg
  ctx.tick = ctx.tick or function() end
  -- 1) expiracie a rozpad
  local ids = _open(state)
  for i = 1, #ids do
    local e = state.events[ids[i]]
    if e.content.nodes_left > 0 then
      local per_day = cfg.kinds[e.kind].decay_per_day
      for _ = (e.decay_day or e.created_day) + 1, math.min(d, e.due_day) do
        e.content.nodes_left = sb2_orbital_rules.decayNodes(e.content.nodes_left, per_day)
      end
      e.decay_day = d
    end
    if d >= e.due_day then
      sb2_orbital_rules.close(state, cfg, e.id, "expired", d)
      out.expired[#out.expired + 1] = e
      out.drafts[#out.drafts + 1] = _draftExpired(e, d)
    end
  end
  -- 1b) vyprsane cooldowny systemov (inak by tabulka rastla s kazdym systemom, kde kedy nieco bolo)
  for key, until_day in pairs(state.cooldowns) do
    if type(until_day) ~= "number" or until_day <= d then state.cooldowns[key] = nil end
  end
  -- 2) nedostatky (aj ked sa nic negeneruje, aby serie dni ostali presne)
  local low = _trackShortage(state, ctx)
  -- 3) kandidati
  if ctx.auto then
    local cands = {}
    _wreckConvoy(ctx, cands)
    _wreckBattle(state, ctx, d, cands)
    -- catch-up (4.5): SOS a anomalie nevznikaju, nikto nemohol pomoct
    if not ctx.catchup then
      _rescueConvoy(state, ctx, d, cands)
      _rescueOutpost(ctx, state, low, d, cands)
      _anomaly(ctx, d, cands)
    end
    table.sort(cands, function(a, b)
      local pa, pb = cfg.kinds[a.kind].priority, cfg.kinds[b.kind].priority
      if pa ~= pb then return pa > pb end
      if a.kind ~= b.kind then return a.kind < b.kind end
      return a.sort < b.sort
    end)
    for i = 1, #cands do
      local c = cands[i]
      ctx.tick()
      local ok, why = sb2_orbital_rules.canCreate(state, cfg, c.kind, c.system_key, d, false)
      if ok then
        local ev = _create(state, ctx, d, c)
        local daily = _daily(state, d)
        daily.new = daily.new + 1
        if GROUP[c.kind] == "rescue" then daily.new_rescue = daily.new_rescue + 1 end
        out.created[#out.created + 1] = ev
        out.drafts[#out.drafts + 1] = _draftCreated(ev)
      else
        out.skipped[#out.skipped + 1] = { kind = c.kind, system_key = c.system_key, reason = why }
      end
    end
  end
  state.last_day = d
  return out
end

-- Public API (stable)
-- Admin vznik (bez pravdepodobnosti, denneho stropu a cooldownu; stropy otvorenych platia).
-- spec = { kind, subtype?, system_key, station_id?, owner? }. Vrati ev alebo nil, dovod.
function sb2_orbital_rules.spawnManual(state, ctx, d, spec)
  local k = ctx.cfg.kinds[spec.kind]
  if k == nil then return nil, "unknown_kind" end
  local cand = { kind = spec.kind, system_key = spec.system_key, station_id = spec.station_id, owner = spec.owner,
    cause = { t = "admin" } }
  if spec.kind == "anomaly" then
    local sub = spec.subtype or "ion_storm"
    if k.subtypes[sub] == nil then return nil, "unknown_subtype" end
    cand.subtype = sub
  elseif GROUP[spec.kind] == "wreck" then
    cand.blackbox = k.blackbox == true
    if spec.kind == "wreck_convoy" then cand.items = ctx.cfg.salvage.sample_cargo end
  end
  local ok, why = sb2_orbital_rules.canCreate(state, ctx.cfg, spec.kind, spec.system_key, d, true)
  if not ok then return nil, why end
  return _create(state, ctx, d, cand)
end

-- Public API (stable)
-- Data karty (5.1) v case `clock`: rovnake vzorce pre "teraz" a "o 10 min". Nic nemeni.
function sb2_orbital_rules.card(ev, cfg, clock)
  local card = { id = ev.id, kind = ev.kind, subtype = ev.subtype, scenario = ev.scenario, system_key = ev.system_key,
    station_id = ev.station_id, owner = ev.owner, cause = ev.cause.t, sources = ev.cause.sources, uuid = ev.uuid,
    state = ev.state, tier = ev.tier, due_day = ev.due_day,
    due_in = math.max(0, ev.due_clock - clock), join_in = math.max(0, ev.join_close_clock - clock) }
  if GROUP[ev.kind] == "rescue" then
    card.survivors = sb2_orbital_rules.survivorsAt(ev, cfg, clock)
    card.survivors_later = sb2_orbital_rules.survivorsAt(ev, cfg, clock + 600)
    card.survivors_total, card.injured = ev.content.survivors0, ev.content.injured
  elseif GROUP[ev.kind] == "wreck" then
    card.nodes_left, card.nodes_total = ev.content.nodes_left, ev.content.nodes_total
    card.nodes_next = sb2_orbital_rules.decayNodes(ev.content.nodes_left, cfg.kinds[ev.kind].decay_per_day)
    card.blackbox = ev.content.blackbox
    card.cargo = ev.content.cargo and sb2_util.deepCopy(ev.content.cargo.items) or nil
  end
  return card
end

_G["sb2_orbital_rules"] = sb2_orbital_rules
return sb2_orbital_rules
