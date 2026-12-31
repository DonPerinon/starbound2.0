-- mod/scripts/sb2_rep_state.lua
-- Universe stav reputacie `sb2_reputation_state` (docs/faction-reputation.md 8.2, schema 1). Cisty modul nad
-- tabulkami; jediny zapisovatel je sb2_rep_host. Fail-closed: neznama schema / zly tvar = chyba pri validate.
-- Used by: sb2_rep_rules, sb2_rep_sources, sb2_rep_host
-- Performance: cold path; trim iba pri zapise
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

local sb2_rep_state = {}

sb2_rep_state.SCHEMA_VERSION = 1
sb2_rep_state.KEY = "sb2_reputation_state"
local HISTORY_RETENTION_DAYS = 60

-- Public API (stable)
function sb2_rep_state.new()
  return { schema_version = sb2_rep_state.SCHEMA_VERSION, day = -1, players = {}, ledger = { day = -1, k = {} },
    helped = {}, applied = {}, queue = {}, stats = { changes = 0, tier_changes = 0, skipped_no_uuid = 0 },
    migration_history = {} }
end

-- Public API (stable)
function sb2_rep_state.validate(state)
  local R = sb2_util.require
  R(type(state) == "table", "reputation state is not a table")
  R(state.schema_version == sb2_rep_state.SCHEMA_VERSION,
    "reputation state schema_version " .. tostring(state.schema_version) .. " is not " .. sb2_rep_state.SCHEMA_VERSION)
  for _, name in ipairs({ "players", "ledger", "helped", "applied", "queue", "stats" }) do
    R(type(state[name]) == "table", "reputation state has no '" .. name .. "' table")
  end
  R(type(state.day) == "number" and type(state.ledger.k) == "table", "reputation state: day / ledger.k invalid")
  for uuid, p in pairs(state.players) do
    R(type(p) == "table" and type(p.name) == "string" and type(p.seen) == "number" and type(p.r) == "table"
      and type(p.h) == "table" and type(p.daily) == "table" and type(p.carry) == "table",
      "reputation state: player '" .. tostring(uuid) .. "' is malformed")
    for f, e in pairs(p.r) do
      R(type(e) == "table" and type(e.v) == "number" and type(e.t) == "string" and type(e.lc) == "number",
        "reputation state: standing of '" .. tostring(uuid) .. "' with '" .. tostring(f) .. "' is malformed")
    end
  end
  return true
end

-- Public API (stable): dedupe kruh id zmien
function sb2_rep_state.seen(state, id)
  for i = #state.applied, 1, -1 do
    if state.applied[i] == id then return true end
  end
  return false
end

function sb2_rep_state.mark(state, id, cfg)
  state.applied[#state.applied + 1] = id
  while #state.applied > cfg.limits.applied_ring do table.remove(state.applied, 1) end
end

-- Public API (stable)
-- Zaznam hraca (zalozi ho). Nad max_players sa vytlaci najdlhsie neaktivny (> 60 dni), inak nil.
function sb2_rep_state.player(state, uuid, name, day, cfg)
  local p = state.players[uuid]
  if p == nil then
    if sb2_util.count(state.players) >= cfg.limits.max_players then
      local oldest = nil
      for _, id in ipairs(sb2_util.sortedKeys(state.players)) do
        if oldest == nil or state.players[id].seen < state.players[oldest].seen then oldest = id end
      end
      if oldest == nil or day - state.players[oldest].seen <= HISTORY_RETENTION_DAYS then return nil end
      state.players[oldest] = nil
    end
    p = { name = "?", seen = day, r = {}, h = {}, daily = { day = -1, g = {} }, carry = {} }
    state.players[uuid] = p
  end
  if type(name) == "string" and name ~= "" and name ~= "?" then p.name = sb2_util.truncateUtf8(name, 48) end
  if day > p.seen then p.seen = day end
  return p
end

-- Public API (stable)
-- Udrzi stav pod state_max_bytes: historia neaktivnych, skratenie dedupe kruhu, historia vsetkych.
-- Vrati { size, trimmed }.
function sb2_rep_state.trim(state, day, cfg)
  local trimmed = 0
  for _, p in pairs(state.players) do
    if day - p.seen > HISTORY_RETENTION_DAYS and #p.h > 0 then
      trimmed = trimmed + #p.h
      p.h = {}
    end
  end
  local size = sb2_storage.estimateJsonSize(state)
  local limit = cfg.limits.state_max_bytes
  if size > limit then
    while #state.applied > 256 do table.remove(state.applied, 1); trimmed = trimmed + 1 end
    for _, p in pairs(state.players) do
      if day - p.seen > cfg.party.active_window_days then trimmed = trimmed + #p.h; p.h = {} end
    end
    size = sb2_storage.estimateJsonSize(state)
  end
  while size > limit do
    local cut = 0
    for _, p in pairs(state.players) do
      if #p.h > 0 then table.remove(p.h, 1); cut = cut + 1 end
    end
    if cut == 0 then break end
    trimmed = trimmed + cut
    size = sb2_storage.estimateJsonSize(state)
  end
  return { size = size, trimmed = trimmed }
end

_G["sb2_rep_state"] = sb2_rep_state
return sb2_rep_state
