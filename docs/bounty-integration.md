# Bounty Integration – Design Document (feature 25, v0.5 → v2.0+)

Rozšírenie vanilla bounty systému (Peacekeeper Station, nástenka, `quests/bounty/`) o väzbu na ekonomiku a frakčný vplyv. Nie je to náhrada ani druhý bounty systém: všetky questy, stopy, súboje, odmeny a rank ostávajú vanilla/FU. Mod iba **počúva**, čo sa stalo, premení to na udalosť galaxie a do nástenky **pridá** zákazky, ktoré vznikli z frakčných udalostí.

Súvisiace: `docs/roadmap.md` (riadok 25 vo v0.5, odsek „Bounties vo v1.0“), `docs/influence-system.md` (blokády, vojny, R1–R6), `docs/economy-system.md` (regional eventy, dôvody cien, hook-inbox), `docs/coop-mirror.md`, `docs/merchant-hook.md`, `docs/auto-stations.md`, `docs/engine-fork.md`.

## Out of scope of this document

- **Galaxy Event Log ako systém** (úložisko, UI kroniky, feature 23). Tento doc definuje iba bounty typy udalostí a ich polia; formát záznamu sa zladí s designom Event Logu, keď vznikne (otvorená otázka 1).
- **Regional Heat (07)** ako systém. Doc definuje, čo bounty do heatu posiela a čo z neho číta; samotný model heatu má vlastný doc.
- **Dynamic Contract Board (02)** všeobecne. Bounty zákazky sú jeho prvý konkrétny druh; ak 02 vznikne skôr, bounty sa stanú `kind = "bounty"` v jeho modeli.
- Nový combat, lode a boarding (v1.0 jadro). Sekcia 7 iba popisuje, čo z nich bounty potrebuje.
- Zmena vanilla/FU balansu odmien, rankov alebo questov.

---

## 1. Ciele

| Cieľ | Prečo (pillar) |
|---|---|
| Dokončená bounty na cieľ spätý s frakciou alebo regiónom hýbe vplyvom, heatom a cenami, s čitateľným dôvodom | Emergent Storytelling, Transparent depth: „chytil som kapitána blokády → blokáda padla → potraviny zlacneli“ |
| Frakčné udalosti (blokáda, vojna) pridávajú na Peacekeeper nástenku vlastné zákazky s jasným účelom | hráč má aktívny nástroj, ako zasiahnuť do kaskády, nielen ju sledovať |
| Žiadny prepis vanilla/FU súborov; iba append patche a vlastné skripty | FU compatibility first |
| Žiadny nový quest generátor; zákazky sú parametrizované volania existujúceho `BountyGenerator` | vision.md Out of scope: „žiadne procedurálne questy zo šablón“ – obsah questu je vanilla, mení sa iba kde a na koho |
| Co-op: jeden výsledok v galaxii na jeden cieľ, odmeny každému účastníkovi ako vo vanille | SP-first, co-op compatible |
| Pod 1 ms; nič per frame okrem lacného porovnania | Performance over features |

**Nie je cieľom v0.5:** Peacekeepers ako frakcia v tabuľke vplyvu, zásah do vanilla bounty ranku (`bountyPoints`), vlastné NPC alebo lode, hľadanosť hráča (19).

---

## 2. Ako funguje vanilla (a čo mení FU)

Fakty z `sb_vanilla_unpacked` a `fu_unpacked` (Starbound 1.4.4, FU aktuálne rozbalené u autora).

### 2.1 Súčasti

| Súčasť | Súbor | Úloha |
|---|---|---|
| Nástenka (objekt) | `objects/outpost/bountyboard/bountyboard.object` + `.lua` | `uniqueId: "bountyboard"`, `onInteraction` vráti `ScriptPane` s `bountyboardgui.config`. V `storage` drží **spoločné** poolly plagátov (`posterPools`), zoznam svetov pre bounty (`bountyWorlds`, s počítadlom použitia), `assignment`, `nextAssignment`, `stationUuid`. Správy: `posterPool`, `addPosters`, `consumeQuest`, `registerQuest`, `assignment`/`setAssignment`, ... |
| Nástenka (UI) | `interface/scripted/bountyboard/bountyboardgui.lua` + `.config` | **Všetka logika generovania plagátov beží tu, na klientovi**: `fillPosters`, `makePoster`, `generatePosterQuest`, výplata odmien v `loadBountyData`, ukladanie `saveBountyData`. Mriežka `gridSize [3,2]` = max 6 plagátov. Pane má `"scripts": [...]` (dá sa appendnúť). |
| Generátor | `scripts/bountygeneration.lua` | `generateGang(seed)`, `BountyGenerator.new(seed, position, systemTypes, categories, endStep)`, `generateBountyNpc(gang, colorIndex, withTitle)`, `generateBountyMonster()`, `generateBountyArc(target, worlds)`, `generateMinorBounty(target, worlds)`, `findWorlds`, `findAssignmentArea`. Výstup = quest arc `{ quests = [{ questId, templateId, parameters }], stagehandUniqueId }`. |
| Pravidlá rankov a typov | `quests/bounty/assignment.config` | `bountyRanks` (5 rankov), `bountyTypes`, `rankStationTypes`, `finalAssignment`, `tutorialAssignment`, `newAssignmentDistance` |
| Graf krokov | `quests/bounty/generator.config` | `steps` (kroky = quest šablóny), `edges` (prechody cez typy stôp), `ends` (váhy konca), `minor` |
| Skript bounty questov | `quests/bounty/bounty.lua` + `stages.lua` | spoločný skript pre `capture_bounty`, `capture_space_bounty`, `capture_ship_bounty`, `kill_bounty_monster`, `find_clue_*`, `bounty_mission`, `bounty_cyberspace`, `cultist_mission1` |
| Manažér na svete | `stagehands/bountymanager.lua` | spawnuje cieľ, gang, stopy, dungeon; sleduje hráčov per `questId`; pri dokončení pošle `<questId>.complete` všetkým hráčom v queste |
| Hráčsky skript | `scripts/player/playerbounty.lua` | `player.config` → `genericScriptContexts.bounty`; hudba, potvrdenia, kontrola existencie stanice, znovu-spustenie `bountyassignment` |
| Priradenie | `quests/bounty/bountyassignment.lua` | nájde systém pre rank, spawne `spacestation_peacekeeper<rank>` (`celestial.systemSpawnObject`), uloží `bountyStation[serverUuid]` |

### 2.2 Ranky, assignmenty, plagáty

- **Rank** = `player.getProperty("bountyPoints")` voči prahom `0 / 115 / 330 / 760 / 1620`. Každý rank má `systemTypes` (vanilla jedna hviezda, FU pridáva `binary1`, `redsun1`, `bluesun1/2`, `blacksun1`, `dying1` a nižšie typy), `rewardMultipliers.money` (vanilla 1–3, **FU 2 / 2.5 / 3 / 3.5 / 4**) a `rewardMultipliers.rank` (1, 2, 4, 8, 16).
- **Assignment** = systém + Peacekeeper stanica typu podľa ranku + **gang** (`generateGang`: meno z `gang.config`, klobúk, farby) + vodca gangu. Po porazení capstone gangu dostane hráč nový assignment `newAssignmentDistance` ďaleko (vanilla 200–250, FU 200–600). Rank V s dokončeným `destroyruin` dostane finálny assignment (Occasus kult, Asra Nox).
- **Plagáty** (`fillPosters`): najprv 1 **major** (`majorGang`, gang assignmentu), potom 1 **minorSpecial** (`cyberspace`; ak `jumpsToRefuel <= 0`, tak `fuel_bounty`), zvyšok **minor** (`minorMonster`, `minorPlanet`, `minorSpace`) na svetoch, ktoré navštevuje major. Keď hráč nazbiera `pointsToCapstone` alebo rank presiahne assignment, pool sa prepne na **capstone** (jediný plagát, vodca gangu).
- Poolly plagátov sú v **objekte nástenky**, takže hráči na tej istej stanici vidia tie isté plagáty s tým istým arcom (tie isté `questId` aj `stagehandUniqueId`). Kópia u hráča je v `bountyData[serverUuid].posters`.

### 2.3 Stopy a priebeh

- Major arc má `stepCount` krokov (default 4), každý krok je prechod cez typ stopy z `edges`: `planetClue`, `spaceClue`, `diversion`, `decoy`, `vaultClue`/`returnVault*` (trezor s klávesnicou, `skipSteps` preskočí kroky), `cultistClue*`, `tutorial`. Kroky: `find_clue_npc|object|item|scan` a ich `find_space_*` varianty.
- Koniec arcu podľa `ends`: `capture_bounty` 0.6 (dungeon na planéte), `capture_space_bounty` 0.2 (anomália `bountyanomaly` v systéme), `capture_ship_bounty` 0.2 (loď `bountyship` v systéme). Minor monster = `kill_monster`.
- Cieľ NPC typu `bountytarget`, druh z `bounty.config:npc.species` (FU pridáva 17 svojich rás), meno + prefix/suffix, modifikátor správania `scared / crazy / deceptive / tricky / bribe`.
- **Útek**: `bounty-flee` → cieľ sa transportuje preč → `storage.event.escape` → `quest.fail()` (stages.lua `killBountyStage`).

### 2.4 Dokončenie a odmeny (kľúčové pre hook)

1. `bounty.lua questComplete()` na **poslednom** queste arcu zavolá `modifyQuestEvents("Captured", money, rank, credits)` → zapíše `player.setProperty("newBountyEvents", { [questId] = { status, money, rank, credits, cinematic } })`. `questFail` zapíše `status = "Failed"` s nulami (aj pri opustení).
2. Odmena sa **nevyplatí hneď**. Až pri ďalšom otvorení nástenky `loadBountyData` prejde `self.posters`, pre prijaté a už neaktívne plagáty nájde záznam v `newBountyEvents`, vyplatí `money` a `peacecredit` (`player.giveItem`), pripočíta `bountyPoints`, pošle `consumeQuest` objektu a **celé `newBountyEvents` vymaže**.
3. Odmeny v arcu sú už preškálované: `scaleRewards(questConfig.rewards, rank)`. Základ: minor 350 / 5 / 1 kredit, major 1000 / 25 / 3, capstone 2500 / 25 / 5 (money / rank / peacecredit).

Dôsledok: `newBountyEvents` je **spoľahlivá schránka dokončení** medzi dokončením questu a otvorením nástenky, a `bountyData.posters` k nej drží kontext (cieľ, gang, svety, kategória). Záznam s `questId`, ktorý nie je na žiadnom plagáte hráča, nástenka **zmaže bez výplaty**.

### 2.5 Čo mení FU (a čo z toho vyplýva)

| FU zmena | Súbor | Dopad na nás |
|---|---|---|
| Viac rás cieľov, prefixy, sufixy, mená gangov | `bounty.config.patch`, `gang.config.patch` | mapovanie druh → frakcia musí tolerovať FU rasy bez frakcie |
| Väčšie peňažné násobky, viac typov hviezd, väčšia vzdialenosť assignmentu | `assignment.config.patch` | odmeny našich zákaziek čítame z `assignment.config` za behu, takže dostaneme FU čísla bez kópie |
| Vylúčený typ planéty `ffunknown` | `generator.config.patch` | `findWorlds` to rešpektuje automaticky |
| Skript `cultist_mission1` nahradený `bounty_asra.lua` (obalí `bounty.lua` cez `require` a prepíše `questComplete/questFail`) | `cultist_mission1.questtemplate.patch` (`op: replace /script`) | precedens pre wrapper vzor; **my `script` šablón nenahrádzame** (kolízia s FU a inými modmi) |
| Vlastné mapy Peacekeeper staníc, obchod za `peacecredit` (reward bagy), `elitebountyhunter`, `crewmemberbountyhunter` | `dungeons/space/peacekeeperstation/*.json`, `recipes/peacekeeperstore/*`, `npcs/...` | v1.0 kandidáti na bounty hunter encounter (19); dungeony nepatchujeme |

Nástenku, `bountyboardgui.lua`, `bounty.lua` ani `bountygeneration.lua` FU nemení.

### 2.6 Kde sa dá zavesiť bez prepisu

| Udalosť | Kde vzniká | Náš hook | Prepis? |
|---|---|---|---|
| Bounty dokončená / zlyhala | `bounty.lua` → `newBountyEvents[questId]` | vlastný generic player skript (append do `player.config:genericScriptContexts`) číta property s intervalom | nie |
| Kontext cieľa (meno, druh, gang, svety, kategória, typ) | `bountyData[serverUuid].posters[*]` | to isté čítanie, iba pri novom `questId` | nie |
| Otvorenie nástenky | `bountyboard.lua onInteraction` → ScriptPane | append `scripts` v `bountyboardgui.config` (náš skript obalí `init`/`update` ako FU v `bounty_asra.lua`) + `add` widget tlačidla | nie |
| Zostavenie arcu pre našu zákazku | `BountyGenerator` | `require "/scripts/bountygeneration.lua"` v našom pane, volanie s našimi parametrami | nie |
| Dokončenie našej zákazky | posledný quest arcu | arc končí našou šablónou `sb2_bounty_report` (sekcia 4.4) | nie (nový súbor) |
| Smrť / útek cieľa | `bountymanager` → `<questId>entityDied`, `storage.event.escape` | **v0.5 nie** (handler v cudzom kontexte, riziko kolízie mien správ); v2.0 viď 9 | – |

Peacekeeper stanica **je stanicou ekonomiky** od PR #13 (2026-12-13): `InstanceWorld:spacestation_peacekeeper<N>:<uuid>` je perzistentná inštancia systémového objektu, `sb2_auto_station` ju prijme cez zoznam `persistent_instances` (stabilné id stanice z uuid systémového objektu) a automat `peacekeepervendingmachine` je v merchant hooku už od M6 (vanilla `OpenMerchantInterface`). Bounty efekty na cenu teda môžu ísť aj priamo na stanicu Peacekeeperov, nielen na známe stanice v okolí. _Pôvodný text (pred PR #13):_ Peacekeeper stanica dnes **nie je stanicou ekonomiky**: je to `InstanceWorld:spacestation_peacekeeper<N>:<uuid>` (perzistentná inštancia systémového objektu) a `sb2_auto_station` takéto id odmieta ako `ephemeral_instance`; automat `peacekeepervendingmachine` má statický `interactAction` a nie je v zozname merchant hooku. Bounty efekty preto mieria na **známe stanice v regióne cieľa**, nie na Peacekeeper stanicu (otvorená otázka 4).

---

## 3. v0.5 – mechaniky

### 3.1 Dva zdroje bounty udalostí

| Zdroj | Čo to je | Väzba na frakciu | Efekt |
|---|---|---|---|
| **Vanilla plagát** | gangy a monštrá Peacekeeperov, generované vanillou | **iba regionálna**: systém(y), kde sa bounty odohrala; voliteľne druh cieľa → frakcia (`species_affiliation`, default vypnuté) | Regional Heat −, cenový dôvod „bounty Peacekeeperov“ na známych staniciach v dosahu |
| **Frakčná zákazka (sb2)** | plagát, ktorý pridal mod z frakčnej udalosti; obsah questu generuje vanilla `BountyGenerator` | **explicitná**: `faction`, `event_id`, `target_station` | zásah do konkrétnej blokády alebo vojny + vplyv + cena |

Default bez `species_affiliation`: chytiť apexského zlodeja neznamená oslabiť Apex. Druh je kozmetika vanilly, nie politika; politiku nesú iba frakčné zákazky. Hráč tak vždy vie, prečo bounty frakciou pohla.

### 3.2 Detekcia dokončenia vanilla plagátu

Generic player skript `sb2_bounty_watch` (kontext `sb2_bounty`, klient, beží na každom hráčovi):

1. Každých `poll_interval_seconds` (default 2 s) prečíta `newBountyEvents`. Ak sa množina kľúčov nezmenila, koniec (jedno porovnanie).
2. Pre nový `questId` so `status` `Captured` alebo `Failed` nájde plagát v `bountyData[player.serverUuid()].posters`, ktorého `arc.quests` ho obsahuje. Z plagátu vezme `category`, `questConfig.endStep`, `target` (`type`, `name`, `species`, `gang.name`), `worlds` (celestial súradnice) a `arc.stagehandUniqueId`.
3. Zostaví report (4.3) a vloží ho do lokálneho outboxu (player property `sb2_bounty_player`). Outbox sa odosiela host ceste rovnako ako registrácia stanice: `sb2.host.bountyReport` → player host → `sb2.universe.bountyReport`.
4. Spracované `questId` si pamätá v kruhovom zozname (64), aby ich po reloade neposlal znova. Do `newBountyEvents` ani `bountyData` **nikdy nepíše**; vanilla nástenka vyplatí odmeny ako vždy.

`Failed` sa reportuje tiež (štatistika, v2.0 pamäť), ale v0.5 nemá efekt. Vylúčené kategórie a kroky (config): `tutorial`, `capstone` finálneho assignmentu, `endStep` `cultist_mission` a `tutorial_bounty`, aby príbehová línia Occasus ostala čistá.

### 3.3 Frakčné zákazky

**Ponuka (offer)** vzniká v dennom kroku na serveri z `faction_state`, je to malý dátový záznam bez quest arcu:

| `kind` | Spúšťač | Cieľ | Koniec arcu | Efekt pri dokončení |
|---|---|---|---|---|
| `blockade_captain` | aktívna blokáda frakcie F trvajúca ≥ `min_event_days` (2) | kapitán blokády: `bountytarget` druhu z `F.home_races`, gang „blokádna eskadra F“ | `capture_ship_bounty` alebo `capture_space_bounty` (loď/anomália v systéme, „bounty na blokujúcu loď“) | `strength` blokády −0.5; pri ≤ 0 blokáda skončí dnes s `cause = "bounty:<id>"`; cieľová stanica dostane `blockade_cooldown_until = day + 5` (R4 ju nevyberie); vplyv F na stanici −0.05, obeť +0.03; F `aggression` −1 |
| `war_raider` | aktívna vojna F ↔ G | nájazdník F pri hube G | ľubovoľný `ends` | `war_days` +2 (R1 mier príde skôr, panel ukáže nový dátum); vplyv F v systéme hubu −0.03 |
| `gang_crackdown` | Regional Heat systému ≥ prah (až keď existuje 07) | gang regiónu | ľubovoľný | heat −, cena − (rezervované, v0.5 vypnuté) |

Pravidlá ponúk: najviac 1 ponuka na frakčnú udalosť, najviac `max_open_offers` (6) spolu, ponuka zaniká s udalosťou (`expires_day` = koniec blokády/vojny). Všetky čísla sú v `sb2_bounty.config`, nie v Lua.

**Zobrazenie a prijatie**: append skript v pane nástenky pridá tlačidlo „Frakčné zákazky (N)“ (N z mirroru alebo `sb2.host.bountyOffers`). Otvorí vlastný pane `sb2_bounty_contracts`: zoznam ponúk s frakciou, cieľovou stanicou, dôvodom („Blokáda Apexov nad Fenrir Hub, deň 3 zo 14“), očakávaným efektom („blokáda −50 %, pri druhom úlovku padne“) a odmenou. Ten istý zoznam ukáže (iba na čítanie) záložka Frakcie v termináli `sb2_market`, aby hráč vedel, kam letieť.

**Arc** sa vytvorí až pri prijatí, na klientovi (ako vo vanille, `BountyGenerator` potrebuje `celestial`):

```
seed      = sb2_prng.hash(world_seed, "bounty", offer.id)          -- rovnaký cieľ (meno, vzhľad) pre všetkých
generator = BountyGenerator.new(seed, systemPosition(offer.system), offer.system_types, offer.categories, offer.end_step)
generator.level   = cfg.level_by_rank[hráčov rank]                  -- obtiažnosť podľa vanilla ranku hráča
generator.rewards = {}                                              -- vanilla odmenu v arcu nevyplácame, viď nižšie
target    = generator:generateBountyNpc(gang_z_offeru, farba, true)
arc       = generator:generateBountyArc(target, worlds_okolo_systemu)
arc.quests += { templateId = "sb2_bounty_report", parameters = { offer_id, report_v = 1 } }
player.startQuest(arc, player.serverUuid())
```

`worlds_okolo_systemu` = `findWorlds(systemPosition(offer.system), system_types, max_size)` zoradené podľa vzdialenosti; ak v systéme blokády nie je vhodný svet, použije sa najbližší a pane to povie („cieľ je 2 sektory od blokády“). `system_types` = zjednotenie `systemTypes` všetkých rankov z `assignment.config` (s FU patchom).

**Odmena** zákazky = vanilla základ z `assignment.config:bountyTypes[offer.reward_type].questConfig.rewards` × `bountyRanks[hráčov rank].rewardMultipliers.money` (FU hodnoty) × `reward_scale` z configu (default 1.0). Vypláca ju `sb2_bounty_report` (`money`, `peacecredit` cez `player.giveItem`) hneď po dokončení, lebo vanilla nástenka by záznam bez plagátu zmazala bez výplaty. `bountyPoints` (vanilla rank) sa v0.5 **nemení** (otvorená otázka 3).

### 3.4 Od reportu k efektu

```
klient: report → outbox → sb2.host.bountyReport → sb2.universe.bountyReport
server (universe host, okamžite):
  validácia, dedupe (report_id, offer_id), denný strop
  → bounty_state.pending (efekt čaká na denný krok)
  → Galaxy Event Log: záznam so stavom "pending, účinok v deň D+1"
  → odpoveď { ok, accepted | duplicate | rejected, reason }
server (sb2_economy_day.universeDay, pre každý deň d):
  (1) trade flow
  (2) sb2_bounty_effects.apply(pending ≤ d) → úpravy udalostí + delty vplyvu pre FIS   [nový krok]
  (3) FIS dayTick (vidí oslabenú/zrušenú blokádu, aplikuje delty vplyvu)
  (4) sb2_bounty_contracts.refresh(faction_state, d) → nové/zaniknuté ponuky            [nový krok]
  (5) ctx.faction_events hook → hook-inbox (vrátane bounty regional_eventov pre ceny)
```

Prečo cez denný krok a nie hneď: FIS mení stav iba v dennom ticku (influence doc 2.4, determinizmus). Hráč čaká najviac jeden ekonomický deň (30 min hrania) a vidí to v Event Logu aj v pane („účinok o 12 min“). Úpravy faction state robí FIS (`sb2_faction_rules` dostane `context.external`), bounty modul iba počíta, čo sa má stať. FIS ostáva jediný, kto píše `faction_state`.

### 3.5 Cena a dôvod

- Bounty regionálny event: `{ type = "regional_event", label = "bounty_peacekeepers", magnitude = −0.05, categories = ["*"], expires_day = d + 5 }` pre známe stanice so `system_key` v dosahu `effect_radius` (default = `neighbour_distance` FIS) od systému bounty.
- **Neskladá sa**: jeden label na stanicu; ďalšia bounty obnoví `expires_day` a vezme `max` magnitúdy, nie súčet. Farmenie minor bounty v jednom systéme cenu nezrúti.
- Dôvod v merchant okne a termináli: kľúč `reason.bounty_peacekeepers` („−5 % bounty Peacekeeperov“). Pri zákazke `blockade_captain` je hlavný cenový efekt zánik `blockade_<faction>` (+30 %), dôvod zmizne štandardným decayom DPS; Event Log nesie vetu „blokáda Apexov prelomená, kapitán X zajatý“.
- Ak v dosahu nie je žiadna známa stanica, event sa nezapíše, Event Log to povie („bez známej stanice v dosahu“). Ticho sa nestratí nič.
- Keď existuje Regional Heat (07): vanilla bounty pošle `heat_delta` (minor −0.02, major −0.05, capstone −0.15) a priamy cenový event sa vypne (`price_via_heat: true`), aby sa efekt nepočítal dvakrát.

### 3.6 Co-op

| Situácia | Správanie |
|---|---|
| Dvaja hráči prijmú ten istý vanilla plagát (spoločný pool nástenky = rovnaký arc) | oba klienty pošlú report s rovnakým `report_id` (`stagehandUniqueId`); server aplikuje efekt raz, druhý dostane `duplicate`; vanilla odmeny dostane každý od nástenky ako vždy |
| Dvaja hráči prijmú tú istú frakčnú zákazku | každý má vlastný arc (iné `questId`, rovnaký cieľ podľa seedu); prvé dokončenie **vyrieši** ponuku (efekt raz), ďalšie dokončenia dostanú plnú odmenu bez efektu a pane to povie („už vyriešené hráčom X“) |
| Host offline / správa sa stratí | report ostáva v outboxe klienta, opakovanie s backoffom, server je idempotentný podľa `report_id` |
| Klient bez forku (vanilla) | watcher funguje (iba vanilla API), report ide request cestou; tlačidlo zákaziek ukáže zoznam cez `sb2.host.bountyOffers` |
| Zrkadlenie | ponuky sa zrkadlia ako kľúče `b/<offer_id>` v `sb2_mirror` (malé záznamy, rovnaký throttle) |

Trust-based: server overí tvar, strop a dedupe, nie pravdivosť (žiadny anti-cheat, vision.md).

---

## 4. Dátové štruktúry

Všetky perzistentné záznamy majú `schema_version` (konvencia projektu), správy majú `v`. Migrácie cez `sb2_migrations`, backup pred migráciou ako pri ostatných stavoch.

### 4.1 Config `mod/configs/sb2_bounty.config`

```json
{
  "schema_version": 1,
  "enabled": true,
  "watch": { "poll_interval_seconds": 2, "seen_ring": 64, "outbox_max": 32, "retry_seconds": [5, 15, 60, 300] },
  "exclude": { "categories": ["tutorial"], "end_steps": ["cultist_mission", "tutorial_bounty"], "final_assignment": true },
  "species_affiliation": false,
  "vanilla_effects": {
    "minor":        { "heat_delta": -0.02, "price_magnitude": -0.03, "price_days": 3 },
    "minorSpecial": { "heat_delta": -0.02, "price_magnitude": -0.03, "price_days": 3 },
    "minorPlanet":  { "heat_delta": -0.02, "price_magnitude": -0.03, "price_days": 3 },
    "major":        { "heat_delta": -0.05, "price_magnitude": -0.05, "price_days": 5 },
    "capstone":     { "heat_delta": -0.15, "price_magnitude": -0.08, "price_days": 7 }
  },
  "price": { "label": "bounty_peacekeepers", "reason_key": "reason.bounty_peacekeepers", "categories": ["*"],
             "effect_radius": null, "stack": "max", "price_via_heat": false },
  "contracts": {
    "max_open_offers": 6, "min_event_days": 2,
    "kinds": {
      "blockade_captain": { "enabled": true, "trigger": "blockade", "end_steps": ["capture_ship_bounty", "capture_space_bounty"],
                            "reward_type": "majorGang", "reward_scale": 1.0, "categories": ["anomaly", "ship"],
                            "effects": { "blockade_strength": -0.5, "blockade_cooldown_days": 5,
                                         "influence_aggressor": -0.05, "influence_victim": 0.03, "aggression": -1 } },
      "war_raider":       { "enabled": true, "trigger": "war", "end_steps": null, "reward_type": "majorGang", "reward_scale": 1.0,
                            "categories": ["planet", "anomaly", "ship"],
                            "effects": { "war_days": 2, "influence_aggressor": -0.03 } },
      "gang_crackdown":   { "enabled": false, "trigger": "heat", "heat_threshold": 0.6 }
    },
    "level_by_rank": [2, 3, 4, 5, 6]
  },
  "caps": { "max_reports_per_day": 32, "resolved_ring": 512, "stale_report_days": 30, "state_max_bytes": 65536 }
}
```

`effect_radius: null` = použi `neighbour_distance` z `sb2_factions.config`. Validácia pri init; chyba = jasná error správa a bounty integrácia sa nespustí (zvyšok modu beží).

### 4.2 Universe stav `sb2_bounty_state` (schema 1)

Samostatný logický kľúč v tom istom backende ako `sb2_faction_state` (mod storage na forku). Strop `state_max_bytes` (64 KB) kvôli 4 MiB rozpočtu, ktorý už auto stanice využívajú do ~3 MB.

```json
{
  "schema_version": 1,
  "next_offer_seq": 12,
  "offers": {
    "bo_0011": { "kind": "blockade_captain", "faction": "apex", "victim": "floran", "event_id": "ev_0001",
                 "target_station": "fenrir_hub", "system_key": "system_120_455_7", "world_coords": [120, 455, 7],
                 "created_day": 147, "expires_day": 159, "status": "open", "resolved_by": null, "resolved_day": null }
  },
  "pending": [
    { "report_id": "sb2:bo_0011:9f3c...", "offer_id": "bo_0011", "source": "sb2", "category": "major",
      "status": "captured", "systems": ["system_120_455_7"], "received_day": 148, "apply_day": 149 }
  ],
  "resolved": [ { "report_id": "van:4be1...", "day": 146 } ],
  "daily": { "day": 148, "reports": 3 },
  "stats": { "captured": 14, "failed": 2, "by_kind": { "blockade_captain": 3 } },
  "targets": null,
  "migration_history": []
}
```

| Pole | Účel |
|---|---|
| `offers` | otvorené a nedávno vyriešené ponuky (vyriešené sa mažú po `stale_report_days`) |
| `pending` | prijaté reporty, ktorých efekt sa aplikuje v dennom kroku `apply_day` |
| `resolved` | kruhový zoznam `report_id` (dedupe, `resolved_ring`) |
| `daily` | počítadlo pre `max_reports_per_day` |
| `targets` | rezervované pre v2.0 (ciele s pamäťou, sekcia 8), vo v0.5 vždy `null` |

### 4.3 Report (správa, protokol v1)

```json
{
  "v": 1,
  "report_id": "van:<arc.stagehandUniqueId>",
  "source": "vanilla",
  "status": "captured",
  "category": "major",
  "end_step": "capture_space_bounty",
  "target": { "type": "npc", "name": "Slick Hawkins", "species": "apex", "gang": "Rowdy Peace Disturbers" },
  "systems": ["system_120_455_7", "system_121_455_3"],
  "offer_id": null,
  "player": "<player uuid>",
  "reported_clock": 266820.0
}
```

`report_id`: vanilla `van:<stagehandUniqueId>` (spoločné pre hráčov na tom istom plagáte), zákazka `sb2:<offer_id>:<questId>` (per hráč; ponuku rieši `offer_id`). `systems` = `system_key` zo súradníc `poster.worlds` (rovnaký formát ako `sb2_station.systemKey`). Odpoveď servera: `{ ok, result = "accepted"|"duplicate"|"rejected", reason?, apply_day? }`.

### 4.4 Quest šablóna `quests/sb2/sb2_bounty_report.questtemplate`

Nová šablóna (žiadny prepis), posledný člen arcu frakčnej zákazky. `ephemeral: true`, bez dialógov. Skript pri `init` overí `offer_id`, vyplatí odmenu, vloží report do outboxu a hneď `quest.complete()`. Keďže capture quest už nie je posledný, `bounty.lua` nezapíše `newBountyEvents` a vanilla nástenka nič nezmaže ani nevyplatí; jediná výplata je naša. Toto treba overiť v hre (test plan 10.2 bod 5).

### 4.5 Player property `sb2_bounty_player` (schema 1)

```json
{ "schema_version": 1, "seen": ["<questId>", "..."], "outbox": [ { "report": { "v": 1 }, "tries": 1, "next_try_clock": 266830.0 } ],
  "accepted": { "bo_0011": { "quest_ids": ["..."], "accepted_clock": 266000.0 } } }
```

Klientská, malá (stropy `seen_ring`, `outbox_max`). Nečitateľný stav: zaloguje sa chyba, property sa **neprepíše**, watcher sa pre session vypne (vanilla bounty ide ďalej).

### 4.6 Galaxy Event Log – bounty typy

Formát záznamu určí Event Log design; bounty dodá tieto typy a polia (všetky s `cause_id` pre kroniku 23):

| `type` | Polia | Veta (i18n kľúč) |
|---|---|---|
| `bounty.captured` | `report_id`, `target.name`, `gang`, `systems`, `effects[]` | `event.bounty.captured` |
| `bounty.contract_resolved` | `offer_id`, `kind`, `faction`, `target_station`, `by_player`, `effects[]` | `event.bounty.contract_resolved` |
| `bounty.blockade_broken` | `event_id`, `faction`, `target_station`, `cause_id = report_id` | `event.bounty.blockade_broken` |
| `bounty.offer_posted` / `bounty.offer_expired` | `offer_id`, `kind`, `cause_id = event_id` | `event.bounty.offer_*` |

Do doby, kým Event Log existuje, sa tieto záznamy logujú (`[SB2_BOUNTY]`) a posledných 20 drží `stats` pre pane.

### 4.7 Úpravy existujúcich schém (aditívne, bez bumpu)

- `faction_state.events[*].strength` (number, default 1.0) a `cause_end` (string), `influence`/`known_stations` bez zmeny.
- `faction_state.cooldowns[station_id] = { blockade_until = day }` (mapa, chýba = žiadne).
- `sb2_faction_rules.dayTick` context: `external = { influence_deltas = [...], event_adjustments = [...], war_day_bonus = {...} }`; R4 ignoruje stanice s aktívnym `blockade_until`.
- Chýbajúce polia = defaulty, zlý typ = chyba validácie (rovnaké pravidlo ako `delivered_ids` v DPS).

---

## 5. Kto čo vlastní

| Modul / súbor | Kontext | Vlastní | Typ |
|---|---|---|---|
| `sb2_bounty_config.lua` | čistý | načítanie a validácia `sb2_bounty.config` | nový |
| `sb2_bounty_report.lua` | čistý | stavba a validácia reportu z `bountyData` + `newBountyEvents`, `report_id`, `system_key` | nový |
| `sb2_bounty_state.lua` | čistý | schéma `sb2_bounty_state`, dedupe, stropy, migrácie | nový |
| `sb2_bounty_contracts.lua` | čistý | ponuky z `faction_state` (refresh, expirácia, determinizmus) | nový |
| `sb2_bounty_effects.lua` | čistý | pending → `external` pre FIS + regional eventy + Event Log záznamy | nový |
| `scripts/sb2_bounty_watch.lua` | generic player (klient) | čítanie `newBountyEvents`, outbox | nový + append patch `player.config` |
| `interface/.../sb2_bounty_board_ext.lua` | ScriptPane nástenky | tlačidlo, počet ponúk; obalí `init`/`update` | nový + append patch `bountyboardgui.config` |
| `interface/scripted/sb2_bounty_contracts/` | ScriptPane | zoznam ponúk, prijatie, stavba arcu | nový |
| `quests/sb2/sb2_bounty_report.*` | quest | výplata, report zákazky | nový |
| `sb2_faction_rules.lua` | čistý | aplikuje `external` (jediný zapisovateľ `faction_state`) | rozšírenie |
| `sb2_economy_day.lua` | čistý | kroky (2) a (4) v `universeDay` | rozšírenie |
| `sb2_host_protocol.lua`, `sb2_universe_host.lua`, player host | server / host | `sb2.host.bountyReport`, `sb2.host.bountyOffers`, `sb2.universe.bountyReport`, `sb2.universe.bountyOffers` | rozšírenie |
| `sb2_mirror.lua` | server | kľúče `b/<offer_id>` | rozšírenie |
| `mod/configs/lang/en|sk|cs.config` | – | `reason.bounty_peacekeepers`, `bounty.*`, `event.bounty.*` | rozšírenie |

C++ nie je pre v0.5 potrebné. Kandidát na engine riadok (rozhodne lead, nie súčasť tohto docu): callback `questCompleted/questFailed(questId, arcDescriptor)` pre generic player skripty vo forku; odstránil by polling aj okno pred otvorením nástenky (otvorená otázka 6).

### Čo ostáva nedotknuté

`bountyboard.lua`, `bountyboardgui.lua`, `bounty.lua`, `stages.lua`, `bountygeneration.lua`, `bountymanager.lua`, `playerbounty.lua`, všetky `*.questtemplate` vanilly a FU, `assignment.config`, `generator.config`, FU patche, dungeony Peacekeeper staníc, vanilla odmeny a `bountyPoints`, property `bountyData`, `bountyPosters`, `bountyStation`, `newBountyEvents` (iba čítame). Patche sú iba `add` na koniec poľa `scripts` / `genericScriptContexts` a nový widget.

---

## 6. Výkon (< 1 ms)

| Miesto | Frekvencia | Cena |
|---|---|---|
| Watcher | každé 2 s | jedno `player.getProperty` malej tabuľky + porovnanie kľúčov; pri novom kľúči jedno čítanie `bountyData` (raz za bounty) |
| Outbox | iba ak nie je prázdny | jedna správa za `retry_seconds` |
| Server report | raz za bounty | O(1) dedupe (mapa nad ringom), zápis cez existujúci flush |
| Denný krok (2)+(4) | raz za ekonomický deň | O(P + E + O): pending ≤ 32, faction eventy ≤ desiatky, ponuky ≤ 6; < 1 ms |
| Regional eventy | raz za deň | ≤ počet staníc v dosahu, cez existujúci hook-inbox so stropmi |
| Pane zákaziek | pri otvorení | `BountyGenerator` beží asynchrónne ako vo vanille (coroutine), nie v ticku entity |

Žiadny per-frame kód na serveri. Úložisko: `sb2_bounty_state` ≤ 64 KB s kontrolou `sb2_storage.estimateJsonSize`.

---

## 7. Edge cases a zlyhania

| Prípad | Správanie |
|---|---|
| Nástenka otvorená skôr, než watcher videl záznam (okno ≤ 2 s) | záznam je stratený pre sb2 (vanilla odmena sa vyplatí); log `info: bounty <questId> consumed before watch`; zmiernenie: append skript nástenky obalí vanilla `init` a ešte pred ním prečíta `newBountyEvents` + `bountyData` a zapíše reporty do outboxu (`sb2_bounty_player`); vanilla ich spotrebuje až v coroutine v `update`, takže okno zmizne |
| `bountyData` iného tvaru (iný mod, budúca verzia) | `sb2_bounty_report.validate` zlyhá → error raz za session s kľúčom, ktorý chýba, report sa nepošle, watcher sa vypne; vanilla nedotknutá |
| Chýbajúce vanilla assety (`/scripts/bountygeneration.lua`, `assignment.config:bountyTypes`) | kontrola pri init (vzor `sb2_fu_check`), bounty integrácia sa nespustí s jasnou správou |
| `sb2_bounty_state` poškodený alebo neznáma schéma | fail-closed: nič sa nenačíta ani neprepíše, error P0 v logu, bounty efekty vypnuté; ekonomika a FIS bežia ďalej |
| Prekročený `state_max_bytes` | zmažú sa najstaršie vyriešené ponuky a `resolved` nad ringom, warn v logu s počtom |
| Ponuka zanikla (blokáda skončila), hráč dokončí neskôr | odmena sa vyplatí, efekt `void` s dôvodom „udalosť už skončila“, Event Log to zapíše |
| Dva `blockade_captain` úlovky v ten istý deň | aplikujú sa postupne podľa `report_id`; druhý môže blokádu ukončiť |
| Blokáda zrušená počas vojny (R2) | R2 drží vojnu, ale nevytvára novú blokádu na stanici s `blockade_until`; vojna končí cez R1 (s `war_days` bonusom) |
| Report starší ako `stale_report_days` | `rejected: stale` (ring už nemusí pamätať `report_id`) |
| Denný strop reportov | `rejected: daily_cap`, klient report zahodí s warn logom (nie opakuje donekonečna) |
| Hráč opustí zákazku | `Failed` / quest zmizne → `accepted` sa uprace pri ďalšom poll, ponuka ostáva otvorená |
| Neaktivita (catch-up v `universeDay`) | pending s `apply_day` v preskočenom okne sa aplikujú v prvom simulovanom dni, poradie podľa `apply_day`, `report_id` |
| Peacekeeper stanica nie je stanica ekonomiky | efekty idú na známe stanice v dosahu; bez nich iba Event Log a heat |
| Vanilla bounty mimo známych systémov (bežné: bounty systémy sú náhodné hviezdy) | rovnako; to je očakávaný stav, nie chyba |
| FU update premenuje `endStep` alebo kategóriu | neznáma kategória = `vanilla_effects.minor`, warn raz; neznámy `endStep` v configu zákaziek = chyba validácie pri init |

---

## 8. v1.0 – frakčná AI vydáva „wanted“ ciele

Predpoklady: utility AI (v0.5 jadro), personality (v1.0), Faction Standing (05), Regional Heat (07), nový combat a boarding.

- **Utility akcia `ISSUE_WANTED(target)`**: frakcia ju skóruje z vlastných konfliktov (straty konvojov, blokáda proti nej, privateeri rivala). Personality škáluje váhu (Defender a Trader vydávajú viac, Aggressor menej, radšej útočí sám). Panel frakcie ukáže motiváciu a skóre ako pri iných akciách.
- **Väzba na 14 Letters of Marque**: privateer s licenciou frakcie A je pre frakciu B automaticky kandidát na wanted; licencia aj wanted zanikajú pri mieri (R1).
- **Väzba na 19 Wanted Level**: keď hráč prepadáva konvoje, jeho hľadanosť u obete vytvorí ponuku **na hráča**; NPC bounty hunteri (FU `elitebountyhunter` ako základ, nič neprepisujeme) prichádzajú ako encounter. Je to PvE, nie PvP.
- **Lodné a boarding bounty**: koniec arcu `capture_ship_bounty` sa nahradí stretnutím nového combatu; zajatie živého kapitána cez boarding dá vyšší efekt a odmenu než zničenie lode („dead or alive“ ako voľba so zreteľným rozdielom).
- **Odmeny v reputácii**: popri peniazoch standing u zadávajúcej frakcie (05) a perky (zľava v doku, prístup k zákazkám vyššej úrovne); standing u frakcie cieľa klesá. Peacekeepers zvážiť ako neutrálnu inštitúciu so standingom (otvorená otázka 2).
- **Public hook** (v1.0 modding): `onBountyResolved(report, effects)` pre tretie strany.

## 9. v2.0+ – ciele s pamäťou

- Pole `targets` v `sb2_bounty_state`: register pomenovaných cieľov `{ target_id, seed, name, gang, faction, status = "escaped"|"captured"|"active", escapes, last_seen_system, grudge }`, strop ~100 záznamov.
- **Utečený cieľ sa vráti**: útek (`storage.event.escape`) sa vo v0.5 nedá odlíšiť od opustenia questu (vanilla zapíše len `Failed`). v2.0 potrebuje buď engine callback (otvorená otázka 6), alebo wrapper skript nad capture šablónami vo vzore FU `bounty_asra.lua` – ten však vyžaduje `replace /script` a koliduje s inými modmi, preto preferujeme engine cestu. Vrátený cieľ má rovnaký seed (meno, tvár), vyšší level a značku „znovu na úteku“.
- **Gang sa pomstí**: po zajatí vodcu gang zvýši heat v regióne a môže vyslať encounter na hráča; frakcia, ktorá gang využívala, si to pamätá (inter-faction memory z vision.md v2.0+).
- Kronika (23) vie vykresliť celý príbeh cieľa naprieč dňami cez `cause_id`.

---

## 10. Test plan

### 10.1 Standalone Lua testy (`python3 tools/run_lua_tests.py`)

1. Config: platný config prejde; chýbajúci `end_steps`, záporný strop alebo neznámy `trigger` = chyba s názvom poľa.
2. Report z fixture `bountyData` + `newBountyEvents` (major, minor monster, capstone, Failed): správne `category`, `target`, `systems`, `report_id = van:<stagehandUniqueId>`; questId mimo plagátov → `nil` + dôvod.
3. Dedupe: dva reporty s rovnakým `report_id` → `accepted`, `duplicate`; zákazka: prvé dokončenie rieši ponuku, druhé `accepted` bez efektu.
4. Stropy: 33. report v dni → `daily_cap`; stav nad `state_max_bytes` → uprace sa, warn.
5. Ponuky: blokáda 1 deň → nič; 2 dni → `blockade_captain`; blokáda skončí → ponuka `expired`; najviac 1 ponuka na udalosť, najviac 6 spolu; determinizmus (rovnaký vstup = rovnaké id a poradie).
6. Efekty: dva úlovky kapitána → blokáda končí s `cause_end = "bounty:<id>"`, cooldown nastavený, R4 stanicu v cooldowne nevyberie; `war_raider` posunie `next_rule_preview` R1 o 2 dni.
7. Cena: regional event `bounty_peacekeepers` sa neskladá (`max`), iba stanice v dosahu; bez stanice v dosahu žiadny event a záznam „bez stanice“.
8. Migrácia a fail-closed: neznáma `schema_version` → chyba, stav sa neprepíše.
9. i18n: nové kľúče vo všetkých troch balíkoch (existujúci test).

### 10.2 In-game (autor, fork build v `C:\Users\rasti\sb2_engine`, hra pred inštaláciou vypnutá)

1. Načítanie s FU: žiadne `[Error]` s `sb2`; nástenka Peacekeeperov sa otvorí ako predtým, tlačidlo „Frakčné zákazky (0)“ je viditeľné a nič nerozbije.
2. Vanilla minor bounty: dokončiť, log `[SB2_BOUNTY] report accepted van:...`; otvoriť nástenku → vanilla odmena a body ranku prišli ako bez modu.
3. Vanilla major v systéme so známou stanicou (Seed demo / auto stanica v dosahu): po ďalšom ekonomickom dni terminál ukáže „−5 % bounty Peacekeeperov“.
4. Frakčná zákazka: admin vynúti blokádu (terminál, `Force hunger`) → po 2 dňoch ponuka v pane aj v termináli; prijať, quest sa spustí s cieľom v systéme blokády alebo pri ňom.
5. Dokončenie zákazky: odmena vyplatená **raz** (`money`, `peacecredit`), nástenka po otvorení nič nevyplatí ani nezmaže navyše; overuje predpoklad 4.4.
6. Dva úlovky kapitána → blokáda zmizne v ďalšom dni, cena potravín stráca „+30 % blokáda“, panel frakcie ukáže zmenu a pravidlo.
7. Co-op (2 hráči): ten istý vanilla plagát → jeden efekt, obaja dostanú vanilla odmenu; tá istá zákazka → druhý dostane hlášku „už vyriešené“.
8. Výkon: debug overlay počas poll okna bez rozdielu TPS; log bez warningov o čase ticku.
9. Odolnosť: poškodiť `sb2_bounty_state` v mod storage (kópia savu) → error v logu, bounty vypnuté, ekonomika beží, súbor sa neprepíše.

---

## 11. Otvorené otázky pre autora

**Rozhodnutia autora (2026-12-13): prijaté navrhnuté odpovede.**

| # | Otázka | Rozhodnutie |
|---|---|---|
| 1 | Galaxy Event Log | samostatný krátky design `sb2_event_log` pred implementáciou bounty (slúži aj 02, 18, 23) |
| 2 | Peacekeepers vo vplyve | v0.5 neutrálna inštitúcia mimo tabuľky vplyvu; frakcia sa zváži vo v1.0 |
| 3 | Vanilla rank | frakčné zákazky `bountyPoints` nemenia |
| 4 | Peacekeeper stanica ako stanica ekonomiky | áno (bez návrhu agenta, zvolené pri prijatí): `sb2_auto_station` povolí perzistentné svety systémových objektov a automat Peacekeeperov pribudne do merchant hooku; autor to môže zmeniť |
| 5 | `species_affiliation` pre vanilla plagáty | vypnuté (default) |
| 6 | Engine callback `questCompleted/questFailed` | áno, nový riadok vo `docs/engine-fork.md` sekcii 3 pred v2.0 pamäťou cieľov |
| 7 | Viac hráčov na zákazke | prvý rieši, ostatní plná odmena bez efektu |
| 8 | Číslovanie | 25 |
| 9 | Balans | odhady ostávajú, kalibrácia v playteste |

Pôvodné znenie otázok:


1. **Galaxy Event Log**: má vzniknúť samostatný design (modul `sb2_event_log`) pred bounty, alebo začneme bounty záznamami v logu a Event Log ich neskôr prevezme? Odporúčanie: najprv krátky design Event Logu (je to v0.5 jadro aj pre 02, 18, 23).
2. **Peacekeepers vo vplyve**: ostávajú neutrálna inštitúcia mimo tabuľky vplyvu (návrh pre v0.5), alebo majú byť frakcia so sférami okolo svojich staníc (v1.0)?
3. **Vanilla rank**: majú frakčné zákazky pridávať `bountyPoints` (zápis do vanilla property, rýchlejší postup k capstone), alebo ostať čisto mimo vanilla progresu (návrh)?
4. **Peacekeeper stanica ako stanica ekonomiky**: povoliť perzistentné inštancie systémových objektov v `sb2_auto_station` (dnes `ephemeral_instance`) a pridať `peacekeepervendingmachine` do merchant hooku? Potom by bounty mohla hýbať cenou aj priamo na stanici.
5. **`species_affiliation`**: zapnúť väzbu druh cieľa → frakcia aj pre vanilla plagáty, alebo nechať politiku iba na frakčné zákazky (návrh, default vypnuté)?
6. **Engine callback**: pridať do forku `questCompleted/questFailed` pre generic player skripty (nový riadok v `engine-fork.md` sekcii 3)? Odstráni polling, okno pred otvorením nástenky a umožní v2.0 rozlíšiť útek od opustenia.
7. **Viac hráčov na zákazke**: platí „prvý rieši, ostatní plná odmena bez efektu“ (návrh), alebo zdieľaný arc pre celú skupinku (jeden cieľ v svete, ako vanilla pool)?
8. **Číslovanie**: vyriešené, Bounty Integration má číslo 25 (24 ostáva Trading Company).
9. **Balans**: −0.5 sily blokády na úlovok (2 úlovky = koniec), −5 % cena na 5 dní, `war_days` +2 sú odhady; kalibrovať playtestom spolu s cieľom „1 vojna za 10 dní“ z FIS.

## 12. Implementácia v0.5 (stav 2026-12-13)

Vetva `claude/bounty-v05`. Čisté moduly a host sú pokryté testami (`sb2_bounty_test`, `sb2_bounty_host_test`, Lua 5.1/5.3/5.4); klientske Lua a UI časti **neboli spustené v hre** (viď "Overené vs. predpokladané").

### 12.1 Súbory

| Súbor | Úloha |
|---|---|
| `mod/configs/sb2_bounty.config` | všetky čísla a zoznamy (watch, exclude, vanilla_effects, price, contracts) |
| `mod/scripts/sb2_bounty_config.lua` | validácia a načítanie configu, chyba pomenuje pole |
| `mod/scripts/sb2_bounty_report.lua` | čisté: vanilla události → reporty, kontrola reportu na serveri, outbox hráča, retry, `report_id` |
| `mod/scripts/sb2_bounty_state.lua` | stav `sb2_bounty_state` (schema 1): offers, pending, resolved ring, price_active, wars, recent; dedupe; fail-closed validácia |
| `mod/scripts/sb2_bounty_contracts.lua` | kedy sa zakázky ponúkajú a expirujú (blockade_captain, war_raider) |
| `mod/scripts/sb2_bounty_effects.lua` | denný krok: pending → cenové udalosti + `external` pre FIS |
| `mod/scripts/sb2_bounty_host.lua` | stavový wrapper na universe hoste (init, handleReport, offersReply, beforeFaction/afterFaction, save) |
| `mod/scripts/sb2_bounty_client.lua` | klientska knižnica: scan `newBountyEvents` (iba čítanie), outbox, odoslanie |
| `mod/scripts/sb2_bounty_watch.lua` | generic script hráča (poll, odoslanie, vypnutie po opakovaných chybách) |
| `mod/interface/scripted/bountyboard/bountyboardgui.config.patch` + `sb2_bounty_board/sb2_bounty_board_ext.lua` | tlačidlo "Frakčné zákazky (N)" na vanilla nástenke, skorý scan pred vanilla init |
| `mod/interface/scripted/sb2_bounty_contracts/*` | pane so zoznamom ponúk, prijatie = stavba arcu `BountyGeneratorom` |
| `mod/quests/sb2/sb2_bounty_report.*` | posledný quest arcu: výplata a report |
| `mod/player.config.patch` | `genericScriptContexts/sb2_bounty` |
| `sb2_event_types.config`, `lang/*.config` | 8 typov `bounty.*`, bloková značka `// bounty`, texty en/sk/cs |
| Upravené: `sb2_faction_rules.lua` (`applyExternal`, cooldown blokády), `sb2_economy_day.lua` (`ctx.bounty` before/after FIS), `sb2_host_protocol.lua` (2 správy), `sb2_universe_host.lua` (zapojenie, malé aditívne zmeny) |

### 12.2 Odchýlky od návrhu

1. Watcher posiela reporty **priamo** na `sb2.universe.bountyReport` (nie cez `sb2.host.bountyReport` proxy v `sb2_economy_host.lua`), aby sa nezasahovalo do bossových súborov. Retry a outbox sú na klientovi.
2. Žiadne mirror kľúče `b/<offer_id>`; ponuky idú správou `sb2.universe.bountyOffers`.
3. `stale_report_days` sa nekontroluje (klient nepozná ekonomický deň); ochrana je dedupe `report_id:status` a ring `resolved`.
4. `effect_radius: 0` = použi `neighbour_distance` z FIS (namiesto null); `end_steps: []` = ľubovoľný koniec.
5. Dodatočné stropy: `pending_max`, `price_active_max`, `recent_max`, `hook_events_max`, `max_per_event`.
6. `heat_delta` sa ignoruje (Regional Heat 07 ešte neexistuje).
7. Bounty beží iba na universe hoste (S-B hráčsky host ho nemá; reporty ostávajú v outboxe hráča).
8. Záložka "Frakcie" v termináli nezobrazuje zoznam zákaziek (terminál rieši iný agent); zoznam je na nástenke.
9. Správa pre "už vyriešené" ide ako radio správa hráča po odpovedi `already_resolved`.
10. FIS dostal malé rozšírenie `applyExternal` (idempotentné cez `external_applied`); FIS zostáva jediný, kto mení `faction_state`.

### 12.3 Overené vs. predpokladané

Overené testami: validácia configu, zostavenie reportov z fixtúr vanilla dát, dedupe (co-op: prvý capture rozhodne, ostatní dostanú `already_resolved` a plnú odmenu bez 2. efektu), ponuky po 2 dňoch blokády, dve zajatia ukončia blokádu + 5 dní pokoj (R2 nezačne novú), skrátenie vojny, cenová udalosť -5 %/5 dní (maximálna zľava, najneskôr expirujúca), idempotencia efektov, fail-closed pri poškodenom stave, reštart a perzistencia, zhoda i18n placeholderov, 0 chýb `check_engine_compat`, `test_no_global_G`, `gen_merchant_patches --check`.

Predpokladané (nie overené v hre):
- arc s ďalším questom po capture neprodukuje `newBountyEvents` (vanilla zapisuje iba z posledného questu arcu); od toho závisí, že výplatu robí náš quest
- `player.interact("ScriptPane", ...)` z pane nástenky (FU ho používa z questu), `widget.setText` na tlačidle, `root.npcPortrait`, `generateGang`, `BountyGenerator` polia (`stepCount`, `systemCount`, `preBountyQuest`, `rewards`, `targetPortrait`) podľa čítania vanilla kódu
- `player.radioMessage` v generic skripte
- skorý scan v `init` nástenky predbehne spotrebovanie `newBountyEvents` vanilla coroutine
- engine callback `questCompleted/questFailed` nie je v engine; až bude (engine-fork), nahradí polling

### 12.4 Test plan v hre (iba fork build)

1. Spusti hru bez zmeny save; v logu `[SB2_BOUNTY] running` (host) a `watcher running` (hráč). Chýbajúci vanilla asset = jasná chyba, nástenka funguje.
2. Zober a dokonči vanilla bounty (menší aj major). Do ~10 s log `report van:... (Captured) queued`, po ďalšom ekonomickom dni `bounty.captured` v logu udalostí (F12) a dôvod "bounty Peacekeeperov" -5 % na stanici v okolí; po 5 dňoch zmizne.
3. Zlyhaná/opustená bounty: report `Failed`, žiadny efekt.
4. Vyvolaj blokádu (admin Seed demo / FU frakcie), počkaj 2 dni: na nástenke tlačidlo "Frakčné zákazky (1)", v logu `bounty.offer_posted`.
5. Prijmi zákazku, dokonči arc: výplata peňazí a peace creditov raz, `bounty.contract_resolved`; po 2. zajatí `bounty.blockade_broken` a 5 dní bez novej blokády na tej stanici. `bountyPoints` sa nezmenia.
6. Co-op: druhý hráč prijme tú istú zákazku a dokončí ju po prvom: plná odmena, radio správa "už vyriešené", žiadny druhý efekt.
7. Vojnový nájazdník: vojna sa skráti o `war_days`.
8. Reštart hry: ponuky a stav pretrvajú; poškodený `sb2_bounty_state` = hlásenie P0 a bounty vypnuté, hra beží.
9. Obe `newBountyEvents` prítomné pri otvorení nástenky pred vypršaním poll intervalu: nič sa nestratí (skorý scan).

## Status

- **Verzia**: v1 draft
- **Dátum**: 2026-12-13
- **Fáza**: Design (v0.5 rozsah, náčrt v1.0 a v2.0+), bez kódu
- **Cieľová release**: v0.5 (po Galaxy Event Log a ideálne po Regional Heat 07)
- **Závislosti**: FIS (blokády, vojny), DPS hook-inbox a dôvody cien, universe host a mirror (F2, F4), mod storage
- **Súvisiace docs**: `docs/roadmap.md`, `docs/influence-system.md`, `docs/economy-system.md`, `docs/coop-mirror.md`, `docs/merchant-hook.md`, `docs/auto-stations.md`, `docs/engine-fork.md`, `docs/planned-features-analysis.md` (02, 07, 14, 19, 23)
