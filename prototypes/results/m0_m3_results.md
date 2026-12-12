> **Poznámka k 1. behu (2026-12-12):** testy Q1/Q2 bežali v skripte okna (klient). Klient posiela `world.setProperty` na server asynchrónne, takže okamžité čítanie vrátilo nil a size sweep aj chunk round-trip vyšli FAIL bez výpovednej hodnoty. Platné z tohto behu: **scope je per-world** (krok 4 prečítal `world_A_value`), `io` je zablokované, zápis assetov nie je. Krok [7] prebehol 8 s po [6], save sa nenačítal znova, takže test reloadu neplatí. Testy odteraz bežia na serveri objektu (`sb2_test_terminal_server.lua`); Q3 a M3 neprebehli.

# Výsledky in-game testov M0/M3

Vygenerované `python tools/local_dev.py results` (2026-12-12T18:10:48). Neupravovať ručne, spusti znova.

Zdroje (od najstaršieho): `C:\Program Files (x86)\Steam\steamapps\common\Starbound\storage\starbound.log.5` (142 SB2 riadkov), `C:\Program Files (x86)\Steam\steamapps\common\Starbound\storage\starbound.log.4` (112 SB2 riadkov), `C:\Program Files (x86)\Steam\steamapps\common\Starbound\storage\starbound.log.3` (0 SB2 riadkov), `C:\Program Files (x86)\Steam\steamapps\common\Starbound\storage\starbound.log.2` (4 SB2 riadkov), `C:\Program Files (x86)\Steam\steamapps\common\Starbound\storage\starbound.log.1` (16 SB2 riadkov), `C:\Program Files (x86)\Steam\steamapps\common\Starbound\storage\starbound.log` (125 SB2 riadkov)

Súhrn: **PASS 10**, **FAIL 2**, **NOT RUN 4**, **NEEDS REVIEW 9**

PASS znamená, že krok dobehol a dal jednoznačný výsledok podľa kritéria (nález je v stĺpci Nález). NEEDS REVIEW = kritérium nie je definované alebo ide o zrakový test; surové hodnoty sú pod krokom.

## Tabuľka

| Krok | Stav | Nález |
|---|---|---|
| Q1 size sweep world.setProperty | NEEDS REVIEW | zlyhal už 1 KB (limit pod 1 KB), README to nedefinuje |
| Q1 world.setProperty(key, nil) maže kľúč | NEEDS REVIEW | NIL_BEHAVIOR: SKIP (pre-nil read failed or wrong value) |
| Q1 skracovanie dlhých riadkov v logu | PASS | riadok nie je skrátený: 10270 znakov = očakávaných |
| Q1 cross-world krok 1: zápis markera na svete A | PASS | Step 1 DONE. Marker 'world_A_value' written. |
| Q1 cross-world krok 2: čítanie markera na svete B | PASS | Step 2 value on world B: nil |
| Q1 cross-world krok 3: prepis markera na svete B | PASS | Step 3 DONE. Marker 'world_B_value' written on world B. |
| Q1 cross-world krok 4: čítanie markera späť na svete A | PASS | Step 4 value on world A: world_A_value |
| Q1 cross-world: scope world.setProperty | PASS | scope: per-world |
| Q2 (a) root.assetJson zápis | PASS | zápis cez root.* nie je dostupný |
| Q2 (b) io.* sandbox | PASS | io.* je blokované (sandbox) |
| Q2 (c) chunkovaný world.setProperty round-trip | FAIL | CHUNKED_WSP: round-trip FAIL (content mismatch), reassembled_len=0 expected=51200, chunk_size=25KB |
| Q2 záverečná tabuľka a odporúčanie | FAIL | chýba 'runAll COMPLETE' alebo RECOMMENDATION (beh sa prerušil) |
| Q2 chunky po reloade savu (crash-mid-write) | PASS | world.setProperty nie je atomické naprieč kľúčmi (chunk1 nový, chunk2 starý) |
| Q1/Q2 cleanup (tlačidlo [8]) | PASS | vymazané 13, zlyhalo 0 |
| Q3b dynamický shop: onInteraction počíta rastúce ceny (log) | NOT RUN | žiadne riadky 'open #N' (dynamický shop sa neotvoril) |
| Q3a per-item cena v statickom shope (4 riadky, Liquid Water 2x) | NEEDS REVIEW | manuálne: porovnať ceny v okne s tabuľkou v README sekcia 3 krok 1; statický shop nič nelogguje (nie je v logu) |
| Q3c dôvod ceny v tooltipe Core Fragmentu (+ stackovanie kúpenej položky) | NEEDS REVIEW | manuálne: tooltip s '+30% Blokada Apexov...' alebo pôvodný popis (nie je v logu) |
| Q3b okno dynamického shopu sa otvorilo a zobrazilo rastúce ceny | NEEDS REVIEW | manuálne: pozrieť okno pri 3 otvoreniach (nie je v logu) |
| Q3d miesto hooku pre NPC obchodníka (investigácia assetov) | NEEDS REVIEW | manuálne: grep OpenMerchantInterface v rozbalených assetoch, bez kódu (nie je v logu) |
| M3 Seed demo | NOT RUN | žiadny riadok 'demo state seeded' |
| M3 terminál bez chýb v logu | NOT RUN | terminál sa nespustil, nie je čo hodnotiť |
| M3 i18n bez varovaní | NOT RUN | terminál sa nespustil |
| M3 test fontu s diakritikou (sk: čšťžľĺôäéíý, cs: ěščřžýáíéůú) | NEEDS REVIEW | manuálne: znaky alebo štvorčeky v stavovom riadku, zvlášť sk a cs (nie je v logu) |
| M3 dôvody ceny pri riadku corefragment ('+30% Blokáda Apex') | NEEDS REVIEW | manuálne: obsah dôvodov, screenshot (nie je v logu) |
| M3 zarovnanie stĺpcov, filtre kategórií, 'Len zmenené', prepínanie jazyka EN/SK/CS | NEEDS REVIEW | manuálne: vizuálna kontrola, screenshot (nie je v logu) |
| SB2 chyby v logu | FAIL | 264 riadkov |

## Q1: size sweep world.setProperty

### NEEDS REVIEW: Q1 size sweep world.setProperty

- Nález: zlyhal už 1 KB (limit pod 1 KB), README to nedefinuje
- Kritérium: všetkých 8 riadkov sweepu + 'runSizeTest COMPLETE'; limit = prvá veľkosť bez write OK / read OK / integrity PASS; interpretácia podľa tabuľky v README sekcii 8 (limit < 50 KB vs >= 50 KB) (zdroj: prototypes/q1_q2_storage_test/README.md sekcie 4 (krok 3), 5, 6, 8)

```text
starbound.log:201: [18:09:13.790] [Info] [SB2_TEST_Q1]    1 KB -> write: OK | read: OK | integrity: FAIL (getProperty returned nil)
starbound.log:202: [18:09:13.790] [Info] [SB2_TEST_Q1]   10 KB -> write: OK | read: OK | integrity: FAIL (getProperty returned nil)
starbound.log:203: [18:09:13.790] [Info] [SB2_TEST_Q1]   50 KB -> write: OK | read: OK | integrity: FAIL (getProperty returned nil)
starbound.log:204: [18:09:13.790] [Info] [SB2_TEST_Q1]  100 KB -> write: OK | read: OK | integrity: FAIL (getProperty returned nil)
starbound.log:205: [18:09:13.791] [Info] [SB2_TEST_Q1]  250 KB -> write: OK | read: OK | integrity: FAIL (getProperty returned nil)
starbound.log:206: [18:09:13.793] [Info] [SB2_TEST_Q1]  500 KB -> write: OK | read: OK | integrity: FAIL (getProperty returned nil)
starbound.log:207: [18:09:13.796] [Info] [SB2_TEST_Q1] 1024 KB -> write: OK | read: OK | integrity: FAIL (getProperty returned nil)
starbound.log:208: [18:09:13.811] [Info] [SB2_TEST_Q1] 5120 KB -> write: OK | read: OK | integrity: FAIL (getProperty returned nil)
starbound.log:209: [18:09:13.811] [Info] [SB2_TEST_Q1] LIMIT DETECTED: All sizes failed. Limit is below 1 KB.
```

### NEEDS REVIEW: Q1 world.setProperty(key, nil) maže kľúč

- Nález: NIL_BEHAVIOR: SKIP (pre-nil read failed or wrong value)
- Kritérium: 'NIL_BEHAVIOR: delete OK (key removed)'; iné výsledky README nehodnotí, takže ich nechávame na posúdenie (zdroj: prototypes/q1_q2_storage_test/README.md sekcie 4 (krok 3), 5, 6, 8)

```text
starbound.log:212: [18:09:13.811] [Info] [SB2_TEST_Q1] NIL_BEHAVIOR: SKIP (pre-nil read failed or wrong value)
```

### PASS: Q1 skracovanie dlhých riadkov v logu

- Nález: riadok nie je skrátený: 10270 znakov = očakávaných
- Kritérium: README sekcia 5: dĺžka riadku LOGTRUNC_PROBE (od '[SB2_TEST_Q1]') == 'expected line length', kratší = log je skracovaný; riadok end-marker musí existovať (zdroj: prototypes/q1_q2_storage_test/README.md sekcie 4 (krok 3), 5, 6, 8)

```text
starbound.log:215: [18:09:13.812] [Info] [SB2_TEST_Q1] LOGTRUNC_PROBE: ABCDEFGHABCDEFGHABCDEFGHABCDEFGHABCDEFGHABCDEFGHABCDEFGHABCDEFGHABCDEFGHABCDEFGHABCDEFGHABCDEFGHABCDEFGHABCDEFGHABCDEFGHABCDEFGHABCDEFGHABCDEFGHABCDEFGHABCDEFGHABCDEFGHABCDEFGHABCDEFGHABCD ...[skrátené, 10292 znakov]
starbound.log:216: [18:09:13.812] [Info] [SB2_TEST_Q1] LOGTRUNC_PROBE: end-marker (user must verify previous line in log file)
starbound.log:217: [18:09:13.812] [Info] [SB2_TEST_Q1] LOGTRUNC_PROBE: expected line length (with prefix) = 10270
```

## Q1: cross-world marker

### PASS: Q1 cross-world krok 1: zápis markera na svete A

- Nález: Step 1 DONE. Marker 'world_A_value' written.
- Kritérium: riadok 'Step 1 DONE' (resp. 'value on world ...' pri čítaní); FAILED / READ ERROR = FAIL (zdroj: prototypes/q1_q2_storage_test/README.md sekcia 4 (krok 4); sb2_test_world_property.lua crossWorldStep1..4)

```text
starbound.log:234: [18:09:17.392] [Info] [SB2_TEST_Q1_XW] Step 1 DONE. Marker 'world_A_value' written.
```

### PASS: Q1 cross-world krok 2: čítanie markera na svete B

- Nález: Step 2 value on world B: nil
- Kritérium: riadok 'Step 2 DONE' (resp. 'value on world ...' pri čítaní); FAILED / READ ERROR = FAIL (zdroj: prototypes/q1_q2_storage_test/README.md sekcia 4 (krok 4); sb2_test_world_property.lua crossWorldStep1..4)

```text
starbound.log:257: [18:09:55.310] [Info] [SB2_TEST_Q1_XW] Step 2 value on world B: nil
```

### PASS: Q1 cross-world krok 3: prepis markera na svete B

- Nález: Step 3 DONE. Marker 'world_B_value' written on world B.
- Kritérium: riadok 'Step 3 DONE' (resp. 'value on world ...' pri čítaní); FAILED / READ ERROR = FAIL (zdroj: prototypes/q1_q2_storage_test/README.md sekcia 4 (krok 4); sb2_test_world_property.lua crossWorldStep1..4)

```text
starbound.log:261: [18:09:57.024] [Info] [SB2_TEST_Q1_XW] Step 3 DONE. Marker 'world_B_value' written on world B.
```

### PASS: Q1 cross-world krok 4: čítanie markera späť na svete A

- Nález: Step 4 value on world A: world_A_value
- Kritérium: riadok 'Step 4 DONE' (resp. 'value on world ...' pri čítaní); FAILED / READ ERROR = FAIL (zdroj: prototypes/q1_q2_storage_test/README.md sekcia 4 (krok 4); sb2_test_world_property.lua crossWorldStep1..4)

```text
starbound.log:284: [18:10:16.023] [Info] [SB2_TEST_Q1_XW] Step 4 value on world A: world_A_value
```

### PASS: Q1 cross-world: scope world.setProperty

- Nález: scope: per-world
- Kritérium: README krok 4: posledný riadok 'WORLD_PROPERTY_SCOPE: per-world | universe | undefined'; per-world/universe = rozhodnuté, undefined = na posúdenie; krok 2 (PRELIMINARY) musí byť konzistentný s verdiktom (zdroj: prototypes/q1_q2_storage_test/README.md sekcia 4 (krok 4); sb2_test_world_property.lua crossWorldStep1..4)

```text
starbound.log:285: [18:10:16.023] [Info] [SB2_TEST_Q1_XW] WORLD_PROPERTY_SCOPE: per-world
starbound.log:258: [18:09:55.310] [Info] [SB2_TEST_Q1_XW] PRELIMINARY: nil on world B -> per-world scope (Step 3+4 will confirm)
starbound.log:233: [18:09:17.392] [Info] [SB2_TEST_Q1_XW] Current world type: garden
starbound.log:256: [18:09:55.310] [Info] [SB2_TEST_Q1_XW] Current world type: unknown
starbound.log:283: [18:10:16.023] [Info] [SB2_TEST_Q1_XW] Current world type: garden
```

## Q2: atomic zápis a chunky po reloade

### PASS: Q2 (a) root.assetJson zápis

- Nález: zápis cez root.* nie je dostupný
- Kritérium: sub-test dobehol a vypísal verdikt 'ASSETJSON_WRITE: ...'; interná chyba = FAIL; zápis cez root = nečakané, README ho berie len ako možnú alternatívu (zdroj: prototypes/q1_q2_storage_test/README.md sekcie 4 (krok 5, 6), 6, 8)

```text
starbound.log:293: [18:10:17.141] [Info] [SB2_TEST_Q2] Sub-test 1: root.assetJson probe
starbound.log:438: [18:10:17.340] [Info] [SB2_TEST_Q2] ASSETJSON_READ: error ([string "/scripts/sb2_test_atomic_write.lua"]:44: (AssetException) Error loading asset /sb2_nonexistent_probe_path.config
starbound.log:502: [18:10:17.340] [Info] [SB2_TEST_Q2] ASSETJSON_WRITE.setAssetJson: not_a_function
starbound.log:503: [18:10:17.340] [Info] [SB2_TEST_Q2] ASSETJSON_WRITE.writeAssetJson: not_a_function
starbound.log:504: [18:10:17.340] [Info] [SB2_TEST_Q2] ASSETJSON_WRITE.assetJsonWrite: not_a_function
starbound.log:505: [18:10:17.340] [Info] [SB2_TEST_Q2] ASSETJSON_WRITE.writeJson: not_a_function
starbound.log:506: [18:10:17.340] [Info] [SB2_TEST_Q2] ASSETJSON_WRITE.setJson: not_a_function
starbound.log:507: [18:10:17.340] [Info] [SB2_TEST_Q2] ASSETJSON_WRITE: unavailable
```

### PASS: Q2 (b) io.* sandbox

- Nález: io.* je blokované (sandbox)
- Kritérium: io.* sandbox: 'io table is nil' / 'io.open errored|blocked' = blokované; 'io.open returns handle' + write OK + close OK + read-back integrity PASS = dostupné; rename (atomicita) prototyp netestuje (zdroj: prototypes/q1_q2_storage_test/README.md sekcie 4 (krok 5, 6), 6, 8)

```text
starbound.log:509: [18:10:17.340] [Info] [SB2_TEST_Q2] Sub-test 2: io.* sandbox probe
starbound.log:510: [18:10:17.340] [Info] [SB2_TEST_Q2] IO_SANDBOX: io table is nil (fully blocked)
```

### FAIL: Q2 (c) chunkovaný world.setProperty round-trip

- Nález: CHUNKED_WSP: round-trip FAIL (content mismatch), reassembled_len=0 expected=51200, chunk_size=25KB
- Kritérium: 'CHUNKED_WSP: round-trip PASS' (2 x 25 KB chunk); 'round-trip FAIL ...' = FAIL (zdroj: prototypes/q1_q2_storage_test/README.md sekcie 4 (krok 5, 6), 6, 8)

```text
starbound.log:512: [18:10:17.340] [Info] [SB2_TEST_Q2] Sub-test 3: chunked world.setProperty workaround
starbound.log:513: [18:10:17.340] [Info] [SB2_TEST_Q2] CHUNKED_WSP: original payload size = 51200 bytes (50 KB)
starbound.log:514: [18:10:17.341] [Info] [SB2_TEST_Q2] CHUNKED_WSP: chunk1=25600B chunk2=25600B
starbound.log:515: [18:10:17.341] [Info] [SB2_TEST_Q2] CHUNKED_WSP: round-trip FAIL (content mismatch), reassembled_len=0 expected=51200, chunk_size=25KB
starbound.log:516: [18:10:17.341] [Info] [SB2_TEST_Q2] CHUNKED_WSP: crash-mid-write simulation (writing only chunk1)
starbound.log:517: [18:10:17.341] [Info] [SB2_TEST_Q2] CHUNKED_WSP: chunk1 overwritten with simulation marker
starbound.log:518: [18:10:17.341] [Info] [SB2_TEST_Q2] CHUNKED_WSP: crash simulated. chunk1=CRASH_SIMULATION_VALUE, chunk2=previous value
```

### FAIL: Q2 záverečná tabuľka a odporúčanie

- Nález: chýba 'runAll COMPLETE' alebo RECOMMENDATION (beh sa prerušil)
- Kritérium: beh dobehol po 'runAll COMPLETE' a vypísal tabuľku 'atomic write methods comparison' a RECOMMENDATION (zdroj: prototypes/q1_q2_storage_test/README.md sekcie 4 (krok 5, 6), 6, 8)

### PASS: Q2 chunky po reloade savu (crash-mid-write)

- Nález: world.setProperty nie je atomické naprieč kľúčmi (chunk1 nový, chunk2 starý)
- Kritérium: README krok 6: po reloade 'CHUNK_RELOAD: CONFIRMED partial persistence' = PASS (očakávané správanie); 'both chunks are empty' alebo 'mixed state' README nehodnotí, na posúdenie; read error = FAIL (zdroj: prototypes/q1_q2_storage_test/README.md sekcie 4 (krok 5, 6), 6, 8)

```text
starbound.log:572: [18:10:25.015] [Info] [SB2_TEST_Q2] CHUNK_RELOAD: chunk1 = CRASH_SIMULATION_VALUE (persisted – partial write survived reload)
starbound.log:573: [18:10:25.015] [Info] [SB2_TEST_Q2] CHUNK_RELOAD: chunk2 = 'B2ECONSB2ECONSB2ECONSB2ECONSB2ECONSB2ECO...' (len=25600)
starbound.log:574: [18:10:25.015] [Info] [SB2_TEST_Q2] CHUNK_RELOAD: CONFIRMED partial persistence – chunk1 has new value, chunk2 has old value
starbound.log:575: [18:10:25.015] [Info] [SB2_TEST_Q2] CHUNK_RELOAD: world.setProperty is NOT atomic across multiple keys (expected)
```

## Q1/Q2: cleanup

### PASS: Q1/Q2 cleanup (tlačidlo [8])

- Nález: vymazané 13, zlyhalo 0
- Kritérium: 'button8: cleanup done. cleaned=N failed=M' s failed=0 (zdroj: prototypes/q1_q2_storage_test/README.md sekcia 4 (krok 7); sb2_test_terminal.lua button8)

```text
starbound.log.1:242: [17:52:35.365] [Info] [SB2_TERMINAL] button8: cleanup done. cleaned=13 failed=0
starbound.log:597: [18:10:33.188] [Info] [SB2_TERMINAL] button8: cleanup done. cleaned=13 failed=0
```

## Q3: ceny obchodníka (statický / dynamický shop)

### NOT RUN: Q3b dynamický shop: onInteraction počíta rastúce ceny (log)

- Nález: žiadne riadky 'open #N' (dynamický shop sa neotvoril)
- Kritérium: Q3b: onInteraction sa vykonal pri každom otvorení a ceny rastú (README: +10 % base za otvorenie; corefragment 33, 36, 39, 42; liquidwater 6, 6, 7, 7); to, že sa okno naozaj otvorilo a ukázalo ceny, log nevie rozhodnúť (viď manuálny krok) (zdroj: prototypes/q3_merchant_price_test/README.md sekcie 3, 4, 5)

### NEEDS REVIEW: Q3a per-item cena v statickom shope (4 riadky, Liquid Water 2x)

- Nález: manuálne: porovnať ceny v okne s tabuľkou v README sekcia 3 krok 1; statický shop nič nelogguje (nie je v logu)
- Kritérium: zrakový test, log ho nevie rozhodnúť (zdroj: prototypes/q3_merchant_price_test/README.md sekcie 3, 4, 5)

### NEEDS REVIEW: Q3c dôvod ceny v tooltipe Core Fragmentu (+ stackovanie kúpenej položky)

- Nález: manuálne: tooltip s '+30% Blokada Apexov...' alebo pôvodný popis (nie je v logu)
- Kritérium: zrakový test, log ho nevie rozhodnúť (zdroj: prototypes/q3_merchant_price_test/README.md sekcie 3, 4, 5)

### NEEDS REVIEW: Q3b okno dynamického shopu sa otvorilo a zobrazilo rastúce ceny

- Nález: manuálne: pozrieť okno pri 3 otvoreniach (nie je v logu)
- Kritérium: zrakový test, log ho nevie rozhodnúť (zdroj: prototypes/q3_merchant_price_test/README.md sekcie 3, 4, 5)

### NEEDS REVIEW: Q3d miesto hooku pre NPC obchodníka (investigácia assetov)

- Nález: manuálne: grep OpenMerchantInterface v rozbalených assetoch, bez kódu (nie je v logu)
- Kritérium: zrakový test, log ho nevie rozhodnúť (zdroj: prototypes/q3_merchant_price_test/README.md sekcie 3, 4, 5)

## M3: terminál sb2_market a i18n

### NOT RUN: M3 Seed demo

- Nález: žiadny riadok 'demo state seeded'
- Kritérium: 'demo state seeded for <stanica> (3 items)' (task doc: Seed demo vytvorilo 3 riadky); 'seedDemo failed' = FAIL (zdroj: docs/tasks/local-agent-m0-m3.md sekcia 3; docs/local-testing.md sekcia 3)

### NOT RUN: M3 terminál bez chýb v logu

- Nález: terminál sa nespustil, nie je čo hodnotiť
- Kritérium: žiadny riadok '... failed' / '... error' z [SB2_MARKET] a [SB2_MARKET_PANE], žiadny '[SB2] FATAL' (chýbajúci FU), žiadny [Error] s sb2_market / Failed to find callback; PASS len ak terminál zároveň zbehol (Seed demo) (zdroj: docs/tasks/local-agent-m0-m3.md sekcia 3; docs/local-testing.md sekcia 3)

### NOT RUN: M3 i18n bez varovaní

- Nález: terminál sa nespustil
- Kritérium: žiadne [SB2_I18N] varovania (chýbajúci kľúč alebo nepodporovaný jazyk); PASS len ak terminál zbehol (zdroj: docs/tasks/local-agent-m0-m3.md sekcia 3; docs/local-testing.md sekcia 3)

### NEEDS REVIEW: M3 test fontu s diakritikou (sk: čšťžľĺôäéíý, cs: ěščřžýáíéůú)

- Nález: manuálne: znaky alebo štvorčeky v stavovom riadku, zvlášť sk a cs (nie je v logu)
- Kritérium: zrakový test, log ho nevie rozhodnúť (zdroj: docs/tasks/local-agent-m0-m3.md sekcia 3; docs/local-testing.md sekcia 3)

### NEEDS REVIEW: M3 dôvody ceny pri riadku corefragment ('+30% Blokáda Apex')

- Nález: manuálne: obsah dôvodov, screenshot (nie je v logu)
- Kritérium: zrakový test, log ho nevie rozhodnúť (zdroj: docs/tasks/local-agent-m0-m3.md sekcia 3; docs/local-testing.md sekcia 3)

### NEEDS REVIEW: M3 zarovnanie stĺpcov, filtre kategórií, 'Len zmenené', prepínanie jazyka EN/SK/CS

- Nález: manuálne: vizuálna kontrola, screenshot (nie je v logu)
- Kritérium: zrakový test, log ho nevie rozhodnúť (zdroj: docs/tasks/local-agent-m0-m3.md sekcia 3; docs/local-testing.md sekcia 3)

## SB2 chyby v logu

```text
[sb2_error] starbound.log.5:136: [22:35:25.391] [Error] Could not apply patch from file /items/materials/woodenwindow1dim.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.5:137: [22:35:25.392] [Error] Could not apply patch from file /items/materials/unrefinedarkose.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operati ...[skrátené, 317 znakov]
[sb2_error] starbound.log.5:138: [22:35:25.397] [Error] Could not apply patch from file /items/materials/dollhousetiles.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operatio ...[skrátené, 316 znakov]
[sb2_error] starbound.log.5:139: [22:35:25.397] [Error] Could not apply patch from file /items/materials/fudynastfullwood1.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply opera ...[skrátené, 319 znakov]
[sb2_error] starbound.log.5:140: [22:35:25.406] [Error] Could not apply patch from file /items/materials/honey/unrefinedgoldenwood.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not app ...[skrátené, 327 znakov]
[sb2_error] starbound.log.5:141: [22:35:25.406] [Error] Could not apply patch from file /items/materials/fudynastwoodenwindow1.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply o ...[skrátené, 323 znakov]
[sb2_error] starbound.log.5:142: [22:35:25.410] [Error] Could not apply patch from file /items/materials/plaidwallpaper.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operatio ...[skrátené, 316 znakov]
[sb2_error] starbound.log.5:143: [22:35:25.413] [Error] Could not apply patch from file /items/materials/warttile.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation to b ...[skrátené, 310 znakov]
[sb2_error] starbound.log.5:144: [22:35:25.419] [Error] Could not apply patch from file /items/materials/glasslit.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation to b ...[skrátené, 310 znakov]
[sb2_error] starbound.log.5:145: [22:35:25.420] [Error] Could not apply patch from file /items/materials/unrefinedchert.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operatio ...[skrátené, 316 znakov]
[sb2_error] starbound.log.5:146: [22:35:25.424] [Error] Could not apply patch from file /items/materials/woodenwindow2lit.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.5:147: [22:35:25.429] [Error] Could not apply patch from file /items/materials/redsand.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation to ba ...[skrátené, 309 znakov]
[sb2_error] starbound.log.5:148: [22:35:25.430] [Error] Could not apply patch from file /items/materials/fudarkwoodenwindow1.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply ope ...[skrátené, 321 znakov]
[sb2_error] starbound.log.5:149: [22:35:25.444] [Error] Could not apply patch from file /tiles/materials/fumonasterytile.material.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 317 znakov]
[sb2_error] starbound.log.5:150: [22:35:25.444] [Error] Could not apply patch from file /items/materials/fuslopedblackglass.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply oper ...[skrátené, 320 znakov]
[sb2_error] starbound.log.5:151: [22:35:25.448] [Error] Could not apply patch from file /items/materials/fuslopedtintedglass.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply ope ...[skrátené, 321 znakov]
[sb2_error] starbound.log.5:152: [22:35:25.449] [Error] Could not apply patch from file /items/materials/fudynastwoodenwindow2.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply o ...[skrátené, 323 znakov]
[sb2_error] starbound.log.5:153: [22:35:25.452] [Error] Could not apply patch from file /items/materials/honey/goldenwoodplatform.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not appl ...[skrátené, 326 znakov]
[sb2_error] starbound.log.5:154: [22:35:25.456] [Error] Could not apply patch from file /items/materials/honey/treatedgoldenwood.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply ...[skrátené, 325 znakov]
[sb2_error] starbound.log.5:155: [22:35:25.462] [Error] Could not apply patch from file /items/materials/crosshatchlit.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation ...[skrátené, 315 znakov]
[sb2_error] starbound.log.5:156: [22:35:25.462] [Error] Could not apply patch from file /items/materials/dollhousewall.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation ...[skrátené, 315 znakov]
[sb2_error] starbound.log.5:157: [22:35:25.468] [Error] Could not apply patch from file /items/materials/dollhouseflooring.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply opera ...[skrátené, 319 znakov]
[sb2_error] starbound.log.5:158: [22:35:25.469] [Error] Could not apply patch from file /items/materials/dollhouseroofing.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.5:159: [22:35:25.478] [Error] Could not apply patch from file /items/materials/fudarkfence.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation t ...[skrátené, 313 znakov]
[sb2_error] starbound.log.5:160: [22:35:25.480] [Error] Could not apply patch from file /tiles/materials/fumonasterybeam.material.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 317 znakov]
[sb2_error] starbound.log.5:161: [22:35:25.481] [Error] Could not apply patch from file /items/materials/redsand2.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation to b ...[skrátené, 310 znakov]
[sb2_error] starbound.log.5:162: [22:35:25.486] [Error] Could not apply patch from file /items/materials/glassdim.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation to b ...[skrátené, 310 znakov]
[sb2_error] starbound.log.5:163: [22:35:25.488] [Error] Could not apply patch from file /items/materials/hydrangeablock.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operatio ...[skrátené, 316 znakov]
[sb2_error] starbound.log.5:164: [22:35:25.493] [Error] Could not apply patch from file /items/materials/futreatedfence.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operatio ...[skrátené, 316 znakov]
[sb2_error] starbound.log.5:165: [22:35:25.496] [Error] Could not apply patch from file /items/materials/woodenwindow2dim.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.5:166: [22:35:25.502] [Error] Could not apply patch from file /items/materials/honey/goldenwoodpanelling.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not app ...[skrátené, 327 znakov]
[sb2_error] starbound.log.5:167: [22:35:25.503] [Error] Could not apply patch from file /tiles/materials/honey/brick/honeystonebrick.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not a ...[skrátené, 329 znakov]
[sb2_error] starbound.log.5:168: [22:35:25.510] [Error] Could not apply patch from file /items/materials/brittlejunk.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation t ...[skrátené, 313 znakov]
[sb2_error] starbound.log.5:169: [22:35:25.511] [Error] Could not apply patch from file /items/materials/fudarkwoodenwindow2.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply ope ...[skrátené, 321 znakov]
[sb2_error] starbound.log.5:170: [22:35:25.520] [Error] Could not apply patch from file /items/materials/fuslopedglass.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation ...[skrátené, 315 znakov]
[sb2_error] starbound.log.5:171: [22:35:25.520] [Error] Could not apply patch from file /items/materials/fulightwoodenwindow1.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply op ...[skrátené, 322 znakov]
[sb2_error] starbound.log.5:172: [22:35:25.534] [Error] Could not apply patch from file /items/materials/fudynastornatewall.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply oper ...[skrátené, 320 znakov]
[sb2_error] starbound.log.5:173: [22:35:25.536] [Error] Could not apply patch from file /items/materials/richlattice.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation t ...[skrátené, 313 znakov]
[sb2_error] starbound.log.5:174: [22:35:25.543] [Error] Could not apply patch from file /items/materials/crosshatchdim.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation ...[skrátené, 315 znakov]
[sb2_error] starbound.log.5:175: [22:35:25.544] [Error] Could not apply patch from file /items/materials/fudarkornateflooring.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply op ...[skrátené, 322 znakov]
[sb2_error] starbound.log.5:176: [22:35:25.550] [Error] Could not apply patch from file /items/materials/honey/goldensand.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.5:177: [22:35:25.551] [Error] Could not apply patch from file /items/materials/dollhousepillar.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operati ...[skrátené, 317 znakov]
[sb2_error] starbound.log.5:178: [22:35:25.558] [Error] Could not apply patch from file /items/materials/honey/beesilkwallpaper.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply  ...[skrátené, 324 znakov]
[sb2_error] starbound.log.5:179: [22:35:25.559] [Error] Could not apply patch from file /items/materials/furawornatewall.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operati ...[skrátené, 317 znakov]
[sb2_error] starbound.log.5:180: [22:35:25.567] [Error] Could not apply patch from file /items/materials/honey/goldenwoodbridge.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply  ...[skrátené, 324 znakov]
[sb2_error] starbound.log.5:181: [22:35:25.568] [Error] Could not apply patch from file /items/materials/fudarkornatewood.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.5:182: [22:35:25.574] [Error] Could not apply patch from file /items/materials/honey/goldenwood.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.5:183: [22:35:25.576] [Error] Could not apply patch from file /items/materials/dollhousewindow1.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.5:184: [22:35:25.582] [Error] Could not apply patch from file /items/materials/fulightornatewood.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply opera ...[skrátené, 319 znakov]
[sb2_error] starbound.log.5:185: [22:35:25.583] [Error] Could not apply patch from file /items/materials/fudynastfence.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation ...[skrátené, 315 znakov]
[sb2_error] starbound.log.5:186: [22:35:25.590] [Error] Could not apply patch from file /items/materials/fulightwoodenwindow2.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply op ...[skrátené, 322 znakov]
[sb2_error] starbound.log.5:187: [22:35:25.596] [Error] Could not apply patch from file /items/materials/dollhousewood2.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operatio ...[skrátené, 314 znakov]
[sb2_error] starbound.log.5:188: [22:35:25.599] [Error] Could not apply patch from file /items/materials/fusewerpipe.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation t ...[skrátené, 313 znakov]
[sb2_error] starbound.log.5:189: [22:35:25.600] [Error] Could not apply patch from file /items/materials/honey/honeystone.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.5:190: [22:35:25.605] [Error] Could not apply patch from file /items/materials/fudarkfullwood1.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operati ...[skrátené, 317 znakov]
[sb2_error] starbound.log.5:191: [22:35:25.613] [Error] Could not apply patch from file /items/materials/fuslopedhazard.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operatio ...[skrátené, 316 znakov]
[sb2_error] starbound.log.5:192: [22:35:25.613] [Error] Could not apply patch from file /items/materials/avalistairs.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation t ...[skrátené, 313 znakov]
[sb2_error] starbound.log.5:193: [22:35:25.620] [Error] Could not apply patch from file /items/materials/wastestone.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation to ...[skrátené, 312 znakov]
[sb2_error] starbound.log.5:194: [22:35:25.621] [Error] Could not apply patch from file /items/materials/fuheavypipe.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation t ...[skrátené, 313 znakov]
[sb2_error] starbound.log.5:195: [22:35:25.628] [Error] Could not apply patch from file /items/materials/dollhousewindow2.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.5:196: [22:35:25.629] [Error] Could not apply patch from file /items/materials/avalicable.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation to ...[skrátené, 312 znakov]
[sb2_error] starbound.log.5:197: [22:35:25.633] [Error] Could not apply patch from file /items/materials/unrefineddacite.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operati ...[skrátené, 317 znakov]
[sb2_error] starbound.log.5:198: [22:35:25.641] [Error] Could not apply patch from file /items/materials/retexaetherdustpillar.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply o ...[skrátené, 323 znakov]
[sb2_error] starbound.log.5:199: [22:35:25.641] [Error] Could not apply patch from file /items/materials/furawornatetiles.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.5:200: [22:35:25.650] [Error] Could not apply patch from file /items/materials/unrefinedgabbro.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operati ...[skrátené, 317 znakov]
[sb2_error] starbound.log.5:201: [22:35:25.650] [Error] Could not apply patch from file /items/materials/slime2material.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operatio ...[skrátené, 316 znakov]
[sb2_error] starbound.log.5:202: [22:35:25.659] [Error] Could not apply patch from file /items/materials/bleachedbonematerial.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply op ...[skrátené, 322 znakov]
[sb2_error] starbound.log.5:203: [22:35:25.662] [Error] Could not apply patch from file /items/materials/unrefinedmudstone.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply opera ...[skrátené, 319 znakov]
[sb2_error] starbound.log.5:204: [22:35:25.668] [Error] Could not apply patch from file /items/materials/unrefinedgneiss.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operati ...[skrátené, 317 znakov]
[sb2_error] starbound.log.5:205: [22:35:25.670] [Error] Could not apply patch from file /items/materials/dollhousecrosshatch.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply ope ...[skrátené, 321 znakov]
[sb2_error] starbound.log.5:206: [22:35:25.677] [Error] Could not apply patch from file /items/materials/fulightornateflooring.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply o ...[skrátené, 323 znakov]
[sb2_error] starbound.log.5:207: [22:35:25.683] [Error] Could not apply patch from file /items/materials/futreatedfullwood1.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply oper ...[skrátené, 320 znakov]
[sb2_error] starbound.log.5:208: [22:35:25.683] [Error] Could not apply patch from file /items/materials/fulightornatetiles.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply oper ...[skrátené, 320 znakov]
[sb2_error] starbound.log.5:209: [22:35:25.691] [Error] Could not apply patch from file /items/materials/copperwindowlit.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operati ...[skrátené, 317 znakov]
[sb2_error] starbound.log.5:210: [22:35:25.692] [Error] Could not apply patch from file /items/materials/unrefinedandesite.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply opera ...[skrátené, 319 znakov]
[sb2_error] starbound.log.5:211: [22:35:25.702] [Error] Could not apply patch from file /items/materials/fudynastornateflooring.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply  ...[skrátené, 324 znakov]
[sb2_error] starbound.log.5:212: [22:35:25.703] [Error] Could not apply patch from file /items/materials/dollhousewood.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation ...[skrátené, 315 znakov]
[sb2_error] starbound.log.5:213: [22:35:25.709] [Error] Could not apply patch from file /tiles/materials/fumonasterywall.material.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 317 znakov]
[sb2_error] starbound.log.5:214: [22:35:25.713] [Error] Could not apply patch from file /items/materials/unrefinedgritstone.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply oper ...[skrátené, 320 znakov]
[sb2_error] starbound.log.5:215: [22:35:25.714] [Error] Could not apply patch from file /items/materials/fulightfullwood1.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.5:216: [22:35:25.718] [Error] Could not apply patch from file /items/materials/stickyslime.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation t ...[skrátené, 313 znakov]
[sb2_error] starbound.log.5:217: [22:35:25.727] [Error] Could not apply patch from file /items/materials/honey/honeycrystalblock.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply ...[skrátené, 325 znakov]
[sb2_error] starbound.log.5:218: [22:35:25.729] [Error] Could not apply patch from file /items/materials/brittlemetal.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation  ...[skrátené, 314 znakov]
[sb2_error] starbound.log.5:219: [22:35:25.739] [Error] Could not apply patch from file /tiles/materials/honey/goldenglass/goldenglass.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not ...[skrátené, 331 znakov]
[sb2_error] starbound.log.5:220: [22:35:25.740] [Error] Could not apply patch from file /items/materials/retexwallcables.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operati ...[skrátené, 317 znakov]
[sb2_error] starbound.log.5:221: [22:35:25.744] [Error] Could not apply patch from file /items/materials/fudynastornatewood.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply oper ...[skrátené, 320 znakov]
[sb2_error] starbound.log.5:222: [22:35:25.750] [Error] Could not apply patch from file /items/materials/retexredsandstone.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply opera ...[skrátené, 319 znakov]
[sb2_error] starbound.log.5:223: [22:35:25.751] [Error] Could not apply patch from file /items/materials/copperwindowdim.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operati ...[skrátené, 317 znakov]
[sb2_error] starbound.log.5:224: [22:35:25.756] [Error] Could not apply patch from file /items/materials/fudarkornatetiles.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply opera ...[skrátené, 319 znakov]
[sb2_error] starbound.log.5:225: [22:35:25.758] [Error] Could not apply patch from file /tiles/materials/honey/goldenplanks/goldenplank.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could no ...[skrátené, 332 znakov]
[sb2_error] starbound.log.5:226: [22:35:25.763] [Error] Could not apply patch from file /items/materials/futreatedwoodenwindow1.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply  ...[skrátené, 324 znakov]
[sb2_error] starbound.log.5:227: [22:35:25.764] [Error] Could not apply patch from file /items/materials/violiumcrystal.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operatio ...[skrátené, 316 znakov]
[sb2_error] starbound.log.5:228: [22:35:25.772] [Error] Could not apply patch from file /items/materials/avaliplatform.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation ...[skrátené, 315 znakov]
[sb2_error] starbound.log.5:229: [22:35:25.773] [Error] Could not apply patch from file /items/materials/fustomachblock.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operatio ...[skrátené, 316 znakov]
[sb2_error] starbound.log.5:230: [22:35:25.780] [Error] Could not apply patch from file /items/materials/furawornatewood.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operati ...[skrátené, 317 znakov]
[sb2_error] starbound.log.5:231: [22:35:25.781] [Error] Could not apply patch from file /items/materials/furawornateflooring.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply ope ...[skrátené, 321 znakov]
[sb2_error] starbound.log.5:232: [22:35:25.787] [Error] Could not apply patch from file /items/materials/redhotcobblestone.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply opera ...[skrátené, 319 znakov]
[sb2_error] starbound.log.5:233: [22:35:25.788] [Error] Could not apply patch from file /items/materials/woodenwindow1lit.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.5:234: [22:35:25.794] [Error] Could not apply patch from file /items/materials/fudynastornatetiles.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply ope ...[skrátené, 321 znakov]
[sb2_error] starbound.log.5:235: [22:35:25.796] [Error] Could not apply patch from file /items/materials/fudarkornatewall.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.5:236: [22:35:25.800] [Error] Could not apply patch from file /items/materials/unrefinedlimestone.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply oper ...[skrátené, 320 znakov]
[sb2_error] starbound.log.5:237: [22:35:25.805] [Error] Could not apply patch from file /items/materials/fulightornatewall.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply opera ...[skrátené, 319 znakov]
[sb2_error] starbound.log.5:238: [22:35:25.813] [Error] Could not apply patch from file /items/materials/slimeshipsupport.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.5:239: [22:35:25.814] [Error] Could not apply patch from file /items/materials/retexironpipe.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation ...[skrátené, 315 znakov]
[sb2_error] starbound.log.5:240: [22:35:25.821] [Error] Could not apply patch from file /items/materials/futreatedwoodenwindow2.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply  ...[skrátené, 324 znakov]
[sb2_error] starbound.log.5:241: [22:35:25.822] [Error] Could not apply patch from file /items/materials/unrefinedconglomerate.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply o ...[skrátené, 323 znakov]
[sb2_error] starbound.log.5:242: [22:35:25.826] [Error] Could not apply patch from file /items/materials/fulightfence.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation  ...[skrátené, 314 znakov]
[sb2_error] starbound.log.5:243: [22:35:25.885] [Error] Could not apply patch from file /tiles/materials/fumonasteryroofing.material.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply ope ...[skrátené, 320 znakov]
[sb2_error] starbound.log.5:244: [22:35:26.045] [Error] Could not apply patch from file /tiles/materials/brittlejunk.material.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation  ...[skrátené, 314 znakov]
[sb2_error] starbound.log.5:245: [22:35:26.151] [Error] Could not apply patch from file /tiles/materials/retexwallcables.material.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.5:246: [22:35:26.260] [Error] Could not apply patch from file /tiles/materials/fumonasteryflooring.material.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply op ...[skrátené, 321 znakov]
[sb2_error] starbound.log.5:247: [22:35:26.298] [Error] Could not apply patch from file /tiles/materials/brittlemetal.material.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation ...[skrátené, 315 znakov]
[sb2_error] starbound.log.5:272: [22:35:58.254] [Error] Could not apply patch from file /items/materials/fudarkfence.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation t ...[skrátené, 313 znakov]
[sb2_error] starbound.log.5:273: [22:35:58.848] [Error] Could not apply patch from file /items/materials/plaidwallpaper.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operatio ...[skrátené, 316 znakov]
[sb2_error] starbound.log.5:274: [22:35:59.102] [Error] Could not apply patch from file /items/materials/fudarkwoodenwindow2.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply ope ...[skrátené, 321 znakov]
[sb2_error] starbound.log.5:275: [22:35:59.443] [Error] Could not apply patch from file /items/materials/fuslopedglass.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation ...[skrátené, 315 znakov]
[sb2_error] starbound.log.5:276: [22:35:59.795] [Error] Could not apply patch from file /items/materials/furawornateflooring.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply ope ...[skrátené, 321 znakov]
[sb2_error] starbound.log.5:277: [22:35:59.820] [Error] Could not apply patch from file /items/materials/fulightornateflooring.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply o ...[skrátené, 323 znakov]
[sb2_error] starbound.log.5:278: [22:36:00.224] [Error] Could not apply patch from file /items/materials/fulightfullwood1.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.5:279: [22:36:00.321] [Error] Could not apply patch from file /items/materials/avalistairs.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation t ...[skrátené, 313 znakov]
[sb2_error] starbound.log.5:280: [22:36:00.469] [Error] Could not apply patch from file /items/materials/glassdim.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation to b ...[skrátené, 310 znakov]
[sb2_error] starbound.log.5:281: [22:36:01.266] [Error] Could not apply patch from file /items/materials/dollhousewindow1.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.5:282: [22:36:09.051] [Error] Could not apply patch from file /items/materials/fuslopedblackglass.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply oper ...[skrátené, 320 znakov]
[sb2_error] starbound.log.5:283: [22:36:09.361] [Error] Could not apply patch from file /items/materials/glasslit.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation to b ...[skrátené, 310 znakov]
[sb2_error] starbound.log.5:284: [22:36:13.281] [Error] Could not apply patch from file /items/materials/dollhousecrosshatch.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply ope ...[skrátené, 321 znakov]
[sb2_error] starbound.log.5:285: [22:36:14.833] [Error] Could not apply patch from file /tiles/materials/honey/goldenglass/goldenglass.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not ...[skrátené, 331 znakov]
[sb2_error] starbound.log.5:286: [22:36:15.587] [Error] Could not apply patch from file /items/materials/fuslopedhazard.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operatio ...[skrátené, 316 znakov]
[sb2_error] starbound.log.5:287: [22:36:16.062] [Error] Could not apply patch from file /items/materials/fudynastornatetiles.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply ope ...[skrátené, 321 znakov]
[sb2_error] starbound.log.5:288: [22:36:16.891] [Error] Could not apply patch from file /items/materials/fudynastfence.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation ...[skrátené, 315 znakov]
[sb2_error] starbound.log.5:289: [22:36:18.114] [Error] Could not apply patch from file /tiles/materials/honey/goldenplanks/goldenplank.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could no ...[skrátené, 332 znakov]
[sb2_error] starbound.log.5:290: [22:36:18.210] [Error] Could not apply patch from file /items/materials/fudarkornatewood.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.5:291: [22:36:18.833] [Error] Could not apply patch from file /items/materials/honey/honeycrystalblock.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply ...[skrátené, 325 znakov]
[sb2_error] starbound.log.5:292: [22:36:18.841] [Error] Could not apply patch from file /items/materials/furawornatetiles.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.5:293: [22:36:18.916] [Error] Could not apply patch from file /items/materials/fudarkwoodenwindow1.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply ope ...[skrátené, 321 znakov]
[sb2_error] starbound.log.5:294: [22:36:19.154] [Error] Could not apply patch from file /items/materials/woodenwindow1dim.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.5:295: [22:36:20.028] [Error] Could not apply patch from file /items/materials/woodenwindow2dim.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.5:296: [22:36:20.778] [Error] Could not apply patch from file /items/materials/fudarkornatetiles.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply opera ...[skrátené, 319 znakov]
[sb2_error] starbound.log.5:297: [22:36:20.902] [Error] Could not apply patch from file /items/materials/fuslopedtintedglass.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply ope ...[skrátené, 321 znakov]
[sb2_error] starbound.log.5:298: [22:36:21.100] [Error] Could not apply patch from file /items/materials/dollhouseroofing.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.5:299: [22:36:21.790] [Error] Could not apply patch from file /items/materials/dollhousewall.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation ...[skrátené, 315 znakov]
[sb2_error] starbound.log.5:300: [22:36:21.865] [Error] Could not apply patch from file /items/materials/futreatedwoodenwindow2.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply  ...[skrátené, 324 znakov]
[sb2_error] starbound.log.5:301: [22:36:22.939] [Error] Could not apply patch from file /items/materials/retexaetherdustpillar.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply o ...[skrátené, 323 znakov]
[sb2_error] starbound.log.4:135: [22:43:57.265] [Error] Could not apply patch from file /items/materials/woodenwindow1dim.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.4:136: [22:43:57.265] [Error] Could not apply patch from file /items/materials/unrefinedarkose.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operati ...[skrátené, 317 znakov]
[sb2_error] starbound.log.4:137: [22:43:57.271] [Error] Could not apply patch from file /items/materials/dollhousetiles.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operatio ...[skrátené, 316 znakov]
[sb2_error] starbound.log.4:138: [22:43:57.271] [Error] Could not apply patch from file /items/materials/fudynastfullwood1.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply opera ...[skrátené, 319 znakov]
[sb2_error] starbound.log.4:139: [22:43:57.277] [Error] Could not apply patch from file /items/materials/honey/unrefinedgoldenwood.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not app ...[skrátené, 327 znakov]
[sb2_error] starbound.log.4:140: [22:43:57.277] [Error] Could not apply patch from file /items/materials/fudynastwoodenwindow1.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply o ...[skrátené, 323 znakov]
[sb2_error] starbound.log.4:142: [22:43:57.279] [Error] Could not apply patch from file /items/materials/plaidwallpaper.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operatio ...[skrátené, 316 znakov]
[sb2_error] starbound.log.4:143: [22:43:57.281] [Error] Could not apply patch from file /items/materials/warttile.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation to b ...[skrátené, 310 znakov]
[sb2_error] starbound.log.4:144: [22:43:57.283] [Error] Could not apply patch from file /items/materials/glasslit.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation to b ...[skrátené, 310 znakov]
[sb2_error] starbound.log.4:145: [22:43:57.287] [Error] Could not apply patch from file /items/materials/unrefinedchert.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operatio ...[skrátené, 316 znakov]
[sb2_error] starbound.log.4:146: [22:43:57.287] [Error] Could not apply patch from file /items/materials/woodenwindow2lit.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.4:147: [22:43:57.292] [Error] Could not apply patch from file /items/materials/redsand.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation to ba ...[skrátené, 309 znakov]
[sb2_error] starbound.log.4:148: [22:43:57.293] [Error] Could not apply patch from file /items/materials/fudarkwoodenwindow1.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply ope ...[skrátené, 321 znakov]
[sb2_error] starbound.log.4:149: [22:43:57.298] [Error] Could not apply patch from file /items/materials/fuslopedblackglass.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply oper ...[skrátené, 320 znakov]
[sb2_error] starbound.log.4:150: [22:43:57.298] [Error] Could not apply patch from file /items/materials/fuslopedtintedglass.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply ope ...[skrátené, 321 znakov]
[sb2_error] starbound.log.4:151: [22:43:57.302] [Error] Could not apply patch from file /items/materials/fudynastwoodenwindow2.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply o ...[skrátené, 323 znakov]
[sb2_error] starbound.log.4:152: [22:43:57.302] [Error] Could not apply patch from file /items/materials/honey/goldenwoodplatform.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not appl ...[skrátené, 326 znakov]
[sb2_error] starbound.log.4:153: [22:43:57.306] [Error] Could not apply patch from file /items/materials/honey/treatedgoldenwood.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply ...[skrátené, 325 znakov]
[sb2_error] starbound.log.4:154: [22:43:57.311] [Error] Could not apply patch from file /items/materials/crosshatchlit.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation ...[skrátené, 315 znakov]
[sb2_error] starbound.log.4:155: [22:43:57.314] [Error] Could not apply patch from file /items/materials/dollhousewall.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation ...[skrátené, 315 znakov]
[sb2_error] starbound.log.4:156: [22:43:57.315] [Error] Could not apply patch from file /tiles/materials/fumonasterytile.material.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 317 znakov]
[sb2_error] starbound.log.4:157: [22:43:57.317] [Error] Could not apply patch from file /items/materials/dollhouseflooring.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply opera ...[skrátené, 319 znakov]
[sb2_error] starbound.log.4:158: [22:43:57.317] [Error] Could not apply patch from file /items/materials/dollhouseroofing.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.4:159: [22:43:57.321] [Error] Could not apply patch from file /items/materials/fudarkfence.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation t ...[skrátené, 313 znakov]
[sb2_error] starbound.log.4:160: [22:43:57.322] [Error] Could not apply patch from file /items/materials/redsand2.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation to b ...[skrátené, 310 znakov]
[sb2_error] starbound.log.4:161: [22:43:57.326] [Error] Could not apply patch from file /items/materials/glassdim.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation to b ...[skrátené, 310 znakov]
[sb2_error] starbound.log.4:162: [22:43:57.326] [Error] Could not apply patch from file /items/materials/hydrangeablock.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operatio ...[skrátené, 316 znakov]
[sb2_error] starbound.log.4:163: [22:43:57.329] [Error] Could not apply patch from file /items/materials/futreatedfence.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operatio ...[skrátené, 316 znakov]
[sb2_error] starbound.log.4:164: [22:43:57.331] [Error] Could not apply patch from file /items/materials/woodenwindow2dim.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.4:165: [22:43:57.337] [Error] Could not apply patch from file /tiles/materials/fumonasterybeam.material.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 317 znakov]
[sb2_error] starbound.log.4:166: [22:43:57.337] [Error] Could not apply patch from file /items/materials/honey/goldenwoodpanelling.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not app ...[skrátené, 327 znakov]
[sb2_error] starbound.log.4:167: [22:43:57.338] [Error] Could not apply patch from file /tiles/materials/honey/brick/honeystonebrick.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not a ...[skrátené, 329 znakov]
[sb2_error] starbound.log.4:168: [22:43:57.341] [Error] Could not apply patch from file /items/materials/brittlejunk.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation t ...[skrátené, 313 znakov]
[sb2_error] starbound.log.4:169: [22:43:57.342] [Error] Could not apply patch from file /items/materials/fudarkwoodenwindow2.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply ope ...[skrátené, 321 znakov]
[sb2_error] starbound.log.4:170: [22:43:57.346] [Error] Could not apply patch from file /items/materials/fuslopedglass.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation ...[skrátené, 315 znakov]
[sb2_error] starbound.log.4:171: [22:43:57.347] [Error] Could not apply patch from file /items/materials/fulightwoodenwindow1.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply op ...[skrátené, 322 znakov]
[sb2_error] starbound.log.4:172: [22:43:57.352] [Error] Could not apply patch from file /items/materials/fudynastornatewall.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply oper ...[skrátené, 320 znakov]
[sb2_error] starbound.log.4:173: [22:43:57.353] [Error] Could not apply patch from file /items/materials/richlattice.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation t ...[skrátené, 313 znakov]
[sb2_error] starbound.log.4:174: [22:43:57.357] [Error] Could not apply patch from file /items/materials/crosshatchdim.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation ...[skrátené, 315 znakov]
[sb2_error] starbound.log.4:175: [22:43:57.358] [Error] Could not apply patch from file /items/materials/fudarkornateflooring.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply op ...[skrátené, 322 znakov]
[sb2_error] starbound.log.4:176: [22:43:57.363] [Error] Could not apply patch from file /items/materials/honey/goldensand.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.4:177: [22:43:57.363] [Error] Could not apply patch from file /items/materials/dollhousepillar.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operati ...[skrátené, 317 znakov]
[sb2_error] starbound.log.4:178: [22:43:57.365] [Error] Could not apply patch from file /items/materials/honey/beesilkwallpaper.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply  ...[skrátené, 324 znakov]
[sb2_error] starbound.log.4:179: [22:43:57.369] [Error] Could not apply patch from file /items/materials/furawornatewall.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operati ...[skrátené, 317 znakov]
[sb2_error] starbound.log.4:180: [22:43:57.370] [Error] Could not apply patch from file /items/materials/honey/goldenwoodbridge.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply  ...[skrátené, 324 znakov]
[sb2_error] starbound.log.4:181: [22:43:57.374] [Error] Could not apply patch from file /items/materials/fudarkornatewood.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.4:182: [22:43:57.374] [Error] Could not apply patch from file /items/materials/honey/goldenwood.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.4:183: [22:43:57.376] [Error] Could not apply patch from file /items/materials/dollhousewindow1.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.4:184: [22:43:57.379] [Error] Could not apply patch from file /items/materials/fudynastfence.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation ...[skrátené, 315 znakov]
[sb2_error] starbound.log.4:185: [22:43:57.380] [Error] Could not apply patch from file /items/materials/fulightornatewood.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply opera ...[skrátené, 319 znakov]
[sb2_error] starbound.log.4:186: [22:43:57.383] [Error] Could not apply patch from file /items/materials/fulightwoodenwindow2.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply op ...[skrátené, 322 znakov]
[sb2_error] starbound.log.4:187: [22:43:57.386] [Error] Could not apply patch from file /items/materials/dollhousewood2.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operatio ...[skrátené, 314 znakov]
[sb2_error] starbound.log.4:188: [22:43:57.386] [Error] Could not apply patch from file /items/materials/fusewerpipe.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation t ...[skrátené, 313 znakov]
[sb2_error] starbound.log.4:189: [22:43:57.390] [Error] Could not apply patch from file /items/materials/honey/honeystone.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.4:190: [22:43:57.390] [Error] Could not apply patch from file /items/materials/fudarkfullwood1.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operati ...[skrátené, 317 znakov]
[sb2_error] starbound.log.4:191: [22:43:57.396] [Error] Could not apply patch from file /items/materials/fuslopedhazard.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operatio ...[skrátené, 316 znakov]
[sb2_error] starbound.log.4:192: [22:43:57.397] [Error] Could not apply patch from file /items/materials/avalistairs.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation t ...[skrátené, 313 znakov]
[sb2_error] starbound.log.4:193: [22:43:57.400] [Error] Could not apply patch from file /items/materials/fuheavypipe.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation t ...[skrátené, 313 znakov]
[sb2_error] starbound.log.4:194: [22:43:57.401] [Error] Could not apply patch from file /items/materials/wastestone.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation to ...[skrátené, 312 znakov]
[sb2_error] starbound.log.4:195: [22:43:57.405] [Error] Could not apply patch from file /items/materials/dollhousewindow2.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.4:196: [22:43:57.405] [Error] Could not apply patch from file /items/materials/avalicable.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation to ...[skrátené, 312 znakov]
[sb2_error] starbound.log.4:197: [22:43:57.407] [Error] Could not apply patch from file /items/materials/unrefineddacite.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operati ...[skrátené, 317 znakov]
[sb2_error] starbound.log.4:198: [22:43:57.411] [Error] Could not apply patch from file /items/materials/retexaetherdustpillar.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply o ...[skrátené, 323 znakov]
[sb2_error] starbound.log.4:199: [22:43:57.412] [Error] Could not apply patch from file /items/materials/furawornatetiles.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.4:200: [22:43:57.416] [Error] Could not apply patch from file /items/materials/unrefinedgabbro.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operati ...[skrátené, 317 znakov]
[sb2_error] starbound.log.4:201: [22:43:57.416] [Error] Could not apply patch from file /items/materials/slime2material.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operatio ...[skrátené, 316 znakov]
[sb2_error] starbound.log.4:202: [22:43:57.421] [Error] Could not apply patch from file /items/materials/bleachedbonematerial.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply op ...[skrátené, 322 znakov]
[sb2_error] starbound.log.4:203: [22:43:57.421] [Error] Could not apply patch from file /items/materials/unrefinedmudstone.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply opera ...[skrátené, 319 znakov]
[sb2_error] starbound.log.4:204: [22:43:57.426] [Error] Could not apply patch from file /items/materials/unrefinedgneiss.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operati ...[skrátené, 317 znakov]
[sb2_error] starbound.log.4:205: [22:43:57.426] [Error] Could not apply patch from file /items/materials/dollhousecrosshatch.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply ope ...[skrátené, 321 znakov]
[sb2_error] starbound.log.4:206: [22:43:57.429] [Error] Could not apply patch from file /items/materials/fulightornateflooring.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply o ...[skrátené, 323 znakov]
[sb2_error] starbound.log.4:207: [22:43:57.433] [Error] Could not apply patch from file /items/materials/futreatedfullwood1.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply oper ...[skrátené, 320 znakov]
[sb2_error] starbound.log.4:208: [22:43:57.434] [Error] Could not apply patch from file /items/materials/fulightornatetiles.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply oper ...[skrátené, 320 znakov]
[sb2_error] starbound.log.4:209: [22:43:57.438] [Error] Could not apply patch from file /items/materials/copperwindowlit.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operati ...[skrátené, 317 znakov]
[sb2_error] starbound.log.4:210: [22:43:57.439] [Error] Could not apply patch from file /items/materials/unrefinedandesite.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply opera ...[skrátené, 319 znakov]
[sb2_error] starbound.log.4:211: [22:43:57.445] [Error] Could not apply patch from file /tiles/materials/fumonasterywall.material.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 317 znakov]
[sb2_error] starbound.log.4:212: [22:43:57.445] [Error] Could not apply patch from file /items/materials/fudynastornateflooring.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply  ...[skrátené, 324 znakov]
[sb2_error] starbound.log.4:213: [22:43:57.445] [Error] Could not apply patch from file /items/materials/dollhousewood.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation ...[skrátené, 315 znakov]
[sb2_error] starbound.log.4:214: [22:43:57.450] [Error] Could not apply patch from file /items/materials/fulightfullwood1.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.4:215: [22:43:57.451] [Error] Could not apply patch from file /items/materials/unrefinedgritstone.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply oper ...[skrátené, 320 znakov]
[sb2_error] starbound.log.4:216: [22:43:57.454] [Error] Could not apply patch from file /items/materials/stickyslime.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation t ...[skrátené, 313 znakov]
[sb2_error] starbound.log.4:217: [22:43:57.455] [Error] Could not apply patch from file /items/materials/honey/honeycrystalblock.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply ...[skrátené, 325 znakov]
[sb2_error] starbound.log.4:218: [22:43:57.456] [Error] Could not apply patch from file /items/materials/brittlemetal.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation  ...[skrátené, 314 znakov]
[sb2_error] starbound.log.4:219: [22:43:57.462] [Error] Could not apply patch from file /tiles/materials/honey/goldenglass/goldenglass.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not ...[skrátené, 331 znakov]
[sb2_error] starbound.log.4:220: [22:43:57.462] [Error] Could not apply patch from file /items/materials/retexwallcables.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operati ...[skrátené, 317 znakov]
[sb2_error] starbound.log.4:221: [22:43:57.465] [Error] Could not apply patch from file /items/materials/fudynastornatewood.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply oper ...[skrátené, 320 znakov]
[sb2_error] starbound.log.4:222: [22:43:57.469] [Error] Could not apply patch from file /items/materials/retexredsandstone.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply opera ...[skrátené, 319 znakov]
[sb2_error] starbound.log.4:223: [22:43:57.469] [Error] Could not apply patch from file /items/materials/copperwindowdim.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operati ...[skrátené, 317 znakov]
[sb2_error] starbound.log.4:224: [22:43:57.474] [Error] Could not apply patch from file /items/materials/fudarkornatetiles.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply opera ...[skrátené, 319 znakov]
[sb2_error] starbound.log.4:225: [22:43:57.474] [Error] Could not apply patch from file /tiles/materials/honey/goldenplanks/goldenplank.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could no ...[skrátené, 332 znakov]
[sb2_error] starbound.log.4:226: [22:43:57.477] [Error] Could not apply patch from file /items/materials/futreatedwoodenwindow1.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply  ...[skrátené, 324 znakov]
[sb2_error] starbound.log.4:227: [22:43:57.478] [Error] Could not apply patch from file /items/materials/violiumcrystal.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operatio ...[skrátené, 316 znakov]
[sb2_error] starbound.log.4:228: [22:43:57.483] [Error] Could not apply patch from file /items/materials/avaliplatform.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation ...[skrátené, 315 znakov]
[sb2_error] starbound.log.4:229: [22:43:57.483] [Error] Could not apply patch from file /items/materials/fustomachblock.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operatio ...[skrátené, 316 znakov]
[sb2_error] starbound.log.4:230: [22:43:57.487] [Error] Could not apply patch from file /items/materials/furawornatewood.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operati ...[skrátené, 317 znakov]
[sb2_error] starbound.log.4:231: [22:43:57.487] [Error] Could not apply patch from file /items/materials/furawornateflooring.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply ope ...[skrátené, 321 znakov]
[sb2_error] starbound.log.4:232: [22:43:57.491] [Error] Could not apply patch from file /items/materials/redhotcobblestone.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply opera ...[skrátené, 319 znakov]
[sb2_error] starbound.log.4:233: [22:43:57.491] [Error] Could not apply patch from file /items/materials/woodenwindow1lit.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.4:234: [22:43:57.494] [Error] Could not apply patch from file /items/materials/fudynastornatetiles.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply ope ...[skrátené, 321 znakov]
[sb2_error] starbound.log.4:235: [22:43:57.495] [Error] Could not apply patch from file /items/materials/fudarkornatewall.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.4:236: [22:43:57.497] [Error] Could not apply patch from file /items/materials/unrefinedlimestone.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply oper ...[skrátené, 320 znakov]
[sb2_error] starbound.log.4:237: [22:43:57.500] [Error] Could not apply patch from file /items/materials/fulightornatewall.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply opera ...[skrátené, 319 znakov]
[sb2_error] starbound.log.4:238: [22:43:57.503] [Error] Could not apply patch from file /items/materials/slimeshipsupport.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.4:239: [22:43:57.504] [Error] Could not apply patch from file /items/materials/retexironpipe.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation ...[skrátené, 315 znakov]
[sb2_error] starbound.log.4:240: [22:43:57.506] [Error] Could not apply patch from file /items/materials/futreatedwoodenwindow2.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply  ...[skrátené, 324 znakov]
[sb2_error] starbound.log.4:241: [22:43:57.508] [Error] Could not apply patch from file /items/materials/unrefinedconglomerate.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply o ...[skrátené, 323 znakov]
[sb2_error] starbound.log.4:242: [22:43:57.510] [Error] Could not apply patch from file /items/materials/fulightfence.matitem.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation  ...[skrátené, 314 znakov]
[sb2_error] starbound.log.4:243: [22:43:57.535] [Error] Could not apply patch from file /tiles/materials/fumonasteryroofing.material.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply ope ...[skrátené, 320 znakov]
[sb2_error] starbound.log.4:244: [22:43:57.637] [Error] Could not apply patch from file /tiles/materials/brittlejunk.material.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation  ...[skrátené, 314 znakov]
[sb2_error] starbound.log.4:245: [22:43:57.706] [Error] Could not apply patch from file /tiles/materials/retexwallcables.material.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 318 znakov]
[sb2_error] starbound.log.4:246: [22:43:57.768] [Error] Could not apply patch from file /tiles/materials/fumonasteryflooring.material.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply op ...[skrátené, 321 znakov]
[sb2_error] starbound.log.4:247: [22:43:57.788] [Error] Could not apply patch from file /tiles/materials/brittlemetal.material.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operation ...[skrátené, 315 znakov]
[sb2_error] starbound.log.2:122: [14:03:23.236] [Error] Could not apply patch from file /objects/outpost/techlab/techlabscientist.object.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply ...[skrátené, 337 znakov]
[sb2_error] starbound.log.2:127: [14:03:24.396] [Error] Could not apply patch from file /npcs/dungeon/aviantomb/tombguard.npctype.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 317 znakov]
[sb2_error] starbound.log.2:128: [14:03:24.484] [Error] Could not apply patch from file /npcs/dungeon/aviantemple/templeguard.npctype.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply op ...[skrátené, 321 znakov]
[sb2_error] starbound.log.2:131: [14:03:24.777] [Error] Could not apply patch from file /objects/outpost/shipyardwelding/shipyardwelding.object.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could no ...[skrátené, 344 znakov]
[sb2_error] starbound.log.1:243: [17:52:37.379] [Error] Exception while invoking lua function 'button5'. (LuaException) Error code 2, [string "/objects/sb2_test_terminal/sb2_test_terminal...."]:49: attempt to index a nil value (global '_G')
    stack traceback:
    	[C]: in metamethod '__index'
    	[string "/objects/sb2_test_terminal/sb2_test_terminal...."]:49: in upvalue '_callGlobal'
    	[string "/objects/sb2_test_terminal/sb2_test_terminal...."]:109: in function <[string "/objects/sb2_test_terminal/sb2_test_terminal...."]:106>
[sb2_error] starbound.log:121: [18:08:35.676] [Error] Could not apply patch from file /objects/outpost/techlab/techlabscientist.object.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply ...[skrátené, 337 znakov]
[sb2_error] starbound.log:129: [18:08:36.219] [Error] Could not apply patch from file /objects/outpost/shipyardwelding/shipyardwelding.object.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could no ...[skrátené, 344 znakov]
[sb2_error] starbound.log:130: [18:08:36.222] [Error] Could not apply patch from file /npcs/dungeon/aviantomb/tombguard.npctype.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply operat ...[skrátené, 317 znakov]
[sb2_error] starbound.log:131: [18:08:36.267] [Error] Could not apply patch from file /npcs/dungeon/aviantemple/templeguard.npctype.patch in source: ..\mods\sb2_fu_cs.  Caused by: (JsonPatchException) Could not apply patch to base. (JsonPatchException) Could not apply op ...[skrátené, 321 znakov]
[sb2_error] starbound.log:294: [18:10:17.338] [Error] Exception caught loading asset: /sb2_nonexistent_probe_path.config, (AssetException) Could not read JSON asset /sb2_nonexistent_probe_path.config
```

## Počty riadkov podľa tagu

- `SB2_TERMINAL`: 30
- `SB2_TEST_Q1`: 35
- `SB2_TEST_Q1_XW`: 19
- `SB2_TEST_Q2`: 51
