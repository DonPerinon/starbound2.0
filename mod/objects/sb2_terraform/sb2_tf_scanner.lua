-- objects/sb2_terraform/sb2_tf_scanner.lua
-- Server script of the planet scanner (docs/terraforming.md T0). The pane asks for a reading of this
-- world; nothing is ever changed.
-- Used by: sb2_tf_scanner.object; sb2_tf_scanner_pane.lua (world.sendEntityMessage)
-- Performance: no update loop; one reading per request
-- Lua 5.1 only.

require("/scripts/sb2_util.lua")
require("/scripts/sb2_config.lua")
require("/scripts/sb2_fu_check.lua")
require("/scripts/sb2_terraform_world.lua")

local function log(msg)
  sb.logError((("[SB2_TF] " .. msg):gsub("%%", "%%%%")))
end

function init()
  sb2_fu_check.assertPresent() -- hard dependency on FU
  object.setInteractive(true)
  message.setHandler("sb2_tf.survey", function()
    local ok, result = pcall(sb2_terraform_world.read,
      { world = world, celestial = celestial, position = object.position() })
    if not ok then
      log("survey failed: " .. tostring(result))
      return { ok = false, reason = "tf.error.internal" }
    end
    for i = 1, #result.errors do log("survey: " .. result.errors[i]) end
    return { ok = true, reading = result }
  end)
end
