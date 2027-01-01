-- mod/scripts/sb2_assault_state.lua
-- Universe stav utoku na stanicu `sb2_assault_state` (docs/station-assault.md 8.2): novy stav, validacia,
-- migracia (zatial iba schema 1) a orezanie pod strop (historia a u_log, nikdy aktivny utok ani okupacie).
-- Used by: sb2_assault_host, testy
-- Performance: validacia O(okupacie + historia)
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

local sb2_assault_state = {}

sb2_assault_state.SCHEMA_VERSION = 1
sb2_assault_state.KEY = "sb2_assault_state"
sb2_assault_state.BACKUP_PREFIX = "sb2_assault_state_bak_v"
sb2_assault_state.STATES = { preparing = true, countdown = true, running = true }
sb2_assault_state.FINAL = { resolved_live = true, resolved_abstract = true, retreated = true, expired = true, aborted = true }

local TABLES = { "occupations", "cooldowns", "emboldened", "fear", "history", "results_seen", "pending_external",
  "op_ring", "migration_history", "fields", "pending_reactions" }

-- Public API (stable)
function sb2_assault_state.new()
  return { schema_version = sb2_assault_state.SCHEMA_VERSION, active = nil, next_seq = 1,
    occupations = {}, cooldowns = { stations = {}, factions = {}, galaxy_next_day = 0 }, emboldened = {}, fear = {},
    history = {}, results_seen = {}, pending_external = {}, op_ring = {}, migration_history = {}, fields = {},
    pending_reactions = {}, pending_prices = {}, pending_charges = {}, restore_pending = {} }
end

-- Public API (stable): kluc zalohy pred migraciou zo schemy `from`
function sb2_assault_state.backupKey(from) return sb2_assault_state.BACKUP_PREFIX .. tostring(from) end

-- Public API (stable)
function sb2_assault_state.needsMigration(state)
  return type(state) == "table" and type(state.schema_version) == "number"
    and state.schema_version < sb2_assault_state.SCHEMA_VERSION
end

-- Public API (stable)
-- Migracia starsej schemy (schema 1 je prva; stav bez schema_version sa odmietne vo validate). Volajuci zalohuje.
function sb2_assault_state.migrate(state)
  return state
end

local function _num(v) return type(v) == "number" and v == v end

-- Public API (stable): vyhodi chybu s popisom pri zlom tvare (fail-closed)
function sb2_assault_state.validate(state)
  local R = sb2_util.require
  R(type(state) == "table", "assault state is not a table")
  R(state.schema_version == sb2_assault_state.SCHEMA_VERSION, "assault state schema_version "
    .. tostring(state.schema_version) .. " is not " .. sb2_assault_state.SCHEMA_VERSION)
  for _, name in ipairs(TABLES) do R(type(state[name]) == "table", "assault state has no '" .. name .. "' table") end
  R(_num(state.next_seq), "assault state: next_seq must be a number")
  local cd = state.cooldowns
  R(type(cd.stations) == "table" and type(cd.factions) == "table" and _num(cd.galaxy_next_day),
    "assault state: cooldowns malformed")
  local a = state.active
  if a ~= nil then
    R(type(a) == "table" and type(a.id) == "string" and type(a.station_id) == "string" and type(a.faction) == "string",
      "assault state: active record malformed")
    R(sb2_assault_state.STATES[a.state] == true, "assault state: active state '" .. tostring(a.state) .. "' unknown")
    R(type(a.spec) == "table" and _num(a.spec.d) and _num(a.spec.waves) and _num(a.spec.hold_s),
      "assault state: active spec malformed")
    R(type(a.progress) == "table" and _num(a.progress.hold) and type(a.checkins) == "table",
      "assault state: active progress malformed")
  end
  for sid, o in pairs(state.occupations) do
    R(type(sid) == "string" and type(o) == "table" and _num(o.since) and _num(o.u) and _num(o.garrison)
      and type(o.from_faction) == "string" and type(o.u_log) == "table",
      "assault state: occupation '" .. tostring(sid) .. "' malformed")
  end
  for i = 1, #state.history do
    local h = state.history[i]
    R(type(h) == "table" and type(h.id) == "string" and type(h.result) == "string", "assault state: history #" .. i .. " malformed")
  end
  for i = 1, #state.pending_external do
    local e = state.pending_external[i]
    R(type(e) == "table" and type(e.id) == "string" and type(e.deltas) == "table",
      "assault state: pending_external #" .. i .. " malformed")
  end
  return true
end

-- Public API (stable)
-- Orezanie pod strop 8.8: historia a u_log (nikdy okupacie ani aktivny utok), kruhy. Vrati velkost v B.
function sb2_assault_state.trim(state, cfg)
  local l = cfg.limits
  while #state.history > l.history do table.remove(state.history, 1) end
  while #state.results_seen > l.results_seen do table.remove(state.results_seen, 1) end
  while #state.op_ring > l.op_ring do table.remove(state.op_ring, 1) end
  for _, o in pairs(state.occupations) do
    while #o.u_log > l.u_log_days do table.remove(o.u_log, 1) end
  end
  local size = sb2_storage.estimateJsonSize(state)
  while size > l.state_max_bytes and #state.history > 0 do
    table.remove(state.history, 1)
    size = sb2_storage.estimateJsonSize(state)
  end
  if size > l.state_max_bytes then
    for _, o in pairs(state.occupations) do
      while #o.u_log > 1 do table.remove(o.u_log, 1) end
    end
    size = sb2_storage.estimateJsonSize(state)
  end
  return size
end

_G["sb2_assault_state"] = sb2_assault_state
return sb2_assault_state
