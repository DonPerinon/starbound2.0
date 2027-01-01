# Výkonnostný základ (performance baseline)

Stav 2027-01-01, vetva `claude/release-main` (55165de) plus opravy z tohto PR. Rozpočet podľa `CLAUDE.md`: tvrdý strop < 1 ms na entity tick.

## 1. Ako sa meralo

```
python tools/bench_lua.py                                  # všetko: Lua 5.1 + 5.3, 8/30/100 staníc (~20 min)
python tools/bench_lua.py --suite host --stations 30 --lua 51 --json out.json
```

Suity sú v `mod/tests/bench/` a nie sú súčasťou bežných testov. Tabuľky v sekciách 5-7 sú z behu s `--scale 0.5`.

Čo čísla znamenajú a čo nie:

- Čisté Lua (lupa) na vývojárskom PC (Windows, 16 vlákien), nie engine. Marshalling engine volaní je z časov odčítaný, takže reálna cena v hre je **vyššia**.
- Počas merania bežali na stroji aj iné úlohy. Medzi dvoma behmi sa nezmenené operácie líšili až 2x. Berte rády, nie desatiny milisekundy.
- Vzoriek je málo (typicky 3-200), takže p99 je pri väčšine riadkov prakticky maximum.
- Fixtúra: 8 hráčov s reputáciou, firma s ledgerom, investície do elektrární, kontrakty, zahrievacie dni s návštevami tretiny staníc denne.
- Predpoklad (neoverený v engine): universe server skripty bežia vo vlákne universe servera, nie v ticku sveta. Station agent, objekty a merchant hook bežia na world serveri alebo klientovi.

## 2. Najdrahšie operácie (Lua 5.1, GC beží, medián / max v ms)

| # | Operácia | 30 staníc | 100 staníc |
|---|---|---|---|
| 1 | Dobehnutie po dlhej neaktivite (okno 5 dní, jeden update) | 220 / 254 | 524 / 613 |
| 2 | Dobehnutie 5 dní v jednom update | 183 / 202 | 609 / 650 |
| 3 | Admin posun dňa `/sb2 day` | 100 / 125 | 267 / 311 |
| 4 | Stránka denníka s prefixom (bossovia) | 91 / 126 | 107 / 160 |
| 5 | Denný krok (celý update) | 84 / 108 | 183 / 213 |
| 6 | `relayCommit` (commit + flush) | 39 / 80 | 101 / 169 |
| 7 | Uloženie universe, všetky sekcie | 36 / 41 | 121 / 150 |
| 8 | `relayHello` (príprava doručenia + flush) | 35 / 74 | 79 / 136 |
| 9 | Načítanie universe s overením checksumov | 25 / 27 | 78 / 99 |
| 10 | Uloženie po dni (`core:flush`) | 20 / 95 | 54 / 72 |

## 3. Čo je nad rozpočtom (zoradené podľa dopadu) a návrh opravy

1. **Denný krok nie je rozsekaný** (30 st. 84 ms, 100 st. 183 ms; dobehnutie až 0,6 s). Beží raz za 30 min, ale synchrónne v `update` hosta; `day_slice_budget_ms` dnes reže len kópiu pre predpoveď. Návrh: spúšťať živý krok ako coroutine cez `sb2_budget` (vzor `sb2_almanac_service`): pracovať na kópii stavu, na konci atomicky vymeniť, počas behu správy meniace stav zaradiť do fronty. Lacný medzikrok: pri dobehnutí jeden deň na jeden update. Potrebuje design (poradie voči správam a flushu).
2. **Návšteva stanice** (`relayHello` + `relayCommit` 74 ms / 180 ms v súčte mediánov pri 30 / 100 st.; hráč to spúšťa bežným lietaním). Flush validuje, kontroluje a hashuje celé sekcie; inboxy sú jedna sekcia (87 KB / 363 KB) a prepisuje sa celá kvôli jednej stanici. Návrh: inbox po staniciach (vlastná časť úložiska), `checkSaveable` len raz (dnes v `saveSections` aj vo vnútornom `save`), zlúčiť flush z commitu s autosave tam, kde to P0 pravidlá dovolia.
3. **Stránka denníka s prefixom** (91-160 ms na klik). Dotaz prejde všetky segmenty, cache drží 12, takže sa opakovane načítavajú a znova hashujú. Návrh: do manifestu segmentu uložiť množinu typov udalostí a segmenty bez zhody nenačítať; checksum overovať raz za beh procesu.
4. **Ukladanie po dni a autosave** (flush 20-54 ms, autosave tick 4-12 ms, reputácia a kontrakty 1,5-7 ms každé). Návrh: rozložiť uloženia jednotlivých subsystémov do samostatných updatov; rozsekať serializáciu cez `sb2_budget`.
5. **Publikovanie mirroru** (5-13 ms za dirty tick, po dni 11-20 ms). Návrh: počítať deltu len zo zmenených skupín (dirty príznaky), rozdeliť collect a delta do dvoch updatov.
6. **Scheduler konvojov** je po oprave stále najväčšia fáza (10 / 52 ms). Návrh: cache trás medzi dňami (vzdialenosti a kandidáti sa menia len pri registrácii stanice); rieši aj bod 1.
7. **World server: agent a terminál** (`trade`, doručenie, `stationStepWorld` 4-13 ms; `getBreakdown` 4-6 ms, odpoveď 45 KB). Návrh: nevalidovať celý market state pri nezmenenej revízii, cache breakdownu podľa revízie, krok viac dní rozdeliť po dňoch.
8. **Klient: jednorazové špičky** (init terminálu 5-12 ms, otvorenie záložky 1,5-5 ms, prekreslenie trhu 2-5 ms, rebuild mapy 4-10 ms). Neopakujú sa každý frame a zmestia sa do 16 ms. Návrh, ak budú viditeľné: plniť zoznamy po dávkach ako `sb2_almanac_panel`.
9. **Merchant hook so studenou cache** (2-4,5 ms po expirácii TTL 20 s). Návrh: snapshot obnovovať len pri zmene `sb2_market_rev`.
10. **Správy hráča** (`repTrade`, `powerInvest`, `companyDeposit`, `companyLedger` 2-7 ms) a **firemný tick / uloženie elektrární** (2-5 ms). Moduly firmy a elektrární v tejto úlohe neupravované; drahá časť je najskôr zápis do úložiska (odhad, neprofilované).
11. **Predpoveď (almanac)**: rez má medián 1,0 ms, p99 1,0-3,5 ms; mierne prestreľuje, ponechať.

V rozpočte: prázdny tick hosta (0,03 ms), idle update panelov, mapa pri pohybe kamery, grid monitor, terraforming core, colný sken, merchant hook s teplou cache.

Na sledovanie: inboxy nenavštevovaných staníc rastú (363 KB pri 100 staniciach) a predražujú každý flush.

## 4. Opravy v tomto PR

Starý a nový kód porovnaný striedavo v jednom procese, medián v ms (Lua 5.1; 5.3 vyzerá podobne). Výsledky sú identické: rovnaké checksumy, rovnaké chybové hlásky, rovnaký universe po `scheduleDay`.

| Funkcia | 30 st. pred | po | 100 st. pred | po |
|---|---|---|---|---|
| `sb2_storage.fingerprint(universe)` (4 bajty na krok) | 13,4 | 8,9 | 31,0 | 22,6 |
| `sb2_storage.checkSaveable(universe)` (cesta sa skladá až pri chybe) | 1,8 | 0,64 | 9,7 | 3,4 |
| trade presence pre FIS (jeden prechod konvojov) | 2,3 | 0,06 | 9,8 | 0,14 |
| `sb2_trade_flow.scheduleDay` (kandidáti z tags raz na kategóriu) | 16,1 | 10,2 | 70 | 52 |

## 5. Veľkosti serializovaných dát (KB, odhad JSON)

| Dáta | 8 st. | 30 st. | 100 st. |
|---|---|---|---|
| world property: market state of one station | 77.4 | 86.2 | 85.2 |
| universe state (all) | 16.1 | 144.4 | 553.1 |
| known_stations | 6.8 | 25.3 | 94.2 |
| trade_flows | 7.3 | 29.5 | 88.5 |
| inboxes | 1.0 | 87.2 | 362.9 |
| faction state | 3.7 | 6.6 | 15.0 |
| mod storage total (all keys) | 366.0 | 807.9 | 1324.1 |
| key group sb2_event_log | 222.3 | 507.2 | 605.1 |
| key group sb | 68.3 | 97.9 | 130.0 |
| key group sb2_company_ledger | 59.7 | 60.3 | 42.7 |
| key group sb2_economy_global | 15.4 | 142.3 | 546.0 |
| key group host_active | 0.1 | 0.1 | 0.1 |
| key group history_migration | 0.1 | 0.1 | 0.1 |
| mirror full snapshot (to a client) | 15.8 | 37.2 | 87.1 |
| breakdown reply (object -> pane) | 44.6 | 44.8 | 44.2 |

## 6. Namerané časy, GC beží (ms: medián / p99 / max)

### Denný krok (universe)

Rozpočet: raz za herný deň (30 min); väčší len ak je rozsekaný alebo mimo hot path.

| Operácia | 5.1 / 8 st. | 5.1 / 30 st. | 5.1 / 100 st. | 5.3 / 8 st. | 5.3 / 30 st. | 5.3 / 100 st. |
|---|---|---|---|---|---|---|
| host update on a new day (whole) | 29.5 / 39.7 / 39.7 | 83.9 / 108 / 108 | 183 / 213 / 213 | 19.3 / 27.5 / 27.5 | 58.8 / 67.8 / 67.8 | 145 / 190 / 190 |
| catch-up: 5 days in one update | 74.3 / 95.3 / 95.3 | 183 / 202 / 202 | 609 / 650 / 650 | 42.5 / 56.5 / 56.5 | 173 / 199 / 199 | 476 / 499 / 499 |
| catch-up: 100 days away (window 5) | 74.8 / 77.4 / 77.4 | 220 / 254 / 254 | 524 / 613 / 613 | 44.2 / 51.4 / 51.4 | 182 / 193 / 193 | 582 / 596 / 596 |
| admin advance day (/sb2 day) | 43.9 / 57.1 / 57.1 | 99.7 / 125 / 125 | 267 / 311 / 311 | 27.6 / 33.7 / 33.7 | 105 / 118 / 118 | 218 / 262 / 262 |

### Ticky universe hosta

Rozpočet: < 1 ms na tick.

| Operácia | 5.1 / 8 st. | 5.1 / 30 st. | 5.1 / 100 st. | 5.3 / 8 st. | 5.3 / 30 st. | 5.3 / 100 st. |
|---|---|---|---|---|---|---|
| host update, idle (no day, no autosave) | 0.04 / 0.20 / 0.39 | 0.03 / 0.03 / 0.07 | 0.03 / 0.17 / 0.23 | 0.04 / 0.16 / 0.69 | 0.04 / 0.06 / 0.12 | 0.03 / 0.06 / 0.14 |
| host update, autosave tick (every 60 s) | 2.09 / 2.92 / 2.92 | 3.54 / 6.24 / 6.24 | 12.0 / 14.2 / 14.2 | 1.45 / 1.64 / 1.64 | 3.61 / 5.22 / 5.22 | 9.97 / 11.0 / 11.0 |
| host update, mirror publish tick (dirty) | 4.12 / 5.79 / 5.79 | 5.17 / 8.65 / 8.65 | 13.3 / 17.9 / 17.9 | 3.43 / 3.63 / 3.63 | 6.16 / 8.55 / 8.55 | 14.3 / 19.3 / 19.3 |
| almanac forecast slice (budget 1 ms) | 0.87 / 1.12 / 1.12 | 0.99 / 1.51 / 1.75 | 1.00 / 2.68 / 3.48 | 0.79 / 1.17 / 1.21 | 0.99 / 1.46 / 1.51 | 1.00 / 2.48 / 3.11 |

### Universe správy (handlery)

Rozpočet: < 1 ms; jednorazová akcia hráča do cca 5 ms je tolerovateľná.

| Operácia | 5.1 / 8 st. | 5.1 / 30 st. | 5.1 / 100 st. | 5.3 / 8 st. | 5.3 / 30 st. | 5.3 / 100 st. |
|---|---|---|---|---|---|---|
| getFactions | 0.08 / 0.19 / 0.19 | 0.07 / 0.12 / 0.12 | 0.16 / 0.28 / 0.28 | 0.05 / 0.11 / 0.11 | 0.09 / 0.24 / 0.24 | 0.14 / 0.36 / 0.36 |
| register (known station) | 0.00 / 0.07 / 0.07 | 0.00 / 0.02 / 0.02 | 0.00 / 0.07 / 0.07 | 0.00 / 0.02 / 0.02 | 0.00 / 0.04 / 0.04 | 0.00 / 0.04 / 0.04 |
| eventLog first page (limit 40) | 0.80 / 1.13 / 1.13 | 0.96 / 1.17 / 1.17 | 0.65 / 1.31 / 1.31 | 0.45 / 0.75 / 0.75 | 0.86 / 1.52 / 1.52 | 0.61 / 0.94 / 0.94 |
| eventLog boss page (prefix) | 57.5 / 75.2 / 75.2 | 90.6 / 126 / 126 | 107 / 160 / 160 | 41.2 / 47.7 / 47.7 | 80.5 / 111 / 111 | 84.2 / 126 / 126 |
| contracts list | 0.08 / 0.75 / 0.75 | 0.76 / 0.92 / 0.92 | 1.04 / 2.02 / 2.02 | 0.07 / 0.17 / 0.17 | 0.60 / 1.21 / 1.21 | 1.44 / 1.73 / 1.73 |
| reputation view | 0.02 / 0.09 / 0.09 | 0.02 / 0.05 / 0.05 | 0.01 / 0.05 / 0.05 | 0.02 / 0.05 / 0.05 | 0.02 / 0.05 / 0.05 | 0.02 / 0.06 / 0.06 |
| repTrade (player trade) | 4.69 / 4.97 / 4.97 | 2.85 / 3.63 / 3.63 | 3.59 / 6.91 / 6.91 | 3.84 / 4.07 / 4.07 | 4.53 / 4.82 / 4.82 | 3.37 / 5.85 / 5.85 |
| bountyOffers | 0.01 / 0.06 / 0.06 | 0.01 / 0.05 / 0.05 | 0.01 / 0.08 / 0.08 | 0.01 / 0.03 / 0.03 | 0.01 / 0.06 / 0.06 | 0.01 / 0.08 / 0.08 |
| powerStatus (territory view) | 0.02 / 0.15 / 0.15 | 0.04 / 0.09 / 0.09 | 0.17 / 0.28 / 0.28 | 0.03 / 0.06 / 0.06 | 0.06 / 0.16 / 0.16 | 0.12 / 0.27 / 0.27 |
| powerInvest | 7.23 / 13.0 / 13.0 | 4.81 / 7.31 / 7.31 | 5.00 / 8.62 / 8.62 | 5.47 / 9.81 / 9.81 | 6.23 / 10.8 / 10.8 | 4.54 / 7.57 / 7.57 |
| companyStatus | 0.53 / 3.86 / 3.86 | 0.28 / 3.24 / 3.24 | 0.31 / 2.42 / 2.42 | 0.48 / 3.29 / 3.29 | 0.41 / 2.91 / 2.91 | 0.31 / 2.14 / 2.14 |
| companyLedger (50 rows) | 4.15 / 4.55 / 4.55 | 2.38 / 4.20 / 4.20 | 2.33 / 2.99 / 2.99 | 3.13 / 3.62 / 3.62 | 3.18 / 3.34 / 3.34 | 1.91 / 2.85 / 2.85 |
| companyDeposit | 3.87 / 4.31 / 4.31 | 3.41 / 3.70 / 3.70 | 2.51 / 4.27 / 4.27 | 3.17 / 3.45 / 3.45 | 2.81 / 3.07 / 3.07 | 2.01 / 2.11 / 2.11 |
| customsArrival | 0.06 / 0.27 / 0.27 | 0.04 / 0.11 / 0.11 | 0.04 / 0.17 / 0.17 | 0.05 / 0.12 / 0.12 | 0.06 / 0.17 / 0.17 | 0.04 / 0.17 / 0.17 |
| almanac slice for a station (cached forecast) | 0.47 / 0.77 / 0.77 | 0.65 / 0.69 / 0.69 | 0.38 / 0.72 / 0.72 | 0.38 / 0.45 / 0.45 | 0.58 / 0.62 / 0.62 | 0.21 / 0.47 / 0.47 |
| mirrorResync (full snapshot) | 1.93 / 3.30 / 3.30 | 2.72 / 4.43 / 4.43 | 7.70 / 10.4 / 10.4 | 1.07 / 1.31 / 1.31 | 2.60 / 2.70 / 2.70 | 6.28 / 10.0 / 10.0 |

### Návšteva stanice (relay)

Rozpočet: udalosť; < 1 ms na frame alebo rozsekať.

| Operácia | 5.1 / 8 st. | 5.1 / 30 st. | 5.1 / 100 st. | 5.3 / 8 st. | 5.3 / 30 st. | 5.3 / 100 st. |
|---|---|---|---|---|---|---|
| 1. agent hello (world server) | 4.07 / 6.27 / 6.27 | 2.37 / 4.14 / 4.14 | 2.37 / 4.18 / 4.18 | 2.26 / 3.42 / 3.42 | 2.32 / 3.68 / 3.68 | 2.22 / 3.66 / 3.66 |
| 2. relayHello = prepareDelivery + flush (universe) | 1.38 / 23.9 / 23.9 | 35.0 / 73.8 / 73.8 | 79.4 / 136 / 136 | 0.87 / 13.0 / 13.0 | 30.8 / 61.4 / 61.4 | 71.3 / 113 / 113 |
| 3. agent deliver = load, step, save (world server) | 13.6 / 19.0 / 19.0 | 8.38 / 14.5 / 14.5 | 8.11 / 14.0 / 14.0 | 9.17 / 12.0 / 12.0 | 8.19 / 11.9 / 11.9 | 7.71 / 12.1 / 12.1 |
| 4. relayCommit = commit + flush (universe) | 3.73 / 25.6 / 25.6 | 38.9 / 80.3 / 80.3 | 101 / 169 / 169 | 2.95 / 17.9 / 17.9 | 38.0 / 65.2 / 65.2 | 88.6 / 147 / 147 |

### Station agent (world server)

Rozpočet: < 1 ms na tick entity.

| Operácia | 5.1 / 8 st. | 5.1 / 30 st. | 5.1 / 100 st. | 5.3 / 8 st. | 5.3 / 30 st. | 5.3 / 100 st. |
|---|---|---|---|---|---|---|
| hello (load + validate market state) | 4.11 / 21.6 / 21.6 | 2.47 / 12.7 / 12.7 | 2.26 / 4.05 / 4.05 | 2.21 / 8.30 / 8.30 | 2.37 / 11.0 / 11.0 | 2.24 / 3.40 / 3.40 |
| trade (load, apply, save) | 6.06 / 17.4 / 17.4 | 4.92 / 10.3 / 10.3 | 4.39 / 9.00 / 9.00 | 2.82 / 10.8 / 10.8 | 6.42 / 18.5 / 18.5 | 4.08 / 6.65 / 6.65 |
| stationStepWorld, 1 day (on visit) | 7.47 / 10.5 / 10.5 | 5.70 / 11.5 / 11.5 | 3.99 / 6.54 / 6.54 | 5.06 / 18.1 / 18.1 | 4.00 / 15.3 / 15.3 | 3.79 / 6.04 / 6.04 |
| stationStepWorld, 5 days (on visit) | 15.8 / 41.8 / 41.8 | 12.5 / 26.7 / 26.7 | 7.50 / 13.1 / 13.1 | 11.8 / 23.9 / 23.9 | 7.96 / 34.8 / 34.8 | 12.2 / 12.5 / 12.5 |

### Serializácia

Rozpočet: mimo hot path, inak rozsekať.

| Operácia | 5.1 / 8 st. | 5.1 / 30 st. | 5.1 / 100 st. | 5.3 / 8 st. | 5.3 / 30 st. | 5.3 / 100 st. |
|---|---|---|---|---|---|---|
| validateUniverse | 0.01 / 0.04 / 0.04 | 0.01 / 0.03 / 0.03 | 0.01 / 0.03 / 0.03 | 0.00 / 0.01 / 0.01 | 0.00 / 0.03 / 0.03 | 0.01 / 0.05 / 0.05 |
| checkSaveable(universe) | 0.26 / 2.01 / 2.01 | 2.33 / 2.63 / 2.63 | 5.05 / 9.24 / 9.24 | 0.23 / 0.25 / 0.25 | 1.19 / 2.10 / 2.10 | 4.36 / 5.60 / 5.60 |
| save universe, nothing dirty (manifest only) | 0.49 / 1.64 / 1.64 | 2.45 / 2.85 / 2.85 | 5.54 / 6.49 / 6.49 | 0.24 / 0.30 / 0.30 | 1.48 / 1.92 / 1.92 | 4.84 / 5.58 / 5.58 |
| save universe, all sections dirty | 5.74 / 8.31 / 8.31 | 35.9 / 41.2 / 41.2 | 121 / 150 / 150 | 2.57 / 4.08 / 4.08 | 23.4 / 34.2 / 34.2 | 83.2 / 126 / 126 |
| load universe (checksum verify) | 2.79 / 2.83 / 2.83 | 24.8 / 26.8 / 26.8 | 78.3 / 98.8 / 98.8 | 2.34 / 2.37 / 2.37 | 12.6 / 12.8 / 12.8 | 48.4 / 63.4 / 63.4 |
| save faction state | 0.43 / 0.56 / 0.56 | 0.72 / 1.17 / 1.17 | 0.89 / 1.05 / 1.05 | 0.43 / 0.46 / 0.46 | 0.40 / 0.84 / 0.84 | 0.85 / 1.06 / 1.06 |
| mod storage size estimate of universe (only near limit) | 1.38 / 1.80 / 1.80 | 10.2 / 12.6 / 12.6 | 38.4 / 46.1 / 46.1 | 1.33 / 1.35 / 1.35 | 8.44 / 11.3 / 11.3 | 38.4 / 43.2 / 43.2 |
| event log: append one record | 0.00 / 0.06 / 0.06 | 0.00 / 0.07 / 0.07 | 0.00 / 0.09 / 0.09 | 0.00 / 0.04 / 0.04 | 0.00 / 0.03 / 0.03 | 0.00 / 0.04 / 0.04 |
| event log: flush after one append | 1.06 / 1.24 / 1.24 | 2.28 / 2.59 / 2.59 | 2.10 / 2.84 / 2.84 | 1.00 / 1.01 / 1.01 | 1.19 / 1.46 / 1.46 | 2.28 / 2.72 / 2.72 |
| event log: query 40 newest | 0.82 / 1.61 / 1.61 | 0.84 / 0.99 / 0.99 | 0.78 / 0.91 / 0.91 | 0.81 / 0.88 / 0.88 | 0.47 / 0.62 / 0.62 | 0.72 / 0.79 / 0.79 |
| mirror: collect entries | 0.32 / 0.74 / 0.74 | 0.45 / 0.83 / 0.83 | 1.18 / 1.74 / 1.74 | 0.26 / 0.27 / 0.27 | 0.28 / 0.37 / 0.37 | 1.03 / 1.67 / 1.67 |

### Terminál (server objektu)

Rozpočet: < 1 ms na tick entity (tu: odpoveď na správu).

| Operácia | 5.1 / 8 st. | 5.1 / 30 st. | 5.1 / 100 st. | 5.3 / 8 st. | 5.3 / 30 st. | 5.3 / 100 st. |
|---|---|---|---|---|---|---|
| terminal: getBreakdown (server side of Market tab) | 6.27 / 21.1 / 21.1 | 5.85 / 7.41 / 7.41 | 4.31 / 5.47 / 5.47 | 4.25 / 8.06 / 8.06 | 4.64 / 5.46 / 5.46 | 4.26 / 5.03 / 5.03 |
| terminal: getForecastInputs (server side of Outlook) | 7.16 / 19.2 / 19.2 | 7.02 / 8.95 / 8.95 | 5.28 / 6.56 / 6.56 | 5.26 / 18.9 / 18.9 | 5.27 / 5.99 / 5.99 | 5.00 / 5.79 / 5.79 |

### Merchant hook (otvorenie obchodu)

Rozpočet: < 1 ms na frame.

| Operácia | 5.1 / 8 st. | 5.1 / 30 st. | 5.1 / 100 st. | 5.3 / 8 st. | 5.3 / 30 st. | 5.3 / 100 st. |
|---|---|---|---|---|---|---|
| open merchant, 1 item, cold cache (load + snapshot) | 4.42 / 5.18 / 5.18 | 4.43 / 4.74 / 4.74 | 2.30 / 3.31 / 3.31 | 2.13 / 3.47 / 3.47 | 3.19 / 3.56 / 3.56 | 2.04 / 2.24 / 2.24 |
| open merchant, 150-item inventory, cold cache | 4.42 / 5.10 / 5.10 | 4.61 / 4.96 / 4.96 | 2.05 / 3.94 / 3.94 | 2.21 / 4.48 / 4.48 | 3.45 / 3.84 / 3.84 | 3.41 / 3.54 / 3.54 |
| open merchant, 1 item, warm cache | 0.07 / 0.28 / 0.28 | 0.07 / 0.10 / 0.10 | 0.04 / 0.06 / 0.06 | 0.04 / 0.04 / 0.04 | 0.06 / 0.14 / 0.14 | 0.04 / 0.06 / 0.06 |
| open merchant, 150-item inventory, warm cache | 0.27 / 0.50 / 0.50 | 0.27 / 0.49 / 0.49 | 0.32 / 0.49 / 0.49 | 0.14 / 0.23 / 0.23 | 0.25 / 0.33 / 0.33 | 0.29 / 0.39 / 0.39 |
| onTrade (report + send) | 0.01 / 0.06 / 0.06 | 0.01 / 0.05 / 0.05 | 0.01 / 0.04 / 0.04 | 0.00 / 0.01 / 0.01 | 0.00 / 0.03 / 0.03 | 0.01 / 0.03 / 0.03 |

### Colný sken pri prílete

Rozpočet: < 1 ms.

| Operácia | 5.1 / 8 st. | 5.1 / 30 st. | 5.1 / 100 st. | 5.3 / 8 st. | 5.3 / 30 st. | 5.3 / 100 st. |
|---|---|---|---|---|---|---|
| inventory scan, 240 stacks, first arrival | 0.50 / 0.58 / 0.58 | 0.53 / 0.58 / 0.58 | 0.27 / 0.46 / 0.46 | 0.40 / 0.53 / 0.53 | 0.44 / 0.50 / 0.50 | 0.45 / 0.49 / 0.49 |
| inventory scan, 240 stacks, cached | 0.17 / 0.30 / 0.30 | 0.20 / 0.38 / 0.38 | 0.14 / 0.20 / 0.20 | 0.09 / 0.10 / 0.10 | 0.14 / 0.22 / 0.22 | 0.09 / 0.12 / 0.12 |

### Panely (klient)

Rozpočet: < 1 ms na update(); jednorazové otvorenie záložky do 1 frame (16 ms) neseká viditeľne.

| Operácia | 5.1 / 8 st. | 5.1 / 30 st. | 5.1 / 100 st. | 5.3 / 8 st. | 5.3 / 30 st. | 5.3 / 100 st. |
|---|---|---|---|---|---|---|
| init() of the terminal pane (without replies) | 12.2 / 12.2 / 12.2 | 11.7 / 11.7 / 11.7 | 5.75 / 5.75 / 5.75 | 8.23 / 8.23 / 8.23 | 9.08 / 9.08 / 9.08 | 5.42 / 5.42 / 5.42 |
| Market: re-render rows (filter button) | 4.90 / 5.57 / 5.57 | 4.66 / 5.55 / 5.55 | 2.19 / 3.29 / 3.29 | 2.23 / 3.59 / 3.59 | 3.18 / 4.03 / 4.03 | 2.11 / 3.01 / 3.01 |
| Market: select a row (detail) | 0.08 / 0.33 / 0.33 | 0.07 / 0.32 / 0.32 | 0.04 / 0.17 / 0.17 | 0.04 / 0.09 / 0.09 | 0.06 / 0.21 / 0.21 | 0.04 / 0.15 / 0.15 |
| Market: open/refresh - worst frame | 5.46 / 5.98 / 5.98 | 5.22 / 5.25 / 5.25 | 3.87 / 4.46 / 4.46 | 2.55 / 3.94 / 3.94 | 3.59 / 4.12 / 4.12 | 2.56 / 3.97 / 3.97 |
| Graph: redraw for a selected row | 0.34 / 0.74 / 0.74 | 0.57 / 1.06 / 1.06 | 0.41 / 0.74 / 0.74 | 0.16 / 0.23 / 0.23 | 0.24 / 0.56 / 0.56 | 0.24 / 0.45 / 0.45 |
| Chain: toggle recipe chain of a row | 0.21 / 0.27 / 0.27 | 0.20 / 0.35 / 0.35 | 0.19 / 0.26 / 0.26 | 0.11 / 0.12 / 0.12 | 0.11 / 0.15 / 0.15 | 0.18 / 0.22 / 0.22 |
| Factions tab: open - worst frame | 1.53 / 1.79 / 1.79 | 3.63 / 4.41 / 4.41 | 4.70 / 7.13 / 7.13 | 0.66 / 0.68 / 0.68 | 2.56 / 2.96 / 2.96 | 3.93 / 4.44 / 4.44 |
| Territory view: open - worst frame | 1.57 / 2.44 / 2.44 | 1.75 / 3.50 / 3.50 | 1.44 / 4.75 / 4.75 | 0.63 / 1.41 / 1.41 | 1.31 / 2.62 / 2.62 | 0.89 / 2.72 / 2.72 |
| Convoys tab: open - worst frame | 5.40 / 5.60 / 5.60 | 5.00 / 5.38 / 5.38 | 3.97 / 4.74 / 4.74 | 2.30 / 3.72 / 3.72 | 4.07 / 4.40 / 4.40 | 2.63 / 4.01 / 4.01 |
| Log tab: first open - worst frame | 2.98 / 3.28 / 3.28 | 3.51 / 3.65 / 3.65 | 2.76 / 2.91 / 2.91 | 1.41 / 1.54 / 1.54 | 2.69 / 2.83 / 2.83 | 2.68 / 2.72 / 2.72 |
| Log: switch filter (re-render) | 1.14 / 1.62 / 1.62 | 1.83 / 2.29 / 2.29 | 1.73 / 2.06 / 2.06 | 0.51 / 0.86 / 0.86 | 1.50 / 2.00 / 2.00 | 1.50 / 1.80 / 1.80 |
| Log: select a record (cause chain) | 0.05 / 0.23 / 0.23 | 0.06 / 0.20 / 0.20 | 0.05 / 0.16 / 0.16 | 0.03 / 0.11 / 0.11 | 0.04 / 0.14 / 0.14 | 0.07 / 0.10 / 0.10 |
| Bosses view: open - worst frame | 0.82 / 2.93 / 2.93 | 0.69 / 2.66 / 2.66 | 0.52 / 1.68 / 1.68 | 0.25 / 0.93 / 0.93 | 0.55 / 2.03 / 2.03 | 0.51 / 1.54 / 1.54 |
| Contracts tab: open - worst frame | 1.52 / 1.69 / 1.69 | 2.24 / 2.92 / 2.92 | 1.63 / 1.77 / 1.77 | 0.71 / 0.73 / 0.73 | 1.70 / 1.78 / 1.78 | 1.58 / 2.31 / 2.31 |
| Outlook tab: open - worst update() | 1.65 / 1.80 / 1.80 | 1.60 / 1.78 / 1.78 | 1.15 / 1.15 / 1.15 | 1.19 / 1.26 / 1.26 | 1.35 / 1.67 / 1.67 | 1.23 / 1.31 / 1.31 |
| Outlook tab: working update() (price job / list fill) | 1.00 / 1.80 / 1.80 | 0.99 / 1.78 / 1.78 | 1.00 / 1.15 / 1.15 | 0.99 / 1.26 / 1.26 | 1.00 / 1.67 / 1.67 | 1.00 / 1.31 / 1.31 |
| idle update() (no pending reply) | 0.00 / 0.00 / 0.00 | 0.00 / 0.00 / 0.00 | 0.00 / 0.00 / 0.01 | 0.00 / 0.00 / 0.00 | 0.00 / 0.00 / 0.00 | 0.00 / 0.00 / 0.00 |
| Company pane: money - worst frame | 0.14 / 0.17 / 0.17 | 0.14 / 0.16 / 0.16 | 0.11 / 0.11 / 0.11 | 0.05 / 0.06 / 0.06 | 0.09 / 0.09 / 0.09 | 0.08 / 0.18 / 0.18 |
| Company pane: members - worst frame | 0.15 / 0.16 / 0.16 | 0.16 / 0.17 / 0.17 | 0.09 / 0.13 / 0.13 | 0.06 / 0.09 / 0.09 | 0.07 / 0.11 / 0.11 | 0.09 / 0.11 / 0.11 |
| Company pane: ledger - worst frame | 0.65 / 0.81 / 0.81 | 0.69 / 0.73 / 0.73 | 0.34 / 0.35 / 0.35 | 0.24 / 0.31 / 0.31 | 0.32 / 0.47 / 0.47 | 0.42 / 0.60 / 0.60 |

### Mapa (overlay v kokpite)

Rozpočet: < 1 ms na frame.

| Operácia | 5.1 / 8 st. | 5.1 / 30 st. | 5.1 / 100 st. | 5.3 / 8 st. | 5.3 / 30 st. | 5.3 / 100 st. |
|---|---|---|---|---|---|---|
| fallback drawRect: idle frame | 0.01 / 0.01 / 0.02 | 0.01 / 0.03 / 0.03 | 0.02 / 0.03 / 0.04 | 0.01 / 0.01 / 0.01 | 0.01 / 0.01 / 0.01 | 0.02 / 0.03 / 0.03 |
| fallback drawRect: frame while the camera moves | 0.10 / 0.58 / 0.90 | 0.18 / 0.33 / 0.35 | 0.23 / 0.41 / 0.46 | 0.09 / 0.18 / 0.21 | 0.18 / 0.33 / 0.35 | 0.39 / 0.53 / 0.62 |
| fallback drawRect: rebuild (layer toggle) | 1.53 / 1.81 / 1.81 | 3.96 / 4.34 / 4.34 | 6.57 / 11.4 / 11.4 | 0.82 / 1.32 / 1.32 | 2.92 / 3.85 / 3.85 | 6.25 / 10.1 / 10.1 |
| fallback drawRect: data poll / refresh frame | 0.07 / 0.07 / 0.07 | 0.09 / 0.10 / 0.10 | 0.08 / 0.10 / 0.10 | 0.01 / 0.05 / 0.05 | 0.04 / 0.06 / 0.06 | 0.10 / 0.12 / 0.12 |
| engine layers F14: idle frame | 0.00 / 0.01 / 0.03 | 0.00 / 0.01 / 0.01 | 0.00 / 0.00 / 0.00 | 0.00 / 0.00 / 0.00 | 0.00 / 0.01 / 0.01 | 0.00 / 0.00 / 0.01 |
| engine layers F14: frame while the camera moves | 0.00 / 0.01 / 0.04 | 0.00 / 0.01 / 0.04 | 0.00 / 0.01 / 0.02 | 0.00 / 0.01 / 0.02 | 0.00 / 0.01 / 0.02 | 0.00 / 0.01 / 0.04 |
| engine layers F14: rebuild (layer toggle) | 1.50 / 2.02 / 2.02 | 3.96 / 5.32 / 5.32 | 6.44 / 10.8 / 10.8 | 0.78 / 1.90 / 1.90 | 2.23 / 3.71 / 3.71 | 6.11 / 9.99 / 9.99 |
| engine layers F14: data poll / refresh frame | 0.04 / 0.05 / 0.05 | 0.05 / 0.05 / 0.05 | 0.02 / 0.03 / 0.03 | 0.01 / 0.02 / 0.02 | 0.02 / 0.03 / 0.03 | 0.03 / 0.03 / 0.03 |

### Grid monitor

Rozpočet: < 1 ms na tick.

| Operácia | 5.1 / 8 st. | 5.1 / 30 st. | 5.1 / 100 st. | 5.3 / 8 st. | 5.3 / 30 st. | 5.3 / 100 st. |
|---|---|---|---|---|---|---|
| monitor update() (1/s): state tracker | 0.00 / 0.00 / 0.00 | 0.00 / 0.00 / 0.00 | 0.00 / 0.00 / 0.00 | 0.00 / 0.00 / 0.00 | 0.00 / 0.00 / 0.00 | 0.00 / 0.00 / 0.00 |
| getInfo: model from 100 consumers | 0.10 / 0.24 / 0.24 | 0.10 / 0.20 / 0.20 | 0.09 / 0.15 / 0.15 | 0.05 / 0.07 / 0.07 | 0.09 / 0.12 / 0.12 | 0.06 / 0.10 / 0.10 |
| pane render model, 100 rows | 0.29 / 0.39 / 0.39 | 0.31 / 0.44 / 0.44 | 0.35 / 0.42 / 0.42 | 0.15 / 0.29 / 0.29 | 0.26 / 0.31 / 0.31 | 0.15 / 0.22 / 0.22 |

### Terraforming core

Rozpočet: < 1 ms na tick.

| Operácia | 5.1 / 8 st. | 5.1 / 30 st. | 5.1 / 100 st. | 5.3 / 8 st. | 5.3 / 30 st. | 5.3 / 100 st. |
|---|---|---|---|---|---|---|
| core update(), no project (1/s) | 0.00 / 0.01 / 0.01 | 0.00 / 0.01 / 0.01 | 0.00 / 0.00 / 0.00 | 0.00 / 0.00 / 0.00 | 0.00 / 0.00 / 0.00 | 0.00 / 0.00 / 0.00 |
| core update(), running project (1/s) | 0.02 / 0.03 / 0.03 | 0.02 / 0.06 / 0.06 | 0.01 / 0.02 / 0.02 | 0.02 / 0.02 / 0.02 | 0.02 / 0.02 / 0.02 | 0.02 / 0.04 / 0.04 |
| core pane model (every 2 s while open) | 0.03 / 0.11 / 0.11 | 0.03 / 0.12 / 0.12 | 0.02 / 0.09 / 0.09 | 0.02 / 0.03 / 0.03 | 0.02 / 0.05 / 0.05 | 0.02 / 0.07 / 0.07 |
| day close (/sb2 tf day) | 0.10 / 0.21 / 0.21 | 0.10 / 0.24 / 0.24 | 0.07 / 0.13 / 0.13 | 0.05 / 0.09 / 0.09 | 0.09 / 0.18 / 0.18 | 0.05 / 0.14 / 0.14 |

## 7. Namerané časy, GC zastavený (ms: medián / p99 / max)

Merané len tam, kde sa dalo vzorku izolovať; kde chýba riadok, operácia sa merala iba s bežiacim GC.

### Denný krok (universe)

Rozpočet: raz za herný deň (30 min); väčší len ak je rozsekaný alebo mimo hot path.

| Operácia | 5.1 / 8 st. | 5.1 / 30 st. | 5.1 / 100 st. | 5.3 / 8 st. | 5.3 / 30 st. | 5.3 / 100 st. |
|---|---|---|---|---|---|---|
| host update on a new day (whole) | 31.6 / 34.6 / 34.6 | 80.5 / 83.9 / 83.9 | 170 / 192 / 192 | 24.5 / 27.9 / 27.9 | 55.6 / 64.9 / 64.9 | 159 / 173 / 173 |
| catch-up: 5 days in one update | 63.7 / 65.7 / 65.7 | 139 / 172 / 172 | 490 / 508 / 508 | 44.8 / 51.1 / 51.1 | 154 / 179 / 179 | 422 / 455 / 455 |
| catch-up: 100 days away (window 5) | 76.0 / 76.3 / 76.3 | 169 / 186 / 186 | 519 / 585 / 585 | 49.9 / 53.1 / 53.1 | 175 / 179 / 179 | 535 / 537 / 537 |

### Fázy denného kroku

Rozpočet: súčasť denného kroku.

| Operácia | 5.1 / 8 st. | 5.1 / 30 st. | 5.1 / 100 st. | 5.3 / 8 st. | 5.3 / 30 st. | 5.3 / 100 st. |
|---|---|---|---|---|---|---|
| trade flow (scheduleDay) | 3.00 / 3.82 / 3.82 | 13.7 / 72.0 / 72.0 | 53.8 / 75.3 / 75.3 | 1.79 / 2.96 / 2.96 | 11.8 / 15.0 / 15.0 | 42.6 / 64.6 / 64.6 |
|   of it: arrivals | 0.03 / 0.03 / 0.03 | 0.05 / 0.06 / 0.06 | 0.10 / 0.11 / 0.11 | 0.01 / 0.02 / 0.02 | 0.04 / 0.05 / 0.05 | 0.07 / 0.19 / 0.19 |
|   of it: inbox cap | 0.05 / 0.11 / 0.11 | 0.10 / 0.17 / 0.17 | 0.24 / 0.37 / 0.37 | 0.02 / 0.03 / 0.03 | 0.09 / 0.13 / 0.13 | 0.24 / 0.35 / 0.35 |
|   trade presence (FIS context) | 0.00 / 0.00 / 0.00 | 0.00 / 0.00 / 0.00 | 0.00 / 0.00 / 0.00 | 0.00 / 0.00 / 0.00 | 0.00 / 0.00 / 0.00 | 0.00 / 0.00 / 0.00 |
| supply + chains | 0.18 / 0.45 / 0.45 | 0.64 / 4.41 / 4.41 | 3.34 / 5.37 / 5.37 | 0.11 / 0.15 / 0.15 | 0.69 / 0.77 / 0.77 | 4.07 / 5.02 / 5.02 |
| factions (FIS dayTick) | 0.42 / 1.44 / 1.44 | 2.20 / 7.13 / 7.13 | 9.79 / 11.4 / 11.4 | 0.26 / 0.53 / 0.53 | 1.82 / 3.11 / 3.11 | 7.57 / 12.3 / 12.3 |
| faction event prune | 0.00 / 0.01 / 0.01 | 0.00 / 0.01 / 0.01 | 0.00 / 0.01 / 0.01 | 0.00 / 0.01 / 0.01 | 0.00 / 0.01 / 0.01 | 0.00 / 0.01 / 0.01 |
| contracts: before FIS | 0.00 / 0.01 / 0.01 | 0.00 / 0.01 / 0.01 | 0.00 / 0.00 / 0.00 | 0.00 / 0.00 / 0.00 | 0.00 / 0.00 / 0.00 | 0.00 / 0.00 / 0.00 |
| contracts: after FIS | 0.11 / 0.77 / 0.77 | 1.27 / 2.55 / 2.55 | 1.61 / 6.49 / 6.49 | 0.06 / 0.48 / 0.48 | 1.15 / 2.60 / 2.60 | 1.27 / 7.13 / 7.13 |
| reputation | 0.10 / 0.14 / 0.14 | 0.34 / 0.58 / 0.58 | 0.71 / 1.20 / 1.20 | 0.06 / 0.09 / 0.09 | 0.23 / 0.36 / 0.36 | 0.57 / 0.93 / 0.93 |
| bounty: before FIS | 0.02 / 0.02 / 0.02 | 0.01 / 0.03 / 0.03 | 0.01 / 0.02 / 0.02 | 0.01 / 0.02 / 0.02 | 0.01 / 0.01 / 0.01 | 0.01 / 0.02 / 0.02 |
| bounty: after FIS | 0.03 / 0.04 / 0.04 | 0.03 / 0.06 / 0.06 | 0.03 / 0.05 / 0.05 | 0.02 / 0.02 / 0.02 | 0.03 / 0.03 / 0.03 | 0.03 / 0.04 / 0.04 |
| player power: before FIS | 0.06 / 0.09 / 0.09 | 0.12 / 0.19 / 0.19 | 0.26 / 0.31 / 0.31 | 0.03 / 0.05 / 0.05 | 0.11 / 0.13 / 0.13 | 0.23 / 0.29 / 0.29 |
| player power: after FIS | 0.05 / 0.24 / 0.24 | 0.14 / 3.21 / 3.21 | 0.36 / 0.54 / 0.54 | 0.03 / 0.05 / 0.05 | 0.09 / 0.16 / 0.16 | 0.32 / 0.44 / 0.44 |
| event log: day emit | 0.30 / 3.04 / 3.04 | 0.72 / 3.97 / 3.97 | 1.44 / 2.22 / 2.22 | 0.17 / 1.61 / 1.61 | 0.50 / 2.26 / 2.26 | 1.21 / 2.06 / 2.06 |
| event log: flush | 1.36 / 2.30 / 2.30 | 2.78 / 11.8 / 11.8 | 3.53 / 4.76 / 4.76 | 0.93 / 1.61 / 1.61 | 2.20 / 3.30 / 3.30 | 2.31 / 4.04 / 4.04 |
| event log: sync | 0.01 / 0.01 / 0.01 | 0.01 / 0.01 / 0.01 | 0.01 / 0.01 / 0.01 | 0.00 / 0.01 / 0.01 | 0.01 / 0.01 / 0.01 | 0.00 / 0.01 / 0.01 |
| save: economy + factions (core:flush) | 7.35 / 9.14 / 9.14 | 19.8 / 95.1 / 95.1 | 54.0 / 72.2 / 72.2 | 4.11 / 6.96 / 6.96 | 17.0 / 22.3 / 22.3 | 38.8 / 51.0 / 51.0 |
| save: bounty | 0.08 / 0.10 / 0.10 | 0.08 / 0.13 / 0.13 | 0.08 / 0.10 / 0.10 | 0.04 / 0.18 / 0.18 | 0.07 / 0.11 / 0.11 | 0.05 / 0.09 / 0.09 |
| save: reputation | 1.40 / 1.76 / 1.76 | 1.56 / 6.02 / 6.02 | 1.47 / 1.62 / 1.62 | 0.73 / 1.56 / 1.56 | 1.07 / 1.55 / 1.55 | 0.80 / 1.92 / 1.92 |
| save: contracts | 0.83 / 1.37 / 1.37 | 4.42 / 15.9 / 15.9 | 7.49 / 10.3 / 10.3 | 0.55 / 1.24 / 1.24 | 3.06 / 4.59 / 4.59 | 5.39 / 8.82 / 8.82 |
| save: smuggling | 0.00 / 0.01 / 0.01 | 0.00 / 0.01 / 0.01 | 0.00 / 0.01 / 0.01 | 0.00 / 0.00 / 0.00 | 0.00 / 0.00 / 0.00 | 0.00 / 0.00 / 0.00 |
| save: power | 2.98 / 3.24 / 3.24 | 3.80 / 12.0 / 12.0 | 3.41 / 4.96 / 4.96 | 2.20 / 2.58 / 2.58 | 2.44 / 3.22 / 3.22 | 2.52 / 4.23 / 4.23 |
| company tick | 5.45 / 7.21 / 7.21 | 5.10 / 18.2 / 18.2 | 3.17 / 3.42 / 3.42 | 3.29 / 4.63 / 4.63 | 3.79 / 5.49 / 5.49 | 1.82 / 2.88 / 2.88 |
| almanac tick | 0.05 / 0.23 / 0.23 | 0.05 / 0.08 / 0.08 | 0.04 / 0.06 / 0.06 | 0.02 / 0.04 / 0.04 | 0.04 / 0.07 / 0.07 | 0.03 / 0.04 / 0.04 |
| mirror publish (collect + delta) | 4.52 / 5.25 / 5.25 | 11.0 / 40.2 / 40.2 | 19.8 / 25.5 / 25.5 | 2.79 / 4.46 / 4.46 | 8.78 / 10.3 / 10.3 | 15.2 / 24.1 / 24.1 |
|   mirror collect | 0.56 / 2.09 / 2.09 | 0.87 / 5.01 / 5.01 | 1.73 / 1.98 / 1.98 | 0.30 / 0.44 / 0.44 | 0.70 / 1.31 / 1.31 | 1.03 / 2.16 / 2.16 |

### Ticky universe hosta

Rozpočet: < 1 ms na tick.

| Operácia | 5.1 / 8 st. | 5.1 / 30 st. | 5.1 / 100 st. | 5.3 / 8 st. | 5.3 / 30 st. | 5.3 / 100 st. |
|---|---|---|---|---|---|---|
| host update, idle (no day, no autosave) | 0.04 / 0.22 / 0.84 | 0.03 / 0.09 / 0.13 | 0.04 / 0.17 / 0.20 | 0.04 / 0.09 / 0.09 | 0.04 / 0.12 / 0.13 | 0.03 / 0.13 / 0.14 |
| host update, autosave tick (every 60 s) | 2.23 / 2.89 / 2.89 | 3.54 / 6.69 / 6.69 | 12.1 / 14.5 / 14.5 | 1.01 / 2.08 / 2.08 | 3.45 / 5.58 / 5.58 | 9.31 / 11.4 / 11.4 |
| host update, mirror publish tick (dirty) | 4.19 / 5.66 / 5.66 | 5.20 / 8.94 / 8.94 | 17.4 / 20.5 / 20.5 | 3.30 / 4.13 / 4.13 | 6.19 / 8.17 / 8.17 | 16.2 / 19.4 / 19.4 |

### Station agent (world server)

Rozpočet: < 1 ms na tick entity.

| Operácia | 5.1 / 8 st. | 5.1 / 30 st. | 5.1 / 100 st. | 5.3 / 8 st. | 5.3 / 30 st. | 5.3 / 100 st. |
|---|---|---|---|---|---|---|
| hello (load + validate market state) | 3.83 / 5.39 / 5.39 | 2.31 / 3.86 / 3.86 | 2.23 / 3.99 / 3.99 | 2.28 / 2.55 / 2.55 | 2.47 / 3.82 / 3.82 | 2.16 / 3.53 / 3.53 |
| trade (load, apply, save) | 5.71 / 7.62 / 7.62 | 4.75 / 8.52 / 8.52 | 4.49 / 8.03 / 8.03 | 2.68 / 4.03 / 4.03 | 4.30 / 6.48 / 6.48 | 3.88 / 6.21 / 6.21 |
| stationStepWorld, 1 day (on visit) | 7.53 / 18.5 / 18.5 | 3.87 / 6.62 / 6.62 | 3.94 / 6.34 / 6.34 | 4.37 / 5.62 / 5.62 | 3.44 / 5.60 / 5.60 | 5.58 / 5.99 / 5.99 |
| stationStepWorld, 5 days (on visit) | 14.5 / 17.3 / 17.3 | 11.6 / 14.9 / 14.9 | 10.2 / 13.3 / 13.3 | 9.12 / 12.7 / 12.7 | 11.9 / 12.4 / 12.4 | 9.41 / 12.5 / 12.5 |

### Serializácia

Rozpočet: mimo hot path, inak rozsekať.

| Operácia | 5.1 / 8 st. | 5.1 / 30 st. | 5.1 / 100 st. | 5.3 / 8 st. | 5.3 / 30 st. | 5.3 / 100 st. |
|---|---|---|---|---|---|---|
| validateUniverse | 0.04 / 0.05 / 0.05 | 0.03 / 0.04 / 0.04 | 0.03 / 0.04 / 0.04 | 0.01 / 0.03 / 0.03 | 0.03 / 0.04 / 0.04 | 0.03 / 0.04 / 0.04 |
| checkSaveable(universe) | 0.37 / 0.57 / 0.57 | 2.51 / 2.97 / 2.97 | 5.94 / 9.52 / 9.52 | 0.23 / 0.27 / 0.27 | 1.36 / 2.09 / 2.09 | 4.80 / 7.84 / 7.84 |
| save universe, nothing dirty (manifest only) | 0.63 / 2.58 / 2.58 | 2.89 / 3.18 / 3.18 | 5.78 / 10.3 / 10.3 | 0.45 / 0.61 / 0.61 | 1.45 / 2.40 / 2.40 | 5.93 / 8.70 / 8.70 |
| save universe, all sections dirty | 5.82 / 7.63 / 7.63 | 35.9 / 39.3 / 39.3 | 105 / 144 / 144 | 3.93 / 4.38 / 4.38 | 30.1 / 35.0 / 35.0 | 78.5 / 119 / 119 |
| load universe (checksum verify) | 3.40 / 4.26 / 4.26 | 21.6 / 26.5 / 26.5 | 90.3 / 94.3 / 94.3 | 2.34 / 2.38 / 2.38 | 12.8 / 21.9 / 21.9 | 47.3 / 80.0 / 80.0 |
| save faction state | 0.60 / 0.66 / 0.66 | 0.85 / 0.94 / 0.94 | 1.57 / 2.01 / 2.01 | 0.46 / 0.50 / 0.50 | 0.70 / 0.72 / 0.72 | 1.02 / 1.61 / 1.61 |
| mod storage size estimate of universe (only near limit) | 1.48 / 2.18 / 2.18 | 10.4 / 12.7 / 12.7 | 35.7 / 44.2 / 44.2 | 1.31 / 1.35 / 1.35 | 6.47 / 11.0 / 11.0 | 29.5 / 43.6 / 43.6 |
| mirror: collect entries | 0.55 / 0.79 / 0.79 | 0.74 / 3.27 / 3.27 | 1.71 / 3.22 / 3.22 | 0.27 / 0.32 / 0.32 | 0.34 / 1.59 / 1.59 | 1.51 / 2.92 / 2.92 |

### Merchant hook (otvorenie obchodu)

Rozpočet: < 1 ms na frame.

| Operácia | 5.1 / 8 st. | 5.1 / 30 st. | 5.1 / 100 st. | 5.3 / 8 st. | 5.3 / 30 st. | 5.3 / 100 st. |
|---|---|---|---|---|---|---|
| open merchant, 1 item, cold cache (load + snapshot) | 4.52 / 5.19 / 5.19 | 4.64 / 5.29 / 5.29 | 2.81 / 4.03 / 4.03 | 1.90 / 2.95 / 2.95 | 3.43 / 3.81 / 3.81 | 2.19 / 3.64 / 3.64 |
| open merchant, 150-item inventory, cold cache | 4.99 / 6.20 / 6.20 | 4.96 / 5.52 / 5.52 | 2.73 / 4.57 / 4.57 | 1.95 / 2.49 / 2.49 | 3.64 / 3.80 / 3.80 | 3.42 / 3.64 / 3.64 |
| open merchant, 1 item, warm cache | 0.06 / 0.11 / 0.11 | 0.07 / 0.11 / 0.11 | 0.07 / 0.10 / 0.10 | 0.04 / 0.05 / 0.05 | 0.06 / 0.08 / 0.08 | 0.06 / 0.08 / 0.08 |
| open merchant, 150-item inventory, warm cache | 0.28 / 0.55 / 0.55 | 0.28 / 0.55 / 0.55 | 0.17 / 0.32 / 0.32 | 0.14 / 0.18 / 0.18 | 0.15 / 0.41 / 0.41 | 0.28 / 0.37 / 0.37 |
| onTrade (report + send) | 0.01 / 0.06 / 0.06 | 0.01 / 0.06 / 0.06 | 0.01 / 0.04 / 0.04 | 0.00 / 0.02 / 0.02 | 0.01 / 0.04 / 0.04 | 0.01 / 0.04 / 0.04 |

### Colný sken pri prílete

Rozpočet: < 1 ms.

| Operácia | 5.1 / 8 st. | 5.1 / 30 st. | 5.1 / 100 st. | 5.3 / 8 st. | 5.3 / 30 st. | 5.3 / 100 st. |
|---|---|---|---|---|---|---|
| inventory scan, 240 stacks, first arrival | 0.57 / 0.87 / 0.87 | 0.60 / 0.63 / 0.63 | 0.30 / 0.51 / 0.51 | 0.37 / 0.40 / 0.40 | 0.45 / 0.49 / 0.49 | 0.30 / 0.48 / 0.48 |
| inventory scan, 240 stacks, cached | 0.25 / 0.78 / 0.78 | 0.23 / 1.20 / 1.20 | 0.08 / 0.21 / 0.21 | 0.08 / 0.10 / 0.10 | 0.14 / 0.22 / 0.22 | 0.12 / 0.40 / 0.40 |

### Panely (klient)

Rozpočet: < 1 ms na update(); jednorazové otvorenie záložky do 1 frame (16 ms) neseká viditeľne.

| Operácia | 5.1 / 8 st. | 5.1 / 30 st. | 5.1 / 100 st. | 5.3 / 8 st. | 5.3 / 30 st. | 5.3 / 100 st. |
|---|---|---|---|---|---|---|
| idle update() (no pending reply) | 0.00 / 0.00 / 0.01 | 0.00 / 0.00 / 0.07 | 0.00 / 0.00 / 0.00 | 0.00 / 0.00 / 0.00 | 0.00 / 0.00 / 0.00 | 0.00 / 0.00 / 0.00 |

### Mapa (overlay v kokpite)

Rozpočet: < 1 ms na frame.

| Operácia | 5.1 / 8 st. | 5.1 / 30 st. | 5.1 / 100 st. | 5.3 / 8 st. | 5.3 / 30 st. | 5.3 / 100 st. |
|---|---|---|---|---|---|---|
| fallback drawRect: idle frame | 0.01 / 0.02 / 0.14 | 0.01 / 0.03 / 0.03 | 0.03 / 0.04 / 0.04 | 0.00 / 0.01 / 0.01 | 0.01 / 0.02 / 0.02 | 0.02 / 0.05 / 0.05 |
| fallback drawRect: frame while the camera moves | 0.10 / 0.18 / 0.18 | 0.19 / 0.31 / 0.35 | 0.38 / 0.51 / 0.66 | 0.09 / 0.12 / 0.13 | 0.11 / 0.28 / 0.44 | 0.37 / 0.47 / 0.51 |
| fallback drawRect: rebuild (layer toggle) | 0.51 / 2.15 / 2.15 | 1.09 / 5.22 / 5.22 | 2.22 / 11.2 / 11.2 | 0.17 / 1.30 / 1.30 | 0.92 / 3.64 / 3.64 | 2.00 / 10.2 / 10.2 |
| engine layers F14: idle frame | 0.00 / 0.01 / 0.03 | 0.00 / 0.01 / 0.01 | 0.00 / 0.01 / 0.01 | 0.00 / 0.00 / 0.01 | 0.00 / 0.01 / 0.01 | 0.00 / 0.00 / 0.01 |
| engine layers F14: frame while the camera moves | 0.00 / 0.04 / 0.05 | 0.00 / 0.04 / 0.04 | 0.00 / 0.03 / 0.04 | 0.00 / 0.02 / 0.02 | 0.00 / 0.03 / 0.03 | 0.00 / 0.05 / 0.05 |
| engine layers F14: rebuild (layer toggle) | 0.38 / 2.02 / 2.02 | 1.06 / 5.00 / 5.00 | 3.06 / 10.7 / 10.7 | 0.24 / 1.32 / 1.32 | 0.72 / 3.55 / 3.55 | 1.93 / 10.1 / 10.1 |

### Grid monitor

Rozpočet: < 1 ms na tick.

| Operácia | 5.1 / 8 st. | 5.1 / 30 st. | 5.1 / 100 st. | 5.3 / 8 st. | 5.3 / 30 st. | 5.3 / 100 st. |
|---|---|---|---|---|---|---|
| monitor update() (1/s): state tracker | 0.00 / 0.02 / 0.02 | 0.00 / 0.00 / 0.00 | 0.00 / 0.00 / 0.00 | 0.00 / 0.00 / 0.00 | 0.00 / 0.00 / 0.00 | 0.00 / 0.00 / 0.00 |
| getInfo: model from 100 consumers | 0.10 / 0.26 / 0.26 | 0.10 / 0.20 / 0.20 | 0.06 / 0.16 / 0.16 | 0.09 / 0.25 / 0.25 | 0.06 / 0.14 / 0.14 | 0.08 / 0.18 / 0.18 |
| pane render model, 100 rows | 0.34 / 0.78 / 0.78 | 0.36 / 0.49 / 0.49 | 0.19 / 0.27 / 0.27 | 0.15 / 0.27 / 0.27 | 0.16 / 0.32 / 0.32 | 0.16 / 0.31 / 0.31 |

### Terraforming core

Rozpočet: < 1 ms na tick.

| Operácia | 5.1 / 8 st. | 5.1 / 30 st. | 5.1 / 100 st. | 5.3 / 8 st. | 5.3 / 30 st. | 5.3 / 100 st. |
|---|---|---|---|---|---|---|
| core update(), no project (1/s) | 0.00 / 0.01 / 0.01 | 0.00 / 0.01 / 0.01 | 0.00 / 0.00 / 0.00 | 0.00 / 0.00 / 0.00 | 0.00 / 0.00 / 0.00 | 0.00 / 0.00 / 0.00 |
| core update(), running project (1/s) | 0.02 / 0.05 / 0.05 | 0.02 / 0.04 / 0.04 | 0.01 / 0.03 / 0.03 | 0.02 / 0.02 / 0.02 | 0.01 / 0.02 / 0.02 | 0.02 / 0.03 / 0.03 |
| core pane model (every 2 s while open) | 0.03 / 0.12 / 0.12 | 0.03 / 0.13 / 0.13 | 0.02 / 0.15 / 0.15 | 0.01 / 0.05 / 0.05 | 0.02 / 0.06 / 0.06 | 0.02 / 0.13 / 0.13 |
| day close (/sb2 tf day) | 0.21 / 0.26 / 0.26 | 0.23 / 0.63 / 0.63 | 0.13 / 0.23 / 0.23 | 0.07 / 0.11 / 0.11 | 0.08 / 0.13 / 0.13 | 0.10 / 0.16 / 0.16 |

## Oprava sekaní: návrh

Implementované (výsledky v sekcii 8). Dve fakty o engine, overené v zdrojoch forku, ktoré návrh formujú:

- Universe server skripty bežia vo vlákne universe servera a jeho slučka spí `mainWakeupInterval` = 100 ms; `updateDelta` sa počíta v obehoch tejto slučky. Dlhý krok teda nezastaví tick sveta, ale zdrží správy, warpy a chat. `host_update_delta = 60` znamená update asi raz za 6 s.
- `root.*ModStorage` určuje mod zo zásobníka **hlavného** Lua vlákna (`LuaEngine::debugInfo`). Volanie z coroutine by sa pripísalo modu, ktorý coroutine spustil: denník v móde `starbound-2.0-history` by sa čítal a písal v nesprávnom úložisku. Vo vnútri rezu sa preto mod storage nesmie volať (backend to odmietne chybou).

Cieľ: žiadny jeden update universe hosta nepočíta viac ako jeden ekonomický deň a denný krok sa robí po rezoch. Správnosť a bezpečnosť savu majú prednosť pred rýchlosťou.

### A. Dobehnutie: najviac jeden deň na jeden beh

- `sb2_economy_day.universeDay` dostane voliteľné `opts.max_days`. Okno (`inactivity_threshold_days`) sa vyráta rovnako ako doteraz, odsimuluje sa len prvý deň okna a `economy_last_day` sa nastaví na tento deň. Výsledok nesie `pending` (počet zostávajúcich dní). Pravidlo "nové zmluvy iba v poslednom dni okna" sa riadi skutočným cieľovým dňom.
- Host po každom dni uloží stav (poradie zápisov sa nemení). Po páde uprostred dobehnutia je na disku posledný celý deň a hodiny, ktoré ukazujú dopredu, takže sa pokračuje ďalším dňom.
- Ďalší deň dobehnutia príde po `catchup_step_seconds` (`sb2_economy_day.config`). Do logu ide "catching up N days", `/sb2 status` ukazuje zostávajúce dni. Počas dobehnutia sa host volá asi raz za 1 s (inak raz za 6 s), takže skutočný odstup dní je `max(catchup_step_seconds, ~1 s)`.

### B. Denný krok po rezoch: bez kópie stavu, s "dokončením na požiadanie"

Denný krok nemení len universe a faction stav, ale aj stav bounty, zmlúv, mocnosti, reputácie, denník a pokladnicu firmy. Kópia a atomická výmena by musela kopírovať všetky tieto moduly (a ich zápisy počas kroku), to je veľký zásah do firmy a mocnosti, ktoré táto úloha nemení. Preto:

- Krok beží ako coroutine (`sb2_budget`, rozpočet `day_slice_budget_ms` = 4 ms na obeh slučky 100 ms; nie je to entity tick, menší rozpočet by deň natiahol na desiatky sekúnd a takmer každá akcia hráča by ho dokončila naraz) priamo nad živým stavom. Atomickosť zvonku sa zaručí tým, že rozrobený deň **nikto neuloží a žiadna zapisujúca správa ho nevidí**.
- Počas rozrobeného dňa host neukladá (autosave, subsystémy), netiká firma ani almanach a zrkadlo sa nepublikuje (nový klient dostane posledný publikovaný snapshot).
- Správy počas rozrobeného dňa:
  - čisto čítacie (`status`, `eventLog`, `mirrorResync`, `register` známej stanice): odpovedajú hneď; `almanac` vráti `computing`. `factions` deň dokončí, lebo frakčný stav môže byť uprostred pravidiel;
  - automatické správy, ktoré odosielateľ sám zopakuje (`relayHello`, `repTrade`): `{ ok = false, reason = "busy" }`. Nič sa nezmenilo, takže sa nič nestratí ani nezdvojí (outbox reputácie dedupuje `report_id` a `busy` mu nemíňa pokus, relay začne nový cyklus);
  - všetko ostatné (akcie hráča, admin, commit doručenia): host **najprv synchrónne dokončí deň** (vrátane uloženia v poradí reputácia, zmluvy, pašovanie) a až potom správu spracuje. Cena je jedno zaseknutie vo veľkosti zvyšku dňa v zriedkavom okne (deň trvá po rezoch pár sekúnd raz za 30 min), prínosom je, že správy netreba radiť do fronty, ktorú by pád zahodil, ani ich aplikovať dvakrát.
- `uninit` deň dokončí a až potom uloží. Pád uprostred dňa: na disku je predchádzajúci deň, krok sa zopakuje (je deterministický). Jediné, čo sa počas kroku zapisuje hneď, je pokladnica firmy (príjem mocnosti, idempotentné cez `ref = day:<d>`); to okno existuje aj dnes, len bolo kratšie.
- Hooky denného kroku (zmluvy, mocnosti, reputácia, bounty, denník, riziko konvojov) sa volajú cez `sb2_budget.pcall`: počas rezu si coroutine vypýta ich spustenie a vykoná ich `slicer.step()` na **hlavnom** vlákne (mod storage, Lua 5.1 bez yieldu cez `pcall`). Každý hook je nedeliteľná jednotka. Hook nesmie deň dokončiť ani volať `flush` (kontrolované chybou).
- Admin `/sb2 day` a tlačidlo "Ďalší deň" používajú tú istú cestu; odpoveď príde hneď s `pending = true`. `/sb2 export` rozrobený deň najprv dokončí.
- Player host (S-B) robí iba bod A; na cieľovom engine beží universe host.

Zostáva nerozsekané: uloženie po dni (`core:flush` + subsystémy) v jednom update.

### C. Inbox po staniciach (layout_version 2)

Sekcia `inbox` sa uloží ako jedna časť na stanicu (`sb2_economy_global__inbox__<stanica>__g<gen>`), manifest drží `gen/n/sum` pre každú. Prepíšu sa len stanice, ktorých obsah sa líši od naposledy zapísaného (porovnanie s kópiou v pamäti, bez spoliehania sa na značky od volajúcich). Migrácia z `layout_version` 1 prebehne pri prvom uložení: stará sekcia sa najprv zálohuje do `sb2_economy_global_bak_layout1` (záloha ostáva natrvalo a zaberá toľko, čo stará sekcia). Staršia verzia modu layout 2 odmietne načítať (P0, nič neprepíše). `checkSaveable` beží raz za uloženie. Flushe sa nezlučujú: každý je bod trvanlivosti (zmrazené doručenie pred odoslaním, commit pred odpoveďou).

### D. Denník: typy udalostí v manifeste

Každý segment si v manifeste drží `types` a `types_n` (počet záznamov, pre ktorý zoznam platí). Dotaz s prefixom segment bez zhodného typu nenačíta (a teda ani nezistí jeho poškodenie; to sa ukáže pri dotaze, ktorý ho potrebuje). Chýbajúce alebo neplatné `types` (starý denník, zápis staršou verziou) = segment sa načíta ako doteraz a zoznam sa doplní. Checksum uzavretého segmentu sa overuje raz za beh procesu.

## 8. Oprava sekaní: výsledky

Lua 5.3 (ako engine), `--suite host --scale 0.5`, tri kolá striedavo pred / po, GC beží; medián troch mediánov / najhoršie maximum, ms. "Pred" = `claude/release-main` (5cee650) s novými bench súbormi. Pri práci rozloženej na viac updatov je uvedený **najdlhší update** behu.

| Operácia | 30 st. pred | po | 100 st. pred | po |
|---|---|---|---|---|
| denný krok, najdlhší update | 35 / 55 | 14 / 32 | 93 / 153 | 36 / 72 |
| `/sb2 day`, najdlhší update | 56 / 107 | 31 / 59 | 131 / 240 | 70 / 95 |
| dobehnutie 5 dní, najdlhší update | 106 / 171 | 46 / 61 | 345 / 528 | 81 / 138 |
| dobehnutie 5 dní, súčet všetkých updatov | 106 / 171 | 243 / 312 | 345 / 528 | 710 / 911 |
| `relayHello` | 24 / 51 | 4,3 / 8,2 | 52 / 92 | 8,2 / 17 |
| `relayCommit` | 27 / 58 | 8,9 / 17 | 64 / 110 | 20 / 42 |
| denník, stránka bossov (prefix `boss.`) | 46 / 106 | 0,0 / 0,2 | 51 / 132 | 0,1 / 0,2 |
| denník, prefix `faction.` | 12 / 41 | 1,6 / 7,2 | 37 / 110 | 5,0 / 26 |

- Počet updatov na deň po rezoch: 6 pri 30, 20 pri 100 staniciach (obeh slučky 100 ms, teda asi 0,6 s a 2 s).
- Najdlhší update je uloženie dokončeného dňa (`core:flush` a subsystémy). Samostatný profil (100 staníc, 20 zahrievacích dní): uloženie 32-43 ms, všetky rezy pod 12 ms.
- Súčet práce pri dobehnutí je asi dvojnásobný: po každom dni sa ukladá (predtým raz za celé okno). Je to cena za obnovu po páde.
- Overenie zhody: celé zapojenie hosta so všetkými subsystémami (12 staníc 25 dní a 30 staníc 20 dní, plus dobehnutie), rezané a synchrónne dajú rovnaké mod storage aj stavy staníc (okrem hodín), bez chýb v logu.


**Rozhodnutie autora 2027-01-01:** `day_slice_budget_ms` = 4 ms je prijaté. Limit <1 ms z CLAUDE.md platí pre entity vo svete; denný krok beží v samostatnom vlákne servera vesmíru (krok 100 ms). Ak by sa v hre ukázalo meškanie warpov alebo chatu počas dňa, znížiť v `sb2_economy_day.config`.

## 9. Zápis knihy firmy (2027-01-01)

Problém (KI-060 bod 3): denný riadok `fleet_upkeep` (P2) a `tariff_income` / `territory_income` (P1) stáli v hooku „player power: after FIS“ každý 2–5 ms, skoro celé jeden zápis firmy v `sb2_company_host`: `deepCopy` celého stavu (~0,4 ms), odhad veľkosti JSON pri zápise (~1,4 ms, `gsub` na každý reťazec), `checkSaveable` (~0,45 ms) a pri zapečatení segmentu dva odtlačky segmentu (po ~3,2 ms, `sortedKeys` s komparátorom `tostring`). Cena rastie s ringami (`host_refs` do 512) a otvoreným segmentom.

Oprava (rozloženie úložiska a schema sa nemenia, `docs/trading-company.md` 5.6):
- `credit` / `debit` / `tithe`: plytká záloha iba menených tabuliek namiesto `deepCopy` stavu (plná kópia ostáva pri zapečatení / uzávierke).
- Krok mocnosti po FIS beží v `company_host:batch`: riadky iba v pamäti; `company_host:commit()` ich zapíše raz za deň v samostatnej jednotke rezu (bez flushu). `power:save`, `_persist` a `uninit` universe hostu volajú `commit` pred uložením stavov, ktoré na riadky odkazujú.
- Uzávierka (`fold`) až v zápise po zapečatení: jeden zápis odtláča najviac jeden segment.
- `sb2_storage`: odhad veľkosti jedným prechodom (gsub iba pri znaku na escape, celé čísla bez `string.format`), `checkSaveable` hľadá kolíziu `1` / `"1"` iba v tabuľke s oboma druhmi kľúčov, odtlačok triedi kľúče bez komparátora (rovnaké poradie). Výsledky sú bit po bite rovnaké (test proti pôvodným vzorcom v `sb2_storage_test`); zrýchli to všetky zápisy a kontrolné súčty.

Lua 5.1, `tools/bench_lua.py --suite host --lua 51 --stations 30 100`, GC zastavený vo fázach, medián / max ms. „Pred“ = `0c97744`, po sebe na tom istom stroji.

| Fáza | 30 st. pred | po | 100 st. pred | po |
|---|---|---|---|---|
| player power: after FIS | 2,71 / 5,33 | 0,53 / 0,92 | 6,13 / 10,28 | 1,36 / 1,51 |
| z toho údržba flotily | 2,40 / 4,83 | 0,21 / 0,40 | 2,24 / 2,71 | 0,08 / 0,09 |
| firma: riadky dňa (jeden `commit`, vlastná jednotka) | – | 1,52 / 2,85 | – | 1,46 / 2,63 |
| save: power | 3,47 / 3,90 | 2,74 / 5,78 | 4,86 / 5,92 | 3,47 / 4,07 |
| save: economy + factions | 12,1 / 19,9 | 10,0 / 18,6 | 36,4 / 39,6 | 27,0 / 36,5 |
| deň, najdlhší update (GC beží) | 18,9 / 20,7 | 15,4 / 25,5 | 44,7 / 47,2 | 35,4 / 38,1 |
| `companyDeposit` | 2,03 / 2,37 | 1,74 / 2,15 | 2,31 / 2,61 | 1,86 / 2,07 |
| `companyLedger` (50 riadkov) | 1,70 / 2,29 | 1,30 / 1,45 | 1,68 / 1,94 | 1,20 / 1,84 |

Veľká kniha (fixtúra 30 staníc + 2 000 riadkov navyše: `host_refs` 512, 20 segmentov, uzávierky; stav ~31 KB), 300 vzoriek, medián / p99 / max ms:

| Operácia | pred | po |
|---|---|---|
| `credit` mimo dňa (zápis hneď) | 2,04 / 4,19 / 6,04 | 1,19 / 2,75 / 3,25 |
| 3 riadky v `batch` (iba pamäť) | – | 0,10 / 0,21 / 0,29 |
| `commit` jedného dňa | – | 1,14 / 2,40 (max 6,7 = prvý commit s 300 nahromadenými riadkami) |

Pozn.: engine časť (`setModStorage` prevod na JSON a `flushModStorage` celého súboru pod 4 MiB) bench nemeria; po oprave je jej v dennom kroku o 2–3 zápisy a flushe menej. Uzávierky (`closings`, strop 240) po veľmi dlhej hre zväčšia kľúč stavu firmy (odhad do ~70 KB, ~2× cena zápisu); presun do vlastného kľúča by potreboval schema 2 a migráciu, zatiaľ netreba.
