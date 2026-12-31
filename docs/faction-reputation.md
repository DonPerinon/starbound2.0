# Reputácia hráča u frakcií (`sb2_reputation`) – Design Document (feature 05 Faction Standing & Perks, v0.5)

Každý hráč má u každej frakcie číslo od −1000 do +1000 a z neho úroveň s menom („Ctený u Floranov“). Číslo sa hýbe iba z vecí, ktoré mod už vidí (obchod, zmluvy, frakčné zákazky, velitelia, zabitie NPC na stanici), a každý pohyb má vetu „prečo“. Úroveň mení ceny u obchodníkov frakcie (riadok dôvodu „−6 % reputácia: Ctený u Floranov“), prístup k tovaru, zmluvy a odmietnutie obchodu. Je to druhý nápad v poradí po zmluvách (`docs/roadmap.md`, blok nápadov 2026-12-31, „top 2“).

Inšpirácia: EVE (standing ako číslo s tiermi, ktoré otvára agentov), X4 (rank s menom, zľavy v dokoch, nepriateľ odmietne dokovanie), Stellaris (každý modifikátor názoru má riadok s dôvodom a pomaly vyhasína).

Súvisiace: `docs/influence-system.md` (frakcie, sféry, blokády, vojny, R1–R6, `applyExternal`), `docs/economy-system.md` (dôvody cien, hook-inbox), `docs/player-trade-loop.md` (TradeReport s menom a uuid hráča, F13), `docs/delivery-contracts.md` (zmluvy, `contributions`, vydavateľ), `docs/bounty-integration.md` (frakčné zákazky, report s uuid), `docs/bosses.md` (veliteľ vojny), `docs/raids.md` (`hostility`, otázka 1), `docs/gang-networks.md` (patrón gangu), `docs/event-log.md`, `docs/coop-mirror.md`, `docs/terminal-ui.md`, `docs/engine-fork.md`, `docs/planned-features-analysis.md` (05, 12, 14, 17, 19).

## Out of scope tohto dokumentu

- **Clá a embargá ako akcia frakcie** (12 Tariffs & Embargoes). Tu je iba prirážka podľa úrovne hráča; sadzbu cla, ktorú frakcia vyhlási vo svojej sfére, a jej zníženie reputáciou rieši 12.
- **Hľadanosť a lovci odmien na hráča** (19 Wanted Level). Doc definuje, kedy frakcia hráča „vyhlási“ (úroveň Úhlavný nepriateľ) a aké dáta 19 dostane; NPC lovci, hliadky a zákaz dokovania sú v1.0.
- **Prepady konvojov, licencie, diplomacia** (06, 14, 17): iba rezervované zdroje zmien.
- **Peacekeepers** ako frakcia so standingom. Ostávajú neutrálna inštitúcia s vanilla rankom `bountyPoints` (rozhodnutie bounty doc 11, otázka 2).
- Reputácia NPC frakcií **medzi sebou** (inter-faction memory, v2.0+).
- Zmena vanilla/FU balansu, quest generátor, PvP.

---

## 1. Ciele

| Cieľ | Princíp |
|---|---|
| Hráč vidí u každej frakcie číslo, úroveň s menom, posledné zmeny s dôvodom a to, čo mu ďalšia úroveň dá | Transparent depth |
| Každý efekt reputácie je riadok s dôvodom: v okne obchodníka, v termináli, v karte zmluvy | Transparent depth |
| Reputácia vzniká iba z udalostí, ktoré mod už spoľahlivo deteguje (TradeReport, zmluvy, bounty reporty, F12 smrti); žiadne odhady | No silent failures |
| Predaj paliva a zbraní nepriateľovi frakcie bolí u frakcie, pomoc obeti blokády sa oplatí u obete aj „bolí“ u blokujúceho | Emergent storytelling: hráč si vyberá stranu obchodom, nie dialógom |
| Nič z vanilla ani FU sa neprepisuje; vanilla rank Peacekeeperov, vzťahy NPC z questov a reakcia stráží na krádež ostávajú | FU compatibility first |
| Co-op: každý hráč má vlastnú reputáciu, skupina nesie časť následkov spolu | SP-first, co-op compatible |
| Zmena reputácie O(1), denný krok O(hráči × frakcie), stav ≤ 32 KiB | Performance |
| Stupne, zdroje, stropy, efekty sú JSON so `schema_version`; extension mod pridá zdroj alebo zmení váhy bez Lua | Data-driven |

**Nie je cieľom v0.5:** perky ako nové itemy, lovci odmien na hráča, nájazdy podľa reputácie, reputácia za prepad konvoja, rozdielne váhy podľa osobnosti frakcie (v1.0).

---

## 2. Čo už existuje (vanilla, FU, náš mod)

### 2.1 Vanilla a FU (grep 2026-12-31 v `C:\Users\rasti\sb_vanilla_unpacked` a `C:\Users\rasti\fu_unpacked`)

| Čo | Kde | Je to reputácia u frakcie? | Záver |
|---|---|---|---|
| Rank lovca odmien `bountyPoints` (0 / 115 / 330 / 760 / 1620) | `interface/scripted/bountyboard/bountyboardgui.lua:300, 521`, `quests/bounty/assignment.config`, `scripts/player/playerbounty.lua:80` | nie, postup u Peacekeeperov (inštitúcia, nie frakcia vplyvu) | nečítame, nepíšeme; Peacekeepers mimo tohto systému |
| Vzťahy NPC z generovaných questov (`Likes`, `Offended`, `Scared`… medzi `uniqueId` NPC) | `scripts/relationships.lua`, `scripts/questgen/relations.lua` | nie, lokálne v `storage` jednotlivého NPC, slúžia quest generátoru | nedotýkame sa |
| Reakcia stráží na krádež a útok v osade (`attackthief`, `accuse`) | `behaviors/npc/attackthief.behavior`, `behaviors/npc/accuse.behavior` | nie, okamžitá a lokálna, bez pamäte | ostáva; naša reputácia ju nemení ani nevyvoláva |
| Peacekeeper obchod za `peacecredit` (FU reward bagy) | `fu_unpacked/recipes/peacekeeperstore/*` | nie | nedotýkame sa |
| „Reputation“ v textoch | iba flavor (kódexy, `bountyassignment.questtemplate`, FU quest `shiprepair` „Rebuilding Reputations“) | nie | – |
| FU player properties (`mechUnlocked`, `fu_recheckResearch`, `metaGUISettings`) | `fu_unpacked/scripts/deployment/`, `zb/` | nie | – |

**Záver:** ani vanilla, ani FU nemá reputáciu u frakcií. Feature 05 nič neduplikuje; jediná vec, ktorú treba strážiť, je, aby sa nemiešala s vanilla rankom Peacekeeperov (rôzne mená, rôzne miesto v UI, žiadny zápis do `bountyPoints`).

### 2.2 Náš mod (čo reputácia použije)

| Súčasť | Čo dáva reputácii |
|---|---|
| `sb2_faction_state` (`sphereOwner`, `activeEvents`, `factions[*].at_war_with`, `reconcile`) | kto stanicu drží, kto koho blokuje, kto je s kým vo vojne, retired frakcie |
| TradeReport v1 (`sb2_trade_report`, F13) | každý obchod s `player = { name, uuid }`, `station_id`, riadky `{ item, count, total }` v pixeloch; dnes iba sledované itemy |
| Agent stanice (`sb2_station_agent.handleTrade`) | jediný zapisovateľ market stavu; dedupe `report_id`, denný strop na hráča |
| Zmluvy (`sb2_contract_*`) | vydavateľ, `contributions` (dnes podľa **mena**), uzavretie zmluvy v dennom kroku |
| Bounty (`sb2_bounty_*`) | report so `player` uuid, frakčné zákazky `blockade_captain`, `war_raider` (+ `war_commander` z bosses doc) |
| F12 `entityDeath` (`sb2_world_deaths`, `sb2_boss_death`) | `entityType`, `typeName`, `worldId`, `killerType`, `killerUniqueId` |
| `sb2_economy_day` (`ctx.bounty`, `ctx.contracts` before/afterFaction) | miesto pre denný krok reputácie |
| Event Log, zrkadlo F4, hook-inbox / delivery | zápis zmien úrovne, zdieľanie s klientmi, prenos úrovní na svet stanice |
| Merchant hook (`sb2_merchant_glue`, F1 `sellPrices` + `priceReason`) | miesto pre per-hráč prirážku/zľavu a dôvod |

---

## 3. Stupnica a úrovne

### 3.1 Číslo

`standing[uuid][faction] ∈ [−1000, +1000]`, celé číslo. Celé čísla preto, lebo sa zobrazujú (UI „−320“) a delty v configu sú čitateľné („+40 za zmluvu“). Štart je 0 u všetkých frakcií, s výnimkou **domovskej frakcie rasy hráča** (`home_races` v `sb2_factions.config`): `start_home_race` = +100 (Dôveryhodný na hrane). Otvorená otázka 10.

### 3.2 Úrovne

| # | Id (`rep.tier.<id>`) | SK meno | EN | Rozsah | Hysteréza pri páde |
|---|---|---|---|---|---|
| 1 | `nemesis` | Úhlavný nepriateľ | Nemesis | ≤ −700 | – |
| 2 | `hostile` | Nepriateľ | Hostile | −699 … −300 | návrat na Podozrivý až nad −280 |
| 3 | `suspect` | Podozrivý | Suspect | −299 … −100 | návrat na Neutrálny až nad −80 |
| 4 | `neutral` | Neutrálny | Neutral | −99 … +99 | – |
| 5 | `trusted` | Dôveryhodný | Trusted | +100 … +299 | pád na Neutrálny až pod +80 |
| 6 | `honored` | Ctený | Honored | +300 … +699 | pád na Dôveryhodný až pod +280 |
| 7 | `ally` | Spojenec | Ally | ≥ +700 | pád na Ctený až pod +680 |

Hysteréza (`tier_hysteresis` = 20) zabráni blikaniu úrovne, keď decay a obchod hýbu číslom okolo hranice. Hranice a mená sú v configu; validácia vyžaduje zoradené, neprekrývajúce sa rozsahy, ktoré pokrývajú celú stupnicu.

### 3.3 Čo každá úroveň dáva (v0.5)

| Úroveň | Ceny u obchodníkov frakcie | Obchod | Zmluvy vydané frakciou | Iné (neskôr) |
|---|---|---|---|---|
| Úhlavný nepriateľ | – | **odmietnutie** všetkého obchodu | nedostupné (`claim` odmietnutý) | v1.0: frakcia vypíše odmenu na hráča (19), nájazdy (08) |
| Nepriateľ | +15 % nákup, −15 % výkup („clo“) | nepredá **strategický tovar** (palivo, zbrane, 4.3) | nedostupné | v1.0: hliadky v sfére (19) |
| Podozrivý | +5 % / −5 % | normálny | dostupné, bez bonusu | – |
| Neutrálny | 0 | normálny | dostupné | – |
| Dôveryhodný | −3 % / +3 % | normálny | +3 % k výplate | – |
| Ctený | −6 % / +6 % | normálny + frakčná ponuka (v0.5+, 6.3) | +6 % k výplate | v0.5+: exkluzívne zmluvy |
| Spojenec | −10 % / +10 % | normálny + frakčná ponuka | +10 % k výplate | v1.0: spojenec pri nájazde (`raids.md` 8.4), licencia (14) |

„Obchodník frakcie“ = obchodník na stanici, kde je frakcia **vlastníkom sféry** (`sphereOwner`, vplyv ≥ `sphere_threshold`). Na neutrálnej stanici reputácia ceny nemení. Žiadne škálovanie podľa sily vplyvu: hráč má vidieť jedno číslo, nie súčin.

---

## 4. Čo mení reputáciu

### 4.1 Zdroje (v0.5)

Delty sú v bodoch stupnice, všetko v `sb2_reputation.config:sources`. „Strop zdroja“ = najvyššia hodnota, na ktorú daný zdroj vie reputáciu vytiahnuť (kladné zdroje); nad ním zdroj kladne nepôsobí a UI to povie.

| Id zdroja (`rep.src.<id>`) | Udalosť | Kto ju vidí | Komu a koľko | Denný strop (hráč × frakcia) | Strop zdroja |
|---|---|---|---|---|---|
| `trade` | čistý obchod (nákup aj predaj, 4.2) na stanici frakcie F | agent stanice → universe host | F: +1 za 1000 px čistého objemu | +10 | +299 (Dôveryhodný) |
| `strategic_sale` | **predaj** strategického tovaru (4.3) na stanici frakcie G, keď je G vo vojne s F | agent → host | F: −2 za 1000 px; G: +1 za 1000 px navyše k `trade` | F: −30; G: +10 | G: +299 |
| `blockade_run` | **predaj** sledovaného tovaru na stanici v systéme, ktorý F blokuje (vlastník stanice G) | agent → host | G: +3 za 1000 px; F: −3 za 1000 px | G: +25; F: −25 | G: +699 (Ctený) |
| `contract` | uzavretie zmluvy na dodávku (`completed`, `expired` s dodaním, `filled_by_convoy`) | contract host, denný krok | vydavateľ: +40 × podiel hráča (shortage_relief) / +60 × podiel (blockade_relief); blokujúca frakcia pri blockade_relief: −30 × podiel | +80 | +699 |
| `bounty_contract` | frakčná zákazka vyriešená hráčom (`blockade_captain`, `war_raider`, `war_commander`) | bounty host, denný krok (`apply_day`) | obeť / nepriateľ cieľa: +80; frakcia cieľa: −120 | +150 | +1000 |
| `npc_kill` | hráč zabil NPC na svete stanice frakcie F (F12, 4.4) | world skript → host | F: −40 za NPC | −200 | – |
| `amnesty` | mier R1 medzi F a frakciou, ktorej hráč v posledných 10 dňoch pomohol (kladná zmena) | FIS akcie v dennom kroku | F: +100, iba ak je hráč u F záporný, najviac na 0 | – | 0 |
| `fine` | hráč zaplatí pokutu (6.4) | terminál → host | F: + zaplatené body, najviac na −99 | +300 | −99 |
| `admin` | admin tlačidlo v termináli (test) | terminál | ľubovoľne | – | – |

Rezervované (bez kódu vo v0.5, iba id a i18n kľúč, aby sa schéma nemenila): `convoy_raid` (06/14, F −150, nepriateľ F +50), `raid_repelled` (08), `gang_capture` (27, patrón gangu −20), `envoy` (17), `marque` (14, −5/deň u cieľovej frakcie).

Vanilla bounty plagáty reputáciu **nemenia** (`species_affiliation` je vypnuté; politiku nesú iba frakčné zákazky, bounty doc 3.1). Summon bossovia tiež nie.

### 4.2 Obchod: čistý objem, nie obrat

Wash trading (kúpiť a hneď predať ten istý tovar na tej istej stanici) nesmie dávať reputáciu. Host vedie denný účet `ledger[uuid|station|item] = { b, s, credited }` (pixely nákupu, predaja a už započítaný čistý objem). Pri novom obchode:

```
net      = |b − s|
gain_px  = max(0, net − credited);  credited = max(credited, net)
delta    = floor(gain_px / px_per_point) (zvyšok sa nesie v účte do konca dňa)
```

Kúpa 40 konzerv za 2000 px a ich predaj tej istej stanici za 600 px dá čistý objem 1400 px = +1. Kúpa na stanici A a predaj na stanici B tej istej frakcie je skutočný obchod (arbitráž je zámer) a ráta sa na oboch. Účet sa nuluje s ekonomickým dňom, strop 512 kľúčov (nad ním sa obchody stále započítajú, ale bez nettingu, warn raz za deň).

### 4.3 Strategický tovar

Dnes TradeReport nesie iba **sledované** itemy (`sb2_economy_tags`); zbrane sledované nie sú a sledované ani nebudú (generované itemy s parametrami, nemajú zmysel v cenovom modeli). Preto:

| Skupina | Pravidlo (config `strategic`) | Zdroj dát |
|---|---|---|
| Palivo | `categories: ["fuel"]` (`liquidfuel`, `solidfuel`, `fu_hydrogen`, …) | existujúce riadky TradeReportu |
| Zbrane | `item_tags: ["weapon"]` (vanilla `itemTags: ["weapon", "ranged", …]`, FU používa rovnaké tagy) | **nové aditívne pole** `rep_lines` v TradeReporte: merchant glue pri predaji pridá riadky nesledovaných itemov s tagom zo zoznamu, `{ item, count, total, tag }`, max 8; tieto riadky nejdú do `applyTransaction` (žiadny tlak, žiadna cena) |

Medicína a potraviny nie sú strategické: predaj jedla obeti blokády je `blockade_run` (dobrý skutok), nie zásobovanie armády. Zoznam je data-driven (otvorená otázka 5).

### 4.4 Zabitie NPC na stanici (F12)

- World skript `sb2_world_deaths` dnes filtruje bossov. Pribudne druhý lacný filter: `entityType == "npc"` **a** `killerType == "player"` **a** svet je stanica ekonomiky (`sb2_auto_station` id alebo terminál). Ostatné smrti končia jedným porovnaním.
- Vylúčené typy (`npc_kill.exclude_types`): `bountytarget`, `gangmember`, `sb2_commander`, FU pirátske a nepriateľské typy, všetko s `baseType` hostile, ak to engine povie (F23). Bez F23 iba zoznam; otvorená otázka 7.
- Správa ide existujúcou cestou world → universe (`universe.sendOwnUniverseMessage`, vzor `sb2.universe.bossDeath`) ako `sb2.universe.repKill { v, report_id = "kill:<world>:<entity>:<time>", station_world, type_name, killer_uuid }`.
- Host určí vlastníka stanice (`sphereOwner`); bez vlastníka žiadna zmena.

### 4.5 Spoločné pravidlá výpočtu

Každá zmena prejde rovnakou funkciou `sb2_rep_rules.apply(state, change, cfg, day)`:

```
change = { id, uuid, name, faction, src, delta, params, cause_n }
1. dedupe: id v kruhu `applied` (512) → skip
2. frakcia neaktívna (retired / nie je v configu) → skip s info logom
3. kladná delta:
     delta *= tier_gain_mult[tier(v)]            -- klesajúce výnosy (4.6)
     delta  = min(delta, cap_left(uuid, F, src, day))
     delta  = min(delta, max(0, source_ceiling(src) − v))
4. záporná delta: iba denný strop zdroja (bez klesajúcich výnosov)
5. v = clamp(v + round(delta), −1000, 1000); last_change_day = day
6. podiel skupiny (5.2) pre ostatných aktívnych hráčov
7. záznam do histórie hráča (zlúčenie s rovnakým (deň, F, src, stanica)), nová úroveň s hysterézou
8. zmena úrovne → udalosť denníka `rep.tier_changed` (7.2)
```

Zmeny, ktoré prídu mimo denného kroku (obchod, zabitie, pokuta), sa aplikujú **hneď** s dňom `economy_last_day`, aby hráč videl efekt pri ďalšom otvorení terminálu. Zmeny z denného kroku (zmluvy, bounty, amnestia) a decay sa aplikujú v kroku reputácie (8.1). Reputácia nie je vstupom FIS, takže okamžitý zápis neohrozuje determinizmus frakčnej AI.

### 4.6 Proti zneužitiu

| Zneužitie | Ochrana |
|---|---|
| Kúpiť a predať to isté na jednej stanici dookola | čistý objem (4.2) |
| Obchodom vyšplhať na Spojenca | strop zdroja `trade` +299; Ctený a Spojenec iba zo zmlúv, zákaziek a blokád |
| Farmenie zmlúv / blokád v jeden deň | denné stropy na (hráč, frakcia, zdroj) + celkový denný strop kladných zmien `daily_positive_cap` = +150 na frakciu |
| Rýchly rast na vysokej úrovni | `tier_gain_mult`: Neutrálny až Dôveryhodný ×1.0, Ctený ×0.6, Spojenec ×0.3; UI ukáže „na úrovni Ctený získavaš 60 %“ |
| Jeden hráč v co-ope farmí, ostatní profitujú | podiel skupiny je iba `party_share` (25 %) a nepočíta sa do stropov príjemcu, ale rešpektuje strop zdroja |
| Pokuta ako nákup reputácie | pokuta zvedie najviac na −99 (Neutrálny), nikdy nad |
| Opakovaný report (retry, reštart) | dedupe podľa id zmeny (`trade:<report_id>`, `contract:<id>:<uuid>`, `bounty:<report_id>`, `kill:<…>`) v kruhu `applied` |
| Zabitie NPC, ktoré hráča napadlo | v0.5 sa nerozlišuje (vanilla NPC na staniciach útočia iba po provokácii); F23 + `exclude_types`; strop −200/deň |
| Klamanie klienta | trust-based co-op (vision.md), host overuje tvar a stropy, nie pravdivosť |

---

## 5. Co-op: osobná reputácia s podielom skupiny (odporúčanie)

### 5.1 Možnosti

| Model | Za | Proti |
|---|---|---|
| A. Iba osobná (per hráč) | role v skupine (jeden pašerák, druhý diplomat), každý vidí svoje ceny; zodpovedá tomu, čo engine vie (uuid v obchode, zmluve, bounty) | činy jedného hráča nemajú dopad na ostatných, frakcia „nevidí“ partiu; nájazdy (08) potrebujú číslo skupiny |
| B. Iba spoločná (jedna hodnota pre skupinu) | jednoduché, jedno číslo pre nájazdy, konzistentné s `raids.md` 4.1 | pirátstvo jedného zničí ceny všetkým; žiadne role; v hre s 30 s eventual consistency spory „kto nám to pokazil“ |
| **C. Osobná + podiel skupiny** | osobná reputácia je pravda (ceny, prístup, zmluvy); každá zmena sa prenesie na ostatných aktívnych hráčov skupiny z `party_share` (25 %); skupinové efekty čítajú priemer | o trochu zložitejšie; potrebuje zoznam „aktívnych“ hráčov |

**Odporúčanie: C.** Dôvody: (1) primárny používateľ je skupinka kamarátov, kde role a „ty si nám to pokazil“ sú zábava, nie problém; (2) frakcia vidí loď a partiu, nie jednotlivca, takže časť následkov má niesť skupina (zhoda s duchom `raids.md` 4.1); (3) všetky zdroje v0.5 už nesú uuid hráča, takže osobná reputácia nevyžaduje nič nové; (4) `party_share` je jeden knob: 0 = model A, 1 = model B, autor môže prepnúť bez kódu.

### 5.2 Pravidlá

- **Aktívny hráč skupiny** = má záznam v stave a `seen_day ≥ day − active_window_days` (7). Hráč, ktorý sa pripojí neskôr, dostane štart (3.1) a nezdedí minulé podiely.
- Podiel: `round(delta_po_krokoch_3–4 × party_share)`, nepočíta sa do denných stropov príjemcu, rešpektuje strop zdroja a hysterézu; v histórii príjemcu má riadok „Gamma: predaj paliva Floranom (podiel skupiny 25 %)“.
- **Reputácia skupiny** (pre skupinové efekty) = priemer osobných hodnôt aktívnych hráčov, zaokrúhlený. Používa ju v1.0: nájazdy (`hostility[F] = max(0, −group[F]) / 1000`, odpoveď na `raids.md` otázku 1), spojenci pri nájazde (`ally_standing_min` 0.3 → group ≥ +300).
- Ceny, odmietnutie a zmluvy sú vždy **osobné**: dvaja hráči pri jednom obchodníkovi môžu vidieť iné ceny, každý s vlastným riadkom dôvodu.
- Terminál ukazuje aj reputáciu ostatných hráčov skupiny (trust-based, otvorená otázka 11).

### 5.3 Identita

Kľúč je uuid hráča (`player.uniqueId()`, F13 v TradeReporte, `killerUniqueId` v F12, `player` v bounty a zmluvách); meno je iba na zobrazenie a aktualizuje sa pri každej zmene. Zmena bez uuid (vanilla engine bez F13, `"?"`) sa **nezapíše** a ide warn raz za session; reputácia je funkcia forku. Zmluvy dnes ukladajú `contributions` podľa mena; pribudne aditívne pole `contrib_uuid = { [uuid] = count }` (bez bumpu schémy), ktoré reputácia číta.

---

## 6. Efekty

### 6.1 Cena ako riadok dôvodu

- Merchant hook pri interakcii zistí hráča (`args.sourceId` → `world.entityUniqueId`, predpoklad P1) a jeho úroveň u vlastníka stanice z market stavu (`rep_tiers`, 8.3). Násobok aplikuje **na konečnú cenu** po DPS, v pohľade daného hráča; do market stavu, tlaku ani cenového indexu sa nezapisuje nič.
- Nákup: `final_buy = dps_buy × (1 + m_buy[tier])`; výkup: `final_sell = dps_sell × (1 + m_sell[tier])`. Invariant `final_sell ≤ final_buy × max_sell_ratio` (0.9) pre každý item, aby Spojenec nemal nekonečnú slučku nákup → predaj; pri porušení sa výkup oreže a warn raz za item.
- Riadok dôvodu (F1 `priceReason`, terminál): `reason.reputation` = „−6 % reputácia: Ctený u Floranov“, „+15 % clo: Nepriateľ Apexov“. Riadok je posledný v rozpade ceny, nie zlúčený s DPS dôvodmi.
- Cache snapshotu ostáva per stanica; per hráč sa iba prenásobí (≤ 7 variantov podľa úrovne), žiadny nový prepočet DPS.

### 6.2 Odmietnutie a strategický tovar

| Úroveň | Správanie obchodníka | Čo hráč vidí |
|---|---|---|
| Úhlavný nepriateľ | interakcia neotvorí obchod; vráti popup / dialóg (`ShowPopup` pri objektoch, rádio správa pri NPC, P2) | „Florani s vami neobchodujú (Úhlavný nepriateľ, −812). Pokutu zaplatíte v termináli.“ |
| Nepriateľ | strategické itemy (4.3) chýbajú v ponuke; výkup strategických itemov odmietne (hook ich vynechá zo `sellPrices`, predaj za 0 nejde) | riadok terminálu „Nepredajú: palivo, zbrane (Nepriateľ)“ |
| ostatné | normálne | – |

Ak by ponuka ostala prázdna, obchodník ju neskryje celú (rovnaké pravidlo ako zmluvy, `delivery-contracts.md` 16 bod 12) a odmietne interakciu popupom.

### 6.3 Zmluvy

- `contractClaim` od hráča s úrovňou Nepriateľ a horšou u vydavateľa: `{ ok = false, reason = "standing" }`; karta zmluvy ukáže „Vydavateľ vám nedôveruje (Nepriateľ)“.
- Bonus k výplate podľa úrovne u vydavateľa (`contract_bonus`): počíta sa pri `contractDeliver` ako samostatný riadok `payout_bonus`, `unit_reward` zmluvy ostáva zmrazený. Karta ukáže „56 px/ks + 6 % reputácia“.
- Predpoveď efektu na karte dostane riadok „reputácia Floranov +24 (váš podiel 60 %)“ a pri blockade_relief „Apexovia −18“.
- v0.5+: exkluzívne zmluvy (`min_tier` v šablóne zmluvy, napr. vojnové zásobovanie `war_supply` iba pre Cteného).
- v0.5+ **frakčná ponuka**: `perk_stock[faction][tier] = [itemy]` (existujúce vanilla/FU itemy), merchant hook ich pridá do ponuky na staniciach frakcie. Default prázdne, naplní autor; nič sa nevytvára ani neprepisuje.

### 6.4 Pokuta (cesta späť)

- V termináli (záložka Frakcie, detail frakcie) tlačidlo „Zaplatiť pokutu“ pre úroveň Podozrivý a horšiu. Cena: `fine_px_per_point` (25 px) × body do −99 × násobok úrovne (`fine_tier_mult`: Podozrivý 1, Nepriateľ 1.5, Úhlavný 3), najviac `fine_max_points_per_day` (+300) na frakciu a deň.
- Protokol ako odovzdanie zmluvy: `sb2.universe.repFineQuote` → pane zapíše outbox → `player.consumeCurrency("money", n)` (pixely sú mena, nie predmet; tak platí aj FU) → `sb2.universe.repFinePay { claim_id }` s retry; host dedupe podľa `claim_id`. Hráč nikdy nestratí pixely bez bodov potichu.
- Príklad: −520 → −99 = 421 bodov, strop 300 → zaplatí 300 × 25 × 1.5 = 11 250 px, výsledok −220 (Podozrivý).

### 6.5 Neskôr (rozhranie, bez kódu vo v0.5)

| Feature | Čo číta z reputácie | Verzia |
|---|---|---|
| 12 Tariffs & Embargoes | sadzba cla × `tariff_mult[tier]` (Spojenec 0, Ctený 0.5, Nepriateľ 2); embargo odmietne aj Podozrivého | v0.5+ |
| 19 Wanted Level | prechod na Úhlavného nepriateľa = „wanted“ u frakcie; ponuka na hráča (bounty doc 8, PvE), hliadky, zákaz doku | v1.0 |
| 08 Raids | `hostility[F]` = `max(0, −group[F]) / 1000` namiesto vlastného čísla; vstupy z `raids.md` 4.1 sa stanú zdrojmi reputácie (`bounty_contract` −120 ≈ +0.12 hostility) | v1.0 |
| 27 Gangs | zajatie člena gangu s patrónom F: F −20 (`gang_capture`) | v0.5+ (po 27) |
| 14 Letters of Marque | licenciu vydá iba Ctený a vyšší; −5/deň u cieľa | v1.0 |
| 17 Diplomatic Envoy | reputácia je faktor skóre ponuky | v1.0 |
| Personality (v1.0) | váhy zdrojov podľa osobnosti (`personality_weights`: Trader ×1.5 `trade`, Aggressor ×1.5 `bounty_contract`, Isolationist decay ×0.5) | v1.0 |

---

## 7. Zobrazenie

### 7.1 Terminál, záložka Frakcie

Nová sekcia so štítkom **REPUTÁCIA** (vzor štítkov SYSTÉMY / BLOKÁDY / VÁLKY v `sb2_faction_panel.toRows`), pred SYSTÉMY. Riadok na frakciu, zoradené podľa vlastnej hodnoty zostupne:

```
REPUTÁCIA   Florani   Ctený        +412  ▲ +14 dnes   ceny −6 % · zmluvy +6 %
            Apexovia  Nepriateľ    −355  ▼ −30 dnes   clo +15 % · nepredajú palivo, zbrane
            Ľudia     Neutrálny     +12              –
```

Detail vybranej frakcie (dva riadky textu + zoznam):

```
Florani: Ctený (+412). Ďalšia úroveň Spojenec od +700: ceny −10 %, zmluvy +10 %.
Vyhasína o 9 bodov/deň po 3 dňoch bez zmeny. Na úrovni Ctený získavaš 60 %. Obchod: strop zdroja +299 dosiahnutý.
  deň 147  +14  zmluva Fenrir Hub (Obväz, váš podiel 60 %, Ctený ×0,6) → Deník #1851
  deň 147   +6  blokáda Apexov: predaj na Fenrir Hub (3 obchody)
  deň 146   −3  Gamma: predaj paliva Apexom (podiel skupiny 25 %)
  deň 145  +80  zákazka: kapitán blokády zajatý                        → Deník #1822
Skupina: Gamma +390 (Ctený), Miro +120 (Dôveryhodný)          [Zaplatiť pokutu] (iba pri ≤ Podozrivý)
```

- História = kruh zmien hráča (8.2), nie denník; riadky z rovnakého dňa, frakcie, zdroja a stanice sú zlúčené.
- „→ Deník #n“ iba pri zmenách s `cause_n` (zmluva, zákazka, veliteľ).
- Admin: tlačidlo „Reputácia ±100“ pre vybranú frakciu (zdroj `admin`), rovnaká kontrola ako Seed demo.

### 7.2 Denník udalostí (`sb2_event_types.config`, blok `// reputation`)

Jednotlivé zmeny sa **nelogujú** (obchod by zaplavil denník); logujú sa iba zmeny úrovne a pokuty.

| `t` | `s` | `p` | `sub` | Príčiny `c` |
|---|---|---|---|---|
| `rep.tier_changed` | 2; 3 pri vstupe do `nemesis` alebo `ally` | `player`, `faction`, `tier` (`lang:rep.tier`), `from` (`lang:rep.tier`), `value` (number), `src` (`lang:rep.src`) | `pl:<meno>`, `fac:<f>` | `cause_n` zmeny, ktorá úroveň prekročila (zmluva, zákazka, veliteľ), max 1 |
| `rep.fine_paid` | 1 | `player`, `faction`, `points`, `px` | `pl:`, `fac:` | – |

Veta `event.rep.tier_changed`: „Gamma je teraz u Floranov Ctený (+302, zmluva na dodávku).“ Strop: `rep.tier_changed` najviac raz za (hráč, frakcia, deň); hysteréza robí opakovanie zriedkavým. Kronika (23) tak spojí „blokáda → zmluva → Gamma Ctený u Floranov“.

### 7.3 Okno obchodníka a karta zmluvy

Riadok dôvodu ceny (6.1), popup odmietnutia (6.2), riadok bonusu a predpovede na karte zmluvy (6.3). Nič iné v okne obchodníka nepribúda (bez F15 tlačidla; F15 neskôr môže otvoriť ten istý detail).

---

## 8. Dátové štruktúry

### 8.1 Config `mod/configs/sb2_reputation.config` (schema 1)

```json
{
  "schema_version": 1,
  "enabled": true,
  "scale": { "min": -1000, "max": 1000, "start": 0, "start_home_race": 100 },
  "tiers": [
    { "id": "nemesis", "min": -1000, "max": -700 },
    { "id": "hostile", "min": -699,  "max": -300 },
    { "id": "suspect", "min": -299,  "max": -100 },
    { "id": "neutral", "min": -99,   "max": 99 },
    { "id": "trusted", "min": 100,   "max": 299 },
    { "id": "honored", "min": 300,   "max": 699 },
    { "id": "ally",    "min": 700,   "max": 1000 }
  ],
  "tier_hysteresis": 20,
  "tier_gain_mult": { "honored": 0.6, "ally": 0.3 },
  "decay": { "grace_days": 3, "positive_pct": 0.02, "negative_pct": 0.01, "min_step": 1 },
  "party": { "party_share": 0.25, "active_window_days": 7 },
  "daily_positive_cap": 150,
  "sources": {
    "trade":           { "px_per_point": 1000, "per_point": 1, "daily_cap": 10, "ceiling": 299 },
    "strategic_sale":  { "px_per_point": 1000, "enemy_per_point": -2, "owner_per_point": 1, "daily_cap_enemy": -30, "daily_cap_owner": 10, "ceiling": 299 },
    "blockade_run":    { "px_per_point": 1000, "owner_per_point": 3, "blockader_per_point": -3, "daily_cap_owner": 25, "daily_cap_blockader": -25, "ceiling": 699 },
    "contract":        { "by_template": { "shortage_relief": { "issuer": 40 }, "blockade_relief": { "issuer": 60, "blockader": -30 } }, "daily_cap": 80, "ceiling": 699 },
    "bounty_contract": { "beneficiary": 80, "target_faction": -120, "daily_cap": 150, "ceiling": 1000 },
    "npc_kill":        { "per_kill": -40, "daily_cap": -200, "exclude_types": ["bountytarget", "gangmember", "sb2_commander"] },
    "amnesty":         { "points": 100, "helped_window_days": 10 },
    "fine":            { "px_per_point": 25, "tier_mult": { "suspect": 1.0, "hostile": 1.5, "nemesis": 3.0 }, "max_points_per_day": 300, "target": -99 }
  },
  "strategic": { "categories": ["fuel"], "item_tags": ["weapon"], "max_rep_lines": 8 },
  "effects": {
    "price":  { "nemesis": null, "hostile": 0.15, "suspect": 0.05, "neutral": 0, "trusted": -0.03, "honored": -0.06, "ally": -0.10 },
    "max_sell_ratio": 0.9,
    "refuse_all": ["nemesis"],
    "refuse_strategic": ["hostile"],
    "contract_claim_min_tier": "suspect",
    "contract_bonus": { "trusted": 0.03, "honored": 0.06, "ally": 0.10 },
    "perk_stock": {}
  },
  "limits": { "history_per_player": 12, "applied_ring": 512, "ledger_max_keys": 512, "max_players": 16, "state_max_bytes": 32768 }
}
```

- `effects.price[tier]` je prirážka nákupu; výkup sa posúva opačne o rovnaké percento. `null` = obchod odmietnutý.
- Rezervované kľúče `personality_weights`, `tariff_mult` (v1.0, 12) validácia pripúšťa a ignoruje.
- Validácia pri init: zoradené a súvislé tiers, známe id v mapách, `ceiling` v stupnici, kladné `px_per_point`, `0 ≤ party_share ≤ 1`. Chyba pomenuje pole, reputácia sa nespustí (ceny bez reputačného riadku, zvyšok modu beží).
- Extension mod pridá zdroj JSON patchom (`add /sources/<id>`) a i18n kľúč `rep.src.<id>`; Lua hook pre vlastný zdroj až vo v1.0 (`onReputationChange`, MODDING).

### 8.2 Universe stav `sb2_reputation_state` (schema 1)

Kľúč `sb2/universe/sb2_reputation_state` v hlavnom mod storage (vedľa `sb2_contract_state`, `sb2_bounty_state`). Vlastník je universe host, jediný zapisovateľ `sb2_rep_host`.

```json
{
  "schema_version": 1,
  "day": 147,
  "players": {
    "9f3c2a…": {
      "name": "Gamma", "seen": 147, "race": "floran",
      "r": { "floran": { "v": 412, "t": "honored", "lc": 147 }, "apex": { "v": -355, "t": "hostile", "lc": 147 } },
      "h": [ { "d": 147, "f": "floran", "dv": 14, "src": "contract", "st": "fenrir_hub", "x": "bandage", "sh": 0.6, "n": 1851 },
             { "d": 146, "f": "apex", "dv": -3, "src": "strategic_sale", "by": "Miro", "party": true } ],
      "daily": { "day": 147, "g": { "floran|trade": 7, "floran|contract": 14, "floran|*": 21, "apex|strategic_sale": -30 } },
      "carry": { "floran|trade": 420 }
    }
  },
  "ledger": { "day": 147, "k": { "9f3c2a…|fenrir_hub|liquidfuel": [2000, 600, 1400] } },
  "helped": { "9f3c2a…|floran": 147 },
  "applied": ["trade:w12:e44:183", "contract:ct_0030:9f3c2a…"],
  "stats": { "changes": 812, "tier_changes": 9, "fines_px": 11250, "skipped_no_uuid": 3 },
  "migration_history": []
}
```

| Pole | Účel |
|---|---|
| `players[uuid].r[f]` | hodnota `v`, úroveň `t` (s hysterézou, preto uložená), deň poslednej zmeny `lc` (pre grace decay) |
| `players[uuid].h` | kruh posledných `history_per_player` (12) zlúčených zmien naprieč frakciami; `n` = odkaz do denníka |
| `daily`, `carry` | denné stropy a zvyšky pixelov pod `px_per_point`; nulujú sa s dňom |
| `ledger` | čistý objem obchodu (4.2), iba aktuálny deň |
| `helped` | posledný deň kladnej zmeny hráča u frakcie (pre `amnesty` pri mieri jej nepriateľa) |
| `applied` | dedupe id zmien (512) |

**Rozpočet:** hráč ~1,2 KB (10 frakcií × ~40 B + 12 × ~70 B histórie + daily), 8 hráčov ≈ 10 KB, ledger ≤ 512 × ~50 B (v praxi desiatky kľúčov), applied ≤ 512 × ~30 B ≈ 15 KB → typicky 12–20 KB, strop `state_max_bytes` 32 KiB (kontrola `sb2_storage.estimateJsonSize` pri flushi; nad stropom sa skráti `applied` na 256 a história neaktívnych hráčov, warn). Hráč neaktívny > 60 dní stratí históriu, nie hodnoty. Spolu s ostatnými universe stavmi ostáva rezerva v rozpočte `event-log.md` 5.4.

### 8.3 Aditívne polia v existujúcich schémach (bez bumpu)

| Kde | Pole | Účel |
|---|---|---|
| TradeReport v1 | `rep_lines = [{ item, count, total, tag }]` (max 8) | predaj nesledovaných strategických itemov (zbrane); agent ich ignoruje pri cenách |
| agent stanice → host | správa `sb2.universe.repTrade { v, report_id, station_id, player, lines, rep_lines }` po úspešnom `sb2_trade_report.apply` (orezané kusy už bez prebytku) | zdroj `trade`, `strategic_sale`, `blockade_run`; odoslanie s `max_pending` frontou agenta |
| delivery (`prepareDelivery`) | `rep_tiers = { owner = f, by_uuid = { [uuid] = tier } }` (iba hráči s úrovňou ≠ neutral u vlastníka, max 16) | merchant hook vie úroveň bez dotazu na hosta |
| market stav stanice | `rep_tiers` (kópia z doručenia, prepíše sa celé) | čítanie pri interakcii |
| zmluva (`sb2_contract_state.contracts[*]`) | `contrib_uuid = { [uuid] = count }` | podiel hráča pre zdroj `contract` |
| `contractDeliver` odpoveď | `payout_bonus`, `bonus_tier` | bonus podľa úrovne (6.3) |
| bounty `pending` záznam | `player_uuid` (už je v reporte, iba sa uloží) | zdroj `bounty_contract` |
| `ctx` `universeDay` | `reputation` s `afterFaction(day, universe, faction_state, applied, actions)` | denný krok (8.4) |

Zastaraná úroveň na svete stanice (do ďalšieho relay hello, ≤ 30 s, alebo kým hráč stanicu nenačíta) je akceptovaná eventual consistency; po zmene úrovne host označí stanice vlastníka ako `rep_rev` zmenené, aby išli v najbližšom doručení.

### 8.4 Denný krok

Poradie v `sb2_economy_day.universeDay` pre deň `d`: trade flow → bounty/contracts `beforeFaction` → FIS → bounty/contracts `afterFaction` → **reputácia `afterFaction`** → `ctx.faction_events` → hook-inbox.

Reputácia v kroku: (1) vyberie frontu zmien, ktoré jej v tomto dni odovzdali contract a bounty host (`rep:queue(change)`), aplikuje ich podľa id; (2) amnestia pre akcie `PEACE` z `actions`; (3) decay; (4) nové úrovne a drafty denníka; (5) pri zmene úrovne `rep_rev` pre stanice vlastníka. Výnimka v kroku = `pcall`, deň sa dokončí bez reputácie a error s dňom (vzor bounty).

**Decay** (raz za deň, iba ak `d − lc ≥ grace_days`):
```
v > 0:  v = v − max(min_step, ceil(v × positive_pct))      -- +412 → −9/deň
v < 0:  v = v + max(min_step, ceil(|v| × negative_pct))    -- −355 → +4/deň (zášť trvá dlhšie)
nikdy cez 0; úroveň s hysterézou
```
Pri +412 trvá pád pod Cteného (+280) ~3 + 19 dní (~11 h hrania), pri −355 návrat na Podozrivého (−280) ~3 + 21 dní. Catch-up po neaktivite: decay sa aplikuje pre každý simulovaný deň (O(1) na hodnotu, nanajvýš 8 × 10 × dni okna).

### 8.5 Správy (protokol `v = 1`)

| Správa | Kto → kto | Odpoveď |
|---|---|---|
| `sb2.universe.repTrade { v, report_id, station_id, player, lines, rep_lines }` | agent stanice → universe host | `{ ok, result = accepted|duplicate|skipped, reason? }` |
| `sb2.universe.repKill { v, report_id, station_world, type_name, killer_uuid }` | world skript (F12) → host | bez odpovede (fire-and-forget s dedupe) |
| `sb2.universe.reputation { uuid? }` | pane → host | `{ ok, players = { [uuid] = { name, r, h } } }` (fallback, keď zrkadlo chýba) |
| `sb2.universe.repFineQuote { v, uuid, faction }` | pane → host | `{ ok, points, px, claim_id }` / `{ ok = false, reason = not_needed|daily_cap|disabled }` |
| `sb2.universe.repFinePay { v, claim_id, uuid }` | outbox → host | `{ ok, result = accepted|duplicate, value }` |
| `sb2.universe.repAdmin { v, uuid, faction, delta, uuids }` | terminál (admin) → host | `{ ok, value }` |

### 8.6 Zrkadlo (F4)

Kľúč `r/<uuid>`: `{ n = meno, v = { floran = 412, apex = -355 }, t = { floran = "honored", apex = "hostile" }, h = posledných 5 zmien (skrátené kľúče) }`, ~350 B, 8 hráčov ≈ 3 KB, rovnaký throttle ako ostatné kľúče. Terminál číta zrkadlo; `sb2.universe.reputation` iba keď chýba.

### 8.7 i18n

`rep.tier.<id>`, `rep.src.<id>` (vrátane rezervovaných), `reason.reputation`, `reason.reputation_tariff`, `rep.refused.all`, `rep.refused.strategic`, `rep.panel.*` (detail, decay, strop, skupina, pokuta), `contract.error.standing`, `contract.card.rep_bonus`, `contract.card.rep_effect`, `event.rep.tier_changed`, `event.rep.fine_paid` vo všetkých troch balíkoch (en, sk, cs); existujúci test kontroluje zhodu kľúčov a placeholderov.

---

## 9. Kto čo vlastní (prehľad pre systems-coder)

| Modul / súbor | Kontext | Vlastní | Typ |
|---|---|---|---|
| `sb2_rep_config.lua` | čistý | validácia `sb2_reputation.config` | nový |
| `sb2_rep_state.lua` | čistý | schéma, stropy veľkosti, dedupe, migrácie, fail-closed | nový |
| `sb2_rep_rules.lua` | čistý | `apply` (4.5), úrovne s hysterézou, decay, podiel skupiny, priemer skupiny, efekty pre úroveň | nový |
| `sb2_rep_sources.lua` | čistý | preklad vstupov (repTrade, uzavretá zmluva, bounty pending, smrť, mier) na zmeny; čistý objem (4.2) | nový |
| `sb2_rep_view.lua` | čistý | riadky sekcie REPUTÁCIA, detail, zlúčenie histórie, texty dôvodov | nový |
| `sb2_rep_host.lua` | universe host | stavový wrapper: init, správy, `afterFaction`, `rep_tiers` do doručení, mirror, flush | nový |
| `sb2_trade_report`, `sb2_merchant_glue` | čistý / world | `rep_lines`; per-hráč násobok a dôvod; odmietnutie | rozšírenie |
| `sb2_station_agent` | world | `sb2.universe.repTrade` po `apply`; `rep_tiers` v market stave | rozšírenie |
| `sb2_contract_claims`, `sb2_contract_host`, `sb2_contract_panel` | host / pane | `contrib_uuid`, brána `standing`, `payout_bonus`, fronta zmien do reputácie | rozšírenie |
| `sb2_bounty_effects`, `sb2_bounty_host` | čistý / host | zmeny `bounty_contract` do fronty reputácie | rozšírenie |
| `sb2_world_deaths` | world | filter `npc_kill`, `sb2.universe.repKill` | rozšírenie |
| `sb2_economy_day` | čistý | `ctx.reputation` (validácia, poradie 8.4) | rozšírenie |
| `sb2_faction_panel`, `sb2_market_pane` | ScriptPane | sekcia REPUTÁCIA, detail, pokuta, admin | rozšírenie |
| `sb2_mirror`, `sb2_event_types.config`, `lang/*.config` | – | `r/<uuid>`, typy `rep.*`, texty | rozšírenie |

**Čo ostáva nedotknuté:** `bountyPoints` a celá vanilla bounty, `relationships.lua`, správanie stráží (`attackthief`, `accuse`), FU obchod Peacekeeperov, FU ceny (reputácia je násobok v pohľade hráča nad DPS cenou, nie zmena FU `price`), FIS pravidlá R1–R6 a `faction_state` (reputácia ich iba číta; do FIS nepíše nič).

---

## 10. Engine (fork)

Pre v0.5 jadro **nie je potrebná** žiadna nová zmena: uuid hráča v obchode dáva F13, smrti F12, zrkadlo F4, ceny a dôvody F1. Dve kandidátske riadky pre `docs/engine-fork.md` sekciu 3 (návrh, doc sa tu needituje):

| # | Funkcia | Prečo Lua nestačí | Náročnosť (odhad) | Upstream |
|---|---|---|---|---|
| F23 | `entityDeath` event doplní o obeť `damageTeamType` (`friendly`/`enemy`/`passive`…) a `npcBaseType` (alebo `persistent`/`aggressive`) | rozlíšiť „hráč zabil obchodníka/strážcu“ od „hráč sa bránil pirátovi na stanici“ dnes vie iba ručný zoznam typov; FU a iné mody pridávajú NPC typy, zoznam nikdy nebude úplný | S | možno (rozšírenie F12) |
| F24 | (iba ak P1 neplatí) `interactData` obchodníka dostane `sourcePlayerUuid` alebo MerchantPane prenásobí ceny per hráč cez `interactData.playerPriceFactor` | ak `world.entityUniqueId(args.sourceId)` v kontexte NPC/objektu obchodníka na serveri nevráti uuid hráča, hook nevie, komu prirážka patrí | S | nie |

Test riadkov: F23 gtest na zostavenie eventu + in-game zabitie mierumilovného NPC vs. pirát; F24 in-game dvaja hráči pri jednom obchodníkovi s rôznymi cenami.

---

## 11. Výkon

| Miesto | Frekvencia | Cena |
|---|---|---|
| `repTrade` na hoste | pri obchode | O(riadky ≤ 24): ledger lookup, 1–3 zmeny, podiel ≤ 7 hráčov; < 0,05 ms |
| Merchant hook | pri otvorení obchodníka | 1 lookup `rep_tiers[uuid]`, násobok nad cachovaným snapshotom (O(itemy) iba pri zmene úrovne, inak cache per úroveň) |
| F12 filter | pri každej smrti na svete | 2 porovnania; práca iba pri NPC zabitom hráčom |
| Denný krok | raz za ekonomický deň | O(hráči × frakcie) = ≤ 16 × 10 decay + fronta ≤ desiatky zmien; < 0,2 ms |
| Zrkadlo | po zmene, throttle | ≤ 3 KB |
| Pane | pri otvorení / Refresh | zrkadlo, nič v `update()` okrem outboxu pokuty |

Žiadny per-frame kód na serveri. Stav ≤ 32 KiB.

---

## 12. Edge cases a zlyhania (no silent failures)

| Prípad | Správanie | Trieda |
|---|---|---|
| `sb2_reputation_state` poškodený / neznáma `schema_version` | fail-closed: nič sa neprepíše, error v logu, reputácia vypnutá; ceny bez reputačného riadku (neutrálne), zmluvy bez brány a bonusu; terminál „Reputácia je po chybe vypnutá, pozri log“ | P1 |
| Chyba configu | jasná správa s poľom pri init, reputácia sa nespustí | P1 |
| Zmena bez uuid (vanilla engine, `"?"`) | nezapíše sa, `stats.skipped_no_uuid`, warn raz za session | – |
| Frakcia retired (`reconcile`) | hodnoty ostanú zmrazené a skryté, žiadny decay, žiadne efekty; pri reaktivácii pokračujú | – |
| Nová frakcia v configu | hodnota 0 (alebo `start_home_race`) pri prvom dotyku | – |
| Stanica bez vlastníka / vlastník sa zmení počas dňa | obchod sa pripíše frakcii, ktorá je vlastníkom v čase prijatia `repTrade`; `rep_tiers` sa prepočíta s ďalším doručením | – |
| Blokáda aj vojna zároveň (F blokuje stanicu G a je s G vo vojne) | predaj paliva = `blockade_run` aj `strategic_sale`; F dostane súčet do denných stropov oboch zdrojov (zámer: zásobovať blokovaného nepriateľa palivom je najhoršie) | – |
| Hráč je u blokujúcej frakcie Spojenec a pašuje obeti | dostane mínus normálne; UI predpoveď na stanici („obchod tu: Apexovia −3/1000 px“) to povie vopred | – |
| Dvaja hráči dokončia tú istú frakčnú zákazku | každý dostane plnú zmenu (každý cieľ chytil), stropy platia per hráč | – |
| Prekročený `state_max_bytes` | skráti sa `applied` a história neaktívnych, warn s počtom | – |
| Hráč premenovaný / nová postava s rovnakým menom | kľúč je uuid; nová postava = nový záznam | – |
| Neaktivita (catch-up) | decay za každý simulovaný deň, žiadne zmeny úrovne do denníka okrem poslednej na (hráč, frakcia) | – |
| Pokuta: pixely odobraté, host nedostupný | outbox s retry, dedupe `claim_id`; po 24 h hrania neúspech = error, záznam ostane | – |
| Prázdna ponuka po odobratí strategických itemov | obchodník odmietne popupom, ponuku nevyprázdni | – |
| Vanilla nástenka Peacekeeperov | bez zmeny; reputácia sa nikde nezobrazuje vedľa ranku | – |

---

## 13. Rozsah verzií

| Verzia | Obsah |
|---|---|
| **v0.5 (minimálny rez)** | stav, config, 7 úrovní s hysterézou, decay; zdroje `trade`, `strategic_sale`, `blockade_run`, `contract`, `bounty_contract`, `amnesty`, `admin`; podiel skupiny; cenový násobok s dôvodom; odmietnutie (Úhlavný) a strategický tovar (Nepriateľ); brána a bonus zmlúv; sekcia REPUTÁCIA v termináli s históriou; denník `rep.tier_changed`; zrkadlo `r/` |
| v0.5+ | `npc_kill` (po overení F12 v hre, ideálne s F23), pokuta (6.4), frakčná ponuka `perk_stock`, exkluzívne zmluvy, `gang_capture` (27), clá 12 čítajú úroveň |
| v1.0 | wanted a lovci odmien (19), nájazdy čítajú reputáciu skupiny (08), `convoy_raid` (06/14), licencie len pre Cteného (14), envoy (17), váhy podľa osobnosti, public hook `onReputationChange` |
| v2.0+ | frakcia si pamätá konkrétne činy hráča (inter-faction memory), „dlh vďaky“ a zrada (prechod zo Spojenca na Nepriateľa má vlastnú udalosť a dlhší decay) |

---

## 14. Otvorené otázky pre autora (s navrhnutou odpoveďou)

| # | Otázka | Návrh |
|---|---|---|
| 1 | Osobná, spoločná, alebo osobná s podielom skupiny? | **osobná + `party_share` 25 %** (5.1); skupinové efekty čítajú priemer. Knob dovolí prepnúť na čistú osobnú (0) alebo spoločnú (1) |
| 2 | Stupnica −1000…+1000 a 7 úrovní (Úhlavný nepriateľ, Nepriateľ, Podozrivý, Neutrálny, Dôveryhodný, Ctený, Spojenec)? | áno; mená v sk/cs/en balíkoch, autor ich môže premenovať bez kódu |
| 3 | Decay 2 %/deň kladná, 1 %/deň záporná, po 3 dňoch bez zmeny? | áno; zášť má trvať dlhšie než priazeň. Kalibrovať v playteste (cieľ: Ctený vydrží bez starostlivosti 2–3 večery hrania, ~11 h pri 30 min na deň) |
| 4 | Cenové efekty −10 % … +15 %, odmietnutie od Úhlavného, strategický tovar od Nepriateľa? | áno; slabšie než blokáda (+30 %), aby frakčná politika ostala hlavný cenový signál |
| 5 | Strategický tovar = palivo + zbrane (tag `weapon`)? Pridať muníciu / FU výbušniny / mech palivo? | palivo + zbrane; `liquidmechfuel` je v kategórii fuel, teda už zahrnuté; ostatné cez config, keď sa ukáže potreba |
| 6 | Trade dáva reputáciu iba do Dôveryhodného (+299)? | áno; Ctený a Spojenec si treba „zaslúžiť“ zmluvami, blokádami a zákazkami (vzor X4: obchod nestačí na najvyšší rank) |
| 7 | Zabitie NPC na stanici (F12): vo v0.5, alebo až s F23? | v0.5+ s ručným `exclude_types`; F23 pridať do forku, keď sa bude robiť ďalšia zmena F12 |
| 8 | Peacekeepers zostávajú mimo reputácie a `bountyPoints` sa nedotýkame? | áno (konzistentné s bounty doc 11, otázky 2 a 3) |
| 9 | `raids.md` otázka 1: nahradiť `hostility` reputáciou skupiny? | áno, keď vzniknú nájazdy (v1.0): `hostility = max(0, −group) / 1000`, vstupy nájazdov sa stanú zdrojmi reputácie; žiadne druhé číslo |
| 10 | Štart +100 u domovskej frakcie rasy hráča? | áno (Dôveryhodný na hrane, po 3 dňoch decay spadne do Neutrálneho, ak hráč nič neurobí; je to „pozdrav“, nie výhoda) |
| 11 | Ukazovať v termináli reputáciu ostatných hráčov skupiny? | áno (trust-based co-op; pomáha pochopiť podiel skupiny) |
| 12 | Pokuta ako cesta späť (pixely → body, najviac na −99) už vo v0.5? | v0.5+ (hneď po jadre); bez nej je cesta späť iba decay a zmluvy, čo pri Úhlavnom trvá dlho |
| 13 | Poradie: implementovať po in-game teste zmlúv (02)? | áno; zmluvy dodajú najsilnejší kladný zdroj a `contrib_uuid` treba pridať tak či tak |

---

**Rozhodnutie autora 2026-12-31:** všetky navrhnuté odpovede (1–13) prijaté. Riadky forku prečíslované na F23/F24 (F17–F22 patria elektrickej sieti, `docs/power-grid-pipes.md`).

---

## 15. Test plan

### 15.1 Unit testy (`mod/tests/sb2_reputation_test.lua`, `python3 tools/run_lua_tests.py`, Lua 5.1/5.3/5.4)

1. Config: platný prejde; prekrývajúce sa / diera v tiers, neznáma úroveň v `effects.price`, `party_share` 1.5, záporné `px_per_point` = chyba s názvom poľa.
2. Úrovne a hysteréza: +299 → Dôveryhodný, +300 → Ctený, pád na +285 ostane Ctený, +279 → Dôveryhodný; to isté na zápornej strane.
3. Čistý objem: kúpa 2000 px + predaj 600 px tej istej stanici/itemu = +1; kúpa 2000 + predaj 2000 = 0; dva rôzne itemy sa sčítajú; zvyšok `carry` sa prenesie v rámci dňa, nový deň ho zahodí.
4. Stropy: 15 000 px obchodu za deň → +10; strop zdroja: pri +295 obchod dá najviac +4; `daily_positive_cap` 150 cez viac zdrojov; záporné zmeny bez klesajúcich výnosov.
5. Klesajúce výnosy: +60 zo zmluvy pri Ctenom = +36, pri Spojencovi = +18.
6. `strategic_sale`: predaj paliva stanici G vo vojne s F → F −2/1000 px, G +1/1000 px navyše; predaj jedla → iba `trade`; `rep_lines` so zbraňou sa započíta, so `tag` mimo zoznamu nie.
7. `blockade_run`: stanica v systéme blokovanom F → vlastník +3, F −3 / 1000 px; stanica mimo systému nič.
8. Zmluva: uzavretie s `contrib_uuid` 60 % → vydavateľ +24 (shortage) / +36 (blockade, plus blokujúci −18); dvojité uzavretie (opakovaný deň) sa aplikuje raz.
9. Bounty: `blockade_captain` → obeť +80, agresor −120; dvaja hráči s rôznym uuid → obaja; rovnaký `report_id` → raz.
10. Podiel skupiny: zmena −30 u hráča A → B a C (aktívni) −8, D (neaktívny 10 dní) nič; podiel nespotrebuje stropy príjemcu.
11. Decay: +412 bez zmeny 3 dni → bez decay; 4. deň +403; −355 → −351; nikdy cez 0; catch-up 10 dní = 10 krokov.
12. Amnestia: mier F ↔ G, hráč pomohol G pred 5 dňami a u F je −355 → −255; u F kladný → bez zmeny.
13. Efekty: cena pre úroveň (Ctený −6 % nákup, +6 % výkup), invariant `sell ≤ 0.9 × buy`, Úhlavný = `refuse_all`, Nepriateľ odfiltruje strategické itemy; neutrálna stanica bez zmeny.
14. Zmluvy: claim pri Nepriateľovi → `standing`; `payout_bonus` pri Spojencovi = 10 % výplaty, `unit_reward` nezmenený.
15. Bez uuid: zmena sa nezapíše, `skipped_no_uuid` +1.
16. Fail-closed: neznáma `schema_version` → chyba, backend nedostal zápis; výnimka v `afterFaction` → deň dokončený, ekonomika rovnaká.
17. Denník: `rep.tier_changed` s príčinou zmluvy; najviac raz za (hráč, frakcia, deň); s=3 pri vstupe do `ally`/`nemesis`.
18. Veľkosť: 16 hráčov × 10 frakcií × plná história < 32 KiB; zrkadlo `r/<uuid>` < 400 B.
19. Retired frakcia: hodnoty bez decay a bez efektov, po reaktivácii pokračujú.
20. i18n: všetky nové kľúče v en/sk/cs so zhodnými placeholdermi.

### 15.2 In-game (autor, fork build v `C:\Users\rasti\sb2_engine`, hra pred inštaláciou vypnutá)

1. (1 min) Spusti hru, v logu `[SB2_REP] running` bez `[Error]`. Terminál, záložka Frakcie: sekcia REPUTÁCIA, domovská frakcia rasy +100 (Dôveryhodný), ostatné 0.
2. (2 min) Na stanici frakcie F predaj tovar za ~5000 px: do ~10 s detail F ukáže „+5 obchod <stanica>“. Kúp a predaj ten istý tovar späť: žiadna zmena navyše (čistý objem).
3. (2 min) Admin „Reputácia +100“ ×2 → Ctený. Otvor obchodníka na stanici F: ceny −6 %, v tooltipe riadok „−6 % reputácia: Ctený u …“. Na neutrálnej stanici bez riadku. Denník: `rep.tier_changed`.
4. (2 min) Admin −100 ×4 → Nepriateľ: palivo a zbrane v ponuke chýbajú, predaj zbrane nejde; ceny +15 % s riadkom „clo“. Ďalšie −400 → Úhlavný: obchodník sa neotvorí, popup s dôvodom.
5. (2 min) Seed demo + vynútená vojna F ↔ G: predaj paliva na stanici G → u F „−N predaj paliva …“, u G plus. Blokáda: predaj jedla na blokovanej stanici → vlastník plus, blokujúci mínus.
6. (2 min) Zmluva na dodávku (admin „Vypísať testovaciu zmluvu“), dodaj, „Další den“: reputácia vydavateľa + podľa podielu, riadok „→ Deník #n“ otvorí zmluvu. Karta zmluvy pri Ctenom ukazuje bonus +6 %, výplata prišla raz.
7. (1 min) Decay: 4× „Další den“ bez akcie → hodnota klesá podľa detailu („vyhasína o N bodov/deň“).
8. (co-op, 3 min) Hráč B predá palivo nepriateľovi F: B dostane plné mínus, A 25 % s riadkom „B: … (podiel skupiny 25 %)“. Pri jednom obchodníkovi A a B vidia rôzne ceny, každý so svojím dôvodom.
9. (1 min) Odolnosť: poškoď kópiu `sb2_reputation_state` v mod storage → error v logu, ceny bez reputácie, ekonomika beží, súbor sa neprepíše.
10. Výsledky: `python3 tools/local_dev.py results` (počet zmien, zmeny úrovní, max trvanie kroku reputácie < 0,2 ms).

---

## Status

- **Verzia**: v1 (otázky rozhodnuté 2026-12-31)
- **Dátum**: 2026-12-31
- **Fáza**: jadro v0.5 implementované (`sb2_rep_*.lua`, `sb2_reputation.config`, test `mod/tests/sb2_reputation_test.lua`), čaká na test v hre
- **Cieľová release**: v0.5
- **Odložené**: zdroj `npc_kill` (4.4, F23), pokuta (6.4, `repFine*`, `event.rep.fine_paid`), clá a embargá, ponuka na hráča, nájazdy, `perk_stock`, exkluzívne zmluvy
- **P1**: v zdroji forku `world.entityUniqueId` hráča vracia uuid (`Player::setUniqueId(uuid.hex())`, aj zo sieťových dát); overiť v hre. Bez uuid obchodník reputáciu ignoruje (jeden warn)

### Odchýlky od návrhu (implementácia v0.5)

1. Výkup strategického tovaru pri Nepriateľovi sa **neodmieta**: okno obchodníka nevie odmietnuť predaj (bez `sellPrices` by platila predvolená FU cena). Skryje sa iba ponuka, výkup sledovaného tovaru má horší kurz.
2. Výkupný násobok platí iba pre položky s vlastnou výkupnou cenou (DPS / obchodník / sledovaný ponúkaný tovar). Ostatné (napr. generované zbrane) ostávajú na cene enginu.
3. Nová správa `sb2.universe.repHello { v, uuid, name, race }` (hráčsky skript po zistení universe hostu): odtiaľ je rasa pre štart domovskej frakcie (+100).
4. `repTrade` ide zo sveta stanice cez `sb2_rep_outbox` (world property `sb2_rep_outbox`, najviac 32 hlásení, 5 pokusov po 15 s; host dedupuje `report_id`); nesie aj `kind`. Obchod na svete bez market stavu sa nepočíta. Zmena vlastníka sféry stanice tiež zvýši `rep_rev` (`rec.rep_owner`).
5. `bounty_contract` sa zaradí do fronty pri prijatí reportu (uuid z `report.player`), nie z `bounty_effects`; aplikuje sa v najbližšom dennom kroku, aj keby sa efekt zákazky potom zrušil.
6. Parametre `rep.tier_changed` sa volajú `actor, bloc, level, now, prev, reason` (denník dosadzuje parametre v abecednom poradí).
7. Obchodník odmieta popupom (`ShowPopup`) aj pri NPC; rádio správa nie je.
8. Terminál berie dáta zo `sb2.universe.reputation` (`{ ok, day, entries = { ["r/<uuid>"] } }`), nie zo zrkadla; zrkadlo `r/<uuid>` sa publikuje. Detail ukazuje 2 posledné zmeny, pri zmluve je iba „> Denník #n“ (bez preklik). Admin ±100 obchádza stropy aj podiel skupiny.
9. `contractDeliver` odpoveď má `payout_bonus`, nemá `bonus_tier`. Karta zmluvy píše bonus a body za riadok vydavateľa.
10. Stav navyše: `queue` (zmeny pre denný krok), `helped`; denné stropy sú oddelené podľa znamienka. Meranie času kroku a súhrn v `local_dev.py results` nie sú.

- **Závislosti**: FIS (sféry, vojny, blokády), TradeReport + F13, zmluvy (`contrib_uuid`), bounty (frakčné zákazky), F12 (v0.5+), universe host (F2), zrkadlo (F4), Event Log, merchant hook + F1; voliteľne F23/F24 (sekcia 10)
- **Predpoklady na overenie v hre**: P1 `world.entityUniqueId(args.sourceId)` vráti uuid hráča v interakcii obchodníka na serveri; P2 obchodník (NPC aj objekt) vie namiesto obchodu vrátiť popup / rádio správu
- **Súvisiace docs**: `docs/roadmap.md` (05, top 2), `docs/influence-system.md`, `docs/economy-system.md`, `docs/player-trade-loop.md`, `docs/delivery-contracts.md`, `docs/bounty-integration.md`, `docs/bosses.md`, `docs/raids.md`, `docs/gang-networks.md`, `docs/event-log.md`, `docs/coop-mirror.md`, `docs/terminal-ui.md`, `docs/engine-fork.md`, `docs/planned-features-analysis.md`
