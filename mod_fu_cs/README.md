# Starbound 2.0 – FU česky (companion mod)

Samostatný mod v tom istom repozitári: český preklad textov Frackin' Universe. Hráč si ho nainštaluje
do `mods/` vedľa FU a (voliteľne) vedľa hlavného modu `mod/`. Nemení žiadnu mechaniku, iba texty
(`shortdescription`, `description`, rasové popisy, questy, codex) cez RFC 6902 patche.

Obsah priečinka sa **generuje**, ručne sa needituje:

```
python3 tools/fu_i18n/extract_strings.py <cesta k rozbalenému FU> translations/fu_cs.json --source FU@<verzia>
# ... preklad v translations/fu_cs.json (pole "cs", status "done") ...
python3 tools/local_dev.py install-fu-cs          # vygeneruje patche (aj draft) a nalinkuje mod do mods/
# alebo ručne: python3 tools/fu_i18n/build_patches.py translations/fu_cs.json mod_fu_cs [--include-draft]
```

## Ďalšie tabuľky: základná hra a Workshop mody

Okrem `fu_cs.json` mod skladá patche aj z voliteľných tabuliek (ak existujú), v tomto poradí:
`vanilla_cs.json` (základná hra), `arcana_cs.json` (Arcana), `elithian_cs.json` (Elithian Races Mod).
Zoznam je `EXTRA_TABLES` v `tools/local_dev.py` (a rovnaký v `tools/release.py`). Tabuľka modu
vynecháva súbory, ktoré má aj FU alebo základná hra, aby sa kľúče neprekrývali:

```
python3 tools/fu_i18n/extract_strings.py <rozbalený mod> translations/arcana_cs.json --source Arcana@workshop \
    --skip-files-in ../fu_unpacked --skip-files-in ../sb_vanilla_unpacked
```

`_metadata` má mody v `includes`, aby sa náš mod načítal až po nich. Ako sa hra správa k patchom
na súbory modu, ktorý hráč nemá nainštalovaný (ignoruje ich, alebo píše chybu do logu), zatiaľ nie
je overené v hre.

Tabuľka `sb2_cs.json` nesie české názvy a popisy vlastných itemov, objektov a kníh hlavného modu
(`mod/`). Texty okien (`.config`) prekladá za behu `sb2_i18n`, preto ich extrakcia vynecháva:

```
python3 tools/fu_i18n/extract_strings.py mod translations/sb2_cs.json --source starbound-2.0 --skip-ext .config
```

Anglický názov itemu je bez prefixu `SB2` a bez interného id (id ostáva v `objectName` / `itemName`);
český názov sa zhoduje s titulkom okna v `mod/configs/lang/cs.config` (napr. Velitelský pult, Tržní terminál).

Workflow, rozsah a pravidlá: `docs/fu-translation-cs.md`. Prekladová tabuľka `translations/fu_cs.json`
vznikne prvým spustením extraktora nad lokálnou kópiou FU (FU assety nie sú v tomto repozitári).

## Ručne udržiavaný súbor: `zb/zb_textTyper.lua`

Jediná výnimka z „needitovať“. Je to kópia FU 6.5.8 `/zb/zb_textTyper.lua` (autor zimberzimber,
licencia CC BY 4.0) s jedinou zmenou: typer v S.A.I.L. oknách píše po UTF-8 znakoch. Originál
nahrádza každý bajt nad 127 štvorčekom, takže čeština v S.A.I.L. bola nečitateľná. Pri update FU
porovnaj s novým originálom (SHA1 pôvodnej verzie je v hlavičke súboru) a kópiu obnov.

Vygenerované `.patch` súbory nie sú v gite (cca 10 000 súborov), zdrojom pravdy je
`translations/fu_cs.json`. Patche vznikajú pri `install-fu-cs` alebo pri release builde.

## Ručne udržiavaný súbor: `zb/researchTree/researchTree.lua` (+ `sb2_fu_cs_strings.config`)

Kópia FU 6.5.8 `/zb/researchTree/researchTree.lua` (SHA1 originálu `ccccdef656e81a8f578cf834bc4f1a465bb6a3f9`,
CC BY 4.0, autor zimberzimber). Texty natvrdo v Lua kóde výskumného stromu („Will consume currency“,
„READ ONLY!“, názvy mien na canvase…) sa nedajú preložiť JSON patchom, preto skript hľadá text cez
`sb2_fu_cs_t(kľúč, anglický_fallback)` v `/zb/researchTree/sb2_fu_cs_strings.config` (ručne udržiavaný,
`build_patches.py` ho nemaže: maže len súbory zo zoznamu vygenerovaných patchov). Ak kľúč alebo súbor
chýba, ukáže sa angličtina. Každá zmena oproti originálu je označená `-- sb2_fu_cs:` (okrem hlavičky:
funkcia `sb2_fu_cs_t`, načítanie configu v `init`).

Update FU:
1. `sha1sum <fu>/zb/researchTree/researchTree.lua`; ak sa líši od SHA1 vyššie, pokračuj.
2. `diff` nového originálu so starou kópiou bez `sb2_fu_cs` riadkov; skopíruj nový originál a znovu aplikuj
   zmeny (`grep -n "sb2_fu_cs" mod_fu_cs/zb/researchTree/researchTree.lua` ukáže všetky miesta).
3. `grep -n 'setText\|drawText' <nový originál>` a skontroluj nové texty natvrdo; doplň kľúč do configu.
4. Aktualizuj SHA1 a verziu FU tu aj v hlavičke súboru.

## Ručně udržiavané súbory: S.A.I.L., questy a upgrade table (+ `sb2_fu_cs_strings/ui.config`)

Rovnaký mechanizmus ako výskumný strom, ale texty sú v jednom spoločnom configu
`/sb2_fu_cs_strings/ui.config` (kľúče s prefixom `sail_`, `questlist_`, `upgrade_`, `mechfuel_`, `station_`). Pomocná funkcia
`sb2_fu_cs_t(kľúč, anglický_fallback)` je vo všetkých kópiách rovnaká a config načíta lenivo pri prvom
volaní (chýbajúci súbor alebo kľúč = angličtina). Kópie FU 6.5.8 (CC BY 4.0, autor zimberzimber / tím FU),
každá zmena je označená `-- sb2_fu_cs:`:

| Kópia | SHA1 originálu | Čo sa mení |
|---|---|---|
| `zb/newSail/newSail.lua` (nové S.A.I.L.) | `287b04d646eb4913c4191851fbac9d605e1a2e31` | tlačidlá CONFIRM, DISMISS, CRAFT, Loading Crew, Active/Inactive, Primary/Secondary, Customisable A.I. Panel; „GO! >“ sa číta z už preloženého `gui.buttonScreenRight.caption` |
| `zb/questList/questList.lua` | `2dc341b9ffbc8a30b73319218837bd043dea1b31` | Select, Receive, Select a questline/quest, chybové hlášky (s `%s`) |
| `interface/scripted/fu_upgradetable/fu_upgradetable.lua` | `cd893ebf7c9417b0590bca251d67c0aeeb96f4cf` | Infuse, Error:/Warning:, dôvody „equipped in … slot“, hláška o preťaženom UI; „Upgrade“ sa číta z preloženého `gui.btnUpgrade.caption` |
| `interface/mechfuel/mechfuel.lua` (palivo mecha) | `26b8f7551774731a94553714d9cd5a8db5d1e2b1` | Unauthorized user, `<Loading>`, hlášky o plnej/inom palive, Emptying Fuel, „CURRENT FUEL:“ + EMPTY, šablóna „Detected fuel type … Efficiency“ (zachovať `<color>`, `<fuelName>`, `<fuelMultiplier>`) |
| `interface/scripted/spaceStation/spaceStation.lua` (stanice) | `36fdbe68ccf6a4bc1e0112d19d34fc4f066c710e` | Your pixels, Lvl, Required, Fully upgraded!, chyba „No station object“, popisky tlačidiel (cez `sb2_fu_cs_button`, `data` ostáva anglicky, lebo podľa nej sa rozhoduje `commandProcessor`), „Station stock/Your stock“ sa čítajú z preloženého JSON (`sb2_fu_cs_stockLabel`, zlyhá bez cesty `gui.goodsTradeList…listTemplate` na angličtinu) |
| `interface/scripted/statWindow/statWindow.lua` (štatistiky v tricorderi) | `dccfebe564f6b0aca0fc512dd9c76439ca2e978f` | „Racial Traits - “, „UNRECOGNIZED SPECIES“ a nápoveda pri nerozpoznanom druhu |

`build_patches.py` tieto súbory nemaže (maže iba vygenerované `.patch` zo svojho zoznamu).

Update FU: pre každú kópiu `sha1sum <fu>/<cesta>`; ak sa líši od SHA1 v tabuľke, porovnaj nový originál so
starou kópiou bez `sb2_fu_cs` riadkov, skopíruj nový originál, znovu aplikuj zmeny (`grep -n sb2_fu_cs <kópia>`),
skontroluj `grep -n 'setText\|textTyper.init' <originál>` na nové texty natvrdo, doplň kľúče do `ui.config`
a aktualizuj SHA1 tu aj v hlavičke kópie. Originály majú CRLF, kópie LF (SHA1 sa počíta z originálu).
Overenie syntaxe: `lupa.lua54` `load()` nad každou kópiou (lupa 5.5 hlási `const` slučku pri `newSail.lua`, 5.1 nie).

## Ručne generované: rozloženie riadkov zoznamov (`**/*.patch1`) a obrázok „NOVÉ“

`*.patch1` (170 súborov, zoznam v `.generated_layout_patches`) píše
`python tools/fu_i18n/list_layout.py --write` z rozbalených assetov vanilla/FU/Arcana/Elithian; sú v gite,
lebo assety v repozitári nie sú. Opravujú labely názvov v šablónach zoznamov (crafting, obchody,
stanica), aby sa dvojriadkový český názov zmestil do riadku. OpenStarbound číta `.patch0`–`.patch9`
popri `.patch` (`source/base/StarAssets.cpp`), takže nekolidujú s vygenerovaným textovým patchom;
vanilla Starbound ich ignoruje. Po update FU spusti `--write` znova a commitni zmeny.

`interface/crafting/new.png` je kópia vanilla odznaku „NEW“ (32×9) s nápisom „NOVÉ“, prekreslená
po pixeloch (rovnaké farby, čiarka nad É v svetlom pruhu). Prepisuje vanilla obrázok celý; FU ho nemá.


## Voľba jazyka (iba OpenStarbound, `table` build)

`scripts/assets/sb2_fu_cs_onload.lua` číta kľúč `sb2Language` zo `storage/starbound.config`: nenastavený alebo `"cs"` =
čeština, `"en"` = angličtina (nič sa nepoužije, `ui.config` a `zb/researchTree/sb2_fu_cs_strings.config` sa vyprázdnia),
iná hodnota = varovanie v logu a angličtina. Zmena platí po reštarte hry. Na našom forku je v Options menu tlačidlo
„Jazyk“/„Language“ (pane `interface/sb2_fu_cs_language/`, ručne udržiavaný, `build_patches.py` ho nemaže). Patch build
nastavenie ignoruje. Podrobnosti: `docs/fu-translation-cs.md` 9.2.

**Co-op: všetci musia mať rovnaký jazyk v tlačidle „Jazyk“** (teda rovnaké `sb2Language`, platí aj pre hostiteľa a
server). Jazyk mení obsah assetov v pamäti, takže rozdielne nastavenie dá iný asset digest a hostiteľ pripojenie
odmietne (svet hosťovaný klientom nedovoľuje nezhodu assetov). Po zmene jazyka hru reštartujte (KI-022).

## Ručne udržiavané: texty z enginu forku (`sb2_strings.config.patch`)

Engine forku (OpenStarbound PR #8) berie 25 textov, ktoré boli napevno v C++ (rarita v tooltipe, 1/2-ruční,
chyby pripojenia, záložky...), z `/sb2_strings.config`. Český preklad je v `sb2_strings.config.patch` (RFC 6902
`replace`, zástupné značky `<slots>`, `<page>` atď. ostávajú). Na engine bez tejto zmeny sa patch ticho preskočí,
lebo cieľový súbor neexistuje. Nie je generovaný, `build_patches.py` ho nemaže.
