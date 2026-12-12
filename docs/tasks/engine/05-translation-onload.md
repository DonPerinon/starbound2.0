# 05 – Český preklad cez OSB asset skripty (vetva `claude/fu-cs-onload`, repo mod)

Cieľ: `mod_fu_cs` na OpenStarbounde prepíše texty pri načítaní assetov jedným Lua skriptom namiesto
12 000 JSON patchov; na vanille ostanú patche. Prečítaj `docs/fu-translation-cs.md`,
`tools/fu_i18n/build_patches.py`, `mod_fu_cs/README.md` a v forku `doc/lua/openstarbound/assets.md`
(`assets.json`, `assets.add`, `assets.patch`, `assets.scan`, `assets.exists`).

## Špecifikácia

1. `tools/fu_i18n/build_patches.py --mode table`: okrem patchov vygeneruje
   `mod_fu_cs/sb2_fu_cs_strings/translations.json` v tvare
   `{ "<asset>": { "<json pointer>": "<cs>" } }` iba z položiek so stavom podľa `--include-draft`.
   Veľkosť drž pod 16 MiB; ak presiahne, rozdeľ na `translations_<n>.json` podľa prvého písmena cesty.
2. `mod_fu_cs/scripts/assets/sb2_fu_cs_onload.lua` ako `postLoad` skript (`_metadata.scripts.postLoad`),
   aby bežal po všetkých zdrojoch vrátane FU: pre každý asset v tabuľke `assets.json(path)`, nastav
   hodnoty podľa pointerov (vlastný malý JSON pointer setter v Lua, `~0`/`~1` escape), `assets.add(path, json)`.
   Chýbajúci asset preskoč a spočítaj. Na konci `sb.logInfo("[SB2_FU_CS] onLoad: %d assets, %d strings, %d missing")`.
3. Koexistencia s patchmi: ak skript beží (OSB), patche by prepísali to isté druhýkrát. Rozhodni:
   buď build v OSB móde patche negeneruje (`--mode table` bez patchov) a `local_dev.py install`
   vyberie mód podľa detekcie OSB inštalácie, alebo skript beží až po patchoch a je idempotentný.
   Preferuj prvé (menší mod), zapíš dôvod do `docs/fu-translation-cs.md` sekcie 9.
4. Texty natvrdo v Lua skriptoch FU (KI-003): over, či `assets.add` s cestou `.lua` nahradí skript.
   Ak áno, kópie v `mod_fu_cs/zb/...` sa môžu generovať z `ui.config` a originálu. Iba zapíš zistenie,
   neimplementuj.
5. Test: `tools/fu_i18n/test_fu_i18n.py` doplň o build `--mode table` na vzorke a o Lua test
   pointer settera (`lupa`, Lua 5.1), vrátane `^color;` značiek a glyfov.
6. Čas načítania: zapíš do PR, o koľko sa predĺžil štart hry s tabuľkou (autor odmeria, log má časy).

## Odovzdanie

Testy zelené, PR na `main`. Test plan pre hru: OSB s FU, inventár a S.A.I.L. po česky, log bez
`[Error]` so `sb2_fu_cs`, riadok `[SB2_FU_CS] onLoad` s počtami; vanilla build bez zmeny.
