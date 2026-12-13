# Terminal sb2_market: záložky Konvoje a Denník

Rozšírenie terminálu `mod/objects/sb2_market/` o tab row **Trh / Frakce / Konvoje / Deník** (vizuálna predloha: `prototypes/visual-mockup/` scény `13_convoys`, `12_event_log`). Trh a Frakce sa správajú ako doteraz; tlačidlo Frakcie/Trh je nahradené tab rowom, Refresh a Jazyk sú v riadku záložiek (viditeľné vo všetkých pohľadoch). Pane má 488 x 324 (bg o 24 px vyšší, `prototypes/sprites/draw_ui.py`).

## Záložka Konvoje

- Dáta: nová správa `sb2.host.mirrorKeys { prefixes = {"c/"} }` na player hosta (`sb2_economy_host`) vráti vybrané kľúče F4 zrkadla (rovnaké brány konzistencie ako `sb2.host.mirror`). Kľúče `c/<id>` = `{ s, d, f, c, a, r, m, b }` (`trade-flow-v01.md` 2.8). Bez zrkadla (vanilla/S-B) záložka ukáže „Konvoje nie sú dostupné".
- `sb2_convoy_view.build`: konvoje, ktorých zdroj alebo cieľ je táto stanica (id stanice z breakdownu); stav: `r <= deň` = doručený, `b ~= nil` = zdržaný (blokáda), inak na ceste. Poradie: aktívne podľa príchodu, potom doručené (najnovšie prvé). Náklad = kategória (zrkadlo `items` nenesie).
- Riadok Vyváží/Dováží: odvodený z viditeľných konvojov (+ explicitné `exports` z `sb2_station_info`). Exporty pridelené hostom (`exports_source = "assigned"`) sa do panela zatiaľ nedostanú, lebo `statusReply` ani zrkadlo `s/` ich nenesú; ak sa pridajú, stačí ich podať ako `explicit_exports`.
- „Dopad na ceny zde": z `top_reasons` breakdownu s `reason.key` `econ_convoy.*` (`sb2_convoy_view.impactLines`). Ukáže sa iba to, čo je v top dôvodoch položky.
- Obnovenie: otvorenie záložky a Refresh (breakdown + zrkadlo), nikdy v `update()`.

## Záložka Denník

Rozhranie (pevné, implementuje ho `sb2_event_log` / `sb2_universe_host`): `universe.sendServerUniverseMessage("sb2.universe.eventLog", { since, before, limit<=100, prefix })` -> `{ ok, disabled, total, records = { {n,d,t,s,p,c} } }` najnovšie prvé, alebo `{ ok=false, error=<i18n kľúč> }`.

- Prvá strana `{ limit = logPageSize }` (30), „Starší" = `{ before = najstaršie n, limit }`, chýbajúca príčina = `{ since = n, before = n + 1, limit = 1 }` (predpoklad: `since` inklusívne, `before` exkluzívne, oboje ako `n`; ak je sémantika iná, zmena je v `sb2_eventlog_view.olderArgs/singleArgs`). Filtre sa robia na klientovi podľa typu (`market.`/`station.` = trh, `faction.` = frakce, `bounty.`), `convoy.`/`trade.` sú skryté jedným prepínačom (rozhodnutie 5).
- Text záznamu = i18n kľúč `event.<t>` s `p` v poradí (pole ako je, mapa podľa zoradených kľúčov); chýbajúci kľúč alebo nesúhlasný formát = surový typ, nikdy chyba.
- Pruh závažnosti: 1 sivá, 2 zlatá, 3 červená (`sb2_stripe_N.png`).
- Reťaz príčin: strom podľa `c` (hĺbka <= 4, <= 8 uzlov, bez cyklov); chýbajúce príčiny sa dotiahnu po jednej (max 6 na výber), nedostupné sa ukážu ako „starší záznam #n nie je dostupný".
- „Skryť denník": per hráč, `player` property `sb2_eventlog_hidden` (rozhodnutie 6); pri skrytí sa neposiela žiadny request.
- Nenainštalovaný denník (správa nie je obsluhovaná, bez `universe` API, vanilla S-B) = stav „Denník nie je dostupný"; `disabled = true` = „Denník je po chybe vypnutý".
- Mirror `l/<n>` / `lm` panel zatiaľ nečíta (rýchla cesta pre prvú stranu je možné rozšírenie cez `sb2.host.mirrorKeys` s prefixmi `l/`, `lm`).

## Test plan (fork build)

1. Terminál: tab row je vidieť, Trh a Frakce fungujú ako predtým, Refresh/Jazyk v riadku záložiek, Seed demo (admin) iba v Trh/Frakce.
2. Konvoje po pár ekonomických dňoch: riadky konvojov, stav, deň príchodu, „Dopad na ceny zde" s textom „Konvoj dorazil ze stanice X".
3. Denník bez nainštalovaného logu: „Deník není dostupný", ostatné záložky nie sú ovplyvnené.
4. Denník s logom: zoznam, pruhy, filtre, prepínač konvojov, výber riadku = reťaz príčin, Starší, Skrýť denník (prežije reštart, ostatným hráčom nemení nič).
5. Prepnutie jazyka v každej záložke (en/sk/cs).
