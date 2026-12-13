# Co-op zrkadlenie stavu (F4, `universe.broadcast`)

Stav: implementované vo vetve `claude/coop-mirror` (2026-12-13), v hre neoverené. Nadväzuje na `docs/m4-decision-options.md` 2.6 (universe host na serveri, S-D) a `docs/engine-fork.md` F4.

## Cieľ a hranice

- Co-op (2-8 kamarátov, jeden hostiteľ, eventual consistency): klienti dostanú frakčný stav a prehľad staníc od servera bez dotazu na každé otvorenie panelu.
- Zrkadlo je **iba čítacia cache na klientovi**. Zdroj pravdy ostáva universe host na serveri (mod storage). Klient nič nezapisuje do storage servera ani do vlastného mod storage.
- Vanilla klient a engine bez F4: nič sa nemení, panel ide request cestou (`sb2.host.getFactions` -> `sb2.universe.getFactions`).
- Mimo rozsahu: ceny konkrétnych komodít zo stanice (stav stanice je v agentovi na svete stanice; zrkadlí sa iba súhrn `category_snapshot` z doručení), PvP, 24/7 servery.

## Model

Plochá mapa `kľúč -> hodnota`, zostavená z universe + faction stavu (`sb2_mirror.collect`):

| Kľúč | Hodnota |
|---|---|
| `m` | `{ d = ekonomický deň, fd = deň frakcií, u = uid vesmíru, dropped? }` |
| `f/<frakcia>` | záznam frakcie (agresia, vojna, plán, ...) |
| `e/<id>` | iba aktívne eventy (blokády), expirované zmiznú cez `del` |
| `i/<stanica>` | riadok vplyvu stanice |
| `s/<stanica>` | `{ c = world_coords, d = snapshot_day, p = { kategória = priemer supply/demand (3 des.) } }` |
| `c/<konvoj>` | `{ s = zdroj, d = cieľ, f = frakcia, c = kategória, a = deň odchodu, r = deň príchodu, m = sila, b = blokáda? }` (M7, bez `items`; stav odvodí klient z `m.d`) |

Server drží podpis (kanonická serializácia) každého kľúča; `publish` pošle iba zmenené kľúče (`set`) a zmazané (`del`).

## Správy (prefix `sb2.mirror.`, JSON, bez odpovede)

Spoločné polia: `v` (schema, 1), `epoch` (id session servera, `e<čas štartu>`), `seq` (celé číslo).

| Správa | Pole | Poznámka |
|---|---|---|
| `sb2.mirror.full` | `kind="full"`, `day`, `part`, `parts`, `more`, `set`, `truncated?` | cez `sendToClient`; `seq` = seq servera v čase snapshotu (rovnaké vo všetkých častiach) |
| `sb2.mirror.delta` | `kind="delta"`, `day`, `part`, `parts`, `more`, `set?`, `del?` | cez `broadcast`; každá časť má vlastné `seq` (+1) |
| `sb2.mirror.reset` | `reason`, `parts?` | marker „potrebný resync“, spotrebuje jedno `seq` |
| `sb2.universe.mirrorResync` (klient -> server) | `{ client_id, reason, seq, epoch }` | odpoveď `{ ok, seq, parts }` alebo `{ ok=false, reason }`; server pošle `full` cez `sendToClient` |
| `sb2.host.mirror` (panel -> player host) | `{ station_id? }` | `{ ok, source="mirror", seq, day, state, stations, station? }` alebo `{ ok=false, reason }` |

`sb2.universe.status` navyše vracia `mirror = { version, epoch, seq }`, keď server zrkadlo má (klient podľa toho spustí sledovanie).

## Veľkosť

Limit `mirror_max_bytes` (56000, config `sb2_host.config`, validované <= 65536 = `broadcastMaxBytes` enginu). Odhad veľkosti cez `sb2_storage.estimateJsonSize` + rezerva na hlavičku.

- Delta/full sa delí na časti pod limit.
- Delta presahujúci `mirror_max_delta_parts` (8) sa nahradí `reset` markerom + warn v logu; klienti si vyžiadajú full.
- Full presahujúci `mirror_max_full_parts` (32): odošle sa orezaný, posledná časť `truncated=true`, error v logu; panel pre takéto zrkadlo používa request cestu.
- Jedna položka väčšia než limit: nezrkadlí sa, error v logu (raz na kľúč), `m.dropped > 0` -> klient považuje zrkadlo za neúplné (request cesta).
- `broadcast` vrátil 0 pri pripojených OSB klientoch: error v logu + `reset("broadcast_rejected")`.

## Poradie a medzery

Klient: `full` nahrádza stav atómovo po poslednej časti; `delta` so `seq <= seq` ignoruje, `seq+1` aplikuje, väčšie = diera -> `stale` + resync. Delta pred prvým snapshotom (alebo počas skladania) sa drží v buffri (max 64) a prehrá sa po snapshote. Iný `epoch` (reštart servera) = resync. Viacčasťový delta je počas aplikácie `partial` (panel dostane `reason="partial"` a ide request cestou). Resync request: backoff `mirror_resync_cooldown_seconds * 2^n` (max x8); server tlmí opakované žiadosti per klient (`mirror_server_resync_cooldown_seconds`). Ak do `mirror_initial_wait_seconds` po vstupe do standby nepríde snapshot, klient si ho vypýta sám.

## Kedy server vysiela

- po dennom kroku okamžite (deň sa zmenil),
- po `register` novej stanice a po commite doručenia (zmena `category_snapshot`) s throttlom `mirror_throttle_seconds` (10 s, vedúca hrana: prvá zmena po pokoji ide hneď),
- `update()` bez zmeny = jedno odčítanie a porovnanie; prestavba entries je O(stanice) raz za throttle (cold path),
- `acceptConnection`: klient s `clientSupportsBroadcast` dostane `full` (vanilla klient nič, zalogované),
- po migrácii/štarte hosta dostanú `full` už pripojení klienti.

## Obmedzenia co-opu

- Iba OpenStarbound klienti s protokolom >= 18; vanilla klient ide request cestou (`sb2.universe.*`).
- Eventual consistency: panel môže zaostávať o throttle okno; tlačidlo Refresh číta aktuálne zrkadlo (nie server).
- Zrkadlo neobsahuje ceny komodít konkrétnej stanice; breakdown terminálu ide ďalej cez entity message objektu.
- Broadcasty počas warpu sa v engine radia (max 256, najstaršie sa zahodí s chybou): diera sa zachytí cez `seq` a vyrieši resyncom.
- Trust-based: `client_id` v resync requeste sa overí iba proti pripojeným klientom.

## Testy

`mod/tests/sb2_mirror_test.lua` (snapshot/delta, delenie, seq/diera/resync, epoch, verzia, reset, truncated, oversize, integrácia s `sb2_universe_host` a fake sieťou).
