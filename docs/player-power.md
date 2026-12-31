# Mocnosť hráčov (`sb2_power`, `sb2_fleet`) – Design Document (feature 34 Player Power, návrh čísla; jadro v1.0)

Firma co-op skupiny (`docs/trading-company.md`) prestane byť iba pokladnicou a stane sa **politickou mocnosťou galaxie**. Obchodom, zmluvami, eskortami a investíciami rastie jej vplyv na staniciach rovnako, ako rastie vplyv NPC frakcií. Nad prahom firma stanicu prevezme: nastaví clo a vývoz a príjem ide do pokladnice. Frakcie reagujú čitateľne (clo, blokáda, vojna, najatý gang, ponuka aliancie) a dominantnú firmu v kvadrante musia rešpektovať; slabé sa pridajú alebo ustúpia. Firma má flotilu, ktorej **nevelí ako RTS**: z veliteľského pultu dáva lodiam a skupinám lodí rozkazy (eskorta trasy, hliadka, blokáda, preprava, stráž), výsledok počíta galaxia so šancami a pomenovanými dôvodmi ako pri konvojoch, hlásenia chodia rádiom a do Deníka. Keď sa strhne boj, hráč môže kliknúť **„Pripojiť sa“** a bojovať osobne v 2D.

Rozhodnutia autora z 2026-12-31 (zadanie tohto dokumentu): firma ako mocnosť s vplyvom a prevzatím staníc, vlastníctvo hút a tovární v reťazcoch, reakcie frakcií, vlastníctvo kvadrantov s farbou firmy na mape, flotila z veliteľského pultu bez RTS (pravidlo zapísané v `CLAUDE.md` a `docs/vision.md`), veľkosť flotily podľa moci (2–3 lode malá firma, 10–15 dominantná), cena lodí, typy lodí, limit a posádka. Mockup: https://claude.ai/artifact/AfGmx9RvE57ZcvNhF2GmGm (záložka Územie: Fenrir Hub Apex 46 % proti firme 41 %, prah 50 %, dôvody po dňoch; záložka Flotila: tri lode s jedným rozkazom; eskortný rozkaz so šancami 74 % / 17 % / 9 % a riadkami dôvodov; reťaz následkov v Deníku).

Inšpirácia: Stellaris (vplyv a nárok na systém ako číslo s dôvodmi, ponuky paktov), X4 (vlastné lode s rozkazmi, nie s mikromanažmentom), EVE (suverenita nad systémami, údržba ako stály tlak na pokladnicu).

Súvisiace: `docs/vision.md` (pravidlo flotily, bez PvP), `docs/trading-company.md` (firma, pokladnica, kniha, sklady, roly), `docs/influence-system.md` (tabuľka vplyvu, R1–R6, normalizácia, `applyExternal`), `docs/faction-reputation.md` (úrovne, cenové riadky, reputácia skupiny = priemer členov), `docs/convoy-escort.md` (model rizika, `sb2_convoy_risk`, instancia stretnutia, `sb2_wave_core`), `docs/raids.md` (holdingy, nepriateľstvo, spojenci), `docs/gang-networks.md` (gangy, žoldnieri, patrón, vendeta), `docs/industrial-chains.md` (roly staníc z `exports`, `chain_input`, `chain_cause`), `docs/galaxy-map.md` (vrstvy konzoly, F14), `docs/delivery-contracts.md` (vplyv vydavateľa pri uzavretí), `docs/trade-flow-v01.md` (scheduler konvojov), `docs/economy-system.md` (vrstvy ceny), `docs/event-log.md` (denník, príčiny), `docs/coop-mirror.md` (F4), `docs/engine-fork.md` (nové riadky od F44), `docs/roadmap.md` (riadok „Pomenované sektory“, riadok 108 vlastné lode).

## Out of scope tohto dokumentu

- **RTS.** Žiadne ťahanie lodí po mape, žiadne formácie, žiadne priame riadenie boja lodí. Lode dostanú rozkaz na deň až niekoľko dní, výsledok je hod so zobrazenou šancou. Osobne hrá iba hráč, keď sa pripojí (sekcia 11).
- **PvP a súperiace firmy.** Jedna firma na vesmír (`trading-company.md` otázka 1). Celá skupina je jedna mocnosť proti NPC frakciám a gangom.
- **Vesmírny súboj loď proti lodi** (Tactical Space Combat, v1.0 jadro). Osobný boj „Pripojiť sa“ používa do jeho príchodu pozemnú/dokovú instanciu z eskorty. Keď combat príde, stretnutie sa preň iba prepne.
- **Stavba vlastnej stanice a ťažobných plošín** (v2.0, `roadmap.md` 113). Tu firma vlastní existujúce ekonomické stanice.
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
upkeep_s   = station_upkeep (60) × tier × (1 + 0,05 × max(0, vlastnené_stanice − 8))
net        = Σ_s (income_s − upkeep_s)                   -> jeden riadok knihy `territory_income` denne
```

- Fenrir Hub (tier 4, co 0,55): 150 × 4 × 1,05 = 630 px + clo ~300 px − správa 240 px = **~690 px/deň** (≈ 1 380 px za hodinu hrania).
- Stúpajúca správa nad 8 staníc (+5 % za každú ďalšiu) brzdí lavínu bez tvrdého stropu (otázka 15).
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
P = Σ tier vlastnených staníc + 4 × vlastnené kvadranty
```

| Úroveň (`power.tier.<id>`) | SK | Podmienka | Limit lodí | Odomkne |
|---|---|---|---|---|
| 0 `guild` | Obchodný spolok | firma existuje | **2** | nákladná loď, hliadkovač; rozkazy Preprava, Hliadka, Eskorta |
| 1 `firm` | Firma s územím | P ≥ 1 | **3** | eskortná fregata; Stráž |
| 2 `concern` | Koncern | P ≥ 8 | **5** | ťažký krížnik; Blokáda; skupiny lodí |
| 3 `power` | Regionálna mocnosť | P ≥ 18 a ≥ 1 kvadrant | **8** | dôstojníci 2 na skupinu; C3 rešpekt v kvadrante |
| 4 `dominant` | Dominantná mocnosť | P ≥ 32 a ≥ 2 kvadranty | **12** | – |
| 5 `hegemon` | Hegemón | P ≥ 50 a ≥ 3 kvadranty | **15** | – |

- Hysteréza: úroveň klesne, až keď `P < 0,85 × prah` alebo podmienka kvadrantov neplatí 3 dni po sebe.
- **Pokles pod počet lodí:** žiadna loď nezmizne. Lode nad limitom (najnovšie) idú do **zálohy** (`reserve`): bez rozkazov, údržba 25 %, hlásenie „Mýtus Orion do zálohy: limit 5 (Koncern)“. Pri návrate úrovne sa vrátia na príkaz hráča.
- Príklad: 3 stanice tier 4 + 1 tier 3 = P 15 (Koncern); s prvým kvadrantom 19 (Regionálna mocnosť, 8 lodí).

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
| flotila firmy porazila nájazdníkov F (zdroj `war`/`co_war`/`blockade` s F) | +0,02 za udalosť |
| zrada paktu alebo aliancie | +0,30 |
| diplomatický dar z pokladnice (12.3) | −0,05 za `gift_px` = 1 000 × (1 + počet staníc F), strop −0,15/deň |
| mier s firmou | −0,30 |
| denný decay | −0,02/deň |

Sila v okolí: `ratio(F) = local_power(F) / local_power(@co)`, kde `local_power = Σ vplyv × tier` cez stanice v susedstve staníc firmy, ktoré F pozná (vplyv firmy na jej staniciach sa počíta celý).

### 8.3 Pravidlá C (poradie vyhodnotenia C1, C2, C5, C6, C7, C4, C3, C8, C9)

```
C1  PEACE_CO        if co_war[F] and (war_days >= max_co_war_days (20) or ratio < 0.3)        -> ponuka mieru
C2  CONTINUE_WAR_CO if co_war[F]                                                              -> drží blokádu stanice firmy s najvyšším obratom v susedstve
C5  WAR_CO          if grievance >= 0.80 and ratio >= 0.70 and F nie je vo vojne R (FIS)       -> vojna s firmou
C6  BLOCKADE_CO     if grievance >= 0.60 and ratio >= 0.50 and cooldown                       -> blokáda stanice firmy (14 dní), bez vojny
C7  HIRE_GANG       if grievance >= 0.50 and gang v susedstve (alebo žoldnieri s patrónom F) and cooldown 10 dní -> najme gang proti firme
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

| Id | SK meno | Úloha | Cena (px) | Údržba/deň | Posádka min / plná | Sila S | Rýchlosť | Stavba | Od úrovne |
|---|---|---|---|---|---|---|---|---|---|
| `freighter` | Nákladná loď | preprava | 16 000 | 90 | 3 / 5 | 0,8 | 0,8 | 1 deň | 0 |
| `patrol` | Rýchly hliadkovač | hliadka, prieskum | 14 000 | 80 | 3 / 5 | 1,8 | 1,5 | 1 deň | 0 |
| `escort` | Eskortná fregata | eskorta, stráž | 24 000 | 150 | 6 / 10 | 3,0 | 1,0 | 2 dni | 1 |
| `heavy` | Ťažký krížnik | blokáda, ťažký boj | 60 000 | 450 | 12 / 20 | 7,0 | 0,7 | 4 dni | 2 |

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

Príklady (odhad): **malá firma** (nákladná + hliadkovač, plná posádka) 170 + 10 × 8 = **250 px/deň** (≈ 500 px/h). **Dominantná** (2 ťažké, 6 fregát, 4 nákladné, 3 hliadkovače, 6 dôstojníkov) 2 400 + 135 × 8 + 6 × 40 = **3 720 px/deň** (≈ 7 400 px/h); nákup ≈ 370 000 px. Príjem 10 staníc tier 4 (6.3) ≈ 7 000 px/deň čisto, teda dominancia je zisková o ~3 500 px/deň, kým nepríde vojna (blokáda polovice staníc ju preklopí do mínusu). To je zamýšľaný tlak.

### 9.4 Posádka

- **Abstraktná**: číslo na loď (`crew`), najíma sa na stanici (pult v systéme stanice alebo terminál): pool stanice `crew_pool = tier × 4`, obnova `+tier`/deň, náborné `crew_hire_px` 150 px/osoba (riadok `crew_hire`), mzda `crew_wage_px` 8 px/osoba/deň (v `fleet_upkeep`).
- Loď s `crew < min` neprijme rozkaz („Orion: posádka 5/6, najmi 1“). Medzi min a plnou: `crew_factor = 0,6 + 0,4 × (crew − min)/(full − min)`.
- **Skúsenosť** lode: +1 za deň rozkazu s kontaktom (`ok`/`damaged`), +2 za vyhratý osobný boj; úrovne 1/2/3 pri 3/8/15 bodoch → S × (1 + 0,1 × úroveň).
- **Straty**: `damaged` −10 % posádky, `lost` −40 % (zaokrúhlené nahor, min 1); medik (9.5) polovica.
- **Nezaplatená mzda**: keď `pool` nestačí na `fleet_upkeep`, zaplatí sa podiel, lode dostanú `unpaid_days`; od 3. dňa dezercia 25 % posádky/deň (hlásenie a denník `fleet.crew_deserted`), loď pod minimom prejde na `idle` s dôvodom. Nikdy ticho.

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
| `haul` Preprava | A → B, kategória (`supply`) alebo položky skladu (`depot`, C2 firmy) | aspoň 1 nákladná | cesta podľa vzdialenosti | ako eskorta (preprava je konvoj firmy) | `supply`: konvoj `operator = "@co"` v `sb2_trade_flow` s `magnitude = 0,06 × nákladné` (strop 0,2), bežné odchodové a príchodové eventy; `depot`: položky sa presunú (outbox ako sklady); vplyv +0,005 v B |
| `guard` Stráž | vlastnená stanica | bojové | do odvolania | blokáda alebo vojna voči stanici, nájazd na holding pri stanici | vplyv +0,01; dve `ok` za sebou počas NPC blokády stanicu **odblokujú** (event skončí, krivda bez zmeny); +4 body obrany holdingu pri stanici (`raids.md` 6.1, zložka spojenci) |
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

Najviac `max_active_orders` = limit lodí; najviac 1 aktívna Blokáda na úroveň 2–3, 2 od úrovne 4. Globálny strop strát lodí `max_ship_losses_per_day` (1) ako pri konvojoch: ďalší `lost` v ten deň sa zmení na `damaged` (hlásenie to povie).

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
| `fleet.crew_deserted` | 2 | `ship`, `count`, `unpaid_days` | |
| `faction.co_tariff`, `faction.co_blockade`, `faction.co_war`, `faction.co_peace`, `faction.co_hired_gang`, `faction.co_alliance_offer`, `faction.co_submit`, `faction.co_withdraw` | 2 / 3 / 3 / 2 / 3 / 2 / 2 / 2 | `faction`, `grievance`, `rule`, `station?`, `gang?`, `enemy?` | najväčšie vstupy krivdy (max 3) |
| `power.alliance_accepted` / `power.pact_accepted` / `power.alliance_broken` | 2 / 2 / 3 | `faction`, `player`, `reason?` | ponuka |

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
| `territory_income` | ± (čistý súčet dňa) | `day:<d>` (rozpis v stave mocnosti) |
| `fleet_upkeep` | − | `day:<d>` |
| `ship_buy` / `ship_sell` / `ship_repair` / `salvage` | − / + / − / + | `ship:<id>` |
| `crew_hire` / `officer_hire` | − | `ship:<id>` |
| `peace_payment` / `gift` | − | `faction:<f>` |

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
    { "id": "guild",    "p": 0,  "quadrants": 0, "fleet": 2 },
    { "id": "firm",     "p": 1,  "quadrants": 0, "fleet": 3 },
    { "id": "concern",  "p": 8,  "quadrants": 0, "fleet": 5 },
    { "id": "power",    "p": 18, "quadrants": 1, "fleet": 8 },
    { "id": "dominant", "p": 32, "quadrants": 2, "fleet": 12 },
    { "id": "hegemon",  "p": 50, "quadrants": 3, "fleet": 15 }
  ],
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
  "crew": { "pool_per_tier": 4, "regen_per_tier": 1, "hire_px": 150, "wage_px": 8,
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

Validácia pri init: zoradené `tiers` s rastúcim `p` a `fleet`, `0 ≤ p ≤ 1` pri pravdepodobnostiach, `rules.order` je permutácia C1–C9, `influence.id` začína `@`, neznáma rola v `crew_role_map` = chyba s názvom poľa. Chyba = mocnosť a flotila vypnuté, firma beží ako bez nich.

### 16.2 Config `mod/configs/sb2_power_ships.config` (schema 1)

```json
{
  "schema_version": 1,
  "types": {
    "freighter": { "name_key": "fleet.type.freighter", "price": 16000, "upkeep": 90,  "crew": [3, 5],  "s": 0.8, "speed": 0.8, "build_days": 1, "min_tier": 0, "cargo_slots": 10, "supply_magnitude": 0.06, "role_mult": {} ,               "map_glyph": "freighter" },
    "patrol":    { "name_key": "fleet.type.patrol",    "price": 14000, "upkeep": 80,  "crew": [3, 5],  "s": 1.8, "speed": 1.5, "build_days": 1, "min_tier": 0, "role_mult": { "patrol": 1.25, "escort": 0.8 }, "map_glyph": "patrol" },
    "escort":    { "name_key": "fleet.type.escort",    "price": 24000, "upkeep": 150, "crew": [6, 10], "s": 3.0, "speed": 1.0, "build_days": 2, "min_tier": 1, "role_mult": { "escort": 1.2, "guard": 1.2 }, "map_glyph": "escort" },
    "heavy":     { "name_key": "fleet.type.heavy",     "price": 60000, "upkeep": 450, "crew": [12, 20],"s": 7.0, "speed": 0.7, "build_days": 4, "min_tier": 2, "role_mult": { "blockade": 1.3 }, "map_glyph": "heavy" }
  },
  "names": ["Vega", "Orion", "Lyra", "Kassia", "Draco", "Nadir"],
  "supply_magnitude_cap": 0.2
}
```

### 16.3 Universe stav `sb2_power_state` (schema 1)

```json
{
  "schema_version": 1,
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

### 16.6 Zrkadlo (F4) kľúč `pw` (≤ 4 KB)

`{ t (tier), p, fl = [cap, used], st = [[sid, co_pct, owned(0/1), tariff]], q = [[sector, share]], sh = [[id, type, status, cond, loc, order_short]], en = [[id, order, due_clock, p_win, joined]], of = n (počet ponúk), rs = seq hlásení, al = alert }`. Detaily request cestou (`powerStation`, `fleetList`, `orderPreview`, `powerReports`). Throttle 10 s ako ostatné kľúče.

### 16.7 Poradie v dennom kroku (`sb2_economy_day.universeDay`, deň d)

1. trade flow (konvoje; tariff váhy a embargá zo stavu d−1, preprava firmy)
2. bounty efekty, 2b. gangy
3. **2c `sb2_power.preFaction`**: vyhodnotenie rozkazov dňa (fáza 1 a stretnutia z d−1), zdroje vplyvu firmy → `external` report, cenové eventy (`blockade_co`, `co_tariff_*`, C6/C2 blokády firmy) do hook-inboxu
4. FIS (aplikuje `external` vrátane `@co`, normalizácia)
5. **3b `sb2_power.afterFaction`**: prevzatie/strata, kvadranty, úroveň, krivda a C-pravidlá (čítajú nový stav FIS), príjem a údržba do knihy, hlásenia, denník, zrkadlo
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
| hlásenia a výsledky v denníku | podľa `event-log.md` | `sb2_history` |
| `@co` v `faction_state` | +~12 B × známe stanice (≤ 200) ≈ 2,4 KB | existujúci kľúč |

Odhad pri dominantnej firme: stanice 15 × ~400 B, `influence_log` 40 staníc × 7 dní × ~120 B ≈ 34 KB, krivda 10 frakcií × ~1,2 KB, príjem 14 dní × ~1 KB → **~60 KB**; flotila 15 lodí × ~350 B + 10 záloha + 15 rozkazov × ~400 B + 50 hlásení × ~120 B + história 50 × ~100 B ≈ **~30 KB**. Spolu ≤ 100 KiB.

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
| Pool nestačí na údržbu | čiastočná platba, `unpaid_days`, dezercia od 3. dňa, hlásenia; pool nikdy záporný | – |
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

Brzda z `CLAUDE.md` platí: implementácia až po overení hlavnej slučky v hre; P0 až po firme C1.

**Sondy C0 (pred P2/P3):** C0.1 zrkadlo F4 unesie `pw` 4 KB s throttlom; C0.2 `player.radioMessage` z player skriptu s textom z kľúča; C0.3 typ sveta pre umiestnenie pultu (`world.type()`, loď, FU stanica, holding); C0.4 poloha lode hráča na klientovi (`celestial.currentSystem` alebo ekvivalent v pane); C0.5 pridať/odobrať člena posádky hráča zo skriptu mimo `scripts/companions/player.lua` (správa `recruits.offerRecruit`, `dismissCompanion`).

---

## 22. Engine (návrh riadkov pre `docs/engine-fork.md` sekciu 3; doc sa tu needituje)

Najvyššie použité číslo v `docs/` je F43 (`trading-company.md`). P0–P2 **nepotrebujú** novú zmenu enginu: stav je v mod storage (F34 pre veľkú rezervu), správy cez universe host (F2), zrkadlo F4, mapa F14, osobný boj je JSON instance world + stagehand (ako eskorta), autor operácie C0.2/F41.

| # | Funkcia | Prečo Lua nestačí | Náročnosť (odhad) | Upstream | Fáza |
|---|---|---|---|---|---|
| F44 | Pohyblivý objekt systému s cieľom a menovkou: `universe.systemMoveObject(systemLocation, uuid, targetOrbitOrPos, speed)`, `parameters.displayName` a farebný index pre ikonu v navigácii (rozšírenie F25) | F25 vie objekt iba vytvoriť a zmazať; lode flotily na ceste a stretnutie „pri Kepler“ by mali letieť k cieľu a niesť meno lode a farbu firmy | M | možno (s F25) | P3, voliteľné (kozmetika a vstup priletením) |
| F45 | Vlastník stanice v hlavičke okna obchodníka: `interactData.stationOwner = { label, color, emblemImage }` (vedľa F1 `sellPrices`/`priceReason`) | MerchantPane je natívny C++; hráč má na stanici firmy vidieť, že je „naša“, nielen v cenovom riadku | S | možno | P3, voliteľné |
| F46 | Lua API posádky hráča: `player.crewMembers()`, `player.removeCrewMember(uuid) -> json`, `player.addCrewMember(json)` (iba vlastná loď, s limitom `crewSize`) | vanilla posádka žije v `storage.recruits` skriptu `scripts/companions/player.lua`; vyslanie člena za dôstojníka a návrat potrebuje bezpečný presun bez duplikácie | S–M | možno | **iba ak sonda C0.5 zlyhá**, P3 |

Test riadkov: F44 gtest pohybu objektu po dráhe a menovky + in-game loď firmy letiaca v systéme; F45 vizuálna kontrola hlavičky na stanici firmy a jej absencia inde; F46 gtest serializácie člena posádky (odobrať → pridať = rovnaký seed, meno, uniforma) a in-game: vyslať člena, reštart, odvolať, člen je späť práve raz.

---

## 23. Otvorené otázky pre autora (s navrhnutou odpoveďou)

| # | Otázka | Návrh |
|---|---|---|
| 1 | Vplyv firmy v tabuľke FIS ako kľúč `@co`, alebo vlastná tabuľka? | **`@co` vo FIS** (4.1): jeden koláč, normalizácia rieši súperenie; FIS dostane malé aditívne zmeny a ostáva jediný zapisovateľ |
| 2 | Zdroje a sily vplyvu (obchod +0,1 %/1 000 px, zmluva 75 % vplyvu vydavateľa, zanedbanie −1 %/deň po 5 dňoch)? | áno ako štart; cieľ: prvé prevzatie po ~4–6 večeroch aktívnej skupinky, kalibrovať simuláciou (test 24.1 bod 4) a playtestom |
| 3 | Prahy prevzatia 50 % + náskok 5 % 2 dni, strata pod 40 % alebo predbehnutie 3 dni, upevnenie 5 dní? | áno; firma má vyšší prah než sféra NPC (40 %), hysteréza 10 p. b. |
| 4 | Clo 0–20 %, polovica do ceny dovozu, −2× váha konvojov, 25 % hodnoty konvoja do fondu; členovia bez výnimky? | áno; clo je trhová cena, nie osobný poplatok, preto bez výnimky (nič netreba overovať na klientovi) |
| 5 | Ceny a údržba lodí (14–60k px, 80–450 px/deň, posádka 8 px/deň, dôstojník 5 000 px)? | áno ako prvý návrh (odhad); kalibrovať tak, aby malá firma platila ~500 px/h a dominantná ~7 500 px/h pri príjme ~14 000 px/h |
| 6 | Majú lode stáť aj materiál (FU tyče), nie iba pixely? | P2 iba pixely s cenou podľa ceny kovov na lodenici; P3 voliteľná zľava za dodaný materiál zo skladu firmy |
| 7 | Posádka: abstraktná najímaná na staniciach, alebo z reálnych vanilla/FU členov posádky? | abstraktná (9.4) + abstraktní dôstojníci s rolami vanilly; vyslanie reálneho člena posádky až P3 po sonde C0.5 (F46 iba ak zlyhá) |
| 8 | Kto smie dávať rozkazy a robiť politiku (vojna, clo, pakty)? | rozkazy každý člen; politika každý člen s dvojitým potvrdením a oznámením, prepínač firmy `politics_by = founder` pre skupiny, ktoré chcú |
| 9 | Strata lode: zničenie hneď pri `lost`, alebo poškodenie? | `lost` = −70 stavu; zničenie až pri stave 0 (loď, ktorá už bola poškodená); vráti sa 10 % ceny; strop 1 strata lode za deň |
| 10 | „Pripojiť sa“ odkiaľkoľvek, alebo iba blízko stretnutia? | do `neighbour_distance` (2) od systému stretnutia alebo z pultu na stanici firmy v tom istom kvadrante; okno do najbližšieho denného kroku |
| 11 | Výsledok osobného boja nahradí hod (aj prehra = strata)? | áno, rovnako ako eskorta: výhra ≥ 50 integrity bez strát, výhra < 50 poškodenie, prehra strata; karta to povie vopred |
| 12 | Limity flotily 2/3/5/8/12/15 podľa úrovne, nadbytok do zálohy? | áno; záloha namiesto mazania (no silent loss) |
| 13 | Riziko aj počas presunu lode k cieľu rozkazu? | nie v P2 (čitateľnosť, menej hodov); presun je čas, nie riziko. Prehodnotiť s combatom |
| 14 | Vojna NPC s firmou oddelene od FIS `at_war_with` (jedna vojna NPC–NPC + jedna s firmou)? | áno, `co_war` v stave mocnosti; frakcia vo FIS vojne nezačne vojnu s firmou (C5: „nebojuje na dvoch frontoch“), ale môže blokovať a najímať gangy |
| 15 | Tvrdý strop počtu vlastnených staníc? | nie; správa staníc rastie +5 % za každú nad 8 a frakcie sa proti rozpínavosti spájajú (krivda, aliancie nepriateľov) |
| 16 | Kvadranty pred pomenovanými sektormi: mriežka 8 × 8, alebo čakať na sektory? | mriežka ako náhradník od P1 (mená „Kvadrant 12–7“), sektory ju neskôr nahradia jedným prepočtom; sektory treba navrhnúť pred P3 |
| 17 | Najatý gang (C7): ukázať objednávateľa hneď? | áno akciu frakcie (panel frakcie a Deník: „Apex najíma gang proti firme“, transparentná AI); identitu gangu podľa intelu gangu |
| 18 | Verzie: P0–P2 v1.0, P3 v1.0+/v2.0? | áno; P2 je plná hra bez osobného boja, P3 sa viaže na eskortu B a combat |
| 19 | Číslo feature v roadmape a úprava vety „Nie je to RTS. Hráč má jednu loď, nie flotilu“ (`roadmap.md` riadok 24)? | feature **34 Player Power**; vetu zmeniť na „Nie je to RTS: flotila firmy dostáva rozkazy z veliteľského pultu, výsledky počíta galaxia“ |

---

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
10. Moc: P = Σ tier + 4 × kvadranty; úrovne a hysteréza 0,85; pokles úrovne presunie najnovšie lode do zálohy, nič sa nezmaže.
11. Krivda: prevzatie +0,30, decay −0,02, dar −0,05 za správnu cenu, strop −0,15/deň.
12. C-pravidlá: poradie C1, C2, C5, C6, C7, C4, C3, C8, C9; slabá frakcia (ratio 0,4) s krivdou 0,9 nedostane vojnu ani blokádu, dostane C7 (s gangom) alebo C3; silná s 0,8 a ratio 0,7 → C5; frakcia vo FIS vojne nedostane C5; strop 2 nové akcie za deň; clo trvá do krivdy < 0,25.
13. C4: Floran vo vojne s Apex, Apex blokuje firmu (krivda 0,64) → ponuka aliancie Floranom s krivdou < 0,3 a reputáciou ≥ Neutrálny; prijatie → S × 1,25 v sfére Floranov; predaj strategického tovaru Apexu → koniec aliancie, krivda +0,3.
14. Rozkaz – príklad 10.2: zdroje 25 / 12 / 15 % → `p_enc` 0,4397; S 10,60 vs 9,58 → `p_win` 0,584; šance 74 / 17 / 9 (zaokrúhlené), súčet presne 1; Blokáda `p_enc = 1`; bez zdroja `ok = 1`.
15. Determinizmus: rovnaký seed, rozkaz a deň → rovnaký výsledok; dvojfázový deň dáva rovnaké celkové rozdelenie (Monte Carlo 10 000 seedov ± 1 p. b.).
16. Poškodenie a posádka: `damaged` −25 všetkým, `lost` −70 najslabšej; stav 0 → `wrecked`, `salvage` 10 %; straty posádky 10 % / 40 %, medik polovica; strop 1 strata lode za deň (druhá → `damaged`).
17. Údržba: malá firma 250 px/deň, dominantná 3 720 px/deň (príklad 9.3); nedostatok poolu → `unpaid_days`, dezercia 25 % od 3. dňa, loď pod minimom `idle`.
18. Lodenica: cena s `M_refined_metal` 1,27 → × 1,081; Nepriateľ vlastník +15 %, Úhlavný odmietne; vojna s firmou `refused_war`; úroveň pod `min_tier` → `tier`; limit → `cap`.
19. `orderIssue` so zmenou šancí > 2 p. b. → `odds_changed` s novým náhľadom, rozkaz nevznikne; loď v inom rozkaze → `ship_busy`.
20. Stretnutie: `engagementJoin` mimo vzdialenosti → `too_far`; < 600 s → `too_late`; výsledok `won` 60 → `ok`, `won` 40 → `damaged`, `failed` → `lost`; dedupe `result_id`; výsledok po uzavretí dňa ignorovaný.
21. Catch-up: 10 dní bez hráčov → príjem a údržba 10×, rozkazy iba za posledný deň, žiadna nová vojna, clo a ponuky áno.
22. Kniha: `territory_income` a `fleet_upkeep` raz denne, `invest`/`ship_buy` s autorom; zrkadlo `pw` < 4 KB pri 15 lodiach a 15 staniciach.
23. Fail-closed: poškodený `sb2_power_fleet` → mocnosť vypnutá, nič sa nezapísalo; výnimka v kroku → deň dokončený bez mocnosti.
24. Výkon: denný krok s 200 stanicami, 10 frakciami, 15 rozkazmi < 2 ms (fake backend).
25. i18n: všetky nové kľúče v en/sk/cs so zhodnými placeholdermi.

### 24.2 In-game (autor, fork build v `C:\Users\rasti\sb2_engine`, hra pred inštaláciou vypnutá)

1. (C0, 10 min) Sondy C0.1–C0.5 podľa 21; výsledky do `prototypes/results/`.
2. (3 min, P0) Firma založená, Seed demo, terminál Firma → Územie: stanice s vplyvom firmy 0 %; obchod 10 000 px na stanici + „Ďalší deň“ → +1 % s riadkom „obchod členov“.
3. (3 min, P0) Investuj 30 000 px na jednej stanici dva dni (admin „+pixely do fondu“): predpoveď sa zmení, po splnení prahu 2 dni → prevzatie, rádio, Deník `power.station_taken`, mapa (Frakce) vo farbe firmy, kniha `invest`, `territory_income`.
4. (3 min, P1) Clo 15 % na prevzatej stanici: u obchodníka „+7,5 % clo firmy“ na dovážaný tovar, záložka Konvoje „menej konvojov“, ďalší deň príjem v knihe; panel bývalého vlastníka ukáže krivdu a C8 → osobné clo u jeho obchodníkov.
5. (3 min, P1) Admin „krivda Apex 0,65“ + „Ďalší deň“: Apex blokuje stanicu firmy, cena +30 % „blokáda Apex“, Územie „obliehaná“, vplyv −2 %/deň.
6. (2 min, P1) Embargo rudy pre Apex na vlastnenej bani: o 1–2 dni apexská huta „chýba ruda na rafináciu (embargo firmy …)“.
7. (3 min, P2) Polož pult na lodi, E: tri záložky; mimo povolených svetov hláška. Kúp nákladnú loď a hliadkovač na lodenici (cena s riadkom kovov), najmi posádku; limit 2 (Spolok) nepustí tretiu loď.
8. (5 min, P2) Rozkaz Eskorta s náhľadom (tri čísla, riadky dôvodov); „Ďalší deň“ ×3: hlásenia, rádio, pri kontakte stretnutie; výsledok v knihe/denníku; stav a posádka sa zmenia podľa výsledku.
9. (3 min, P2) Vyprázdni fond (admin), „Ďalší deň“ ×4: čiastočná platba, `unpaid_days`, dezercia s hlásením, žiadny záporný zostatok.
10. (8 min, P3) Stretnutie → Pripojiť sa: warp do doku, spojenci vo farbe firmy, vlny; výhra → rozkaz `ok`; druhé stretnutie prehrať → `lost`, loď −70.
11. (co-op, 5 min) Dvaja členovia: obaja vidia pult a hlásenia; druhý zmení rozkaz prvého → journal; hosť (nečlen) iba čítanie; dvaja v jednom stretnutí, výsledok raz.
12. Výsledky: `python3 tools/local_dev.py results` (vplyv firmy po dňoch, prevzatia, C-akcie, rozkazy a šance vs výsledky, max čas kroku mocnosti < 2 ms, veľkosť `pw`).

---

## Status

- **Verzia**: v1 draft
- **Dátum**: 2026-12-31
- **Fáza**: návrh, 19 otvorených otázok s navrhnutou odpoveďou (sekcia 23); bez kódu
- **Cieľová release**: P0–P2 v1.0, P3 v1.0+ / v2.0
- **Závislosti**: firma C1 (`trading-company.md`), FIS `applyExternal` + aditívne zmeny 4.1.1, zmluvy 02, `sb2_convoy_risk` (hotové), reputácia 05, reťazce 20 (I1), mapa 28 (P1, F14), Event Log + `sb2_history`, zrkadlo F4, universe host F2, F34 (rezerva úložiska); P1 voliteľne gangy 27 a nájazdy 08 A; P3 eskorta B, firma C2, pomenované sektory, F25; nové engine riadky F44–F46 (všetky voliteľné, F46 iba ak sonda C0.5 zlyhá)
- **Súvisiace zmeny mimo tohto docu** (pri schválení alebo implementácii): `docs/roadmap.md` (nový riadok 34 Player Power, veta v sekcii „Čo mod nie je“ o RTS a jednej lodi, riadok 108 vlastné lode → odkaz sem), `docs/engine-fork.md` (F44–F46, doplní autor), `docs/influence-system.md` (kľúč `@co`, `sphereOwnerAny`, R4), `docs/trading-company.md` (nové typy riadkov knihy, `politics_by`, zrušenie firmy s flotilou, 10.2 → odkaz sem), `docs/faction-reputation.md` (zdroje `fleet_escort`, `alliance`, osobné riadky ako zoznam), `docs/raids.md` (vstupy `co_war`, `gang_hired`, obrana zo Stráže), `docs/gang-networks.md` (najatie gangu frakciou C7, patrol `ranks −1`), `docs/industrial-chains.md` (`chain_cause` embarga, lodenica), `docs/galaxy-map.md` (firma vo vrstve Frakce, vrstva 7), `docs/convoy-escort.md` (mód `fleet` directora)
- **Zistenie pri návrhu**: `docs/galaxy-map.md` sa nazýva „feature 28“, ale `docs/roadmap.md` má pod číslom 28 Power Grid; pri pridaní čísla 34 zjednotiť číslovanie
