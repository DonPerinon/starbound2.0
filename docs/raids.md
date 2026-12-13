# NPC Base Raids (`sb2_raids`) – nájazdy na kolónie hráčov (feature 08)

> **Stav:** design v1 (2026-12-13), bez kódu. Roadmapa má 08 vo v2.0+ so staničným turretom a `docs/planned-features-analysis.md` (sekcia 5) varuje pred scope creepom (pozemný boj, base defense). Autor nájazdy chce pre svoju co-op skupinku. Tento doc preto **najprv strihá rozsah** (sekcia 12) a až potom opisuje mechaniku. Mockup: `prototypes/visual-mockup/09_raid_warning.png` (`render_mockup.py`, `scene_raid`).

Nájazd je **dôsledok**, nie náhodná udalosť. Frakcia, ktorej hráči (alebo skupinka) uškodili, po varovaní zaútočí na ich kolóniu. Hráč vidí prečo (reťaz v denníku udalostí), kedy (2 dni vopred), akou silou, akú má obranu a s akou šancou. Môže sa pripraviť, zaplatiť výkupné alebo zavolať spojencov. Keď je pri tom, nájazd sa odohrá naživo vo vanilla combate. Keď nie, vyhodnotí sa abstraktne podľa poslednej známej obrany. **Stavby hráča sa nikdy natrvalo nezničia.**

Súvisiace: `docs/influence-system.md` (R1–R6, agresia, vojna, blokáda), `docs/bounty-integration.md` (vzor `external` vstupov do FIS, zákazky), `docs/event-log.md` (reťaz príčin, typy `raid.*`), `docs/economy-system.md` (regional eventy, dôvody cien), `docs/coop-mirror.md` (kľúče zrkadla), `docs/engine-fork.md` (F2 universe tick, mod storage, nový kandidát F10), `docs/auto-stations.md` (stanice vs. kolónie), `docs/bosses.md` (veliteľ nájazdu, píše sa paralelne; tu iba odkaz na id bossa).

## Out of scope tohto dokumentu

- Obliehanie NPC staníc (18 Station Siege & Relief). Nájazd mieri iba na **holdingy hráčov** (sekcia 3); stanice ekonomiky rieši 18.
- Návrh bossa-veliteľa (schopnosti, sprite, loot). To je `docs/bosses.md`; nájazd iba odkazuje na jeho id.
- Vesmírny combat a boarding (v1.0 jadro). Nájazd je pozemný boj vo vanilla/FU combat engine.
- Tower defense: stavanie bludísk, upgrade stromy turretov, ekonomika munície. Obrana sú existujúce vanilla/FU objekty a NPC.
- PvP nájazdy hráča na hráča (vision.md Out of scope).

---

## 1. Ciele

| Cieľ | Princíp |
|---|---|
| Nájazd má čitateľnú príčinu: hráč klikne a vidí reťaz až k vlastnej akcii („zničil si konvoj Apexov, deň 160“) | Transparent depth, Emergent storytelling |
| Varovanie vopred, sila útočníkov, rozpis obrany a šanca sú viditeľné pred bojom | Player legibility; žiadne prepadnutie z ničoho |
| Hráč má tri zmysluplné voľby (pripraviť sa, zaplatiť, spojenci), každá s viditeľným dôsledkom | strategická vrstva, nie len „ďalší boj“ |
| Nikdy trvalé zničenie stavby, nikdy trvalá strata nájomníka | griefing safety, SP-first; nájazd je výzva, nie trest za hranie |
| Funguje, aj keď nikto nie je na svete kolónie (abstraktné vyhodnotenie) | „galaxia žije aj keď sa nepozerám“; engine simuluje iba načítané svety |
| Co-op 2–8: jeden výsledok na nájazd, sila sa škáluje podľa prítomných | SP-first, co-op compatible |
| < 1 ms na entitu, pevné stropy spawnov, nič per frame | Performance over features |
| Sily útočníkov, pravidlá spúšťača a čísla sú v JSON | Data-driven, modovateľnosť |
| Vlastný obsah (nájazdníci frakcií, holding objekt, neskôr turret) vyzerá ako vanilla | vision.md „Systémy aj obsah, vanilla-like“ |

---

## 2. Čo už existuje vo vanille a FU

Overené čítaním `C:\Users\rasti\sb_vanilla_unpacked` a `C:\Users\rasti\fu_unpacked` (2026-12-13). „Predpoklad“ = neoverené, treba test (sekcia 15).

### 2.1 Overené

| Čo | Kde | Čo z toho plynie |
|---|---|---|
| **Vanilla nemá nájazdy na kolónie.** Najbližší precedens je generovaný quest nájomníka `kill_npcs` („bandits ambushed me“), ktorý spawne skupinu nepriateľov na `spawnPoint` neďaleko | `quests/generated/templates/kill_npcs.questtemplate`, `quests/generated/pools/npcthreats.config` (bandit, cultist, ...) | tón a typy nepriateľov pri kolónii sú vanilla-známe; nájazd je nová mechanika, nie prepis |
| FU pridáva do tých istých poolov `furaider` („elite murderous mercenaries“) a `fuwastelandraider` | `quests/generated/pools/npcthreats.config.patch`, `npcs/mobs/furaider.npctype` (baseType `hostilefu`, výbava podľa variantov vrátane raketometov a granátometov) | FU má hotové „raider“ NPC; my ich nepatchujeme, iba sa nimi inšpirujeme alebo ich voliteľne použijeme v zostave |
| **Colony deed respawnuje mŕtvych nájomníkov**: `healthCheckFrequency` [1, 2] s, `healingStateDuration` [5, 10] s, potom `respawnTenants` | `objects/spawner/colonydeed/colonydeed.object` + `.lua` (`healthCheck`, `anyTenantsDead`, `healingTimer`) | smrť nájomníka v nájazde je vo vanille **dočasná**; nemusíme nič chrániť ani obnovovať |
| Strážni nájomníci existujú: `tenants/guards/guard*_<rasa>.tenant` (tier 1–4, tag `combat`), NPC typ `friendlyguardtenant` (baseType `friendlyguard`) | `tenants/guards/`, `npcs/tenants/friendlyguardtenant.npctype` | „stráže“ v rozpise obrany = nájomníci tohto typu; žiadny nový systém stráží |
| Obranné turrety: vanilla `standingturret` („Defense Turret“, `colonyTags: wired, combat`, `damageTeam: assistant`, `targetQueryRange` 35); FU `fu_turrets/` (gauss, laser, rocket, flame, tesla, crippler, vashta) s tým istým vzorom | `objects/wired/standingturret/`, `fu_unpacked/objects/wired/fu_turrets/*` | „turrety“ v rozpise obrany = tieto objekty podľa zoznamu v configu; vlastný turret je až v2.0+ |
| FU colony system 2: `colonydeedmk2`, `colonycore` (vyberá nájom z MK2 deedov v `wellRange` 128) | `fu_unpacked/objects/colonysystem2/` | kolónia v FU môže mať deedy MK2; počítame oba typy deedov |
| **Vlny cez stagehand**: `glitchmissionmanager` drží zoznam nepriateľov, spawnuje vlny na unique-id spawn bodoch (`world.spawnNpc(pos, rasa, typ, world.threatLevel(), seed, { scriptConfig })`, `world.spawnMonster`), efekt `beamin`, čaká `util.filter(wave, world.entityExists)`, `world.loadRegion(missionArea)` v `update`, rádio `queueRadioMessage` hráčom, hudba `playAltMusic` | `stagehands/mission/glitchmissionmanager.lua` | presne vzor pre `sb2_raid_director`; FU má vlastnú kópiu (`fu_unpacked/stagehands/mission/glitchmissionmanager.stagehand`) |
| `world.spawnStagehand(pos, typ, config)` je vanilla API, používa ho napr. `bgroup.lua` (`coordinator`), questy (`questmanager`) | `scripts/behavior/bgroup.lua`, `scripts/actions/quests.lua` | director sa spawne bez forku; mod to už robí pre `sb2_station_agent` |
| **Ochrana dlaždíc**: `world.setTileProtection(dungeonId, bool)`; `playerstationconsole` chráni `65535` (hráčom postavené dlaždice bez dungeonu), vanilla `shieldgenerator` prepína ochranu dungeonu, `bountymanager` chráni dungeon počas bounty | `objects/playerstation/playerstationconsole/playerstationconsole.lua:92`, `objects/wired/shieldgenerator/shieldgenerator.lua`, `stagehands/bountymanager.lua:464` | dočasná ochrana stavby počas nájazdu je vanilla mechanika, nie hack |

### 2.2 Predpoklady (overiť testom)

| # | Predpoklad | Prečo na ňom záleží | Ak neplatí |
|---|---|---|---|
| P1 | Hostile NPC (`hostile`, `hostilefu`) útočia aj na priateľských nájomníkov a turrety, nielen na hráča | živý nájazd bez hráča v dosahu | nájazdníci dostanú cieľ cez vlastný behavior uzol (sekcia 6.4) |
| P2 | Hostile NPC sa bez cieľa nepohnú k základni (túlajú sa) | potrebujeme pohyb k jadru holdingu | vlastný behavior uzol `sb2_raid_advance` (sekcia 6.4); glitch misia rieši to isté parametrom `moveLeft` v `scriptConfig` vlastných NPC typov |
| P3 | `world.setTileProtection(65535, true)` na planéte chráni hráčske dlaždice aj objekty pred projektilmi NPC, ale zároveň **blokuje aj hráčov** (kopanie, stavanie) a chráni aj prírodný terén mimo dungeonov | ochrana stavby počas nájazdu | engine riadok F10 (sekcia 7.2) |
| P4 | `world.callScriptedEntity(deedId, "isOccupied")` a dotaz na typ NPC (`world.npcType`) fungujú zo server kontextu objektu na tom istom svete | meranie obrany | počet deedov cez `world.objectQuery` podľa mena a stráží cez `world.npcQuery` + parameter `npcType` |
| P5 | Svet bez hráča sa nesimuluje; stagehand s `world.loadRegion` drží región načítaný iba kým je svet načítaný | rozhoduje o abstraktnom režime | potvrdzuje návrh, nič sa nemení |
| P6 | World skript (stagehand) nevie poslať správu priamo universe kontextu F2 | hlásenie výsledku živého nájazdu | výsledok ide cez prítomného hráča a player host (vzor `auto-stations.md` krok 3–4) |

---

## 3. Čo sa dá prepadnúť: holding

Nájazd mieri iba na **holding**: svet, ktorý hráč výslovne označil ako svoju kolóniu. Bez označenia sa nikdy nič neprepadne. To je aj súhlas („opt-in“) aj kotva pre meranie obrany.

| Pojem | Definícia |
|---|---|
| **Holding** | svet s objektom `sb2_colony_charter` (vlastný obsah: vlajka/listina kolónie, vanilla štýl, recept v tier 2) alebo, od 03 Player Trade Post, s objektom Trade Post Core. Jeden holding na svet. |
| Podmienka „hodný nájazdu“ | aspoň `min_deeds` (3) obsadených deedov (`colonydeed`, `colonydeedmk2`, FU tiny deedy podľa zoznamu v configu) do `holding_radius` (100 dlaždíc) od listiny |
| Vlastník | hráč, ktorý listinu položil (`owner_uuid`, meno pre UI); v co-ope je nepriateľstvo frakcie spoločné pre skupinku (sekcia 4.1) |
| Strop | `max_holdings` (8) v galaxii; ďalšia listina sa položí, ale povie „nezaregistrované: strop“ (žiadne ticho) |
| Druhy svetov | `CelestialWorld` (planéty, mesiace). Lode hráča (`ClientShipWorld`) a `playerstation` **nie** vo v1.0 (otvorená otázka 3); dočasné inštancie nikdy |
| Zrušenie | zničenie listiny = holding odregistrovaný, aktívny nájazd na ňom sa zruší bez efektu (`raid.cancelled`, dôvod `charter_removed`) |

Vypnutie: hráč môže listinu prepnúť na „neutrálna osada“ (holding ostáva pre Colony Demand 13, ale nie je terčom). Cena: frakcie ju neberú ako hráčsku moc, takže holding nedostáva bonusy, ktoré by neskôr pribudli (otvorená otázka 2). Nájazdy sú teda vždy vypínateľné bez odinštalovania modu.

NPC stanice (`auto-stations.md`, terminál `sb2_market`) **nie sú holdingy**. Ak je holding zároveň stanicou ekonomiky (hráč tam má obchodníka alebo neskôr Trade Post), výsledok nájazdu ovplyvní aj jej ceny (sekcia 8).

---

## 4. Spúšťač

### 4.1 Nepriateľstvo frakcie voči skupinke (`hostility`)

Denník udalostí **nie je vstupom rozhodnutí** (`event-log.md` sekcia 1, 6.1). Nájazd preto má vlastný malý stav `hostility[frakcia]` (0 … 1), ktorý dostáva explicitné vstupy od iných modulov v dennom kroku. Každý vstup nesie `n` záznamu v denníku, aby UI ukázalo reťaz.

| Vstup | Zdroj | Delta (config) | Dostupné od |
|---|---|---|---|
| Hráč vyriešil frakčnú zákazku proti F (`blockade_captain`, `war_raider`) | `sb2_bounty_effects` | +0.15 | v0.5 (25) |
| Hráč zničil/prepadol konvoj F (`convoy.lost` s `by_player`) | 06 Blockade Running / 14 Letters of Marque | +0.25 | v1.0 |
| Hráč pomohol obeti vo vojne s F (relief kontrakt 18, zákazka 02 v prospech nepriateľa F) | 18, 02 | +0.10 | v0.5 → v1.0 |
| Hráč má licenciu (14) proti F | 14 | +0.05 / deň, strop 0.5 | v1.0 |
| Odrazený nájazd F | tento modul | +0.10 (pomsta), ale cooldown, sekcia 4.3 | – |
| Zaplatené výkupné F | tento modul | −0.30 | – |
| Mier F s frakciou, ktorej hráč pomáhal (R1) | FIS | −0.20 | v0.1 |
| Denný decay | – | −0.02 / deň | – |

Ak existuje 05 Faction Standing, `hostility` sa **nahradí** čítaním záporného standingu (`max(0, −standing)`), aby nevznikli dve čísla pre to isté; tento modul potom iba posiela vlastné delty do standingu. Rozhodnutie pri implementácii podľa toho, čo bude hotové skôr (otvorená otázka 1). V co-ope je hostility **spoločné pre skupinku** (galaxia je jedna, frakcia nerozlišuje, kto z partie konvoj zničil); meno hráča ostáva v denníku.

### 4.2 Akcia frakcie `RAID(holding)`

Nájazd je akcia frakčnej AI, nie samostatný náhodný generátor. Vo v0.1 strome R1–R6 nie je; pribudne ako **utility akcia** (v0.5 vrstva), s personality váhou z v1.0:

```
eligible(F, H) =  hostility[F] >= raid_threshold (0.5)
              and system(H) v neighbourhood(F)            -- rovnaká definícia ako R4, influence 3.3
              and F nemá aktívny ani ohlásený nájazd
              and H nemá aktívny nájazd ani cooldown
              and globálne aktívnych nájazdov < max_active_raids (1)
score(F, H)   =  w_h * hostility[F]
              +  w_a * aggression[F] / aggression_cap
              +  w_w * (F vo vojne s frakciou, ktorej hráč pomohol ? 1 : 0)
              +  w_v * value(H)                            -- počet deedov / 10, strop 1
              +  w_x * extortion[F]                        -- predošlé výkupné, sekcia 8.3
              -  w_d * distance(F, H) / neighbour_distance
personality:  Aggressor ×1.5, Opportunist ×1.3 (a +w_v), Defender ×0.7, Trader ×0.6, Isolationist ×0.3
```

Ak najlepší `score ≥ raid_score_min`, frakcia ohlási nájazd na ten holding. Poradie: `score desc`, potom `faction_id`, `holding_id` (determinizmus ako FIS). Panel frakcie ukáže motiváciu ako pri iných akciách („RAID: nepriateľstvo 0.62, agresia 3/5, vojna s Floranmi“).

Kým utility vrstva neexistuje (prechodná implementácia), rovnaká podmienka a skóre bežia ako samostatný krok `sb2_raid_rules.dayTick` po FIS v dennom kroku. Výsledok je rovnaký, mení sa iba miesto.

### 4.3 Stropy a cooldowny (proti únave)

| Strop | Default | Dôvod |
|---|---|---|
| `max_active_raids` (ohlásené + bežiace) v galaxii | 1 | skupinka rieši jeden nájazd naraz |
| `holding_cooldown_days` po akomkoľvek výsledku | 10 (výhra), 7 (prehra), 14 (výkupné) | mockup „klid 10 dní“ |
| `faction_cooldown_days` | 5 | jedna frakcia neútočí denne |
| `min_days_between_raids` v galaxii | 3 | nájazd je udalosť, nie rutina |
| `new_holding_grace_days` | 5 | nová kolónia má čas sa postaviť |
| `grace_after_join_days` (nový hráč v co-ope) | 0 | rozhoduje skupina, nie jednotlivec |

Pri 30 min na ekonomický deň to znamená najviac jeden nájazd za ~1,5 h hrania a typicky menej, lebo spúšťa ho iba vlastné nepriateľstvo.

---

## 5. Varovanie

### 5.1 Časová os

| Fáza | Kedy | Čo sa deje |
|---|---|---|
| `declared` | denný krok dňa D | záznam v stave, `raid.declared` (s = 3) v denníku s príčinami, rádio správa všetkým online hráčom, kľúč zrkadla `r/<id>` |
| `warning` | D … D + `warning_days` (2, teda ~1 h hrania) | holding ukazuje banner, terminál a listina ukazujú rozpis; dá sa zaplatiť výkupné alebo požiadať spojencov |
| `due` | začiatok dňa D + 2 | ak je na svete holdingu hráč: odpočet `countdown_seconds` (60) a živý nájazd. Inak čaká okno |
| `window` | D + 2 … D + 2 + `window_days` (1) | príchod hráča na svet spustí živý nájazd po odpočte |
| `resolved` | výsledok živého nájazdu, alebo abstraktné vyhodnotenie v dennom kroku po konci okna | efekty v ďalšom dennom kroku (vzor bounty 3.4), `raid.repelled` / `raid.succeeded` |

Hráč tak vždy vie, kedy má byť doma, a nič sa nestane, kým sa nepozerá, bez šance zasiahnuť (2 dni varovania + 1 deň okna = 1,5 h hrania).

### 5.2 Čo hráč vidí (mockup `09_raid_warning`)

| Prvok | Obsah | Zdroj |
|---|---|---|
| Rádio a riadok v chate | „Apex chystá nájazd na kolóniu Gamma Base. Dôvod: zničený konvoj Apex (deň 160)“ | `raid.declared` + prvá príčina |
| Banner | „NÁJAZD APEX ZA 2 DNI • sila 3/5 • príčina v denníku“ | zrkadlo `r/<id>` |
| PREČO | max 3 riadky reťaze: posledné vstupy hostility s dňom + aktuálne nepriateľstvo frakcie | `cause_refs` → `event_log.causes` |
| ÚTOČNÍCI (odhad) | rozsahy podľa zostavy: „vojaci Apex 8–10, ťažký mech 1, veliteľ (boss) Major Kruul“ | `composition` + `sb2_raid_forces.config` |
| TVOJA OBRANA | turrety, stráže, hradby, co-op (pruhy s číslom), vek merania („zmerané pred 12 min“) | `defense_snapshot` (6.1) |
| Šanca na obranu | percento abstraktného vyhodnotenia (sekcia 7.3); pri živom nájazde ide o odhad, rozhodne boj | formula 7.3 |
| Výhra / Prehra | presné efekty z configu (sekcia 8) | config |
| Tlačidlá | Pripraviť (rozpis + čo pridať), Výkupné N px, Spojenci | sekcia 8.3, 8.4 |

Kde: záložka **Obrana** v termináli `sb2_market`, interakcia s listinou `sb2_colony_charter`, banner v HUD cez existujúci klientský skript (`sb2_merchant_client` / player host) iba počas `warning`/`window`. Zostava je **odhad s rozsahom**, nie presný počet: presné čísla určí škálovanie podľa prítomných hráčov v čase boja (sekcia 9).

---

## 6. Obrana

### 6.1 Meranie (`defense_snapshot`)

Listina `sb2_colony_charter` meria obranu **iba keď je svet načítaný**: pri `init`, pri interakcii a každých `snapshot_interval_seconds` (300) počas `warning`/`window`, inak raz za 30 min. Výsledok pošle host ceste (vzor auto staníc: objekt → prítomný hráč → player host → universe). Meranie je lacné (pár dotazov), nikdy per frame.

| Zložka | Ako sa meria | Váha v configu (príklad) | Strop |
|---|---|---|---|
| Turrety | `world.objectQuery(stred, holding_radius, { name = ... })` pre každý typ z `defense_objects` | `standingturret` 1.0, `fu_laserturret` 1.3, `fu_gaussturret` 1.5, `fu_rocketturret` 1.8 | 10 bodov |
| Stráže | `world.npcQuery` v okruhu, NPC typu `friendlyguardtenant` (a FU ekvivalenty zo zoznamu), × tier stráže (`npc.level` alebo tier z `.tenant`) | 1.0 × tier/2 | 8 bodov |
| Hradby | 8 lúčov `world.lineTileCollision` z bodov vo vzdialenosti `spawn_distance` (vľavo, vpravo, každá strana 4 výšky) k listine; podiel zablokovaných | 0–8 → 0–4 body | 4 body |
| Co-op | počet hráčov na svete holdingu v čase boja | 2.0 / hráč | – |
| Spojenci | sekcia 8.4 | podľa frakcie | 4 body |

`D = turrety + stráže + hradby + spojenci (+ co-op iba v živom nájazde)`. Rozpis je presne to, čo vidí hráč v pruhoch; žiadne skryté číslo.

Snapshot nesie `measured_day` a `measured_clock`. Ak je starší ako `snapshot_stale_days` (5), UI to povie („obrana nezmeraná 6 dní, navštív kolóniu“) a abstraktné vyhodnotenie berie snapshot so zrážkou `stale_penalty` (−20 %). Neznáma obrana nikdy nie je tichá nula.

### 6.2 Tlačidlo „Pripraviť“

Nemení čísla magicky. Otvorí rozpis s tým, čo by ktorú zložku posunulo („+1 turret = +1.3, šanca 64 % → 71 %“), nastaví hráčom waypoint na listinu a pri živom nájazde zavolá nájomníkov domov (vanilla deed to robí sám pri interakcii; ak to zo skriptu nejde, tlačidlo to len oznámi). Hĺbka je v tom, že hráč reálne stavia turrety a hradby, nie že klikne.

### 6.3 Čo obrana neznamená

Žiadny nový turret vo v1.0, žiadne náboje, žiadne opravy. Vlastný staničný turret (`roadmap.md` tabuľka itemov) je v2.0+ (sekcia 12) a príde ako ďalší riadok v `defense_objects`, nie ako nový systém.

### 6.4 Nájazdníci ako entity

- Vlastné NPC typy `sb2_raider_<frakcia>_<rola>` (`baseType: hostile`), rasa podľa `home_races` frakcie, výbava vanilla/FU podľa tieru, **bez zbraní s poškodením dlaždíc** (žiadne raketomety a granáty v poole, na rozdiel od `furaider`). To je prvá vrstva ochrany stavby.
- Pohyb k holdingu: `scriptConfig.sb2Raid = { target = pozícia listiny }` a malý behavior uzol `sb2_raid_advance` (ak hostile NPC nemá cieľ, ide k listine; keď vidí hráča, turret alebo stráž, bojuje ako vanilla). Platí P1/P2, overiť.
- `beamin` efekt pri spawne (ako glitch misia); `dropPools` podľa tieru, malé (nájazd nie je loot farma).
- Veliteľ: voliteľný boss z `docs/bosses.md`, v zostave iba odkaz `commander: "<boss_id>"`. Spawnuje sa v poslednej vlne a jeho smrť je podmienka výhry; loot, schopnosti a sila sú v bosses docu.

---

## 7. Priebeh nájazdu

### 7.1 Živý nájazd (hráč je na svete)

Riadi ho stagehand `sb2_raid_director` spawnutý pri listine (vzor `glitchmissionmanager`):

1. Odpočet 60 s s rádiom a hudbou (`playAltMusic`); listina bliká.
2. `world.setTileProtection` (sekcia 7.2), `world.loadRegion(oblasť holdingu)` počas boja.
3. Vlny podľa zostavy (default 3), každá spawne jednotky po jednej každých 0,5 s na dvoch spawn bodoch v `spawn_distance` (60–90 dlaždíc) vľavo/vpravo od listiny na povrchu (`world.lineTileCollisionPoint` zhora), mimo chráneného obdĺžnika a nie bližšie než 30 dlaždíc od hráča. Ďalšia vlna príde, keď živých klesne pod 30 % alebo po `wave_interval_seconds` (90).
4. **Integrita holdingu** (abstraktné číslo 100, nie HP objektu): každú sekundu `−1` za každého nájazdníka v okruhu `core_radius` (12) od listiny, ktorého nikto nezastavil. Listina je nezničiteľná (`smashable: false`, chránená).
5. **Výhra**: všetky vlny (aj veliteľ) mŕtve, integrita > 0. **Prehra**: integrita 0 alebo `max_duration_seconds` (600) s nájazdníkmi nažive pri jadre.
6. Koniec: ochrana dlaždíc sa vráti do pôvodného stavu, zvyšní nájazdníci sa odtransportujú (`beamout`), director pošle výsledok cez prítomného hráča (P6) a despawne sa.

Ak všetci hráči počas boja opustia svet, director si uloží stav do `storage` a svet sa uspí. Pri ďalšom načítaní v okne pokračuje; po okne universe host vyhodnotí abstraktne s **aktuálnou** zostávajúcou silou (odchod nič nezachráni ani nepokazí navyše).

### 7.2 Ochrana stavby a nájomníkov (griefing safety)

| Pravidlo | Ako | Stav |
|---|---|---|
| Stavba sa nikdy natrvalo nezničí | (a) zbrane nájazdníkov bez poškodenia dlaždíc; (b) počas boja `world.setTileProtection(65535, true)` a ochrana dungeonu listiny; (c) po boji návrat pôvodného stavu, aj po páde/reloade (director drží `storage.protection_restore`) | (b) vanilla API overené, dopad P3 overiť |
| Nájomníci sa nestratia | vanilla deed ich respawnuje za 5–10 s (overené); nájazd ich nikdy neevikuje ani nemení deed | overené |
| Žiadna strata itemov z truhiel | nájazd nemá prístup ku kontajnerom; „ukradnuté zásoby“ v prehre sú abstraktný efekt (sekcia 8.2) | – |
| Hráč nie je zamknutý | ochrana (b) blokuje aj kopanie hráča len počas boja (max 10 min); UI to povie pri odpočte | P3 |
| Nájazd sa dá vypnúť | listina „neutrálna osada“ (sekcia 3) alebo admin `enabled: false` v configu | – |

**Engine kandidát F10** (nový riadok pre `docs/engine-fork.md` sekciu 3, rozhodne lead): ochrana dlaždíc s filtrom zdroja, napr. `world.setTileProtection(dungeonId, true, { allow = ["player"] })`, aby hráči mohli počas nájazdu opravovať a stavať a NPC/monštrá nie. Bez F10 platí (b) so zámkom pre všetkých; F10 je zlepšenie, nie podmienka.

### 7.3 Abstraktné vyhodnotenie (nikto nebol pri tom)

V dennom kroku po konci okna, deterministicky:

```
A      = sila útoku v bodoch (zostava, bez co-op škálovania)
D      = defense_snapshot bez co-op zložky, × (1 - stale_penalty ak je starý), + spojenci
p_win  = clamp(1 / (1 + exp(-(D - A) / k)), p_min, p_max)       -- k = 3, p_min 0.05, p_max 0.95
roll   = sb2_prng.unit(world_seed, "raid", raid_id)              -- rovnaký výsledok v co-ope aj pri opakovaní
výsledok = roll < p_win ? repelled : succeeded
```

Percento v UI je presne `p_win` (čestná šanca, nie dekorácia). Hráčska prítomnosť je výhoda (co-op zložka a vlastný boj), takže živý nájazd je zámerne lepšia voľba než nechať to na kocky.

---

## 8. Výsledky

Efekty sa aplikujú v ďalšom dennom kroku, cez rovnaké `external` rozhranie FIS ako bounty (`bounty-integration.md` 3.4, 4.7). FIS ostáva jediný zapisovateľ `faction_state`; ceny idú cez regional event a hook-inbox DPS.

### 8.1 Výhra (`raid.repelled`)

| Efekt | Default |
|---|---|
| Agresia útočníka | −1 |
| Vplyv útočníka na staniciach do `neighbour_distance` od holdingu | −0.05 |
| `hostility[F]` | +0.10 (pomsta), ale `holding_cooldown_days` 10 |
| Loot | drop veliteľa (bosses doc) + malý `raid_reward_pool` na listine (pixely a materiály tieru, vanilla pásmo) |
| Cena | ak je holding stanica: `raid_repelled` −5 % na 3 dni („−5 % odrazený nájazd“) |

### 8.2 Prehra (`raid.succeeded`)

| Efekt | Default |
|---|---|
| Vplyv útočníka v okolí | +0.05 |
| Cena v holdingu (ak je stanicou) | regional event `raid_<frakcia>` +20 % na 5 dní, dôvod „+20 % vyplienené Apexmi“ |
| „Strata zásob“ | abstraktná: ak existuje 13 Colony Demand, dopyt kolónie sa na 5 dní zdvojnásobí (kolónia potrebuje doplniť zásoby); inak iba cena |
| `hostility[F]` | −0.15 (frakcia je „uspokojená“) |
| Stavba, nájomníci, truhly | **bez zmeny** (sekcia 7.2) |

### 8.3 Výkupné

- Cena: `ransom_base` (500 px) × sila (1–5) × (1 + 0.5 × `ransom_count[F]`), zaokrúhlené; mockup „2 000 px“.
- Platí jeden hráč (klient `player.consumeCurrency("money", n)`, potom správa `sb2.host.raidRansom` → universe; trust-based, ako bounty). Ak spotreba zlyhá, nič sa neodošle.
- Efekt: nájazd `cancelled` (dôvod `ransom`), `hostility[F]` −0.30, vplyv F v okolí +0.02 (tribút ho posilní), `ransom_count[F]` +1 a `extortion[F]` +0.2 s decayom 30 dní, takže **ďalší nájazd F je pravdepodobnejší a drahší**. Danegeld je voľba so zreteľnou cenou, nie únik zadarmo.

### 8.4 Spojenci

- Ponúkajú sa frakcie, ktoré sú s útočníkom vo vojne, alebo (s 05) majú voči skupinke standing ≥ `ally_standing_min`. Bez takej frakcie je tlačidlo neaktívne s dôvodom.
- Cena: standing u spojenca −X (s 05) alebo pixely (bez 05); spojenec si to pamätá v denníku.
- Efekt: abstraktne `+ally_bonus` (2–4 body podľa vplyvu spojenca v okolí); v živom nájazde navyše `ally_squad` (2 NPC rasy spojenca, `friendlyguard` typ, rovnaký spawn mechanizmus s tímom hráča) v druhej vlne.
- Výhra so spojencom pridá vplyv spojenca v okolí +0.03 (spojenectvo má politický efekt).

### 8.5 Denník udalostí (typy pre register `sb2_event_types.config`)

| Typ | s | Parametre | Príčiny |
|---|---|---|---|
| `raid.declared` | 3 | `raid`, `faction`, `holding`, `due`, `strength` | posledné 3 vstupy hostility (`cause_refs`) |
| `raid.ransom_paid` | 3 | `raid`, `faction`, `amount`, `player` | `raid.declared` |
| `raid.allies_called` | 2 | `raid`, `ally`, `player` | `raid.declared` |
| `raid.repelled` / `raid.succeeded` | 3 | `raid`, `faction`, `holding`, `mode` (`live`/`abstract`), `p_win` | `raid.declared` |
| `raid.cancelled` | 2 | `raid`, `reason` (`charter_removed`, `peace`, `faction_gone`, `admin`) | `raid.declared` |

---

## 9. Co-op škálovanie

| Situácia | Pravidlo |
|---|---|
| Sila živého nájazdu | rozpočet jednotiek × (1 + 0.5 × (prítomní hráči − 1)), počítané pri štarte odpočtu; hráč, ktorý príde počas boja, zvýši ďalšie vlny, nie bežiacu |
| Strop živých nájazdníkov | `alive_cap` 12 + 2 na ďalšieho hráča, max 20 |
| Kto môže platiť výkupné / volať spojencov | ktorýkoľvek člen skupinky; prvá akcia platí, ďalšie dostanú „už vyriešené hráčom X“ (vzor bounty 3.6) |
| Holding iného hráča | rovnako prepadnuteľný, rovnako brániteľný ktorýmkoľvek členom; nepriateľstvo je spoločné |
| Dvaja hráči na svete pri `due` | jeden director (unique id `sb2_raid_director_<raid_id>`), `world.loadUniqueEntity` pred spawnom; duplicitu engine odmietne |
| Výsledok hlásia dvaja klienti | universe host je idempotentný podľa `raid_id`, druhý `duplicate` |
| Vanilla klient bez F4 | banner a záložka idú request cestou (`sb2.host.raidStatus`) |

---

## 10. Dátové štruktúry

Všetko perzistentné má `schema_version`, migrácie cez `sb2_migrations` s backupom, ako ostatné stavy.

### 10.1 Config `mod/configs/sb2_raids.config`

```json
{
  "schema_version": 1,
  "enabled": true,
  "holding": { "charter_objects": ["sb2_colony_charter"], "deed_objects": ["colonydeed", "colonydeedmk2", "fucolonydeed"],
               "min_deeds": 3, "holding_radius": 100, "max_holdings": 8, "allowed_world_kinds": ["CelestialWorld"] },
  "trigger": { "raid_threshold": 0.5, "raid_score_min": 0.6, "hostility_decay": 0.02,
               "weights": { "w_h": 1.0, "w_a": 0.5, "w_w": 0.4, "w_v": 0.3, "w_x": 0.5, "w_d": 0.3 },
               "personality": { "Aggressor": 1.5, "Opportunist": 1.3, "Defender": 0.7, "Trader": 0.6, "Isolationist": 0.3 },
               "inputs": { "bounty_contract": 0.15, "convoy_destroyed": 0.25, "helped_enemy": 0.10, "marque_per_day": 0.05,
                           "raid_repelled": 0.10, "ransom_paid": -0.30, "peace": -0.20 } },
  "limits": { "max_active_raids": 1, "faction_cooldown_days": 5, "min_days_between_raids": 3, "new_holding_grace_days": 5,
              "holding_cooldown_days": { "repelled": 10, "succeeded": 7, "ransom": 14 } },
  "timeline": { "warning_days": 2, "window_days": 1, "countdown_seconds": 60 },
  "defense": { "snapshot_interval_seconds": 300, "snapshot_stale_days": 5, "stale_penalty": 0.2,
               "defense_objects": { "standingturret": 1.0, "fu_laserturret": 1.3, "fu_gaussturret": 1.5, "fu_rocketturret": 1.8 },
               "guard_npc_types": ["friendlyguardtenant"], "caps": { "turrets": 10, "guards": 8, "walls": 4, "allies": 4 },
               "wall_rays": 8, "coop_per_player": 2.0 },
  "battle": { "waves": 3, "spawn_distance": [60, 90], "min_player_distance": 30, "wave_interval_seconds": 90,
              "next_wave_alive_fraction": 0.3, "core_radius": 12, "integrity": 100, "max_duration_seconds": 600,
              "alive_cap": 12, "alive_cap_per_player": 2, "alive_cap_max": 20, "spawn_interval_seconds": 0.5,
              "coop_scale_per_player": 0.5, "director_update_delta": 10 },
  "resolve": { "k": 3.0, "p_min": 0.05, "p_max": 0.95 },
  "outcomes": {
    "repelled":  { "aggression": -1, "influence_attacker": -0.05, "price_label": "raid_repelled", "price_magnitude": -0.05, "price_days": 3, "reward_pool": "sb2_raid_reward" },
    "succeeded": { "influence_attacker": 0.05, "price_label": "raid_<faction>", "price_magnitude": 0.20, "price_days": 5, "colony_demand_mult": 2.0, "hostility": -0.15 },
    "ransom":    { "base": 500, "count_mult": 0.5, "influence_attacker": 0.02, "extortion": 0.2, "extortion_decay_days": 30 },
    "allies":    { "ally_standing_min": 0.3, "ally_bonus": [2, 4], "ally_squad": 2, "influence_ally_on_win": 0.03 }
  },
  "caps": { "state_max_bytes": 32768, "resolved_ring": 64 }
}
```

### 10.2 Sily frakcií `mod/configs/sb2_raid_forces.config`

```json
{
  "schema_version": 1,
  "strength_points": { "1": 6, "2": 9, "3": 13, "4": 18, "5": 24 },
  "factions": {
    "apex": {
      "roles": {
        "grunt":  { "npc_type": "sb2_raider_apex_grunt",  "species": "apex", "points": 1 },
        "heavy":  { "npc_type": "sb2_raider_apex_heavy",  "species": "apex", "points": 3, "min_strength": 3 },
        "mech":   { "monster": "sb2_raider_apex_walker",  "points": 5, "min_strength": 4 }
      },
      "commander": { "boss_id": "<id z docs/bosses.md>", "min_strength": 4 },
      "label_key": "raid.forces.apex"
    }
  },
  "fallback": { "roles": { "grunt": { "npc_type": "bandit", "species": "human", "points": 1 } } }
}
```

Zostava = rozpočet bodov podľa sily, plnený deterministicky (`sb2_prng`, `raid_id`) z rolí, ktorých `min_strength` je splnený; veliteľ zaberá zvyšok rozpočtu poslednej vlny. Frakcia bez záznamu použije `fallback` (vanilla `bandit`) s warn raz. Úroveň NPC = `world.threatLevel()` sveta holdingu (vanilla/FU pásmo, nič OP). Extension mod pridá frakciu JSON patchom.

### 10.3 Universe stav `sb2_raid_state` (schema 1)

Mod storage, rovnaký backend ako `sb2_faction_state`, strop 32 KiB.

```json
{
  "schema_version": 1,
  "next_raid_seq": 4,
  "holdings": {
    "CelestialWorld_120_455_7_3": { "name": "Gamma Base", "owner_uuid": "…", "owner_name": "…", "mode": "raidable",
      "system_key": "system_120_455_7", "registered_day": 150, "deeds": 5, "station_id": null, "cooldown_until": 0,
      "snapshot": { "measured_day": 161, "turrets": 3.8, "guards": 2.0, "walls": 1.5, "players": 0 } }
  },
  "hostility": { "apex": { "value": 0.62, "refs": [1840, 1902, 1911], "last_day": 160 } },
  "extortion": { "apex": { "value": 0.0, "ransom_count": 0 } },
  "raids": {
    "rd_0003": { "faction": "apex", "holding": "CelestialWorld_120_455_7_3", "strength": 3, "commander": null,
                 "declared_day": 160, "due_day": 162, "window_end_day": 163, "status": "warning",
                 "composition": { "grunt": [8, 10], "heavy": [1, 1] }, "allies": null,
                 "cause_refs": [1911, 1902, 1840], "log_n": 1915, "result": null }
  },
  "pending_effects": [],
  "resolved": ["rd_0001", "rd_0002"],
  "faction_cooldowns": { "apex": 0 },
  "last_raid_day": 150,
  "migration_history": []
}
```

`status`: `warning` → `due` → `live` | `resolved` | `cancelled`. `cause_refs` sú `n` denníka (iba pre UI, nie pre rozhodnutia).

### 10.4 Director storage (world, stagehand)

`{ "schema_version": 1, "raid_id", "wave", "spawned": [entityId…], "integrity", "started_clock", "protection_restore": { "65535": false, "<dungeonId>": false }, "players_at_start" }`. Neznáma verzia = director sa nespustí, obnoví ochranu podľa `protection_restore`, ak sa dá prečítať, a nahlási `director_failed`.

### 10.5 Správy (protokol v1)

| Správa | Smer | Telo |
|---|---|---|
| `sb2.host.holdingRegister` / `sb2.universe.holdingRegister` | listina → hráč → universe | `{ v, world_id, name, owner_uuid, mode, deeds, snapshot }` |
| `sb2.host.holdingSnapshot` | listina → hráč → universe | `{ v, world_id, snapshot }` (throttle 300 s) |
| `sb2.host.raidStatus` | panel → host | `{ v, raid_id? }` → stav, rozpis, šanca |
| `sb2.host.raidRansom` / `raidAllies` | panel → host → universe | `{ v, raid_id, player, amount? , ally? }` |
| `sb2.host.raidResult` | director → hráč → universe | `{ v, raid_id, result, integrity, killed, duration, players }` |

### 10.6 Zrkadlo (F4) a i18n

- Kľúče `r/<raid_id>` (iba `warning`/`due`/`live`, ~300 B) a `h/<holding_id>` (meno, mód, snapshot, ~200 B); pri 8 holdingoch < 3 KB.
- i18n: `raid.*` (banner, rozpis, tlačidlá, dôvody zrušenia), `reason.raid_repelled`, `reason.raid_<faction>` cez jeden kľúč s parametrom frakcie, `event.raid.*`, `raid.forces.<frakcia>`; vo všetkých troch balíkoch (existujúci test).

---

## 11. Výkon (< 1 ms)

| Miesto | Frekvencia | Cena |
|---|---|---|
| `sb2_raid_rules.dayTick` | raz za ekonomický deň | O(F × H) ≤ 10 × 8 skóre + O(raids) |
| Abstraktné vyhodnotenie | raz za nájazd | jeden exp + PRNG |
| Meranie obrany (listina) | init, interakcia, 300 s počas varovania, inak 30 min | 1 objectQuery na typ turretu (≤ 10), 1 npcQuery, 8 raycastov: ~desiatky µs až 0,3 ms, mimo ticku entít |
| Director | `scriptDelta` 10 (6×/s) | filter živých (≤ 20), 1× za sekundu `entityQuery` v `core_radius`; spawn max 1 jednotka / 0,5 s |
| Nájazdníci | vanilla NPC AI | strop 20 živých; to je pod hustotou bežného dungeonu |
| Listina mimo nájazdu | žiadny update (`scriptDelta` 0 mimo varovania) | 0 |
| Úložisko | flush s denným flushom | ≤ 32 KiB |

Strop 20 živých NPC je tvrdý (config validovaný ≤ 24). Nad ním sa ďalšie jednotky nespawnujú, pridajú sa do ďalšej vlny.

---

## 12. Rozsah verzií (strih proti scope creepu)

Pravidlo: nájazd **nepridáva nový combat**. Používa vanilla NPC, vanilla/FU turrety, vanilla deedy. Všetko nové je dátový stav, jeden stagehand, jedna listina a pár NPC typov.

| Fáza | Verzia | Obsah | Závisí na |
|---|---|---|---|
| **A – „Hrozba“** | v1.0 | holding (listina), hostility so vstupmi z 25 a 06/14, akcia RAID (utility + personality), varovanie, rozpis obrany (turrety, stráže, hradby), abstraktné vyhodnotenie, výkupné, výsledky na vplyv/ceny/denník, zrkadlo | utility AI (v0.5), Event Log, 25 Bounty, F2, F4 |
| **B – „Boj“** | v1.0 (po A, môže sa odložiť bez straty A) | `sb2_raid_director`, živý nájazd, 3 vlny, integrita, ochrana dlaždíc, NPC typy `sb2_raider_*` pre 7 vanilla frakcií, co-op škálovanie | A, in-game overenie P1–P3 |
| C – „Veliteľ a spojenci“ | v2.0+ | boss-veliteľ z `docs/bosses.md`, spojenci (abstraktne + squad), mech/walker rola | B, 05 Standing, bosses |
| D – „Opevnenie“ | v2.0+ | vlastný staničný turret (roadmap), F10 filter ochrany, holding na `playerstation`, pamäť frakcie (opakované nájazdy, pomsta za odrazený), väzba na 13 Colony Demand v plnej verzii | C, F10, inter-faction memory |

Mimo rozsahu vo všetkých fázach: obliehacie stroje ničiace stavby, trvalé straty, únos nájomníkov, nájazdy na lode hráča počas letu, viac nájazdov naraz, nájazd ako PvP, nastaviteľná obtiažnosť mimo configu. Ak by sa fáza B ukázala príliš drahá, **A sama dáva hodnotu** (čitateľná hrozba, voľba výkupného, obrana ako číslo), čo je rovnaká stratégia ako 18 Siege (najprv čísla, potom combat).

---

## 13. Zlyhania a edge cases

| Prípad | Správanie | Trieda |
|---|---|---|
| `sb2_raid_state` neznámej verzie alebo poškodený | fail-closed: nájazdy vypnuté pre session, stav sa neprepíše, error; ekonomika a FIS bežia | P1 |
| Config nevalidný (strop > 24, chýbajúca frakcia v `fallback`) | nájazdy sa nespustia, jasná chyba s názvom poľa | P1 |
| Director spadne počas boja | `pcall` okolo vĺn; pri chybe: obnov ochranu z `protection_restore`, `beamout` nájazdníkov, výsledok `director_failed` → nájazd sa vyhodnotí abstraktne s pôvodnou silou, error v logu | P1 |
| Hra spadne počas boja (ochrana ostala zapnutá) | listina pri `init` skontroluje `protection_restore` v svetovej property `sb2_raid_protect` a ochranu vráti; nikdy neostane zamknutý svet | P0 ak by zlyhalo |
| Listina zničená počas varovania / boja | `cancelled` (`charter_removed`), director končí bez efektu | – |
| Frakcia zanikla alebo uzavrela mier s frakciou, ktorej hráč pomáhal | `cancelled` (`faction_gone` / `peace`) v dennom kroku | – |
| Nikto nikdy neprišiel, snapshot chýba úplne | abstraktne s `D = 0` a hláškou „obrana nikdy nezmeraná“ (to sa stane iba pri listine, ktorá nikdy nebola načítaná, prakticky nemožné) | – |
| Catch-up po neaktivite cez celé okno | abstraktné vyhodnotenie v prvom simulovanom dni po okne; nový nájazd sa počas catch-upu **neohlási** (hráč by nemal varovanie) | – |
| Hráč na svete, ale v inej časti planéty (> `holding_radius`) | živý nájazd beží, director drží región; hráč dostane waypoint | – |
| Spawn bod nenájdený (holding v jaskyni, úzky svet) | skúsi 4 alternatívy; ak nič, spawn na okraji `holding_radius` s `beamin`; ak ani to, abstraktne | P2 |
| Hráč zabije nájazdníkov z lode/teleportu (cheese) | povolené, je to vanilla combat; výsledok rozhoduje integrita a vlny | – |
| Výkupné a výsledok v ten istý deň | výkupné prijaté iba v `warning`/`window` pred štartom odpočtu; potom `rejected: too_late` | – |
| `consumeCurrency` prešlo, správa sa stratila | outbox s opakovaním, server idempotentný podľa `raid_id`; ak nájazd medzitým skončil, peniaze sa vrátia (`player.giveItem` money pri ďalšom kontakte) a hlásenie v logu | P1 |
| FU update premenuje turret alebo deed | neznáme meno v configu = warn raz, váha 0; nič nepadá | P3 |
| Holding je stanica ekonomiky | ceny cez hook-inbox ako pri blokáde; inak iba vplyv v okolí | – |

---

## 14. Otvorené otázky pre autora

**Rozhodnutia autora (2026-12-13): prijaté navrhnuté odpovede.** Kde návrh nemal jednoznačnú odpoveď, je doplnená voľba pri prijatí (označené *); autor ju môže zmeniť.

| # | Rozhodnutie |
|---|---|
| 1 | vlastné nepriateľstvo `hostility[frakcia]` hneď, zlúčiť s 05 Standing, keď vznikne |
| 2 | neutrálna osada* nestráca nič okrem odmien viazaných na nájazdy (kořisť veliteľa, bonus vplyvu za obranu) |
| 3 | hráčske lode a `playerstation` až vo fáze D |
| 4 | fáza B stačí so zámkom dlaždíc aj pre hráčov (max 10 min); F10 je vylepšenie pre fázu D, nie podmienka |
| 5 | systémový trest stačí; opt-in „sklad kolónie“ až vo fáze D |
| 6 | 1 nájazd naraz, min. 3 dni medzi nájazdmi |
| 7 | boss-veliteľ až vo fáze C |
| 8 | áno, fázy A+B do v1.0 (roadmapa upravená) |
| 9 | áno*, odrazený nájazd mierne zvýši nepriateľstvo (pomsta), so stropom |

Pôvodné znenie otázok:


1. **Hostility vs. Standing (05)**: vlastné číslo nepriateľstva v tomto module (návrh pre fázu A), alebo počkať na 05 a čítať záporný standing? Odporúčanie: vlastné číslo, pri 05 zlúčiť.
2. **Opt-in cez listinu**: súhlasíš, že prepadnúť sa dá iba svet s `sb2_colony_charter` (alebo Trade Post Core) a že ho hráč môže prepnúť na „neutrálnu osadu“? Má neutrálna osada niečo stratiť, alebo je to čistý vypínač?
3. **Lode a `playerstation`**: nechať mimo do fázy D (návrh), alebo chceš nájazdy aj na hráčsku vesmírnu stanicu skôr?
4. **Ochrana dlaždíc**: stačí vo fáze B zámok pre všetkých (aj hráčov) na max 10 min, alebo je F10 (filter zdroja) podmienka pred fázou B?
5. **Prehra bez trestu na stavbe**: je abstraktný trest (vplyv, ceny, dopyt kolónie) dosť citeľný, alebo chceš „stratu zásob“ z vyhradenej truhly (opt-in sklad kolónie) vo fáze D?
6. **Frekvencia**: `max_active_raids` 1 a minimálne 3 dni medzi nájazdmi (~1,5 h hrania) – vyhovuje skupinke, alebo chcete hustejšie?
7. **Veliteľ**: má byť boss-veliteľ už vo fáze B pri sile 4–5 (ak bude `docs/bosses.md` mať vhodného bossa), alebo striktne až vo fáze C?
8. **Verzia**: presunúť fázy A+B do v1.0 (návrh tohto docu), alebo ostať pri roadmape (celé 08 vo v2.0+)?
9. **Pomsta za odrazený nájazd** (+0.10 hostility): ponechať (eskalácia, príbeh), alebo výhra má nepriateľstvo iba znižovať?

---

## 15. Test plan

### 15.1 Unit testy (`mod/tests/sb2_raids_test.lua`, Lua 5.1/5.3/5.4)

1. Config: platný prejde; `alive_cap_max` > 24, chýbajúci `fallback`, záporné váhy = chyba s názvom poľa.
2. Hostility: vstupy z fixture (bounty contract, convoy destroyed) zvýšia hodnotu, `refs` drží max 3 posledné `n`, decay a strop 1.0.
3. Spúšťač: pod prahom nič; nad prahom a v susedstve `RAID`; cooldown holdingu, frakcie a galaxie blokuje; `new_holding_grace_days`; determinizmus (rovnaký vstup = rovnaký `raid_id`, holding a zostava).
4. Personality: Isolationist s rovnakým vstupom neohlási, Aggressor áno.
5. Časová os: `warning` → `due` → (bez `raidResult`) abstraktné vyhodnotenie po `window_end_day`; s `raidResult` v okne živý výsledok, abstraktné sa nespustí.
6. Abstraktné: `p_win` podľa formuly, `p_min`/`p_max`, stale penalty; rovnaký `raid_id` a seed = rovnaký výsledok.
7. Výkupné: cena rastie s `ransom_count`, `extortion` zvýši skóre ďalšieho nájazdu, `too_late` po štarte; idempotencia.
8. Efekty: výhra/prehra/výkupné vytvoria správne `external` pre FIS a regional event iba pre holding so `station_id`.
9. Zostava: rozpočet bodov podľa sily, `min_strength` rolí, `fallback` pre neznámu frakciu s warn.
10. Catch-up: preskočené okno sa vyhodnotí; nový nájazd sa počas catch-upu neohlási.
11. Fail-closed: neznáma `schema_version` stavu = vypnuté, backend bez zápisu.
12. Denník: všetky `raid.*` typy sú v registri a majú `event.raid.*` v en/sk/cs.

### 15.2 In-game (autor, fork build v `C:\Users\rasti\sb2_engine`, hra pred inštaláciou vypnutá)

1. **Predpoklady P1–P4** (pred fázou B, admin svet): spawnuť `bandit` pri kolónii s 2 strážami a `standingturret` bez hráča v dosahu; pozorovať, či útočia na nájomníkov/turret a či sa pohnú k základni. `world.setTileProtection(65535, true)` cez debug: výbuch granátu NPC nepoškodí stavbu, hráč nevie kopať, po vypnutí všetko späť.
2. Listina: položiť v kolónii s 3+ deedmi → registrácia v termináli, rozpis obrany sedí s počtom turretov a stráží; postaviť hradbu a skontrolovať, že sa zmenil počet zablokovaných lúčov.
3. Admin „Force raid“ (terminál): banner, rádio, záložka Obrana so šancou a príčinou; klik na príčinu skočí do denníka.
4. Abstraktne: odísť z planéty na 3 ekonomické dni → výsledok podľa šance, efekty v termináli (cena, vplyv), stavba nedotknutá.
5. Výkupné: zaplatiť, pixely ubudli raz, nájazd zrušený, ďalší „Force raid“ ukáže vyššiu cenu.
6. Živý nájazd (fáza B): byť na svete pri `due`, odpočet, 3 vlny, integrita klesá pri listine, po výhre loot a ochrana dlaždíc vypnutá; po prehre (nechať nájazdníkov pri listine) efekty a nič nezničené, nájomníci respawnutí.
7. Pád počas boja: ukončiť hru počas nájazdu, znovu načítať → ochrana dlaždíc vrátená, nájazd pokračuje alebo sa vyhodnotí abstraktne.
8. Co-op (2+ hráči): obaja na svete → väčšia vlna, jeden director, jeden výsledok; druhý hráč, ktorý skúsi výkupné po prvom, dostane „už vyriešené“.
9. Výkon: debug overlay počas boja s 20 nájazdníkmi, TPS ≥ 55; log bez warningov o čase ticku; `python3 tools/local_dev.py results` zapíše veľkosť `sb2_raid_state`.

---

## 16. Kto čo vlastní (prehľad pre systems-coder)

| Modul / súbor | Kontext | Úloha | Fáza |
|---|---|---|---|
| `sb2_raid_config.lua` | čistý | načítanie a validácia oboch configov | A |
| `sb2_raid_state.lua` | čistý | schéma, migrácie, stropy, holdingy, hostility | A |
| `sb2_raid_rules.lua` | čistý | spúšťač, skóre, časová os, abstraktné vyhodnotenie, efekty → `external` | A |
| `sb2_raid_forces.lua` | čistý | zostava z rozpočtu bodov | A |
| `objects/sb2_colony_charter/` | objekt (server) | registrácia, meranie obrany, obnova ochrany po páde | A |
| `stagehands/sb2_raid_director` | world (server) | vlny, integrita, ochrana, výsledok | B |
| `npcs/sb2_raider_*` + behavior `sb2_raid_advance` | NPC | nájazdníci frakcií | B |
| `sb2_economy_day`, `sb2_faction_rules`, `sb2_mirror`, protokol hosta | rozšírenia | krok nájazdov po FIS, `external`, kľúče `r/`, `h/`, správy 10.5 | A |
| terminál `sb2_market` | UI | záložka Obrana | A |

Engine: fázy A a B nepotrebujú novú C++ funkciu (vanilla API + F2/F4 + mod storage). Kandidát F10 (filter ochrany dlaždíc) je zlepšenie pre fázu D, riadok do `docs/engine-fork.md` pridá lead.

---

## Status

- **Verzia**: v1 draft
- **Dátum**: 2026-12-13
- **Fáza**: Design, bez kódu
- **Cieľová release**: návrh A+B vo v1.0, C+D vo v2.0+ (roadmapa dnes: celé 08 vo v2.0+, otvorená otázka 8)
- **Závislosti**: FIS + utility AI (v0.5), personality (v1.0), Event Log, 25 Bounty (vstupy hostility), 06/14 (`convoy.lost`), F2 universe tick, F4 zrkadlo, mod storage; voliteľne 05 Standing, 13 Colony Demand, `docs/bosses.md`
- **Súvisiace docs**: `docs/roadmap.md`, `docs/planned-features-analysis.md` (08, 18), `docs/influence-system.md`, `docs/bounty-integration.md`, `docs/event-log.md`, `docs/economy-system.md`, `docs/coop-mirror.md`, `docs/engine-fork.md`, `docs/auto-stations.md`, `docs/bosses.md`
