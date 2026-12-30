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

### Přehled bossů (přepínač v řádku filtrů Deníku)

Tlačítko „bossové“ (vpravo v řádku filtrů) přepne Deník na jeden řádek na bosse; filtry, seznam záznamů a panel příčin se skryjí, objeví se `bossArea` + tlačítko řazení. Mockup: sheet 4, panel 3.

- Data: **jen** záznamy `boss.defeated` z `sb2.universe.eventLog` s `prefix = "boss."` (stránky po 100, nejnovější první, další stránka = `before` = nejstarší `n`; `sb2_boss_overview_view.pageArgs/addPage`, max 10 stránek = 1000 záznamů na otevření) + registr `sb2_boss_registry.config` (jeden boss = jedno `id`, i když má víc typů, např. `ancientguardian`). Nic se neukládá; sestavuje se líně při přepnutí / Refreshi, nikdy v `update()`.
- Řádek: ikona, jméno (`boss.name.<id>`), původ barevně (`boss.src.<src>`: summon cyan, mission orange, quest yellow, fu green, other gray, commander red; původ z posledního zabití, jinak z registru), počet zabití (`3x`), „první: den N, hráči | poslední: den M, hráči“ (hráči z `sub` `pl:<jméno>`). Nikdy neporažený boss z registru = silueta „? ? ?“ s „zatím neporažen“ (jméno skryté), vždy na konci.
- Patka (`formulaLabel`): „Poraženo X z Y bossů | zabití: N | nejlepší zabiják: Jan (5)“. Y = počet bossů v registru, X jen z registru (boss, který už v registru není, se zobrazí, ale nepočítá se do X z Y). Zabiják = hráč, který byl v `sub` nejvíc záznamů (shoda = abecedně).
- Řazení (tlačítko cyklí): počet -> název -> poslední zabití. Bez nového requestu.
- Ikony: volitelné pole `icon` v položce registru (cesta k `.png`, validované, aditivní; zatím nevyplněné, protože cesty k vanilla/FU assetům nejsou ověřené), jinak `sb2_boss_icon.png`; neporažení `sb2_boss_unknown.png` (generuje `prototypes/sprites/draw_ui.py`). Stav přepínače se ukazuje závorkami v titulku (jako filtry), nové stavy tlačítek nejsou potřeba.
- Skrytý / nedostupný / vypnutý deník, chyba odpovědi: stejné poznámky jako Deník (`eventlog.hiddenNote`, `unavailable`, `disabled`, `badReply`); chybný registr = `bossov.registryError` + řádek v logu.
- **Zkrácení deníku:** záznam `boss.defeated` má závažnost 2, takže ho kompakce hot ringu (`hot_segments`) po čase zahodí (zůstávají jen s=3 a jejich příčiny). Server proto v odpovědi `sb2.universe.eventLog` vrací nové pole `compacted` (aditivní; `true`, když deník kdy něco zkompaktoval nebo zahodil). Přehled pak ukáže počty jako `>=N`, patku s poznámkou a první/poslední zabití jsou „nejstarší/nejnovější viděné“. Stejně se označí sběr, který narazil na strop 10 stránek. Limit: `compacted` je hrubý příznak pro celý deník (nezná, zda zahozené záznamy byly bossové), takže po první kompakci jsou počty vždy `>=`; přesná historie bossů by potřebovala povýšení `boss.defeated` na s=3 nebo vlastní trvalý čítač (mimo rozsah, nic nového se neukládá).
- Test: `mod/tests/sb2_boss_overview_test.lua` (čistá logika), `sb2_terminal_tabs_test.lua` (pane stuby), `sb2_event_log_test.lua` (`compacted`).

## Test plan (fork build)

1. Terminál: tab row je vidieť, Trh a Frakce fungujú ako predtým, Refresh/Jazyk v riadku záložiek, Seed demo (admin) iba v Trh/Frakce.
2. Konvoje po pár ekonomických dňoch: riadky konvojov, stav, deň príchodu, „Dopad na ceny zde" s textom „Konvoj dorazil ze stanice X".
3. Denník bez nainštalovaného logu: „Deník není dostupný", ostatné záložky nie sú ovplyvnené.
4. Denník s logom: zoznam, pruhy, filtre, prepínač konvojov, výber riadku = reťaz príčin, Starší, Skrýť denník (prežije reštart, ostatným hráčom nemení nič).
5. Prepnutie jazyka v každej záložke (en/sk/cs).
6. Přehled bossů: v Deníku tlačítko „bossové“; bez zabitého bosse jen siluety „? ? ?“; po zabití bosse (`/spawnmonster apeboss`, summon Dreadwing) řádek s počtem, dnem a jménem hráče, patka X z Y; tlačítko řazení cyklí počet/název/poslední; Refresh načte znovu; po „Skrýt deník“ poznámka; zpět přepínačem se vrátí seznam záznamů.

## Trh, Frakce, Konvoje, Deník: čitateľnosť (2026-12-30)

Čistý UI polish, bez nových mechaník. Náhľad: `prototypes/pane_preview/sb2_market_scenarios.json` (scény `01_market`, `01b_market_breakdown`, `03_factions`, `05_convoys`, `06_log`).

- **Trh, predvolené stĺpce:** Predmet | Základ | Cena (biela) | Zmena (cena proti základu) | Za deň (proti včerajšku) | Hlavný dôvod (orezaný, celý v detaile). Farby všade rovnaké (`sb2.colors`): červená = cena hore / horšie pre hráča, zelená = cena dole / lepšie, sivá = bez zmeny.
- **Rozpis (prepínač v riadku filtrov, stav len pre otvorený panel):** Základ | Miestny × | Región | Galaxia × | Tlak | Cena | Za deň; v poznámke lokalizovaný vzorec a jednoriadková legenda násobiteľov. Stĺpce sú dáta v pane configu (`marketColumns`, `breakdownColumns`), nepoužité hlavičky a bunky majú prázdny text.
- **Detail riadku:** hlavička (názov, cena, základ, zmena) + jeden riadok na dôvod, percento v pravo zarovnanom stĺpci; hráčsky tlak je zlúčený do dôvodov s menom hráča (`sb2_market_view.detailReasons`), viac než 4 riadky = 3 + „+N ďalších“.
- **Patka Trhu:** iba posledný prepočet a počet položiek (stanica a deň sú v titulku).
- **Frakcie:** list v Starbounde má pevnú výšku riadku (`memberSize`), preto hlavičky sekcií nie sú riadky: sekcia je farebný štítok vľavo (`sb2_faction_panel.toRows`), počty sú v patke; dlhý text sa oreže, celý je v detaile (text a dôvod na dvoch riadkoch); poznámka vysvetľuje kontrolu systému a dopad blokád/vojen.
- **Konvoje:** kratšia poznámka (jeden riadok), farby zo `sb2.colors`.
- **Denník:** názov záznamu využije celú šírku riadku; reťaz príčin sa zalamuje v Lua s visiacim odsadením (zalomené riadky držia odsadenie úrovne, farba na každom riadku).
- **Šírka textu:** engine nemá API na meranie textu, preto `sb2.textMetrics` (šírky glyfov hobo.ttf pri fontSize 8 + slack 1.08 ako náhľad) a `sb2_market_view.fitText/wrapText`; náhľad používa rovnakú tabuľku (`{"fit"}`, `{"wrap"}` v scénach, test parity Lua/Python v `tools/test_render_pane_preview.py`).
- **Čísla:** oddeľovač tisícov `num.thousands` a percento `num.pct` podľa jazyka (cs/sk s nezlomiteľnou medzerou U+00A0, glyf v hobo.ttf existuje).

### Test plan (fork build)

1. Trh: stĺpce Predmet..Hlavný dôvod, farby Zmena / Za deň, ceny s oddeľovačom tisícov (cs/sk medzera, en čiarka).
2. Rozpis: prepnúť tam a späť; hlavičky a bunky sa vymenia, poznámka ukáže vzorec + legendu na dvoch riadkoch, nič nepretečie do detailu.
3. Výber riadku: detail s až 4 dôvodmi, hráčsky tlak raz (s menom), percentá zarovnané.
4. Frakcie: štítky SYSTÉMY / BLOKÁDY / VÁLKY, dvojriadkové riadky nie sú orezané, výber ukáže celý text na dvoch riadkoch.
5. Denník: dlhý názov sa oreže až na konci riadku; reťaz príčin zalomená s odsadením, žiadny riadok nie je zalomený enginom bez odsadenia.
6. Overiť v hre: nezlomiteľná medzera sa vykreslí ako medzera (nie štvorček), `\n` v labeli zalomí riadok.
