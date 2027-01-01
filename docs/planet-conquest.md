# Dobývanie a obrana planét (`sb2_planets`) – Design Document (rozšírenie 34 Player Power; PC0 hneď po útoku na stanicu A0)

**Rozhodnutie autora 2027-01-01:** návrh schválený, všetkých 18 navrhnutých odpovedí na otvorené otázky je prijatých. Pred kódom treba overiť sondy v hre (sekcia testov) a dorobiť engine riadky F64 a F66.

Firma co-op skupiny dnes vlastní **stanice** (vplyvom alebo silou, `docs/player-power.md`, `docs/station-assault.md`) a **holdingy** (vlastné kolónie s listinou, `docs/raids.md` 3). Planéty samy nepatria nikomu: osada Avianov na planéte je kulisa, ktorú frakčný systém nevidí. Tento dokument robí z planét **územie**: generované osady a základne frakcií na planétach sú **miesta** (sites) s vlastníkom, ktoré sa dajú dobyť na skutočnom svete planéty rovnakým bojiskom ako stanica (vlny, riadiaci bod, uspatie obyvateľov, záloha sveta), potom okupovať a udržať. Kto drží miesta planéty, **vlastní planétu**: dostáva tribút a dodávky do systému, moc (P), váhu v kvadrante a farbu na mape. Vlastnenú planétu frakcie obliehajú z orbity; bráni ju **štít kolónie** (silové pole F20 nad holdingom alebo osadou) a **planetárny štít** (abstraktný štít proti bombardovaniu a výsadku, ktorý sa vyčerpá obliehaním, sabotážou alebo výpadkom energie). Všetko s čitateľným dôvodom v Deníku, v paneli planéty a na karte pred potvrdením.

Zadanie autora 2027-01-01 („a čo obsadzovanie svetov, silové polia planéty, ochrana planéty, ako je to riešené?“): nový návrh pre dobývanie a obranu planét v štýle útoku na stanicu, s mockupom. Autor chce fyzický boj (nie iba abstraktný hod) a planétu, na ktorej začínal pod frakciou Ľudí, raz prevziať.

Inšpirácia: Stellaris (okupácia planéty, planetárny štít a orbitálne bombardovanie, nepokoje), Mount & Blade (dedina/hrad ako vlastníctvo s výnosom a posádkou), X4 (vlastník sektora podľa objektov), Starbound vanilla (osady s `villageguard`, `objecttracker`, colony deed) a FU (`pilch_shieldgenerator`, kukagps zoznam dungeonov planéty).

Súvisiace: `docs/station-assault.md` (v1.1: bojisko na skutočnom svete 3.6–3.7, F64 uspatie, F66 záloha, sila obrany, okupácia, reakcie 6.3), `docs/player-power.md` (vplyv `@co`, krivda, C1–C9, kvadranty 7, moc P 7.3, ťažobné holdingy 25, Stráž P2), `docs/raids.md` (holding, nájazdy, `defense_snapshot` 6.1, director 7.1, ochrana stavby 7.2, abstraktné vyhodnotenie 7.3), `docs/power-grid-pipes.md` (F17 sieť, 8 silové polia F20), `docs/terraforming.md` (projekt planéty, `protect_radius`, 10.3 COVET, 13.2 zálohy), `docs/named-sectors.md` (sektory = kvadranty, 6.2 vlastník), `docs/content-v05.md` (R1–R15, 4.2 tri druhy miest, frakčné NPC 5.2), `docs/auto-stations.md` (planéta s obchodníkom je registrovaná stanica), `docs/faction-reputation.md`, `docs/influence-system.md`, `docs/gang-networks.md`, `docs/event-log.md`, `docs/galaxy-map.md`, `docs/engine-fork.md` (F10, F12, F17, F20, F21, F33, F56, F64, F66), `docs/performance-baseline.md`.

## Out of scope tohto dokumentu

- **Ničenie planét a dlaždíc.** Žiadny útok, obliehanie ani bombardovanie nemení dlaždice, biómy ani objekty. Bombardovanie je abstraktný efekt (nepokoje, výnos, nájazdy) s riadkom v Deníku. Štíty nikdy nechránia dlaždice pred hráčmi nad rámec existujúcich pravidiel FU a F10.
- **Nezávislé osady a miesta bez frakcie** (osada rasy, ktorej frakcia nemá v systéme sféru; bandité, kultisti, ruiny, výzvy). Nie sú ciele v PC0–PC2; vanilla hra ich rieši ako doteraz. Nepriateľské dungeony bez frakcie (väzenie banditov, kultisti) ako „predsunuté základne“ sú PC3.
- **Prepis FU/vanilla osád.** Dungeony, NPC typy, dropy (`guardtreasure`), questy a `objecttracker` sa nepatchujú. Mod osady iba rozpozná, zaznamená a počas boja dočasne riadi (uspatie, tím stráží).
- **PvP, súperiace firmy.** Jedna firma na vesmír, útočí na NPC frakcie.
- **RTS.** Žiadne jednotky na povel; posádka je úroveň 0–3, flotila pôsobí iba cez rozkazy P2.
- **Nová vrstva populácie** (rasy, spokojnosť jednotlivcov, migrácia). Populácia osady je počet jej NPC zo vzoru generovania.
- **Vlastný dungeon osady a stavba osady firmou.** Firma sa rozširuje holdingmi (`raids.md` 3) a dobytím; stavba „mesta“ je v2.0+ (vlastná stanica).
- **Vesmírny súboj lodí pri obliehaní.** Obliehanie je rozkaz a výpočet; prelomenie blokády flotilou je P2 Stráž.

---

## 1. Ciele

| Cieľ | Princíp |
|---|---|
| Osada alebo základňa frakcie na planéte je **miesto s vlastníkom**, ktoré hráč vidí v navigácii ešte pred pristátím a v paneli planéty | Transparent depth, emergent storytelling |
| Dobytie miesta je **fyzický boj na skutočnej planéte** s rovnakými pravidlami ako stanica (bojisko `station-assault.md` 3.6–3.7): podmienky, sila obrany s riadkami, vlny, riadiaci bod, okupácia | SP-first, co-op compatible, jedna mechanika pre stanice aj planéty |
| Vlastníctvo planéty má **hmatateľný výnos a cenu**: tribút, dodávky do systému, moc P, váha v kvadrante; za to posádka, obliehanie, nepokoje | Living economy, faction influence |
| **Štít kolónie** (F20) a **planetárny štít** sú čitateľné stroje: odber W, kondenzátor, „kolaps o 2,6 dňa pri tomto obliehaní“; frakcia ich zráža obliehaním, sabotážou a hladovaním energie | Transparent depth, Factorio-like výpadky |
| Obrana vlastnenej planéty používa existujúce nájazdy a `defense_snapshot`, iba s ďalšími zložkami | žiadna druhá mechanika obrany |
| Žiadne trvalé poškodenie sveta ani FU obsahu; padlé stráže osady ostávajú mŕtve ako vo vanille, nikto iný nezomrie | FU compatibility first, no silent failures |
| Denný krok O(miesta + planéty), žiadny sken sveta mimo návštevy, prieskum po častiach, stav ≤ 24 KiB | Performance < 1 ms |
| Katalóg miest, vzorce a reakcie v JSON so `schema_version` | Data-driven |

**Nie je cieľom:** dobyť celú galaxiu planétu po planéte. Planéta je cennejšia ako holding a lacnejšia ako stanica; jej sila je v kombinácii (stanica v systéme + planéty = kvadrant, `player-power.md` 7.2).

---

## 2. Čo už existuje a čo z toho vyplýva

### 2.1 Vanilla a FU (grep 2027-01-01 v `C:\Users\rasti\sb_vanilla_unpacked` a `C:\Users\rasti\fu_unpacked`)

| Čo | Kde | Čo z toho plynie |
|---|---|---|
| **Osady ras na planétach** sú generované dungeony: vanilla `avianvillage`, `aviannativevillage`, `apexcity`, `floranhutvillage`, `floranvillagetower`, `glitchvillage`, `glitchcastle`, `humancamp`, `hylotlcity`, `oceanislandsmicrodungeons` (hylotlské domy), `novakidvillage`; FU navyše `hylotloceancity*`, `nightarvillage`, `nightarcastle`, `mantiziestate` a FU úpravy vanilla osád | `dungeons/<rasa>/*/*.dungeon`, `fu_unpacked/dungeons/{hylotl,nightar,fumantizi}/` | katalóg miest je zoznam mien dungeonov v JSON (4.1), nie detekcia tvaru |
| Osady **nie sú chránené**: `floranhutvillage`, `apexcity`, `hylotlcity`, `humancamp` majú `protected: false`, `avianvillage`, `glitchcastle` pole nemajú (default nechránené) | `.dungeon` metadata | hráč ich dnes môže rozbíjať ako vanilla; útok to **nemení** (nezapína ani nevypína ochranu), obrancovia nemajú zbrane ničiace dlaždice |
| NPC osád z TMX: `villager` (persistent, `friendly`), `villageguard` (persistent, `friendly`, `dropPools: guardtreasure`, `villageguardcaptain` z neho dedí), `merchant`, pri Apexoch `miniknogvillageguard`; počty napr. `floranhutvillage` 21 obyvateľov / 18 stráží / 2 obchodníci, `apexcity` 19 / 11 / 2, `hylotlcity` 20 / 6 / 1, `humancamp` 15 / 4 / 0 | TMX objektové vrstvy (`typeName`) | stráže sú **skutočná posádka** osady; obyvatelia a obchodníci sú perzistentní a vanilla ich nerespawnuje → počas boja sa uspia (F64), stráže bojujú |
| Stagehand **`objecttracker`** v osadách (floranhutvillage 26×, apexcity 19×, hylotlcity 16×, humancamp 8×) má oblasť osady (`broadcastArea`) a rozhlasuje `tileBroken` / `objectBroken` obyvateľom | `stagehands/objecttracker.lua` | polohy trackerov dobre ohraničia osadu pri prieskume (4.3); vanilla reakcia na rozbíjanie ostáva |
| Vojenské základne frakcií: `apexbase` (miniknog, `labscientist`, `miniknoggeneral`, stagehand `questlocation`), FU `apexresearchlab`, `humanbunker`, `kirhosbunker`; nepriateľské dungeony bez frakcie: `humanprison` (bandité), `cultistlair`, ruiny | `dungeons/apex/apexbase/`, `fu_unpacked/dungeons/human/humanbunker/` | základňa frakcie (ak ju katalóg mapuje na frakciu) je druh miesta `base`; bandité a kultisti sú mimo (PC3) |
| **Zoznam dungeonov planéty bez pristátia:** `celestial.visitableParameters(coord)` vracia vrstvy `surfaceLayer`, `subsurfaceLayer`, `undergroundLayers[]`, `coreLayer`, `atmosphereLayer`, `spaceLayer`, každá s poľom `dungeons`; FU `kukagps` to už zobrazuje | `fu_unpacked/interface/kukagps/kukagps.lua:291-325` | panel planéty v navigácii ukáže kandidátov („osada Avianov, neoverená“) ešte pred pristátím (4.2) |
| `world.dungeonId(pos)`, `world.isTileProtected(pos)`, `world.setTileProtection(id, bool)` | vanilla skripty (`bountymanager.lua`, `shieldgenerator.lua`) | prieskum priradí NPC k dungeonu; ID 65535 = hráčske stavby, 0 = bez dungeonu |
| Colony deed respawnuje nájomníkov (5–10 s), strážni nájomníci `friendlyguardtenant` | `objects/spawner/colonydeed/` | holdingy hráča sa nemenia; obrana holdingov ostáva `raids.md` |
| FU `pilch_shieldgenerator` (ochrana dlaždíc, dýchateľnosť a gravitácia v obdĺžniku cez vlastný `dungeonId` 30877–45877), vanilla `shieldgenerator`; **žiadne** pole, ktoré blokuje streľbu alebo nepriateľov a berie energiu | `power-grid-pipes.md` 2.5 | bojové pole je F20; štít kolónie je preset F20, nie nový objekt poľa |
| Žiadne orbitálne bombardovanie ani obliehanie planéty vo vanille/FU; ani v `orbital-events.md` | – | obliehanie a bombardovanie planéty sú nové abstraktné efekty C-pravidla (9.2), bez scény |

### 2.2 Náš mod

| Súčasť | Čo dáva | Stav |
|---|---|---|
| Útok na stanicu v1.1 (`station-assault.md`) | bojisko na skutočnom svete: prieskum `sb2_asl_field.scan` (3.6), uspatie F64, záloha F66, denník sveta a upratanie (3.7), director nad `sb2_wave_core` mód `hold`, sila obrany, okupácia U, vzbura, protiútok C2a, reakcie 6.3, vyhlásenie vojny 4.2 | návrh v1.1 |
| Player Power P0/P1 | `@co`, `co_war`, krivda, C1–C9, kvadranty (mriežka, hook `sector_of`), moc P, kniha firmy | P0/P1 implementované |
| Nájazdy (`raids.md`) | holding, `hostility`, `RAID(H)`, `defense_snapshot`, director vĺn na povrchu (spawn 60–90 dlaždíc vľavo/vpravo), integrita, abstraktné `p_win` | návrh (A/B) |
| Auto-stanice | planéta s hooknutým obchodníkom (osada s `merchant`) sa po otvorení obchodu **zaregistruje ako stanica** (`CelestialWorld` je povolený druh) | kód |
| Silové polia F20, sieť F17 | pole s `block_projectiles` / `block_hostiles`, kondenzátor, kolaps, trieda `defense`; `powerGrid.networkInfo` | F17 vo forku, F20 v práci |
| Terraformácia | projekt planéty, `protect_radius` 150, zálohy F21, reakcia COVET (T3) | návrh |
| F12 `entityDeath` + world kontext na každom svete (`sb2_world_deaths`) | hook smrti stráží a obyvateľov; miesto pre lacný spúšťač prieskumu a upratanie | vo forku |

**Dôsledok:** planéty nepotrebujú nový bojový systém. Pribudne **katalóg a záznam miest**, **vlastníctvo planéty** ako súhrn miest, **dva štíty** nad F20 a F17 a **jedno C-pravidlo** (obliehanie planéty). Boj je bojisko útoku na stanicu s povrchovými nástupnými bodmi z nájazdov.

---

## 3. Pojmy

| Pojem | Definícia |
|---|---|
| **Planéta** | `CelestialWorld` (planéta alebo mesiac) s kľúčom `celestial_key` (`x:y:z:planet[:moon]`); lode, stanice a instancie nie sú planéty |
| **Miesto** (`site`) | jedna inštancia dungeonu z katalógu na planéte: `site_id = <celestial_key>#<dungeonId>`; druh `settlement` (osada), `base` (základňa frakcie); holding hráča a registrovaná stanica na planéte sa do vlastníctva planéty **započítavajú** ako miesta s vlastnou váhou (7.1), ale nedobývajú sa týmto docom |
| **Srdce miesta** | bod, ktorý je riadiacim bodom boja: hooknutý obchodník osady, ak je, inak ťažisko obyvateľov prichytené na stojnú bunku (4.3) |
| **Vlastník miesta** | NPC frakcia F, firma `@co`, alebo `independent`; pravidlo 4.4 |
| **Vlastník planéty** | mocnosť s podielom váh miest ≥ 0,60 (7.1) |
| **Okupácia** | stav miesta po dobytí silou, s nepokojmi U (6.1), kým neklesnú pod 20 |
| **Štít kolónie** | silové pole F20 (preset kupoly) nad holdingom alebo srdcom vlastneného miesta (8.1) |
| **Planetárny štít** | objekt `sb2_planet_shield` a abstraktný náboj Q 0–100 % chrániaci celú planétu pred bombardovaním a výsadkom (8.2) |

---

## 4. Rozpoznanie a záznam miest

### 4.1 Katalóg (`sb2_planets.config:sites`, data-driven)

| Dungeon | Druh | Rasa | Váha | Poznámka |
|---|---|---|---|---|
| `avianvillage`, `aviannativevillage` | `settlement` | avian | 2 | |
| `apexcity` | `settlement` | apex | 2 | stráže `miniknogvillageguard` |
| `floranhutvillage`, `floranvillagetower` | `settlement` | floran | 2 | |
| `glitchvillage`, `glitchcastle` | `settlement` | glitch | 2 | hrad = väčšia posádka |
| `humancamp` | `settlement` | human | 1 | malá osada bez obchodníka |
| `hylotlcity`, `hylotloceancity*` | `settlement` | hylotl | 2 | podvodné mesto: nástupné body záplavou (5.3) |
| `oceanislandsmicrodungeons` | `settlement` | hylotl | 1 | roztrúsené domy; miesto iba ak prieskum nájde ≥ 4 NPC v jednom dungeonId |
| `novakidvillage` | `settlement` | novakid | 2 | |
| `nightarvillage`, `nightarcastle`, `mantiziestate` (FU) | `settlement` | podľa FU rasy | 2 | frakcia iba ak rasu mapuje `sb2_factions.config:home_races`; inak `independent` |
| `apexbase`, `apexresearchlab` (FU) | `base` | apex | 2 | `base_faction_requires`: Apex má v systéme sféru; dnes nepriateľský dungeon → 5.6 |
| `humanbunker`, `kirhosbunker` (FU) | `base` | human | 2 | ako vyššie |

- Nové položky pridá modder bez Lua (aj pre rasy iných modov skupinky, napr. Elithian Races); neznáme meno dungeonu sa ignoruje.
- `capturable: false` na položke ju nechá iba informačnú (mapa, panel), napr. ak by sa ukázalo, že dungeon má questovú úlohu, ktorú boj pokazí (otázka 9).
- Druhy a váhy sú prvý odhad; panel ukazuje váhu pri každom mieste.

### 4.2 Kandidáti z orbity (bez pristátia)

Klient pri otvorení panela planéty (navigačná konzola, existujúci aditívny patch; terminál, záložka Planéty) prečíta `celestial.visitableParameters(coord)` a zjednotí `dungeons` všetkých vrstiev (vzor FU `kukagps`). Prienik s katalógom = **kandidáti**: „Osada Avianov (neoverená) · Základňa Apexu (neoverená)“. Kandidát nemá polohu ani silu; dobyť sa nedá, kým nie je preskúmaný (podmienka S7). Kandidáti sa neukladajú na hosta (vypočítajú sa vždy znova, lacné, deterministické).

### 4.3 Prieskum na planéte (`sb2_site_survey`, server world kontext)

**Spúšťač** (lacný, iba pri návšteve): world kontext `sb2_world_deaths` (F12, beží na každom svete) každých `survey_poll_seconds` (5) na `CelestialWorld` zoberie polohy hráčov a pre každého `world.npcQuery(poz, survey_radius 60)`. Ak je v okruhu ≥ `survey_min_npcs` (4) NPC typov z `site_npc_types` (`villager`, `villageguard`, `villageguardcaptain`, `merchant`, `miniknogvillageguard`, `labscientist`, `miniknoggeneral`, FU ekvivalenty) a ich väčšinové `world.dungeonId` nie je 0 ani 65535 a ešte nie je v cache `sb2_site_surveyed`, spustí sa prieskum tohto dungeonId.

**Prieskum** (po častiach, rozpočet 0,5 ms/tick):

```
1. NPC dungeonu:   world.npcQuery(ťažisko, 150) → filtrovať world.dungeonId(poz) == D
                   stráže = typy s rolou guard, obyvatelia = villager/merchant, obchodníci = merchant (aj hooknutý objekt)
                   rasa  = väčšinový druh (world.entitySpecies) obyvateľov
2. ohraničenie:    F68 world.dungeonSites() ak existuje; inak vzorky world.dungeonId na mriežke 8 dlaždíc
                   v obdĺžniku ťažisko ± (160, 80) → bounding box buniek s D (≤ 800 dotazov),
                   spresnené polohami stagehandov objecttracker v ňom
3. meno dungeonu:  F68 (presne); inak kandidát z 4.2 s rovnakou rasou a druhom (klient pri reporte);
                   pri nejednoznačnosti prvý nepreskúmaný podľa abecedy, označený "meno odhadnuté"
4. srdce:          hooknutý obchodník (NPC alebo objekt) v D → jeho poloha;
                   inak ťažisko obyvateľov prichytené na najbližšiu stojnú bunku (station-assault 3.6.2 krok 2)
5. report:         world.sendEntityMessage(hráč, "sb2.site.report", {…}) → klient → host siteSurvey (vzor auto-stanice, outbox)
```

Výsledok sa uloží do world property `sb2_site_surveyed[D] = { day, heart, bounds, guards, villagers, merchants, race, dungeon? }` a na hosta do `sb2_planet_state.sites` (10.2). **Obnova prieskumu:** pri každej návšteve do `survey_radius`, najviac raz za `survey_refresh_days` (1): iba krok 1 (počty stráží a obyvateľov), nie ohraničenie.

**Čo prieskum nerobí:** nemení nič vo svete, nespawnuje, nezapisuje do dungeonu; iba dotazy.

### 4.4 Vlastník miesta

Prvé platné:

| # | Pravidlo | Vlastník |
|---|---|---|
| 1 | miesto má stav `occupied` alebo `owned` firmou (10.2) | `@co` |
| 2 | svet miesta je registrovaná stanica ekonomiky (osada s hooknutým obchodníkom, `auto-stations.md`) a srdce je do 60 dlaždíc od agenta | `sphereOwnerAny(station)` (FIS, vrátane `@co` pri prevzatí vplyvom) |
| 3 | rasa miesta ∈ `home_races` frakcie F **a** F je vlastník sféry niektorej známej stanice v tom istom systéme alebo do `site_sphere_distance` (vzdialenosť ako `neighbour_distance`) | F (pri viacerých: najväčší vplyv, potom id) |
| 4 | inak | `independent` (mimo rozsahu dobývania) |

Pravidlo 2 spája planétu so stanicou: osada, ktorá je zároveň stanica, má **jedného** vlastníka a jeden zápis (`sb2_power`): dobytie miesta urobí aj `markOccupied(station)` a pokojné prevzatie stanice vplyvom urobí miesto `owned` bez okupácie (`acquired = influence`).

Príklad autora: „prvá planéta, kde som sa spawnol, je pod Ľuďmi“: ak je na nej `humancamp` a systém je v sfére Ľudí, je to miesto Ľudí s váhou 1; dá sa dobyť (ochrana 5.1 S5 platí iba pre hlavné stanice, nie pre osady).

---

## 5. Dobytie miesta (bojisko útoku na stanicu na planéte)

### 5.1 Podmienky (poradie kontroly, prvé zlyhanie s dôvodom `site.pre.*`)

| # | Podmienka | Default | Dôvod pri ✗ |
|---|---|---|---|
| S1 | mocnosť a planéty zapnuté, firma existuje, iniciátor je člen | – | `no_company`, `disabled` |
| S2 | iniciátor smie robiť politiku (`politics_by`) | `members` | `politics` |
| S3 | miesto má NPC vlastníka F (pravidlo 4.4 bod 2 alebo 3) | – | `independent`, `already_ours` |
| S4 | druh v katalógu je `capturable`, miesto nie je v `untakeable` zozname, nie je holding hráča | – | `untakeable` |
| S5 | **ochrana začiatku hry:** ak miesto patrí domovskej frakcii aktívneho člena a firma nie je aspoň **Firma s územím** (P ≥ 1), karta ukáže varovanie navyše „prvé dobytie domova: krivda všetkých rás člena +0,05“ (nie ✗) | `home_site_warning_tier = "firm"` | – |
| S6 | iniciátor je na planéte do `start_radius` (150 dlaždíc) od srdca, alebo na lodi na orbite planéty (potom výsadok 5.2 krok 1) | – | `wrong_place` |
| S7 | miesto je preskúmané (4.3) a prieskum nie je starší ako `survey_max_age_days` (10) | – | `unsurveyed` („preleťte nad osadou, prieskum beží pri návšteve“), `stale_survey` |
| S8 | žiadny aktívny útok (spoločný strop s útokom na stanicu `max_active_assaults` 1) a `min_days_between_assaults` | 1; 3 dni (spoločné) | `busy`, `galaxy_cooldown` |
| S9 | cooldown miesta a frakcie | miesto 10 dní po prehre, 7 po ústupe; frakcia 5 dní (spoločné so stanicami) | `site_cooldown`, `faction_cooldown` |
| S10 | pokladnica pokryje výsadok + žoldnierov | 5.4 | `insufficient` |
| S11 | na planéte nebeží vlna terraformácie (F21) ani krok F48 | – | `terraform_busy` |
| S12 | **vzťah:** `co_war[F]` alebo reputácia skupiny u F ≤ Nepriateľ (−300) | – | **nie ✗**: vyhlásenie vojny ako `station-assault.md` 4.2, dvojité potvrdenie |

### 5.2 Priebeh

Bojisko je skutočná planéta; všetko z `station-assault.md` 3.4 a 3.7 platí, s týmito rozdielmi:

1. **Výsadok:** štart z lode na orbite pošle pripojených warpom na planétu k srdcu (`CelestialWorld:<key>=<x>.<y>`, bod `drop_distance` 50 dlaždíc od srdca na povrchu, mimo hraníc dungeonu); štart na planéte ostane tam, kde je hráč.
2. **Odpočet** (60/20 s): rádio všetkým hráčom **na planéte**, nie iba v okolí. Záloha sveta F66 (`world.backupWorld("site_<id>")`, planéta má desiatky MB, kópia mimo hlavného vlákna, `backup_timeout_seconds` 90). Uspatie F64 iba pre NPC **v ohraničení miesta + 20 dlaždíc** (obyvatelia, obchodníci, questové NPC; zvieratá a monštrá planéty nie).
3. **Stráže osady sú obrancovia:** živé `villageguard` / `villageguardcaptain` / `miniknogvillageguard` miesta sa nedespawnujú ani neuspia; director im prepne tím na obrancov (`world.callScriptedEntity(id, "npc.setDamageTeam", { type = "enemy", team = 1 })`, predpoklad PC-P2, vzor colníka a `accuse.behavior`; ak neplatí, F69) a dá im cieľ srdce. Tvoria **posádku bodu**; ak je ich menej ako `2 + floor(tier/2)`, director doplní obrancov frakcie.
4. **Nástupné body:** prednostne **povrchové** body nájazdov (`raids.md` 7.1 bod 3: vľavo a vpravo 60–90 dlaždíc od srdca na povrchu, `world.lineTileCollisionPoint` zhora, mimo ohraničenia miesta); ak srdce je pod zemou alebo pod vodou (hylotlské mestá) alebo povrchové body nevyhovujú, záplava `sb2_asl_field.scan` s `half_w 160`, `half_h 80` a **bez** kontroly otvoreného priestoru (na planéte je otvorený priestor normálny). Fikcia: výsadkové člny frakcie (`beamin`).
5. **Vodítko:** obrancovia ďalej ako `leash_radius` (150 dlaždíc) od srdca sa vrátia alebo despawnujú; hráči na planéte mimo okruhu nie sú v boji.
6. **Držanie, vlny, veliteľ, výhra, prehra, odchod a abstraktné dokončenie:** `station-assault.md` 3.4 body 4–7 a 5.7 bez zmeny.
7. **Kapitulácia (výhra):** zvyšné živé stráže osady **zložia zbrane**: tím späť na `friendly`, cieľ zrušený, ostanú v osade ako doteraz a počítajú sa do obrany (9.1 riadok „stráže osady“). Rádio „Stráže Vetroňa kapitulovali.“ Obrancovia z výsadku `beamout`. Pri prehre sa stráže vrátia do pôvodného tímu tiež.
8. **Upratanie:** denník sveta `sb2_asl_world` (ten istý kľúč, `kind = "site"`, s poľom `guard_team` = id stráží s pôvodným tímom), idempotentné pri konci aj pri načítaní sveta.

**Padlé stráže** (perzistentné vanilla NPC) ostávajú mŕtve, presne ako keď ich hráč zabije bez nášho modu; ich drop je vanilla (`guardtreasure`). Karta to hovorí pred potvrdením („6 stráží osady; padlé sa nevrátia“). Obyvatelia a obchodníci nezomrú (F64).

### 5.3 Sila obrany miesta `D_site`

```
D_base = 1 + 1,0 × tier_planéty + 0,5 × stráže_živé + 3 × vplyv_F_v_systéme + 0,5 × agresia_F
D      = D_base × m_kind × m_war × m_emboldened × m_siege + gang
m_kind       = 1,2 základňa (base), 1,0 osada
m_war        = 0,85 ak je F vo FIS vojne s inou frakciou
m_emboldened = 1,15 ak firma na tomto mieste prehrala za 14 dní
m_siege      = max(0,7, 1 − 0,05 × dni obliehania planéty flotilou firmy)    -- od PC1 s P2
gang         = ako station-assault 5.1
vplyv_F_v_systéme = najväčší vplyv F na známej stanici v systéme (0, ak tam nemá stanicu)
```

**Príklad (mockup, fiktívne): osada Vetroň, Avian, planéta Korund III tier 3, 6 živých stráží, Avian má v systéme stanicu s vplyvom 40 %, agresia 2/5, bez vojny.**

| Riadok (karta obrany) | Príspevok |
|---|---|
| planéta tier 3 (1 + 1,0 × 3) | 4,0 |
| stráže osady 6 (0,5 × 6) | +3,0 |
| vplyv Avian v systéme 40 % (3 × 0,40) | +1,2 |
| agresia Avian 2/5 (0,5 × 2) | +1,0 |
| **sila obrany D** | **9,2** |

Boj z `D` podľa `station-assault.md` 5.2 s planétnymi konštantami: `waves = clamp(2 + round(D/4), 3, 6)` = **4 vlny po 5**, posádka bodu = 6 stráží (≥ 2 + 1), `hold_seconds = 120 + 15 × tier` = **2:45**, `time_limit = 540 + 60 × tier` = **12:00**, veliteľ iba pri `D ≥ 12`.

### 5.4 Cena

| Položka | Vzorec | Príklad (t3) | Kniha firmy |
|---|---|---|---|
| Výsadok | `site_px_per_tier` 800 × tier | 2 400 px | `site_assault_cost`, `ref = site:<id>` |
| Žoldnier (0–4) | 1 200 px za kus (spoločné so stanicou) | 1 × 1 200 px | `assault_mercs` |
| Posádka okupovaného miesta | `site_garrison_px` 60 × tier za úroveň a deň (0–3) | úroveň 2: 360 px/deň | `site_garrison` |

### 5.5 Výsledky

| Kde | Výhra | Prehra / ústup |
|---|---|---|
| Miesto | `occupied`, `acquired = force`, U0 (6.1), posádka 0 | bez zmeny; `emboldened` 14 dní (D × 1,15) |
| Registrovaná stanica miesta (4.4 bod 2) | `markOccupied(station)` a `seize` ako `station-assault.md` 6.1 | ako `station-assault.md` 6.2 |
| FIS (miesto bez stanice) | external `site:<id>:seize`: vplyv F −0,04 na jej staniciach v systéme (strop 2 stanice), `@co` +0,02 na najbližšej stanici firmy v systéme, ak je („stratená osada oslabila Avianov v Korunde“) | prehra: vplyv F +0,02 na stanici v systéme |
| Reputácia účastníkov a členov u F | −300 navyše (`site_won`) k vyhláseniu vojny (−300) → typicky −600 (Nepriateľ); druhé dobytie → Úhlavný nepriateľ | −150 (`site_lost`) / −75 (`site_retreat`) |
| Krivda F | +0,20 (pri vyhlásení vojny už ≥ 0,80) | +0,05 / +0,03 |
| Vojna | `co_war[F]` (ak nebola) | – |
| Ostatné frakcie | reakcie `station-assault.md` 6.3 × `site_reaction_mult` (0,5) | – |
| Domov člena (S5) | krivda všetkých frakcií rasy člena +0,05 | – |
| Deník | `site.won` (s = 3), `site.occupation_started` | `site.lost` (s = 3) / `site.retreated` (s = 2) |

### 5.6 Základne frakcií (`base`)

Vojenská základňa (`apexbase`) je dnes nepriateľský dungeon: jej NPC bojujú s hráčom vždy. Rozdiel oproti osade:
- stráže = nepriateľské NPC základne (už sú v nepriateľskom tíme, director im iba dá cieľ srdce); uspávajú sa iba civilné NPC (`labscientist`);
- srdce = stagehand `questlocation` alebo ťažisko NPC (nie obchodník);
- **vyčistenie bez útoku** (hráč základňu vybije vanillovo) miesto **nedobyje**: mrtve NPC znížia `D` pri ďalšom prieskume, ale vlastníctvo sa mení iba útokom (držanie bodu); karta to povie;
- po výhre sa zvyšní obrancovia základne (perzistentné nepriateľské NPC) **nevzdajú** (nie sú civilisti): director ich pri kapitulácii despawnuje s efektom `beamout` („ustúpili“), zapíše do denníka sveta a na mieste ostane posádka firmy; to je jediný prípad, keď mod odstráni perzistentné FU/vanilla NPC, a robí to iba pri výhre na mieste, ktoré už firma vlastní (otázka 8).

---

## 6. Okupácia, posádka, vzbura

### 6.1 Nepokoje `U` (0–100)

```
loyalty   = 1,0 ak rasa miesta ∈ home_races(F), inak 0,5
pop_tier  = min(4, floor(obyvatelia / 5))
U0        = clamp(20 + 30 × loyalty + 4 × pop_tier, 0, 100)
ΔU/deň    = − 4                                 (decay)
            − 5 × úroveň posádky (0–3)
            − 6 ak Stráž flotily nad planétou mala výsledok ok (PC1, P2)
            − 3 ak firma vlastní planétu (7.1) a miesto nie je jediné
            + 5 ak co_war[F] trvá
            + 4 ak F obliehá planétu (9.2)
            + 8 v deň bombardovania (štít dole, 9.2)
            + 3 ak F má najatý gang proti firme v systéme
Koniec okupácie: U ≤ 20 → owned (upevnenie 3 dni: vzbura nehrozí, strata iba protiútokom)
```

**Príklad (Vetroň po výhre, 12 obyvateľov):** U0 = 20 + 30 + 4 × 2 = **58**. Posádka 2 a vojna: ΔU = −4 − 10 + 5 = **−9/deň** → 49 → 40 → 31 → 22 → 13: **5 dní**, posádka 5 × 360 = 1 800 px. Posádka 1: −4/deň, ~10 dní. Bez posádky: +1/deň, vzbura od 60.

### 6.2 Vzbura a protiútok

- **Vzbura:** `station-assault.md` 5.5 bez zmeny čísiel, s `G = 4 × posádka + 0,5 × kapitulované stráže živé + S(Stráž flotily)`. Neudržaná = miesto späť F (`site.revolt_succeeded`), reputácia sa nemení.
- **Protiútok C2a** na miesto (od PC1): ako stanica, `A_F = 0,6 × D_base(F dnes) × m_war × (planetárny štít hore ? 0,75 : 1)`. Živá obrana v PC2 (9.3).
- Kým trvá okupácia: tribút × `(1 − U/100)`, pri U ≥ 50 žiadne dodávky do systému („nepokoje v osade“).

---

## 7. Vlastníctvo planéty

### 7.1 Kto vlastní planétu

```
w(miesto)    = váha z katalógu (osada 2, humancamp 1, základňa 2)
w(holding)   = 1 (aktívny holding, nie „neutrálna osada“)
w(stanica)   = +1 k miestu, ktoré je zároveň registrovaná stanica
share(X)     = Σ w miest s vlastníkom X / Σ w všetkých známych miest planéty      -- occupied sa počíta za firmu
```

| Prechod | Podmienka | Default |
|---|---|---|
| X získa planétu | `share(X) ≥ planet_share` **a** X má aspoň jedno miesto, `planet_days` po sebe | 0,60; 2 dni |
| X stratí planétu | `share(X) < planet_share_loss`, `planet_days` po sebe | 0,50 |
| Bez vlastníka | nikto nespĺňa | – |

Kandidáti z orbity (4.2) sa do menovateľa **nepočítajú**, kým nie sú preskúmaní; panel to hovorí („2 miesta nepreskúmané, vlastníctvo sa môže zmeniť“). NPC frakcie vlastnia planéty tým istým pravidlom (iba zobrazenie a krivda, 7.4).

**Príklad (Korund III):** osada Vetroň (Avian, 2) + holding firmy Nová Eden (1). Pred útokom firma 1/3 = 0,33, Avian 0,67 (vlastník). Po dobytí (okupácia sa počíta): firma 3/3 = 1,0 → planéta firmy po 2 dňoch.

### 7.2 Čo vlastníctvo dáva

| Čo | Pravidlo (default) | Kde to hráč vidí |
|---|---|---|
| **Tribút** | každé `owned`/`occupied` miesto: `40 × tier × pop_tier × (1 − U/100)` px/deň (Vetroň pri U 20: 192 px/deň), × 0,5 pri obliehaní | kniha `site_tribute`, panel planéty |
| **Dodávky do systému** | miesto `owned` s U < 50 zvýši `availability` najbližšej stanice v systéme o `site_supply × pop_tier / 4` (0,04 → Vetroň 0,02) v kategórii `race_export` (avian → `food`, apex → `advanced_component`, floran → `food`, glitch → `refined_metal`, human → `crafting_material`, hylotl → `food`, novakid → `fuel`; config) | cenový riadok `reason.site_supply` „−3 % dodávky z osady Vetroň (Hviezdny prach)“ |
| **Moc P** | `P += min(planet_p_cap 8, Σ planet_p)`; `planet_p = 1` za vlastnenú planétu s aspoň jedným dobytým alebo prevzatým miestom, +1 ak má planetárny štít alebo ≥ 2 miesta firmy; planéta iba s holdingmi má `planet_p = 0` (je to kolónia, nie územie) | Územie, riadok moci |
| **Kvadrant** | vlastnená planéta prispieva do tier-váženého podielu kvadrantu (`player-power.md` 7.2) váhou `planet_weight × tier_planéty` (0,5 × tier) v čitateli aj menovateli; planéta NPC frakcie iba do menovateľa | Územie, mapa |
| **Mapa** | systémový pohľad: ikona planéty vo farbe vlastníka, šrafa okupácie; galaxia: tooltip systému „planéty firmy 1/5“ | navigácia, `galaxy-map.md` |
| **Holdingy na planéte** | nájazdy bývalého vlastníka na holdingy tejto planéty majú `score × 0,8` po skončení okupácie (planéta je „pod správou“); posádka miesta sa do `defense_snapshot` holdingu počíta polovicou, ak je holding do 300 dlaždíc od srdca | karta nájazdu |
| **Nájomníci** | bez zmeny (vanilla/FU deedy); obsadené deedy holdingov na planéte sa zobrazia ako „kolonisti“ v paneli planéty, do tribútu sa nepočítajú | panel planéty |

### 7.3 Terraformácia a vlastníctvo

| Situácia | Pravidlo |
|---|---|
| Na planéte je miesto **inej** mocnosti (NPC frakcia, `independent`) | etapy, ktoré menia dlaždice alebo typ planéty (F48, F21 vlny, `setPlanetType`), sú **zablokované** s dôvodom „Premena by zasiahla osadu Vetroň (Avian); najprv planétu ovládnite“; etapy 1–3 (atmosféra, voda, klíma v kupole) bežia |
| Planéta firmy | premena povolená; ohraničenie každého miesta + `protect_radius` (150) je vylúčené z vĺn (vzor `terraforming.md` 13.2) |
| Terraformovaná planéta firmy | `value` pre nájazdy a reakcia COVET (`terraforming.md` 10.3) platia; miesta na nej majú `pop_tier` +1 pri hotovom projekte (obývateľnejšia planéta) |

### 7.4 NPC frakcie a planéty

Planéta NPC frakcie nemá mechanický efekt okrem zobrazenia a krivdy: keď firma zoberie F **celú planétu** (F stratí vlastníctvo), krivda F +0,10 navyše („stratená planéta“), Deník `planet.taken`. Frakcie planéty neobliehajú medzi sebou (FIS ostáva pri staniciach).

---

## 8. Štíty

### 8.1 Štít kolónie (F20 preset, fyzické pole)

Nie je to nový objekt poľa: `sb2_field_generator` tier 5 v režime **kupola kolónie** (`power-grid-pipes.md` 8.2), položený na holdingu alebo do ohraničenia vlastneného miesta.

| Vlastnosť | Pravidlo (`sb2_fields.config:presets.colony_dome`) |
|---|---|
| Tvar | polkruh (kupola) s polomerom 30–`colony_dome_radius_max` (80) dlaždíc, stred pri generátore |
| Príznaky | `block_projectiles` + `block_hostiles` (voliteľne `hold_atmosphere` s terraformáciou) |
| Odber | `20 W + 0,5 W × obvod`: polomer 60 → obvod ~188 → **114 W**; trieda `defense` |
| Kondenzátor | 60 kJ (t5), dobíjanie 150 W zo siete |
| Pod paľbou | 4 J za bod pohlteného poškodenia; 10 nájazdníkov × 12 dps = 120 dps → 480 W čerpanie − 150 W dobíjanie = **−330 W → kolaps o ~3:00** |
| Kolaps | 30 s bez poľa, potom nabehne pri 50 % |
| Čo chráni | hráčov, nájomníkov, stráže a turrety vnútri pred streľbou a nepriateľmi zvonka, **kým drží**; dlaždice nechráni (to robí existujúca ochrana FU/F10 alebo nič, ako doteraz) |
| Strop | `max_fields_per_world` 8, prekrytie zakázané (F20) |
| Obrana | `defense_snapshot` zložka **Polia** (`power-grid-pipes.md` 8.4, strop 4 body) |

Čitateľný stav nad generátorom a v paneli planéty: „Kupola Nová Eden · 114 W · kondenzátor 100 % · pri tejto paľbe kolaps o 3:00“.

### 8.2 Planetárny štít (`sb2_planet_shield`, abstraktný)

Objekt **`sb2_planet_shield`** („Planetárny štít“): veľký generátor (sprite 32×40, vanilla štýl, recept tier 6 z vanilla a základných FU materiálov podľa R13, odomkne úroveň firmy **Koncern**), položí sa na holding alebo do ohraničenia vlastneného miesta; **jeden na planétu**. Nevytvára fyzické pole (pole cez celú planétu by bolo drahé a nič by nepridalo); je to stroj, ktorý drží **náboj Q (0–100 %)** a chráni planétu pred akciami z orbity.

| Veličina | Pravidlo (`sb2_planets.config:shield`) |
|---|---|
| Odber | pokojový `idle_w` 800 W, pri dobíjaní +400 W; spotrebič F17 triedy `defense` (vypne sa posledný) |
| Napájaný deň `powered_d` | svet bol v dni načítaný a relácia skončila bez blackoutu s `uptime ≥ 0,8` (vzor ťažobného claimu, `player-power.md` 25.3); **bez dozoru** sa deň počíta ako napájaný najviac `unattended_max_days` (5) od poslednej dobrej relácie (s doplnkom F17 rezervy paliva najviac `rezerva / (odber × 1800 s)` dní) |
| Dobíjanie | `regen = 20 %/deň` pri `powered_d`, inak 0 |
| Čerpanie obliehaním | `siege_drain = 10 + 10 × pressure_F` %/deň, `pressure_F = clamp(ratio(F), 0, 1,5) × (1 − min(0,5, 0,1 × S_Stráže))` |
| Hladovanie | `starve_drain = 15 %/deň`, ak deň nie je napájaný |
| Sabotáž | úspešná: Q −50 a generátor `poškodený` 2 dni (dobíjanie 0) |
| Stav | `up` (Q > 0), `collapsed` (Q = 0); znova `up` až pri Q ≥ `restart_q` 30 |
| Čas do kolapsu | `Q / (drain − regen)` dní, ak `drain > regen`, inak „drží“ |

```
Q_{d+1} = clamp(Q_d + regen_d − siege_drain_d − starve_drain_d − sabotáž_d, 0, 100)
```

**Príklad (mockup, fiktívne):** Apex obliehá Korund III, `ratio(Apex)` 1,3, bez Stráže: `siege_drain` = 10 + 13 = **23 %/deň**. Sieť beží: 23 − 20 = −3/deň → zo 100 % **kolaps o ~33 dní** (prakticky drží). Skupinka dva dni nepríde a palivo generátorov dôjde: 23 + 15 = 38 %/deň → z 76 % **kolaps o 2 dni**. Úspešná sabotáž zo 100 % → 50 % a 2 dni bez dobíjania → **kolaps o 2,2 dňa**. Panel ukazuje všetky tri riadky.

**Čo planetárny štít chráni (kým je `up`):**

| Hrozba | Bez štítu / pri kolapse | So štítom |
|---|---|---|
| **Bombardovanie** (súčasť obliehania 9.2) | každý deň: U miest +8, tribút × 0,5, holdingy planéty: ďalší nájazd `A + 2`; Deník „Apex bombarduje Korund III“ | nič |
| **Výsadok** (protiútok C2a na miesto, nájazd na holding planéty) | plná sila | abstraktne `A × 0,75`; naživo rozpočet vĺn × 0,75 („výsadok cez štít iba malými člnmi“) |
| Blokáda obchodu planéty (tribút, dodávky × 0,5) | áno | áno (štít neprelomí blokádu; to robí Stráž P2) |
| Dlaždice proti hráčom | – | nikdy (mimo rozsahu) |

Bombardovanie ani pád štítu **nemenia dlaždice ani objekty**; vo svete sa prejaví iba ako správa a, ak je svet načítaný, voliteľný vanilla efekt záblesku na oblohe (projektil s particle akciou vysoko nad povrchom, bez poškodenia; otázka 12).

### 8.3 Ako frakcia zrazí štít

| Spôsob | Mechanika | Čo s tým hráč urobí |
|---|---|---|
| **Obliehanie z orbity** (C10, 9.2) | denné čerpanie `siege_drain` | Stráž flotily nad planétou (P2) znižuje `pressure`; mier; oslabiť F inde (`ratio`) |
| **Sabotáž generátora** | počas obliehania so štítom `up` každý deň hod `p_sabotage` 0,15 (× 1,3 Aggressor/Opportunist); ohlásená **1 deň vopred** (varovanie ako nájazd); v okne: ak je hráč na planéte, **živá sabotáž** (4–6 NPC `sb2_raider_<F>_saboteur` z povrchových bodov, cieľ = generátor s integritou 100, −1/s za sabotéra do 4 dlaždíc, výhra = všetci mŕtvi), inak abstraktne `p_hold = logistic((D_snapshot − (4 + 2 × tier)) / 3)` | byť doma, turrety a štít kolónie okolo generátora, posádka |
| **Hladovanie energie** | deň bez napájania → `starve_drain` | palivo a batérie F17, návšteva do 5 dní, rezerva paliva (doplnok F17) |

---

## 9. Obrana vlastnených planét

### 9.1 Meranie obrany (rozšírenie `raids.md` 6.1)

Holding aj vlastnené miesto sa merajú tou istou listinou / objektom (pri mieste: srdce, meranie robí world kontext pri návšteve, vzor prieskumu 4.3). Nové zložky:

| Zložka | Ako sa meria | Váha | Strop |
|---|---|---|---|
| Turrety, stráže (nájomníci), hradby, co-op, spojenci | `raids.md` 6.1 bez zmeny | – | – |
| **Polia** (štít kolónie F20) | `power-grid-pipes.md` 8.4 | – | 4 |
| **Posádka** (`sb2_company_crew`, úroveň 0–3) | stav miesta / holdingu (pri holdingu polovica posádky blízkeho miesta, 7.2) | 2 × úroveň | 6 |
| **Stráže osady** (kapitulované vanilla stráže) | `world.npcQuery` typov stráží v ohraničení, tím `friendly` | 0,5 / stráž | 4 |
| **Planetárny štít** | `up` | +3 | 3 |
| **Stráž flotily** nad planétou (P2) | `S_fleet × 0,5` | – | 6 |

### 9.2 Hrozby a C-pravidlo C10 SIEGE_PLANET

| Hrozba | Spúšťač | Vyhodnotenie |
|---|---|---|
| Nájazd na holding | `raids.md` 4.2 bez zmeny | `raids.md` 7 |
| Nájazd na vlastnené miesto | `RAID` dostane cieľ druhu `site:<id>` s `value = pop_tier / 4` | `raids.md` 7.3 abstraktne; naživo PC2 (9.3) |
| Vzbura | 6.2 | abstraktne (PC0), naživo PC2 |
| Protiútok C2a | `station-assault.md` 5.6 pre miesta | abstraktne (PC1), naživo PC2 |
| **Obliehanie planéty C10** | nové C-pravidlo (nižšie) | denne: tribút a dodávky × 0,5, štít −`siege_drain`, pri štíte dole bombardovanie, hody sabotáže |

```
C10 SIEGE_PLANET  if co_war[F]
                  and firma vlastní alebo okupuje planétu P, kde F mala miesto, alebo planétu v susedstve F
                  and ratio(F) >= 0.5 and F nemá aktívne C10 a cooldown 10 dní
                  -> obliehanie P na siege_days (14) alebo do mieru; P s najvyššou hodnotou (tribút + P) prvá
```

Poradie C-pravidiel (doplnok `player-power.md` 8.3): **C1, C2, C2a, C10, C5, C6, C7, C4, C3, C8, C9** (pokračujúca vojna a protiútok majú prednosť, obliehanie planéty je eskalácia vojny, preto pred novými akciami bez vojny). Strop jednej novej C-akcie na frakciu za deň a `max_new_co_actions_per_day` (2) platí aj pre C10. Obliehanie sa zruší mierom (C1) alebo keď firma planétu stratí. Ak obliehanie trvá `planet_siege_counter_days` (5) so štítom dole aspoň 3 dni, C2a na miesta planéty je oprávnený hneď (bez `ratio` podmienky).

### 9.3 Živá obrana (PC2)

Obrana vlastneného miesta proti protiútoku, vzbure a sabotáži beží na skutočnej planéte tým istým bojiskom v móde `defend` (`station-assault.md` 5.6, A2): varovanie 2 dni, okno 1 deň, ak je hráč na planéte → odpočet, uspatie obyvateľov, záloha, vlny F z povrchových bodov, hráči držia srdce; štít kolónie a turrety pomáhajú fyzicky, planetárny štít zmenší vlny (× 0,75). Nikto na planéte → abstraktné vyhodnotenie (9.4). Nájazd na holding ostáva `raids.md` director bez zmeny.

### 9.4 Abstraktné vyhodnotenie

```
D = súčet zložiek 9.1 (bez co-op), × (1 − stale_penalty) ak je meranie staršie ako 5 dní
A = sila útoku (nájazd: raids.md zostava; protiútok: A_F z 6.2; sabotáž: 4 + 2 × tier_F)
    × (planetárny štít up a nie sabotáž ? 0,75 : 1) + (bombardovanie ≥ 2 dni ? 2 : 0)
p_hold = clamp(1 / (1 + exp(−(D − A) / 3)), 0,05, 0,95);  hod sb2_prng.unit(world_seed, druh, id)
```

Percento na karte je presne `p_hold`; karta ukazuje aj „so štítom hore by bolo 71 %“.

---

## 10. Dátový model

Všetko so `schema_version`, migrácie cez `sb2_migrations` so zálohou; chyba schémy = fail-closed (dobývanie planét vypnuté, banner, zvyšok modu beží).

### 10.1 Config `mod/configs/sb2_planets.config` (schema 1)

```json
{
  "schema_version": 1,
  "enabled": true,
  "sites": {
    "avianvillage":   { "kind": "settlement", "race": "avian",  "weight": 2, "capturable": true },
    "apexcity":       { "kind": "settlement", "race": "apex",   "weight": 2, "capturable": true },
    "humancamp":      { "kind": "settlement", "race": "human",  "weight": 1, "capturable": true },
    "apexbase":       { "kind": "base",       "race": "apex",   "weight": 2, "capturable": true, "heart": "questlocation" }
  },
  "site_npc_types": { "guard": ["villageguard", "villageguardcaptain", "miniknogvillageguard", "miniknoggeneral"],
                      "civil": ["villager", "merchant", "labscientist"] },
  "race_export": { "avian": "food", "apex": "advanced_component", "floran": "food", "glitch": "refined_metal",
                   "human": "crafting_material", "hylotl": "food", "novakid": "fuel" },
  "survey": { "poll_seconds": 5, "radius": 60, "min_npcs": 4, "bounds_step": 8, "bounds_half": [160, 80],
              "max_age_days": 10, "refresh_days": 1, "ms_per_tick": 0.5, "max_tracked_sites": 64 },
  "capture": {
    "start_radius": 150, "drop_distance": 50, "leash_radius": 150, "backup_timeout_seconds": 90,
    "defence": { "base": 1.0, "per_tier": 1.0, "per_guard": 0.5, "per_influence": 3.0, "per_aggression": 0.5,
                 "kind_mult": { "base": 1.2 }, "war_mult": 0.85, "emboldened_mult": 1.15,
                 "siege_per_day": 0.05, "siege_floor": 0.7 },
    "battle": { "hold_base_seconds": 120, "hold_per_tier_seconds": 15, "time_base_seconds": 540, "time_per_tier_seconds": 60,
                "surface_spawn": [60, 90], "scan_half": [160, 80], "scan_open_space_check": false },
    "cost": { "px_per_tier": 800 },
    "outcome": { "rep_won": -300, "rep_lost": -150, "rep_retreat": -75, "grievance_won": 0.20,
                 "grievance_lost": 0.05, "grievance_retreat": 0.03, "fis_owner_delta": -0.04, "fis_owner_max_stations": 2,
                 "fis_co_delta": 0.02, "reaction_mult": 0.5, "home_site_grievance": 0.05 },
    "cooldown_days": { "lost": 10, "retreat": 7 },
    "home_site_warning_tier": "firm"
  },
  "occupation": { "u_base": 20, "u_loyalty": 30, "u_per_pop_tier": 4, "unrest_end": 20, "consolidation_days": 3,
                  "decay": 4, "per_garrison": 5, "guard_ok": 6, "planet_owned": 3, "co_war": 5, "siege": 4,
                  "bombardment": 8, "hired_gang": 3, "garrison_px_per_tier": 60, "garrison_max": 3,
                  "supply_max_u": 50, "revolt_guard_s": 0.5 },
  "ownership": { "planet_share": 0.60, "planet_share_loss": 0.50, "planet_days": 2, "holding_weight": 1,
                 "station_bonus_weight": 1, "planet_p": 1, "planet_p_bonus": 1, "planet_p_cap": 8,
                 "planet_weight_per_tier": 0.5, "lost_planet_grievance": 0.10,
                 "holding_raid_score_mult": 0.8, "holding_garrison_share": 0.5, "holding_garrison_distance": 300 },
  "tribute": { "px_per_tier_pop": 40, "siege_mult": 0.5, "bombardment_mult": 0.5 },
  "supply": { "site_supply": 0.04 },
  "shield": { "object": "sb2_planet_shield", "min_company_tier": "concern", "per_planet": 1, "max_shields": 4,
              "idle_w": 800, "regen_extra_w": 400, "regen": 20, "siege_base": 10, "siege_per_pressure": 10,
              "pressure_max": 1.5, "guard_pressure_per_s": 0.1, "guard_pressure_max": 0.5,
              "starve": 15, "sabotage_q": 50, "damaged_days": 2, "restart_q": 30, "unattended_max_days": 5,
              "snapshot_points": 3, "landing_mult": 0.75 },
  "siege": { "days": 14, "cooldown_days": 10, "ratio_min": 0.5, "counter_after_days": 5, "counter_shield_down_days": 3,
             "sabotage_p": 0.15, "sabotage_personality_mult": 1.3, "sabotage_warning_days": 1,
             "bombardment_raid_a": 2, "sky_effect": true },
  "snapshot": { "garrison_per_level": 2, "garrison_cap": 6, "guard_each": 0.5, "guard_cap": 4, "fleet_mult": 0.5, "fleet_cap": 6 }
}
```

Validácia: váhy > 0, `planet_share_loss < planet_share ≤ 1`, `regen ≤ 50`, `0 ≤ landing_mult ≤ 1`, známe druhy (`settlement`, `base`), rasy v `race_export` sú reťazce, `survey.min_npcs ≥ 2`. Neplatný config = planéty vypnuté s jasnou chybou (pole v logu a banneri).

### 10.2 Universe stav `sb2_planet_state` (schema 1, samostatný kľúč v mod storage)

```json
{
  "schema_version": 1,
  "sites": {
    "12:-40:77:3#1207": {
      "planet": "12:-40:77:3", "world_id": "CelestialWorld:12:-40:77:3", "dungeon_id": 1207, "dungeon": "avianvillage",
      "name_guess": false, "kind": "settlement", "race": "avian", "weight": 2, "station_id": null,
      "heart": [2210, 688], "bounds": [2090, 640, 2350, 760],
      "survey": { "day": 149, "guards": 6, "villagers": 12, "merchants": 1 },
      "owner": "avian", "status": "faction", "acquired": null, "since": null,
      "occupation": null, "garrison": 0, "cooldown_until": null, "emboldened": null
    }
  },
  "planets": {
    "12:-40:77:3": { "owner": "avian", "share": { "avian": 0.67, "@co": 0.33 }, "lead_days": 0, "loss_days": 0,
                     "holdings": ["h_3"], "shield": null, "siege": null, "bombarded_days": 0 }
  },
  "shields": {
    "12:-40:77:3": { "q": 76, "state": "up", "last_session_day": 151, "last_power_ok": true, "damaged_until": null,
                     "log": [[151, 76, [["regen", 20], ["siege", -23], ["starve", 0]]]] }
  },
  "sabotage": null,
  "history": [],
  "pending_external": [],
  "migration_history": []
}
```

Stavy miesta (`status`): `faction` | `independent` → (útok vyhraný) `occupied` → (U ≤ 20) `owned` (upevnenie 3 dni) ; `occupied`/`owned` → (vzbura, protiútok neudržaný) `faction`; `owned` s `acquired = influence` vzniká pokojným prevzatím stanice miesta (4.4 bod 2). Aktívny útok na miesto je záznam `sb2_assault_state.active` s `target = { kind = "site", id }` (jeden automat útoku pre stanice aj miesta, `station-assault.md` 8.4).

Stropy: `max_tracked_sites` 64 (pri strope sa vyhodí najstarší preskúmaný `faction`/`independent` záznam bez histórie, nikdy `occupied`/`owned`), vlastnené a okupované miesta ≤ 12 (`max_owned_sites`), štíty ≤ 4. Odhad ≤ 24 KiB.

### 10.3 World property (na svete planéty)

| Kľúč | Obsah | Veľkosť |
|---|---|---|
| `sb2_site_surveyed` | `{ v: 1, sites: { <dungeonId>: { day, heart, bounds, guards, villagers, merchants, race, dungeon? } } }` | ≤ 1 KB |
| `sb2_asl_world` | denník boja (`station-assault.md` 8.2a) s `kind = "site"`, `guard_team = [id]`, `despawned_bases = [[typ, pozícia]]` (5.6) | ≤ 2 KB |
| `sb2_asl_field` | cache nástupných bodov pre miesto (kľúč podľa dungeonId) | ≤ 1 KB |
| `sb2_planet_shield` (parametre objektu) | `{ v: 1, session: { start, powered_s, blackout } }` | malé |

### 10.4 Aditívne polia (bez bumpu)

| Miesto | Pole |
|---|---|
| `sb2_assault_state.active` | `target = { kind = "station" \| "site", id }` (default `station`) |
| `sb2_power_state` | moc P: riadok `planets` (7.2); kvadrant: `planet_weight` v podiele |
| `sb2_power.config:rules` | C10 v poradí, `siege_planet` cooldowny |
| `sb2_raids` | cieľ druhu `site:<id>`; zložky snapshotu 9.1 |
| `sb2_fields.config:presets` | `colony_dome` |
| `sb2_reputation.config:sources` | `site_won`, `site_lost`, `site_retreat`, `site_declared` |
| `sb2_event_types.config` | blok `// planet` (11.4) |
| kniha firmy | `site_assault_cost`, `site_garrison`, `site_tribute`, `shield_build` |
| terraformácia | brána „cudzie miesto na planéte“ (7.3) |

### 10.5 Správy (protokol `v = 1`, prefix `sb2.universe.planet*` / `site*` / `shield*`)

| Správa | Kto → kto | Odpoveď |
|---|---|---|
| `siteSurvey { v, op_id, planet, dungeon_id, dungeon?, kind_guess, race, heart, bounds, guards, villagers, merchants, station_id? }` | klient (report zo sveta) → host | `{ ok, site_id, owner }` (strop: stráže ≤ 30, obyvatelia ≤ 60, inak `invalid`) |
| `planetInfo { planet }` | pane → host | `{ ok, owner, share, sites = [...], holdings, shield?, siege?, tribute, supply, p }` |
| `sitePreview { site_id, mercs }` | pane → host | ako `assaultPreview` (`station-assault.md` 8.5) s `target = site` |
| `siteStart { v, op_id, site_id, mercs, preview_seq, confirm_war }` | člen → host | `{ ok, assault_id, warp?, token }` |
| `siteGarrison { v, op_id, site_id, level }` | člen → host | `{ ok, px_per_day }` |
| `shieldSession { v, planet, session_id, powered_s, loaded_s, blackout, q_seen }` | generátor → hráč → host (outbox) | dedupe `session_id` |
| `sabotageResult { v, id, token, outcome, integrity }` | director → host | dedupe |

Zvyšok (check-in, progress, výsledok, ústup, návrat zálohy) je protokol útoku (`station-assault.md` 8.5).

### 10.6 Poradie v dennom kroku (doplnok `player-power.md` 16.7)

- **2c `sb2_planets.preFaction`** (po `sb2_assault.preFaction`): externals miest (`site:*:seize`, prehra), tribút do knihy, dodávky miest do hook-inboxu (`reason.site_supply`), cenové riadky obliehania.
- **3b `sb2_planets.afterFaction`** (po `sb2_assault.afterFaction`): štíty (Q podľa 8.2), obliehanie C10 (po C-pravidlách, číta nové C10), bombardovanie, hody sabotáže, nepokoje miest a vzbury, vlastníctvo planét (7.1) a P, reakcie, Deník, zrkadlo.

### 10.7 Zrkadlo (F4) kľúč `pl` (≤ 1 KB)

`{ p = [[planet, owner, share_co, shield_q, shield_state, siege_faction?]], s = [[site_id, owner, status, u, garrison]] }`, throttle 10 s; iba planéty a miesta s vlastníkom `@co` alebo s aktívnym obliehaním (ostatné panel zistí cez `planetInfo`).

---

## 11. UI

### 11.1 Panel planéty (navigácia, terminál Územie → Planéty; mockup obrazovka A)

Hlavička: planéta, tier, typ (FU), vlastník s podielom a pruhom, stav (okupovaná / obliehaná / pokoj). Bloky:
1. **Miesta:** každé s ikonou druhu, vlastníkom, stavom, stráže/obyvatelia z prieskumu (vek prieskumu), U a posádka pri okupácii; nepreskúmaní kandidáti z orbity šedo; tlačidlo **Dobyť** pri mieste frakcie (otvorí kartu 11.2).
2. **Výnos:** tribút/deň s rozpisom, dodávky do systému (kategória a % na stanici), P z planéty, váha v kvadrante.
3. **Obrana:** štít kolónie (W, kondenzátor), planetárny štít (Q, odber, dobíjanie, čerpanie, čas do kolapsu), posádka, snapshot s vekom.
4. **Holdingy a kolonisti**, **terraformácia** (etapa, brány).

### 11.2 Karta dobytia miesta (mockup obrazovka B)

Ako karta útoku na stanicu (`station-assault.md` 7.1): hlavička miesta, podmienky S1–S12, sila obrany s riadkami (5.3), boj (vlny, posádka bodu = stráže osady, držanie, limit), **bojisko** („na planéte pri srdci: obchodník Vetroňa · povrchové nástupné body 4 · uspí sa 12 obyvateľov a 1 obchodník · 6 stráží bude brániť, padlé sa nevrátia · záloha sveta“), žoldnieri, následky (výhra/prehra, U0 a dni podľa posádky, tribút, vplyv na vlastníctvo planéty „Korund III bude vaša o 2 dni“), reakcie, vyhlásenie vojny, cena, **Dobyť**.

### 11.3 Štít pri obliehaní (mockup obrazovka C)

Panel generátora `sb2_planet_shield` a blok v paneli planéty: veľký pruh Q, stav, riadky dňa („+20 dobíjanie (sieť OK)“, „−23 obliehanie Apex (ratio 1,3)“, „−15 bez napájania“), predpoveď po dňoch (malý graf), „kolaps o 2,2 dňa“, odber W a stav siete F17, sabotáž (ohlásená / žiadna), čo chráni a čo sa stane pri kolapse.

### 11.4 Deník (mockup obrazovka D)

| `t` | `s` | `p` | Príčiny `c` |
|---|---|---|---|
| `site.surveyed` | 1 | `site`, `planet`, `owner`, `guards` | – |
| `site.started` / `site.won` / `site.lost` / `site.retreated` | 2 / 3 / 3 / 2 | `site`, `faction`, `d`, `mode`, `players` | `assault.war_declared` alebo predchádzajúci |
| `site.capitulated` | 2 | `site`, `guards` | `site.won` |
| `site.occupation_started` / `_ended` | 2 | `site`, `u` / `days` | `site.won` |
| `site.revolt_crushed` / `_succeeded` | 2 / 3 | `site`, `u`, `p_hold` | `site.occupation_started` |
| `planet.taken` / `planet.lost` | 3 | `planet`, `from`, `share` | posledná zmena miesta |
| `planet.siege_started` / `_ended` | 3 / 2 | `planet`, `faction` | `faction.co_war` |
| `planet.bombarded` | 2 | `planet`, `faction`, `day_n` | `planet.shield_collapsed` alebo `siege_started` |
| `planet.shield_up` / `planet.shield_collapsed` | 2 / 3 | `planet`, `q`, `reason` (`siege`/`starve`/`sabotage`) | posledný riadok Q |
| `planet.sabotage_declared` / `_repelled` / `_succeeded` | 2 / 2 / 3 | `planet`, `faction`, `due` | `planet.siege_started` |

Reťaz z mockupu (fiktívne):

```
d.149  site.surveyed              Osada Vetroň (Avian) na Korund III: 6 stráží, 12 obyvateľov
d.150  assault.war_declared       Hviezdny prach vyhlásil vojnu Avianom (Beta)       ← útok na Vetroň
d.150  site.won                   Vetroň dobytý (naživo, 2 hráči)                     ← war_declared
d.150  site.capitulated           4 stráže Vetroňa kapitulovali                      ← won
d.152  planet.taken               Korund III patrí firme (podiel 100 %)               ← site.won
d.153  planet.siege_started       Avian obliehajú Korund III z orbity                 ← co_war
d.155  planet.sabotage_declared   Avian chystajú sabotáž štítu (zajtra)               ← siege_started
d.156  planet.sabotage_succeeded  Štít Korund III poškodený (Q 100 → 50)              ← sabotage_declared
d.158  planet.shield_collapsed    Štít Korund III padol (bez napájania 2 dni)         ← sabotage_succeeded
d.158  planet.bombarded           Avian bombardujú Korund III: nepokoje +8, tribút ½  ← shield_collapsed
```

Strop: spoločný `max_power_events_per_day` (10 udalostí s `s ≥ 2`).

---

## 12. Co-op

| Situácia | Pravidlo |
|---|---|
| Kto smie dobyť | člen podľa `politics_by`, dvojité potvrdenie, oznámenie všetkým (ako útok na stanicu) |
| Hráči na planéte mimo boja | rádio a odpočet všetkým na planéte; mimo `leash_radius` nie sú v boji; v okruhu bez pripojenia ako `station-assault.md` 3.7.4 |
| Pripojenie | prílet na planétu (warp k srdcu z navigácie počas boja, `drop_distance`) a Pripojiť v HUD do `join_close` |
| Posádka, štít, tribút | spoločné pre firmu (pokladnica), kniha zapisuje autora operácie |
| Stavba štítu | ktorýkoľvek člen (recept firmy), registrácia na hoste; druhý generátor na planéte povie „planéta už má štít (Beta, d.140)“ |
| Živá sabotáž alebo obrana | ktokoľvek z firmy na planéte; škálovanie vĺn ako nájazdy |
| Hosť (nečlen) | dobrovoľník ako pri stanici |

---

## 13. Ochrana proti zneužitiu

| Zneužitie | Ochrana |
|---|---|
| Vybiť stráže osady bez útoku a potom lacno dobyť | povolené, ale stojí to reputáciu (F12 `npc_kill` za každú stráž) a osada s 0 strážami má stále `D ≥ 1 + tier + vplyv`, posádku bodu doplní director; vlastníctvo sa mení iba útokom |
| Masaker obyvateľov (mimo útoku) | vanilla pravidlá a F12 reputácia; obyvatelia počas útoku sú uspatí, nedá sa ich zabiť; menší `pop_tier` znižuje tribút (nevýhodné) |
| Falošný report prieskumu | trust-based co-op; host orezá hodnoty (stráže ≤ 30, obyvatelia ≤ 60); director pri štarte spočíta stráže znova na svete a `D` sa prepočíta (náhľad `odds_changed`) |
| Dobyť a opustiť kvôli P | P počíta iba vlastnené planéty (`owned` alebo `occupied` so share ≥ 0,60 po `planet_days`), strop 8; cooldowny útoku 3 dni v galaxii |
| Štít „napájaný“ bez prítomnosti | bez dozoru najviac 5 dní od poslednej dobrej relácie; bez F17 rezervy 3 dni |
| Útek pred sabotážou alebo obranou | abstraktné vyhodnotenie so snapshotom; odchod nezlepší ani nezhorší nič navyše |
| Terraformáciou „vymazať“ cudziu osadu | brána 7.3: premena zablokovaná, kým je na planéte cudzie miesto; vlastné miesta vylúčené z vĺn |
| Návrat zálohy planéty ako „undo“ | ako stanica: výsledok je v mod storage, návrat iba admin pri chybe |
| Veľa útokov naraz na osady (lacnejšie ako stanice) | spoločný strop `max_active_assaults` 1 a `min_days_between_assaults` 3 so stanicami; reakcie okolia × 0,5, ale vojna a reputácia rovnako |
| Rozbíjanie dobytej osady na materiál | vanilla správanie (osady nie sú chránené), mod to nemení; `objecttracker` a reputácia ako vo vanille |

---

## 14. Výkon (< 1 ms)

| Miesto | Frekvencia | Cena (odhad) |
|---|---|---|
| Spúšťač prieskumu (world kontext) | každých 5 s na `CelestialWorld` s hráčom | 1 `npcQuery` (r 60) na hráča: < 0,1 ms |
| Prieskum miesta | raz za miesto (obnova počtov raz denne pri návšteve) | ≤ 800 vzoriek `dungeonId` + 1 `npcQuery` r 150, po častiach 0,5 ms/tick (~1 s) |
| Kandidáti z orbity (klient) | pri otvorení panela | 1 `visitableParameters` + prienik s katalógom: < 0,5 ms |
| Denný krok 2c/3b | raz za deň | O(miesta ≤ 64 + planéty ≤ 16 + štíty ≤ 4): < 0,3 ms |
| Boj na planéte | ako stanica (`station-assault.md` 11) | director ≤ 20 NPC, 1 Hz držanie; záloha planéty mimo hlavného vlákna |
| Generátor štítu | bez `update` logiky okrem relácie (ako claim, `scriptDelta` 600) | ~0 |
| Zrkadlo `pl` | pri zmene, throttle 10 s | ≤ 1 KB |

---

## 15. i18n

Kľúče `planet.*` (panel, stavy, výnos, vlastníctvo), `site.*` (druhy, podmienky `site.pre.*`, riadky obrany `site.def.*`, bojisko, výsledky, okupácia), `shield.*` (stavy, riadky Q, predpoveď, sabotáž), `event.planet.*`, `event.site.*`, `reason.site_supply`, `reason.planet_siege`, `reason.planet_bombarded`, `rep.src.site_*`, `ledger.type.site_assault_cost|site_garrison|site_tribute|shield_build`, `power.src.planets`, `faction.co_rule.siege_planet`, mená druhov miest a rás v `en`, `sk`, `cs` (rovnaké kľúče, test zhody). Mená osád sú **generované** (`sb2_sectors` generátor mien s kultúrou rasy, deterministicky z `site_id`; „Vetroň“), nie i18n kľúče; texty objektu `sb2_planet_shield` v angličtine v JSON, čeština cestou prekladovej tabuľky (R5).

---

## 16. Zlyhania a edge cases (no silent failures)

| Situácia | Správanie |
|---|---|
| Config neplatný / neznáma schéma stavu | planéty vypnuté, banner „Dobývanie planét vypnuté: chyba configu (pole X)“, stav sa nezapisuje, záloha `*.bak` pri migrácii |
| Dungeon v katalógu neexistuje (FU ho premenuje) | položka sa ignoruje s jedným `warn` v logu; existujúce miesta s tým menom ostávajú (meno je iba text) |
| Prieskum nenájde srdce (žiadna stojná bunka) | miesto sa zapíše bez srdca, karta „nedá sa dobyť: osada bez prístupného centra“ (`no_heart`) |
| `dungeonId` sa po regenerácii sveta zmení (nový svet po odstránení súboru) | pri návšteve sa `world_id` + `dungeon_id` nenájde → miesto `stale`; nový prieskum vytvorí nový záznam; vlastnené `stale` miesto sa zmení na `lost` s udalosťou `site.vanished` (dôvod „svet planéty sa zmenil“), nikdy ticho |
| Stráž po kapitulácii ostane v nepriateľskom tíme (zlyhanie predpokladu PC-P2) | upratanie skúsi znova pri každom načítaní sveta (`guard_team` v denníku); po 3 neúspechoch log error a stráž sa despawnuje s udalosťou (lepšie ako nepriateľská stráž v osade firmy) |
| F64/F66 chýba v engine | dobývanie miest **nie je dostupné** (náhradná instancia pre planéty nie je: osada bez svojho sveta nemá zmysel), karta povie prečo; obrana a štíty fungujú |
| Záloha planéty zlyhá | `aborted`, cena vrátená (ako stanica) |
| Holding na planéte zanikne | planéta sa prepočíta v dennom kroku; štít na holdingu (objekt zničený) = `shield.removed` a Q sa zmaže |
| Štít na planéte, ktorú firma stratila | generátor beží ďalej ako stroj (odber), ale Q nechráni nič; panel „planéta nie je vaša: štít nechráni miesta iných“ |
| Obliehanie a mier v ten istý deň | mier (C1) má prednosť, C10 sa nespustí |
| Dva štíty na planéte (co-op súčasne) | host prijme prvý `op_id`, druhý `exists` a generátor ukáže „neaktívny: planéta už má štít“ |
| Odstránenie modu | osady bez zmeny (dlaždice a NPC nedotknuté; padlé stráže padlé ako vo vanille); objekty `sb2_*` (štít, pole) podľa F56 ostanú uložené a vrátia sa po reinštalácii |

---

## 17. Engine (návrh riadkov pre `docs/engine-fork.md` sekciu 3; doc sa tu needituje)

Používa existujúce a navrhnuté: **F64** a **F66** (povinné pre dobytie miesta, `station-assault.md` 13), F12 (smrť stráží, world kontext), F17 (stav siete štítu), **F20** (štít kolónie; PC1), F10 (nemení sa, iba odkaz), F33 (voliteľne: obrancovia cielia iba pripojených), F4, F34. Najvyššie obsadené číslo pri písaní: F67 (`station-assault.md` v1.1); nové od **F68**.

| # | Funkcia | Prečo Lua nestačí | Náročnosť (odhad) | Upstream | Fáza |
|---|---|---|---|---|---|
| F68 | Zoznam umiestnených dungeonov sveta: `world.dungeonSites() -> [{ name, dungeonId, anchor = [x, y], bounds = [x0, y0, x1, y1] }]` (zo šablóny sveta pri generovaní; uloží sa do metadát sveta pri prvom vygenerovaní regiónu s dungeonom, existujúce svety sa doplnia pri načítaní sektorov) | Lua pozná iba `world.dungeonId(pos)` (číslo bez mena a hraníc); meno z `visitableParameters` sa dá priradiť iba odhadom podľa rasy a hranice iba vzorkovaním | S–M | áno, všeobecne užitočné | PC0 **odporúčané** (bez neho prieskum 4.3 s odhadom mena a vzorkovaním hraníc) |
| F69 | Zmena tímu NPC zo servera bez jeho skriptu: `world.setNpcDamageTeam(id, { type, team } \| nil)` (`nil` = návrat na tím z npctype), neserializuje sa dočasný tím | iba ak sonda PC-P2 ukáže, že `world.callScriptedEntity(id, "npc.setDamageTeam", …)` na vanilla `villageguard` nefunguje alebo behavior tím prepíše | S | možno | PC0, **iba ak** PC-P2 zlyhá |

Test riadkov: **F68** gtest na vygenerovanom svete s dvomi dungeonmi (mená, id a hranice sedia s `world.dungeonId` vo vnútri a mimo), existujúci svet doplní metadáta pri načítaní; in-game: prieskum osady ukáže presné meno (`name_guess = false`). **F69** gtest: tím sa zmení, NPC zraní hráča, `nil` vráti pôvodný tím, uloženie a reštart = pôvodný tím.

**F68 vo forku (PR DonPerinon/OpenStarbound#27):** `world.dungeonSites()`, `world.dungeonSite(id)` a `world.dungeonSiteAt(pos)` vracajú `{ name, dungeonId, anchor, bounds, protected, source, nameGuess, complete }` (detail `docs/engine-fork.md` F68). PC0 ho používa s detekciou (`if world.dungeonSites then`): prieskum 4.3 vezme meno a hranice z `world.dungeonSiteAt(srdce)` namiesto odhadu a mriežky vzoriek; na starom svete (`source = "legacy"`, `nameGuess = true`, `complete = false`) ostáva meno odhadom a hranice sa doplnia vzorkovaním; bez F68 (iný engine) beží dnešná cesta `sb2_site_survey`.

---

## 18. Fázy

| Fáza | Verzia | Obsah | Závislosti |
|---|---|---|---|
| **PC0 – „Osady“** (po A0) | v1.0 | katalóg miest, kandidáti z orbity, prieskum, vlastník miesta, panel planéty (čítanie), karta a **dobytie osady a základne na skutočnej planéte** (bojisko A0, povrchové body, stráže ako obrancovia, kapitulácia), okupácia, posádka, vzbura abstraktne, vlastníctvo planéty, tribút, P a kvadrant, reakcie (× 0,5), Deník, zrkadlo `pl` | útok na stanicu A0 (kód bojiska, automat, director), F64, F66, F12; F68 odporúčané |
| **PC1 – „Štíty a obliehanie“** (s P2) | v1.0 | štít kolónie (preset F20), planetárny štít `sb2_planet_shield` s Q, C10 obliehanie planéty s bombardovaním a sabotážou (abstraktne), zložky snapshotu 9.1, nájazd na miesto (abstraktne), protiútok C2a na miesta (abstraktne), dodávky do systému, Stráž flotily nad planétou | PC0, P2, F17, F20, nájazdy B (`RAID` cieľ `site`) |
| **PC2 – „Živá obrana“** | v1.0+ | živá obrana miesta (protiútok, vzbura, sabotáž generátora) na skutočnej planéte v móde `defend`, brány terraformácie 7.3, `pop_tier` po terraformácii | PC1, A2, terraformácia T2 |
| **PC3 – „Predsunuté základne a protektoráty“** | v2.0 | nepriateľské dungeony bez frakcie ako predsunuté základne, nezávislé osady ako protektorát (pokojne, zmluvou), COVET a agendy frakcií pre planéty | PC2, agendy v2.0 |

Brzda z `CLAUDE.md` platí: kód až po A0 v hre. **Sondy pred PC0:** PC-P1 `celestial.visitableParameters` na klientovi v navigácii vráti `dungeons` vrstiev (vzor kukagps) pre nenavštívenú planétu; PC-P2 `world.callScriptedEntity(villageguard, "npc.setDamageTeam", …)` zmení tím a stráž bojuje s hráčom, návrat funguje; PC-P3 prieskum na 4 osadách (avian, floran, apex, hylotl podvodné): srdce, hranice, počty; PC-P4 F64 na `villager` a `merchant` v osade (zmiznú, po prebudení rovnaký obchod, `objecttracker` bez reakcie); PC-P5 F66 záloha planéty (veľkosť, čas).

**Výsledky sond** (admin príkazy `/sb2 probe …`, log `[SB2_ASL_PROBE]`, postup `docs/in-game-test-checklist.md` blok 23; čisté funkcie prieskumu v `mod/scripts/sb2_site_survey.lua`, ktoré PC0 prevezme, katalóg a typy NPC v `mod/configs/sb2_probes.config:site`):

| Sonda | Príkaz | Stav | Výsledok |
|---|---|---|---|
| PC-P1 `celestial.visitableParameters` → `dungeons` vrstiev, nenavštívená planéta | `/sb2 probe dungeons` (na lodi na orbite; na planéte aj `current=true`) | čaká na test | – |
| PC-P2 tím stráže cez `world.callScriptedEntity(id, "npc.setDamageTeam", …)`, drží sa, návrat | `/sb2 probe guard [s]` | čaká na test | – (FAIL `held<samples` = treba F69) |
| PC-P3 prieskum osady: srdce, hranice, počty (avian, floran, apex, hylotl podvodná) | `/sb2 probe site` | čaká na test | – |
| PC-P4 F64 na `villager` a `merchant` | `/sb2 probe caps` | čaká na F64 (PENDING) | – |
| PC-P5 F66 záloha planéty | `/sb2 probe caps` | čaká na F66 (PENDING) | – |

Poznámka zo zdrojov enginu (`StarGameTypes.hpp`): `NoDungeonId` je 65535 a meta id začínajú 65520; id 0 je platné id prvého dungeonu, nie „bez dungeonu“ (2.1). Sonda aj `sb2_site_survey.isRealDungeon` berú 0 ako skutočný dungeon; PC-P3 ukáže skutočné id osady. Tím NPC sa ukladá do sektora (`Npc::diskStore` „team“), preto sonda PC-P2 vedie denník vo world property `sb2_asl_probe_guard` a pri ďalšom načítaní sveta stráž vráti (rovnaký vzor bude potrebovať PC0, 16).

---

## 19. Otvorené otázky pre autora (s navrhnutou odpoveďou)

| # | Otázka | Návrh |
|---|---|---|
| 1 | Čo sa dá na planéte dobyť? | **osady a vojenské základne frakcií** z katalógu (4.1), ktorých rasa patrí frakcii so sférou v systéme; nezávislé osady, bandité, kultisti a ruiny nie (PC3) |
| 2 | Kto vlastní planétu? | mocnosť s ≥ 60 % váh preskúmaných miest (osada 2, holding 1, stanica +1), 2 dni; strata pod 50 % |
| 3 | Boj na skutočnej planéte, alebo v instancii? | **na skutočnej planéte** (bojisko útoku na stanicu), bez instancie; bez F64/F66 sa miesta nedobývajú |
| 4 | Čo so strážami osady? | bránia ako posádka bodu, padlé ostávajú padlé (ako vo vanille), živé po výhre kapitulujú a ostanú v osade firmy ako obrana |
| 5 | Sila obrany osady `1 + tier + 0,5 × stráže + 3 × vplyv + 0,5 × agresia`? | áno ako prvý odhad; osada má byť ľahšia ako stanica rovnakého tieru (Vetroň t3: 9,2 proti stanici t4: 10,5) |
| 6 | Reputácia: −300 za vyhlásenie + −300 za výhru (Nepriateľ), nie dno ako pri stanici? | áno; osada je menšia strata pre frakciu, druhé dobytie od tej istej frakcie už dá Úhlavného nepriateľa |
| 7 | Tribút `40 × tier × pop_tier × (1 − U/100)` a dodávky 0,04 × pop_tier/4 do stanice v systéme? | áno; osada uživí svoju posádku 1–2 po okupácii, zisk je v P a kvadrante, nie v pixeloch |
| 8 | Perzistentné nepriateľské NPC vojenskej základne po výhre: despawnovať („ustúpili“)? | **áno**, iba pri výhre a iba obrancovia základne (nie civilisti), zapísané v denníku sveta; inak by dobytá základňa ostala plná nepriateľov |
| 9 | Dungeon s vanilla questom (napr. `apexbase` so stagehandom `questlocation`)? | ostáva `capturable: true`, quest vanilla beží ďalej (NPC sú iné ako questové ciele); ak playtest ukáže konflikt, `capturable: false` v katalógu bez kódu |
| 10 | Planetárny štít: fyzické pole cez celú planétu, alebo abstraktný náboj Q? | **abstraktný Q** (8.2): fyzické pole cez planétu nič nepridá a stojí výkon; fyzická ochrana je štít kolónie F20 nad holdingom alebo osadou |
| 11 | Ako frakcia zrazí štít? | obliehanie z orbity (−10 až −25 %/deň), sabotáž (ohlásená deň vopred, −50 %), hladovanie energie (−15 %/deň); dobíjanie +20 %/deň pri napájaní; sieť a prítomnosť rozhodujú |
| 12 | Má bombardovanie viditeľný efekt vo svete? | iba voliteľný záblesk na oblohe bez poškodenia (`siege.sky_effect`), nikdy dlaždice |
| 13 | Nové C-pravidlo C10 SIEGE_PLANET za C2a? | áno, poradie C1, C2, C2a, C10, C5, C6, C7, C4, C3, C8, C9; iba počas vojny s firmou |
| 14 | P z planét: strop 8 a planéta iba s holdingmi bez P? | áno; inak by každá kolónia bola +1 P a ťažobné holdingy už majú vlastný strop 10 |
| 15 | Ochrana domovskej osady člena? | žiadny zákaz, iba varovanie a krivda rás člena +0,05 („prvá planéta pod Ľuďmi“ sa dá prevziať, autor to chce); hlavné stanice chránené ostávajú (`station-assault.md` P5) |
| 16 | Pokojná cesta k osade (bez boja)? | v PC0 iba cez stanicu: osada s hooknutým obchodníkom je registrovaná stanica a prevzatie vplyvom ju urobí `owned`; ostatné pokojne až PC3 (protektorát) |
| 17 | Terraformácia planéty s cudzou osadou? | premena zablokovaná, kým je tam cudzie miesto; atmosféra, voda a klíma v kupole bežia |
| 18 | Riadok v roadmape: nové číslo, alebo rozšírenie 34? | **rozšírenie 34** (zdieľa `@co`, `co_war`, krivdu, knihu a automat útoku), riadok v tabuľke nápadov |

---

## 20. Test plan

### 20.1 Unit testy (`mod/tests/sb2_planets_test.lua`, `python3 tools/run_lua_tests.py`, Lua 5.1/5.3/5.4)

1. Katalóg: validácia configu (neznámy druh, váha 0, `planet_share_loss ≥ planet_share` = chyba s menom poľa); neznámy dungeon ignorovaný.
2. Kandidáti z orbity: zjednotenie `dungeons` všetkých vrstiev zo vzorky `visitableParameters`, prienik s katalógom, deterministické poradie.
3. Vlastník miesta 4.4: stanica miesta má prednosť; rasa a sféra v systéme; dve frakcie s rovnakou rasou → väčší vplyv, potom id; bez sféry `independent`.
4. Prieskum (čisté funkcie): väčšinové dungeonId z NPC, hranice z mriežky vzoriek, srdce (obchodník > ťažisko prichytené na stojnú bunku), odhad mena pri jednom a pri dvoch kandidátoch.
5. Podmienky S1–S12 v poradí s dôvodmi; S5 varovanie nie je ✗; S12 vráti vyhlásenie vojny.
6. Sila obrany: príklad 5.3 = 9,2; základňa × 1,2; obliehanie do 0,7; boj: 4 vlny, držanie 165 s, limit 720 s.
7. Výsledky 5.5: miesto bez stanice (external F −0,04 na najviac 2 staniciach, `@co` +0,02), miesto so stanicou (`markOccupied` a `seize`), reputácia −300/−150/−75, krivda, reakcie × 0,5.
8. Okupácia: príklad 6.1 (58 → 13 za 5 dní s posádkou 2), posádka 1 ~10 dní, bez posádky rast; koniec a upevnenie 3 dni; vzbura s kapitulovanými strážami v G.
9. Vlastníctvo planéty: príklad 7.1 (0,33 → 1,0), hysteréza 0,60/0,50, 2 dni; nepreskúmaní kandidáti mimo menovateľa; planéta iba s holdingom = vlastník firma, `planet_p = 0`; strop P 8; váha v kvadrante.
10. Tribút a dodávky: vzorec, × 0,5 pri obliehaní, žiadne dodávky pri U ≥ 50.
11. Štít Q: príklad 8.2 (−3/deň → ~33 dní; hladovanie → 2 dni; sabotáž → 2,2 dňa), `restart_q` 30, bez dozoru 5 dní, `pressure` so Strážou.
12. C10: podmienky, poradie v strome, strop novej akcie, zrušenie mierom, oprávnenie C2a po 5 dňoch s 3 dňami štítu dole; bombardovanie iba pri štíte dole.
13. Abstraktné vyhodnotenie 9.4: `landing_mult`, bombardovanie +2, determinizmus hodu.
14. Schéma: neznáma verzia fail-closed; strop `max_tracked_sites` nevyhodí vlastnené miesto; `stale` vlastnené miesto → `site.vanished`.
15. i18n: všetky nové kľúče v en/sk/cs s rovnakými placeholdermi.

### 20.2 In-game (autor, fork build v `C:\Users\rasti\sb2_engine`, hra pri inštalácii vypnutá)

1. Inštalácia pri vypnutej hre (`python3 tools/local_dev.py install`), firma založená, nájsť planétu s osadou (kukagps ju ukáže).
2. Navigácia → panel planéty na orbite: kandidáti „neoverené“ sedia so zoznamom kukagps.
3. Pristáť, prejsť k osade: do ~5 s `site.surveyed` v Deníku, panel ukáže stráže, obyvateľov, srdce a vlastníka (frakcia podľa rasy a sféry).
4. Karta dobytia: podmienky, sila obrany zodpovedá 5.3 (admin: nastaviť vplyv frakcie v systéme), bojisko s povrchovými bodmi, vyhlásenie vojny pri reputácii 0.
5. Štart z lode na orbite: výsadok 50 dlaždíc od srdca, odpočet, obyvatelia a obchodník zmiznú, stráže zaútočia na hráča, vlny prichádzajú zľava a sprava z povrchu, nie z osady.
6. Držať srdce: pruh, sporné, protiúder pri 75 %. Výhra: stráže kapitulujú (prestanú strieľať, ostanú v osade), obyvatelia sa vrátia na miesta, obchodník predáva rovnaký sortiment, `site.won`, U0 v paneli.
7. Posádka 2, prejsť 5 ekonomických dní (admin krok): U klesá podľa rozpisu, koniec okupácie; planéta firmy po 2 dňoch, P +1, tribút v knihe.
8. Prehra (nechať vypršať limit): stráže sa vrátia do pôvodného tímu, nikto z obyvateľov nechýba, cooldown 10 dní.
9. Zabitie procesu počas boja: po reštarte osada kompletná (obyvatelia bdelí, žiadni cudzí obrancovia, stráže v pôvodnom tíme), útok uzavretý abstraktne.
10. Štít kolónie (PC1): kupola r 60 nad holdingom, odber ~114 W v paneli siete, nájazdníci strieľajú do poľa, kolaps podľa predpovede, po 30 s nabehne.
11. Planetárny štít (PC1): postaviť generátor, admin: obliehanie Apex s `ratio` 1,3 → Q −3/deň; vypnúť palivo a 2 dni neprísť → kolaps a `planet.bombarded`, U +8, tribút ½; obnoviť napájanie → dobíjanie, `shield_up` pri 30 %.
12. Sabotáž naživo (PC1/PC2): ohlásená deň vopred, byť na planéte, sabotéri idú ku generátoru, ubrániť → `sabotage_repelled`.
13. Terraformácia: na planéte s cudzou osadou je etapa premeny zablokovaná s dôvodom.
14. Odstránenie modu na kópii savu: planéta sa načíta, osada bez zmeny, štít a pole ako uložené objekty (F56).

---

## Status

- **Verzia**: v1 draft
- **Dátum**: 2027-01-01
- **Fáza**: návrh, bez kódu; 18 otvorených otázok s navrhnutou odpoveďou (sekcia 19); mockup v scratchpade autora (`planet_mockup/index.html`, nie v gite)
- **Cieľová release**: PC0 a PC1 v1.0 (PC0 po útoku na stanicu A0, PC1 s P2), PC2 v1.0+, PC3 v2.0
- **Závislosti**: `docs/station-assault.md` v1.1 A0 (bojisko, automat, director, okupácia), F64, F66, F12, F4, F34; F68 odporúčané, F69 iba ak PC-P2 zlyhá; PC1: P2, F17, F20, nájazdy B; PC2: A2, terraformácia T2
- **Súvisiace zmeny mimo tohto docu** (pri schválení alebo implementácii): `docs/roadmap.md` (riadok v tabuľke nápadov, pridaný týmto PR), `docs/engine-fork.md` (F68, F69; doplní autor), `docs/player-power.md` (C10 a poradie C-pravidiel, P z planét, váha planét v kvadrante), `docs/station-assault.md` (`target = site` v automate útoku, spoločné stropy), `docs/raids.md` (cieľ `site:<id>`, zložky snapshotu 9.1, skóre holdingov na planéte firmy), `docs/power-grid-pipes.md` (preset `colony_dome`), `docs/terraforming.md` (brána cudzieho miesta 7.3, `pop_tier` po terraformácii), `docs/named-sectors.md` (generátor mien osád), `docs/faction-reputation.md` (zdroje `site_*`), `docs/galaxy-map.md` (ikona vlastníka planéty), `docs/event-log.md` (blok `// planet`)
