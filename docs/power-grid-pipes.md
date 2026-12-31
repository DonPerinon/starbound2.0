# Elektrická sieť, potrubia, terraformácia a silové polia (`sb2_grid`, `sb2_fluids`, `sb2_terraform`, `sb2_fields`) – návrh

> **Stav:** design v1 (2026-12-31), bez kódu. Pôvod: požiadavka autora „pokročilejšia elektrina, potrubia, logika pokročilej terraformácie a možno silové polia“. Dokument najprv spisuje, čo už má FU a vanilla (sekcia 2), potom chce **merať** (sekcia 3) a až potom navrhuje engine sieť. Platí brzda z `docs/roadmap.md` (nová feature až po overení hlavnej slučky v hre) a pravidlo „design before code“ aj pre C++ (`docs/engine-fork.md`).

Jedna veta: FU stroje, generátory a batérie ostávajú presne tie isté a volajú to isté Lua API, ale sieť medzi nimi počíta engine raz za zmenu alebo raz za sekundu, nie každý objekt každý tick; nad tým pribudnú priority spotrebičov, čitateľný prehľad siete, väzba paliva na náš trh a neskôr potrubia, terraformačné projekty a silové polia napájané zo siete.

Súvisiace: `docs/vision.md` (pillar FU-Native, Engine), `docs/engine-fork.md` (F2, F4, F10, F12, sekcia 3), `docs/economy-system.md` 2.5 (availability, nedostatok, blokáda), `docs/commodities.md` (kategória `fuel`), `docs/event-log.md` (register typov, závažnosť, stropy), `docs/raids.md` (holding, `defense_snapshot`, F10), `docs/auto-stations.md`, `docs/coop-mirror.md`.

## Out of scope tohto dokumentu

- Zmena FU balansu: výkon generátorov, kapacita batérií, spotreba strojov, recepty, ceny itemov v `.item`/`.object`. Všetky čísla FU ostávajú. Nové pravidlá (priority, istič) platia iba tam, kde ich hráč použije, a defaultne nič neubudnú.
- Nová fyzika: plyny ako simulované bunky vo svete, tlak kvapalín v dlaždiciach, tepelná simulácia. Plyn a „atmosféra“ sú abstraktné čísla, nie bunky.
- Prepis FU item siete (kheAA). Item logistika ostáva FU; pridávame iba prehľad.
- Vlastné nové biómy. Terraformácia končí v biómoch, ktoré už FU/vanilla majú.
- PvP, nájazdy hráča na hráča, persistent servery (vision.md).
- Obsahový dizajn spritov a ikon; tu sú iba potrebné objekty a ich úloha.

---

## 1. Ciele

| Cieľ | Princíp |
|---|---|
| Hráč vidí jedným pohľadom: koľko sieť vyrába, koľko spotrebúva, koľko je v batériách, čo vypadne ako prvé a prečo | Transparent depth, Player legibility |
| Hĺbka cez rozhodnutia: priority spotrebičov, záloha v batériách, zásoba paliva, ističe, nie cez skryté čísla | Learning curve is a feature |
| Každý FU stroj, generátor, batéria a senzor funguje bez úpravy jeho súboru; bez forku alebo pri vypnutí sa mod správa presne ako FU | FU compatibility first, No silent failures |
| Veľká základňa nestojí viac ako malá: cena siete rastie s počtom zmien, nie s počtom objektov × tickov | Performance < 1 ms na entitu, lazy evaluation |
| Palivo generátorov je tovar na našom trhu: blokáda zdražie urán, výpadok sa zapíše do denníka | Living Economy, Emergent storytelling |
| Potrubia, terraformácia a polia stoja na tej istej sieti (spotrebiče s prioritou), nie sú to tri ďalšie systémy s vlastnou elektrinou | jeden systém, viac použití |
| Čísla, triedy priorít, palivá, fluidy, etapy terraformácie sú v JSON | Data-driven, modovateľnosť |

---

## 2. Čo už existuje vo FU a vanille (inventúra)

Overené čítaním `C:\Users\rasti\fu_unpacked`, `C:\Users\rasti\sb_vanilla_unpacked` a `C:\Users\rasti\openstarbound\source` (2026-12-31). „Predpoklad“ = neoverené, sekcia 2.8.

### 2.1 Elektrina FU: knižnica `/scripts/fupower.lua`

Aktuálna FU elektrina je `scripts/fupower.lua` (tabuľka `power`). Starší `objects/power/isn_sharedpowerscripts.lua` (`isn_canSupplyPower`, `isn_isPowerPassthrough`, `isn_getCurrentPowerInput`, `isn_requiredPowerValue`) v súboroch ešte je a niektoré objekty ho stále `require`-ujú, ale tok energie riadi `fupower.lua`; parametre `isn_requiredPower`, `isn_batteryCapacity`, `isn_powerSupplier` sa používajú ako dátové polia.

| Pojem | Ako to FU robí | Súbor |
|---|---|---|
| Typ objektu | parameter `powertype`: `output` (generátor), `battery`, `input` (spotrebič), `relay` (vodič/vypínač) | `.object` súbory, `power.init()` |
| Jednotky | výkon v W (`power.setPower(W)`), energia v J; za update generátor vyrobí `storage.energy = W × dt` | `fupower.lua:43-51` |
| Topológia siete | **flood-fill cez drôty v Lua**: `power.onNodeConnectionChange` rekurzívne volá `world.callScriptedEntity(id, 'isPower')` a `power.onNodeConnectionChange` na susedoch, zostaví `entitylist = { output, battery, all }` a rozošle ju všetkým (`updateList`); strop rekurzie 100 | `fupower.lua:105-178` |
| Prepočet topológie | `power.kick()` každých ~10 pulzov (pulz = 1 s) a pri zmene počtu spojení | `fupower.lua:12-37` |
| Vodič `fu_conduit` (`powertype: relay`) | **každú sekundu** volá celý flood-fill a navyše prepočet u každého suseda (`onInputNodeChange`); vstup 1 je vypínač (`storage.on`) | `objects/power/fu_conduit/fu_conduit.lua` |
| Spotreba | `power.consume(J)`: ak `getTotalEnergy() >= J`, odoberá postupne z bufferov generátorov a potom batérií (`callEntity(..., 'power.remove', e)`), vracia `true/false`; **kto skôr zavolá, ten berie**, žiadne priority | `fupower.lua:55-88` |
| Nabíjanie batérií | generátor každý update posiela nespotrebovaný buffer do batérií (`sendPowerToBatteries`, `power.getStorageLeft`, `power.receivePower`) | `fupower.lua:90-103` |
| Batéria | `isn_battery.lua`: kapacita `isn_batteryCapacity`, výdaj bez limitu (`setPower(getStoredEnergy())`), výstupné uzly „má energiu ≥ 10 %“ a „plná“, náboj sa pri rozbití uloží do itemu (`isnStoredPower`) | `objects/power/isn_battery.lua` |
| Generátor na palivo | `scripts/fugenerator.lua`: palivo zo slotu 0, `acceptablefuel { item: sekundy }`, „heat“ 0–100 stúpa/klesá 5/s, výkon podľa tabuľky `heat[]`; vstup 1 = zapnúť/vypnúť | `scripts/fugenerator.lua` |
| Senzory | `isn_powersensor`, `fu_powersensorlarge`, `fu_rechargesensor` (`powertype: input`) | `objects/power/` |

Čo z toho plynie:

- Bez forku sieť **neexistuje ako objekt**: každý člen drží vlastnú kópiu zoznamu a počíta ju sám. Náklad rastie zhruba ako (počet členov × veľkosť siete) za každý `kick` a (počet vodičov × veľkosť siete) každú sekundu, plus `consume` robí 2 volania `callScriptedEntity` na každý generátor a batériu pri každom odbere. Či to v praxi bolí, rozhodne meranie (sekcia 3), nie tento odhad.
- Výpadok už má prirodzený tvar: FU stroj, ktorému `power.consume` vráti `false`, jednoducho nepracuje. Priority sa preto dajú urobiť **bez zmeny FU strojov**, iba tým, kto dostane `true`.
- FU nemá preťaženie, istič, priority ani prehľad siete. Jediná čitateľnosť sú senzory a popis batérie.

#### Generátory (výber, čísla z `.object`)

| Objekt | Zdroj | Výkon | Súbor |
|---|---|---|---|
| `isn_solarpanel`, `fu_solararray`, `fu_solararrayadv`, `fu_nocturnarray` | svetlo / noc (`powerLevel` 1.0 / 2.5) | podľa svetla | `objects/power/isn_solarpanel.lua`, `isn_nocturnpanel.lua` |
| `fu_windarray` (`isn_windarray`) | vietor | podľa vetra | `objects/power/fu_windarray/` |
| `isn_thermalgenerator` | palivo: `coalore` 8 s, `solidfuel` 12, `liquidoil` 10, `liquidfuel` 10, `methanol` 9, `fu_hydrogen` 9, `liquidmechfuel` 15, biopalivá 10–20, drevo, `supermatter` 25 | 3–12 W | `objects/power/isn_thermalgenerator/` |
| `fu_alternatorgenerator` | palivo (fugenerator) | 1–4 W | `objects/power/fu_alternatorgenerator/` |
| `fu_quantumgenerator` | palivo | 5–20 W | `objects/power/fu_quantumgenerator/` |
| `braingenerator` | palivo | 6–60 W | `objects/power/braingenerator/` |
| `hydraulicdynamo` | `corefragmentore`, `liquidlava`, `liquidnitrogenitem`, `liquidironfu`, `volatilepowder`, `scorchedcore` | 4–7 W na slot | `objects/power/hydraulicdynamo/` |
| `isn_fissionreactornew` | `uraniumrod` 20, `plutoniumrod` 30, `neptuniumrod` 40, `thoriumrod` 50, `enricheduranium` 60, `enrichedplutonium` 70, `deuterium`, `tritium`, `liquidirradium`, `solariumstar`, `ultronium`, `schrodingerscat`; 6 slotov, radiácia | 10–360 W | `objects/power/isn_fissionreactornew/` |
| `makeshiftreactor`, `makeshiftreactor2` | `fu_hydrogen`, `tritium`, `helium3gasliquid`, `deuterium`, `solariumstar`, … | 15–165 W na palivo | `objects/power/makeshiftreactor/` |
| `skathfusionreactor` (`fusionreactor.lua`), `precursoromegagenerator` | fúzia / precursor | vysoký | `objects/skath/…`, `objects/minibiome/precursor/…` |

#### Batérie

`isn_battery_t0` 350 J, `t1` 1000, `t2` 2500, `t3_ceru` 4000, `t3_fero` 8000, `t4_fero` 18000, `brainbattery` 5000, `precursorbattery1` (`objects/power/isn_battery_t*/`).

#### Spotrebiče (výber)

`isn_arcsmelter` 100 W, `fu_blastfurnace` 50, `electricfurnace` 12, `centrifuge` 24, `centrifuge2` 36, `isn_powdersifter` 40, `fu_rockcrusher` 30, `fu_liquidmixer` 15 J/akcia, `fu_liquidcondenser` 15, `isn_atmoscondenser` 50, `quantumextractor` 60, `mfgstation` 140, `psioniclab` 100, `isn_atmosregulator` 120 / `…new` 220 / `…warped` 320, `fu_atmosfilter` 100, hydroponické a growing tray 1–4, `extractionlab`, `mechrepairpod`, `isn_radiostationnew` 50, addony colony systému 2 (`objects/colonysystem2/addons/*`). Všetky volajú `power.consume` (zoznam: `grep "power.consume("`).

### 2.2 Transport predmetov: kheAA (súčasť FU)

| Objekt | Úloha | Súbor |
|---|---|---|
| `kheAA_containerLink`, `kheAA_containerLink2`, `kheAA_deedLink` | pripojí kontajner / deed do siete | `objects/kheAA/kheAA_containerLink/` |
| `kheAA_router`, `kheAA_repeater` | smerovanie, predĺženie siete | `objects/kheAA/kheAA_router/`, `kheAA_repeater/` |
| `kheAA_terminal` | prehľad a výber z celej siete | `objects/kheAA/kheAA_terminal/`, `interface/kheAA/` |
| `kheAA_grabber*`, `kheAA_spout`, `kheAA_dropper` | zber a výhoz itemov | `objects/kheAA/` |
| `kheAA_quarry*`, `kheAA_pump*` | ťažba blokov / čerpanie kvapalín do itemov (`liquidLib`) | `objects/kheAA/kheAA_quarry/`, `kheAA_pump/` |
| `kheAA_itemsensor`, `kheAA_capacitySensor` | logika podľa obsahu | `objects/kheAA/` |
| smartbox `halver`, `splitter`, `comparer`, `singular` | filtre a delenie | `objects/smartbox/` |

Sieť sa skladá cez drôty a dátové uzly (`kheAA_inDataNode`, `kheAA_outDataNode`) a hýbe predmetmi cez `scripts/kheAA/transferUtil.lua` (`throwItemsAt`, `zoneAwake` s `world.loadRegion`). Stroje FU (generátory, centrifúgy) majú `transferUtil.loadSelfContainer()` priamo v sebe. **Item logistiku FU má.** Nový item transport by bol duplikát.

### 2.3 Kvapaliny a plyny

| Čo | Ako | Súbor |
|---|---|---|
| Kvapalina ako item | `liquidLib`: item ↔ liquid id cez `root.liquidConfig(...).config.itemDrop`, 1 item = 1 jednotka hladiny (predpoklad P5) | `scripts/kheAA/liquidLib.lua` |
| Čerpadlá do itemov | `kheAA_pump`, `_iron`, `_titanium`, `_densinium` (excavator, hĺbka) | `objects/kheAA/kheAA_pump/` |
| Pumpa „in/out“ | `pumpinfu`, `pumpoutfu`, `pumpoutpressurefu` („Pressurizes released liquids“), elder varianty; vstupná pumpa nasaje, výstupná prepojená drôtom vypustí | `objects/wired/pumps/` (`fuPumpOutput.lua`) |
| Senzor | `swtjc_wp_advancedliquidsensor` | `objects/wired/liquidsensor/` |
| Spracovanie | `fu_liquidmixer` (mieša), `fu_liquidcondenser` (vyrába), `isn_atmoscondenser` (zo vzduchu podľa biómu: plyny a kvapaliny ako itemy) | `objects/power/fu_liquidmixer/`, `fu_liquidcondenser/`, `isn_atmoscondenser/` |
| Plyny | iba itemy (`fu_hydrogen`, `helium3gasliquid`, `liquidnitrogenitem`, …); svet nemá plynnú simuláciu | – |
| Svetová simulácia kvapalín | engine: `LiquidStore { liquid, level, pressure, source }`, bunkový engine, krok `liquidUpdate` vo fidelity configu, API `world.spawnLiquid`, `world.destroyLiquid` | `StarLiquidTypes.hpp`, `StarWorldServer.cpp:1040`, `StarWorldLuaBindings.cpp:768` |

Potrubia ako sieť (rúra, nádrž, prietok) FU **nemá**. Kvapaliny sa prenášajú ako itemy v kheAA alebo „teleportom“ medzi pumpami.

### 2.4 Terraformácia

| Čo | Ako | Súbor |
|---|---|---|
| Vanilla terraformer | `world.pregenerateAddBiome` → `world.addBiomeRegion(pos, biome, "largeClumps", size)` → pri ďalšej aktivácii `world.expandBiomeRegion`; keď pokrytie ≥ `planetTypeChangeThreshold` (0.5 šírky sveta), `world.setPlanetType(type, biome)` a `world.setLayerEnvironmentBiome`; stráženie vzdialenosti cez world property `activeTerraformers` | `sb_vanilla_unpacked/objects/terraformer/terraformer.lua` |
| FU terraformery | ~22 variantov (`terraformerbog`, `…arboreal`, `…desertwastes`, `…infernus`, `…tabularasa`, `…protoworld`, …), ten istý vanilla skript, iné `terraformBiome` / `terraformPlanetType` | `fu_unpacked/objects/terraformer/*.object` |
| FU microformery | ~40 variantov, lokálny bióm (`terraformSize` 400, napr. `microformerhotsprings`) | `fu_unpacked/objects/microformer/*` |
| Engine | `addBiomeRegion` označí sektory `triggerTerraformSector` a pri ďalšom generovaní ich prepočíta `terraformSector`; `setPlanetType` prepíše `TerrestrialWorldParameters` (počasie, farby oblohy, `airless`, **`environmentStatusEffects = {}`**, `terraformed = true`) a pošle layout klientom | `StarWorldServer.cpp:1553-1640`, `StarWorldStorage.cpp:187, 628` |
| Atmosféra lokálne | `isn_atmosregulator*` (status efekt `isn_atmosprotection` v dosahu `range` 500, 120–320 W), `fu_atmosfilter` | `objects/power/isn_atmosregulator/`, `fu_atmosfilter/` |
| Počasie | `fu_weatherbeacon` iba **hlási** svetlo a vietor pre solárne a veterné zdroje, nemení počasie | `objects/power/fu_weatherbeacon/` |

Dnešná terraformácia je okamžitý predmet: polož, aktivuj, počkaj sekundy. Neexistuje stav planéty (atmosféra, teplota, obývateľnosť) ani projekt, ktorý by potreboval energiu a suroviny priebežne.

### 2.5 Silové polia

| Objekt | Čo robí | Čo nerobí | Súbor |
|---|---|---|---|
| `pilch_shieldgenerator` („Field Generator“, aj `…asteroid`) | v obdĺžniku z markerov nastaví vlastný `dungeonId` (rozsah 30877–45877) a cez neho `world.setTileProtection`, `world.setDungeonBreathable`, `world.setDungeonGravity`; ovládanie drôtom | neblokuje projektily, monštrá ani kvapaliny; nemá spotrebu | `fu_unpacked/objects/pilch_shieldgenerator/` |
| vanilla `shieldgenerator` | prepína ochranu dlaždíc dungeonu (`world.setTileProtection`) | to isté | `sb_vanilla_unpacked/objects/wired/shieldgenerator/` |
| gravitačné zóny, `gravgen`, `antigravgen`, `precursorforcelift` | `objectType: physics`, sily cez `physicsForces` | neblokujú | `fu_unpacked/objects/wired/gravzone/`, `generic/gravgenerator/` |
| `fieldgen` („Field Generator“ v `objects/power/fu_fieldgenerator/`) | dekorácia (npcToy, truhlica 16 slotov) | nič | `fieldgen.object` |
| `isn_atmosregulator` | ochrana pred prostredím v dosahu | neblokuje | viď 2.4 |

Pole, ktoré **zastaví streľbu, nepriateľov alebo kvapalinu a berie energiu**, vo FU ani vanille nie je. Najbližšie fyzikálne stavebné kamene enginu: `object.setMaterialSpaces` s metamateriálom `ObjectSolidMaterialId` (65500, `StarMaterialTypes.hpp:31`, blokuje pohyb aj kvapaliny, obojsmerne a bez rozlíšenia tímu), `physicsCollisions` fyzikálnych objektov (`StarPhysicsObject.cpp`).

### 2.6 Fakty z forku, na ktorých návrh stojí

| Fakt | Kde | Význam |
|---|---|---|
| `WireProcessor::process` načítava **celú drôtovú sieť naraz** (rekurzívne načíta sektory, zjednotí TTL sektorov siete) | `StarWireProcessor.cpp:13-130` | sieť je v enginu už dnes jednotka „žije alebo nežije spolu“; graf siete je lacné postaviť na tom istom mieste |
| Kroky servera majú frekvenciu z `worldserver.config` fidelity (`shouldRunThisStep("wiringUpdate")`, `liquidUpdate`, …) | `StarWorldServer.cpp:1010, 1897` | nový krok `powerGridUpdate` s frekvenciou v JSON, bez hardkódu |
| World skriptové kontexty (`m_scriptContexts`) bežia v update servera | `StarWorldServer.cpp:1006` | hlásenia do universe idú tou istou cestou ako F12 |
| Lua profiler: `scriptProfilingEnabled` v konfigurácii, pri vypnutí `LuaRoot` zapíše `<dátum>.luaprofile` (funkcia, zdroj:riadok, self/total čas, strom volaní) | `StarLuaRoot.cpp:41-86`, `StarRootLoader.cpp:79` | meranie bez zmeny kódu (sekcia 3) |
| Debug hodnoty `server_<id>_entities`, `_active_liquid`, `_lua_mem` cez `LogMap` | `StarWorldServer.cpp:1103-1106` | vzor pre našu metriku času skriptov |
| `world.setDungeonBreathable/Gravity`, `setTileProtection`, `loadRegion`, `pregenerateAddBiome`, `setPlanetType`, `setLayerEnvironmentBiome`, `spawnLiquid`, `destroyLiquid` | `StarWorldLuaBindings.cpp:431-526, 768` | všetko, čo terraformácia a kupola potrebujú na prvú verziu, už existuje |

### 2.7 Predpoklady (overiť testom alebo čítaním)

| # | Predpoklad | Prečo na ňom záleží | Ak neplatí |
|---|---|---|---|
| P1 | Súbor s rovnakou cestou v neskôr načítanom mode (`includes` FU) prekryje `/scripts/fupower.lua` | shim siete (4.7) | OSB `onLoad` asset skript, ktorý obsah nahradí; alebo engine binding bez shimu (FU volania `power.*` zachytí C++ cez pre-require hook) |
| P2 | Všetky FU objekty so sieťou používajú `fupower.lua` (nie vlastnú kópiu logiky) | úplnosť siete | zoznam výnimiek v `sb2_grid.config` → takéto objekty ostanú v starom režime a panel ich označí „mimo siete“ |
| P3 | `terraformSector` prepíše iba nezmenené (generované) dlaždice, stavby hráča ostanú | bezpečnosť terraformácie | etapa „premena“ iba mimo okruhu holdingu + záloha sveta (F21) |
| P4 | Po `setPlanetType` navigácia a celestial databáza ukazujú **starý** typ planéty | terraformovaná planéta má byť viditeľná na mape | F22 (sync celestial) |
| P5 | 1 kvapalný item = 1.0 hladiny dlaždice | prevod potrubie ↔ svet | koeficient v `sb2_fluids.config` |
| P6 | `callScriptedEntity` z C++ do Lua kontextu objektu je pár µs | rozpočet synchronizácie batérií | synchronizovať batérie iba pri uložení a pri `die` |

---

## 3. Najprv meranie (G0)

Engine sieť je L práca. Robí sa, iba ak meranie ukáže, že FU elektrina vo veľkej základni stojí reálny čas, alebo ak priority a prehľad (sekcia 4) bez enginu nejdú lacno.

### 3.1 Nástroje

| Nástroj | Čo dá | Cena |
|---|---|---|
| `scriptProfilingEnabled: true` v `starbound.config` forku | `.luaprofile` po odchode zo sveta: čas po funkciách a súboroch (`/scripts/fupower.lua`, `fu_conduit.lua`, `isn_battery.lua`, `fugenerator.lua`) | žiadny kód; profiler sám spomaľuje, preto berieme **podiel**, nie absolútne ms |
| F18 (nový, S): engine meria čas `update` každého skriptovaného objektu (`std::chrono` okolo volania), agreguje podľa cesty skriptu, raz za 10 s zapíše `LogMap` `server_<id>_script_ms` a top 10 skriptov; príkaz `/sb2 perf` vypíše p50/p95/p99 na entitu | presne „ms na entitu za tick“, ktoré je náš tvrdý strop | pár desiatok ns na update, vypínateľné |
| `utility/world_benchmark.cpp` v OSB | opakovateľný beh sveta s profilom | existuje, treba iba scenár |

### 3.2 Referenčné základne

Admin príkaz (alebo uložený svet v `prototypes/`) postaví tri základne na kópii sveta:

| Scenár | Generátory | Batérie | Spotrebiče | Vodiče `fu_conduit` | Typické pre |
|---|---|---|---|---|---|
| S | 4 (solár, termál) | 2 | 10 | 4 | prvá kolónia |
| M | 12 (fission, termál, solár) | 8 | 40 | 20 | FU veterán po 200 h |
| L | 30 | 20 | 120 | 60 | megazákladňa |

### 3.3 Metriky

1. Priemerný a p99 čas serverového ticku s elektrinou a bez nej (rovnaká základňa, generátory vypnuté drôtom).
2. Podiel FU power súborov v `.luaprofile`.
3. p99 času `update` jedného objektu (F18), najmä `fu_conduit` a batérie.
4. Počet `callScriptedEntity` za sekundu (počítadlo v F18).

### 3.4 Rozhodovacie pravidlo

| Výsledok na scenári M | Rozhodnutie |
|---|---|
| FU power ≥ 1 ms na tick spolu, alebo ktorýkoľvek objekt p99 ≥ 1 ms | **engine sieť (G2, F17)** je oprava výkonu aj základ features |
| 0,3–1 ms | engine sieť, lebo Lua varianta priorít by pridala ďalší flood-fill nad už drahý základ |
| < 0,3 ms aj na scenári L | **Lua varianta G2-L**: shim `fupower.lua` zvolí jedného „správcu siete“ (objekt s najnižším id) a ten raz za sekundu počíta bilanciu a priority; engine iba F18. Prechod na F17 neskôr bez zmeny dát (rovnaký config, rovnaké UI) |

Výsledok sa zapíše do `prototypes/results/grid_perf.md` a rozhodnutie do sekcie 16 tohto docu.

---

## 4. Engine sieť (G2, kandidát F17)

### 4.1 Princíp

- FU objekty sa nemenia. Ich skripty volajú stále `power.setPower`, `power.consume`, `power.getTotalEnergy`, batéria `power.receivePower` atď.
- Mení sa **implementácia** tabuľky `power`: shim `fupower.lua` (P1) pri dostupnom engine API deleguje do C++, inak beží pôvodný FU kód bez zmeny.
- Engine drží **graf siete** a raz za zmenu topológie alebo raz za `powerGridUpdate` (default 1 s) spočíta bilanciu celej siete. Objekt pri `consume` iba odpočíta zo svojho pridelenia (O(1), bez volaní iných entít).

### 4.2 Graf siete

| Pravidlo | Detail |
|---|---|
| Uzol | objekt s parametrom `powertype` (a objekty zo zoznamu výnimiek v configu) |
| Hrana | drôtové spojenie (vstup aj výstup, neorientované, ako FU flood-fill) |
| Prechodnosť | `relay` s vypnutým vstupom 1 (`storage.on = false`) hranu preruší; ne-power objekty (napr. kheAA) sieť nespájajú, rovnako ako vo FU |
| Komponent | súvislý podgraf = jedna sieť s `network_id` (stabilné: najmenšia pozícia uzla v sieti) |
| Prepočet topológie | pri zmene drôtu, položení/rozbití uzla, prepnutí relé (dirty flag), nie periodicky; postaví sa v `WireProcessor` prechode, keď je sieť načítaná celá |
| Čiastočne načítaná sieť | `WireProcessor` načítava sieť celú; ak sa to nepodarí, sieť je `partial`, bilancia sa nepočíta a stroje dostanú pridelenie z poslednej úplnej bilancie najviac `partial_grace_s` (10 s), potom 0. Panel: „sieť nie je celá načítaná“ |

### 4.3 Bilancia (raz za `powerGridUpdate`)

1. **Výroba** `S` = súčet `setPower` generátorov (W).
2. **Dopyt** každého spotrebiča `d_i`: kĺzavý priemer žiadostí `consume` za `demand_window_s` (5 s) prepočítaný na W; nový alebo nečinný spotrebič bez histórie má `d_i` = `isn_requiredPower` z configu objektu. Panel ukáže „odhad z posledných 5 s“.
3. **Batérie**: dostupný výdaj `B_out` = uložená energia / interval (FU nemá limit výdaja, my tiež nie, sekcia 16 otázka 3); voľná kapacita `B_in`.
4. Spotrebiče sa zoradia podľa **triedy priority** (4.4), v triede podľa ručného poradia, potom podľa `entityId` (deterministicky).
5. Prideľovanie: kým `zvyšok = S + B_out − Σ pridelených ≥ d_i`, spotrebič dostane `d_i`. Kto sa nezmestí, dostane **0** (nie pomernú časť): FU stroj s polovičnou energiou by aj tak zlyhal na `consume` a zbytočne by blikal; radšej plne beží menej strojov.
6. Prebytok `S − Σ pridelených` nabije batérie (v poradí podľa priority batérií, potom rovnomerne); zostatok sa zahodí ako vo FU.
7. Ak sa siahlo do batérií, odpočíta sa z nich skutočne odobratá energia na konci intervalu (nevyčerpané pridelenie sa vráti).

Pridelenie je rozpočet v J na interval. `power.consume(J)` vráti `true` a odpočíta, ak rozpočet stačí; inak `false`. `power.getTotalEnergy()` vráti zvyšok rozpočtu (FU stroje ním testujú pred spotrebou). Sémantika pre stroj je teda tá istá ako vo FU.

### 4.4 Priority

| Trieda (`class`) | Default pre | Poradie vypínania |
|---|---|---|
| `life` (podpora života) | `isn_atmosregulator*`, `fu_atmosfilter`, `sb2` kupoly | posledná |
| `defense` | `sb2` silové polia, turrety s napájaním (ak nejaké FU má), senzory | |
| `production` | huty, centrifúgy, extraktory, `mfgstation`, pumpy | |
| `farming` | growing tray, hydropónia, `communitygarden` | |
| `comfort` | rádio, kolóniové addony, dekorácie s odberom | prvá |

- Default trieda sa určí z `sb2_grid.config`: najprv podľa `objectName`, potom podľa `colonyTags` objektu, inak `production`.
- Hráč môže triedu a poradie zmeniť v paneli siete. Uloží sa ako parameter objektu `sb2_grid = { class, order }` (`object.setConfigParameter`, putuje s objektom, prežije uloženie). Ak FU objekt parameter nepozná, nič sa nestane.
- Batérie majú vlastnú prioritu nabíjania (`charge_order`), default rovnomerne.

### 4.5 Batérie

- Náboj ostáva v `storage.storedenergy` batérie (FU ho potrebuje pri `die()` na item s nábojom a v popise). Engine drží pracovnú kópiu a zapisuje ju späť: na konci každej bilancie, v ktorej sa náboj zmenil o ≥ 1 %, pri uložení sveta a pred `die` (jedno volanie do Lua batérie, nie per tick).
- Výstupné uzly batérie (≥ 10 %, plná) a animácia meradla ostávajú FU kód; dostanú hodnotu z pracovnej kópie.
- Panel ukáže „batérie vydržia ~X min pri aktuálnom deficite“.

### 4.6 Stavy siete: normál, brownout, blackout, preťaženie

| Stav | Definícia | Čo sa stane | Čo hráč vidí |
|---|---|---|---|
| `ok` | všetky `d_i` pridelené bez batérií | – | zelená |
| `on_battery` | pridelené všetko, ale z batérií | batérie klesajú | žltá + odhad výdrže |
| `brownout` | nie všetky `d_i` pridelené | vypnuté spotrebiče od triedy `comfort` hore | oranžová, zoznam vypnutých s triedou a dôvodom („chýba 140 W“) |
| `blackout` | `S = 0` a batérie prázdne, alebo nepridelené nič | všetky stroje stoja | červená |
| `trip` | prúd cez náš istič `sb2_grid_breaker` > menovitá hodnota dlhšie ako `trip_delay_s` | istič rozpojí svoju vetvu (hrana prerušená), treba ho ručne zapnúť | ikona ističa, dôvod a čas |

**Hysteréza proti blikaniu**: vypnutý spotrebič sa zapne, až keď je rezerva ≥ `restore_margin` (10 %) počas `restore_delay_s` (3 s); obnovuje sa po jednej triede za bilanciu (postupný nábeh). Vypínanie je okamžité.

**Preťaženie** existuje iba na našich ističoch. FU vodiče a generátory nemajú limit a nedostanú ho (FU balans). Kto chce preťaženie a ochranu, postaví istič; kto nie, hrá ako vo FU.

### 4.7 Mapovanie FU API na engine

| FU volanie | V režime engine | V režime fallback |
|---|---|---|
| `power.init()` | registrácia uzla s `powertype`, triedou a `isn_requiredPower` | pôvodné |
| `power.update(dt)` | bez flood-fillu; batéria iba aktualizuje vstupy z pracovnej kópie | pôvodné |
| `power.setPower(W)` | výroba generátora / výdaj batérie | pôvodné |
| `power.consume(J)` | odpočet z pridelenia, `true/false` | pôvodné |
| `power.getTotalEnergy(excl)` | zvyšok pridelenia (s batériami / bez) | pôvodné |
| `power.getEnergy`, `power.remove` | lokálne nad pridelením | pôvodné |
| `power.receivePower`, `getStoredEnergy`, `setStoredEnergy`, `setMaxEnergy`, `getMaxEnergy`, `getStorageLeft` | batéria nad pracovnou kópiou | pôvodné |
| `power.kick`, `power.onNodeConnectionChange`, `onNodeConnectionChange`, `updateList` | iba označí sieť ako dirty | pôvodné |
| `isPower()` | vráti `powertype` / stav relé ako vo FU (FU senzory a cudzie skripty ho volajú) | pôvodné |
| `callEntity(id, 'power.xxx')` z iných FU skriptov | funguje, lebo shim funkcie definuje v každom objekte | pôvodné |

Nové Lua API forku (iba návrh mien, detail v podsekcii F17): `powerGrid.available()`, `powerGrid.register(cfg)`, `powerGrid.setSupply(W)`, `powerGrid.request(J)`, `powerGrid.budget()`, `powerGrid.battery(...)`, `powerGrid.networkInfo(entityId)` (pre panel), `powerGrid.setClass(entityId, class, order)`.

### 4.8 Prehľad siete (UI)

Kde: nový objekt **`sb2_grid_monitor`** (nástenný terminál, vanilla štýl, tier 2) pripojený drôtom do siete, a záložka „Sieť“ v termináli holdingu (`sb2_colony_charter`, `docs/raids.md`). Bez forku monitor ukáže iba „engine sieť nie je k dispozícii, FU režim“ a súčty, ktoré vie zistiť lacno (počty objektov).

| Prvok | Obsah |
|---|---|
| Hlavička | `Výroba 420 W • Spotreba 380 W • Batérie 61 % (12 400 / 20 300 J) • Stav: na batériách, vydrží ~34 min` |
| Pruh bilancie | výroba po typoch zdroja (solár, termál, fission) vs. dopyt po triedach |
| „Čo vypadne prvé“ | zoradený zoznam spotrebičov od prvého vypínaného: meno FU objektu, trieda, W, „vypne sa pri deficite > 40 W“ |
| Generátory | výkon, palivo v slote, **„palivo vydrží ~2 h 10 min“**, cena paliva na najbližšej známej stanici (sekcia 5) |
| Udalosti | posledných 5 zmien stavu siete (brownout 14:32, obnova 14:35, istič „Huta“ vypadol) |
| Úpravy | trieda a poradie spotrebiča (klik), zapnutie ističa |

Dáta panelu idú cez `powerGrid.networkInfo` na serveri a správu objektu (vzor `sb2_market`); obnova pri otvorení a každé 2 s, iba kým je panel otvorený.

### 4.9 Kompatibilita a fallback

| Situácia | Správanie |
|---|---|
| Vanilla OpenStarbound (bez F17) | shim zistí `powerGrid == nil` a beží **pôvodný kód FU** riadok po riadku; monitor ukáže „FU režim“; priority a ističe sú neaktívne a povedia to |
| FU update zmení `fupower.lua` | shim nesie odtlačok (hash) FU originálu v `sb2_grid.config` (`fu_fupower_sha1`); asset skript pri načítaní porovná odtlačok s originálom FU. Pri nezhode sa shim **nepoužije** (ostane FU súbor), do logu ide `[SB2] grid: FU fupower.lua changed (expected <x>, got <y>), engine grid disabled until sb2 update`, monitor to ukáže. Žiadna tichá zmena správania |
| FU pridá nový `powertype` | neznámy typ = uzol mimo bilancie, panel ho ukáže ako „neznámy typ“, log warn raz |
| Hráč vypne sieť v configu (`enabled: false`) | ako vanilla OSB |
| Uložená hra z režimu engine otvorená bez forku | náboj batérií je v `storage` FU, parametre `sb2_grid` FU ignoruje; nič sa nestratí |
| Mod odinštalovaný | to isté; parameter `sb2_grid` na objektoch je neškodný |

### 4.10 Nové objekty

| Objekt | Úloha | Tier |
|---|---|---|
| `sb2_grid_monitor` | panel siete | 2 |
| `sb2_grid_breaker` | istič s menovitou hodnotou (100 / 400 / 1500 W), ručné zapnutie, drôtový výstup „vypnutý“ | 2–4 |
| `sb2_grid_priority_switch` | logický výstup „sieť je v brownoute“ / „trieda X vypnutá“ (pre automatiku hráča) | 2 |

Recepty a ceny v pásme FU tierov (vision.md, vanilla-like obsah).

### 4.11 Implementácia monitora (PR `claude/grid-monitor`) a odchýlky

- `sb2_grid_monitor` je v sieti uzol `probe`; panel ukazuje stav s dôvodom, výrobu a spotrebu, batérie s výdržou, spálené palivo od načítania, poradie vypínania, posledné zmeny a mení triedu a poradie spotrebiča (`powerGrid.setClass`).
- Denník: píšu iba siete s monitorom (holdingy z `docs/raids.md` ešte neexistujú), namiesto `holding` je parameter `system`. `cause` je iba `no_supply` / `shortfall` (engine nevie rozlíšiť palivo, vypnutý generátor a noc). Výpadok sa zapíše po 60 s, brownout po 30 s, obnova po 30 s v poriadku a iba po blackoute; limity sú v `mod/configs/sb2_grid_monitor.config` a platia na svet.
- Čas udalostí v paneli je relatívny voči najnovšej zmene: `networkInfo.events[].time` je čas od načítania sveta a Lua ho nemá s čím porovnať (engine by mal doplniť `now`).
- Odložené: ističe (engine F17 ich nemá, treba C++), `sb2_grid_priority_switch` (logický výstup), cena paliva a odhad „palivo vydrží“, záložka v termináli holdingu, P-A prehľad kheAA, typ `grid.breaker_trip`.

---

## 5. Väzba na ekonomiku

### 5.1 Palivá FU a naše kategórie

`mod/configs/sb2_economy_tags.config` dnes pozná `fu_hydrogen`, `helium3gasliquid`, `liquidfuel`, `solidfuel` (kategória `fuel`) a `uraniumrod` (kategória `refined_metal`). Chýbajú izotopy reaktora.

| Item | Generátor FU | Dnes | Návrh |
|---|---|---|---|
| `coalore`, `solidfuel`, `liquidoil`, `liquidfuel`, `methanol` | `isn_thermalgenerator` | `liquidoil`, `liquidfuel`, `solidfuel` tagované; `coalore` baseline v commodities | doplniť `methanol` do `fuel` |
| `fu_hydrogen`, `helium3gasliquid`, `deuterium`, `tritium` | `makeshiftreactor*`, fission | prvé dva tagované | `deuterium`, `tritium` do `fuel` |
| `uraniumrod`, `plutoniumrod`, `neptuniumrod`, `thoriumrod`, `enricheduranium`, `enrichedplutonium` | `isn_fissionreactornew` | iba `uraniumrod` (`refined_metal`) | nová podkategória `fuel` s príznakom `nuclear`, otázka 6 |
| `liquidmechfuel`, biopalivá | termál | čiastočne | doplniť podľa `docs/commodities.md` |

Ceny itemov v `.item` sa nemenia. Mení sa iba náš trh, ako pri každej inej komodite.

### 5.2 Cena a blokáda

Nič nové v cenovom modeli: palivo je komodita kategórie `fuel`, blokáda už dnes odčerpáva `availability` dovozu (`blockade_drain`, economy 2.5) a dôvod ceny ukáže `reason.blockade`. Nové je iba to, že **panel siete** ukazuje cenu paliva na najbližšej známej stanici s dôvodom („urán +32 %, blokáda Apexov“) a odhad nákladov na deň prevádzky. Hráč tak cíti blokádu vo vlastnej základni.

### 5.3 Spotreba paliva ako dopyt kolónie (most na 13 Colony Demand)

- F17 počíta spotrebované palivo generátorov (počítadlo `containerConsume` v C++ pre objekty s `acceptablefuel`/`fuels`), za ekonomický deň a po itemoch.
- Holding (`docs/raids.md` 3) pošle pri dennom kroku súhrn `{ fuel: { uraniumrod: 6, coalore: 40 }, deficit_minutes, blackout_minutes }` cestou world skript → universe (vzor F12).
- Universe host (iba ak je 13 Colony Demand zapnutý) pridá dopyt po kategórii `fuel` do najbližšej stanice v systéme holdingu: `availability −= fuel_drain × (jednotky za deň / daily_turnover_baseline)`, strop `fuel_drain_max` (0,15 za deň). Dôvod v cene: `reason.colony_demand`.
- Keď svet holdingu nie je načítaný, FU generátory nebežia, preto ani dopyt nevzniká. Konzistentné s FU.

### 5.4 Denník udalostí (nové typy pre `sb2_event_types.config`)

Iba pre siete, ktoré patria holdingu (jeden holding = jeden svet; viac sietí na svete sa hlási súhrnne). Základne bez holdingu do denníka nepíšu (denník má byť čitateľný, nie úplný).

| Typ | `s` | Kedy | Parametre | Príčiny |
|---|---|---|---|---|
| `grid.blackout` | 2 | holding prešiel do `blackout` na ≥ `log_min_seconds` (60 s) | `holding`, `deficit_w`, `cause` (`lang:grid.cause`: `fuel_out`, `generator_off`, `breaker`, `night`) | `market.shortage` paliva na najbližšej stanici, `faction.blockade_start` v systéme |
| `grid.brownout` | 1 | prvý brownout dňa | `holding`, `shed_count`, `deficit_w` | ako vyššie |
| `grid.restored` | 1 | návrat do `ok` po blackoute | `holding`, `minutes` | `grid.blackout` |
| `grid.breaker_trip` | 1 | prvý výpadok ističa dňa | `holding`, `breaker`, `load_w`, `rating_w` | – |
| `field.collapsed` | 2 | pole holdingu skolabovalo (sekcia 8) | `holding`, `cause` (`damage`/`power`) | `raid.*` ak beží nájazd, `grid.blackout` |
| `terraform.stage_done` | 2 | etapa projektu hotová (sekcia 7) | `planet`, `stage` | – |
| `terraform.stalled` | 2 | projekt stojí ≥ 1 deň (energia / suroviny) | `planet`, `reason` | `grid.blackout`, `market.shortage` |
| `terraform.completed` | 3 | planéta zmenila typ | `planet`, `from`, `to` | prvá etapa projektu |

Strop: najviac `grid_events_per_day` (4) na holding mimo `s = 3`. Reťaz príčin vznikne bez nového kódu v denníku: emitter vezme `cause_index` stanice a frakcie (`st:<stanica>:fuel`, `fac:<f>:...`), ako to robí `market.shortage`.

### 5.5 Config `mod/configs/sb2_grid.config` (schema 1, výňatok)

```json
{
  "schema_version": 1,
  "enabled": true,
  "fu_fupower_sha1": "<odtlačok FU originálu>",
  "solve_interval_s": 1.0,
  "demand_window_s": 5.0,
  "partial_grace_s": 10,
  "restore_margin": 0.10,
  "restore_delay_s": 3,
  "classes": ["life", "defense", "production", "farming", "comfort"],
  "class_by_object": { "isn_atmosregulatornew": "life", "fu_atmosfilter": "life", "isn_radiostationnew": "comfort" },
  "class_by_colony_tag": { "farming": "farming", "machines": "production" },
  "default_class": "production",
  "breakers": { "sb2_grid_breaker_t2": { "rating_w": 100, "trip_delay_s": 2 } },
  "fuel_counters": ["isn_thermalgenerator", "isn_fissionreactornew", "makeshiftreactor", "makeshiftreactor2", "hydraulicdynamo"],
  "economy": { "fuel_drain": 0.15, "fuel_drain_max": 0.15 },
  "events": { "log_min_seconds": 60, "grid_events_per_day": 4 }
}
```

---

## 6. Potrubia (po elektrine)

### 6.1 Čo FU má a nesmie stratiť

| Ostáva FU | Dôvod |
|---|---|
| kheAA item sieť, filtre, terminál | funguje, hráči ju poznajú; duplikát by rozdelil základne na dva systémy |
| liquid itemy a ich id (`liquidLib`) | prevod kvapalina ↔ item, na ňom stoja FU stroje |
| pumpy `pumpinfu`/`pumpoutfu`, `kheAA_pump*` | jednoduché a zrozumiteľné; naše potrubie ich dopĺňa, nenahrádza |
| FU stroje berú kvapaliny ako itemy v slotoch | potrubie vkladá itemy do slotov, nemení stroje |

### 6.2 Možnosti

| # | Možnosť | Čo dá | Cena | Odporúčanie |
|---|---|---|---|---|
| P-A | **Prehľad nad kheAA**: monitor ukáže item tok (čo kam tečie, za minútu), bez nového transportu | čitateľnosť existujúcej siete | S (Lua nad `transferUtil` počítadlami cez shim, rovnaký vzor ako `fupower`) | áno, lacné, môže ísť s G1 |
| P-B | **Fluidná sieť v enginu**: rúry ako bezskriptové objekty spojené susedstvom, nádrže, pumpy na energiu; sieť je jeden „zásobník“ s tlakom = naplnenosť; prietok obmedzený tierom rúry | skutočné potrubia (voda, palivá, plyny) s čitateľným tlakom a prietokom | L (F19) | áno, hlavná možnosť |
| P-C | Rúry ako nová vrstva dlaždíc (ako drôty v Terrarii) | najlacnejšie entity, pekné | XL: formát sveta, sieťový protokol, render | nie |
| P-D | Simulované kvapaliny vo svete tečú rúrami (bunky v rúre) | „realistické“ | nová fyzika, mimo rozsah | nie |

### 6.3 Model fluidnej siete (P-B)

| Prvok | Pravidlo |
|---|---|
| Rúra `sb2_pipe_t1..t3` | 1×1 objekt bez Lua v pozadí; spája sa so susednými rúrami (nie drôtom); tier určuje prietok (20 / 80 / 300 j/s) |
| Sieť | komponent susediacich rúr + pripojené zariadenia; **jeden fluid na sieť** (otázka 8); pripojenie siete s iným fluidom sa odmietne s hláškou „rúra obsahuje vodu, nádrž metán“ |
| Objem | súčet objemov nádrží + malý objem rúr (1 j na segment) |
| Tlak | `p = obsah / objem` (0–1, „naplnenosť“), zobrazený v %; žiadne gradienty po segmentoch |
| Prietok | v každom kroku (`fluidUpdate`, default 0,5 s) sa presunie `min(ponuka, dopyt, prietok najslabšieho tieru na ceste)`; cesta = najmenší tier v sieti (jednoduché, čitateľné) |
| Pumpa `sb2_pump` | spotrebič siete elektriny (trieda `production`, 10–40 W); bez energie nečerpá |
| Vstup zo sveta `sb2_pipe_intake` | `world.destroyLiquid` v oblasti pod sebou, iba načítaná oblasť |
| Výstup do sveta `sb2_pipe_outlet` | `world.spawnLiquid`, strop jednotiek za sekundu (proti zaplaveniu servera) |
| Port do kontajnera `sb2_pipe_port` | vkladá a vyberá liquid itemy v slotoch FU stroja (napr. palivo do `isn_thermalgenerator`, voda do growing tray); smer a filter v UI |
| Plyny | fluid kind `gas` (`fu_hydrogen`, `helium3gasliquid`, dusík …): nedajú sa vypustiť do sveta, iba do nádrže, stroja alebo **kupoly** (sekcia 7, 8) |
| Strop | `max_segments_per_network` (512) a `max_networks_per_world` (64); nad strop sa rúra položí, ale ostane odpojená s hláškou |

Rúry bez skriptu stoja engine iba entitu bez Lua; graf sa prepočíta pri položení/rozbití, nie periodicky.

### 6.4 Fázy potrubí

| Fáza | Obsah | Engine |
|---|---|---|
| R1 | P-A prehľad kheAA toku | žiadny |
| R2 | rúry, nádrž, pumpa, port do kontajnera; iba kvapaliny | F19 |
| R3 | intake/outlet do sveta, plyny, väzba na terraformáciu a kupoly | F19 + F20 |

---

## 7. Pokročilá terraformácia

### 7.1 Dnes

Vanilla/FU terraformer je okamžitý predmet (2.4). Ostáva, ako je: kto chce rýchlo, položí FU terraformer. Náš systém je **druhá, systémová cesta**: dlhý projekt, ktorý stojí energiu a suroviny, mení planétu postupne a viditeľne a končí tým istým vanilla mechanizmom (`addBiomeRegion` / `expandBiomeRegion` / `setPlanetType`) s FU biómom.

### 7.2 Stav planéty

Každá planéta s projektom má vektor (0–100, okrem teploty):

| Veličina | Význam | Počiatok |
|---|---|---|
| `atm` | dýchateľná atmosféra | z typu planéty (`sb2_terraform.config`: `desertwastes` 15, `garden` 100, `moon` 0 …) |
| `temp` | teplota −3 … +3 (0 = mierna) | z FU environment efektov typu (`biomecold`, `biomeheat`, …) |
| `hyd` | voda | z typu |
| `haz` | radiácia/toxicita | z typu a `environmentStatusEffects` |
| `bio` | biosféra | 0 pri neživých typoch |

Cieľ určí zvolený FU bióm (iba biómy, ktoré má niektorý FU terraformer, zoznam v configu). Panel ukazuje oba vektory a čo chýba („atmosféra 34 / 80, chýba 46; tempo 3 za deň pri 100 % napájaní“).

### 7.3 Projekt a etapy

Projekt založí objekt **`sb2_terraform_core`** (tier 4–5, recept v pásme FU terraformerov) na holdingu. Etapy:

| Etapa | Čo potrebuje (priebežne, kým svet beží) | Čo mení | Viditeľné vo svete |
|---|---|---|---|
| 1 Atmosférické spracovanie | 400–1500 W (trieda `life` alebo `production`, hráč volí), plyny potrubím (dusík, kyslík z `isn_atmoscondenser`) | `atm`, `haz` | v kupole (sekcia 8) dýchateľné od `atm ≥ 50`; mimo kupoly zatiaľ nič |
| 2 Hydrológia | voda potrubím (intake z ľadu/oceánu iného sveta ako liquid itemy), 300 W | `hyd` | jazierka v okruhu jadra (`spawnLiquid` so stropom) |
| 3 Stabilizácia klímy | energia, `temp` sa posúva k 0 o 0,2 za deň | `temp` | počasie: menej extrémov (iba UI, kým nepríde etapa 4) |
| 4 Premena povrchu | biomasa (semená, FU rastlinné itemy) cez port, energia | `bio`, **bióm** | vlny: `expandBiomeRegion` o `wave_tiles` (200) za vlnu pri načítanom svete, kým pokrytie nedosiahne prah; potom `setPlanetType` |
| 5 Ustálenie | nič | – | `terraform.completed`, planéta s novým typom |

- Tempo etapy = `base_rate × min(napájanie, suroviny)`; 0 % = stojí (`terraform.stalled` po dni), nikdy neklesá späť (žiadny trest za výpadok, iba čas).
- Etapy 1–3 sú iba čísla + efekty v kupole. Etapa 4 je jediná, ktorá mení dlaždice; pred ňou je potvrdenie hráča a záloha sveta (7.5).
- Progres beží **iba keď je svet načítaný** (stroje FU tiež bežia iba vtedy). Otázka 9 pre variantu „aj na pozadí“.

### 7.4 Viditeľnosť

- Panel jadra: vektor, ciele, etapa, tempo, čo chýba, odhad dní pri aktuálnom napájaní.
- Sken planéty (navigácia / mapa galaxie, `docs/galaxy-map.md`): ikona „terraformuje sa“ a etapa (zrkadlo F4, kľúč `tf/<planet>`).
- Denník: `terraform.stage_done`, `terraform.stalled`, `terraform.completed` (5.4).

### 7.5 Bezpečnosť savu a co-op

| Riziko | Opatrenie |
|---|---|
| Premena prepíše stavby hráča | vlny iba mimo `protect_radius` (150 dlaždíc) od jadra a deedov holdingu; P3 overiť; ak P3 neplatí, vlny iba v sektoroch bez hráčskych dlaždíc (F21 dotaz) |
| Pád počas vlny | engine vlnu robí ako jednu transakciu sektorov (`triggerTerraformSector` už robí rollback pri výnimke, `StarWorldStorage.cpp:198`); stav projektu sa zapíše až po úspešnej vlne |
| Nevratná zmena typu planéty | pred prvou vlnou a pred `setPlanetType` engine skopíruje súbor sveta do `<storage>/sb2_backups/<world>_<deň>.world` (F21), drží 2 posledné |
| Planéta terraformovaná aj FU terraformerom | pri načítaní sa porovná typ planéty s typom v stave projektu; pri rozdiele sa vektor prepočíta z nového typu a projekt ukáže „planéta zmenená iným spôsobom“ |
| Co-op | projekt patrí holdingu (spoločný pre skupinku); suroviny a energiu môže dodať ktokoľvek; vlny a `setPlanetType` robí iba server; potvrdenie etapy 4 smie dať vlastník holdingu alebo admin |
| Dve jadrá na planéte | jedno jadro na svet; druhé povie „projekt už beží“ |

### 7.6 Ekonomika

- Počas projektu: holding má dopyt po `fuel`, `refined_metal`, `advanced_component` (most na 13 Colony Demand, rovnaký mechanizmus ako 5.3).
- Po dokončení: holding dostane **export** podľa cieľového biómu (`sb2_terraform.config`: lesný/záhradný → `food`, minerálny → `ore`), ktorý sa prejaví až s 03 Player Trade Post (v1.0) alebo ako NPC trh holdingu. Planéta „ožije“ ekonomicky, nie iba vizuálne.
- Frakcie: terraformovaná planéta v sfére frakcie môže zvýšiť jej záujem (vplyv, nájazd). Iba otázka 12, nie súčasť prvej verzie.

### 7.7 Čo musí dať engine

| Potreba | Existuje? | Riadok |
|---|---|---|
| Postupné rozširovanie biómu po vlnách s rozpočtom generovania za tick a zrušením | čiastočne (`pregenerateExpandBiome`, `expandBiomeRegion`) | F21: `world.terraformWave(pos, width, budget)` vracia stav `pending/done/failed`, generuje sektory s rozpočtom ms za tick |
| Záloha sveta pred nevratným krokom | nie | F21 |
| Planéta s novým typom v navigácii a na mape | predpoklad P4: nie | F22: zápis typu do celestial parametrov / universe stavu, ktorý čítajú navigácia a mapa |
| Dotaz „sú v sektore hráčske dlaždice“ | nie (iba `dungeonId` 65535 pre hráčske stavby) | F21 (pomocná funkcia) |
| Načítanie oblasti pre vlnu | áno (`world.loadRegion`) | – |

---

## 8. Silové polia

### 8.1 Dnes

FU `pilch_shieldgenerator` (2.5) robí ochranu dlaždíc, dýchateľnosť a gravitáciu v obdĺžniku cez `dungeonId`. Ostáva nedotknutý; je to „stavebné pole“. Bojové a izolačné pole neexistuje.

### 8.2 Engine pole (F20)

Generátor **`sb2_field_generator`** (t3 malý, t4 stredný, t5 kupola) definuje tvar (obdĺžnik z markerov ako pilch, alebo polkruh/kupola s polomerom) a príznaky:

| Príznak | Čo blokuje | Ako (engine) |
|---|---|---|
| `block_projectiles` | projektily tímu, ktorý môže zraniť vlastníka poľa, smerom **dnu**; vlastné a spojenecké prejdú oboma smermi | kolízia projektilu s hranicou poľa v C++ (filter podľa `damageTeam`), projektil zanikne na hranici, jeho poškodenie ide do poľa |
| `block_hostiles` | nepriateľské monštrá a NPC | hranica ako kolízia iba pre entity s nepriateľským tímom (filtrovaný `ObjectSolid`) |
| `hold_liquids` | kvapaliny dnu aj von | hraničné bunky sú pre liquid engine pevné |
| `hold_atmosphere` | „plyn“ (abstraktný) a dýchateľnosť | vnútro dostane `breathable` a vlastné environment efekty (vzor `setDungeonBreathable`, ale bez zaberania `dungeonId` rozsahu FU) |

Hráči a ich spojenci prechádzajú vždy. Pole nikdy nechráni dlaždice proti hráčom (to robí pilch / F10).

### 8.3 Energia a čitateľný stav

| Veličina | Pravidlo (`sb2_fields.config`) |
|---|---|
| Pokojový odber | `base_w + perimeter × w_per_tile` (napr. 20 W + 0,5 W/dlaždica obvodu); kupola s `hold_atmosphere` ×1,5 |
| Pod paľbou | každý bod pohlteného poškodenia stojí `j_per_damage` (napr. 4 J) z vnútorného kondenzátora poľa |
| Kondenzátor | kapacita podľa tieru; dobíja sa zo siete (trieda `defense`) rýchlosťou `recharge_w` |
| Kolaps | kondenzátor 0 → pole zmizne na `collapse_cooldown_s` (30 s), znova nabehne pri 50 % |
| Brownout | pole má triedu `defense`; vypne sa až po `production` a `comfort` |
| UI | nad generátorom pruh sily (%), odber W, „pri tejto paľbe kolaps o ~12 s“; panel siete ho ukáže ako spotrebič |

### 8.4 Použitia

| Použitie | Väzba |
|---|---|
| Kolónia | obrana proti náhodným monštrám a počasiu (`hold_liquids` proti zaplaveniu) |
| Nájazdy (`docs/raids.md`) | `defense_snapshot` dostane zložku **Polia**: `sila = pokrytie listiny × kapacita × (1 − podiel času v brownoute za posledný deň)`, strop 4 body; živý nájazd: nájazdníci strieľajú do poľa a vyčerpávajú ho, takže sieť a palivo rozhodujú o obrane; abstraktné vyhodnotenie berie snapshot ako ostatné zložky |
| Terraformačná kupola | `hold_atmosphere` + `hold_liquids`: vnútri platí `atm`, `hyd` projektu skôr, než sa zmení celá planéta; plyny z potrubia „napĺňajú“ kupolu (spotreba podľa objemu) |

### 8.5 Limity proti zneužitiu

- Pole nesmie pokrývať spawn body nájazdu (director ich volí mimo poľa) a nájazdníci-velitelia majú schopnosť „disruptor“ (2× čerpanie), otázka 11.
- Najviac `max_fields_per_world` (8), prekrytie polí zakázané (rovnaké pravidlo ako pilch).
- Pole nefunguje na lodi hráča (`ClientShipWorld`) vo v1 (otázka 13).
- Bez forku generátor ukáže „pole vyžaduje engine sb2“ a nespotrebuje nič.

---

## 9. Výkon (< 1 ms na entitu)

| Časť | Frekvencia | Odhad ceny | Lazy pravidlo |
|---|---|---|---|
| Graf siete (F17) | pri zmene topológie | O(uzly + hrany) siete, jednorazovo | dirty flag, nikdy periodicky |
| Bilancia siete | `powerGridUpdate` 1 s | O(n log n) triedenie spotrebičov, n ≤ stovky: desiatky µs v C++ | iba siete s načítanými objektmi; sieť bez zmeny výroby a dopytu ±1 % sa preskočí |
| `power.consume` v shime | ako dnes (stroj) | O(1), žiadne `callScriptedEntity` | – |
| Sync batérií do Lua | pri zmene ≥ 1 %, uložení, `die` | 1 volanie na batériu | – |
| Panel siete | iba otvorený, 2 s | O(n) | zatvorený panel nestojí nič |
| Počítadlo paliva | pri spotrebe paliva | O(1) | denný súhrn |
| Fluidná sieť (F19) | `fluidUpdate` 0,5 s | O(siete), nie O(segmenty) | graf pri zmene |
| Pole (F20) | kolízny test projektilu | O(polia na svete) na projektil, ≤ 8 | AABB pred presným testom |
| Terraformácia | denný krok + vlna | vlna s rozpočtom ms/tick (F21), napr. 2 ms na tick servera počas vlny, nie per entitu | iba načítaný svet |
| Lua časti modu (monitor, jadro, generátor poľa) | update 1–2 s alebo `scriptDelta` ≥ 30 | < 0,1 ms | žiadny per-frame kód |

Výsledok merania G0 sa porovná s rovnakou základňou po G2: cieľ je, aby FU power súbory klesli na zanedbateľný podiel a celkový tick neprekročil pôvodný.

---

## 10. Dátové štruktúry a uloženie

| Dáta | Kde | Schema |
|---|---|---|
| `mod/configs/sb2_grid.config` | assety | `schema_version: 1` (5.5) |
| `mod/configs/sb2_fluids.config` (fluid kinds, item ↔ fluid, tiery rúr, `item_per_level` P5) | assety | 1 |
| `mod/configs/sb2_terraform.config` (typ planéty → vektor, ciele, etapy, tempo, `protect_radius`, `wave_tiles`) | assety | 1 |
| `mod/configs/sb2_fields.config` (tiery, odbery, kondenzátor, cooldown, stropy) | assety | 1 |
| Trieda/poradie spotrebiča | parameter objektu `sb2_grid = { v: 1, class, order }` | v parametri |
| Náboj batérie | FU `storage.storedenergy` (nemeníme) | FU |
| Graf a bilancia siete | **neuložené**, odvodené pri načítaní | – |
| Obsah fluidnej siete | `storage` nádrží (každá nádrž drží svoj obsah; sieť sa pri načítaní zloží späť) | `v: 1` v storage nádrže |
| Súhrn siete holdingu za deň | universe `sb2_grid_summary` `{ schema_version: 1, holdings: { <id>: { day, fuel, deficit_min, blackout_min } } }`, strop 8 holdingov | 1 |
| Projekt terraformácie | universe `sb2_terraform_state` `{ schema_version: 1, projects: { <celestial key>: { holding, target, vector, stage, progress, last_day, backups } } }` + world property jadra (vlny) | 1 |
| Stav poľa | `storage` generátora (tvar, príznaky, kondenzátor) | `v: 1` |

Migrácie cez `sb2_migrations` ako ostatné stavy. Neznáma `schema_version` = vypnutie daného systému s hlasnou chybou, nič sa neprepíše (vzor `docs/event-log.md` 8).

---

## 11. Co-op a eventual consistency

- Sieť, fluidy, polia a vlny počíta **iba server** sveta. Klienti dostávajú stav cez existujúce sieťové elementy objektov (animácie, parametre) a panel cez správu objektu, takže dvaja hráči pri jednom monitore vidia to isté s oneskorením ≤ 2 s.
- Zmena triedy priority je správa na server (ako tlačidlá v `sb2_market`); posledný zápis vyhráva.
- Súhrny pre universe (5.3, 7.3) idú raz za deň cestou world skript → universe; ak spadnú, ďalší deň sa pošle súhrn znova (idempotentné podľa `day`).
- Hostiteľ s forkom a klient bez forku: skupinka hrá na jednom release balíku (engine-fork.md 5.4), preto tento prípad nepodporujeme; server ohlási verziu.

---

## 12. Edge cases a zlyhania

| Prípad | Správanie | Trieda |
|---|---|---|
| Sieť presahuje do nenačítaného sektora a `WireProcessor` ju nenačíta celú | `partial`, pridelenie z poslednej bilancie 10 s, potom 0, hláška v paneli | – |
| Generátor odstránený počas bilancie | uzol zmizne, dirty, ďalšia bilancia; pridelenia sa neprepočítavajú spätne | – |
| Dve siete spojené drôtom počas brownoutu | nová sieť, nová bilancia, hysteréza od začiatku | – |
| FU stroj volá `consume` s väčším množstvom než jeho dopyt (dávka) | dopyt sa učí z priemeru; prvá dávka môže zlyhať, ďalšia prejde (stroj to vo FU aj tak skúša znova) | P3 |
| Batéria rozbitá v sieti v režime engine | pred `die` sync, item dostane správny náboj | P1, ak nie |
| Shim nesedí s FU (hash) | engine sieť vypnutá, FU originál, error v logu a v monitore | – |
| Neznámy `powertype` | mimo bilancie, warn raz | P2 |
| Rúra pripojená k sieti s iným fluidom | odmietnuté, hláška | – |
| Outlet zaplavuje svet | strop j/s a vypnutie pri `max_world_liquid_cells` v okolí | – |
| Vlna terraformácie zlyhá | rollback sektorov, `terraform.stalled` s dôvodom `wave_failed`, záloha ostáva | P1 |
| Pole sa zapne nad hráčom bez tímu (neutral) | hráči prechádzajú vždy | – |
| Pole na svete bez forku | neaktívne, hláška, bez odberu | – |
| Svet uložený počas kolapsu poľa | po načítaní pole začína v cooldown | – |

---

## 13. Fázovanie

| Fáza | Obsah | Verzia | Engine | Podmienka |
|---|---|---|---|---|
| **G0** | meranie (3), F18 metrika, scenáre S/M/L | hneď, popri v0.5 (malé) | F18 | – |
| **G1** | `sb2_grid_monitor` iba na čítanie (súčty, palivo, výdrž batérií), P-A prehľad kheAA | v1.0 | žiadny (Lua) alebo F17 čítanie | G0 |
| **G2** | engine sieť: shim, bilancia, priority, brownout/blackout, ističe | v1.0 | F17 | rozhodnutie 3.4 |
| **G3** | ekonomika: tagy palív, cena paliva v paneli, spotreba → Colony Demand, typy `grid.*` v denníku | v1.0 | F17 počítadlo paliva | G2, holding z `docs/raids.md`, 13 |
| **F-A** | silové pole: `block_projectiles`, `block_hostiles`, energia, `defense_snapshot` | v1.0 (po nájazdoch A+B) | F20 | G2 |
| **R2–R3** | potrubia (fluidy, plyny) | v2.0+ | F19 | G2 |
| **F-B** | kupola (`hold_liquids`, `hold_atmosphere`) | v2.0+ | F20 rozšírenie | R3 |
| **T1–T2** | terraformačný projekt: etapy 1–3 (čísla, kupola), potom etapa 4 s vlnami | v2.0+ | F21, F22 | R3, F-B |

Dôvod poradia: elektrina je základ pre všetko ostatné a je jediná, ktorá rieši aj výkon. Pole má najsilnejšiu väzbu na existujúci v1.0 systém (nájazdy). Potrubia a terraformácia sú najväčšie a stoja na oboch.

---

## 14. Návrh riadkov pre `docs/engine-fork.md` sekciu 3 (zapísané do engine-fork.md 2026-12-31)

| # | Funkcia | Prečo Lua nestačí | Náročnosť (odhad) | Upstream |
|---|---|---|---|---|
| F17 | Natívna elektrická sieť: graf z drôtov uzlov s `powertype` (v prechode `WireProcessor`), bilancia po sieťach v kroku `powerGridUpdate` (fidelity config), priority, brownout/blackout s hysteréziou, ističe, batérie s pracovnou kópiou, počítadlo spotrebovaného paliva; Lua `powerGrid.*`; shim `fupower.lua` s hash strážou a pôvodným FU kódom ako fallback | FU flood-fill cez `callScriptedEntity` v každom objekte a každú sekundu vo vodiči; priority a prehľad potrebujú pohľad na celú sieť, ktorý by v Lua bol ďalší flood-fill | L | nie (FU-špecifické) |
| F18 | Čas `update` skriptov po entitách a cestách skriptu, p50/p95/p99, počet `callScriptedEntity`, `LogMap` `server_<id>_script_ms`, príkaz `/sb2 perf` | Lua profiler dáva iba agregát po funkciách, spomaľuje a zapisuje až pri vypnutí sveta; náš strop je „ms na entitu“ | S | áno, všeobecne užitočné |
| F19 | Fluidné siete: bezskriptové rúry spojené susedstvom, jeden fluid na sieť, tlak = naplnenosť, prietok podľa tieru, krok `fluidUpdate`; Lua API pre nádrž, pumpu, port, intake/outlet | Lua rúra ako entita so skriptom by stála update na segment; graf a presun musia byť O(siete) | L | nie |
| F20 | Polia (`FieldRegion`): tvar, príznaky (`block_projectiles` s filtrom tímu, `block_hostiles`, `hold_liquids`, `hold_atmosphere`), kondenzátor a čerpanie podľa pohlteného poškodenia, sieťová replikácia stavu | projektily a kolízie entít nemajú v Lua hook; `ObjectSolid` je obojsmerný a bez tímu | M–L | možno |
| F21 | Terraformačné vlny: `world.terraformWave` s rozpočtom generovania za tick, zrušením a stavom; dotaz na hráčske dlaždice v sektore; záloha súboru sveta pred nevratným krokom (`<storage>/sb2_backups/`) | vanilla `expandBiomeRegion` je jednorazový krok bez rozpočtu a bez zálohy | M | možno |
| F22 | Synchronizácia typu terraformovanej planéty do celestial/universe dát, ktoré číta navigácia a mapa (P4) | typ planéty po `setPlanetType` žije iba v súbore sveta | S–M | áno, ak P4 platí |

---

## 15. Riziká

| Riziko | Dopad | Zmiernenie |
|---|---|---|
| Shim `fupower.lua` sa rozíde s FU pri update | stroje FU sa správajú inak | hash stráž, automatický návrat k FU originálu, test „FU súbor zmenený“ v test plane, postup pri update FU v `mod/README` |
| Odhad dopytu z priemeru nesedí pre dávkové stroje (huta 100 W „priemerne“) | stroj občas nedostane dávku pri tesnej bilancii | dopyt = max(priemer, `isn_requiredPower`), rezerva `batch_margin` 10 % |
| Engine sieť je veľká investícia a meranie ukáže, že FU nie je drahé | čas v C++ bez výkonového zisku | pravidlo 3.4: Lua varianta G2-L s tým istým UI a configom |
| Pole je príliš silné v nájazdoch | nájazdy stratia zmysel | strop bodov v `defense_snapshot`, kondenzátor, disruptor veliteľa (otázka 11), ladí sa v configu |
| Terraformácia poškodí svet | P0 | záloha F21, vlny mimo okruhu holdingu, potvrdenie hráča, rollback vlny |
| Scope creep (štyri systémy naraz) | nič sa nedokončí | fázy 13; každá fáza má vlastný test a môže ostať posledná |
| Rúry ako entity zaťažia veľké základne | pokles TPS | strop segmentov na sieť a sietí na svet, bezskriptové objekty, meranie F18 pred R2 |

---

## 16. Otvorené otázky pre autora

1. **Prekryť FU súbor `/scripts/fupower.lua` naším shimom** (s hash strážou a návratom k originálu)? Návrh: **áno**. Je to jediný spôsob, ako sieť zrýchliť a pridať priority bez úpravy desiatok FU objektov; FU správanie ostáva ako fallback.
2. **Preťaženie iba na našich ističoch**, FU vodiče a generátory bez limitu? Návrh: **áno** (FU balans sa nemení; kto chce ochranu, postaví istič).
3. **Limit výdaja batérií** (realistickejšie, ale zmena FU balansu)? Návrh: **nie**, iba voliteľný prepínač v configu, defaultne vypnutý.
4. **Triedy priorít** `life > defense > production > farming > comfort` a ich defaulty podľa objektu/`colonyTags`? Návrh: **áno**, hráč mení v paneli.
5. **Do denníka iba siete holdingov**, nie každá základňa a loď? Návrh: **áno**, inak denník zaplní elektrina.
6. **Izotopy reaktora do kategórie `fuel`**, `uraniumrod` presunúť z `refined_metal`? Návrh: nové izotopy do `fuel` s príznakom `nuclear`; `uraniumrod` **ostáva** `refined_metal` (je aj surovina receptov), iba dostane druhý tag `fuel_use` pre panel siete.
7. **Rúry ako objekty spojené susedstvom** (nie drôtom ani novou vrstvou dlaždíc)? Návrh: **áno**, P-B.
8. **Jeden fluid na sieť** (žiadne miešanie v rúrach)? Návrh: **áno**, čitateľné a lacné; miešanie robí FU `fu_liquidmixer`.
9. **Terraformácia postupuje iba pri načítanom svete**? Návrh: **áno vo v2.0** (konzistentné s FU strojmi); neskôr voliteľne „pomalé tempo na pozadí z nádrží jadra“ ako abstraktný krok v universe.
10. **Etapa 4 (premena povrchu) nevratná** iba so zálohou a potvrdením vlastníka holdingu? Návrh: **áno**; zrušiť sa dá do začiatku etapy 4.
11. **Disruptor u veliteľov nájazdu** (2× čerpanie poľa)? Návrh: **áno**, inak plne napájané pole nájazdy neutralizuje.
12. **Terraformovaná planéta a frakcie** (vplyv, záujem o nájazd)? Návrh: **nie v prvej verzii**, iba záznam v denníku; väzba na FIS až po v2.0 agendách.
13. **Pole a sieť na lodi hráča** (FU BYOS)? Návrh: sieť (G2) áno, lebo je per svet a FU loď má elektrinu; **pole nie** vo v1.0.
14. **Umiestnenie vo verziách** (G0 hneď, G1–G3 a pole v1.0, potrubia a terraformácia v2.0+)? Návrh: **áno**; v1.0 je už ťažké (combat), preto G2 iba ak 3.4 povie „engine“, inak G2-L.

---

**Rozhodnutie autora 2026-12-31:** všetky navrhnuté odpovede (1–14) prijaté. Doplnok 2026-12-31: autor chce natívnu sieť (F17) bez ohľadu na výsledok G0; meranie `/sb2perf` slúži iba ako porovnanie pred a po, nie ako podmienka. Riadky F17–F22 zapísané do `docs/engine-fork.md` sekcie 3 ako plánované.

---

## 17. Test plan

### 17.1 Meranie G0 (fork build, autor)

1. `scriptProfilingEnabled: true`, scenár S, M, L po 10 min; zapísať podiel `fupower.lua`, `fu_conduit.lua`, `isn_battery.lua`, `fugenerator.lua` z `.luaprofile`.
2. F18: `/sb2 perf` na scenári M, p99 na entitu pre `fu_conduit` a batériu; tick servera so zapnutými a vypnutými generátormi.
3. Rozhodnutie podľa 3.4 do `prototypes/results/grid_perf.md`.

### 17.2 Unit testy

- C++ gtest (fork, F17): graf z drôtov (relé vypnuté preruší sieť, ne-power objekt nespája), bilancia s triedami a poradím (deterministické), celé-alebo-nič pridelenie, hysteréza obnovy po triedach, batérie (nabíjanie prebytkom, výdaj, vrátenie nevyčerpaného), istič (trip po `trip_delay_s`, ručné zapnutie), `partial` sieť s grace, počítadlo paliva.
- C++ gtest (F19): jeden fluid na sieť, odmietnutie spojenia, prietok podľa najslabšieho tieru, strop segmentov. (F20): filter tímu projektilu, kolaps a cooldown. (F21): vlna s rollbackom pri výnimke, záloha vznikne pred `setPlanetType`.
- Lua (`mod/tests/`, 5.1/5.3/5.4): shim bez `powerGrid` = identické volania a výsledky ako FU originál (stub `world.callScriptedEntity`), hash nezhoda → originál + error; validácia `sb2_grid.config`, `sb2_fluids.config`, `sb2_terraform.config`, `sb2_fields.config`; nové typy `grid.*`, `field.*`, `terraform.*` majú `event.<t>` v `en`, `sk`, `cs`; denný strop `grid_events_per_day`; dopyt po palive v dennom kroku (stopa availability).

### 17.3 In-game (fork build v `C:\Users\rasti\sb2_engine`, hra pred inštaláciou vypnutá)

1. Scenár M: monitor ukáže výrobu, spotrebu, batérie a výdrž; čísla sedia so súčtom `isn_requiredPower` a výkonov FU objektov.
2. Vypnúť polovicu generátorov drôtom: najprv `comfort`, potom `farming` sa vypne, `life` (atmos regulátor) beží; po zapnutí sa triedy obnovia postupne bez blikania.
3. Vybiť batérie a nechať dobehnúť palivo: `blackout`, v denníku `grid.blackout` s príčinou `fuel_out`; po doplnení `grid.restored`.
4. Rozbiť čiastočne nabitú batériu a položiť ju inde: náboj sedí (popis a meradlo).
5. Istič 100 W pred hutou 100 W + centrifúgou: trip, hláška, ručné zapnutie.
6. Spustiť vanilla OSB build s tými istými modmi: FU elektrina funguje ako predtým, monitor povie „FU režim“.
7. Upraviť `fupower.lua` v rozbalenom FU (kópia, pri zavretej hre): log obsahuje hash chybu, hra beží v FU režime.
8. Blokáda v systéme holdingu (admin): panel ukáže vyššiu cenu uránu s dôvodom blokády.
9. Co-op 2 klienti: obaja vidia ten istý stav monitora do ~2 s; zmena priority jedným sa prejaví u druhého.
10. Uložiť a znovu načítať svet počas brownoutu: sieť sa zloží, triedy a poradie ostanú.
11. (F20) Nájazd na holding s poľom: projektily nájazdníkov sa zastavia na hranici, pole čerpá kondenzátor, po vyčerpaní kolaps a `field.collapsed`; vlastné strely prejdú von.
12. (F19, F-B) Kupola s `hold_liquids` na oceánskom svete: voda neprenikne dnu; rúra s vodou do growing tray plní slot.
13. (F21) Terraformácia na **kópii** sveta: etapa 4 urobí zálohu, vlny obídu okruh holdingu, po prahu sa zmení typ planéty; F22: navigácia ukáže nový typ.

---

## Status

- **Verzia**: v1 draft
- **Dátum**: 2026-12-31
- **Stav**: návrh schválený (otázky rozhodnuté 2026-12-31), bez kódu; ďalší krok meranie G0
- **Závislosti**: holding (`docs/raids.md`), 13 Colony Demand (bez vlastného docu), denník udalostí (v0.5), F4 zrkadlo, F12 cesta world → universe; riadky F17–F22 čakajú na zápis do `docs/engine-fork.md` po schválení
