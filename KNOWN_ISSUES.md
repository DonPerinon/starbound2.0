# Known issues

Klasifikácia podľa `CLAUDE.md`: **P0** save corruption / crash (fix do 7 dní), **P1** feature nefunguje, **P2** misbehavior / UI / balance, **P3** kozmetika.

## Otvorené

| ID | Prio | Oblasť | Popis | Stav |
|---|---|---|---|---|
| KI-003 | P2 | `sb2_fu_cs` | Texty natvrdo v Lua kóde FU ostávajú anglicky, JSON patch ich nepreloží. Preložené vlastnou kópiou: výskumný strom, S.A.I.L. (`newSail.lua`), `questList.lua`, `fu_upgradetable.lua`, stanice (`spaceStation.lua`), mech palivo (`mechfuel.lua`). Zostáva napr. `kheAA_routerGui.lua`, racializer, `fu_crewoverflow.lua` a engine („Common“, „2-Handed“). | otvorené, ďalšie kópie podľa vzoru `mod_fu_cs/zb/newSail/newSail.lua` |
| KI-004 | P2 | `sb2_fu_cs` | Neoverené: ako hra zvláda patche na súbory Arcany / Elithian, keď hráč tieto mody nemá (ignoruje, alebo plní log chybami). | čaká na in-game test s vypnutou Arcanou |
| KI-014 | P2 | `sb2_merchant_hook` | Ceny ekonomiky u obchodníkov iba na svetoch, kde stojí terminál `sb2_market` (stanica vzniká cez agenta terminálu); prvé otvorenie obchodu po načítaní sveta je v angličtine (jazyk hráča sa zisťuje správou). | PR na automatické stanice rozpracovaný |
| KI-015 | P2 | `sb2_mirror`, co-op | Vanilla hosť na forku nedostáva zrkadlo (F4 iba pre OpenStarbound klientov) a ekonomiku vidí cez starú cestu otázok; tovar sa doručuje iba na svety s hráčom. | by design v0.1, `docs/coop-mirror.md` |
| KI-016 | P3 | fork, Windows | Nepodpísaný build forku blokuje Windows Smart App Control (`SDL3.dll` Bad Image); výnimka Defendera nepomáha. | vypnúť SAC alebo podpísať build, `README-sb2.md` |
| KI-017 | P3 | `sb2_event_log`, `mod_history` | Vlastné 4 MiB úložisko denníka udalostí (mod `sb2_history`) stojí na predpoklade, že engine počíta mod storage podľa modu priameho volajúceho; v hre ešte neoverené. Universe host to pri štarte skúša probe zápisom a pri neúspechu (alebo bez nainštalovaného `sb2_history`) použije hlavné storage s malým stropom (256 KiB). | in-game test podľa `docs/event-log.md` 5.0; log riadok `event log storage: OWN ...` vs `... using the main mod storage ...` |
| KI-018 | P3 | `sb2_event_log`, `sb2_merchant_hook` | `market.player_pressure` ukáže meno hráča až keď obchod uloží `item.pressure_player` do market stavu; merchant hook to zatiaľ neposiela, takže sa zobrazí `?`. | follow-up v merchant hooku (rozhodnutie autora: meno posielať) |
| KI-005 | P3 | `sb2_fu_cs` | Celý preklad je `draft`; štylistické nezrovnalosti sú pravdepodobné, kým neprebehne kontrola v hre a prepnutie na `done`. | priebežne |

## Vyriešené

| ID | Prio | Oblasť | Popis | Oprava |
|---|---|---|---|---|
| KI-019 | P0 | `sb2_storage` (mod storage, player/world property) | Ekonomika sa v hre vypla: `sectioned 'sb2_economy_global' section 'stations' checksum mismatch`. Engine dáva JSON objektom metatabuľku `__typehint=2`; pole založené ako prázdny `{}` a neskôr doplnené sa uložilo ako objekt `{"1": ...}`, po načítaní malo kľúče ako stringy. | `sb2_storage.normalizeLoaded` pri každom load z engine (pole `"1".."n"` späť na pole, bez metatabuliek), regresný test v `sb2_storage_test.lua`; existujúci save sa načíta bez zásahu |
| KI-001 | P0 | `sb2_test_terminal`, `sb2_market` | Otvorenie terminálu zhodilo klienta: `WidgetParserException: Failed to find callback named: button1`. ScriptPane config nemal `scriptWidgetCallbacks`. | `9ad6814` |
| KI-002 | P0 | `sb2`, `sb2_fu_cs` | Hra spadla pri štarte: `"requires": ["FrackinUniverse"]` zlyhá, lebo Workshop mody sa načítajú až po `mods/`. | `6595990` (`includes`), runtime kontrola `sb2_fu_check` (`9f7fe4a`) |
| KI-010 | P2 | `sb2_market`, `sb2_test_terminal` | Okná nemali pozadie a texty tlačidiel boli orezané: pane odkazoval na `/interface/scripted/blockbuilder/*.png`, ktorý vo vanilla ani FU neexistuje, a vanilla tlačidlo má 54 px. | vlastné pozadie a tlačidlá (`prototypes/sprites/draw_ui.py`), `45fb649` |
| KI-011 | P0 | všetky moduly `mod/scripts/`, `sb2_test_terminal` | Skripty v hre nemajú `_G`: `attempt to index a nil value (global '_G')` (tlačidlo 5 testovacieho terminálu). Rovnako by spadol `sb2_market`. Lua testy to nezachytili, bežia so štandardným `_G`. | `local _G = _G or _ENV` v každom súbore, ktorý `_G` používa; test `tools/test_no_global_G.py` načíta moduly bez `_G` (this change) |
| KI-012 | P0 | `sb2_fu_check` | Terminál `sb2_market` padol pri otvorení s `[SB2] FATAL: missing hard dependency: FrackinUniverse`, hoci FU bolo načítané: vanilla Starbound nemá `root.assetExists` (je len v OpenStarbound), kontrola preto vždy vrátila „neviem“ = chýba. | fallback na `root.assetJson` v `pcall` pre `.config`/`.json`, test pre engine bez `assetExists` (this change) |
| KI-013 | P0 | `sb2_market` | Terminál ukázal „Chyba při čtení stavu“, Seed demo zlyhal: `world.id()` vo vanilla Starbounde neexistuje (je len v OpenStarbound). | `_worldId()`: `world.id` ak existuje, inak raz vygenerované id uložené vo world property `sb2_world_id` (this change) |
| KI-006 | P2 | `sb2_market_state` | `_applyEvent` ignoruje `event.categories`, každá udalosť zasiahne všetky položky. Dnes neškodí (všetky efekty majú `["*"]`), ale efekt s konkrétnymi kategóriami by tíško zasiahol všetko. | `sb2_market_state`: `categories` povinné pre regional/global event (`"*"` = všetko), filter podľa `item.params.category`; schema market_state v2 + migrácia v1->v2 (this change) |
| KI-007 | P3 | `sb2_market_view` | Dôvod ceny pri vojne (`war_apex_floran`) sa zobrazí ako surový label; `reasonLines` pozná len `reason.<prefix>_<frakcia>`. | `reasonLines` skladá text z `reason` eventu cez `sb2_faction_economy.formatReason` + `sb2_i18n.t`, fallback na label lookup; `breakdownRows` nesie `reason` (this change) |
| KI-008 | P1 | `sb2_faction_state` | Zoznam frakcií sa skopíruje do savu pri vzniku vesmíru a potom sa nezosúlaďuje s configom. Frakcia pridaná neskôr (mod, update) nikdy nekoná; ak získa vplyv cez `home_races`, cesta blokáda/vojna môže spadnúť na nil frakcii. Odstránená frakcia zhodí `sb2_faction_economy` a view chybou „unknown faction“. Zistené z kódu pri písaní `docs/MODDING.md`, netestované. | `sb2_faction_state.reconcile` (nová frakcia = default záznam, odstránená = `retired` s ukončenými vojnami a blokádami a logom, späť v configu = reaktivácia); volá ho `dayTick`, `seedStation` doplní záznam; rules, economy a view neaktívne frakcie preskakujú; schema ostáva v1 (nové polia sú voliteľné) (this change) |
| KI-009 | P3 | `sb2_i18n` testy | `sb2_i18n_test` kontroluje rovnaké kľúče len pre `market.*` a texty pravidiel R1/R6, nie celé balíky, hoci CLAUDE.md tvrdí opak. Chýbajúci kľúč v jednom jazyku by test nezachytil. | `sb2_i18n_test` objaví všetky balíky v `mod/configs/lang/` a kontroluje rovnaké kľúče, neprázdne hodnoty a rovnaké format placeholdery; balíky en/sk/cs bez nálezu (this change) |

## Poznámky k testovaniu

- `tools/local_dev.py install` nespúšťať, kým hra beží: prepíše súbory modu pod bežiacou hrou, svety potom padajú (`could not open file ...quests.config.patch`) a hráča hádže na loď. Nie je to bug modu.
- Hru spúšťať cez Steam (Workshop mody, vrátane FU, inak chýbajú).
