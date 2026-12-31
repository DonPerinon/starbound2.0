# Zmluvy na dodávky – Design Document (feature 02 Dynamic Contract Board, v0.5)

Stanica, ktorej chýba tovar, vypíše zmluvu: „dodaj 200 obväzov do 3 dní, +40 % nad trhom“. Dodanie zníži cenu na stanici (prišla ponuka) a pri uzavretí posunie vplyv frakcie, ktorá stanicu drží. Zmluva vždy hovorí, **prečo** vznikla (reťaz príčin z denníka udalostí), a hráč pred dodaním vidí, čo jeho dodávka spôsobí.

Je to prvá feature po hlavnej slučke (`docs/player-trade-loop.md`), ktorá dáva hráčovi dôvod konať podľa toho, čo ekonomika ukazuje: *rozhodnem sa → galaxia zareaguje → vidím prečo → využijem to*. V nápadoch autora a Clauda z 2026-12-31 je na prvom mieste (`docs/roadmap.md`, blok nápadov).

Súvisiace: `docs/economy-system.md` (cenový model, hook-inbox, rozdelený krok stanice), `docs/trade-flow-v01.md` (znamienko 2.1, konvoje, inbox), `docs/player-trade-loop.md` (agent stanice ako jediný zapisovateľ market stavu), `docs/auto-stations.md` (ktoré svety sú stanice), `docs/event-log.md` (typy `contract.*`, príčiny), `docs/bounty-integration.md` (vzor ponúk, reportov, dedupe, co-op), `docs/influence-system.md` (vplyv, blokády, FIS ako jediný zapisovateľ), `docs/coop-mirror.md`, `docs/engine-fork.md`.

## Out of scope tohto dokumentu

- **Bounty zákazky.** Ostávajú na nástenke Peacekeeperov (`docs/bounty-integration.md`). Model zmluvy má pole `kind` a je pripravený bounty ponuky neskôr prevziať (bounty doc, Out of scope bod 3), v0.5 ich ale nepresúva.
- **Obliehanie a kapitulácia** (18 Station Siege & Relief). Šablóna `blockade_relief` je zárodok relief zmlúv, časovač obliehania a efekt na blokádu patria do 18.
- **Reputácia hráča u frakcie** (05 Faction Standing). Zmluva si pamätá, kto koľko dodal, aby 05 mal z čoho čítať; standing ani perky tu nevznikajú.
- **Zmluvy vypísané hráčom** a spoločná firma (03, 24, v1.0).
- **Quest generátor.** Zmluva nie je quest so šablónou textu (vision.md Out of scope). Je to dátový záznam nad existujúcim ekonomickým stavom; text je pevná i18n veta s parametrami.
- Oprava sémantiky `supply_demand` a prahov `market.shortage` (sekcia 2.3, otvorená otázka 1). Doc iba popisuje, prečo na nich zmluvy nestavajú.

---

## 1. Ciele

| Cieľ | Prečo (pillar) |
|---|---|
| Stanica v nedostatku vypíše zmluvu s množstvom, termínom a odmenou nad trhom | dáva hráčovi akciu nad tým, čo terminál ukazuje (depth loop) |
| Zmluva ukazuje dôvod („blokáda Apexov od dňa 147, potraviny +31 %“) a predpoveď efektu („po dodaní −12 % na 3 dni, vplyv Floranov +2 %“) | Transparent depth |
| Dodanie je ponuka na trhu stanice, znamienko ako príchod konvoja (`trade-flow-v01.md` 2.1) | jeden cenový model, žiadna paralelná ekonomika |
| Konvoj, ktorý tovar doveze skôr, zmluvu zmenší; hráč to vidí vopred | galaxia žije aj bez hráča, konkurencia je čitateľná |
| Žiadny zásah do FU questov, obchodníkov ani balansu; odmena odvodená z FU ceny itemu | FU compatibility first |
| Zdieľaná nástenka v co-ope, rezervácia množstva bez dvojitého vyplatenia | SP-first, co-op compatible |
| Nič per frame; denný krok + udalosti pri odovzdaní | Performance < 1 ms |
| Šablóny v JSON so `schema_version`, modder pridá vlastnú bez Lua | Data-driven |

**Nie je cieľom v0.5:** prijatie zmluvy s pokutou za nesplnenie, rezervácia tovaru „na ceste“, košík viacerých itemov, vojnové zásobovanie, zmena sily blokády, standing.

---

## 2. Čo už existuje a čo z toho vyplýva

### 2.1 Vanilla a FU

| Čo | Kde | Záver |
|---|---|---|
| Generované questy NPC (`fetch`, `new_stock1/2`, `barter`) | `sb_vanilla_unpacked/quests/generated/templates/`, skripty `quests/scripts/generated/*.lua` | kolónie a dediny, žiadna väzba na trh; odovzdanie cez `player.consumeItem` v quest skripte. Prevezmeme iba **vzor odovzdania** (klient konzumuje item, `player.giveItem` vypláca), nie quest generátor |
| Bounty nástenka | `objects/outpost/bountyboard/`, `interface/scripted/bountyboard/` | iba Peacekeeper stanice a bojový obsah; nie je miesto pre zásobovanie (sekcia 4.1) |
| FU „vesmírna stanica“ hráča | `fu_unpacked/interface/scripted/spaceStation/` | má `Trade Goods` (zásoby s rozsahmi `goodsLackRange`/`goodsAbundanceRange`) a **nedokončený a vypnutý** `Quest` (texty `questStage*` zakomentované, `defaultButtonStates` má na mieste questu `false`). Žiadny FU systém zmlúv neexistuje, nič nekopírujeme ani nezapíname |
| FU `crewcontract` | `items/active/crewcontracts/` | najímanie posádky, iný význam slova |

Grep 2026-12-31 v `fu_unpacked` (`contract`, `deliver`, `supply` v questoch, objektoch a UI): FU **nemá** systém dodávkových zmlúv. Zmluvy teda nič neduplikujú.

### 2.2 Náš mod

| Súčasť | Čo dáva zmluvám |
|---|---|
| Universe host (`sb2_universe_host`, `sb2_host_core`) | jeden Lua stav, sekvenčné spracovanie správ = atómová rezervácia množstva bez pretekov |
| `sb2_economy_day.universeDay` | denný krok; vzor `ctx.bounty.beforeFaction/afterFaction` (pcall, chyba nezastaví ekonomiku) |
| Hook-inbox (`station_event_inbox`) + `prepareDelivery` / `commitDelivery` | doručenie cenového eventu aj na nenačítaný svet, dedupe podľa `delivery_id` |
| `sb2_market_state.queueEvent` | `regional_event` s `items`, `expires_day`, `reason` – presne tvar pre dodávku |
| Agent stanice (`sb2_station_agent`) | jediný zapisovateľ market stavu; počíta snapshot kategórií pri commite |
| Merchant hook (`sb2_merchant_glue`) | beží u každého obchodníka ekonomickej stanice, dekoruje ponuku; vie zoznam aj upraviť |
| `sb2_faction_rules.applyExternal` | `influence_deltas` s idempotenciou cez `external_applied` – FIS ostáva jediný zapisovateľ `faction_state` |
| Event Log (`cause_index`, `latestFor`) | id príčiny pre vetu „prečo“; z denníka sa **nerozhoduje** (event-log 6.1) |
| Zrkadlo F4 (`sb2_mirror`, `sb2.host.mirrorKeys`) | zdieľaný zoznam zmlúv u všetkých klientov |
| Outbox + retry + dedupe (`sb2_bounty_report`, `sb2_boss_report`) | doručenie odovzdania aj pri strate správy |

### 2.3 Prečo zmluvy nestavajú na `market.shortage` (zistenie pri návrhu)

**Aktualizácia 2026-12-31:** KI-021 je opravené. Signál má jeden význam (`availability`, `docs/economy-system.md` 2.5), hýbe sa spotrebou, konvojmi, blokádami a obchodmi hráča a `market.shortage` aj hlad vo FIS v simulácii vznikajú. Text nižšie popisuje stav pred opravou. Pred implementáciou zmlúv treba rozhodnúť, či `shortage_relief` ostane na cenovom indexe (3.2, funguje aj tak; index nedostatok zahŕňa cez `M_local`) alebo prejde na `availability`, a či dodávka zmluvy zvýši aj `availability` (5.3 dnes hovorí, že nie).

- `local_modifiers.supply_demand` sa v živom kóde **nikdy nemení**: `newItem` ho nastaví na 1.0, `_decayItem` ho ťahá k 1.0; obchod hráča mení iba `player_pressure` (`sb2_market_state.applyTransaction`), konvoj iba `regional_modifiers_cached.trade_flow`. Pohyb vzniká len v testoch a v Seed demo.
- `category_snapshot` (priemer `supply_demand`) je preto v hre ≈ 1.0 a `market.shortage` (prah `< 0.35`) ani `market.surplus` (`> 1.65`) v reálnej hre nevzniknú. To isté platí pre FIS hunger: `food_availability = 1.0 / 2.0 = 0.5`, hunger 0.5 je pod `hunger_threshold` 0.6, takže R3 sa z hladu nespustí.
- Navyše je polarita nejasná: v cenovom vzorci (`sb2_pricing`) je `supply_demand > 1` **drahšie** (nedostatok), kým denník, trade flow (`demand = 1 − supply_demand`) a FIS ho čítajú ako **dostupnosť** (nízke = nedostatok).

Preto zmluvy čítajú **cenový index kategórie** (3.1), ktorý sa reálne hýbe s blokádou, konvojmi a jitterom a má jednoznačné znamienko (vyšší = drahšie = nedostatok). Oprava `supply_demand` je samostatná úloha (otvorená otázka 1, návrh KNOWN_ISSUES P2).

---

## 3. Odkiaľ zmluvy prichádzajú

### 3.1 Signály (denný krok, universe host)

Zmluvy sa vypisujú v novom kroku `ctx.contracts.afterFaction` v `universeDay` (za FIS a za bounty ponukami, pred `ctx.faction_events`). Vstupom je iba stav, ktorý host už má:

| Signál | Zdroj | Podmienka (default, config) |
|---|---|---|
| **Cenový index kategórie** `pi(s, c)` | nové aditívne pole `known_stations[s].category_price` zo snapshotu pri commite (3.2) | `pi ≥ shortage_index` (1.25) a snapshot nie starší ako `max_snapshot_age_days` (2) |
| **Blokáda stanice** | `faction_state.events` typu blokáda so `station = s`, aktívna aspoň `min_event_days` (1) | nepotrebuje snapshot, funguje aj pre nenačítanú stanicu |
| Vojna (rezervované) | `faction_state` `at_war_with`, hub frakcie | v0.5 vypnuté (`war_supply.enabled = false`) |

Denník udalostí sa používa iba na **text** (id príčiny), nikdy na rozhodnutie, či zmluva vznikne.

### 3.2 Cenový index kategórie (aditívne k snapshotu)

Agent stanice pri commite doručenia počíta snapshot (`sb2_trade_flow.computeSnapshot`). Pribudnú dve aditívne polia (bez bumpu schémy, chýbajúce = stanica nemá index):

```
category_price[c]  = priemer cez sledované itemy kategórie c:  cena_bez_tlaku(i) / base_price(i)
                     cena_bez_tlaku = base_price · M_local · (1 + A_regional) · M_global   (economy 3.2 bez P_pressure)
category_reason[c] = label najväčšieho kladného modifikátora v kategórii (napr. "blockade_apex", "trade_flow", "jitter")
```

Hráčsky tlak je vynechaný zámerne: tlak sa nuluje každý deň a zmluva by inak blikala podľa toho, či niekto práve nakupoval. Vykúpenie stanice sa do indexu dostane nepriamo až cez susedské `extreme_scarcity`.

### 3.3 Šablóny (data-driven)

Šablóna hovorí, **kedy**, **čo**, **koľko**, **za koľko** a **s akým efektom**. Config `mod/configs/sb2_contracts.config`, `schema_version: 1`, validácia pri init (chyba pomenuje pole a zmluvy sa nespustia, ekonomika beží):

```json
{
  "schema_version": 1,
  "enabled": true,
  "limits": { "max_open_total": 12, "max_open_per_station": 2, "cooldown_days": 2,
              "max_snapshot_age_days": 2, "state_max_bytes": 65536, "closed_retention_days": 10 },
  "claims": { "ttl_seconds": 90, "max_open_per_player": 2, "max_units_per_claim": 1000 },
  "templates": {
    "shortage_relief": {
      "enabled": true, "priority": 10,
      "trigger": { "type": "price_index", "min_index": 1.25 },
      "categories": ["food", "medicine", "fuel", "refined_metal"],
      "quantity": { "baseline_days": 4, "min": 20, "max": 400, "round_to": 10 },
      "reward": { "premium": 0.40, "max_base_multiple": 2.5 },
      "duration_days": 3,
      "effects": { "price_per_baseline": 0.10, "price_max": 0.25, "price_days": 3, "influence_issuer": 0.02 },
      "hide_at_station_merchants": true,
      "severity": 2
    },
    "blockade_relief": {
      "enabled": true, "priority": 20,
      "trigger": { "type": "blockade", "min_event_days": 1 },
      "categories": ["food", "medicine"],
      "quantity": { "baseline_days": 3, "min": 20, "max": 300, "round_to": 10 },
      "reward": { "premium": 0.60, "max_base_multiple": 3.0 },
      "duration_days": 4, "duration_until_event_end": true,
      "effects": { "price_per_baseline": 0.12, "price_max": 0.30, "price_days": 3, "influence_issuer": 0.03 },
      "hide_at_station_merchants": true,
      "severity": 2
    },
    "war_supply": { "enabled": false, "priority": 15, "trigger": { "type": "war" }, "categories": ["medicine", "fuel"] }
  }
}
```

Známe `trigger.type`: `price_index`, `blockade`, `war` (rezervované). Neznámy typ = chyba validácie. Extension mod pridá šablónu JSON patchom (`add /templates/<id>`) a i18n kľúče `contract.title.<id>` vo svojich balíkoch.

### 3.4 Výber v dennom kroku (deterministický)

Pre deň `d`:

1. Uprav existujúce zmluvy (expirácia, konvoje, sekcia 6), uvoľni prepadnuté rezervácie.
2. Ak je otvorených `max_open_total`, koniec.
3. Kandidáti = pre každú známu stanicu (zoradené `station_id`) a každú zapnutú šablónu (zoradené podľa `priority` zostupne, potom id) každá kategória, kde platí trigger, stanica nemá otvorenú zmluvu na tú kategóriu, nie je v `cooldown` (`station|kategória`) a má menej ako `max_open_per_station` zmlúv.
4. Skóre kandidáta = `priority + (pi − min_index)` (blokáda bez indexu = `priority`); zoradiť zostupne, potom `station_id`, kategória. Vybrať, kým sa nenaplní strop.
5. **Item**: jeden sledovaný item kategórie (`item_overrides` v `sb2_economy_tags.config`), vážený výber podľa `daily_turnover_baseline` so seedom `sb2_prng.hash(world_seed, "contract", station_id, d, kategória)` (rovnaký vzor ako výber itemov konvoja, `trade-flow-v01.md` 2.3a). Item, ktorý `root.itemConfig` nepozná (FU ho odstránilo), sa vynechá s warn raz za item.
6. **Množstvo** = `clamp(round_to(baseline × baseline_days), min, max)`, napr. medicine 50 × 4 = 200.
7. **Odmena za kus** (zmrazená pri vypísaní): `ref = base_price(item) × pi(s, c)` (pri blokáde bez indexu `pi = 1 + blockade_price_modifier`), `unit_reward = ceil(min(ref × (1 + premium), base_price × max_base_multiple))`. `base_price` je FU cena z `root.itemConfig(item).config.price`, takže odmena je automaticky v cenových pásmach FU (obväz za desiatky pixelov, pokročilé komponenty za stovky) a nič z FU sa neprepisuje.
8. **Vydavateľ** = frakcia s najväčším vplyvom na stanici, ak je nad prahom sféry (`faction_state.influence[s]`); inak `nil` (neutrálna stanica, zmluva bez efektu na vplyv).
9. **Dôvod** (`why`) sa poskladá teraz a uloží do záznamu (sekcia 7.2), aby UI nepotrebovalo denník.
10. Zápis záznamu, udalosť `contract.posted`, kľúč zrkadla `k/<id>`.

Zmluva sa nevypíše na stanicu, ktorá nikdy nedostala doručenie (`no_state`): hráč by nemal kde odovzdať a obchodník by nemal ceny.

---

## 4. Kde ju hráč vidí a kde odovzdá

### 4.1 Voľba plochy

| Možnosť | Za | Proti |
|---|---|---|
| Nástenka Peacekeeperov | vanilla vzhľad plagátov | iba Peacekeeper stanice, bojový význam, zmiešali by sa dva systémy |
| Nový objekt „nástenka zmlúv“ | fyzická prítomnosť | NPC stanice by ho museli dostať do dungeonov (prepis FU/vanilla máp), auto stanice ho nemajú |
| Iba záložka terminálu `sb2_market` | infraštruktúra hotová | terminál je iba tam, kde ho hráč položil; auto stanice (väčšina) ho nemajú |
| **Tlačidlo „Zmluvy (N)“ v okne obchodníka + záložka terminálu** | obchodník je na každej ekonomickej stanici a je to miesto, kde hráč tovar aj tak predáva; terminál dá prehľad celej galaxie | potrebuje malú zmenu forku (F15) |

**Návrh:** jeden ScriptPane `sb2_contracts` vo vanilla štýle (rám a typografia ako nástenka bounty, karty ako plagáty: ikona itemu, množstvo, odmena, termín, dôvod), otváraný z dvoch miest:

1. **Okno obchodníka** (každá ekonomická stanica): fork F15 pridá do `MerchantPane` tlačidlo definované v `interactData` (`scriptPaneButton = { caption, pane, count }`), ktoré otvorí ScriptPane so `sourceEntityId` obchodníka. Merchant hook ho do `interactData` vloží iba vtedy, keď má stanica otvorenú zmluvu (`Zmluvy (2)`). Pane z tohto miesta vie **odovzdávať**.
2. **Záložka „Zmluvy“ terminálu** `sb2_market` (vedľa Trh / Frakce / Konvoje / Deník): zoznam všetkých otvorených zmlúv v galaxii zo zrkadla `k/`, zoradený podľa vzdialenosti od aktuálneho systému, filter „iba táto stanica“. Odovzdávať z nej ide iba na stanici, kde terminál stojí.

Bez F15 (iný build) fungujú zmluvy ako prehľad v termináli a odovzdanie na staniciach s terminálom; engine neznámy kľúč `scriptPaneButton` ignoruje a nič sa nerozbije.

**Implementácia tlačidla (F15, fork PR #9):** merchant hook (`sb2_merchant_hook.withContractButton`) pridá kľúč do kópie configu pri otvorení obchodníka; `count` je počet neexpirovaných záznamov `contract_watch` v market stave stanice (žiadna práca navyše za frame, nič v `init`), `caption` je `merchant.contracts_button` v jazyku hráča. Bez otvorených zmlúv sa kľúč nepridá; tlačidlo iného modu sa neprepíše. Počet sa mení až doručením na stanicu, takže po uzavretí zmluvy môže krátko zaostávať. Pane `interface/scripted/sb2_contracts/` si vypýta id stanice od obchodníka (`sb2.merchant.station` na `pane.sourceEntity()`), zmluvy od universe hosta (`sb2.universe.contracts`) a ukáže iba zmluvy tejto stanice. Zoznam, detail a odovzdanie zdieľa so záložkou terminálu (`sb2_contract_panel`, `sb2_contract_client`).

### 4.2 Karta zmluvy (čitateľnosť)

```
Fenrir Hub potrebuje: Obväz ×200 (zostáva 140)          odmena 56 px/ks (+40 % nad trhom 40 px)
Prečo: blokáda Apexov od dňa 147 → zdravotníctvo +31 %   termín: deň 150 (zostáva 1 h 10 min hry)
Po dodaní: Obväz −12 % na 3 dni · vplyv Floranov +2 %    vydáva: Florani
Pozor: konvoj zo stanice Kepler dorazí v deň 149 s 80 ks, zmluva sa zmenší
Dodali: Gamma 60
```

- Čas je v **hodinách hrania** (deň = `tick_realtime_seconds`), lebo hodiny ekonomiky bežia iba počas hry (`economy-system.md` 2.1).
- Predpoveď efektu sa počíta z configu šablóny pre zvolený počet kusov (posuvník v pane), nie odhadom.
- U obchodníka na stanici zmluvy je item v ponuke **skrytý** s riadkom v termináli „Vypredané: zmluva na dodávku“ (4.4).

### 4.3 Odovzdanie (protokol)

Vzor je vanilla generovaný quest: klient overí a skonzumuje item, server je autorita nad množstvom a odmenou.

```
pane (klient, na svete stanice)
  1. station_id: z obchodníka (sourceEntityId → world property sb2_auto_station / terminál), porovná so zmluvou
  2. sb2.universe.contractClaim { v, contract_id, station_id, count, player = {name, uuid}, claim_id }
universe host (atómovo, jeden Lua stav)
  3. overí stav zmluvy, station_id, limity; granted = min(count, remaining − rezervované ostatnými, max_units_per_claim)
  4. uloží claim { granted, unit_reward, player, expires_clock = clock + ttl } → odpoveď { ok, granted, unit_reward }
pane
  5. zapíše do outboxu (player property sb2_contract_player): { claim_id, granted, state = "consuming" }
  6. player.consumeItem({ name = item, count = granted }, false, true)  -- presný item, celé alebo nič
     zlyhalo (hráč tovar medzitým predal) → sb2.universe.contractRelease { claim_id }, outbox záznam preč
  7. outbox state = "delivering"; sb2.universe.contractDeliver { v, claim_id, report_id = "<uuid>:<claim_id>" }  (retry s backoffom)
universe host
  8. dedupe podľa claim_id; remaining −= granted; contributions[player] += granted; payout = granted × unit_reward
  9. cenový efekt do hook-inboxu stanice (5.1), udalosť do denníka (7.3), zrkadlo k/<id>
 10. odpoveď { ok, result = "accepted"|"duplicate", payout, remaining }
pane
 11. outbox state = "paid" → player.giveItem({ name = "money", count = payout }) v tom istom update; záznam preč
 12. požiada relay o okamžité hello (cena sa na stanici prejaví do pár sekúnd, nie až o 30 s)
```

Pravidlá:

- **Čiastočné dodanie** je bežný prípad: každý claim je samostatná tranža, platí sa hneď.
- **Rezervácia vyprší** po `ttl_seconds` (90 s hodín hosta). Ak `contractDeliver` príde po vypršaní, host ho **aj tak prijme a vyplatí** (tovar je už preč), aj keby tým zmluva presiahla `quantity` (pretečenie sa zapíše do `overfill`, efekt na cenu sa započíta celý). Hráč nikdy nestratí tovar bez odmeny potichu.
- **Odmena je zmrazená** pri vypísaní (`unit_reward`), nemení sa s cenou; hráč vie vopred, koľko dostane.
- Odovzdanie **nie je obchod**: nejde cez `applyTransaction`, netvorí hráčsky tlak a nepočíta sa do `max_units_per_player_item_day` z `sb2_trade.config`.
- Výplata: iba pixely (`money`), žiadne FU itemy, žiadne `bountyPoints`.

### 4.4 Proti zneužitiu

| Zneužitie | Ochrana |
|---|---|
| Kúpiť tovar na tej istej stanici a hneď ho odovzdať za +40 % | obchodníci stanice zmluvy item **nepredávajú**, kým je zmluva otvorená (`hide_at_station_merchants`): merchant hook ho vynechá z ponuky; agent drží zoznam otvorených zmlúv v market stave (`contract_watch`, prichádza s doručením, 5.1). Je to aj realistické: nedostatok = vypredané. Kúpa na susednej stanici je zamýšľaná arbitráž |
| Okno medzi vypísaním a doručením `contract_watch` na svet stanice | ≤ jeden relay cyklus (30 s); host navyše odmietne claim od hráča, ktorý na tejto stanici kúpil item zmluvy od `posted_day` – agent to vie z `player_trades` a vráti v `sb2.agent.contractQuote` (voliteľné, otvorená otázka 2) |
| Opakované poslanie tej istej dodávky | dedupe `claim_id` + `report_id`, kruh `delivered_ring` (512) v stave, prežije reštart |
| Dvaja hráči odovzdajú naraz viac, než zostáva | rezervácia v jednom Lua stave hosta; druhý dostane `granted` = zvyšok alebo 0 s dôvodom |
| Konzumácia bez odoslania (pád klienta) | outbox sa zapisuje **pred** konzumáciou; po reštarte pane alebo watcher pošle `contractDeliver` znova |
| Výplata dvakrát | `paid` sa zapíše pred `giveItem` v tom istom update; host vracia pri `duplicate` rovnaký `payout`, klient s `paid` už nevypláca |
| Klamanie klienta (iné `count`, iná stanica) | trust-based co-op (vision.md: žiadny anti-cheat); host overuje tvar, stropy a stav, nie pravdivosť inventára |
| Duplikácia itemov chybou enginu | mimo rozsah modu |

---

## 5. Efekt dodania

### 5.1 Cena (ponuka do market stavu)

Dodaná tranža je **ponuka**, rovnako ako príchod konvoja (`trade-flow-v01.md` 2.1: viac ponuky = nižšia cena = záporný regionálny modifikátor). Host pri `contractDeliver` vloží do hook-inboxu stanice:

```
{ type = "regional_event", label = "contract_supply", items = [item], categories = [kategória],
  magnitude = −min(price_max, price_per_baseline × delivered_total / baseline),
  day = economy_last_day, expires_day = economy_last_day + price_days,
  reason = { key = "reason.contract_supply", params = { { value = <meno stanice> } } } }
```

- `magnitude` je **kumulatívna** hodnota za celú zmluvu (nie prírastok), lebo `_applyEvent` label prepisuje; viac tranží teda neprekročí `price_max` a nové doručenie predĺži `expires_day`.
- Príklad: 140 obväzov, baseline 50 → 0.10 × 2.8 = 0.28 → clamp 0.25 → „−25 % dodávka zo zmluvy“.
- Cesta je existujúca: `prepareDelivery` → agent `stationStepWorld` → `commitDelivery`, dedupe `delivery_id`. Funguje aj vtedy, keď hráč medzitým odletel.
- Delivery navyše nesie `contracts_open = [{ id, item, posted_day, expires_day }]` stanice; agent ho uloží do market stavu (`contract_watch`, aditívne pole) pre merchant hook (4.4). Počíta sa čerstvo ako `faction_mods`, nič sa neukladá v inboxe.

### 5.2 Vplyv frakcie

- Pri **uzavretí** zmluvy (splnená, expirovaná s čiastočným dodaním, zmenšená konvojom) vznikne jeden external report pre FIS: `{ id = "contract:<id>", influence_deltas = { { station_id, faction = issuer, delta = influence_issuer × delivered / quantity } } }`.
- Aplikuje ho FIS v najbližšom dennom kroku (`sb2_faction_rules.applyExternal`, idempotentné cez `external_applied`), rovnako ako bounty. FIS ostáva jediný zapisovateľ `faction_state`.
- Bez vydavateľa (neutrálna stanica) žiadny report.
- `sb2_economy_day` dnes pozná jediný zdroj external (`ctx.bounty`). Aditívna zmena: `ctx.contracts` s rovnakým rozhraním `beforeFaction/afterFaction`, reporty oboch zdrojov sa spoja (`reports` = bounty ++ contracts, poradie pevné).

### 5.3 Čo zmluva nerobí (v0.5)

Nemení silu ani trvanie blokády, nezvyšuje `food_availability`/hunger (snapshot `supply_demand` sa nehýbe, 2.3), nedáva standing.

---

## 6. Životný cyklus

| Stav | Vstup | Výstup |
|---|---|---|
| `open` | vypísanie v dennom kroku | `completed`, `expired`, `reduced` → `filled_by_convoy`, `cancelled` |
| `completed` | `remaining = 0` po dodaní | uzavretie, report vplyvu, `cooldown` |
| `expired` | `d ≥ expires_day` | ako vyššie; čiastočné dodania ostávajú zaplatené, žiadna pokuta |
| `filled_by_convoy` | konvoj doviezol zvyšok (6.1) | ako vyššie |
| `cancelled` | stanica zmizla z `known_stations`, item zmizol z assetov, admin | bez reportu vplyvu, ak nebolo nič dodané |

- `duration_until_event_end` (blockade_relief): `expires_day = min(posted + duration_days, koniec blokády)`; skončená blokáda (mier, bounty) zmluvu neruší okamžite, dobehne do pôvodného termínu (hráč už môže viezť tovar).
- **Žiadne prijatie a žiadna pokuta**: zmluva je otvorená ponuka (vzor X4 zásobovacích misií). Nesplnenie nič nestojí, takže co-op nemá spory o „kto ju zobral“.
- Uzavreté zmluvy ostávajú v stave `closed_retention_days` (10) kvôli UI a 05, potom sa mažú.

### 6.1 Konvoje

- V dennom kroku: pre každý konvoj s `dest_station = s`, `arrive_day = d` a `items[item] > 0` platí `remaining −= items[item]` (prijatie po rezerváciách; rezervované kusy sa nikdy neodoberú). Zmena je udalosť `contract.reduced` s id konvoja. `remaining ≤ 0` → `filled_by_convoy`.
- Konvoje sú plánované vopred (`arrive_day` je známy), preto karta zmluvy ukazuje upozornenie „konvoj dorazí v deň X s N ks“ (zrkadlo `c/` má zdroj, cieľ a príchod; množstvo itemu pribudne v poli `k/<id>.cv`). Hráč vie, že musí byť rýchlejší.
- Index ceny zmluvu **neruší** (aj keď konvoj alebo hráči cenu stiahnu), aby hráč na ceste s nákladom neprišiel o zmluvu bez varovania.
- Zablokovaný konvoj (`blocked_by`) dorazí neskôr a zmluvu zmenší až vtedy; presne preto má relief zmluva zmysel.

### 6.2 Hráčsky tlak a ostatné stropy

Odovzdanie tlak netvorí (4.3). Predaj toho istého itemu obchodníkovi na stanici zmluvy ide normálne cez `onSell` a tlačí výkupnú cenu dole; zmluva sa ním nenapĺňa. Je to dve rôzne cesty s rôznou odmenou a pane to povie („obchodníkovi predáš za 9 px, zmluva platí 56 px“).

---

## 7. Denník udalostí a dôvod

### 7.1 Nové typy (`sb2_event_types.config`, blok `// contracts`)

| `t` | `s` | `p` | Príčiny `c` |
|---|---|---|---|
| `contract.posted` | 2 | `station`, `item`, `qty`, `reward` (px/ks), `template` (`lang:contract.title`) | `cause_index` podľa `why` (7.2), max 3 |
| `contract.delivered` | 1 | `station`, `item`, `count`, `player` | `contract.posted` |
| `contract.completed` | 2 | `station`, `item`, `qty`, `players` (počet) | `contract.posted` |
| `contract.expired` | 1 | `station`, `item`, `delivered`, `qty` | `contract.posted` |
| `contract.reduced` | 1 | `station`, `item`, `count`, `remaining` | `contract.posted` |

- `contract.delivered` najviac raz za (zmluva, hráč, deň); ďalšie tranže v ten deň iba upravia záznam zmluvy. Drží to denný strop denníka (64) ďaleko.
- Kľúč v `cause_index`: `ct:<id>` → `n` záznamu `contract.posted`, takže kronika (23) zloží „blokáda → +31 % → zmluva → dodanie Gammy → −25 %“.
- Vypnutý denník (`disabled`) zmluvy nezastaví; `why` je v zázname zmluvy.

### 7.2 `why` (uložené v zmluve, nezávislé od denníka)

| Trigger | `why.key` | Parametre | Príčina v denníku (`cause_index`) |
|---|---|---|---|
| `price_index`, `category_reason = blockade_*` | `contract.why.blockade_price` | frakcia, `pct` | `fev:<event_id>` / `st:<s>:blk` |
| `price_index`, `trade_flow` | `contract.why.convoy_departure` | stanica partnera, `pct` | `st:<s>:delay` |
| `price_index`, iné | `contract.why.price_high` | kategória, `pct` | `st:<s>:<kategória>` ak existuje |
| `blockade` | `contract.why.blockade` | frakcia, deň začiatku | `fev:<event_id>` |

`why = { key, params, cause = { log_uid, n } | nil }`. UI vykreslí vetu z kľúča; klik na príčinu otvorí Deník na `n` (ak ešte existuje, inak „starší záznam“).

---

## 8. Co-op

| Situácia | Správanie |
|---|---|
| Nástenka | jedna pre celú galaxiu; zrkadlo `k/<id>` u všetkých klientov (rovnaký throttle ako ostatné kľúče) |
| Dvaja hráči dodávajú naraz | atómová rezervácia u hosta; každý dostane svoju tranžu a platbu, `contributions` drží obe mená |
| Obaja vezú plné množstvo | kto príde prvý, naplní; druhý vidí na karte „zostáva 0“ ešte pred pristátím (zrkadlo) a predá obchodníkovi |
| Host offline / stratená správa | outbox klienta s retry, idempotencia `claim_id` |
| Klient zmenil čas / reload | rezervácia expiruje podľa hodín hosta, nie klienta |
| S-B (vanilla player host) | zmluvy sú iba na universe hoste (rovnako ako bounty, odchýlka 7); bez neho záložka ukáže „Zmluvy nie sú dostupné“ |

Zrkadlový záznam `k/<id>` (~150 B): `{ st, it, q, r, rw, ex, f, w = why.key, wp, cs = cause n, cv = [{ a, n }], s }`. 12 otvorených + 10 nedávno uzavretých ≈ 3,3 KB, hlboko pod `mirror_max_bytes`.

---

## 9. Dátové štruktúry

Všetky perzistentné záznamy majú `schema_version`, migrácie cez `sb2_migrations` s backupom, ako ostatné stavy.

### 9.1 Universe stav `sb2_contract_state` (schema 1)

Samostatný logický kľúč v tom istom backende ako `sb2_bounty_state` (`sb2/universe/sb2_contract_state` v mod storage hlavného modu).

```json
{
  "schema_version": 1,
  "next_seq": 31,
  "contracts": {
    "ct_0030": {
      "kind": "delivery", "template": "blockade_relief", "station_id": "fenrir_hub", "system_key": "system_120_455_7",
      "category": "medicine", "item": "bandage", "quantity": 200, "remaining": 140, "reserved": 0, "overfill": 0,
      "unit_reward": 56, "ref_price": 40, "base_price": 30, "issuer": "floran",
      "posted_day": 147, "expires_day": 150, "status": "open", "closed_day": null,
      "why": { "key": "contract.why.blockade", "params": { "faction": "apex", "since": 146 }, "cause": { "log_uid": "u_3f9c_e1", "n": 1839 } },
      "price_effect": { "delivered_total": 60, "magnitude": -0.12 },
      "contributions": { "Gamma": 60 },
      "convoy_reduced": [], "log_n": 1845
    }
  },
  "claims": {
    "c_9f3c_0007": { "contract_id": "ct_0030", "player": "Gamma", "uuid": "9f3c...", "granted": 80,
                     "unit_reward": 56, "expires_clock": 266910.0, "state": "reserved" }
  },
  "delivered_ring": ["c_9f3c_0006"],
  "cooldowns": { "fenrir_hub|medicine": 152 },
  "pending_external": [ { "id": "contract:ct_0027", "station_id": "kepler_02", "faction": "human", "delta": 0.014 } ],
  "daily": { "day": 147, "logged": { "ct_0030|Gamma": true } },
  "stats": { "posted": 30, "completed": 12, "expired": 9, "by_convoy": 4, "paid_total": 48210 },
  "migration_history": []
}
```

| Pole | Účel |
|---|---|
| `contracts` | otvorené a nedávno uzavreté zmluvy |
| `claims` | aktívne rezervácie (mažú sa po doručení alebo vypršaní) |
| `delivered_ring` | dedupe `claim_id` (512) |
| `cooldowns` | `station|kategória` → deň, kedy smie vzniknúť nová zmluva |
| `pending_external` | reporty vplyvu pre najbližší FIS krok |
| `daily.logged` | strop `contract.delivered` na (zmluva, hráč, deň) |

Odhad: zmluva ~600 B, 22 zmlúv + 16 claimov + ring ≈ 20 KB; strop `state_max_bytes` 64 KiB kontroluje `sb2_storage.estimateJsonSize`, nad stropom sa mažú najstaršie uzavreté s warn.

### 9.2 Aditívne polia v existujúcich schémach (bez bumpu)

| Kde | Pole | Účel |
|---|---|---|
| `known_stations[*]` | `category_price`, `category_reason` | index ceny a hlavný dôvod (3.2) |
| market stav stanice | `contract_watch = [{ id, item, posted_day, expires_day }]` (max 4) | merchant hook skryje item; agent vie odpovedať na `contractQuote` |
| delivery (`prepareDelivery`) | `contracts_open` | prenos `contract_watch` na svet |
| `ctx` `universeDay` | `contracts` | krok zmlúv, spojenie external reportov |

Chýbajúce pole = default, zlý typ = chyba validácie (rovnaké pravidlo ako `delivered_ids`).

### 9.3 Správy (protokol, `v = 1`)

| Správa | Kto → kto | Odpoveď |
|---|---|---|
| `sb2.universe.contracts { station_id? }` | pane → universe host | `{ ok, contracts = [...] }` (fallback, keď zrkadlo chýba) |
| `sb2.universe.contractClaim { v, contract_id, station_id, count, player, claim_id }` | pane → host | `{ ok, granted, unit_reward, expires_in }` / `{ ok = false, reason = closed|wrong_station|nothing_left|claim_limit|disabled }` |
| `sb2.universe.contractRelease { v, claim_id }` | pane → host | `{ ok }` |
| `sb2.universe.contractDeliver { v, claim_id, report_id }` | outbox → host | `{ ok, result = accepted|duplicate, payout, remaining }` |
| `sb2.agent.contractQuote { protocol, uid, contract_id, item, player }` | pane → agent stanice (voliteľné, otvorená otázka 2) | `{ ok, at_station, bought_here }` |

### 9.4 Player property `sb2_contract_player` (schema 1)

`{ schema_version, outbox = [ { claim_id, contract_id, granted, state, tries, next_try_clock, payout? } ], pinned = [contract_id] }`, strop `outbox` 8. Nečitateľná property: error v logu, property sa neprepíše, odovzdávanie sa pre session vypne (zoznam zmlúv funguje).

### 9.5 i18n

`contract.title.<template>`, `contract.why.*`, `contract.card.*`, `contract.error.*`, `reason.contract_supply`, `event.contract.*`, `merchant.contracts_button`, `market.sold_out_contract` vo všetkých troch balíkoch (en, sk, cs); existujúci test kontroluje zhodu kľúčov a placeholderov.

---

## 10. Kto čo vlastní

| Modul / súbor | Kontext | Vlastní | Typ |
|---|---|---|---|
| `sb2_contract_config.lua` | čistý | validácia `sb2_contracts.config` | nový |
| `sb2_contract_state.lua` | čistý | schéma, stropy, dedupe, migrácie, fail-closed | nový |
| `sb2_contract_board.lua` | čistý | denný krok: signály, výber, expirácia, konvoje, external reporty, drafty udalostí | nový |
| `sb2_contract_claims.lua` | čistý | rezervácia, doručenie, výpočet cenového eventu | nový |
| `sb2_contract_view.lua` | čistý | karta, predpoveď efektu, čas v hodinách hrania, zoradenie podľa vzdialenosti | nový |
| `sb2_contract_host.lua` | universe host | stavový wrapper (init, správy, before/afterFaction, save) | nový |
| `interface/scripted/sb2_contracts/` | ScriptPane | zoznam, odovzdanie, outbox | nový |
| `sb2_contract_panel.lua` | ScriptPane | spoločný zoznam, detail a odovzdanie pre terminál a pane obchodníka | nový |
| `sb2_trade_flow.computeSnapshot` | čistý | `category_price`, `category_reason` | rozšírenie |
| `sb2_economy_day` | čistý | `ctx.contracts`, spojenie external, `contracts_open` v delivery | rozšírenie |
| `sb2_station_agent`, `sb2_merchant_glue` | world | `contract_watch`, skrytie itemu, tlačidlo F15 v `interactData`, `contractQuote` | rozšírenie |
| `sb2_market_pane` | ScriptPane | záložka Zmluvy | rozšírenie |
| `sb2_mirror` | server | kľúče `k/<id>` | rozšírenie |
| `sb2_event_types.config`, `lang/*.config` | – | typy a texty | rozšírenie |

### Čo ostáva nedotknuté

FU a vanilla questy, `merchant.lua`, ceny a recepty FU, nástenka bounty, `sb2_bounty_*`, `supply_demand` sémantika, FIS pravidlá R1–R6 (iba nový zdroj `external`).

---

## 11. Výkon a úložisko

| Miesto | Frekvencia | Cena |
|---|---|---|
| Denný krok zmlúv | raz za ekonomický deň | O(stanice × šablóny × kategórie + konvoje dňa) ≈ 96 × 2 × 4 + 2: desiatky µs až < 0,3 ms |
| Snapshot indexu | pri commite doručenia | O(itemy stanice), jeden prechod navyše k existujúcemu priemeru |
| Claim / deliver | pri odovzdaní | O(1) nad mapou zmlúv, jeden flush cez existujúci dirty príznak |
| Merchant hook | pri otvorení obchodníka | jedno porovnanie `contract_watch` (≤ 4) pri dekorovaní |
| Pane | iba pri otvorení / Refresh | zrkadlo, nikdy v `update()` okrem odoslania outboxu (porovnanie) |

Žiadny per-frame kód na serveri. Úložisko: `sb2_contract_state` ≤ 64 KiB v hlavnom mod storage (rozpočet `event-log.md` 5.4 rátal s rezervou pre 02), zrkadlo ≤ 4 KB, market stav +~200 B na stanicu.

---

## 12. Edge cases a zlyhania (no silent failures)

| Prípad | Správanie | Trieda |
|---|---|---|
| `sb2_contract_state` poškodený / neznáma `schema_version` | fail-closed: nič sa nenačíta ani neprepíše, error v logu, zmluvy vypnuté; ekonomika, FIS, bounty bežia; pane ukáže „Zmluvy sú po chybe vypnuté, pozri log“ | P1 |
| Chyba configu | jasná správa s názvom poľa pri init, zmluvy sa nespustia | P1 |
| Výnimka v `ctx.contracts` počas `universeDay` | `pcall`, deň sa dokončí a uloží, error s dňom (vzor bounty) | P1 |
| Hráč skonzumoval tovar, host nedostupný | outbox drží záznam, retry `[5, 15, 60, 300]` s; po reštarte pokračuje; po 24 h hrania stále neúspech = error a záznam ostane (nezmaže sa) | – |
| `contractDeliver` po uzavretí zmluvy | prijaté a vyplatené (`overfill`), log info | – |
| Stanica zmizla (strop staníc, reset sveta) | `cancelled`, otvorené claimy sa ešte prijmú a vyplatia | – |
| Item zmizol z FU (update) | `cancelled` pri ďalšom dni, warn raz; nedodaný item sa nevypíše | P2 |
| `root.itemConfig` nevráti `price` | šablóna item preskočí, warn raz | P2 |
| Odmena by bola 0 (FU cena 0) | item sa nevypíše (validácia `base_price ≥ 1`) | – |
| Prekročený `state_max_bytes` | mažú sa najstaršie uzavreté, warn s počtom | – |
| Catch-up po neaktivite | expirácie a konvoje sa vyhodnotia pre každý simulovaný deň; nové zmluvy iba v poslednom dni okna (žiadna lavína ponúk po návrate) | – |
| Merchant bez F15 | engine kľúč ignoruje: žiadne tlačidlo, terminál funguje | – |
| Hráč odovzdá z pane mimo stanice zmluvy | pane tlačidlo neponúkne; host odmietne `wrong_station` | – |
| Dve zmluvy na ten istý item na jednej stanici | nevznikne (jedna na kategóriu a stanicu) | – |

---

## 13. Rozsah verzií

| Verzia | Obsah |
|---|---|
| **v0.5 (minimálny rez)** | šablóny `shortage_relief` a `blockade_relief`; jeden item na zmluvu; otvorená nástenka bez prijatia; odovzdanie cez pane z obchodníka (F15) a z terminálu; čiastočné dodania; výplata v pixeloch; cenový efekt cez hook-inbox; vplyv vydavateľa pri uzavretí; zmenšenie konvojom; expirácia; denník (5 typov); zrkadlo `k/`; skrytie itemu u obchodníkov stanice; admin „Vypísať testovaciu zmluvu“ v termináli |
| v0.5+ (po 05, 18) | standing u vydavateľa z `contributions` (05); relief zmluva oslabí obliehanie (18); bounty ponuky ako `kind = "bounty"` na tej istej nástenke (iba zobrazenie); `war_supply` |
| v1.0 | košík viacerých itemov kategórie s hodnotovými jednotkami; prijatie s rezerváciou na čas cesty a zálohou; zmluvy vypísané hráčom / firmou (03, 24); predpoveď v Almanachu (15); zmluvy ako cieľ prepadu (06) |
| v2.0+ | frakcia si pamätá spoľahlivých dodávateľov (inter-faction memory) |

---

## 14. Otvorené otázky pre autora (s navrhnutou odpoveďou)

**Rozhodnuté 2026-12-31:** autor prijal všetkých 11 navrhnutých odpovedí nižšie. KI-021 (signál nedostatku) sa opravuje hneď ako samostatná úloha (otázka 1). Implementácia zmlúv až po zrušení brzdy (`CLAUDE.md`).

| # | Otázka | Návrh |
|---|---|---|
| 1 | `supply_demand` sa v hre nehýbe a jeho polarita je v cenách opačná než v denníku, trade flow a FIS (2.3). Riešiť teraz? | áno, ako samostatnú úlohu pred playtestom v0.1: zapísať do `KNOWN_ISSUES.md` (P2, ovplyvňuje `market.shortage`, FIS hunger a skóre trás); zmluvy na tom nezávisia, používajú `category_price` |
| 2 | Proti nákupu na tej istej stanici stačí skrytie itemu u obchodníkov, alebo pridať aj kontrolu nákupov hráča (`contractQuote`)? | stačí skrytie (jednoduché a čitateľné „vypredané“); `contractQuote` nechať ako voliteľnú poistku, zapnúť iba ak playtest ukáže zneužitie v 30 s okne |
| 3 | Plocha: tlačidlo v okne obchodníka cez fork F15 + záložka terminálu, alebo PDA Trade Ledger, alebo nástenka bounty? | F15 + terminál; PDA (01/15) neskôr môže otvárať ten istý pane |
| 4 | Prijatie zmluvy a rezervácia na čas cesty? | nie vo v0.5: otvorená ponuka, kto skôr príde; rezervácia so zálohou až vo v1.0 |
| 5 | Prémia a stropy: +40 % (nedostatok), +60 % (blokáda), max 2,5× / 3× FU ceny, výplata iba v pixeloch | áno ako štart, kalibrovať v playteste; žiadne FU itemy ako odmena |
| 6 | Cenový efekt: −10 % za každý „deň obratu“ dodaný, max −25 % (blokáda −30 %), 3 dni | áno; overiť, že plná dodávka viditeľne zruší „+30 % blokáda“ len čiastočne (blokáda trvá, hráč ju nezruší tovarom) |
| 7 | Vplyv: vydavateľ +0,02 (nedostatok) / +0,03 (blokáda) pri plnom splnení, pomerne pri čiastočnom; blokujúca frakcia nič | áno; efekt na blokádu až v 18 |
| 8 | Zmenšenie konvojom aj vtedy, keď hráč práve vezie tovar? | áno, ale karta to oznamuje vopred (konvoje sú plánované) a rezervované kusy sa nikdy neodoberú |
| 9 | Termín v ekonomických dňoch (3 dni = 90 min hrania)? | áno, v UI v hodinách hrania |
| 10 | Limity: 12 otvorených v galaxii, 2 na stanicu, cooldown 2 dni | áno; pri skupinke 4+ hráčov zvážiť 16 |
| 11 | Poradie features: zmluvy pred 05 Standing? | áno (top 1); `contributions` sa ukladajú od začiatku, 05 ich neskôr prečíta bez migrácie |

---

## 15. Test plan

### 15.1 Unit testy (`python3 tools/run_lua_tests.py`, Lua 5.1/5.3/5.4)

1. Config: platný prejde; neznámy `trigger.type`, záporné `premium`, `min > max`, chýbajúci `categories` = chyba s názvom poľa.
2. Snapshot: `category_price` bez hráčskeho tlaku (tlak +50 % index nezmení), `category_reason` = najväčší kladný modifikátor; stanica bez itemov kategórie = pole chýba.
3. Výber: index 1.24 → nič, 1.26 → zmluva; blokáda 1 deň → `blockade_relief`; strop 12 / 2 na stanicu / cooldown; determinizmus (rovnaký seed a stav = rovnaké id, item, množstvo, poradie); stanica bez doručenia (`no_state`) nedostane zmluvu.
4. Odmena: `ceil(min(base × pi × 1.4, base × 2.5))`, zmrazená po zmene indexu; FU item s `price` 0 sa nevypíše.
5. Claim: `granted` = min(count, remaining − reserved, max); dva claimy na zvyšok → druhý dostane 0 (`nothing_left`); vypršanie uvoľní rezerváciu; deliver po vypršaní a po uzavretí = vyplatené + `overfill`.
6. Dedupe: dvakrát `contractDeliver` s rovnakým `claim_id` → `accepted`, `duplicate` s rovnakým `payout`; ring prežije reštart (memory backend).
7. Cenový event: kumulatívna `magnitude` so stropom `price_max`, záporné znamienko (rovnaký smer ako `trade_flow_arrival`), `items = [item]`; aplikovaný cez `prepareDelivery`/`stationStepWorld` zníži cenu iba toho itemu.
8. Konvoj: príchod s `items[item] = 80` → `remaining` −80, `contract.reduced`; zvyšok ≤ 0 → `filled_by_convoy`; rezervované kusy ostanú.
9. Vplyv: uzavretie → jeden external report `contract:<id>` s pomerným `delta`; dvojité spustenie dňa ho neaplikuje dvakrát (`external_applied`); spojenie s bounty reportmi v pevnom poradí.
10. Expirácia a catch-up: 10 preskočených dní → expirácie vyhodnotené, nové zmluvy iba v poslednom dni.
11. Fail-closed: neznáma `schema_version` → chyba, backend nedostal zápis; výnimka v `ctx.contracts` → deň dokončený, ekonomika rovnaká ako bez zmlúv.
12. Denník: 5 typov v registri, `contract.delivered` najviac raz na (zmluva, hráč, deň), `c` odkazuje na príčinu z `cause_index`.
13. Zrkadlo: `k/<id>` < 200 B, uzavretá zmluva po retencii `del`.
14. i18n: všetky nové kľúče v en/sk/cs so zhodnými placeholdermi.

### 15.2 In-game test (10 minút, fork build v `C:\Users\rasti\sb2_engine`, hra pred inštaláciou vypnutá)

1. (1 min) Spusti hru, v logu `[SB2_CONTRACTS] running` bez `[Error]`. Terminál má záložku Zmluvy (prázdna, „žiadne zmluvy“).
2. (2 min) Na stanici A s terminálom: admin „Vypísať testovaciu zmluvu“ (alebo Seed demo + vynútená blokáda a „Další den“). Karta ukáže item, množstvo, odmenu s „+40 % nad trhom“, dôvod a predpoveď efektu. Denník: `contract.posted` s klikateľnou príčinou.
3. (1 min) Otvor obchodníka na A: tlačidlo „Zmluvy (1)“; item zmluvy v ponuke chýba, terminál Trh ho ukazuje ako „Vypredané: zmluva“.
4. (3 min) Kúp item na stanici B (`/spawnitem` ako záloha), vráť sa na A, odovzdaj polovicu cez tlačidlo u obchodníka. Pixely pribudnú raz, karta ukáže „zostáva N“, `contributions` s menom. Do ~10 s terminál Trh: dôvod „−X % dodávka zo zmluvy“ na tom iteme. Log: `[SB2_CONTRACTS] claim ... granted`, `deliver ... accepted payout`.
5. (1 min) Odovzdaj zvyšok: `contract.completed`; po „Další den“ terminál Frakcie ukáže posun vplyvu vydavateľa s dôvodom; obchodník item zase predáva.
6. (1 min) Odolnosť: počas odovzdania (po potvrdení rezervácie) zavri hru cez správcu úloh; po spustení outbox dokončí doručenie, výplata prišla presne raz.
7. (1 min, co-op ak je druhý hráč) Obaja odovzdávajú naraz viac, než zostáva: súčet `granted` = zvyšok, nikto nestratil tovar bez platby.
8. Výsledky: `python3 tools/local_dev.py results` (počty zmlúv, vyplatené pixely, max trvanie denného kroku < 1 ms navyše).

---

## 16. Implementácia v0.5 (2026-12-31) a odchýlky od návrhu

Kód: `mod/configs/sb2_contracts.config`, `mod/scripts/sb2_contract_{config,state,board,claims,view,host,client,player}.lua`, záložka Zakázky v `sb2_market`, testy `mod/tests/sb2_contract_test.lua`. Bez zmeny enginu.

| # | Návrh | Implementované | Dôvod |
|---|---|---|---|
| 1 | trigger `price_index` nad novými poľami `category_price` / `category_reason` (3.1, 3.2) | trigger `shortage`: availability `category_snapshot[c] <= max_level` (default 0,5); polia indexu nevznikli | KI-021 je opravené (`economy-system.md` 2.5), availability je jediný signál nedostatku. 0,5 preto, že bežný dovoz bez konvojov sa ustáli okolo 0,55 (potraviny 0,15) |
| 2 | `limits.max_snapshot_age_days` | zrušené; stačí, že stanica už dostala doručenie (`snapshot_day`) | availability počíta universe strana každý deň |
| 3 | `pi` = cenový index | `pi = priceFactor(level)` zo `sb2_supply`, pri blokáde navyše × (1 + `blockade_price_modifier`) | dôsledok bodu 1; `ref_price` je odhad ceny, nie cena z konkrétneho trhu |
| 4 | `why.key` `blockade_price`, `convoy_departure`, `price_high` | `shortage`, `shortage_blockade`, `blockade`, `test` | dôsledok bodu 1 |
| 5 | pane `sb2_contracts` + tlačidlo v okne obchodníka (F15) | iba záložka terminálu `sb2_market`; odovzdanie na stanici, kde terminál stojí | F15 je samostatná úloha |
| 6 | zoradenie podľa vzdialenosti, filter „iba táto stanica“, posuvník počtu | stanica terminálu prvá, potom podľa termínu; odovzdáva sa maximum, čo hráč má | menší rez |
| 7 | zrkadlo `k/` ako zdroj zoznamu | kľúče `k/<id>` sa publikujú, záložka číta `sb2.universe.contracts` | plné dáta (dôvod, efekty, konvoje) bez druhej cesty |
| 8 | `contract.why` klik otvorí Deník | nie je | menší rez |
| 9 | okamžité relay hello po dodaní (4.3 krok 12) | nie je, cena sa prejaví pri ďalšom hello (do 30 s) | menší rez |
| 10 | `contractQuote` | nie je | otázka 2: stačí skrytie itemu |
| 11 | dedupe `claim_id` + `report_id`, kruh 512 | dedupe podľa `claim_id` (report_id = uuid:claim_id, teda to isté), kruh 256 s výplatou; navyše každá zmluva drží `delivered` (claim_id → výplata, max `limits.delivered_per_contract` = 64 vrátane aktívnych claimov, potom `nothing_left`), maže sa so zmluvou | strop 64 KiB; neskorý retry po pretočení kruhu sa nezaúčtuje druhýkrát |
| 12 | obchodník item vždy skryje | ak by ponuka ostala prázdna, neskryje nič | engine nemusí zniesť prázdny zoznam |

Stanica sa po vypísaní alebo dokončení zmluvy dozvie nový `contract_watch` cez `known_stations[].contract_rev` / `contract_ack` (doručenie aj bez inbox eventov).

Neoverené v hre: `root.itemConfig` v universe skriptovom kontexte (bez FU ceny sa zmluva nevypíše a log to povie), `player.hasCountOfItem` / `consumeItem` z ScriptPane.

## Status

- **Verzia**: v1, otázky rozhodnuté (2026-12-31)
- **Dátum**: 2026-12-31
- **Fáza**: v0.5 jadro implementované (sekcia 16), čaká na in-game test; v0.5+ až v2.0+ iba náčrt
- **Cieľová release**: v0.5, po overení hlavnej slučky v hre (brzda z `CLAUDE.md`)
- **Závislosti**: universe host (F2), zrkadlo (F4), Event Log, hook-inbox DPS, FIS `applyExternal`, merchant hook, **nová engine zmena F15** (tlačidlo modu v okne obchodníka)
- **Súvisiace docs**: `docs/roadmap.md` (02), `docs/economy-system.md`, `docs/trade-flow-v01.md`, `docs/player-trade-loop.md`, `docs/auto-stations.md`, `docs/event-log.md`, `docs/bounty-integration.md`, `docs/influence-system.md`, `docs/coop-mirror.md`, `docs/engine-fork.md`, `docs/planned-features-analysis.md` (02, 05, 18)
