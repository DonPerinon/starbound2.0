-- mod/scripts/sb2_machine.lua
-- Spolocny serverovy lepic sb2 strojov so stavovym panelom (kvapaliny, silove pole): log a dve
-- entity spravy, na ktore sa pyta objects/sb2_fluid/sb2_machine_pane.lua.
-- Used by: objects/sb2_fluid/*.lua, objects/sb2_field/*.lua
-- Performance: cold path (iba pri otvorenom paneli)
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local sb2_machine = {}

-- Public API (stable)
function sb2_machine.log(msg, level)
  local text = (("[SB2_MACHINE] " .. tostring(msg)):gsub("%%", "%%%%"))
  if level == "error" then sb.logError(text) elseif level == "warn" then sb.logWarn(text) else sb.logInfo(text) end
end

-- Public API (stable)
-- model() -> { ok, title, lines, buttons = { {id, key} } }; action(id) zmeni stav (moze byt nil).
-- Chyba handlera sa vrati panelu a zaloguje, objekt nezhodi.
function sb2_machine.serve(model, action)
  local function guarded(name, fn)
    message.setHandler(name, function(_, _, ...)
      local ok, result = pcall(fn, ...)
      if ok then return result end
      sb2_machine.log(name .. " failed: " .. tostring(result), "error")
      return { ok = false, lines = { { key = "machine.error.internal", color = "red" } } }
    end)
  end
  guarded("sb2_machine.get", model)
  guarded("sb2_machine.action", function(id)
    if action ~= nil then action(id) end
    return model()
  end)
end

_G["sb2_machine"] = sb2_machine
return sb2_machine
