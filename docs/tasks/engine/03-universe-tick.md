# 03 – Universe tick ako OSB serverový skriptový kontext (vetva `claude/e2-universe-tick`, repo mod)

Cieľ: denný krok ekonomiky beží na serveri bez ohľadu na načítané svety a prítomnosť hostiteľa.
F2 z `docs/engine-fork.md` netreba v C++: OpenStarbound má `universe_server.config` →
`scriptContexts`. Prečítaj `docs/engine-fork.md`, `mod/scripts/sb2_economy_day.lua`,
`sb2_economy_clock.lua`, `sb2_host_core.lua` a v forku `doc/lua/openstarbound/hooks.md`,
`universe.md`, `source/game/StarUniverseServer.cpp` okolo riadkov 3141 a 2378.

## Špecifikácia

1. `mod/universe_server.config.patch`: `add` do `/scriptContexts/sb2_universe` hodnotu
   `["/scripts/sb2_universe_host.lua"]`. Na vanille kľúč `scriptContexts` neexistuje: patch musí
   byť guardovaný `test` operáciou na `/scriptContexts`, aby na vanille ticho neprešiel (vzor
   v `tools/fu_i18n/build_patches.py`, chránené sady).
2. `mod/scripts/sb2_universe_host.lua`: `init()` načíta config a `sb2_storage` s backendom
   `mod_storage` (zadanie 02; ak ešte nie je zlúčené, použi rozhranie z jeho špecifikácie a stub),
   `update(dt)` akumuluje reálny čas a každých `tick_realtime_seconds` (z `sb2_economy.config`)
   zavolá `sb2_economy_day.run` nad universe stavom. Stanice v nenačítaných svetoch idú do inboxu
   ako dnes; stanice v načítaných svetoch dostanú správu cez `universe.sendUniverseMessage`
   alebo ostanú na agentovi stanice (`sb2_station_agent`), rozhodni a zapíš.
3. Hostiteľ už nie je nositeľ hodín: `sb2_economy_clock` berie čas z universe kontextu
   (`os.time()` delta je v poriadku na serveri; zapíš do stavu `clock_source = "universe"`).
   S-B cesta (`sb2_economy_host` v player skripte) sa vypne, keď universe kontext nahlási,
   že beží: kľúč `sb2/universe/host_active = {since=..., context="universe"}` v storage; player
   host ho číta a ustúpi. Bez OSB ostáva player host.
4. Hooky `acceptConnection(clientId)` a `doDisconnection(clientId)`: zaloguj a ulož počet klientov
   do stavu (neskôr pre Trading Company), nič viac.
5. Performance: `update` bez práce musí byť < 0,05 ms (len porovnanie času). Žiadny prechod
   staníc každý frame.
6. Testy `mod/tests/sb2_universe_host_test.lua`: stub `universe`, `root`, `os.time`; over, že tick
   sa spustí raz za interval, že dva ticky za sebou neprebehnú dvakrát (idempotencia cez
   `sb2_economy_day`), že player host ustúpi, a že bez OSB sa skript ani nenačíta (patch guard
   netestuješ v Lua, zapíš do test planu pre hru).
7. `docs/engine-fork.md` F2: prepíš na „existuje upstream, použité“ s odkazom na riadky.

## Odovzdanie

Testy zelené, PR na `main` s test planom: na OSB serveri bez načítaného sveta sa po
`tick_realtime_seconds` objaví v logu `[SB2_UNIVERSE] day N`; na vanille sa nič nezmení.
