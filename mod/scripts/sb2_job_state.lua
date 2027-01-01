-- mod/scripts/sb2_job_state.lua
-- Universe stav zakaziek `sb2_job_state` (docs/quests-bosses-arenas.md 9.2, schema 1): zakazky zdroja `job`,
-- cooldowny, denny strop odmien a dedupe reportov. Cisty modul nad tabulkami; zapisuje ho iba universe host.
-- Fail-closed: neznama schema alebo zly tvar = chyba pri validate, volajuci stav neprepise.
-- Used by: sb2_job_host, sb2_job_board, testy
-- Performance: cold path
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

local sb2_job_state = {}

sb2_job_state.SCHEMA_VERSION = 1
sb2_job_state.KEY = "sb2_job_state"
sb2_job_state.RESOLVED_RING = 128
local STATUS = { open = true, accepted = true, resolved = true, expired = true, void = true }

-- Public API (stable)
function sb2_job_state.new()
  return { schema_version = sb2_job_state.SCHEMA_VERSION, next_seq = 1, jobs = {}, cooldowns = {},
    rewarded = { day = -1, by_player = {} }, resolved_ring = {},
    stats = { posted = 0, resolved = 0, expired = 0, void = 0 }, migration_history = {} }
end

-- Public API (stable): chyba = error (volajuci zakazky vypne a stav neprepise)
function sb2_job_state.validate(state)
  local R = sb2_util.require
  R(type(state) == "table", "job state is not a table")
  R(state.schema_version == sb2_job_state.SCHEMA_VERSION,
    "job state schema_version " .. tostring(state.schema_version) .. " is not " .. sb2_job_state.SCHEMA_VERSION)
  for _, name in ipairs({ "jobs", "cooldowns", "rewarded", "resolved_ring", "stats" }) do
    R(type(state[name]) == "table", "job state has no '" .. name .. "' table")
  end
  R(type(state.rewarded.by_player) == "table" and type(state.rewarded.day) == "number", "job state: rewarded is malformed")
  R(type(state.next_seq) == "number" and state.next_seq >= 1, "job state: next_seq invalid")
  for id, j in pairs(state.jobs) do
    R(type(j) == "table" and j.id == id and type(j.kind) == "string" and type(j.sig) == "string" and STATUS[j.status]
      and type(j.station_id) == "string" and type(j.expires_day) == "number" and type(j.reward_px) == "number",
      "job state: job '" .. tostring(id) .. "' is malformed")
  end
  return true
end

-- Public API (stable): zakazka este bezi (da sa splnit)
function sb2_job_state.isLive(j) return j.status == "open" or j.status == "accepted" end

-- Public API (stable): id zakaziek zoradene podla poradia vzniku
function sb2_job_state.ids(state)
  local ids = sb2_util.sortedKeys(state.jobs)
  table.sort(ids, function(a, b)
    if #a ~= #b then return #a < #b end
    return a < b
  end)
  return ids
end

-- Public API (stable): zapise report do kruhu dedupe
function sb2_job_state.markResolved(state, report_id, px)
  state.resolved_ring[#state.resolved_ring + 1] = { id = report_id, px = px }
  while #state.resolved_ring > sb2_job_state.RESOLVED_RING do table.remove(state.resolved_ring, 1) end
end

-- Public API (stable): zaznam reportu alebo nil
function sb2_job_state.findReport(state, report_id)
  for i = #state.resolved_ring, 1, -1 do
    if state.resolved_ring[i].id == report_id then return state.resolved_ring[i] end
  end
  return nil
end

-- Public API (stable)
-- Upratanie: uzavrete po retencii; nad stropom velkosti aj najstarsie uzavrete. Vrati velkost.
function sb2_job_state.trim(state, day, cfg)
  local closed = {}
  for _, id in ipairs(sb2_job_state.ids(state)) do
    local j = state.jobs[id]
    if not sb2_job_state.isLive(j) then
      if day - (j.closed_day or day) >= cfg.limits.closed_retention_days then state.jobs[id] = nil
      else closed[#closed + 1] = id end
    end
  end
  local size = sb2_storage.estimateJsonSize(state)
  local i = 1
  while size > cfg.limits.state_max_bytes and closed[i] ~= nil do
    state.jobs[closed[i]] = nil
    i = i + 1
    size = sb2_storage.estimateJsonSize(state)
  end
  return size
end

_G["sb2_job_state"] = sb2_job_state
return sb2_job_state
