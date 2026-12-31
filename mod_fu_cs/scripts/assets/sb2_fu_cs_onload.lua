-- mod_fu_cs/scripts/assets/sb2_fu_cs_onload.lua
-- OpenStarbound postLoad script: applies the Czech strings from the generated data files
-- /sb2_fu_cs_strings/translations*.json (build_patches.py --mode table) to the loaded assets.
-- Used by: _metadata scripts.postLoad (OpenStarbound only; vanilla never runs it and uses
--          the generated .patch files instead, see docs/fu-translation-cs.md section 9)
-- Performance: one-time at asset load; no per-entry logging, one summary line at the end.
--
-- Only `assets` and `sb` exist here (no `root`). Rows are {json pointer, english, czech}.
-- A row is applied only when the target still exists AND still equals the English source:
-- another mod that changed the text keeps its version, a missing target is skipped, and
-- nothing here can abort the load (every asset runs under pcall).
--
-- Language (OpenStarbound fork option, docs/fu-translation-cs.md 9.2): the configuration key
-- "sb2Language" in starbound.config picks what is applied. Unset = "cs" (the old behaviour),
-- "en" = nothing is applied and the Czech UI strings of the copied FU Lua files are emptied,
-- so they show their English fallbacks; any other value = warning in the log, same as "en".
-- Assets load once, so a change needs a game restart. The patch build ignores the setting.
-- On an engine whose options menu supports "scriptPaneButtons", a button that opens the
-- language pane (/interface/sb2_fu_cs_language/) is added to the options menu.
--
-- Why erase + add: assets.json() returns the asset with every mod patch already applied,
-- but the engine keeps the old patch list on the asset path, so a plain assets.add would
-- apply those patches a second time on top of our copy. assets.erase drops the old entry
-- (and its patch list) first; the added copy replaces it.

local TABLE_PREFIX = "/sb2_fu_cs_strings/translations"
local TABLE_SUFFIX = ".json"

local LANGUAGE_KEY = "sb2Language"
local DEFAULT_LANGUAGE = "cs"
local KNOWN_LANGUAGES = { cs = true, en = true }
-- string tables read by the copied FU Lua files through sb2_fu_cs_t(key, englishFallback)
local UI_STRING_CONFIGS = { "/sb2_fu_cs_strings/ui.config", "/zb/researchTree/sb2_fu_cs_strings.config" }
local OPTIONS_MENU = "/interface/optionsmenu/optionsmenu.config"
local LANGUAGE_PANE = "/interface/sb2_fu_cs_language/sb2_fu_cs_language.config"
local LANGUAGE_BUTTON = "sb2FuCsLanguage"
local BUTTON_CAPTIONS = { cs = "Jazyk", en = "Language" }

-- "/a~1b/0" -> {"a/b", "0"}; an empty token ("//") is a real empty key
local function splitPointer(pointer)
  if pointer:sub(1, 1) ~= "/" then return nil end
  local tokens = {}
  for tok in (pointer:sub(2) .. "/"):gmatch("([^/]*)/") do
    tokens[#tokens + 1] = (tok:gsub("~1", "/"):gsub("~0", "~"))
  end
  return tokens
end

-- Child of an object (string key) or array (0-based token -> 1-based Lua index).
-- JSON objects only have string keys and arrays only integer keys, so there is no clash.
local function childKey(node, token)
  if type(node) ~= "table" then return nil end
  if node[token] ~= nil then return token end
  if token:match("^%d+$") and node[tonumber(token) + 1] ~= nil then return tonumber(token) + 1 end
  return nil
end

-- Returns "applied", "changed" (English no longer matches) or "missing" (target gone).
local function applyRow(root, row)
  local tokens = splitPointer(row[1])
  if not tokens then return "missing" end
  local node = root
  for i = 1, #tokens - 1 do
    local key = childKey(node, tokens[i])
    if key == nil then return "missing" end
    node = node[key]
  end
  local key = childKey(node, tokens[#tokens])
  if key == nil then return "missing" end
  if node[key] ~= row[2] then return "changed" end
  node[key] = row[3]
  return "applied"
end

-- Returns the configured language ("cs" or "en"), or nil plus the raw value when it is unknown.
-- An unset key (nil) or an engine without assets.getConfiguration means the default.
local function readLanguage(assets)
  if type(assets.getConfiguration) ~= "function" then return DEFAULT_LANGUAGE end
  local ok, value = pcall(assets.getConfiguration, LANGUAGE_KEY)
  if not ok or value == nil then return DEFAULT_LANGUAGE end
  if type(value) == "string" and KNOWN_LANGUAGES[value] then return value end
  return nil, value
end

-- English: replace the Czech UI string tables with "{}" so every lookup falls back to English.
local function emptyUiStrings(assets, pending, stats)
  for _, path in ipairs(UI_STRING_CONFIGS) do
    if assets.exists(path) then
      pending[path] = "{}"
      stats.uiEmptied = stats.uiEmptied + 1
    end
  end
end

-- Adds the language button to the options menu, only if the engine's options menu declares
-- "scriptPaneButtons" (our fork); elsewhere a button with an unknown callback would break the menu.
local function addLanguageButton(assets, pending, language)
  local menu = pending[OPTIONS_MENU]
  if menu == nil then
    if not assets.exists(OPTIONS_MENU) then return false end
    menu = assets.json(OPTIONS_MENU)
  end
  if type(menu) ~= "table" or type(menu.scriptPaneButtons) ~= "table" or type(menu.paneLayout) ~= "table" then
    return false
  end
  menu.scriptPaneButtons[LANGUAGE_BUTTON] = LANGUAGE_PANE
  menu.paneLayout[LANGUAGE_BUTTON] = {
    type = "button",
    position = { 140, 48 },
    caption = BUTTON_CAPTIONS[language] or BUTTON_CAPTIONS.en,
    base = "/interface/optionsmenu/tricontrolsbutton.png", -- sb2-compat-ignore: OpenStarbound engine asset (assets/opensb)
    hover = "/interface/optionsmenu/tricontrolsbuttonhover.png", -- sb2-compat-ignore: OpenStarbound engine asset
  }
  pending[OPTIONS_MENU] = menu
  return true
end

local function applyTables(assets, sb, files, pending, stats)
  for _, file in ipairs(files) do
    local ok, data = pcall(assets.json, file)
    if not ok or type(data) ~= "table" or data.schema_version ~= 1 or type(data.assets) ~= "table" then
      stats.failed = stats.failed + 1
      sb.logError("%s", "[SB2_FU_CS] onLoad: unreadable or unsupported data file " .. tostring(file))
    else
      for path, rows in pairs(data.assets) do
        if not assets.exists(path) then
          stats.noAsset = stats.noAsset + 1
        else
          local jok, doc = pcall(assets.json, path)
          if not jok or type(doc) ~= "table" then
            stats.failed = stats.failed + 1
          else
            local applied = 0
            for _, row in ipairs(rows) do
              local rok, result = pcall(applyRow, doc, row)
              if not rok then result = "missing" end
              if result == "applied" then
                applied = applied + 1
                stats.applied = stats.applied + 1
              elseif result == "changed" then
                stats.changed = stats.changed + 1
              else
                stats.missing = stats.missing + 1
              end
            end
            if applied > 0 then
              stats.assets = stats.assets + 1
              pending[path] = doc
            end
          end
        end
      end
    end
  end
end

local function run(assets, sb)
  local stats = { assets = 0, applied = 0, changed = 0, missing = 0, noAsset = 0, failed = 0,
                  uiEmptied = 0, language = nil, button = false }
  local files = assets.scan(TABLE_PREFIX, TABLE_SUFFIX)
  if #files == 0 then
    sb.logInfo("%s", "[SB2_FU_CS] onLoad: no translations*.json (patch build); nothing to do, " .. LANGUAGE_KEY .. " is ignored")
    return stats
  end
  local language, raw = readLanguage(assets)
  if language == nil then
    sb.logWarn("%s", string.format("[SB2_FU_CS] onLoad: unknown %s value %s in starbound.config (expected \"cs\" or \"en\"); Czech is NOT applied",
      LANGUAGE_KEY, sb.printJson and sb.printJson(raw) or tostring(raw)))
    language = "en"
    stats.language = "unknown"
  else
    stats.language = language
  end
  -- path -> new content. Written only at the end: after assets.erase the old asset is gone for
  -- this script (assets.json fails), and assets.add only lands when the script has finished.
  local pending = {}
  if language == "cs" then
    applyTables(assets, sb, files, pending, stats)
  else
    emptyUiStrings(assets, pending, stats)
  end
  local bok, added = pcall(addLanguageButton, assets, pending, language)
  if not bok then
    sb.logError("%s", "[SB2_FU_CS] onLoad: options menu language button failed: " .. tostring(added))
    added = false
  end
  stats.button = added == true
  for path, content in pairs(pending) do
    assets.erase(path)
    assets.add(path, content)
  end
  sb.logInfo("%s", string.format(
    "[SB2_FU_CS] onLoad: %d assets, %d strings applied, %d skipped (english changed), %d skipped (target missing), %d assets not found, %d failed; language %s (%s), %d UI string tables emptied, options button %s",
    stats.assets, stats.applied, stats.changed, stats.missing, stats.noAsset, stats.failed,
    stats.language, LANGUAGE_KEY, stats.uiEmptied, stats.button and "yes" or "no"))
  return stats
end

-- Test hook: a unit test sets SB2_FU_CS_TEST and gets run() back instead of executing it.
if SB2_FU_CS_TEST then return run end
local ok, err = pcall(run, assets, sb)
if not ok then sb.logError("%s", "[SB2_FU_CS] onLoad aborted: " .. tostring(err)) end
