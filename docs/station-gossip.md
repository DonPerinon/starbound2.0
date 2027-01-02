# Klebety na staniciach a „Od tvojej poslednej návštevy“ (`sb2_gossip`) – Design Document (feature 23 Sector Chronicle, v0.5)

> **Stav:** v1, odpovede na otázky 1–12 prijaté (2026-12-31); G0 sonda a G1 implementované, čakajú na in-game test (sekcia 15). Nápad autora 2026-12-31 (`docs/roadmap.md`, blok nápadov: „Klebety na staniciach“ a „Ranné správy stanice“). Obe sú **pohľad na Galaxy Event Log** (`docs/event-log.md`), nie nový zdroj pravdy.

NPC na stanici občas povie, čo sa deje v okolí: „Počul si? Na stanici Zeta-4 je nedostatok potravín.“ Veta je poskladaná zo šablóny a záznamu denníka, nikdy nie z LLM. Pri príchode na stanicu hráč dostane krátky súhrn „Od tvojej poslednej návštevy (pred 6 dňami)“ s 1 až 3 najdôležitejšími udalosťami, ktoré sa týkajú tejto stanice a jej okolia.

Inšpirácia: X4 (rozhovory na stanici prezradia stav sektora), Mount & Blade (klebety v krčme ukazujú, kde je vojna), Stellaris (situation log: „od poslednej kontroly“), RimWorld (správy ako čitateľný výstup simulácie).

Súvisiace: `docs/event-log.md` (záznamy, závažnosť, subjekty, read API, zrkadlo, i18n), `docs/coop-mirror.md` (F4), `docs/economy-system.md`, `docs/influence-system.md` (sféry, dominantná frakcia stanice), `docs/auto-stations.md` (ktorý svet je stanica, station id), `docs/merchant-hook.md` (jazyk hráča zo servera), `docs/bosses.md` (`sb2_boss_say`, world kontext `sb2_world_deaths`), `docs/faction-reputation.md`, `docs/terminal-ui.md` (záložka Denník), `docs/engine-fork.md`.

## Out of scope tohto dokumentu

- Strom príčin, export kroniky do textu a UI kroniky (zvyšok feature 23, vlastný doc).
- Akákoľvek generovaná reč mimo šablón (LLM, Markov reťazce, ML) – globálne out of scope (`CLAUDE.md`).
- Zmena vanilla/FU dialógov (`/dialog/*.config`, `dialog` v `*.npctype`, behaviors). Klebeta je **pridaná** reč, vanilla reč NPC ostáva bit po bite rovnaká.
- Rozhovor s voľbami (dialógové stromy, quest dialógy), hlasový výstup.
- Klebety na svetoch, ktoré nie sú stanicou ekonomiky (FU dediny bez registrácie, misie, lode hráčov). Rozšírenie je otázka 9.
- Klebeta ako vstup do rozhodovania (frakcie, ceny). Denník ostáva výstup, nie vstup (`event-log.md` 6.1).

---

## 1. Ciele

| Cieľ | Princíp |
|---|---|
| Galaxia „hovorí“: hráč sa o hlade, blokáde alebo vojne dozvie aj bez otvorenia terminálu | Emergent storytelling, „mapa po týždni vyzerá inak“ (`roadmap.md`) |
| Každá klebeta je pravdivá a dohľadateľná: zodpovedá konkrétnemu záznamu `n` v denníku | Transparent depth (žiadne vymyslené fakty) |
| Návrat na stanicu má okamžitý kontext („čo som zmeškal“) | Player legibility |
| Hráč počuje aj o svojich činoch („Za tým vraj stojí Rasťo“) | Hráčova akcia → viditeľná reakcia sveta |
| Nula zmien vanilla/FU dialógov a npctype súborov | FU compatibility first |
| Nič per frame; svet bez hráča alebo bez stanice nerobí nič | Performance < 1 ms |
| Texty iba cez i18n kľúče v `en`, `sk`, `cs`; šablóny bez chýb skloňovania | Žiadne hardcoded stringy, kvalita češtiny/slovenčiny |
| Šablóny a váhy v JSON, extension mod pridá klebety pre svoj typ udalosti | Data-driven, modovateľnosť |

---

## 2. Ako to hráč zažije

| Situácia | Čo uvidí |
|---|---|
| Pristane na stanici, bol tu pred 6 ekonomickými dňami | po ~5 s rádiová správa (rovnaký rámik ako S.A.I.L./FU správy): „Od tvojej poslednej návštevy (pred 6 dňami): • deň 151: Apex blokuje stanicu Fenrir do dňa 158 • deň 153: Nedostatok: Potraviny na stanici Fenrir … (+4 ďalšie v Denníku)“ |
| Pristane na stanici prvýkrát | bez súhrnu „od návštevy“; iba ak sa v okolí deje niečo závažné (s = 3), jedna veta „Čo sa tu deje: …“ (otázka 4) |
| Prechádza okolo NPC na stanici | občas (najviac raz za minútu) bublina nad NPC: „Vraj na stanici Zeta-4 chýbajú potraviny. Ceny potravín letia hore.“ |
| Sám vykúpil potraviny, čo spustilo nedostatok | NPC: „Na stanici Fenrir vykúpil niekto všetky potraviny. Vraj to bol Rasťo.“ / pre samotného hráča variant „Hovorí sa, že za tým stojíš ty.“ |
| Nič sa nedeje | NPC mlčí (žiadny výplňový text, vanilla reč pokračuje ako vždy) |
| Denník je vypnutý (S-B host, chyba) | nič; jeden info riadok v logu `[SB2_GOSSIP] disabled: event log unavailable` |

---

## 3. Architektúra a voľba hooku

### 3.1 Ako hovoria NPC vo vanilla/FU (zistené v `sb_vanilla_unpacked`, `fu_unpacked`)

| Mechanika | Kde | Dôsledok pre nás |
|---|---|---|
| Dialóg je zoznam viet v `/dialog/*.config` podľa druhu a druhu poslucháča (`default`, `apex`, …), npctype ho odkazuje v `scriptConfig.dialog` (`converse`, `greeting`, `merchant.start/welcome/tout`) | `npcs/villager.npctype`, `npcs/merchant.npctype`, `dialog/converse.config`, `dialog/merchant.config` | statické texty; pridanie viet by zmenilo výber existujúcich (pozri ďalší riadok) |
| Výber vety: `dialogMode` default `static` = `sb.staticRandomI32Range(1, #list, seed NPC)`, teda **každý NPC hovorí stále tú istú vetu** | `scripts/actions/dialog.lua` (`sayToEntity`) | patch, ktorý pridá do `converse` riadok `<sb2gossip>`, by u časti NPC natrvalo nahradil ich vanilla vetu a u ostatných by sa klebeta nikdy neozvala; **zamietnuté** |
| Tagy `<tag>` v texte sa nahrádzajú z `self.dialogTags` + `args.tags` | `dialog.lua` | využiteľné iba skriptom v kontexte NPC; zbytočné, keď hovoríme vlastnou vetou |
| Reč ide cez `npc.say(text, tags, options)` v serverovom kontexte NPC; bublinu vidia všetci klienti v jednom jazyku | engine | text musí prísť hotový; jazyk = jazyk hráča, ktorému NPC hovorí (3.4) |
| FU prepisuje pole `scripts` v 14 npctype súboroch (`barista`, `catmerchant`, `elduukharmerchant`, …) | `fu_unpacked/npcs` | patch `scripts` na `base.npctype` by sa k týmto NPC nedostal (polia sa pri merge nahrádzajú); patch každého typu zvlášť je krehký pri update FU; **zamietnuté** |
| Obchodník pri otvorení okna povie `merchantStart`, pri priblížení `welcome`/`tout`, dedinčan pri priblížení `greeting` (`greetingChance` 0.5) | npctype + behaviors | klebeta nesmie prebiť pozdrav: začína až po oneskorení (5.2) |

### 3.2 Zvolený hook: world skript + reč cez `world.callScriptedEntity(npc, "npc.say", text)`

Najmenej invazívne riešenie, ktoré nič z FU/vanilla NPC nemení:

```
world skript sb2_world_gossip (server, kontext z worldserver.config.patch, ako sb2_world_deaths)
  každých scan_interval (5 s), iba na svete, ktorý je stanica a má hráča:
   1. world.players() -> pre hráča bez cooldownu: world.npcQuery(pozícia hráča, radius 8)
   2. vyber vhodné NPC (3.3), najbližšie bez vlastného cooldownu
   3. world.sendEntityMessage(hráč, "sb2.gossip.line", { station_id, npc_id, species })
klient hráča (kontext sb2_economy_host, kde žije mirror klient a cache denníka)
   4. sb2_gossip.select(pool, kontext) -> záznam + variant šablóny; render v jazyku hráča
   5. odpoveď { text, n, variant } alebo { none = "<dôvod>" }
world skript
   6. NPC stále existuje a je blízko -> pcall(world.callScriptedEntity, npc_id, "npc.say", text)
   7. zapíše cooldowny (hráč, NPC, svet)
```

Prečo tak:
- **Žiadny patch npctype ani dialógu.** World kontext pribudne v `mod/worldserver.config.patch` (rovnaký vzor ako `sb2_world_deaths`, `sb2_world_diag`, OpenStarbound `scriptContexts`).
- **Volanie s bodkovanou cestou** (`"status.addEphemeralEffect"`, `"monster.setUniqueId"`) mod už používa v `sb2_boss_encounter.lua`; `"npc.say"` je ten istý mechanizmus. Overenie je G0 test 1; fallback v 3.5.
- **Výber a text robí klient**: má zrkadlo denníka (F4), `celestial.planetName`, `root.itemConfig` (FU názvy, s `mod_fu_cs` česky) a jazyk hráča. Server nepotrebuje vedieť nič o i18n ani o menách planét (na serveri `celestial` nie je). Rovnaký vzor ako `sb2.merchant.language` a `sb2_boss_say` (server sa pýta klienta).
- **Server drží iba rate limity**, takže spam neurobí ani upravený klient v co-ope (trust-based, ale bez nekonečných bublín).

### 3.3 Ktoré NPC smú klebetiť

| Pravidlo | Default | Dôvod |
|---|---|---|
| Typ entity | `npc` (monštrá a objekty nie) | |
| Nepriateľ hráča | vynechať, ak `world.entityCanDamage(npc, hráč)` | stráže blokujúcej frakcie, nájazdníci, obliehanie (18) |
| NPC s `uniqueId` | vynechať (`skip_unique: true`) | questoví NPC, bounty ciele, veliteľ (`docs/bosses.md`), naše stagehandy |
| Zoznam typov | `exclude_npc_types` (default `crewmember*`, `*guard*` voliteľne), `include_only` prázdne | modder/admin vypne bez Lua |
| Aktívny boss encounter na svete | žiadne klebety (`sb2_boss_encounter` property) | boj nie je čas na drby |
| Vzdialenosť od hráča | ≤ `npc_radius` 8 blokov, hráč aj NPC v rovnakom svete | bublina musí byť na obrazovke |
| Obchodníci | povolení, ale nie skôr ako `merchant_grace` 20 s po otvorení obchodu hráčom (inak by prebili `merchantStart`) | otázka 1 (G3 „poznámka obchodníka“) |

### 3.4 Jazyk v co-ope

Bublinu vidia všetci, text je jeden. Text sa vykreslí v jazyku hráča, **ktorému NPC hovorí** (najbližší hráč, ktorý prešiel výberom). Skupinka autora hrá v jednom jazyku, takže v praxi to stačí. Lokalizovaná bublina per klient je voliteľný engine riadok F28 (sekcia 11).

### 3.5 Fallback, ak `callScriptedEntity(..., "npc.say")` v G0 zlyhá

| Poradie | Riešenie | Cena |
|---|---|---|
| 1 | engine riadok F29 `world.entitySay(id, text)` (server, bez skriptu NPC) | S, vo forku |
| 2 | patch `scripts` pridaním `/scripts/sb2_gossip_npc.lua` (globálna funkcia `sb2GossipSay`) do `base.npctype` **a** zoznamu FU typov s vlastným `scripts` (generovaný nástrojom ako `tools/gen_merchant_patches.py`) | krehké pri update FU, iba ak 1 nie je |

---

## 4. Čo sa stane klebetou

### 4.1 Zdroj dát (klient)

| Zdroj | Obsah | Kedy |
|---|---|---|
| **Návštevná cache** | odpoveď `sb2.universe.eventLog { limit = 100 }` (posledných 100 záznamov všetkých typov, aj `market.price_shock` s `mirror: false`) | raz pri príchode na stanicu (6.2), tá istá odpoveď slúži aj súhrnu |
| Zrkadlo `l/<n>` (tail 40) | nové záznamy počas pobytu | priebežne, bez requestu |
| Zrkadlo `s/<id>.c`, `i/<id>`, `f/<id>`, `e/<id>` | súradnice staníc, vplyv, frakcie, aktívne blokády/vojny | na vzdialenosť, dominantnú frakciu a „už neplatí“ |

Pool = zjednotenie podľa `n` (záznamy sú nemenné), strop `pool_max = 160`, pri prekročení odpadnú najstaršie. Pamäť klienta ~40 KB, iba počas pobytu na stanici.

### 4.2 Kandidáti (filtre v poradí)

| # | Filter | Pravidlo |
|---|---|---|
| 1 | Typ má klebetu | typ je v `sb2_gossip.config` `types` (sekcia 8); `system.*`, `trade.day_summary`, `station.registered` nie sú |
| 2 | Vek | `economy_day - d ≤ max_age_days` (default podľa typu: s1 = 2, s2 = 5, s3 = 10) |
| 3 | Platnosť | začiatok stavu, ktorý už skončil, sa nahrádza koncom: `blockade_start` s neskorším `blockade_end` (rovnaká frakcia + stanica) sa vynechá, `shortage` s neskorším `shortage_end` (stanica + kategória) tiež; `war_declared` s neskorším `peace` |
| 4 | Dosah | podľa `scope` typu: `local` = subjekt `st:` je táto stanica alebo stanica do `radius`; `regional` = do `2 × radius` alebo frakcia vplyvná na tejto stanici; `galactic` = kdekoľvek (iba s = 3) |
| 5 | Anti-repetícia | 5.3 |

**Vzdialenosť** = Čebyšev v `world_coords` (X, Y), rovnaká metrika ako `max_route_distance` v trade flow a `neighbour_distance` vo FIS. Default `radius` = `max_route_distance` (40), teda „kam dôjde konvoj“. Záznam bez stanice (frakčné typy) má dosah cez frakciu: dominantná frakcia tejto stanice (najväčší podiel v `i/<station>`) alebo jej nepriateľ vo vojne = relevantné.

### 4.3 Skóre a výber

```
score = W_sev[s] × locality × recency + bonus_faction + bonus_self
  W_sev       = { 1, 3, 6 }                      (s = 1, 2, 3)
  locality    = 1.0 tá istá stanica | 0.7 do radius | 0.4 do 2×radius | 0.5 cez frakciu | 0.25 galactic
  recency     = max(0.1, 1 - vek_dní / max_age_days)
  bonus_faction = +1, ak udalosť nesie dominantnú frakciu stanice
  bonus_self  = +2, ak sub obsahuje pl:<meno počúvajúceho hráča> (hráč počuje o sebe)
```

Výber: zoradiť, vziať top `top_k = 5`, z nich vážene náhodne podľa skóre (PRNG `sb2_prng` so seedom z `world time + npc_id`, nie `math.random`, kvôli testom). Výsledok je jeden záznam alebo `none`.

### 4.4 Typy v0.5 (default config)

| Typ | `scope` | Prečo zaujíma ľudí na stanici | Vzor vety (sk) |
|---|---|---|---|
| `market.shortage` | local | čo bude drahé | „Vraj na stanici {station} je nedostatok {cat_gen}.“ |
| `market.shortage_wide` | regional | región hladuje | „Nedostatok {cat_gen} je už na {count} staniciach.“ (počet cez plurál, 7.3) |
| `market.shortage_end` | local | uvoľnenie | „Na stanici {station} už zas majú dosť {cat_gen}.“ |
| `market.surplus` | local | kde predať lacno/kúpiť | „Stanica {station} sa topí v prebytku {cat_gen}.“ |
| `market.price_shock` | local | „zbrane zdraželi“ | „Cena za tovar „{item}“ na stanici {station} skočila o {pct}.“ / pre pokles „spadla o {pct}“ (variant podľa znamienka) |
| `market.player_pressure` | local | hráč hýbe trhom | „Niekto na stanici {station} vykupuje tovar „{item}“. Za tým vraj stojí {player}.“ / self: „Hovorí sa, že tovar „{item}“ na stanici {station} vykupuješ ty.“ |
| `convoy.delayed` | regional | prečo chýba tovar | „Konvoj so zásielkou {cat_gen} do stanice {to} mešká o {days_n}.“ |
| `faction.aggression_raised` | regional | blíži sa konflikt | „Frakcia {fac} je čoraz nervóznejšia. Hlad robí svoje.“ |
| `faction.blockade_start` | local / regional | hlavná správa | „Blokáda {fac_gen} pri stanici {station}! Lode tam neprejdú.“ |
| `faction.blockade_end` | local / regional | koniec | „Blokáda pri stanici {station} skončila.“ (+ variant podľa `ended_by`: „… vraj zásluhou lovcov odmien.“) |
| `faction.war_declared` | galactic | veľká správa | „{fac} a {enemy} sú vo vojne.“ |
| `faction.peace` | galactic | | „Mier! {fac} a {enemy} už spolu nebojujú.“ |
| `contract.posted` | local | práca pre hráča | „Stanica {station} platí za dodávku tovaru „{item}“. Pozri tabuľu zmlúv.“ |
| `bounty.blockade_broken` | regional | hrdinovia | „Lovci odmien prelomili blokádu pri stanici {station}.“ |
| `boss.defeated` | galactic (iba s `players ≥ 1`) | legenda | „Vraj niekto v systéme {system} porazil: {boss}.“ |

Typy bez riadku v configu (alebo extension typy bez šablón) sa nikdy neozvú; nie je to chyba.

---

## 5. Rytmus, rate limity a anti-repetícia

### 5.1 Server (world skript) – tvrdé limity

| Limit | Default | Poznámka |
|---|---|---|
| `scan_interval` | 5 s | update skriptu inak iba odpočíta čas |
| `first_delay` | 8 s po príchode hráča na svet | nech prebehne warp, S.A.I.L. a súhrn (6) |
| `player_cooldown` | 60 s | najviac jedna klebeta na hráča za minútu |
| `npc_cooldown` | 180 s | ten istý NPC neopakuje hneď |
| `world_cooldown` | 15 s | v co-ope sa bubliny neprekrývajú |
| `max_per_visit` | 12 na hráča | potom ticho do ďalšej návštevy |
| `reply_timeout` | 3 s | klient neodpovedal = preskočiť, žiadny retry |
| `none_backoff` | 120 s | klient vrátil `none` (nemá čo povedať) = hráč dostane dlhší cooldown |

Cooldowny žijú iba v pamäti world skriptu (strata pri unload sveta je v poriadku).

### 5.2 Súhra s vanilla rečou

- Klebeta nikdy nezačne skôr ako `greet_grace` 4 s po tom, čo sa hráč priblížil k NPC na `npc_radius` (vanilla `greeting` má prednosť).
- Obchodník: `merchant_grace` 20 s po otvorení obchodu (3.3).
- Ak NPC medzitým zmizol, je ďaleko alebo je nepriateľský, veta sa zahodí (bez retry).

### 5.3 Klient – anti-repetícia

| Pravidlo | Detail |
|---|---|
| Ring počutých | posledných 24 `(n, variant)` za session (nepersistuje) |
| Ten istý záznam | najviac 2× za návštevu a nikdy rovnakým variantom za sebou; varianty sa striedajú v poradí (sekvencia, nie náhoda) |
| Rozmanitosť typov | nie ten istý typ dvakrát po sebe, ak existuje iný kandidát |
| Súhrn vs. klebeta | záznamy, ktoré hráč videl v súhrne (6), dostanú `score × 0.5` (stále sa smú ozvať, ale menej) |
| Vyčerpaný pool | `none` → server dá `none_backoff`; NPC mlčí |

---

## 6. „Od tvojej poslednej návštevy“

### 6.1 Úložisko (per hráč)

Player property `sb2_station_visits` (ukladá sa so súborom postavy, každá postava a každý hráč v co-ope má vlastnú):

```json
{ "version": 1, "log_uid": "u_3f9c_e1",
  "stations": { "fenrir_hub": { "n": 1842, "d": 147, "seq": 311 } },
  "seq": 311 }
```

| Pole | Význam |
|---|---|
| `log_uid` | identita denníka; iný `log_uid` (nový vesmír, reset denníka) = celé `stations` sa zahodí, info riadok v logu |
| `stations[id].n` | posledné `n`, ktoré hráč na tejto stanici „videl“ |
| `stations[id].d` | ekonomický deň poslednej návštevy |
| `seq` | LRU počítadlo; nad `visits_max = 48` staníc sa zmaže najstaršia |

Veľkosť ≤ 48 × ~70 B ≈ 4 KB. Nič v universe storage, nič v mod storage, nič v zrkadle. Nečitateľná property (zlý tvar, neznáma `version`) = error v logu, súhrn sa pre session vypne, property sa **neprepíše** (no silent corruption; oprava = admin príkaz alebo nová verzia s migráciou).

### 6.2 Priebeh pri príchode

| Krok | Detail |
|---|---|
| 1 | klient zistí station id sveta (rovnako ako relay `hello` po warpe, `hello_after_warp_seconds`) |
| 2 | po `summary_delay` 5 s: `sb2.universe.eventLog { limit = 100 }` (jediný request návštevy; plní aj návštevnú cache 4.1) |
| 3 | žiadny záznam o stanici → prvá návšteva: uložiť `{ n = reply.last, d }`, súhrn nie (otázka 4) |
| 4 | `economy_day - d < summary_min_days` (1) → iba posunúť `n`, nič neukázať |
| 5 | kandidáti = záznamy s `n > stations[id].n`, filtre 4.2 bez anti-repetície, `max_age` sa nepoužije (dôležité je „od návštevy“), skóre 4.3 |
| 6 | zlúčenie: pár začiatok/koniec toho istého stavu v okne = jeden riadok koncu („blokáda … skončila“); viac `price_shock` tej istej stanice = najväčší |
| 7 | top `summary_lines = 3` (s = 3 vždy pred s = 2), zvyšok ako „(+N ďalších v Denníku)“ |
| 8 | ak najstaršie `n` v odpovedi > `stations[id].n + 1` alebo `compacted` → riadok „Staršie správy sa nezachovali, pozri Kroniku.“ |
| 9 | zobraziť (6.3), potom `stations[id] = { n = reply.last, d = economy_day }` |

### 6.3 Zobrazenie

- **Rádiová správa** (`player.radioMessage`, ako `sb2_bounty_watch`), `messageId = "sb2_visit_<station>"`, `unique = false`, portrét stanice (vlastný sprite 16×16 násobky, vanilla štýl; dovtedy vanilla „station“ portrét). FU má radio správy často, fronta enginu ich nepreruší.
- Text: hlavička `visit.header` („Od tvojej poslednej návštevy (pred {days_ago}):“) + riadky `• deň {d}: {veta}`. Veta = **existujúci kľúč `event.<t>`** (presná, už preložená, testovaná). Súhrn je report, nie klebeta, preto presné čísla.
- Strop 3 riadky × ~80 znakov (dlhšie vety orezať `sb2_eventlog_view.truncate`), aby typewriter radio okna nebol dlhší ako ~6 s.
- Prepínač „Súhrn pri príchode“ v záložke Denník terminálu (vedľa skrytia denníka, `event-log.md` 11 bod 6), player property `sb2_gossip_settings { version, summary = true, ambient = true }`. Ambient prepínač vypne klebety **pre daného hráča** (klient vráti `none = "off"`).

---

## 7. Šablóny, mená a gramatika (sk/cs)

### 7.1 Kľúče

| Kľúč | Obsah |
|---|---|
| `gossip.<typ>.<v>` | varianty klebety, `v` = 1..N (2–4 na typ) |
| `gossip.<typ>.self.<v>` | varianty, keď počúvajúci je hráč z `pl:` (iba typy s parametrom `player`) |
| `gossip.lead.<v>` | voliteľný úvod („Počul si?“, „Vraj…“, „Hovorí sa, že…“); config určí, či ho typ smie mať |
| `gossip.cat.<kategória>.gen` | genitív kategórie (`potravín`, `rudy`, `paliva`) |
| `gossip.fac.<frakcia>.gen` | genitív frakcie (`Apexov`, `Avianov`, `ľudí`) |
| `gossip.days.one / few / many` | „{n} deň / dni / dní“ (sk), „den / dny / dní“ (cs), „day / days“ (en `few` = `many`) |
| `gossip.ago.one / few / many` | „pred 1 dňom / pred 2 dňami / pred 5 dňami“, cs „před 1 dnem / před 2 dny / před 5 dny“ |
| `visit.header`, `visit.more`, `visit.gap`, `visit.first` | súhrn (6.3) |

Placeholdery sú **pomenované** (`{station}`, `{item}`, `{cat_gen}`, …), nie `%s`: poradie slov sa medzi jazykmi líši a pomenovaný zápis sa ľahšie prekladá. Povolené mená placeholderov pre typ určuje config (`params`), neznámy placeholder v šablóne = chyba testu.

### 7.2 Pravidlá písania šablón (aby skloňovanie nikdy nezlyhalo)

Mená zvonka (planéty, FU itemy, hráči, frakcie z extension modov) **nevieme skloňovať**. Šablóny ich preto dávajú iba do pozícií, kde ostávajú v nominatíve, a tvar riadi slovo, ktoré je naše:

| # | Pravidlo | Dobre (sk) | Zle |
|---|---|---|---|
| 1 | Stanica iba ako prívlastok za slovom „stanica“ | „na stanici {station}“, „do stanice {to}“ | „na {station}“ (Fenrir → „na Fenrire“) |
| 2 | Item iba v úvodzovkách za slovom „tovar“ alebo po dvojbodke | „cena za tovar „{item}“ skočila“ | „{item} zdražel/a/o/i“ (rod a číslo itemu nepoznáme) |
| 3 | Gramatický podmet je naše podstatné meno, nie meno zvonka | „Cena … skočila“, „Blokáda … skončila“ | „{station} hladuje“ je ok iba ak je sloveso bez rodu |
| 4 | Frakcia ako podmet iba v dvojici „{fac} a {enemy}“ + sloveso v **prítomnom čase množného čísla** | „{fac} a {enemy} sú vo vojne“, cs „… spolu nebojují“ | cs minulý čas „složili/složily“ závisí od rodu |
| 5 | Jedna frakcia: „frakcia {fac}“ (meno ako prívlastok) alebo genitív z balíka `{fac_gen}` | „Blokáda {fac_gen} pri stanici…“ | „Apex blokuje“ vs „Aviani blokujú“ (číslo sa líši) |
| 6 | Hráč iba ako podmet v prítomnom čase bez rodu | „Za tým vraj stojí {player}.“ | „{player} vykúpil(a)…“ |
| 7 | Kategória (náš zoznam) iba v genitíve za naším slovom | „nedostatok {cat_gen}“, „ceny {cat_gen}“ | „{cat} sú drahé“ (Ruda je / Potraviny sú) |
| 8 | Počty cez plurálové kľúče | „mešká o {days_n}“ → „o 2 dni“ / „o 5 dní“ | „o %s dní“ |
| 9 | Percento cez existujúci formát `percent` (`+30 %`, nedeliteľná medzera) | | ručné „30%“ |

**Tvar chýba (extension frakcia bez `gossip.fac.<id>.gen`)**: variant deklaruje v configu `needs: ["fac_gen"]`; ak tvar v aktívnom jazyku chýba, variant sa vynechá. Každý typ musí mať aspoň jeden variant bez `needs` (iba nominatívne pozície); test to vynucuje. Nikdy sa nevykreslí rozbitá veta ani surový kľúč.

### 7.3 Dosadenie hodnôt (klient)

| Placeholder | Zdroj | Fallback |
|---|---|---|
| `{station}`, `{to}`, `{from}` | `celestial.planetName` zo súradnice stanice (cache ako `stationName` v `sb2_market_pane`), potom `display_name` zo zrkadla/registrácie | `gossip.unknown_station` („jedna stanica v okolí“) a variant bez mena; nikdy technické id |
| `{system}` | meno systému z `celestial` | „neznámy systém“ |
| `{item}` | `root.itemConfig(item).config.shortdescription` | id itemu sa **nezobrazí**; záznam sa preskočí |
| `{fac}`, `{enemy}` | `faction.<id>` (existujúce kľúče) | id frakcie |
| `{fac_gen}`, `{cat_gen}` | 7.1 | variant s `needs` sa vynechá |
| `{player}` | meno uložené v zázname | `?` = variant bez hráča |
| `{pct}` | formát `percent` | |
| `{count}`, `{days_n}`, `{days_ago}` | plurálové kľúče | |
| `{boss}` | `boss.name.<id>` | záznam sa preskočí |

Sanitizácia každého mena: odstrániť farebné kódy `^…;` (meno planéty ich má), znaky `<` `>` (NPC reč nahrádza `<tag>`), orezať na 24 znakov. Celá veta ≤ `max_chars` 110 (bublina sa zalomí na 2–3 riadky), inak sa skúsi kratší variant, potom záznam vypadne.

### 7.4 Rozmanitosť

- 2–4 varianty na typ a jazyk, plus voliteľný úvod `gossip.lead.<v>` (pri typoch s `lead: true`), teda 6–12 rôznych viet na typ.
- Varianty nie sú preklady jeden druhého: každý jazyk smie mať iný počet (test kontroluje iba ≥ 1 bezpečný variant).
- Tón vanilla Starbound (krátke, ľahké, bez slangu a vulgarizmov), rovnako ako `docs/vision.md` „vanilla-like obsah“. Rasové prízvuky (Floran „sss“) až voliteľne v G3 (otázka 10).

---

## 8. Dáta a schémy

### 8.1 `mod/configs/sb2_gossip.config` (schema 1)

```json
{
  "schema_version": 1,
  "enabled": true,
  "limits": { "scan_interval": 5, "first_delay": 8, "player_cooldown": 60, "npc_cooldown": 180,
              "world_cooldown": 15, "max_per_visit": 12, "reply_timeout": 3, "none_backoff": 120,
              "greet_grace": 4, "merchant_grace": 20, "npc_radius": 8, "max_chars": 110 },
  "select": { "radius": 40, "top_k": 5, "pool_max": 160, "heard_ring": 24,
              "w_sev": [1, 3, 6], "max_age_days": [2, 5, 10] },
  "npcs": { "skip_unique": true, "exclude_npc_types": ["crewmember*"], "include_only": [] },
  "summary": { "enabled": true, "delay": 5, "min_days": 1, "lines": 3, "visits_max": 48 },
  "types": {
    "market.shortage": { "scope": "local", "variants": 3, "lead": true,
                         "params": ["station", "cat_gen"], "needs": { "1": [], "2": [], "3": [] } },
    "faction.blockade_start": { "scope": "local", "fallback_scope": "regional", "variants": 3,
                                "params": ["station", "fac", "fac_gen"], "needs": { "1": ["fac_gen"], "2": [], "3": [] } },
    "market.player_pressure": { "scope": "local", "variants": 2, "self_variants": 2,
                                "params": ["station", "item", "player"] }
  }
}
```

Validácia pri init (chyba = error v logu a klebety vypnuté, ekonomika beží; klebety sú nepodstatné pre správnosť hry, rovnaké pravidlo ako denník v `event-log.md` 8). Extension mod pridá typ JSON patchom `add` do `/types` + kľúče `gossip.<typ>.*` vo svojich jazykových balíkoch.

### 8.2 Protokol

| Správa | Smer | Payload | Odpoveď |
|---|---|---|---|
| `sb2.gossip.line` | world skript → hráč (`world.sendEntityMessage`) | `{ v = 1, station_id, npc_id, species }` | `{ ok = true, text, n, variant }` alebo `{ ok = true, none = "empty" / "off" / "no_log" / "no_station" }` alebo `{ ok = false, error }` |
| `sb2.universe.eventLog` | klient → universe (existuje) | `{ limit = 100 }` | existujúca (`event-log.md` 6.1) |

Žiadna nová serverová správa, žiadna zmena zrkadla ani registra typov denníka.

### 8.3 Moduly (pre systems-coder, bez kódu)

| Modul | Druh | Úloha |
|---|---|---|
| `sb2_gossip` | čistý | filtre, skóre, výber, render šablóny, plurál, sanitizácia, anti-repetícia |
| `sb2_gossip_visits` | čistý | player property `sb2_station_visits`: validácia, LRU, výber riadkov súhrnu, zlúčenie začiatok/koniec |
| `sb2_world_gossip` (+ `_main`) | world glue | scan, výber NPC, rate limity, `sendEntityMessage`, `callScriptedEntity` cez env (testovateľné bez enginu, vzor `sb2_boss_say`) |
| handler v kontexte `sb2_economy_host` | player glue | `sb2.gossip.line`, návštevná cache, súhrn pri príchode |
| `sb2_i18n` | rozšírenie | `plural(key_base, n)` pre `one/few/many` (sk, cs), `one/many` (en) |

---

## 9. Edge cases

| Prípad | Správanie |
|---|---|
| Denník `disabled` / S-B host bez denníka | klient vráti `none = "no_log"`, súhrn sa nespustí; info raz za session |
| Zrkadlo nemá snapshot (čerstvý login) | výber iba z návštevnej cache; bez súradníc staníc ostanú len záznamy tejto stanice a `galactic` |
| Svet nie je stanica / loď hráča / misia | world skript po kontrole property (init + každých 60 s) iba spí; žiadny scan |
| Stanica sa zaregistruje počas pobytu | ďalšia kontrola (≤ 60 s) klebety zapne; súhrn až pri ďalšom príchode |
| Hráč odíde zo sveta počas čakania na odpoveď | odpoveď sa zahodí (NPC alebo hráč neexistuje / iný svet) |
| NPC je v boji, uteká (`flee`) alebo sa stal nepriateľom | `entityCanDamage` alebo vzdialenosť ho vyradí v kroku 6 |
| Udalosť o stanici, ktorá už nie je v `known_stations` | meno cez `display_name` z návštevnej cache, inak variant „jedna stanica v okolí“ |
| `pl:` meno so znakmi `^`, `<` | sanitizácia 7.3 |
| Dvaja hráči pri jednom NPC | hovorí najbližšiemu; `world_cooldown` zabráni dvom bublinám naraz |
| Mixed jazyky v co-ope | bublina v jazyku osloveného hráča (3.4), F28 neskôr |
| Reset denníka (`log_uid` iný) | `sb2_station_visits` sa vyprázdni, prvá návšteva všade |
| Dlhá neprítomnosť, kompakcia zmazala záznamy | riadok `visit.gap` + odkaz na kroniku; súhrn použije čo je |
| Catch-up preskočil dni (`system.catchup_skipped`) | v súhrne ako riadok `visit.gap`, nie klebeta |
| Udalosť z budúcnosti (`d > economy_day` po rollbacku savu) | vynechá sa, warn raz |
| FU item bez `shortdescription` alebo odstránený mod | záznam sa preskočí (nikdy technické id v bubline) |
| Boss encounter / obliehanie (18) na svete | žiadne klebety (3.3) |
| Admin `/sb2` diag | `/sb2 gossip` vypíše cooldowny sveta, veľkosť poolu, posledných 5 výberov so skóre (transparentnosť pre ladenie) |

---

## 10. Výkon

| Operácia | Kde | Frekvencia | Cena |
|---|---|---|---|
| Kontrola „je stanica“ | world | init + 60 s | 1–2 `getProperty` |
| Scan | world | 5 s, iba s hráčom | `players()` + 1 `npcQuery` (r = 8) na hráča bez cooldownu, ≤ ~10 NPC, ≤ 0,05 ms |
| Výber + render | klient | ≤ 1× za minútu | O(pool ≤ 160) + cache mien, < 0,3 ms |
| Request denníka | klient → universe | 1× za príchod | existujúca cesta, < 32 KB |
| Súhrn | klient | 1× za príchod | O(100) |
| Zápis property | klient | 1× za príchod | ~4 KB |

Žiadny per-frame kód; žiadna práca na serveri ekonomiky (universe host odpovedá iba na existujúci request). Mimo staníc a bez hráča nula práce okrem odpočítania času.

---

## 11. Engine (návrh riadkov, `docs/engine-fork.md` neupravovať, doplní autor)

Nič z jadra G1–G2 nevyžaduje zmenu forku. Voliteľné riadky:

| # | Zmena | Dôvod | Veľkosť | Stav |
|---|---|---|---|---|
| F28 | Lokalizovaná bublina: `npc.say` / `world.entitySay` s `{ key, args }`, text dosadí každý klient vo svojom jazyku cez assety (napr. `/configs/lang` modu) | co-op so zmiešaným jazykom (3.4) | M | voliteľné, v1.0 |
| F29 | `world.entitySay(entityId, text, options)` zo servera bez volania skriptu entity | fallback, ak `callScriptedEntity(id, "npc.say")` v G0 zlyhá (3.5) | S | iba ak G0 test 1 zlyhá |
| F30 | Meno planéty/systému na serveri (`celestial.planetName` vo world/universe kontexte) | serverové `display_name` pri auto registrácii, mená pre bounty/zmluvy bez klienta | S | voliteľné |

---

## 12. Fázy

| Fáza | Obsah | Hotové keď |
|---|---|---|
| **G0** (sonda) | 1. `world.callScriptedEntity(npc, "npc.say", "test")` z world kontextu na stanici FU aj vanilla NPC; 2. `sendEntityMessage` hráčovi z world skriptu s promise a timeoutom; 3. `celestial.planetName` pre nenavštívený systém (vráti meno alebo nil?); 4. dĺžka radio správy, ktorá sa ešte pohodlne číta | výsledky v `prototypes/results/` |
| **G1** (v0.5) | „Od tvojej poslednej návštevy“: `sb2_gossip_visits`, request pri príchode, radio správa, prepínač v Denníku | súhrn funguje v SP aj co-op, test plan 14.2 body 1–4 |
| **G2** (v0.5) | ambientné klebety: `sb2_gossip`, `sb2_world_gossip`, config, šablóny en/sk/cs pre typy 4.4 | 14.2 body 5–10 |
| **G3** (v0.5 / v1.0) | poznámka obchodníka po `merchantStart` (cez merchant hook, ktorý už pozná jazyk hráča); vety zo stavu (prebiehajúca vojna „trvá už {n} dní“ zo zrkadla `e/`, `f/`); tón podľa reputácie (05: „Pre teba nič nemám.“ pri Nepriateľovi); odkaz na zmluvy (02) | |
| v1.0 | F28, verejný hook `sb2_gossip.registerType` v `docs/MODDING.md`, klebety v nezaregistrovaných FU dedinách (otázka 9), Regional Heat (07) a gangy (27) ako zdroj | |

---

## 13. Otvorené otázky pre autora (s navrhnutými odpoveďami)

| # | Otázka | Navrhovaná odpoveď |
|---|---|---|
| 1 | Klebety ambientné (NPC sám prehovorí pri hráčovi), iba pri interakcii, alebo oboje? | **ambientné** s cooldownom 60 s; interakcia ostáva vanilla (nemeníme `converse`); obchodník v G3 |
| 2 | Frekvencia: 60 s na hráča, 12 za návštevu? | áno; po 2 h hrania zhodnotiť, či to nie je otravné (config bez kódu) |
| 3 | Kanál súhrnu: radio správa, chat, alebo okno terminálu? | **radio správa** (vanilla/FU štýl, neblokuje), plné detaily v Denníku |
| 4 | Prvá návšteva: nič, alebo „Čo sa tu deje“ (1 veta, iba s = 3 do `radius`)? | **jedna veta**, iba ak existuje s = 3 udalosť (blokáda, vojna); inak nič |
| 5 | Mená spoluhráčov v klebetách („Za tým vraj stojí Rasťo“)? | áno (skupinka kamarátov, je to zábava a dôkaz vplyvu hráča); prepínač v configu `player_names: true` |
| 6 | Presnosť: klebety s menami a číslami, alebo zámerne vágne („niekde na juhu“)? | **presné mená**, vágny iba tón („vraj“); čísla iba percento ceny; presné čísla v súhrne a Denníku (transparent depth) |
| 7 | Smú klebetiť aj stráže a obchodníci? | obchodníci áno (s `merchant_grace`), stráže áno, ak nie sú nepriateľské; posádka lode nie |
| 8 | Zmiešané jazyky v co-ope: stačí jazyk osloveného hráča? | áno pre v0.5; F28 iba ak to v skupinke reálne vadí |
| 9 | Klebety aj na FU dedinách / outpostoch, ktoré nie sú zaregistrovanou stanicou? | nie vo v0.5 (bez station id nevieme „okolie“ ani súhrn); v1.0 s pomenovanými sektormi (`roadmap.md`) cez súradnice systému |
| 10 | Rasové prízvuky (Floran „sss“, Glitch „Konštatovanie:“) ako vanilla? | voliteľné v G3: kľúč `gossip.lead.<species>.<v>`, iba úvod vety, fakt ostáva rovnaký |
| 11 | Perzistovať anti-repetíciu medzi sedeniami? | nie; ring za session stačí, ušetrí property |
| 12 | Súhrn aj po návrate na **loď** (súhrn galaxie od posledného prihlásenia)? | nie tu; to je „ranné správy“ galaxie v kronike (23, iný doc); tu iba stanice |

---

**Rozhodnutie autora 2026-12-31:** všetky navrhnuté odpovede (1–12) prijaté. Riadky F28–F30 zapísané do `docs/engine-fork.md` ako plánované/podmienené.

---

## 14. Test plan

### 14.1 Unit testy (`mod/tests/sb2_gossip_test.lua`, `sb2_gossip_visits_test.lua`, Lua 5.1/5.3/5.4)

1. Filtre: typ mimo configu, `system.*`, záznam starší ako `max_age_days`, záznam z budúcnosti → nie sú kandidáti.
2. Platnosť: `blockade_start` + neskorší `blockade_end` → iba koniec; `shortage` + `shortage_end` (iná kategória) → obe.
3. Dosah: stanica v `radius`, v `2 × radius`, mimo; frakčný záznam s dominantnou frakciou stanice vs. cudzou; `galactic` iba pri s = 3.
4. Skóre a výber: deterministický výsledok pri rovnakom seede; `bonus_self` uprednostní záznam s `pl:<počúvajúci>`; top_k obmedzí výber.
5. Anti-repetícia: ten istý záznam max 2× za návštevu, nikdy rovnaký variant po sebe, typ sa neopakuje, ak je iný kandidát; prázdny pool → `none = "empty"`.
6. Render: všetky placeholdery dosadené; chýbajúci `fac_gen` vynechá variant s `needs`; chýbajúci item → záznam vypadne; sanitizácia `^red;Fenrir<x>` → `Fenrirx`; veta > `max_chars` → kratší variant alebo vypadne.
7. Plurál: sk/cs `1/2/5/21/22/25` dní a „pred N dňami / před N dny“, en `1/2`.
8. i18n: každý typ v `sb2_gossip.config` má `gossip.<typ>.1..variants` vo všetkých troch balíkoch, aspoň jeden variant bez `needs`, žiadny neznámy placeholder, `gossip.cat.<k>.gen` pre každú kategóriu z registra, `gossip.fac.<id>.gen` pre každú frakciu v0.1.
9. Config: neznáma `schema_version` / chýbajúce limity → validácia zlyhá s jasnou chybou.
10. Visits: prvá návšteva iba uloží baseline; `min_days` nesplnené → nič; zlúčenie začiatok/koniec; `visit.gap` pri `compacted` alebo diere v `n`; iný `log_uid` vyprázdni mapu; LRU nad 48; nečitateľná property → vypnuté bez prepisu.
11. World glue (env mock, vzor `sb2_boss_glue_test`): cooldowny hráča, NPC a sveta; `first_delay`, `greet_grace`, `merchant_grace`; nepriateľský a unique NPC vynechaní; timeout odpovede bez retry; `callScriptedEntity` vyhodí → zachytené, svet beží.

### 14.2 In-game (fork build, `docs/local-testing.md`, hra pri inštalácii zavretá)

1. Stanica s terminálom, Seed demo, odísť, posunúť 2+ ekonomické dni (`sb2.universe.advanceDay`), vrátiť sa: radio súhrn do ~5 s, max 3 riadky, „(+N ďalších)“ sedí s Denníkom.
2. Vrátiť sa v ten istý deň: žiadny súhrn.
3. Prepnúť jazyk en/sk/cs v termináli, zopakovať 1: súhrn v novom jazyku, mená planét a FU itemov správne (s `mod_fu_cs` česky).
4. Vypnúť „Súhrn pri príchode“: nič sa neukáže, druhému hráčovi v co-ope stále áno.
5. Postáť pri dedinčanovi/obchodníkovi na stanici: najprv vanilla pozdrav, klebeta najskôr po 4 s, ďalšia najskôr o 60 s; text zodpovedá záznamu v Denníku.
6. Vykúpiť potraviny (player pressure), počkať deň: NPC povie self variant; druhý hráč v co-ope počuje variant s menom.
7. Peacekeeper stanica (FU, perzistentná inštancia) aj hráčova kolónia s terminálom: klebety fungujú; FU NPC s vlastným `scripts` (napr. `catmerchant`) hovoria tiež; ich vanilla/FU vety sa nezmenili.
8. Loď hráča, misia, nezaregistrovaný svet: žiadne klebety, v logu nič navyše.
9. Nepriateľská stráž počas blokády a boss encounter na svete: žiadne klebety.
10. `/sb2 perf` (F18) alebo log: world skript klebiet < 0,05 ms priemer na stanici s 20 NPC a 2 hráčmi; súhrn a výber nezdržia frame.
11. Po 2 h hrania zapísať do `python3 tools/local_dev.py results`: počet klebiet za hodinu, koľkokrát `none`, či sa niečo opakovalo nepríjemne často (podklad pre otázku 2).

---

## 15. Stav

- **Fáza** (2026-12-31): G0 sonda a G1 implementované a pokryté unit testami (`mod/tests/sb2_gossip_visits_test.lua`), **in-game neoverené**; G2 (ambientné klebety) nezačaté
- **G0 sonda**: admin príkaz `/sb2 gossipprobe` na stanici (world skript `sb2_world_diag` -> `sb2_gossip_probe`): NPC najbližšie k hráčovi (30 blokov) dostane `npc.say` cez `world.callScriptedEntity`; výsledok v chate a v logu `[SB2_GOSSIP] probe: CALLED|FAILED|NO_NPC|NO_PLAYER`. `CALLED` neznamená, že bublina je vidieť, to treba overiť očami. Body G0 2–4 (promise z world skriptu, `celestial.planetName` pre nenavštívený systém, dĺžka radio správy) sa overia pri testoch G1/G2
- **G1 moduly**: `sb2_gossip` (platnosť, dosah, skóre; čistý), `sb2_gossip_visits` (property, LRU, plán súhrnu; čistý), `sb2_visit_summary` (klient, text a radio správa), hook `on_station` v `sb2_agent_relay`, `sb2_i18n.plural`, config `mod/configs/sb2_gossip.config` (schema 1), prepínač „Súhrn príchodu“ v záložke Denník
- **Odchýlky od návrhu**:
  - počas pobytu sa posúva iba deň navštívenia (nie videné `n`), aby „od poslednej návštevy“ znamenalo od odchodu;
  - `visit.gap` sa ukáže iba pri skutočnej diere v okne od `n` (nie pri každom `compacted = true`) a pri `system.catchup_skipped`;
  - štart a koniec stavu sa rušia oboma smermi (starší nahradí novší), riadi to `supersedes` v configu;
  - pribudol typ `market.shortage_end_wide`; `boss.defeated` je `galactic` s `require_min.players = 1` aj pri závažnosti 2;
  - meno stanice bez `celestial.planetName` je „v okolí“ (`display_name` zo zrkadla sa nepoužíva);
  - portrét správy je zatiaľ vanilla `captain`
- **Cieľová release**: v0.5 (časť 23 Sector Chronicle), G1 pred G2
- **Závislosti**: `sb2_event_log` + `sb2.universe.eventLog`, zrkadlo F4, world `scriptContexts`, auto stanice / station id, `sb2_i18n.plural` (hotové)
