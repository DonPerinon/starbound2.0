-- mod/scripts/sb2_job_board.lua
-- Zakazky zo stavu (zdroj `job`, docs/quests-bosses-arenas.md 3.3-3.6): signaly zo stavu hosta, denny krok
-- (expiracia, zanik signalu, vyber novych), prijatie a report splnenia. Cisty modul: meni iba `sb2_job_state`
-- a aditivne pole `known_stations[].last_seen_day` (kedy hraci naposledy videli ceny stanice).
-- Q0 ma jeden signal: `stale_prices` (druh market_survey). Bez nahody: rovnaky stav = rovnake zakazky.
-- env = { cfg, factions, money_mult = fn(tier) -> number }
-- Used by: sb2_job_host, testy
-- Performance: raz za ekonomicky den, O(stanice^2) v najhorsom pripade pre dosah (<= 96 stanic, < 1 ms);
-- bez sb2_budget.tick (host vola krok pod pcall)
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
local sb2_faction_state = sb2_load("sb2_faction_state")
local sb2_job_state = sb2_load("sb2_job_state")

local sb2_job_board = {}

local function _station(universe, id)
  for i = 1, #universe.known_stations do
    if universe.known_stations[i].station_id == id then return universe.known_stations[i] end
  end
  return nil
end
sb2_job_board.station = _station

-- Public API (stable): Cebysevova vzdialenost stanic v rovine X,Y; nil = neznama
function sb2_job_board.distance(a, b)
  local x, y = a and a.world_coords, b and b.world_coords
  if type(x) ~= "table" or type(y) ~= "table" or type(x[1]) ~= "number" or type(y[1]) ~= "number"
    or type(x[2]) ~= "number" or type(y[2]) ~= "number" then return nil end
  return math.max(math.abs(x[1] - y[1]), math.abs(x[2] - y[2]))
end

-- Public API (stable): hraci vidia ceny stanice (terminal / nastenka na stanici); tier = threat level jej
-- sveta (pre nasobok odmeny). true = zaznam stanice sa zmenil
function sb2_job_board.noteVisit(universe, station_id, day, tier)
  local rec = _station(universe, station_id)
  if rec == nil then return false end
  local changed = rec.last_seen_day ~= day
  rec.last_seen_day = day
  if type(tier) == "number" and tier >= 1 and tier <= 10 and rec.tier ~= math.floor(tier) then
    rec.tier, changed = math.floor(tier), true
  end
  return changed
end

-- Internal: stanica v dosahu max_jumps od niektorej nedavno videnej; bez takej je v dosahu kazda
local function _reachable(universe, rec, day, trigger)
  local any = false
  for i = 1, #universe.known_stations do
    local o = universe.known_stations[i]
    local seen = o.last_seen_day or o.snapshot_day
    if o ~= rec and seen ~= nil and day - seen < trigger.min_age_days then
      any = true
      local d = sb2_job_board.distance(rec, o)
      if d == nil or d <= trigger.max_jumps * trigger.jump_distance then return true end
    end
  end
  return not any
end

-- Internal: den posledneho kontaktu so stanicou: terminal / nastenka, inak posledne dorucenie (aj obchodnik)
local function _seenDay(rec) return rec.last_seen_day or rec.snapshot_day end

-- Internal: signaly podla typu triggra -> { { sig, rec, urgency, why = {key, args} } }
local SIGNALS = {
  stale_prices = function(universe, day, kind, kind_id)
    local out = {}
    for i = 1, #universe.known_stations do
      local rec = universe.known_stations[i]
      local age = day - (_seenDay(rec) or day)
      if age >= kind.trigger.min_age_days and _reachable(universe, rec, day, kind.trigger) then
        out[#out + 1] = { sig = "stale:" .. rec.station_id, rec = rec, urgency = sb2_util.clamp(age / 10, 0, 1),
          why = { key = "job.why." .. kind_id, args = { { t = "station", v = rec.display_name or rec.station_id },
            age, _seenDay(rec) } } }
      end
    end
    return out
  end,
}

-- Public API (stable): odmena v px = pasmo x FU nasobok tieru x reward_scale x (1 + 0.25 x urgencia)
function sb2_job_board.reward(env, kind, tier, urgency)
  local mult = env.money_mult(tier) or 1
  return sb2_util.round(env.cfg.reward_bands[kind.band] * mult * kind.reward_scale * (1 + 0.25 * urgency))
end

-- Internal
local function _close(state, env, j, status, day, reason, out)
  j.status, j.closed_day, j.close_reason = status, day, reason
  state.cooldowns[j.kind .. "|" .. j.station_id] = day + env.cfg.limits.cooldown_days
  if status == "expired" then state.stats.expired = state.stats.expired + 1
  elseif status == "void" then state.stats.void = state.stats.void + 1
  else state.stats.resolved = state.stats.resolved + 1 end
  if out ~= nil then out.events[#out.events + 1] = { type = status, job = j } end
end

-- Internal: 1) expiracia a zanik signalu
local function _adjust(state, env, universe, day, out)
  for _, id in ipairs(sb2_job_state.ids(state)) do
    local j = state.jobs[id]
    if sb2_job_state.isLive(j) then
      local rec = _station(universe, j.station_id)
      local kind = env.cfg.kinds[j.kind]
      if rec == nil then _close(state, env, j, "void", day, "station", out)
      elseif kind == nil or not kind.enabled then _close(state, env, j, "void", day, "disabled", out)
      elseif kind.trigger.type == "stale_prices" and rec.last_seen_day ~= nil and rec.last_seen_day > j.posted_day
          and rec.last_seen_day < day then
        _close(state, env, j, "void", day, "seen", out)
      elseif day >= j.expires_day then _close(state, env, j, "expired", day, nil, out)
      end
    end
  end
end

-- Internal: 2-6) kandidati, vyradenie, skore, stropy, zapis
local function _post(state, env, universe, fs, day, out)
  local limits = env.cfg.limits
  local open_total, by_station, by_kind, sigs = 0, {}, {}, {}
  for _, j in pairs(state.jobs) do
    if sb2_job_state.isLive(j) then
      open_total = open_total + 1
      by_station[j.station_id] = (by_station[j.station_id] or 0) + 1
      by_kind[j.kind] = (by_kind[j.kind] or 0) + 1
      sigs[j.sig] = true
    end
  end
  local list = {}
  for _, kind_id in ipairs(sb2_util.sortedKeys(env.cfg.kinds)) do
    local kind = env.cfg.kinds[kind_id]
    local signals = kind.enabled and SIGNALS[kind.trigger.type] or nil
    if signals ~= nil then
      local found = signals(universe, day, kind, kind_id)
      for i = 1, #found do
        found[i].kind_id, found[i].score = kind_id, kind.priority + found[i].urgency
        list[#list + 1] = found[i]
      end
    end
  end
  table.sort(list, function(a, b)
    if a.score ~= b.score then return a.score > b.score end
    if a.rec.station_id ~= b.rec.station_id then return a.rec.station_id < b.rec.station_id end
    return a.sig < b.sig
  end)
  for i = 1, #list do
    local x = list[i]
    if open_total >= limits.max_open_total then break end
    local sid, kid = x.rec.station_id, x.kind_id
    local kind = env.cfg.kinds[kid]
    local cooldown = state.cooldowns[kid .. "|" .. sid]
    if not sigs[x.sig] and (cooldown == nil or cooldown <= day) and (by_station[sid] or 0) < limits.max_open_per_station
        and (by_kind[kid] or 0) < limits.max_per_kind then
      local id = string.format("jb_%04d", state.next_seq)
      state.next_seq = state.next_seq + 1
      local j = { id = id, kind = kid, sig = x.sig, station_id = sid, station_name = x.rec.display_name,
        system_key = x.rec.system_key, coords = sb2_util.deepCopy(x.rec.world_coords), tier = x.rec.tier,
        issuer = sb2_faction_state.sphereOwner(fs, sid, env.factions), posted_day = day,
        expires_day = day + kind.duration_days, status = "open", why = x.why,
        reward_px = sb2_job_board.reward(env, kind, x.rec.tier, x.urgency) }
      state.jobs[id] = j
      state.stats.posted = state.stats.posted + 1
      sigs[x.sig] = true
      open_total, by_station[sid], by_kind[kid] = open_total + 1, (by_station[sid] or 0) + 1, (by_kind[kid] or 0) + 1
      out.events[#out.events + 1] = { type = "posted", job = j }
    end
  end
end

-- Public API (stable)
-- Jeden den. opts.last = posledny den okna (iba vtedy nove zakazky). Vrati { events = { {type, job} } }.
function sb2_job_board.day(state, env, universe, fs, day, opts)
  local out = { events = {} }
  -- stanice bez zaznamu (stary save) sa rataju ako prave videne: po aktualizacii nepride lavina
  for i = 1, #universe.known_stations do
    local rec = universe.known_stations[i]
    if rec.last_seen_day == nil then rec.last_seen_day = day end
  end
  _adjust(state, env, universe, day, out)
  for key, until_day in pairs(state.cooldowns) do
    if until_day <= day then state.cooldowns[key] = nil end
  end
  if opts.last then _post(state, env, universe, fs, day, out) end
  return out
end

-- Public API (stable)
-- Prijatie (iba druhy `commit`, bez zalohy a pokuty; viac hracov moze prijat tu istu).
-- args = { job_id, uuid, name }. Vrati { ok, job } | { ok = false, reason = bad_request|closed|open }.
function sb2_job_board.accept(state, cfg, args)
  if type(args) ~= "table" or type(args.job_id) ~= "string" or type(args.uuid) ~= "string" then
    return { ok = false, reason = "bad_request" }
  end
  local j = state.jobs[args.job_id]
  if j == nil or not sb2_job_state.isLive(j) then return { ok = false, reason = "closed" } end
  local kind = cfg.kinds[j.kind]
  if kind == nil or kind.accept ~= "commit" then return { ok = false, reason = "open" } end
  j.accepted_by = j.accepted_by or {}
  j.accepted_by[args.uuid] = type(args.name) == "string" and sb2_util.truncateUtf8(args.name, 32) or "?"
  j.status = "accepted"
  return { ok = true, job = j }
end

-- Public API (stable)
-- Report splnenia. args = { job_id, report_id, uuid, name, station_id }. "Prvy riesi": druhy hrac dostane
-- `taken`, opakovany report toho isteho = `duplicate` s rovnakou odmenou (klient ju vyplati iba raz).
-- Vrati { ok, result = accepted|duplicate, reward_px, capped?, job? } | { ok = false, reason, by? }.
function sb2_job_board.report(state, env, args, day)
  if type(args) ~= "table" or type(args.job_id) ~= "string" or type(args.report_id) ~= "string"
      or #args.report_id > 128 or type(args.uuid) ~= "string" then
    return { ok = false, reason = "bad_request" }
  end
  local seen = sb2_job_state.findReport(state, args.report_id)
  if seen ~= nil then return { ok = true, result = "duplicate", reward_px = seen.px } end
  local j = state.jobs[args.job_id]
  if j == nil then return { ok = false, reason = "closed" } end
  if j.status == "resolved" then return { ok = false, reason = "taken", by = j.resolved and j.resolved.by } end
  if not sb2_job_state.isLive(j) then return { ok = false, reason = "closed" } end
  local kind = env.cfg.kinds[j.kind]
  if kind == nil then return { ok = false, reason = "closed" } end
  if kind.exec == "visit" and args.station_id ~= j.station_id then return { ok = false, reason = "not_there" } end
  if kind.exec ~= "visit" then return { ok = false, reason = "bad_request" } end
  if state.rewarded.day ~= day then state.rewarded = { day = day, by_player = {} } end
  local used = state.rewarded.by_player[args.uuid] or 0
  local px, capped = j.reward_px, nil
  if used >= env.cfg.limits.max_rewarded_per_player_day then px, capped = 0, true
  else state.rewarded.by_player[args.uuid] = used + 1 end
  local name = type(args.name) == "string" and sb2_util.truncateUtf8(args.name, 32) or "?"
  _close(state, env, j, "resolved", day, nil, nil)
  j.resolved = { day = day, uuid = args.uuid, by = name }
  sb2_job_state.markResolved(state, args.report_id, px)
  return { ok = true, result = "accepted", reward_px = px, capped = capped, job = j }
end

_G["sb2_job_board"] = sb2_job_board
return sb2_job_board
