# Orbitálne udalosti (`sb2_orbital`) – SOS posádok, vraky s časovým limitom, anomálie ako zákazky – Design Document

Feature **33 Orbital Events** (`docs/roadmap.md`, nápad autora 2026-12-31). Galaxia dnes vie, že konvoj padol, že stanici chýba palivo alebo že sa dve frakcie bijú. Tento doc z týchto stavov robí **miesta vo vesmíre**, kam sa dá priletieť: loď bez pohonu s posádkou, ktorej dochádza vzduch; vrak, z ktorého sa dá vyrezať náklad a čierna skrinka, kým sa nerozpadne; anomália, ktorú niekto platí za zmapovanie. Každá udalosť má pomenovanú príčinu v denníku a čitateľný následok v ekonomike, frakciách alebo gangoch.

Doc **nestavia nový bojový systém**. Je to tretí spotrebiteľ jadra stretnutí z `docs/convoy-escort-b.md` (`sb2_encounter`: objekt v navigácii, instancia, check-in, token, progress, výsledok, outbox), ktorý dostane druhý režim scény: **úlohy a nebezpečenstvá** namiesto vĺn.

Inšpirácia: X4 (núdzové volania a vraky v sektore, ktoré sa dajú rozobrať), EVE Online (relikty a dáta v exploračných miestach, eskalácie s časom), FTL (posádka v horiacej lodi, voľba čo zachrániť), Stellaris (anomálie ako výskumné úlohy s výsledkom do ríše), vanilla Starbound (anomália `???` v navigácii a `spaceencounter` instancia).

Súvisiace: `docs/convoy-escort-b.md` (jadro stretnutí, šablóny instancií, sondy S1–S8, F49–F51), `docs/convoy-escort.md` (riziko a strata konvoja, fáza A), `docs/delivery-contracts.md` (nástenka zmlúv, šablóny a triggery, odovzdanie, cenový efekt ponuky), `docs/faction-reputation.md` (zdroje, `party_share`), `docs/gang-networks.md` (sila, radoví, fakty, fáma), `docs/bounty-integration.md` (ponuky, `blockade_captain`), `docs/player-power.md` (rozkazy flotily, `wrecked`, posádka), `docs/smuggling.md` (kontraband), `docs/event-log.md` (denník), `docs/station-gossip.md` (rádio, klebety, súhrn), `docs/galaxy-map.md` (vrstva Nebezpečí), `docs/galactic-almanac.md` (výhľad), `docs/engine-fork.md`.

## Out of scope tohto dokumentu

- **Vesmírny súboj lodí s modulmi** (pilier 3, v1.0 jadro). Scény sú pešie (plus mech vonku) v nepersistentnej instancii, ako v `convoy-escort-b.md`.
- **Poistenie a trh s výkupom vrakov ako finančný produkt** (10 Insurance & Salvage). Tu je fyzická záchrana vraku; poistka a výkup poistných udalostí stavajú na tomto docu neskôr (otázka 13).
- **Zmena vanilla/FU náhodných objektov systému.** `anomaly`, `pirateship`, FU `letheiafleet`, `outlawmine` a ďalšie ostávajú v `objectSpawnPool` bez zmeny; naše objekty sú nové typy a nespawnujú sa náhodne enginom.
- **Udalosti na planétach** (havarovaná loď na povrchu, FU `dungeons/other/wreck`). Iba orbitálne miesta v systéme.
- **Ručne písané questy a dialógy.** Text karty a rádia sa skladá z i18n kľúčov a parametrov (vision.md: žiadny quest generátor).
- **PvP** (súperenie o vrak medzi skupinami). Co-op je spolupráca.

---

## 1. Ciele

| Cieľ | Princíp |
|---|---|
| Každá udalosť vzniká zo **stavu galaxie** s pomenovanou príčinou (strata konvoja, nedostatok paliva, vojna, gang, ťažká loď firmy zničená); čistá náhoda iba pri anomáliách a aj tam iba miesto, nie dôsledok | Emergent storytelling, transparent depth |
| Hráč vopred vidí, čo sa stane bez neho a čo s ním (posádka zahynie / konvoj mešká / gang si vezme zvyšok) a koľko má času | Transparent depth |
| Čas je skutočná páka: neskorší príchod = menej preživších, menej uzlov na vraku, kratšie časovače | Learning curve, voľby |
| Výsledok sa vráti cez **existujúce** cesty: konvoj (príchod/oneskorenie), zmluvy (vrátenie nákladu znižuje nedostatok), reputácia, FIS, gangy, firma, denník, rádio, klebety | Reuse, FU-native |
| Odmena je zväčša **FU-natívna**: skutočné FU itemy z nákladu a dielov (`ff_spareparts` pre extrakčné laboratórium), výskum `fuscienceresource`, pixely | FU compatibility first |
| Nový druh udalosti, scéna, nebezpečenstvo alebo tabuľka koristi = riadok JSON | Data-driven, modovateľnosť |
| SP vyhrateľné jedným hráčom bez mechu; co-op 2–8 v tej istej instancii | SP-first, co-op compatible |
| Host počíta iba v dennom kroku a pri správach; scéna beží iba v instancii s hráčmi | Performance < 1 ms |
| Instancia nepersistentná a chránená, výsledok raz, korisť konečná | No silent failures, bezpečnosť savu |

---

## 2. Výskum: čo hra už vie (grep 2026-12-31, `C:\Users\rasti\sb_vanilla_unpacked`, `C:\Users\rasti\fu_unpacked`)

### 2.1 Vanilla a FU

| Čo | Kde | Záver |
|---|---|---|
| Náhodné dočasné objekty systému: `objectSpawnPool` (`anomaly` váha 1,0, `pirateship` 0,25, `researchship` 0,1, …), `objectSpawnInterval [480, 720]` s, `lifeTime [1500, 2100]` | `systemworld.config:52–65`, `system_objects.config:255–431` | engine ich spawnuje **slepo**, bez väzby na stav galaxie; neprepisujeme ich, pridávame vlastné typy, ktoré spawnuje klient podľa nášho stavu (vzor bounty, `convoy-escort-b.md` 4.2) |
| `anomaly` → `InstanceWorld:spaceencounter`, meno z `anomalynames.config` (`???`), ikona `anomaly.png` | `system_objects.config:373–393` | vizuálny jazyk anomálie poznajú všetci hráči; náš typ `sb2_oe_anomaly` použije rovnakú ikonu s iným menom („Iónová búrka · zákazka Apexov“) |
| `spaceencounter.dungeon`: kotvy (`shelter1–5`, `pods`, `base_ruin1–3`, `storage1–2`, `refinery1–2`, …) a časti `hazard-wreckage1–2`, `hazard-minefield1–2`, `hazard-asteroidbelt-traps1`, skupiny monštier `smallgroup/largegroup-low/mid/high` s `minimum/maximumThreatLevel` | `dungeons/space/spaceencounter/spaceencounter.dungeon`, `dungeons/space/hazards/monstergroups/*.json` | **naše dungeony môžu odkazovať vanilla TMX časti** (`"def": ["tmx", "/dungeons/space/hazards/..."]`) okolo vlastného jadra s kotvami; žiadna kópia vanilla máp |
| FU rozšírenie `spaceencounter`: kotvy `wrexmspace` (od threat 4,9), `fu_banditasteroid` (od 2,9), časť `fuhazard-precursor1`; FU objekty systému `letheiafleet`, `apexweaponsplatform`, `outlawmine`, … | `fu_unpacked/dungeons/space/spaceencounter/spaceencounter.dungeon.patch`, `system_objects.config.patch`, `systemworld.config.patch` | FU obsah sa nemení ani nepoužíva ako scéna (vlastné NPC); `fuhazard-precursor1` je kandidát na okolie anomálie `precursor_echo` (iba odkaz, otázka 9) |
| Vanilla téma vraku: objekty `objects/wreck/*` (`wreckcrate1`, `wreckconsole1–3`, `wreckgenerator`, `wreckturbines`, `wrecklocker`, `wreckdoor`, …), FU ich používa v biómoch | `sb_vanilla_unpacked/objects/wreck/`, `fu_unpacked/biomes/surface/metallicmoon.biome` | dekorácia vraku bez nových spritov; nové sú iba interaktívne uzly (2.3) |
| `world.setDungeonBreathable(dungeonId, bool)`, `world.setDungeonGravity(dungeonId, g)` z world skriptu | `objects/playerstation/playerstationconsole/playerstationconsole.lua:53, 129` | **dekompresia a gravitačné pulzy bez enginu**: director vypne vzduch / zmení gravitáciu pre dungeon lode; jemnejšie (po oddeleniach) až F61 |
| FU dýchanie a EVA (statusy dýchania, výbava FU) | FU | vo vákuu platí FU pravidlo hráča; nič nemeníme, iba ho využijeme |
| FU `ff_spareparts` („Spare Parts … worth extracting“, cena 5) a extrakčné laboratórium | `fu_unpacked/items/generic/crafting/ff_spareparts.item`, `objects/generic/extractionlab_recipes.config` | diely z vraku idú do existujúcej FU slučky (extrakcia), nie do novej meny |
| FU výskum: mena `fuscienceresource` (a `fuprecursorresource`, tajná) | `fu_unpacked/currencies.config.patch` | odmena za anomáliu je FU výskum (`player.addCurrency`), nie vlastný strom |
| Bounty vzor: klient `celestial.systemSpawnObject`, `world.spawnStagehand` s konfiguráciou v instancii, `player.warp(..., "deploy")` | `quests/bounty/stages.lua`, `quests/bounty/bounty.lua` | prevzaté cez `convoy-escort-b.md` (sondy S1–S3) |

### 2.2 Náš mod

| Súčasť | Čo dáva | Stav |
|---|---|---|
| `sb2_encounter` jadro (druhy `escort`, `distress`, `fleet`), `sb2_encounter_director`, `sb2_wave_core`, správy `encounter*`, zrkadlo `en/`, outbox `encounterCollect` | instancia, check-in, token, progress, výsledok, výplata | návrh B, schválený (`convoy-escort-b.md`) |
| `sb2_convoy_risk` (`compute`, `mainSource`, `roll`), `sb2_trade_flow` (`arrival_deferred`, `status = lost`) | riziko s riadkami dôvodov, strata konvoja, odložený príchod | kód (fáza A) |
| `sb2_contract_board`, `sb2_contract_config`, `sb2_contract_host`, `sb2_contract_claims` | šablóny s `trigger.type`, odovzdanie s outboxom, cenový efekt ponuky, report vplyvu | kód |
| `sb2_rep_sources`, `sb2_rep_rules`, `sb2_reputation.config:sources` | zdroje reputácie so stropmi, `party_share` | kód |
| `sb2_event_log`, `sb2_event_emit`, `sb2_event_types.config`, `cause_index` | denník s príčinami | kód |
| `sb2_gossip`, `sb2_visit_summary` | klebety a súhrn pri príchode | kód |
| `sb2_map_layers` | vrstvy mapy | kód (vrstva Nebezpečí P3) |
| `sb2_power_*` | firma, vplyv; flotila a `wrecked` | kód P0 / návrh flotily |
| `sb2_commands` (`/sb2 …`) | admin príkazy | kód |

### 2.3 Rozhodnutie: kde sa udalosť odohrá

Rovnako ako `convoy-escort-b.md` 2.3: **vlastná nepersistentná instancia zo šablóny**, vstup cez náš objekt v navigácii (cesta A) alebo priamy skok z terminálu/pultu (cesta B). Dôvody sa nemenia (izolácia, `protected`, zmazanie 10 min po vyprázdnení, rovnaké uuid = co-op v jednej instancii). Vanilla `spaceencounter` nepoužívame ako scénu, lebo engine ho spawnuje náhodne a obsahuje vlastné monštrá a kotvy.

---

## 3. Druhy udalostí

### 3.1 Prehľad

| Druh (`oe_kind`) | Scéna | Vzniká z (pomenovaná príčina) | Bez hráča | S hráčom | Okno (hodiny hosta) | Fáza |
|---|---|---|---|---|---|---|
| `wreck_convoy` Vrak konvoja | rozbitá nákladná loď, uzly nákladu, čierna skrinka | `convoy.lost` (fáza A, B `failed`) | zvyšok rozoberú iní (ak gang v území: gang +1 radový) | náklad (FU itemy), diely, čierna skrinka; zmluva „vráťte náklad“ zníži nedostatok v cieli | 3 dni | O1 |
| `wreck_battle` Bojisko | trosky dvoch lodí | aktívna vojna frakcií so sférami pri známej stanici | rozpadne sa | diely, vojnový materiál, čierna skrinka (dôkaz pre frakciu) | 3 dni | O1 |
| `wreck_fleet` Vrak lode firmy | loď firmy (`player-power.md` 9.3, `wrecked`) | `fleet.ship_lost` | firma dostane iba `salvage_pct` 10 % | +až 30 % ceny lode, záchrana časti mŕtvej posádky (návrat do poolu) | 2 dni | O4 |
| `rescue_convoy` SOS: porucha lode | nákladná loď bez pohonu, posádka, reaktor/požiar | porucha konvoja z pomenovaných zdrojov (4.3) | konvoj odtiahnutý, dorazí o 2 dni neskôr, posádka zahynie | konvoj dorazí načas (nedostatok sa zmierni skôr), posádka zachránená | do konca dňa (~18 min) | O2 |
| `rescue_outpost` SOS: posádka stanice | pomocný modul stanice (ťažobný/relé), dekompresia, požiar | dlhý nedostatok paliva/liekov alebo blokáda pri stanici | stanica stratí modul: cenový event +15 % na kategóriu na 3 dni, vplyv vlastníka −0,01 | modul ostane, posádka zachránená, vplyv +0,005 | 2 dni | O2 |
| `anomaly` Anomália (zákazka) | anomália s podtypom (3.4) | miesto vážené nebezpečenstvom a pohraničím; **zákazku** vypíše frakcia stanice v okolí | podtyp pôsobí ďalej (iónová búrka zvyšuje riziko konvojov) | zmapovanie: výskum FU, odmena zákazky, reputácia, efekt podtypu sa zmierni | 4 dni | O3 |

`distress` (SOS konvoja **pod útokom**) ostáva v `convoy-escort-b.md` (boj s vlnami). `rescue_convoy` je **porucha bez útočníka** (nebezpečenstvo namiesto nepriateľov). Jeden konvoj má najviac jednu udalosť: `distress` má prednosť a `rescue_convoy` sa nevytvorí (4.6).

### 3.2 Vraky (`wreck_*`)

- **Obsah** sa určí pri vzniku a ďalej sa iba zmenšuje: `nodes_total` uzlov nákladu a dielov + 1 čierna skrinka.
- **Náklad** (`wreck_convoy`): hodnota `cargo_value × cargo_survival (0,4)`, rozdelená na uzly po itemoch nákladu konvoja (tie isté FU itemy, ktoré konvoj viezol; `sb2_trade_flow` ich pozná z `items`). Uzol = jeden stack.
- **Diely**: 2–3 uzly z tabuľky `salvage_parts` podľa FU tieru systému (`ff_spareparts` vždy, vyšší tier pridá FU komponenty zo zoznamu v configu, validované pri init cez `root.itemConfig`).
- **Rozpad**: v každom dennom kroku sa `decay_per_day` (0,34) zvyšných uzlov stratí (deterministicky, poradie zo seedu). Karta: „zostáva 6/9 uzlov, zajtra ~4“.
- **Čierna skrinka** (3.5): vždy, ak vrak vznikol z pomenovanej príčiny.

### 3.3 SOS (`rescue_*`)

- **Preživší** `N0` (3–8 podľa triedy lode/modulu) klesá s časom od vzniku (6.2). Karta ukazuje aktuálny odhad a odhad o 10 min.
- **Nebezpečenstvá** scény sú zo scenára (7.2): `rescue_convoy` = reaktor + požiar, `rescue_outpost` = dekompresia + požiar. Časovač nebezpečenstva beží až od prvého check-inu (hráč nevidí, ako horí loď, ku ktorej ešte neletí; vidí iba úbytok preživších).
- **Zranení**: podiel `injured_share` (0,3) preživších potrebuje 1 medicínsky item z configu (`bandage`, `medkit`, FU obväzy; validované). Spotreba je skutočná (`player.consumeItem`), takže SOS vytvára malý dopyt po medicíne. Bez itemu sa zranený dá evakuovať až po `injured_wait_seconds` (20) ošetrovania na mieste (pomalšie, nie zablokované).

### 3.4 Anomálie (`anomaly`, podtypy)

| Podtyp | Pôsobenie na galaxiu, kým trvá | Scéna | Efekt zmapovania | Fáza |
|---|---|---|---|---|
| `ion_storm` Iónová búrka | nový zdroj rizika `anomaly` v `sb2_convoy_risk` pre konvoje so zdrojom/cieľom v systéme: p 0,08; aj zdroj poruchy (4.3) | 3 senzory, elektrické výboje (vanilla projektily bez poškodenia dlaždíc), drony | riziko × 0,5 („trasy zmapované“) do konca anomálie | O3 |
| `gravity_rift` Gravitačná trhlina | žiadne | 3 senzory, gravitačné pulzy (`setDungeonGravity` 0 ↔ 80 každých 20 s), trosky | výskum × 1,5 | O3 |
| `precursor_echo` Ozvena prekurzorov | žiadne | 4 senzory, vanilla vesmírne monštrá vyššieho pásma, okolie `fuhazard-precursor1` (otázka 9) | výskum + malé `fuprecursorresource` (iba ak ho hráč už má, FU `sail_secret`) | O3 |
| `rich_field` Bohaté pole | žiadne | asteroid s rudou, **nechránené dlaždice** v časti scény | ruda vyťažená hráčom (normálny predaj = ponuka na trhu); bez zákazky | O4 (otázka 10) |

Zákazka na anomáliu je nový `kind = anomaly_survey` na nástenke zmlúv (`delivery-contracts.md` 4.1): vydavateľ je frakcia s najvyšším vplyvom na najbližšej známej stanici (neutrálna stanica = bez reputácie, iba pixely). Anomália existuje aj bez zákazky (efekt podtypu), zákazka iba platí za zmapovanie.

### 3.5 Čierna skrinka

Item `sb2_oe_blackbox` (vanilla štýl, `questitem`-like, nepredajný u obchodníka, `parameters = { oe_id, owner, cause_kind, cause_ref }`). Odovzdá sa v paneli zmlúv (okno obchodníka alebo záložka terminálu) na **ľubovoľnej stanici vlastníka** (frakcia konvoja / strany vojny), do `blackbox_valid_days` (10).

| Príčina vraku | Čo skrinka odkryje |
|---|---|
| gang (hlavný zdroj straty `gang`) | 1 fakt do spisu gangu (preferovaný `lt_loc`, inak poradie `gang-networks.md` 4.2) + 1 bod fámy |
| vojna / blokáda | záznam denníka `orbital.blackbox` s menom útočníka; reputácia vlastníka +; `bounty-integration.md`: ak beží blokáda útočníka, ponuka `blockade_captain` dostane prioritu (iba poradie, nie nová ponuka) |
| porucha (palivo, búrka) | denník s príčinou; žiadny intel, iba odmena |
| firma (`wreck_fleet`) | hlásenie „posledné záznamy Lyry“ (príčina a útočník), +1 skúsenosť ostatným lodiam rozkazu |

Odmena: pixely `blackbox_px` (150 × tier, strop 900) + reputácia vlastníka `blackbox` (+15). Jedna skrinka na udalosť (dedupe `oe_id`).

---

## 4. Vznik udalostí (denný krok, lenivo, deterministicky)

### 4.1 Kde v dennom kroku

`sb2_economy_day.universeDay`, deň `d`, **po** vyhodnotení konvojov (straty, príchody), krokoch FIS a gangov a **pred** výberom zmlúv (aby zmluvy `wreck_return` a `anomaly_survey` vznikli v tom istom kroku). Volá `sb2_orbital_rules.dayStep(state, ctx, d)` a vráti nové udalosti, zmeny (rozpad, úbytok preživších, expirácie) a drafty denníka. Nič sa nepočíta mimo denného kroku okrem správ.

### 4.2 Kandidáti a iba známa galaxia

Udalosť môže vzniknúť iba v systéme zo `known_stations` (a ich susedstva podľa `neighbour_distance`, ako gangy, `gang-networks.md` 3.3). Galaxia, kam skupinka nikdy nepriletela, nemá udalosti (lenivé pravidlo, nulová cena).

### 4.3 Spúšťače

| Druh | Spúšťač (deterministický) | Pravdepodobnosť / pravidlo | Seed |
|---|---|---|---|
| `wreck_convoy` | konvoj `lost` v dni `d` | `p_wreck` 0,6 (zvyšok: „rozpadol sa“, iba záznam); systém = miesto straty (`mainSource.at` ako `convoy-escort-b.md` 4.3) | `("oe_wreck", convoy_id)` |
| `wreck_battle` | vojna A–B aktívna ≥ 2 dni, známa stanica so sférou A alebo B v pohraničí (sused s inou sférou) | 0,10 / deň / vojna, najviac 1 otvorený na vojnu | `("oe_battle", war_key, d)` |
| `wreck_fleet` | `fleet.ship_lost` v dni `d` | 1,0 | – |
| `rescue_convoy` | konvoj s `arrive_day = d + 1`, ktorý **neprepadol** hodom fázy A, nemá `distress`/`escort` stretnutie ani rozkaz Eskorta | `p_disabled = min(0,25, Σ zdroje)`, zdroje nižšie; `base = 0` | `("oe_disabled", convoy_id)` |
| `rescue_outpost` | stanica s availability `fuel` alebo `medicine` ≤ 0,35 posledné 2 dni, alebo blokáda stanice ≥ 2 dni | 0,15 / deň / stanica | `("oe_outpost", station_id, d)` |
| `anomaly` | každý známy systém | `0,02 × (1 + danger)` / deň, `danger` = podiel gangového územia + vojnovej sféry + (1 − max vplyv) v systéme, 0..1 (+ voliteľný násobok pomenovaného sektora, otázka 12) | `("oe_anomaly", system_key, d)` |

**Zdroje poruchy `p_disabled`** (každý je riadok dôvodu na karte konvoja, nový stĺpec „porucha“ v `sb2_convoy_view`):

| Zdroj | p | Dôvod (i18n) |
|---|---|---|
| nedostatok paliva v zdroji (availability `fuel` < 0,5) | `0,06 × (1 − avail / 0,5)` | „nedostatok paliva v Kepler (+4 %)“ |
| trasa v sfére vojny | 0,04 | „poškodenie z bojov Apex–Floran“ |
| gangové územie na trase | `0,05 × sila` | „Steel Snakes: zásah a útek“ |
| iónová búrka v zdroji/cieli | 0,05 | „iónová búrka pri Fenrir“ |

Porucha nemení rozdelenie strát fázy A: hod poruchy je samostatný, iba pre konvoje, ktoré by dorazili, a jej následok bez pomoci je **oneskorenie**, nie strata.

### 4.4 Stropy a cooldowny

| Limit | Default | Prečo |
|---|---|---|
| `max_new_per_day` | 2 (najviac 1 `rescue_*`) | skupinka nemá byť zavalená |
| `max_open` | `wreck` 3, `rescue` 2, `anomaly` 2 | čitateľný zoznam |
| `per_system_open` | 1 | jeden signál na systém |
| `system_cooldown_days` | 3 po uzavretí | žiadne farmenie jedného systému |
| poradie pri prekročení | priority druhu (`rescue` 30, `wreck_fleet` 25, `wreck_convoy` 20, `wreck_battle` 10, `anomaly` 5), potom id | urgentné pred ambientnými; preskočený kandidát = záznam `orbital.skipped` iba v diagnostike, nie v denníku |

### 4.5 Catch-up

Pri catch-upe po neaktivite (`system.catchup_skipped`) sa `rescue_*` nevytvárajú (nikto nemohol pomôcť; porucha sa vyhodnotí ako bez pomoci: oneskorenie). Vraky z catch-up strát vzniknú iba ak im ostáva ≥ 1 deň okna (rozpad sa aplikuje za preskočené dni). Anomálie sa v catch-upe nevytvárajú.

### 4.6 Konflikty s inými udalosťami

| Situácia | Pravidlo |
|---|---|
| Konvoj má `distress` (útok) | porucha sa nehádže |
| `rescue_convoy` zlyhá alebo vyprší | konvoj neprepadne, dorazí o `disabled_delay_days` (2) neskôr cez `arrival_deferred`; **žiadny vrak** (loď odtiahli) |
| `distress` alebo eskorta `failed` | strata konvoja → kandidát `wreck_convoy` (rovnaký spúšťač ako fáza A) |
| Stanica zanikne | otvorené `rescue_outpost` sa zruší `cancelled`, vrak ostáva (je v systéme) |
| Vojna skončí mierom | `wreck_battle` ostáva do konca okna (trosky nezmiznú mierom) |

---

## 5. Ako sa hráč dozvie

| Kanál | Čo | Komu |
|---|---|---|
| **Rádio** (`player.radioMessage`, portrét kapitána/technika z rasy vlastníka) | `rescue_*`: „SOS! Apexská nákladná loď Kepler-7 bez pohonu, reaktor nestabilný, 6 ľudí na palube. Signál v systéme Kepler.“ · `wreck_*`: iba ak loď hráča je v systéme alebo susednom („Zachytený maják vraku…“) · `anomaly`: iba pri vstupe do systému | do `notify_distance` (4 pre SOS, 1 pre vraky a anomálie), strop 1 správa / 60 s / hráč (zlučovanie ako `player-power.md` 12.5); klient rozhoduje zo zrkadla `oe/` a polohy lode |
| **Deník** | `orbital.*` typy (11.6) s príčinou (`convoy.lost`, `market.shortage`, `faction.war_declared`, …) | všetci |
| **Terminál `sb2_market`, záložka Hlásenia → podzáložka „Signály“** a **pult firmy** | karta udalosti (5.1) s tlačidlom **Pripojiť sa** (cesta B, ak je hráč na stanici v systéme) a odpočtom | všetci |
| **Nástenka zmlúv** (okno obchodníka F15 + záložka Zmluvy) | `anomaly_survey` (zákazka), `wreck_return` (vrátenie nákladu, 8.2), odovzdanie čiernej skrinky | všetci |
| **Navigácia systému** | objekt `sb2_oe_wreck` / `sb2_oe_sos` / `sb2_oe_anomaly` s menom a popisom, spawnutý klientom pri vstupe do systému (vzor `convoy-escort-b.md` 4.2 A) | kto má loď v systéme |
| **Mapa galaxie** (vrstva Nebezpečí, `galaxy-map.md` P3) | ikona SOS / vraku / anomálie na systéme, tooltip = prvé 2 riadky karty | všetci, ak vrstva existuje; bez nej nič |
| **Klebety a súhrn pri príchode** | `orbital.rescued`, `orbital.salvaged`, `orbital.lost_crew` ako kandidáti (`station-gossip.md` 4.4, 6) | – |
| **Almanach** (`galactic-almanac.md`) | riadok „porucha konvoja hrozí (7 %)“ pri predpovedi príchodu; anomália `ion_storm` v riziku trás | – |

### 5.1 Karty (terminál, pult)

```
SOS  Apexská nákladná loď Kepler-7 · palivo ×220 → Fenrir Hub                 okno 16:20
Príčina: porucha pohonu · nedostatok paliva v Kepler (dostupnosť 18 %)
Na palube: 6 ľudí (2 zranení: treba obväz/medkit) · o 10 min ~4
Bez pomoci: loď odtiahnu, palivo na Fenrir dorazí o 2 dni neskôr (dnes +22 %) · posádka zahynie
S vami: reaktor ~5:00 po príchode (kratší, čím neskôr) · požiar sa šíri
Ak zachránite: konvoj dorazí zajtra, palivo −14 % · Apexovia +5 za človeka (max +30) · 60 px × tier za človeka
Kde: systém Kepler (signál v navigácii) · beam na palubu, mech vonku nepotrebný
[Pripojiť sa]  (ste v systéme Ares: leťte do Kepler)
```

```
VRAK  Apexský konvoj (ruda) · systém Kepler                                    zostáva 2 d 10 h
Príčina: prepad Steel Snakes, deň 148 (denník #8812)
Obsah: 6/9 uzlov (ruda ~1 900 px, diely), čierna skrinka · zajtra ~4 uzly
Nestabilita: 10:00 pobytu spolu (všetky návštevy)
Ak nikto: Steel Snakes si vezmú zvyšok (+1 radový)
Zmluva: Fenrir Hub vykúpi rudu z vraku +25 % nad trhom (zníži nedostatok rudy)
Čierna skrinka: odovzdať Apexom → 1 fakt o Steel Snakes, 450 px, Apexovia +15
[Pripojiť sa]
```

```
ANOMÁLIA  Iónová búrka · systém Fenrir                                         zostáva 3 d 2 h
Pôsobí: riziko konvojov Fenrir +8 % (3 trasy) · porucha +5 %
Zákazka Apexov: zmapovať 3 senzormi · 1 200 px · Apexovia +25 · výskum 60
Po zmapovaní: riziko trás ×0,5 do konca búrky
Scéna: výboje, drony (pásmo 4), 8:00 pobytu
[Pripojiť sa]
```

Nesplnená podmienka má na tlačidle dôvod (`encounter.error.*` z B: `wrong_system`, `too_late`, `finished`, `disabled`).

---

## 6. Časový model

### 6.1 Dva časy

| Čas | Meria | Hráč vidí |
|---|---|---|
| **Okno udalosti** (hodiny hosta, odohraný čas; deň = `tick_realtime_seconds`) | od vzniku po `due_clock` (krok, v ktorom sa udalosť uzavrie) | „okno 16:20“ / „zostáva 2 d 10 h“ |
| **Čas scény** (sekundy v instancii) | časovače nebezpečenstiev a rozpočet pobytu | HUD: „reaktor 4:12 · požiar 3 · vzduch OK · zachránení 2/6“ |

Pravidlo z `convoy-escort-b.md` 3.3 platí: `join_close_clock = due_clock − (max_scene_seconds + rejoin_grace + safety)`; validácia configu ho vynúti, takže výsledok vždy príde pred krokom, ktorý udalosť uzavrie.

### 6.2 Úbytok v okne (neskorší príchod = horší stav)

```
f            = (clock_checkin − created_clock) / (due_clock − created_clock)        -- 0..1, prvý check-in
survivors    = max(min_survivors (1), ceil(N0 × (1 − survivor_decay (0,6) × f)))      -- rescue_*
hazard_timer = base_timer × (1 − timer_decay (0,4) × f)                               -- rescue_*: reaktor, vzduch
nodes        = denný rozpad 3.2                                                        -- wreck_*
```

Karta počíta tie isté vzorce pre „teraz“ a „o 10 min“. Žiadne skryté číslo.

### 6.3 Rozpočet pobytu (proti resetu odchodom)

Každá scéna má `scene_budget_seconds` (vrak 600, SOS 480, anomália 480). Spotrebúva sa, kým je v instancii aspoň jeden hráč (director hlási v progresse, host sčíta). Po vyčerpaní: vrak sa rozpadne / loď sa stratí / anomália sa uzavrie a scéna končí výsledkom s tým, čo je hotové. Odchod a návrat časovač **nezastaví ani neresetuje**; časovače nebezpečenstiev pokračujú zo stavu v progresse.

### 6.4 Okná (default)

| Druh | Okno | `due` | Scéna |
|---|---|---|---|
| `rescue_convoy` | zvyšok dňa vzniku (~18 min na rozhodnutie a prílet, ako `distress`) | krok `arrive_day` | 480 s |
| `rescue_outpost` | 2 dni | krok `d + 2` | 480 s |
| `wreck_*` | 3 dni (`wreck_fleet` 2) | krok `d + 3` | 600 s celkom |
| `anomaly` | 4 dni | krok `d + 4` | 480 s celkom |

---

## 7. Scéna: režim úloh a nebezpečenstiev

### 7.1 Rozšírenie jadra stretnutí

`sb2_encounter.config:kinds` dostane štyri nové druhy s `"mode": "hazard"` (`rescue`, `salvage`, `anomaly`, voliteľne `salvage_contested`). Director `sb2_encounter_director` podľa `spec.mode` načíta buď `sb2_wave_core` (B), alebo nový čistý modul **`sb2_hazard_core`**; obe môžu bežať naraz (vrak s gangovými zberačmi, O4: malý rozpočet vĺn podľa sily gangu). Check-in, token, progress, výsledok, grace, `abandoned`, outbox a zrkadlo `en/` ostávajú z B bez zmeny; pribudnú iba polia v `spec`, `progress` a `result` (11.4).

Záznam stretnutia vzniká **lenivo** pri prvom `encounterJoin`/`encounterCheckin` udalosti (odkaz `ref.oe_id`), takže otvorené orbitálne udalosti nespotrebúvajú `max_open` stretnutí. `uuid` instancie = `sb2_prng.hash(world_seed, "orbital", oe_id)` (32 hex), známe od vzniku udalosti, aby klient mohol spawnúť objekt v navigácii.

### 7.2 Scenáre (`sb2_orbital.config:scenarios`)

| Scenár | Šablóna (instance / dungeon) | Nebezpečenstvá | Úlohy | Výhra |
|---|---|---|---|---|
| `freighter_disabled` | `sb2_oe_freighter` | `reactor`, `fire` | evakuovať preživších, stabilizovať reaktor (3 ventily) | aspoň 1 evakuovaný a reaktor stabilný alebo všetci evakuovaní |
| `outpost_failing` | `sb2_oe_outpost` | `breach` (dekompresia), `fire` | evakuovať, zalepiť trhliny | ≥ 50 % preživších evakuovaných |
| `derelict` | `sb2_oe_derelict` (+ vanilla `hazard-wreckage*` okolo) | `instability` (rozpočet), voliteľne `breach` | rezať uzly, vziať čiernu skrinku | – (výsledok = čo sa vyrezalo) |
| `battlefield` | `sb2_oe_battlefield` (2 trupy) | `instability`, míny (vanilla `spinemine`) | rezať uzly, 2 čierne skrinky (jedna platí) | – |
| `anomaly_*` | `sb2_oe_anomaly` (podtypová časť dungeonu so `chance` podľa podtypu) | `ion_discharge` / `gravity_pulse` / monštrá | senzory (3–4) | ≥ 2/3 senzorov |

Všetky šablóny: `gravity 0`, `airless` vonku, loď/modul vnútri `gravity 80`, `breathable`, `protected` (ako `sb2_enc_convoy`), `tempWorldDeleteTime 600000`, `disableDeathDrops true`, `spawningEnabled false`. Dungeony z vanilla dlaždíc a `objects/wreck/*`; nové sú iba interaktívne objekty 7.4.

### 7.3 Nebezpečenstvá (`sb2_hazard_core`, čistý modul)

| Nebezpečenstvo | Mechanika | Protiakcia | Následok zlyhania |
|---|---|---|---|
| `reactor` | odpočet `hazard_timer` (6.2) | 3 ventily `sb2_oe_valve`, každý držať 3 s (7.4) | pri 0: 10 s varovanie, potom evakuácia (7.5) a koniec scény; neevakuovaní preživší stratení |
| `fire` | ohne `sb2_oe_fire` na kotvách `sb2_oe_fire_*`; každých `fire_spread_seconds` (25) sa šíri na 1 susednú kotvu (susedstvo = vzdialenosť ≤ 12 dlaždíc, výber zo seedu); `touchDamage` ohňa (vanilla `fire`) | hasenie: držať pri ohni 2 s | oheň v miestnosti preživšieho 20 s → preživší stratený; strop `fire_max` 8 |
| `breach` | pri `breach_at` (polovica časovača) `world.setDungeonBreathable(id_lode, false)`; 2–4 trhliny `sb2_oe_breach` | zalepiť každú (4 s); po poslednej sa vzduch vráti | preživší vo vákuu: −1 za `airless_loss_seconds` (30); hráčov chráni FU dýchanie/EVA (FU pravidlo) |
| `instability` | rozpočet pobytu 6.3; pri 25 % zostávajúceho otrasy (kamera/zvuk, vanilla) | žiadna, iba čas | koniec scény, zvyšné uzly stratené |
| `ion_discharge` | každých 15 s výboj na náhodnej kotve (vanilla elektrický projektil bez poškodenia dlaždíc), drony | – | iba poškodenie hráča |
| `gravity_pulse` | `world.setDungeonGravity` 0 ↔ 80 pre jadro scény každých 20 s, ohlásené 3 s vopred | – | pád / let, iba poškodenie hráča |

Rozpočet monštier (anomálie, voliteľné drony): vanilla vesmírne monštrá a skupiny z `dungeons/space/hazards/monstergroups/` podľa `world.threatLevel()` instancie, `dropPools` prázdne.

### 7.4 Interaktívne objekty (spoločný skript `sb2_oe_object.lua`)

| Objekt | Interakcia | Výsledok |
|---|---|---|
| `sb2_oe_survivor` (NPC typ `friendly`, rasa vlastníka) | interakcia 2 s (zranený: spotrebuje 1 medicínsky item, inak 20 s ošetrovania) | beamout efekt, „evakuovaný“, započítaný |
| `sb2_oe_valve` | držať 3 s v dosahu 3 dlaždíc | ventil zatvorený |
| `sb2_oe_fire` | držať 2 s v dosahu 3 | oheň zhasne |
| `sb2_oe_breach` | držať 4 s | trhlina zalepená |
| `sb2_oe_node` (uzol nákladu / dielov) | **držať 6 s s Matter Manipulatorom v ruke** (`world.entityHandItem`, typ `beamminingtool`; sonda O-S4) | `world.spawnItem` stacku uzla pri objekte, uzol prázdny |
| `sb2_oe_blackbox` | interakcia 3 s | item `sb2_oe_blackbox` s parametrami |
| `sb2_oe_sensor_spot` | držať 5 s | senzor nasadený |

„Držať“ = hráč interaguje a ostane v dosahu; objekt kontroluje polohu 1×/s (`scriptDelta` 60) a pošle stav directoru. Bez F63 je ukazovateľ priebehu v HUD (`sb2_encounter_hud`, riadok „Rezanie 4/6 s“), nie nad objektom.

### 7.5 Evakuácia

Pri meltdown/rozpade director pošle každému hráčovi v instancii `sb2.oe.evac { reason }`; player skript (`sb2_encounter_client`) zavolá `player.warp("OwnShip")`. Hráč bez odpovede do 10 s dostane poškodenie z výbuchu (vanilla projektil), respawn je vanilla. Spoľahlivejšie serverové riešenie je F62.

### 7.6 Ochrana scény

Uzly a preživší sú konečné; stav (vyrezané uzly, evakuovaní, zhasnuté ohne, ventily, senzory, zvyšok časovačov) je v `progress` u hosta. Nová instancia po zmazaní (10 min) postaví scénu zo `spec + progress`: hotové sa nespawne znova.

---

## 8. Výsledok, odmeny a následky

### 8.1 Tabuľka

| Druh | Výsledok | Ekonomika | Frakcia / FIS | Gang / firma | Hráč |
|---|---|---|---|---|---|
| `rescue_convoy` | `saved` (reaktor stabilný alebo všetci evakuovaní) | konvoj dorazí **v pôvodný deň** (`arrival_deferred` sa nezapíše), príchod zníži cenu v cieli ako bežne | reputácia `orbital_rescue` +5 / evakuovaného (strop 30 na udalosť, denný 40); FIS vlastník +0,003 v cieli | člen firmy: vplyv `power.src.rescue` +0,005 v cieli | `60 × tier` px / evakuovaného každému účastníkovi (strop 1 500) |
| | `failed` / `expired` | konvoj dorazí o 2 dni neskôr (dôvod „porucha, odtiahnutý“); posádka mínus neevakuovaní | bez postihu (dobrovoľník) | – | za evakuovaných aj pri `failed` (čiastočná záchrana sa platí) |
| `rescue_outpost` | `saved` (≥ 50 %) | žiadny cenový event | rep +5 / os.; FIS +0,005 | ako vyššie | ako vyššie |
| | `failed` / `expired` | regional event `outpost_lost` +15 % na kategóriu modulu (palivo / ruda / medicína podľa špecializácie stanice), 3 dni, dôvod „stratený modul stanice“ | FIS vlastník −0,01 na stanici | – | za evakuovaných |
| `wreck_convoy` | vždy `salvaged` s mierou `nodes_cut / nodes_at_start` | korisť sú skutočné FU itemy; ich predaj je bežný predaj (hráčsky tlak). **Zmluva `wreck_return`** (8.2) zníži cenu v cieli konvoja ako dodávka | zmluva: reputácia vydavateľa podľa šablóny; čierna skrinka 3.5 | nevyrezané pri `expired` a gang v území: `ranks +1` gangu (external, strop 1 / gang / 3 dni) | itemy, skrinka |
| `wreck_battle` | ako vyššie | diely + vojnový materiál (FU munícia/komponenty zo zoznamu) | skrinka: reputácia strany, ktorej loď to bola | – | itemy |
| `wreck_fleet` | ako vyššie | – | – | firma: +`salvage_bonus_pct` (až 20 % ceny lode podľa miery) do pokladnice cez `ledger` riadok `salvage`; zachránení členovia posádky (úloha „kapsuly“) sa vrátia do poolu stanice (`player-power.md` 9.4) | skrinka |
| `anomaly` | `surveyed` (≥ 2/3 senzorov) | `ion_storm`: riziko × 0,5 do konca | zákazka: reputácia `anomaly_survey` vydavateľa (+25), FIS +0,003 | – | výskum `fuscienceresource` (`30 + 10 × tier`, `gravity_rift` × 1,5), pixely zákazky |
| | `failed` / `expired` | podtyp pôsobí ďalej do konca okna | – | – | čiastočný výskum za každý senzor (1/3) |

Účastník a jeho podiel: pravidlo `convoy-escort-b.md` 7.2 (check-in pred poslednou tretinou rozpočtu scény a ≥ 60 s prítomnosti). Pixely idú outboxom `encounterCollect`; FU itemy sú fyzická korisť v instancii; výskum `player.addCurrency` cez outbox (záznam `kind = currency`).

### 8.2 Zmluva `wreck_return` (nová šablóna nástenky)

Nový `trigger.type = "wreck"` v `sb2_contracts.config` (rozšírenie `delivery-contracts.md` 3.3):

```json
"wreck_return": { "enabled": true, "priority": 40, "trigger": { "type": "wreck", "kinds": ["wreck_convoy"] },
                  "premium": 0.25, "quantity_from": "wreck_cargo", "duration_days_after_wreck": 2,
                  "issuer": "convoy_owner", "station": "convoy_dest", "influence_issuer": 0.004 }
```

- Vypíše sa v tom istom kroku ako vrak, na **cieľovej stanici konvoja**, vydavateľ = vlastník konvoja, item = hlavný item nákladu, množstvo = jeho kusy vo vraku.
- Odovzdanie, odmena (`unit_reward = trh × 1,25`, zmrazená), cenový efekt ponuky (`contract_supply`, znižuje cenu a teda zmierňuje nedostatok) a report vplyvu sú **existujúca** mechanika zmlúv. Nič nové v ceste odovzdania.
- Odovzdať sa dá aj tovar odinakiaľ (zmluva je otvorená ponuka, `delivery-contracts.md` 6); vrak je iba lacný zdroj.
- Hráč môže korisť predať aj inde (legálna záchrana, bez postihu); karta ukazuje obe ceny.

### 8.3 Denník a reťaze

Príklad reťaze, ktorú kronika zloží bez ďalšej práce (príčiny cez `cause_index`):

```
#8790 faction.war_declared Apex–Floran
#8801 market.shortage Kepler · palivo                   (c: 8790)
#8805 orbital.sos Kepler-7 porucha, 6 ľudí              (c: 8801)
#8811 orbital.rescued Gamma, Miro · 5/6 · konvoj načas  (c: 8805)
#8815 market.price_shock Fenrir · palivo −14 %           (c: 8811)
```

---

## 9. Ochrana proti zneužitiu

| Zneužitie | Ochrana |
|---|---|
| Opakovaný vstup a farmenie uzlov | uzly konečné, stav u hosta, nová instancia ich nespawne; jedno `oe_id` = jedno uuid |
| Reset časovača odchodom | rozpočet pobytu 6.3 sa sčítava; časovače pokračujú z progressu |
| Úmyselná strata konvoja kvôli vraku | vrak má 40 % hodnoty nákladu, `p_wreck` 0,6, a strata stojí reputáciu (eskorta) alebo vzniká iba z organického hodu |
| Čakanie na poruchu namiesto obchodu | porucha iba z pomenovaných zdrojov, strop 1 SOS denne, odmena za osobu s horným stropom |
| Kúpa medicíny na tej istej stanici kvôli zraneným | je to zamýšľaný dopyt, normálny obchod s hráčskym tlakom |
| Dvojité odovzdanie čiernej skrinky | dedupe `oe_id` na hoste; item sa skonzumuje pred správou (outbox vzor zmlúv) |
| Kopírovanie itemu skrinky (co-op, chyba enginu) | host prijme prvú, ďalšie `duplicate` bez odmeny |
| Falošný výsledok directora | token a kontrola tvaru (evakuovaní ≤ `survivors`, uzly ⊆ spec), trust-based co-op |
| Spam anomálií cez prieskum nových systémov | anomália iba v známych systémoch so stropom 2 otvorené, `system_cooldown_days` |

---

## 10. Co-op

- Jedna udalosť = jedna instancia pre celú skupinku (rovnaké uuid z cesty A aj B).
- **Korisť zo uzlov** padne pri uzle; zoberie ju ktokoľvek (trust-based, ako bežná korisť v Starbounde). Karta to hovorí („korisť padá pri uzle, delte sa“).
- **Pixely a výskum**: každý účastník (8.1). Reputácia osobná + `party_share` (25 %) ostatným (`faction-reputation.md` 5.1).
- **Úlohy sa delia prirodzene**: jeden hasí, druhý evakuuje, tretí reže; nebezpečenstvá sa so skupinou neškálujú, iba drony/monštrá (`coop_scale` z B) a počet ohňov (`fire_max + 1 / hráč`, max 12).
- Neskorý hráč: vstúpi kedykoľvek pred `join_close`; po vyčerpaní 2/3 rozpočtu nie je účastník.
- Jazyk mena objektu v navigácii: známe obmedzenie z `convoy-escort-b.md` otázka 15.

---

## 11. Dátové štruktúry

### 11.1 Config `mod/configs/sb2_orbital.config` (schema 1)

```json
{
  "schema_version": 1,
  "enabled": true,
  "kinds": {
    "wreck_convoy":   { "enabled": true, "priority": 20, "scenario": "derelict",           "window_days": 3, "p_spawn": 0.6, "cargo_survival": 0.4, "decay_per_day": 0.34, "blackbox": true },
    "wreck_battle":   { "enabled": true, "priority": 10, "scenario": "battlefield",        "window_days": 3, "p_per_day": 0.10, "min_war_days": 2, "blackbox": true },
    "wreck_fleet":    { "enabled": false, "priority": 25, "scenario": "derelict",          "window_days": 2, "salvage_bonus_pct": 0.20 },
    "rescue_convoy":  { "enabled": true, "priority": 30, "scenario": "freighter_disabled", "window": "until_arrive_day", "p_max": 0.25, "delay_days": 2, "survivors": [4, 8] },
    "rescue_outpost": { "enabled": true, "priority": 30, "scenario": "outpost_failing",    "window_days": 2, "p_per_day": 0.15, "max_availability": 0.35, "min_days": 2, "survivors": [3, 6],
                        "fail_event": { "magnitude": 0.15, "days": 3, "influence": -0.01 } },
    "anomaly":        { "enabled": true, "priority": 5, "window_days": 4, "p_base": 0.10,
                        "subtypes": { "ion_storm": { "weight": 3, "scenario": "anomaly_ion", "risk_p": 0.08, "disabled_p": 0.05, "survey_mult": 0.5 },
                                      "gravity_rift": { "weight": 2, "scenario": "anomaly_gravity", "research_mult": 1.5 },
                                      "precursor_echo": { "weight": 1, "scenario": "anomaly_precursor", "min_tier": 4 } } }
  },
  "disabled_sources": { "fuel_shortage": { "p": 0.06, "below": 0.5 }, "war": { "p": 0.04 }, "gang": { "p_per_strength": 0.05 }, "anomaly": { "p": 0.05 } },
  "limits": { "max_new_per_day": 2, "max_new_rescue_per_day": 1,
              "max_open": { "wreck": 3, "rescue": 2, "anomaly": 2 }, "per_system_open": 1, "system_cooldown_days": 3,
              "keep_closed": 12, "state_max_bytes": 16384 },
  "decay": { "survivor_decay": 0.6, "timer_decay": 0.4, "min_survivors": 1 },
  "scene": { "budget_seconds": { "rescue": 480, "salvage": 600, "anomaly": 480 }, "rejoin_grace_seconds": 180, "safety_seconds": 30,
             "participant_budget_share": 0.67, "min_presence_seconds": 60 },
  "hazards": {
    "reactor": { "base_timer": 300, "valves": 3, "hold_seconds": 3, "meltdown_warning": 10 },
    "fire":    { "spread_seconds": 25, "adjacency_tiles": 12, "hold_seconds": 2, "room_loss_seconds": 20, "max": 8, "per_player": 1, "max_total": 12 },
    "breach":  { "at_fraction": 0.5, "count": [2, 4], "hold_seconds": 4, "airless_loss_seconds": 30 },
    "ion_discharge": { "interval": 15 }, "gravity_pulse": { "interval": 20, "warn": 3, "low": 0, "high": 80 }
  },
  "survivors": { "injured_share": 0.3, "injured_wait_seconds": 20, "hold_seconds": 2,
                 "medical_items": ["bandage", "medkit", "nanowrap"] },
  "salvage": { "nodes": [4, 9], "hold_seconds": 6, "require_tool_type": "beamminingtool",
               "parts_by_tier": { "1": ["ff_spareparts"], "4": ["ff_spareparts", "…FU komponent…"] }, "war_material_by_tier": { } },
  "blackbox": { "valid_days": 10, "px_per_tier": 150, "px_max": 900 },
  "rewards": { "rescue_px_per_tier": 60, "rescue_px_max": 1500, "research_base": 30, "research_per_tier": 10, "partial_research": true },
  "gang": { "unsalvaged_ranks": 1, "ranks_cooldown_days": 3 },
  "notify": { "sos_distance": 4, "wreck_distance": 1, "radio_min_interval": 60 }
}
```

Validácia pri init (chyba s názvom poľa, vzor `sb2_encounter_config`): `schema_version 1`, `scenario` existuje v `scenarios` a jeho šablóna v `sb2_encounter.config:templates`, pravdepodobnosti v 0..1, `survivors[0] ≤ survivors[1]`, **okno a rozpočet scény spĺňajú 6.1** pre každý druh, itemy v `medical_items`, `parts_by_tier` a `war_material_by_tier` existujú (`root.itemConfig`; chýbajúci item = warn raz a vypustí sa, prázdny zoznam = chyba), podtyp anomálie má scenár. Chyba = orbitálne udalosti vypnuté (záložka Signály: „nedostupné: chyba configu, pozri log“), zvyšok modu beží. Extension mod pridá druh, podtyp, scenár alebo tabuľku patchom `add`.

`scenarios` (v tom istom configu): `{ "<id>": { "template": "<encounter template>", "mode": "hazard", "hazards": [...], "objectives": { "evacuate": true, "valves": 3, "sensors": 3, "nodes": true, "blackbox": 1 }, "win": "<pravidlo z 7.2>", "drones": { "enabled": false, "budget": 0 } } }`.

### 11.2 Universe stav `sb2_orbital_state` (schema 1, mod storage, samostatný kľúč)

```json
{
  "schema_version": 1,
  "seq": 57,
  "events": {
    "oe_57": {
      "kind": "rescue_convoy", "subtype": null, "scenario": "freighter_disabled",
      "system_key": "system_120_455_7", "station_id": "kepler_02", "owner": "apex",
      "cause": { "t": "disabled", "sources": [ ["fuel_shortage", 0.042], ["war", 0.04] ], "ref": "cv_1207", "n": 8801 },
      "uuid": "7ac1…(32 hex)", "tier": 4,
      "created_day": 149, "created_clock": 268800.0, "due_day": 150, "due_clock": 270600.0, "join_close_clock": 269910.0,
      "content": { "survivors0": 6, "injured": 2, "nodes_total": 0, "nodes_left": 0, "blackbox": false, "cargo": null },
      "contract_id": null, "encounter_id": null,
      "state": "open",
      "result": null
    }
  },
  "cooldowns": { "system_120_455_7": 153 },
  "blackbox_done": ["oe_41"],
  "daily": { "day": 149, "new": 1, "new_rescue": 1 },
  "migration_history": []
}
```

- Stavy: `open → engaged (má encounter_id) → resolved | expired | cancelled`.
- `content.cargo` pri `wreck_convoy`: `{ "items": { "<fu_item>": count }, "value": 1900 }` (iba zvyšok po rozpade).
- Jediný zapisovateľ: `sb2_orbital_host` (v Lua stave universe hosta). `sb2_trade_flow`, `sb2_contract_board`, `sb2_convoy_risk`, `sb2_rep_*`, gangy a firma dostanú výsledky volaním ich stable API (vzor `convoy-escort-b.md` 8.2).
- ~450 B na záznam; 7 otvorených + 12 uzavretých ≈ 9 KB; strop 16 KiB s orezaním najstarších uzavretých (nikdy otvorených), warn.
- Poškodený stav: fail-closed (udalosti vypnuté, stav sa neprepíše, jasná chyba v logu); konvoje idú bez porúch, riziko bez anomálií.

### 11.3 Aditívne polia v existujúcich schémach (bez bumpu)

| Kde | Pole |
|---|---|
| konvoj (`sb2_trade_flow`) | `oe_id`, `disabled = { p, sources }` (pre kartu a Almanach) |
| zmluva (`sb2_contract_state`) | `kind = "anomaly_survey"`, `oe_id`; šablóna `wreck_return` s `oe_id` |
| stretnutie (`sb2_encounter_state`) | `ref.oe_id`, `mode = "hazard"` |
| riziko trasy (`sb2_convoy_risk`) | zdroj `anomaly` (`{ k = "anomaly", id = oe_id, p }`) |

### 11.4 Rozšírenie protokolu stretnutí (`v = 1`, aditívne)

| Správa | Zmena |
|---|---|
| `sb2.universe.orbitalList {}` (nová) | terminál/pult → host: `{ ok, events = [karty] }` |
| `encounterJoin` / `encounterCheckin` | akceptujú `oe_id` alebo uuid orbitálnej udalosti; host lenivo založí stretnutie |
| `spec` | `mode = "hazard"`, `scenario`, `hazards = { reactor_timer, fire_seeds, breach_at, … }`, `objectives`, `survivors = { n, injured }`, `nodes = [{ id, item, count }]`, `blackbox`, `budget_left`, `progress` (obnova) |
| `encounterProgress` | `evacuated`, `lost`, `fires`, `valves`, `breaches`, `nodes_cut = [id]`, `sensors`, `budget_used` |
| `encounterResult` | `outcome = saved|failed|salvaged|surveyed`, `evacuated`, `nodes_cut`, `sensors`, `blackbox_taken` |
| `sb2.universe.blackboxTurnIn { v, oe_id, station_id, player, claim_id }` (nová) | pane → host: `{ ok, payout, facts }` / `{ ok = false, reason = wrong_owner|expired|duplicate }` (outbox vzor zmlúv: konzumácia pred správou) |
| `sb2.oe.evac { reason }` (entity, nová) | director → player skript |

### 11.5 Zrkadlo (F4) kľúč `oe/<id>` (≤ 160 B)

`{ k = "rc"|"ro"|"wc"|"wb"|"wf"|"an", sub?, s = system_key, st = "o"|"e"|"r"|"x", u = uuid, due = absolútny čas due (sekundy universe hodín), jc = absolútny čas join_close, ca = absolútny čas vzniku, sv = počiatoční preživší (odhad „teraz“ klient počíta `survivorsAt` z `ca`/`due`), nl = uzly, cv = convoy_id?, c = contract_id?, t = [owner, kategória, príčina] }`. Throttle ako ostatné kľúče, pri zmene stavu hneď. Klient z neho kreslí kartu, rádio, objekt v navigácii a ikonu na mape.

### 11.6 Denník (`sb2_event_types.config`, blok `// orbital`)

| Typ | `s` | Parametre | Príčina (typicky) |
|---|---|---|---|
| `orbital.sos` | 2 | `system`, `owner`, `survivors`, `cause` (key) | `market.shortage`, `faction.war_declared`, gang, anomália |
| `orbital.rescued` | 2 | `system`, `saved`, `total`, `players` | `orbital.sos` |
| `orbital.lost_crew` | 2 | `system`, `lost`, `delay_days` | `orbital.sos` |
| `orbital.outpost_lost` | 3 | `station`, `category`, `pct` | `orbital.sos` |
| `orbital.wreck` | 2 | `system`, `owner`, `value`, `kind` | `convoy.lost` / `faction.war_declared` / `fleet.ship_lost` |
| `orbital.salvaged` | 2 | `system`, `pct`, `players` | `orbital.wreck` |
| `orbital.scavenged` | 2 | `system`, `gang` | `orbital.wreck` |
| `orbital.blackbox` | 2 (3 ak odhalí útočníka vojny) | `owner`, `reveals` (key), `player` | `orbital.wreck` |
| `orbital.anomaly` | 2 | `system`, `subtype`, `risk_pct` | – (koreň) |
| `orbital.surveyed` | 2 | `system`, `subtype`, `players` | `orbital.anomaly` |
| `orbital.expired` | 1 | `system`, `kind` | vznik udalosti |

`cause_index` kľúč `oe:<id>`. Typy `orbital.rescued`, `orbital.salvaged`, `orbital.surveyed`, `orbital.outpost_lost` sú kandidáti klebiet.

### 11.7 Assety (všetko nové, JSON patch `add`, žiadny `replace`)

| Súbor | Obsah |
|---|---|
| `system_objects.config.patch` | `sb2_oe_sos` (ikona vanilla `npcship.png`), `sb2_oe_wreck` (ikona vraku, nový 16×16 v štýle vanilla alebo `npcship` s inou farbou), `sb2_oe_anomaly` (ikona vanilla `anomaly.png`); `moving: false`, `lifeTime` podľa okna, `warpAction: InstanceWorld:sb2_oe_*`, bez `threatLevel`; **nie sú v `objectSpawnPool`** |
| `instance_worlds.config.patch`, `dungeon_worlds.config.patch` | `sb2_oe_freighter`, `sb2_oe_outpost`, `sb2_oe_derelict`, `sb2_oe_battlefield`, `sb2_oe_anomaly` |
| `dungeons/sb2/orbital/*` | Tiled jadrá s kotvami `sb2_oe_fire_*`, `sb2_oe_valve_*`, `sb2_oe_breach_*`, `sb2_oe_node_*`, `sb2_oe_survivor_*`, `sb2_oe_sensor_*`, `sb2_oe_blackbox`, `sb2_enc_spawn`; okolie z vanilla `hazard-wreckage*`, `hazard-minefield*` cez `def tmx` |
| `objects/sb2_oe/*` | 7 interaktívnych objektov (7.4), `protected`, `unbreakable` |
| `npcs/sb2_oe_survivor.npctype` | `friendly`, bez zbraní, rasa z parametra |
| `items/sb2_oe_blackbox.item` | čierna skrinka |
| `treasure/sb2_orbital.treasurepools` | prázdny pool pre monštrá scény |
| `interface/scripted/sb2_encounter_hud/` | riadky nebezpečenstiev (rozšírenie) |

### 11.8 i18n

`oe.card.*`, `oe.kind.*`, `oe.sub.*`, `oe.cause.*`, `oe.radio.*` (SOS, maják vraku, vstup k anomálii, výsledok, evakuácia), `oe.hud.*`, `oe.obj.*` (názvy a popisy objektov v navigácii a interaktívnych objektov), `oe.error.*`, `event.orbital.*`, `rep.src.orbital_rescue`, `rep.src.anomaly_survey`, `rep.src.blackbox`, `reason.outpost_lost`, `reason.disabled_*`, `reason.risk_anomaly`, `contract.title.wreck_return`, `contract.title.anomaly_survey`, `item.sb2_oe_blackbox.*` vo všetkých troch balíkoch (en, sk, cs).

---

## 12. Kto čo vlastní (prehľad pre systems-coder)

| Modul / súbor | Kontext | Vlastní | Typ |
|---|---|---|---|
| `sb2_orbital_config.lua` | čistý | validácia `sb2_orbital.config` vrátane podmienky okna | nový |
| `sb2_orbital_rules.lua` | čistý | kandidáti, `p_disabled`, spúšťače, stropy, rozpad, úbytok preživších, odhady pre kartu, mapovanie výsledku na domény | nový |
| `sb2_orbital_state.lua` | čistý | schéma, migrácie, orezanie, fail-closed | nový |
| `sb2_orbital_host.lua` | universe host | denný krok (volanie rules), `orbitalList`, `blackboxTurnIn`, zrkadlo `oe/`, napojenie na `sb2_encounter_host` | nový |
| `sb2_orbital_view.lua` | čistý | karty 5.1, podzáložka Signály, tooltip mapy | nový |
| `sb2_hazard_core.lua` | čistý | časovače, šírenie ohňa (graf kotiev), trhliny, ventily, preživší, senzory, rozpočet, výhra/prehra | nový |
| `sb2_oe_object.lua` | world (objekt) | „držať“ interakcia, kontrola náradia, `spawnItem`, hlásenie directoru | nový |
| `sb2_encounter_director.lua` | world (instancia) | režim `hazard` (načíta `sb2_hazard_core`), obnova zo `progress`, evakuácia | rozšírenie (B) |
| `sb2_encounter.lua`, `sb2_encounter_host.lua`, `sb2_encounter_config.lua` | čistý / host | lenivé stretnutie z `oe_id`, nové polia `spec`/`progress`/`result`, druhy `rescue`/`salvage`/`anomaly` | rozšírenie (B) |
| `sb2_encounter_client.lua` | player skript | spawn `sb2_oe_*` objektov v systéme, rádio z `oe/`, `sb2.oe.evac` | rozšírenie (B) |
| `sb2_trade_flow.lua` | čistý | hod poruchy (volá rules), `disabled`, `oe_id`, výsledok `saved` = bez odkladu, inak `arrival_deferred +2` | rozšírenie |
| `sb2_convoy_risk.lua`, `sb2_convoy_view.lua` | čistý | zdroj `anomaly`, stĺpec „porucha“ s dôvodmi | rozšírenie |
| `sb2_contract_config.lua`, `sb2_contract_board.lua`, `sb2_contract_host.lua`, `sb2_contract_panel.lua` | čistý / host / pane | trigger `wreck`, šablóna `wreck_return`, `kind = anomaly_survey` (uzavretie výsledkom stretnutia), odovzdanie čiernej skrinky v paneli | rozšírenie |
| `sb2_rep_sources.lua`, `sb2_reputation.config` | čistý | zdroje `orbital_rescue`, `anomaly_survey`, `blackbox` | rozšírenie |
| `sb2_economy_day.lua` | čistý | volanie `ctx.orbital` v poradí 4.1; external reporty FIS (`oe:<id>`) | rozšírenie |
| gangy (`sb2_gang_rules`, návrh 27) | čistý | external `ranks +1` (nevyrezaný vrak), fakt zo skrinky | rozšírenie (O1/O4) |
| `sb2_power_*` (flotila, návrh) | čistý | `wreck_fleet`, `salvage` riadok, návrat posádky | rozšírenie (O4) |
| `sb2_event_types.config`, `sb2_event_emit.lua`, `sb2_gossip.lua`, `sb2_map_layers.lua`, `sb2_mirror.lua`, `sb2_commands.lua` (`/sb2 oe list|spawn <kind> [system]|expire <id>`), `lang/*.config` | – | typy, klebety, ikony mapy, kľúč `oe/`, admin, texty | rozšírenie |

**Nedotknuté:** vanilla a FU `objectSpawnPool`, `anomaly`/`pirateship`/FU objekty systému a ich instancie, `spaceencounter.dungeon` (iba odkaz na jeho TMX časti), vanilla bounty, FU dýchanie a EVA, FU extrakcia, FU výskum (iba `addCurrency`), `merchant.lua`, `sb2_pricing`, FIS R1–R6 (iba nové external zdroje).

---

## 13. Výkon a bezpečnosť savu

| Miesto | Frekvencia | Cena (odhad) |
|---|---|---|
| Denný krok | 1× / deň | O(známe systémy ≤ ~60) × 1 PRNG + O(konvoje s `arrive = d + 1`) × súčet ≤ 4 zdrojov + O(otvorené ≤ 7) rozpad; < 0,2 ms |
| Host správy | pri správe | O(1) |
| Director (`scriptDelta` 10) | iba v instancii s hráčmi | `sb2_hazard_core` krok O(ohne ≤ 12 + objekty ≤ 30), šírenie 1× / 25 s; `entityQuery` 1×/s; v rozpočte B |
| Interaktívne objekty | `scriptDelta` 60 (1 Hz), iba počas „držania“ | zanedbateľné |
| Klient | pri vstupe do systému (spawn objektov), HUD 1×/s | zanedbateľné |
| Zrkadlo | pri zmene | ≤ 7 × 160 B |

| Riziko savu | Ochrana |
|---|---|
| Poškodenie sveta | nepersistentná instancia, `protected`, nepriatelia bez poškodenia dlaždíc; `rich_field` (O4) má nechránenú časť iba v instancii |
| Strata itemov | `disableDeathDrops`; korisť iba pribúda; skrinka sa konzumuje až po potvrdení rezervácie (outbox) |
| Dvojitá korisť | uzly konečné, `progress.nodes_cut` |
| Odinštalovanie modu s objektom `sb2_oe_*` v systéme | rovnaké riziko ako B (sonda S8, F50); `KNOWN_ISSUES.md` |
| Item `sb2_oe_blackbox` po odinštalovaní | vanilla ho nahradí `perfectlygenericitem` (bežné správanie enginu), nič sa nerozbije |
| `setDungeonBreathable/Gravity` ostane po páde directora | iba v nepersistentnej instancii; zmaže sa s ňou |

---

## 14. Lua teraz vs engine

### 14.1 Sondy pred kódom (in-game, fork build)

Okrem S1–S8 z `convoy-escort-b.md`:

| Sonda | Predpoklad | Ak neplatí |
|---|---|---|
| O-S1 | `world.setDungeonBreathable(id, false)` a `setDungeonGravity(id, g)` zo stagehandu v našej instancii fungujú za behu a hráči to cítia (FU dýchanie sa prejaví) | `breach` iba ako poškodenie v zóne (status), `gravity_pulse` vypnutý; F61 |
| O-S2 | `world.dungeonId(pos)` vráti id dungeonu lode (oddelené od okolia vďaka `markDungeonId`) | celá instancia jeden dungeon: dekompresia platí všade (prijateľné) |
| O-S3 | objekt vie `world.spawnItem` FU itemu s počtom pri sebe v `protected` dungeone | korisť cez outbox (`giveItem`) ako pri pixeloch |
| O-S4 | `world.entityHandItem(player, "primary")` z objektu vráti meno Matter Manipulatora a `root.itemType` = `beamminingtool` aj pre FU manipulátory | rezanie bez náradia (iba držanie) |
| O-S5 | entity správa `sb2.oe.evac` → `player.warp("OwnShip")` z player skriptu spoľahlivo vyvedie hráča | F62 |
| O-S6 | NPC `friendly` s interakciou spustí náš skript a `beamout` efekt ho odstráni bez dropu | preživší ako objekt („kapsula“), nie NPC |
| O-S7 | `player.addCurrency("fuscienceresource", n)` z player skriptu pripočíta FU výskum (S.A.I.L. ho ukáže) | odmena item `fuscienceresource` (`giveItem`) |

### 14.2 Engine riadky (návrh pre `docs/engine-fork.md` sekciu 3; doc sa tu needituje)

Čísla **F60–F63** (vyhradené pre tento doc; `docs/named-sectors.md` paralelne berie F54+). Všetky sú voliteľné: jadro O1–O3 beží bez nich.

| # | Funkcia | Prečo Lua nestačí | Náročnosť | Upstream | Fáza |
|---|---|---|---|---|---|
| F60 | Odpočet a riadok stavu objektu systému v navigácii: `parameters.sb2Countdown = { untilEpoch, caption }` vykreslí v tooltipe/paneli objektu zostávajúci čas a jeden riadok („6 ľudí na palube“); aktualizácia parametra cez `celestial.systemObjectSetParameter(uuid, k, v)` iba pre objekty spawnuté skriptom | vanilla navigácia ukazuje iba statický `displayName`/`description` z času spawnu; časový limit má byť čitateľný priamo pri objekte | S | možno | O2, voliteľné |
| F61 | Atmosféra a gravitácia po oddeleniach: `world.setRegionBreathable(rect, bool)`, `world.setRegionGravity(rect, g)` (prekrytie nad dungeonom, nepersistentné v instancii) | `setDungeonBreathable` platí pre celý dungeon; dekompresia jednej sekcie lode (zatvoriť dvere, zachrániť zvyšok) sa nedá | M | možno | O2+, voliteľné |
| F62 | Evakuácia zo servera: `world.evacuatePlayers(reason, target = "OwnShip")` z world skriptu (iba v instance worlde s príznakom `allowScriptEvacuation`) | evakuácia cez správu klientovi závisí od odozvy klienta; pri páde/oneskorení hráč ostane v končiacej scéne | S | možno | O2, **odporúčané, ak O-S5 zlyhá** |
| F63 | Držanie interakcie s priebehom: objekt deklaruje `interactHold = { seconds, cancelDistance }`, klient ukáže prstenec priebehu nad objektom a pošle `onInteractHoldComplete` | vanilla interakcia je jeden klik; „držať 6 s“ je dnes kontrola polohy 1 Hz a riadok v HUD | S–M | áno | O1+, voliteľné (kozmetika) |

Súvisiace existujúce riadky: F25 (spawn objektu systému z universe bez hráča; udalosť by bola v navigácii aj pre hráča, ktorý do systému ešte nevletel), F49 (odstránenie objektu po výsledku a `lifeTime` pri spawne, zhoda s oknom), F50 (odolnosť pri neznámom type objektu systému), F51 (rádio s tlačidlom Pripojiť sa), F14 (vrstvy mapy), F15 (tlačidlo zmlúv u obchodníka), F18 (meranie directora).

Test riadkov: F60 gtest serializácie parametra a odmietnutia pre objekty z `objectSpawnPool` + in-game odpočet v navigácii klesá a zmení sa po `SetParameter`; F61 gtest prekrytia (rect mimo dungeonu, prekryv dvoch rect) + in-game dekompresia iba za dverami; F62 gtest odmietnutia bez príznaku + in-game meltdown vyvedie dvoch hráčov aj s jedným klientom „zamrznutým“ (pauza procesu); F63 gtest konfigurácie + in-game prstenec, zrušenie odchodom, dokončenie zavolá skript raz.

---

## 15. Fázy

| Fáza | Verzia | Obsah | Závislosti |
|---|---|---|---|
| **O0 – Sondy a kostra** | v1.0 príprava | sondy O-S1–O-S7 (spolu s B sondami S1, S3, S8), `sb2_orbital.config` + validácia, `sb2_orbital_state`, `sb2_orbital_rules` bez scén (vznik, stropy, rozpad, karty), admin `/sb2 oe`, zrkadlo `oe/`, karty v podzáložke Signály, denník `orbital.wreck`/`expired` | B0 jadro stretnutí (kód), zmluvy, denník |
| **O1 – „Vraky“** | v1.0 | `wreck_convoy` a `wreck_battle`, scenáre `derelict`/`battlefield`, `sb2_hazard_core` (`instability`, uzly, skrinka), `sb2_oe_object`, režim `hazard` v directore, objekt v navigácii, zmluva `wreck_return` (trigger `wreck`), čierna skrinka a `blackboxTurnIn`, gang `ranks +1` za nevyrezaný vrak (ak gangy 27 sú), denník, klebety | O0, B1 (cesta A, S1/S1b), O-S3, O-S4 |
| **O2 – „SOS posádok“** | v1.0 | `rescue_convoy` (hod poruchy v `sb2_trade_flow`, stĺpec porucha, Almanach), `rescue_outpost` (cenový event straty modulu), nebezpečenstvá `reactor`/`fire`/`breach`, preživší a zranení (medicína), evakuácia, reputácia `orbital_rescue`, vplyv firmy; F62 ak O-S5 zlyhá; F60 voliteľne | O1, O-S1, O-S2, O-S5, O-S6 |
| **O3 – „Anomálie ako zákazky“** | v1.0 | `anomaly` s podtypmi `ion_storm`, `gravity_rift`, `precursor_echo`, zákazka `anomaly_survey`, zdroj rizika `anomaly`, senzory, výskum FU (O-S7) | O1 (scéna), zmluvy |
| **O4 – „Prepojenia“** | v1.0+ | `wreck_fleet` (flotila firmy), gangoví zberači pri vraku (`sb2_wave_core` s malým rozpočtom, výhra `ranks −1` so spoločným stropom), kontraband vo vrakoch (`smuggling.md`), `rich_field`, ikony na mape (vrstva Nebezpečí), násobok pomenovaných sektorov, F61/F63 | O1–O3, flotila (`player-power.md` P2/P3), gangy 27, pašovanie 32, mapa P3 |

Poradie O1 pred O2: vrak nemá preživších ani tvrdý časovač, preto overí celú cestu (vznik → navigácia → scéna → korisť → zmluva → denník) s najmenším rizikom.

---

## 16. Edge cases a zlyhania (no silent failures)

| Prípad | Správanie | Trieda |
|---|---|---|
| `sb2_orbital.config` chybný | jasná chyba s poľom, udalosti vypnuté, konvoje bez porúch, riziko bez anomálií | P1 |
| Scenár/šablóna/objekt chýba (iný mod prepísal) | druh vypnutý s dôvodom na karte, error raz | P1 |
| FU item z tabuľky koristi neexistuje (FU update) | warn raz, item vypadne; prázdna tabuľka = chyba validácie | P2 |
| Konvoj s poruchou dostane aj eskortu | eskorta má prednosť (jedno stretnutie na konvoj); porucha sa zruší s info | – |
| Hráč zachráni posádku, ale reaktor vybuchne | `saved` podľa pravidla scenára (všetci evakuovaní = výhra); inak `failed` s platbou za evakuovaných | – |
| Admin „Ďalší deň“ počas scény | posledný progress = výsledok (`abandoned` B pravidlo: evakuovaní sa rátajú, konvoj ako bez pomoci) | – |
| Vrak sa rozpadne (denný krok) počas scény | rozpad sa aplikuje iba na uzly, ktoré nie sú v aktuálnej scéne (scéna má snapshot zo spec); log info | – |
| Hráč odovzdá skrinku u inej frakcie | `wrong_owner` s menom správneho vlastníka | – |
| Vlastník (frakcia) zanikne / nemá stanicu | skrinka sa dá odovzdať na ľubovoľnej stanici za polovičnú odmenu bez reputácie | P3 |
| Zmluva `wreck_return` a medzitým konvoj prišiel inou cestou | štandardné `filled_by_convoy` (`delivery-contracts.md` 6.1) | – |
| Dvaja hráči spawnú objekt systému | uuid rovnaké, kontrola `objectPosition` (B) | – |
| Catch-up | 4.5 | – |
| Prekročený `state_max_bytes` | orezanie uzavretých, warn | – |
| Hráč bez Matter Manipulatora v ruke | HUD „Na rezanie treba manipulátor v ruke“ | – |
| Hráč bez FU dýchania pri dekompresii | FU/vanilla pravidlo (dusenie); karta to hovorí vopred („dekompresia: treba EVA/dýchanie“) | – |

---

## 17. Otvorené otázky pre autora (s navrhnutou odpoveďou)

| # | Otázka | Návrh |
|---|---|---|
| 1 | Druhy v1.0: vraky (konvoj, bojisko), SOS (porucha lode, modul stanice), anomálie (3 podtypy)? Vrak flotily a bohaté pole až O4? | áno |
| 2 | Orbitálne udalosti ako nový režim jadra `sb2_encounter` (`mode = hazard`) namiesto samostatného systému scén? | áno; check-in, token, výsledok a outbox sú už navrhnuté a schválené, nový je iba `sb2_hazard_core` |
| 3 | Porucha konvoja (`rescue_convoy`) ako nový hod iba z pomenovaných zdrojov, s následkom **oneskorenie** (nie strata)? | áno; nemení rozdelenie strát fázy A, dáva SOS bez útočníka a jasný ekonomický efekt (načas vs o 2 dni) |
| 4 | Neskorší príchod = menej preživších a kratší časovač (6.2), s odhadom „o 10 min“ na karte? | áno; je to hlavná páka „čas je dôležitý“ a je čitateľná |
| 5 | Rozpočet pobytu sčítaný cez všetky návštevy (6.3) namiesto časovača od každého vstupu? | áno; inak by sa dal resetovať odchodom |
| 6 | Korisť ako skutočné FU itemy z nákladu + `ff_spareparts`, padá pri uzle, delí sa dôverou? | áno; FU-native a nevyžaduje novú menu; extrakcia FU dá zmysel dielom |
| 7 | Vrátenie nákladu cez existujúcu nástenku (šablóna `wreck_return`, +25 %) namiesto vlastného výkupu? | áno; cenový efekt a vplyv sú hotové, predaj inde ostáva legálny |
| 8 | Nevyrezaný vrak v gangovom území posilní gang (`ranks +1`, strop 1 / 3 dni)? | áno od O1, ak gangy existujú; je to ohlásený následok na karte |
| 9 | Anomália `precursor_echo` smie odkazovať FU časť `fuhazard-precursor1` (iba `def tmx`, bez kópie)? | áno, s fallbackom na vanilla `hazard-mixed*`, ak FU časť chýba (FU update); validácia pri init |
| 10 | `rich_field` s nechránenými dlaždicami v instancii (ťažba rudy)? | odložiť na O4; je to iná hracia slučka (ťažba) a FU ju už má na asteroidoch |
| 11 | Zranení preživší spotrebujú skutočný medicínsky item (alebo 20 s čakania)? | áno; malý organický dopyt po medicíne, nikdy nezablokuje |
| 12 | Násobok nebezpečenstva pomenovaného sektora (`docs/named-sectors.md`) pri vzniku anomálií a bojísk? | áno, ak modul existuje (voliteľné čítanie `danger`), inak 1; nastaviť po návrhu sektorov |
| 13 | Feature 10 (poistenie a výkup) stavia na tomto docu (vrak ako poistná udalosť, výkup skrinky poisťovňou)? | áno; tu iba fyzická záchrana, 10 neskôr pridá finančnú vrstvu bez zmeny scén |
| 14 | Odmena za záchranu `60 × tier` px na osobu (strop 1 500), reputácia +5 / osobu (strop 30)? | áno; ladí so záchranou konvoja v B (3 % nákladu), menej ako zmluvy, aby SOS nebol hlavný príjem |
| 15 | Výskum FU ako odmena za anomáliu (`fuscienceresource`, 30 + 10 × tier)? | áno; overiť sondou O-S7 a balans s FU výskumom v playteste (mierne pod FU vesmírnymi misiami) |
| 16 | Rádio pre vraky a anomálie iba pri vstupe do systému alebo suseda (dosah 1), SOS do 4? | áno; ambientné udalosti nemajú spamovať, SOS má byť naliehavé |

---

## 18. Test plan

### 18.1 Unit testy (`mod/tests/sb2_orbital_test.lua`, `python3 tools/run_lua_tests.py`, Lua 5.1/5.3/5.4)

1. Config: platný prejde; okno `rescue_outpost` kratšie ako rozpočet + grace + safety = chyba s poľom; neznámy scenár, `survivors [6, 3]`, `p_spawn 1,2`, prázdne `parts_by_tier` = chyba.
2. Vznik vraku: konvoj `lost` s `roll < 0,6` → `wreck_convoy` v systéme `mainSource.at`; `≥ 0,6` → nič; obsah = 40 % hodnoty po itemoch nákladu.
3. Porucha: avail paliva 0,18 → 0,06 × (1 − 0,36) = 0,0384; + vojna 0,04 + gang 0,93 × 0,05 → súčet, strop 0,25; bez zdrojov p = 0; konvoj s `distress` / eskortou / rozkazom Eskorta → nič; Monte Carlo 10 000 seedov: podiel strát konvojov nezmenený oproti fáze A (± 0,5 p. b.).
4. Stropy: 3 kandidáti v jeden deň → 2 vzniknú podľa priority (rescue pred wreck pred anomaly); druhý SOS v ten deň nie; systém v cooldowne nie; `per_system_open`.
5. Úbytok: `N0 = 6`, `f = 0,5` → `ceil(6 × 0,7) = 5`; `f = 1` → `ceil(2,4) = 3`; `min 1`; časovač 300 × (1 − 0,2) = 240 s.
6. Rozpad vraku: 9 uzlov, 3 kroky × 0,34 → 6, 4, 3 (deterministicky tie isté uzly pri rovnakom seede).
7. Okno: `join_close = due − (budget + 180 + 30)`; join po ňom `too_late`.
8. Rozpočet pobytu: dve návštevy 300 s + 300 s → vyčerpaný 600 s, tretí check-in `finished`.
9. `sb2_hazard_core`: šírenie ohňa po grafe kotiev (vzdialenosť ≤ 12), strop 8 (+1 / hráč, max 12); oheň v miestnosti preživšieho 20 s → stratený; ventily 3/3 zastavia reaktor; reaktor 0 → `meltdown` a evakuácia; dekompresia pri polovici, −1 preživší / 30 s vo vákuu; zalepenie poslednej trhliny vráti vzduch.
10. Výsledky 8.1: každá kombinácia druh × výsledok dá správny stav konvoja (načas / +2 dni), cenový event modulu, reputáciu so stropmi, FIS report, gang `ranks +1`, denník s príčinou.
11. `wreck_return`: zmluva vznikne v tom istom kroku na cieli konvoja s vydavateľom = vlastník a množstvom z vraku; konvoj ju vyplní štandardne.
12. Čierna skrinka: odovzdanie u vlastníka → odmena a fakt gangu; druhé odovzdanie `duplicate`; iná frakcia `wrong_owner`; po 10 dňoch `expired`.
13. Anomália `ion_storm`: zdroj rizika +0,08 na trasách so zdrojom/cieľom v systéme; po `surveyed` × 0,5; po expirácii 0; zdroj poruchy 0,05.
14. Catch-up: žiadne `rescue_*`, porucha ako bez pomoci; vrak z catch-up straty iba so zvyškom okna ≥ 1 deň.
15. Zrkadlo `oe/<id>` < 160 B; karta „teraz“ a „o 10 min“ zodpovedá vzorcom 6.2.
16. Fail-closed: poškodený `sb2_orbital_state` → vypnuté, stav neprepísaný, konvoje bez porúch.
17. i18n: všetky nové kľúče v en/sk/cs so zhodnými placeholdermi.

### 18.2 In-game (autor, fork build v `C:\Users\rasti\sb2_engine`, hra pri inštalácii vypnutá)

1. (O0, 15 min) Sondy O-S1–O-S7 a B sondy S1, S3, S8; výsledky `python3 tools/local_dev.py results`.
2. (O1, 10 min) `/sb2 oe spawn wreck_convoy Kepler`: denník `orbital.wreck`, karta s uzlami a zmluvou; v systéme Kepler sa v navigácii objaví vrak; prílet, beam; rezanie s manipulátorom (bez neho hláška); FU itemy padnú pri uzle; čierna skrinka; HUD rozpočet.
3. (O1, 5 min) Odísť a vrátiť sa: vyrezané uzly sa nevrátia, rozpočet pokračuje; vyčerpať rozpočet → rozpad, výsledok `salvaged 6/9`.
4. (O1, 5 min) Odovzdať náklad na Fenrir cez zmluvu `wreck_return` → cena klesne s dôvodom „dodávka zo zmluvy“; odovzdať skrinku Apexom → fakt v spise gangu, reputácia.
5. (O1, 3 min) Nechať vrak expirovať v gangovom území → `orbital.scavenged`, gang +1 radový.
6. (O2, 10 min) `/sb2 oe spawn rescue_convoy`: rádio SOS (iba v dosahu), karta s preživšími a odhadom o 10 min; po 10 min čakania odhad klesol; v scéne reaktor, oheň sa šíri, zraneného ošetriť obväzom; stabilizovať ventily; výsledok `saved` → konvoj dorazí načas, palivo v cieli klesne.
7. (O2, 5 min) To isté nechať vybuchnúť: evakuácia na loď, `orbital.lost_crew`, konvoj o 2 dni neskôr, platba za evakuovaných.
8. (O2, 6 min) `rescue_outpost`: dekompresia (bez FU dýchania hráč stráca dych, s ním nie), zalepiť trhliny; nechať zlyhať → cenový event „stratený modul stanice“ +15 %.
9. (O3, 8 min) `ion_storm`: konvoj na trase ukazuje riziko „iónová búrka +8 %“; zákazka na nástenke; 3 senzory → `surveyed`, výskum FU v S.A.I.L., riziko × 0,5.
10. (co-op, 8 min) Dvaja hráči: jeden cez navigáciu, druhý priamym skokom → tá istá instancia; jeden hasí, druhý evakuuje; obaja účastníci s výplatou; tretí po 2/3 rozpočtu bez výplaty.
11. (pád, 3 min) Zabiť hru počas scény: po štarte host uzavrie podľa progressu, žiadna dvojitá korisť ani výplata.
12. Výkon: denný krok s 60 známymi systémami a 20 konvojmi < 0,2 ms navyše; director so 12 ohňami a 6 dronmi < 1 ms za tick (F18).

---

## Status

- **Verzia**: v1 draft
- **Dátum**: 2026-12-31
- **Fáza**: prijaté; autor 2027-01-01 prijal navrhnuté odpovede na všetkých 16 otázok v sekcii 17; **fáza O0 implementovaná** (2027-01-01), čaká na in-game sondy (checklist blok 28)
- **O0 hotové**: `sb2_orbital_config` + `sb2_orbital.config`, `sb2_orbital_state` (schema 1, fail-closed, záloha pred migráciou), `sb2_orbital_rules` (kandidáti, porucha, stropy, cooldown, expirácia, rozpad, úbytok, karty), `sb2_orbital_view`, `sb2_orbital_host` (denný krok `ctx.orbital`, denník `orbital.wreck|sos|anomaly|expired`, zrkadlo `oe/`, správa `orbitalList`, `/sb2 oe list|spawn|expire|auto`), sondy `/sb2 oe probe env|air|items|tool|evac|npc|currency` (O-S2, O-S1, O-S3..O-S7); testy `mod/tests/sb2_orbital_test.lua`
- **Verejné API** (pre nástenku zákaziek a ďalšie moduly): `sb2.universe.orbitalList {}` -> `{ ok, day, events = karty }` | `{ ok = false, reason = "disabled" }`; karta = `sb2_orbital_rules.card` (`id, kind, subtype, system_key, station_id, owner, cause, uuid, state, due_in, join_in`, pri SOS `survivors, survivors_later`, pri vraku `nodes_left, nodes_total, blackbox, cargo`); na serveri `sb2_orbital_host` `Host:cards(clock)`; zrkadlo `oe/<id>` (11.5, bez `t`)
- **Živá galaxia (2027-01-02, netestované v hre)**: `auto_spawn` je v configu **zapnutý** a `anomaly.p_base` je 0,10, aby sa ORBITA v Denníku a karty na nástenke objavili bez admina. Udalosti sú stále iba informačné (bez scén, odmien a následkov); `/sb2 oe auto off` ich vypne a voľba sa pamätá v stave.
- **Odchýlky O0**: podzáložka Signály v termináli zatiaľ nie je (karty iba cez `/sb2 oe list` a `orbitalList`); `rescue_convoy.window` je `window_days = 1` s `due_day = arrive_day`; porucha sa hádže pred hodom fázy A (konvoj, ktorý na druhý deň prepadne, musí O2 zrušiť) a zatiaľ nemení konvoj; eskorta flotily pri poruche sa neoveruje; gangový zdroj je 0 (gangy neexistujú); tier systému je najvyšší známy tier stanice v ňom (`tiers_known` mocnosti, inak 1), takže `precursor_echo` vzniká iba pri známej stanici tier ≥ 4; šablóny scenárov sa neoverujú proti `sb2_encounter.config` (ešte neexistuje); vrak zo starých dní catch-upu vzniká so zvyškom okna podľa dňa straty
- **Opravy po code review (2027-01-02, netestované v hre)**: SOS posádky z blokády číta `started_day` blokády (predtým `day`, ktorý blokáda nemá, takže nikdy nevznikol); vypršané `cooldowns` systémov sa pri dennom kroku mažú; riadky zrkadla `oe/<id>` nesú absolútne časy (`due`, `jc`, `ca` v sekundách universe hodín) a počiatočných preživších, takže sa nemenia s každým publikovaním; karty na nástenke zákaziek ukazujú meno stanice / systému namiesto `system_x_y_z`; udalosti `orbital.*` majú v Denníku hlavičku ORBITA a filtruje ich tlačidlo „bounty“; sondy po sebe upracú: O-S1 odmietne meta / žiadny dungeon a prepis vzduchu a gravitácie zruší (`nil`; iba keď engine odmietne, zapíše prečítané hodnoty, log `restore air=cleared|pinned`), O-S3 drop `ff_spareparts` po meraní zoberie (`takeItemDrop`), O-S6 NPC bez interakcie aj pri `stop` odvolá (`sb2OeProbeDespawn`). Predpoveď almanachu krok 4b nespúšťala ani pred opravou KI-082 (`ctx.forecast` guard), teraz je `ctx.orbital` navyše odstrihnutý z tieňového ctx.
- **Cieľová release**: O0–O3 v1.0, O4 v1.0+
- **Závislosti**: jadro stretnutí B0/B1 (`convoy-escort-b.md`, kód zatiaľ nie je), fáza A konvojov (hotová), nástenka zmlúv a outbox (kód), reputácia (kód), denník (kód), zrkadlo F4, sondy S1/S3/S8 a O-S1–O-S7; O1 voliteľne gangy 27; O4 flotila (`player-power.md`), pašovanie 32, mapa P3, `docs/named-sectors.md`; engine F60–F63 (návrh, voliteľné; F62 odporúčané ak O-S5 zlyhá)
- **Zmeny mimo tohto docu (pri schválení)**: `docs/convoy-escort-b.md` (režim `hazard`, lenivé stretnutie z `oe_id`, nové polia `spec/progress/result`), `docs/convoy-escort.md` (zdroj rizika `anomaly`, porucha ako oneskorenie), `docs/delivery-contracts.md` (trigger `wreck`, šablóna `wreck_return`, `kind = anomaly_survey`, odovzdanie čiernej skrinky), `docs/faction-reputation.md` (zdroje `orbital_rescue`, `anomaly_survey`, `blackbox`), `docs/gang-networks.md` (external `ranks +1` z vraku, fakt zo skrinky ako nový zdroj v 4.3), `docs/player-power.md` (`wreck_fleet`, `salvage` bonus, návrat posádky), `docs/event-log.md` (typy `orbital.*`), `docs/galactic-almanac.md` (riadok poruchy), `docs/galaxy-map.md` (ikony vo vrstve Nebezpečí), `docs/engine-fork.md` (F60–F63, doplní autor), `docs/roadmap.md` (riadok 33 → odkaz sem), `KNOWN_ISSUES.md` (objekty `sb2_oe_*` pri odinštalovaní, jazyk mena v co-ope)
- **Kľúčové zistenie výskumu**: vanilla world skript vie za behu meniť vzduch a gravitáciu dungeonu (`world.setDungeonBreathable`, `world.setDungeonGravity`, použité v `playerstationconsole.lua`), takže dekompresia a gravitačné pulzy nepotrebujú engine; vanilla `spaceencounter` časti (`hazard-wreckage*`, `hazard-minefield*`) sa dajú použiť ako okolie našich scén cez `def tmx` bez kopírovania; FU dáva hotovú slučku pre korisť (`ff_spareparts` → extrakcia) aj odmenu (`fuscienceresource`)
