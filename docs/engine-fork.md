# Engine fork – OpenStarbound ako cieľový engine (E0–E3)

Design doc pre rozhodnutie z 2026-12-12 (`docs/vision.md`, sekcia Engine). Pravidlo „design before code“ platí aj pre C++: žiadna engine zmena bez riadku v sekcii 3 tohto dokumentu.

## 1. Cieľ

Mod Starbound 2.0 beží na vlastnom forku OpenStarboundu, ktorý nám dovolí pridať engine funkcie, ktoré vanilla Lua API nedá. Herná logika ostáva v Lua a JSON. Fork je čo najtenší: každá zmena je samostatný commit s testom, ponúknutý upstream ako PR; čo upstream prijme, z forku zmizne pri ďalšom rebase.

Primárny používateľ je autor a jeho skupinka, takže všetci hrajú na rovnakom engine. Vanilla kompatibilita modu sa drží tam, kde je lacná (detekcia API za behu), ale nie je podmienka.

## 2. Čo OpenStarbound už má (netreba písať)

Podľa `doc/lua/openstarbound/*.md` v repozitári OSB (2026-12-12), overenie v hre je E0:

| Potreba modu | OSB API | Nahrádza |
|---|---|---|
| Universe úložisko na serveri | `root.getModStorage/setModStorage/modStorageKeys/flushModStorage` (per mod, per stroj, 4 MiB, JSON súbor `storage/modstorage/<name>.json`) | player property hostiteľa (S-B), sekciovanie a chunking |
| Vedieť, či skript beží na serveri | `world.isServer()`, `world.isClient()` | hádanie z prítomnosti `player` |
| Volať world skript bez entity message | `world.callScriptContext` | message round-trip cez stagehand |
| Prepísať texty pri načítaní (preklad) | `_metadata.scripts.onLoad/postLoad` + `assets.*`, `.patch.lua` | 12 000 generovaných JSON patchov |
| Existencia assetu | `root.assetExists` | `pcall(root.assetJson)` fallback |
| Čítanie a zápis hráčovho savu | `player.save()/load()` | – |

## 3. Čo by sme pridali my (kandidáti, poradie podľa hodnoty)

Každý riadok dostane pred implementáciou vlastnú podsekciu: API návrh, kde v C++ (súbor/trieda), test, PR upstream áno/nie.

| # | Funkcia | Prečo Lua nestačí | Náročnosť (odhad) | Upstream |
|---|---|---|---|---|
| F1 | Hook na cenu položky v merchant okne (`OpenMerchantInterface` s callbackom alebo per-item `price` + `priceReason`) | cena per položka a jej dôvod v tooltipe sú v C++ merchant pane; Q3 to meria, ak Q3a/Q3c FAIL, toto je jediná cesta k P-A | S–M | áno, všeobecne užitočné |
| F2 | Universe tick: serverový skriptový kontext bez sveta (`universe_server.config` script), volaný raz za N sekúnd aj keď nie je načítaný žiadny svet | day tick dnes potrebuje načítaný svet alebo hráča; galaxia by sa hýbala aj s prázdnym serverom | M | áno |
| F3 | `world.setProperty` s voliteľným universe scope alebo atomický multi-key zápis | dnešný manifest+checksum vzor je workaround neatomického zápisu | M | možno (mod storage to z časti rieši) |
| F4 | Sieťová správa server → všetci klienti bez entity (`universe.broadcast`) | zrkadlenie stavu frakcií na klientov dnes ide cez entity na spoločnom svete | M | áno |
| F5 | Vlastný typ okna pre mapu sektora (canvas s world súradnicami galaxie) | ScriptPane canvas stačí pre v0.5 plánovač; toto až pre v1.0 mapu vplyvu | L | nie |

Nekandidáti: fyzika, shadery, 3D, čokoľvek z „Out of scope“ vo vision.md.

## 4. Pracovný postup

- **E0** (autor + lokálny agent): nainštalovať OSB, spustiť `docs/tasks/local-agent-openstarbound.md`. Výstup: AVAILABLE, SCOPE, LIMIT, RELOAD, kompatibilita vanilla klienta.
- **E1** (autor): fork `https://github.com/OpenStarbound/OpenStarbound` na GitHube pod vlastným účtom (tlačidlo Fork; agent to urobiť nemôže, repozitár je mimo jeho rozsahu). Lokálny build podľa README OSB (CMake + vcpkg, Windows). Agent potom: GitHub Actions workflow z upstream prevziať bez zmeny, `docs/engine-fork.md` sekcia 3 doplnená o F1 API návrh, `tools/local_dev.py where` pozná aj OSB inštaláciu.
- **E2** (agent + autor): `sb2_storage` backend `mod_storage` za detekciou `root.setModStorage`; `sb2_economy_day` host v serverovom skripte (stagehand alebo universe tick F2); prvá engine zmena (F1 alebo F2) ako PR upstream.
- **E3** (agent): `tools/release.py --engine <cesta k build výstupu>` zabalí engine + `sb2` + `sb2_fu_cs` + návod `PLAYERS.md` sekcia „Inštalácia pre skupinku“.

## 5. Pravidlá pre fork

1. Vetva `sb2` nad upstream `main`; rebase pri každom upstream release, nie merge.
2. Každá zmena: commit `engine: <F#> <čo>`, test (unit v C++ alebo Lua test cez novú API), riadok v sekcii 3.
3. PR upstream do 7 dní od zmeny; v commit správe odkaz na PR. Zamietnuté PR sa zaznamená s dôvodom.
4. Žiadne zmeny formátu savu alebo sieťového protokolu bez verzie a migrácie; klient a server musia hlásiť nekompatibilitu, nie ticho padať.
5. Stop kritérium: ak build + rebase + opravy forku berú viac než 20 % času projektu dva mesiace po sebe, nové F# sa zmrazia a riešia sa v Lua alebo čakajú na upstream.

## 6. Riziká

| Riziko | Dopad | Zmiernenie |
|---|---|---|
| OSB sa prestane vyvíjať | fork ostane na poslednom upstreame, bezpečnostné a herné opravy sú na nás | fork je tenký; stop kritérium; vanilla fallback v jadre modu |
| Právny status uniknutého kódu | repozitár môže zmiznúť | žiadna distribúcia herných assetov, neziskové, rovnaká pozícia ako OSB; lokálne zálohy zdrojov |
| Skupinka má rôzne verzie enginu | nekompatibilné savy alebo pripojenie | release balík E3 s pevnou verziou; server hlási verziu klientovi |
| C++ build na Windows zlyhá u autora | E1 sa nepohne | CI build cez GitHub Actions ako záloha; nightly z upstream ako provizórium |

## 7. Test plan

- E0: Q1d podľa zadania (AVAILABLE, SCOPE naprieč svetmi, LIMIT sweep do 4 MB, RELOAD, cleanup) + vanilla klient pripojený na OSB server otvorí `sb2_market`.
- E1: build prejde, `/help` v hre ukáže OSB príkazy, FU + sb2 + sb2_fu_cs sa načítajú bez chýb `[Error]` s `sb2`.
- E2: `python3 tools/run_lua_tests.py` s backendom `mod_storage` (stub `root.setModStorage` v testoch), in-game: Seed demo na svete A, terminál na svete B ukáže ten istý stav bez prítomnosti hostiteľa.
- F1 a ďalšie: vlastný test plan v podsekcii.

## Status

- **Verzia**: v1 draft
- **Dátum**: 2026-12-12
- **Stav**: rozhodnuté (vision v4), čaká na E0. Fork ešte neexistuje.
