# Mocnosť hráčov (`sb2_power`, `sb2_fleet`) – Design Document (feature 34 Player Power, návrh čísla; jadro v1.0)

Firma co-op skupiny (`docs/trading-company.md`) prestane byť iba pokladnicou a stane sa **politickou mocnosťou galaxie**. Obchodom, zmluvami, eskortami a investíciami rastie jej vplyv na staniciach rovnako, ako rastie vplyv NPC frakcií. Nad prahom firma stanicu prevezme: nastaví clo a vývoz a príjem ide do pokladnice. Frakcie reagujú čitateľne (clo, blokáda, vojna, najatý gang, ponuka aliancie) a dominantnú firmu v kvadrante musia rešpektovať; slabé sa pridajú alebo ustúpia. Firma má flotilu, ktorej **nevelí ako RTS**: z veliteľského pultu dáva lodiam a skupinám lodí rozkazy (eskorta trasy, hliadka, blokáda, preprava, stráž), výsledok počíta galaxia so šancami a pomenovanými dôvodmi ako pri konvojoch, hlásenia chodia rádiom a do Deníka. Keď sa strhne boj, hráč môže kliknúť **„Pripojiť sa“** a bojovať osobne v 2D.

Rozhodnutia autora z 2026-12-31 (zadanie tohto dokumentu): firma ako mocnosť s vplyvom a prevzatím staníc, vlastníctvo hút a tovární v reťazcoch, reakcie frakcií, vlastníctvo kvadrantov s farbou firmy na mape, flotila z veliteľského pultu bez RTS (pravidlo zapísané v `CLAUDE.md` a `docs/vision.md`), veľkosť flotily podľa moci (2–3 lode malá firma, 10–15 dominantná), cena lodí, typy lodí, limit a posádka. Mockup: https://claude.ai/artifact/AfGmx9RvE57ZcvNhF2GmGm (záložka Územie: Fenrir Hub Apex 46 % proti firme 41 %, prah 50 %, dôvody po dňoch; záložka Flotila: tri lode s jedným rozkazom; eskortný rozkaz so šancami 74 % / 17 % / 9 % a riadkami dôvodov; reťaz následkov v Deníku).

**Doplnok autora z 2026-12-31 (2. kolo): ťažobné holdingy firmy.** Firma môže ťažiť dvoma spôsobmi: **planetárna ťažobná základňa** (hráč ju postaví z FU strojov napojených na sieť F17, mod ju zaregistruje malým objektom `sb2_mining_claim`) a **orbitálna ťažobná plošina** (kúpi sa a umiestni do systému s ložiskom, ťaží denne bez hráča, potrebuje posádku a palivo, rudu odváža nákladná loď flotily). Obe sú zdroj peňazí, ponuky rudy v regióne, vplyvu a moci P a zároveň cieľ krivdy frakcií, gangov a nájazdov. Kvôli nim sa revidujú limity flotily, prahy úrovní a ceny lodí. Celý návrh je v **sekcii 25**; zmenené čísla sú v 7.3, 9.1, 9.3 a 16.1–16.2 označené „(rev. 25)“.

Inšpirácia: Stellaris (vplyv a nárok na systém ako číslo s dôvodmi, ponuky paktov), X4 (vlastné lode s rozkazmi, nie s mikromanažmentom; ťažobné stanice a zberné lode), EVE (suverenita nad systémami, údržba ako stály tlak na pokladnicu; ťažba v nulsec ako lákavý cieľ).

Súvisiace: `docs/vision.md` (pravidlo flotily, bez PvP), `docs/trading-company.md` (firma, pokladnica, kniha, sklady, roly), `docs/influence-system.md` (tabuľka vplyvu, R1–R6, normalizácia, `applyExternal`), `docs/faction-reputation.md` (úrovne, cenové riadky, reputácia skupiny = priemer členov), `docs/convoy-escort.md` (model rizika, `sb2_convoy_risk`, instancia stretnutia, `sb2_wave_core`), `docs/raids.md` (holdingy, nepriateľstvo, spojenci), `docs/gang-networks.md` (gangy, žoldnieri, patrón, vendeta), `docs/industrial-chains.md` (roly staníc z `exports`, `chain_input`, `chain_cause`), `docs/galaxy-map.md` (vrstvy konzoly, F14), `docs/delivery-contracts.md` (vplyv vydavateľa pri uzavretí), `docs/trade-flow-v01.md` (scheduler konvojov), `docs/economy-system.md` (vrstvy ceny), `docs/event-log.md` (denník, príčiny), `docs/coop-mirror.md` (F4), `docs/engine-fork.md` (nové riadky od F44; ťažba F52–F53), `docs/roadmap.md` (riadok „Pomenované sektory“, riadok 108 vlastné lode, riadok 113 ťažobné plošiny), `docs/power-grid-pipes.md` (F17 sieť, F19 potrubia, F20 polia), `docs/terraforming.md` (spotreba zo siete, vzor projektu na svete hráča), `docs/convoy-escort-b.md` (šablóna `sb2_enc_station` pre obranu plošiny).

## Out of scope tohto dokumentu

- **RTS.** Žiadne ťahanie lodí po mape, žiadne formácie, žiadne priame riadenie boja lodí. Lode dostanú rozkaz na deň až niekoľko dní, výsledok je hod so zobrazenou šancou. Osobne hrá iba hráč, keď sa pripojí (sekcia 11).
- **PvP a súperiace firmy.** Jedna firma na vesmír (`trading-company.md` otázka 1). Celá skupina je jedna mocnosť proti NPC frakciám a gangom.
- **Vesmírny súboj loď proti lodi** (Tactical Space Combat, v1.0 jadro). Osobný boj „Pripojiť sa“ používa do jeho príchodu pozemnú/dokovú instanciu z eskorty. Keď combat príde, stretnutie sa preň iba prepne.
- **Stavba vlastnej obchodnej stanice** (v2.0, `roadmap.md` 113). Tu firma vlastní existujúce ekonomické stanice. **Ťažobné plošiny a základne sú od 2. kola v rozsahu** (sekcia 25), vlastná stanica s obchodníkmi nie.
- **Nové ťažobné stroje.** Planetárna základňa sa stavia výhradne z FU strojov (kameňolomy kheAA, drvič, triedič, extrakčné laboratóriá, kvantový extraktor); mod pridáva iba registračný objekt.
- **Simulácia nenačítaných svetov.** Stroje FU bežia iba v načítanom svete; výroba bez hráča je abstraktný odhad z nameraného výkonu (25.3), nie udržiavanie chunkov pri živote.
- **Pomenované sektory ako obsah** (mená, správa pri vstupe). Tento doc iba definuje, čo vlastníctvo kvadrantu potrebuje, a do príchodu sektorov používa mriežkový náhradník (7.1).
- **Prepis FU.** Žiadna zmena FU staníc, posádky, lodí BYOS, cien ani receptov.

---

## 1. Ciele

| Cieľ | Princíp |
|---|---|
| Firma súperí o stanice tým istým číslom ako frakcie (vplyv 0–1 v tej istej tabuľke) a každý posun má riadok dôvodu („+0,9 % obchod členov“, „+2,3 % zmluva na obväzy“) | Transparent depth, FU-native (nie paralelný svet) |
| Prevzatie a strata stanice majú pevné prahy s hysterézou a predpoveď („pri tomto tempe prevzatie o ~4 dni“) | čitateľnosť, žiadne blikanie |
| Vlastnená stanica je páka na ekonomiku (clo, vývoz, embargo), nie iba trofej; efekt ide cez existujúce cenové vrstvy s dôvodom | Living Economy, Emergent storytelling |
| Frakcie reagujú pravidlami s poradím a prahmi, ktoré hráč vidí v paneli frakcie | Faction AI musí byť čitateľná |
| Flotila bez mikromanažmentu: rozkaz, šanca, hlásenie; voliteľne osobný boj | pravidlo flotily (vision.md, 2026-12-31) |
| Peniaze firmy majú stály odtok (údržba lodí, posádka, správa staníc) a stály prítok (príjem území); dominancia je zisková, vojna ju dostane do mínusu | EVE-like tlak, zmysel pokladnice |
| SP funguje s firmou jedného hráča; co-op má jednu mocnosť, všetko v knihe | SP-first, co-op compatible |
| Denný krok, žiadny per-frame kód; stav ≤ 160 KiB | Performance < 1 ms |
| Typy lodí, ceny, prahy, pravidlá reakcií v JSON so `schema_version` | Data-driven, modovateľnosť |

**Nie je cieľom:** vyhrať galaxiu. Firma nemôže vlastniť všetko: údržba rastie, frakcie sa spájajú proti rozpínavosti a stanice bez starostlivosti vplyv strácajú.

---

## 2. Čo už existuje a čo z toho vyplýva

### 2.1 Vanilla a FU (grep 2026-12-31 v `C:\Users\rasti\sb_vanilla_unpacked` a `C:\Users\rasti\fu_unpacked`)

| Čo | Kde | Záver |
|---|---|---|
| Posádka hráča: verbovaní NPC (`recruitSpawner`, `storage.recruits`, `shipCrew`), limit `player.shipUpgrades().crewSize` (vanilla lode 2 → 4 …), bonusy podľa roly (`crewbenefits.lua`) | `scripts/companions/player.lua:52`, `recruitspawner.lua`, `ships/*/*.structure` | posádka žije v skripte hráča, nie vo vesmíre. **Nepresúvame ju.** Flotila má vlastnú abstraktnú posádku (9.4); vyslanie vanilla člena posádky za dôstojníka je až P3 po sonde (9.5, F46) |
| Typy posádky vanilla: `crewmembersoldier`… (`crewmember`, `crewmemberengineer`, `crewmembermechanic`, `crewmembermedic`, `crewmemberjanitor`, `crewmembertailor`, `crewmemberchemist*`, `crewmemberoutlaw`, `crewmemberpenguinmerc`) | `npcs/crew/*.npctype` | mená rolí dôstojníkov preberáme z vanilly (vojak, inžinier, mechanik, medik), aby boli hráčovi známe |
| FU pridáva ~60 typov posádky vrátane najímateľných na vojenskej vesmírnej stanici hráča: `crewmember_spacestationmercenary`, `_captain`, `_commander`, `_warmonger`, `_assassin`, `_devastator`, **5 000 px**, jeden na kapitána | `fu_unpacked/interface/scripted/spaceStation/spaceStationData.config:92–97`, `spaceStation.lua:596` | FU už určuje cenu „najatého bojovníka“ (5 000 px); cena dôstojníka flotily sa na ňu viaže (9.5). FU stanicu nemeníme; je vhodné miesto pre veliteľský pult (12.1) |
| FU BYOS lode, `crewSize` z objektov (`fu_crewbed*`, `fu_shipstatmodifier.lua`) | `fu_unpacked/objects/ship/` | lode hráča a ich kapacita posádky ostávajú FU; flotila firmy nie sú lode hráča, ale záznamy v stave galaxie |
| Pohyblivé objekty systému (`pirateship`) s warpom do instancie | `system_objects.config` | vzor pre budúce zobrazenie lodí firmy v systéme (F25 + F44) |
| Frakcie, vojny, vlastníctvo staníc | – | vanilla ani FU nemajú hráčsku mocnosť ani vlastníctvo staníc; nič neduplikujeme |
| Ťažobné stroje FU (grep 2026-12-31): kameňolomy kheAA `network_quarry` (meď), `…iron`, `…titanium`, `…densinium`, `…ultra` (`kheAA_excavatorRate` 1 / 3 / 6 / 12 / 32, priestor 24×36 až 128×128, **bez elektriny**, zapína ich drôt cez `transferUtil.powerLevel`, výstup do siete kheAA); spracovanie **na elektrinu**: `fu_rockcrusher` 30 W, `isn_powdersifter` 40 W, `extractionlab` 10 J/extrakcia, `extractionlabadv` 30 J, `quantumextractor` 60 J; bez elektriny `fu_woodensifter`; plyny/kvapaliny `isn_atmoscondenser` 50 J/2 s, `fu_liquidcondenser` 15 W, čerpadlá `kheAA_pump*` | `fu_unpacked/objects/kheAA/kheAA_quarry/*.object`, `scripts/kheAA/excavatorCommon.lua`, `objects/power/fu_rockcrusher/`, `isn_powdersifter/`, `quantumextractor/`, `objects/crafting/extractionlab*/`, recepty `objects/generic/centrifuge_recipes.config` (`itemMapRocks`, `itemMapPowder`) | planetárna základňa = tieto stroje + sieť kheAA + naša registrácia (25.2). Kameňolom je konečný (vyťaží svoj obdĺžnik) a nejde cez FU elektrinu; výpadok siete teda zastaví **spracovanie** (drvič, triedič, extraktory), nie kopanie. Toto rozlíšenie musí UI povedať (25.4) |

### 2.2 Náš mod

| Súčasť | Čo dáva mocnosti | Stav |
|---|---|---|
| FIS (`sb2_faction_state`, `sb2_faction_rules`) | tabuľka `influence[station][faction]`, normalizácia na súčet ≤ 1, `sphereOwner`, `applyExternal` s idempotenciou `external_applied` (FIS je jediný zapisovateľ) | kód |
| Firma (`trading-company.md`) | jedna firma, členovia (uuid), zakladateľ, pokladnica `pool`, append-only kniha, autor operácie zo spojenia, zrkadlo `co` | návrh prijatý 2026-12-31 |
| `sb2_convoy_risk` | `compute(cfg, inputs)` so zdrojmi `gang`/`war`/`blockade`, `mainSource`, deterministický hod, riziko s riadkami dôvodov | kód (fáza A) |
| Eskorta B (`convoy-escort.md`) | instance world `sb2_convoy_escort`, dungeon `sb2_convoy_dock`, director + `sb2_wave_core`, token, integrita | návrh, bez kódu |
| Reputácia (05) | úrovne, cenový riadok podľa hráča v merchant hooku, reputácia skupiny = priemer aktívnych členov firmy | návrh prijatý |
| Zmluvy (02) | external report vplyvu vydavateľa pri uzavretí (`influence_issuer` 0,02 / 0,03) | kód (jadro v0.5) |
| Gangy (27), nájazdy (08) | územie, sila, archetyp `mercenaries` s patrónom, vendeta; holding, `hostility`, spojenci | návrh |
| Reťazce (20) | rola stanice z `exports` (baňa, huta, továreň), `chain_cause` s dôvodom | návrh |
| Mapa (28) | vrstvy Frakce/Konflikty/…, farby z configu, F14 | P0 kód |
| Event Log, `sb2_history` | typy, príčiny, kronika | kód |
| Elektrina F17 (`power-grid-pipes.md` 4) | sieť ako objekt v enginu, priority, brownout/blackout, `powerGrid.networkInfo`; FU stroje volajú to isté `power.consume` | vo forku, zapnutá |
| Potrubia F19, polia F20 | F19 voliteľne pre kvapalné/plynné ložiská (25.10), F20 modul poľa plošiny a pole na základni (zložka obrany) | v práci |
| Holding (`raids.md` 3), listina `sb2_colony_charter` | kotva základne: registrovať ťažbu sa dá iba na holdingu (25.2) | návrh |

**Dôsledok:** mocnosť je hlavne **nová strana v tabuľke vplyvu** plus pravidlá nad existujúcimi cenovými a konvojovými cestami. Flotila je nový stav, ale jej vyhodnotenie je `sb2_convoy_risk.compute` + súboj síl ako abstraktný nájazd (`raids.md` 7.3). Osobný boj je instancia eskorty.

---

## 3. Hráčska slučka

```
obchod / zmluvy / eskorty / investície ──► vplyv firmy na stanici (riadky dôvodov)
        ▲                                         │ nad prahom 2 dni
        │                                         ▼
príjem do pokladnice ◄── vlastnená stanica: clo, vývoz, embargo, príjem
        │                                         │
        ▼                                         ▼
lode, posádka, údržba ──► rozkazy flotily ──► reakcie frakcií (krivda → clo → blokáda → vojna / najatý gang / pakt / aliancia)
        ▲                       │                 │
        │                       ▼                 ▼
        └──── hlásenia, Deník ◄── výsledok so šancou, voliteľne „Pripojiť sa“ (osobný boj)
```

Typický večer skupinky (2 h hrania = 4 ekonomické dni):

1. Gamma vozí obväzy do Fenrir Hub (zmluva), Beta obchoduje. Záložka Územie: „Fenrir Hub: Apex 46 %, firma 41 % (+3,1 %/deň), prah 50 %, prevzatie o ~3 dni pri tomto tempe“.
2. Zakladateľ investuje 20 000 px z fondu: +2,7 %. Na druhý deň 51 % proti 43 %, ďalší deň znovu: **prevzatie**. Rádio, Deník, mapa ukáže systém vo farbe firmy.
3. Beta nastaví clo 15 % na dovoz: príjem do fondu, ale Apex má krivdu 0,64 a o deň blokuje Fenrir Hub. Titánová ruda +30 % s dôvodom „blokáda Apex“.
4. Na pulte: rozkaz „Stráž Fenrir Hub“ pre fregatu a ťažký krížnik, šanca 61 / 26 / 13 %. Kontakt s apexskou blokádou; Gamma klikne „Pripojiť sa“ a ubráni dok osobne. Blokáda po dvoch úspešných dňoch padne.
5. Apex najme Steel Snakes. Florani, vo vojne s Apexom, ponúknu firme alianciu. Skupinka rozhoduje.

---

## 4. Vplyv firmy

### 4.1 Kde vplyv žije: firma ako strana v tabuľke FIS (rozhodnutie návrhu, otázka 1)

| Možnosť | Za | Proti |
|---|---|---|
| **A. Firma je kľúč `@co` v `faction_state.influence[station]`** | jeden koláč pre všetkých, normalizácia FIS sama rieši súperenie (rast firmy tlačí ostatných dole a naopak), UI ukazuje „Apex 46 %, firma 41 %“ bez prepočtu | FIS musí kľúč s `@` tolerovať (4.1.1) |
| B. Vlastná tabuľka firmy mimo FIS | FIS bez zmeny | dve čísla, ktoré sa musia skladať (súčet môže byť > 1), dvojitá normalizácia, nečitateľné |

**Návrh: A.** Prefix `@` nemôže kolidovať s id frakcie (id frakcií sú `[a-z0-9_]`, validácia configu frakcií to vynúti). Firma nie je v `faction_state.factions`, takže pravidlá R1–R6 pre ňu nebežia. Vplyv firmy mení **iba FIS cez `applyExternal`** (`influence_deltas` s `faction = "@co"`), FIS ostáva jediný zapisovateľ.

#### 4.1.1 Aditívne zmeny FIS (bez bumpu schémy)

| Miesto | Zmena |
|---|---|
| validácia `sb2_factions.config` | id frakcie nesmie začínať `@` |
| `applyExternal` | prijme `faction = "@co"`, ak je mocnosť zapnutá; inak delta zahodená s warn raz za deň |
| normalizácia | bez zmeny, `@co` sa počíta do súčtu |
| `sphereOwner(fs, sid, fcfg)` | ignoruje kľúče s `@`; pre stanicu so značkou `known_stations[*].power_owner` vráti `nil` (NPC frakcia tam nemá sféru, kým stanicu drží firma) |
| nová `sphereOwnerAny(fs, sid, fcfg)` | ako dnes, ale vráti aj `@co` (pre UI, mapu, vydavateľa zmlúv na stanici firmy) |
| `trade_presence` | konvoje s `operator = "@co"` (preprava firmy, 10.1) sa počítajú ako prítomnosť `@co` |
| R4 (výber cieľa blokády) | stanice s `power_owner` nie sú kandidáti; NPC frakcia zasahuje firmu iba pravidlami C (sekcia 8) |

### 4.2 Zdroje vplyvu firmy (denne, na stanicu)

Výpočet robí `sb2_power_influence` v kroku 2c (16.7) a odovzdá FIS external report `power:<deň>` so zoznamom delt. Každá delta nesie kľúč dôvodu a parametre, aby UI ukázalo riadok.

| Zdroj (`power.src.<id>`) | Udalosť | Delta (default) | Denný strop na stanicu |
|---|---|---|---|
| `trade` | čistý objem obchodu členov na stanici (TradeReport, rovnaký „čistý objem“ ako reputácia 4.2) | +0,001 za 1 000 px | +0,010 |
| `contract` | uzavretá zmluva na dodávku, ku ktorej prispeli členovia | `0,75 × influence_issuer × podiel členov` (shortage 0,015, blockade relief 0,0225 pri 100 %) | +0,03 |
| `escort` | eskortná zákazka `won` s cieľom na stanici (člen účastník) | +0,010 | +0,02 |
| `fleet_escort` | deň rozkazu Eskorta s výsledkom `ok`/`damaged` | +0,004 na oboch koncoch trasy | – |
| `fleet_patrol` | deň rozkazu Hliadka `ok` | +0,002 na každej známej stanici kvadrantu | +0,006 |
| `fleet_guard` | deň rozkazu Stráž `ok` | +0,010 | – |
| `haul` | príchod prepravy firmy (10.1) | +0,005 | +0,015 |
| `invest` | investícia z pokladnice (4.4) | podľa ceny | +0,03 |
| `neglect` | žiadny kladný zdroj za `neglect_days` (5) | −0,010 (vlastnená stanica −0,005) | – |
| `besieged` | NPC blokáda stanice firmy (C2/C6) | −0,020 | – |
| `unpaid_garrison` | správa vlastnenej stanice nezaplatená (6.4) | −0,010 | – |
| `withdraw` | frakcia F ustupuje z kvadrantu firmy (C3) | F: −0,010 (nie firma) | – |
| `mining` | ťažba firmy dodaná na stanicu (predaj alebo ponuka zo základne/plošiny, 25.6) | +0,001 za 1 000 px hodnoty rudy | +0,006 |
| `mining_presence` | aktívna plošina alebo registrovaná základňa v systéme stanice | +0,002 | +0,004 |

NPC frakcie medzitým rastú po svojom (`w_trade × trade_presence`, do +0,04/deň). Firma teda musí na stanici **aktívne pôsobiť**, inak ju normalizácia a zanedbanie vrátia späť. Čísla sú odhad (otázka 2).

### 4.3 Príklad (deň 150, Fenrir Hub, tier 4)

| | Apex | firma `@co` | Ľudia | súčet |
|---|---|---|---|---|
| včera | 0,460 | 0,410 | 0,080 | 0,950 |
| Apex: konvoje 60 % príchodov | +0,024 | | | |
| firma: obchod členov 9 000 px | | +0,009 | | |
| firma: zmluva blockade relief, členovia 100 % | | +0,0225 | | |
| pred normalizáciou | 0,484 | 0,4415 | 0,080 | 1,0055 |
| po normalizácii (÷ 1,0055) | **0,481** | **0,439** | 0,080 | 1,000 |

Záložka Územie (mockup): „Fenrir Hub · Apex 48 % · firma 44 % · prah prevzatia 50 % · tempo +2,9 %/deň · Apex +2,4 %/deň“ a riadky dôvodov dňa. Bez investície by firma prah dobiehala pomaly, lebo Apex rastie tiež; to je zámer (stanica s živou frakciou je drahšia než opustená).

### 4.4 Investícia (pixel sink s klesajúcim výnosom)

```
cena za 0,01 vplyvu = invest_px_per_point (1 000) × tier stanice (1–6) × (1 + 2 × co_influence)
```

- Fenrir Hub (tier 4) pri 0,44: 1 000 × 4 × 1,88 = **7 520 px za 1 %**; denný strop +3 % (≈ 22 500 px).
- Platí sa z `pool` (riadok knihy `invest`, `ref = station:<id>`). Investovať sa dá na stanici, kde má firma ≥ `invest_min_influence` (0,05) alebo ktorú člen navštívil za posledných 14 dní (lazy pravidlo: neviditeľné stanice sa nekupujú).
- UI pred potvrdením: „20 000 px → +2,7 % (cena rastie s vaším vplyvom)“.
- Investícia nemení ceny ani availability; je to politika, nie ekonomika.

### 4.5 Predpoveď

Riadok „prevzatie o ~N dní“ = lineárna extrapolácia priemeru delt za posledné 3 dni (firma aj najsilnejší súper). Ak firma nerastie rýchlejšie, riadok povie „pri tomto tempe neprevezmete (Apex rastie rýchlejšie)“. Je to odhad, UI to tak aj píše.

---

## 5. Prevzatie a strata stanice

### 5.1 Pravidlá s hysterézou

| Prechod | Podmienka | Default |
|---|---|---|
| **Prevzatie** | `co ≥ takeover_threshold` **a** `co − max_npc ≥ takeover_margin` **a** stanica nie je blokovaná inou frakciou, `takeover_days` po sebe | 0,50; 0,05; 2 dni |
| **Upevnenie** | po prevzatí `consolidation_days` sa stanica nestratí poklesom vplyvu (iba vojnou, 5.2) | 5 dní |
| **Strata** | `co < loss_threshold` **alebo** niektorá NPC frakcia `> co`, `loss_days` po sebe | 0,40; 3 dni |
| Strop | `untakeable` zoznam staníc a tagov v configu (default prázdny) | – |

Pásmo 0,40–0,50 je hysteréza: stanica sa neprevezme pri 0,45, ale vlastnená sa pri 0,45 ani nestratí. Prah firmy (0,50) je vyšší ako prah sféry NPC (0,40), lebo prevzatie je úspech skupiny a jeho následky (krivda, clo) sú veľké.

Počítadlá `lead_days` a `loss_days` sú v stave (16.3); UI ukazuje „prevzatie zajtra, ak udržíte náskok“ a „strata o 2 dni, ak Apex udrží náskok“.

### 5.2 Strata vojnou

Ak frakcia vo vojne s firmou (C5) drží blokádu stanice firmy `siege_loss_days` (10) a firma ju neprelomí (rozkaz Stráž, 10.5), stanica padne bez ohľadu na upevnenie a vplyv firmy na nej klesne na `0,30`. Denník: `power.station_lost` s príčinou blokády.

### 5.3 Čo sa stane pri prevzatí

| Kde | Efekt |
|---|---|
| `known_stations[*].power_owner = "@co"`, `power_since` | aditívne polia; `sphereOwner` vráti `nil` (4.1.1) |
| predchádzajúci vlastník sféry F | krivda F +0,30 (8.2), udalosť s príčinou |
| zmluvy na stanici | vypisujú sa ďalej (podľa nedostatku); vydavateľ je firma (`sphereOwnerAny`), vplyv z uzavretia ide `@co`, reputácia sa nemení (firma nie je frakcia) |
| reputácia členov | ceny podľa reputácie sa na stanici firmy neuplatnia (vlastník nie je frakcia); namiesto nich riadok `reason.power_home` −5 % pre členov (6.5) |
| obchodníci | FU/vanilla sortiment bez zmeny (FU compatibility) |
| konvoje zo stanice | neutrálne (`faction = nil`) s `operator = "@co"`; počítajú sa ako prítomnosť firmy (4.1.1) |
| denník, rádio, mapa | `power.station_taken` (s = 3), rádio všetkým online členom, systém vo farbe firmy |

### 5.4 Strata

Značka `power_owner` zmizne, clo a vývozná politika sa zrušia (eventy dobehnú `expires_day`), `sphereOwner` začne vracať NPC vlastníka. Sklady firmy na stanici (`trading-company.md` 8.2) ostávajú prenajaté za bežný nájom. Flotila so stanicou ako domovom dostane hlásenie a ostáva tam.

---

## 6. Čo robí vlastnená stanica

### 6.1 Clo na dovoz

- Nastavenie stanice `tariff` ∈ {0, 5, 10, 15, 20 %} (`tariff_steps`), voliteľne prirážka pre jednu frakciu `tariff_extra = { faction, pct ∈ {5, 10} }` (diskriminačné clo).
- **Cena:** regional event `co_tariff_<station>` s `categories` = kategórie, ktoré stanica **dováža** (nie sú v `exports`), `magnitude = tariff × tariff_pass` (0,5), `expires_day = d + 2`, obnovuje sa denne cez hook-inbox. Dôvod `reason.power_tariff`: „+5 % clo firmy Hviezdny prach (10 %)“. Je to trhová cena (obchodníci prenášajú clo), platí pre všetkých vrátane členov; neexistuje osobná výnimka, ktorú by bolo treba overovať.
- **Konvoje:** scheduler (`sb2_trade_flow`) násobí váhu cieľa `1 − tariff_convoy_factor × tariff` (2,0 → pri 20 % je váha 0,6). Záložka Konvoje: „menej konvojov: clo firmy 20 %“.
- **Príjem:** pri príchode NPC konvoja `tariff_income = cargo_value × (tariff + extra pre jeho frakciu) × tariff_collect` (0,25); `cargo_value` ako eskorta (`convoy-escort.md` 5.2). Príklad: konvoj 12 000 px, clo 10 % → 300 px.
- **Politika:** clo ≥ 10 % na konvoje frakcie F: krivda F +0,01/deň; prirážka proti F: +0,02/deň navyše (8.2).

### 6.2 Vývozná politika (páka na reťazce)

Pre každú kategóriu v `exports` stanice: `normal` (default), `prioritize`, `embargo` (všetkým alebo jednej frakcii).

| Politika | Efekt v trade flow | Efekt na cenu | Politika |
|---|---|---|---|
| `prioritize` | konvoje kategórie zo stanice váha × 1,5 do staníc firmy a spojencov | dostupnosť doma klesá rýchlejšie (bežný mechanizmus odchodu) | – |
| `embargo` (všetkým) | konvoje kategórie zo stanice sa neplánujú | doma prebytok: existujúci `reason.surplus` + doplnkový `reason.power_embargo` („prebytok: embargo firmy na vývoz rudy“); v cieľoch chýba prísun | krivda +0,01/deň každej frakcii, ktorej stanice zo stanice dostávali kategóriu za posledných 10 dní |
| `embargo` (frakcii F) | konvoje kategórie do staníc F sa neplánujú | huta F bez rudy: `chain_cause` = `{ key = "power_embargo", params = { company, cat } }` → „chýba ruda na rafináciu (embargo firmy Hviezdny prach)“ | krivda F +0,02/deň |

**Vlastníctvo baní regiónu = kontrola cien dole po prúde.** Firma, ktorá drží bane (`exports ∋ ore`) v okolí apexskej huty, embargom na rudu pre Apex zníži dostupnosť `ore` na hute pod prah 0,35, výroba tyčí klesne na štvrtinu (`industrial-chains.md` 5.4) a tyče aj výrobky z nich zdražejú s dôvodom, ktorý menuje firmu. Žiadny nový cenový mechanizmus: iba vstup do schedulera a `chain_cause`.

Vlastnená **huta alebo továreň** (rola z `exports`) dáva navyše: príjem × 1,25 (`facility_income_mult`) a od P3 „Rozvoj prevádzky“ (21): investícia +10 % produkcie exportnej kategórie v `sb2_supply` (strop +30 %), riadok dôvodu `reason.power_facility`.

### 6.3 Príjem

```
income_s   = base_income (150) × tier × (0,5 + co_s) × facility_mult × quadrant_mult
           + Σ tariff_income_s (príchody konvojov dňa)
upkeep_s   = station_upkeep (60) × tier × admin_mult
admin_mult = 1 + 0,05 × max(0, vlastnené_stanice + ťažobné_holdingy − 8)      -- (rev. 25): základne a plošiny sa rátajú
net        = Σ_s (income_s − upkeep_s)                   -> jeden riadok knihy `territory_income` denne
```

- Fenrir Hub (tier 4, co 0,55): 150 × 4 × 1,05 = 630 px + clo ~300 px − správa 240 px = **~690 px/deň** (≈ 1 380 px za hodinu hrania).
- Stúpajúca správa nad 8 holdingov (stanice + ťažobné základne + plošiny, +5 % za každý ďalší) brzdí lavínu bez tvrdého stropu (otázka 15). Ten istý `admin_mult` násobí údržbu plošín (25.5).
- Blokovaná stanica (C2/C6): `income_s × 0,5`, clo nula (konvoje nechodia).
- Rozpis za 14 dní je v stave (16.3) a v Územie → stanica → Príjem.

### 6.4 Nezaplatená správa

Ak je `net < 0` a `pool` nestačí, zaplatí sa, čo sa dá, a stanice s nezaplatenou správou dostanú `unpaid_garrison` (−0,01 vplyvu/deň) s riadkom dôvodu. Pokladnica nikdy nejde do mínusu.

### 6.5 Cenové riadky (prehľad)

| Riadok | Vrstva (`economy-system.md` 2.2) | Kto ho vidí |
|---|---|---|
| `reason.power_tariff` „+5 % clo firmy X (10 %)“ | regional event (hook-inbox) | všetci na stanici firmy |
| `reason.power_embargo` „prebytok: embargo firmy X na vývoz rudy“ | doplnkový dôvod k `reason.surplus` | všetci na stanici firmy |
| `chain_cause` `power_embargo` | `chain_input` / `reason.chain_shortage` | všetci na staniciach postihnutej frakcie |
| `reason.power_blockade` „+30 % blokáda firmy X“ | regional event `blockade_co` | všetci na blokovanej stanici (10.4) |
| `reason.power_home` „−5 % vaša stanica“ | osobný riadok v merchant hooku (miesto reputácie) | iba členovia na stanici firmy |
| `reason.power_faction_tariff` „+10 % clo Apex proti firme“ | osobný riadok v merchant hooku (vedľa reputácie) | iba členovia na staniciach frakcie, ktorá vyhlásila C8 |
| `reason.power_facility` „+10 % produkcia: rozvoj firmy“ | `sb2_supply` (P3) | všetci |

`sb2_pricing` sa nemení: nové riadky sú labely existujúcich vrstiev (regional event, `chain_cause`) a osobné riadky idú cestou reputácie (`faction-reputation.md` 6.1), ktorá sa rozšíri z jedného násobku na zoznam osobných riadkov. Invariant `final_sell ≤ final_buy × max_sell_ratio` platí pre súčin osobných riadkov.

---

## 7. Kvadranty a moc firmy

### 7.1 Kvadrant

Kvadrant = pomenovaný sektor z budúcej feature „Pomenované sektory“ (`roadmap.md` 115): množina `system_key`. Tento doc potrebuje od sektorov iba funkciu `sectorOf(system_key) -> sector_id` a meno (i18n kľúč). **Kým sektory neexistujú:** mriežkový náhradník `quadrant_grid_units` (8 × 8 jednotiek vesmíru v X/Y), `sector_id = "q_<x>_<y>"`, meno „Kvadrant 12–7“. Pri príchode sektorov sa vlastníctvo prepočíta v jednom dennom kroku (migrácia bez straty staníc, iba kvadrantov).

### 7.2 Vlastníctvo kvadrantu

| Prechod | Podmienka | Default |
|---|---|---|
| Firma vlastní kvadrant | ≥ `quadrant_min_stations` (2) vlastnené stanice v kvadrante **a** podiel vlastnených na tier-váženom súčte známych staníc kvadrantu ≥ `quadrant_share` | 2; 0,60 |
| Strata | podiel < `quadrant_share_loss` alebo < 2 stanice, 2 dni po sebe | 0,50 |

NPC frakcie kvadranty „nevlastnia“ v tomto doku (mapa ich ukazuje cez sféry ako dnes); ak sektory zavedú vlastníctvo pre frakcie, použije sa rovnaké pravidlo.

**Bonus kvadrantu firmy:** príjem staníc v ňom × 1,10 (`quadrant_mult`), údržba lodí s rozkazom v ňom × 0,80, Hliadka v ňom S × 1,2, každý kvadrant +4 body moci (7.3). Mapa: okraj kvadrantu 2 px vo farbe firmy a štítok so znakom (13.1). Frakcie v ňom musia firmu rešpektovať (C3).

### 7.3 Moc firmy a úrovne

```
P = Σ tier vlastnených staníc + 4 × vlastnené kvadranty + min(mining_p_cap (10), Σ P ťažobných holdingov)     -- (rev. 25)
```

P ťažobného holdingu (25.7, odhad): základňa 1 (namerané ≥ 1 500 px hodnoty rudy za deň) alebo 2 (≥ 6 000 px), plošina 2 (chudobné/bežné ložisko) alebo 3 (bohaté ložisko, asteroidové pole); základňa v režime „neutrálna osada“, nečinná, odstavená alebo zabraná plošina 0. Strop 10 znamená, že **samotná ťažba firmu dovedie najviac ku Koncernu**; vyššie úrovne potrebujú kvadranty, teda stanice.

| Úroveň (`power.tier.<id>`) | SK | Podmienka (rev. 25) | Limit (sloty, rev. 25) | Plošín najviac (25.5) | Odomkne |
|---|---|---|---|---|---|
| 0 `guild` | Obchodný spolok | firma existuje | **2** | 0 | nákladná loď, hliadkovač; rozkazy Preprava, Hliadka, Eskorta; ťažobná základňa |
| 1 `firm` | Firma s územím | P ≥ 1 | **3** | 1 | eskortná fregata; Stráž; ťažobná plošina |
| 2 `concern` | Koncern | P ≥ 8 | **5** | 2 | ťažký krížnik; Blokáda; skupiny lodí |
| 3 `power` | Regionálna mocnosť | P ≥ **20** (bolo 18) a ≥ 1 kvadrant | **8** | 3 | dôstojníci 2 na skupinu; C3 rešpekt v kvadrante |
| 4 `dominant` | Dominantná mocnosť | P ≥ **40** (bolo 32) a ≥ 2 kvadranty | **12** | 4 | – |
| 5 `hegemon` | Hegemón | P ≥ **60** (bolo 50) a ≥ 3 kvadranty | **15** | 6 | – |

- **Sloty namiesto kusov (rev. 25):** limit počíta sloty; nákladná loď zaberá **0,5 slotu**, ostatné typy 1 (`slot` v 16.2). Ťažba potrebuje odvoz, a bez tejto výnimky by logistika vytlačila bojové lode, ktorými sa plošiny bránia. Počty bojových lodí z rozhodnutia autora (2–3 malá firma, 10–15 dominantná) ostávajú; dominantná firma môže mať napr. 15 trupov na 12 slotoch (9.3).
- Prahy úrovní 3–5 sú vyššie o príspevok ťažby, aby firma s plným stropom ťažby (+10) nepreskočila úroveň bez ďalšieho územia; prah Koncernu (8) ostáva, ťažba k nemu zámerne pomáha.
- Hysteréza: úroveň klesne, až keď `P < 0,85 × prah` alebo podmienka kvadrantov neplatí 3 dni po sebe.
- **Pokles pod počet lodí:** žiadna loď nezmizne. Lode nad limitom (najnovšie) idú do **zálohy** (`reserve`): bez rozkazov, údržba 25 %, hlásenie „Mýtus Orion do zálohy: limit 5 (Koncern)“. Pri návrate úrovne sa vrátia na príkaz hráča. Plošiny nad stropom úrovne prejdú do režimu `idle` (bez výroby, údržba 25 %), nikdy nezmiznú.
- Príklad: 3 stanice tier 4 + 1 tier 3 = P 15 (Koncern); s prvým kvadrantom 19, čo je pod novým prahom 20; s jednou ťažobnou základňou (+1) 20 → Regionálna mocnosť, 8 slotov.

---

## 8. Reakcie NPC frakcií

### 8.1 Princíp

Frakcia má voči firme **krivdu** `grievance[F]` ∈ [0, 1] a vyhodnocuje malý strom pravidiel **C1–C9** raz denne po FIS (16.7), vlastný a oddelený od R1–R6. Prvé platné pravidlo vyberie akciu (vzor `influence-system.md` 2.3). Motivácia a plánovaná akcia sú v kontrakte `sb2_faction_status` (`co_motivation`, `co_planned`), takže panel frakcie ukáže „Apex voči firme: BLOCKADE_CO (krivda 0,64 ≥ 0,60, sila 0,9 ≥ 0,5)“. V v0.5+ sa C-pravidlá stanú utility akciami s váhami osobnosti (v1.0); poradie a prahy ostanú ako referenčné správanie.

Stav krivdy a vojen s firmou píše **power modul** (nie FIS): FIS ostáva jediný zapisovateľ `faction_state`, power modul jediný zapisovateľ `sb2_power_state`. Vplyvové efekty (ústup, obliehanie) idú do FIS cez `external`.

### 8.2 Krivda (`grievance`)

| Vstup | Delta (default) |
|---|---|
| firma prevzala stanicu, kde mal F sféru | +0,30 jednorazovo |
| rozpínavosť: každá stanica firmy v susedstve F (`neighbour_distance`) | +0,01/deň, strop +0,05/deň |
| clo ≥ 10 % na konvoje F; prirážka proti F | +0,01/deň; +0,02/deň |
| embargo voči F; embargo všetkým, ktoré F zasiahne | +0,02/deň; +0,01/deň |
| blokáda F flotilou firmy (10.4) | +0,10/deň |
| ťažba vo sfére F bez koncesie (25.8): základňa / plošina; bohaté ložisko × 1,5; konkurencia baňe F v tom istom systéme +0,005 | +0,005 / +0,010 za deň, strop ťažby +0,03/deň |
| koncesia: firma platí F podiel z ťažby v jeho sfére (25.8) | ťažba v tej sfére bez krivdy |
| flotila firmy porazila nájazdníkov F (zdroj `war`/`co_war`/`blockade` s F) | +0,02 za udalosť |
| zrada paktu alebo aliancie | +0,30 |
| diplomatický dar z pokladnice (12.3) | −0,05 za `gift_px` = 1 000 × (1 + počet staníc F), strop −0,15/deň |
| mier s firmou | −0,30 |
| denný decay | −0,02/deň |

Sila v okolí: `ratio(F) = local_power(F) / local_power(@co)`, kde `local_power = Σ vplyv × tier` cez stanice v susedstve staníc firmy, ktoré F pozná (vplyv firmy na jej staniciach sa počíta celý).

### 8.3 Pravidlá C (poradie vyhodnotenia C1, C2, C5, C6, C7, C4, C3, C8, C9)

```
C1  PEACE_CO        if co_war[F] and (war_days >= max_co_war_days (20) or ratio < 0.3)        -> ponuka mieru
C2  CONTINUE_WAR_CO if co_war[F]                                                              -> drží blokádu stanice alebo plošiny firmy s najvyšším obratom v susedstve (rev. 25)
C5  WAR_CO          if grievance >= 0.80 and ratio >= 0.70 and F nie je vo vojne R (FIS)       -> vojna s firmou
C6  BLOCKADE_CO     if grievance >= 0.60 and ratio >= 0.50 and cooldown                       -> blokáda stanice alebo plošiny firmy (14 dní), bez vojny
C7  HIRE_GANG       if grievance >= 0.50 and gang v susedstve (alebo žoldnieri s patrónom F) and cooldown 10 dní -> najme gang proti firme
                       (gang prednostne prepadne plošinu firmy vo svojom území, 25.9)
C4  ALLIANCE_OFFER  if F je vo vojne R s G a G je nepriateľ firmy (co_war[G] alebo grievance[G] >= 0.60)
                       and grievance[F] < 0.30 and reputácia firmy u F >= Neutrálny          -> ponuka aliancie (3 dni)
C3  SUBMIT/WITHDRAW if firma vlastní kvadrant Q, F má v Q stanicu s vplyvom >= 0.10,
                       ratio_Q < 0.50, grievance < 0.50, bez vojny
                       -> reputácia firmy u F >= Neutrálny: SUBMIT (ponuka paktu), inak WITHDRAW (ústup z Q)
C8  TARIFF_CO       if grievance >= 0.30                                                      -> clo proti členom a preprave firmy na staniciach F
C9  HOLD
```

Prečo toto poradie (rovnaká úvaha ako R4 pred R3): eskalácie silnej frakcie majú prednosť, slabá frakcia nemá k dispozícii vojnu ani blokádu (podmienka `ratio`), preto padne na najatý gang (zbraň slabých), alianciu (spoločný nepriateľ) alebo podriadenie. Clo je najmenšia reakcia a vyhodnotí sa, iba keď nič väčšie neplatí; aktívne clo ale **trvá**, kým krivda neklesne pod 0,25 (hysteréza), aj keď frakcia v daný deň robí niečo iné. Remízy: poradie podľa `faction_id`. Najviac jedna nová C-akcia na frakciu za deň a najviac `max_new_co_actions_per_day` (2) v celej galaxii, aby skupinku nezavalila lavína.

`reputácia firmy u F` = priemer aktívnych členov (`trading-company.md` 7).

### 8.4 Akcie a ich čitateľné následky

| Akcia | Efekt | Kde ho hráč vidí |
|---|---|---|
| **C8 clo** | osobný cenový riadok pre členov na staniciach F: +10 % nákup / −10 % výkup (Nepriateľ a horšie u F: 15 %); preprava firmy do staníc F platí 10 % hodnoty | „+10 % clo Apex proti firme“ u obchodníka, panel frakcie |
| **C6 blokáda** | regional event `blockade_<F>` +30 % na stanici firmy (14 dní, dôvod „blokáda Apex“), vplyv firmy −0,02/deň (`besieged`), príjem × 0,5, NPC konvoje F nechodia | cena, Územie, mapa (kruh blokády), Deník |
| **C5 vojna** | ako C6 trvalo (C2 drží), riziko `co_war` 0,15 pre rozkazy a prepravu firmy v sfére F, vstup `co_war` do nepriateľstva nájazdov (+0,05/deň, `raids.md` 4.1), strata stanice obliehaním (5.2) | Deník `faction.co_war`, mapa (vojnová hranica vo farbe firmy) |
| **C7 najatý gang** | gang G na `hire_days` (5): rozkazy a preprava firmy v území G majú zdroj `gang` × `vendetta_mult` (1,5); vstup `gang_hired` +0,30 do nepriateľstva nájazdov s útočníkom `gang:<id>` (nájazd na holding, v1.0) | Deník `faction.co_hired_gang` („Apex najal Steel Snakes proti firme“); identita gangu podľa intelu (`gang-networks.md` 4) |
| **C4 aliancia (ponuka)** | prijatie: rozkazy firmy v sfére F S × 1,25, zdroje `war` s G na trasách v sfére F × 0,5, konvoje F platia na staniciach firmy clo 0 (ak hráč nenastaví inak), reputácia členov u F +50 (nový zdroj `alliance`, raz); povinnosť: firma nepredáva strategický tovar G (zdroj `strategic_sale`) a neuzatvára s G mier skôr ako F; porušenie = koniec, krivda F +0,30 | Územie → Ponuky, Deník `faction.co_alliance_offer` / `power.alliance_*` |
| **C3 pakt (SUBMIT)** | prijatie: F uzná nadvládu v Q: F neuplatní C5–C8, jej `trade_presence` v Q × 0,5 (firma si drží náskok), príjem staníc firmy v Q +2 %; krivda F z rozpínavosti v Q sa nepočíta | Ponuky, panel frakcie „Floran: uznáva nadvládu firmy v Kessel“ |
| **C3 ústup (WITHDRAW)** | 10 dní: vplyv F na staniciach Q −0,01/deň (external), konvoje F do Q × 0,5 | Deník `faction.co_withdraw`, Územie (riadok „Floran ustupuje“) |
| **C1 mier (ponuka)** | prijatie: koniec vojny, blokády sa zrušia, krivda −0,30; odmietnutie: vojna pokračuje, ďalšia ponuka o 5 dní | Ponuky |

Hráč môže **sám** navrhnúť mier: `peace_cost = 5 000 × grievance + 500 × war_days` px z fondu; F prijme, ak `ratio < 1,0` alebo je zaplatené; UI ukáže „Apex prijme mier za 9 500 px (krivda 0,8, vojna 11 dní)“. Vyhlásiť vojnu alebo blokovať môže firma kedykoľvek (rozkaz Blokáda, 10.4), s dialógom „Toto je vojna s Apex“ a zoznamom následkov.

### 8.5 „Dominantnú firmu musia rešpektovať“

Výsledok kombinácie pravidiel, nie zvláštny režim: v kvadrante firmy majú slabé frakcie (`ratio_Q < 0,5`) zakázané C5/C6 (podmienka `ratio`), takže im ostáva pakt, ústup, clo alebo najatý gang. Silná frakcia (`ratio ≥ 0,7`) môže vojnu stále začať. Hráč vidí v paneli frakcie obe čísla a vie, kedy frakcia „zmení tón“.

---

## 9. Flotila: lode, ceny, posádka, limit

Všetky čísla v tejto sekcii sú **prvý návrh balansu (odhad)** a kalibrujú sa v playteste proti eskortám (300–6 000 px), zmluvám (desiatky až stovky px/ks) a FU najatému bojovníkovi (5 000 px). Lode sú záznamy v stave galaxie, nie lode hráča ani entity.

### 9.1 Typy lodí (`sb2_power_ships.config`)

Revízia 25 (odhad): logistika lacnejšia (ťažba ju potrebuje), bojové lode drahšie (príjem z ťažby by inak flotilu zlacnil na bezvýznamnosť), mzda posádky 8 → 10 px. Pôvodné hodnoty v zátvorke.

| Id | SK meno | Úloha | Cena (px) | Údržba/deň | Posádka min / plná | Sila S | Rýchlosť | Stavba | Od úrovne | Slot | Náklad |
|---|---|---|---|---|---|---|---|---|---|---|---|
| `freighter` | Nákladná loď | preprava, odvoz rudy | **14 000** (16 000) | **70** (90) | 3 / 5 | 0,8 | 0,8 | 1 deň | 0 | **0,5** | 8 000 px hodnoty rudy na deň odvozu |
| `patrol` | Rýchly hliadkovač | hliadka, prieskum | **16 000** (14 000) | **90** (80) | 3 / 5 | 1,8 | 1,5 | 1 deň | 0 | 1 | – |
| `escort` | Eskortná fregata | eskorta, stráž | **28 000** (24 000) | **180** (150) | 6 / 10 | 3,0 | 1,0 | 2 dni | 1 | 1 | – |
| `heavy` | Ťažký krížnik | blokáda, ťažký boj | **72 000** (60 000) | **550** (450) | 12 / 20 | 7,0 | 0,7 | 4 dni | 2 | 1 | – |

Násobky úlohy (`role_mult`): eskortná fregata na Eskorte a Stráži × 1,2; hliadkovač na Hliadke × 1,25 (proti gangom), na Eskorte × 0,8; ťažký krížnik na Blokáde × 1,3; nákladná loď bojuje iba v obrane (× 1,0). Preprava vyžaduje aspoň jednu nákladnú loď, Blokáda ťažký krížnik alebo `S ≥` obrana stanice.

Extension mod pridá typ patchom `add` (id, ceny, S, posádka, úloha, sprite pre mapu/pult); Lua typy nepozná natvrdo.

### 9.2 Nákup (lodenica)

- Lodenica = stanica s rolou `refinery` alebo `factory` (`industrial-chains.md` 5.3) alebo tier ≥ 4 (`shipyard_min_tier`). Nákup v záložke Flotila pultu **na stanici** (pult na lodi musí byť v systéme lodenice) alebo v termináli `sb2_market` lodenice.
- Cena: `base × clamp(0,7 + 0,3 × M_refined_metal, 0,85, 1,30) × rep_mult × own_mult`, kde `M_refined_metal` je cenový faktor kategórie na stanici, `rep_mult` = nákupný násobok reputácie firmy u vlastníka (Spojenec −10 % … Nepriateľ +15 %, Úhlavný nepriateľ = odmietnutie), `own_mult` = 0,90 na stanici firmy. Riadky: „Cena lode +8 % (tyče +27 % na tejto stanici)“, „−6 % reputácia: Ctený u Floranov“.
- Frakcia vo vojne s firmou nepredá. Platí sa z `pool` (riadok `ship_buy`), loď je `building` do `build_days`, potom `idle` v doku stanice.
- Materiál (P3, otázka 6): voliteľne dodať FU tyče zo skladu firmy na stanici; ich trhová hodnota sa odráta z ceny.

### 9.3 Údržba, oprava, vyradenie

| Položka | Pravidlo |
|---|---|
| Údržba lode | denná, z `pool` jedným riadkom `fleet_upkeep` (lode + posádka + dôstojníci); záloha 25 %; v kvadrante firmy × 0,8 pri rozkaze tam |
| Stav (`condition`) | 0–100; `damaged` −25 všetkým lodiam rozkazu, `lost` −70 lodi s najnižším stavom (ostatné −25); pod 50 klesá S (`× (0,5 + cond/100)`), pod 30 loď prijme iba „Návrat do doku“ |
| Zničenie | stav 0 = `wrecked`: loď zmizne, vráti sa `salvage_pct` (10 %) ceny (riadok `salvage`), posádka −50 % mŕtvych (zvyšok sa vráti do poolu stanice), denník `fleet.ship_lost` (s = 3) |
| Oprava | v doku lodenice alebo stanice firmy: `cena × 0,3 × (100 − cond)/100`, 1 deň na 40 bodov; riadok `ship_repair` |
| Vyradenie | `40 % × cena × cond/100` do `pool` (riadok `ship_sell`); posádka ide do poolu stanice |

Príklady (odhad, rev. 25): **malá firma** (nákladná + hliadkovač, plná posádka) 70 + 90 + 10 × 10 = **260 px/deň** (≈ 520 px/h; predtým 250). **Dominantná** (2 ťažké, 5 fregát, 6 nákladných, 2 hliadkovače = 15 trupov na 12 slotoch, 6 dôstojníkov) 1 100 + 900 + 420 + 180 + 130 × 10 + 6 × 40 = **4 140 px/deň** (≈ 8 300 px/h; predtým 3 720 so zložením 2/6/4/3); nákup ≈ 144 000 + 140 000 + 84 000 + 32 000 = **400 000 px**.

Bez ťažby by dominancia s 10 stanicami tier 4 (≈ 7 000 px/deň čisto, 6.3) bola zisková iba o ~2 900 px/deň a prvá blokáda by ju preklopila do mínusu. **S ťažbou** (8 staníc, 3 základne, 4 plošiny) je zisková o ~7 000 px/deň v mieri, ~3 600 vo vojne s jednou silnou frakciou a ~0–1 000 na dvoch frontoch (prepočet v 25.12). Zisk sa teda presúva zo „stanice platia“ na „holdingy, ktoré treba brániť“; to je zamýšľaný tlak.

### 9.4 Posádka

- **Abstraktná**: číslo na loď (`crew`), najíma sa na stanici (pult v systéme stanice alebo terminál): pool stanice `crew_pool = tier × 4`, obnova `+tier`/deň, náborné `crew_hire_px` 150 px/osoba (riadok `crew_hire`), mzda `crew_wage_px` **10** px/osoba/deň (rev. 25, bolo 8; v `fleet_upkeep`). Posádka plošín (25.5) sa najíma z toho istého poolu staníc za rovnakú cenu.
- Loď s `crew < min` neprijme rozkaz („Orion: posádka 5/6, najmi 1“). Medzi min a plnou: `crew_factor = 0,6 + 0,4 × (crew − min)/(full − min)`.
- **Skúsenosť** lode: +1 za deň rozkazu s kontaktom (`ok`/`damaged`), +2 za vyhratý osobný boj; úrovne 1/2/3 pri 3/8/15 bodoch → S × (1 + 0,1 × úroveň).
- **Straty**: `damaged` −10 % posádky, `lost` −40 % (zaokrúhlené nahor, min 1); medik (9.5) polovica.
- **Nezaplatená mzda**: keď `pool` nestačí na celé `fleet_upkeep`, platí sa po lodiach (9.4.1). Nikdy ticho.

#### 9.4.1 Čiastočná platba údržby (rozhodnutie autora 2027-01-02, spätná väzba veterána)

Fond, ktorý nestačí o pár px, nesmie zastaviť celú flotilu. Platí sa **po lodiach**: loď je zaplatená celá, alebo vôbec.

- **Poradie** (deterministické): 1) lode na rozkaze (na ceste aj aktívne), 2) lode v prístave (aj vo stavbe a oprave), 3) záloha. V skupine **najlacnejšia prvá** (cena po násobkoch dňa), pri zhode staršia (`seq`). Na čo zvyšok fondu nestačí, sa preskočí a skúsi sa ďalšia loď. Hráčom nastaviteľná priorita nie je; hráč ju ovplyvní rozkazom, zálohou alebo predajom.
- **Kniha**: stále jeden riadok `fleet_upkeep` `c:<firma>:day:<d>` so súčtom zaplatených lodí. Zopakovaný deň (pád medzi zápisom knihy a stavu flotily) nič neúčtuje: už zaúčtovaná suma (`host:booked`) je rozpočtom, takže vyjde rovnaké rozdelenie.
- **Neplatená loď** (`unpaid_days > 0`): nepridáva silu ani náklad rozkazu, neutrpí poškodenie, nezíska skúsenosť a nedostane nový rozkaz (okrem Návratu; dôvod `unpaid`). Cesta, stavba a oprava bežia ďalej.
- **Rozkaz bez zaplatenej lode potrebného druhu** (`needs`) **stojí**: žiadny hod ani účinok (kryt konvoja, Stráž, blokáda). Kalendár beží, po `end_day` rozkaz vyprší (`order_lapsed`). Vojna vyhlásená blokádou trvá.
- Po `unpaid_grace_days` (2) dňoch v rade, teda od 3. dňa, odchádza 25 % posádky denne; pod minimom loď rozkaz opustí.
- **Obnova**: prvá zaplatená denná údržba vynuluje `unpaid_days`, loď pracuje od ďalšieho denného kroku. Dlžná mzda sa nedopláca, odídenú posádku treba najať znova.
- **Čitateľnosť**: stav lode „neplatená“, detail s počtom dní a odpočtom do dezercie, súhrn posledného nedoplatku s poradím platenia v pulte, „stojí: neplatené“ pri rozkaze, hlásenie a rádio s menami lodí, Deník `fleet.upkeep_unpaid` (pri novej neplatenej lodi) a `fleet.upkeep_restored`.
- Stav flotily ostáva schema 1 (používa existujúce `unpaid_days`), migrácia netreba.
- Údržba území (6.4, KI-045) sa týmto nemení.

### 9.5 Dôstojníci

| Rola (podľa vanilla posádky) | Efekt | Najatie |
|---|---|---|
| vojak (`soldier`) | S lode × 1,15 | |
| inžinier (`engineer`) | údržba lode −15 % | |
| mechanik (`mechanic`) | strata stavu −20 %, oprava 1,5× rýchlejšia | |
| medik (`medic`) | straty posádky polovičné | |
| kapitán (`captain`, FU vojenská stanica) | rozkaz skupiny: S celej skupiny × 1,05 (iba vlajková loď skupiny) | |

- Najatie na stanici tier ≥ 3: **5 000 px** (rovnako ako FU najatý bojovník na vojenskej stanici), mzda 40 px/deň; jeden na loď. Meno, rasa a portrét zo seedu (vzor generovania bounty NPC), žiadny nový sprite.
- **P3, po sonde C0.5**: „Vyslať člena posádky“: hráč vyšle vlastného vanilla/FU člena posádky za dôstojníka (rola z jeho NPC typu, mapovanie v configu, FU typy cez tabuľku `crew_role_map`). Člen zmizne z posádky hráča a vráti sa po odvolaní. Bez overeného API (pridať/odobrať člena posádky z nášho skriptu) sa táto voľba nezapne (F46).

### 9.6 Skupiny

Od úrovne 2: skupina = 2–5 lodí s menom; rozkaz pre skupinu je jeden rozkaz so súčtom S. Loď je najviac v jednej skupine a najviac v jednom rozkaze. Počet skupín ≤ `ceil(limit / 3)`.

---

## 10. Rozkazy a vyhodnotenie

### 10.1 Typy rozkazov

| Rozkaz (`order.<id>`) | Cieľ | Lode | Trvanie | Zdroje kontaktu | Výsledok dňa `ok` |
|---|---|---|---|---|---|
| `escort` Eskorta trasy | dve známe stanice A → B | aspoň 1 bojová | 1–5 dní | `sb2_convoy_risk` pre trasu A–B: gangy v území A/B, vojny frakcií sfér A/B/susedov, blokáda, `co_war` | NPC konvoje a preprava firmy, ktoré v ten deň dorazia na trase, majú `p_loss = 0`; vplyv +0,004 na A aj B; reputácia u frakcie chráneného konvoja +5 (nový zdroj `fleet_escort`, denný strop +15) |
| `patrol` Hliadka | kvadrant alebo systém | hliadkovače / bojové | 1–7 dní | gangy s územím v cieli, `co_war` frakcie so sférou v cieli | gang v cieli: `ranks −1` (external do `sb2_gang_rules`, najviac 1 za gang a 2 dni) a jeho cenový riadok × 0,5 na 1 deň; vplyv +0,002 na stanicu; 1 bod fámy do spisu gangu |
| `haul` Preprava | A → B, kategória (`supply`) alebo položky skladu (`depot`, C2 firmy); **od rev. 25 aj `mining`: plošina → stanica** (25.6) | aspoň 1 nákladná | cesta podľa vzdialenosti; `mining` je stály rozkaz (do odvolania) | ako eskorta (preprava je konvoj firmy) | `supply`: konvoj `operator = "@co"` v `sb2_trade_flow` s `magnitude = 0,06 × nákladné` (strop 0,2), bežné odchodové a príchodové eventy; `depot`: položky sa presunú (outbox ako sklady); `mining`: odvoz zásoby plošiny (≤ 8 000 px hodnoty na nákladnú loď a deň), predaj v B a ponuka rudy v B (25.6); vplyv +0,005 v B |
| `guard` Stráž | vlastnená stanica; **od rev. 25 aj plošina firmy** (25.9) | bojové | do odvolania | blokáda alebo vojna voči stanici/plošine, nájazd na holding pri stanici alebo na plošinu | vplyv +0,01; dve `ok` za sebou počas NPC blokády stanicu **odblokujú** (event skončí, krivda bez zmeny); +4 body obrany holdingu pri stanici (`raids.md` 6.1, zložka spojenci) |
| `blockade` Blokáda | stanica frakcie F | aspoň ťažký krížnik alebo S ≥ obrana | do odvolania | vždy kontakt (`p_enc = 1`, zdroj `station_defense`) | regional event `blockade_co` +30 % na stanici (dôvod „blokáda firmy X“), vplyv F −0,02/deň a populačný postih ako blokáda FIS, krivda F +0,10/deň; bez vojny s F sa začne vojna (potvrdenie) |
| `return` Návrat do doku | stanica | ľubovoľné | cesta | žiadne | loď v doku (oprava, posádka) |

Pohyb: loď má polohu (stanica alebo systém). Cesta trvá `ceil(vzdialenosť / (travel_units_per_day 4 × rýchlosť skupiny))` dní, v rámci `neighbour_distance` 0 dní. Na ceste sa nehádže (P2; riziko presunu je otázka 13). Zmena rozkazu platí od ďalšieho denného kroku.

### 10.2 Vyhodnotenie (raz za deň, deterministicky)

```
p_enc   = min(max_encounter (0.8), 1 − Π (1 − p_i))      -- sb2_convoy_risk.compute nad zdrojmi trasy/cieľa
                                                       -- Blokáda: p_enc = 1
S_fleet = Σ lode: S_base × crew_factor × (1 + 0.1 × veterán) × officer_mult × role_mult × cond_factor
          × ally_mult (1.25 v sfére spojenca) × quadrant_mult (Hliadka 1.2 v kvadrante firmy)
S_threat= S(hlavný zdroj) + 0.25 × Σ S(ostatné zdroje)
p_win   = clamp(1 / (1 + exp(−(S_fleet − S_threat) / k)), 0.05, 0.95)      -- k = 3, ako raids.md 7.3

ok      = (1 − p_enc) + p_enc × p_win × (1 − w_scratch)                      -- w_scratch = 0.3
damaged = p_enc × (p_win × w_scratch + (1 − p_win) × (1 − w_loss))          -- w_loss = 0.5
lost    = p_enc × (1 − p_win) × w_loss
u       = sb2_prng.unit(world_seed, "fleet", order_id, day)    -> ok | damaged | lost podľa kumulatívnych prahov
```

Sila hrozby podľa zdroja (`threat`):

| Zdroj | `S` (default) |
|---|---|
| `gang` | 2 + 6 × sila gangu |
| `war` (nájazdníci frakcie vo vojne) | 3 + 0,5 × agresia frakcie |
| `blockade` | 4 |
| `co_war` | 4 + agresia frakcie |
| `station_defense` (Blokáda) | 2 + 1,5 × tier + 6 × vplyv vlastníka |

**Príklad (mockup 74 / 17 / 9):** Eskorta Kepler → Fenrir Hub, tri lode.

| Riadok dôvodu | p | S hrozby |
|---|---|---|
| Steel Snakes (piráti, sila 93 %, vendeta): 0,6 × 0,30 × 0,93 × 1,5 | 25 % | 2 + 6 × 0,93 = 7,58 (hlavný) |
| vojna Apex – Floran, floranská sféra pri cieli | 12 % | 3 + 0,5 × 2 = 4,0 |
| blokáda Apex v systéme Kepler | 15 % | 4,0 |
| **kontakt** 1 − 0,749 × 0,88 × 0,85 | **44 %** | 7,58 + 0,25 × 8 = **9,58** |

| Loď | S |
|---|---|
| Vega, eskortná fregata, veterán 1, dôstojník vojak: 3,0 × 1,1 × 1,15 × 1,2 | 4,55 |
| Orion, eskortná fregata, veterán 2: 3,0 × 1,2 × 1,2 | 4,32 |
| Lyra, hliadkovač, veterán 2, na eskorte: 1,8 × 1,2 × 0,8 | 1,73 |
| **spolu** | **10,60** |

`p_win = 1 / (1 + e^(−1,02/3)) = 0,584` → **bez strát 74 %** (0,560 + 0,440 × 0,584 × 0,7), **poškodenie 17 %**, **strata lode 9 %**. Karta rozkazu ukáže presne tieto tri čísla a riadky dôvodov; žiadne skryté číslo.

Pravidlá ako pri konvojoch: zdroje sa prepočítajú každý deň (stav galaxie sa mení), náhľad pri vydaní rozkazu ukazuje dnešné čísla. `base_risk = 0`: bez pomenovaného zdroja niet kontaktu.

### 10.3 Dvojfázový deň a kontakt

1. Denný krok D: pre každý aktívny rozkaz `u_enc < p_enc` rozhodne, či je **kontakt**. Bez kontaktu: `ok` hneď, hlásenie „Pokojný deň na trase Kepler – Fenrir“.
2. Pri kontakte vznikne **stretnutie** (`engagement`) s podmienenými šancami (`ok|kontakt = p_win × 0,7`, `damaged|kontakt`, `lost|kontakt`), hlásenie rádiom „Kontakt! Steel Snakes na trase Kepler – Fenrir. Výsledok o 30 min (víťazstvo 58 %). [Pripojiť sa]“.
3. Denný krok D+1: ak sa nikto nepripojil, rozhodne hod `u` (podmienený); ak sa niekto pripojil, rozhodne boj (11.3).

Celková šanca rozkazu je tá istá ako v 10.2; dvojfáza iba dáva skupinke okno (jeden ekonomický deň, 30 min) na osobný zásah.

### 10.4 Blokáda a vojna z rozkazu

Blokáda stanice frakcie F, s ktorou firma nie je vo vojne, je **vyhlásenie vojny** (`co_war[F]`, C2 u F hneď platí). Dialóg ukáže následky (krivda, clo C8, riziko `co_war` na trasách v sfére F, nepriateľstvo nájazdov, zoznam staníc firmy v dosahu F). Blokáda trvá, kým je rozkaz aktívny a výsledok dňa nie je `lost`; `lost` blokádu ukončí.

### 10.5 Limity proti lavíne

Najviac `max_active_orders` = `ceil(limit slotov)` (rev. 25; stály odvoz `mining` sa počíta ako rozkaz); najviac 1 aktívna Blokáda na úroveň 2–3, 2 od úrovne 4. Globálny strop strát lodí `max_ship_losses_per_day` (1) ako pri konvojoch: ďalší `lost` v ten deň sa zmení na `damaged` (hlásenie to povie).

---

## 11. „Pripojiť sa“: osobný boj

### 11.1 Kedy a odkiaľ

- Tlačidlo je na stretnutí v záložke Hlásenia pultu a v rádiovej správe. Aktívne, ak do vyhodnotenia ostáva ≥ `min_time_left_seconds` (600 s) a hráč je ≤ `join_max_distance` (`neighbour_distance`, 2) od systému stretnutia (poloha lode hráča z `celestial` na klientovi, trust-based), alebo stojí pri pulte na stanici firmy v tom istom kvadrante. Inak dôvod na tlačidle („Ste 4 sektory od Kepler, leťte bližšie“).
- Pripojiť sa môže ktorýkoľvek člen; ostatní do tej istej instancie (rovnaké uuid), ako eskorta.

### 11.2 Ako sa boj spustí (P3)

- Správa `engagementJoin` → host vráti `warp = "InstanceWorld:sb2_fleet_engagement:<uuid>:<level>"` (uuid z `sb2_prng.hash(world_seed, "engagement", id)`), `spec` a `token` (vzor `convoy-escort.md` 8.3). Instance world `sb2_fleet_engagement` je JSON patch `instance_worlds.config` nad **tým istým dungeonom `sb2_convoy_dock`** a directorom `sb2_escort_director` s `sb2_wave_core` (mód `fleet`).
- Nepriatelia podľa hlavného zdroja (gang → `gangmember` s klobúkom, vojna/blokáda → `sb2_raider_<frakcia>_<rola>`, obrana stanice → strážcovia frakcie), vlny `2 + ceil((1 − p_win) × 4)`, rozpočet × co-op škálovanie ako eskorta.
- **Spojenci z flotily:** `min(4, počet lodí)` NPC `sb2_company_crew` (`friendlyguard` správanie, uniforma vo farbe firmy cez farebný index, rasa zo seedu) – hráč bojuje so svojou posádkou, nie sám.
- „Integrita“ = integrita flotily (abstraktné 100, vzor nákladu): klesá od nepriateľov pri kotvách doku.

### 11.3 Výsledok osobného boja

| Výsledok boja | Výsledok rozkazu |
|---|---|
| výhra, integrita ≥ 50 | `ok`, skúsenosť +2 lodiam |
| výhra, integrita < 50 | `damaged` |
| prehra (integrita 0 alebo čas) | `lost` |
| všetci odišli (`abandoned`) | hod `u` s `p_win` zvýšeným o podiel vyčistených vĺn × 0,3 |

Karta stretnutia to hovorí vopred: „Ak sa pripojíte, rozhodne boj: výhra bez strát, prehra = Lyra ťažko poškodená. Bez vás: víťazstvo 58 %.“ Boj je voľba s rizikom, nie istá výhra. Žiadny loot (prázdne `dropPools`), odmena je výsledok rozkazu.

### 11.4 Náhradné riešenie

| Situácia | Správanie |
|---|---|
| Eskorta B (instancia, director) ešte nie je | „Pripojiť sa“ skryté, tooltip „zatiaľ nedostupné“; vyhodnotenie iba abstraktné (P2 je úplná hra aj bez neho) |
| Blokáda/Stráž bez vlastného dungeonu | pripojiť sa ide iba k Eskorte, Preprave, Hliadke (dok); pre Stráž/Blokádu v P3+ dungeon `sb2_station_defense` |
| Tactical Space Combat (v1.0) | stretnutie sa prepne na vesmírnu arénu; `spec`, token a výsledok ostávajú rovnaké |
| S F25 + F44 | lode flotily a stretnutie ako objekt v systéme, vstup aj priletením lode (iba vstup, logika rovnaká) |

---

## 12. Veliteľský pult a UI

### 12.1 Objekt `sb2_command_console`

| Vlastnosť | Návrh |
|---|---|
| Vzhľad | konzola v štýle vanilla lodných konzol (sprite 32×24, generátor v `prototypes/sprites/`), znak firmy na displeji vo farbe firmy |
| Získanie | zakladateľ dostane 1 pri založení firmy; recept (tier 2, vanilla materiály) odomknutý členom firmy |
| Umiestnenie | loď hráča, stanica firmy (vrátane FU vesmírnej stanice hráča) alebo holding s `sb2_colony_charter`; inde po interakcii „Pult funguje iba na lodi, stanici firmy alebo v kolónii“ (detekcia typu sveta, sonda C0.3) |
| Interakcia | E otvorí ScriptPane `sb2_command_pane` so záložkami **Územie / Flotila / Hlásenia**; hosť (nečlen) vidí iba čítanie |
| Skript | bez `update` (scriptDelta 0); pane číta zrkadlo `pw` a pýta detail request správami; žiadny stav v objekte |
| Viac pultov | povolené, sú to iba okná |

Terminál `sb2_market` (záložka Firma) ukáže súhrn moci a Územie iba na čítanie; rozkazy a politika sú na pulte (diegetické velenie).

### 12.2 Záložka Územie

```
Hviezdny prach · Koncern (P 15) · lodí 3/5 · kvadranty 0                       príjem dnes +1 240 px
STANICE                       firma   najsilnejší   stav            tempo/deň
Fenrir Hub (t4) huta          44 %    Apex 48 %     prah 50 %       +2,9 %  ▸
Kepler II (t3) baňa           57 %    Floran 30 %   VLASTNÍME d.142 +0,4 %  ▸   clo 10 %
Ares Dock (t4) továreň        62 %    Ľudia 25 %    VLASTNÍME d.138 +0,2 %  ▸   embargo ruda → Apex
PONUKY
Florani: aliancia (spoločný nepriateľ Apex) – platí do d.157     [Prijať] [Odmietnuť]
```

Detail stanice (▸): včerajšie riadky dôvodov (4.2), predpoveď (4.5), u vlastnenej clo a vývozná politika s náhľadom následkov („clo 15 %: +7,5 % na dovoz, −30 % konvojov, ~+420 px/deň, krivda Apex +0,01/deň“), príjem 14 dní, tlačidlo Investovať.

**Územie v termináli `sb2_market` (rev. 2027-01-01, po in-game teste).** Zoznam má sekcie s dvojriadkovou hlavičkou (názov + vysvetlivka s prahmi z `sb2_power.config`): Naše stanice, Sporné stanice, Reakcie frakcií, Ponuky. Riadok stanice: meno (display_name zo servera, inak `celestial.planetName` cez cache pane ako v Denníku, inak krátky tvar „Planéta 2.1 (0077-0012)“, nikdy surové id), úroveň, stav vpravo (VLASTNÍME (dní: N) / prevzatie za ~N dní / blokáda) a pruh vplyvu: firma zľava (farba firmy), najsilnejší súper sprava (farba frakcie zo `sb2_factions.config`), sivá = ostatní, červená čiarka = prah prevzatia. Riadok frakcie: nevôľa (v UI namiesto „krivda“) s pruhom a čiarkami rebríka reakcií (C8 30 %, C7 50 %, C6 60 %, C5 80 %), aktuálne akcie a „už môže / ďalej: X pri Y % (chýba Z b.)“. Výber hlavičky vysvetlí pravidlá, výber stanice dôvody, predpoveď, clo a investíciu (tlačidlá pod boxom detailu), výber frakcie posledné rozhodnutie a čo nevôľu zvýšilo. Súhrn firmy (meno, úroveň, moc, príjem) je v riadku nad pätkou, pätka iba „Deň N | staníc: M“. Protokol `powerStatus` ani stav sa nemenili; pruhy sú obrázky `sb2_bar*.png` s direktívami `?crop` a `?multiply`. Farbu firmy posiela `powerStatus` vo voliteľnom poli `color` (názov z `sb2_company.config`), hex pre pruh a popisy je v `terrCompanyColors` v configu terminálu; príliš tmavú farbu pohľad zosvetlí k bielej (jas aspoň 110 z 255). Bez poľa alebo pri neznámom názve ostáva biela `terrColors.company`.

### 12.3 Záložka Flotila

```
LODE (3/5)                 stav   posádka  poloha        rozkaz
Vega   eskortná fregata ★1  92 %   10/10    Kepler        Eskorta Kepler → Fenrir, deň 2/4
Orion  eskortná fregata ★2  80 %    9/10    Kepler        Eskorta Kepler → Fenrir, deň 2/4
Lyra   hliadkovač ★2        64 %    5/5     Fenrir Hub    Hliadka Kessel, deň 1/3
[Nový rozkaz] [Skupina] [Opraviť] [Najať posádku] [Dôstojník] [Kúpiť loď] [Vyradiť]
```

Nový rozkaz: typ → cieľ (zoznam známych staníc/kvadrantov) → lode/skupina → dni → **náhľad** (10.2 s riadkami dôvodov a troma číslami, efekty ok/damaged/lost, údržba) → Potvrdiť. Ak sa stav galaxie medzi náhľadom a potvrdením zmení o viac ako 2 p. b., host vráti nový náhľad (`odds_changed`) a rozkaz nevydá: hráč nikdy nepotvrdí iné čísla, než vidí.

### 12.4 Záložka Hlásenia

Kruh 50 hlásení (deň, loď/skupina, veta z i18n kľúča, šanca a výsledok, odkaz na reťaz v Deníku), aktívne stretnutia hore s tlačidlom Pripojiť sa a odpočtom. Hlásenia `ok` bez kontaktu sa zlučujú („3 pokojné dni hliadky“).

### 12.5 Rádio

Pri hlásení s kontaktom, stratou lode, prevzatí/strate stanice a C-akcii frakcie dostanú online členovia rádiovú správu (klient `player.radioMessage` z kľúča a parametrov, text skladá klient v jeho jazyku). Strop 1 správa za 60 s na hráča, ďalšie sa zlúčia do „+2 ďalšie hlásenia na pulte“.

### 12.6 Diplomacia

V detaile frakcie (Územie → frakcia): krivda s rozpisom vstupov, `ratio`, aktívne C-akcie, Navrhnúť mier (cena), Diplomatický dar (8.2), stav paktu/aliancie a povinností.

---

## 13. Mapa

### 13.1 Vrstva Frakce (rozšírenie)

- Firma je ďalšia mocnosť: systémy so stanicami firmy vyplnené farbou firmy (paleta firmy z `sb2_company.config` `colors`, tlmenie 30 % / 62 % ako frakcie), sporné územie (rozdiel pod `contested_margin`) šachovnicou firma × frakcia.
- Odznak vlastnenej stanice: glyf znaku firmy 9×9 (`emblems[].glyph`, nový asset ku každému znaku).
- Kvadrant firmy: okraj 2 px vo farbe firmy a štítok so znakom („Hviezdny prach · Kessel“).
- Tooltip: „■ Apex 48 % ■ Hviezdny prach 44 % · prah prevzatia 50 %“.

### 13.2 Nová vrstva 7 „Firma“ (P2)

Tlačidlo 13×13 pod Moje stopy (y = 148). Ukazuje lode (5×5 značka vo farbe firmy, biele jadro; poškodená červené jadro), rozkazy (Eskorta/Preprava čiarkovaná čiara 4/2 vo farbe firmy, Hliadka prerušovaný kruh, Blokáda kruh vo farbe firmy s lemom), stretnutia „!“ s odpočtom. Dáta zo zrkadla `pw` (16.6), prestavba pri zmene `seq` ako ostatné vrstvy. Bez F14 iba okraje a značky (Lua fallback).

---

## 14. Denník a hlásenia

### 14.1 Typy (`sb2_event_types.config`, blok `// power`, subjekt `co`)

| `t` | `s` | `p` | Príčiny `c` |
|---|---|---|---|
| `power.station_taken` / `power.station_lost` | 3 | `station`, `co_pct`, `rival`, `rival_pct` | najväčší zdroj vplyvu posledných 3 dní (zmluva, investícia, eskorta) / blokáda |
| `power.quadrant_taken` / `power.quadrant_lost` | 3 | `sector`, `share` | posledné `station_taken` |
| `power.tier_changed` | 2 | `tier`, `from`, `p` | |
| `power.tariff_set` / `power.export_policy` | 1 / 2 | `station`, `pct` / `cat`, `policy`, `faction?`, `player` | |
| `power.invest` | 1 | `station`, `px`, `pct`, `player` | iba nad `notice_px` firmy |
| `fleet.ship_bought` / `fleet.ship_lost` | 1 / 3 | `ship`, `type`, `station` / `ship`, `order`, `cause` | stretnutie |
| `fleet.engagement` | 2 | `order`, `threat`, `p_win`, `joined?` | hlavný zdroj (gang, vojna, blokáda) |
| `fleet.order_result` | 1 / 2 / 3 (ok s kontaktom / damaged / lost) | `order`, `type`, `result`, `odds` | `fleet.engagement` |
| `fleet.upkeep_unpaid` | 2 | `count`, `paid`, `total` | |
| `fleet.upkeep_restored` | 2 | `count` | |
| `fleet.crew_deserted` | 2 | `ship`, `count`, `unpaid_days` | |
| `faction.co_tariff`, `faction.co_blockade`, `faction.co_war`, `faction.co_peace`, `faction.co_hired_gang`, `faction.co_alliance_offer`, `faction.co_submit`, `faction.co_withdraw` | 2 / 3 / 3 / 2 / 3 / 2 / 2 / 2 | `faction`, `grievance`, `rule`, `station?`, `gang?`, `enemy?` | najväčšie vstupy krivdy (max 3) |
| `power.alliance_accepted` / `power.pact_accepted` / `power.alliance_broken` | 2 / 2 / 3 | `faction`, `player`, `reason?` | ponuka |
| `mining.*` (rev. 25) | 1–3 | základne a plošiny: registrácia, výpadok, vyťažené ložisko, nákup, zásoba plná, nájazd, zabratie, koncesia, výpalné | sekcia 25.11 |

Strop `max_power_events_per_day` 10 (s ≥ 2 vždy), `fleet.order_result` s = 1 nejde do denníka, iba do Hlásení.

### 14.2 Reťaz z mockupu

```
d.150  contract.completed       Obväzy pre Fenrir Hub dodané (Gamma), blokáda Apex zmiernená
d.151  power.station_taken      Hviezdny prach prevzal Fenrir Hub (51 % : Apex 43 %)          ← zmluva d.150, investícia Beta
d.151  power.tariff_set         Clo na Fenrir Hub 15 % (Beta)
d.152  faction.co_blockade      Apex blokuje Fenrir Hub (krivda 0,64: prevzatá stanica, clo)  ← station_taken, tariff_set
d.152  (cena)                   titánová ruda na Fenrir Hub +30 % „blokáda Apex“; tyče d.153 +15 % „vstup: ruda“
d.155  faction.co_hired_gang    Apex najal Steel Snakes proti firme                            ← co_blockade
d.155  raid.declared            Steel Snakes chystajú nájazd na Gamma Base (najatí Apexom)     ← co_hired_gang
d.156  faction.co_alliance_offer Florani ponúkajú alianciu: spoločný nepriateľ Apex            ← faction.war_declared (Floran–Apex), co_blockade
```

Každý riadok je klikateľný na príčinu (`cause_index` kľúč `co:<id>`), kronika (23) ho zloží bez ďalšej práce.

---

## 15. Co-op a kniha

| Otázka | Pravidlo |
|---|---|
| Zdroj pravdy | universe host; firma = mocnosť = flotila, jedna na vesmír |
| Kto dáva rozkazy | **ktorýkoľvek člen** (trust-based, ako pokladnica); zmena cudzieho rozkazu je povolená a zapíše sa do `journal` firmy („Beta zmenil rozkaz Orion, predtým Gamma: Eskorta“) |
| Politické rozhodnutia (vojna/blokáda, mier, pakt, aliancia, embargo, clo) | člen s dvojitým potvrdením a náhľadom následkov; oznámenie všetkým (pásik ako `company.alert`); nastavenie firmy `politics_by` = `members` (default) / `founder` (otázka 8) |
| Hosť | iba čítanie pultu |
| Súbeh | sekvenčné spracovanie na hoste; druhý rozkaz tej istej lode dostane `ship_busy` s aktuálnym rozkazom |
| Offline | galaxia počíta ďalej, kým beží hostiteľ; hlásenia čakajú v kruhu, rádio dostanú online členovia |
| SP | firma jedného hráča; všetko rovnaké |
| Spiaca firma (`dormant`) | lode do zálohy (údržba 25 %, nezaplatená = dezercia), rozkazy zrušené, stanice ostávajú, kým ich nezanedbanie nevráti; C-pravidlá bežia ďalej |
| Zrušenie firmy | iba bez lodí a bez vlastnených staníc (rozšírenie `trading-company.md` 3.3) |

**Nové typy riadkov knihy** (`trading-company.md` 5.2, všetko na `pool`, autor zo spojenia, `system` pre denné):

| `t` | Znamienko | `ref` |
|---|---|---|
| `invest` | − | `station:<id>` |
| `territory_income` | ± (čistý súčet dňa) | `c:<id firmy>:day:<d>` (rozpis v stave mocnosti; id firmy: zrušená a znovu založená firma v ten istý deň nenarazí na starý ref) |
| `fleet_upkeep` | − | `c:<id firmy>:day:<d>` |
| `tariff_income` | + | `c:<id firmy>:day:<d>` |
| `ship_buy` / `ship_sell` / `ship_repair` / `salvage` | − / + / − / + | `ship:<id>` |
| `crew_hire` / `officer_hire` | − | `ship:<id>` |
| `peace_payment` / `gift` | − | `faction:<f>` |
| `mining_net` (rev. 25) | ± (predaj rudy − údržba plošín − koncesie − výpalné, čistý súčet dňa) | `day:<d>` (rozpis v `sb2_power_mining`) |
| `claim_fee` / `platform_buy` / `platform_module` / `platform_move` / `platform_repair` | − | `claim:<id>` / `platform:<id>` |

Dva denné riadky (`territory_income`, `fleet_upkeep`) = ~60 riadkov za večer navyše k bežným ~20, hot ring 2 000 riadkov vydrží ~25 večerov; rozpis po staniciach a lodiach je v `income_days` (16.3), nie v knihe. Nákupy nad `notice_px` firmy dostanú značku `large` a oznámenie.

---

## 16. Dátový model

Všetko so `schema_version`, migrácie cez `sb2_migrations` so zálohou, chyba schémy = fail-closed (mocnosť vypnutá, zvyšok modu beží, jasná správa v logu).

### 16.1 Config `mod/configs/sb2_power.config` (schema 1)

```json
{
  "schema_version": 1,
  "enabled": true,
  "influence": {
    "id": "@co",
    "trade_per_1000px": 0.001, "trade_cap": 0.010,
    "contract_factor": 0.75, "contract_cap": 0.03,
    "escort_contract": 0.010, "fleet_escort": 0.004, "fleet_patrol": 0.002, "fleet_patrol_cap": 0.006,
    "fleet_guard": 0.010, "haul": 0.005, "haul_cap": 0.015,
    "neglect_days": 5, "neglect": 0.010, "neglect_owned": 0.005, "besieged": 0.020, "unpaid_garrison": 0.010,
    "invest_px_per_point": 1000, "invest_cap": 0.03, "invest_min_influence": 0.05, "invest_visit_days": 14
  },
  "takeover": { "threshold": 0.50, "margin": 0.05, "days": 2, "consolidation_days": 5,
                "loss_threshold": 0.40, "loss_days": 3, "siege_loss_days": 10, "siege_loss_to": 0.30,
                "untakeable": [] },
  "station": { "tariff_steps": [0, 0.05, 0.10, 0.15, 0.20], "tariff_extra_steps": [0.05, 0.10],
               "tariff_pass": 0.5, "tariff_convoy_factor": 2.0, "tariff_collect": 0.25,
               "prioritize_weight": 1.5, "base_income": 150, "station_upkeep": 60,
               "upkeep_growth_after": 8, "upkeep_growth": 0.05, "facility_income_mult": 1.25,
               "home_discount": 0.05, "blockaded_income_mult": 0.5 },
  "quadrant": { "grid_units": 8, "min_stations": 2, "share": 0.60, "share_loss": 0.50, "loss_days": 2,
                "income_mult": 1.10, "upkeep_mult": 0.80, "patrol_mult": 1.2, "power_points": 4 },
  "tiers": [
    { "id": "guild",    "p": 0,  "quadrants": 0, "fleet_slots": 2,  "platforms": 0 },
    { "id": "firm",     "p": 1,  "quadrants": 0, "fleet_slots": 3,  "platforms": 1 },
    { "id": "concern",  "p": 8,  "quadrants": 0, "fleet_slots": 5,  "platforms": 2 },
    { "id": "power",    "p": 20, "quadrants": 1, "fleet_slots": 8,  "platforms": 3 },
    { "id": "dominant", "p": 40, "quadrants": 2, "fleet_slots": 12, "platforms": 4 },
    { "id": "hegemon",  "p": 60, "quadrants": 3, "fleet_slots": 15, "platforms": 6 }
  ],
  "mining_p_cap": 10,
  "tier_hysteresis": 0.85, "reserve_upkeep": 0.25,
  "grievance": { "takeover": 0.30, "expansion_per_station": 0.01, "expansion_cap": 0.05,
                 "tariff": 0.01, "tariff_extra": 0.02, "embargo_target": 0.02, "embargo_all": 0.01,
                 "blockade": 0.10, "raiders_defeated": 0.02, "betrayal": 0.30,
                 "gift_px_base": 1000, "gift_step": 0.05, "gift_cap": 0.15, "peace": -0.30, "decay": 0.02 },
  "rules": { "order": ["C1", "C2", "C5", "C6", "C7", "C4", "C3", "C8", "C9"],
             "max_co_war_days": 20, "peace_ratio": 0.3, "war_grievance": 0.80, "war_ratio": 0.70,
             "blockade_grievance": 0.60, "blockade_ratio": 0.50, "blockade_days": 14, "blockade_cooldown_days": 10,
             "hire_grievance": 0.50, "hire_days": 5, "hire_cooldown_days": 10, "hire_raid_hostility": 0.30,
             "alliance_grievance_max": 0.30, "alliance_enemy_grievance": 0.60, "offer_days": 3,
             "submit_ratio": 0.50, "submit_grievance_max": 0.50, "withdraw_days": 10, "withdraw_delta": 0.010,
             "tariff_grievance": 0.30, "tariff_release": 0.25, "tariff_pct": 0.10, "tariff_pct_hostile": 0.15,
             "co_war_risk": 0.15, "co_war_raid_hostility": 0.05, "max_new_co_actions_per_day": 2,
             "peace_cost_per_grievance": 5000, "peace_cost_per_day": 500 },
  "orders": { "max_encounter": 0.8, "k": 3, "p_min": 0.05, "p_max": 0.95, "w_scratch": 0.3, "w_loss": 0.5,
              "threat": { "gang": [2, 6], "war": [3, 0.5], "blockade": 4, "co_war": [4, 1], "station_defense": [2, 1.5, 6] },
              "secondary_weight": 0.25, "travel_units_per_day": 4, "max_ship_losses_per_day": 1,
              "damage": { "damaged": 25, "lost": 70 }, "crew_loss": { "damaged": 0.10, "lost": 0.40 },
              "salvage_pct": 0.10, "odds_tolerance_pp": 2, "min_time_left_seconds": 600, "join_max_distance": 2 },
  "crew": { "pool_per_tier": 4, "regen_per_tier": 1, "hire_px": 150, "wage_px": 10,
            "unpaid_grace_days": 2, "desert_pct": 0.25, "xp_levels": [3, 8, 15], "xp_mult": 0.1 },
  "officers": { "hire_px": 5000, "wage_px": 40, "min_station_tier": 3,
                "roles": { "soldier": { "s_mult": 1.15 }, "engineer": { "upkeep_mult": 0.85 },
                           "mechanic": { "damage_mult": 0.8, "repair_mult": 1.5 }, "medic": { "crew_loss_mult": 0.5 },
                           "captain": { "group_s_mult": 1.05 } },
                "crew_role_map": { "crewmembersoldier": "soldier", "crewmemberengineer": "engineer",
                                   "crewmembermechanic": "mechanic", "crewmembermedic": "medic",
                                   "crewmember_spacestationcaptain": "captain" } },
  "shipyard": { "roles": ["refinery", "factory"], "min_tier": 4, "metal_weight": 0.3, "price_min": 0.85, "price_max": 1.30,
                "own_mult": 0.90, "repair_pct": 0.30, "repair_points_per_day": 40, "sell_pct": 0.40 },
  "limits": { "state_max_bytes": 98304, "fleet_max_bytes": 65536, "reports": 50, "order_history": 50,
              "income_days": 14, "max_power_events_per_day": 10, "radio_min_seconds": 60 }
}
```

Validácia pri init: zoradené `tiers` s rastúcim `p`, `fleet_slots` a neklesajúcim `platforms`, `mining_p_cap ≥ 0`, `slot ∈ {0,5; 1}` pri každom type lode, `0 ≤ p ≤ 1` pri pravdepodobnostiach, `rules.order` je permutácia C1–C9, `influence.id` začína `@`, neznáma rola v `crew_role_map` = chyba s názvom poľa. Chyba = mocnosť a flotila vypnuté, firma beží ako bez nich.

### 16.2 Config `mod/configs/sb2_power_ships.config` (schema 1)

```json
{
  "schema_version": 1,
  "types": {
    "freighter": { "name_key": "fleet.type.freighter", "price": 14000, "upkeep": 70,  "crew": [3, 5],  "s": 0.8, "speed": 0.8, "build_days": 1, "min_tier": 0, "slot": 0.5, "cargo_slots": 10, "supply_magnitude": 0.06, "ore_cargo_px": 8000, "role_mult": {} , "map_glyph": "freighter" },
    "patrol":    { "name_key": "fleet.type.patrol",    "price": 16000, "upkeep": 90,  "crew": [3, 5],  "s": 1.8, "speed": 1.5, "build_days": 1, "min_tier": 0, "slot": 1, "role_mult": { "patrol": 1.25, "escort": 0.8 }, "map_glyph": "patrol" },
    "escort":    { "name_key": "fleet.type.escort",    "price": 28000, "upkeep": 180, "crew": [6, 10], "s": 3.0, "speed": 1.0, "build_days": 2, "min_tier": 1, "slot": 1, "role_mult": { "escort": 1.2, "guard": 1.2 }, "map_glyph": "escort" },
    "heavy":     { "name_key": "fleet.type.heavy",     "price": 72000, "upkeep": 550, "crew": [12, 20],"s": 7.0, "speed": 0.7, "build_days": 4, "min_tier": 2, "slot": 1, "role_mult": { "blockade": 1.3 }, "map_glyph": "heavy" }
  },
  "names": ["Vega", "Orion", "Lyra", "Kassia", "Draco", "Nadir"],
  "supply_magnitude_cap": 0.2
}
```

### 16.3 Universe stav `sb2_power_state` (schema 2)

`company_id` je skutočné id firmy (`co_<n>`); `"@co"` je iba kľúč vplyvu. Migrácia 1 -> 2: `company_id` sa vynuluje a raz sa prevezme id aktuálnej firmy. Zmena id uvoľní územie.

```json
{
  "schema_version": 2,
  "company_id": "co_1",
  "tier": "concern", "power_p": 15, "tier_below_days": 0,
  "stations": {
    "kepler_02": { "owned_since": 142, "status": "owned", "loss_days": 0, "consolidated_until": 147,
                   "tariff": 0.10, "tariff_extra": { "faction": "apex", "pct": 0.05 },
                   "exports": { "ore": { "policy": "embargo", "faction": "apex", "since": 149 } },
                   "neglect_since": null, "facility_level": 0 }
  },
  "candidates": { "fenrir_hub": { "lead_days": 1, "last_src": [["contract", 0.0225], ["trade", 0.009]] } },
  "influence_log": { "fenrir_hub": [ { "d": 150, "src": [["trade", 0.009], ["contract", 0.0225]], "rival": ["apex", 0.024] } ] },
  "quadrants": { "q_12_7": { "owner": "@co", "since": 151, "share": 0.64, "below_days": 0 } },
  "stance": {
    "apex": { "grievance": 0.64, "inputs": [ { "d": 151, "k": "takeover", "v": 0.30, "n": 812 } ],
              "co_war": null, "co_actions": [ { "type": "BLOCKADE_CO", "station": "fenrir_hub", "start": 152, "expires": 166 } ],
              "tariff_active": true, "cooldowns": { "blockade": 162, "hire": null },
              "pact": null, "alliance": null, "last_rule": "C6" }
  },
  "offers": [ { "id": "of_7", "faction": "floran", "kind": "alliance", "enemy": "apex", "expires_day": 157 } ],
  "income_days": [ { "d": 151, "stations": { "kepler_02": [630, 300, -240] }, "net": 1240 } ],
  "pending_external": [ { "id": "power:151:fenrir_hub", "station_id": "fenrir_hub", "faction": "@co", "delta": 0.0315, "src": [["contract", 0.0225], ["trade", 0.009]] } ],
  "op_ring": [],
  "migration_history": []
}
```

`influence_log` drží posledných 7 dní na stanicu (UI riadky dôvodov a predpoveď), iba pre stanice s vplyvom firmy > 0 alebo navštívené za 14 dní. Krivda `inputs` posledných 10 vstupov na frakciu (pre vysvetlenie a príčiny denníka).

### 16.4 Universe stav `sb2_power_fleet` (schema 1)

```json
{
  "schema_version": 1,
  "next_ship_seq": 4, "next_order_seq": 19,
  "ships": {
    "sh_1": { "type": "escort", "name": "Vega", "built_day": 140, "status": "order", "location": "kepler_02",
              "condition": 92, "crew": 10, "xp": 4, "officer": { "role": "soldier", "name": "Tarik Venn", "seed": 88123, "species": "human" },
              "group": "gr_1", "order": "or_18", "unpaid_days": 0 }
  },
  "groups": { "gr_1": { "name": "Prvá eskorta", "ships": ["sh_1", "sh_2"] } },
  "orders": {
    "or_18": { "type": "escort", "from": "kepler_02", "to": "fenrir_hub", "ships": ["sh_1", "sh_2", "sh_3"],
               "issued_by": "9f3c…", "issued_day": 150, "start_day": 150, "end_day": 153, "status": "active",
               "preview": { "p_enc": 0.44, "p_win": 0.584, "ok": 0.74, "damaged": 0.17, "lost": 0.09, "seq": 31 },
               "engagement": "en_5" }
  },
  "engagements": { "en_5": { "order": "or_18", "day": 151, "due_day": 152, "threat": { "k": "gang", "id": "g_03", "s": 9.58 },
                             "p_win": 0.584, "token": "…", "joined": [], "result": null } },
  "crew_pool": { "kepler_02": { "d": 151, "available": 9 } },
  "reports": [ { "seq": 211, "d": 151, "key": "fleet.report.contact", "params": ["Vega", "Steel Snakes", 58], "ref": "en_5" } ],
  "order_history": [ { "id": "or_12", "type": "patrol", "d": 148, "result": "ok", "odds": [0.81, 0.13, 0.06] } ],
  "result_ring": [],
  "migration_history": []
}
```

### 16.5 Aditívne polia v existujúcich schémach (bez bumpu)

| Kde | Pole | Účel |
|---|---|---|
| `faction_state.influence[station]` | kľúč `@co` | vplyv firmy (4.1) |
| `known_stations[*]` | `power_owner`, `power_since` | vlastníctvo (5.3) |
| `trade_flows[*]` | `operator = "@co"` | preprava a konvoje zo stanice firmy |
| `trade_flows[*].risk.src[*]` | `k = "co_war"`, `k = "gang", hired_by` | riziko z vojny a najatého gangu |
| `known_stations[*].chain_cause[c]` | `key = "power_embargo"` | dôvod v reťazci |
| `sb2_faction_status` | `co_motivation`, `co_planned`, `co_grievance` | panel frakcie |
| `sb2_company_state.settings` | `politics_by` | 15 |
| `sb2_reputation.config:sources` | `fleet_escort`, `alliance` | 10.1, 8.4 |
| `raids` vstupy `hostility` | `co_war`, `gang_hired` | 8.4 |
| merchant hook osobné riadky | zoznam namiesto jedného násobku | 6.5 |

### 16.6 Zrkadlo (F4) kľúč `pw` (≤ 4 KB, s ťažbou ≤ 5 KB)

`{ t (tier), p, fl = [cap_slots, used_slots], st = [[sid, co_pct, owned(0/1), tariff]], q = [[sector, share]], sh = [[id, type, status, cond, loc, order_short]], en = [[id, order, due_clock, p_win, joined]], mn = [[id, kind(b/p), status, out_day, stock_pct]] (rev. 25, ≤ 14 × ~40 B), of = n (počet ponúk), rs = seq hlásení, al = alert }`. Detaily request cestou (`powerStation`, `fleetList`, `orderPreview`, `powerReports`, `miningStatus`). Throttle 10 s ako ostatné kľúče. S `mn` strop kľúča **≤ 5 KB** (sonda C0.1 overí 5 KB).

### 16.7 Poradie v dennom kroku (`sb2_economy_day.universeDay`, deň d)

1. trade flow (konvoje; tariff váhy a embargá zo stavu d−1, preprava firmy)
2. bounty efekty, 2b. gangy
3. **2c `sb2_power.preFaction`**: **ťažba dňa (25.13: relácie základní, výroba a zásoba plošín)**, vyhodnotenie rozkazov dňa (fáza 1 a stretnutia z d−1; odvoz `mining` po výrobe), predaj rudy a eventy `co_mining_*` do hook-inboxu, zdroje vplyvu firmy (vrátane `mining`) → `external` report, cenové eventy (`blockade_co`, `co_tariff_*`, C6/C2 blokády firmy) do hook-inboxu
4. FIS (aplikuje `external` vrátane `@co`, normalizácia)
5. **3b `sb2_power.afterFaction`**: prevzatie/strata, kvadranty, úroveň (P vrátane ťažby), krivda (vrátane ťažby vo sfére) a C-pravidlá (čítajú nový stav FIS), príjem, údržba a `mining_net` do knihy, vstupy nepriateľstva nájazdov na plošiny, hlásenia, denník, zrkadlo
6. zmluvy a bounty refresh, 7. hook-inbox

### 16.8 Správy (protokol `v = 1`, prefix `sb2.universe.power*` / `fleet*` / `order*` / `engagement*`)

| Správa | Kto → kto | Odpoveď |
|---|---|---|
| `powerStatus {}` | pane → host | `{ ok, tier, p, stations, quadrants, offers, stance_summary }` |
| `powerStation { station_id }` | → host | `{ ok, influence_log, forecast, income, policy }` |
| `powerInvest { v, op_id, station_id, px }` | člen → host | `{ ok, pct, bal }` / `reason = not_member|cap|too_far|insufficient` |
| `powerPolicy { v, op_id, station_id, tariff?, tariff_extra?, exports? }` | člen (podľa `politics_by`) → host | `{ ok, preview }` |
| `powerDiplomacy { v, op_id, faction, action = accept|decline|propose_peace|gift|declare_war, offer_id?, px? }` | → host | `{ ok, cost?, accepted? }` |
| `fleetList {}` | → host | `{ ok, ships, groups, orders, cap }` |
| `fleetBuy { v, op_id, station_id, type, name? }`, `fleetSell`, `fleetRepair`, `fleetHireCrew { …, count }`, `fleetHireOfficer`, `fleetGroup` | člen → host | `{ ok, … }` / `reason = tier|cap|no_shipyard|refused_war|insufficient|crew_pool` |
| `orderPreview { type, ships|group, target, days }` | → host | `{ ok, odds, reasons, effects, seq }` (bez zmeny stavu) |
| `orderIssue { v, op_id, …, preview_seq }` | → host | `{ ok, order_id }` / `{ ok = false, reason = odds_changed, preview }` / `ship_busy` / `undercrewed` |
| `orderCancel { v, op_id, order_id }` | → host | `{ ok }` |
| `engagementJoin { v, engagement_id, system_key }` | → host | `{ ok, warp, spec, token }` / `reason = too_far|too_late|finished|unavailable` |
| `sb2.universe.engagementResult { v, engagement_id, token, result_id, outcome, integrity, waves_cleared, waves_total, participants }` | director → host | dedupe `result_id`, prvý vyhráva |
| `powerReports { before?, limit ≤ 50 }` | → host | `{ ok, reports, more }` |

Autor operácie zo spojenia (`trading-company.md` C0.2 / F41). Všetky platby sú riadky knihy na hoste (z `pool`), klient nepohybuje pixelmi, preto stačí dedupe `op_id` bez outboxu.

### 16.9 Úložisko a rozpočet

| Kľúč | Strop | Kde |
|---|---|---|
| `sb2_power_state` | 96 KiB | hlavné mod storage |
| `sb2_power_fleet` | 64 KiB | hlavné mod storage (samostatný kľúč: zmena rozkazu neprepisuje územie) |
| `sb2_power_mining` (rev. 25) | 24 KiB | hlavné mod storage (samostatný kľúč; relácie základní prichádzajú často) |
| hlásenia a výsledky v denníku | podľa `event-log.md` | `sb2_history` |
| `@co` v `faction_state` | +~12 B × známe stanice (≤ 200) ≈ 2,4 KB | existujúci kľúč |

Odhad pri dominantnej firme: stanice 15 × ~400 B, `influence_log` 40 staníc × 7 dní × ~120 B ≈ 34 KB, krivda 10 frakcií × ~1,2 KB, príjem 14 dní × ~1 KB → **~60 KB**; flotila 15 lodí × ~350 B + 10 záloha + 15 rozkazov × ~400 B + 50 hlásení × ~120 B + história 50 × ~100 B ≈ **~30 KB**; ťažba 6 základní × ~600 B + 6 plošín × ~500 B + rozpis 14 dní × ~300 B ≈ **~11 KB** (25.13). Spolu ≤ 110 KiB.

**Fork (F34, 32 MiB):** pohodlne, stropy z configu. **Upstream 4 MiB:** mocnosť sa zmestí, ale rezerva `event-log.md` 5.4 (~250 KiB) už nesie firmu (~120 KiB); pri zistenom limite 4 MiB (`root.modStorageUsage` chýba) sa použijú zmenšené stropy (`influence_log` 3 dni, hlásenia 20, história 20, príjem 7 dní → ≤ 48 KiB spolu) a log raz povie „power: reduced caps (4 MiB storage)“. Pri prekročení stropu sa orezávajú logy a hlásenia, **nikdy** lode, rozkazy, vlastníctvo ani krivda.

### 16.10 i18n

`power.*` (tier, zdroje `power.src.*`, stavy, predpoveď, ponuky, diplomacia), `fleet.*` (typy, stavy, rozkazy `order.*`, výsledky, hlásenia `fleet.report.*`, chyby `fleet.error.*`), `faction.co_rule.*`, `faction.co_action.*`, `reason.power_*`, `rep.src.fleet_escort`, `rep.src.alliance`, `ledger.type.<nové>`, `event.power.*`, `event.fleet.*`, `event.faction.co_*`, `console.*` vo všetkých troch balíkoch (en, sk, cs); existujúci test kontroluje zhodu kľúčov a placeholderov.

---

## 17. Kto čo vlastní (prehľad pre systems-coder)

| Modul / súbor | Kontext | Vlastní | Typ |
|---|---|---|---|
| `sb2_power_config.lua` | čistý | validácia oboch configov | nový |
| `sb2_power_state.lua` | čistý | schémy `sb2_power_state`, `sb2_power_fleet`, stropy, migrácie, fail-closed | nový |
| `sb2_power_influence.lua` | čistý | zdroje vplyvu → `external`, `influence_log`, predpoveď, investícia | nový |
| `sb2_power_territory.lua` | čistý | prevzatie/strata s hysterézou, kvadranty (`sectorOf` + mriežka), moc a úrovne, záloha lodí | nový |
| `sb2_power_station.lua` | čistý | clo, vývoz, embargo, príjem a správa, cenové eventy, osobné riadky | nový |
| `sb2_power_rules.lua` | čistý | krivda, C1–C9, ponuky, pakty, aliancie, mier, `co_war` | nový |
| `sb2_fleet_orders.lua` | čistý | náhľad (`sb2_convoy_risk.compute` + S), vyhodnotenie dňa, stretnutia, poškodenie, posádka, skúsenosť | nový |
| `sb2_fleet_view.lua`, `sb2_power_view.lua` | čistý | riadky dôvodov, karty, hlásenia na vetu | nový |
| `sb2_power_host.lua` | universe host | správy 16.8, kroky 2c/3b, zrkadlo `pw`, rádio | nový |
| `objects/sb2_command_console/`, `interface/scripted/sb2_command_pane/` | world / ScriptPane | pult a záložky | nový |
| `instance_worlds.config.patch` (`sb2_fleet_engagement`), `npcs/sb2_company_crew` | assety (P3) | osobný boj | nový |
| `sb2_faction_state`, `sb2_faction_rules` | čistý | kľúč `@co`, `sphereOwner`/`sphereOwnerAny`, R4 vylúčenie, `applyExternal` | rozšírenie |
| `sb2_trade_flow` | čistý | váha cla, embargo, prioritizácia, `operator`, preprava firmy | rozšírenie |
| `sb2_supply`, reťazce | čistý | `chain_cause` embarga, rozvoj prevádzky (P3) | rozšírenie |
| `sb2_company_*` | čistý / host | nové typy riadkov, `politics_by`, zrušenie firmy s flotilou | rozšírenie |
| merchant hook (reputácia) | world | zoznam osobných riadkov | rozšírenie |
| `sb2_escort_director`, `sb2_wave_core` | world / čistý | mód `fleet` (spojenci z flotily) | rozšírenie (P3) |
| `sb2_map_layers`, `sb2_map.config` | čistý | firma vo vrstve Frakce, vrstva 7 Firma | rozšírenie |
| `sb2_economy_day`, `sb2_mirror`, `sb2_event_types.config`, `sb2_reputation.config`, `lang/*.config` | – | kroky 2c/3b, kľúč `pw`, typy, zdroje, texty | rozšírenie |
| `sb2_power_mining.lua` (rev. 25) | čistý | relácie základní, hodnotenie výkonu, výroba bez dozoru, plošiny (výroba, zásoba, ložisko, údržba, moduly, presun), predaj, eventy `co_mining_*`, P ťažby, krivda ťažby, koncesie, výpalné | nový |
| `objects/sb2_mining_claim/` + `sb2_mining_claim.lua` (rev. 25) | world | registrácia, výkup/meranie, súpis strojov, stav siete, relácia | nový |
| `sb2_mining_machines.config`, `sb2_power_mining.config` (rev. 25) | dáta | stroje FU a ich kapacita, parametre ťažby | nový |
| `sb2_raid_rules` (`raids.md`) | čistý | cieľ druhu `platform` (abstraktné vyhodnotenie), vstupy `co_mining` (rev. 25) | rozšírenie |
| `sb2_gang_rules` (`gang-networks.md`) | čistý | výpalné z plošiny v území, prepad plošiny pri najatí (rev. 25) | rozšírenie |

**Čo ostáva nedotknuté:** FU vesmírna stanica hráča a jej najímanie posádky, vanilla/FU posádka hráča (do P3 sondy), lode hráča a BYOS, sortiment a platby obchodníkov, ceny a recepty FU, `sb2_pricing` výpočet (iba nové labely a osobné riadky cez existujúce cesty), FIS R1–R6.

---

## 18. Výkon

| Miesto | Frekvencia | Cena (odhad) |
|---|---|---|
| Zdroje vplyvu | raz za deň | O(stanice s aktivitou firmy ≤ 60), < 0,3 ms |
| Prevzatie, kvadranty, úroveň | raz za deň | O(stanice) + O(kvadranty), < 0,2 ms |
| C-pravidlá | raz za deň | O(frakcie ≤ 10 × stanice v susedstve), < 0,5 ms |
| Rozkazy | raz za deň | O(rozkazy ≤ 15) × `compute` (O(gangy + vojny + susedia)), < 0,5 ms; ak meranie ukáže > 1 ms, rozkazy sa vyhodnotia po 5 za update tick (rozdelený krok) |
| Príjem, údržba, kniha | raz za deň | 2 riadky knihy, O(stanice + lode) |
| Náhľad rozkazu | pri kliknutí | 1 `compute`, < 0,1 ms |
| Pult | iba pri otvorení / Refresh | zrkadlo + request; objekt bez `update` |
| Zrkadlo `pw` | pri zmene, throttle 10 s | ≤ 4 KB |
| Osobný boj | iba v instancii s hráčmi | rozpočet directora eskorty (`convoy-escort.md` 11) |
| Mapa | lazy pri zmene `seq` | +≤ 30 prvkov vrstvy |
| Ťažba v dennom kroku (rev. 25) | raz za deň | O(základne ≤ 6 + plošiny ≤ 6), žiadny prístup k svetu, < 0,2 ms |
| Objekt `sb2_mining_claim` | iba v načítanom svete, `scriptDelta` 600 (10 s) | výkup ≤ 1 kontajner, < 0,05 ms; súpis strojov `objectQuery` v polomere 60 raz za 30 min a pri interakcii |

Žiadny per-frame kód na serveri ani v objekte. Celý denný krok mocnosti < 2 ms raz za 30 min hrania; strop 1 ms na entitu sa týka update tickov a dodrží ho rozdelenie kroku.

---

## 19. FU integrácia

| Bod | Ako | Čo nemeníme |
|---|---|---|
| Ceny FU (`root.itemConfig.price`) | `cargo_value` pre clo a odmeny, materiál lodí (P3) | žiadna cena FU |
| Roly staníc z FU exportov (reťazce) | lodenica = huta/továreň, embargo rudy → huta FU materiálov | recepty, stroje |
| FU vesmírna stanica hráča | miesto pre pult (12.1); najímanie posádky FU je kotva ceny dôstojníka (5 000 px) | `spaceStation.lua`, jej dáta a obchod |
| FU a vanilla posádka (`crewmember*`, `crewmember_spacestation*`) | mená rolí dôstojníkov, P3 vyslanie člena posádky cez `crew_role_map` | posádka hráča, `crewSize`, BYOS objekty |
| FU NPC a rasy | spojenci `sb2_company_crew` zo zoznamu rás bounty (s FU rasami) | NPC typy FU |
| FU `furaider` | nie (má zbrane s poškodením dlaždíc); nájazdníci sú `sb2_raider_*` z 08 | – |
| Mena `money` | iba cez pokladnicu firmy (vklad/výber existujúcim protokolom) | `currencies.config` |
| Ťažobné stroje FU (rev. 25): kameňolomy kheAA, drvič, triedič, extrakčné laboratóriá, kvantový extraktor, kondenzátory | tvoria základňu; náš objekt je kontajner v sieti kheAA a ich výstup vykúpi (25.2); kapacita strojov v našom configu (`sb2_mining_machines.config`) | žiadny `.object` ani skript FU, žiadna zmena výťažnosti ani receptov centrifúgy |
| FU ceny rúd | hodnota výkupu = FU `price` × `sale_ratio` × `M_ore` (25.6) | ceny FU |
| FU palivo (`liquidfuel`, `solidfuel`, `fu_hydrogen`…) | palivo plošiny sa platí podľa ceny kategórie `fuel` na stanici zásobovania (25.5) | palivá a generátory FU |

Žiadny JSON patch FU súboru; nové veci sú vlastné objekty, configy a patch `instance_worlds.config` (`add`).

---

## 20. Edge cases a zlyhania (no silent failures)

| Prípad | Správanie | Trieda |
|---|---|---|
| `sb2_power_state` / `sb2_power_fleet` poškodený alebo neznáma schéma | fail-closed: mocnosť vypnutá, nič sa neprepíše, pult „Mocnosť je po chybe vypnutá, pozri log“, `@co` vo FIS ostane (iba sa nemení), zvyšok modu beží | P1 |
| Chybný config | správa s poľom, mocnosť a flotila sa nespustia | P1 |
| Výnimka v kroku 2c/3b | `pcall`, deň sa dokončí bez mocnosti, error s dňom; rozkazy sa v ten deň nevyhodnotia (nehrozí strata lode), hlásenie „deň bez hlásenia (chyba)“ | P1 |
| FIS bez podpory `@co` (starý build) | `applyExternal` delty zahodí s warn, pult ukáže „vplyv firmy nedostupný“ | P1 |
| Firma neexistuje / bola zrušená | mocnosť neaktívna; `@co` vplyv decayuje zanedbaním; žiadna loď (zrušenie je možné iba bez lodí) | – |
| Spiaca firma | 15 (lode do zálohy, rozkazy zrušené) | – |
| Stanica zmizne z `known_stations` | vlastníctvo zrušené s udalosťou `power.station_lost` (`reason = gone`), lode tam presunuté do najbližšej stanice firmy alebo do „voľného priestoru“ s návratom | – |
| Loď na stanici, ktorú firma stratila | ostáva, iba stratí zľavu doku; ak stanica patrí F vo vojne s firmou, loď je „zadržaná“, kým nedostane rozkaz Návrat (žiadna konfiškácia) | – |
| Pokles úrovne pod počet lodí | záloha, nič sa nemaže (7.3) | – |
| Pool nestačí na údržbu | platba po lodiach podľa 9.4.1, `unpaid_days`, dezercia od 3. dňa, hlásenia; pool nikdy záporný | – |
| Kvadranty: príchod sektorov | prepočet vlastníctva v jednom kroku, udalosti `quadrant_taken/lost` iba pri zmene, stanice bez zmeny | – |
| Náhľad a potvrdenie s rôznymi šancami | `odds_changed` s novým náhľadom (12.3) | – |
| Výsledok osobného boja po vyhodnotení dňa | ignorovaný pre rozkaz (deň je uzavretý), log info; `min_time_left_seconds` tomu bráni | – |
| Dvaja hráči v osobnom boji hlásia výsledok | dedupe `result_id`, prvý vyhráva | – |
| Catch-up po neaktivite (N dní) | príjem a údržba za každý deň; rozkazy sa vyhodnotia **iba za dni, keď bol niekto online** v posledných `catchup_order_days` (1), ostatné dni rozkaz „čakal v doku“ (bez strát aj bez zisku vplyvu z flotily); C-pravidlá bežia, ale nové vojny počas catch-upu nevznikajú (iba clo a ponuky), aby sa skupinka nevrátila do vojny, o ktorej nevedela | – |
| Frakcia zmizne z configu | krivda a akcie archivované, ponuky zrušené | P2 |
| `@co` a extension mod s frakciou `@x` | validácia odmietne id s `@` | P1 |
| Hráč bez uuid (vanilla engine) | firma ani mocnosť nefungujú, pult to povie (`company.error.no_uuid`) | – |
| Prekročený strop stavu | orezanie logov a hlásení s warn; lode, rozkazy, vlastníctvo, krivda nikdy | – |
| Mod odstránený s pultom vo svete | vanilla správanie pri chýbajúcom objekte (zmizne); stav ostáva v mod storage | P2 |

---

## 21. Fázy a rozsah verzií

| Fáza | Verzia | Obsah | Závislosti |
|---|---|---|---|
| **P0 – Vplyv** | v1.0 | `@co` vo FIS, zdroje vplyvu (obchod, zmluvy, eskorty, investícia, zanedbanie), prevzatie/strata s hysterézou, príjem a správa staníc (bez cla), úrovne moci, Územie v termináli Firma a na pulte (iba čítanie + Investovať), firma vo vrstve Frakce, denník `power.station_*`, `tier_changed` | firma C1 (`trading-company.md`), FIS `applyExternal`, zmluvy 02, mapa P1 |
| **P1 – Vlastníctvo a reakcie** | v1.0 | clo, vývozná politika a embargo (s reťazcami), osobné cenové riadky, krivda a C1–C9 (C7 iba ak gangy existujú), pakty, aliancie, mier, kvadranty s mriežkovým náhradníkom, diplomacia na pulte | P0, reťazce I1 (embargo dole po prúde), reputácia 05, nájazdy 08 A (vstupy `co_war`), gangy 27 (C7) |
| **P2 – Flotila** | v1.0 | `sb2_command_console`, typy lodí, lodenica, údržba, posádka, dôstojníci (abstraktní), limit podľa úrovne, záloha, skupiny, rozkazy Eskorta/Hliadka/Preprava `supply`/Stráž/Blokáda/Návrat, vyhodnotenie so `sb2_convoy_risk`, stretnutia (bez osobného boja), Hlásenia, rádio, kniha, vrstva 7 Firma | P1, riziko konvojov A (hotové), firma C1; voliteľne sektory |
| **P3 – Pripojiť sa a hĺbka** | v1.0+ / v2.0 | osobný boj (instancia z eskorty B, spojenci z flotily), Preprava `depot` (sklady firmy C2), rozvoj prevádzky, materiál lodí, vyslanie vanilla člena posádky (sonda C0.5 / F46), pomenované sektory namiesto mriežky, F44 lode v systéme, F45 vlastník v okne obchodníka | P2, eskorta B, firma C2, sektory, F25, Tactical Space Combat (prepnutie stretnutia) |

**Ťažba (rev. 25) sa delí do troch častí a viaže sa na fázy vyššie:**

| Fáza | Verzia | Obsah | Závislosti |
|---|---|---|---|
| **M-A – Základňa** (s P1) | v1.0 | `sb2_mining_claim`, registrácia na holdingu, výkup a meranie, hodnotenie výkonu, výroba bez dozoru, predaj do `pool`, eventy `co_mining_supply` a `chain_cause` `co_mining_stopped`, zdroj vplyvu `mining`, P ťažby, krivda ťažby a koncesia, `mining_net`, Územie → Ťažba (iba základne) | P0 (firma, `@co`), holding a listina (`raids.md` A), reťazce I2 (pre `chain_cause`); F17 voliteľne (stav siete, rezerva paliva) |
| **M-B – Plošiny** (s P2) | v1.0 | nákup a umiestnenie plošiny, ložiská systémov, výroba, zásoba, posádka, palivo, údržba, moduly (vrátane poľa, ak F20 existuje), odvoz rozkazom `haul mining`, Stráž plošiny, abstraktné nájazdy a výpalné gangov, C2/C6 blokáda plošiny, zabratie vo vojne, presun, vyťaženie ložiska | M-A, P2 (flotila, rozkazy), nájazdy 08 A (cieľ `platform`), gangy 27 (výpalné, voliteľne) |
| **M-C – Hĺbka** (s P3) | v1.0+ / v2.0 | živá obrana plošiny („Pripojiť sa“ do `sb2_enc_station`), plošina v navigácii systému (F53), odvoz skutočných FU itemov do skladu firmy (`depot`), zberač plynov na plynných obroch (kategória `fuel`), kvapalné ložiská cez F19, ložisko z celestial na hoste (F52) | M-B, eskorta B2, F25/F49, firma C2 |

Brzda z `CLAUDE.md` platí: implementácia až po overení hlavnej slučky v hre; P0 až po firme C1.

**Sondy C0 (pred P2/P3):** C0.1 zrkadlo F4 unesie `pw` 5 KB (s ťažbou, rev. 25) s throttlom; C0.2 `player.radioMessage` z player skriptu s textom z kľúča; C0.3 typ sveta pre umiestnenie pultu (`world.type()`, loď, FU stanica, holding); C0.4 poloha lode hráča na klientovi (`celestial.currentSystem` alebo ekvivalent v pane); C0.5 pridať/odobrať člena posádky hráča zo skriptu mimo `scripts/companions/player.lua` (správa `recruits.offerRecruit`, `dismissCompanion`).

---

## 22. Engine (návrh riadkov pre `docs/engine-fork.md` sekciu 3; doc sa tu needituje)

Pri prvom písaní bolo najvyššie číslo F43 (`trading-company.md`); tento doc pridal F44–F46. Medzitým: F47–F48 `docs/terraforming.md`, F49–F51 `docs/convoy-escort-b.md`. **Ťažba (rev. 25) čísluje od F52.** P0–P2 ani M-A/M-B **nepotrebujú** novú zmenu enginu: stav je v mod storage (F34 pre veľkú rezervu), správy cez universe host (F2), zrkadlo F4, mapa F14, osobný boj je JSON instance world + stagehand (ako eskorta), autor operácie C0.2/F41.

| # | Funkcia | Prečo Lua nestačí | Náročnosť (odhad) | Upstream | Fáza |
|---|---|---|---|---|---|
| F44 | Pohyblivý objekt systému s cieľom a menovkou: `universe.systemMoveObject(systemLocation, uuid, targetOrbitOrPos, speed)`, `parameters.displayName` a farebný index pre ikonu v navigácii (rozšírenie F25) | F25 vie objekt iba vytvoriť a zmazať; lode flotily na ceste a stretnutie „pri Kepler“ by mali letieť k cieľu a niesť meno lode a farbu firmy | M | možno (s F25) | P3, voliteľné (kozmetika a vstup priletením) |
| F45 | Vlastník stanice v hlavičke okna obchodníka: `interactData.stationOwner = { label, color, emblemImage }` (vedľa F1 `sellPrices`/`priceReason`) | MerchantPane je natívny C++; hráč má na stanici firmy vidieť, že je „naša“, nielen v cenovom riadku | S | možno | P3, voliteľné |
| F46 | Lua API posádky hráča: `player.crewMembers()`, `player.removeCrewMember(uuid) -> json`, `player.addCrewMember(json)` (iba vlastná loď, s limitom `crewSize`) | vanilla posádka žije v `storage.recruits` skriptu `scripts/companions/player.lua`; vyslanie člena za dôstojníka a návrat potrebuje bezpečný presun bez duplikácie | S–M | možno | **iba ak sonda C0.5 zlyhá**, P3 |
| F52 (rev. 25) | Dotaz na svety systému z universe skriptu: `universe.systemWorlds(systemLocation) -> [{ world, type, size, biome }]` (čítanie celestial databázy na serveri) | ložisko plošiny (asteroidové pole, plynný obor, rudné planéty) má určiť host deterministicky; dnes `celestial.*` existuje iba na klientovi, preto fallback = klient pošle súpis pri nákupe (trust-based, prvý zápis vyhráva, 25.5.1) | S | možno | M-C, voliteľné |
| F53 (rev. 25) | Trvalý objekt systému s vlastníkom: `universe.systemSpawnObject(system, type, { permanent = true, uuid, displayName, colorIndex })` + odstránenie (rozšírenie F25/F49 o perzistenciu v `SystemWorld` storage) a `warpAction` do instancie plošiny | plošina má byť v navigácii systému stále (meno, farba firmy), vstup priletením pre živú obranu; F25/F49 sú dočasné objekty s `lifeTime` | M | možno (s F25) | M-C, voliteľné (kozmetika a vstup) |
| doplnok F17 (bez čísla) | `powerGrid.networkInfo(entityId)` vráti aj `fuel_reserve_j` (palivo v generátoroch siete prepočítané na J), `avg_draw_w` a `uptime_pct` za posledné okno | výroba základne bez dozoru má trvať, kým by sieť reálne mala palivo (25.3); FU sieť to sama nepočíta | S (nad F17 počítadlom paliva G3) | s F17 | M-A, voliteľné (bez neho strop 3 dni) |

**Zamietnuté pri návrhu ťažby:** udržiavať sektory základne načítané bez hráča (chunk keep-alive), aby FU stroje bežali naozaj. Porušuje strop výkonu (stovky objektov FU bežia každý tick), v co-ope by zaťažilo hostiteľa za každú základňu; abstraktný odhad z nameraného výkonu (25.3) dá ten istý herný efekt za O(1) denne.

Test riadkov: F52 gtest dotazu (súpis svetov systému sa zhoduje s klientskym `celestial.children`) + in-game nákup plošiny ukáže rovnaké ložisko u hosťa aj hostiteľa; F53 gtest perzistencie objektu cez reštart servera a odstránenia + in-game plošina viditeľná v navigácii po reštarte, prílet warpne do instancie; doplnok F17 gtest rezervy paliva (2 generátory s palivom, známy odber → `fuel_reserve_j` ± 1 %). F44 gtest pohybu objektu po dráhe a menovky + in-game loď firmy letiaca v systéme; F45 vizuálna kontrola hlavičky na stanici firmy a jej absencia inde; F46 gtest serializácie člena posádky (odobrať → pridať = rovnaký seed, meno, uniforma) a in-game: vyslať člena, reštart, odvolať, člen je späť práve raz.

---

## 23. Otvorené otázky pre autora (s navrhnutou odpoveďou)

| # | Otázka | Návrh |
|---|---|---|
| 1 | Vplyv firmy v tabuľke FIS ako kľúč `@co`, alebo vlastná tabuľka? | **`@co` vo FIS** (4.1): jeden koláč, normalizácia rieši súperenie; FIS dostane malé aditívne zmeny a ostáva jediný zapisovateľ |
| 2 | Zdroje a sily vplyvu (obchod +0,1 %/1 000 px, zmluva 75 % vplyvu vydavateľa, zanedbanie −1 %/deň po 5 dňoch)? | áno ako štart; cieľ: prvé prevzatie po ~4–6 večeroch aktívnej skupinky, kalibrovať simuláciou (test 24.1 bod 4) a playtestom |
| 3 | Prahy prevzatia 50 % + náskok 5 % 2 dni, strata pod 40 % alebo predbehnutie 3 dni, upevnenie 5 dní? | áno; firma má vyšší prah než sféra NPC (40 %), hysteréza 10 p. b. |
| 4 | Clo 0–20 %, polovica do ceny dovozu, −2× váha konvojov, 25 % hodnoty konvoja do fondu; členovia bez výnimky? | áno; clo je trhová cena, nie osobný poplatok, preto bez výnimky (nič netreba overovať na klientovi) |
| 5 | Ceny a údržba lodí (rev. 25: nákladná 14 000 / 70, hliadkovač 16 000 / 90, fregata 28 000 / 180, krížnik 72 000 / 550 px/deň, posádka 10 px/deň, dôstojník 5 000 px)? | áno ako prvý návrh (odhad); kalibrovať tak, aby malá firma platila ~520 px/h za dve lode a dominantná ~8 300 px/h, pri príjme dominantnej firmy s ťažbou ~27 000 px/h hrubo (25.12) |
| 6 | Majú lode stáť aj materiál (FU tyče), nie iba pixely? | P2 iba pixely s cenou podľa ceny kovov na lodenici; P3 voliteľná zľava za dodaný materiál zo skladu firmy |
| 7 | Posádka: abstraktná najímaná na staniciach, alebo z reálnych vanilla/FU členov posádky? | abstraktná (9.4) + abstraktní dôstojníci s rolami vanilly; vyslanie reálneho člena posádky až P3 po sonde C0.5 (F46 iba ak zlyhá) |
| 8 | Kto smie dávať rozkazy a robiť politiku (vojna, clo, pakty)? | rozkazy každý člen; politika každý člen s dvojitým potvrdením a oznámením, prepínač firmy `politics_by = founder` pre skupiny, ktoré chcú |
| 9 | Strata lode: zničenie hneď pri `lost`, alebo poškodenie? | `lost` = −70 stavu; zničenie až pri stave 0 (loď, ktorá už bola poškodená); vráti sa 10 % ceny; strop 1 strata lode za deň |
| 10 | „Pripojiť sa“ odkiaľkoľvek, alebo iba blízko stretnutia? | do `neighbour_distance` (2) od systému stretnutia alebo z pultu na stanici firmy v tom istom kvadrante; okno do najbližšieho denného kroku |
| 11 | Výsledok osobného boja nahradí hod (aj prehra = strata)? | áno, rovnako ako eskorta: výhra ≥ 50 integrity bez strát, výhra < 50 poškodenie, prehra strata; karta to povie vopred |
| 12 | Limity flotily 2/3/5/8/12/15 podľa úrovne, nadbytok do zálohy? | áno, rev. 25 ako **sloty** (nákladná loď 0,5); záloha namiesto mazania (no silent loss) |
| 13 | Riziko aj počas presunu lode k cieľu rozkazu? | nie v P2 (čitateľnosť, menej hodov); presun je čas, nie riziko. Prehodnotiť s combatom |
| 14 | Vojna NPC s firmou oddelene od FIS `at_war_with` (jedna vojna NPC–NPC + jedna s firmou)? | áno, `co_war` v stave mocnosti; frakcia vo FIS vojne nezačne vojnu s firmou (C5: „nebojuje na dvoch frontoch“), ale môže blokovať a najímať gangy |
| 15 | Tvrdý strop počtu vlastnených staníc? | nie; správa staníc rastie +5 % za každú nad 8 a frakcie sa proti rozpínavosti spájajú (krivda, aliancie nepriateľov) |
| 16 | Kvadranty pred pomenovanými sektormi: mriežka 8 × 8, alebo čakať na sektory? | mriežka ako náhradník od P1 (mená „Kvadrant 12–7“), sektory ju neskôr nahradia jedným prepočtom; sektory treba navrhnúť pred P3 |
| 17 | Najatý gang (C7): ukázať objednávateľa hneď? | áno akciu frakcie (panel frakcie a Deník: „Apex najíma gang proti firme“, transparentná AI); identitu gangu podľa intelu gangu |
| 18 | Verzie: P0–P2 v1.0, P3 v1.0+/v2.0? | áno; P2 je plná hra bez osobného boja, P3 sa viaže na eskortu B a combat |
| 19 | Číslo feature v roadmape a úprava vety „Nie je to RTS. Hráč má jednu loď, nie flotilu“ (`roadmap.md` riadok 24)? | feature **34 Player Power**; vetu zmeniť na „Nie je to RTS: flotila firmy dostáva rozkazy z veliteľského pultu, výsledky počíta galaxia“ |

**Nové otázky k ťažbe (rev. 25):**

| # | Otázka | Návrh |
|---|---|---|
| 20 | Počíta sa ťažba do moci P? | áno: základňa 1 / 2, plošina 2 / 3, spolu strop 10; neutrálna osada, nečinná a zabraná plošina 0 (7.3, 25.7) |
| 21 | Prahy úrovní: Regionálna 18 → 20, Dominantná 32 → 40, Hegemón 50 → 60; Koncern 8 ostáva? | áno; samotná ťažba dovedie najviac ku Koncernu, vyššie úrovne chcú územie |
| 22 | Limit flotily v slotoch s nákladnou loďou za 0,5? | áno; logistika nesmie vytlačiť bojové lode, ktoré plošiny chránia; počty z rozhodnutia autora (2–3 / 10–15) platia pre bojové lode |
| 23 | Má základňa vyrábať aj bez hráča na svete? | áno, abstraktne: 40 % nameraného výkonu, najviac 7 dní od poslednej návštevy (s F17 kratšie podľa paliva, bez F17 3 dni); iba pixely, ponuka a vplyv, nikdy itemy |
| 24 | Musí byť základňa na holdingu (listina `sb2_colony_charter`)? | áno; v režime „neutrálna osada“ dáva peniaze a ponuku, ale nie vplyv ani P a nie je terčom nájazdov (opt-in ostáva) |
| 25 | Výkup rudy 0,25 × FU cena × `M_ore` (obchodník 0,2)? | áno; o štvrtinu lepšie ako obchodník, aby sa oplatilo napojiť stroje, a stále bez slučky „kúp a vlož“ (nákup ~1,0×) |
| 26 | Plošina 45 000 px, údržba ~450 px/deň, výroba 6 000 px hodnoty/deň pri bežnom ložisku (návratnosť ~48 dní bežné, ~27 bohaté, vrátane nákladnej lode)? | áno ako odhad; cieľ návratnosti 7–12 večerov skupinky, chudobné ložisko sa zámerne neoplatí; kalibrovať playtestom |
| 27 | Strop plošín podľa úrovne 0/1/2/3/4/6? | áno; Spolok iba základne, plošina od Firmy s územím |
| 28 | Vyťažiteľné ložisko a presun plošiny? | áno: zásoba ložiska ~120 dní bežnej výroby, pod 20 % výroba klesá, presun 10 % ceny a 3 dni |
| 29 | Zabratie plošiny vo vojne: strata, alebo návrat pri mieri? | zabraná plošina nevyrába pre firmu; vráti sa automaticky pri mieri (podmienka každej mierovej ponuky); po 20 dňoch zabratia ťaží pre frakciu (ponuka v jej staniciach), nikdy nezmizne bez udalosti |
| 30 | Koncesia frakcii (10 % z predaja ťažby v jej sfére) namiesto krivdy? | áno; voľba na plošine/základni, zruší krivdu ťažby a dá frakcii malý vplyv; čitateľný obchod „platím za pokoj“ |
| 31 | Výpalné gangu z plošiny v jeho území (8 % × sila gangu)? | áno, ako ponuka s voľbou Zaplatiť / Odmietnuť (vzor výpalného z `gang-networks.md`); odmietnutie = vstup nepriateľstva nájazdu na plošinu |
| 32 | Odvoz skutočných FU itemov rudy z plošiny do skladu firmy? | až M-C a iba výslovnou voľbou (`depot`), so stropom za deň; v M-B iba predaj a ponuka (abstraktné, nič nevzniká v inventári) |
| 33 | Zberač plynov na plynných obroch (kategória `fuel`) a kvapalné ložiská cez F19? | M-C, voliteľné; ten istý model plošiny s inou kategóriou |
| 34 | Riadok 113 roadmapy „Ťažobné plošiny a vlastná stanica (v2.0)“? | ťažobné plošiny a základne presunúť do v1.0 ako súčasť 34 Player Power; vlastná obchodná stanica ostáva v2.0 |

---

**Rozhodnutie autora 2026-12-31:** všetky navrhnuté odpovede v sekcii 23 (1–19) aj v rev. 25 (20–34, ťažobné holdingy) sú prijaté. Riadky enginu F44–F46 a F52–F53 sú zapísané v `docs/engine-fork.md`.

## 24. Test plan

### 24.1 Unit testy (`python3 tools/run_lua_tests.py`, Lua 5.1/5.3/5.4)

1. Config: platný prejde; `tiers` nezoradené, `rules.order` bez C4, `influence.id` bez `@`, neznáma rola v `crew_role_map`, pravdepodobnosť 1,5 = chyba s názvom poľa.
2. FIS: frakcia s id `@x` v configu odmietnutá; `applyExternal` s `@co` mení vplyv a normalizuje (príklad 4.3: 0,481 / 0,439 / 0,080); `sphereOwner` ignoruje `@co` a vráti `nil` pre `power_owner`; R4 nevyberie stanicu firmy; existujúce testy FIS prejdú.
3. Zdroje vplyvu: obchod 9 000 px → +0,009; strop +0,01; zmluva blockade relief so 100 % členmi → +0,0225; zanedbanie po 5 dňoch −0,01 (vlastnená −0,005); investícia 20 000 px pri 0,44 tier 4 → +2,66 %; denný strop 3 %.
4. Simulácia: 60 dní, 3 frakcie, 8 staníc, skupina so 6 000 px obchodu a 1 zmluvou denne na jednej stanici → prevzatie medzi dňom 8 a 20; bez aktivity firma neprevezme nič.
5. Hysteréza: 0,50 + náskok 1 deň → nie; 2 dni → prevzatie; pokles na 0,45 → bez straty; 0,39 tri dni → strata; upevnenie 5 dní blokuje stratu poklesom, nie obliehaním (10 dní blokády → strata, vplyv 0,30).
6. Clo: 10 % → regional event +5 % iba na dovážané kategórie, váha konvojov 0,8, príjem konvoja 12 000 px = 300 px; prirážka proti F zvýši iba príjem z konvojov F a krivdu.
7. Embargo rudy pre F: konvoje rudy do staníc F sa neplánujú; huta F pod prahom dostupnosti dostane `chain_cause = power_embargo`; prebytok doma má doplnkový dôvod.
8. Príjem: Fenrir (tier 4, co 0,55) 630 + 300 − 240 = 690; blokovaná × 0,5 bez cla; 9. stanica zvýši správu o 5 %; nezaplatená správa → `unpaid_garrison`, pool nikdy záporný.
9. Kvadranty: mriežka 8 × 8, 2 stanice s podielom 0,64 → vlastníctvo; 0,49 dva dni → strata; bonus príjmu 1,10.
10. Moc (rev. 25): P = Σ tier + 4 × kvadranty + min(10, P ťažby); prahy 0 / 1 / 8 / 20 / 40 / 60; príklad 7.3 (19 + základňa 1 = 20 → Regionálna); ťažba 16 bodov sa oreže na 10; úrovne a hysteréza 0,85; pokles úrovne presunie najnovšie lode do zálohy a plošiny nad stropom do `idle`, nič sa nezmaže; sloty: 6 nákladných = 3 sloty, 15 trupov z 9.3 = 12 slotov.
11. Krivda: prevzatie +0,30, decay −0,02, dar −0,05 za správnu cenu, strop −0,15/deň.
12. C-pravidlá: poradie C1, C2, C5, C6, C7, C4, C3, C8, C9; slabá frakcia (ratio 0,4) s krivdou 0,9 nedostane vojnu ani blokádu, dostane C7 (s gangom) alebo C3; silná s 0,8 a ratio 0,7 → C5; frakcia vo FIS vojne nedostane C5; strop 2 nové akcie za deň; clo trvá do krivdy < 0,25.
13. C4: Floran vo vojne s Apex, Apex blokuje firmu (krivda 0,64) → ponuka aliancie Floranom s krivdou < 0,3 a reputáciou ≥ Neutrálny; prijatie → S × 1,25 v sfére Floranov; predaj strategického tovaru Apexu → koniec aliancie, krivda +0,3.
14. Rozkaz – príklad 10.2: zdroje 25 / 12 / 15 % → `p_enc` 0,4397; S 10,60 vs 9,58 → `p_win` 0,584; šance 74 / 17 / 9 (zaokrúhlené), súčet presne 1; Blokáda `p_enc = 1`; bez zdroja `ok = 1`.
15. Determinizmus: rovnaký seed, rozkaz a deň → rovnaký výsledok; dvojfázový deň dáva rovnaké celkové rozdelenie (Monte Carlo 10 000 seedov ± 1 p. b.).
16. Poškodenie a posádka: `damaged` −25 všetkým, `lost` −70 najslabšej; stav 0 → `wrecked`, `salvage` 10 %; straty posádky 10 % / 40 %, medik polovica; strop 1 strata lode za deň (druhá → `damaged`).
17. Údržba (rev. 25): malá firma 260 px/deň, dominantná 4 140 px/deň (príklad 9.3); nedostatok poolu → `unpaid_days`, dezercia 25 % od 3. dňa, loď pod minimom `idle`.
18. Lodenica: cena s `M_refined_metal` 1,27 → × 1,081; Nepriateľ vlastník +15 %, Úhlavný odmietne; vojna s firmou `refused_war`; úroveň pod `min_tier` → `tier`; limit → `cap`.
19. `orderIssue` so zmenou šancí > 2 p. b. → `odds_changed` s novým náhľadom, rozkaz nevznikne; loď v inom rozkaze → `ship_busy`.
20. Stretnutie: `engagementJoin` mimo vzdialenosti → `too_far`; < 600 s → `too_late`; výsledok `won` 60 → `ok`, `won` 40 → `damaged`, `failed` → `lost`; dedupe `result_id`; výsledok po uzavretí dňa ignorovaný.
21. Catch-up: 10 dní bez hráčov → príjem a údržba 10×, rozkazy iba za posledný deň, žiadna nová vojna, clo a ponuky áno.
22. Kniha: `territory_income` a `fleet_upkeep` raz denne, `invest`/`ship_buy` s autorom; zrkadlo `pw` < 4 KB pri 15 lodiach a 15 staniciach.
23. Fail-closed: poškodený `sb2_power_fleet` → mocnosť vypnutá, nič sa nezapísalo; výnimka v kroku → deň dokončený bez mocnosti.
24. Výkon: denný krok s 200 stanicami, 10 frakciami, 15 rozkazmi < 2 ms (fake backend).
25. i18n: všetky nové kľúče v en/sk/cs so zhodnými placeholdermi.
26. Ťažba – config (rev. 25): neznámy FU stroj v `sb2_mining_machines.config` je iba warn (FU ho mohlo premenovať), záporná kapacita alebo `sale_ratio ≥ guard` (0,9) = chyba s názvom poľa; `richness` neznámeho ložiska = chyba.
27. Základňa – relácia: 30 min načítaného sveta s výkupom 3 000 px hodnoty → hodnotenie `rated` 3 000/deň; relácia nad kapacitou strojov sa oreže na kapacitu a hlásenie to povie; netrackované itemy (kameň) sa nevykúpia; duplicitné `session_id` sa započíta raz; relácia z neregistrovaného claimu odmietnutá.
28. Základňa bez dozoru: hodnotenie 6 000, 4 dni bez návštevy → 4 × 6 000 × 0,4 = 9 600 px hodnoty; 9. deň po návšteve 0 (strop 7); bez F17 od 4. dňa 0; posledná relácia v blackoute → 0 s dôvodom „základňa bez energie“; rezerva paliva F17 na 2 dni → iba 2 dni.
29. Predaj: 6 000 px hodnoty pri `M_ore` 0,95 → 1 425 px do `pool`; koncesia 10 % → 1 283 a frakcia dostane riadok; výpalné gangu 8 % × sila 0,9 → −7,2 %.
30. Ponuka: 6 000 px → event `co_mining_supply` 0,06 na stanicu systému (strop 0,15); zastavenie ťažby → event vyprší d+2; huta, ktorej ≥ 25 % vstupu rudy za 7 dní bola ťažba firmy, dostane `chain_cause = co_mining_stopped` s dôvodom (energia / nájazd / blokáda / vyťažené).
31. Plošina: bežné ložisko, plná posádka, palivo → 6 000/deň; posádka na minime → × 0,6; nedostatok paliva (dostupnosť `fuel` < 0,2) → × 0,5 s dôvodom; zásoba plná (5 dní) → výroba 0 a hlásenie; nákup nad stropom úrovne → `reason = platform_cap`; ložisko pod 20 % → lineárny pokles výroby.
32. Odvoz: 1 nákladná, zásoba 12 000 → odvoz 8 000 za deň, predaj v cieli a príchod rudy; cieľ v sfére frakcie s C8 → clo 10 %; kontakt na trase → bežné vyhodnotenie 10.2, `lost` = náklad dňa stratený.
33. Nájazd na plošinu (abstraktne): D = moduly + Stráž (S × 0,5, strop 6) + pole × podiel prevádzky; výhra/prehra podľa `raids.md` 7.3; prehra → zásoba ukradnutá, stav −30, 2 dni bez výroby, posádka −20 %; stav 0 → `disabled`, nikdy zmazaná.
34. Krivda ťažby: plošina vo sfére F → +0,01/deň, bohaté ložisko +0,015, strop 0,03; koncesia → 0; mimo sfér 0 (ale gang v území dá výpalné).
35. Vojna: C2 s plošinou ako cieľom 10 dní → `seized`; mier → plošina späť `active` (zásoba 0); 20 dní zabratia → ponuka rudy pre F, firma nič.
36. Príklad 25.12: malá firma ~1 650 px/deň čisto, dominantná ~7 150 px/deň; výkon ťažby dňa < 0,2 ms pri 6 základniach a 6 plošinách.

### 24.2 In-game (autor, fork build v `C:\Users\rasti\sb2_engine`, hra pred inštaláciou vypnutá)

1. (C0, 10 min) Sondy C0.1–C0.5 podľa 21; výsledky do `prototypes/results/`.
2. (3 min, P0) Firma založená, Seed demo, terminál Firma → Územie: stanice s vplyvom firmy 0 %; obchod 10 000 px na stanici + „Ďalší deň“ → +1 % s riadkom „obchod členov“.
3. (3 min, P0) Investuj 30 000 px na jednej stanici dva dni (admin „+pixely do fondu“): predpoveď sa zmení, po splnení prahu 2 dni → prevzatie, rádio, Deník `power.station_taken`, mapa (Frakce) vo farbe firmy, kniha `invest`, `territory_income`.
4. (3 min, P1) Clo 15 % na prevzatej stanici: u obchodníka „+7,5 % clo firmy“ na dovážaný tovar, záložka Konvoje „menej konvojov“, ďalší deň príjem v knihe; panel bývalého vlastníka ukáže krivdu a C8 → osobné clo u jeho obchodníkov.
5. (3 min, P1) Admin „krivda Apex 0,65“ + „Ďalší deň“: Apex blokuje stanicu firmy, cena +30 % „blokáda Apex“, Územie „obliehaná“, vplyv −2 %/deň.
6. (2 min, P1) Embargo rudy pre Apex na vlastnenej bani: o 1–2 dni apexská huta „chýba ruda na rafináciu (embargo firmy …)“.
7. (3 min, P2) Polož pult na lodi, E: tri záložky; mimo povolených svetov hláška. Kúp nákladnú loď a hliadkovač na lodenici (cena s riadkom kovov), najmi posádku; limit 2 sloty (Spolok): druhá nákladná loď prejde (1,5 + 0,5 = 2), druhý hliadkovač nie (rev. 25).
8. (5 min, P2) Rozkaz Eskorta s náhľadom (tri čísla, riadky dôvodov); „Ďalší deň“ ×3: hlásenia, rádio, pri kontakte stretnutie; výsledok v knihe/denníku; stav a posádka sa zmenia podľa výsledku.
9. (3 min, P2) Vyprázdni fond (admin), „Ďalší deň“ ×4: čiastočná platba, `unpaid_days`, dezercia s hlásením, žiadny záporný zostatok.
10. (8 min, P3) Stretnutie → Pripojiť sa: warp do doku, spojenci vo farbe firmy, vlny; výhra → rozkaz `ok`; druhé stretnutie prehrať → `lost`, loď −70.
11. (co-op, 5 min) Dvaja členovia: obaja vidia pult a hlásenia; druhý zmení rozkaz prvého → journal; hosť (nečlen) iba čítanie; dvaja v jednom stretnutí, výsledok raz.
12. (M0 sonda, 30 min, pred M-A) Postav malú a strednú základňu z FU strojov (medený/železný kameňolom + drvič; titánový kameňolom + 2 extrakčné laboratóriá MKII + kvantový extraktor) s FU elektrinou, nechaj bežať 30 min (1 ekonomický deň) a zapíš hodnotu rúd na výstupe (FU `price`); výsledok kalibruje kapacity v `sb2_mining_machines.config` a odhady 25.4. Overí aj predpoklad M-P1: sieť kheAA (`kheAA_containerLink`) plní cudzí kontajner (náš claim).
13. (5 min, M-A) Polož listinu a `sb2_mining_claim`, pripoj ho do siete kheAA: claim ukáže stroje, kapacitu, stav siete; rudy sa vykupujú, netrackovaný kameň ostane s hláškou; odíď zo sveta, „Ďalší deň“ ×2: v Územie → Ťažba „bez dozoru 40 %“, `mining_net` v knihe, na stanici systému riadok „−X % ťažba firmy“.
14. (3 min, M-A) Vypni generátor (blackout): claim „spracovanie stojí: bez energie“, kameňolom kope ďalej; po odchode „Ďalší deň“: výroba bez dozoru 0 s dôvodom; na hute v okolí po 1–2 dňoch „chýba ruda (ťažba firmy stojí: energia)“.
15. (5 min, M-B) Kúp plošinu na pulte v systéme s asteroidovým poľom (náhľad ložiska, ceny, údržby, krivdy), najmi posádku, rozkaz Preprava `mining` pre nákladnú loď: „Ďalší deň“ ×3: zásoba, odvoz, predaj v knihe, cena rudy v cieli klesá s dôvodom.
16. (3 min, M-B) Admin „krivda Apex 0,65“ s plošinou vo sfére Apex: C6 blokuje plošinu (výroba 0, dôvod); Stráž plošiny dvoma loďami dva dni → blokáda padne. Admin nájazd gangu na plošinu bez Stráže → prehra, zásoba ukradnutá, hlásenie a Deník s príčinou.
17. Výsledky: `python3 tools/local_dev.py results` (vplyv firmy po dňoch, prevzatia, C-akcie, rozkazy a šance vs výsledky, max čas kroku mocnosti < 2 ms, veľkosť `pw`; od rev. 25 aj relácie základní, hodnotenie výkonu, výroba plošín a `mining_net` po dňoch).

---

## 25. Ťažobné holdingy firmy (rev. 25, 2026-12-31)

Všetky čísla v tejto sekcii sú **odhad na kalibráciu** (sonda M0 v 24.2 bod 12 a playtest). Ekonomický deň = 30 min hrania (`docs/economy-system.md`); „px/deň“ je teda za pol hodiny hrania skupinky.

### 25.1 Ciele a princíp

| Cieľ | Princíp |
|---|---|
| Ťažba je **skutočný** zdroj peňazí a moci firmy, nie dekorácia; malú firmu s 2–3 loďami uživí, dominantnej dá zisk nad údržbu | zmysel flotily, EVE-like ekonomika |
| Planetárna základňa sa stavia **z FU strojov** a hráč ju vidí fungovať; mod iba meria a predáva | FU compatibility first, Transparent depth |
| Plošina ťaží bez hráča, ale stojí posádku, palivo a ochranu; je lákavým cieľom | X4/EVE, Emergent storytelling |
| Každý efekt ťažby na cenu, reťazec a frakciu má riadok dôvodu s menom holdingu a firmy | čitateľnosť |
| Denný výpočet O(holdingy), žiadny sken sveta, žiadne udržiavanie chunkov | Performance < 1 ms |
| Výroba bez hráča **nikdy** nevytvára FU itemy (iba pixely, ponuku, vplyv); itemy vznikajú len skutočnými strojmi FU alebo výslovnou voľbou v M-C | žiadna duplikácia obsahu FU |

**Nie je cieľom:** nekonečný automat na peniaze. Ložiská sa vyťažia, vlastná ponuka znižuje cenu rudy v regióne, plošiny zvyšujú správu (`admin_mult`), krivdu a nepriateľstvo.

### 25.2 Planetárna základňa: registrácia

| Prvok | Návrh |
|---|---|
| Objekt | **`sb2_mining_claim`** („Ťažobná licencia firmy“): kontajner 16 slotov v štýle FU strojov (sprite 16×24, generátor v `prototypes/sprites/`), recept tier 2 z vanilla materiálov, odomknutý členom firmy |
| Podmienka | svet je **holding** (`raids.md` 3: listina `sb2_colony_charter` do `holding_radius`), položil ho člen firmy, na svete ešte nie je iný claim, svet nie je loď hráča ani `playerstation` (vzor 12.1); inak hláška s dôvodom („Ťažba sa registruje iba na holdingu: polož listinu kolónie“) |
| Poplatok | `claim_fee` 2 000 px z `pool` (riadok `claim_fee`); strop `max_bases` 6 (pod stropom holdingov 8) |
| Napojenie | claim je **cieľový kontajner siete kheAA** (`kheAA_containerLink` vedľa neho, predpoklad M-P1); hráč do neho smeruje výstup kameňolomov a extraktorov (smartbox `splitter`/`comparer` FU, ak chce časť rudy pre seba) |
| Výkup | každých 10 s (`scriptDelta` 600) claim spotrebuje itemy **sledovaných kategórií** (`ore`, voliteľne `crafting_material` a `fuel` podľa configu; tagy `sb2_economy_tags`) a pripíše ich FU hodnotu (`price` × počet) do otvorenej relácie; nesledované itemy (kameň, piesok) nechá a pri plnom kontajneri hlási „plný: netrackovaný tovar, odfiltruj ho“ |
| Súpis strojov | pri registrácii, interakcii a raz za 30 min `world.objectQuery(claim, 60, { name = <zoznam z configu> })`: počet FU ťažobných strojov podľa typu → **kapacita** (25.4); nie je to sken sveta, ale ohraničený dotaz ako `defense_snapshot` v `raids.md` 6.1 |
| Elektrina | claim je spotrebič F17 s odberom 5 W (trieda `production`); `powerGrid.networkInfo` dá stav siete (normál / brownout / blackout), `uptime_pct` a s doplnkom F17 rezervu paliva. Bez F17 claim stav siete nevidí a odvodí ho z toho, či za posledných 5 min prišla nejaká ruda |
| Režim listiny | „neutrálna osada“ (`raids.md` 3): výkup, peniaze a ponuka bežia, ale holding nedáva vplyv ani P a nie je terčom nájazdov. Opt-in ostáva |
| Vypnutie | prepínač Výkup zapnutý / vypnutý; zničenie claimu alebo listiny = odregistrovanie s udalosťou (`mining.claim_removed`), nič sa nestratí potichu |

### 25.3 Meranie a výroba bez dozoru

```
relácia     = súvislý čas načítaného sveta s claimom (≥ session_min_seconds 300)
value_rel   = Σ FU price × počet vykúpených sledovaných itemov v relácii
norm_day    = min(capacity, value_rel × 1800 / seconds_rel)                 -- prepočet na ekonomický deň
rated       = EMA(norm_day, alpha 0,3)                                       -- „hodnotenie výkonu“ základne
unattended  = rated × unattended_factor (0,4) × power_ok                     -- deň bez hráča na svete
deň d       = measured_d + unattended × (1 − loaded_seconds_d / 1800)        -- čiastočne prítomný deň sa dopočíta
```

- **Kalibrácia:** kým základňa nemá 1 800 s načítaného času, `rated = 0` a UI píše „kalibruje sa (12/30 min)“. Hodnotenie sa nikdy nezvýši bez relácie (nič sa „nevyrába“ na papieri bez dôkazu, že stroje bežia).
- **Strop bez dozoru:** výroba bez hráča beží najviac `unattended_max_days` (7) od poslednej relácie; s doplnkom F17 najviac `fuel_reserve_j / (avg_draw_w × 1800)` dní (sieť len so solárnymi/veternými zdrojmi bez paliva má strop 7); **bez F17** najviac 3 dni. Potom „základňa bez dozoru stojí: navštív ju“.
- **`power_ok`:** posledná relácia skončila bez blackoutu za posledných 5 min a `uptime_pct ≥ 0,8`; inak 0 s dôvodom „základňa bez energie (blackout 14:20)“. Brownout v relácii sa prejaví prirodzene nižším `norm_day` (spracovanie stálo).
- **Kameňolom bez elektriny:** FU kameňolomy elektrinu nepoužívajú (2.1), takže výpadok siete výrobu len zníži o podiel spracovania; UI to rozlíši („kopanie beží, spracovanie stojí“).
- **Vyťaženie:** kameňolom vyťaží svoj obdĺžnik a skončí; `norm_day` padne a EMA ho do pár relácií stiahne. Ak dve po sebe idúce relácie majú `norm_day < 0,3 × rated`, udalosť `mining.base_depleted` („Kepler IV: výťažok klesol o 70 %: kameňolom dokopal?“).
- **Relácia sa nestratí:** claim drží `storage.unreported` (hodnota, sekundy, stav siete) a posiela ju cez prítomného hráča (vzor `raids.md` 6.1, objekt → player host → universe) s `session_id`, kým host nepotvrdí (outbox, dedupe). Itemy sú spotrebované iba raz a ich hodnota sa pripíše iba raz.

### 25.4 Stroje FU, kapacita a očakávaný výnos základne

`sb2_mining_machines.config` (odhad kapacity, kalibruje sonda M0; elektrina podľa FU `.object`):

| FU objekt | Typ | Elektrina (FU) | Kapacita (px hodnoty rudy/deň) |
|---|---|---|---|
| `network_quarry` (meď) | kopanie | žiadna (drôt) | 800 |
| `network_quarryiron` | kopanie | žiadna | 1 500 |
| `network_quarrytitanium` | kopanie | žiadna | 3 000 |
| `network_quarrydensinium` | kopanie | žiadna | 6 000 |
| `network_quarryultra` | kopanie | žiadna | 6 000 (FU ho považuje za „cheat“; kapacita sa nenafukuje) |
| `fu_woodensifter` | spracovanie | žiadna | 300 |
| `fu_rockcrusher` | spracovanie | 30 W | 1 000 |
| `isn_powdersifter` | spracovanie | 40 W | 1 200 |
| `extractionlab` | spracovanie | 10 J/extrakcia | 800 |
| `extractionlabadv` | spracovanie | 30 J/extrakcia | 1 500 |
| `quantumextractor` | spracovanie | 60 J/extrakcia | 3 000 |
| `isn_atmoscondenser`, `fu_liquidcondenser`, `kheAA_pump*` | plyny/kvapaliny (`fuel`, `crafting_material`) | 50 J/2 s, 15 W, – | 600 / 300 / 500 (iba ak config zapne tieto kategórie) |

`capacity = min(base_value_cap (12 000), Σ kapacita strojov)`. Kapacita je strop merania (proti vkladaniu kúpenej rudy), nie sľub výnosu.

**Očakávaný výnos (odhad, `sale_ratio` 0,25, `M_ore` = 1, celá ruda ide do claimu, hráč na svete ~20 % dní):**

| Profil | Stroje (príklad) | Elektrina | `rated` (px hodnoty/deň) | Prítomný deň | Deň bez dozoru | **Priemer px/deň** |
|---|---|---|---|---|---|---|
| Malá | železný kameňolom + drvič | 30 W (solár + batéria) | 3 000 | 750 | 300 | **~390** |
| Stredná | titánový kameňolom + 2 × extrakčné laboratórium MKII + drvič | ~90 W | 6 000 | 1 500 | 600 | **~780** |
| Veľká | densiniový kameňolom + kvantový extraktor + 2 × MKII + triedič | ~200 W (termálny/fisný reaktor) | 10 000 | 2 500 | 1 000 | **~1 300** |

Na porovnanie: tie isté rudy predané obchodníkovi dajú 0,2 × cena (o 20 % menej) a iba keď ich hráč fyzicky prenesie. Základňa sa teda oplatí hlavne tým, že **beží, keď skupinka robí niečo iné**, a že dáva vplyv a P.

### 25.5 Orbitálna ťažobná plošina

Plošina je **záznam v stave galaxie** ako loď flotily (nie entita, nie svet). Do M-C nemá vlastný svet ani objekt v navigácii.

| Prvok | Návrh (odhad) |
|---|---|
| Nákup | na pulte (12.1) alebo v termináli lodenice: `platform_price` **45 000 px**, stavba 4 dni; strop plošín podľa úrovne (7.3: 0/1/2/3/4/6) |
| Umiestnenie | systém, ktorý člen navštívil (lazy pravidlo) a je do `neighbour_distance` od známej stanice (odbyt a posádka); najviac 1 plošina firmy na systém; nie v systéme frakcie vo vojne s firmou |
| Ložisko (25.5.1) | trieda `poor` 0,6 / `normal` 1,0 / `rich` 1,5 / `asteroid` 1,25 × `tier_mult` podľa tieru systému (0,6 / 0,8 / 1,0 / 1,2 / 1,4 / 1,6 pre tier 1–6) |
| Výroba | `V = base_output (6 000) × richness × tier_mult × crew_factor × fuel_factor × condition_factor × depletion_factor` px hodnoty rudy/deň do **zásoby** |
| Posádka | min 8 / plná 12, najíma sa z poolu stanice ako lode (9.4), `crew_factor` rovnaký vzorec; pod minimom plošina stojí (`idle`, dôvod) |
| Palivo | `fuel_px` 80 × `M_fuel` stanice zásobovania (najbližšia známa stanica); dostupnosť `fuel` < 0,2 → `fuel_factor` 0,5 s dôvodom „nedostatok paliva (blokáda Apex v Kepler)“. Takto blokáda paliva siaha aj na plošiny |
| Údržba | `platform_upkeep` 250 + posádka 12 × 10 + palivo 80 = **~450 px/deň**, × `admin_mult` (6.3) |
| Zásoba | strop `stock_days` 5 × V (modul skladu +3 dni); plná zásoba = výroba 0 a hlásenie „Hlbina-1: sklad plný, pošli nákladnú loď“ |
| Stav | `condition` 0–100 ako lode; nájazd −30; ≤ 0 → `disabled` (bez výroby, nikdy nezmizne); oprava `0,3 × cena × chýbajúce/100` |
| Moduly | `turret` 12 000 px (+2 obrany, max 2), `field` 20 000 px (+3 obrany × prevádzka; vyžaduje F20 a palivo), `storage` 8 000 px (+3 dni zásoby), `drill` 25 000 px (+30 % výroby, ložisko sa míňa rýchlejšie) |
| Ložisko sa míňa | `reserve_px = reserve_days (120) × base_output × richness × tier_mult`; pod 20 % zvyšku výroba lineárne klesá k 0; udalosť `mining.deposit_low` pri 20 % |
| Presun | 10 % ceny, 3 dni bez výroby, zásoba ide s plošinou |

#### 25.5.1 Určenie ložiska

Deterministicky `sb2_prng.hash(world_seed, "deposit", system_key)` vážené súpisom svetov systému: asteroidové pole v systéme → trieda `asteroid`; inak `poor/normal/rich` s váhami 30/50/20 %, tier systému z najvyššieho tieru jeho planét. Súpis svetov vie dnes iba klient (`celestial.*`), preto ho pri prvom náhľade pošle klient (trust-based, **prvý zápis vyhráva**, ďalej pevné, vzor úkrytu gangu `gang-networks.md` 3.3). S F52 ho host prečíta sám. Ložisko je vidieť v náhľade pred nákupom („asteroidové pole, tier 4: 6 000 × 1,25 × 1,2 = 9 000 px/deň, zásoba ~120 dní“).

#### 25.5.2 Očakávaný výnos plošiny (tier systému 3, plná posádka, palivo OK, `M` = 1)

| Ložisko | V (px hodnoty/deň) | Predaj × 0,25 | − údržba 450 | − nákladná loď (70 + 5 × 10) | **Čisto px/deň** | Návratnosť 45 000 px |
|---|---|---|---|---|---|---|
| chudobné | 3 600 | 900 | 450 | 330 | **~330** | ~136 dní (neoplatí sa, iba pre vplyv/P) |
| bežné | 6 000 | 1 500 | 1 050 | 930 | **~930** | ~48 dní (~12 večerov) |
| asteroidové pole | 7 500 | 1 875 | 1 425 | 1 305 | **~1 300** | ~35 dní |
| bohaté | 9 000 | 2 250 | 1 800 | 1 680 | **~1 700** | ~27 dní (~7 večerov) |

Nákladná loď sa ráta celá, hoci jedna stačí aj na dve blízke plošiny (25.6).

### 25.6 Ekonomika: predaj, ponuka, reťazce, zmluvy

| Cesta | Pravidlo |
|---|---|
| **Predaj (základňa)** | denný súčet hodnoty × `sale_ratio` (0,25) × `M_ore` na **odbytovej stanici** (stanica v systéme základne, inak najbližšia známa do `neighbour_distance`; bez nej `no_market_ratio` 0,2 a bez ponuky a vplyvu) → `pool` |
| **Odvoz a predaj (plošina)** | rozkaz `haul` s cieľom `mining` (10.1), stály: `odvoz/deň = min(zásoba, 8 000 × nákladné / max(1, 2 × travel_days))`; predaj v cieľovej stanici B × 0,25 × `M_ore(B)`; hráč volí B, náhľad ukáže „predaj v Fenrir Hub: 1 650 px/deň (ruda +10 % tam)“ – arbitráž |
| **Ponuka rudy** | event `co_mining_supply` v hook-inboxe odbytovej/cieľovej stanice: `magnitude = min(0,15, hodnota / 1 000 × 0,01)` pre kategóriu `ore`, `expires_day = d + 2`, obnovuje sa denne (vzor cla 6.1); znamienko ako príchod konvoja (`trade-flow-v01.md` 2.1: viac ponuky = nižšia cena); dôvod `reason.co_mining` „−6 % ťažba firmy Hviezdny prach (Hlbina-1)“. Vlastná ponuka znižuje `M_ore`, a teda aj vlastný výnos: **samoregulácia** |
| **Zastavenie** | event vyprší za 2 dni; huta (rola `refinery`), ktorej ≥ `chain_dependency` (25 %) vstupu rudy za 7 dní tvorila ťažba firmy, dostane `chain_cause = { key = "co_mining_stopped", params = { company, holding, cause } }` → „chýba ruda na rafináciu: ťažba firmy Hviezdny prach stojí (výpadok energie / nájazd Steel Snakes / blokáda Apex / ložisko vyťažené)“. Tyče a výrobky dole po prúde zdražejú cez existujúce `chain_input` (`industrial-chains.md` 5.1) |
| **Vlastná huta** | predaj do huty vo vlastníctve firmy: × `vertical_mult` 1,15 s riadkom „vertikálna integrácia“; huta s prísunom vyrába naplno, takže páka embarga (6.2) je silnejšia |
| **Clo frakcie** | predaj na stanici frakcie s aktívnym C8: −10 % (rovnako ako preprava firmy, 8.4) |
| **Zmluvy** (M-C) | odvoz do stanice s otvorenou zmluvou na nedostatok `ore` sa počíta ako príspevok firmy (vplyv `contract` 4.2), ak `delivery-contracts.md` príspevok konvoja firmy podporí |

Jeden denný riadok knihy `mining_net` (predaj − údržba plošín − koncesie − výpalné); rozpis po holdingoch v `sb2_power_mining.income_days`.

### 25.7 Moc a vplyv

- **P ťažby** (7.3): základňa `rated ≥ 1 500` → 1, `≥ 6 000` → 2; plošina `poor/normal` 2, `rich/asteroid` 3; neutrálna osada, `idle`, `disabled`, `seized` 0; spolu strop `mining_p_cap` 10.
- **Vplyv** (4.2): `mining` +0,001 za 1 000 px hodnoty dodanej na stanicu (strop +0,006/deň), `mining_presence` +0,002 za aktívny holding v systéme stanice (strop +0,004). Firma tak môže **ťažbou dobyť banskú stanicu** pomaly, ale bez investície; pri prevzatí bane (`exports ∋ ore`) ide predaj rudy z okolia za stanicu firmy (bez cla, `power_home`).
- Holdingy sa rátajú do `admin_mult` (6.3), takže každá plošina zdražie správu všetkého ostatného o 5 % nad 8 holdingov.

### 25.8 Frakcie: krivda, koncesia, reakcie

- **Sféra holdingu** = vlastník sféry stanice v systéme (alebo najbližšej do `neighbour_distance`); mimo sfér nikto. Plošina mimo sfér nemá krivdu, ale býva v medzerách, kde žijú gangy (`gang-networks.md` 3.3): voľba „frakcia, alebo gang“ je čitateľná na mape.
- **Krivda** (8.2): základňa +0,005/deň, plošina +0,010/deň, bohaté ložisko × 1,5, konkurencia baňe frakcie v tom istom systéme +0,005, strop ťažby +0,03/deň. Pri denne decayi −0,02 **jedna plošina krivdu sama nenaženie**; prispieva k ostatným vstupom (prevzatie, clo) a od troch plošín v jednej sfére rastie aj bez nich.
- **Koncesia:** na holdingu voľba „platiť F koncesiu“ (`royalty_pct` 10 % z predaja tohto holdingu, v `mining_net`): krivda z ťažby v tej sfére 0, frakcii external vplyv +0,001/deň na odbytovej stanici („Apex: koncesia firmy“), reputácia členov u F bez zmeny. Politické rozhodnutie podľa `politics_by` (15).
- **Reakcie:** C2 a C6 vyberajú aj plošinu (8.3): blokovaná plošina nevyrába a odvoz z nej má zdroj `blockade`; Stráž plošiny (10.1) dva `ok` dni za sebou blokádu zruší ako pri stanici. C8 clo zasiahne predaj na staniciach F. C7 najatý gang prednostne prepadne plošinu vo svojom území (25.9).
- **Zabratie vo vojne:** C2 drží blokádu plošiny `siege_loss_days` (10) → plošina `seized` (udalosť s = 3, P 0, výroba nie pre firmu). Pri mieri sa vráti `active` so zásobou 0 (podmienka každej mierovej ponuky, 8.4 C1); po `seized_mine_days` (20) ťaží pre F (event `co_mining_supply` s vlastníkom F na staniciach F, dôvod „ťažba Apex na zabranej plošine“). Nikdy nezmizne bez udalosti.

### 25.9 Gangy, nájazdy a obrana

| Hrozba | Pravidlo |
|---|---|
| Výpalné | plošina v území gangu: ponuka v Územie → Ponuky „Steel Snakes žiadajú 8 % × sila (93 %) = 7 % predaja Hlbina-1“ [Zaplatiť] [Odmietnuť] (vzor `gang-networks.md` 14, doplnok výpalné); zaplatenie = podiel v `mining_net`, gang +sila a stopa (intel); odmietnutie = vstup `gang_refused` (+0,30) do nepriateľstva nájazdov s útočníkom `gang:<id>` a cieľom plošina |
| Nájazd na plošinu (M-B, abstraktne) | `raids.md` 4.2 dostane cieľ druhu `platform:<id>` s `value = V / 10 000` (strop 1); vyhodnotenie 7.3: `D = moduly turret (2 každý) + field (3 × prevádzka) + Stráž (S_fleet × 0,5, strop 6) + spojenci`; varovanie a okno ako pri holdingu |
| Prehra | zásoba ukradnutá celá (riadok v hlásení s px), `condition −30`, 2 dni bez výroby, posádka −20 %; udalosť `mining.platform_raided` s príčinou (najatý gang C7, odmietnuté výpalné, nepriateľstvo F) |
| Výhra | lode na Stráži +1 skúsenosť; krivda útočníka +0,02 (8.2) |
| Živá obrana (M-C) | „Pripojiť sa“ k nájazdu na plošinu ako k stretnutiu flotily (11): instancia `sb2_enc_station` z `convoy-escort-b.md` B2; výsledok nahradí hod ako 11.3 |
| Základňa | je holding: nájazdy podľa `raids.md` bez zmeny; ťažba iba zvýši `value(H)` o `rated / 10 000` (strop +0,5), takže bohatá základňa je lákavejšia. Pole F20 na základni je zložka Polia v `defense_snapshot` (`power-grid-pipes.md` 8.4) |

### 25.10 Elektrina, palivo, potrubia

- **Základňa:** elektrinu dáva hráčova FU sieť (F17). Priorita `production` znamená, že pri brownoute sa spracovanie vypne skôr ako obrana (`defense`), čo je správne poradie pre nájazd. Palivo generátorov je skutočné FU palivo; s doplnkom F17 jeho rezerva obmedzí dni bez dozoru (25.3).
- **Plošina:** abstraktné palivo za cenu kategórie `fuel` (25.5); väzba na FU generátory nie je (plošina nie je svet).
- **F19 (M-C):** kvapalné ložiská (ropa, palivá) cez čerpadlá kheAA alebo fluidnú sieť F19 do nádrže napojenej na claim; claim vykúpi kvapalné itemy kategórie `fuel`. Zberač plynov ako druh plošiny na plynnom obre (`fuel`) je ten istý model s inou kategóriou.

### 25.11 UI a denník

Pult → Územie → **Ťažba** (rovnaká záložka v termináli Firma iba na čítanie):

```
ŤAŽBA · P ťažby 5/10 · ťažba dnes +3 145 px (predaj − údržba plošín)          holdingy 3 · správa × 1,00
Kepler IV (základňa, stredná)  hodnotenie 5 820/deň · kapacita 7 300 · sieť 96 %   bez dozoru 40 %, ešte 3 dni (palivo)   ▸
Hlbina-1 (plošina, asteroidy)  9 000/deň · zásoba 2,1/5 dňa · posádka 12/12 · stav 88 %   odvoz Vega → Fenrir Hub   Apex: krivda +0,01/deň [Koncesia]   ▸
Fenrir Hub: ruda −6 % „ťažba firmy (Hlbina-1)“ · Kessel huta: vstup ruda 31 % z ťažby firmy
```

Claim po E ukáže to isté pre svoju základňu plus zoznam nájdených strojov s kapacitou a dôvody („kvantový extraktor bez energie“, „kontajner plný: kameň“).

Udalosti (`sb2_event_types.config`, blok `// mining`, subjekt `co`): `mining.claim_registered` / `mining.claim_removed` (1/2), `mining.base_unpowered` (2, príčina blackout), `mining.base_depleted` (2), `mining.platform_bought` (2), `mining.platform_stock_full` (1, iba hlásenie), `mining.deposit_low` (2), `mining.platform_raided` (3, príčina C7 / výpalné / nepriateľstvo), `mining.platform_seized` / `mining.platform_returned` (3/2), `mining.concession` / `mining.extortion_paid` / `mining.extortion_refused` (2). Rádio pri nájazde, zabratí a výpadku základne.

### 25.12 Prepočet: malá a dominantná firma (odhad)

**Malá firma (Firma s územím), deň ~60:** 1 vlastnená stanica tier 3, stredná základňa, 1 plošina na bežnom ložisku; flotila nákladná + hliadkovač + eskortná fregata (2,5 z 3 slotov).

| Položka | px/deň |
|---|---|
| stanica tier 3 (co 0,55): 150 × 3 × 1,05 + clo ~150 − správa 180 | +440 |
| stredná základňa (25.4) | +780 |
| plošina bežná: 6 000 × 0,25 × `M_ore` 0,95 − údržba 450 | +975 |
| flotila: 70 + 90 + 180 + posádka 20 × 10 | −540 |
| **čisto** | **≈ +1 655 px/deň (≈ 3 300 px/h)** |

P = 3 (stanica) + 2 (základňa ≥ 6 000) + 2 (plošina) = **7** → Firma s územím; ďalšia stanica tier ≥ 1 → Koncern. Bez ťažby by táto firma bola v mínuse (440 − 540 = −100): **ťažba je to, čo malú flotilu uživí.** Kapitál: plošina 45 000 + lode 58 000 + poplatok 2 000 ≈ 105 000 px, nakupuje sa postupne (základňa → nákladná + hliadkovač → plošina → fregata).

**Dominantná mocnosť:** 8 staníc tier 4, 2 kvadranty, 3 základne (2 veľké, 1 stredná), 4 plošiny (2 bohaté, 2 bežné); flotila z 9.3 (15 trupov, 12 slotov). Holdingy 8 + 7 = 15 → `admin_mult` 1,35.

| Položka | px/deň |
|---|---|
| stanice: 8 × (630 + clo 300 − správa 240 × 1,35) | +4 850 |
| základne: (2 × 1 300 + 780) × `M_ore` 0,85 (vlastná ponuka znižuje cenu) | +2 870 |
| plošiny: (2 × 2 250 + 2 × 1 500) × `M_ore` 0,8 | +6 000 |
| údržba plošín: 4 × 450 × 1,35 | −2 430 |
| flotila (9.3) | −4 140 |
| **čisto v mieri** | **≈ +7 150 px/deň (≈ 14 300 px/h)** |
| vojna s jednou silnou frakciou: 2 stanice blokované (−1 230), bohatá plošina blokovaná (−1 800), občas stratený odvoz (~−500) | **≈ +3 600** |
| dvojfrontová vojna alebo zabratá plošina + nájazd | **≈ 0 až +1 000** |

P = 32 + 8 + min(10, 6 + 10) = **50** → Dominantná (Hegemón chce 60 a 3 kvadranty). Hrubý príjem po správe staníc (pred flotilou a plošinami) ≈ 13 700 px/deň ≈ 27 400 px/h; flotila ho zje asi tretinu, plošiny ďalšiu šestinu.

**Záver revízie čísel:** (1) ťažba sa počíta do P so stropom 10, (2) prahy úrovní 3–5 hore o ťažbu (20/40/60), (3) limit v slotoch s nákladnou loďou 0,5, (4) logistika lacnejšia, bojové lode o ~17–20 % drahšie v cene aj údržbe, mzda 10 px. Bez zmien by malá firma s ťažbou mala flotilu „zadarmo“ (250 px/deň pri príjme ~2 200) a dominantná firma by bola zisková o ~10 000 px/deň aj počas vojny.

### 25.13 Dátový model

#### Config `mod/configs/sb2_power_mining.config` (schema 1)

```json
{
  "schema_version": 1,
  "enabled": true,
  "categories": ["ore"], "optional_categories": ["fuel", "crafting_material"],
  "sale": { "sale_ratio": 0.25, "no_market_ratio": 0.20, "vertical_mult": 1.15, "guard": 0.9 },
  "supply": { "per_1000px": 0.01, "cap": 0.15, "expires_days": 2, "chain_dependency": 0.25, "chain_window_days": 7 },
  "base": { "claim_fee": 2000, "max_bases": 6, "query_radius": 60, "inventory_interval_s": 1800, "script_delta": 600,
            "session_min_s": 300, "calibration_s": 1800, "ema_alpha": 0.3, "value_cap": 12000,
            "unattended_factor": 0.4, "unattended_max_days": 7, "unattended_max_days_no_grid": 3,
            "power_uptime_min": 0.8, "depleted_ratio": 0.3, "p_steps": [[1500, 1], [6000, 2]], "grid_draw_w": 5 },
  "platform": { "price": 45000, "build_days": 4, "upkeep": 250, "crew": [8, 12], "fuel_px": 80,
                "base_output": 6000, "richness": { "poor": 0.6, "normal": 1.0, "rich": 1.5, "asteroid": 1.25 },
                "richness_weights": { "poor": 0.3, "normal": 0.5, "rich": 0.2 },
                "tier_mult": [0.6, 0.8, 1.0, 1.2, 1.4, 1.6], "stock_days": 5, "reserve_days": 120, "decline_below": 0.2,
                "fuel_shortage_below": 0.2, "fuel_shortage_factor": 0.5, "relocate_pct": 0.10, "relocate_days": 3,
                "repair_pct": 0.30, "p": { "poor": 2, "normal": 2, "rich": 3, "asteroid": 3 },
                "modules": { "turret": { "price": 12000, "defense": 2, "max": 2 }, "field": { "price": 20000, "defense": 3, "max": 1, "requires": "F20" },
                             "storage": { "price": 8000, "stock_days": 3, "max": 1 }, "drill": { "price": 25000, "output": 0.30, "max": 1 } } },
  "influence": { "mining_per_1000px": 0.001, "mining_cap": 0.006, "presence": 0.002, "presence_cap": 0.004 },
  "grievance": { "base": 0.005, "platform": 0.010, "rich_mult": 1.5, "competitor": 0.005, "cap": 0.03,
                 "royalty_pct": 0.10, "royalty_influence": 0.001 },
  "gangs": { "extortion_pct": 0.08, "refused_hostility": 0.30 },
  "raids": { "value_div": 10000, "guard_s_mult": 0.5, "guard_cap": 6, "stock_loss": 1.0, "condition_loss": 30,
             "halt_days": 2, "crew_loss": 0.20, "base_value_bonus_cap": 0.5 },
  "war": { "siege_loss_days": 10, "seized_mine_days": 20 },
  "limits": { "state_max_bytes": 24576, "income_days": 14, "sessions_pending": 32 }
}
```

`mod/configs/sb2_mining_machines.config` (schema 1): `{ "schema_version": 1, "machines": { "<FU objectName>": { "kind": "dig|process|fluid", "capacity": 3000, "power": "none|grid" } } }` podľa tabuľky 25.4; extension mod pridá stroj iného modu patchom `add`. Neznámy objekt FU (premenovaný) = warn raz, stroj sa nepočíta.

Validácia: `sale_ratio < guard`, `richness` a `p` majú tie isté kľúče, `p_steps` rastúce, kapacity ≥ 0; chyba = ťažba vypnutá (zvyšok mocnosti beží), správa s poľom.

#### Universe stav `sb2_power_mining` (schema 1)

```json
{
  "schema_version": 1,
  "next_seq": 5,
  "bases": {
    "mb_1": { "world": "CelestialWorld:…:4", "system": "kepler", "charter": "ch_2", "claim_uid": "sb2claim-…", "registered_day": 141,
              "mode": "sell", "neutral": false, "capacity": 7300, "machines": [["network_quarrytitanium", 1], ["extractionlabadv", 2], ["fu_rockcrusher", 1]],
              "rated": 5820, "calibrated_s": 5400, "last_session": { "id": "s_88", "day": 150, "power_ok": true, "uptime": 0.96, "fuel_days": 3.2 },
              "market": "kepler_02", "concession": null, "status": "active" }
  },
  "platforms": {
    "mp_1": { "name": "Hlbina-1", "system": "kessel_7", "deposit": { "class": "asteroid", "tier": 4, "reported_by": "9f3c…", "day": 144 },
              "built_day": 148, "status": "active", "condition": 88, "crew": 12, "stock_px": 18900, "reserve_px": 1059000,
              "modules": ["turret"], "market": "fenrir_hub", "concession": null, "extortion": { "gang": "g_03", "pct": 0.07 },
              "seized_by": null, "seized_day": null, "unpaid_days": 0 }
  },
  "sessions_seen": ["s_86", "s_87", "s_88"],
  "chain_share": { "kessel_refinery": { "ore": [0.31, 150] } },
  "income_days": [ { "d": 151, "h": { "mb_1": [1455, 0], "mp_1": [2140, -450] }, "net": 3145 } ],
  "migration_history": []
}
```

Kľúč je samostatný (relácie základní prichádzajú často a nemajú prepisovať územie ani flotilu). Pri strope sa orezáva `income_days` a `sessions_seen` (najstaršie, dedupe okno 32), **nikdy** holdingy, zásoba ani stav.

#### Aditívne polia (bez bumpu)

| Kde | Pole | Účel |
|---|---|---|
| `known_stations[*].chain_cause[c]` | `key = "co_mining_stopped"` | 25.6 |
| hook-inbox eventy | typ `co_mining_supply` s `holding`, `owner` | 25.6, 25.8 |
| `sb2_raid_state` cieľ | `target = "platform:<id>"`, vstup `gang_refused` | 25.9 |
| `sb2_gang_state` | `extortion[platform_id]` | 25.9 |
| `sb2_power_state.stance[F].inputs` | kľúče `mining_base`, `mining_platform`, `mining_competitor` | 25.8 |
| world storage claimu | `storage.unreported`, `storage.session`, `storage.claim_id` | 25.3 |

#### Správy (protokol `v = 1`, prefix `sb2.universe.mining*` / `platform*`)

| Správa | Kto → kto | Odpoveď |
|---|---|---|
| `miningClaimRegister { v, op_id, world, charter_id, claim_uid, machines }` | claim → prítomný člen → host | `{ ok, claim_id }` / `reason = not_member|no_charter|duplicate_world|ship_world|cap|insufficient` |
| `miningSession { v, claim_id, session_id, seconds, value_by_cat, capacity, power = { ok, uptime, fuel_reserve_j?, avg_draw_w? } }` | claim → prítomný hráč → host | `{ ok, rated }` (dedupe `session_id`, nad kapacitou orezané a vrátené `capped = true`) |
| `miningSetMode { v, op_id, holding_id, mode?, market?, concession? }` | člen → host | `{ ok, preview }` |
| `platformPreview { system_key, deposit_report? }` | pult → host | `{ ok, deposit, output, price, upkeep, grievance, gang, reserve_days }` (bez zmeny stavu) |
| `platformBuy { v, op_id, system_key, deposit_report, name? }`, `platformModule`, `platformMove`, `platformRepair`, `platformHireCrew` | člen → host | `{ ok, … }` / `reason = tier_cap|insufficient|war_zone|unknown_system|duplicate_system|crew_pool` |
| `miningStatus {}` | pane → host | `{ ok, bases, platforms, income_days, chain_share }` |

Výpalné a koncesia idú existujúcou správou `powerDiplomacy` (akcie `extortion_pay`, `extortion_refuse`, `concession_on`, `concession_off`). Haul `mining` je bežný `orderIssue` s `from = "platform:<id>"`.

#### Poradie v dennom kroku (doplnok 16.7, krok 2c)

1. pending relácie základní → `rated`, kalibrácia, vyťaženie; 2. deň každej základne (namerané + bez dozoru, `power_ok`, stropy dní); 3. plošiny: palivo, posádka, výroba do zásoby, ložisko; 4. rozkazy flotily (vrátane odvozu `mining` a Stráže plošín); 5. predaj, koncesie, výpalné → `mining_net`; 6. eventy `co_mining_supply` a `chain_share` → hook-inbox; 7. zdroje vplyvu `mining*` do external reportu. V 3b: krivda ťažby, P ťažby, nájazdy (vstupy, cieľ `platform`), zabratie a návrat plošín.

### 25.14 Co-op

| Otázka | Pravidlo |
|---|---|
| Kto registruje | ktorýkoľvek člen na holdingu; holding patrí firme, nie hráčovi (listina ostáva hráča, ktorý ju položil) |
| Kto meria | ktokoľvek prítomný na svete; relácie z dvoch klientov na tom istom svete: claim beží na serveri sveta, relácia je jedna (nie per hráč) |
| Kto kupuje plošiny a mení koncesie/výpalné | nákup a moduly každý člen (ako lode); koncesia a výpalné sú politika (`politics_by`, dvojité potvrdenie) |
| Hosť | čítanie |
| Offline | galaxia počíta ďalej, kým beží hostiteľ; dni bez dozoru majú strop 7 (alebo palivo) |
| Catch-up | plošiny vyrábajú za každý deň (strop zásoby to obmedzí), základne podľa stropov 25.3; nájazdy na plošiny počas catch-upu nevznikajú (ako vojny, 20) |

### 25.15 Edge cases (no silent failures)

| Prípad | Správanie | Trieda |
|---|---|---|
| Hráč kúpi rudu a vloží ju do claimu | výkup 0,25 × cena < nákup ~1,0 × cena = strata; meranie má strop kapacity strojov, takže nafúkať `rated` sa nedá nad to, čo poctivé stroje vedia | – |
| Ruda vybratá a vložená znova (slučka) | claim ju **spotrebuje** pri výkupe; ďalšie vloženie by bola nová ruda | – |
| Relácia neodoslaná (pád hry, odpojenie) | `storage.unreported` sa pošle pri ďalšom načítaní; host dedupe `session_id` | – |
| Claim mimo holdingu / druhý na svete / na lodi | registrácia odmietnutá s dôvodom; claim funguje ako obyčajný kontajner (nič nespotrebuje) | – |
| Listina zničená alebo prepnutá na neutrálnu osadu | odregistrovanie (udalosť) / režim neutrálny: bez vplyvu a P | – |
| Svet holdingu zmazaný alebo nedostupný | po `unattended_max_days` základňa stojí; po 30 dňoch bez relácie `status = lost_contact` s udalosťou, P 0, nič sa nemaže | P2 |
| FU stroj premenovaný v novej verzii FU | warn raz s menom, kapacita bez neho; claim to ukáže („neznámy stroj“) | P2 |
| Bez F17 (vanilla OSB) | stav siete z prítoku rudy, strop bez dozoru 3 dni, UI „sieť: FU režim“ | – |
| Plošina v systéme, kde vypukne vojna frakcie s firmou | C2 cieľ; odvoz má zdroj `co_war`; bez Stráže hrozí zabratie (25.8) | – |
| Zásoba plná, žiadna nákladná loď | výroba 0, hlásenie raz za deň (zlúčené), žiadna strata zásoby | – |
| Pokles úrovne pod počet plošín | najnovšie plošiny `idle` (údržba 25 %, bez výroby), nič nezmizne | – |
| Nedostatok `pool` na údržbu plošiny | čiastočná platba, `unpaid_days`; od 3. dňa dezercia posádky ako lode (9.4), pod minimom `idle` | – |
| Ložisko určené klientom nesedí s iným klientom | prvý zápis vyhráva a je pevný (trust-based); s F52 overí host | P3 |
| `sb2_power_mining` poškodený | fail-closed iba pre ťažbu: claimy nespotrebujú nič („ťažba je po chybe vypnutá“), zvyšok mocnosti beží | P1 |
| Mod odstránený s claimom vo svete | vanilla správanie (objekt zmizne, itemy v ňom sa stratia ako pri každom chýbajúcom kontajneri) → `KNOWN_ISSUES.md`: pred odinštalovaním claim vyprázdniť | P2 |

### 25.16 Predpoklady a sonda M0

| # | Predpoklad | Ak neplatí |
|---|---|---|
| M-P1 | sieť kheAA plní cudzí kontajner (náš claim) cez `kheAA_containerLink` ako ktorýkoľvek iný | claim dostane vlastné `kheAA_inDataNode` parametre (iba náš objekt, FU sa nemení) |
| M-P2 | skript kontajnera môže spotrebovať vlastné sloty (`world.containerTakeAt` / `containerConsume` na `entity.id()`) | výkup cez interakciu hráča (pomalšie, pane) |
| M-P3 | `world.objectQuery` s filtrom `name` nájde FU stroje podľa `objectName` | súpis cez drôtové pripojenie strojov ku claimu (`object.getInputNodeIds`) |
| M-P4 | kameňolomy FU nepoužívajú FU elektrinu (overené čítaním `scripts/kheAA/excavatorCommon.lua`: iba `transferUtil.powerLevel` drôtu) | – |
| M0 | sonda výnosu: 30 min malá a stredná základňa (24.2 bod 12) | kapacity a odhady 25.4 sa prepíšu podľa merania pred M-A |

---

## Status

- **Verzia**: v1.1 (otázky rozhodnuté 2026-12-31) (rev. 25: ťažobné holdingy, revízia limitov, prahov a cien lodí)
- **Dátum**: 2026-12-31
- **Fáza**: P0 a P1 implementované (čakajú in-game test, checklist bloky 15 a 22); P2 flotila implementovaná na vetve `claude/player-power-p2` (PR, zlúčenie až po teste P1, checklist blok 24); ťažba M-A ďalej; pred M-A sonda výnosu M0 a predpoklady M-P1–M-P3
- **Cieľová release**: P0–P2 v1.0, P3 v1.0+ / v2.0; ťažba M-A s P1 (v1.0), M-B s P2 (v1.0), M-C s P3 (v1.0+ / v2.0)
- **Zmenené čísla v rev. 25** (všetko odhad): prahy úrovní 20 / 40 / 60 (boli 18 / 32 / 50); limit v slotoch, nákladná loď 0,5; P ťažby so stropom 10; nákladná 14 000 / 70, hliadkovač 16 000 / 90, fregata 28 000 / 180, krížnik 72 000 / 550; mzda 10 px; správa `admin_mult` ráta aj ťažobné holdingy; údržba malá 260 px/deň, dominantná 4 140 px/deň
- **Závislosti**: firma C1 (`trading-company.md`), FIS `applyExternal` + aditívne zmeny 4.1.1, zmluvy 02, `sb2_convoy_risk` (hotové), reputácia 05, reťazce 20 (I1), mapa 28 (P1, F14), Event Log + `sb2_history`, zrkadlo F4, universe host F2, F34 (rezerva úložiska); P1 voliteľne gangy 27 a nájazdy 08 A; P3 eskorta B, firma C2, pomenované sektory, F25; nové engine riadky F44–F46 (všetky voliteľné, F46 iba ak sonda C0.5 zlyhá); ťažba: holding a listina (`raids.md` A), F17 (stav siete; doplnok rezerva paliva voliteľne), reťazce I2 (`chain_cause`), voliteľne F20 (modul poľa), F52–F53 (M-C, voliteľné)
- **Súvisiace zmeny mimo tohto docu** (pri schválení alebo implementácii): `docs/roadmap.md` (nový riadok 34 Player Power, veta v sekcii „Čo mod nie je“ o RTS a jednej lodi, riadok 108 vlastné lode → odkaz sem), `docs/engine-fork.md` (F44–F46, doplní autor), `docs/influence-system.md` (kľúč `@co`, `sphereOwnerAny`, R4), `docs/trading-company.md` (nové typy riadkov knihy, `politics_by`, zrušenie firmy s flotilou, 10.2 → odkaz sem), `docs/faction-reputation.md` (zdroje `fleet_escort`, `alliance`, osobné riadky ako zoznam), `docs/raids.md` (vstupy `co_war`, `gang_hired`, obrana zo Stráže), `docs/gang-networks.md` (najatie gangu frakciou C7, patrol `ranks −1`), `docs/industrial-chains.md` (`chain_cause` embarga, lodenica), `docs/galaxy-map.md` (firma vo vrstve Frakce, vrstva 7), `docs/convoy-escort.md` (mód `fleet` directora); **od rev. 25 navyše:** `docs/roadmap.md` riadok 113 (ťažobné plošiny do v1.0 v rámci 34, vlastná stanica ostáva v2.0), `docs/engine-fork.md` (F52, F53, doplnok F17), `docs/raids.md` (cieľ `platform`, vstup `gang_refused`, `value(H)` zo ťažby), `docs/gang-networks.md` (výpalné z plošiny), `docs/industrial-chains.md` (`chain_cause` `co_mining_stopped`, Out of scope riadok o ťažobných plošinách), `docs/power-grid-pipes.md` (claim ako spotrebič `production`), `docs/trading-company.md` (riadky knihy `mining_net`, `claim_fee`, `platform_*`)
- **Zistenie pri návrhu (rev. 25)**: FU kameňolomy kheAA nepoužívajú FU elektrinu (iba drôtový spínač), takže „výpadok energie zastaví ťažbu“ platí iba pre spracovanie; návrh to rozlišuje (25.3)
- **Implementácia P0** (2026-12): `sb2_power_state`, `sb2_power_influence`, `sb2_power_territory`, `sb2_power_host`, `sb2_power_view`, `sb2_power_panel`; test `mod/tests/sb2_power_test.lua`, checklist blok 15
- **Implementácia P1** (2027-01-01, vetva `claude/player-power-p1`): nové čisté moduly `sb2_power_rules` (krivda 8.2, pravidlá C1–C9 v poradí z configu, strop nových akcií za deň, hysteréza cla, deterministický hod nájazdu a výber gangu cez `sb2_prng`) a `sb2_power_station` (clo 6.1: cenový event `co_tariff` na dovoz, váha konvojov, príjem z príchodov NPC konvojov); `sb2_power_territory.quadrantStep` (7.2, mriežkový náhradník, hook `sector_of` pre pomenované sektory); host: záznam vlastníka stanice (`owner`, `tariff`), obliehanie a strata 5.2, krivda, reakcie a ich následky (clo frakcie ako osobný cenový riadok, blokáda cez FIS, vojna, najatý gang, ponuky mieru / paktu / aliancie, ústup), zrada paktu prevzatím, správy `powerPolicy` / `powerDiplomacy`, chat `/sb2 power`; FIS `applyExternal` prijíma `blockades` / `end_blockades` z reportu mocnosti (`co = true`); stav schema **3** (migrácia 1/2 → 3 so zálohou `sb2_power_state_bak_v<N>` overenou spätným čítaním, inak sa host vypne); config `sb2_power.config` aditívne sekcie `quadrant`, `grievance`, `rules`; test `mod/tests/sb2_power_p1_test.lua`; checklist blok 22
- **Review 5** (2027-01-01, vetva `claude/review5-fixes`): stav schema **4** (migrácia 3 → 4 so zálohou `sb2_power_state_bak_v3`): `admin_seq` (id admin reportov a príkazov prežije reštart, zdvojené admin hlásenie FIS odmietne a príkaz odpovie chybou `power.cmd.duplicate`) a `before_day` (deň, ktorého `beforeFaction` spotreboval `today` a `pending_external`; `reconcile` po štarte ich zahodí, ak FIS deň s reportom `power:<firma>:<deň>` už uložil, KNOWN_ISSUES KI-063); `/sb2 power` najprv dokončí rozrobený deň; obliehanie počíta ktorúkoľvek blokujúcu frakciu vo vojne s firmou
- **Odchýlky P1 od návrhu** (KI-062): (1) clo, prijatie / odmietnutie ponuky a admin testy iba cez `/sb2 power …`, Územie ukazuje riadky FRAKCIA / PONUKA a clo stanice; mier za poplatok (8.4) nie je; (2) vývozná politika a embargo (6.2) nie sú (čakajú na reťazce I1); (3) C7 najíma abstraktný gang zo zoznamu `rules.gangs` (siete gangov 27 chýbajú), nájazd je denný hod `raid_chance` počas `hire_days`: príjem stanice × 0,5 v ten deň a zdroj vplyvu `raided` −0,02 na ďalší deň; (4) vojna s firmou = C2 drží blokádu + obliehanie; riziko `co_war` pre rozkazy, nepriateľstvo nájazdov a vojnová hranica na mape prídu s P2 / mapou; (5) blokáda firmy (`co = true`) nedáva NPC frakcii vojenský vplyv vo FIS (iba `besieged` −0,02/deň), aby stanica padla obliehaním po `siege_loss_days`, nie skôr cez normalizáciu; (6) príjem z cla je samostatný riadok knihy `tariff_income` (ref `day:<d>`), hodnota nákladu = cena FU × kusy (bez ceny `cargo_unit_px`), výber `tariff_collect` 0,25; (7) aliancia oslobodí konvoje frakcie od cla, C4 podmienka reputácie = priemer členov firmy ≥ Neutrálny (`sb2_rep_host:groupAtLeastNeutral`); (8) pakt: +2 % príjmu v kvadrante, ruší clo, nájazd a ústup frakcie; (9) mier po `max_co_war_days` je automatický, ponuky platia `offer_days` (3); (10) následky reakcií idú do FIS až ďalší deň (`pending_external`, FIS ostáva jediný zapisovateľ)
- **Implementácia P2** (2027-01-01, vetva `claude/player-power-p2`, **nezlúčené, čaká na in-game test P1**): flotila firmy riadená iba strategickými rozkazmi. Nové moduly `sb2_fleet_config` (validácia `mod/configs/sb2_fleet.config`, schema 1: sloty 2/3/5/8/12/15 podľa úrovne, typy lodí s cenou / údržbou / posádkou / S / rýchlosťou / časom stavby, rozkazy, hrozby, účinky, posádka, dôstojníci, lodenica, limity), `sb2_fleet_state` (kľúč `sb2_power_fleet` schema 1, vlastný kľúč mimo `sb2_power_state`; migračný krok so zálohou `sb2_power_fleet_bak_v<N>` overenou spätným čítaním je pripravený, neznáma / novšia schéma alebo poškodený stav = flotila sa vypne a uložený stav sa neprepíše, mocnosť beží ďalej), `sb2_fleet_orders` (čistá matematika 10.2: S lode s posádkou, veteránmi, dôstojníkom, rolou a stavom trupu; S rozkazu s kapitánom, spojencom a hliadkou v kvadrante firmy; S hrozby podľa zdroja; p_enc, p_win, ok / damaged / lost; príklad 74/17/9 je test; dvojfázový deterministický hod `sb2_prng` (kontakt, potom výsledok) s rovnakým rozdelením; následky 9.3/9.4; cesta; oprava; údržba), `sb2_fleet_host` (nákup na lodenici s cenou podľa dostupnosti kovov a zľavou vlastnej stanice, predaj 40 % × stav, oprava, zálohu nad limit slotov s údržbou 1/4, pool námorníkov na stanici, nábor posádky, dôstojníci piatich rolí na stanici tier ≥ 3, denná údržba jedným riadkom knihy `fleet_upkeep` ref `day:<d>`, nezaplatené mzdy → dezercia 25 %/deň po 2 dňoch, rozkazy Eskorta / Hliadka / Preprava / Stráž / Blokáda / Návrat s náhľadom šancí a dôvodmi, tolerancia 2 p. b. pri vydaní (`odds_changed`), denné vyhodnotenie v kroku 2c, účinky, hlásenia, rádio, API pre útok A1), `sb2_fleet_view` (texty pultu a rádia), `sb2_fleet_radio` (rádio člena zo zrkadla `fr`, najviac 1 správa za 60 s, ďalšie zlúčené). Host mocnosti vlastní flotilu (`Host:fleet()`), chyba flotily vypne iba flotilu. Účinky: Eskorta = zdroj vplyvu `fleet_escort` +0,004 na oboch koncoch a konvoj na trase (oba smery) dorazí namiesto straty (hook `escort_cover` v `sb2_trade_flow.resolveArrivals`, označí `escorted`); Hliadka `ok` = `fleet_patrol` +0,002 na známych staniciach kvadrantu (strop 0,006) a v ten deň zastaví nájazd najatého gangu P1 v kvadrante; Preprava = cenový event `co_haul` −6 % × nákladné lode (strop −20 %) v cieli na kategóriu vývozu zdroja s dôvodom `reason.power_haul` + vplyv +0,005; Stráž `ok` = `fleet_guard` +0,01, zastaví nájazd na stanicu, 2 dni `ok` pri blokáde stanice frakciou vo vojne s firmou ju ukončia (`end_blockade` cez FIS), obrana +4 (API `guardAt`); Blokáda = kontakt vždy proti obrane stanice, bez vojny potrebuje potvrdenie a vyhlási vojnu (stance `war`), denne cenový event `co_blockade` +30 % na všetky kategórie, vplyv frakcie −0,02 v dennom reporte, krivda `fleet_blockade` +0,10/deň, `lost` blokádu ukončí; porazení útočníci frakcie = krivda `raiders` +0,02. Straty: `damaged` −25 trupu a −10 % posádky všetkým, `lost` najslabšej lodi −70 a −40 %, mechanik −20 % poškodenia, medik polovica strát posádky, stav 0 = vrak (salvage 10 % do knihy, polovica posádky späť do poolu), najviac 1 zničená loď za deň (ďalší ťažký výsledok = poškodenie, loď ostane na 1 %), pod 30 % iba Návrat. Objekt **Velitelský pult** `sb2_command_console` (recept kovadlina: 8 železa, 6 medi, 4 sklo; blueprint tier1) s panelom Flotila / Rozkazy / Hlásenia (náhľad `prototypes/pane_preview/sb2_command_console_scenarios.json`, sprite `prototypes/sprites/draw_sb2_command_console.py`). Admin: `/sb2 power fleet [give <typ> | money <px> | resolve]`. Správy `fleetList`, `fleetBuy`, `fleetShip`, `orderPreview`, `orderIssue`, `orderCancel`. Dennik: `fleet.ship_bought`, `fleet.ship_lost`, `fleet.order_damaged`, `fleet.crew_deserted`, `fleet.blockade`, `fleet.unblocked`. Test `mod/tests/sb2_fleet_test.lua`, checklist blok 24
- **Bench P2** (`tools/bench_lua.py --suite host --lua 51`, PUC Lua mimo hry, flotila 8 lodí s 5 aktívnymi rozkazmi v `bench_common`): vyhodnotenie rozkazov v kroku 2c 0,05 ms (30 staníc) / 0,06 ms (100), uloženie kľúča flotily 3,3 / 3,4 ms (hlavné vlákno pri ukladaní), správa `fleetList` 0,8 / 1,4 ms; denná údržba 7,5 / 5,3 ms je takmer celá jedna transakcia knihy firmy (`sb2_company_host`: deepCopy + zápis, rovnaká cena ako riadok `tariff_income` P1), beží v hooku po FIS na hlavnom vlákne ako nedeliteľná jednotka (KI-060 bod 3); prírastok celého kroku „player power: after FIS“ oproti behu bez lodí ~+1,5 ms (30 staníc, 6,8 → 8,3 ms medián)
- **Review P2** (2027-01-01, vetva `claude/p2-review-fixes`, stav flotily ostáva schema 1, bez migrácie): (1) ref riadkov knihy predaja lode a salvage nesie id firmy (`c:<firma>:ship:<id>`), admin peniaze `admin:<firma>:<deň>:<n>`; po zrušení a novom založení firmy (čísla lodí aj `admin_seq` začínajú od 1, `host_refs` knihy ostávajú) sa tak nič nezrazí; `duplicate` / `ref_conflict` z knihy nie je úspech: predaj sa odmietne (loď ostane, odpoveď bez px), vrak hlási salvage 0 px; (2) denná kontrola platnosti (v kroku 2c pred vyhodnotením aj v 3b po FIS): Blokáda skončí pri mieri s frakciou (výsledok `peace`, hlásenie), keď je cieľ stanicou firmy alebo ho už nedrží tá istá frakcia (`target_changed`); Stráž skončí, keď firma stanicu stratí (`not_owned`); loď pod `cond_return_only` (30 %) alebo pod minimom posádky z rozkazu odíde (`detached`, rozkaz s jedinou loďou tým skončí); (3) „Aktivovať“ zo zálohy pred `ready_day` vráti loď do stavby; (4) kryt eskorty (trade flow) a kontrola nájazdu (krok mocnosti) bežia v `pcall`, chyba vypne iba flotilu a vráti neutrálnu odpoveď; (5) pult: po kliknutí na loď v zozname rozkazu sa výber listu zruší (inak druhý klik na tú istú loď nevolal callback), ak engine prázdne meno odmietne, list sa prestaví; (6) Stráž prelomí iba blokádu frakcie vo vojne s firmou; ďalej: viac Prepráv do toho istého cieľa a kategórie = jeden cenový event so súčtom do `haul_magnitude_cap` a vplyv do `haul_cap`; cenové eventy admin `resolve` počkajú na najbližší krok 3b; nepoužité `blockade_days` sa denne vyprázdni; `trim` nikdy nemaže `op_ring`; `count` pri nábore musí byť celé číslo ≥ 1 (`bad_count`); krivda `raiders` iba pri výhre (`ok`); náhľad a potvrdenie vojny blokádou hovoria o porušení paktu / aliancie (`betray`), počas prímeria P1 (`cooldowns.truce`) sa vojna blokádou odmietne (`truce`); `list` označí stav na uloženie, keď založí pool posádky; rádio si posledné videné číslo pamätá po vesmíroch (property `{ v, u = { [uid] = n }, o }`, uid zo zrkadla `m.u`, najviac 8). Test `sb2_fleet_test` (regresné bloky zlyhajú na starom kóde). Zostáva: ref dennej údržby `day:<d>` má rovnaké riziko pri novom založení firmy v ten istý deň (hunk údržby rieši zmena knihy firmy)
- **Odchýlky P2 od návrhu** (KI-068): (1) jednofázové vyhodnotenie s rovnakým celkovým rozdelením, okno „Pripojiť sa“ (10.3) a mód `fleet` directora eskorty nie sú (prídu s eskortou B); (2) skupiny lodí (9.6) nie sú, rozkaz môže mať viac lodí; (3) reputácia +5 za eskortu, reputačný násobok ceny lode a „ranks −1“ sietí gangov nie sú; (4) Preprava nevytvára skutočný konvoj (iba cenový event a vplyv v cieli, bez nákladu v sklade); (5) catch-up pravidlo (10.4) chýba, ekonomické hodiny bežia z odohraného času; (6) čísla flotily sú v samostatnom `sb2_fleet.config` (nie v `sb2_power.config`), stav v samostatnom kľúči `sb2_power_fleet`; (7) pult sa získa receptom, nie darom pri založení firmy; názov predmetu je `Command Console` (bez prefixu, id `sb2_command_console`), český názov „Velitelský pult“ nesie `translations/sb2_cs.json` a slovenské meno titulok panelu; (8) „aktuálna stanica“ = svet pultu (`world.id()`), inak systém (`celestial.currentSystem`), inak posledná stanica z Územia; (9) kryt eskortou platí podľa výsledku rozkazu z predošlého dňa (príchody konvojov sa vyhodnocujú pred krokom 2c); (10) ťažobné holdingy (25) nie sú súčasťou P2
- **Zistenie pri návrhu**: `docs/galaxy-map.md` sa nazýva „feature 28“, ale `docs/roadmap.md` má pod číslom 28 Power Grid; pri pridaní čísla 34 zjednotiť číslovanie
