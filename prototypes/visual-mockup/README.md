# Visual mockup – in-game obrazovky (pixel-art)

Šesť „screenshotov“ toho, ako bude mod vyzerať v hre. Kreslené v natívnom rozlíšení Starbound UI
(640×360 interface px pri interface scale 3 na 1080p) a zväčšené 3× bez vyhladzovania, takže
1 interface px = 3 px na obrazovke, font bez antialiasingu, 8×8 dlaždice, postavy ~34 px.

| Súbor | Obrazovka | Stav |
|---|---|---|
| `01_merchant.png` | obchodník na stanici s DPS cenou, % vs včera a tooltipom dôvodov | závisí na Q3 (tooltip iba ak Q3c prejde) |
| `02_market_terminal.png` | terminál SB2 Market, layout 1:1 podľa `sb2_market_pane.config` | implementované, čaká na in-game test |
| `03_faction_panel.png` | záložka Frakcia: vplyv, stav, motivácia, plánovaná akcia, náhľad ďalšieho pravidla | design hotový (influence doc 2.5), kód čaká na Q1/Q2 |
| `04_sector_map.png` | mapa sektora: sféry, konvoje, blokáda, almanach, intel beacony | koncept v0.5 (22, 15, 01) |
| `05_shipyard.png` | lodenica: trup, sloty zbraň/štít/systém, opotrebenie, servis v DPS cenách | koncept v1.0 (combat, 21) |
| `06_inventory_items.png` | vlastné SB2 itemy v inventári s tooltipom lodného modulu | koncept v0.5 / v1.0 |

`*_native.png` sú verzie 640×360 pred zväčšením. Generátor: `python3 prototypes/visual-mockup/render_mockup.py`
(potrebuje Pillow). Font Pixelify Sans (OFL) je najbližšia voľná náhrada vanilla fontu; v hre sa použije
vanilla font, takže texty v mockupe sú bez diakritiky rovnako ako v pane configu.

Poznámka z mockupu pre implementáciu: vanilla font je proporcionálny, takže `rowFormat` s `%-14s`
v `sb2_market_pane.config` stĺpce nezarovná. Terminál treba prepnúť na samostatné labely per stĺpec
v `listTemplate` (obrazovka 02 už kreslí stĺpce na pevných x pozíciách).

## Mockupy v0.5+ (2026-12-13)

| Súbor | Obrazovka | Návrh |
|---|---|---|
| `07_event_log.png` | terminál, záložka Deník: udalosti, reťaz príčin, filtre, skrytie | `docs/event-log.md` |
| `08_bounty_board.png` | nástenka odmien s frakčnou zákazkou Kapitán blokády | `docs/bounty-integration.md` |
| `09_raid_warning.png` | varovanie a obrana kolónie pred nájazdom (iba nápad, v2.0+) | 08 NPC Base Raids, bez návrhu |
| `10_convoys.png` | terminál, záložka Konvoje: trasy, stav, dopad na ceny | `docs/trade-flow-v01.md` 2.8 |

## Mockupy z reálnych assetov (render_real.py)

`render_real.py` skladá obrazovky 11–14 (nástenka odmien s frakčnou zákazkou, Deník, Konvoje, varovanie
pred nájazdom) z rozbalených vanilla assetov: GUI nástenky, popup, rádiová správa, action bar, party bar,
tlačidlá a scroll bary, loď humanT4 s objektmi, parallax, materiály, sprity postáv a itemov, plus art
terminálu `mod/objects/sb2_market/`. Text je vanilla font `hobo.ttf` (24 px na 1080p = veľkosť 8 × interface
scale 3). Okrem štyroch obrazoviek vznikne aj prezentačný `sb2_mockup_sheet.png` s legendou ku callout číslam.

```
python3 prototypes/visual-mockup/render_real.py [cesta/k/rozbaleným/vanilla/assetom]
```

Default cesta je `C:/Users/rasti/sb_vanilla_unpacked` (rozbalenie `python3 tools/local_dev.py unpack-vanilla`). Výstupy idú do
`out_real/` (1920×1080, `*_native.png` 640×360 a sheet). Obsahujú originálny art hry, preto sú v `.gitignore`
a necommitujú sa. `*_native.png` kreslí text fontom v 8 px (interface scale 1), kde je hobo stiesnený
(háčky na veľkých písmenách), referencia je verzia 1920×1080.

Druhý sheet `sb2_mockup_sheet_2.png` („bossovia a nájazdy“, `docs/bosses.md`, `docs/raids.md`) pridáva obrazovky
21–24 (privolanie bossa, súboj s Kosteným drakom, zákazka veliteľa vojny, živý nájazd na kolóniu), diagram
životného cyklu nájazdu a inventár bossov. Summon rekvizitu berie z rozbalenej FU (voliteľný druhý argument,
default `C:/Users/rasti/fu_unpacked`).

Tretí sheet `sb2_mockup_sheet_3.png` („siete gangov“, `docs/gang-networks.md`) má obrazovky 31–33 (spis gangu
a mapa území v záložke Gangy, odhalený šéf na nástenke) a infografiku 34 o slabnutí gangu.

Štvrtý sheet `sb2_mockup_sheet_4.png` („bossovia v denníku“, `docs/bosses.md`, `docs/event-log.md`, fork F11/F12) má
obrazovky 41–43 (porážky bossov v záložke Deník podľa `sb2_market_pane.config`, veliteľ Major Kruul s boss barom pre
NPC, návrh Prehľadu bossov) a infografiku 44 o toku od hooku `entityDeath` po Deník. Portréty bossov sú vanilla akčné
figúrky, FU bossovia z ich spritov.

Piaty sheet `sb2_mockup_sheet_5.png` („vrstvy mapy galaxie“, `docs/galaxy-map.md`, feature 28, fork F14) skladá generátor
`render_galaxy_map.py` (rovnaké argumenty ako `render_real.py`, voliteľný tretí argument = kópia sheetu): navigačná
konzola 404x393 (vanilla header + FU body) s vrstvami Frakce, Konflikty, Obchod a Ceny, detail tooltipu a prepínačov
(6x) a porovnanie s vanilla výrezom. Všetko v natívnych interface px, zväčšené 3x nearest neighbour.
