-- mod/scripts/sb2_gossip_visits.lua
-- Navstevy stanic jedneho hraca (player property `sb2_station_visits`, schema 1, docs/station-gossip.md 6):
-- validacia, LRU do visits_max stanic, plan suhrnu "od poslednej navstevy". Cisty modul; property cita a
-- zapisuje volajuci. Necitatelna property sa NIKDY neprepisuje (volajuci suhrn vypne).
-- Used by: sb2_visit_summary, testy
-- Performance: cold path (raz za prichod na stanicu)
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
local sb2_gossip = sb2_load("sb2_gossip")

local sb2_gossip_visits = {}

sb2_gossip_visits.PROPERTY = "sb2_station_visits"
sb2_gossip_visits.SETTINGS_PROPERTY = "sb2_gossip_settings"
sb2_gossip_visits.VERSION = 1

local function _isInt(v) return type(v) == "number" and v == math.floor(v) end

-- Public API (stable)
-- nil -> prazdny stav; platna property -> kopia; inak error (nezname version, zly tvar).
function sb2_gossip_visits.load(raw)
  if raw == nil then return { version = sb2_gossip_visits.VERSION, stations = {}, seq = 0 } end
  sb2_util.require(type(raw) == "table" and raw.version == sb2_gossip_visits.VERSION,
    "station visits: unsupported version " .. tostring(type(raw) == "table" and raw.version))
  sb2_util.require(type(raw.stations) == "table" and _isInt(raw.seq) and (raw.log_uid == nil or type(raw.log_uid) == "string"),
    "station visits: malformed property")
  for id, v in pairs(raw.stations) do
    sb2_util.require(type(id) == "string" and type(v) == "table" and _isInt(v.n) and _isInt(v.d) and _isInt(v.seq),
      "station visits: malformed entry " .. tostring(id))
  end
  return sb2_util.deepCopy(raw)
end

-- Public API (stable)
-- Zapise navstevu a zmaze najdlhsie nenavstivene stanice nad max.
function sb2_gossip_visits.put(state, station_id, n, d, max)
  state.seq = state.seq + 1
  state.stations[station_id] = { n = n, d = d, seq = state.seq }
  while sb2_util.count(state.stations) > max do
    local oldest, seq = nil, nil
    for id, v in pairs(state.stations) do
      if seq == nil or v.seq < seq then oldest, seq = id, v.seq end
    end
    state.stations[oldest] = nil
  end
end

-- Public API (stable)
-- Hrac je stale na stanici: posunie iba den navstevy (nie videne n), aby "od poslednej navstevy"
-- znamenalo od odchodu. Vrati true, ak sa nieco zmenilo.
function sb2_gossip_visits.touch(state, station_id, day)
  local v = state.stations[station_id]
  if v == nil or day <= v.d then return false end
  v.d = day
  return true
end

-- Internal: chybaju v odpovedi nejake zaznamy z okna (min_n, reply.last]?
local function _gap(reply, min_n)
  local count, oldest = 0, nil
  for i = 1, #reply.records do
    local r = reply.records[i]
    if r.n > min_n then
      count = count + 1
      if r.t == "system.catchup_skipped" then return true end
    end
    if oldest == nil or r.n < oldest then oldest = r.n end
  end
  if reply.last <= min_n then return false end
  if oldest == nil or oldest > min_n + 1 then return true end
  return reply.compacted == true and count < reply.last - min_n
end

-- Public API (stable)
-- Co ukazat pri prichode. reply = { log_uid, last, records, compacted } (odpoved eventLog);
-- ctx = sb2_gossip.select ctx bez min_n/use_max_age/accept. Meni `state` (volajuci ho ulozi).
-- Vrati { kind = "first"|"summary"|"none", records = {...zoradene podla n}, more, gap, days_ago,
-- reset (novy dennik), future }.
function sb2_gossip_visits.plan(state, reply, ctx)
  sb2_util.require(type(reply) == "table" and type(reply.log_uid) == "string" and _isInt(reply.last)
    and type(reply.records) == "table", "station visits: malformed eventLog reply")
  local cfg = ctx.cfg
  local out = { kind = "none", records = {}, more = 0, gap = false, future = 0 }
  if state.log_uid ~= reply.log_uid then
    out.reset = state.log_uid ~= nil
    state.log_uid, state.stations, state.seq = reply.log_uid, {}, 0
  end
  local visit = state.stations[ctx.station_id]
  local q = {}
  for k, v in pairs(ctx) do q[k] = v end
  if visit == nil then
    -- prva navsteva: najviac jedna veta o zavaznej a stale prebiehajucej udalosti
    q.use_max_age = true
    q.accept = function(rec, def) return rec.s >= 3 and not def.ending end
    local list, future = sb2_gossip.select(reply.records, q)
    out.future = future
    if list[1] ~= nil then out.kind, out.records = "first", { list[1].rec } end
  else
    out.days_ago = ctx.economy_day - visit.d
    if out.days_ago >= cfg.summary.min_days then
      q.min_n = visit.n
      local list, future = sb2_gossip.select(reply.records, q)
      out.future = future
      for i = 1, math.min(#list, cfg.summary.lines) do out.records[i] = list[i].rec end
      table.sort(out.records, function(a, b) return a.n < b.n end)
      out.more = #list - #out.records
      out.gap = _gap(reply, visit.n)
      if #out.records > 0 or out.gap then out.kind = "summary" end
    end
  end
  sb2_gossip_visits.put(state, ctx.station_id, reply.last, ctx.economy_day, cfg.summary.visits_max)
  return out
end

-- Public API (stable)
-- Prepinace hraca; nil -> vsetko zapnute; necitatelna property -> error (neprepisovat).
function sb2_gossip_visits.loadSettings(raw)
  if raw == nil then return { version = sb2_gossip_visits.VERSION, summary = true, ambient = true } end
  sb2_util.require(type(raw) == "table" and raw.version == sb2_gossip_visits.VERSION
    and type(raw.summary) == "boolean" and type(raw.ambient) == "boolean", "gossip settings: malformed property")
  return sb2_util.deepCopy(raw)
end

_G["sb2_gossip_visits"] = sb2_gossip_visits
return sb2_gossip_visits
