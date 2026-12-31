# Bossovia – Design Document (návrat beta bossov + bossovia viazaní na systémy)

> **Stav:** design v1 draft (2026-12-13); summon bossovia v0.5 implementovaní, viď sekcia 11. Vznikol z rozhodnutia autora vo `docs/vision.md` („Systémy aj obsah, vanilla-like“, 2026-12-13): mod robí aj vlastný obsah, v štýle a sile vanilla/FU, prednostne naviazaný na systémy modu. Autor chce späť bossov z beta éry a bossov spätých so systémami (frakcie, bounty, nájazdy, denník udalostí).

Súvisiace: `docs/bounty-integration.md` (zákazky, report, efekty cez FIS, sekcia 11), `docs/event-log.md` (formát udalostí, register typov), `docs/influence-system.md` (vplyv, vojny, R1–R6), `docs/engine-fork.md` (sekcia 3), `docs/raids.md` (píše sa paralelne, nájazdy; tu iba rozhranie), `prototypes/visual-mockup/09_raid_warning.png` (boss ako veliteľ nájazdu „Major Kruul“).

## Out of scope tohto dokumentu
- Mechanika nájazdov (spúšťač, sila, obrana kolónie). To je `docs/raids.md`; tu je iba to, ako nájazd dostane veliteľa-bossa a čo sa stane po jeho porážke.
- Vesmírny combat a lodné bossy (flagship ako loď). v1.0 combat má vlastný doc; tu je iba rezervované miesto.
- Zmena existujúcich vanilla/FU bossov (HP, damage, drop pooly, misie). Nič z toho sa nepatchuje.
- Nové sprity. Doc určuje pravidlá štýlu, nie konkrétne kresby.

---

## 1. Ciele

| Cieľ | Princíp |
|---|---|
| Beta bossovia (Shockhopper, Dreadwing, Bone Dragon) sa dajú znovu privolať na planéte, opakovane, so silou podľa tieru planéty | vision: obsah vanilla-like; FU veterán má dôvod vracať sa na planéty |
| Obsah iba cez nové JSON súbory a vlastné skripty; žiadny `replace` vo FU/vanilla súboroch | FU compatibility first |
| Bossovia viazaní na systémy: porážka veliteľa vojny alebo nájazdu hýbe vplyvom a zapíše sa do denníka s čitateľným dôvodom | Emergent storytelling, Transparent depth |
| Sila a odmeny v pásme vanilla/FU tieru, nič „OP“ | vision: vanilla-like |
| Co-op 2–8 hráčov: čitateľné škálovanie, jedna porážka = jeden efekt v galaxii | SP-first, co-op compatible |
| Server < 0,1 ms na súboj mimo samotného monštra; žiadny per-frame kód v module | Performance over features |
| Chýbajúci monster typ alebo zlý config = hlasná chyba a odmietnutie privolania, nikdy tichý stav | No silent failures |

---

## 2. Výskum: čo dnes existuje

Zdroj: `C:\Users\rasti\sb_vanilla_unpacked` (Starbound 1.4.4) a `C:\Users\rasti\fu_unpacked` (FU u autora). Stĺpec **Overenie**: `O` = overené v súboroch (cesta uvedená), `P` = predpoklad (história hry, pamäť, alebo neúplný grep).

### 2.1 Inventár bossov

| Monster `type` (súbor) | Meno | Kde sa používa dnes | Stav | Využiteľnosť pre nás | Overenie |
|---|---|---|---|---|---|
| `dragonboss` (`monsters/boss/dragonboss/`) | Bone Dragon | Glitch misia `glitchmission1` (threat 6), spawn v `stagehands/mission/glitchmissionmanager.lua` s `level = world.threatLevel()`; FU `fuglitchmission1t10` (threat 10) cez `fu_t10_glitch_mission2beacon` | aktívny, príbehový | **áno, summon** (beta: Decoy Princess). Správanie `behaviors/monsters/boss/dragonboss/dragonboss.behavior` vyžaduje stagehand s `uniqueId: "bosshoverposition"`; pri smrti posiela `noxBeamout` na `missionmanager` (zabalené v `succeeder`, mimo misie neškodí); ničí bloky (`dragonblockbuster`) | O |
| `robotboss` (`monsters/boss/robotboss/`) | Shockhopper MK I | outpost quest `penguin2` (penguin scientist, odomyká mech upgrade), dungeon `penguinmission2` (threat 4) | aktívny, voliteľný quest | **áno, summon** (beta: Inactive Robot). Starý skill systém (`bossMonster.lua` + `*.monsterskill`), funguje v otvorenom svete, hľadá cieľ sám | O |
| `penguinUfo` (`monsters/boss/penguinUfo/`) | Dreadwing | outpost quest `penguin1` (Penguin Bay bar), dungeon `penguinmission1` (threat 3); FU `penguinhighway` (threat 8) a world `fupenguinmission1t10` (beacon k nemu sme nenašli) | aktívny, voliteľný quest | **áno, summon** (beta: Iron Beacon). Pozor: `universeFlagOnDeath: "outpost_beakeasy"` (smrť odomkne Penguin Bay), `blockbreaker` ničí bloky (polomer 6), posily `penguinMiniUfo`/`penguintrooper` | O (beacon k t10: P) |
| `apeboss` | Big Ape | `apexmission1` (threat 6) | aktívny, príbehový | nie ako summon (viazaný na projektor a arénu misie) | O |
| `crystalboss` | Erchius Horror | `lunarbase` (mesačná základňa) | aktívny, príbehový | nie | O |
| `spiderboss` | Ixodoom | `floranmission1` (threat 3) | aktívny, príbehový | nie | O |
| `kluexboss` (+ `kluexbossstatue`) | Kluex Avatar | `avianmission1` | aktívny, príbehový | nie | O |
| `eyeboss` | Heart of Ruin | `destroyruin` quest (`bossUid: eyeboss`), aréna `tentaclemissions/bossroomtest.json` | aktívny, finále | nie | O |
| `cultistboss` (+ `cultistbossend`) | Asra Nox | `hylotlmission1`, `cultistmission1`, bounty `occasusCommander` (monster ako bounty cieľ!) | aktívny | nie, ale **precedens**: bounty typ s `target.type = "monster"` | O |
| `swansong` (+ `ophanim`, `noxcapture`) | The Swansong | finále bounty línie (`stages.lua` `swansongDead`) | aktívny | nie | O |
| `*guardianboss` (fire/ice/poison/electric) | Ancient Guardian | ancient vault (`dungeons/other/ancientvault/*/bossroom_*.json`) cez procedurálny `stagehands/bossplanner/` | aktívny | **precedens**: `bossplanner` skladá bossa zo 16 `*.bossability` (dash, beam, slam, minioni) – zdroj útokov pre nových bossov | O |
| `penguingeneral`, `penguintrooper`, `penguinrockettrooper`, `penguinMiniUfo` | (bez mena) | posily Dreadwinga a penguin misií | aktívne | posily pre summon Dreadwinga (už to robí sám) | O |
| `fleshtyrant` (FU `monsters/boss/alienboss/`) | Flesh Tyrant | FU ho pridáva medzi **bounty monštrá** (`quests/bounty/bounty_monsters.config.patch`); `madnessfleshtyrant` je *spojenecký* spawner (`spawners/madness/summon/`), nie boss súboj | aktívny | precedens: boss ako cieľ vanilla bounty | O |
| `warbot` (FU) | War Bot | voľná príroda (`spawntypes/fu_boss.spawntypes` 4 %, biómy metalworks/urbanwasteland), mikrodungeony metallic, bounty monštrum | aktívny | kandidát na „vojnový stroj“ gangu (v1.0) | O |
| `warbot2` (FU) | War Bot | iba blacklist precursor spawnera, žiadny spawn | **asi sirota** | nie (nevieme, či funguje) | O (grep), funkčnosť P |
| `shoggoth` (FU) | The Shoggoth | voľná príroda (4 %), dungeon `eldershoggoth` cez `fu_shoggothspawner`, AI misia `shoggothmission` | aktívny | nie | O |
| `shoggoth2` (FU) | Shoggoth | žiadny spawn okrem blacklistu | **asi sirota** | nie | O (grep) |
| `bighairyfrankboss` (FU `megaspider`) + `bighairyfrankbaby*` | Megarachnid, Widow | biómy `ffspidernest`, `lightlessunderground` | aktívny | nie | O |
| `precursorwarbot` (FU) | Precursor Warbot | `precursordungeon`, spawntype metallic | aktívny | nie | O |
| `kluexsentry2` (FU `ancientsentry`) | Aberrant Sentry | FU misia `ancienttemple` | aktívny | nie | O |
| `infernusdroid` (FU `infernusbot`) | Pyrobot | biómy infernus (10 %) | aktívny | nie | O |
| `dollboss` (FU) | Doll Face | **žiadny spawn nenájdený**; má behavior, sprity, drop pool `dollfaceTreasure`, hudbu v FU music playeri | **sirota (FU)** | kandidát na summon v1.0 po in-game teste (je to FU obsah, nie náš) | O (grep), funkčnosť P |
| `tentaclecomet` (FU `monsters/boss/tentacleboss/`) | (bez mena) | žiadny spawn; skript `/monsters/clef/boss/tentaclecomet/behavior.lua` **neexistuje** | **nefunkčná sirota** (beta Ruin) | nie | O |
| `jellyboss` | (beta) | iba sirotský skript `objects/wired/ironbeacon/jellyboss.lua`; monster typ **neexistuje** vo vanille ani FU | **odstránený** | iba ako budúci vlastný obsah s vlastnou grafikou (v2.0+) | O |

### 2.2 Pozostatky beta summonov

| Pozostatok | Čo je v súboroch | Overenie |
|---|---|---|
| `objects/wired/ironbeacon/` | iba `ironbeacon.lua` (Dreadwing, `level = 1`), `robot.lua` (Shockhopper, `level = 2`), `decoyprincess.lua` (Bone Dragon, `level = 3`), `jellyboss.lua` (neexistujúci `jellyboss`, `level = 4`), `ironbeacon.animation`. **Žiadny `.object` ani PNG**; nič ich nereferencuje | O |
| Logika beta summonu | `goodReception()`: nie pod zemou, 8 × 31 dlaždíc voľného priestoru nad objektom; potom `object.smash()`, výbuch, `world.spawnMonster(...)` 32 dlaždíc nad objektom | O |
| FU `objects/legacy/decoyprincessprop`, `inactiverobotprop` | dekoratívne rekvizity s beta spritom a popismi pre 7 rás („Ideal bait for a Bone Dragon. Good thing those don't exist.“); `printable: false`, nefunkčné | O |
| `items/generic/crafting/dragonbone.item` | „Dragon Bone“, `price: 0`, vanilla ho nikde nepoužíva; FU ho má iba v extraction lab (→ `bone`) | O |
| Kódexy `codex/optionalbosses/bossdreadwing.codex`, `bossshockhopper.codex` | padajú z `dreadwingDrop`, `shockhopperDrop` | O |
| Beta história (Iron Beacon a Inactive Robot boli craftovateľné summony, Bone Dragon cez Decoy Princess) | z pamäti histórie hry | P |

### 2.3 Ako vanilla a FU robia bossov

| Téma | Fakt | Overenie |
|---|---|---|
| Health bar | `monster.setDamageBar("Special")` (v `bossMonster.lua` keď má cieľ; v behavior strome akcia `setDamageBar`) | O |
| Hudba | stagehand `bossmusic` (`stagehands/boss/bossmusic.lua`) s parametrami `music`, `uniqueId`; hráčom v `broadcastArea` posiela `playAltMusic`. Boss ho zapína cez `musicStagehands: [uniqueId]` | O |
| Reset | `bossMonster.lua`: po strate cieľa doplní HP, zruší bar a fázy (vanilla „leash“) | O |
| Level | `monsterLevelHealthMultiplier` / `monsterLevelPowerMultiplier`; FU ich nahrádza (`leveling/levelingmultipliers.functions.patch`): HP × 0,475 (L1), 1,65 (L3), 3,35 (L5), 5,65 (L7), 10,5 (L10); sila × 0,8 (L1) … 20,5 (L10) | O |
| Threat planét | FU rozširuje do ~10,4 (`terrestrial_worlds.config.patch`, `threatRange` až `[7, 10.4]`) | O |
| FU tiery bossov | FU nemení vanilla bossov číslami, ale (a) patchuje im FU imunity a odolnosti (`captureImmunity`, `bleedingImmunity`, …, `*Resistance`), (b) vlastní bossovia majú `/monsters/fu_bossExtraResistsHandler.lua`, (c) T10 opakovanie misií cez „hardmode beacons“ (`items/active/hardmodebeacons/`, instance worldy `*t10` s `threatLevel: 10`), (d) open-world bossovia cez `spawntypes/fu_boss.spawntypes` | O |
| Bounty a monštrum | `bountymanager.lua spawnMonster`: `level = monster.level or world.threatLevel()`, `elite`, `persistent`, `aggressive`; `BountyGenerator:generateBountyArc(target, worlds)` prijme vlastný `target` | O |
| NPC mini-boss | `hostile` baseType + `levelVariance` + `statusControllerSettings` (FU `letheiaboss`, vanilla `miniknoggeneral`) | O |
| Health bar pre NPC | nevieme, či NPC má ekvivalent `setDamageBar` | **P – overiť** |
| Co-op škálovanie | `bossMonster.lua` ani dragon behavior nemenia HP podľa počtu hráčov | O (pre tieto dva); FU bossovia P |
| Prepis parametrov pri spawne | parametre zo `world.spawnMonster` sa mergujú do `baseParameters` (napr. `level`, `uniqueId`, `musicStagehands`, `universeFlagOnDeath`, `dropPools`) | P – overiť pre `dropPools` a `universeFlagOnDeath` |

---

## 3. Mechaniky

### 3.1 Návrat beta bossov ako planetárnych summonov (v0.5)

Tri bossy, ktoré majú kompletný monster typ, sprity a fungujú mimo misie. Monster typy sa **nekopírujú** (kópia by stratila FU patche odolností); spawnujeme pôvodný typ s našimi parametrami.

| Boss | Summon objekt (nový) | Vzhľad objektu | Min. tier (level) | Recept (návrh, čísla v configu) | Aréna |
|---|---|---|---|---|---|
| Dreadwing (`penguinUfo`) | `sb2_ironbeacon` „Iron Beacon“ | vlastný sprite podľa beta štýlu (vanilla PNG chýba) | 2 | tier 2 tyč (FU ekvivalent iron/tungsten), elektronika, palivo; stanica tier 2 | otvorený povrch, 8 × 31 voľných dlaždíc nad objektom |
| Shockhopper MK I (`robotboss`) | `sb2_inactiverobot` „Inactive Robot“ | FU sprite `objects/legacy/inactiverobotprop/inactiverobotprop.png` (odkaz, nie kópia) | 3 | tier 3 tyče, obvody, batéria | otvorený povrch |
| Bone Dragon (`dragonboss`) | `sb2_decoyprincess` „Decoy Princess“ | FU sprite `objects/legacy/decoyprincessprop/decoyprincessprop.png` | 4 | tier 4 materiály + látka a zlato (kus „princeznej“) | otvorený povrch, náš stagehand `bosshoverposition` 30 dlaždíc nad objektom |

Priebeh privolania (beta logika + naše pravidlá):

1. Hráč položí objekt a interaguje. Objekt overí: povrch a voľné nebo (`goodReception` ako v becie), svet nie je loď, outpost ani instance misie (`world.terrestrial()`, overiť), `nonCombat` vypnutý, v okolí `colony_guard_radius` (40 dlaždíc) nie je kolónny deed ani chránené dlaždice (bossovia ničia bloky), na svete nebeží iný sb2 súboj (world property `sb2_boss_encounter`). Pri odmietnutí: popup s dôvodom (i18n), objekt ostáva.
2. Objekt sa zničí (`object.smash()`, beta efekt `regularexplosionknockback` / `robotwake`) a spawne stagehand `sb2_boss_encounter` s `boss_id` a kontextom `summon`.
3. Encounter stagehand:
   - spočíta hráčov v `arena_radius` (co-op, 3.5),
   - `level = clamp(round(world.threatLevel()), def.level.min, def.level.max)`; ak je threat pod `min`, použije sa `min` a tooltip to hovorí vopred („Sila: úroveň planéty, najmenej 4“),
   - spawne podporné stagehandy: `bossmusic` s `uniqueId = sb2_bossmusic_<seq>` a hudbou z configu, pre Bone Dragona marker `bosshoverposition`,
   - spawne bossa s parametrami: `level`, `uniqueId = sb2_boss_<seq>`, `musicStagehands`, `aggressive`, prepisy z configu (Dreadwing: `universeFlagOnDeath: null`, aby summon neodomkol Penguin Bay mimo questu), co-op HP (3.5),
   - zapíše `sb2_boss_encounter` do world property,
   - každú sekundu kontroluje stav (3.3).
4. Výsledok `defeated` → odmeny (3.4), report hostovi, denník.

Prečo objekt a nie spotrebný item: beta to tak mala, je to čitateľné (vidíš, kde boss príde), a FU má rovnaké objekty ako rekvizity. Pozor na hustotu: objekt nie je `printable` (žiadne kopírovanie 3D tlačiarňou FU).

**Cooldown sveta je predvolene vypnutý**: obmedzenie farmenia je cena receptu a 1 aktívny súboj na svet (ako vanilla/Terraria summony). Ak playtest ukáže farmenie, nastaví sa `limits.world_cooldown_minutes` (default 0); po porazení aj úteku bossa sa na svete ďalší neprivolá, kým neuplynie (`boss.refuse.cooldown`).

**Spawn bossa**: telo bossa (collision poly monster typu) sa musí zmestiť na `spawn_offset`, prípadne až o `limits.spawn_search_tiles` dlaždíc vyššie, inak `boss.refuse.no_sky`. Oltár sa ničí cez `object.smash(true)` (nič z neho nevypadne). Potvrdiť privolanie môže iba hráč, ktorý ho začal.

**Porážka bossa**: world death hook (fork F12) pošle smrť entity encounteru správou `encounter.death_message`; 1 Hz sledovanie ostáva ako záloha. Smrť spôsobená despawnom pri úteku sa nepočíta. Encounter po spawne nastaví bossovi `monster.setUniqueId` (engine `params.uniqueId` ignoruje).

### 3.2 Bossovia viazaní na systémy

| Druh | Kontext (`context.kind`) | Kto je boss | Spúšťač | Efekt porážky | Verzia |
|---|---|---|---|---|---|
| Veliteľ vojny | `war_commander` | NPC veliteľ frakcie (3.2.1) | nový druh frakčnej zákazky v bounty systéme: vojna F ↔ G trvá ≥ `min_war_days` (4) | vojna kratšia (`war_days` +3), vplyv F v systéme −0,05, F `aggression` −1, denník s=3 | v0.5 (po bounty 25) |
| Veliteľ nájazdu | `raid_commander` | NPC veliteľ frakcie útočníka („Major Kruul“ z mockupu 09) | `docs/raids.md`: nájazd so silou ≥ `commander_min_strength` dostane veliteľa | nájazd končí ústupom (`ended_by = "commander_defeated"`), vplyv útočníka −0,03, denník s=3 | podľa `raids.md` (mockup ho vedie ako v2.0+) |
| Vodca gangu (capstone) | `gang_warlord` | NPC vodca + „vojnový stroj“ gangu (FU `warbot` alebo Shockhopper s iným menom) | Regional Heat (07) ≥ prah → zákazka `gang_crackdown` dostane capstone | heat −0,15, cena „bounty“ (bounty doc 3.5) | v1.0 (po 07) |
| Vlajková loď | `flagship` | loď nového combatu | vojna / blokáda | koniec blokády | v1.0 combat doc |
| Summon | `summon` | beta bossovia (3.1) | hráč | iba denník s=2, žiadny vplyv | v0.5 |

Vanilla capstone gangov Peacekeeperov sa **nemení** (žiadny patch `assignment.config` ani `bountyTypes`); naši bossovia vstupujú iba cez sb2 zákazky.

#### 3.2.1 NPC velitelia frakcií

- Nový NPC typ `sb2_commander` (`baseType: "hostile"`), vzor `miniknoggeneral` / FU `letheiaboss`: `levelVariance [0,0]`, `grit 1`, imunity na stun a stavové efekty, `maxHealth` a `powerMultiplier` v pásme FU mini-bossov (config, nie Lua), FU `captureImmunity`.
- Vzhľad a výzbroj podľa frakcie z `sb2_bosses.config:commanders.by_faction` (rasa, sada brnenia z existujúcich vanilla/FU setov, zbraň `npc*` z vanilly). Frakcia bez záznamu (FU rasy) → `default` (človek, generická vojenská sada) s warn raz.
- Meno: seed `sb2_prng.hash(world_seed, "commander", faction, ref_id)`, hodnosť z i18n (`boss.rank.major` …), napr. „Major Kruul“. Rovnaký veliteľ pre všetkých hráčov v co-ope.
- Ústup: pri `retreat_health` (0,15) sa veliteľ teleportuje preč (vanilla `beamOut` efekt ako pri Asra Nox) → výsledok `escaped`. Vo v0.5 iba záznam v denníku a slabší efekt (`escaped_effect_scale` 0,5). Vo v1.0 sa veliteľ pamätá a vráti (3.6).
- Health bar: ak NPC nemá „Special“ bar (2.3, P), kandidát na engine riadok F11 (sekcia 5); do vtedy veliteľ ukazuje meno nad hlavou a v chate oznámenie „Major Kruul (veliteľ Apexov) vstúpil do boja“.

#### 3.2.2 Väzba na bounty zákazky

Druh `war_commander` sa pridá do `sb2_bounty.config:contracts.kinds` (rovnaký mechanizmus ako `war_raider`, bounty doc 3.3). Arc vznikne cez `BountyGenerator` s **vlastným cieľom**: `target.type = "npc"`, `npc.typeName = "sb2_commander"`, druh a parametre z `commanders.by_faction` (tvar cieľa overiť proti výstupu `generateBountyNpc`, test plan 10.2 bod 8). Koniec arcu `capture_bounty` (dungeon na planéte). Dokončenie ide existujúcou cestou bounty reportu; efekt je v `contracts.kinds.war_commander.effects`. Tento doc teda **nepridáva** druhú cestu do FIS pre zákazky, iba definíciu bossa.

Summon a nájazdy, ktoré nie sú bounty questy, idú vlastným reportom (3.3).

### 3.3 Sledovanie súboja a report

Encounter stagehand (`scriptDelta` 60 = 1 s) drží iba: id entity bossa, posledné HP, zoznam účastníkov (hráči v `arena_radius` alebo tí, čo bossa zasiahli, max 8), štart.

| Výsledok | Detekcia | Dôsledok |
|---|---|---|
| `defeated` | entita zmizla a posledné známe HP ≤ `defeat_health_epsilon` (2 %), alebo `world.entityHealth` = 0 | odmeny, report, denník |
| `escaped` | veliteľ dosiahol `retreat_health` (správa od NPC skriptu) | report s polovičným efektom |
| `fled` | žiadny hráč v `leash_radius` počas `leash_seconds` (60) alebo `max_duration_seconds` (900) | boss sa odstráni (`monster` despawn), recept sa **nevracia**, denník s=1 nelogujeme (iba lokálny chat a log) |
| `lost` | svet sa uvoľnil počas súboja (stagehand po reloade nájde `sb2_boss_encounter`, ale nie entitu) | záznam sa uzavrie, warn v logu; nič sa neposiela |

Boss sa spawnuje **bez** `persistent`, takže pri uvoľnení sveta zmizne (žiadni zombie bossovia). Encounter stagehand je `persistent`, aby po reloade upratal stav.

Report (protokol v1) sa pošle cez účastníkov rovnako ako bounty report (outbox v player property, `sb2.host.bossReport` → `sb2.universe.bossReport`), server deduplikuje podľa `report_id`:

```json
{ "v": 1, "report_id": "boss:<world_uuid>:<seq>", "boss_id": "bonedragon", "context": { "kind": "summon", "ref": null, "faction": null },
  "outcome": "defeated", "level": 6, "players": ["Rasto", "Miro"], "system_key": "system_120_455_7", "reported_clock": 266820.0 }
```

### 3.4 Odmeny (vanilla pásmo)

- Vlastné drop pooly `sb2_boss_<id>_t<tier>` v `treasure/sb2_bosses.treasurepools` (nový súbor), tvar ako vanilla `bonedragonTreasure`: `chestMoney` (vanilla škáluje podľa levelu) + FU materiály daného tieru (`poolRounds` 1–2) + vzácna unikátna vec 5–10 % (existujúce: `dragonhead`, AF figúrky `bonedragonaf`, `dreadwingaf`, `shockhoppermkiaf`) + kódex.
- Bone Dragon dá 1–3 `dragonbone` (sirotský vanilla materiál dostane zmysel; ďalej ho vie spracovať FU extraction lab). Cenu `dragonbone` **nemeníme** (`price: 0`, FU balans).
- Pôvodné pooly (`bonedragonTreasure`, `dreadwingDrop`, `shockhopperDrop`) sa pri summone prepíšu parametrom `dropPools` (P – overiť); ak prepis nejde, vanilla pool padne navyše a náš pool sa spawne stagehandom. V oboch prípadoch kalibrácia proti FU poolom rovnakého tieru (test plan).
- Co-op: jeden hod poolu na účastníka (max `coop.max_reward_rolls` 4), treasure sa spawne pri bossovi; trust-based, kto zoberie, má.
- Žiadne nové zbrane ani brnenia vo v0.5. Vlastné trofeje (komodita pre DPS, napr. „Lebka Kostného draka“ s cenou v pásme FU) sú otvorená otázka 4.

### 3.5 Co-op škálovanie

Vanilla bossovia neškálujú (2.3). Návrh, výpočet raz pri spawne (lazy, žiadne prepočty počas boja):

```
n       = počet hráčov v arena_radius pri spawne (min 1, max coop.max_players_counted = 4)
hp_mult = 1 + coop.hp_per_extra_player × (n − 1)        -- default 0.5 → 1 / 1.5 / 2.0 / 2.5
```

- Damage sa nemení (FU veterán v skupine nemá umierať rýchlejšie, iba bojovať dlhšie).
- Hráč, ktorý príde neskôr, HP nezvýši (čitateľnosť: číslo sa oznámi pri spawne v chate „Kostný drak, úroveň 6, 3 hráči: HP ×2,0“).
- Mechanizmus: merge `statusSettings.stats.maxHealth.baseValue × hp_mult` do spawn parametrov (pôvodnú hodnotu čítame cez `root.monsterParameters(type)`); pre NPC veliteľov `statusControllerSettings`. Overiť v hre.
- Jedna porážka = jeden report (`report_id` zo stagehandu), takže efekt v galaxii je raz, odmeny podľa 3.4.

### 3.6 Pamätajúci si velitelia (v1.0 → v2.0+)

- v1.0: `sb2_boss_state.commanders`: pomenovaní velitelia per frakcia `{ commander_id, faction, seed, name, rank, status = "active"|"escaped"|"defeated", escapes, last_seen_system, promoted_day }`, strop `max_commanders_per_faction` (3). Utečený veliteľ sa vráti v ďalšej vojne/nájazde s hodnosťou +1 (vyšší level o 1, v rámci tieru). Porazený sa nahradí po `promote_cooldown_days` (5), denník `boss.commander_promoted`.
- v2.0+: veliteľ nesie zášť voči hráčovi, ktorý ho porazil (inter-faction memory z vision.md); denník chronicle tier spojí celý príbeh veliteľa.

### 3.7 Ako robiť nových bossov vanilla-like

| Oblasť | Pravidlo | Referencia v assetoch |
|---|---|---|
| Veľkosť | malý boss 4–9 dlaždíc vysoký (Shockhopper kolízia 4 × 8,5), veľký do ~26 × 20 (Bone Dragon `metaBoundBox` 25 × 25) | `robotboss`, `dragonboss` |
| Sprite | 8 px = 1 dlaždica, vanilla paleta (3–4 tóny na farbu, tmavý 1 px obrys, žiadne gradienty a antialiasing), idle 6–12 snímok; farebné varianty cez `colorSwaps` ako `bossplanner` | `stagehands/bossplanner/bossplanner.stagehand` |
| Útoky | najprv znovupoužiť: `*.monsterskill` (skill systém `bossMonster.lua`), behavior moduly (`monster-targeting`, `dragonboss-breath`), `*.bossability` z `bossplanner`, vanilla/FU projektily. Nový Lua iba keď správanie nejde zložiť | `behaviors/nodes/module.nodes` |
| Fázy | 3–4 fázy podľa HP (0,8 / 0,5 / 0,25), každá fáza pridá 1 útok, telegraf útoku ≥ 0,3 s (`windupTime`) | `robotboss.monstertype phases` |
| Čísla | základné `maxHealth` 500–1500, `protection` 50–75, `touchDamage` 20, zvyšok škáluje level (FU funkcie); imunity ako FU patche vanilla bossov (`captureImmunity` povinne) a `/monsters/fu_bossExtraResistsHandler.lua` | `dragonboss.monstertype.patch` (FU) |
| Health bar a hudba | `setDamageBar("Special")` iba počas boja; hudba existujúca vanilla/FU stopa cez `bossmusic` stagehand | `apexmission1.json` (`arctic-battle3-loop.ogg`) |
| Texty | `shortdescription` 2–3 slová; popis jedna veta s jemným humorom vanilly; popisy pre 7 vanilla rás pri summon objektoch (vzor FU legacy rekvizít); kódex 1–3 strany, lore viazaná na frakciu alebo región; všetko cez i18n (en/sk/cs) | `decoyprincessprop.object` (FU) |
| Tooltip summonu | čo príde, odkiaľ berie silu („úroveň planéty, najmenej 4“), že ničí bloky, že potrebuje voľné nebo | – |
| Odmeny | 3.4; nikdy lepšie než FU boss rovnakého tieru | FU `frankLootBoss`, `warbotTreasure` |
| Väzba na systém | každý nový boss má v configu `context` (frakcia, región, druh udalosti) alebo jasne patrí medzi summony; boss bez väzby je výnimka, nie pravidlo | vision.md |

Koncepty vlastných bossov (iba smer, každý dostane vlastný krátky návrh pred kódom):

| Koncept | Väzba | Verzia |
|---|---|---|
| Veliteľ blokády / vojny (per frakcia) | FIS vojna, bounty `war_commander` | v0.5 |
| Lovec konvojov (pirátsky kapitán s vlastnou loďou-arénou) | 06 Blockade Running, `convoy.lost` | v1.0 |
| Vodca gangu + vojnový stroj | 07 Regional Heat, bounty `gang_warlord` | v1.0 |
| Kráľovná škodcov (planéta v dlhom hlade, poľnohospodárska stanica) | DPS `market.shortage` potravín ≥ N dní; porážka zruší dôvod ceny „škodcovia“ | v1.0 (nápad, otvorená otázka 9) |
| Jelly boss (beta, vlastná grafika) | summon | v2.0+ |

---

## 4. Dátové štruktúry

Konvencie projektu: `schema_version` v každom perzistentnom JSON, správy majú `v`, žiadne natvrdo zapísané bossy v Lua.

### 4.1 Config `mod/configs/sb2_bosses.config`

```json
{
  "schema_version": 1,
  "enabled": true,
  "limits": { "max_active_per_world": 1, "monitor_interval_seconds": 1.0, "arena_radius": 60, "leash_radius": 90,
              "leash_seconds": 60, "max_duration_seconds": 900, "colony_guard_radius": 40, "defeat_health_epsilon": 0.02,
              "world_cooldown_minutes": 0, "spawn_search_tiles": 8 },
  "coop": { "hp_per_extra_player": 0.5, "max_players_counted": 4, "max_reward_rolls": 4 },
  "bosses": {
    "dreadwing": {
      "kind": "summon", "monster_type": "penguinUfo", "name_key": "boss.name.dreadwing",
      "level": { "source": "world_threat", "min": 2, "max": 10 },
      "summon_object": "sb2_ironbeacon", "spawn_offset": [0, 32], "clearance": [8, 31],
      "spawn_overrides": { "universeFlagOnDeath": null },
      "support_stagehands": [],
      "music": ["/music/arctic-battle3-loop.ogg"],
      "drop_pool": "sb2_boss_dreadwing", "drop_pool_tiers": true,
      "destroys_blocks": true
    },
    "shockhopper": { "kind": "summon", "monster_type": "robotboss", "name_key": "boss.name.shockhopper",
                     "level": { "source": "world_threat", "min": 3, "max": 10 }, "summon_object": "sb2_inactiverobot",
                     "spawn_offset": [0, 5], "clearance": [8, 12], "drop_pool": "sb2_boss_shockhopper", "destroys_blocks": false },
    "bonedragon":  { "kind": "summon", "monster_type": "dragonboss", "name_key": "boss.name.bonedragon",
                     "level": { "source": "world_threat", "min": 4, "max": 10 }, "summon_object": "sb2_decoyprincess",
                     "spawn_offset": [0, 30], "clearance": [26, 31],
                     "support_stagehands": [ { "type": "sb2_boss_marker", "unique_id": "bosshoverposition", "offset": [0, 30] } ],
                     "drop_pool": "sb2_boss_bonedragon", "destroys_blocks": true }
  },
  "commanders": {
    "npc_type": "sb2_commander",
    "retreat_health": 0.15,
    "level": { "source": "context", "min": 2, "max": 10 },
    "by_faction": {
      "apex":  { "species": "apex",  "loadout": "miniknog", "rank_keys": ["boss.rank.captain", "boss.rank.major", "boss.rank.colonel"] },
      "floran":{ "species": "floran","loadout": "hunter",   "rank_keys": ["boss.rank.hunter", "boss.rank.huntchief"] }
    },
    "default": { "species": "human", "loadout": "military", "rank_keys": ["boss.rank.captain"] },
    "loadouts": { "miniknog": { "head": ["miniknoghead"], "chest": ["miniknogchest"], "legs": ["miniknogpants"], "primary": ["npcassaultrifle"] } }
  },
  "contexts": {
    "summon":          { "severity": 2, "effects": null },
    "war_commander":   { "severity": 3, "effects_via": "bounty" },
    "raid_commander":  { "severity": 3, "effects": { "influence_attacker": -0.03, "raid_end": "commander_defeated" } },
    "escaped_effect_scale": 0.5
  },
  "caps": { "max_reports_per_day": 16, "resolved_ring": 256, "state_max_bytes": 32768 }
}
```

Validácia pri init (vzor `sb2_bounty_config`): neznámy `kind`, chýbajúci `monster_type`, `min > max`, `level.max > 10.4`, neznámy `contexts` kľúč = chyba s názvom poľa; boss modul sa nespustí, zvyšok modu beží. Monster typ sa overí `pcall(root.monsterParameters, type)` pri prvom privolaní (nie pri štarte, aby update FU nezhodil celý mod).

Extension mody pridávajú bossov JSON patchom `add` do `bosses` / `commanders.by_faction` (stabilná schéma od v0.5, `docs/MODDING.md`).

### 4.2 World property `sb2_boss_encounter` (schema 1)

```json
{ "schema_version": 1, "seq": 3, "active": { "encounter_id": "boss:<world_uuid>:3", "boss_id": "bonedragon", "entity_unique_id": "sb2_boss_3",
  "context": { "kind": "summon", "ref": null, "faction": null }, "level": 6, "hp_mult": 2.0, "players": ["Rasto", "Miro"],
  "started_clock": 266700.0 } }
```

`active = null` keď nebeží súboj. Nečitateľný záznam: error v logu, privolanie na tomto svete sa odmietne s hláškou („stav súboja je poškodený, pozri log“), property sa neprepíše; admin ho vymaže tlačidlom v termináli.

### 4.3 Universe stav `sb2_boss_state` (schema 1)

```json
{ "schema_version": 1, "pending": [ { "report_id": "boss:...:3", "context": "raid_commander", "ref": "raid_0007", "faction": "apex",
    "outcome": "defeated", "apply_day": 149 } ],
  "resolved": [ "boss:...:2" ], "daily": { "day": 148, "reports": 2 },
  "stats": { "defeated": { "bonedragon": 4 }, "escaped": 1 }, "commanders": null, "migration_history": [] }
```

Rovnaký backend ako `sb2_bounty_state`, strop `state_max_bytes` 32 KB. `commanders` je vo v0.5 vždy `null` (rezervované pre 3.6). Efekty kontextov s vplyvom idú cez `sb2_faction_rules` `context.external` v dennom kroku (rovnaký vzor ako bounty doc 3.4: FIS ostáva jediný zapisovateľ `faction_state`).

### 4.4 Typy udalostí denníka (`sb2_event_types.config`, `add` patch)

| `t` | `s` | Parametre | Príčiny `c` |
|---|---|---|---|
| `boss.defeated` | podľa kontextu (summon 2, velitelia 3) | `boss` (key), `level` (number), `context` (enum), `faction`, `system`, `players` (number) | vojna / nájazd / zákazka (`cause_index` `war:<a>|<b>`, `raid:<id>`) |
| `boss.escaped` | 2 | `boss`, `faction`, `system` | ako vyššie |
| `boss.commander_promoted` (v1.0) | 2 | `faction`, `commander` | predošlé `boss.defeated` |

Subjekty `sub`: `fac:<faction>`, `sys:<system_key>`, `pl:<meno>` (max 4 spolu, podľa event log docu). Vety `event.boss.*` vo všetkých troch balíkoch.

### 4.5 Nové súbory (všetko nové, žiadny `replace`)

| Súbor | Účel |
|---|---|
| `mod/objects/sb2_bosses/sb2_ironbeacon/`, `sb2_inactiverobot/`, `sb2_decoyprincess/` | summon objekty (`.object`, recept, skript `sb2_boss_summon.lua`) |
| `mod/stagehands/sb2_boss_encounter.stagehand` + `.lua` | súboj, sledovanie, odmeny, report |
| `mod/stagehands/sb2_boss_marker.stagehand` | prázdny stagehand pre `uniqueId` (hover pozícia draka) |
| `mod/npcs/sb2_commander.npctype` + `sb2_commander.lua` (wrapper ústupu) | velitelia |
| `mod/treasure/sb2_bosses.treasurepools` | odmeny per boss a tier |
| `mod/codex/sb2_bosses/*.codex` | lore summonov a veliteľov |
| `mod/scripts/sb2_boss_config.lua`, `sb2_boss_state.lua`, `sb2_boss_effects.lua` (čisté moduly) | validácia, stav, efekty a drafty denníka |
| `mod/patches/.../sb2_event_types.config.patch`, `sb2_bounty.config` rozšírenie (`war_commander`) | aditívne |
| `mod/configs/lang/en|sk|cs.config` | `boss.*`, `event.boss.*`, popupy odmietnutia |

---

## 5. Engine (fork) – kandidáti, nie podmienky v0.5

| Kandidát | Prečo | Bez neho |
|---|---|---|
| F11 Boss bar pre NPC (`npc.setDamageBar` alebo ekvivalent) | velitelia sú NPC a majú pôsobiť ako bossovia | meno nad hlavou + chat oznámenie |
| Callback smrti monštra so zoznamom útočníkov (`monsterDied(entityId, sources)` pre stagehand) | presné účastníctvo a odlíšenie smrti od despawnu | polling HP každú sekundu (3.3) |

Riadky sa do `docs/engine-fork.md` sekcie 3 pridajú až po rozhodnutí autora (otvorená otázka 7).

---

## 6. Výkon

| Miesto | Frekvencia | Cena |
|---|---|---|
| Summon objekt | iba pri interakcii | 1 `rectTileCollision` + 1 `objectQuery` v `colony_guard_radius` |
| Encounter stagehand | 1 s počas súboja | `entityExists` + `entityHealth` + query hráčov v kruhu (≤ 8) |
| Boss | vanilla/FU cena monštra | nič navyše (žiadny náš skript v monštre okrem veliteľa: 1 porovnanie HP za tick NPC skriptu) |
| Server report | raz za súboj | O(1) dedupe |
| Denný krok | raz za deň | `pending` ≤ 16, < 0,1 ms |

Žiadny per-frame kód v module. Co-op multiplikátor sa počíta raz.

---

## 7. Edge cases a zlyhania

| Prípad | Správanie |
|---|---|
| Monster typ chýba (update FU/vanilla) | `pcall(root.monsterParameters)` zlyhá → popup „tento boss nie je dostupný“, objekt ostáva, error v logu s typom; P1 |
| `sb2_bosses.config` neplatný | boss modul vypnutý, jasná chyba pri init, summon objekty povedia „bossovia vypnutí, pozri log“ |
| Summon pod zemou, na lodi, na outposte, v misii, pri kolónii | odmietnutie s konkrétnym dôvodom, objekt ostáva |
| Dreadwing zabitý cez summon | `universeFlagOnDeath` prepísaný na `null` → Penguin Bay sa neodomkne mimo questu `penguin1`; ak prepis nefunguje (P), summon Dreadwinga sa vypne configom do opravy |
| Dva súboje na jednom svete | druhý summon odmietnutý (`max_active_per_world`); Bone Dragon to potrebuje aj kvôli pevnému `bosshoverposition` |
| Bone Dragon bez hover markera (marker zmizol) | dragon behavior nenájde hover pozíciu → stagehand marker znovu spawne; ak sa nepodarí, výsledok `fled` a warn |
| Ničenie blokov | tooltip to hovorí; `colony_guard_radius` chráni kolónie; chránené dlaždice dungeonov blokuje vanilla |
| Hráči odídu | `leash_seconds` → `fled`, boss zmizne, recept sa nevracia (vanilla summony tiež nie) |
| Svet sa uvoľní počas súboja | boss bez `persistent` zmizne, stagehand po reloade zapíše `lost` a vyčistí property |
| Hráč zomrie, iný pokračuje | súboj beží, kým je niekto v `leash_radius`; bossMonster.lua resetuje HP iba pri strate všetkých cieľov (vanilla správanie) |
| Report sa stratí (host offline) | outbox u hráča s opakovaním, server idempotentný (`report_id`) |
| Viac účastníkov pošle report | prvý `accepted`, ostatné `duplicate` |
| `sb2_boss_state` poškodený | fail-closed ako bounty: nič sa neprepíše, efekty vypnuté, summony bežia (odmeny sú lokálne), denník bez `boss.*` |
| Frakcia veliteľa zanikla / mier pred porážkou | efekt `void` s dôvodom „vojna už skončila“, odmena ostáva, denník to zapíše |
| Level planéty nad 10 (FU 10,4) | `clamp` na `max` |
| Iný mod pridá rovnaké `uniqueId` | prefix `sb2_` + sekvencia; výnimka je iba `bosshoverposition` (vynútené vanilla behaviorom) |

---

## 8. Rozsah verzií

| Verzia | Obsah |
|---|---|
| **v0.5** | 3 summon bossovia (Dreadwing, Shockhopper, Bone Dragon), encounter stagehand, odmeny v tierových pooloch, co-op HP, denník `boss.defeated` / `boss.escaped`, NPC velitelia pre vanilla rasy, bounty druh `war_commander`; schéma `sb2_bosses.config` stabilná pre extension mody |
| v0.5 alebo neskôr (podľa `raids.md`) | `raid_commander` kontext |
| **v1.0** | pomenovaní velitelia s pamäťou (ústup, návrat, povýšenie), `gang_warlord` s Regional Heat, lovec konvojov, flagship v combat doku, F11 boss bar pre NPC (ak schválený), public hook `onBossDefeated(report, effects)` |
| **v2.0+** | zášť veliteľov voči hráčom, kronika veliteľa, Jelly boss s vlastnou grafikou, prípadne FU sirota `dollboss` ako summon po in-game teste (bez zmeny FU súborov) |

---

## 9. Otvorené otázky pre autora

**Rozhodnutia autora (2026-12-13): prijaté navrhnuté odpovede.** Kde návrh nemal jednoznačnú odpoveď, je doplnená voľba pri prijatí (označené *); autor ju môže zmeniť.

| # | Rozhodnutie |
|---|---|
| 1 | summon cez položený objekt (oltár) |
| 2 | farmenie obmedzuje cena receptu + jeden súboj na svete naraz, bez cooldownu sveta |
| 3 | privolaný Dreadwing neodomyká Penguin Bay |
| 4 | trofeje ako komodita ekonomiky vo v1.0 |
| 5 | co-op HP × (1 + 0.5 × (n−1)), max 4 hráči |
| 6 | funkcia 26 (v0.5, po 25) |
| 7 | áno: riadky F11 (boss bar pre NPC) a F12 (callback smrti monštra) v `docs/engine-fork.md` |
| 8 | áno, summon blízko kolónie odmietnuť |
| 9 | áno*, prvý vlastný boss vo v1.0 viazaný na ekonomiku („Kráľovná škodcov“ pri dlhom hladomore) |
| 10 | FU sirotu dollboss ako summon až po teste v hre, v2.0+ |

Pôvodné znenie otázok:


| # | Otázka | Návrh |
|---|---|---|
| 1 | Summon ako položiteľný objekt (beta) alebo spotrebný item v ruke? | objekt (beta štýl, FU sprity existujú) |
| 2 | Obmedzenie farmenia: iba cena receptu + 1 súboj na svet, alebo aj cooldown sveta? | iba cena + 1 súboj; cooldown v configu na 0 |
| 3 | Summon Dreadwinga nemá odomknúť Penguin Bay (prepis `universeFlagOnDeath`)? | áno, neodomykať |
| 4 | Trofeje ako DPS komodita (predajné na staniciach, väzba na ekonomiku)? | áno vo v1.0, vo v0.5 iba existujúce itemy a `dragonbone` |
| 5 | Co-op: HP +50 % za hráča (max 4 počítaní), damage bez zmeny, hod odmeny na účastníka? | áno |
| 6 | Číslo feature a miesto v roadmape (návrh: 26, v0.5 po bounty 25)? | 26 |
| 7 | Engine riadky F11 (boss bar NPC) a callback smrti monštra? | F11 áno pri v1.0 veliteľoch; callback iba ak polling sklame |
| 8 | Odmietnuť summon pri kolónii (`colony_guard_radius` 40)? | áno |
| 9 | Ekonomické bossy (Kráľovná škodcov pri dlhom hlade) – chceš túto smer? | áno ako prvý vlastný v1.0 boss |
| 10 | Zahrnúť FU siroty (`dollboss`, `shoggoth2`, `warbot2`) ako summony? Je to FU obsah, ktorý FU nepoužíva | iba `dollboss` po teste, v2.0+ |

---

## 10. Test plan

### 10.1 Standalone Lua testy (`python3 tools/run_lua_tests.py`)

1. Config: platný prejde; `min > max`, neznámy `kind`, chýbajúci `monster_type`, neznámy kontext = chyba s názvom poľa.
2. Level: threat 1,2 / 4 / 10,4 → `clamp` podľa `min`/`max` (Bone Dragon 4 / 4 / 10).
3. Co-op: n = 1, 2, 4, 6 → `hp_mult` 1 / 1,5 / 2,5 / 2,5; `reward_rolls` max 4.
4. Report: tvar, `report_id`, dedupe (`accepted`, `duplicate`), denný strop.
5. Efekty: `raid_commander` defeated → delta vplyvu do `external`; `escaped` × 0,5; `summon` bez efektu; vojna skončila → `void`.
6. Denník: drafty `boss.defeated` prejdú validáciou registra; severita podľa kontextu; i18n kľúče `event.boss.*` a `boss.*` vo všetkých troch balíkoch.
7. `sb2_boss_state`: neznáma `schema_version` → fail-closed bez zápisu; strop `state_max_bytes`.
8. Veliteľ: meno deterministické zo seedu; frakcia bez záznamu → `default` + warn raz.

### 10.2 In-game (fork build `C:\Users\rasti\sb2_engine`, pred inštaláciou vypnutá hra)

1. Načítanie s FU: žiadne `[Error]` so `sb2_boss`; tri summon objekty sa dajú spawnúť (`/spawnitem sb2_decoyprincess`) a majú tooltip so silou.
2. Odmietnutia: pod zemou, na lodi, na outposte, pri colony deede, druhý summon počas súboja → správny popup, objekt ostáva.
3. Shockhopper na T3 planéte: health bar „Special“, hudba z `bossmusic`, fázy, drop zo `sb2_boss_shockhopper`, denník `boss.defeated` (s=2).
4. Dreadwing na T2: posily, ničenie blokov, po smrti **neodomknutý** Penguin Bay (overiť universe flag), drop.
5. Bone Dragon na T4 a T10 (FU svet): hover nad markerom, útoky, HP zodpovedá FU krivke (×2,38 resp. ×10,5 voči 500), drop vrátane `dragonbone`.
6. Prepis `dropPools` a `universeFlagOnDeath` cez spawn parametre funguje (overuje predpoklady 2.3).
7. Co-op (2–3 hráči na forku): chat oznámi `HP ×1,5/×2,0`; jeden report, jeden záznam v denníku; každý účastník má hod odmeny.
8. `war_commander`: admin vynúti vojnu, po 4 dňoch zákazka, arc spawne `sb2_commander` správnej rasy (overiť tvar cieľa pre `BountyGenerator`), porážka posunie koniec vojny a vplyv v dennom kroku; ústup pri 15 % HP zapíše `boss.escaped`.
9. Hráči odídu z dosahu → po 60 s boss zmizne, `fled` v logu; odlet zo sveta počas súboja → po návrate žiadny boss, property vyčistená (`lost`).
10. Odolnosť: poškodiť `sb2_boss_encounter` property (kópia savu) → hláška pri summone, error v logu, nič sa neprepíše.
11. Výkon: debug overlay počas súboja bez rozdielu TPS oproti rovnakému vanilla bossovi v misii.
12. Kalibrácia odmien: 5 súbojov na tier, porovnať pixely a materiály s FU bossom rovnakého tieru (warbot, megarachnid); nič nad nimi.

---

## 11. Implementácia v0.5 (funkcia 26, summon bossovia)

> **Stav:** implementované 2026-12-13, nespustené v hre. Rozsah: tri summon objekty, encounter stagehand, odmeny, recepty, config. NPC velitelia, `war_commander`, `raid_commander` a `sb2_boss_state` na serveri **nie sú** súčasťou (iný balík práce). Rozhodnutia autora z časti 9 sú zapracované.

### 11.1 Súbory

| Súbor | Úloha |
|---|---|
| `mod/configs/sb2_bosses.config` | dáta (schema 1): limity, co-op, bossovia, kontexty; validuje `sb2_boss_config` |
| `mod/scripts/sb2_boss_config.lua` | načítanie a validácia (chyba s názvom poľa, `level.max <= 10.4`, overrides nesmú meniť `level`/`uniqueId`) |
| `mod/scripts/sb2_boss_logic.lua` | čistá logika: level z threatu, co-op HP, poradie odmietnutí, parametre spawnu, stavový automat súboja, report, odmeny |
| `mod/scripts/sb2_boss_say.lua` | lokalizované radio správy hráčovi zo servera (jazyk cez existujúci `sb2.merchant.language`) |
| `mod/scripts/sb2_boss_summon.lua` | skript summon objektov (`init`/`update`/`onInteraction`) |
| `mod/scripts/sb2_boss_encounter.lua` + `mod/stagehands/sb2_boss_encounter.stagehand` | súboj: spawn, sledovanie 1 Hz, odmeny, report, upratanie |
| `mod/scripts/sb2_boss_marker.lua` + `mod/stagehands/sb2_boss_marker.stagehand` | nosič `uniqueId` (`bosshoverposition`), odstrániteľný správou |
| `mod/objects/sb2_bosses/{sb2_ironbeacon,sb2_inactiverobot,sb2_decoyprincess}/` | objekty; Iron Beacon má vlastný placeholder sprite (`prototypes/sprites/draw_sb2_ironbeacon.py`), ostatné odkazujú na FU `objects/legacy/*prop` (nekopírované) |
| `mod/recipes/sb2_bosses/*.recipe` | Iron Beacon: Forge (`craftinganvil2`), Inactive Robot a Decoy Princess: Replicator (`craftinganvil3`) |
| `mod/treasure/sb2_bosses.treasurepools` | `sb2_boss_dreadwing`, `sb2_boss_shockhopper`, `sb2_boss_bonedragon` (pásma podľa levelu 0/4/7, 0/5/8, 0/6/8) a prázdny `sb2_boss_nodrop` |
| `mod/player.config.patch` | pridáva 3 blueprinty do `defaultBlueprints/tier1` (rovnaký vzor ako FU), inak by recepty nebolo vidieť |
| `mod/configs/lang/*.config` | blok `// bosses` (`boss.*`), cs a sk preložené |
| `mod/tests/sb2_boss_test.lua` | 167 kontrol |

### 11.2 Odchýlky od návrhu (a prečo)

| Návrh | Implementácia | Dôvod |
|---|---|---|
| Hudba cez stagehand `bossmusic` + `musicStagehands` | encounter posiela hráčom v arene `playAltMusic` priamo (a prázdny zoznam na konci) | `musicStagehands` číta iba `bossMonster.lua` (Dreadwing, Shockhopper); Bone Dragon ho nepoužíva, takže by hudba chýbala |
| `universeFlagOnDeath: null` | reťazec `sb2_dreadwing_summoned` | Lua nevie poslať JSON `null` (kľúč s `nil` zmizne); `dieState.lua` volá `world.setUniverseFlag(config.getParameter("universeFlagOnDeath"))`, takže bezvýznamný flag je bezpečný |
| Odmeny cez `dropPools` bossa | odmeny vydáva encounter (`world.spawnTreasure`, `world.spawnItem`); `dropPools` sa prepíše na prázdny `sb2_boss_nodrop` | `dropPools` je v monstertype na hornej úrovni, nie v `baseParameters`, prepis cez spawn parametre sa nedá z dát overiť; ak ho engine ignoruje, padne navyše pôvodný vanilla pool (slabý, vo vanilla pásme) |
| Potvrdenie (popup) | druhá interakcia do `confirm_window_seconds` (20 s): prvá povie boss, level, hráčov, HP ×, ničenie blokov; druhá spawnuje | `ShowPopup` je synchrónny a server nepozná jazyk hráča; radio správa cez `sb2_boss_say` je lokalizovaná |
| `world.type()` pre loď/outpost/misiu | `world.terrestrial()` musí byť `true` | pravdivé iba pre skutočné planéty |
| Stav suboja vo world property + `stagehand` zámok | `active` záznam nesie `stagehand_unique_id`; ak stagehand neexistuje, záznam sa pri ďalšej interakcii upratá (log warn) | zabráni trvalému zámku sveta po páde |

### 11.3 Overené v dátach a predpoklady

| Tvrdenie | Stav |
|---|---|
| `dieState.lua` Dreadwinga číta `universeFlagOnDeath` cez `config.getParameter` (teda zmergovaný parameter) | overené (`monsters/boss/penguinUfo/dieState.lua`) |
| Smrť Dreadwinga posiela všetkým hráčom `dreadwingDeath`; quest `penguin1` ju má ako `triggerMessage` | overené; **dôsledok:** privolaný Dreadwing môže splniť cieľ aktívneho questu `penguin1` (aj pri odchode: `monsterdespawn` zabíja cez `health 0`). Univerzálny flag Penguin Bay sa neodomkne. Treba overiť v hre, prípadne vypnúť `bosses.dreadwing.enabled` |
| Spawn parametre sa mergujú do `baseParameters` (`level`, `uniqueId`, `aggressive`) | `level`/`aggressive` overené vanilla použitím (`glitchmissionmanager.lua`), merge `uniqueId` a `statusSettings` predpoklad |
| `statusSettings.stats.maxHealth.baseValue` prepis škáluje HP bossa (FU level násobok sa aplikuje navyše) | **predpoklad**, overiť v hre (test 5 nižšie); základ sa číta cez `root.monsterParameters(typ)` |
| `dropPools` ako spawn parameter | **neoverené**, viď tabuľka vyššie |
| `playAltMusic` ako entity správa hráčovi | overené (`stagehands/boss/bossmusic.lua`) |
| `queueRadioMessage` s tabuľkou (messageConfig) | **predpoklad** (vanilla posiela iba názov správy); ak ho hra odmietne, správy sa neukážu a v logu nie je nič, preto je v test plane krok 1 |
| `world.callScriptedEntity(id, "status.addEphemeralEffect", ...)` | overené vzorom v `glitchmissionmanager.lua` |
| Dragon behavior hľadá `bosshoverposition` cez `loadUniqueEntity` | overené (`dragonboss.behavior`); marker má rovnaké unique id |
| Treasure pool: `item: ["name", count]`, `fill`, `poolRounds` `[0.5, 0]` (nula kôl) | overené vzorom vo vanilla poolooch |
| Recepty: `craftinganvil2` (Forge), `craftinganvil3` (Replicator) | overené vo vanilla `craftinganvil.object` upgradeStages |

### 11.4 Rozhranie pre host (nie je v tomto balíku)

Encounter pošle po `defeated` každému hráčovi, ktorý bol pri bossovi, entity správu `sb2.host.bossReport` (config `messages.report`) s týmto reportom, a zároveň ho uloží do world property `sb2_boss_reports` (kruhový buffer 16):

```json
{ "v": 1, "report_id": "boss:<world_id>:<seq>", "boss_id": "bonedragon", "context": { "kind": "summon" },
  "outcome": "defeated", "level": 6, "players": ["Rasto", "Miro"], "reported_clock": 1234.5,
  "event": { "t": "boss.defeated", "s": 2, "p": { "boss": "bonedragon", "level": 6, "context": "summon", "players": 2 }, "sub": ["pl:Rasto", "pl:Miro"] } }
```

**TODO (host):** handler `sb2.host.bossReport` v player host skripte (outbox -> `sb2.universe.bossReport`), dedupe podľa `report_id`, a v universe hoste `sb2_event_log.append(event)` s `system_key` doplneným z `celestial.currentSystem()`. Kým handler neexistuje, `world.sendEntityMessage` skončí bez odpovede a report ostane v ringu (log: `report boss.defeated ... sent_to=N`).

### 11.5 Test plan (fork, hra vypnutá pri inštalácii)

1. `/spawnitem sb2_ironbeacon`, `sb2_inactiverobot`, `sb2_decoyprincess`; položiť na povrch planéty a použiť: radio správa s bossom, levelom, počtom hráčov a HP ×; log bez `[Error]` so `SB2_BOSS`. Ak správa nepríde, `queueRadioMessage` s tabuľkou nefunguje (predpoklad 11.3).
2. Odmietnutia (každé musí dať radio správu a objekt ostane): pod zemou, loď, outpost, misia (`not_planet`), strop z blokov (`no_sky`), do 40 dlaždíc od `colonydeed` (`colony_near`), druhý summon počas súboja (`fight_active`).
3. Druhá interakcia do 20 s spawne bossa a objekt sa zničí; po 20 s sa vyžaduje nové potvrdenie. Log: `summon boss=... level=... players=... hp_mult=...`, `encounter ... started`.
4. Dreadwing na planéte s threat 2-3: posily, ničenie blokov, po smrti `rewards`, `report boss.defeated`; **overiť, že Penguin Bay (outpost) sa neodomkol** (`/universeflags` alebo návšteva outpostu) a či sa neposunul quest `penguin1`.
5. HP škálovanie: 1 hráč vs 2 hráči; porovnať zdravie (`/debug` alebo health bar) so ×1,5; ak sa nezmení, predpoklad `statusSettings` prepisu neplatí.
6. Bone Dragon: hover nad markerom (`bosshoverposition`), po súboji sa marker odstráni; drop obsahuje 1-3 `dragonbone`.
7. Utekanie: odísť >90 dlaždíc na 60 s: boss zmizne, log `outcome=fled`, v stave sveta žiadny `active`; odlet zo sveta počas súboja a návrat: `outcome=lost` (warn), nový summon funguje.
8. `dropPools`: po smrti sleduj, či padá aj pôvodný pool (kódex Dreadwinga navyše = prepis ignorovaný).
9. Recepty: Forge ukáže Iron Beacon, Replicator Inactive Robot a Decoy Princess (blueprinty z `player.config.patch`).
10. Co-op (2-3 hráči): radio správa `x1.5/x2.0`, jeden report a každý účastník dostane správu v svojom jazyku.

## 12. Záznam smrti všetkých bossov (hook `entityDeath`, F12)

Každý zabitý boss z registra (vanilla aj FU) sa zapíše do Galaxy Event Logu ako `boss.defeated`, nielen summony z tohto dokumentu. Zdroj je world hook `entityDeath(event)` forku (PR DonPerinon/OpenStarbound#5, `doc/lua/openstarbound/hooks.md`); bez hooku (vanilla, starý fork) sa náš kód nikdy nezavolá a nič sa nerozbije.

**Súbory:** `mod/configs/sb2_boss_registry.config` (schema 1: `categories` kategória -> src, `encounter_unique_id_prefixes`, `bosses` = `type`, `kind` monster/npc, `id`, `name_key` = `boss.name.<id>`, `category` summoned/mission/quest/fu/other), `sb2_boss_registry.lua` (validácia s názvom poľa, O(1) `lookup`, `worldSystem`), `sb2_boss_death.lua` (world forwarder + universe `toReport`), `sb2_world_deaths.lua` + `sb2_world_deaths_main.lua` (engine glue, hooky `init/update/entityDeath`), `mod/worldserver.config.patch` (pridá kontext do `scriptContexts`, `test` guard ako pri universe patchi), správa `sb2.universe.bossDeath` v `sb2_host_protocol` + handler `UniverseHost:bossDeath`. Test: `mod/tests/sb2_boss_death_test.lua`.

**Tok:** `entityDeath` -> filter `typeName` (+ `entityType`) v registri (jedno hashovanie, ne-boss končí hneď) -> preskočiť entity encounteru -> payload `{ v, type_name, category, world_id, entity_id, unique_id, killer_uuid, killer_type, position, at, system, level, players, player_count }` -> `universe.sendOwnUniverseMessage("sb2.universe.bossDeath", payload)` -> universe host overí typ znova v registri (neverí world skriptu), zloží report a pošle ho cestou `bossReport` (`sb2_event_emit:onBossReport`). Odpoveď sa čaká v `update`; zlyhanie alebo `ok = false` = retry po 15 s, po 4 pokusoch hlasný error (dedupe je idempotentný).

**Dedupe:** (1) world strana: entity s `uniqueId` začínajúcim `sb2_boss_` (naše summon encountery, `entity_unique_id = "sb2_boss_<seq>"` v `sb2_boss_summon`) sa preskočia, tie hlási encounter sám cez `sb2.host.bossReport`, takže zabitý summon sa nezapíše dvakrát; (2) universe strana: `report_id = "death:<unique id>"`, ak entita unique id nemá, `"death:<world_id>:<entity id>:<typ>:<čas sveta v s>"`; posledných 64 report id v manifeste denníka (prežije reštart), rovnaké ako pri summon reportoch. Hook sa volá raz na serveri, takže co-op = jeden záznam; players v `sub` sú zabijak + hráči na svete (max 4 spolu so `sys:`).

**Záznam:** `boss.defeated` s=2, parametre `boss` (id bossa -> lang `boss.name.<id>`), `context` (src kategórie: summon/mission/quest/fu/other -> lang `boss.src.<src>`), `level` (`world.threatLevel()` zaokrúhlené, 0 ak nie je), `players` (počet hráčov na svete), `system` (zo world id `CelestialWorld:x:y:z:...`, inak `?`). Pôvodný summon report ostáva kompatibilný: jeho `boss` je kľúč z `sb2_bosses.config` (dreadwing, shockhopper, bonedragon) a `context` je `summon`, čo sú rovnaké lang kľúče. Typ udalosti sa zmenil iba tým, že `boss` a `context` sú teraz `lang:` druhy (staré záznamy sa vykreslia rovnako, neznáma hodnota sa ukáže ako kľúč).

**Predpoklady (overiť v hre):** `universe.sendOwnUniverseMessage` vracia promise (`finished/succeeded/result/error`); `event.uniqueId` je uniqueId nastavené pri `world.spawnMonster`; registry sú hádané kategórie (mission/quest/other sú informatívne); `world.entityName` vráti meno hráča.

**Test plan (hra vypnutá pri inštalácii):** (1) `/spawnmonster apeboss` v pozemskom svete, zabiť, v termináli (záložka Udalosti) sa objaví `Boss Big Ape defeated (Mission, level N, 1 players) in system ...`; (2) zabiť obyčajné monštrum a NPC: žiadny záznam, v logu bez `[SB2_DEATHS]`; (3) summon Dreadwing cez `sb2_ironbeacon`: presne jeden záznam (`Summoned`); vanilla beacon (nie náš): tiež jeden; (4) co-op: druhý hráč na svete, jeden záznam, obaja v `sub`; (5) po reštarte zabiť ďalšieho a skontrolovať, že starý sa nezduplikoval; (6) vanilla engine: žiadne chyby pri štarte, kontext sa nenačíta.

---

## Status

- **Verzia**: v1 draft
- **Dátum**: 2026-12-13
- **Fáza**: Design; summony v0.5 implementované (sekcia 11), veliteľov a hostiteľský report ešte nie
- **Cieľová release**: v0.5 (summony, velitelia vojny), v1.0 (pamäť veliteľov, gangy, ekonomickí bossovia)
- **Závislosti**: Event Log (`docs/event-log.md`), Bounty 25 (`war_commander`), FIS `context.external`, universe host a mirror, `docs/raids.md` (kontext `raid_commander`)
