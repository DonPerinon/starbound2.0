-- mod/scripts/sb2_tf_events.lua
-- `terraform.*` entries of the Galaxy Event Log (docs/terraforming.md 10.4): validation of the report a
-- terraforming core sends to the universe host and the draft for sb2_event_log.
-- Used by: sb2_event_emit, sb2_terraform_core.lua
-- Performance: cold path
-- Lua 5.1 only.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_station = sb2_load("sb2_station")
local sb2_boss_registry = sb2_load("sb2_boss_registry")

local sb2_tf_events = {}

-- kind -> extra string fields it needs
sb2_tf_events.KINDS = { started = {}, hazard_eased = { "from", "to" }, hazard_gone = { "from" }, air = {},
  habitable = {}, stalled = {}, completed = {}, reverted = {}, external_change = {} }

local function text(v) return type(v) == "string" and #v >= 1 and #v <= 64 end

-- Public API (stable)
-- report = { v = 1, kind, world_id, planet, from?, to? }; arrives over a universe message (untrusted)
function sb2_tf_events.check(report)
  if type(report) ~= "table" or report.v ~= 1 then return false, "report must be a table with v = 1" end
  local fields = sb2_tf_events.KINDS[report.kind]
  if fields == nil then return false, "unknown kind" end
  if type(report.world_id) ~= "string" or #report.world_id < 1 or #report.world_id > 128 then
    return false, "world_id"
  end
  if not text(report.planet) then return false, "planet" end
  for i = 1, #fields do
    if not text(report[fields[i]]) then return false, fields[i] end
  end
  return true
end

-- Public API (stable)
function sb2_tf_events.buildDraft(report, day)
  local coords = sb2_boss_registry.worldSystem(report.world_id)
  local p = { planet = report.planet }
  local fields = sb2_tf_events.KINDS[report.kind]
  for i = 1, #fields do p[fields[i]] = report[fields[i]] end
  return { t = "terraform." .. report.kind, d = day, p = p,
    sub = coords and { "sys:" .. sb2_station.systemKey(coords) } or {} }
end

_G["sb2_tf_events"] = sb2_tf_events
return sb2_tf_events
