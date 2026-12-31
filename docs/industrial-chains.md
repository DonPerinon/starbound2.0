# Výrobné reťazce (`sb2_chains`) – Design Document (feature 20 Industrial Chains, v0.5)

> **Stav:** fázy I0 a I1 implementované (2026-12-31, sekcia 14); I2 a I3 čakajú. In-game neoverené. Nápad z roadmapy („Výroba FU v trhu (ruda → tyč → zbroj)“, `docs/roadmap.md` sekcia 2 v0.5) a analýzy (`docs/planned-features-analysis.md` riadok 20). Obsahuje aj odpoveď na otázku autora „pridať ďalšie rudy?“ (sekcia 3).

Ekonomika číta recepty FU (iba číta, nikdy ich nemení) a posúva cenové zmeny po reťazci **ruda → tyč → komponent → hotový výrobok**. Keď blokáda Apexov zdraží titánovú rudu, titánová tyč na tej istej stanici o deň neskôr zdražie o polovicu toho, a hrudník T3 o ďalší deň o polovicu z toho. Každý krok má čitateľný dôvod: „+15 % vstup: titánová ruda +30 % (blokáda Apex)“. Huty a továrne (role staníc odvodené z `exports`) spotrebúvajú medziprodukty; keď im chýba ruda, vyrobia menej tyčí a nedostatok sa šíri ďalej („chýba ruda na rafináciu (blokáda Apex)“). Hráč tak vidí, kde sa oplatí rudu spracovať a predať tyče namiesto surovín.

Inšpirácia: X4 (výrobné moduly staníc a ich vstupy), Factorio (čitateľný strom vstupov), Victoria 3 (ceny vstupov sa prelievajú do ceny výrobkov s útlmom), EVE Online (rafinácia ako rozhodnutie podľa lokálneho trhu).

Súvisiace: `docs/economy-system.md` (modifikátory 2.2, dostupnosť 2.5, formula 3.2, schémy 4.1–4.3), `docs/commodities.md` (zoznam 124 položiek, generátor `tools/gen_commodities.py`, veľkosť stavu), `docs/trade-flow-v01.md` (`exports`, konvoje), `docs/auto-stations.md` (priradenie `exports`), `docs/delivery-contracts.md` (zmluvy z nedostatku), `docs/power-grid-pipes.md` 5 (palivo ako tovar, izotopy), `docs/price-history.md` (graf, market state v3), `docs/merchant-hook.md` (F1 `sellPrices`, pomer `final/base`), `docs/event-log.md` (register typov), `docs/terminal-ui.md`, `docs/engine-fork.md` (nové riadky od F35).

## Out of scope tohto dokumentu

- Zmena receptov, výťažnosti strojov, cien `.item`/`.object` alebo pridanie receptov (globálne out of scope, `CLAUDE.md`). Reťazce sú **pohľad** na recepty FU, nie ich náhrada.
- Hráčove vlastné továrne ako ekonomický uzol (ťažobné plošiny, vlastná stanica – v2.0, `roadmap.md`), NPC výroba ako entity alebo stroje bežiace na stanici.
- Dostupnosť (`availability`) po jednotlivých položkách. Ostáva po kategóriách (`economy-system.md` 2.5); reťazec iba prepája kategórie a ceny položiek.
- Simulácia receptov iných modov ako FU + vanilla v I1–I3 (Arcana a Elithian Races sú otázka 8).
- Station Specialization Drift (11) – reťazce mu dodajú vstup (tok medziproduktov), drift má vlastný doc.
- Nový obsah rúd (sekcia 3.4: nenavrhujeme).

---

## 1. Ciele

| Cieľ | Princíp |
|---|---|
| Cena tyče, komponentu a hotového výrobku reaguje na cenu vstupov na tej istej stanici, s útlmom a oneskorením | Living Economy, Emergent storytelling |
| Každý posun z reťazca má dôvod s menom vstupu a jeho vlastnou príčinou („titánová ruda +30 % (blokáda Apex)“) | Transparent depth |
| Hráč vidí, či sa oplatí rudu spracovať a kde predať produkt (riadok „Spracovanie tu“) | Trader/builder, FU veterán |
| Huty a továrne spotrebúvajú medziprodukty; nedostatok vstupu zníži výrobu a šíri sa ďalej | Living Economy |
| Recepty FU sa iba čítajú, offline, deterministicky, s odtlačkom verzie FU | FU compatibility first, No silent failures |
| Žiadna slučka „kúp vstupy → vyrob → predaj“ na tej istej stanici nezarobí viac než samotné FU | Anti-exploit, FU balance |
| Nič per frame; výpočet v dennom kroku stanice a pri otvorení obchodníka | Performance < 1 ms |
| Reťazce, roly a parametre v JSON, modder pridá reťazec bez Lua | Data-driven |

---

## 2. Čo už existuje (zmerané nad `C:\Users\rasti\fu_unpacked` a `sb_vanilla_unpacked`)

### 2.1 Recepty a výrobné stroje FU

Čísla sú z počtu súborov a výskytov v rozbalených dátach (2026-12-31). Presný graf (hĺbky, počet uzlov, cykly) je prvý výstup generátora vo fáze I0.

| Zdroj | Počet | Poznámka |
|---|---|---|
| `recipes/**/*.recipe` FU | **7 216** | FU prepisuje vanilla recepty podľa cesty |
| `recipes/**/*.recipe` vanilla | 1 257 | základ, väčšinu FU prekrýva alebo dopĺňa |
| `*.recipe.patch` FU | ~180 | takmer všetky iba pridávajú `groups` (`nouncrafting`, `norecycling`), vstupy nemenia |
| výskyty `"item":` v receptoch FU | 24 414 v 7 309 súboroch | ≈ 17 100 hrán vstupov, priemer **≈ 2,4 vstupu na recept** |
| recepty s pixelmi (`money`) ako vstupom | **1 473** | obchody (ppshop, fugemshop, …), nie výroba – generátor ich vynechá |
| recepty skupiny `refinery` | 37 FU + vanilla | vstup → `money` (napr. `ironore` → 10 px, `protocitebar` → 15 px); pevná pixelová podlaha, nie výroba |
| recepty so skupinou `nouncrafting` | 662 | FU tým vypína rozklad; ostatné sa dajú rozložiť (dôležité pre anti-exploit, 8.4) |
| extrakčné laboratórium (`objects/generic/extractionlab_recipes.config`) | 1 063 záznamov | `inputs` → `outputs` s rozsahom `[t1, t2, t3]` podľa úrovne stroja |
| xenolab | 263 | podobný formát |
| miešač kvapalín (`fu_liquidmixer_recipes.config`) | 513 | obsahuje cykly aj slučku na seba (`fusaltwater + liquidwater → 2 fusaltwater`) |
| centrifúgy (`centrifuge_recipes.config`) | ~215 vstupov v 7 mapách | pravdepodobnostné výstupy (`common`/`rare`/…) |
| oblúková pec `isn_arcsmelter` (`inputsToOutputs`) | 63 vstupov | ruda → tyč **1 : 1** + 33 % šanca na vedľajší produkt (`bonusOutputs`); vanilla pec je 2 : 1 |

### 2.2 Ukážky reťazcov a hĺbka

| Reťazec | Hĺbka | Recepty |
|---|---|---|
| `titaniumore` → `titaniumbar` → `hylotltier3chest` | 2 | pec 2 : 1; hrudník = 10 tyčí + `leather` + `silk` |
| `protociteore` → `protocitebar` → `advancealloy` → `fu_blastfurnace` → `isn_arcsmelter` | 4 | zliatina = `zerchesiumbar` + `protocitebar` + `penumbriteshard` + `lead` |
| piesok + `coalore` → `siliconboard` → `aichip` (+ `morphiteore`) → `isn_arcsmelter` | 3 | `fuprocessor` = 4 `siliconboard` + 2 `protocitebar` |

Typická hĺbka od rudy k stroju alebo zbroji je 2–4; stroje FU sa navyše skladajú zo strojov (elektrická pec → vysoká pec → oblúková pec).

### 2.3 Koľko receptov visí na sledovaných medziproduktoch (počet receptov so zmienkou položky)

| Položka | Receptov | Sledovaná dnes |
|---|---|---|
| `ironbar` | 431 | áno |
| `tungstenbar` | 391 | áno |
| `wire` | 347 | nie (cena 2 px) |
| `titaniumbar` | 344 | áno |
| `durasteelbar` | 198 | áno |
| `siliconboard` | 184 | áno |
| `copperbar` | 181 | áno |
| `zerchesiumbar` | 145 | nie |
| `leather` | 143 | nie |
| `fabric` | 142 | nie |
| `silk` | 94 | nie |
| `irradiumbar` | 78 | nie |
| `protocitebar` | 61 | nie |
| `lead` | 33 | nie |

Odhad: hotových výrobkov (zbroj, zbrane, stroje, mech diely), ktorých hlavný vstup je sledovaná položka, je rádovo 2 000–3 500. Preto graf obmedzujeme (4.2).

### 2.4 Ceny FU nie sú „cost-plus“ (kľúčové zistenie)

| Výrobok | Cena FU | Hodnota vstupov za ceny FU | Pomer |
|---|---|---|---|
| `titaniumbar` (2 × `titaniumore` 40) | 80 | 80 | 1,00 |
| `protocitebar` (2 × `protociteore` 130) | 270 | 260 | 1,04 |
| `advancealloy` | 950 | 896 | 1,06 |
| `hylotltier3chest` | 3 200 | 950 | 3,37 |
| `fu_blastfurnace` | 2 000 | > 8 100 (pec 500 + 8 × zliatina 950 + …) | **0,25** |

Dôsledok: **nepočítame absolútnu cenu výrobku zo vstupov** (stroj by stál 4× viac než vo FU, čo je prepis balansu). Reťazcom sa šíri iba **relatívna odchýlka** `M = final / base` vážená podielom vstupu. Výrobok ostáva okolo svojej FU ceny, rovnako ako každá iná DPS cena (`merchant-hook.md`: FU je základ, ekonomika ho škáluje pomerom).

### 2.5 Ekonomika dnes

- `sb2_economy_tags.config`: 124 položiek v 6 kategóriách (ore 25, refined_metal 17, food 28, fuel 15, medicine 13, advanced_component 26), každá stanica ich drží všetky, ~413 B na položku, ~51 KB na stanicu (`commodities.md` 4).
- Dostupnosť je per stanica × kategória (`sb2_supply`), cena položky má `local_modifiers.supply_demand` odvodený z kategórie.
- Stanica má `exports` (2 kategórie, deterministicky zo seedu, `auto-stations.md`); export znamená `+production`, ostatné `−consumption`.
- Medzery v pároch: sledujeme `plutoniumore`, `prisiliteore`, `nocxiumore`, ale nie ich tyče (`plutoniumrod`, `prisilitestar`, `nocxiumbar`); sledujeme `fuprocessor` a `aichip`, ale nie ich vstupy `protocitebar` a `morphiteore`; zbroj potrebuje `leather`, `silk`, `fabric`, ktoré nesledujeme vôbec.

---

### 2.6 Merania I0 (2026-12-31, `tools/gen_chains.py`, celá správa `prototypes/results/industrial_chains_i0.md`)

| Meranie | Hodnota |
|---|---|
| recepty FU / vanilla; vynechané za pixely / refinery | 7 216 / 1 257; 1 546 / 149 |
| výstupy s kanonickým receptom | 6 652 |
| sledované položky s hranou (zo 134) | 48 |
| hĺbka hrán za behu (iba sledované vstupy = dni oneskorenia) | 1: 32, 2: 13, 3: 3 |
| hĺbka v celom grafe receptov | až 19 (transmutácie a stroje); za behu sa neprejaví |
| odvodené uzly (strop 3 000, hĺbka ≤ 3, cena ≥ 5 px) | 678 |
| cykly (z toho so sledovanou položkou v správe) | 65 |
| hrany so `safe_ratio` < 1,2 | 8 (`battery`, `smallbattery`, `biofuelcannister`, `biofuelcannisteradv`, `graphene`, `nuclearcore`, `precursorbattery`, `syntheticmaterial`) |
| veľkosť `sb2_chains.config` | ~104 KB |

Limity návrhu nie sú prekročené. **Oprava 2.1 a 5.5:** oblúková aj vysoká pec spotrebujú **2 rudy na 1 tyč** (`fu_furnace_common.lua`, `count = 2`), nie 1 : 1; navyše dávajú iba vedľajšie produkty. Riadok „Spracovanie tu“ preto porovnáva iba kanonický recept, samostatný riadok stroja by bol rovnaký. Cena `root.assetJson` so subpath sa v hre nemerala (odvodené uzly sa za behu začnú čítať až v I3).

## 3. Treba pridať ďalšie rudy? (odpoveď na otázku autora)

**Krátko: nový obsah rúd nie, ďalšie FU rudy do sledovania áno.** FU už má okolo 45 rúd a minerálov, ekonomika z nich pozná 25. Chýba asi 20 rúd FU, ich tyče a kryštály, 4 zliatiny a materiály, bez ktorých sa nedá poskladať reťazec do zbroje (koža, hodvábne vlákno, látka, olovo). Toto je iba zmena dát v `tools/commodities_curated.json` a vygenerovanom `item_overrides`, žiadny nový item.

### 3.1 FU rudy, ktoré ekonomika nesleduje (návrh: kategória `ore`)

| Ruda | Cena FU | Tyč / produkt (oblúková pec) | Prečo |
|---|---|---|---|
| `protociteore` | 130 | `protocitebar` | vstup `fuprocessor`, `advancealloy` |
| `zerchesiumore` | 160 | `zerchesiumbar` | 145 receptov |
| `penumbriteore` | 130 | `penumbriteshard` | vstup `advancealloy` |
| `irradiumore` | 200 | `irradiumbar` | vstup `tritaniumbar` |
| `triangliumore` | z dát | `triangliumpyramid` | vstup `tritaniumbar` |
| `quietusore` | 300 | `quietusbar` | T5 |
| `effigiumore` | 320 | `effigiumbar` | T6, vedľajší produkt `deuterium` (palivo) |
| `pyreiteore` | 410 | `pyreitebar` | vstup `isn_arcsmelter` |
| `isogenore` | 410 | `isogenbar` | vstup `isn_arcsmelter` |
| `xithriciteore` | 410 | `xithricitecrystal` | vstup `quantumextractor` |
| `densiniumore` | 400 | `densiniumbar` | vstup `quantumextractor` |
| `moonstoneore` | z dát | `moonstonebar` | T2 |
| `solarishard` | 60 | `solaricrystal` | T2 |
| `morphiteore` | z dát | `aliencompound` | vstup sledovaného `aichip` |
| `corruptionore` | 300 | `corruptionseed` | |
| `thoriumore` | 120 | `thoriumrod` | izotop, väzba na palivo reaktora |
| `neptuniumore` | z dát | `neptuniumrod` | izotop |
| `cinnabarore` | 70 | `ff_mercury` | reagencia |
| `magnesiumore` | 10 | `magnesiumpowder` | reagencia |
| `mascagniteore` | 20 | `ammoniumsulfate` | reagencia |

Vynechané: `koaniteore` (5 px, okrajová), bloky (`.matitem` s cenou 0, `commodities.md` 3), rudy iných modov (otázka 8).

### 3.2 Tyče, kryštály a zliatiny (návrh: kategória `refined_metal`)

| Položka | Cena FU | Pozn. |
|---|---|---|
| `protocitebar`, `zerchesiumbar`, `penumbriteshard`, `irradiumbar` | 270, 336, 270, 420 | T3–T4 |
| `triangliumpyramid`, `prisilitestar`, `quietusbar` | 565, z dát, 630 | T4–T5; `prisilitestar` dopĺňa sledovanú `prisiliteore` |
| `effigiumbar`, `pyreitebar`, `isogenbar`, `xithricitecrystal`, `densiniumbar` | 670, 860, 860, 860, 840 | T6 |
| `nocxiumbar` | 1 050 | dopĺňa sledovanú `nocxiumore` |
| `moonstonebar`, `solaricrystal` | 125, 125 | T2 |
| `plutoniumrod`, `thoriumrod`, `neptuniumrod` | z dát | dopĺňa `uraniumrod`; či sú palivo, rieši `power-grid-pipes.md` otázka 6 (tu ostávajú pri `uraniumrod`) |
| `advancealloy`, `densealloy`, `tritaniumbar`, `carbonplate` | 950, 1 345, 1 300, 35 | zliatiny z `craftingfurnace` |

### 3.3 Palivo a nová kategória `crafting_material`

| Položka | Kategória | Cena FU | Prečo |
|---|---|---|---|
| `deuterium`, `tritium`, `methanol` | `fuel` | z dát, z dát, 10 | `power-grid-pipes.md` 5.1 ich už navrhol |
| `enricheduranium`, `enrichedplutonium` | `fuel` | z dát | palivo štiepneho reaktora |
| `leather`, `silk`, `fabric` | **`crafting_material`** (nová) | 50, 100, 10 | 143 / 94 / 142 receptov, vstup takmer každej zbroje |
| `lead`, `sulphur`, `iodine` | `crafting_material` | 20, 10, 10 | vstupy zliatin a chémie |
| `ff_mercury`, `magnesiumpowder`, `ammoniumsulfate` | `crafting_material` | z dát, 20, 20 | produkty reagencií z 3.1 |
| `aliencompound`, `unstableparticles`, `volatilepowder`, `staticcell`, `cellmatter` | `crafting_material` | 100, 1 030, z dát | vstupy T4+ komponentov |

Pravidlo vstupu: **cena FU ≥ 5 px** (inak clamp 0,1× zaokrúhli na 0–1 px a cena sa nedá čitateľne hýbať). Preto mimo: `fu_oxygen` (0), `fu_nitrogen` (1), `wire` (2), `ff_spareparts` (5, šum zo salvage).

Prečo nová kategória a nie zaradenie inam: textil a reagencie majú iných spotrebiteľov (dielne, chemické laby) a iný obrat než kovy; v `refined_metal` by nedostatok kože ťahal hore cenu titánu. Prečo iba jedna: každá kategória pridá číslo do dostupnosti každej stanice, kľúč do jazykových balíkov, šablónu zmlúv a možný `export`. Rozdelenie na `reagent` a `textile` až keď playtest ukáže potrebu (otázka 3). Kategórie `gem` a `gas/liquid` nenavrhujeme: FU drahokamov je pár (`diamond` už je v `ore`, `blooddiamond` je okrajový), plyny a kvapaliny sa delia medzi `fuel` (palivo) a `crafting_material` (reagencie).

### 3.4 Nový obsah

**Nenavrhujeme žiadnu novú rudu ani medziprodukt.** FU má viac rúd, než ekonomika pokryje; nová ruda by potrebovala generovanie v biómoch, recepty a balans, teda presne to, čo nerobíme. Zvažovaný a zamietnutý kandidát: „priemyselná debna rudy“ (`sb2_orecrate`) ako náklad konvoja na predaj vo veľkom. Dôvod zamietnutia: konvoje sú dátové záznamy, hráč nič také nepotrebuje fyzicky držať; ak to bude chcieť 24 Trading Company (v1.0), rozhodne sa tam.

### 3.5 Spolu

| Krok | Položiek | Spolu sledovaných |
|---|---|---|
| dnes | 124 | 124 |
| I1: doplnenie párov a zbroje (`protociteore`, `protocitebar`, `morphiteore`, `plutoniumrod`, `prisilitestar`, `nocxiumbar`, `leather`, `silk`, `fabric`, `lead`) | +10 | 134 |
| I2: zvyšok 3.1–3.3 | +~51 | ~185 |

Pri 185 položkách by plný stav mal ~76 KB na stanicu. Preto nové položky z I2 nedostanú stav na každej stanici, iba tam, kde ich rola používa (5.3); inde sa ocenia ako odvodený uzol (4.2).

---

## 4. Graf receptov

### 4.1 Offline generátor, nie runtime `root.recipesForItem`

| | Offline (`tools/gen_chains.py`) | Runtime `root.recipesForItem` |
|---|---|---|
| Výkon | nula za behu, iba čítanie hotového JSON | tisíce volaní pri štarte v každom Lua kontexte (merchant hook, terminál, universe), desiatky ms |
| Determinizmus | rovnaký vstup = rovnaký súbor, diff v gite, test | závisí od poradia načítania modov a od toho, čo engine vráti |
| FU stroje mimo receptov (oblúková pec, extrakčné lab.) | áno, parser ich configov | nie, `recipesForItem` ich nepozná |
| Recepty iných modov | iba tie, ktoré dostane na vstup | všetky načítané |
| Aktualizácia FU | treba spustiť generátor (rovnako ako `gen_commodities.py`) | automaticky |

**Voľba: offline.** Zastaranosť rieši odtlačok FU a sentinelové recepty (4.6); recepty iných modov rieši voliteľný vstup `--extra` (otázka 8) a neskôr F36.

Generátor (Python, vzor `tools/gen_commodities.py`):

1. Načíta vanilla a FU `recipes/**/*.recipe`, FU vyhráva podľa cesty; aplikuje `*.recipe.patch` (RFC 6902, v praxi `groups`). Súbory `.recipe.disabled` ignoruje.
2. Vynechá recepty s `money` na vstupe (obchody), skupinu `refinery` (výstup pixely) a recepty bez sledovaného vstupu ani výstupu.
3. Pridá FU stroje ako recepty: `isn_arcsmelter` a `fu_blastfurnace` `inputsToOutputs` (1 : 1, `bonusOutputs` ignoruje), extrakčné laboratórium a xenolab s množstvom `t1` (najnižšia úroveň stroja, konzervatívne), miešač kvapalín. Centrifúgy vynechá (pravdepodobnostné výstupy, väčšinou z blokov s cenou 0).
4. Kanonický recept pre výstup, ak ich je viac: (a) nie stroj z kroku 3, ak existuje bežný recept, (b) najnižšia hodnota vstupov za ceny FU, (c) lexikografická cesta súboru. Ostatné recepty sa zapíšu ako `alt_count` (pre UI „+2 ďalšie recepty“).
5. Silno súvislé komponenty (Tarjan): hrany vnútri cyklu sa zahodia a zapíšu do `cycles` (príklad z dát: `coalore → fu_carbon` v oblúkovej peci a `fu_carbonpure → coalore`; miešač `fusaltwater`).
6. Váhy, odvodené uzly a pomery pre anti-exploit (4.3, 8.4); zapíše `mod/configs/sb2_chains.config`.
7. `--report` vypíše histogram hĺbok, počty uzlov, cykly, recepty so `safe_ratio < 1,2`; `--check` zlyhá pri neaktuálnom súbore alebo chýbajúcom iteme (vzor `gen_commodities.py --check`).

### 4.2 Uzly grafu (strop)

| Druh uzla | Čo to je | Stav | Odkiaľ cena |
|---|---|---|---|
| **Sledovaný** | položka z `item_overrides` | áno, v market state stanice (ak je pri stanici materializovaná, 5.3) | DPS formula + nový modifikátor `chain_input` (4.3) |
| **Odvodený** | hotový výrobok alebo nematerializovaná položka, ktorej kanonický recept má aspoň `min_coverage` (0,5) hodnoty vstupov v sledovaných položkách, hĺbka ≤ `max_derived_depth` (3) od sledovanej položky | nie, počíta sa pri čítaní | iba z listov (sledovaných vstupov), 4.4 |
| mimo grafu | všetko ostatné (nábytok, dekorácie, bloky, obchodné recepty) | nie | FU cena bez zmeny |

Strop odvodených uzlov `max_derived_nodes` (3 000) a výber skupín receptov v `sb2_chains_rules.config` (`derived_groups`: zbroj, zbrane, stroje, mech, augmenty; `excluded_groups`: nábytok, `ppshop*`, materiály). Prekročenie stropu je chyba generátora, nie tiché orezanie.

### 4.3 Hrany sledovaných položiek a váhy

Pre sledovanú položku `o` s kanonickým receptom `{ (i, q_i) } → (o, q_o)`:

```
w_i = base_i × q_i / Σ_j base_j × q_j          (j = všetky vstupy receptu, aj nesledované)
```

Nesledované vstupy majú `M = 1`, takže iba riedia vplyv. Vstup s cenou 0 má váhu 0. Ak recept nemá ani jeden sledovaný vstup, hrana nevznikne.

### 4.4 Odvodené uzly: sploštenie na listy

Generátor rozvinie odvodený uzol až po sledované položky (listy) a zapíše najviac `max_leaves` (6) listov s váhou `W_l = Σ cez cesty Π w` (súčin váh po ceste, útlm `pass_through` sa aplikuje za behu raz za úroveň, preto sa ukladá aj `depth_l`). Listy pod `min_leaf_weight` (0,05) vypadnú. Pre dôvod v UI sa uloží `via` najťažšieho listu (napr. `hylotltier3chest ← titaniumbar ← titaniumore`). Za behu sa tak nikdy nerekurzuje.

### 4.5 Kategóriové reťazce (pre dostupnosť a roly)

Ručne vedené v `sb2_chains_rules.config`, nie generované (sú to dizajnové pravidlá, recepty ich iba odôvodňujú):

| Výstupná kategória | Vstupná kategória | `draw` | Rola stanice, ktorá ju vyrába |
|---|---|---|---|
| `refined_metal` | `ore` | 0,05 | huta (`refinery`) |
| `advanced_component` | `refined_metal` | 0,04 | továreň (`factory`) |
| `advanced_component` | `crafting_material` | 0,02 | továreň |
| `crafting_material` | `food` | 0,02 | dielňa (`workshop`) |
| `medicine` | `crafting_material` | 0,02 | – (lekárne nie sú rola v I2) |

### 4.6 Odtlačok FU a zmena verzie

- Generátor zapíše `fu_fingerprint` = SHA-1 nad zoradeným zoznamom `cesta + SHA-1 obsahu` všetkých použitých receptov a strojových configov, a `sentinels`: 20 receptov rozložených po tieroch (výstup, vstupy, množstvá).
- Za behu (raz pri štarte universe hostu) sa sentinely overia cez `root.recipesForItem(výstup)` (20 volaní, cold path). Ak nesedí viac ako 20 % (rovnaký prah ako drift tagov, `economy-system.md` 6.4): **reťazce sa vypnú** (`chain_input = 1`, odvodené uzly = FU cena), log `[SB2] WARN chains: FU recipe drift, N/20 sentinels mismatched, run tools/gen_chains.py`, terminál ukáže v záložke Trh riadok „Reťazce vypnuté: recepty FU sa zmenili“. Žiadny pád, žiadne tiché zlé ceny.
- Pod prahom sa nesediace sentinely iba zalogujú; položky, ktoré v hre neexistujú (`root.itemConfig` = nil, overí sa iba pre sledované položky, ≤ 200 volaní), sa z grafu vynechajú s jedným log riadkom.

---

## 5. Mechaniky za behu

### 5.1 Modifikátor `chain_input` (sledované položky)

Nový multiplikatívny modifikátor v lokálnej vrstve (`local_modifiers.chain_input`), počíta sa v kroku stanice (`stationStepWorld`) **po** decay a doručení eventov a **pred** `recomputeAll`:

```
M_i^prev = previous_final_price_i / base_i  bez player_pressure a jitter vstupu   (včerajšia hodnota)
raw      = 1 + pass_through(rola) × Σ_i w_i × (M_i^prev − 1)
chain_input = clamp(raw, chain_min, chain_max)
```

| Parameter | Default | Prečo |
|---|---|---|
| `pass_through` | 0,5 (huta pre `refined_metal` a továreň pre `advanced_component`: 0,6) | polovica zmeny vstupu na úroveň; producent cíti vstup silnejšie |
| `chain_min`, `chain_max` | 0,8 / 1,3 | reťazec je jeden z dôvodov, nie hlavná páka (blokáda vie +50 %) |
| oneskorenie | 1 ekonomický deň na úroveň | žiadne vnútrodenné slučky; hráč vidí šírenie v grafe (`price-history.md`) |

Vlastnosti:

- **Konvergencia aj s cyklom.** Váhy sa sčítajú na ≤ 1 a `pass_through` < 1, teda zobrazenie je kontrakcia; aj keby generátor cyklus prehliadol, odchýlka sa po úrovniach tlmí (0,5ⁿ) a nikdy nerastie. Test to stráži 60-dňovou simuláciou s umelým cyklom (12.1).
- Vstupy sa berú **z tej istej stanice**. Medzistaničné šírenie ide existujúcimi cestami (konvoje, dostupnosť, rozliatie glutu), nie reťazcom (otázka 2).
- Vstup, ktorý stanica nemá materializovaný (5.3), má `M^prev` = cenový faktor svojej kategórie (`sb2_supply.priceFactor`), teda aspoň nedostatok/prebytok kategórie.
- Hráčsky tlak a jitter vstupu sa do reťazca **nepočítajú** (8.4).
- Catch-up po neaktivite (`advanceTo` o N dní): `chain_input` sa počíta **raz** z aktuálnych (už decayovaných) hodnôt vstupov, nie N-krát.

Príklad (stanica s blokádou Apexov v systéme):

| Deň | `titaniumore` | `titaniumbar` (`chain_input`) | `hylotltier3chest` (odvodený) |
|---|---|---|---|
| 0 | +30 % (blokáda) | 0 % | 0 % |
| 1 | +30 % | +15 % | 0 % |
| 2 | +30 % | +15 % | +0,5 × 0,84 × 15 % ≈ **+6 %** |
| blokáda skončí, d+3 | +30 % × 0,85³ ≈ +18 % | +11 % (z včerajška) | ≈ +5 % |

### 5.2 Odvodené uzly (hotové výrobky)

```
M_d = clamp(1 + Σ_l W_l × pass_through^depth_l × (M_l − 1), derived_min, derived_max)      (0,85 / 1,25)
```

- `M_l` je aktuálne `final/base` listu na stanici bez player pressure a jitteru.
- Počíta sa pri otvorení obchodníka (merchant hook: nákupné ceny a F1 `sellPrices` pre inventár hráča) a pri výbere v termináli; memo per `(station, day)` v pamäti kontextu, neukladá sa.
- Výrobok má na stanici vlastný stav (je sledovaný) = vždy vyhráva stav, odvodený výpočet sa nepoužije.
- Odvodený uzol nemá dostupnosť ani player pressure: hráč, ktorý predá 50 hrudníkov, ich cenu nepohne (FU ich ani dnes nesleduje); to je zámer v0.5, otázka 5.

### 5.3 Roly staníc a materializácia položiek

Rola sa **odvodí z `exports`**, nový perzistentný stav nevzniká:

| Rola | Podmienka | Vyrába (kategória) | Spotrebúva navyše (`draw`) | Materializuje položky I2 |
|---|---|---|---|---|
| baňa (`mine`) | `exports ∋ ore` | `ore` | – | rudy 3.1 |
| huta (`refinery`) | `exports ∋ refined_metal` | `refined_metal` | `ore` | rudy 3.1 + tyče 3.2 |
| továreň (`factory`) | `exports ∋ advanced_component` | `advanced_component` | `refined_metal`, `crafting_material` | tyče 3.2 + `crafting_material` |
| dielňa (`workshop`) | `exports ∋ crafting_material` | `crafting_material` | `food` | `crafting_material` |
| ostatné | – | podľa `exports` ako dnes | – | nič navyše (položky I2 sú odvodené uzly) |

Pravidlá v `sb2_chains_rules.config` (`roles`), modder pridá rolu bez Lua. Položky I1 (10 kusov, 3.5) dostanú stav všade ako dnešných 124. Veľkosť: huta 124 + 10 + ~42 ≈ 176 položiek ≈ 73 KB, bežná stanica 134 ≈ 56 KB (world property bez známeho limitu do 5 MB, `economy-system.md` 4.1).

### 5.4 Šírenie nedostatku cez dostupnosť (`sb2_supply`)

V universe kroku (`sb2_supply.universeDay` → `stepStation`) pre každú exportovanú kategóriu `c` s kategóriovým vstupom `c_in` (4.5):

```
f        = clamp((a_in − low) / (1 − low), 0, 1)              low = 0,35 (prah nedostatku)
prod_eff = production_c × (floor + (1 − floor) × f)          floor = 0,25 (stanica má sklad)
a_c     += prod_eff            namiesto production_c
a_in    −= draw × prod_eff / production_c                      výroba spotrebúva vstup
```

- Keď huta nemá rudu (dostupnosť `ore` pod 0,35), vyrobí iba štvrtinu tyčí, `refined_metal` u nej klesá, cena tyčí stúpa s dôvodom `reason.shortage` + doplnkovým `reason.chain_shortage`.
- Príčina pre dôvod: najväčší odtok vstupnej kategórie v ten deň (blokáda frakcie > odchod konvoja > bežná spotreba), uložená ako `known_stations[*].chain_cause[c] = { key, params }` (aditívne pole). Text: „chýba ruda na rafináciu (blokáda Apex)“.
- Továreň, ktorej huta v susedstve nedodá, sa k tomu dostane cez existujúce konvoje (zdroj s nižšou dostupnosťou posiela menej, `trade-flow-v01.md`), nie cez nový mechanizmus.
- **Balans (KI-031):** `draw` zvyšuje ustálenú medzeru vstupnej kategórie. Pred zapnutím treba znovu pustiť `mod/tests/sb2_balance_test.lua` (60 dní, 10 galaxií) a držať podiel dvojíc stanica × kategória pod 0,35 na ≤ 5 %. Ak neprejde, znížiť `draw`, nie meniť recovery.

### 5.5 Kde sa oplatí spracovať (pre hráča)

Tri zdroje výhody, všetky čitateľné v termináli:

| Zdroj | Mechanizmus | Kto ho dal |
|---|---|---|
| Výťažnosť strojov FU | oblúková/vysoká pec 1 : 1 (+33 % vedľajšie produkty) proti cene tyče = 2 × ruda; spracovanie zdvojnásobí hodnotu | FU, nemeníme |
| Rola stanice | továreň spotrebúva tyče (`draw`) a má ich v nedostatku častejšie; baňa má prebytok rudy | 5.3, 5.4 |
| Udalosť | blokáda rudy zdraží tyče na hute o deň neskôr o polovicu; kto má tyče na sklade, predá ich drahšie | 5.1 |

Riadok „Spracovanie tu“ v detaile rudy (6) porovná na tejto stanici: predaj N rúd, predaj tyčí z nich podľa kanonického receptu (pec 2 : 1) a podľa oblúkovej pece (1 : 1), všetko výkupnou cenou terminálu. Je to iba výpočet nad existujúcimi cenami, nič nové sa neukladá.

### 5.6 Denník udalostí

Nový typ v `sb2_event_types.config` (blok `// chains`):

| Typ | Závažnosť | Kedy | Polia | Príčiny |
|---|---|---|---|---|
| `market.chain_shortage` | 1 | výroba kategórie stanice klesne pod 50 % (`f < 0,5`) prvý deň | `station`, `cat`, `in_cat`, `cause` | `market.shortage` vstupnej kategórie, `faction.blockade_start` |
| `market.chain_shortage_end` | 1 | `f ≥ 0,8` | `station`, `cat` | – |

Strop `chain_events_per_day` (4) naprieč galaxiou, nad ním súhrnný `_wide` (vzor `market.shortage_wide`). Klebety (`station-gossip.md`) a zmluvy (`delivery-contracts.md` `why`) ho môžu použiť bez zmeny kódu, iba šablónou.

---

## 6. UI (terminál `sb2_market`, záložka Trh)

Detail vybranej položky dostane blok **Reťazec** (pod dôvodmi, prepínač `Rozpis` ostáva). Šípky sú ASCII (`<-`), lebo vanilla font šípky nemusí mať (overiť pri I1, potom prípadne `←`).

```
Titánová tyč                       92 px   +15 %   (včera 80)
  Dôvody
    +15 %  vstup: titánová ruda +30 % (blokáda Apex)
     +4 %  nedostatok
     -2 %  hráčsky tlak (24h)
  Reťazec
    titánová ruda        52 px  +30 %  blokáda Apex
      <- pec 2:1 | oblúková pec 1:1
    titánová tyč         92 px  +15 %  (toto)
      -> 344 receptov: zbroj T3, zbrane T3, ...
    hylotl. hrudník T3  3 392 px  +6 %  odvodené
  Huta: vyrába 60 % (chýba ruda: blokáda Apex)
```

Detail rudy:

```
Titánová ruda                      52 px   +30 %
  ...
  Spracovanie tu (výkup)
    20x ruda                      208 px
    10x tyč  (pec 2:1)            184 px
    20x tyč  (oblúková pec 1:1)   368 px   najlepšie
```

Odvodený výrobok (iba tooltip obchodníka cez F1 `priceReason` a výber v termináli, ak ho obchodník ponúka):

```
+6 %  vstup: titánová tyč +15 % (titánová ruda, blokáda Apex)
```

Pravidlá: najviac 3 riadky reťazca nahor, 1 riadok nadol; dlhé mená orezané ako v Denníku (`terminal-ui.md`); stĺpec % má farbu ako tabuľka (červená hore, zelená dole); `chain_input` sa v top 3 dôvodoch zobrazí ako každý iný modifikátor (`sb2_pricing.topReasons` ho pozná ako label `chain_input` s parametrami).

Nové jazykové kľúče (en, sk, cs, test ich stráži):

| Kľúč | sk |
|---|---|
| `reason.chain_input` | „%+d%% vstup: %s %+d%% (%s)“ |
| `reason.chain_cap` | „%+d%% strop reťazca“ |
| `reason.chain_shortage` | „chýba %s na výrobu (%s)“ |
| `chain.title`, `chain.from`, `chain.to_recipes`, `chain.derived`, `chain.self` | „Reťazec“, „<- %s“, „-> %d receptov: %s“, „odvodené“, „(toto)“ |
| `chain.process.title`, `chain.process.recipe`, `chain.process.machine`, `chain.process.best` | „Spracovanie tu (výkup)“, … |
| `chain.role.<mine|refinery|factory|workshop>`, `chain.role.output` | „Huta: vyrába %d%% (%s)“ |
| `chain.disabled` | „Reťazce vypnuté: recepty FU sa zmenili“ |
| `cat.crafting_material` | „Remeselné materiály“ |
| `event.market.chain_shortage(_end)` | podľa vzoru `market.shortage` |

---

## 7. Dáta a schémy

### 7.1 `mod/configs/sb2_chains_rules.config` (ručný, schema 1)

```json
{
  "schema_version": 1,
  "enabled": true,
  "pass_through": { "default": 0.5, "role": { "refinery": { "refined_metal": 0.6 }, "factory": { "advanced_component": 0.6 } } },
  "chain_bounds": { "min": 0.8, "max": 1.3 },
  "derived_bounds": { "min": 0.85, "max": 1.25 },
  "generator": { "min_coverage": 0.5, "max_derived_depth": 3, "max_derived_nodes": 3000, "max_leaves": 6, "min_leaf_weight": 0.05,
                 "derived_groups": ["armours", "weapons", "consumer", "mech"], "excluded_groups": ["refinery", "furniture", "materials"] },
  "category_chains": [
    { "out": "refined_metal", "in": "ore", "draw": 0.05 },
    { "out": "advanced_component", "in": "refined_metal", "draw": 0.04 }
  ],
  "supply": { "low": 0.35, "floor": 0.25 },
  "roles": {
    "refinery": { "when_exports": "refined_metal", "materialize": ["chain_ore", "chain_bar"] }
  },
  "materialize_sets": { "chain_ore": ["protociteore", "..."], "chain_bar": ["protocitebar", "..."] },
  "anti_exploit": { "sell_factor_ref": 0.2, "buy_factor_ref": 1.0, "guard": 0.9 },
  "events": { "chain_events_per_day": 4, "cut_threshold": 0.5, "end_threshold": 0.8 },
  "sentinel_drift_threshold": 0.2
}
```

Validácia pri načítaní (`sb2_chains.validateRules`): neznáma `schema_version`, kategória mimo `tracked_fu_tags`, `pass_through ≥ 1`, `min > max` = chyba s jasnou správou.

### 7.2 `mod/configs/sb2_chains.config` (generovaný, schema 1, needitovať ručne)

```json
{
  "schema_version": 1,
  "generator_version": 1,
  "fu_fingerprint": "sha1:…",
  "generated_from": { "fu_recipes": 7216, "vanilla_recipes": 1257, "machines": ["isn_arcsmelter", "fu_blastfurnace", "extractionlab", "xenolab", "fu_liquidmixer"] },
  "sentinels": [ { "out": "titaniumbar", "in": { "titaniumore": 2 }, "count": 1 } ],
  "edges": {
    "titaniumbar": { "in": [ ["titaniumore", 1.0] ], "recipe": "furnace2/bars/titaniumbar", "alt_count": 1, "safe_ratio": 2.5 }
  },
  "derived": {
    "hylotltier3chest": { "leaves": [ ["titaniumbar", 0.84, 1], ["silk", 0.105, 1], ["leather", 0.053, 1] ],
                          "via": ["titaniumbar", "titaniumore"], "safe_ratio": 1.48, "uses": 0 }
  },
  "consumers": { "titaniumbar": { "count": 344, "top": ["hylotltier3chest", "titaniumspear"] } },
  "cycles": [ ["coalore", "fu_carbon", "fu_carbonpure"] ]
}
```

- `leaves` = `[item, váha, hĺbka]`; `safe_ratio` = 8.4; `consumers` iba pre sledované položky (pre riadok „-> N receptov“), najviac 3 mená.
- Veľkosť: odhad 2 500 odvodených uzlov × ~220 B ≈ 550 KB. Aby sa celý súbor nekonvertoval do Lua v každom kontexte, `derived` sa číta po kľúči cez `root.assetJson("/configs/sb2_chains.config:derived.<item>")` (engine drží parsovaný JSON v cache); ak meranie I0 ukáže, že chýbajúci kľúč je drahý (výnimka), generátor zapíše aj malý index `derived_index` a lookup ide iba pre položky z indexu. Záložný plán: 16 šardov podľa hashu mena.

### 7.3 Aditívne polia v existujúcich schémach (bez bumpu)

| Kde | Pole | Typ | Chýba = |
|---|---|---|---|
| market state (v3) `items.*.local_modifiers.chain_input` | number | 1,0 |
| market state `items.*.chain_reason` | `{ key, params }` (vzor `event_reasons`, KI-007) | žiadny dôvod |
| market state `chain_fp` | string (odtlačok, s ktorým sa naposledy počítalo) | prepočíta sa |
| universe `known_stations[*].chain_cut` | `{ kategória: f }` | 1,0 |
| universe `known_stations[*].chain_cause` | `{ kategória: { key, params } }` | bez príčiny |
| `sb2_economy_tags.config` | kategória `crafting_material` v `tracked_fu_tags` a `category_defaults` | – (content zmena, `schema_version` ostáva 1) |
| `sb2_supply.config` `categories.crafting_material` | `{ consumption, production }` | defaulty |
| co-op zrkadlo (`coop-mirror.md`) | `chains_fp` v súhrne staníc | klient nekontroluje |

Zlý typ ktoréhokoľvek poľa = chyba validácie (no silent failures), ako pri `delivered_ids`.

### 7.4 Moduly (popis, kód píše systems-coder)

| Modul | Druh | Obsah |
|---|---|---|
| `tools/gen_chains.py` + `tools/test_gen_chains.py` | offline | 4.1–4.4, 4.6, `--report`, `--check` |
| `sb2_chains.lua` | čistý | validácia, `chainInput(state, item, cfg)`, `derivedFactor(state, item, cfg)`, `roleOf(exports)`, `processRows(...)`, anti-exploit strop |
| `sb2_supply.lua` | rozšírenie | 5.4 v `stepStation`, `chain_cause` |
| `sb2_market_state.lua` | rozšírenie | `chain_input` v kroku stanice, materializácia podľa roly |
| `sb2_merchant_hook` | rozšírenie | odvodené uzly v nákupe a `sellPrices` (I3) |
| `sb2_market_view` / panel | rozšírenie | blok Reťazec, Spracovanie tu |

---

## 8. Edge cases a ochrana

### 8.1 Dáta

| Prípad | Reakcia |
|---|---|
| Výstup má viac receptov | kanonický podľa 4.1 krok 4, `alt_count` v UI |
| Recept s výstupom `count > 1` (`aichip` ×2) | váhy sa nemenia (pomer vstupov), `safe_ratio` počíta na kus |
| Vstup s cenou 0 (`fu_oxygen`, bloky) | váha 0; ak sú všetky vstupy 0, hrana nevznikne |
| Pravdepodobnostné výstupy (centrifúga) | vynechané; extrakčné laboratórium s `t1` množstvom |
| Cyklus | hrany v SCC zahodené (4.1 krok 5) + kontrakcia za behu (5.1) |
| Položka sledovaná aj odvodená | stav vyhráva |
| Item zmizne po update FU | `--check` zlyhá; za behu vypadne s jedným log riadkom (4.6) |
| Sentinely nesedia nad prah | reťazce vypnuté, banner v termináli (4.6) |
| Rozbitý alebo chýbajúci `sb2_chains.config` | P1: reťazce vypnuté s chybou v logu; ekonomika beží bez nich (reťazec nie je jadro DPS); `sb2_chains_rules.config` so zlou schémou = chyba pri štarte |

### 8.2 Beh

| Prípad | Reakcia |
|---|---|
| Stanica nemá stav vstupu (nematerializovaný) | `M^prev` = cenový faktor kategórie vstupu |
| Nová stanica, prvý deň | `chain_input = 1` (nie je včerajšok) |
| Dlhá neaktivita | `chain_input` raz po catch-up (5.1) |
| Pridanie kategórie `crafting_material` do existujúceho savu | uložené `exports` sa nemenia; novú kategóriu môžu dostať iba nové stanice (overiť, že `assignExports` sa pre známu stanicu nevolá znova, otázka 10); dostupnosť chýba = 1,0 |
| `exports` stanice sa zmenia (Drift 11, admin) | rola sa prepočíta pri ďalšom kroku; materializované položky ostávajú (nemažeme stav), iba prestanú byť „rolové“ |
| Zmena `chain_fp` (nový generátor) | `chain_input` sa prepočíta od nuly v ďalšom kroku, žiadna migrácia |

### 8.3 Co-op

- Ceny a reťazce počíta iba host (universe krok) a world strana stanice (krok stanice), rovnako ako dnes. Klienti iba zobrazujú.
- Asset `sb2_chains.config` je v balíku modu; skupinka hrá na rovnakom balíku (`release-friends.md`). Ak sa `chains_fp` hosta v zrkadle líši od lokálneho, terminál klienta ukáže „verzia reťazcov sa líši od hostiteľa“ a blok Reťazec skryje (ceny ostávajú správne, sú od hosta).
- Odvodené ceny v merchant hooku počíta server sveta stanice, teda rovnako pre všetkých.

### 8.4 Anti-exploit (slučka „kúp vstupy → vyrob → predaj“)

Základná ochrana je už vo FU: výkup ~0,2× ceny (`sellFactor`), nákup ~1,0×. Pomer na kus:

```
safe_ratio = Σ_i q_i × base_i × buy_factor_ref / (q_o × base_o × sell_factor_ref)
```

Pre hrudník T3: 950 / (3 200 × 0,2) = **1,48**, teda slučka na tej istej stanici by sa oplatila, až keby výrobok zdražel voči vstupom o viac než 48 %. Pravidlá:

| Riziko | Ochrana |
|---|---|
| Výstup zdražie, vstupy zlacnejú na tej istej stanici | strop: `M_o ≤ M_in_w × max(headroom, safe_ratio × guard)` (guard 0,9), kde `M_in_w` = vážený priemer `M` vstupov; `headroom` = `1 + min_headroom` (0,25), pri `safe_ratio ≥ 1` najviac `safe_ratio` (bod zvratu); uplatní sa ako modifikátor `chain_cap` s dôvodom „strop reťazca“ |
| Recepty, kde FU sama dovolí zisk (`safe_ratio < 1`) | zisk dáva už FU, strop `M_in_w` by iba zmrazil vlastný nedostatok výrobku; výrobok smie nad vstupy najviac o `min_headroom` (25 %). Generátor ich vypíše v `--report`, FU balans nemeníme |
| Hráč pumpuje cenu vstupu nákupom, aby zdražil výrobok | player pressure a jitter vstupu sa do reťazca nepočítajú; posun dostupnosti od hráča prejde až na druhý deň a s útlmom 0,5; property test: strata z dumpingu/nákupu > zisk z výrobku |
| Rozklad (uncrafting) lacného výrobku na drahé vstupy | odvodený uzol nikdy neklesne pod `derived_min` (0,85) a vstupy nad `chain_max`; pri výkupe 0,2× je spätná slučka nerentabilná; generátor vypíše recepty bez `nouncrafting` s pomerom `q_o × base_o × buy / Σ q_i × base_i × sell < 1,5` |
| Vnútrodenná slučka | oneskorenie 1 deň (5.1) |
| Medzistaničná arbitráž (lacná ruda v bani, drahá tyč v továrni) | **zámerná** hra, platí cestou a časom; ohraničená clampmi DPS |
| Výťažnosť oblúkovej pece 1 : 1 | dizajn FU, nemeníme; riadok „Spracovanie tu“ ju iba ukáže |

---

## 9. Výkon

| Časť | Kde | Frekvencia | Odhad | Lazy pravidlo |
|---|---|---|---|---|
| Generátor | offline | pri update FU | sekundy (Python) | – |
| Načítanie `sb2_chains_rules.config` | každý kontext | raz | < 1 ms | pri prvom použití |
| Načítanie `edges` (≤ 200 položiek) | world strana stanice | raz | < 2 ms | pri prvom kroku stanice |
| `chain_input` | krok stanice | raz za deň na stanicu | ~70 položiek × ≤ 6 vstupov ≈ 400 násobení, < 0,2 ms | iba položky s hranou |
| Dostupnosť 5.4 | universe krok | raz za deň | +1 vetva na kategóriu, 200 staníc < 0,5 ms | – |
| Odvodené uzly | merchant hook | pri otvorení obchodníka | ≤ 300 položiek (ponuka + inventár) × ≤ 6 listov, < 0,5 ms + lookup assetu (meranie I0) | memo `(station, day)` |
| Blok Reťazec | terminál (klient) | pri výbere riadku | < 0,2 ms | iba pri zmene výberu |

Nič nebeží v `update` po frame-och. Cieľ < 1 ms na entitu platí s rezervou; jediná neznáma je cena `root.assetJson` so subpath, meria sa v I0 (`/sb2 perf`, F18).

---

## 10. Engine (návrh riadkov, `docs/engine-fork.md` neupravovať, doplní autor)

Jadro I1–I3 nevyžaduje zmenu forku. Voliteľné riadky:

| # | Zmena | Dôvod | Veľkosť | Stav |
|---|---|---|---|---|
| F35 | Odtlačok assetov za behu: zoznam načítaných zdrojov (meno, verzia z `_metadata`, hash) dostupný v Lua | spoľahlivá detekcia verzie FU namiesto sentinelov (4.6), rieši aj otvorenú otázku 3 v `economy-system.md` | S | voliteľné, v0.5+ |
| F36 | Export zlúčených receptov (po všetkých patchoch a modoch) ako JSON nástrojom forku (`dump_recipes`, vzor `asset_unpacker`) | generátor uvidí aj Arcana, Elithian a recepty iných modov bez vlastného parsera patchov | M | voliteľné, keď bude otázka 8 = áno |
| F37 | `root.assetJson` s voliteľným subpath bez výnimky pri chýbajúcom kľúči (vráti nil) | lacný lookup odvodených uzlov bez indexu (7.2) | S | iba ak meranie I0 ukáže, že výnimka je drahá |

Neskôr (v1.0+) môže reťazec bežať v natívnej simulácii F6 spolu s denným krokom; dáta sa nemenia.

---

## 11. Fázy

| Fáza | Obsah | Hotové keď |
|---|---|---|
| **I0** (meranie, bez runtime) | `tools/gen_chains.py` + testy, `--report`: histogram hĺbok, počty uzlov, cykly, `safe_ratio` < 1,2; meranie `root.assetJson` subpath v hre | čísla zapísané do sekcie 2 tohto docu, autor potvrdí strop uzlov |
| **I1** (v0.5) | +10 položiek (3.5), `sb2_chains_rules.config`, `chain_input` pre sledované položky, dôvod `reason.chain_input`, strop `chain_cap`, blok Reťazec a Spracovanie tu v termináli | unit testy 12.1 body 1–8, in-game 12.2 body 1–4 |
| **I2** (v0.5) | roly staníc, materializácia, 5.4 dostupnosť + `chain_cause`, kategória `crafting_material`, zvyšných ~51 položiek, `market.chain_shortage`, re-balans KI-031 | balance test prejde, in-game 12.2 body 5–7 |
| **I3** (v0.5 / v1.0) | odvodené uzly v merchant hooku (nákup aj F1 `sellPrices`), tooltip dôvod, šablóny pre klebety a `why` zmlúv | in-game 12.2 body 8–10 |
| v1.0+ | F35–F37, vstup pre Specialization Drift (11), opotrebenie lodí (21) podľa cien materiálov, natívny beh v F6; v2.0 ťažobné plošiny a vlastná stanica ako uzol | |

---

## 12. Test plan

### 12.1 Unit testy (`python3 tools/run_lua_tests.py`, Lua 5.1/5.3/5.4; `tools/test_gen_chains.py`)

1. Generátor: FU prekryje vanilla podľa cesty; `.recipe.patch` s `add /groups/-` sa aplikuje; `.recipe.disabled` ignorovaný; recept s `money` na vstupe a skupina `refinery` vynechané.
2. Generátor: kanonický recept (bežný pred strojom, najlacnejší, lexikografický); dva behy nad rovnakými dátami dajú bajtovo rovnaký súbor a rovnaký `fu_fingerprint`; zmena jedného receptu zmení odtlačok.
3. Generátor: SCC na fixture `coalore ↔ fu_carbon ↔ fu_carbonpure` a slučke miešača; hrany vnútri cyklu nie sú v `edges`; `cycles` ich vypíše.
4. Generátor: váhy každého receptu sa sčítajú na ≤ 1; listy odvodeného uzla ≤ `max_leaves`, každý ≥ `min_leaf_weight`; strop `max_derived_nodes` prekročený = chyba, nie orezanie; položka s cenou < 5 px nie je v návrhu sledovaných.
5. `chain_input`: príklad 5.1 (ruda +30 % → tyč +15 % na 2. deň, hrudník ≈ +6 % na 3. deň); clamp 0,8 / 1,3; player pressure a jitter vstupu ignorované; nový stav prvý deň = 1; catch-up 10 dní = jeden výpočet.
6. Kontrakcia: 60-dňová simulácia s umelým cyklom (A ← B ← A, váhy 1) a skokom +50 % konverguje k 1 a nikdy neprekročí clamp.
7. Anti-exploit property test: pre všetky `edges` a `derived` z reálneho generovaného súboru a náhodné `M` v medziach DPS platí `výkup výstupu ≤ nákup vstupov × guard` na tej istej stanici, ak `safe_ratio ≥ 1`; manipulácia player pressure nezmení `chain_input`.
8. Validácia: zlá `schema_version`, `pass_through ≥ 1`, neznáma kategória v `category_chains`, zlý typ `chain_input` / `chain_reason` v market state → chyba s jasnou správou; chýbajúce aditívne polia = defaulty.
9. Dostupnosť 5.4: huta so vstupom 0,2 vyrába `floor`, so vstupom 1,0 plne; `draw` odčerpá vstup; `chain_cause` = blokáda, ak je v systéme; `sb2_balance_test.lua` s reťazcami: pod 0,35 ≤ 5 % dvojíc.
10. Roly: `roleOf(exports)` pre všetky kombinácie; materializácia iba rolových položiek; zmena `exports` nezmaže stav.
11. Sentinely: 0/20, 3/20, 5/20 nesediacich → zapnuté, zapnuté s logom, vypnuté s bannerom.
12. i18n: všetky kľúče zo sekcie 6 v en/sk/cs, `cat.crafting_material`, typy denníka; veľkosť stavu huty so 176 položkami pod 80 KB (`sb2_storage.estimateJsonSize`).

### 12.2 In-game (fork build `C:\Users\rasti\sb2_engine`, hra pri inštalácii zavretá, `docs/local-testing.md`)

1. Stanica s terminálom, Seed demo: titánová tyč má blok Reťazec s rudou a počtom receptov; texty sk/cs/en bez rozbitých znakov (overiť `<-` aj `←`).
2. Admin blokáda v systéme stanice (alebo Seed demo s blokádou), `sb2.universe.advanceDay` 1×: ruda +X %, tyč zatiaľ bez `chain_input`; 2×: tyč ≈ +X/2 % s dôvodom „vstup: titánová ruda … (blokáda …)“; graf ceny (`price-history.md`) ukáže oneskorenie o deň.
3. Vykúpiť veľa rudy (player pressure +50 %), posunúť deň: tyč sa nepohne kvôli hráčskemu tlaku (iba prípadne cez dostupnosť, menej).
4. Detail rudy: riadok „Spracovanie tu“ sedí s ručným výpočtom z výkupných cien v termináli (pec 2 : 1, oblúková 1 : 1).
5. Stanica s `exports = ["refined_metal"]` (huta, `/spawnitem sb2_market 1 '{"sb2_exports":["refined_metal"]}'`): v termináli sú aj nové tyče a rudy I2; bežná stanica ich nemá v tabuľke.
6. Huta + blokáda rudy 3–5 dní: „Huta: vyrába 25–60 % (chýba ruda: blokáda …)“, cena tyčí stúpa, v Denníku `market.chain_shortage` s príčinou; po skončení blokády `_end`.
7. Načítať starý save (pred I2): žiadna chyba, stanice si ponechajú `exports`, nová kategória má dostupnosť 1,0.
8. Obchodník so zbrojou na stanici s drahým titánom: cena hrudníka T3 mierne vyššia, tooltip `priceReason` s dôvodom; predaj hrudníka (F1) za upravenú výkupnú cenu.
9. Co-op: klient vidí rovnaké ceny a blok Reťazec; klient so zámerne inou verziou `sb2_chains.config` vidí hlášku o rozdielnej verzii, ceny ostanú.
10. `/sb2 perf` (F18) pri otvorení obchodníka s plným inventárom hráča: hook < 1 ms; krok stanice huty < 2 ms; výsledky `python3 tools/local_dev.py results`.

---

## 13. Otvorené otázky pre autora (s navrhnutými odpoveďami)

| # | Otázka | Navrhovaná odpoveď |
|---|---|---|
| 1 | Koľko zmeny vstupu prejde na výrobok za úroveň? | **0,5** (0,6 u producenta), clamp 0,8–1,3; po I1 playteste doladiť v configu |
| 2 | Šíriť reťazec aj medzi stanicami (ruda drahá na stanici A zdraží tyč na B)? | **nie**, iba lokálne; medzi stanicami pôsobia konvoje a dostupnosť, inak by sa dôvody nedali čítať |
| 3 | Jedna nová kategória `crafting_material`, alebo hneď `reagent` + `textile`? | **jedna**; rozdeliť iba ak playtest ukáže, že nedostatok kože a ortuti sa nemá ťahať spolu |
| 4 | Nové položky I2 držať na každej stanici, alebo iba podľa roly? | **podľa roly** (5.3); inde ako odvodený uzol, stav ostane pod ~60 KB na bežnej stanici |
| 5 | Odvodené výrobky (zbroj, stroje) iba ako cena z reťazca, alebo aj vlastný dopyt (predaj 50 hrudníkov zníži ich cenu)? | **iba z reťazca** vo v0.5; vlastný dopyt až s 13 Colony Demand alebo ak sa ukáže farmenie predaja zbroje |
| 6 | Riadok „Spracovanie tu“: ukazovať aj FU stroje (oblúková pec 1 : 1)? | **áno**, kanonický recept + najlepší stroj z `inputsToOutputs`; hráč FU tie stroje pozná a je to jeho reálne rozhodnutie |
| 7 | Izotopové tyče (`plutoniumrod`, …): `refined_metal` alebo `fuel`? | ostávajú pri `uraniumrod` v `refined_metal`; rozhodne `power-grid-pipes.md` otázka 6, reťazec funguje v oboch |
| 8 | Zahrnúť recepty Arcana a Elithian Races (skupinka ich hrá)? | **áno, voliteľne** cez `--extra <unpacked>` v I2; natívne cez F36 neskôr |
| 9 | Pridať nové rudy (obsah)? | **nie** (sekcia 3.4); doplniť sledovanie existujúcich FU rúd (3.1–3.3) |
| 10 | Môže nová kategória zmeniť `exports` existujúcich staníc? | **nie**; uložené `exports` platia, novú kategóriu dostanú iba novo registrované stanice (overiť v `sb2_trade_flow.assignExports` pri I2) |
| 11 | Ukazovať strop reťazca (`chain_cap`) hráčovi? | **áno**, ako dôvod „strop reťazca“; transparentnosť je dôležitejšia než skryť, že ide o ochranu |
| 12 | Nový typ denníka `market.chain_shortage`, alebo stačí `market.shortage`? | **nový typ** so závažnosťou 1 a stropom 4/deň; bez neho by kronika a klebety nevedeli povedať „huta stojí, lebo blokáda“ |

---

**Rozhodnutie autora 2026-12-31:** všetky navrhnuté odpovede (1–12) prijaté. Riadky F35–F37 zapísané do `docs/engine-fork.md` ako voliteľné. Spúšťa sa fáza I0.

---

## 14. Stav

- **I0 hotové** (2026-12-31): `tools/gen_chains.py` + `tools/test_gen_chains.py`, merania v 2.6.
- **I1 hotové v kóde** (2026-12-31), in-game neoverené: `sb2_chains` (modifikátory `chain_input` a `chain_cap`, roly, odtlačok), rez výroby v `sb2_supply` (5.4), udalosti `market.chain_shortage(_end)(_wide)`, +10 položiek a kategória `crafting_material`, v termináli prepínač „Reťazec / Dôvody“ v detaile Trhu.
- **Odchýlky od návrhu:**
  1. Rozsah I1 zahŕňa aj roly, rez výroby, udalosti a kategóriu `crafting_material` (v sekcii 11 boli v I2).
  2. `category_chains` bez riadku `crafting_material ← food`: odber jedla v simulácii zvyšoval hlad frakcií a straty konvojov.
  3. `draw` 0,01 / 0,008 / 0,004 / 0,004 (návrh 0,05 / 0,04 / 0,02 / 0,02): zotavenie dostupnosti násobí ustálený odber 5×. Nový parameter `supply.full` 0,55, `supply.low` 0,25 (návrh: plná výroba iba pri 1,0 znamenal rez na 30–50 % dní staníc).
  4. Strop: `M_o ≤ M_in_w × max(1, safe_ratio × guard)` (návrh `max(1, safe_ratio) × guard` by pri tesných receptoch orezával aj neutrálnu cenu).
  5. Suroviny (kategória `ore`) nikdy nemajú vstupy (`generator.raw_categories`), inak by cykly strojov zrušili hrany ruda → tyč.
  6. Blok Reťazec nie je pod dôvodmi, ale za prepínačom (v detaile nie je miesto na oboje); odvodený hotový výrobok v ňom zatiaľ nie je (I3).
  7. Texty dôvodu vstupu sú v kľúčoch `chain.reason` / `chain.reasonCause`; `reason.chain_input` je iba krátky názov.
- **Balans** (`sb2_balance_test.lua`, 4 galaxie × 60 dní, 8 a 30 staníc): podiel dvojíc stanica × kategória pod 0,35 priemer 4,2 % / 3,5 %, najhoršie 8,9 % / 4,3 % (pred zmenou 3,1 % / 3,75 %, najhoršie 10,4 % / 5,0 %); rez výroby pod 50 % na 8,6 % / 4,5 % dní staníc; straty konvojov 7,9 % / 8,0 % (pred zmenou 3,3 % / 7,4 %, hranica testu 8 % je tesná).
- **Doladenie 2026-12-31** (32 galaxií × 60 dní, `M_in_w` strop a exporty vyššie):
  1. Nárast strát aj časť nárastu nedostatku spôsobila nová kategória `crafting_material`: stanica dostávala 2 exporty zo 7 namiesto zo 6, exporterov potravín ubudlo, pribudli hlad, blokády a vojny. Rez výroby ani `draw` na straty vplyv nemali. Kategória je teraz bonusový export (`export_bonus_categories` v `sb2_trade_flow.config`, šanca 0,3, navyše k 2 slotom); uložené galaxie ju raz doplnia prideleným staniciam; bez jediného exportera sa nespotrebúva.
  2. Riziko konvojov: `war_risk` 0,12 -> 0,07, `blockade_risk` 0,15 -> 0,09.
  3. Strop reťazca: nový `anti_exploit.min_headroom` 0,25 (8.4), 8 tesných receptov môže zdražieť.

| 32 galaxií × 60 dní | pred reťazcami | po I1 | po doladení |
|---|---|---|---|
| 8 staníc: nedostatok deň 30/60, priemer / najhoršie | 6,8 / 29,2 % | 6,7 / 33,9 % | 7,3 / 33,9 % |
| 8 staníc: nedostatok, všetky dni 10–60 | 14,6 % | 18,4 % | 14,7 % |
| 8 staníc: straty konvojov | 7,4 % | 8,0 % | 4,1 % |
| 8 staníc: rez výroby pod 50 % (stanico-dni) | – | 11,5 % | 11,2 % |
| 8 staníc: vojny na galaxiu / medián prvej vojny | 2,9 / deň 5 | 3,4 / deň 5 | 2,9 / deň 5 |
| 30 staníc: nedostatok deň 30/60, priemer / najhoršie | 3,3 / 10,6 % | 4,0 / 12,4 % | 3,1 / 11,9 % |
| 30 staníc: nedostatok, všetky dni 10–60 | 6,8 % | 9,0 % | 6,6 % |
| 30 staníc: straty konvojov | 7,2 % | 7,5 % | 4,6 % |
| 30 staníc: rez výroby pod 50 % | – | 4,8 % | 4,3 % |
| 30 staníc: vojny na galaxiu / medián prvej vojny | 3,9 / deň 5 | 4,6 / deň 5 | 4,1 / deň 5 |

- **Nesplnené:** cieľ „nedostatok ≤ 5 % pri 8 staniciach“ na 32 galaxiách nespĺňa ani ekonomika pred reťazcami. Vzorka dní 30 a 60 je okrem toho nespoľahlivá (vojny sú cyklické, priemer všetkých dní je dvojnásobný). Spotreba potravín 0,17 -> 0,15 dá ~5,0 %, ale menej vojen a neprejdú testy rytmu vojny; rozhodnutie autora.
- **Ďalej:** I2 (materializácia podľa roly, zvyšných ~51 položiek, tlačidlo filtra), I3 (odvodené uzly v merchant hooku). `KI-031`: hranicu 5 % zo sekcie 5.4 nespĺňala ani ekonomika pred reťazcami, test drží 20 %.
