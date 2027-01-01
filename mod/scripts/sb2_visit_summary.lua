-- mod/scripts/sb2_visit_summary.lua
-- Klient: "Od tvojej poslednej navstevy" (docs/station-gossip.md 6, G1). Player host v rezime standby ohlasi
-- stanicu aktualneho sveta (arrive), po summary.delay sa vyziada jedna strana dennika a vysledok sa ukaze
-- ako radio sprava. Vsetko engine cez env (testovatelne bez hry). Chyba nikdy nezhodi host.
-- Used by: sb2_economy_host
-- Performance: step() = jedno porovnanie; praca raz za prichod na stanicu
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
local sb2_gossip_visits = sb2_load("sb2_gossip_visits")
local sb2_eventlog_view = sb2_load("sb2_eventlog_view")
local sb2_event_log = sb2_load("sb2_event_log")
local sb2_market_view = sb2_load("sb2_market_view")
local sb2_i18n = sb2_load("sb2_i18n")

local sb2_visit_summary = {}
local Summary = {}
Summary.__index = Summary

sb2_visit_summary.MESSAGE = "sb2.universe.eventLog"

-- Public API (stable)
-- env = { cfg = sb2_gossip config, types = sb2_event_log.loadTypes(), get_property(key), set_property(key, v),
--   request(message, args) -> promise|nil, radio(payload), planet_name(coord) -> string|nil,
--   item_name(id) -> string|nil, player_name() -> string|nil, mirror_entry(key) -> value|nil, log(msg, level) }
function sb2_visit_summary.new(env)
  sb2_util.require(type(env) == "table" and type(env.cfg) == "table" and type(env.types) == "table"
    and type(env.request) == "function" and type(env.radio) == "function" and type(env.log) == "function",
    "visit summary: env needs cfg, types, request, radio, log")
  return setmetatable({ env = env, world_key = nil, visit = nil, disabled = false, warned = {}, names = {} }, Summary)
end

-- Internal
local function _log(self, msg, level) self.env.log("[SB2_GOSSIP] " .. msg, level or "info") end

local function _once(self, key, msg, level)
  if self.warned[key] then return end
  self.warned[key] = true
  _log(self, msg, level)
end

-- Internal: property hraca; necitatelna = suhrn sa na session vypne a property ostane ako je
local function _read(self, key, loader)
  local ok, value = pcall(function() return loader(self.env.get_property(key)) end)
  if ok then return value end
  self.disabled = true
  _log(self, "P1 " .. key .. " is unreadable, summary disabled for this session, property left untouched: "
    .. tostring(value), "error")
  return nil
end

local function _enabled(self)
  local cfg = self.env.cfg
  if self.disabled or not (cfg.enabled and cfg.summary.enabled) then return false end
  local s = _read(self, sb2_gossip_visits.SETTINGS_PROPERTY, sb2_gossip_visits.loadSettings)
  return s ~= nil and s.summary
end

-- Public API (stable)
-- Host vie, ze aktualny svet je stanica (opakovane volanie pocas pobytu je ocakavane).
function Summary:arrive(station_id, day, world_key)
  if type(station_id) ~= "string" or type(day) ~= "number" then return end
  local v = self.visit
  if v ~= nil and self.world_key == world_key and v.station_id == station_id then
    v.day = day
    if v.processed then
      local state = _read(self, sb2_gossip_visits.PROPERTY, sb2_gossip_visits.load)
      if state ~= nil and sb2_gossip_visits.touch(state, station_id, day) then
        self.env.set_property(sb2_gossip_visits.PROPERTY, state)
      end
    end
    return
  end
  self.world_key = world_key
  self.visit = { station_id = station_id, day = day, phase = "waiting", t = 0 }
end

-- Internal: suradnica systemu z kluca "system_x_y_z"
local function _systemCoordinate(key)
  local x, y, z = tostring(key):match("^system_(%-?%d+)_(%-?%d+)_(%-?%d+)$")
  if x == nil then return nil end
  return { location = { tonumber(x), tonumber(y), tonumber(z) }, planet = 0, satellite = 0 }
end

-- Internal: meno planety/systemu bez farebnych kodov; nikdy technicke id
local function _placeName(self, coord, fallback_key)
  if coord ~= nil and self.env.planet_name ~= nil then
    local ok, name = pcall(self.env.planet_name, coord)
    local clean = ok and sb2_gossip.sanitize(name, self.env.cfg.summary.name_chars) or nil
    if clean ~= nil then return clean end
  end
  return sb2_i18n.t(fallback_key)
end

-- Internal: veta zaznamu (kluc event.<t>) alebo nil, ked sa neda povedat (item bez mena)
local function _sentence(self, rec)
  local chars = self.env.cfg.summary.name_chars
  local missing = false
  local resolvers = {
    lang = function(key) return sb2_i18n.t(key) end,
    faction = function(v)
      local key = "faction." .. tostring(v)
      local text = sb2_i18n.t(key)
      if text == key then return sb2_gossip.sanitize(tostring(v), chars) or "?" end
      return text
    end,
    station = function(v) return _placeName(self, sb2_market_view.stationCoordinate(v), "gossip.unknown_station") end,
    system = function(v) return _placeName(self, _systemCoordinate(v), "gossip.unknown_system") end,
    player = function(v) return sb2_gossip.sanitize(v, chars) or "?" end,
    text = function(v) return sb2_gossip.sanitize(tostring(v), 64) or "" end,
    item = function(v)
      local ok, name = pcall(self.env.item_name, v)
      local clean = ok and sb2_gossip.sanitize(name, chars) or nil
      if clean == nil then missing = true end
      return clean or ""
    end,
  }
  local text = sb2_eventlog_view.text(rec, sb2_i18n.t, function(r)
    return sb2_event_log.formatArgs(self.env.types, r, resolvers)
  end)
  if missing then return nil end
  return text
end

-- Public API (stable): veta jedneho zaznamu (klebeta straze, sb2_presence_client); env ako v new()
function sb2_visit_summary.sentence(env, rec)
  return _sentence({ env = env }, rec)
end

-- Internal: {meno} placeholdery; hodnota sa vklada doslovne (gsub s funkciou)
local function _fill(template, values)
  return (template:gsub("{([%w_]+)}", function(k) return values[k] ~= nil and tostring(values[k]) or "{" .. k .. "}" end))
end

-- Public API (stable)
-- Text radio spravy z planu (sb2_gossip_visits.plan) alebo nil, ak niet co ukazat.
function Summary:compose(plan)
  if plan.kind == "none" then return nil end
  local chars = self.env.cfg.summary.line_chars
  local lines, skipped = {}, 0
  for i = 1, #plan.records do
    local rec = plan.records[i]
    local text = _sentence(self, rec)
    if text == nil then
      skipped = skipped + 1
    else
      text = sb2_eventlog_view.truncate(text, chars)
      if plan.kind == "first" then
        lines[#lines + 1] = _fill(sb2_i18n.t("visit.first"), { text = text })
      else
        lines[#lines + 1] = _fill(sb2_i18n.t("visit.line"), { day = rec.d, text = text })
      end
    end
  end
  if plan.kind == "first" then return lines[1] end
  if #lines == 0 and not plan.gap then return nil end
  local more = plan.more + skipped
  if more > 0 then lines[#lines + 1] = _fill(sb2_i18n.t("visit.more"), { n = more }) end
  if plan.gap then lines[#lines + 1] = sb2_i18n.t("visit.gap") end
  table.insert(lines, 1, _fill(sb2_i18n.t("visit.header"), { days_ago = sb2_i18n.plural("gossip.ago", plan.days_ago) }))
  return table.concat(lines, "\n")
end

-- Internal: spracovanie odpovede dennika
local function _onReply(self, reply)
  local v = self.visit
  if type(reply) ~= "table" or reply.ok ~= true then
    _log(self, "event log request failed: " .. tostring(type(reply) == "table" and reply.error or reply), "warn")
    return
  end
  if reply.disabled then
    _once(self, "no_log", "disabled: event log unavailable")
    return
  end
  local state = _read(self, sb2_gossip_visits.PROPERTY, sb2_gossip_visits.load)
  if state == nil then return end
  local parsed = sb2_eventlog_view.parseReply(reply)
  local dominant = sb2_gossip.dominantFaction(self.env.mirror_entry("i/" .. v.station_id))
  local enemy = dominant ~= nil and self.env.mirror_entry("f/" .. dominant) or nil
  enemy = type(enemy) == "table" and type(enemy.at_war_with) == "string" and enemy.at_war_with or nil
  local plan = sb2_gossip_visits.plan(state,
    { log_uid = reply.log_uid, last = reply.last, records = parsed.records, compacted = parsed.compacted },
    { cfg = self.env.cfg, station_id = v.station_id, economy_day = v.day, player = self.env.player_name(),
      coordinate = sb2_market_view.stationCoordinate, faction = dominant, enemy = enemy })
  if plan.reset then _log(self, "event log was reset, station visits cleared") end
  if plan.future > 0 then _once(self, "future", plan.future .. " record(s) from a future day ignored", "warn") end
  sb2_i18n.load(nil)
  local text = self:compose(plan)
  if text ~= nil then
    self.env.radio({ messageId = "sb2_visit_" .. v.station_id, unique = false, text = text,
      senderName = sb2_i18n.t("visit.sender"), portraitImage = "/interface/chatbubbles/captain.png:<frame>" })
  end
  self.env.set_property(sb2_gossip_visits.PROPERTY, state)  -- az po zobrazeni: chyba vyssie = skusi sa nabuduce
  v.processed = true
  _log(self, "station " .. v.station_id .. ": " .. plan.kind .. ", " .. #plan.records .. " shown, " .. plan.more .. " more")
end

-- Public API (stable)
-- Volaj z update(). world_key = aktualny svet (odchod zrusi cakanie).
function Summary:step(dt, world_key)
  local v = self.visit
  if v == nil then return end
  if world_key ~= self.world_key then self.visit, self.world_key = nil, nil; return end
  if v.phase == "done" then return end
  v.t = v.t + dt
  if v.phase == "waiting" then
    if v.t < self.env.cfg.summary.delay then return end
    if not _enabled(self) then v.phase = "done"; return end
    local promise = self.env.request(sb2_visit_summary.MESSAGE, { limit = self.env.cfg.summary.limit })
    if promise == nil then
      v.phase = "done"
      _log(self, "cannot send the event log request", "warn")
      return
    end
    v.phase, v.promise, v.t = "requested", promise, 0
  elseif v.promise:finished() then
    local p = v.promise
    v.phase, v.promise = "done", nil
    if not p:succeeded() then
      _log(self, "event log request failed: " .. tostring(p:error()), "warn")
      return
    end
    local ok, err = pcall(_onReply, self, p:result())
    if not ok then _log(self, "summary failed: " .. tostring(err), "warn") end
  elseif v.t > self.env.cfg.summary.reply_timeout then
    v.phase, v.promise = "done", nil
    _log(self, "event log request timed out", "warn")
  end
end

_G["sb2_visit_summary"] = sb2_visit_summary
return sb2_visit_summary
