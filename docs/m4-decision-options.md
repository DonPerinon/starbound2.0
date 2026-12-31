# M4 – Rozhodovacie varianty pre storage a ceny (pred výsledkami Q1/Q2/Q3)

> **Zmeny 2026-12-12:** doplnené výsledky z hry (1.4, 1.6): world property je **per-world** → variant **S-A vylúčený**; server-side nenájdený limit veľkosti do 5 MB; `io` je `nil`; vanilla engine nemá `world.id()`, `root.assetExists` ani `_G`. Spoločná časť M5-0 je implementovaná (commit `6d1a35c`, sekcia 4.3 so stavom). Storage smeruje k **S-B** (provizórne, čaká na in-game test reloadu); voľba P-variantu ostáva otvorená do testu Q3. Sekcia 6 má stav jednotlivých rozporov.

Pripravené rozhodnutie pre balík M4 roadmapy (`docs/roadmap.md` 3). Prototypy M0 bežali 2026-12-12 čiastočne (Q1, Q2; Q3 nie), výsledky v 1.4. Cieľ: v deň, keď prídu riadky `[SB2_TEST_Q1]`, `[SB2_TEST_Q2]`, `[SB2_TEST_Q3]`, sa iba vyplní tabuľka v sekcii 1.4, nájde riadok v sekcii 4 a začne sa implementovať. Žiadna nová diskusia o architektúre.

Súvisiace: `docs/economy-system.md` (4.1, 4.2, 5.1, 5.3, 6.5, 9.2), `docs/trade-flow-v01.md` (2.4 inbox), `docs/influence-system.md` (4.2), `docs/planned-features-analysis.md` (4.1–4.3), `prototypes/q1_q2_storage_test/README.md`, `prototypes/q3_merchant_price_test/README.md`.

Tento dokument nemení žiadny iný doc. Rozpory, ktoré som našiel, sú v sekcii 6 a opravia sa v M4 revízii economy docu v2.

---

## 0. Zhrnutie

**Storage (Q1/Q2), tri varianty:**

| Variant | Kedy | Per-station stav | Universe stav | Day tick host |
|---|---|---|---|---|
| ~~**S-A** universe-scope world property~~ **vylúčený 2026-12-12** (Q1: `per-world`) | Q1 ukáže `WORLD_PROPERTY_SCOPE: universe` a hodnota prežije reštart hry | world property na svete stanice | world property (zdieľaná naprieč svetmi), rozdelená do sekcií | player generic script hostiteľa spúšťa, zapisuje stagehand na aktuálnom svete |
| **S-B** host player property + per-world stanice (**očakávaný**) | `per-world`, limit ≥ 16 KB, reload konzistentný | world property na svete stanice | `player.setProperty` hostiteľa, rozdelená do sekcií | player generic script hostiteľa |
| **S-C** všetko v player property (núdzový) | world property sa nezachová po reloade, alebo limit < 16 KB | v player property hostiteľa (LRU, max N staníc) | `player.setProperty` hostiteľa | player generic script hostiteľa |

Naprieč variantmi platí vrstva **K** (sekciovanie a chunking s manifestom), ktorej prah určí nameraný limit z Q1.

**Voliteľný backend S-D (OpenStarbound mod storage)**: nie je variant namiesto S-B/S-C, ale zásuvný backend navyše. Použije sa iba ak za behu existuje `root.setModStorage`; na vanilla engine sa nikdy nevyžaduje. Podrobne sekcia 2.6.

**Ceny (Q3), dva varianty:**

| Variant | Kedy | Nákup | Predaj | Dôvody ceny |
|---|---|---|---|---|
| **P-A** merchant config builder hook | Q3a PASS a Q3b PASS (alebo Q3a PASS + fallback cez `interactData` parameter) | vo vanilla/FU merchant okne za DPS cenu | `sb2_market` „predajný pult“ (merchant okno vie iba `sellFactor` per obchodník) | v termináli; v tooltipe iba ak Q3c PASS a hráč to zapne |
| **P-B** obchod iba cez terminál | Q3a FAIL, alebo Q3d nenájde hookovateľné miesto | `sb2_market` záložka Obchod | tá istá záložka | v termináli priamo pri cene |

Predaj ide cez terminál v **oboch** variantoch, lebo merchant okno počíta výkupnú cenu ako `base × sellFactor` v C++ a per-item override výkupu Q3 netestuje (sekcia 5, riziko R3). P-A a P-B teda zdieľajú približne polovicu práce M6.

---

## 1. Rekapitulácia Q1, Q2, Q3

### 1.1 Q1 – `world.setProperty`: limit veľkosti a scope

| Čo meria | Riadok v logu | Rozhodujúca hodnota |
|---|---|---|
| Sweep veľkostí 1, 10, 50, 100, 250, 500, 1024, 5120 KB (zápis, čítanie, integrita) | `[SB2_TEST_Q1] <N> KB -> write: … integrity: PASS/FAIL`, `LIMIT DETECTED …` | **L** = najväčšia veľkosť s `integrity: PASS` |
| Mazanie cez `nil` | `NIL_BEHAVIOR: …` | `delete OK` (potrebné pre upratovanie chunkov a backupov) |
| Scope naprieč svetmi (4 kroky s warpom) | `[SB2_TEST_Q1_XW] WORLD_PROPERTY_SCOPE: per-world / universe / undefined` | **SCOPE** |
| Skracovanie logu | `LOGTRUNC_PROBE` (ručné porovnanie dĺžky) | **T** = max dĺžka riadku logu (ovplyvní debug výpisy, nie architektúru) |

### 1.2 Q2 – atomický zápis

| Čo meria | Riadok v logu | Rozhodujúca hodnota |
|---|---|---|
| `root.assetJson` ako zápis | `(a) root.assetJson write : …` | očakávané `unavailable`; na rozhodnutie nemá vplyv |
| `io.*` v sandboxe | `(b) io.* sandbox : …` | očakávané `blocked`. **Aj `available` ignorujeme pre produkciu**: `io` je dostupné iba pri `safeScripts: false` v `starbound.config` autora, bežný hráč ho nemá (riziko R10) |
| Chunked round-trip 2× 25 KB | `CHUNKED_WSP: round-trip PASS/FAIL` | PASS = sekciovanie je použiteľné |
| Reload po simulovanom páde | `CHUNK_RELOAD: CONFIRMED partial persistence / both chunks empty / mixed state` | **RELOAD**: `CONFIRMED` = zápisy v jednom Lua volaní sa perzistujú spolu; `both chunks empty` = world property sa nezachová (S-C); `mixed state` = manifest vzor povinný aj pre malé stavy |

### 1.3 Q3 – ceny v merchant okne

| Otázka | Čo meria | Rozhodujúca hodnota |
|---|---|---|
| Q3a | Statický shop: berie okno `price` z položky v `items`? | PASS / FAIL |
| Q3b | Dynamický shop: vráti `onInteraction` `OpenMerchantInterface` s cenami z Lua, rastú pri opakovanom otvorení? | PASS / FAIL |
| Q3c | Zobrazí tooltip `parameters.description` položky? Stackuje sa kúpená položka oddelene? | PASS / FAIL + `stacking: oddelene / normalne` |
| Q3d | Kde vanilla NPC skladá `OpenMerchantInterface`, či FU ten skript prepisuje | cesta + funkcia, `FU override: ano / nie`, či je funkcia globálna (dá sa obaliť) |

Pozor: test Q3 používa `buyFactor = 1.0`, takže nerozlíši, či engine `price` ešte násobí `buyFactor`. Hook to obíde tak, že `buyFactor` vždy nastaví na 1.0 a faktor obchodníka zapečie do ceny (sekcia 3.0).

### 1.4 Formulár výsledkov (vyplniť z logu)

Stav k 2026-12-12 (zdroj: `prototypes/results/m0_m3_results.md` a hlásenie autora z druhého, server-side behu):

| Kľúč | Hodnota | Zdroj |
|---|---|---|
| L (KB) | **≥ 5120** (server-side bez limitu do 5 MB; 1. beh v skripte okna dal FAIL pre všetky veľkosti, lebo klient zapisuje asynchrónne, neplatí) | Q1 sweep, 2. beh |
| SCOPE | **per-world** | Q1_XW krok 4 |
| SCOPE po reštarte (iba ak universe) | netreba (scope je per-world) | – |
| NIL | **otvorené** (1. beh `SKIP`, klientský artefakt) | Q1 |
| RELOAD | **otvorené**: 1. beh hlási `CONFIRMED partial persistence` (zápis nie je atomický naprieč kľúčmi), ale save sa nenačítal znova, takže test reloadu neplatí | Q2 krok 6 |
| IO | **blocked** (`io` je `nil`) | Q2 (b) |
| T (znakov) | **bez skracovania** aspoň do 10 270 znakov | LOGTRUNC |
| Q3a / Q3b / Q3c | **nespustené** | Q3 |
| Q3c stacking | nespustené | Q3 krok 1 |
| Q3d | nespustené (investigácia assetov) | Q3 krok 3 |

### 1.6 Ďalšie nálezy z hry (2026-12-12)

| Nález | Dôsledok |
|---|---|
| Vanilla Starbound nemá `world.id()` (iba OpenStarbound) | `sb2_market` používa vlastné id sveta uložené vo world property `sb2_world_id` (KI-013); `station_id` sa z neho odvodzuje cez `sb2_station.sanitize` (obsahuje `_`) |
| Vanilla nemá `root.assetExists` | `sb2_fu_check` padá späť na `root.assetJson` v `pcall` (KI-012) |
| Skripty nemajú `_G` | `local _G = _G or _ENV` v každom module (KI-011) |
| `world.setProperty` z klienta (skript okna) sa na server dostane asynchrónne | storage a testy bežia iba na serveri (objekt, stagehand); pane číta stav cez entity message |

### 1.5 Čo by sa oplatilo pridať do toho istého behu M0 (voliteľné)

Prototypy neodpovedajú na tri veci, na ktorých stojí očakávaný variant. Ak sa autor rozhodne, lacné doplnky (agent, veľkosť S, iba v `prototypes/`) ušetria druhú hernú session:

1. **Q1b – `player.setProperty` sweep** (1 KB … 1 MB) + kontrola po úplnom ukončení a novom spustení hry. Variant S-B na tom stojí a Q1 meria iba world property.
2. **Q1c – universe scope po reštarte**: ak krok 4 povie `universe`, overiť hodnotu po quit a load. Bez toho S-A nesmie byť zvolený.
3. **Q3e – výkup**: v statickom shope položka s `price` a `sellFactor ≠ 0.2`; hráč predá ten item a porovná výkupnú cenu. Overí, či per-item cena ovplyvní aj výkup (očakávanie: nie).

Bez týchto doplnkov sa rozhodne podľa sekcie 4 a body 1–3 sa stanú prvou úlohou M5/M6 (riziká R1, R2, R3).

Stav 2026-12-12: bod 2 (Q1c) odpadá, scope je per-world. Body 1 (Q1b) a 3 (Q3e) ostávajú otvorené; Q1b sa pridá k in-game testu reloadu, Q3e k testu Q3.

---

## 2. Storage (Q1/Q2)

### 2.0 Spoločné pre všetky varianty

Tieto veci platia bez ohľadu na výsledok a môžu sa začať navrhovať v M4 hneď.

**2.0.1 Kde dnes čo leží** (kód, nie doc):

| Kľúč | Typ | Schema | Kto zapisuje dnes |
|---|---|---|---|
| `sb2_market_state_<station_id>` | `market_state` | **2** | `sb2_market.lua` (Seed demo), world property |
| `sb2_economy_global` | universe | **2** (od `6d1a35c`, migrácia 1 → 2) | nikto (iba testy, memory backend); rozloženie po sekciách cez `sb2_storage.newUniverseBackend` je hotové, host glue nie |
| `sb2_faction_state` | `faction_state` | 1 | nikto v produkcii; Seed demo ho píše ako **world property** pre záložku Frakcie |
| `sb2_faction_stations` | panel dáta | 1 | Seed demo, world property |
| `<key>_bak_v<N>` | backup | – | `sb2_storage.loadState` cez ten istý backend |

Reálne savy s týmito kľúčmi existujú iba u autora (demo). Prvé vydané rozloženie je preto baseline; migrácia z demo dát nie je potrebná, stačí ich zmazať tlačidlom.

**2.0.2 Pravidlo jedného zapisovateľa na kľúč.** Každý perzistentný kľúč má práve jedného zapisovateľa (kontext). Engine nemá compare-and-set ani zámky naprieč svetmi; dva zapisovatelia = stratený update bez chyby, čo je presne tichá korupcia. Kde treba viac zapisovateľov (inbox), použije sa append-only kľúč s generáciou namiesto zdieľaného zoznamu.

**2.0.3 Hodiny: odohraný čas, nie `world.day()`.** `world.day()` je per svet (každá planéta má inú dĺžku dňa, loď tiež), takže nemôže byť universe hodinami. Návrh: universe stav drží `clock_seconds`, day tick host k nemu pripočítava `dt` z `update`. Ekonomický deň = `floor(clock_seconds / tick_realtime_seconds)` (config už má 1800). Vlastnosti: deterministické, neplynie keď je hra vypnutá (rovnako ako FU svet), nezávisí od planéty, nevyžaduje `os.time` (dostupnosť v sandboxe nie je istá). `sb2_economy_day.dayFromClock` sa nemení, mení sa iba to, čo mu glue podáva.

*Stav 2026-12-12: implementované* v `sb2_economy_clock` (`advance`, `ensure`, `dayFromSeconds`, `secondsToNextDay`) a `sb2_economy_day.playedStep`. Odchýlka od návrhu: clamp `dt` je `max_clock_step_seconds` = **5 s** (`sb2_economy_day.config`), nie 1 s (konfigurovateľné; host volá `playedStep` zhruba raz za sekundu, takže 5 s pokryje mierny lag a stále oreže skoky po pauze či načítaní). Chýbajúce `clock_seconds` sa zaseje z `economy_last_day`. Config kľúč ostáva `tick_realtime_seconds` (význam: sekundy odohraného času na deň).

**2.0.4 Rozdelenie `stationStep`.** Dnešný `sb2_economy_day.stationStep(universe, faction_state, market_state, day, ctx)` predpokladá, že universe aj market stav sú v jednom Lua kontexte. To platí iba v S-C. Pre S-A a S-B sa rozdelí na tri čisté funkcie (M5, s testami):

- `prepareDelivery(universe, faction_state, station_id, day)` → `{ delivery_id, day, trade_events, hook_events, faction_mods }` (universe strana, nič nemaže),
- `stationStepWorld(market_state, delivery, day, ctx)` → `{ snapshot, turnover, exports, outbound_events }` (world strana: `advanceTo`, `queueEvent`, `applyPendingEvents`, `recomputeAll`, dedupe podľa `delivery_id`),
- `commitDelivery(universe, station_id, delivery_id, result)` (universe strana: vyprázdni inbox, `recordSnapshot`, presmeruje `outbound_events` do inboxov susedov).

Pôvodný `stationStep` ostane ako kompozícia týchto troch (S-C a testy). Dedupe: market stav dostane voliteľné pole `delivered_ids` (kruhový zoznam posledných 64 id). Aditívne pole bez bumpu schémy, rovnaký prístup ako trade flow doc 4.2.

*Stav 2026-12-12: implementované* (`6d1a35c`), s upresneniami: `prepareDelivery` doručenie **zmrazí** do `universe.pending_deliveries` (opakované volanie pred commitom vráti to isté doručenie, `delivery_id = "<station>#<seq>"`), eventy inboxov nesú `eid`, `commitDelivery` maže iba zmrazené `eid`. `delivered_ids` drží `delivered_ids_max` (64) id. Signatúry majú navyše `ctx`. Kvôli `eid` a poliam doručenia je universe **schema 2** s migráciou (market stav ostáva schema 2 bez bumpu). Popis v economy doc 2.1.

**2.0.5 Nedoriešený tok `outbound_events`.** `sb2_market_state.applyTransaction` zapisuje `extreme_glut` / `extreme_scarcity` do `state.outbound_events`, ale nič ich nečíta. `commitDelivery` ich musí preniesť do inboxov susedov (economy 6.2/6.3). Bez toho je 6.2 v kóde iba polovičatá.

*Stav 2026-12-12: implementované.* Outbound eventy nesú `seq`; `stationStepWorld` vráti nepotvrdené, `commitDelivery` ich presmeruje ako `regional_event` (label `extreme_glut_<zdroj>` / `extreme_scarcity_<zdroj>`, zúžený na item) do hook inboxov najviac `outbound_max_neighbors` (6) susedov v dosahu `max_route_distance` a potvrdí `seq` v `universe.outbound_acked`. Otvorené: čitateľný text dôvodu v termináli (economy 10.8).

**2.0.6 Politika chýb (no silent failures).** Rovnaká vo všetkých variantoch:

| Situácia | Reakcia |
|---|---|
| `validate` zlyhá, chýba chunk, nesedí kontrolný súčet, schema novšia ako mod | **fail-closed**: žiadny zápis do dotknutého kľúča, `[SB2] P0 …` v logu, terminál zobrazí červený banner s dôvodom, merchant hook vráti FU ceny s dôvodom `sb2_static_fallback`. Hra beží, dáta ostanú nedotknuté na ručnú opravu |
| Universe a faction stav nie sú v páre | existujúca chyba v `runClock` („out of sync … refusing to continue“), rovnaký fail-closed |
| Hodiny idú dozadu (obnovený player súbor) | existujúce `clock_backwards` = no-op + warning; stanica s `day_index` vyšším ako universe deň sa nevracia (monotónne) |
| Stratená správa medzi kontextami (warp počas doručenia) | inbox sa maže až po potvrdení; opakované doručenie odfiltruje `delivered_ids` |
| Backup pred migráciou zlyhá | existujúce správanie `sb2_migrations`: migrácia sa nespustí |

Fail-closed namiesto pádu hry: CLAUDE.md preferuje crash pred tichou korupciou. Tu nič nie je tiché a nič sa neprepíše, takže hráč nepríde o rozohranú session kvôli jednej stanici. Celý mod zhodí iba chýbajúce FU (`sb2_fu_check`), tak ako dnes.

**2.0.7 Rozpočet výkonu.** Pravidlo z vízie znie „žiadny update tick handler nad 1 ms na entity“. Economy doc 7.1 day tick z limitu vyníma (rozpor, sekcia 6). Návrh, ktorý platí v každom variante:

- `update` hosta beží so `scriptDelta` okolo 60 (asi raz za sekundu) a robí iba pripočítanie času a porovnanie dňa (rádovo 0,01 ms).
- Samotný `universeDay` (odhad 1–5 ms pri 200 staniciach) sa krája cez korutinu na dávky staníc s rozpočtom 0,5 ms na frame. Uloží sa až po dobehnutí celej dávky, nič sa neuloží v polovici.
- Universe stav sa drží v Lua pamäti hosta. `getProperty` sa volá iba v `init`, `setProperty` iba pre sekcie, ktoré sa v danom dni zmenili (dirty flag per sekcia). Na tom stojí sekciovanie z vrstvy K.
- Merchant hook a terminál sú jednorazové pri interakcii, nie tick: čítajú cache `last_final_price`, prepočet iba pri `isStale`.

### 2.1 Variant S-A – universe-scope world property

> **Vylúčený 2026-12-12.** Q1 nameral SCOPE = `per-world` (krok 4 prečítal na svete A pôvodnú hodnotu `world_A_value`). Sekcia ostáva iba ako záznam úvahy; nič z nej sa neimplementuje. Prefix `sb2_u_` a manifest prešli do S-B a vrstvy K.

**Podmienka**: SCOPE = `universe` **a** Q1c potvrdí perzistenciu po reštarte. Je to nepravdepodobné (analýza 4.2 čaká `per-world`), ale test to výslovne meria, takže variant musí existovať.

**Dátové rozloženie:**

| Kľúč | Obsah | Zapisovateľ |
|---|---|---|
| `sb2_market_state_<station>` | market stav (schema 2) | stagehand `sb2_station_agent` na svete stanice |
| `sb2_u_core` | `schema_version`, `world_seed`, `clock_seconds`, `economy_last_day`, `next_convoy_seq`, `host_uuid` | host (cez agenta na svete hosta) |
| `sb2_u_stations` | `known_stations` | host |
| `sb2_u_flows` | `trade_flows` | host |
| `sb2_u_faction` | `sb2_faction_state` | host |
| `sb2_u_inbox_<station>_d<day>` | eventy pre stanicu z dňa `day` (append-only) | host ich vytvára, stanica iba číta a do market stavu si zapíše `last_drained_day` |

Kľúče universe stavu majú prefix `sb2_u_`. Dôvod: dnešné demo píše `sb2_faction_state` ako world property; pri universe scope by sa kolidovalo.

**Day tick host**: player generic script context hosťa (patch `player.config`, sekcia 4.3) počíta hodiny a raz denne pošle agentovi na svojom aktuálnom svete správu „spusti universeDay pre deň D“. Agent je jediný zapisovateľ `sb2_u_*` (okrem inboxov, ktoré iba číta). Stanica si inbox vyzdvihne sama pri načítaní sveta, aj keď host nie je prítomný. To je hlavná výhoda S-A v co-ope.

**Atomicita**: sekcie, ktoré sa menia spolu (`core` + `flows` + `stations` + `faction`), sa zapíšu v jednom Lua volaní. Ak RELOAD = `CONFIRMED`, stačí to. Inak sa použije manifest z vrstvy K (`sb2_u_core.gen` sa zapisuje posledné). Inboxové kľúče sú nemenné, takže atomicitu nepotrebujú. Garbage collection: host maže `sb2_u_inbox_*_d<day>` staršie než `inactivity_threshold_days + retention_days`. Kľúče sa nedajú vymenovať, takže deterministické mená a počty sú povinné.

**Mapovanie na `sb2_storage`**: existujúci `newWorldPropertyBackend()` bez zmeny. Pribudne `newSectionedBackend(inner, layout)`, ktorý pre kľúč `sb2_economy_global` rozloží stav na sekcie a pri `load` ho poskladá. `sb2_trade_flow.loadUniverse` / `saveUniverse` sa nemenia.

**Migrácia**: neexistuje vydaný universe stav, preto iba baseline. Do `sb2_u_core` pribudne `layout_version: 1` (verzia rozloženia, nezávislá od `schema_version` obsahu).

**Riziká navyše**: súbežné world thready v co-ope (dvaja hráči na rôznych svetoch). Pravidlo jedného zapisovateľa to rieši iba vtedy, ak agent naozaj zapisuje len na príkaz hosta. Nedá sa overiť bez co-op testu (M9).

### 2.2 Variant S-B – universe v player property hostiteľa (očakávaný)

**Podmienka**: SCOPE = `per-world`, L ≥ 16 KB, RELOAD ≠ `both empty`.

*Stav 2026-12-12:* SCOPE a L podmienku spĺňajú (per-world, ≥ 5 MB). RELOAD je otvorený, takže S-B je **provizórne zvolený**; padne iba ak in-game test reloadu ukáže `both empty` (potom S-C). Universe backend v kóde je zatiaľ jeden logický kľúč `sb2_economy_global` rozložený na sekcie (`stations`, `flows`, `inbox`, zvyšok v manifeste, vrstva K) – nie päť kľúčov `sb2_u_*` z tabuľky nižšie. `<uid>` v kľúčoch (`marketKey(station_id, uid)`) ešte nie je.

**Dátové rozloženie:**

| Kde | Kľúč | Obsah | Zapisovateľ |
|---|---|---|---|
| svet stanice | `sb2_market_state_<uid>_<station>` | market stav (schema 2) + `delivered_ids` | stagehand `sb2_station_agent` (server) |
| svet stanice | `sb2_mirror_<uid>` | zrkadlo pre terminál: deň, `sb2_faction_status` výrez, konvoje tejto stanice, `host_uuid`, `mirror_day` | agent, z dát od hosta |
| player hostiteľa | `sb2_u_core`, `sb2_u_stations`, `sb2_u_flows`, `sb2_u_faction`, `sb2_u_inbox` | universe a faction stav po sekciách | player generic script hosta |
| player každého hráča | `sb2_economy_role` | `host` (default) / `follower` | hráč (tlačidlo v termináli) |

`<uid>` je krátke `universe_id` (hash `world_seed` + čas vytvorenia, 8 znakov), vytvorené pri prvom spustení hosta. Dôvod: v Starbounde zdieľajú všetky postavy jedného profilu ten istý vesmír (svety), ale player property má každá postava zvlášť. Bez `<uid>` by druhá postava doručovala do tých istých staníc vlastné konvoje a dni by skákali. S `<uid>` má každá postava vlastnú ekonomiku na tých istých svetoch. V co-ope follower prevezme `<uid>` hosta (príde v `hello` odpovedi), takže zdieľa jeho kľúče.

**Inbox v S-B** ostáva jedna sekcia `sb2_u_inbox` v player property (jediný zapisovateľ je host), takže append-only trik z S-A netreba.

**Tok jednej návštevy stanice** (jediná medzikontextová cesta, všetko cez `world.sendEntityMessage` na unique id agenta):

1. Host player script každých ~5 s pošle `sb2.hello { uid, host_uuid, day }` na `sb2_station_agent`. Ak na svete agent nie je, promise zlyhá a nič sa nedeje.
2. Agent odpovie `{ stations: [ { station_id, market_day, has_state } ], host_claim }`.
3. Host pre každú stanicu s `market_day < day` alebo neprázdnym inboxom spustí `prepareDelivery` a pošle `sb2.deliver`.
4. Agent spustí `stationStepWorld`, uloží market stav, aktualizuje zrkadlo a odpovie výsledkom.
5. Host spustí `commitDelivery` a označí sekcie ako dirty. Uloží sa pri najbližšom dirty flushi (najneskôr o 1 s).

Agent: stagehand `sb2_station_agent` s `uniqueId`. Spawnuje ho merchant hook (P-A) alebo terminál pri `init`, ak `world.findUniqueEntity` nevráti existujúceho. Nemá `update` (čisto správami), takže na entity tick nič nestojí. Lazy recompute pri otvorení obchodníka bez hosta (follower sám na stanici) beží iba DPS časť (`advanceTo` + `recomputeAll`) s posledným známym dňom zo zrkadla. Ceny sú potom zastarané najviac o deň; vízia dovoľuje eventual consistency.

**Day tick host**: `mod/scripts/sb2_economy_host.lua` v `genericScriptContexts` hráča. Beží iba ak `sb2_economy_role == host` a agent nehlási konflikt (sekcia 2.2, Co-op).

**Atomicita**: player súbor ukladá engine celý naraz (pri warpe, periodicky, pri ukončení). Predpoklad A1: všetky `player.setProperty` z jedného Lua volania skončia v tom istom snapshote. Q2 RELOAD to overuje iba pre world property, takže pre player property sa manifest vzor použije vždy, nie podmienene: sekcie sa zapíšu ako `sb2_u_<sekcia>` s poľom `gen`, `sb2_u_core.gen` sa zapíše posledné, loader odmietne stav, kde `gen` sekcie ≠ `core.gen`, a vráti fail-closed. Lacné, lebo sekcie sú len 4–5.

**Mapovanie na `sb2_storage`**: `newPlayerPropertyBackend()` už existuje. Pribudne `newSectionedBackend(inner, layout)` (spoločné s S-A) a pre market stav `newWorldPropertyBackend()` bez zmeny, iba kľúč dostane `<uid>`: `sb2_storage.marketKey(station_id)` dostane voliteľný druhý parameter. Je to rozšírenie stable API, nie zmena.

**Co-op (trust-based):**
- Každý hráč je defaultne host vlastnej ekonomiky (SP správanie).
- Agent drží v zrkadle `host_uuid` prvého hosta, ktorý poslal `hello`. Druhý host s iným `host_uuid` dostane `role_conflict`, jeho player script sa na túto session prepne do `follower` (svoju universe kópiu nemaže ani nemení, iba ju zmrazí) a terminál ukáže „Ekonomiku vedie <meno>; tvoja lokálna ekonomika je pozastavená“.
- Trvalá voľba je tlačidlo v termináli „Som follower v tejto skupine“ (`sb2_economy_role`). Automatická detekcia hostiteľa hry v Lua API nie je známa (riziko R6).
- Klient vidí ceny zo spoločného world stavu (server), čiže zhodne s hostom. Frakcie a konvoje vidí zo zrkadla, ktoré je zastarané najviac o jeden `hello` cyklus (5 s).

**Migrácia**: baseline. `layout_version: 1` v `sb2_u_core`. Ak sa neskôr zmení L (napr. FU update zmení engine), zmena rozloženia = nová `layout_version` s backupom cez `loadState`. Obsahové schémy sa nemenia.

**Veľkosť**: universe pri 200 staniciach: `known_stations` asi 60 KB, `trade_flows` asi 12 KB, faction asi 40 KB, inbox typicky < 30 KB, v najhoršom prípade 200 × 60 × 120 B ≈ 1,4 MB. Najhorší prípad je dôvod, prečo inbox potrebuje globálny strop (`max_inbox_total`, návrh 3000 eventov, najstaršie preč s logom), nielen strop per stanica. *Stav 2026-12-12: implementovaný* – `max_inbox_total = 3000` v `sb2_economy_day.config`, `sb2_trade_flow.enforceInboxCap` (raz za deň v `universeDay` a po presmerovaní v `commitDelivery`), zahodené sa počítajú v `universe.inbox_dropped`.

### 2.3 Variant S-C – všetko v player property (núdzový)

**Podmienka**: RELOAD = `both chunks empty` (world property sa nezachová), alebo L < 16 KB, alebo stanice ležia na svetoch, ktoré properties zahadzujú (riziko R4).

**Rozloženie**: universe sekcie ako v S-B, k tomu `sb2_m_<station>` pre market stavy, všetko v player property hosta. Strop `max_market_states` (návrh 60) s LRU podľa `last_visited_day`. Vyradená stanica sa pri ďalšej návšteve založí odznova s logom a dôvodom v termináli „trh zabudnutý (limit pamäte)“. Žiadny agent ani správy: host robí `stationStep` lokálne a merchant hook si ceny pýta od hráča, ktorý interaguje (`world.sendEntityMessage(args.sourceId, …)`). To je async, takže prvé otvorenie ukáže posledný cache, ktorý hráč poslal pri príchode na svet.

**Dôsledky**: v co-ope ekonomiku vidí iba host; follower má statické FU ceny s dôvodom „ekonomiku vedie host“. Odhad veľkosti player súboru: 60 × 13 KB ≈ 0,8 MB navyše, čo treba zmerať (R1). Ide o degradáciu, nie o cieľový stav. Ak nastane, CLAUDE.md „co-op compatible“ pre v0.1 platí iba v obmedzenej miere a treba to zapísať do `KNOWN_ISSUES.md`.

### 2.4 Vrstva K – sekciovanie a chunking podľa L

Universe stav sa sekciuje vždy (kvôli dirty zápisom, 2.0.7). Chunking market stavu závisí od L:

| L | Market stav (asi 13 KB, 30 položiek) | Universe sekcie | Poznámka |
|---|---|---|---|
| ≥ 1 MB | jeden kľúč | sekcie bez chunkovania | najjednoduchšie |
| 64 KB … < 1 MB | jeden kľúč | sekcia nad L/2 sa rozdelí na diely (`sb2_u_stations__g<gen>_p<i>`) | `known_stations` po 100 staniciach na diel |
| 16 KB … < 64 KB | rozdelený podľa kategórie (`…__g<gen>_<kategoria>`) + manifest | každá sekcia po dieloch ≤ L/2 | nutný `estimateSize` |
| < 16 KB | – | – | S-C |

Chunking je **štrukturálny** (podľa kategórie, podľa rozsahu staníc), nie po bajtoch serializovaného stringu. Dôvod: nevyžaduje JSON parser v Lua (`sb.parseJson` nie je overený) a čiastočný stav je čitateľný pri debugovaní.

**Manifest** = hlavný kľúč: `{ chunked = true, layout_version, gen, parts = [mená], counts = {…} }`. Zápis prebieha v poradí: nové diely s `gen + 1`, potom manifest, potom zmazanie dielov `gen`. Pri čítaní: chýbajúci diel alebo nezhodný `counts` = fail-closed. Osirelé diely (pád pred manifestom) sa zmažú pri ďalšom zápise, lebo mená sú deterministické (`gen + 1`). Legacy kľúč bez `chunked` sa načíta ako celok a pri ďalšom uložení prepíše do nového rozloženia (s backupom).

`estimateSize(tbl)` je čistá funkcia v `sb2_util`. Odhaduje veľkosť JSON zhora (kľúče + čísla po 24 B + stringy), bez serializácie.

*Stav 2026-12-12:* L ≥ 5 MB → riadok **≥ 1 MB** tabuľky vyššie: market stav jeden kľúč, universe sekcie bez delenia na diely, `estimateSize` netreba. Implementované v `sb2_storage.newSectionedBackend` / `newUniverseBackend` s odchýlkami od návrhu:

- diel sekcie je `<key>__<sekcia>__g<gen>` a nesie `{ gen, n, data, sum }`; manifest je hlavný kľúč (`sb2_sectioned = true`, `layout_version`, `gen`, `schema_version`, `core`, `sections`), nie `chunked`/`parts`/`counts`;
- navyše **kontrolný súčet** `sum` (32-bit hash stabilnej serializácie, `verify_on_load`) – zachytí aj diel s rovnakým `gen`, ale iným obsahom;
- nezmenené sekcie sa neprepisujú (`saveSections(key, value, dirty)`, bez `dirty` rozhodne fingerprint);
- legacy stav v jednom kľúči sa pri prvom uložení prevedie s backupom `<key>_bak_layout0`.

Manifest je povinný bez ohľadu na RELOAD, lebo 1. beh Q2 ukázal, že zápis viacerých kľúčov nie je atomický.

### 2.5 Porovnanie storage variantov

| | S-A | S-B | S-C | S-D (OSB, voliteľný) |
|---|---|---|---|---|
| Inbox bez prítomnosti hosta | áno | nie (doručí sa, keď host príde) | nie | áno (server) |
| Co-op konzistencia cien | áno (server) | áno (server) | iba host | áno (server) |
| Frakcie/konvoje u klienta | priamo | zrkadlo, ≤ 5 s | nie | cez správy zo servera |
| Viac postáv v jednom vesmíre | zdieľajú ekonomiku | oddelené cez `<uid>` | oddelené | zdieľajú (kľúč bez uid) alebo oddelené (kľúč s uid) |
| Zložitosť M5 | M+ | M+ (správy, agent) | M (bez agenta) | S (jeden backend súbor) |
| Výkon tick | 0 (agent bez update) + host 0,01 ms | rovnako | host 0,01 ms | zápis do pamäte, disk po 2 s |
| Najväčšie riziko | súbežné world thready | latencia/strata správ, R6 | veľkosť player súboru | vyžaduje OpenStarbound na hostiteľovi; nikdy nie je jediná cesta |

### 2.6 Voliteľný backend S-D – OpenStarbound `root.*ModStorage`

Zdroj: `doc/lua/openstarbound/root.md` v repozitári OpenStarbound (prečítané 2026-12-12). OpenStarbound je komunitný engine odvodený z uniknutého zdrojového kódu Starbound 1.4.4, samostatný spustiteľný súbor, načíta Workshop mody. Nie je oficiálny a náš mod ho **nikdy nevyžaduje**; CLAUDE.md pravidlo „výlučne Starbound Lua API“ platí, S-D je detekcia za behu ako pri `root.assetExists`.

Čo API dáva (podľa dokumentácie, v hre neoverené):

| Vlastnosť | Hodnota | Dôsledok pre nás |
|---|---|---|
| Scope | per mod a **per stroj**; server má vlastnú kópiu vo svojom `storage/` | v SP aj pre hostiteľa co-opu je to universe-scope úložisko na serveri, presne to, čo S-A sľuboval a vanilla nemá |
| Limit | 4 MiB serializovaných dát per mod, väčší `set` skončí chybou a nič nezmení | vrstva K sa zjednoduší na sekcie, chunking netreba |
| Dostupnosť | každý skript načítaný z assetov, aj `safeScripts: true`, `root` existuje v object aj pane kontexte | day tick môže bežať v serverovom skripte objektu alebo stagehandu, netreba player kontext |
| Zápis | do pamäte okamžite, na disk ~2 s po zmene a pri ukončení; `root.flushModStorage()` zapíše hneď | pád hry stratí ≤ 2 s; manifest s checksumom ostáva, flush po dennom kroku |
| Súbor | `storage/modstorage/<name>.json`, čitateľný JSON | debug a záloha bez nástrojov; migrácia schém rovnaká ako dnes |
| Kľúče | ľubovoľné; odporúčané `player.uniqueId()..` alebo `world.id()..` pre per-postavu/per-svet dáta | universe stav pod `universe/<section>`, stanice môžu ostať vo world property (S-B) alebo ísť sem pod `station/<id>` |

Ďalšie OSB API relevantné pre M5–M8: `world.isServer()/isClient()` (dnes hádame z prítomnosti `player`), `world.callScriptContext` (volanie world skriptu bez entity message), `world.sendPacket` (nízkoúrovňové, nepoužiť). Pre preklad (`mod_fu_cs`): `onLoad`/`postLoad` skripty v `_metadata` s `assets.*` API vedia prepísať texty pri načítaní bez 12 000 JSON patchov, a `.patch.lua`.

**Rozhodnutie (aktualizované 2026-12-12 po rozhodnutí o engine forku, `docs/vision.md` Engine)**: S-D je **preferovaný** universe backend, lebo cieľový engine je fork OpenStarboundu. S-B (už rozpracované ako M5 host glue) sa dokončí ako fallback pre vanilla a ako záchrana, ak test Q1d (E0) ukáže, že mod storage nefunguje podľa dokumentácie. Poradie: E0 test → ak PASS, `mod_storage` backend v `sb2_storage` a day tick v serverovom skripte (E2) → S-B ostáva za detekciou API. Overiť v hre: (1) `root.setModStorage` z serverového skriptu objektu na svete A je čitateľný na svete B, (2) prežije reštart, (3) 1 MB zápis prejde, (4) klient na vanilla engine sa pripojí na OSB server a terminál funguje. Zadanie: `docs/tasks/local-agent-openstarbound.md`.


**Implementované (zadanie 02, 2026-12-13)**: `sb2_storage.newModStorageBackend(opts)` v `mod/scripts/sb2_storage.lua`, testy v `mod/tests/sb2_storage_test.lua`. Fakty z hry na forku (`prototypes/results/q1d_osb_api.md`, všetkých 6 krokov PASS): zdieľané medzi svetmi, prežije reštart, 4 MiB na mod (kľúč: `len(json) + len(key) + 4`), `set` nad limit vyhodí a nič nezmení, poškodený súbor sa načíta ticho ako prázdny.

| Vec | Implementácia |
|---|---|
| Detekcia | `sb2_storage.detectUniverseBackend()` vráti `"mod_storage"` iba ak existujú `root.setModStorage`, `getModStorage` aj `modStorageKeys`, inak `"playerProperty"` (S-B ostáva fallback a záchrana) |
| Kľúče | `sb2/universe/<kľúč>` (manifest `sb2_economy_global`, diely `..__<sekcia>__g<gen>`, `sb2_faction_state`) a `sb2/station/<station_id>` (market stav; mapuje sa z `sb2_market_state_<id>` a `sb2_market_state_<uid>_<id>`) |
| Volanie bindingu | iba z lokálnych funkcií v našom súbore, bez tail callu (`pcall(root.setModStorage, ...)` aj `return root.x()` by engine priradil cudziemu volajúcemu a zlyhalo by to) |
| Limit | odhad veľkosti pred zápisom (`estimateJsonSize`), varovanie raz nad `mod_storage_soft_limit_bytes` (default 3 MiB v `sb2_host.config`), nad 4 MiB P0 chyba a nič sa nezapíše; chyba z enginu sa tiež mení na P0 |
| Poškodený súbor | povinný nezávislý marker v S-B úložisku (`opts.marker`, helpery `newPlayerMarker`/`newWorldMarker`); marker hovorí „stav existoval“, mod storage je prázdny: P0, backend odmietne čítať aj zapisovať, kým sa neprevolá `resetMarker()`. Existujúci stav bez markera marker doplní |
| Zápis len na serveri | konštruktor odmietne kontext `client` a `unknown` (`world.isServer()`), povolené sú `server` a `universe` (bez `world`) |
| Flush | `backend.flush()` / `sb2_storage.flush(backend)` volá `root.flushModStorage()`; volať po dennom kroku |
| Migrácia | `sb2_storage.migrateBackendState(src, dst, keys, log)`: kľúč, ktorý má S-B a nemá S-D, skopíruje s backupom `<kľúč>_bak_from_player`, overí čítaním, zaloguje; nikdy neprepíše existujúci stav |

Dôsledky: limit 4 MiB je za celý mod, stanice a universe sekcie sa o neho delia (stanica 5–20 KB, rádovo 200–800 staníc); `world.id()` existuje iba na OSB, preto kľúče staníc idú podľa `station_id`, nie `world.id()`; klientsky zápis v co-ope by pristál na stroji klienta, preto backend v klientskom kontexte nevznikne. Neoverené v hre: co-op a poškodený súbor (iba test v stub prostredí).


**Zapojenie ekonomiky na storage a serverový tik (vetva `claude/e2-wiring`, 2026-12-13)**

| Vec | Rozhodnutie |
|---|---|
| Kto drží stav | Na OSB s universe hostom je jediný zdroj pravdy **server** (`sb2_universe_host`, mod storage). Player host (`sb2_economy_host`) nemá stav, hodiny ani denný krok; beží ako *standby* a robí iba relay doručení agentovi stanice na svete hráča (`sb2_agent_relay`). Na vanille a na OSB bez universe hosta sa nič nemení (S-B, rezim *standalone*). |
| Ako sa player host dozvie, že universe host beží | Pri `init()` pošle `universe.sendServerUniverseMessage("sb2.universe.status")` (dostupné na klientskom main threade, teda aj u co-op hosťa). Odpoveď `{ ok, context = "universe", host_state, ... }` = standby; chyba alebo „not handled“ = S-B; bez odpovede do `probe_timeout_seconds` (5 s) = S-B. Čítanie mod storage z klienta sa **nepoužíva**: u co-op hosťa by čítalo jeho vlastný súbor. Zlyhaný universe host (`host_state = "failed"`) tiež znamená standby, nie S-B, aby nevznikla druhá ekonomika. |
| Spravy | `sb2.universe.status/register/getFactions/relayHello/relayCommit/migrate` (handlery v universe kontexte cez `message.setHandler`). Handler player skriptu nemôže vrátiť promise, preto na `sb2.host.register/status/getFactions` odpovie v standby `reason = "use_universe"` a **pane** (`sb2_market_pane`) pošle ten istý request priamo serveru (`universe.sendServerUniverseMessage`). |
| Doručenie staníc | Server nevie poslať správu entite agenta: `universe.sendWorldMessage` ide iba na world skripty (handlery `message.setHandler` vo world kontexte), nie na entity message handler objektu. Preto zostáva **cesta cez agenta na svete hráča**: cyklus `status -> hello (agent) -> relayHello (server) -> deliver (agent) -> relayCommit (server)` každých `hello_interval_seconds`. Server drží zmrazené doručenie, agent dedupuje, strata odpovede je bezpečná. Stanice v nenačítaných svetoch idú do inboxu ako doteraz. Alternatíva (world script kontext + `universe.sendWorldMessage` + `world.sendEntityMessage` z neho) vyžaduje patch `worldserver.config`, nerobí sa teraz. |
| Migrácia S-B -> mod storage | Bez player property universe kontext nevidí S-B stav, preto ho **pošle player host**. Ak mod storage nemá žiadny stav, universe host zostane v stave *awaiting* (nič nezapisuje, tik nebeží) najviac `migration_grace_seconds` (120 s) a čaká na `sb2.universe.migrate`: `decision = "state"` (S-B stav) alebo `"none"` (S-B stav neexistuje). Prijme sa iba od **admin klienta** (uuid hráča sa porovná s `universe.uuidForClient` pripojených adminov; v SP a u hostiteľa je lokálny hráč admin). Kopíruje `sb2_storage.migrateBackendState` (`<kľúč>_bak_from_player`, spätné čítanie), potom normálny `init` a porovnanie uid, dňa, hodín, počtu staníc a dňa frakcií; nezhoda alebo neplatný stav = **P0**, host sa zastaví. Existujúci stav v mod storage sa **nikdy neprepíše** (ponuka sa vtedy odpovie `has_state`). Po lehote bez rozhodnutia vznikne nový vesmír a S-B stav hráča ostane nedotknutý a ignorovaný (varovanie v logu). S-B stav ostáva v player property aj po migrácii (rollback), nemaže sa. Poškodený S-B stav sa neposiela (P0 v logu hráča). |
| `sb2_host_core` | `Host:init()` s `allow_create = false` a bez stavu vráti `awaiting` (nie chyba); `createNew()`, `adoptMigrated()`, `relayHello()`, `relayCommit()`. Po dennom kroku `sb2_storage.flush(backend)` (sekciovaný backend preposiela `flush` na `inner`). Do universe stavu sa píše `backend = "<kind>"` (`mod_storage` / `playerProperty`) a pri zmene sa prepíše. `sb2_host_protocol.validateConfig` kontroluje `mod_storage_soft_limit_bytes` (celé číslo 1024..4 194 304), `probe_timeout_seconds` a `migration_grace_seconds`. |

Limity v co-ope (trust-based, eventual consistency):

- Hostiteľ (OSB server) musí mať mod aj fork; vanilla klient na OSB serveri nemá `universe.sendServerUniverseMessage`, takže jeho player host skončí v S-B a **vytvorí vlastnú, oddelenú ekonomiku** (varovanie v logu je „universe host not reachable“). Takéto spojenie nie je podporované pre ekonomiku.
- Hosť s OSB klientom: standby funguje, relay a pane idú cez server; **migráciu ponúkne iba admin**, S-B stav hosťa sa nikdy nemigruje.
- Doručenie nastane iba keď je na svete niektorého pripojeného hráča terminál (agent) a hráč má standby host; nenačítané svety čakajú v inboxe.
- Pane s `use_universe` vyžaduje `universe.sendServerUniverseMessage` v ScriptPane kontexte (v hre **neoverené**); ak chýba, terminál ukáže „host off“ a trhový breakdown z objektu funguje ďalej.
- Dokým hosť nezíska odpoveď na status, jeho terminál dostáva `use_universe`; ak server nikdy neodpovie, po `probe_timeout_seconds` nastúpi S-B.
- Neoverené v hre: že handler `message.setHandler` v universe kontexte dostane správy z klienta (zdroj: `StarUniverseServer.cpp` `receiveMessage` → `handleMessage` všetkých `scriptContexts`), uuid porovnanie admina a veľkosť migračnej správy.

---

**Doplnok 2026-12-31 (engine F34).** Na forku je limit mod storage nastaviteľný (predvolene 32 MiB na mod), zápis je atomický mimo herného vlákna a využitie dáva `root.modStorageUsage`. Backend S-D preto berie limit z `root.modStorageLimit` (inak 4 MiB), využitie z enginu (bez skenu všetkých hodnôt), soft limit je 90 % limitu a `flush()` sa pri stave nad 4 MiB preskakuje. Denník udalostí sa pri limite od 16 MiB presunie do hlavného storage, pozri `docs/event-log.md` 5.5.

## 3. Ceny (Q3)

### 3.0 Spoločné pre oba varianty

- **Výkup je vždy cez terminál.** Merchant okno (C++) počíta výkup ako `base × sellFactor` per obchodník. Ak Q3e nepotvrdí opak, DPS výkupná cena sa v ňom ukázať nedá. Terminál `sb2_market` dostane záložku **Predaj** (P-A) alebo **Obchod** (P-B). Pane beží u klienta a má `player` API (`consumeItem`, `addCurrency`), server objekt drží market stav.
- **FU balance sa neprepisuje, iba násobí.** Nákupná cena = `round(base_FU × buyFactor_obchodníka × M_DPS)`, kde `M_DPS = final / base` z `sb2_pricing`. Do vráteného configu ide `buyFactor = 1.0`. Výkupná cena v termináli = `base_FU × sell_factor_ref × M_DPS`, kde `sell_factor_ref` je v novom configu (default = vanilla `sellFactor`, okolo 0,2). DPS teda posúva ceny okolo FU hodnôt v hraniciach clampov 0,1×–10×, nikdy nenastaví absolútnu cenu.
- **Ochrana proti tlačiarni peňazí** (výkup za DPS v termináli vs. nákup za statickú cenu inde): denná kvóta výkupu per položka = `daily_turnover_baseline`. Nad kvótou sa výkup nepovolí, hráč dostane dôvod „stanica dnes viac nevykúpi“. Logaritmický `player_pressure` k tomu zníži cenu sám. Kvóta je transparentná, ukáže sa ako stĺpec „dopyt dnes“.
- **Dátový kontrakt dôvodov** ostáva ako dnes (`top_reasons_cache`, i18n kľúče `sb2.economy.reason.*`). Mení sa iba to, kde sa zobrazia.
- **Fallback režim** (FU verzia, fail-closed storage): hook vráti FU originál, dôvod `sb2_static_fallback`, terminál ukáže banner. Platí pre oba varianty.
- **Transakčný protokol terminálu** (co-op poradie podľa servera): `quote → commit → execute`. Pane si vypýta ponuku `{ price, quote_id, valid_s = 10 }`. Pri potvrdení pošle `commit`, server aplikuje `applyTransaction` a vráti finálnu cenu. Až potom pane spraví `consumeItem` / `addCurrency`. Ak lokálne vykonanie zlyhá (hráč medzitým item zahodil), pane pošle `rollback`, server vráti pressure späť a zapíše log. Ak cena medzi quote a commit vyskočí mimo ±5 %, commit vráti `price_moved` a hráč vidí novú cenu. Žiadna transakcia sa neaplikuje dvakrát (`quote_id` jednorazové).

### 3.1 Variant P-A – merchant config builder hook

**Podmienka**: Q3a PASS a Q3b PASS. Pri Q3b FAIL a Q3a PASS platí podvariant **P-A'** (nižšie).

**Čo M6 stavia:**

1. **Čistý modul** `sb2_merchant_hook`: `buildItems(items_in, market_state, merchant_ctx, cfg)` → `items_out` s `price` a `buyFactor = 1`, plus zoznam `{ item, reasons }`. Netrackované položky prejdú bez zmeny. Rovnaký kontrakt ako economy 5.1, iba vstup je zoznam namiesto jednej položky.
2. **Objekty** (FU terramart, outpost obchody s `interactAction: OpenMerchantInterface` a statickým `interactData`): JSON patch pridá `scripts: ["/scripts/sb2_merchant_object.lua"]`. Skript v `onInteraction` vezme `config.getParameter("interactData")`, prepočíta ceny a vráti `OpenMerchantInterface`. Presne mechanizmus, ktorý dokazuje Q3b. Patch iba pre objekty, ktoré ešte nemajú `scripts` (kontrola pri generovaní zoznamu z rozbaleného FU).
3. **NPC obchodníci**: v súbore z Q3d sa funkcia, ktorá skladá `items`, **obalí**, neprepíše. Do `scripts` poľa merchant npctype (ideálne base type, z ktorého FU obchodníci dedia cez `baseType`) sa JSON patchom pridá `sb2_merchant_npc_wrap.lua` až za pôvodný skript. Ten uloží pôvodnú globálnu funkciu a nahradí ju verziou, ktorá výsledok prehnala cez `buildItems`. Runtime hook podľa CLAUDE.md, žiadny prepis Lua súboru.
4. **Identita a export stanice**: wrapper/objekt pozná `station_id` (sb2_station) a pri prvom otvorení pošle kategórie inventára obchodníka agentovi (trade flow 2.5 `exports`). Rasa NPC (`npc.species`) ide ako `home_race` (influence otvorená otázka 1).
5. **Detekcia nákupu** (pre `player_pressure`): C++ okno nevolá Lua pri nákupe. Hook pri otvorení pošle hráčovi (`args.sourceId`) správu `sb2.merchantSession { station_id, prices }`. Player script potom počas sedenia (≤ 60 s alebo kým sa hráč nevzdiali o > 10 blokov) každú sekundu porovná `player.currency("money")` a počty trackovaných položiek z ponuky (≤ 30 volaní `hasCountOfItem`) a rozdiel nahlási agentovi ako nákup. Je to heuristika; terminál ju označí „odhad z nákupu u obchodníka“. Presnosť sa meria v M9 (R5).
6. **Voliteľne**: patch `/interface/windowconfig/merchant.config` pridá statický label „Rozpad ceny: terminál SB2 na stanici“. Iba ak sa ukáže, že C++ pane renderuje pridané widgety (overí sa pri M6 v hre).

**P-A' (Q3b FAIL, Q3a PASS)**: objekt/NPC nevie vrátiť config z `onInteraction`. Agent potom pri každom doručení (2.2 krok 4) prepíše `interactData` obchodných objektov cez `object.setConfigParameter` (dosah iba na objekty na svete). Ceny sú staré najviac do ďalšieho doručenia. Pri NPC sa to isté skúsi cez parameter, ktorý používa skript z Q3d. Ak ani to nejde, NPC idú do P-B.

**Dôvody ceny:**
- Q3c FAIL: dôvody iba v termináli. Ponuka obchodníka a riadok v termináli zdieľajú tú istú cenu a terminál ju vysvetlí.
- Q3c PASS: tooltip dôvody **za prepínačom** `merchant_reason_tooltip` (default **vypnuté**). Kúpený item nesie `description` a stackuje sa oddelene. Pre FU veterána, ktorý craftí v stovkách, je to horšie ako jeden klik do terminálu. Kto chce, zapne si to v termináli (player property).

**FU kompatibilita a riziko:**

| Bod | Riziko | Zmiernenie |
|---|---|---|
| Patch objektov (pridanie `scripts`) | nízke, aditívny JSON patch | zoznam generovaný z rozbaleného FU, smoke test 9.3 |
| Obalenie NPC funkcie | **stredné**: ak FU skript z Q3d prepíše alebo premenuje funkciu, wrapper ticho nič neurobí | wrapper pri `init` overí, že funkcia existuje, inak `[SB2] WARN merchant hook inactive` + dôvod `sb2_static_fallback` (nie ticho). Kontrola v smoke teste po každom FU update |
| Iné mody obaľujúce tú istú funkciu | stredné (economy otvorená otázka 7) | obalenie je reťaziteľné (volá uloženú pôvodnú); poradie zapísať do `KNOWN_ISSUES.md` |
| `buyFactor` násobenie | nízke | `buyFactor = 1` + zapečenie faktoru, sekcia 3.0 |

**UX**: hráč obchoduje tam, kde je zvyknutý. Ceny sa líšia medzi stanicami a dôvod je na jedno kliknutie (terminál). Predaj surovín za trhovú cenu ide cez terminál; FU obchodník ďalej vykupuje za statických 20 %. Rozdiel sa hráčovi vysvetlí v termináli („obchodník vykupuje staticky, terminál podľa trhu“).

**Co-op**: ponuku skladá server (objekt/NPC) zo zdieľaného market stavu, takže klienti vidia rovnaké ceny pri otvorení. Okno je snapshot pri otvorení, druhý hráč vidí zmenu po znovuotvorení (do 30 s podľa vízie bez problému). Detekcia nákupu beží u kupujúceho klienta a správa ide na serverového agenta, poradie určuje server.

### 3.2 Variant P-B – obchod iba cez terminál

**Podmienka**: Q3a FAIL, alebo Q3d nenájde funkciu, ktorú by šlo obaliť, a P-A' nejde.

**Čo M6 stavia:**

1. Záložka **Obchod** v `sb2_market_pane`: zoznam trackovaných položiek stanice s cenou nákupu a výkupu, „dopyt dnes“ (kvóta), top 3 dôvody priamo v riadku, množstvo, tlačidlá Kúpiť a Predať. Protokol z 3.0.
2. **Ponuka stanice**: čo terminál predáva, určuje `exports` stanice (trade flow 2.5) + config `sb2_trade_desk.config` (kategória → itemy). Pri P-B obchodníka nevieme prečítať, takže `exports` = admin parameter `sb2_exports` + heuristika podľa typu sveta/stanice v JSON (trade flow otvorená otázka 1).
3. **Umiestnenie terminálu**: v0.1 admin spawn (ako dnes). Aby terminál existoval na staniciach bez zásahu admina, pridá sa patch FU/vanilla outpost a station dungeonov o objekt `sb2_market`. To je samostatná úloha s vlastným FU rizikom (patch dungeon `.json` / tilemap je krehký), preto ide **mimo M6**: v0.1 terminál položí hráč (recept v0.5) alebo admin.
4. FU obchodníci ostávajú úplne nedotknutí.

**FU kompatibilita**: najnižšie riziko. Nič FU sa nepatchuje (okrem voliteľného bodu 3).

**UX**: dva obchody na stanici (FU obchodník staticky, terminál dynamicky). Pre FU veterána je to čitateľné, ak terminál jasne ukazuje „trhová cena vs. FU cena“ ako ďalší stĺpec. Horšie pre imerziu: dynamická ekonomika je „v automate“, nie u NPC. Success criterion „každá dynamická cena má viditeľný dôvod“ je splnený doslovne, lebo dynamická cena existuje iba v termináli a tam má dôvod v tom istom riadku.

**Co-op**: transakcie idú cez server (commit), poradie je deterministické podľa príjmu. Dvaja hráči pri jednom termináli sa riešia `price_moved`.

### 3.3 Porovnanie cenových variantov

| | P-A | P-B |
|---|---|---|
| Kde hráč kupuje za DPS cenu | u FU/vanilla obchodníka | v termináli |
| Kde predáva za DPS cenu | v termináli | v termináli |
| Dôvod ceny | terminál (tooltip voliteľne) | v riadku ceny |
| Player pressure z nákupu | heuristika (R5) | presne |
| `exports` stanice | z inventára obchodníka | admin + heuristika |
| FU patche | objekty + npctype `scripts` | žiadne |
| Riziko pri FU update | stredné | nízke |
| Veľkosť M6 | L | M+ |

---

## 4. Rozhodovacia tabuľka

Veľkosti: **S** ≤ 0,5 dňa práce agenta (do ~150 riadkov Lua vrátane testov), **M** 1–2 dni, **L** 3–5 dní. Autorove in-game testy sa nepočítajú.

### 4.1 Storage

**Stav 2026-12-12:** SCOPE = per-world, L ≥ 5 MB → riadok **S1** (pri RELOAD = CONFIRMED) alebo **S7** (pri `mixed`); v oboch prípadoch S-B s manifestom, ktorý je už v kóde. S4 a S5 odpadajú. Zmenu na S-C (S6) môže vyvolať iba výsledok `both empty` z in-game testu reloadu.

| # | Výsledok | Variant | Vrstva K |
|---|---|---|---|
| S1 | SCOPE = per-world, L ≥ 1 MB, RELOAD = CONFIRMED | **S-B** | iba sekcie universe |
| S2 | SCOPE = per-world, 64 KB ≤ L < 1 MB | **S-B** | sekcie + diely nad L/2 |
| S3 | SCOPE = per-world, 16 KB ≤ L < 64 KB | **S-B** | + market podľa kategórie |
| S4 | SCOPE = universe **a** Q1c perzistencia po reštarte = áno | **S-A** | podľa L ako S1–S3 |
| S5 | SCOPE = universe, Q1c netestované alebo nie | **S-B** (universe scope sa nepoužije) + Q1c ako úloha | podľa L |
| S6 | RELOAD = both empty, alebo L < 16 KB | **S-C** | universe sekcie, market LRU |
| S7 | RELOAD = mixed state | variant podľa riadkov vyššie, manifest **povinný** aj pre market stav | vždy manifest |
| S8 | SCOPE = undefined (test neukončený) | zopakovať Q1 krok 4; dovtedy pripraviť spoločnú časť (4.3 M5-0) | – |
| – | IO = available | bez vplyvu (`safeScripts`), zapísať do economy 10 | – |
| – | `root.setModStorage` existuje (OpenStarbound) | **S-D** ako doplnkový backend k zvolenému S-x; vanilla cesta ostáva povinná | iba sekcie |

### 4.2 Ceny

**Stav 2026-12-12: otvorené.** Q3 neprebehol (dynamický shop sa neotvoril, statický shop a Q3d čakajú na ručnú kontrolu). Voľba P-A / P-A' / P-B sa urobí až po teste Q3; od nej závisí M6 glue, nie spoločný čistý modul `sb2_trade_desk` (4.3, riadky „oba“).

| # | Výsledok | Variant |
|---|---|---|
| P1 | Q3a PASS, Q3b PASS, Q3d: funkcia nájdená, FU override nie | **P-A** (objekty + NPC wrapper) |
| P2 | Q3a PASS, Q3b PASS, Q3d: FU skript prepisuje, funkcia je globálna | **P-A**, wrapper cieli FU verziu skriptu; riziko „stredné“ do KNOWN_ISSUES |
| P3 | Q3a PASS, Q3b PASS, Q3d: funkcia lokálna / nedá sa obaliť | **P-A iba pre objekty** + **P-B pre NPC tovar** (terminál) |
| P4 | Q3a PASS, Q3b FAIL | **P-A'** (prepis `interactData`), NPC podľa P1–P3 alebo P-B |
| P5 | Q3a FAIL | **P-B** (`buyFactor` per obchodník odmietame: jedna cena pre všetko nemá per-item dôvod) |
| Q3c | PASS | tooltip za prepínačom, default vypnutý |
| Q3c | FAIL | dôvody iba v termináli; economy 5.3 sa prepíše |

### 4.3 Konkrétne úlohy po rozhodnutí

**M4 – revízia docov** (agent, **M**, po vyplnení 1.4):

| Súbor | Zmena |
|---|---|
| `docs/economy-system.md` | v2: 2.1 hodiny (odohraný čas, 2.0.3), 2.3 slovo „ponuky“, 4.1 schema 2 + `delivered_ids`, 4.2 rozloženie podľa zvoleného variantu, 5.1/5.3 podľa P-x, 6.5 co-op podľa 2.2, 7.1 zosúladiť s víziou (korutina), 8.2 backupy cez backend, 9.2 debug cez záložku terminálu, 10 výsledky Q1–Q3 |
| `docs/influence-system.md` | 4.2 backend, co-op riadok (zrkadlo, nie `sb2_faction_status` world property) |
| `docs/trade-flow-v01.md` | 2.4 inbox cez `prepareDelivery/commitDelivery`, globálny strop inboxu, 6 co-op riadok |
| `docs/roadmap.md` | stav M0, M4; ak S-C alebo P-B, poznámka k definition of done |
| `KNOWN_ISSUES.md` | nové riziká R1–R6 ako sledované položky |
| `prototypes/*/README.md` | sekcia Výsledky (robí lokálny agent podľa `docs/tasks/local-agent-m0-m3.md`) |

**M5-0 – spoločná časť, nezávislá od variantu** (môže začať hneď po M4, aj pri S8):

| Súbor | Úloha | Veľkosť | Stav 2026-12-12 |
|---|---|---|---|
| `mod/scripts/sb2_economy_day.lua` | `prepareDelivery`, `stationStepWorld`, `commitDelivery`; `stationStep` ako kompozícia; `outbound_events` do inboxov susedov; globálny strop inboxu | M | **hotové** (+ `playedStep`, zmrazené doručenia) |
| `mod/scripts/sb2_market_state.lua` | `delivered_ids` (aditívne), dedupe v `stationStepWorld` | S | **hotové** (+ `outbound_seq`, `pendingOutbound`) |
| `mod/scripts/sb2_economy_clock.lua` (nový, čistý) | akumulátor odohraného času → deň; ochrana proti `dt` skokom (clamp na 1 s na update) | S | **hotové**, clamp 5 s (`max_clock_step_seconds`) |
| `mod/scripts/sb2_trade_flow.lua` | (nebolo v pláne) `eid`, `enforceInboxCap`, `inbox_dropped`, universe schema 2 + migrácia 1 → 2 | – | **hotové** |
| `mod/scripts/sb2_storage.lua` | `newSectionedBackend(inner, layout)`, manifest s `gen`, `marketKey(station_id, uid)` | M | sekciovaný backend **hotový** (+ kontrolné súčty, `newUniverseBackend`); `marketKey(station_id, uid)` **otvorené** (patrí k S-B glue) |
| `mod/scripts/sb2_util.lua` | `estimateSize` (iba ak S3/S7) | S | netreba (L ≥ 5 MB) |
| `mod/configs/sb2_economy_day.config` | `max_inbox_total`, `host_update_delta`, `day_slice_budget_ms` | S | **hotové** (+ `max_clock_step_seconds`, `delivered_ids_max`, `outbound_max_neighbors`); `host_update_delta` a `day_slice_budget_ms` iba validované, použije ich host glue |
| `mod/tests/…` | testy pre všetko vyššie (determinizmus, dedupe, gen/manifest, fail-closed) | v cenách vyššie | **hotové** |

**Ďalší krok (M5 glue, S-B):** `sb2_economy_host.lua` (player generic script: init load + cache, `playedStep` z `update`, korutinový `universeDay`, dirty flush sekcií), `player.config.patch`, `sb2_station_agent` (stagehand, `hello`/`deliver`/commit), `<uid>` v kľúčoch. Potom in-game test autora: day tick, warp, **reload po páde počas zápisu** (RELOAD, NIL, Q1b) a samostatne **test Q3**.

**M5 – podľa variantu:**

| Variant | Súbor | Úloha | Veľkosť |
|---|---|---|---|
| S-B | `mod/scripts/sb2_economy_host.lua` (nový, player generic script) | init load + cache, hodiny, korutinový `universeDay`, dirty flush, `hello/deliver/commit` klient, rola host/follower | M |
| S-B | `mod/player.config.patch` | `add` do `genericScriptContexts` (FU tiež patchuje `player.config`; iba `add` nového kľúča, žiadne `replace`) | S |
| S-B | `mod/stagehands/sb2_station_agent.stagehand` + `mod/scripts/sb2_station_agent.lua` | uniqueId, handlery `sb2.hello`, `sb2.deliver`, zrkadlo, claim hosta, lazy DPS bez hosta | M |
| S-B | `mod/objects/sb2_market/sb2_market.lua`, `sb2_market_pane.lua` | čítanie zo zrkadla, banner fail-closed / role_conflict, tlačidlo „follower“, debug „Day tick“ | S |
| S-B | `mod/configs/lang/{en,sk,cs}.config` | kľúče bannerov a rolí | S |
| S-A | ako S-B, ale agent zapisuje `sb2_u_*` na príkaz hosta a inbox je append-only per deň | M + M |
| S-C | `sb2_economy_host.lua` s lokálnym `stationStep` a LRU market stavov; bez agenta | M |
| S-C | merchant/terminál pýtajú ceny od hráča cez `args.sourceId` | S |

**M6 – podľa variantu:**

| Variant | Súbor | Úloha | Veľkosť |
|---|---|---|---|
| oba | `mod/scripts/sb2_trade_desk.lua` (nový, čistý) | quote/commit/rollback, kvóta, `sell_factor_ref`, `price_moved` | M |
| oba | `mod/configs/sb2_trade_desk.config` | spread, kvóty, valid_s, tolerancia | S |
| oba | `sb2_market.lua` + `sb2_market_pane.lua` | záložka Predaj (P-A) / Obchod (P-B), správy quote/commit/rollback | M (P-A) / L (P-B) |
| P-A | `mod/scripts/sb2_merchant_hook.lua` (nový, čistý) | `buildItems`, zapečenie `buyFactor`, reasons | M |
| P-A | `mod/scripts/sb2_merchant_object.lua` + `mod/objects/**/<obchod>.object.patch` (cesta zrkadlí cieľový asset, sekcia 6 bod 13) | `onInteraction` z `interactData`; zoznam objektov z rozbaleného FU (nástroj na vygenerovanie zoznamu: S) | S + S |
| P-A | `mod/scripts/sb2_merchant_npc_wrap.lua` + `mod/npcs/<z Q3d>.npctype.patch` | obalenie funkcie z Q3d, kontrola existencie pri init | S |
| P-A | `mod/scripts/sb2_trade_observer.lua` (časť player scriptu) | heuristika nákupu počas sedenia | M |
| P-A | `mod/interface/windowconfig/merchant.config.patch` | voliteľný hint label | S |
| P-A' | `sb2_station_agent.lua` | prepis `interactData` pri doručení | S |
| P-B | `mod/configs/sb2_trade_desk.config` | ponuka stanice podľa `exports` a typu stanice | S |

**Súčty (odhad, agent):**

| Kombinácia | M4 | M5-0 + M5 | M6 | Spolu |
|---|---|---|---|---|
| S-B + P-A (očakávaná) | M | ≈ 3× M + 3× S | ≈ 3× M + 4× S | 8–12 dní |
| S-B + P-B | M | ≈ 3× M + 3× S | ≈ 1× M + 1× L + 2× S | 7–10 dní |
| S-C + P-B | M | ≈ 2× M + 2× S | ako vyššie | 5–8 dní |
| S-A + P-A | M | ≈ 4× M + 3× S | ako S-B + P-A | 9–13 dní |

Poradie commitov (každý samostatne s test planom, roadmap 4 bod 5): M4 doc → M5-0 čisté moduly + testy → M5 glue → in-game test autora (day tick, warp, reload) → M6 čisté moduly → M6 glue → in-game test → M7/M8 napojenie.

---

## 5. Otvorené riziká a merania v M9

### 5.1 Riziká, na ktoré M0 neodpovie

| # | Riziko | Dopad | Ako to zistíme |
|---|---|---|---|
| R1 | Limit a cena `player.setProperty` (veľkosť, čas konverzie, sekanie pri ukladaní player súboru) | S-B, S-C | Q1b (1.5) alebo prvá úloha M5; M9 meria veľkosť player súboru |
| R2 | ~~Universe scope prežije reštart?~~ **uzavreté 2026-12-12**: scope je per-world, S-A vylúčený | S-A | – |
| R3 | Výkup v merchant okne ignoruje per-item cenu | P-A; preto je predaj vždy cez terminál | Q3e |
| R4 | Stanice na instance svetoch s `persistent: false` (časť outpostov, misie, niektoré FU stanice) properties zahodia | stratený market stav, inbox mieri do prázdna | M9: zoznam typov svetov, kde `sb2_market_state_*` prežije odchod a reload; nepersistentné svety pridať do denylistu v configu |
| R5 | Heuristika nákupu u obchodníka (P-A): falošné pozitíva (loot počas sedenia), nezachytené nákupy | nepresný `player_pressure` | M9: 20 nákupov, porovnať log s realitou; ak presnosť < 90 %, pressure iba z terminálu |
| R6 | Detekcia hostiteľa hry v co-ope (Lua API nemá „som server host“) | dvaja hostia → dve ekonomiky na jednom svete | co-op test 2 hráčov; dovtedy explicitná rola + claim cez zrkadlo |
| R7 | Latencia a strata `sendEntityMessage` pri warpe | oneskorené doručenie | dedupe + opakovanie; M9 počíta opakované doručenia |
| R8 | Spawn stagehandu s `uniqueId` z objektu/NPC a jeho životnosť po unload sveta | agent chýba → bez doručenia | in-game test M5 |
| R9 | Dostupnosť `os.clock` v sandboxe na meranie 1 ms | bez merania nevieme dokázať success criterion | M5: ak chýba, merať cez počet operácií a `sb.logInfo` časové značky z engine logu |
| R10 | ~~`io.*` funguje iba u autora (`safeScripts: false`)~~ **uzavreté 2026-12-12**: `io` je `nil` aj u autora | – | – |
| R11 | FU update zmení skript z Q3d alebo zoznam obchodných objektov | hook prestane fungovať | wrapper hlási neaktivitu (3.1), smoke test 9.3 |
| R12 | Viac postáv v jednom vesmíre (S-A zdieľa ekonomiku, S-B oddeľuje) | dizajnové rozhodnutie, nie bug; po vylúčení S-A je zdieľaná ekonomika naprieč postavami možná iba nad S-B navyše (napr. spoločný `<uid>`), čo prináša R6-typ konfliktov | otázka pre autora (5.3) |

### 5.2 Čo merať v 10-hodinovom playteste (M9)

Proti definition of done v0.1 (roadmap 2):

1. **≥ 30 % pohyb za 5 ekonomických dní bez hráča**: pri 1800 s/deň je 5 dní 2,5 h hrania; 10 h = 20 dní. Zaznamenať `final` 3 komodít na 3 staniciach na začiatku každého dňa (debug export v termináli).
2. **Emergentná vojna alebo zmena sféry do 10 dní**: počet FIS akcií a zmien `sphereOwner` z logu `[SB2] economy_day`.
3. **Žiadna cena bez dôvodu**: v termináli počet riadkov s `final ≠ base` a prázdnymi `top_reasons` musí byť 0.
4. **Žiadny tick nad 1 ms**: max a p99 trvania `update` hosta, dávky `universeDay` na frame, handlerov agenta, `onInteraction` hooku (podľa R9).
5. **Storage**: veľkosť player súboru na začiatku a po 10 h, max veľkosť universe sekcií a market stavu, počet staníc, inbox celkom, počet fail-closed udalostí (musí byť 0), počet opakovaných doručení.
6. **Hodiny**: odohraný čas vs. `economy_last_day`; žiadne `clock_backwards` bez obnovy savu.
7. **Ekonomika**: max zisk za hodinu cez terminálový predaj vs. bežný FU príjem (ochrana proti tlačiarni peňazí, 3.0); počet zásahov kvóty.
8. **P-A**: presnosť heuristiky nákupu (R5), počet otvorení obchodníka s `sb2_static_fallback`.
9. **Co-op** (ak je k dispozícii druhý hráč, aspoň 1 h): rozdiely cien medzi klientmi pri tom istom obchodníkovi, výskyt `role_conflict`, staroba zrkadla.
10. **Stabilita**: záznamy P0–P3 do `KNOWN_ISSUES.md`, chyby `[SB2` v logu.

### 5.3 Otázky pre autora (rozhodnutia, nie testy)

1. **Viac postáv v jednom vesmíre**: má mať každá postava vlastnú ekonomiku (S-B s `<uid>`, navrhnuté), alebo majú zdieľať jednu? (S-A je vylúčený; zdieľanie by vyžadovalo nadstavbu nad S-B, viď R12.)
2. **Co-op rola**: stačí v0.1 explicitné tlačidlo „som follower“ + automatický claim prvého hosta na svete?
3. **Success criterion dôvodov**: pri P-A s vypnutým tooltipom je dôvod „na jedno kliknutie v termináli“, nie priamo v okne obchodníka. `vision.md` je zdroj pravdy; buď sa formulácia upraví (analýza 4.1 to navrhuje), alebo sa tooltip zapne defaultne a oddelené stackovanie sa prijme.
4. **Výkupná cena v termináli**: `sell_factor_ref` = vanilla 0,2 × `M_DPS` (konzervatívne, FU balance), alebo vyšší (trader persona, riziko inflácie)?
5. **Doplnky M0** (1.5): pridať Q1b/Q1c/Q3e pred spustením prototypov? (Q1c odpadá; Q1b a Q3e k ďalším in-game testom.)

---

## 6. Rozpory medzi dokumentmi a kódom

Iba zoznam; opravy patria do M4 revízie (economy doc v2) a príslušných docov.

**Stav 2026-12-12:** vyriešené body 1, 2, 3, 9, 10, 11 (kód `6d1a35c` + economy 2.1, 4.1, 4.2, 6.2/6.3, trade flow 2.4); bod 4 čiastočne (economy 4.2 opravená, 7.3 a 8.2/8.3 ešte hovoria o súboroch); bod 8 trvá (universe faction kľúč je stále `sb2_faction_state`, iba v inom úložisku ako demo world property). Ostatné body otvorené.

1. **Schema market stavu**: economy 4.1, 6.6 a príklady používajú `schema_version: 1`; kód má `sb2_market_state.SCHEMA_VERSION = 2` s poľom `outbound_events`, ktoré v doc schéme chýba.
2. **Hodiny**: economy 2.1 a `sb2_economy.config` (`tick_realtime_seconds: 1800`) hovoria o reálnom čase; komentár `sb2_economy_day.dayFromClock` čaká `world.day() + world.timeOfDay()`, čo je per-svet čas. Ani jedno nie je universe hodinami (návrh 2.0.3).
3. **Názov poľa**: economy 2.1 a 5.3 `recompute_max_age_ticks`; config a kód `recompute_max_age_days`.
4. **Universe úložisko a backupy**: economy 4.2, 7.3 a 8.2/8.3 počítajú so súborom `storage/sb2_economy_global.json`, atomic rename a `*.bak.v<N>` súbormi; kód ukladá kľúč `sb2_economy_global` cez abstraktný backend a backup ako kľúč `<key>_bak_v<N>` v tom istom backende (súborové I/O podľa analýzy 4.2 pravdepodobne neexistuje).
5. **Merchant hook**: economy 5.1 a 5.3 opisujú patch `merchant.lua` a UI tooltipu; analýza 4.1 a prototyp Q3 vychádzajú z C++ pane a hooku na mieste skladania `items`. Economy doc ešte nie je zrevidovaný (očakávané, M4).
6. **1 ms strop**: vízia (success criteria) „žiadny update tick handler nad 1 ms“; economy 7.1 vyníma day tick („môže trvať aj 50 ms“). Ak day tick beží v `update` player scriptu, je to tick handler. Návrh: korutina (2.0.7).
7. **Co-op sync**: economy 6.5 („klienti dostávajú push cez universe state sync“, „merchant UI natívne rieši stock“) predpokladá kanál a stock, ktoré engine nemá (vanilla obchodník nemá zásobu). Influence 6 hovorí o world property `sb2_faction_status`; v kóde je `sb2_faction_status` iba názov status kontraktu v `sb2_faction_state`, terminál číta world properties `sb2_faction_state` a `sb2_faction_stations` (demo).
8. **Kolízia kľúča**: `sb2_economy_day.config` `faction_state_key = "sb2_faction_state"` (universe stav) a `sb2_faction_panel.STATE_KEY = "sb2_faction_state"` (world property pre terminál). Pri S-A by sa prepisovali; pri S-B je to mätúce. Návrh: universe `sb2_u_faction`, zrkadlo `sb2_mirror_<uid>`.
9. **`outbound_events` bez konzumenta**: economy 6.2/6.3 sľubuje rozliatie glutu na susedov; kód eventy iba zapisuje (2.0.5).
10. **`stationStep` vs. engine realita**: `sb2_economy_day.stationStep` predpokladá universe a market stav v jednom kontexte; podľa analýzy 4.2/4.3 sú v rôznych kontextoch (player vs. server svet), okrem S-C (2.0.4).
11. **Inbox bez globálneho stropu**: trade flow 2.4 má iba `max_inbox_per_station` (60) a `sb2_economy_day.config` `max_hook_inbox_per_station`; pri 200 staniciach to v najhoršom prípade dáva ≈ 1,4 MB universe stavu (2.2).
12. **Počty testov**: roadmap 2 „jadro hotové (10 modulov, 133 testov)“ vs. CLAUDE.md „374 kontrol“ a 17 hotových modulov. Roadmapa je zastaraná.
13. **Umiestnenie patchov**: CLAUDE.md predpisuje priečinok `mod/patches/` a názov `original_path.config.patch`. Starbound asset loader ale aplikuje `X.patch` iba na asset s rovnakou cestou, takže `mod/patches/player.config.patch` by patchoval neexistujúci `/patches/player.config`. Patch musí zrkadliť cestu cieľa (`mod/player.config.patch`, `mod/objects/.../x.object.patch`). V M4 upraviť konvenciu v CLAUDE.md (rozhodne autor, agent CLAUDE.md nemení).
14. **Q1 README** očakáva výsledky „do economy docu sekcia 10“; `docs/tasks/local-agent-m0-m3.md` zakazuje lokálnemu agentovi meniť economy doc a výsledky ide do README prototypov a `prototypes/results/`. Nie je to konflikt, iba dve etapy (lokálny zber → M4 cloud revízia); v M4 to treba uzavrieť jednou vetou.

---

## Status

- **Verzia**: v1 draft
- **Dátum**: 2026-12-12 (doplnené výsledky z hry, stav M5-0 a sekcia 2.6 OpenStarbound v ten istý deň)
- **Stav**: storage provizórne **S-B** (S-A vylúčený prvým behom M0: SCOPE = per-world, IO = blocked, zápis nie je atomický naprieč kľúčmi; S-C iba ak reload test ukáže `both empty`; L a RELOAD z prvého behu neplatné, opakujú sa na serveri); M5-0 hotové, ďalej host glue S-B. S-D (OpenStarbound mod storage) iba ako voliteľný doplnkový backend, sekcia 2.6. Ceny **otvorené** do testu Q3. Dokument sa uzavrie poznámkou „rozhodnuté: S-B + P-y (+ S-D voliteľne)“ po teste reloadu a Q3.
- **Súvisiace docs**: `docs/economy-system.md`, `docs/trade-flow-v01.md`, `docs/influence-system.md`, `docs/roadmap.md`, `docs/planned-features-analysis.md`
