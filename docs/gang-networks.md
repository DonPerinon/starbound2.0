# Siete gangov (`sb2_gangs`) – Design Document (feature 27)

> **Stav:** design v1 draft (2026-12-13), bez kódu. Nápad autora: gangy majú byť v galaxii viditeľné, postupne sa o nich dozvedáme (kto je kde) a keď chytáme silnejších členov, gang postupne slabne. Doc spresňuje návrh dohodnutý v konverzácii; odchýlky sú označené **(spresnenie)** s dôvodom.

Gang je **perzistentný stav galaxie** ako frakcia: má meno, šéfa, poručíkov, radových členov, územie (niekoľko systémov), úkryty a voliteľne patróna (frakciu). Hráči ho najprv poznajú iba ako fámu, postupne skladajú spis (fog of war) a chytaním členov ho oslabujú, kým sa neukáže šéf. Všetko, čo gang robí s galaxiou (ceny, konvoje, odveta), má čitateľný dôvod a záznam v denníku.

Súvisiace: `docs/bounty-integration.md` (25, zákazky, report, sekcia 11), `docs/event-log.md` (formát, register typov), `docs/bosses.md` (26, `gang_warlord`), `docs/raids.md` (08, hostility, odveta), `docs/trade-flow-v01.md` (konvoje), `docs/influence-system.md` (susedstvo, `external`), `docs/economy-system.md` (regional eventy, dôvody), `docs/coop-mirror.md` (F4), `docs/engine-fork.md`, `docs/auto-stations.md`, `docs/planned-features-analysis.md` (07 Regional Heat, 19 Wanted Level, 22 Intel Beacons).

## Out of scope tohto dokumentu
- Nový quest generátor. Všetky súboje s členmi gangu sú arcy vanilla `BountyGenerator` (rovnako ako bounty 25).
- Regional Heat (07) ako systém. Tu je iba rozhranie: gang je hlavný zdroj „pirátskej hrozby“ (sekcia 7.5).
- Vesmírny combat, prepady konvojov ako entity (06), boarding.
- Zmena vanilla Peacekeeper gangov (assignment, capstone, `bountyPoints`). Vanilla gangy ostávajú, ako sú; naše gangy sú paralelná vrstva.
- PvP, gangy riadené hráčmi.

---

## 1. Ciele

| Cieľ | Princíp |
|---|---|
| Gang je viditeľný od začiatku (meno + približný sektor + účinok na ceny), detaily sa odkrývajú | Transparent depth: čo sa deje je jasné, kto a kde je hra |
| Intel **odomyká** silnejšie ciele: poručíka nejde loviť, kým ho nepoznáš a nevieš, kde je | learning curve, zmysluplná slučka, nie grind |
| Každý úlovok viditeľne zníži silu a s ňou dôsledky (ceny, konvoje) | Emergent storytelling: „chytil som poručíka → +12 % zmizlo na +7 %“ |
| Gang sa bráni: rekrutuje, povyšuje, presúva poručíkov, oslabený sa mstí | galaxia žije, tlak času |
| Všetok obsah súbojov je vanilla/FU (bounty arcy, NPC, dungeony); vlastné sú iba dáta a jeden item | FU compatibility first, vanilla-like obsah |
| Co-op: spoločný spis pre celú skupinku, jeden výsledok na cieľ | SP-first, co-op compatible |
| Denný krok < 0,1 ms, nič per frame, stav ≤ 24 KiB | Performance over features |
| Pokazený stav gangov nepokazí ekonomiku | No silent failures, fail-closed |

---

## 2. Výskum: čo vanilla a FU už majú

Stĺpec **O** = overené v súboroch (`C:\Users\rasti\sb_vanilla_unpacked`, `C:\Users\rasti\fu_unpacked`), **P** = predpoklad, overiť testom.

| Fakt | Kde | Dôsledok pre nás | |
|---|---|---|---|
| Vanilla gang je iba tabuľka `{ name, hat, majorColor, capstoneColor }` z `generateGang(seed)`; meno = prefix + mid + suffix z `gang.config` (klobúk môže určovať prefix alebo mid) | `scripts/bountygeneration.lua:97`, `quests/bounty/gang.config` | gang nemá členov, územie ani pamäť; všetko perzistentné musí byť naše | O |
| `generateGang` farby berie z `math.random`, nie zo `seed` → **nie je deterministický** | `bountygeneration.lua:121` | meno vieme zopakovať zo seedu, farby nie; generátor mena robíme vlastný čistý (číta ten istý `gang.config`) a farby z `sb2_prng` | O |
| Nástenka volá `generateGang()` **bez seedu** pri každom novom assignmente; gang žije iba v `assignment` nástenky | `interface/scripted/bountyboard/bountyboardgui.lua:223` | vanilla gangy sú efemérne a náhodné; nedajú sa spojiť s našimi | O |
| `assignment.config` vie podstrčiť **pevný gang** `rankInfo.gang = { name, hat, species }` (Occasus kult, tutoriál „Rowdy Peace Disturbers“) | `quests/bounty/assignment.config:105`, `:135` | precedens: arc s naším gangom stačí odovzdať ako tabuľku, bez patchu | O |
| `generateBountyNpc(gang, colorIndex, withTitle)` používa `gang.species` ako pool rás a kopíruje `name, hat, colorIndex, species` do `scriptConfig.gang` cieľa (klobúk gangu vo farbe) | `bountygeneration.lua:184–241` | rasa členov podľa archetypu/patróna a vizuálna identita gangu (klobúk + farba) fungujú bez zmeny vanilly | O |
| `generateBountyNpc` berie všetku náhodu z `self.rand` (seed generátora) a `root.npcVariant(..., npcSeed)` | `bountygeneration.lua:191–198` | rovnaký seed + rovnaký gang = rovnaký člen (meno, tvár) v spise aj v arcu | O (kód), P (determinizmus `npcVariant` s rovnakým seedom) |
| Arc spawnuje radových členov typu `gangmember` (`spawnConfig.gangMember`) s klobúkom gangu | `bountygeneration.lua:243–263`, `:868`, `npcs/bounty/gangmember.npctype` | „radoví“ vizuálne existujú už vo vanille; v arcoch poručíkov ich uvidíš | O |
| Stopy v arcoch: výsluch NPC (`clue_npcs.config`, dialógy `interrogateStart/End`), predmety, skeny, objekty; dungeony `safehouse`, `undergroundsafehouse`, `boat`, `vault` s tagmi `clue_*`, `npc_bounty` | `quests/bounty/clue_*.config`, `dungeons.config` | „výsluch“, „sken“ a „úkryt“ majú hotový vanilla obsah; náš úkryt = svet, kde arc končí v `safehouse` | O |
| Či `generateBountyArc(target, worlds)` umiestni koncový krok na **prvý** svet zo zoznamu | `bountygeneration.lua` | potrebujeme, aby arc poručíka/šéfa skončil v systéme úkrytu | P (overiť, test 12.2 bod 4) |
| FU mení `gang.config` (odstráni farebné prefixy, pridá „Murderous“, „Hellbound“, … , 85 operácií), `bounty.config` (17 rás), nemení `bountygeneration.lua` ani nástenku | `fu_unpacked/quests/bounty/gang.config.patch` | náš generátor mien číta `gang.config` za behu → automaticky má FU mená | O |
| FU má pirátske NPC (`piratecaptain`, `pirateguard`) iba v dungeone `piratesubmarine` (hylotl dedina) | `fu_unpacked/npcs/dungeon/pirates/`, `dungeons/hylotl/hylotlvillage/piratesubmarine.json` | kandidát na výzbroj/vzhľad archetypu `pirates` vo v1.0, nie na spawn | O |
| Mená gangov sú anglické zlepence | `gang.config` | v sk/cs ostávajú anglické (vlastné mená, ako vanilla); preklad zlepencov by rozbil gramatiku | O |

---

## 3. Model gangu

### 3.1 Zloženie

| Člen | Počet (default, archetyp mení) | Váha v sile | Ako sa loví | Čo dá úlovok |
|---|---|---|---|---|
| Šéf (`boss`) | 1 | 0,30 | iba keď je **odhalený** (3.4) | rozpad alebo nástupca (3.5) |
| Poručík (`lieutenant`) | 3–5 | 0,45 spolu (rovným dielom) | iba keď je **identifikovaný a lokalizovaný** | −sila, 2 intel fakty, odkryje šéfa po páde posledných |
| Radoví (`ranks`) | počítadlo 6–12 (žiadne mená) | 0,25 × `ranks / ranks_max` | vždy (zákazka na radového) | −1 radový, 1 intel fakt |

```
strength = 0.30 × boss_alive + 0.45 × (lieutenants_active / lieutenants_max) + 0.25 × (ranks / ranks_max)
```

Sila sa prepočíta iba pri zmene (úlovok, rekrutácia, povýšenie), nie každý deň. UI ju ukazuje ako pásmo vždy a ako presné % od úrovne „Spis“ (sekcia 9).

### 3.2 Archetypy (JSON, `sb2_gangs.config:archetypes`)

| Archetyp | Účinok na ceny | Konvoje | Patrón | Rasy členov |
|---|---|---|---|---|
| `pirates` | `+risk` všetky kategórie (`["*"]`), max +15 % | oneskorenie, šanca 0,30 × sila | voliteľný (20 %) | zmes vanilla rás |
| `smugglers` | `+risk` `medicine`, `advanced_component`, max +20 % | bez oneskorenia | voliteľný (40 %) | zmes |
| `mercenaries` (žoldnieri) | `+risk` `fuel`, `food`, max +12 % | oneskorenie konvojov **rivalov patróna**, 0,40 × sila | **povinný** | `home_races` patróna + zmes |

Kategórie sú tie z `sb2_economy_tags` (ore, food, fuel, refined_metal, medicine, advanced_component). Extension mod pridá archetyp patchom `add` (stabilná schéma od prvého vydania).

### 3.3 Územie a úkryty

Galaxia modu nemá explicitný graf systémov; susedstvo je Čebyšev vzdialenosť `world_coords` známych staníc ≤ `neighbour_distance` (influence 3.3). Gang preto stavia územie z **known_stations** (lazy pravidlo: gang nevznikne tam, kde nikto nebol).

- **Územie**: 2–5 `system_key` tvoriacich súvislý zhluk pod `neighbour_distance`; ak zhluk neexistuje, 1 systém.
- **Výber miesta (spresnenie)**: gangy žijú „v medzerách“. Skóre systému = `1 − max_influence(systém)` + malý `sb2_prng` tie-break; preferuje sa pohraničie a spor frakcií. Systém s územím iného gangu sa nevyberá.
- **Domov** (`home`): systém s najnižším vplyvom v zhluku; tam je úkryt šéfa.
- **Úkryty**: 1 na šéfa (v `home`) + 1–2 ďalšie v území. Úkryt je **systém**; konkrétny svet sa určí pri prvej stavbe arcu na klientovi (`findWorlds`, preferuje typy s dungeonom `safehouse`) a klient ho pošle späť (`hideout.world`, prvý zápis vyhráva, potom je pevný).
- **Rough sector** (úroveň Fáma): stred zhluku + posun `sb2_prng` do `rumor_jitter` (2) a polomer `rumor_radius` (4). Mapa kreslí rozmazaný kruh, nie presné systémy.

### 3.4 Dynamika (denný krok)

| Proces | Pravidlo (default) | Dôvod |
|---|---|---|
| Rekrutácia | `ranks +1` každé `recruit_days` (3), ak žije šéf a aspoň 1 poručík; strop `ranks_max` | tlak času, gang nie je statický cieľ |
| Povýšenie | voľný slot poručíka sa obsadí po `promote_days` (8), ak žije šéf a `ranks ≥ 3` (`ranks −2`); **nový poručík je neznámy** (nový seed, intel slotu sa stratí) | „rýchlo, kým sa nespamätajú“ |
| Presun poručíka | každých `relocate_days` (5) sa poručík presunie na iný systém územia; lokalizácia v spise **zastará** (identita ostáva) | intel stárne, treba ho obnovovať |
| Odhalenie šéfa | keď `lieutenants_active ≤ boss_expose_at` (1), šéf je `exposed`: spis ukáže jeho identitu a úkryt, na nástenke pribudne zákazka na šéfa | priamo nápad autora („keď padnú poručíci, objaví sa šéf“) |
| Skrytie šéfa | ak povýšenie vráti `lieutenants_active` nad prah, šéf sa po `rehide_days` (3) znovu skryje (už odhalená identita ostáva, úkryt nie) | okno príležitosti, nie trvalý stav |
| Vznik nových gangov | cieľový počet `min(max_active, floor(known_systems / systems_per_gang))` = `min(4, ⌊N/6⌋)`; najviac 1 nový za `spawn_interval_days` (5); prvý gang najskôr pri 6 známych systémoch | hustota rastie s preskúmanou galaxiou |

Všetko deterministické (`sb2_prng.hash(world_seed, "gang", gang_id, day, proces)`), poradie gangov podľa `gang_id`.

### 3.5 Pád šéfa: rozpad alebo nástupca

Po úlovku šéfa v dennom kroku:

```
p_successor = clamp(successor_base (0.5) × ranks / ranks_max + (patron ? 0.2 : 0), 0, 0.8)
roll        = sb2_prng.unit(world_seed, "gang_succ", gang_id)
```

- `roll < p_successor` a `ranks ≥ 3` → **nástupca**: nový gang s 1 systémom územia predchodcu, sila štart 0,4 (1 poručík, šéf skrytý, `ranks = predchodca.ranks / 2`), meno odvodené („<mid> Remnants“ alebo nové meno zo seedu), `predecessor` odkaz. Intel o nástupcovi začína na úrovni Stopa (poznáme ich, odkiaľ prišli).
- inak **rozpad**: gang `dissolved`, účinky na ceny sa skončia (štandardný decay DPS), záznam ide do `archive`.

Percento nástupcu je vidieť v spise pri odhalenom šéfovi („šanca nástupcu 35 %: 7 radových zostáva“), takže vyčistiť radových pred šéfom je vedomá voľba.

---

## 4. Intel (fog of war)

### 4.1 Rozsah znalostí: zdieľaný pre skupinku

**Rozhodnutie (odporúčanie): intel je zdieľaný**, jeden spis na gang v universe stave. Galaxia je jedna, skupinka hrá spolu, mirror pošle iba to, čo skupina vie. Každý fakt si pamätá, kto ho odkryl (`by`, meno hráča) a kedy; UI to ukáže („odhalil Miro, deň 162“). Per-hráč intel je mimo rozsahu (násobí stav, mirror aj UI a v trust-based skupine nič neprináša).

### 4.2 Fakty

Intel sú **diskrétne fakty**, nie skryté číslo. Každý zdroj dá buď fakt, alebo bod fámy; `rumor_per_fact` (3) bodov fámy = 1 fakt.

| Fakt | Čo odkryje | Stárne? |
|---|---|---|
| `exists` | meno, archetyp, klobúk gangu, rough sector, pásmo sily | nie (známe od vzniku gangu) |
| `territory:<system>` | jeden systém územia | nie |
| `ranks` | presný počet radových a odhad rekrutácie | nie (ďalej sa aktualizuje) |
| `lt_id:<slot>` | identita poručíka (portrét, meno, rasa) | nie (pokiaľ ho nevymenia povýšením) |
| `lt_loc:<slot>` | systém, kde poručík je | áno, `relocate_days` |
| `hideout:<id>` | systém úkrytu (a svet, ak je určený) | nie |
| `patron` | frakcia patróna + dôkaz (záznam denníka) | nie |
| `boss_id` | identita šéfa | nie |
| `boss_loc` | úkryt šéfa aktívny (iba keď `exposed`) | áno, pri skrytí |

**Poradie odkrývania** (keď zdroj nedá konkrétny fakt): `territory` → `ranks` → `lt_id` → `lt_loc` → `hideout` → `patron` → `boss_id`; v rámci kategórie deterministicky podľa slotu. Zdroj môže mať vlastné preferencie (4.3). Fakt, ktorý už je známy, sa preskočí; ak niet čo odkryť, bod sa uloží do fámy (nikdy sa nestratí ticho, UI ukáže „spis kompletný“).

### 4.3 Zdroje stôp a väzba na vanilla bounty

| Zdroj | Mechanizmus | Výnos | Preferovaný fakt | Verzia |
|---|---|---|---|---|
| **Vanilla bounty v území** (ľubovoľný plagát Peacekeeperov, `systems` reportu ∩ územie ≠ ∅) | existujúci bounty report 25 (watcher, `newBountyEvents`), server iba skontroluje územie | 1 bod fámy (minor), 2 (major/capstone) | `territory` | v0.5 |
| **Zákazka na radového** `gang_member` | nový `kind` v kontraktoch 25, arc `BountyGenerator` s naším gangom (`gang = { name, hat, species, colorIndex = majorColor }`) | `ranks −1`, 1 fakt, 30 % šanca na Datapad | `lt_id` | v0.5 |
| **Zákazka na poručíka** `gang_lieutenant` | ponuka **iba** pre `lt_id` + čerstvé `lt_loc`; cieľ = seed poručíka, arc končí v jeho systéme (P z 2) | poručík `caught`, 2 fakty, Datapad istý | `hideout`, `patron`, ďalší `lt_id` | v0.5 |
| **Zákazka na šéfa** `gang_boss` | ponuka iba pri `exposed` + `boss_id`; koniec arcu `capture_bounty` v úkryte šéfa (vanilla `safehouse`) | 3.5 | – | v0.5 (vanilla cieľ), v1.0 `gang_warlord` |
| **Datapad gangu** `sb2_gang_datapad` (nový item, vanilla štýl, `consumable`) | reward zákazky (`sb2_bounty_report` ho vloží); použitie pošle report `datapad` s `gang_id` a seedom | 1 fakt | váženo: `lt_loc` 0,4, `hideout` 0,3, `patron` 0,3 | v0.5 |
| **Informátor** (tlačidlo v termináli `sb2_market` na stanici v území alebo susedstve) | `player.consumeCurrency`, potom správa; strop 1 / gang / ekonomický deň pre celú skupinku | 1 bod fámy, cena `informant_price` (300 px × tier stanice) | `lt_loc` (čerstvé lokácie, „počul som, že ho videli v …“) | v0.5 |
| Výsluch živého zajatca | „dead or alive“ voľba nového combatu/boardingu (bounty 8) | +1 fakt navyše | `boss_id` | v1.0 |
| Zachytená správa | obrana konvoja (06), Market Intel Beacon (22) v území | 1 fakt | `patron` | v1.0 |
| Sken a objekty v úkryte | vlastný dungeon úkrytu s vlastnými `clue_objects` (vanilla tvar) | 1 fakt | `hideout` | v1.0 |

**Spresnenie oproti dohode**: výsluch NPC a sken sú vo vanilla arcoch **vnútri questu** a nedajú sa zachytiť bez `replace` skriptov (`bounty-integration.md` 2.6). Vo v0.5 sú preto „súčasťou“ zákazky (stopy po ceste k poručíkovi) a intel dá až dokončenie; samostatný výsluch a sken prídu s vlastným obsahom vo v1.0.

Zákazky na gang idú **cez existujúci mechanizmus 25** (offer v `sb2_bounty_state`, prijatie na nástenke Peacekeeperov, `sb2_bounty_report`, dedupe, „prvý rieši“). Tento doc pridáva tri `kind`y a nahrádza rezervovaný `gang_crackdown` z bounty docu. Vlastný strop `gang_offers_max` (4), aby gangy nevytlačili frakčné zákazky (otvorená otázka 7).

| `kind` | Ponuka existuje, keď | Strop | Odmena (vanilla základ × FU násobok ranku) |
|---|---|---|---|
| `gang_member` | gang aktívny, `ranks > 0` | 1 na gang | `minorPlanet` |
| `gang_lieutenant` | `lt_id` + `lt_loc` nie starší než `relocate_days` | 1 na poručíka | `majorGang` |
| `gang_boss` | `exposed` + `boss_id` | 1 na gang | `capstone` základ (2500/25/5) |

Ponuka zanikne pri presune poručíka (už prijatý arc sa dohrá; efekt `void` s dôvodom „presunul sa“, odmena ostáva, vzor bounty 7).

---

## 5. Odveta oslabeného gangu

| Spúšťač | Pravidlo |
|---|---|
| Úlovok hráča zníži silu pod `retaliation_threshold` (0,5) a šéf žije | `grudge = true`, najviac 1 odveta na gang za `retaliation_cooldown_days` (10) |

| Forma | Efekt | Verzia |
|---|---|---|
| **Vendeta** | na `vendetta_days` (3) šanca oneskorenia konvojov × 2 a `risk` na cene + 50 % (zo zníženej sily); denník `gang.retaliation` s príčinou (úlovok hráča) | v0.5 |
| Nájazd na kolóniu | vstup `gang_retaliation` do `docs/raids.md` 4.1 s útočníkom `gang:<id>` (zostava z archetypu, `fallback` bandit); raids musí akceptovať ne-frakčného útočníka | v1.0 (s fázou A nájazdov) |
| Nájomný vrah | encounter z 19 Wanted Level (FU `elitebountyhunter` ako základ, bez patchu) na hráča, ktorý úlovok spravil | v1.0 |

Odveta je vždy ohlásená (rádio + denník), nikdy z ničoho.

---

## 6. Dôsledky v galaxii

| Systém | Čo gang robí | Ako | Verzia |
|---|---|---|---|
| Ceny (DPS) | regional event `gang_<id>` na známych staniciach v území, `magnitude = round(archetype.max_risk × strength, 0.01)`, kategórie z archetypu, `expires_day = d + 2` (obnovuje sa denne) | hook-inbox ako blokáda; dôvod `reason.gang_risk` s parametrami („+12 % riziko pirátov (Steel Snakes)“; pri neznámom mene „neidentifikovaný gang“); neskladá sa medzi gangmi na tej istej stanici (`max`) | v0.5 |
| Konvoje | nový konvoj so zdrojom alebo cieľom v území: `p = raid_chance × strength` → `convoy.delayed` o `gang_delay_days` (1), príčina = posledný záznam gangu | rovnaký mechanizmus ako blokádne oneskorenie v trade flow; `convoy.lost` až s 06 | v0.5 / v1.0 |
| Frakcie | patrón: žoldnieri oneskorujú iba konvoje frakcií vo vojne alebo s najvyššou agresiou voči patrónovi; odhalenie patróna dá FIS `external` vplyv patróna v území −0,03 („dôkaz o spolupráci“) | `context.external` (FIS jediný zapisovateľ) | v0.5 (efekt odhalenia), v1.0 (utility akcia `SPONSOR_GANG`, personality Opportunist) |
| Bounty (25) | zákazky 4.3; vanilla bounty v území = fáma | existujúci report | v0.5 |
| Bossovia (26) | šéf vo v0.5 = vanilla `bountytarget` s titulom, klobúkom a `capstoneColor`; vo v1.0 `gang_warlord` (`sb2_commander`-like + vojnový stroj) | **spresnenie bosses.md 3.2**: spúšťač `gang_warlord` je odhalenie šéfa v tomto doku, nie Regional Heat | v0.5 / v1.0 |
| Nájazdy (08) | odveta 5 | hostility vstup | v1.0 |
| Regional Heat (07) | keď 07 existuje, gang posiela `heat_delta = strength × heat_per_strength` a priamy cenový event sa vypne (`price_via_heat`, vzor bounty 3.5) | žiadne dvojité počítanie | po 07 |
| Denník (23) | všetko v sekcii 8.4 s príčinami | `sb2_event_log.append` | v0.5 |

Pravidlo efektov ako v bounty 3.4: reporty sa prijmú hneď (záznam „pending“), stav gangu a dôsledky sa menia v dennom kroku (determinizmus, catch-up).

Poradie v `sb2_economy_day.universeDay` pre deň `d`: (1) trade flow (už vidí oneskorenia gangov z `d−1`), (2) bounty efekty, **(2b) `sb2_gang_rules.dayTick`** (pending úlovky, rekrutácia, presuny, odhalenie, nástupca, vznik gangov, `external` delty, regional eventy), (3) FIS, (4) bounty kontrakty refresh (vidí nový stav gangov), (5) hook-inbox.

---

## 7. Dátové štruktúry

Konvencie: `schema_version` v každom perzistentnom JSON, správy majú `v`, migrácie cez `sb2_migrations` s backupom, žiadne gangy ani archetypy natvrdo v Lua.

### 7.1 Config `mod/configs/sb2_gangs.config`

```json
{
  "schema_version": 1,
  "enabled": true,
  "spawn": { "systems_per_gang": 6, "max_active": 4, "spawn_interval_days": 5, "min_known_systems": 6,
             "territory_size": [2, 5], "hideouts_extra": [1, 2], "max_archive": 10 },
  "members": { "lieutenants": [3, 5], "ranks_max": [6, 12], "weights": { "boss": 0.30, "lieutenants": 0.45, "ranks": 0.25 } },
  "dynamics": { "recruit_days": 3, "promote_days": 8, "promote_rank_cost": 2, "relocate_days": 5,
                "boss_expose_at": 1, "rehide_days": 3, "successor_base": 0.5, "successor_patron_bonus": 0.2,
                "successor_max": 0.8, "successor_strength": 0.4 },
  "intel": { "scope": "shared", "rumor_per_fact": 3, "rumor_radius": 4, "rumor_jitter": 2,
             "order": ["territory", "ranks", "lt_id", "lt_loc", "hideout", "patron", "boss_id"],
             "sources": {
               "vanilla_bounty": { "rumor": { "minor": 1, "major": 2, "capstone": 2 } },
               "gang_member":    { "facts": 1, "prefer": ["lt_id"], "datapad_chance": 0.3 },
               "gang_lieutenant":{ "facts": 2, "prefer": ["hideout", "patron", "lt_id"], "datapad_chance": 1.0 },
               "datapad":        { "facts": 1, "weights": { "lt_loc": 0.4, "hideout": 0.3, "patron": 0.3 } },
               "informant":      { "rumor": 1, "prefer": ["lt_loc"], "price_per_tier": 300, "per_gang_per_day": 1 } } },
  "retaliation": { "threshold": 0.5, "cooldown_days": 10, "vendetta_days": 3, "delay_mult": 2.0, "risk_mult": 1.5 },
  "effects": { "price_label_prefix": "gang_", "reason_key": "reason.gang_risk", "stack": "max", "price_days": 2,
               "gang_delay_days": 1, "patron_reveal_influence": -0.03, "price_via_heat": false, "heat_per_strength": 0.3 },
  "archetypes": {
    "pirates":     { "name_key": "gang.archetype.pirates", "max_risk": 0.15, "categories": ["*"], "raid_chance": 0.30,
                     "patron_chance": 0.2, "species": null },
    "smugglers":   { "name_key": "gang.archetype.smugglers", "max_risk": 0.20, "categories": ["medicine", "advanced_component"],
                     "raid_chance": 0.0, "patron_chance": 0.4, "species": null },
    "mercenaries": { "name_key": "gang.archetype.mercenaries", "max_risk": 0.12, "categories": ["fuel", "food"],
                     "raid_chance": 0.40, "patron_chance": 1.0, "raid_targets": "patron_rivals", "species": "patron_home_races" }
  },
  "names": { "source": "/quests/bounty/gang.config", "successor_suffix_key": null },
  "caps": { "state_max_bytes": 24576, "max_reports_per_day": 32, "resolved_ring": 256 }
}
```

`species: null` = pool z `bounty.config:npc.species` (s FU rasami). Validácia pri init: váhy sa sčítajú na 1,0, `boss_expose_at < lieutenants.min`, neznámy archetyp/kategória/fakt v `order` = chyba s názvom poľa; gangy sa nespustia, zvyšok modu beží.

### 7.2 Universe stav `sb2_gang_state` (schema 1)

```json
{
  "schema_version": 1,
  "next_gang_seq": 4,
  "last_spawn_day": 150,
  "gangs": {
    "g_0003": {
      "archetype": "pirates", "seed": 7731902, "name": "Steel Snakes Syndicate", "hat": "eyepatchhead", "colors": [4, 9],
      "species": null, "patron": "apex", "status": "active", "created_day": 150, "predecessor": null,
      "territory": ["system_120_455_7", "system_121_456_2", "system_122_455_9"], "home": "system_122_455_9",
      "rumor_center": [121, 455], 
      "hideouts": [ { "id": "h1", "system": "system_122_455_9", "world": null, "boss": true },
                    { "id": "h2", "system": "system_120_455_7", "world": [120, 455, 7, 3], "boss": false } ],
      "boss": { "seed": 99012, "status": "hidden", "exposed_day": null },
      "lieutenants": [ { "slot": 1, "seed": 551, "status": "active", "system": "system_121_456_2", "moved_day": 160, "since_day": 150 },
                       { "slot": 2, "seed": 552, "status": "caught", "caught_day": 158, "caught_by": "Miro" },
                       { "slot": 3, "seed": null, "status": "vacant", "vacant_since": 158 } ],
      "ranks": { "count": 7, "max": 10, "last_recruit_day": 159 },
      "strength": 0.61,
      "grudge": { "active": false, "until_day": null, "last_day": null },
      "intel": {
        "rumor": 2,
        "facts": { "territory": ["system_120_455_7"], "ranks": true, "lt_id": [1], "lt_loc": { "1": 160 },
                   "hideout": ["h2"], "patron": false, "boss_id": false },
        "by": { "lt_id:1": ["Rasto", 156], "hideout:h2": ["Miro", 158] }
      },
      "log": { "emerged": 1840, "last": 1931 }
    }
  },
  "archive": [ { "id": "g_0001", "name": "Rowdy Bears", "ended_day": 149, "cause": "boss_caught", "successor": "g_0002" } ],
  "pending": [ { "report_id": "sb2:bo_0042:...", "gang": "g_0003", "kind": "gang_lieutenant", "slot": 1, "player": "Rasto", "apply_day": 161 } ],
  "resolved": [ "sb2:bo_0040:..." ],
  "daily": { "day": 160, "reports": 2, "informant": { "g_0003": 160 } },
  "stats": { "spawned": 3, "dissolved": 1, "successors": 1, "caught": { "ranks": 9, "lieutenants": 4, "bosses": 1 } },
  "migration_history": []
}
```

| Pole | Poznámka |
|---|---|
| `seed` gangu a členov | člen (meno, tvár, rasa) sa **neukladá**; klient ho odvodí `generateBountyNpc` zo seedu (spis aj arc, rovnaký výsledok, 2) |
| `name`, `hat`, `colors` | uložené pri vzniku (update `gang.config` nesmie premenovať existujúci gang) |
| `world` úkrytu | `null`, kým ho prvý klient neurčí (3.3); prvý zápis vyhráva |
| `intel.facts.lt_loc` | slot → deň lokalizácie; zastaraná, ak `moved_day > hodnota` |
| `status` | `active` → `exposed` (šéf odhalený) → `dissolved`; nástupca je nový záznam |

### 7.3 Správy (protokol v1)

| Správa | Smer | Telo |
|---|---|---|
| `sb2.host.gangReport` → `sb2.universe.gangReport` | klient → host → universe | `{ v, report_id, source = "datapad"|"informant"|"hideout_world", gang, player, seed?, hideout?, world? }`; úlovky zo zákaziek idú existujúcim `bountyReport` (25) s `offer_id` |
| `sb2.host.gangDossier` | panel → host | `{ v, gang? }` → filtrovaný spis (iba známe fakty), request cesta pre klienta bez zrkadla |
| odpoveď universe | – | `{ ok, result = "accepted"|"duplicate"|"rejected", reason?, revealed? = [fakt], apply_day? }` |

`report_id` datapadu = `dp:<gang>:<item seed>` (item nesie unikátny seed v parametroch), informátora = `inf:<gang>:<day>`. Datapad z rozpadnutého gangu: `void` s hláškou, item sa spotrebuje.

### 7.4 Denník udalostí (`sb2_event_types.config`, `add` patch)

| `t` | `s` | Parametre | Príčiny `c` |
|---|---|---|---|
| `gang.emerged` | 2 | `gang`, `archetype`, `sector` (system) | najslabší vplyv frakcie / predchodca |
| `gang.intel` | 1 | `gang`, `fact` (enum), `player` | report (bounty / datapad / informátor) |
| `gang.member_caught` | 2 | `gang`, `rank` (`ranks`/`lieutenant`), `name`, `player`, `strength` | `bounty.contract_resolved` |
| `gang.lieutenant_promoted` | 2 | `gang` | – |
| `gang.boss_exposed` | 3 | `gang`, `system` | posledný `gang.member_caught` poručíka |
| `gang.boss_caught` | 3 | `gang`, `name`, `player` | `gang.boss_exposed` |
| `gang.dissolved` / `gang.successor` | 3 | `gang`, (`successor`) | `gang.boss_caught` |
| `gang.retaliation` | 3 | `gang`, `form`, `days` | `gang.member_caught` |
| `gang.patron_revealed` | 3 | `gang`, `faction`, `player` | `gang.intel` |

**Aditívna zmena event-log docu** (otvorená otázka 9): nový druh parametra `gang` (vykreslí meno z mirroru/stavu, fallback id) a `name` (doslovný reťazec ≤ 32 znakov, neprekladá sa; meno člena z arcu), subjekt `gng:<gang_id>`. Bez toho by denník písal iba „poručík gangu“.

### 7.5 Zrkadlo (F4)

- `g/<gang_id>`: **filtrovaný spis** (iba známe fakty + pásmo sily, efekty, ponuky), ~400–800 B. Skryté fakty nikdy neopustia server (lacné a UI nemôže omylom prezradiť).
- `gi`: index `{ ids, archive_count }` ~100 B.
- Pri 4 aktívnych gangoch ≤ 3,5 KB; aktualizácia s denným krokom a pri prijatí reportu (throttle 10 s ako commit doručenia).

### 7.6 Bajtový rozpočet (mod storage 4 MiB; denník má vlastné úložisko)

| Spotrebiteľ | Rozpočet |
|---|---|
| Stanice | ≤ 3,0 MiB |
| Universe ekonomika + sekcie | ≤ 384 KiB |
| `sb2_faction_state`, `sb2_bounty_state` | po ≤ 64 KiB |
| `sb2_boss_state`, `sb2_raid_state` | po ≤ 32 KiB |
| **`sb2_gang_state`** | **≤ 24 KiB** (`state_max_bytes`) |

Odhad: aktívny gang ~1,2–1,6 KB (5 poručíkov, 3 úkryty, 5 systémov, intel), 4 gangy ≈ 6,5 KB, archív 10 × 120 B, pending + ring ≈ 4 KB → ~12 KB, polovica stropu. Pri prekročení sa najprv skráti archív a `resolved`, potom `intel.by` (atribúcia), warn v logu s počtom; stav hry sa nikdy neskracuje.

---

## 8. UI

### 8.1 Úrovne intel (odvodené z faktov, nie uložené)

| Úroveň | Podmienka | Stručne |
|---|---|---|
| **0 Fáma** | iba `exists` | vieme, že gang je, ako sa volá a približne kde |
| **1 Stopa** | ≥ 1 `territory` alebo `ranks` | vieme, kde pôsobí a aký je veľký |
| **2 Spis** | ≥ 1 `lt_id` alebo `hideout` | poznáme konkrétnych ľudí a miesta, presná sila |
| **3 Úplný spis** | `patron` známy (alebo gang bez patróna potvrdený) a `boss_id` | vieme, kto za tým stojí a kto ho vedie |

### 8.2 Čo vidno na každej úrovni (podklad pre mockup)

| Prvok | 0 Fáma | 1 Stopa | 2 Spis | 3 Úplný spis |
|---|---|---|---|---|
| Hlavička | meno gangu, ikona klobúka vo farbe gangu, archetyp („piráti“), deň vzniku | + „aktívny v N systémoch“ | + počet známych/celkových členov | + patrón (vlajka frakcie) |
| Sila | pásmo slovom a farbou: Silný (≥ 0,7) / Oslabený (0,4–0,7) / Rozpadá sa (< 0,4); prázdny pruh s ? | pásmo + trend šípka (rast/pokles za 3 dni) | presné % a rozpad (šéf 30 / poručíci 27 / radoví 18) | + „šanca nástupcu 35 %“ pri odhalenom šéfovi |
| Územie | rozmazaný kruh na mape (`rumor_radius`), text „sektor okolo X“ | známe systémy šrafované vo farbe gangu, „2 z ? systémov“ | rovnako | rovnako |
| Úkryty | – | – | ikona úkrytu na známych systémoch (domček s lebkou), svet ak je určený | + úkryt šéfa (korunka) keď `exposed` |
| Poručíci | „? poručíci“ | počet slotov ako siluety „3–5 poručíkov“ (presne až s `ranks`) | karta za slot: portrét (vanilla NPC s klobúkom gangu), meno, rasa, „naposledy v X (pred 2 dňami)“, stav lokácie (čerstvá / zastaraná / neznáma), stav (aktívny / chytený / voľné miesto, „povýšenie o 3 dni“); neznámy = silueta s ? | rovnako |
| Šéf | silueta s ? | silueta s ? | silueta, text „skrytý, kým majú aspoň 2 poručíkov“ | portrét a meno; pri `exposed` banner „ŠÉF ODHALENÝ, úkryt v X, okno 3 dni“ |
| Radoví | – | presný počet „7/10“, „ďalší nábor o 2 dni“ | rovnako | rovnako |
| Dôsledky | riadok dôvodu ceny ako na staniciach („+12 % riziko pirátov“) a zoznam postihnutých **známych** staníc | + oneskorenia konvojov za 5 dní | + rozpis na kategórie | + väzba patróna („oneskoruje iba konvoje Floranov“) |
| Pokrok intel | „Fáma 2/3 do ďalšej stopy“ (bodky) | „3 z 5 poručíkov identifikovaných“, „1 z 3 úkrytov“ | rovnako | „spis kompletný“ |
| Zákazky | „Na nástenke Peacekeeperov: radový člen“ | rovnako | + zákazky na lokalizovaných poručíkov s odmenou | + zákazka na šéfa |
| Atribúcia | – | „odhalil Rasto, deň 156“ pri každom fakte (tooltip) | rovnako | rovnako |
| Akcie | Informátor (cena, „dnes už použité“) | rovnako | rovnako | rovnako |
| Denník | odkaz „Udalosti gangu“ (filter `gng:`) | rovnako | rovnako | rovnako |

**Mapa sektora**: vo v0.5 v záložke **Gangy** terminálu `sb2_market` malá canvas mapa (ScriptPane canvas stačí, engine-fork F5 je až pre v1.0 mapu): známe stanice ako body, gangy ako kruh (Fáma) alebo šrafované systémy (Stopa+), ikony úkrytov, piny poručíkov s vekom lokácie, korunka šéfa. Zoznam gangov vľavo, spis vpravo. Archív rozpadnutých gangov dole (meno, deň, kto chytil šéfa, nástupca).

Navrhované mockupy: `10_gang_dossier` (úroveň 2, jeden poručík chytený, jeden lokalizovaný, jeden neznámy) a `11_gang_map` (dva gangy, jeden na úrovni Fáma, druhý s odhaleným šéfom).

---

## 9. Co-op

| Situácia | Správanie |
|---|---|
| Spis | jeden pre skupinku, zrkadlo `g/<id>`; fakt nesie meno toho, kto ho odkryl |
| Dvaja prijmú zákazku na toho istého poručíka | každý vlastný arc (iné `questId`, rovnaký cieľ zo seedu); prvé dokončenie rieši (sila, intel), ostatní plná odmena bez efektu, „už chytený hráčom X“ (bounty rozhodnutie 7) |
| Datapad | item sa dá dať kamarátovi; efekt raz (`report_id` zo seedu itemu) |
| Informátor | strop 1 / gang / deň pre celú skupinku; druhý dostane „dnes už použil Miro“, peniaze sa nestrhnú (kontrola pred `consumeCurrency` cez mirror + server `rejected` → vrátenie, vzor raids 13) |
| Odveta | mieri na skupinku (spoločná), nájomný vrah (v1.0) na konkrétneho hráča z úlovku |
| Host offline | reporty v outboxe klienta (25), server idempotentný |
| Klient bez F4 | `sb2.host.gangDossier` request cesta |

---

## 10. Výkon

| Miesto | Frekvencia | Cena |
|---|---|---|
| `sb2_gang_rules.dayTick` | raz za ekonomický deň | O(G × (L + T)) ≤ 4 × 10 + O(nové konvoje) hash lookup; < 0,1 ms |
| Vznik gangu | ≤ 1 za 5 dní | O(known_systems²) zhluk pod `neighbour_distance` pri ~60 systémoch = 3600 porovnaní, raz za 5 dní |
| Report | pri udalosti | O(1) dedupe, výber faktu O(fakty ≤ 20) |
| Spis na klientovi | pri otvorení | `generateBountyNpc` pre identifikovaných členov (≤ 6 na gang), cache na session, mimo ticku entity |
| Mirror | denne / throttle | ≤ 3,5 KB |

Žiadny per-frame kód, žiadne entity mimo arcov (gangy nemajú NPC v galaxii, kým nikto nehrá zákazku).

---

## 11. Zlyhania a edge cases

| Prípad | Správanie | Trieda |
|---|---|---|
| `sb2_gang_state` neznámej verzie / poškodený | fail-closed: gangy vypnuté pre session, stav sa neprepíše, error; ekonomika, FIS, bounty bežia (gang kindy sa neponúkajú) | P1 |
| Config nevalidný | gangy sa nespustia, chyba s názvom poľa | P1 |
| `gang.config` chýba alebo je prázdny (FU/iný mod) | nový gang dostane meno z `names.fallback` („Gang #3“) + warn raz; existujúce gangy majú meno uložené | P2 |
| Systém územia zmizne z `known_stations` | ostáva v území (je to iba kľúč); ak zmiznú všetky, gang sa rozpadne s dôvodom `no_territory` | – |
| Gang bez známej stanice v území | žiadny cenový event, spis to povie („bez známej stanice“); nič sa nestratí ticho | – |
| Poručík sa presunie počas prijatého arcu | arc sa dohrá; úlovok sa počíta (cieľ je ten istý seed), iba lokalizácia sa obnoví | – |
| Úlovok poručíka, ktorého medzitým nahradili | `void` (seed nesedí so slotom), odmena ostáva, denník to zapíše | – |
| Úlovok šéfa po jeho skrytí | počíta sa (arc bol platný pri prijatí) | – |
| `generateBountyNpc` dá na inom klientovi iné meno (nedeterministické `npcVariant`) | test 12.2 bod 3; ak sa potvrdí, meno sa ukladá na server pri prvom zostavení arcu (`name` ≤ 32) | P (overiť) |
| Arc neskončí v systéme úkrytu (P z 2) | pane povie „cieľ je N sektorov od úkrytu“ (vzor bounty 3.3), efekt platí | P2 |
| Hráč zruší zákazku | ponuka ostáva, nič sa nemení | – |
| Catch-up po neaktivite | procesy (rekrutácia, presun, povýšenie) sa simulujú per deň; nové gangy sa počas catch-upu nevytvárajú; odveta sa počas catch-upu neohlasuje | – |
| Prekročený `state_max_bytes` | 7.6 (archív, ring, atribúcia), warn | P2 |
| Nástupca by prekročil `max_active` | nástupca má prednosť pred novým gangom (je to dôsledok, nie náhoda) | – |
| Extension mod pridá archetyp s neznámou kategóriou | validácia odmietne archetyp s warn, ostatné bežia | P2 |

---

## 12. Rozsah verzií

Pravidlo: gangy **nepridávajú combat ani entity v galaxii**. Sú to dáta + zákazky cez 25 + jeden item + záložka UI.

| Verzia | Obsah | Závisí na |
|---|---|---|
| **v0.5** (po 25 a Event Logu) | stav gangov, generovanie z JSON (3 archetypy), územie, dynamika (rekrutácia, povýšenie, presun, odhalenie šéfa, rozpad/nástupca), intel fakty zo 4 zdrojov (vanilla bounty v území, zákazky radový/poručík, datapad, informátor), zákazky `gang_member`/`gang_lieutenant`/`gang_boss` (šéf ako vanilla cieľ), cenové dôvody, oneskorenie konvojov, efekt odhalenia patróna, vendeta, denník `gang.*`, zrkadlo, záložka Gangy s canvas mapou | 25, Event Log, F2, F4 |
| **v1.0** | šéf ako `gang_warlord` (bosses.md), odveta cez nájazdy (08 fáza A) a nájomný vrah (19), `convoy.lost` z gangov a zachytené správy (06, 22), výsluch živého zajatca (boarding), vlastný dungeon úkrytu s clue objektmi, utility akcia `SPONSOR_GANG`, vplyv gangu na FIS (term v sfére), heat (07), mapa F5, public hook `onGangChanged` | combat, 06, 08, 19, utility AI |
| **v2.0+** | útek a návrat členov (engine callback `questFailed` z bounty rozhodnutia 6), zášť nástupcu voči hráčovi, ktorý chytil šéfa, gangy rozširujú územie a bojujú medzi sebou, pamäť patróna (inter-faction memory) | engine callback, v2.0 AI |

Ak by sa v0.5 ukázala veľká, **strih**: najprv stav + intel + zákazky + ceny + spis (jadro nápadu autora); vendeta, informátor a datapad sú prvé na odloženie bez straty slučky.

---

## 13. Kto čo vlastní (prehľad pre systems-coder)

| Modul / súbor | Kontext | Úloha |
|---|---|---|
| `sb2_gang_config.lua` | čistý | načítanie a validácia configu |
| `sb2_gang_names.lua` | čistý | deterministické meno z `gang.config`-tvaru + `sb2_prng` (bez `math.random`) |
| `sb2_gang_state.lua` | čistý | schéma, migrácie, stropy, filtrovaný pohľad pre mirror |
| `sb2_gang_rules.lua` | čistý | `dayTick`: vznik, dynamika, pending, nástupca, efekty → `external` + regional eventy + drafty denníka |
| `sb2_gang_intel.lua` | čistý | výber faktu, fáma, úrovne intel |
| `sb2_bounty_contracts.lua`, `sb2_bounty_effects.lua` | rozšírenie | kindy `gang_*` (ponuky čítajú stav gangov, efekty idú do `pending` gangov) |
| `sb2_economy_day`, `sb2_trade_flow` | rozšírenie | krok (2b), oneskorenie z gangov |
| `items/sb2_gang_datapad/` | item | datapad (vanilla štýl, i18n popis) |
| terminál `sb2_market` | UI | záložka Gangy (zoznam, spis, canvas mapa, Informátor) |
| `sb2_mirror`, protokol hosta | rozšírenie | `g/`, `gi`, správy 7.3 |
| `mod/configs/lang/en|sk|cs.config` | – | `gang.*`, `reason.gang_risk`, `event.gang.*` |

Engine: v0.5 nič nové (vanilla API + F2/F4 + mod storage). Žiadny nový riadok v `docs/engine-fork.md` sa nenavrhuje; v1.0 využije F5, v2.0 callback z bounty rozhodnutia 6.

---

## 14. Otvorené otázky pre autora

**Rozhodnutia autora (2026-12-13): prijaté navrhnuté odpovede.** Kde návrh nemal jednoznačnú odpoveď, je doplnená voľba pri prijatí (označené *); autor ju môže zmeniť.

| # | Rozhodnutie |
|---|---|
| 1 | v0.5, po funkcii 25 a denníku udalostí |
| 2 | áno, gangy sú konkrétna podoba pirátskej hrozby 07 (heat = súčet tlaku gangov) |
| 3 | zdieľaný intel pre celú skupinu |
| 4 | šéf sa odhalí pri ≤ 1 aktívnom poručíkovi |
| 5 | áno, gangy sa zotavujú (nábor, povýšenia, presuny) |
| 6 | áno, informátor aj datapad sú vanilla-like |
| 7 | áno, vlastný strop 4 gang zákaziek |
| 8 | mená gangov ostávajú po anglicky ako vo vanille |
| 9 | áno, aditívna zmena `docs/event-log.md` (druhy `gang`, `name`, subjekt `gng:`) pri implementácii |
| 10 | áno, `gang_warlord` spúšťa odhalenie šéfa, nie Regional Heat (`docs/bosses.md` 3.2 upraviť pri implementácii) |
| 11 | áno, vanilla bounty v území gangu = fáma |
| 12 | vo v0.5 iba vendeta |
| 13 | funkcia 27 |
| 14 | čísla sú odhady, cieľ ~10 ekonomických dní na rozbitie gangu, kalibrácia v playteste |

**Doplnok autora (2026-12-13): výpalné.** Gang v svojom území môže od hráčov vymáhať podiel (jedlo, korisť, pixely). Návrh tvaru, spresní sa pri implementácii (cieľ v1.0, v0.5 iba ak zvyšok jadra stihne):

| Forma | Ako to hráč zažije | Pravidlá |
|---|---|---|
| Mýto na trhu | stanice v území gangu majú pri predaji dôvod ceny „−8 % výpalné Steel Snakes“ | percento = archetyp × sila gangu; zmizne s gangom |
| Požiadavka gangu | rádiová správa / popup pri vstupe do územia: „odovzdaj 20 konzerv alebo 600 px“ s voľbou Zaplatiť / Odmietnuť | nikdy nič nezoberie bez voľby hráča (žiadne tiché mazanie inventára); zaplatenie = bezpečný prechod N dní |
| Odmietnutie | vendeta: zdržané konvoje, prepad pri ďalšej návšteve, neskôr nájazd (`docs/raids.md`) | čitateľné v denníku s príčinou |
| Výkupné ako stopa | zaplatenie dá gangu silu (+), ale aj stopu (kontakt, miesto odovzdania) | hráč volí: pokoj teraz vs. intel |

Co-op: požiadavka platí pre skupinu, zaplatí ktokoľvek; denník zapíše kto. Platby a sumy v pásme vanilla/FU cien.

Pôvodné znenie otázok:


| # | Otázka | Návrh |
|---|---|---|
| 1 | Verzia: v0.5 (po 25 a Event Logu), alebo v1.0? | v0.5 jadro, v1.0 combat napojenia (sekcia 12) |
| 2 | Vzťah k 07 Regional Heat: majú byť gangy konkrétnou podobou „pirátskej hrozby“ (heat = súčet tlaku gangov + bounty)? | áno; 07 by sa zjednodušilo na agregát nad gangmi |
| 3 | Intel zdieľaný pre skupinku (návrh), alebo per hráč? | zdieľaný s atribúciou |
| 4 | Šéf sa ukáže pri ≤ 1 aktívnom poručíkovi, alebo až pri 0? | ≤ 1 (pri 0 a povyšovaní by to bolo príliš tesné pre SP) |
| 5 | Gang sa zotavuje (nábor, povýšenie, presuny poručíkov)? | áno, tlak času; čísla v configu |
| 6 | Informátor v termináli (pixely za fámu) a datapad ako predateľný intel: OK pre vanilla-like pocit? | áno; obe sú prvé na strih |
| 7 | Vlastný strop pre gang zákazky (4) popri `max_open_offers` (6) frakčných? | áno, oddelené |
| 8 | Mená gangov ostávajú anglické aj v sk/cs (vlastné mená z `gang.config`)? | áno |
| 9 | Aditívna zmena `docs/event-log.md`: druhy parametrov `gang`, `name`, subjekt `gng:`? | áno |
| 10 | Spresnenie `docs/bosses.md` 3.2: `gang_warlord` sa spúšťa odhalením šéfa gangu, nie heatom? | áno |
| 11 | Vanilla bounty v území gangu dáva fámu (spojenie s vanilla nástenkou bez patchu)? | áno |
| 12 | Odveta vo v0.5 iba ako vendeta (konvoje, ceny), nájazd a vrah až vo v1.0? | áno |
| 13 | Číslo feature | 27 |
| 14 | Balans (váhy sily, 3 dni nábor, 8 dní povýšenie, 5 dní presun, +15 % max riziko) | odhady, kalibrácia v playteste: cieľ „gang sa dá rozbiť za ~10 ekonomických dní sústredenej hry“ |

---

## 15. Test plan

### 15.1 Unit testy (`mod/tests/sb2_gangs_test.lua`, Lua 5.1/5.3/5.4)

1. Config: platný prejde; váhy ≠ 1,0, `boss_expose_at ≥ lieutenants.min`, neznáma kategória/fakt = chyba s názvom poľa.
2. Mená: rovnaký seed = rovnaké meno a farby; fixture `gang.config` s FU patchom; prázdny config → fallback + warn.
3. Vznik: 5 známych systémov nič, 6 → 1 gang; zhluk pod `neighbour_distance`; preferuje systémy s nízkym vplyvom; neprekrýva iný gang; `spawn_interval_days`; determinizmus.
4. Sila: vzorec; úlovky radového/poručíka/šéfa; prepočet iba pri zmene.
5. Dynamika: nábor, povýšenie (nový seed, strata `lt_id` slotu), presun (zastaranie `lt_loc`), odhalenie pri ≤ 1, skrytie po povýšení.
6. Intel: poradie faktov, preferencie zdrojov, fáma 3 → 1 fakt, kompletný spis → body do fámy s „complete“; úrovne 0–3.
7. Zákazky: `gang_lieutenant` iba s `lt_id` + čerstvým `lt_loc`; zánik pri presune; `gang_boss` iba pri `exposed`; strop 4.
8. Nástupca: `p_successor` podľa radových a patróna, roll deterministický, nástupca s 1 systémom a silou 0,4; inak `dissolved` a archív.
9. Efekty: regional event `gang_<id>` = `max_risk × strength`, `max` medzi gangmi; oneskorenie konvojov podľa šance; žoldnieri iba rivalov; odhalenie patróna → `external`.
10. Odveta: pod 0,5 vendeta raz za cooldown; nie počas catch-upu.
11. Dedupe a stropy: `report_id`, denný strop, informátor 1/gang/deň, `state_max_bytes` skracuje archív a atribúciu.
12. Fail-closed: neznáma `schema_version` → vypnuté, backend bez zápisu.
13. Mirror: `g/<id>` neobsahuje žiadny neznámy fakt (seed neidentifikovaného poručíka, systém neodkrytého územia), veľkosť ≤ 800 B.
14. Denník a i18n: všetky `gang.*` typy v registri, `event.gang.*`, `gang.*`, `reason.gang_risk` v en/sk/cs.

### 15.2 In-game (autor, fork build `C:\Users\rasti\sb2_engine`, hra pred inštaláciou vypnutá)

1. Načítanie s FU: žiadne `[Error]` so `sb2_gang`; záložka Gangy sa otvorí aj bez gangov („zatiaľ žiadne správy o gangoch“).
2. Admin „Spawn gang“ (terminál, admin) pri Seed demo: gang v zozname na úrovni Fáma, rozmazaný kruh na mape, na stanici v území dôvod „+N % riziko pirátov“ po ďalšom dni.
3. Determinizmus člena: dvaja klienti (co-op) otvoria spis s identifikovaným poručíkom → rovnaké meno, rasa, tvár; rovnaké ako cieľ v arcu po prijatí zákazky.
4. Zákazka na poručíka: arc končí v jeho systéme alebo pane povie vzdialenosť (overuje P z 2); po dokončení v ďalšom dni sila klesne, dva fakty odkryté, datapad v inventári.
5. Datapad: použiť → nový fakt; dať druhému hráčovi a použiť znova (z iného kusu) → efekt; ten istý kus nejde dvakrát.
6. Vanilla plagát v systéme územia: po dokončení bodka fámy pribudne.
7. Odhalenie šéfa: chytiť poručíkov na ≤ 1 → banner „šéf odhalený“, zákazka na šéfa; po úlovku rozpad alebo nástupca podľa šance zobrazenej vopred, cena stráca dôvod.
8. Presun: počkať 5 dní → lokalizácia „zastaraná“, ponuka na poručíka zmizne, prijatý arc sa dohrá.
9. Vendeta: znížiť silu pod 50 % → rádio, denník `gang.retaliation`, oneskorenia konvojov v území.
10. Odolnosť: poškodiť `sb2_gang_state` (kópia savu) → error v logu, gangy vypnuté, ekonomika beží, súbor sa neprepíše.
11. Výkon a úložisko: po 10 h hry `python3 tools/local_dev.py results` – veľkosť `sb2_gang_state` (< 24 KiB), trvanie denného kroku bez nárastu nad 0,1 ms.

---

## Status

- **Verzia**: v1 draft
- **Dátum**: 2026-12-13
- **Fáza**: Design, bez kódu
- **Feature**: 27 (25 Bounty, 26 Bossovia)
- **Cieľová release**: návrh v0.5 jadro, v1.0 combat napojenia, v2.0+ pamäť (otvorená otázka 1)
- **Závislosti**: 25 Bounty Integration (zákazky, report), Event Log, FIS `context.external`, DPS hook-inbox, trade flow, universe host F2, mirror F4, mod storage; voliteľne 07, 08, 19, 26
- **Dotknuté docy (spresnenia, zatiaľ nezmenené)**: `docs/bounty-integration.md` (kindy `gang_*` namiesto `gang_crackdown`), `docs/bosses.md` 3.2 (spúšťač `gang_warlord`), `docs/event-log.md` 4.2 (druhy `gang`, `name`, subjekt `gng:`), `docs/raids.md` 4.1 (útočník `gang:<id>`, v1.0), `docs/roadmap.md` (riadok 27)
