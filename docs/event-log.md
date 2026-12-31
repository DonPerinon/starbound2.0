# Galaxy Event Log (`sb2_event_log`) – denník udalostí galaxie

> **Stav:** design v1 (2026-12-13), implementované v0.5 (PR `claude/event-log`, poznámky „Implementácia“ v sekciách 5 a 6.1). Vznikol z rozhodnutia autora v `docs/bounty-integration.md` sekcia 11, bod 1: Event Log má vlastný krátky design pred implementáciou bounty. Je to v0.5 jadro (`docs/roadmap.md`) a spoločný základ pre features 02 Dynamic Contract Board, 18 Station Siege & Relief, 23 Sector Chronicle a 25 Bounty Integration.

Event Log je **append-only denník** toho, čo sa v galaxii stalo: cenové šoky, blokády, vojny, mier, konvoje, bounty, nové stanice. Každý záznam nesie odkazy na príčiny, takže z denníka sa dá poskladať reťaz „hlad Floranov, lebo blokáda Apexov, lebo hráč vykúpil potraviny na Fenrire“. Denník **nie je zdroj pravdy**: žiadne herné rozhodnutie (ceny, FIS, konvoje, bounty efekty) z neho nečíta. Je to výstup systémov, nie ich vstup.

## Out of scope tohto dokumentu
- UI kroniky, strom dôsledkov a export do textu (feature 23, vlastný doc). Tu je iba read API, ktoré kronika potrebuje.
- Obsah kontraktov (02) a obliehania (18). Tu je iba to, aké typy udalostí do denníka posielajú.
- Bounty typy udalostí sú definované v `docs/bounty-integration.md` 4.6; tento doc určuje ich formát.
- Udalosti zo sveta mimo ekonomiky (boj, questy FU, objavy planét).

---

## 1. Ciele

| Cieľ | Princíp z vision.md / CLAUDE.md |
|---|---|
| Hráč vidí, **čo sa stalo a prečo**, aj za dni, keď nebol pri tom | Transparent depth |
| Udalosti majú príčiny (max 3 odkazy), kronika z nich zloží reťaz až k akcii hráča | Emergent storytelling „s dôkazom“ |
| Jeden formát pre všetky systémy, nové typy cez JSON | Data-driven, modovateľnosť |
| Pokazený denník nikdy nepokazí ekonomiku | No silent failures, stabilita savu |
| Zápis < 0,1 ms na udalosť, žiadna práca mimo denného kroku a host správ | Performance < 1 ms |
| Pevný bajtový strop v 4 MiB mod storage | `docs/engine-fork.md`, mod storage |
| V co-ope vidia denník všetci (zrkadlo F4), bez prekročenia 64 KB broadcastu | SP-first, co-op compatible |

---

## 2. Čo je udalosť

### 2.1 Typy udalostí v0.5

Typ je reťazec `<doména>.<udalosť>`. Každý typ je deklarovaný v registri `mod/configs/sb2_event_types.config` (sekcia 4.2); nedeklarovaný typ sa nezapíše (sekcia 8).

| Typ | Kto emituje | Kedy | Hlavné parametre | Príčiny (typicky) |
|---|---|---|---|---|
| `station.registered` | universe host (`registerStation`) | prvé spoznanie stanice | `station`, `system` | – |
| `market.shortage` / `market.shortage_end` | universe host (`commitDelivery`) | `category_snapshot[kat]` klesne pod prah / vráti sa nad prah s hysterézou | `station`, `category`, `value` | posledný `market.player_pressure`, `faction.blockade_start` na stanici, `convoy.delayed` do stanice |
| `market.shortage_wide` a `_end_wide`, `surplus_wide` | universe host | rovnaká zmena v ten deň na viac ako `supply_individual_max` (2) staniciach | `category`, `count`, `station` (najvýraznejšia) | ako jednotlivé záznamy (max 3) |
| `market.surplus` / `market.surplus_end` | universe host (`commitDelivery`) | snapshot nad horným prahom / späť | `station`, `category`, `value` | `market.player_pressure`, prílev konvojov |
| `market.price_shock` | agent stanice, v `result.notable` pri commite | cena položky sa za deň pohne o ≥ `price_shock_pct` (default 25 %) | `station`, `item`, `pct`, `reason` (kľúč dôvodu DPS) | podľa `reason` (blokáda, konvoj, hráč) |
| `market.player_pressure` | agent stanice, v `result.notable` | player pressure položky prekročí `player_pressure_pct` (default 10 %) | `station`, `item`, `pct`, `player` (meno, ak je známe), `dir` (buy/sell) | – (koreň reťaze) |
| `convoy.delayed` | `universeDay` (trade flow) | konvoj dostal `blockade_delay_days` | `convoy`, `from`, `to`, `category`, `days` | `faction.blockade_start` |
| `convoy.lost` | rezervované pre v1.0 (prepad, feature 06) | – | – | – |
| `trade.day_summary` | `universeDay` | raz za deň, ak vznikli konvoje | `convoys`, `arrivals`, `top_route` | – |
| `faction.aggression_raised` / `faction.calmed` | `universeDay` (akcia R3 / R5) | každá akcia R3, R5 | `faction`, `aggression`, `hunger` | aktívne `market.shortage` potravín na staniciach sféry (max 3) |
| `faction.blockade_start` | `universeDay` (R4, R2) | nový blokádny event vo `faction_state` | `faction`, `station`, `until`, `fev` (id faction eventu `ev_xxxx`) | posledný `faction.aggression_raised` frakcie alebo `faction.war_declared` |
| `faction.blockade_end` | `universeDay` | blokáda expirovala alebo `ended_by` | `faction`, `station`, `fev`, `ended_by` (`expired`/`peace`/`bounty`) | `faction.blockade_start` + `faction.peace` / `bounty.blockade_broken` |
| `faction.war_declared` | `universeDay` (R4 s `war = true`) | začiatok vojny | `faction`, `enemy` | `faction.blockade_start` |
| `faction.peace` | `universeDay` (R1) | koniec vojny | `faction`, `enemy`, `war_days` | `faction.war_declared` |
| `bounty.*` | bounty integrácia | `docs/bounty-integration.md` 4.6 | tam | `cause_id` z bounty docu = prvý prvok `c` |
| `contract.*`, `siege.*` | features 02, 18 (vlastné docy) | – | – | – |
| `system.catchup_skipped` | `universeDay` | inactivity catch-up preskočil dni | `from`, `to` | – |
| `system.events_truncated` | `sb2_event_log` | denný strop udalostí prekročený | `day`, `dropped`, `by_type` | – |

Zámerne sa **nelogujú**: R6 HOLD, R2 CONTINUE_WAR bez novej blokády, jednotlivé príchody konvojov (iba denný súhrn), bežný decay cien. Denník má byť čitateľný, nie úplný.

### 2.2 Závažnosť (`s`)

| `s` | Význam | Príklady | Retencia |
|---|---|---|---|
| 1 | detail | `trade.day_summary`, `market.price_shock` | iba hot ring |
| 2 | dôležité | shortage, surplus, player pressure, aggression, convoy.delayed | hot ring |
| 3 | kronika | blokáda, vojna, mier, bounty prelomila blokádu, kapitulácia (18) | hot ring + chronicle tier |

Záznam s `s < 3`, na ktorý odkazuje záznam s `s = 3`, sa pri kompakcii **povýši** do chronicle tieru (príčiny veľkých udalostí sa nestratia, sekcia 5.3).

---

## 3. Schéma záznamu

Krátke kľúče, lebo záznamov sú stovky a delia sa o 4 MiB.

```json
{ "n": 1842, "d": 147, "t": "faction.blockade_start", "s": 3,
  "p": { "faction": "apex", "station": "fenrir_hub", "until": 154, "fev": "ev_0031" },
  "c": [1839], "sub": ["st:fenrir_hub", "fac:apex"] }
```

| Pole | Typ | Povinné | Význam |
|---|---|---|---|
| `n` | int | áno | poradové číslo v denníku, monotónne, nikdy sa neopakuje (ani po kompakcii); id udalosti |
| `d` | int | áno | ekonomický deň (`economy_last_day` pri zápise; pri catch-upe simulovaný deň `d`) |
| `t` | string | áno | typ z registra |
| `s` | int 1–3 | áno | závažnosť (default z registra, emitter ju smie zvýšiť, nie znížiť) |
| `p` | object | áno (môže byť `{}`) | parametre; iba skaláre (string, number, bool) a pole skalárov, max 8 kľúčov, string ≤ 64 znakov |
| `c` | int[] | nie | príčiny: `n` starších záznamov, max 3, každé `< n` |
| `sub` | string[] | nie | subjekty pre filtre UI: `st:<station>`, `fac:<faction>`, `sys:<system_key>`, `pl:<meno>`, max 4 |

Text sa **neukladá**. i18n kľúč je odvodený z typu (`event.<t>`, napr. `event.faction.blockade_start`), parametre sa dosadia pri vykreslení (sekcia 7). `id` udalosti navonok (pre bounty `cause_id`, kroniku, mirror) je `n`; s `log_uid` vesmíru je jednoznačný aj medzi epochami (sekcia 8.3).

### 3.1 Manifest `sb2_event_log` (schema 1)

```json
{
  "schema_version": 1,
  "log_uid": "u_3f9c_e1",
  "next_n": 1843,
  "segments": [ { "k": 37, "first_n": 1800, "last_n": 1842, "count": 43, "bytes": 9120, "sum": "a91f..." } ],
  "chronicle": { "k": 2, "count": 118, "bytes": 30400, "sum": "77c0..." },
  "cause_index": { "st:fenrir_hub:food": { "n": 1839, "d": 146 }, "fac:apex:aggr": { "n": 1839, "d": 146 } },
  "shortage_flags": { "fenrir_hub": { "food": "low" } },
  "daily": { "day": 147, "count": 12 },
  "stats": { "dropped_invalid": 0, "dropped_cap": 0, "compacted": 400, "promoted": 31 },
  "migration_history": []
}
```

Segment `sb2_event_log__seg_<k>` (schema 1): `{ "schema_version": 1, "k": 37, "events": [ ... ] }`, najviac `segment_events` (default 50) záznamov. Chronicle `sb2_event_log__chr_<k>` má rovnaký tvar. `sum` je odtlačok segmentu (ten istý ako `_fingerprint` v `sb2_storage` sekciovaní), overuje sa pri načítaní.

`cause_index` mapuje „posledná relevantná udalosť pre subjekt“ na `n` (napr. `st:<id>:<kategória>`, `fac:<id>:aggr`, `fev:<ev_id>`, `war:<a>|<b>`). Z neho emittery berú príčiny bez prehľadávania denníka. Položky staršie ako `cause_window_days` (default 10) alebo s `n` mimo hot ringu sa mažú pri kompakcii; strop 512 položiek.

---

## 4. Kto zapisuje

### 4.1 Jediný zapisovateľ

Zapisuje iba **inštancia `sb2_event_log` v universe hoste** (`sb2_host_core` vlastní objekt, `sb2_universe_host` ho drží v tom istom Lua stave ako ekonomiku). Všetky zápisy idú cez `sb2_event_log.append(log, draft)`; iné moduly dostanú iba „sink“ funkciu a vracajú drafty. Pretože je to jeden Lua stav a sekvenčný beh, nie sú preteky.

Dve miesta, kde host volá `append`:

| Miesto | Udalosti | Deň `d` |
|---|---|---|
| `sb2_economy_day.universeDay`, v slučke pre každý deň `d`, po krokoch (1)–(3) | `convoy.*`, `trade.day_summary`, `faction.*`, `system.catchup_skipped`, bounty efekty (krok 2 v bounty docu) | simulovaný deň `d` |
| host handlery mimo denného kroku: `registerStation`, `commitDelivery` (vrátane `result.notable`), `bountyReport` (stav pending) | `station.registered`, `market.*`, `bounty.captured` (pending) | `economy_last_day` |

Toto je vedomá odchýlka od „iba v dennom kroku“: commit doručenia a registrácia stanice sa dejú medzi dňami a bounty doc 3.4 chce záznam „pending“ hneď. Determinizmus to neohrozuje, lebo denník nič nespätne neovplyvňuje.

### 4.2 Register typov `mod/configs/sb2_event_types.config`

```json
{
  "schema_version": 1,
  "types": {
    "faction.blockade_start": { "severity": 3, "params": { "faction": "faction", "station": "station", "until": "day", "fev": "ref" },
                                "subjects": ["station", "faction"], "mirror": true },
    "market.player_pressure":  { "severity": 2, "params": { "station": "station", "item": "item", "pct": "percent", "player": "player", "dir": "enum:buy|sell" },
                                "subjects": ["station", "player"], "mirror": true }
  }
}
```

Druhy parametrov: `faction`, `station`, `system`, `item`, `player`, `number`, `percent`, `day`, `ref` (id iného systému, nevykresľuje sa), `enum:a|b`, `key` (i18n kľúč, napr. dôvod ceny). Druh určuje validáciu pri zápise aj spôsob vykreslenia. Extension mody pridávajú typy JSON patchom (`add` do `types`) s vlastným prefixom domény; vlastné i18n kľúče dodajú v jazykových balíkoch.

### 4.3 Zmeny v existujúcich moduloch (aditívne)

| Modul | Zmena |
|---|---|
| `sb2_economy_day` | `ctx.event_sink` (voliteľná funkcia, rovnaký vzor ako `ctx.faction_events`); volanie po každom dni s `{ day, actions, new_faction_events, ended_faction_events, convoys }`; bez sinku sa správa ako dnes |
| `sb2_faction_rules` | `dayTick` vracia akcie **každého** dňa slučky do sinku (dnes `result.actions` drží iba posledný deň); bez zmeny pravidiel |
| `sb2_faction_state` | nič; denník číta nové `events` podľa `next_event_seq` a ukončené podľa `ended_by`/`expires_day == d` |
| `sb2_trade_flow` | `scheduleDay` vráti aj zoznam oneskorených konvojov (už sa počíta, iba sa vráti) |
| `sb2_host_protocol`, agent stanice | `commitDelivery` `result.notable` (voliteľné pole, max 4 položky `{ kind, item, pct, reason?, player?, dir? }`) |
| `sb2_host_core` | vlastní denník, volá `append` v handleroch, flush spolu s ostatným stavom |
| `sb2_mirror` | kľúče `l/<n>` a `lm` (sekcia 6) |

---

## 5. Úložisko a retencia

### 5.1 Kľúče v mod storage

`sb2/universe/sb2_event_log` (manifest), `sb2/universe/sb2_event_log__seg_<k>`, `sb2/universe/sb2_event_log__chr_<k>`. Fallback S-B (player property hostiteľa) používa rovnaké kľúče, ale s polovičnými stropmi (sekcia 5.4).

Zápis: pri `append` sa mení iba **otvorený segment** a manifest. Flush ide spolu s denným flushom hosta (`Host:flush`), denník má vlastný dirty príznak `dirty.log`. Uzavreté segmenty sa už nikdy neprepisujú, iba mažú. Denný zápis denníka je teda ≤ 1 segment (~11 KB) + manifest (~8 KB).

### 5.2 Hot ring

- Segmenty po `segment_events = 50` záznamoch, najviac `hot_segments = 20` (1000 záznamov).
- Pri otvorení 21. segmentu sa najstarší zmaže (najprv kompakcia 5.3).
- Odhad: 10–25 udalostí za deň pri ~60 staniciach a 5 frakciách → 1000 záznamov pokryje 40–100 ekonomických dní, teda 20–50 hodín hrania (deň = 30 min).

### 5.3 Kompakcia a chronicle tier

Pri mazaní najstaršieho segmentu:
1. Záznamy s `s = 3` sa presunú do chronicle tieru.
2. Záznamy, na ktoré odkazuje `c` niektorého záznamu s `s = 3` (aj nepriamo, do hĺbky 3), sa presunú tiež (povýšenie, `stats.promoted`).
3. Ostatné sa zahodia (`stats.compacted`). Odkaz `c` na zahodený záznam ostane; čítacie API ho vráti ako „mimo záznamu“.
4. Chronicle tier má strop `chronicle_max = 400` záznamov; nad ním sa mažú najstaršie (kronika je dlhodobá, ale nie nekonečná).
5. `cause_index` sa prečistí od `n` mimo hot ringu.

### 5.0 Implementácia: vlastné úložisko (rozhodnutie autora, bod 1 v sekcii 11)

- **Voľba**: samostatný zdroj assetov `mod_history/` (mod `starbound-2.0-history`, v `mods/` ako `sb2_history`) s jediným skriptom `sb2_history_store.lua`. Engine počíta mod storage podľa modu *priameho volajúceho* `root.*ModStorage` (`prototypes/results/q1d_osb_api.md`), preto volania z closures v tomto súbore majú vlastný limit 4 MiB a vlastný súbor `storage/modstorage/<mod>.json`; stanice hlavného modu si nechávajú celé 4 MiB. Nič vo forku sa nemení.
- **Overenie za behu, nie viera**: universe host pri štarte zapíše probe kľúč cez closure v `sb2_history_store` a skontroluje, či ho vidí closure z hlavného modu (`engineMainKeys` v `sb2_universe_host.lua`). Ak áno (engine nepočíta podľa modu), alebo mod `sb2_history` nie je nainštalovaný, denník ide **do hlavného storage** v kľúčoch `sb2/universe/sb2_event_log*` s malým stropom (`shared` v `sb2_event_log.config`: 256 KiB, 20 hot segmentov, kronika 48 KiB) a ustupuje pri soft limite (sekcia 5.4). Dôvod sa píše do logu (`event log storage: OWN ...` alebo `... using the main mod storage ...`), KI-017.
- **Čísla pre vlastné úložisko** (`own` v configu): hot ring 100 segmentov × 50 záznamov (5000 záznamov, ~125–250 B na záznam, ≈ 0,6–1,2 MiB), dlhodobá vrstva (kronika) 100 záznamov v segmente a strop 2 MiB (≈ 10 000+ záznamov, bez počtového stropu), celkový strop denníka `log_max_bytes` 3 MiB, soft limit backendu 3,5 MiB, 0,5–1 MiB rezerva do tvrdého limitu 4 MiB. Manifest ≤ ~45 KiB (cause_index 256 položiek, pins 1024, zoznamy segmentov). Zápis za deň: otvorený segment (~10 KiB) + manifest.
- Hráčsky skript (vanilla S-B): denník je vypnutý jedným info riadkom `[SB2] event log: disabled in the player-script (S-B) host ...`, ekonomika nie je dotknutá.
- Boss reporty (`docs/bosses.md` 11.4): encounter pošle hráčovi `sb2.host.bossReport`; player host (`sb2_economy_host`) ho dá do outboxu (`sb2_boss_report`, retry, dedupe) a preposlať `sb2.universe.bossReport { report, system = celestial.currentSystem().location }`; server dedupuje podľa `report_id` (posledných 64 v manifeste, prežije reštart), prijme iba typ `boss.defeated` (s=2, `p` = boss, context, level, players + `system` z `system_<x>_<y>_<z>` alebo `?`, `sub` = `sys:` + `pl:` max 4) a odpovie `{ ok, accepted, duplicate?, n? }`. Vypnutý denník = `accepted = false` (hráč report zahodí, ostáva vo world property). V S-B hosta hráča sa report odmietne (`no_event_log`).
- Smrti všetkých bossov (hook `entityDeath`, F12, `docs/bosses.md` 12): world skript `sb2_world_deaths` pošle `sb2.universe.bossDeath`; universe host overí typ v `sb2_boss_registry.config`, zloží report a zapíše ho tou istou cestou (`boss.defeated`, `boss` = id mena, `context` = src summon/mission/quest/fu/other, dedupe `report_id = death:<unique id>` alebo `death:<svet>:<entita>:<typ>:<čas>`). Naše summony (`uniqueId` `sb2_boss_*`) world skript preskočí, hlási ich encounter.
- Reset je správa `sb2.universe.eventLogReset { uuids }` (iba admin, rovnaké overenie ako migrácia). Kľúče sa **premenujú** na `sb2_event_log_bak_<deň>...` (kopia by pri veľkom denníku mohla prekročiť strop); drží sa jedna záloha.
- Odchýlky od návrhu: parametre sú iba vykresliteľné (druh `ref` sa nepoužíva, id eventu frakcie `fev` sa drží v `cause_index` ako `fev:<id>`); `until` je `until_day`, `from`/`to` pri nedostatku dní sú `from_day`/`to_day`; smer tlaku hráča je znamienko `pct`; neznáme meno hráča je `?`; druhy `lang:<prefix>` (hodnota sa vykreslí cez `<prefix>.<hodnota>`) a `text`. Poradie `%s` vo vete `event.<t>` je poradie kľúčov `p` zoradených abecedne (`sb2_event_log.formatArgs`).

### 5.4 Bajtový rozpočet (4 MiB mod storage)

| Spotrebiteľ | Rozpočet | Zdroj čísla |
|---|---|---|
| Market stavy staníc (`sb2/station/<id>`) | ≤ 3,0 MiB | ~51 KB pri 124 itemoch (`docs/commodities.md`), ~60 staníc; soft limit 3 MiB v `sb2_host.config` |
| Universe (`sb2_economy_global` + sekcie) | ≤ 384 KiB | odhad, treba zmerať (test plan) |
| `sb2_faction_state` | ≤ 64 KiB | odhad |
| `sb2_bounty_state` | ≤ 64 KiB | `state_max_bytes` v bounty docu |
| **Event Log spolu** | **≤ 256 KiB** (`log_max_bytes = 262144`) | tento doc |
| z toho hot ring | ≤ 200 KiB (20 × ~10 KB) | ~200 B na záznam |
| z toho chronicle | ≤ 48 KiB (400 × ~120–200 B) | |
| z toho manifest + `cause_index` | ≤ 8 KiB | |
| Rezerva (mirror info, markery, budúce 02/18) | ~250 KiB | |

Pravidlá:
- Veľkosť sa sleduje inkrementálne (`bytes` v manifeste, `sb2_storage.estimateJsonSize` iba pre nový záznam a pri uzavretí segmentu), nie prepočtom celého denníka.
- Ak `bytes` presiahne `log_max_bytes`, kompakcia beží hneď (aj pred 20. segmentom).
- **Denník ustupuje ako prvý**: keď celkový odhad mod storage prekročí `mod_storage_soft_limit_bytes`, denník zníži `hot_segments` na polovicu a skompaktuje sa, warn do logu. Ekonomika nikdy nesmie zlyhať na 4 MiB kvôli denníku.
- S-B fallback (player property): `log_max_bytes = 128 KiB`, `hot_segments = 10`.

### 5.5 Veľký mod storage (engine F34): jedno úložisko, presun, orezávanie

**Detekcia.** `limit = root.modStorageLimit and root.modStorageLimit() or 4 MiB` (`sb2_storage.modStorageLimit`). „Veľký“ = API existuje a `limit >= main.min_storage_bytes` (16 MiB, `sb2_event_log.config`). Bez toho platí všetko z 5.0 až 5.4 (delenie `own` / `shared`).

**Veľký režim (`main`).** Denník je v hlavnom mod storage pod pôvodnými kľúčmi: hot ring 200 segmentov po 50 záznamov, kronika po 100, strop `log_max_bytes` 8 MiB (najviac polovica limitu), kronika 6 MiB. Kľúče ostávajú stredne veľké (~10 až 20 KB), takže zápis stojí iba vlastný kľúč. Prvý prístup (parsovanie celého súboru) prebehne pri štarte servera. `flush()` sa pri stave nad 4 MiB preskakuje (`flushModStorage` by serializoval všetko na vlákne servera), engine zapíše atomicky sám do ~2 s; jediný vynútený zápis je po presune. Známa cena: filtrovaný dopyt bez zhôd musí prejsť aj celú kroniku (iba pri otvorenom paneli).

**Jednorazový presun** (`sb2_history_storage`, pri štarte universe hosta):

1. Záznam `sb2/universe/history_migration` (`schema_version`, `state` = `copying` | `done`).
2. Kontrola miesta (využitie + 2 × denník <= 90 % limitu).
3. Ak záznam ešte nie je: prípadný starý zdieľaný denník v hlavnom storage sa odloží do `history_stale__*`.
4. `state = copying`, záloha všetkých kľúčov zdroja do `history_backup__*`.
5. Kópia 1:1 pod pôvodné kľúče (manifest posledný), každý zápis overený spätným čítaním s odtlačkom.
6. `state = done`, jeden vynútený zápis na disk, riadok v logu `[SB2] event log: moved ...`.

**Bezpečnosť.** Kľúče denníka v zdroji (`sb2_history`) sa nikdy neprepisujú ani nemažú (zapíše sa iba dočasný probe kľúč) a zdroj platí, kým záznam nie je `done`. Engine zapisuje vždy celý snímok súboru cez `.new` a premenovanie, takže na disku je po páde konzistentný prefix zápisov: `done` tam nemôže byť bez kópií. Opakovanie po páde prepíše tie isté kľúče (žiadne duplicity, nič sa nestratí). Zlyhanie presunu = hlasný error a v tejto session sa použije staré úložisko.

**Staré dáta po presune.** `storage/modstorage/starbound-2%2E0%2D...history.json` sa už neotvára ani nemaže; je to zmrazená záloha pre ručný návrat. Mod `sb2_history` ostáva v balíku (potrebný na presun u ostatných); vyhodiť sa dá až v neskoršom vydaní. Zálohy `history_backup__*` a `history_stale__*` sa tiež nemažú automaticky.

**Návrat nie je podporovaný.** Po `done` na engine bez API alebo s limitom pod 16 MiB sa denník iba vypne (nič neprepíše, ekonomika beží). Staršia verzia modu alebo upstream engine (4 MiB na mod) môže s presunutým denníkom naraziť na limit; pred návratom treba obnoviť zálohu celého priečinka `storage`.

**Orezávanie.** Keď využitie prekročí 90 % limitu (`trim_above`), pred zápisom denníka sa zahodia najstaršie záznamy (najprv kronika, potom kompakcia hot ringu, ostanú aspoň 2 segmenty) tak, aby sa kleslo na 85 %. Do Denníka pribudne `system.history_trimmed` (najviac raz za deň), do logu warn.

**Zobrazenie.** `/sb2 status` ukazuje využitie voči skutočnému limitu, pätička Denníka „Úložisko: X z Y MB (Z %)“.

---

## 6. Read API a co-op

### 6.1 API (čistý modul, `stable API`)

| Funkcia | Výstup | Cena |
|---|---|---|
| `query(log, filter)` | záznamy od najnovšieho; `filter = { before_n?, limit ≤ 100, types?, subject?, min_severity?, day_from?, day_to?, tier = "hot"/"all" }` | O(N) nad hot ringom (≤ 1400), iba pri otvorení panelu |
| `get(log, n)` | záznam alebo `nil` + `reason = "compacted"/"unknown"` | O(log segmentov) |
| `causes(log, n, depth ≤ 8)` | strom príčin (kronika 23) | O(depth × 3) |
| `consequences(log, n, depth ≤ 4)` | záznamy, ktoré odkazujú na `n` | O(N) sken, iba UI |
| `stats(log)` | počty, rozsah dní, `dropped_*`, stav (`ok`/`disabled`) | O(1) |
| `latestFor(log, subject)` | posledná udalosť subjektu (dôvod v termináli „blokáda od dňa 147“) | O(1) cez `cause_index` / O(N) |

Iné moduly z denníka **nečítajú pre rozhodnutia**. Contract Board (02) a Siege (18) berú stav z `faction_state` a vlastných stavov; do denníka iba píšu a v UI naň odkazujú cez `n`.

Správy: `sb2.universe.eventLog { filter }` → `{ ok, events, next_before_n, log_uid }` (server), `sb2.host.eventLog` (player host → universe alebo zrkadlo). Odpoveď je obmedzená na 100 záznamov a < 32 KB.

**Implementácia (v0.5):** `sb2.universe.eventLog { since?, before?, limit ≤ 100, prefix? }` → `{ ok = true, disabled, total, records = [ {n,d,t,s,p,c,sub} ... ], log_uid, last, compacted }` (`compacted` = true, ak denník niekedy skompaktoval alebo zahodil záznamy, takže staršia história môže chýbať; číta ho Prehľad bossov v `docs/terminal-ui.md`) od najnovšieho, kde `since` je **vrátane** (`n >= since`) a `before` **vylučuje** (`n < before`); jeden záznam: `{ since = n, before = n + 1, limit = 1 }`, strana: `{ before = najstarsie_n, limit }`. Číta hot ring a potom kroniku. `total` = počet čitateľných záznamov. Chyba: `{ ok = false, error = "event.error.bad_request" | "event.error.unavailable" | "event.error.not_admin" }`. Vypnutý denník: `{ ok = true, disabled = true, total = 0, records = {} }`.

### 6.2 Zrkadlenie (F4, `sb2_mirror`)

- Kľúče `l/<n>` iba pre **posledných `mirror_tail = 40`** záznamov s `mirror: true` v registri + `lm = { first, last, uid, disabled? }`.
- Starší záznam vypadne z tailu cez `del`; staršie strany si panel vyžiada request cestou (6.1).
- Záznam je nemenný, takže sa pošle raz (podpis kľúča sa nemení) a delta je iba nové `set` + staré `del`.
- Veľkosť: bežný deň ~20 × 200 B ≈ 4 KB; najhorší prípad celý tail 40 × ~250 B ≈ 10 KB, hlboko pod `mirror_max_bytes` 56 000. Full snapshot pridá ≤ 10 KB.
- Vysielanie: s denným krokom (už dnes okamžite) a s throttlom 10 s pri zápise mimo dňa (rovnaké pravidlo ako commit doručenia).

---

## 7. Lokalizácia

- Záznam drží typ + parametre, nikdy text. Kľúč vety `event.<t>` je vo všetkých troch balíkoch (`en`, `sk`, `cs`); test kontroluje, že každý typ z registra má kľúč vo všetkých balíkoch.
- Dosadenie podľa druhu parametra (na klientovi, `sb2_event_view`, nie v uložených dátach):

| Druh | Vykreslenie |
|---|---|
| `faction` | `faction.name.<id>` |
| `station` | meno z `known_stations` / zrkadla, inak id |
| `item` | `root.itemConfig(item).config.shortdescription` (FU názov, s českým companion modom česky), inak id |
| `percent` | `+30 %` podľa jazyka |
| `day` | „deň 154“ + relatívne („o 3 dni“) |
| `key` | `sb2_i18n.t(hodnota)` (napr. dôvod ceny `reason.blockade`) |
| `player` | meno uložené pri zápise (hráč mohol odísť) |

- Chýbajúci kľúč: `sb2_i18n` fallback na `en`, potom `event.unknown` („{type}“) s warn raz za typ. Nikdy prázdny riadok.

---

## 8. Zlyhania a pravidlá crash vs. degradácia

Základné pravidlo: denník je **nepodstatný pre správnosť hry**, preto jeho chyba **nesmie zastaviť ekonomiku** (degradácia s hlasnou chybou). Chyba v ekonomike sa ale **nesmie skryť** za denník (crash-loud ostáva, ako dnes v `sb2_host_core._fail`).

| Prípad | Správanie | Trieda |
|---|---|---|
| Manifest chýba, iné kľúče denníka existujú | denník `disabled` pre session, error v logu, nič sa nezapisuje ani nemaže; ekonomika beží | P1 |
| Manifest neznámej `schema_version` (novšia verzia modu) | `disabled`, error „event log written by newer mod version“, nič sa neprepíše | P1 |
| Segment nesedí s `sum` alebo chýba | iba ten segment sa označí `damaged`, čítanie ho preskočí s poznámkou v UI; ostatné bežia; nový zápis pokračuje | P2 |
| Draft s neznámym typom alebo zlým parametrom | v testoch `error` (chyba emittera); v hre záznam sa zahodí, `stats.dropped_invalid++`, error raz za typ; denný krok pokračuje | P1 |
| Výnimka v `append` / sinku počas `universeDay` | `pcall` okolo sinku, výnimka vypne denník na session (`disabled`), error; deň sa dokončí a uloží | P1 |
| Denný strop `max_events_per_day = 64` | ďalšie udalosti `s < 3` sa zahodia a na konci dňa vznikne jeden `system.events_truncated` s počtami; `s = 3` sa zapíšu vždy | – |
| Celý mod storage súbor poškodený | rieši marker `sb2_storage` (P0 pre celú ekonomiku), denník nemá vlastnú logiku | P0 |
| Admin „Reset event log“ (terminál, admin) | kľúče denníka sa skopírujú do `sb2_event_log_bak_<deň>` a nový denník začne s novým `log_uid`; jediná cesta z `disabled` | – |

`disabled` stav je viditeľný: terminál a panel ukážu riadok „Denník udalostí je vypnutý, pozri log“ (kľúč `event.log_disabled`), `lm.disabled = true` v zrkadle. Nič sa nestratí potichu.

### 8.1 Determinizmus a catch-up

- Rovnaký universe stav + rovnaké vstupy = rovnaké záznamy v rovnakom poradí (poradie emitterov v dni je pevné: trade flow, bounty efekty, FIS akcie podľa `sortedKeys(factions)`, hook).
- Catch-up po neaktivite: záznamy pre každý simulovaný deň, plus jeden `system.catchup_skipped` pre preskočené okno. Denný strop platí per deň.
- `clock_backwards` / `already_done`: nič sa nezapíše.

### 8.2 Migrácia

- Manifest a segmenty majú `schema_version`, migrácie cez `sb2_migrations` s backupom ako ostatné stavy.
- Zmena tvaru parametrov typu = nový typ (`faction.blockade_start2`) alebo spätne kompatibilný parameter. Staré záznamy sa nikdy neprepisujú.
- Keďže denník nie je zdroj pravdy, nemigrovateľný starý denník smie skončiť ako backup + nový denník (nový `log_uid`), s hlasnou správou. Ekonomický stav sa týmto nikdy nedotkne.

### 8.3 Identita

`log_uid` = `<uid vesmíru>_e<epocha denníka>`. Odkaz zvonka (bounty `cause_id`, kontrakt 02) ukladá `{ log_uid, n }`; pri inom `log_uid` UI povie „udalosť z predošlého denníka“.

---

## 9. Výkon

| Operácia | Frekvencia | Cena |
|---|---|---|
| `append` | ≤ 64 / deň + príležitostne pri commite | validácia podľa registra + `estimateJsonSize` záznamu (~200 B): desiatky µs |
| Emittery v `universeDay` | raz za deň | O(akcie + nové faction eventy + oneskorené konvoje), väčšinou < 20 položiek |
| Shortage detekcia | pri commite doručenia | O(kategórie stanice) porovnanie s `shortage_flags` |
| Kompakcia | raz za ~50 záznamov | O(50 + chronicle) |
| Flush | s denným flushom hosta | 1 segment + manifest (~20 KB) |
| `query` | otvorenie panelu | O(≤ 1400), mimo ticku entity |
| Mirror | s denným krokom / throttle | O(tail = 40) |

Žiadny per-frame kód. Celý denný príspevok denníka je odhadom < 0,2 ms.

---

## 10. Rozsah verzií

| Verzia | Obsah |
|---|---|
| **v0.5** | modul `sb2_event_log` (čistý), register typov, hot ring + chronicle tier, typy zo sekcie 2.1 (bez `convoy.lost`), `result.notable` z agenta, read API, správy `sb2.universe.eventLog`, mirror tail, záložka „Udalosti“ v termináli (zoznam, filter podľa stanice/frakcie, klik na príčinu), bounty typy |
| v0.5 (features nad tým) | 23 Sector Chronicle (strom príčin, export), 02 `contract.*`, 18 `siege.*` |
| v1.0 | `convoy.lost` (06), Regional Heat typy (07), verejný hook pre extension mody (`sb2_event_log.registerEmitter`) v `docs/MODDING.md`, filtre podľa regiónu na mape (F5) |
| v2.0+ | inter-faction memory číta chronicle tier ako vstup pamäte frakcie (prvýkrát by denník bol vstupom, vyžaduje revíziu sekcie 8), agendy frakcií v kronike |

---

## 11. Otvorené otázky pre autora

**Rozhodnutia autora (2026-12-13):**

| # | Otázka | Rozhodnutie |
|---|---|---|
| 1 | Rozpočet | denník dostane **vlastné úložisko 4 MiB**, oddelené od staníc (stanice si nechajú celé 4 MiB); rozpočet denníka v sekcii 5 sa preto zväčší (hot ring aj dlhodobá vrstva), presné čísla pri implementácii. Spôsob: samostatný zdroj assetov `starbound-2.0-history` (mod storage sa počíta podľa modu priameho volajúceho, `q1d_osb_api.md`) alebo konfigurovateľný limit vo forku; voľba pri implementácii |
| 2 | Meno hráča pri tlaku hráča | áno, merchant hook pošle meno hráča spolu s obchodom |
| 3 | Prahy (šok 25 %, tlak 10 %, nedostatok < 0.35, koniec > 0.5) | áno, ostávajú |
| 4 | Kronika navždy a export | áno: dlhodobá vrstva bez pevného stropu v rámci vlastného úložiska + export cez fork (nový riadok F9 v `docs/engine-fork.md`) |
| 5 | Konvoje v denníku | áno, denný súhrn konvojov s nízkou závažnosťou, v UI predvolene skrytý filtrom (zobraziteľný jedným prepínačom, nerušivý) |
| 6 | Reset a skrytie | reset iba admin (so zálohou); skrytie per hráč: prepínač v záložke Denník terminálu `sb2_market` (neskôr aj v PDA Trade Ledger), uložený u hráča, nemení nič ostatným v co-ope |

Pôvodné znenie otázok:

1. **Rozpočet 256 KiB**: stačí, alebo chceš dlhšiu pamäť (512 KiB = ~100 h hrania) na úkor rezervy pre stanice? Odporúčanie: 256 KiB, zmerať po 10 h hry.
2. **Meno hráča v `market.player_pressure`** (rozhodnuté, KI-018): meno sa posiela. Obchod volá `sb2_market_state.applyTransaction(state, item, volume, is_sell, cfg, player_name)`; do `item.pressure_player` sa zapíše hráč s najväčším hrubým objemom (kúpa + predaj) za herný deň, pri rovnosti ostáva doterajší vodca, v UI iba meno (nie uuid), max 8 mien na položku. Denný krok atribúciu nuluje a meno prenesie `result.notable`. Merchant okno nákupy samo nehlási, preto je živým zdrojom až transakčný protokol terminálu (`docs/m4-decision-options.md`); bez mena ostáva `?`.
3. **Prahy udalostí** (`price_shock_pct` 25 %, `player_pressure_pct` 10 %, shortage < 0,35 / koniec > 0,5): sú to rozumné štartovacie čísla, alebo chceš denník hustejší/redší?
4. **Kronika bez hot ringu**: majú `s = 3` záznamy a ich povýšené príčiny žiť až 400 záznamov dozadu, alebo chceš kroniku „navždy“ s exportom do súboru (export do textu je v 23, ale `io` v engine nie je; muselo by to ísť cez fork alebo clipboard)?
5. **`trade.day_summary`**: logovať denný súhrn konvojov, alebo konvoje do denníka vôbec nedávať a nechať ich v záložke Konvoje?
6. **Reset denníka** iba adminom (host), alebo môže každý hráč v co-ope vypnúť zobrazenie bez resetu?

---

## 12. Test plan

### 12.1 Unit testy (`mod/tests/sb2_event_log_test.lua`, Lua 5.1/5.3/5.4)

1. `append` validuje typ a parametre podľa registra; neznámy typ v testovom režime vyhodí chybu, v hernom režime zvýši `dropped_invalid`.
2. `n` je monotónne aj po kompakcii a reštarte (load/save cez memory backend).
3. Segmentácia: 51. záznam otvorí nový segment; zapisuje sa iba otvorený segment + manifest (počítadlo zápisov backendu).
4. Kompakcia: `s = 3` a ich príčiny do hĺbky 3 prežijú, ostatné zmiznú; `get` vráti `compacted`.
5. Bajtový strop: syntetických 5000 záznamov nikdy neprekročí `log_max_bytes`; zníženie pri soft limite mod storage.
6. Denný strop: 100 draftov v jeden deň → 64 + jeden `system.events_truncated`, všetky `s = 3` zapísané.
7. Reťaz príčin: scenár player_pressure → shortage → aggression_raised → blockade_start → war_declared; `causes(war)` vráti celú reťaz.
8. Determinizmus: dva behy `universeDay` s rovnakým seedom dajú identické segmenty (kanonická serializácia).
9. Catch-up: 10 preskočených dní → `system.catchup_skipped` + záznamy iba pre simulované dni.
10. Poškodenie: zlý `sum` segmentu → `damaged`, zvyšok čitateľný; neznáma `schema_version` manifestu → `disabled`, backend nedostal žiadny zápis.
11. Výnimka v sinku počas `universeDay` → deň sa dokončí, ekonomický stav je rovnaký ako bez denníka, denník `disabled`.
12. i18n: každý typ v registri má `event.<t>` v `en`, `sk`, `cs`.
13. Mirror: tail 40, delta obsahuje iba nové `set` a staré `del`, veľkosť < `mirror_max_bytes`; `lm.disabled` pri vypnutom denníku.

### 12.2 In-game (fork build, `docs/local-testing.md`)

1. Seed demo, počkať 2 ekonomické dni: záložka Udalosti ukáže `station.registered` a FIS udalosti s menami frakcií v zvolenom jazyku (prepnúť en/sk/cs).
2. Vykúpiť potraviny na stanici, počkať deň: `market.player_pressure` a pri dosiahnutí prahu `market.shortage` s odkazom na príčinu; klik na príčinu skočí na záznam.
3. Vynútiť blokádu (admin/seed): `faction.blockade_start` s príčinou `faction.aggression_raised`; po expirácii `faction.blockade_end`.
4. Reštart hry: denník sa načíta, `n` pokračuje, žiadny duplicitný záznam za ten istý deň.
5. Co-op (2 klienti na forku): druhý hráč vidí nové udalosti do ~10 s po dni; staršie strany cez request cestu.
6. Ručne poškodiť jeden segment v `storage/modstorage/<mod>.json` (pri zavretej hre): hra beží, terminál ukáže poškodený úsek, ekonomika pokračuje; `log` obsahuje jasnú chybu.
7. Po 10 h hry zapísať z `python3 tools/local_dev.py results`: veľkosť denníka, počet záznamov za deň, `dropped_*`, max trvanie denného kroku (musí ostať < 1 ms navyše).

---

## 13. Stav

- **Fáza**: v0.5 implementované (modul, emittery, mirror, správy), čaká in-game test
- **Cieľová release**: v0.5 (pred bounty 25, kronikou 23, kontraktmi 02 a obliehaním 18)
- **Závislosti**: universe host (F2), mod storage backend (S-D, S-B fallback), `sb2_mirror` (F4), `sb2_i18n`, `sb2_economy_day` sink, `result.notable` v protokole agenta
