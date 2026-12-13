# Starbound 2.0

Fanúšikovská nadstavba pre Starbound + Frackin' Universe, ktorá premieňa galaxiu z kulisy na živý systém.

## Vízia

- **Living Economy** – dynamické ceny podľa supply/demand
- **Faction Influence** – sféry vplyvu, dynamické vojny z mechaník
- **Tactical Space Combat** – modulárne lode, boarding akcie
- **Emergent Storytelling** – príbeh z interakcie systémov

Detaily v `docs/vision.md`.

## Inštalácia (dev)

1. Klonuj repo do Starbound `mods/` priečinka
2. Spusti Starbound s nainštalovaným Frackin' Universe modom
3. FU je tvrdá závislosť, mod nefunguje bez neho. V `_metadata` je ale `includes`, nie `requires`: s FU zo Steam Workshopu `requires` zhodí hru pri štarte (Workshop obsah sa načíta až v druhom kole). Tvrdosť závislosti vynucuje runtime kontrola `sb2_fu_check` pri prvom `init()`, bez FU skončí s `[SB2] FATAL: missing hard dependency`.
4. Súčasťou inštalácie (`python tools/local_dev.py install`) je aj český preklad FU, základnej hry, Arcany a Elithian Races (`mod_fu_cs/`, generuje sa z `translations/*.json`)

## Vývoj

Tento projekt používa Claude Code s viacerými subagentmi.
Viď `.claude/agents/` pre definície.

### Štruktúra
- `mod/` – samotný mod (scripts, configs, objects, patches, tests); `mod/configs/lang/` jazykové balíky en/sk/cs
- `mod_fu_cs/` – companion mod: český preklad Frackin' Universe (generované patche, viď `docs/fu-translation-cs.md`)
- `tools/fu_i18n/` – extraktor textov FU a generátor patchov pre `mod_fu_cs/`
- `docs/` – design dokumenty
- `prototypes/` – disposable prototypy a mockupy (nie sú súčasťou modu)
- `tools/` – dev nástroje (test runner, `local_dev.py` pre inštaláciu a logy zo Starboundu)
- `.claude/` – Claude Code konfigurácia
- `CLAUDE.md` – kontext pre AI agentov

### Moduly ekonomiky (`mod/scripts/`)
| Modul | Účel | Sekcia economy docu |
|---|---|---|
| `sb2_util.lua` | clamp, round, deepCopy, require (no silent failures) | – |
| `sb2_config.lua` | načítanie JSON configov (root.assetJson, mimo hry SB2_TEST_CONFIGS) | – |
| `sb2_prng.lua` | deterministický PRNG + hash pre jitter | 3.6, otázka 4 |
| `sb2_economy_tags.lua` | coverage pravidlo, parametre itemov, drift scan | 4.3, 6.4 |
| `sb2_pricing.lua` | cenová formula, player pressure, decay, top reasons | 3.2–3.5, 5.3 |
| `sb2_market_state.lua` | per-station stav, transakcie, day tick, catch-up, breakdown | 2.1, 4.1, 5.4, 6.1–6.3 |
| `sb2_migrations.lua` | migration runner s backupom a odmietnutím novšej schémy | 4.4, 8.1 |
| `sb2_storage.lua` | backendy memory / worldProperty / playerProperty, load s migráciou | 4.1, 4.2, 8.2 |
| `sb2_station.lua` | station_id z parametra alebo world.id(), system key | influence 4.3 |
| `sb2_market_view.lua` | filter, formát riadkov a texty dôvodov pre terminál | 5.4 |
| `sb2_i18n.lua` | jazyková vrstva: kľúče → texty z `configs/lang/en|sk|cs.config`, fallback, prepínanie | roadmap 2 |
| `sb2_faction_state.lua` | universe stav vplyvu: sféry, eventy, toModifiers pre DPS, status kontrakt | influence 2.1, 2.4, 2.5, 4.2 |
| `sb2_faction_rules.lua` | rules-based AI: zmena vplyvu, strom R1–R6, cieľ blokády, day tick | influence 2.2, 2.3, 3.x |
| `objects/sb2_market/` | breakdown terminál: ScriptPane (klient) + objekt (server) cez entity message, tlačidlo jazyka | 5.2, 5.4 |

Čaká na výsledky prototypov: universe-level backend (Q1/Q2), merchant hook a day tick host (Q3, sekcia 4 analýzy).

### Testy
Čisté moduly majú standalone testy v `mod/tests/`, bežia mimo Starbound pod Lua 5.1/5.3/5.4:
```
pip install lupa
python3 tools/run_lua_tests.py
```

### Náhľad okien (bez hry)
`tools/render_pane_preview.py` vykreslí ScriptPane config do PNG (Pillow, vanilla `hobo.ttf`): pozadie header/body/footer, titulok, labely s kotvami a zalamovaním, tlačidlá, scroll area s ukážkovými riadkami. Obrázky hľadá v `mod/`, potom vo vanilla a FU unpacked; chýbajúci obrázok je magenta + varovanie. Varuje aj pri texte za okrajom okna, prekryvoch, bunkách mimo riadku a priesvitnom pozadí. Scenáre (viditeľné widgety podľa záložky, ukážkové texty a `@kľúče` z jazykových balíkov) sú v JSON, napr. `prototypes/pane_preview/sb2_market_scenarios.json`; výstup ide do `prototypes/pane_preview/out/` (git-ignored):
```
python tools/render_pane_preview.py prototypes/pane_preview/sb2_market_scenarios.json [--lang cs|sk|en] [--strict]
python tools/test_render_pane_preview.py
```
Šírku textu meria s rezervou 8 % (`--text-slack`), lebo engine zalamuje skôr ako Pillow; finálny vzhľad treba aj tak overiť v hre.

## Status

**Aktuálna fáza:** Pred-implementácia, prototypovanie storage vrstvy

**Hotové:**
- ✅ Project vision (`docs/vision.md`)
- ✅ Foundation (CLAUDE.md, štruktúra, architect + systems-coder agent)
- ✅ Design doc pre Dynamic Pricing System (`docs/economy-system.md`, v1 draft)
- ✅ Prototyp Q1/Q2 storage test (`prototypes/q1_q2_storage_test/`, čaká na spustenie)
- ✅ Analýza stavu a plánovaných features (`docs/planned-features-analysis.md`) + mockup v2
- ✅ Jadro DPS ako čisté Lua moduly s testami (`mod/scripts/`, `mod/tests/`)
- ✅ Prototyp Q3 merchant price test (`prototypes/q3_merchant_price_test/`, čaká na spustenie)
- ✅ Design doc frakčného vplyvu, v0.1 rozsah (`docs/influence-system.md`)
- ✅ `sb2_market` breakdown terminál (`mod/objects/sb2_market/`, čaká na in-game test)
- ✅ Roadmapa (`docs/roadmap.md`) a pixel-art mockup in-game obrazoviek (`prototypes/visual-mockup/`)
- ✅ Jazyková vrstva en/sk/cs (`sb2_i18n`, `mod/configs/lang/`)
- ✅ Trade flow sub-design (`docs/trade-flow-v01.md`)
- ✅ FIS v0.1 ako čisté moduly s testami (`sb2_faction_state`, `sb2_faction_rules`)
- ✅ Nástroj a skeleton pre český preklad FU (`tools/fu_i18n/`, `mod_fu_cs/`, `docs/fu-translation-cs.md`)

**Najbližší míľnik:**
- ⏳ Výsledky prototypov Q1/Q2 a Q3 → universe backend, merchant hook, day tick host, `sb2_market` terminál

**Verzia:** v0.0.1

## Roadmap

Podrobná roadmapa s rozpadom v0.1 na pracovné balíky a popisom modu: `docs/roadmap.md`. Vizuálny mockup in-game obrazoviek (pixel-art, natívne rozlíšenie): `prototypes/visual-mockup/`.

- **v0.1** – Functional dynamic pricing + rules-based factions
- **v0.5** – Utility AI, modding API, example extension
- **v1.0** – Space combat, personality AI, public Lua hooks
- **v2.0+** – Faction agendas, inter-faction memory

Detaily v `docs/vision.md` (sekcia Version milestones).

## Licencia

TBD (zváži sa pred prvým release).
