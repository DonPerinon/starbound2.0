# Sledované komodity (v0.1 rozšírenie)

Stav: 2026-12-31: výrobné reťazce I1 (`docs/industrial-chains.md` 3.5) pridali 10 položiek (spolu 134) a kategóriu `crafting_material` (kategória s `ref_price` 40; kým nepríde I2, má iba 4 položky). Nové: `protociteore`, `morphiteore` (ore); `protocitebar`, `plutoniumrod`, `prisilitestar`, `nocxiumbar` (refined_metal); `leather`, `silk`, `fabric`, `lead` (crafting_material). Uložené trhy stanice dostanú nové položky pri najbližšej dodávke (`sb2_station_agent.ensureTracked`), uložené `exports` sa nemenia.

Stav: 2026-12-13. Rozširuje `item_overrides` v `mod/configs/sb2_economy_tags.config` z 3 na 124 položiek (design: `docs/economy-system.md` 4.3, kalibrácia baseline 4.3 "Kalibrácia"). Žiadna nová kategória, žiadna zmena FU cien.

## 1. Ako to vzniká

- `tools/commodities_curated.json` – ručne vedený zoznam itemov po kategóriách + konštanty škálovania + pár explicitných baseline (`overrides`) + `legacy_unverified` (item, ktorý v dátach FU/vanilla nenájdeme).
- `tools/gen_commodities.py` – prečíta cenu a vzácnosť itemu z rozbalených dát FU (víťazí nad vanilla, aplikuje `.patch` zmeny `/price`, `/rarity`) a prepíše **iba** objekt `item_overrides` v tags configu.
- Po update FU: `python tools/gen_commodities.py --fu <fu_unpacked> --vanilla <vanilla_unpacked>`; `--check` zlyhá, ak item v dátach chýba alebo je config zastaraný; `--report` vypíše tabuľku (cena, vzácnosť, baseline); `--offline-check` (bez dát) overí zhodu configu so zoznamom, duplicity a kategórie.
- Dáta FU sa nikdy nemenia. Cena z obchodníka sa škáluje pomerom `final/base` (`docs/merchant-hook.md`), baseline len určuje, ako ťažko sa cena hýbe pri transakcii hráča.

## 2. Vzorec baseline

```
baseline = category_default * clamp((ref_price / price) ^ 0.5, 0.05, 2.5) * rarity_factor
```

`ref_price` per kategória: ore 20, food 60, fuel 10, refined_metal 40, medicine 60, advanced_component 100. `rarity_factor`: common 1, uncommon 0.6, rare 0.35, legendary 0.15, essential 0.1. Cena chýba alebo je 0 -> násobok 1. Výsledok na 2 platné cifry, min. 1. Lacný item sa teda obchoduje vo väčšom objeme, drahý a vzácny v menšom. Hodnoty zostávajú educated guesses (otvorená otázka č. 5 v economy doc), re-kalibrácia je zmena JSON bez migrácie.

Explicitné baseline: `liquidwater` 600 (pôvodná hodnota), `coalore` 300, `liquidoil` 200, `liquidfuel` 150, `liquidmilk` 300, `bottledwater` 350, `corefragmentore` 80, `diamond` 8, `fu_hydrogen` 200; `titaniumbar` ostáva bez poľa (default kategórie 100, ako pred zmenou).

## 3. Zoznam (počty)

| Kategória | Počet | Obsah |
|---|---|---|
| ore | 27 | rudy a minerály (železo..solarium, urán, plutónium, prisilit, nocxium, diamant, FU soli, uhlík) + legacy `corefragment` |
| refined_metal | 21 | pláty/tyče (meď..durasteel), rafinované aegisalt/ferozium/violium, solariumstar, uránová tyč, morphit, grafén, kremík, plast, sklo |
| fuel | 15 | kvapalné palivá a oleje, tuhé palivo, mech palivo, biofuel, katalyzátor, vodík, hélium-3, radiény |
| food | 28 | voda, mlieko, vajcia, chlieb, obilniny, zelenina, ovocie, surové mäso, nápoje |
| medicine | 13 | obväzy, medkity 1-3, stimy, masť, antidotum, nanowrap, spray na popáleniny |
| advanced_component | 26 | batérie, čipy, procesory, cievky, jadrá (power/nuclear/particle/plasma/hydrogen), precursor diely |
| crafting_material | 4 | koža, hodváb, látka, olovo (filter v termináli nemá vlastné tlačidlo, sú pod „všetko“) |

Stavebné materiály (kamenné bloky, drevo): vynechané, `.matitem` bloky majú cenu 0 a design nemá pre ne kategóriu. Sklo a plast idú ako `refined_metal` (rafinovaný priemyselný materiál); samostatná kategória by potrebovala schválenie architekta. Ďalšie jedlo (hotové jedlá, ovocie) je vynechané kvôli veľkosti stavu (sekcia 4).

## 4. Veľkosť stavu

Zmerané `sb2_storage.estimateJsonSize` na čerstvom market stave (`sb2_market_state.ensureItem` + `recomputeAll`): **~413 B na item**, stav so 3 itemmi 1,4 KB, s 124 itemmi **51 KB**, po 5 dňoch bez udalostí rovnako (51,4 KB). Eventy a `top_reasons_cache` pridajú navrch.

| Itemov / stanicu | Veľkosť stavu | Staníc v 3 MiB soft limite |
|---|---|---|
| 3 | 1,4 KB | ~2200 |
| 60 | 25 KB | ~125 |
| 124 | 51 KB | ~61 |
| 172 | 71 KB | ~44 |

Dôsledky:
- Ak by sa stav všetkých staníc ukladal do 4 MiB mod storage (M4 plán rátal so 5-20 KB na stanicu), s 124 itemmi vojde cca 60 staníc, nie 200-800. Merchant hook čítá stav z world property stanice (`getProperty` ~51 KB namiesto ~1,4 KB, parse raz za 20 s cache).
- Odporúčaný follow-up (nie je súčasťou tohto PR): stanica sleduje iba podmnožinu podľa špecializácie planéty (design "špecializácia planét") alebo sa záznam itemu skráti (kratšie kľúče, bez `params` kópie).
- Co-op zrkadlo posiela iba kategóriové priemery, počet itemov ho neovplyvňuje.

## 5. Známe vedľajšie efekty

1. `sb2_trade_flow._itemsFor` berie prvé `items_per_convoy` (3) mená kategórie v abecednom poradí; s veľkým zoznamom by konvoje stále vozili tie isté 3 itemy (napr. ore: `aegisaltore`, `coalore`, `corefragment`). Treba rotáciu alebo `export_items`; mimo tohto PR. Testy trade_flow preto používajú fixture s pôvodnými 3 itemmi.
2. `sb2_trade_stall` predáva `corefragment`, ktorý v dátach FU/vanilla neexistuje (správne je `corefragmentore`, "Core Fragment"). Položka `corefragment` ostáva v configu ako `legacy_unverified`, aby testy a stánok fungovali; `corefragmentore` je pridaný popri nej.
3. Item bez tagu v FU (väčšina) sa sleduje iba cez `item_overrides`, nie cez `tracked_fu_tags`.

## 6. Skupiny komodít (dlhý chvost)

Stav: 2027-01-02, testy `mod/tests/sb2_commodity_groups_test.lua`, v hre neoverené.

Jednotlivé sledovanie všetkého je drahé (meranie, Lua 5.1: 995 položiek = denný krok 24 ms a market stav 479 KB na stanicu; 143 položiek = 2,7 ms a 70 KB; 134 položiek = 2,3 ms a 66 KB). Preto má stanica popri 134 komoditách **jeden trhový záznam na skupinu** (`sb2grp_<skupina>`).

| Skupina | Kategória ekonomiky | Baseline | Členov | Obsah |
|---|---|---|---|---|
| ore | ore | 300 | 19 | ostatné rudy |
| metal | refined_metal | 200 | 13 | ostatné ingoty a zliatiny |
| material | crafting_material | 400 | 148 | remeselné a spracované materiály, obchodný tovar |
| component | advanced_component | 60 | 32 | súčiastky od 250 px, upgrade moduly |
| crop | food | 800 | 196 | plodiny, suroviny, polotovary varenia |
| meal | food | 300 | 279 | hotové jedlá |
| drink | food | 200 | 112 | nápoje |
| medicine | medicine | 100 | 49 | zdravotnícke veci |
| fuel | fuel | 150 | 13 | ostatné palivá |

- **Členstvo** generuje `tools/gen_commodity_groups.py` z asset poľa `category` (pravidlá a výnimky v `tools/commodity_groups_rules.json`) do `mod/configs/sb2_commodity_groups.config`; po update FU `--check` / prepísať. Jednotlivo sledovaná položka do skupiny nikdy nepatrí.
- **Cena**: záznam skupiny je bežná trhová položka (dostupnosť kategórie, blokády, hráčsky tlak, história, graf). Obchodník násobí cenu člena pomerom `final/base` skupiny orezaným na 0,6–1,6; v tooltipe je riadok „Cena skupiny: …“.
- **Predaj hráča**: nesledované predmety jednej skupiny sa v TradeReporte spoja do jedného riadka; jednotky = hodnota v cenách FU / referenčná cena skupiny (medián cien členov), takže platia bežné stropy (1000 na riadok, 2000 na hráča a deň). Do reputácie sa skupiny nezapočítavajú (ako doteraz).
- **Obmedzenie výkupnej ceny**: engine (F1) berie `sellPrices` ako celé číslo za kus. Pre členov skupín sa zapíše iba vtedy, keď sa zaokrúhlením líši od presnej ceny najviac o 10 %, teda pri výkupe 20 % typicky od ceny FU ~25 px. Lacnejšie veci (veľa plodín za 5–10 px) predávaš za cenu FU, ale ich predaj skupinu stále tlačí dole a nákup u obchodníka je drahší či lacnejší. Riešenie je engine zmena (desatinné `sellPrices`, zaokrúhliť až celý stoh), mimo tohto PR.
- **Mimo**: kvapaliny ako itemy (okrem sledovaných majú cenu 0), bloky a stavebné materiály (cena 0), zbrane, brnenie, mech diely, fosílie, artefakty, gény, semená (objekty), itemy z iných modov (Arcana, Elithian).
- **Save**: bez zmeny schémy; uložené trhy dostanú záznamy skupín pri najbližšej dodávke (`ensureTracked`).

