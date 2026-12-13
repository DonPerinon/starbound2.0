-- mod_fu_cs/interface/sb2_fu_cs_language/sb2_fu_cs_language.lua
-- Language pane (internal): shows the configured translation language and stores a new one.
-- Opened from the options menu (fork "scriptPaneButtons", button added by sb2_fu_cs_onload.lua).
-- Environment: root, sb, widget, pane, config (no player: also opens on the title screen).
-- The value is read once by /scripts/assets/sb2_fu_cs_onload.lua at asset load, so the new
-- language only applies after a game restart; the pane says so.

local texts = {}
local key = "sb2Language"
local defaultLanguage = "cs"

local function describe(value)
  local names = texts.names or {}
  if value == nil then
    return tostring(names[defaultLanguage]) .. " (" .. tostring(texts.default) .. ")"
  end
  if type(value) == "string" and names[value] then return names[value] end
  return tostring(texts.unknown) .. " " .. sb.printJson(value)
end

local function refresh()
  widget.setText("currentLabel", tostring(texts.selected) .. " ^yellow;" .. describe(root.getConfiguration(key)) .. "^reset;")
end

function init()
  texts = config.getParameter("texts", {})
  key = config.getParameter("configKey", key)
  defaultLanguage = config.getParameter("defaultLanguage", defaultLanguage)
  refresh()
  widget.setText("noteLabel", tostring(texts.note))
end

-- widget callback (scriptWidgetCallbacks): data is the language code of the button
function selectLanguage(_, language)
  if type(language) ~= "string" then return end
  root.setConfiguration(key, language)
  refresh()
  widget.setText("noteLabel", tostring(texts.saved))
end
