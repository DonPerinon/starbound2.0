# Zákazky zo stavu, bossovia s variantmi a arény na staniciach – Design Document

**Stav:** návrh v1 (2027-01-01), bez kódu. Zadanie autora 2027-01-01: „procedurálne generované questy, boss fighty, viacero bossov, arény … s mockupom; najlepšie tak, aby sedeli do hlavnej myšlienky modu, že príbeh vzniká zo systémov“. Mockup (4 obrazovky: nástenka u úradníka, detail zákazky, karta bossa, aréna) je v scratchpade autora ako samostatný HTML súbor, nie v gite.

Tri prepojené časti:

1. **Zákazky zo stavu** (`sb2_jobs`): jedna nástenka pre všetko, čo galaxia práve potrebuje. Každá zákazka vznikla z konkrétneho stavu (nedostatok, blokáda, vojna, riziko konvojov, gang, chystaný nájazd, nepokoje v okupácii, hlásenie o bossovi, potreba firmy), hovorí prečo a vopred ukáže, čo jej splnenie zmení.
2. **Bossovia s variantmi a viacerými bossmi** (rozšírenie `docs/bosses.md`, feature 26): modifikátory podľa frakcie, regiónu, hrozby a stavu galaxie; stretnutia s dvoma až troma bossmi; **hlásenia o bossoch** ako udalosti v Deníku, z ktorých vznikajú zákazky; vodcovia gangov.
3. **Arény na staniciach** (`sb2_arena`): vlny, rukavica bossov a časovka v instancii, do ktorej sa vstupuje zo stanice; vlastník je frakcia sféry alebo firma; rebríček medzi kamarátmi v co-ope (bez PvP); znovupoužitý wave director z útoku na stanicu.

Súvisiace: `docs/vision.md` (pilier 4, Out of scope riadok „procedurálne questy“), `docs/delivery-contracts.md` (02, zmluvy, `kind`, claim protokol), `docs/bounty-integration.md` (25, frakčné ponuky, `BountyGenerator`, report, „prvý rieši“), `docs/bosses.md` (26, summony, `sb2_commander`, encounter stagehand, F11/F12, `sb2_boss_state`), `docs/gang-networks.md` (27, sila, fakty, odhalenie šéfa), `docs/raids.md` (08, varovanie, hostility, `sb2_raider_*`), `docs/station-assault.md` (director nad `sb2_wave_core`, okupácia a nepokoje U), `docs/convoy-escort.md` a `docs/convoy-escort-b.md` (riziko konvoja, `sb2_encounter`, check-in a token, šablóny `sb2_enc_*`), `docs/orbital-events.md` (33, SOS a vraky ako zákazky), `docs/faction-reputation.md` (05, úrovne, zdroje, stropy), `docs/player-power.md` (34, firma, pokladnica, veliteľský pult, kniha), `docs/content-v05.md` (úradník `sb2_faction_official`, pravidlá R1–R15), `docs/event-log.md` (Deník, `cause_index`), `docs/station-gossip.md` (klebety), `docs/economy-system.md`, `docs/trade-flow-v01.md`, `docs/engine-fork.md`.

---

## 0. Hlavná myšlienka modu a test pre tento dokument

**Hlavná myšlienka** (`docs/vision.md`, pilier 4 a „Target player experience“): *galaxia žije, aj keď sa hráč nepozerá, a príbeh nevzniká z dialógov, ale z konfliktu systémov.* Blokáda spôsobí hlad, hlad zdvihne ceny potravín, drahé konvoje sa stanú cieľom pirátov, frakcia vyhlási vojnu. Hráč do toho vstupuje slučkou **rozhodnem sa → galaxia zareaguje → vidím prečo → využijem to**.

Preto v tomto dokumente nie je žiadny „quest“, ktorý by si vymyslel príbeh. Všetko je **výstup systému a zároveň vstup späť do systému**:

```
stav galaxie ──► zákazka / hlásenie o bossovi / turnaj v aréne ──► čin hráča (alebo nečinnosť)
     ▲                                                                 │
     └──── ceny, vplyv, reputácia, sila gangu, nepokoje, Deník ◄──────┘
```

**Test pre každý prvok** (zákazka, boss, aréna): musí vedieť odpovedať na dve otázky, inak do modu nepatrí:

| Otázka | Kde ju hráč vidí |
|---|---|
| **Prečo existuje?** Ktorý stav ju zrodil a kedy (odkaz do Deníka) | riadok „Prečo“ na karte, reťaz príčin v detaile |
| **Čo zmení?** Ktoré číslo v galaxii sa posunie, ak ju splní, a čo sa stane, ak ju nikto nesplní | riadky „Po splnení“ a „Bez zásahu“ na karte |

### 0.1 Rozpor s `vision.md` a ako ho tento návrh rieši

`vision.md` Out of scope: *„Žiadne procedurálne questy s textom generovaným AI alebo šablónami; emergent príbeh vzniká zo systémov, nie z quest generátora.“* Zadanie autora hovorí „procedurálne generované questy“. Tento návrh to zosúlaďuje takto (rovnako ako už schválené zmluvy `delivery-contracts.md` Out of scope a orbitálne udalosti):

- Zákazka **nie je** naratívny quest. Nemá vymyslenú zápletku ani „fluff“ text (vanilla generátor vesníkov skladá vety typu „išiel som na prechádzku, keď ma banditi okradli o ponožky“; presne tomu sa vyhýbame).
- Zákazka je **dátový záznam nad existujúcim stavom**. Jej text je pevná i18n veta s parametrami, ktoré sú čísla a mená zo stavu („Nedostatok potravín na Fenrir Hub (−40 % zásob) od dňa 149“).
- „Procedurálne“ znamená iba to, že **kedy, kde, čo a za koľko** určuje stav galaxie, nie autor scenára.

Vision má prioritu nad týmto dokumentom. Preto **otvorená otázka 1**: autor potvrdí výklad a doplní do `vision.md` jednu vetu (návrh v sekcii 12). Tento dokument vision needituje.

---

## Out of scope tohto dokumentu

- **Naratívne questy, dialógové stromy, questové línie s postavami.** Ani ručne písané, ani generované. FU a vanilla questy ostávajú, ako sú.
- **Zmena vanilla generátora questov vesníkov** (`scripts/questgen/`, `quests/generated/`) a vanilla/FU questov, misií, bossov a ich odmien. Nič z toho sa nepatchuje (sekcia 2.2).
- **PvP v aréne** v akejkoľvek podobe: hráči sú vždy na jednej strane, rebríček je iba porovnanie výsledkov (vision.md Out of scope).
- **Nové zbrane, brnenia a „OP“ korisť.** Odmeny sú pixely, reputácia, vplyv, doklady a trofeje s cenou 0 (content R14), FU/vanilla itemy iba odkazom na existujúce treasure pooly rovnakého tieru.
- **Nové sprity bossov.** Varianty menia parametre a status efekty existujúcich monštier a NPC; prvý vlastný boss s vlastnou grafikou ostáva rozhodnutím `bosses.md` (otázka 9, v1.0).
- **Stávky a turnaje NPC frakcií** (roadmapa „Arény a preteky ako udalosti gangov/frakcií so stávkami“, v2.0). Tu je iba rozhranie (fáza R2).
- **Vesmírny súboj lodí.** Boss ako loď (flagship) ostáva v combat docu v1.0.
- **Prepis existujúcich úložísk** zmlúv, bounty, eskort a orbitálnych udalostí. Nástenka ich číta, nemigruje (3.1).

---

## 1. Ciele

| Cieľ | Princíp |
|---|---|
| Jedna nástenka pre všetko, čo galaxia potrebuje; hráč nemusí vedieť, ktorý systém zákazku vydal | Player legibility |
| Každá karta má **Prečo** (príčina s odkazom do Deníka), **Po splnení** (čísla z configu), **Bez zásahu** (čo sa stane samo) | Transparent depth |
| Zákazky vznikajú iba zo stavu, raz na signál, so stropmi a cooldownmi; farmenie nie je výhodné | Emergent storytelling, anti-exploit |
| Nevzniká nový quest engine: vykonanie ide existujúcimi cestami (dodávka, bounty arc, stretnutie v instancii, boss encounter, návšteva) | Reuse, FU compatibility first |
| Bossovia majú čitateľné varianty podľa frakcie, regiónu, hrozby a stavu; viac bossov naraz alebo za sebou | vanilla-like obsah viazaný na systémy |
| Hlásenie o bossovi je udalosť galaxie s tlakom: keď ho nikto nerieši, niečo sa zhoršuje | „galaxia žije aj keď sa nepozerám“ |
| Aréna je miesto na stanici s vlastníkom, súpiskou zo stavu galaxie a rebríčkom kamarátov | co-op zábava s väzbou na frakcie a firmu |
| Wave director sa nepíše tretíkrát: `sb2_wave_core` sa vyčlení z útoku na stanicu | Performance, udržiavateľnosť |
| Všetko v JSON so `schema_version`; extension mod pridá druh zákazky, modifikátor bossa alebo súpisku arény bez Lua | Data-driven, modovateľnosť |
| Denný krok zákaziek < 0,3 ms; director ≤ 20 NPC; nič per frame mimo bežiaceho boja | Performance < 1 ms |

**Nie je cieľom:** nahradiť vanilla bounty, zmluvy alebo orbitálne udalosti; vyrábať obsah, ktorý nemá väzbu na stav.

---

## 2. Výskum: čo už existuje (grep 2027-01-01)

Stĺpec **O** = overené v súboroch (`C:\Users\rasti\sb_vanilla_unpacked`, `C:\Users\rasti\fu_unpacked`, repo), **P** = predpoklad, overiť sondou (sekcia 14.3).

### 2.1 Vanilla a FU

| Fakt | Kde | Dôsledok | |
|---|---|---|---|
| Vanilla generátor questov vesníkov je **plánovač nad okolím NPC**: `QuestGenerator` (`scripts/questgen/generator.lua`) sa pýta na entity do `queryRange` 50 dlaždíc, plánuje reťaz operácií z predikátov (`predicands.lua`, `relations.lua`, `maxPlanCost` 5), šablóny `quests/generated/templates/*.questtemplate` majú text skladaný z gramatiky „fluff“ | `scripts/questgen/*.lua`, `quests/generated/` | nevidí stav galaxie (iba svet okolo NPC), text je presne ten „šablónový príbeh“, ktorý vision vylučuje; viď 2.2 | O |
| Pooly generátora sa priraďujú per npctype (`questGenerator.pools`, default `[]` v `base.npctype`, `enableParticipation`) | `npcs/base.npctype:157` | zapojenie nášho poolu = patch cudzích npctypov; nové predikáty = `replace` vanilla Lua | O |
| Quest API pre sledovanie: `quest.setTitle`, `quest.setText`, `quest.setObjectiveList`, `quest.setLocation`, `quest.setCompassDirection` (117 použití, napr. bounty `stages.lua`) | `quests/bounty/*.lua`, `quests/scripts/*.lua` | náš sledovací quest `sb2_job_track` vie ukázať cieľ v denníku questov a na navigácii bez nového enginu | O |
| `spawn_entities.lua` (quest manager plugin) dáva monštrám náhodný status efekt z krátkeho zoznamu (`ghostlyglow`, `bouncy`, `camouflage50`, `electrified`, `jumpboost`, `rage`) a `levelBoost` | `scripts/quest/manager/spawn_entities.lua:53, 223`, `questpools/common.config` | **precedens pre varianty**: vanilla sama „modifikuje“ questové monštrá existujúcimi efektmi; použijeme rovnaké mená efektov | O |
| Vanilla aréna: questy `floranarena1–3` (Nuru na Outposte, `instance.lua`, warp `instanceworld:arena1`), dungeony `dungeons/other/arena/arena1–3` (`protected`, gravitácia 80, pevné spawny NPC v TMX, hudba cez stagehand `messenger`), NPC `arenabruiser`, `arenafighter`, `arenapyro`, `arenashooter`, `arenahunter` (hostile, pomenovaní, `dropPools: ["money"]`), pasca `arenaflametrap`, trofeje `trophybronze/silver/gold`, klobúk `arenachampion` | `quests/outpost/`, `dungeons/other/arena/`, `npcs/arena/`, `objects/generic/trophy*` | aréna je v Starbounde domáci koncept; NPC, pasce a trofeje použijeme **odkazom** (R4, R12), vanilla questy a dungeony nemeníme; vlny v TMX sú pevné, preto vlastný director | O |
| FU misia „Grand Arena“ (`quests/grandarena.questtemplate`, `dungeons/missions/grandarena/`) s vlastnými odmenami | `fu_unpacked` | FU obsah, nedotýkame sa; naša aréna nie je jeho náhrada | O |
| Vanilla bounty `BountyGenerator` prijme vlastný cieľ a gang; arc končí `capture_bounty` v dungeone | `scripts/bountygeneration.lua` (`bounty-integration.md` 2) | zákazky s cieľom NPC (agitátor, kapitán) idú ako bounty arc, nie nový systém | O |
| FU bossovia v otvorenom svete: `bighairyfrankboss` (Megarachnid, biómy `ffspidernest`), `warbot` (metallic, urbanwasteland, 4 %) | `bosses.md` 2.1 | kandidáti na hlásenia o bossoch **odkazom** (typ sa nekopíruje, FU patche odolností ostanú) | O (spawn mimo biómu: P) |
| Inštancie s `disableDeathDrops`, `spawningEnabled false`, `beamUpRule AnywhereWithWarning` (napr. `challengerooms`, `techchallenge_*`); kľúč pre respawn priamo vo svete instancie sme nenašli | `instance_worlds.config:735` | smrť v aréne = respawn na lodi (bez straty vecí); divácka loža vyžaduje sondu R-P3, inak F71 | O / P |

### 2.2 Vanilla generátor questov: prevziať, alebo vlastné?

| Možnosť | Za | Proti | Verdikt |
|---|---|---|---|
| A. Náš pool do `questGenerator` vesníkov a úradníkov | vanilla vzhľad questov, NPC sám „ponúka“ | vidí iba 50 dlaždíc okolo NPC, nie stanice ani vojny; nové predikáty (stav galaxie) = `replace` vanilla Lua; text je šablónový príbeh (vision); patch cudzích npctypov; ťažko testovateľné | **nie** |
| B. Zákazky ako dáta na hoste, vykonanie existujúcimi cestami, sledovací quest `sb2_job_track` v denníku questov | stav galaxie je vstupom, deterministické, testovateľné, i18n vety s číslami, žiadny patch vanilla | vlastný pane a jeden quest skript | **áno** |
| C. Vesníci iba **odkazujú** na nástenku | žiadna nová logika, klebety už existujú (`station-gossip.md`) | – | **áno, doplnok** (klebeta „vraj na Kepleri platia za lieky nad trh“) |

Vanilla questy vesníkov a kolónií ostávajú **bez zmeny** a naďalej fungujú vedľa nás.

### 2.3 Náš mod

| Súčasť | Čo dáva | Stav |
|---|---|---|
| Zmluvy 02 (`sb2_contract_*`, `kind = "delivery"`, šablóny `shortage_relief`, `blockade_relief`, rezervovaná `war_supply`) | dodávky, claim protokol, zrkadlo `k/`, záložka Zakázky v termináli | kód v0.5, čaká in-game test |
| Bounty 25 (`sb2_bounty_contracts`, `kind` `blockade_captain`, `war_raider`; gangy pridávajú `gang_member/lieutenant/boss`) | bojové zákazky cez vanilla arc, „prvý rieši“ | kód v0.5 / návrh |
| `sb2_encounter` + `sb2_encounter_director` (eskorta B, orbitálne udalosti) | instancia, kontakt v navigácii, check-in, token, progress, outbox výsledku | návrh schválený |
| Útok na stanicu A0: `Director` v `mod/scripts/sb2_assault_world.lua` (vetva `assault-a0-fix`: fronta spawnov, `waveBudget`, prah živých, interval vlny, co-op, posádka bodu, držanie, veliteľ v poslednej vlne) | jediná existujúca implementácia vĺn → zdroj pre `sb2_wave_core` (5.3) | kód, práve v kontrole |
| Bossovia 26: `sb2_boss_encounter` (spawn, level, co-op HP, leash, odmeny, report), `sb2_boss_registry` + F12 `entityDeath`, F11 boss bar pre NPC | bezpečný spawn na planéte, záznam smrti každého bossa | kód, čaká in-game test |
| Reputácia 05 (`sb2_rep_*`), úrovne a zdroje so stropmi, `party_share` | odmena reputáciou bez nového mechanizmu | kód v0.5 |
| Firma 34 (pokladnica, kniha, veliteľský pult `sb2_command_console`, okupácia U, `@co` vo FIS) | dávateľ zákaziek firmy, vlastník arény | P0/P1 kód, P2 v práci |
| Presence (`sb2_presence*`, `sb2_faction_official`, `sb2_faction_guard`) | úradník frakcie ako dávateľ; prezentačné NPC na staniciach | C1 kód |
| Gangy 27, nájazdy 08 | signály (sila, odhalenie, varovanie nájazdu), súpisky nepriateľov | návrh |
| Denník (`sb2_event_log`, `cause_index`), klebety, zrkadlo F4 | príčiny, reťaze, zdieľanie s klientmi | kód |

**Dôsledok:** tento dokument pridáva **tri tenké vrstvy** (nástenka + nové druhy, varianty a hlásenia bossov, arénu) nad hotovými jadrami. Jediný nový „motor“ je aréna, a aj tá beží na vyčlenenom jadre vĺn z útoku.

---

## 3. Zákazky zo stavu (`sb2_jobs`)

### 3.1 Jedna nástenka, veľa zdrojov

Dnes má hráč zmluvy v termináli, frakčné bounty na nástenke Peacekeeperov, eskorty a SOS v inom paneli. **Nástenka zákaziek** je jeden pohľad nad všetkými zdrojmi. Zdroje si **ponechajú vlastný stav, protokol a pravidlá**; nástenka ich iba číta cez adaptér do spoločnej **obálky** (3.1.1) a tlačidlá na karte volajú existujúce správy zdroja.

| Zdroj (`src`) | Druhy (`kind`) | Stav a protokol | Čo nástenka robí |
|---|---|---|---|
| `contract` | `relief_delivery` (šablóny `shortage_relief`, `blockade_relief`), `war_supply`, `company_supply` (3.2) | `sb2_contract_state`, claim/deliver | zobrazí, odovzdanie cez existujúci panel zmlúv |
| `bounty` | `blockade_captain`, `war_raider`, `war_commander`, `gang_member`, `gang_lieutenant`, `gang_boss` | `sb2_bounty_state`, arc cez `BountyGenerator`, `sb2_bounty_report` | zobrazí; **Prijať** zostaví arc rovnakým klientskym kódom ako tlačidlo na nástenke Peacekeeperov (otázka 4) |
| `escort` | `convoy_escort` | `convoy-escort.md` | zobrazí, prijatie existujúcou správou |
| `orbital` | `distress`, `wreck`, `anomaly` | `orbital-events.md` | zobrazí, „Navigovať“ na kontakt |
| `job` (nový) | `market_survey`, `unrest_suppression`, `raid_preempt`, `boss_hunt` | `sb2_job_state` (9.2), správy `sb2.universe.job*` | všetko (3.2–3.7) |
| `arena` (nový) | `arena_event` (turnaj, vojnové hry, R1) | `sb2_arena_state` | zobrazí, „Navigovať“ na stanicu arény |

Rozhodnutie (otázka 3): **agregovať, nemigrovať**. Presun zmlúv a bounty do jedného úložiska by znamenal migráciu dvoch hotových systémov bez zisku pre hráča; obálka dáva jednotný vzhľad za cenu jedného adaptéra na zdroj (čistá funkcia, testovateľná).

#### 3.1.1 Obálka karty (view model, neukladá sa)

```json
{ "v": 1, "id": "contract:ct_0030", "src": "contract", "kind": "relief_delivery",
  "station_id": "fenrir_hub", "system_key": "system_120_455_7", "tier": 4,
  "issuer": "floran", "givers": ["official", "terminal", "merchant"],
  "tags": ["trade"], "accept": "open",
  "why":      { "key": "job.why.shortage", "params": { "station": "fenrir_hub", "cat": "food", "pct": -40, "since": 149 },
                "chain": [ { "log_uid": "u_3f9c_e1", "n": 1839 }, { "log_uid": "u_3f9c_e1", "n": 1897 } ] },
  "effects":  [ { "key": "job.fx.price", "params": { "item": "wheat", "pct": -12, "days": 3 } },
                { "key": "job.fx.influence", "params": { "faction": "floran", "delta": 0.02 } } ],
  "unattended": [ { "key": "job.na.hunger", "params": { "station": "fenrir_hub", "day": 152 } } ],
  "competition": [ { "key": "job.comp.convoy", "params": { "from": "kepler_02", "day": 150, "count": 80 } } ],
  "reward":   { "px": 56, "px_unit": true, "rep": [ { "faction": "floran", "delta": 40 } ], "pool": null, "paid_by": "issuer" },
  "expires_day": 152, "status": "open", "progress": { "done": 60, "total": 200 } }
```

- `accept`: `open` (otvorená ponuka, kto skôr príde; dodávky, návšteva), `commit` (prijatie vytvorí sledovací quest a arc/stretnutie, bez pokuty; bojové druhy), `none` (iba informácia, napr. vojnové hry v aréne pred otvorením).
- `why.chain`: 1–3 odkazy do Deníka zo `cause_index` zdroja; klik otvorí Deník na zázname (ak vypadol z hot ringu, „starší záznam“).
- `effects`, `unattended`, `competition`: vety z i18n s číslami vypočítanými z configu zdroja, nie odhadom UI. Zdroj, ktorý `unattended` nepozná (dnešné zmluvy), ho nechá prázdny; adaptér doplní generickú vetu z druhu, ak ju config má.

#### 3.1.2 Kde nástenka žije (dávatelia)

| Dávateľ | Čo ukáže | Odovzdanie / prijatie | Fáza |
|---|---|---|---|
| **Úradník frakcie** `sb2_faction_official` (hala našich staníc; na cudzích staniciach iba vo vlastnej sfére, `content-v05.md` 5.2) | zákazky, ktorých `issuer` je jeho frakcia, plus všetky na tejto stanici; od úrovne Ctený exkluzívne (`rep_min`) | áno, na tejto stanici | Q0 |
| **Terminál** `sb2_market` (záložka Zakázky, dnes iba zmluvy) | celá galaxia, zoradené podľa vzdialenosti, filtre | na stanici terminálu | Q0 |
| **Obchodník** (tlačidlo F15 „Zakázky (N)“) | zákazky tejto stanice | áno | Q0 |
| **Veliteľský pult** firmy `sb2_command_console` | potreby firmy (`company_supply`, `unrest_suppression`, `raid_preempt` na holdingy), zákazky na staniciach firmy | áno | Q1 |
| **Nástenka Peacekeeperov** | bez zmeny (bounty zákazky, vlastné tlačidlo) | áno | existuje |
| **Vesníci, kolónie** | nič nové; klebety odkazujú na nástenku | – | Q0 (klebety) |
| **Majster arény** `sb2_arena_master` | arénové udalosti a vstup do arény | – | R0 |

Úradník otvára pane cez interakciu (vzor colníka), žiadny dialógový strom. Jeho úvodná veta ostáva z presence (`presence.official.*`) podľa reputácie; Úhlavný nepriateľ nástenku nedostane (odmietnutie s dôvodom, `faction-reputation.md` 3.3).

### 3.2 Druhy zákaziek

Stĺpec **Vykonanie** je vždy existujúca cesta (skratky: **D** dodávka cez claim protokol zmlúv, **B** bounty arc `BountyGenerator` + `sb2_bounty_report`, **E** stretnutie `sb2_encounter` v instancii, **X** boss encounter, **V** návšteva).

| `kind` | Signál (stav) | Dávateľ | Vykonanie | Po splnení (efekt) | Bez zásahu | Fáza |
|---|---|---|---|---|---|---|
| `relief_delivery` | availability kategórie ≤ 0,5 / blokáda (existuje) | úradník, terminál, obchodník | D | cena −, vplyv vydavateľa + (existuje) | nedostatok trvá, FIS hlad | existuje |
| `war_supply` | vojna F ↔ G ≥ 2 dni, hub F s availability `medicine`/`fuel` ≤ 0,6 | úradník F, terminál | D (šablóna zmlúv, dnes `enabled: false`) | cena a hlad na hube F −, vplyv F +0,02, reputácia u G −20 × podiel | hub F hladuje, F slabne vo vojne (R1 mier príde za jej horších podmienok) | Q0 |
| `market_survey` | stanica v dosahu 2 skokov, ktorej ceny hráči nevideli ≥ 5 dní (zastarané, `known_stations[].last_seen_day`) | úradník, terminál | V: pristátie na stanici a otvorenie obchodníka alebo terminálu (registrácia už existuje) | ceny stanice čerstvé pre skupinku (zrkadlo), almanach presnejší, `market_survey` v Deníku | ceny ostávajú zastarané (riadok „zastarané o 6 dní“) | Q0 |
| `unrest_suppression` | okupovaná stanica firmy s U ≥ 40 (`station-assault.md` 5.4) | veliteľský pult | B: cieľ „agitátor“ (`bountytarget`, rasa bývalého vlastníka), koniec `capture_bounty` v systéme stanice | U −15 v nasledujúcom dennom kroku; ak U ≥ 60, riziko vzbury sa prepočíta hneď (karta ukáže novú šancu) | U rastie podľa vzorca, vzbura od 60 | Q1 |
| `raid_preempt` | nájazd 08 vo fáze varovania, zostáva ≥ 1 h hrania | veliteľský pult, terminál holdingu | E: šablóna `sb2_enc_camp` (zhromaždisko nájazdníkov), director mód `clear` | sila nájazdu × 0,65; padne veliteľ nájazdu → nájazd **zrušený** (`raid.cancelled`), agresia útočníka −1 | nájazd príde v plnej sile v ohlásený deň | Q1 |
| `company_supply` | stanica alebo holding firmy s availability kategórie ≤ 0,5, alebo ťažobná základňa bez paliva | veliteľský pult | D: šablóna zmlúv s `issuer = "@co"` a výplatou z pokladnice | ako `relief_delivery` + `@co` vplyv `escort`-like +0,005; riadok v knihe firmy „Miro dodal 120 obväzov“ | príjem stanice nižší (nedostatok) | Q1 |
| `boss_hunt` | hlásenie o bossovi (4.4) | úradník frakcie postihnutej stanice, terminál | X na planéte alebo E v instancii (4.6) | efekt hlásenia (4.4): zrušený tlak, reputácia, vplyv, gang | tlak hlásenia pokračuje do `max_days` | B1 |
| `arena_event` | vojnové hry (vlastník arény vo vojne), sezóna arény | majster arény, terminál | aréna R1 | reputácia vlastníka, titul šampióna | nič | R1 |

Vedome **nie sú** v zozname: „zabi N monštier“, „prines 10 kusov hocičoho“, „doprav list“. Nemajú signál v stave galaxie.

### 3.3 Generovanie (denný krok)

Nový krok `ctx.jobs.afterFaction` v `sb2_economy_day.universeDay`, za zmluvami a bounty ponukami (aby videl ich stav a neduplikoval), pred `ctx.faction_events`. Vstup je iba stav hosta; Deník sa používa na text (`why.chain`), nikdy na rozhodnutie.

1. Uprav existujúce zákazky `job`: expirácia (`d ≥ expires_day`), zánik signálu (`void` s dôvodom), uzavretie vyriešených, uvoľnenie rezervácií.
2. Kandidáti = pre každý zapnutý druh (zoradené podľa `priority` zostupne, potom id) každý **signál**, ktorý spĺňa trigger. Signál má kľúč (`sig`), napr. `unrest:fenrir_hub`, `raid:raid_0007`, `sight:bs_0012`, `stale:kepler_02`.
3. Vyradiť: signál už má otvorenú alebo rozbehnutú zákazku (jedna zákazka na signál), `cooldown[kind|station]` nevypršal, stanica má `max_open_per_station`, druh má `max_per_kind`.
4. Skóre = `priority + urgency`, kde `urgency ∈ [0, 1]` je normalizovaná naliehavosť signálu (U/100, `1 − hodiny_do_nájazdu / okno`, dni hlásenia / `max_days`, vek cien / 10). Zoradiť zostupne, potom `station_id`, `sig`.
5. Vybrať, kým `open_total < max_open_total`. Seed všetkých náhod (cieľ, svet) `sb2_prng.hash(world_seed, "job", kind, sig, d)`.
6. Zapísať záznam, udalosť `job.posted`, kľúč zrkadla `j/<id>`.

**Catch-up:** pri dobiehaní viacerých dní sa expirácie a zánik signálov vyhodnotia pre každý deň, nové zákazky vzniknú iba v poslednom dni okna (vzor zmlúv 12), takže po návrate z dlhej pauzy nepríde lavína.

**Stropy (default, config):** `max_open_total` 10 (iba zdroj `job`; zmluvy a bounty majú vlastné), `max_open_per_station` 2, `max_per_kind` 3, `cooldown_days` 3. Nástenka ako celok ukáže najviac `board.max_cards` 40 kariet, zoradených podľa vzdialenosti a termínu; filter „iba táto stanica“.

### 3.4 Karta zákazky (čitateľnosť)

```
[BOJ] Potlačte nepokoje na Kepler Relay                         vydáva: firma Hvězdný prach
Prečo: okupácia od d.151 (útok firmy) → nepokoje 46/100, +1,6 za deň            [Deník #1930]
Po splnení: nepokoje −15 (46 → 31) · riziko vzbury zajtra 0 % (dnes 0 %, od 60 rastie)
Bez zásahu: nepokoje 60 v deň 160 → vzbura 20 %/deň
Cieľ: agitátor (Apex), systém Kepler · odmena 650 px z pokladnice · reputácia Apex −20
Termín: d.158 (zostáva 3 h 10 min hrania)                               [Prijať] [Pre skupinu]
```

- Čas v hodinách hrania (ekonomický deň = 30 min hrania, `economy-system.md` 2.1).
- Riadok **Konkurencia** (ak je): „konvoj z Kepleru dorazí d.150 s 80 ks, zmluva sa zmenší“, „zákazku už prijal Miro (d.151)“, „gang Steel Snakes presúva poručíka o 2 dni“.
- Riadok **Riziko** pri bojových druhoch: úroveň nepriateľov (threat systému), očakávané vlny („2–3 vlny po ~5“), veliteľ áno/nie, ničenie blokov áno/nie.

### 3.5 Prijatie, co-op, zlyhanie a expirácia

| Téma | Pravidlo |
|---|---|
| `accept = open` | žiadne prijatie; kto splní skôr, berie (vzor zmlúv 6) |
| `accept = commit` | **Prijať** vytvorí sledovací quest `sb2_job_track` (titul, text a ciele z i18n v jazyku hráča, `quest.setLocation` na systém, kompas na planétu po jej určení) a podľa vykonania arc (B) alebo kontakt v navigácii (E/X); žiadna záloha ani pokuta |
| **Pre skupinu** | prijatie pošle zrkadlom `j/<id>.party = [uuid]`; klienti online členov skupinky si sledovací quest spustia sami (idempotentne podľa `id`); offline člen ho dostane pri ďalšom prihlásení, ak zákazka ešte beží |
| Viac hráčov, jeden signál | **prvý rieši**: efekt v galaxii raz (dedupe `report_id`, vzor bounty 3.6); ďalší, ktorí zákazku dokončia neskôr (napr. vlastný bounty arc), dostanú plnú odmenu bez efektu a kartu „už vyriešené hráčom X“ |
| Zlyhanie | prirodzený následok signálu (nájazd príde, nepokoje rastú), **nie** trest za zákazku; reputácia sa nemení okrem vlastných činov (zabitia podľa F12) |
| Signál zanikol pred splnením | zákazka `void` s dôvodom („nájazd sa skončil skôr“, „vzbura už prebehla“); sledovací quest skončí so správou; rozbehnutý arc sa dohrá, odmena ostáva, efekt `void` (vzor bounty 7) |
| Expirácia | `expires_day` = koniec signálu alebo `duration_days`, čo príde skôr; karta ukáže oboje |
| Stredná cesta (čiastočný úspech) | iba pri druhoch s mierou (E: `cleared/total`; D: dodané množstvo); efekt pomerne, odmena pomerne |

### 3.6 Odmeny a škálovanie

Odmeny sú v **pásmach vanilla bounty**, aby sa nič z FU balansu nezmenilo:

```
band_px(kind)   = vanilla základ pásma z assignment.config (minor 350 / major 1000 / capstone 2500)
                  × FU násobok peňazí podľa tieru systému (bountyRanks.rewardMultipliers.money, čítané za behu)
reward_px       = round(band_px × kind.reward_scale × (1 + 0,25 × urgency))
```

| Druh | Pásmo | `reward_scale` | Kto platí | Reputácia (zdroj `job`, `faction-reputation.md`) | Iné |
|---|---|---|---|---|---|
| `market_survey` | minor | 0,4 | vydavateľ (razba, malá) | vydavateľ +10 | – |
| `unrest_suppression` | major | 0,5 | **pokladnica firmy** | bývalý vlastník −20 | U −15 |
| `raid_preempt` | major | 1,0 | frakcia holdingu / obeť útočníka; pri holdingu firmy pokladnica | útočník −40, jeho nepriatelia +20 | sila nájazdu |
| `company_supply` | podľa zmluvy (`unit_reward`) | – | pokladnica | – | kniha firmy |
| `boss_hunt` | major alebo capstone (4.4) | 1,0 | frakcia postihnutej stanice; bez vydavateľa razba × 0,8 | vydavateľ +60 | treasure pool bossa (4.8) |

- **Pokladnica firmy** = presun z kolektívneho fondu jednotlivcovi (nulový súčet), nič sa nerazí. Firma si výšku nastaví percentom (`job_pay_pct`, default 50 % pásma); karta ukáže „650 px z pokladnice (zostatok 12 400 px)“. Bez dostatku v pokladnici sa zákazka firmy nevypíše (a pult to povie).
- Reputácia ide novým zdrojom `job` s denným stropom +80 na (hráč, frakcia) a stropom zdroja +699 (Ctený), teda rovnako ako zmluvy; Spojenca nedá samotná nástenka.
- Denný strop odmien: najviac `max_rewarded_per_player_day` (6) zákaziek zdroja `job` s pixelovou odmenou na hráča a ekonomický deň; ďalšie sa dajú splniť pre efekt, karta povie „dnes bez odmeny (6/6)“.
- Žiadne itemy okrem (a) treasure poolov bossov (4.8), (b) dokladov a medailí s cenou 0 (`content-v05.md` R14), (c) datapadu gangu (`gang-networks.md` 4.3).

### 3.7 Proti zneužitiu

| Zneužitie | Ochrana |
|---|---|
| Vyrobiť si signál (vykúpiť stanicu, aby vznikla dodávka) | zmluvy skrývajú item na stanici zmluvy (existuje); `company_supply` platí pokladnica (nulový súčet), takže vlastný nedostatok neprináša zisk |
| Nechať nepokoje narásť, aby bola zákazka | platí vlastná pokladnica a okupácia je riziko; farmenie stratí peniaze |
| Opakovať tú istú zákazku | jeden signál = jedna zákazka; `cooldown[kind|station]` 3 dni; efekt idempotentný (`report_id`) |
| `market_survey` lietaním tam a späť | strop 1 na stanicu za `cooldown_days`, odmena minor × 0,4, stanica musí mať ceny staršie ako 5 dní |
| Co-op: všetci 8 hráči dokončia ten istý arc | efekt raz; odmena každému (vzor bounty), ale v dennom strope 6 |
| Summon boss ako „hlásenie“ | hlásenia vznikajú iba zo stavu (4.4); summony (`context.kind = summon`) ich nikdy nerušia ani nevytvárajú |
| Klient klame výsledok | trust-based co-op (vision): host overí tvar, token, stav a stropy, nie pravdivosť |

### 3.8 Rozdiel voči zmluvám, bounty a orbitálnym udalostiam

| | Zmluvy 02 | Bounty 25 / gangy 27 | Orbitálne udalosti 33 | Nové druhy `job` |
|---|---|---|---|---|
| Vykonanie | dodávka tovaru | vanilla arc, cieľ NPC | scéna v instancii pri objekte systému | návšteva, arc, stretnutie, boss |
| Signál | nedostatok, blokáda | blokáda, vojna, gang | strata konvoja, palivo, vojna | okupácia, nájazd, zastarané ceny, boss, potreby firmy |
| Stav a protokol | vlastný | vlastný | vlastný | `sb2_job_state` |
| Nástenka | áno (zdroj) | áno (zdroj), Peacekeeperi ostávajú | áno (zdroj) | áno |

Nové druhy teda **nepridávajú druhú cestu** k tomu, čo už existuje; iba vypĺňajú signály, ktoré zatiaľ nemali akciu.

---

## 4. Bossovia: varianty, viac bossov, hlásenia, vodcovia gangov

### 4.1 Čo pridávame k `docs/bosses.md`

| Časť | Nové | Čo ostáva z `bosses.md` |
|---|---|---|
| Varianty (4.2) | modifikátory v JSON podľa frakcie, regiónu, hrozby a stavu | spawn, level z threatu, co-op HP, leash, report, odmeny |
| Viac bossov (4.3) | definície stretnutí so slotmi (spolu, za sebou, boss + družina) | encounter stagehand, F11/F12 |
| Hlásenia (4.4) | udalosť galaxie, ktorá tlačí na systémy a rodí zákazku `boss_hunt` | kontexty `war_commander`, `raid_commander`, `gang_warlord` |
| Vodcovia gangov (4.5) | stretnutie vodca + vojnový stroj | spúšťač z `gang-networks.md` (odhalenie šéfa) |

### 4.2 Varianty (modifikátory)

Variant = 0–2 **modifikátory** (3 pri capstone), vybrané deterministicky pri vzniku hlásenia alebo stretnutia (`sb2_prng.hash(world_seed, "bossvar", encounter_id)`), nie pri spawne, takže karta ich ukáže vopred a co-op vidí to isté.

Každý modifikátor má **zdroj v stave** (podmienku) a **čitateľný dôvod** na karte: „Vyhladovaná (nedostatok potravín na Fenrir Hub 11 dní)“.

| Modifikátor (`boss.mod.<id>`) | Podmienka (`when`) | Efekt (`apply`) | Dôvod na karte |
|---|---|---|---|
| `veteran` Veterán | vojna frakcie ≥ 7 dní alebo veliteľ utiekol (bosses 3.6) | level +1 (clamp `level.max`) | „ostrieľaný vo vojne s Floranmi (9 dní)“ |
| `armored` Obrnený | frakcia s tagom `heavy` (Apex, Glitch v configu) | `protection` +15 | „výzbroj Miniknogu“ |
| `starved` Vyhladovaný | availability potravín na najbližšej stanici ≤ 0,3 ≥ 5 dní | HP × 0,85, sila × 1,15, efekt `rage` | „hladomor na Fenrir Hub (11 dní)“ |
| `escorted` S družinou | sila gangu ≥ 0,7 alebo agresia frakcie ≥ 4 | +2 družina na fázu (súpiska frakcie/gangu, cez `sb2_wave_core`) | „gang Steel Snakes v plnej sile (82 %)“ |
| `fortified` Opevnený | blokáda frakcie v systéme alebo hlavná stanica | HP × 1,3 | „blokáda Apexov nad systémom“ |
| `electrified` Nabitý | planéta s hazardom elektriny (FU biome tag) | efekt `electrified` | „búrkový svet“ |
| `camouflaged` Maskovaný | archetyp gangu `smugglers` | efekt `camouflage50` | „pašerácka výstroj“ |
| `frontier` Z pohraničia | systém bez sféry (max vplyv < prah) v pomenovanom sektore s tagom `frontier` | level +1, pool +1 kolo | „pohraničie bez zákona“ |

Pravidlá:

- **Stropy spolu:** HP × ≤ 1,6, sila × ≤ 1,3, level + ≤ 2, družina ≤ 4 na fázu. Prekročenie sa orezáva v poradí modifikátorov a karta ukáže orezanie („strop variantu“).
- Efekty sú **existujúce** vanilla/FU status efekty odkazom (rovnaký zoznam používa vanilla `spawn_entities.lua`); mená overí zámok obsahu `tools/fu_content_refs.json` (content C0) a za behu chýbajúci efekt = modifikátor sa preskočí s warn raz (boss príde bez neho, karta to v ďalšom vykreslení povie).
- Aplikácia pri spawne: level a HP cez spawn parametre (rovnaká cesta ako co-op HP v `sb2_boss_logic`), status efekty cez `world.callScriptedEntity(id, "status.setPersistentEffects", "sb2_variant", effects)` (vzor `glitchmissionmanager.lua`, predpoklad B-P1), ochrana cez `statusSettings`. FU imunity bossa majú prednosť (imúnny boss efekt ignoruje; karta to vie z `root.monsterParameters` a modifikátor vôbec nevyberie).
- Meno: prefix z i18n pred menom bossa („Vyhladovaná Kráľovná škodcov“), jeden prefix (prvý modifikátor).
- Varianty platia pre: hlásenia (4.4), velitelov `sb2_commander` (frakcia je zdrojom), arénu (sezónne pravidlá 5.2); **nie** pre summony z oltára (tie ostávajú „čisté“, otázka 7).

### 4.3 Viac bossov v jednom stretnutí

| Typ (`encounters.<id>.mode`) | Priebeh | Príklad | HP |
|---|---|---|---|
| `together` (duo/trio) | všetci sloty naraz; stretnutie končí, keď padnú všetci | vodca gangu + vojnový stroj (4.5) | každý slot × `slot_hp` (0,75 pri dvoch, 0,6 pri troch) × co-op |
| `sequence` (rukavica) | ďalší slot po smrti predchádzajúceho, prestávka `between_seconds` (10) | aréna: Dreadwing → Shockhopper → Kostný drak | každý slot × 1,0 × co-op |
| `retinue` (boss + družina) | boss a vlny družiny z `sb2_wave_core` (mód `boss`), družina sa dopĺňa pri prahoch HP bossa (0,75 / 0,5 / 0,25) | Kráľovná škodcov + zplodenci | boss × co-op, družina podľa rozpočtu vlny |

- Stav drží ten istý encounter stagehand (`sb2_boss_encounter`), rozšírený o zoznam slotov: `slots = [{ boss_id, entity_unique_id, state }]`; výsledok `defeated` až keď sú všetky sloty `dead`, `escaped` ak veliteľ utiekol (slot s `retreat_health`).
- **Health bary:** každý slot má vlastný „Special“ bar (vanilla `setDamageBar`, F11 pre NPC). Či engine vykreslí dva bary čitateľne, overí sonda B-P2; ak nie, F70 (skupinový bar stretnutia).
- `together` a `sequence` s bossmi, ktorí ničia bloky (Dreadwing, Kostný drak), sa spúšťajú **iba v instancii** (4.6).
- Report ostáva jeden na stretnutie (`report_id` stagehandu); F12 smrti jednotlivých slotov sa preskočia prefixom `sb2_boss_` (existujúci dedupe `bosses.md` 12).

### 4.4 Hlásenia o bossoch (udalosti galaxie)

Hlásenie je **stav v galaxii**: niekde sa objavil boss, lebo sa niečo stalo, a kým trvá, niečo sa zhoršuje. Z hlásenia vznikne zákazka `boss_hunt` (3.2).

| Hlásenie (`sightings.<id>`) | Spúšťač (denný krok) | Boss (existujúci obsah odkazom) | Kde | Tlak, kým trvá (`pressure`) | Po porážke | Pásmo |
|---|---|---|---|---|---|---|
| `pest_queen` Kráľovná škodcov | stanica s exportom `food` má availability potravín ≤ 0,35 ≥ 3 dni, alebo zmluva `relief_delivery` na potraviny expirovala nesplnená | FU `bighairyfrankboss` (Megarachnid) ako zástupca, kým nevznikne vlastný boss (`bosses.md` otázka 9) | planéta v systéme stanice, na povrchu (4.6) | produkcia `food` stanice × 0,75 s dôvodom `reason.pests` („−25 % produkcia: škodcovia“) | dôvod zmizne, vplyv vlastníka +0,02, reputácia vlastníka +60 | major |
| `convoy_hunter` Lovec konvojov | ≥ 2 `convoy.lost` na trasách cez systém za 5 dní s hlavným zdrojom `gang` alebo `war` | poručík gangu (vzhľad zo seedu, `gang-networks.md`) alebo `sb2_commander` frakcie | instancia `sb2_enc_convoy` (šablóna eskorty B1), mód `retinue` | riziko konvojov v systéme +0,10 (`sb2_convoy_risk`, dôvod `risk.hunter`) | riziko −, gang: poručík `caught` alebo `ranks −2`, 2 fakty do spisu | major |
| `warmachine` Vojnový stroj | gang so silou ≥ 0,7 má územie so svetom biómu `metalworks`/`urbanwasteland` (FU) | FU `warbot` | planéta územia gangu, na povrchu | sila gangu nemôže klesnúť pod 0,5 radovými úlovkami („stroj chráni územie“) | gang `ranks −2`, odveta gangu možná (zámer, `gang-networks.md` 5) | major |
| `war_commander` | existuje (bounty kind) | `sb2_commander` | bounty arc | vojna (existuje) | existuje | capstone |
| `raid_commander` | existuje (nájazdy) | `sb2_commander` | nájazd | nájazd | nájazd končí ústupom | capstone |
| `gang_warlord` | odhalenie šéfa gangu (`gang-networks.md` 3.4) | vodca + vojnový stroj (4.5) | instancia `sb2_enc_hideout` | sila gangu (existuje) | rozpad alebo nástupca (existuje) | capstone |

Posledné tri riadky nemajú nový spúšťač: hlásenie iba **zrkadlí** existujúcu udalosť do rovnakého tvaru (karta bossa, Deník), aby hráč videl všetkých bossov galaxie na jednom mieste. Zákazka pre ne ostáva zákazkou zdroja (bounty, nájazd).

Životný cyklus hlásenia: `rumor` (systém známy, planéta nie; denník s=2) → `located` (klient pri prílete do systému určí svet ako bounty úkryt: prvý zápis vyhráva; s=1) → `engaged` (stretnutie beží) → `resolved` / `escaped` (veliteľ, +1 deň) / `expired` (`max_days` 10, boss „odtiahol“, tlak končí, denník s=2 „Kráľovná škodcov zmizla, produkcia sa vracia“). Strop aktívnych hlásení `max_active` 4 v galaxii, 1 na systém.

Prečo tlak: bez neho by sa hlásenie dalo ignorovať zadarmo a boss by bol iba ďalší loot. S tlakom vzniká rozhodnutie „letím teraz, alebo najprv zmluva“, a kronika zloží „blokáda → hlad → škodcovia → Miro a Gamma zabili kráľovnú → produkcia sa vrátila“.

### 4.5 Vodcovia gangov (`gang_warlord`, B2)

- Nahrádza vanilla `bountytarget` v zákazke `gang_boss` od v1.0 (`gang-networks.md` 6 riadok Bossovia). Vo v0.5 ostáva vanilla cieľ.
- Stretnutie `together`: **vodca** (`sb2_gang_boss` = `sb2_commander` s klobúkom a `capstoneColor` gangu, meno zo seedu gangu, ústup pri 15 % HP) + **vojnový stroj** podľa archetypu (`pirates`: FU `warbot`; `mercenaries`: Shockhopper `robotboss` s prefixom „Žoldniersky“; `smugglers`: bez stroja, `retinue` s maskovanými `gangmember`).
- Miesto: instancia `sb2_enc_hideout` (úkryt gangu: vanilla dlaždice, `protected`, 160 × 80, kotvy pre sloty a družinu), vstup ako eskorta B (kontakt v navigácii v systéme úkrytu alebo priamy skok, check-in, token).
- Výsledok: `defeated` → `boss caught` v `sb2_gang_rules` (rozpad/nástupca, `gang-networks.md` 3.5); `escaped` (vodca ušiel, stroj padol) → gang `ranks −3`, šéf sa skryje, spis si pamätá identitu; pamätajúci si velitelia (`bosses.md` 3.6) platia rovnako pre vodcov.

### 4.6 Kde spawnúť bezpečne

| Podmienka | Miesto | Prečo |
|---|---|---|
| jeden boss, **neničí bloky**, zviera/monštrum sveta (Megarachnid, War Bot) | **planéta** cez `sb2_boss_encounter` (všetky kontroly `bosses.md` 3.1: povrch, voľné nebo, nie kolónia do 40 dlaždíc, 1 súboj na svet, boss bez `persistent`, leash 60 s) | vyzerá prirodzene („niečo žije na Fenrir IV“), hráč ho hľadá v teréne |
| ničí bloky, **viac bossov**, NPC velitelia s družinou, vodca gangu | **instancia** `sb2_enc_*` (chránená, dočasná, `disableDeathDrops`) | žiadny hráčsky ani FU svet sa nepoškodí; co-op vstupuje check-inom |
| planéta odmietnutá (kolónia, žiadny voľný povrch na 3 svetoch systému) | prepnúť na instanciu `sb2_enc_bossden` s rovnakým bossom | vždy hrateľné, dôvod na karte |

Vanilla aj FU misie, kde títo bossovia žijú pôvodne (Glitch misia, penguin misie, biómy pavúkov), sa nemenia.

### 4.7 Co-op škálovanie

- HP: existujúci vzorec `1 + 0,5 × (n − 1)`, najviac 4 počítaní (`bosses.md` 3.5), počítaný raz pri spawne; pri `sequence` pri spawne každého slotu (neskorý hráč zväčší ďalšieho bossa, nie bežiaceho).
- Družina: rozpočet `sb2_wave_core` × (1 + 0,5 × (hráči − 1)), strop `alive_cap` 12 + 2 na hráča (max 20).
- Damage bossov sa nemení (FU veterán v skupine nemá umierať rýchlejšie).
- Účastník = prítomný v `arena_radius` alebo v instancii aspoň 60 s pred porážkou posledného slotu (vzor `convoy-escort-b.md` 7.2).

### 4.8 Odmeny za bossov

| Čo | Pravidlo |
|---|---|
| Pixely | pásmo hlásenia (major / capstone) podľa 3.6, každému účastníkovi (max 4 hody, `bosses.md` 3.4) |
| Korisť | náš pool `sb2_boss_<id>_t<tier>` (vzor `sb2_bosses.treasurepools`): FU materiály tieru a **odkaz** na existujúci FU pool bossa rovnakého tieru (napr. `warbotTreasure`) najviac 1 kolo; modifikátor `frontier` +1 kolo materiálov; kalibrácia: nikdy nad FU bossom rovnakého tieru |
| Reputácia | zdroj `boss_hunt` (vydavateľ +60, denný strop +120, strop zdroja +699) |
| Vplyv | efekt hlásenia (4.4) cez FIS `external` |
| Trofej | od v1.0 podľa rozhodnutia `bosses.md` otázka 4 (trofej ako komodita); do vtedy kódex bossa a medaila frakcie pri prvej porážke daného hlásenia |
| Nič | zbrane, brnenia, unikátne vybavenie |

### 4.9 Karta bossa a Deník

Karta (mockup C) ukazuje: meno s prefixom variantu, úroveň a jej zdroj, miesto (systém, planéta alebo „neznáma, priletieť do systému“), frakciu alebo gang, modifikátory s dôvodmi, sloty stretnutia, co-op HP pre aktuálny počet hráčov v systéme, ničenie blokov, tlak („−25 % produkcia potravín od d.151“), odmeny, termín (`max_days`), reťaz príčin v Deníku (`boss.sighting` ← `market.shortage` ← `faction.blockade_start`). Tlačidlá: Navigovať, Prijať pre skupinu, Otvoriť v Deníku.

Nové typy Deníka sú v 9.6; `boss.defeated` dostane aditívny parameter `variant` (kľúč prvého modifikátora).

---

## 5. Arény na staniciach (`sb2_arena`)

### 5.1 Kde aréna je

| Možnosť | Za | Proti | Verdikt |
|---|---|---|---|
| A. Fyzická miestnosť na cudzej FU/vanilla stanici | „skutočná“ aréna | stanica je cudzí svet, rozloženie náhodné, zmena dungeonu = prepis FU (`content-v05.md` 4.2) | nie |
| **B. Instancia vstupujúca zo stanice** (vzor vanilla Nuru → `instanceworld:arena1`) | bezpečná, chránená, dočasná; jedna šablóna pre všetky stanice; co-op cez check-in | „brána“ namiesto miestnosti | **áno** |
| C. Miestnosť na našej stanici `sb2_station_*` | fyzická | iba naše stanice | v2.0 ako portál v module „aréna“ stanice, vedie do tej istej instancie |

**Návrh B.** Na stanici je **majster arény** `sb2_arena_master` (prezentačné NPC, `persistent: false`, vzor úradníka, rasa vlastníka) a od R1 plagát/portál objekt na staniciach firmy. Interakcia otvorí panel arény (mockup D). **Vstúpiť** = warp do `InstanceWorld:sb2_arena_<šablóna>:<uuid>:<level>` (uuid zo seedu behu), check-in a token ako `convoy-escort-b.md` 4.4. Aréna existuje na stanici, ak: stanica je registrovaná v ekonomike, má vlastníka sféry alebo firmu, tier ≥ 2 a nie je pod blokádou ani v boji o stanicu.

Šablóny instancie podľa povahy vlastníka (v R0 jedna generická, ďalšie sú iba dáta): `pit` (gladiátorská jama, vanilla dlaždice a `arenaflametrap` odkazom), `holo` (simulačná hala, Glitch/Human), `cage` (gangová klietka, R1 pre gangové udalosti). Rozmer 200 × 100 dlaždíc (Kostný drak potrebuje 26 × 20 a voľný priestor), `protected`, `spawningEnabled false`, `disableDeathDrops true`, gravitácia a vzduch, kotvy `sb2_arena_spawn_*` (8–12) a `sb2_arena_boss_*` (2–3), divácka plošina mimo bojiska.

### 5.2 Režimy

| Režim (`mode`) | Cieľ | Koniec | Skóre (do rebríčka) | Fáza |
|---|---|---|---|---|
| `waves` Vlny | prežiť čo najviac vĺn (rastúci rozpočet) | všetci účastníci mŕtvi alebo vonku, alebo `waves_max` (12) | vlny × 1000 − smrti × 100 + zostávajúci čas vlny v s | R0 |
| `gauntlet` Rukavica bossov | poraziť 3–5 bossov za sebou (mód `sequence` 4.3) | padne posledný boss alebo všetci vonku | bossovia × 2000 − čas v s − smrti × 200 | R0 |
| `timed` Časovka | vyčistiť pevnú sadu 5 vĺn čo najrýchlejšie | sada vyčistená, `time_limit` (600 s) | čas (menej = lepšie), smrti ako trest +15 s | R0 |
| `hold` Kráľ kopca | držať bod (mód `hold` z útoku) | čas alebo strata bodu | držané sekundy | R1 (dáta) |
| `wargames` Vojnové hry | vlny so súpiskou nepriateľa vlastníka | ako `waves` | ako `waves` | R1 |

**Ligy** (obtiažnosť): Bronz / Striebro / Zlato = level NPC `threatLevel stanice − 1 / + 0 / + 1` (clamp 1..10,4), rozpočet × 0,8 / 1,0 / 1,25. Liga je súčasť kľúča rebríčka.

**Sezónne pravidlá:** každá sezóna (`season_days` 14 ekonomických dní = 7 h hrania) má seedom vybranú sadu 1–2 modifikátorov zo 4.2 pre nepriateľov arény (napr. „Obrnení“, „S družinou“) a jedno pravidlo arény z dát (`low_gravity` cez vlastnosť instancie, `flame_traps` zapnuté pasce, `no_heal` vypnuté liečenie z objektov arény). Pravidlá sú viditeľné na paneli pred vstupom, rovnaké pre celú skupinku.

### 5.3 Director a `sb2_wave_core` (fáza W0)

Vlny sa dnes píšu tretíkrát (eskorta B navrhuje, nájazdy navrhujú, útok A0 má kód). Preto **W0 vyčlení jadro** z existujúceho `Director` v `sb2_assault_world.lua` do čistého modulu `sb2_wave_core` **bez zmeny správania útoku** (testy útoku prejdú bez zmeny):

| Do jadra (čisté, testovateľné) | Ostáva v directore (svet) |
|---|---|
| fronta spawnov (1 jednotka / 0,5 s), `waveBudget(cfg, budget, players)`, výber roly v vlne seedom, prah živých (`next_wave_alive_ratio` 0,3), interval vlny (90 s), `alive_cap`, co-op škálovanie pri štarte vlny, počítadlá `cleared/total`, veliteľ v poslednej vlne, vyhodnotenie výhry/prehry/času podľa **módu** | spawn entít, výber kotvy (mimo dohľadu), HUD, check-in, správy hostovi, upratanie, uspatie a záloha (iba útok) |

Módy jadra (`mode`): `hold` (útok, existuje), `integrity` (eskorta B), `clear` (vyčistiť všetko: `raid_preempt`, časovka), `survive` (vlny arény bez konca do prehry), `sequence` (rukavica bossov, sloty 4.3), `boss` (družina viazaná na HP bossa). Mód je iba funkcia `evaluate(state, dt) -> outcome | nil` a pravidlo ďalšej vlny; všetko ostatné zdieľajú.

**Director arény** `sb2_arena_director` (stagehand v instancii, `scriptDelta` 60 = 1 s mimo fronty spawnov): brífing 10 s („Liga Striebro · sezóna 3 · nepriatelia Obrnení“), vlny z jadra, HUD `sb2_encounter_hud` s módom `arena` („Vlna 4/12 · 06:12 · skóre 3 870 · nepriatelia 7“), výsledok hostovi (`arenaResult`, outbox cez prítomného hráča, vzor `raids.md` P6), despawn zvyškov. Nová návšteva instancie po výsledku nespawne nič; ďalší beh = nové uuid.

### 5.4 Súpiska nepriateľov zo stavu galaxie

Aréna nie je izolovaná: **kto v nej bojuje, určuje galaxia**.

| Zdroj súpisky (`rosters.<id>`) | Kedy sa použije | Nepriatelia |
|---|---|---|
| `gladiators` | vždy (základ) | vanilla `arenabruiser`, `arenafighter`, `arenapyro`, `arenashooter`, `arenahunter` odkazom, `dropPools` prepísané na `[]`, rasa podľa povahy šablóny |
| `faction_enemy` | vlastník arény je vo vojne (wargames, R1) alebo sezóna „Vojnové zajatie“ | `sb2_raider_<nepriateľ>_<rola>` (`raids.md` 6.4), fallback `sb2_defender_*` z útoku A0 |
| `gang` | gang má územie v systéme stanice | `gangmember` s klobúkom a farbou gangu; v aréne vyhraté vlny gangu dajú gangu `ranks −1` najviac raz za sezónu („vyzvali sme ich do klietky“) |
| `fauna` | planéty systému | monštrá z FU/vanilla spawn typov tieru systému (zoznam mien odkazom, overený zámkom) |
| `bestiary` (R1) | bossovia, ktorých skupinka v galaxii porazila (`sb2_boss_state.stats.defeated`) | sloty rukavice: summony a FU bossovia s registrom (`sb2_boss_registry`), iba ak majú `arena_ok` v configu |

Výber súpisky pre beh: váhy z configu × podmienky stavu; karta arény ich vypíše („Súpiska: gladiátori 60 %, Steel Snakes 40 % (gang v systéme)“).

### 5.5 Pravidlá behu

| Téma | Pravidlo |
|---|---|
| Štart | ktokoľvek zo skupinky na stanici zvolí režim a ligu, zaplatí vstupné za seba; ostatní sa pridajú tlačidlom „Pridať sa“ do začiatku 2. vlny (alebo 2. bossa), potom je beh uzavretý (čestné poradie v rebríčku) |
| Vstupné | `fee = fee_base (100 px) × tier stanice`, reputačná zľava vlastníka (`faction-reputation.md` 3.3 stupnica), u vlastnej arény firmy člen platí do pokladnice (nulový súčet) |
| Smrť | hráč je z behu **vyradený**, respawn na lodi (vanilla, bez straty vecí); návrat do behu nie je (čestnosť rebríčka); s F71 alebo sondou R-P3 respawn v diváckej lóži |
| Odchod | ako smrť; všetci vonku → koniec behu so skóre v danom okamihu |
| Pád hosta / klienta | director drží stav, výsledok cez outbox prítomného hráča; ak sa instancia zatvorí bez výsledku, beh sa nezapíše (žiadne skóre, vstupné sa nevracia, log info) |
| Súbežnosť | najviac `max_runs_per_station` 1 naraz (jedna instancia na stanicu), v galaxii `max_active_runs` 2 |
| Bez PvP | všetci hráči v instancii sú v tíme hráčov; `damageTeam` NPC je `enemy`; žiadny režim „hráč proti hráčovi“ |

### 5.6 Rebríčky (kamaráti, bez PvP)

- **Kľúč rebríčka:** `stanica × režim × liga × kategória veľkosti` (Sólo, Dvojica, Skupina 3–4, Partia 5–8). Porovnávajú sa iba rovnako veľké tímy.
- **Záznam:** `{ score, waves|bosses|time_s, deaths, names[], day, season }`; meno hráča je identita (vzor reputácie 5.3).
- **Sezóna a večné:** aktuálna sezóna top 5, večný rebríček top 3; po konci sezóny sa sezónny archivuje iba ako víťaz (`champions[]`, najviac 8 sezón).
- **Zdieľanie:** zrkadlo F4 kľúč `ar/<station>` (iba top 3 aktuálnej sezóny, ≤ 400 B), plné tabuľky správou `sb2.universe.arenaBoard` pri otvorení panela.
- **Denník:** `arena.record` (nový rekord stanice v kategórii, s=1; s=2, ak prekoná večný), `arena.champion` (koniec sezóny, s=2); klebety staníc ho vedia povedať („vraj Miro a Gamma dali Jamu Floranov na 11 vĺn“).
- Rebríček nie je súťaž medzi skupinami ani online tabuľka: je to pamäť vašej galaxie.

### 5.7 Odmeny a ich limity

| Odmena | Pravidlo | Limit |
|---|---|---|
| Pixely | prvé dokončenie (výhra časovky, ≥ 5 vĺn, všetci bossovia) za ekonomický deň, režim a hráča: `minor` pásmo × liga (0,75 / 1,0 / 1,5) | 1 za (hráč, režim, deň); opakovanie iba pre rebríček |
| Reputácia | vlastník arény, zdroj `arena` +10 za odmenené dokončenie | denný strop +20, strop zdroja +299 (Dôveryhodný), Ctený z arény nie |
| Trofej | koniec sezóny: víťaz kategórie v Zlatej lige dostane vanilla `trophygold` (Striebro `trophysilver`, Bronz `trophybronze`) **odkazom**, odovzdá majster arény pri návšteve | 1 na hráča a sezónu |
| Titul | „Šampión Jamy Floranov (sezóna 3)“ v paneli, v klebetách a v Deníku; vanilla klobúk `arenachampion` za 3 víťazstvá sezón na tej istej stanici | raz |
| Nič | zbrane, brnenia, materiály, FU pooly | – |

Vstupné u frakčnej arény je **pixel sink** (zmizne), takže aréna nemôže byť čistým zdrojom peňazí: odmena za deň ≈ 1–2 behy vstupného.

### 5.8 Vlastník arény: frakcia alebo firma

| | Frakčná aréna (vlastník sféry) | Aréna firmy (stanica vlastnená firmou, R1) |
|---|---|---|
| Vznik | automaticky na stanici, ktorá spĺňa 5.1 | po prevzatí stanice firmou; zapína sa na veliteľskom pulte (jednorazovo `arena_setup` 2 000 px × tier do knihy) |
| Vstupné | sink | do pokladnice; nastaviteľné `fee_mult` 0,5–2,0 |
| Príjem | – | `arena_income = arena_base (40) × tier × popularity` denne, `popularity = clamp(0,5 + 0,1 × behy za 7 dní + 0,2 × nový rekord sezóny, 0,5, 1,5)`, strop **25 % základného príjmu stanice** (`player-power.md` 6.3); údržba `20 × tier`; riadok knihy `arena_income` |
| Súpiska | podľa vlastníka a stavu | firma môže zvoliť sezónne pravidlo z ponuky (3 možnosti seedom) |
| Reputácia | vlastník | žiadna (firma nie je frakcia); `@co` vplyv na stanici +0,002 za deň s aspoň 1 behom („aréna priťahuje ľudí“), strop 0,01 za týždeň |
| Pri strate stanice | – | aréna prejde na nového vlastníka, rebríčky ostávajú (sú pamäť stanice) |

### 5.9 Väzby späť do systémov

| Systém | Čo aréna robí | Čo z neho číta |
|---|---|---|
| Reputácia | zdroj `arena` | zľava vstupného, prístup (Nepriateľ a horší nemá prístup do frakčnej arény) |
| Gangy | vyhraté vlny gangu v aréne: `ranks −1` raz za sezónu a gang | súpiska `gang` |
| Frakcie / vojna | vojnové hry; výhra nad súpiskou nepriateľa: reputácia vlastníka + (strop zdroja) | vojny, agresia |
| Bossovia | bestiár z porazených bossov galaxie | `sb2_boss_state.stats` |
| Firma | príjem, nastavenia, kniha | vlastníctvo stanice |
| Deník, klebety | rekordy, šampióni | – |

---

## 6. Výkon

| Miesto | Frekvencia | Cena (odhad) |
|---|---|---|
| Denný krok zákaziek (`ctx.jobs`) | raz za ekonomický deň | O(signály) ≈ stanice × druhy ≈ 96 × 4 + hlásenia ≤ 4: < 0,3 ms |
| Hlásenia o bossoch (v tom istom kroku) | raz za deň | O(stanice + konvoje dňa + gangy) < 0,1 ms |
| Adaptéry nástenky | iba pri otvorení panelu / Refresh | O(karty ≤ 60), klient |
| Sledovací quest `sb2_job_track` | `updateDelta` 60 (1 s), porovnanie stavu zo zrkadla | O(1) |
| Boss encounter so slotmi | 1 Hz | `entityExists` + `entityHealth` na slot (≤ 3) + dotaz hráčov |
| Director arény / `raid_preempt` | 1 Hz + fronta spawnov 2 Hz | ≤ 20 NPC, dotaz hráčov, jadro O(fronta) |
| Rebríček | pri výsledku behu | O(top 5) vloženie |

Nič per frame na serveri mimo bežiaceho boja. Stav: `sb2_job_state` ≤ 32 KiB, `sb2_boss_state.sightings` ≤ 4 KiB, `sb2_arena_state` ≤ 32 KiB; zrkadlo `j/` ≤ 3 KB, `ar/` ≤ 2 KB.

---

## 7. Edge cases a zlyhania (no silent failures)

| Prípad | Správanie | Trieda |
|---|---|---|
| `sb2_job_state` / `sb2_arena_state` neznáma `schema_version` | fail-closed: nič sa nenačíta ani neprepíše, error v logu, modul vypnutý, ostatné systémy bežia, panel „Zakázky/Aréna sú po chybe vypnuté, pozri log“ | P1 |
| Neplatný config (neznámy `trigger.type`, `exec`, `mode`, modifikátor bez `when`) | chyba s názvom poľa pri init, modul sa nespustí | P1 |
| Výnimka v `ctx.jobs` počas `universeDay` | `pcall`, deň sa dokončí, error s dňom (vzor bounty/zmluvy) | P1 |
| Adaptér zdroja zlyhá (zmenený tvar stavu zmlúv) | karta zdroja sa vynechá, nástenka ukáže riadok „zdroj Zmluvy nedostupný“, warn raz | P2 |
| Monster alebo NPC typ chýba (update FU) | `pcall(root.monsterParameters/npcConfig)` pri prvom spawne; hlásenie sa nevytvorí, slot arény sa vynechá, rukavica skráti; warn raz s typom | P1 |
| Status efekt modifikátora chýba | modifikátor sa preskočí, warn raz | P2 |
| Hlásenie: žiadny vhodný svet v systéme | prepnutie na `sb2_enc_bossden` (4.6) | – |
| Hráč v aréne, instancia sa uvoľní | beh bez výsledku sa nezapíše, log info | – |
| Dva hráči naraz štartujú beh na tej istej stanici | host atomicky pridelí jedno uuid, druhý dostane „Pridať sa“ | – |
| Vodca gangu utečie a gang medzitým zanikne | efekt `void`, odmena ostáva, Deník „gang sa už rozpadol“ | – |
| Zákazka firmy, pokladnica medzitým prázdna | výplata, čo sa dá, zvyšok ako dlh v knihe (`job_debt`) s riadkom; nová zákazka firmy sa nevypíše, kým je dlh | – |
| Okupácia skončila pred splnením `unrest_suppression` | `void`, arc sa dohrá, odmena z pokladnice podľa nastavenia `pay_on_void` (default áno) | – |
| Catch-up 10 dní | hlásenia môžu expirovať, tlak sa aplikoval každý deň (deterministicky); nové iba v poslednom dni | – |
| Sezóna arény skončí počas behu | beh sa zapíše do sezóny, v ktorej začal | – |

---

## 8. Kto čo vlastní (prehľad pre systems-coder)

| Modul / súbor | Kontext | Vlastní | Typ |
|---|---|---|---|
| `sb2_job_config.lua` | čistý | validácia `sb2_jobs.config` | nový |
| `sb2_job_state.lua` | čistý | schéma, stropy, dedupe, fail-closed | nový |
| `sb2_job_board.lua` | čistý | denný krok: signály, výber, expirácia, void, efekty a external reporty, drafty Deníka | nový |
| `sb2_job_envelope.lua` | čistý | adaptéry zdrojov → obálka 3.1.1, vety Prečo/Po splnení/Bez zásahu | nový |
| `sb2_job_host.lua` | universe host | správy, `before/afterFaction`, zrkadlo `j/` | nový |
| `interface/scripted/sb2_jobs/` + `sb2_job_panel.lua` | ScriptPane | nástenka (terminál, úradník, obchodník F15, pult) | nový (nahrádza záložku Zakázky, tá zostane ako filter `src = contract`) |
| `quests/sb2/sb2_job_track.questtemplate` + `.lua` | quest | sledovací quest (titul, ciele, `setLocation`) | nový |
| `sb2_boss_variants.lua` | čistý | výber modifikátorov, stropy, dôvody | nový |
| `sb2_boss_sightings.lua` | čistý | spúšťače, životný cyklus, tlak | nový |
| `sb2_boss_encounter.lua`, `sb2_boss_logic.lua` | world / čistý | sloty, módy `together/sequence/retinue`, varianty pri spawne | rozšírenie |
| `sb2_wave_core.lua` | čistý | jadro vĺn a módy (5.3) | nový (vyčlenený zo `sb2_assault_world.lua`) |
| `sb2_assault_world.lua` | world | `Director` volá jadro | refaktor bez zmeny správania |
| `sb2_arena_config.lua`, `sb2_arena_state.lua`, `sb2_arena_rules.lua` | čistý | config, rebríčky, odmeny, príjem | nový |
| `sb2_arena_host.lua` | universe host | beh, check-in, výsledok, sezóny | nový |
| `sb2_arena_director.lua` + stagehand | world | director arény | nový |
| `mod/dungeons/sb2_arena/`, `mod/dungeons/sb2_enc_camp/`, `sb2_enc_hideout/`, `sb2_enc_bossden/` + `instance_worlds.config.patch` (`add`) | assety | instancie | nový |
| `sb2_arena_master.npctype` | npc | majster arény (vzor úradníka) | nový |
| `sb2_economy_day` | čistý | `ctx.jobs`, spojenie external reportov | rozšírenie |
| `sb2_contract_*` | čistý | šablóny `war_supply` (zapnúť), `company_supply` (`issuer = "@co"`, výplata z pokladnice) | rozšírenie |
| `sb2_gang_rules`, `sb2_convoy_risk`, `sb2_supply`, `sb2_raids`, okupácia A0 | čistý | príjem efektov (external, risk, produkcia, sila nájazdu, U) | rozšírenie (aditívne) |
| `sb2_rep_config` | config | zdroje `job`, `boss_hunt`, `arena` | rozšírenie |
| `sb2_event_types.config`, `lang/*.config` | – | typy a texty | rozšírenie |

**Čo ostáva nedotknuté:** vanilla/FU questy a ich generátor, bounty nástenka a arcy, vanilla arény a Floran questy, FU Grand Arena, summony z oltára (okrem aditívneho parametra `variant` v reporte), FU bossovia a ich pooly.

---

## 9. Dátové štruktúry

Konvencie: každý perzistentný JSON má `schema_version`, správy majú `v`, migrácie cez `sb2_migrations` s backupom, aditívne polia bez bumpu (chýbajúce = default, zlý typ = chyba).

### 9.1 Config `mod/configs/sb2_jobs.config` (schema 1)

```json
{
  "schema_version": 1,
  "enabled": true,
  "limits": { "max_open_total": 10, "max_open_per_station": 2, "max_per_kind": 3, "cooldown_days": 3,
              "closed_retention_days": 10, "state_max_bytes": 32768, "max_rewarded_per_player_day": 6 },
  "board":  { "sources": ["contract", "bounty", "escort", "orbital", "job", "arena"], "max_cards": 40,
              "givers": { "official": { "filter": "issuer_or_station", "rep_min_exclusive": "honored" },
                          "terminal": { "filter": "all" }, "merchant": { "filter": "station" },
                          "console": { "filter": "company" } } },
  "reward_bands": { "minor": 350, "major": 1000, "capstone": 2500, "money_mult_from": "/quests/bounty/assignment.config" },
  "kinds": {
    "market_survey": { "enabled": true, "priority": 5, "exec": "visit",
      "trigger": { "type": "stale_prices", "min_age_days": 1, "max_jumps": 2 },
      "band": "minor", "reward_scale": 0.4, "duration_days": 4, "accept": "open",
      "effects": { "mirror_refresh": true }, "rep": { "issuer": 10 }, "tags": ["trade"] },
    "unrest_suppression": { "enabled": true, "priority": 20, "exec": "bounty_arc",
      "trigger": { "type": "occupation_unrest", "min_unrest": 40 },
      "target": { "npc": "bountytarget", "species_from": "former_owner", "end_step": "capture_bounty" },
      "band": "major", "reward_scale": 0.5, "paid_by": "treasury", "duration_days": 6, "accept": "commit",
      "effects": { "unrest": -15 }, "rep": { "former_owner": -20 }, "tags": ["combat", "company"] },
    "raid_preempt": { "enabled": true, "priority": 25, "exec": "encounter", "template": "sb2_enc_camp", "mode": "clear",
      "trigger": { "type": "raid_warning", "min_hours_left": 1.0 },
      "band": "major", "reward_scale": 1.0, "accept": "commit",
      "effects": { "raid_strength_mult": 0.65, "commander_cancels": true, "attacker_aggression": -1 },
      "rep": { "attacker": -40, "attacker_enemies": 20 }, "tags": ["combat"] },
    "boss_hunt": { "enabled": true, "priority": 30, "exec": "boss", "trigger": { "type": "boss_sighting" },
      "band_from": "sighting", "reward_scale": 1.0, "accept": "commit", "tags": ["combat", "boss"] }
  }
}
```

Známe `trigger.type`: `stale_prices`, `occupation_unrest`, `raid_warning`, `boss_sighting`; známe `exec`: `visit`, `bounty_arc`, `encounter`, `boss`. Neznáma hodnota = chyba validácie. Extension mod pridá druh patchom `add /kinds/<id>` s existujúcim `trigger.type` a `exec` a i18n kľúčmi `job.title.<id>`, `job.why.<id>`; nový `trigger.type` vyžaduje Lua (public hook v1.0, `onJobSignals`).

### 9.2 Universe stav `sb2_job_state` (schema 1)

```json
{ "schema_version": 1, "next_seq": 14,
  "jobs": { "jb_0013": { "kind": "raid_preempt", "sig": "raid:raid_0007", "station_id": "vres_holding", "system_key": "system_98_402_3",
      "issuer": "@co", "tier": 4, "posted_day": 151, "expires_day": 153, "status": "accepted",
      "why": { "key": "job.why.raid_warning", "params": { "faction": "apex", "day": 153, "d": 11.2 }, "chain": [ { "log_uid": "u_3f9c_e1", "n": 1921 } ] },
      "reward_px": 2250, "accepted_by": ["Miro"], "party": ["uuid_a", "uuid_b"],
      "encounter": { "id": "en_0042", "uuid": "9c1f…", "progress": { "cleared": 0, "total": 3 } },
      "resolved": null, "log_n": 1924 } },
  "cooldowns": { "raid_preempt|vres_holding": 156 },
  "rewarded": { "day": 151, "by_player": { "uuid_a": 2 } },
  "pending_external": [ { "id": "job:jb_0012", "kind": "unrest", "station_id": "kepler_relay", "delta": -15 } ],
  "resolved_ring": ["job:jb_0011"],
  "stats": { "posted": 13, "resolved": 7, "expired": 3, "void": 2 },
  "migration_history": [] }
```

### 9.3 Rozšírenie `sb2_bosses.config` (aditívne, schema ostáva 1)

```json
{
  "variants": {
    "max_mods": 2, "max_mods_capstone": 3, "caps": { "hp_mult": 1.6, "power_mult": 1.3, "level_plus": 2, "retinue_per_phase": 4 },
    "mods": {
      "starved":  { "when": { "type": "food_availability", "max": 0.3, "min_days": 5, "scope": "nearest_station" },
                    "apply": { "hp_mult": 0.85, "power_mult": 1.15, "effects": ["rage"] }, "weight": 3 },
      "armored":  { "when": { "type": "faction_tag", "tag": "heavy" }, "apply": { "protection_add": 15 }, "weight": 2 },
      "veteran":  { "when": { "type": "war_days", "min": 7 }, "apply": { "level_plus": 1 }, "weight": 2 },
      "escorted": { "when": { "any": [ { "type": "gang_strength", "min": 0.7 }, { "type": "faction_aggression", "min": 4 } ] },
                    "apply": { "retinue": 2 }, "weight": 2 },
      "camouflaged": { "when": { "type": "gang_archetype", "is": "smugglers" }, "apply": { "effects": ["camouflage50"] }, "weight": 1 }
    }
  },
  "encounters": {
    "gang_warlord_pirates": { "mode": "together", "instance": "sb2_enc_hideout",
      "slots": [ { "npc": "sb2_gang_boss", "anchor": "sb2_arena_boss_1", "hp": 0.75, "retreat_health": 0.15 },
                 { "monster": "warbot", "anchor": "sb2_arena_boss_2", "hp": 0.75 } ] },
    "beta_gauntlet": { "mode": "sequence", "instance": "sb2_arena_pit", "between_seconds": 10,
      "slots": [ { "boss": "dreadwing" }, { "boss": "shockhopper" }, { "boss": "bonedragon" } ] },
    "pest_queen": { "mode": "retinue", "where": "planet_or_den",
      "slots": [ { "monster": "bighairyfrankboss", "hp": 1.0 } ], "retinue": { "roster": "fauna_spiders", "at_hp": [0.75, 0.5, 0.25] } }
  },
  "sightings": {
    "max_active": 4, "max_per_system": 1, "max_days": 10,
    "defs": {
      "pest_queen": { "trigger": { "type": "food_export_shortage", "max_availability": 0.35, "min_days": 3 },
                      "encounter": "pest_queen", "band": "major", "severity": 3,
                      "pressure": { "type": "production", "category": "food", "mult": 0.75, "reason": "reason.pests" },
                      "resolve": { "influence_owner": 0.02, "rep_owner": 60 } },
      "convoy_hunter": { "trigger": { "type": "convoy_losses", "min": 2, "window_days": 5, "sources": ["gang", "war"] },
                         "encounter": "convoy_hunter", "band": "major", "severity": 3,
                         "pressure": { "type": "convoy_risk", "add": 0.10, "reason": "risk.hunter" },
                         "resolve": { "gang_ranks": -2, "gang_facts": 2 } },
      "warmachine": { "trigger": { "type": "gang_biome", "min_strength": 0.7, "biomes": ["metalworks", "urbanwasteland"] },
                      "encounter": "warmachine", "band": "major", "severity": 2,
                      "pressure": { "type": "gang_floor", "min_strength": 0.5 }, "resolve": { "gang_ranks": -2 } }
    }
  }
}
```

Validácia (rozšírenie `sb2_boss_config`): `mode` z {`together`, `sequence`, `retinue`}, 1–3 sloty (`sequence` 2–5), každý slot práve jeden z `boss` (kľúč `bosses`), `monster`, `npc`; `when.type` a `pressure.type` zo známeho zoznamu; stropy kladné. Monster/NPC typy a efekty sa overujú pri prvom použití (`pcall`), nie pri štarte.

### 9.4 Universe stav: `sb2_boss_state.sightings` (aditívne pole)

```json
"sightings": { "bs_0012": { "def": "pest_queen", "system_key": "system_120_455_7", "station_id": "fenrir_hub", "world": null,
   "status": "rumor", "mods": ["starved", "escorted"], "level": 6, "since_day": 151, "expires_day": 161,
   "cause": { "log_uid": "u_3f9c_e1", "n": 1897 }, "job_id": "jb_0014", "log_n": 1912 } },
"sighting_seq": 12
```

### 9.5 Config `mod/configs/sb2_arena.config` (schema 1) a stav `sb2_arena_state` (schema 1)

```json
{
  "schema_version": 1, "enabled": true,
  "eligibility": { "min_tier": 2, "requires_owner": true, "blocked_if": ["blockade", "assault"] },
  "limits": { "max_runs_per_station": 1, "max_active_runs": 2, "join_until_wave": 2, "season_days": 14,
              "state_max_bytes": 32768, "board_top_season": 5, "board_top_all": 3, "champions_keep": 8 },
  "fee": { "base_px": 100, "per": "station_tier", "rep_discount": true },
  "leagues": { "bronze": { "level": -1, "budget": 0.8, "reward": 0.75 }, "silver": { "level": 0, "budget": 1.0, "reward": 1.0 },
               "gold": { "level": 1, "budget": 1.25, "reward": 1.5 } },
  "modes": {
    "waves":    { "core_mode": "survive", "waves_max": 12, "score": { "wave": 1000, "death": -100, "time_left_s": 1 }, "reward_min_waves": 5 },
    "gauntlet": { "core_mode": "sequence", "encounter_pool": ["beta_gauntlet"], "score": { "boss": 2000, "second": -1, "death": -200 } },
    "timed":    { "core_mode": "clear", "waves": 5, "time_limit_s": 600, "death_penalty_s": 15 }
  },
  "templates": { "pit": { "instance": "sb2_arena_pit", "for_tags": ["default"] } },
  "rosters": {
    "gladiators": { "weight": 60, "npcs": ["arenabruiser", "arenafighter", "arenapyro", "arenashooter", "arenahunter"], "drop_pools": [] },
    "gang":       { "weight": 40, "when": { "type": "gang_in_system" }, "npcs": ["gangmember"] },
    "faction_enemy": { "weight": 50, "when": { "type": "owner_at_war" }, "npcs_from": "raid_forces" }
  },
  "rewards": { "band": "minor", "per": "player_mode_day", "rep_source": "arena", "trophies": ["trophybronze", "trophysilver", "trophygold"],
               "champion_hat": { "item": "arenachampion", "seasons": 3 } },
  "company": { "enabled": false, "setup_px_per_tier": 2000, "income_base": 40, "upkeep_per_tier": 20,
               "income_cap_share_of_station": 0.25, "fee_mult": [0.5, 2.0], "co_influence_per_day": 0.002, "co_influence_week_cap": 0.01 }
}
```

```json
{ "schema_version": 1, "season": { "n": 3, "start_day": 140, "rules": ["armored", "flame_traps"] },
  "arenas": { "fenrir_hub": { "owner": "floran", "runs_7d": [151, 151, 152],
    "boards": { "waves|silver|duo": { "season": [ { "score": 11240, "waves": 11, "deaths": 1, "names": ["Miro", "Gamma"], "day": 151 } ],
                                       "all": [ { "score": 11240, "waves": 11, "deaths": 1, "names": ["Miro", "Gamma"], "day": 151, "season": 3 } ] } },
    "champions": [ { "season": 2, "key": "waves|gold|solo", "name": "Rasto" } ] } },
  "active_runs": { "ar_0031": { "station_id": "fenrir_hub", "mode": "waves", "league": "silver", "uuid": "…", "token": "…",
                                "players": ["uuid_a", "uuid_b"], "started_clock": 266700.0 } },
  "rewarded": { "day": 151, "keys": { "uuid_a|waves": true } }, "result_ring": ["ar_0030"], "migration_history": [] }
```

### 9.6 Denník (`sb2_event_types.config`, bloky `// jobs`, `// bosses`, `// arena`)

| `t` | `s` | `p` | Príčiny `c` |
|---|---|---|---|
| `job.posted` | 2 | `kind` (`lang:job.title`), `station`, `reward` | `why.chain` (max 3) |
| `job.resolved` | 2 | `kind`, `station`, `players` (počet), `outcome` (`enum:full|partial`) | `job.posted` |
| `job.expired` / `job.void` | 1 | `kind`, `station`, `reason` (`lang:job.void`) | `job.posted` |
| `boss.sighting` | 3 | `boss`, `system`, `mod` (`lang:boss.mod`), `pressure` (`lang:boss.pressure`) | spúšťač (`st:<s>:food`, `convoy.lost`, `gang:<id>`) |
| `boss.sighting_ended` | 2 | `boss`, `system`, `outcome` (`enum:resolved|escaped|expired`) | `boss.sighting` |
| `boss.defeated` | bez zmeny | + aditívny `variant` | + `boss.sighting` |
| `raid.cancelled` | 3 | `faction`, `holding` | `job.resolved` |
| `arena.record` | 1 / 2 | `station`, `mode`, `league`, `size`, `score`, `players` | – |
| `arena.champion` | 2 | `station`, `season`, `player` | `arena.record` |

Kľúče v `cause_index`: `jb:<id>`, `bs:<id>`, `ar:<station>`.

### 9.7 Správy (protokol `v = 1`)

| Správa | Kto → kto | Odpoveď |
|---|---|---|
| `sb2.universe.jobs { station_id?, giver }` | pane → host | `{ ok, cards = [obálka] }` (zdroj `job` + agregácia zrkadiel ostatných) |
| `sb2.universe.jobAccept { v, job_id, party?: bool }` | pane → host | `{ ok, track = { title_key, params, location }, exec = { arc_seed? , encounter? } }` / `{ ok = false, reason = closed|taken|rep|limit|disabled }` |
| `sb2.universe.jobReport { v, job_id, report_id, outcome, measure? }` | klient / director → host | `{ ok, result = accepted|duplicate|void, reward_px }` |
| `sb2.universe.arenaStart { v, station_id, mode, league }` / `arenaJoin { v, run_id }` | pane → host | `{ ok, warp, token }` / `{ ok = false, reason = busy|fee|rep|closed }` |
| `sb2.universe.arenaResult { v, run_id, token, score, stats, participants }` | director → host (outbox) | `{ ok, result = accepted|duplicate, record?: bool, rewards }` |
| `sb2.universe.arenaBoard { station_id }` | pane → host | `{ ok, boards }` |

Zrkadlo F4: `j/<id>` (≤ 180 B: `k, st, s, ex, rw, p` party, `w` why key), `bs/<id>` (≤ 120 B), `ar/<station>` (≤ 400 B).

### 9.8 i18n

`job.title.*`, `job.why.*`, `job.fx.*`, `job.na.*`, `job.comp.*`, `job.void.*`, `job.card.*`, `boss.mod.*` (meno a dôvod), `boss.pressure.*`, `boss.sighting.*`, `reason.pests`, `risk.hunter`, `arena.*` (panel, režimy, ligy, pravidlá, HUD, chyby), `event.job.*`, `event.boss.sighting*`, `event.arena.*`, `presence.arena_master.*` vo všetkých troch balíkoch (en, sk, cs); existujúci test kontroluje zhodu kľúčov a placeholderov.

---

## 10. Engine (návrh riadkov pre `docs/engine-fork.md` sekciu 3; doc sa tu needituje)

Všetko v tomto dokumente ide **bez novej engine zmeny**. Používa existujúce riadky: F4 (zrkadlo), F11 (boss bar NPC), F12 (`entityDeath`), F15 (tlačidlo v okne obchodníka), F16 (duplicitné unique id), F34 (mod storage); voliteľne F26 (parametre instancie pri warpe: liga a sezóna bez check-inu), F49 (odstránenie kontaktu v navigácii po výsledku), F51 (rádio s tlačidlom „Pripojiť sa“ pri hlásení o bossovi).

Najvyššie obsadené číslo pri písaní: F69 (`docs/planet-conquest.md`, vetva `assault-a0-fix`). Návrh nových riadkov **F70–F71**, oba voliteľné a iba podľa sondy; koordinátor potvrdí rozsah, ak paralelne vzniká iný dokument.

| # | Funkcia | Prečo Lua nestačí | Náročnosť | Upstream | Fáza |
|---|---|---|---|---|---|
| F70 | Skupinový health bar stretnutia: `world.setEncounterBar(key, { title, entities = [id], mode = "sum" \| "each" } \| nil)` zo servera; klienti v dosahu vidia jeden bar s menom stretnutia (súčet HP slotov) namiesto 2–3 samostatných „Special“ barov | Lua nevie vykresliť HUD prvok všetkým klientom bez vlastného pane; samostatné bary nemusia byť čitateľné | S | možno | B1, **iba ak** sonda B-P2 ukáže, že dva „Special“ bary sa prekrývajú alebo sa ukáže iba jeden |
| F71 | Respawn hráča vo svete instancie (divácka lóža): vlastnosť instancie `respawnInWorld` alebo `world.setPlayerRespawnPoint(uuid, pos)` na dočasnom svete | vanilla instancie (misie, výzvy) respawnujú na lodi; vyradený hráč by mohol sledovať beh skupinky | S | možno | R0, **iba ak** sonda R-P3 ukáže, že engine kľúč nemá |

Test riadkov: **F70** gtest: dva monštrá v jednom bare, súčet HP klesá, smrť jedného ostane v súčte ako 0, `nil` bar odstráni; in-game duo vodca + stroj. **F71** gtest: smrť v instancii s nastaveným bodom = respawn v nej, bez nastavenia = loď; in-game vyradený hráč v lóži, beh pokračuje.

---

## 11. Fázy

| Fáza | Verzia | Obsah | Závislosti |
|---|---|---|---|
| **Q0 – „Jedna nástenka“** | v0.5 | obálka a adaptéry (zmluvy, bounty ponuky, eskorty, orbitálne udalosti), pane `sb2_jobs` (terminál: záložka Zakázky ako celá nástenka; úradník frakcie; F15 obchodník), Prečo/Po splnení/Bez zásahu, zapnutá šablóna `war_supply`, druh `market_survey`, `sb2_job_state` + denný krok, sledovací quest `sb2_job_track`, zdroj reputácie `job`, klebety odkazujú na nástenku | zmluvy 02 a bounty 25 **overené v hre**, presence C1, Deník |
| **B0 – „Varianty“** | v0.5+ | `variants` pre velitelov `sb2_commander` a pre budúce hlásenia, karta bossa (len zobrazenie pre existujúcich velitelov), parameter `variant` v `boss.defeated` | summony a velitelia overení v hre (`bosses.md` 11.5), sonda B-P1 |
| **W0 – „Jadro vĺn“** | v1.0 | vyčlenenie `sb2_wave_core` zo `sb2_assault_world.Director` (módy `hold` + nové `clear`, `survive`, `sequence`, `boss`), testy útoku bez zmeny | **opravy A0 zlúčené** a A0 overené v hre (kontrola kódu prebieha) |
| **Q1 – „Zákazky zo stavu“** | v1.0 | `unrest_suppression` (okupácia A0), `raid_preempt` (nájazdy B + `sb2_enc_camp` nad W0), `company_supply` (šablóna zmlúv s pokladnicou, veliteľský pult ako dávateľ), Prijať pre skupinu | Q0, W0, **Player Power P1 overené v hre**, nájazdy B, eskorta B0 (`sb2_encounter`) |
| **B1 – „Hlásenia o bossoch“** | v1.0 | `sightings` (pest_queen, convoy_hunter, warmachine + zrkadlenie existujúcich), tlak, `boss_hunt`, sloty `together/sequence/retinue`, instancia `sb2_enc_bossden`, odmeny 4.8 | Q1, B0, W0, gangy 27 (warmachine, convoy_hunter), sondy B-P2, B-P3; F70 iba ak treba |
| **R0 – „Aréna“** | v1.0 | majster arény, panel, instancia `sb2_arena_pit`, režimy `waves`, `gauntlet` (beta trio), `timed`, ligy, sezóny s pravidlami, súpisky `gladiators`/`gang`/`faction_enemy`, rebríčky, odmeny a vstupné, Deník a klebety | W0, reputácia 05, presence, sondy R-P1–R-P3; F71 iba ak treba |
| **B2 – „Vodcovia gangov“** | v1.0 | `gang_warlord` (vodca + stroj) v `sb2_enc_hideout`, pamäť velitelov (`bosses.md` 3.6) | B1, gangy 27 |
| **R1 – „Aréna firmy“** | v1.0+ | aréna na stanici firmy (príjem, nastavenia, výber pravidla), `hold`, `wargames`, bestiár porazených bossov, `arena_event` na nástenke | R0, P2 (flotila netreba, iba vlastníctvo) |
| R2 – „Turnaje“ | v2.0 | turnaje frakcií a gangov so stávkami (roadmapa), NPC šampióni s pamäťou | R1, agendy frakcií |

Brzda z `CLAUDE.md` platí: každá fáza až po overení predchádzajúcich systémov v hre. Poradie podľa hodnoty pre skupinku: **Q0 → W0 → R0 → Q1 → B1**, B0 kedykoľvek po teste velitelov (je malé).

---

## 12. Otvorené otázky pre autora (s navrhnutou odpoveďou)

| # | Otázka | Návrh |
|---|---|---|
| 1 | `vision.md` vylučuje „procedurálne questy s textom generovaným šablónami“. Platí výklad 0.1 (zákazky zo stavu s i18n vetami a číslami, žiadny príbehový generátor)? | **áno**; doplniť do vision Out of scope vetu: „Zákazky zo stavu (zmluvy, bounty, hlásenia) sú povolené: vznikajú iba zo stavu galaxie, ich text je pevná veta s parametrami stavu a ich výsledok sa vracia do systémov; naratívne questy so zápletkou a generovaným textom ostávajú mimo rozsahu.“ |
| 2 | Použiť vanilla generátor questov vesníkov pre zákazky? | **nie** (2.2): vidí iba okolie NPC, text je šablónový príbeh, vyžadoval by `replace`; vesníci iba odkazujú na nástenku cez klebety |
| 3 | Jedna nástenka: agregovať zdroje, alebo zlúčiť úložiská? | **agregovať** (3.1); žiadna migrácia hotových systémov |
| 4 | Prijímať frakčné bounty aj z nástenky (nielen u Peacekeeperov)? | **áno**, rovnaký klientsky kód (`BountyGenerator`), nástenka Peacekeeperov ostáva |
| 5 | Prijatie a tresty: otvorené ponuky pre dodávky, „commit“ bez pokuty pre boj? | **áno**; zálohy a pokuty až s rezerváciou zmlúv vo v1.0, ak playtest ukáže „zaberanie“ zákaziek |
| 6 | Zákazky firmy platí pokladnica (nulový súčet), nie razba? | **áno**; percento nastaviteľné na pulte (default 50 % pásma) |
| 7 | Varianty: najviac 2 modifikátory (3 capstone), HP ≤ 1,6×, sila ≤ 1,3×; summony z oltára bez variantov? | **áno**; summony ostávajú predvídateľné (hráč si ich privolal sám) |
| 8 | Kráľovná škodcov: FU Megarachnid (`bighairyfrankboss`) ako zástupca do vlastného bossa? | **áno**, odkazom, po sonde B-P3 (správanie mimo biómu pavúkov) |
| 9 | Hlásenia s tlakom (produkcia −25 %, riziko konvojov +0,10), aby sa nedali ignorovať zadarmo? | **áno**, s `max_days` 10; tlak je na karte aj v cene s dôvodom |
| 10 | Aréna ako instancia zo stanice (majster arény), nie miestnosť na cudzej stanici? | **áno** (5.1 B); portál v module „aréna“ našich staníc vo v2.0 |
| 11 | Rebríček: iba v rámci vašej galaxie, kategórie podľa veľkosti tímu, sezóna 14 ekonomických dní? | **áno**; žiadne PvP, žiadna online tabuľka |
| 12 | Smrť v aréne = vyradenie z behu (bez návratu)? | **áno** (čestnosť rebríčka); s F71 alebo kladnou sondou R-P3 divácka lóža |
| 13 | Odmeny arény: pixely iba prvé dokončenie za deň a režim, reputácia do Dôveryhodný, vanilla trofeje za sezónu, klobúk `arenachampion` za 3 sezóny? | **áno**; žiadne zbrane ani materiály |
| 14 | Aréna firmy s príjmom (strop 25 % základného príjmu stanice) a vstupné frakčnej arény ako sink? | **áno**, v R1 |
| 15 | Vyčleniť `sb2_wave_core` z útoku teraz (W0), alebo nechať eskortu B0 napísať jadro? | **z útoku, po zlúčení opráv A0**: je to jediný hotový kód; eskorta a nájazdy ho prevezmú |
| 16 | Číslovanie v roadmape: nové číslo, alebo rozšírenia? | zákazky = **rozšírenie 02** (nástenka), bossovia = **rozšírenie 26**, aréna = **nová feature 35 „Arény“** (presun riadku „Arény a preteky“ z v2.0: aréna v1.0, stávky a turnaje ostávajú v2.0) |
| 17 | Engine riadky F70 (skupinový boss bar) a F71 (respawn v instancii)? | **iba podľa sond** B-P2 a R-P3; do vtedy samostatné bary a respawn na lodi |
| 18 | Bestiár: porazení bossovia galaxie odomykajú sloty rukavice v aréne? | **áno, R1**; dáva porážke bossa druhý život v aréne a väzbu na Deník |
| 19 | Reputácia zdroja `job`: strop +699 (Ctený) ako zmluvy? | **áno**; Spojenec ostáva pre blokády a bounty zákazky |

---

## 13. Riziká

| Riziko | Dopad | Zmiernenie |
|---|---|---|
| Scope creep (tri systémy naraz) | nič nie je hotové | fázy s brzdou; Q0 a R0 sú samostatne hrateľné; B0 malé |
| Výklad vision (otázka 1) autor nepotvrdí | Q1/B1 bez mandátu | Q0 je iba zobrazenie existujúcich zákaziek, platí v každom výklade |
| Refaktor W0 rozbije útok A0 | regresia práve testovanej feature | W0 až po zlúčení opráv A0; jadro bez zmeny správania, rovnaké testy útoku + nové testy jadra |
| Nástenka zahltí hráča kartami | šum namiesto rozhodnutí | stropy zdrojov, `max_cards` 40, zoradenie podľa vzdialenosti, filter „iba táto stanica“, karta s jedným riadkom Prečo |
| Inflácia pixelov | ekonomika FU sa rozbije | pásma vanilla bounty, denné stropy, pokladnica pri zákazkách firmy, vstupné arény ako sink |
| FU update premenuje bossa, efekt alebo NPC | chýbajúce hlásenie, prázdny slot | `pcall` pri prvom použití, zámok obsahu C0, warn s menom typu, nikdy tichá chyba |
| Boss mimo svojho biómu sa správa zle (Megarachnid, War Bot) | zaseknutý boss, nehrateľné hlásenie | sondy B-P3; prepnutie na `sb2_enc_bossden` configom bez kódu |
| Bossovia ničiaci bloky na planéte | poškodený svet hráča | pravidlo 4.6: ničiaci a viacbossové iba v instancii; kontrola kolónie 40 dlaždíc |
| Co-op nesúlad rebríčka | sporné rekordy | výsledok iba od directora s tokenom, dedupe `run_id`, host je autorita |
| Výkon director + družina + 3 bossovia | TPS pod 55 | strop 20 NPC, 3 sloty, meranie F18 (`/sb2 perf`) pri sonde R-P1 |

---

## 14. Test plan

### 14.1 Unit testy (`python3 tools/run_lua_tests.py`, Lua 5.1/5.3/5.4)

1. Config zákaziek: platný prejde; neznámy `trigger.type`/`exec`, `max_open_total` < 1, druh bez `band` = chyba s názvom poľa.
2. Signály: `stale_prices` 4 dni → nič, 5 → kandidát; U 39 → nič, 40 → `unrest_suppression`; varovanie nájazdu 0,9 h pred → nič; hlásenie → `boss_hunt`.
3. Výber: jeden signál = jedna zákazka; cooldown; stropy (celkom, stanica, druh); determinizmus (rovnaký stav a seed = rovnaké id, poradie, cieľ); catch-up 10 dní = nové iba v poslednom dni.
4. Obálka: adaptér zmluvy, bounty ponuky, eskorty, orbitálnej udalosti a `job` dá platnú obálku s `why.chain`; chýbajúci zdroj = riadok „nedostupný“, nie chyba.
5. Odmeny: pásma × FU násobok × `reward_scale` × urgencia; pokladnica nulový súčet (zostatok − výplata = kniha); denný strop 6; `void` so `pay_on_void`.
6. Prvý rieši: dva reporty s rovnakým `report_id` → `accepted`, `duplicate`; druhý hráč s vlastným arcom dostane odmenu bez efektu.
7. Efekty: `unrest −15` do okupácie v dennom kroku; `raid_strength_mult 0,65` a `commander_cancels` → `raid.cancelled`; external reporty idempotentné (`external_applied`).
8. Varianty: podmienky (hlad 5 dní, vojna 7 dní, gang 0,7); stropy HP 1,6 / sila 1,3 / level +2 s orezaním v poradí; imúnny boss modifikátor nevyberie; determinizmus výberu.
9. Sloty: `together` výsledok až po všetkých; `sequence` spawne ďalší po smrti a prestávke; `retinue` doplní družinu pri 0,75/0,5/0,25; co-op HP per slot.
10. Hlásenia: spúšťače, `max_active` 4, 1 na systém, životný cyklus (rumor → located → resolved/escaped/expired), tlak aplikovaný každý deň a zrušený pri konci.
11. `sb2_wave_core`: módy `hold` (rovnaké výsledky ako doterajší `Director` na uložených scenároch útoku), `clear`, `survive`, `sequence`, `boss`; co-op rozpočet a `alive_cap`.
12. Aréna: skóre režimov, ligy, kľúč rebríčka podľa veľkosti tímu, vloženie do top 5/top 3, sezóna podľa začiatku behu, odmena iba prvé dokončenie za deň, trofej raz za sezónu, príjem firmy so stropom 25 %.
13. Fail-closed: neznáma `schema_version` v `sb2_job_state`, `sb2_arena_state` → chyba, bez zápisu; výnimka v `ctx.jobs` → deň dokončený.
14. Denník a i18n: nové typy v registri, príčiny; všetky kľúče v en/sk/cs so zhodnými placeholdermi.

### 14.2 In-game (autor, fork build v `C:\Users\rasti\sb2_engine`, hra pri inštalácii vypnutá)

1. **Q0:** na stanici Floranov u úradníka otvor nástenku: karty zmlúv, frakčných bounty a eskort v jednom zozname, každá s riadkom Prečo (klik otvorí Deník na zázname) a Po splnení. Terminál ukáže celú galaxiu, obchodník (F15) iba stanicu.
2. **Q0:** `market_survey`: nechaj stanicu 5 dní bez návštevy (admin „Ďalší deň“), karta vznikne; prilet a otvor obchodníka → `job.resolved`, ceny stanice v termináli čerstvé, odmena raz.
3. **Q0:** Prijať bounty z nástenky (nie u Peacekeeperov): arc sa spustí, cieľ je rovnaký ako z nástenky Peacekeeperov (seed).
4. **Q1:** po útoku A0 na okupovanej stanici U ≥ 40: pult ukáže `unrest_suppression` s výplatou z pokladnice; splň, v dennom kroku U −15 v paneli Územie, kniha „Miro: potlačenie nepokojov 650 px“.
5. **Q1:** nájazd vo fáze varovania: `raid_preempt`, Prijať pre skupinu (druhý hráč dostane sledovací quest), zhromaždisko v instancii, zabi veliteľa → `raid.cancelled`; druhý pokus bez veliteľa → nájazd príde s ~65 % sily (panel nájazdu to ukáže).
6. **B1:** vynúť hlad na stanici s exportom potravín (admin), po 3 dňoch `boss.sighting` „Kráľovná škodcov“, cena potravín má riadok „−25 % produkcia: škodcovia“; prílet do systému určí planétu, boss na povrchu s variantom „Vyhladovaná“ (efekt `rage` viditeľný), co-op HP v chate; po porážke dôvod zmizne v ďalšom dennom kroku.
7. **B1:** duo v instancii: dva bary (sonda B-P2), výsledok až po oboch, jeden report.
8. **R0:** u majstra arény na stanici tier 3: vstupné odpočítané, warp, brífing s ligou a sezónnym pravidlom, vlny z `sb2_wave_core`, HUD; zomri → respawn na lodi, skupinka pokračuje; koniec → rebríček Dvojica, `arena.record` v Deníku, odmena iba pri prvom dokončení dňa.
9. **R0:** rukavica bossov: Dreadwing → Shockhopper → Kostný drak v instancii (žiadne poškodenie cudzieho sveta, marker draka funguje), skóre podľa času.
10. **R0:** gang v systéme stanice → súpiska „Steel Snakes 40 %“, gangmemberi s klobúkom gangu, po výhre gang `ranks −1` raz za sezónu.
11. Výkon: `/sb2 perf` počas vlny 8 v Zlatej lige s 3 hráčmi; TPS ≥ 55.
12. Odolnosť: zabi proces počas behu arény → po reštarte žiadny zapísaný beh, žiadne zombie NPC, nový beh funguje.

### 14.3 Sondy pred kódom

| Sonda | Otázka | Kedy |
|---|---|---|
| J-P1 | sledovací quest spustený z ScriptPane (`player.startQuest`) vie `quest.setTitle/setText/setLocation` s textom v jazyku hráča a prežije reload | pred Q0 |
| B-P1 | status efekt cez `world.callScriptedEntity(id, "status.setPersistentEffects", …)` na summon bossa a `sb2_commander` platí a FU imunity ho odmietnu tam, kde majú | pred B0 |
| B-P2 | dva „Special“ bary naraz (dva bossovia) sú čitateľné | pred B1 (inak F70) |
| B-P3 | `bighairyfrankboss` a `warbot` spawnuté mimo svojich biómov cez `sb2_boss_encounter` nájdu cieľ, nezaseknú sa, smrť zachytí F12 | pred B1 |
| R-P1 | instancia arény: warp, check-in, token, director, 20 NPC, `/sb2 perf` (znovupoužiť sondu eskorty S1, ak prešla) | pred R0 |
| R-P2 | vanilla `arenabruiser` a spol. so spawn parametrom `dropPools: []` nedropnú pixely, správajú sa ako hostile mimo svojho dungeonu | pred R0 |
| R-P3 | existuje vlastnosť alebo API na respawn vo svete instancie (`respawnInWorld` v konfigurácii instancie / svete) | pred R0 (inak F71 alebo bez lóže) |

---

## Status

- **Verzia**: v1 návrh
- **Dátum**: 2027-01-01
- **Fáza**: prijaté; autor 2027-01-01 prijal navrhnuté odpovede na všetkých 19 otázok v sekcii 12 a vetu do `vision.md` (otázka 1); fáza Q0 implementovaná (W0 až po overení útoku A0 v hre); mockup 4 obrazoviek v scratchpade autora (nie v gite)
- **Q0 implementovaná 2027-01-01** (kód a unit testy, čaká in-game test, checklist blok 27): `sb2_jobs.config`, `sb2_job_config/state/board/envelope/host/panel`, `sb2_bounty_accept` (spoločný kód s nástenkou Peacekeeperov), pane `interface/scripted/sb2_jobs` (obchodník F15, úradník) a záložka Zakázky terminálu, quest `sb2_job_track`, druh `market_survey`, šablóna zmlúv `war_supply` zapnutá, zdroj reputácie `job` (+80 denne, strop +699), udalosti `job.*`, klebeta `job.posted`, zrkadlo `j/<id>`
- **Odchýlky od návrhu v Q0**: (1) Prečo ukazuje číslo záznamu Deníka (`[denník #n]`), klik naň Deník neotvorí; (2) zdroje eskorta a aréna ešte neexistujú, host ich prijme cez `jobCards(universe, day)` (`self.escort`, `self.arena`); orbitálne udalosti (O0) sú na nástenke cez `sb2_orbital_host:cards` iba ako informačné karty bez akcie a odmeny (scény zatiaľ nie sú; `auto_spawn` je od 2027-01-02 zapnutý); (3) „návšteva“ stanice = otvorený terminál alebo nástenka na nej, nie samotné pristátie ani obchod; (4) „2 skoky“ = `max_jumps` x `jump_distance` (40 jednotiek; `min_age_days` je od 2027-01-02 1 deň a vek sa bez terminálu počíta od posledného doručenia, t.j. aj od návštevy obchodníka) od niektorej nedávno videnej stanice, bez takej je v dosahu každá; (5) násobok odmeny berie tier stanice z poslednej návštevy cez nástenku (rank `bountyRanks[tier]`), pred ňou 1x; (6) exkluzívne zákazky od úrovne Ctený (`rep_min`) a „Pre skupinu“ prídu s Q1 (v Q0 ich žiadny druh nemá); (7) pane zmlúv `sb2_contracts` je nahradený nástenkou
- **Cieľová release**: Q0 v0.5, B0 v0.5+, W0/Q1/B1/R0/B2 v1.0, R1 v1.0+, R2 v2.0
- **Závislosti**: zmluvy 02 a bounty 25 overené v hre; presence C1; útok A0 (opravy zlúčené, overené) pre W0; Player Power P1 overené pre Q1; nájazdy B, eskorta B0 (`sb2_encounter`); gangy 27 pre B1/B2; reputácia 05; Deník; F4, F11, F12, F15, F16, F34; voliteľne F26, F49, F51; F70/F71 iba podľa sond
- **Súvisiace zmeny mimo tohto docu** (pri schválení): `docs/vision.md` (veta z otázky 1, iba autor), `docs/roadmap.md` (02 nástenka, 26 varianty a hlásenia, nová 35 Arény v1.0), `docs/engine-fork.md` (F70, F71 po sondách, autor), `docs/delivery-contracts.md` (šablóny `war_supply` zapnutá, `company_supply`, záložka Zakázky = nástenka), `docs/bounty-integration.md` (prijatie z nástenky), `docs/bosses.md` (varianty, sloty, hlásenia, parameter `variant`), `docs/gang-networks.md` (`gang_warlord` stretnutie, súpiska arény, `warmachine`), `docs/raids.md` (`raid.cancelled`, sila × 0,65), `docs/station-assault.md` (W0 refaktor, `unrest_suppression` v okupácii), `docs/convoy-escort-b.md` (jadro z útoku, nové módy), `docs/faction-reputation.md` (zdroje `job`, `boss_hunt`, `arena`), `docs/player-power.md` (zákazky firmy, aréna firmy, riadky knihy `job_pay`, `arena_income`), `docs/content-v05.md` (`sb2_arena_master`, trofeje a klobúk odkazom), `docs/event-log.md` (bloky `// jobs`, `// arena`, `boss.sighting*`)
