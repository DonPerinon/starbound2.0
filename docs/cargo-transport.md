# Preprava nákladu vlastnou loďou (`sb2_haul`) – Design Document

> **Stav:** v1 návrh (2027-01-02), bez kódu. Podnet: rozhovor cieľových hráčov (Marek, co-op, 1 400 h FU): *„Zákazky na prepravu vlastnou loďou. Naložíš náklad, letíš, cestou ťa zastaví gang alebo colník. To je Starbound: hráš ty, nie tabuľka. Zmluvy na dodávky sú polovica toho.“* a *„Potrebujem niečo, čo sa dá stihnúť za jeden večer.“*

Stanica alebo frakcia potrebuje previezť tovar, ktorý NPC konvoje nevezú (trasa je riziková, konvoj padol, cieľ je v blokáde). Hráč si na nástenke vezme zákazku, zaplatí zálohu, dostane **zapečatené prepravné debny**, odletí vlastnou loďou a v cieľovom systéme ho môže zastaviť prepad, blokádna hliadka alebo colník. Rozhodne sa sám: bojovať, zaplatiť mýto, odhodiť časť nákladu, počkať, kým odtiahnu, alebo prerazit. Doručený náklad je ponuka na trhu cieľa (cena klesne s dôvodom), frakcia si to zapamätá a Deník to zapíše s príčinou.

Dokument **nestavia nový systém**. Je to tenká vrstva, ktorá spája hotové alebo schválené časti: nástenku zákaziek (`sb2_jobs`, Q0 hotová), riziko trasy (`sb2_convoy_risk`, hotové), colnicu (`sb2_customs_*`, fáza A hotová), jadro stretnutí (`sb2_encounter`, B0 schválené), gangy (27), reputáciu (05), firmu (24) a orbitálne udalosti (33). Nové sú iba: druh zákazky s fyzickým nákladom, debna ako item, detekcia príchodu do systému s nákladom a okno prepadu.

Inšpirácia: X4 (kuriérske a prepravné misie so zálohou, police scan), Elite Dangerous (interdikcia, „drop cargo or die“, pašovanie), EVE (kuriérske kontrakty s kolaterálom, riziko trasy ako číslo), Stellaris (každý modifikátor je riadok).

Súvisiace: `docs/vision.md` (pilier 4, Out of scope riadok o zákazkách zo stavu), `docs/quests-bosses-arenas.md` (Q0 nástenka, obálka karty, `sb2_job_track`, pásma odmien), `docs/delivery-contracts.md` (claim/odovzdanie, outbox, cenový efekt ponuky, skrytie itemu), `docs/convoy-escort.md` (riziko trasy, strata konvoja, výplata `escortCollect`), `docs/convoy-escort-b.md` (`sb2_encounter`, check-in, token, šablóny, sondy S1–S8), `docs/smuggling.md` (colnica, kontraband, blokádny bod 6, zásielka gangu 9, zapečatená nádoba 5.1), `docs/gang-networks.md` (územie, sila, radoví, fakty, odveta), `docs/orbital-events.md` (vraky, režim úloh), `docs/player-power.md` (rozkaz Eskorta/Preprava, flotila), `docs/trading-company.md` (pokladnica, spoločné zmluvy 9, F41/F42), `docs/faction-reputation.md`, `docs/event-log.md`, `docs/coop-mirror.md`, `docs/engine-fork.md` sekcia 3, `docs/economy-system.md` (hodiny, hook-inbox), `docs/trade-flow-v01.md` (konvoje, znamienko 2.1).

## Out of scope tohto dokumentu

- **Vesmírny súboj lodí a boj na palube hráčovej lode.** Boj je pešia bitka (plus mech) v nepersistentnej instancii ako v `convoy-escort-b.md` 2.3. Hráčova loď (BYOS, FU lode) sa nikdy nestáva bojiskom: griefing, objekty v kontajneroch, riziko savu.
- **Prepadávanie nákladu hráčom** (06 Blockade Running, 14 Letters of Marque). Hráč tu náklad vezie, nie kradne NPC.
- **Poistenie nákladu** (10 Insurance & Salvage). Tu je iba rozhranie (strata debny je záznam, ktorý poistka neskôr prečíta).
- **Vlastné nákladné lode a trasy firmy bez hráča** (rozkaz `haul` v `player-power.md` 10.1, `trading-company.md` 10.2). Ten istý model rizika, iná vrstva.
- **Nový FTL, palivo alebo mapa.** Let je vanilla/FU (palivo, čas skoku, navigácia); nič neskracujeme ani nemeníme.
- **Naratívne questy, dialógové stromy.** Zákazka je dátový záznam nad stavom galaxie s i18n vetou a číslami (vision.md, rozhodnutie 2027-01-01).
- **PvP** (hráč prepadne hráča, hráč colník).
- **Zmena FU/vanilla balansu**: ceny, recepty, FU obchod vesmírnej stanice, FU `humansmuggler`, vanilla questy ostávajú bit po bite.

---

## 0. Prečo a test pre tento dokument

Dodávkové zmluvy (02) sú „kúp niekde, prines sem“. Hráč pri nich nerieši cestu: nič sa nestane medzi stanicami, riziko je nula, hra je tabuľka cien. Eskorta (31) dáva boj, ale o cudzí konvoj a v okne, ktoré určí galaxia. Chýba slučka, v ktorej **hráčova vlastná cesta** je miesto rozhodnutia: čo naložím, kadiaľ a kedy poletím, čo urobím, keď ma zastavia.

Test z `docs/quests-bosses-arenas.md` 0 platí aj tu. Každá prepravná zákazka musí vedieť odpovedať:

| Otázka | Odpoveď pre prepravu | Kde ju hráč vidí |
|---|---|---|
| **Prečo existuje?** | NPC konvoje trasu nevezú alebo ju nedoviezli (riziko, strata, blokáda); cieľ má nedostatok | riadok Prečo na karte s odkazom do Deníka |
| **Čo zmení?** | doručený náklad = ponuka v cieli (cena −, dostupnosť +), vplyv vydavateľa, reputácia; stratený náklad = cena v cieli +, gang silnie | riadky Po splnení / Bez zásahu / Ak stratíte |

---

## 1. Ciele

| Cieľ | Princíp |
|---|---|
| Hráč vezie **fyzický náklad vo svojom inventári** vlastnou loďou a cesta je miesto rozhodnutí | „hráš ty, nie tabuľka“ |
| Udalosti cestou vznikajú **iba z pomenovaného stavu** (gang v území, vojna, blokáda, kontraband u vlastníka); bez príčiny nie je prepad | Transparent depth, emergent storytelling |
| Riziko je vidno **pred prijatím** po systémoch a zdrojoch, v momente udalosti aj vo výsledku | Transparent depth |
| Každá udalosť má viac než jednu rozumnú voľbu (bojovať / zaplatiť / odhodiť / počkať / prerazit) s cenou vopred | learning curve v rozhodovaní, nie v hádaní |
| Jeden beh (prijatie → let → udalosť → dodanie) trvá **10–25 minút**; termín zákazky 1–2 ekonomické dni (30–60 min hrania); večer sa dajú 3–6 behov | kratšie slučky pre co-op skupinku |
| Všetko ide existujúcimi cestami: nástenka Q0, claim/outbox zmlúv, riziko konvojov, colnica, `sb2_encounter`, hook-inbox, FIS `applyExternal`, reputácia, Deník, zrkadlo | reuse, žiadna paralelná infraštruktúra |
| Co-op: jedna zákazka pre skupinu, debny rozdelené medzi hráčov, spoločný boj, výplata podľa pravidla firmy | SP-first, co-op compatible |
| Najmenšia hrateľná fáza bez zmeny enginu a bez boja; boj prichádza s jadrom stretnutí B0 | fázy s brzdou |
| Druhy zákaziek, udalosti, voľby a čísla v JSON so `schema_version` | Data-driven, modovateľnosť |
| Klient 1 Hz iba s aktívnym nákladom, host O(1) na správu, denný krok < 0,3 ms | Performance < 1 ms, denný rez 4 ms |

**Nie je cieľom:** simulovať hmotnosť, objem nákladu alebo nákladový priestor lode; náhodné „smolné“ udalosti bez príčiny; prepad na palube hráčovej lode; zákazky bez väzby na stav.

---

## 2. Čo už existuje a čo z toho vyplýva

### 2.1 Vanilla a FU

Stĺpec **O** = overené v zdrojoch alebo v sondách existujúcich docov, **P** = predpoklad, overiť sondou (sekcia 18.3).

| Fakt | Kde | Dôsledok | |
|---|---|---|---|
| FTL je **priamy skok** zo systému do systému (palivo, čas), žiadny graf trás ani medzisystémy; po skoku je loď na okraji cieľového systému a do orbity stanice letí navigáciou (sekundy) | vanilla navigácia, `celestial.flying()`, `celestial.currentSystem()` | „cestou“ = **príchod do systému s nákladom**, pred pristátím na stanici. Medzisystém vzniká iba vtedy, keď hráč zastaví (palivo, zámer). Skutočná interdikcia počas skoku potrebuje engine (F-H1, sekcia 13) | O |
| `celestial.currentSystem()` a `planetParameters(...).spaceThreatLevel` fungujú v player skripte aj ScriptPane, prvé volanie môže vrátiť `nil` | `convoy-escort-b.md` 11.3 S7 | detekcia príchodu bez enginu, s opakovaním | O (zdroj) |
| Klient spawne objekt systému so zadaným uuid (`celestial.systemSpawnObject`), objekt vidia všetci v systéme | S1 | kontakt „loď Steel Snakes“ v navigácii bez F25 | O (zdroj), hra P |
| Pri objekte systému je iba **Deploy Mech**, Beam nie (`WarpMode::DeployOnly`) | S2' | beam do boja ide tlačidlom v okne prepadu (priamy skok), nie teleportérom pri objekte; F49 `warpMode` voliteľne | O (zdroj) |
| Odinštalovanie modu s naším objektom v systéme: systém sa vytvorí nanovo, **zmiznú všetky** objekty systému (aj hráčova stanica) | S8 | kontakt v navigácii je **voliteľný** (config), kým nie je F50; bez neho stačí okno + rádio | O (zdroj) |
| Vanilla item môže niesť `parameters` (vrátane `shortdescription`, `description`) a byť nestohovateľný s unikátnymi parametrami | vanilla items, `smuggling.md` 5.1 (`sb2_sealed_crate`) | debna nákladu = item s manifestom v parametroch, žiadny engine kontajner ani sieťová synchronizácia | O |
| `player.consumeItem(descriptor, false, true)` presného descriptora, `player.giveItem`, `player.itemsWithTag` | vanilla API, zmluvy 02, colnica A | vydanie, odovzdanie a zmierenie debien na klientovi | O (API), rozsah slotov P (smuggling P1) |
| Strata vecí pri smrti závisí od obtiažnosti postavy (casual nič, survival/hardcore drop) | vanilla | debna sa môže vysypať pri smrti; dá sa zdvihnúť; nič nemeníme | O |
| FU nemá kuriérske ani prepravné zákazky (grep `courier`, `cargo`, `haul` v questoch a UI: iba flavor a FU obchod vesmírnej stanice s `Trade Goods`) | `fu_unpacked` | nič neduplikujeme; FU `Trade Goods` stanice hráča ostáva | O |

### 2.2 Náš mod

| Súčasť | Čo dáva preprave | Stav |
|---|---|---|
| Nástenka `sb2_jobs` (obálka, adaptéry zdrojov, úradník, terminál, F15 obchodník, `sb2_job_track`, zdroj reputácie `job`, denný strop odmien) | miesto, kde hráč zákazku vidí a prijme; sledovací quest s cieľom | kód Q0, čaká in-game test |
| `sb2_convoy_risk` (`compute`, `mainSource`, `roll`) | riziko systému z pomenovaných zdrojov s riadkami; deterministický hod | kód (fáza A eskorty) |
| Zmluvy 02 (claim, outbox, `paid` pred `giveItem`, dedupe, cenový efekt ponuky cez hook-inbox, `contract_watch`) | vzor odovzdania a výplaty bez straty tovaru | kód v0.5 |
| Colnica (`sb2_customs_scan`, `sb2_customs_rules`, `sb2_smuggling_host`, okno kontroly, colníci) | kontrola pri príchode na stanicu s manifestom a voľbami | fáza A kód |
| `sb2_encounter` + director + `sb2_wave_core`, šablóny `sb2_enc_dock` / `sb2_enc_convoy` | boj v instancii, co-op, výsledok s tokenom | B0 návrh schválený, sondy v kóde (`sb2_escort_probe*`) |
| Gangy 27 | zdroj rizika `gang`, sila, radoví, fakty, odveta | návrh, bez kódu |
| Reputácia 05 (`sb2_rep_*`, zdroje so stropmi, `party_share`) | odmena a trest bez nového mechanizmu | kód v0.5 |
| Firma 24 (pokladnica, kniha, pravidlá rozdelenia `own/pool/equal`, F42 `player.saveToDisk`) | záloha z fondu, prijatie za firmu, výplata podľa pravidla | kód C1 |
| Flotila (`sb2_fleet_*`, rozkaz Eskorta) | krytie trasy loďami firmy znižuje riziko | kód P2 |
| Orbitálne udalosti 33 (`wreck_*`, uzly nákladu) | odhodený náklad môže byť vrak, ktorý rozoberú iní | kód O0, scény nie |
| Deník, klebety, zrkadlo F4, `sb2_economy_day` s `ctx.*.afterFaction` | príčiny, zdieľanie, denný krok | kód |

**Dôsledok:** preprava je **nový zdroj nástenky** (`src = "haul"`) + item debny + klientský strážca nákladu (príchod do systému, zmierenie debien) + okno prepadu. Boj je nový druh stretnutia (`haul_ambush`) nad jadrom B0, colnica iba prečíta debny v manifeste.

### 2.3 Rozhodnutie: kde sa „cestou“ deje

| Možnosť | Za | Proti | Verdikt |
|---|---|---|---|
| A. Udalosť počas FTL skoku (interdikcia) | najvernejšia fantázia „vytrhli ťa z hyperpriestoru“ | FTL je engine; Lua nevie let zastaviť ani presmerovať | **F-H1**, fáza H3, voliteľné |
| B. Udalosť na palube hráčovej lode (nájazdníci sa beamnu) | žiadny nový svet | zamietnuté v `convoy-escort-b.md` 2.3 (BYOS, griefing, save) | nie |
| C. Udalosť na svete cieľovej stanice | hotová colnica to už robí pre colníka | boj medzi obchodníkmi (zamietnuté v `convoy-escort.md` 4.1 B) | iba colnica (existuje) |
| **D. Udalosť pri príchode lode s nákladom do systému** (okno prepadu, voľby, boj cez priamy skok do instancie) | funguje s vanilla FTL, klient to vie zistiť, boj v izolovanej instancii, rovnaká cesta pre cieľový aj medzisystém | prepad „čaká“ v systéme, nie „na ceste“ medzi hviezdami | **áno, jadro** |

Výsledok: hráč zažije dve vrstvy udalostí. **V systéme** (prepad gangu, nájazdníci vo vojne, blokádna hliadka, colná hliadka) a **na stanici** (existujúca colnica). Obe sú ohlásené na karte vopred.

---

## 3. Hráčska slučka

```
nástenka (úradník / obchodník F15 / terminál)
   │  karta: Prečo · náklad · trasa · riziko po systémoch · odmena · záloha · termín
   ▼
Prijať (za seba / za firmu) ── záloha (outbox) ──► debny v inventári (2–6 ks)
   │
   ▼
let vlastnou loďou (vanilla FTL, palivo)  ── sledovací quest ukazuje cieľový systém
   │
   ▼
príchod do systému s debnami ──► hod prepadu (raz na zákazku a systém, deterministicky)
   │        ├─ nič: rádio „Kepler: bez kontaktu“ (iba ak riziko > 0)
   │        └─ prepad / hliadka: okno s voľbami ──► boj v instancii | mýto | odhodiť | prerazit | odletieť a počkať
   ▼
pristátie na stanici ──► colnica (existuje; debny sú v manifeste)
   ▼
odovzdanie (obchodník F15 / úradník / terminál) ──► výplata + záloha späť ──► cena v cieli −, vplyv, reputácia, Deník
```

### 3.1 Časový rozpočet jedného behu (cieľ: co-op večer)

| Krok | Trvanie (odhad) |
|---|---|
| prijatie, záloha, debny | 1–2 min |
| let (1 skok + navigácia v systéme) | 2–5 min |
| udalosť: žiadna / mýto / odhodenie | 0–1 min |
| udalosť: boj (`haul_ambush`, 2–3 vlny) | 4–8 min |
| colnica + odovzdanie | 1–2 min |
| **spolu** | **~5–18 min**, s bojom a cestou späť ~25 min |

Termín zákazky: `duration_days` 2 (60 min hrania) pre bežnú trasu, 3 pre dlhú; karta ho ukazuje v hodinách hrania. Skupinka teda za večer (2–3 h) stihne 3–6 behov a vidí, ako sa cena v cieli pohne.

---

## 4. Druhy prepravných zákaziek

### 4.1 Prehľad

| `kind` | Signál (stav) | Vydavateľ | Náklad | Cieľ | Fáza |
|---|---|---|---|---|---|
| `freight` Preprava tovaru | trasa **A → B** existuje v trade flow (A exportuje kategóriu, B má availability ≤ `max_level`) a zároveň (a) riziko trasy ≥ `min_risk`, alebo (b) posledný konvoj trasy bol `lost`/`delayed` za `recent_days`, alebo (c) dnes na trase nevyšiel konvoj pre strop konvojov | frakcia s najväčším vplyvom na A (inak B); neutrálna = bez reputácie | 1 sledovaný item kategórie (výber ako konvoj, `trade-flow-v01.md` 2.3a) | stanica B | H0 |
| `blockade_run` Cez blokádu | stanica B je blokovaná aspoň `min_event_days`, vlastník B má inú známu stanicu A v dosahu | vlastník B | potraviny / lieky / palivo | stanica B | H0 (hliadka bez boja), H1 (boj) |
| `smuggle` Zásielka gangu | `smuggling.md` 9.1 (aktívny gang, cieľ so zákazom balíkov) | gang | debna s `contraband = true` | stanica mimo územia gangu | H2 (zlúčenie so `smuggling.md` 9, otázka 5) |

Vedome **nie sú**: „prenes X kamkoľvek“ bez signálu, doručovanie listov, pasažieri, preprava medzi vlastnými skladmi firmy (to hráči robia fyzicky aj bez zákazky; rozkaz `haul` flotily je iná vrstva).

### 4.2 Trasa a vzdialenosť (pozor na mierku galaxie)

- Zdroj A a cieľ B sú **známe stanice** (`known_stations`) v **rôznych systémoch** (`system_key` A ≠ B). Preprava v rámci jedného systému nemá zmysel (nie je skok).
- `max_route_distance` trade flow (4 jednotky) v skutočnej galaxii spája takmer iba stanice toho istého systému (priemerná vzdialenosť susedných systémov ~9 jednotiek, `named-sectors.md` 2.3). Preto má preprava **vlastné pásmo**: `route.min_distance` 8, `route.max_distance` 60 (Čebyšev, celestial súradnice), kalibrácia meraním `/sb2 sectors stats` (otázka 3). Ak trade flow trasu A → B nepozná (je mimo jeho dosahu), signál (a)–(c) sa počíta z availability B a exportov A priamo.
- `d_norm = (dist − min_distance) / (max_distance − min_distance)`, zaokrúhlené na [0, 1], vstupuje do odmeny (dlhší let, viac paliva).

### 4.3 Generovanie (denný krok)

Nový krok `ctx.haul.afterFaction` v `sb2_economy_day.universeDay`, **za** zmluvami (02) a eskortami, **pred** `ctx.jobs` (aby nástenka videla nové karty v tom istom dni) a `ctx.faction_events`. Rovnaký vzor ako zmluvy 3.4 a jobs 3.3:

1. Uprav existujúce zákazky: expirácia ponúk, expirácia prijatých (9), uvoľnenie prepadov po `hold_days`, uzavretie.
2. Kandidáti = pre každý zapnutý `kind` (priorita zostupne, potom id) každý signál. Kľúč signálu `sig`: `route:<A>><B>|<kategória>`, `blk:<B>`.
3. Vyradiť: signál už má otvorenú alebo prijatú prepravu; `cooldown[kind|B]`; B má `max_open_per_station`; zmluva 02 na (B, kategória) je otvorená a `freight` by ju duplikoval (zmluva má prednosť; `blockade_run` sa vypíše aj vedľa zmluvy, lebo je to iná cesta: tovar dodá vydavateľ).
4. Skóre = `priority + urgency`, `urgency = (max_level − availability_B) / max_level + 0,5 × p_route`. Zoradiť, potom `station_id`, `sig`.
5. Vyberať do `max_open`. Seed: `sb2_prng.hash(world_seed, "haul", kind, sig, d)`.
6. Zapísať záznam (11.2), `haul.posted`, zrkadlo `h/<id>`, karta ide na nástenku cez adaptér.

**Catch-up:** expirácie pre každý dobiehaný deň, nové ponuky iba v poslednom dni okna (vzor zmlúv 12).

### 4.4 Množstvo, hodnota, debny

```
count        = clamp(round_to(baseline(item) × baseline_days (2), 10), min 20, max 400)
V            = count × base_price(item)                  -- FU price z root.itemConfig; bez ceny sa item nevypíše
crates       = clamp(ceil(V / value_per_crate (1500 × tier_mult)), 2, 6)
v_crate      = V / crates                                 -- deklarovaná hodnota debny (pokuty, mýto, záloha)
```

Hodnotová trieda zákazky určuje, kto ju smie prijať (reputácia u vydavateľa, `faction-reputation.md`):

| Trieda | V (px, pred tier násobkom) | Min. úroveň u vydavateľa |
|---|---|---|
| malá | ≤ 4 000 | Neutrálny |
| stredná | ≤ 12 000 | Dôveryhodný |
| veľká | > 12 000 | Ctený |

Veľké zákazky sú teda postup v rámci večera aj naprieč večermi („dnes vozíme malé pre Floranov, od Dôveryhodný dostaneme lieky za 12 000“).

### 4.5 Odmena a záloha (zmrazené pri vypísaní)

```
p_route   = 1 − Π (1 − p_sys)      cez systémy trasy, kde sa hádže (cieľ; zdroj iba ak risk_at_source = true)
reward_px = clamp(round(V × fee_pct (0,08) × (1 + 0,5 × d_norm) × (0,6 + 2 × p_route)), min_px 200, max_px 5000)
deposit   = clamp(round(V × deposit_pct (0,25)), 150, deposit_max 4000)
```

- Príklad: 200 obväzov × 30 px = V 6 000 px, `d_norm` 0,5, riziko v cieli 0,34 → 6 000 × 0,08 × 1,25 × 1,28 = **768 px**, záloha **1 500 px** (4 debny po 1 500 px).
- Výplata iba v pixeloch (vzor 02, 31). Žiadne FU itemy, žiadne `bountyPoints`.
- Odmena sa počíta do denného stropu zdroja nástenky `max_rewarded_per_player_day` (6) spolu so zákazkami `job`; po strope sa dá zákazka doručiť pre efekt a zálohu, karta povie „dnes bez odmeny (6/6)“.
- Pásmo je zámerne pod vanilla bounty `major` pre rovnakú námahu bez boja a okolo neho s bojom; kalibrácia v playteste (otázka 9).

---

## 5. Náklad: zapečatená debna

### 5.1 Voľba reprezentácie

| Možnosť | Za | Proti | Verdikt |
|---|---|---|---|
| A. Skutočné FU itemy v inventári (200 obväzov) | „pravý“ tovar | hráč ho môže predať, použiť, zameniť; nedá sa rozlíšiť náklad zákazky od vlastného tovaru; duplikácia nákladu = zisk | nie |
| B. Abstraktné číslo na lodi (bez itemu) | nulová cena | hráč nič nenesie, co-op nevie náklad rozdeliť, colnica nemá čo nájsť | nie |
| C. Objekt „nákladný kontajner“ položený na lodi | vizuálne pekné | engine kontajner, synchronizácia, BYOS/FU lode, kto ho nesie na stanicu | nie |
| **D. Zapečatená debna `sb2_haul_crate` (item, manifest v parametroch)** | nesie sa v inventári, dá sa podať kamarátovi, colnica ju vidí, nedá sa otvoriť ani predať, každá má unikátne id | jeden nový item; text v jazyku hráča, ktorý zákazku prijal | **áno** |

### 5.2 Debna

| Prvok | Návrh |
|---|---|
| Item | `sb2_haul_crate` (vanilla štýl, ikona prepravnej debny; v H0 odkaz na existujúci vanilla asset, vlastný sprite neskôr), `maxStack 1`, `price 0`, `rarity common`, tag `sb2_haul_crate`, kategória `cargo` (i18n) |
| Parametre | `{ v = 1, job_id, crate_id, kind, item, count, declared_px, dest_station, dest_system, deadline_day, issuer, contraband = false, sealed = true, shortdescription, description }` |
| Text | `shortdescription` „Debna: Obväz ×50 → Fenrir Hub“, `description` s termínom a vydavateľom; skladá ho klient pri vydaní v jazyku prijímateľa (zmiešané jazyky v co-ope: otázka 11) |
| Otvorenie | **nedá sa** (žiadny `activate`, žiadny recept); krádež nákladu je otvorená otázka 7 |
| Predaj obchodníkovi | `price 0`; merchant hook ju v ponuke výkupu vynechá (ak engine dovolí), inak platí 0 px a debna je stratená → host ju pri zmierení (5.4) označí `void` s riadkom „predané obchodníkovi“ |
| Kde môže byť | inventár, kontajner na lodi, kamarátov inventár; **odovzdať sa dá iba z inventára** |
| Zánik | po `deadline_day` (zákazka `failed`/`expired`) alebo `void` stave sa pri najbližšom zmierení zmení na `sb2_haul_crate_void` („prázdna debna, zmluva neplatná“, cena 0) – nič nezmizne bez vety |

### 5.3 Vydanie (bez straty pixelov ani debien)

Rovnaký vzor ako vklad firmy (`trading-company.md` 4.3) a zmluvy (`delivery-contracts.md` 4.3):

```
pane (klient)                                   universe host (sb2_haul_host)
 1. haulAccept { v, job_id, for_company?, claim_id }  ──► over stav, triedu, reputáciu, max_active, (firma: rola, zostatok pool)
                                                  ◄── { ok, deposit_px, crates = [crate_id…], spec } ; zákazka "reserved" (TTL 90 s)
 2. outbox { claim_id, state = "paying", deposit_px } ; F42 save
 3. player.consumeCurrency("money", deposit_px)   (pri firme platí pool na hoste, krok 3 odpadá)
    zlyhalo → haulRelease { claim_id }, outbox preč
 4. outbox state = "paid" ; haulAcceptDone { claim_id }  (retry)
                                                  ──► zákazka "accepted", deposit_held, accepted_by, party ; haul.accepted
                                                  ◄── { ok, crates = [...] }
 5. giveItem každej debny s parametrami (presné crate_id) ; outbox state = "issued" ; F42 save ; outbox preč
```

- Pád medzi 3 a 4: outbox `paid` → pri ďalšom `init` sa pošle `haulAcceptDone` znova (dedupe `claim_id`).
- Pád medzi 4 a 5: outbox `issued` chýba → klient si debny vypýta `haulCrates { job_id }` a vydá tie `crate_id`, ktoré v inventári nemá (zmierenie 5.4 zabráni dvojitému vydaniu).
- Rezervácia bez zaplatenia vyprší po 90 s hodín hosta, zákazka sa vráti na `open`.

### 5.4 Zmierenie debien (strážca nákladu)

Player skript `sb2_haul_client` (načítaný iba ak má hráč aktívnu zákazku alebo debnu; príznak v player property `sb2_haul_player`):

- pri `init`, pri zmene sveta a raz za `reconcile_seconds` (10 s) porovná debny v inventári (`player.itemsWithTag("sb2_haul_crate")`) so stavom debien v zrkadle `h/<job_id>.cr`;
- debna so stavom `delivered`, `lost`, `seized`, `void` alebo neznámym `job_id` po expirácii → `consumeItem` presného descriptora + `giveItem` `sb2_haul_crate_void` iba pri `void`/expirácii (pri `delivered` ide o duplikát, zmizne s riadkom v chate „duplicitná debna odstránená“);
- debny zákazky, ktorú hráč nemá prijatú (podal mu ju kamarát), sú v poriadku: rozhoduje stav debny, nie držiteľ.

Host je jediný zdroj pravdy o stave každej `crate_id`. Duplikácia itemu chybou enginu teda neprinesie druhú výplatu (dedupe pri odovzdaní) a duplikát sa pri zmierení odstráni.

---

## 6. Prijatie, odovzdanie, co-op

### 6.1 Prijatie

| Pravidlo | Default |
|---|---|
| Kto | hráč, ktorý spĺňa triedu (4.4), alebo **firma** (`accepted_by = { company = true, by = uuid }`, rola Pokladník alebo Zakladateľ; záloha z `pool`, riadok knihy `deposit_hold`) |
| Koľko naraz | `max_active_per_player` 1, za firmu `max_active_company` 2 |
| Kde | na stanici zdroja A (úradník, obchodník F15, terminál na A); debny sa vydávajú iba tam („naložíš náklad“) |
| Pre skupinu | tlačidlo „Pre skupinu“ (Q1 nástenky): `party = [uuid…]`, sledovací quest si spustia online členovia |
| Zrušenie pred odletom | do `cancel_grace_seconds` (300 s) na stanici A: vráti debny, záloha späť celá, bez reputácie |

### 6.2 Odovzdanie

Na cieľovej stanici B cez nástenku (úradník, obchodník F15, terminál na B). Protokol je **claim zmlúv** (`delivery-contracts.md` 4.3) s rozdielom, že sa konzumujú debny, nie tovar:

```
pane: haulDeliverClaim { v, job_id, station_id, crate_ids = [...], claim_id }
host: over stanicu = dest, zákazka accepted, žiadny otvorený prepad tejto zákazky (7.6), každá crate_id v stave "held"
      → granted = zoznam prijatých crate_id ; rezervácia (TTL 90 s)
pane: outbox "consuming" ; consumeItem každej debny (presný descriptor) ; outbox "delivering" ; haulDeliver { claim_id } (retry)
host: dedupe claim_id ; debny "delivered" ; tranža platby (granted / crates × reward_px, pomerná záloha) ; efekty (8)
pane: outbox "paid" → giveItem money (pravidlo rozdelenia pri firme) ; záznam preč
```

- **Čiastočné dodanie** je normálne (debny u dvoch hráčov, jedna stratená). Každá tranža platí pomerne; záloha sa vracia za každú dodanú debnu.
- Dodanie **po termíne** sa neprijme (zákazka `failed`, debny `void`); dodanie debny, ktorú hráč už skonzumoval v kroku pred uplynutím termínu, host prijme a vyplatí (vzor 02: tovar je preč, nikdy bez odmeny potichu).

### 6.3 Co-op

| Situácia | Správanie |
|---|---|
| Debny | ktokoľvek ich môže niesť a odovzdať; výplata ide podľa `accepted_by` (hráč: celá jemu; firma: pravidlo `own/pool/equal`, `trading-company.md` 9.2) |
| Jedna loď, viac hráčov | príchod hlási každý klient s debnami; host drží **jeden prepad na zákazku a systém** (7.2), takže všetci na lodi dostanú to isté okno; rozhoduje **prvá voľba** (host je sekvenčný), ostatným sa okno zmení na výsledok |
| Dve lode, rozdelené debny | prepad je na zákazku, nie na loď: keď prvá loď prepad vyrieši (boj, mýto), druhá letí voľne; keď ujde, čaká aj na druhú |
| Boj | všetci zo skupiny sa môžu pripojiť do tej istej instancie (uuid zo zákazky), nepriatelia sa škálujú ako v B0 |
| Colnica | osobná (existuje): každý hráč s debnami má vlastný hod |
| Hráč offline s debnami | zákazka beží na hodinách hosta; pri expirácii bez toho, aby bol držiteľ debien online ≥ 50 % okna, sa uplatní mierne pravidlo (9.2) |

---

## 7. Cesta a udalosti

### 7.1 Detekcia príchodu (klient, bez enginu)

- `sb2_haul_client` s aktívnou debnou kontroluje 1× za sekundu `celestial.currentSystem()` (iba na svete lode, `player.worldId()` začína `ClientShipWorld`); pri zmene systému a `celestial.flying() == false` pošle `haulTransit { v, uuid, system_key, ship_world, crates = [crate_id…], transit_id }`.
- `system_key` sa skladá rovnako ako `known_stations[*].system_key` (súradnice systému). Systém bez známej stanice sa tiež hlási (môže v ňom byť gang), host vráti `none`, ak v ňom nie je žiadny zdroj.
- Opakovanie pri `nil` z celestial (S7).

### 7.2 Hod prepadu (host, deterministicky)

```
zdroje(S)   = sb2_convoy_risk zdroje pre systém S (gang v území S, vojna frakcie vydavateľa so sférou stanice v S alebo susednej,
              blokáda S) + customs_patrol (7.5) ; base = 0
p_sys(S)    = min(max_intercept (0,6), 1 − Π (1 − p_i × haul_mult_i)) × mitigácia(S)
mitigácia   = 0 ak rozkaz flotily Eskorta kryje trasu A → B alebo Stráž systému S (player-power 10.1)
              0,5 ak Hliadka firmy v S ; 1 inak
roll        = sb2_prng.unit(world_seed, "haul_intercept", job_id, S)
kind        = podľa mainSource(S): gang → gang_ambush, war → raider_attack, blockade → blockade_picket, customs → customs_patrol
```

Pravidlá:

- **Jeden hod na (zákazku, systém).** Odlet a návrat hod neopakujú; prepad „čaká“. Opakovaný skok dovnútra a von je zbytočný a hráč to vie z karty.
- `risk_at_source = false` (default): v systéme zdroja A sa nehádže (práve ste naložili pod ochranou stanice). Medzisystémy, ktoré hráč sám navštívi s debnami, sa hádžu rovnako ako cieľ.
- Strop `max_intercepts_per_job` 2: tretí systém s rizikom sa už nehádže (večerná slučka nesmie byť reťaz prepadov).
- Riziko sa **zmrazí pri prijatí** pre cieľ (karta), pri hode sa použije `min(zmrazené, aktuálne)` – ako konvoje 3.1: hráč pri prijatí vidí najhorší prípad; oslabený gang alebo koniec vojny riziko zníži a okno to povie.
- Bez zdroja (`p_sys = 0`) nič. Žiadny prepad „zo smoly“.

### 7.3 Výzva hráčovi

| Kanál | Obsah |
|---|---|
| Rádio | „Kontakt! Steel Snakes (piráti, sila 93 %) vás zachytili pri Fenrir. Žiadajú náklad.“ / pri `none` a `p_sys > 0`: „Fenrir: bez kontaktu (riziko bolo 34 %).“ |
| Okno `sb2_haul_intercept` | hlavička útočníka, dôvod (riadky rizika), náklad na lodi, voľby s cenou a následkom (7.4); okno sa nedá zavrieť bez voľby, Esc ho po 5 s otvorí znova (vzor colnice 4.7); odlet zo systému = voľba „Odletieť“ |
| Kontakt v navigácii (voliteľné, `contact_object`) | objekt `sb2_contact_haul_<kind>` so zadaným uuid, meno „Steel Snakes · prepad“; Deploy Mech pri ňom vedie do tej istej instancie (S1/S1b/S2'); vypnuté, kým nie je F50 (S8) |
| Deník | `haul.intercepted` (s = 2) s príčinou = záznam hlavného zdroja |

### 7.4 Druhy udalostí a voľby

**`gang_ambush` (prepad gangu)** a **`raider_attack` (nájazdníci frakcie vo vojne s vydavateľom)**:

| Voľba | Čo sa stane | Pixely | Náklad | Iné následky |
|---|---|---|---|---|
| **Brániť sa** | priamy skok do instancie `sb2_enc_dock` („vtiahli vás do doku“), druh stretnutia `haul_ambush` (7.7) | 0 | výhra: nič; prehra: stratíte `ceil(crates_here × loss_share 0,5)` | výhra: gang `ranks −1` (external, spoločný strop s hliadkou a eskortou) + 1 bod fámy; pri `raider_attack` útočník −20, vydavateľ +10 |
| **Zaplatiť mýto** | prepad vyriešený, letíte ďalej | `toll = round(reward_px × toll_pct (0,5) × (0,5 + sila))`, napr. 768 × 0,5 × 1,43 = **549 px** | nič | gang dostane `toll_points +1` (3 body = `ranks +1` v dennom kroku; karta: „vaše mýto financuje Steel Snakes“); pri dôvere gangu (smuggling 7.4) +2 |
| **Odhodiť časť nákladu** | vyhodíte `dump_crates` (1 pri ≤ 4 debnách, 2 pri 5–6) | 0 | −N debien (záloha za ne prepadá) | cieľ: cenový event `haul_lost` ako `convoy_lost` (strop +10 %); gang `toll_points +2`; v H3 odhodený náklad = vrak `wreck_haul` (33) |
| **Odletieť** | skok preč; prepad ostáva otvorený `hold_days` (1 deň = 30 min) a potom sa útočníci stiahnu (`haul.intercept_expired`) | 0 | nič | termín beží; odovzdanie je do vyriešenia alebo stiahnutia zablokované (7.6); návrat so skupinou alebo flotilou je legitímna taktika |

**`blockade_picket` (blokádna hliadka, iba `blockade_run` a náklad kategórií `blockade_cargo`)** – pravidlá `smuggling.md` 6.2–6.3, presunuté z príchodu na stanicu do príchodu do systému pre debny (jeden blokádny bod na príchod; colnica stanice potom blokádny bod pre tieto debny nerobí):

| Voľba | Následok |
|---|---|
| Odovzdať | konfiškácia blokádnych debien (záloha za ne **vrátená**: politika, nie vaša chyba), blokujúci `blockade_intercept` −10 |
| Podplatiť | šanca `smuggling.md` 4.5 podľa úrovne u blokujúceho; neúspech = konfiškácia + pokuta × 1,5 |
| **Prerazit** | H0: prejdete, blokujúci `blockade_breach` −30, `marked` 5 dní (`smuggling.md` 6.3). H1: navyše voľba „Prerazit bojom“ (instancia, výhra bez `marked`, iba −30; prehra = konfiškácia polovice) |
| Odletieť | ako vyššie |

**`customs_patrol` (colná hliadka v systéme, H2)** – iba ak debny obsahujú kontraband u vlastníka sféry S (zásielka gangu, vojnový režim pre náklad cudzej frakcie). Okno a voľby sú **okno colnice** (`smuggling.md` 4.5: zaplatiť / podplatiť / odmietnuť); „odmietnuť“ = boj s hliadkou v instancii (`haul_ambush` so súpiskou frakcie) namiesto colníkov na stanici, alebo odlet. Hliadka nahrádza colnicu stanice pre debny v tom istom príchode (7.5).

### 7.5 Colnica na stanici (existuje, iba rozšírenie manifestu)

- Sken `sb2_customs_scan` pridá riadky `k = "haul"` pre debny v inventári: `{ crate_id, item, count, issuer, contraband }`.
- `sb2_customs_rules` ich vyhodnotí ako `count × item` s pravidlom **dokladov**: debna, ktorej `issuer` je vlastník stanice, je vždy čistá („náklad s doklady Floranov“). Debna cudzej frakcie môže byť kontraband podľa dynamického pravidla (`war_regime`: palivo pre Apexov na floranskej stanici počas vojny) – emergentné a vopred na karte.
- Konfiškovaná debna = stav `seized` u hosta (záloha za ňu prepadá, pokuta podľa colnice). Debna `contraband = true` (zásielka gangu) má `p_find` ako nádoba tier 1 (0,60), kým ju hráč nedá do zapečatenej nádoby (`smuggling.md` 5.1).
- **Nikdy dve kontroly za jeden príchod na rovnakú vec:** ak colná hliadka (7.4) alebo blokádny bod v systéme S debny už skontrolovali, host pri `customsArrival` na stanici v S do `inspected_window_seconds` (600) debny z manifestu vynechá (`cleared_crates`).

### 7.6 Zablokované odovzdanie

Kým má zákazka otvorený prepad v cieľovom systéme B, host `haulDeliverClaim` odmietne s dôvodom `intercept_open` („Steel Snakes čakajú pri Fenrir: vyrieš prepad alebo počkaj, kým sa stiahnu (do 0:24)“). Je to jediný „zákaz“ v návrhu a má odpočet. Bez toho by sa prepad dal obísť beamom na stanicu (Lua nevie beam zakázať; F-H2 je voliteľná kozmetika).

### 7.7 Boj `haul_ambush` (jadro `sb2_encounter`, H1)

| Prvok | Hodnota |
|---|---|
| Druh | `haul_ambush` v `sb2_encounter.config:kinds` (aditívne), `mode: waves` |
| Šablóna | `sb2_enc_dock` (B0); od B1 `sb2_enc_convoy` s nákladnou loďou vydavateľa ako „vaším nákladom“ |
| uuid | `sb2_prng.hash(world_seed, "haul", job_id, S)` → všetci zo skupiny v jednej instancii |
| Vstup | tlačidlo Brániť sa → `encounterJoin` → `player.warp(InstanceWorld:…, "beam")`, alebo mech (`player.canDeploy()`) |
| Obtiažnosť | `d = p_sys / max_intercept`; `waves = 2 + ceil(d)` (2–3, kratšie než eskorta), rozpočet a co-op škálovanie z B0 5.1; súpiska podľa `mainSource` (B0 5.2: gangmember s klobúkom gangu, raideri frakcie, fallback `bandit`) |
| Integrita | moduly nákladu = debny na lodi (`crates_here`, max 6 modulov); výhra = vlny preč a integrita > 0 |
| Výsledok | `won` → prepad vyriešený, nič sa nestratí; `failed` → `loss_share` debien (host vyberie z `crates_here` podľa `crate_id`, deterministicky) → stav `lost`; `abandoned` (všetci odišli, grace 180 s) → prepad ostáva otvorený ako pri Odletieť |
| Okno | žiadne `join_close` viazané na denný krok: prepad nie je udalosť galaxie s termínom dňa, iba zákazky; boj končí najneskôr `max_duration_seconds` (360) |
| Korisť | `dropPools` prázdne (B0); žiadne farmenie prepadov |

---

## 8. Výsledky, odmeny a efekty v galaxii

### 8.1 Tabuľka

| Výsledok | Hráč | Vydavateľ / FIS | Ekonomika | Gang | Deník |
|---|---|---|---|---|---|
| doručené (všetky debny) | `reward_px` + celá záloha; reputácia `haul` +25 u vydavateľa | external vplyv vydavateľa +0,005 na B (`haul:<id>`) | hook-inbox B: `regional_event` `haul_supply`, `magnitude = −min(0,15, 0,08 × count / baseline)`, 3 dni, dôvod „−8 % preprava Miro (Florani)“; `sb2_supply` relief ako príchod konvoja; zmluva 02 na ten item na B sa zmenší (konkurencia, vzor 6.1) | – | `haul.delivered` |
| čiastočne (niektoré stratené / skonfiškované) | pomerná odmena a záloha za dodané | pomerný vplyv | pomerný `haul_supply` | – | `haul.delivered` + `haul.cargo_lost` |
| prepad: výhra v boji | – | útočník −20 (vojna) | – | `ranks −1` + fáma | `haul.ambush_won` |
| prepad: mýto | −mýto | – | – | `toll_points +1` | `haul.toll_paid` |
| stratené debny (boj, odhodenie) | záloha za ne prepadá (pri prehre v boji iba `lost_fight_forfeit` 0,5: bránili ste sa) | – | B: `haul_lost` +cena (strop +10 %), dôvod „+6 % náklad pre Fenrir prepadnutý (Steel Snakes)“ | `toll_points +2` | `haul.cargo_lost` |
| expirácia / vzdanie | záloha prepadá (9) | reputácia `haul_failed` −15 | nič (náklad nedorazil) | – | `haul.failed` |

Zdroj A: pri prijatí `regional_event` `haul_departure` na A (malý odchodový efekt ako konvoj, `trade-flow-v01.md` 2.1), aby náklad „odišiel“ zo skladu A.

### 8.2 Reputácia (nové zdroje v `sb2_reputation.config:sources`, `add` patch)

| Id | Udalosť | Komu a koľko | Denný strop | Strop zdroja |
|---|---|---|---|---|
| `haul` | doručenie | vydavateľ +25 × podiel dodaných debien | +60 | +699 (Ctený) |
| `haul_failed` | expirácia alebo vzdanie po odlete | vydavateľ −15 | −30 | – |
| `haul_fight` | výhra nad nájazdníkmi frakcie | útočník −20, vydavateľ +10 | ±40 | – |

Blokáda a colnica používajú existujúce zdroje (`blockade_intercept`, `blockade_breach`, `customs_*`). Podiel skupiny (`party_share`) platí.

### 8.3 Záloha: kam ide

- Vrátená → hráčovi (alebo do `pool` firmy, riadok `deposit_return`).
- Prepadnutá → **sink** (zmizne z ekonomiky), riadok knihy `deposit_forfeit` pri firme. Nedostáva ju vydavateľ ani gang (žiadne tiché prevody medzi systémami).

---

## 9. Zlyhanie, vzdanie, expirácia

### 9.1 Stavy zákazky

```
open → reserved → accepted → (in_transit) → completed | partial | failed | abandoned
  └→ expired (nikto neprijal)      accepted → cancelled (vrátené na A v cancel_grace)
```

| Stav | Vstup | Záloha | Debny |
|---|---|---|---|
| `completed` | všetky nie-stratené debny dodané | vrátená za dodané | `delivered` |
| `partial` | termín uplynul, časť dodaná | za dodané vrátená, zvyšok prepadá | zvyšok `void` |
| `failed` | termín uplynul, nič nedodané | prepadá (výnimka 9.2) | `void` |
| `abandoned` | hráč/firma „Vzdať sa“ v karte | na stanici A s debnami: 50 % späť; inde: prepadá | `void` |
| `cancelled` | vrátenie na A do `cancel_grace_seconds` | celá späť | vrátené |

### 9.2 Mierne pravidlá (no silent failures, férovosť v co-ope)

- Ak držiteľ debien (podľa posledného hlásenia) nebol počas okna online aspoň `min_online_share` 0,5, pri `failed` sa vráti `offline_refund` 0,5 zálohy a reputácia sa nemení (hráč nemohol konať; vzor `escort_no_show` iba pri aktívnom hráčovi).
- Cieľová stanica zanikne (strop staníc, reset sveta) → `cancelled`, záloha späť celá, debny `void`.
- Item nákladu zmizne z FU (update) → zákazka pokračuje (debna nesie iba meno), efekt na cenu sa preskočí s warn raz.
- Zmena vlastníka B počas cesty → zákazka platí; karta a colnica použijú nového vlastníka (doklady pôvodného vydavateľa už nemusia chrániť; okno to povie).

---

## 10. Väzby na ostatné systémy

| Systém | Čo preprava číta | Čo píše | Ako |
|---|---|---|---|
| Nástenka Q0 | – | adaptér `src = "haul"`, obálka karty (10.1) | `sb2_haul_host:cards(universe, day)` vzor `sb2_orbital_host:cards` |
| Trade flow / DPS | trasy, exporty, availability, konvoje (`lost`, `delayed`) | `haul_departure`, `haul_supply`, `haul_lost` do hook-inboxu; relief v `sb2_supply` | existujúce `prepareDelivery` / `commitDelivery` |
| Zmluvy 02 | otvorené zmluvy na B (duplicita, konkurencia) | zmenšenie zmluvy doručením ako konvoj | čistá funkcia v `sb2_contract_board` (aditívna) |
| `sb2_convoy_risk` | zdroje rizika systému | – | nová čistá funkcia `forSystem(S, ctx)` nad existujúcimi zdrojmi |
| Colnica (32) | pravidlá, okno | riadky `haul` v manifeste, `cleared_crates`, `seized` debien | rozšírenie `sb2_customs_scan` a host |
| Gangy (27) | územie, sila | `ranks −1` (boj), `toll_points` (mýto, odhodenie) | external report `gangReport`, spoločný strop |
| Reputácia (05) | úroveň u vydavateľa (trieda) | zdroje 8.2 | `rep:queue` |
| Firma (24) | rola, `pool`, pravidlo rozdelenia | `deposit_hold/return/forfeit`, `haul_pay` riadky knihy | existujúce operácie pokladnice |
| Flotila (34) | rozkazy Eskorta/Stráž/Hliadka | – | mitigácia 7.2 |
| `sb2_encounter` (B0) | jadro boja | druh `haul_ambush` | config + výsledok → `sb2_haul_host` |
| Orbitálne udalosti (33) | – | H3: odhodené debny → `wreck_haul` s uzlami tých istých FU itemov | nový trigger `haul_dump` |
| Deník, klebety | príčiny | typy 11.6; klebety „na trase do Fenrir prepadávajú kuriérov“ | `sb2_event_log.append`, `sb2_gossip.config` |

### 10.1 Karta na nástenke

```
[PREPRAVA] Obväz ×200 (4 debny) · Kepler Relay → Fenrir Hub               vydáva: Florani
Prečo: konvoje sa trase vyhýbajú (riziko 34 %) · Fenrir: lieky 0,31 dostupnosť od d.149    [denník #1902]
Riziko: Fenrir 34 % (Steel Snakes 22 % · vojna Apex–Floran 12 %) · colnica Fenrir: náklad s doklady Floranov
Po splnení: Obväz na Fenrir −8 % na 3 dni · Florani +25 · vplyv Floranov +0,5 %
Ak stratíte náklad: Fenrir +6 % · Steel Snakes silnejú · záloha za debnu prepadá
Bez zásahu: nedostatok liekov na Fenrir trvá (NPC konvoj najskôr d.152)
Odmena 768 px · záloha 1 500 px (vrátená pri dodaní) · termín d.151 (1 h 02 min hrania)
[Prijať] [Pre skupinu] [Za firmu]          trieda: malá · od úrovne Neutrálny
```

---

## 11. Dátové štruktúry

Konvencie: `schema_version` v každom perzistentnom JSON, správy s `v`, migrácie cez `sb2_migrations` s backupom, aditívne polia bez bumpu (chýba = default, zlý typ = chyba).

### 11.1 Config `mod/configs/sb2_haul.config` (schema 1)

```json
{
  "schema_version": 1,
  "enabled": true,
  "limits": { "max_open": 6, "max_open_per_station": 2, "max_active_per_player": 1, "max_active_company": 2,
              "cooldown_days": 2, "closed_retention_days": 10, "state_max_bytes": 24576,
              "claim_ttl_seconds": 90, "cancel_grace_seconds": 300, "reconcile_seconds": 10 },
  "route": { "min_distance": 8, "max_distance": 60, "risk_at_source": false, "recent_days": 3 },
  "cargo": { "baseline_days": 2, "min": 20, "max": 400, "round_to": 10, "value_per_crate": 1500,
             "crates_min": 2, "crates_max": 6,
             "classes": [ { "id": "small", "max_value": 4000, "min_tier": "neutral" },
                          { "id": "medium", "max_value": 12000, "min_tier": "trusted" },
                          { "id": "large", "max_value": null, "min_tier": "honored" } ] },
  "reward": { "fee_pct": 0.08, "dist_w": 0.5, "risk_base": 0.6, "risk_mult": 2.0, "min_px": 200, "max_px": 5000,
              "deposit_pct": 0.25, "deposit_min": 150, "deposit_max": 4000, "lost_fight_forfeit": 0.5,
              "offline_refund": 0.5, "min_online_share": 0.5, "abandon_at_source_refund": 0.5 },
  "kinds": {
    "freight":      { "enabled": true, "priority": 10, "trigger": { "type": "route_gap", "max_level": 0.5, "min_risk": 0.10 },
                      "categories": ["food", "medicine", "fuel", "refined_metal", "advanced_component"], "duration_days": 2 },
    "blockade_run": { "enabled": true, "priority": 20, "trigger": { "type": "blockade", "min_event_days": 1 },
                      "categories": ["food", "medicine", "fuel"], "duration_days": 2 },
    "smuggle":      { "enabled": false, "priority": 15, "trigger": { "type": "gang_consignment" }, "from": "sb2_smuggling.config:contracts.smuggle" }
  },
  "intercept": {
    "max_intercept": 0.6, "max_per_job": 2, "hold_days": 1, "contact_object": false,
    "mult": { "gang": 1.0, "war": 1.0, "blockade": 1.0, "customs": 1.0 },
    "mitigation": { "fleet_escort": 0.0, "fleet_guard": 0.0, "fleet_patrol": 0.5 },
    "kinds": {
      "gang_ambush":    { "source": "gang",     "choices": ["fight", "toll", "dump", "leave"] },
      "raider_attack":  { "source": "war",      "choices": ["fight", "dump", "leave"] },
      "blockade_picket":{ "source": "blockade", "choices": ["surrender", "bribe", "breach", "breach_fight", "leave"] },
      "customs_patrol": { "source": "customs",  "choices": ["pay", "bribe", "resist_fight", "leave"] }
    },
    "toll_pct": 0.5, "dump_crates": [1, 1, 1, 1, 2, 2], "loss_share": 0.5,
    "toll_points_per_recruit": 3, "inspected_window_seconds": 600
  },
  "encounter": { "kind": "haul_ambush", "template": "dock", "waves_base": 2, "max_duration_seconds": 360 },
  "effects": { "supply_per_baseline": 0.08, "supply_max": 0.15, "lost_max": 0.10, "days": 3,
               "departure_magnitude": 0.03, "influence_issuer": 0.005 }
}
```

Známe `trigger.type`: `route_gap`, `blockade`, `gang_consignment`; známe voľby: `fight`, `toll`, `dump`, `leave`, `surrender`, `bribe`, `breach`, `breach_fight`, `pay`, `resist_fight`. Neznáma hodnota = chyba s názvom poľa, preprava sa nespustí, zvyšok modu beží. Voľba s bojom sa v okne ukáže neaktívna s dôvodom, kým `sb2_encounter` nie je zapnuté („boj príde s B0“). Extension mod pridá kategóriu alebo `kind` so známym triggerom patchom `add`.

### 11.2 Universe stav `sb2_haul_state` (schema 1, mod storage, samostatný kľúč)

```json
{
  "schema_version": 1,
  "next_seq": 18,
  "jobs": {
    "hl_0017": {
      "kind": "freight", "sig": "route:kepler_relay>fenrir_hub|medicine", "status": "accepted",
      "src_station": "kepler_relay", "src_system": "system_98_402_3",
      "dest_station": "fenrir_hub", "dest_system": "system_120_455_7",
      "issuer": "floran", "class": "small", "tier": 4,
      "cargo": { "item": "bandage", "count": 200, "value_px": 6000 },
      "crates": { "cr_0017_1": "held", "cr_0017_2": "held", "cr_0017_3": "delivered", "cr_0017_4": "lost" },
      "reward_px": 768, "deposit_px": 1500, "deposit_state": "held",
      "risk": { "dest": 0.34, "lines": [ { "src": "gang", "p": 0.22, "ref": "g_0003" }, { "src": "war", "p": 0.12, "ref": "apex" } ] },
      "posted_day": 149, "expires_offer_day": 151, "accepted_clock": 266100.0, "deadline_day": 151,
      "accepted_by": { "uuid": "9f3c…", "name": "Miro", "company": false }, "party": ["9f3c…", "a71b…"],
      "intercepts": {
        "system_120_455_7": { "kind": "gang_ambush", "roll": 0.21, "p": 0.34, "state": "resolved", "choice": "fight",
                              "result": "failed", "crates_here": ["cr_0017_1", "cr_0017_2", "cr_0017_4"],
                              "lost": ["cr_0017_4"], "encounter_id": "en_0051", "hold_until_clock": null }
      },
      "paid": { "px": 192, "deposit_returned": 375 },
      "why": { "key": "haul.why.route_risk", "params": { "pct": 34, "level": 0.31, "since": 149 },
               "chain": [ { "log_uid": "u_3f9c_e1", "n": 1902 } ] },
      "online": { "9f3c…": 1580 }, "log_n": 1911
    }
  },
  "claims": { "c_9f3c_0031": { "job_id": "hl_0017", "type": "deliver", "crate_ids": ["cr_0017_3"], "expires_clock": 266990.0 } },
  "delivered_ring": ["c_9f3c_0030"],
  "cooldowns": { "freight|fenrir_hub": 152 },
  "gang_toll_points": { "g_0003": 2 },
  "pending_external": [ { "id": "haul:hl_0016", "station_id": "fenrir_hub", "faction": "floran", "delta": 0.005 } ],
  "stats": { "posted": 17, "accepted": 11, "completed": 7, "partial": 2, "failed": 1, "intercepts": 6, "fights": 3, "tolls": 2 },
  "migration_history": []
}
```

| Pole | Účel |
|---|---|
| `crates` | jediný zdroj pravdy o stave každej debny (`held`, `delivered`, `lost`, `seized`, `void`) |
| `intercepts` | jeden záznam na systém: hod, druh, stav (`open`, `resolved`, `expired`), voľba, výsledok, debny v systéme |
| `online` | sekundy online držiteľov počas okna (pre 9.2), hlásené klientom pri zmierení |
| `gang_toll_points` | body z mýta a odhodenia, spracuje denný krok (`ranks +1` za každé 3) |
| `delivered_ring` | dedupe claimov (256) |

**Rozpočet:** zákazka ~900 B, 6 ponúk + 6 aktívnych + 10 uzavretých ≈ 20 KB, strop 24 KiB (`sb2_storage.estimateJsonSize`); nad stropom sa mažú najstaršie uzavreté s warn.

### 11.3 Item a player property

- `items/sb2_haul_crate.item`, `items/sb2_haul_crate_void.item` (11.1 parametre debny v 5.2).
- Player property `sb2_haul_player` (schema 1): `{ schema_version, active = [job_id], outbox = [ { claim_id, job_id, type = accept|deliver, state, deposit_px?, crate_ids?, tries, next_try_clock, payout? } ], last_system, intercept_open = { job_id, system_key }? }`, strop outbox 8. Nečitateľná property: error v logu, neprepíše sa, prijímanie a odovzdanie sa pre session vypne (karta to povie).

### 11.4 Správy (protokol `v = 1`)

| Správa | Kto → kto | Odpoveď |
|---|---|---|
| `sb2.universe.haulAccept { v, job_id, for_company, claim_id, uuid, name }` | pane → host | `{ ok, deposit_px, crates, spec }` / `{ ok = false, reason = closed|class|rep|limit|funds|disabled }` |
| `sb2.universe.haulAcceptDone { v, claim_id }` / `haulRelease { v, claim_id }` | outbox → host | `{ ok, crates }` / `{ ok }` |
| `sb2.universe.haulCrates { v, job_id }` | klient → host | `{ ok, crates = [{ crate_id, state }] }` |
| `sb2.universe.haulTransit { v, uuid, job_ids, system_key, ship_world, crates, transit_id }` | klient → host | `{ ok, results = [{ job_id, result = none|clear|intercept, intercept? = { kind, attacker, lines, choices, costs, hold_until } }] }` |
| `sb2.universe.haulChoice { v, job_id, system_key, choice, claim_id }` | okno → host | `{ ok, outcome, consume = [crate_id], px, encounter? = { id, warp } }` / `{ ok = false, reason = already_resolved(by) }` |
| `sb2.universe.haulChoiceDone { v, claim_id, consumed, px_paid }` | outbox → host | `{ ok, result = accepted|duplicate }` |
| `sb2.universe.haulDeliverClaim { v, job_id, station_id, crate_ids, claim_id }` | pane → host | `{ ok, granted, unit_px, deposit_unit }` / `{ ok = false, reason = wrong_station|intercept_open|late|unknown_crate }` |
| `sb2.universe.haulDeliver { v, claim_id }` | outbox → host | `{ ok, result = accepted|duplicate, payout, deposit_back, remaining }` |
| `sb2.universe.haulAbandon { v, job_id, at_station }` | pane → host | `{ ok, refund_px }` |
| `encounterResult` (B0) s `kind = "haul_ambush"` | director → host | existujúce; `sb2_haul_host` odberá výsledok |

Poradie pri platbe (mýto, úplatok): host vráti cenu → okno zapíše outbox → `consumeCurrency` → `haulChoiceDone` (retry). Voľba sa zapíše pri `haulChoice` (rozhodnutie je fakt, vzor colnice 13.5).

### 11.5 Zrkadlo (F4)

`h/<job_id>` (~250 B): `{ k, st, sa, ds, dsy, it, n, cr = { [crate_id] = stav }, rw, dp, dl, s, by, ic = { [system] = { k, s, hu } } }`. Aktívne + nedávne ≈ 4 KB. Klienti z neho robia zmierenie debien (5.4) a okno prepadu pre spoluhráčov.

### 11.6 Denník (`sb2_event_types.config`, blok `// haul`)

| `t` | `s` | `p` | Príčiny `c` |
|---|---|---|---|
| `haul.posted` | 1 | `src`, `dest`, `item`, `count`, `reward` | záznam signálu (strata konvoja, blokáda, gang) |
| `haul.accepted` | 1 | `player`, `dest`, `item` | `haul.posted` |
| `haul.intercepted` | 2 | `player`, `system`, `attacker`, `kind` (`enum`) | hlavný zdroj rizika |
| `haul.ambush_won` / `haul.toll_paid` / `haul.cargo_lost` | 2 / 1 / 2 | `player`, `attacker`, `crates`, `px` | `haul.intercepted` |
| `haul.delivered` | 2 | `player`, `dest`, `item`, `count`, `pct` (cena) | `haul.accepted` |
| `haul.failed` | 1 | `player`, `dest`, `delivered`, `crates` | `haul.accepted` |

Strop: `haul.intercepted` a výsledky najviac raz za (zákazka, systém); `haul.delivered` raz za (zákazka, deň). Prechod „bez kontaktu“ sa do Deníka nezapisuje (prezradil by trasy skupiny, vzor colnice 11.4).

### 11.7 i18n

`haul.title.<kind>`, `haul.why.*`, `haul.card.*` (riziko, po splnení, ak stratíte, bez zásahu, trieda, záloha), `haul.crate.*` (názov, popis, void), `haul.intercept.*` (hlavičky, voľby, ceny, výsledky, rádio), `haul.error.*`, `reason.haul_supply`, `reason.haul_lost`, `reason.haul_departure`, `rep.src.haul*`, `event.haul.*`, `company.ledger.haul_*`, vo všetkých troch balíkoch (en, sk, cs); existujúci test kontroluje zhodu kľúčov a placeholderov.

---

## 12. Kto čo vlastní (prehľad pre systems-coder)

| Modul / súbor | Kontext | Vlastní | Typ |
|---|---|---|---|
| `sb2_haul_config.lua` | čistý | validácia `sb2_haul.config` | nový |
| `sb2_haul_state.lua` | čistý | schéma, stropy, dedupe, migrácie, fail-closed | nový |
| `sb2_haul_rules.lua` | čistý | signály, výber, množstvo, debny, odmena, záloha, hod prepadu, voľby a ich následky, výsledky | nový |
| `sb2_haul_view.lua` | čistý | karta (obálka Q0), okno prepadu, riadky rizika, čas v hodinách hrania | nový |
| `sb2_haul_host.lua` | universe host | správy 11.4, `ctx.haul.afterFaction`, `cards`, odber `encounterResult`, external reporty, zrkadlo `h/` | nový |
| `sb2_haul_client.lua` | klient (player) | strážca nákladu: príchod do systému, zmierenie debien, outbox, online čas | nový |
| `interface/scripted/sb2_haul_intercept/` | ScriptPane | okno prepadu | nový |
| `items/sb2_haul_crate*.item`, `system_objects.config.patch` (`sb2_contact_haul_*`, voliteľné) | assety | debna, kontakt | nový |
| `sb2_convoy_risk` | čistý | `forSystem(S, ctx)` | rozšírenie |
| `sb2_job_envelope`, `sb2_job_panel`, `sb2_jobs.config` | čistý / pane | zdroj `haul`, tlačidlá Prijať / Za firmu / Vzdať sa / Odovzdať debny | rozšírenie |
| `sb2_customs_scan`, `sb2_customs_rules`, `sb2_smuggling_host` | klient / čistý / host | riadky `haul`, doklady vydavateľa, `cleared_crates`, `seized` | rozšírenie |
| `sb2_contract_board` | čistý | zmenšenie zmluvy doručenou prepravou | rozšírenie |
| `sb2_economy_day`, `sb2_supply` | čistý | `ctx.haul`, relief `haul_supply` | rozšírenie |
| `sb2_company_host` | host | `deposit_hold/return/forfeit`, `haul_pay` | rozšírenie |
| `sb2_encounter.config` (B0) | – | druh `haul_ambush` | rozšírenie (H1) |
| `sb2_reputation.config`, `sb2_event_types.config`, `sb2_gossip.config`, `lang/*.config` | – | zdroje, typy, klebety, texty | rozšírenie |

**Čo ostáva nedotknuté:** FU/vanilla FTL, palivo, navigácia, questy, FU obchod vesmírnej stanice, `merchant.lua`, ceny a recepty FU, DPS cenový model (iba nové regional eventy existujúcou cestou), FIS R1–R6 (iba `external`), pravidlá colnice (iba nové riadky manifestu).

---

## 13. Engine (návrh riadkov pre `docs/engine-fork.md` sekciu 3; doc sa tu needituje)

**H0 až H2 nepotrebujú žiadnu novú engine zmenu.** Používajú F4 (zrkadlo), F15 (tlačidlo u obchodníka), F16, F34 (mod storage), F41 (overený odosielateľ, odporúčané pre zálohy firmy), F42 (`player.saveToDisk` pre outbox zálohy a debien), F12 (smrti v boji cez B0). Voliteľne F49 (`warpMode` Beam pri kontakte, odstránenie kontaktu po výsledku), **F50 (odporúčané pred zapnutím `contact_object`)**, F51 (rádio s tlačidlom „Brániť sa“), F60 (odpočet „čakajú do 0:24“ pri kontakte v navigácii).

Najvyššie obsadené číslo pri písaní: F71 (`docs/quests-bosses-arenas.md`). Nové riadky sú označené **F-H1, F-H2**; navrhované čísla **F72–F73**, rozsah potvrdí koordinátor/autor pri zápise (paralelné dokumenty).

| # | Funkcia | Prečo Lua nestačí | Náročnosť | Upstream | Fáza |
|---|---|---|---|---|---|
| F-H1 (F72) | **FTL interdikcia**: universe/server hook pri štarte letu lode (`onShipFlight(shipOwnerUuid, from, to)`), ktorý smie let **prerušiť v systéme na trase** (najbližší známy systém k úsečke from–to v `interdiction_range`) s dôvodom; klient dostane udalosť `shipInterdicted { system, reason }` | FTL je engine; Lua vie iba zistiť príchod. Prepad „cestou medzi hviezdami“ (Elite interdikcia) sa bez toho nedá; jadro D ho nahrádza prepadom v cieľovom systéme | M–L | nie (herná logika modu) | H3, voliteľné |
| F-H2 (F73) | **Zámok beamu**: `player.setWarpLock({ reason, allowOwnShip = true, until })` zakáže beam/teleport na svety aktuálneho systému (nie na vlastnú loď ani FTL), kým je prepad otvorený; tooltip teleportéra ukáže dôvod | dnes sa prepad obchádza beamom na stanicu a mod to rieši odmietnutím odovzdania (7.6); fikcia „nepustia ťa k stanici“ je slabšia | S | možno | H1+, voliteľné (kozmetika) |

Test riadkov: **F-H1** gtest výberu systému na úsečke (žiadny v dosahu = let pokračuje, dva = najbližší k from), in-game skok A → B s gangom v systéme C na trase: loď vystúpi v C, rádio, okno prepadu; bez hooku sa let nemení. **F-H2** gtest zámku a `until`, in-game: počas otvoreného prepadu teleportér nepustí na stanicu, na vlastnú loď áno, po vyriešení zámok zmizne; reštart klienta zámok neprenesie (nepersistentné).

---

## 14. Výkon

| Miesto | Frekvencia | Cena |
|---|---|---|
| Strážca nákladu (klient) | 1 Hz iba s aktívnou debnou, iba na lodi | jedno porovnanie `currentSystem`; zmierenie raz za 10 s: O(debny ≤ 12) |
| `haulTransit` (host) | raz za príchod do systému s nákladom | `forSystem` O(zdroje ≤ 5) + O(aktívne zákazky hráča ≤ 2); < 0,05 ms |
| Voľba / odovzdanie / prijatie | pri akcii hráča | O(1) nad mapou, jeden flush cez dirty príznak |
| Denný krok `ctx.haul` | raz za ekonomický deň | O(trasy trade flow + blokády + aktívne zákazky) ≈ desiatky; < 0,3 ms, v rámci denného rezu 4 ms |
| Boj `haul_ambush` | iba v instancii s hráčmi | strop B0: ≤ 12 živých (+2/hráč, max 20), director 1 Hz; meranie F18 `/sb2 perf` |
| Zrkadlo | po zmene, throttle | ~250 B × aktívne zákazky |

Žiadny per-frame kód na serveri; okno prepadu `update` iba outbox. Každý `update` handler ostáva pod 1 ms na entitu.

---

## 15. Proti zneužitiu

| Zneužitie | Ochrana |
|---|---|
| Duplikovať debnu (chyba enginu, co-op trik) | každá `crate_id` sa prijme raz (stav u hosta); duplikát sa pri zmierení odstráni s riadkom v chate |
| Predať alebo použiť náklad | debna sa nedá otvoriť, `price 0`; tovar vo vnútri fyzicky neexistuje |
| Zbierať zákazky a nedoručiť (blokovanie nástenky) | záloha, `max_active_per_player` 1, termín 1–2 dni |
| Skákať dnu a von, kým prepad nepadne „nie“ | jeden hod na (zákazku, systém); otvorený prepad čaká |
| Obísť prepad beamom na stanicu | odovzdanie zablokované do vyriešenia alebo stiahnutia (7.6), F-H2 voliteľne |
| Podať debny kamarátovi na inej lodi | prepad je na zákazku, nie na loď |
| Nechať debny na lodi pri colnici | dovozná kontrola (smuggling 4.2) sa týka toho, čo nesiete; odovzdať sa dá iba z inventára, takže debny musia ísť cez colnicu |
| Farmiť boj prepadov | jeden boj na prepad, `dropPools` prázdne, `ranks −1` so spoločným stropom, odmena iba za doručenie |
| Vyrobiť si signál (vykúpiť cieľ, aby vznikla preprava) | odmena je poplatok za dopravu, nie marža na tovare; vlastný tovar hráč nevezie; denný strop odmien 6 |
| Vziať zákazku s triedou nad reputáciou cez kamaráta | trieda sa overuje u prijímateľa (alebo najvyššej úrovne člena firmy pri `for_company`: otázka 10) |
| Klamať hostovi (upravený klient) | trust-based co-op (vision.md): host overuje tvar, stav a stropy, nie pravdivosť inventára |

---

## 16. Edge cases a zlyhania (no silent failures)

| Prípad | Správanie | Trieda |
|---|---|---|
| `sb2_haul_state` poškodený / neznáma `schema_version` | fail-closed: preprava vypnutá, stav sa neprepíše, error; karta „Preprava je po chybe vypnutá, pozri log“; debny v inventároch ostanú (nič sa nemaže) | P1 |
| Chyba configu | jasná chyba s názvom poľa pri init, preprava sa nespustí, zvyšok modu beží | P1 |
| Výnimka v `ctx.haul` | `pcall`, deň sa dokončí a uloží, error s dňom | P1 |
| Hráč zaplatil zálohu, host nedostupný | outbox `paid`, retry `[5, 15, 60, 300]` s; po reštarte pokračuje; po 24 h hrania error a záznam ostane | – |
| Klient spadne medzi `consumeItem` debien a `haulDeliver` | outbox `delivering` → retry, dedupe `claim_id`; výplata presne raz (`paid` pred `giveItem`) | – |
| Voľba v okne prepadu a spoluhráč volí inak | host berie prvú; druhý dostane `already_resolved(by = Miro, choice = toll)` a okno ukáže výsledok | – |
| Boj `haul_ambush` a host reštart | B0 pravidlo: `running` stretnutie sa uzavrie ako `abandoned` → prepad ostáva otvorený (nič sa nestratí bez boja) | – |
| Hráč zomrie v boji | vanilla respawn na lodi (`disableDeathDrops` v instancii); debny ostali v inventári | – |
| Hráč zomrie na planéte s debnou (survival drop) | debna leží na zemi, dá sa zdvihnúť; ak sa stratí, zákazka skončí `partial`/`failed` | – |
| Debna predaná obchodníkovi alebo zahodená do lávy | zmierenie ju nenájde; pri expirácii `void` s riadkom „debna chýba“ | – |
| Cieľová stanica zanikne / item zmizne z FU | 9.2 | P2 |
| `celestial.currentSystem()` vráti `nil` | opakovanie o tick; bez systému žiadny `haulTransit` (nikdy prepad bez systému) | – |
| Kontakt v navigácii a odinštalovanie modu (S8) | `contact_object` default vypnuté; zapnúť až s F50 | P0 ochrana |
| Admin „Ďalší deň“ počas otvoreného prepadu | `hold_days` sa počíta v hodinách hosta; prepad môže expirovať, výsledok „útočníci sa stiahli“ | – |
| Zákazka za firmu, firma zanikne | záloha z `pool` sa vráti podľa pravidiel zániku firmy (`trading-company.md` 3.3), zákazka `cancelled` | – |
| Prekročený `state_max_bytes` | mažú sa najstaršie uzavreté, warn s počtom | – |

---

## 17. Fázy

| Fáza | Verzia | Obsah | Závislosti | Engine |
|---|---|---|---|---|
| **H0 – „Kuriér“** (najmenšia hrateľná) | v0.5+ | `freight` a `blockade_run`, debna, záloha a vydanie (outbox + F42), strážca nákladu, príchod do systému, hod prepadu, okno s voľbami **bez boja** (`toll`, `dump`, `leave`; blokáda `surrender`, `bribe`, `breach`), zablokované odovzdanie, odovzdanie na B, efekty (DPS, FIS, reputácia, zmluvy), colnica číta debny (doklady, `cleared_crates`), karta na nástenke, Deník, zrkadlo, „Za firmu“ (záloha z poolu) | nástenka Q0, colnica A, `sb2_convoy_risk`, reputácia 05, firma C1 – **overené v hre** (brzda z `CLAUDE.md`) | žiadny |
| **H1 – „Prepad“** | v1.0 | voľba `fight` / `breach_fight`: druh `haul_ambush` nad `sb2_encounter` (šablóna `dock`), co-op boj, strata debien pri prehre, `haul_fight` reputácia; voliteľne kontakt v navigácii (po F50) a F51 | H0, **eskorta B0** (jadro stretnutí) a W0 (`sb2_wave_core`) | žiadny (F50 pred kontaktom) |
| **H2 – „Podsvetie“** | v1.0 | zdroj `gang` (27): prepad gangu s gangmembermi, mýto financuje gang (`toll_points`), výhra `ranks −1` + fáma; `smuggle` ako druh prepravy (zlúčenie so `smuggling.md` 9, `contraband` debny, `p_find`); `customs_patrol` v systéme | H1, gangy 27, pašovanie fáza C | žiadny |
| H3 – „Cestou“ | v1.0+ | F-H1 interdikcia počas skoku, F-H2 zámok beamu, odhodený náklad ako vrak `wreck_haul` (33), rozkaz flotily „Sprevádzaj prepravu“ (mitigácia podľa hráčovej trasy, nie iba A–B), poistka debien (10) | H2, orbitálne O1, flotila P2/P3 | F-H1, F-H2 |

**Poradie a paralelná práca:** H0 sa dá robiť hneď po overení Q0 a colnice v hre a **súbežne** s jadrom B0 eskorty (iný agent, iné moduly; styčný bod je iba druh `haul_ambush` v configu B0). H1 je bod, kde preprava naplní Marekovu vetu naplno; ak B0 príde skôr než H0, poradie sa dá zlúčiť do jedného míľnika „H0+H1“.

Bez gangov (27) je v H0/H1 zdrojom prepadu vojna (`raider_attack`) a blokáda (`blockade_picket`); prepad gangu (hlavná fantázia) príde s H2. Preto je gangy 27 v poradí hneď po B0 (otázka 1).

---

## 18. Otvorené otázky pre autora (s navrhnutou odpoveďou)

| # | Otázka | Návrh |
|---|---|---|
| 1 | Poradie: H0 bez boja ako prvý rez, alebo čakať na B0 a vydať H0+H1 spolu? | **H0 hneď** (hrateľné rozhodnutia, overí dátovú cestu, žiadny engine), B0 paralelne; gangy 27 zaradiť hneď po B0, lebo prepad gangu je jadro nápadu |
| 2 | „Cestou“ = príchod do systému (jadro D), interdikcia počas skoku až s enginom (F-H1)? | **áno**; jadro funguje s vanilla FTL, F-H1 je voliteľná nadstavba v H3 |
| 3 | Pásmo vzdialenosti prepravy 8–60 jednotiek (vlastné, nie `max_route_distance` 4)? | **áno**, kalibrovať `/sb2 sectors stats` (S0 pomenovaných sektorov); cieľ: typická zákazka = 1 skok s bežným palivom FU lode tieru 2–4 |
| 4 | Náklad ako zapečatená debna (item s manifestom), nie skutočné FU itemy? | **áno** (5.1); skutočný tovar ostáva zmluvám 02 |
| 5 | Zlúčiť zásielku gangu (`smuggling.md` 9) do prepravy ako `kind = "smuggle"` s jednou debnou a jedným strážcom? | **áno** v H2; `sb2_smuggled_package` sa nevytvorí, pravidlá výsledkov ostávajú zo `smuggling.md` 9.3 |
| 6 | Záloha 25 % hodnoty (150–4 000 px), prepadnutá záloha je sink? | **áno**; firma platí zo `pool` |
| 7 | Smie hráč debnu **otvoriť** a náklad ukradnúť (X4/Elite)? | **nie v H0–H2**; v1.0+ ako voľba s dôsledkami (záloha prepadá, vydavateľ −60, notorieta +10, tovar 50 % počtu), iba ak playtest ukáže chuť |
| 8 | Jeden hod na (zákazku, systém) a prepad „čaká“ `hold_days` 1; odovzdanie je dovtedy zablokované? | **áno**; čakanie je legitímna voľba s cenou času, karta ukazuje odpočet |
| 9 | Čísla: poplatok 8 % hodnoty × vzdialenosť × riziko (200–5 000 px), mýto 50 % odmeny × (0,5 + sila), strata 50 % debien pri prehre, odhodenie 1–2 debny? | **áno** ako štart; cieľ playtestu: každá voľba je aspoň raz za večer tá najlepšia |
| 10 | „Za firmu“: trieda sa overí podľa najvyššej úrovne člena, alebo podľa toho, kto kliká? | **podľa toho, kto kliká** (jednoduché, čitateľné); reputácia firmy ako celku je v1.0 téma (`trading-company.md` 7) |
| 11 | Text debny v jazyku prijímateľa (co-op so zmiešanými jazykmi ukáže spoluhráčovi cudzí jazyk)? | **áno** zatiaľ, zapísať do `KNOWN_ISSUES.md` (P3); riešenie s F28 (lokalizované texty `{ key, args }`) |
| 12 | Colnica: debna s doklady vlastníka stanice je vždy čistá? | **áno**; cudzia frakcia podlieha dynamickým pravidlám (vojnový režim), čo je zámerné napätie |
| 13 | Blokádny bod pre debny v systéme (nie na stanici) a jeden bod na príchod? | **áno**; pravidlá zo `smuggling.md` 6 bez zmeny, iba miesto; stanica ho potom pre tie debny nerobí |
| 14 | Kontakt v navigácii (`sb2_contact_haul_*`) vypnutý, kým nie je F50? | **áno**; okno + rádio stačia, kontakt je diegetické vylepšenie |
| 15 | Engine F-H1 (interdikcia) a F-H2 (zámok beamu): zapísať ako voliteľné? | **áno**, čísla F72–F73 potvrdí autor; žiadny nie je podmienkou H0–H2 |
| 16 | Číslo feature | **rozšírenie 02 (nástenka) + nová feature 36 „Preprava“** (modul `sb2_haul`); koordinátor overí voľné číslo v roadmape |

---

## 19. Test plan

### 19.1 Unit testy (`mod/tests/sb2_haul_test.lua`, `python3 tools/run_lua_tests.py`, Lua 5.1/5.3/5.4)

1. Config: platný prejde; neznámy `trigger.type`, neznáma voľba, `crates_min > crates_max`, `deposit_pct` < 0, trieda bez `min_tier` = chyba s názvom poľa.
2. Signály: `route_gap` (availability 0,51 → nič, 0,49 + riziko 0,10 → kandidát; posledný konvoj `lost` → kandidát), `blockade` (1 deň), rovnaký systém A/B → nič, vzdialenosť mimo 8–60 → nič; otvorená zmluva 02 na (B, kategória) vyradí `freight`, nie `blockade_run`.
3. Výber: stropy (celkom, stanica, cooldown), jeden signál = jedna zákazka, determinizmus (rovnaký stav a seed = rovnaké id, item, počet, debny), catch-up 10 dní = nové iba v poslednom dni.
4. Hodnota a debny: príklad 4.4/4.5 (200 × 30 → 4 debny, 768 px, záloha 1 500); trieda podľa hodnoty; item bez FU ceny sa nevypíše.
5. Prijatie: trieda a reputácia, `max_active`, rezervácia TTL, firma zo `pool`, `cancel_grace` vráti celú zálohu.
6. Hod prepadu: `forSystem` s riadkami; `p_sys` cap 0,6; mitigácia eskortou (0) a hliadkou (0,5); jeden hod na (zákazku, systém) – druhý `haulTransit` vráti ten istý otvorený prepad; `max_per_job` 2; `min(zmrazené, aktuálne)`; `p = 0` → `none`.
7. Voľby: mýto (príklad 549 px), odhodenie (1 pri ≤ 4 debnách), odlet (`hold_until`), blokáda (surrender vráti zálohu za debny, breach → `blockade_breach` a `marked`), prvá voľba vyhráva, druhá `already_resolved`.
8. Zablokované odovzdanie pri otvorenom prepade v cieli; po `hold_days` odovzdanie prejde.
9. Odovzdanie: čiastočné tranže, pomerná odmena a záloha, dedupe `claim_id`, duplicitná `crate_id` odmietnutá, po termíne odmietnuté, konzumované pred termínom prijaté.
10. Efekty: `haul_supply` záporný a kumulatívny so stropom 0,15; `haul_lost` kladný so stropom 0,10; odchodový event na A; zmluva 02 zmenšená; external vplyv idempotentný.
11. Gang: `toll_points` 3 → `ranks +1` v dennom kroku; výhra boja → `ranks −1` so spoločným stropom.
12. Výsledok boja (simulovaný `encounterResult`): `won` → nič sa nestratí; `failed` → `ceil(crates_here × 0,5)` debien `lost` deterministicky; `abandoned` → prepad otvorený.
13. Stavy a mierne pravidlá: `partial`, `failed`, `abandoned` (50 % na A), offline držiteľ (`offline_refund`), zánik stanice → `cancelled`.
14. Colnica: riadky `haul` v manifeste, doklady vydavateľa = čisté, vojnový režim na cudzí náklad = kontraband, `cleared_crates` v okne 600 s, konfiškácia → `seized`.
15. Fail-closed: neznáma `schema_version` → vypnuté bez zápisu; výnimka v `ctx.haul` → deň dokončený.
16. Veľkosť: 22 zákaziek < 24 KiB; `h/<id>` < 300 B.
17. Denník a i18n: typy `haul.*` v registri s príčinami; všetky kľúče v en/sk/cs so zhodnými placeholdermi.

### 19.2 In-game (autor, fork build v `C:\Users\rasti\sb2_engine`, hra pri inštalácii vypnutá)

1. (1 min) Log `[SB2_HAUL] running` bez `[Error]`; nástenka na stanici A ukáže kartu prepravy (admin „Vypísať testovaciu prepravu“ alebo Seed demo + vynútené riziko trasy) s riadkami Prečo, Riziko, Po splnení, Ak stratíte, Bez zásahu.
2. (2 min) Prijať: pixely −záloha presne raz, v inventári 4 debny s menom a cieľom; zabi proces po zaplatení (pred debnami) → po štarte debny prídu, záloha nie je stiahnutá dvakrát.
3. (3 min) Let do cieľového systému (vanilla FTL): pri riziku > 0 rádio a okno prepadu s útočníkom a riadkami; voľba Mýto → pixely −mýto, prepad vyriešený, Deník `haul.toll_paid`.
4. (3 min) Druhá zákazka: voľba Odletieť → skok preč a späť → ten istý prepad (žiadny nový hod); pokus odovzdať na stanici → odmietnuté s odpočtom; po 30 min hrania (alebo admin „Ďalší deň“) odovzdanie prejde.
5. (2 min) Odovzdanie u obchodníka (F15) alebo úradníka: debny zmiznú, výplata + záloha presne raz; do ~30 s terminál Trh na B ukáže „−X % preprava“ na tom iteme; Frakcie po dennom kroku posun vplyvu vydavateľa.
6. (2 min) Colnica: preprava paliva pre Apexov na floranskú stanicu počas vojny (admin vojna) → okno colnice s debnou v nálezoch; tá istá debna pre Floranov prejde („doklady“).
7. (3 min) Blokáda (admin): `blockade_run` → blokádna hliadka pri príchode do systému, „Prerazit“ → reputácia blokujúceho −30, `marked`; na stanici druhá blokádna kontrola tých debien nie je.
8. (co-op, 5 min) Dvaja hráči, debny rozdelené 2 + 2, jedna loď: obaja vidia to isté okno, prvá voľba platí, druhý dostane výsledok; odovzdajú na B každý svoje, výplata podľa pravidla firmy (pri „Za firmu“ záloha a výplata v knihe).
9. (H1, 8 min) Brániť sa: obaja v jednej instancii `sb2_enc_dock`, vlny podľa rizika, HUD integrita; prehra → 2 debny zmiznú pri zmierení s riadkom v chate, odovzdanie zvyšku platí pomerne; výhra → nič sa nestratí, `haul.ambush_won`.
10. (2 min) Duplikácia: admin `/spawnitem` s parametrami existujúcej debny → pri zmierení odstránená, pri odovzdaní odmietnutá.
11. (1 min) Odolnosť: poškodiť kópiu `sb2_haul_state` → error v logu, preprava vypnutá, ekonomika beží, súbor sa neprepíše, debny v inventári ostanú.
12. Výsledky: `python3 tools/local_dev.py results` (počty zákaziek a prepadov, čas `haulTransit` < 0,05 ms, denný krok < 0,3 ms navyše, `/sb2 perf` v boji ≥ 55 TPS).

### 19.3 Sondy pred kódom

| Sonda | Otázka | Kedy |
|---|---|---|
| H-P1 | `celestial.currentSystem()` v player skripte na lodi sa po FTL zmení spoľahlivo a `celestial.flying()` vráti `false` po príchode (aj pri prílete do systému bez planét) | pred H0 |
| H-P2 | item s parametrami `shortdescription`/`description` ukáže text inštancie v inventári a tooltipe; `maxStack 1` s rôznymi parametrami sa nestohuje | pred H0 |
| H-P3 | `player.itemsWithTag("sb2_haul_crate")` vráti descriptory s parametrami (aj z akčnej lišty) a `consumeItem` presného descriptora zoberie práve jednu debnu | pred H0 (spolu so smuggling P1) |
| H-P4 | obchodník s `price 0` itemom: dá sa debna predať a čo vráti TradeReport (aby zmierenie vedelo „predané“) | pred H0 |
| H-P5 | priamy skok do `sb2_enc_dock` z ScriptPane počas letu v systéme (nie na planéte) funguje a návrat je na loď (S2 z B0) | pred H1 |

---

## Status

- **Verzia**: v1 návrh
- **Dátum**: 2027-01-02
- **Fáza**: návrh, bez kódu; 16 otvorených otázok s navrhnutou odpoveďou (sekcia 18)
- **Podnet**: rozhovor veteránov (Marek: preprava vlastnou loďou s udalosťami cestou, slučky na jeden večer)
- **Cieľová release**: H0 v0.5+, H1–H2 v1.0, H3 v1.0+
- **Závislosti**: nástenka Q0, colnica fáza A, `sb2_convoy_risk`, reputácia 05, firma C1 (všetko kód, čaká in-game test); H1 jadro stretnutí B0 + W0; H2 gangy 27, pašovanie fáza C; H3 orbitálne O1, flotila P2/P3, F-H1/F-H2
- **Engine**: H0–H2 bez novej zmeny (F4, F15, F16, F34, F41, F42; F50 pred kontaktom v navigácii); voliteľné F-H1 (interdikcia), F-H2 (zámok beamu), návrh čísel F72–F73
- **Dotknuté docy pri schválení (zatiaľ nezmenené)**: `docs/quests-bosses-arenas.md` (zdroj `haul` na nástenke, tlačidlo Za firmu), `docs/smuggling.md` (9 → `kind = "smuggle"` prepravy, blokádny bod v systéme pre debny, riadky `haul` v manifeste), `docs/convoy-escort-b.md` (druh `haul_ambush`), `docs/gang-networks.md` (`toll_points`, `ranks −1` z prepadu), `docs/delivery-contracts.md` (zmenšenie zmluvy prepravou), `docs/trading-company.md` (riadky knihy `haul_*`, prijatie za firmu), `docs/faction-reputation.md` (zdroje `haul*`), `docs/event-log.md` (blok `// haul`), `docs/orbital-events.md` (H3 `wreck_haul`), `docs/engine-fork.md` (F-H1, F-H2, zapíše autor), `docs/roadmap.md` (feature 36), `KNOWN_ISSUES.md` (jazyk textu debny v co-ope)
