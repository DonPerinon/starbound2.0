# Diagnostika `/sb2` a export kroniky (F9)

Chat príkaz `/sb2` pre autora a co-op skupinku: rýchly pohľad do stavu ekonomiky bez otvárania terminálu
a bez čítania `starbound.log`. Zároveň export celého denníka udalostí (kroniky) do textového súboru,
ktorý prežije mod storage (`docs/event-log.md` rozhodnutie 4, fork riadok F9 v `docs/engine-fork.md`).

## 1. Príkazy

| Príkaz | Kto | Čo vráti |
|---|---|---|
| `/sb2`, `/sb2 help` | každý | zoznam príkazov (admin vidí aj admin príkazy) |
| `/sb2 status` | každý | stav universe hosta, ekonomický deň, backend, uid vesmíru, počet staníc, hráči online, mod storage v KB / 4096 KB, veľkosť denníka (záznamy, úložisko own/shared, KB) |
| `/sb2 station` | každý | stanica sveta, kde hráč stojí: id, trhový deň, deň posledného prepočtu, 5 najväčších zmien cien voči základu s dôvodmi (rovnaké texty ako detail terminálu) |
| `/sb2 price <item>` | každý | cena, základ, % voči základu a včerajšku, všetky dôvody, faktory (lokálny, regionálny, globálny, tlak) |
| `/sb2 trades [N]` | každý | posledných N (default 10, max 50) zapamätaných hráčskych reportov na stanici (`market_state.player_trades.ids`, najnovšie prvé) a dnešné počítadlá `hráč|predmet: n/strop` |
| `/sb2 lang <en\|sk\|cs>` | každý | jazyk odpovedí `/sb2` pre daného hráča (podľa uuid, do reštartu servera) |
| `/sb2 day` | admin | posunie ekonomiku o jeden deň (tá istá cesta ako tlačidlo „Ďalší deň“, `sb2_host_core:advanceDay`) |
| `/sb2 export` | admin | celý denník do `<storage>/sb2_exports/chronicle_<uid>_day<deň>.txt`, odpoveď s počtom záznamov a cestou |
| `/sb2 gossipprobe` | admin | sonda G0 (`docs/station-gossip.md`): NPC najbližšie k hráčovi na jeho svete dostane testovaciu vetu cez `npc.say`; výsledok v chate a v logu `[SB2_GOSSIP] probe:` |
| `/sb2 probe field [here] \| site \| guard [s] \| dungeons \| caps \| stop` | admin | sondy útoku na stanicu a dobývania planét (`docs/station-assault.md` 14 S-A5/S-A2, `docs/planet-conquest.md` 18 PC-P1–PC-P3): prieskum bojiska, prieskum osady, dočasné prepnutie tímu stráže s návratom, zoznamy dungeonov planét systému z orbity, riadky enginu F64–F69; výsledok v chate (verdikt aj rádiom), debug body 60 s a log `[SB2_ASL_PROBE]`; checklist blok 23 |

Texty pre hráča idú cez `sb2_i18n` (kľúče `diag.*` v en/sk/cs). Identifikátory (id stanice, predmetu,
report id, uuid hráča) ostávajú surové, je to diagnostika.

## 2. Registrácia príkazu (bez zmeny enginu)

OpenStarbound má v `universe_server.config` pole `commandProcessorScripts`. Command processor tieto skripty
načíta do jedného Lua kontextu (callbacky `universe`, `celestial`, `CommandProcessor.adminCheck`, `root`, `sb`)
a pre každý príkaz, ktorý engine nepozná, zavolá globálnu `command(name, connectionId, args)`. Návratová hodnota
je string alebo `RpcPromise<Json>` (engine počká a string pošle hráčovi ako odpoveď príkazu).

- `mod/universe_server.config.patch` pridá `/scripts/sb2_commands.lua` (guard `test /commandProcessorScripts`,
  na vanille sa nič nedeje).
- `sb2_commands.lua` zreťazí predchádzajúci `command` (OpenStarbound `servercommands.lua`, iné mody) a vybaví iba `sb2`.

Smerovanie (`sb2_diag.ROUTE`):

- `help`, `lang`: priamo v command processore.
- `status`, `day`, `export`: lokálna správa `sb2.universe.diag` universe hostu (`universe.sendOwnUniverseMessage`).
  Handler odmietne nelokálnu správu (klient ju poslať nemôže, `sb2_host_protocol.LOCAL_UMSG`); admin overil
  command processor cez `CommandProcessor.adminCheck` a pošle `admin = true`.
- `station`, `price`, `trades`: správa `sb2.world.diag` na svet hráča (`universe.clientWorld` +
  `universe.sendWorldMessage`). World kontext `sb2_world_diag` (`mod/worldserver.config.patch`) prečíta market stav
  rovnakým kľúčom ako agent stanice a merchant glue (`world.id()` + world property `sb2_agent_uid`). Iba číta.

Obmedzenie v0.1: stanica sveta sa hľadá podľa `world.id()`. Terminál `sb2_market` s explicitným
`sb2_station_id` (admin parameter) `/sb2 station` nenájde; automatické stanice a terminály bez parametra áno.

## 3. Export kroniky

Engine (fork, F9): `universe.writeExport(name, text) -> path | nil, err`. Meno sa zredukuje na `[a-z0-9_-]`
(max 64 znakov, inak `_`), súbor je vždy `<storage>/sb2_exports/<meno>.txt`, limit 2 MiB, náhrada cez dočasný
súbor a rename. Iba serverová tabuľka `universe`; klient API nemá.

Formát (UTF-8, riadky `\n`, záznamy chronologicky podľa `n`):

```
# Starbound 2.0 chronicle export
# universe ab12cd34 | log 9f3e | day 57 | 812 records | language sk
#1 | deň 0 | TRH | Stanica CelestialWorld_1_2_3_4 sa pripojila k ekonomike.
#14 | deň 3 | FRAKCIE | Apex vyhlásili blokádu ... | príčiny: #9, #12
```

Polia: číslo záznamu, deň, skupina (`eventlog.group.*`), veta (`event.<typ>` s rovnakým formátovaním parametrov ako
záložka Denník), príčiny (`c`). Poškodené segmenty sa preskočia a hlavička to oznámi (`incomplete: N damaged`).
Záznamy sa čítajú stránkovane cez `Log:query({ before, limit })` (hot ring aj dlhodobá vrstva).

Bez F9 (iný engine) odpovie `/sb2 export` hláškou, že engine export nevie. Engine odmietnutie (veľkosť, I/O)
sa ukáže v odpovedi aj v logu (`[SB2_UNIVERSE] error: chronicle export failed`).

## 4. Výkon

Nič nebeží v `update`. World kontext `sb2_world_diag` pri načítaní registruje iba handler; konfigy a moduly
načíta až prvá správa. Export je O(záznamy) a beží iba na príkaz admina.

## 5. Test plan

- Unit: `mod/tests/sb2_diag_test.lua` (parse, smerovanie a admin v `sb2_commands`, formáty, world diag nad
  skutočným market stavom, universe host status/day/export, kľúče en/sk/cs), fork gtest `sb2_export_writer_test.cpp`.
- V hre (fork build):
  1. `/sb2` a `/sb2 help` ako hráč bez admina: admin príkazy chýbajú; `/admin` a znova: sú tam.
  2. `/sb2 status`: deň, backend `mod_storage`, počet staníc, `KB / 4096 KB`, denník.
  3. Na svete s obchodníkom (automatická stanica): `/sb2 station`, `/sb2 price <predmet z trhu>`, kúpiť/predať a `/sb2 trades`.
  4. Na lodi: `/sb2 station` hlási, že svet nemá stanicu.
  5. `/sb2 day` ako admin: deň +1, `/sb2 status` to ukáže; bez admina odmietnuté.
  6. `/sb2 export` ako admin: súbor v `storage/sb2_exports/`, počet riadkov = počet záznamov + 2, diakritika v sk/cs.
  7. `/sb2 lang sk`, potom `/sb2 status` po slovensky; iný hráč v co-op ostáva v en.

## Status

- **Verzia**: v1
- **Dátum**: 2026-12-31
- **Stav**: implementované (mod vetva `claude/diagnostics`, fork vetva `sb2/f9-chronicle-export`), čaká in-game test.
