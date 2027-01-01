# Útok na stanicu (`sb2_assault`) – Design Document (rozšírenie 34 Player Power; jadro v1.0, A0 hneď po P1)

Firma co-op skupiny dnes získa stanicu iba **pokojnou cestou**: vplyvom z obchodu, zmlúv, eskort a investícií (`docs/player-power.md` 4–5). Tento dokument pridáva **druhú cestu: prevzatie silou**. Hráč na stanici (terminál alebo veliteľský pult) vidí podmienky, predpovedanú silu obrany s riadkami dôvodov a presné následky, a až potom klikne **Zaútočiť**. Boj prebehne v osobitnej instancii „obranný prstenec stanice“: frakcia vlastníka bráni vo vlnách, hráči musia udržať **riadiaci bod** určený čas, kamaráti z co-opu sa môžu pridať. Výhra = stanica patrí firme hneď, ale je **okupovaná** (nepokoje, riziko vzbury a protiútoku, kým ju nedrží posádka); prehra = straty a posmelená frakcia. Všetko má čitateľný dôvod v Deníku, v cenách a v paneli frakcie.

Zadanie autora 2027-01-01 (po otázke „a čo prevziať ju silou?“): útok ako alternatíva k pokojnému prevzatiu, pripravený na implementáciu hneď po Player Power P1, s mockupom. Koncept, ktorý sa autorovi páčil, je rozpracovaný a miestami spochybnený (poznámky „**Prečo inak**“).

Inšpirácia: Stellaris (okupácia planéty, nepokoje, nárok na vojnu), Mount & Blade (obliehanie ako udalosť s prípravou a následkami), X4 (dobytie stanice mení vlastníka, nie mapu), Starbound vanilla (misie s vlnami v dungeone, `glitchmissionmanager`).

Súvisiace: `docs/player-power.md` (vplyv `@co`, prevzatie 5.1, reakcie C1–C9, krivda, flotila P2, Stráž, Blokáda, „Pripojiť sa“), `docs/raids.md` (director s vlnami, ochrana dlaždíc, abstraktné vyhodnotenie, výkupné; tu **v obrátenom smere**), `docs/convoy-escort-b.md` (instancie `sb2_enc_*`, check-in a token, `sb2_wave_core`, odchod a návrat, účastník, zneužitia), `docs/faction-reputation.md` (úrovne Nepriateľ/Úhlavný nepriateľ, zdroje), `docs/influence-system.md` (FIS, `applyExternal`, vojna R1/R2, agresia), `docs/gang-networks.md` (najatý gang C7, žoldnieri), `docs/content-v05.md` (frakčné NPC, stanice `sb2_station_*`, pravidlá R1–R15), `docs/bosses.md` (veliteľ `sb2_commander`), `docs/event-log.md` (Deník, príčiny), `docs/named-sectors.md` (kvadranty), `docs/engine-fork.md` (F10, F11, F12, F16, F20, F33, F50, F51, F56, F62, F63), `docs/performance-baseline.md`.

## Out of scope tohto dokumentu

- **Boj na skutočnom svete cudzej stanice** (FU/vanilla stanice, outposty, Peacekeeper, planéty s obchodníkom). Nikdy nemeníme ich dlaždice, NPC ani obchodníkov (FU compatibility first, `content-v05.md` 4.2). Boj je vždy v našej instancii (3.1).
- **PvP a súperiace firmy.** Útočí firma na NPC frakciu. Útok na stanicu inej firmy neexistuje (jedna firma na vesmír).
- **RTS.** Hráč neriadi lode ani jednotky. Žoldnieri a posádka sú NPC so správaním `friendlyguard`; flotila (P2) pôsobí iba ako modifikátor a spojenci v boji, nie ako jednotky na povel.
- **Ničenie stanice, rabovanie obchodníkov, loot z obrancov.** Žiadny svet sa nepoškodí, žiadne itemy nevznikajú okrem jediného dropu veliteľa (vanilla pásmo, rovnaký vzor ako eskorta B).
- **Vesmírny súboj lodí** (Tactical Space Combat, v1.0 jadro). Keď príde, „vonkajšia fáza“ útoku (prelomenie obrany stanice loďou) sa môže pridať pred pozemnú; tento doc ju nenavrhuje.
- **Útok NPC frakcie na stanicu inej NPC frakcie** naživo. Frakcie medzi sebou ostávajú pri blokádach a vojnách FIS.
- **Stavba vlastnej stanice** (v2.0).

---

## 1. Ciele

| Cieľ | Princíp |
|---|---|
| Rýchla, drahá a nestabilná alternatíva k pomalému, lacnému a stabilnému vplyvu; rozdiel v číslach je na karte pred potvrdením (sekcia 10) | Transparent depth, emergent storytelling |
| Pred útokom hráč vidí podmienky (✓/✗ s dôvodom), silu obrany ako súčet pomenovaných riadkov, počet vĺn, čas držania, cenu a následky | Player legibility, žiadne skryté číslo |
| Útok je rozhodnutie s politickou váhou: vojna, reputácia na dne, reakcie okolia podľa povahy frakcií | Faction AI čitateľná |
| Boj je vanilla-like (NPC, vlny, dungeon z vanilla dlaždíc), hrateľný sólo aj pre 2–8 hráčov | SP-first, co-op compatible, obsah vanilla-like |
| Žiadny svet hráča ani FU sa nepoškodí; boj sa nedá zneužiť odchodom, reloadom ani opakovaním | No silent failures, FU compatibility |
| Denný krok O(okupované stanice), director ≤ 20 NPC, stav ≤ 16 KiB | Performance < 1 ms |
| Prahy, vzorce, ceny a reakcie v JSON so `schema_version` | Data-driven |

**Nie je cieľom:** nahradiť vplyv. Silou sa stanica získa za jeden večer, ale udrží sa iba posádkou a vplyvom (5.5). Kto dobýja bez vplyvu, stanicu o dva týždne stratí a k tomu má vojnu.

---

## 2. Čo už existuje a čo z toho vyplýva

| Súčasť | Čo dáva útoku | Stav |
|---|---|---|
| Player Power P0/P1 (`player-power.md`) | `@co` vo FIS, `power_owner`, stavy stanice, príjem a správa, clo, krivda, `co_war`, C1–C9, reputácia skupiny = priemer členov, kniha firmy | návrh prijatý; P1 sa práve implementuje |
| `sb2_wave_core` (`convoy-escort-b.md` 9) | rozpočet vlny, poradie spawnov, výhra/prehra/čas; zdieľané s nájazdmi | návrh; tento doc pridá mód `hold` (3.4) |
| Director vzor (`raids.md` 7.1, `convoy-escort-b.md` 5.4) | stagehand, vlny na kotvách, heartbeat, `empty`, grace, resume, outbox výsledku cez prítomného hráča | návrh |
| Instancie `sb2_enc_*` (`convoy-escort-b.md` 4.5) | vzor `instance_worlds.config` + `dungeon_worlds.config` patch `add`, uuid zo seedu, check-in, token | návrh; `sb2_enc_station` bol rezervovaný pre Stráž/Blokádu |
| Nájazdníci `sb2_raider_<frakcia>_<rola>` (`raids.md` 6.4) | hostile NPC frakcie bez zbraní ničiacich dlaždice, `sb2_raid_advance` (ísť k cieľu) | návrh (raids B); tu ich **obrancovia** s cieľom = riadiaci bod |
| Frakčné NPC `sb2_faction_guard` (`content-v05.md` 5.2) | stráže na staniciach, prezlečenie podľa vlastníka | C1 implementované (2027-01-01) |
| Reputácia (`faction-reputation.md`) | úrovne, zdroje, `npc_kill` (F12), Úhlavný nepriateľ = odmietnutie obchodu | kód v0.5 |
| Veliteľ `sb2_commander` (`bosses.md`), F11 boss bar, F12 smrť | posledná vlna, drop | fork F11/F12 implementované |
| Event Log, `cause_index` | reťaz príčin v Deníku | kód |
| F51 rádio s tlačidlom, F62 evakuácia, F63 držanie interakcie | výzva „Pripojiť sa k útoku“, spoľahlivý koniec scény, prstenec nad bodom | návrhy (voliteľné) |

**Dôsledok:** útok je **nový stavový automat nad existujúcimi jadrami** (power, FIS, reputácia, denník) a **nová šablóna instancie s directorom** nad existujúcim wave jadrom. Nový combat ani nové NPC modely nevznikajú.

---

## 3. Kde a ako sa bojuje

### 3.1 Miesto boja: instancia, nie svet stanice (rozhodnutie návrhu, otázka 1)

| Možnosť | Za | Proti |
|---|---|---|
| A. Na skutočnom svete stanice | „pravá“ stanica | FU/vanilla stanice sú cudzie svety (zmena dlaždíc a NPC porušuje `content-v05.md` 4.2); vanilla obchodníci a Peacekeeperi by umierali; trvalý svet by si pamätal trosky; co-op hráči, ktorí práve obchodujú, by boli v boji bez súhlasu |
| **B. Instancia `sb2_enc_assault` (obranný prstenec stanice)** | jedna bezpečná šablóna pre každý typ stanice; `protected` dungeon, dočasný svet, nič sa neuloží do sveta stanice; rovnaký vzor ako eskorta B | stanica „nie je tá istá“ – riešené menom, vlajkami a rasou obrancov zo spec |
| C. Náš svet `sb2_station_*` (`content-v05.md` 5.1) | dungeon je náš a chránený | iba pre naše stanice; prezentácia (obchodníci, úradníci) by musela prejsť do bojového režimu; rieši A3 |

**Návrh: B pre A0–A2, C voliteľne v A3.** Fikcia: stanica má obranný prstenec (dok, hangár, riadiace centrum). Kto ovládne riadiace centrum, ovláda stanicu. Hráč „nastúpi“ do prstenca z terminálu alebo z lode v systéme; obchodníci a hala stanice ostávajú nedotknuté.

### 3.2 Čo sa deje so skutočnou stanicou, obchodníkmi a frakčnými NPC

| Kedy | Svet stanice (FU/vanilla, auto-stanica) | Naša stanica `sb2_station_*` |
|---|---|---|
| Počas boja | nič; obchodník predáva, ceny sa nemenia (boj trvá minúty, nie deň) | nič; prezentačné NPC ostávajú (A3 voliteľne bojový režim) |
| Po výhre | prezentačné NPC (`sb2_faction_guard`, `sb2_faction_official`) zmiznú a nahradí ich okupačná hliadka firmy (`sb2_company_crew`, farba firmy, 5.6); vlajky prejdú na firmu (`content-v05.md` 5.1.2); FU/vanilla obchodníci **bez zmeny**, iba cenové riadky (clo, `reason.power_home`) | to isté + vlajky a svetlá |
| Po prehre | nič vo svete; stráže frakcie dostanú repliky „Odrazili sme vás“ (kľúče `presence.guard.assault_lost`) na `repel_talk_days` (3) | to isté |
| Hráč je na stanici pri štarte | ostáva, kde je; do boja ide iba ten, kto sa pripojí (3.3) | to isté |

Stanica hráča (`playerstation` FU), holding s listinou `sb2_colony_charter` a svet, ktorý nie je registrovaná stanica ekonomiky, **nie sú ciele** (4.1 P4).

### 3.3 Vstup do boja

1. Iniciátor potvrdí útok v paneli (sekcia 7.1). Host vytvorí záznam, odpíše cenu z pokladnice, vydá `uuid` instancie (`sb2_prng.hash(world_seed, "assault", assault_id)`) a `token` (vzor `convoy-escort-b.md` 4.4) a **flushne** úložisko (6.2).
2. Iniciátor dostane `warp = "InstanceWorld:sb2_enc_assault:<uuid>:<level>"` a skočí (`player.warp(warp, "beam")`); `level` = `threatLevel` sveta stanice (FU pásmo), prvý check-in ho zapíše.
3. Ostatní členovia dostanú rádio „Hviezdny prach útočí na Fenrir Hub. [Pripojiť sa]“ (F51, bez F51 text + tlačidlo na termináli/pulte). Pripojiť sa môže člen firmy, ktorý je v systéme stanice (trust-based ako eskorta), do okamihu, keď riadiaci bod dosiahne `join_close_hold` (75 %) alebo začne posledná vlna.
4. Check-in v instancii: `assaultCheckin { uuid }` → `{ ok, spec, token }`, prvý hráč spawne director `sb2_assault_director_<id>` (unique id; F16 už nezhodí sektor pri duplicite). Bez platnej udalosti = prázdna scéna.

Hosť (nečlen firmy) v co-ope sa smie pridať ako **dobrovoľník** (otázka 11): bojuje, nie je účastník pre reputačné zdroje firmy, ale reputáciu u vlastníka stráca rovnako (je to jeho rozhodnutie).

### 3.4 Priebeh (stagehand `sb2_assault_director`, jadro `sb2_wave_core` mód `hold`)

Dungeon `sb2_assault_ring` (120–160 × 60 dlaždíc, gravitácia, vzduch, vanilla dlaždice stanice podľa R10, `protected: true`, `spawningEnabled false`, `disableDeathDrops true`): vľavo dok s príchodom hráčov, v strede chodby a hangár, vpravo **riadiace centrum** s objektom `sb2_control_point` (nezničiteľný, bez `update` mimo boja) a kotvami obrancov `sb2_asl_def_*` (3–4) a kotvami „beam-in“ na chodbách.

1. **Brífing** `briefing_seconds` (30): rádio veliteľa útoku (i18n kľúč + parametre), HUD ukáže cieľ „Obsaďte riadiace centrum a držte ho 3:30“.
2. **Posádka bodu:** pri štarte stojí pri bode `point_garrison` (2 + tier/2, zaokrúhlené nadol) obrancov, ktorí sa nehýbu z `point_radius` (8 dlaždíc). Tým sa nedá „pribehnúť a držať“ pred prvou vlnou.
3. **Vlny:** `waves_total` vĺn (vzorec 5.2), spawn 1 jednotka / 0,5 s na kotvách mimo dohľadu hráčov (≥ 30 dlaždíc, vzor nájazdov), `alive_cap` 12 + 2 na ďalšieho hráča (max 20). Ďalšia vlna pri živých < 30 % alebo po `wave_interval_seconds` (90). Obrancovia idú k bodu (`sb2_raid_advance`, cieľ = bod), ak vidia hráča, bojujú ako vanilla NPC.
4. **Držanie** (1 Hz, director): v `point_radius`
   - aspoň jeden hráč **a žiadny** obranca → `hold += 1 / hold_seconds`;
   - hráč aj obranca → **sporné**, `hold` stojí;
   - iba obrancovia → `hold −= 0,5 / hold_seconds` (nikdy pod 0).
   Žoldnieri a spojenci sa do držania **nepočítajú** (bod drží hráč, nie NPC; inak by sa dalo čakať v úkryte).
5. **Zúfalý protiúder:** keď `hold ≥ 0,75`, začne posledná vlna okamžite (ak ešte nebola) a s ňou veliteľ `sb2_commander` frakcie, ak `D ≥ commander_min_d` (12) alebo je stanica hlavná (4.1 P5). Veliteľ ustúpi pri 15 % HP (`bosses.md` 3.2.1).
6. **Výhra:** `hold = 1`. Zvyšní obrancovia `beamout`, rádio „Riadiace centrum je vaše.“ **Prehra:** čas `time_limit_seconds` vypršal s `hold < 1`, alebo `retreat` (5.7). Smrť hráča nie je prehra (vanilla respawn na lodi, návrat cestou 3.3 do `join_close`; po ňom už iba ten, kto bol účastník).
7. **Koniec:** `assaultResult` hostovi (fallback cez prítomného hráča s outboxom, `raids.md` P6), F62 evakuácia (bez F62 správa `sb2.asl.evac` → `player.warp("OwnShip")` po 20 s), despawn directora. Nová návšteva instancie po výsledku nespawne nič.

Co-op škálovanie ako nájazdy: rozpočet vlny × (1 + 0,5 × (prítomní hráči − 1)) pri štarte každej vlny; hráč, ktorý príde neskôr, zväčší ďalšiu vlnu, nie bežiacu.

HUD `sb2_encounter_hud` (rozšírenie o mód `assault`): „Fenrir Hub · vlna 3/5 · riadiace centrum ██████░░░░ 62 % (sporné) · obrancov 7 · spojenci 2 · 08:41“ a riadok „Ak všetci odídete: šanca 77 %“ (5.7).

### 3.5 Obrancovia, spojenci, obtiažnosť

| Kto | Typ | Poznámka |
|---|---|---|
| Obrancovia | `sb2_raider_<frakcia>_<rola>` z nájazdov (rasa z `home_races` vlastníka, výbava podľa `threatLevel`, zbrane bez poškodenia dlaždíc, `dropPools: []`) | ak nájazdy B ešte nie sú, A0 dodá minimálnu sadu `sb2_defender_<rola>` (trooper, gunner, medic) s rasou zo spec; neskôr alias na raider typy |
| Najatý gang (ak vlastník má aktívne C7 proti firme a gang má územie v systéme) | `gangmember` s klobúkom gangu, 30 % rozpočtu vĺn 2+ | riadok v karte obrany „Steel Snakes (najatí Apexom)“ |
| Veliteľ | `sb2_commander` frakcie | jediný drop (`sb2_enc_commander`, vanilla pásmo) |
| Žoldnieri firmy | 0–4 × `sb2_company_crew` (`friendlyguard`, farba firmy) najatí pri štarte (7.1) | pomáhajú bojovať, nedržia bod; prežití sa počítajú do abstraktného vyhodnotenia |
| Flotila (od A1, P2) | lode s aktívnym rozkazom Blokáda alebo Stráž v systéme: `min(4, round(S_fleet / 2,5))` NPC `sb2_company_crew` navyše | vzor `convoy-escort-b.md` 5.1 |

Obtiažnosť je vždy zo zobrazeného čísla `D` (5.1); úroveň NPC je `threatLevel` sveta stanice, takže útok na stanicu v systéme tier 6 je tier 6 boj. Sólo hráč s výbavou tieru systému a dvoma žoldniermi má útok na stanicu tier 4 bez gangu vyhrateľný (cieľ playtestu, 14.2 bod 6).

---

## 4. Podmienky

### 4.1 Pravidlá (poradie kontroly, prvé zlyhanie sa ukáže s dôvodom)

| # | Podmienka | Default | Dôvod na karte pri ✗ (`assault.pre.*`) |
|---|---|---|---|
| P1 | mocnosť a útoky zapnuté; firma existuje; iniciátor je člen | – | `no_company`, `disabled` |
| P2 | iniciátor smie robiť politiku (`politics_by`, `player-power.md` 15) | `members` | `politics` |
| P3 | stanica má NPC vlastníka sféry F (nie firma, nie bez vlastníka) | – | `no_owner` („Stanica nemá vlastníka; získate ju vplyvom“), `already_ours` |
| P4 | stanica nie je `untakeable` (config), nie je `playerstation`, holding ani stanica s tagom z `untakeable_tags` (default `peacekeeper`) | – | `untakeable` |
| P5 | **ochrana začiatku hry:** hlavná stanica domovskej frakcie niektorého aktívneho člena (podľa rasy, `home_races`) je chránená, kým firma nie je aspoň **Koncern** (P ≥ 8) | `home_capital_min_tier = "concern"` | `home_capital` („Hlavná stanica Ľudí: chránená do úrovne Koncern“) |
| P6 | hráč je v systéme stanice (terminál na stanici alebo pult v systéme) | – | `wrong_system` |
| P7 | žiadny aktívny útok v galaxii; od posledného útoku uplynulo `min_days_between_assaults` | 1; 3 dni | `busy`, `galaxy_cooldown` („ďalší útok od d.156“) |
| P8 | cooldown stanice (po výhre, prehre alebo ústupe) a frakcie | stanica 14 dní po prehre, 10 po ústupe; frakcia 5 dní | `station_cooldown`, `faction_cooldown` |
| P9 | pokladnica pokryje cenu útoku + najatých žoldnierov | 7.1 | `insufficient` |
| P10 | aspoň jeden člen je online a prítomný (útok sa nedá spustiť „na diaľku“ bez boja) | – | – (vyplýva z P6) |
| P11 | **vzťah:** `co_war[F]` **alebo** reputácia skupiny u F ≤ Nepriateľ (−300) | – | **nie je ✗**: karta sa prepne na „Toto je vyhlásenie vojny“ (4.2) a Štart vyžaduje dvojité potvrdenie |

Hlavná stanica frakcie (`capital`): nové voliteľné pole `capital_station` v `sb2_factions.config` (aditívne, bez bumpu); ak chýba, je to stanica s najvyšším `tier × vplyv F` vo sfére F (remíza podľa id), prepočítaná v dennom kroku. Hlavná stanica má násobok obrany × 1,3 (5.1) a jej pád je pre frakciu veľká udalosť (6.3).

**Prečo inak** ako v pôvodnom koncepte („bez vojny/Nepriateľa útok nejde“): tvrdý zákaz by nútil hráča najprv si reputáciu zámerne pokaziť (grind opačným smerom, zlý pocit). Lepšie je dovoliť útok vždy, ale s presne vypísanou cenou vyhlásenia vojny. Kto je už vo vojne alebo nepriateľom, zaplatí menej politicky, lebo už zaplatil skôr.

### 4.2 Vyhlásenie vojny (útok bez `co_war` a s reputáciou nad −300)

Pri Štarte, v jednej operácii hosta pred warpom:

| Efekt | Default |
|---|---|
| `co_war[F]` začne (C2 u F platí hneď, `player-power.md` 8.4 C5 efekty) | – |
| krivda F | `max(krivda, 0,80)` |
| reputácia každého aktívneho člena u F | `min(standing, −300)` (Nepriateľ), zdroj `assault_declared` |
| frakcie so stanicou do `neighbour_distance` od cieľa | krivda +0,05 („agresia firmy bez vojny“) |
| Deník | `assault.war_declared` (s = 3) s príčinou „útok na Fenrir Hub“ |

Karta to vypíše pred potvrdením (mockup, obrazovka A, blok „Vyhlásenie vojny“) a potvrdenie má dva kroky ako politické rozhodnutia firmy.

---

## 5. Vzorce a čísla (prvý odhad, kalibrovať playtestom)

### 5.1 Sila obrany `D`

```
D_base = 2 + 1,5 × tier + 6 × vplyv_F + 0,5 × agresia_F                  -- rovnaký základ ako station_defense v player-power 10.2 + agresia
D      = D_base × m_capital × m_role × m_war × m_blockade × m_emboldened
       + gang
m_capital    = 1,3 ak je stanica hlavná stanica F, inak 1,0
m_role       = 1,1 obchodný uzol (tradehub), inak 1,0
m_war        = 0,85 ak je F vo FIS vojne s inou frakciou („časť síl na fronte“), inak 1,0
m_blockade   = max(0,65, 1 − 0,07 × dni blokády stanice flotilou firmy)    -- od A1 (P2); bez flotily 1,0
m_emboldened = 1,15 ak firma na tejto stanici prehrala za posledných 14 dní
gang         = 0,5 × (2 + 6 × sila gangu) ak F má aktívne C7 proti firme a gang má územie v systéme stanice
```

**Príklad (mockup, fiktívne): Fenrir Hub, tier 4, vlastník Apex (vplyv 48 %, agresia 3/5), Apex vo vojne s Floranmi, bez gangu, bez blokády.**

| Riadok dôvodu (karta obrany) | Príspevok |
|---|---|
| stanica tier 4 (2 + 1,5 × 4) | 8,0 |
| vplyv Apex 48 % (6 × 0,48) | +2,9 |
| agresia Apex 3/5 (0,5 × 3) | +1,5 |
| medzisúčet | 12,4 |
| vojna Apex – Floran: sily na fronte | × 0,85 |
| **sila obrany D** | **10,5** |

S najatým gangom Steel Snakes (sila 0,93) by to bolo 10,5 + 3,8 = 14,3; s piatimi dňami blokády flotilou (A1) 10,5 × 0,65 = 6,8.

### 5.2 Boj z `D`

```
waves_total    = clamp(2 + round(D / 4), 3, 6)
budget(wave)   = (3 + round(D / 5)) × (1 + 0,5 × (hráči pri štarte vlny − 1)), strop alive_cap
point_garrison = 2 + floor(tier / 2)
hold_seconds   = 150 + 15 × tier
time_limit     = 600 + 60 × tier  (sekúnd)
commander      = D ≥ 12 alebo hlavná stanica
```

Príklad (D 10,5, tier 4): **5 vĺn po 5** (2 hráči: po 7–8), posádka bodu 4, **držať 3:30**, limit **14:00**, bez veliteľa. Karta ukáže presne toto, s rozsahom pre co-op („2 hráči: ~7–8 na vlnu“).

### 5.3 Cena

| Položka | Vzorec | Príklad (t4) | Kniha firmy |
|---|---|---|---|
| Výsadok (logistika, zbrane, výsadková loď) | `assault_px_per_tier` 1 500 × tier | 6 000 px | `assault_cost`, `ref = station:<id>` |
| Žoldnier (0–4) | `merc_px` 1 200 za kus | 2 × 1 200 = 2 400 px | `assault_mercs` |
| Posádka okupovanej stanice | `garrison_px` 80 × tier za úroveň a deň (úroveň 0–3) | úroveň 2: 640 px/deň | `garrison`, denne |

Cena sa platí **pri štarte**, nevracia sa (ani pri prehre, ani pri ústupe). Padlí žoldnieri sa nevracajú; prežití odídu po boji (jednorazové najatie).

### 5.4 Okupácia a nepokoje `U` (0–100)

```
U0      = clamp(30 + 50 × vplyv_F_pred_útokom + 10 × hlavná, 0, 100)
ΔU/deň  = − unrest_decay (4)
          − 5 × úroveň posádky (0–3)
          − 6 ak rozkaz Stráž na stanici mal výsledok ok (A1, P2)
          − 10 × vplyv firmy na stanici
          + 6 ak co_war[F] trvá
          + 4 ak F blokuje stanicu (C2/C6)
          + 2 za každých 5 p. b. cla nad 5 %
          + 3 ak F má aktívny najatý gang proti firme v systéme
Koniec okupácie: U ≤ unrest_end (20) v dennom kroku → stav owned, začne upevnenie (consolidation_days 5, player-power 5.1)
```

**Príklad (Fenrir Hub po výhre):** U0 = 30 + 50 × 0,48 = **54**. Prevod vplyvu (6.1): firma 0,20 + 0,24 = **0,44**. S posádkou úrovne 2, vojnou a apexskou blokádou: ΔU = −4 − 10 − 4,4 + 6 + 4 = **−8,4/deň** → 45,6 → 37,2 → 28,8 → 20,4 → 12,0: **okupácia končí 5. deň** (≈ 2,5 h hrania), posádka stála 5 × 640 = 3 200 px. **Bez posádky:** ΔU = +1,6/deň → nepokoje rastú a o ~4 dni je riziko vzbury.

Kým trvá okupácia:
- stanica patrí firme (clo, vývoz, príjem fungujú), príjem × `(1 − U/100)`;
- pravidlo straty poklesom vplyvu (`player-power.md` 5.1) **neplatí** (okupácia drží stanicu silou); platí strata vzburou (5.5), protiútokom (5.6) a obliehaním (`player-power.md` 5.2);
- zdroj vplyvu firmy `occupation`: +0,005 × úroveň posádky za deň (strop +0,015) – posádka je aj prítomnosť;
- pri U ≥ 50 cenový riadok `reason.assault_unrest` +5 % na dovoz („nepokoje po obsadení“).

### 5.5 Vzbura

```
ak U ≥ revolt_min (60):  p_revolt = min(0,5, (U − 60) / 80)   -- hod sb2_prng.unit(world_seed, "revolt", sid, day)
vzbura: G = 4 × úroveň posádky + S(Stráž flotily, A1)
        R = U / 10 + 0,5 × agresia F
        p_hold = clamp(1 / (1 + exp(−(G − R) / 3)), 0,05, 0,95)
```

Udržaná vzbura: U −15, Deník `assault.revolt_crushed`. Neudržaná: stanica sa vráti F (vplyv F +0,20 external, firma −0,10), `assault.revolt_succeeded` (s = 3), okupácia končí, cooldown stanice 14 dní. Karta okupácie ukazuje `p_revolt` na zajtra a `p_hold` s rozpisom G a R (nikdy skryté). Živá obrana vzbury je A2.

### 5.6 Protiútok (A1)

Nové C-pravidlo **C2a COUNTER_ASSAULT** (vyhodnotí sa hneď po C2, iba počas okupácie): ak `co_war[F]`, F stratila túto stanicu útokom, `ratio(F) ≥ 0,5` a protiútok na túto okupáciu ešte nebol → F ohlási protiútok s varovaním `counter_warning_days` (2) (časová os ako nájazd, `raids.md` 5.1).

```
A_F  = 0,6 × D_base(F dnes) × m_war
G'   = 4 × úroveň posádky + S(Stráž flotily) + 2 × živí žoldnieri najatí na obranu (A2)
p_hold = clamp(logistic((G' − A_F) / 3), 0,05, 0,95)
```

Vyhodnotenie abstraktne v dennom kroku po okne; od **A2** „Pripojiť sa“ do tej istej instancie `sb2_enc_assault` v móde `defend` (hráči bránia riadiace centrum proti vlnám F = nájazd v obrátenom smere, `raids.md` 7.1 logika, `sb2_wave_core` mód `hold` so zámenou strán). Výsledok: ubránené = U −20 a F agresia −1; neubránené = ako neudržaná vzbura.

### 5.7 Odchod všetkých hráčov (abstraktné dokončenie)

Vzor `convoy-escort-b.md` 5.6: director pri 0 hráčoch pošle `empty`; host čaká `rejoin_grace_seconds` (180). Návrat počas grace pokračuje (vyčistené vlny sa neopakujú, rozbehnutá sa začne znova, `hold` ostáva). Po grace sa útok **dokončí abstraktne s aktuálnym stavom**:

```
A      = 8 × hold + 1,5 × živí žoldnieri + S_fleet (A1: Blokáda/Stráž v systéme)
D_rem  = D × (1 − vyčistené_vlny / waves_total)
p      = clamp(1 / (1 + exp(−(A − D_rem) / 3)), 0,05, 0,95)
u      = sb2_prng.unit(world_seed, "assault_abandon", assault_id)    -> won | lost
```

Príklad: `hold` 0,6, 2 živí žoldnieri, 3/5 vĺn vyčistených: A = 4,8 + 3 = 7,8; D_rem = 10,5 × 0,4 = 4,2; p = **77 %**. HUD ukazuje toto číslo stále, takže odchod je vedomá voľba s čestnou šancou. Tlačidlo **Ústup** v HUD ukončí útok okamžite ako prehru s miernejšími následkami (6.2).

---

## 6. Výsledky a následky

### 6.1 Výhra (`won`, živá alebo abstraktná)

| Kde | Efekt | Kedy |
|---|---|---|
| Vlastníctvo | stav stanice `occupied`, `acquired = "force"`, `owned_since = d` (power modul, `markOccupied`) | **hneď** (handler výsledku); UI, zrkadlo, prezentácia a obchodník čítajú `sb2_power.ownerOf(sid)`, ktoré uprednostní stav mocnosti pred FIS |
| FIS | external `assault:<id>:seize`: F −`seize_share` (0,5) × vplyv_F, `@co` + to isté; `power_owner = "@co"` | najbližší denný krok (krok 2c → FIS krok 4) |
| Reputácia | každý účastník a aktívny člen u F: `−1000` (dno, Úhlavný nepriateľ), zdroj `assault_won` | hneď (outbox reputácie) |
| Vojna | `co_war[F]` (ak ešte nebola), krivda F = 1,0 | hneď |
| Okupácia | U0 (5.4), posádka 0, ponuka „Najať posádku“ v paneli | hneď |
| Ceny | regional event `assault_<sid>` +20 % na dovoz 3 dni, dôvod „boje o stanicu“ | hook-inbox |
| F | ak bola hlavná stanica: agresia F +1 a nová `capital` sa prepočíta; inak nič navyše | denný krok |
| Reakcie iných frakcií | 6.3 | denný krok 3b |
| Skúsenosť flotily (A1) | +2 lodiam s Blokádou/Strážou v systéme | denný krok |
| Deník | `assault.won` (s = 3), `assault.occupation_started` | hneď |

### 6.2 Prehra (`lost`) a ústup (`retreat`)

| Efekt | Prehra | Ústup (tlačidlo, pred koncom) |
|---|---|---|
| Cena útoku, padlí žoldnieri | prepadá | prepadá |
| Reputácia u F | −200 ďalších (`assault_lost`) | −100 |
| F posmelená | agresia +1, vplyv F na stanici +0,03, `emboldened` 14 dní (D × 1,15 pri ďalšom útoku na túto stanicu) | agresia +1, bez vplyvu |
| Firma | vplyv na stanici −0,05 („porážka podkopala dôveru“) | −0,02 |
| Krivda F | +0,10 | +0,05 |
| Flotila v systéme (A1) | stav −25 lodiam s Blokádou/Strážou | – |
| Cooldown stanice | 14 dní | 10 dní |
| Ceny | `assault_<sid>` +10 % 2 dni „boje o stanicu“ | – |
| Hráči | žiadna strata itemov (`disableDeathDrops`), smrť podľa vanilla pravidiel | – |
| Deník | `assault.lost` (s = 3) | `assault.retreated` (s = 2) |

### 6.3 Reakcie ostatných frakcií (čitateľné, po povahe)

Každá frakcia G ≠ F dostane v dennom kroku po výsledku **jeden** vstup podľa vzťahu a povahy (`personality`, v1.0; kým je `null`, platí stĺpec „bez povahy“). Vstup je riadok v Deníku `faction.co_assault_reaction` s dôvodom a v paneli frakcie.

| Vzťah G k udalosti | bez povahy (pred v1.0) | Aggressor | Defender | Trader | Isolationist | Opportunist |
|---|---|---|---|---|---|---|
| G je vo vojne s F (FIS) | reputácia +50 (`assault_enemy_of_enemy`), krivda −0,10 | ako bez povahy | ako bez povahy | +30 | +20 | +80 a C4 ponuka aliancie je hneď oprávnená |
| G má stanicu do `neighbour_distance` | krivda +0,10 („agresia v susedstve“) | +0,15 („výzva“) | +0,20 („kto je ďalší?“) | +0,10 a C8 clo od krivdy 0,20 (nie 0,30) | **strach**: krivda +0, `ratio` G voči firme × 0,8 na 14 dní (skôr C3 SUBMIT/WITHDRAW) | +0,05; ak `ratio < 0,7`, C3 SUBMIT ponuka (rešpekt) |
| ostatné | nič | nič | nič | nič | nič | nič |
| pád hlavnej stanice F | všetky: riadok v Deníku „Apex stratil hlavnú stanicu“; frakcie vo vojne s F agresia +1 (cítia slabosť) | | | | | |

Poznámka: ak G splní viac riadkov, platí prvý (poradie tabuľky). Strop `max_reaction_events` 6 za útok, zvyšok sa zlúči do jedného riadku „ďalšie 3 frakcie sú znepokojené“.

### 6.4 Prehľad cien

| Riadok | Vrstva | Kto ho vidí |
|---|---|---|
| `reason.assault_battle` „+20 % boje o stanicu“ (výhra) / „+10 %“ (prehra) | regional event (hook-inbox) | všetci na stanici |
| `reason.assault_unrest` „+5 % nepokoje po obsadení“ | regional event, kým U ≥ 50 | všetci na stanici |
| `reason.power_blockade` / „+30 % blokáda Apex“ | existujúce C2/C6 (`player-power.md` 8.4) | všetci |
| Úhlavný nepriateľ u F | existujúce odmietnutie obchodu na staniciach F (`faction-reputation.md` 3.3) | členovia |

---

## 7. UI

### 7.1 Panel „Útok na stanicu“ (`sb2_assault_pane`, mockup obrazovka A)

Otvára sa z terminálu `sb2_market` (nová záložka **Útok**, iba ak je mocnosť zapnutá), z veliteľského pultu (Územie → stanica → Zaútočiť, od P2) a voliteľne tlačidlom v okne obchodníka cez F15 (ak F15 podporí viac tlačidiel; inak odkaz z panela zmlúv). Obsah:

1. **Hlavička:** stanica, tier, rola, vlastník s vplyvom, hlavná áno/nie.
2. **Podmienky:** zoznam P1–P11 s ✓/✗ a dôvodom (4.1).
3. **Sila obrany:** riadky 5.1 a výsledok `D`; pod ním boj: vlny × rozpočet (s co-op rozsahom), posádka bodu, čas držania, limit, veliteľ áno/nie.
4. **Žoldnieri:** výber 0–4 s cenou.
5. **Očakávané následky** (dva stĺpce Výhra / Prehra): reputácia, vojna, okupácia (U0, odhad dní s posádkou 0/1/2/3), ceny, reakcie okolia (konkrétne frakcie z 6.3 s krivdou), cooldown.
6. **Porovnanie s cestou vplyvu** (sekcia 10) pre túto stanicu: „Pokojne: ~8 dní, ~120 000 px, bez vojny.“
7. **Vyhlásenie vojny** (iba ak P11 ✗): červený blok s efektmi 4.2.
8. **Cena spolu** a tlačidlo **Zaútočiť** (dvojité potvrdenie pri vyhlásení vojny). Náhľad má `seq`; ak sa `D` medzi náhľadom a potvrdením zmení o viac ako 0,5 alebo podmienka spadne, host vráti nový náhľad (`odds_changed`) a nič nestrhne (vzor `orderIssue`).

### 7.2 HUD boja (mockup obrazovka B)

Vlna X/Y, pruh riadiaceho centra (so stavom volné/sporné/obsadzujete/stratené), počet obrancov, spojenci (žoldnieri, flotila), hráči v instancii, odpočet limitu, riadok „Ak všetci odídete: šanca N %“, tlačidlo Ústup (dvojklik). Nad bodom prstenec priebehu s F63 (inak iba HUD).

### 7.3 Výsledok (mockup obrazovka C)

Výhra: „Stanica obsadená“, meter nepokojov s predpoveďou po dňoch pre úroveň posádky 0–3, voľba posádky, reakcie frakcií (riadky 6.3), reputácia, vojna, cenové riadky. Prehra: straty, posmelená frakcia, cooldown, čo by pomohlo nabudúce (blokáda flotilou, gang rozbitý, vplyv).

### 7.4 Okupácia v Území a na mape

Územie: stav „OKUPOVANÁ d.151 · nepokoje 46 ↓8/deň · posádka 2 (640 px/deň) · vzbura zajtra 0 %“. Mapa (vrstva Frakce): systém vo farbe firmy so šrafou okupácie (vzor šachovnice sporného územia), tooltip s U.

### 7.5 Deník (mockup obrazovka D)

| `t` | `s` | `p` | Príčiny `c` |
|---|---|---|---|
| `assault.war_declared` | 3 | `station`, `faction`, `player` | – |
| `assault.started` | 2 | `station`, `faction`, `d`, `waves`, `mercs`, `player` | `assault.war_declared` alebo posledná C-akcia F proti firme |
| `assault.won` / `assault.lost` / `assault.retreated` | 3 / 3 / 2 | `station`, `faction`, `mode` (`live`/`abstract`), `hold`, `players` | `assault.started` |
| `assault.occupation_started` / `assault.occupation_ended` | 2 / 2 | `station`, `u` / `days` | `assault.won` |
| `assault.revolt_crushed` / `assault.revolt_succeeded` | 2 / 3 | `station`, `u`, `p_hold` | `assault.occupation_started` |
| `assault.counter_declared` / `assault.counter_repelled` / `assault.counter_succeeded` | 3 / 3 / 3 | `station`, `faction`, `due` | `assault.won` |
| `faction.co_assault_reaction` | 2 | `faction`, `kind` (`enemy_of_enemy`, `alarm`, `challenge`, `fear`, `respect`), `grievance?`, `rep?` | `assault.won` / `assault.lost` |

Reťaz z mockupu (fiktívne):

```
d.148  faction.co_tariff          Apex zaviedol clo proti firme (krivda 0,34)
d.150  assault.war_declared       Hviezdny prach vyhlásil vojnu Apexu (Beta)            ← útok na Fenrir Hub
d.150  assault.started            Útok na Fenrir Hub: 5 vĺn, 2 žoldnieri (Beta, Gamma)   ← war_declared
d.150  assault.won                Fenrir Hub dobytý (naživo, 2 hráči)                    ← started
d.150  assault.occupation_started Okupácia Fenrir Hub, nepokoje 54                        ← won
d.151  faction.co_assault_reaction Florani: nepriateľ nášho nepriateľa (+50)              ← won
d.151  faction.co_assault_reaction Hylotl: agresia v susedstve (krivda +0,10)             ← won
d.151  faction.co_blockade        Apex blokuje Fenrir Hub                                 ← won (co_war)
d.152  (cena)                     titánová ruda +30 % „blokáda Apex“; +5 % „nepokoje po obsadení“
d.155  assault.occupation_ended   Okupácia Fenrir Hub skončila po 5 dňoch                  ← occupation_started
```

Strop: útok zapíše najviac 10 udalostí s `s ≥ 2` za deň (spoločný s `max_power_events_per_day`).

---

## 8. Dátový model

Všetko so `schema_version`, migrácie cez `sb2_migrations` so zálohou; chyba schémy = fail-closed (útoky vypnuté, banner v paneli, zvyšok modu beží, jasná správa v logu).

### 8.1 Config `mod/configs/sb2_assault.config` (schema 1)

```json
{
  "schema_version": 1,
  "enabled": true,
  "preconditions": {
    "untakeable_tags": ["peacekeeper"],
    "home_capital_min_tier": "concern",
    "min_days_between_assaults": 3, "max_active_assaults": 1,
    "station_cooldown_days": { "won": 14, "lost": 14, "retreat": 10 },
    "faction_cooldown_days": 5,
    "hostile_rep_max": -300
  },
  "war_declaration": { "grievance_min": 0.80, "rep_set": -300, "neighbour_grievance": 0.05 },
  "defence": {
    "base": 2.0, "per_tier": 1.5, "per_influence": 6.0, "per_aggression": 0.5,
    "capital_mult": 1.3, "role_mult": { "tradehub": 1.1 },
    "war_mult": 0.85, "blockade_per_day": 0.07, "blockade_floor": 0.65,
    "emboldened_mult": 1.15, "emboldened_days": 14,
    "gang_base": 2.0, "gang_per_strength": 6.0, "gang_share": 0.5
  },
  "battle": {
    "instance": "sb2_enc_assault", "briefing_seconds": 30,
    "waves_min": 3, "waves_max": 6, "waves_per_d": 0.25, "budget_base": 3, "budget_per_d": 0.2,
    "coop_scale": 0.5, "alive_cap": 12, "alive_cap_per_player": 2, "alive_cap_max": 20,
    "wave_interval_seconds": 90, "point_radius": 8, "point_garrison_base": 2,
    "hold_base_seconds": 150, "hold_per_tier_seconds": 15, "hold_decay_ratio": 0.5,
    "time_base_seconds": 600, "time_per_tier_seconds": 60,
    "join_close_hold": 0.75, "commander_min_d": 12,
    "rejoin_grace_seconds": 180, "heartbeat_seconds": 10, "heartbeat_timeout": 25,
    "min_presence_seconds": 60, "gang_wave_share": 0.3
  },
  "cost": { "px_per_tier": 1500, "merc_px": 1200, "merc_max": 4, "merc_s": 1.5 },
  "abstract": { "hold_weight": 8.0, "k": 3.0, "p_min": 0.05, "p_max": 0.95 },
  "outcome": {
    "seize_share": 0.5, "rep_won": -1000, "rep_lost": -200, "rep_retreat": -100,
    "battle_price": { "won": [0.20, 3], "lost": [0.10, 2] },
    "lost": { "aggression": 1, "owner_influence": 0.03, "co_influence": -0.05, "grievance": 0.10 },
    "retreat": { "aggression": 1, "co_influence": -0.02, "grievance": 0.05 }
  },
  "occupation": {
    "u_base": 30, "u_per_influence": 50, "u_capital": 10, "unrest_end": 20,
    "decay": 4, "per_garrison": 5, "guard_ok": 6, "per_co_influence": 10,
    "co_war": 6, "blockade": 4, "per_tariff_step": 2, "hired_gang": 3,
    "garrison_px_per_tier": 80, "garrison_max": 3,
    "occupation_influence_per_level": 0.005, "occupation_influence_cap": 0.015,
    "unrest_price_min": 50, "unrest_price": 0.05,
    "revolt_min": 60, "revolt_div": 80, "revolt_p_max": 0.5, "revolt_garrison_s": 4,
    "revolt_crushed_u": -15, "revolt_owner_influence": 0.20, "revolt_co_influence": -0.10
  },
  "counter": { "enabled": false, "warning_days": 2, "ratio_min": 0.5, "strength_share": 0.6, "repelled_u": -20 },
  "reactions": {
    "enemy_rep": { "none": 50, "aggressor": 50, "defender": 50, "trader": 30, "isolationist": 20, "opportunist": 80 },
    "enemy_grievance": -0.10,
    "neighbour_grievance": { "none": 0.10, "aggressor": 0.15, "defender": 0.20, "trader": 0.10, "isolationist": 0.0, "opportunist": 0.05 },
    "fear_ratio_mult": 0.8, "fear_days": 14, "trader_tariff_grievance": 0.20, "max_reaction_events": 6
  }
}
```

Validácia: všetky `*_mult` > 0, `waves_min ≤ waves_max ≤ 6`, `alive_cap_max ≤ 24` (ako nájazdy), `revolt_p_max ≤ 0,5`, `seize_share ∈ [0, 0,8]`, reputácie v [−1000, 0]. Neplatný config = útoky vypnuté s jasnou chybou.

### 8.2 Universe stav `sb2_assault_state` (schema 1, samostatný kľúč v mod storage)

```json
{
  "schema_version": 1,
  "active": {
    "id": "as_12", "station_id": "fenrir_hub", "faction": "apex", "initiator": "<uuid>",
    "state": "running", "declared_war": true, "day": 150, "started_clock": 3121.5,
    "uuid": "9f…", "token": "t_…", "level": 4,
    "spec": { "d": 10.5, "rows": [["tier", 8.0], ["influence", 2.9], ["aggression", 1.5], ["war", 0.85]],
              "waves": 5, "budget": 5, "point_garrison": 4, "hold_s": 210, "limit_s": 840,
              "commander": false, "mercs": 2, "races": ["apex"], "gang": null, "fleet_allies": 0 },
    "progress": { "wave": 3, "cleared": 2, "hold": 0.62, "players": ["<uuid>", "<uuid>"], "mercs_alive": 2,
                  "last_heartbeat": 3420.0, "empty_since": null },
    "checkins": { "<uuid>": { "first": 3125.0, "presence_s": 280 } },
    "cost_paid": 8400, "op_id": "op_77"
  },
  "occupations": {
    "fenrir_hub": { "since": 150, "from_faction": "apex", "u": 45.6, "garrison": 2,
                    "u_log": [[150, 54.0, []], [151, 45.6, [["decay", -4], ["garrison", -10], ["co", -4.4], ["co_war", 6], ["blockade", 4]]]],
                    "revolt_last": null, "counter": null }
  },
  "cooldowns": { "stations": { "kepler_02": 161 }, "factions": { "apex": 155 }, "galaxy_next_day": 153 },
  "emboldened": { "kepler_02": { "faction": "floran", "until": 161 } },
  "fear": { "hylotl": 165 },
  "history": [ { "id": "as_11", "station_id": "kepler_02", "faction": "floran", "day": 147, "result": "lost", "mode": "live" } ],
  "results_seen": ["r_as_11_…"],
  "pending_external": [ { "id": "assault:as_12:seize", "station_id": "fenrir_hub", "deltas": [["apex", -0.24], ["@co", 0.24]] } ],
  "migration_history": []
}
```

Stavy `active.state`: `preparing` (záznam vytvorený, čaká check-in, `prepare_timeout_seconds` 300) → `running` → `resolved_live` | `resolved_abstract` | `retreated` | `expired` (nikto neprišiel: ako ústup bez reputačnej zmeny navyše, cena prepadá) → záznam sa presunie do `history` (kruh 20).

### 8.3 Aditívne polia (bez bumpu schémy)

| Miesto | Pole |
|---|---|
| `sb2_power_state.stations[sid]` | `status` pribudne hodnota `occupied`; `acquired = "force" \| "influence"` |
| `sb2_power_state.stance[F].cooldowns` | `counter` (deň) |
| `sb2_factions.config` | voliteľné `capital_station` |
| `sb2_reputation.config:sources` | `assault_declared`, `assault_won`, `assault_lost`, `assault_retreat`, `assault_enemy_of_enemy` |
| `sb2_event_types.config` | blok `// assault` (7.5) |
| kniha firmy | typy `assault_cost`, `assault_mercs`, `garrison` |
| `sb2_power` stable API | `ownerOf(sid)`, `markOccupied(ps, sid, day, from)`, `endOccupation(ps, sid, day)`, `loseStation(ps, sid, day, reason)` |
| `sb2_wave_core` | mód `hold` (držanie bodu namiesto integrity) a zámena strán pre `defend` |

### 8.4 Stavový automat

```
idle ──Štart (náhľad ok, cena zaplatená, flush)──► preparing
preparing ──prvý check-in──► running
preparing ──300 s bez check-inu──► expired (cena prepadá)
running ──hold = 1──► won ──► occupied
running ──limit vypršal──► lost
running ──Ústup──► retreated
running ──0 hráčov──► empty ──návrat do 180 s──► running
                       empty ──po 180 s──► abstraktný hod ──► won | lost
lost | retreated | expired ──► cooldown ──► idle

occupied ──U ≤ 20──► owned (upevnenie 5 dní, potom pravidlá player-power 5.1)
occupied ──vzbura / protiútok neudržaný, obliehanie 10 dní──► stanica späť F
```

### 8.5 Správy (protokol `v = 1`, prefix `sb2.universe.assault*`)

| Správa | Kto → kto | Odpoveď |
|---|---|---|
| `assaultPreview { station_id, mercs }` | pane → host | `{ ok, pre = [[id, ok, reason?]], defence = { d, rows }, battle, cost, consequences, peaceful, war_declaration?, seq }` (bez zmeny stavu) |
| `assaultStart { v, op_id, station_id, mercs, preview_seq, confirm_war }` | člen → host | `{ ok, assault_id, warp, token }` / `reason = odds_changed|precondition|insufficient|busy|politics|confirm_war` |
| `assaultCheckin { uuid }` | klient v instancii → host | `{ ok, spec, token, resume? }` / `reason = finished|not_member|wrong_system` |
| `assaultProgress { v, assault_id, token, wave, cleared, hold, players, mercs_alive, empty? }` | director → host | – (heartbeat) |
| `assaultResult { v, assault_id, token, result_id, outcome, hold, waves_cleared, waves_total, participants, mercs_alive }` | director → host | dedupe `result_id`, prvý vyhráva |
| `assaultRetreat { v, op_id, assault_id }` | člen v instancii → host | `{ ok }` |
| `assaultGarrison { v, op_id, station_id, level }` | člen → host | `{ ok, px_per_day }` |
| `assaultStatus {}` | pane → host | `{ ok, active?, occupations, cooldowns }` |

Autor operácie zo spojenia (F41). Platby sú riadky knihy na hoste, klient nepohybuje pixelmi.

### 8.6 Poradie v dennom kroku (doplnok `player-power.md` 16.7)

- **2c `sb2_assault.preFaction`** (po `sb2_power.preFaction`): externals útoku (`seize`, prehra, vzbura, protiútok), cenové eventy `assault_*` a `unrest_*` do hook-inboxu, vstup `occupation` do zdrojov vplyvu firmy.
- **3b `sb2_assault.afterFaction`** (po `sb2_power.afterFaction`, lebo číta nové `co_war` a blokády): nepokoje, vzbura, koniec okupácie, protiútok (A1), reakcie frakcií (vstupy krivdy cez API mocnosti), posádka do knihy, Deník, zrkadlo, uzavretie `running` záznamu bez heartbeatu dlhšie ako `heartbeat_timeout` + grace (pád hosta).

### 8.7 Zrkadlo (F4) kľúč `as` (≤ 400 B)

`{ a = [id, sid, state, wave, waves, hold, clock_end, players_n] | null, oc = [[sid, u, garrison, p_revolt]] }`, throttle 10 s; počas `running` 2 s iba pre `a` (HUD číta z directora priamo, zrkadlo je pre ostatných členov a mapu).

### 8.8 Úložisko

`sb2_assault_state` ≤ 16 KiB (aktívny útok ~2 KB, okupácie ≤ 8 × ~600 B, história 20 × ~120 B). Pri strope sa orezáva história a `u_log` (7 dní), nikdy okupácie ani aktívny útok.

### 8.9 i18n

`assault.*` (panel, podmienky `assault.pre.*`, riadky obrany `assault.def.*`, boj, HUD, výsledok, okupácia, chyby), `event.assault.*`, `event.faction.co_assault_reaction.*`, `reason.assault_battle`, `reason.assault_unrest`, `rep.src.assault_*`, `ledger.type.assault_cost|assault_mercs|garrison`, `power.src.occupation`, `faction.co_rule.counter_assault`, `presence.guard.assault_lost`, `presence.crew.occupation` vo všetkých troch balíkoch (en, sk, cs); existujúci test kontroluje zhodu kľúčov a placeholderov. Statické texty objektov (`sb2_control_point`) v angličtine v JSON, čeština cestou prekladovej tabuľky (`content-v05.md` 3.11).

---

## 9. Ochrana proti zneužitiu

| Zneužitie | Ochrana |
|---|---|
| **Save-scumming (SP):** uložiť, zaútočiť, pri prehre vypnúť hru | cena sa strhne a záznam `preparing` sa **flushne** (`root.flushModStorage`, F34) pred warpom; mod storage nie je súčasť savu hráča, takže návrat k staršiemu `player` savu útok nevráti; zabitie procesu počas boja = pri ďalšom štarte hosta `running` bez heartbeatu → abstraktné dokončenie s posledným progressom (5.7). Ručná obnova zálohy priečinka storage je mimo rozsahu (ako každá úprava savu) |
| **Odchod zo sveta**, keď sa darí zle | abstraktné dokončenie s aktuálnym stavom (5.7): odchod nezachráni ani nepokazí nič navyše; HUD ukazuje tú šancu vopred |
| Odchod a návrat kvôli resetu vlny | vyčistené vlny sa neopakujú, `hold` ostáva, rozbehnutá vlna sa začne znova s plným rozpočtom (nie menším) |
| **Výmena hostiteľa v co-ope** | galaxia (mod storage) je na stroji hostiteľa; iný hostiteľ = iná galaxia, útok sa nedá „preniesť“. Ak hostiteľ odíde počas boja, instancia zanikne a jeho ďalší štart uzavrie útok abstraktne. Klient bez tokenu nevie poslať výsledok |
| Opakovaný vstup / farmenie veliteľa | jedna instancia = jeden výsledok (dedupe `result_id`); po výsledku prázdna scéna; `dropPools: []` okrem veliteľa; cooldowny stanice a galaxie |
| „Pribehnúť a držať“ | posádka bodu pri štarte, držanie iba bez obrancov v okruhu, vlny pokračujú až do výhry, zúfalý protiúder od 75 % |
| Kempovanie za žoldniermi | žoldnieri nedržia bod; bod drží iba hráč |
| Zámerne menšia vlna (skrytý co-op hráč) | škálovanie pri štarte každej vlny podľa prítomných v instancii |
| Stavanie turretov a opevnení v instancii | `protected` dungeon: nedá sa ťažiť ani klásť (vanilla ochrana dungeonu); hráčske deploy-turrety (items) fungujú ako vanilla, sú súčasť výbavy |
| Lacné útoky na slabé stanice kvôli reputácii iných frakcií (`enemy_of_enemy`) | reakcie sa aplikujú až pri `won`, jedna za útok a frakciu; cooldown galaxie 3 dni; výhra stojí vojnu a Úhlavného nepriateľa |
| Útok na vlastnú domovskú frakciu hneď na začiatku | P5 (hlavná stanica chránená do Koncernu) |
| Dvojitý štart z dvoch klientov | `op_id` dedupe a `max_active_assaults` 1 na hoste (sekvenčné spracovanie) |
| Falošný výsledok | token, tvar a stropy (`hold` 0–1, vlny ≤ `waves_total`, účastníci ⊆ check-iny, čas ≥ `hold_seconds`) |
| Účasť na poslednú chvíľu | účastník = check-in pred `join_close_hold` a ≥ 60 s prítomnosti |

---

## 10. Pokojná cesta vs. útok (prepočet, Fenrir Hub tier 4, firma na štarte 20 %, Apex 48 %)

| | Pokojne (vplyv, `player-power.md` 4–5) | Silou (tento doc) |
|---|---|---|
| Čas do vlastníctva | ~8 ekonomických dní (~4 h, 2 večery): obchod a zmluvy ~+2,5 %/deň, investícia do stropu 3 %/deň, + 2 dni náskoku | **1 večer** (príprava + boj ~15 min) |
| Pixely | investícia ~120 000 px (≈ 18 p. b. pri strope 3 %/deň × ~6 800 px) alebo nič (iba obchod, ~12–14 dní) | 6 000 výsadok + 2 400 žoldnieri + posádka ~3 200 (5 dní) ≈ **11 600 px** |
| Reputácia u vlastníka | bez zmeny | **−1000** (Úhlavný nepriateľ: odmietnutie obchodu na všetkých staniciach Apexu) |
| Vojna | nie; krivda +0,30 (prevzatie) → typicky clo C8 | **áno** (`co_war` až 20 dní): blokáda stanice +30 %, riziko `co_war` na trasách, nepriateľstvo nájazdov |
| Stabilita po prevzatí | upevnenie 5 dní, potom pravidlá vplyvu | okupácia 5 dní s posádkou (bez nej vzbura), potom upevnenie 5 dní a **rovnaké pravidlá vplyvu** (firma 44 % po prevode: tesne nad prahom straty 40 %) |
| Príjem prvý týždeň | plný (~690 px/deň) | × (1 − U/100): ~270–550 px/deň, mínus posádka 640 px/deň → **záporný** |
| Okolie | krivda iba bývalého vlastníka | susedia krivda +0,10–0,20, nepriatelia Apexu +50 reputácie, izolacionisti ustupujú |
| Riziko zlyhania | žiadne (iba pomalosť) | prehra: cena prepadá, Apex posmelený (+15 % obrana 14 dní), vplyv firmy −5 % |

**Záver pre kartu:** silou je rádovo rýchlejšie (1 večer proti 2 večerom a viac) a ~10× lacnejšie v pixeloch, ale stojí obchod s celou frakciou a vojnu a bez vplyvu sa stanica po okupácii stratí. Najsilnejšia kombinácia (zámer): nabrať vplyv 30–40 %, potom útok (menší odpor, nižšie U0, stabilita po okupácii), alebo blokáda flotilou pred útokom (A1). Panel ukazuje pre konkrétnu stanicu oba stĺpce (7.1 bod 6).

---

## 11. Výkon (< 1 ms)

| Miesto | Frekvencia | Cena (odhad) |
|---|---|---|
| Náhľad (`assaultPreview`) | na požiadanie | O(1) + čítanie stavu: < 0,2 ms |
| Denný krok 2c/3b | raz za deň | O(okupácie ≤ 8 + frakcie ≤ 10) ≈ < 0,3 ms (porovnaj fázy denného kroku v `performance-baseline.md` 7) |
| Director | `scriptDelta` 10 (6×/s), držanie a heartbeat 1 Hz | filter živých (≤ 20), 1 `entityQuery` v `point_radius` za sekundu; spawn 1 / 0,5 s: rovnaký rád ako nájazdy (`raids.md` 11) |
| Obrancovia | vanilla NPC AI | strop 20 živých (tvrdý, validovaný ≤ 24) |
| `sb2_control_point` | bez `update` (stav posiela director pri zmene) | ~0 |
| Zrkadlo `as` | pri zmene, throttle 10 s (2 s počas boja) | ≤ 400 B |
| Úložisko | flush pri štarte a výsledku + denný flush | ≤ 16 KiB |

Nič nebeží per frame mimo instancie boja. Ak F18 (`/sb2 perf`) ukáže director nad 1 ms, znižuje sa `alive_cap` v configu.

---

## 12. Edge cases a zlyhania (no silent failures)

| Situácia | Správanie |
|---|---|
| Config neplatný | útoky vypnuté, banner v paneli „Útoky vypnuté: chyba configu (pole X)“, log raz |
| Schéma stavu neznáma / migrácia zlyhala | fail-closed (útoky a okupácie zmrazené, žiadny zápis), záloha `*.bak`, jasná chyba v logu a paneli |
| Instance world `sb2_enc_assault` chýba (patch sa neuplatnil, R7a) | Štart neaktívny s dôvodom `unavailable`; kontrola pri `init` hosta (`root.assetExists` dungeonu) |
| Director zanikol (pád hosta, zatvorená instancia) | bez heartbeatu `heartbeat_timeout` + grace → abstraktné dokončenie, `assault.won/lost` s `mode = abstract` |
| Výsledok príde po dennom kroku | platí (útok nie je viazaný na deň); efekty 2c/3b sa aplikujú v ďalšom kroku |
| Dva výsledky (director + fallback) | dedupe `result_id`, prvý vyhráva, druhý `duplicate` (info log) |
| Stanica počas útoku zmení vlastníka (FIS denný krok, iná frakcia ju prebrala) | útok dobehne; pri výhre sa `seize` urobí proti **aktuálnemu** vlastníkovi, reputácia padá u frakcie, s ktorou hráč bojoval (zo `spec`), Deník to povie („Apex stratil Fenrir medzičasom v prospech Hylotlov“) |
| Stanica zmizne z registra (svet zmazaný, strop auto-staníc) | okupácia sa ukončí s udalosťou `assault.occupation_ended` dôvod `station_gone`, posádka prestane účtovať |
| Firma nemá na posádku | zaplatí sa, čo sa dá; nezaplatená úroveň klesne o 1 s hlásením (nikdy ticho), U sa prepočíta |
| Frakcia F zmizne z configu | okupácia pokračuje bez protiútoku; `from_faction` ostane ako text; log warn raz |
| FIS external zlyhá (idempotencia) | `pending_external` s id `assault:<id>:<kind>`, opakuje sa v ďalšom kroku; `external_applied` FIS zabráni dvojitému prevodu |
| Hráč zomrie v instancii | vanilla respawn na lodi, bez straty itemov, návrat podľa 3.3 |
| Všetci zomrú naraz | nie je to prehra; `hold` klesá, kým niekto nepríde, limit beží |
| Odstránenie modu | instancia je dočasná (`tempWorldDeleteTime`), svet stanice nebol zmenený; objekty `sb2_*` v našej instancii zaniknú s ňou; F56/F50 chránia ostatné svety |

---

## 13. Engine (návrh riadkov pre `docs/engine-fork.md` sekciu 3; doc sa tu needituje)

**A0–A2 nepotrebujú novú zmenu enginu.** Stav je v mod storage (F34), správy cez universe host (F2), zrkadlo F4, boj je JSON instance world + stagehand (vzor eskorty B), smrť veliteľa F12 a boss bar F11 už existujú. Voliteľne sa použijú existujúce návrhy: F51 (rádio s tlačidlom „Pripojiť sa“), F62 (spoľahlivá evakuácia po konci), F63 (prstenec priebehu nad riadiacim bodom), F10 (filter ochrany dlaždíc, ak by boj raz bežal na našom svete), F33 (cielená nepriateľskosť pri boji na našej stanici v co-ope), F20 (štít stanice ako modifikátor obrany, A3).

Najvyššie obsadené číslo pri písaní: F63 (`docs/orbital-events.md`); nové riadky od **F64**.

| # | Funkcia | Prečo Lua nestačí | Náročnosť (odhad) | Upstream | Fáza |
|---|---|---|---|---|---|
| F64 | Dočasné uspatie entít sveta: `world.setEntitiesDormant(ids, bool)` (entity nevykonávajú skript ani AI, nie sú cieľom a nekreslia sa; neukladá sa do sektora, po reštarte sveta sú bdelé) | boj na **našej** stanici `sb2_station_*` (A3) by mal na čas boja skryť obchodníkov a úradníkov bez ich zabitia alebo despawnu; prezentačné NPC sa dajú despawnovať Lua, ale vanilla/FU obchodníci v našom dungeone a ich stav (inventár, `storage`) nie | M | možno | A3, voliteľné (bez neho A3 iba s prezentačnými NPC, obchodníci v zamknutej hale) |
| F65 | Zóna s počtom entít podľa tímu bez Lua dotazu: `world.watchRegion(rect, { teams })` → callback pri zmene počtu (hráči/obrancovia) | 1 Hz `entityQuery` v Lua stačí (≤ 20 NPC); zmysel má iba pri viacerých bodoch naraz (A3: dva až tri body) | S | možno | A3, **iba ak** meranie F18 ukáže director nad 0,5 ms |

Test riadkov: F64 gtest uspatia a prebudenia (entita nepohne, nie je v `entityQuery` cieľoch, po prebudení pokračuje s pôvodným `storage`; reštart sveta = bdelá) + in-game: útok na našu stanicu, obchodník po boji predáva rovnaký sortiment. F65 gtest callbacku pri vstupe a výstupe entity daného tímu + porovnanie času s Lua dotazom.

**Zamietnuté:** snapshot a návrat sveta cudzej stanice po boji (boj priamo na FU/vanilla stanici). Veľký zásah do ukladania svetov, riziko savu (P0) a stále by zabíjal vanilla NPC počas boja; instancia dáva ten istý herný efekt bez rizika.

---

## 14. Fázy

| Fáza | Verzia | Obsah | Závislosti |
|---|---|---|---|
| **A0 – „Útok“** (minimálne hrateľné, hneď po P1) | v1.0 | podmienky P1–P11, vyhlásenie vojny, sila obrany s riadkami, panel v termináli, cena a žoldnieri, instancia `sb2_enc_assault` s jednou generickou šablónou `sb2_assault_ring`, `sb2_assault_director` nad `sb2_wave_core` (mód `hold`), obrancovia (raider typy alebo minimálna sada `sb2_defender_*`), veliteľ, HUD, odchod a abstraktné dokončenie, ústup, výhra → okupácia (U, posádka, vzbura abstraktne, koniec okupácie), prehra a posmelenie, reputácia, reakcie frakcií (stĺpec „bez povahy“), ceny, Deník, zrkadlo `as`, anti-exploit | Player Power P0+P1 (`@co`, `co_war`, krivda, C-pravidlá, kniha), reputácia 05 (kód), Event Log, F2/F4/F34; `sb2_wave_core` z eskorty B0 alebo nájazdov B (čo bude skôr; ak ani jedno, A0 ho napíše podľa `convoy-escort-b.md` 9); `sb2_raider_*` z nájazdov B voliteľne |
| **A1 – „Obliehanie“** (s P2) | v1.0 | blokáda flotilou znižuje `D`, flotila ako spojenci v boji a v abstraktnom `A`, Stráž znižuje U a pomáha pri vzbure, protiútok C2a abstraktne, veliteľský pult ako vstup, reakcie podľa povahy (v1.0 personality), mapa: šrafa okupácie | A0, P2, personality (v1.0) |
| **A2 – „Obrana okupácie naživo“** | v1.0+ | „Pripojiť sa“ k vzbure a protiútoku (instancia v móde `defend`, nájazd v obrátenom smere), šablóny podľa roly stanice (baňa, huta, továreň, uzol), obranné turrety stanice, ktoré sa dajú vyradiť, gang ako tretia strana v boji | A1, nájazdy B, gangy 27 |
| **A3 – „Naša stanica“** | v2.0 | boj priamo na našom svete `sb2_station_*` (bojový režim prezentácie, F64 voliteľne), viac riadiacich bodov, štít stanice F20 ako modifikátor, vonkajšia fáza vo vesmírnom combate (ak existuje) | A2, obsah C2, F20, Tactical Space Combat |

A0 je úplná hra: útok, výsledok a okupácia fungujú aj bez flotily a bez živej obrany okupácie. Brzda z `CLAUDE.md` platí: kód až po P1 v hre.

**Sondy pred A0 (in-game, lokálne):** S-A1 check-in z instancie a spawn directora (ak eskorta B0 už overila, preskočiť); S-A2 `protected` dungeon zabráni kladeniu objektov hráčom aj v instancii; S-A3 `sb2_raid_advance` s cieľom = bod (obrancovia sa zhromaždia pri bode, nezaseknú sa na dverách); S-A4 `root.flushModStorage` po štarte + zabitie procesu → záznam prežije.

---

## 15. Otvorené otázky pre autora (s navrhnutou odpoveďou)

| # | Otázka | Návrh |
|---|---|---|
| 1 | Bojovať na skutočnom svete stanice, alebo v osobitnej instancii? | **instancia `sb2_enc_assault`** (3.1): žiadny zásah do FU/vanilla svetov a obchodníkov, jedna šablóna pre všetky stanice; boj na našej stanici až A3 |
| 2 | Musí byť firma vo vojne alebo Nepriateľ, aby mohla útočiť? | nie; útok je dovolený vždy, ale bez vojny/Nepriateľa je to **vyhlásenie vojny** s vypísanými následkami a dvojitým potvrdením (4.2) |
| 3 | Ochrana začiatku hry? | hlavná stanica domovskej frakcie (rasa ktoréhokoľvek aktívneho člena) chránená do úrovne **Koncern**; ostatné stanice domovskej frakcie napadnuteľné (aj „prvá planéta pod Ľuďmi“, ak nie je hlavná) |
| 4 | Sila obrany: `2 + 1,5 × tier + 6 × vplyv + 0,5 × agresia` s násobkami (hlavná 1,3, vojna 0,85, blokáda do 0,65, posmelenie 1,15) a gangom? | áno ako prvý odhad; kalibrovať tak, aby sólo hráč s výbavou tieru systému a 2 žoldniermi vyhral stanicu tier 4 bez gangu v ~70 % pokusov |
| 5 | Podmienka výhry: držať riadiaci bod N sekúnd (150 + 15 × tier), alebo poraziť všetky vlny? | **držať bod**; vlny prichádzajú, kým bod nie je váš; zúfalý protiúder od 75 %; žoldnieri bod nedržia |
| 6 | Cena: 1 500 px × tier výsadok + 1 200 px za žoldniera, bez vrátenia? | áno; zámerne lacnejšie v pixeloch ako investícia, drahšie v reputácii a stabilite (sekcia 10) |
| 7 | Výhra: vlastníctvo hneď, prevod 50 % vplyvu vlastníka na firmu, reputácia −1000 (dno)? | áno; vlastníctvo hneď (UI, obchodník), FIS v najbližšom dennom kroku; reputácia na dno u frakcie, s ktorou hráč bojoval |
| 8 | Okupácia: nepokoje 30 + 50 × vplyv bývalého vlastníka, koniec pri ≤ 20, posádka 80 px × tier za úroveň a deň, vzbura od 60? | áno; s posádkou 2 typicky ~5 dní, bez posádky nepokoje rastú a prichádza vzbura (predvídateľne, s percentom na zajtra) |
| 9 | Ako ďaleko ísť s reakciami ostatných frakcií pred v1.0 personalitami? | pred v1.0 stĺpec „bez povahy“ (nepriatelia vlastníka +50 reputácie, susedia krivda +0,10); povahy od A1; strop 6 riadkov za útok |
| 10 | Odchod všetkých hráčov: abstraktné dokončenie so šancou z `hold`, žoldnierov a zvyšných vĺn, alebo automatická prehra? | **abstraktné dokončenie** (vzor nájazdov): šanca je stále v HUD; navyše tlačidlo Ústup pre vedomý koniec s menšou stratou |
| 11 | Môže sa pridať hosť, ktorý nie je člen firmy? | áno ako dobrovoľník: bojuje, reputácia u vlastníka mu klesá rovnako, nie je účastník pre zdroje firmy |
| 12 | Kto smie spustiť útok v co-ope? | ktorýkoľvek člen podľa `politics_by` (default `members`) s dvojitým potvrdením a oznámením všetkým (ako vojna/blokáda v `player-power.md` 15) |
| 13 | Peacekeeper stanice ako ciele? | nie (default `untakeable_tags: ["peacekeeper"]`); sú to centrá vanilla bounty a „mierové“ stanice, útok na ne by pôsobil proti fikcii; config to dovolí zmeniť |
| 14 | Protiútok frakcie na okupovanú stanicu: od A0 alebo až s flotilou? | **A1** (vypnutý v A0 cez `counter.enabled = false`); v A0 stačí vzbura a obliehanie `player-power.md` 5.2, aby okupácia mala riziko |
| 15 | Má mierová ponuka C1 požadovať vrátenie dobytej stanice? | nie v A0–A1 (mier ukončí vojnu, stanica ostáva); v2.0 s agendami frakcií ako voliteľná podmienka mieru „vráťte Fenrir Hub“ |
| 16 | Riadok v roadmape: nové číslo, alebo rozšírenie 34 Player Power? | **rozšírenie 34** (zdieľa `@co`, `co_war`, krivdu a knihu); riadok v tabuľke nápadov s odkazom sem |

---

## 16. Test plan

### 16.1 Unit testy (`mod/tests/sb2_assault_test.lua`, `python3 tools/run_lua_tests.py`, Lua 5.1/5.3/5.4)

1. Podmienky P1–P11: každá samostatne zlyhá s očakávaným dôvodom v poradí; P11 vráti `war_declaration`, nie ✗.
2. Ochrana hlavnej stanice: člen rasy `human`, firma Spolok → `home_capital`; Koncern → povolené; `capital_station` z configu má prednosť pred vypočítanou.
3. Sila obrany: príklad 5.1 (10,5), s gangom 14,3, s 5 dňami blokády 6,8; hlavná stanica × 1,3; posmelenie × 1,15 iba 14 dní.
4. Boj z `D`: vlny 5, rozpočet 5, posádka bodu 4, držanie 210 s, limit 840 s; clamp 3–6 pri D 0 a D 40; co-op rozpočet pri 2 a 8 hráčoch a strop 20.
5. Mód `hold` v `sb2_wave_core`: rast, spor, pokles (nikdy pod 0), žoldnieri sa nepočítajú, protiúder pri 0,75.
6. Abstraktné dokončenie: príklad 5.7 = 77 %; determinizmus hodu (rovnaký seed → rovnaký výsledok); p_min/p_max.
7. Výhra: `markOccupied`, prevod vplyvu cez `pending_external` (idempotentný pri dvojitom behu), reputácia −1000, `co_war`, krivda 1,0, cenový event; `ownerOf` vráti `@co` pred denným krokom.
8. Prehra a ústup: tabuľka 6.2 presne, cooldowny 14/10 dní, posmelenie.
9. Nepokoje: príklad 5.4 (54 → 12 za 5 dní s posádkou 2), bez posádky +1,6/deň; koniec okupácie a začiatok upevnenia.
10. Vzbura: `p_revolt` pri U 60/70/100; `p_hold` z G a R; neudržaná vráti stanicu F s externals.
11. Reakcie: každá bunka tabuľky 6.3 pre povahu `null` a všetkých päť povah; strop 6 riadkov a zlúčenie.
12. Anti-exploit: dedupe `result_id`, zlý token, `hold > 1`, výsledok bez check-inu, dvojitý štart (`op_id`), `max_active_assaults`.
13. Pád hosta: `running` bez heartbeatu → abstraktné dokončenie v dennom kroku; `preparing` po 300 s → `expired` bez vrátenia ceny.
14. Schéma: neznáma verzia → fail-closed; migrácia prázdneho stavu; orezanie histórie pri strope bez straty okupácií.
15. i18n: všetky nové kľúče v en/sk/cs s rovnakými placeholdermi (existujúci test).

### 16.2 In-game (autor, fork build v `C:\Users\rasti\sb2_engine`, hra pri inštalácii vypnutá)

1. Inštalácia (`python3 tools/local_dev.py install` pri vypnutej hre), založiť firmu, admin: nastaviť reputáciu u Apexu na −400 a vplyv Apexu na testovacej stanici tier 4 na 48 %.
2. Terminál → Útok: podmienky ✓, sila obrany a riadky zodpovedajú 5.1, porovnanie s pokojnou cestou sa zobrazí. Zmeniť reputáciu na 0: karta ukáže blok „Vyhlásenie vojny“ a Štart vyžaduje dvojité potvrdenie.
3. Štart s 2 žoldniermi: pokladnica −8 400 px (kniha `assault_cost`, `assault_mercs`), warp do instancie, brífing, posádka bodu stojí pri bode.
4. Pribehnúť na bod pred vyčistením posádky: pruh sa nehýbe („sporné“). Vyčistiť: pruh rastie; pri 75 % príde posledná vlna.
5. Výhra: rádio, evakuácia na loď, Územie ukáže „OKUPOVANÁ“, obchodník na stanici má riadok „−5 % vaša stanica“, prezentačné NPC sú okupačná hliadka firmy, Deník obsahuje reťaz 7.5.
6. Sólo kalibrácia: 5 pokusov sólo s výbavou tieru systému a 2 žoldniermi na stanicu tier 4 bez gangu; zapísať výhry, čas, počet smrtí (cieľ ~70 % výhier, 8–14 min).
7. Co-op (2 hráči): druhý hráč sa pripojí cez rádio/terminál v systéme; ďalšia vlna je väčšia; obaja sú účastníci.
8. Odchod: počas vlny 3 obaja odídu na loď, HUD predtým ukazoval šancu N %; po 3 min Deník `assault.won/lost` s `mode = abstract`. Opakovať s návratom do 3 min: pokračuje sa od vlny 3, `hold` ostal.
9. Zabitie procesu počas boja (Správca úloh), reštart: útok sa uzavrie abstraktne, pokladnica neobsahuje vrátenie, žiadna chyba v logu okrem info riadku.
10. Okupácia: nastaviť posádku 2, prejsť 5 ekonomických dní (admin krok), U klesá podľa rozpisu v Území, potom „upevnenie“. Druhý pokus bez posádky: U rastie, pri 60+ sa objaví riziko vzbury s percentom a vzbura sa vyhodnotí.
11. Prehra: nechať vypršať limit; Apex posmelený (ďalší náhľad × 1,15), cooldown 14 dní na karte, cena +10 % „boje o stanicu“ 2 dni.
12. Reakcie: frakcia vo vojne s Apexom dostane +50 reputácie, sused +0,10 krivdy; oboje viditeľné v paneli frakcie a Deníku s dôvodom.
13. Odstránenie modu na kópii savu: svet stanice je nezmenený, instancia neexistuje, hra sa načíta.

---

## Status

- **Verzia**: v1 draft
- **Dátum**: 2027-01-01
- **Fáza**: návrh, bez kódu; 16 otvorených otázok s navrhnutou odpoveďou (sekcia 15); mockup v scratchpade autora (nie v gite)
- **Cieľová release**: A0 a A1 v1.0 (A0 hneď po Player Power P1, A1 s P2), A2 v1.0+, A3 v2.0
- **Závislosti**: Player Power P0+P1, reputácia 05, Event Log, F2, F4, F34; `sb2_wave_core` (eskorta B0 alebo nájazdy B); voliteľne nájazdy B (`sb2_raider_*`), F51, F62, F63; A1 P2 a personality; A2 nájazdy B a gangy 27; A3 obsah C2, F20, F64
- **Súvisiace zmeny mimo tohto docu** (pri schválení alebo implementácii): `docs/roadmap.md` (riadok v tabuľke nápadov, pridaný týmto PR), `docs/engine-fork.md` (F64, F65; doplní autor), `docs/player-power.md` (stav `occupied`, `acquired`, API `ownerOf/markOccupied/endOccupation/loseStation`, pravidlo C2a, reakcia na pád hlavnej stanice), `docs/faction-reputation.md` (zdroje `assault_*`), `docs/influence-system.md` (`capital_station` voliteľne), `docs/convoy-escort-b.md` (mód `hold` a `defend` v `sb2_wave_core`, šablóna `sb2_enc_assault` namiesto rezervovanej `sb2_enc_station` pre tento účel), `docs/raids.md` (obrancovia = raider typy s cieľom bod), `docs/content-v05.md` (okupačná hliadka `sb2_company_crew` v prezentácii, repliky `presence.guard.assault_lost`), `docs/event-log.md` (blok `// assault`)
