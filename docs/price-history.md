# Price History Ticker (feature 04): graf histórie ceny v termináli

> Stav: design v1 (2026-12-31), implementované v tej istej vetve. Čaká na in-game test.

V termináli `sb2_market`, záložka Trh, prepínač **Graf** ukáže pre vybraný riadok cenu za posledných
20 ekonomických dní so značkami udalostí na časovej osi. Cieľ: hráč vidí, nielen koľko vec stojí,
ale odkedy a prečo (transparent depth).

## 1. Kde sa história ukladá

V market state stanice (world property na svete stanice), lebo patrí tej istej cene a nesmie závisieť
od Event Logu (ten na vanilla engine nie je).

```
state.history = {
  days       = { 141, 142, 143 },                 -- najviac 20, vzostupne
  prices     = { liquidwater = { 5, 6, 6 } },     -- denná konečná cena, zarovnaná na KONIEC days
  arrivals   = { liquidwater = { 142 } },         -- dni príchodu konvoja s touto položkou
  departures = { liquidwater = { 143 } },         -- dni odchodu konvoja
}
```

- Jeden spoločný zoznam dní, per položka iba čísla. Položka pridaná neskôr má kratší rad.
- Zápis je **upsert pre `state.day_index`**: posledná cena dňa vyhráva. Volá sa po dennom kroku
  (`dayTick`, `advanceTo`), po doručení (`stationStepWorld`), po hráčskom obchode (`applyTransaction`)
  a pri založení stavu.
- Okno je podľa **čísla dňa** (`last_day - 19 .. last_day`), nie podľa počtu záznamov. Po dlhej
  neaktivite (batch catch-up) ostane v grafe medzera, staré dni vypadnú.
- Konvoje: Event Log nemá udalosť „konvoj dorazil“ na stanicu (iba denný súhrn a zdržania) a pridať ju
  by zahltilo denný strop 64 záznamov. Preto si dni príchodov a odchodov pamätá stanica.

### Rozpočet veľkosti

Stanica má dnes 124 sledovaných položiek (`item_overrides`). História pridá pri plnom okne rádovo
15 KB JSON (meno položky + 20 čísel), teda zhruba štvrtinu k doterajšiemu stavu. Q1 nenašiel limit
world property do 5 MB. Presné číslo stráži test `sb2_price_history_test.lua` (strop 24 KB).

### Schéma a migrácia

`market_state` **v2 -> v3**. Migrácia pridá prázdnu `history` (staré savy začínajú s prázdnym grafom),
ostatné polia nemení. Zálohu pred migráciou robí `sb2_storage`. Starší build modu stav v3 odmietne
načítať (P0 hláška, nič neprepíše), ako pri každom bumpe.

## 2. Značky udalostí

Zdroje: (a) záznamy Event Logu cez existujúcu správu `sb2.universe.eventLog`, (b) konvoje z `history`.

| Značka | Zdroj | Zhoda | Priorita |
|---|---|---|---|
| blokáda začala | `faction.blockade_start` | stanica | 1 |
| hráčsky tlak | `market.player_pressure` | stanica + položka | 2 |
| nedostatok | `market.shortage(_wide)` | stanica + kategória | 3 |
| cenový šok | `market.price_shock` | stanica + položka | 4 |
| blokáda skončila | `faction.blockade_end` | stanica | 5 |
| konvoj zdržaný | `convoy.delayed` | cieľ + kategória | 6 |
| prebytok | `market.surplus(_wide)` | stanica + kategória | 7 |
| konvoj dorazil / odišiel | `history` | položka | 8 / 9 |
| koniec nedostatku / prebytku | `market.*_end(_wide)` | stanica + kategória | 10 / 11 |

- Iba dni v okne grafu. Rovnaký druh v ten istý deň sa zlúči.
- Strop 6 značiek: podľa priority, potom novšie; zvyšok sa ukáže ako „+N ďalších“.
- `_wide` záznam sa týka stanice, ak je v `p.station` alebo medzi subjektmi `st:` (najviac 4 stanice,
  takže pri veľmi širokom nedostatku môže značka na niektorej stanici chýbať).
- Denník sa číta po stranách (100 záznamov, najviac 5 strán), až keď hráč graf otvorí. Výsledok sa drží
  do zmeny dňa alebo obnovenia panelu. Ak sa okno nezmestí do 5 strán, staršie značky chýbajú.
- Bez Event Logu (vanilla engine) ostávajú konvoje a legenda to povie.
- `market.player_pressure` sa zapisuje pri dennom kroku, značka teda stojí o deň po obchode.
- Vojna a mier nie sú viazané na stanicu, preto nie sú značkou (ich dopad nesie blokáda).

## 3. UI

- Tlačidlo **Graf** v hornom riadku (vľavo od Obnoviť), iba v záložke Trh. Vedľa `Rozpis` v riadku
  filtrov už nie je miesto. Aktívny stav = žlté tlačidlo. `Rozpis` ostáva nezávislý (mení stĺpce).
- Zapnutý graf nahradí riadky dôvodov a poznámku pod detailom: hlavička vybranej položky ostáva,
  pod ňou canvas 472 x 71 px: vľavo graf, vpravo legenda.
- Graf: popisy max / min na osi, čiarkovaná základná cena, úseky červené (cena hore), zelené (dole),
  sivé (bez zmeny) ako v tabuľke; pod osou prvý a posledný deň.
- Značka: zvislá čiarka na dni s farebným štvorčekom; legenda „den 3: Blokáda Apex“ v rovnakej farbe.
- Kreslí sa iba pri zmene (výber, dáta, jazyk). Canvas si príkazy drží sám, v `update` sa nekreslí nič.
- Funguje s obyčajným canvas widgetom, vrstvy F14 netreba.

## 4. Moduly

| Modul | Úloha |
|---|---|
| `sb2_price_history` | čisté funkcie nad `state.history` (upsert, orezanie, konvoje, validácia) |
| `sb2_price_graph` | čisté: výber značiek, mierka na pixely, zoznam kresliacich príkazov |
| `sb2_price_graph_panel` | glue pre pane: canvas, čítanie denníka, viditeľnosť |

Konfigurácia (farby značiek, stropy, rozmery) je v pane configu `sb2.priceGraph`, texty v `graph.*`.

## 5. Test plan (in-game)

1. Seed demo, zapnúť Graf, vybrať titanium: čiara s bodmi pre dni 1 až 3, konvoj v legende.
2. Admin „Nový deň“ niekoľkokrát, obnoviť: graf pribúda, po 20 dňoch sa posúva.
3. Vykúpiť položku u obchodníka: dnešný bod sa zmení, po dni sa objaví značka tlaku.
4. Blokáda: značka „Blokáda <frakcia>“ sedí s dňom v Denníku.
5. Starý save (stav v2): načíta sa bez chyby, graf začne prázdny, v logu je migrácia v2 -> v3.
6. Prepnúť záložky a jazyk s otvoreným grafom: canvas nepresakuje do iných záložiek.
7. UI mierka 2x a 3x: popisy čitateľné, neprekrývajú sa.
