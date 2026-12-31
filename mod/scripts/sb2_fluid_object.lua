-- mod/scripts/sb2_fluid_object.lua
-- Spolocny zaklad serverovych skriptov sb2 kvapalinovych objektov: kontrola enginu, config, panel.
-- Used by: objects/sb2_fluid/sb2_fluid_tank|port|outlet|valve.lua
-- Performance: init jednorazovo
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_config = sb2_load("sb2_config")
local sb2_fu_check = sb2_load("sb2_fu_check")
local sb2_fluid_view = sb2_load("sb2_fluid_view")
local sb2_machine = sb2_load("sb2_machine")

local sb2_fluid_object = {}

-- Public API (stable)
-- Vrati { view, online, off_key } a zaregistruje panelove spravy. opts = { title, lines(info), action, buttons() }.
function sb2_fluid_object.init(opts)
  sb2_fu_check.assertPresent() -- tvrda zavislost na FU
  local self_ = { view = sb2_fluid_view.prepare(sb2_config.load(sb2_fluid_view.CONFIG_PATH)) }
  local has_api = type(fluidGrid) == "table" and type(fluidGrid.available) == "function"
  self_.online, self_.off_key = sb2_fluid_view.featureStatus(has_api, has_api and fluidGrid.available() or false)
  if not self_.online then sb2_machine.log(opts.title .. " inactive: " .. self_.off_key, "warn") end
  sb2_machine.serve(function()
    if not self_.online then
      return { ok = false, title = opts.title, lines = { { key = self_.off_key, color = "orange" } } }
    end
    local lines = sb2_fluid_view.networkLines(self_.view, fluidGrid.networkInfo())
    if opts.lines ~= nil then opts.lines(lines) end
    return { ok = true, title = opts.title, lines = lines, buttons = opts.buttons and opts.buttons() or nil }
  end, function(id)
    if self_.online and opts.action ~= nil then opts.action(id) end
  end)
  return self_
end

_G["sb2_fluid_object"] = sb2_fluid_object
return sb2_fluid_object
