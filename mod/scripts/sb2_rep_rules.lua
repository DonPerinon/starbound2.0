-- mod/scripts/sb2_rep_rules.lua
-- Pravidla reputacie (docs/faction-reputation.md 4.5, 5, 8.4): jedina funkcia `apply` pre kazdu zmenu (dedupe,
-- klesajuce vynosy, denne stropy, strop zdroja, podiel skupiny, historia, uroven s hysterezou), rasovy start,
-- decay a amnestia. Cisty modul nad stavom sb2_rep_state.
-- Used by: sb2_rep_sources, sb2_rep_host
-- Performance: apply O(hraci <= 16); decay O(hraci x frakcie) raz za den
-- Lua 5.1 striktne.
--
-- env = { cfg, active = fn(faction) -> bool, home = fn(race) -> faction|nil, log = fn(msg, level) }
-- change = { id?, uuid, name?, faction, src, delta, cap? (denny strop zdroja, velkost), ceiling?, raw? (admin: bez
--            multiplikatora, stropov a podielu), n? (cislo zaznamu dennika), st?, x?, sh? }
-- out = { tiers = { {uuid,name,faction,from,to,value,src,n} }, dirty = { [faction] = true } }
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_util = sb2_load("sb2_util")
local sb2_rep_config = sb2_load("sb2_rep_config")
local sb2_rep_state = sb2_load("sb2_rep_state")

local sb2_rep_rules = {}
local round = sb2_rep_config.round

-- Public API (stable)
function sb2_rep_rules.newOut() return { tiers = {}, dirty = {} } end

local function _warnNoUuid(state, env)
  state.stats.skipped_no_uuid = state.stats.skipped_no_uuid + 1
  if not env.warned_no_uuid then
    env.warned_no_uuid = true
    env.log("change without a player uuid is not recorded (engine without fork F13?)", "warn")
  end
end

-- Public API (stable): true ak je uuid pouzitelne
function sb2_rep_rules.validUuid(uuid) return type(uuid) == "string" and uuid ~= "" and uuid ~= "?" and #uuid <= 64 end

-- Internal: standing hraca u frakcie, zalozi ho (s rasovym startom)
local function _standing(rec, faction, day, env)
  local e = rec.r[faction]
  if e == nil then
    local s = env.cfg.scale
    local v = s.start
    if rec.race ~= nil and env.home(rec.race) == faction then v = sb2_util.clamp(v + s.start_home_race, s.min, s.max) end
    e = { v = v, t = sb2_rep_config.tierFor(env.cfg, v), lc = day }
    rec.r[faction] = e
  end
  return e
end

-- Internal: nova hodnota + uroven, zaznam o zmene urovne do out
local function _set(state, uuid, rec, faction, e, v, src, n, env, out)
  e.v = v
  local tier = sb2_rep_config.tierFor(env.cfg, v, e.t)
  if tier ~= e.t then
    out.tiers[#out.tiers + 1] = { uuid = uuid, name = rec.name, faction = faction, from = e.t, to = tier, value = v,
      src = src, n = n }
    out.dirty[faction] = true
    e.t = tier
    state.stats.tier_changes = state.stats.tier_changes + 1
  end
end

-- Internal: historia hraca (zlucenie (den, frakcia, zdroj, stanica, povodca))
local function _history(rec, entry, cfg)
  for i = #rec.h, 1, -1 do
    local h = rec.h[i]
    if h.d == entry.d and h.f == entry.f and h.src == entry.src and h.st == entry.st and h.by == entry.by then
      h.dv = h.dv + entry.dv
      h.n = entry.n or h.n
      return
    end
  end
  rec.h[#rec.h + 1] = entry
  while #rec.h > cfg.limits.history_per_player do table.remove(rec.h, 1) end
end

-- Public API (stable)
-- Hrac sa ohlasil (meno, rasa): zalozi zaznam a raz prida rasovy start domovskej frakcie.
function sb2_rep_rules.seenPlayer(state, uuid, name, race, day, env, out)
  if not sb2_rep_rules.validUuid(uuid) then return false end
  local rec = sb2_rep_state.player(state, uuid, name, day, env.cfg)
  if rec == nil then
    env.log("player limit reached, " .. tostring(name) .. " is not tracked", "warn")
    return false
  end
  if rec.race == nil and type(race) == "string" and race ~= "" then
    local home = env.home(race)
    local existed = home ~= nil and rec.r[home] ~= nil
    rec.race = sb2_util.truncateUtf8(race, 32)
    if home ~= nil then
      local e = _standing(rec, home, day, env)
      if existed then
        local s = env.cfg.scale
        _set(state, uuid, rec, home, e, sb2_util.clamp(e.v + s.start_home_race, s.min, s.max), "home", nil, env, out)
      end
      out.dirty[home] = true
    end
  end
  return true
end

-- Public API (stable)
-- Aplikuje jednu zmenu. Vrati skutocne pripisanu hodnotu (0 = nic: duplicita, strop, neaktivna frakcia...).
function sb2_rep_rules.apply(state, change, day, env, out)
  local cfg = env.cfg
  if not sb2_rep_rules.validUuid(change.uuid) then _warnNoUuid(state, env); return 0 end
  if change.id ~= nil then
    if sb2_rep_state.seen(state, change.id) then return 0 end
    sb2_rep_state.mark(state, change.id, cfg)
  end
  if not env.active(change.faction) then
    env.log("faction " .. tostring(change.faction) .. " is not active, change skipped", "info")
    return 0
  end
  local rec = sb2_rep_state.player(state, change.uuid, change.name, day, cfg)
  if rec == nil then env.log("player limit reached, change not recorded", "warn"); return 0 end
  if rec.daily.day ~= day then rec.daily = { day = day, g = {} }; rec.carry = {} end
  local e = _standing(rec, change.faction, day, env)
  local d, g = change.delta, rec.daily.g
  local sign = d > 0 and "+" or "-"
  local key, total_key = change.faction .. "|" .. change.src .. "|" .. sign, change.faction .. "|*"
  if d > 0 and not change.raw then d = d * (cfg.tier_gain_mult[e.t] or 1) end
  d = round(d)
  if not change.raw then
    if change.cap ~= nil then
      local left = math.max(0, math.abs(change.cap) - (g[key] or 0))
      if d > left then d = left elseif d < -left then d = -left end
    end
    if d > 0 then
      d = math.min(d, math.max(0, cfg.daily_positive_cap - (g[total_key] or 0)))
      if change.ceiling ~= nil then d = math.min(d, math.max(0, change.ceiling - e.v)) end
    end
  end
  local s = cfg.scale
  d = sb2_util.clamp(e.v + d, s.min, s.max) - e.v
  if d == 0 then return 0 end
  if not change.raw then
    g[key] = (g[key] or 0) + math.abs(d)
    if d > 0 then g[total_key] = (g[total_key] or 0) + d end
  end
  e.lc = day
  state.stats.changes = state.stats.changes + 1
  _history(rec, { d = day, f = change.faction, dv = d, src = change.src, st = change.st, x = change.x, sh = change.sh,
    n = change.n }, cfg)
  _set(state, change.uuid, rec, change.faction, e, e.v + d, change.src, change.n, env, out)
  if d > 0 then state.helped[change.uuid .. "|" .. change.faction] = day end
  -- podiel skupiny (5.2): nepocita sa do dennych stropov prijemcu, strop zdroja plati
  if not change.raw and not change.no_party then
    local share = round(d * cfg.party.party_share)
    if share ~= 0 then
      for _, uuid in ipairs(sb2_util.sortedKeys(state.players)) do
        local other = state.players[uuid]
        if uuid ~= change.uuid and other.seen >= day - cfg.party.active_window_days then
          local oe = _standing(other, change.faction, day, env)
          local part = share
          if part > 0 and change.ceiling ~= nil then part = math.min(part, math.max(0, change.ceiling - oe.v)) end
          part = sb2_util.clamp(oe.v + part, s.min, s.max) - oe.v
          if part ~= 0 then
            oe.lc = day
            _history(other, { d = day, f = change.faction, dv = part, src = change.src, by = rec.name }, cfg)
            _set(state, uuid, other, change.faction, oe, oe.v + part, change.src, change.n, env, out)
          end
        end
      end
    end
  end
  return d
end

-- Public API (stable)
-- Vyhasinanie (8.4): po grace_days bez zmeny (den - lc > grace_days), nikdy cez 0, zastresa iba aktivne frakcie.
-- Raz za den (state.day), opakovane volanie toho isteho dna je no-op.
function sb2_rep_rules.decay(state, day, env, out)
  if day <= state.day then return end
  state.day = day
  local d = env.cfg.decay
  for _, uuid in ipairs(sb2_util.sortedKeys(state.players)) do
    local rec = state.players[uuid]
    for _, f in ipairs(sb2_util.sortedKeys(rec.r)) do
      local e = rec.r[f]
      if e.v ~= 0 and day - e.lc > d.grace_days and env.active(f) then
        local pct = e.v > 0 and d.positive_pct or d.negative_pct
        -- 1e-9: 400 * 0.02 nesmie zaokruhlit na 9
        local step = math.max(d.min_step, math.ceil(math.abs(e.v) * pct - 1e-9))
        local v = e.v > 0 and math.max(0, e.v - step) or math.min(0, e.v + step)
        _set(state, uuid, rec, f, e, v, "decay", nil, env, out)
      end
    end
  end
end

-- Public API (stable)
-- Amnestia (4.1): mier medzi `a` a `b`. Kto v poslednych helped_window_days pomohol jednej strane, dostane u druhej
-- (ak je zaporny) +points, najviac na 0.
function sb2_rep_rules.amnesty(state, a, b, day, env, out)
  local src = env.cfg.sources.amnesty
  for _, pair in ipairs({ { a, b }, { b, a } }) do
    local forgives, helped = pair[1], pair[2]
    for _, uuid in ipairs(sb2_util.sortedKeys(state.players)) do
      local e = state.players[uuid].r[forgives]
      local last = state.helped[uuid .. "|" .. helped]
      if e ~= nil and e.v < 0 and last ~= nil and day - last <= src.helped_window_days then
        sb2_rep_rules.apply(state, { id = "amnesty:" .. day .. ":" .. uuid .. ":" .. forgives, uuid = uuid,
          faction = forgives, src = "amnesty", delta = math.min(src.points, -e.v), ceiling = 0, no_party = true },
          day, env, out)
      end
    end
  end
end

-- Public API (stable): priemer aktivnych hracov u frakcie (5.2, pre neskorsie skupinove efekty)
function sb2_rep_rules.groupStanding(state, faction, day, cfg)
  local sum, n = 0, 0
  for _, p in pairs(state.players) do
    if p.seen >= day - cfg.party.active_window_days then
      sum, n = sum + (p.r[faction] and p.r[faction].v or cfg.scale.start), n + 1
    end
  end
  return n > 0 and round(sum / n) or cfg.scale.start
end

_G["sb2_rep_rules"] = sb2_rep_rules
return sb2_rep_rules
