# Eskorta konvojov (`sb2_escort`) – Design Document (feature 31 Convoy Escort, v0.5)

Konvoj, ktorý ide cez územie gangu, z vojnovej zóny alebo cez blokádu, má **riziko prepadu** s vetou „prečo“ („riziko 34 %: Steel Snakes v cieľovom systéme 22 %, vojna Apex–Floran 12 %“). Frakcia konvoja vypíše zákazku na eskortu. Hráč (alebo skupinka) sa s konvojom stretne v systéme zdroja alebo cieľa, beamne sa na zastávku konvoja a ubráni náklad pred nájazdníkmi. Ubránený konvoj dorazí, cena v cieli klesne a frakcia si to zapamätá. Prepadnutý konvoj nedorazí, tovar chýba a cena v cieli stúpne s riadkom dôvodu („+12 % konvoj z Keplera prepadnutý (Steel Snakes)“).

Je to nápad autora z 2026-12-31 (`docs/roadmap.md`, blok nápadov, feature 31). Stavia na konvojoch (`docs/trade-flow-v01.md`), nástenke zmlúv (`docs/delivery-contracts.md`), reputácii (`docs/faction-reputation.md`), gangoch (`docs/gang-networks.md`) a vzore nájazdu (`docs/raids.md` 7.1).

Inšpirácia: X4 (eskortné misie s viditeľným rizikom sektora), EVE (high/low-sec riziko trasy ako číslo, ktoré si hráč volí), Stellaris (každý modifikátor s riadkom dôvodu).

Súvisiace: `docs/trade-flow-v01.md` (konvoj ako záznam, scheduler, inbox, znamienko 2.1, blokáda 2.6), `docs/economy-system.md` (regional eventy, dôvody cien, availability 2.5), `docs/delivery-contracts.md` (nástenka, claim/odovzdanie, outbox, výplata, zrkadlo `k/`), `docs/faction-reputation.md` (zdroje reputácie, podiel skupiny), `docs/gang-networks.md` (územie, sila, `raid_chance`, vendeta, intel), `docs/raids.md` (director, vlny, nájazdníci `sb2_raider_*`, co-op škálovanie), `docs/influence-system.md` (vojny, blokády, `trade_presence`, `applyExternal`), `docs/event-log.md` (`convoy.lost` rezervované), `docs/coop-mirror.md`, `docs/engine-fork.md`.

**Fáza B v plnom rozsahu („Pripojiť sa“: eskorta, SOS konvoja, stretnutie flotily, spoločné jadro `sb2_encounter`) je v `docs/convoy-escort-b.md`** (návrh 2026-12-31). Po schválení nahrádza sekcie 4, 8.1 (bloky `encounter`, `raiders`) a 8.3 (správy `escortJoin`/`escortStart`/`escortProgress`/`escortResult`) tohto dokumentu.

## Out of scope tohto dokumentu

- **Prepadávanie konvojov hráčom** (06 Blockade Running, 14 Letters of Marque, v1.0). Hráč tu konvoj chráni, nie prepadáva. Model rizika a stav `lost` sú pripravené tak, aby ich 06/14 použili.
- **Vesmírny súboj loď proti lodi a stretnutie „po ceste“** (Tactical Space Combat, v1.0). Vo v0.5 je stretnutie pozemná/dungeonová bitka na zastávke konvoja (sekcia 4). Zachytenie v medziľahlom systéme prichádza s combatom (sekcia 12).
- **Poistenie a výkup vrakov** (10 Insurance & Salvage, v1.0). Strata je vo v0.5 binárna (celý náklad), čiastočná strata a poistka prídu s 10.
- **Konvoje vlastnené hráčom** (01, 24, v1.0).
- Zmena FU/vanilla balansu, vanilla generovaný quest `escort` (sprevádzanie NPC po planéte) ostáva nedotknutý, quest generátor (vision.md Out of scope).

---

## 1. Ciele

| Cieľ | Princíp |
|---|---|
| Konvoj má riziko prepadu vypočítané z existujúceho stavu (gangy, vojny, blokády), každý zdroj rizika je riadok s percentom | Transparent depth |
| Prepad má čitateľné následky: tovar nedorazí, cena v cieli stúpne s dôvodom, frakcia stráca `trade_presence`, záznam v denníku s príčinou | Emergent storytelling |
| Hráč má akciu nad rizikom: zobrať zákazku, stretnúť konvoj, ubrániť ho; výsledok je jeho, nie hod kockou | depth loop „rozhodnem sa → galaxia zareaguje → vidím prečo“ |
| Stretnutie používa vanilla stavebné bloky: instance world, stagehand director, vanilla/FU NPC, `beamin` | FU compatibility first, žiadny nový combat |
| Zákazka ide cez existujúcu nástenku zmlúv (`kind = "escort"`), výplata cez existujúci outbox vzor | reuse, žiadna paralelná infraštruktúra |
| Co-op: skupinka bráni konvoj spolu, nepriatelia sa škálujú, každý prítomný dostane odmenu | SP-first, co-op compatible |
| Riziko a vyhodnotenie raz za deň, director iba v instancii s hráčmi | Performance < 1 ms |
| Zdroje rizika, vlny, odmeny a nájazdníci v JSON so `schema_version` | Data-driven |

**Nie je cieľom v0.5:** súboj lodí, zachytenie v medziľahlom systéme, konvoj ako pohybujúci sa objekt na mape systému (to je F25, v0.5+), čiastočná strata nákladu, poistenie, prepad hráčom.

---

## 2. Čo už existuje a čo z toho vyplýva

### 2.1 Vanilla a FU (grep 2026-12-31 v `C:\Users\rasti\sb_vanilla_unpacked` a `C:\Users\rasti\fu_unpacked`)

| Čo | Kde | Záver |
|---|---|---|
| Generovaný quest `escort` / `escort_trade` (sprevádzať NPC po svete) | `quests/generated/templates/escort*.questtemplate`, `quests/scripts/generated/escort*.lua` | iný význam (NPC chodí za hráčom), nepoužijeme ani nemeníme |
| **Pohyblivé dočasné objekty systému** s warpom do instancie (`pirateship`, `cultistship`: `moving: true`, `lifeTime [1500, 2100]`, `warpAction: InstanceWorld:pirateship`) | `system_objects.config`, `systemworld.config` (`objectSpawnPool`) | presne tvar „konvoj ako loď v systéme, ku ktorej priletíš“; engine ich ale spawnuje iba náhodne z poolu, Lua nemá API → **F25** (sekcia 10) |
| Instance worldy `FloatingDungeon` (`museum`, `outpost`, misie) s `beamUpRule`, `disableDeathDrops`, `worldProperties` | `instance_worlds.config` | stretnutie = vlastný instance world pridaný JSON patchom, bez forku |
| Stagehand director misie (`glitchmissionmanager`) | `stagehands/` | vzor directora, rovnako ako `docs/raids.md` 7.1 |
| `gangmember` NPC s klobúkom gangu, `bandit` | `npcs/bounty/gangmember.npctype`, `quests/generated/pools/npcthreats.config` | nájazdníci gangu a fallback |
| FU: žiadny systém eskorty konvojov (grep `escort` iba v dialógoch a behavior uzle monštier) | `fu_unpacked/dialog/quest.config.patch`, `behaviors/monsters/nodes/module.nodes` | nič neduplikujeme |

### 2.2 Náš mod

| Súčasť | Čo dáva eskorte | Stav |
|---|---|---|
| `sb2_trade_flow` (`_createConvoy`, `refreshConvoys`, `scheduleDay`) | konvoj s `faction`, `items` (počty 50–150), `depart_day`, `arrive_day`, `blocked_by`; **príchodový event sa dnes píše do inboxu cieľa už pri odchode** | kód, treba rozšíriť (3.4) |
| `sb2_supply.stepStation` | availability cieľa rastie s príchodom konvoja (`convoy_arrival_relief`) | kód, treba preskočiť `lost` |
| `sb2_contract_board` / `sb2_contract_view` | zmenšenie zmluvy príchodom konvoja, upozornenie „konvoj dorazí“ | kód, treba preskočiť `lost` a ukázať riziko |
| Nástenka zmlúv (`sb2_contract_*`, `sb2_contracts.config`, záložka Zakázky) | šablóny, `kind`, stav, zrkadlo `k/`, outbox výplaty, `contributions` | kód (v0.5 jadro) |
| `sb2_convoy_view` + záložka Konvoje, zrkadlo `c/<id>` | zoznam konvojov so stavom | kód |
| Event Log | `convoy.delayed`, rezervované `convoy.lost` | kód / rezervované |
| Reputácia (05) | zdroje, denné stropy, podiel skupiny, rezervované `convoy_raid` | návrh schválený |
| Gangy (27) | územie, `strength`, `raid_chance` archetypu, vendeta | návrh, bez kódu |
| Nájazdy (08) | director, vlny, `sb2_raider_<frakcia>_<rola>`, `alive_cap`, co-op škálovanie | návrh (v1.0) |
| F12 + `universe.sendOwnUniverseMessage` | world skript → universe host | kód (`sb2_world_deaths`, `sb2_boss_death`) |

**Dôsledok:** eskorta je hlavne dátová vrstva nad konvojmi a zmluvami plus jeden instance world s directorom. Spoločné jadro vĺn (`sb2_wave_core`) vznikne tu a nájazdy (08) ho neskôr prevezmú.

---

## 3. Riziko prepadu a abstraktná strata

### 3.1 Zdroje rizika (pri vzniku konvoja, deterministicky)

| Zdroj (`risk.src.<id>`) | Podmienka | Pravdepodobnosť `p_i` (default) | Závislosť |
|---|---|---|---|
| `gang` | systém zdroja alebo cieľa je v území aktívneho gangu | `gang_loss_factor (0.6) × archetype.raid_chance × strength`; pirates 0,30 → max 0,18; vendeta × 1,5 | 27 (bez 27 zdroj neexistuje) |
| `war` | frakcia konvoja je vo vojne s frakciou, ktorá vlastní sféru stanice zdroja alebo cieľa alebo susednej stanice (≤ `neighbour_distance`) | `war_risk` 0,12 za každú takú frakciu, najviac 2 | FIS |
| `blockade` | konvoj má `blocked_by` (trade flow 2.6) | `blockade_risk` 0,15 | FIS + trade flow |
| `base` | vždy | `base_risk` **0** | – |

```
p_raid = min(max_risk, 1 − Π (1 − p_i))        -- max_risk = 0.5
```

- `base_risk = 0` zámerne: konvoj sa stratí **iba** s pomenovanou príčinou. Žiadne „smola“ bez vety.
- Riziko sa **zmrazí pri odchode** a uloží do konvoja so zoznamom zdrojov. Pri vyhodnotení sa použije `min(zmrazené, prepočítané)`: ak hráč medzitým oslabí gang alebo skončí vojna, riziko klesne (a UI povie prečo); nikdy nestúpne (hráč vidí pri odchode najhorší prípad).
- Oneskorenie gangom (`gang-networks.md` 6) ostáva samostatný hod s vlastným seedom; konvoj môže byť oneskorený aj prepadnutý.

### 3.2 Vyhodnotenie (v deň príchodu, universe host)

V `sb2_trade_flow.scheduleDay(d)` **pred** vytvorením nových konvojov a pred `sb2_supply.universeDay` sa vyhodnotia konvoje s `arrive_day = d` a `risk.p > 0`:

| Stav eskorty (3.5) | `p_loss` |
|---|---|
| žiadna / neprijatá / hráč neprišiel | `p_raid` |
| `won` (ubránený) | 0 |
| `failed` (náklad padol, sekcia 4.4) | 1 |
| `abandoned` (všetci odišli, integrita ≥ 50) | `p_raid × (1 − waves_cleared / waves_total)` |

```
roll = sb2_prng.unit(world_seed, "convoy_raid", convoy_id)   -- rovnaký v co-ope aj pri opakovaní
lost = roll < p_loss
```

Globálny strop `max_losses_per_day` (2): nad ním sa ďalšie abstraktné straty v ten deň nekonajú (konvoj dorazí), `failed` eskorta sa započíta vždy. Strop drží ekonomiku od lavíny strát, keď gang aj vojna pokryjú pol galaxie.

### 3.3 Následky straty

| Kde | Efekt | Ako |
|---|---|---|
| Cieľ, cena | príchodový event sa **nezapíše** (cena neklesne) a pribudne `regional_event` `convoy_lost_<kategória>`, `items` = itemy konvoja, `magnitude = +min(lost_price_max 0.20, convoy.magnitude × lost_price_factor 1.0)`, `expires_day = d + 3`, dôvod `reason.convoy_lost` („+12 % konvoj z Keplera prepadnutý (Steel Snakes)“) | hook-inbox (`station_event_inbox`), doručenie ako blokáda |
| Cieľ, dostupnosť | `sb2_supply` nezapočíta `convoy_arrival_relief` (status `lost`) | aditívna podmienka |
| Zdroj | bez zmeny (tovar odišiel, odchodový event už platí) | – |
| Zmluvy na dodávky | stratený konvoj nezmenší `remaining`; karta zmluvy „konvoj z X prepadnutý, nedorazí“; nedostatok môže vypísať novú zmluvu (prirodzene cez availability) | `sb2_contract_board`, `sb2_contract_view` |
| FIS | stratený konvoj sa nepočíta do `trade_presence` frakcie v cieli (status ≠ `arrived`) | bez novej logiky; emergentne: gang v území oslabuje obchodnú prítomnosť frakcie |
| Denník | `convoy.lost` s príčinou (záznam gangu, `faction.blockade_start`, vojna) | 7 |

Dve straty tej istej kategórie na tej istej stanici prepíšu label (`_applyEvent` label prepisuje): platí neskoršia, `expires_day` sa predĺži. Efekt sa nesčíta nad `lost_price_max`. To je zámer: strop +20 % je slabší než blokáda (+30 %), politika ostáva hlavný cenový signál.

### 3.4 Odložený príchod (zmena v trade flow)

Dnes `_createConvoy` píše `trade_flow_arrival` do inboxu cieľa hneď pri odchode (s `day = arrive_day`). Zmrazené doručenie (`pending_deliveries`) by sa už nedalo vziať späť, preto:

- Konvoj s `risk.p > 0` dostane `arrival_deferred = true` a pri odchode sa zapíše **iba** odchodový event. Príchodový event (alebo `convoy_lost_*`) zapíše vyhodnotenie v deň `arrive_day` s tým istým `day`, takže časovanie ceny v cieli sa nemení.
- Konvoj s `risk.p = 0` sa správa presne ako dnes (existujúce testy trade flow ostávajú).
- `refreshConvoys` nesmie prepísať `status = "lost"` na `arrived` (dnes ho odvodzuje z dní).
- Stratený konvoj ostáva v `trade_flows` do retencie (UI, denník, zrkadlo), `status = "lost"`, `lost = { day, by, cause_n }`.

### 3.5 Stav eskorty na konvoji

Jediný zapisovateľ konvoja ostáva `sb2_trade_flow`; contract host volá `sb2_trade_flow.setEscort(universe, convoy_id, patch)` (nová stable API funkcia, validuje prechody):

```
none → offered → accepted → running → won | failed | abandoned
                     └──────────────→ no_show (okno vypršalo bez stretnutia)
```

---

## 4. Stretnutie (encounter)

### 4.1 Voľba reprezentácie

Konvoje sú abstraktné záznamy, žiadna entita nelieta. Možnosti:

| Možnosť | Za | Proti | Verdikt |
|---|---|---|---|
| A. Čisto abstraktná eskorta (hráč „priradí“ loď, zníži sa riziko) | nulová cena | žiadna hra, iba tlačidlo | nie |
| B. Prepad na svete cieľovej stanice (raiders pri obchodníkoch) | žiadny nový svet | stanice sú FU/vanilla dungeony s NPC a ochranou dlaždíc; boj medzi obchodníkmi = griefing, smrť obchodníkov, rozbitá ekonomika stanice | nie |
| **C. Instance world „zastávka konvoja“** (malý plávajúci dungeon: nákladný dok s loďou konvoja), vstup z panelu na stanici v systéme zdroja/cieľa | izolované, bez griefingu, vanilla vzor misií a pirátskych lodí; co-op sa pripojí do tej istej instancie (rovnaké uuid); po odchode sa zahodí | potrebuje jeden dungeon a director | **v0.5** |
| D. Konvoj ako pohyblivý objekt systému (ako `pirateship`), hráč k nemu priletí loďou a beamne sa | najviac „Starbound“: konvoj je vidno v navigácii, letí systémom a po `lifeTime` zmizne | engine nevie spawnovať objekt systému z Lua (F25) | **v0.5+** (s F25), ten istý instance world ako C |
| E. Zachytenie v medziľahlom systéme, boj lodí | plná fantázia eskorty | potrebuje Tactical Space Combat | v1.0 |

**Návrh: C vo v0.5, D ako vylepšenie vstupu s F25, E s combatom.** C aj D vedú do toho istého instance worldu a directora, takže práca sa nezahodí.

### 4.2 Stretnutie (rendezvous)

| Pravidlo | Default |
|---|---|
| Kde | panel zákazky (záložka Zakázky terminálu `sb2_market`; s F15 aj tlačidlo u obchodníka) na **stanici v systéme zdroja alebo cieľa** trasy (`known_stations[*].system_key`) |
| Kedy | od vypísania do vyhodnotenia (`arrive_day`); tlačidlo „Pripojiť sa ku konvoju“ je aktívne, ak do vyhodnotenia zostáva aspoň `min_time_left_seconds` (600 s hrania) |
| Kto | hráč, ktorý zákazku prijal, a ktokoľvek ďalší zo skupinky (trust-based co-op, pripájajú sa do tej istej instancie) |
| Warp | klient `player.warp("InstanceWorld:sb2_convoy_escort:<uuid>:<level>", "beam")`; `uuid` = 32 hex znakov z `sb2_prng.hash(world_seed, "escort", contract_id)`; `level` = threat level systému cieľa (`known_stations[*].threat`, aditívne pole; chýba → `default_level` 3) |
| Zastavenie | blokovaný konvoj (`blocked_by`) prichádza neskôr, okno sa automaticky predĺži |

S F25 (v0.5+) sa navyše v systéme zdroja v deň odchodu a v systéme cieľa v posledný deň pred príchodom objaví objekt systému `sb2_convoy_<frakcia>` („Apexský konvoj: ruda“), ktorý vedie do tej istej instancie. Panel ostáva ako záloha.

### 4.3 Instance world a obsah

| Prvok | Návrh |
|---|---|
| Instance world | `sb2_convoy_escort` v `instance_worlds.config` (JSON patch `add`): `type: FloatingDungeon`, `dungeonWorld: sb2_convoy_dock`, gravitácia ako `outpost`, `beamUpRule: AnywhereWithWarning`, `disableDeathDrops: true`, nepersistentný |
| Dungeon `sb2_convoy_dock` | ~120 × 60 dlaždíc, asteroidový dok s nákladnou loďou, z vanilla dlaždíc a objektov (Tiled); kotvy `sb2_escort_spawn_*` (4 body nájazdníkov) a `sb2_escort_cargo_*` (3 moduly nákladu); vo v0.5 jedna generická varianta, rasové varianty (apex, avian, floran…) v0.5+ |
| Náklad | 3 objekty `sb2_convoy_cargo` (nezničiteľné, `smashable: false`, sprite z vanilla kontajnera cez cestu k assetu); ikona kategórie konvoja |
| Posádka | 2 NPC `sb2_convoy_crew` (rasa frakcie konvoja, `friendlyguard` správanie), kapitán hovorí rádiom (brífing, prahy integrity) |
| Nájazdníci | podľa najväčšieho zdroja rizika: `gang` → `gangmember` s klobúkom gangu (27); `war` → `sb2_raider_<frakcia>_<rola>` nepriateľskej frakcie (`raids.md` 6.4); `blockade` → nájazdníci blokujúcej frakcie; fallback vanilla `bandit`. Zbrane bez poškodenia dlaždíc, `dropPools` prázdne alebo minimálne |

### 4.4 Priebeh (stagehand `sb2_escort_director`, jadro `sb2_wave_core`)

1. Hráč príde → player script pošle directorovi `sb2.escort.spec` (spec zákazky dostal v odpovedi `escortJoin`, sekcia 8.3). Director nahlási hostovi `escortStart` (stav `running`).
2. Brífing 30 s: rádio kapitána („Apexský konvoj, ruda. Hlásia Steel Snakes v systéme.“).
3. **Vlny** `waves_total = 2 + ceil(p_raid × 4)` (2–4). Rozpočet vlny = `3 + round(6 × p_raid)` jednotiek × (1 + 0,5 × (prítomní hráči − 1)); spawn 1 jednotka / 0,5 s na kotvách s `beamin`; `alive_cap` 12 (tvrdý strop 20, rovnako ako nájazdy). Ďalšia vlna, keď živých < 30 % alebo po 90 s.
4. **Integrita nákladu** 100 (abstraktné číslo, nie HP objektu): každú sekundu −1 za každého nájazdníka v `cargo_radius` (10 dlaždíc) od ktoréhokoľvek modulu. Hráči vidia integritu v malom HUD paneli (4.5) a v rádiu pri 75/50/25.
5. **Výhra**: všetky vlny mŕtve a integrita > 0 → `won`. **Prehra**: integrita 0 alebo `max_duration_seconds` (480) → `failed`.
6. **Odchod**: ak všetci hráči opustia svet (beam, smrť, odpojenie), director pošle `escortProgress` a čaká `rejoin_grace_seconds` (180) na návrat cez panel. Po grace: integrita < 50 → `failed`, inak `abandoned` (3.2). Ak medzitým nastane vyhodnotenie (`arrive_day`), host použije posledný progress rovnakým pravidlom.
7. Koniec: zvyšní nájazdníci `beamout`, director pošle `escortResult` (`universe.sendOwnUniverseMessage`, fallback cez prítomného hráča ako `raids.md` P6) a despawne sa. Instancia ostane prázdny dok; opätovný vstup po výsledku nespawne nič („Konvoj už odletel.“).

Dĺžka 4–8 minút: kratšia než jeden ekonomický deň (30 min), aby sa dala stihnúť v okne a nepreťažila večer.

### 4.5 HUD v instancii

Malý ScriptPane `sb2_escort_hud` (otvorí ho player script pri vstupe do `sb2_convoy_escort`): riadok „Konvoj Apex · ruda · vlna 2/3 · integrita ███████░░░ 68 %“ a čas do konca. Údaje 1× za sekundu z directora (entity message), nič per frame na serveri.

---

## 5. Zákazka (reuse nástenky zmlúv)

### 5.1 Šablóna (`sb2_contracts.config`, nový blok)

```json
"convoy_escort": {
  "enabled": true, "priority": 12, "kind": "escort",
  "trigger": { "type": "convoy_risk", "min_risk": 0.15, "min_window_days": 1 },
  "reward": { "fee_pct": 0.06, "risk_mult_base": 0.5, "risk_mult_per_risk": 2.0, "min_px": 300, "max_px": 6000,
              "neutral_factor": 0.8 },
  "limits": { "max_open": 3, "max_active_per_player": 1 },
  "severity": 2
}
```

`trigger.type: "convoy_risk"` je nový známy typ (validácia v `sb2_contract_config`). Strop `max_open` je oddelený od `limits.max_open_total` dodávok, aby eskorty nevytlačili zásobovanie.

### 5.2 Vypísanie (contracts `afterFaction`, deň `d`)

1. Kandidáti: konvoje s `depart_day = d`, `risk.p ≥ min_risk`, `arrive_day − d ≥ min_window_days`, bez eskortnej zákazky.
2. Skóre = `risk.p × cargo_value`, zoradenie zostupne, potom `convoy_id`. Vyberať do `max_open`.
3. `cargo_value = Σ count × base_price(item)` (FU `price` z `root.itemConfig`, rovnaký predpoklad ako zmluvy 16; bez ceny sa item nepočíta, bez hodnoty `min_px`).
4. `reward_px = clamp(round(cargo_value × fee_pct × (0.5 + 2 × risk.p)), min_px, max_px)`; konvoj frakcie `neutral` × `neutral_factor`. Zmrazené pri vypísaní. Príklad: 3 itemy × 100 ks × 40 px = 12 000 px, riziko 0,34 → 12 000 × 0,06 × 1,18 = **850 px**.
5. Vydavateľ = frakcia konvoja (`neutral` = bez vydavateľa, bez reputácie a vplyvu).
6. `why` = zoznam zdrojov rizika z konvoja (kľúče `risk.src.*` s percentami), príčina v denníku = najväčší zdroj.
7. `sb2_trade_flow.setEscort(convoy, { state = "offered", contract_id })`, udalosť `contract.posted` (šablóna `convoy_escort`), zrkadlo `k/<id>`.

### 5.3 Prijatie (rozdiel oproti dodávkam)

Dodávky sú otvorená ponuka bez prijatia (`delivery-contracts.md` 6). Eskorta sa **prijíma**, lebo je to jedna udalosť na konvoj a výsledok mení osud konvoja pre všetkých:

- `escortAccept` → host overí stav, `max_active_per_player`, reputáciu u vydavateľa (`contract_claim_min_tier`, `faction-reputation.md` 6.3) → `accepted`, `accepted_by = { uuid, name }`.
- Ostatní zo skupinky sa môžu pripojiť do stretnutia bez prijatia (co-op).
- Zrušenie prijatia hráčom pred začiatkom: bez pokuty, zákazka sa vráti na `offered`.
- **No-show** (okno skončilo, nikto sa nepripojil): konvoj sa vyhodnotí bez eskorty, prijímateľ dostane reputáciu `escort_no_show` (−10 u vydavateľa), iba ak bol v okne aktívny (`seen`), nie pri catch-upe po neaktivite.

### 5.4 Uzavretie a výplata

| Výsledok | Zákazka | Výplata | Reputácia (5.5) | Vplyv (FIS external) |
|---|---|---|---|---|
| `won` | `completed` | každý **účastník**: `reward_px × (0.5 + 0.5 × integrita / 100)` | `escort` | vydavateľ +0,01 na stanici cieľa (`escort:<id>`) |
| `failed` | `failed` (nový stav) | 0 | `escort_failed` | – |
| `abandoned` | `expired` | 0 | – | – |
| bez stretnutia | `expired` | 0 | `escort_no_show` iba prijímateľovi | – |

- **Účastník** = hráč, ktorý bol v instancii pri výhre a pripojil sa pred začiatkom poslednej vlny (director to vie z `players_at_wave`).
- Výplata: host zapíše `payouts[uuid] = [{ id = "esc:<contract>:<uuid>", px }]`. Klient (záložka Zakázky alebo watcher `sb2_contract_player`) pošle `escortCollect` → dostane zoznam, zapíše id do outboxu `collected` (kruh 32) **pred** `player.giveItem({ name = "money" })`, potom `escortCollected { ids }` → host položky zmaže. Pád klienta medzi krokmi: ďalší `escortCollect` vráti tie isté id, klient ich nájde v `collected` a nevyplatí druhýkrát (rovnaký princíp ako `paid` v `delivery-contracts.md` 4.3).
- Výplata iba v pixeloch, žiadne FU itemy.

### 5.5 Reputácia (nové zdroje pre `sb2_reputation.config:sources`)

| Id zdroja | Udalosť | Komu a koľko | Denný strop | Strop zdroja |
|---|---|---|---|---|
| `escort` | `won` | vydavateľ +30 × (0,5 + 0,5 × integrita/100) každému účastníkovi; frakcia nájazdníkov (pri `war`/`blockade`) −20 | +60 | +699 |
| `escort_failed` | `failed` | vydavateľ −15 účastníkom | −30 | – |
| `escort_no_show` | 5.3 | vydavateľ −10 prijímateľovi | −10 | – |

Podiel skupiny (`party_share`) platí normálne. Rezervovaný `convoy_raid` (06/14, prepad hráčom) ostáva nedotknutý. Gang a patrón gangu vo v0.5 reputáciu nemenia.

---

## 6. UI

### 6.1 Záložka Konvoje (terminál `sb2_market`)

Nový stĺpec **Riziko** a značka eskorty:

```
Kepler → Fenrir Hub   ruda     dorazí d.149   Riziko 34 % ▸   [ESKORTA 850 px]
Ares → Kepler         palivo   dorazí d.150   Riziko 12 %
Vega → Fenrir Hub     potraviny  deň 148      PREPADNUTÝ (Steel Snakes)
Kepler → Ares         ruda     dorazil d.147  CHRÁNENÝ (Gamma, Miro)
```

Detail riadku (klik na ▸):

```
Riziko prepadu 34 % (zmrazené pri odchode, deň 147)
  Steel Snakes v cieľovom systéme (piráti, sila 60 %)     22 %
  vojna Apex – Floran: Floranská sféra pri cieli          12 %
  blokáda                                                  –
Ak konvoj dorazí: ruda na Fenrir Hub −14 % · ak bude prepadnutý: +14 % na 3 dni
Eskorta: ponúknutá, 850 px, stretnutie v systéme Kepler alebo Fenrir do dňa 149
```

Značky: `[ESKORTA]` ponúknutá, `[ESKORTA: Gamma]` prijatá, `[V BOJI]` beží, `CHRÁNENÝ`, `PREPADNUTÝ`. Stav na ceste/dorazil/prepadnutý si klient odvodí zo zrkadla `c/<id>` (8.5).

### 6.2 Karta zákazky (záložka Zakázky)

```
Eskorta: Apexský konvoj Kepler → Fenrir Hub (ruda ×340)            odmena až 850 px (50–100 % podľa integrity nákladu)
Prečo: riziko 34 % – Steel Snakes v cieľovom systéme 22 %, vojna Apex–Floran 12 %
Stretnutie: stanica v systéme Kepler alebo Fenrir · do vyhodnotenia 1 h 12 min hrania
Ak ubránite: ruda na Fenrir −14 % · Apexovia +30 reputácie · Floranovia −20
Ak padne: ruda na Fenrir +14 % na 3 dni · Apexovia −15
[Prijať]   [Pripojiť sa ku konvoju] (iba v systéme stretnutia)       prijal: Gamma
```

Nesplnená podmienka má vždy dôvod na tlačidle („Ste v systéme Ares, konvoj stretnete v Kepler alebo Fenrir“, „Do vyhodnotenia zostáva menej ako 10 min“, „Apexovia vám nedôverujú (Nepriateľ)“).

### 6.3 Ostatné miesta

- Dôvod ceny u obchodníka a v termináli Trh: `reason.convoy_lost` (F1 `priceReason`).
- Karta zmluvy na dodávku: „konvoj z X prepadnutý, nedorazí“ namiesto „konvoj dorazí“; pri riziku „dorazí v deň 149 (riziko 34 %)“.
- Klebety (23) a Sector Chronicle môžu čítať `convoy.lost` / `convoy.escorted` z denníka bez ďalšej práce.

---

## 7. Denník udalostí (`sb2_event_types.config`, blok `// escort`)

| `t` | `s` | `p` | Príčiny `c` |
|---|---|---|---|
| `convoy.lost` (aktivuje rezervovaný typ) | 2; 3 pri `escort = failed` | `convoy`, `from`, `to`, `category`, `by` (`lang:` gang/frakcia), `risk` (%), `escort` (`none`/`failed`/`abandoned`/`no_show`) | najväčší zdroj rizika (záznam gangu, `faction.blockade_start`, `faction.war_declared`); `contract.posted` pri eskorte; max 2 |
| `convoy.escorted` | 2 | `convoy`, `from`, `to`, `players` (mená), `integrity` | `contract.posted` |

Zákazka používa existujúce `contract.posted` / `contract.completed` / `contract.expired`, pribudne `contract.failed` (s = 1). Kľúč `cv:<convoy_id>` v `cause_index`, takže kronika zloží „vojna → riziko → eskorta Gammy → konvoj ubránený → ruda −14 %“. Strop `convoy.lost` drží `max_losses_per_day`.

---

## 8. Dátové štruktúry

### 8.1 Config `mod/configs/sb2_escort.config` (schema 1)

```json
{
  "schema_version": 1,
  "enabled": true,
  "risk": {
    "base_risk": 0.0, "max_risk": 0.5,
    "gang_loss_factor": 0.6, "vendetta_mult": 1.5,
    "war_risk": 0.12, "war_max_factions": 2,
    "blockade_risk": 0.15
  },
  "losses": { "enabled": true, "max_losses_per_day": 2, "lost_price_factor": 1.0, "lost_price_max": 0.20, "lost_price_days": 3 },
  "encounter": {
    "instance_world": "sb2_convoy_escort", "default_level": 3,
    "min_time_left_seconds": 600, "rejoin_grace_seconds": 180, "max_duration_seconds": 480,
    "briefing_seconds": 30, "waves_base": 2, "waves_per_risk": 4,
    "wave_budget_base": 3, "wave_budget_per_risk": 6, "coop_scale_per_player": 0.5,
    "alive_cap": 12, "spawn_interval_seconds": 0.5, "wave_interval_seconds": 90, "next_wave_alive_ratio": 0.3,
    "cargo_radius": 10, "integrity_loss_per_raider_second": 1, "abandon_fail_integrity": 50
  },
  "raiders": {
    "gang": { "npc": "gangmember", "use_gang_look": true },
    "war": { "npc_pattern": "sb2_raider_<faction>_<role>", "roles": ["grunt", "gunner"] },
    "blockade": { "npc_pattern": "sb2_raider_<faction>_<role>", "roles": ["grunt", "gunner"] },
    "fallback": { "npc": "bandit" }
  },
  "limits": { "state_max_bytes": 16384, "payout_queue_per_player": 8 }
}
```

Validácia pri init: `0 ≤ p ≤ 1`, `alive_cap ≤ 20`, `abandon_fail_integrity ∈ [0, 100]`, neznámy kľúč v `raiders` = chyba s názvom poľa; eskorta a straty sa nespustia, konvoje bežia ako dnes. Extension mod pridá zdroj nájazdníkov alebo zmení čísla JSON patchom.

### 8.2 Aditívne polia (bez bumpu schémy)

| Kde | Pole | Účel |
|---|---|---|
| konvoj `trade_flows[*]` | `risk = { p, src = [{ k = "gang", id = "g_03", p = 0.22, at = "dest" }, { k = "war", f = "floran", p = 0.12 }] }` | zmrazené riziko a dôvody (3.1) |
| konvoj | `arrival_deferred` (bool) | príchod sa zapíše pri vyhodnotení (3.4) |
| konvoj | `escort = { state, contract_id, integrity, waves_cleared, waves_total, players = [uuid], result_clock }` | stav eskorty (3.5) |
| konvoj | `status = "lost"`, `lost = { day, by = { k, id }, cause_n }` | strata |
| `known_stations[*]` | `threat` (číslo) | level instancie (4.2) |
| zmluva (`sb2_contract_state.contracts[*]`) | `kind = "escort"`, `convoy_id`, `risk`, `cargo_value`, `reward_px`, `accepted_by`, `participants`, `result` | eskortná zákazka |
| `sb2_contract_state` | `payouts = { [uuid] = [{ id, px }] }` | výplaty na vyzdvihnutie (5.4) |
| player property `sb2_contract_player` | `collected` (kruh 32 id) | dedupe výplaty |

Chýbajúce pole = default (žiadne riziko, žiadna eskorta). Starý stav sa načíta bez migrácie.

### 8.3 Správy (protokol `v = 1`)

| Správa | Kto → kto | Odpoveď |
|---|---|---|
| `sb2.universe.escortAccept { v, contract_id, player }` | panel → universe host | `{ ok }` / `{ ok = false, reason = closed|taken|active_limit|standing|disabled }` |
| `sb2.universe.escortRelease { v, contract_id, player }` | panel → host | `{ ok }` |
| `sb2.universe.escortJoin { v, contract_id, player, station_id }` | panel → host | `{ ok, warp, spec = { contract_id, convoy_id, faction, category, raiders, waves_total, budget, token } }` / `{ ok = false, reason = wrong_system|too_late|finished|disabled }` |
| `sb2.escort.spec { spec }` | player script → director (entity message) | `{ ok }` |
| `sb2.universe.escortStart { v, contract_id, token, players }` | director → host | – (fire-and-forget, dedupe `token`) |
| `sb2.universe.escortProgress { v, contract_id, token, wave, integrity, players }` | director → host | – |
| `sb2.universe.escortResult { v, contract_id, token, result_id, outcome, integrity, waves_cleared, waves_total, participants }` | director → host (fallback cez hráča) | – (dedupe `result_id`, prvý výsledok vyhráva) |
| `sb2.universe.escortCollect { v, uuid }` / `escortCollected { v, uuid, ids }` | klient → host | `{ ok, payouts }` / `{ ok }` |

`token` = náhodné id vydané pri `escortJoin`; director bez platného tokenu nespawnuje nič (ochrana proti vstupu do instancie bez zákazky, napr. ručným warpom).

### 8.4 Stav a rozpočet

Eskortné zákazky žijú v `sb2_contract_state` (≤ 3 otvorené + 10 uzavretých × ~700 B ≈ 9 KB, v rámci jeho 64 KiB stropu). Riziko na konvoji ~120 B × `max_active_convoys` 120 ≈ 14 KB v universe stave (dnes ~35 KB konvojov), rezerva v 4 MiB mod storage je veľká. Director drží stav iba v pamäti + `escortProgress` u hosta (instancia je nepersistentná).

### 8.5 Zrkadlo (F4)

`c/<id>` dostane tri krátke polia: `k` (riziko v percentách, celé číslo), `e` (eskorta: `o`/`a`/`r`/`w`/`f`), `x` (`l` = prepadnutý). +~15 B na konvoj. Zákazka `k/<id>` s `kind = "e"`, `cv` (convoy id), `rw`, `ab` (prijal), `rk` (riziko). Rovnaký throttle ako ostatné kľúče.

### 8.6 i18n

`risk.src.*`, `reason.convoy_lost`, `convoy.status.lost`, `convoy.risk.*`, `escort.card.*`, `escort.error.*`, `escort.hud.*`, `escort.radio.*`, `contract.title.convoy_escort`, `contract.status.failed`, `event.convoy.lost`, `event.convoy.escorted`, `event.contract.failed`, `rep.src.escort*` vo všetkých troch balíkoch (en, sk, cs).

---

## 9. Kto čo vlastní (prehľad pre systems-coder)

| Modul / súbor | Kontext | Vlastní | Typ |
|---|---|---|---|
| `sb2_convoy_risk.lua` | čistý | výpočet rizika, `min(zmrazené, prepočítané)`, vyhodnotenie, strop strát, cenový event straty | nový |
| `sb2_escort_config.lua` | čistý | validácia `sb2_escort.config` | nový |
| `sb2_contract_escort.lua` | čistý | vypísanie, prijatie, join, výsledok, výplaty, reputačné zmeny do fronty | nový |
| `sb2_wave_core.lua` | čistý | rozpočet vĺn, poradie spawnov, integrita, výhra/prehra (zdieľané s nájazdmi 08) | nový |
| `stagehands/sb2_escort_director` | world (instancia) | spawn, vlny, integrita, progress, výsledok | nový |
| `interface/scripted/sb2_escort_hud/` | ScriptPane | HUD integrity a vĺn | nový |
| `instance_worlds.config.patch`, `dungeons/sb2/sb2_convoy_dock`, `objects/sb2_convoy_cargo`, `npcs/sb2_convoy_crew` | assety | instancia a obsah | nový |
| `sb2_trade_flow` | čistý | `arrival_deferred`, `setEscort`, `status = lost`, `refreshConvoys` zachová `lost`, volanie vyhodnotenia pred plánovaním | rozšírenie |
| `sb2_supply`, `sb2_contract_board`, `sb2_contract_view` | čistý | preskočiť `lost`, riziko v upozornení | rozšírenie |
| `sb2_contract_config`, `sb2_contract_host`, `sb2_contract_panel`, `sb2_contract_player` | čistý / host / pane | trigger `convoy_risk`, `kind = escort`, stav `failed`, správy 8.3, `collected` | rozšírenie |
| `sb2_convoy_view`, `sb2_market_pane` | čistý / pane | stĺpec Riziko, značky, detail | rozšírenie |
| `sb2_mirror`, `sb2_event_types.config`, `sb2_reputation.config`, `lang/*.config` | – | polia `k`/`e`/`x`, typy, zdroje, texty | rozšírenie |

**Čo ostáva nedotknuté:** vanilla questy `escort*`, `system_objects.config` a `objectSpawnPool` (bez F25 nič nepridávame), FU ceny a recepty, `merchant.lua`, FIS pravidlá R1–R6 (iba nový zdroj `external`), cenový model DPS (strata je regional event, príchod je existujúci event).

---

## 10. Engine (fork) – návrh riadkov pre `docs/engine-fork.md` sekciu 3 (doc sa tu needituje)

Jadro v0.5 (riziko, straty, zákazka, instancia s panelom) **nepotrebuje** novú zmenu enginu: instance world je JSON patch, director je stagehand, world → universe ide cez existujúce `universe.sendOwnUniverseMessage`, zrkadlo F4.

| # | Funkcia | Prečo Lua nestačí | Náročnosť (odhad) | Upstream | Fáza |
|---|---|---|---|---|---|
| F25 | Dočasné objekty systému z Lua v universe kontexte: `universe.systemSpawnObject(systemLocation, objectName, { uuid, parameters, lifeTime, orbit })`, `universe.systemRemoveObject(systemLocation, uuid)`, `universe.systemObjects(systemLocation)`; `warpAction` instancie použije `uuid` objektu | `SystemWorldServer` spawnuje objekty iba náhodne z `objectSpawnPool`; konvoj ako pohyblivá loď v navigácii (vzor `pirateship`) sa bez toho nedá. Využije aj 33 Orbital Events (SOS, vraky) | M | áno, všeobecne užitočné | v0.5+ |
| F26 | Parametre instance worldu pri warpe (`InstanceWorld:<name>:<uuid>:<level>` + `worldProperties` z volajúceho, napr. `player.warp(target, mode, { worldProperties })` iba pre instance s `allowWarpParameters: true`) | `InstanceWorldId` nesie iba meno, uuid a level; spec zákazky musí do directora dnes ísť cez klienta (8.3, trust-based) | S | možno | voliteľné |
| F27 | (iba ak overenie ukáže, že promise z `universe.sendOwnUniverseMessage` vo world skripte nevracia výsledok) odpoveď universe → world skript | director by si spec vyžiadal priamo od hosta namiesto relay cez hráča | S | možno | voliteľné |

Test riadkov: F25 gtest na pridanie/odobratie objektu so zadaným uuid a `lifeTime` + in-game objekt v navigácii, warp do instancie, zmiznutie po `lifeTime`; F26 gtest parsovania parametrov a odmietnutia bez `allowWarpParameters`; F27 in-game test promise.

---

## 11. Výkon

| Miesto | Frekvencia | Cena |
|---|---|---|
| Riziko pri vzniku konvoja | ≤ 24 konvojov/deň | O(gangy × 2 + vojny × susedia) na konvoj, < 0,05 ms za deň |
| Vyhodnotenie | raz za deň | O(konvoje s `arrive_day = d`), jeden PRNG hod na konvoj |
| Vypísanie zákaziek | raz za deň | O(nové konvoje), cargo value z cache cien |
| Director | `scriptDelta` 10 (6×/s), iba v instancii s hráčmi | filter živých (≤ 20), 1× za sekundu `entityQuery` v `cargo_radius` okolo 3 modulov; spawn max 1 jednotka / 0,5 s |
| HUD | 1× za sekundu správa | zanedbateľné |
| Zrkadlo | denná delta | +15 B na konvoj |

Žiadny per-frame kód na universe hoste. Director má rovnaký rozpočet ako nájazd (`raids.md` 11) a beží iba počas stretnutia.

---

## 12. Rozsah verzií

| Fáza | Verzia | Obsah | Závislosti |
|---|---|---|---|
| **A – „Riziko“** | v0.5 | `sb2_escort.config`, riziko z vojny a blokády (+ gangy, keď existuje 27), odložený príchod, abstraktná strata so stropom, cenový event straty, `convoy.lost` v denníku, stĺpec Riziko a detail v záložke Konvoje, zrkadlo | trade flow, FIS, hook-inbox, Event Log |
| **B – „Eskorta“** | v0.5 | šablóna `convoy_escort`, prijatie, panel stretnutia (terminál, s F15 aj obchodník), instance world `sb2_convoy_escort` s jedným dungeonom, director + `sb2_wave_core`, HUD, výsledok, výplata cez `escortCollect`, reputácia `escort*`, `convoy.escorted`, co-op škálovanie | A, zmluvy (02), reputácia (05, voliteľne) |
| C – „Loď v systéme“ | v0.5+ | F25: konvoj ako pohyblivý objekt systému v deň odchodu a pred príchodom; rasové varianty doku; víťazstvo nad gangom = 1 bod fámy v spise (`gang-networks.md` 4.3); Almanac (15) ukazuje riziko trás | B, F25, 27 |
| D – „Zachytenie“ | v1.0 | stretnutie v medziľahlom systéme cez Tactical Space Combat a boarding; čiastočná strata nákladu, poistenie (10), prepad hráčom (06/14) nad tým istým modelom rizika; `sb2_wave_core` prevezmú nájazdy (08) | combat, 06, 10, 14 |

Fáza A je užitočná aj bez B: galaxia dostane čitateľné straty a ceny, ktoré na ne reagujú.

---

## 13. Proti zneužitiu

| Zneužitie | Ochrana |
|---|---|
| Farmenie stretnutí (opakovaný vstup) | jedna instancia na zákazku, výsledok raz (dedupe `result_id`, prvý vyhráva); po výsledku sa v doku nespawnuje nič; director bez platného `token` nespawnuje |
| Farmenie lootu z nájazdníkov | prázdne/minimálne `dropPools`; odmena je iba výplata zákazky |
| Úmyselná prehra kvôli špekulácii na cene | efekt straty je ohraničený (`lost_price_max` 20 %, 3 dni), rovnaký ako bez eskorty; prehra stojí reputáciu (`escort_failed`), `max_active_per_player` 1; denný strop `escort_failed` |
| Útek pri prehrávajúcom boji (abandon je lepší než fail) | odchod s integritou < 50 = `failed` |
| Blokovanie zákaziek prijatím bez úmyslu ísť | 1 aktívna na hráča, no-show −10 reputácie, zrušenie pred začiatkom zadarmo |
| Pripojenie na poslednú chvíľu kvôli výplate | účastník musí byť pri výhre a pripojiť sa pred poslednou vlnou |
| Stretnutie z ľubovoľného miesta | `escortJoin` overí systém stanice panelu proti zdroju/cieľu; ručný warp bez tokenu = prázdna instancia |
| Pozdržanie výsledku po vyhodnotení dňa | výsledok po vyhodnotení sa zaloguje a ignoruje pre osud konvoja (deň je uzavretý), výplata za `won` sa ale vyplatí (hráč bojoval); `min_time_left_seconds` tomu bráni |
| Dvojitá výplata | `collected` kruh u klienta pred `giveItem`, host maže až po `escortCollected` |
| Klamanie klienta (spec, účastníci) | trust-based co-op (vision.md); host overuje tvar, stropy, token a stav |

---

## 14. Co-op

| Situácia | Správanie |
|---|---|
| Zákazky | jedna nástenka, zrkadlo `k/`; prijme jeden hráč, ostatní sa pripájajú |
| Spoločné stretnutie | rovnaké uuid instancie = tá istá instancia; nepriatelia × (1 + 0,5 × (hráči − 1)) pri štarte vlny, kto príde neskôr, zvýši ďalšiu vlnu |
| Výplata | každý účastník plnú odmenu × faktor integrity (nepriatelia sa škálujú, úsilie tiež); reputácia osobne + `party_share` ostatným |
| Hráč zomrie v instancii | vanilla respawn na lodi; späť cez panel v systéme do `rejoin_grace_seconds`, ak ešte niekto bojuje, inak sa pripojí do bežiaceho boja bez limitu |
| Host offline počas boja | director drží stav v pamäti, `escortResult` sa pošle pri obnovení (fallback cez prítomného hráča s outboxom) |
| S-B (vanilla player host) | eskorta iba s universe hostom; fáza A beží všade, kde beží trade flow |

---

## 15. Edge cases a zlyhania (no silent failures)

| Prípad | Správanie | Trieda |
|---|---|---|
| `sb2_escort.config` chybný | jasná chyba s poľom, eskorta aj straty vypnuté, konvoje ako dnes (`arrival_deferred` sa nenastaví) | P1 |
| Výnimka vo vyhodnotení | `pcall`; konvoj s odloženým príchodom **dorazí** (bezpečný default: ekonomika ako bez modulu), error s dňom a konvojom | P1 |
| Konvoj s `arrival_deferred`, modul vypnutý neskôr (config) | vyhodnotenie zapíše príchod bez hodu, info log raz | – |
| Instance world / dungeon chýba (iný mod ho prepísal) | `escortJoin` vráti `disabled`, zákazka ostane bez stretnutia, error v logu | P1 |
| NPC typ nájazdníka neexistuje (27 alebo 08 nie sú) | fallback `bandit`, warn raz za typ | P2 |
| FU cena itemu chýba | item sa nepočíta do `cargo_value`, odmena aspoň `min_px` | P2 |
| Stanica cieľa zmizla | zákazka `cancelled`, konvoj sa vyhodnotí normálne (bez cenového eventu, ak stanica nie je) | – |
| Catch-up po neaktivite | vyhodnotenie pre každý simulovaný deň, nové zákazky iba v poslednom dni okna, žiadne no-show pokuty | – |
| Výsledok príde po vyhodnotení | ignorovaný pre konvoj, log info, výplata `won` platí | – |
| Mod odstránený počas pobytu v instancii | engine nenájde instance world; nepersistentná instancia, hráč sa vráti na loď (overiť, zapísať do `KNOWN_ISSUES.md`, ak engine zlyhá) | P1 kandidát |
| Dva konvoje stratené na tej istej stanici a kategórii | label sa prepíše, efekt neprekročí `lost_price_max` | – |
| Prekročený `state_max_bytes` | mažú sa najstaršie uzavreté eskortné zákazky, warn | – |

---

## 16. Otvorené otázky pre autora (s navrhnutou odpoveďou)

| # | Otázka | Návrh |
|---|---|---|
| 1 | Abstraktné straty konvojov (`convoy.lost`) sú rezervované pre v1.0 (06/10/14) a gangy ich odkladajú tiež. Presunúť ich do v0.5 ako fázu A tejto feature? | áno; s `base_risk = 0` (strata iba s pomenovanou príčinou), stropom `max_losses_per_day` 2 a vypínačom `losses.enabled`; 06/10/14 neskôr iba pridajú hráča ako útočníka a poistenie |
| 2 | Reprezentácia stretnutia: instance world s panelom na stanici (C) vo v0.5, konvoj ako loď v navigácii (D) až s F25? | áno; C a D vedú do tej istej instancie, F25 pridať do forku, keď sa bude robiť 33 Orbital Events (spoločné API) |
| 3 | Dungeon: nový malý `sb2_convoy_dock` z vanilla dlaždíc, alebo prepoužiť vanilla instanciu (napr. `pirateship`)? | nový malý dungeon, jedna generická varianta vo v0.5; vanilla instancie majú vlastný obsah a NPC, ktoré by sa bili s directorom |
| 4 | Prijatie zákazky (na rozdiel od dodávok)? | áno, 1 aktívna na hráča, bez zálohy; no-show −10 reputácie, zrušenie pred začiatkom zadarmo |
| 5 | Výplata v co-ope: každý účastník plnú sumu, alebo delenie? | plná suma každému účastníkovi × faktor integrity; nepriatelia sa škálujú +50 % na hráča, takže úsilie rastie s odmenou |
| 6 | Strata binárna (celý náklad) alebo čiastočná podľa integrity? | binárna vo v0.5 (čitateľné); čiastočná s poistením (10) vo v1.0 |
| 7 | Riziko zmrazené pri odchode, alebo prepočítané pri vyhodnotení? | zmrazené, pri vyhodnotení `min(zmrazené, prepočítané)`: zásah hráča (chytený poručík, mier) riziko zníži, nikdy nezvýši |
| 8 | Útek pri prehre: odchod s integritou < 50 = prehra? | áno, inak by bol útek vždy lepší než dobojovať |
| 9 | Odmena 6 % hodnoty nákladu × (0,5 + 2 × riziko), 300–6000 px, neutrálny konvoj × 0,8? | áno ako štart, kalibrovať v playteste proti zmluvám (desiatky až stovky px/ks) a bounty minor |
| 10 | Reputácia: `escort` +30 (nájazdníkova frakcia −20), `escort_failed` −15, `escort_no_show` −10, strop +60/deň? | áno; doplniť do `sb2_reputation.config:sources`, `convoy_raid` ostáva rezervovaný pre 06/14 |
| 11 | Cenový efekt straty +magnitúda konvoja, max +20 %, 3 dni? | áno; slabšie než blokáda (+30 %), silnejšie než bežný príchod, aby bola strata viditeľná |
| 12 | Dĺžka stretnutia 4–8 min, 2–4 vlny podľa rizika? | áno; kratšie než ekonomický deň, aby sa stretnutie dalo stihnúť v okne |
| 13 | Výhra nad gangom dá bod fámy do spisu gangu? | áno vo v0.5+ (fáza C), keď existuje 27; zodpovedá riadku „zachytená správa“ v `gang-networks.md` 4.3 |
| 14 | Poradie: implementovať po zmluvách (02, hotové jadro) a reputácii (05)? | áno; fáza A môže ísť hneď po in-game teste zmlúv (nepotrebuje 05 ani 27), fáza B po 05 |

---

**Rozhodnutie autora 2026-12-31:** všetky navrhnuté odpovede (1–14) prijaté, vrátane otázky 1 (abstraktné straty konvojov už vo v0.5 ako fáza A, základné riziko 0, najviac 2 straty denne, vypínač). Riadky F25–F27 zapísané do `docs/engine-fork.md`.

---

## 17. Test plan

### 17.1 Unit testy (`mod/tests/sb2_escort_test.lua`, `python3 tools/run_lua_tests.py`, Lua 5.1/5.3/5.4)

1. Config: platný prejde; `max_risk` 1,5, `alive_cap` 30, neznámy kľúč v `raiders` = chyba s názvom poľa.
2. Riziko: gang pirates sila 0,6 v cieli → 0,6 × 0,30 × 0,6 = 0,108; vojna (1 frakcia) 0,12; kombinácia `1 − (1 − 0,108)(1 − 0,12)` = 0,215; strop 0,5; žiadny zdroj = 0 a `arrival_deferred` chýba.
3. Odložený príchod: konvoj s rizikom zapíše iba odchod; konvoj bez rizika zapíše oba eventy ako dnes (existujúce testy trade flow prejdú bez zmeny).
4. Vyhodnotenie: rovnaký seed a stav = rovnaký výsledok; `won` → príchod vždy; `failed` → strata vždy; `abandoned` 2/3 vĺn pri riziku 0,3 → `p_loss` 0,1; strop 2 straty/deň.
5. `min(zmrazené, prepočítané)`: gang rozpustený medzi odchodom a príchodom → riziko 0, konvoj dorazí.
6. Následky straty: v cieli žiadny `trade_flow_arrival`, `regional_event` `convoy_lost_<kat>` s `+min(0,20, magnitude)`, `items` iba itemy konvoja; cez `prepareDelivery`/`stationStepWorld` cena itemu stúpne; `sb2_supply` nepripočíta relief; `trade_presence` frakcie v cieli ho nepočíta; zmluva na dodávku sa nezmenší.
7. `refreshConvoys` zachová `status = lost`; retencia ho zmaže ako dorazený.
8. Zákazka: konvoj s rizikom 0,14 → nič, 0,2 → zákazka; `max_open` 3; odmena podľa vzorca a stropov; neutrálny × 0,8; determinizmus poradia.
9. Prijatie: druhé prijatie → `taken`; 2 aktívne na hráča → `active_limit`; Nepriateľ u vydavateľa → `standing`; zrušenie vráti `offered`.
10. Join: stanica mimo systému zdroja/cieľa → `wrong_system`; < 600 s do vyhodnotenia → `too_late`; platný join vráti warp s 32-hex uuid a `token`.
11. Výsledok: dedupe `result_id`; `won` → `completed`, výplata účastníkom × faktor integrity, reputácia `escort`; `failed` → `failed`, `escort_failed`; výsledok po vyhodnotení dňa nezmení konvoj, výplata `won` ostane.
12. Výplata: `escortCollect` dvakrát pred `escortCollected` vráti rovnaké id; po ack prázdne.
13. No-show: prijatá, bez joinu, deň prešiel → `escort_no_show` −10; v catch-upe nič.
14. `sb2_wave_core`: počet vĺn 2–4 podľa rizika, rozpočet × co-op, `alive_cap`, integrita −1/s/nájazdník v okruhu, výhra/prehra/timeout, abandon < 50 = fail.
15. Denník: `convoy.lost` s príčinou gangu/vojny a `escort`, `convoy.escorted` s príčinou `contract.posted`; strop.
16. Zrkadlo: `c/<id>` s `k`, `e`, `x` < 120 B; `k/<id>` eskorty < 200 B.
17. Fail-closed: výnimka vo vyhodnotení → konvoj dorazí, error; chybný config → konvoje ako bez modulu.
18. i18n: všetky nové kľúče v en/sk/cs so zhodnými placeholdermi.

### 17.2 In-game (autor, fork build v `C:\Users\rasti\sb2_engine`, hra pred inštaláciou vypnutá)

1. (1 min) Spusti hru, v logu `[SB2_ESCORT] running` bez `[Error]`; záložka Konvoje má stĺpec Riziko.
2. (2 min) Seed demo + vynútená vojna dvoch frakcií (admin) + „Další den“: konvoj z vojnovej zóny má riziko s riadkom „vojna …“; detail ukazuje predpoveď ceny pri príchode aj prepade.
3. (2 min) Admin „Vynútiť prepad“ na konvoji (zdroj `admin`, iba debug) + „Další den“: konvoj PREPADNUTÝ, v cieli dôvod „+X % konvoj z … prepadnutý“, denník `convoy.lost` s klikateľnou príčinou.
4. (2 min) Zákazka eskorty v Zakázkach (alebo admin „Vypísať testovaciu eskortu“): karta s rizikom, odmenou, systémami stretnutia; Prijať; na stanici mimo systému tlačidlo Pripojiť neaktívne s dôvodom.
5. (8 min) Na stanici v systéme zdroja: Pripojiť → beam do doku, HUD, brífing, 2–3 vlny, integrita klesá pri nákladoch; vyhrať. Log `[SB2_ESCORT] result won integrity N`. Po návrate pixely pribudnú raz, reputácia vydavateľa +, konvoj CHRÁNENÝ, po príchode v cieli „−X % konvoj dorazil“.
6. (3 min) Druhá eskorta: nechať nájazdníkov pri nákladoch → `failed`; po vyhodnotení konvoj PREPADNUTÝ, reputácia −15, výplata žiadna.
7. (2 min) Odolnosť: počas boja beam na loď s integritou < 50, počkať 3 min → `failed`; s integritou > 50 → `abandoned` a hod podľa vyčistených vĺn. Zavrieť hru cez správcu úloh po výhre pred vyzdvihnutím výplaty → po štarte výplata prišla presne raz.
8. (co-op, 5 min) Dvaja hráči v tej istej instancii: viac nepriateľov, obaja dostanú výplatu; hráč, ktorý sa pripojil počas poslednej vlny, nie.
9. Výsledky: `python3 tools/local_dev.py results` (konvoje s rizikom, straty, eskorty, max trvanie denného kroku < 1 ms navyše, max čas directora za tick).

---

## Status

- **Verzia**: v1 (otázky rozhodnuté 2026-12-31)
- **Dátum**: 2026-12-31
- **Fáza**: A („Riziko“) implementovaná (2026-12-31, `sb2_convoy_risk`, testy `mod/tests/sb2_escort_test.lua` a balance), čaká na in-game test; B–D bez kódu
- **Odchýlky fázy A od návrhu**: config `sb2_escort.config` obsahuje iba `enabled`, `risk`, `losses` (bloky `encounter`, `raiders`, `limits` prídu s B); vypnuté `enabled` alebo `losses.enabled` = riziko sa nepriraďuje vôbec; gang zdroj je pripravený cez `ctx.gang_sources`, bez 27 prispieva 0; udalosť `convoy.lost` má parametre `odds`, `via`, `who` (bez `risk`, `by`, `escort`; kvôli poradiu `%s`); hod je `sb2_convoy_risk.roll`; zrkadlo `c/<id>` má `k`, `kn`, `rs` (dôvody), `x`; `convoy.lost` neskrýva prepínač konvojov v denníku; detail rizika je v spodnom zozname záložky Konvoje; admin „Vynútiť prepad“ (17.2 krok 3) zatiaľ nie je
- **Cieľová release**: v0.5 (fáza A a B), v0.5+ (C, F25), v1.0 (D s combatom)
- **Závislosti**: trade flow (konvoje, inbox), `sb2_supply`, FIS (vojny, blokády, `applyExternal`), zmluvy (02, nástenka, outbox), Event Log, zrkadlo F4, universe host F2, `universe.sendOwnUniverseMessage`; voliteľne reputácia (05), gangy (27), nájazdníci z 08, F15 (tlačidlo u obchodníka), F25–F27
- **Predpoklady na overenie v hre**: P1 `player.warp("InstanceWorld:<name>:<uuid>:<level>")` z ScriptPane vytvorí zdieľanú instanciu pre všetkých hráčov s rovnakým uuid; P2 promise z `universe.sendOwnUniverseMessage` vo world skripte (rozhodne o F27); P3 `root.itemConfig` v universe kontexte (rovnako ako zmluvy 16)
- **Súvisiace docs**: `docs/roadmap.md` (31), `docs/trade-flow-v01.md`, `docs/economy-system.md`, `docs/delivery-contracts.md`, `docs/faction-reputation.md`, `docs/gang-networks.md`, `docs/raids.md`, `docs/influence-system.md`, `docs/event-log.md`, `docs/coop-mirror.md`, `docs/engine-fork.md`
