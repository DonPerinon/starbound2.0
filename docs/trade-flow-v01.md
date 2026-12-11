# Trade Flow v0.1 – NPC konvoje ako abstraktný modifikátor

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
2. **Kandidáti cieľov** pre zdroj `s` a kategóriu `c`: stanice `d ≠ s`, ktoré `c` neexportujú, so vzdialenosťou `dist(s, d) ≤ max_route_distance`. Vzdialenosť = Čebyšev v celestial súradniciach `known_stations[*].world_coords` (X, Y), rovnako ako `neighbour_distance` vo FIS.
3. **Skóre trasy** `score(s, d, c) = demand(d, c) - 0.5 * dist(s, d) / max_route_distance + tie`, kde
   - `demand(d, c)` = `1 - mean(local_modifiers.supply_demand)` pre itemy kategórie `c` na `d` podľa **posledného známeho** snapshotu (`known_stations[d].category_snapshot`, pozri 2.5); neznáma stanica má `demand = 0.5`,
   - `tie = sb2_prng.hash(world_seed, s, d, D) % 1000 / 100000` (iba rozbitie remíz, max 0.01).
4. Zoradiť všetky trasy podľa `score` zostupne, potom `source_station`, `dest_station` vzostupne (determinizmus). Vybrať prvých `max_departures_per_day` (default 2), pričom jedna stanica môže byť v jeden deň zdrojom najviac raz a cieľom najviac raz.
5. Pre vybranú trasu vytvoriť konvoj: `depart_day = D`, `arrive_day = D + travel_days`, `travel_days = 1 + floor(dist / distance_per_day)` (default `distance_per_day = 1` → susedný sektor 2 dni), `magnitude = base_magnitude * clamp(0.5 + demand, 0.5, 1.5)` (default `base_magnitude = 0.12`, teda 0.06 … 0.18).
6. Zapísať eventy do **inboxov** (2.4): zdroju `trade_flow_departure` s dňom `D`, cieľu `trade_flow_arrival` s dňom `arrive_day`, pre každý item z `items`.

Catch-up po neaktivite: scheduler beží za každý zameškaný deň v tej istej dávke ako DPS `advanceTo`, ale najviac za `inactivity_threshold_days` (5) posledných dní; staršie dni sa preskočia bez konvojov (rovnaká politika ako DPS catch-up, zapísať do logu raz).

### 2.4 Doručenie efektu na nenačítané svety: inbox

Skripty bežia iba na načítaných svetoch (analýza 4.3), takže scheduler nemôže siahnuť do `sb2_market_state` cieľovej stanice. Preto universe stav drží `station_inbox`:

```
"station_inbox": {
  "fenrir_hub": [
    { "type": "trade_flow_arrival", "item": "titaniumore", "magnitude": 0.12, "day": 159, "convoy_id": "convoy_000123" }
  ]
}
```

Pri načítaní stavu stanice (`sb2_market` objekt, merchant hook) sa inbox stanice **vyprázdni do `state.pending_events`** a zavolá sa `applyPendingEvents(state, current_day)`; eventy s `day > current_day` ostanú čakať v `pending_events` (existujúce správanie). Inbox položky staršie ako `inactivity_threshold_days` sa pri drain-e aplikujú tiež (efekt príde neskôr, ale príde; decay ho potom stiahne). Inbox stanice, ktorú hráč nikdy nenavštívi, rastie: limit `max_inbox_per_station` (default 60), najstaršie sa zahadzujú s logom na úrovni info.

### 2.5 Čo stanica exportuje (`exports`) a snapshot dopytu

`known_stations[*]` dostane dve aditívne polia (bez migrácie):

- `exports`: zoznam kategórií, ktoré stanica produkuje. v0.1 zdroj: pri prvom otvorení obchodníka (merchant hook, Q3) sa vezmú kategórie itemov v jeho inventári a export je kategória s najväčším počtom itemov; ak je remíza, všetky remízové. Fallback pre stanice bez hooku: parameter `sb2_exports` na `sb2_market` objekte (admin nastaví), inak prázdne (stanica je iba cieľ).
- `category_snapshot`: `{ "ore": 0.85, "food": 1.3 }` – priemer `supply_demand` per kategória z posledného načítania stavu stanice, plus `snapshot_day`. Scheduler nikdy nečíta živý stav, iba snapshot. Toto je zároveň presne „stav z poslednej návštevy“ pre feature 22 Intel Beacons.

### 2.6 Blokáda (väzba na FIS, read-only)

Ak je v deň odchodu systém cieľa alebo zdroja pod aktívnou blokádou frakcie inej, než je frakcia konvoja: `arrive_day += blockade_delay_days` (default 2), `magnitude *= blockade_magnitude_factor` (default 0.5), `blocked_by = <frakcia>`. Deterministické, žiadne „zachytenie“; to patrí do v1.0 combatu. UI ukáže „oneskorený blokádou Apex“.

### 2.7 Retencia

Konvoje so `status = arrived` a `arrive_day < D - retention_days` (default 7) sa mažú. FIS číta posledných 5 dní, Almanac (v0.5) 3 dni dopredu, takže 7 stačí. Max `max_active_convoys` (default 40) v stave; pri prekročení scheduler v daný deň nevytvorí nové (log info).

## 3. Konkrétne formuly

```
dist(s, d)      = max(|s.x - d.x|, |s.y - d.y|)
demand(d, c)    = 1 - mean_i(supply_demand[d][i] for i in category c)   -- zo snapshotu; bez snapshotu 0.5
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
  "max_route_distance": 4,
  "distance_per_day": 1,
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

### 4.2 Universe stav (aditívne polia k `sb2_economy_global`, schema 1)

- `trade_flows[]` podľa 2.2 (polia `faction`, `category`, `status`, `blocked_by`, `created_by` sú nové, chýbajúce = defaulty).
- `station_inbox` podľa 2.4.
- `known_stations[*].exports`, `category_snapshot`, `snapshot_day`, `world_coords` (ak chýbajú, stanica je iba cieľ s `demand 0.5` a vzdialenosťou `max_route_distance`, teda najnižšia priorita).
- `next_convoy_seq` (number) pre `id`.

Žiadna migrácia schémy: všetko sú voliteľné polia. Čítanie starého stavu bez nich musí fungovať (test 7.1 bod 6).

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
- Inbox drain: O(počet eventov) pri načítaní stanice, limit 60.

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
- **Dátum**: 2026-12-11
- **Implementácia**: `sb2_trade_flow.lua` (čistý modul nad universe stavom) je balík M7 roadmapy, po universe backende (M5)
