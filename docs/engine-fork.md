# Engine fork – OpenStarbound ako cieľový engine (E0–E3)

Design doc pre rozhodnutie z 2026-12-12 (`docs/vision.md`, sekcia Engine). Pravidlo „design before code“ platí aj pre C++: žiadna engine zmena bez riadku v sekcii 3 tohto dokumentu.

## 1. Cieľ

Mod Starbound 2.0 beží na vlastnom forku OpenStarboundu. **Fork je náš engine** (spresnenie autora 2026-12-12): zmeny môžu byť hlboké, upstream PR je voliteľný. Herná logika smie ísť do C++, keď to prinesie hodnotu (simulácia galaxie na serveri, universe tick, cenový model, sieťové zrkadlenie stavu); obsah ostáva data-driven JSON, UI a pravidlá v Lua, lebo tam sa iteruje rýchlejšie. Čo ostáva povinné: riadok v sekcii 3 pred zmenou, test pri zmene, CI build.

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
| F1 | Per-item výkupná cena a dôvod ceny v merchant okne | implementované vo forku, commit a51f1e84 (PR DonPerinon/OpenStarbound#2): `interactData.sellPrices { name: int }` finálna jednotková cena bez `sellFactor`, `items[].priceReason` zobrazený pod popisom v nákupnom tooltipe, čisté funkcie `MerchantPricing` + gtest `merchant_price_test.cpp`, `doc/lua/openstarbound/merchant.md`; bez zmeny protokolu alebo savu | S | áno, všeobecne užitočné |
| F2 | Universe tick: serverový skriptový kontext bez sveta | **existuje upstream, použité**: `universe_server.config` → `scriptContexts`, `init/update/uninit`, hooky `acceptConnection/doDisconnection/overrideWarp`, bindingy `universe`, `celestial`, `root` (`StarUniverseServer.cpp:3141` `startLuaScripts`, `:2378` `updateLua`; `update()` sa volá bez argumentu, dt sa počíta z `os.time()`). Implementácia: `mod/universe_server.config.patch` + `mod/scripts/sb2_universe_host.lua` (zadanie `docs/tasks/engine/03-universe-tick.md`); marker poškodeného storage v `root.get/setConfiguration` | 0 (Lua) | `mod/tests/sb2_universe_host_test.lua` |
| F3 | `world.setProperty` s voliteľným universe scope alebo atomický multi-key zápis | dnešný manifest+checksum vzor je workaround neatomického zápisu | M | možno (mod storage to z časti rieši) |
| F4 | Sieťová správa server → všetci klienti bez entity (`universe.broadcast`, `sendToClient`) | **implementované vo forku, použité**: zrkadlenie stavu frakcií a súhrnu staníc, design `docs/coop-mirror.md`, `mod/scripts/sb2_mirror.lua`, test `mod/tests/sb2_mirror_test.lua` | M | áno |
| F5 | Vlastný typ okna pre mapu sektora (canvas s world súradnicami galaxie) | **odložené** (2026-12-31): mapu pokryje navigačná konzola + F14 (`docs/galaxy-map.md` 11.3) | L | nie |
| F6 | Natívna simulácia galaxie na serveri (`UniverseServer` modul: stanice, konvoje, vplyv, denný krok v C++, Lua len číta a nastavuje pravidlá cez JSON) | Lua jadrá fungujú, ale bežia iba v načítanom svete alebo u hostiteľa; natívny modul ich spustí nad celou galaxiou bez ohľadu na hráčov a bez 1 ms Lua stropu | L–XL | nie |
| F7 | Universe-level sieťový stav (stav frakcií a cien ako sieťovaná universe entita, klienti ho vidia bez spoločného sveta) | zrkadlenie cez entity na spoločnom svete je workaround | L | nie |
| F8 | Tlačidlo modu v Options menu (`scriptPaneButtons` v `optionsmenu.config`: meno callbacku → config script panu, pane dostane `root`, `sb`, `input`, `widget`, `pane`, `config`) | Options menu je natívny `Pane`, tlačidlo s neznámym callbackom zhodí jeho stavbu; mod nemá ako pridať vlastný pane dostupný aj z titulnej obrazovky. Použitie: voľba jazyka prekladu (`sb2Language`, `docs/fu-translation-cs.md` 9.2). Vetva `sb2/language-option`, doc `doc/lua/openstarbound/windowpanes.md` | S (hotové, čaká na in-game test) | áno, všeobecne užitočné |

| F8 | Hook pre tlačidlá modov v okne Options (`scriptPaneButtons`) a voľba jazyka `sb2Language` čítaná cez `assets.getConfiguration` | implementované vo forku (PR DonPerinon/OpenStarbound#3): tlačidlo Jazyk v Options otvára pane `sb2_fu_cs_language`, zmena platí po reštarte; použité v `mod_fu_cs` (PR starbound2.0#5) | S | možno |
| F9 | Export kroniky / denníka udalostí do súboru | **implementované vo forku (vetva `sb2/f9-chronicle-export`)**: `universe.writeExport(name, text)` zapíše do `<storage>/sb2_exports/<name>.txt` (meno zredukované na `[a-z0-9_-]`, max 64 znakov, iba ten priečinok, prípona vždy `.txt`, limit 2 MiB, náhrada cez dočasný súbor), vráti cestu alebo `nil, chyba`; iba serverová tabuľka `universe` (universe kontexty, command processor), nikdy klient; C++ `StarExportWriter` + gtest `sb2_export_writer_test.cpp`. Mod: `/sb2 export` (admin, `docs/diagnostics.md`). Konfigurovateľný limit mod storage ostáva otvorený | S | možno |
| F10 | Ochrana dlaždíc s filtrom zdroja (hráči smú opravovať, nájazdníci nie) | `docs/raids.md` fáza D | S | možno |
| F11 | Boss health bar pre NPC (veliteľ ako boss) | `docs/bosses.md` | S | **implementované vo forku** (PR DonPerinon/OpenStarbound#5, `npc.setDamageBar`), v hre neoverené |
| F12 | Lua callback smrti monštra/NPC pre universe/world skripty | **implementované vo forku (PR DonPerinon/OpenStarbound#5), použité**: world hook `entityDeath(event)` (typeName, uniqueId, worldId, killer*); mod: `mod/worldserver.config.patch`, `sb2_world_deaths*.lua`, `sb2_boss_registry.config`, `docs/bosses.md` 12, test `mod/tests/sb2_boss_death_test.lua`; čaká na test v hre. Univerzum hook nedostane, world skript preposiela cez `universe.sendOwnUniverseMessage` | S | možno |
| F14 | Retained overlay vrstvy v canvas widgete (`canvas:setLayer/setLayerTransform/setLayerVisible/removeLayer`): mriežka buniek s paletou a šachovnicou, okraje 1–2 px, pixelové kruhy, čiarkované čiary, bodky, sprity a štítky rasterizované v C++ v natívnych interface px, prežijú `canvas:clear()` | **návrh**: navigačná konzola je vanilla Lua ScriptPane, ktorý canvas maže a kreslí každý frame; územie po bunkách by v Lua stálo stovky volaní za frame a GL čiary nie sú pixelovo presné; design `docs/galaxy-map.md` 5 (F13 je merchant hráč v `docs/player-trade-loop.md`). **Spevnenie (fork PR OpenStarbound#23, 2027-01-01)** po KI-058: polohy a `transform.origin` sú double, každá vrstva má vnútornú kotvu (prvá poloha, pri \|u\| ≤ 65536 ostáva `{0, 0}` a výstup je bit po bite rovnaký), kotva sa odčíta v double pred škálovaním; každý prevod na px je kontrolovaný (±2^30) a mimo rozsahu hodí Lua chybu s menom vrstvy, položkou a hodnotou namiesto pretečenia int32; sprity, štítky a posun sa kontrolujú už v `setLayer` / `setLayerTransform`, kreslenie po frameoch nehádže. Lua API bez zmeny, `layerStats` má navyše `anchor`; gtest `LargeCoordinatesRenderAtTheRightPixel`, `OutOfRangePixelsRaiseInsteadOfOverflow`; doc `doc/lua/openstarbound/canvaslayers.md` „Precision and range“. Mod naďalej posiela polohy relatívne ku kotve pri kamere (mod PR #62), je to lacnejšie | M | áno, všeobecne užitočné |
| F15 | Tlačidlo modu v okne obchodníka (`interactData.scriptPaneButton = { caption, pane, count }` → ScriptPane so `sourceEntityId`) | MerchantPane je natívny C++ pane bez Lua; zmluvy na dodávky potrebujú vstup na každej ekonomickej stanici bez úprav máp (`docs/delivery-contracts.md` 4.1); vzor F8 | S | možno |
| F16 | `EntityMap`: duplicitné unique id už nezhodí sektor; druhý držiteľ ostane bez indexu, zaloguje sa raz (`sb2/dup-uniqueid`) | v hre 2026-12-31 dva uložené entity s `sb2_station_agent` zhodili načítanie sektora a odpojili hráča | S | áno, odolnosť |
| F17 | Natívna elektrická sieť (graf z drôtov, priority, brownout/blackout, ističe, batérie, Lua `powerGrid.*`, shim `fupower.lua` s hash strážou) | `docs/power-grid-pipes.md` 4 | L | v práci 2026-12-31 (rozhodnutie autora, G0 iba porovnanie) |
| F18 | Čas `update` skriptov po entitách (p50/p95/p99), `/sb2 perf` | `docs/power-grid-pipes.md` 3 | S | plánované (G0, meranie), upstream áno |
| F19 | Fluidné siete: bezskriptové rúry spojené susedstvom, jeden fluid na sieť, tlak = naplnenosť | `docs/power-grid-pipes.md` 6 | L | plánované v2.0 |
| F20 | Silové polia (`FieldRegion`): blok projektilov/nepriateľov s filtrom tímu, kondenzátor; neskôr kvapaliny a atmosféra | `docs/power-grid-pipes.md` 8 | M–L | plánované v1.0 (kopule v2.0) |
| F21 | Terraformačné vlny s rozpočtom za tick a zálohou sveta | `docs/power-grid-pipes.md` 7 | M | plánované v2.0+ |
| F22 | Typ terraformovanej planéty do celestial dát (navigácia, mapa) | `docs/power-grid-pipes.md` 7 | S–M | plánované v2.0+ |
| F23 | `entityDeath` doplní tím obete a typ NPC | `docs/faction-reputation.md` 10 | S | voliteľné, s ďalšou zmenou F12 |
| F24 | Ceny obchodníka podľa hráča (iba ak `world.entityUniqueId` hráča na serveri nefunguje) | `docs/faction-reputation.md` 10 | S | iba ak P1 v hre neplatí |
| F25 | Dočasné objekty systému z Lua (konvoj ako loď na mape systému) | `docs/convoy-escort.md` 10 | M | plánované v0.5+ (fáza C), aj pre 33 |
| F26 | Parametre instance sveta pri warpe | `docs/convoy-escort.md` 10 | S | voliteľné |
| F27 | Odpoveď universe → world (iba ak promise `sendOwnUniverseMessage` nevracia výsledok) | `docs/convoy-escort.md` 10 | S | iba ak overenie zlyhá |
| F28 | Lokalizovaná bublina `{ key, args }`, text dosadí každý klient | `docs/station-gossip.md` 11 | S–M | neskôr (co-op so zmiešanými jazykmi) |
| F29 | `world.entitySay` zo servera bez skriptu entity | `docs/station-gossip.md` 11 | S | iba ak sonda G0 zlyhá |
| F30 | Meno planéty/systému na serveri | `docs/station-gossip.md` 11 | S | voliteľné |
| F31 | `player.inventoryItems()`: celý inventár vrátane kurzora, lišty, vybavenia a rúk | `docs/smuggling.md` 15 | S | iba ak sken inventára v hre nevidí všetko (P1) |
| F32 | Zadržanie hráča pri príchode a okno, ktoré nejde zavrieť bez voľby | `docs/smuggling.md` 15 | S–M | voliteľné, v1.0+ |
| F33 | Cielená nepriateľskosť NPC k vybraným hráčom (`npc.setHostileTo`) | `docs/smuggling.md` 15 | M | pre co-op colnicu a lovcov odmien |
| F34 | Konfigurovateľný limit mod storage (predvolene 32 MiB), bezpečný zápis, `root.modStorageUsage` | `docs/engine-fork.md` (E3) | S | mod napojený 2026-12-31 (`docs/event-log.md` 5.5: limit z enginu, presun denníka, orezávanie); čaká in-game test na builde forku |
| F35 | Odtlačok načítaných assetov za behu (meno, verzia, hash) | `docs/industrial-chains.md` 10 | S | voliteľné |
| F36 | Export zlúčených receptov po všetkých patchoch | `docs/industrial-chains.md` 10 | S | voliteľné |
| F37 | `root.assetJson` so subpath bez výnimky (nil) | `docs/industrial-chains.md` 10 | S | voliteľné |
| F38 | Natívna hlboká kópia JSON (`sb.jsonCopy`) | `docs/galactic-almanac.md` | S | iba ak meranie A0 ukáže kópiu > 2 ms |
| F41 | Overený odosielateľ universe správy: handler dostane `clientId` (`universe.uuidForClient`) | `docs/trading-company.md` | S | odporúčané pre pokladnicu firmy |
| F42 | `player.saveToDisk()`: vynútené uloženie súboru hráča z Lua (max jedno za 2 s, volania sa zlúčia na koniec okna; `player.save()` iba vracia JSON) | `docs/trading-company.md` 4.6 | S | fork PR `sb2/f42-player-save` (gtest `Sb2SaveThrottleTest`); mod napojený (firma, zmluvy, colnica, `save_wait` + 2,5 s pred odoslaním hostovi); čaká merge a in-game test: vklad, kill procesu do 1 s, po reštarte outbox aj peňaženka konzistentné |
| F43 | Značka skupiny pri mene hráča (nameplate, chat prefix) | `docs/trading-company.md` | S–M | voliteľné, v1.0+ |
| F44 | Pohyblivý objekt systému s cieľom, menovkou a farbou (flotila na mape) | `docs/player-power.md` 22 | M | voliteľné |
| F45 | Vlastník stanice v hlavičke okna obchodníka (`interactData.stationOwner`) | `docs/player-power.md` 22 | S | voliteľné |
| F46 | Lua API posádky hráča: `player.crewMembers/removeCrewMember/addCrewMember` | `docs/player-power.md` 22 | S–M | iba ak sonda C0.5 zlyhá |
| F47 | Úprava prostredia sveta za behu: nebezpečenstvá, `airless`, počasie z biómu, zrkadlo do celestial DB | `docs/terraforming.md` 16 | S–M | vo forku (PR OpenStarbound#20), mod ho používa od T1; čaká in-game test |
| F48 | Lenivá premena kvapalín a materiálov po sektoroch, s rozpočtom a preskočením hráčskych dlaždíc | `docs/terraforming.md` 16 | M | plánované (T2/T3) |
| F49 | Odstránenie dočasného objektu systému z Lua a jeho životnosť pri spawne | `docs/convoy-escort-b.md` 12 | S | voliteľné |
| F50 | Neznámy typ objektu systému sa pri načítaní preskočí s logom namiesto zmazania celého systému | `docs/convoy-escort-b.md` 11.3 (S8: neznámy typ → `x_y_z.system` premenovaný na `*.fail`, systém vytvorený nanovo, stratia sa všetky objekty vrátane hráčovej stanice). **Implementované vo forku (PR OpenStarbound#23)**: `SystemWorldServer` pred vytvorením objektu overí typ (`SystemWorld::systemObjectTypeExists`); neznámy typ = jeden `Logger::warn` (uuid, typ, systém), surový JSON objektu ostane v `m_unknownObjects` a `diskStore()` ho zapíše späť do `objects` bez zmeny, takže po opätovnej inštalácii modu sa objekt vráti; nesimuluje sa a klientom sa neposiela. Iné poškodené dáta (chýba `name`, zlé uuid, zlé polia známeho typu) padajú ako predtým do `*.fail`. Bez config prepínača: mení iba prípad, ktorý predtým zmazal celý systém, a dáta drží doslovne. gtest `Sb2SystemUnknownObjects` | S | áno, odolnosť; čaká merge a in-game test |
| F51 | Rádiová správa s tlačidlom akcie („Pripojiť sa“) | `docs/convoy-escort-b.md` 12 | S–M | voliteľné |
| F52 | Dotaz na svety systému z universe skriptu (`universe.systemWorlds`) | `docs/player-power.md` 25 | S | voliteľné (M-C) |
| F53 | Trvalý objekt systému s vlastníkom (orbitálna plošina) a warp do jej inštancie | `docs/player-power.md` 25 | M | voliteľné (M-C) |
| F56 | Neznámy typ entity vo svete (objekt, NPC) sa pri načítaní nezahodí: JSON ostane v sektore a zapíše sa späť (vzor F50), po reinštalácii modu sa vráti | `docs/content-v05.md` 3, 11. Pôvodný stav (overené v kóde): NPC, monštrum, vozidlo neznámeho typu hodí výnimku a `WorldStorage` ho s `Logger::warn` zahodí, pri ďalšom uložení sektora zmizne; objekt neznámeho typu upstream nahradí zástupcom `perfectlygenericitem` s pôvodným JSON v `parameters.genericItemStorage`, ale bez `readStoredData`, takže zástupca stojí na dlaždici (0, 0), nie na pôvodnom mieste; itemy (aj v kontajneroch a na zemi) už engine drží ako `perfectlygenericitem` a vráti ich (nemenené). **Implementované vo forku (PR OpenStarbound#24)**: `EntityFactory::unknownEntityType` pred načítaním entity overí typ (meno objektu aj vnútri zástupcu PGI, druh a typ NPC vrátane reťazca `baseType`, typ monštra, vozidlo, typ stagehandu); neznáma entita sa nenačíta, nesimuluje ani neposiela klientom, jej surový `VersionedJson` sa bez zmeny presunie z úložiska entít sektora do nového záznamu toho istého sektora (typ kľúča `0xB2`, rovnaký formát; engine, ktorý ho nepozná, ho nečíta a nechá v súbore) a prežije ľubovoľný počet uložení; jeden `Logger::warn` na typ a sektor pri každom načítaní sektora. Pri každom ďalšom načítaní sektora sa záznam skontroluje znova: známy typ sa načíta normálne a vráti do úložiska entít (oba záznamy sa menia v tej istej transakcii, entita nie je nikdy v oboch ani v žiadnom). Obsadené miesto: obnovený objekt, ktorého dlaždice medzičasom zabral iný objekt alebo skutočný blok, sa nepoloží (dva objekty sa nikdy neprekryjú), ostane uložený s `Logger::warn` a skúsi sa pri ďalšom načítaní sektora; stratená kotva (vykopaná zem pod objektom) sa nekontroluje, obnovený objekt sa potom správa ako každý objekt bez kotvy (rozbije sa na item). NPC a monštrá sa obnovia na uloženej pozícii bez kontroly. Unique id uložených entít ostane v indexe (hľadanie podľa id načíta správny sektor). Známy typ, ktorý sa aj tak nedá načítať, ostane uložený s `Logger::error` (žiadna tichá strata). Iné poškodené dáta (chýba `name`, chýba pole NPC, neznámy druh entity) zlyhajú a zahodia sa ako predtým. Rastliny a itemy nemenené. Bez config prepínača: mení iba prípad, ktorý predtým dáta zahodil alebo presunul na (0, 0), dáta drží doslovne a bežné svety stojí jedno vyhľadanie kľúča na načítanie sektora. gtest `Sb2WorldUnknownEntities` (4 testy) | M | áno, odolnosť; čaká merge a in-game test |
| F64 | Dočasné uspatie NPC a monštier sveta počas boja (obchodníci, obyvatelia, questové NPC stanice alebo osady) bez zabitia, despawnu a zmeny stavu | `docs/station-assault.md` 3.7.2 a 13, `docs/planet-conquest.md` (obyvatelia osady počas dobytia, sonda PC-P4). Skript nevie entitu vyradiť zo simulácie, dotazov a zobrazenia bez zabitia alebo despawnu; despawn stratí `storage` a unique id perzistentných FU/vanilla NPC. **Implementované vo forku (PR OpenStarbound#25)**: Lua (iba server) `world.setEntitiesDormant(ids, dormant, opts?) -> { ok = [id], skipped = [[id, reason]] }`, `opts = { wakeAfter = s (default 1800, strop 3600, musí byť > 0), tag = string, hidden = bool (default true) }`, chybné opts = Lua chyba bez zmeny; dôvody `skipped`: `not_found`, `not_master` (entitu simuluje klient, napr. zvieratko hráča), `kind:<typ>` (uspať sa dá iba `npc` a `monster`; `kind:player`, `kind:object`, `kind:stagehand`, `kind:projectile` …); opätovné uspatie prepíše opts, prebudenie bdelej entity je `ok`; `world.isEntityDormant(id)`, `world.dormantEntities(tag?)` (zoradené id), `world.entityDormancy(id) -> { tag, hidden, wakeIn }` alebo nil; voľba dotazu `includeDormant = true` pre `entityQuery`, `npcQuery`, `monsterQuery`, líniové dotazy a `world.entities`. Uspatá entita: neprebehne žiadny `update` (skript, AI/behavior, pohyb bez gravitácie, časovače status efektov stoja, nič sa nedobieha po prebudení), hit testy ju preskočia (projektily, melee, výbuchy) aj vzdialené požiadavky na poškodenie od klientov, jej vlastné damage sources neudelia nič, F20 pole ju netlačí, skriptové dotazy ju bez `includeDormant` nevrátia (AI ani turrety ju nevidia), `interact` vráti nič, `world.sendEntityMessage` zlyhá s „Entity is dormant“ (`world.callScriptedEntity` funguje ďalej, `entityExists`/`entityPosition`/`entityType` ju vidia); pri `hidden = true` zmizne klientom ako entita mimo dosahu (EntityDestroy bez smrti) a po prebudení sa znova pošle, klient pripojený počas uspatia ju nedostane; pri `hidden = false` ostane viditeľná a zmrazená. `storage`, inventár, sortiment obchodníka, zdravie, status efekty, unique id a poloha sa nemenia. **Neserializuje sa**: množina uspatých žije iba vo `WorldServer`, pri uložení alebo uvoľnení sektora, reštarte aj páde sa entita zapíše bdelá; záznam drží slabý odkaz na entitu, takže entita, ktorá počas uspatia odíde zo sveta (zabitá, odstránená, uvoľnená so sektorom), sa v ďalšom ticku zabudne a znovu použité entity id uspatie nezdedí. `wakeAfter` je poistka proti zaniknutému directorovi. Log: jeden `info` riadok na volanie (počty, tag), `warn` pri vypršaní `wakeAfter` a pri smrti uspatej entity, `info` pri odchode zo sveta. Cena: nič, kým svet nemá uspatú entitu; inak jedno vyhľadanie v hash mape na entitu a tick a na kandidáta v hit teste a dotaze. Bez config prepínača (nič sa nedeje, kým skript nezavolá API). Doc `doc/lua/openstarbound/entitydormancy.md`. gtest `Sb2EntityDormancy` (7 testov: zmrazenie a obnovenie NPC aj monštra s rovnakým `diskStore` počas uspatia, preskočenia a idempotencia, validácia opts, bez poškodenia / bez dotazov v C++ aj Lua / bez interakcie a správ, `wakeAfter`, odstránenie a znovupoužité id, uloženie počas uspatia + reload = bdelá a uvoľnenie + načítanie = bdelá, skrytie pred pripájajúcim sa klientom a opätovné poslanie po prebudení) | M | možno; čaká merge a in-game sondy S-A6 a PC-P4 |
| E1 | Release balík forku (`scripts/sb2/make_release.py`, CI vstup `sb2_release`, `README-sb2.md`) | build bez zmien kódu enginu, Windows preset `windows-release` | S | nie (iba náš fork) |

Mod storage (upstream OSB, overené v hre 2026-12-13, `prototypes/results/q1d_osb_api.md`): limit 4 MiB na celý mod (`MaxModDataSize`, `StarModStorage.hpp:22`), spoločné pre všetky svety, prežije reštart; mod sa určuje podľa priameho volajúceho, preto volať cez closure vo vlastnom súbore (nie `pcall(root.x)` ani tail call); zvýšenie limitu odložené.

F6 a F7 sú „do extrému“ kandidáti: presun jadier z Lua do C++. Lua moduly `sb2_pricing`, `sb2_market_state`, `sb2_trade_flow`, `sb2_faction_rules` ostávajú referenčná implementácia a testovací oracle (rovnaký vstup, rovnaký výstup), takže port do C++ je overiteľný.

Nekandidáti: fyzika, shadery, 3D, čokoľvek z „Out of scope“ vo vision.md.

## 4. Pracovný postup

- **E0** (autor + lokálny agent): nainštalovať OSB, spustiť `docs/tasks/local-agent-openstarbound.md`. Výstup: AVAILABLE, SCOPE, LIMIT, RELOAD, kompatibilita vanilla klienta.
- **E1** (autor): fork existuje, `https://github.com/DonPerinon/openstarbound` (2026-12-12, upstream `83126b4`). Zadania pre paralelných lokálnych agentov: `docs/tasks/engine/README.md` (01 build+CI, 02 mod storage backend, 03 universe tick, 04 F1 merchant, 05 preklad cez asset skripty, 00 in-game test OSB). Lokálny build podľa README OSB (CMake + vcpkg, Windows). Agent potom: GitHub Actions workflow z upstream prevziať bez zmeny, `docs/engine-fork.md` sekcia 3 doplnená o F1 API návrh, `tools/local_dev.py where` pozná aj OSB inštaláciu.
- **E2** (agent + autor): `sb2_storage` backend `mod_storage` za detekciou `root.setModStorage`; `sb2_economy_day` host v serverovom skripte (stagehand alebo universe tick F2); prvá engine zmena (F1 alebo F2) ako PR upstream.
- **E3** (agent): `tools/release.py --engine <cesta k build výstupu>` zabalí engine + `sb2` + `sb2_fu_cs` + návod `PLAYERS.md` sekcia „Inštalácia pre skupinku“.

## 5. Pravidlá pre fork

1. Vetva `sb2` nad upstream `main`; pri každom upstream release rebase alebo merge, aby sme dostali ich opravy. Ak sa rozídeme natoľko, že to nejde, oddelíme sa vedome a zapíšeme to vo vision.md.
2. Každá zmena: commit `engine: <F#> <čo>`, test (unit v C++ alebo Lua test cez novú API), riadok v sekcii 3. Toto je jediný formalizmus.
3. Upstream PR je voliteľný: ponúkneme, čo je všeobecne užitočné a malé (F1, F2); hlboké zmeny (F6, F7) ostávajú naše.
4. Žiadne zmeny formátu savu alebo sieťového protokolu bez verzie a migrácie; klient a server hlásia nekompatibilitu, nie ticho padajú. Skupinka hrá na jednej verzii z release balíka E3.
5. Kontrolná otázka pri každom release (nie stop kritérium): koľko času išlo do enginu a čo za to skupinka dostala. Rozhodnutie je vedomé.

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
- **Stav**: E0 hotové (Q1d 6/6 v hre na forku), E1 build a release skript (fork PR #1), F1 (fork PR #2), F8 (fork PR #3), F4 (fork PR #4) implementované; F2 použité z upstreamu (mod PR #3, #6). Lokálne spojené vo vetve forku `sb2/dev`, nainštalované v `C:\Users\rasti\sb2_engine`; čaká in-game test a zlúčenie. Aktualizované 2026-12-13.

**Zmeny 2026-12-31 (teraformácia):** F20 dostane pozičné nebezpečenstvá a dýchateľnosť pod kupolou a háčik spotreby plynu; F21 nahradí dopyt na hráčske dlaždice filtrom v `reapplyBiome`; F22 sa zmenší na S a spojí so zrkadlom F47 (`docs/terraforming.md` 3).
