# Pokročilá terraformácia (`sb2_terraform`) – Design Document (feature 30 Pipes & Terraforming, terraformačná časť)

> **Stav:** design v1 draft (2026-12-31), bez kódu. Prehlbuje sekciu 7 dokumentu `docs/power-grid-pipes.md` (schválený 2026-12-31) a drží sa jeho rozhodnutí; kde ich mení, hovorí to sekcia 3 výslovne. Elektrina F17 je vo forku implementovaná a zapnutá, fluidné siete F19 a silové polia F20 sa práve robia. Platí brzda z `docs/roadmap.md` (nová feature až po overení hlavnej slučky v hre) a „design before code“ aj pre C++ (`docs/engine-fork.md`).

Jedna veta: nepriateľská planéta sa dá krok po kroku urobiť obývateľnou dlhým projektom, ktorý žerie elektrinu zo siete F17 a suroviny z potrubí F19, hráč počas neho žije v kupolách F20 alebo pod FU regulátorom atmosféry, nebezpečenstvá FU slabnú **po stupňoch, ktoré FU samo definuje** (Silné teplo → Mierne teplo → Slabé teplo → nič) a planéta na konci buď ostane svojím biómom bez hrozieb („ustálenie“), alebo sa premení na iný FU bióm presne tým istým mechanizmom ako FU terraformer („premena“).

Inšpirácia: Surviving Mars / Terraforming Mars (osi planéty a ich prahy), Stellaris (čitateľný rozpis „+3,1 = 4,0 × 82 % napájanie × 0,95 veľkosť“), X4 (moduly a ich vstupy), Factorio (výpadok vstupu sa šíri čitateľne).

Súvisiace: `docs/power-grid-pipes.md` (2.4, 6, 7, 8, 13, 14), `docs/engine-fork.md` (F17–F22, sekcia 3), `docs/raids.md` (holding, listina `sb2_colony_charter`, `value(H)`), `docs/economy-system.md` 2.5 (availability, dôvody ceny), `docs/industrial-chains.md` (ceny vstupov po reťazci), `docs/auto-stations.md` (háčik `specialization`), `docs/faction-reputation.md` (zdroje reputácie), `docs/influence-system.md` (R1–R6, `neighbourhood`), `docs/trading-company.md` (kniha firmy), `docs/galaxy-map.md` (vrstvy mapy), `docs/event-log.md` (register typov). `docs/player-power.md` v čase písania neexistuje; ak vznikne a použije čísla F47+, riadky zo sekcie 18 sa prečíslujú.

## Out of scope tohto dokumentu

- Zmena FU balansu: FU terraformery a microformery, ich recepty, ceny, biómy, status efekty a ich čísla ostávajú presne tak, ako sú. Náš systém je **druhá, pomalá cesta** popri FU, nie jej náhrada.
- Nové biómy alebo nové status efekty nebezpečenstiev. Terraformácia končí v biómoch, ktoré FU/vanilla majú, a nebezpečenstvá slabnú cez efekty, ktoré FU už má (sekcia 9).
- Simulácia plynov a tepla po bunkách sveta (`power-grid-pipes.md` Out of scope). Atmosféra, teplota a voda planéty sú abstraktné čísla.
- Zníženie úrovne hrozby (`threatLevel`) planéty. Monštrá a loot ostávajú v pásme FU (aj vanilla `updatePlanetType` threat nemení, sekcia 2.3).
- Terraformácia lode hráča, asteroidov, plynných obrov, inštancií a misií.
- Spätná terraformácia (urobiť obývateľnú planétu nepriateľskou) ako hráčsky nástroj.
- PvP, cudzí hráči, persistent servery (`vision.md`).

---

## 1. Ciele a ne-ciele

| Cieľ | Princíp |
|---|---|
| Premena nepriateľskej planéty je **viacstupňový projekt** (desiatky herných dní), nie predmet na 10 sekúnd | Learning curve is a feature, FU veterán |
| Každá zmena má rozpis s dôvodom: „Teplota −0,16 = 0,20 × napájanie 80 % × veľkosť 1,0; brzdí: chýba 12 W“ | Transparent depth |
| Elektrina (F17), potrubia (F19) a polia (F20) majú v slučke **nenahraditeľnú** úlohu: bez energie stojí proces, bez kupoly alebo regulátora sa na planéte nedá žiť | Jeden systém, viac použití |
| Nebezpečenstvá ubúdajú v jazyku FU: hráč vidí, ako „Silné teplo“ prechádza na „Mierne teplo“ a kedy už nepotrebuje FU augment | FU-native, Player legibility |
| Koniec premeny je identický s FU terraformerom (`setPlanetType`), takže uložená planéta je pre FU aj vanilla OSB normálna terraformovaná planéta | FU compatibility first |
| Vstupy sú tovar nášho trhu, hotová kolónia mení ponuku v systéme a frakcie na ňu reagujú | Living Economy, Faction Influence, Emergent storytelling |
| Výpočet raz za terraformačný deň, nikdy per tick; zmeny dlaždíc robí engine s rozpočtom a lenivo pri načítaní sektora | Performance < 1 ms na entitu |
| Čokoľvek nevratné ide až po zálohe sveta a potvrdení vlastníka | No silent failures, save safety |
| Osi, rebríky nebezpečenstiev, procesory, ciele a čísla sú v JSON; modder pridá nový cieľový bióm bez Lua | Data-driven |

**Ne-ciele:** realistická klimatológia; náhodné katastrofy, ktoré projekt rušia; mikromanažment po dlaždiciach (hráč stavia procesory a siete, nie kreslí oceány); konkurencia s FU terraformerom v rýchlosti (FU ostáva rýchla a drahá cesta cez esenciu).

---

## 2. Čo už existuje (inventúra)

Overené čítaním `C:\Users\rasti\fu_unpacked`, `C:\Users\rasti\sb_vanilla_unpacked` a `C:\Users\rasti\openstarbound\source` (2026-12-31).

### 2.1 FU a vanilla terraformácia

| Čo | Ako | Súbor |
|---|---|---|
| Vanilla skript terraformera | `pregenerateAddBiome` → `addBiomeRegion(pos, biome, "largeClumps", size)`, ďalšie aktivácie `expandBiomeRegion`; pri pokrytí ≥ `planetTypeChangeThreshold` (0,5 šírky sveta) `setPlanetType(type, biome)` + `setLayerEnvironmentBiome`; vzdialenosť terraformerov stráži world property `activeTerraformers` (`terraformInterferenceBuffer` 50) | `sb_vanilla_unpacked/objects/terraformer/terraformer.lua` |
| FU terraformery | **24** objektov (`terraformerdesertwastes`, `…eden`, `…arboreal`, `…arboreal2`, `…infernus`, `…icewaste`, `…tabularasa`, `…protoworld`, …), vanilla skript, iné `terraformBiome` / `terraformPlanetType`; FU vlastný `terraformer.lua` nemá | `fu_unpacked/objects/terraformer/*.object` |
| Recepty FU terraformera | terraforge: 3 000 esencie + 50 `corefragmentore`; prototyper3: 2 500 esencie, `nuclearcore`, 20 `densiniumbar`, 2 `ff_focusingarray`, 40 `volatilepowder` | `recipes/terraforge/`, `recipes/prototyper/terraformers/biomes/` |
| FU microformery | ~40 objektov, `microformer.lua`, lokálny bióm (`terraformSize` 400, `pregenerateTime [5, 30]`) | `fu_unpacked/objects/microformer/*/` |
| Vanilla `volcanicterraform.biome` | variant biómu bez `statusEffects` (FU ho patchuje) | `biomes/surface/volcanicterraform.biome` |

### 2.2 Nebezpečenstvá FU: status efekty

Nebezpečenstvo planéty je zoznam status efektov z `statusEffects` primárneho biómu. FU efekty sú **odstupňované** a nesú vlastné imunity a odolnosti:

| Rodina | Stupne (FU) | Imunita / odolnosť (príklad) | Použité v biómoch (príklad) |
|---|---|---|---|
| Teplo | `ffbiomeheat1`, `ffbiomeheat2`, `ffbiomeheat3` (+ vanilla `biomeheat`) | `biomeheatImmunity`, `ffextremeheatImmunity`; `fireResistance` prah 0,4; `healthDrain` 5, `speedPenalty` 0,6 pri stupni 2; modifikátory `night` 0,8, `wet` 0,7, `underground` 1,2 | `tarball` 1, `moon_volcanic` 2, `infernus`, `magmadark` 3 |
| Chlad | `ffbiomecold0` … `ffbiomecold4` (+ `biomecold`) | `biomecoldImmunity`, `ffextremecoldImmunity` | `snowdark` 1, `icemoon` 2, `icewaste`, `arcticdark` 3 |
| Radiácia | `radioactiveweathernew`, `…2`, `…3` (+ `biomeradiation`) | `biomeradiationImmunity`, `ffextremeradiationImmunity` | `irradiated` 2, `chromatic` 3 |
| Jed | `biomepoison1` … `3`, `biomepoisongas` | `poisonStatusImmunity`, `gasImmunity` | `slimeworld` 1, `moon_toxic` 2 |
| Kyselina | `sulphuricweathernew` … `4`, `sulphuricweatherstorm*` | `sulphuricImmunity` | `sulphuric`, `sulphuricocean` |
| Elektrina | `ffbiomeelectric1` … `3` | `biomeelectricImmunity` | `moon_stone` 1 |
| Púšť | `desertweathernew`, `desertweathernewdeadly`, `heatwave1..3` | (teplo) | `desertwastes` deadly |
| Vzduch | `biomeairless` (+ `airless` príznak biómu), `fu_nooxygen` | `breathProtection` | mesiace, `infernus`, `icewaste`, `sulphuric` |
| „Nezmeniteľné“ | `insanitynew*`, `aetherweathernew*`, `protoweather*`, `timewarp`, `superdarkstat*`, `erchiussickness*`, `mercurypoison`, `strangeseadrain`, `gasworld*` | rôzne | `atropus`, `aethersea`, `protoworld`, `lightless`, plynní obri |

Zdroj: `stats/effects/fu_weathereffects/new/**`, `biomes/surface/*.biome` (výpis `statusEffects`, 2026-12-31).

### 2.3 Fakty z enginu (forku), na ktorých návrh stojí

| Fakt | Kde | Význam pre návrh |
|---|---|---|
| `WorldTemplate::environmentStatusEffects(int, int)` **ignoruje pozíciu** a vracia `m_worldParameters->environmentStatusEffects`; `breathable` je `!airless` sveta, výnimky iba cez `m_dungeonIdBreathable` | `StarWorldTemplate.cpp:473-483`, `StarWorldServer.cpp:2879` | nebezpečenstvá sú **per svet**, nie per bióm alebo región; stav planéty je preto per svet (5.1) |
| Status controller každej entity berie efekty cez `world()->environmentStatusEffects(position)` | `StarStatusController.cpp:518` | jediné miesto, kde by sa dala urobiť pozičná výnimka (kupola F20, sekcia 8.3) |
| `setPlanetType` nastaví `environmentStatusEffects = {}`, `airless` podľa nového biómu, nové počasie a oblohu, `terraformed = true`, pošle `WorldParametersUpdatePacket` | `StarWorldServer.cpp:1762-1799` | koniec FU terraformácie zmaže **všetky** nebezpečenstvá naraz; náš koniec premeny je ten istý krok |
| `setPlanetType` uloží `m_newPlanetType`; universe ho vyzdvihne (`pullNewPlanetType`) a zavolá `UniverseServer::updatePlanetType`, ktorý prepíše `typeName` a `weatherPool` v celestial databáze a pošle klientom `PlanetTypeUpdatePacket` | `StarUniverseServer.cpp:523-548, 976-979` | **predpoklad P4 z `power-grid-pipes.md` neplatí**: typ planéty sa do navigácie už zrkadlí; neprenáša sa iba `airless`, `environmentStatusEffects` a `primaryBiome` (sekcia 3, F22) |
| `reapplyBiome` pri terraformácii sektora nahradí dlaždicu, ak je to `mainBlock` alebo `subBlocks` starého biómu, **bez ohľadu na to, kto ju položil**; odstráni rastliny a objekty `biomePlaced`; hráčske objekty nechá; kvapaliny nemení | `StarWorldGeneration.cpp:1183-1290` | **predpoklad P3 platí iba čiastočne**: hráčska stavba z piesku na púšti sa premení; treba filter (zmena F21, sekcia 18) |
| Hráčom položené dlaždice majú `dungeonId = ConstructionDungeonId` (65532), vykopané `DestroyedBlockDungeonId` (65531) | `StarGameTypes.hpp:174-176` | filter „hráčska dlaždica“ existuje bez nového dátového poľa |
| Sektory označené `triggerTerraformSector` sa prepočítajú až pri ďalšom načítaní (`SectorGenerationLevel::Terraform`) | `StarWorldStorage.cpp:187-201, 628` | vzor „lenivo pri načítaní sektora“, ktorý použijeme aj pre premenu kvapalín (F48) |
| `celestial.visitableParameters(coord)` vracia parametre sveta bez jeho načítania | `StarCelestialLuaBindings.cpp:19` | prieskum (T0) beží bez letu na planétu |
| F17: `powerGrid.register / request / powered / networkInfo / fuelConsumed` | `StarPowerGridLuaBindings.cpp` | procesory sú bežné spotrebiče siete s triedou priority |
| `threatLevel` sa pri terraformácii nemení (vanilla ani celestial update ho neprepisuje) | `StarUniverseServer.cpp:533` | rešpektujeme: obývateľná ≠ ľahká |

### 2.4 Lokálna ochrana vo FU

| Objekt | Čo robí | Súbor |
|---|---|---|
| `isn_atmosregulator` / `…new` / `…warped` | každú sekundu `power.consume(120/220/320)`; ak uspeje, všetkým entitám v dosahu `range` 500 dá na 5 s `isn_atmosprotection` (16 imunít: dych, teplo, chlad, radiácia, kyselina, elektrina, tlak, plyn, jed); augmenty v slotoch pridajú ďalšie efekty | `objects/power/fu_atmosfilter/fu_atmosfilter.lua`, `stats/effects/fu_immunityeffects/isn_atmosprotection.statuseffect` |
| `pilch_shieldgenerator` | dýchateľnosť, gravitácia a ochrana dlaždíc v obdĺžniku cez `dungeonId` | `objects/pilch_shieldgenerator/` |
| `isn_atmoscondenser` | zo vzduchu vyrába itemy podľa biómu (napr. mesiac: `helium3gasliquid`, `liquidfuel`) | `objects/power/isn_atmoscondenser/` |
| Plyny a suroviny ako itemy | `fu_oxygen`, `fu_nitrogen`, `fu_carbondioxide`, `liquidnitrogenitem`, `fu_hydrogen`; hnojivá `ff_fertilizer`, `…2`, `…3`; `biospore` | `items/generic/crafting/` |

**Dôsledok:** FU už rieši „prežiť na zlej planéte“ (augmenty, regulátor). Nerieši „urobiť planétu dobrou“ inak ako jedným skokom. Tam je náš priestor.

---

## 3. Zmeny voči `docs/power-grid-pipes.md` sekcii 7

| # | `power-grid-pipes.md` | Tento dokument | Dôvod |
|---|---|---|---|
| Z1 | Etapy 1–5 idú za sebou | Mená a poradie etáp ostávajú, ale sú to **brány na osiach**; procesy jednotlivých osí bežia súbežne, keď je brána otvorená (6.3) | hráč s veľkou sieťou môže tlačiť viac osí naraz; čitateľnejšie „čo ma brzdí“ |
| Z2 | Jeden druh projektu (premena na FU bióm) | Dva druhy: **ustálenie** (bióm ostáva, nebezpečenstvá zmiznú) a **premena** (cieľový FU bióm) | ustálenie je hodnota, ktorú FU nemá (obývateľná sopečná planéta so svojimi rudami) |
| Z3 | Počiatočný vektor ručne podľa typu planéty | Počiatočný vektor sa **odvodí z FU status efektov** planéty cez mapovaciu tabuľku generovanú nástrojom (5.3) | FU update pridá bióm → nástroj ho nájde; neznámy efekt je hlasná chyba, nie tichá nula |
| Z4 | Stav projektu autoritatívne v universe `sb2_terraform_state` | Autoritatívny je **world property** sveta (`sb2_tf`); universe drží zrkadlo pre mapu, ekonomiku a frakcie | obnova zálohy sveta obnoví konzistentne aj projekt (13.3) |
| Z5 | P4: typ planéty sa do navigácie nedostane, F22 S–M | P4 neplatí (2.3). F22 sa zmenšuje na zrkadlo `airless`, `environmentStatusEffects`, `primaryBiome` a zlučuje sa s kanálom F47 | engine to z polovice už robí |
| Z6 | P3: overiť | P3 čiastočne neplatí; F21 dostáva filter `ConstructionDungeonId` namiesto „dotazu na hráčske dlaždice“ | `reapplyBiome` mení aj hráčske bloky z materiálu biómu |
| Z7 | Etapy 1–3 „iba čísla + efekty v kupole“ | Etapy 1–3 menia aj **celý svet**, ale iba cez zoznam status efektov a `airless` (F47), nie dlaždice | engine má efekty per svet; zmena je lacná, vratná a viditeľná |
| Z8 | Otázka 9: iba pri načítanom svete, neskôr pozadie | Ostáva; T3 pridáva voliteľný **dobeh z rezervy jadra** pri načítaní (6.6) | dohoda 9 platí, doplnok je opt-in |

Všetko ostatné zo sekcie 7 (jadro `sb2_terraform_core` na holdingu, jedno jadro na svet, `protect_radius`, potvrdenie etapy premeny vlastníkom, zálohy pred nevratným krokom, typy udalostí `terraform.*`) platí.

---

## 4. Hráčska slučka

```
Prieskum ──► Útočisko ──► Jadro + siete ──► Atmosféra ─┬─► Voda ──┐
(sken)      (regulátor   (listina,        (+ jedy,     │          ├─► Pôda/biosféra ──► [Premena povrchu] ──► Ustálenie ──► Kolónia
             FU / kupola  F17 energia,     radiácia)   └─► Klíma ─┘                      (iba „premena“)                (ekonomika,
             F20)         F19 potrubia)                                                                                    frakcie)
```

| Krok | Čo hráč robí | Čo vidí | Systémy |
|---|---|---|---|
| 0 **Prieskum** | naskenuje planétu (skener `sb2_tf_scanner` alebo vrstva v navigačnej konzole), bez pristátia | vektor planéty, zoznam FU nebezpečenstiev s ich osou a stupňom, či je planéta terraformovateľná, dostupné ciele, odhad dní a dennej spotreby pri plnom napájaní | `celestial.visitableParameters`, config (T0) |
| 1 **Útočisko** | postaví FU `isn_atmosregulator` (220 W) alebo kupolu `sb2_field_generator` s `hold_atmosphere` | dýchateľný priestor; regulátor chráni entity, kupola chráni priestor (kvapaliny, nepriatelia, NPC kolonisti) | FU, F17, F20 |
| 2 **Jadro** | listina kolónie (`sb2_colony_charter`), jadro `sb2_terraform_core`, voľba druhu a cieľa | plán: osi, brány, procesory, ktoré treba | holding (`raids.md` 3) |
| 3 **Siete** | generátory a batérie (F17), rúry a nádrže s plynmi a vodou (F19) | panel jadra: napájanie %, plnenie vstupov %, čo chýba | F17, F19 |
| 4 **Atmosféra** | procesor atmosféry (plyny potrubím), čistička (filtre) | `atm` rastie, `haz` klesá; pri prahu sa svetu zmení stupeň nebezpečenstva (napr. `biomepoison2` → `biomepoison1`) a nakoniec zmizne `biomeairless` | F47 |
| 5 **Voda** | hydro stanica: voda z intake na inom svete alebo z ľadu tejto planéty, potrubím | `hyd` rastie; ľad sa topí na vodu, jedovaté jazerá sa čistia (lenivo po sektoroch) | F19, F48 |
| 6 **Klíma** | termoregulátor (chladivo `liquidnitrogenitem` na horúcich, palivo na studených) | `temp` k 0; stupne tepla/chladu klesajú; mierne počasie | F47 |
| 7 **Pôda/biosféra** | semenáreň: hnojivá FU, `biospore`, semená | `bio` rastie; brána k premene | – |
| 8 **Premena povrchu** (iba „premena“) | potvrdenie vlastníka, záloha | vlny biómu mimo okruhu holdingu, nakoniec `setPlanetType` | F21, zálohy |
| 9 **Ustálenie** | udržať napájanie `stabilization_days` dní | odpočet; potom `terraform.completed` | – |
| 10 **Kolónia** | deedy FU, nájomníci | export kolónie do systému, záujem frakcií | ekonomika, FIS, nájazdy |

Pocit, ktorý má slučka dať: **„najprv prežívam v bubline, potom bublinu nepotrebujem“**. Elektrina je na začiatku život (kupola/regulátor, trieda `life`), na konci výroba (procesory, trieda `production`).

---

## 5. Model stavu planéty

### 5.1 Per svet, nie per región

Stav je **jeden vektor na svet** (planétu). Dôvody: engine má nebezpečenstvá a dýchateľnosť per svet (2.3), FU terraformer mení typ celého sveta a regionálne vektory by vyžadovali pozičné efekty pre každý bióm (drahé na sieti aj v status controlleri). Lokálne výnimky robia **kupoly F20** (pozičná výnimka, 8.3), FU regulátory (imunita entít) a FU microformery (lokálny bióm, náš systém ich ignoruje). Podzemie: keďže efekty sú per svet, ustálenie odstráni nebezpečenstvá aj v jaskyniach (rovnako ako FU terraformer); FU modifikátor `underground 1.2` sa tým stráca spolu s efektom.

Povolené svety: `CelestialWorld` s terestriálnymi parametrami, nie plynný obor, typ planéty na zozname `allowed_planet_types` (config), nie loď ani inštancia. Inde jadro povie dôvod.

### 5.2 Osi

| Os | Rozsah | Význam | Svetový efekt |
|---|---|---|---|
| `atm` | 0–100 | dýchateľná atmosféra a tlak | `atm ≥ breathable_at` (60): `airless = false`, odíde `biomeairless` / `fu_nooxygen` |
| `temp` | −3,0 … +3,0 | teplota; 0 = mierna | stupeň rodiny Teplo (kladná) alebo Chlad (záporná) podľa rebríka (9.1) |
| `haz` | 0–100 (100 = najhoršie) | radiácia, jed, kyselina, elektrina | stupeň zodpovedajúcej rodiny podľa rebríka |
| `hyd` | 0–100 | voda | spúšťa premenu kvapalín a ľadu (F48) pri prahoch |
| `bio` | 0–100 | biosféra | brána premeny povrchu; v ustálení iba informačná |

Odvodené číslo **Obývateľnosť** `H` (0–100 %) = minimum normalizovaných skóre osí, ktoré cieľ vyžaduje (ustálenie: `atm`, `temp`, `haz`; premena: všetkých päť). Panel vždy ukáže, ktorá os je minimum („Obývateľnosť 41 %, brzdí: teplota +1,8“).

### 5.3 Počiatočný vektor z FU efektov

Nástroj `tools/gen_terraform.py` (offline, ako `gen_chains.py`) prečíta všetky `biomes/**/*.biome` FU a vanilla, ich `statusEffects` a `airless` a vygeneruje `mod/configs/sb2_terraform_effects.config`:

```json
{
  "schema_version": 1,
  "fu_fingerprint": "<odtlačok FU, vzor industrial-chains>",
  "effects": {
    "ffbiomeheat2":           { "axis": "temp", "value": 2.0, "family": "heat" },
    "ffbiomecold3":           { "axis": "temp", "value": -3.0, "family": "cold" },
    "biomepoison2":           { "axis": "haz",  "value": 60, "family": "poison" },
    "radioactiveweathernew3": { "axis": "haz",  "value": 90, "family": "radiation" },
    "biomeairless":           { "axis": "atm",  "value": 0, "family": "air" },
    "insanitynew":            { "untouchable": true }
  },
  "biome_defaults": { "garden": { "hyd": 70, "bio": 100 }, "moon": { "hyd": 0, "bio": 0 }, "desertwastes": { "hyd": 5, "bio": 5 } }
}
```

Pri prieskume: vektor = štart `{ atm 100, temp 0, haz 0 }`, každý efekt z `visitableParameters().environmentStatusEffects` prepíše svoju os (pri viacerých efektoch na jednu os platí najhorší), `hyd` a `bio` z `biome_defaults[primaryBiome]`. Efekt, ktorý v tabuľke nie je, **zablokuje** ustálenie s hláškou „neznámy efekt `X` (FU update?), ustálenie nedostupné“ a do logu ide jedno varovanie; premena ostáva dostupná (končí `setPlanetType`, ktorý efekty zmaže). Efekt `untouchable` blokuje iba ustálenie (napr. šialenstvo atropusu sa nedá „vyčistiť“, iba premeniť).

### 5.4 Ciele

| Druh | Cieľ | Koniec |
|---|---|---|
| `stabilize` (ustálenie) | `atm ≥ 60` (ak bola planéta bez vzduchu), `|temp| ≤ 0,5`, `haz ≤ 10`; `hyd`, `bio` bez požiadavky | F47: prázdny zoznam efektov, `airless = false`; typ a bióm ostávajú; celestial dostane príznak `sb2_stabilized` |
| `convert` (premena) | vektor cieľového biómu z `targets` (iba biómy, ktoré má niektorý FU terraformer, zoznam generuje nástroj z `terraformBiome` 24 objektov) | F21 vlny + `setPlanetType(terraformPlanetType, terraformBiome)` presne ako FU |

Príklad `targets.arboreal = { atm: 80, temp: [−0.5, 0.5], haz: 5, hyd: 60, bio: 70 }`.

---

## 6. Procesy, brány a denný výpočet

### 6.1 Objekty

| Objekt | Tier | Os | Energia (trieda) | Vstupy za terraformačný deň (návrh, ladiť) |
|---|---|---|---|---|
| `sb2_terraform_core` | 4–5 | – | 50 W (`life`) | – ; panel, brány, výpočet |
| `sb2_tf_atmo_processor` | 4 | `atm` +4 | 600 W (`production`) | 40 `fu_oxygen` + 40 `fu_nitrogen` (plyn potrubím alebo slot) |
| `sb2_tf_scrubber` | 4 | `haz` −5 | 400 W | 10 filtrov (FU item podľa rodiny: napr. `fu_carbon` pre jed, `lead` pre radiáciu; zoznam v configu) |
| `sb2_tf_thermal` | 4–5 | `temp` ±0,2 k nule | 800 W | horúca planéta: 30 `liquidnitrogenitem`; studená: palivo kategórie `fuel` (generátor tepla) |
| `sb2_tf_hydro` | 5 | `hyd` +3 | 300 W | 200 jednotiek vody potrubím (`liquidwater`) alebo ľad z intake |
| `sb2_tf_seeder` | 5 | `bio` +3 | 200 W | 20 `ff_fertilizer*` + 5 `biospore` + 10 semien FU |

- Recepty v pásme FU tierov 4–5 (vision.md vanilla-like); suroviny iba FU itemy.
- Procesor patrí jadru, ak je v `holding_radius` (100) od listiny; jadro ich nájde **raz za deň** jedným `world.objectQuery` so zoznamom mien (nie per tick).
- Rovnaký procesor viackrát: výnosy sa sčítajú s útlmom `stack_falloff` (1,0; 0,7; 0,5; potom 0), strop 4 na typ. Dôvod: väčšia sieť pomáha, ale nekonečno nie.
- Vstupy cez slot (T1, bez potrubí) alebo port F19 (T2). Plyny z potrubia sú lacnejšie na logistiku, rovnaké na množstvo.

### 6.2 Terraformačný deň

- Dĺžka `day_seconds` = dĺžka ekonomického dňa (1 800 s) **načítaného času sveta** (Z8). Neaktívny svet čas nepočíta, nič neubúda.
- Procesor si počas dňa iba počíta: `powered_s` (+1 za každú sekundu, keď mu `powerGrid` pridelil energiu; jeden O(1) dotaz za sekundu), nič iné.
- Vstupy sa nespotrebúvajú priebežne, ale **pri uzávierke dňa**: procesor vezme zo slotov/nádrže `min(má, treba)`.
- Uzávierka: keď jadro načíta `day_seconds`, pošle ≤ 16 procesorom správu `closeDay(seq)`, zozbiera odpovede a spraví výpočet 6.4. Ak procesor neodpovie do 5 s (sektor sa práve uvoľnil), počíta sa ako 0 s dôvodom „procesor nedostupný“.

### 6.3 Brány

| Proces | Brána (config `gates`) | Text pri zatvorenej bráne |
|---|---|---|
| atmosféra, čistička | vždy | – |
| voda | `atm ≥ 30` a `|temp| ≤ 2,0` | „voda by sa vyparila: teplota +2,4 (treba ≤ 2,0)“ |
| klíma | `atm ≥ 20` | „bez atmosféry sa teplo neudrží: atm 12 (treba 20)“ |
| biosféra | `atm ≥ 60`, `|temp| ≤ 1,0`, `hyd ≥ 40`, `haz ≤ 20` | zoznam nesplnených |
| premena povrchu | cieľ dosiahnutý na `atm`, `temp`, `haz`, `hyd`; `bio ≥ convert_bio_min` (60); potvrdenie vlastníka; záloha hotová | – |
| ustálenie | všetky osi cieľa splnené | – |

Procesor so zatvorenou bránou nespotrebuje vstupy ani energiu (zahlási sa sieti ako nečinný, F17 mu nepridelí). Hráč tak nepláti za nič.

### 6.4 Výpočet dňa (čistá funkcia, Lua)

```
pre každý proces p s otvorenou bránou:
  f_power(p) = powered_s / day_seconds                      -- 0..1
  f_input(p) = min over vstupov (dodané / požadované)        -- 0..1
  f(p)       = min(f_power, f_input)
  delta(p)   = base_rate(p) × f(p) × size_mult[veľkosť] × stack_falloff × near_target(os)
os += Σ delta, orez do rozsahu a k cieľu (neprestrelí)
```

- `size_mult`: tiny 1,3, small 1,15, medium 1,0, large 0,85, huge 0,7, mega 0,55, immense 0,45, mammoth 0,3 (FU veľkosti z `terrestrial_worlds.config.patch`).
- `near_target`: posledných 20 % vzdialenosti k cieľu ×0,7 (koniec je pomalší, Stellaris pocit „dotiahnuť“).
- Výsledok dňa je záznam `{ seq, deltas, reasons[], f per proces }`. Dôvody sú i18n kľúče s argumentmi, rovnaký vzor ako dôvody ceny: `tf.reason.power { pct = 80, missing_w = 120 }`, `tf.reason.input { item, have, need }`, `tf.reason.gate { … }`, `tf.reason.size { mult }`, `tf.reason.near_target`.
- Determinizmus: žiadna náhoda vo výpočte. Rovnaký vstup = rovnaký výstup (testovateľné ako `sb2_pricing`).
- Odhad trvania pri aktuálnom tempe: ustálenie stredne zlej planéty (`moon_volcanic`: `atm 0`, `temp +2`, `haz 0`) ~15 dní pri plnom napájaní, ťažká premena (`infernus` → `arboreal`) ~45–60 dní; pri 30 min na deň 8 h, resp. 25–30 h načítaného času. Ladí sa v configu, sekcia 20 otázka 12.

### 6.5 Prahy a aplikácia na svet

Po výpočte jadro porovná nový vektor s prahmi rebríkov (9.1). Ak sa zmenil stupeň niektorej rodiny alebo `airless`, zavolá **jedno** F47 volanie s novým zoznamom efektov a zapíše udalosť `terraform.hazard_eased`. Prahy majú hysterézu 5 % (pri zapnutej regresii, 13.1), aby stupeň neblikal.

### 6.6 Dobeh z rezervy (T3, voliteľné)

Pri načítaní sveta po dlhšej neprítomnosti jadro raz spočíta „dni mimo“ (z ekonomických hodín, ktoré už mod má) a pustí najviac `catchup_max_days` (3) dní s `catchup_rate` 0,5, **iba z vstupov uložených v nádržiach a slotoch** a s `f_power = 0,5` (predpoklad, že sieť bežala na batériách sa nerobí; je to abstraktná rezerva jadra, ktorú hráč vopred naplnil). Default vypnuté (`catchup.enabled = false`), otázka 5.

---

## 7. Zobrazenie a dôvody

### 7.1 Panel jadra

| Blok | Obsah (príklad) |
|---|---|
| Hlavička | „Nová Eden – ustálenie • deň 9 • Obývateľnosť 41 % (brzdí: teplota +1,8) • odhad 11 dní pri dnešnom tempe“ |
| Osi | pruh na os: aktuálne / cieľ, dnešná zmena so znamienkom, stupeň FU efektu („Mierne teplo“ s ikonou FU), ďalší prah („pri +1,5 → Slabé teplo“) |
| Rozpis dňa | „Teplota −0,16 = 0,20 × napájanie 80 % × veľkosť 1,0“; „Atmosféra +0,0: chýba 40 `fu_nitrogen` (máte 0)“ |
| Procesory | meno, brána, napájanie % za deň, plnenie vstupov %, trieda priority v sieti F17 |
| Účet za deň | vstupy × cena na najbližšej známej stanici s dôvodom ceny („kyslík 17 px, +12 % blokáda Apexov“), energia v W a ktoré generátory ju dávajú (`powerGrid.networkInfo`) |
| Brány | zoznam s textom ako v 6.3 |
| Akcie | voľba cieľa (do začiatku premeny), „Pozastaviť“, „Zrušiť projekt“, „Potvrdiť premenu povrchu“ (vlastník), „Obnoviť pôvodné prostredie“ (13.2) |
| Prispievatelia | co-op: kto dodal koľko vstupov (kniha firmy 24, ak existuje) |

Panel sa obnovuje iba otvorený (2 s), dáta cez správu objektu (vzor `sb2_market`).

### 7.2 Mimo jadra

- **Skener / vrstva mapy:** vrstva „Terraformácia“ v navigačnej konzole (`docs/galaxy-map.md`, nová vrstva vo fáze T1): ikona projektu, etapa, `H`; terraformovateľné planéty vyznačené až po prieskume.
- **Popis planéty v navigácii:** po ustálení/premene celestial parametre (F47/F22) ukážu nový stav bez nebezpečenstiev.
- **Denník:** sekcia 10.4.
- **Na svete:** zmena stupňa FU efektu je viditeľná priamo v ikonách status efektov hráča (FU label „Moderate Heat“ → „Mild Heat“), bez nášho UI.

---

## 8. Engine vs Lua

### 8.1 Rozdelenie

| Úloha | Kde | Prečo |
|---|---|---|
| Prieskum, výpočet dňa, brány, dôvody, panel, udalosti, súhrny pre universe | **Lua** (`sb2_terraform` čistý modul + skripty objektov) | pravidlá a UI, rýchla iterácia, testy v 5.1/5.3/5.4 |
| Energia procesorov, triedy priorít | F17 (hotové) | – |
| Plyny a voda do procesorov, intake/outlet | F19 (v práci) | – |
| Kupola: dýchateľnosť a výnimka z efektov sveta v priestore, kvapaliny | F20 (v práci) + doplnok 8.3 | status controller je C++ |
| Zmena zoznamu nebezpečenstiev, `airless` a počasia sveta, zrkadlo do celestial | **F47 (nové)** | world parametre sú C++ štruktúra so sieťovým paketom |
| Hromadná premena kvapalín a materiálov (ľad → voda, kyselina → voda, láva → kameň), lenivo pri načítaní sektora | **F48 (nové)** | sken dlaždíc v Lua by bol per-tick sken sveta, zakázaný |
| Vlny biómu s rozpočtom, záloha sveta, filter hráčskych dlaždíc | F21 (+ zmena) | – |
| Typ planéty v navigácii | engine už robí; F22 zmenšené | 2.3 |

### 8.2 Prečo nie Lua pre dlaždice

Ľad → voda na planéte 8 000 × 4 000 dlaždíc je rádovo milióny buniek. Lua by musela čítať `world.material` po bunkách v načítaných oblastiach a znovu pri každom návrate (nevie, ktoré sektory už premenila). Engine pri načítaní sektora už aj tak prechádza dlaždice (`reapplyBiome`, generácia), takže premena tam stojí iba porovnanie mapovania na bunku a nič navyše za tick.

### 8.3 Doplnok k F20 (kupola `hold_atmosphere`)

Aby kupola naozaj „platila skôr než celá planéta“ (`power-grid-pipes.md` 8.4):

- `WorldServer/WorldClient::environmentStatusEffects(pos)` a `breathable(pos)` sa pozrú do zoznamu polí F20 (≤ 8 na svet, AABB test): vnútri kupoly s `hold_atmosphere` sa zo svetového zoznamu **odoberú** efekty z jej `env_remove` (default: všetky okrem `untouchable`) a `breathable = true`.
- Spotreba plynu kupoly za deň = `gas_per_volume × objem × (100 − atm) / 100`. **Čím lepšia planéta, tým lacnejšia kupola**: väzba, ktorú hráč pocíti.
- Kupola bez plynu alebo energie: po `collapse_cooldown_s` efekty sveta platia aj vnútri (návrat FU nebezpečenstva, žiadny trvalý následok). Udalosť `field.collapsed` už existuje.

---

## 9. Interakcia s FU nebezpečenstvami a status efektmi

### 9.1 Rebríky

Config `ladders` priraďuje hodnote osi stupeň FU efektu rodiny, z ktorej planéta vyšla:

| Rodina | Hodnota osi → efekt |
|---|---|
| `heat` (`temp > 0`) | ≥ 2,5 → `ffbiomeheat3`; ≥ 1,5 → `ffbiomeheat2`; ≥ 0,5 → `ffbiomeheat1`; inak nič |
| `cold` (`temp < 0`) | ≤ −3,5 → `ffbiomecold4`; ≤ −2,5 → `ffbiomecold3`; ≤ −1,5 → `ffbiomecold2`; ≤ −0,5 → `ffbiomecold1`; inak nič |
| `poison` (`haz`) | ≥ 70 → `biomepoison3`; ≥ 40 → `biomepoison2`; ≥ 10 → `biomepoison1`; inak nič |
| `radiation` (`haz`) | ≥ 70 → `radioactiveweathernew3`; ≥ 40 → `…2`; ≥ 10 → `radioactiveweathernew`; inak nič |
| `sulphuric` (`haz`) | 4 stupne `sulphuricweathernew4` … `sulphuricweathernew` |
| `desert` (`temp`) | ≥ 2,5 → `desertweathernewdeadly`; ≥ 1,0 → `desertweathernew`; inak nič |
| `air` (`atm`) | < 60 → pôvodné `biomeairless`/`fu_nooxygen` a `airless = true`; inak nič a `airless = false` |

- Rodina sa zachováva: planéta s vanilla `biomeheat` prejde rebríkom FU tepla iba ak je to v configu povolené (`allow_family_upgrade`); inak vanilla efekt drží do svojho prahu a potom zmizne. Nikdy nepridáme efekt, ktorý planéta nemala.
- Validátor (test + `gen_terraform.py`) overí, že každý efekt v rebríkoch existuje v FU assetoch; chýbajúci = chyba buildu, nie tichá medzera.
- `untouchable` efekty sa nikdy neodoberú ustálením; ostanú v zozname až do premeny.

### 9.2 Čo sa pre hráča mení

- FU imunity a odolnosti (`biomeheatImmunity`, `fireResistance` prah 0,4, EPP augmenty) fungujú bez zmeny, iba proti slabšiemu stupňu. Hráč pozná pokrok tým, že mu stačí horšia zbroj.
- FU regulátor (`isn_atmosprotection`) ostáva najlacnejšie útočisko a nie je nijako oslabený.
- Počasie: F47 vie vymeniť pool počasia za pool iného biómu (`weather_ladder`, napr. „mierne teplo“ = pool `desert`), aby zmizli FU búrky s efektmi (`fuheatblast3.weather`). Bez tejto voľby by na ustálenej planéte ostali smrtiace búrky.
- `threatLevel` sa nemení. Obývateľná planéta tier 6 má stále monštrá tier 6.
- `isn_atmoscondenser` číta bióm/typ sveta; po premene vyrába iné plyny. Je to FU správanie, nemeníme ho (a je to pekná spätná väzba).

---

## 10. Ekonomika

### 10.1 Vstupy ako tovar

- Plyny a filtre sa do `sb2_economy_tags.config` pridajú do **existujúcich** kategórií (T1): `fu_oxygen`, `fu_nitrogen`, `fu_carbondioxide`, `liquidnitrogenitem` → `fuel` s príznakom `gas`; hnojivá a `biospore` → `food` s príznakom `agri`; filtre podľa materiálu (`refined_metal`). Nová kategória `life_support` je otázka 10 (pamäť stanice +413 B na položku, `commodities.md`).
- Panel jadra ukazuje denný účet s cenami a dôvodmi z najbližšej známej stanice (vzor panelu siete, `power-grid-pipes.md` 5.2).
- Spotreba projektu sa posiela raz za deň ako **dopyt kolónie** (most na 13 Colony Demand, rovnaký mechanizmus ako palivo v `power-grid-pipes.md` 5.3): `availability` kategórie na najbližšej stanici v systéme klesá s dôvodom `reason.colony_demand` („−6 % terraformácia Nová Eden“). Strop `tf_drain_max` 0,10 za deň a kategóriu.
- Reťazce (`industrial-chains.md`): kyslík a dusík nemajú v FU recept z rúd, preto sa ich cena po reťazci nešíri; filtre áno (kov → filter).

### 10.2 Hotová kolónia mení systém

- Po `terraform.completed` sa holding stane **zdrojom kolónie**: najbližšia stanica v systéme dostane denne `availability += colony_supply × min(deeds, deeds_cap) / deeds_cap × H` v kategórii podľa `export_by_target` (ustálená sopečná → `ore`, premenená lesná/záhradná → `food`, ľadová → `fuel` voda/dusík), s dôvodom `reason.colony_supply` („−8 % dodávky z kolónie Nová Eden“).
- `exports` staníc (2 kategórie zo seedu, `auto-stations.md`) sa **nemenia**; kolónia je aditívny modifikátor. Ak je holding zároveň stanicou (Trade Post), háčik `specialization` podľa `world.type()` dostane po premene nový typ sveta a export sa odvodí z neho.
- Emergentný reťaz bez nového pravidla: viac ponuky → vyšší `daily_turnover` stanice → stanica je atraktívnejší cieľ R4 blokády (`influence-system.md` 2.3). Kolónia tak môže priniesť vojnu do systému.

### 10.3 Frakcie

| Fáza | Reakcia | Mechanizmus |
|---|---|---|
| T2 (v1.0, s nájazdmi) | terraformovaný holding je lákavejší | `value(H)` v skóre RAID (`raids.md` 4.2) dostane člen `+ tf_value × H/100` (strop 0,5); Opportunist ho cíti viac (už má `+w_v`) |
| T2 | reputácia | zdroj `terraform` do `sb2_reputation`: frakcia so sférou v systéme a osobnosťou Trader `+30`, Isolationist `−20`, raz za projekt, s denným stropom (zdroje a čísla v configu reputácie) |
| T3 (v2.0, agendy) | **nárok** (`COVET(world)`) | frakcia so sférou do `neighbour_distance`, osobnosť Aggressor/Opportunist, `H ≥ 80`: ohlási nárok (`faction.covets_world`, s 3), ponúkne voľby: odvod (podiel z `colony_supply` frakcii, reputácia +), odmietnutie (`hostility +0,15`, nájazd pravdepodobnejší), postúpenie protektorátu (holding ostáva hráčov, frakcia dostane vplyv v systéme, nájazdy od nej ustanú) |
| T3 | pamäť | inter-faction memory v2.0: frakcia si pamätá, kto jej kolóniu odmietol |

Panel frakcie ukazuje motiváciu („COVET: Nová Eden, obývateľnosť 86 %, agresia 3/5“), rovnako ako ostatné akcie (transparentná AI).

### 10.4 Denník udalostí

Doplnok k typom z `power-grid-pipes.md` 5.4 (`terraform.stage_done`, `terraform.stalled`, `terraform.completed`):

| Typ | `s` | Kedy | Parametre |
|---|---|---|---|
| `terraform.started` | 1 | jadro založilo projekt | `planet`, `kind`, `target` |
| `terraform.hazard_eased` | 2 | stupeň FU efektu klesol alebo zmizol, alebo `airless` → dýchateľné | `planet`, `family`, `from` (label FU), `to` |
| `terraform.habitable` | 3 | `H` prvý raz ≥ 100 % pre cieľ | `planet` |
| `terraform.external_change` | 2 | typ planéty zmenený mimo projektu (FU terraformer) | `planet`, `from`, `to` |
| `faction.covets_world` | 3 | T3 nárok | `faction`, `planet` |

Strop: najviac `tf_events_per_day` (3) na projekt mimo `s = 3`.

---

## 11. Co-op

- Výpočet dňa, F47, F48, vlny a zálohy robí **iba server** sveta. Klienti vidia výsledok cez world parametre (paket F47) a panel cez správu objektu.
- Vstupy a energiu môže dodať ktokoľvek; prispievatelia sa zapisujú podľa uuid (`contributors`). Ak existuje firma (24), každá uzávierka dňa zapíše do knihy riadok `tf_input` s hodnotou vstupov podľa trhovej ceny (iba záznam, nič sa nestrháva).
- Voľba cieľa, zrušenie, potvrdenie premeny a obnova pôvodného prostredia: vlastník holdingu alebo admin (zhodné s `power-grid-pipes.md` 7.5). Ostatní vidia tlačidlá zošednuté s dôvodom.
- Dvaja hráči na rôznych svetoch: projekt beží iba tam, kde je svet načítaný. Projektov môže bežať viac naraz (strop `max_active_projects` 3 v universe, jeden na svet).
- Universe zrkadlo sa posiela raz za deň a je idempotentné podľa `seq` (vzor `power-grid-pipes.md` 11).

---

## 12. Výkon (< 1 ms na entitu)

| Časť | Frekvencia | Cena | Lazy pravidlo |
|---|---|---|---|
| Procesor `update` | `scriptDelta` 60 (1 s) | 1 dotaz `powerGrid.powered`, +1 k počítadlu: µs | žiadne `callScriptedEntity`, žiadne dotazy na svet |
| Jadro `update` | 1 s | počítadlo času dňa | – |
| Uzávierka dňa | raz za 1 800 s načítaného času | 1 `objectQuery`, ≤ 16 správ, výpočet O(procesory + osi) < 0,1 ms | – |
| F47 aplikácia | iba pri zmene stupňa (typicky 5–15× za projekt) | 1 paket world parametrov | nikdy periodicky |
| F48 premena | v načítaných sektoroch rozpočet `conversionTilesPerTick` (napr. 4 096 dlaždíc ≈ 4 sektory) alebo `conversionMsPerTick` 1 ms na tick servera; nenačítané sektory pri ich načítaní | O(dlaždice sektora) raz na sektor a úlohu | sektor si pamätá `conversion_seq`, nikdy sa nespracuje dvakrát |
| Vlny F21 | počas premeny povrchu | rozpočet ms/tick (F21) | iba načítaný svet + lenivé sektory |
| Kupola (F20 doplnok) | pri dotaze status controllera | O(polia ≤ 8) AABB | – |
| Panel | iba otvorený, 2 s | O(procesory) | – |
| Universe zrkadlo | raz za deň na projekt | ~1 KB | – |

Žiadna časť neskenuje svet per tick. F18 (`/sb2perf`) sa použije na porovnanie scenára „projekt s 12 procesormi“ pred a po.

---

## 13. Zlyhania, vratnosť, bezpečnosť savu

### 13.1 Výpadok energie a vstupov

| Situácia | Následok | Vratné? |
|---|---|---|
| Brownout/blackout siete | procesory dostanú menej `powered_s`, `f` klesne, os sa hýbe pomalšie alebo stojí; po celom dni s `f = 0` udalosť `terraform.stalled` | áno, iba čas |
| Chýba vstup | to isté, dôvod s menom itemu | áno |
| Kupola stratí energiu/plyn | po cooldown sa vnútri prejavia efekty sveta (aktuálny stupeň, nie pôvodný) | áno, hneď po obnove |
| Dlhý výpadok | **žiadna regresia** osí (zhodné s `power-grid-pipes.md` 7.3) | – |
| Voliteľná regresia (`regression.enabled`, default `false`, „ťažký režim“) | po `regression_after_days` (3) dňoch so `f = 0` klesá každá os o `drift` (0,5 %/deň vzdialenosti, nikdy pod štart); stupne FU sa môžu vrátiť (hysteréza 5 %) | áno |
| Počas ustálenia (krok 9) výpadok | odpočet `stabilization_days` stojí, nenuluje sa | áno |

Dôvod „bez regresie“: projekt je dlhý a hráč nie je stále na planéte; trest za odchod by projekt urobil otravným. Tlak na energiu robí kupola (život) a tempo (čas).

### 13.2 Čo je nevratné a ako to chránime

| Krok | Vratnosť | Ochrana |
|---|---|---|
| F47 zmena efektov/`airless`/počasia | vratné: `sb2_tf.env_original` drží pôvodný zoznam, `airless` a pool počasia | tlačidlo „Obnoviť pôvodné prostredie“ (vlastník), admin `/sb2 tf revert-env` |
| F48 premena kvapalín/materiálov | nevratné | záloha sveta pred prvou úlohou projektu (F21 záloha), potvrdenie vlastníka pri prvom spustení, `skip` hráčskych dlaždíc |
| F21 vlny + `setPlanetType` | nevratné | záloha pred prvou vlnou a pred `setPlanetType` (F21), potvrdenie, `protect_radius`, filter `ConstructionDungeonId` |
| Zrušenie projektu | zastaví procesy; osi a svet ostanú, kde sú | pred premenou možno obnoviť prostredie (vyššie) |

Zálohy: `<storage>/sb2_backups/<world>_<deň>_<krok>.world`, drží 2 posledné na svet; panel ukáže, kde sú a ako obnoviť (postup v `docs/local-testing.md` doplniť pri T2). Ak záloha zlyhá (disk), krok sa **nespustí** a panel povie prečo.

### 13.3 Úložisko a konzistencia

- Autoritatívny stav: world property `sb2_tf` (5.1, Z4). Záloha sveta teda obsahuje aj projekt; obnovenie nevytvorí rozpor „universe hovorí deň 30, svet vyzerá ako deň 10“.
- Universe zrkadlo `sb2_terraform_state` sa pri načítaní sveta prepíše zo sveta (svet vyhráva), s varovaním v logu, ak sa líšilo o viac ako 1 `seq`.
- Svet bez forku (vanilla OSB): F47 mení iba **štandardné** polia `TerrestrialWorldParameters` (`environmentStatusEffects`, `airless`, `weatherPool`), takže svet sa načíta aj bez forku a ostane v poslednom stave; procesory povedia „vyžaduje engine sb2“ a nič nespotrebujú.
- Mod odinštalovaný: world property a parametre objektov sú neškodné; svet ostáva tak, ako bol.
- Neznáma `schema_version` v `sb2_tf` alebo zrkadle = projekt vypnutý s hlasnou chybou, nič sa neprepíše (vzor `event-log.md` 8). Migrácie cez `sb2_migrations`.

---

## 14. Dátové štruktúry

| Dáta | Kde | Schema |
|---|---|---|
| `mod/configs/sb2_terraform.config`: `day_seconds`, `size_mult`, osi, `breathable_at`, `ladders`, `weather_ladder`, `gates`, `targets`, `processors` (energia, vstupy, `base_rate`, os), `stack_falloff`, `near_target`, `stabilization_days`, `regression`, `catchup`, `allowed_planet_types`, `protect_radius`, `economy` (`tf_drain_max`, `colony_supply`, `export_by_target`, `deeds_cap`), `events`, `limits` (`max_active_projects`, `max_processors_per_type`) | assety | `schema_version: 1` |
| `mod/configs/sb2_terraform_effects.config` (generované, 5.3) | assety | 1 + `fu_fingerprint` |
| World property `sb2_tf` | svet | `{ v: 1, project: { id, kind, target, holding, owner_uuid, start_vector, vector, stage, status (active/paused/stalled/stabilizing/completed/cancelled), day_seq, day_progress_s, last_day { deltas, reasons, f }, env_original { effects, airless, weather }, env_applied { family: stupeň }, conversion { jobs: [ { id, seq, kind } ] }, backups: [ { path, day, step } ], contributors: { <uuid>: { items_value, days } }, planet_type_seen } }` ≈ 1–2 KB |
| Storage procesora | objekt | `{ v: 1, powered_s, day_seq }` |
| Universe zrkadlo `sb2_terraform_state` | mod storage | `{ schema_version: 1, projects: { <celestial key>: { holding, kind, target, stage, H, vector, day_seq, status } } }`, strop `max_holdings` 8 → < 2 KB |
| Celestial príznak | celestial parametre cez F47 kanál | `sb2_stabilized: true` / `terraformed: true` (vanilla) |

---

## 15. Edge cases

| Prípad | Správanie | Trieda |
|---|---|---|
| Svet sa uvoľní uprostred dňa | `day_progress_s` uložený, pokračuje pri ďalšom načítaní | – |
| Jadro rozbité | projekt `paused`, stav ostáva v `sb2_tf`; nové jadro na tom istom svete ponúkne „pokračovať“ | – |
| Listina holdingu odstránená | projekt `paused` s dôvodom; procesy stoja | – |
| Druhé jadro | „projekt už beží“, žiadny druhý stav | – |
| FU terraformer použitý počas projektu | pri načítaní `typeName ≠ planet_type_seen`: vektor sa prepočíta z nových efektov (po `setPlanetType` sú prázdne → atm, temp, haz splnené), udalosť `terraform.external_change`; premena na iný cieľ sa ponúkne znova | – |
| FU microformer v okruhu | mení lokálny bióm, efekty sveta nie; ignorujeme | – |
| Neznámy FU efekt po update FU | ustálenie zablokované s hláškou, premena dostupná, warn raz | P2 |
| Rebrík odkazuje na efekt, ktorý FU zmazal | chyba validátora pri načítaní configu, systém sa vypne s hláškou | P1 |
| Svet bez forku, jadro položené | „vyžaduje engine sb2 (F47)“, nič nespotrebuje | – |
| Plynný obor, mesiac bez povrchu, loď, inštancia | jadro odmietne s dôvodom | – |
| F48 úloha a hráčova nádrž s vodou z blokov | hráčske dlaždice (`ConstructionDungeonId`) a chránené dungeony sa preskočia | – |
| Kvapalina v hráčskej stavbe (nie dlaždica) | kvapalina nemá `dungeonId`; F48 kvapaliny mení iba v bunkách, kde dlaždica pozadia nie je hráčska a bunka je mimo `protect_radius` | P2, ak preteká |
| Záloha zlyhá | nevratný krok sa nespustí, panel a log | – |
| Dva procesory rovnakého typu na hrane okruhu | počíta sa iba v `holding_radius`, inak „mimo dosahu jadra“ | – |
| Hráč odíde a vráti sa o 50 dní | žiadna zmena (alebo dobeh ≤ 3 dni, ak zapnutý) | – |
| Regresia zapnutá a stupeň osciluje na prahu | hysteréza 5 % | – |

---

## 16. Fázy T0–T3

(T = terraformácia; nezamieňať s fázami prekladu v `fu-translation-cs.md`. Mapovanie na `power-grid-pipes.md` 13: tamojšie T1 = naše T1–T2, tamojšie T2 = naše T3.)

| Fáza | Obsah | Engine | Závisí od | Verzia |
|---|---|---|---|---|
| **T0 Prieskum** | `gen_terraform.py`, `sb2_terraform_effects.config`, `sb2_terraform.config` (osi, rebríky, ciele), čistý modul `sb2_terraform` (vektor, odhad, výpočet dňa, dôvody) s testami, skener a panel prieskumu iba na čítanie | žiadny | – | môže ísť hneď (malé, nič nemení) |
| **T1 Atmosféra a klíma (ustálenie)** | jadro, procesory atmosféry, čistička, termoregulátor; vstupy cez sloty; F47 rebríky a počasie; udalosti; vrstva mapy; denný účet z trhu; dopyt kolónie | **F47**, F17 (hotové) | holding (`raids.md` A), 13 Colony Demand | v2.0 (podľa roadmapy riadok 30), skôr ak autor chce |
| **T2 Voda, pôda, kupoly** | hydro, semenáreň, porty F19 pre plyny a vodu, intake/outlet, F48 premena kvapalín/ľadu, kupola `hold_atmosphere` s doplnkom 8.3 a spotrebou podľa `atm`, zdroj kolónie, `value(H)` pre nájazdy, reputácia | **F48**, F19, F20 (+ 8.3) | T1, nájazdy A (pre `value`) | v2.0 |
| **T3 Premena a následky** | premena povrchu (vlny F21 s filtrom), `setPlanetType`, zálohy; zrkadlo F22/F47 do celestial; nárok frakcie `COVET`; voliteľný dobeh; voliteľná regresia; kniha firmy | F21 (+ zmena), F22 (zmenšené) | T2, agendy frakcií v2.0 | v2.0+ |

Každá fáza je hrateľná sama: po T1 sa dá dokončiť ustálenie planéty bez potrubí; T2 pridá premenu ľadových a jedovatých svetov na obývateľné bez zmeny biómu; T3 pridá zmenu biómu.

---

## 17. Test plan

### 17.1 Unit testy (Lua, `mod/tests/`, 5.1/5.3/5.4)

1. Vektor z efektov: `moon_volcanic` (`ffbiomeheat2`, `biomeairless`) → `atm 0, temp +2, haz 0`; viac efektov na os → najhorší; neznámy efekt → `stabilize` zablokované s kľúčom dôvodu; `untouchable` → iba `convert`.
2. Rebríky: hranice prahov (2,5 / 1,5 / 0,5), studená strana, `air` pri 59/60; rodina sa nezmení.
3. Výpočet dňa: `f = min(power, input)`, `size_mult`, `stack_falloff` (1; 0,7; 0,5; 0), `near_target`, orez k cieľu (neprestrelí), determinizmus (dvakrát rovnaký vstup = rovnaký výstup).
4. Brány: voda zatvorená pri `temp +2,4`, procesor so zatvorenou bránou nespotrebuje vstupy.
5. Žiadna regresia pri `f = 0`; s `regression.enabled` drift a hysteréza; nikdy pod štart.
6. Udalosti: `hazard_eased` iba pri zmene stupňa; strop `tf_events_per_day`; `stalled` po celom dni `f = 0`.
7. Zrkadlo: idempotentné podľa `day_seq`; svet vyhráva nad universe; neznáma `schema_version` → fail-closed.
8. Config: validátor (osi, ciele, procesory, rebríky odkazujú na existujúce efekty podľa `sb2_terraform_effects.config`); i18n kľúče `tf.*`, `event.terraform.*` vo všetkých troch jazykoch.
9. Ekonomika: dopyt kolónie stiahne `availability` so stropom; `colony_supply` s `deeds_cap` a `H`.

### 17.2 C++ gtest (fork)

- F47: `setEnvironmentStatusEffects` → uložené do world parametrov, prežije uloženie/načítanie, paket klientom, neznámy efekt → chyba bez zmeny; `setAirless`; výmena poolu počasia; zrkadlo do celestial (`visitableParameters` po zmene vracia nový zoznam).
- F48: mapovanie materiálu a kvapaliny; preskočí `ConstructionDungeonId` a chránené dungeony; rozpočet za tick; nenačítaný sektor sa premení pri načítaní a druhýkrát už nie (`conversion_seq`); zrušenie úlohy.
- F21 zmena: `reapplyBiome` nechá hráčsky blok z materiálu biómu.
- F20 doplnok: `environmentStatusEffects(pos)` vnútri kupoly bez odobratých efektov, mimo s nimi.

### 17.3 In-game (fork build v `C:\Users\rasti\sb2_engine`, hra pred inštaláciou vypnutá, **kópia** sveta)

1. T0: skener na `moon_volcanic` a `infernus` ukáže vektor, efekty FU s labelmi, ciele a odhad; na plynnom obre „neterraformovateľné“.
2. T1: holding + jadro + 2 procesory na mesiaci; po dni (alebo admin `/sb2 tf day`) rozpis s dôvodmi sedí s configom.
3. Vypnúť polovicu generátorov: `f` klesne, rozpis ukáže „napájanie 50 %“; vypnúť všetko na celý deň: `terraform.stalled`, osi nepoklesnú.
4. Prekročiť prah tepla: ikona status efektu hráča sa zmení z „Moderate Heat“ na „Mild Heat“, v denníku `terraform.hazard_eased`; druhý klient v co-ope vidí to isté.
5. `atm ≥ 60`: bez FU augmentu sa dá dýchať mimo kupoly; navigácia (po F47 zrkadle) ukáže planétu bez nebezpečenstiev.
6. „Obnoviť pôvodné prostredie“: efekty a `airless` sú späť presne pôvodné.
7. Uložiť a znovu načítať svet uprostred dňa: `day_progress_s` pokračuje.
8. Spustiť vanilla OSB build s tým istým svetom: svet sa načíta v poslednom stave, jadro hlási „vyžaduje engine sb2“.
9. T2: ľadový svet, F48 úloha ľad → voda: v načítanej oblasti sa ľad mení postupne bez poklesu TPS (`/sb2perf`), hráčska ľadová stena ostane; vzdialený sektor sa premení pri prílete.
10. T2: kupola na mesiaci: vnútri bez efektov, po odpojení plynu po cooldown efekty späť; spotreba plynu klesá s rastom `atm`.
11. T3: premena na kópii: záloha vznikne pred prvou vlnou, vlny obídu okruh holdingu, hráčska stavba z piesku ostane, po prahu `setPlanetType`, navigácia ukáže nový typ.
12. Použiť FU terraformer na svete s projektom: `terraform.external_change`, vektor prepočítaný.
13. Ekonomika: blokáda v systéme zdraží kyslík, panel jadra ukáže dôvod; po dokončení najbližšia stanica ukáže `reason.colony_supply`.

---

## 18. Návrh riadkov pre `docs/engine-fork.md` sekciu 3

Najvyššie použité číslo v `docs/` je F43 (`docs/trading-company.md`). Nové riadky od F47; ak `docs/player-power.md` medzitým čísla obsadí, prečíslujú sa.

| # | Funkcia | Prečo Lua nestačí | Náročnosť (odhad) | Upstream |
|---|---|---|---|---|
| F47 | Úprava prostredia sveta za behu: `world.environmentParameters()`, `world.setEnvironmentStatusEffects(list)`, `world.setAirless(bool)`, `world.setWeatherFromBiome(biome)`; mení kópiu `TerrestrialWorldParameters` (iba štandardné polia), pošle `WorldParametersUpdatePacket`, prestaví domény počasia; zrkadlo do celestial databázy kanálom ako `pullNewPlanetType` (`environmentStatusEffects`, `airless`, `weatherPool`, `primaryBiome`, voliteľný príznak `sb2_stabilized`) + `PlanetTypeUpdatePacket` klientom; neznámy efekt → chyba bez zmeny | world parametre a ich sieťový paket nemajú Lua setter; jediná dnešná cesta (`setPlanetType`) zmaže všetko naraz a zmení typ | S–M | možno (všeobecne užitočné) |
| F48 | Lenivá premena oblasti: `world.queueConversion { id, area = surface|world|rect, liquids = { from = to|"none" }, materials = { from = to | { liquid = x } }, mods = {…}, skip = construction+protected }`, `world.conversionStatus(id)`, `world.cancelConversion(id)`; načítané sektory s rozpočtom `conversionTilesPerTick`/`conversionMsPerTick` (fidelity config), nenačítané pri načítaní cez `conversion_seq` v metadátach sektora (vzor `SectorGenerationLevel::Terraform`); úlohy v metadátach sveta | per-tick sken dlaždíc v Lua je zakázaný a bez pamäti sektorov by sa robil opakovane | M | nie |

Zmeny existujúcich riadkov (zapísať do engine-fork.md spolu s F47/F48):

- **F20**: `hold_atmosphere` = pozičná výnimka v `environmentStatusEffects(pos)` a `breathable(pos)` na serveri aj klientovi (zoznam `env_remove`), hák spotreby plynu (8.3).
- **F21**: namiesto „dotazu na hráčske dlaždice“ filter v `reapplyBiome`: preskočiť dlaždice s `dungeonId == ConstructionDungeonId` a chránené dungeony; vrátiť počet zmenených dlaždíc; záloha platí aj pre prvú úlohu F48.
- **F22**: P4 neplatí (typ a počasie engine zrkadlí cez `pullNewPlanetType` → `updatePlanetType`); riadok sa zmenšuje na S a zlučuje s kanálom zrkadla F47 (overiť navigáciu a mapu).

---

## 19. Riziká

| Riziko | Dopad | Zmiernenie |
|---|---|---|
| Ustálenie je „lepší FU terraformer“ a zlacní progres | balans FU | tier 4–5, desiatky dní, vysoká energia (1–3 kW), `threatLevel` sa nemení; čísla v configu |
| FU update premenuje alebo zmaže efekty | rozbité rebríky | odtlačok FU, validátor, hlasné vypnutie, `gen_terraform.py` pri update FU |
| F48 poškodí hráčske stavby | P0 | filter `ConstructionDungeonId`, `protect_radius`, záloha pred prvou úlohou, test 17.3/9 na kópii |
| Engine práca (F47, F48 + zmeny F20–F22) rastie | čas v C++ | F47 je malý a dáva T1 celé; F48 až v T2; každá fáza hrateľná sama |
| Projekt je nudné čakanie | hráč odíde | brány a súbežné osi dávajú rozhodnutia; viditeľné stupne FU; kupola dáva tlak; voliteľný dobeh |
| Kolónia rozkolíše trh v systéme | P2 balans | `colony_supply` so stropom a `deeds_cap`, dôvod v cene |
| Status efekty per svet v podzemí (FU `underground 1.2`) zmiznú | menej hrozieb v jaskyniach | zhodné s FU terraformerom; uvedené v paneli prieskumu |

---

## 20. Otvorené otázky pre autora

1. **Dva druhy projektu, ustálenie a premena?** Návrh: **áno**; ustálenie je nová hodnota (obývateľná planéta so svojimi rudami), premena je FU-kompatibilný koniec.
2. **Stav per svet, lokálne iba kupoly/FU regulátor?** Návrh: **áno**; engine má efekty per svet, regionálne vektory by boli drahé a nečitateľné.
3. **Nebezpečenstvá slabnú po stupňoch FU efektov (rebríky, F47)?** Návrh: **áno**; nové efekty netvoríme, nikdy nepridáme efekt, ktorý planéta nemala.
4. **Regresia pri výpadku energie?** Návrh: **nie** (iba stojí); regresia ako voliteľný „ťažký režim“ v configu, default vypnutý.
5. **Postup iba pri načítanom svete?** Návrh: **áno** (dohoda 9 z `power-grid-pipes.md`); v T3 voliteľný dobeh z rezervy jadra, max 3 dni, polovičné tempo, default vypnutý.
6. **Terraformačný deň = ekonomický deň načítaného času (1 800 s)?** Návrh: **áno**, jedno tempo pre celý mod.
7. **`threatLevel` po terraformácii nemeniť?** Návrh: **áno** (FU balans, vanilla tiež nemení).
8. **Koniec premeny identický s FU terraformerom (`setPlanetType`, prázdne efekty)?** Návrh: **áno**.
9. **FU terraformer na svete s projektom povoliť a projekt prepočítať?** Návrh: **áno**, nikdy neblokovať FU.
10. **Nová kategória trhu `life_support`?** Návrh: **nie v T1** (plyny do `fuel` s príznakom `gas`, hnojivá do `food`); rozhodnúť po T2 podľa merania veľkosti stavu.
11. **Kolónia ako aditívna ponuka najbližšej stanice, `exports` nemeniť?** Návrh: **áno**.
12. **Trvanie: ustálenie ~15 dní, ťažká premena 45–60 dní pri plnom napájaní?** Návrh: **áno ako štart**, ladiť v playteste.
13. **Frakcie: v1.0 iba `value(H)` v nájazdoch a reputácia, nárok `COVET` až s agendami v2.0?** Návrh: **áno**.
14. **Potvrdenie premeny, zrušenie a obnovu prostredia smie iba vlastník holdingu alebo admin?** Návrh: **áno** (zhodné s 7.5).
15. **Strop: jeden projekt na svet, `max_active_projects` 3 na vesmír?** Návrh: **áno**.
16. **Autoritatívny stav vo world property, universe iba zrkadlo (zmena Z4)?** Návrh: **áno**, obnova zálohy sveta je potom konzistentná.
17. **Nové engine riadky F47 a F48 a zmeny F20/F21/F22 zapísať do `engine-fork.md`?** Návrh: **áno** po schválení tohto dokumentu.
18. **T0 (prieskum, iba čítanie) robiť hneď, mimo poradia v2.0?** Návrh: **áno**, je malé, nič nemení a ukáže hráčom, kam systém mieri.

---

**Rozhodnutie autora 2026-12-31:** všetky navrhnuté odpovede v sekcii 20 sú prijaté. Riadky enginu F47–F48 a zmeny F20/F21/F22 sú zapísané v `docs/engine-fork.md`.

## Status

- **Verzia**: v1 (otázky rozhodnuté 2026-12-31)
- **Dátum**: 2026-12-31
- **Stav**: návrh, bez kódu, čaká na rozhodnutie autora k otázkam v sekcii 20
- **Závislosti**: F17 (hotové), F19 a F20 (v práci), F21, F22 (zmenšené), nové F47, F48; holding (`docs/raids.md`), 13 Colony Demand, denník udalostí, F4 zrkadlo, vrstvy mapy (`docs/galaxy-map.md`), agendy frakcií v2.0 pre T3
- **Zmeny voči `docs/power-grid-pipes.md` 7**: sekcia 3 (Z1–Z8); po schválení doplniť do power-grid-pipes.md 7 odkaz na tento dokument a opraviť P3/P4 v jeho tabuľke 2.7

## Stav implementácie T0 (prieskum)

Hotové: `tools/gen_terraform.py`, `sb2_terraform.config`, `sb2_terraform_effects.config`, `sb2_terraform` / `_view` / `_world`, objekt `sb2_tf_scanner` s panelom (iba čítanie). Upresnenia oproti návrhu:

- Pravidlá efektov (os, hodnota, rodina) a `biome_defaults` sú ručné v `sb2_terraform.config`; generátor ich overí voči FU, doplní cesty, ciele a odtlačok.
- Zdrojom hrozieb je **živý svet** (`world.environmentStatusEffects`, `world.breathable`), lebo po `setPlanetType` celestial databáza hrozby a `primaryBiome` neaktualizuje; celestial dodá bióm, veľkosť a kvapaliny.
- Premena ponúka iba cieľové biómy bez hrozieb a so vzduchom; všetky majú cieľ z príkladu `arboreal` (`goals.convert`, výnimky `target_overrides`).
- Rozsah teploty je −4 až +4 (rebrík chladu ide po `ffbiomecold4`); rodiny `cold0`, `jungle`, `desert`, vanilla heat/cold/radiation majú vlastné rebríky, aby nikdy nepribudol efekt, ktorý planéta nemala.
- `excluded_planet_types` namiesto `allowed_planet_types`; vrstva v navigačnej konzole (prieskum bez letu) a denníková udalosť nie sú súčasťou T0.

## Stav implementácie T1 (ustálenie)

Hotové: jadro `sb2_terraform_core` s panelom, procesory `sb2_tf_atmo_processor`, `sb2_tf_scrubber`, `sb2_tf_thermal` (kontajnery so slotmi, napájanie cez FU `power` / F17), čisté moduly `sb2_tf_project` (deň, rebríky, vstupy, ustaľovanie), `sb2_tf_engine` (F47, obnova), `sb2_tf_events`, `/sb2 tf status|day|revert`, udalosti `terraform.*` v denníku. Stav: world property `sb2_tf` (`{ v = 1, project, env_original }`), `sb2_tf_active` pre procesory.

Odchýlky od návrhu:

- Holding (`sb2_colony_charter`, `raids.md`) ešte neexistuje: stredom a vlastníkom je jadro (vlastník = kto projekt spustil, dosah `holding_radius` od jadra).
- Zo slotov sa berie `min(má, treba × napájaný podiel dňa)`, nie celá denná dávka pri výpadku energie.
- Jadro bez energie zastaví postup aj odpočet ustaľovania (podiel dňa s napájaným jadrom ohraničuje procesory).
- Počasie: po prvom zoslabnutí pool biómu `barren` (jasno), po dokončení `forest` (`hyd ≥ 40`) alebo `barren`, nie `desert` (FU púštne počasie má vlastné búrky).
- Nie je v T1: universe zrkadlo `sb2_terraform_state`, strop `max_active_projects`, vrstva mapy, denný účet z trhu, dopyt kolónie (10.1), zálohy (T1 nič nevratné nerobí).
- Premena na iný bióm ostáva v T3, jadro ponúka iba ustálenie.
