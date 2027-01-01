# Útok na stanicu (`sb2_assault`) – Design Document (rozšírenie 34 Player Power; jadro v1.0, A0 hneď po P1)

**Rozhodnutie autora 2027-01-01:** návrh schválený, všetkých 22 navrhnutých odpovedí na otvorené otázky je prijatých. Pred kódom treba overiť sondy v hre (sekcia testov) a dorobiť engine riadky F64 a F66.

Firma co-op skupiny dnes získa stanicu iba **pokojnou cestou**: vplyvom z obchodu, zmlúv, eskort a investícií (`docs/player-power.md` 4–5). Tento dokument pridáva **druhú cestu: prevzatie silou**. Hráč na stanici (terminál alebo veliteľský pult) vidí podmienky, predpovedanú silu obrany s riadkami dôvodov a presné následky, a až potom klikne **Zaútočiť**. Boj prebehne **priamo na skutočnom svete stanice** (revízia 2027-01-01): po odpočte sa obchodníci a obyvatelia stanice na čas boja uspia (F64, nikto z nich nezomrie), dlaždice ostávajú chránené dungeonom stanice ako vždy, pred bojom sa svet zálohuje (F66). Frakcia vlastníka bráni vo vlnách, ktoré nastupujú z chodieb nájdených generickým prieskumom stanice; hráči musia udržať **riadiaci bod** (trhové miesto stanice: terminál alebo hooknutý obchodník) určený čas, kamaráti z co-opu priletia na tú istú stanicu a pridajú sa. Instancia „obranný prstenec stanice“ ostáva iba **náhradou** pre stanicu, ktorá sa na boj nehodí (3.8). Výhra = stanica patrí firme hneď, ale je **okupovaná** (nepokoje, riziko vzbury a protiútoku, kým ju nedrží posádka); prehra = straty a posmelená frakcia. Všetko má čitateľný dôvod v Deníku, v cenách a v paneli frakcie.

Zadanie autora 2027-01-01 (po otázke „a čo prevziať ju silou?“): útok ako alternatíva k pokojnému prevzatiu, pripravený na implementáciu hneď po Player Power P1, s mockupom. Koncept, ktorý sa autorovi páčil, je rozpracovaný a miestami spochybnený (poznámky „**Prečo inak**“).

**Revízia v1.1 (2027-01-01, zadanie autora „takže ja nebudem fyzicky útočiť?“):** boj už v A0 na skutočnom svete stanice, nie v osobitnej instancii. Zmenené: 3.1 (rozhodnutie), 3.2, 3.3, 3.4, nové 3.6 (bojisko: riadiaci bod a nástupné body), 3.7 (bezpečnosť skutočnej stanice: dlaždice, uspatie NPC, záloha a návrat, iní hráči, odchod, upratanie), 3.8 (instancia ako náhrada), 5.7, 7.1, 7.2, 8 (config `field`, stav, denník sveta, automat, správy), 9, 11, 12, 13 (F64 povinné v A0, nový F66, voliteľný F67), 14, 15 (otázky 1, 10, 11 zmenené, nové 17–22), 16. Vzorce, čísla, následky a okupácia sa nemenia. Dobývanie osád a planét rieši nový `docs/planet-conquest.md`, ktorý používa to isté bojisko.

Inšpirácia: Stellaris (okupácia planéty, nepokoje, nárok na vojnu), Mount & Blade (obliehanie ako udalosť s prípravou a následkami), X4 (dobytie stanice mení vlastníka, nie mapu), Starbound vanilla (misie s vlnami v dungeone, `glitchmissionmanager`).

Súvisiace: `docs/player-power.md` (vplyv `@co`, prevzatie 5.1, reakcie C1–C9, krivda, flotila P2, Stráž, Blokáda, „Pripojiť sa“), `docs/raids.md` (director s vlnami, ochrana dlaždíc, abstraktné vyhodnotenie, výkupné; tu **v obrátenom smere**), `docs/convoy-escort-b.md` (instancie `sb2_enc_*`, check-in a token, `sb2_wave_core`, odchod a návrat, účastník, zneužitia), `docs/faction-reputation.md` (úrovne Nepriateľ/Úhlavný nepriateľ, zdroje), `docs/influence-system.md` (FIS, `applyExternal`, vojna R1/R2, agresia), `docs/gang-networks.md` (najatý gang C7, žoldnieri), `docs/content-v05.md` (frakčné NPC, stanice `sb2_station_*`, pravidlá R1–R15), `docs/bosses.md` (veliteľ `sb2_commander`), `docs/event-log.md` (Deník, príčiny), `docs/named-sectors.md` (kvadranty), `docs/engine-fork.md` (F10, F11, F12, F16, F20, F33, F50, F51, F56, F62, F63), `docs/performance-baseline.md`.

## Out of scope tohto dokumentu

- **Trvalá zmena sveta stanice.** Boj beží na skutočnom svete stanice (3.1), ale dlaždice ostávajú chránené dungeonom stanice (`protected: true`, nič sa nevypína), FU/vanilla NPC sa nezabíjajú, nedespawnujú ani nemenia (uspia sa a zobudia, 3.7.2), obchodníci majú po boji rovnaký sortiment. Po boji svet vyzerá ako pred ním, okrem prezentačných NPC a vlajok nášho modu (3.2). Je to výnimka z `content-v05.md` 4.2 („cudzí svet“), obmedzená na dočasné entity a uspatie; zdôvodnenie v 3.1.
- **Peacekeeper stanice, `playerstation`, outpost (Ark) a planéty s obchodníkom** nie sú ciele tohto docu. Osady a základne na planétach (aj tie, ktoré sú registrované stanice ekonomiky, lebo v nich hráč otvoril obchodníka) rieši `docs/planet-conquest.md` tým istým bojiskom.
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
| Boj je vanilla-like (NPC, vlny) a odohrá sa **na skutočnej stanici**, ktorú hráč pozná z obchodovania; hrateľný sólo aj pre 2–8 hráčov | SP-first, co-op compatible, obsah vanilla-like |
| Žiadny svet hráča ani FU sa nepoškodí: dlaždice chránené, FU/vanilla NPC iba uspaté, záloha sveta pred bojom, upratanie aj po páde; boj sa nedá zneužiť odchodom, reloadom ani opakovaním | No silent failures, FU compatibility, backup before risky changes |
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
| Instancie `sb2_enc_*` (`convoy-escort-b.md` 4.5) | vzor `instance_worlds.config` + `dungeon_worlds.config` patch `add`, uuid zo seedu, check-in, token | návrh; **iba náhrada** (3.8); `sb2_enc_station` bol rezervovaný pre Stráž/Blokádu |
| Vanilla stanice (`sb_vanilla_unpacked/dungeons/space/spacestation/`, grep 2027-01-01) | 5 `.dungeon` (`spacestation`, `_electronics`, `_food`, `_medical`, `_weapons`), všetky `protected: true`, `breathable`, gravitácia 40/80; rozloženie sa skladá náhodne zo 113 TMX dielov (FU 19 z nich prepisuje); NPC v dieloch: `spacevillager` (84×, baseType `villager`), `*goodstrader` (`outpostcivilian` → `villager`), `transpondervendor`, `spacemerchant` (`merchant`); `villager` aj `merchant` majú `persistent: true`, `damageTeamType: friendly` | dlaždice sú chránené bez nášho zásahu; NPC sú **perzistentné** (zabitý obchodník sa nevráti, vanilla ich nerespawnuje) a nepriateľský tím ich môže zraniť → musia sa uspať (F64); rozloženie nie je pevné → riadiaci bod a nástupné body sa hľadajú generickým prieskumom (3.6), nie zoznamom pre každú stanicu | overené |
| Agent stanice `sb2_station_agent`, world property `sb2_auto_station`, terminál `sb2_market` (`auto-stations.md`) | trhové miesto stanice = riadiaci bod (3.6.1) | kód |
| Záloha sveta (F21 v `power-grid-pipes.md` 7.5, `terraforming.md` 13.2) | kópia súboru sveta pred rizikovým krokom, 2–3 posledné | návrh v2.0+; záložná časť sa vyčleňuje ako **F66** a ide do A0 (13) |
| Nájazdníci `sb2_raider_<frakcia>_<rola>` (`raids.md` 6.4) | hostile NPC frakcie bez zbraní ničiacich dlaždice, `sb2_raid_advance` (ísť k cieľu) | návrh (raids B); tu ich **obrancovia** s cieľom = riadiaci bod |
| Frakčné NPC `sb2_faction_guard` (`content-v05.md` 5.2) | stráže na staniciach, prezlečenie podľa vlastníka | C1 implementované (2027-01-01) |
| Reputácia (`faction-reputation.md`) | úrovne, zdroje, `npc_kill` (F12), Úhlavný nepriateľ = odmietnutie obchodu | kód v0.5 |
| Veliteľ `sb2_commander` (`bosses.md`), F11 boss bar, F12 smrť | posledná vlna, drop | fork F11/F12 implementované |
| Event Log, `cause_index` | reťaz príčin v Deníku | kód |
| F51 rádio s tlačidlom, F62 evakuácia, F63 držanie interakcie | výzva „Pripojiť sa k útoku“, spoľahlivý koniec scény, prstenec nad bodom | návrhy (voliteľné) |

**Dôsledok:** útok je **nový stavový automat nad existujúcimi jadrami** (power, FIS, reputácia, denník) a **director na skutočnom svete stanice** nad existujúcim wave jadrom, s dvoma engine riadkami pre bezpečnosť (F64 uspatie, F66 záloha). Nový combat ani nové NPC modely nevznikajú. Šablóna instancie ostáva ako náhrada.

---

## 3. Kde a ako sa bojuje

### 3.1 Miesto boja: skutočná stanica, instancia iba ako náhrada (rozhodnutie revízie v1.1, otázka 1)

| Možnosť | Za | Proti | Ako sa „proti“ rieši |
|---|---|---|---|
| **A. Na skutočnom svete stanice** | hráč bojuje tam, kde obchoduje; výhra je viditeľná hneď (stráže sa vymenia pred očami); co-op sa pridá obyčajným príletom; žiadna druhá kópia stanice | FU/vanilla svet je cudzí (`content-v05.md` 4.2); perzistentní obchodníci a obyvatelia by mohli zomrieť; rozloženie staníc je náhodné; iní hráči na stanici; trvalý svet by si mohol pamätať trosky | dlaždice chráni dungeon stanice sám (`protected: true`, overené); NPC sa **uspia** (F64), takže nie sú cieľ ani terč; riadiaci bod a nástupné body nájde generický prieskum (3.6); obrancovia sú neperzistentní a denník sveta ich uprace aj po páde (3.7.6); pred bojom záloha súboru sveta (F66); iní hráči dostanú odpočet a voľbu (3.7.4) |
| B. Instancia `sb2_enc_assault` (obranný prstenec stanice) | jedna bezpečná šablóna, žiadny zásah do sveta stanice | stanica „nie je tá istá“; autor chce fyzický útok na tú stanicu | ostáva ako **náhrada** (3.8), keď A nejde |
| C. Náš svet `sb2_station_*` (`content-v05.md` 5.1) | dungeon je náš, prezentačné NPC sú neperzistentné | iba naše stanice | splýva s A: naše stanice idú tou istou cestou, len uspatie sa týka menej NPC (prezentačné sa dajú aj despawnovať) |

**Návrh: A od A0** pre každú stanicu, ktorá prejde prieskumom bojiska (3.6.3) a na ktorej engine má F64 a F66; **B** iba ak niektorá podmienka neplatí (3.8), s dôvodom na karte. Výnimka z pravidla „cudzí svet: nemeniť NPC“ je úzka a vratná: uspatie je runtime príznak bez zápisu do sektora, obrancovia a prezentačné NPC sú neperzistentní, nič z FU/vanilla sa nemaže ani nepatchuje.

**Prečo inak** ako v1 (instancia v A0–A2): v1 zamietla boj na stanici hlavne kvôli umierajúcim obchodníkom a rizikám savu. F64 rieši obchodníkov bez zabitia a bez despawnu, F66 dáva zálohu pred bojom a denník sveta upratanie; zvyšné riziko (chyba v uspatí) je pokryté kontrolou počtu NPC po boji a návratom zálohy (3.7.3). Za to hráč dostane presne to, čo chcel: fyzicky dobyť stanicu, ktorú vidí.

### 3.2 Čo sa deje so stanicou, obchodníkmi a frakčnými NPC

| Kedy | Svet stanice (FU/vanilla, auto-stanica) | Naša stanica `sb2_station_*` |
|---|---|---|
| Odpočet (`countdown_seconds`, 3.3) | rádio a HUD všetkým na stanici: „Boj o Fenrir Hub začne o 0:60“; otvorené okná obchodníkov sa zatvoria pri uspatí; záloha sveta beží na pozadí | to isté |
| Počas boja | FU/vanilla NPC (obchodníci, `spacevillager`, predajcovia) **uspaté**: nepohnú sa, nedajú sa zraniť, zacieliť ani osloviť, klienti ich nevidia (fikcia: „ukryli sa v ubikáciách“); automaty (`stationvendingmachine`) fungujú ďalej; prezentačné stráže `sb2_faction_guard` sa pridajú k posádke bodu; ceny sa nemenia (boj trvá minúty, nie deň) | prezentačné NPC: stráže k posádke, úradníci a obchodníci `sb2_faction_*` sa despawnujú (sú neperzistentní) a po boji vrátia |
| Po výhre | NPC sa zobudia na tom istom mieste s rovnakým stavom; prezentačné NPC vlastníka (`sb2_faction_guard`, `sb2_faction_official`) zmiznú a nahradí ich okupačná hliadka firmy (`sb2_company_crew`, farba firmy, 5.6); vlajky prejdú na firmu (`content-v05.md` 5.1.2); FU/vanilla obchodníci **bez zmeny**, iba cenové riadky (clo, `reason.power_home`) | to isté + vlajky a svetlá |
| Po prehre alebo ústupe | NPC sa zobudia; zvyšní obrancovia ostanú `expel_seconds` (20) v pozore a potom `beamout`; útočníci dostanú 20 s na odchod, potom F62 evakuácia na loď („vyhostení zo stanice“); stráže frakcie dostanú repliky „Odrazili sme vás“ (`presence.guard.assault_lost`) na `repel_talk_days` (3) | to isté |
| Hráč je na stanici pri štarte | odpočet a voľba: pripojiť sa, alebo odletieť; kto ostane bez pripojenia, je v bojovej zóne (3.7.4) | to isté |

Stanica hráča (`playerstation` FU), holding s listinou `sb2_colony_charter` a svet, ktorý nie je registrovaná stanica ekonomiky, **nie sú ciele** (4.1 P4).

### 3.3 Vstup do boja

1. Iniciátor potvrdí útok v paneli (7.1) **na stanici** (terminál `sb2_market`; od P2 aj z veliteľského pultu v systéme, potom iniciátor preletí na stanicu warpom na jej svet). Host vytvorí záznam `preparing`, odpíše cenu z pokladnice, vydá `token` (vzor `convoy-escort-b.md` 4.4) a **flushne** úložisko (9).
2. Svet stanice dostane správu `sb2.asl.begin { assault_id, token, spec }` cez agenta stanice; ten spawne director `sb2_assault_director_<id>` (unique id; F16 už nezhodí sektor pri duplicite) pri riadiacom bode. Director zapíše denník sveta `sb2_asl_world` (8.2a) a spustí **odpočet** `countdown_seconds`: 60 s, ak sú na svete hráči, ktorí sa ešte nepripojili; 20 s, ak sú na svete iba pripojení. Počas odpočtu: záloha sveta (F66, 3.7.3), výber NPC na uspatie (3.7.2), overenie nástupných bodov z cache prieskumu (3.6).
3. Ostatní členovia dostanú rádio „Hviezdny prach útočí na Fenrir Hub. [Pripojiť sa]“ (F51; bez F51 text + tlačidlo na termináli/pulte). **Pripojiť sa = priletieť na stanicu** a v HUD stlačiť Pripojiť (check-in `assaultCheckin`). Smie člen firmy, ktorý je v systéme (trust-based ako eskorta), do okamihu, keď riadiaci bod dosiahne `join_close_hold` (75 %) alebo začne posledná vlna.
4. Koniec odpočtu: ak záloha hlási `done` a uspatie prešlo, stav `running` a brífing; ak záloha zlyhala, útok sa **preruší** (`aborted`, cena sa vráti, jediný prípad vrátenia, lebo nič sa neodohralo) s dôvodom „svet sa nepodarilo zálohovať: …“; ak F64 chýba alebo prieskum neprešiel, útok ide do náhradnej instancie (3.8) s rovnakým záznamom.

Hosť (nečlen firmy) v co-ope sa smie pridať ako **dobrovoľník** (otázka 11): bojuje, nie je účastník pre reputačné zdroje firmy, ale reputáciu u vlastníka stráca rovnako (je to jeho rozhodnutie).

### 3.4 Priebeh (stagehand `sb2_assault_director`, jadro `sb2_wave_core` mód `hold`)

Bojisko je skutočná stanica: **riadiaci bod** je trhové miesto stanice (3.6.1) s okruhom `point_radius` (8 dlaždíc), obrancovia nastupujú na **nástupných bodoch** z prieskumu (3.6.2). Nič sa na svet neukladá natrvalo (director a obrancovia sú neperzistentní, uspatie nie je uložené v sektore). Ochrana dlaždíc je ochrana dungeonu stanice, ktorú má stanica vždy; hráč ani obranca nemôže kopať ani klásť (hráčske deploy-turrety ako item fungujú ako vanilla).

1. **Odpočet a brífing** (3.3 krok 2, potom `briefing_seconds` 30): rádio veliteľa útoku (i18n kľúč + parametre), HUD ukáže cieľ „Obsaďte trhovú halu a držte ju 3:30“. Nad bodom prstenec priebehu (F63, inak iba HUD).
2. **Posádka bodu:** pri štarte stojí pri bode `point_garrison` (2 + tier/2, zaokrúhlené nadol) obrancov, ktorí sa nehýbu z `point_radius`; prezentačné stráže `sb2_faction_guard` na stanici sa do nej započítajú (a dostanú správu `sb2.asl.enlist`: tím obrancov, cieľ bod), zvyšok doplní director. Tým sa nedá „pribehnúť a držať“ pred prvou vlnou.
3. **Vlny:** `waves_total` vĺn (vzorec 5.2), spawn 1 jednotka / 0,5 s na nástupných bodoch **mimo dohľadu** hráčov (bod je použiteľný, ak žiadny hráč nie je do 30 dlaždíc a `world.lineTileCollision` k nemu nie je voľná; inak ďalší bod; ak nevyhovuje žiadny, najvzdialenejší bod ≥ 15 dlaždíc, nikdy bližšie), efekt `beamin` („výsadok z dokov“), `alive_cap` 12 + 2 na ďalšieho hráča (max 20). Ďalšia vlna pri živých < 30 % alebo po `wave_interval_seconds` (90). Obrancovia idú k bodu (`sb2_raid_advance`, cieľ = bod), ak vidia hráča, bojujú ako vanilla NPC.
4. **Držanie** (1 Hz, director): v `point_radius`
   - aspoň jeden hráč **a žiadny** obranca → `hold += 1 / hold_seconds`;
   - hráč aj obranca → **sporné**, `hold` stojí;
   - iba obrancovia → `hold −= 0,5 / hold_seconds` (nikdy pod 0).
   Žoldnieri a spojenci sa do držania **nepočítajú** (bod drží hráč, nie NPC; inak by sa dalo čakať v úkryte).
5. **Zúfalý protiúder:** keď `hold ≥ 0,75`, začne posledná vlna okamžite (ak ešte nebola) a s ňou veliteľ `sb2_commander` frakcie, ak `D ≥ commander_min_d` (12) alebo je stanica hlavná (4.1 P5). Veliteľ ustúpi pri 15 % HP (`bosses.md` 3.2.1).
6. **Výhra:** `hold = 1`. Zvyšní obrancovia `beamout`, rádio „Stanica je vaša.“ **Prehra:** čas `time_limit_seconds` vypršal s `hold < 1`, alebo `retreat` (5.7). Smrť hráča nie je prehra (vanilla respawn na lodi, `disableDeathDrops` stanice; návrat príletom na stanicu do `join_close`; po ňom už iba ten, kto bol účastník).
7. **Koniec:** `assaultResult` hostovi (fallback cez prítomného hráča s outboxom, `raids.md` P6), upratanie podľa denníka sveta (3.7.6), pri prehre vyhostenie (3.2), despawn directora. Nová návšteva stanice po výsledku nespawne nič (denník sveta má `state = closed`).

Co-op škálovanie ako nájazdy: rozpočet vlny × (1 + 0,5 × (pripojení hráči na stanici − 1)) pri štarte každej vlny; hráč, ktorý príde neskôr, zväčší ďalšiu vlnu, nie bežiacu.

HUD `sb2_encounter_hud` (rozšírenie o mód `assault`): „Fenrir Hub · vlna 3/5 · trhová hala ██████░░░░ 62 % (sporné) · obrancov 7 · spojenci 2 · 08:41“ a riadok „Ak všetci odídete: šanca 77 %“ (5.7).

### 3.5 Obrancovia, spojenci, obtiažnosť

| Kto | Typ | Poznámka |
|---|---|---|
| Obrancovia | `sb2_raider_<frakcia>_<rola>` z nájazdov (rasa z `home_races` vlastníka, výbava podľa `threatLevel`, zbrane bez poškodenia dlaždíc, `dropPools: []`) | ak nájazdy B ešte nie sú, A0 dodá minimálnu sadu `sb2_defender_<rola>` (trooper, gunner, medic) s rasou zo spec; neskôr alias na raider typy |
| Najatý gang (ak vlastník má aktívne C7 proti firme a gang má územie v systéme) | `gangmember` s klobúkom gangu, 30 % rozpočtu vĺn 2+ | riadok v karte obrany „Steel Snakes (najatí Apexom)“ |
| Veliteľ | `sb2_commander` frakcie | jediný drop (`sb2_enc_commander`, vanilla pásmo) |
| Žoldnieri firmy | 0–4 × `sb2_company_crew` (`friendlyguard`, farba firmy, neperzistentní) najatí pri štarte (7.1), zjavia sa pri doku na konci odpočtu | pomáhajú bojovať, nedržia bod; prežití sa počítajú do abstraktného vyhodnotenia |
| Flotila (od A1, P2) | lode s aktívnym rozkazom Blokáda alebo Stráž v systéme: `min(4, round(S_fleet / 2,5))` NPC `sb2_company_crew` navyše | vzor `convoy-escort-b.md` 5.1 |

Obtiažnosť je vždy zo zobrazeného čísla `D` (5.1); úroveň NPC je `threatLevel` sveta stanice, takže útok na stanicu v systéme tier 6 je tier 6 boj. Sólo hráč s výbavou tieru systému a dvoma žoldniermi má útok na stanicu tier 4 bez gangu vyhrateľný (cieľ playtestu, 16.2 bod 6).

### 3.6 Bojisko: riadiaci bod a nástupné body (generický prieskum, nie zoznam staníc)

#### 3.6.1 Riadiaci bod = trhové miesto stanice

Prvé platné podľa poradia (čistá funkcia `sb2_asl_field.pickPoint`, vstupy dodá agent stanice):

| # | Kandidát | Ako sa nájde | Prečo |
|---|---|---|---|
| 1 | terminál `sb2_market` na stanici | `world.objectQuery(stred sveta, polomer sveta, { name = "sb2_market" })`, najbližší k agentovi | hráč ho položil, je to „srdce trhu“ |
| 2 | hooknutý objekt obchodníka (`stationvendingmachine`, `peacekeepervendingmachine` podľa zoznamu merchant hooku) | `world.objectQuery` podľa mien z `sb2_merchant_hook` configu | pevný bod v hale |
| 3 | poloha agenta `sb2_station_agent` | `world.loadUniqueEntity(agent_unique_id)` → `world.entityPosition`; agent sa spawnuje pri obchodníkovi, ktorý stanicu zaregistroval (`auto-stations.md` 1, krok 1) | existuje na každej registrovanej stanici |

Bod musí mať v okruhu `point_radius` aspoň `point_min_standing` (6) stojných buniek (3.6.2 krok 2), inak sa skúsi ďalší kandidát; ak nevyhovie žiadny, verdikt `no_point` (3.8). Bod je **zóna**, nie objekt: uspatý obchodník na ňom môže stáť (je neviditeľný a nezacieliteľný), nič sa neumiestňuje. Karta aj HUD ho pomenujú podľa kandidáta („trhová hala: terminál“, „automat v hale“, „hala obchodníka“).

#### 3.6.2 Nástupné body (algoritmus `sb2_asl_field.scan`, čistá funkcia nad mriežkou)

```
vstup:  bod p0, obdĺžnik R = p0 ± (scan_half_w 120, scan_half_h 60) dlaždíc, orezaný na veľkosť sveta;
        bunka = 2 × 2 dlaždice; dotazy sveta cez adaptér (world.pointTileCollision, world.liquidAt)
krok 1  záplava: BFS po priechodných bunkách od p0 (4-susedstvo); priechodná = bez kolízie Block/Slippery
        (dvere a plošiny sú priechodné), kvapalina < 0,5; strop scan_cells_max 12 000 buniek,
        rozpočet scan_ms_per_tick 0,5 ms (záplava beží po častiach, ~1–2 s pri 60 Hz)
krok 2  stojná bunka: pod ňou 2 dlaždice pevnej podlahy (Block alebo Platform), nad ňou 3 dlaždice voľné
krok 3  filter: dĺžka cesty BFS d ∈ [spawn_min_path 25, spawn_max_path 90] dlaždíc;
        ≥ edge_margin 12 dlaždíc od hranice R a od okraja sveta (záplava, ktorá narazí na R, znamená otvorený priestor);
        ≥ dock_clearance 20 dlaždíc od príletového bodu hráčov (world spawn, dok)
krok 4  výber: zoradiť podľa d zostupne, brať body vzdialené od vybraných ≥ anchor_spacing 15,
        striedať strany (x < p0.x / x > p0.x), najviac anchors_max 6
krok 5  verdikt: ≥ min_anchors 3 a (aspoň 1 bod na každej strane alebo ≥ 4 body) → "station";
        inak "instance" s dôvodom few_anchors | open_space | no_point | too_small (záplava < 400 buniek)
```

- **Kedy beží:** pri prvom náhľade útoku na stanici (panel otvorený na svete stanice, svet je načítaný), spustí ho agent stanice na správu `sb2.asl.survey`; výsledok ide do cache vo world property `sb2_asl_field` (8.2a) a do náhľadu. Pri štarte sa iba overí (každý bod ešte stojný a priechodný, 6 × 6 dotazov); ak niektorý padol, prieskum sa zopakuje počas odpočtu.
- **Cache:** platí, kým sa nezmení verzia modu, `field` config alebo neuplynie `scan_ttl_days` (30); stanice majú chránené dlaždice, takže sa rozloženie nemení. Náhľad na stanici bez cache povie „prieskum bojiska… (1 s)“ a doplní riadok, keď príde výsledok.
- **Náhľad mimo stanice** (veliteľský pult, P2): použije cache, ak existuje; bez cache povie „bojisko neznáme: stanica ešte nebola preskúmaná, boj bude na stanici, ak prieskum pri štarte prejde, inak v obrannom prstenci“.
- Algoritmus nepozná mená dielov ani staníc, takže funguje pre vanilla, FU (prepísané diely), naše stanice aj stanice iných modov skupinky (CompactStationsFU).

#### 3.6.3 Keď stanica nevyhovie

Verdikt `instance` s dôvodom ide do karty („Stanica nemá dosť chodieb pre výsadok obrancov: boj v obrannom prstenci“) a útok použije náhradu 3.8 so všetkými inými pravidlami bez zmeny. Admin môže stanicu vynútiť do instancie (`field.instance_only` zoznam id alebo `world.type()`), napr. keď sa v hre ukáže, že prieskum vybral zlé body (otázka 21).

### 3.7 Bezpečnosť boja na skutočnej stanici

#### 3.7.1 Dlaždice a objekty

- Všetky vanilla stanice sú `protected: true` (overené), FU ich dungeony nemení, naše `sb2_station_*` tiež. **Nič sa nevypína ani nezapína**: útok nevolá `world.setTileProtection`. Hráč ani obranca nemôže počas boja kopať ani klásť, rovnako ako mimo boja.
- Obrancovia nemajú zbrane s poškodením dlaždíc (`raids.md` 6.4), `dropPools: []` okrem veliteľa.
- Kontajnery, automaty a objekty stanice sa nemenia; útok k nim nemá prístup.
- Stanica, ktorá by **nebola** chránená (dungeon iného modu bez `protected`), sa zistí pri prieskume (`world.isTileProtected(p0)`) a ide do instancie s dôvodom `unprotected` (nechceme, aby útok bol dôvodom rozbíjania cudzej stanice).

#### 3.7.2 Obchodníci, obyvatelia a questové NPC: uspatie (F64, v A0 povinné)

| Čo | Pravidlo |
|---|---|
| Koho uspať | všetky NPC a monštrá na svete stanice (`world.npcQuery` / `world.monsterQuery` cez celý svet, stanica je malá) **okrem**: hráčova posádka a nasledovníci (`crew`, hired), žoldnieri `sb2_company_crew`, prezentačné stráže `sb2_faction_guard` (idú do posádky bodu), obrancovia a director; naše neperzistentné prezentačné NPC (`sb2_faction_official`, `sb2_faction_merchant`, colník) sa namiesto uspatia despawnujú a presence vrstva ich po boji vráti |
| Kedy | posledných 5 s odpočtu: efekt na ich mieste (projektil s particle akciou, vanilla `teleportout` vzhľad), potom `world.setEntitiesDormant(ids, true, { wakeAfter = time_limit + 600, tag = "sb2_asl_<id>" })` |
| Čo uspatie znamená (F64) | entita nevykonáva skript ani AI, nehýbe sa, nedá sa zraniť, nie je vo výsledkoch dotazov (teda nie je cieľ obrancov ani turretov), nedá sa osloviť ani otvoriť jej obchod, klienti ju nevidia; jej `storage`, inventár, zdravie, questy a poloha ostávajú |
| Prebudenie | pri konci boja (výhra, prehra, ústup, abstraktné dokončenie) `world.setEntitiesDormant(ids, false)`; poistka `wakeAfter` (director zanikol); uspatie sa **neukladá** do sektora, takže po reštarte servera alebo uvoľnení sveta sú všetky NPC bdelé samy |
| Kontrola | denník sveta si pri uspatí zapíše snímku `{ npc_type: počet }` a pozície; po prebudení sa porovná; rozdiel = chyba `sb2_asl_npc_missing` do logu a hlásenie pre hosta s ponukou návratu zálohy (3.7.3). F12 `entityDeath` uspatej entity sa tiež hlási ako chyba (nemalo by nastať) |
| Bez F64 | boj na stanici sa **nespustí**; útok ide do instancie (3.8). Lua náhrada bez enginu bola posúdená a zamietnutá ako predvolená: (a) status `invulnerable` cez `world.callScriptedEntity(id, "status.addEphemeralEffect", …)` (predpoklad, neoverený) nechá NPC zraniteľné pre „kill“ efekty, obrancovia by na ne ďalej mierili a obyvatelia by pobehovali bojom; (b) despawn a respawn so seedom stratí `storage` (questy FU, stav obchodníka) a unique id. Variant (a) je v configu ako `dormancy_fallback: "invulnerable"`, default `"instance"` (otázka 18) |

Questy: vanilla `spacevillager` má `questGenerator.enableParticipation: false`; FU questové NPC na staniciach sú uspaté ako ostatné, ich stav sa nemení. Aktívny quest hráča, ktorý vyžaduje rozhovor s uspatým NPC, počká do konca boja (HUD to nepovie, vanilla quest tracker ukáže cieľ ako obvykle).

#### 3.7.3 Záloha sveta a návrat (F66)

| Krok | Pravidlo |
|---|---|
| Záloha | na začiatku odpočtu director zavolá `world.backupWorld("asl_<id>")` (F66): engine zapíše sektory na disk a skopíruje súbor sveta do `<storage>/sb2_backups/<world>_asl_<id>_<čas>.world` mimo hlavného vlákna; director čaká na `done` najviac `backup_timeout_seconds` (45). Stanica má jednotky MB, typicky < 1 s |
| Neúspech | útok sa nespustí (`aborted`, cena vrátená, dôvod v Deníku a na karte). Bez zálohy sa na skutočnej stanici nebojuje; do instancie sa prepne iba vtedy, ak F66 **chýba** v engine (nie pri chybe disku) |
| Uchovanie | posledné `backup_keep` (3) zálohy útokov na stanicu, celkový strop `backup_max_mb` (200) pre všetky zálohy útokov, najstaršie sa mažú; panel Územie ukáže „záloha Fenrir Hub z d.150“ |
| Automatický návrat | **nikdy** počas bežnej hry. Výsledok útoku (mod storage) sa návratom nemení, takže návrat nemôže vrátiť prehru (9) |
| Ponuka návratu | ak kontrola po prebudení (3.7.2) alebo pri najbližšom načítaní sveta nájde chýbajúce perzistentné NPC, alebo ak sa súbor sveta po útoku nedá načítať (engine ho premenuje na `*.fail`): banner hostovi a log s príkazom `/sb2 assault restore <stanica>`; panel povie, čo sa návratom stratí (zmeny sveta stanice od zálohy, typicky nič, lebo dlaždice sú chránené) |
| Vykonanie návratu | iba host/admin, iba keď svet **nie je načítaný** (`universe.restoreWorldBackup`, F66); ak je načítaný, príkaz nastaví `restore_pending` a universe host ho vykoná pri uvoľnení sveta; pôvodný súbor sa presunie na `*.pre_restore` (nič sa nemaže) |

#### 3.7.4 Iní hráči a NPC na stanici

| Kto | Čo sa deje |
|---|---|
| Člen firmy, ktorý nie je pripojený | rádio + odpočet s tlačidlami **Pripojiť sa** / **Odletieť** (Odletieť = warp na vlastnú loď); ak ostane bez pripojenia, je v bojovej zóne: obrancovia naň strieľajú ako na každého hráča (bez F33 nevedia rozlíšiť), nie je účastník, nestráca reputáciu za útok (iba za vlastné zabitia podľa F12) |
| Hosť (nečlen) | to isté; pripojenie = dobrovoľník (3.3) |
| Hráč, ktorý priletí počas boja | pri prílete HUD „Na stanici prebieha boj o Fenrir Hub“ s tlačidlom Pripojiť sa (ak je člen/hosť a pred `join_close`) a Odletieť; dok je mimo nástupných bodov (`dock_clearance`) |
| S F33 (voliteľné) | obrancovia cielia iba pripojených a hráčov, ktorí ich zranili; nepripojení sú pre nich neutrálni (`npc.setHostileTo`) |
| Posádka a nasledovníci hráčov | neuspávajú sa, bojujú ako vanilla; do držania bodu sa nepočítajú |
| Žoldnieri firmy | spawnujú sa pri doku na konci odpočtu (`sb2_company_crew`, neperzistentní) |
| NPC stanice | uspaté (3.7.2) |

#### 3.7.5 Odchod počas boja

- Jednotlivec odletí: nič sa nedeje, ostáva účastníkom (ak splnil 60 s prítomnosti) a môže sa vrátiť do `join_close`.
- Všetci pripojení odídu: 5.7 (grace 180 s, potom abstraktné dokončenie). Svet stanice môže ostať načítaný kvôli iným hráčom alebo sa uvoľniť; director **nie je perzistentný**, takže s uvoľneným svetom zanikne aj s obrancami; uspatie sa neuloží, NPC sa pri ďalšom načítaní zobudia samy.
- Návrat počas grace: check-in spawne director znova s `resume` z progresu hosta; director najprv znova uspí NPC (10 s odpočet), potom pokračuje vlnou, ktorá bežala (vyčistené sa neopakujú, `hold` ostáva).

#### 3.7.6 Upratanie (denník sveta `sb2_asl_world`)

Director vedie vo world property denník (8.2a): id útoku, stav, id uspatých entít a snímka, id spawnutých obrancov a žoldnierov, stav prezentácie. Upratanie je idempotentné a beží **pri konci boja** aj **pri každom načítaní sveta**, ak denník nie je `closed` (world kontext `sb2_world_deaths` z F12 už beží na každom svete; dostane krok `sb2_asl_world.cleanupOnInit`):

1. despawn zvyšných obrancov a žoldnierov (správa `sb2.despawn`: efekt `beamout`, smrť bez dropu; po reštarte už neexistujú, lebo sú neperzistentní);
2. prebudenie uspatých (`false`; ak už sú bdelé, nič), porovnanie so snímkou (3.7.2);
3. prezentácia: pri výhre výmena na firmu (presence vrstva číta `sb2_power.ownerOf`), inak návrat prezentačných NPC vlastníka;
4. HUD stav a prstenec zmiznú, `sb2_asl_active` sa zmaže, denník dostane `state = closed` (ostáva do ďalšieho útoku kvôli diagnostike, ≤ 2 KB); cache `sb2_asl_field` ostáva.

Ak host počas upratania povie, že útok už má výsledok, upratanie iba dokončí kroky 1–4; ak útok ešte beží inde (náhradná instancia), svet stanice sa nedotkne.

### 3.8 Náhrada: instancia `sb2_enc_assault`

| Kedy | Dôvod na karte (`assault.field.*`) |
|---|---|
| engine nemá F64 (`world.setEntitiesDormant` chýba) a `dormancy_fallback = "instance"` | `no_dormancy` |
| engine nemá F66 (`world.backupWorld` chýba) | `no_backup` |
| prieskum: `few_anchors`, `open_space`, `no_point`, `too_small`, `unprotected` | podľa verdiktu |
| stanica v `field.instance_only` | `forced` |

Instancia je pôvodný návrh v1: dungeon `sb2_assault_ring` (120–160 × 60 dlaždíc, gravitácia, vzduch, vanilla dlaždice stanice podľa R10, `protected: true`, `spawningEnabled false`, `disableDeathDrops true`, dočasný svet), vľavo dok, v strede chodby a hangár, vpravo riadiace centrum s objektom `sb2_control_point` (nezničiteľný, bez `update` mimo boja) a kotvami `sb2_asl_def_*`. Vstup warpom `InstanceWorld:sb2_enc_assault:<uuid>:<level>` (`uuid = sb2_prng.hash(world_seed, "assault", assault_id)`, `level` = `threatLevel` stanice), check-in a token ako eskorta B; po konci F62 evakuácia (bez F62 `sb2.asl.evac` → `player.warp("OwnShip")` po 20 s). Priebeh 3.4 body 2–7 platí bez zmeny, bez uspatia a zálohy (svet je náš a dočasný). Všetky čísla, následky a okupácia sú rovnaké; Deník má `field = instance` a dôvod.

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

Pri Štarte, v jednej operácii hosta pred odpočtom (alebo warpom do náhradnej instancie):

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

Vyhodnotenie abstraktne v dennom kroku po okne; od **A2** „Pripojiť sa“ priamo na okupovanej stanici v móde `defend` (to isté bojisko 3.6, hráči bránia trhové miesto proti vlnám F = nájazd v obrátenom smere, `raids.md` 7.1 logika, `sb2_wave_core` mód `hold` so zámenou strán; náhrada 3.8 platí rovnako). Výsledok: ubránené = U −20 a F agresia −1; neubránené = ako neudržaná vzbura.

### 5.7 Odchod všetkých hráčov (abstraktné dokončenie)

Vzor `convoy-escort-b.md` 5.6: director pri 0 pripojených hráčoch na stanici pošle `empty`; host čaká `rejoin_grace_seconds` (180). Ak sa svet stanice medzitým uvoľní, director s obrancami zanikne a NPC sa pri ďalšom načítaní zobudia samy (3.7.5). Návrat počas grace pokračuje (check-in spawne director s `resume`, znova uspí NPC, vyčistené vlny sa neopakujú, rozbehnutá sa začne znova, `hold` ostáva). Po grace sa útok **dokončí abstraktne s aktuálnym stavom** a svet stanice sa uprace pri najbližšom načítaní (3.7.6):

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
3a. **Bojisko** (3.6, revízia v1.1): „Priamo na stanici · riadiaci bod: terminál v hale · 5 nástupných bodov · uspí sa 3 obchodníci a 14 obyvateľov · záloha sveta pred bojom · odpočet 60 s (na stanici sú 2 nepripojení hráči)“, alebo „Obranný prstenec (náhrada): stanica nemá dosť chodieb pre výsadok“ s dôvodom 3.8; počas prieskumu „prieskum bojiska…“.
4. **Žoldnieri:** výber 0–4 s cenou.
5. **Očakávané následky** (dva stĺpce Výhra / Prehra): reputácia, vojna, okupácia (U0, odhad dní s posádkou 0/1/2/3), ceny, reakcie okolia (konkrétne frakcie z 6.3 s krivdou), cooldown.
6. **Porovnanie s cestou vplyvu** (sekcia 10) pre túto stanicu: „Pokojne: ~8 dní, ~120 000 px, bez vojny.“
7. **Vyhlásenie vojny** (iba ak P11 ✗): červený blok s efektmi 4.2.
8. **Cena spolu** a tlačidlo **Zaútočiť** (dvojité potvrdenie pri vyhlásení vojny). Náhľad má `seq`; ak sa `D` medzi náhľadom a potvrdením zmení o viac ako 0,5 alebo podmienka spadne, host vráti nový náhľad (`odds_changed`) a nič nestrhne (vzor `orderIssue`).

### 7.2 HUD boja (mockup obrazovka B)

Odpočet pred bojom („Boj o Fenrir Hub začne o 0:42 · záloha sveta ✓ · [Pripojiť sa] [Odletieť]“), potom vlna X/Y, pruh riadiaceho bodu s menom (trhová hala, so stavom volné/sporné/obsadzujete/stratené), počet obrancov, spojenci (žoldnieri, flotila), pripojení hráči na stanici, odpočet limitu, riadok „Ak všetci odídete: šanca N %“, tlačidlo Ústup (dvojklik). Nad bodom prstenec priebehu s F63 (inak iba HUD). Hráč, ktorý na stanicu priletí počas boja, vidí HUD s tlačidlami Pripojiť sa / Odletieť (3.7.4).

### 7.3 Výsledok (mockup obrazovka C)

Výhra (hráč stojí na stanici a vidí výmenu stráží): „Stanica obsadená“, meter nepokojov s predpoveďou po dňoch pre úroveň posádky 0–3, voľba posádky, reakcie frakcií (riadky 6.3), reputácia, vojna, cenové riadky. Prehra: straty, posmelená frakcia, cooldown, čo by pomohlo nabudúce (blokáda flotilou, gang rozbitý, vplyv).

### 7.4 Okupácia v Území a na mape

Územie: stav „OKUPOVANÁ d.151 · nepokoje 46 ↓8/deň · posádka 2 (640 px/deň) · vzbura zajtra 0 %“. Mapa (vrstva Frakce): systém vo farbe firmy so šrafou okupácie (vzor šachovnice sporného územia), tooltip s U.

### 7.5 Deník (mockup obrazovka D)

| `t` | `s` | `p` | Príčiny `c` |
|---|---|---|---|
| `assault.war_declared` | 3 | `station`, `faction`, `player` | – |
| `assault.started` | 2 | `station`, `faction`, `d`, `waves`, `mercs`, `player`, `field` (`station`/`instance`), `field_reason?` | `assault.war_declared` alebo posledná C-akcia F proti firme |
| `assault.won` / `assault.lost` / `assault.retreated` | 3 / 3 / 2 | `station`, `faction`, `mode` (`live`/`abstract`), `hold`, `players` | `assault.started` |
| `assault.aborted` | 2 | `station`, `reason` (`backup_failed`) | `assault.started` |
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
    "briefing_seconds": 30,
    "waves_min": 3, "waves_max": 6, "waves_per_d": 0.25, "budget_base": 3, "budget_per_d": 0.2,
    "coop_scale": 0.5, "alive_cap": 12, "alive_cap_per_player": 2, "alive_cap_max": 20,
    "wave_interval_seconds": 90, "point_radius": 8, "point_garrison_base": 2,
    "hold_base_seconds": 150, "hold_per_tier_seconds": 15, "hold_decay_ratio": 0.5,
    "time_base_seconds": 600, "time_per_tier_seconds": 60,
    "join_close_hold": 0.75, "commander_min_d": 12,
    "rejoin_grace_seconds": 180, "heartbeat_seconds": 10, "heartbeat_timeout": 25,
    "min_presence_seconds": 60, "gang_wave_share": 0.3
  },
  "field": {
    "mode": "station_first", "fallback_instance": "sb2_enc_assault", "instance_only": [],
    "countdown_seconds": 60, "countdown_participants_only_seconds": 20, "expel_seconds": 20,
    "point_candidates": ["sb2_market", "merchant_object", "agent"], "point_min_standing": 6,
    "scan": { "half_w": 120, "half_h": 60, "cell": 2, "cells_max": 12000, "ms_per_tick": 0.5,
              "spawn_min_path": 25, "spawn_max_path": 90, "edge_margin": 12, "dock_clearance": 20,
              "anchor_spacing": 15, "anchors_max": 6, "min_anchors": 3, "min_flood_cells": 400, "ttl_days": 30 },
    "spawn_sight": { "min_player_distance": 30, "hard_min_distance": 15 },
    "dormancy": { "required": true, "fallback": "instance", "wake_margin_seconds": 600,
                  "keep_types": ["sb2_company_crew", "sb2_faction_guard"], "despawn_types": ["sb2_faction_official", "sb2_faction_merchant", "sb2_customs_officer"] },
    "backup": { "required": true, "timeout_seconds": 45, "keep": 3, "max_mb": 200 }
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

Validácia: všetky `*_mult` > 0, `waves_min ≤ waves_max ≤ 6`, `alive_cap_max ≤ 24` (ako nájazdy), `revolt_p_max ≤ 0,5`, `seize_share ∈ [0, 0,8]`, reputácie v [−1000, 0], `field.mode ∈ {station_first, instance_only}`, `spawn_min_path < spawn_max_path ≤ half_w`, `min_anchors ≤ anchors_max`, `countdown_seconds ≥ 20`, `dormancy.fallback ∈ {instance, invulnerable}`. Neplatný config = útoky vypnuté s jasnou chybou.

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
    "field": { "mode": "station", "world_id": "InstanceWorld:spacestation_weapons:5c1e…", "point": [1024, 530], "point_kind": "sb2_market",
               "anchors": [[930, 528], [1110, 512], [1150, 540], [902, 560], [1080, 576]], "dormant_n": 17, "backup": "sb2_backups/…_asl_as_12_….world",
               "reason": null },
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

Stavy `active.state`: `preparing` (záznam vytvorený, čaká director na stanici alebo check-in v náhradnej instancii, `prepare_timeout_seconds` 300) → `countdown` (odpočet, záloha, uspatie; iba `field.mode = station`) → `running` → `resolved_live` | `resolved_abstract` | `retreated` | `expired` (nikto neprišiel: ako ústup bez reputačnej zmeny navyše, cena prepadá) | `aborted` (záloha zlyhala: cena sa vráti, bez následkov) → záznam sa presunie do `history` (kruh 20).

### 8.2a World property na svete stanice (schema 1, ≤ 4 KB spolu)

```json
"sb2_asl_field": { "v": 1, "mod_version": "…", "config_hash": "…", "scanned_day": 149,
                   "point": [1024, 530], "point_kind": "sb2_market", "anchors": [[930, 528], [1110, 512], [1150, 540]],
                   "verdict": "station", "reason": null, "flood_cells": 3120 }

"sb2_asl_world": { "v": 1, "assault_id": "as_12", "state": "running",
                   "started_clock": 3121.5, "dormant": [4411, 4412, 4420], "dormant_tag": "sb2_asl_as_12",
                   "snapshot": { "spacevillager": 14, "militarygoodstrader": 1, "spacemerchant": 1, "transpondervendor": 1 },
                   "spawned": [5120, 5121], "presence": "hidden", "backup": "…_asl_as_12_….world" }
```

`state`: `countdown` → `running` → `cleanup` → `closed`. Neznáma `v` = útok na tomto svete sa nespustí (verdikt `instance`, log), upratanie ostatných kľúčov beží ďalej (no silent failure). Host je zdrojom pravdy o výsledku; denník sveta iba o tom, čo treba na svete upratať.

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
preparing ──director na stanici──► countdown ──záloha done, uspatie ok──► running
countdown ──záloha zlyhala──► aborted (cena vrátená)
preparing / countdown ──F64/F66 chýba, prieskum neprešiel──► instancia: preparing ──prvý check-in──► running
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
| `sb2.asl.survey { station_id }` | pane (klient na stanici) → agent stanice (entity message) | `{ ok, verdict, reason?, point_kind, anchors_n, dormant_n, pending? }` (spustí alebo vráti prieskum 3.6.2, zapíše `sb2_asl_field`) |
| `assaultPreview { station_id, mercs, field? }` | pane → host | `{ ok, pre = [[id, ok, reason?]], defence = { d, rows }, battle, field, cost, consequences, peaceful, war_declaration?, seq }` (bez zmeny stavu; `field` z prieskumu alebo „neznáme“) |
| `sb2.asl.begin { assault_id, token, spec }` | host → svet stanice (cez prítomného iniciátora a agenta, vzor relay) | `{ ok }` / `reason = no_dormancy|no_backup|field|busy` → host prepne na instanciu |
| `assaultCountdown { v, assault_id, token, backup = done|failed, dormant_n, reason? }` | director → host | host: `running` alebo `aborted` |
| `assaultStart { v, op_id, station_id, mercs, preview_seq, confirm_war }` | člen → host | `{ ok, assault_id, warp, token }` / `reason = odds_changed|precondition|insufficient|busy|politics|confirm_war` |
| `assaultCheckin { assault_id \| uuid }` | klient na stanici (alebo v náhradnej instancii) → host | `{ ok, spec, token, resume? }` / `reason = finished|not_member|wrong_system|join_closed` |
| `assaultProgress { v, assault_id, token, wave, cleared, hold, players, mercs_alive, empty? }` | director → host | – (heartbeat) |
| `assaultResult { v, assault_id, token, result_id, outcome, hold, waves_cleared, waves_total, participants, mercs_alive }` | director → host | dedupe `result_id`, prvý vyhráva |
| `assaultRetreat { v, op_id, assault_id }` | pripojený člen → host | `{ ok }` |
| `assaultRestore { v, op_id, station_id, backup }` | host/admin (`/sb2 assault restore`) → universe host | `{ ok, pending? }` / `reason = not_admin|no_backup|loaded` (3.7.3) |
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
| **Save-scumming (SP):** uložiť, zaútočiť, pri prehre vypnúť hru | cena sa strhne a záznam `preparing` sa **flushne** (`root.flushModStorage`, F34) pred odpočtom; mod storage nie je súčasť savu hráča, takže návrat k staršiemu `player` savu útok nevráti; zabitie procesu počas boja = pri ďalšom štarte hosta `running` bez heartbeatu → abstraktné dokončenie s posledným progressom (5.7). Ručná obnova zálohy priečinka storage je mimo rozsahu (ako každá úprava savu) |
| **Odchod zo sveta**, keď sa darí zle | abstraktné dokončenie s aktuálnym stavom (5.7): odchod nezachráni ani nepokazí nič navyše; HUD ukazuje tú šancu vopred |
| Odchod a návrat kvôli resetu vlny | vyčistené vlny sa neopakujú, `hold` ostáva, rozbehnutá vlna sa začne znova s plným rozpočtom (nie menším) |
| **Výmena hostiteľa v co-ope** | galaxia (mod storage) je na stroji hostiteľa; iný hostiteľ = iná galaxia, útok sa nedá „preniesť“. Ak hostiteľ odíde počas boja, svet stanice sa uvoľní (director a obrancovia zaniknú, NPC sa zobudia) a jeho ďalší štart uzavrie útok abstraktne. Klient bez tokenu nevie poslať výsledok |
| Opakovaný vstup / farmenie veliteľa | jeden útok = jeden výsledok (dedupe `result_id`); po výsledku denník sveta `closed` a nová návšteva nespawne nič; `dropPools: []` okrem veliteľa; cooldowny stanice a galaxie |
| **Návrat zálohy sveta ako „undo“ prehry** | záloha (F66) obsahuje iba svet stanice; výsledok, cena, reputácia a okupácia sú v mod storage, ktoré návrat nemení; návrat smie iba host/admin a iba pri nájdenej chybe (3.7.3) |
| Útok spustený kvôli uspatiu (napr. aby obchodník „zmizol“ pri queste) | útok stojí cenu, vojnu a cooldown; uspatie nemení stav NPC ani questov |
| Zabitie uspatého NPC | nemožné (F64: nie je terč, nedá sa zraniť); ak sa stane (chyba), F12 to nahlási a ponúkne sa návrat zálohy |
| Nepripojený co-op hráč „pomáha“ bez rizika reputácie | nedrží bod (držanie počíta iba pripojených), nie je účastník; jeho zabitia obrancov idú do reputácie cez F12 ako vždy |
| „Pribehnúť a držať“ | posádka bodu pri štarte, držanie iba bez obrancov v okruhu, vlny pokračujú až do výhry, zúfalý protiúder od 75 % |
| Kempovanie za žoldniermi | žoldnieri nedržia bod; bod drží iba hráč |
| Zámerne menšia vlna (skrytý co-op hráč) | škálovanie pri štarte každej vlny podľa hráčov na stanici (pripojených aj nepripojených; nepripojený sa tým nevyhne väčšej vlne) |
| Stavanie turretov a opevnení na stanici | `protected` dungeon stanice: nedá sa ťažiť ani klásť (vanilla ochrana, overené `protected: true`); hráčske deploy-turrety (items) fungujú ako vanilla, sú súčasť výbavy |
| Kempovanie pri nástupných bodoch | body sa vyberajú pri každom spawne mimo dohľadu hráčov (3.4 bod 3); ak hráč stojí pri všetkých, použije sa najvzdialenejší bod, nikdy bližšie ako 15 dlaždíc |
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
| Prieskum bojiska (`sb2_asl_field.scan`) | raz na stanicu za `ttl_days` (30) alebo pri zlyhaní overenia | ≤ 12 000 buniek × 2–4 dotazy dlaždíc, po častiach s rozpočtom 0,5 ms/tick (~1–2 s); overenie pri štarte 6 × 6 dotazov |
| Uspatie a prebudenie | 2× za útok | jeden `npcQuery` + jeden `monsterQuery` cez svet stanice (≤ ~40 NPC) a jedno volanie F64 |
| Záloha sveta (F66) | 1× za útok | mimo hlavného vlákna (kópia súboru jednotiek MB); hlavné vlákno iba flush sektorov |
| Denný krok 2c/3b | raz za deň | O(okupácie ≤ 8 + frakcie ≤ 10) ≈ < 0,3 ms (porovnaj fázy denného kroku v `performance-baseline.md` 7) |
| Director | `scriptDelta` 10 (6×/s), držanie a heartbeat 1 Hz | filter živých (≤ 20), 1 `entityQuery` v `point_radius` za sekundu; spawn 1 / 0,5 s: rovnaký rád ako nájazdy (`raids.md` 11) |
| Obrancovia | vanilla NPC AI | strop 20 živých (tvrdý, validovaný ≤ 24) |
| `sb2_control_point` | bez `update` (stav posiela director pri zmene) | ~0 |
| Zrkadlo `as` | pri zmene, throttle 10 s (2 s počas boja) | ≤ 400 B |
| Úložisko | flush pri štarte a výsledku + denný flush | ≤ 16 KiB |

Nič nebeží per frame mimo boja (stanica alebo náhradná instancia). Ak F18 (`/sb2 perf`) ukáže director nad 1 ms, znižuje sa `alive_cap` v configu.

---

## 12. Edge cases a zlyhania (no silent failures)

| Situácia | Správanie |
|---|---|
| Config neplatný | útoky vypnuté, banner v paneli „Útoky vypnuté: chyba configu (pole X)“, log raz |
| Schéma stavu neznáma / migrácia zlyhala | fail-closed (útoky a okupácie zmrazené, žiadny zápis), záloha `*.bak`, jasná chyba v logu a paneli |
| Instance world `sb2_enc_assault` chýba (patch sa neuplatnil, R7a) | náhrada nedostupná: stanice, ktoré neprejdú prieskumom alebo bez F64/F66, majú Štart neaktívny s dôvodom `unavailable`; kontrola pri `init` hosta (`root.assetExists` dungeonu) |
| Engine bez F64 alebo F66 | boj na stanici sa nespustí, karta povie „boj v obrannom prstenci: engine nemá uspatie/zálohu“ (3.8) |
| Prieskum bojiska zlyhá (výnimka, svet sa uvoľnil počas záplavy) | verdikt sa nezapíše, karta „prieskum nedokončený, otvorte znova“; pri štarte sa prieskum zopakuje počas odpočtu, pri ďalšom zlyhaní náhrada 3.8 |
| Záloha zlyhá (disk plný, práva) | `aborted`, cena vrátená, Deník `assault.aborted` s dôvodom, log error; nič sa neuspí ani nespawne |
| Director zanikol (pád hosta, uvoľnený svet stanice) | bez heartbeatu `heartbeat_timeout` + grace → abstraktné dokončenie, `assault.won/lost` s `mode = abstract`; svet stanice sa uprace pri najbližšom načítaní (3.7.6), NPC sú bdelé, lebo uspatie sa neukladá |
| Po boji chýba perzistentné NPC (snímka nesedí) | log error `sb2_asl_npc_missing` s typom a počtom, banner hostovi s ponukou `/sb2 assault restore` (3.7.3), výsledok útoku platí |
| Hráč obchoduje pri štarte odpočtu | okno obchodníka sa zavrie pri uspatí (entita zmizne), nákup, ktorý už prebehol, platí (vanilla) |
| Dva útoky na tú istú stanicu (starý denník sveta nie je `closed`) | najprv upratanie starého (3.7.6), až potom odpočet nového; `max_active_assaults` 1 to v praxi vylučuje |
| Výsledok príde po dennom kroku | platí (útok nie je viazaný na deň); efekty 2c/3b sa aplikujú v ďalšom kroku |
| Dva výsledky (director + fallback) | dedupe `result_id`, prvý vyhráva, druhý `duplicate` (info log) |
| Stanica počas útoku zmení vlastníka (FIS denný krok, iná frakcia ju prebrala) | útok dobehne; pri výhre sa `seize` urobí proti **aktuálnemu** vlastníkovi, reputácia padá u frakcie, s ktorou hráč bojoval (zo `spec`), Deník to povie („Apex stratil Fenrir medzičasom v prospech Hylotlov“) |
| Stanica zmizne z registra (svet zmazaný, strop auto-staníc) | okupácia sa ukončí s udalosťou `assault.occupation_ended` dôvod `station_gone`, posádka prestane účtovať |
| Firma nemá na posádku | zaplatí sa, čo sa dá; nezaplatená úroveň klesne o 1 s hlásením (nikdy ticho), U sa prepočíta |
| Frakcia F zmizne z configu | okupácia pokračuje bez protiútoku; `from_faction` ostane ako text; log warn raz |
| FIS external zlyhá (idempotencia) | `pending_external` s id `assault:<id>:<kind>`, opakuje sa v ďalšom kroku; `external_applied` FIS zabráni dvojitému prevodu |
| Hráč zomrie na stanici (alebo v náhradnej instancii) | vanilla respawn na lodi, bez straty itemov (`disableDeathDrops` staníc), návrat príletom podľa 3.3 |
| Všetci zomrú naraz | nie je to prehra; `hold` klesá, kým niekto nepríde, limit beží |
| Odstránenie modu | svet stanice nemá trvalé zmeny od útoku (obrancovia a director sú neperzistentní, uspatie sa neukladá, world properties `sb2_asl_*` sú neškodné); náhradná instancia je dočasná (`tempWorldDeleteTime`); F56/F50 chránia ostatné svety |

---

## 13. Engine (návrh riadkov pre `docs/engine-fork.md` sekciu 3; doc sa tu needituje)

**Revízia v1.1:** boj na skutočnej stanici v A0 potrebuje **F64 (uspatie) a F66 (záloha sveta)**; bez nich útok beží v náhradnej instancii (3.8), takže A0 je hrateľné aj pred ich zlúčením. Ostatné ostáva: stav v mod storage (F34), správy cez universe host (F2), zrkadlo F4, smrť veliteľa F12 a boss bar F11. Voliteľne: F51 (rádio s tlačidlom „Pripojiť sa“), F62 (vyhostenie a evakuácia), F63 (prstenec priebehu nad bodom), F33 (obrancovia cielia iba pripojených, 3.7.4), F20 (štít stanice ako modifikátor obrany, A3).

Najvyššie obsadené číslo pri písaní: F65 (tento doc, v1); nové riadky F66–F67. `docs/planet-conquest.md` pokračuje od F68.

| # | Funkcia | Prečo Lua nestačí | Náročnosť (odhad) | Upstream | Fáza |
|---|---|---|---|---|---|
| F64 | **Dočasné uspatie entít sveta** (spresnené v1.1): `world.setEntitiesDormant(ids, dormant, opts?) -> { ok = [id], skipped = [[id, reason]] }`, `opts = { wakeAfter = s (default 1800, strop 3600), tag = string, hidden = bool (default true) }`; `world.isEntityDormant(id)`, `world.dormantEntities(tag?)`. Iba server, iba NPC a monštrá (hráč, objekt, stagehand, projektil → `skipped` s `kind`). Uspatá entita: neprebieha `update` skriptu ani AI/behavior, pohyb zmrazený (bez gravitácie a kolízií s inými), **nedá sa zraniť** (hit testy ju preskočia), `entityQuery`/`npcQuery`/`monsterQuery` ju nevrátia bez `{ includeDormant = true }` (teda nie je cieľ AI ani turretov), interakcia vráti „nič“; pri `hidden = true` sa klientom prestane posielať (zmizne ako mimo dosahu) a po prebudení sa znova pošle, pri `hidden = false` ostane viditeľná a zmrazená. `storage`, inventár, zdravie, status efekty (čas ephemeral efektov stojí), questy a poloha sa nemenia. **Príznak sa neserializuje**: pri uložení sektora sa entita zapíše bdelá, po reštarte alebo uvoľnení sveta je bdelá. Prebudenie: `dt` prvého `update` je orezaný (žiadny dobeh časovačov). `wakeAfter` je poistka proti zaniknutému directorovi. Log: jeden `info` riadok na volanie (počet, tag) | skript nevie entitu vyradiť zo simulácie, dotazov a zobrazenia bez jej zabitia alebo despawnu; despawn stratí `storage` a unique id perzistentných FU/vanilla NPC (obchodníci, questové NPC) | M | možno | **A0, povinné pre boj na stanici** (bez neho náhrada 3.8); neskôr aj `planet-conquest.md` |
| F65 | Zóna s počtom entít podľa tímu bez Lua dotazu: `world.watchRegion(rect, { teams })` → callback pri zmene počtu (hráči/obrancovia) | 1 Hz `entityQuery` v Lua stačí (≤ 20 NPC); zmysel má iba pri viacerých bodoch naraz (A3: dva až tri body) | S | možno | A3, **iba ak** meranie F18 ukáže director nad 0,5 ms |
| F66 | **Záloha a návrat súboru sveta na požiadanie** (vyčlenená záložná časť F21, ktorú F21 potom použije): `world.backupWorld(tag) -> handle` (server, world kontext: zapíše sektory na disk, potom kópia súboru sveta mimo hlavného vlákna do `<storage>/sb2_backups/<worldKey>_<tag>_<čas>.world`), `world.backupStatus(handle) -> "pending" | "done", path | "failed", err`; `universe.listWorldBackups(worldId) -> [{ path, tag, time, bytes }]`; `universe.restoreWorldBackup(worldId, path) -> true | nil, err` iba ak svet **nie je načítaný** (inak `"loaded"`), pôvodný súbor sa presunie na `*.pre_restore`; `universe.deleteWorldBackup(path)`. Cesty iba v `sb2_backups`, meno redukované na `[a-z0-9_-]` (vzor F9), limit `backupMaxBytes` v `universe_server.config` | Lua nemá prístup k súborom sveta ani k flush sektorov; kópia počas zápisu sektora by bola nekonzistentná | S–M | možno (odolnosť) | **A0, povinné pre boj na stanici**; terraformácia T2 (F21) a `planet-conquest.md` ho použijú |
| F67 | Natívny prieskum stojných bodov: `world.findStandingPoints(origin, rect, opts) -> [{ pos, pathLength }]` (záplava po bunkách, filtre 3.6.2 v C++) | Lua záplava 12 000 buniek po častiach stačí (~1–2 s, 0,5 ms/tick); C++ by to urobil v jednom ticku | S | možno | voliteľné, **iba ak** sonda S-A5 ukáže prieskum nad 3 s alebo nad rozpočet |

Test riadkov: **F64** gtest: uspatá entita sa nepohne, neprijme poškodenie, nie je v `entityQuery` (je s `includeDormant`), interakcia vráti nič, po prebudení pokračuje s pôvodným `storage`; uloženie sektora počas uspatia + reštart = bdelá; `wakeAfter` ju zobudí; hráč/objekt → `skipped`. In-game: útok na vanilla stanicu, obchodník po boji predáva rovnaký sortiment, počty NPC sedia so snímkou. **F65** gtest callbacku pri vstupe a výstupe entity daného tímu + porovnanie času s Lua dotazom. **F66** gtest: záloha počas zápisu sektora je konzistentná (načíta sa), `restore` odmietne načítaný svet, obnovený svet sa načíta a `*.pre_restore` existuje, meno mimo `[a-z0-9_-]` sa zredukuje, cesta mimo `sb2_backups` sa odmietne. **F67** gtest na syntetickom svete (chodba, otvorený priestor, kvapalina) a zhoda s Lua `sb2_asl_field.scan`.

**Zmenené oproti v1:** v1 zamietla „snapshot a návrat sveta cudzej stanice po boji“ ako mechanizmus boja. Ostáva zamietnuté **ako mechanizmus** (boj sa nespolieha na návrat, svet sa počas boja nemení): F66 je iba poistka pre prípad chyby a F64 zaručí, že FU/vanilla NPC počas boja neumierajú.

---

## 14. Fázy

| Fáza | Verzia | Obsah | Závislosti |
|---|---|---|---|
| **A0 – „Útok“** (minimálne hrateľné, hneď po P1) | v1.0 | podmienky P1–P11, vyhlásenie vojny, sila obrany s riadkami, panel v termináli, cena a žoldnieri, **boj na skutočnej stanici** (prieskum bojiska 3.6, odpočet, uspatie F64, záloha F66, denník sveta a upratanie 3.7), náhradná instancia `sb2_enc_assault` s jednou generickou šablónou `sb2_assault_ring` (3.8), `sb2_assault_director` nad `sb2_wave_core` (mód `hold`), obrancovia (raider typy alebo minimálna sada `sb2_defender_*`), veliteľ, HUD, odchod a abstraktné dokončenie, ústup, výhra → okupácia (U, posádka, vzbura abstraktne, koniec okupácie), prehra a posmelenie, reputácia, reakcie frakcií (stĺpec „bez povahy“), ceny, Deník, zrkadlo `as`, anti-exploit | Player Power P0+P1 (`@co`, `co_war`, krivda, C-pravidlá, kniha), reputácia 05 (kód), Event Log, F2/F4/F12/F34; **F64 a F66 pre boj na stanici** (bez nich iba náhrada 3.8); `sb2_wave_core` z eskorty B0 alebo nájazdov B (čo bude skôr; ak ani jedno, A0 ho napíše podľa `convoy-escort-b.md` 9); `sb2_raider_*` z nájazdov B voliteľne |
| **A1 – „Obliehanie“** (s P2) | v1.0 | blokáda flotilou znižuje `D`, flotila ako spojenci v boji a v abstraktnom `A`, Stráž znižuje U a pomáha pri vzbure, protiútok C2a abstraktne, veliteľský pult ako vstup, reakcie podľa povahy (v1.0 personality), mapa: šrafa okupácie | A0, P2, personality (v1.0) |
| **A2 – „Obrana okupácie naživo“** | v1.0+ | „Pripojiť sa“ k vzbure a protiútoku (priamo na okupovanej stanici v móde `defend`, nájazd v obrátenom smere; náhrada 3.8), šablóny podľa roly stanice (baňa, huta, továreň, uzol), obranné turrety stanice, ktoré sa dajú vyradiť, gang ako tretia strana v boji | A1, nájazdy B, gangy 27 |
| **A3 – „Viac bodov a štít“** | v2.0 | viac riadiacich bodov naraz (dok, hala, reaktor; F65 iba ak treba), štít stanice F20 ako modifikátor, vonkajšia fáza vo vesmírnom combate (ak existuje); boj na našich staniciach `sb2_station_*` je od A0 (3.1 C) | A2, obsah C2, F20, Tactical Space Combat |

A0 je úplná hra: útok, výsledok a okupácia fungujú aj bez flotily a bez živej obrany okupácie; bez F64/F66 v engine beží v náhradnej instancii, s nimi na skutočnej stanici. Brzda z `CLAUDE.md` platí: kód až po P1 v hre.

**Sondy pred A0 (in-game, lokálne):** S-A1 spawn directora na svete stanice cez agenta a check-in (v instancii, ak eskorta B0 už overila, preskočiť); S-A2 `protected` dungeon stanice zabráni kladeniu a kopaniu hráčom aj počas boja; S-A3 `sb2_raid_advance` s cieľom = bod (obrancovia sa zhromaždia pri bode, nezaseknú sa na dverách staníc); S-A4 `root.flushModStorage` po štarte + zabitie procesu → záznam prežije; **S-A5** prieskum bojiska na všetkých 5 vanilla staniciach (s FU) a na jednej `sb2_station_*`: verdikt, počet bodov, čas záplavy, body vizuálne v chodbách (debug značky), nie v doku ani vo vákuu; **S-A6** F64 na obchodníkovi a `spacevillager`: zmizne, obrancovia ho ignorujú, po prebudení rovnaký sortiment a poloha, reštart počas uspatia = bdelý; **S-A7** F66 záloha počas hry na stanici, `restore` na uvoľnenom svete, svet sa načíta.

**Výsledky sond** (admin príkazy `/sb2 probe …`, log `[SB2_ASL_PROBE]`, postup `docs/in-game-test-checklist.md` blok 23; prieskum beží skutočným algoritmom `mod/scripts/sb2_asl_field.lua`, ktorý A0 prevezme, čísla v `mod/configs/sb2_probes.config:field` = `sb2_assault.config:field` tohto docu):

| Sonda | Príkaz | Stav | Výsledok |
|---|---|---|---|
| S-A1 spawn directora a check-in | – | pokryté eskortou B0 (`/sb2 escortprobe`), ak prešla | – |
| S-A2 `protected` dungeon stanice | `/sb2 probe field` (riadok `S-A2`, `isTileProtected` a `dungeonId` bodu); kopanie a kladenie ručne | čaká na test | – |
| S-A3 `sb2_raid_advance` k bodu | – | čaká na nájazdy B (skript neexistuje) | – |
| S-A4 `root.flushModStorage` + zabitie procesu | – | pokryté blokmi 1 a 3 checklistu (úložisko, F42) | – |
| **S-A5** prieskum bojiska (5 vanilla staníc s FU + 1 `sb2_station_*`) | `/sb2 probe field [here]` | čaká na test | verdikt, počet bodov, `elapsed_s`, `avg_ms_per_tick`, `f67` za každú stanicu; screenshot `/debug` bodov |
| S-A6 F64 uspatie | `/sb2 probe caps` ukáže, či engine F64 má | čaká na F64 (PENDING) | – |
| S-A7 F66 záloha a návrat | `/sb2 probe caps` | čaká na F66 (PENDING) | – |

---

## 15. Otvorené otázky pre autora (s navrhnutou odpoveďou)

Revízia v1.1: otázky 1, 10 a 11 majú **zmenenú** odpoveď, 17–22 sú nové. Ostatné platia bez zmeny.

| # | Otázka | Návrh |
|---|---|---|
| 1 | Bojovať na skutočnom svete stanice, alebo v osobitnej instancii? **(zmenené v1.1)** | **na skutočnej stanici od A0** (3.1): dlaždice chráni dungeon stanice, NPC sa uspia (F64), záloha sveta (F66), generický prieskum bojiska; instancia `sb2_enc_assault` iba ako náhrada (3.8). Pôvodne: instancia |
| 2 | Musí byť firma vo vojne alebo Nepriateľ, aby mohla útočiť? | nie; útok je dovolený vždy, ale bez vojny/Nepriateľa je to **vyhlásenie vojny** s vypísanými následkami a dvojitým potvrdením (4.2) |
| 3 | Ochrana začiatku hry? | hlavná stanica domovskej frakcie (rasa ktoréhokoľvek aktívneho člena) chránená do úrovne **Koncern**; ostatné stanice domovskej frakcie napadnuteľné (aj „prvá planéta pod Ľuďmi“, ak nie je hlavná; osady na planétach rieši `planet-conquest.md`) |
| 4 | Sila obrany: `2 + 1,5 × tier + 6 × vplyv + 0,5 × agresia` s násobkami (hlavná 1,3, vojna 0,85, blokáda do 0,65, posmelenie 1,15) a gangom? | áno ako prvý odhad; kalibrovať tak, aby sólo hráč s výbavou tieru systému a 2 žoldniermi vyhral stanicu tier 4 bez gangu v ~70 % pokusov |
| 5 | Podmienka výhry: držať riadiaci bod N sekúnd (150 + 15 × tier), alebo poraziť všetky vlny? | **držať bod**; vlny prichádzajú, kým bod nie je váš; zúfalý protiúder od 75 %; žoldnieri bod nedržia |
| 6 | Cena: 1 500 px × tier výsadok + 1 200 px za žoldniera, bez vrátenia? | áno; zámerne lacnejšie v pixeloch ako investícia, drahšie v reputácii a stabilite (sekcia 10); jediné vrátenie je `aborted` (záloha zlyhala, boj sa nezačal) |
| 7 | Výhra: vlastníctvo hneď, prevod 50 % vplyvu vlastníka na firmu, reputácia −1000 (dno)? | áno; vlastníctvo hneď (UI, obchodník), FIS v najbližšom dennom kroku; reputácia na dno u frakcie, s ktorou hráč bojoval |
| 8 | Okupácia: nepokoje 30 + 50 × vplyv bývalého vlastníka, koniec pri ≤ 20, posádka 80 px × tier za úroveň a deň, vzbura od 60? | áno; s posádkou 2 typicky ~5 dní, bez posádky nepokoje rastú a prichádza vzbura (predvídateľne, s percentom na zajtra) |
| 9 | Ako ďaleko ísť s reakciami ostatných frakcií pred v1.0 personalitami? | pred v1.0 stĺpec „bez povahy“ (nepriatelia vlastníka +50 reputácie, susedia krivda +0,10); povahy od A1; strop 6 riadkov za útok |
| 10 | Odchod všetkých hráčov: abstraktné dokončenie so šancou z `hold`, žoldnierov a zvyšných vĺn, alebo automatická prehra? **(spresnené v1.1)** | **abstraktné dokončenie** (vzor nájazdov): šanca je stále v HUD; tlačidlo Ústup pre vedomý koniec s menšou stratou. Nové: ak sa svet stanice uvoľní, director a obrancovia zaniknú a NPC sa zobudia samy; svet sa uprace pri najbližšom načítaní (3.7.5, 3.7.6) |
| 11 | Môže sa pridať hosť, ktorý nie je člen firmy? **(spresnené v1.1)** | áno ako dobrovoľník: bojuje, reputácia u vlastníka mu klesá rovnako, nie je účastník pre zdroje firmy. Nové: kto je na stanici a nepripojí sa, je v bojovej zóne (bez F33 naň obrancovia strieľajú), preto odpočet s voľbou Pripojiť sa / Odletieť (3.7.4) |
| 12 | Kto smie spustiť útok v co-ope? | ktorýkoľvek člen podľa `politics_by` (default `members`) s dvojitým potvrdením a oznámením všetkým (ako vojna/blokáda v `player-power.md` 15) |
| 13 | Peacekeeper stanice ako ciele? | nie (default `untakeable_tags: ["peacekeeper"]`); sú to centrá vanilla bounty a „mierové“ stanice, útok na ne by pôsobil proti fikcii; config to dovolí zmeniť |
| 14 | Protiútok frakcie na okupovanú stanicu: od A0 alebo až s flotilou? | **A1** (vypnutý v A0 cez `counter.enabled = false`); v A0 stačí vzbura a obliehanie `player-power.md` 5.2, aby okupácia mala riziko |
| 15 | Má mierová ponuka C1 požadovať vrátenie dobytej stanice? | nie v A0–A1 (mier ukončí vojnu, stanica ostáva); v2.0 s agendami frakcií ako voliteľná podmienka mieru „vráťte Fenrir Hub“ |
| 16 | Riadok v roadmape: nové číslo, alebo rozšírenie 34 Player Power? | **rozšírenie 34** (zdieľa `@co`, `co_war`, krivdu a knihu); riadok v tabuľke nápadov s odkazom sem |
| 17 | Dĺžka odpočtu pred bojom? *(nová)* | **60 s**, ak sú na stanici nepripojení hráči (čas odletieť alebo sa pripojiť, záloha sveta), **20 s**, ak sú tam iba pripojení |
| 18 | Bez F64: radšej instancia, alebo boj na stanici s Lua náhradou (status `invulnerable` na NPC)? *(nová)* | **instancia** (`dormancy.fallback = "instance"`); Lua náhrada nechá NPC pobehovať bojom a obrancov na ne mieriť, to je horší zážitok ako prstenec; autor ju môže zapnúť configom na skúšku |
| 19 | Návrat zálohy sveta automaticky pri chybe, alebo iba na príkaz? *(nová)* | **iba na príkaz** hosta/admina (`/sb2 assault restore`), s bannerom, keď kontrola nájde chybu; automatický návrat by mohol zmazať legitímne zmeny a mätie |
| 20 | Obrancovia strieľajú aj na nepripojených hráčov na stanici? *(nová)* | bez F33 áno (vanilla tímy to inak nevedia) a odpočet ich na to upozorní; s F33 iba na pripojených a na toho, kto ich zraní |
| 21 | Čo ak prieskum vyberie v hre zlé body (dok, slepá chodba)? *(nová)* | sonda S-A5 na všetkých vanilla staniciach pred A0; v hre admin zoznam `field.instance_only` a `/sb2 assault field show` (debug značky bodov); úprava čísiel `scan` v configu bez kódu |
| 22 | Uspaté NPC: zmiznúť (klienti ich nevidia), alebo ostať viditeľné a zmrazené? *(nová)* | **zmiznúť** s efektom „ukryli sa“: zmrazené postavy v boji by pôsobili ako chyba a hráč by na ne strieľal; viditeľnosť je parameter F64 (`hidden = true` default) |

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
13. Pád hosta: `running` bez heartbeatu → abstraktné dokončenie v dennom kroku; `preparing` po 300 s → `expired` bez vrátenia ceny; `countdown` so zlyhanou zálohou → `aborted` s vrátením ceny (jediný prípad).
13a. Prieskum bojiska `sb2_asl_field.scan` nad syntetickými mriežkami (adaptér dotazov ako tabuľka): chodba so 6 bodmi → `station`; otvorený priestor (záplava narazí na okraj) → `open_space`; malá miestnosť → `too_small`; body bližšie ako `dock_clearance` k príletu sa vyradia; `anchor_spacing` a striedanie strán; rozpočet po častiach dá rovnaký výsledok ako naraz; `pickPoint` poradie terminál > automat > agent a `point_min_standing`.
13b. Výber NPC na uspatie: `keep_types` a `despawn_types` sa vylúčia, posádka hráča tiež; snímka počtov; porovnanie snímky po prebudení (chýba 1 obchodník → chyba `npc_missing`).
13c. Denník sveta `sb2_asl_world`: upratanie je idempotentné (dvakrát za sebou = rovnaký stav), pri `closed` nerobí nič, pri neznámej `v` nespustí útok; upratanie pri `init` sveta po simulovanom páde.
13d. Výber nástupného bodu pri spawne: hráč do 30 dlaždíc alebo voľná čiara → ďalší bod; všetky viditeľné → najvzdialenejší ≥ 15.
14. Schéma: neznáma verzia → fail-closed; migrácia prázdneho stavu; orezanie histórie pri strope bez straty okupácií.
15. i18n: všetky nové kľúče v en/sk/cs s rovnakými placeholdermi (existujúci test).

### 16.2 In-game (autor, fork build v `C:\Users\rasti\sb2_engine`, hra pri inštalácii vypnutá)

1. Inštalácia (`python3 tools/local_dev.py install` pri vypnutej hre), založiť firmu, admin: nastaviť reputáciu u Apexu na −400 a vplyv Apexu na testovacej stanici tier 4 na 48 %.
2. Terminál → Útok: podmienky ✓, sila obrany a riadky zodpovedajú 5.1, porovnanie s pokojnou cestou sa zobrazí. Zmeniť reputáciu na 0: karta ukáže blok „Vyhlásenie vojny“ a Štart vyžaduje dvojité potvrdenie.
3. Karta ukáže blok Bojisko: „priamo na stanici · riadiaci bod · N nástupných bodov · uspí sa …“ (prvé otvorenie: „prieskum bojiska…“ a potom výsledok). Admin `/sb2 assault field show`: debug značky bodov sú v chodbách, nie v doku ani vo vákuu.
4. Štart s 2 žoldniermi: pokladnica −8 400 px (kniha `assault_cost`, `assault_mercs`), odpočet 20 s (sólo), v logu záloha `…_asl_….world` existuje na disku; na konci odpočtu obchodníci a obyvatelia zmiznú s efektom, prezentačné stráže sa postavia k bodu, žoldnieri pri doku, brífing.
5. Pribehnúť na bod pred vyčistením posádky: pruh sa nehýbe („sporné“). Vyčistiť: pruh rastie; pri 75 % príde posledná vlna. Obrancovia sa zjavujú mimo dohľadu, nie pri hráčovi. Skúsiť kopať a klásť blok: nejde (chránený dungeon).
6. Výhra: rádio, hráč ostáva na stanici, obchodníci a obyvatelia sa zjavia na pôvodných miestach, obchodník má rovnaký sortiment a riadok „−5 % vaša stanica“, prezentačné NPC sú okupačná hliadka firmy, Územie ukáže „OKUPOVANÁ“, Deník obsahuje reťaz 7.5, v logu kontrola snímky NPC bez chyby.
6a. Sólo kalibrácia: 5 pokusov sólo s výbavou tieru systému a 2 žoldniermi na stanicu tier 4 bez gangu; zapísať výhry, čas, počet smrtí (cieľ ~70 % výhier, 8–14 min).
7. Co-op (2 hráči): druhý hráč je pri štarte na stanici a nepripojí sa: odpočet 60 s s voľbou, obrancovia naň strieľajú (bez F33), nie je účastník; potom sa pripojí cez HUD; ďalšia vlna je väčšia. Tretí pokus: druhý hráč priletí zo systému počas vlny 2 a pripojí sa z HUD pri prílete.
8. Odchod: počas vlny 3 obaja odídu na loď, HUD predtým ukazoval šancu N %; po 3 min Deník `assault.won/lost` s `mode = abstract`; pri ďalšej návšteve stanice sú všetci obchodníci na mieste a obrancovia nikde. Opakovať s návratom do 3 min: NPC sa znova uspia, pokračuje sa od vlny 3, `hold` ostal.
9. Zabitie procesu počas boja (Správca úloh), reštart: útok sa uzavrie abstraktne, pokladnica neobsahuje vrátenie; stanica po načítaní: obchodníci bdelí a na mieste, žiadni obrancovia, denník sveta `closed`, log bez chyby okrem info riadkov.
9a. Návrat zálohy (na kópii savu): `/sb2 assault restore <stanica>` pri načítanom svete → `pending`; po odlete všetkých a uvoľnení sveta sa súbor obnoví, `*.pre_restore` existuje, stanica sa načíta.
9b. Engine bez F64 (alebo config `dormancy.required` na neexistujúcu funkciu v teste): karta ukáže „boj v obrannom prstenci: engine nemá uspatie“, útok ide do instancie a funguje ako v1.
10. Okupácia: nastaviť posádku 2, prejsť 5 ekonomických dní (admin krok), U klesá podľa rozpisu v Území, potom „upevnenie“. Druhý pokus bez posádky: U rastie, pri 60+ sa objaví riziko vzbury s percentom a vzbura sa vyhodnotí.
11. Prehra: nechať vypršať limit; Apex posmelený (ďalší náhľad × 1,15), cooldown 14 dní na karte, cena +10 % „boje o stanicu“ 2 dni.
12. Reakcie: frakcia vo vojne s Apexom dostane +50 reputácie, sused +0,10 krivdy; oboje viditeľné v paneli frakcie a Deníku s dôvodom.
13. Odstránenie modu na kópii savu po útoku: svet stanice sa načíta, obchodníci na mieste, žiadne cudzie entity, náhradná instancia neexistuje.

---

## Status

- **Verzia**: v1.1 draft (revízia: boj na skutočnej stanici od A0)
- **Dátum**: 2027-01-01
- **Fáza**: **A0 implementované (2027-01-01), čaká na in-game test po teste Player Power P1** (checklist blok 24); autor schválil v1.1 so všetkými navrhnutými odpoveďami (sekcia 15, 2027-01-01); mockup v1 v scratchpade autora (nie v gite), mockup planét a osád v `docs/planet-conquest.md`
- **Kód A0**: `sb2_assault_config` (validácia `sb2_assault.config`), `sb2_assault_rules` (čisté: P1–P11, `D` s riadkami, plán boja, cena, `hold`, výber nástupného bodu, abstraktné dokončenie s deterministickým hodom, nepokoje, vzbura, reakcie 6.3, náhľad následkov, kontrola výsledku), `sb2_assault_state` (schéma 1, `sb2_assault_state`), `sb2_assault_host` (universe: karta, štart, platba cez knihu firmy, vyhlásenie vojny, check-in, ústup, posádka, reporty directora, časovače, denný krok 2c/3b, admin `/sb2 assault`), `sb2_assault_world` + `sb2_assault_world_main` (world kontext `sb2_world_assault`: prieskum bojiska cez `sb2_asl_field`, director s odpočtom, zálohou F66, uspatím F64, vlnami, držaním bodu, HUD, denník `sb2_asl_world` a upratanie), `sb2_assault_player` (player kontext `sb2_assault`: HUD, vyhostenie, otvorenie panela), `sb2_assault_view` + panel `interface/scripted/sb2_assault` (tlačidlo **Útok** v termináli), NPC `sb2_defender_trooper|gunner|medic|commander`, `sb2_assault_merc` so skriptom `sb2_defender_npc`; API mocnosti `ownerOf`, `stationInfo`, `companyInfo`, `stanceOf`, `declareWar`, `addGrievance`, `markOccupied`, `endOccupation`, `loseStation`, `stationTier`, `tierIndex`; reputácia `standing`, `groupStanding`, `external` s `id`/`no_party`; testy `mod/tests/sb2_assault_test.lua` (261 kontrol × Lua 5.1/5.3/5.4, director 0,001–0,004 ms za tick v syntetickom teste)
- **Odchýlky A0 od návrhu** (vedome, KNOWN_ISSUES):
  1. **Bez náhradnej inštancie** `sb2_enc_assault` (3.8): keď engine nemá F64/F66 alebo prieskum povie `instance` (málo bodov, otvorený priestor, malá alebo nechránená stanica, `instance_only`), karta ukáže dôvod a **Zaútočit** nejde. Inštancia príde s `sb2_wave_core` (eskorta B0 / nájazdy B).
  2. **Bez `sb2_wave_core`**: mód `hold` a vlny žijú v directore `sb2_assault_world` (world script kontext `sb2_world_assault`, nie stagehand); obrancovia sú minimálne `sb2_defender_*` s cieľom = riadiaci bod (poloha `spawn` pre `hostileguard`, nie `sb2_raid_advance`).
  3. **Frakčná stráž a úradník** (`sb2_faction_guard`, `sb2_faction_official`, zoznam `field.dormancy.enlist_types`) sa neuspia, ale prejdú k obrancom cez `world.callScriptedEntity(id, "sb2_asl_enlist", …)` (nie správa `sb2.asl.enlist`): nepriateľský tím, cieľ = riadiaci bod, zdravie `npcs.health_mult.guard|official`, počítajú sa ako posádka bodu pred vlnou (spawnuje sa iba `garrison − naverbovaní`). Colník a ostatné NPC stanice spia. Presence počas útoku stojí (world property `sb2_asl_active`: nespawnuje, neodvoláva). Prehra/ústup: preživší sa vrátia do normálu (`sb2_asl_release`), mŕtvych doplní presence neskôr. Výhra: frakčné NPC odídu a presence postaví **firemnú stráž** `sb2_company_guard` (0–3 podľa úrovne posádky okupácie, inak `company.default_guards`) a **úradníka** `sb2_company_official` (stav stanice: okupácia, nepokoje, posádka, clo; bez obchodu frakcie) v rase zakladateľa (vanilla, inak `company.species`) a farbe firmy. Nie `sb2_company_crew`: dáta idú doručením trhu (`power_rows.co` z `assault_host:presenceRow`), takže bez bežiaceho assault hosta firemné NPC nevzniknú. Strata stanice firmou = ďalšie doručenie bez `co` → frakčné NPC nového vlastníka.
  4. **Jedna správa world → host** `sb2.universe.assaultReport` (`kind = field|countdown|progress|result`, token) namiesto `assaultHeartbeat`/`assaultResult`; počas rozrobeného dňa ide do inboxu a spracuje ju tick.
  5. **Žoldnieri** sa zjavia pri iniciátorovi útoku (`spec.initiator`), inak pri prvom prihlásenom účastníkovi (nie pri doku); dok pre prieskum sa neposiela (filter `dock_clearance` sa v A0 nepoužije).
  6. `preparing` bez odpovede sveta 300 s → `expired` bez vrátenia ceny (16.1 bod 13); **odmietnutie** (`refused`: svet bez F64/F66, zlé bojisko, `busy`, odpoveď `ok=false` na `sb2.asl.begin`) a **zlyhaná záloha** → `aborted` s vrátením ceny, **iba ak boj ešte nebežal** (`started_clock == nil`); po štarte boja sa prerušenie (odmietnutý resume, `dormancy_failed`, admin reset) dokončí abstraktne bez vrátenia (admin reset zruší bez vrátenia).
  7. Sila gangu (C7) sa odhaduje konštantou 0,5, keď má frakcia aktívnu akciu `raid` proti stanici; blokáda flotilou (A1) je 0 dní.
  8. HUD je `ScriptPane` (nie `sb2_encounter_hud`), zrkadlo `as` sa neposiela (panel sa pýta `assaultStatus`); F51/F62/F63/F67 sa nepoužijú.
  9. Cenové eventy boja a nepokojov idú v najbližšom dennom kroku; platba posádky sa naplánuje v dennom kroku a zaúčtuje v hlavnom vlákne (tick), nikdy v rozrezanom dni.
  10. Protiútok (5.6, `counter.enabled = false`) a A1–A3 nie sú v A0.
- **Oprava po review A0 (2027-01-01)**: resume aj pre už prihláseného hráča po uvoľnení sveta; vrátenie ceny iba pred behom; uspatie sa obnovuje každých `refresh_seconds` a hneď po pauze (`wakeAfter` ≥ 3× refresh, bezpečnostné prebudenie pri páde ostáva); svet na `busy`/zlyhaný štart vždy pošle `refused` a povinný report opakuje, host číta odpoveď `sb2.asl.begin`; porovnanie snímky pri init sveta sa odloží o `init_compare_delay_seconds` a preskočí, keď región bojiska nie je načítaný (snímka iba v obdĺžniku bojiska); NPC z neskôr načítaných sektorov sa uspia (`sweep_seconds`); brífing posiela progress (heartbeat); grace/timeouty sa rátajú najskôr od štartu hosta; plný inbox a povinné reporty počas dňa = `busy`; zdravie obrancov po násobku plné, riadiaci bod sa nastaví pred `bmain` init; štart po platbe v `pcall` s vrátením a zapamätaným `op_id`; reputácia sa ukladá so stavom útoku; zálohy nad `backup.keep`/`max_mb` sa mažú (nie čakajúca na návrat, nie najnovšia); `Director:stop()` vyhostí hráčov; garrison pri zablokovanom mieste padne na riadiaci bod; panel číta limity z configu; kontrola merchant objektov v prieskume po 16 za tick.
- **Admin pomôcky**: `/sb2 assault test on|off` (bez ceny, podmienky iba zobrazené, odpočet 5 s, limit 300 s), `hold <s>`, `field <dôvod|off>` (simulácia odmietnutia; **`test on` je globálny pre celý vesmír a uložený**, vypnúť `test off`), `abstract`, `win`, `lose`, `unrest <0-100> [stanica]`, `restore` (záloha F66 sa vráti pri uvoľnení sveta), `reset` (cooldowny, zruší beh)
- **Cieľová release**: A0 a A1 v1.0 (A0 hneď po Player Power P1, A1 s P2), A2 v1.0+, A3 v2.0
- **Závislosti**: Player Power P0+P1, reputácia 05, Event Log, F2, F4, F12, F34; **F64 a F66 pre boj na stanici** (bez nich náhrada 3.8); `sb2_wave_core` (eskorta B0 alebo nájazdy B); voliteľne nájazdy B (`sb2_raider_*`), F33, F51, F62, F63, F67; A1 P2 a personality; A2 nájazdy B a gangy 27; A3 obsah C2, F20
- **Súvisiace zmeny mimo tohto docu** (pri schválení alebo implementácii): `docs/roadmap.md` (riadok v tabuľke nápadov; v1.1 upravený text „na skutočnej stanici“), `docs/engine-fork.md` (F64 spresnené a povinné pre A0, F65, nový F66 vyčlenený z F21, voliteľný F67; doplní autor), `docs/power-grid-pipes.md` a `docs/terraforming.md` (F21 používa F66 na zálohu), `docs/content-v05.md` (4.2: výnimka pre dočasný boj na cudzej stanici s uspatím; okupačná hliadka `sb2_company_crew`, repliky `presence.guard.assault_lost`, správa `sb2.asl.enlist` pre `sb2_faction_guard`), `docs/player-power.md` (stav `occupied`, `acquired`, API `ownerOf/markOccupied/endOccupation/loseStation`, pravidlo C2a, reakcia na pád hlavnej stanice), `docs/faction-reputation.md` (zdroje `assault_*`), `docs/influence-system.md` (`capital_station` voliteľne), `docs/convoy-escort-b.md` (mód `hold` a `defend` v `sb2_wave_core`, šablóna `sb2_enc_assault` ako náhrada namiesto rezervovanej `sb2_enc_station`), `docs/raids.md` (obrancovia = raider typy s cieľom bod), `docs/bosses.md` a F12 world kontext (krok `sb2_asl_world.cleanupOnInit`), `docs/event-log.md` (blok `// assault`, nový typ `assault.aborted`), `docs/planet-conquest.md` (používa bojisko 3.6–3.7)
