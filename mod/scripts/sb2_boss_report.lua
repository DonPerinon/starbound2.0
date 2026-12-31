-- mod/scripts/sb2_boss_report.lua
-- Hlasenia o zabitom bossovi do Galaxy Event Logu (docs/bosses.md 11.4, docs/event-log.md): cisty
-- modul bez engine API. Strana hraca: outbox (sprava `sb2.host.bossReport` od encounteru -> retry ->
-- `sb2.universe.bossReport`). Strana servera: validacia reportu a skladanie draftu pre sb2_event_log.
-- Report: { v = 1, report_id, event = { t = "boss.defeated", s, p = { boss, level, context, players }, sub } }.
-- Used by: sb2_economy_host (hrac, outbox), sb2_event_emit (server, buildDraft), testy
-- Performance: cold path (raz za zabity boss)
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
local sb2_station = sb2_load("sb2_station")

local sb2_boss_report = {}

sb2_boss_report.EVENT_TYPE = "boss.defeated"
local MAX_ID = 96

-- Public API (stable)
-- Overi tvar reportu; vrati true alebo false + dovod (nikdy nehadze: report prichadza z cudzieho skriptu).
function sb2_boss_report.check(report)
  if type(report) ~= "table" then return false, "report must be a table" end
  if type(report.report_id) ~= "string" or #report.report_id < 1 or #report.report_id > MAX_ID then
    return false, "report_id must be a string of 1.." .. MAX_ID .. " chars"
  end
  local ev = report.event
  if type(ev) ~= "table" or ev.t ~= sb2_boss_report.EVENT_TYPE then
    return false, "event.t must be '" .. sb2_boss_report.EVENT_TYPE .. "'"
  end
  if type(ev.p) ~= "table" then return false, "event.p must be a table" end
  return true
end

-- Public API (stable)
-- Draft pre sb2_event_log.append: len zname parametre, `system` zo suradnic hraca ({x,y,z} z
-- celestial.currentSystem().location; bez nich "?"), `sub` = sys:<kluc> + pl:<meno> (max 4 spolu).
function sb2_boss_report.buildDraft(report, coords, day)
  local ev = report.event
  local p = { boss = sb2_util.truncateUtf8(tostring(ev.p.boss or "?"), 64),
    context = sb2_util.truncateUtf8(tostring(ev.p.context or "?"), 64),
    level = tonumber(ev.p.level) or 0, players = tonumber(ev.p.players) or 0 }
  local sub = {}
  if type(coords) == "table" and #coords >= 3 and type(coords[1]) == "number" and type(coords[2]) == "number"
    and type(coords[3]) == "number" then
    p.system = sb2_station.systemKey(coords)
    sub[1] = "sys:" .. p.system
  else
    p.system = "?"
  end
  for i = 1, #(type(ev.sub) == "table" and ev.sub or {}) do
    local s = ev.sub[i]
    if #sub >= 4 then break end
    if type(s) == "string" and s:sub(1, 3) == "pl:" and #s <= 80 then sub[#sub + 1] = s end
  end
  return { t = sb2_boss_report.EVENT_TYPE, d = day, s = 2, p = p, sub = sub }
end

local Outbox = {}
Outbox.__index = Outbox

-- Public API (stable)
-- opts = { max = 16, retry_seconds = 20, max_attempts = 5, log = fn(msg, level) }
function sb2_boss_report.newOutbox(opts)
  opts = opts or {}
  return setmetatable({ max = opts.max or 16, retry = opts.retry_seconds or 20, max_attempts = opts.max_attempts or 5,
    logf = opts.log or function() end, items = {}, done = {}, done_order = {}, inflight = nil, t = 0 }, Outbox)
end

-- Public API (stable)
-- Zaradi report. Vrati "queued" | "duplicate" | nil + dovod (neplatny). coords = {x,y,z} systemu hraca.
function Outbox:add(report, coords)
  local ok, why = sb2_boss_report.check(report)
  if not ok then return nil, why end
  local id = report.report_id
  if self.done[id] then return "duplicate" end
  for i = 1, #self.items do if self.items[i].report.report_id == id then return "duplicate" end end
  if #self.items >= self.max then
    local dropped = table.remove(self.items, 1)
    self.logf("[SB2] boss report " .. dropped.report.report_id .. " dropped from the outbox (full)", "warn")
  end
  self.items[#self.items + 1] = { report = sb2_util.deepCopy(report), coords = coords, attempts = 0, due = 0 }
  return "queued"
end

-- Public API (stable)
-- Dalsi report na odoslanie ({ report, system }) alebo nil; naraz najviac jeden rozpracovany.
function Outbox:poll(dt)
  self.t = self.t + (dt or 0)
  if self.inflight ~= nil then return nil end
  for i = 1, #self.items do
    local it = self.items[i]
    if it.due <= self.t then
      self.inflight = it
      return { report = it.report, system = it.coords }
    end
  end
  return nil
end

-- Public API (stable)
-- Vysledok odoslania: ok = true (prijate alebo vedome zahodene serverom) vyhodi report, inak retry.
function Outbox:onReply(report_id, ok)
  local it = self.inflight
  if it == nil or it.report.report_id ~= report_id then return end
  self.inflight = nil
  local idx = nil
  for i = 1, #self.items do if self.items[i] == it then idx = i end end
  if ok then
    if idx then table.remove(self.items, idx) end
    self.done[report_id] = true
    self.done_order[#self.done_order + 1] = report_id
    while #self.done_order > self.max * 4 do self.done[table.remove(self.done_order, 1)] = nil end
    return
  end
  it.attempts = it.attempts + 1
  if it.attempts >= self.max_attempts then
    if idx then table.remove(self.items, idx) end
    self.logf("[SB2] boss report " .. report_id .. " dropped after " .. it.attempts
      .. " failed attempts (it stays in the world property sb2_boss_reports)", "error")
    return
  end
  it.due = self.t + self.retry
end

-- Public API (stable)
function Outbox:pending() return #self.items end

_G["sb2_boss_report"] = sb2_boss_report
return sb2_boss_report
