# 02 – Backend `mod_storage` v `sb2_storage` (vetva `claude/e2-mod-storage`, repo mod)

Cieľ: universe stav (frakcie, konvoje, hodiny, inbox) žije v OpenStarbound mod storage na serveri,
keď je dostupné; inak ostáva dnešná cesta S-B (player property hostiteľa). Prečítaj
`docs/m4-decision-options.md` 2.6 a 2.0, `mod/scripts/sb2_storage.lua`, `sb2_host_core.lua`.

## Špecifikácia

1. Nový backend v `sb2_storage.lua`: `sb2_storage.backends.mod_storage` s rovnakým rozhraním ako
   `worldProperty` a `playerProperty` (`get(key)`, `set(key, value)`, `keys(prefix)` ak existuje).
   Implementácia cez `root.getModStorage(key)`, `root.setModStorage(key, value)`,
   `root.modStorageKeys()`. Kľúče prefixuj `sb2/universe/<section>` a `sb2/station/<station_id>`.
2. Detekcia: `sb2_storage.detectUniverseBackend()` vráti `"mod_storage"` ak
   `type(root) == "table" and type(root.setModStorage) == "function"`, inak `"playerProperty"`.
   Výsledok sa zapíše do stavu ako `backend = "..."`, aby migrácia medzi backendmi bola viditeľná.
3. Manifest a checksum ostávajú (mod storage píše na disk s oneskorením ~2 s, pád stráca posledné zmeny);
   po dennom kroku volaj `root.flushModStorage()` ak existuje.
4. Limit 4 MiB: pred `set` odhadni veľkosť serializácie (`sb.printJson` dĺžka alebo vlastný odhad);
   pri prekročení error s jasnou správou, nie tichá strata (no silent failures). Pridaj do
   `mod/configs/sb2_host.config` kľúč `mod_storage_soft_limit_bytes` (default 3 MiB) a varovanie v logu.
5. Migrácia S-B → S-D: pri prvom štarte s `mod_storage`, ak existuje stav v player property hostiteľa
   a v mod storage nie, skopíruj ho (jednorazovo, s backupom kľúča `_bak_from_player`), zaloguj.
6. Testy v `mod/tests/sb2_storage_test.lua`: stub `root.setModStorage/getModStorage/modStorageKeys/
   flushModStorage` v tabuľke; pokry get/set/keys, detekciu s a bez OSB, soft limit error, migráciu,
   a že bez `root.setModStorage` sa backend nikdy nevyberie.
7. `docs/m4-decision-options.md` 2.6: doplň „implementované“, kľúče, limity.

## Odovzdanie

`python tools/run_lua_tests.py`, `test_no_global_G.py`, `check_engine_compat.py` zelené.
PR na `main` s test planom pre hru: Seed demo na svete A, terminál na svete B ukáže ten istý stav
(na OSB), a to isté na vanille cez S-B.
