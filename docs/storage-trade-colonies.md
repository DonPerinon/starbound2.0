# Obchodný sklad a kolónie FU (`sb2_depot`, `sb2_colony`) – Design Document (features 03 Player Trade Post a 13 Colony Demand, návrh; jadro v1.0)

Dve žiadosti veteránov FU, ktoré majú spoločný koreň: **hráč už má vo FU výrobu a obyvateľov, ale galaxia o nich nevie.** Automatizovaná základňa chrlí tyče, med a jedlo do truhiel, kolónia platí nájom a addony FU vyrábajú papier a psionickú energiu. Nič z toho sa nedotkne trhu, frakcií ani firmy. Tento dokument to prepojí bez toho, aby zmenil jediné číslo FU.

1. **Obchodný sklad** (`sb2_trade_depot`, „Obchodný sklad“): kontajner na svete hráča, napojený na trh jednej stanice. Čo doň FU automatizácia (kheAA) naleje, predá za aktuálny burzový index stanice so zobrazeným dôvodom, voliteľne objedná vstupy. Má kvóty, minimálnu cenu a poplatok, takže nerozbije ceny a nie je to tlačiareň peňazí.
2. **Kolónia ako holding firmy** (`sb2_colony`): kolónia s listinou `sb2_colony_charter` (`docs/raids.md` 3) dostane súpis nájomníkov, odhad nájmu podľa vzorca FU, voliteľný odvod nájmu do pokladnice firmy, **fyzický dopyt** nájomníkov (spíž `sb2_colony_pantry`, ktorá cez API šťastia FU zvyšuje nájom, nikdy ho neznižuje), a vo vyššej fáze **malý trh** (stanica druhu `colony`), na ktorý chodia NPC konvoje a na ktorý reagujú frakcie.

Inšpirácia: X4 (stanica hráča s obchodnými pravidlami: minimálna cena, rezerva, povolené tovary), Stellaris (populácia s potrebami, nedostatok má čitateľný dôsledok), EVE (vzdialený predaj má poplatok a logistiku, nie teleport zadarmo).

Súvisiace: `docs/vision.md` (FU-native, transparent depth, co-op trust), `docs/economy-system.md` (2.2 vrstvy ceny, 2.5 dostupnosť, 3.4 hráčsky tlak, 6.2 glut), `docs/trade-flow-v01.md` (2.4 inbox, 2.5 exporty, scheduler), `docs/player-trade-loop.md` (TradeReport, agent stanice je jediný zapisovateľ trhu), `docs/m4-decision-options.md` (`sell_factor_ref`, P-A/P-B), `docs/trading-company.md` (pokladnica, kniha 5, sklady 8, 10.1 Trade Post), `docs/player-power.md` (vplyv `@co`, clo 6.1, krivda 8.2, C-pravidlá, ťažba 25: `sb2_mining_claim` je sesterský objekt), `docs/raids.md` (holding, listina, meranie obrany), `docs/power-grid-pipes.md` (2.2 kheAA, 5.3 most paliva na 13 Colony Demand), `docs/industrial-chains.md` (`chain_input`, anti-exploit `sell_factor_ref`/`buy_factor_ref`), `docs/delivery-contracts.md` (index ceny z `sb2_supply` pre nenačítané stanice), `docs/performance-baseline.md` (rez dňa 4 ms, hooky ako nedeliteľné jednotky), `docs/engine-fork.md` (F1, F4, F12, F16, F17, F27, F34, F41, F42).

## Out of scope tohto dokumentu

- **Prepis FU.** Žiadna zmena `colonycore`, `colonydeed*`, tenant súborov, addonov, kheAA, cien ani receptov. Nájom FU ostáva presne taký, aký je; mod ho iba **meria**, voliteľne **presúva** (nie tvorí) a jediný nový vplyv naň je spíž, ktorá cez verejné API FU (`providesHappiness`) pridá najviac +5 šťastia a nikdy neuberie.
- **Nový transport itemov.** Tovar do skladu dopraví hráčova sieť kheAA, smartboxy, potrubia F19 alebo ruka. Sklad je iba cieľový kontajner.
- **Simulácia nenačítaných svetov.** Sklad predáva iba to, čo v ňom fyzicky je, a beží iba na načítanom svete. Kolónia „žije“ bez hráča iba ako čísla (dopyt trhu), nie ako bežiace stroje FU.
- **Vlastná obchodná stanica s vlastnými NPC obchodníkmi** (v2.0, `roadmap.md` 113). Trh kolónie (K2) používa nájomníkov FU/vanilla typu `merchanttenant`, nie nové NPC.
- **PvP a konkurencia firiem.** Jedna firma na vesmír (`trading-company.md` 3.1).
- **Predaj nesledovaných itemov.** Sklad predáva iba 124 sledovaných komodít (`sb2_economy_tags`); ostatné nechá a povie to (otázka 2).
- **Predaj z lode hráča (BYOS)** v prvých fázach (otázka 3).

---

## 1. Ciele

| Cieľ | Princíp |
|---|---|
| Automatizačný hráč má dôvod stavať výrobu „na export“: čo vyrobí, predá na trhu bez lietania s plným inventárom, ale za cenu s poplatkom a pod kvótou | Living Economy, Trader/builder profil |
| Každý predaj má riadok dôvodu: index stanice, dôvod indexu („−12 % prebytok rudy na Fenrir Hub“), poplatok, doprava, kvóta | Transparent depth |
| Predaj zo skladu hýbe dostupnosťou a cenou stanice rovnakým mechanizmom ako predaj hráča: veľa predaja = nižšia cena = samoregulácia | žiadna tlačiareň peňazí |
| Nájom a nájomníci FU sa premietnu do firmy, trhu a frakcií, ale čísla FU ostanú nedotknuté | FU compatibility first |
| Kolónia má **skutočný** dopyt (spíž spotrebúva skutočné FU itemy) a **čitateľný** dôsledok (šťastie a nájom FU, cena na trhu kolónie) | Emergent storytelling |
| Funguje v SP bez firmy (pokladnička v sklade) aj v co-op s firmou (kniha) | SP-first, co-op compatible |
| Skript objektu < 0,2 ms na beh (raz za 10 s), denný hook < 1 ms, nič per frame | Performance < 1 ms |
| Kategórie dopytu, roly nájomníkov, addony, kvóty, poplatky v JSON so `schema_version` | Data-driven, modovateľnosť |

**Nie je cieľom:** nahradiť obchod u obchodníka. Osobný predaj na stanici je vždy výhodnejší (bez poplatku, s reputáciou, s hráčskym tlakom, ktorý hráč vidí hneď). Sklad je pohodlie za cenu, nie lepší kanál.

---

## 2. Čo už existuje a čo z toho vyplýva

### 2.1 FU a vanilla (grep 2027-01-02 v `C:\Users\rasti\fu_unpacked`, `C:\Users\rasti\sb_vanilla_unpacked`)

| Čo | Kde | Záver |
|---|---|---|
| **Vanilla deed** (FU kópia skriptu): nájomník z `.tenant`, nájom = `rent { periodRange [900, 1800] s, pool }` (balíček pokladu, napr. `merchantGift`) na úrovni `world.threatLevel()`; časovač beží na `world.time`, teda iba na načítanom svete; pri interakcii so splatným nájmom `world.spawnTreasure` pri deede; správa `getRent` vráti `pool` a úroveň a resetuje časovač | `objects/spawner/colonydeed.lua` (`isRentDue`, `getRent`, `getTenants`, `isOccupied`), `tenants/*.tenant` (vanilla 24, FU 77 súborov s `rent`) | nájom vanilla deedu sú **itemy**, nie pixely. Mod ho nemení ani nepresúva; iba ho ukáže („balíček merchantGift každých 15–30 min“) |
| `kheAA_deedLink`: raz za sekundu zavolá `onInteraction` na deedoch so splatným nájmom v okruhu 32 | `objects/kheAA/kheAA_containerLink/kheAA_deedLink.lua` | FU už automatizuje výber vanilla nájmu; nič nepridávame |
| **Colony system 2**: `colonydeedmk2` (`isRentDue` vždy `false`, vyžaduje posteľ), `colonydeedmk2tiny`; **`colonycore`** (kontajner 1 slot `money`): každých `productionTime` 150 s vloží `10 × nájomníci × šťastie / 10` pixelov; nájomníci = počet MK2 deedov v `wellRange` 128 s `isOccupiedMk2`; šťastie = 10 + Σ `amountHappiness()` objektov s `providesHappiness()`; dobieha zameškaný čas cez `os.time` najviac `maxOfflineSeconds` (3600 s); druhé jadro v dosahu sa rozbije | `objects/colonysystem2/colonycore/colonycore.object`, `scripts/colonycorefu.lua` | nájom MK2 sú **pixely v kontajneri jadra**: dajú sa fyzicky presunúť (nie vytvoriť) do pokladnice firmy. Vzorec sa dá presne zopakovať pre UI |
| **Addony kolónie** (kontajnery, výroba do vlastných slotov, výťažok `n / n^(1/3)` podľa nájomníkov jadra, iba jeden addon druhu v dosahu sa počíta): recyklácia (+1, papier, polymér, sklo), čistička (+2, odpadová voda, fosfor, zriedka ruda), darovanie krvi (−1, biologické), psionický zberač (+10, 200 W, psionická energia), skryté kamery (−5), difuzér drog (−10, 25 W), komunitná záhrada (+2, jedlo), hobby stôl (+6), počítačová učebňa (+10, 4 W), FTL anténa (+15, 20 W), podprahové správy (+12, 12 W) | `objects/colonysystem2/addons/*` | výroba kolónie FU sú **skutočné itemy v kontajneroch**: sklad ich môže predávať (D0). Vzor „iba prvý addon druhu sa počíta“ (`wellsDrawing == 1`) prevezme naša spíž, aby sa šťastie nedalo nafúknuť kopou spíží |
| Strážni nájomníci `friendlyguardtenant`, FU `fuguard_*` | `tenants/guards/` | rola `guard` (obrana v `raids.md` 6.1, tu dopyt po medicíne) |
| World property `tenantCount` | `colonydeed.lua` | iba orientačné (vanilla ho počíta nepresne pri vysťahovaní); súpis robíme z deedov |
| kheAA sieť plní ľubovoľný kontajner cez `kheAA_containerLink` | `docs/power-grid-pipes.md` 2.2, `player-power.md` 25.16 M-P1 | sklad je obyčajný kontajner, kheAA ho plní bez úprav (predpoklad D-P1 = M-P1) |
| Kontajner skript dostane `containerCallback()` pri zmene obsahu | vanilla, použité vo FU (`smartbox/comparer.lua`, `fossildisplay.lua`) | sklad nemusí skenovať naprázdno: skenuje iba po zmene alebo po uplynutí intervalu |

### 2.2 Náš mod

| Súčasť | Čo dáva | Stav |
|---|---|---|
| `sb2_supply` (dostupnosť na stanicu a kategóriu v universe, `priceFactor` 0,6–1,5) | index ceny aj pre **nenačítanú** stanicu (vzor zmlúv, `delivery-contracts.md` 3) | kód |
| Hook-inbox + `prepareDelivery`/`commitDelivery` | cenový event na trhu stanice pri ďalšom doručení (dedupe `delivery_id`) | kód |
| Agent stanice = jediný zapisovateľ market stavu (`player-trade-loop.md` 8.1) | sklad **nesmie** písať do market stavu stanice priamo; ide cez universe a inbox | kód |
| `sell_factor_ref` 0,2 / `buy_factor_ref` 1,0 (`sb2_chains_rules.config` `anti_exploit`) | spoločná referencia výkupu a nákupu, invariant proti arbitráži | kód |
| Firma: pokladnica, append-only kniha, `company_host:batch` (jeden zápis denne), `journal` | kam idú peniaze, kto čo nastavil | C1 kód |
| Ťažobná licencia `sb2_mining_claim` (25.2–25.3): kontajner v sieti kheAA, výkup sledovaných kategórií, relácie s `session_id`, outbox | **sesterský objekt**: sklad preberá jej spotrebu kontajnera, relácie a outbox (spoločné jadro `sb2_depot_core`, sekcia 5.6) | návrh |
| Holding a listina `sb2_colony_charter` (`raids.md` 3): registrácia sveta, počet deedov, meranie obrany, režim „neutrálna osada“ | kotva kolónie; K0 rozšíri súpis o nájomníkov a jadro | návrh (raids A) |
| Most paliva na dopyt kolónie (`power-grid-pipes.md` 5.3) | vzor „dopyt holdingu odčerpá dostupnosť najbližšej stanice“ | návrh |
| `universe.sendOwnUniverseMessage` zo server sveta (F12, overené zo zdroja v `convoy-escort-b.md` S5) | objekt posiela hostovi priamo, bez prítomného hráča; F27 iba ak promise nevráti výsledok | fork |

**Dôsledok:** sklad nepotrebuje nový cenový model. Cena = existujúci index `sb2_supply` + známe regionálne vrstvy, efekt predaja = existujúci posun dostupnosti + cenový event v hook-inboxe. Kolónia nepotrebuje nový obyvateľský systém: nájomníci, nájom a šťastie sú FU, mod ich číta a pridáva jednu spíž.

---

## 3. Hráčske slučky

### 3.1 Automatizačný hráč (sklad)

```
FU stroje (kameňolom, centrifúga, huta, úle, farma) ──kheAA──► Obchodný sklad (kontajner)
        ▲                                                           │ každých 10 s: sledované itemy nad limitom ceny, pod kvótou
        │                                                           ▼
  objednané vstupy (D1) ◄── objednávka zo stanice ◄── index stanice ─► predaj: px do pokladnice (kniha 1 riadok/deň) alebo do pokladničky skladu
                                                                    │
                                                                    ▼
                                           dostupnosť stanice ↑ → index ↓ → „predané 340 ks, limit 0,90 drží zvyšok“
```

Typický večer: Beta má na Kepler IV titánovú hutu FU napojenú na sklad prepojený s Fenrir Hub (ten istý systém). Sklad ukáže „titánová tyč: index 1,18 (nedostatok tyčí na Fenrir Hub: −2 konvoje blokáda Apex) → 39 px/ks po poplatku 10 %, kvóta dnes 50/50, limit 0,90“. O hodinu neskôr index spadne na 0,97, lebo sklad sám zaplnil dostupnosť. Beta zvýši limit na 1,0 a zvyšok tyčí čaká na ďalší deň alebo ich odvezie osobne do Ares Dock, kde je cena vyššia.

### 3.2 Staviteľ kolónie

```
deedy MK2 + jadro FU ──► nájom FU (px v jadre) ──► [voliteľne] odvod do pokladnice firmy (kniha „nájom kolónie“)
        │                         ▲
        ▼                         │ šťastie +0…+5
  súpis nájomníkov (listina) ──► dopyt (jedlo, medicína, …) ──► spíž: spotrebuje skutočné FU itemy
        │                                                          │ nedostatok
        ▼                                                          ▼
  trh kolónie (K2): ceny, NPC konvoje, clo, frakcie      „Kolónia Gamma Base: jedlo 0,28 – hladujú“ (Deník, rádio)
```

---

## 4. Obchodný sklad: mechanika

### 4.1 Objekt `sb2_trade_depot`

| Vlastnosť | Návrh |
|---|---|
| Vzhľad | kontajner v štýle FU priemyselných strojov (sprite 24×24, generátor v `prototypes/sprites/`), displej s farbou stavu (zelená predáva, žltá drží limit/kvótu, červená chyba) |
| Kapacita | 24 slotov (`objectType container`), žiadny vyhradený slot |
| Recept | tier 2, vanilla materiály (železné tyče, sklo, drôt), odomknutý po prvom použití terminálu `sb2_market` (nie je nutná firma) |
| Umiestnenie | svet s **holdingom** (listina `sb2_colony_charter` do `holding_radius`) alebo FU vesmírna stanica hráča (`playerstation`); inak funguje ako obyčajný kontajner a po E povie „Sklad obchoduje iba na holdingu alebo stanici hráča: polož listinu kolónie“ |
| Strop | `max_depots` 4 na vesmír (+1 za úroveň mocnosti od Koncernu, `player-power.md` 7.3); nad stropom obyčajný kontajner s hláškou |
| Režimy | `view` (iba súhrn obsahu vo firme, nahrádza `sb2_company_depot` z `trading-company.md` 8.1 bod 2), `sell`, `sell_buy` (D1) |
| Skript | `scriptDelta` 600 (10 s), `containerCallback` nastaví príznak „zmenené“; bez per-frame logiky |
| Interakcia | E otvorí ScriptPane `sb2_depot_pane` (nastavenia, náhľad cien, dnešné predaje, dôvody); obsah kontajnera cez štandardné okno kontajnera (druhé tlačidlo), aby kheAA a hráč pracovali ako s každou truhlou |

### 4.2 Prepojenie na stanicu

- Sklad sa prepojí na **jednu** známu ekonomickú stanicu S (`known_stations`, nie kolónia v D0).
- **D0:** S musí byť v tom istom systéme ako holding, alebo do `neighbour_distance` (2) Čebyševovej vzdialenosti (ako odbytová stanica ťažby, 25.6). Bez prepojiteľnej stanice sklad nič nepredá a povie prečo.
- **D1:** dosah až `max_route_distance` (`sb2_trade_flow.config`) so zásielkou na ceste (4.7).
- Prepojenie mení ktorýkoľvek člen firmy (bez firmy majiteľ skladu); zmena platí od ďalšieho denného kroku, zapíše sa do `journal` (`depot_linked`).
- Prepojenie na stanicu frakcie, ktorá je vo vojne s firmou (`co_war`), je zakázané („Apex s vami neobchoduje: vojna“); existujúce prepojenie sa pri vyhlásení vojny pozastaví (`suspended`, dôvod).

### 4.3 Cena (burzový index)

Market stav stanice žije vo world property jej sveta a píše ho iba agent stanice. Sklad preto **nepozná presnú cenu obchodníka** (hráčsky tlak dňa, šum, `chain_input` na mieste). Používa **burzový index**, ktorý universe vie spočítať pre každú stanicu, aj nenačítanú (rovnaký princíp ako index zmlúv, `delivery-contracts.md` 557):

```
I(S, c)      = priceFactor(avail(S, c)) × (1 + A_known(S, c))          -- priceFactor zo sb2_supply: 0,6 … 1,5
A_known      = clamp(Σ regionálne eventy, ktoré universe pozná, a_min −0,2, a_max +0,5)
               (blokáda FIS, clo firmy co_tariff, blokáda firmy, co_mining_supply, depot_supply)
p_sell(item) = floor( base_FU(item) × sell_factor_ref (0,2) × I × own_mult × (1 − fee) × (1 − transport) )
fee          = depot_fee (0,10)
transport    = 0 v tom istom systéme, inak transport_per_unit (0,02) × vzdialenosť (D1)
own_mult     = 1,05 na stanici firmy (power_home), 0,90 pri aktívnom C8 frakcie voči firme, inak 1
```

- `base_FU` je cena itemu z `root.itemConfig` (FU balance sa nemení, iba násobí, `m4-decision-options.md` 3).
- **Riadky dôvodu** (i18n kľúče, vzor `sb2_faction_economy.formatReason`): `reason.depot_index` „index 1,18: nedostatok tyčí na Fenrir Hub“, `reason.depot_fee` „−10 % provízia skladu“, `reason.depot_transport` „−4 % doprava (2 sektory)“, `reason.power_home` „+5 % vaša stanica“, `reason.power_faction_tariff` „−10 % clo Apex proti firme“.
- Pane ukazuje vedľa indexu aj **poslednú známu cenu obchodníka** zo snapshotu poslednej návštevy („obchodník pred 3 dňami: 41 px“), aby hráč videl rozdiel kanálov. Nikdy nesľubuje presnú cenu obchodníka.
- Invariant proti slučke kúpa–predaj (kontrola configu pri načítaní, chyba = sklad vypnutý s jasnou správou): `buy_factor_ref × price_min_factor × (1 + a_min) × (1 + fee) > sell_factor_ref × price_max_factor × (1 + a_max) × own_mult_max`, teda najlacnejší nákup na ľubovoľnej stanici je drahší ako najdrahší predaj na ľubovoľnej inej (aj bez dopravy). S defaultmi 1,0 × 0,6 × 0,8 × 1,1 = 0,528 > 0,2 × 1,5 × 1,5 × 1,05 = 0,473. Orezanie `A_known` platí iba pre index skladu; cena u obchodníka ostáva podľa `economy-system.md` 3.2.

### 4.4 Limity: kvóta, minimálna cena, strop

| Limit | Pravidlo | Default (odhad) | Čo hráč vidí |
|---|---|---|---|
| **Kvóta stanice** | na stanicu S, item a ekonomický deň: `remote_quota = quota_mult × daily_turnover_baseline(item)`; **spoločná** pre všetky sklady aj ťažobné licencie firmy predávajúce do S | `quota_mult` 0,5 (ruda 200 → 100 ks, jedlo 400 → 200 ks, medicína 50 → 25 ks) | „kvóta dnes 100/100, ďalšie zajtra“ |
| **Minimálna cena** (X4 pravidlo) | hráč nastaví na sklad (a voliteľne na item) `min_index` ∈ {0,6 … 1,5}; pri `I < min_index` sa item nepredá | 0,90 | „drží: index 0,86 < limit 0,90“ |
| **Rezerva** | hráč nastaví na item „nechať N ks“ (napr. palivo pre generátory v tej istej sieti) | 0 | „rezerva 200 ks uránu“ |
| **Denný strop skladu** | hodnota predaja skladu za deň | `depot_px_cap_day` 2 500 px | „strop dňa 2 500 px dosiahnutý“ |
| **Posun dostupnosti** | každá dávka posunie `avail(S, c)` ako predaj hráča: `+player_coefficient × ks / baseline_kategórie`, najviac `player_max_per_trade` (0,25) na dávku; súčet s hráčskymi obchodmi najviac `player_max_total` (0,6) na deň | `sb2_supply.config` | index v pane klesá s predajom, riadok „−6 % vaše predaje (sklad Kepler IV)“ |
| **Extrémny glut** | dávka, ktorej podiel `> extreme_share_threshold` (5), sa oreže na prah; sklad nikdy nevyvolá `extreme_glut` susedov | – | „dávka orezaná: trh by sa zrútil“ |

Čísla sú **prvý odhad** na kalibráciu v playteste (otázka 6). Porovnanie: ťažobná základňa firmy dáva ~390–1 300 px/deň (`player-power.md` 25.4); jeden sklad so stropom 2 500 px/deň a kvótou na jednu stanicu a deň je v tom istom pásme a so 4 skladmi na 4 rôzne stanice sa dá dostať na ~5–8 000 px/deň iba vtedy, keď je výroba rozložená cez viac kategórií a trhov. Samoregulácia: každý predaj tlačí index dole, takže reálny výnos je nižší ako strop.

### 4.5 Priebeh predaja (world ↔ universe)

```
sklad (svet holdingu, server):
  každých 10 s, ak zmenené alebo uplynulo 60 s:
    quote = posledná cenovka od hosta (platnosť quote_ttl_s 120 s, seq)
    pre každý slot: sledovaný item, nie rezerva, I ≥ min_index, zvyšok kvóty > 0
      n = min(počet − rezerva, zvyšok kvóty zo cenovky, zvyšok denného stropu)
      world.containerConsume(self, { name, count = n, parameters })    -- itemy s parametrami: iba ak sú ≤ 2 KiB, inak nechá
      storage.batch += { item, n, quoted_px }
    ak batch ≥ 1 položka a (≥ 60 s od posledného odoslania alebo hodnota ≥ 500 px):
      storage.outbox[batch_id] = batch;  universe.sendOwnUniverseMessage("sb2.universe.depotSale", { v, depot_id, batch_id, lines, quote_seq })
host (universe):
  dedupe batch_id (ring 64); overí prepojenie, stav, kvótu
  cena = vlastný index hosta (host je autorita); ak sa líši od quoted_px o > 5 %, platí hostova a odpoveď nesie price_adjusted
  kvóta: nad zvyšok -> riadok over_quota; itemy sú už spotrebované, preto sa prijmú za 50 % ceny (over_quota_pct) a zapíšu warn (no silent failures, nič sa nestratí)
  avail(S, c) += posun (4.4); hook-inbox S: event depot_supply (4.6)
  peniaze: firma -> pending_px[depot] (kniha pri dennom kroku); pokladnička -> odpoveď nesie px na výplatu
  odpoveď { ok, batch_id, px, lines[{item, n, px, reason_keys}], quote }   -- nová cenovka v tej istej odpovedi
sklad:
  ok -> outbox zmaže batch; pokladnička: containerPutItems(self, money) PRED zmazaním outboxu, s príznakom paid_batch
  chyba/timeout -> opakuje pri ďalšom behu (max 20 pokusov, potom error v logu a červený displej; batch ostáva v storage)
```

- **Kde to beží:** rozhodovanie „čo spotrebovať“ na svete (jediné miesto, kde sú itemy), cena, kvóta a peniaze na universe hoste (jediné miesto s celkovým stavom). Žiadny zápis do world property stanice.
- **Okno pádu:** spotreba itemov a zápis `storage.batch` prebehnú v jednom volaní skriptu objektu; svet ukladá kontajner aj `storage` tej istej entity spolu, takže pád pred uložením sveta vráti oboje. Po uložení je batch v outboxe, kým ho host nepotvrdí (dedupe). Pokladnička: `paid_batch` zabráni dvojitej výplate, ak odpoveď príde dvakrát.
- **Bez universe hosta** (vanilla engine, S-B bez hosta): sklad je obyčajný kontajner, displej „Sklad potrebuje hostiteľa galaxie“.

### 4.6 Efekt na trh stanice (eventual consistency)

- Universe strana posunie `avail(S, c)` hneď (index pre všetky ďalšie sklady a pre zmluvy sa prepočíta v tom istom dni).
- Market stav stanice dostane pri ďalšom doručení hook event `depot_supply` `{ items, magnitude = min(depot_supply_cap 0,15, hodnota_dňa / 1 000 × 0,01), expires_day = d + 2, owner }` (vzor `co_mining_supply`), dôvod `reason.depot_supply` „−4 % dodávky zo skladu firmy Hviezdny prach“. Viac dávok za deň = jeden event so súčtom (strop), nie event za dávku.
- Hráč na stanici teda vidí dôsledok skladu u obchodníka najneskôr pri ďalšom doručení (do 30 s relay, `player-trade-loop.md` 8.8), aj keď stanicu roky nenavštívil (inbox).

### 4.7 Nákup vstupov (D1)

| Prvok | Pravidlo |
|---|---|
| Čo sa dá objednať | sledované itemy kategórií, ktoré S **exportuje** (`trade-flow-v01.md` 2.5), keď `avail(S, c) ≥ buy_min_availability` (0,5) |
| Cena | `ceil(base_FU × buy_factor_ref (1,0) × I × (1 + fee) × (1 + transport))`, riadky dôvodu ako 4.3 |
| Objednávka | v pane: item, počet, „opakovať denne“ (stála objednávka, X4), strop `order_quota_mult` 0,25 × baseline na deň; platí sa pri potvrdení z `pool` (riadok `depot_buy`) alebo, bez firmy, pixelmi hráča cez `player.consumeCurrency` (vzor pokuty, `faction-reputation.md` 6.4) |
| Efekt | `avail(S, c) −= posun` (ako nákup hráča), hook event `depot_demand` +, dôvod „+3 % objednávky skladu firmy“ |
| Doručenie | zásielka `arrive_day = d + travel_days` (`ceil(vzdialenosť / 4)`, v tom istom systéme 0); po `arrive_day` sklad pri najbližšom behu na načítanom svete požiada `depotPull`, host vráti riadky, sklad ich vloží (`containerAddItems`), potvrdí `depotPullAck`; čo sa nezmestí, ostáva u hosta (`waiting_space`), nikdy sa nezahodí |
| Riziko (D2, voliteľné) | zásielka nad `risk_min_px` (2 000) je konvoj firmy v `sb2_convoy_risk` (gangy, vojna, blokáda); strata = položky preč, polovica ceny späť (`lost_refund_pct` 0,5), hlásenie s dôvodom; Eskorta flotily (10.1) ju chráni |
| Zrušenie | pred `depart_day` plná vratka, potom nie |

Sklad v režime `sell_buy` môže predávať aj kupovať, ale **nie ten istý item** (pravidlo v pane, „titánová ruda sa tu kupuje, nepredá sa“). Invariant 4.3 robí slučku stratovou aj bez toho; pravidlo je kvôli čitateľnosti.

### 4.8 Kam idú peniaze

| Situácia | Cieľ | Kniha |
|---|---|---|
| Firma existuje, sklad je firemný (default pri položení členom) | `pool` | jeden riadok `depot_sale` na sklad a deň v `company_host:batch` (`ref = c:<firma>:depot:<id>:day:<d>`), rozpis po itemoch v `sb2_depot_state.days` |
| Voľba „na môj podúčet“ | `m:<uuid majiteľa>` | rovnako, iný účet |
| Bez firmy (SP, alebo hráč nechce) | **pokladnička**: `money` item do kontajnera skladu po potvrdení hostom | žiadna; `journal` nie je; denník `depot.sold` iba nad prahom |

Pokladnička je FU-native (jadro kolónie FU robí presne to isté) a nepotrebuje, aby bol majiteľ online. Peniaze z pokladničky môže vybrať kheAA alebo hráč.

**Vplyv firmy** (`player-power.md` 4.2): predaj skladu do S sa počíta do zdroja `trade` s váhou `depot_trade_weight` 0,5 (vzdialený obchod je menšia prítomnosť ako osobný). **Reputácia:** nemení sa (nie je to osobný obchod). **Výkaz členov** (`trading-company.md` 6): nový stĺpec „sklady“ firmy, nie člena (nevieme, kto tovar vložil).

---

## 5. Kolónie FU: mechanika

### 5.1 Registrácia a súpis (K0)

Kolónia = **holding** s listinou `sb2_colony_charter` (`raids.md` 3). K0 rozšíri meranie listiny (ten istý rytmus: `init`, interakcia, raz za 30 min, nikdy per frame) o súpis:

| Údaj | Ako (iba načítaný svet, server) |
|---|---|
| Deedy | `world.objectQuery(listina, holding_radius, { name = x })` pre `deed_objects` z configu (`colonydeed`, `colonydeedmk2`, `colonydeedmk2tiny`, `fucolonydeed`, `elduukharcolonydeed`, …) |
| Obsadenosť a nájomníci | `world.callScriptedEntity(deed, "isOccupied")`, `"getTenants"` → pre každého `spawn` (npc/monster), `type` (NPC typ), `species` |
| Jadro a MK2 | `objectQuery` s `callScript = "fu_isColonyCore"`, `getTenantsNum()` |
| Šťastie | `objectQuery(jadro, 128, { callScript = "providesHappiness", callScriptResult = true })` a `amountHappiness()` každého; `happiness = 10 + Σ` (ten istý vzorec ako `colonycorefu.lua`) |
| Addony | mená objektov s `providesHappiness` a ich kontajnery (pre profil výroby 5.6) |

Snapshot `{ measured_day, tenants = { [role] = n }, species = { [race] = n }, mk2 = n, core = bool, happiness, addons = [...], deeds_vanilla = n, rent_pools = { merchantGift = 2, … } }` ide hostovi správou `colonySnapshot` (throttle 300 s). Cena: ≤ 40 deedov × 2 volania + 2 dotazy ≈ 0,3–0,6 ms raz za 30 min; ak meranie presiahne 1 ms, rozloží sa na 4 behy po 10 deedoch (vzor `sb2_budget`).

**Roly nájomníkov** (`sb2_colony.config` `roles`): mapa NPC typu na rolu (`merchanttenant` → `merchant`, `villagertenant` → `villager`, `cheftenant` → `chef`, `friendlyguardtenant` a `fuguard*` → `guard`, monštrá → `pet`); neznámy typ = `villager` s warn raz za typ (FU pridá nový typ = funguje s odhadom, nič nepadá). Extension mod pridá typ patchom `add`.

**Veľkosť kolónie** (hysteréza 2 dni):

| Úroveň (`colony.tier.<id>`) | SK | Nájomníci |
|---|---|---|
| 1 `outpost` | Osada | 1–4 |
| 2 `settlement` | Dedina | 5–11 |
| 3 `town` | Mestečko | 12–23 |
| 4 `city` | Mesto | 24+ |

### 5.2 Nájom: meranie a odvod do firmy (K0)

- **Odhad nájmu MK2** (iba zobrazenie, presne podľa FU): `rent_px_day = 10 × mk2 × happiness / 10 × (1800 / 150)`. Karta: „Nájom FU: 10 × 14 nájomníkov × šťastie 26/10 = 364 px každých 150 s ≈ 4 370 px za ekonomický deň (keď je svet načítaný)“. Vanilla deedy: „5 deedov s balíčkami (merchantGift 2×, chefGift 3×) každých 15–30 min“.
- **Odvod nájmu** (voliteľný prepínač na listine, default **vypnutý**, otázka 7): listina raz za 60 s pozrie jadrá v `holding_radius`, `world.containerConsume(jadro, { name = "money", count = n })`, pripočíta do `storage.rent_unreported` a pošle `colonyRent { batch_id, px }` (outbox + dedupe ako 4.5). Host pripíše do `pending_rent`, pri dennom kroku jeden riadok knihy `colony_rent` (`ref = c:<firma>:colony:<id>:day:<d>`).
  - Peniaze sa **presúvajú**, nevznikajú: súčet v ekonomike je rovnaký ako bez modu. FU balance nedotknutý.
  - Ak jadro vyprázdni niekto iný (hráč, kheAA), listina vezme menej; žiadny konflikt.
  - Bez firmy odvod nie je (nemá kam); jadro funguje ako vo FU.
- **Vplyv a moc:** kolónia s odvodom a aspoň 5 nájomníkmi dáva firme `colony_presence` +0,002/deň na stanici v systéme (strop +0,004, ako `mining_presence`) a P kolónie (5.8).
- Nájom sa **nedopočítava** za čas bez hráča nad rámec FU (jadro FU samo dobehne najviac 1 h cez `os.time`). Mod nepridáva „nájom na papieri“ (rovnaké pravidlo ako výroba bez dozoru 25.3: nič bez dôkazu).

### 5.3 Dopyt nájomníkov a spíž (K1)

**Dopyt** (`sb2_colony.config` `demand`, jednotky sledovaných itemov kategórie za ekonomický deň na nájomníka, odhad):

| Rola | food | medicine | refined_metal | advanced_component | fuel |
|---|---|---|---|---|---|
| `villager` | 4 | 0,5 | – | – | – |
| `chef` | 8 | – | – | – | – |
| `merchant` | 2 | – | 1 | 0,3 | – |
| `guard` | 3 | 1,5 | – | – | – |
| `pet` | 2 | – | – | – | – |

Palivo generátorov kolónie sa nepočíta tu, ale mostom F17 (`power-grid-pipes.md` 5.3), aby sa dopyt nezdvojil.

**Spíž `sb2_colony_pantry`** („Spíž kolónie“): kontajner 32 slotov, recept tier 2, iba na holdingu; v štýle FU addonov (zapadá vedľa recyklácie a záhrady).

- Raz za `pantry_step_s` (300 s načítaného času) spotrebuje 1/6 denného dopytu z vlastných slotov: v každej kategórii **najlacnejšie sledované itemy najprv** (podľa `base_FU`), kým nepokryje hodnotu `dopyt_ks × ref_price kategórie` (`commodities.md` 2).
- **Pokrytie** `s_c = spotrebovaná hodnota / požadovaná hodnota` za posledný deň načítaného času, `s = Σ w_c × s_c` (váhy z configu, jedlo 0,6, medicína 0,25, ostatné 0,15).
- **Šťastie pre FU jadro:** spíž implementuje API addonov FU (`providesHappiness() = true`, `amountHappiness()`): `floor(pantry_max_happiness (5) × s)` pri `s ≥ 0,5`, inak **0, nikdy záporné**. Počíta sa iba **jedna** spíž v dosahu (vzor `wellsDrawing == 1` FU addonov: spíž pri `init` a raz za minútu zistí, či je najbližšia k jadru, ostatné vrátia 0 a povedia to v tooltipe).
  - +5 je v pásme addonov FU (záhrada +2, hobby stôl +6, učebňa +10). Kolónia bez spíže má presne nájom FU; so zásobenou spížou o 5/šťastie viac. Hráč nikdy nie je na tom horšie ako bez modu.
- **Dobiehanie:** pri načítaní sveta spíž dobehne zameškané kroky najviac za `pantry_catchup_s` (3 600 s), teda rovnako ako jadro FU (`maxOfflineSeconds`). Dlhšia neprítomnosť sa nedopočítava: nájomníci „nejedli“, ale ani jadro neplatilo.
- **Čitateľnosť:** tooltip a karta kolónie: „jedlo 82 % (spotreba 56/deň, v spíži na 1,4 dňa), medicína 40 % → šťastie +3 (max +5)“.

### 5.4 Dopyt kolónie na trhu (K1 most, K2 vlastný trh)

- **K1 (bez trhu kolónie):** dopyt, ktorý spíž **nepokryla** za deň, sa ako v moste paliva pošle do **najbližšej známej stanice v systéme** holdingu (inak do `neighbour_distance`): `avail(S, c) −= colony_drain × (nepokryté ks / baseline_kategórie)`, strop `colony_drain_max` 0,10 na deň a stanicu, dôvod `reason.colony_demand` „+4 % dopyt kolónie Gamma Base“. Stanica teda zdražie jedlo, ktoré hráč nedodal; konvoje NPC ho začnú voziť (scheduler číta snapshot). Nenačítaný svet kolónie dopyt **negeneruje** (FU tam nič nebeží; konzistentné s mostom paliva).
- **K2 (trh kolónie):** dopyt ide do vlastného trhu kolónie (5.5) namiesto susednej stanice.

### 5.5 Kolónia ako stanica firmy s malým trhom (K2)

Podmienky otvorenia trhu: firma existuje, kolónia úrovne ≥ 2 (5+ nájomníkov), aspoň 1 nájomník roly `merchant` **alebo** terminál `sb2_market` na holdingu, listina nie je „neutrálna osada“, hráč trh otvorí na listine (`colonyMarketOpen`, poplatok `market_open_fee` 5 000 px z `pool`).

| Prvok | Návrh |
|---|---|
| Záznam | `known_stations` dostane položku `station_id = "colony:<holding_id>"`, aditívne polia `kind = "colony"`, `owner = "@co"`, `holding = <id>`; `system_key` a súradnice z holdingu |
| Agent | listina pri `init` nájde alebo spawne stagehand `sb2_station_agent` s unique id kolónie (F16 chráni pred duplicitou, vzor `auto-stations.md`); agent je jediný zapisovateľ market stavu kolónie (world property sveta holdingu) |
| Obchodníci | nájomníci `merchanttenant` (vanilla/FU) dostanú ceny s dôvodmi cez merchant hook (M6/F1) ako NPC obchodníci na stanici; ich sortiment je FU, nemení sa. Bez obchodníka obchod cez terminál (P-B) |
| Veľkosť trhu | `daily_turnover_baseline` × `colony_market_scale` (0,25 / 0,4 / 0,6 / 0,8 podľa úrovne 1–4); menší obrat = cena sa hýbe rýchlejšie, čo je správne pre malý trh |
| Exporty | z profilu výroby (5.6), inak žiadne (kolónia je cieľ) |
| Spotreba | dopyt nájomníkov (5.3), zmenšený o pokrytie spížou: `consumption_c = (1 − s_c) × dopyt_c / baseline_c`, iba dni, keď bol svet načítaný; inak `colony_idle_consumption` 0,02 (kolónia „žije“ na papieri veľmi pomaly, aby trh nezamrzol) |
| Rozpätie cien | `priceFactor` pre `kind = colony` obmedzený na 0,8–1,3 (`colony_price_min/max`), aby predaj vlastnej kolónii pri trvalom nedostatku nebol tlačiareň (otázka 10) |
| NPC konvoje | scheduler smie voliť kolóniu za cieľ s váhou `colony_convoy_weight` 0,5 a za zdroj, ak exportuje; príchod prinesie ponuku (dostupnosť ↑) a **clo** firmy ako na vlastnenej stanici (`player-power.md` 6.1, riadok knihy `tariff_income`) |
| Vplyv FIS | kolónia **nie je** v tabuľke vplyvu (žiadna NPC frakcia ju nemôže prevziať); `sphereOwner` vráti `nil`, `sphereOwnerAny` vráti `@co` |
| Údržba | `colony_upkeep` 20 px × úroveň za deň (riadok v `territory_income`), počíta sa do `admin_mult` ako holding (`player-power.md` 6.3) |
| Príjem | žiadny `base_income` navyše (príjem kolónie je nájom FU a clo; dvojité počítanie odmietnuté) |
| Sklad kolónie | obchodný sklad (4) sa môže prepojiť aj na trh vlastnej kolónie (K3): predaj do vlastnej kolónie = zásobovanie jej trhu výrobou inej základne |

### 5.6 Výroba kolónie (profil exportov)

Addony FU vyrábajú skutočné itemy do svojich kontajnerov. Mod ich **nevyrába znova**. Dve cesty:

1. **Fyzická (D0):** kheAA z addonu do obchodného skladu → predaj. Žiadne nové pravidlo.
2. **Signál (K2):** `sb2_colony.config` `addon_exports` mapuje addon na kategóriu (`c_recyclingcenter` → `crafting_material`, `c_sewagetreatment` → `crafting_material`, `c_blooddonation` → `medicine`, `c_psionicharvester` → `advanced_component`, `c_communitygarden` → `food`; 3+ kuchári → `food`). Kategória sa pridá do `exports` trhu kolónie s produkciou `production × colony_production_scale` (0,5). Je to iba **signál dostupnosti** pre scheduler a cenu (vzor pravidla ťažby 25.1: výroba bez hráča nikdy nevytvára FU itemy).

### 5.7 Frakcie

| Vstup (`player-power.md` 8.2 krivda, nové kľúče) | Delta (odhad) |
|---|---|
| `colony_in_sphere`: registrovaná kolónia s odvodom alebo trhom vo sfére F | +0,002/deň (trh +0,004), strop kolónií +0,02/deň; neutrálna osada 0 |
| `colony_kinship`: ≥ 25 % nájomníkov je rasy domovskej pre F (`home_race` frakcie) | −0,002/deň krivdy F a `trade_presence` F na trhu kolónie × 1,2 („Apexovia sa v Gamma Base cítia ako doma“) |
| clo na konvoje F v kolónii | ako 6.1 (+0,01 / +0,02) |
| koncesia: firma platí F 5 % z cla a nájmu kolónie v jeho sfére | krivda z kolónie 0, F external vplyv +0,001/deň na najbližšej stanici (vzor 25.8) |

Reakcie (bez nových pravidiel, iba nové ciele existujúcich): C6/C2 môže vybrať trh kolónie za cieľ blokády (kolónia: +30 % ceny, NPC konvoje nechodia, clo 0; **nájom FU sa nemení**); C8 clo zasiahne predaje skladov firmy na staniciach F (4.3 `own_mult`); nájazdy zostávajú podľa `raids.md` a trh zvýši `value(H)` o `0,1 × úroveň` (strop +0,3).

### 5.8 Moc firmy

`P_colony = úroveň − 1` za kolóniu s trhom (0 bez trhu), spolu strop `colony_p_cap` 4 (vedľa `mining_p_cap` 10). Kolónie teda firmu posunú najviac o jednu úroveň mocnosti; kvadranty a stanice ostávajú hlavnou cestou (`player-power.md` 7.3).

---

## 6. Pravidlá FU kompatibility

1. **Žiadny patch na FU kolónie ani kheAA.** Čítame verejné funkcie (`isOccupied`, `getTenants`, `getTenantsNum`, `providesHappiness`, `amountHappiness`) cez `world.callScriptedEntity`; keď FU funkciu premenuje, meranie vráti `nil` → warn raz, údaj „neznámy“, nič nepadá (P2).
2. **Nájom FU sa nemení.** Odvod presúva existujúce pixely; spíž pridá 0…+5 šťastia cez API FU a nikdy neuberie. Vypnutie modu (spíž zmizne) vráti kolóniu presne do stavu FU.
3. **Žiadne nové itemy bez protihodnoty.** Sklad vydáva itemy iba za zaplatenú objednávku (D1) a pixely iba za spotrebované itemy; výroba kolónie bez hráča je iba signál.
4. **Ceny FU sa iba násobia** indexom v hraniciach `sb2_supply` (`m4-decision-options.md` 3); `base_FU` z `root.itemConfig`.
5. **Sklad aj spíž sú obyčajné kontajnery** pre FU (kheAA, smartboxy, terminál kheAA ich vidia). Nepridávame `kheAA_*` parametre, kým sonda D-P1 neukáže, že treba (vzor M-P1).
6. **Zoznamy objektov FU v JSON** (`deed_objects`, `roles`, `addon_exports`, `core_objects`); po update FU ich kontroluje `tools/gen_commodities.py --check`-podobná kontrola (nový prepínač `--colony`, otázka 12).

---

## 7. Dátový model

Všetko so `schema_version`, migrácie cez `sb2_migrations` so zálohou `<kľúč>_bak_v<N>` overenou spätným čítaním; chyba schémy = **fail-closed iba pre daný systém** (sklady prestanú spotrebúvať, „Sklad je po chybe vypnutý“; kolónie iba zobrazujú), zvyšok modu beží.

### 7.1 Config `mod/configs/sb2_depot.config` (schema 1)

```json
{
  "schema_version": 1,
  "enabled": true,
  "object": { "script_delta": 600, "scan_interval_s": 60, "send_interval_s": 60, "send_min_px": 500,
              "quote_ttl_s": 120, "max_retries": 20, "max_param_bytes": 2048, "allowed_worlds": ["holding", "playerstation"] },
  "limits": { "max_depots": 4, "extra_per_power_tier_from": "concern", "depot_px_cap_day": 2500,
              "quota_mult": 0.5, "order_quota_mult": 0.25, "over_quota_pct": 0.5, "min_index_steps": [0.6, 0.7, 0.8, 0.9, 1.0, 1.1, 1.2, 1.3, 1.5],
              "default_min_index": 0.9 },
  "price": { "sell_factor_ref": 0.2, "buy_factor_ref": 1.0, "fee": 0.10, "transport_per_unit": 0.02, "a_min": -0.2, "a_max": 0.5,
             "own_mult": 1.05, "hostile_tariff_mult": 0.90, "host_tolerance": 0.05, "buy_min_availability": 0.5 },
  "link": { "phase_a_max_distance": 2, "use_route_distance": true, "days_per_units": 4 },
  "market": { "supply_per_1000px": 0.01, "supply_cap": 0.15, "expires_days": 2 },
  "influence": { "depot_trade_weight": 0.5 },
  "risk": { "enabled": false, "risk_min_px": 2000, "lost_refund_pct": 0.5 },
  "state": { "batch_ring": 64, "days_kept": 14, "shipments_max": 64, "state_max_bytes": 32768 }
}
```

Validácia: invariant 4.3, `fee ∈ [0, 0,5)`, `quota_mult > 0`, `sell_factor_ref` a `buy_factor_ref` rovnaké ako `sb2_chains_rules.config` `anti_exploit` (jedna referencia, pri nezhode chyba s oboma cestami).

### 7.2 Universe stav `sb2_depot_state` (schema 1, samostatný kľúč)

```json
{
  "schema_version": 1,
  "next_seq": 4,
  "depots": {
    "dp_1": { "world": "CelestialWorld:…:4", "holding": "CelestialWorld_120_455_7_4", "uid": "sb2depot-…",
              "owner": "company", "account": "pool", "placed_by": "9f3c…", "station": "fenrir_hub",
              "mode": "sell", "min_index": 0.9, "item_rules": { "uraniumrod": { "reserve": 200 } },
              "status": "active", "suspended_reason": null, "registered_day": 150 }
  },
  "quota_used": { "151": { "fenrir_hub": { "titaniumbar": 50, "copperore": 88 } } },
  "pending_px": { "dp_1": 1240 },
  "batches_seen": ["dp_1:b_0041", "dp_1:b_0042"],
  "shipments": [ { "id": "sh_7", "depot": "dp_2", "item": "titaniumore", "n": 120, "paid_px": 3300,
                   "depart_day": 151, "arrive_day": 152, "status": "in_transit" } ],
  "days": [ { "d": 151, "dp_1": { "px": 1240, "lines": [["titaniumbar", 50, 1950]], "held": { "copperore": "min_index" } } } ],
  "migration_history": []
}
```

`quota_used` drží iba dnešný a včerajší deň. Orezávanie pri `state_max_bytes`: najstaršie `days`, potom `batches_seen` (nikdy pod 32), **nikdy** `depots`, `pending_px` ani `shipments`.

### 7.3 Config `mod/configs/sb2_colony.config` (schema 1)

```json
{
  "schema_version": 1,
  "enabled": true,
  "deed_objects": ["colonydeed", "colonydeedmk2", "colonydeedmk2tiny", "fucolonydeed", "elduukharcolonydeed"],
  "core_objects": ["colonycore"],
  "fu_rent": { "period_s": 150, "per_tenant": 10, "base_happiness": 10 },
  "tiers": [ { "id": "outpost", "min": 1 }, { "id": "settlement", "min": 5 }, { "id": "town", "min": 12 }, { "id": "city", "min": 24 } ],
  "roles": { "merchanttenant": "merchant", "villagertenant": "villager", "cheftenant": "chef",
             "friendlyguardtenant": "guard", "@monster": "pet", "@default": "villager" },
  "demand": { "villager": { "food": 4, "medicine": 0.5 }, "chef": { "food": 8 },
              "merchant": { "food": 2, "refined_metal": 1, "advanced_component": 0.3 },
              "guard": { "food": 3, "medicine": 1.5 }, "pet": { "food": 2 } },
  "pantry": { "step_s": 300, "catchup_s": 3600, "max_happiness": 5, "min_coverage": 0.5,
              "weights": { "food": 0.6, "medicine": 0.25, "@other": 0.15 } },
  "rent_transfer": { "default_on": false, "interval_s": 60 },
  "bridge": { "drain": 0.15, "drain_max": 0.10 },
  "market": { "min_tier": 2, "open_fee": 5000, "scale": [0.25, 0.4, 0.6, 0.8], "price_min": 0.8, "price_max": 1.3,
              "idle_consumption": 0.02, "convoy_weight": 0.5, "production_scale": 0.5, "upkeep_per_tier": 20 },
  "addon_exports": { "c_recyclingcenter": "crafting_material", "c_sewagetreatment": "crafting_material",
                     "c_blooddonation": "medicine", "c_psionicharvester": "advanced_component", "c_communitygarden": "food" },
  "chef_food_export_min": 3,
  "influence": { "presence": 0.002, "presence_cap": 0.004, "presence_min_tenants": 5 },
  "grievance": { "in_sphere": 0.002, "in_sphere_market": 0.004, "cap": 0.02, "kinship_share": 0.25, "kinship": -0.002,
                 "kinship_presence_mult": 1.2, "concession_pct": 0.05 },
  "power": { "p_cap": 4 },
  "snapshot": { "interval_s": 1800, "throttle_s": 300, "stale_days": 5, "max_deeds_per_step": 10 }
}
```

### 7.4 Universe stav `sb2_colony_state` (schema 1)

```json
{
  "schema_version": 1,
  "colonies": {
    "CelestialWorld_120_455_7_4": {
      "name": "Gamma Base", "tier": 2, "tier_pending": null,
      "snapshot": { "measured_day": 150, "tenants": { "villager": 6, "merchant": 1, "guard": 2 },
                    "species": { "apex": 4, "human": 5 }, "mk2": 9, "core": true, "happiness": 26,
                    "addons": ["c_recyclingcenter", "c_hobbytable"], "deeds_vanilla": 0, "rent_pools": {} },
      "pantry": { "day": 150, "coverage": { "food": 0.82, "medicine": 0.4 }, "happiness": 3 },
      "rent_transfer": true, "pending_rent": 2180, "rent_batches_seen": ["r_0019"],
      "market": { "open": true, "station_id": "colony:CelestialWorld_120_455_7_4", "opened_day": 148 },
      "concession": null
    }
  },
  "days": [ { "d": 150, "h": { "CelestialWorld_120_455_7_4": { "rent": 2180, "uncovered": { "food": 12 } } } } ],
  "migration_history": []
}
```

Kolónia je kľúčovaná `holding_id` z `sb2_raid_state`; zmiznutie holdingu (zničená listina) = `status = "unregistered"` s udalosťou, záznam sa nemaže 30 dní (návrat listiny ho obnoví).

### 7.5 World storage objektov

| Objekt | `storage` |
|---|---|
| `sb2_trade_depot` | `depot_id`, `batch` (otvorená dávka), `outbox[batch_id]`, `paid_batch` (ring 16), `quote { seq, day, items = { [item] = { px, remaining, reasons } } }`, `pull_outbox` |
| `sb2_colony_charter` (rozšírenie) | `rent_unreported`, `rent_outbox`, `snapshot_cursor` (rozložené meranie) |
| `sb2_colony_pantry` | `last_step_clock`, `consumed_day { [cat] = hodnota }`, `primary` (bool) |

### 7.6 Aditívne polia (bez bumpu schém)

| Kde | Pole | Účel |
|---|---|---|
| `known_stations[*]` | `kind` (`"station"` default / `"colony"`), `owner`, `holding`, `remote_stock[c]` | trh kolónie, posun dostupnosti zo skladov |
| hook-inbox eventy | typy `depot_supply`, `depot_demand`, `colony_demand` (`owner`, `depot`/`holding`) | cena stanice s dôvodom |
| `sb2_power_state.stance[F].inputs` | `colony_in_sphere`, `colony_kinship` | krivda 5.7 |
| `sb2_company_state` kniha | typy `depot_sale` (+), `depot_buy` (−), `depot_refund` (+), `colony_rent` (+), `colony_market_fee` (−) | 4.8, 5.2, 5.5 |
| `sb2_company_state.journal` | `depot_linked`, `depot_mode`, `colony_rent_on/off`, `colony_market_opened` | kto čo nastavil |
| `sb2_raid_state.holdings[*]` | `colony = true` | väzba holding ↔ kolónia |

### 7.7 Správy (protokol `v = 1`)

| Správa | Kto → kto | Odpoveď |
|---|---|---|
| `sb2.universe.depotRegister { v, op_id, world, holding, uid, placed_by }` | sklad → host | `{ ok, depot_id }` / `reason = no_holding|cap|not_member|no_host` |
| `depotConfigure { v, op_id, depot_id, station?, mode?, min_index?, item_rules?, account? }` | pane → host | `{ ok, preview }` / `reason = too_far|war|unknown_station` |
| `depotQuote { depot_id }` | sklad/pane → host | `{ ok, seq, day, items, held_reasons }` |
| `depotSale { v, depot_id, batch_id, lines, quote_seq }` | sklad → host | `{ ok, batch_id, px, lines, price_adjusted?, over_quota?, quote }` (dedupe) |
| `depotOrder { v, op_id, depot_id, item, n, repeat }`, `depotCancel` | pane → host | `{ ok, shipment, px }` / `reason = not_exported|shortage|quota|insufficient` |
| `depotPull { depot_id }`, `depotPullAck { depot_id, shipment_ids }` | sklad → host | `{ ok, lines }` |
| `sb2.universe.colonySnapshot { v, holding, snapshot }` | listina → host | `{ ok, tier }` (throttle) |
| `colonyRent { v, holding, batch_id, px }` | listina → host | `{ ok }` (dedupe) |
| `colonySetting { v, op_id, holding, rent_transfer?, concession? }`, `colonyMarketOpen { v, op_id, holding }` | pane → host | `{ ok, preview }` / `reason = no_company|tier|no_merchant|neutral|insufficient` |
| `colonyStatus {}` | pane → host | `{ ok, colonies, days }` |

Autor operácie zo spojenia (F41), nie z payloadu. Správy zo sveta (sklad, listina, spíž) nemajú autora; host overí, že svet je registrovaný holding.

### 7.8 Poradie v dennom kroku

Hook `depot_colony` po kroku mocnosti (`ctx.power.afterFaction`), jedna nedeliteľná jednotka cez `sb2_budget.pcall`:

1. zásielky: `arrive_day = d` → `ready`; riziko (D2) cez `sb2_convoy_risk`;
2. `pending_px` skladov → riadky `depot_sale` do `company_host:batch` (jeden na sklad);
3. `pending_rent` kolónií → riadky `colony_rent`;
4. kolónie: úroveň (hysteréza), nepokrytý dopyt → most (K1) alebo spotreba trhu kolónie (K2), exporty, údržba trhu do `territory_income`;
5. eventy `depot_supply` / `depot_demand` / `colony_demand` do hook-inboxov (súčty dňa);
6. vstupy vplyvu (`trade` so váhou, `colony_presence`) do external reportu mocnosti na ďalší deň, krivdy 5.7 do stance;
7. orezanie `quota_used`, `days`.

`company_host:commit()` ide v samostatnej jednotke rezu ako doteraz (`trading-company.md` 5.6). Bez firmy kroky 2–3 preskočí (pokladnička platí hneď).

---

## 8. Výkon

| Časť | Frekvencia | Odhad | Lazy pravidlo |
|---|---|---|---|
| Skript skladu | 10 s, práca iba po `containerCallback` alebo 60 s | ≤ 24 slotov × (lookup cenovky + consume) ≈ 0,05–0,15 ms | bez cenovky nepredáva; bez zmeny obsahu nič |
| Odoslanie dávky | ≥ 60 s alebo ≥ 500 px | 1 správa | zlučovanie, nie správa na item |
| Host `depotSale` | pri dávke | ≤ 24 riadkov × index (O(1) zo snapshotu dostupnosti) ≈ 0,1–0,3 ms | index sa počíta z cache dňa, nie z FIS |
| Listina: súpis | 30 min / interakcia | 0,3–0,6 ms; nad 1 ms rozložené po 10 deedoch | iba načítaný svet |
| Listina: odvod nájmu | 60 s | 1 dotaz + consume ≈ 0,05 ms | iba pri zapnutom odvode |
| Spíž | 300 s | ≤ 32 slotov ≈ 0,05 ms; dobiehanie najviac 12 krokov pri načítaní (≈ 0,5 ms jednorazovo) | – |
| Denný hook | raz za deň | O(sklady ≤ 8 + kolónie ≤ 8 + zásielky ≤ 64) ≈ 0,2–0,5 ms + knižné riadky v `batch` (bez `deepCopy`) | v rámci rezu 4 ms ako jedna jednotka |
| Stav | – | `sb2_depot_state` ≤ 32 KiB, `sb2_colony_state` ≤ 16 KiB | stropy a orezanie 7.2 |

Meranie: bench `tools/bench_lua.py --suite host` doplní scenár „8 skladov, 8 kolónií, 60 dávok za deň“; cieľ p99 hooku < 1 ms, správy `depotSale` < 0,5 ms. Skript objektu meria F18 (`/sb2 perf`).

---

## 9. Engine (fork)

Pre D0–K2 **netreba nový riadok.** Používame existujúce: F12 (`universe.sendOwnUniverseMessage` zo sveta), F27 iba ak promise nevráti výsledok, F16 (duplicitné unique id agenta kolónie), F1/M6 (ceny obchodníka nájomníka), F4 (zrkadlo `dp`/`col` pre klientov), F17 (most paliva), F34 (veľkosť mod storage), F41 (autor operácie), F42 (uloženie hráča pri platbe objednávky bez firmy).

Kandidát iba po meraní (nezapisovať do `engine-fork.md`, kým bench neukáže potrebu):

| # | Zmena | Kedy by pomohla |
|---|---|---|
| F72 (kandidát) | `world.containerRevision(entityId)`: celé číslo, ktoré sa zvýši pri každej zmene obsahu kontajnera; lacná kontrola „zmenilo sa niečo“ aj pre cudzie kontajnery (jadro FU, addony) bez `containerItems` | ak by meranie ukázalo, že odvod nájmu alebo súpis addonov stojí > 0,2 ms pri veľkých kolóniách; dnes `containerCallback` pokrýva vlastné kontajnery |

Ak by v budúcnosti prišiel F6 (natívna simulácia galaxie), index 4.3 sa spočíta v C++ tým istým vzorcom; Lua modul `sb2_depot_rules` ostane oracle.

---

## 10. i18n

Všetky texty cez `sb2_i18n.t`, kľúče vo všetkých troch balíkoch (`en`, `sk`, `cs`); test to kontroluje. Nové skupiny:

- `depot.*`: názov a popis objektu, režimy, stavy displeja (`depot.status.selling|held_min|held_quota|held_cap|no_link|no_host|error`), pane (záložky Predaj / Objednávky / Dnes), chyby (`depot.err.too_far|war|cap|no_holding|not_exported|shortage|insufficient`).
- `reason.depot_index`, `reason.depot_fee`, `reason.depot_transport`, `reason.depot_supply`, `reason.depot_demand`, `reason.colony_demand`.
- `colony.*`: úrovne (`colony.tier.outpost…city`), roly, karta (nájom, šťastie, pokrytie, trh), prepínače, spíž (tooltip primárna/vedľajšia), chyby (`colony.err.no_company|tier|no_merchant|neutral`).
- Denník (`sb2_event_types.config`, blok `// depot` a `// colony`): `depot.linked` (1), `depot.suspended` (2, príčina vojna), `depot.shipment_lost` (2, D2), `colony.registered` (1), `colony.tier_changed` (2), `colony.shortage` (2, nepokryté jedlo < 0,35 dva dni, príčina blokáda/ nedostatok na stanici), `colony.supplied` (1), `colony.market_opened` (2), `colony.blockaded` (3, príčina C6).
- Meno kolónie je vstup hráča (UTF-8, orez `truncateUtf8` 32), nie kľúč.
- Názvy objektov v `translations/sb2_cs.json` ako pri pulte.

---

## 11. Co-op

| Otázka | Pravidlo |
|---|---|
| Zdroj pravdy | universe host (index, kvóty, peniaze, kolónie); svet skladu iba spotrebúva itemy |
| Kto môže položiť, prepojiť a nastaviť sklad | ktorýkoľvek člen firmy; zmena ide do `journal` („Beta prepojil sklad Kepler IV na Ares Dock, predtým Fenrir Hub“). Bez firmy iba ten, kto ho položil (`placed_by`); ostatní vidia iba čítanie |
| Kto vkladá tovar | ktokoľvek s prístupom ku kontajneru (ako každá truhla vo FU); predaj sa nepripisuje hráčovi, iba skladu |
| Politika (odvod nájmu, koncesia, otvorenie trhu) | člen s dvojitým potvrdením podľa `politics_by` (`player-power.md` 15) |
| Hosť | čítanie |
| Súbeh | dve dávky z dvoch skladov do tej istej stanice: host ich spracuje sekvenčne, druhá dostane zvyšok kvóty |
| Offline | sklad beží, iba keď je jeho svet načítaný (ktorýkoľvek hráč na ňom, alebo host); peniaze firmy sa pripíšu pri dennom kroku, aj keď je majiteľ offline |
| SP | sklad s pokladničkou, kolónia bez odvodu a bez trhu (trh K2 potrebuje firmu, otázka 9) |
| Zrkadlo F4 | kľúče `dp/<id>` (`{ s, st, m, px_d }`) a `col/<id>` (`{ t, h, cov, mk }`), zmeny v dennej delte |

---

## 12. Edge cases (no silent failures)

| Prípad | Správanie | Trieda |
|---|---|---|
| Sklad mimo holdingu / nad stropom / bez hosta | obyčajný kontajner, displej a E povie dôvod, nič nespotrebuje | – |
| Prepojená stanica zmizla (reset sveta, strop staníc) | sklad `suspended` (`station_gone`), nič nespotrebuje, pane ponúkne novú stanicu | – |
| Vojna s frakciou prepojenej stanice | `suspended` (`war`), udalosť `depot.suspended` | – |
| Cenovka vypršala (host nedostupný) | sklad nespotrebúva, displej žltý „čaká na cenu“ | – |
| Host zmenil cenu medzi cenovkou a dávkou o > 5 % | platí hostova cena, odpoveď `price_adjusted`, pane to ukáže v Dnes | – |
| Dávka nad kvótou (dva sklady naraz) | prijme sa za `over_quota_pct` 50 %, warn; itemy sa už nevrátia (nie sú vo svete) | P3 |
| Pád klienta/servera po spotrebe pred uložením sveta | svet sa vráti spolu s itemami aj `storage.batch` (jedna entita) | – |
| Odpoveď hosta prišla dvakrát (pokladnička) | `paid_batch` ring zabráni dvojitej výplate | – |
| Pokladnička: kontajner plný pri výplate | peniaze ostanú ako `unpaid_px` v `storage`, vyplatia sa pri ďalšom behu s miestom; displej „plný: vyber peniaze“ | – |
| Item s parametrami > 2 KiB (FU zbrane s augmentmi) | nepredá sa, ostane („príliš zložitý item“) | – |
| Nesledovaný item (kameň, nábytok) | ostane, zoznam v pane „nepredávané: 3 druhy“; kheAA filter je na hráčovi | – |
| FU update premenuje deed, jadro alebo addon | neznámy objekt = warn raz, údaj „neznámy“, kolónia ďalej funguje s tým, čo vie | P2 |
| FU zmení `productionTime` alebo vzorec jadra | odhad nájmu v UI by nesedel: kontrola pri načítaní porovná `colonycore.object` `productionTime` s configom a pri nezhode ukáže „odhad nájmu nepresný (FU zmenilo jadro)“ | P3 |
| Dve spíže v jednej kolónii | šťastie dáva iba primárna; ostatné tooltip „vedľajšia spíž (šťastie 0)“, spotrebúvajú ďalej (zásoba) | – |
| Kolónia bez jadra (iba vanilla deedy) | spíž spotrebúva a počíta pokrytie (pre trh a most), ale šťastie nemá komu dať: tooltip „bez jadra kolónie šťastie nič nemení“ | – |
| Jadro vyprázdni kheAA skôr ako listina | listina odvedie menej; žiadna chyba | – |
| Listina zničená | kolónia `unregistered`, trh zatvorený (`known_stations` položka `closed`, inbox sa nezahadzuje 30 dní), odvod stojí, udalosť | – |
| Trh kolónie: agent nájde duplicitné unique id | F16: druhý držiteľ bez indexu, warn; listina nespawne ďalšieho | – |
| Nájomník kolónie zomrie v nájazde | FU ho respawne (`raids.md` 7.2); súpis berie deedy, nie živé NPC | – |
| `sb2_depot_state` alebo `sb2_colony_state` poškodený | fail-closed pre daný systém, jasná správa s kľúčom; objekty ostanú obyčajné kontajnery | P1 |
| Mod odinštalovaný so skladom alebo spížou vo svete | F56 drží neznámy objekt v sektore aj s obsahom a vráti ho po reinštalácii; `KNOWN_ISSUES.md` aj tak odporučí vyprázdniť | P2 |

---

## 13. Fázy (najmenšia hrateľná najprv)

| Fáza | Rozsah | Verzia | Závislosti |
|---|---|---|---|
| **D0 „Predaj“** (najmenšia hrateľná) | objekt skladu, režimy `view`/`sell`, prepojenie v tom istom systéme a do 2 jednotiek, index s dôvodmi, kvóta, minimálna cena, rezerva, denný strop, pokladnička aj firma (`depot_sale`), posun dostupnosti + `depot_supply`, pane, denník `depot.linked`, zrkadlo | v0.5 (bez firmy) / v1.0 (s firmou) | universe host, `sb2_supply`, holding/listina (raids A, **iba registračná časť**), voliteľne firma C1 |
| **K0 „Súpis“** | súpis nájomníkov v listine, úroveň kolónie, odhad nájmu FU, karta v termináli (záložka Firma → Kolónie / bez firmy v karte listiny), odvod nájmu do pokladnice, `colony_presence` | v1.0 | raids A (listina), firma C1 pre odvod |
| **K1 „Spíž“** (= 13 Colony Demand fáza 1) | spíž, dopyt podľa rolí, šťastie 0…+5 cez API FU, most nepokrytého dopytu na najbližšiu stanicu, `colony.shortage` | v1.0 | K0 |
| **D1 „Objednávky“** | nákup vstupov, zásielky s dňami cesty, `depotPull`, prepojenie do `max_route_distance` s dopravou | v1.0 | D0 |
| **K2 „Trh kolónie“** (= 03 Player Trade Post) | kolónia ako stanica `kind = colony`, agent, ceny u nájomníkov-obchodníkov, exporty z addonov, konvoje a clo, údržba, P kolónie, krivda a kinship, koncesia, ciele C6/C2 | v1.0+ | K1, mocnosť P1 (clo, krivda), merchant hook M6/F1 |
| **D2 „Riziko“** | zásielky ako konvoj firmy v `sb2_convoy_risk`, eskorta flotily ich chráni, strata s dôvodom | v1.0+ | D1, flotila P2 |
| **K3 „Zásobovanie“** | sklad prepojený na trh vlastnej kolónie, stále objednávky medzi kolóniami (most k „obchodným trasám vlastnými loďami“, roadmap 111) | v2.0 | K2, D1 |

Ak by sa ukázalo, že K2 je príliš drahé, **D0 + K0 + K1 samy dávajú hodnotu**: automatizácia má odbyt, nájom a nájomníci sú vo firme a v cenách.

---

## 14. Test plan

### 14.1 Unit testy (`python3 tools/run_lua_tests.py`, Lua 5.1/5.3/5.4)

Čisté moduly `sb2_depot_rules` (index, cenovka, kvóta, limity, invariant), `sb2_depot_state` (schéma, migrácie, orezanie), `sb2_colony_rules` (roly, úroveň s hysterézou, odhad nájmu = vzorec FU, pokrytie a šťastie spíže, most, krivda), `sb2_colony_state`.

1. Index: dostupnosť 0,5 → `priceFactor` podľa `sb2_supply`; blokáda +30 %; clo C8 0,90; vlastná stanica 1,05; riadky dôvodu v správnom poradí s parametrami.
2. Invariant 4.3: default prejde; config s `fee = 0` a `buy_factor_ref = 0,3` zlyhá s chybou, ktorá menuje oba súbory.
3. Kvóta je spoločná pre dva sklady aj ťažobnú licenciu do tej istej stanice; nad kvótou `over_quota` za 50 %.
4. Minimálna cena a rezerva: item pod limitom sa nespotrebuje; rezerva 200 ostane.
5. Dedupe `batch_id` (dvakrát tá istá dávka = jedna platba), `paid_batch` v pokladničke.
6. Posun dostupnosti: dávka s podielom > 5 sa oreže, nikdy nevznikne `extreme_glut`; súčet s hráčskymi obchodmi ≤ 0,6.
7. Denný hook: dva sklady → dva riadky `depot_sale` v jednom `batch`; bez firmy žiadny riadok; po reštarte pred `commit` sa riadky zaúčtujú znova bez zdvojenia (`ref`).
8. Kolónia: 14 MK2 nájomníkov, šťastie 26 → odhad 364 px / 150 s a 4 368 px/deň; úroveň 3; hysteréza pri 11/12.
9. Spíž: najlacnejšie najprv; pokrytie 0,82/0,4 → šťastie 3; pokrytie 0,4 → 0; nikdy záporné; iba primárna spíž dáva šťastie; dobiehanie najviac 3 600 s.
10. Most: nepokrytý dopyt odčerpá dostupnosť najbližšej stanice, strop 0,10/deň; nenačítaný deň nič.
11. Krivda: kolónia vo sfére +0,002, s trhom +0,004, kinship −0,002, koncesia 0, neutrálna osada 0.
12. Migrácie: schema 1 → budúca 2 so zálohou a spätným čítaním (kostra od dňa 1).
13. Bench: 8 skladov + 8 kolónií + 60 dávok, hook p99 < 1 ms.

### 14.2 In-game test (fork build v `C:\Users\rasti\sb2_engine`, **hra pred inštaláciou vypnutá**)

1. **D0:** na holdingu v systéme stanice polož sklad, prepoj ho v pane, vlož ručne 100 ks medenej rudy. Do 60 s: displej zelený, ruda zmizne po kvóte, pane ukáže index s dôvodom a px. Log `[SB2_DEPOT] sale dp_1 b_0001 copperore 100 -> 340 px`. Stanica: pri ďalšej návšteve u obchodníka riadok „−x % dodávky zo skladu“.
2. Kvóta a limit: vlož 500 ks; predá sa kvóta, zvyšok ostane s „kvóta dnes“; nastav limit 1,5 → nič sa nepredá s „drží: index … < 1,5“. Admin „Další den“ → kvóta sa obnoví.
3. kheAA: napoj kameňolom FU cez `kheAA_containerLink` na sklad; ruda tečie a predáva sa bez zásahu (sonda D-P1).
4. Pokladnička (bez firmy): po predaji sa v kontajneri objavia pixely; reštart hry (vypnúť, zapnúť) počas čakajúcej dávky → žiadna dvojitá výplata, žiadna strata.
5. Firma: po dennom kroku jeden riadok knihy „Predaj skladu Kepler IV“ s rozpisom.
6. **K0:** kolónia s jadrom FU a 5 MK2 deedmi, listina: karta ukáže nájomníkov, šťastie a odhad nájmu, ktorý sedí s pixelmi v jadre za 10 min (± 1 perióda). Zapni odvod: pixely miznú z jadra a po dni sú v knihe `colony_rent`.
7. **K1:** polož spíž, vlož jedlo a medicínu. Tooltip jadra FU ukáže šťastie +3…+5 (FU číslo „Total Happiness“); vyber jedlo → po kroku šťastie klesne na 0, nikdy pod hodnotu bez spíže. Druhá spíž → „vedľajšia“.
8. Most: kolónia bez jedla v spíži, najbližšia stanica: po dni riadok „+x % dopyt kolónie Gamma Base“.
9. Odinštalovanie (iba testovací svet): sklad so zásobou zostane po reinštalácii aj s obsahom (F56).
10. Výkon: `/sb2 perf` počas behu skladu a spíže, p99 skriptu < 0,2 ms.

Výsledky z logu: `python3 tools/local_dev.py results`.

### 14.3 Sondy pred D0/K0

| # | Predpoklad | Ak neplatí |
|---|---|---|
| D-P1 | kheAA plní náš kontajner (= M-P1) | parametre `kheAA_inDataNode` iba na našom objekte |
| D-P2 | `world.containerConsume(entity.id(), { name, count, parameters })` zo skriptu kontajnera vráti úspech a itemy zmiznú (= M-P2) | spotreba cez `containerTakeNumItemsAt` po slotoch |
| K-P1 | `world.callScriptedEntity(deed, "getTenants")` funguje zo skriptu listiny na tom istom svete (vzor `raids.md` P4) | súpis iba z počtu obsadených deedov (`isOccupied`), roly `@default` |
| K-P2 | jadro FU započíta `amountHappiness()` nášho objektu (sčítava každý objekt s `providesHappiness` v `wellRange`) | spíž bez šťastia (iba dopyt a trh); odhad nájmu bez nej |
| K-P3 | `world.containerConsume(jadro, money)` z cudzieho objektu (listina) funguje | odvod nájmu tlačidlom v karte listiny (hráč prítomný, pane vyberie z jadra) |

---

## 15. Otvorené otázky pre autora (s navrhnutou odpoveďou)

| # | Otázka | Návrh |
|---|---|---|
| 1 | Cena skladu: burzový index z universe (funguje pre nenačítanú stanicu, bez dnešného tlaku a šumu), alebo presná cena obchodníka (vyžaduje načítanú stanicu)? | **index** s poslednou známou cenou obchodníka vedľa; presnú cenu by dal až F6 |
| 2 | Predávať aj nesledované itemy (za `base_FU × 0,2` bez vplyvu na trh)? | **nie** v D0; inak by sklad bol automatický predaj všetkého FU bez trhu, čo je mimo pillaru. Prípadne neskôr s vlastnou nízkou kvótou |
| 3 | Sklad na lodi hráča (BYOS automatizácia je častá)? | **nie v D0–D1**; od D2 s prepojením iba v systéme, kde loď práve je (poloha od klienta, trust-based), a kvótou × 0,5 |
| 4 | Kam default peniaze: `pool` alebo podúčet toho, kto sklad položil? | **`pool`** (spoločná výroba skupiny); podúčet ako voľba |
| 5 | Poplatok 10 % a doprava 2 %/jednotka vzdialenosti? | áno ako štart; kalibrovať proti osobnému predaju (sklad musí byť vždy horší kanál) |
| 6 | Kvóta 0,5 × baseline na stanicu a item a deň, strop 2 500 px/deň na sklad, 4 sklady (+1 za úroveň od Koncernu)? | áno ako štart; sonda výnosu po D0 (30 min s titánovou hutou a farmou) a úprava v configu |
| 7 | Odvod nájmu do pokladnice default zapnutý alebo vypnutý? | **vypnutý**; hráč FU je zvyknutý vyberať jadro sám, prepínač na listine |
| 8 | Vanilla deedy (nájom = balíček itemov): ignorovať, alebo predávať obsah balíčka cez sklad? | **ignorovať** v nájme; ak ich kheAA prinesie do skladu, predajú sa sledované itemy ako každý iný tovar |
| 9 | Trh kolónie (K2) je skorá verzia „vlastnej stanice“, ktorá je v roadmape v2.0. Povoliť ju vo v1.0+ s malým obratom (0,25–0,8 × baseline) a iba s nájomníkmi FU ako obchodníkmi? | **áno**, s podmienkou firmy a úrovne ≥ 2; vlastné NPC obchodníci a stavba stanice ostávajú v2.0 |
| 10 | Predaj vlastnej kolónii pri trvalom nedostatku (je to peňažný kanál z NPC obchodníka-nájomníka): stačí zúžené rozpätie 0,8–1,3? | áno; ak playtest ukáže zneužitie, obchod s vlastnou kolóniou nepočíta `player_pressure` a dá osobný riadok „vlastná kolónia: −20 %“ |
| 11 | Spíž: +5 šťastia maximum (pásmo addonov FU), nikdy záporné? | **áno**; záporné by znamenalo, že mod zhorší FU kolóniu, čo porušuje „nemeníme FU balance“ |
| 12 | Kontrola zoznamov objektov FU (deedy, jadro, addony) po update FU: nový prepínač v `tools/gen_commodities.py` alebo samostatný nástroj? | samostatný `tools/check_fu_objects.py` (číta `sb2_colony.config`, `sb2_mining_machines.config`, `sb2_raids.config`), aby sa zoznamy nerozišli |
| 13 | Zlúčiť `sb2_mining_claim` a `sb2_trade_depot` do jedného objektu s režimom `mining`? | **nie**, iba spoločné jadro `sb2_depot_core` (spotreba, dávky, outbox); pravidlá ťažby (kapacita strojov, výroba bez dozoru, P) sú iné a vlastný objekt ich robí čitateľnými. Spoločná je kvóta stanice |
| 14 | Kolónia bez firmy v SP: má mať K1 spíž a most? | **áno** (dopyt a šťastie nepotrebujú firmu); odvod a trh firmu potrebujú |
| 15 | Má odvedený nájom zvyšovať vplyv firmy ako `trade`? | **nie**, iba prítomnosť (`colony_presence`); nájom je príjem, nie obchod na stanici |

---

## Status

- **Verzia**: v0.1 návrh (2027-01-02)
- **Fáza**: design, bez kódu; čaká na odpovede autora (sekcia 15) a sondy D-P1, D-P2, K-P1–K-P3
- **Cieľová release**: D0 v0.5 (bez firmy) / v1.0 (s firmou); K0, K1, D1 v1.0; K2, D2 v1.0+; K3 v2.0
- **Pokrýva features**: 03 Player Trade Post (D0–D1 sklad, K2 trh kolónie), 13 Colony Demand (K1 fáza 1, K2 plná verzia); `trading-company.md` 8.1 bod 2 (sklad v kolónii) sa stáva režimom `view` skladu
- **Závislosti**: universe host, `sb2_supply`, hook-inbox, `raids.md` A (iba listina a registrácia holdingu), firma C1 (kniha, `batch`), mocnosť P0/P1 (vplyv `@co`, clo, krivda) pre K0/K2, merchant hook M6/F1 pre K2, F12, F16, F41; voliteľne F17 (most paliva), flotila P2 (D2)
- **Súvisiace zmeny mimo tohto docu** (pri schválení): `docs/roadmap.md` (riadky 03 a 13 → odkaz sem, poznámka k v2.0 vlastnej stanici), `docs/trading-company.md` (typy riadkov knihy `depot_*`, `colony_*`; 8.1 bod 2 → režim `view`; 10.1 → odkaz sem), `docs/player-power.md` (zdroj vplyvu `trade` so váhou skladu, `colony_presence`, krivdy `colony_in_sphere`/`colony_kinship`, `colony_p_cap`, cieľ C6/C2 trh kolónie, `admin_mult` s kolóniami s trhom, 25: spoločné jadro a kvóta s licenciou), `docs/raids.md` (listina: súpis nájomníkov a odvod, `holdings[*].colony`, `value(H)` s trhom), `docs/economy-system.md` (2.5: `remote_stock`, `kind = colony`, zúžené rozpätie), `docs/trade-flow-v01.md` (kolónia ako cieľ/zdroj s váhou), `docs/power-grid-pipes.md` (5.3 most paliva sa nezdvojí s dopytom spíže), `KNOWN_ISSUES.md` (pred odinštalovaním vyprázdniť sklad a spíž)
