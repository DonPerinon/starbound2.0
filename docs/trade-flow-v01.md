# Trade Flow v0.1 – NPC konvoje ako abstraktný modifikátor

> **Zmeny 2026-12-13 (M7 napojenie):** nová sekcia 2.8 (konvoje bežia v dennom kroku hosta, exporty stanice sa prideľujú deterministicky, dôvod konvoja v breakdowne, zrkadlo `c/<id>`); remíza trás používa zahriate PRNG (2.3 bod 3).

> **Zmeny 2026-12-12:** 2.4 zosúladená s M5 groundwork (commit `6d1a35c`): `eid` na inbox eventoch, doručenie cez `prepareDelivery` / `stationStepWorld` / `commitDelivery` s dedupe, hook inbox a globálny strop `max_inbox_total` v `sb2_economy_day.config`; 4.2 universe je schema 2.

Sub-design k `docs/economy-system.md` (sekcia 2.3) a `docs/influence-system.md` (2.2, `trade_presence`). Rieši, **kto, kedy a kam** posiela konvoje a ako sa ich efekt dostane do cien staníc, ktorých svet nie je načítaný. Rozsah v0.1: žiadne entity, žiadny combat, žiadne hráčske konvoje (tie sú v0.5, feature 01 Trade Route Planner).

## Out of scope of this document
- Vizuál konvojov na mape (v0.5, feature 01/04).
- Prepad konvoja, Blockade Running, Insurance (v1.0, features 06/10/14).
- Universe backend (Q1/Q2 rozhodne, kde `trade_flows` fyzicky ležia).

## 1. Cieľ systému

1. Ceny sa hýbu **aj bez hráča**: konvoj odvezie tovar zo zdrojovej stanice (cena tam stúpne) a privezie ho do cieľovej (cena tam klesne). Success criterion z vision.md: ≥ 30 % pohyb aspoň jednej komodity za 5 dní.
2. Dáva FIS vstup `trade_presence` (podiel konvojov frakcie, ktoré dorazili na stanicu za posledných 5 dní).
3. Je **deterministický**: rovnaký universe stav + seed = rovnaké konvoje. Žiadne `math.random`.
4. Je **čitateľný**: každý konvoj má v breakdown termináli dôvod `trade_flow` („Konvoje“) a v záložke Konvoje vidno zdroj, cieľ, kategóriu, deň príchodu.

## 2. Hlavné mechaniky

### 2.1 Rozhodnutie o znamienku (uzatvára odchýlku z CLAUDE.md)

Impulz konvoja je **impulz ponuky**, nie ceny:

| Udalosť | Stanica | Ponuka | `regional_modifiers_cached.trade_flow` | Cena |
|---|---|---|---|---|
| `trade_flow_departure` | zdroj | klesá | `+magnitude` | stúpa |
| `trade_flow_arrival` | cieľ | rastie | `-magnitude` | klesá |

Toto je presne to, čo `sb2_market_state._applyEvent` už robí. Economy doc 2.3 („source dostane -magnitude impulz, dest +magnitude“) hovorí o ponuke a je s tým v súlade; pri revízii economy docu v2 sa tam doplní slovo „ponuky“. Odchýlka v CLAUDE.md sa touto sekciou uzatvára.

### 2.2 Konvoj ako záznam

```
{
  "id": "convoy_000123",
  "source_station": "apex_refinery_02",
  "dest_station": "fenrir_hub",
  "faction": "apex",
  "category": "ore",
  "items": { "titaniumore": 120, "corefragment": 20 },
  "depart_day": 157,
  "arrive_day": 159,
  "magnitude": 0.12,
  "status": "scheduled" | "departed" | "arrived",
  "blocked_by": null | "floran",
  "created_by": "scheduler"
}
```

`items` sú informatívne (UI, Almanac v0.5); cenový efekt nesie `magnitude` per item kategórie. `faction` = vlastník sféry zdrojovej stanice podľa FIS (read-only), fallback `home_race` stanice, fallback `"neutral"`.

### 2.3 Scheduler (beží v universe day ticku, po DPS a pred FIS)

Pre každý deň `D`:

1. **Kandidáti zdrojov**: známe stanice s neprázdnym `exports` (kategórie, ktoré stanica produkuje; pozri 2.5).
2. **Kandidáti cieľov** (mierka 2027-01-02: `max_route_distance` 40, `distance_per_day` 10, predtým 4 a 1; systémy sú v priemere ~9 jednotiek od seba, takže konvoje medzi systémami v bežnej hre nevznikali) pre zdroj `s` a kategóriu `c`: stanice `d ≠ s`, ktoré `c` neexportujú, so vzdialenosťou `dist(s, d) ≤ max_route_distance`. Vzdialenosť = Čebyšev v celestial súradniciach `known_stations[*].world_coords` (X, Y), rovnako ako `neighbour_distance` vo FIS.
3. **Skóre trasy** `score(s, d, c) = demand(d, c) - 0.5 * dist(s, d) / max_route_distance + tie`, kde
   - `demand(d, c)` = `1 - availability(d, c)` zo snapshotu `known_stations[d].category_snapshot` (`docs/economy-system.md` 2.5: 1.0 = normál, < 1 = nedostatok); neznáma stanica má `demand = 0.5`,
   - `tie = sb2_prng.hash(world_seed, s, d, D) % 1000 / 100000` (iba rozbitie remíz, max 0.01).
4. Zoradiť všetky trasy podľa `score` zostupne, potom `source_station`, `dest_station` vzostupne (determinizmus). Vybrať prvých `departureLimit` trás (`max_departures_per_day` = 2, s počtom staníc rastie: 1 na `stations_per_departure` = 4, najviac `max_departures_cap` = 24), pričom jedna stanica môže byť v jeden deň zdrojom najviac raz a cieľom najviac raz.
5. Pre vybranú trasu vytvoriť konvoj: `depart_day = D`, `arrive_day = D + travel_days`, `travel_days = 1 + floor(dist / distance_per_day)` (default `distance_per_day = 1` → susedný sektor 2 dni), `magnitude = base_magnitude * clamp(0.5 + demand, 0.5, 1.5)` (default `base_magnitude = 0.12`, teda 0.06 … 0.18).
6. Zapísať eventy do **inboxov** (2.4): zdroju `trade_flow_departure` s dňom `D`, cieľu `trade_flow_arrival` s dňom `arrive_day`, pre každý item z `items`.

Catch-up po neaktivite: scheduler beží za každý zameškaný deň v tej istej dávke ako DPS `advanceTo`, ale najviac za `inactivity_threshold_days` (5) posledných dní; staršie dni sa preskočia bez konvojov (rovnaká politika ako DPS catch-up, zapísať do logu raz).

### 2.3a Výber itemov konvoja

Konvoj nesie `items_per_convoy` (default 3) itemov kategórie. Kandidáti sú `export_items[category]` zdroja, inak `item_overrides` z tags configu s danou kategóriou. Ak je kandidátov najviac `items_per_convoy`, nesie ich všetky; prázdna kategória trasu preskočí (log `info`).

Inak sa vyberie `items_per_convoy` itemov **váženým výberom bez opakovania**: váha = `daily_turnover_baseline` itemu (override, potom `category_defaults`, inak 1), generátor `sb2_prng` so seedom `hash(world_seed, "item_pick", source, dest, D, category)`. Rovnaký vstup dá rovnaký konvoj (save/replay, co-op), iné dni a trasy nesú iné itemy; frekventované itemy sa vyberajú častejšie. Cena je O(kandidáti × items_per_convoy) na trasu, rádovo mikrosekundy. Výber je per trasa, nie per zdroj.

### 2.4 Doručenie efektu na nenačítané svety: inbox

Skripty bežia iba na načítaných svetoch (analýza 4.3), takže scheduler nemôže siahnuť do `sb2_market_state` cieľovej stanice. Preto universe stav drží `station_inbox`:

```
"station_inbox": {
  "fenrir_hub": [
    { "type": "trade_flow_arrival", "item": "titaniumore", "magnitude": 0.12, "day": 159, "convoy_id": "convoy_000123" }
  ]
}
```

Každý event v inboxe má `eid` (jednoznačné id z `universe.next_event_seq`, schema 2). Vedľa `station_inbox` (trade eventy) existuje `station_event_inbox` (hook eventy: frakčné modifikátory z `ctx.faction_events` a rozliatie glutu/nedostatku zo susedov, economy 6.2/6.3).

**Doručenie** (M5 groundwork, `sb2_economy_day`, economy 2.1): inbox sa nevyprázdňuje naraz, ale v troch krokoch, lebo universe stav (player kontext hosta) a market stav (svet stanice) bežia v rôznych kontextoch:

1. `prepareDelivery` zmrazí aktuálne `eid` oboch inboxov stanice do `universe.pending_deliveries[station_id]` s `delivery_id = "<station>#<seq>"`. Kým nepríde commit, opakované volanie vráti to isté doručenie; nové eventy čakajú na ďalšie.
2. `stationStepWorld` na svete stanice zaradí eventy do `state.pending_events` a zavolá `applyPendingEvents(state, current_day)`; eventy s `day > current_day` ostanú čakať v `pending_events` (existujúce správanie). `delivery_id` sa zapíše do `state.delivered_ids`; ak tam už je, eventy sa druhýkrát neaplikujú.
3. `commitDelivery` vymaže z inboxov **presne** zmrazené `eid`, nie celý inbox.

Inbox položky staršie ako `inactivity_threshold_days` sa pri doručení aplikujú tiež (efekt príde neskôr, ale príde; decay ho potom stiahne).

**Stropy.** Inbox stanice, ktorú hráč nikdy nenavštívi, rastie. Platia tri limity, všetky zahadzujú najstaršie eventy a každé zahodenie sa započíta do `universe.inbox_dropped` (`total`, `by_station`, `last_day`), nikdy ticho:

| Limit | Config | Default | Rozsah |
|---|---|---|---|
| `max_inbox_per_station` | `sb2_trade_flow.config` | 60 | trade inbox jednej stanice, pri pridaní eventu, log info |
| `max_hook_inbox_per_station` | `sb2_economy_day.config` | 60 | hook inbox jednej stanice, pri pridaní eventu, log info |
| `max_inbox_total` | `sb2_economy_day.config` | 3000 | **globálny** súčet oboch inboxov naprieč stanicami; vynúti sa raz za deň v `universeDay` a po presmerovaní outbound eventov v `commitDelivery`; zahadzuje podľa (deň, `eid`), eventy zmrazeného doručenia nikdy; log warning |

Globálny strop drží universe stav ohraničený (bez neho ≈ 1,4 MB pri 200 staniciach v najhoršom prípade, `docs/m4-decision-options.md` 2.2).

### 2.5 Čo stanica exportuje (`exports`) a snapshot dopytu

`known_stations[*]` dostane dve aditívne polia (bez migrácie):

- `exports`: zoznam kategórií, ktoré stanica produkuje. v0.1 zdroj: pri prvom otvorení obchodníka (merchant hook, Q3) sa vezmú kategórie itemov v jeho inventári a export je kategória s najväčším počtom itemov; ak je remíza, všetky remízové. Fallback pre stanice bez hooku: parameter `sb2_exports` na `sb2_market` objekte (admin nastaví), inak prázdne (stanica je iba cieľ).
- `category_snapshot`: `{ "ore": 1.3, "food": 0.4 }` – dostupnosť per kategória (`docs/economy-system.md` 2.5); universe ju posúva každý deň pre všetky stanice, doručenie ju doplní o obchody hráča. `snapshot_day` je deň posledného doručenia. Scheduler nikdy nečíta živý stav, iba snapshot.

### 2.6 Blokáda (väzba na FIS, read-only)

Ak je v deň odchodu systém cieľa alebo zdroja pod aktívnou blokádou frakcie inej, než je frakcia konvoja: `arrive_day += blockade_delay_days` (default 2), `magnitude *= blockade_magnitude_factor` (default 0.5), `blocked_by = <frakcia>`. Deterministické, žiadne „zachytenie“; to patrí do v1.0 combatu. UI ukáže „oneskorený blokádou Apex“.

### 2.7 Retencia

Konvoje so `status = arrived` a `arrive_day < D - retention_days` (default 7) sa mažú. FIS číta posledných 5 dní, Almanac (v0.5) 3 dni dopredu, takže 7 stačí. Max `max_active_convoys` (default 40) v stave; pri prekročení scheduler v daný deň nevytvorí nové (log info).

### 2.8 Napojenie na host (M7)

Scheduler nie je samostatný proces: beží v `sb2_economy_day.universeDay` (jeden krok za herný deň z hodín odohraného času) v serverovom universe kontexte (`sb2_universe_main.lua` -> `sb2_universe_host` -> `sb2_host_core`), pri vanilla/S-B ceste v player hoste; kód je ten istý. Žiadny zápis do world property nenačítaného sveta: konvoj iba pridá eventy do `station_inbox`, doručenie ide cez `prepareDelivery` / agent / `commitDelivery` (dedupe podľa `delivery_id`), takže nenačítaný svet dobehne pri ďalšej návšteve.

- **Exporty stanice.** Bez nich scheduler nenájde trasu (cieľ nesmie exportovať kategóriu konvoja) a pôvodný default `["ore"]` v `sb2_host.config` dával každej stanici rovnaký export. Teraz `default_station_info` exporty nemá: ak registrácia (terminál, auto stanica, admin) `exports` nepošle, host ich pridelí deterministicky `sb2_trade_flow.assignExports(world_seed, station_id, kategórie z category_defaults, export_categories_per_station)` (default 2 zo 6 základných; kategórie z `export_bonus_categories`, dnes `crafting_material` so šancou 0,3, pribudnú navyše a neberú slot ostatným; uložené galaxie ich raz doplnia prideleným staniciam, kategória bez exportera sa nespotrebúva) a zapíše `exports_source = "assigned"`; explicitné ostávajú (`"explicit"`). Stav z doby pred M7 (stanice bez `exports_source` s exportom presne `{"ore"}`) sa pri `init` jedenkrát prepíše pridelením a zaloguje.
- **Dôvod ceny.** Inbox event nesie iba `partner` (id druhej stanice, pár bajtov). `prepareDelivery` z neho skladá `reason = { key = "econ_convoy.arrival"|"econ_convoy.departure", params = { { value = <display_name|id> } } }`; `sb2_market_state` ho uloží do `event_reasons.trade_flow` a breakdown terminál aj tooltip obchodníka ho zobrazia cez `sb2_faction_economy.formatReason` ("Konvoj dorazil zo stanice X"). Texty sú kľúče `econ_convoy.*` v `en|sk|cs.config`.
- **Remíza trás a výber itemov.** `sb2_prng.hash` dáva po sebe idúcim dňom takmer lineárne seedy; remízu rozhoduje súčin dvoch zahriatych výstupov (nelineárny), výber itemov používa zahriate PRNG. Stále deterministické (seed + vstup).
- **Stropy a rozpočet.** odchody denne (2 až 24 podľa počtu staníc), `max_active_convoys` (120, na ceste), `max_inbox_per_station` (60), `max_inbox_total` (3000). Konvoj ~250 B, stav konvojov pri 56 staniciach po 40 dňoch ~35 KB (s históriou `retention_days`); inboxy sú ohraničené stropmi na stanicu a globálne (375 KB v teste, najhorší prípad ~0,4 MB z 4 MiB mod storage). Zahodené eventy sa počítajú v `universe.inbox_dropped`.
- **Log.** Jeden riadok za deň v hoste: `day N (ran R, skipped S, convoys +X, arriving Y, active Z, inbox I, dropped D, clock T s)`.
- **Co-op zrkadlo.** `sb2_mirror.collect` pridáva kľúče `c/<convoy_id>` = `{ s, d, f, c, a, r, m, b }` (zdroj, cieľ, frakcia, kategória, odchod, príchod, sila, blokáda), bez `items`; stav na ceste/dorazil si klient odvodí z `m.d`. Počet ohraničuje `max_active_convoys` + retencia; zmenené kľúče idú v dennej delte.

## 3. Konkrétne formuly

```
dist(s, d)      = max(|s.x - d.x|, |s.y - d.y|)
demand(d, c)    = 1 - availability[d][c]   -- zo snapshotu; bez snapshotu 0.5
score(s, d, c)  = demand(d, c) - 0.5 * dist(s, d) / max_route_distance + hash(seed, s, d, D) % 1000 / 100000
travel_days     = 1 + floor(dist(s, d) / distance_per_day)
magnitude       = base_magnitude * clamp(0.5 + demand(d, c), 0.5, 1.5)
trade_presence(f, d, D) = |{convoy: dest == d, faction == f, status == arrived, arrive_day > D - 5}| / max(1, |{convoy: dest == d, arrived, arrive_day > D - 5}|)
```

## 4. Dátové štruktúry

### 4.1 Config `mod/configs/sb2_trade_flow.config`

```json
{
  "schema_version": 1,
  "max_departures_per_day": 2,
  "max_route_distance": 40,
  "distance_per_day": 10,
  "base_magnitude": 0.12,
  "blockade_delay_days": 2,
  "blockade_magnitude_factor": 0.5,
  "retention_days": 7,
  "max_active_convoys": 40,
  "max_inbox_per_station": 60,
  "items_per_convoy": 3,
  "presence_window_days": 5
}
```

### 4.2 Universe stav (aditívne polia k `sb2_economy_global`)

Pôvodne schema 1; od M5 groundwork je universe **schema 2** (migrácia 1 → 2 pridá `eid` a polia doručenia, economy 4.2). Polia trade flow nižšie ostávajú aditívne.


- `trade_flows[]` podľa 2.2 (polia `faction`, `category`, `status`, `blocked_by`, `created_by` sú nové, chýbajúce = defaulty).
- `station_inbox` podľa 2.4.
- `known_stations[*].exports`, `category_snapshot`, `snapshot_day`, `world_coords` (ak chýbajú, stanica je iba cieľ s `demand 0.5` a vzdialenosťou `max_route_distance`, teda najnižšia priorita).
- `next_convoy_seq` (number) pre `id`.

Polia trade flow nepotrebujú vlastnú migráciu, sú voliteľné (bump na schema 2 vyvolali iba polia doručenia). Čítanie starého stavu bez nich musí fungovať (test 7.1 bod 6).

## 5. FU integrácia

- Kategórie itemov = taxonómia `sb2_economy_tags.config` (4.3 economy docu), žiadny vlastný zoznam.
- Inventár obchodníka pre `exports` ide cez Q3 hook; do jeho vyriešenia funguje admin parameter `sb2_exports` na `sb2_market` objekte, aby sa dal scheduler testovať v hre skôr než merchant hook.

## 6. Edge cases

- **< 2 známe stanice**: scheduler no-op, log raz za deň.
- **Žiadna stanica nemá `exports`**: no-op; terminál v záložke Konvoje ukáže „žiadne zdroje, nastav sb2_exports“.
- **Všetky trasy nad `max_route_distance`**: no-op; config sa dá zvýšiť bez kódu.
- **Zdroj aj cieľ v rovnakej sfére**: povolené, `trade_presence` frakcie na cieli rastie, to je zámer (frakcia si obchodom upevňuje sféru).
- **Hráč vyťaží zdroj (supply_demand nízke)**: snapshot zdroja sa v v0.1 nečíta (iba cieľ), konvoj odíde aj tak; cena na zdroji stúpne ešte viac. Prijateľné, v0.5 doplniť `supply(s, c)` do skóre.
- **Save bez `station_inbox`**: tabuľka sa vytvorí lazy, nič sa nestane.
- **Co-op**: scheduler beží iba na hostovi (rovnako ako day tick). Klient vidí konvoje cez sync universe stavu (otázka Q1/Q2, sekcia 6.5 economy docu).

## 7. Performance

- Skórovanie: `S_src × S_dst × C` kde `S ≤ 50`, `C ≤ 7` → ≤ 17 500 výpočtov na deň tick, čisto nad tabuľkami, ~1–3 ms v Lua 5.1. Day tick je raz za 30 min reálneho času, nie per frame, takže limit 1 ms per entity tick sa netýka; aj tak sa zdrojom obmedzí počet cieľov na `max_targets_per_source` (default 8, najbližšie podľa `dist`).
- Inbox drain: O(počet eventov) pri načítaní stanice, limit 60 + 60 per stanica. Globálny strop: O(N) prechod všetkými eventmi (N ≈ 3000) raz za deň a po commite s presmerovaním, zoradenie O(N log N) iba pri prekročení stropu. Cold path, nie per frame.

## 8. Test plan

### 8.1 Standalone (Lua testy mimo hry)

1. Determinizmus: dva identické universe stavy + seed → identické `trade_flows` a inboxy po 5 dňoch.
2. Výber trasy: 3 stanice (A exportuje ore, B demand 0.8, C demand 0.2) → prvý konvoj A→B.
3. Limity: `max_departures_per_day = 1` → jeden konvoj denne; stanica je zdrojom max raz denne.
4. Znamienko: po `departure` na A stúpne `final` ore itemu, po `arrival` na B klesne (cez `applyPendingEvents` + `recomputeAll`).
5. Blokáda: aktívny FIS event v systéme B → `arrive_day + 2`, `magnitude × 0.5`, `blocked_by` nastavené.
6. Starý stav bez `exports` / `station_inbox` → no-op bez chyby.
7. Inbox drain: eventy s `day > today` ostanú v `pending_events`, ostatné sa aplikujú; limit 60 zahodí najstaršie s logom.
8. Retencia: konvoj `arrived` starší než 7 dní zmizne; `trade_presence` počíta iba 5 dní.
9. Success criterion: 4 stanice, 2 exporty, 5 dní → aspoň jeden item zmení `final` o ≥ 30 % bez transakcie hráča.

### 8.2 In-game (používateľ)

1. Admin: na dvoch staniciach položiť `sb2_market`, na jednom nastaviť parameter `sb2_exports = ["ore"]` (cez `/spawnitem sb2_market 1 '{"sb2_exports":["ore"]}'`).
2. Počkať 1 day tick (alebo debug tlačidlo „Day tick“ v záložke Debug): v záložke Konvoje sa objaví konvoj so zdrojom, cieľom, dňom príchodu.
3. Na zdroji: ore itemy majú dôvod „+12 % Konvoje“; po príchode na cieli „-12 % Konvoje“.
4. Po 7 dňoch konvoj zo zoznamu zmizne, modifikátor klesá decayom.

## 9. Otvorené otázky

1. **`exports` bez merchant hooku** – ak Q3 ukáže, že inventár obchodníka nevieme prečítať, ostane admin parameter + heuristika podľa typu stanice (FU station type → kategória) v JSON.
2. **Universe backend** – rovnaká závislosť na Q1/Q2 ako celý universe stav.
3. **Balans** – `base_magnitude 0.12` a 2 konvoje/deň sú odhad; cieľ je ≥ 30 % za 5 dní bez hráča, overí 8.1 bod 9 a playtest.
4. **Hráčske konvoje (v0.5)** – `created_by = "player"` záznamy použije Trade Route Planner; scheduler ich nemaže pred príchodom.

## Status

- **Verzia**: v1 draft
- **Dátum**: 2026-12-11, revízia 2.4 a 4.2 2026-12-12
- **Implementácia M7 (2026-12-13)**: scheduler beží v dennom kroku hosta, test `mod/tests/sb2_convoy_wiring_test.lua`; in-game overenie čaká.
- **Implementácia**: `sb2_trade_flow.lua` (čistý modul nad universe stavom) je balík M7 roadmapy, po universe backende (M5). Inbox, `eid`, `enforceInboxCap` a migrácia universe 1 → 2 sú v kóde od M5 groundwork (`6d1a35c`).
