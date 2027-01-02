# Automatické stanice (merchant hook)

Stav: implementované 2026-12-13, čaká na in-game test na forku. Nadväzuje na `docs/merchant-hook.md` (M6) a `docs/m4-decision-options.md` 2.2/2.6.

## 1. Čo robí

Kým stanicou ekonomiky bol iba svet s hráčom položeným terminálom `sb2_market`, obchodníci na všetkých ostatných svetoch ostávali na FU cenách. Teraz keď hráč otvorí **hooknutého obchodníka** (NPC alebo objekt) na svete bez market stavu, svet sa sám zaregistruje ako stanica cez tú istú cestu ako terminál:

```
obchodník (server world kontext)
  1. zabezpečí agenta: world.loadUniqueEntity(agent_unique_id); ak chýba, world.spawnStagehand(sb2_station_agent)
  2. world.setProperty("sb2_auto_station", { station_id, at })        -- dedupe medzi kontextmi
  3. world.sendEntityMessage(hráč, "sb2.merchant.registerStation", { station_id, info })
hráč (sb2_merchant_client, klientský kontext)
  4. sb2.host.register { origin = "auto" } na player host; v standby "use_universe" -> universe.sendServerUniverseMessage(sb2.universe.register)
server / player host (sb2_host_core.registerStation)
  5. strop + validácia id, registrácia (rec.origin = "auto"), flush
relay (sb2_agent_relay, existujúci cyklus status -> hello -> relayHello -> deliver -> relayCommit)
  6. hello ide na unique id agenta (stagehand), prvé doručenie vytvorí market stav vo world property
obchodník
  7. ďalšie otvorenie (po cache_ttl_seconds) nájde stav a dekoruje ceny (merchant hook, bez zmeny)
```

Svet nikdy nepíše do ekonomiky sám; klient nič nezapisuje, iba preposiela žiadosť serveru (rovnako ako pane terminálu). Žiadna druhá ekonomika: jeden registračný kód (`sb2_host_core.registerStation`), jeden agent kód (`sb2_station_agent`).

**Prvé otvorenie ostáva na FU cenách** (decorate nemá stav). Ekonomické ceny prídu po prvom doručení: najneskôr jeden relay cyklus (`hello_interval_seconds` 30 s, po zmene sveta `hello_after_warp_seconds` 3 s) plus cache TTL obchodníka (20 s). Reálne desiatky sekúnd po prvom otvorení; obchodník otvorený neskôr už má ekonomické ceny.

## 2. Ktoré svety sa kvalifikujú

Konfigurácia `mod/configs/sb2_auto_station.config` (validuje `sb2_auto_station.validateConfig`, chyba = P0 pri init, žiadne ticho):

| Pravidlo | Default | Dôvod |
|---|---|---|
| Spúšťač | iba otvorenie hooknutého obchodníka | svet bez obchodníka nikdy nie je stanica; žiadne skenovanie svetov |
| Druh sveta (`world.id()` prefix) | `CelestialWorld`, `InstanceWorld`, `CustomWorld` (`allowed_world_kinds`) | planéty, outposty, FU/vanilla stanice |
| Lode hráča (`ClientShipWorld`) | **nie** (`allow_ship_worlds: false`) | vytváralo by stanicu na každú loď s obchodným nájomníkom; ostáva voliteľné |
| Dočasné inštancie (misie, UUID v id) | **nie** (`allow_ephemeral_instances: false`) | id sa líši pri každom spustení = neobmedzený rast |
| Perzistentné svety systémových objektov (stanice) | **áno**, iba názvy v allowlist `persistent_instances` | rozhodnutie autora (`bounty-integration.md` 11/4); viď 2.1 |
| Opt-out | `exclude_world_types` (`world.type()`: biom alebo názov inštancie), default prázdny | admin / modder vypne konkrétny typ |
| Vanilla bez `world.id()` | planéta (`world.terrestrial()`) alebo `world.type() ~= "unknown"`; loď / generic = nie | rovnaké pravidlá, bez id; id sa vygeneruje do `sb2_world_id` ako pri termináli |
| Svet s terminálom | funguje ako doteraz; terminál ostáva autoritou agenta (unique id) | stagehand sa nezakladá, ak `loadUniqueEntity` agenta nájde |

Vypnutie celej funkcie: `enabled: false` (obchodníci ostanú na FU cenách, log `no market state`).

### 2.1 Perzistentné stanice systémových objektov

`InstanceWorld:<názov>:<uuid>[:<level>]` má uuid aj pri dočasných misiách, aj pri staniciach, ktoré hra spawnuje ako **systémový objekt** (`celestial.systemSpawnObject`, `system_objects.config`; napr. Peacekeeper stanica z bounty assignmentu). Rozdiel je v tom, či je svet perzistentný a či sa uuid pri ďalšej návšteve zmení. Nehádame: config `persistent_instances` je explicitný zoznam názvov inštancií (`instance_worlds.config` s `"persistent": true` a záznamom v `system_objects.config`):

`spacestation_peacekeeper1..5`, `spacestation_electronics`, `spacestation_food`, `spacestation_medical`, `spacestation_weapons`, `playerstation`.

- Svet s uuid, ktorého názov je v zozname, sa kvalifikuje aj pri `allow_ephemeral_instances: false`. Všetko ostatné s uuid (misie `*mission1`, `bountylair*`, `pirateship`, `spaceencounter`, `bountyspaceencounter`, arény, výzvy) ostáva `ephemeral_instance`.
- FU pridáva ďalšie systémové objekty (`ninjapagoda`, `flyingpyramid`, ...), ale sú to dobrodružné lokality alebo pohyblivé lode s `lifeTime`, nie obchodné stanice; nie sú v zozname. Modder / autor ich pridá do configu bez zmeny Lua. Prázdny zoznam vráti pôvodné správanie (všetko s uuid odmietnuté).
- `exclude_world_types` (názov inštancie) má stále prednosť; stropy `max_auto_stations` / `max_stations_total` platia rovnako (hráčske stanice a Peacekeeper stanice rastú s hrou, preto sú v rámci auto stropu).
- **Station id** = `sanitize(world.id())`, napr. `InstanceWorld_spacestation_peacekeeper3_<uuid>` (alebo s `_-`/`_<level>` na konci, ak ho id nesie). uuid je uuid systémového objektu, ktorý sa nemení medzi návštevami, takže id je stabilné; iná stanica (iný objekt) má iné id. Ak engine objekt zruší (koniec `lifeTime`), id sa už neobjaví; záznam stanice ostáva v known_stations do času, kým ho nezmaže správa staníc (rastie len po strop).
- Automat `peacekeepervendingmachine` má `interactAction: OpenMerchantInterface`, patch je v `mod/objects/peacekeeper/peacekeepervendingmachine/` (generuje ho `tools/gen_merchant_patches.py`), rovnako stanicový `stationvendingmachine` a `peacekeeperfurnishings`. `peacekeeperstore1..4` sú crafting (`OpenCraftingInterface`), nie obchod, a nehookujú sa.

**Špecializácia podľa typu sveta**: design (`economy-system.md`, `trade-flow-v01.md` 2.5) ju pre world type nedefinuje (`station_specialization_bonus` je lokálny modifikátor ceny, `exports` sa v0.1 berú z inventára obchodníka až po Q3). Preto default = **žiadna**: info je prázdne a host doplní `default_station_info` (rovnako ako pri termináli); `world_coords` doplní klient z `celestial.currentSystem()`. Config má dátový háčik `specialization` (`world.type()` -> `{ home_race, exports }`, default `{}`), aby sa dala doplniť bez zmeny Lua, keď design rozhodne.

### 2.2 Frakcia novej stanice (2027-01-02)

Bez tohto mala každá automatická stanica `home_race = human` (`default_station_info`), takže šesť zo siedmich frakcií nikdy nemalo sféru a vojny ani blokády nemohli vzniknúť. Pri `assign_faction: true` (default): rasa NPC obchodníka (`npc.species()`), ak patrí niektorej frakcii; inak (objekty, automaty, tučniaky a iné rasy) deterministická voľba frakcie zo seedu vesmíru a id stanice (`sb2_auto_station.homeRace`). Explicitná `specialization.home_race` má prednosť; terminál a už zaregistrované stanice sa nemenia.

## 3. Stropy (ochrana 4 MiB mod storage)

Autoritatívne na serveri (`sb2_auto_station.refusal`, volá `sb2_host_core.registerStation` iba pre **novú** stanicu s `origin = "auto"`):

| Strop | Default | Poznámka |
|---|---|---|
| `max_auto_stations` | 64 | počet stanicí s `origin = "auto"` |
| `max_stations_total` | 96 | všetky stanice vrátane terminálových; terminály auto strop nikdy neblokuje |
| `max_station_id_length` + `[%w_%-]+` | 96 | zlé id = odmietnuté |

Odhad: market stav stanice je ~13 KB pri 3–30 sledovaných položkách (`merchant-hook.md` 5), 96 staníc ≈ 1,3 MB, plus universe stav a inboxy; pod `mod_storage_soft_limit_bytes` (3 MiB). Ak sa sledovaný zoznam komodít výrazne rozšíri, treba caps prepočítať (config, nie kód).

Odmietnutie nikdy nie je tiché: host loguje `[SB2] host: automatic station <id> refused (<dôvod>)` (raz na stanicu a dôvod), klient `[SB2_AUTO_STATION] station <id> was not registered: auto_station_refused <dôvod>`. Dôvody: `cap_auto_stations`, `cap_total_stations`, `bad_station_id`, `auto_disabled` (host bez configu). Obchodníci tam ostávajú na FU cenách; po `retry_seconds` sa pri otvorení žiadosť zopakuje (log hosta sa neopakuje).

## 4. Dedupe

- World property `sb2_auto_station` = `{ station_id, at }` (zdieľaná medzi všetkými NPC/objektmi sveta, každý má vlastný Lua kontext). Druhý obchodník na tom istom svete v okne `retry_seconds` (300 s) nič neposiela.
- Značka sa píše **pred** prácou; ak odoslanie hráčovi zlyhá, značka sa zruší (ďalšie otvorenie skúsi znova). Po okne sa žiadosť zopakuje (stav stále chýba = host reštart, strata správy, strop).
- Host: registrácia je idempotentná (známa stanica sa neprepisuje, strop sa neaplikuje).
- Agent: jeden. `world.loadUniqueEntity` nájde terminál alebo skorší stagehand (aj z nenačítaného sektora). Duplicitné unique id engine **neodmietne**: `setUniqueId` ho prijme a world thread potom spadne pri ďalšom ticku (`EntityMap::setEntityInfo`, aj pri načítaní uloženého sveta). Preto terminál pri `init` id berie iba vtedy, keď ho nemá iný entity (`sb2_market.lua`), inak ostane iba UI nad tým istým trhom.

## 5. Agent bez terminálu (stagehand)

`stagehands/sb2_station_agent.stagehand` + `scripts/sb2_agent_stagehand.lua`: rovnaké `sb2.agent.hello/deliver` handlery ako terminál nad `sb2_station_agent`, unique id z `sb2_host.config` (`agent_unique_id`) cez override `uniqueId` pri `world.spawnStagehand`. Stagehand sa ukladá so svetom a je dosiahnuteľný cez unique id aj mimo načítaného sektora (engine ho načíta).

## 6. Vanilla / bez universe hosta

- Bez universe hosta (S-B standalone): klient pošle `sb2.host.register` player hostu, ten stanicu zaregistruje a agent komunikuje cez hello/deliver ako doteraz. Cap platí v `sb2_host_core` rovnako.
- Vanilla engine: `world.id` (iba OSB) je za `type()` guardom; `world.spawnStagehand` a `world.loadUniqueEntity` sú vanilla API. Bez spawnu agenta sa log `cannot ensure the station agent`, registrácia ide.
- Bez player hosta / mimo sieť: žiadosť zlyhá s warn logom, obchodníci ostanú na FU cenách.

## 7. Výkon

Cold path: jedna žiadosť za `retry_seconds` a svet. Ďalšie otvorenia: `decorate` ide cez existujúcu cache (20 s); pri chýbajúcom stave `consider` urobí jedno `world.getProperty` (dedupe). Žiadny per-tick kód (klient `update` bez fronty je jedno porovnanie).

## 8. Test plan (fork)

Pozri popis PR. Test: `mod/tests/sb2_auto_station_test.lua`.

## 9. Známe obmedzenia

1. Prvé otvorenie na FU cenách, ekonomické ceny po prvom doručení (desiatky sekúnd).
2. Hráč musí byť online a mať host script (žiadosť ide cez neho); obchodník otvorený cez iný mechanizmus ako hráč (bez `sourceId`) nič nepožiada.
3. `exports` auto stanice priradí host deterministicky zo seedu (2 kategórie, `sb2_trade_flow.assignExports`, M7 PR #14); `default_station_info` už exports nemá. Kategórie z inventára obchodníka (trade-flow 2.5) ostávajú otvorené.
4. Zoznam sledovaných komodít je zatiaľ `item_overrides` (iný agent ho rozširuje).
5. Ak stagehand zmizne (reset sveta), po `retry_seconds` ho pri otvorení obchodníka hook založí znova.
