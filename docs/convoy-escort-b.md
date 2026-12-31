# Eskorta B: „Pripojiť sa“ – osobný boj o konvoj a flotilu (`sb2_encounter`) – Design Document

Rozšírenie `docs/convoy-escort.md` o fázu B v plnom rozsahu: cesta **„Pripojiť sa“**, ktorá z udalosti konvoja alebo flotily (riziko, prepad, kontakt) urobí skutočný 2D boj, ktorý hráč (a skupinka) odohrá osobne. Galaxia výsledok inak počíta so šancou a pomenovanými dôvodmi (fáza A, `sb2_convoy_risk`; rozkazy flotily, `docs/player-power.md` 10). „Pripojiť sa“ je jediná cesta, ako tento hod nahradiť vlastným bojom.

Tento doc **nahrádza** sekcie 4 (stretnutie), 8.1 bloky `encounter`/`raiders` a 8.3 správy `escortJoin`/`escortStart`/`escortProgress`/`escortResult` z `docs/convoy-escort.md` spoločným jadrom pre tri druhy udalostí. Zákazka (5), UI karty (6), reputácia (5.5), denník (7) a výplata (5.4) ostávajú, kde sú; tu sa iba napájajú na jadro. Pre `docs/player-power.md` 11 („Pripojiť sa“ pri stretnutí flotily) tento doc definuje boj samotný; pravidlá rozkazov a šancí ostávajú tam.

Inšpirácia: X4 (SOS volanie z konvoja v sektore, na ktoré môžeš a nemusíš odpovedať), EVE (eskalácia v systéme, kam treba priletieť; kto príde neskoro, nedostane odmenu), Starbound vanilla (bounty loď ako objekt v navigácii, warp do instancie, mech v nulovej gravitácii).

Súvisiace: `docs/convoy-escort.md` (riziko, straty, zákazka, výplata), `docs/player-power.md` (rozkazy, stretnutia `engagement`, sila `S`, spojenci z flotily), `docs/raids.md` (director, vlny, nájazdníci `sb2_raider_*`, integrita, co-op škálovanie, P6), `docs/gang-networks.md` (sila, radoví, poručíci, fáma), `docs/bosses.md` (`sb2_commander`, encounter stagehand, `entityDeath` F12), `docs/station-gossip.md` (súhrn pri príchode, rádio), `docs/delivery-contracts.md` (outbox výplaty), `docs/faction-reputation.md` (zdroje, podiel skupiny), `docs/event-log.md`, `docs/coop-mirror.md` (F4), `docs/engine-fork.md`.

## Out of scope tohto dokumentu

- **Vesmírny súboj lode proti lodi s modulmi** (Tactical Space Combat, v1.0 jadro, vision.md pilier 3). Tu je boj „pechota + mech v nulovej gravitácii“ v instancii, postavený z vanilla blokov. Combat ho neskôr nahradí iba v obsahu instancie: `spec`, token, výsledok a spätná väzba ostanú (sekcia 9).
- **Prepad konvoja hráčom** (06, 14). Hráč tu konvoj bráni.
- **RTS.** Hráč nevelí lodiam počas boja. Spojenci z flotily sú NPC s vanilla správaním `friendlyguard`.
- **Boj na lodi hráča alebo na skutočnom asteroide/planéte.** Loď hráča (BYOS, FU) ani perzistentné svety sa nikdy nestanú bojiskom (2.3).
- **Nájazdy na kolónie** (`docs/raids.md`) majú vlastný živý režim na svete holdingu; zdieľajú iba `sb2_wave_core`.
- **Poistenie** (10) a čiastočná strata s poistkou. Čiastočný náklad je tu iba otvorená otázka pre B2 (otázka 9).

---

## 1. Ciele

| Cieľ | Princíp |
|---|---|
| Jedno jadro „stretnutia“ pre eskortnú zákazku, SOS konvoja a stretnutie flotily; nový druh udalosti = nový riadok configu, nie nový systém | Data-driven, modovateľnosť |
| Hráč vopred vidí, čo sa stane bez neho (šanca s dôvodmi) a čo s ním (boj rozhodne, výhra/prehra s presnými následkami) | Transparent depth |
| Sila nepriateľov a spojencov v boji vychádza z **tých istých čísel** ako zobrazená šanca (riziko konvoja, `S_threat`, `S_fleet`) | čitateľnosť: „74 %“ a pocit z boja sedia |
| Príchod je diegetický: SOS/kontakt sa objaví ako objekt v navigácii systému, hráč priletí vlastnou loďou a beamne sa alebo vysadí mech; terminál/pult je záloha | FU-native, vanilla flow (bounty loď) |
| Výsledok osobného boja nahradí hod a vráti sa cez existujúce cesty (konvoj, zákazka, rozkaz, reputácia, gang, denník, rádio) | Emergent storytelling, reuse |
| SP: celý boj je vyhrateľný jedným hráčom bez mechu; co-op 2–8 sa pripája do tej istej instancie, nepriatelia sa škálujú | SP-first, co-op compatible |
| Boj nemôže poškodiť save: nepersistentná instancia, chránený dungeon, žiadne straty itemov, výsledok raz a idempotentne | No silent failures |
| Host nerobí nič per frame; director beží iba v instancii s hráčmi | Performance < 1 ms |

---

## 2. Výskum: čo hra už vie (grep 2026-12-31, `C:\Users\rasti\sb_vanilla_unpacked`, `C:\Users\rasti\fu_unpacked`)

### 2.1 Vanilla a FU

| Čo | Kde | Záver pre tento doc |
|---|---|---|
| **Klientské `celestial.systemSpawnObject(typ, pozícia, uuid, parametre)`**: bounty quest spawne do aktuálneho systému loď `bountyship` so známym uuid, čaká na `celestial.objectPosition(uuid)`, zistí cieľový svet `celestial.objectWarpActionWorld(uuid)`; `placestation.lua` takto nasadí hráčsku stanicu s parametrami | `quests/bounty/stages.lua:398–407`, `quests/bounty/bountyassignment.lua:156`, `interface/placestation/placestation.lua:302` | **Kontakt v navigácii je možný bez enginu**, ak je v systéme hráč (fáza B1). F25 (spawn z universe bez hráča) ostáva iba pre konvoje viditeľné vopred (fáza C z `convoy-escort.md`) |
| Dočasné objekty systému: `pirateship`, `bountyship` (`moving`, `speed 15`, `lifeTime [1500, 2100]` s, `warpAction: InstanceWorld:<meno>`, `parameters.icon/displayName/description`), `anomaly` → `spaceencounter` | `system_objects.config:255–431` | nový typ `sb2_contact_*` = JSON patch `add`; ikona a meno („SOS: apexský konvoj“) cez parametre pri spawne |
| Instance worldy vo vesmíre: `spaceencounter`, `bountyshipencounter`, `pirateship` (`FloatingDungeon`, `beamUpRule: Anywhere`, `disableDeathDrops: true`, `tempWorldDeleteTime: 600000` = zmazanie 10 min po vyprázdnení) | `instance_worlds.config:893–1015` | nepersistentná instancia je vanilla vzor, zmizne sama |
| Svet stretnutia: `gravity 0`, `airless`, `worldSize [1200, 200]`, `threatLevel 3`, `environmentStatusEffects [biomeairless, dontstarve]`; dungeon lode má v metadátach `gravity 80`, `breathable true`, `protected true` | `dungeon_worlds.config:296–358`, `dungeons/space/pirateship/pirateship.dungeon` | **vnútri lode gravitácia a vzduch, vonku vákuum bez gravitácie**: prirodzené dve fronty (paluba a priestor) bez novej fyziky; `protected` = hráč ani NPC nerozbijú dlaždice |
| Mech: `player.warp(svet, "deploy", true)` (bounty misie, `warpType: deploy`), teleportér lode má voľbu „Deploy Mech“ pre obiehaný objekt, `player.canDeploy()` | `quests/bounty/stages.lua:567–572`, `interface/warping/shipteleporter.config`, `scripts/deployment/playermechdeployment.lua` | hráč s odomknutým mechom môže priletieť ako mech a bojovať vonku; bez mechu sa beamne na palubu |
| Vesmírne monštrá a drony: `heavydrone`, `omnicannon`, `spinemine`, `masteroid*`, … ; skupiny monštier v hazard častiach dungeonov | `monsters/space/*`, `dungeons/space/hazards/monstergroups/*.json` | „stíhačky a drony“ útočníkov = vanilla vesmírne monštrá (bez nového AI) |
| Spec do instancie: quest na klientovi spawne v instancii stagehand `bountymanager` s `tryUniqueId` a konfiguráciou (`questArc`), ostatní ho nájdu `world.findUniqueEntity` | `quests/bounty/bounty.lua:294–329` | **spec do directora bez F26**: prvý prichádzajúci hráč spawne director s konfiguráciou, ktorú mu potvrdil host (5.3) |
| Vlny cez stagehand (`glitchmissionmanager`: spawn na kotvách, `beamin`, rádio, `playAltMusic`) | `stagehands/mission/glitchmissionmanager.lua` | rovnaký vzor ako `docs/raids.md` 7.1 |
| FU: veľké lode ako objekty systému (`letheiafleet`, `apexweaponsplatform` „Skath Dreadnought“, vesmírne stanice FU) s vlastnými instanciami; žiadny systém konvojov, eskort ani boja lodí s modulmi | `fu_unpacked/system_objects.config.patch`, `systemworld.config.patch` | nič neduplikujeme; FU instancie nemeníme ani nepoužívame ako bojisko (majú vlastný obsah a NPC) |
| FU mech: FU rozširuje vanilla mech (diely, palivo mechov) | `fu_unpacked` (mech palivo je aj v `mod_fu_cs`) | mech hráča je FU/vanilla vec; boj ho iba pustí dnu, nič nemení |

### 2.2 Náš mod

| Súčasť | Čo dáva | Stav |
|---|---|---|
| `sb2_convoy_risk` (`compute`, `assess`, `mainSource`, `roll`, `evaluate`) | riziko s riadkami dôvodov, deterministický hod podľa `convoy_id` | kód (fáza A) |
| `sb2_escort.config` | `enabled`, `risk`, `losses` (bloky `encounter`, `raiders`, `limits` z návrhu chýbajú, „prídu s B“) | kód; bloky boja pôjdu do nového `sb2_encounter.config` (8.1) |
| `sb2_trade_flow` (`setEscort` podľa `convoy-escort.md` 3.5) | stav eskorty na konvoji, jediný zapisovateľ konvoja | návrh B |
| Nástenka zmlúv, outbox výplaty, reputácia, gangy, rozkazy flotily | ciele spätnej väzby | kód / návrh (viď súvisiace) |
| F12 `entityDeath` + `universe.sendOwnUniverseMessage` | world → universe správy | kód |
| `sb2_boss_encounter` | stagehand súboja s 1 Hz sledovaním a reportom | kód (summony) |

### 2.3 Kde sa bojuje: zamietnuté možnosti

| Možnosť | Prečo nie |
|---|---|
| Loď hráča (raideri sa beamnu na palubu) | BYOS a FU lode sú stavba hráča; poškodenie, smrť posádky, objekty v kontajneroch; co-op hráči by museli byť na cudzej lodi. Griefing a riziko savu |
| Skutočné asteroidové pole / planéta pri trase | perzistentný svet: mŕtvoly, krátery, stagehandy ostanú; zdieľaný s inými aktivitami; dlaždice nechránené |
| Svet ekonomickej stanice | zamietnuté už v `convoy-escort.md` 4.1 B (obchodníci, griefing) |
| FU/vanilla instancia (`pirateship`, `letheiafleet`) | vlastný obsah a NPC by sa bili s directorom, FU update by nám zmenil bojisko |
| **Vlastná nepersistentná instancia zo šablóny** | izolovaná, chránená, zmizne sama, rovnaké uuid = co-op v jednej instancii | **zvolené** |

---

## 3. Kedy sa „Pripojiť sa“ ponúkne

### 3.1 Tri druhy udalosti (`kind`)

| `kind` | Udalosť | Kto ju vytvorí | Čo sa stane bez hráča | Verzia |
|---|---|---|---|---|
| `escort` | prijatá eskortná zákazka (`convoy-escort.md` 5.3) | contract host pri `escortAccept` | konvoj sa vyhodnotí hodom fázy A, prijímateľ dostane `escort_no_show` | B0 |
| `distress` (SOS) | NPC konvoj, ktorého hod už **padol pod riziko** deň pred príchodom (3.2) | trade flow v dennom kroku `arrive_day − 1` | konvoj je v deň príchodu stratený (presne ako vo fáze A) | B1 |
| `fleet` | stretnutie rozkazu flotily s kontaktom (`player-power.md` 10.3) | `sb2_fleet_orders` v dennom kroku D | rozhodne podmienený hod v kroku D+1 | B2 |

Jedna udalosť = jeden záznam stretnutia (`encounter`) a jedna instancia. Konvoj má najviac jedno stretnutie: ak má prijatú eskortu a padne mu SOS, stretnutie sa iba prepne na `escort` s príznakom `distress = true` (štart s nižšou integritou, 4.4) a prijímateľ dostane prednostné rádio.

### 3.2 SOS: hod deň vopred (rozhodnutie návrhu, otázka 2)

Fáza A hádže v deň príchodu `roll(world_seed, convoy_id) < p_loss`. Hod je deterministický, takže ho host vie vyhodnotiť skôr bez zmeny rozdelenia:

1. Denný krok `arrive_day − 1`: pre konvoje s `risk.p > 0` bez stretnutia `won`/`running` sa spočíta `p_now = min(zmrazené, prepočítané)` a `roll`. Ak `roll < p_now` a denný strop SOS (`max_distress_per_day` = `losses.max_losses_per_day`, 2) nie je plný (poradie podľa `convoy_id`), vznikne stretnutie `distress`.
2. V deň príchodu rozhoduje **ako doteraz** `evaluate` (autoritatívny výsledok). Riziko môže medzitým iba klesnúť (`min`), takže SOS sa môže skončiť aj bez boja: „útočníci sa stiahli: vojna Apex–Floran skončila“ (konvoj dorazí, stretnutie `expired` s dôvodom).
3. Konvoj s `arrive_day − depart_day < 1` SOS nedostane (niet okna) a vyhodnotí sa ako vo fáze A.
4. Ak trasu kryje rozkaz flotily Eskorta (`player-power.md` 10.1), SOS sa nevytvára: o konvoji rozhoduje deň rozkazu a jeho prípadné stretnutie `fleet`.

**Prečo:** SOS je čestná správa o prebiehajúcom útoku („bez pomoci konvoj padne“), nie nová kocka. Percentá v UI ostávajú presne tie z fázy A; mení sa iba to, že hráč dostane okno na zásah.

### 3.3 Okno

| Hodnota | Definícia | Default |
|---|---|---|
| `due_clock` | hodiny hosta (odohraný čas) najbližšieho denného kroku, v ktorom sa udalosť vyhodnotí (`arrive_day` konvoja, D+1 rozkazu) | – |
| `join_close_clock` | `due_clock − (max_duration_seconds + rejoin_grace_seconds + safety_seconds)` | 480 + 180 + 30 = **690 s** pred krokom |
| `hard_end_clock` | `due_clock − safety_seconds`; director ukončí boj najneskôr vtedy | 30 s pred krokom |

Validácia configu vynúti `join_close ≥ max_duration + rejoin_grace + safety`, takže výsledok boja **vždy** dorazí pred denným krokom. Hodnota 690 s nahrádza `min_time_left_seconds` 600 z `convoy-escort.md` 4.2 (otázka 12).

- `escort`: okno od prijatia do `join_close_clock` dňa príchodu (môže to byť viac dní).
- `distress`, `fleet`: okno je zvyšok jedného ekonomického dňa, t. j. ~30 min − 11,5 min ≈ **18 min na rozhodnutie a prílet**.
- Admin „Ďalší deň“ počas boja: host použije posledný progress ako `abandoned` (5.6), log info.

### 3.4 Výzva hráčovi (rádio, Deník, terminál, navigácia)

| Kanál | Obsah | Kto ho dostane |
|---|---|---|
| **Rádio** (`player.radioMessage`, portrét kapitána konvoja/lode) | „SOS! Apexský konvoj (ruda) prepadnutý pri Kepler, Steel Snakes. Bez pomoci padne. Okno 18 min. Signál v navigácii systému Kepler.“ | hráči, ktorých loď je do `notify_distance` (4) od systému stretnutia, prijímateľ eskorty a pri `fleet` všetci členovia firmy; strop 1 správa / 60 s na hráča (zlučovanie ako `player-power.md` 12.5) |
| **Deník** | `encounter.distress` (s = 2) s príčinou = hlavný zdroj rizika; `fleet.engagement` (existuje) s `joinable` | všetci (bežný filter denníka) |
| **Terminál `sb2_market`** (záložky Konvoje a Zakázky) a **pult** (Hlásenia) | karta stretnutia (3.5) s tlačidlom **Pripojiť sa** a odpočtom | všetci; tlačidlo aktívne podľa 4.1 |
| **Navigácia** | objekt systému `sb2_contact_*` s menom a popisom (4.2) | ktokoľvek s loďou v systéme stretnutia (B1+) |
| Súhrn pri príchode na stanicu | `convoy.rescued` / `convoy.lost` sa dostanú do súhrnu `station-gossip.md` 6 bez ďalšej práce | – |

Klient rozhoduje o rádiu sám zo zrkadla `en/<id>` (8.4) a vlastnej polohy lode (trust-based, žiadna per-hráč logika na hoste). Vanilla rádio nemá tlačidlá; tlačidlo je na karte a v navigácii. Klikateľná akcia priamo v rádiu je voliteľný engine riadok F51.

### 3.5 Karta stretnutia (terminál, pult)

```
SOS  Apexský konvoj Kepler → Fenrir Hub · ruda ×340                 okno 17:42
Útok: Steel Snakes (piráti, sila 93 %) · vojna Apex–Floran pri cieli
Bez pomoci: konvoj PADNE · ruda na Fenrir +14 % na 3 dni
S vami: rozhodne boj · 3 vlny po ~5 nájazdníkoch (+50 % na každého ďalšieho hráča) · integrita nákladu 70 %
Ak ubránite: konvoj dorazí, ruda −14 % · Apexovia +20 · odmena 360 px · Steel Snakes −1 radový
Kde: systém Kepler (signál v navigácii) · beam na palubu alebo mech
[Pripojiť sa]  (ste v systéme Ares: leťte do Kepler)
```

Pri `fleet` karta preberá text z `player-power.md` 11.3 („Bez vás: víťazstvo 58 %. Ak sa pripojíte, rozhodne boj: výhra bez strát, prehra = Lyra ťažko poškodená“). Nesplnená podmienka má vždy dôvod na tlačidle (sekcia 4.1).

---

## 4. Ako sa hráč dostane do boja

### 4.1 Kto a odkiaľ

| `kind` | Podmienka tlačidla / check-inu | Dôvod pri nesplnení (`encounter.error.*`) |
|---|---|---|
| `escort` | loď hráča v systéme zdroja alebo cieľa trasy, alebo hráč na stanici v tom systéme | `wrong_system` |
| `distress` | loď hráča v systéme stretnutia (4.3), alebo hráč na stanici v ňom | `wrong_system` |
| `fleet` | ako `player-power.md` 11.1: do `join_max_distance` od systému stretnutia, alebo pult na stanici firmy v tom istom kvadrante („Vega vás vyzdvihne“); nečlen firmy nie | `too_far`, `not_member` |
| všetky | `clock < join_close_clock`, stretnutie nie je `resolved`, modul zapnutý, instance world existuje | `too_late`, `finished`, `disabled` |

Pripojiť sa môže ktokoľvek zo skupinky (pri `fleet` člen firmy); prijatie zákazky nie je podmienkou vstupu (co-op, `convoy-escort.md` 5.3).

### 4.2 Dve cesty, jedna instancia

| Cesta | Ako | Fáza |
|---|---|---|
| **A. Kontakt v navigácii (primárna)** | keď je loď hráča v systéme stretnutia, player skript (`sb2_encounter_client`) idempotentne zavolá `celestial.systemSpawnObject("sb2_contact_<template>", nil, uuid, { displayName, description, icon })`, iba ak `celestial.objectPosition(uuid) == nil` (vzor bounty). Hráč na objekt priletí v navigácii (pohyb v systéme, sekundy) a teleportérom zvolí **Beam** (paluba) alebo **Deploy Mech** (priestor) | B1 |
| **B. Priamy skok (záloha)** | tlačidlo Pripojiť sa na karte: `encounterJoin` → host vráti `warp = "InstanceWorld:<instance>:<uuid>:<level>"`, klient `player.warp(warp, "beam")` (s mechom voľba „mech“ → `player.warp(warp, "deploy", true)`) | B0 (dok), B1+ |

- `uuid` = 32 hex znakov z `sb2_prng.hash(world_seed, "encounter", encounter_id)`; host ho drží v zázname a posiela v zrkadle, takže obe cesty a všetci hráči vedú do **tej istej** instancie.
- `level` = `spaceThreatLevel` systému stretnutia (klient `celestial.planetParameters(system)`), aby sa zhodoval s levelom, ktorý engine použije pre objekt systému bez vlastného `threatLevel`; prvý check-in ho zapíše do záznamu (prvý vyhráva), ďalší priamy skok použije uložený. Chýba → `default_level` 3. (Predpoklad S1b.)
- Objekt systému má `lifeTime` z configu typu (`[1800, 1800]`, okno dňa); po výsledku ostane do konca životnosti, vstup potom nájde prázdnu scénu a rádio „Konvoj už odletel“ (bez F49 ho Lua nevie odstrániť).
- Hráč, ktorý nie je v systéme: karta povie „leťte do Kepler“; FTL je vanilla (palivo, čas), nič neskracujeme.

### 4.3 Kde v galaxii sa stretnutie odohrá

| `kind` | Systém |
|---|---|
| `escort` | systém zdroja alebo cieľa (výber hráča, ako doteraz) |
| `distress` | podľa `mainSource(risk).at`: `source` → systém zdroja; `dest`, `near`, bez `at` (blokáda) → systém cieľa |
| `fleet` | systém stretnutia z `player-power.md` 10.3 (koniec trasy s hlavným zdrojom, cieľ hliadky/stráže) |

### 4.4 Check-in v instancii (spec a token)

1. Hráč dorazí do instancie `sb2_enc_*`. Player skript rozpozná `player.worldId()` = `InstanceWorld:sb2_enc_<t>:<uuid>:…` a pošle hostovi `encounterCheckin { uuid }`.
2. Host overí podmienky 4.1 (pri ceste A je hráč v systéme už tým, že tam priletel; host to berie z požiadavky, trust-based) a vráti `{ ok, spec, token }` alebo `{ ok = false, reason }`.
3. Ak director (`sb2_enc_director_<encounter_id>`) ešte neexistuje, klient ho spawne `world.spawnStagehand(pos, "sb2_encounter_director", { tryUniqueId, spec, token })` (vzor `bountymanager`); inak mu pošle `sb2.enc.join { uuid_hráča, meno }`. Duplicitu unique id rieši engine (F16 už nezhodí sektor).
4. Pri odmietnutí sa nič nespawne; rádio povie dôvod („Boj sa skončil: konvoj ubránený hráčom Miro“). Ručný warp bez platnej udalosti = prázdna scéna.

Token je náhodné id vydané hostom pri prvom check-ine; každá správa directora ho nesie a host zahodí správu s neplatným tokenom. F26 (parametre pri warpe) by check-in skrátil, ale nie je potrebný.

### 4.5 Šablóny instancií

Každá šablóna je samostatný instance world (JSON patch `add` do `instance_worlds.config`) s vlastným `dungeon_worlds.config` záznamom, lebo dungeon sveta je pevný (`primaryDungeon`).

| Instance / dungeon | Pre | Svet | Obsah | Fáza |
|---|---|---|---|---|
| `sb2_enc_dock` / `sb2_convoy_dock` | `escort` (a záloha pre všetko) | ako `outpost`: gravitácia, vzduch, 120 × 60 dlaždíc | asteroidový dok s nákladnou loďou (návrh `convoy-escort.md` 4.3) | B0 |
| `sb2_enc_convoy` / `sb2_convoy_ambush` | `distress`, `escort` od B1 | ako `spaceencounter`: `gravity 0`, `airless`, 1200 × 200, `tempWorldDeleteTime 600000`, `beamUpRule AnywhereWithWarning`, `disableDeathDrops true`, `spawningEnabled false` | nákladná loď konvoja v strede (dungeon `gravity 80`, `breathable`, `protected`), 2–3 moduly nákladu vnútri, 2 obranné turrety na trupe, plávajúce trosky a asteroidy; vľavo/vpravo kotvy prepadovej lode (abordážne mosty) | B1 |
| `sb2_enc_fleet` / `sb2_fleet_line` | `fleet` | ako `sb2_enc_convoy` | loď firmy (paluba s mostom), nepriateľská loď na druhej strane, voliteľný cieľ „abordáž“ (6.4) | B2 |
| `sb2_enc_station` | `fleet` Stráž/Blokáda | gravitácia | obranný sektor stanice (vlastný dok, nie svet stanice) | B2+ (`player-power.md` 11.4) |

Dungeony sú z vanilla dlaždíc a objektov (Tiled), bez nových spritov okrem nákladných modulov a turretu (vanilla štýl). Rasové varianty lodí (apex, avian, floran…) sú časti dungeonu so `chance` a vyberajú sa seedom instancie; v B1 jedna generická varianta.

---

## 5. Čo obsahuje boj

### 5.1 Obtiažnosť z čísel šancí

Jedno číslo `d ∈ [0, 1]` pre všetky druhy, odvodené z toho, čo karta ukazuje:

| `kind` | `d` | Poznámka |
|---|---|---|
| `escort`, `distress` | `p_raid / max_risk` (riziko konvoja, max 0,5) | zachová prijaté vzorce `convoy-escort.md` 4.4: `2 + ceil(4p)` vĺn a `3 + round(6p)` jednotiek |
| `fleet` | `1 − p_win` (`player-power.md` 10.2) | horšia šanca flotily = ťažší boj |

```
waves_total  = 2 + ceil(2 × d)                         -- 2..4
             - 1 pri distress (prvú vlnu už odrazila posádka), min 2
budget(wave) = (3 + round(3 × d)) × kind_mult × (1 + coop_scale × (hráči_pri_štarte_vlny − 1))
               kind_mult: escort 1,0 · distress 1,0 · fleet 1,25          coop_scale 0,5
start_integrity = 100 (escort, fleet) · 70 (distress: útok už beží)
allies       = escort/distress: 2 posádka konvoja + 1 ak trasu kryje rozkaz Hliadka v systéme
               fleet: min(4, round(S_fleet / ally_s_per_npc (2,5)))
commander    = posledná vlna, ak hlavný zdroj spĺňa prah (5.3)
```

**Príklad (eskorta z `convoy-escort.md`, riziko 34 %):** `d = 0,68` → 4 vlny × 5 jednotiek, 2 hráči → 7–8 na vlnu. **SOS toho istého konvoja:** 3 vlny, štart integrity 70 %. **Flotila (mockup 74/17/9, `p_win 0,584`):** `d = 0,416` → 3 vlny × (4 × 1,25 = 5); spojenci `round(10,60 / 2,5) = 4`.

### 5.2 Zloženie nepriateľov podľa hlavného zdroja (`mainSource`)

| Zdroj | Paluba (abordážnici, NPC) | Priestor (drony, monštrá) | Podiel dronov |
|---|---|---|---|
| `gang` | `gangmember` s klobúkom a farbou gangu (`gang-networks.md` 4.3) | vanilla `heavydrone`, `spinemine` | 0,4 |
| `war` | `sb2_raider_<frakcia>_<rola>` nepriateľskej frakcie (`raids.md` 6.4) | `heavydrone`, `omnicannon` | 0,3 |
| `blockade` | `sb2_raider_<frakcia>_<rola>` blokujúcej frakcie | `omnicannon` | 0,3 |
| `co_war` / `station_defense` (`fleet`) | raideri frakcie | `heavydrone`, `omnicannon` | 0,3 |
| chýba NPC typ | fallback `bandit` (warn raz) | fallback `heavydrone` | – |

- Šablóna `sb2_enc_dock` (B0) nemá priestor: celý rozpočet sú abordážnici.
- Všetci nepriatelia: `world.threatLevel()` instancie (FU pásmo systému), zbrane bez poškodenia dlaždíc (dungeon je aj tak `protected`), `dropPools` prázdne (`sb2_enc_nodrop`).
- Drony útočia na trup a hráčov vonku; abordážnici sa beamnu (`beamin`) na abordážne kotvy vnútri lode a idú k nákladu (vanilla hostile NPC + `sb2_raid_advance`, `raids.md` 6.4 P2).
- Rozpočet a zloženie sú **odhad s rozsahom** na karte („3 vlny po ~5“), presné číslo určí co-op pri štarte vlny (vzor `raids.md` 9).

### 5.3 Velitelia a poručíci (B2)

| Hlavný zdroj | Kedy príde v poslednej vlne | Kto | Porážka |
|---|---|---|---|
| `gang` so silou ≥ 0,7 | vždy; ak je poručík gangu s čerstvým `lt_loc` v systéme stretnutia, príde **on** (`sb2_prng` podľa slotu) | poručík (vzhľad zo seedu ako bounty arc) alebo radový veliteľ | poručík: `caught` cez `sb2_gang_rules` external (2 fakty do spisu, ako zákazka `gang_lieutenant`) |
| `war` / `co_war` s agresiou frakcie ≥ 4, `fleet` so `S_threat ≥ 8` | vždy | `sb2_commander` frakcie (`bosses.md` 3.2.1), ústup pri 15 % HP | veliteľ ustúpi alebo padne: posledná vlna končí, zvyšok `beamout`; drop malého vanilla poolu `sb2_enc_commander` (jediný loot boja) |

Veliteľ zvyšuje rozpočet poslednej vlny o 2 jednotky (karta to hovorí: „+ veliteľ“). Smrť veliteľa sleduje director (vzor `sb2_boss_encounter` 3.3); záznam `boss.defeated` z F12 sa pre entity s prefixom `sb2_enc_` preskočí (rovnaký dedupe ako summony), lebo výsledok hlási director.

### 5.4 Priebeh (stagehand `sb2_encounter_director`, jadro `sb2_wave_core`)

1. **Štart:** po check-ine prvého hráča `encounterStart` hostovi (stav `running`), brífing `briefing_seconds` (30; pri `distress` 10 s, útok už beží), rádio kapitána z i18n kľúča a parametrov.
2. **Vlny:** spawn 1 jednotka / 0,5 s na kotvách (`sb2_enc_board_*` vnútri, `sb2_enc_space_*` vonku), `alive_cap` 12 (+2 na hráča, max 20), `drone_cap` 6; ďalšia vlna pri živých < 30 % alebo po 90 s.
3. **Integrita** (abstraktných 100, nie HP objektu), každú sekundu:
   `−(abordážnici do cargo_radius 10 × 1,0 + drony do hull_radius 20 × 0,5)`. Turrety na trupe (damageTeam `assistant`, vzor `standingturret`) strieľajú drony, takže hráč bez mechu na palube je v SP vyhrateľný (otázka 5).
4. **Výhra:** všetky vlny (aj veliteľ) preč a integrita > 0. **Prehra:** integrita 0. **Čas:** `max_duration_seconds` (480) alebo `hard_end_clock` → výsledok podľa integrity: ≥ 50 = výhra s aktuálnou integritou, inak prehra (útočníci sa zmocnili nákladu).
5. **Progress:** `encounterProgress` pri každej zmene vlny, pri prahoch integrity 75/50/25 a ako heartbeat každých `heartbeat_seconds` (10).
6. **Koniec:** zvyšok `beamout`, `encounterResult` (fallback cez prítomného hráča ako `raids.md` P6), rádio výsledku, despawn directora. Nová návšteva instancie po výsledku nespawne nič.

HUD (`sb2_escort_hud` z `convoy-escort.md` 4.5) sa premenuje na `sb2_encounter_hud` a ukáže aj počet spojencov a dronov: „Konvoj Apex · ruda · vlna 2/3 · integrita ███████░░░ 68 % · drony 3 · 9:40“.

### 5.5 Mech a dve fronty

- Hráč s odomknutým mechom môže zvoliť Deploy (teleportér lode pri objekte, alebo voľba „mech“ na karte). V nulovej gravitácii vonku likviduje drony, ktoré ničia trup; na palubu vstúpi po vystúpení z mechu (vanilla).
- Hráč bez mechu sa beamne na palubu (spawn bod vnútri lode, nie vo vákuu) a bráni náklad; drony mu znižujú integritu pomalšie (0,5 × počet) a turrety ich riedia.
- Co-op si tak prirodzene rozdelí úlohy bez akéhokoľvek velenia. Mech ani jeho palivo (FU) nemeníme.

### 5.6 Odchod, smrť, neskorý príchod

| Situácia | Správanie |
|---|---|
| Hráč zomrie | vanilla respawn na lodi (`disableDeathDrops`); späť cestou A alebo B, kým je stretnutie `running` a `clock < join_close_clock` alebo ešte niekto bojuje (re-entry po smrti nie je viazaný na `join_close`, iba na `hard_end`) |
| Hráč odíde (beam), iní ostanú | boj beží ďalej; jeho účasť sa počíta podľa 7.2 |
| **Všetci odídu** | director pri počte hráčov 0 pošle progress `empty`; ak heartbeat neprišiel `heartbeat_timeout` (25 s), host to predpokladá sám. Host čaká `rejoin_grace_seconds` (180) na nový check-in. Po grace: integrita < 50 → `failed`, inak `abandoned` |
| Návrat počas grace | check-in vráti `resume = { wave, integrity, cleared }`; director (nový alebo uspatý) pokračuje od poslednej vlny s plným rozpočtom tej vlny (vyčistené vlny sa neopakujú, rozbehnutá sa začne znova) |
| Neskorý co-op hráč | vstúpi kedykoľvek do `join_close`; zvýši rozpočet ďalšej vlny; ak príde po štarte poslednej vlny, nie je **účastník** (výplata), dostane iba podiel reputácie skupiny |
| Odpojenie klienta / pád hry | ako odchod; výsledok drží host, nič sa na klientovi nevracia |
| Host offline / reštart počas boja | director drží stav v pamäti a pošle výsledok cez prítomného hráča s outboxom (`raids.md` P6); ak sa instancia zatvorí, host pri ďalšom štarte uzavrie `running` stretnutie podľa posledného progressu ako `abandoned` |

`abandoned` podľa druhu: `escort` `p_loss = p_raid × (1 − cleared/total)` (existujúce); `distress` `p_loss = 1 − cleared/total` (bez pomoci by padol istotne); `fleet` hod s `p_win + 0,3 × cleared/total` (`player-power.md` 11.3). Hod používa vlastný seed `("encounter_abandon", encounter_id)`.

---

## 6. Výsledok a spätná väzba

### 6.1 Prepis šance

Keď aspoň jeden hráč urobil check-in a director poslal `encounterStart`, doména použije **výsledok boja namiesto hodu**. Bez check-inu sa nič nemení (fáza A / rozkaz). Karta to hovorí vopred, takže boj je voľba s rizikom: prehra pri `fleet` je `lost`, aj keď bez hráča bola šanca 58 % (rozhodnuté v `player-power.md` otázka 11).

### 6.2 Tabuľka výsledkov

| Výsledok directora | `escort` | `distress` | `fleet` |
|---|---|---|---|
| `won`, integrita ≥ 50 | konvoj `won` → dorazí (`p_loss = 0`); zákazka `completed`, výplata × (0,5 + 0,5 × integrita/100) | konvoj dorazí („zachránený“); záchranná odmena (7.1) | rozkaz `ok`, lode +2 skúsenosti |
| `won`, integrita < 50 | ako vyššie (nižšia výplata) | ako vyššie (nižšia odmena) | `damaged` |
| `failed` | konvoj `lost`, zákazka `failed`, `escort_failed` | konvoj `lost` ako bez pomoci, **bez** reputačného postihu (dobrovoľník) | `lost` |
| `abandoned` | hod 5.6 | hod 5.6 | hod 5.6 |

Strata konvoja má presne efekty fázy A (`convoy-escort.md` 3.3: cenový event, žiadny `trade_presence`, zmluvy); `failed` sa vždy započíta do `max_losses_per_day`. Ubránený konvoj zapíše odložený príchod (3.4 fázy A) s pôvodným `day`.

### 6.3 Ďalšie efekty

| Kde | Efekt | Ako |
|---|---|---|
| Reputácia | `escort` / `escort_failed` (existujúce); nový `convoy_rescue`: frakcia konvoja +20 × faktor integrity každému účastníkovi, frakcia útočníka (pri `war`/`blockade`) −10; denný strop +40; `fleet` podľa `player-power.md` | `sb2_reputation.config:sources`, `party_share` |
| Gang | víťazstvo nad hlavným zdrojom `gang`: `ranks −1` (najviac 1 za gang a deň, spoločný strop s Hliadkou flotily) + 1 bod fámy do spisu (`gang-networks.md` 4.3, riadok „zachytená správa“); poručík 5.3 | `external` do `sb2_gang_rules`; pri `ranks` pod prahom môže prísť vendeta (`gang-networks.md` 5), čo je zámer |
| FIS | `escort` won: vydavateľ +0,01 v cieli (existujúce); `distress` won: frakcia konvoja +0,005 v cieli (`rescue:<id>`); `fleet` podľa rozkazu | `applyExternal` |
| Firma (`@co`) | ak je účastník člen firmy: `escort` won +0,010 (už v `player-power.md` 4.2), `distress` won +0,005 rovnakým zdrojom `escort` | `power.src.escort` |
| Denník | `convoy.escorted` (existuje), `convoy.rescued` (nový, s = 2, `players`, `integrity`, `by`), `convoy.lost` s parametrom `via = escort_failed/distress_failed`, `fleet.order_result` s `joined`; príčina = `encounter.distress` / `contract.posted` / `fleet.engagement`; kľúč `en:<id>` v `cause_index` | kronika zloží „vojna → SOS → Gamma a Miro ubránili konvoj → ruda −14 %“ |
| Rádio výsledku | všetkým online hráčom do `notify_distance` a účastníkom: „Konvoj ubránený (Gamma, Miro). Ruda na Fenrir −14 %. Apexovia +20.“ | klient z `en/<id>` zmeny stavu |
| Klebety a súhrn | `convoy.rescued` sa stane kandidátom klebiet a súhrnu pri príchode (`station-gossip.md` 4.4, 6) | nový `event.*` kľúč |

---

## 7. Odmeny a ochrana proti zneužitiu

### 7.1 Odmeny

| `kind` | Pixely | Iné |
|---|---|---|
| `escort` | zákazka (`convoy-escort.md` 5.4), bez zmeny | reputácia, vplyv |
| `distress` | záchranná odmena frakcie konvoja: `clamp(round(cargo_value × rescue_pct (0,03) × faktor integrity), rescue_min 150, rescue_max 3000)` každému účastníkovi; neutrálny konvoj × 0,8 | reputácia `convoy_rescue`, gang, fáma |
| `fleet` | žiadne (výsledok je pre firmu) | skúsenosť lodí, vplyv firmy |
| všetky | žiadny loot z nepriateľov; jediný drop je veliteľ (`sb2_enc_commander`, vanilla pásmo tieru) | – |

Záchrana platí menej ako eskorta (3 % vs 6 % hodnoty nákladu), aby sa neoplatilo ignorovať zákazky a čakať na SOS. Výplata ide existujúcim outboxom (`escortCollect` sa premenuje na `encounterCollect`, rovnaké `payouts[uuid]`, kruh `collected` pred `giveItem`).

### 7.2 Účastník

Hráč, ktorý urobil check-in **pred štartom poslednej vlny** a bol v instancii aspoň `min_presence_seconds` (60) súhrnne. Director vedie `presence[uuid]` (sekundy, 1 Hz). Účastníci = zoznam vo výsledku (max 8).

### 7.3 Zneužitia

| Zneužitie | Ochrana |
|---|---|
| Opakovaný vstup / farmenie | jedno stretnutie = jedna instancia = jeden výsledok (dedupe `result_id`, prvý vyhráva); po výsledku sa nespawne nič; check-in bez otvorenej udalosti = prázdna scéna |
| Reset vlny odchodom a návratom | progress je u hosta; návrat pokračuje (5.6), vyčistené vlny sa neopakujú, rozbehnutá sa nevyčistí |
| Útek pri prehre | odchod s integritou < 50 = `failed` (existujúce pravidlo) |
| Úmyselná prehra kvôli cene | efekt straty je ohraničený (A: +20 %, 3 dni); SOS by padol aj bez hráča; `escort_failed` stojí reputáciu |
| Čakanie na SOS namiesto zákazky | SOS vzniká iba z organického hodu, strop 2 denne, nižšia odmena |
| Pripojenie na poslednú chvíľu | účastník iba pred poslednou vlnou + 60 s prítomnosti |
| Skrytý co-op hráč, aby bola vlna menšia | škálovanie pri štarte každej vlny podľa prítomných; neprítomný nie je účastník |
| Vstup z ľubovoľného miesta | check-in overí systém (trust-based), cesta A fyzicky vyžaduje prílet |
| Výsledok po dennom kroku | nemôže nastať (3.3); ak predsa (admin krok), ignoruje sa pre konvoj/rozkaz, výplata za `won` platí (hráč bojoval), log info |
| Dvojitá výplata | outbox `collected` pred `giveItem`, host maže po `encounterCollected` |
| Falošný výsledok z klienta | token, kontrola tvaru a stropov (integrita 0–100, vlny ≤ `waves_total`, účastníci ⊆ check-iny); trust-based co-op (vision.md) |
| Mech ako „ľahký režim“ | mech je zaslúžená FU/vanilla progresia; drony sú iba časť rozpočtu, náklad vnútri bránia abordážnici |

---

## 8. Dátové štruktúry

### 8.1 Config `mod/configs/sb2_encounter.config` (schema 1)

```json
{
  "schema_version": 1,
  "enabled": true,
  "kinds": {
    "escort":   { "enabled": true, "template": "dock", "template_b1": "convoy", "kind_mult": 1.0, "start_integrity": 100, "briefing_seconds": 30 },
    "distress": { "enabled": true, "template": "convoy", "kind_mult": 1.0, "start_integrity": 70, "briefing_seconds": 10,
                  "wave_offset": -1, "max_per_day": 2, "notify_distance": 4 },
    "fleet":    { "enabled": true, "template": "fleet", "kind_mult": 1.25, "start_integrity": 100, "briefing_seconds": 20 }
  },
  "templates": {
    "dock":   { "instance_world": "sb2_enc_dock",   "system_object": null,                 "space": false },
    "convoy": { "instance_world": "sb2_enc_convoy", "system_object": "sb2_contact_convoy", "space": true  },
    "fleet":  { "instance_world": "sb2_enc_fleet",  "system_object": "sb2_contact_fleet",  "space": true  }
  },
  "window": { "max_duration_seconds": 480, "rejoin_grace_seconds": 180, "safety_seconds": 30,
              "heartbeat_seconds": 10, "heartbeat_timeout_seconds": 25, "default_level": 3 },
  "waves": { "base": 2, "per_d": 2, "budget_base": 3, "budget_per_d": 3, "coop_scale_per_player": 0.5,
             "alive_cap": 12, "alive_cap_per_player": 2, "alive_cap_max": 20, "drone_cap": 6,
             "spawn_interval_seconds": 0.5, "wave_interval_seconds": 90, "next_wave_alive_ratio": 0.3 },
  "integrity": { "cargo_radius": 10, "hull_radius": 20, "boarder_loss": 1.0, "drone_loss": 0.5, "abandon_fail": 50 },
  "allies": { "convoy_crew": 2, "patrol_bonus": 1, "ally_s_per_npc": 2.5, "max": 4 },
  "forces": {
    "gang":     { "board": { "npc": "gangmember", "use_gang_look": true }, "space": ["heavydrone", "spinemine"], "drone_share": 0.4 },
    "war":      { "board": { "npc_pattern": "sb2_raider_<faction>_<role>", "roles": ["grunt", "gunner"] }, "space": ["heavydrone", "omnicannon"], "drone_share": 0.3 },
    "blockade": { "board": { "npc_pattern": "sb2_raider_<faction>_<role>", "roles": ["grunt", "gunner"] }, "space": ["omnicannon"], "drone_share": 0.3 },
    "co_war":   { "board": { "npc_pattern": "sb2_raider_<faction>_<role>", "roles": ["grunt", "gunner"] }, "space": ["heavydrone", "omnicannon"], "drone_share": 0.3 },
    "fallback": { "board": { "npc": "bandit" }, "space": ["heavydrone"], "drone_share": 0.3 }
  },
  "commander": { "gang_min_strength": 0.7, "war_min_aggression": 4, "fleet_min_threat": 8, "extra_budget": 2,
                 "drop_pool": "sb2_enc_commander" },
  "rewards": { "rescue_pct": 0.03, "rescue_min": 150, "rescue_max": 3000, "neutral_factor": 0.8,
               "min_presence_seconds": 60, "gang_ranks_per_win": 1 },
  "limits": { "max_open": 6, "keep_resolved": 12, "state_max_bytes": 24576, "payout_queue_per_player": 8 }
}
```

Validácia pri init (chyba s názvom poľa, vzor `sb2_convoy_risk.validateConfig`): `schema_version 1`, `kinds.*.template` existuje v `templates`, `alive_cap_max ≤ 20`, pravdepodobnosti a podiely v 0..1, `start_integrity` v 1..100, **`window` musí spĺňať 3.3** (inak by výsledok mohol prísť po dennom kroku), neznámy kľúč v `forces` = chyba. Chyba = celé „Pripojiť sa“ vypnuté (karty ukážu „nedostupné: chyba configu, pozri log“), fáza A a rozkazy bežia hodom ako bez B. Extension mod pridá druh (`kinds`), šablónu alebo zostavu patchom `add`.

### 8.2 Universe stav `sb2_encounter_state` (schema 1, mod storage, samostatný kľúč)

```json
{
  "schema_version": 1,
  "seq": 41,
  "encounters": {
    "en_41": {
      "kind": "distress", "ref": { "convoy_id": "cv_1207", "contract_id": null, "engagement_id": null },
      "system_key": "system_120_455_7", "station_id": "kepler_02", "template": "convoy",
      "uuid": "3f9c…(32 hex)", "level": 4,
      "d": 0.68, "waves_total": 3, "budget_base": 5, "start_integrity": 70, "allies": 2,
      "main_source": { "k": "gang", "id": "g_03", "s": 0.93 }, "commander": null,
      "created_day": 148, "created_clock": 266400.0, "due_day": 149,
      "join_close_clock": 267510.0, "hard_end_clock": 268170.0,
      "state": "running",
      "token": "a81f…", "checkins": [ { "u": "9f3c…", "n": "Gamma", "at": 266700.0 } ],
      "progress": { "wave": 2, "integrity": 61, "cleared": 1, "players": 2, "clock": 266940.0, "empty_since": null },
      "result": null, "cause_n": 8812
    }
  },
  "uuid_index": { "3f9c…": "en_41" },
  "result_ring": ["res:en_39:…"],
  "migration_history": []
}
```

- Jediný zapisovateľ: `sb2_encounter_host`. Domény (`sb2_trade_flow`, `sb2_contract_escort`, `sb2_fleet_orders`, `sb2_gang_rules` cez external) dostanú výsledok volaním ich stable API v dennom kroku alebo pri výsledku, nikdy priamym zápisom.
- Stavy: `open → running ⇄ empty → resolved | expired`; `expired` = okno uplynulo bez check-inu (doména použije hod), alebo SOS zrušené poklesom rizika.
- Strop: `max_open` 6 otvorených, `keep_resolved` 12 uzavretých (UI, denník, re-entry „už odletel“), ~700 B na záznam → ≤ 13 KB, strop 24 KiB s orezaním najstarších uzavretých (nikdy otvorených).
- Konvoj si naďalej drží `escort = { state, contract_id, … }` (`convoy-escort.md` 8.2) a nové pole `encounter_id`. `player-power.md` `engagements[*]` dostane aditívne `encounter_id` a `joined` sa plní z výsledku.

### 8.3 Správy (protokol `v = 1`)

| Správa | Kto → kto | Odpoveď |
|---|---|---|
| `sb2.universe.encounterList {}` | terminál/pult → host | `{ ok, encounters = [karty] }` |
| `sb2.universe.encounterJoin { v, encounter_id, player, system_key, station_id?, mech? }` | karta → host (cesta B) | `{ ok, warp, mode }` / `{ ok = false, reason = wrong_system|too_far|not_member|too_late|finished|disabled }` |
| `sb2.universe.encounterCheckin { v, uuid, player, system_key }` | player skript v instancii → host | `{ ok, spec, token, resume? }` / `{ ok = false, reason }` |
| `sb2.enc.join { player, name }` | player skript → director (entity message) | `{ ok, hud }` |
| `sb2.universe.encounterStart { v, encounter_id, token, players }` | director → host | – (idempotentné) |
| `sb2.universe.encounterProgress { v, encounter_id, token, wave, integrity, cleared, players, presence }` | director → host | – |
| `sb2.universe.encounterResult { v, encounter_id, token, result_id, outcome, integrity, waves_cleared, waves_total, participants, commander? }` | director → host (fallback cez hráča, outbox) | – (dedupe `result_id`, prvý vyhráva) |
| `sb2.universe.encounterCollect { v, uuid }` / `encounterCollected { v, uuid, ids }` | klient → host | `{ ok, payouts }` / `{ ok }` |

`spec = { encounter_id, kind, template, level, d, waves_total, budget_base, kind_mult, start_integrity, forces = { board, space, drone_share, faction?, gang_look? }, allies, commander?, hard_end_clock_offset, labels = { convoy_faction, category, attacker } }`; čas sa posiela ako **zostávajúce sekundy** (`hard_end_in`), nie absolútne hodiny hosta, lebo world a universe hodiny sa nemusia zhodovať.

`escortJoin`/`escortStart`/`escortProgress`/`escortResult` z `convoy-escort.md` 8.3 sa neimplementujú; `escortAccept`/`escortRelease` ostávajú.

### 8.4 Zrkadlo (F4) kľúč `en/<id>` (≤ 160 B)

`{ k = "e"|"d"|"f", s = system_key, st = "o"|"r"|"x"|"w"|"f"|"a", u = uuid, l = level, jc = sekundy do join_close, p = počet hráčov, cv = convoy_id?, eg = engagement_id?, t = [attacker_key, convoy_faction, category] }`. Throttle ako ostatné kľúče; pri zmene stavu hneď. Klient z neho kreslí kartu, rádio, objekt v navigácii a výsledkové rádio.

### 8.5 Assety (všetko nové, JSON patch `add`, žiadny `replace`)

| Súbor | Obsah |
|---|---|
| `instance_worlds.config.patch` | `sb2_enc_dock`, `sb2_enc_convoy`, `sb2_enc_fleet` |
| `dungeon_worlds.config.patch` | svety pre `sb2_enc_convoy`/`_fleet` (vzor `spaceencounter`) |
| `system_objects.config.patch` | `sb2_contact_convoy`, `sb2_contact_fleet` (`moving: false`, `lifeTime [1800, 1800]`, `warpAction: InstanceWorld:sb2_enc_*`, ikona vanilla `npcship.png`, bez `threatLevel`) |
| `dungeons/sb2/{sb2_convoy_dock, sb2_convoy_ambush, sb2_fleet_line}/` | Tiled, vanilla dlaždice, kotvy `sb2_enc_board_*`, `sb2_enc_space_*`, `sb2_enc_cargo_*`, `sb2_enc_turret_*`, `sb2_enc_spawn` |
| `objects/sb2_convoy_cargo`, `objects/sb2_convoy_turret` | nezničiteľný modul nákladu; turret s `damageTeam assistant` |
| `npcs/sb2_convoy_crew`, `npcs/sb2_company_crew` | `friendlyguard` posádka konvoja / firmy |
| `stagehands/sb2_encounter_director.stagehand` | director (`scriptDelta` 10) |
| `treasure/sb2_encounter.treasurepools` | `sb2_enc_nodrop`, `sb2_enc_commander` |
| `interface/scripted/sb2_encounter_hud/` | HUD |

### 8.6 i18n

`encounter.card.*`, `encounter.error.*`, `encounter.radio.*` (SOS, kontakt, brífing, prahy integrity, výsledok, „už odletel“), `encounter.hud.*`, `encounter.contact.name.*` / `.desc.*` (meno a popis objektu v navigácii, text skladá klient v jeho jazyku pri spawne; v co-ope so zmiešanými jazykmi vidia všetci jazyk toho, kto objekt spawnul, otvorená otázka 15), `event.encounter.distress`, `event.convoy.rescued`, `rep.src.convoy_rescue`, `reason.convoy_lost_*` (existuje) vo všetkých troch balíkoch (en, sk, cs).

---

## 9. Kto čo vlastní (prehľad pre systems-coder)

| Modul / súbor | Kontext | Vlastní | Typ |
|---|---|---|---|
| `sb2_encounter_config.lua` | čistý | validácia `sb2_encounter.config` vrátane podmienky okna | nový |
| `sb2_encounter.lua` | čistý | záznam stretnutia, `d`, vlny, rozpočet, spojenci, uuid, okno, stavový automat, mapovanie výsledku na domény, `abandoned` hod | nový |
| `sb2_wave_core.lua` | čistý | rozpočet vlny, poradie spawnov, integrita (dve fronty), výhra/prehra/čas (zdieľané s `raids.md`) | nový (bol v `convoy-escort.md`) |
| `sb2_encounter_host.lua` | universe host | správy 8.3, zrkadlo `en/`, heartbeat a grace, výplaty | nový |
| `sb2_encounter_client.lua` | player skript | rádio, spawn objektu systému (B1), check-in, spawn/nájdenie directora, HUD | nový |
| `sb2_encounter_director.lua` | world (instancia) | spawn, vlny, drony, integrita, presence, velitelia, progress, výsledok | nový (nahrádza `sb2_escort_director`) |
| `sb2_trade_flow` | čistý | SOS pred-hod v kroku `arrive_day − 1`, `encounter_id`, výsledok stretnutia v `evaluate` | rozšírenie |
| `sb2_convoy_risk` | čistý | `threatSource` (hlavný zdroj so silou pre zostavu); `roll` bez zmeny | rozšírenie |
| `sb2_contract_escort`, `sb2_contract_host` | čistý / host | `kind = escort` cez jadro, `encounterCollect` | rozšírenie |
| `sb2_fleet_orders` (`player-power.md`) | čistý | stretnutie `fleet` cez jadro, výsledok 6.2 | rozšírenie (B2) |
| `sb2_gang_rules` (`gang-networks.md`) | čistý | external `ranks −1`, fáma, poručík `caught` | rozšírenie (B1/B2) |
| `sb2_convoy_view`, `sb2_market_pane`, pult | čistý / pane | karta stretnutia, tlačidlo, značka `SOS` | rozšírenie |
| `sb2_event_types.config`, `sb2_reputation.config`, `lang/*.config`, `sb2_mirror` | – | typy, zdroje, texty, kľúč `en/` | rozšírenie |

**Nedotknuté:** vanilla bounty questy a ich objekty, `system_objects.config` mimo nových typov, `objectSpawnPool`, FU instancie a lode, mech hráča a FU palivo mechov, lode hráča (BYOS), `merchant.lua`, `sb2_pricing`, FIS R1–R6.

---

## 10. Výkon

| Miesto | Frekvencia | Cena (odhad) |
|---|---|---|
| SOS pred-hod | raz za deň | O(konvoje s `arrive_day = d + 1` a rizikom) × 1 `assess` + 1 `roll`, < 0,1 ms |
| Host: heartbeat, grace | pri správe / denný krok + kontrola `empty_since` pri každej správe a v existujúcom pomalom ticku hosta (1×/10 s) | O(otvorené ≤ 6) |
| Director | `scriptDelta` 10 (6×/s) iba v instancii s hráčmi; `entityQuery` okolo nákladu a trupu 1×/s; filter živých ≤ 20 + drony ≤ 6 | v rozpočte nájazdu (`raids.md` 11); meranie F18 |
| Klient | 1× pri vstupe do systému (spawn objektu, ak treba), 1× za sekundu HUD správa v instancii | zanedbateľné |
| Zrkadlo | pri zmene stavu, throttle | ≤ 6 × 160 B |

Žiadny per-frame kód na hoste. Prázdna instancia sa uspí a po 10 min zmaže (vanilla `tempWorldDeleteTime`).

### 10.1 Bezpečnosť savu

| Riziko | Ochrana |
|---|---|
| Poškodenie sveta | instancia nepersistentná a zmazaná po 10 min; dungeon `protected`; nepriatelia bez poškodenia dlaždíc |
| Strata itemov hráča | `disableDeathDrops: true`; žiadny prístup ku kontajnerom; výplata cez outbox |
| Dvojitý alebo stratený výsledok | dedupe `result_id`, outbox u prítomného hráča, host uzavrie visiace `running` podľa progressu |
| Poškodený `sb2_encounter_state` | fail-closed: „Pripojiť sa“ vypnuté, domény idú hodom, stav sa neprepíše, jasná chyba v logu |
| **Odstránenie modu s dočasným objektom v systéme** | objekt žije najviac 30 min; ak engine pri načítaní systému s neznámym typom objektu padne, je to P0 kandidát → sonda S8 a F50; `KNOWN_ISSUES.md`: pred odinštalovaním modu nechať hru bežať 35 min mimo systémov s kontaktom |
| Odstránenie modu počas pobytu v instancii | engine nenájde instance world → návrat na loď (overiť, `convoy-escort.md` 15) |

---

## 11. Lua teraz vs engine

### 11.1 Čo ide v Lua bez forku (overiť sondami pred kódom)

| Sonda | Predpoklad | Ak neplatí |
|---|---|---|
| S1 | `celestial.systemSpawnObject("sb2_contact_convoy", nil, uuid, params)` z player skriptu spawne náš typ (JSON patch) so zadaným uuid, objekt vidia všetci hráči v systéme, `warpAction` vedie do `InstanceWorld:sb2_enc_convoy:<uuid>:…` | cesta A vypnutá, iba priamy skok (B); F25 by ju vrátil |
| S1b | instancia z objektu a priamy skok s rovnakým uuid a `spaceThreatLevel` sú **tá istá** instancia (co-op sa stretne) | priamy skok vypnutý, keď je objekt v systéme; alebo level fixný v type objektu (`threatLevel`) a v spec |
| S2 | `player.warp("InstanceWorld:…", "deploy", true)` z ScriptPane vysadí mech (vanilla to robí z questu) | mech iba cez teleportér lode pri objekte (cesta A) |
| S3 | klientský `world.spawnStagehand` s `tryUniqueId` a konfiguráciou v našej instancii (vzor `bountymanager`) | director spawne objekt dungeonu (`sb2_enc_anchor` s world skriptom) a spec príde správou |
| S4 | v svete `gravity 0` platí dungeonová `gravity 80` a `breathable` vnútri lode; hostile NPC sa v nej správajú ako na palube; vesmírne monštrá útočia na turrety/hráčov vonku | B1 ostane pri doku s gravitáciou (`sb2_enc_dock`) a drony vypadnú |
| S5 | `universe.sendOwnUniverseMessage` z directora (už použité F12) | relay cez prítomného hráča (`raids.md` P6) |
| S6 | `player.radioMessage` s textom z kľúča (už `sb2_bounty_watch`) | chat riadok |
| S7 | `celestial.currentSystem()` a `celestial.planetParameters(system).spaceThreatLevel` v ScriptPane aj player skripte | level z `default_level`, systém z host polohy stanice |
| S8 | načítanie systému, v ktorom ostal objekt neznámeho typu (mod odstránený), engine nezhodí | F50 (P0 bezpečnosť) |

### 11.2 Engine riadky (návrh pre `docs/engine-fork.md` sekciu 3; doc sa tu needituje)

Najvyššie číslo v `docs/` pri písaní je **F46** (`player-power.md`). Paralelne vzniká `docs/terraforming.md`, ktorý môže siahnuť po rovnakých číslach; pri zápise do `engine-fork.md` prečíslovať podľa poradia zápisu.

| # | Funkcia | Prečo Lua nestačí | Náročnosť | Upstream | Fáza |
|---|---|---|---|---|---|
| F49 | Správa dočasných objektov systému z Lua: `celestial.systemRemoveObject(uuid)` (iba objekty spawnuté skriptom) a `parameters.lifeTime` pri `systemSpawnObject` | po výsledku má signál z navigácie zmiznúť hneď a okno sa má zhodovať s `lifeTime`; vanilla Lua vie objekt iba vytvoriť | S | možno (s F25) | B1, voliteľné (kozmetika) |
| F50 | Odolnosť `SystemWorld`: neznámy typ objektu systému (alebo `warpAction` na neexistujúci instance world) sa pri načítaní preskočí s logom raz, namiesto pádu | odinštalovanie modu s aktívnym kontaktom nesmie zhodiť načítanie systému (no silent failure, P0) | S | áno, odolnosť (vzor F16) | B1, **odporúčané, ak S8 zlyhá** |
| F51 | Rádiová správa s akciou: `player.radioMessage({ …, action = { caption, message } })`, klik pošle entity správu player skriptu; alebo klikateľný riadok chatu | SOS má dať tlačidlo **Pripojiť sa** priamo v rádiu; vanilla rádio je iba text | S–M | možno | B1+, voliteľné |

Súvisiace existujúce riadky: F25 (spawn objektu systému z universe bez hráča, pre konvoje viditeľné vopred, fáza C), F26 (parametre instancie pri warpe; check-in 4.4 ho nahrádza), F27 (odpoveď universe → world; nepotrebné pri check-ine cez klienta), F18 (meranie directora), F33 (cielená nepriateľskosť, nepotrebná), F44 (pohyb objektu s menovkou, `player-power.md`, kozmetika kontaktu flotily).

Test riadkov: F49 gtest pridania/odobratia objektu so zadaným uuid a `lifeTime` + in-game signál zmizne po výsledku; F50 gtest načítania systému s neznámym typom (log, bez pádu) + in-game: kontakt v systéme, odinštalovať mod, načítať systém; F51 in-game klik v rádiu otvorí kartu / spustí join, bez kliknutia nič.

### 11.3 Výsledky sond zo zdrojov (2026-12-31)

Čítané: fork `C:\Users\rasti\openstarbound` (vetva `sb2/dev`), vanilla a FU assety. Čo zdroj nerozhodne, overí admin príkaz `/sb2 escortprobe` (`mod/scripts/sb2_escort_probe*.lua`, značka v logu `[SB2_ESCORT_PROBE]`, každá sonda jeden riadok PASS/FAIL/SKIP/INFO).

| Sonda | Stav | Zistenie zo zdroja | V hre |
|---|---|---|---|
| S1 | **zo zdroja áno**, potvrdiť v hre | `celestial.systemSpawnObject(type, pos, uuid, params)` (`StarCelestialLuaBindings.cpp`) pošle `SystemObjectSpawnPacket`; server (`SystemWorldServer::handleIncomingPacket`) vytvorí objekt typu z `/system_objects.config:<type>` (JSON patch platí) a `addObject` ho rozošle **všetkým** klientom v systéme. Bez `position` sa berie náhodná poloha a kontrola dosahu sa nerobí (s `position` môže server spawn **potichu odmietnuť**). `warpAction` typu dostane uuid objektu (`objectWarpAction`). | `all`: S1 |
| S1 (duplicitný spawn) | **zo zdroja: nahradí** | druhý spawn s rovnakým uuid nie je odmietnutý ani ignorovaný: `m_objects.set` objekt **nahradí** (nová poloha, životnosť od nuly) a pošle nový create paket. Kontrola `objectPosition(uuid) == nil` pred spawnom (4.2) je preto povinná; súbeh dvoch klientov je neškodný (objekt poskočí). Tabuľka rizík v sekcii 13 hovorila „odmietne alebo ignoruje“. | `all`: S1dup |
| S1b | **zo zdroja áno, s podmienkou** | `InstanceWorldId::operator==` porovná `instance`, `uuid` a `level` (float). Objekt bez `threatLevel` dostane `level = spaceThreatLevel` systému; ak ho systém nemá, level je **prázdny** (`-`), nie `default_level` 3. Všetky typy systémov vanilla (3–6) aj FU (`celestial.config.patch`: White → 2, nové 3–6) ho majú ako celé číslo, takže `tostring(level)` sa po parse zhoduje. Pravidlo pre kód: priamy skok skladá id **rovnako ako engine** (`threatLevel` typu, inak `spaceThreatLevel`, inak `-`); `default_level` iba pre obtiažnosť v spec. | `all`: S1b (porovná `celestial.objectWarpActionWorld` s id priameho skoku), `warp`: S1b-live |
| S2 | **zo zdroja áno** | `player.warp(action, anim, deploy)` iba nastaví `pendingWarp`; `UniverseClient::warpPlayer` zavolá `teleportOut(anim, deploy)` a server pustí warp do `InstanceWorld` bez obmedzenia. Po prílete vanilla `playermechdeployment.lua` (aj FU kópia) v `update` vidí `player.isDeployed()` a spawne mech. ScriptPane má tabuľku `player` (`StarScriptPane.cpp`). Hráč **bez mechu**: `deploy()` nemá diely; klient musí pred voľbou „mech“ volať `player.canDeploy()`. | `warp deploy`: S2 |
| S2' (nové) | **zo zdroja: obmedzenie cesty A** | teleportér pri objekte systému má vždy `WarpMode::DeployOnly` (`SystemWorldServer::clientWarpAction`), takže na kontakte v navigácii je iba **Deploy Mech**, tlačidlo Beam je pre neadmina vypnuté (`UniverseClient::canBeamDown`). „Beam na palubu“ z cesty A (4.2) nejde; beam ide iba priamym skokom (cesta B, tlačidlo Pripojiť sa na karte), ktorý vedie do tej istej instancie (S1b). Ak má byť Beam aj pri objekte, treba engine zmenu: kľúč `warpMode` v type objektu systému (návrh: rozšíriť F49). | – |
| S3 | **zo zdroja áno** | stagehand má default `clientEntityMode ClientSlaveOnly` (`StarStagehand.cpp`), klientský `world.spawnStagehand` teda pošle `SpawnEntityPacket` a server ho vytvorí ako **server master** (nie je viazaný na klienta, ktorý ho spawnol; server ho prijme aj bez `canModify`, lebo nie je tile entity). Konfigurácia sa zlúči do parametrov (`createStagehand(type, overrides)`). `tryUniqueId` engine nepozná, je to vzor v Lua (vanilla `bountymanager.lua`: `findUniqueEntity(id):result()` v `init`, inak `die`). | `all`: S3 (dva spawny s rovnakým `tryUniqueId`, ping vráti token prvého) |
| S4 | **zo zdroja + vanilla áno**, správanie AI v hre | dungeon `gravity`/`breathable` z metadát (`StarDungeonGenerator.cpp`) sa uplatní po dungeonId v svete `gravity 0`, `airless`: presne tak fungujú vanilla `pirateship` (nepriateľské NPC na palube, `gravity 80`, `breathable`), `merchantastroship`, `cultistship`, `penguinship`. Šablóna `sb2_enc_convoy` je kópia tohto vzoru. Či drony útočia na turrety, je vec obsahu (turret ako NPC/monštrum s tímom), nie enginu → test 15.2 bod 5–6. | `warp`: S4 (mriežka vzoriek `world.gravity`/`world.breathable` okolo hráča na vanilla lodi) |
| S5 | **zo zdroja áno** | `WorldServer::initLua` pridá `universe` (server callbacks so `sendOwnUniverseMessage`) do lua rootu **každého** server sveta, teda aj stagehandom v instancii. | `all`: S5 (director zistí `type(universe.sendOwnUniverseMessage)`) |
| S6 | **zo zdroja áno** (už použité) | `player.radioMessage(config, delay)` (`StarPlayerLuaBindings.cpp`); text z kľúča už posiela `sb2_bounty_watch` a `sb2_customs_client`. | `all`: S6 (pozri rádio) |
| S7 | **zo zdroja áno**, hodnota v hre | `celestial.currentSystem()` a `planetParameters(coord)` sú v player skripte (`Player.cpp`, ak je klient) aj v ScriptPane. Klientská celestial DB je asynchrónna: prvé volanie môže vrátiť `nil`, kód musí skúsiť znova o tick. | `all`: S7 (systém, typ, `spaceThreatLevel`) |
| S8 | **zo zdroja: bez pádu, ale strata dát systému** | načítanie systému je v `UniverseServer::createSystemWorld` v `try`: neznámy typ objektu (`assets()->json("/system_objects.config:<typ>")` hodí výnimku) → `Logger::error`, súbor `x_y_z.system` sa premenuje na `*.fail` a systém sa **vytvorí nanovo**. Hra nespadne, ale zmiznú **všetky** objekty systému vrátane trvalých (`playerstation` = hráčova vesmírna stanica z vanilla 1.4 ostane bez záznamu v navigácii). Dáta sú v `*.fail` (ručná obnova po návrate modu). | netreba |

**Engine riadky.** Žiadny riadok nie je pre B0 povinný. **F50** sa mení z „ak S8 zlyhá“ na **odporúčané pre B1**: pád nie je, ale odinštalovanie modu s aktívnym kontaktom zmaže celý systém (aj hráčovu stanicu); F50 má preskočiť iba neznámy objekt s logom. Dovtedy Lua mitigácia v B1: kontakt sa nespawne v systéme, kde je trvalý objekt (`celestial.systemObjects()` + `objectTypeConfig(objectType(uuid)).permanent`), a `KNOWN_ISSUES.md` záznam ostáva. **F49** zostáva voliteľné; ak má cesta A ponúknuť aj Beam, F49 rozšíriť o `warpMode` v type objektu (S2'). **F51** voliteľné, bez zmeny.

**Dôsledky pre kód B0/B1.** (1) id priameho skoku podľa pravidla S1b, nie s `default_level`; (2) pred spawnom kontaktu vždy `objectPosition(uuid) == nil`, `position` nechať `nil`; (3) mech iba ak `player.canDeploy()`; (4) Beam z cesty A nesľubovať v texte karty/rádia (iba Deploy pri objekte, Beam cez Pripojiť sa); (5) `planetParameters` s opakovaním.

**V hre (autor, fork build, admin):** na lodi v hviezdnom systéme `/sb2 escortprobe` (S7, S6, S1, S1dup, S1b, S3, S5; S8 iba INFO); potom s mechom `/sb2 escortprobe warp deploy` (S1b-live, S2, S4; bez mechu `warp beam`, S2 = SKIP); naspäť `/sb2 escortprobe home` alebo beam up. Výsledky: chat a `starbound.log` (riadky `[SB2_ESCORT_PROBE]`, napr. `python3 tools/local_dev.py log` a hľadať značku); `local_dev.py results` ich zatiaľ nevyhodnocuje. Upratanie: objekt `sb2_probe_contact` zmizne po 300 s (ak pri ňom nestojí loď), director sa odstráni po pingu alebo po 60 s, instancia `merchantastroship:<uuid>` sa zmaže 10 min po odchode, vlastnosť hráča `sb2_escort_probe` drží iba posledný kontakt. Mod neodinštalovať do 5 min po sonde (S8).

---

## 12. Fázy

| Fáza | Verzia | Obsah | Závislosti |
|---|---|---|---|
| **B0 – „Dok“** | v0.5 | jadro `sb2_encounter` + host + director + `sb2_wave_core`, `sb2_encounter.config`, druh `escort` so šablónou `dock`, cesta B (priamy skok z terminálu na stanici v systéme), check-in a token, HUD, výsledok, výplata `encounterCollect`, okno 690 s, zrkadlo `en/`; to, čo `convoy-escort.md` volal fáza B | fáza A (hotová), zmluvy 02, sondy S2, S3, S5–S7 |
| **B1 – „SOS a kontakt v systéme“** | v0.5+ | druh `distress` (pred-hod `arrive_day − 1`), cesta A (objekt v navigácii, S1/S1b), šablóna `convoy` (nulová gravitácia, paluba + priestor, drony, turrety), mech deploy (S2), rádio s dosahom, `convoy.rescued`, `convoy_rescue`, záchranná odmena, gang `ranks −1` + fáma, F50 ak S8 zlyhá; eskorta prejde na šablónu `convoy` | B0, sondy S1, S4, S8, gangy 27 (voliteľne; bez nich gang zdroj neexistuje) |
| **B2 – „Flotila a velitelia“** | v1.0 (s `player-power.md` P3) | druh `fleet`, šablóna `fleet`, spojenci z `S_fleet`, velitelia (`sb2_commander`) a poručíci gangov v poslednej vlne, voliteľný cieľ „abordáž“ (zničiť veliteľa na nepriateľskej lodi = okamžitá výhra), `sb2_enc_station` pre Stráž/Blokádu, čiastočný náklad (ak otázka 9 = áno), F49/F51 voliteľne | B1, mocnosť P2, bossovia (velitelia), gangy 27 |

Po B2 Tactical Space Combat (v1.0 jadro) vymení obsah šablóny `fleet`/`convoy` za vesmírnu arénu; jadro (druhy, okno, check-in, výsledok, spätná väzba) ostane. Fáza C z `convoy-escort.md` (konvoj ako pohybujúci sa objekt pred prepadom, F25) ostáva samostatná; B1 rieši iba signál prepadu, keď je hráč v systéme.

---

## 13. Edge cases a zlyhania (no silent failures)

| Prípad | Správanie | Trieda |
|---|---|---|
| `sb2_encounter.config` chybný | jasná chyba s poľom, „Pripojiť sa“ vypnuté, domény idú hodom | P1 |
| Instance world / dungeon / typ objektu chýba (iný mod prepísal) | `disabled` s dôvodom na karte, error raz v logu; hod ako bez B | P1 |
| SOS a medzitým riziko kleslo pod hod | v deň príchodu `evaluate` povie „dorazil“; stretnutie `expired` („útočníci sa stiahli: …“), prebiehajúci boj sa dohrá a výplata za `won` platí | – |
| SOS a eskorta na tom istom konvoji | jedno stretnutie, `kind = escort`, `distress = true` (3.1) | – |
| Trasa krytá rozkazom flotily | SOS sa nevytvorí, rozhoduje deň rozkazu (3.2) | – |
| Dvaja hráči spawnú objekt systému naraz | rovnaké uuid; druhý spawn engine odmietne alebo ignoruje (S1), klient pred spawnom kontroluje `objectPosition` | – |
| Dvaja hráči spawnú director naraz | `tryUniqueId`; druhý nájde prvý (`findUniqueEntity`) | – |
| Hráč vstúpi do instancie z cudzieho/starého objektu | check-in podľa uuid; neznáme/uzavreté = prázdna scéna a rádio | – |
| Host reštart počas boja | `running` bez progressu dlhšie ako grace → `abandoned` z posledného progressu pri prvom kroku po štarte | – |
| Denný krok príde počas boja (admin) | posledný progress ako `abandoned`, log info; neskorší výsledok ignorovaný pre doménu, výplata `won` platí | – |
| Catch-up po neaktivite | SOS sa v catch-upe nevytvára (nikto nemohol pomôcť), konvoje idú hodom A; otvorené stretnutia sa uzavrú `expired` | – |
| Gang zanikol medzi SOS a bojom | zostava podľa uloženého `main_source` (útočníci už sú na mieste), gang efekt výhry sa zahodí s info | P3 |
| NPC/monštrum typ neexistuje (27, 08 nie sú) | fallback `bandit` / `heavydrone`, warn raz za typ | P2 |
| Hráč bez mechu zvolí mech | karta mech voľbu neponúkne (`player.canDeploy()`), teleportér ju vanilla skryje | – |
| Prekročený `state_max_bytes` | orezanie najstarších uzavretých, warn; otvorené nikdy | – |
| Hráč bez uuid (vanilla engine) | „Pripojiť sa“ nedostupné s dôvodom (payout a účasť potrebujú uuid) | – |

---

## 14. Otvorené otázky pre autora (s navrhnutou odpoveďou)

| # | Otázka | Návrh |
|---|---|---|
| 1 | Ktoré udalosti ponúknu „Pripojiť sa“? | tri: prijatá eskorta (B0), SOS NPC konvoja (B1), stretnutie flotily (B2); nájazdy ostávajú vo vlastnom živom režime, zdieľajú iba `sb2_wave_core` |
| 2 | SOS z hodu deň vopred („bez pomoci padne“) je v poriadku, hoci prezradí výsledok hodu? | áno: je to správa o prebiehajúcom útoku, rozdelenie strát sa nemení, riziko môže iba klesnúť (útočníci sa stiahnu); strop 2 SOS denne = strop strát |
| 3 | Vstup cez objekt v navigácii (klient spawne, prílet vlastnou loďou) ako primárny, terminál/pult ako záloha; žiadny boj na lodi hráča ani na skutočnom asteroide? | áno; objekt je vanilla vzor bounty lode, instancia je izolovaná a zmizne sama |
| 4 | Konvoje iba v systéme stretnutia, flotila aj na diaľku z pultu (do 2 jednotiek alebo stanica firmy v kvadrante)? | áno; pri konvoji sa letí, pri flotile „vás vyzdvihne vlastná loď“ (pravidlo z `player-power.md` 11.1 ostáva) |
| 5 | Mech v nulovej gravitácii a dve fronty (paluba/priestor) od B1? | áno; drony ničia trup polovičnou rýchlosťou a turrety ich riedia, takže SP bez mechu je vyhrateľné; overiť v playteste |
| 6 | Jedna obtiažnosť `d` (riziko/0,5 alebo 1 − p_win) → 2–4 vlny, 3–6 jednotiek, × druh, × co-op? | áno; zachová prijaté vzorce eskorty, flotila × 1,25 |
| 7 | Výsledok boja úplne nahradí hod (aj prehra flotily = `lost`)? | áno, ako v prijatých odpovediach eskorty a mocnosti; karta to hovorí vopred |
| 8 | Záchranná odmena SOS 3 % hodnoty nákladu (150–3 000 px) + reputácia +20, prehra bez postihu? | áno; menej ako eskorta (6 %), aby sa zákazky oplatili; dobrovoľník nemá byť trestaný |
| 9 | Čiastočný náklad pri výhre s integritou < 50 (príchod × integrita) napriek rozhodnutiu „strata binárna“ (eskorta otázka 6)? | v B0/B1 nie (binárne, ako rozhodnuté); v B2 voľba `partial_cargo` (magnitúda príchodu × max(0,3; integrita/100)), zapnúť po playteste |
| 10 | Výhra nad gangom = `ranks −1` (max 1 za gang a deň) + 1 bod fámy; poručík s čerstvou polohou môže viesť útok a padnúť? | áno; `ranks` v B1, poručík v B2 (zmysluplné prepojenie na spis gangu) |
| 11 | Veliteľ (`sb2_commander`) v poslednej vlne nad prahom sily, s malým vanilla dropom ako jediný loot? | áno v B2; prahy v configu, drop v pásme tieru |
| 12 | Okno sa zatvorí 690 s pred denným krokom (namiesto 600 s), aby výsledok vždy prišiel pred krokom? | áno; config validácia to vynúti |
| 13 | Neskorý hráč (po štarte poslednej vlny alebo < 60 s v boji) bez výplaty, s podielom reputácie skupiny? | áno |
| 14 | Rádio SOS iba hráčom do 4 jednotiek, prijímateľovi a členom firmy; ostatní cez Deník a terminál? | áno; inak by SOS z druhého konca galaxie spamovalo skupinku |
| 15 | Meno objektu v navigácii skladá klient, ktorý ho spawnul; v co-ope so zmiešanými jazykmi ho iní uvidia v jeho jazyku? | prijať ako známe obmedzenie (zapísať do `KNOWN_ISSUES.md`); F28-like riešenie až ak bude vadiť |
| 16 | `escortJoin`/`escortStart`/`escortProgress`/`escortResult` z `convoy-escort.md` 8.3 nahradiť spoločnými `encounter*` správami a blok `encounter`/`raiders` presunúť do `sb2_encounter.config`? | áno; fáza A ich ešte neimplementovala, nič sa nerozbije |

---

**Rozhodnutie autora 2026-12-31:** všetky navrhnuté odpovede v sekcii 14 sú prijaté. Riadky enginu F49–F51 sú zapísané v `docs/engine-fork.md`.

## 15. Test plan

### 15.1 Unit testy (`mod/tests/sb2_encounter_test.lua`, `python3 tools/run_lua_tests.py`, Lua 5.1/5.3/5.4)

1. Config: platný prejde; `window` 480 + 180 + 30 > 690 (napr. `safety 0` a close 600) = chyba s poľom; `alive_cap_max 30`, neznámy kľúč vo `forces`, `template` mimo `templates` = chyba.
2. `d` a vlny: riziko 0,34 → `d 0,68`, 4 vlny × 5 (escort), SOS 3 vlny so štartom 70; `p_win 0,584` → 3 vlny × 5 (fleet, × 1,25 zaokrúhlené), spojenci 4; riziko 0,05 → 2 vlny × 3.
3. Co-op: 1/2/4 hráči pri štarte vlny → × 1 / 1,5 / 2,5; neskorý hráč zmení iba ďalšiu vlnu; `alive_cap` 12/14/18, max 20.
4. SOS pred-hod: konvoj s `roll < p` → stretnutie v kroku `arrive_day − 1`; `roll ≥ p` → nič; strop 2 (poradie `convoy_id`); `arrive − depart < 1` → nič; trasa krytá rozkazom Eskorta → nič; riziko kleslo pred príchodom → konvoj dorazí, stretnutie `expired`; Monte Carlo 10 000 seedov: podiel strát bez join = fáza A (± 0,5 p. b.).
5. Okno: `join_close` = `due − 690`; join po ňom `too_late`; `hard_end` = `due − 30`; boj trvajúci 480 s + grace 180 s skončí pred `due`.
6. uuid: rovnaké `encounter_id` + seed → rovnaké 32 hex; iné id → iné; `uuid_index` nájde záznam.
7. Check-in: neznáme uuid → `finished`; uzavreté → `finished`; prvý check-in vydá token a zapíše `level`; druhý vráti ten istý token a `resume`.
8. Výsledky 6.2: každá kombinácia `kind` × `outcome` × integrita ≥/< 50 dá správny stav konvoja, zákazky, rozkazu, reputácie, gangu a záznam denníka; `failed` sa vždy počíta do `max_losses_per_day`.
9. `abandoned`: escort 0,3 × (1 − 2/3) = 0,1; distress 1 − 2/3; fleet `p_win + 0,3 × cleared/total`; deterministický seed.
10. Grace: progress `empty` → bez check-inu 180 s → `failed`/`abandoned` podľa integrity; heartbeat timeout 25 s bez `empty` → rovnaké; check-in v grace → `running` a `resume`.
11. Dedupe: dva `encounterResult` s rôznym `result_id` → platí prvý; neplatný token → zahodený s warn.
12. Účastník: check-in pred poslednou vlnou + 60 s prítomnosti → áno; v poslednej vlne → nie; 59 s → nie.
13. Odmena SOS: 12 000 px × 0,03 × 0,85 = 306 px; strop 3 000, min 150, neutrálny × 0,8.
14. `sb2_wave_core` dve fronty: 3 abordážnici v `cargo_radius` + 2 drony v `hull_radius` → −4/s; bez nepriateľov 0; integrita sa nezníži pod 0.
15. Gang: výhra → `ranks −1` a fáma; druhá výhra v ten deň → iba fáma; zdroj nie je gang → nič.
16. Výplata: `encounterCollect` dvakrát pred ack → rovnaké id; po ack prázdne.
17. Zrkadlo `en/<id>` < 160 B; stav sa prepíše pri zmene.
18. Fail-closed: poškodený `sb2_encounter_state` → „Pripojiť sa“ vypnuté, konvoje idú hodom A, stav neprepísaný.
19. i18n: všetky nové kľúče v en/sk/cs so zhodnými placeholdermi.

### 15.2 In-game (autor, fork build v `C:\Users\rasti\sb2_engine`, hra pri inštalácii vypnutá)

1. (S0, 10 min) Sondy S1–S8 (11.1); výsledky do `prototypes/results/` (`python3 tools/local_dev.py results`).
2. (B0, 8 min) Eskortná zákazka (admin „Vypísať testovaciu eskortu“), Prijať, na stanici v systéme zdroja Pripojiť sa: beam do doku, HUD, brífing, vlny, výhra; log `[SB2_ENC] result won integrity N`; konvoj CHRÁNENÝ, výplata raz.
3. (B0, 3 min) Odísť počas boja s integritou < 50 a počkať 3 min → `failed`; s > 50 → `abandoned` a hod. Vrátiť sa do 3 min → boj pokračuje od tej istej vlny.
4. (B0, 2 min) Ručný warp do `InstanceWorld:sb2_enc_dock:<náhodné uuid>` → prázdna scéna, rádio, nič sa nespawne.
5. (B1, 5 min) Admin „Vynútiť SOS“ na konvoji + „Ďalší deň“: rádio SOS (iba v dosahu), Deník `encounter.distress`, karta s odpočtom; v systéme Kepler sa v navigácii objaví „SOS: apexský konvoj“; prílet, Beam → paluba s gravitáciou a vzduchom, vonku vákuum a drony.
6. (B1, 8 min) Tá istá SOS s mechom: Deploy Mech pri objekte, drony vonku, turrety strieľajú; výhra → `convoy.rescued`, ruda v cieli −X %, odmena, reputácia, gang −1 radový v spise.
7. (B1, 3 min) SOS ignorovať → v deň príchodu PREPADNUTÝ presne ako vo fáze A; po príchode na stanicu súhrn „Od tvojej poslednej návštevy“ obsahuje stratu.
8. (B1, co-op 6 min) Dvaja hráči: jeden príde cez objekt, druhý priamym skokom z terminálu na stanici v systéme → **tá istá instancia**; viac nepriateľov; obaja výplatu; tretí v poslednej vlne bez výplaty.
9. (B1, 3 min) Zabiť hru cez správcu úloh počas boja: po štarte host uzavrie stretnutie `abandoned`, žiadny duplicitný výsledok; výplata po výhre a páde prišla raz.
10. (B1, S8) Kontakt v systéme, zavrieť hru, dočasne odinštalovať mod, načítať systém: bez pádu (inak F50 a záznam v `KNOWN_ISSUES.md`).
11. (B2, 8 min) Rozkaz Eskorta s kontaktom, Pripojiť sa z pultu: spojenci vo farbe firmy, veliteľ v poslednej vlne s menom, ústup pri 15 %; výhra → rozkaz `ok`; druhé stretnutie prehrať → `lost`, loď −70.
12. Výkon: `python3 tools/local_dev.py results` (max čas directora za tick s 20 nepriateľmi + 6 dronmi < 1 ms, denný krok s pred-hodom < 0,1 ms navyše).

---

## Status

- **Verzia**: v1 draft
- **Dátum**: 2026-12-31
- **Fáza**: návrh, bez kódu; 16 otvorených otázok s navrhnutou odpoveďou (sekcia 14)
- **Cieľová release**: B0 v0.5, B1 v0.5+, B2 v1.0 (s `player-power.md` P3)
- **Závislosti**: fáza A (`sb2_convoy_risk`, hotová), zmluvy 02 a outbox, reputácia 05, trade flow (`setEscort`, odložený príchod), universe host F2, zrkadlo F4, F12 + `universe.sendOwnUniverseMessage`, F16; B1 gangy 27 (voliteľne), sondy S1–S8; B2 mocnosť P2 (`sb2_fleet_orders`), bossovia (`sb2_commander`); engine F49–F51 (návrh, voliteľné; F50 odporúčané ak S8 zlyhá)
- **Zmeny mimo tohto docu (pri schválení)**: `docs/convoy-escort.md` (sekcie 4, 8.1 `encounter`/`raiders`, 8.3 join/start/progress/result, 12 riadok B → odkaz sem; `min_time_left_seconds` 600 → okno 690 s), `docs/player-power.md` (11.2–11.4 → odkaz sem, `engagements[*].encounter_id`), `docs/gang-networks.md` (external `ranks −1` z boja, zdieľaný strop s Hliadkou), `docs/faction-reputation.md` (zdroj `convoy_rescue`), `docs/event-log.md` (`encounter.distress`, `convoy.rescued`), `docs/bosses.md` (dedupe prefix `sb2_enc_` v `entityDeath`), `docs/engine-fork.md` (F49–F51, doplní autor; pozor na kolíziu čísel s `docs/terraforming.md`), `KNOWN_ISSUES.md` (odinštalovanie modu s kontaktom v systéme, jazyk mena objektu v co-ope)
- **Kľúčové zistenie výskumu**: vanilla klient vie spawnúť objekt systému so zadaným uuid (`celestial.systemSpawnObject`, bounty questy) a spawnúť stagehand s konfiguráciou v instancii (`bountymanager`), takže kontakt v navigácii a spec pre directora nepotrebujú F25 ani F26, ak sondy S1 a S3 v hre potvrdia správanie
