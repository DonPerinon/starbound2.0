-- mod/scripts/sb2_grid_events.lua
-- Udalosti `grid.*` do Galaxy Event Logu (docs/power-grid-pipes.md 5.4, docs/event-log.md): cisty modul.
--   strana monitora: tracker stavu siete (vydrz vypadku, aby blikajuca siet nic nezapisala),
--   strana servera: validacia hlasenia, limiter na svet a draft pre sb2_event_log.
-- Used by: objects/sb2_grid_monitor (tracker), sb2_event_emit (limiter, draft), testy
-- Performance: tracker 1x za sekundu na monitor, O(1)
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
local sb2_config = sb2_load("sb2_config")
local sb2_station = sb2_load("sb2_station")
local sb2_boss_registry = sb2_load("sb2_boss_registry")

local sb2_grid_events = {}

sb2_grid_events.CONFIG_PATH = "/configs/sb2_grid_monitor.config"
local KINDS = { brownout = true, blackout = true, restored = true }
local CAUSES = { no_supply = true, shortfall = true }
local MAX_WORLDS = 64
local LIMITS = { "brownout_after_s", "blackout_after_s", "restore_after_s", "min_gap_s", "blackouts_per_day" }

-- Public API (stable)
function sb2_grid_events.validateConfig(cfg)
  sb2_util.require(type(cfg) == "table" and cfg.schema_version == 1, "grid monitor config: schema_version must be 1")
  sb2_util.require(type(cfg.events) == "table", "grid monitor config: events required")
  for _, key in ipairs(LIMITS) do
    local v = cfg.events[key]
    sb2_util.require(type(v) == "number" and v >= 0, "grid monitor config: events." .. key .. " must be a number >= 0")
  end
  return cfg.events
end

-- Public API (stable)
function sb2_grid_events.loadConfig()
  return sb2_grid_events.validateConfig(sb2_config.load(sb2_grid_events.CONFIG_PATH))
end

-- Public API (stable)
-- Jeden krok trackera. `t` = tabulka stavu (uklada sa do storage objektu: incident, since), state =
-- stav siete, now = sekundy. Vrati nil alebo "brownout" | "blackout" | "restored" (+ minuty vypadku).
-- "partial" a nil (nenacitana siet) casovace iba vynuluju.
function sb2_grid_events.step(t, cfg, state, now)
  if state == nil or state == "partial" then
    t.bad_since, t.black_since, t.good_since = nil, nil, nil
    return nil
  end
  if state == "blackout" or state == "brownout" then
    t.good_since = nil
    t.bad_since = t.bad_since or now
    if state == "blackout" then
      t.black_since = t.black_since or now
      if t.incident ~= "blackout" and now - t.black_since >= cfg.blackout_after_s then
        t.incident, t.since = "blackout", t.black_since
        return "blackout"
      end
    else
      t.black_since = nil
      if t.incident == nil and now - t.bad_since >= cfg.brownout_after_s then
        t.incident, t.since = "brownout", t.bad_since
        return "brownout"
      end
    end
    return nil
  end
  -- ok / on_battery
  t.bad_since, t.black_since = nil, nil
  if t.incident == nil then return nil end
  t.good_since = t.good_since or now
  if now - t.good_since < cfg.restore_after_s then return nil end
  local was, since, good = t.incident, t.since or t.good_since, t.good_since
  t.incident, t.since, t.good_since = nil, nil, nil
  if was == "blackout" then return "restored", math.max(1, math.floor((good - since) / 60 + 0.5)) end
  return nil  -- koniec brownoutu sa do dennika nepise
end

-- Public API (stable)
-- Hlasenie od monitora (prichadza cez universe spravu, teda nedoveryhodne): true alebo false + dovod.
function sb2_grid_events.check(report)
  local function count(v) return type(v) == "number" and v == v and v >= 0 and v < 1e9 end
  if type(report) ~= "table" or report.v ~= 1 then return false, "report must be a table with v = 1" end
  if not KINDS[report.kind] then return false, "unknown kind" end
  if type(report.world_id) ~= "string" or #report.world_id < 1 or #report.world_id > 128 then
    return false, "world_id must be a string of 1..128 chars"
  end
  if not count(report.at) then
    -- world.time() je epoch cas vesmiru, moze byt vacsi ako 1e9
    if not (type(report.at) == "number" and report.at == report.at and report.at >= 0 and report.at < 1e15) then
      return false, "at must be a number"
    end
  end
  if report.kind == "restored" then
    if not count(report.minutes) then return false, "minutes required" end
  else
    if not count(report.deficit_w) then return false, "deficit_w required" end
    if report.kind == "brownout" and not count(report.shed) then return false, "shed required" end
    if report.kind == "blackout" and not CAUSES[report.cause] then return false, "unknown cause" end
  end
  return true
end

local Limiter = {}
Limiter.__index = Limiter

-- Public API (stable)
function sb2_grid_events.newLimiter(cfg)
  return setmetatable({ cfg = cfg, worlds = {}, count = 0 }, Limiter)
end

-- Public API (stable)
-- Smie sa hlasenie zapisat? day = ekonomicky den. Zapise si ho. Stropy na SVET (viac monitorov a sieti
-- jednej zakladne sa hlasi spolocne): brownout raz za den, blackout najviac blackouts_per_day za den a nie
-- castejsie ako min_gap_s, obnova iba ak nasleduje po zapisanom blackoute.
function Limiter:allow(report, day)
  local w = self.worlds[report.world_id]
  if w == nil then
    if self.count >= MAX_WORLDS then self.worlds, self.count = {}, 0 end
    w = { day = day, blackouts = 0 }
    self.worlds[report.world_id] = w
    self.count = self.count + 1
  end
  if w.day ~= day then w.day, w.blackouts, w.brownout = day, 0, false end
  if report.kind == "brownout" then
    if w.brownout then return false end
    w.brownout = true
    return true
  end
  if report.kind == "blackout" then
    if w.blackouts >= self.cfg.blackouts_per_day then return false end
    if w.last_blackout ~= nil and report.at - w.last_blackout < self.cfg.min_gap_s then return false end
    w.blackouts, w.last_blackout, w.open = w.blackouts + 1, report.at, true
    return true
  end
  -- restored: open == false -> uz zapisana alebo blackout zahodil limit; nil = po restarte hosta (prijat)
  if w.open == false then return false end
  w.open = false
  return true
end

-- Public API (stable)
-- Draft pre sb2_event_log.append (bez pricin; tie doplni emitter).
function sb2_grid_events.buildDraft(report, day)
  local coords = sb2_boss_registry.worldSystem(report.world_id)
  local p = { system = coords and sb2_station.systemKey(coords) or "?" }
  if report.kind == "restored" then
    p.minutes = math.floor(report.minutes)
  else
    p.deficit_w = math.floor(report.deficit_w + 0.5)
    if report.kind == "brownout" then p.shed_count = math.floor(report.shed) else p.cause = report.cause end
  end
  return { t = "grid." .. report.kind, d = day, p = p, sub = coords and { "sys:" .. p.system } or {} }
end

_G["sb2_grid_events"] = sb2_grid_events
return sb2_grid_events
