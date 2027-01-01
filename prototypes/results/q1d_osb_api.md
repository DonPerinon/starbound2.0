# Q1d (E0): OpenStarbound mod storage a súvisiace API – zistenia z dokumentácie a zdrojov

Zdroj: repozitár OpenStarbound, commit `83126b4` (2026-12-10), prečítané 2026-12-12.
Súbory: `doc/lua/openstarbound/{root,world,assets,hooks}.md`, `source/game/StarModStorage.{hpp,cpp}`,
`source/game/scripting/StarRootLuaBindings.cpp`, `source/game/StarUniverseServer.cpp`,
`source/core/StarNetCompatibility.{hpp,cpp}`. Dokumentácia nie je skopírovaná do repa (licencia, veľkosť).

Výsledky z hry (časť B, tlačidlo [9]) sú v `m0_m3_results.md`, skupina „Q1d“, po `python tools/local_dev.py results`.

Pozor na hranice zadaní (`docs/tasks/engine/README.md`, pravidlo 2): úpravu `docs/m4-decision-options.md` 2.6
robí zadanie 02 a `docs/fu-translation-cs.md` 9 zadanie 05. Tento súbor je podklad pre ne.

## 1. Mod storage: presné podpisy a obmedzenia

| Funkcia | Podpis | Poznámka |
|---|---|---|
| `root.getModStorage` | `Json getModStorage(String key, Maybe<String> mod)` | vráti kópiu hodnoty alebo `nil` |
| `root.setModStorage` | `void setModStorage(String key, Json value, Maybe<String> mod)` | `nil` maže kľúč; rovnaká hodnota = nič sa nedeje; nad limit = chyba a **nič sa nezmení** |
| `root.modStorageKeys` | `JsonArray modStorageKeys(Maybe<String> mod)` | bez poradia |
| `root.clearModStorage` | `void clearModStorage(Maybe<String> mod)` | zmaže všetky kľúče modu |
| `root.flushModStorage` | `void flushModStorage()` | zapíše **všetky** mody hneď; bez zmien nerobí nič |

| Vlastnosť | Hodnota | Kde |
|---|---|---|
| Ktorý mod | asset source, z ktorého je volajúci skript načítaný; meno = `name` z `_metadata` (inak meno súboru); kolízia mien → `name (súbor)` | `StarRootLuaBindings.cpp:44–67, 365–367` |
| Kde funguje | iba skripty načítané z assetov (nie `loadstring`), aj so `safeScripts`; `root` je v object, pane, player, universe kontexte | `root.md` 140 |
| Limit | 4 MiB **súčet za celý mod**: pre každý kľúč `len(json(value)) + len(key) + 4` | `StarModStorage.hpp:23`, `.cpp:44–47` |
| Zápis na disk | vlákno ~2 s po prvej zmene, pri ukončení a pri `flushModStorage`; celý súbor modu naraz cez `overwriteFileWithRename` (atomický prepis) | `StarModStorage.cpp:100–140` |
| Súbor | `storage/modstorage/<meno>.json`, znaky mimo `[A-Za-z0-9_-]` ako `%XX` | `.cpp:142–155` |
| Scope | per mod a **per stroj (proces)**; server má vlastnú kópiu. V SP je server v tom istom procese, teda jeden súbor | `root.md` 146 |
| **Poškodený súbor** | pri načítaní sa zaloguje `Could not read mod storage ... starting empty` a mod začne **prázdny**; prvý ďalší zápis starý súbor prepíše | `StarModStorage.cpp:84–92` |

Dôsledky pre `sb2_storage` (pre zadanie 02):

1. **Zapisovať iba na serveri.** Pane a klientske skripty hosťa v co-ope by písali do storage na **jeho** počítači.
   Zápis patrí do serverového skriptu objektu, stagehandu alebo universe kontextu.
2. **Prázdne úložisko neznamená novú galaxiu.** Poškodený súbor sa ticho zmení na prázdny. Keby sme
   prázdnotu brali ako „nový universe“, porušíme pravidlo „no silent data corruption“. Treba nezávislú stopu,
   že stav už existoval (napr. `universe_generation` v player property hostiteľa alebo world property),
   a pri rozpore `P0` + odmietnuť zápis. Odporúčam aj ručnú zálohu: pri každom dennom kroku kópiu
   manifestu pod druhým kľúčom nestačí (ten istý súbor), záloha musí ísť do S-B.
3. Limit je na **celý mod**, nie na kľúč. Stanice (`station/<id>`) a universe sekcie sa delia o 4 MiB.
   Pri 13 KB na stanicu je to ~250 staníc bez frakcií a konvojov; na v0.1 stačí, rozpočet treba strážiť
   (`sb2_storage` by mal počítať veľkosť pred zápisom a hlásiť blížiaci sa limit).
4. `set` nad limit vyhodí chybu a nič nezmení: obaliť do `pcall`, pri chybe `P0`, nie ticho.
5. `flushModStorage` po dennom kroku: pád hry stratí najviac ~2 s, nie celý deň.
6. **Volať binding iba z Lua funkcie v našom súbore, nikdy `pcall(root.setModStorage, k, v)`.**
   Engine určuje mod podľa funkcie, ktorá binding volá priamo (`engine.debugInfo(1, "S")`,
   `StarRootLuaBindings.cpp:358–363`). Pri `pcall(root.setModStorage, ...)` je volajúci `pcall` (C funkcia,
   chunk `=[C]`) a volanie skončí chybou `Mod storage is only available to scripts loaded from assets`.
   Správne: `pcall(function() root.setModStorage(k, v) end)`. Overené v hre na forku 2026-12-12
   (prvý beh Q1d zlyhal presne takto). To isté platí pre `xpcall`, `coroutine.wrap(root.x)` a podobne.
   Kandidát na opravu vo forku: preskočiť C rámce pri hľadaní volajúceho (zapísať do `docs/engine-fork.md`).

7. **Nevolať binding z coroutine.** `debugInfo` číta zásobník hlavného vlákna (`m_state`), nie bežiacej
   coroutine, takže volanie sa pripíše modu skriptu, ktorý coroutine obnovil (zistené zo zdrojov forku,
   2027-01-01). `sb2_storage` také volanie odmietne; dlhá práca v reze si volania mimo coroutine pýta cez
   `sb2_budget.pcall`. Kandidát na opravu vo forku spolu s bodom 6.

## 2. Ďalšie OSB API zo zadania

| API | Podpis / tvar | Poznámka |
|---|---|---|
| `world.isServer()` / `world.isClient()` | `bool` | nahradí dnešné hádanie podľa prítomnosti `player` |
| `world.callScriptContext` | `Maybe<LuaValue> callScriptContext(String contextName, String functionName, LuaValue args...)` | volá **world** script context (nie objekt), synchrónne; vracia `nil`, ak kontext neexistuje |
| `world.id()` | `String` | v OSB existuje (vo vanille nie, KI-013); náš `_worldId()` fallback ostáva pre vanillu |
| `_metadata.scripts.onLoad / postLoad` | `"scripts": {"onLoad": ["/scripts/assets/x.lua"], "postLoad": [...]}` | beží pri načítaní assetov; k dispozícii **iba `assets` a `sb`**, nie `root`; žiadne `init`/`update`, kód beží na úrovni súboru |
| `assets.*` (v onLoad/postLoad) | `json, add, patch, erase, exists, scan, byExtension, origin, bytes, image, frames, sourcePaths, sourceMetadata, get/setConfiguration(Path)` | `assets.patch(path, patchPath)` aplikuje patch súbor |
| `.patch.lua` | Lua patch súbor (JSON aj obrázky) | README OSB „Assets“; podrobný podpis v `assets.md` nie je, overiť v zdrojoch pri zadaní 05 |
| UniverseServer `scriptContexts` | `universe_server.config` → `scriptContexts: {"<meno>": ["/scripts/x.lua"]}`; `init`, `update` každý tick servera, `uninit`; hooky `acceptConnection(clientId)`, `doDisconnection(clientId)` | `StarUniverseServer.cpp:3133–3158`, `hooks.md` |

Čo je v doterajšom texte 2.6 nepresné (pre zadanie 02):

- „universe-scope úložisko … presne to, čo S-A sľuboval“: platí iba pre zápisy zo **servera**; klientsky zápis v co-ope ide na klienta.
- „Kľúče … odporúčané `world.id()`“: vo vanille `world.id()` nie je; na OSB áno.
- Chýba správanie pri poškodenom súbore (ticho prázdne) a to, že limit je za celý mod.
- „`root` existuje v object aj pane kontexte“: správne, ale chýba, že funguje iba pre skripty z assetov a mod sa určuje podľa asset source skriptu (mod `starbound-2.0` a `sb2_q1_q2_storage_test` majú oddelené súbory).

## 3. Vanilla klient na OSB serveri (co-op: hostiteľ OSB, hostia vanilla)

**Áno, s podmienkami** (podľa zdrojov, v hre neoverené):

- Server rozpozná vanilla klienta podľa toho, že nepožiada o kompresiu, a prepne mu sieťové pravidlá na
  `LegacyVersion` (`StarUniverseServer.cpp:2113–2115`, `2240–2248`; `StarNetCompatibility.hpp:10–11`).
  V logu servera je riadok `Awaiting connection info from ... (vanilla client)` (`:2147`).
- Odmietne ho, iba ak má server v konfigurácii `requireLatestVersion: true` (`:2170–2173`).
- Kontrola assetov ako vo vanille: digest klienta sa musí zhodovať s digestom servera, inak
  musí mať server aj klient `allowAssetsMismatch` (`:2180–2188`). OSB server načíta navyše vlastné assety
  (`assets/opensb`), takže digest sa pravdepodobne líši; **overiť v hre**.
- Pre náš mod: na vanilla klientovi chýbajú OSB funkcie, preto všetko OSB musí byť za `type()` guardom
  a zápisy do mod storage na serveri (bod 1.1). Funkcie, ktoré README označuje „requires OpenSB server“
  alebo „server and client must be running OpenStarbound“, vanilla hosť nedostane.

## 4. Preklad cez onLoad (pre zadanie 05, `docs/fu-translation-cs.md` 9)

| | JSON patche (dnes) | onLoad / postLoad skript |
|---|---|---|
| Počet súborov | ~25 500 patch súborov | 1 skript + 1 tabuľka prekladov |
| Odolnosť | patch na chýbajúcu cestu zahodí celý súbor (KI pri `chatOptions`); `test` guard už pridaný | skript preskočí chýbajúci kľúč po jednom |
| Iné mody | vidí stav po patchoch iných modov iba v poradí načítania | `postLoad` vidí finálny stav všetkých zdrojov |
| Vanilla | funguje | **nefunguje**, preto patche musia ostať ako fallback |
| Cena | nič navyše | druhá cesta na údržbu, test na OSB; čas načítania hry (prechod ~124 000 textov) treba zmerať |

Odporúčanie: onLoad iba ako voliteľná cesta na OSB, patche ostávajú pre vanillu; prínos je hlavne odolnosť
voči iným modom, nie výkon.

## 5. Výsledok testu v hre (časť B, tlačidlo [9]), 2026-12-13

Engine: vlastný build forku `DonPerinon/openstarbound` (= upstream `83126b4`), `OpenStarbound Client v0.1.15.1`,
Windows x86_64, single player, FU 6.5.8 + Arcana + Elithian + naše mody. Vyhodnotenie
`local_dev.py results`: `prototypes/results/m0_m3_results_20261213-100428.md`.

| Krok | Výsledok | Z logu |
|---|---|---|
| AVAILABLE | PASS | `root.setModStorage` existuje |
| WRITE (svet A = planéta) | PASS | marker zapísaný a prečítaný |
| LIMIT | PASS | posledná OK 4 090 KB, prvá zlyhala 4 200 KB (= 4 MiB na mod, sedí so zdrojmi) |
| SCOPE (svet B = loď) | PASS, **SHARED** | marker z planéty prečítaný na lodi |
| RELOAD (úplný reštart hry) | PASS | `RESTART_DETECTED: yes`, marker aj 1 MB hodnota celé |
| CLEANUP | PASS | `removed=4 failed=0`, súbor `modstorage/sb2_q1_q2_storage_test.json` má 2 B |

Prvý beh (2026-12-12) zlyhal na `WRITE: FAIL ... only available to scripts loaded from assets`, príčina a oprava
sú v časti 1, bod 6. Po oprave prešli všetky kroky.

Pozorovanie: Smart App Control (Windows 11) blokuje nepodpísaný vlastný build (`SDL3.dll`, `game_tests.exe`);
autor ho vypol. Fork aj vanilla používajú Steam ID 211820, preto nesmú bežať naraz (Steam inak odmietne Play).

### Čo z toho plynie pre S-D (zadanie 02)

- S-D je použiteľný: jeden spoločný stav galaxie pre všetky svety, prežije reštart, zápis je atomický.
- 4 MiB je limit **uložených údajov modu**, nie veľkosti modu (assety FU majú 720 MB a limit nemajú).
  Odhad: stanica 5–20 KB, teda rádovo 200–800 staníc; treba strop na históriu cien a schránky.
  Keď to nebude stačiť: veľké a vzdialené časti nechať v `world.setProperty` (S-B, bez limitu do 5 MB/svet),
  alebo zvýšiť konštantu limitu vo forku (`StarModStorage.cpp`, riadok v `docs/engine-fork.md` sekcia 3).
- Neoverené v hre: co-op (zápis z klientskeho skriptu hosťa ide na jeho počítač) a poškodený súbor
  (načíta sa ako prázdny, viď časť 1).
