-- mod/scripts/sb2_i18n.lua
-- Jazykova vrstva: texty UI su v jazykovych balikoch /configs/lang/<lang>.config,
-- kod pracuje iba s klucmi ("market.loading"). Novy jazyk = novy JSON, ziadna Lua.
-- Fallback: vybrany jazyk -> default jazyk -> surovy kluc (chybajuci preklad je
-- vidiet, nie je ticho prekryty). Vyber jazyka: explicitny -> player property
-- (ak je player API) -> SB2_TEST_LANGUAGE (testy) -> default z sb2_i18n.config.
-- Used by: objects/sb2_market/sb2_market_pane.lua, buduce UI
-- Performance: cold path (init panelu); t() je lookup v tabulke
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

-- Internal: nacita zavislost v Starbounde (asset cesta, modul sa registruje ako
-- global) aj v standalone Lua (package.path, modul vracia tabulku).
local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_util = sb2_load("sb2_util")
local sb2_config = sb2_load("sb2_config")

local sb2_i18n = {}

local I18N_CONFIG = "/configs/sb2_i18n.config"

local current_language = nil
local packs = {}          -- lang -> strings table
local warned = {}         -- kluc -> true (warn iba raz)

local function warn(msg)
  if type(sb) == "table" and sb.logWarn then
    sb.logWarn((("[SB2_I18N] " .. msg):gsub("%%", "%%%%")))
  end
end

-- Internal
local function settings()
  return sb2_config.load(I18N_CONFIG)
end

-- Internal: nacita balik pre jazyk (cache), validuje schemu.
local function loadPack(lang)
  if packs[lang] then return packs[lang] end
  local path = string.format(settings().pack_path, lang)
  local pack = sb2_config.load(path)
  sb2_util.require(pack.language == lang, "language pack " .. path .. " has language='" .. tostring(pack.language) .. "', expected '" .. lang .. "'")
  sb2_util.require(type(pack.strings) == "table", "language pack " .. path .. " has no 'strings' table")
  packs[lang] = pack.strings
  return pack.strings
end

-- Public API (stable)
-- Zoznam dostupnych jazykov v poradi z configu.
function sb2_i18n.languages()
  return settings().languages
end

-- Public API (stable)
function sb2_i18n.isSupported(lang)
  local list = settings().languages
  for i = 1, #list do
    if list[i] == lang then return true end
  end
  return false
end

-- Public API (stable)
-- Urci jazyk: explicit -> player property -> SB2_TEST_LANGUAGE -> default.
-- Nepodporovany jazyk sa ignoruje (s warningom), nikdy nevrati neplatny jazyk.
function sb2_i18n.resolveLanguage(explicit)
  local cfg = settings()
  local candidates = { explicit }
  if type(player) == "table" and player.getProperty then
    local ok, value = pcall(player.getProperty, cfg.player_property)
    if ok then candidates[#candidates + 1] = value end
  end
  candidates[#candidates + 1] = SB2_TEST_LANGUAGE
  for i = 1, #candidates do
    local lang = candidates[i]
    if type(lang) == "string" and lang ~= "" then
      if sb2_i18n.isSupported(lang) then return lang end
      warn("unsupported language '" .. lang .. "', falling back to " .. cfg.default_language)
    end
  end
  return cfg.default_language
end

-- Public API (stable)
-- Nastavi aktivny jazyk (a nacita balik). Vracia pouzity jazyk.
function sb2_i18n.load(lang)
  lang = sb2_i18n.resolveLanguage(lang)
  loadPack(lang)
  loadPack(settings().default_language)
  current_language = lang
  return lang
end

-- Public API (stable)
function sb2_i18n.getLanguage()
  if current_language == nil then sb2_i18n.load(nil) end
  return current_language
end

-- Public API (stable)
-- Ulozi vybrany jazyk do player property (ak je player API) a aktivuje ho.
function sb2_i18n.setLanguage(lang)
  sb2_util.require(sb2_i18n.isSupported(lang), "setLanguage: unsupported language " .. tostring(lang))
  if type(player) == "table" and player.setProperty then
    pcall(player.setProperty, settings().player_property, lang)
  end
  return sb2_i18n.load(lang)
end

-- Public API (stable)
-- Dalsi jazyk v poradi (pre prepinacie tlacidlo), cyklicky.
function sb2_i18n.nextLanguage()
  local list = settings().languages
  local current = sb2_i18n.getLanguage()
  for i = 1, #list do
    if list[i] == current then
      return list[(i % #list) + 1]
    end
  end
  return list[1]
end

-- Public API (stable)
-- Nazov jazyka pre UI (pole "name" v baliku), fallback kod jazyka.
function sb2_i18n.languageName(lang)
  lang = lang or sb2_i18n.getLanguage()
  local path = string.format(settings().pack_path, lang)
  local ok, pack = pcall(sb2_config.load, path)
  if ok and type(pack.name) == "string" then return pack.name end
  return lang
end

-- Public API (stable)
-- Preklad kluca; s argumentmi sa aplikuje string.format. Chybajuci kluc vrati
-- preklad z default jazyka, inak samotny kluc (+ warn raz).
function sb2_i18n.t(key, ...)
  local lang = sb2_i18n.getLanguage()
  local text = packs[lang][key]
  if text == nil then
    text = packs[settings().default_language][key]
    if text == nil then
      if not warned[key] then
        warned[key] = true
        warn("missing translation key '" .. key .. "' (" .. lang .. ")")
      end
      text = key
    end
  end
  if select("#", ...) > 0 then
    return string.format(text, ...)
  end
  return text
end

-- Public API (stable)
-- Plural podla poctu: kluc <base>.one|few|many, {n} v texte sa nahradi cislom.
-- sk/cs: 1 = one, 2-4 = few, inak many (aj 0, 21, 22); ostatne jazyky: 1 = one, inak many.
function sb2_i18n.plural(key_base, n)
  sb2_util.require(type(n) == "number", "plural: count must be a number")
  local lang = sb2_i18n.getLanguage()
  local form = "many"
  if n == 1 then form = "one"
  elseif (lang == "sk" or lang == "cs") and (n == 2 or n == 3 or n == 4) then form = "few" end
  return (sb2_i18n.t(key_base .. "." .. form):gsub("{n}", tostring(n)))
end

-- Public API (stable)
-- Vsetky kluce s prefixom "prefix." ako tabulka suffix -> text (napr. "reason").
-- Zlucuje default jazyk a aktivny jazyk (aktivny ma prednost).
function sb2_i18n.section(prefix)
  local out = {}
  local lead = prefix .. "."
  local function collect(strings)
    for key, text in pairs(strings) do
      if string.sub(key, 1, #lead) == lead then
        out[string.sub(key, #lead + 1)] = text
      end
    end
  end
  collect(packs[settings().default_language])
  collect(packs[sb2_i18n.getLanguage()])
  return out
end

-- Public API (stable)
-- Pre testy a reload: zabudne nacitane baliky a aktivny jazyk.
function sb2_i18n.reset()
  current_language = nil
  packs = {}
  warned = {}
end

_G["sb2_i18n"] = sb2_i18n
return sb2_i18n
