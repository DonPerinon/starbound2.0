# Pašovanie a čierny trh (`sb2_smuggling`) – Design Document (feature 32 Smuggling & Black Market, v1.0)

> **Stav:** v1 draft (2026-12-31), bez kódu. Nápad autora 2026-12-31 (`docs/roadmap.md`, blok nápadov, riadok 32: „zakázaný tovar, colné kontroly frakcií, blokáda ako príležitosť, čierny trh ovládaný gangom“).

Každá frakcia má zoznam **kontrabandu** (JSON, s dôvodom ku každej položke). Keď hráč príde na stanicu, ktorej sféru frakcia drží, colníci ho s istou pravdepodobnosťou skontrolujú. Pravdepodobnosť je číslo s rozpadom na riadky („kontrola 34 %: Florani 20 %, vojna s Apexmi +10 %, Podozrivý +10 %, korupcia Steel Snakes −6 %“) a hráč ju vidí **pred** cestou. Nájdený kontraband znamená voľbu: zaplatiť pokutu, podplatiť (s viditeľnou šancou), alebo odmietnuť a čeliť colníkom. Druhá strana mince je **čierny trh** na staniciach v území gangu a na staniciach bez zákona: platí najviac tam, kde sú clá najprísnejšie, a gang si pamätá, kto s ním obchoduje. Blokáda sa mení na príležitosť: blokovaná stanica platí za tovar viac, blokujúca frakcia ho však zachytáva.

Inšpirácia: Elite Dangerous (kontraband podľa jurisdikcie, skenovanie pri dokovaní, pokuta vs. odmena na hlavu, čierny trh), X4 (police scan, nelegálny tovar podľa frakcie, reputácia u pirátskych frakcií), EVE (customs vo vysokom security, riziko ako číslo), Stellaris (každý modifikátor je riadok).

Súvisiace: `docs/faction-reputation.md` (úrovne, zdroje, stropy, podiel skupiny, pokuta 6.4, strategický tovar 4.3), `docs/gang-networks.md` (územie, sila, patrón, archetyp `smugglers`, intel, výpalné), `docs/convoy-escort.md` (riziko z gangov/vojen/blokád, stratené konvoje, vzor prijatia zákazky a výplaty), `docs/delivery-contracts.md` (nástenka, claim/odovzdanie, outbox, F15), `docs/bounty-integration.md` (8: wanted ciele, väzba na 19), `docs/event-log.md`, `docs/station-gossip.md` (hook príchodu `on_station`), `docs/economy-system.md` (dôvody cien, hook-inbox), `docs/influence-system.md` (sféry, blokády, vojny), `docs/auto-stations.md` (čo je stanica), `docs/merchant-hook.md` (F1 `sellPrices` + `priceReason`), `docs/coop-mirror.md` (F4), `docs/engine-fork.md`, `docs/planned-features-analysis.md` (06, 12, 19).

## Out of scope tohto dokumentu

- **Clá a embargá ako rozhodnutie frakčnej AI** (12 Tariffs & Embargoes). Tu je iba rozhranie: embargo, keď vznikne, je ďalší zdroj kontrabandu (3.3).
- **Zachytenie v priestore a súboj lodí** (06 Blockade Running, Tactical Space Combat, v1.0+). Tu je blokáda „kontrolný bod pri príchode“ bez boja lodí; 06 ho neskôr nahradí stretnutím nad rovnakým modelom rizika (6.4).
- **NPC lovci odmien na hráča** (19 Wanted Level & Bounty Hunters). Tento doc definuje notorietu a záznam „hľadaný“ (8), ktorý 19 číta; encounter s lovcami robí 19.
- Prepad konvojov hráčom (06, 14), krádež tovaru zo stanice, vreckové krádeže.
- PvP (hráč udá hráča, hráč colník), anti-cheat (trust-based co-op, `vision.md`).
- Zmena FU/vanilla balansu: ceny, recepty a efekty FU drog, FU obchod s tovarom vesmírnej stanice (`spaceStation`), FU obchodník `humansmuggler` ostávajú bit po bite rovnaké.

---

## 1. Ciele

| Cieľ | Princíp |
|---|---|
| Kontraband je data-driven per frakcia, každá položka má dôvod („narkotiká: zákon Floranov“, „palivo: vojnový režim do konca vojny s Apexmi“) | Data-driven, Transparent depth |
| Riziko kontroly je číslo s rozpadom, viditeľné pred cestou (terminál, rádio pri vstupe do systému) aj v momente kontroly | Transparent depth: hráč nehádá ČO, iba či to riskne |
| Nič sa hráčovi nezoberie bez voľby a bez vety prečo; žiadne tiché mazanie inventára | No silent failures |
| Pašovanie je slučka s rozhodnutím: kúpiť lacno tam, kde je tovar legálny alebo lacný, predať draho tam, kde je zakázaný, a zvážiť riziko, skrytý náklad, úplatok a reputáciu | depth loop „rozhodnem sa → galaxia zareaguje → vidím prečo“ |
| Blokáda dáva obchodníkovi príležitosť s čitateľným rizikom, nie iba vyššiu cenu | Emergent storytelling |
| Gang je obchodný partner aj cieľ lovu: dôvera gangu a lov jeho členov sú v napätí | prepojenie 27 a 32 |
| FU obsah ako kontraband (FU drogy, FU `fucontrabandgoods`) cez zoznamy a tagy, žiadna zmena FU súborov | FU compatibility first |
| Kontrola raz za príchod, výpočty O(inventár) na klientovi, O(1) na hoste, denný krok O(hráči) | Performance < 1 ms |
| Co-op: kontrola je osobná (každý nesie svoj inventár), následky osobné + podiel skupiny podľa reputácie | SP-first, co-op compatible |

**Nie je cieľom v1.0 jadra:** súboj lodí pri blokáde, lovci odmien (19), kradnutý tovar z konvojov ako trh (v2.0), korupcia podľa osobnosti frakcie (s personality v1.0, ale až po jadre).

---

## 2. Čo už existuje a čo z toho vyplýva

### 2.1 Vanilla a FU (grep 2026-12-31 v `C:\Users\rasti\sb_vanilla_unpacked` a `C:\Users\rasti\fu_unpacked`)

Stĺpec **O** = overené v súboroch, **P** = predpoklad, overiť testom.

| Fakt | Kde | Dôsledok | |
|---|---|---|---|
| FU má tovar `fucontrabandgoods` („Contraband“, „valuable for the wrong kinds of people“) ako **menu** (`currency`, `playerMax 99999`), nie ako item v inventári | `fu_unpacked/items/generic/tradegoods/fucontrabandgoods.currency`, `currencies.config.patch` | FU-natívny kontraband; čítame `player.currency("fucontrabandgoods")`, konfiškujeme `player.consumeCurrency`. Nedá sa schovať do slotu, preto má vlastné pravidlo skrytia (5.1) | O |
| FU obchod hráčskej vesmírnej stanice obchoduje 8 druhov tovaru, `fucontrabandgoods` má `basePrice 1000`, `baseAmount 5`, žiadnu stanicu s nadbytkom | `fu_unpacked/interface/scripted/spaceStation/spaceStationData.config:62` | referenčná cena kontrabandu pre pokuty a čierny trh (config, nie natvrdo); FU obchod stanice sa nemení | O |
| FU NPC `humansmuggler` („Smuggler – Black market goods“), `baseType merchanttenant`, `buyFactor 5.0`, `sellFactor 0.4`, pool `humansmuggler`; tovar: `devilsbargain`, `thesauce`, `apexbrainjar`, `mantizanwine`, `snarshedgarflipps`, `orphanpaste`, `aichip`, `fucontrabandgoods`, `powderednarcotics`, `myphisinjector`, `greghead`, `poutine` | `fu_unpacked/npcs/unsorted-anid/humansmuggler.npctype`, `npcs/merchantpools.config.patch:1287`, `tenants/vanillaraces/humansmuggler.tenant` | (1) predloha vzhľadu nášho prekupníka (FU `fuoperative*` zbroj), (2) zdroj zoznamu „tovar čierneho trhu“, (3) legálny zdroj kontrabandu v kolónii hráča (FU tenant), nič nemeníme | O |
| FU drogy, napr. `powderednarcotics` („Absolutely illegal in 97 sectors“), `category: "medicine"`, `price 500`; recepty v `recipes/radienshopdrug/` (`thesauce`, `devilsbargain`, `myphisinjector`, `powderednarcotics`) | `fu_unpacked/items/generic/loot/powderednarcotics.consumable` | FU sama tieto itemy rámuje ako nelegálne; zoznam `narcotics` v configu (3.2). Kategória `medicine` je príliš široká, preto zoznam podľa mena, nie podľa kategórie | O |
| Vanilla stráže pri krádeži menia tím na nepriateľský (`accuse.behavior`: `setDamageTeam` → `hostileDamageTeam {type: enemy}`), NPC skript `bmain.lua` vie `npc.setDamageTeam`, `npc.setAggressive` | `behaviors/npc/accuse.behavior:15, 200`, `npcs/bmain.lua:177, 256` | precedens pre „odmietnutie → colníci zaútočia“ bez nového systému boja; vlastní colníci použijú rovnaký vzor (4.6) | O |
| Hráčske API inventára: `player.hasCountOfItem`, `player.itemsWithTag`, `player.currency`, `player.consumeItem`, `player.consumeCurrency`, `player.interact` | vanilla Lua API | sken inventára na klientovi bez enginu; či `hasCountOfItem` započíta aj kurzor (swap slot) a vybavenie, treba overiť (P1) | O (API), P (rozsah slotov) |
| Loď hráča je samostatný svet (`ClientShipWorld`), kontajnery lode sú na nej | engine | čo ostane na lodi, na stanicu nejde; kontrola je **dovozná**, nie „čo vlastníš“ (4.2) | O |
| Vanilla/FU nemá clá, kontrolu pri príchode ani notorietu (grep `customs`, `contraband` mimo vyššie uvedeného = flavor texty a kódexy) | – | nič neduplikujeme | O |

### 2.2 Náš mod

| Súčasť | Čo dáva pašovaniu | Stav |
|---|---|---|
| `sb2_faction_state` (`sphereOwner`, blokády, vojny) | kto vyberá clo, vojnový režim, blokádny kontrolný bod | kód |
| Reputácia (`sb2_rep_*`, `rep_tiers` v doručení, zrkadlo `r/<uuid>`) | úroveň hráča mení šancu kontroly a úplatku; nové zdroje zmien (10.2) | v0.5 jadro, kód |
| Hook príchodu `on_station` v `sb2_agent_relay` (G1 klebiet) | klient vie, že vstúpil na stanicu a jej `station_id` | kód (G1), čaká na test |
| Merchant hook + F1 (`sellPrices`, `priceReason`), F15 (`scriptPaneButton`) | ceny čierneho trhu s dôvodom, „Zadné dvere“ u obchodníka | kód / fork |
| TradeReport (`rep_lines`, F13) | predaj kontrabandu legálnemu obchodníkovi | kód |
| Gangy (27) | územie, sila, patrón, archetyp `smugglers`; korupcia colníkov, kto vlastní čierny trh | návrh |
| Eskorta (31) | model rizika so zdrojmi, `lost` konvoje, vzor prijatia a výplaty (`escortCollect`) | návrh schválený |
| Zmluvy (02) | nástenka, outbox, claim/odovzdanie | kód (v0.5 jadro) |
| Event Log, klebety (23) | záznamy `customs.*`, `smuggling.*`; klebety o razii a čiernom trhu bez novej práce | kód |
| F12 `entityDeath` | zabitie colníka | kód fork |

**Dôsledok:** jadro pašovania je dátová vrstva (pravidlá kontrabandu, riziko) + jeden ScriptPane colnej kontroly + jeden NPC typ colníka + rozšírenie merchant hooku. Žiadna nová infraštruktúra prenosu.

---

## 3. Kontraband

### 3.1 Definícia

Kontraband je **dvojica (frakcia, item)** s dôvodom. Ten istý item môže byť legálny u Avianov a zakázaný u Floranov. Pravidlo sa vyhodnocuje iba tam, kde frakcia vyberá clo (4.1) alebo blokuje (6).

| Druh pravidla | Zhoda | Príklad | Zdroj dát |
|---|---|---|---|
| `items` | presný názov itemu | `powderednarcotics`, `thesauce` | config |
| `tags` | `itemTags` itemu (`player.itemsWithTag`) | `weapon` (zbrane) | config |
| `currencies` | FU mena | `fucontrabandgoods` | config |
| `categories` | kategória `sb2_economy_tags` (ore, food, fuel, refined_metal, medicine, advanced_component) | `fuel` vo vojnovom režime | `sb2_economy_tags` (zoznam sledovaných itemov kategórie) |
| `lists` | odkaz na zdieľaný pomenovaný zoznam | `"@narcotics"` | config `lists` |

FU `category` z itemConfigu sa **nepoužíva** ako zhoda: je príliš hrubá (`medicine` obsahuje obväzy aj Bigraxian Hellpowder). Kto chce celú FU kategóriu, vygeneruje zoznam nástrojom (`tools/`, vzor `fu_i18n`) do configu; runtime nikdy neenumeruje assety.

### 3.2 Statické zoznamy (default, autor doladí)

| Zoznam (`lists`) | Itemy (overené v FU) | Dôvod (`smug.reason.<id>`) | Kto ho zakazuje (default) |
|---|---|---|---|
| `narcotics` | `powderednarcotics`, `thesauce`, `devilsbargain`, `myphisinjector` | „narkotiká“ | všetky frakcie okrem tých s `lawless: true` |
| `fu_contraband` | mena `fucontrabandgoods` | „pašovaný tovar“ | všetky frakcie |
| `black_tech` | `aichip` | „nelicencovaná AI“ | Apex, Glitch (návrh, flavor) |
| `apex_forbidden` | `apexbrainjar` | „zakázané Miniknogom“ | iba Apex |
| `sb2_packages` | `sb2_smuggled_package` (9.1) | „neznámy balík bez dokladov“ | všetky frakcie |

Nádoby skrytého nákladu `sb2_sealed_crate` (5.1) **nie sú** kontraband samy osebe; kontrola vidí ich obsah iba pri odhalení.

### 3.3 Dynamické pravidlá (zo stavu galaxie)

| Pravidlo | Platí, keď | Kontraband | Výnimka | Dôvod |
|---|---|---|---|---|
| `war_regime` | vlastník stanice F je vo vojne | `categories: ["fuel"]`, `tags: ["weapon"]` (rovnaké ako strategický tovar, `faction-reputation.md` 4.3) | hráč Dôveryhodný a vyšší u F („povolenie“) | „vojnový režim: palivo a zbrane bez povolenia (vojna s Apexmi)“ |
| `blockade_cargo` | systém stanice blokuje frakcia F (6) | kategórie `blockade_relief` (food, medicine) + `fuel` | hráč Ctený a vyšší u F | „blokáda Apexov: zásoby pre blokovanú stanicu“ |
| `embargo` (rezervované, 12) | F vyhlási embargo na kategóriu / frakciu | podľa embarga | podľa 12 | „embargo Floranov na …“ |

Dynamické pravidlá sa počítajú z `faction_state` pri každom dotaze (čistá funkcia), nič sa neukladá. Koniec vojny alebo blokády pravidlo okamžite zruší.

### 3.4 Zoznam kontrabandu pre hráča

Výstup `sb2_contraband.listFor(faction, station_ctx, player_ctx)` = zoradené riadky `{ rule, items|tags|categories|currencies, reason, until? }`. Rovnaký výstup čítajú terminál (11.1), colná kontrola (4) a ceny čierneho trhu (7.3). Klient porovná riadky so svojím inventárom a ukáže „máte pri sebe“.

---

## 4. Colná kontrola

### 4.1 Kde a kedy

| Pravidlo | Default |
|---|---|
| Kde | svet registrovaný ako stanica ekonomiky (`auto-stations.md`, terminál) s vlastníkom sféry F (`sphereOwner`, vplyv ≥ `sphere_threshold`) |
| Neutrálna stanica (bez vlastníka) | žiadna kontrola („bez zákona“, 7.1) |
| Peacekeeper stanice | voliteľne „galaktický zákon“ (iba `narcotics`, základ 0,15, reputáciu u frakcií nemení, notorietu áno); otvorená otázka 6 |
| Kedy | pri každom **príchode** hráča na svet stanice (warp, beam, teleport), hook `on_station` (`station-gossip.md` 6.2); nie počas pobytu |
| Kolónia hráča, loď hráča, planéty bez registrácie, misie | nikdy |

### 4.2 Čo hra vie o náklade (realita 2D Starbound)

| Otázka | Odpoveď | Prečo je to v poriadku |
|---|---|---|
| Kto skenuje? | **klient hráča** (player script), hneď v `on_station`, pred prvým vstupom do UI. Výsledok = **manifest** `[{ k = item|cur|crate, name, count, rule }]` iba s položkami, ktoré sú pre túto stanicu kontraband, + `clean = true/false` | server (world/universe) nemá API na inventár hráča; co-op je trust-based (`vision.md`) |
| Čo sa skenuje? | hlavný inventár (všetky tašky), kurzor, akčná lišta, vybavenie a ruky (P1), meny | „čo nesieš na stanicu“ |
| Úložisko lode? | **nie**. Kontajnery lode sú na inom svete. Kontrola je **dovozná**: tovar nechaný na lodi na stanicu nevstúpil a nemôže sa tam predať | zámer, nie diera: kto chce kontraband predať na stanici, musí ho priniesť |
| Ako sa zistia tagy a zoznam? | `player.itemsWithTag(tag)` pre `tags`, `player.hasCountOfItem({ name })` pre `items` a rozbalené `categories`, `player.currency(name)` pre meny, `player.itemsWithTag("sb2_sealed_crate")` pre nádoby; cache `root.itemConfig` na session | O(pravidlá × položky), raz za príchod |
| Hodnota nákladu | `Σ count × base_price(item)` (FU `price` z `root.itemConfig`, pri mene `currency_prices` v configu: `fucontrabandgoods` 1000) | pokuta a úplatok v pásme FU cien, nič sa neprepisuje |

Manifest sa vytvorí **aj pre čistého hráča** (`clean = true`): rozhodnutie o kontrole nesmie prezradiť, či hráč niečo nesie, a čistá kontrola je bežná vec („Colná kontrola Floranov: v poriadku.“).

### 4.3 Riziko kontroly (čitateľný vzorec)

```
p_inspect = clamp( base_owner
                 + tier_mod[úroveň hráča u F]
                 + war_mod          (F vo vojne)
                 + blockade_mod     (stanica je blokovaná, F je obeť: colníci sú benevolentní)
                 + notoriety_mod[úroveň notoriety, 8]
                 + marked_mod       (hráč „označený“ frakciou F, 6.3)
                 − corruption       (stanica v území gangu: gang.strength × corruption_per_strength)
                 , p_min, p_max )
```

| Člen | Default | Riadok dôvodu (príklad) |
|---|---|---|
| `base_owner` | 0,20 (frakcia môže mať vlastnú `customs.base` v `sb2_contraband.config`, napr. Apex 0,30, Hylotl 0,15) | „Florani: bežná kontrola 20 %“ |
| `tier_mod` | Úhlavný nepriateľ = 1,0 (vždy); Nepriateľ +0,25; Podozrivý +0,10; Neutrálny 0; Dôveryhodný −0,05; Ctený −0,10; Spojenec −0,15 | „Podozrivý u Floranov +10 %“ |
| `war_mod` | +0,10 | „vojna s Apexmi +10 %“ |
| `blockade_mod` | −0,10 | „blokáda: stanica berie všetko −10 %“ |
| `notoriety_mod` | 0 / +0,05 / +0,15 / +0,25 | „Známy pašerák +15 %“ |
| `marked_mod` | +0,20 na `marked_days` | „označený Apexmi do dňa 152 +20 %“ |
| `corruption` | `strength × 0,15` (gang 0,6 → −0,09) | „korupcia Steel Snakes −9 %“ (pri neznámom gangu „neidentifikovaný gang“) |
| `p_min`, `p_max` | 0,02, 0,90 (Úhlavný nepriateľ ignoruje `p_max`) | – |

**Riziko odhalenia** pre hráča, ktorý kontraband nesie: `p_caught = p_inspect × p_find`, kde `p_find` je 1,0 pre otvorene nesený tovar a nižšie pre skrytý náklad (5). UI vždy ukazuje oba stupne: „kontrola 34 % · skrytý náklad nájdu 40 % → odhalenie 14 %“.

Hod je deterministický: `roll = sb2_prng.unit(world_seed, "customs", uuid, station_id, arrival_seq)`. `arrival_seq` je počítadlo príchodov hráča na hoste; nový príchod = nový hod, odpojenie a návrat počas otvorenej kontroly hod **neopakuje** (4.7).

### 4.4 Priebeh

```
klient (player script, on_station)
  1. station_id + manifest (4.2) + arrival_id = "<uuid>:<station>:<clock>"
  2. sb2.universe.customsArrival { v, arrival_id, uuid, name, station_id, manifest, crate_info, ship_dampener? }
universe host (sb2_smuggling_host)
  3. vlastník, úroveň, vojna, blokáda, notorieta, gang → p_inspect s riadkami (rovnaká čistá funkcia ako v UI)
  4. arrival_seq++ ; hod; ak blokovaný systém → najprv blokádna kontrola (6.2)
  5. výsledok: none | clean | found ; pri found uloží pending_inspection[uuid] (TTL) a vráti verdict
klient
  6. none  → nič (žiadna hláška)
     clean → rádio „Colná kontrola Floranov: v poriadku.“ (1 riadok, bez okna)
     found → otvorí ScriptPane sb2_customs s nájdenými položkami, hodnotou, voľbami a šancami (4.5)
```

`found` nastane, keď `roll < p_inspect` a aspoň jedna položka manifestu prejde `p_find` (hod na položku nádoby `sb2_prng.unit(..., "find", crate_id)`). Otvorene nesené položky sa nájdu vždy, keď je kontrola.

### 4.5 Voľby pri nájdení

| Voľba | Čo sa stane | Pixely | Reputácia u F (`faction-reputation.md`, nové zdroje 10.2) | Notorieta (8) |
|---|---|---|---|---|
| **Odovzdať a zaplatiť** | nájdené položky sa skonfiškujú, pokuta | `fine_pct` (0,5) × hodnota, min 100 px; vojnový režim a blokádny tovar iba 0,25 | `customs_fine` −15 | +5 |
| **Podplatiť** (šanca viditeľná) | úspech: tovar ostáva, hráč pokračuje; neúspech: konfiškácia + pokuta × 1,5 | úplatok `bribe_pct` (0,4) × hodnota, min 150 px, zaplatený vopred, pri neúspechu prepadá | úspech 0; neúspech `customs_bribe_fail` −25 | úspech +1; neúspech +8 |
| **Odmietnuť** | colníci zaútočia (4.6), hráčovi sa zakáže obchod na stanici (`ban_days` 3) | 0 | `customs_resist` −60 | +20 |
| (odchod zo sveta s otvorenou kontrolou) | = útek: bez konfiškácie, zákaz obchodu na stanici | 0 | `customs_flee` −40 | +10 |

**Šanca úplatku** (číslo v okne, deterministický hod `"bribe", arrival_id`):

```
p_bribe = clamp( 0.55 + tier_bonus + corruption_bonus − notoriety_malus − value_malus , 0.05, 0.90 )
tier_bonus:     Nepriateľ −0.25, Podozrivý −0.10, Neutrálny 0, Dôveryhodný +0.05, Ctený +0.10, Spojenec +0.15 (Úhlavný: úplatok nejde)
corruption:     stanica v území gangu: + strength × 0.25
notoriety:      0 / 0.05 / 0.15 / 0.30
value_malus:    + 0.05 za každých 5000 px hodnoty nad 5000 (veľký náklad sa podpláca ťažko)
v1.0 personality (po jadre): Trader +0.10, Defender −0.10
```

Okno ukáže: „Úplatok 680 px · šanca 55 % (základ 55 %, Podozrivý u Floranov −10 %, korupcia Steel Snakes +10 %)“; Známy pašerák by pridal riadok −15 %, náklad nad 5000 px riadok „veľký náklad −5 %“.

Nedostatok pixelov na pokutu: zaplatí sa, čo hráč má, zvyšok sa prevedie na body (`customs_debt`: −1 reputácie za 25 px, rovnaký kurz ako `fine` v reputácii) s riadkom v okne. Hráč nikdy nejde do mínusu pixelov a nikdy nestratí viac, než okno ukázalo.

### 4.6 Colníci pri odmietnutí

| Prvok | Návrh |
|---|---|
| NPC | `sb2_customs_officer_<frakcia>` (2–3, rasa z `home_races` frakcie, zbroj a zbrane v pásme tieru sveta; FU dependency je tvrdá, výzbroj môže byť FU) |
| Spawn | world kontext (agent stanice) na pozícii hráča ± 8–15 dlaždíc s `beamin`; `persistent: false`, uniqueId `sb2_co_<arrival_id>_<i>` po kontrole `world.findUniqueEntity` (F16) |
| Správanie | vanilla vzor `accuse.behavior`: spawn ako priateľskí, po odmietnutí `setDamageTeam(enemy)` a cieľ = hráč; po smrti hráča, jeho odchode alebo `officer_timeout` (120 s) `beamout` |
| Co-op | bez F33 sú colníci nepriateľskí ku **všetkým** hráčom (vanilla tím `enemy`); ostatní hráči môžu pomôcť alebo odísť; s F33 iba k odmietajúcemu hráčovi |
| Zabitie colníka | F12 smrť `sb2_customs_officer_*` zabitého hráčom → `customs_officer_kill` −40 / colník (denný strop −200 spolu s `npc_kill`), notorieta +5 |
| Loot | `dropPools` prázdne (žiadne farmenie) |
| Vanilla stráže stanice | nemeníme ich; ak sa pridajú, je to vanilla reakcia (P3) |

Zákaz obchodu (`ban`) = merchant hook odmietne interakciu popupom s dôvodom („Florani vám na Fenrir Hub tri dni nepredajú: odmietnutá colná kontrola“), rovnaký mechanizmus ako odmietnutie Úhlavného nepriateľa. Prenáša sa ako `customs_bans` v doručení (13.3).

### 4.7 Proti zneužitiu

| Zneužitie | Ochrana |
|---|---|
| Kontraband nechať na lodi a doniesť neskôr | každý príchod je nový hod; „preklarovaný“ stav neexistuje; je to dovozná kontrola, nie lov vlastníctva (4.2) |
| Beam hore/dole, kým nepadne „bez kontroly“ | útek z otvorenej kontroly je drahší než pokuta (−40, notorieta +10); bez otvorenej kontroly hráč nemá čo opakovať (hod „none“ nič neprezradí) |
| Zahodiť tovar na zem alebo dať kamarátovi medzi skenom a voľbou | konfiškácia vezme, čo je; **chýbajúci zvyšok** sa zmení na pokutu v pixeloch podľa hodnoty z manifestu (okno to povie) |
| Odpojiť sa počas kontroly a vrátiť sa | `pending_inspection[uuid]` (TTL `pending_ttl_seconds` 600 s hrania) sa po návrate na **ten istý** svet otvorí znova s tým istým hodom; návrat inde = útek |
| Zavrieť okno a ignorovať | okno nemá „zavrieť“; zavretie (Esc) ho po 5 s otvorí znova; s F32 sa nedá zavrieť |
| Rozdeliť náklad medzi hráčov skupiny | každý hráč má vlastný hod; skupina tým riziko rozloží, nie odstráni (zámer, co-op rola) |
| Zabiť colníkov pre loot | prázdne `dropPools`, reputácia a notorieta |
| Klamlivý manifest (upravený klient) | trust-based co-op; host overuje tvar, stropy a stav, nie pravdivosť inventára |
| Pokuta pri nedostatku pixelov ako „lacná“ cesta | dlh sa mení na reputáciu podľa kurzu pokuty; nie je to lacnejšie |

---

## 5. Skrytý náklad

### 5.1 Zapečatená nádoba (`sb2_sealed_crate`)

| Prvok | Návrh |
|---|---|
| Čo to je | item (vanilla štýl, ikona prepravnej debny), ktorý v `parameters` nesie obsah `{ items = [{ name, count, parameters? }], currencies = { fucontrabandgoods = n }, crate_id, sealed_day }`; tag `sb2_sealed_crate` |
| Kapacita | 4 stohy (tier 1), 6 (tier 2), 8 (tier 3); mena sa počíta ako 1 stoh |
| Kde sa balí | objekt `sb2_smuggler_locker` (stolík s tajným dnom, umiestnený kdekoľvek, aj na lodi): ScriptPane „Zapečatiť / Otvoriť“ |
| Výroba | recept v pásme FU tierov (tier 1 z bežných materiálov pri `craftingtable`, tier 2–3 z FU materiálov zodpovedajúcich tieru); nádoba je jednorazová (otvorenie ju spotrebuje) |
| `p_find` pri kontrole | tier 1 0,60, tier 2 0,40, tier 3 0,25; × 0,7 s tlmičom (5.2) |
| Pri odhalení | konfiškuje sa **celý obsah** nádoby (aj legálne položky v nej; okno to vopred v locker pane hovorí) |
| Balenie (bez straty tovaru) | outbox v player property `sb2_crate_outbox`: (1) zapíše obsah + `crate_id`, (2) `consumeItem` každej položky (celé alebo nič), (3) `giveItem` nádoby s parametrami, (4) zmaže outbox; pád medzi krokmi → pri ďalšom `init` sa dokončí krok 3 alebo vrátia položky |
| Otvorenie | rovnaký outbox v opačnom poradí: najprv `consumeItem` nádoby (presný descriptor s `crate_id`), potom `giveItem` obsahu |

Nádoba sa nedá stohovať (unikátne parametre). Je to item, nie engine kontajner, takže nerieši žiadnu sieťovú synchronizáciu kontajnerov.

### 5.2 Tlmič skenov na lodi (`sb2_scan_dampener`, fáza C)

| Prvok | Návrh |
|---|---|
| Čo to je | objekt lode (vanilla štýl, tier 2–3 recept), ktorý pri `init` na lodi zapíše world property `sb2_ship_dampener = { level }` |
| Ako to kontrola vie | player script na svete lode si pri odchode (`uninit` / zmena sveta) uloží `sb2_last_ship = { dampener, clock }`; pri príchode na stanicu do `dampener_window_seconds` (120 s) pošle `ship_dampener` v `customsArrival` |
| Efekt | `p_find × 0,7` iba pre nádoby (otvorený tovar tlmič neschová) |
| Co-op | platí pre hráča, ktorý prišiel z lode s tlmičom (zvyčajne loď hostiteľa pre všetkých) |

---

## 6. Prelomenie blokády ako príležitosť

### 6.1 Čo už blokáda robí (bez tohto docu)

| Efekt | Kde |
|---|---|
| ceny na blokovanej stanici +30 % (`reason.blockade`), `availability` dovozu klesá | economy 2.5, FIS |
| reputácia `blockade_run`: predaj na blokovanej stanici = vlastník +3, blokujúci −3 / 1000 px | `faction-reputation.md` 4.1 |
| zmluva `blockade_relief` (+60 % nad trhom) | `delivery-contracts.md` 3.3 |
| riziko konvojov `blockade` 0,15 | `convoy-escort.md` 3.1 |

Doteraz je to **bezrizikový** zisk. Tento doc pridáva riziko: blokujúca frakcia zachytáva.

### 6.2 Blokádny kontrolný bod

| Pravidlo | Default |
|---|---|
| Kde | príchod na stanicu v systéme, ktorý F blokuje (vlastník stanice G) |
| Kontraband | `blockade_cargo` (3.3): food, medicine, fuel + `narcotics` a ostatné statické zoznamy F |
| `p_intercept` | `blockade_base` 0,25 + `tier_mod` hráča u **blokujúceho** F + `marked_mod` − `corruption` (gang v systéme) |
| Výnimka | hráč Ctený a vyšší u F prejde bez kontroly blokádneho tovaru („Apexovia vás púšťajú“) |
| Poradie | blokádny bod (F) pred colnicou vlastníka (G); najviac dve okná za príchod |
| Fikcia a UI | rádio blokujúcej lode: „Apexská blokáda Fenrir Hub. Náklad podlieha kontrole.“; ScriptPane rovnaký, hlavička frakcie F |

### 6.3 Voľby na blokádnom bode

| Voľba | Následok |
|---|---|
| Odovzdať | konfiškácia blokádneho tovaru, bez pokuty; F `blockade_intercept` −10; notorieta 0 (je to politika, nie zločin) |
| Podplatiť | ako 4.5 (šanca podľa úrovne u F) |
| **Prerazit** (odmietnuť) | tovar ostáva, žiadni colníci (blokujúci nie je na stanici); F `blockade_breach` −30, notorieta +5 (od F), hráč je **označený** F na `marked_days` (5): +0,20 ku kontrole na staniciach F a na jej blokádnych bodoch |

Prerazenie je zámerne prijateľná voľba: hráč, ktorý stojí na strane obete, zaplatí reputáciou u agresora a horšou kontrolou v jeho sfére. Je to presne tá politická voľba obchodom, ktorú reputácia sľubuje (`faction-reputation.md` 1).

### 6.4 Väzba na 06 Blockade Running (v1.0+)

06 s combatom nahradí **hod** `p_intercept` stretnutím (zachytenie loďou, boj alebo útek) nad tým istým configom; voľby „odovzdať / podplatiť“ ostanú ako rádiová komunikácia pred bojom. Stav `marked`, zdroje reputácie a notoriety sa nemenia.

---

## 7. Čierny trh

### 7.1 Kde je

| Typ stanice | Čierny trh | Kto ho vlastní | Ceny | Colnica |
|---|---|---|---|---|
| Stanica v území gangu (`gang.territory`), aj s vlastníkom sféry | áno | gang (`gang_id`) | prémia podľa prísnosti miestnej colnice (7.3), dôvera gangu ±10 % | áno (vlastníka), znížená korupciou |
| Stanica bez vlastníka sféry, mimo územia gangu („bez zákona“) | áno | nezávislý prekupník | nízka prémia, ×0,85 výkupu | nie |
| Stanica s vlastníkom mimo územia gangu | nie | – | – | áno |
| Peacekeeper stanica | nie | – | – | podľa otázky 6 |

Zánik gangu (`dissolved`) alebo zmena územia zruší jeho čierny trh na danej stanici v najbližšom doručení (záznam denníka `smuggling.market_closed`). Stanica, ktorá získa vlastníka, stratí nezávislého prekupníka.

### 7.2 Forma v hre (dve cesty, rovnaké dáta)

| Cesta | Ako | Kedy |
|---|---|---|
| **A. „Zadné dvere“ u obchodníka** (jadro) | merchant hook na stanici s čiernym trhom pridá F15 tlačidlo „Zadné dvere“ (`scriptPaneButton`); malý ScriptPane povie, kto je za tým („Steel Snakes · dôvera: Známy“), a tlačidlo „Obchodovať“ otvorí natívne okno obchodníka `player.interact("OpenMerchantInterface", config, sourceEntityId)` s ponukou čierneho trhu a `sellPrices` (F1) | v1.0 jadro; žiadny spawn v cudzích dungeonoch |
| B. Prekupník ako NPC | agent stanice pri príchode hráča spawne `sb2_blackmarket_dealer` (vzhľad podľa FU `humansmuggler`, FU zbroj `fuoperative*`) pri prvom hooknutom obchodníkovi, `persistent: false`, unique id `sb2_bm_<station>` po kontrole | fáza B+, ak sa A osvedčí a nájde sa spoľahlivé miesto spawnu |

Bez F15 (iný build) je čierny trh dostupný v záložke terminálu na stanici s terminálom. Či obchod cez `player.interact` nesie TradeReport ako bežný obchodník, je P4; ak nie, čierny trh ide cestou B (NPC s merchant glue).

### 7.3 Ceny (vlastné, nad FU `price`, s dôvodom)

Čierny trh je nový obchodník s vlastnými násobkami nad FU základnou cenou (rovnaký princíp ako FU `humansmuggler` s `buyFactor 5.0`); FU ceny sa nemenia.

```
strictness(s, item) = base_owner + war_mod + blockade_mod (bez úrovne hráča, notoriety a korupcie), ak je item kontraband u vlastníka s; inak 0
výkup (hráč predáva):  base × (bm_sell_base 0.55 + strictness × strict_premium 2.5) × (1 − sell_pressure) × trust_mult
predaj (hráč kupuje):  base × (bm_buy_base 0.95 + strictness × 1.0) × (1 + buy_pressure) × (2 − trust_mult)
nezávislý prekupník:   výkup × 0.85, predaj × 1.0, bez trust_mult
```

| Člen | Význam | Dôvod v okne (F1 `priceReason`) |
|---|---|---|
| `strictness` | čím prísnejšia colnica (vojna, vlastník), tým viac kontraband vynesie | „+75 % riziková prirážka: prísne clá Floranov (vojna)“ |
| `sell_pressure` | −3 % za každých `pressure_unit` kusov predaných na tejto stanici dnes, max −40 %, nuluje sa denne | „−12 % trh nasýtený (dnes predané 40 ks)“ |
| `trust_mult` | 0,95 / 1,0 / 1,05 / 1,10 podľa dôvery gangu | „+5 % dôvera Steel Snakes: Spoľahlivý“ |

Príklad: `powderednarcotics` (FU 500 px). Nezávislý prekupník predá za 475 px. Na stanici Floranov vo vojne v území Steel Snakes (strictness 0,30) gang vykúpi za 500 × (0,55 + 0,75) = 650 px. Marža 175 px/ks mínus riziko: kontrola 0,30 × pokuta 250 px ≈ 75 px očakávanej straty na kus (bez úplatku a skrytia). Čísla sú štart kalibrácie (otázka 9).

Ponuka čierneho trhu (`stock`): zoznam `black_market_stock` z configu (default FU pool `humansmuggler` + `fucontrabandgoods`), deterministický výber `numItems` (8) zo seedu `sb2_prng.hash(world_seed, "bm", station_id, day)`; od úrovne dôvery Spoľahlivý aj `sb2_sealed_crate` tier 2–3 a služby (7.5). Strategický tovar (palivo, zbrane) čierny trh **vykúpi bez reportu frakcii**: predaj nejde do `strategic_sale` reputácie (to je dôvod, prečo ho tu predať; cena je o to nižšia, `strategic_sell_mult` 0,7).

Predaj na čiernom trhu sa **nezapisuje** do DPS (`applyTransaction`), netvorí hráčsky tlak na legálne ceny a nie je zdrojom `trade` reputácie. Má iba vlastný `sell_pressure` v stave pašovania.

### 7.4 Dôvera gangu

| Úroveň | Rozsah (0–100) | Účinok |
|---|---|---|
| Cudzinec | 0–24 | iba základná ponuka; zákazky gangu nie |
| Známy | 25–49 | zákazky gangu (9), `trust_mult` 1,05 |
| Spoľahlivý | 50–79 | nádoby tier 2–3, služba „vyčistenie záznamu“ (7.5), `trust_mult` 1,10 |
| Vlastný | 80–100 | korupcia colníkov v území gangu ×1,5 pre tohto hráča, v1.0+ datapad o rivalovi (intel iného gangu, `gang-networks.md` 4.3) |

| Zdroj | Zmena | Denný strop |
|---|---|---|
| predaj kontrabandu na čiernom trhu gangu | +1 za 1000 px | +5 |
| splnená zákazka gangu (9) | +8 | +16 |
| hráč chytil člena **tohto** gangu (bounty 27) | radový −10, poručík −30, šéf → dôvera 0 a gang `grudge` voči hráčovi | – |
| hráč kúpil informátora o tomto gangu (27) | −3 („niekto sa pýtal“) | – |
| odovzdanie zásielky gangu colníkom (9.3) | −15 | – |
| decay | −1/deň po 5 dňoch bez zmeny | – |

Dôvera je **osobná** (per hráč) s podielom skupiny 25 % ako reputácia (`party_share`). Hysteréza úrovní 3 body. Výpočet prepoužíva čisté funkcie `sb2_rep_rules` (úrovne s hysterézou, decay, podiel) nad inou stupnicou (config), nie druhú implementáciu.

Napätie je zámer: kto loví poručíkov Steel Snakes, nemôže s nimi zároveň výhodne obchodovať. Patrón gangu (27) o tom nevie nič; dôvera gangu nemení reputáciu u patróna (v2.0+ pamäť).

### 7.5 Služby čierneho trhu

| Služba | Úroveň | Cena | Efekt |
|---|---|---|---|
| Vyčistenie záznamu | Spoľahlivý | `fixer_px_per_point` 60 px × body notoriety, najviac −20 / deň | notorieta −N (neruší reputáciu ani zákaz obchodu) |
| Falošné doklady na jeden príchod | Vlastný | 10 % hodnoty nákladu | najbližší príchod na stanicu frakcie F: `p_inspect −0,15` (item `sb2_forged_papers`, spotrebuje sa pri kontrole) – fáza C |

---

## 8. Notorieta a odmena na hráča

### 8.1 Prečo druhé číslo popri reputácii

Reputácia je **politická** (komu hráč pomáha obchodom, zmluvami, zákazkami). Notorieta je **trestný záznam**: hráč môže byť Ctený u Floranov a zároveň Známy pašerák (Florani ho majú radi, colníci ho kontrolujú). Jedno číslo by tieto dve osi zlialo a pašovanie by sa nedalo hrať bez politickej straty.

### 8.2 Stupnica

`notoriety[uuid] ∈ [0, 100]`, osobná, s rozpadom `by[faction]` (kto prispel, pre výber vydavateľa odmeny).

| Úroveň | Rozsah | Účinok |
|---|---|---|
| Bezúhonný | 0–24 | – |
| Podozrivá osoba | 25–49 | kontrola +5 % u všetkých frakcií, úplatok −5 % |
| Známy pašerák | 50–74 | kontrola +15 %, úplatok −15 %, klebety o hráčovi (23) |
| **Hľadaný** | 75–100 | kontrola +25 %, úplatok −30 %; frakcia s najväčším `by` vypíše **odmenu na hráča** (8.3) |

Hysteréza: Hľadaný zanikne až pod 60. Decay −1/deň po 3 dňoch bez zmeny, nikdy pod 0. Zdroje: tabuľka 4.5, 6.3, 4.6 a predaj kontrabandu legálnemu obchodníkovi (`rep_lines` s tagom kontrabandu, +2 za 1000 px, strop +6/deň).

### 8.3 Odmena na hráča (väzba na bounty a 19)

| Krok | Čo sa stane | Verzia |
|---|---|---|
| Vstup do Hľadaný | záznam `wanted[uuid] = { issuer, since_day, amount_px, reason_n }`, `amount_px = wanted_base` (2000) × tier sveta stanice posledného priestupku; denník `smuggling.wanted` (s = 3); rádio | v1.0 jadro |
| Účinok bez 19 | vydavateľ odmietne obchod ako Úhlavný nepriateľ (iba počas `wanted`), kontrola na jeho staniciach = 100 % | v1.0 jadro |
| Lovci odmien | 19 číta `wanted` a posiela encounter (FU `elitebountyhunter` ako základ, PvE, `bounty-integration.md` 8) | s 19 (v1.0) |
| Zrušenie | notorieta pod 60 (decay, vyčistenie záznamu) alebo **zaplatenie odmeny** v termináli: `amount_px` → notorieta na 49, `by[issuer] = 0`, reputácia u vydavateľa bez zmeny | v1.0 jadro |

Odmena **nie je** vanilla plagát Peacekeeperov a nemení `bountyPoints` (rozhodnutie bounty doc 11 a reputácia 8).

---

## 9. Pašerácke zákazky (rozšírenie nástenky zmlúv)

### 9.1 Zásielka gangu (`kind = "smuggle"`)

| Pravidlo | Default |
|---|---|
| Vypísanie | denný krok `ctx.contracts.afterFaction`: pre každý aktívny gang ≤ 1 zásielka; cieľ = známa stanica s vlastníkom F mimo územia gangu, kde je `sb2_packages` kontraband, vzdialená ≤ `max_distance` (8) od územia; skóre = `strictness(cieľ)` + vzdialenosť, deterministicky |
| Kde ju hráč vidí | „Zadné dvere“ na čiernom trhu gangu (od úrovne Známy) a záložka Zmluvy (iba pre hráčov s dôverou ≥ Známy; ostatní vidia „neznáma ponuka gangu“) |
| Prijatie | ako eskorta: prijíma sa, 1 aktívna na hráča; **záloha** `deposit_pct` (0,3) × odmena, zaplatená pri prijatí (outbox) |
| Tovar | hráč dostane item `sb2_smuggled_package` (parametre: `contract_id`, `deadline_day`; nestohovateľný, hodnota pre pokutu `package_value`) |
| Odovzdanie | na cieľovej stanici cez F15 tlačidlo „Zmluvy“ u obchodníka alebo terminál, rovnaký protokol ako dodávka (`delivery-contracts.md` 4.3), `consumeItem` presného balíka |
| Odmena | `reward_px = clamp(base_reward × (1 + 2 × strictness(cieľ)) × tier, min, max)` + vrátenie zálohy; dôvera gangu +8 |
| Termín | `duration_days` 3 |

Zásielka je kontraband na cieľovej stanici (`sb2_packages`), takže prejde colnicou s rizikom ako každý iný tovar; dá sa zabaliť do nádoby. Riziko a kontrola cieľa sú na karte zákazky.

### 9.2 Karta

```
Zásielka Steel Snakes: balík → Fenrir Hub (Florani)              odmena 1 800 px + záloha 540 px späť
Riziko: kontrola na Fenrir Hub 34 % (Florani 20 %, vojna +10 %, Podozrivý +10 %, ...) · v nádobe tier 2: odhalenie 14 %
Ak vás chytia: balík prepadá, záloha prepadá, dôvera Steel Snakes −15, Florani −15, notorieta +5
Termín: deň 152 (zostáva 1 h 20 min hrania)                       [Prijať (záloha 540 px)]
```

### 9.3 Výsledky

| Výsledok | Zákazka | Pixely | Dôvera gangu | Reputácia / notorieta |
|---|---|---|---|---|
| doručené | `completed` | odmena + záloha | +8 | – |
| balík skonfiškovaný colnicou | `failed` | záloha prepadá | −15 | podľa voľby v 4.5 |
| termín vypršal (balík sa pri ďalšom `init` hráča zmení na `sb2_empty_package` bez hodnoty) | `expired` | záloha prepadá | −5 | – |
| hráč odovzdá balík colníkom dobrovoľne (tlačidlo „Udať“ v okne kontroly) | `failed` | záloha prepadá, colníci vyplatia `informer_px` (0,5 × záloha) | −40 (gang vie) | vydavateľ colnice +10, notorieta −5; gang 27 dostane `grudge` voči hráčovi |

### 9.4 Frakčné „pašovanie“ cez blokádu

Žiadna nová šablóna: `blockade_relief` (02) je presne zákazka na prelomenie blokády. Tento doc k jej karte pridá riziko blokádneho bodu (6.2) a odporúčanie nádoby. Frakčná zákazka na kontraband do sféry nepriateľa (vojnová sabotáž) je v1.0+ (s utility AI, otázka 11).

---

## 10. Väzby na ostatné systémy

### 10.1 Prehľad

| Systém | Čo pašovanie číta | Čo pašovanie píše | Ako |
|---|---|---|---|
| Ekonomika (DPS) | `known_stations` (vlastník, systém, `threat`), cenové dôvody | nič do DPS; čierny trh má vlastný `sell_pressure`; konfiškovaný strategický tovar **nejde** do ponuky stanice (v1.0) | žiadny zásah do cenového modelu |
| Dostupnosť a dôvody | blokáda (+30 %), nedostatok (zmluvy) | riadok „riziko blokádneho bodu 25 %“ v detaile ceny na blokovanej stanici | terminál |
| Reputácia (05) | úroveň hráča u F, `party_share`, `rep_tiers` v doručení | nové zdroje (10.2) do fronty `sb2_rep_host` | `rep:queue(change)` |
| Gangy (27) | územie, sila, status, patrón | dôvera gangu; korupcia ako člen rizika; zásielky; `grudge` pri udaní; datapad pre Vlastného (v1.0+) | čítanie `sb2_gang_state`, report `gangReport` pre `grudge` |
| Eskorta (31) | zdroje rizika systému (gang, vojna, blokáda) | nič vo v1.0; v2.0 tovar z prepadnutých konvojov na čiernom trhu gangu, ktorý ich prepadol („ukradnuté z Apexského konvoja“) | otázka 12 |
| Zmluvy (02) | nástenka, claim/odovzdanie, outbox, F15 | `kind = "smuggle"` (9), riziko na karte `blockade_relief` | `sb2_contract_*` rozšírenie |
| Bounty (25) a 19 | – | `wanted` záznam (8.3); bounty na členov gangu znižujú dôveru (7.4) | 19 číta stav |
| Event Log | príčiny (blokáda, vojna, gang) | typy 11.3 | `sb2_event_log.append` |
| Klebety (23) | `customs.seized`, `smuggling.wanted`, `smuggling.market_opened` | – | nové šablóny klebiet v `sb2_gossip.config` (`add` patch) |
| Mapa galaxie (28) | – | vrstva Nebezpečí (P3): ikona čierneho trhu, prísnosť colníc | dáta zo zrkadla |
| FIS | – | nič (pašovanie nie je vstup frakčnej AI vo v1.0); v1.0+ utility akcia `CUSTOMS_CRACKDOWN` (frakcia zvýši `base` po sérii zadržaní) | otázka 10 |

### 10.2 Nové zdroje reputácie (`sb2_reputation.config:sources`, `add` patch)

| Id zdroja | Udalosť | Komu a koľko | Denný strop |
|---|---|---|---|
| `customs_fine` | odovzdal a zaplatil | colná frakcia −15 | −45 |
| `customs_bribe_fail` | neúspešný úplatok | −25 | −50 |
| `customs_resist` | odmietol kontrolu | −60 | −120 |
| `customs_flee` | odišiel s otvorenou kontrolou | −40 | −80 |
| `customs_officer_kill` | zabil colníka | −40 / colník | −200 (spolu s `npc_kill`) |
| `customs_debt` | nedoplatená pokuta | −1 / 25 px | −100 |
| `customs_informer` | udal zásielku gangu | +10 | +10 |
| `contraband_sale` | predaj kontrabandu legálnemu obchodníkovi frakcie (`rep_lines`) | −2 / 1000 px | −20 |
| `blockade_intercept` | odovzdal blokádny tovar | blokujúci −10 | −20 |
| `blockade_breach` | prerazil blokádny bod | blokujúci −30 | −60 |

Podiel skupiny (`party_share`) platí ako pri ostatných zdrojoch. Všetky sú záporné okrem udania, takže klesajúce výnosy sa neuplatnia.

---

## 11. UI

### 11.1 Terminál `sb2_market`

**Záložka Trh, detail stanice** – nový blok **COLNICA**:

```
COLNICA  Fenrir Hub · Florani                     kontrola 34 % pre vás
  Florani: bežná kontrola                         20 %
  vojna s Apexmi                                 +10 %
  Podozrivý u Floranov                           +10 %
  korupcia Steel Snakes (sila 40 %)               −6 %
Kontraband tu: narkotiká · pašovaný tovar FU · neznáme balíky · vojnový režim: palivo, zbrane (do konca vojny s Apexmi; povolenie od Dôveryhodný)
Máte pri sebe: Bigraxian Hellpowder ×3 (narkotiká), palivo ×40 (vojnový režim) → odhalenie 34 %, hodnota 1 700 px, pokuta 850 px
Nádoba tier 2 (Contraband ×5) → odhalenie 14 %
ČIERNY TRH  Steel Snakes · dôvera Známy (31) · Bigraxian Hellpowder výkup 650 px (+75 % prísne clá)
```

**Záložka Frakcie, detail frakcie** – zoznam kontrabandu frakcie s dôvodmi (statické + dynamické s `until`) a vaša notorieta:

```
KONTRABAND Floranov
  narkotiká            powderednarcotics, thesauce, devilsbargain, myphisinjector     zákon
  pašovaný tovar       Contraband (FU)                                                 zákon
  vojnový režim        palivo, zbrane                                                  do konca vojny s Apexmi · povolenie: Dôveryhodný
NOTORIETA  Gamma: Bezúhonný (12) · vyhasína o 1/deň po 3 dňoch · od 25 Podozrivá osoba: kontrola +5 % · [Zaplatiť odmenu] iba pri Hľadaný
```

Zoznam „Máte pri sebe“ počíta pane z inventára hráča lokálne (rovnaký skener ako 4.2), takže ukazuje pravdu aj pred cestou.

### 11.2 Rádio pri vstupe do systému

Player script pri zmene systému (`celestial.currentSystem()` na lodi) a iba ak hráč nesie niečo, čo je v tomto systéme kontraband: „Kepler: colná kontrola Floranov 34 %, nesiete kontraband (2 položky). Čierny trh: Fenrir Hub (Steel Snakes).“ Najviac raz za systém a session, vypínač v záložke Denník (vedľa súhrnu príchodu).

### 11.3 Okno colnej kontroly (`interface/scripted/sb2_customs/`)

```
COLNÁ KONTROLA · Florani · Fenrir Hub
Našli sme: Bigraxian Hellpowder ×3 (narkotiká), palivo ×40 (vojnový režim)     hodnota 1 700 px
Prečo kontrola: 34 % (Florani 20 %, vojna +10 %, Podozrivý +10 %, korupcia −6 %)

[Odovzdať a zaplatiť 850 px]      Florani −15 · notorieta +5
[Podplatiť 680 px · šanca 55 %]   neúspech: konfiškácia, pokuta 1 275 px, Florani −25, notorieta +8
[Odmietnuť]                       colníci zaútočia · zákaz obchodu 3 dni · Florani −60 · notorieta +20
(odchod zo sveta = útek: Florani −40, notorieta +10)
```

Pri zásielke gangu pribudne `[Udať balík]` (9.3). Pri blokádnom bode je hlavička blokujúcej frakcie a tretia voľba je „Prerazit“ (6.3).

### 11.4 Denník (`sb2_event_types.config`, blok `// smuggling`)

| `t` | `s` | `p` | Príčiny `c` |
|---|---|---|---|
| `customs.seized` | 2 | `player`, `faction`, `station`, `value` (number), `items` (number) | – |
| `customs.bribed` | 1 | `player`, `faction`, `station` | – |
| `customs.resisted` | 3 | `player`, `faction`, `station`, `kills` | – |
| `customs.intercepted` | 2 | `player`, `faction` (blokujúci), `station`, `choice` (`enum:surrender|bribe|breach`) | `faction.blockade_start` |
| `smuggling.wanted` / `smuggling.cleared` | 3 / 1 | `player`, `faction`, `amount` | posledný záznam `customs.*` hráča |
| `smuggling.market_opened` / `market_closed` | 1 | `station`, `gang` (druh `gang` z `gang-networks.md` 7.4) | `gang.emerged` / `gang.dissolved` |

Čisté kontroly a úspešné prechody sa **nelogujú** (zaplavili by denník a prezradili by trasu skupiny). Strop `customs.*` raz za (hráč, stanica, deň). Zásielky používajú existujúce `contract.*` typy, `contract.failed` z eskorty.

---

## 12. Co-op

| Situácia | Správanie |
|---|---|
| Kontrola | **osobná**: každý hráč má vlastný manifest, vlastný hod, vlastné okno; skupina, ktorá príde spolu, môže dostať rôzne výsledky |
| Riziko v UI | osobné (úroveň, notorieta); terminál ukáže aj riziko ostatných členov skupiny (trust-based, ako reputácia 5.2) |
| Následky | reputácia osobne + `party_share` 25 % ostatným (existujúce pravidlo); notorieta iba osobne; zákaz obchodu iba pre hráča |
| Colníci pri odmietnutí | bez F33 nepriateľskí ku všetkým hráčom na svete (vanilla tím `enemy`), ostatní si vyberú, či pomôžu; s F33 iba k odmietajúcemu |
| Pomoc pri boji s colníkmi | zabitie colníka počíta F12 tomu, kto zabil (reputácia a notorieta pomocníka tiež klesne – je to jeho voľba) |
| Úplatok / pokuta | platí hráč z vlastných pixelov |
| Dôvera gangu | osobná + podiel skupiny 25 % |
| Zásielka gangu | prijme jeden hráč, balík môže niesť ktokoľvek (item sa dá podať), odovzdá ktokoľvek; odmena tomu, kto prijal (vzor `accepted_by`), dôvera prijímateľovi |
| Host offline | `customsArrival` čaká v outboxe klienta s timeoutom 10 s; bez odpovede = **bez kontroly** (bezpečný default, info log), nikdy konfiškácia bez verdiktu hosta |
| S-B (vanilla player host) | pašovanie iba s universe hostom (rovnako ako eskorta) |

---

## 13. Dátové štruktúry

### 13.1 Config `mod/configs/sb2_contraband.config` (schema 1, stabilná schéma pre modderov)

```json
{
  "schema_version": 1,
  "currency_prices": { "fucontrabandgoods": 1000 },
  "lists": {
    "narcotics":     { "reason": "smug.reason.narcotics", "items": ["powderednarcotics", "thesauce", "devilsbargain", "myphisinjector"] },
    "fu_contraband": { "reason": "smug.reason.fu_contraband", "currencies": ["fucontrabandgoods"] },
    "black_tech":    { "reason": "smug.reason.black_tech", "items": ["aichip"] },
    "apex_forbidden":{ "reason": "smug.reason.apex_forbidden", "items": ["apexbrainjar"] },
    "sb2_packages":  { "reason": "smug.reason.package", "items": ["sb2_smuggled_package"] }
  },
  "default_rules": ["@narcotics", "@fu_contraband", "@sb2_packages"],
  "factions": {
    "apex":   { "customs": { "base": 0.30 }, "rules": ["@black_tech", "@apex_forbidden"] },
    "glitch": { "rules": ["@black_tech"] },
    "hylotl": { "customs": { "base": 0.15 } }
  },
  "dynamic": {
    "war_regime":     { "enabled": true, "categories": ["fuel"], "tags": ["weapon"], "exempt_min_tier": "trusted", "reason": "smug.reason.war_regime" },
    "blockade_cargo": { "enabled": true, "categories": ["food", "medicine", "fuel"], "exempt_min_tier": "honored", "reason": "smug.reason.blockade" },
    "embargo":        { "enabled": false }
  }
}
```

- Frakcia bez záznamu dostane `default_rules` a `customs.base` z hlavného configu. `"lawless": true` vypne `default_rules` (frakcia bez colníc).
- Validácia: neznámy zoznam / kategória / úroveň = chyba s názvom poľa; item, ktorý `root.itemConfig` nepozná (FU ho odstránilo), sa vynechá s warn raz. Chyba configu vypne pašovanie (žiadne kontroly, žiadny čierny trh), zvyšok modu beží.
- Extension mod pridá zoznam alebo pravidlo frakcie JSON patchom (`add /lists/<id>`, `add /factions/<f>/rules/-`) a i18n kľúč dôvodu.

### 13.2 Config `mod/configs/sb2_smuggling.config` (schema 1)

```json
{
  "schema_version": 1,
  "enabled": true,
  "customs": {
    "base": 0.20, "p_min": 0.02, "p_max": 0.90,
    "tier_mod": { "nemesis": 1.0, "hostile": 0.25, "suspect": 0.10, "neutral": 0, "trusted": -0.05, "honored": -0.10, "ally": -0.15 },
    "war_mod": 0.10, "blockade_mod": -0.10, "marked_mod": 0.20, "marked_days": 5,
    "corruption_per_strength": 0.15,
    "fine_pct": 0.5, "fine_pct_regime": 0.25, "fine_min": 100,
    "bribe": { "pct": 0.4, "min": 150, "base": 0.55, "fail_fine_mult": 1.5, "min_p": 0.05, "max_p": 0.90,
               "tier_bonus": { "hostile": -0.25, "suspect": -0.10, "trusted": 0.05, "honored": 0.10, "ally": 0.15 },
               "corruption_per_strength": 0.25, "value_step_px": 5000, "value_step_malus": 0.05 },
    "ban_days": 3, "pending_ttl_seconds": 600, "reply_timeout_seconds": 10,
    "officers": { "count": [2, 3], "npc_pattern": "sb2_customs_officer_<faction>", "fallback": "sb2_customs_officer_generic", "timeout_seconds": 120 },
    "peacekeeper": { "enabled": false, "base": 0.15, "rules": ["@narcotics"] }
  },
  "blockade": { "base": 0.25 },
  "concealment": { "crate_find": [0.60, 0.40, 0.25], "crate_slots": [4, 6, 8], "dampener_mult": 0.7, "dampener_window_seconds": 120 },
  "notoriety": {
    "tiers": [ { "id": "clean", "min": 0 }, { "id": "suspect", "min": 25 }, { "id": "known", "min": 50 }, { "id": "wanted", "min": 75 } ],
    "hysteresis": 3, "wanted_clear_below": 60, "decay": { "grace_days": 3, "per_day": 1 },
    "inspect_mod": [0, 0.05, 0.15, 0.25], "bribe_malus": [0, 0.05, 0.15, 0.30],
    "gains": { "seized": 5, "bribe_ok": 1, "bribe_fail": 8, "resist": 20, "flee": 10, "officer_kill": 5, "breach": 5, "legal_sale_per_1000px": 2, "legal_sale_daily_cap": 6, "informer": -5 },
    "wanted_base_px": 2000, "fixer_px_per_point": 60, "fixer_max_per_day": 20
  },
  "black_market": {
    "sell_base": 0.55, "buy_base": 0.95, "strict_premium": 2.5, "strict_buy": 1.0, "independent_sell_mult": 0.85,
    "pressure_unit": 10, "pressure_step": 0.03, "pressure_max": 0.40, "strategic_sell_mult": 0.7,
    "num_items": 8, "stock": ["@humansmuggler_pool", "fucontrabandgoods"], "buy_factor_fallback": 1.2, "sell_factor_fallback": 0.2
  },
  "gang_trust": {
    "tiers": [ { "id": "stranger", "min": 0 }, { "id": "known", "min": 25 }, { "id": "reliable", "min": 50 }, { "id": "family", "min": 80 } ],
    "hysteresis": 3, "party_share": 0.25, "decay": { "grace_days": 5, "per_day": 1 },
    "trust_mult": [0.95, 1.0, 1.05, 1.10],
    "gains": { "bm_sale_per_1000px": 1, "bm_sale_daily_cap": 5, "contract": 8, "contract_daily_cap": 16,
               "caught_rank": -10, "caught_lieutenant": -30, "informant": -3, "package_seized": -15, "package_expired": -5, "informer": -40 }
  },
  "contracts": { "smuggle": { "enabled": true, "per_gang": 1, "max_distance": 8, "deposit_pct": 0.3, "base_reward": 600,
                              "min_px": 400, "max_px": 6000, "duration_days": 3, "package_value": 800, "informer_pct": 0.5 } },
  "limits": { "state_max_bytes": 24576, "applied_ring": 256, "history_per_player": 8, "max_players": 16, "manifest_max_lines": 24 }
}
```

`@humansmuggler_pool` = položky FU poolu `humansmuggler` (`npcs/merchantpools.config`), načítané za behu cez `root.assetJson`; chýbajúci pool = fallback na `stock` bez neho + warn.

### 13.3 Universe stav `sb2_smuggling_state` (schema 1)

```json
{
  "schema_version": 1,
  "players": {
    "9f3c2a…": {
      "name": "Gamma", "seen": 151,
      "notoriety": { "v": 12, "t": "clean", "lc": 150, "by": { "floran": 10, "apex": 2 } },
      "wanted": null,
      "arrival_seq": 412,
      "pending": { "arrival_id": "9f3c…:fenrir_hub:88213", "station": "fenrir_hub", "faction": "floran", "kind": "customs",
                   "roll": 0.21, "found": [["powderednarcotics", 3], ["liquidfuel", 40]], "value": 1700, "bribe_p": 0.55, "expires_clock": 88813 },
      "bans": { "fenrir_hub": 153 },
      "marked": { "apex": 155 },
      "trust": { "g_0003": { "v": 31, "t": "known", "lc": 150 } },
      "daily": { "day": 151, "g": { "trust|g_0003|bm_sale": 3, "notoriety|legal_sale": 2 } },
      "h": [ { "d": 150, "k": "seized", "f": "floran", "st": "fenrir_hub", "v": 1700 } ]
    }
  },
  "black_markets": { "fenrir_hub": { "owner": "g_0003", "pressure": { "day": 151, "sold": { "powderednarcotics": 20 } } } },
  "applied": ["arr:9f3c…:fenrir_hub:88213", "bm:w12:e7:991"],
  "stats": { "arrivals": 412, "inspections": 96, "seized": 11, "bribes_ok": 7, "bribes_fail": 3, "resisted": 1, "wanted": 0 },
  "migration_history": []
}
```

| Pole | Účel |
|---|---|
| `pending` | otvorená kontrola s hodom, nájdenými položkami a šancou úplatku (4.7); jedna na hráča |
| `bans`, `marked` | stanica → deň konca zákazu; frakcia → deň konca označenia |
| `trust` | dôvera gangov (iba gangy, s ktorými mal hráč kontakt) |
| `black_markets` | vlastník (gang / `independent`) a denný `sell_pressure`; zoznam sa prepočíta v dennom kroku z gangov a vlastníkov |
| `applied` | dedupe `arrival_id`, verdiktov a obchodov čierneho trhu |

**Rozpočet:** hráč ~0,8 KB (notorieta, 2 zákazy, 2 gangy, história 8), 8 hráčov ≈ 6,5 KB, čierne trhy 20 × ~120 B ≈ 2,4 KB, applied 256 × ~40 B ≈ 10 KB → typicky 12–19 KB, strop 24 KiB. Nad stropom sa skráti `applied` na 128 a história neaktívnych hráčov, warn.

### 13.4 Aditívne polia (bez bumpu)

| Kde | Pole | Účel |
|---|---|---|
| doručenie (`prepareDelivery`) a market stav stanice | `smug = { bm = gang_id|"independent"|nil, bans = { [uuid] = day }, strictness = 0.30 }` | merchant hook: „Zadné dvere“, zákaz obchodu, ceny čierneho trhu bez dotazu na hosta |
| TradeReport `rep_lines` | riadky s `tag = "contraband"` (merchant glue označí podľa `sb2_contraband.listFor`) | `contraband_sale` a notorieta |
| `sb2_contract_state.contracts[*]` | `kind = "smuggle"`, `gang`, `dest_station`, `deposit_px`, `accepted_by`, `package_id`, `result` | zásielka gangu |
| `sb2_reputation.config:sources` | zdroje 10.2 | `add` patch |
| `sb2_gossip.config` | šablóny pre `customs.seized`, `smuggling.wanted`, `smuggling.market_opened` | klebety |

### 13.5 Správy (protokol `v = 1`)

| Správa | Kto → kto | Odpoveď |
|---|---|---|
| `sb2.universe.customsArrival { v, arrival_id, uuid, name, station_id, manifest, crates, ship_dampener? }` | klient → universe host | `{ ok, result = none|clean|found, checkpoint = customs|blockade, faction, lines = [riadky rizika], found?, value?, fine?, bribe = { px, p, lines }?, choices }` / `{ ok = false, reason = disabled|no_owner|duplicate }` |
| `sb2.universe.customsChoice { v, arrival_id, uuid, choice = pay|bribe|resist|breach|inform, claim_id }` | okno → host | `{ ok, outcome = seized|bribed|bribe_failed|resisted|breached, consume = [...], px, debt_points }` |
| `sb2.universe.customsDone { v, claim_id, consumed = [...], px_paid }` | outbox klienta → host (retry) | `{ ok, result = accepted|duplicate }` |
| `sb2.universe.customsLeft { v, arrival_id, uuid }` | player script pri odchode zo sveta s otvorenou kontrolou | – (útek; dedupe) |
| `sb2.world.customsOfficers { v, arrival_id, player_entity, faction, count }` | host → agent stanice (cez hráča, vzor `raids.md` P6) | – |
| `sb2.universe.bmTrade { v, report_id, station_id, player, lines }` | merchant glue / klient → host | `{ ok, result }` (tlak, dôvera) |
| `sb2.universe.smugglingStatus { uuid }` | pane → host | `{ ok, notoriety, wanted, trust, bans, marked }` (keď zrkadlo chýba) |
| `sb2.universe.smugglingFixer { v, uuid, points, claim_id }` / `wantedPay { v, uuid, claim_id }` | pane → host | quote/pay vzor reputácie 6.4 |

Poradie pri voľbe `pay`/`bribe`: host vráti, čo sa má skonzumovať a koľko pixelov → okno zapíše outbox → `consumeItem`/`consumeCurrency` → `customsDone` (retry). Reputácia a notorieta sa zapíšu pri `customsChoice` (rozhodnutie hráča je fakt, aj keby klient spadol). Konzumácia, ktorá zlyhá (tovar zahodený), sa nahlási v `customsDone.consumed` a host zvyšok premení na pokutu / dlh (4.7).

### 13.6 Zrkadlo (F4)

`sm/<uuid>`: `{ n = notorieta, t = úroveň, w = wanted?, tr = { [gang] = dôvera }, b = { [station] = deň }, mk = { [f] = deň } }`, ~150 B na hráča. Riziko kontroly si klient počíta sám (čistá funkcia `sb2_customs_rules.inspectRisk`) zo zrkadiel `s/` (vlastník), frakcií (vojny, blokády), `r/<uuid>` (úroveň), `g/<gang>` (sila), `sm/<uuid>`. Čierne trhy: `s/<station>.bm` (+~10 B na stanicu).

### 13.7 i18n

`smug.reason.*`, `smug.risk.*` (riadky rizika), `smug.customs.*` (okno, voľby, výsledky, rádio), `smug.blockade.*`, `smug.notoriety.tier.*`, `smug.trust.tier.*`, `smug.bm.*` (Zadné dvere, dôvody cien), `smug.crate.*`, `smug.package.*`, `smug.panel.*`, `rep.src.customs_*`, `rep.src.contraband_sale`, `rep.src.blockade_*`, `reason.bm_*`, `contract.title.smuggle`, `event.customs.*`, `event.smuggling.*`, popisy itemov a objektov vo všetkých troch balíkoch (en, sk, cs).

---

## 14. Kto čo vlastní (prehľad pre systems-coder)

| Modul / súbor | Kontext | Vlastní | Typ |
|---|---|---|---|
| `sb2_contraband.lua` | čistý | validácia `sb2_contraband.config`, `listFor`, zhoda manifestu, dynamické pravidlá | nový |
| `sb2_customs_rules.lua` | čistý | `inspectRisk` s riadkami, hod, `p_find`, šanca úplatku, pokuta, výsledky volieb, blokádny bod | nový |
| `sb2_smuggling_state.lua` | čistý | schéma, stropy, dedupe, migrácie, fail-closed | nový |
| `sb2_notoriety.lua`, `sb2_gang_trust.lua` | čistý | stupnice nad `sb2_rep_rules` (úrovne, hysteréza, decay, podiel) | nový |
| `sb2_black_market.lua` | čistý | kto vlastní čierny trh, ponuka, ceny s dôvodmi, tlak | nový |
| `sb2_smuggling_host.lua` | universe host | správy 13.5, denný krok (decay, čierne trhy, zásielky, wanted), doručenie `smug`, zrkadlo | nový |
| `sb2_customs_scan.lua` | klient (player) | manifest z inventára, `on_station`, rádio pri vstupe do systému, outbox | nový |
| `interface/scripted/sb2_customs/` | ScriptPane | okno kontroly | nový |
| `npcs/sb2_customs_officer_*`, `objects/sb2_smuggler_locker`, `items/sb2_sealed_crate`, `items/sb2_smuggled_package`, `objects/sb2_scan_dampener` | assety | colníci, skrytý náklad, balík | nový |
| `sb2_merchant_glue` / `sb2_merchant_hook` | world | „Zadné dvere“ (F15), ceny čierneho trhu (F1), zákaz obchodu, `rep_lines` kontrabandu | rozšírenie |
| `sb2_agent_relay` | klient | volanie skenera z `on_station` | rozšírenie |
| `sb2_contract_*` | host / pane | `kind = "smuggle"`, záloha, karta s rizikom | rozšírenie |
| `sb2_rep_host`, `sb2_reputation.config` | host | nové zdroje | rozšírenie |
| `sb2_world_deaths` | world | filter `sb2_customs_officer_*` | rozšírenie |
| `sb2_economy_day` | čistý | `ctx.smuggling.afterFaction` (po reputácii, pred hook-inboxom) | rozšírenie |
| `sb2_market_pane`, `sb2_faction_panel` | ScriptPane | blok COLNICA, KONTRABAND, NOTORIETA | rozšírenie |
| `sb2_mirror`, `sb2_event_types.config`, `sb2_gossip.config`, `lang/*.config` | – | `sm/`, `s/.bm`, typy, šablóny, texty | rozšírenie |

**Čo ostáva nedotknuté:** FU `humansmuggler` (npctype, pool, tenant), FU drogy a ich recepty, FU obchod vesmírnej stanice a `fucontrabandgoods`, vanilla správanie stráží (`accuse`, `attackthief`), `bountyPoints`, DPS cenový model (čierny trh je mimo DPS), FIS pravidlá R1–R6.

---

## 15. Engine (fork) – návrh riadkov pre `docs/engine-fork.md` sekciu 3 (doc sa tu needituje)

Jadro v1.0 **nepotrebuje** novú zmenu enginu: sken je vanilla player API, okno je ScriptPane, colníci sú NPC s vanilla vzorom `accuse`, čierny trh je merchant hook + F1 + F15, prenos cez universe host (F2), zrkadlo F4, smrti F12.

| # | Funkcia | Prečo Lua nestačí | Náročnosť (odhad) | Upstream | Fáza |
|---|---|---|---|---|---|
| F31 | `player.inventoryItems()` (všetky tašky, kurzor, akčná lišta, vybavenie, ruky ako zoznam descriptorov) | iba ak overenie P1 ukáže, že `hasCountOfItem`/`itemsWithTag` nevidia kurzor alebo vybavenie; potom by sa kontraband dal „schovať“ do ruky alebo kurzora | S | áno, všeobecne užitočné | iba ak P1 zlyhá |
| F32 | Zadržanie pri príchode: player script vie podržať hráča v stave beam-in (neviditeľný, bez interakcie, bez inventára) najviac N sekúnd, kým nepríde verdikt, a modálny ScriptPane (`dismissable: false`) | bez toho môže hráč v prvých sekundách zahodiť tovar alebo zavrieť okno; Lua to rieši pokutou za chýbajúci zvyšok a znovuotvorením okna (4.7), ale fikcia „zastavili ťa pri vstupe“ je slabšia | M | možno | voliteľné, v1.0+ |
| F33 | Cielená nepriateľskosť NPC: `npc.setHostileTo(entityIds)` (NPC ostane v priateľskom tíme, ale môže zraňovať a byť zraňované iba uvedenými entitami) | vanilla tím `enemy` urobí colníkov nepriateľskými ku všetkým hráčom (co-op) a k priateľským NPC stanice; nedá sa obmedziť na jedného hráča | M | možno (užitočné aj pre 19 lovcov a vendetu gangu) | voliteľné, co-op |

Test riadkov: F31 gtest zoznamu slotov + in-game kontraband v kurzore a v ruke; F32 in-game beam-in s otvorenou kontrolou (hráč sa nepohne, po verdikte pokračuje, timeout pustí); F33 gtest damage filtra + in-game dvaja hráči, colníci útočia iba na odmietajúceho a stráže stanice sa nepridajú.

---

## 16. Výkon

| Miesto | Frekvencia | Cena |
|---|---|---|
| Sken manifestu (klient) | raz za príchod na stanicu | O(pravidlá ≤ ~30 × `hasCountOfItem`) + tagy + meny + nádoby; `root.itemConfig` cache na session; < 1 ms raz, nie per frame |
| `customsArrival` (host) | raz za príchod | O(1) + O(riadky manifestu ≤ 24); < 0,05 ms |
| Riziko v termináli | pri otvorení / Refresh | čistá funkcia nad zrkadlom, O(známe stanice) pri zozname |
| Rádio pri vstupe do systému | pri zmene systému | jeden sken + O(stanice systému) |
| Colníci | iba pri odmietnutí | ≤ 3 NPC, `persistent: false`, timeout 120 s |
| Merchant hook | pri otvorení obchodníka | jedno pole `smug` z market stavu; ceny čierneho trhu O(ponuka ≤ 8) |
| Denný krok | raz za ekonomický deň | O(hráči × (gangy + frakcie)) decay + O(gangy × stanice) prepočet čiernych trhov ≤ 4 × 60; < 0,2 ms |
| Zrkadlo | po zmene, throttle | ~150 B × hráči |

Žiadny per-frame kód na serveri ani klientovi (okno kontroly `update` iba outbox).

---

## 17. Edge cases a zlyhania (no silent failures)

| Prípad | Správanie | Trieda |
|---|---|---|
| `sb2_smuggling_state` poškodený / neznáma `schema_version` | fail-closed: pašovanie vypnuté (žiadne kontroly, čierny trh skrytý), stav sa neprepíše, error; terminál „Colnica je po chybe vypnutá, pozri log“ | P1 |
| Chyba `sb2_contraband.config` / `sb2_smuggling.config` | jasná chyba s poľom, pašovanie sa nespustí, zvyšok modu beží | P1 |
| Host neodpovie na `customsArrival` do 10 s | bez kontroly, info log; nikdy konfiškácia bez verdiktu | – |
| Verdikt príde, ale hráč medzitým odišiel zo sveta | `pending` ostane; pri návrate na ten istý svet sa okno otvorí, inak po `pending_ttl` = útek s riadkom v histórii („odišli ste počas kontroly“) | – |
| Konzumácia zlyhá (tovar zahodený / predaný) | zvyšok hodnoty → pokuta / dlh (4.7), riadok v okne | – |
| Klient spadne medzi konzumáciou a `customsDone` | outbox, retry, dedupe `claim_id`; host nikdy nevezme pixely dvakrát | – |
| Nádoba s neznámym itemom (mod odstránený) | pri otvorení sa neznáma položka nevráti, okno to povie menom; ostatné sa vrátia; error raz | P2 |
| Nádoba s poškodenými parametrami | otvorenie odmietnuté s chybou, nádoba ostane (žiadne tiché zničenie) | P1 |
| Vlastník stanice sa zmení počas otvorenej kontroly | kontrola dobehne s pôvodnou frakciou (zapísaná v `pending`) | – |
| Vojna skončí počas cesty | dynamické pravidlo zmizne, nasledujúci príchod ho nevidí; terminál ukazuje stav „do konca vojny“ | – |
| Gang sa rozpadne, hráč má dôveru | dôvera ostane v histórii, bez účinku; nástupca (27) začína s dôverou 0 | – |
| Zásielka: cieľová stanica zmizne / získa vlastníka, ktorý balíky nezakazuje | zákazka `cancelled`, záloha sa vráti, balík → `sb2_empty_package` | – |
| Hráč zomrie s kontrabandom na stanici | vanilla drop pri smrti (podľa obtiažnosti); pašovanie nič nemení | – |
| Hráč príde na stanicu s pending kontrolou z inej stanice | stará = útek, nová kontrola normálne | – |
| Colník NPC typ chýba pre frakciu | fallback `sb2_customs_officer_generic`, warn raz | P2 |
| Spawn colníkov zlyhá (nie je miesto) | odmietnutie platí (reputácia, zákaz), boj sa nekoná, warn | P2 |
| `player.interact` čierneho trhu nenesie TradeReport (P4) | čierny trh cestou B (NPC), do overenia v hre vypnuté `black_market.via = "dealer"` | P1 kandidát |
| Catch-up po neaktivite | decay notoriety a dôvery po dňoch, žiadne nové `wanted` v catch-upe (iba ak hráč priestupok spravil) | – |
| Prekročený `state_max_bytes` | skráti `applied` a históriu neaktívnych, warn | – |

---

## 18. Rozsah verzií a fázy

| Fáza | Verzia | Obsah | Závislosti |
|---|---|---|---|
| **A – „Colnica“** | v1.0 jadro | `sb2_contraband.config` (statické + `war_regime`), sken pri príchode, riziko s riadkami, okno kontroly (zaplatiť / úplatok / odmietnuť / útek), colníci (vanilla vzor), zákaz obchodu, notorieta s úrovňami, nové zdroje reputácie, terminál COLNICA + KONTRABAND + NOTORIETA, rádio pri vstupe do systému, denník `customs.*`, zrkadlo `sm/` | 05 reputácia, `on_station` (G1), F2, F4, F12 |
| **B – „Čierny trh“** | v1.0 jadro | čierne trhy (gang / nezávislý), „Zadné dvere“ (F15 + `player.interact`, F1 ceny s dôvodmi), tlak, dôvera gangu, korupcia, predaj strategického tovaru bez reportu, denník `smuggling.market_*`, klebety | A, 27 gangy, F1, F15 |
| **C – „Skrytý náklad a zásielky“** | v1.0 | `sb2_sealed_crate` + locker, blokádny bod (6) s „Prerazit“ a `marked`, zásielky gangu (9), odmena na hráča `wanted` + zaplatenie, vyčistenie záznamu, tlmič na lodi, falošné doklady | A, B, 02 zmluvy |
| D – „Lovci a zachytenie“ | v1.0+ | 19 číta `wanted` (lovci), 06 nahradí blokádny hod stretnutím, personality korupcia (Trader/Defender), F32, F33, Peacekeeper „galaktický zákon“ | 19, 06, combat, personality |
| E – „Podsvetie“ | v2.0 | kradnutý tovar z prepadnutých konvojov na čiernom trhu gangu, embargá (12) ako kontraband, frakčná utility akcia `CUSTOMS_CRACKDOWN`, sabotážne zákazky frakcií, pamäť gangu o udavačoch | 12, 31, utility AI |

Ak by v1.0 bola veľká, **strih**: A + B je samostatne hrateľná slučka (kúp na čiernom trhu bez zákona, predaj na čiernom trhu za prísnou colnicou, riskni kontrolu). C je prvá na odloženie bez straty slučky.

---

## 19. Otvorené otázky pre autora (s navrhnutou odpoveďou)

| # | Otázka | Návrh |
|---|---|---|
| 1 | Verzia: v1.0 (podľa roadmapy), alebo fáza A už vo v0.5+ hneď po reputácii? | v1.0 podľa roadmapy; A + B ako jadro, C v rámci v1.0, D/E neskôr. Fáza A nepotrebuje combat, dá sa predsunúť, ak bude reputácia v hre overená skôr |
| 2 | Kontrola **dovozná** (iba to, čo hráč nesie na stanicu), nie „všetko, čo vlastní“ (loď)? | áno; zodpovedá tomu, čo engine vie, a pašovanie je o prenesení tovaru na stanicu |
| 3 | Skenovať na klientovi (trust-based) namiesto serverového čítania inventára? | áno; server nemá API, co-op je trust-based; F31 iba ak sken nevidí niektoré sloty |
| 4 | Okno s voľbami pri nájdení (zaplatiť / podplatiť / odmietnuť), útek = odchod zo sveta? | áno; nič sa nezoberie bez voľby, útek je drahší než pokuta |
| 5 | Notorieta ako druhá os popri reputácii (trestný záznam vs. politika)? | áno (8.1); bez nej by pašovanie vždy ničilo politické vzťahy a odmena na hráča by nemala čitateľný vstup |
| 6 | Peacekeeper stanice s „galaktickým zákonom“ (iba narkotiká, bez reputácie u frakcií)? | áno, ale vypnuté v configu do fázy D (`peacekeeper.enabled: false`); Peacekeepers ostávajú mimo reputácie (rep doc 8) |
| 7 | Čierny trh primárne cez „Zadné dvere“ (F15 + `player.interact`) namiesto spawnovaného NPC prekupníka? | áno pre jadro (žiadny spawn v cudzích FU/vanilla dungeonoch, rovnaká cesta na všetkých staniciach); NPC prekupník ako diegetické vylepšenie po overení P4 a miesta spawnu |
| 8 | Default zoznamy kontrabandu (narkotiká FU, `fucontrabandgoods`, `aichip` u Apex/Glitch, `apexbrainjar` u Apex)? | áno ako štart; autor doplní flavor per rasa v JSON bez kódu |
| 9 | Ceny čierneho trhu: výkup 0,55 + 2,5 × prísnosť, predaj 0,95 + prísnosť, tlak −3 % / 10 ks? | áno ako štart kalibrácie; cieľ: pašerácka slučka vynesie o ~30–50 % viac než legálny obchod rovnakého objemu pri riziku ~25 % |
| 10 | Má frakčná AI reagovať na pašovanie (razia, zvýšenie `base`)? | nie vo v1.0 jadre (pašovanie nie je vstup FIS); v2.0 utility akcia `CUSTOMS_CRACKDOWN` |
| 11 | Frakčné sabotážne zákazky (doviezť kontraband nepriateľovi)? | v2.0 s utility AI; vo v1.0 iba zásielky gangov a existujúce `blockade_relief` |
| 12 | Kradnutý tovar z prepadnutých konvojov (31) na čiernom trhu gangu? | v2.0; stohovanie itemov s parametrom „kradnuté“ by rozbilo inventár, treba vlastný item alebo iba cenový efekt (lacnejší tovar kategórie s dôvodom) |
| 13 | Dôvera gangu osobná s podielom skupiny 25 % (ako reputácia)? | áno; jeden knob, rovnaké pravidlá ako reputácia |
| 14 | „Udať balík“ (hráč zradí gang za odmenu od colníkov)? | áno vo fáze C; silná emergentná voľba s trvalým následkom (`grudge` gangu) |
| 15 | Colníci pri odmietnutí bez F33 nepriateľskí ku všetkým hráčom na svete? | áno ako dočasný stav (co-op skupina sa rozhodne spolu); F33 pridať do forku spolu s 19 lovcami |
| 16 | Konfiškovaný strategický tovar ako ponuka do trhu stanice? | nie vo v1.0 (kontraband nie je sledovaná komodita, zmes systémov); otvorené pre v2.0 |
| 17 | Rádio pri vstupe do systému s kontrabandom: zapnuté defaultne? | áno, s vypínačom v záložke Denník; je to hlavná „predvídateľnosť“ rizika mimo terminálu |
| 18 | Číslo feature a názov | 32 Smuggling & Black Market, modul `sb2_smuggling` |

---

**Rozhodnutie autora 2026-12-31:** všetky navrhnuté odpovede (1–18) prijaté. Riadky F31–F33 zapísané do `docs/engine-fork.md` ako voliteľné. Spresnenia v iných dokumentoch (sekcia 10) sa doplnia pri implementácii fázy A.

---

## 20. Test plan

### 20.1 Unit testy (`mod/tests/sb2_smuggling_test.lua`, `python3 tools/run_lua_tests.py`, Lua 5.1/5.3/5.4)

1. Config: platné prejdú; neznámy zoznam v `rules`, neznáma kategória v `war_regime`, `p_max` 1,5, neznáma úroveň v `tier_mod` = chyba s názvom poľa; item neznámy pre `root.itemConfig` = warn a vynechanie.
2. `listFor`: Apex dostane `default_rules` + `black_tech` + `apex_forbidden`; `lawless` frakcia nič; `war_regime` iba pri vojne, výnimka od Dôveryhodného; `blockade_cargo` iba v blokovanom systéme, výnimka od Cteného.
3. Manifest: zhoda podľa mena, tagu `weapon`, meny a kategórie (rozbalenej cez `sb2_economy_tags`); čistý hráč → `clean`; strop 24 riadkov.
4. `inspectRisk`: príklad 4.3 = 0,34 s piatimi riadkami; Úhlavný = 1,0 aj nad `p_max`; clamp `p_min`/`p_max`; neutrálna stanica = žiadna kontrola.
5. Hod: rovnaký `(uuid, station, arrival_seq)` = rovnaký výsledok; nový príchod = nový hod; pending sa po návrate neprehadzuje.
6. `p_find`: otvorený tovar 1,0, nádoba tier 2 = 0,40, s tlmičom 0,28; odhalenie iba nádob, ktoré prejdú hodom.
7. Voľby: pay = konfiškácia + pokuta 0,5 × hodnota (min 100), režimový tovar 0,25; bribe úspech/neúspech podľa deterministického hodu, neúspech × 1,5; resist = zákaz 3 dni + zdroje; útek = `customs_flee`; nedostatok pixelov → `customs_debt` body.
8. Šanca úplatku: príklad 4.5 / 11.3 = 0,55 s riadkami; Úhlavný bez úplatku; clamp 0,05–0,90; veľký náklad malus.
9. Chýbajúci tovar pri konzumácii → zvyšok ako pokuta; dedupe `claim_id`.
10. Blokádny bod: poradie pred colnicou; výnimka Ctený u blokujúceho; „Prerazit“ → `blockade_breach`, `marked` 5 dní, +0,20 u F.
11. Notorieta: zisky, úrovne s hysterézou, Hľadaný pri 75, zrušenie pod 60, decay po 3 dňoch, zaplatenie odmeny → 49; `wanted.issuer` = frakcia s najväčším `by`.
12. Čierny trh: kto ho vlastní (územie gangu / bez vlastníka / nič); ceny príkladu 7.3 (475 / 650); tlak −3 % / 10 ks, strop −40 %, nulovanie s dňom; `trust_mult`; nezávislý × 0,85.
13. Dôvera gangu: zisky a stropy, chytenie poručíka −30, šéf → 0, podiel skupiny 25 %, decay.
14. Zásielka: vypísanie (1 na gang, cieľ mimo územia so `sb2_packages`), záloha, doručenie (odmena + záloha), konfiškácia (záloha prepadá, −15), udanie (−40, `grudge` report), expirácia.
15. Reputácia: zdroje 10.2 idú do fronty s denným stropom; `contraband_sale` z `rep_lines` s tagom `contraband`.
16. Fail-closed: neznáma `schema_version` → vypnuté, bez zápisu; výnimka v dennom kroku → deň dokončený bez pašovania.
17. Veľkosť: 16 hráčov × plný stav < 24 KiB; `sm/<uuid>` < 200 B.
18. Denník a i18n: typy `customs.*`, `smuggling.*` v registri; všetky nové kľúče v en/sk/cs so zhodnými placeholdermi.

### 20.2 In-game (autor, fork build v `C:\Users\rasti\sb2_engine`, hra pred inštaláciou vypnutá)

1. (1 min) Spusti hru, v logu `[SB2_SMUGGLING] running` bez `[Error]`. Terminál: blok COLNICA na stanici s vlastníkom, KONTRABAND v detaile frakcie.
2. (2 min) Overenie P1: kontraband (`powderednarcotics`) postupne v hlavnom inventári, v akčnej lište, v ruke a na kurzore; terminál „Máte pri sebe“ ho vidí vo všetkých prípadoch (inak F31).
3. (2 min) Admin „Kontrola 100 %“ (debug) + príchod na stanicu Floranov s narkotikami: okno s položkami, hodnotou, rizikom a tromi voľbami. Zaplatiť: tovar zmizne, pixely −pokuta presne raz, reputácia −15, notorieta +5, denník `customs.seized`.
4. (2 min) Úplatok pri šanci z okna; opakovať s novým príchodom; neúspech = konfiškácia a vyššia pokuta podľa okna.
5. (3 min) Odmietnuť: colníci sa beamnú, zaútočia; utiecť na loď. Obchodník na stanici odmietne popupom s dôvodom 3 dni. Zabitie colníka → reputácia −40 v detaile.
6. (2 min) Útek: pri otvorenom okne beam na loď → reputácia −40, notorieta +10; návrat na stanicu do 10 min s pending kontrolou na tom istom svete → okno sa otvorí s tým istým výsledkom.
7. (1 min) Čistý hráč pri kontrole: iba rádio „v poriadku“, žiadne okno.
8. (3 min) Čierny trh: stanica v území gangu (admin Spawn gang + Seed demo) → u obchodníka tlačidlo „Zadné dvere“, ponuka, výkup narkotík s dôvodom „+N % riziková prirážka“; predať 20 ks → cena klesne s riadkom „trh nasýtený“; dôvera gangu +. Overenie P4 (TradeReport z `player.interact`).
9. (3 min) Nádoba: zapečatiť narkotiká v lockeri na lodi, príchod s kontrolou 100 % → odhalenie podľa `p_find` (pri debug fixnom hode obidve vetvy); otvoriť nádobu → tovar späť presne raz; zavrieť hru cez správcu úloh počas balenia → po štarte tovar alebo nádoba, nikdy nič aj nič.
10. (3 min) Blokáda (admin): príchod na blokovanú stanicu s jedlom → okno blokujúcej frakcie, „Prerazit“ → reputácia blokujúceho −30, `marked`; následný príchod na stanicu blokujúceho ukáže +20 % s riadkom „označený“.
11. (3 min) Zásielka gangu: prijať (záloha), doniesť balík na cieľ, odovzdať u obchodníka → odmena + záloha; druhá zásielka chytená → záloha prepadá, dôvera −15.
12. (2 min) Notorieta admin na 80 → Hľadaný, denník `smuggling.wanted`, vydavateľ odmieta obchod; zaplatiť odmenu v termináli → notorieta 49, obchod funguje.
13. (co-op, 5 min) Dvaja hráči prídu spolu, iba jeden nesie kontraband: rôzne výsledky, druhý vidí v termináli riziko prvého; odmietnutie jedného → colníci (bez F33) útočia na oboch; podiel skupiny reputácie 25 % u druhého.
14. (1 min) Odolnosť: poškodiť kópiu `sb2_smuggling_state` → error v logu, žiadne kontroly, čierny trh skrytý, ekonomika beží, súbor sa neprepíše.
15. Výsledky: `python3 tools/local_dev.py results` (príchody, kontroly, zadržania, úplatky, čas `customsArrival` < 0,05 ms, denný krok < 0,2 ms navyše).

---

## Status

- **Verzia**: v1 (otázky rozhodnuté 2026-12-31)
- **Dátum**: 2026-12-31
- **Fáza**: fáza A „Colnica“ implementovaná (2026-12-31), čaká na in-game test; B–E bez kódu
- **Feature**: 32 Smuggling & Black Market
- **Cieľová release**: v1.0 (fázy A–C), v1.0+ (D s 19/06/combatom), v2.0 (E)
- **Závislosti**: reputácia 05 (úrovne, zdroje, `rep_tiers`), hook príchodu `on_station` (23 G1), gangy 27 (fáza B), zmluvy 02 (fáza C), FIS (sféry, vojny, blokády), Event Log, universe host F2, zrkadlo F4, F1, F12, F15; voliteľne F31–F33, 19, 06, 12
- **Predpoklady na overenie v hre**: P1 `hasCountOfItem` / `itemsWithTag` vidia kurzor, akčnú lištu, vybavenie a ruky; P2 `player.interact("OpenMerchantInterface", …)` zo ScriptPane otvorí natívne okno s `sellPrices` (F1); P3 vanilla stráže stanice sa nepridajú k boju colník vs. hráč (alebo sa pridajú na stranu colníkov, nie proti nim); P4 obchod cez okno otvorené `player.interact` vytvorí TradeReport (inak čierny trh cestou B); P5 FU pool `humansmuggler` sa dá načítať `root.assetJson("/npcs/merchantpools.config")`
- **Dotknuté docy (spresnenia, zatiaľ nezmenené)**: `docs/faction-reputation.md` (zdroje 10.2, `rep_lines` tag `contraband`), `docs/gang-networks.md` (dôvera gangu, korupcia, zásielky, väzba na `smugglers` archetyp), `docs/delivery-contracts.md` (`kind = "smuggle"`, riziko na karte `blockade_relief`), `docs/bounty-integration.md` 8 (`wanted` zo smugglingu ako vstup pre 19), `docs/event-log.md` (typy `customs.*`, `smuggling.*`), `docs/station-gossip.md` (šablóny), `docs/engine-fork.md` (F31–F33), `docs/roadmap.md` (riadok 32 → odkaz na tento doc)

### Implementačné poznámky k fáze A

- Informácie o colnici (11.1) sú v samostatnom paneli `sb2_customs_info` (tlačidlo „Colnica“ v termináli), nie v záložkách Trh / Frakcie; prepínač rádia (11.2) je tam tiež.
- Notorieta vyhasína lenivo pri čítaní, denný krok a `ctx.smuggling.afterFaction` netreba.
- Zabitie colníka hlási skript colníka hráčovi (nie F12 / `sb2_world_deaths`).
- Jeden NPC typ `sb2_customs_officer` (rasa podľa `home_races` frakcie), nie typ per frakcia.
- Otvorená kontrola sa drží aj v player property `sb2_customs_open` (player skript sa pri warpe zakladá nanovo). Stratená odpoveď hosta (hráč okno nevidel) sa nepočíta ako útek.
- Sken posiela kandidátov zo všetkých zoznamov, platné pravidlá filtruje host; strop riadkov 64 (`limits.max_manifest_rows`).
- Mimo fázy A ostáva: blokádny bod a `blockade_cargo`, `marked`, `wanted`, korupcia gangu (člen rizika je pripravený), Peacekeeper colnica.
- F31 (`player.inventoryItems`) a F33 (`npc.setHostileTo`) sa použijú, ak ich engine má; F32 nemá definované API, náhrada je znovuotvorenie okna a pokuta za chýbajúci tovar.

**Rozhodnutie autora 2026-12-31:** vojnový režim colnice neberie unikátne zbrane. Pravidlo má `exempt_rarities` (`legendary`, `essential`); vzácnosť sa číta z parametrov inštancie predmetu, inak z jeho configu. Bežné, neobvyklé a vzácne zbrane ostávajú vo vojne kontrabandom pre hráčov pod stupňom Dôveryhodný.
