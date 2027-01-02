# Roadmap – Starbound 2.0 (FU Extension Mod)

Tento dokument odpovedá na dve otázky: **čo je tento mod** (jedna strana, bez detailov) a **v akom poradí ho staviame**. Vízia a design docs ostávajú zdrojom pravdy pre dizajn; roadmapa iba radí prácu. Pri konflikte platí `docs/vision.md`.

Súvisiace: `docs/vision.md` (prečo), `docs/economy-system.md`, `docs/influence-system.md` a `docs/trade-flow-v01.md` (ako), `docs/fu-translation-cs.md` (companion mod s českým prekladom FU), `docs/planned-features-analysis.md` (hodnotenie 24 návrhov a technické riziká), `prototypes/planned-features-mockup.html` (feature codex), `prototypes/visual-mockup/` (in-game vizuál, 6 pixel-art obrazoviek).

---

## 1. Základný popis modu

### Jedna veta
Starbound 2.0 je vrstva nad Frackin' Universe, v ktorej galaxia žije aj keď sa hráč nepozerá: ceny reagujú na ponuku a dopyt, frakcie si delia stanice a obchodné cesty, a konflikty vznikajú z mechaník, nie zo skriptov.

### Čo hráč reálne vidí v hre
- **Na stanici**: obchodník má iné ceny než inde a každá cena má dôvod (`+30 % blokáda Apex`, `-15 % prebytok titánu`). Terminál `sb2_market` ukazuje celý rozpad ceny a to, čo sa od včera zmenilo.
- **Medzi stanicami**: NPC konvoje prevážajú tovar, príchod konvoja zníži cenu, odchod ju zvýši. Hráč môže konvoj predbehnúť, zásobiť stanicu skôr, alebo ho (od v1.0) prepadnúť.
- **Na mape sektora**: každá stanica patrí do sféry vplyvu niektorej frakcie. Sféry sa posúvajú podľa obchodu, blokád a hráčových akcií. Frakcia zverejňuje svoj stav, motiváciu a ďalšiu plánovanú akciu.
- **V čase**: po návrate z týždňového výletu vyzerá mapa inak. Blokáda spôsobila hlad, hlad vyhnal ľudí, susedná stanica zbohatla. Kronika sektora (v0.5) ukáže reťaz príčin až k hráčovej akcii.
- **Vo vesmíre (v1.0)**: stretnutia sa riešia modulárnymi loďami a boardingom, nie viac DPS.

### Čo mod nie je
- Nie je to prepis FU. Žiadne zmeny balansu, receptov ani existujúcich itemov. Všetko ide cez JSON patche a runtime hooky.
- Nie je to MMO ani PvP. Singleplayer first, co-op pre 2 až 8 kamarátov s eventual consistency.
- Nie je to RTS. Hráč bojuje so svojou loďou; firma môže mať flotilu, ktorej dáva strategické rozkazy z veliteľského pultu (rozhodnutie 2026-12-31, `docs/player-power.md`).
- Nie je to questová kampaň. Príbeh vzniká z interakcie systémov.

### Pre koho
Najprv autor a jeho co-op skupinka 2 až 8 kamarátov na spoločnom engine (rozhodnutie 2026-12-12). Profil, podľa ktorého sa ladí hĺbka mechaník, je FU veterán s 200+ hodinami, ktorý vyčerpal techtree a hľadá dôvod lietať medzi planétami; druhotne Stellaris/X4 hráč a trader/builder. Či mod bude chcieť širšia komunita, sa uvidí po v0.1. Learning curve rádovo hodín je zámer.

### Technický rámec
Lua 5.1 a JSON pre celú hernú logiku, tvrdá závislosť na FU. Cieľový engine je vlastný fork OpenStarboundu (`docs/vision.md` Engine, `docs/engine-fork.md`): fork je náš engine, herná logika smie ísť do C++, keď to prinesie hodnotu; upstream PR je voliteľný, rebase na upstream release sa drží kvôli ich opravám. Vanilla Starbound nie je podmienka. Každý perzistentný JSON má `schema_version`, migrácie robia backup, pri nečitateľnom stave mod radšej padne než ticho poškodí save. Rozpočet <1 ms per entity tick.

---

## 2. Verzie a ich obsah

Verzia je dosiahnutá až keď platí všetko v jej definícii. Čísla features odkazujú na Feature Codex v mockupe a tabuľky v analýze (01–10 pôvodné koncepty, 11–14 prvé kolo, 15–24 druhé kolo).

### v0.1 – „Galaxia žije“
**Cieľ**: ceny sa hýbu, konvoje jazdia, frakcie majú jednoduché správanie. Žiadny combat.

| Systém | Obsah | Design | Kód |
|---|---|---|---|
| Dynamic Pricing System | formula, player pressure, decay, jitter, eventy, day tick, catch-up, migrácie | `economy-system.md` v1 | jadro hotové (10 modulov, 133 testov) |
| Storage layer | per-station state v world property, universe state v zatiaľ neurčenom backende | economy 4.1–4.2 | backendy hotové, voľba universe backendu **čaká na Q1/Q2** |
| Merchant hook | NPC obchodník berie DPS ceny, dôvody aspoň v termináli | economy 5.1, 5.3 | **čaká na Q3** |
| Day tick host | kde beží `sb2_economy_day`, ako sa dobieha neaktivita | economy 2.1 | **čaká na Q1/Q2** |
| `sb2_market` terminál | rozpad ceny, filtre, zmeny od včera, admin seed | economy 5.2, 5.4 | hotový, čaká na in-game test |
| Trade flow v0.1 | scheduler NPC konvojov, inbox pre nenačítané svety, arrival/departure eventy | `trade-flow-v01.md` v1 | nie (M7) |
| Faction Influence v0.1 | tabuľka vplyvu per stanica, pravidlá R1–R6, sféry, blokáda ako event do DPS | `influence-system.md` v1 | čisté moduly hotové (`sb2_faction_state`, `sb2_faction_rules`, 45 testov), napojenie čaká na Q1/Q2 |
| Jazyková vrstva | texty UI v balíkoch `configs/lang/en|sk|cs.config`, modul `sb2_i18n`, prepínanie v termináli | roadmap sekcia 2 | hotové |
| Debug vstup | terminál namiesto chat príkazov, inšpekcia stavu | analýza 4.4 | čiastočne (Seed demo) |

**Definition of done** (z vision.md): cena aspoň jednej komodity sa za 5 herných dní pohne o ≥30 % bez hráča; za 10 herných dní vznikne aspoň 1 emergentná vojna alebo zmena sféry; žiadna cena bez dôvodu; žiadny tick nad 1 ms; `KNOWN_ISSUES.md` existuje.

### v0.5 – „Čitateľná stratégia a otvorená platforma“
**Cieľ**: hráč vidí dôsledky dopredu, tretia strana pridá frakciu alebo komoditu bez forku.

Jadro: utility AI vrstva frakcií, Galaxy Event Log (spoločný základ pre kroniku a kontrakty), `docs/MODDING.md`, stabilné JSON schémy, example extension mod.

Features (všetky čistý výpočet nad dátami v0.1, bez combatu):

| # | Feature | Prečo práve tu |
|---|---|---|
| 22 | Market Intel Beacons | rieši, že skripty bežia iba na načítaných svetoch; bez neho sú ceny mimo aktuálnej stanice zastarané |
| 15 | Galactic Almanac | predpoveď na 3 dni z plánovaných konvojov a decay, najčistejší prejav transparent depth |
| 23 | Sector Chronicle | jediný návrh, ktorý priamo napĺňa pillar Emergent Storytelling |
| 01 | Trade Route Planner | lacný ScriptPane nad trade flows |
| 04 | Price History Ticker | história cien s limitom 14 dní per stanica |
| 05 | Faction Standing & Perks | rozširuje vanilla/FU reputáciu, neduplikuje |
| 07 | Regional Heat | iba abstraktný modifikátor, entity až v1.0 |
| 11 | Station Specialization Drift | 30-dňový vážený priemer toku per kategória |
| 12 | Tariffs & Embargoes | prvá utility akcia frakcie s priamym dopadom na cenu |
| 16 | Migration Flows | populácia ako multiplikátor turnoveru, most medzi blokádou a vplyvom |
| 20 | Industrial Chains | výrobné reťazce v JSON, dôvod „chýba ore“ |
| 02 | Dynamic Contract Board | iba šablóny z existujúcich eventov, bez quest generátora; rozšírenie: jedna nástenka všetkých zákaziek a zákazky zo stavu galaxie s riadkom „Prečo“ (`docs/quests-bosses-arenas.md`, Q0 implementované, checklist 27) |
| 13 | Colony Demand | prvá fáza: tenanti generujú dopyt, bez vlastného trade postu |
| 18 | Station Siege & Relief | prvá fáza: timer, kapitulácia, relief kontrakty |
| 26 | Bosses | privolateľní bossovia z bety (Iron Beacon, Inactive Robot, Decoy Princess) a vojnový veliteľ ako frakčná zákazka; `docs/bosses.md` |
| 27 | Gang Networks | trvalé gangy s územím, intel ako fog of war, postupné oslabovanie, konkrétna podoba 07; `docs/gang-networks.md` |
| 25 | Bounty Integration | rozšírenie vanilla bounty systému (Peacekeeper Station, `quests/bounty/`), nie náhrada: dokončená bounty na cieľ spätý s frakciou je event v Galaxy Event Log (vplyv, Regional Heat, cena na stanici, napr. zničený pirátsky gang uvoľní blokádu); frakčné udalosti pridávajú na nástenku vlastné zákazky (blokáda → bounty na blokujúcu loď), dôvod ceny ukáže „bounty Peacekeeperov“; hook cez dokončenie questu, bez zásahu do FU |

Otvorená otázka v0.5, **OpenStarbound fast path**: OSB má `root.setModStorage` (4 MiB per mod, serverové universe úložisko), `world.isServer()`, `onLoad` asset skripty a `.patch.lua`. Môže dať backend S-D pre universe stav a jednoduchší český preklad. Podmienka: vanilla cesta ostáva povinná, OSB sa deteguje za behu. Fakty a test plan v `docs/m4-decision-options.md` 2.6, zadanie pre lokálnu session v `docs/tasks/local-agent-openstarbound.md`. Vlastný fork enginu je mimo rozsahu (CLAUDE.md), pri reálnej potrebe engine funkcie je cesta PR do OpenStarboundu.

#### Nápady autora a Clauda (2026-12-31), priradenie k existujúcim features

Po spustení hlavnej slučky (hráčov obchod hýbe trhom, `docs/player-trade-loop.md`) sú toto kandidáti s najväčším prínosom pre
„rozhodnem sa → galaxia zareaguje → vidím prečo“. Väčšina už má číslo, tu je poradie a väzba:

| Nápad | Feature | Verzia | Poznámka |
|---|---|---|---|
| Zmluvy na dodávky (stanica v nedostatku vypíše zákazku, dopad na cenu aj frakciu) | 02 Dynamic Contract Board | v0.5 | top 1, návrh `docs/delivery-contracts.md` |
| Reputácia u frakcie s čitateľným dôvodom (zľavy, clo, odmietnutie) | 05 Faction Standing & Perks | v0.5 | top 2, návrh `docs/faction-reputation.md` (schválený 2026-12-31) |
| Elektrická sieť v engine (priority, výpadky, panel siete), väzba na ceny paliva | 28 Power Grid | v1.0 | najprv meranie G0; návrh `docs/power-grid-pipes.md` (schválený 2026-12-31) |
| Silové polia (obrana proti nájazdom), neskôr kopule | 29 Force Fields | v1.0 / v2.0 | `docs/power-grid-pipes.md` 8 |
| Fluidné potrubia a pokročilá teraformácia (stav planéty: atmosféra, teplota, voda) | 30 Pipes & Terraforming | v2.0+ | `docs/power-grid-pipes.md` 6–7; teraformácia `docs/terraforming.md` (schválený 2026-12-31, T0 prieskum skôr) |
| Útok na stanicu: prevzatie stanice silou (podmienky, sila obrany s dôvodmi, vlny a riadiaci bod **priamo na skutočnej stanici** s uspatím obyvateľov F64 a zálohou sveta F66, instancia iba ako náhrada; okupácia s nepokojmi a posádkou, reakcie frakcií), alternatíva k pokojnej ceste vplyvu | 34 Player Power (rozšírenie) | v1.0 (A0 hneď po P1, A1 s P2; A2 v1.0+, A3 v2.0) | návrh `docs/station-assault.md` (2027-01-01, v1.1 boj na stanici, schválený); **A0 implementované** (2027-01-01, PR čaká na in-game test P1, checklist blok 24; bez náhradnej inštancie, bez F64/F66 útok odmietne) |
| Dobývanie a obrana planét: osady a základne frakcií na planétach ako miesta s vlastníkom, dobytie na skutočnej planéte tým istým bojiskom, okupácia, vlastníctvo planéty (tribút, dodávky, moc, kvadrant), štít kolónie (F20) a planetárny štít proti obliehaniu a bombardovaniu, obrana cez nájazdy | 34 Player Power (rozšírenie) | v1.0 (PC0 po A0, PC1 s P2; PC2 v1.0+, PC3 v2.0) | návrh `docs/planet-conquest.md` (2027-01-01) |
| Mocnosť hráčov: vplyv firmy, prevzatie staníc, kvadranty, flotila z veliteľského pultu, ťažobné základne a plošiny | 34 Player Power | v1.0 (P3 v1.0+/v2.0) | `docs/player-power.md` (schválený 2026-12-31); **priorita autora od 2027-01-01**; P0 (vplyv, prevzatie) a P1 (vlastník, clo, krivda, reakcie frakcií C1–C9, kvadranty) implementované, čakajú in-game test (checklist 15, 22); P2 flotila (lode, posádka, dôstojníci, údržba z knihy, rozkazy Eskorta / Hliadka / Preprava / Stráž / Blokáda / Návrat, Velitelský pult) implementovaná na vetve `claude/player-power-p2` (PR, zlúčenie po teste P1, checklist 24, KI-068) |
| Graf ceny v termináli s udalosťami na osi | 04 Price History Ticker | v0.5 | top 3 |
| Predpoveď na 3 dni (konvoje, nedostatok, blokády, smer ceny) v záložke Výhled | 15 Galactic Almanac | v0.5 | návrh `docs/galactic-almanac.md` (schválený 2026-12-31) |
| Informácie ako tovar, ceny vzdialených staníc zastarávajú | 22 Market Intel Beacons | v0.5 | |
| Výroba FU v trhu (ruda → tyč → zbroj) | 20 Industrial Chains | v0.5 | |
| Ranné správy stanice: čo sa zmenilo od poslednej návštevy | 23 Sector Chronicle (pohľad na denník) | v0.5 | nové, malé, nad denníkom |
| Vlastný sklad / pobočka, NPC predáva za hráča | 03 Player Trade Post | v1.0 | |
| Spoločná firma co-op skupiny (pokladnica, sklady, zmluvy, kto čo zarobil) | 24 Trading Company | v1.0 | |
| Diplomatické udalosti s voľbou hráča | 17 Diplomatic Envoy | v1.0 | |
| Klebety na staniciach: NPC hovoria, čo sa deje v okolí (z denníka) | 23 Sector Chronicle | v0.5 | nápad autora 2026-12-31, malé, nad denníkom |
| Eskorta konvojov: zákazka doprevadiť konvoj, prepad zdraží tovar | 31 Convoy Escort | v0.5 | fáza A hotová; fáza B „Pripojiť sa“ `docs/convoy-escort-b.md` (schválený 2026-12-31) |
| Pašovanie a čierny trh: zakázaný tovar, colné kontroly frakcií, blokáda ako príležitosť, čierny trh ovládaný gangom | 32 Smuggling & Black Market | v1.0 | návrh `docs/smuggling.md` (schválený 2026-12-31), väzba na 12 clá, 27 gangy |
| Obchodné trasy vlastnými loďami medzi kolóniami a stanicami | 24 Trading Company / 03 | v1.0 | nápad autora 2026-12-31 |
| Orbitálne udalosti: SOS signály, vraky s časovým limitom, anomálie ako zákazky a záznamy v denníku | 33 Orbital Events | v1.0 | `docs/orbital-events.md`; O0 (kostra a sondy) hotové 2027-01-01, checklist blok 28 |
| Reštaurácia nad varením FU: NPC kolónie a stanice kupujú jedlá FU, dopyt podľa ekonomiky | 13 Colony Demand (rozšírenie) | v1.0 | nadstavba, varenie ostáva FU |
| Zajatie živého cieľa bounty (väzenie na stanici, vyššia odmena; zachytenie cez FU) | 25 Bounty (v2) | v1.0+ | nadstavba, nie nové zbrane |
| Arény a preteky ako udalosti gangov/frakcií so stávkami | 27 / 17 | v2.0 | obsah navyše |
| Ťažobné plošiny a vlastná stanica | 20 Industrial Chains / nové | v2.0 | |
| Mapa galaxie s vrstvami (frakcie, konflikty, obchod, ceny) | nová feature, `docs/galaxy-map.md` | v1.0 | veľký cieľ, engine F14+ |
| Pomenované sektory (vesmír rozdelený na pomenované oblasti, napr. „Apexské pohraničí“, každá s vlastnými frakciami, cenami a nebezpečenstvom; správa pri vstupe; na mape ako územia) | nová feature, stavia na regiónoch vplyvu (FIS), mape galaxie (28) a denníku | v1.0 | dátová vrstva modu, bez zmeny enginu; náhrada za „viac galaxií“, ktoré engine nepozná a neodporúčame ich (2026-12-31); **S0 a S1 implementované 2027-01-01** (mená, vlastník, titul, rádio, záložka Sektor, tooltip; blok 26 checklistu), S2 mapa a S3 rysy ostávajú |
| Obsah viditeľný vo svete: frakčné stanice, NPC, vlajky, náklad, objekty firmy, doklady, knihy; pravidlá kompatibility s FU pre obsah | nová (obsahová fáza C0–C4) | v0.5 (C0–C3), C4 v1.0 | návrh `docs/content-v05.md` (2027-01-01) |

Platí brzda (`CLAUDE.md`): každý z nich až po overení hlavnej slučky v hre a s vlastným návrhovým dokumentom.

### v1.0 – „Feature-complete platforma“
**Cieľ**: combat uzavrie slučku ekonomika ↔ vplyv ↔ boj. Public Lua hooky.

Jadro: modulárny vesmírny combat nad mech frameworkom a space encounter instancami, boarding v existujúcom combat engine, personality modifiers (Aggressor, Trader, Isolationist, Opportunist, Defender), hooky `onPriceCalculated`, `onFactionDecision`, `onShipModuleInstalled`.

08 NPC Base Raids fázy A+B (`docs/raids.md`). Features závislé na combate alebo na trade poste: 03 Player Trade Post, 06 Blockade Running, 09 Crew Roster & Officers, 10 Insurance & Salvage, 14 Letters of Marque, 17 Diplomatic Envoy, 19 Wanted Level & Bounty Hunters, 21 Ship Wear & Dock Services, 24 Trading Company, plné verzie 13 a 18.

28 Galaxy Map Layers (`docs/galaxy-map.md`, návrh 2026-12-31): vrstvy v navigačnej konzole lode (Frakce, Konflikty, Obchod, Ceny, Nebezpečí, Moje stopy) v pixelovom štýle vanilla konzoly; **P1 Frakce + Konflikty a P2 Obchod + Ceny sú cieľ v1.0**, P3 Nebezpečí + Moje stopy po v1.0 (po 27 a 07). Engine: fork F14 (retained vrstvy canvasu), bez F14 Lua fallback. Mockup `prototypes/visual-mockup/render_galaxy_map.py` (sheet 5).

Bounties vo v1.0 (rozšírenie 25): frakčná AI generuje „wanted“ ciele z vlastných konfliktov (väzba na 14 Letters of Marque a 19), lodné a boarding bounty nad novým combatom, odmeny vo frakčnej reputácii a perkoch; vo v2.0+ ciele s pamäťou (utečený cieľ sa vráti, gang sa pomstí). Nápad autora 2026-12-13, autor chce mechaniku rozšíriť.

### v2.0+ – „Dlhá pamäť“
Goals/agendas frakcií, inter-faction memory, 08 NPC Base Raids fázy C+D (boss-veliteľ, spojenci, opevnenie, F10), prípadne Steam Workshop.

Poznámka: 08 NPC Base Raids fázy A+B (hrozba, živé vlny) sú presunuté do v1.0 (`docs/raids.md`, rozhodnutie 2026-12-13).

### Jazyky

Hlavný mod má od v0.1 jazykovú vrstvu: kód pracuje s kľúčmi, texty sú v `mod/configs/lang/<jazyk>.config` (en, sk, cs). Nový jazyk je jeden JSON. Default je angličtina, hráč prepína tlačidlom v termináli, voľba sa drží v player property. Či vanilla font vykreslí diakritiku, overí test fontu po Seed demo (M3); ak nie, mod dodá vlastný font.

**Český preklad Frackin' Universe** je samostatný companion mod `mod_fu_cs/` v tom istom repozitári, generovaný z prekladovej tabuľky nástrojom `tools/fu_i18n/`. Má vlastnú roadmapu T0–T3 v `docs/fu-translation-cs.md`; beží paralelne s v0.1 a nie je podmienkou žiadnej verzie hlavného modu.

### Vlastné itemy a objekty

Mod má vlastné itemy, ale až tam, kde ich systém potrebuje. Žiadny z nich neprepisuje existujúce FU zbrane ani balans, lodné moduly sú nová kategória.

| Item / objekt | Typ | Verzia | Systém |
|---|---|---|---|
| `sb2_market` terminál | objekt na stanici | v0.1 (hotový, placeholder sprite) | DPS, FIS záložka |
| Intel Beacon | objekt, položí sa na stanici | v0.5 | 22 Market Intel Beacons |
| Trade Ledger (PDA) | ručný item, otvorí mapu sektora a almanach | v0.5 | 01, 15 |
| Trade Post Core | objekt, z kolónie urobí market node | v1.0 | 03 Player Trade Post |
| Lodné trupy (Kestrel, Condor, Albatros) | item s počtom slotov podľa FU tieru | v1.0 | combat |
| Zbrane: Railcannon, Flak, Laser | lodný modul, slot zbraň | v1.0 | combat, 21 Ship Wear |
| Obrana: Deflector, Armor Plating, ECM | lodný modul, slot štít / systém | v1.0 | combat |
| Boarding Clamp | lodný modul, slot systém | v1.0 | boarding |
| Staničný turret | obranný objekt pre vlastný trade post | v2.0+ | 08 NPC Base Raids |

Každý modul je JSON (`mod/items/ship_modules/*.item`) s HP, odberom energie a opotrebením, aby tretie strany pridali vlastné bez Lua. Vizuál je v `prototypes/visual-mockup/`, obrazovky 05 a 06.

---

## 3. v0.1 rozpad na pracovné balíky

Poradie je dané závislosťami, nie preferenciou. Dve veci blokujú všetko ostatné a obe sú v rukách autora, lebo agenti nevedia spustiť Starbound.

| # | Balík | Stav | Blokuje ho | Kto |
|---|---|---|---|---|
| M0 | Prototypy Q1/Q2 (universe storage) a Q3 (merchant ceny), výsledky do economy docu sekcie 10 | **hotové** (vanilla Q1/Q2 2026-12-13, Q1d mod storage na forku 6/6) | nič, 30 až 60 minút v hre | autor |
| M1 | `docs/trade-flow-v01.md`: scheduler konvojov, inbox, znamienko trade flow (rozhodnuté: príchod znižuje cenu) | **hotové** | – | agent |
| M2 | `sb2_faction_rules.lua` + `sb2_faction_state.lua` + `sb2_factions.config`, testy podľa influence 9.1; jazyková vrstva `sb2_i18n` | **hotové** | – | agent |
| M3 | In-game test terminálu `sb2_market` | **čaká** | M0 nie, stačí nainštalovať mod | autor |
| M4 | Revízia economy docu v2: 4.2, 5.1, 5.3, 6.5, 9.2 podľa M0 | **rozhodnuté**: S-D (mod storage na forku), S-B zostáva fallback na vanille | M0 | agent |
| M5 | Universe backend + day tick host + `sb2_economy_day` | **hotové v PR** (#2 backend, #3 universe tick, #6 napojenie), čaká in-game test | M0, M4 | agent |
| M6 | Merchant hook (tvar podľa Q3), fallback cez terminál | **hotové v PR** #8 (NPC a 24 objektov, F1 výkupné ceny a dôvod), čaká in-game test | M0, M4 | agent |
| M7 | `sb2_trade_flow.lua` scheduler podľa M1, napojený na day tick | čisté jadro **hotové** (62 kontrol), napojenie na day tick čaká | M1, M5 | agent |
| M8 | FIS napojené na storage a DPS (blokáda ako event), sféry v termináli | čisté jadro `sb2_faction_economy` **hotové** (blokáda, vojna); záložka Frakcie v termináli `sb2_market` **hotová** (`sb2_faction_view`, `sb2_faction_panel`, demo dáta); napojenie na storage čaká | M2, M5 | agent |
| M9 | `KNOWN_ISSUES.md` (založený), 10-hodinový playtest proti definition of done | nie | M5–M8 | autor |

### Engine fork (paralelná vetva E, rozhodnutie 2026-12-12)

| Balík | Obsah | Stav | Blokuje | Kto |
|---|---|---|---|---|
| E0 | OpenStarbound nainštalovaný u autora, test Q1d (`root.setModStorage` scope, limit, reload, vanilla klient na OSB serveri) | zadanie `docs/tasks/local-agent-openstarbound.md` | – | autor + lokálny agent |
| E1 | Fork `DonPerinon/openstarbound` (založený 2026-12-12), lokálny build (Windows), CI build z GitHub Actions | zadanie `docs/tasks/engine/01-build-ci.md` | – | autor (build) + lokálny agent (CI) |
| E2 | Backend `mod_storage` v `sb2_storage` (S-D), universe tick ako OSB skriptový kontext (F2 existuje upstream), F1 merchant ceny vo forku, preklad cez asset skripty | zadania `docs/tasks/engine/02..05` (paralelné vetvy) | E0 (fakty), E1 (build) | lokálni agenti + autor |
| E3 | Release balík: engine fork + `sb2` + `sb2_fu_cs` v jednom zipe s inštalačným návodom pre skupinku (`tools/release.py --engine`) | nie | E2 | agent |

Vanilla cesta S-B (M5 host glue) sa dokončí, lebo už existuje a slúži ako fallback; nové engine-závislé features po E2 už vanilla fallback mať nemusia.
| T0 | Nástroj `tools/fu_i18n/` (extrakcia, generovanie patchov, test), skeleton `mod_fu_cs/` | **hotové** | – | agent |
| T1 | Prvá extrakcia nad reálnymi FU assetmi, tabuľka `translations/fu_cs.json`, glosár, preklad názvov | draft hotový (in-game kontrola čaká) | – | autor + agent |
| T2 | Popisy itemov a rasové popisy (27 903 položiek) | draft hotový | – | agent |
| T3 | Questy, codex, rádio, statusy, UI (3 173 položiek) | draft hotový | – | agent |
| T3b | Rozšírená extrakcia FU: dialógy, codex, UI, S.A.I.L. (+9 063 položiek, FU spolu 50 432) | draft hotový (lokálna session) | – | autor + agent |
| T4 | Základná hra `vanilla_cs.json` (40 657), Arcana (10 325), Elithian Races (21 559); UTF-8 S.A.I.L. typer | draft hotový (lokálna session) | – | autor + agent |
| T5 | Korektúra (UI, questy, S.A.I.L., dialógy, kódex, popisy, názvy), tooltipy a kategórie, české texty v Lua kópiách FU (7 súborov), dohodnuté pojmy v glosári | **hotové** ako draft; rasové popisy objektov (~26 500) bez korektúry | – | agent |
| T6 | In-game kontrola prekladu, rozhodnutia v `translations/review_cs.md`, prepnutie na `done` | čaká | – | autor |

M1, M2, T0 a celý preklad T1–T3 (draft) sú hotové. Čo ide hneď: M0 a M3 (autor) a in-game kontrola prekladu (`install`). Všetko ostatné stojí za M0.

---

## 4. Kde začneme

**Odporúčanie (aktualizované 2026-12-12): M1, M2, M3 (terminál beží v hre, KI-001 opravená), čisté jadrá M5/M7/M8 a celý preklad T0–T4 draft sú hotové. Všetko, čo sa dá napísať bez engine výsledkov, je napísané. Jediný blokátor v0.1 je M0: prototypy Q1/Q2 a Q3. Bez nich sa nedá vybrať universe backend ani domov day ticku, a M4 až M8 ostávajú čisté moduly bez napojenia na hru.**

Dôvod: v0.1 má štyri systémy a všetky štyri majú jadro s testami (723 kontrol). Chýba iba engine vrstva: kde žije universe state, kto volá `sb2_economy_day.run` raz za deň a ako sa cena dostane k obchodníkovi. To sú presne otázky Q1, Q2 a Q3. Kroky 3 a 4 nižšie sú splnené a ostávajú ako záznam.

Konkrétne kroky:

1. **Autor, M0**: nainštalovať `prototypes/q1_q2_storage_test/` a `prototypes/q3_merchant_price_test/` podľa ich README, spustiť, poslať riadky logu s prefixmi `[SB2_TEST_Q1]`, `[SB2_TEST_Q2]`, `[SB2_TEST_Q3]`. Z Q3 kroku 3 aj cestu k súboru a funkciu, kde vanilla NPC skladá `OpenMerchantInterface`.
2. **Autor, M3**: nainštalovať `mod/` ako `mods/sb2/`, `/admin`, `/spawnitem sb2_market`, Seed demo, poslať prípadné `[SB2_MARKET` riadky.
3. **Agent, M1**: `docs/trade-flow-v01.md` v štruktúre economy docu: ciele, mechaniky, dátové štruktúry, edge cases, test plan, otvorené otázky. Rozhodnutie o znamienku navrhnuť, autor potvrdí.
4. **Agent, M2**: `sb2_faction_rules.lua` a `sb2_faction_state.lua` s testami, `mod/configs/sb2_factions.config` podľa influence docu sekcie 5.
5. Po M0: M4 až M8 v uvedenom poradí, každý balík samostatný commit s test planom.

Čo zámerne nerobíme pred v0.1: žiadna feature z v0.5 tabuľky, žiadny sprite okrem placeholderov, žiadny MODDING.md. Scope creep je najväčšie riziko projektu s jedným autorom.

---

Postup in-game testov na jeden príkaz (inštalácia, log, extrakcia FU): `docs/local-testing.md`.
Release balík (oba mody ako `.pak` cez `asset_packer`, inak zip): `python3 tools/release.py --version X.Y.Z`; Workshop upload je ručný krok až vo v1.0.

## Status

- **Verzia dokumentu**: v1
- **Dátum**: 2026-12-11
- **Stav v0.1**: DPS jadro, terminál, FIS pravidlá a jazyková vrstva hotové (čisté Lua, mimo hry); trade flow má design doc; engine integrácia blokovaná na prototypoch M0. Companion mod FU česky: T0 hotové
