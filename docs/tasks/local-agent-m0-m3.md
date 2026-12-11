# Zadanie pre lokálneho agenta: in-game testy M0 a M3

Si Claude Code session na počítači autora, kde je nainštalovaný Starbound s Frackin' Universe
a klon tohto repozitára. Cloudová session hru spustiť nevie, ty áno, resp. vieš pripraviť všetko
tak, aby autor iba klikal v hre. Prečítaj `CLAUDE.md` a `docs/local-testing.md`.

## 1. Príprava

1. `git pull` na vetve `claude/planned-features-analysis-85h38g` (ak nie je, `main`).
2. `python tools/local_dev.py where` – over, že nástroj našiel hru, `mods/`, log a FU.
3. `python tools/local_dev.py install` – nainštaluje `sb2`, `sb2_q1_q2_storage_test`,
   `sb2_q3_merchant_price_test`. Ak symlinky zlyhajú, použi `install --copy`.
4. Zisti, či v `mods/` nie je iný mod, ktorý mení merchant UI alebo `player.config`
   (okrem FU). Ak áno, zapíš jeho názov do výsledkov.
5. Ak existuje starší `storage/starbound.log`, premenuj ho na `starbound.log.before-sb2`,
   nech výsledok obsahuje len nový beh.

## 2. Pokyny pre autora (vypíš mu ich, hru spúšťa on)

1. Spusti Starbound, načítaj save, choď na loď, potom na planétu, počkaj aspoň minútu.
2. Otvor ľubovoľného obchodníka (outpost alebo FU obchodník), pozri ceny a tooltip,
   zavri a otvor ho znova.
3. `/admin`, `/spawnitem sb2_market`, polož terminál, stlač E.
4. Klikni **Seed demo**. Pozri stavový riadok (test fontu s diakritikou) a odfoť obrazovku.
5. Klikni na riadok corefragment, odfoť dôvody ceny.
6. Prepni jazyk tlačidlom EN → SK → CS → EN, prepni filtre kategórií a „Len zmenené“.
7. Ukonči hru a povedz „hotovo“.

## 3. Zber výsledkov (po „hotovo“)

1. `python tools/local_dev.py log` – ulož celý výstup do `prototypes/results/2026-12-local-log.txt`.
2. Z logu vyplň tabuľky výsledkov v `prototypes/q1_q2_storage_test/README.md` a
   `prototypes/q3_merchant_price_test/README.md` (sekcie „Výsledky“). Každý riadok
   `[SB2_TEST_Q1]`, `[SB2_TEST_Q2]`, `[SB2_TEST_Q3]` priraď k otázke v README.
3. Skontroluj log na chyby s `sb2` alebo `SB2`. Ak terminál padol alebo sa pane neotvoril,
   skús opraviť príčinu v `mod/objects/sb2_market/` (Lua 5.1, žiadne nové stringy mimo
   `mod/configs/lang/*.config`), spusti `python tools/run_lua_tests.py` a nechaj autora
   test zopakovať. Ak to nejde opraviť do 3 pokusov, zapíš príčinu a pokračuj.
4. Screenshoty od autora ulož do `prototypes/results/` ako `terminal_seed.png`,
   `terminal_reasons.png`, `merchant.png`.
5. Do `prototypes/results/2026-12-local-summary.md` napíš:
   - verzia FU (`mods/FrackinUniverse/_metadata` alebo Workshop), OS, interface scale,
   - Q1: výsledok limitu `world.setProperty` a atomického zápisu,
   - Q2: či `io.*` / súborový zápis funguje v sandboxe,
   - Q3: či sa cena per item cez interact config prejavila a či tooltip ukázal dôvody,
   - M3: či sa terminál otvoril, či Seed demo vytvorilo 3 riadky, či test fontu ukázal
     diakritiku alebo štvorčeky (zvlášť sk a cs), či stĺpce sedia,
   - zoznam chýb z logu, aj keď sú opravené.

## 4. Odovzdanie

1. `python tools/run_lua_tests.py` musí byť ALL PASS.
2. Commitni `prototypes/results/`, zmeny v README prototypov a prípadné opravy.
   Commit správu začni `Record in-game results M0/M3`. Push na tú istú vetvu.
3. Na konci vypíš autorovi obsah `2026-12-local-summary.md`, ten ho pošle cloudovej session.

Nerob: nemeň design docy v `docs/`, nemeň `docs/economy-system.md` (to urobí cloudová
session z výsledkov), nepridávaj nové features, nepushuj do `main` bez súhlasu autora.
