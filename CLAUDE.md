# Starbound 2.0 – FU Extension Mod

## Čo je tento projekt
Fanúšikovská nadstavba pre Starbound + Frackin' Universe, ktorá premieňa galaxiu z kulisy na živý systém:
- **Living Economy** – dynamické ceny podľa supply/demand, NPC konvoje, špecializácia planét
- **Faction Influence** – sféry vplyvu, dynamické vojny/aliancie z mechaník
- **Tactical Space Combat** – modulárne lode, real-time 2D combat, boarding akcie
- **Emergent Storytelling** – príbeh vzniká z interakcie systémov, nie zo skriptov
- **FU-Native Integration** – vrstva NAD FU, nie paralelný svet

## Cieľová skupina (poradie dôležitosti)

0. **Autor + jeho co-op skupinka (primárny používateľ, rozhodnutie 2026-12-12)** – 2-8 kamarátov, jeden hostiteľ, všetci na rovnakom engine (fork OpenStarboundu); mod sa stavia pre nich, komunita je bonus
1. **FU Veterán (primárny profil pre hĺbku mechaník)** – 200+ hodín v FU, hľadá hĺbku a komplexitu, chce learning curve XY hodín, ocení mechaniku ktorú trvá pochopiť
2. **Strategy fanúšik (sekundárny)** – Stellaris/X4 hráč, chce politickú mapu a konsekvencie
3. **Trader/builder (terciárny)** – arbitrage, podnikanie, vizuálny progress
4. **Co-op skupinka (paralelný profil)** – 2-8 kamarátov zdieľa galaxiu, eventual consistency

## Kľúčové design principles

### Transparent depth
Mechaniky sú hlboké (8+ vrstiev), ale efekty sú **vždy čitateľné**. Hráč nemá hádať ČO sa deje, len AKO to využiť. Cena ukazuje dôvod ("+30% blokáda Apexov"). Frakčná AI je transparentná. Inšpirácia: Factorio, Stellaris (nie Dwarf Fortress).

### Learning curve is a feature
XY hodín na pochopenie systému je **správny dizajn**, nie bug. FU veterán to ocení. Žiadne hand-holding tutoriály.

### FU compatibility first
Mod nikdy nepretvára FU mechaniky, iba ich rozširuje. Ak FU funkciu má, použijeme ju. Patche cez JSON (RFC 6902), runtime hooks namiesto statických prepisov.

### SP-first, co-op compatible
Primárny dizajn pre singleplayer. Co-op (2-8 hráčov, trust-based) funguje s eventual consistency. **Out of scope: persistent 24/7 servery, PvP-zamerané mechaniky.**

### Performance over features
Cieľ <1ms per entity tick je tvrdý strop. Feature ktorá ho prekročí sa redesignuje alebo zahodí. Lazy evaluation – výpočty pri zmenách, nie každý frame.

### Systémy aj obsah (vanilla-like)
Mod robí aj vlastný obsah (bossovia, predmety, questy, lokácie), pokojne veľa, ale v štýle a sile vanilla/FU; obsah sa viaže na systémy modu. Viď `docs/vision.md` (rozhodnutie 2026-12-13).

### Data-driven content
Nový content (komodity, frakcie, lode) cez JSON, nie Lua. Schema versioning od dňa 1. Modderi môžu rozširovať bez forku.

### No silent failures
Mod radšej crashne s jasnou error message než tichý data corruption. Backup pred risky migrations.

### Design before code
Každý netriviálny systém má design doc v `docs/` skôr ako vznikne Lua kód.

## Technický stack
- **Lua 5.1** (Starbound engine používa Lua 5.1, NIE novší!)
- **JSON** pre konfigy a content
- **Sprites**: PNG, paleta a štýl Starbound (16x16 alebo násobky)
- **Dependencia**: Frackin' Universe (tvrdá, nie optional)
- **Engine**: cieľový engine je **vlastný fork OpenStarboundu** (rozhodnutie 2026-12-12, `docs/vision.md` sekcia Engine, plán `docs/engine-fork.md`); fork je náš engine, zmeny môžu byť hlboké a herná logika smie ísť do C++, keď to prinesie hodnotu (simulácia galaxie, universe tick, cenový model, sieťové zrkadlenie), upstream PR je voliteľný; obsah ostáva data-driven JSON, UI a pravidlá v Lua 5.1; každá engine zmena má riadok v `docs/engine-fork.md` sekcii 3 a test; vanilla Starbound 1.4.4 nie je podmienka

## Frakčná AI (incremental)
- **v0.1**: pure rules-based (quick & dirty)
- **v0.5**: + utility AI vrstva
- **v1.0**: + personality modifiers (Aggressor, Trader, Isolationist, Opportunist, Defender)
- **v2.0+**: goals/agendas, inter-faction memory
- **Out of scope**: LLM-driven dialogue, ML, neural networks

## Modding philosophy (incremental platform)
- **v0.1**: data-driven JSON, repo open-source
- **v0.5**: docs/MODDING.md, stable schemas, example extension mod
- **v1.0**: public Lua hooks pre tretie strany
- **Pravidlá od dňa 1**: data v JSON / logika v Lua, schema versioning, repo verejný (GitHub)

## Stability standards
- **No silent data corruption** – ak môže byť save poškodený, radšej crash
- **Schema versioning** v každom perzistent JSON-e (`version: 1` pole)
- **Backup before risky migrations** pri major verziách
- **KNOWN_ISSUES.md** v repo, transparentné
- **Bug klasifikácia P0-P3**:
  - P0 = save corruption / crash / mod uchne hru → fix do 7 dní
  - P1 = feature nefunguje, edge case crash → next update
  - P2 = misbehavior, UI bugy, balance → keď bude čas
  - P3 = cosmetic, typos → keď sa narazí

## Konvencie kódu

### Naming
- Lua súbory: `snake_case.lua`
- JSON itemy: `itemname.item`, `itemname.object`
- Patche: `original_path.config.patch`
- Lua funkcie: `camelCase`
- Lua premenné: `snake_case`
- Mod prefix: `sb2_` pre všetky vlastné identifikátory (napr. `sb2_economy_tick`)

### Priečinky
- `mod/scripts/` – nová Lua logika
- `mod/items/` – nové itemy
- `mod/objects/` – nové objekty (markety, terminály)
- `mod/patches/` – patche existujúcich FU/vanilla súborov
- `mod/configs/lang/` – jazykové balíky (en, sk, cs)
- `mod_fu_cs/` – companion mod, generované patche českého prekladu FU
- `tools/fu_i18n/` – extraktor textov FU a generátor patchov
- `docs/` – design dokumenty

### Patternové pravidlá
- Žiadne hardcoded stringy (lokalizácia friendly)
- Žiadne hardcoded factions/items (data-driven)
- `try/catch` pri load logike (no silent failures)
- Komentuj public funkcie ako "stable API" alebo "internal"

## Out of scope (globálne)
- 3D vesmírny combat (ostávame 2D)
- Prepisovanie FU balance (ceny, recepty, damage existujúcich itemov)
- RTS mikromanažment flotíl (výber lodí myšou, rozkazy každej lodi v reálnom čase); povolená je flotila firmy so strategickými rozkazmi z veliteľského pultu, počet lodí rastie s mocou firmy, výsledky počíta galaxia s čitateľnými dôvodmi a hráč sa môže do boja pripojiť osobne (rozhodnutie 2026-12-31, návrh `docs/player-power.md`)
- LLM-driven NPC dialogue, ML, neural networks
- Persistent MMO-style servery, stovky hráčov
- PvP-zamerané mechaniky
- Steam Workshop integrácia (distribúcia je GitHub release engine fork + mody; Workshop iba pre prípadnú vanilla podmnožinu)
- Engine od nuly, vlastná fyzika a shadery (fork OpenStarboundu je v rozsahu, viď Engine)
- Telemetria, mikrotransakcie, externé sieťové volania
- Vanilla Starbound bez FU (FU je tvrdá závislosť)

## Aktuálny stav projektu
- **Fáza**: stabilizácia na vlastnom forku (hlavná slučka overená v hre 2026-12-31): ekonomika v universe skripte servera (`sb2_universe_host`, denný krok, mod storage 32 MiB F34), ceny u obchodníkov FU (M6, F1), automatické stanice, konvoje s rizikom a stratami, výrobné reťazce, co-op zrkadlo (F4), denník udalostí (v hlavnom mod storage), terminál so záložkami Trh/Graf/Reťazec/Frakce/Konvoje/Deník/Zakázky, zmluvy na dodávky, reputácia, colnica a pašovanie (fáza A), klebety (sonda a súhrn príchodu), mapa galaxie P0/P1, elektrická sieť F17 s monitorom, kvapaliny F19 a silové polia F20 s testovacími objektmi, bossovia a bounty v0.5, spoločná firma, mocnosť hráčov P0 + P1 (vlastnené stanice, clo, reakcie frakcií), teraformácia T1, Galaktický almanach (Výhľad), obsah C0 + C1 (NPC frakcií, vlajky, licencie, tranzitné priepisy), in-game sondy pre útok na stanicu a dobytie planéty (`/sb2 probe`); všetko vo vetvách `claude/release-main` (mod) a `sb2/dev` → `sb2/release-main` (fork), nič v `main`; väčšina netestovaná v hre (checklist `docs/in-game-test-checklist.md`)
- **Aktívny systém**: in-game test mocnosti hráčov P1 a sond `/sb2 probe` (checklist blok 22 a sondy útoku / dobytia); návrhy útok na stanicu v1.1 (`docs/station-assault.md`) a dobytie planéty (`docs/planet-conquest.md`) schválené, engine F64 (uspatie entít), F66 (záloha sveta) zlúčené vo forku, F68 (zoznam dungeonov) vo fork PR
- **Hotové moduly**: jadro (`sb2_util`, `sb2_config`, `sb2_prng`, `sb2_storage`, `sb2_migrations`, `sb2_history_storage`, `sb2_i18n`, `sb2_fu_check`, `sb2_commands`, `sb2_diag`, `sb2_world_diag*`, `sb2_budget`), ekonomika (`sb2_economy_*`, `sb2_pricing`, `sb2_market_*`, `sb2_station`, `sb2_supply`, `sb2_chains`, `sb2_trade_flow`, `sb2_trade_report`, `sb2_convoy_*`, `sb2_price_history`, `sb2_price_graph*`), host a stanice (`sb2_universe_*`, `sb2_host_*`, `sb2_station_agent`, `sb2_agent_*`, `sb2_auto_station`, `sb2_mirror`), obchodníci (`sb2_merchant_*`), frakcie (`sb2_faction_*`), zmluvy (`sb2_contract_*`), reputácia (`sb2_rep_*` vrátane `sb2_rep_outbox`), pašovanie (`sb2_contraband`, `sb2_customs_*`, `sb2_smuggling_host`), denník a klebety (`sb2_event_*`, `sb2_eventlog_view`, `sb2_gossip*`, `sb2_visit_summary`), mapa (`sb2_map_layers`, `sb2_map_tooltip`, `sb2_map_marks`), almanach (`sb2_almanac*`), firma (`sb2_company*`), obsah (`sb2_content_items`, `sb2_presence*`), teraformácia (`sb2_terraform*`, `sb2_tf_*`), kvapaliny a polia (`sb2_fluid_*`, `sb2_field_view`, `sb2_machine`), sondy (`sb2_asl_*`, `sb2_site_survey`, `sb2_escort_probe*`), sieť (`sb2_grid_*`, shim `scripts/sb2_grid/`), bossovia a bounty (`sb2_boss_*`, `sb2_bounty_*`, `sb2_world_deaths*`), mocnosť hráčov P0 + P1 (`sb2_power_*` vrátane `sb2_power_rules`, `sb2_power_station`) (testy: `python3 tools/run_lua_tests.py`, ~5 219 kontrol × Lua 5.1/5.3/5.4, plus `tools/test_no_global_G.py`, `tools/check_engine_compat.py`, `tools/gen_merchant_patches.py --check`, `tools/test_render_pane_preview.py`, `tools/check_content_compat.py --strict-lock`, `tools/test_checklist_results.py`, smoke test `tools/smoke_server.py`)
- **Jazyková vrstva**: všetky UI texty cez `sb2_i18n.t("kluc")`, balíky `mod/configs/lang/en|sk|cs.config` (rovnaké kľúče vo všetkých), default en, prepínanie tlačidlom v termináli; nový text = nový kľúč vo všetkých troch balíkoch (test to kontroluje)
- **Závislosť na FU**: `_metadata` má `includes` (nie `requires`, to s Workshop FU zhodí štart hry); tvrdosť vynucuje `sb2_fu_check.assertPresent()` v každom engine `init()` (config `mod/configs/sb2_dependencies.config`)
- **Companion mod `mod_fu_cs/`**: český preklad FU + základnej hry + Arcana + Elithian Races, generovaný z `translations/{fu,vanilla,arcana,elithian}_cs.json` nástrojom `tools/fu_i18n/` (patche nie sú v gite, vznikajú pri `local_dev.py install`); ručné súbory sú `mod_fu_cs/zb/zb_textTyper.lua` (UTF-8 oprava S.A.I.L.) a kópie Lua súborov FU s českými textami z `mod_fu_cs/sb2_fu_cs_strings/ui.config` (výskum, nový S.A.I.L., zoznam questov, vylepšovací stôl, palivo mechov, vesmírna stanica; postup pri update FU v `mod_fu_cs/README.md`); všetky 4 tabuľky `draft` (123 871 reťazcov, korektúrou prešli UI, questy, dialógy, kódex, popisy a názvy), čaká na in-game kontrolu a prepnutie na `done`; dohodnuté pojmy v `translations/glossary_cs.md`, otvorené voľby v `translations/review_cs.md`; vydanie `python3 tools/release.py --include-draft` (bez prepínača je český balík prázdny, kým je všetko draft); hromadný preklad robia lacné agenty podľa `docs/tasks/translator-agent-brief.md` a `translations/glossary_cs.md`; design `docs/fu-translation-cs.md`
- **Hotové objekty**: `mod/objects/sb2_market/` (terminál), `mod/objects/sb2_bosses/` (oltáre bossov), `sb2_grid_monitor` (monitor elektrickej siete), `sb2_trade_stall`, testovacie objekty kvapalín (`sb2_pipe_t1..t3`, `sb2_fluid_tank`, `sb2_pipe_port`, `sb2_pipe_outlet`, `sb2_valve`) a silového poľa (`sb2_field_generator`, admin `sb2_field_generator_enemy`); patche obchodníkov FU (`tools/gen_merchant_patches.py`); generátory spritov v `prototypes/sprites/`
- **Načítavanie modulov**: každý modul v `mod/scripts/` sa dá načítať Starbound `require("/scripts/x.lua")` (registruje global) aj standalone `require("x")` (vracia tabuľku); nové moduly musia dodržať vzor `sb2_load` + `_G[...] =`
- **Najbližší míľnik**: in-game test mocnosti hráčov P1 a sond `/sb2 probe` (výsledky z logu: `python3 tools/local_dev.py results`), potom útok na stanicu A0 (`docs/station-assault.md`); spoločný in-game test podľa `docs/in-game-test-checklist.md` (bezpečnosť úložiska ako prvé), zlúčenie do `main` iba na pokyn autora a balík pre kamarátov; schválené návrhy čakajúce na kód: predpoveď, firma fáza 2 (sklady), mocnosť P2+, teraformácia T2+ (F48), eskorta B (F49–F51), pašovanie B/C, dobytie planéty; pravidlo flotily: strategické rozkazy z veliteľského pultu áno, RTS mikromanažment nie (2026-12-31)
- **Znamienko trade flow**: rozhodnuté v `docs/trade-flow-v01.md` 2.1 (príchod konvoja = viac ponuky = nižšia cena); economy doc 2.3 doplniť pri revízii v2
- **Poradie frakčných pravidiel**: R1, R2, R4, R3, R5, R6 (R4 pred R3), viď influence doc 2.3
- **Analýza stavu**: `docs/planned-features-analysis.md` (2026-09-25); roadmapa a bod štartu: `docs/roadmap.md` (2026-12-11); in-game vizuál: `prototypes/visual-mockup/` (generátor `render_mockup.py`)

## Kľúčové dokumenty
- `docs/vision.md` – celková vízia projektu (zdroj pravdy)
- `docs/roadmap.md` – popis modu, roadmapa po verziách, rozpad v0.1 na balíky M0–M9, kde začať
- `docs/economy-system.md` – design ekonomického systému (v1 draft)
- `docs/influence-system.md` – design frakčného vplyvu (v1 draft, v0.1 rozsah)
- `docs/trade-flow-v01.md` – sub-design NPC konvojov: scheduler, inbox pre nenačítané svety, znamienko
- `docs/fu-translation-cs.md` – companion mod s českým prekladom FU: workflow, fázy T0–T3
- `docs/local-testing.md` – in-game testy M0/M3 a extrakcia FU cez `tools/local_dev.py`
- `docs/diagnostics.md` – chat príkaz `/sb2` (status, station, price, trades, day, export) a export kroniky (fork F9)
- `docs/bounty-integration.md` – feature 25: vanilla/FU bounty ako udalosti galaxie, frakčné zákazky na nástenke (v0.5), wanted ciele (v1.0), ciele s pamäťou (v2.0+)
- `docs/event-log.md` – Galaxy Event Log (`sb2_event_log`, v0.5 jadro pre 02, 18, 23, 25): append-only denník udalostí s príčinami, rozpočet 256 KiB v mod storage, mirror tail, i18n kľúče
- `docs/MODDING.md` – API pre tretie strany (v0.5+)
- `KNOWN_ISSUES.md` – aktívne a vyriešené bugy (P0–P3)

## Testovanie
- Claude (a Claude Code agenti) nemôžu spúšťať Starbound
- Po každej zmene používateľ testuje manuálne
- Lokálny workflow: `python3 tools/local_dev.py install|log|unpack-fu|extract-fu` (Starbound je nainštalovaný na počítači autora), postup `docs/local-testing.md`
- Testuje sa iba na vlastnom builde forku v `C:\Users\rasti\sb2_engine` (`win\starbound.exe`, mody v `mods\`, log v `logs\starbound.log`, Steam musí bežať kvôli Workshop FU); fork a Steam Starbound nikdy nebežia naraz (rovnaké Steam ID); inštalácia iba pri zavretej hre
- Pri navrhovaní agenti pridávajú "Test plan" sekciu – čo treba otestovať

## Pre agentov
Pred prvou akciou si prečítajte tento CLAUDE.md celý. Pri konflikte medzi pôvodným promptom a týmto dokumentom **má prioritu CLAUDE.md**. Pri konflikte medzi CLAUDE.md a `docs/vision.md` **má prioritu vision.md** (je to zdroj pravdy pre design).