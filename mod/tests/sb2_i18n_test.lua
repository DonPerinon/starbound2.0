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
t.check(n == 9, "section has 9 reason labels (got " .. n .. ")")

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

t.finish()
