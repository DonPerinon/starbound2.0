-- mod/scripts/sb2_tf_admin.lua
-- `/sb2 tf status|day|revert` (admin), executed in the world context of the player's planet. `day` needs
-- the loaded core; `revert` works even when the core is gone (from the world property).
-- Used by: sb2_world_diag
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

local sb2_tf_project = sb2_load("sb2_tf_project")
local sb2_tf_engine = sb2_load("sb2_tf_engine")

local sb2_tf_admin = {}

-- Internal: the loaded core object of the running project, or nil
local function coreEntity(world, active)
  if type(active) ~= "table" or type(active.pos) ~= "table" then return nil end
  local id = world.objectAt(active.pos)
  if id == nil or world.entityName(id) ~= "sb2_terraform_core" then return nil end
  return id
end

-- Public API (stable)
-- env = { world = world }. Returns the reply text.
function sb2_tf_admin.run(env, action, T)
  local world = env.world
  local state, why = sb2_tf_project.load(world.getProperty(sb2_tf_project.PROPERTY))
  if state == nil then
    sb.logError("%s", "[SB2_TF] " .. why)
    return T("tf.core.broken")
  end
  if state.project == nil and state.env_original == nil then return T("diag.tf.nothing") end
  local p = state.project
  if action == "status" then
    if p == nil then return T("tf.core.modified") end
    local function n(v) return tostring(math.floor(v * 10 + 0.5) / 10) end
    return T("diag.tf.status", T("tf.core.status." .. p.status), tostring(p.day_seq), n(p.vector.atm),
      n(p.vector.temp), n(p.vector.haz))
  end
  local core = coreEntity(world, world.getProperty(sb2_tf_project.ACTIVE_PROPERTY))
  if action == "day" then
    if core == nil then return T("diag.tf.noCore") end
    local reply = world.callScriptedEntity(core, "sb2_tfAdmin", "day")
    if reply == true then return T("diag.tf.done") end
    return T(type(reply) == "string" and reply or "tf.core.error.internal")
  end
  if core ~= nil then
    local reply = world.callScriptedEntity(core, "sb2_tfAdmin", "revert")
    if reply == true then return T("diag.tf.reverted") end
    return T(type(reply) == "string" and reply or "tf.core.error.internal")
  end
  local params, reason = sb2_tf_engine.check(world)
  if reason then return T(reason) end
  local world_type = type(world.type) == "function" and world.type() or nil
  -- another planet type: never apply the old original, only drop the engine snapshot and our record
  local stale = sb2_tf_project.originalStale(state, world_type, params.original ~= nil)
  local ok, errors = sb2_tf_engine.revert(world, not stale and state.env_original or nil)
  if not ok then
    sb.logError("%s", "[SB2_TF] revert: " .. table.concat(errors, "; "))
    if not stale then return T("tf.core.error.revert") end
  end
  world.setProperty(sb2_tf_project.PROPERTY, { v = sb2_tf_project.VERSION })
  world.setProperty(sb2_tf_project.ACTIVE_PROPERTY, { v = 1, run = false })
  return T(stale and "tf.core.error.typeChanged" or "diag.tf.reverted")
end

_G["sb2_tf_admin"] = sb2_tf_admin
return sb2_tf_admin
