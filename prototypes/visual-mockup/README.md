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
