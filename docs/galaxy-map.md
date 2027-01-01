# Vrstvy mapy galaxie v navigačnej konzole – Design Document (feature 28)

Stav: **fázy P0 a P1 implementované** (2026-12-31, strana modu), v hre neoverené. Engine F14 sa robí vo forku paralelne. Podrobnosti v sekcii Status.

Súvisiace: `docs/influence-system.md` (sféry, blokády, vojny, kontrakt `sb2_faction_status`), `docs/trade-flow-v01.md` (konvoje, exporty, `category_snapshot`), `docs/coop-mirror.md` (F4, kľúče zrkadla), `docs/event-log.md` (denník, príčiny), `docs/gang-networks.md` (územia gangov, intel), `docs/engine-fork.md` (F5, nový riadok F14). Mockup: `prototypes/visual-mockup/render_galaxy_map.py` → `out_real/sb2_mockup_sheet_5.png`.

## Out of scope tohto dokumentu

- Samostatné okno mapy sektora (engine-fork F5) a plánovač trás 01 – vrstvy idú do existujúcej navigačnej konzoly.
- Mapa v systémovom a planetárnom pohľade konzoly – vrstvy sú iba v pohľade na hviezdokopu (universe view).
- Klikateľné akcie na mape (objednať konvoj, vyhlásiť embargo, nastaviť trasu) – mapa iba ukazuje, rozhoduje sa inde.
- Predpoveď budúcnosti (Almanac 15) – mapa ukazuje stav a vek dát, nie prognózu.
- Hmla vojny pre frakcie a konflikty – sú to verejné správy (sekcia 7.1).
- Nové sprity hviezd, nový rám konzoly, efekty žiary – používa sa vanilla art.

## 1. Cieľ a čo hráč vidí

Hráč otvorí navigačnú konzolu na lodi (vanilla/FU okno „Navigačná konzola“) a okrem hviezd vidí, **komu patrí okolie, kde sa bojuje, kade idú konvoje a kde je čo lacné**. Je to najkratšia cesta k pillaru Transparent depth: stav galaxie, ktorý dnes vidno iba v termináli `sb2_market` na stanici, je na mape, kde hráč aj tak rozhoduje, kam letí.

Vrstvy sa zapínajú tlačidlami v ľavom stĺpci konzoly (rovnaký stĺpec 13x13 tlačidiel ako vanilla záložky, loď, úloha, súradnice a Peacekeepers). Viac vrstiev naraz sa sčíta; Frakcie + Konflikty je predvolená dvojica.

| # | Vrstva (cs) | Čo ukazuje | Fáza |
|---|---|---|---|
| 1 | **Frakce** | systémy so známou stanicou zafarbené kontrolujúcou frakciou; územie ako buňky mriežky so schodovitým okrajom a 1 px tmavším okrajom; sporné územie (rozdiel vplyvu pod `contested_margin`) šachovnicou z farieb oboch frakcií; hover ukáže vplyv v % | P1 |
| 2 | **Konflikty** | blokáda ako prerušovaný červený pixelový kruh okolo systému s počtom zostávajúcich dní; vojna ako 2 px červená hranica medzi územiami dvoch frakcií a štítok „VÁLKA Apex × Floran, den 6 z 20“ | P1 |
| 3 | **Obchod** | trasy konvojov ako čiarkované čiary (štýl vanilla `travelLine`), konvoj ako 5x5 značka v farbe frakcie, zdržaný konvoj červene s dôvodom; stanice s 9x9 odznakom kategórie exportu/importu (ruda, jedlo, lieky, palivo) a šípkou ▲/▼ | P2 |
| 4 | **Ceny** | výber komodity (reálna ikona itemu, šípky medzi sledovanými komoditami), systémy s kruhom na 5-stupňovej škále lacné → drahé a cenou pod hviezdou, arbitráž (najlacnejšia → najdrahšia známa stanica v okne s maržou v %) | P2 |
| 5 | **Nebezpečí** | územia gangov podľa intel úrovne (Fáma = rozmazaný kruh, Stopa+ = šrafované systémy), úkryty, riziko pirátov z Regional Heat 07 | P3 (po 27, 07) |
| 6 | **Moje stopy** | kde som obchodoval (posledných N návštev), ciele aktívnych zákaziek, kde sú členovia co-op skupinky | P3 |

### 1.1 Čerstvosť informácií

Údaje o trhu nie sú všadeprítomné. Každý systém má **vek dát** a tooltip ho vždy ukáže („data před 3 dny“). Pravidlá (detail v sekcii 7):

- Frakcie a konflikty sú verejné správy, vždy aktuálne k dnešnému dňu galaxie.
- Ceny, exporty a stav staníc sú také staré ako posledný snapshot (návšteva člena skupinky alebo príchod konvoja z tej stanice na stanicu, ktorú niekto navštívil).
- Dáta staršie než `stale_days` (5) sa kreslia šedou, cena sa neukáže („?“), škála cien ich ignoruje.

### 1.2 Tooltip systému

Vanilla tooltip pri hoveri hviezdy (`systemTooltipConfig`: čierny rám 128x24, zelený okraj, typ hviezdy vľavo, PROZKOUMÁNO/NEPROZKOUMÁNO vpravo, meno dole zelenou) ostáva a **natiahne sa o riadky SB2** podľa zapnutých vrstiev, najviac `tooltip_max_rows` (4):

```
Žlutá hvězda                    PROZKOUMÁNO
■ Apex 46 %   ■ Lidé 41 %
Sporné území, rozdíl pod 10 %
Stanice: 1 · data před 3 dny
               Kessel IV
```

Ďalšie riadky podľa vrstiev: „Blokáda Apex – zbývá 9 dní“, „Titanová ruda 588 (+30 % blokáda Apex)“ (dôvod ceny z DPS, rovnaký text ako u obchodníka), „Konvoj Floran zdržen blokádou +2 d“.

## 2. Vizuálny štýl

**Cieľ štýlu od autora**: referenčný obrázok z generátora obrázkov (`galaxy_map_reference_gemini.jpg`, lokálny súbor autora, nie je v repozitári). Preberá sa z neho: územia ako vyplnené oblasti zarovnané na mriežku so schodovitým okrajom a 1 px tmavším okrajom, šachovnica pre sporné územie, prerušovaný červený kruh blokády, bodkované trasy konvojov s malými značkami, stĺpec štvorcových prepínačov s ikonami vľavo, malé ikony tovaru pri systémoch, tooltip pri systéme. **Nepreberá sa**: vymyslený kovový rám so skrutkami a leskom (ostáva vanilla rám konzoly a jej tlačidlá), mäkká žiara okolo hviezd (ostávajú ostré vanilla sprity), tenká čiara vojny (je to hrubšia pixelová hranica).

Pravidlá (overené mockupom, panel f porovnáva vanilla a SB2 výrez):

1. Všetko sa kreslí v natívnych pixeloch rozhrania (interface px) a engine to zväčší celočíselne (scale 3 na 1080p) bez vyhladzovania. Žiadne prechody, priehľadné rozmazanie ani 1 px vektorové čiary na zväčšenej úrovni.
2. Paleta je vzorkovaná z `interface/cockpit/*.png`: `G_HI (23,178,0)`, `G_MID (35,110,14)`, `G_DK (19,59,8)`, čierna; čiara súhvezdia `(150,150,150)`, `travelLine` biela s čiarkou 4/2. Červená konfliktov `(196,44,30)` s tmavým lemom `(96,20,14)`, šedá starých dát `(88,88,88)`.
3. Farby frakcií sú z `sb2_factions.config` (`color`), na mape tlmené: výplň 30 %, okraj 62 % jasu. Config môže dať frakcii vlastné `map_fill` / `map_edge`.
4. Územie: bunky mriežky v súradniciach vesmíru (`cell_units` = 2, teda 6 px pri vanilla zoome 3 px na jednotku), plná tlmená výplň, 1 px okraj. Sporné: šachovnica 1 px. Vojna: 2 px červená na spoločnej hranici dvoch území.
5. Blokáda: pixelový kruh (midpoint), prerušovaný 3 zap / 2 vyp, tmavý lem zvonka – rovnaký jazyk ako výberový kruh konzoly.
6. Trasy: Bresenham čiara 1 px, čiarkovaná 4/2 (ako cesta lode), zdržaná červená; konvoj 5x5 (čierny lem, farba frakcie, biele jadro; zdržaný červené jadro).
7. Ikony: prepínače 13x13 v ráme `zoombutton.png` (zapnuté = svetlý okraj a tmavozelená výplň, vypnuté = stredný okraj a čierna), glyf 9x9 jednou farbou. Odznaky staníc 9x9 s glyfom 5x5 vo farbe kategórie. Žiadne zmenšené item ikony; reálna ikona itemu (16x16) iba vo výbere komodity.
8. Text vanilla fontom (hobo 8), štítky v ráme tooltipu (čierna, 1 px okraj). Všetky texty cez `sb2_i18n`.
9. Poradie kreslenia: pozadie → územie a kruhy blokád → čiary súhvezdí a hviezdy (vanilla) → trasy, konvoje, odznaky, štítky → kurzor a tooltip (vanilla). Hviezdy ostávajú nad výplňou, aby mapa ostala navigačná.

## 3. Zistenie: konzola je Lua, nie C++

Pôvodný predpoklad („engine kreslí mapu v C++“) neplatí. V repozitári forku (`C:\Users\rasti\openstarbound`, vetva `sb2/dev`) nie je `StarCockpitInterface`; `MainInterfacePanes::Cockpit` je iba meno panelu. Navigačná konzola je **vanilla ScriptPane**:

- `interface/cockpit/cockpit.config` (layout, `scripts: ["/interface/cockpit/cockpit.lua"]`, canvas `consoleScreenCanvas` `[1, 47, 395, 368]` = 394x321 px, `systemTooltipConfig`, `cockpitViewSettings`),
- `cockpit.lua` (stavový automat: `universeScreenState`, `systemScreenState`, `planetScreenState`, `createTooltip`, `update`),
- `cockpitview.lua` (globálna tabuľka `View`, `View:render(dt)` volá `canvas:clear()` a celý obraz kreslí **každý frame**: `renderBackground`, `renderStars`, `renderSystem`, ...; prevod súradníc `View:uToScreen`).
- **FU dodáva vlastné kópie všetkých troch súborov** (`fu_unpacked/interface/cockpit/`, `consolebody.png` 404x368, iné tlačidlá, `fu_text`); `cockpitview.lua` je takmer zhodný s vanilla.

Dôsledky pre návrh:

- Pohľad na hviezdokopu: mierka `scale.universe` 0.003 × `universeSystemRatio` 1000 = **3 px na jednotku vesmíru**, okno ukáže asi 131 × 107 jednotiek; `universeScreenState` volá `celestial.scanSystems` a `scanConstellationLines` každý frame, hover je `closestSystemInRange(..., 2.5)`.
- Hover tooltip je konfigurácia `systemTooltipConfig`, ktorú stav nastaví do `self.tooltipOverride` a vráti globálna `createTooltip(screenPosition)`.
- Mod sa do konzoly dostane bez engine zmeny: JSON patch `cockpit.config` pridá skript do `scripts`, ten zdieľa globálny Lua kontext s `cockpit.lua` a obalí `View.renderStars` a `createTooltip` (sekcia 4).
- Engine zmena je potrebná iba na **výkon a pixelovú presnosť** kreslenia (sekcia 5): canvas sa každý frame maže, takže územie po bunkách by v Lua znamenalo stovky volaní `drawRect` za frame.

## 4. Napojenie na konzolu (mod)

### 4.1 Patch `mod/interface/cockpit/cockpit.config.patch` (RFC 6902, iba `add`)

- `add /scripts/-` → `/interface/cockpit/sb2_map_overlay.lua` (skript sa načíta po FU `cockpit.lua`, nič neprepisuje).
- `add /gui/sb2Layer<Id>` – šesť tlačidiel 13x13 (`base`/`hover` z `/interface/sb2/map/layerbutton.png`), pozície v stĺpci x = 4 pod tlačidlom Peacekeepers (vanilla y 255) a nad `zoomOut` (y 51): y = 238, 223, 208, 193, 178, 163. Callbacky `add /scriptWidgetCallbacks/-`.
- Tooltipy tlačidiel (názov vrstvy) nejdú cez vanilla `topLeftButtons`, ale cez vlastnú tabuľku v overlay skripte, ktorý obalí `createTooltip`.
- `add /sb2Map` → cesta na `mod/configs/sb2_map.config` (nič viac v cockpit.config).

Patch iba pridáva kľúče, ktoré FU ani vanilla nemajú; pri update FU sa nič nerozbije, ak FU nezmení meno canvasu alebo globálnu `View`.

### 4.2 Skript `sb2_map_overlay.lua` (klient, ScriptPane kontext)

- `init` (obalený): načíta config, prečíta zrkadlo (sekcia 6.3), postaví vrstvy (`sb2_map_layers.build`), odovzdá ich enginu (F14) alebo Lua fallbacku.
- `View.renderStars` (obalený): pred originálom nastaví transformáciu vrstiev podľa `View.universeCamera` (jedno volanie pri zmene kamery), originál nakreslí hviezdy nad územím; overlay „nad“ (trasy, štítky) sa kreslí po origináli.
- `createTooltip` (obalený): ak vanilla vrátila `systemTooltipConfig` a hover systém má v súhrne SB2 riadky, kópia configu dostane ďalšie labely a vyššie pozadie (`imageStretch` z `systemtooltip.png`). Hover systém sa zistí rovnako ako vanilla (`closestSystemInRange` nad `View.stars.systems`), súhrn je hotová tabuľka `summary[system_key]` (O(1)).
- `update` (obalený, lacný): raz za `poll_seconds` (2 s) porovná `seq` zrkadla; ak sa zmenil, prestaví vrstvy. Inak nič.
- Bezpečnosť: ak chýba `View`, `View.renderStars` alebo `createTooltip` (iná verzia FU), skript zapíše jednu chybu `[SB2_MAP] cockpit API changed: <čo chýba>, map layers disabled` a vypne sa. Konzola funguje ďalej. Nejde o dáta savu, takže pravidlo „radšej crash“ tu znamená hlasnú chybu, nie pád navigácie.

### 4.3 Čistý modul `mod/scripts/sb2_map_layers.lua` (stable API od P1)

`sb2_map_layers.build(mirror_state, player_state, config, opts) -> { layers, summary, stats }`

- vstup: plochá mapa zrkadla (sekcia 6.3), lokálny stav hráča (Moje stopy), config, `opts.active` (zapnuté vrstvy), `opts.item` (komodita vrstvy Ceny), `opts.today`;
- výstup: `layers` vo formáte F14 (sekcia 5.3) v súradniciach vesmíru, `summary[system_key]` pre tooltip, `stats` (počty, čas) pre log;
- bez `celestial`, `widget`, `root` – testovateľné mimo hry (Lua 5.1/5.3/5.4), rovnaký vzor `sb2_load` + `_G[...]` ako ostatné moduly.

## 5. Engine: F14 – retained vrstvy canvasu

### 5.1 Prečo

Bez engine zmeny musí overlay každý frame znovu poslať všetky tvary, lebo `View:render` volá `canvas:clear()`. Územie v okne je rádovo 60 × 50 buniek; po zlúčení do riadkových úsekov ~ 300–700 `drawRect` za frame, plus čiary rozložené na pixely (Bresenham v Lua) a kruhy. To je síce UI, nie entity tick, ale 1 ms rozpočet chceme držať aj tu a pixelovú presnosť `drawLine` (GL čiara so šírkou) nevieme zaručiť. F14 presunie rasterizáciu do C++ a Lua posiela dáta iba pri zmene.

### 5.2 API (aditívne, `CanvasWidget` + Lua bindingy)

```
canvas:setLayer(name, spec)               -- vytvorí alebo nahradí vrstvu; spec je JSON (5.3); chyba pri porušení limitov
canvas:setLayerTransform(name, t)         -- t = { origin = {ux, uy}, scale = px_per_unit, offset = {x, y} }
canvas:setLayerVisible(name, visible)
canvas:removeLayer(name)
canvas:layerNames() -> { name, ... }
```

- Vrstva **prežije `canvas:clear()`**; engine ju kreslí v `renderImpl` pod (`z = "under"`) alebo nad (`z = "over"`) okamžitými kresbami daného framu.
- Súradnice vrstvy sú „layer units“ (pre mapu jednotky vesmíru). Transformácia ich prevedie na px canvasu a **zaokrúhli na celé interface px**; rasterizácia prebehne v interface px a textúra sa kreslí s nearest filtrom, takže pri interface scale 3 je každý pixel štvorec 3x3.
- Rasterizácia (bunky, okraje, kruhy, čiary) sa robí do textúry raz pri `setLayer` alebo pri zmene `scale` (cache podľa mierky); posun (`origin`, `offset`) je iba posun textúry. Bodky (`dots`) a sprity sa kreslia každý frame z hotového zoznamu (lacné, potrebné kvôli pohybu).
- Zistenie za behu: `if canvas.setLayer then ... else fallback end` (vzor `sb2_fu_check`). Vanilla engine a OSB bez F14 použijú Lua fallback (5.6).

### 5.3 Formát `spec` (schema `v = 1`)

```
{
  "v": 1,
  "z": "under",
  "palette": [[0,0,0,0], [59,36,66,255], [122,74,137,255], ...],     // max 64 farieb, index 0 = priehľadná
  "cells": {                                                          // voliteľné
    "origin": [ux0, uy0], "size": 2, "w": 96, "h": 80,
    "data": "<base64 bajtov, 1 bajt = index palety alebo 255 = vzor>",
    "patterns": { "255": { "checker": [3, 5] } },                     // sporné bunky: šachovnica 1 px
    "borders": [ { "a": 1, "b": null, "color": 2, "width": 1 },        // okraj medzi indexmi a, b (null = prázdno)
                 { "a": 1, "b": 4, "color": 9, "width": 2 } ]          // vojna: 2 px
  },
  "rings":  [ { "at": [ux, uy], "r": 13, "color": 9, "outline": 10, "dash": [3, 2] } ],   // r v interface px
  "lines":  [ { "from": [ux, uy], "to": [ux, uy], "color": 11, "width": 1, "dash": [4, 2], "trim": 8 } ],
  "dots":   [ { "line": 0, "t": 0.55, "speed": 0.0, "sprite": "/interface/sb2/map/convoy.png:apex" } ],
  "sprites":[ { "image": "/interface/sb2/map/badges.png:ore", "at": [ux, uy], "offset": [7, 5] } ],
  "labels": [ { "at": [ux, uy], "offset": [14, 8], "lines": [["Blokáda Apex", 9], ["zbývá 9 dní", 12]], "box": [0, 9] } ]
}
```

- `rings.r`, `offset`, `trim` sú v interface px (neškálujú sa so zoomom, ako vanilla značky); polohy v jednotkách vesmíru.
- Texty `labels` pripraví Lua cez `sb2_i18n` (engine nič neprekladá), font je font canvasu (hobo 8).
- Hit-test engine nerobí; hover rieši Lua (vanilla už pozná hover systém).

### 5.4 Limity (porušenie = Lua chyba s menom vrstvy a limitom, nič sa ticho neoreže)

| Položka | Limit |
|---|---|
| vrstiev na canvas | 8 |
| `palette` | 64 farieb |
| `cells` | w × h ≤ 262 144 (512 × 512), `size` > 0 |
| `rings` / `lines` / `dots` | 256 / 512 / 256 |
| `sprites` / `labels` | 512 / 64, label ≤ 4 riadky |
| veľkosť `spec` | 256 KiB JSON |
| textúra rastra | ≤ 2048 × 2048 px; pri väčšom (extrémny zoom) sa raster kreslí po dlaždiciach |

### 5.5 Výkonový rozpočet

| Krok | Kedy | Rozpočet |
|---|---|---|
| `sb2_map_layers.build` (Lua) | otvorenie mapy, zmena `seq` zrkadla, prepnutie vrstvy alebo komodity | ≤ 10 ms (60 staníc, 40 konvojov) |
| `setLayer` (C++ raster) | po build | ≤ 2 ms |
| `setLayerTransform` (Lua → C++) | iba keď sa zmení kamera (posun, zoom, prechod) | ≤ 0.02 ms |
| kreslenie vrstiev za frame (C++) | každý frame, kým je konzola otvorená | ≤ 0.1 ms |
| Lua overlay za frame (bez F14 zmeny dát) | každý frame | ≤ 0.05 ms (porovnanie `seq`, transform) |

Nič z toho nebeží, keď je konzola zatvorená. Server nerobí nič nové (dáta sú v zrkadle F4).

### 5.6 Lua fallback (bez F14)

Rovnaký `spec`, kreslený v `View.renderStars` cez existujúce volania: bunky ako riadkové úseky `drawRect` (zlúčené rovnaké indexy), okraje ako úseky 1–2 px, kruhy a čiary ako zoznam pixelových úsekov predpočítaný pri build (nie Bresenham každý frame), sprity `drawImage`, štítky `drawText`. Fallback meria vlastný čas (`os.clock` nie je v ScriptPane vždy; použije sa počet volaní) a nad `fallback_max_calls` (800) za frame vypne výplň území a nechá iba okraje a kruhy, s jedným riadkom v logu.

### 5.7 Riadok pre `docs/engine-fork.md` sekciu 3

| F14 | Retained overlay vrstvy v canvas widgete (`canvas:setLayer/setLayerTransform/setLayerVisible/removeLayer`): mriežka buniek s paletou a šachovnicou, okraje 1–2 px, pixelové kruhy, čiarkované čiary, bodky, sprity a štítky rasterizované v C++ v natívnych interface px, prežijú `canvas:clear()` | navigačná konzola je vanilla Lua ScriptPane, ktorý canvas maže a kreslí každý frame; územie po bunkách by v Lua stálo stovky volaní za frame a GL čiary nie sú pixelovo presné; design `docs/galaxy-map.md` 5 | M | áno, všeobecne užitočné |

C++ miesta: `source/windowing/StarCanvasWidget.{hpp,cpp}` (úložisko vrstiev, `renderImpl`), `source/windowing/StarWidgetLuaBindings.cpp` (bindingy), nový čistý modul `source/windowing/StarCanvasLayer.{hpp,cpp}` (validácia a raster, bez GL), gtest `canvas_layer_test.cpp`, dokumentácia `doc/lua/openstarbound/canvaslayers.md`. Bez zmeny savu a sieťového protokolu.

Vzťah k F5 (vlastné okno mapy sektora): pre mapu galaxie F14 nahrádza F5; F5 ostáva iba ak by vznikol samostatný plánovač (otázka 3 v sekcii 11).

## 6. Mod: dáta pre vrstvy

### 6.1 Zdroje

| Vrstva | Dáta (už existujú) | Nové (aditívne) |
|---|---|---|
| Frakce | zrkadlo `i/<stanica>` (riadok vplyvu), `s/<stanica>.c` (world_coords → `system_key`), `f/<frakcia>`; prahy `sphere_threshold` (0.4) zo `sb2_factions.config` | – |
| Konflikty | `e/<id>` aktívne blokády (`regional_key`, `faction`, `expires_day`), `f/<frakcia>` (`at_war_with`, `war_days`), `max_war_days` | – |
| Obchod | `c/<konvoj>` `{s, d, f, c, a, r, m, b}`, `s/<stanica>.c` | `s/<stanica>.x` = exporty (2–3 kategórie, ~30 B) |
| Ceny | `s/<stanica>.p` (priemer supply/demand na kategóriu) ako záložný odhad | `ps/<stanica>` = `{ d = deň, p = { item = cena } }` pre sledované komodity zo `sb2_map.config:price_items` (≤ 24), zapisuje `commitDelivery` z výsledku agenta stanice |
| Nebezpečí | stav gangov a intel (gang doc 7.2, 7.5), Regional Heat 07 | závisí na 27 a 07 |
| Moje stopy | player property (lokálne), zákazky `sb2_bounty_contracts` (`world_coords` cieľa) | player property `sb2_map_trail` (ring buffer 50 návštev: `system_key`, deň, obrat), zrkadlo `pl/<uuid>` `{ n = meno, sys, d }` pri warpe člena skupinky |

### 6.2 Príprava

- **Systém je jednotka mapy.** Stanice sa zoskupia podľa `system_key`; vplyv systému = priemer riadkov vplyvu jeho staníc. Vlastník = frakcia s najvyšším vplyvom, ak ≥ `sphere_threshold`; sporné, ak rozdiel prvých dvoch < `contested_margin` (0.10) a obe ≥ `contested_min` (0.25).
- **Územie** = bunky mriežky (`cell_units`) do `territory_radius_units` (18) od vlastnených systémov; bunku vyhrá systém s najvyšším `vplyv × (1 − d / R)^0.6` (Voronoi s dosahom), sporný systém dá šachovnicu. Počíta sa raz pri zmene dát nad všetkými známymi systémami (60 × ~320 buniek ≈ 20 000 vyhodnotení, cieľ ≤ 5 ms), nie pri posune kamery.
- **Vojna**: hranica medzi bunkami frakcie A a B, ak `f/A.at_war_with == B`; štítok v ťažisku spoločnej hranice viditeľnej v okne.
- **Konvoje**: poloha = `(dnes + zlomok dňa − a) / (r − a)`; zlomok dňa z hodín odohraného času, ak ho zrkadlo nesie, inak 0.5 (konvoj stojí v strede dnešného úseku). Bodka sa hýbe iba kozmeticky (`speed` v F14) v rámci dnešného úseku.
- **Ceny**: škála sa počíta z čerstvých cien v **aktuálnom okne** (min → max, 5 krokov), arbitráž = najlacnejšia a najdrahšia čerstvá stanica v okne; bez `ps/` (pred P2 zápisom) vrstva ukáže odhad z kategórie s nápisom „odhad“ a bez čísel.
- **Súhrn pre tooltip** (`summary[system_key]`): vplyv top 2, stav (sporné, blokáda, vojna), ceny sledovanej komodity s dôvodom, vek dát, posledný návštevník.

Prestavba je **lazy**: pri otvorení konzoly, pri zmene `seq` zrkadla (denný krok alebo throttle 10 s na serveri), pri prepnutí vrstvy alebo komodity. Nikdy za frame.

### 6.3 Odkiaľ overlay číta zrkadlo

Overlay beží v ScriptPane konzoly, nie v player skripte. Zrkadlo F4 drží player host; overlay si ho vypýta správou `world.sendEntityMessage(player.id(), "sb2.host.mirror", {})` (existujúca správa, `coop-mirror.md`), odpoveď je promise, ktorú `update` dočká. Bez zrkadla (vanilla klient, `reason = partial/stale`) ide request cesta `sb2.universe.*` ako panel Frakcie; ak nie je ani tá, vrstvy sú prázdne a tlačidlá ukážu tooltip „Data galaxie nejsou k dispozici“.

### 6.4 Config `mod/configs/sb2_map.config` (schema 1)

```json
{
  "schema_version": 1,
  "cell_units": 2,
  "territory_radius_units": 18,
  "contested_margin": 0.10,
  "contested_min": 0.25,
  "stale_days": 5,
  "tooltip_max_rows": 4,
  "poll_seconds": 2,
  "fallback_max_calls": 800,
  "fill_brightness": 0.30,
  "edge_brightness": 0.62,
  "colors": { "war": [196, 44, 30], "war_outline": [96, 20, 14], "stale": [88, 88, 88], "route": [255, 255, 255],
              "price_scale": [[72,160,52],[140,176,40],[214,176,40],[214,112,34],[196,44,30]] },
  "price_items": ["titaniumore", "durasteelbar", "wheat", "medkit", "liquidfuel"],
  "layers": [
    { "id": "factions",  "icon": "frakce",    "default_on": true,  "phase": 1 },
    { "id": "conflicts", "icon": "konflikty", "default_on": true,  "phase": 1 },
    { "id": "trade",     "icon": "obchod",    "default_on": false, "phase": 2 },
    { "id": "prices",    "icon": "ceny",      "default_on": false, "phase": 2 },
    { "id": "danger",    "icon": "nebezpeci", "default_on": false, "phase": 3, "requires": "sb2_gangs" },
    { "id": "trail",     "icon": "stopy",     "default_on": false, "phase": 3 }
  ]
}
```

Frakcie môžu v `sb2_factions.config` dostať voliteľné `map_fill` a `map_edge` (inak odvodené z `color`). Kategórie a ich glyfy sú v `sb2_economy_tags` / config, nie v Lua. Voľba vrstiev a komodity sa pamätá v player property `sb2_map_prefs` (per hráč, nemení nič ostatným).

### 6.5 Lokalizácia

Nové kľúče vo všetkých troch balíkoch `en|sk|cs` (test to kontroluje): `map.layer.<id>` (názov, tooltip tlačidla), `map.tooltip.influence`, `map.tooltip.contested`, `map.tooltip.blockade` (`{faction}`, `{days}`), `map.tooltip.war`, `map.tooltip.convoy_delayed`, `map.tooltip.price` (`{item}`, `{price}`, `{reason}`), `map.age.today|days` (`{n}`), `map.legend.cheap|expensive|stale|estimate`, `map.unavailable`, `map.war_label` (`{a}`, `{b}`, `{day}`, `{max}`). Dôvody cien idú existujúcou cestou `sb2_faction_economy.formatReason`.

## 7. Znalosti a co-op

### 7.1 Kto čo vie

- **Frakcie a konflikty**: verejné (vysielanie Peacekeepers a frakčné správy). Mapa ukáže aktuálny stav; vek dát sa pre ne nezobrazuje.
- **Trh a konvoje**: znalosť skupinky. Snapshot stanice sa obnoví pri doručení (svet stanice načítaný = návšteva člena skupinky) a pri príchode konvoja z nej na stanicu, ktorej snapshot je čerstvejší (konvoj nesie správu o zdroji, `snapshot_day` zdroja = deň odchodu). Konvoje samotné sú viditeľné, ak je známy zdroj alebo cieľ.
- **Gangy**: intel úrovne podľa gang docu 8.1, nič navyše.
- Zdieľaná znalosť pre celú skupinku (rovnako ako intel gangov, gang doc 4.1); per-hráč znalosť je mimo rozsahu.

### 7.2 Co-op

- Zdroj pravdy je universe host na serveri; overlay je iba čitateľ zrkadla F4. Eventual consistency: mapa môže zaostávať o throttle okno (10 s) alebo do ďalšieho dňa.
- Nové kľúče zrkadla (`s/.x`, `ps/`, `pl/`) idú v dennej delte; rozpočet: `ps/` 60 staníc × 24 itemov × ~10 B ≈ 15 KB vo full snapshote (limit 32 × 56 KB), `pl/` 8 × ~60 B.
- `pl/<uuid>` (P3): universe skript ho aktualizuje v hooku `overrideWarp` (OSB, vráti `nil`, iba číta cieľ) alebo pri `acceptConnection`; odpojený hráč zmizne po `doDisconnection`.

## 8. Fázy

| Fáza | Obsah | Závisí na | Verzia |
|---|---|---|---|
| P0 | `sb2_map_layers` (čistý modul + testy), patch konzoly, tlačidlá, Lua fallback iba okraje území, meranie počtu volaní | in-game overenie M5–M8 a F4 (brzda) | v1.0 |
| P1 | **Frakce + Konflikty**: územie, sporné, blokády, vojny, tooltip; F14 vo forku | P0, F14 | v1.0 |
| P2 | **Obchod + Ceny**: trasy, konvoje, odznaky staníc, výber komodity, škála, arbitráž, vek dát; `s/.x` a `ps/` v zrkadle | P1, M7 napojený, merchant hook M6 overený | v1.0 |
| P3 | **Nebezpečí + Moje stopy**: územia gangov podľa intel, úkryty, riziko; stopa hráča, zákazky, členovia skupinky (`pl/`) | P2, 27 Gang Networks, 07 Regional Heat | po v1.0 (v1.x) |

## 9. Riziká a neznáme

| Riziko | Dopad | Zmiernenie |
|---|---|---|
| FU zmení `cockpit.lua`/`cockpitview.lua` (meno `View`, `createTooltip`, canvas) | overlay sa vypne | kontrola API pri `init`, jedna hlasná chyba, konzola funguje; postup pri update FU v README modu |
| Iný mod tiež obaľuje konzolu | poradie obalení | obaľujeme iba volaním originálu; žiadne prepisy |
| Hustota hviezd vo FU galaxii (viac systémov na jednotku) | prekrývajúce sa odznaky a štítky | odznaky iba pre systémy so stanicou SB2, štítky s jednoduchým odsúvaním a stropom 64 |
| Mierka `neighbour_distance` / `max_route_distance` vs. jednotky vesmíru | územia príliš malé alebo veľké | `territory_radius_units` je samostatný config; overiť na reálnych `world_coords` po M5 |
| Pohyb a zoom kamery (prechod na systémový pohľad) | vrstvy „plávajú“ | transform pri každej zmene kamery, pri `drawSystem` vrstvy skryté |
| `sendEntityMessage` z ScriptPane konzoly | neoverené na forku | fallback cez `sb2.universe.*` request; test P0 |
| Výkon fallbacku na vanilla engine | pokles FPS pri otvorenej konzole | strop volaní a degradácia na okraje |
| Engine údržba F14 | ďalšia C++ plocha | čistý modul bez GL, gtest, upstream PR (malé a všeobecné) |

## 10. Test plan

### 10.1 Unit (`mod/tests/sb2_map_layers_test.lua`, Lua 5.1/5.3/5.4)

1. Zoskupenie staníc podľa `system_key`, priemer vplyvu, vlastník a prah `sphere_threshold`.
2. Sporný systém: rozdiel pod `contested_margin` → vzor šachovnice; nad → vlastník.
3. Územie je deterministické (rovnaký vstup → rovnaké bajty `cells.data`), bunky zarovnané na mriežku v súradniciach vesmíru (posun kamery nemení raster).
4. Vojna: okraj `width = 2` iba medzi bunkami dvoch frakcií vo vojne; mier → okraj 1 px.
5. Blokáda: kruh pre každý aktívny `e/` event, `expires_day − dnes` v štítku; expirovaný event nič nekreslí.
6. Konvoj: poloha v rozsahu 0..1, zdržaný (`b`) červený, konvoj bez známych koncov sa nekreslí.
7. Ceny: škála iba z čerstvých dát v okne, staré (> `stale_days`) bez ceny a šedé, arbitráž správna dvojica a marža; bez `ps/` režim odhadu.
8. Limity F14: veľká galaxia (500 systémov) nikdy neprekročí limity `spec`, inak `build` hlási chybu (žiadne tiché orezanie).
9. Lokalizácia: všetky `map.*` kľúče v `en|sk|cs`.
10. Výkon: `build` nad 60 stanicami a 40 konvojmi pod 10 ms (os.clock v teste).

### 10.2 Engine F14 (gtest `canvas_layer_test.cpp`)

Bresenham koncové body a čiarkovanie 4/2, midpoint kruh a dash 3/2, šachovnica, okraj 1/2 px, zaokrúhlenie transformácie na celé px, každý limit vráti chybu, vrstva prežije `clear()`.

### 10.3 In-game (autor, fork build `C:\Users\rasti\sb2_engine`, hra pred inštaláciou vypnutá)

1. Konzola sa otvorí s FU aj bez SB2 dát (nový svet): tlačidlá sú, mapa bez vrstiev, žiadna chyba `[SB2_MAP]`.
2. Seed demo: Frakce ukáže územia a sporný systém, tooltip má riadky SB2 a meno systému dole.
3. Blokáda a vojna z dema: kruh, 2 px hranica, štítky s dňami; po „Další den“ sa počty dní znížia.
4. Posun a zoom mapy: územie sa hýbe s hviezdami, okraje ostanú ostré (bez rozmazania), FPS v debug overlay bez poklesu.
5. Co-op (2 klienti): druhý hráč vidí rovnaké územia po dennom kroku (≤ 10 s), prepínače sú per hráč.
6. Výmena za vanilla engine (ak je po ruke): fallback kreslí aspoň okraje, log ukáže jeden riadok o fallbacku.
7. P2: konvoj z dema na trase, zdržaný červený s dôvodom; Ceny pre titánovú rudu, šedé staré stanice, arbitráž.

## 11. Otvorené otázky pre autora (s návrhom odpovede)

**Rozhodnuté 2026-12-31:** autor prijal všetkých 8 navrhnutých odpovedí nižšie. Platia ako zadanie pre implementáciu (až po zrušení brzdy, `CLAUDE.md`).

1. **Predvolené vrstvy?** Návrh: Frakce + Konflikty zapnuté, ostatné vypnuté; voľba sa pamätá per hráč.
2. **Frakcie a konflikty bez hmly vojny?** Návrh: áno, sú verejné; hmla iba pre trh (vek dát) a gangy (intel). Zodpovedá transparent depth.
3. **F5 (samostatné okno mapy sektora) ešte treba?** Návrh: nie pre v1.0; F14 + konzola pokryje mapu. F5 ponechať v tabuľke ako „odložené“.
4. **Ceny: presné ceny v zrkadle (`ps/`) alebo iba odhad z kategórie?** Návrh: presné pre krátky zoznam sledovaných komodít (≤ 24, config), odhad z kategórie ako záložný režim.
5. **Ukazovať polohu členov skupinky (P3)?** Návrh: áno, iba systém (nie planéta), so dňom; je to trust-based skupinka.
6. **Mapa iba na vlastnej lodi?** Návrh: áno, kde funguje navigačná konzola (FU ju obmedzuje na vlastnú loď); Trade Ledger PDA (v0.5 item) neskôr môže otvoriť tú istú konzolu iba na čítanie.
7. **Upstream PR pre F14?** Návrh: áno po in-game overení; je malý, všeobecný a bez zmeny protokolu.
8. **Štítky vojen a blokád vždy, alebo iba pri hoveri?** Návrh: vždy, s jednoduchým odsúvaním; pri viac ako 64 štítkoch iba pri hoveri.

## Status

- **Verzia**: v1, fáza P0 implementovaná (strana modu)
- **Dátum**: 2026-12-31
- **Stav**: `mod/scripts/sb2_map_layers.lua` (čistý modul), `mod/interface/cockpit/` (patch + overlay), `mod/configs/sb2_map.config`, tlačidlá `mod/interface/sb2/map/layerbutton.png` (generátor `prototypes/sprites/draw_map_buttons.py`), testy `sb2_map_layers_test.lua` a `sb2_map_overlay_test.lua`. V hre neoverené. Otázky v sekcii 11 rozhodnuté (2026-12-31).
- **S F14** (`canvas.setLayer`, zistené za behu): modul posiela výplne, šachovnicu, okraje, vojnovú hranicu, kruhy blokád a štítky (vrstvy `sb2_territory`, `sb2_labels`). Overené iba proti pravidlám validácie zo zdrojáku F14, nie v engine.
- **Bez F14**: iba okraje území a 2 px vojnová hranica cez `drawRect` (kruhy, štítky a šachovnica sa nekreslia).
- **Merania** (testy, 394×321 px, zoom 3): 60 staníc: 9 224 buniek, 472 segmentov, **104 `drawRect` za frame**; 4 systémy: 107. Strop `fallback_max_calls` 800. `build` 8–20 ms v interpretovanom Lua pre okno 4× väčšie než obraz (cieľ 10 ms; beží iba pri zmene dát a opustení okna).

Odchýlky od návrhu:

1. Vstup `build` je pohľad na frakcie `{ state, stations, day }` (odpoveď `sb2.host.mirror` / `getFactions`), nie plochá mapa zrkadla; seq sa zisťuje cez `sb2.host.mirrorKeys {"m"}`.
2. Mriežka sa počíta iba pre okno okolo kamery (±2 polovice obrazu) a prestaví sa po jeho opustení; nad celou galaxiou by prekročila limit 262 144 buniek.
3. Tlačidlá vrstiev fáz 2 a 3 sú v patchi, ale skryté (`available_phase` = 1 v `sb2_map.config`).
4. Tooltip systému s riadkami SB2 (1.2) nie je v P0; `summary[system_key]` je pripravený pre P1. Tlačidlá majú tooltip s názvom a stavom.
5. **Otvorené pre F14**: vrstva `z = "under"` leží pod celým okamžitým kreslením, teda aj pod `renderBackground` (nebula, priemerná alfa ~20 %). Územie bude jemne prefarbené. Poradie zo sekcie 2.9 (pozadie → územie) by potrebovalo v F14 napr. kreslenie vrstvy na danom mieste poradia.
6. „Seed demo“ terminálu (10.3 bod 2) mapu nenaplní: demo stav žije v objekte, mapa číta hosta ekonomiky (skutočné registrované stanice).

### P1 (tooltip systému), 2026-12-31

- `mod/scripts/sb2_map_tooltip.lua` (čistý modul): riadky držiteľ a podiel, blokády (dni, vplyv na ceny), vojny (vplyv na ceny), nedostatok na známych staniciach, počet staníc a vek dát; panel `tooltiptop.png` + `tooltiprows.png` (generátor `prototypes/sprites/draw_map_tooltip.py`).
- Nedostatok číta overlay cez `sb2.host.mirrorKeys {"s/"}`, iba zo zrkadla; na ceste host/universe sa riadok neukáže. Prah `shortage_level` (0.5, ako zmluvy).
- Dôvody cien v tooltipe sú iba frakčné efekty (`sb2_faction_economy.config`); reťazcové a ostatné dôvody zrkadlo nenesie.
- Odchýlky: panel je širší (176 px) než vanilla (128 px); `tooltip_max_rows` je 5 (návrh 4), dlhé riadky sa zalomia; riadky bez farebných štvorčekov, farbí sa text. Prekrývajúce sa štítky sa odsúvajú nadol.
- Zarovnanie územia: transformácia vrstiev aj fallback sedia s `View:uToScreen` (najviac 1 px, test). Súradnice staníc sú `celestial.currentSystem().location`, rovnaké ako `system.location` konzoly. Ak v hre územie nesedí, treba screenshot.

### Požiadavka na engine (F14): poradie vrstvy

`z = "under"` kreslí vrstvu pod všetkými okamžitými kresbami framu, teda aj pod pozadím konzoly (`View:renderBackground`, nebula s priemernou alfou ~20 %), ktoré ju prefarbí. Poradie z 2.9 (pozadie → územie → hviezdy) treba v engine: **`canvas:drawLayer(name)`**, ktoré vloží retained vrstvu do zoznamu okamžitých kresieb na mieste volania (vrstva sa potom nekreslí v `under`/`over` prechode). Overlay by ho volal v obale `View.renderStars`; bez funkcie ostáva dnešné správanie. Mod to neobchádza druhým canvasom.

### Oprava: súradnice galaxie vo vrstve F14 (2026-12-31)

V hre sa územie nezobrazilo, hoci log hlásil `engine canvas layers (F14): 249 cells`. Príčina: súradnice galaxie majú |x| až 2^31 (stanica autora `x = -892964345`). Engine F14 drží polohy vrstvy (`cells.origin`, `rings.at`, `transform.origin`) vo `Vec2F` (float32, pri 9·10^8 krok 64 jednotiek) a pixely počíta ako `int` (`roundPx`: `(int)floor(u * scale + 0.5)`); pri mierke 3 je `u * scale` ≈ −2,68·10^9, mimo rozsahu int32 (nedefinované správanie, na x86 `INT_MIN`). Všetky hrany buniek padnú na ten istý pixel, raster nemá šírku a nič sa nenakreslí.

Oprava v mode: `build` dostáva `opts.anchor` (`sb2_map_layers.layerAnchor`, stred okna zarovnaný na `cell_units`) a do vrstiev posiela polohy **relatívne ku kotve**; `layerTransform` posiela kameru tiež relatívne (`origin = kamera − kotva`). Výpočet v Lua je v double, takže rozdiel je presný; vzorec enginu potom dáva rovnaký pixel ako `View:uToScreen` (test). Poloha vrstvy nad 2^23 px je chyba (`too far from the layer anchor`), nie tichý zlý obraz. Fallback segmenty, `summary` a `grid` ostávajú absolútne. Jednorazový riadok `[SB2_MAP] layer check: ...` pri každom otvorení konzoly vypíše kameru, kotvu, transform, počet buniek na obrazovke, či prebehol `drawLayer` a raster z `layerStats`.

Odporúčanie pre engine (fork, voliteľné, mod ho už nepotrebuje): v `CanvasLayerTransform`, `CellsSpec`, `RingSpec`, `LabelSpec` a ďalších držať polohy ako `Vec2D` a v `roundPx` / `shift()` kontrolovať rozsah int32 (chyba s menom vrstvy namiesto pretečenia), napr. `if (std::abs(v) > 1 << 30) layerFail(...)`; alebo dokumentovať v `canvaslayers.md`, že polohy musia byť blízko nuly (kotva v skripte).


### P2 (mená, udalosti, konvoje), 2027-01-01

Stav: strana modu hotová, v hre neoverené. Nový čistý modul `mod/scripts/sb2_map_marks.lua`, testy `sb2_map_marks_test.lua`.

- **Mená**: popisok frakcie na každej súvislej oblasti územia (bunka oblasti najbližšie k ťažisku, od `region_label_min_cells`), meno stanice pod hviezdou (`celestial.planetName`, bez farebných kódov, `name_max_chars`, cache iba úspech, opakovanie `name_retry_seconds` × `name_retry_max`). Pohľad na hviezdokopu má iba jednu mierku, preto „iba pri priblížení“ = mierka ≥ `name_min_scale` a žiadne prekrytie: poradie vojna a blokáda > frakcie > stanice, čo sa nezmestí, je iba v tooltipe.
- **Udalosti** (prepínač Konflikty): kruh blokády, 2 px frontová línia (aj okraj sporného územia bojujúcej dvojice), červený krížik pri cieli strateného konvoja.
- **Konvoje** (prepínač Obchod, predvolene vypnutý): vrstva `sb2_routes` cez `drawLayer` nad hviezdami, jedna trasa na dvojicu systémov, farba podľa najrizikovejšieho konvoja (`risk_medium_pct` 8, `risk_high_pct` 15), stratená šedá bodkovaná, bodka v polohe `(deň + 0.5 − a) / (r − a)`. Hover na hviezde aj na trase (`route_hover_units`) ukáže kto, čo, kedy a prečo je to riskantné.
- **Bez F14**: trasy `drawLine`, bodky, kruhy ako štvorcové rámiky, mená `drawText`; šachovnica sa nekreslí (jeden riadok v logu).
- Prepínač Ceny ostáva skrytý (`phase` 3 v configu), `s/.x`, `ps/`, výber komodity a odznaky ostávajú otvorené.
- **Chýbajúce dáta**: konvoje a prepady iba so zrkadlom F4 (cesta host/universe ich nenesie); nájazdy `docs/raids.md` neexistujú, „prepad“ = stratený konvoj; miesto prepadu na trase nie je známe; zrkadlo nenesie zlomok dňa ani `display_name` stanice; územia firiem hráčov a gangov mapa nekreslí.
- Trasy sú krátke (`max_route_distance` 4 jednotky = 12 px), preto `route_trim_px` 3.
- Čiary trás sa orezávajú na okno okolo kamery (inak by ďaleký cieľ prekročil raster F14 4096²); vo fallbacku na canvas.
- **Náhľad na test**: `/run player.setProperty("sb2_map_preview", true)` a znovu otvoriť konzolu. Overlay sa nepýta hosta a nad 4 skutočnými hviezdami okolo kamery ukáže vymyslenú vojnu, blokádu, sporný systém, 4 konvoje a prepad; nič sa neukladá, log hlási `PREVIEW data`. Vypnutie: to isté s `nil`.
- Meranie (testy, Lua 5.1 mimo hry): `build` so 60 stanicami, 64 konvojmi, vojnou a menami 11–18 ms; beží iba pri zmene dát, prepnutí vrstvy a opustení okna.
