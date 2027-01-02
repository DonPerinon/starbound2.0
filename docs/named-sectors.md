# Pomenované sektory (`sb2_sectors`) – Design Document (nová feature, návrh čísla 35; jadro v1.0)

> **Stav:** v1 draft (2026-12-31); S0 a S1 implementované 2027-01-01, netestované v hre (sekcia Status). Nápad autora (`docs/roadmap.md`, riadok „Pomenované sektory“): vesmír rozdelený na pomenované oblasti ako „Apexské pohraničie“, každá s vlastným charakterom (frakcie, ceny, nebezpečenstvo, gangy, typický tovar), správa pri vstupe, územia na mape, mená generované z dát a stabilné pre seed vesmíru. Náhrada za „viac galaxií“, ktoré engine nepozná.

Galaxia Starboundu je pre hráča nekonečné pole hviezd bez geografie. Táto feature jej dá **mapu s menami**: každý bod vesmíru patrí do práve jedného sektora, sektor má stabilné vlastné meno („Kessel-Vor“) a meniaci sa titul, ktorý hovorí, čo sa v ňom práve deje („Apexské pohraničie“, „Sporné pásmo“, „Doména firmy Hviezdny prach“). Sektor nie je nová simulácia, je to **súhrn a rámec** nad tým, čo už mod počíta (sféry FIS, konvoje, riziko, gangy, mocnosť firmy). Vďaka nemu má mocnosť hráčov skutočné kvadranty, denník a klebety majú „kde“ a hráč pri prílete jednou vetou vie, kam vletel.

Inšpirácia: X4 (pomenované sektory s vlastníkom a správou pri vstupe), Stellaris (sektory ako jednotka správy a hraníc; vlastnosti systémov), EVE (regióny a konštelácie s bezpečnostným číslom, ktoré sa ukáže pri skoku).

Súvisiace: `docs/vision.md`, `docs/roadmap.md` (riadok „Pomenované sektory“), `docs/influence-system.md` (sféry, `sphereOwner`, `neighbour_distance`, `system_key`), `docs/galaxy-map.md` (vrstvy konzoly, F14, tooltip; P0/P1 implementované), `docs/player-power.md` (7.1–7.3 kvadranty, 13.1 mapa, 16.3 stav, 21 fázy, otázka 16), `docs/economy-system.md` (regional vrstva, `known_stations`), `docs/trade-flow-v01.md` (vzdialenosti, exporty, scheduler), `docs/convoy-escort.md` (`sb2_convoy_risk`), `docs/gang-networks.md` (územie, intel, „sektor okolo X“), `docs/raids.md` (holdingy), `docs/smuggling.md` (11.2 rádio pri vstupe do systému, „bez zákona“), `docs/station-gossip.md` (otázka 9), `docs/event-log.md` (subjekty `sub`, príčiny, kronika), `docs/coop-mirror.md` (kľúče zrkadla), `docs/engine-fork.md` (nové riadky od F54).

## Out of scope tohto dokumentu

- **Viac galaxií, nové hviezdy, zmena generovania vesmíru.** Sektory sú vrstva nad vanilla/FU celestial dátami; žiadny patch `celestial.config`, žiadne nové systémy.
- **Nová cenová vrstva.** Sektor nemá vlastný cenový modifikátor; ceny ostávajú v DPS vrstvách (lokálna, regional po systémoch, global). Rysy sektorov (S3) iba posúvajú existujúce vstupy s riadkom dôvodu.
- **Nová frakčná logika.** FIS (R1–R6) sa nemení; vlastníctvo sektora je odvodené zo sfér staníc. Prípadné „frakcie chcú sektor“ je v2.0 (goals/agendas).
- **RTS a správa sektora** (budovy, guvernéri, dane sektora). Firma ovláda sektor ako kvadrant cez `docs/player-power.md`; nič nové sa tu neriadi.
- **Hmla vojny per hráč.** Objavenie sektora je zdieľané skupinkou (ako intel gangov a mapa, `galaxy-map.md` 7.1).
- **Prepis FU** (mená systémov a planét, hrozba systémov, stanice). Vanilla mená systémov ostávajú; sektor je nadradená úroveň.

---

## 1. Ciele

| Cieľ | Princíp |
|---|---|
| Každý systém patrí do práve jedného sektora, deterministicky zo súradníc a seedu vesmíru; rovnaký výsledok na hoste aj na každom klientovi bez sieťovej správy | Performance, co-op (eventual consistency bez rozporu) |
| Sektor má **stabilné meno** z dátových tabuliek kultúr (JSON) a **dynamický titul** zo stavu galaxie s hysterézou | Data-driven, Emergent storytelling |
| Charakter sektora (frakcie, nebezpečenstvo, cenové tendencie, typický tovar, gangy) je vždy **súhrn s dôvodmi**, nikdy nové skryté číslo | Transparent depth |
| Pri vstupe do sektora jedna rádiová správa, ktorá povie to podstatné; v termináli karta sektora; na mape hranice a mená; v denníku zmeny vlastníka a titulu | čitateľnosť, „galaxia žije“ |
| Sektor je kvadrant mocnosti hráčov (`player-power.md` 7.1) bez ďalšieho modelu | jedna geografia pre všetky systémy |
| Denný krok < 0,5 ms, geometria O(1) na dotaz, stav ≤ 64 KiB | Performance < 1 ms |
| Mená, tituly, rysy a prahy v JSON so `schema_version`; extension mod pridá kultúru alebo rys patchom `add` | Modovateľnosť |

**Nie je cieľom:** realistická astrografia, ručne kreslená mapa, ani to, aby meno sektora predpovedalo, kto v ňom naozaj vládne. Meno je zemepis, titul je politika.

---

## 2. Čo už existuje a čo z toho vyplýva

### 2.1 Vanilla a FU (grep 2026-12-31 v `C:\Users\rasti\sb_vanilla_unpacked` a `C:\Users\rasti\fu_unpacked`)

| Čo | Kde | Záver |
|---|---|---|
| Galaxia: `chunkSize` 50, `xyCoordRange` ±1e9, `zCoordRange` ±1e8, `systemProbability` 0,003 na jednotku² | `celestial.config:5–11`; FU patch `celestial.config.patch` tieto kľúče nemení | hustota ≈ 1 systém na 333 jednotiek²; priemerná vzdialenosť k najbližšiemu systému ≈ 0,5/√0,003 ≈ **9 jednotiek**. Mapa konzoly je 2D (x, y); `z` je iba rozlišovač systému, do geometrie sektorov nevstupuje |
| Súhvezdia (čiary medzi hviezdami, `constellationProbability` …) | `celestial.config:19–25` | iba vizuál konzoly; nepoužijeme ako hranice (nie sú dostupné na hoste a nepokrývajú priestor) |
| Mená systémov: `systemNames` (~590 mien), `systemSuffixNames` („Majoris“, „Prime“, „Cluster“, „Basin“ …) | `celestial/names.config` | vanilla mená systémov ostávajú. Sufixy sú vhodné aj pre sektory (latinské, netreba prekladať); tabuľky kultúr ich môžu referencovať |
| Mená NPC podľa rasy: `nameGen` v `species/*.species` (`/species/apexmalenamegen.config` …) | `species/apex.species:10` atď. | sú to osobné mená, nie miestne; nepoužijeme ich priamo (tvarovo nesedia a závisia od verzie FU). Vlastné tabuľky kultúr v JSON (sekcia 5) |
| Žiadna vanilla ani FU geografia (regióny, ríše, hranice) | – | nič neduplikujeme |

### 2.2 Náš mod

| Súčasť | Čo dáva sektorom | Stav |
|---|---|---|
| `sb2_station.systemKey(world_coords)` → `"system_<x>_<y>_<z>"` (formát `%d`) | kľúč systému; z neho `x`, `y` pre geometriu | kód |
| `universe.world_seed` (uuid zo `sb.makeUuid()` pri vzniku vesmíru, `sb2_trade_flow.newUniverse`) | zdroj seedu sektorov | kód |
| `sb2_prng.hash` (stabilné `%.17g` pre čísla, Lua 5.1/5.3/5.4), `sb2_prng.new` | deterministická geometria a mená | kód |
| FIS: `influence[station][faction]`, `sphereOwner`, `at_war_with`, blokády `regional_key = system_key` | podiely frakcií v sektore, vojny, blokády | kód |
| `known_stations[*]`: `world_coords`, `system_key`, `exports`, `category_snapshot`, `snapshot_day`, rasa | stanice sektora, typický tovar, cenové tendencie | kód |
| `sb2_convoy_risk.compute(cfg, inputs)` → `{ p, src }` (zdroje gang/vojna/blokáda) | úroveň nebezpečenstva sektora s rovnakými dôvodmi ako konvoje a rozkazy flotily | kód (fáza A) |
| Mapa: `sb2_map_layers.build`, `sb2_map_tooltip`, `sb2_map.config` (vrstvy), F14 `canvas:setLayer` | nová vrstva Sektory, riadok v tooltipe | P0 + P1 kód |
| Zrkadlo F4 (`sb2_mirror`, meta `m`, kľúče `s/`, `i/`, `f/`, `e/`, `c/`) | seed geometrie a súhrn sektorov klientom | kód |
| Denník (`sb2_event_log`, `sb2_event_emit`, `sub` = `st:`/`fac:`/`sys:`/`pl:`) | udalosti sektora, subjekt `sec:<id>`, kronika | kód |
| Mocnosť (`sb2_power_territory`: `power(cfg, tiers, quadrants, …)`, `tier(…, quadrants, …)`) | počet kvadrantov už vstupuje do moci a úrovní; chýba iba `sectorOf` | P0 kód |
| Colnica (`sb2_customs_client`: `current_system()`, rádio pri vstupe do systému) | vzor detekcie zmeny systému na klientovi a rádia | kód |

### 2.3 Zistenie: jednotky vzdialenosti v configoch

`neighbour_distance` = 2 (`sb2_factions.config`) a `max_route_distance` = 4 (`sb2_trade_flow.config`) sú Čebyšev v **surových celestial jednotkách** (`sb2_faction_rules._dist`, `trade-flow-v01.md` 2). Pri priemernom rozostupe systémov ~9 jednotiek (2.1) to v skutočnej galaxii spája takmer výlučne stanice **v tom istom systéme**: susedstvo R4, trasy konvojov aj územia gangov budú v hre zriedkavé. `galaxy-map.md` 9 a `influence-system.md` 6.2 to uvádzajú ako „kalibrovať“. Sektory dávajú prirodzenú jednotku („rovnaký alebo susedný sektor“); fáza S0 to zmeria na reálnych registrovaných staniciach (`/sb2 sectors stats`, sekcia 9.6) a S3 ponúkne voliteľný režim susedstva podľa sektorov (8.1, otázka 11). Tento doc existujúce configy nemení. (2027-01-02: mierka bola zväčšená x10 pre živú galaxiu, `neighbour_distance` 20, `max_route_distance` 40, `distance_per_day` 10; `/sb2 sectors stats` ju má overiť na reálnych staniciach.)

**Dôsledok:** sektory sú čistá funkcia `(seed, x, y) → sector_id` plus malý denný súhrn nad existujúcim stavom. Netreba engine, netreba `celestial` na hoste, netreba nový zdroj pravdy okrem titulov, vlastníkov a objavení.

---

## 3. Hráčska slučka a čo hráč vidí

```
skok do systému ──► klient: sectorOf(x, y) ──► iný sektor? ──► rádio „Kessel-Vor · Apexské pohraničie …“
                                                   │                     (prvý v skupinke: „Nový sektor“)
                                                   ▼
                                     host: objavenie, denník sector.discovered
denný krok ──► súhrn staníc sektora ──► vlastník, titul, nebezpečenstvo, tendencie ──► zmena? ──► denník, mapa, rádio pri ďalšom vstupe
     ▲                                                     │
     └──── obchod, zmluvy, vojny, blokády, gangy, firma ◄──┘  (hráč sa rozhoduje podľa karty sektora)
```

Typický večer skupinky:

1. Beta skočí do nového systému. Rádio (navigačný počítač): **„Sektor Kessel-Vor · Apexské pohraničie.“** Druhý riadok: „Apex 62 % · Floran 21 % · nebezpečenstvo 3/5 (Steel Snakes, vojna Apex–Floran).“ Tretí: „Lacné: ruda · drahé: lieky · typický tovar: ruda, palivo.“
2. Na mape (vrstva Sektory) vidí tenké hranice a mená; Kessel-Vor susedí s floranskou „Zelenou hlbinou“ a sporným „Pásmom Tzol-Ka“.
3. Gamma v termináli stanice otvorí záložku **Sektor**: podiely, tri stanice, riziko s riadkami dôvodov, tendencie s dôvodmi, história („d.150 Apex prevzal sektor od Floranov“).
4. Firma vlastní dve stanice v Kessel-Vor; po ďalšom prevzatí má 64 % tier-váženého podielu → **firma ovláda sektor** (kvadrant). Denník: `sector.owner_changed`, titul sa o 2 dni zmení na „Doména firmy Hviezdny prach“. Apex dostane krivdu za rozpínavosť a slabé frakcie v sektore musia firmu rešpektovať (`player-power.md` 8.5).
5. O týždeň: vojna Apex–Floran sa preliala, titul susedného sektora sa zmenil na „Floranský front“. Klebety na stanici: „V Zelenej hlbine sa bojuje.“

---

## 4. Geometria: ako sa sektory odvodia zo súradníc

### 4.1 Voľba (otázka 1)

| Možnosť | Za | Proti |
|---|---|---|
| A. Pravidelná mriežka (náhradník z `player-power.md` 7.1) | triviálne | štvorce pôsobia umelo; mená „12–7“ |
| B. Zhluky známych systémov (clustering staníc) | sleduje skutočné stanice | nie je stabilné (závisí od poradia objavovania), host nepozná nenavštívené systémy (`celestial` na hoste nie je spoľahlivý) |
| C. Celá galaxia zo `celestial.scanSystems` | presné systémy | iba klient, drahé, nekonečná galaxia |
| **D. Voronoi nad jitterovanou mriežkou „stredov“ (Worley)** | čistá funkcia `(seed, x, y)`, pokrýva nekonečný priestor, nepravidelné konvexné tvary, O(9) na dotaz, rovnaká na hoste a klientoch | hranice nesledujú hustotu hviezd (prijateľné: ani v X4/EVE nesledujú) |

**Návrh: D.**

### 4.2 Algoritmus (stable API `sb2_sectors.sectorOf`)

Parametre geometrie `G = { v, seed, cell, margin }` (sekcia 11.1; uzamknuté v stave vesmíru, 4.4):

```
seed      = sb2_prng.hash(world_seed, "sectors", G.v)            -- jeden raz pri vzniku stavu sektorov
site(i,j) = ( (i + margin + (1 − 2·margin) · u1) · cell ,
              (j + margin + (1 − 2·margin) · u2) · cell )
            kde r = sb2_prng.new(sb2_prng.hash(seed, "site", i, j)); r:next() (zahodí sa); u1 = r:next(); u2 = r:next()

sectorOf(x, y):
  i0 = floor(x / cell), j0 = floor(y / cell)
  pre (i, j) v 3×3 okolí (i0−1 … i0+1, j0−1 … j0+1):
      d2 = (x − sx)² + (y − sy)²
  víťaz = najmenšie d2; remíza → menšie j, potom menšie i
  return string.format("sc_%d_%d", i, j)
```

- **Prečo stačí 3×3:** pri `margin ≥ 0,25` leží vlastný stred bodu najďalej `0,75·√2 ≈ 1,06 cell` od neho, každý stred mimo 3×3 je najbližšie `1,25 cell`. Validácia configu odmietne `margin < 0,25` (chyba s menom poľa).
- **Konvexnosť:** Voronoi bunky sú konvexné. Ak všetky štyri rohy obdĺžnika patria tomu istému sektoru, patrí mu celý obdĺžnik. Mapa to využíva (9.3).
- **Čísla:** `math.floor` + `string.format("%d")`, nikdy `tostring` (Lua 5.3 vypíše `12.0`). Súradnice do ±1e9 sú presné v double.
- **Kľúč systému:** `sectorOfKey(G, "system_x_y_z")` rozparsuje `x`, `y` (`z` ignoruje). Neplatný kľúč (`system_unknown`) → `nil` a volajúci to musí ošetriť (stanica bez súradníc nie je v žiadnom sektore, 13).

### 4.3 Veľkosť sektora (otázka 2)

| `cell` (jednotky) | systémov na sektor (≈ cell² × 0,003) | sektorov v okne konzoly (131 × 107) |
|---|---|---|
| 64 | ~12 | ~3–4 |
| **80** | **~19** | **~2–3** |
| 100 | ~30 | ~1–2 |

**Návrh: 80.** Sektor je asi „jedna obrazovka mapy“, v dosahu niekoľkých skokov, a má reálnu šancu obsahovať 2+ stanice SB2 (podmienka vlastníctva, 7.2). S0 to overí meraním (koľko registrovaných staníc padne do sektora pri bežnom hraní skupinky) a hodnotu nastaví **pred** vznikom prvého ostrého stavu.

### 4.4 Stabilita a zámok geometrie

- Geometria je určená `(world_seed, G.v, cell, margin)`. Pri vzniku stavu sektorov sa zapíše do `sb2_sector_state.geometry` a odvtedy **platí stav, nie config**. Zmena `cell` v configu sa na existujúci vesmír neaplikuje; log raz povie `sectors: config geometry differs from locked geometry, using locked`.
- Úmyselná zmena (napr. po kalibrácii S0) je admin príkaz `/sb2 sectors regen` so zálohou (`sb2_migrations`, záloha pred rizikovou migráciou): prepočíta sektory, zachová objavené mená len tam, kde sa sektor zhoduje stredom, vlastníctvo firmy prepočíta (7.5) a zapíše `sector.regen` do denníka. Bez príkazu sa nič neprepočíta.
- Klienti dostanú zamknutú geometriu v zrkadle (`m.sg`, 11.4); bez nej (vanilla klient, ešte neprijatá meta) sektory nezobrazia a rádio mlčí (nikdy nepočítajú z configu, aby neukázali iné hranice ako host).

### 4.5 Susedstvo sektorov

Dva sektory A, B sú **susedné**, ak sú ich stredy v 8-okolí mriežky a stred úsečky medzi stredmi patrí do A alebo B (`sectorOf(stred) ∈ {A, B}`). To je Gabrielov test: deterministický, lacný (≤ 8 dotazov na sektor) a takmer vždy totožný so skutočným dotykom buniek; zriedka vynechá úzky roh, čo je prijateľné (susedstvo slúži titulom a textom, nie pohybu). Cache v pamäti, neukladá sa.

---

## 5. Mená

### 5.1 Meno vs. titul (otázka 3)

| Časť | Príklad | Zdroj | Mení sa? |
|---|---|---|---|
| **Meno** | „Kessel-Vor“, „Tzol-Ka“, „Ikazu Prime“ | tabuľka kultúry, seed | nie (zamkne sa pri objavení, 5.4) |
| **Titul** | „Apexské pohraničie“, „Sporné pásmo“, „Doména firmy Hviezdny prach“ | stav sektora (6.2) | áno, s hysterézou, každá zmena v denníku |

Zobrazenie: **„Kessel-Vor · Apexské pohraničie“**. Autorov príklad „Apexské pohraničie“ je titul; meno dáva sektoru identitu, ktorá prežije vojny („Kessel-Vor bol kedysi floranský“).

### 5.2 Kultúra sektora

Každý sektor má **kultúru mien** (apexská, floranská, hylotlská, avianská, glitchská, ľudská, novakidská, `generic`). Vyberie sa z nízkofrekvenčného poľa, aby susedné sektory zdieľali kultúru a vznikli súvislé „jazykové oblasti“:

```
pre každú kultúru c:  v_c(i, j) = bilineárna interpolácia hodnôt hash(seed, "culture", c, I, J) v mriežke kroku culture_scale (4 sektory)
kultúra(i, j) = argmax_c ( weight_c × v_c(i, j) )      -- remíza: poradie v configu
```

Kultúra je **iba jazyk mena**, nie tvrdenie o vlastníkovi. Ak v „apexsky znejúcom“ Kessel-Vor vládnu Florani, titul povie „Floranské územie“; to je príbeh, nie chyba (otázka 4 rieši alternatívu „kultúra z prvej stanice“).

### 5.3 Generovanie mena

```
r     = sb2_prng.new(sb2_prng.hash(seed, "name", i, j, salt))
vzor  = vážený výber z culture.patterns       napr. "{A}{B}", "{A}{B}-{C}", "{A}{B} {SUF}"
{A}   = r-výber z culture.parts.A, {B} z parts.B, ...; {SUF} z culture.suffixes alebo zdieľaných "suffixes"
meno  = prvé písmeno veľké; zakázané podreťazce (culture.forbidden) → salt+1, najviac 8 pokusov, potom generic
```

**Kolízie v okolí:** meno `(i, j)` sa porovná s menami so `salt = 0` všetkých sektorov v okolí 5×5, ktoré sú v kanonickom poradí (j, potom i) pred ním; pri zhode sa použije `salt = 1`. Bez rekurzie, deterministické; druhá kolízia je teoreticky možná a ignoruje sa (UI rozlíši sektory aj kľúčom v tooltipe admina).

Mená sú vlastné podstatné mená bez prekladu (rovnaké v en/sk/cs), ako vanilla mená systémov. Tabuľky obsahujú iba ASCII a bežné latinské znaky, ktoré vanilla font vykreslí.

### 5.4 Zámok mena pri objavení

Keď sektor prvýkrát objaví člen skupinky (9.1) alebo sa v ňom zaregistruje stanica, host zapíše `name` do stavu. Odvtedy platí uložené meno, aj keby update modu zmenil tabuľky (`names_hash` v geometrii, 11.3). Neobjavené sektory sa pomenujú generátorom až pri objavení. Tým sú mená v denníku a kronike trvalé.

### 5.5 Tituly a gramatika (sk/cs)

Titul = podstatné meno z i18n + voliteľné prídavné meno frakcie **v správnom rode**:

| Kľúč | sk | cs | en |
|---|---|---|---|
| `sector.noun.frontier` / `.g` | pohraničie / `n` | pohraničí / `n` | Frontier |
| `sector.noun.core` / `.g` | jadro / `n` | jádro / `n` | Core |
| `sector.noun.front` / `.g` | front / `m` | fronta / `f` | War Front |
| `sector.noun.space` / `.g` | priestor / `m` | prostor / `m` | Space |
| `faction.apex.adj.m` / `.f` / `.n` | Apexský / Apexská / Apexské | Apexský / Apexská / Apexské | Apex |
| `sector.title.adj_noun` | `{adj} {noun}` | `{adj} {noun}` | `{adj} {noun}` |

Rod je per jazyk (`.g` kľúč v každom balíku), takže „front“ je v sk mužský a „fronta“ v cs ženský. Rovnaké kľúče vo všetkých troch balíkoch kontroluje existujúci i18n test; angličtina má rovnaký text pre všetky rody. Extension frakcia musí dodať `faction.<id>.adj.m|f|n`, inak validácia configu titulov zlyhá s menom frakcie (fallback na titul bez prídavného mena by bol tichý; radšej chyba).

---

## 6. Charakter sektora

Všetko v tejto sekcii počíta host v dennom kroku (7.1) zo **známych** staníc sektora (lazy pravidlo modu: čo nikto nevidel, nie je v súhrne). Sektor bez známej stanice má iba meno, objavenie a titul „Divoký priestor“.

### 6.1 Podiely mocností

```
w_s            = tier stanice (1–6; chýba → 1)
share(F)       = Σ_{s v sektore, sphereOwnerAny(s) = F} w_s  /  Σ_{s v sektore} w_s        -- F môže byť aj "@co"
presence(F)    = Σ_s influence[s][F] × w_s  /  Σ_s w_s                                    -- pre text „Apex 62 %“
```

`share` (podiel staníc, ktorých sféru F drží) rozhoduje o vlastníctve; `presence` (priemerný vplyv) je číslo, ktoré hráč vidí v rádiu a karte, rovnaké ako v tooltipe systému (`galaxy-map.md` 1.2). Karta ukazuje obe s vysvetlivkou.

### 6.2 Vlastník a titul

**Vlastník** (rovnaké pravidlo ako kvadrant firmy, `player-power.md` 7.2, posledný odsek: „ak sektory zavedú vlastníctvo pre frakcie, použije sa rovnaké pravidlo“):

| Prechod | Podmienka | Default |
|---|---|---|
| F získa sektor | ≥ `own_min_stations` staníc so sférou F **a** `share(F) ≥ own_share`, `own_days` po sebe | 2; 0,60; 2 dni |
| F stratí sektor | `share(F) < own_share_loss` alebo < 2 stanice, `own_days` po sebe | 0,50 |
| Firma `@co` | **rozhoduje `sb2_power_territory`** (jediný zapisovateľ `sb2_power_state.quadrants`); sektorový modul vlastníctvo firmy iba číta | `player-power.md` 7.2 |

Priorita: ak firma sektor vlastní, je vlastníkom firma (NPC pravidlo sa pre ten sektor nevyhodnocuje, počítadlá sa nulujú).

**Titul** – prvé platné pravidlo z poradia v configu (`sb2_sectors.config:titles`), zmena až po `title_days` (2) dňoch rovnakého kandidáta:

| Poradie | `id` | Podmienka | sk príklad |
|---|---|---|---|
| 1 | `company` | vlastník `@co` | „Doména firmy Hviezdny prach“ |
| 2 | `front` | vlastník F je vo vojne s vlastníkom susedného sektora alebo s frakciou, ktorá má v sektore stanicu | „Apexský front“ |
| 3 | `frontier` | vlastník F a aspoň jeden susedný sektor má iného vlastníka alebo je sporný | „Apexské pohraničie“ |
| 4 | `core` | vlastník F, všetci známi susedia patria F alebo nemajú stanice | „Apexské jadro“ |
| 5 | `contested` | bez vlastníka; dve mocnosti s `presence ≥ contested_min` (0,25) a rozdielom `< contested_margin` (0,10), ako mapa | „Sporné pásmo“ |
| 6 | `lawless` | bez vlastníka a gang s územím v sektore so silou `≥ lawless_gang_strength` (0,5) | „Teritórium Steel Snakes“ (Stopa+) / „Bezprávny priestor“ (Fáma) |
| 7 | `sphere` | bez vlastníka, vedúca mocnosť má `presence ≥ sphere_threshold` (0,4) | „Apexský priestor“ |
| 8 | `wild` | ostatné (aj sektor bez staníc) | „Divoký priestor“ |

Identita gangu v titule rešpektuje intel (`gang-networks.md` 4): na úrovni Fáma je gang „neznámi piráti“.

### 6.3 Nebezpečenstvo (0–5)

Nepočíta sa nové číslo; použije sa ten istý model ako konvoje a flotila:

```
inputs = { blocked_by = frakcia s aktívnou blokádou ľubovoľnej stanice sektora (najsilnejšia),
           war   = vojny frakcií, ktoré majú v sektore alebo v susednom sektore sféru (ako `sb2_convoy_risk` pre trasu),
           gangs = gangy s ≥ 1 systémom územia v sektore (sila, raid_chance, vendetta) }
          (+ zdroj co_war, ak je firma vo vojne s vlastníkom sektora; player-power 8.4)
risk   = sb2_convoy_risk.compute(risk_cfg, inputs)      -> { p, src }
úroveň = prvý prah z danger_levels [0,02; 0,08; 0,16; 0,28; 0,45] ktorý p neprekročí  → 0 … 5
```

| Úroveň | sk | Farba na mape |
|---|---|---|
| 0 | pokojný | – |
| 1 | nízke | – |
| 2 | mierne | – |
| 3 | zvýšené | odznak „!“ |
| 4 | vysoké | odznak „!!“ |
| 5 | vojnová zóna | odznak „!!!“ červený |

Dôvody sú `risk.src` (najviac 3): „Steel Snakes 25 %, vojna Apex–Floran 12 %“. Hráč tak vidí to isté, čo by videl na karte rozkazu flotily alebo eskorty v tom sektore. Pred gangmi (27) prispievajú iba vojny a blokády.

### 6.4 Cenové tendencie

Z čerstvých snapshotov (`snapshot_day ≥ dnes − stale_days`, 5) staníc sektora:

```
tension(c) = priemer_s ( demand_s(c) / max(supply_s(c), ε) − 1 )       -- z category_snapshot, ako tooltip „nedostatok“
lacné  = 2 kategórie s najnižším tension < −tend_min (0,10)
drahé  = 2 kategórie s najvyšším tension > +tend_min
dôvod  = najčastejší dôvod z riadkov staníc pre kategóriu (export, blokáda, reťazec, konvoj), ak ho súhrn nesie
```

Text: „Lacné: ruda (export 2 staníc) · drahé: lieky (blokáda Apex)“, s dovetkom „odhad z 3 staníc, údaje d.149“. Bez čerstvých dát: „cenové údaje staré“. Je to **opis** stavu trhov, nie modifikátor.

### 6.5 Typický tovar

Top 3 kategórie podľa počtu staníc sektora, ktoré ich exportujú (`known_stations[*].exports`, M7), plus kategórie z rysov sektora (S3, 6.6). Stabilnejšie ako tendencie: hovorí, čo sa tu vyrába, nie čo je dnes lacné.

### 6.6 Rysy sektora (S3, otázka 10)

Statické vlastnosti zo seedu (0–2 na sektor, váhy v `sb2_sector_traits.config`), ktoré dávajú sektoru charakter nezávislý od politiky. Každý efekt ide **existujúcou cestou** s riadkom dôvodu:

| Rys | Efekt | Kde sa uplatní | Riadok dôvodu |
|---|---|---|---|
| `asteroid_rich` Bohaté pásy | váha exportu `ore` × 1,5 pre **novo registrované** stanice; ložiská plošín o stupeň bohatšie | `sb2_host_core` / `sb2_trade_flow.assignExports`, `player-power.md` 25 | „export rudy: bohaté pásy sektora“ |
| `nebula` Hmlovina | konvoje s trasou v sektore +1 deň; zdroj `gang` × 1,2 | `sb2_trade_flow` (travel_days), `sb2_convoy_risk` vstup | „+1 deň: hmlovina Kessel-Vor“, „piráti sa skrývajú v hmlovine“ |
| `trade_lane` Stará obchodná trasa | skóre trás so zdrojom aj cieľom v sektore +0,1 | `sb2_trade_flow` skóre | „stará obchodná trasa“ |
| `fertile` Úrodné svety | váha exportu `food` × 1,5 pre nové stanice | `assignExports` | „export jedla: úrodné svety“ |
| `ruins` Prastaré ruiny | váha anomálií orbitálnych udalostí (33) × 2 | 33 Orbital Events | – (obsah) |

Bez spätnej zmeny: exporty existujúcich staníc sa neprepočítajú (sú uložené), rys pôsobí iba na nové registrácie. Rys nikdy nemení FU ceny ani recepty.

---

## 7. Vývoj v čase

### 7.1 Denný krok

Nový krok **3c `sb2_sectors.daily`** v `sb2_economy_day.universeDay` po kroku 3b mocnosti (`player-power.md` 16.7), aby čítal nový stav FIS aj vlastníctvo kvadrantov firmy:

1. zoskupiť známe stanice podľa `sectorOfKey` (cache `station_id → sector_id` v pamäti, invalidácia pri registrácii stanice),
2. pre každý sektor so stanicou: `share`, `presence`, vlastník (6.2), nebezpečenstvo (6.3), tendencie (6.4), tovar (6.5),
3. titul s hysterézou, história, udalosti denníka (11.6), príčiny z `cause_index`,
4. zápis stavu iba pri zmene (`dirty`), delta zrkadla `sc/<id>`.

Sektory bez staníc sa v dennom kroku nepočítajú (O(1) na objavený prázdny sektor: nič).

### 7.2 Čo hýbe sektormi

| Príčina | Mechanizmus | Viditeľný následok |
|---|---|---|
| Obchod a konvoje posúvajú sféry staníc (FIS R1, `trade_presence`) | `share` a `presence` | podiely v rádiu, časom vlastník |
| Blokáda (R4) | `blocked_by`, nebezpečenstvo; po strate sféry obete možná zmena vlastníka | „nebezpečenstvo 4/5 (blokáda Apex)“, titul `front` |
| Vojna (R3/R5) | titul `front` pre vlastníka vo vojne so susedom; nebezpečenstvo | „Floranský front“, denník `sector.title_changed` s príčinou `faction.war_declared` |
| Gang rastie / je oslabený | `lawless`, nebezpečenstvo | „Teritórium Steel Snakes“ → po rozpade gangu „Divoký priestor“ |
| Firma preberá stanice (`player-power.md` 5) | `sb2_power_territory` vlastní kvadrant → vlastník `@co` | titul `company`, okraj vo farbe firmy |
| Firma stratí stanice | kvadrant stratený (`player-power.md` 7.2) → NPC pravidlo | titul sa vráti, `sector.owner_changed` |
| Nová stanica zaregistrovaná | sektor prvýkrát „žije“ | prvý titul, karta |

### 7.3 História sektora

`history` (kruh 10 záznamov): zmeny vlastníka a titulu s dňom a `n` udalosti denníka. Karta ukáže posledných 5; plná reťaz je v denníku (filter `sec:<id>`), kronika (23) z nej zloží „Kronika sektora Kessel-Vor“ bez ďalšej práce.

### 7.4 Catch-up po neaktivite

Denný krok sa pri dobiehaní N dní spustí za každý deň (lacný), ale udalosti `sector.title_changed` sa počas catch-upu zlúčia do jednej na sektor (s = 2, „počas vašej neprítomnosti: Kessel-Vor Apexské pohraničie → Floranský front“), aby denník nezaplavili medzistavy.

### 7.5 Mocnosť hráčov: kvadrant = sektor

| `player-power.md` | Ako to sektory napĺňajú |
|---|---|
| 7.1 `sectorOf(system_key) -> sector_id` a meno (i18n) | `sb2_sectors.sectorOfKey(G, key)`; meno `sb2_sectors.displayName(state, id)` (uložené meno, inak generátor) – meno nie je i18n kľúč, je to vlastné meno; titul je i18n |
| 7.1 mriežkový náhradník `q_<x>_<y>` | ostáva, kým S2 nie je zapnuté; potom jednorazové premapovanie |
| 7.2 vlastníctvo kvadrantu (2 stanice, 0,60 / 0,50, 2 dni) | rovnaké čísla pre NPC frakcie (6.2); návrh zjednotiť konfiguráciu (otázka 5) |
| 7.2 bonusy, 7.3 `P` a úrovne, 8.3 C3 (`ratio_Q`), 10.1 Hliadka „kvadrant“, 11.1 „Pripojiť sa“ z pultu v tom istom kvadrante | bez zmeny vzorcov, iba iné id kvadrantu |
| 13.1 okraj kvadrantu 2 px vo farbe firmy a štítok so znakom | kreslí vrstva Sektory (9.3); vrstva Frakce ho už nekreslí |
| 14.1 `power.quadrant_taken/lost` s `sector` | parametre `sector` = id, `name` = meno (pre trvalosť textu) |

**Premapovanie mriežka → sektory (S2):** v prvom dennom kroku so zapnutými sektormi `sb2_power_territory` prepočíta `quadrants` podľa sektorov. Namiesto série `quadrant_lost/taken` zapíše jednu udalosť `power.quadrants_remapped` (s = 2, „kvadranty premapované na pomenované sektory: 2 → 1 (Kessel-Vor)“). Podmienka kvadrantov pri úrovniach sa `remap_grace_days` (3) dni nevyhodnocuje, aby firma nespadla o úroveň len kvôli zmene geometrie. Stanice, vplyv ani lode sa nemenia. Sektor má ~100× väčšiu plochu ako bunka náhradníka (80² vs 8²), takže kvadrantov bude menej a sú cennejšie; prahy úrovní 3–5 (1/2/3 kvadranty) sú na to primerané, overí playtest (otázka 6).

---

## 8. Vzťah k ostatným systémom

### 8.1 FIS a ekonomické regióny

- **Sféry ostávajú per stanica**, regionálne eventy ostávajú per systém (`regional_key = system_key`). Sektor ich iba sčíta. FIS sa nemení.
- „Región“ v roadmape = sféra vplyvu; sektor je jej geografický súhrn.
- **Voliteľne (S3, otázka 11):** `neighbourhood_mode = "sector"` v `sb2_factions.config` a `sb2_trade_flow.config`: susedia = stanice v tom istom alebo susednom sektore (4.5). Iba ak meranie S0 potvrdí problém z 2.3. Default ostáva `"distance"`; aditívne pole, bez bumpu schémy.

### 8.2 Ceny a konvoje

Žiadna nová cenová vrstva. Rysy (S3) menia iba vstupy existujúcich mechanizmov (export pri registrácii, travel_days, skóre trás, riziko) a každý má dôvod (6.6). Záložka Konvoje ukáže pri trase „cez Kessel-Vor (hmlovina, +1 deň)“.

### 8.3 Gangy (`gang-networks.md`)

- Územie gangu ostáva zoznam systémov. Text na úrovni Fáma „sektor okolo X“ (3.3, 359) sa stane **„pôsobí v sektore Kessel-Vor“** (sektor ťažiska zhluku), čo je presnejšie a stále hmlisté.
- Gang je vstup do nebezpečenstva a titulu `lawless`; gangy hranice sektorov **nerešpektujú** (otázka 15).

### 8.4 Nájazdy (`raids.md`)

Holding hráča je v sektore svojho systému. Udalosti `raid.*` dostanú subjekt `sec:<id>`; karta nájazdu povie „Steel Snakes (teritórium Kessel-Vor)“. Nebezpečenstvo sektora nájazdy nepočíta (nepriateľstvo je per holding, nie verejný stav).

### 8.5 Pašovanie (`smuggling.md`)

- Rádio sektora a colné rádio pri vstupe do systému (`smuggling.md` 11.2) sa nekryjú: sektorové príde prvé, colné o `radio_gap_seconds` (2) neskôr, a iba ak hráč nesie kontraband.
- Karta sektora ukáže riadok „Zákon: Apex (zakázané: 3 položky)“ zo `sb2_contraband.listFor(vlastník, …)` súhrnom; titul `lawless`/`wild` zodpovedá „bez zákona“ (`smuggling.md` 4.1).

### 8.6 Ostatné

| Systém | Väzba |
|---|---|
| Klebety (`station-gossip.md`, otázka 9) | placeholder `{sector}` a vzory „V Zelenej hlbine sa bojuje“; klebety pre FU dediny mimo staníc cez sektor súradníc |
| Kronika (23) | filter a nadpis „Kronika sektora <meno>“ |
| Orbitálne udalosti (33) | váhy podľa nebezpečenstva a rysov (S3) |
| Almanach (15) | riadok „sektor: titul sa môže zmeniť (vlastník 0,52 pri prahu 0,50)“ až po S2, voliteľne |
| Terraformácia | žiadna |

---

## 9. Čo hráč vidí

### 9.1 Rádio pri vstupe

- **Detekcia (klient):** player host skript (`sb2_economy_host`) na vlastnej lodi raz za `watch_seconds` (1 s) porovná `celestial.currentSystem().location` (rovnaký `current_system()` ako `sb2_customs_client`). Pri zmene systému: `sectorOf(x, y)`. Ak sa líši od posledného sektora hráča, rozhodne `sb2_sector_watch.onEnter(...)` (čistá funkcia).
- **Kedy správa:** zmena sektora **a** (sektor hráč ešte nevidel **alebo** od posledného vstupu uplynulo `repeat_minutes` (20) **alebo** sa zmenil titul/vlastník). Pamäť per hráč: player property `sb2_sector_seen` (kruh 50: `id`, titul, vlastník, čas). Vypínač v záložke Denník (vedľa colného rádia).
- **Text** skladá klient v jazyku hráča zo zrkadla `sc/<id>` (11.4), odosielateľ `sector.sender` („Navigačný počítač“):

```
Sektor Kessel-Vor · Apexské pohraničie
Apex 62 % · Floran 21 % · nebezpečenstvo 3/5 (Steel Snakes, vojna Apex–Floran)
Lacné: ruda · drahé: lieky · tovar: ruda, palivo
```

- Prvé objavenie v skupinke: prvý riadok „Nový sektor: Kessel-Vor“ a správa hostovi `sb2.universe.sectorEnter { v, sector_id, system_key }` (idempotentná; host overí `sectorOfKey(system_key) == sector_id`, inak warn a použije vlastný výpočet). Sektor bez dát: „Sektor Kessel-Vor · neprebádaný · žiadne známe stanice.“
- Strop: najviac 1 sektorová správa za `radio_min_seconds` (30); pri rýchlom preskakovaní sa zobrazí iba posledný sektor.

### 9.2 Terminál `sb2_market`: záložka Sektor

```
KESSEL-VOR · Apexské pohraničie (od d.150)            nebezpečenstvo 3/5
Vlastník: Apex (podiel staníc 67 %, prah 60 %)        Apex 62 % · Floran 21 % · firma 9 %
STANICE  Fenrir Hub (t4) Apex · Kepler II (t3) Apex · Ares Dock (t4) Floran
RIZIKO   Steel Snakes 25 % · vojna Apex–Floran 12 %
TRH      lacné: ruda (export 2 staníc) · drahé: lieky (blokáda Apex)   odhad z 3 staníc, d.149
TOVAR    ruda, palivo · RYSY  Bohaté pásy (S3)
ZÁKON    Apex: zakázané 3 položky
SUSEDIA  Zelená hlbina (Floranské územie) · Pásmo Tzol-Ka (Sporné pásmo)
HISTÓRIA d.150 Apex prevzal sektor od Floranov ▸ · d.138 Sporné pásmo → Floranské pohraničie ▸
```

Dáta: `sc/` zo zrkadla + request `sb2.universe.sectorInfo { sector_id }` pre detail (stanice, história, susedia). Riadky histórie sú odkazy do denníka (príčiny). Bez universe hosta (S-B cesta) záložka ukáže „Sektory potrebujú hostiteľa vesmíru“.

Záložka Frakcie (`sb2_faction_panel` / `sb2_faction_view`): riadok „Sektory: Kessel-Vor, Zelená hlbina (2)“ pri frakcii. Veliteľský pult (`player-power.md` 12.2): hlavička „kvadranty 1 (Kessel-Vor)“ a cieľ Hliadky podľa mena sektora.

### 9.3 Mapa: vrstva 8 „Sektory“

| Prvok | Kreslenie | Dáta |
|---|---|---|
| Hranice sektorov | 1 px, šedá súhvezdí `(150,150,150)` na 60 % jasu; s F54 bodkovaná 2/2 | druhá bunková vrstva `cells`, index = `(i mod 3) + 3·(j mod 3) + 1` (9 indexov, susedia sa vždy líšia), výplň priehľadná, `borders` medzi rôznymi indexmi |
| Sektor vlastnený frakciou | okraj 2 px vo farbe frakcie (`map_edge`) | `sc/<id>.o` |
| Sektor firmy | okraj 2 px vo farbe firmy + štítok so znakom (`player-power.md` 13.1) | `sc/<id>.o = "@co"`, `pw` |
| Meno a titul | štítok v strede sektora (stred Voronoi bunky), 2 riadky; pri > 12 sektoroch v okne iba meno | `labels` |
| Nebezpečenstvo ≥ 3 | odznak 9×9 „!“ / „!!“ / „!!!“ pri štítku | `sc/<id>.dg` |
| Objavený, bez staníc | iba meno šedou `(88,88,88)` | `sc/` |
| Neobjavený | hranice áno, meno nie („?“ pri hoveri) | geometria |

- Tooltip systému (`sb2_map_tooltip`): prvý SB2 riadok „Kessel-Vor · Apexské pohraničie“ (aj bez zapnutej vrstvy, je to orientácia). `tooltip_max_rows` sa nemení, riadok nahrádza najmenej dôležitý.
- Tlačidlo 13×13 pod vrstvou Firma (`player-power.md` 13.2, y = 148): y = 133, ikona `sektory`. Default zapnuté (otázka 9).
- **Výpočet buniek:** pre okno mriežky (ako dnes ±2 polovice obrazu) sa sektor bunky zistí po blokoch 8×8 buniek: ak 4 rohy bloku patria jednému sektoru, celý blok je jeho (konvexnosť, 4.2), inak sa blok rozdelí. Na okno ~9 000 buniek to je rádovo 600–1 500 dotazov `sectorOf` (každý 9 hashov) namiesto 9 000. Výsledok sa cachuje podľa okna; geometria sa nemení, takže prestavba iba pri opustení okna, nie pri zmene `seq`.
- **Bez F14 (fallback):** iba hranice ako zlúčené úseky `drawRect` a štítky nie; odhad +150–250 volaní za frame, spolu pod `fallback_max_calls` (800).

### 9.4 Denník

Udalosti z 11.6 so subjektom `sec:<id>`; filter v záložke Denník „Sektor“. Typický riadok: „d.150 Kessel-Vor: Apex prevzal sektor od Floranov (67 % staníc) ← Fenrir Hub prešiel do sféry Apex (d.148)“.

### 9.5 Rádio pri zmene (nie pri vstupe)

Zmena vlastníka sektora, v ktorom je člen práve prítomný, alebo sektora firmy: rádio online členom („Kessel-Vor teraz patrí Apexu.“), strop ako 9.1. Ostatné zmeny iba denník.

### 9.6 Admin a diagnostika

`/sb2 sectors` (`sb2_commands`): sektor aktuálneho systému, kľúč, meno, kultúra, titul, podiely. `/sb2 sectors stats`: počet sektorov so stanicami, stanice na sektor (min/medián/max), vzdialenosti medzi registrovanými stanicami (medián, podiel párov pod `neighbour_distance` a `max_route_distance`) – vstup pre kalibráciu 4.3 a 2.3. `/sb2 sectors regen` (4.4).

---

## 10. Co-op

| Otázka | Pravidlo |
|---|---|
| Zdroj pravdy | universe host: zamknutá geometria, mená objavených sektorov, vlastník, titul, história |
| Geometria na klientoch | čistá funkcia zo `m.sg`; všetci klienti dostanú rovnaké hranice bez ďalšej správy |
| Objavenie | zdieľané skupinkou; prvý člen, ktorého `sectorEnter` host prijme, je `discovered_by` |
| Rádio | osobné (každý hráč pri vlastnom vstupe), texty v jeho jazyku |
| Súbeh dvoch `sectorEnter` | sekvenčne na hoste, prvý vyhráva, druhý je no-op |
| SP | rovnako, skupinka jedného hráča |
| Offline člen | po pripojení dostane full snapshot zrkadla; rádio pri prvom vstupe do sektora |
| Hosť bez modu | nevidí nič (vanilla správanie) |

Eventual consistency: titul na mape môže zaostávať o throttle zrkadla (10 s) alebo do ďalšieho denného kroku.

---

## 11. Dátový model

Všetko so `schema_version`, migrácie cez `sb2_migrations` so zálohou, chyba schémy = fail-closed (sektory vypnuté, zvyšok modu beží, mocnosť sa vráti na mriežkový náhradník s warn).

### 11.1 Config `mod/configs/sb2_sectors.config` (schema 1)

```json
{
  "schema_version": 1,
  "enabled": true,
  "geometry": { "v": 1, "cell_units": 80, "margin": 0.25, "culture_scale": 4 },
  "ownership": { "min_stations": 2, "share": 0.60, "share_loss": 0.50, "days": 2 },
  "titles": {
    "days": 2,
    "order": ["company", "front", "frontier", "core", "contested", "lawless", "sphere", "wild"],
    "defs": {
      "company":   { "key": "sector.title.company" },
      "front":     { "noun": "front",    "adj": "owner" },
      "frontier":  { "noun": "frontier", "adj": "owner" },
      "core":      { "noun": "core",     "adj": "owner" },
      "contested": { "key": "sector.title.contested" },
      "lawless":   { "key": "sector.title.lawless_gang", "key_unknown": "sector.title.lawless" },
      "sphere":    { "noun": "space",    "adj": "leader" },
      "wild":      { "key": "sector.title.wild" }
    },
    "contested_min": 0.25, "contested_margin": 0.10, "sphere_threshold": 0.40, "lawless_gang_strength": 0.5
  },
  "danger_levels": [0.02, 0.08, 0.16, 0.28, 0.45],
  "tendencies": { "stale_days": 5, "min": 0.10, "count": 2 },
  "goods_count": 3,
  "radio": { "enabled_default": true, "watch_seconds": 1, "repeat_minutes": 20, "radio_min_seconds": 30, "radio_gap_seconds": 2 },
  "power_remap_grace_days": 3,
  "limits": { "state_max_bytes": 65536, "max_sectors": 400, "history": 10, "max_sector_events_per_day": 6, "mirror_max_sectors": 60 }
}
```

Validácia: `margin ∈ [0,25; 0,45]`, `cell_units ∈ [16; 1000]`, `titles.order` je permutácia kľúčov `defs`, každé `adj` ∈ {`owner`, `leader`}, `danger_levels` rastúce v (0, 1), každá frakcia v `sb2_factions.config` má `faction.<id>.adj.m|f|n` v i18n (kontroluje test, za behu chýbajúci kľúč = chyba s menom kľúča). Chyba = sektory vypnuté.

### 11.2 Config `mod/configs/sb2_sector_names.config` (schema 1)

```json
{
  "schema_version": 1,
  "suffixes": ["Prime", "Majoris", "Minoris", "Secundus", "Ultima"],
  "cultures": {
    "apex": {
      "weight": 1.0,
      "parts": { "A": ["Kes", "Vor", "Mir", "Dra", "Tal", "Gor"], "B": ["sel", "nok", "ova", "grad", "ek"], "C": ["Vor", "Tok", "Ra"] },
      "patterns": [ [3, "{A}{B}"], [1, "{A}{B}-{C}"], [1, "{A}{B} {SUF}"] ],
      "forbidden": []
    },
    "hylotl": {
      "weight": 1.0,
      "parts": { "A": ["I", "Ha", "Ka", "Mo", "Su"], "B": ["ka", "na", "shi", "zu", "ri"], "C": ["mi", "to", "ne"] },
      "patterns": [ [3, "{A}{B}{C}"], [1, "{A}{B}{C} {SUF}"] ],
      "forbidden": []
    },
    "generic": { "weight": 0.5, "parts": { "A": ["Nor", "Cal", "Ves", "Or"], "B": ["dor", "ix", "an", "ium"] }, "patterns": [ [1, "{A}{B}"] ], "forbidden": [] }
  }
}
```

Obsah pre všetkých 7 rás frakcií + `generic` je obsahová práca S0 (≥ 20 × 15 kombinácií na kultúru, aby kolízie v okolí 5×5 boli zriedkavé). Extension mod pridá kultúru (napr. rasy z Elithian Races) patchom `add /cultures/<id>`. Kultúra nemusí zodpovedať frakcii.

### 11.3 Universe stav `sb2_sector_state` (schema 2, hlavné mod storage; v2 = jednorazová oprava po predpovedi, KI-082, viď Status)

```json
{
  "schema_version": 1,
  "geometry": { "v": 1, "seed": 1288416731, "cell_units": 80, "margin": 0.25, "culture_scale": 4, "names_hash": "a91f…", "locked_day": 3 },
  "sectors": {
    "sc_12_-7": {
      "name": "Kessel-Vor", "culture": "apex", "discovered_day": 141, "discovered_by": "Gamma",
      "owner": "apex", "owner_since": 150, "owner_cand": null, "owner_cand_days": 0,
      "title": "frontier", "title_p": { "f": "apex" }, "title_since": 150, "title_cand": null, "title_cand_days": 0,
      "share": [["apex", 0.67], ["floran", 0.33]], "presence": [["apex", 0.62], ["floran", 0.21], ["@co", 0.09]],
      "stations": 3, "danger": 3, "danger_src": [["gang", "g_03", 0.25], ["war", "floran", 0.12]],
      "tend": { "cheap": [["ore", -0.18, "export"]], "dear": [["medicine", 0.27, "blockade_apex"]], "n": 3, "d": 149 },
      "goods": ["ore", "fuel"], "upd": 151,
      "history": [ { "d": 150, "k": "owner", "from": "floran", "to": "apex", "n": 1842 } ]
    },
    "sc_13_-7": { "name": "Ikazu Prime", "culture": "hylotl", "discovered_day": 152, "discovered_by": "Beta" }
  },
  "power_remap": { "day": null },
  "migration_history": []
}
```

- Sektor sa do stavu zapíše až pri objavení alebo registrácii stanice. Prázdny objavený sektor ~90 B, sektor so stanicami ~600 B.
- Rysy (S3) sa neukladajú, sú odvodené zo seedu (pri zmene tabuľky rysov sa rys neuloží späť; rysy sú efekty, nie história – otázka 10 rieši, či ich zamknúť ako mená).
- `seed` je číslo z `sb2_prng.hash`, nie `world_seed` (ten sa klientom neposiela; zrkadlo nesie iba odvodený seed sektorov).

**Rozpočet:** 60 sektorov so stanicami × ~600 B + 340 prázdnych × ~90 B ≈ **66 KB** pri strope `max_sectors` 400; strop stavu 64 KiB orezáva najprv `history` na 5, potom `tend` a `danger_src` prázdnych sektorov (prepočítajú sa), **nikdy** mená, vlastníka, objavenie ani geometriu. Nad `max_sectors` sa nové prázdne sektory neukladajú (meno sa generuje za behu, objavenie sa nezapíše, log raz). Upstream 4 MiB: strop 32 KiB, `max_sectors` 200.

### 11.4 Zrkadlo (F4)

| Kľúč | Obsah | Veľkosť |
|---|---|---|
| `m.sg` (pole meta) | `{ v, s, c, mg, cs }` = verzia, seed sektorov, `cell_units`, `margin`, `culture_scale` | ~60 B |
| `sc/<id>` | `{ n = meno, t = titul_id, tp = parametre titulu, o = vlastník, sh = [[f, presence]] top 3, dg = nebezpečenstvo, ds = [[k, id, p]] top 3, ch = [[cat, tension, reason]], dr = [...], g = [cat] , st = počet staníc, dd = deň objavenia }` | ~180 B |

Iba sektory zo stavu, najviac `mirror_max_sectors` (60) najnovšie aktualizovaných so stanicami + všetky objavené prázdne iba s `n`, `dd` (~30 B). Spolu ≤ 12 KB vo full snapshote (limit 32 × 56 KB), delta pri zmene. Klient bez `sc/` pre sektor vygeneruje meno sám a ukáže „neprebádaný“.

### 11.5 Správy (protokol `v = 1`)

| Správa | Kto → kto | Odpoveď |
|---|---|---|
| `sb2.universe.sectorEnter { v, sector_id, system_key }` | klient (player host) → universe | `{ ok, discovered = bool, name }` / `{ ok = false, reason = disabled|bad_key }` |
| `sb2.universe.sectorInfo { sector_id }` | terminál / pult → universe | `{ ok, sector, stations = [{ id, tier, owner }], history, neighbours = [{ id, name, title, owner }], law? }` |
| `sb2.universe.sectorAdmin { v, op = "regen"|"stats" }` | admin → universe | `{ ok, … }` |

Autor operácie zo spojenia (F41), meno objaviteľa z neho.

### 11.6 Denník (`sb2_event_types.config`, blok `// sector`, subjekt `sec:<id>`)

| `t` | `s` | `p` | Príčiny `c` |
|---|---|---|---|
| `sector.discovered` | 1 | `sector`, `name`, `player` | – |
| `sector.owner_changed` | 3 | `sector`, `name`, `from`, `to`, `share` | posledná zmena sféry stanice v sektore (`cause_index` `st:<id>:sphere`), `power.station_taken`, `faction.blockade_start` |
| `sector.title_changed` | 2 | `sector`, `name`, `from`, `to`, `tp` | vojna (`war:<a>|<b>`), gang, `sector.owner_changed` |
| `sector.danger_rose` | 2 | `sector`, `name`, `level`, `src` | hlavný zdroj (gang, vojna, blokáda); iba pri prechode na ≥ 4 |
| `sector.regen` | 3 | `cell_from`, `cell_to`, `player` | – |
| `power.quadrants_remapped` | 2 | `from`, `to`, `names` | – |

Strop `max_sector_events_per_day` (6), s = 3 vždy. Nový kľúč `cause_index`: `sec:<id>:owner`, `sec:<id>:title`. Existujúce emittery (`sb2_event_emit`) pridajú `sec:<id>` do `sub` udalostí so `sys:` (max 4 subjekty platí; `sec:` má prednosť pred `pl:`).

### 11.7 i18n

`sector.sender`, `sector.radio.*` (riadky, nový sektor, neprebádaný), `sector.title.*`, `sector.noun.<id>` + `.g`, `faction.<id>.adj.m|f|n`, `sector.danger.<0–5>`, `sector.tab.*` (karta), `sector.trait.<id>` + `.desc`, `sector.error.*`, `map.layer.sectors`, `map.tooltip.sector`, `event.sector.*`, `event.power.quadrants_remapped`, `reason.sector_trait_*` – vo všetkých troch balíkoch (en, sk, cs); test kontroluje zhodu kľúčov a placeholderov.

---

## 12. Moduly (pre systems-coder)

| Modul / súbor | Kontext | Vlastní | Typ |
|---|---|---|---|
| `sb2_sectors.lua` | čistý (klient aj host) | geometria (`sectorOf`, `sectorOfKey`, `site`, `neighbours`), kultúra, generátor mien, kolízie, `displayName(state, id)`; stable API | nový |
| `sb2_sector_config.lua` | čistý | validácia `sb2_sectors.config`, `sb2_sector_names.config`, (S3) `sb2_sector_traits.config` | nový |
| `sb2_sector_state.lua` | čistý | schéma, zámok geometrie, stropy, migrácie, fail-closed | nový |
| `sb2_sector_rules.lua` | čistý | denný krok 3c: podiely, vlastník, titul, nebezpečenstvo (`sb2_convoy_risk.compute`), tendencie, tovar, história, udalosti | nový |
| `sb2_sector_view.lua` | čistý | riadky rádia, karta terminálu, štítky mapy (texty cez `sb2_i18n`) | nový |
| `sb2_sector_watch.lua` | čistý (volá klient) | rozhodnutie o rádiu pri vstupe (`onEnter(prev, now, seen, mirror, cfg)`), pamäť `sb2_sector_seen` | nový |
| `sb2_economy_day` | čistý | krok 3c po 3b | rozšírenie |
| `sb2_universe_host` | universe | správy 11.5, stav, `/sb2 sectors` | rozšírenie |
| `sb2_economy_host` | player host | detekcia zmeny systému, volanie `sb2_sector_watch`, `sectorEnter` | rozšírenie |
| `sb2_mirror` | čistý | `m.sg`, kľúče `sc/` | rozšírenie |
| `sb2_map_layers`, `sb2_map_tooltip`, `sb2_map.config`, `mod/interface/cockpit/` patch | čistý / ScriptPane | vrstva 8 Sektory, tlačidlo, riadok tooltipu, blokový výpočet buniek | rozšírenie |
| `objects/sb2_market/sb2_market_pane.lua` | ScriptPane | záložka Sektor | rozšírenie |
| `sb2_faction_view`, `sb2_faction_panel` | čistý / pane | sektory frakcie | rozšírenie |
| `sb2_power_territory`, `sb2_power_host`, `sb2_power_view` | čistý / host | `sectorOf` namiesto mriežky, premapovanie, `power.quadrants_remapped`, mená kvadrantov | rozšírenie (S2) |
| `sb2_event_emit`, `sb2_event_types.config`, `sb2_eventlog_view` | čistý | typy, subjekt `sec:`, filter | rozšírenie |
| `sb2_gossip` | čistý | placeholder `{sector}` | rozšírenie (S2) |
| `sb2_trade_flow`, `sb2_host_core` (`assignExports`), `sb2_convoy_risk` | čistý | rysy (S3) a voliteľný režim susedstva | rozšírenie (S3) |
| `sb2_faction_rules` | čistý | `neighbourhood_mode = "sector"` (S3, voliteľné) | rozšírenie (S3) |
| `sb2_commands` | klient | `/sb2 sectors …` | rozšírenie |
| `lang/{en,sk,cs}.config` | dáta | kľúče 11.7 | rozšírenie |
| `mod/tests/sb2_sectors_test.lua`, `sb2_sector_rules_test.lua`, `sb2_sector_watch_test.lua` | test | sekcia 16 | nový |

Všetky nové moduly dodržia vzor `sb2_load` + `_G[...] =` (Starbound `require("/scripts/x.lua")` aj standalone `require("x")`), Lua 5.1 striktne.

**Čo ostáva nedotknuté:** FIS R1–R6 a jeho stav, `sb2_pricing`, vrstvy DPS, regionálne eventy per systém, vanilla/FU mená systémov a planét, `celestial.config`, navigačná konzola okrem aditívneho patchu (už existuje).

---

## 13. Edge cases a zlyhania (no silent failures)

| Prípad | Správanie | Trieda |
|---|---|---|
| `sb2_sector_state` poškodený alebo neznáma schéma | fail-closed: sektory vypnuté, nič sa neprepíše, mapa a rádio mlčia, mocnosť sa vráti na mriežku s warn „power: sectors unavailable, grid fallback“; zvyšok modu beží | P1 |
| Chybný config | správa s poľom, sektory sa nespustia | P1 |
| Config `cell_units` ≠ zamknutá geometria | platí zamknutá, log raz (4.4) | – |
| Klient bez `m.sg` | sektory nezobrazí, nepočíta z configu | – |
| Stanica bez `world_coords` / `system_unknown` | nie je v žiadnom sektore; `/sb2 sectors stats` ju vypíše ako „bez sektora“ | P2 |
| Výnimka v kroku 3c | `pcall`, deň sa dokončí bez sektorov, error s dňom; vlastníci a tituly ostanú včerajšie | P1 |
| Frakcia zmizne z configu | vlastník → `nil`, titul sa prepočíta, história ostane s id | P2 |
| Chýba `faction.<id>.adj.*` pre novú frakciu | validácia zlyhá s menom kľúča (nie tichý titul bez prídavného mena) | P1 |
| Update modu zmení tabuľky mien | objavené sektory majú uložené meno; nové podľa nových tabuliek; `names_hash` v logu | – |
| Kolízia mien aj po `salt = 1` | dva rovnaké mená v okolí; karta a tooltip admina ukážu kľúč; P3 | P3 |
| Sektor s jedinou stanicou | nikdy vlastník (min 2), titul `sphere`/`wild` | – |
| Firma aj NPC spĺňajú podmienku | firma (rozhoduje mocnosť, 6.2) | – |
| Premapovanie kvadrantov firmy | jedna udalosť, grace 3 dni, stanice bez zmeny (7.5) | – |
| Hráč skáče cez 5 sektorov za minútu | rádio iba pre posledný (strop 30 s) | – |
| `sectorEnter` s nesúhlasným `sector_id` | host použije vlastný výpočet, warn s kľúčom (rozdiel verzií modu u klienta a hosta) | P2 |
| Prekročený strop stavu | orezanie histórie a cache polí s warn; mená, vlastník, objavenie, geometria nikdy | – |
| Prázdne okno mapy (hlboký vesmír) | hranice sa kreslia (geometria platí všade), mená iba objavených | – |
| Zrkadlo `sc/` prekročí `mirror_max_sectors` | najstaršie bez staníc vypadnú, klient im meno vygeneruje; log raz | – |

---

## 14. Výkon

| Miesto | Frekvencia | Cena (odhad) |
|---|---|---|
| `sectorOf` | na dotaz | 9 × (hash + 3 × LCG) ≈ 10–20 µs v Lua |
| Denný krok 3c | raz za deň | O(stanice ≤ 200) zoskupenie s cache + O(sektory so stanicami ≤ 60) × (`compute` + tendencie) < 0,5 ms |
| Susedstvo | pri prvej potrebe, cache | ≤ 8 dotazov na sektor |
| Detekcia vstupu (klient) | 1 s, iba na vlastnej lodi | porovnanie súradníc; `sectorOf` iba pri zmene systému |
| Mapa | pri opustení okna mriežky | ~600–1 500 `sectorOf` (blokový výpočet) ≈ 10–25 ms jednorazovo; pri zmene `seq` iba štítky a okraje vlastníkov (bez geometrie) |
| F14 raster | po build | +1 bunková vrstva, ≤ 1 ms |
| Zrkadlo | denná delta | ≤ 12 KB full, delta stovky B |

Žiadny per-frame ani per-tick kód na serveri. Ak by build mapy s geometriou prekročil 25 ms, geometria okna sa počíta po častiach v `update` (4 bloky na frame) a hranice sa dokreslia do 0,5 s.

---

## 15. Engine (návrh riadkov pre `docs/engine-fork.md` sekciu 3; doc sa tu needituje)

Sektory fungujú **bez engine zmeny**. Dva voliteľné riadky zlepšia vzhľad a odstránia polling:

| # | Zmena | Prečo | Veľkosť | Upstream |
|---|---|---|---|---|
| F54 | F14 `cells.borders`: zástupný pár `{ "a": "*", "b": "*" }` (okraj medzi ľubovoľnými dvoma rôznymi nenulovými indexmi) a `dash: [on, off]` pre okraje | hranice sektorov ako bodkovaná čiara jedným záznamom namiesto 36 párov plnej čiary; odlíšenie od okrajov území frakcií (`docs/named-sectors.md` 9.3) | S | áno, s F14 |
| F55 | Callback player skriptu pri zmene systému lode (`systemChanged(oldLocation, newLocation)`), alebo udalosť v `celestial` | rádio sektora aj colné rádio dnes pollujú `celestial.currentSystem()` každú sekundu (`docs/named-sectors.md` 9.1, `docs/smuggling.md` 11.2) | S | možno |

C++ miesta (odhad): F54 `source/windowing/StarCanvasLayer.{hpp,cpp}` (validácia + raster okrajov), gtest `canvas_layer_test.cpp`; F55 `source/game/StarPlayer.cpp` / `StarUniverseClient.cpp` (zmena `m_currentSystem` → volanie Lua callbacku v player skriptoch), `doc/lua/openstarbound/player.md`. Bez zmeny savu a protokolu.

Zvážené a zamietnuté: natívne `sectorOf` v C++ (Lua stačí, 9 hashov), `celestial` systémy na hoste (F52) pre presné počty systémov v sektore (karta ich nepotrebuje; stanice sú lazy).

---

## 16. Fázy

| Fáza | Verzia | Obsah | Závislosti |
|---|---|---|---|
| **S0 – Geometria a mená** | v1.0 | `sb2_sectors` (Voronoi, kultúry, mená, kolízie, susedstvo), `sb2_sector_config`, tabuľky mien pre 7 rás + `generic`, zámok geometrie v `sb2_sector_state`, `m.sg` v zrkadle, `/sb2 sectors` a `stats` (kalibrácia 4.3 a meranie 2.3), unit testy | zrkadlo F4, universe host (M5) |
| **S1 – Charakter a vstup** | v1.0 | denný krok 3c: podiely, vlastník, titul, nebezpečenstvo, tendencie, tovar, história; `sc/` v zrkadle; rádio pri vstupe a objavenie; záložka Sektor v termináli; riadok v tooltipe systému; denník `sector.*` | S0, FIS, `sb2_convoy_risk` (hotové), mapa P1 (tooltip) |
| **S2 – Mapa a mocnosť** | v1.0 | vrstva 8 Sektory (hranice, mená, vlastníci, nebezpečenstvo), kvadranty mocnosti = sektory s premapovaním, okraj firmy, sektory v paneli frakcie a na pulte, gangy „v sektore X“, klebety `{sector}`, filter kroniky | S1, `player-power.md` P1 (kvadranty), F14 (voliteľne F54) |
| **S3 – Rysy a susedstvo** | v1.0+ | `sb2_sector_traits.config` a efekty cez existujúce cesty (6.6), voliteľný `neighbourhood_mode = "sector"` pre FIS a trade flow, váhy orbitálnych udalostí | S2, výsledok merania S0, 33 Orbital Events (pre `ruins`) |

`player-power.md` 21 počíta so sektormi v P3 („pomenované sektory namiesto mriežky“) a otázka 16 tam žiada návrh sektorov pred P3; S2 to splní a môže prísť aj skôr (hneď po P1). Brzda z `CLAUDE.md` platí: implementácia až po overení hlavnej slučky v hre.

---

## 17. Test plan

### 17.1 Unit (`mod/tests/`, Lua 5.1/5.3/5.4)

1. `sectorOf` je deterministický: rovnaký `(seed, x, y)` → rovnaký kľúč vo všetkých troch verziách Lua; kľúč bez `.0` (`string.format`).
2. Úplnosť a 3×3: pre 100 000 náhodných bodov sa výsledok 3×3 zhoduje s brute-force 7×7 (dôkaz `margin ≥ 0,25`); `margin 0,2` validácia odmietne.
3. Záporné súradnice a hranice buniek (`x = k·cell`, `x = −1`, ±1e9) bez chyby a konzistentne.
4. Konvexnosť: blokový výpočet mapy dá rovnaké bunky ako výpočet po bunkách (okno 200 × 160 buniek).
5. Susedstvo je symetrické; každý sektor má aspoň 2 a najviac 8 susedov; susedia podľa Gabrielovho testu sú podmnožinou skutočných dotykov (overené brute-force rastrom).
6. Kultúra: súvislé oblasti (v okne 20 × 20 sektorov má priemerne ≥ 60 % susedov rovnakú kultúru); váha 0 kultúru vypne.
7. Mená: deterministické; zakázané podreťazce sa nikdy neobjavia; kolízia v okolí 5×5 sa rieši `salt`; uložené meno má prednosť pred generátorom; zmena tabuliek nemení uložené mená.
8. Vlastník: 2 stanice so sférou Apex, podiel 0,67 dva dni → Apex; 0,55 → ostáva (hysteréza); 0,49 dva dni → stratí; 1 stanica nikdy.
9. Firma: `sb2_power_state.quadrants` vlastní sektor → vlastník `@co` bez ohľadu na NPC podiel.
10. Tituly: každé pravidlo z 6.2 na pripravenom stave; poradie; `title_days` hysteréza; gang na úrovni Fáma bez mena.
11. Nebezpečenstvo: vstupy → `sb2_convoy_risk.compute` → úroveň podľa prahov; bez zdrojov 0; dôvody top 3.
12. Tendencie: iba čerstvé snapshoty, prah `min`, počet `count`, staré dáta → „staré“.
13. Gramatika titulov: sk/cs rod z `.g`, „Apexské pohraničie“, „Apexský front“ (sk), „Apexská fronta“ (cs); chýbajúce `adj` → chyba validácie.
14. Rádio (`sb2_sector_watch`): vstup do nového sektora → správa; návrat do 20 min bez zmeny → nič; zmena titulu → správa; 5 sektorov za 10 s → iba posledný; vypínač.
15. Stav: stropy a orezávanie (nikdy mená/vlastník/geometria), `max_sectors`, migrácia z neexistujúceho stavu, poškodený stav → fail-closed.
16. Premapovanie mocnosti: firma s 2 kvadrantmi mriežky → 1 sektor; jedna udalosť `power.quadrants_remapped`; úroveň sa 3 dni nemení; stanice a vplyv nezmenené.
17. Zrkadlo: `m.sg` a `sc/` v rozpočte (60 sektorov ≤ 12 KB); klient bez `m.sg` nič nepočíta.
18. i18n: všetky nové kľúče v en/sk/cs, placeholdery zhodné.
19. Výkon: denný krok nad 200 stanicami a 60 sektormi < 0,5 ms (`os.clock` v teste); `sectorOf` 10 000× < 200 ms v interpretovanom Lua.

### 17.2 In-game (autor, fork build `C:\Users\rasti\sb2_engine`, hra pred inštaláciou vypnutá)

1. `/sb2 sectors` na lodi: sektor, meno, kultúra; po skoku do susedného systému v tom istom sektore rovnaký kľúč, po dlhšom skoku iný.
2. Rádio pri prvom vstupe („Nový sektor: …“), po návrate do 20 min žiadne, po 20 min krátke; vypínač v Denníku funguje.
3. Denník: `sector.discovered` s menom hráča; druhý člen skupinky v tom istom sektore už neobjavuje.
4. Záložka Sektor v termináli: podiely, stanice, riziko a tendencie s dôvodmi; po „Ďalší deň“ s blokádou z dema stúpne nebezpečenstvo a riadok ukáže blokádu.
5. Mapa (S2): hranice sektorov sedia so systémami (systém na hranici patrí sektoru, ktorý hlási `/sb2 sectors`), mená a tituly, okraj vlastníka; posun a zoom bez poklesu FPS (debug overlay); bez F14 aspoň hranice.
6. Tooltip systému: prvý SB2 riadok je sektor.
7. Co-op (2 klienti): rovnaké hranice a mená, rádio každému v jeho jazyku (en vs. sk), titul po dennom kroku ≤ 10 s u oboch.
8. Mocnosť (S2): firma s 2 stanicami v sektore a podielom ≥ 60 % → po 2 dňoch titul „Doména firmy …“, okraj vo farbe firmy, pult ukáže kvadrant menom; premapovanie z mriežky bez straty úrovne.
9. `/sb2 sectors stats` po večere hrania: rozdelenie staníc na sektor a vzdialenosti (vstup do otázok 1 a 11); výsledok do `prototypes/results/`.
10. Reštart servera: mená, vlastníci a tituly ostanú; zmena `cell_units` v configu bez `regen` nič nezmení (log riadok).

---

## 18. Riziká

| Riziko | Dopad | Zmiernenie |
|---|---|---|
| Málo registrovaných staníc na sektor (stanice SB2 sú lazy a riedke) | sektory bez vlastníka, tituly väčšinou `sphere`/`wild` | kalibrácia `cell_units` v S0 pred zámkom; titul `sphere` je aj tak informatívny; otázka 1 |
| Raz zamknutá geometria je zlá | sektory príliš malé/veľké po celý vesmír | `regen` so zálohou (4.4); S0 meranie pred prvým ostrým stavom |
| Kultúra mena nesedí s vládnucou frakciou | hráč môže čakať Apex v „apexskom“ sektore | meno je jazyk, titul je politika (5.2); otázka 4 |
| Neprirodzené Voronoi hranice cez husté zhluky hviezd | zhluk rozdelený na dva sektory | prijateľné (X4/EVE); margin 0,25 dáva menej extrémne tvary |
| Rádio otravuje pri časom skákaní | hráč ho vypne | repeat 20 min, strop 30 s, iba zmena sektora |
| Zmätok „sektor“ vs. „sektor sveta“ (engine `WorldStorage` sektory, F16, F48) | nejednoznačné texty v docs/logoch | v kóde a logoch vždy `galaxy sector` / `sb2_sector`; hráčske texty iba „sektor“ |
| Problém jednotiek vzdialenosti (2.3) sa ukáže v hre skôr ako S3 | konvoje a susedstvo FIS takmer nefungujú | meranie v S0 a otázka 11; ak sa potvrdí, `neighbourhood_mode` môže prísť už s S1 |
| Mocnosť: menej kvadrantov po premapovaní | firma ťažšie dosiahne úrovne 3–5 | grace 3 dni, prahy overiť playtestom (otázka 6) |

---

## 19. Otvorené otázky pre autora (s návrhom odpovede)

1. **Veľkosť sektora (`cell_units`)?** Návrh: 80 jednotiek (~19 systémov, 2–3 sektory na obrazovku mapy); presná hodnota po meraní S0 pred zámkom geometrie.
2. **Voronoi nad jitterovanou mriežkou ako geometria?** Návrh: áno (čistá funkcia, rovnaká na hoste a klientoch, bez engine). Mriežka z `player-power.md` ostáva iba ako fallback.
3. **Stabilné meno + dynamický titul („Kessel-Vor · Apexské pohraničie“), alebo iba dynamický titul?** Návrh: oboje; meno nesie identitu a históriu, titul aktuálnu politiku.
4. **Kultúra mena zo seedu, alebo z rasy prvej zaregistrovanej stanice v sektore?** Návrh: zo seedu (stabilné, nezávislé od poradia objavovania); meno sa zamkne pri objavení.
5. **Jedno pravidlo vlastníctva pre NPC frakcie aj firmu (2 stanice, 60 % / 50 %, 2 dni)?** Návrh: áno; parametre presunúť do `sb2_sectors.config:ownership` a `sb2_power.config:quadrant.min_stations/share/share_loss/loss_days` čítať odtiaľ (aliasy pre kompatibilitu). Rozhodnutie o vlastníctve firmy ostáva v `sb2_power_territory`.
6. **Kedy nahradiť mriežkové kvadranty sektormi?** Návrh: hneď s S2 (aj pred P3 mocnosti), jedným premapovaním s udalosťou a grace 3 dni; prahy úrovní 3–5 overiť playtestom s reálnymi sektormi.
7. **Rádio pri vstupe: default zapnuté, ako často?** Návrh: zapnuté, iba pri zmene sektora; opakovanie po 20 min alebo pri zmene titulu/vlastníka; vypínač v Denníku.
8. **Denník pri každom objavení sektora?** Návrh: áno, s = 1, iba prvý člen skupinky; s = 3 iba zmena vlastníka.
9. **Vrstva Sektory na mape default zapnutá?** Návrh: áno (orientácia); pri > 12 sektoroch v okne iba mená bez titulov.
10. **Rysy sektorov (S3): s herným efektom alebo iba flavor?** Návrh: malé efekty cez existujúce cesty (export nových staníc, cestovné dni, skóre trás, riziko), max 2 na sektor, každý s riadkom dôvodu; rysy sa neukladajú (odvodené zo seedu).
11. **Susedstvo podľa sektorov pre FIS a konvoje (problém jednotiek, 2.3)?** Návrh: najprv zmerať v S0 (`/sb2 sectors stats`); ak sa potvrdí, pridať voliteľný `neighbourhood_mode = "sector"` (rovnaký alebo susedný sektor), default zapnúť po playteste.
12. **Hierarchia (oblasti zo sektorov, „ramená galaxie“)?** Návrh: nie; jedna úroveň stačí a drží UI jednoduché.
13. **Objavenie zdieľané skupinkou, alebo per hráč?** Návrh: zdieľané (ako mapa a intel gangov).
14. **Smie firma premenovať sektor, ktorý ovláda?** Návrh: áno od S2, ale iba alias (pôvodné meno v karte v zátvorke), po 14 dňoch vlastníctva; pri strate sa alias zruší. Titul „Doména firmy …“ ostáva automatický.
15. **Majú gangy rešpektovať hranice sektorov (územie v jednom sektore)?** Návrh: nie; gang cez hranicu je zaujímavejší a sektor ho iba opisuje.
16. **Má sektor niekedy vlastný cenový efekt (napr. vojnová zóna zdraží všetko v sektore)?** Návrh: nie v S0–S3; ceny ostávajú per stanica a per systém, aby sa dôvody nezdvojovali. Prehodnotiť pri v2.0 (goals/agendas frakcií).

## Status

- **Verzia**: v1 draft
- **Dátum**: 2026-12-31
- **Stav**: prijaté; autor 2027-01-01 prijal navrhnuté odpovede na všetkých 16 otázok v sekcii 19 („Áno, spusti“). Implementácia začína fázami S0 a S1. Riadky F54–F55 sú iba návrh (doc `engine-fork.md` sa needitoval).

### Implementované: S0 + S1 (2027-01-01, netestované v hre)

Hotové: moduly `sb2_sector_config`, `sb2_sectors`, `sb2_sector_state`, `sb2_sector_rules`, `sb2_sector_host`, `sb2_sector_view`, `sb2_sector_watch`, `sb2_sector_client`, `sb2_sector_panel`; configy `sb2_sectors.config`, `sb2_sector_names.config` (7 rás + `generic`); krok 3c v dennom kroku (po jednotkách cez `sb2_budget`); zrkadlo `m.sg` a `sc/`; správy `sb2.universe.sectorEnter` / `sectorInfo`; `/sb2 sectors [stats]`; rádio s vypínačom v Denníku; záložka Sektor; prvý riadok tooltipu mapy; udalosti `sector.*`. Testy: `mod/tests/sb2_sectors_test.lua`, `sb2_sector_rules_test.lua`, `sb2_sector_watch_test.lua` (17.1 body 1–15, 17–19). In-game: blok 26 checklistu.

Odchýlky od návrhu:

1. Jitter stredov, pole kultúr a semená mien sa premiešavajú `h^5 mod p`: `sb2_prng.hash` je lineárny a susedné bunky by mali takmer rovnaké hodnoty.
2. Denný krok nad 200 stanicami a 60 sektormi trvá v interpretovanom Lua **2–4 ms spolu** (cieľ 0,5 ms nedosiahnutý); je rozdelený na jednotky po najviac ~2 ms, takže sa zmestí do 4 ms rezov.
3. Zrkadlo `sc/` je skrátené (2 mocnosti, 2 dôvody, iba id kategórií) a podrobnosti dostanú najnovšie sektory, kým sa zmestia do 12 KB; staršie nesú iba meno, titul, vlastníka, počet staníc a nebezpečenstvo. Karta terminálu má vždy úplné údaje od hosta. Prázdnych objavených sektorov ide najviac 150.
4. Rádio: pribudlo `radio.settle_seconds` (3 s; pri rýchlom preskakovaní sa ohlási iba posledný sektor), `radio_gap_seconds` odpadlo (riadky idú ako samostatné správy do fronty enginu).
5. Vlastníctvo firmy číta iba kvadranty s kľúčom `sc_*`, takže v hre nenastane pred S2. Gangy v mode ešte nie sú, takže titul „bez zákona“ a zdroj rizika `gang` sa v hre neukážu; zdroj `co_war` (vojna firmy) sa do rizika sektora nezapočítava.
6. Nový sektor dostane prvý titul hneď a bez udalosti; vlastník aj zmena titulu čakajú 2 dni. Registrácia stanice súhrn iba prepočíta, hysterézu neposúva.
7. Siedma záložka potrebovala vlastné úzke obrázky (`sb2_tab50*.png`) namiesto vanilla 61 px.
8. `/sb2 sectors regen` (4.4) nie je implementovaný. Riadok „právo“ ukazuje iba počet pravidiel kontrabandu; susedia a história v karte nie sú klikacie.

### Opravy po code review (2027-01-02, netestované v hre)

- **KI-082 (P1)**: predpoveď almanachu (Výhľad) púšťala krok 3c na živom stave sektorov: hysterézia sa posúvala 3 dni naviac za deň, do histórie a Denníka išli riadky a udalosti `sector.*` s budúcim dňom. Tieňový ctx už hostiteľov (sektory, orbitálne udalosti, zákazky, útok) odstrihne a `universeDay` pri `ctx.forecast` nevolá žiaden hook. Stav sektorov je **schema 2**: migrácia v1 → v2 (záloha `sb2_sector_state_bak_v1` overená spätným čítaním) raz vynuluje kandidátov hysterézie (`owner_cand*`, `title_cand*`, `loss_days`) a pri štarte hostiteľa zmaže riadky histórie s dňom > dnešný, dni `owner_since` / `title_since` / `upd` v budúcnosti stiahne na dnešný deň (log `forecast repair (KI-082): ...`). Vlastníka ani titul nevracia (bežné dni ich hysteréziou potvrdia alebo vrátia); Denník sa nemení (udalosti s budúcim dňom ostanú, vypadnú rotáciou; mazanie by rozbilo čísla a príčiny záznamov). Návrat na starší build = obnoviť `storage/modstorage/` (starší build schému 2 odmietne, nič neprepíše).
- Rádio pri návrate: pamäť `sb2_sector_seen` nesie nástenný čas (`ts`, `os.time`), nie čas relácie, takže `repeat_minutes` platí aj po reštarte hry; záznam starého formátu (iba `t`) alebo z budúcnosti = vypršaný (ohlási sa raz a prepíše sa). Vypínač v Denníku rešpektuje `radio.enabled_default`.
- `sectorEnter` počas rozrobeného dňa deň nedokončí: objavenie mení iba `discovered_day/by`, prázdny záznam a `last_system`, ktoré jednotky dňa nečítajú (zoznam sektorov dňa je vopred spočítaný, `entry()` idempotentné); uloženie sa odloží na koniec dňa.
- Chýbajúce prídavné meno frakcie (`faction.<id>.adj.<rod>`, napr. frakcia z rozšírenia) už rádio nezhodí: titul použije meno frakcie, jeden warning do logu. Firma bez mena má titul „Majetok firmy“. Riadok „bez vlastníka“ berie `min_stations` z configu.
- Commit dňa sektorov je všetko alebo nič: chyba v jednom sektore vráti všetky zápisy dňa a zahodí jeho udalosti (log `sector commit of day ... rolled back`).
- Tooltip mapy počíta sektor a generované meno systému raz na `system_key` (cache sa zmaže pri zmene geometrie). Udalosti `sector.*` v Denníku filtruje tlačidlo „frakcie“ (hlavička riadku ostáva SEKTOR).
