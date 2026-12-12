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

Workflow, rozsah a pravidlá: `docs/fu-translation-cs.md`. Prekladová tabuľka `translations/fu_cs.json`
vznikne prvým spustením extraktora nad lokálnou kópiou FU (FU assety nie sú v tomto repozitári).

## Ručne udržiavaný súbor: `zb/zb_textTyper.lua`

Jediná výnimka z „needitovať“. Je to kópia FU 6.5.8 `/zb/zb_textTyper.lua` (autor zimberzimber,
licencia CC BY 4.0) s jedinou zmenou: typer v S.A.I.L. oknách píše po UTF-8 znakoch. Originál
nahrádza každý bajt nad 127 štvorčekom, takže čeština v S.A.I.L. bola nečitateľná. Pri update FU
porovnaj s novým originálom (SHA1 pôvodnej verzie je v hlavičke súboru) a kópiu obnov.

Vygenerované `.patch` súbory nie sú v gite (cca 10 000 súborov), zdrojom pravdy je
`translations/fu_cs.json`. Patche vznikajú pri `install-fu-cs` alebo pri release builde.
