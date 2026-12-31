# Galaktický almanach (`sb2_almanac`) – Design Document (feature 15 Galactic Almanac, v0.5)

V termináli `sb2_market` pribudne **výhľad na 3 ekonomické dni**. Ukáže, ktoré konvoje sem idú a kedy dorazia, kde hrozí nedostatok, kedy môže skončiť alebo začať blokáda či vojna, akým smerom sa pohne cena každej položky na tejto stanici a aké je riziko prepadu konvojov. Každý riadok má dôvod a mieru istoty („o 2 dni dorazí konvoj z Keplera: −8 % uhlie, riziko prepadu 34 %“; „zásoby jedla klesajú, nedostatok o ~2 dni“). Celý výhľad platí s výhradou **„ak nikto nič neurobí“**: hráčsky obchod, eskorty, zmluvy a bounty ho menia a UI to hovorí.

Feature 15 z `docs/roadmap.md` (v0.5, „predpoveď na 3 dni z plánovaných konvojov a decay, najčistejší prejav transparent depth“) a `docs/planned-features-analysis.md` (riadok 15: čistý výpočet, jitter sa nezahŕňa).

Inšpirácia: X4 (obchodný počítač s očakávaným vývojom ponuky), Stellaris (každý odhad s rozpisom „prečo“, prahové hodnoty AI viditeľné), EVE (riziko trasy ako percento, nie ako istý výsledok).

Súvisiace: `docs/economy-system.md` (DPS, decay 3.5, jitter 3.6, availability 2.5), `docs/trade-flow-v01.md` (scheduler, inbox, 2.3, 2.6), `docs/influence-system.md` (R1–R6, `next_rule_preview`), `docs/convoy-escort.md` (fáza A: `sb2_convoy_risk`, odložený príchod 3.4), `docs/delivery-contracts.md` (prah nedostatku, predpoveď efektu na karte), `docs/faction-reputation.md`, `docs/price-history.md` (graf), `docs/industrial-chains.md` (`chain_input`, oneskorenie 1 deň), `docs/event-log.md`, `docs/terminal-ui.md`, `docs/coop-mirror.md`, `docs/engine-fork.md`.

## Out of scope tohto dokumentu

- **Predpoveď za hranicou 3 dní** okrem pravidlových odpočtov, ktoré FIS už dnes počíta (mier R1 najneskôr v deň X, koniec blokády). Žiadne „dlhodobé trendy“ ani štatistické modely.
- **Predpoveď správania hráčov.** Almanach nikdy nehádá, čo urobia hráči (obchod, zmluvy, eskorty, bounty). Predpokladá nulovú aktivitu a hovorí to.
- **Odhalenie náhodných hodov:** výsledok hodu prepadu (`sb2_convoy_risk.roll`), denný jitter ceny, výber položiek budúcich konvojov. Ukazujú sa pravdepodobnosti a pásma (sekcia 4).
- **Mapa galaxie s prognózou** (`docs/galaxy-map.md` to výslovne vylučuje, mapa ukazuje stav a vek dát).
- **Predpovede v okne obchodníka** (F15 tlačidlo, fáza C) a Trade Ledger PDA (roadmapa, v0.5+, fáza C).
- Zmena FU balansu, nový perzistentný stav, nové udalosti v denníku. Almanach je iba pohľad.

---

## 1. Ciele

| Cieľ | Princíp |
|---|---|
| Výhľad vzniká z **tých istých pravidiel**, ktoré bežia v dennom kroku (rovnaké funkcie, nie paralelný odhadový model) | Transparent depth, jedna pravda |
| Každý riadok má dôvod v rovnakom jazyku ako dôvody cien a mieru istoty (isté / pravdepodobné / možné) | Transparent depth |
| Náhodné časti sú pásmo alebo percento, nikdy konkrétny budúci hod | proti zneužitiu, férovosť |
| Výhľad je čestný: „ak nikto nič neurobí“, včerajšia predpoveď proti skutočnosti (fáza C) | Transparent depth, žiadna falošná istota |
| Žiadny výpočet per frame; universe časť raz za ekonomický deň rozložená po tikoch, cenová časť na klientovi pri otvorení | Performance < 1 ms |
| Nič sa neukladá (stav iba v pamäti hosta a panelu) | No silent corruption, žiadna migrácia |
| Prahy, horizont a texty v JSON so `schema_version` | Data-driven |
| Co-op: všetci vidia tú istú predpoveď (universe úroveň), výpočet raz pre všetkých | SP-first, co-op compatible |

**Nie je cieľom v0.5:** predpoveď pre stanice, ktoré hráč nikdy nenavštívil (fáza A ukáže iba aktuálnu stanicu a jej trasy), interaktívne „čo ak“ (fáza C+, otázka 11), predpoveď efektu reťazcov (20) nad rámec 1 dňa.

---

## 2. Čo už existuje a čo z toho vyplýva

| Súčasť | Čo dáva almanachu | Deterministické? |
|---|---|---|
| `sb2_trade_flow.scheduleDay` | konvoje na ceste (`arrive_day`, `items`, `magnitude`, `blocked_by`), plánovanie nových (trasy podľa dopytu) | áno; výber položiek a remízy trás cez `sb2_prng` (seed + deň + trasa) |
| `sb2_trade_flow.resolveArrivals` + `sb2_convoy_risk` | riziko zmrazené pri odchode, prepočet `min(zmrazené, aktuálne)` v deň príchodu, **hod** `roll(world_seed, convoy_id)` | riziko áno, hod je náhodný a **nesmie** uniknúť |
| `sb2_supply.stepStation` | dostupnosť kategórie: recovery 0,8, spotreba/výroba, `convoy_arrival_relief` 0,25, `convoy_departure_cost` 0,1, `blockade_drain` 0,05 | áno |
| `sb2_faction_rules.dayTick` | vplyv, R1–R6 bez PRNG; `f.next_rule_preview = { rule, var, op, value, day? }` už dnes | áno |
| `sb2_market_state.dayTick` / `advanceTo` | decay (faktor 0,85, aktívny zdroj neklesá do `expires_day`), reset tlaku, `rollDay` dostupnosti, **jitter** jednej náhodnej položky (amplitúda 0,05), pending events, recompute | všetko okrem jitteru je deterministický výpočet; jitter je z `hash(world_seed, station, day)` a **nesmie** uniknúť |
| `market_state.pending_events` | už doručené eventy s budúcim dňom (napr. príchody konvojov bez rizika sú v inboxe od odchodu) | áno, sú „isté“ |
| `universe.station_inbox` / `station_event_inbox` | eventy pre stanicu, ešte nedoručené | áno |
| `sb2_price_history` + `sb2_price_graph` | graf 20 dní, značky, canvas 472 × 71 | – |
| Zrkadlo F4 `c/<id>` | konvoje (bez položiek) s rizikom `k`, dôvody `rs` | – |
| Universe host (F2) | jediné miesto, kde sú naraz universe stav aj faction state | – |

**Dôsledky:**

1. Universe časť (konvoje, dostupnosť, FIS) sa dá **presne prehrať** tými istými funkciami na kópii stavu. Jediné náhodné miesto v universe kroku je hod prepadu (a výber položiek/remízy plánovača, ktoré sú síce deterministické, ale sú to tiež „hody“).
2. Cena položky sa počíta **vo svete stanice** (market state). Universe host ju nevidí. Cenová časť preto musí bežať tam, kde je market state alebo jeho kópia: v termináli.
3. Jediné náhodné miesto v cenovom kroku je jitter. Ten sa vynechá a ukáže ako pásmo.

---

## 3. Voľba algoritmu

### 3.1 Možnosti

| Možnosť | Za | Proti | Verdikt |
|---|---|---|---|
| A. **Úplný suchý beh** dňa (universe + všetky stanice) na kópii | maximálna vernosť | world strana iných staníc nie je načítaná; kópia celého stavu všetkých staníc je nemožná | nie |
| B. **Analytická projekcia** (vlastné vzorce: „príchod = −magnitúda“, „dostupnosť klesá o spotrebu“) | lacné | druhý model vedľa pravého; pri každej zmene pravidiel sa rozíde, porušuje „tie isté pravidlá“ | nie |
| **C. Hybrid: tieňový krok universe + projekcia položky tými istými funkciami** | universe časť je skutočný `universeDay` na kópii; cenová časť je `dayTick` jednej položky cez tie isté interné funkcie (decay, eventy, `computePrice`) bez jitteru; parita sa dá testovať proti skutočnému kroku | dve malé úpravy jadra (režim predpovede v `resolveArrivals`, nová stable API `projectItem`) | **áno** |

### 3.2 Tieňový krok (universe host)

Po skutočnom dennom kroku (deň `d`) host spustí **tieňový krok** pre dni `d+1 … d+H` (`H = horizon_days`, default 3):

1. **Kópia s maskou.** `S_u` = hlboká kópia `universe` iba v poliach, ktoré denný krok číta alebo mení: `known_stations` (vrátane `availability`, `category_snapshot`, `player_stock`, `supply_day`, `turnover`, `exports`, `export_items`), `trade_flows`, čítače (`next_convoy_seq`, `next_event_seq`), `world_seed`, `economy_last_day`, `current_day`, `trade_flow_last_day`. Inboxy, `pending_deliveries`, `outbound_acked`, `delivery_seq` dostanú **prázdne** tabuľky (nové eventy tieňa sa zachytia, skutočné obsahy sa čítajú iba na čítanie, 3.4). `S_f` = hlboká kópia `faction_state` (malá, jednotky KB).
2. **Tieňový ctx.** Kópia produkčného `ctx` bez vedľajších účinkov: `bounty = nil`, `contracts = nil`, `reputation = nil`, `event_sink = nil`, `faction_events = nil`; `log` s prefixom `[SB2_ALMANAC] shadow`; nové pole `forecast = { uncertain = {} }`.
3. **Pre každý deň** `k = 1 … H`: `sb2_economy_day.universeDay(S_u, S_f, d + k, shadow_ctx)`. Beží presne ten istý kód: `resolveArrivals` → `refreshConvoys` → plánovač → `sb2_supply.universeDay` → FIS `dayTick`.
4. **Po každom dni** sa vytiahne **výťah** (sekcia 6.2): dostupnosť každej stanice a kategórie, nové konvoje, FIS akcie dňa, aktívne blokády, súhrn frakcií (hlad, agresia, `war_days`, `next_rule_preview`), kópia `S_f` pre `toModifiers` (pár KB na deň).
5. Kópie `S_u`, `S_f` sa po poslednom dni zahodia. V pamäti ostane iba výťah.

**Režim predpovede v `resolveArrivals`** (jediná zmena logiky jadra, aktivuje ju `ctx.forecast ~= nil`):

- Konvoj s odloženým príchodom sa **nehádže**. Zavolá sa nová stable funkcia `sb2_convoy_risk.odds(universe, convoy, day, ctx)` = `evaluate` bez riadku s `roll` (vráti `p = min(zmrazené, prepočítané)` a hlavný zdroj).
- Tieň zapíše **príchod** (centrálna vetva: pri `max_risk` 0,5 je príchod vždy aspoň rovnako pravdepodobný ako strata) a do `ctx.forecast.uncertain` pridá `{ convoy_id, day, p, src, loss_magnitude = lossMagnitude(cfg, magnitude) }`.
- Strop `max_losses_per_day` sa v tieni ignoruje (ukazuje sa horná hranica rizika).

**Prečo celý `universeDay`, nie iba trade flow:** FIS závisí od dostupnosti (hlad), plánovač od dopytu (snapshot), dostupnosť od konvojov a blokád. Prehrať iba časť by znamenalo druhý model (možnosť B).

**Čo tieň nevie a prečo (vždy v patke UI):**

| Chýba v tieni | Dôsledok | Riešenie v UI |
|---|---|---|
| Hráčsky obchod v budúcnosti | dostupnosť a tlak bez hráčov | „ak nikto nič neurobí“ |
| Dodávky zmlúv, bounty, výsledky eskort (externé reporty FIS) | napr. prelomená blokáda alebo skrátená vojna sa nepredpovie | riadok „zmluvy a bounty môžu výhľad zmeniť“, otvorené zmluvy sú v záložke Zakázky |
| Obrat staníc (`turnover`) | FIS vidí včerajší obrat (rovnako ako skutočný krok, kým sa stanica nenačíta) | nič, správanie je zhodné s realitou |
| Rozliatie extrémneho prebytku/nedostatku od susedov (`_routeOutbound` je world strana) | chýba v cene | uvedené v legende (edge cases 12) |
| Gangové oneskorenie (27, samostatný hod) | keď 27 existuje: ukáže sa ako percento „zdržanie možné“ | sekcia 4 |

### 3.3 Projekcia ceny položky (klient, panel terminálu)

Market state žije vo world property stanice; terminál ho číta cez entity message objektu (`sb2_market.getBreakdown`). Cenová projekcia beží **v paneli na klientovi** nad kompaktnou kópiou stavu položiek:

- Klientský čas sa nepočíta do rozpočtu servera a v co-ope si každý hráč počíta sám, iba keď záložku otvorí.
- Používa čisté moduly `sb2_market_state`, `sb2_pricing`, `sb2_supply`, ktoré sa dajú načítať v paneli (vzor `sb2_load`).

Nová stable API `sb2_market_state.projectItem(item_state, supply_entry, plan, cfg, supply_cfg)` → `{ days = { { day, price, reasons } }, ... }`. Pre každý deň `d+k`:

1. Hranica dňa ako v `dayTick`: `previous_final_price`, `player_pressure = 0`, reset hráča, **ten istý interný `_decayItem`** s `day_index = d+k`, `rollDay` kópie záznamu dostupnosti a `base` z výťahu tieňa.
2. Eventy dňa `d+k` z plánu (3.4) cez **ten istý interný `_applyEvent`**.
3. Frakčné modifikátory pre deň `d+k` (label-set z výťahu tieňa, `toModifiers` na kópii `S_f` daného dňa).
4. `chain_input` (ak je 20 zapnutý): z projektovaných cien vstupov predchádzajúceho dňa, položky sa projektujú v poradí hĺbky reťazca (vstupy prvé); bez 20 sa preskočí.
5. Prepočet položky tou istou cestou ako `recomputeAll` (vrátane `supply_demand` z úrovne dostupnosti) s **`jitter = 0`**.
6. Dôvody: `sb2_pricing.topReasons` na projektovanom stave proti dnešnému → rozdiel podľa labelu (sekcia 5.3).

**Oracle test parity:** pre ľubovoľný stav a deň `d+1` bez nových eventov musí `projectItem` dať pre každú položku tú istú cenu ako `sb2_market_state.dayTick` na hlbokej kópii stavu s vypnutým jitterom (12.1, bod 3). Tým je „tie isté pravidlá“ strojovo strážené.

### 3.4 Plán eventov pre stanicu (bez dvojitého započítania)

| Zdroj | Kde je | Istota | Dedupe kľúč |
|---|---|---|---|
| `market_state.pending_events` s `day ∈ (d, d+H]` | world, už doručené | isté | `(type, convoy_id, item)` / `label` |
| `universe.station_inbox[s]` a `station_event_inbox[s]` (ešte nedoručené) | universe host, čítanie | isté | to isté |
| Eventy zachytené v prázdnych inboxoch tieňa (`S_u`), iba pre stanicu `s` | tieň | pravdepodobné | to isté |
| `forecast.uncertain` pre konvoje do `s` | tieň | vetva s pravdepodobnosťou `p` | `convoy_id` |

Pri zhode kľúča vyhráva prvý riadok tabuľky (už doručený event je pravda, tieň ho len zopakoval). Príchody konvojov bez rizika sú v `pending_events` od odchodu, takže sa nikdy nezapočítajú dvakrát.

---

## 4. Náhoda, istota a ochrana pred zneužitím

### 4.1 Čo sa nikdy neukáže

| Náhodná časť | Prečo nie | Čo sa ukáže namiesto |
|---|---|---|
| Hod prepadu `sb2_convoy_risk.roll` | hráč by vedel, ktorý konvoj padne, a obchodoval by na istotu | `p` v percentách so zdrojmi, cenové pásmo „ak dorazí / ak padne“ |
| Jitter ceny (`hash(world_seed, station, day)`) | istý zisk bez rizika na každej stanici | pásmo ± `jitter_amplitude` (5 %) s legendou „1 náhodná položka denne“ |
| Výber položiek budúcich konvojov (`_selectItems`) a remízy trás | rovnaký dôvod ako hod (deterministický, ale je to hod) | budúci konvoj iba **kategória** („konvoj s rudou pravdepodobne odíde do Fenrir“), cenový efekt ako pásmo na kandidátske položky kategórie |
| Gangové zdržanie (27) | – | „zdržanie možné (x %)“ |

Kód almanachu **nesmie volať** `sb2_convoy_risk.roll` ani `_applyJitter`. Test to stráži špiónom na oboch funkciách (12.1, bod 5).

Konvoj, ktorý už **odišiel**, má položky verejné (záložka Konvoje, karta eskorty), preto jeho cenový efekt ide do stredu predpovede po položkách.

### 4.2 Úrovne istoty

| Úroveň (`conf`) | Kedy | Príklad | Značka v UI |
|---|---|---|---|
| `sure` (isté) | údaj je už v stave a zmeniť ho môže iba hráč (eskorta, bounty, zmluva) alebo pravidlo s pevným dňom | konvoj na ceste dorazí d.150; blokáda vyprší d.161; mier najneskôr d.158 (R1) | `isté` |
| `likely` (pravdepodobné) | výsledok tieňového kroku bez náhodného hodu | nedostatok jedla d.150; Avian zablokuje Fenrir d.151; nový konvoj s rudou odíde d.149 | `pravdep.` |
| `possible` (možné) | náhodná vetva (prepad) alebo prah, ktorý tieň do horizontu nedosiahol, ale chýba ≤ `near_threshold` (1 krok pravidla / 0,05 dostupnosti) | konvoj môže padnúť (34 %); agresia Floranov 2/3, blokáda možná o 2+ dni | `možné` |

Cena položky dostane úroveň podľa najslabšieho vstupu, ktorý ju posunul o viac než `price_threshold_pct` (2 %).

### 4.3 Hry s predpoveďou

| Zneužitie | Ochrana |
|---|---|
| Nákup pred predpovedaným rastom, predaj pred poklesom | **Zámer** (informačná výhoda ako obchodný počítač X4). Brzdí ho existujúci hráčsky tlak, dostupnosť a strop `player_pressure_cap`; predpoveď ukazuje iba stred bez jitteru |
| Istý zisk z hodu prepadu | hod sa nikdy nepočíta ani neposiela (4.1) |
| Opakované otváranie panelu ako DoS hosta | odpoveď z cache v pamäti, prepočet najskôr po `min_recompute_seconds` (60 s) a iba pri zmene `rev` |
| Sebanaplňujúce proroctvo (hráči hromadne zareagujú) | predpoveď sa prepočíta po zmene stavu; včerajšia predpoveď vs. skutočnosť (fáza C) ukáže, že sa zmenila kvôli hráčom |

---

## 5. Čo almanach predpovedá

### 5.1 Tabuľka výstupov

| # | Výstup | Zdroj | Horizont | Istota | Príklad textu (sk) |
|---|---|---|---|---|---|
| P1 | Konvoje **sem**: zdroj, frakcia, deň príchodu, položky, cenový efekt, riziko | `trade_flows` (odišlé) + tieň (nové) | d+1…d+3 | odišlý: isté (príchod), možné (strata); nový: pravdepodobné, iba kategória | „d.150 (o 2 dni) konvoj z Keplera (Apex): uhlie, titánová ruda −8 %; riziko prepadu 34 % (vojna Apex–Floran 22 %, blokáda 15 %)“ |
| P2 | Konvoje **odtiaľto** | to isté | d+1…d+3 | to isté | „d.149 pravdepodobne odíde konvoj s rudou do Fenrir Hub: rudy tu +6…12 %“ |
| P3 | Dostupnosť každej kategórie stanice a trend | `availability` z výťahu tieňa | d+1…d+3 | pravdepodobné | „Jedlo 0,62 → 0,48 → 0,37 → 0,30: **nedostatok o ~2 dni** (pod 0,35). Spotreba −0,17/deň, žiadny konvoj s jedlom“ |
| P4 | Pravdepodobná zmluva na dodávku | P3 proti `sb2_contracts.config` (`shortage_relief.max_level` 0,5) | d+1…d+3 | možné | „pod 0,50 od d.149: stanica môže vypísať zmluvu na jedlo“ |
| P5 | Blokády v systéme stanice a susedstve: začiatok, koniec, predĺženie | aktívne eventy + FIS akcie tieňa | d+1…d+3, koniec aj mimo | koniec: isté, ak vojna nepokračuje; začiatok: pravdepodobné | „Blokáda Apex v systéme vyprší d.161 (14 dní), kým trvá vojna Apex–Floran, R2 ju predlžuje“ |
| P6 | Vojny a mier frakcií so sférou tu alebo v susedstve | `war_days`, `max_war_days`, akcie tieňa | odpočet aj mimo horizontu | R1: isté „najneskôr“; začiatok vojny: pravdepodobné | „Mier Apex–Floran najneskôr d.158 (R1: 17/20 dní vojny)“ |
| P7 | Prahy frakčných pravidiel | `hunger`, `aggression`, `next_rule_preview`, tieň | d+1…d+3 | podľa 4.2 | „Avian: hlad 0,72 > 0,60, agresia 2/3. O 1 deň agresia 3/3 a blokáda najbohatšej susednej stanice (Fenrir Hub)“ |
| P8 | Smer ceny každej položky na stanici | `projectItem` (3.3) | d+1…d+3 | podľa 4.2 | „Titánová ruda 52 → 48 px (−8 %), pásmo 45…58: konvoj z Keplera dorazí d.150 (−12 %), blokáda doznieva (+4 %)“ |
| P9 | Riziko prepadu konvojov sem/odtiaľto a jeho zmena do príchodu | `odds` v deň príchodu v tieni | do príchodu | možné | „riziko 34 % → 12 % ak vojna skončí pred d.150 (prepočet pri príchode berie nižšie)“ |
| P10 | Súhrnné hlavičky galaxie (najviac 5) | akcie tieňa vo všetkých staniciach | d+1…d+3 | pravdepodobné | „d.151 pravdepodobne nová vojna Avian–Hylotl (R4 blokáda Fenrir Hub)“ |

### 5.2 Smer ceny (P8)

| Pole | Výpočet |
|---|---|
| stred `c_k` | `projectItem` bez jitteru, s istými a pravdepodobnými eventmi, odišlé rizikové konvoje ako „dorazia“ |
| pásmo `[lo_k, hi_k]` | stred ± `jitter_amplitude × cena` (iba ak `jitter_band = true`) + pre každý rizikový konvoj s položkou: vetva straty (príchod nahradí `+lossMagnitude`) + pre budúce konvoje kategórie: efekt na kandidátske položky; vetvy sa sčítajú po labeloch (regionálna vrstva je aditívna), zhora orezané `modifier_bounds` |
| smer | ▲ ak `(c_H − p_0)/p_0 ≥ +price_threshold_pct`, ▼ ak `≤ −price_threshold_pct`, inak `=`; ak pásmo prechádza cez obe strany prahu, „nejasné“ |
| poradie zoznamu | podľa `|Δ%|` stredu, potom podľa názvu; filter kategórie ako v Trhu |

Vanilla font nemusí mať ▲▼ (`terminal-ui.md`): text používa farbu a znamienko (`+8 %` červená, `−8 %` zelená ako tabuľka Trhu), šípky iba ak test fontu prejde.

### 5.3 Dôvody predpovede

Dôvod riadku = rozdiel modifikátorov podľa labelu medzi dneškom a dňom `d+H` (alebo dňom najväčšej zmeny):

| Label | Text |
|---|---|
| `trade_flow` (príchod) | „konvoj z %s dorazí d.%d (%+d %%)“ |
| `trade_flow` (odchod) | „konvoj do %s odíde d.%d (%+d %%)“ |
| `convoy_lost_*` (vetva) | „ak konvoj z %s padne: %+d %% namiesto %+d %% (riziko %d %%)“ |
| blokáda (`blockade_*`) | „blokáda %s vyprší d.%d (%+d %%)“ / „možná blokáda %s od d.%d (%+d %%)“ |
| `supply_demand` | „nedostatok sa prehĺbi / zmierni (dostupnosť %.2f → %.2f)“ |
| decay bez zdroja | „%s doznieva (%+d %%)“ |
| `player_pressure` | „tlak hráčov vyprchá (%+d %%)“ |
| `chain_input` | „vstup %s %+d %% o deň neskôr“ |
| jitter | iba v legende pásma |

---

## 6. Dátový tok a dátové štruktúry

### 6.1 Prehľad

```
denný krok (universe host, deň d)
   └─> tieňový job: kópia (tik 1) → deň d+1 (tik 2) → d+2 (tik 3) → d+3 (tik 4) → index (tik 5)
         └─> forecast v pamäti hosta (rev, day)
panel (klient) otvorí Výhled
   ├─> sb2.universe.almanac { v, station_id }            → výsek stanice (≤ 12 KB)
   ├─> entity message sb2_market.getForecastInputs {}     → kompaktné stavy položiek (≤ 40 KB)
   └─> sb2_almanac_price (klient, po dávkach)             → riadky P8, graf
```

### 6.2 Forecast v pamäti hosta (neukladá sa)

```
forecast = {
  v = 1, day = 148, horizon = 3, rev = 41, computed = { ms_copy, ms_days = {..}, bytes },
  stations = {
    [sid] = {
      supply  = { food = { 0.62, 0.48, 0.37, 0.30 } },           -- index 1 = dnes, 2..H+1 = d+1..d+H
      explain = { food = { cons = -0.17, prod = 0, convoy = 0, blockade = -0.05, recovery = 0.08 } },
      shortage = { food = { day = 150, level = 0.30, conf = "likely" } },
      events  = { { type, item|items, categories, magnitude, day, expires_day, label, reason, conf } },
      owner   = { [k] = "apex" },                                  -- vlastník sféry po dňoch
    } },
  convoys = { { id, s, d, f, c, a, r, known = true, items = {...}|nil, n_items = 3,
               risk = { p0, p_arrive, src = {...} }, conf } },
  factions = { [fid] = { hunger = { 0.72, ... }, aggression = { 2, 3, 3, 3 }, war = { enemy, days, ends_by },
                         actions = { { day, rule, type, target } }, preview } },
  fs_days = { [k] = <kópia S_f po dni d+k> },                       -- pre toModifiers, iba v pamäti
  headlines = { { day, key, params, conf } },                       -- P10, najviac 5
  uncertain = { { convoy_id, day, p, src, loss_magnitude } },
}
```

- **`rev`**: čítač v hoste, zvýši sa pri `commitDelivery` (nový snapshot/obrat), externom reporte FIS (zmluva, bounty, eskorta), admin „Další den“, registrácii stanice. Pri požiadavke s `rev ≠ forecast.rev` a uplynutých `min_recompute_seconds` sa job spustí znova; dovtedy odpoveď nesie starý forecast s `stale = true` („výhľad sa prepočítava“).
- Veľkosť: ~120 konvojov × ~150 B + stanice × kategórie × 4 čísla + `fs_days` 3 × ~5 KB ≈ 40–80 KB Lua tabuliek v pamäti hosta. Do storage nejde nič.

### 6.3 Správy (protokol `v = 1`)

| Správa | Kto → kto | Odpoveď |
|---|---|---|
| `sb2.universe.almanac { v, station_id, lang? }` | panel → universe host (`sendServerUniverseMessage`) | `{ ok, day, horizon, rev, stale, station = { supply, explain, shortage, events, owner }, convoys (iba so `s` alebo `d` = stanica), factions (vlastník sféry, frakcie so sférou ≤ `neighbour_distance`, frakcie vo vojne s nimi), fs_mods = { [k] = toModifiers(fs_days[k], system_key) }, headlines, inbox (nedoručené eventy stanice) }` alebo `{ ok = false, reason = disabled|computing|unknown_station|failed }` |
| `sb2_market.getForecastInputs {}` | panel → objekt terminálu (entity message) | `{ ok, day_index, items = { [name] = { base_price, params = { category, decay_factor, jitter_amplitude }, local_modifiers, regional_modifiers_cached, global_modifiers_cached, active_sources, player_pressure, last_final_price, event_reasons } }, supply = market_state.supply, pending = (pending_events s day ≤ day_index + H) }` |

- Výsek stanice je `≤ reply_max_bytes` (12 000 B); pri prekročení sa orežú najprv `headlines`, potom vzdialené frakcie, error v logu raz.
- Vstupy položiek ≈ 176 × ~220 B ≈ 39 KB (rovnaký rád ako breakdown, ktorý terminál už posiela).
- Bez universe hosta (vanilla, S-B): `almanac` nie je obsluhovaný → panel ukáže obmedzený výhľad iba z `c/` zrkadla (P1/P2 odišlých konvojov s rizikom) a poznámku „Plný výhľad vyžaduje server s universe hostom“.

### 6.4 Config `mod/configs/sb2_almanac.config` (schema 1)

```json
{
  "schema_version": 1,
  "enabled": true,
  "horizon_days": 3,
  "eager_after_day": true,
  "min_recompute_seconds": 60,
  "price_threshold_pct": 2,
  "jitter_band": true,
  "near_threshold": { "aggression_steps": 1, "availability": 0.05 },
  "shortage_level_source": "event_log",
  "contract_level_source": "contracts",
  "limits": { "reply_max_bytes": 12000, "max_headlines": 5, "max_convoy_rows": 12, "client_items_per_frame": 24 }
}
```

Validácia pri init: `1 ≤ horizon_days ≤ 5`, `price_threshold_pct ≥ 0`, `client_items_per_frame ≥ 1`, neznámy kľúč = chyba s názvom poľa. Chybný config = almanach vypnutý s jasnou chybou v logu, ekonomika beží ďalej. Prahy nedostatku sa **neduplikujú**: berú sa z `sb2_event_log.config` (`thresholds.shortage_low` 0,35, `surplus_high` 1,65) a `sb2_contracts.config` (`shortage_relief.trigger.max_level` 0,5), aby almanach a denník hovorili o „nedostatku“ to isté.

### 6.5 Aditívne zmeny jadra (bez bumpu schémy)

| Modul | Zmena | Typ |
|---|---|---|
| `sb2_economy_day` | `_tfCtx` prenesie `ctx.forecast`; `validateContext` povolí `forecast` | aditívne |
| `sb2_trade_flow.resolveArrivals` | pri `ctx.forecast`: bez hodu, príchod + záznam do `ctx.forecast.uncertain` | aditívna vetva |
| `sb2_convoy_risk` | `odds(universe, convoy, day, ctx)` = `evaluate` bez hodu (stable API) | nové |
| `sb2_supply.stepStation` | voliteľný posledný parameter `explain` (výstupná tabuľka príspevkov) | aditívne |
| `sb2_market_state` | `projectItem` (stable API nad internými `_decayItem`, `_applyEvent`, prepočtom položky) | nové |
| `sb2_market_state.dayTick/advanceTo` | voliteľný `opts.jitter = false` (iba pre oracle test parity) | aditívne |

---

## 7. Výkon

| Miesto | Kedy | Cena (odhad, overí meranie A0) | Strop |
|---|---|---|---|
| Kópia s maskou | raz za deň (tik 1 jobu) | O(veľkosť universe stavu) ≈ desiatky až stovky KB → 1–4 ms v Lua | ak > 2 ms: rozdeliť kópiu po staniciach na viac tikov, alebo F38 |
| Tieňový deň | 1 deň na tik hosta (tiky 2–4) | ≈ cena skutočného `universeDay` (rovnaký kód, bez hookov je lacnejší) | žiadny tik nie je drahší ako tik so skutočným denným krokom, ktorý už dnes beží |
| Index / výsek | tik 5 a na požiadanie | O(konvoje + stanice × kategórie) | < 0,3 ms |
| Odpoveď `almanac` | na požiadanie, z cache | serializácia ≤ 12 KB | – |
| `getForecastInputs` (objekt) | na požiadanie | kópia polí položiek ≈ breakdown | ako `getBreakdown` dnes |
| `projectItem` (klient) | pri otvorení záložky / zmene dňa | ~176 položiek × 3 dni; po dávkach `client_items_per_frame` (24) za frame | klient, nie server |
| `update()` hosta bez jobu | každý tik | jedno porovnanie | – |

- Universe host volá `update` približne raz za sekundu, takže celý job skončí ~5 s po zmene dňa (ekonomický deň = 1800 s hrania).
- `eager_after_day = true`: job beží hneď po dennom kroku (jeden ekonomický deň = 30 min, cena je zanedbateľná). `false`: job sa spustí až pri prvej požiadavke a panel 5 s ukazuje „Počítam výhľad…“.
- `/sb2 diag` dostane riadok `almanac: copy X ms, days [a, b, c] ms, index Y ms, bytes Z, rev N` (vzor `docs/diagnostics.md`).

---

## 8. UI

### 8.1 Nová záložka „Výhled“ (sk „Výhľad“, en „Outlook“)

Šiesta záložka v riadku (`tabOutlook`, pozícia x 316, šírka 62 px ako ostatné; overiť, že sa nezrazí s Refresh/Jazyk). Obsah 488 × 324 ako ostatné záložky.

```
┌ Trh │ Frakce │ Konvoje │ Deník │ Zakázky │ [Výhled] ─────────────── Obnovit  Jazyk ┐
│ Fenrir Hub · deň 148 → 151 · ak nikto nič neurobí                                  │
│ [Vše] [Ceny] [Konvoje] [Zásoby] [Politika]                                          │
│─────────────────────────────────────────────────────────────────────────────────────│
│ KONVOJE  d.149  ← Kepler (Apex)   uhlie, titánová ruda   −8 %   riziko 34 %  isté    │
│          d.150  → Ares            ruda (položky neznáme)  +6…12 %              pravdep.│
│ ZÁSOBY   Jedlo     0,62 ▸ 0,48 ▸ 0,37 ▸ 0,30   nedostatok o ~2 dni           pravdep.│
│          Palivo    1,04 ▸ 1,10 ▸ 1,14 ▸ 1,17   prebytok rastie                pravdep.│
│ POLITIKA Blokáda Apex v systéme vyprší d.161 (predlžuje ju vojna)             isté    │
│          Mier Apex–Floran najneskôr d.158 (R1: 17/20 dní)                     isté    │
│          Avian: hlad 0,72, agresia 2/3 → blokáda Fenrir Hub d.151             pravdep.│
│ CENY     Titánová ruda   52 → 48 px   −8 %   (45…58)                          možné   │
│          Konzervy        14 → 17 px  +21 %   (16…18)                          pravdep.│
│          +31 ďalších bez zmeny nad 2 %                                                │
│─────────────────────────────────────────────────────────────────────────────────────│
│ Detail: Titánová ruda                                                                │
│   −12 %  konvoj z Keplera dorazí d.149                                               │
│    +4 %  blokáda Apex doznieva                                                       │
│   ak konvoj padne (34 %): +12 % namiesto −12 % na 3 dni                              │
│   pásmo ±5 %: 1 náhodná položka denne (výkyv trhu)                                   │
│ Predpoveď z dňa 148 · obchod hráčov, zmluvy, eskorty a bounty ju menia               │
└─────────────────────────────────────────────────────────────────────────────────────┘
```

- Riadky sú zoznam s pevnou výškou riadku (vzor Frakcie): sekcia je farebný štítok vľavo, nie samostatný riadok (`terminal-ui.md`, čitateľnosť).
- Výber riadku = detail dole (dôvody 5.3, vetvy, úroveň istoty slovom). Výber konvoja odkáže na záložku Konvoje (rovnaký riadok a detail rizika) a na kartu eskorty, ak existuje.
- Farby: `sb2.colors` (červená = horšie pre hráča/cena hore, zelená = dole, sivá = bez zmeny); istota: biela `isté`, žltá `pravdep.`, sivá `možné`.
- Načítanie: pri otvorení záložky a pri Obnoviť, nikdy v `update()` okrem dávkovej projekcie (8.3). Pri `stale` patka „výhľad sa prepočítava (stav sa zmenil)“.
- Prázdne stavy: „Almanach je vypnutý“ (`disabled`), „Počítam výhľad…“ (`computing`), „Plný výhľad vyžaduje server s universe hostom“ (bez hosta), „Výhľad zlyhal, pozri log“ (`failed`).

### 8.2 Graf v záložke Trh (rozšírenie `price-history.md`)

Graf 20 dní + **3 dni výhľadu** vpravo za zvislou čiarou „dnes“:

```
 58 ┤                                       ┊   ░░░
    │        ╭─╮                            ┊ ░░░░░░
 52 ┤───╮  ╭─╯ ╰──╮      ╭──────────────────●╌╌╮░░░
    │   ╰──╯      ╰──────╯                  ┊░░╰╌╌╌
 45 ┤                                       ┊   ░░░
    d.129                              d.148 ┊ d.151
    ▲ konvoj z Keplera d.149 (riziko 34 %)
```

- Stred: čiarkovaná čiara (úseky po 2 px, kreslí sa v Lua, F14 netreba); pásmo: svetlý obdĺžnik po dňoch (alfa 0,25 farby smeru).
- Predpovedané značky (konvoj dorazí, blokáda vyprší, možná blokáda) zdieľajú legendu a priority s historickými (`price-history.md` 2) a majú prefix dňa „d.149“.
- Mierka osi Y zahŕňa pásmo. Kreslí sa iba pri zmene (výber, dáta, jazyk).
- Ak výhľad nie je k dispozícii, graf je ako dnes (20 dní).

### 8.3 Dávková projekcia na klientovi

Panel spracuje `client_items_per_frame` (24) položiek za frame v `update()`, kým nie je hotovo (176 položiek ≈ 8 frameov); potom sa v `update()` nerobí nič. Poradie: najprv vybraná položka (graf), potom zoznam. Zmena dňa alebo Obnoviť začne odznova.

### 8.4 i18n

Nové kľúče vo všetkých troch balíkoch (en, sk, cs), test zhody kľúčov a placeholderov ich stráži:

| Skupina | Kľúče |
|---|---|
| záložka a sekcie | `tab.outlook`, `almanac.title` („%s · deň %d → %d · ak nikto nič neurobí“), `almanac.filter.<all|prices|convoys|supply|politics>`, `almanac.section.<convoys|supply|politics|prices>` |
| istota | `almanac.conf.<sure|likely|possible>` |
| konvoje | `almanac.convoy.in`, `almanac.convoy.out`, `almanac.convoy.unknown_items`, `almanac.convoy.risk`, `almanac.convoy.risk_drop` |
| zásoby | `almanac.supply.shortage_in`, `almanac.supply.surplus_grows`, `almanac.supply.contract_possible`, `almanac.supply.explain.<cons|prod|convoy|blockade|recovery>` |
| politika | `almanac.pol.blockade_ends`, `almanac.pol.blockade_extended`, `almanac.pol.blockade_possible`, `almanac.pol.peace_by`, `almanac.pol.war_possible`, `almanac.pol.threshold` |
| ceny a dôvody | `almanac.price.row`, `almanac.price.band`, `almanac.price.unclear`, `almanac.price.more`, `almanac.reason.<arrival|departure|loss_branch|blockade_ends|blockade_new|shortage|fade|pressure_fade|chain>`, `almanac.legend.jitter` |
| stavy | `almanac.state.<disabled|computing|no_host|failed|stale>`, `almanac.footer` |
| graf | `graph.forecast.today`, `graph.forecast.marker.<arrival|blockade_end|blockade_new>` |

Texty sa skladajú na klientovi z `{ key, params }` (rovnako ako dôvody cien), takže co-op so zmiešanými jazykmi funguje bez F28.

---

## 9. Co-op

| Situácia | Správanie |
|---|---|
| Viac hráčov otvorí Výhled | jeden forecast v hoste, výsek z cache; projekcia cien každý na svojom klientovi |
| Hráč A obchoduje, hráč B má otvorený výhľad | B vidí starý výhľad do Obnoviť; po `commitDelivery` sa zvýši `rev`, ďalšia požiadavka dostane `stale` a prepočet (najskôr o 60 s) |
| Hráči na rôznych staniciach | výseky pre rôzne `station_id` z toho istého forecastu |
| Rôzne jazyky | kľúče, nie texty (8.4) |
| Vanilla klient alebo bez F4 | `almanac` ide cez `sendServerUniverseMessage` (nie zrkadlo), funguje aj bez broadcastu; bez universe hosta obmedzený výhľad (6.3) |
| Admin „Další den“ | denný krok → nový job; panel po Obnoviť ukáže nový deň |

---

## 10. Kto čo vlastní (prehľad pre systems-coder)

| Modul / súbor | Kontext | Vlastní | Typ |
|---|---|---|---|
| `sb2_almanac.lua` | čistý | kópia s maskou, tieňový ctx, beh dní, výťah, index, výsek stanice, istota P1–P7, P9–P10 | nový |
| `sb2_almanac_config.lua` | čistý | validácia `sb2_almanac.config`, načítanie prahov z event log a contracts configu | nový |
| `sb2_almanac_price.lua` | čistý (klient) | plán eventov 3.4 s dedupe, volanie `projectItem`, pásmo, smer, dôvody 5.3, poradie podľa reťazca | nový |
| `sb2_almanac_view.lua` | čistý | riadky záložky, detail, prázdne stavy, texty cez `sb2_i18n` | nový |
| `sb2_universe_host` + `sb2_host_protocol` | universe | job po dennom kroku (1 krok na tik), `rev`, `UMSG.almanac`, diag riadok | rozšírenie |
| `mod/objects/sb2_market/sb2_market.lua` | world (objekt) | `sb2_market.getForecastInputs` | rozšírenie |
| `sb2_market_pane.lua` + `.config` | ScriptPane | záložka Výhled, dávková projekcia, filtre | rozšírenie |
| `sb2_price_graph`, `sb2_price_graph_panel` | čistý / pane | 3 dni výhľadu, čiarkovaný stred, pásmo, predpovedané značky | rozšírenie |
| `sb2_trade_flow`, `sb2_convoy_risk`, `sb2_supply`, `sb2_market_state`, `sb2_economy_day` | čistý | zmeny 6.5 | rozšírenie |
| `mod/configs/sb2_almanac.config`, `lang/*.config` | – | config, texty | nový / rozšírenie |

**Čo ostáva nedotknuté:** FU ceny a recepty, `merchant.lua`, pravidlá FIS R1–R6, cenová formula DPS, Event Log (almanach nič nezapisuje), storage (nič nové sa neukladá), zrkadlo F4.

---

## 11. Engine (fork) – návrh riadkov pre `docs/engine-fork.md` sekciu 3 (doc sa tu needituje)

Jadro almanachu **nepotrebuje** zmenu enginu: tieň beží v existujúcom universe kontexte (F2), správy cez `sendServerUniverseMessage`, entity message objektu, canvas.

| # | Funkcia | Prečo Lua nestačí | Náročnosť (odhad) | Upstream | Fáza |
|---|---|---|---|---|---|
| F38 | Natívna hlboká kópia JSON-kompatibilnej Lua tabuľky (`sb.jsonCopy(value)` cez `Json` round-trip v C++) | kópia universe stavu pre tieň je v Lua O(n) s alokáciami; ak meranie A0 ukáže > 2 ms, natívna kópia je rádovo rýchlejšia; stav je už dnes JSON-safe (ukladá sa ako JSON) | S | áno, všeobecne užitočné | iba ak A0 > 2 ms |

Pri F6 (natívna simulácia galaxie) sa tieň stane volaním natívneho kroku na kópii stavu; Lua `sb2_almanac` ostane referenčná implementácia a oracle (rovnaký vstup, rovnaký výstup). F14 (retained vrstvy) by zjednodušil čiarkovanú čiaru a pásmo v grafe, ale nie je podmienkou.

Test riadku F38: gtest round-trip (vnorené tabuľky, polia vs. mapy, prázdne tabuľky, čísla) a Lua test `sb.jsonCopy(x)` ≡ `sb2_util.deepCopy(x)` nad uloženým universe stavom.

---

## 12. Edge cases a zlyhania (no silent failures)

| Prípad | Správanie | Trieda |
|---|---|---|
| Výnimka v tieňovom kroku | `pcall` okolo celého jobu; forecast = `failed`, error s dňom a fázou v logu raz za deň, **skutočný stav nedotknutý** (tieň pracuje iba na kópii; test kontroly odtlačku stavu pred/po) | P1 |
| Tieň by zapísal do skutočného stavu (chyba v maske kópie) | test 12.1 bod 2 porovná serializáciu `universe` a `faction_state` pred a po jobe; v debug builde aj za behu (checksum pred/po, mismatch = P0 error a almanach vypnutý) | P0 kandidát |
| Chybný `sb2_almanac.config` | almanach vypnutý, chyba s názvom poľa, ekonomika beží | P1 |
| Stanica nie je registrovaná v universe | `unknown_station`, panel ukáže obmedzený výhľad zo zrkadla | – |
| Market state stanice ešte nedobehol dnešok (`day_index < d`) | projekcia začína od `day_index` a prvé dni dobehne rovnakými krokmi (catch-up ako `advanceTo`); patka „stanica bola mimo, predpoveď zahŕňa dobehnutie“ | – |
| Catch-up po neaktivite (skok o viac dní) | job beží až po dobehnutí skutočného kroku pre nový deň | – |
| Zmena dňa počas jobu | job sa zahodí a začne pre nový deň | – |
| `sb2_escort.config` vypnutý | žiadne riziko, žiadne vetvy, konvoje „isté“ | – |
| FIS bez frakcií alebo `faction_state` chýba | sekcia Politika prázdna s poznámkou, ostatné beží | – |
| `max_active_convoys` dosiahnuté v tieni | žiadne nové konvoje v tieni (rovnako ako realita), riadok „plánovač je plný“ | – |
| Inbox stanice zahodil eventy (strop) | tieň zahadzuje rovnako; výsek nesie počet zahodených | – |
| Výsek nad `reply_max_bytes` | orezanie `headlines` a vzdialených frakcií, error raz | P2 |
| Rozliatie extrémneho prebytku od susedov (world strana) | nepredpovedá sa; legenda grafu a patka to uvádzajú | známe obmedzenie |
| Bounty/zmluva skráti vojnu (`war_day_bonus`) alebo prelomí blokádu | výhľad ukazuje „najneskôr“; po externom reporte `rev` + prepočet | – |
| Industrial chains (20) vypnuté alebo s driftom FU (`chain.disabled`) | `chain_input` sa v projekcii preskočí, rovnako ako v skutočnom kroku | – |
| Položka bez stavu na stanici (odvodený uzol 20) | výhľad iba pre sledované položky; odvodené v detaile ako „sleduje vstup“ | – |
| Klient bez `projectItem` (starší build panelu) | iba universe časť (P1–P7, P9, P10), bez cien | – |
| Veľmi veľa staníc (stovky) | job sa rozdelí aj po staniciach (kópia, výťah); strop `reply_max_bytes` drží odpoveď | – |

---

## 13. Fázy

| Fáza | Verzia | Obsah | Závislosti |
|---|---|---|---|
| **A0 – „Meranie“** | v0.5 | iba tieňový job s diag riadkom (kópia, dni, bajty), bez UI; overenie ceny na reálnom save autora | universe host, `/sb2 diag` |
| **A – „Cestovný poriadok“** | v0.5 | tieň (6.5 trade flow, `odds`, `explain`), forecast v pamäti, `UMSG.almanac`, záložka Výhled s P1–P7, P9, P10 a úrovňami istoty, obmedzený výhľad zo zrkadla bez hosta | A0, trade flow, FIS, fáza A eskorty |
| **B – „Ceny“** | v0.5 | `projectItem` + oracle test parity, `getForecastInputs`, `sb2_almanac_price`, sekcia Ceny (P8) s pásmom a dôvodmi, graf s 3 dňami výhľadu | A |
| C – „Čestnosť a dosah“ | v0.5+ | včera predpovedané vs. skutočnosť pre vybranú stanicu (iba v pamäti hosta, posledný výsek na stanicu): „včera −8 %, skutočnosť −2 % (hráči predali 40 ks)“; F15 tlačidlo u obchodníka; Trade Ledger PDA; klebety (23) môžu citovať pravdepodobné riadky („hovorí sa, že Avian chystá blokádu“) | B, F15, 23 |
| D – „Čo ak“ | v1.0 | tieň s hypotetickým vstupom hráča („ak dodám 200 jedla“, „ak eskorta ubráni konvoj“) nad tým istým jobom; výhľad pre vzdialené stanice podľa intelu (22) | C, 22 |

Fáza A je užitočná aj bez B: hráč vidí konvoje, nedostatky a politiku tri dni dopredu.

---

## 14. Otvorené otázky pre autora (s navrhnutou odpoveďou)

| # | Otázka | Návrh |
|---|---|---|
| 1 | Algoritmus: tieňový `universeDay` na kópii + projekcia položky tými istými funkciami (C), namiesto vlastného odhadového modelu? | **áno**; jediná výnimka z „rovnakého kódu“ je režim predpovede v `resolveArrivals` (bez hodu) a vypnutý jitter, obe kryté testom parity |
| 2 | Horizont 3 dni, konfigurovateľný do 5? | **áno**; 3 dni pokryjú takmer všetky konvoje (cesta 1–5 dní) a väčšina pravidiel FIS má aj tak odpočet mimo horizontu |
| 3 | Počítať hneď po dennom kroku (eager), alebo až pri prvej požiadavke? | **eager**, 1 tieňový deň na tik hosta; cena raz za 30 min hrania je zanedbateľná a panel nečaká |
| 4 | Cenová projekcia na klientovi (panel), nie na serveri? | **áno**; server neplatí nič, co-op škáluje, používa tie isté čisté moduly; objekt pošle iba kompaktné stavy položiek |
| 5 | Výber položiek budúcich (ešte neodišlých) konvojov skryť a ukázať iba kategóriu s pásmom? | **áno**; je to hod rovnako ako prepad. Položky odišlých konvojov sú verejné už dnes |
| 6 | Hod prepadu: ukázať iba `p` a obe vetvy ceny, stred počítať ako „dorazí“? | **áno**; pri `max_risk` 0,5 je príchod vždy aspoň rovnako pravdepodobný, pásmo ukáže stratu |
| 7 | Jitter: vynechať zo stredu a ukázať ako pásmo ±5 % s legendou? | **áno** (zhodné s `planned-features-analysis.md`); `jitter_band` vypínač pre tých, ktorým pásmo prekáža |
| 8 | Úrovne istoty slovom (isté / pravdep. / možné), nie percentom presnosti? | **áno**; percento by predstieralo štatistiku, ktorú nemáme. Percentá iba tam, kde sú skutočné (riziko prepadu) |
| 9 | Vlastná záložka „Výhled“, alebo sekcia v detaile Trhu vedľa Grafu? | **oboje**: záložka pre prehľad (konvoje, zásoby, politika, ceny) a graf v Trhu predĺžený o 3 dni pre vybranú položku |
| 10 | Ukazovať cieľ budúcej blokády (napr. „Avian zablokuje Fenrir Hub d.151“)? | **áno**, s úrovňou `pravdep.`; FIS je transparentná (vision.md: hráč vidí plánované akcie) a pravidlo R4 je deterministické |
| 11 | Interaktívne „čo ak“ (hypotetická dodávka/eskorta) už vo v0.5? | **nie**, až fáza D (v1.0); job je na to pripravený (vstup = upravená kópia) |
| 12 | Bez universe hosta (vanilla, S-B) obmedzený výhľad zo zrkadla `c/`? | **áno**, iba odišlé konvoje a ich riziko; plný výhľad vyžaduje fork, v súlade s roadmapou E („nové engine features nemusia mať vanilla fallback“) |
| 13 | Včerajšia predpoveď proti skutočnosti (fáza C), uložená iba v pamäti hosta? | **áno**, nič na disk; po reštarte servera sa porovnanie na jeden deň vynechá |
| 14 | Klebety (23) smú citovať pravdepodobné riadky almanachu? | **áno vo fáze C**, iba úroveň `likely` a s rečovým „hovorí sa“, nikdy riziko prepadu konkrétneho konvoja |
| 15 | F38 (natívna kópia) zapísať do forku hneď, alebo až po meraní A0? | **až po A0**, iba ak kópia > 2 ms na save autora |

---

**Rozhodnutie autora 2026-12-31:** všetky navrhnuté odpovede (1–15) prijaté. Riadok F38 zapísaný do `docs/engine-fork.md` ako podmienený. Kód až po in-game teste rozpracovaných funkcií.

---

## 15. Test plan

### 15.1 Unit testy (`mod/tests/sb2_almanac_test.lua`, `sb2_almanac_price_test.lua`; `python3 tools/run_lua_tests.py`, Lua 5.1/5.3/5.4)

1. **Config**: platný prejde; `horizon_days` 0 a 6, neznámy kľúč, `client_items_per_frame` 0 = chyba s názvom poľa; prahy sa čítajú z event log a contracts configu.
2. **Izolácia tieňa**: serializácia `universe` a `faction_state` pred jobom == po jobe (vrátane `next_convoy_seq`, `next_event_seq`, inboxov, `pending_deliveries`, `external_applied`).
3. **Oracle parity ceny**: pre demo stav a 3 náhodné galaxie: `projectItem` pre `d+1` bez nových eventov == `dayTick(copy, cfg, seed, { jitter = false })` pre každú položku (cena aj top dôvody); s eventmi (príchod, blokáda, regional s `expires_day`) tiež.
4. **Parita universe**: tieň pre `d+1` bez rizikových konvojov == skutočný `universeDay(d+1)` na inej kópii (dostupnosť, nové konvoje vrátane položiek interne, FIS akcie). S rizikovým konvojom sa líšia iba v tom, že tieň vždy zapíše príchod.
5. **Žiadny únik hodu**: špión na `sb2_convoy_risk.roll` a `_applyJitter` počas jobu aj projekcie = 0 volaní; výsek a vstupy klienta neobsahujú pole s hodom ani položky neodišlých konvojov (iba `c`, `n_items`).
6. **Plán eventov a dedupe**: príchod bez rizika už v `pending_events` + rovnaký v tieni = započítaný raz; nedoručený event z `station_inbox` = `sure`; tieňový = `likely`.
7. **Riziko**: konvoj s `p0` 0,34, v tieni vojna skončí pred príchodom → `p_arrive` = nižšie; vetva straty v pásme = `+lossMagnitude`; `max_risk` 0,5 drží.
8. **Nedostatok**: jedlo 0,62 so spotrebou 0,17 a recovery 0,8 → krivka zhodná so `stepStation`; deň prekročenia 0,35 a 0,5 správne; `explain` súčet príspevkov == zmena.
9. **FIS**: vojna s `war_days` 17/20 → „mier najneskôr d+3“ `sure`; hlad nad prahom, agresia 2/3 → R3, potom R4 s cieľom = stanica s najvyšším obratom v susedstve, `likely`; prímerie (`peace_cooldown_days`) potlačí R3.
10. **Istota a smer**: prahy `price_threshold_pct`, pásmo cez nulu = `unclear`, úroveň podľa najslabšieho vstupu.
11. **Výsek**: obsahuje iba konvoje so `s`/`d` = stanica, frakcie so sférou v susedstve; orezanie nad `reply_max_bytes`; `stale` pri `rev` mismatch.
12. **Job a výkon**: job prejde v 5 krokoch `update`; zmena dňa uprostred jobu ho reštartuje; `min_recompute_seconds` drží; výnimka v tieni = `failed`, skutočný stav nedotknutý.
13. **Industrial chains** (ak sú zapnuté): projekcia v poradí hĺbky; `chain_input` d+1 z projektovanej ceny vstupu d; vypnuté reťazce = preskočené.
14. **i18n**: všetky nové kľúče v en/sk/cs so zhodnými placeholdermi.
15. **View**: prázdne stavy (`disabled`, `computing`, `no_host`, `failed`), poradie riadkov, „+N ďalších“, šírka textu cez `sb2.textMetrics`.

### 15.2 In-game (autor, fork build v `C:\Users\rasti\sb2_engine`, hra pri inštalácii vypnutá)

1. (1 min) Štart, v logu `[SB2_ALMANAC] running` bez `[Error]`; `/sb2 diag` ukáže riadok almanachu s časmi (**zapísať čísla: kópia, 3 dni, bajty** – rozhodnú o F38 a otázke 15).
2. (2 min) Seed demo + „Další den“ dvakrát: záložka Výhled ukáže konvoje sem/odtiaľto s dňom príchodu a rizikom; riadok konvoja sedí so záložkou Konvoje.
3. (3 min) Zapamätať predpoveď (napr. „d.150 konvoj z Keplera −8 % uhlie“), bez obchodovania „Další den“ do d.150: cena uhlia v Trhu sa pohne v rámci pásma, konvoj dorazí alebo je PREPADNUTÝ (podľa rizika); pri prepade cena v hornej časti pásma.
4. (2 min) Nedostatok: stanica s predpovedaným „nedostatok jedla o ~2 dni“; po 2 dňoch bez obchodu je v Denníku `market.shortage` toho dňa (± 1 deň, ak zasiahol konvoj) a v Zakázkach prípadne zmluva.
5. (2 min) Čestnosť: predať veľa položky s predpoveďou ▲, Obnoviť po zmene dňa: výhľad sa prepočíta (`stale` → nový), smer sa zmení a dôvod to vysvetlí („tlak hráčov vyprchá“).
6. (2 min) Politika: admin vynútená vojna: riadok „mier najneskôr d.X (R1)“; hladná frakcia: riadok s agresiou a možnou blokádou; po „Další den“ sedí s akciou v záložke Frakcie.
7. (1 min) Graf v Trhu: 3 dni čiarkovane za čiarou „dnes“, pásmo, predpovedané značky; bez almanachu graf ako doteraz.
8. (2 min) Výkon: otvoriť Výhled opakovane 10×: žiadny hitch na serveri (log `[SB2_ALMANAC]` bez prepočtu pred 60 s), klient bez viditeľného zaseknutia pri prvom otvorení.
9. (co-op, 3 min) Dvaja hráči na dvoch staniciach: obaja vidia výhľad svojej stanice v svojom jazyku; jeden obchoduje, druhý po Obnoviť dostane „výhľad sa prepočítava“ a potom nový.
10. (1 min) Vypnúť `enabled` v configu: záložka ukáže „Almanach je vypnutý“, ekonomika beží; chybný config = jasná chyba v logu.
11. Výsledky: `python3 tools/local_dev.py results` (časy jobu, max tik hosta s jobom vs. bez, počet prepočtov za hodinu).

---

## Status

- **Verzia**: v1 (otázky 1-15 prijaté 2026-12-31)
- **Dátum**: 2026-12-31
- **Fáza**: A a B implementované (tieňový job, `UMSG.almanac`, záložka Výhľad, ceny s pásmom); in-game test zatiaľ neprebehol

### Odchýlky implementácie

- 3.3 / 6.5: namiesto novej `projectItem` klient púšťa skutočný `sb2_economy_day.stationStepWorld` na kópii market stavu, jeden deň za frame, s `ctx.jitter = false` a bez udalostí denníka. Parita s reálnym krokom je tým daná; test ju overuje.
- Validácia configu je v `sb2_almanac` (bez samostatného modulu). Prahy nedostatku a prebytku sa čítajú z event log a contracts configu.
- Záložka má id `tabAlmanac`, popisky `tabs.almanac`. Prepínače Graf / Územie / + Test sa presunuli do hlavičky okna, aby sa zmestila šiesta záložka.
- Výkon (7): tieňový job beží ako coroutine krájaná cez `sb2_budget` (`slice_ms`, predvolene 1 ms; bez `os.clock` strop `slice_units`), jeden rez na tik hosta; `sb2_budget.tick()` je v živom kroku no-op. Cenová projekcia na klientovi sa krája rovnako, zoznam sa plní po 20 riadkov. Zmena stavu počas kopírovania job reštartuje (najviac 3x), skutočný deň ho zahodí. F38 netreba.
- Istota je slovom v zátvorke na konci riadku, bez vlastnej farby.

### Odložené

- 8.2 predĺženie grafu v Trhu o 3 dni (stred, pásmo, značky).
- Otázka 12: obmedzený výhľad zo zrkadla bez universe hosta (teraz iba prázdny stav s vysvetlením).
- Preklik z riadku konvoja na záložku Konvoje a kartu eskorty; riadok o plnom plánovači.
- Fázy C a D. Kroky firmy (Player Power) sa v tieni nesimulujú (`ctx.power = nil`), upozorňuje na to pätička.
- Gang zdržanie konvoja; runtime kontrolný súčet tieňa (izoláciu stráži test).
