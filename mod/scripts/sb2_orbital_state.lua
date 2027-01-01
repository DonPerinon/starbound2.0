-- mod/scripts/sb2_orbital_state.lua
-- Universe stav orbitalnych udalosti `sb2_orbital_state` (docs/orbital-events.md 11.2): novy stav, validacia,
-- migracia (zatial iba schema 1) a orezanie uzavretych zaznamov. Poskodeny stav = fail-closed u volajuceho.
-- Used by: sb2_orbital_host, sb2_orbital_rules, testy
-- Performance: validacia O(udalosti), cold path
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

local sb2_orbital_state = {}

sb2_orbital_state.SCHEMA_VERSION = 1
sb2_orbital_state.KEY = "sb2_orbital_state"
sb2_orbital_state.BACKUP_PREFIX = "sb2_orbital_state_bak_v"
sb2_orbital_state.OPEN = { open = true, engaged = true }
sb2_orbital_state.CLOSED = { resolved = true, expired = true, cancelled = true }

local TABLES = { "events", "cooldowns", "blackbox_done", "shortage", "daily", "migration_history" }

-- Public API (stable)
function sb2_orbital_state.new()
  return { schema_version = sb2_orbital_state.SCHEMA_VERSION, seq = 0, events = {}, cooldowns = {},
    blackbox_done = {}, shortage = {}, daily = {}, migration_history = {} }
end

-- Public API (stable): kluc zalohy pred migraciou zo schemy `from`
function sb2_orbital_state.backupKey(from) return sb2_orbital_state.BACKUP_PREFIX .. tostring(from) end

-- Public API (stable)
function sb2_orbital_state.needsMigration(state)
  return type(state) == "table" and type(state.schema_version) == "number"
    and state.schema_version < sb2_orbital_state.SCHEMA_VERSION
end

-- Public API (stable): schema 1 je prva; volajuci pred migraciou zalohuje a overi zalohu
function sb2_orbital_state.migrate(state) return state end

-- Public API (stable): ciselna cast id "oe_12" (poradie udalosti)
function sb2_orbital_state.seqOf(id) return tonumber(tostring(id):match("^oe_(%d+)$")) end

-- Public API (stable): id udalosti v poradi vzniku; filter(ev) volitelny
function sb2_orbital_state.ids(state, filter)
  local out = {}
  for id, ev in pairs(state.events) do
    if filter == nil or filter(ev) then out[#out + 1] = id end
  end
  table.sort(out, function(a, b) return sb2_orbital_state.seqOf(a) < sb2_orbital_state.seqOf(b) end)
  return out
end

local function _num(v) return type(v) == "number" and v == v end

-- Public API (stable): vyhodi chybu s popisom pri zlom tvare
function sb2_orbital_state.validate(state)
  local R = sb2_util.require
  R(type(state) == "table", "orbital state is not a table")
  R(state.schema_version == sb2_orbital_state.SCHEMA_VERSION, "orbital state schema_version "
    .. tostring(state.schema_version) .. " is not " .. sb2_orbital_state.SCHEMA_VERSION)
  R(_num(state.seq), "orbital state: seq must be a number")
  for _, name in ipairs(TABLES) do R(type(state[name]) == "table", "orbital state has no '" .. name .. "' table") end
  for id, e in pairs(state.events) do
    local where = "orbital state: event '" .. tostring(id) .. "' "
    local n = sb2_orbital_state.seqOf(id)
    R(n ~= nil and n <= state.seq and type(e) == "table" and e.id == id, where .. "has a bad id")
    R(type(e.kind) == "string" and type(e.system_key) == "string" and type(e.uuid) == "string", where .. "is malformed")
    R(sb2_orbital_state.OPEN[e.state] == true or sb2_orbital_state.CLOSED[e.state] == true,
      where .. "has unknown state '" .. tostring(e.state) .. "'")
    R(_num(e.created_day) and _num(e.due_day) and _num(e.created_clock) and _num(e.due_clock) and _num(e.join_close_clock),
      where .. "has bad times")
    R(type(e.content) == "table" and type(e.cause) == "table" and type(e.cause.t) == "string", where .. "has no content or cause")
  end
  return true
end

-- Public API (stable)
-- Orezanie: najviac limits.keep_closed uzavretych a state_max_bytes; otvorene sa nikdy nemazu.
-- Vrati velkost v B a pocet zahodenych.
function sb2_orbital_state.trim(state, cfg)
  local closed = sb2_orbital_state.ids(state, function(e) return sb2_orbital_state.CLOSED[e.state] == true end)
  local dropped = 0
  local function drop()
    state.events[table.remove(closed, 1)] = nil
    dropped = dropped + 1
  end
  while #closed > cfg.limits.keep_closed do drop() end
  local size = sb2_storage.estimateJsonSize(state)
  while size > cfg.limits.state_max_bytes and #closed > 0 do
    drop()
    size = sb2_storage.estimateJsonSize(state)
  end
  while #state.blackbox_done > cfg.limits.keep_closed do table.remove(state.blackbox_done, 1) end
  return sb2_storage.estimateJsonSize(state), dropped
end

_G["sb2_orbital_state"] = sb2_orbital_state
return sb2_orbital_state
