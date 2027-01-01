-- mod/tests/sb2_i18n_test.lua – jazykova vrstva: vyber jazyka, fallback, section, cyklus
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local i18n = require("sb2_i18n")

i18n.reset()
SB2_TEST_LANGUAGE = nil

-- default jazyk z configu
t.check(i18n.load(nil) == "en", "no preference resolves to default en")
t.check(i18n.t("market.refresh") == "Refresh", "en string")
t.check(i18n.t("market.stationDay", "st", 3, 2, 5) == "st  |  day 3  |  last recompute day 2  |  5 rows", "format args applied")

-- explicitny jazyk, diakritika prejde ako UTF-8 bajty
t.check(i18n.load("sk") == "sk", "explicit sk")
t.check(i18n.t("market.refresh") == "Obnoviť", "sk string with diacritics")
t.check(i18n.load("cs") == "cs", "explicit cs")
t.check(i18n.t("reason.war") == "Válka", "cs string")

-- nepodporovany jazyk -> default, nie crash
t.check(i18n.load("de") == "en", "unsupported explicit language falls back to default")
SB2_TEST_LANGUAGE = "xx"
t.check(i18n.load(nil) == "en", "unsupported SB2_TEST_LANGUAGE falls back to default")
SB2_TEST_LANGUAGE = "sk"
t.check(i18n.load(nil) == "sk", "SB2_TEST_LANGUAGE honoured when supported")
SB2_TEST_LANGUAGE = nil

-- chybajuci kluc: default jazyk, potom surovy kluc (viditelne, nie ticho)
i18n.load("sk")
t.check(i18n.t("totally.missing.key") == "totally.missing.key", "missing key returns raw key")

-- section: vsetky reason.* kluce, aktivny jazyk ma prednost
local reasons = i18n.section("reason")
t.check(reasons.blockade == "Blokáda", "section picks active language")
t.check(reasons.sb2_static_fallback ~= nil, "section includes all keys")
local n = 0
for _ in pairs(reasons) do n = n + 1 end
t.check(n == 33, "section has 33 reason labels (got " .. n .. ")")  -- A0: 2 assault reasons; P2: power_haul, power_blockade, co_haul, co_blockade

-- vsetky baliky maju rovnake kluce ako en (ziadny chybajuci preklad)
local langs = i18n.languages()
t.check(#langs == 3, "three languages configured")
i18n.load("en")
local en_keys = i18n.section("market")
for _, lang in ipairs(langs) do
  i18n.load(lang)
  local keys = i18n.section("market")
  local missing = 0
  for k in pairs(en_keys) do if keys[k] == nil then missing = missing + 1 end end
  t.check(missing == 0, lang .. " pack has every market.* key")
end

-- kazdy kluc, ktory pouzije pomoc /sb2 (aj admin), existuje vo vsetkych jazykoch (diag.help.* sa lahko zabudne)
do
  local diag = require("sb2_diag")
  for _, lang in ipairs(langs) do
    local strings = SB2_TEST_CONFIGS["/configs/lang/" .. lang .. ".config"].strings
    local miss = {}
    diag.help(function(key) if strings[key] == nil then miss[#miss + 1] = key end return key end, true)
    t.check(#miss == 0, lang .. " has every /sb2 help key (" .. table.concat(miss, ", ") .. ")")
  end
end

-- cyklus jazykov a nazvy
i18n.load("en")
t.check(i18n.nextLanguage() == "sk", "next after en is sk")
i18n.load("cs")
t.check(i18n.nextLanguage() == "en", "cycle wraps to en")
t.check(i18n.languageName("sk") == "Slovenčina", "language name from pack")

-- setLanguage bez player API iba prepne
t.check(i18n.setLanguage("cs") == "cs", "setLanguage without player API")
t.expectError(function() i18n.setLanguage("de") end, "unsupported language", "setLanguage rejects unknown language")

-- faction kluce existuju vo vsetkych jazykoch
for _, lang in ipairs(langs) do
  i18n.load(lang)
  local rules = i18n.section("faction.rule")
  t.check(rules.R1 ~= nil and rules.R6 ~= nil, lang .. " has faction rule texts")
end

-- KI-009: uplna kontrola vsetkych balikov. Jazyky sa objavia z mod/configs/lang/ (nie je
-- hardcoded zoznam): kazdy balik ma rovnaku sadu klucov ako default jazyk, neprazdne
-- hodnoty a rovnake format placeholdery (poradie aj typ) per kluc.
local sb2_config = require("sb2_config")
local discovered = {}
for path in pairs(SB2_TEST_CONFIGS) do
  local code = string.match(path, "^/configs/lang/([^/]+)%.config$")
  if code then discovered[#discovered + 1] = code end
end
table.sort(discovered)
t.check(#discovered >= 2, "discovered language packs: " .. table.concat(discovered, ","))

-- jazyky z configu = objavene baliky (ziadny balik bez registracie ani naopak)
local configured = {}
for _, l in ipairs(langs) do configured[#configured + 1] = l end
table.sort(configured)
t.check(table.concat(configured, ",") == table.concat(discovered, ","),
  "sb2_i18n.config languages (" .. table.concat(configured, ",") .. ") match packs in configs/lang (" .. table.concat(discovered, ",") .. ")")

-- format placeholdery v poradi vyskytu (%% sa ignoruje); Lua string.format nema pozicne argumenty
local function placeholders(text)
  local out = {}
  local i = 1
  while i <= #text do
    local c = string.sub(text, i, i)
    if c == "%" then
      local spec = string.match(text, "^%%[%-+ #0]*%d*%.?%d*[%a%%]", i)
      if spec == nil then
        out[#out + 1] = "INVALID"
        i = i + 1
      else
        if spec ~= "%%" then out[#out + 1] = spec end
        i = i + #spec
      end
    else
      i = i + 1
    end
  end
  return table.concat(out, " ")
end
t.check(placeholders("a %s b %d%% c %5.1f") == "%s %d %5.1f", "placeholder extractor self-check")

local default_lang = require("sb2_config").load("/configs/sb2_i18n.config").default_language
local packs_by_lang = {}
for _, lang in ipairs(discovered) do
  local pack = sb2_config.load("/configs/lang/" .. lang .. ".config")
  t.check(pack.language == lang, lang .. " pack declares language='" .. tostring(pack.language) .. "'")
  t.check(type(pack.name) == "string" and pack.name ~= "", lang .. " pack has a name")
  t.check(type(pack.strings) == "table", lang .. " pack has strings")
  packs_by_lang[lang] = pack.strings
end
local base = packs_by_lang[default_lang]
t.check(base ~= nil, "default language pack '" .. default_lang .. "' present")
local function sortedKeys(tbl)
  local k = {}
  for key in pairs(tbl) do k[#k + 1] = key end
  table.sort(k)
  return k
end
for _, lang in ipairs(discovered) do
  local strings = packs_by_lang[lang]
  local missing, extra, empty, badfmt = {}, {}, {}, {}
  for _, key in ipairs(sortedKeys(base)) do
    if strings[key] == nil then missing[#missing + 1] = key end
  end
  for _, key in ipairs(sortedKeys(strings)) do
    if base[key] == nil then extra[#extra + 1] = key end
    local v = strings[key]
    if type(v) ~= "string" or string.match(v, "^%s*$") then
      empty[#empty + 1] = key
    elseif base[key] ~= nil and type(base[key]) == "string" and placeholders(v) ~= placeholders(base[key]) then
      badfmt[#badfmt + 1] = key .. " [" .. placeholders(v) .. " vs " .. default_lang .. " " .. placeholders(base[key]) .. "]"
    end
  end
  t.check(#missing == 0, lang .. " pack misses keys: " .. table.concat(missing, ", "))
  t.check(#extra == 0, lang .. " pack has extra keys not in " .. default_lang .. ": " .. table.concat(extra, ", "))
  t.check(#empty == 0, lang .. " pack has empty or non-string values: " .. table.concat(empty, ", "))
  t.check(#badfmt == 0, lang .. " pack placeholders differ from " .. default_lang .. ": " .. table.concat(badfmt, "; "))
end

t.finish()
