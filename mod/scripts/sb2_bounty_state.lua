-- mod/scripts/sb2_bounty_state.lua
-- Universe stav Bounty Integration `sb2_bounty_state` (docs/bounty-integration.md 4.2, schema 1): ponuky zakaziek,
-- cakajuce reporty (efekt sa aplikuje v dennom kroku), dedupe, denny strop, stropy velkosti. Cisty modul nad
-- tabulkami, bez engine API. Zapisuje ho iba universe host (sb2_bounty_host); faction_state tento modul nikdy
-- nemeni (iba sb2_faction_rules, 3.4).
-- Fail-closed: neznama schema alebo zly tvar = chyba pri validate, volajuci stav neprepise (docs 7).
-- Used by: sb2_bounty_host, sb2_bounty_contracts, sb2_bounty_effects, testy
-- Performance: O(1) dedupe (index nad kruhovym zoznamom), zvysok cold path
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
local sb2_storage = sb2_load("sb2_storage")
local sb2_bounty_report = sb2_load("sb2_bounty_report")

local sb2_bounty_state = {}

sb2_bounty_state.SCHEMA_VERSION = 1
sb2_bounty_state.KEY = "sb2_bounty_state"
local OFFER_STATUS = { open = true, resolved = true, expired = true, void = true }

-- Internal: index report_id -> true nad `resolved` (neperzistuje sa; lazy, viazany na tabulku stavu)
local index_of = setmetatable({}, { __mode = "k" })
local function _index(state)
  local idx = index_of[state]
  if idx == nil then
    idx = {}
    for i = 1, #state.resolved do idx[state.resolved[i].report_id] = true end
    index_of[state] = idx
  end
  return idx
end

-- Public API (stable)
function sb2_bounty_state.new()
  return { schema_version = sb2_bounty_state.SCHEMA_VERSION, next_offer_seq = 1, offers = {}, pending = {},
    resolved = {}, daily = { day = -1, reports = 0 }, stats = { captured = 0, failed = 0, by_kind = {} },
    recent = {}, price_active = {}, wars = {}, migration_history = {} }
end

-- Public API (stable)
-- Validacia schemy; chyba = error (volajuci bounty vypne a stav neprepise).
function sb2_bounty_state.validate(state)
  local R = sb2_util.require
  R(type(state) == "table", "bounty state is not a table")
  R(state.schema_version == sb2_bounty_state.SCHEMA_VERSION,
    "bounty state schema_version " .. tostring(state.schema_version) .. " is not " .. sb2_bounty_state.SCHEMA_VERSION)
  for _, name in ipairs({ "offers", "pending", "resolved", "daily", "stats", "recent", "price_active", "wars" }) do
    R(type(state[name]) == "table", "bounty state has no '" .. name .. "' table")
  end
  R(type(state.next_offer_seq) == "number" and state.next_offer_seq >= 1, "bounty state: next_offer_seq invalid")
  for id, o in pairs(state.offers) do
    R(type(o) == "table" and o.id == id and type(o.kind) == "string" and OFFER_STATUS[o.status],
      "bounty state: offer '" .. tostring(id) .. "' is malformed")
  end
  for i = 1, #state.pending do
    local p = state.pending[i]
    R(type(p) == "table" and type(p.report_id) == "string" and type(p.apply_day) == "number" and type(p.source) == "string",
      "bounty state: pending #" .. i .. " is malformed")
  end
  for i = 1, #state.resolved do
    R(type(state.resolved[i]) == "table" and type(state.resolved[i].report_id) == "string",
      "bounty state: resolved #" .. i .. " is malformed")
  end
  return true
end

-- Public API (stable)
-- Zapise report_id do dedupe ringu (strop resolved_ring).
function sb2_bounty_state.markResolved(state, report_id, day, cfg)
  local idx = _index(state)
  if idx[report_id] then return end
  state.resolved[#state.resolved + 1] = { report_id = report_id, day = day }
  idx[report_id] = true
  while #state.resolved > cfg.caps.resolved_ring do
    local old = table.remove(state.resolved, 1)
    idx[old.report_id] = nil
  end
end

-- Public API (stable)
function sb2_bounty_state.isResolved(state, report_id) return _index(state)[report_id] == true end

-- Internal: do `recent` (poslednych recent_max, pre pane)
local function _recent(state, cfg, entry)
  state.recent[#state.recent + 1] = entry
  while #state.recent > cfg.caps.recent_max do table.remove(state.recent, 1) end
end

-- Public API (stable)
-- Prijme report od hraca (server). Vrati { ok, result = "accepted"|"duplicate"|"rejected", reason?, apply_day?, effect? }:
--   ok = true pre accepted/duplicate; ok = false + result "rejected" = trvale odmietnute (klient report zahodi).
-- effect (iba pre captured): "pending" (efekt v dennom kroku), "none" (failed), "already_resolved" (zakazku uz vyriesil
-- iny hrac: odmena ostava hracovi, efekt sa nezopakuje; resolved_by), "unknown_offer" (zakazka zanikla/neexistuje).
-- Nikdy nehadze kvoli cudziemu vstupu; chyba tvaru = rejected.
function sb2_bounty_state.submit(state, report, day, cfg)
  local good, why = sb2_bounty_report.check(report)
  if not good then return { ok = false, result = "rejected", reason = "bad_report", detail = why } end
  local id = report.report_id
  if sb2_bounty_state.isResolved(state, id .. ":" .. report.status) then
    return { ok = true, result = "duplicate" }
  end
  if state.daily.day ~= day then state.daily.day, state.daily.reports = day, 0 end
  if state.daily.reports >= cfg.caps.max_reports_per_day then
    return { ok = false, result = "rejected", reason = "daily_cap" }
  end
  local reply = { ok = true, result = "accepted", effect = "none" }
  if report.status == "failed" then
    state.stats.failed = state.stats.failed + 1
  else
    if #state.pending >= cfg.caps.pending_max then
      return { ok = false, result = "rejected", reason = "pending_full" }
    end
    state.stats.captured = state.stats.captured + 1
    if report.source == "vanilla" then
      -- zdielany plagat: ten isty report_id od druheho hraca uz bol `duplicate` vyssie (dedupe ring)
      state.pending[#state.pending + 1] = { report_id = id, source = "vanilla", category = report.category,
        systems = sb2_util.deepCopy(report.systems), target = report.target.name and sb2_util.truncateUtf8(tostring(report.target.name), 64) or "?",
        gang = report.target.gang and sb2_util.truncateUtf8(tostring(report.target.gang), 64) or "", received_day = day, apply_day = day + 1 }
      reply.effect, reply.apply_day = "pending", day + 1
    else
      local offer = state.offers[report.offer_id]
      if offer == nil then
        reply.effect = "unknown_offer"
      elseif offer.status == "open" then
        offer.status, offer.resolved_by, offer.resolved_day = "resolved", sb2_util.truncateUtf8(tostring(report.player), 64), day
        state.stats.by_kind[offer.kind] = (state.stats.by_kind[offer.kind] or 0) + 1
        state.pending[#state.pending + 1] = { report_id = id, source = "sb2", offer_id = offer.id, kind = offer.kind,
          received_day = day, apply_day = day + 1 }
        reply.effect, reply.apply_day = "pending", day + 1
      else
        reply.effect, reply.resolved_by = "already_resolved", offer.resolved_by
      end
    end
  end
  state.daily.reports = state.daily.reports + 1
  sb2_bounty_state.markResolved(state, id .. ":" .. report.status, day, cfg)
  _recent(state, cfg, { day = day, source = report.source, status = report.status, category = report.category,
    effect = reply.effect, offer_id = report.offer_id })
  return reply
end

-- Public API (stable)
-- Zmaze stare vyriesene/zaniknute ponuky (stale_report_days) a zmensi stav pod state_max_bytes: najprv vyriesene
-- ponuky, potom dedupe ring. Vrati { size, trimmed } (trimmed = pocet odstranenych zaznamov; caller loguje warn).
function sb2_bounty_state.trim(state, day, cfg)
  local trimmed = 0
  for id, o in pairs(state.offers) do
    local ended = o.resolved_day or o.expired_day or o.created_day or day
    if o.status ~= "open" and day - ended > cfg.caps.stale_report_days then
      state.offers[id] = nil
      trimmed = trimmed + 1
    end
  end
  local size = sb2_storage.estimateJsonSize(state)
  local limit = cfg.caps.state_max_bytes
  if size > limit then
    local ids = {}
    for id, o in pairs(state.offers) do if o.status ~= "open" then ids[#ids + 1] = id end end
    table.sort(ids)  -- id nesie poradie vzniku (bo_0001 ...): najstarsie prve
    for i = 1, #ids do
      if size <= limit then break end
      state.offers[ids[i]] = nil
      trimmed = trimmed + 1
      size = sb2_storage.estimateJsonSize(state)
    end
    while size > limit and #state.resolved > 16 do
      for _ = 1, math.max(1, math.floor(#state.resolved / 8)) do
        local old = table.remove(state.resolved, 1)
        _index(state)[old.report_id] = nil
        trimmed = trimmed + 1
      end
      size = sb2_storage.estimateJsonSize(state)
    end
  end
  return { size = size, trimmed = trimmed }
end

_G["sb2_bounty_state"] = sb2_bounty_state
return sb2_bounty_state
