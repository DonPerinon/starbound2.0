# Zadania pre lokálnych agentov: engine fork a napojenie modu (paralelne)

Fork je `https://github.com/DonPerinon/openstarbound` (upstream `OpenStarbound/OpenStarbound`,
stav 2026-12-12: commit `83126b4`). Mod je `https://github.com/DonPerinon/starbound2.0`.

Každé zadanie je samostatný súbor v tomto priečinku a beží v **vlastnej lokálnej session na vlastnej
vetve**, aby sa agenti nebili o súbory. Spusti ich naraz, koľko chceš; poradie zlučovania je dole.

## Čo sme zistili zo zdrojov forku (platí pre všetky zadania)

| Fakt | Kde v zdrojoch | Dôsledok |
|---|---|---|
| UniverseServer má Lua skriptové kontexty: `universe_server.config` → `scriptContexts: { "<name>": ["/scripts/x.lua"] }`, volá sa `init()`, `update()` každý tick servera, `uninit()`, hooky `acceptConnection`, `doDisconnection`, `overrideWarp`; bindingy `universe`, `celestial`, `root`, `sb` | `source/game/StarUniverseServer.cpp:3141` (init), `:2378` (`updateLua`), `doc/lua/openstarbound/hooks.md`, `universe.md` | **F2 „universe tick“ netreba písať v C++**, je to Lua skript v mode (zadanie 03) |
| `root.get/setModStorage` je v `root` bindingu, teda dostupné aj v universe kontexte; súbor `storage/modstorage/<name>.json`, 4 MiB | `source/game/StarModStorage.cpp`, `StarRootLuaBindings.cpp`, `doc/lua/openstarbound/root.md` | backend S-D (zadanie 02) |
| Merchant okno: nákupná cena = `itemConfig.getInt("price", item->price()) * buyFactor`, teda **per-item `price` v zozname `items` sa rešpektuje** (Q3a by malo prejsť); výkup = `item->price() * sellFactor`, bez per-item override; dôvod ceny okno nezobrazuje | `source/frontend/StarMerchantInterface.cpp:247`, `:337` | F1 = pridať `sellPrices`/`priceReasons` do interact configu (zadanie 04) |
| Asset skripty `onLoad`/`postLoad` majú `assets.add/patch/erase/json/scan` | `doc/lua/openstarbound/assets.md` | preklad bez JSON patchov (zadanie 05) |
| `threads.*` API: Lua vlákna s message passingom | `doc/lua/openstarbound/threads.md` | ťažký výpočet mimo hlavného vlákna, až v F6 |
| `http.*` API existuje | `doc/lua/openstarbound/http.md` | **nepoužívať**, externé volania sú out of scope (vision.md) |
| CI: `.github/workflows/build.yml` (Windows, Linux gcc/clang, ARM, macOS), presety `windows-release`, `linux-release` | `source/CMakePresets.json` | zadanie 01 |
| Testy: gtest v `source/test/`, vzor `mod_storage_test.cpp` | `source/test/` | každá C++ zmena má test |

## Vetvy

| Zadanie | Repo | Vetva | Dotknuté súbory (iba tieto) |
|---|---|---|---|
| 01 build + CI | fork | `sb2/build` | `.github/workflows/`, `README-sb2.md`, `scripts/sb2/` |
| 02 mod storage backend | mod | `claude/e2-mod-storage` | `mod/scripts/sb2_storage.lua`, `mod/tests/sb2_storage_test.lua`, `mod/configs/sb2_host.config`, `docs/m4-decision-options.md` 2.6 |
| 03 universe tick | mod | `claude/e2-universe-tick` | `mod/universe_server.config.patch`, `mod/scripts/sb2_universe_host.lua`, `mod/tests/sb2_universe_host_test.lua`, `docs/engine-fork.md` F2 |
| 04 F1 merchant | fork | `sb2/f1-merchant` | `source/frontend/StarMerchantInterface.*`, `source/test/merchant_price_test.cpp`, `doc/lua/openstarbound/merchant.md` |
| 05 preklad onLoad | mod | `claude/fu-cs-onload` | `mod_fu_cs/scripts/assets/`, `mod_fu_cs/_metadata`, `tools/fu_i18n/build_patches.py` (nový prepínač), `docs/fu-translation-cs.md` 9 |
| 00 OSB in-game test | mod | `claude/e0-osb-test` | `prototypes/q1_q2_storage_test/`, `tools/local_dev.py` (results), `prototypes/results/` (zadanie `../local-agent-openstarbound.md`) |

Pravidlá pre všetky:

1. Pred začiatkom `git pull`, vetvu založiť z aktuálneho `main` (mod) alebo `main` forku (engine).
2. Nedotýkať sa súborov iného zadania. Ak treba zmenu mimo zoznamu, zapísať do PR popisu, neurobiť.
3. Mod: `python tools/run_lua_tests.py`, `python tools/test_no_global_G.py`, `python tools/check_engine_compat.py` musia prejsť. OSB funkcie iba za `type(x) == "function"` guardom (checker to vyžaduje).
4. Engine: build preset pre tvoju platformu prejde, nový gtest prejde, `doc/lua/openstarbound/*.md` doplnené.
5. Hru spúšťa autor. Keď treba klik v hre, vypíš presné kroky a čakaj na „hotovo“.
6. Commit správy po anglicky, bez názvu modelu. Nepushovať do `main` ani jedného repa; po dokončení otvoriť PR na `main` s popisom a test planom.

## Poradie zlučovania

00 (fakty) → 01 (build) → 02 (storage) → 03 (tick, používa 02) → 04 (F1, nezávislé) → 05 (preklad, nezávislé).
02 a 03 majú spoločný `sb2_host.config`? Nie: 03 si číta `sb2_host.config` iba na čítanie, nové kľúče pridáva 02.
