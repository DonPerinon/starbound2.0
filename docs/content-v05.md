# Obsah v0.5: systémy viditeľné vo svete (`sb2_content`) – Design Document

> **Stav:** v1 draft (2027-01-01), bez kódu. Podnet autora: porovnanie veľkosti FU a modu („prečo sme takí malí, prečo nepridávame predmety, lode, stanice“), podmienka „pridávanie obsahu nesmie rozbiť kompatibilitu s FU“ a doplňujúca otázka „aj nové biómy a itemy?“.

Mod má hlboké systémy (ekonomika, frakcie, reputácia, zmluvy, colnica a pašovanie, konvoje, firma, mocnosť hráča, mapa galaxie, sieť, fluidy a polia vo forku, teraformácia T0/T1), ale hráč ich vidí takmer iba v oknách. Frakcia je číslo a farba na mape, konvoj existuje iba v simulácii, stanica je terminál alebo FU obchodník. Tento dokument navrhuje **obsahovú fázu**, ktorá tie isté systémy ukáže vo svete: frakčné stanice, frakčné NPC, vlajky, regály, náklad, objekty firmy, vlastné itemy viazané na systémy, knihy kódexu, a hodnotí, kedy majú zmysel nové biómy. Jadro dokumentu sú **pravidlá kompatibility s FU pre obsah** (sekcia 3), ktoré sa dajú skontrolovať nástrojom a testom, nie iba dobrou vôľou.

Inšpirácia: X4 (stanica vyzerá podľa toho, čo vyrába, a podľa vlastníka; prázdny sklad je vidieť), EVE (vlajka a farba aliancie na štruktúre, licencie a povolenia ako itemy), Stellaris (zmena vlastníka je okamžite čitateľná), vanilla Starbound (obchodné stanice ako systémové objekty s dungeonom, Peacekeeper stanica, vlajky rás).

Súvisiace: `docs/vision.md` (pilier „Systémy aj obsah, vanilla-like“, rozhodnutie 2026-12-13), `docs/roadmap.md`, `docs/influence-system.md`, `docs/economy-system.md`, `docs/faction-reputation.md`, `docs/trading-company.md` (8 sklady, 11 UI), `docs/player-power.md` (12 veliteľský pult, prevzatie stanice, `sb2_mining_claim`, lode flotily), `docs/convoy-escort.md` a `docs/convoy-escort-b.md` (`sb2_enc_*`), `docs/smuggling.md` (colník, `sb2_sealed_crate`, `sb2_smuggled_package`), `docs/delivery-contracts.md`, `docs/bounty-integration.md`, `docs/station-gossip.md`, `docs/industrial-chains.md`, `docs/auto-stations.md`, `docs/terraforming.md` (T2/T3, F21, F22, F47), `docs/orbital-events.md` (`sb2_oe_blackbox`), `docs/galaxy-map.md`, `docs/named-sectors.md`, `docs/bosses.md`, `docs/raids.md`, `docs/gang-networks.md`, `docs/engine-fork.md` (F16, F25, F33, F45, F47, F49, F50), `KNOWN_ISSUES.md` (KI-014, KI-015, KI-022, KI-054).

Stĺpec **O** = overené v súboroch (`C:\Users\rasti\sb_vanilla_unpacked`, `C:\Users\rasti\fu_unpacked`, `mod/`), **P** = predpoklad, overí test plan (sekcia 10). Čísla označené „odhad“ sú odhady.

## Out of scope tohto dokumentu

- **Dohnať FU objemom.** FU má okolo 707 MB, z toho väčšina je grafika (35 189 PNG). Cieľ nie je počet assetov, ale to, aby každý systém modu mal aspoň jeden viditeľný prejav vo svete. Cieľ v0.5 obsahu je rádovo desiatky nových objektov a itemov a 35 až 50 nových PNG (sekcia 8), nie tisíce.
- **Nové zbrane, nástroje a zbroj pre hráča, nové monštrá, nové materiály (dlaždice), kvapaliny a matmody.** Zbrane a zbroj sú balans FU; materiály a kvapaliny majú číselné id s rizikom kolízie a po odstránení modu by z nich ostali diery vo svete (R6).
- **Samostatné nové biómy** (nie viazané na systém). Hodnotenie a odporúčanie je v 5.10: žiadne samostatné biómy; iba systémom riadené varianty existujúcich FU/vanilla biómov, a aj tie bez nových `.biome` súborov.
- **Stretnutie s konvojom v priestore.** Pokrýva ho `docs/convoy-escort-b.md`. Tu sa naň iba odkazuje a zdieľajú sa pravidlá sekcie 3.
- **Lodné moduly a trupy pre hráčovu loď** (Tactical Space Combat, v1.0), **Player Trade Post** (03, v1.0), **vlastná stanica hráča** (v2.0).
- **Questová kampaň.** Knihy kódexu vysvetľujú systémy, nie príbeh.
- **Zmena FU balansu**: ceny, recepty, poškodenie, štatistiky existujúcich itemov a FU progresia ostávajú bit po bite rovnaké.

---

## 1. Ciele

| Cieľ | Princíp |
|---|---|
| Každý systém modu má vo svete aspoň jeden prejav, ktorý hráč uvidí bez otvorenia okna (vlajka, stráž, prázdny regál, bedne v doku, licencia v inventári) | Emergent storytelling, „galaxia žije“ |
| Každý prejav sa dá „preskúmať“ a povie prečo (popis pri skenovaní, reč NPC, tooltip itemu, riadok v termináli) | Transparent depth |
| Obsah je **prezentačná vrstva**: iba číta stav existujúcich modulov; zmeny idú stále cez existujúce protokoly a okná | jeden zdroj pravdy, žiadna druhá ekonomika |
| Obsah sa skladá z assetov vanilla a FU všade, kde to ide; nový sprite iba tam, kde vanilla/FU nič vhodné nemá | vanilla-like štýl (vision.md), malý balík |
| Vlastný item existuje iba vtedy, keď ho používa systém modu; žiadny item „len aby bol“ | vision.md: obsah sa viaže na systémy |
| Pravidlá kompatibility s FU sú kontrolovateľné nástrojom (C0) a porušenie je chyba buildu, nie štýl | FU compatibility first, No silent failures |
| Odstránenie modu nepoškodí save; čo sa stratí, je zdokumentované a hráč to vie vopred | No silent data corruption |
| Obsah nepridá prácu po frameoch: objekty bez `update`, NPC iba vanilla správanie, prepočty pri zmene stavu | Performance < 1 ms |
| Nový druh stanice, frakcie, regálu alebo licencie = riadok v JSON, nie Lua | Data-driven content |

---

## 2. Východisko

### 2.1 Čísla (autor, porovnanie 2026-12)

| | FU | Starbound 2.0 |
|---|---|---|
| Veľkosť | ~707 MB | 4,2 MB |
| PNG | 35 189 | 102 |
| Objekty | 4 596 | 20 |
| Recepty | 7 220 | 17 |
| Zbrane a nástroje | 1 482 | 0 |
| Monštrá | 699 | 0 |
| Biómy | 288 | 0 |
| Lua | (nemerané) | 226 súborov, ~56 000 riadkov |

Záver: mod nie je malý, je **neviditeľný**. Práca je v simulácii a oknách. Tento dokument pridáva vrstvu medzi simuláciou a svetom, nie paralelný obsah k FU.

### 2.2 Čo vanilla a FU dávajú na opätovné použitie

| Fakt | Kde | Dôsledok | |
|---|---|---|---|
| Vanilla má vlajky všetkých 7 našich frakcií: `flagapex`, `flagavian`, `flagfloran`, `flagglitch`, `flaghuman`, `flaghylotl`, `flagnovakid` (animované, 6 snímok, `objectType teleporter`) | `objects/generic/flag<rasa>/` | vlajka frakcie nepotrebuje nový sprite; náš objekt odkáže na obrázok absolútnou cestou a nie je teleport (3.4) | O |
| Vanilla obchodná stanica = 4 záznamy: `system_objects.config` (ikona, `permanent`), `instance_worlds.config` (`FloatingDungeon`, `persistent: true`, `spawningEnabled: false`), `dungeon_worlds.config` (1200×500, `gravity 0`), `.dungeon` z TMX dielov (`protected: true`) | `system_objects.config:79`, `instance_worlds.config:1300`, `dungeon_worlds.config:488`, `dungeons/space/spacestation/` | frakčná stanica je rovnaký vzor s vlastnými kľúčmi `sb2_*` | O |
| **FU prepisuje vanilla TMX diely staníc na rovnakých cestách** (`dungeons/space/spacestation/trade_*.json`, `quarters_row11*.json`, `peacekeeperstation/*.json`, `pirateship/*.json` …) | `fu_unpacked/dungeons/space/` | na cudzie diely sa **neodkazujeme**; ich obsah sa mení s FU. Naše diely sú vlastné súbory, ktoré odkazujú iba na mená materiálov a objektov (R10) | O |
| Počiatočné stanice systému sú v `systemworld.config` → `initialObjectPools` (4 vanilla obchodné stanice, 50 % systémov); FU pridáva iba do `objectSpawnPool` (dočasné lokality) | `systemworld.config:40`, `fu_unpacked/systemworld.config.patch` | patch `initialObjectPools` by zmenil váhy vanilla/FU generovania a platil by iba pre nové systémy; **zamietnuté**, stanice sa zhmotňujú lenivo (5.1.3) | O |
| Regály obchodov v plnom aj prázdnom/rozbitom stave: `apexstoreshelf`, `hylotlstoreshelf`, `scorchedcitystoreshelf` + `scorchedcitybrokenstoreshelf`, `librarybookcaseN2` + `librarybookcaseN2empty` | `objects/apex/`, `objects/hylotl/`, `objects/biome/scorchedcity/` | regál „plný/prázdny“ zo vanilla obrázkov; medzistav je otázka 6 | O |
| Bedne a náklad: `outpostcargocrate`, `outpostcargocrateshort`, `industrialcrate`, `stationcrate`, `astrocrate`, `lunarbasecrate`, téma vraku `objects/wreck/*` | `objects/outpost/`, `objects/space/`, `objects/mission/`, `objects/wreck/` | stohy nákladu v doku bez nového spritu | O |
| Plagáty a zástavy: `protectorateposter1/2`, `peacekeeperposter1/2`, `avianbanner1–4`, `classicbanner*` (Hylotl), `bannermedieval*` (Glitch), `protectoratewallbanner`, `wantedposter` (Novakid) | `objects/*` | nástenné znaky frakcií zo vanilla tam, kde existujú; chýbajúce rasy (Apex, Floran) v sekcii 8 | O |
| NPC stráže: `guard`, `villageguard`, `friendlyguard`, `hiredguard`, behavior `hostileguard`; náš `sb2_customs_officer` už stojí na `baseType base`, `bmain.lua`, výzbroj `humantier3*`, `npcassaultrifle`, `dropPools: []` | `npcs/*.npctype`, `mod/npcs/sb2_customs_officer.npctype` | frakčné NPC sú vlastné npctype s vanilla správaním a vanilla výzbrojou; rasa sa dosadí pri spawne | O |
| Vanilla brnenia rás podľa tieru `<rasa>tier<N>head/chest/pants` | `items/armors/` | výzbroj NPC podľa tieru stanice; pre `human` overené (colník), pre ostatné rasy kontrola C0 | P |
| Vanilla hra pri neznámom iteme vytvorí `perfectlygenericitem` a pôvodné dáta uloží do parametrov; po návrate modu sa item obnoví | engine `ItemDatabase` | itemy modu v inventári prežijú odstránenie modu | P |
| Recepty modu sa pripájajú cez `groups` existujúcich staníc (`craftinganvil2`, `all`), bez patchu stanice | `mod/recipes/sb2_grid/sb2_grid_monitor.recipe` | nové recepty iba pre naše itemy, žiadny patch FU stanice (R8) | O |
| Nástroj `tools/check_engine_compat.py` už kontroluje, či každá cesta k assetu existuje v mode, vanilla alebo FU (`ASSET`) | `tools/check_engine_compat.py` | kontrola obsahu (C0) je rozšírenie existujúceho nástroja | O |
| F50 (fork): neznámy typ systémového objektu sa pri načítaní preskočí a jeho JSON sa uloží späť; po reinštalácii modu sa vráti | `docs/engine-fork.md` F50, fork PR OpenStarbound#23 | frakčné stanice sú po odstránení modu bezpečné, **až keď je F50 zlúčené a overené** (C2b závisí) | O (kód), P (v hre) |
| F56 (fork): entita sveta neznámeho typu (objekt, NPC, monštrum, vozidlo, stagehand) sa pri načítaní nezahodí; jej JSON ostane v súbore sveta pri sektore a po reinštalácii modu sa vráti; bez F56 engine NPC zahodí a objekt nahradí zástupcom PGI na (0, 0) | `docs/engine-fork.md` F56, fork PR OpenStarbound#24 | položené objekty modu (aj kontajnery s obsahom) sú po odstránení modu bezpečné, **až keď je F56 zlúčené a overené** | O (kód), P (v hre) |
| F16 (fork): duplicitné unique id už nezhodí sektor | `docs/engine-fork.md` F16 | naše NPC a objekty aj tak **nedostávajú** unique id (klebety ich inak vynechajú, `station-gossip.md` 3.3) | O |
| FU má 288 biómov, vlastné rebríky nebezpečenstiev (`ffbiomeheat1–3`, `ffbiomecold0–4`, `biomepoison1–3`, radiácia, elektrina) a ~40 microformerov; terraformácia modu končí iba v FU biómoch | `fu_unpacked/biomes/`, `docs/terraforming.md` 3, out of scope | nové biómy by duplikovali FU; variant sveta sa robí stavom (F47), nie novým `.biome` (5.10) | O |

### 2.3 Čo už má náš mod (a obsah to iba zviditeľní)

| Systém | Stav, ktorý obsah číta | Dnešný prejav |
|---|---|---|
| Frakcie (FIS) | `sphereOwner`, blokády, vojny (`sb2_faction_state`, zrkadlo F4) | farba v termináli a na mape |
| Ekonomika (DPS) | dostupnosť po kategóriách, dôvody cien (market stav vo world property stanice) | riadok v termináli, cena u obchodníka (F1) |
| Reputácia | úroveň hráča u frakcie (`sb2_rep_*`, zrkadlo `r/<uuid>`) | ceny, odmietnutie obchodu |
| Konvoje | príchody a odchody per stanica (denný krok, denník) | riadky v denníku a Výhľade |
| Colnica | `sb2_customs_officer`, panely `sb2_customs*` | colník pri príchode |
| Zmluvy | nástenka `sb2_contracts` | záložka v termináli, F15 tlačidlo |
| Firma | `sb2_company_*`, pane `sb2_company_pane` | záložka v termináli |
| Mocnosť | `power_owner` stanice (`sb2_power_*`) | pult (návrh), mapa |
| Reťazce | rola stanice `roleOf(exports)` (`sb2_chains`) | riadok „Huta: vyrába 60 %“ |
| Klebety | world skript `sb2_world_gossip`, výber na klientovi | bubliny ľubovoľných NPC |
| Teraformácia T0/T1 | `sb2_tf` (world property), F47 | jadro, procesory, skener (objekty) |

---

## 3. Pravidlá kompatibility s FU pre obsah (jadro)

Každé pravidlo má **kontrolu**: `T` = nástroj C0 (chyba = exit 1, CI aj `tools/release.py` zlyhá), `R` = runtime kontrola pri `init` (hlasná chyba v logu, vypnutá dotknutá časť obsahu, banner v termináli), `U` = unit test Lua, `H` = ručný test v hre (sekcia 10). Pravidlo bez kontroly nie je pravidlo.

### 3.1 Assety a mená

| # | Pravidlo | Kontrola |
|---|---|---|
| R1 | Každý nový asset a každé nové id (`objectName`, `itemName`, typ NPC, kľúč systémového objektu, inštancie, dungeonu, kódexu, recept output, merchant pool, status efekt, počasie) začína `sb2_`. Cesty nových súborov ležia pod `…/sb2_*/` alebo majú meno `sb2_*`. | T: zoznam id zo všetkých JSON v `mod/`; id bez prefixu = chyba |
| R2 | **Žiadny súbor modu nemá rovnakú cestu ako súbor vanilla alebo FU** (okrem `*.patch`). Prepis súboru je v Starbounde tichý a vyhráva posledný načítaný mod. | T: prienik ciest `mod/**` × vanilla × FU (bez `.patch`) musí byť prázdny |
| R3 | Žiadne nové id nekoliduje s id vo vanilla, FU ani v známych modoch skupinky (Arcana, Elithian Races; zoznam v `tools/content_compat.json`). | T; ďalšie mody cez `--extra DIR` |
| R4 | Obrázky vanilla a FU sa **používajú absolútnou cestou** (`/objects/generic/flagapex/flagapex.png:<frame>`), nikdy sa nekopírujú do `mod/`. Kópia by zdvojila balík a po update FU by sa rozišla. | T: hash každého PNG v `mod/` sa nesmie zhodovať s PNG vo vanilla/FU |
| R5 | Texty objektov, itemov a kódexu sú v angličtine v JSON; preklad ide cestou prekladovej tabuľky (3.11), nikdy natvrdo do Lua. Reč NPC a dynamické tooltipy idú cez `sb2_i18n` na klientovi. | T: kľúče v `en/sk/cs` (existujúci `sb2_i18n_test`) |
| R6 | **Žiadne nové materiály, matmody, kvapaliny, biómy, počasia ani status efekty prostredia** v obsahu v0.5. Materiály majú globálne číselné `materialId` s rizikom kolízie; biómy, materiály a počasia sa ukladajú menom do sveta a po odstránení modu by svet nešiel načítať alebo by mal diery (5.10.4). Výnimka iba cez vlastné rozhodnutie autora a test odstránenia. | T: žiadny `*.material`, `*.matmod`, `*.liquid`, `*.biome`, `*.weather`, `*.surfacebiome` a pod. v `mod/` |

### 3.2 Patche

| # | Pravidlo | Kontrola |
|---|---|---|
| R7 | Patch súbory FU/vanilla sú **iba aditívne**: operácie `add` a `test` (vrátane `"inverse": true`). `replace`, `remove`, `move`, `copy` na dátach FU/vanilla sú zakázané. Výnimka neexistuje; ak niečo nejde bez `replace`, je to engine riadok alebo iný návrh. | T: parser všetkých `*.patch` v `mod/` |
| R7a | `add` na **existujúci kľúč objektu** podľa RFC 6902 hodnotu ticho nahradí. Preto každý `add` nového kľúča v objekte (napr. `/sb2_station_mine` v `system_objects.config`) má pred sebou `test` s `"inverse": true` na ten istý kľúč a C0 staticky overí, že kľúč vo vanilla ani FU neexistuje. `add` na koniec poľa (`/-`) je bezpečný. | T (statická kontrola kľúčov); R (modul pri `init` overí, že záznam nesie `"sb2_owned": true`, inak hlasná chyba „patch sa neuplatnil“) |
| R7b | Patch, ktorý pripája skript k FU objektu (dnešný merchant hook, 26 patchov z `tools/gen_merchant_patches.py`), má vždy dve vetvy: pole `scripts` existuje → `add /scripts/-`; neexistuje → `add /scripts`. Skript nesmie zmeniť správanie objektu, keď je funkcia vypnutá v configu. | T (tvar), U |
| R7c | Žiadny patch súborov iných modov (Arcana, Elithian, CompactStationsFU) z hlavného modu. Patche cudzích modov patria iba do companion modov (`mod_fu_cs`), s rovnakými pravidlami. | T |

### 3.3 Balans

| # | Pravidlo | Kontrola |
|---|---|---|
| R8 | Žiadna zmena cien, receptov, poškodenia, štatistík, dropov ani merchant poolov **existujúcich** itemov. Nové recepty iba pre naše `sb2_*` itemy a iba cez `groups` existujúcich staníc (bez patchu stanice). | T: output každého `*.recipe` je `sb2_*`; žiadny patch na `/recipes/**`, `/items/**` (okrem `add /scripts` podľa R7b) |
| R9 | Naše dungeony neobsahujú **funkčné FU výrobné ani crafting objekty** (pece, extraktory, výskum, centrifúgy, stroje s `OpenCraftingInterface` alebo výrobným kontajnerom). Stanica by inak dala prístup k FU progresii skôr. Dekoratívne objekty áno. Dungeony sú `protected: true`, takže sa nedajú rozobrať na materiál a objekty. | T: objekty v TMX × `interactAction`/`objectType` vo FU |
| R9a | Truhlice s korisťou v našich dungeonoch používajú iba existujúce treasure pooly vanilla/FU zodpovedajúce `threatLevel` stanice. | T |
| R9b | Naše NPC majú štatistiky v pásme vanilla NPC rovnakého tieru a vanilla NPC zbrane (`npc*`); `dropPools: []`. | T (porovnanie s `guard.npctype`), U |
| R9c | Obchodníci našich staníc predávajú iba itemy, ktoré vanilla/FU už niekde predáva, alebo sledované komodity ekonomiky, za FU cenu, ktorú potom mení existujúci merchant hook s dôvodom. Vlastné merchant pooly sú nové kľúče `sb2_*` podľa R7a. | T, otázka 5 |
| R14 | **Cena vlastného itemu nesmie otvoriť arbitráž s FU**: (a) item vyrobený z FU vstupov má `price` ≤ 0,8 × súčet FU cien vstupov (výroba a predaj nikdy nezarobí); (b) odmenové a dokladové itemy (licencia, medaila, potvrdenka, zatykač) majú `price: 0` a u obchodníka sa nedajú predať za pixely; (c) vlastné itemy nie sú v `commodities` ekonomiky, pokiaľ to sekcia 5.9 výslovne neuvedie. | T: výpočet (a) z receptov a FU cien; (b) zoznam tried v `sb2_items.config`; U |
| R15 | Vlastný item nikdy nenahrádza FU item v FU receptoch a FU item nikdy nie je vstupom iba preto, aby mal nový odbyt (zvyšovanie dopytu po FU iteme je vedľajší efekt systému, nie cieľ). | review pri PR |

### 3.4 Opätovné použitie namiesto kópie

| # | Pravidlo | Kontrola |
|---|---|---|
| R10 | Naše TMX diely odkazujú na materiály a objekty **menom** cez štandardné tilesety (`/tilesets/packed/...`); nikdy nekopírujú ani neodkazujú cudzie TMX diely (FU ich prepisuje). | T: každé meno v TMX existuje vo vanilla, FU alebo v mode; žiadny `def` mimo `mod/dungeons/sb2_*` |
| R11 | Frakčné NPC používajú vanilla rasy (`home_races` z `sb2_factions.config`) a vanilla/FU výzbroj; nový sprite NPC sa nerobí. | T |
| R12 | Objekty so vzhľadom vanilla/FU sú **nové objekty s vlastným id**, ktoré odkazujú na cudzí obrázok (R4); cudzí objekt sa neklonuje ako súbor a nepatchuje sa. | T (R2, R4) |

### 3.5 Recepty

| # | Pravidlo | Kontrola |
|---|---|---|
| R13 | Recept nášho objektu alebo itemu stojí iba vanilla materiály alebo základné FU materiály tieru ≤ tier výsledku (vzor `sb2_grid_monitor`: `ironbar`, `copperbar`, `glass`). Skupiny staníc: `craftinganvil2` a vyššie podľa tieru; žiadna nová crafting stanica. | T (každý input existuje), H |
| R13a | Recept sa hráčovi odomkne iba cez systém, ktorý item zviditeľňuje (člen firmy, úroveň reputácie, kniha kódexu), nie cez FU výskumný strom (ten nepatchujeme). | U |

### 3.6 Keď sa FU aktualizuje

Obsah modu závisí od FU v týchto triedach. Každá trieda má zámok v `tools/fu_content_refs.json` (generuje C0, je v gite): zoznam mien a ciest, ktoré používame, s verziou FU z `_metadata` a sha256 súborov, kde záleží na obsahu.

| Trieda závislosti | Príklady | Čo sa stane pri zmene vo FU | Kontrola |
|---|---|---|---|
| Mená objektov a materiálov v našich TMX | dekorácie FU na stanici | chýbajúci objekt sa pri generovaní dungeonu nepoloží (P: engine zaloguje chybu a pokračuje) | T: `check_content_compat --fu <nové FU>` vypíše zmiznuté mená pred vydaním; R: stanica pri prvom načítaní porovná kľúčové objekty |
| Mená itemov v receptoch, merchant pooloch, výzbroji NPC | `ironbar`, `humantier3head`, FU tovar | recept alebo pool s neexistujúcim itemom: chyba pri načítaní alebo prázdny slot (P) | T; R: `sb2_fu_check` rozšírený o `content_refs` (kritický podzoznam, `root.assetExists` pri `init`) |
| FU ceny vstupov (R14 a) | cena `titaniumbar` | zmena ceny FU môže porušiť strop 0,8 | T: prepočet pri každom behu; porušenie = chyba, oprava ceny nášho itemu |
| Cesty k obrázkom vanilla/FU (R4) | vlajky, regály, bedne | chýbajúci obrázok = neviditeľný objekt s chybou v logu | T (`ASSET` už existuje) |
| FU objekty, ku ktorým pripájame skript (R7b) | 26 merchant objektov | ak FU objekt zmaže alebo premenuje, patch sa neuplatní (ticho) | T: cieľ patchu existuje; zmena hash cieľa = varovanie |
| FU biómy a status efekty, ktoré číta teraformácia a varianty 5.10 | `ffbiomeheat2`, cieľové biómy | existujúci `tools/gen_terraform.py` už hlási neznámy efekt ako chybu | T (existuje) |

Postup pri update FU (doplniť do `docs/local-testing.md` pri implementácii C0): `python3 tools/local_dev.py unpack-fu` → `python3 tools/check_content_compat.py` → pri nálezoch oprava dát modu alebo vypnutie dotknutého kusu obsahu v configu → zámok sa pregeneruje iba vedome (`--update-lock`). `tools/release.py` odmietne build, ak zámok nesedí s rozbaleným FU.

### 3.7 Iné mody skupinky

| Mod | Čo robí (relevantné) | Vzťah k obsahu | Pravidlo |
|---|---|---|---|
| Arcana | nové rasy, itemy | naše NPC ich nepoužijú, pokiaľ ich config frakcie neuvedie v `optional_species` | voliteľná rasa iba ak `root.assetExists("/species/<x>.species")`; inak vynechať s jedným info logom |
| Elithian Races | desiatky ďalších rás | rovnako ako Arcana | rovnako |
| CompactStationsFU | mení FU vesmírnu stanicu hráča (P: rozloženie/veľkosť) | obsah FU stanicu hráča **nepatchuje**; pult a objekty firmy sa kladú ručne | R7c; overiť v hre (H-C2a-4) |
| Mody, ktoré pridávajú biómy alebo menia generovanie planét | nové `.biome`, patche `terrestrial_worlds.config` | obsah generovanie planét nemení (5.10); varianty sú stav sveta, nie typ | žiadny patch generovania planét |
| Mody, ktoré patchujú `system_objects.config`, `instance_worlds.config`, `dungeon_worlds.config` | vlastné lokality | naše kľúče sú `sb2_*` a chránené `test inverse` (R7a) | kolízia nemožná bez prefixu `sb2_` v cudzom mode |
| Mody, ktoré prepisujú vanilla obrázky vlajok/regálov | retexture | náš objekt prevezme ich vzhľad | zámer, nie chyba |

Poradie načítania: `priority 9999`, `includes: ["FrackinUniverse"]` (dnešný `_metadata`). Obsah nezávisí od poradia voči ostatným modom okrem FU.

### 3.8 Čo sa stane so savom, keď sa mod odstráni

| Obsah | Kde je uložený | Po odstránení modu | Po reinštalácii | Zmiernenie |
|---|---|---|---|---|
| Frakčná stanica ako systémový objekt | súbor systému | **s F50**: preskočí sa s logom, JSON ostane; **bez F50**: celý systém sa premenuje na `*.fail` a vytvorí nanovo (strata všetkých objektov vrátane hráčovej stanice) | s F50 sa vráti | **C2b sa nezapne bez F50** (R: kontrola pri `init`; bez neho stanice iba cez terminál) |
| Svet inštancie stanice (`InstanceWorld:sb2_station_*`) | súbor sveta v `universe/` | ostane ako nepoužitý súbor; hráč odhlásený **vnútri** sa do sveta s neznámym typom nedostane (P: engine ho vráti na loď) | vráti sa | návod: odísť zo stanice; test H-C2b-7 |
| NPC obsahu (stráže, úradník, hliadky) | **neukladajú sa** (`persistent: false`) | nič | znovu sa spawnujú | preferovaný vzor |
| Objekty v našich dungeonoch | svet inštancie | neprístupné spolu so svetom | vrátia sa | žiadne |
| Objekty, ktoré hráč sám položil (vlajka, objekty firmy, regál, bedne) | svet hráča | **s F56**: objekt (aj s obsahom kontajnera) sa nenačíta, zmizne zo sveta, jeho JSON ostane doslovne v súbore sveta pri sektore (log `[sb2] F56: sector ... keeps`); **bez F56** (upstream, overené v kóde): nahradí ho zástupca `perfectlygenericitem` na dlaždici (0, 0), nie na pôvodnom mieste | **s F56** sa vráti na pôvodné miesto aj s obsahom; ak miesto medzičasom zabral iný objekt alebo blok, počká (log `postponed`) a vráti sa pri ďalšom načítaní sektora po uvoľnení miesta; **bez F56** sa vráti iba, ak sa zástupca medzitým nezničil, a v nesprávnom sektore | (1) kontajnerové objekty obsahu sú iba `sb2_company_depot` a `sb2_contract_crate`; návod: vyprázdniť; (2) `/sb2 uninstall-check` (6.5); (3) engine riadok F56 (7.3, fork PR OpenStarbound#24) |
| Perzistentné NPC a monštrá modu položené vo svete hráča | svet hráča | **s F56**: nenačítajú sa, JSON ostane v sektore; **bez F56**: zahodia sa s `Logger::warn` a pri ďalšom uložení sektora zmiznú | s F56 sa vrátia na uloženú pozíciu | preferovaný vzor ostáva `persistent: false` |
| Vlastné itemy v inventári a truhliciach (5.9) | hráč / svet | `perfectlygenericitem` s pôvodnými dátami (P) | obnovia sa (P) | test H-C0-4; itemy nesú všetok stav v `parameters`, nič v externom indexe, čo by sa rozišlo |
| Naučené knihy kódexu a recepty | súbor hráča | neznáme id sa ignorujú (P) | vrátia sa | test |
| Dlaždice, biómy, počasie | – | mod nepridáva materiály, biómy ani počasia (R6); varianty sveta (5.10) používajú iba FU/vanilla mená | – | R6 |
| Stav sveta zmenený cez F47 (nebezpečenstvá, počasie varianty 5.10) | world parametre (mená FU/vanilla) | ostane posledný zapísaný stav (samé FU/vanilla mená, svet sa načíta); variant sa už nevráti späť | pokračuje | variant musí mať pôvodný stav uložený (`env_original`, vzor `sb2_tf`) a admin `revert` ešte **pred** odinštalovaním |
| Stav galaxie (mod storage, universe stav, player property `sb2_*`) | `storage/modstorage`, hráč | ostane, nikto ho nečíta | pokračuje | existujúce migrácie a markery |

### 3.9 Co-op

- Všetci hráči musia mať **rovnaký** mod aj FU (release balík E3). Rozdielne assety engine odmietne pri pripojení (nezhoda asset digestu, rovnaký mechanizmus ako KI-022), takže nesúlad nie je tichý.
- NPC, objekty a varianty sveta spawnuje a mení **server** (world skript, agent stanice, stagehand, universe host). Klient renderuje reč v jazyku hráča a posiela žiadosti existujúcimi protokolmi.
- Reakcie na reputáciu sú **osobné**: pozdrav a varovanie dostane konkrétny hráč; stráž nezaútočí na celú skupinku kvôli jednému hráčovi (útok na hráča iba s F33, 5.2.2).
- Osobné itemy (licencia, zatykač) nesú vlastníka v `parameters` (uuid hráča); iný hráč ich môže držať, ale neplatia preňho (tooltip to povie).
- Zhmotnenie stanice robí jeden klient po potvrdení hostom (5.1.3).

### 3.10 Výkonový rozpočet obsahu

| Položka | Strop (config) | Odhad ceny | Dôvod |
|---|---|---|---|
| Naše NPC na jednom svete | `max_presence_npcs` 8 (naša stanica), 4 (cudzí svet) | vanilla `bmain` ~0,05–0,2 ms/NPC/tick (odhad, zmerať F18 `/sb2 perf`) | vanilla stanica má podobný počet NPC |
| Objekty obsahu so skriptom | bez `update` (`scriptDelta` 0), reagujú na `init`, správu a `containerCallback` | ~0 v ustálenom stave | vzor `sb2_command_console` |
| Vlastné itemy | bez skriptu v inventári; `activeItem` iba pri použití (napr. licencia otvorí detail) | 0 | žiadne pollovanie inventára navyše; colnica už inventár skenuje raz za príchod |
| Objekty s animáciou stavu | stav sa mení správou z agenta stanice iba pri zmene | O(objekty na svete) raz za doručenie | žiadne pollovanie |
| Veľkosť dungeonu stanice | ≤ vanilla obchodná stanica: 1200×500, `maxParts` ≤ 8, ≤ 250 objektov (odhad vanilla ~150–250) | generovanie raz pri prvej návšteve | rovnaký rád ako vanilla |
| Počet frakčných staníc | `max_faction_stations` 24, ≤ 1 na systém | market stav ~13 KB/stanica → +0,3 MB mod storage | pod stropmi auto-staníc |
| Spawner prítomnosti | jeden prechod pri načítaní sveta a pri doručení denného kroku, rozpočet 1 ms | | Lazy evaluation |
| Varianty sveta (5.10) | zmena iba pri udalosti (vojna, blokáda, koniec projektu), cez F47 | jeden zápis parametrov sveta | bez vĺn dlaždíc vo v0.5 |

Ak meranie F18 ukáže prekročenie 1 ms na entitu, znižuje sa strop v configu (Performance over features).

### 3.11 Lokalizácia obsahu

Reč NPC, dynamické tooltipy a texty v oknách idú cez `sb2_i18n` (en/sk/cs) na klientovi. Statické texty v JSON (názvy a popisy objektov, itemov, kníh) engine vykresľuje priamo, preto sú v angličtine a čeština príde cestou prekladu FU: `tools/fu_i18n` dostane piaty zdroj `mod/` → `translations/sb2_cs.json` → patche v `mod_fu_cs`. Slovenčina statických textov je otázka 8. Dynamické texty itemu (cieľ zmluvy, platnosť licencie) sú v `parameters` ako kľúč + argumenty a text skladá klient (tooltip cez `tooltipFields` alebo popis pri vytvorení v jazyku hráča, ktorý item dostal; P, otázka 15).

---

## 4. Architektúra obsahu

### 4.1 Prezentačná vrstva

```
existujúce jadrá (FIS, DPS, reputácia, zmluvy, firma, mocnosť, teraformácia)  -- zdroj pravdy, bez zmeny
        |  zrkadlo F4 / market stav vo world property / denný krok
        v
sb2_presence (server, world kontext stanice; agent stanice / stagehand)
   - číta: vlastník sféry, blokáda, vojna, dostupnosť kategórií, príchody konvojov, power_owner
   - spawnuje neperzistentné NPC podľa sb2_presence.config
   - posiela stav objektom na svete (vlajky, regály, dok) iba pri zmene
        |
        v
objekty, NPC a itemy obsahu (bez update)      klient hráča
   - animator stav + popis pri skenovaní        - reč NPC v jazyku hráča (sb2_i18n)
   - interakcia = otvorenie existujúceho        - reputácia hráča z vlastného zrkadla
     pane (terminál, zmluvy, colnica, firma)    - tooltip itemu z kľúča a parametrov
```

Pravidlá vrstvy:
- Obsah **nikdy nepíše** do ekonomiky, frakcií ani reputácie. Akcia hráča (zaplatiť pokutu, prijať zmluvu, odovzdať zatykač) ide cez existujúci pane a jeho protokol; item je iba nosič dôkazu alebo vstup do toho istého protokolu.
- Obsah číta iba **stable API** modulov. Kde chýba (napr. „dostupnosť kategórie na stanici“), systems-coder ho pridá do existujúceho modulu a označí `stable API`.
- Každý prejav má **dôvod** (popis pri skenovaní, tooltip). Ak `object.setConfigParameter("description", …)` na skenovanie nezaberie (P, H-C1-5), dôvod povie interakcia.

### 4.2 Tri druhy miest

| Miesto | Čo tam smie obsah | Čo nesmie |
|---|---|---|
| **Cudzí svet** (FU/vanilla stanica, Peacekeeper stanica, planéta s obchodníkom, auto-stanica) | neperzistentné NPC prítomnosti pri hooknutom obchodníkovi; reč | klásť objekty, meniť dlaždice, meniť FU NPC |
| **Náš svet** (inštancia `sb2_station_*`, `sb2_enc_*`) | všetko zo sekcie 5 | funkčné FU stroje (R9), vlastné materiály (R6) |
| **Svet hráča** (loď, kolónia, FU stanica hráča) | objekty, ktoré hráč sám položí; varianty sveta iba na svete s holdingom/projektom hráča (5.10) | čokoľvek bez akcie hráča |

---

## 5. Zoznam obsahu

Formát položky: **účel** (ktorý systém zviditeľní), **stavba**, **dáta**, **Lua väzba**, **FU kompatibilita**, **výkon**, **veľkosť** (S/M/L, odhad).

### 5.1 Frakčné vesmírne stanice

**Účel:** FIS, DPS, reťazce, colnica, zmluvy, mocnosť. Stanica je miesto, kde je vidieť vlastníka, rolu, nedostatok, konvoje a colníkov naraz.

#### 5.1.1 Stavba

- Štyri záznamy ako vanilla stanica (2.2), každý pod kľúčom `sb2_station_<rola>` a s `"sb2_owned": true`, pridané podľa R7a: `system_objects.config` (ikona, `permanent: true`, `threatLevel`), `instance_worlds.config` (`FloatingDungeon`, `persistent: true`, `spawningEnabled: false`, `disableDeathDrops: true`), `dungeon_worlds.config` (1200×500, `gravity 0`, `airless`, `biomeairless`), `mod/dungeons/sb2_station/<rola>.dungeon` (`protected: true`).
- Dungeon = **jadro + modul roly**. Jadro je spoločné: dok (príletový bod, `sb2_cargo_dock`, stohy nákladu), hala (obchodník, terminál `sb2_market`, `sb2_contract_board`, colná prepážka, úradník, vlajka, plagáty, kódexová polica), ubikácie. Modul roly je 1–2 diely dekorácie.
- TMX diely vznikajú generátorom `tools/gen_station_parts.py` z textového rozloženia (ASCII mriežka + legenda mien materiálov a objektov), nie ručne v Tiled. Paletu materiálov si generátor vytiahne z vanilla dielov `dungeons/space/spacestation/*.json` (iba mená, R10), aby stanica vyzerala ako vanilla. Dôvod: agenti nevedia spúšťať Tiled, textové rozloženie sa dá čítať v PR a kontrolovať C0.

| Rola | Kľúč | Modul roly (dekorácia z vanilla/FU) | Väzba |
|---|---|---|---|
| Baňa | `sb2_station_mine` | násypky, bedne rudy, vŕtacie rameno (dekorácia), stohy `industrialcrate` | `exports ∋ ore` |
| Huta | `sb2_station_refinery` | dekoratívne pece a potrubia (iba nefunkčné objekty, R9), teplé svetlá | `exports ∋ refined_metal` |
| Továreň | `sb2_station_factory` | montážna linka (dekorácia), regály súčiastok | `exports ∋ advanced_component` |
| Obchodný uzol | `sb2_station_tradehub` | 2–3 obchodníci, väčší dok, tabuľa príletov | bez výroby, viac toku konvojov |

Rola určuje `exports` pri registrácii (`industrial-chains.md`, `roleOf`), takže dungeon a ekonomika hovoria to isté.

#### 5.1.2 Vlastník a jeho prejav

Dungeon sa pri zmene vlastníka **nemení**. Mení sa „oblečenie“: vlajky, plagáty, rasa a výzbroj NPC prítomnosti, voliteľne farba svetiel, hlavička obchodníka (F45, ak je). Vlastník = `sphereOwner(station)` z FIS; pri `power_owner` firma hráča.

#### 5.1.3 Zhmotnenie v galaxii (lenivé)

1. Klient pri príchode do systému (kontext `sb2_economy_host`, má `celestial`) pozrie, či systém **kvalifikuje**: deterministický hash súradníc < `density`, systém leží v sfére frakcie (najbližšia známa stanica alebo pomenovaný sektor) a galaxia je pod `max_faction_stations`.
2. Ak áno a objekt `sb2_station_*` v systéme nie je, klient pošle hostovi `sb2.universe.stationClaim { system, role }`. Host (jediná autorita) odpovie `ok + uuid` raz; ďalšiemu klientovi `exists`. Rola a uuid sú deterministické zo súradníc.
3. Klient zavolá `celestial.systemSpawnObject("sb2_station_<rola>", pozícia, uuid, { sb2_faction })` (vanilla API, mod ho už použil v sonde `/sb2 escortprobe`; P pre permanentný objekt, H-C2b-1).
4. Pri prvom otvorení obchodníka sa svet zaregistruje ako stanica existujúcou cestou auto-staníc; `sb2_station_*` sú v `persistent_instances` (`auto-stations.md` 2.1).

Prečo takto: počet a poloha staníc sú pod kontrolou configu a stropov, existujúce savy dostanú stanice aj v už preskúmaných systémoch, generovanie vanilla/FU sa nemení, co-op nemá dvojité stanice.

- **Dáta:** `sb2_station_templates.config` (6.2), patche 3 configov, `.dungeon` + TMX.
- **Lua väzba:** `sb2_auto_station` (config), `sb2_host_core.registerStation` (bez zmeny), nový handler `stationClaim` v existujúcom universe hoste, `sb2_chains.roleOf`.
- **FU kompatibilita:** R7a, R9, R9a, R10.
- **Výkon:** 3.10.
- **Veľkosť:** L (4 dungeony, generátor, claim); prvá rola samostatne M.

### 5.2 Frakčné NPC

**Účel:** FIS (kto tu vládne), reputácia (ako ma berú), colnica, klebety, blokády.

| Typ | Kľúč | Kde | Správanie | Interakcia |
|---|---|---|---|---|
| Stráž | `sb2_faction_guard` | hala a dok našich staníc; 1–2 pri hooknutom obchodníkovi na cudzích staniciach v sfére frakcie | vanilla `guard` | reakcia na reputáciu (5.2.1) |
| Úradník / diplomat | `sb2_faction_official` | hala našej stanice; na cudzích staniciach iba vo vlastnej sfére | vanilla `villager` bez túlania | pane reputácie a pokuty (`faction-reputation.md` 6.4), predaj kníh (5.7) a licencií (5.9) |
| Obchodník | `sb2_faction_merchant` | naše stanice | vanilla merchant + merchant hook | obchod |
| Hliadka | `sb2_faction_patrol` | dok pri blokáde alebo vojne | vanilla `guard` s túlaním medzi kotvami | varovanie; kontrolu robí existujúca colnica |
| Colník | `sb2_customs_officer` (existuje) | colná prepážka | bez zmeny | bez zmeny |

- **Stavba:** npctype podľa vzoru `sb2_customs_officer` (`baseType base`, `bmain.lua` + náš `sb2_faction_npc.lua`), `persistent: false`, bez `uniqueId`, `dropPools: []`. Rasa z `home_races` pri spawne, výzbroj `<rasa>tier<N>*` podľa `threatLevel`, zbraň `npc*`. Žiadny nový sprite.
- **Reč:** kľúče `presence.<typ>.<situácia>` v `en/sk/cs`, 3–5 variantov; text skladá klient (vzor klebiet). Typy sú v povolenom zozname klebiet.

#### 5.2.1 Reakcia na reputáciu

| Úroveň hráča | Stráž / hliadka | Úradník | Obchodník |
|---|---|---|---|
| Spojenec, Ctený | pozdrav („Vitaj späť, priateľ Floranov.“) | ponúkne zákazky pre priateľov (existujúci bonus) | zľava s dôvodom (existuje) |
| Dôveryhodný, Neutrálny | nič alebo krátky pozdrav | bežný | bežný |
| Podozrivý | „Máme ťa na očiach.“ | povie dôvod (posledný zápis reputácie) | prirážka s dôvodom (existuje) |
| Nepriateľ | varovanie s dôvodom a cestou späť („Predal si palivo Apexom. Pokutu zaplať u úradníka.“) | iba pokuta | strategický tovar skrytý (existuje, KI-054) |
| Úhlavný nepriateľ | varovanie; útok iba podľa 5.2.2 | odmietne, ukáže pokutu | odmietne obchod (existuje) |

- Reakcia raz za návštevu a hráča (`react_cooldown_seconds`).
- NPC (world skript) pošle hráčovi `sb2.presence.react`, klient odpovie úrovňou a textom z vlastného zrkadla (vzor jazyka obchodníka). Bez odpovede do 2 s NPC mlčí.

#### 5.2.2 Útok

- **SP** (jediný hráč vo svete): stráž pri Úhlavnom nepriateľovi zmení tím vzorom vanilla `accuse.behavior` (`setDamageTeam`), rovnako ako colník pri odmietnutí. Zabitie stráže ide cez F12 (reputácia `npc_kill`).
- **Co-op:** bez F33 iba varovanie a odmietnutie; s F33 stráž cieli iba hráča s úrovňou Úhlavný.

- **Dáta:** `mod/npcs/sb2_faction_*.npctype`, `sb2_presence.config` (6.3).
- **Lua väzba:** `sb2_faction_state.sphereOwner`, `sb2_rep_view` (klient), `sb2_gossip` (config), `sb2_customs_world` (bez zmeny).
- **FU kompatibilita:** R9b, R11; na cudzích svetoch iba neperzistentné NPC; žiadny patch FU NPC.
- **Výkon:** stropy 8 / 4.
- **Veľkosť:** M.

### 5.3 Vlajky, zástavy, plagáty

**Účel:** FIS a mocnosť: vlastník na prvý pohľad.

| Objekt | Vzhľad | Správanie |
|---|---|---|
| `sb2_faction_flag` | animovaná vlajka z `/objects/generic/flag<rasa>/flag<rasa>.png` podľa vlastníka (animátor, globálny tag); pre firmu a gangy neutrálna vlajka prefarbená `?replace` (sekcia 8) | prepne sa správou od `sb2_presence`; pri `init` si stav prečíta sama |
| `sb2_faction_banner` | vanilla zástavy rás tam, kde sú (Avian, Hylotl, Glitch, Protectorate pre Human), nové pre Apex a Floran | rovnako |
| `sb2_faction_poster` | plagát frakcie, text pri skenovaní zo stavu („Miniknog: vojna s Floranmi, 3. deň“) | rovnako |

- Vlajka **nie je teleport** (`objectType object`).
- Hráč si vlajku môže vyrobiť (recept od úrovne Dôveryhodný, R13a); neskôr väzba na `sb2_colony_charter` (`raids.md`).
- **Dáta:** `sb2_presence.config` → `factions.<id>`; objekty v `mod/objects/sb2_presence/`.
- **Lua väzba:** `sb2_faction_state.sphereOwner`, `sb2_power_view`.
- **FU kompatibilita:** R4, R12.
- **Výkon:** bez `update`.
- **Veľkosť:** S.

### 5.4 Objekty firmy

**Účel:** firma a mocnosť. Väčšina je navrhnutá inde; tu sa zjednocuje vzhľad a pravidlá.

| Objekt | Kde navrhnutý | Čo pridáva tento doc |
|---|---|---|
| `sb2_company_hq` (Sídlo firmy) | nový | stolový terminál, otvorí `sb2_company_pane`; znak a farba firmy (direktíva); nečlen iba číta |
| `sb2_company_vault` (Trezor) | nový | 4 stavy podľa pásma spoločného fondu (hranice v configu), popis pri skenovaní zo zrkadla; interakcia otvorí Pokladnicu |
| `sb2_company_depot` (Sklad v kolónii) | `trading-company.md` 8.1 | bez zmeny návrhu; vzhľad z vanilla `industrialcrate`/`stationcrate` (R4) |
| `sb2_command_console` (Veliteľský pult) | `player-power.md` 12.1 | bez zmeny; sprite 32×24 |
| `sb2_mining_claim` | `player-power.md` (M-B) | bez zmeny |
| Vlajka firmy | 5.3 | neutrálna vlajka + `?replace` farbou firmy + znak 8×8 |

- Recepty podľa R13/R13a (členstvo vo firme, `craftinganvil2`, vanilla materiály).
- **Lua väzba:** `sb2_company_view`, `sb2_company_client`, zrkadlo firmy; žiadny nový protokol.
- **FU kompatibilita:** depot je obyčajný kontajner, kheAA ho vidí; FU stanicu hráča nepatchujeme.
- **Výkon:** bez `update`.
- **Veľkosť:** M.

### 5.5 Náklad

**Účel:** konvoje a zmluvy.

| Objekt | Vzhľad | Správanie |
|---|---|---|
| `sb2_cargo_dock` | pult doku (nový sprite) | tabuľa príletov a odletov za 3 dni z denníka („Konvoj Apex z Kessel-3 priniesol 120 titánových tyčí, cena −8 %“); iba číta |
| `sb2_cargo_stack` | stoh z vanilla obrázkov (`outpostcargocrate`, `industrialcrate`, `stationcrate`), stavy 0–4 | počet beden podľa objemu príletov za deň |
| `sb2_cargo_pallet` | paleta s tovarom kategórie (vanilla obrázky + 1 nový podklad) | stav podľa exportu stanice |
| `sb2_contract_board` | nástenka (nový sprite) | otvorí `sb2_contracts` pre stanicu; 0–3 papiere podľa počtu zmlúv |
| `sb2_contract_crate` | bedňa na odovzdanie (vanilla `lunarbasecrate`) | diegetický vstup do existujúceho odovzdania zmluvy (ten istý protokol ako F15 / terminál) |

- **Lua väzba:** `sb2_eventlog_view`, `sb2_contract_client`, `sb2_contract_board`, agent stanice.
- **FU kompatibilita:** R4, R12.
- **Výkon:** prepočet raz za doručenie dňa.
- **Veľkosť:** M.

### 5.6 Viditeľná spätná väzba sveta

**Účel:** DPS (nedostatok), FIS (blokáda, vojna), nájazdy, obliehanie.

| Prejav | Kde | Zdroj stavu | Stavba | Fáza |
|---|---|---|---|---|
| **Prázdne regály** pri nedostatku | naše stanice; hráčov regál iba na svete, ktorý je stanica (inde „bez údajov“) | dostupnosť kategórie (`< 0,35` prázdny, `< 0,7` polovičný; prah z configu, zhodný s `industrial-chains.md`) | `sb2_store_shelf_<kategória>` z vanilla párov plný/prázdny, popis s dôvodom | C3 |
| **Hliadky pri blokáde** | dok blokovanej stanice | blokáda z FIS | `sb2_faction_patrol` blokujúcej frakcie, 1–3 podľa sily | C3 |
| **Hliadky pri vojne** | naše stanice frakcie vo vojne | vojna z FIS | +1 stráž, vlajka s čiernym pruhom (direktíva), plagát „mobilizácia“ | C3 |
| **Stopy nájazdu** | holding po nájazde | výsledok nájazdu (`raids.md`) | `sb2_raid_scorch` (dym, trosky; 2–3 sprity), bez dropu, zmiznú po `repair_days` | C3 (po 08 A+B) |
| **Obliehaná stanica** (18) | naše stanice | stav obliehania | barikády (stav objektov jadra), viac stráží, zhasnuté svetlá | C4 |
| **Blokáda v priestore** | mapa systému | blokáda | dočasný systémový objekt cez F25/F49 | C4, voliteľné |
| **Stav planéty** (vojnou zničená, blokovaná) | svet holdingu alebo stanica na planéte | FIS, nájazdy | varianty cez F47 (5.10) | C4 |

- **Lua väzba:** `sb2_presence` číta, nič nepíše.
- **FU kompatibilita:** R4, R12; hliadky neperzistentné.
- **Výkon:** prepočet iba pri doručení dňa alebo zmene blokády.
- **Veľkosť:** M (regály, hliadky), S (stopy), M (obliehanie).

### 5.7 Knihy kódexu

**Účel:** learning curve ako feature: systémy sa dajú pochopiť z kníh nájdených vo svete, bez tutoriálu.

| Kniha (pracovný názov) | Systém | Kde ju hráč nájde |
|---|---|---|
| „Obchodníkova príručka: prečo tovar stojí toľko, koľko stojí“ | DPS | obchodný uzol, úradník |
| „Sféry a hranice“ (7 variantov tónu podľa rasy, jeden obsah) | FIS | úradník |
| „Colný poriadok“ | colnica, kontraband, licencie | colná prepážka |
| „Konvojový zápisník“ | konvoje, eskorta | dok |
| „Od rudy po pancier“ | reťazce | huta, továreň |
| „Spoločníci a pokladnica“ | firma | recept sídla firmy |
| „Kto drží stanicu“ | mocnosť | po prvom prevzatí stanice |
| „Reputácia a pokuty“ | reputácia | úradník |

- Tón vanilla kódexu (dokument zo sveta), vysvetľuje **pravidlá a príčiny**, nie čísla (čísla sú v termináli, kniha nezastará s configom).
- **Dáta:** `mod/codex/sb2/*.codex` (vanilla formát, id `sb2_*`).
- **Lua väzba:** žiadna; odomknutie receptu knihou (R13a) cez vanilla `learnBlueprintsOnPickup`.
- **FU kompatibilita:** nové id; preklad podľa 3.11.
- **Výkon:** 0.
- **Veľkosť:** S (formát), M (8 textov × jazyky podľa otázky 8).

### 5.8 Stretnutie s konvojom v priestore

Pokryté v `docs/convoy-escort-b.md`. Tento dokument pridáva iba: (1) pravidlá sekcie 3 platia aj pre `sb2_enc_*` dungeony (R6, R9, R10), (2) frakčné NPC z 5.2 sú spoločné typy pre spojencov frakcie, (3) zachránený náklad používa vzhľad `sb2_cargo_stack`. Nič sa neprerába.

### 5.9 Vlastné itemy viazané na systémy

Nie ďalšie zbrane a zbroj ako FU. Item má zmysel iba ako **nosič stavu systému v inventári**: dôkaz, oprávnenie, zásielka, odmena alebo vstup. Všetky itemy nesú svoj stav v `parameters` (nič v externom indexe, ktoré by sa rozišlo), sú `sb2_*`, majú cenu podľa R14 a ich texty podľa 3.11.

#### 5.9.1 Triedy cien (R14)

| Trieda | `price` | Predaj obchodníkovi | V ekonomike (`commodities`) | Príklady |
|---|---|---|---|---|
| **doklad** | 0 | nie (merchant hook výkup odmietne alebo cena 0) | nie | licencia, zatykač, potvrdenka, čierna skrinka |
| **zásielka** | 0 (hodnota je v zmluve, nie v iteme) | nie | nie; obsah zásielky áno, keď sa rozbalí (FU itemy) | zmluvná bedňa, pašovaný balík |
| **odmena** | 0 alebo symbolická (≤ 10 px) | nie | nie | medaila, žetón frakcie |
| **vyrobený** | ≤ 0,8 × súčet FU cien vstupov | áno | iba ak ho systém sleduje výslovne (zatiaľ nie) | diely flotily |

#### 5.9.2 Zoznam

| Item | Účel | Systém | Zdroj / recept | Cena a ekonomika | Grafika | Veľkosť |
|---|---|---|---|---|---|---|
| `sb2_trade_license` (Obchodná licencia frakcie) | oprávnenie: nižšie clo alebo povolený predaj tovaru, ktorý je pre cudzincov strategický; platí N dní, iba vo sfére vydavateľa, iba pre vlastníka | colnica (`smuggling.md` 4), reputácia (strategický tovar) | kúpa u úradníka od úrovne Dôveryhodný (cena v pixeloch ako poplatok, pixel sink), nie recept | doklad; parametre `{ faction, owner, expires_day, scope }`; stratená/expirovaná licencia ostáva ako suvenír s textom „neplatná“ | 1 ikona + `?replace` farbou frakcie | S |
| `sb2_transit_permit` (Priepustka cez blokádu) | jednorazové povolenie prejsť blokádnym kontrolným bodom bez prehliadky | blokáda (FIS), colnica | úradník blokujúcej frakcie za poplatok alebo odmena za zmluvu; spotrebuje sa pri kontrole | doklad | zdieľa sheet s licenciou (iná snímka) | S |
| `sb2_sealed_crate`, `sb2_smuggled_package` | zapečatená zásielka s obsahom a cieľom; pašovaný balík | zmluvy, pašovanie | **navrhnuté v `smuggling.md`** (zoznam assetov); tu iba trieda ceny a vzhľad | zásielka; parametre `{ contract_id, destination_station, contents[], owner }`; otvorenie mimo cieľa = porušenie zmluvy s dôvodom, nie tichá strata | vanilla `lunarbasecrate` ikona + nálepka (direktíva) | M (logika v smuggling) |
| `sb2_contract_crate_item` (Zmluvná bedňa) | fyzická zásielka pre zmluvy typu „preprav tovar X do Y“: hráč ju naloží na stanici A, odovzdá na B; tovar je zapečatený, takže sa nedá predať po ceste | zmluvy (`delivery-contracts.md`), konvoje | vydá nástenka pri prijatí zmluvy (nie recept) | zásielka; obsah = FU itemy, ktoré sa po odovzdaní pripíšu stanici, nie hráčovi; strata bedne = zmluva zlyhá (stará cesta) | zdieľa s `sb2_sealed_crate` | M |
| `sb2_company_receipt` (Potvrdenka knihy firmy) | papierový záznam vkladu/výberu, ktorý člen môže ukázať; **nie je cenný papier** | firma (kniha, `trading-company.md` 5) | voliteľne vytlačí terminál firmy | doklad, `price 0`; nedá sa „preplatiť“; hodnotu drží kniha, nie item | 1 ikona | S |
| Akcie / dlhopisy firmy ako obchodovateľný item | – | – | **zamietnuté** (otázka 13): item s nárokom na pixely by bol duplikačný exploit (kópia itemu v co-ope, `trading-company.md` 8.5) a otvoril PvP obchod s podielmi | – | – | – |
| `sb2_faction_medal_<úroveň>` (Vyznamenanie frakcie) | viditeľná odmena za dosiahnutie úrovne Ctený / Spojenec; dá sa položiť ako dekorácia (vitrína) | reputácia | automatická odmena pri prvom dosiahnutí úrovne (odovzdá úradník pri najbližšej návšteve) | odmena; neplatí nič, nedá sa predať | 2 sprity × `?replace` na 7 frakcií | S |
| `sb2_faction_token` (Žeton frakcie) | mena za služby frakcie (napr. zľava na licenciu, výber zákazky navyše) – **iba ak** sa ukáže, že reputácia potrebuje spotrebovateľnú odmenu | reputácia | odmena zmlúv | odmena; ak vznikne, je to `currency` modu, nie item (otázka 14) | 1 ikona | S |
| `sb2_bounty_warrant` (Zatykač) | fyzický doklad k bounty zákazke frakcie: meno cieľa, frakcia, odmena, platnosť; odovzdanie zatykača s dôkazom = výplata | bounty (`bounty-integration.md`), gangy (`gang-networks.md`) | vydá nástenka bounty / úradník pri prijatí frakčnej zákazky | doklad; parametre `{ target_id, faction, reward, expires_day }`; vanilla bounty systém ostáva bez zmeny, zatykač je iba náš vstup | vanilla `wantedposter` ako ikona (R4) + malý rámik | S |
| `sb2_oe_blackbox` (Čierna skrinka) | dôkaz príčiny vraku | orbitálne udalosti | **navrhnuté v `orbital-events.md` 3.5**; tu iba trieda ceny | doklad | podľa `orbital-events.md` | – |
| `sb2_hull_plating`, `sb2_drive_coil`, `sb2_fleet_armament` (Diely flotily) | materiálový vstup pre lode firmy na lodenici: dodané diely znížia cenu lode alebo opravy (`player-power.md` otázka 6, P3) | mocnosť (flotila), reťazce (dopyt po tyčiach) | recept na FU stanici (`craftinganvil2`/vyššie podľa tieru) z FU tyčí a súčiastok; odomkne člen firmy s pultom | vyrobený; `price` ≤ 0,8 × vstupy (R14a); nie v `commodities` (lodenica ho berie priamo); zľava na loď ≤ trhová hodnota vstupov v deň dodania, aby sa neoplatilo vyrábať diely kvôli zľave | 3 ikony 16×16 | M |
| Spotrebný materiál teraformácie | – | teraformácia | **netreba**: T1 procesory berú FU plyny, filtre, hnojivá a vodu (`terraforming.md` 5); vlastný item by duplikoval FU. Ak T2 bude chcieť „kazetu filtra“ kvôli UX, je to iba zväzok FU itemov (recept z FU itemov, trieda vyrobený) | – | – | – |
| Knihy kódexu | vysvetlenie systémov | všetky | 5.7 | odmena / predaj u úradníka za symbolickú cenu (≤ 10 px, iba nákup) | vanilla ikony kódexu | S–M |

#### 5.9.3 Spoločné pravidlá itemov

- **Žiadny item nie je jediná kópia stavu.** Licencia, zatykač aj zásielka majú záznam aj v stave systému (hosta). Item je dôkaz a vstup; ak sa stratí, systém vie, čo bolo vydané (duplikát cez úradníka za poplatok, zmluva zlyhá s dôvodom).
- **Duplikácia v co-ope** (trust-based, ale bez exploitov, ktoré rozbijú ekonomiku): odovzdanie zásielky, zatykača alebo licencie sa overuje podľa id v stave hosta a platí **raz** (vzor `claim` zmlúv a `op_ring` firmy).
- **Osobné doklady** nesú `owner` (uuid); cudzí hráč ich môže držať, tooltip povie „platí pre: Meno“.
- **Recepty** iba podľa R13/R13a; žiadny item sa nepridáva do FU výskumu ani FU poolov.
- **Výkup u obchodníka**: merchant hook pozná triedy `doklad`, `zásielka`, `odmena` a výkup odmietne s dôvodom („Doklady sa nevykupujú.“); pri engine obmedzení výkupu (KI-054) stačí `price 0`.

- **Dáta:** `mod/configs/sb2_items.config` (schema 1, 6.7): triedy, platnosti, poplatky, väzby na systémy; itemy v `mod/items/sb2_*/`.
- **Lua väzba:** `sb2_customs_rules` (licencia a priepustka ako vstup do šance kontroly), `sb2_contract_host` / `sb2_contract_claims` (zásielky), `sb2_rep_host` (medaily), bounty host (zatykač), `sb2_power_*` (diely flotily); každá väzba cez stable API s označením v module.
- **FU kompatibilita:** R8, R13, R14, R15; žiadna zmena FU itemov ani poolov.
- **Výkon:** 0 v ustálenom stave (3.10).
- **Veľkosť spolu:** M (C1–C2 doklady a medaily), M (C3 zásielky a diely flotily).

### 5.10 Biómy: hodnotenie

FU má 288 biómov. Nový biom má zmysel iba vtedy, keď ho **produkuje systém** modu a keď ho hráč vie prečítať ako dôsledok („táto planéta je taká, lebo tu bola vojna“). Samostatný biom „pre obsah“ by konkuroval FU na jeho najsilnejšom mieste a niesol by najväčšie riziko pre save.

#### 5.10.1 Kandidáti

| Kandidát | Systém, ktorý ho vytvára | Hodnota | Ako bez nového `.biome` | Verdikt |
|---|---|---|---|---|
| **Ustálený variant** (bióm ostane, nebezpečenstvá zmiznú) | teraformácia T1/T2 | vysoká: FU to nemá („obývateľná sopečná planéta so svojimi rudami“) | už navrhnuté v `terraforming.md`: F47 vyprázdni `environmentStatusEffects`, `airless = false`, typ a bióm ostávajú, celestial príznak `sb2_stabilized` | **áno, už v T1/T2**; nový biom netreba |
| **Premenený variant** | teraformácia T3 | vysoká | `setPlanetType` do **existujúceho** FU biómu cez F21, presne ako FU terraformer | **áno, T3**; iba FU biómy (`terraforming.md` out of scope) |
| **Vojnou zničená planéta** (dym, popol, trosky, znížená úrodnosť) | FIS vojna na planéte s kolóniou/holdingom, nájazdy | stredná: čitateľný dôsledok vojny na svete hráča | F47: počasie z existujúcich FU/vanilla typov (popol, prach, búrka), prípadne slabý FU efekt nebezpečenstva na čas; trosky ako objekty `sb2_raid_scorch` (5.6); pôvodný stav uložený a po `recovery_days` sa vráti | **áno, C4, iba na svete s holdingom hráča alebo našou stanicou na planéte**; nie na ľubovoľnej planéte |
| **Blokovaná planéta** | FIS blokáda | nízka na povrchu (blokáda je vo vesmíre a v cenách) | nič na povrchu; prejav je hliadka v doku a blokádna loď v systéme (5.6) | **nie** ako variant sveta |
| **Frakčná / ťažobná základňa na planéte** | mocnosť (ťažobné základne, `sb2_mining_claim`), FIS | stredná | nie biom, ale **mikrodungeon** z vanilla/FU materiálov a objektov, položený `world.placeDungeon` pri prvej návšteve do existujúceho biómu (pravidlá R9, R10 ako pri staniciach) | **áno ako dungeon, nie biom**; C4 alebo s `player-power.md` M-B/M-C |
| **Orbitálne udalosti** (vraky, SOS, anomálie) | `orbital-events.md` | vysoká, ale rieši ju dungeon | inštancie ako `spaceencounter` s vanilla témou vraku; žiadny planetárny biom | **už pokryté** dungeonmi `orbital-events.md`; biom netreba |
| **Samostatný nový biom** (nová flóra, rudy, monštrá) | žiadny | nízka oproti FU | – | **nie** |

#### 5.10.2 Ako sa variant stavia (ak ho systém potrebuje)

1. **Stav, nie typ.** Variant = zmena parametrov existujúceho sveta cez F47 (nebezpečenstvá, `airless`, počasie z biómu alebo z vanilla/FU weather poolov) a objekty/mikrodungeony. Typ planéty a jej bióm ostávajú FU/vanilla, okrem T3 premeny do iného **FU** biómu.
2. **Iba mená FU/vanilla.** Počasie, efekty, materiály, objekty sú z FU/vanilla; `tools/gen_terraform.py` a C0 overia, že existujú. Žiadny `sb2_*.weather` ani `.biome` (R6).
3. **Vratnosť.** Každý variant ukladá pôvodný stav (`env_original`, vzor `sb2_tf`) a má admin `revert`. Variant bez uloženého pôvodného stavu sa nezapne (R).
4. **Rozsah.** Iba svety, kde je hráčov holding, naša stanica alebo projekt; nikdy plošne po galaxii (výkon, a aby sme nemenili FU planéty, na ktoré hráč nemá väzbu).
5. **Zobrazenie.** Celestial príznak (F22 zmenšené / zrkadlo F47) a vrstva mapy (`galaxy-map.md`) povedia „vojnou zničené, obnova o 6 dní“; skenovanie planéty v navigácii ukáže dôvod.

#### 5.10.3 Vzťah ku generovaniu FU a k iným modom biómov

- Obsah **nepatchuje** `terrestrial_worlds.config`, `celestial.config`, biome pooly ani FU biome súbory. Generovanie planét ostáva čisto FU (a modov, ktoré ho menia).
- Mody, ktoré pridávajú biómy: naše varianty ich môžu zasiahnuť iba cez F47 parametre sveta; neznámy efekt ich biómu je pre teraformáciu hlasná chyba (existujúce pravidlo), pre variant vojny sa efekty len pridávajú a odoberajú podľa uloženého pôvodného stavu, takže cudzí biom nerozbijú.
- T3 premena používa iba ciele z FU terraformerov (`terraforming.md` 5, generovaný zoznam), takže nevytvára kombinácie, ktoré FU nepozná.

#### 5.10.4 Riziko pre save pri odstránení modu

| Prípad | Riziko | Dôsledok pre návrh |
|---|---|---|
| Nový `sb2_*.biome` použitý na planéte | svet a celestial parametre nesú meno biómu; po odstránení modu (P) chyba pri generovaní/načítaní sveta alebo planéta s chýbajúcimi dátami; možný pád pri vstupe na planétu | **hlavný dôvod proti novým biómom** (R6) |
| Nové materiály v biome | dlaždice s neznámym materiálom vo svete (diery/náhrada), kolízia `materialId` | R6 |
| Vlastné počasie | neznámy typ počasia v parametroch sveta (P: chyba pri načítaní) | R6 |
| Variant cez F47 s FU/vanilla menami | svet sa načíta; ostane posledný stav (napr. bez nebezpečenstiev) | návod: `revert` pred odinštalovaním; akceptovateľné (nič sa nerozbije) |
| Mikrodungeon z FU/vanilla materiálov | dlaždice ostanú, naše objekty v ňom zmiznú (3.8) | akceptovateľné, zdokumentované |

#### 5.10.5 Engine

- Varianty stavom: **F47 (existuje, čaká in-game test)**, zobrazenie F22 (zmenšené, plánované). Žiadny nový riadok.
- Nový biom by potreboval engine riadok „neznámy biom pri načítaní → náhradný biom s logom“ (obdoba F50), inak je odstránenie modu nebezpečné. Keďže nové biómy neodporúčame, riadok sa nenavrhuje.

#### 5.10.6 Odporúčanie

**Žiadne samostatné nové biómy.** Systémom riadené varianty áno, ale ako **stav existujúcich FU biómov** (F47) a **mikrodungeony** z FU/vanilla dielov: ustálenie a premena v teraformácii (už navrhnuté), vojnou zničený svet hráča (C4), ťažobné a frakčné základne ako dungeony (C4 / Player Power M-B+). Veľkosť: vojnou zničený variant M, základňa ako mikrodungeon M (po generátore dielov z C2b).

---

## 6. Dátové štruktúry

Všetky configy majú `schema_version: 1`, validujú sa pri načítaní; chyba = P0 hláška a vypnutie dotknutej časti obsahu (nie celého modu), vzor `sb2_auto_station.validateConfig`.

### 6.1 `mod/configs/sb2_content.config` (schema 1)

```
{
  "schema_version": 1,
  "enabled": true,
  "parts": { "presence": true, "stations": false, "feedback": false, "company_objects": true, "codex": true, "items": true, "world_variants": false },
  "require_engine": { "stations": ["F50"], "world_variants": ["F47"] },
  "max_faction_stations": 24,
  "density": 0.15,
  "uninstall_registry": true
}
```

### 6.2 `mod/configs/sb2_station_templates.config` (schema 1)

```
{
  "schema_version": 1,
  "roles": {
    "mine":     { "system_object": "sb2_station_mine",     "exports": ["ore"],                "weight": 3, "merchant_pool": "sb2_pool_mine" },
    "refinery": { "system_object": "sb2_station_refinery", "exports": ["refined_metal"],      "weight": 2, "merchant_pool": "sb2_pool_refinery" },
    "factory":  { "system_object": "sb2_station_factory",  "exports": ["advanced_component"], "weight": 2, "merchant_pool": "sb2_pool_factory" },
    "tradehub": { "system_object": "sb2_station_tradehub", "exports": [],                     "weight": 1, "merchant_pool": "sb2_pool_tradehub" }
  },
  "tier_by_threat": { "1": 1, "2": 2, "3": 3, "4": 4, "5": 5, "6": 6 }
}
```

### 6.3 `mod/configs/sb2_presence.config` (schema 1)

```
{
  "schema_version": 1,
  "max_npcs": { "own_station": 8, "foreign_world": 4 },
  "react_cooldown_seconds": 600,
  "react_timeout_seconds": 2,
  "factions": {
    "apex": {
      "flag":   { "image": "/objects/generic/flagapex/flagapex.png", "frames": 6 },
      "banner": { "image": "/objects/sb2_presence/sb2_banner_apex.png" },
      "poster": { "image": "/objects/sb2_presence/sb2_poster_apex.png" },
      "optional_species": []
    }
  },
  "neutral_flag": { "image": "/objects/sb2_presence/sb2_flag_neutral.png", "ramp": ["4 farby"] },
  "npc_slots": {
    "own_station":   [ { "type": "sb2_faction_guard", "anchor": "hall", "count": 2 }, { "type": "sb2_faction_official", "anchor": "hall", "count": 1 } ],
    "foreign_world": [ { "type": "sb2_faction_guard", "near": "merchant", "count": 1 } ]
  },
  "blockade_patrol": { "per_strength": [1, 2, 3] },
  "shelf_thresholds": { "empty": 0.35, "half": 0.7 },
  "cargo_stack_thresholds": [0, 20, 60, 120, 250]
}
```

Farby a `home_races` sa neopakujú: berú sa z `sb2_factions.config`.

### 6.4 Stav vo svete

| Kľúč (world property) | Obsah | Kto píše |
|---|---|---|
| `sb2_presence_state` (schema 1) | `{ owner, blockade, war, spawned: [entityId...], at }` pre dedupe spawnu | `sb2_presence` |
| `sb2_station_role` | rola našej stanice | agent pri prvom `init` |
| `sb2_world_variant` (schema 1) | `{ kind, since_day, until_day, env_original }` (5.10) | host varianty cez F47 |

### 6.5 Register položených objektov `sb2_content_placed` (schema 1)

World property `{ [objectName] = count }`, +1 pri prvom `init` objektu (príznak v `storage` objektu, reload nepočíta), −1 pri `die`. Slúži iba `/sb2 uninstall-check` a diagnostike.

### 6.6 Protokol (aditívny, `v = 1`)

| Správa | Smer | Obsah |
|---|---|---|
| `sb2.universe.stationClaim` | klient → host | `{ system, role }` → `{ ok, uuid }` / `{ exists }` / `{ refused, reason }` |
| `sb2.presence.react` | world → klient | `{ faction, npc, type }` → `{ tier, text }` |
| `sb2.presence.state` | agent → objekty | `{ owner, blockade, war, availability?, arrivals? }` iba pri zmene |
| `sb2.universe.itemIssue` / `itemRedeem` | klient → host | vydanie a odovzdanie dokladu/zásielky: `{ kind, ref }` → `{ ok, item_params }` / `{ refused, reason }`; `redeem` idempotentné podľa id |

### 6.7 `mod/configs/sb2_items.config` (schema 1)

```
{
  "schema_version": 1,
  "price_ratio_max": 0.8,
  "classes": {
    "document": { "sellable": false },
    "shipment": { "sellable": false },
    "reward":   { "sellable": false },
    "crafted":  { "sellable": true }
  },
  "items": {
    "sb2_trade_license":   { "class": "document", "system": "customs",   "valid_days": 14, "fee_px_by_tier": [200, 400, 800, 1200, 1800, 2500], "min_tier": "trusted" },
    "sb2_transit_permit":  { "class": "document", "system": "blockade",  "uses": 1 },
    "sb2_bounty_warrant":  { "class": "document", "system": "bounty",    "valid_days": 10 },
    "sb2_company_receipt": { "class": "document", "system": "company" },
    "sb2_faction_medal_honored": { "class": "reward", "system": "reputation" },
    "sb2_hull_plating":    { "class": "crafted",  "system": "fleet",     "fleet_discount_of_input_value": 1.0 }
  }
}
```

---

## 7. Fázy

### 7.1 Prehľad

| Fáza | Obsah | Závisí od | Engine | Veľkosť (odhad) |
|---|---|---|---|---|
| **C0 – Pravidlá a nástroje** | `tools/check_content_compat.py` (alebo režim `CONTENT` v `check_engine_compat.py`): R1–R15 statickou kontrolou, zámok `tools/fu_content_refs.json`, runtime `content_refs` v `sb2_fu_check`, register 6.5, `/sb2 uninstall-check`, návod na odinštalovanie v `PLAYERS.md`; napojenie na `tools/release.py` a CI | nič | žiadny | S–M |
| **C1 – Najmenšia viditeľná výhra** | frakčné NPC na **existujúcich** staniciach pri hooknutom obchodníkovi; reakcia na reputáciu (bez útoku); `sb2_faction_flag`; 3 knihy; medaily reputácie; obchodná licencia a priepustka (doklady) | C0; klebety G1, reputácia v0.5, colnica | žiadny | M |
| **C2a – Objekty firmy** | `sb2_company_hq`, `sb2_company_vault`, vizuál depotu, pult podľa player-power; potvrdenka | C0; firma C1, mocnosť P1/P2 pre pult | žiadny | M |
| **C2b – Frakčné stanice** | generátor dielov, jadro + obchodný uzol, claim, zhmotnenie, vlajky/zástavy/plagáty, nástenka, dok, colná prepážka; potom baňa, huta, továreň | C0, C1, **F50 zlúčené a overené** | F50 (existuje) | L (prvá rola M) |
| **C3 – Spätná väzba a zásielky** | regály, stohy, tabuľa príletov, hliadky, stopy nájazdu; zmluvná bedňa a zatykač; diely flotily; útok stráže (SP, co-op s F33) | C2b; 08 Raids A+B pre stopy; bounty v0.5 pre zatykač; player-power P3 pre diely | F33 voliteľné | M |
| **C4 – Hĺbka** | obliehanie, blokádna loď v systéme, vojnou zničený svet (F47 variant), ťažobné/frakčné základne ako mikrodungeony, ďalšie varianty dielov, zvyšné knihy | C3, 18, 27, F47 overené | F25/F49, F47, F56 odporúčané | L |

C2a a C2b môžu ísť v ľubovoľnom poradí; C2a je lacnejšie a nezávislé od F50.

### 7.2 Čo C1 dá hráčovi (definícia hotovo)

Na stanici v sfére Floranov stojí pri obchodníkovi florská stráž vo florskej výzbroji. Hráč s úrovňou Podozrivý dostane vetu s dôvodom, Úhlavný nepriateľ odmietnutie a cestu k pokute. Po vojne, v ktorej stanicu získajú Apexovia, tam pri ďalšej návšteve stojí Apex. Stráž povie aj klebetu. Pri úrovni Ctený dostane hráč od úradníka medailu a môže si kúpiť licenciu, ktorá na colnici zníži šancu kontroly s riadkom dôvodu. Žiadny nový svet, nič perzistentné v cudzích svetoch, 1–4 nové PNG.

### 7.3 Engine riadky

Preferencia je bez zmien enginu; povinné je iba už implementované F50 pre C2b.

| Riadok | Stav | Použitie | Povinné? |
|---|---|---|---|
| F50 | implementované, čaká merge a test | stanice bezpečné pri odstránení modu | **áno pre C2b** |
| F47 | vo forku, čaká test | varianty sveta (5.10) | áno pre C4 variant |
| F33 | navrhnuté (`smuggling.md`) | útok stráže na jedného hráča v co-ope | nie |
| F45 | navrhnuté | vlastník v hlavičke obchodníka | nie |
| F25 / F49 | navrhnuté | blokádna loď v systéme | nie (C4) |
| F18 | plánované | meranie rozpočtu 3.10 | odporúčané pred C2b |
| F56 | implementované (fork PR OpenStarbound#24), čaká merge a test | neznámy typ entity vo svete (objekt, NPC, monštrum, vozidlo, stagehand) sa pri načítaní nezahodí, JSON ostane v sektore a zapíše sa späť (vzor F50); po reinštalácii sa objekt vráti aj s obsahom kontajnera, na obsadené miesto sa nepoloží | nie; odporúčané pred vydaním C2a skupinke |

---

## 8. Plán grafiky

Zásada: najprv odkaz na vanilla obrázok (R4), potom direktíva (`?replace`, `?hueshift`, `?multiply`) nad vanilla obrázkom alebo nad jedným neutrálnym podkladom, až potom nový sprite. Nové sprity kreslí generátor v `prototypes/sprites/` (vzor `draw_sb2_market.py`, `draw_sb2_grid_monitor.py`): paleta Starbound, 8 px mriežka, obrys tmavším odtieňom, ikona 16×16.

| Fáza | Nové PNG (odhad) | Čo | Bez nového spritu |
|---|---|---|---|
| C0 | 0 | – | – |
| C1 | 2–4 | sheet dokladov (licencia, priepustka; neutrálne + `?replace` farbou frakcie), sheet medailí (2 úrovne × neutrálne, prefarbenie frakciou) | stráže a úradníci, vlajky rás, ikony kníh (vanilla kódex) |
| C2a | 5–7 | `sb2_company_hq` (+ ikona), `sb2_company_vault` 4 stavy v sheete (+ ikona), `sb2_command_console` 32×24 (+ ikona), ikona potvrdenky | depot (vanilla bedňa), vlajka firmy (neutrálny podklad) |
| C2b | 10–14 | neutrálna vlajka (6 snímok) + 8×8 sada znakov, zástavy Apex a Floran, plagáty 7 frakcií (jeden sheet 16×24), nástenka (+ ikona), pult doku (+ ikona), ikony 4 rolí v navigácii (ak direktíva nestačí, otázka 7) | stanice z vanilla materiálov a objektov, bedne, ostatné zástavy, kódexová polica |
| C3 | 7–11 | polovičné stavy regálov (ak treba, otázka 6), stopy nájazdu (2–3), 3 ikony dielov flotily, rámik zatykača, nálepky zásielok (1 sheet) | prázdny/plný regál (vanilla páry), hliadky, ikona zatykača (`wantedposter`), bedne zásielok (`lunarbasecrate`) |
| C4 | 3–6 | barikády navyše, ikona blokádnej lode, trosky vojny | varianty sveta (iba FU/vanilla počasie a efekty), mikrodungeony z vanilla dielov |
| **Spolu v0.5 + C4** | **~27–42** | | |

Prefarbenie frakcie: generátor z farby v `sb2_factions.config` vyrobí 4-stupňovú rampu a zapíše direktívu do configu (nie do PNG); nová frakcia od moddera = riadok configu. Kontrolný sheet (všetky frakcie × objekty a itemy) do `prototypes/visual-mockup/` pre PR.

---

## 9. Edge cases a zlyhania

| Prípad | Správanie |
|---|---|
| Patch 3 configov stanice sa neuplatnil | runtime overenie `sb2_owned` zaloguje P0, `stationClaim` vráti `refused: patch_missing`; zvyšok modu beží |
| F50 nie je v builde | `parts.stations` sa vypne s hláškou; claim `refused: engine` |
| Dvaja klienti prídu do systému naraz | host dá `ok` iba prvému |
| Stanica v systéme existuje, universe stav ju nepozná (obnova zo zálohy) | objekt sa nájde podľa typu; claim ho zaregistruje idempotentne podľa uuid |
| Vlastník sa zmení, kým je svet nenačítaný | vlajky a NPC si stav prečítajú pri `init` |
| Frakcia zanikne | stanica „nezávislá“: neutrálna vlajka, stráže bez rasy frakcie, reč „nezávislá stanica“ |
| Vlastník je firma hráča | vlajka firmy; NPC prítomnosti podľa `player-power.md` (ak nie sú, žiadne stráže) |
| Hráč zabije stráž na cudzej stanici | F12 → `npc_kill` ako dnes; nová stráž až pri ďalšom načítaní sveta |
| Chýbajúca rasa / brnenie po update FU | fallback `human` + `humantier<N>`, jeden warn na svet |
| Objekt v TMX neexistuje | engine ho nepoloží (P); agent porovná kľúčové objekty a zaloguje P1 s menom |
| Hráč položí 200 vlajok | bez `update` to nestojí CPU; zmena vlastníka pošle správu max 64 objektom za doručenie, zvyšok pri `init` |
| Hráč sa odhlási vnútri našej stanice a mod odstráni | P: návrat na loď; ak nie, je to P0 a C2b sa nevydá bez riešenia |
| Reakcia bez odpovede klienta (vanilla hosť, KI-015) | NPC mlčí |
| Licencia expiruje počas cesty | platí stav v deň príchodu (kontrola pri príchode), tooltip ukazuje deň expirácie; expirovaná = „neplatná“, nikdy sa nezmaže |
| Zásielka skopírovaná (co-op, exploit) | `itemRedeem` platí raz podľa id; druhé odovzdanie `refused: already_redeemed` s dôvodom |
| Hráč otvorí/rozbije zásielku mimo cieľa | zmluva zlyhá s dôvodom, obsah ostane hráčovi, reputácia podľa pravidiel zmlúv; nič ticho nezmizne |
| Cena FU vstupu klesne pod strop R14a | C0 to hlási pri ďalšom behu; do opravy platí v hre stará cena (nie je to runtime chyba) |
| Variant sveta a FU terraformer na tom istom svete | variant sa nezapne, ak svet má `terraformed = true` alebo aktívny projekt `sb2_tf`; poradie určuje `terraforming.md` |
| Odinštalovanie s aktívnym variantom sveta | svet sa načíta s posledným stavom (FU/vanilla mená); návod: `/sb2 variant revert` pred odinštalovaním |

---

## 10. Test plan

### 10.1 Nástroje a unit testy (bez hry)

1. `python3 tools/check_content_compat.py`: prázdny mod = 0 nálezov; umelé porušenia (cesta FU, `replace` v patchi, `add` na existujúci kľúč bez `test inverse`, recept s výstupom mimo `sb2_`, TMX s neexistujúcim objektom, funkčná FU pec v TMX, PNG zhodné s vanilla, `*.biome` alebo `*.weather` v `mod/`, vyrobený item s cenou nad 0,8 × vstupy, doklad s `price > 0`) = každé presne jeden nález s číslom pravidla.
2. `tools/test_check_content_compat.py` nad fixture adresármi.
3. Zámok `fu_content_refs.json`: zmena hash = varovanie, zmiznuté meno = chyba, zmena FU ceny vstupu prepočíta R14a.
4. Lua testy (`python3 tools/run_lua_tests.py`, 5.1/5.3/5.4): validácia configov 6.1–6.3 a 6.7; výber NPC slotov; reakcia podľa úrovne; deterministická rola a uuid stanice; idempotentný claim; prahy regálov a stohov; register 6.5; licencia v šanci kontroly (riadok dôvodu); `itemRedeem` raz; expirácia dokladov; variant sveta sa nezapne bez `env_original`; i18n kľúče `presence.*`, `item.*`, `variant.*` vo všetkých troch balíkoch.

### 10.2 V hre (autor, fork build v `C:\Users\rasti\sb2_engine`, hra pri inštalácii vypnutá)

**C0**
- H-C0-1 Štart s FU + sb2 + sb2_fu_cs: žiadne `[Error]` so `sb2`, log `[SB2] content: refs ok (N)`.
- H-C0-2 Config obsahu s neexistujúcou cestou obrázka: log hlási ref menom, dotknutá časť je vypnutá, banner v termináli.
- H-C0-3 `/sb2 uninstall-check` vypíše položené objekty modu na svete.
- H-C0-4 Polož vlajku, maj licenciu a knihu v inventári, ulož, odstráň mod (zálohovaný save!), spusti: itemy sú `perfectlygenericitem`, vlajka zmizla s chybou v logu; vráť mod: itemy sa obnovia aj s parametrami (platnosť licencie). Výsledok do `KNOWN_ISSUES.md`.

**C1**
- H-C1-1 Stanica v sfére frakcie: pri otvorení obchodníka sa do ~30 s objaví stráž správnej rasy a tieru; po návrate nie je zdvojená.
- H-C1-2 Admin zmena vlastníka: po novom načítaní sveta má stráž rasu nového vlastníka.
- H-C1-3 Reputácia cez admin na Podozrivý, Nepriateľ, Úhlavný: stráž povie zodpovedajúcu vetu raz za cooldown; Úhlavný: obchodník odmietne, stráž nezaútočí.
- H-C1-4 Stráž povie klebetu.
- H-C1-5 Skenovanie vlajky ukáže vlastníka a dôvod; ak popis nejde meniť za behu, zapíš a prepni na interakciu.
- H-C1-6 `/sb2 perf` na stanici so 4 NPC prítomnosti: žiadna entita obsahu nad 1 ms.
- H-C1-7 Co-op, jeden hráč Úhlavný: stráž varuje iba jeho.
- H-C1-8 Reputácia Ctený: úradník odovzdá medailu raz; kúp licenciu, prílet na stanicu frakcie: šanca kontroly v paneli colnice má riadok „licencia“; obchodník licenciu nevykúpi s dôvodom.

**C2a**
- H-C2a-1 Recepty sídla a trezoru iba pre člena firmy, výroba na `craftinganvil2`.
- H-C2a-2 Vklad do fondu: trezor zmení stav pri prechode pásmom; skenovanie ukáže zostatok.
- H-C2a-3 Depot vidí kheAA sieť FU.
- H-C2a-4 Pult na FU stanici hráča, aj s CompactStationsFU.

**C2b**
- H-C2b-1 Príchod do kvalifikovaného systému: v navigácii stanica s ikonou roly; po opätovnom vstupe stále jedna.
- H-C2b-2 Beam na stanicu: dungeon bez dier, obchodník, terminál, nástenka, colník, vlajky vlastníka; log bez chýbajúcich objektov.
- H-C2b-3 Prvé otvorenie obchodníka zaregistruje stanicu, terminál ukáže rolu a exporty.
- H-C2b-4 Pokus rozbiť stenu alebo objekt: dungeon je chránený.
- H-C2b-5 Co-op: obaja prídu naraz, vznikne jedna stanica.
- H-C2b-6 Admin zmena vlastníka: po návrate iné vlajky, plagáty, stráže.
- H-C2b-7 Záloha, odhlásenie vnútri stanice, odstránenie modu, prihlásenie: hráč na lodi, systém nie je `*.fail` (F50); vrátenie modu vráti stanicu.

**C3**
- H-C3-1 Admin nedostatok jedla: regály s jedlom prázdne po doručení dňa, skenovanie povie dôvod.
- H-C3-2 Admin blokáda: hliadky blokujúcej frakcie v doku, počet podľa sily; po konci blokády zmiznú pri ďalšom načítaní.
- H-C3-3 Konvoj dorazí: stoh narastie, tabuľa príletov ho uvedie so zmenou ceny.
- H-C3-4 Force raid a prehra: stopy nájazdu, zobrateľné bez dropu, po `repair_days` zmiznú.
- H-C3-5 Zmluvná bedňa: prijať zmluvu, bedňa v inventári, odovzdať na cieli = výplata raz; druhá kópia (admin spawn s rovnakými parametrami) odmietnutá s dôvodom.
- H-C3-6 Diel flotily: výroba na FU stanici, predaj obchodníkovi neprinesie zisk oproti vstupom; dodanie na lodenici zníži cenu lode o ≤ hodnotu vstupov.

**C4**
- H-C4-1 Vojnou zničený svet holdingu: počasie a efekty sa zmenia cez F47, mapa a skenovanie ukážu dôvod a deň obnovy; `/sb2 variant revert` vráti pôvodný stav presne.
- H-C4-2 Variant na svete s FU terraformerom sa nezapne (log s dôvodom).

---

## 11. Riziká

| Riziko | Dopad | Zmiernenie |
|---|---|---|
| Nedostatok kapacity na stavbu dungeonov | C2b stojí | generátor dielov z textu, prvá rola samostatne, spoločné jadro |
| Stanice vyzerajú „cudzie“ oproti vanilla | slabý dojem | paleta z vanilla dielov, vanilla objekty, náhľad v PR, autor schváli prvú rolu v hre |
| Odstránenie modu stratí položené objekty a obsah depotu | strata itemov | tabuľka 3.8, `/sb2 uninstall-check`, návod, F56 (fork PR OpenStarbound#24: objekty a NPC ostanú v súbore sveta a vrátia sa) |
| `celestial.systemSpawnObject` s permanentným objektom sa správa inak | C2b bez staníc | sonda na admin príkaz pred C2b; záloha: stanica iba na admin/Seed príkaz |
| Update FU premenuje objekty v TMX alebo zmení ceny vstupov | diery v staniciach, porušenie R14 | zámok a nástroj pred vydaním, runtime porovnanie kľúčových objektov |
| Rast počtu NPC zaťaží hosta | hitches | stropy 8/4, F18, NPC iba na svetoch s hráčom |
| Itemy ako zdroj duplikácie hodnoty v co-ope | rozbitá ekonomika | doklady a zásielky bez hodnoty v iteme (`price 0`), `itemRedeem` raz, akcie/dlhopisy zamietnuté |
| Tlak „pridať nové biómy, lebo FU ich má“ | riziko pre save, duplicita FU | R6, 5.10 odporúčanie; varianty iba stavom |
| Scope creep | roadmapa sa rozlezie | fázy C0–C4 s definíciou hotovo; nová položka potrebuje systém, ktorý zviditeľní (cieľ 1) |
| Preklad statických textov | čeština/slovenčina zaostane | `tools/fu_i18n` piaty zdroj, krátke knihy; otázka 8 |

---

## 12. Otvorené otázky (s navrhnutou odpoveďou)

**Rozhodnutie autora 2027-01-01:** všetky navrhnuté odpovede prijaté.

| # | Otázka | Navrhnutá odpoveď |
|---|---|---|
| 1 | Smie obsah spawnovať neperzistentné NPC do **cudzích** svetov (FU/vanilla stanice)? | áno, iba neperzistentné, pri hooknutom obchodníkovi, strop 4; najlacnejšia viditeľná výhra (C1) a po odstránení modu nič neostane |
| 2 | Zhmotňovať stanice lenivo (claim + `systemSpawnObject`), alebo patch `initialObjectPools`? | lenivo; patch mení generovanie vanilla/FU, platí iba pre nové systémy a nedá sa riadiť stropmi |
| 3 | Koľko frakčných staníc v galaxii? | strop 24, hustota 15 %, max 1 na systém; po H-C2b prehodnotiť |
| 4 | Útočia stráže na Úhlavného nepriateľa? | v SP áno (vanilla vzor), v co-ope iba s F33; dovtedy varovanie a odmietnutie |
| 5 | Čo smú predávať obchodníci našich staníc? | sledované komodity a itemy, ktoré vanilla/FU niekde predáva, za FU cenu + merchant hook (R9c) |
| 6 | Polovičný stav regálu: nový sprite, alebo iba vanilla páry? | začať s dvomi stavmi (0 PNG); polovičný v C3, ak je prechod príliš skokový |
| 7 | Ikony rolí staníc v navigácii: direktíva nad vanilla ikonou, alebo 4 nové? | skúsiť direktívu nad `/celestial/system/spacestation/spacestationicon.png` (P); inak 4 ikony 16×16 |
| 8 | Slovenčina statických textov (názvy objektov a itemov, knihy): companion `mod_fu_sk`, alebo iba en + cs? | v0.5 en + cs (cesta `mod_fu_cs`); reč NPC, tooltipy z parametrov a okná sú aj slovenské cez `sb2_i18n`; sk companion až na požiadanie skupinky |
| 9 | Pridať F56 (zachovanie neznámych entít vo svete) do `engine-fork.md`? | áno ako voliteľný riadok pred vydaním C2a skupinke; rozhodne autor |
| 10 | Piata rola „dielňa“ (`workshop`)? | nie vo v0.5; config ju umožní bez Lua |
| 11 | Gangové úkryty ako dungeon (C4)? | áno, návrh patrí do revízie `gang-networks.md`; platia pravidlá sekcie 3 |
| 12 | Knihy: predávať, alebo iba nachádzať? | oboje; žiadna kniha sa nedáva automaticky pri štarte |
| 13 | Akcie alebo dlhopisy firmy ako obchodovateľný item? | nie: item s nárokom na pixely je duplikačný exploit a cesta k PvP obchodu; kniha firmy ostáva jediný zdroj hodnoty, potvrdenka je iba doklad |
| 14 | Žeton frakcie ako mena? | nie vo v0.5; reputácia a pixely stačia. Ak playtest ukáže potrebu spotrebovateľnej odmeny, potom `currency` modu (nie item), s vlastným návrhom |
| 15 | Tooltip dokladu v jazyku hráča: skladať pri vydaní (text v `parameters`), alebo dynamicky? | pri vydaní v jazyku príjemcu (jednoduché, funguje vo vanilla tooltipe); kľúč a argumenty uložiť vedľa, aby sa dal text pregenerovať pri zmene jazyka |
| 16 | Licencia: má znížiť šancu kontroly, alebo iba povoliť inak zakázaný tovar? | oboje ako dva druhy (`scope: "inspection"` / `"goods:<zoznam>"`), každý s riadkom dôvodu v paneli colnice; čísla v `sb2_items.config` |
| 17 | Diely flotily: majú ísť aj do `commodities` (stanice ich kupujú)? | nie vo v0.5; lodenica ich berie priamo; do ekonomiky až s 03 Trade Post alebo Tactical Space Combat |
| 18 | Nové biómy? | **nie samostatné**; iba systémom riadené varianty stavom existujúcich FU biómov (F47) a mikrodungeony (5.10.6) |
| 19 | Vojnou zničený svet: aj planéty bez hráča (napr. okolie frontu)? | nie; iba svety s holdingom hráča alebo našou stanicou na planéte. Inde je vojna vidieť na mape a v cenách |

---

## Status

- **Verzia:** v1 draft
- **Dátum:** 2027-01-01
- **Stav:** schválený autorom 2027-01-01. Všetkých 19 otázok prijatých s navrhnutými odpoveďami (vrátane 1, 2, 4, 9, 13, 18); sekcie 3, 5.9 a 5.10 platia. F56 sa zapíše do `engine-fork.md` ako voliteľný riadok. Bez kódu.
- **Ďalší krok po schválení:** C0 (nástroj a zámok) a C1 paralelne s in-game testami jadra v0.5; C2b až po overení F50 v hre.

---

## Implementácia C0 + C1 (2027-01-01)

**C0:** `tools/check_content_compat.py` (R1–R4, R6–R8, R13, R14, zámok), `tools/fu_content_refs.json`, `tools/content_compat.json` (výnimky s dôvodom), `tools/test_check_content_compat.py`; `tools/release.py` ho spúšťa s `--strict-lock`. Po update FU: `python3 tools/check_content_compat.py`, potom vedome `--update-lock`.

**C1:** `sb2_presence*.lua`, npctype `sb2_faction_guard` / `sb2_faction_official`, vlajka `sb2_faction_flag`, doklady a medaily (`sb2_items.config`), tri knihy, riadok licencie a priepustka na colnici.

**Odchýlky od návrhu:**
- NPC vznikajú iba pri hooknutom obchodníkovi na svete s market stavom a vlastníkom sféry; preskočí sa loď a okolie upravené hráčom (`isPlayerModified`).
- Zabitú stráž nahradí až `respawn_cooldown_seconds` (900 s), nie „ďalšie načítanie sveta“.
- Výzbroj: tiery 1–4 (vanilla rasové brnenie vyššie nemá jednotné mená).
- Vlajka bez vlastníka: interakciou sa dá vybrať frakcia. Recept odomkne úradník od úrovne Dôveryhodný.
- Reč stráže neuvádza posledný zápis reputácie (iba postoj a cestu späť); klebeta je jeden riadok denníka po pozdrave.

**Útok na stanicu A0 (2027-01-01, `docs/station-assault.md` Status bod 3):** frakčná stráž a úradník počas útoku bránia (`sb2_asl_enlist` / `sb2_asl_release` v `sb2_presence_npc.lua`), presence vo svete s property `sb2_asl_active` nespawnuje ani neodvoláva. Firemná stanica (doručenie s `power_rows.home` + `co`, vlastník `@co`): `sb2_company_guard` (0–3 podľa posádky okupácie, inak `company.default_guards`, strop `guard_max`) a `sb2_company_official`, rasa zakladateľa z `company.species_allowed`, inak `company.species`, brnenie podľa rasy s farbou firmy (`company.color_index`); stráž víta členov firmy a varuje ostatných (`presence.company.guard.*`), úradník členom pošle stav stanice (`presence.company.official.status`: okupácia/držba, nepokoje, posádka, clo), ostatných odbije, bez obchodu frakcie; vlajka `presence.company.flag`. Strop 4 NPC na svet a pravidlá spawnu platia ďalej. Bez bežiaceho assault hosta riadok `co` nepríde a firemná stanica nemá presence NPC.

**Nedokončené:**
- C0: runtime `content_refs` v `sb2_fu_check`, register `sb2_content_placed`, `/sb2 uninstall-check`, návod na odinštalovanie v `PLAYERS.md`; R3 voči Arcana / Elithian iba cez `--extra`; R5, R7b, R9–R12, R15 nemajú statickú kontrolu (R9–R11 začnú platiť s dungeonmi).
- Doklady: host ich neeviduje (`itemIssue` / `itemRedeem`, 5.9.3); overuje iba majiteľa, frakciu a deň z itemu (trust-based). Licencia rieši iba `scope: inspection`, nie povolenie tovaru.
- Odhad rizika v termináli licenciu nezarátava (colné okno a radio pri vstupe do systému áno).
- Zatykač, potvrdenka firmy, žetón, zásielky, diely flotily: neskoršie fázy.
