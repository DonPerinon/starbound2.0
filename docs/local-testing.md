# Lokálne testovanie v Starbounde

Starbound beží iba na počítači autora. Agenti hru nespustia, preto je celý
in-game test postavený tak, aby šiel na pár príkazov a výsledok sa dal poslať späť
ako text z logu. Všetko riadi `tools/local_dev.py` z koreňa repozitára.

## 0. Príprava (raz)

Potrebné: Starbound (Steam alebo GOG), Frackin' Universe (Workshop alebo klon
v `mods/FrackinUniverse`), Python 3.8+, tento repozitár naklonovaný lokálne.

```
python3 tools/local_dev.py where
```

Vypíše, čo našiel: inštaláciu hry, `mods/`, log, `asset_unpacker` a FU. Ak hru
nenájde, pridaj `--starbound <cesta>` alebo nastav `SB2_STARBOUND_DIR`.

## 1. Inštalácia modov

```
python3 tools/local_dev.py install
```

Do `mods/` vytvorí symlinky `sb2` (hlavný mod), `sb2_q1_q2_storage_test` a
`sb2_q3_merchant_price_test` (prototypy) a `sb2_fu_cs` (český preklad FU, patche sa
vygenerujú z tabuľky priamo pri inštalácii; vynechať sa dá `--no-fu-cs`). Symlink znamená, že `git pull` v repozitári
rovno mení mod, stačí reštart hry. Ak symlinky nejdú (niektoré Windows disky),
použi `install --copy` a po každom pulle ho zopakuj.

Odinštalovanie: `python3 tools/local_dev.py uninstall` (maže iba to, čo nástroj vytvoril).

## 2. M0: prototypy Q1/Q2 a Q3

Postup je v `prototypes/q1_q2_storage_test/README.md` a
`prototypes/q3_merchant_price_test/README.md`. Skrátene:

1. Spusť hru, načítaj save, choď na loď aj na planétu, počkaj ~1 min.
2. Q3: otvor ľubovoľného obchodníka (vanilla aj FU), pozri tooltip a ceny.
3. Ukonči hru a spusti:

```
python3 tools/local_dev.py log
```

Vypíše iba riadky s `[SB2`, `sb2_` a chyby, plus súhrn počtov Q1/Q2/Q3. Celý výstup
pošli agentovi (vlož do chatu). Ak je výstup prázdny, mod sa nenačítal, pošli
`python3 tools/local_dev.py log --all | tail -200`.

Čo z logu rozhodne: universe backend (4.2 economy docu), či idú súbory,
tvar merchant hooku, kde beží day tick. Viď `docs/economy-system.md` 6.5 a Q3 README.

### Výsledky z logu jedným príkazom

Po teste (hra ukončená) namiesto ručného prepisu:

```
python3 tools/local_dev.py results [--log <súbor>] [--since <čas>|all] [--json] [--out <priečinok>] [--force]
```

Bez `--log` číta log forku `~/sb2_engine/logs/starbound.log` (alebo `$SB2_ENGINE_DIR/logs`), ak existuje, inak
Steam `storage/starbound.log`. Najprv vypíše **bloky checklistu** `docs/in-game-test-checklist.md` (viď
„Vyhodnotenie“ tam), potom M0/M3 nižšie.

Prečíta `starbound.log` aj rotované `starbound.log.1..N` (od najstaršieho), vyberie riadky
`[SB2_TEST_Q1]`, `[SB2_TEST_Q1_XW]`, `[SB2_TEST_Q2]`, `[SB2_TEST_Q3]`, `[SB2_TERMINAL]`,
`[SB2_MARKET]`, `[SB2_MARKET_PANE]`, `[SB2_I18N]` a `[Error]` riadky s `sb2_`, `/objects/sb2`,
`sb2_fu_cs` alebo `Failed to find callback`. Každému kroku (Q1 size sweep, nil, LOGTRUNC, cross-world
kroky 1-4 a scope, Q2 assetJson/io/chunky/reload, cleanup, Q3b, M3 Seed demo, chyby terminálu, i18n)
priradí PASS / FAIL / NOT RUN podľa kritérií v README prototypov a v
`docs/tasks/local-agent-m0-m3.md`; kde kritérium nie je v logu (Q3a/Q3c, font, stĺpce, Q3d) alebo
je nedefinované, dá `NEEDS REVIEW` a surové hodnoty. Ak je v logu viac behov, použije posledný.

Výstup: `prototypes/results/m0_m3_results.md` (človek, s úryvkami z logu pri každom kroku) a
`m0_m3_results.json` (`schema_version` 1). Existujúce súbory neprepíše: pridá časovú príponu
(`m0_m3_results_YYYYMMDD-HHMMSS.*`), prepis iba s `--force`. Ak log chýba alebo neobsahuje
žiadny SB2 riadok, skončí chybou. Test samotného nástroja: `python3 tools/test_collect_results.py`.

## 3. M3: terminál sb2_market

Pri prvom položení terminálu beží kontrola závislosti na FU. Ak v logu vidíš `[SB2] FATAL: missing hard dependency: FrackinUniverse`, hra FU nenačítala (alebo FU presunul všetky súbory z `mod/configs/sb2_dependencies.config`); pošli ten riadok.

1. `/admin`, potom `/spawnitem sb2_market`, polož objekt, stlač E.
2. Očakávaný stav: „Táto stanica ešte nemá trhový stav“ (po prepnutí jazyka tlačidlom vpravo dole).
3. Klikni **Seed demo**. Očakávané: 3 riadky, deň 3, v stavovom riadku raz
   `test fontu: čšťžľĺôäéíý` (sk) alebo `ěščřžýáíéůú` (cs).
4. Klikni na riadok s corefragment: dôvody obsahujú „+30% Blokáda Apex“.
5. Prepni filtre kategórií, „Len zmenené“, jazyk EN → SK → CS → EN.

Pošli: (a) čo sa zobrazilo v teste fontu, znaky alebo štvorčeky; (b) screenshot
terminálu (zarovnanie stĺpcov, known issue P2); (c) výstup `local_dev.py log`.

## 4. T1: extrakcia FU textov pre český preklad

```
python3 tools/local_dev.py unpack-fu          # asset_unpacker na FU contents.pak -> ../fu_unpacked
python3 tools/local_dev.py extract-fu         # vytvorí translations/fu_cs.json
```

Rozbalené FU má ~1 GB, nechaj ho mimo repozitára (default `../fu_unpacked`).
Tabuľku `translations/fu_cs.json` commitni alebo pošli. Z nej agent vyrobí
prvý balík prekladov (fáza T1, názvy itemov) a patche sa generujú:

```
python3 tools/local_dev.py install-fu-cs      # vygeneruje patche z tabuľky (aj draft) a nalinkuje mod_fu_cs do mods/
```

Postup a pravidlá prekladu: `docs/fu-translation-cs.md`.

## 5. Statická kontrola kompatibility s enginom

Lua testy bežia v čistom Lua a nezachytia chyby špecifické pre Starbound (KI-001, KI-010..KI-013).
Pred každou inštaláciou do hry spusti:

```
python3 tools/check_engine_compat.py
python3 tools/test_check_engine_compat.py   # testy samotného checkera
```

Kontroluje `mod/`, `prototypes/q1_q2_storage_test`, `prototypes/q3_merchant_price_test` (a v `mod_fu_cs/`
iba cesty k assetom):

- `API`: volanie `root.`/`world.`/`sb.`/... funkcie, ktorá nie je vo vanilla Starbound (zoznam
  `tools/engine_api_vanilla.json`, zostavený z vanilla skriptov; OpenStarbound-only veci ako `world.id`
  alebo `root.assetExists` sú chyba, ak nie sú strážené `type(x.fn) == "function"` (vtedy INFO)).
- `GLOBAL`: použitie `_G` bez `local _G = _G or _ENV` pred prvým použitím.
- `ASSET`: cesta k assetu, ktorá neexistuje v modi, vanilla ani FU.
- `PANE`: callback widgetu chýba v `scriptWidgetCallbacks` (chyba); uvedený callback nie je globálna funkcia (varovanie).

Cesty k rozbaleným assetom: `--vanilla`, `--fu` alebo `SB2_VANILLA_DIR`, `SB2_FU_DIR` (default
`C:/Users/rasti/sb_vanilla_unpacked`, `C:/Users/rasti/fu_unpacked`). Výstupný kód: 0 v poriadku, 1 chyby,
2 niektoré kontroly boli preskočené (chýba rozbalený strom). Zámerné sondy (napr. čítanie neexistujúceho
assetu) sa umlčia komentárom `sb2-compat-ignore` na tom istom riadku. Zoznam API sa pregeneruje
`python3 tools/check_engine_compat.py --build-allowlist`.

## 6. Čo poslať späť po každom teste

- Výstup `python3 tools/local_dev.py log` (text, nie screenshot).
- Pri UI testoch aj screenshot.
- Verzia FU (`mods/FrackinUniverse/_metadata` alebo Workshop stránka) pri prvom teste.

## 7. Test plan: M5 host glue (ekonomika beží v hre, variant S-B)

Hra nesmie bežať počas `local_dev.py install`. Spusti cez Steam (FU musí byť načítané).
Log: `python3 tools/local_dev.py log` (riadky `[SB2]`).

Čo je nové: player skript `sb2_economy_host` (patch `mod/player.config.patch`, `genericScriptContexts.sb2_host`)
drží universe + frakcie v player property, posúva odohraný čas (1 ekonomický deň = 1800 s hrania),
a na svete s terminálom posiela agentovi (objekt `sb2_market`, unique id `sb2_station_agent`) denné doručenia.

1. Načítaj postavu. V logu pri vstupe do sveta čakaj:
   - nová postava: `[SB2] host: new universe <uid>` a `[SB2] host: running, uid <uid>, day 0, 0 stations`,
   - existujúca ekonomika: `[SB2] host: running, uid <uid>, day N, K stations`.
   Ak namiesto toho vidíš `[SB2] P0 host: ...`, host je zastavený a nič nezapisuje; pošli log.
2. Polož `sb2_market` (spawnitem) na svet, otvor terminál. V logu: `[SB2_MARKET] ...` bez chýb.
   Terminál ukáže „Táto stanica ešte nemá trhový stav...“; v logu do pár sekúnd
   `[SB2] host: station <id> registered (human)` a po doručení
   `[SB2_MARKET] [SB2] agent <id>: market state created at day 0 (3 items)` a
   `[SB2] host: station <id> delivered, day 0 (trade 0, events 0, advanced 0)`.
   Terminál sa po ~6 s sám obnoví (max 3x), potom stlač Obnoviť: tabuľka má 3 položky,
   spodný riadok ukáže „Ekonomika: deň 0, posledná dodávka deň 0“.
3. Počkaj/hraj 30 minút (alebo admin: dočasne zníž `tick_realtime_seconds` v `mod/configs/sb2_economy.config`
   na 60 pred inštaláciou): v logu `[SB2] host: day 1 (ran 1, skipped 0, convoys 0, clock 1800 s)` a pri
   najbližšom hello (do 30 s, ak si na svete so stanicou) `station <id> delivered, day 1 (... advanced 1)`.
   Terminál po Obnoviť: „Ekonomika: deň 1, posledná dodávka deň 1“.
4. Reload: ulož, ukonči hru, spusti, načítaj postavu: `running ... day 1, 1 stations` (nie `new universe`), stav sa nestratil.
   Toto overí aj, či property prežijú reload (R-RELOAD, doteraz netestované).
5. Dva svety: polož terminál aj na druhom svete, otvor ho, vráť sa na prvý. Od druhého dňa v logu
   `convoys N` a doručenia s `trade N` > 0; záložka Frakcie ukáže reálny stav (nie demo), ak je stanica zaregistrovaná.
6. Admin: tlačidlo Seed demo stále funguje (zapíše demo stav pod uid kľúč, host ho pri ďalšej dodávke posunie na aktuálny deň).
7. Odolnosť: (a) pri novej postave bez patchu (vymaž `player.config.patch` z inštalácie) terminál ukáže
   „Ekonomický hostiteľ nebeží (statický režim)“ a log `host register failed`; (b) počas čakania na doručenie
   opustiť svet (warp) nie je chyba: v logu najviac `warning: ... timed out`, doručenie sa zopakuje a duplicitu
   zahodí (`duplicate delivery ... ignored`).

Očakávané chyby, ktoré netreba hlásiť: `no station agent on this world` (svet bez terminálu), jednorazové
`station <id> is not registered in the economy, open its terminal`.

Pošli: log (`[SB2]` riadky), či stav prežil reload (krok 4), či sa uid/stav zhodujú medzi sedeniami, screenshot terminálu.

## Ďalší krok

Keď bude Remote Control zdieľať priečinok repozitára z tohto počítača, agent spustí
`local_dev.py` sám (inštalácia, log, extrakcia). Spustenie hry a klikanie v nej
ostáva na autorovi.

## Smoke test bez hry (headless server, 2026-12-31)

`python tools/smoke_server.py` spustí `starbound_server.exe` forku z `C:\Users\rasti\sb2_engine` s našimi modmi
a všetkými Workshop modmi, s **vlastným dočasným úložiskom** (save hráča sa nemení), počká, kým ekonomika na
serveri prejde do stavu `running` (~2–3 min, vrátane 120 s okna na migráciu), a vypíše:
- riadky `[SB2*]` (čeština onLoad, host, denník, prvý denný krok),
- chyby a varovania nášho modu (exit 1, ak nejaké sú),
- cudzie chyby (iné mody, FU, vanilla) iba informatívne.

Nespustí sa, keď beží hra alebo iný server. Neotvára svety (nie je klient), takže skripty objektov a obchodníkov
neoverí; tie stále treba v hre. Spustiť po každej inštalácii do `sb2_engine` pred tým, než autor spustí hru.
