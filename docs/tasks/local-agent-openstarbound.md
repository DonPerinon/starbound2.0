# Zadanie pre lokálneho agenta: overiť OpenStarbound ako voliteľný backend (S-D)

Si Claude Code session na počítači autora, kde je Starbound (Steam) a repozitár `starbound2.0`.
Prečítaj `CLAUDE.md`, `docs/m4-decision-options.md` sekciu 2.6 a `KNOWN_ISSUES.md`.
Hru spúšťa a klik v nej robí autor; ty pripravíš testy, prečítaš log a zapíšeš výsledky.

## Predpoklad

Autor sa rozhodol OpenStarbound vyskúšať. Ak nie je nainštalovaný, vypíš mu kroky z README
projektu (https://github.com/OpenStarbound/OpenStarbound: stiahnuť stable release, skopírovať
`assets/packed.pak`, voliteľne `storage/` so savom) a čakaj na „hotovo“. **Nikdy** OSB
neinštaluj sám a nemeň pôvodnú inštaláciu Starboundu. OSB je samostatný spustiteľný súbor;
Workshop mody (FU) načíta, keď beží Steam.

## Časť A: dokumentácia (bez hry)

1. Stiahni `doc/lua/openstarbound/*.md` z repozitára OSB (raw.githubusercontent.com) do
   `/tmp` alebo scratch priečinka, **nie do repa** (licencia, veľkosť).
2. Vypíš do `docs/m4-decision-options.md` 2.6 tabuľky presné podpisy a obmedzenia pre:
   `root.getModStorage/setModStorage/modStorageKeys/flushModStorage`, `world.isServer`,
   `world.callScriptContext`, `_metadata.scripts.onLoad/postLoad`, `.patch.lua`.
   Oprav, čo je v 2.6 nepresné. Zdroj a dátum uveď.
3. Zisti z dokumentácie alebo zdrojov OSB, či vanilla klient môže hrať na OSB serveri
   (co-op: hostiteľ OSB, hostia vanilla). Zapíš s odkazom na súbor/riadok.

## Časť B: in-game test (iba ak autor OSB nainštaloval)

Pridaj do `prototypes/q1_q2_storage_test/` nový serverový test `sb2_test_mod_storage.lua`
a tlačidlo **[9] Q1d: OSB mod storage** do testovacieho terminálu, s rovnakým vzorom ako
ostatné kroky (pane posiela entity message, test beží v `sb2_test_terminal_server.lua`).
Každý krok loguje s prefixom `[SB2_TEST_Q1D]`. Kroky:

1. `AVAILABLE: yes/no` podľa `type(root.setModStorage) == "function"`. Ak `no`, skonči (vanilla).
2. Zápis `sb2_test_osb_marker = {world = world.id(), t = os.time()}` na svete A, čítanie späť.
3. Po warpe na svet B čítanie markera: očakávané rovnaká hodnota (universe scope na serveri).
4. Size sweep 1 KB … 4 MB: zápis, čítanie, integrita; prvá chyba = limit.
5. `root.flushModStorage()`, potom autor hru vypne a zapne; krok [9] znova prečíta marker
   a sweep kľúč: `RELOAD: CONFIRMED / LOST`.
6. Cleanup: odstráň všetky `sb2_test_*` kľúče cez `setModStorage(k, nil)`.

Kritériá doplň do `tools/local_dev.py results` (tabuľka Q1d), aby sa vyhodnotili automaticky.
Spusti `python tools/run_lua_tests.py`, `python tools/test_no_global_G.py` a
`python tools/check_engine_compat.py` (OSB funkcie musia byť za `type()` guardom, inak
checker hlási chybu; to je správne, guard je povinný).

## Časť C: čo nepísať

- Žiadny produkčný backend `mod_storage` v `sb2_storage.lua`. To príde až po rozhodnutí
  v sekcii 4 M4 docu a iba ako doplnok k vanilla backendu.
- Žiadne `onLoad` skripty v `mod_fu_cs/`. Iba zapísať do `docs/fu-translation-cs.md` sekcie 9,
  čo by to prinieslo a čo by to stálo.
- Nepushuj do `main`. Commituj na vetvu `claude/planned-features-analysis-85h38g`,
  jeden commit na časť, správa po anglicky, výsledky po slovensky do
  `prototypes/results/` cez `python tools/local_dev.py results`.

## Odovzdanie

Vypíš autorovi: AVAILABLE, SCOPE (rovnaká hodnota na svete B áno/nie), LIMIT (KB),
RELOAD, kompatibilita vanilla klient ↔ OSB server (s odkazom), a jednu vetu, či S-D
odporúčaš ako voliteľný backend pre v0.5.
