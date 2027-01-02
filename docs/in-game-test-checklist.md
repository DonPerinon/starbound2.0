# In-game test – checklist (fork, 2027-01-01)

Cieľ: overiť v hre všetko, čo je nainštalované vo forku a ešte nebežalo (mod PR #35–#64, fork PR #9–#23).
Bloky sú zoradené podľa dôležitosti: najprv bezpečnosť savu, potom cesty peňazí, potom zvyšok. Každý blok
má 3–8 krokov a trvá 3–15 minút. Stačí spraviť toľko blokov, koľko je čas, vždy od začiatku. Pri každom bloku
je, čo poslať späť: **screenshot** alebo len **„hotovo“**. Log si prečítam sám
(`C:\Users\rasti\sb2_engine\logs\starbound.log`).

**Už overené v hre (netreba opakovať):** nákup v automate zdvihne cenu s dôvodom „Hráčský tlak“, terminál sa
otvorí a Deník ukazuje udalosti, nedostatok (dôvod „Nedostatek“), český text v UI, územie frakcií na
galaktickej mape (systém → galaxia tlačidlom zoomu vľavo dole; FU nemá zoom kolieskom).

Značky:
- **[save]** = stačí existujúci save
- **[nový]** = nová postava alebo nový vesmír
- **[trvalé]** = mení stav vesmíru natrvalo; pred blokom sprav zálohu (krok 0.3)
- **[kópia]** = iba na záložnej kópii; po bloku vráť zálohu (krok 0.4)

## Rýchly test 15 min

Ak je času málo, sprav iba toto (sú to kroky z blokov 1, 2, 3 a 6, netreba ich potom opakovať):

1. Príprava 0.1–0.3 (hra vypnutá, záloha `storage`), spusti hru, načítaj postavu na planéte s terminálom, `/admin`.
2. `/sb2 status`: riadok `mod storage: X KB / 32768 KB (Z %)`. Terminál → **Deník**: pätička „Úložiště: X z 32 MB“.
3. Terminál → hlavička **Firma** → napíš názov do poľa **Název / důvod** → **Založit**. **+10 000 (test)**,
   potom do poľa **Částka** `1000` → **Vybrat z fondu** (pixely pribudnú), znova `1000` → **Vložit do fondu**.
   Záložka **Kniha**: tri riadky (oprava, výběr, vklad).
4. Terminál → **Zakázky** → **+ Test** → `/spawnitem <tovar z karty> <množstvo>` → **Odevzdat N**: pixely pribudnú raz.
5. Zavri hru cez menu (Quit), spusti znova, načítaj postavu: Deník má tie isté udalosti, **Firma → Kniha** tie isté
   riadky, fond rovnaký.

**Pošli:** screenshot `/sb2 status`, Knihy po reštarte a „hotovo“.

## 0. Príprava a záloha (5 min)

1. Hra nesmie bežať. V PowerShelli: `tasklist /FI "IMAGENAME eq starbound.exe"` musí napísať, že nič nebeží.
2. Stará záloha `C:\Users\rasti\sb2_engine\storage.bak-20261231-before-history-move` musí existovať (nemaž ju).
3. **Nová záloha pred týmto testom** (celý priečinok, kopírovaním):
   `Copy-Item -Recurse C:\Users\rasti\sb2_engine\storage C:\Users\rasti\sb2_engine\storage.bak-20270101`
   Nikdy nepremenúvaj priečinky `universe` ani `modstorage` vnútri `storage` (stratí sa väzba vesmír ↔ dáta modu).
4. **Návrat zálohy** (iba keď to blok povie alebo sa niečo pokazí; hra vypnutá):
   `robocopy C:\Users\rasti\sb2_engine\storage.bak-20270101 C:\Users\rasti\sb2_engine\storage /MIR`
   (`/MIR` vráti `storage` presne do stavu zálohy, všetko odohraté po zálohe zmizne.)
5. Spusti **Steam**, potom `C:\Users\rasti\sb2_engine\win\starbound.exe` (nie Steam Starbound; obe naraz nikdy, KI-057).
6. Načítaj postavu, choď na **planétu** (nie loď). Do chatu `/admin`.
7. Užitočné príkazy:
   - `/spawnitem money 10000` – pixely; `/spawnitem sb2_market` – terminál (stanica vznikne tam, kde stojí)
   - `/spawnitem vendingmachine` – obchodník (automat)
   - `/sb2 status`, `/sb2 day` (ďalší ekonomický deň), `/sb2 trades`, `/sb2 station`, `/sb2 price <item>`, `/sb2 help`
   - admin: `/sb2 gossipprobe`, `/sb2 tf status|day|revert`, `/sb2 escortprobe [all | warp [deploy|beam] | home]`,
     `/sb2 probe field [here] | site | guard [s] | dungeons | caps | stop`

## 1. Úložisko 32 MB a Deník po reštarte [save] (5 min)

Fork F34 (#13) + mod #45, migrácia trhu v2 → v3 (#38), export pre staré savy (#48).

1. Po načítaní sveta `/sb2 status`.
   **Má byť:** `mod storage: X KB / 32768 KB (Z %)` (nie 4096 KB), percento nízke.
2. Terminál → záložka **Deník**: staré udalosti z predchádzajúceho hrania sú tam, v pätičke
   „Úložiště: X z 32 MB (Z %)“.
3. Zavri hru úplne (menu → Quit), znova spusti, načítaj tú istú postavu, otvor Deník.
   **Má byť:** tie isté udalosti, žiadne duplikáty, nič nezmizlo.
4. Log: raz `[SB2] event log: moved ...` (iba pri prvom štarte po presune), potom pri každom štarte
   `[SB2_UNIVERSE] event log storage: MAIN mod storage (limit ...)`.

**Pošli:** screenshot `/sb2 status` + pätičky Denníka. Ak Deník po reštarte chýba, **ďalej nehraj**, vráť zálohu (0.4) a napíš mi.

## 2. Firma: založenie, vklad, výber, kniha po reštarte [save] [trvalé] (10 min)

Mod #52 (firma C1), #58 (outbox a duplicity, KI-042), #55 (F42).

1. Terminál → tlačidlo **Firma** v hlavičke. **Má byť:** „V tomto vesmíru zatím není firma.“
2. Do poľa **Název / důvod** napíš názov (3–32 znakov), **Další znak** / **Další barva**, **Založit**.
   **Má byť:** hlavička s názvom, v Deníku „Firmu … založil hráč …“.
3. Záložka **Peníze**: **+10 000 (test)** → „Společný fond: 10 000 px“.
4. Do **Částka** `2000` → **Vybrat z fondu**: „Odesláno, čeká na potvrzení.“, potom „Vyplaceno do peněženky: 2000 px“,
   pixely v inventári pribudnú **raz**. Potom `1000` → **Vložit do fondu** → „Vklad potvrzen: 1000 px“, pixely ubudnú raz.
   Potvrdenie príde asi **2,5 s** po kliknutí (to je F42, čaká na uloženie hráča; ak príde hneď, napíš, F42 nie je v builde).
5. Záložka **Kniha**: riadky „oprava“, „výběr“, „vklad“ s dňom a sumou. „Na potvrzení čeká operací“ nesmie ostať visieť.
6. Zavri hru cez menu, spusti znova, Terminál → **Firma**: fond aj tvoj účet rovnaké, **Kniha** rovnaká, nič navyše.
7. Log: `[SB2_COMPANY] running, company '<názov>', pool N px` s rovnakým N ako v paneli; **nesmie** byť
   `ledger does not match the balances` ani `forced player save failed`.

**Pošli:** screenshot Knihy po reštarte. Firma ostane vo vesmíre (potrebujú ju bloky 4 a 15); zrušiť ide cez
**Nastavení** → **Zrušit firmu** (najprv vyprázdniť účty).

## 3. Pád hry hneď po vklade (F42) [save] (5 min, voliteľné)

Mod #55, fork F42 (PR OpenStarbound#21). Iba ak blok 2 ukázal oneskorenie ~2,5 s. Záloha 0.3 musí byť hotová.

1. Firma → Peníze: `500` → **Vložit do fondu** a **do 1 sekundy** v PowerShelli:
   `Stop-Process -Name starbound -Force`
2. Spusti hru, načítaj postavu, Firma → Peníze a Kniha.
   **Má byť:** buď vklad v Knihe raz a pixely z peňaženky preč, alebo vklad nie je a pixely ostali; nikdy obidvoje
   (peniaze dvakrát) ani nič (peniaze stratené). Riadok s príznakom „obnoveno po pádu“ je v poriadku.
3. To isté s **Vybrat z fondu** `500`.

**Pošli:** pixely v peňaženke pred/po + screenshot Knihy.

## 4. Zakázky, tlačidlo u obchodníka a desiatok firme [save] (10 min)

Mod #35–#37, fork #9, firma #52 (desiatok).

1. Firma → **Nastavení**: do **Částka** `10` → **Nastavit desátek** → „Desátek ze zakázek: 10 %“.
2. Terminál → záložka **Zakázky** → **+ Test**.
   **Má byť:** karta s tovarom, množstvom, odmenou nad trhom, dôvodom a riadkom „10 % jde firmě“; v Deníku nová zakázka.
3. Otvor automat na tej istej stanici. **Má byť:** tlačidlo **Zakázky (1)** vpravo od Kúpiť/Predať; tovar
   zo zakázky v ponuke chýba. Klikni: okno obchodníka sa zavrie, otvorí sa okno zakázok stanice.
4. `/spawnitem <tovar z karty> <polovica množstva>`, **Odevzdat N**.
   **Má byť:** „Dodávka potvrzena: +N px (M px firmě)“, pixely pribudnú **raz**, karta „zostáva …“; do ~30 s v Trhu
   dôvod „dodávka zo zakázky“. Firma → Kniha: riadok „desátek ze zakázky“.
5. Odovzdaj zvyšok: zakázka hotová, obchodník tovar zase predáva.
6. Log: žiadny `[Error]` s `[SB2_CONTRACTS]`.

**Pošli:** screenshot okna obchodníka s tlačidlom + Knihy s desiatkom.

## 5. Colnica: pokuta, úplatok, vojnový režim [save] [trvalé] (10 min)

Mod #47, F42 v colnici (#55).

1. Terminál → **Celnice**: kontrola v %, zoznam kontrabandu, frakcie. Prepni na **Test 100 %: ano**.
2. `/spawnitem powderednarcotics 5`, daj ich do inventára, do akčnej lišty, do ruky: v Celnici **Obnovit** →
   „Máte u sebe“ ich vidí vždy.
3. Odíď na loď a beamni sa späť na planétu s terminálom.
   **Má byť:** okno „CELNÍ KONTROLA · …“ s tovarom, hodnotou, dôvodom a tlačidlami **Zaplatit N px** / **Úplatek** / **Odmítnout**.
4. **Zaplatit**: narkotiká zmiznú, pixely ubudnú **raz**, Deník konfiškácia.
5. Znova narkotiká, znova príchod → **Úplatek** (výsledok podľa šance v okne).
6. (Voliteľné, kazí reputáciu a zakáže obchod na stanici) znova príchod → **Odmítnout**: colníci útočia, automat potom odmietne.
7. Vojnový režim: ak stanica patrí frakcii vo vojne (Seed demo), daj do inventára `/spawnitem commonassaultrifle`
   a `/spawnitem kluexstaff`, Celnice → **Obnovit**. **Má byť:** puška v „Máte u sebe“, legendárna kluexstaff nie.
8. Na konci **Test 100 %: ne**. Log: žiadny `[Error]` s `[SB2_SMUGGLING]`.

**Pošli:** screenshot colného okna + Celnice z kroku 7.

## 6. Výhled (predpoveď na 3 dni) [save] (5 min)

Mod #57.

1. Terminál → záložka **Výhled**. Najprv „Počítám výhled...“, do pár sekúnd nadpis „Výhled: den X až Y, pokud nikdo nic neudělá“.
2. Filtre **vše / ceny / konvoje / zásoby / politika**: každý ukáže riadky alebo vetu „… žádné …“. Vyber riadok: dôvody vpravo.
3. Zapamätaj si jeden konvoj „Den N: konvoj ze stanice …“. **Další den** až do dňa N, záložka **Konvoje**: dorazil
   alebo bol prepadnutý (predpoveď ukázala obe možnosti).
4. `/sb2 status`: riadok `předpověď: kopie … ms, …` (nie „vypnutá“).
5. Log: `[SB2_ALMANAC] running, horizon 3 days`; **nesmie** byť `[SB2_ALMANAC] error`.

**Pošli:** screenshot Výhľadu s vybraným riadkom.

## 7. Reputácia [save] (6 min)

Mod #39, outbox reputácie #50.

1. Terminál → **Frakce**: sekcia REPUTACE, domovská frakcia tvojej rasy +100, ostatné 0.
2. Predaj v automate tovar za ~5000 px a **hneď** odíď na loď. Vráť sa, po ~15 s Terminál → Frakce → **Obnovit**:
   pri frakcii stanice „+N“ (oznámenie prežilo odchod zo sveta).
3. **Rep +100** 2× → Ctěný. Automat: ceny nižšie, v tooltipe riadok s reputáciou. Deník: zmena úrovne.
4. **Rep -100** 4× → Nepřítel: palivo a zbrane v ponuke chýbajú. Ďalšie 4× → Úhlavní nepřítel: automat sa neotvorí, okno s dôvodom.
5. Vráť reputáciu späť (**Rep +100** až na neutrál).

**Pošli:** screenshot tooltipu ceny pri Ctěný + okna odmietnutia.

## 8. Trh: graf ceny a počet u obchodníka [save] (5 min)

Mod #38 (graf), fork #10 (zadanie počtu).

1. Terminál → **Seed demo** → **Trh** → titánová ruda → tlačidlo **Graf** v hlavičke. **Má byť:** čiara s bodmi za dni.
2. 2× **Další den** (vždy pár sekúnd počkaj), **Obnovit**: graf pribudol o body. Prepni záložky a jazyk: graf nepresakuje.
3. Automat: vyber tovar, do poľa počtu napíš `25`: celková cena sa hneď prepočíta, nad maximum sa oreže, Enter nekúpi.

**Pošli:** screenshot grafu.

## 9. Priemyselné reťazce [save] (4 min)

Mod #43, #48, mená v `/sb2` #50.

1. Terminál → Trh → titánová tyč → prepínač **Řetězec**: blok s rudou a počtom receptov, šípky `←` bez rozbitých znakov.
2. Ak je v deme blokáda: 2× **Další den** → pri tyči dôvod so vstupom (titánová ruda, blokáda).
3. `/sb2 price titaniumbar`: v dôvode je **meno** rudy, nie `titaniumore`.
4. Log: nesmie byť `[SB2_CHAINS]` hláška o vypnutí reťazcov.

**Pošli:** screenshot detailu s reťazcom.

## 10. Riziko konvojov [save] (4 min)

Mod #41, #48.

1. Terminál → **Konvoje** (po Seed demo a 2× Další den): stĺpec **riziko**; konvoj z vojny/blokády má riziko > 0 a
   v detaile „RIZIKO PŘEPADU … %“ s oboma výsledkami.
2. Ďalších ~5× **Další den**. Ak sa konvoj stratí (náhoda): stav **PŘEPADEN**, v cieli dôvod ceny „Konvoj … přepaden“, v Deníku záznam.

**Pošli:** screenshot Konvojov s rizikom.

## 11. Súhrn pri príchode a klebety [save] (5 min)

Mod #40, #58 (firma nie je „frakcia“ v klebetách).

1. Pri stanici s terminálom: odíď na loď, `/sb2 day` 2×, vráť sa. **Má byť:** do ~5 s rádiová správa, max 3 udalosti
   a „(+N …)“; druhý príchod v ten istý deň nič.
2. Deník → prepínač **Souhrn příletu: ANO/NE**: pri NE nič nepríde. Zapni späť.
3. Postav sa k NPC na stanici (inak `/spawnnpc human villager`), `/sb2 gossipprobe`.
   **Má byť:** v logu `[SB2_GOSSIP] probe: CALLED npc=…` a NPC povie vetu v bubline. Veta nesmie spomínať `@co`.

**Pošli:** screenshot rádiovej správy + „bublina áno/nie“.

## 12. Elektrická sieť a `/sb2perf` [save] (12 min)

Fork #15, #17, #11, mod #44, shim `fupower.lua`.

1. Log po štarte: `[SB2] grid: fupower.lua shim installed (FU …)`. Ak je tam `FU fupower.lua changed`, napíš (KI-051).
2. Postav `isn_solarpanel`, `isn_thermalgenerator` (s uhlím), `isn_battery_t1`, `isn_arcsmelter`, `fu_growingtray`,
   `isn_radiostationnew`, `isn_atmosregulator`; prepoj `wiretool`, generátory cez `smallwallswitch`; pridaj
   `sb2_grid_monitor` a pripoj ho drôtom.
3. Monitor: **Stabilní**, výroba vs spotreba, nabitie batérie, poradie vypínania.
4. Vypni generátory: najprv na batérie, potom nedostatok proudu: najprv rádio, potom tray, atmos regulátor posledný.
   Zapni: stroje sa vracajú postupne. V monitore **Držet déle** / **Shodit dřív** zmení poradie.
5. Odíď na loď a späť: monitor ukazuje tú istú sieť a poradie.
6. `/sb2perf on`, 15 s, `/sb2perf show` (top skripty v ms), `/sb2perf dump`, `/sb2perf off`.

**Pošli:** screenshot monitora pri nedostatku proudu + výpisu `show`.

## 13. Kvapaliny (F19) [save] (8 min)

Mod #51, fork #16.

1. `/spawnitem sb2_pipe_port`, `/spawnitem sb2_pipe_t1 20`, `/spawnitem sb2_fluid_tank`, `/spawnitem sb2_pipe_outlet`,
   `/spawnitem sb2_valve`, `/spawnitem liquidwater 200`, `/spawnitem liquidlava 20`.
2. Polož port → rúry (dotýkajú sa) → nádrž → ventil → rúra → výpust. Otvor nádrž.
   **Má byť:** „Síť: v pořádku“, „Trubky …, nádrže 1, porty 1“. Ak „Tato verze hry nemá kapalinové sítě“, napíš a blok skonči.
3. Vlož `liquidwater` do slotov portu: v nádrži „Obsah … / 1000“ rastie, „Tekutina: …“ voda.
4. Výpust → **Otevřít**: voda pomaly tečie do sveta (max 2 za sekundu). Ventil → **Zavřít**: tok sa zastaví.
5. Vlož do portu `liquidlava`: odmietnutie „V síti je jiná tekutina.“, láva ostane v slote.
6. Rozbi nádrž s obsahom a polož inde: obsah ostal.

**Pošli:** screenshot okna nádrže.

## 14. Silové pole (F20) [save] (6 min)

Mod #51, fork #18.

1. `/spawnitem sb2_field_generator`, polož, otvor. **Má byť:** „Pole: stojí“, „Nabití … J“, „Bez elektrické sítě: běží z kondenzátoru.“
   Ak „Tato verze hry nemá silová pole“, napíš a blok skonči.
2. **Menší** / **Větší**: polomer sa mení (4–32). **Vypnout** / **Zapnout**.
3. Pripoj ho drôtom k sieti z bloku 12: „Napájeno ze sítě.“
4. `/spawnitem sb2_field_generator_enemy` (admin variant), polož kúsok ďalej, strieľaj do kruhu:
   strely sa zastavia, „zastavené zásahy“ rastú. Strieľaj dlho: „Přetížené zásahy“ alebo prázdny kondenzátor → „spadlo“.
   (Melee, lúče a výbuchy pole nezastaví, to je známe, KI-053.)

**Pošli:** screenshot okna generátora pri streľbe.

## 15. Moc hráča: Územie a prevzatie stanice [save] [trvalé] (10 min, celé prevzatie +15 min)

Mod #54, #58 (identita firmy). Potrebuje firmu z bloku 2.

1. Log: `[SB2_POWER] running` a `[SB2_POWER] active for company …` (bez firmy „dormant: no company has been founded“).
2. Terminál → **Frakce** → tlačidlo **Území** v hlavičke. **Má byť:** „<firma> | Obchodní spolek (moc …)“, zoznam
   staníc „firma N %“, soupeř, ZDE pri tejto stanici. Ak „Firma zatím nemá vliv“, predaj niečo v automate a daj **Další den**.
3. Vyber túto stanicu: detail s dôvodmi a predpoveďou („Při tomto tempu převzetí za ~N dní“).
4. Firma → **+10 000 (test)** 2×. Späť v Území: **+5000** → „Klikni znovu a investuj …“ → znova → „Investováno …“.
   Firma → Kniha: riadok „investice do vlivu“.
5. **Další den**: podiel firmy stúpol (~+3 %). Ešte raz investuj v ten istý deň: „Dnešní limit investic … je vyčerpán“.
6. (Voliteľné, celé prevzatie) opakuj **+5000** + **Další den** ~17–25× (KI-044: trvá to dlhšie než v návrhu).
   **Má byť:** pri 50 % a náskoku 5 bodov po 2 dňoch „NAŠE“ / „VLASTNÍME od dne N“, Deník „… převzala … stanici …“,
   log `[SB2_POWER] day N: station <id> taken (company … %)`.

**Pošli:** screenshot Územia s vybranou stanicou (+ po prevzatí).

## 16. Terraformácia T0: skener planéty [save] (6 min)

Mod #53. Skener nič nemení.

1. `/spawnitem sb2_tf_scanner`, polož na zem na mesiaci alebo sopečnej planéte, otvor („Průzkum terraformace“).
2. **Má byť:** hrozby s menami ako v ikonách FU, vzduch, osi s cieľmi, „Asi N dní“, procesory, vstupy, „Jen průzkum“.
3. **Ustálit** / **Přeměnit**, **Více** / **Méně**: dni klesajú, príkon rastie.
4. Na záhradnej planéte: „Není co ustálit …“. Na lodi: „Nelze terraformovat …“.
5. Log: žiadny riadok `[SB2_TF]`; počasie, bloky a efekty po skene rovnaké.

**Pošli:** screenshot skenera na mesiaci.

## 17. Terraformácia T1: jadro a ustálenie [kópia] (15 min)

Mod #56, #58 (revert po FU terraformeri), fork F47 (PR OpenStarbound#20). Sprav na konci sedenia, lebo po bloku
sa vracia záloha.

1. Hra vypnutá: čerstvá záloha `Copy-Item -Recurse C:\Users\rasti\sb2_engine\storage C:\Users\rasti\sb2_engine\storage.bak-20270101-tf`.
2. Na mesiaci (vakuum): `/spawnitem sb2_terraform_core`, `/spawnitem sb2_tf_atmo_processor`, `/spawnitem sb2_tf_scrubber`,
   `/spawnitem sb2_tf_thermal`; polož ich blízko jadra, napájanie z FU generátora drôtom (ako blok 12), vstupy do slotov
   podľa skenera. Otvor jadro. Ak „Vyžaduje engine sb2 (F47)“, napíš a blok skonči.
3. **Spustit** a znova **Spustit** (potvrdenie). Stav „Běží“, v Deníku „Na planetě … začala terraformace“.
4. **Den teď** (admin) alebo `/sb2 tf day`, potom `/sb2 tf status`: „Terraformace: …, den 1, atm …“; v paneli
   „Poslední den“ s dôvodmi (napájanie, vstupy). Vypni generátor a **Den teď**: „Stojí“ / „brzdí napájení“.
5. Opakuj **Den teď**, kým nepríde zmena hrozby (Deník „… zesláblo“ / „zmizelo“) alebo ikona efektu hráča sa nezmení.
6. **Obnovit** 2× (potvrdenie): v Deníku „Původní prostředí planety … bylo obnoveno“, efekty a vakuum sú presne
   ako pred testom (`/sb2 tf revert` robí to isté).
7. Log: žiadny `[SB2_TF]` s chybou. Zavri hru a **vráť zálohu**:
   `robocopy C:\Users\rasti\sb2_engine\storage.bak-20270101-tf C:\Users\rasti\sb2_engine\storage /MIR`

**Pošli:** screenshot jadra po dni + po Obnovit.

## 18. Sondy eskorty `/sb2 escortprobe` [save] (8 min)

Mod #61. Dočasný kontakt v systéme žije 5 min, dočasný svet 10 min.

1. Na lodi v hviezdnom systéme (nie na planéte): `/sb2 escortprobe`.
   **Má byť:** „Sonda eskorty 'all' běží …“ a v chate/logu riadky `[SB2_ESCORT_PROBE] S7 …`, `S6`, `S1`, `S1dup`,
   `S1b`, `S3`, `S5` s PASS/FAIL/SKIP a `S8 INFO`; rádiová správa „SB2 sonda eskorty S6 …“.
2. V navigácii lode je objekt „SB2 zkušební kontakt (dočasný)“.
3. S mechom: `/sb2 escortprobe warp deploy`; bez mechu `/sb2 escortprobe warp beam`. Po príchode riadky
   `S1b-live`, `S2`, `S4` (bez mechu S2 = SKIP).
4. Návrat: `/sb2 escortprobe home` (alebo beam up).

**Pošli:** „hotovo“ (riadky si prečítam z logu), pri FAIL screenshot chatu.

## 19. Mapa: mená, udalosti, konvoje [save] (8 min)

Mod #42, #46, #62 a mapa P2, fork #14 a #23. Územie je overené.

Najprv náhľad (nič neukladá, netreba vojnu vo vesmíre):

1. Na lodi do chatu: `/run player.setProperty("sb2_map_preview", true)`, potom otvor navigačnú konzolu (galaxia).
   **Má byť:** územia s menami frakcií, sporný systém šachovnicou, červený kruh blokády so štítkom, červená
   frontová línia (ak sa územia dotýkajú), štítok „VÁLKA …“, mená hviezd pod hviezdami (do ~30 s).
2. Zapni tlačidlo **Obchod**: čiarkované trasy (červená, žltá, sivá), bodky na trasách, červený krížik pri prepade.
3. Myš na trasu mimo hviezd: tooltip „Konvoj A -> B: …, riziko …“. Myš na hviezdu: tooltip systému.
4. Vypni postupne **Konflikty**, **Frakce**, **Obchod**: zmizne iba to, čo k tlačidlu patrí. Posuň mapu tam a späť.
5. Vypni náhľad: `/run player.setProperty("sb2_map_preview", nil)` a zavri/otvor konzolu.

Skutočné dáta (aspoň 2 stanice do 4 jednotiek od seba, t. j. susedné hviezdy):

6. `/admin`, potom 3–5× `/sb2 day` (medzi nimi pár sekúnd). Otvor konzolu, zapni **Obchod**: trasy konvojov
   (rovnaké ako v termináli → Konvoje). Vojnu a blokádu príkaz nevynúti, vznikajú samy (blok 21).
7. Log: `[SB2_MAP] layer check: …` s `drawLayer yes`; žiadny `[Error]` s `[SB2_MAP]`.

**Pošli:** screenshot náhľadu s tooltipom trasy a screenshot so skutočnými dátami.

## 20. F50: systém s objektom neznámeho typu [kópia] (10 min, voliteľné)

Fork #23 (F50), mod #63. Overuje, že po odinštalovaní modu sa stanica v systéme nezmaže.

1. Hra vypnutá: záloha `Copy-Item -Recurse C:\Users\rasti\sb2_engine\storage C:\Users\rasti\sb2_engine\storage.bak-20270101-f50`.
2. Na lodi v systéme s tvojou stanicou (alebo iným trvalým objektom): `/sb2 escortprobe`, do 4 min hru zavri cez menu.
3. Napíš mi: modul `sb2` dočasne odinštalujem ja (nie `local_dev.py` naslepo, musí ísť do forku, nie Steam).
4. Spusti hru, načítaj postavu v tom istom systéme. **Má byť:** hra nespadne, stanica v navigácii je, v logu jeden
   `skipping system object … of unknown type`, v `storage\universe` žiadny nový súbor `*.system.*.fail`.
5. Hru zavri, napíš mi, mod vrátim; potom **vráť zálohu** (`robocopy … storage.bak-20270101-f50 … storage /MIR`).

**Pošli:** screenshot navigácie v kroku 4.

## 21. Vojna sama od seba [nový] (voliteľné, 10 min)

Nedostatok je overený; ostáva agresia, blokáda a vojna bez Seed demo.

1. Nová postava alebo nový vesmír. Polož terminál aspoň na 2–3 svetoch rôznych rás.
2. V termináli ~10× **Další den** (vždy počkaj pár sekúnd).
3. **Má byť:** v Deníku rastúca agresia, blokáda, vojna; v Konvojoch riziko a občas stratený konvoj (do ~5 %).

**Pošli:** „hotovo“ + screenshot Deníka.

## 22. Moc hráča P1: vlastnená stanica, clo, reakcie frakcií [save] [trvalé] (12 min)

Mod P1 (`docs/player-power.md` Status P1). Potrebuje firmu z bloku 2 a admina (`/admin`). Príkazy píš do chatu;
odpoveď príde v chate v jazyku `/sb2 lang`.

1. Na stanici s terminálom: Terminál → **Frakce** → **Území** (tým si host zapamätá „aktuálnu stanicu“).
2. `/sb2 power take` → **Má byť:** „Vliv firmy na <id> je nyní 60 %.“, v Území riadok „NAŠE“ / „VLASTNÍME od dne N“,
   Deník „… převzala … stanici …“; log `[SB2_POWER] admin: take at <id> -> company 60 %`.
3. `/sb2 power tariff 20` → „Clo na <id> nastaveno na 20 % (od dalšího ekonomického dne).“ Daj **Další den**.
   **Má byť:** v stĺpci dôvodov ceny dovážaných kategórií „+10% clo firmy: <firma> (20 %)“; u obchodníka pre člena
   riadok „−5% domovská stanice tvé firmy“; v Území pri stanici „clo 20 %“; log `tariff at <id> set to 20 %`.
4. `/sb2 power` → prehľad: firma, moc, aktuálna stanica, „Vlastníme“, „Frakce“ (krivda po prevzatí, napr. `apex 30%`).
5. Reakcie (frakciu vezmi zo zoznamu „Frakce“, napr. `apex`), po každej **Další den** a pozri Deník + Území:
   - `/sb2 power react apex tariff` → Deník „… zavádí clo 10 % na členy firmy …“; na stanici Apexu u obchodníka riadok
     „+10% clo proti tvé firmě: Apex“; v Území riadok „FRAKCE Apex: křivda …“ s „clo“.
   - `/sb2 power react apex blockade` → Deník „… blokuje stanici firmy …“, ďalší deň cena +30 % s dôvodom blokády.
   - `/sb2 power react apex war` → Deník „… vyhlašuje firmě válku …“; po ~10 × **Další den** bez obrany
     „… po 10 dnech obléhání … firma ztrácí …“, log `lost to the siege of apex`.
   - `/sb2 power react apex peace` → „… uzavírá mír s firmou“, blokáda ďalší deň zmizne.
   - `/sb2 power react floran gang` → Deník „… najímá … proti firmě …“, potom občas „… přepadli stanici firmy …“.
   - `/sb2 power react human pact` → Deník „… nabízí firmě pakt …“, v Území riadok „NABÍDKA“; vyber ho: návod
     `/sb2 power accept of_N`; prijmi → Deník „… podepisuje pakt …“.
   - (voliteľné) `alliance`, `withdraw`, `peaceoffer`; `/sb2 power grievance apex 90` a pár dní bez zásahu: Apex sa
     rozhodne sám (log `day N: apex C5 WAR_CO (grievance 90 %)` alebo C6/C7/C8).
6. Firma → Kniha: po dni s príchodom NPC konvoja na stanicu s clom riadok „příjem z cla“ (nie každý deň).

**Pošli:** screenshot Územia s riadkami FRAKCE / NABÍDKA a screenshot dôvodu ceny s clom.

## 23. Sondy útoku na stanicu a dobývania planét `/sb2 probe` [save] (20 min)

Návrhy `docs/station-assault.md` (S-A5, S-A2) a `docs/planet-conquest.md` (PC-P1–PC-P3), pred kódom A0/PC0.
Sondy iba čítajú svet; jediná zmena je dočasný tím stráže v kroku 6 (vráti sa sám, aj po páde hry). Pred blokom
`/admin`. Body bojiska uvidíš v režime `/debug` (60 s po sonde; vypnúť znova `/debug`). Kým sonda beží, ďalšia
nejde („… ještě běží“); `/sb2 probe stop` ju zruší.

1. Kdekoľvek: `/sb2 probe caps`.
   **Má byť:** riadky `[SB2_ASL_PROBE] CAPS INFO F64 world.setEntitiesDormant=yes|no` (aj F66–F69) a `S-A6`, `S-A7`,
   `PC-P4`, `PC-P5 PENDING` (tieto sondy prídu s F64/F66).
2. **S-A5 bojisko stanice:** prileť k vesmírnej stanici v systéme (navigácia → stanica), teleportuj sa na ňu a postav
   sa do haly k obchodníkovi. Ak na stanici stojí terminál `sb2_market` alebo už bola otvorená cez obchod (agent),
   `/sb2 probe field`; inak `/sb2 probe field here` (riadiaci bod = kde stojíš).
   **Má byť:** do ~1–5 s v chate `S-A2 PASS tile_protected=true …`, riadky `S-A5 INFO anchor 1 … N`,
   `S-A5 INFO timing …` a verdikt `S-A5 PASS verdict=station …` (alebo `S-A5 INFO verdict=instance reason=…`, aj to je
   platný výsledok: stanica by šla do obranného prstenca); verdikt príde aj rádiom.
3. `/debug`: červený bod `point`, zelené `anchor N` a `dock` (kde si sa zjavil). **Má byť:** body v chodbách a halách
   stanice, nie v doku ani vo vákuu mimo stanice, 25–90 blokov od bodu. Screenshot.
4. Zopakuj kroky 2–3 na ďalších staniciach (cieľ: 5 rôznych vanilla staníc s FU a jedna `sb2_station_*`, ak ju máš).
   V riadku `timing` zapíš `elapsed_s`, `avg_ms_per_tick` a `f67` (cieľ ≤ 0,5 ms za tick, `f67=not_needed`).
   Voliteľne pri sonde `/sb2perf on` … `/sb2perf show`: kontext `sb2_world_diag` pod 1 ms.
5. **PC-P1 dungeony z orbity:** na lodi na orbite systému, kde si **nikdy nepristál**: `/sb2 probe dungeons`.
   **Má byť:** pre každú planétu `PC-P1 INFO planet <meno> (…) … dungeons=N catalog=[…] all=[…]` a na konci
   `PC-P1 PASS system …`. Porovnaj s FU GPS (kukagps) na jednej planéte: rovnaké dungeony. Potom raz na planéte,
   kde stojíš: riadok s `current=true`.
6. **PC-P3 osada:** pristaň na planéte s osadou (kukagps: napr. `avianvillage`, `floranhutvillage`, `apexcity`,
   `hylotlcity`), dôjdi doprostred osady: `/sb2 probe site`.
   **Má byť:** `PC-P3 PASS dungeon=… race=… guards=… civil=… merchants=… bounds=(…)-(…) … heart=merchant|centroid`
   a `PC-P3-field INFO verdict=…`. `/debug`: červené `heart`, zelené rohy `bounds` okolo osady, body `anchor`.
   Screenshot. Cieľ: 4 osady (avian, floran, apex, hylotl podvodná).
7. **PC-P2 stráž:** v osade podíď k stráži (do 60 blokov), `/sb2 probe guard`. Stráž je ~4 s nepriateľská
   (môže na teba vystreliť), potom sa vráti. **Má byť:** `PC-P2 PASS npc=… type=villageguard team friendly:… ->
   enemy:1 … held=4/4 can_damage_player=true restored=true`; stráž je potom znova priateľská (prejdi okolo nej).
   `PC-P2 FAIL … held<samples … F69` znamená, že behavior stráže tím prepisuje (treba F69), nie chybu modu.
8. (voliteľné) `/sb2 probe guard 10` a počas 10 s hru zavri cez menu (Quit). Po načítaní sveta v logu
   `PC-P2 cleanup: restored 1 guard(s)` a stráž je priateľská.

**Pošli:** screenshoty `/debug` bodov z každej stanice a osady a „hotovo“ (riadky si prečítam z logu).

## 24. Útok na stanicu A0 `/sb2 assault` [kópia] [trvalé] (25 min)

Fáza A0 (`docs/station-assault.md` Status). **Iba po teste P1 (blok 22)** a iba na fork builde s F64 a F66 (bez
nich karta povie „engine nemá F64/F66“ a útok nezačne). Hraj na **kópii** uloženej hry: útok uspí NPC stanice
a robí zálohu sveta (`…_asl_as_N….world` vedľa sveta). Potrebuje firmu (blok 2), `/admin` a stanicu s terminálom
`sb2_market`, ktorú drží frakcia (v Území „FRAKCE …“). Texty nižšie sú v češtine (`/sb2 lang cs`).

0. Pred útokom: na stanici stoja frakčná stráž a úradník (presence, blok C1). Zapamätaj si ich počet.
1. `/sb2 assault test on` → „Testovací režim útoku on (…)“ (bez ceny, podmienky iba zobrazené, odpočet 5 s).
   **Pozor:** testovací režim je **globálny pre celý vesmír a uloží sa** (platí pre všetkých hráčov aj po reštarte);
   na konci bloku ho vždy vypni `/sb2 assault test off`.
   `/sb2 assault hold 30` → „Hotovo: hold 30 s (test mode)“ (držanie bodu 30 s).
2. Terminál → tlačidlo **Útok** (vpravo hore vedľa **Firma**). Prvé otvorenie: „Bojiště: probíhá průzkum, za chvíli
   stiskni Obnovit“; o 1–5 s **Obnovit**. **Má byť:** riadok „Bojiště: přímo stanice, řídicí bod u terminálu“,
   riadok `[OK] P1 P2 … P10` (nesplnená podmienka má vlastný riadok `[X] Pn …: dôvod`) a `[!] P11 … útok vyhlásí válku`
   (ak nie ste vo vojne), „Obrana D … = tier stanice …“,
   „Boj: N vln …“, „Cena: …“, „Výhra/Prohra/Ústup: …“, „Pokojná cesta: asi N dní …“. Log
   `[SB2_ASSAULT] field survey of <stanica>: verdict station`. Screenshot karty.
3. **+** dvakrát (2 žoldnieri), **Zaútočit**. Ak karta ukazuje vojnu: tlačidlo sa zmení na **Vyhlásit válku!**,
   klikni znova. **Má byť:** v paneli „Útok as_N začal: odpočet na stanici.“; panel prejde na HUD „… - odpočet“,
   „Boj začne za 5 s (záloha hotová)“; log `[SB2_ASSAULT] assault as_N on <stanica> (<frakcia>) started by`,
   `assault as_N countdown 5 s`; Deník „… firma útokem vyhlásila válku …“ a „Útok D …“.
4. Po odpočte: obchodníci, colník a obyvatelia stanice zmiznú (uspaní), **frakčná stráž a úradník ostanú a idú
   k terminálu brániť** (sú nepriateľskí, počítajú sa do posádky bodu, takže spawnutých obrancov je o toľko menej),
   pri tebe (iniciátorovi) 2 žoldnieri; po ~30 s brífingu prídu vlny z chodieb (nie z doku, nie na dohľad).
   Log `assault as_N: K faction NPC(s) joined the defenders`. Prebehni stanicou do vzdialenej časti: NPC, ktoré sa
   tam načítajú, tiež zaspia (log `newly loaded station NPC(s) slept`), presence počas boja nikoho nedoplní. HUD: „Vlna k/N, obránci …“,
   „Řídicí bod … % (obsazujete|sporný|ztrácíte)“, „Zbývá m:ss, abstraktní šance … %“. Log `wave 1/N (`.
5. Postav sa k terminálu (do 8 blokov) a zabíjaj obrancov. Kým je obranca v okruhu, bod je „sporný“; bez nich
   rastie. Pri 100 %: HUD „Výsledek: výhra.“, NPC stanice sa vrátia, obrancovia zmiznú. **Má byť:** log
   `assault as_N won (hold 100 %`, `resolved: won (live)`, `cleanup of as_N done (won): … released K, … missing types 0`;
   preživšia frakčná stráž odíde (beam out);
   Deník „… ztratila stanici ve prospěch firmy …“ a „Okupace … začíná, nepokoje 54“; Území stanica „NAŠE“.
6. Znova Terminál → **Útok**: dole „Okupovaná <stanica> (od <frakcia>): nepokoje … (…/den), posádka 0 …“ a rozpis.
   **Posádka 0** klikaj, kým nie je „Posádka 2“ → „Posádka úrovně 2, … px za den.“ **Další den**, odíď zo stanice
   a vráť sa: stoja tam **2 firemné stráže a firemný úradník** (rasa zakladateľa firmy, farba firmy). Stráž člena
   víta („Vítej zpátky, společníku …“), druhý hráč mimo firmy dostane varovanie („Tahle stanice patří firmě …“);
   úradník členovi pošle rádio „<firma>: okupovaná. Nepokoje …, posádka úrovně 2, clo … %.“ (bez obchodu frakcie);
   vlajka „Na této stanici vlají barvy firmy …“. Daj 3 × **Další den**:
   nepokoje klesajú; Firma → Kniha riadok „posádka okupace“; `/sb2 assault unrest 10` a **Další den** →
   Deník „Okupace skončila po … dnech …“. Po ďalšom dni a návrate na stanicu sú firemné NPC preč a stoja tam
   opäť frakčná stráž a úradník nového vlastníka.
7. Prehra a vyhostenie: `/sb2 assault reset`, na **inej** stanici kroky 2–4, potom `/sb2 assault lose`.
   **Má byť:** rádio „Obránci drží stanici. Za 20 s tě teleportují na loď.“, po 20 s si na lodi; NPC stanice späť;
   log `resolved: lost (live)`; preživšia frakčná stráž je znova priateľská a stojí na svojom mieste, padlú doplní
   presence neskôr (najskôr po 900 s); karta tej stanice potom `[X] P8 … lhůta stanice do dne …` a riadok „posmělená ×1.15“.
8. Odchod hráčov (abstraktné dokončenie): `/sb2 assault reset`, útok na tretej stanici, po začiatku boja odleť
   (**Odletět** v HUD alebo teleport na loď). `/sb2 assault` ukáže útok „boj … abstraktní šance … %“; po ~3,5 min
   (alebo `/sb2 assault abstract`) log `finished abstractly: p 0.xx, roll 0.xxx -> won|lost`.
9. Ústup: nový útok (`/sb2 assault reset`), v boji dvakrát **Ústup** („Opravdu?“) → HUD „Výsledek: ústup.“, vyhostenie;
   log `resolved: retreated (live)`.
10. Pád počas boja (voliteľné): v boji hru zavri cez menu (Quit) a znova načítaj svet stanice. **Má byť:** log
    `cleanup of as_N done (world_init): … snapshot check deferred`, NPC stanice sú späť, o ~30 s
    `deferred snapshot check of as_N: missing types 0` (alebo `snapshot check of as_N skipped`, keď bojisko nie je
    načítané; **nesmie** byť `sb2_asl_npc_missing` pre NPC vzdialených sektorov); do 3 min `finished abstractly`.
    Po návrate hráča do ešte bežiaceho boja (pred `finished abstractly`) má HUD pokračovať (resume), nie stáť.
11. Odmietnutie: `/sb2 assault field no_backup` → karta „Bojiště: nevhodné - engine nemá F66 …“ a **Zaútočit** nejde;
    `/sb2 assault field off`. Na konci **vždy** `/sb2 assault test off` (inak ostane zapnutý v uloženom vesmíre).

**Pošli:** screenshot karty (krok 2), HUD v boji (krok 4), okupácie s posádkou (krok 6) a „hotovo“.
## 25. Moc hráča P2: flotila firmy a Velitelský pult [save] (15 min)

Mod P2 (`docs/player-power.md` Status P2). Iba po bloku 22 (P1 v hre overené). Potrebuje firmu z bloku 2 a admina
(`/admin`). Pult je v zozname receptov kovadliny (`Command Console`, po česky Velitelský pult; železo, meď, sklo); polož ho na loď alebo na
stanicu a otvor (E).

1. `/sb2 power fleet money 200000` → „Admin: do fondu firmy přidáno 200000 px.“; Firma → Kniha riadok „admin příspěvek“.
2. Na stanici s terminálom otvor Terminál → **Frakce** → **Území** (host si zapamätá „aktuálnu stanicu“), potom pult.
   **Má byť:** titulok **Velitelský pult**, záložky **Flotila**, **Rozkazy**, **Hlášení**; hore „Fond … px · sloty 0/2
   (Obchodní cech) · zde: <stanica>“.
3. Ak pri stanici nie je „(loděnice)“: `/sb2 power fleet give patrol` a `/sb2 power fleet give freighter` (lode
   hotové s plnou posádkou). Ak je lodenica: **Flotila** → **Hlídkový člun** → **Koupit** → „… koupena za … px, hotová
   v den N“; po **Další den** stav „v přístavu“. Log `[SB2_FLEET] bought patrol sh_N … at <id> for N px`.
4. Vyber loď → **Najmout** (posádka do plnej) → Kniha „nábor posádky“.
5. **Rozkazy** → **Hlídka** → klikni loď (x) → klikni stanicu → **Náhled**. **Má byť:** „Šance: ubrání N % · poškození
   N % · těžká ztráta N %“, riadok sily, „Hrozby: …“ (alebo „V oblasti není známá hrozba“), cesta a údržba.
   **Vydat rozkaz** → „Rozkaz vydán, začne v den N“. Log `order or_N patrol issued by …`.
6. Daj 2× **Další den**. **Má byť:** **Hlášení** s riadkami dňa („klidný den“ alebo „kontakt s …“), rádio „Hlášení
   flotily: …“ (najviac raz za minútu), Kniha „údržba flotily“ raz za deň; log `day N: order or_N patrol -> ok …` a
   `day N: fleet upkeep N px`.
7. **Přeprava** (Nákladní loď): **Odkud** = stanica s vývozom, **Kam** = iná stanica, **Náklad**, **Náhled**, **Vydat
   rozkaz**; po dni v cieli dôvod ceny „-N% přeprava firmy: …“.
8. (voliteľné) **Blokáda** s `/sb2 power fleet give heavy` na stanici frakcie: prvé **Vydat rozkaz** → „Blokáda vyhlásí
   válku …“, tlačidlo **Potvrdit válku**; ďalší deň cena +30 % „blokáda flotily firmy“, v Území krivda frakcie
   „naše blokáda“, Deník „… blokuje …“.
9. `/sb2 power fleet resolve` → aktívne rozkazy sa vyhodnotia hneď (hlásenia na pulte); `/sb2 power fleet` → prehľad.

10. **Čiastočná údržba:** s aspoň 2 loďami (jedna na rozkaze Hlídka) nechaj vo fonde cez Firma → Peníze → **Vybrat
    z fondu** iba toľko, koľko stojí údržba lode na rozkaze, a daj **Další den**. **Má byť:** loď na rozkaze pracuje,
    druhá má stav „neplacená“ (detail: počet dní a za koľko dní začne odchádzať posádka), bez vybranej lode súhrn
    „Den N: zaplaceno … z … px“, hlásenie a Deník „Neplacené lodě flotily“. Neplacenú loď nejde poslať na rozkaz.
11. Vyprázdni fond a daj 3× **Další den**: rozkaz „stojí: neplaceno“, od 3. dňa dezercia, fond nie je záporný. Potom
    `/sb2 power fleet money 50000` a **Další den**: „Údržba znovu zaplacena“, lode pracujú.

**Pošli:** screenshot záložky Rozkazy s náhľadom šancí a záložky Hlášení.

## 26. Pomenované sektory S0/S1: mená, rádio, záložka Sektor [save] (20 min)

Galaktické sektory (`docs/named-sectors.md` Status). Iba na fork builde s universe hostom. Body 7 a 10 potrebujú
druhého hráča / reštart servera.

1. Na lodi `/sb2 sectors` → „Sektor sc_…: <meno> (kultúra …)“ a titul. Po skoku do susedného systému v tom istom
   sektore rovnaký kľúč, po dlhšom skoku iný. Log `[SB2_SECTORS] running, … cell 80`.
2. Pri prvom vstupe do sektora rádio „Nový sektor: … · <titul>“ od Navigačného počítača; po návrate do 20 min žiadne,
   po 20 min krátke. Vypínač **Rádio sektorov** v Denníku (dole) správy vypne a zapne.
3. Denník: „Objavený sektor … (<hráč>)“; druhý člen skupinky v tom istom sektore už neobjavuje. Log
   `sector sc_… (<meno>) discovered on day N by <hráč>`.
4. Terminál → záložka **Sektor**: titul, vlastník a podiely, stanice, riziko s dôvodmi, trh, tovar, susedia. Po
   „Ďalší deň“ s blokádou z dema stúpne nebezpečenstvo a riadok ukáže blokádu. Skontroluj, že 7 záložiek a tlačidlo
   Obnoviť sa neprekrývajú (cs aj en).
5. Mapa galaxie: prvý SB2 riadok tooltipu systému je sektor („<meno> · <titul>“ alebo „neprebádaný“). Hranice na
   mape ešte nie sú (S2).
6. Co-op: rovnaké mená u oboch, rádio každému v jeho jazyku, po „Ďalší deň“ titul u oboch do 10 s.
7. Po večere hrania `/sb2 sectors stats` → odpíš / screenshot (stanice na sektor, vzdialenosti).
8. Reštart servera: rovnaké mená, vlastníci a tituly.

**Pošli:** screenshot záložky Sektor, tooltipu na mape a výstupu `/sb2 sectors stats`.

## 27. Nástenka zákaziek (Q0) [save] (10 min)

`docs/quests-bosses-arenas.md` fáza Q0. Potrebuje aspoň jednu stanicu s terminálom a admina (`/admin`).

1. Terminál → záložka **Zakázky**. **Má byť:** jeden zoznam zmlúv aj frakčných bounty (ak beží blokáda alebo vojna),
   karta začína `[Obchod]` alebo `[Boj]`; po kliknutí detail s riadkami **Proč / Po splnění / Bez zásahu** a odmenou.
   Tlačidlo **Filtr** prepína vše → zde → obchod → boj. Bez kariet: poznámka „Žádné zakázky“ (potom **Přidat testovací**
   smlouvu tlačidlom `+`, admin).
2. Dodávka ako doteraz: na karte tejto stanice tlačidlo **Odevzdat N** vyplatí pixely.
3. Bounty karta → **Přijmout**: „Připravuji zakázku…“, potom quest arc v denníku úloh; na nástenke Peacekeeperov je tá
   istá zákazka označená ako prijatá.
4. Prieskum cien: maj registrované aspoň 2 stanice do 4 jednotiek od seba, jednu **nenavštevuj** a daj 5× **Další den**
   (druhú medzitým otvor, aby bola „videná“). **Má byť:** karta `[Obchod] průzkum cen`, Deník „Nová zakázka na
   nástěnce“, log `[SB2_JOBS] posted jb_… (market_survey)`. **Sledovat** → quest v denníku úloh s cieľom na navigácii.
5. Priletí na tú stanicu a otvor terminál alebo nástenku. **Má byť:** „Průzkum hotový: dostal jsi N px.“, peniaze raz,
   quest sa ukončí, log `[SB2_JOBS] jb_… resolved by …`.
6. Obchodník so zmluvou (fork): tlačidlo **Zakázky (N)** otvorí tú istú nástenku iba pre túto stanicu.
7. Úradník frakcie (`E`): po prípadnej ponuke dokladu alebo knihy sa otvorí nástenka (jeho frakcia a táto stanica).

**Pošli:** screenshot záložky Zakázky s vybranou kartou a nástenky od úradníka.

## 28. Orbitálne udalosti O0: sondy a `/sb2 oe` [save] (15 min)

Fáza O0 (`docs/orbital-events.md` 14.1 a Status). Zatiaľ žiadne scény ani vraky v navigácii: sondy overia, čo
engine dovolí, a admin príkazy ukážu vznik, karty a zánik udalostí. Pred blokom `/admin`, fork build, potrebný
aspoň jeden navštívený terminál `sb2_market` (známa stanica). Sondy S1, S3, S8 robí blok 18 (netreba opakovať).

1. Na lodi v hviezdnom systéme `/sb2 escortprobe` a potom `/sb2 escortprobe warp beam` (si v dočasnej
   instancii `merchantastroship`, kde sa smie meniť vzduch aj gravitácia).
2. `/sb2 oe probe env` (stoj v lodi). **Má byť:** `[SB2_OE_PROBE] O-S2 PASS world=InstanceWorld:... here=<id> ...`
   (aspoň dve rôzne dungeon id). `O-S2 INFO ... one dungeon` je tiež platný výsledok (dekompresia by platila všade).
3. `/sb2 oe probe air` a 15 s sleduj postavu: 6 s bez vzduchu, potom 6 s bez gravitácie. **Má byť:**
   `[SB2_OE_PROBE] O-S1 PASS dungeon=... breathable true -> false -> true gravity ...`. Zapíš, či ti ubúdal dych
   (a či FU dýchacia výbava pomáha) a či si sa vznášal. Na planéte alebo na lodi sonda vypíše `O-S1 SKIP`.
4. `/sb2 oe probe items`. **Má byť:** `[SB2_OE_PROBE] O-S3 PASS spawnItem ff_spareparts x3 ... protected_dungeon=true`
   a pri tebe ležia 3 spare parts.
5. `/sb2 oe probe tool` a do 20 s vezmi do ruky Matter Manipulator. **Má byť:**
   `[SB2_OE_PROBE] O-S4 PASS primary=beamaxe itemType=beamminingtool` (s FU manipulátorom iné meno, rovnaký typ).
6. `/sb2 oe probe npc`, pri NPC stlač **E**. **Má byť:** NPC odíde beamom bez predmetov na zemi,
   `[SB2_OE_PROBE] O-S6 PASS interacted=true removed=true new_item_drops=0`.
7. `/sb2 oe probe currency keep`. **Má byť:** `[SB2_OE_PROBE] O-S7 PASS fuscienceresource before=N after_add_5=N+5`;
   v S.A.I.L. / výskume vidno o 5 viac. (Bez `keep` sa 5 bodov hneď odoberie.)
8. `/sb2 oe probe evac` (posledný, odíde z instancie). **Má byť:** si na svojej lodi a
   `[SB2_OE_PROBE] O-S5 PASS ... (own ship)`.
9. `/sb2 oe spawn wreck_convoy` → „Vytvorená udalosť oe_1: Vrak konvoja pri <stanica>“, log
   `[SB2_ORBITAL] spawned oe_1 wreck_convoy`. `/sb2 oe spawn anomaly ion_storm <iná stanica>` (jedna udalosť
   na systém). `/sb2 oe list` → karty s oknom, príčinou a uzlami; Deník má záznamy o vraku a anomálii.
10. 3 × `/sb2 day`, potom `/sb2 oe list`: vrak má menej uzlov a po 3. dni zmizne
    (`[SB2_ORBITAL] expired oe_1 wreck_convoy`, Deník „... zanikol“).
11. (voliteľné) `/sb2 oe auto on`, niekoľko `/sb2 day`: udalosti vznikajú samy zo stavu galaxie (najviac 2 denne,
    log `[SB2_ORBITAL] spawned ... (cause ...)`). Na konci `/sb2 oe auto off` (inak ostane zapnuté v uloženom
    vesmíre).

**Pošli:** „hotovo“ a poznámky z krokov 3 a 7 (riadky si prečítam z logu).

## 29. Hodina bez admina: galaxia žije sama [nový svet] (60 min hrania)

Iba bežné hranie na forku s **novým** `storage` (alebo novým vesmírom modu). **Žiadne** `/admin`, `/sb2 day`,
`/sb2 oe ...`, „Seed demo“, „+ Test“. Deň ekonomiky = 30 min odohraného času.

1. (0–15 min) Otvor obchodníka na Outposte a potom obchodníkov na aspoň dvoch ďalších svetoch v blízkych
   systémoch (dedina, stanica). Terminál netreba. **Má byť:** pri každom
   `[SB2] host: station ... registered (...) [auto]`, rasy sa nelíšia iba na `human`.
2. (30 min) **Má byť:** log `day 1 (... convoys +N ...)`, v termináli (ak ho máš) záložka **Konvoje** má riadky,
   **Deník** udalosti; nástenka / Zakázky má prieskum trhu (`[SB2_JOBS] posted ...`).
3. (60 min) **Má byť:** `day 2`, prvé konvoje dorazili; po návrate na stanicu zmenené ceny a správa
   „od poslednej návštevy“. Udalosť ORBITA (`[SB2_ORBITAL] spawned ...`) sa objaví náhodne, zvyčajne
   v prvých hodinách; jej absencia v prvej hodine nie je chyba.
4. Bez admina v termináli **nesmú** byť tlačidlá „Seed demo“, „Další den“, „+ Test“, „+/-100“.

**Nečakaj v prvej hodine:** blokády a vojny (hlad frakcie rastie až po viacerých dňoch a návštevách).

**Pošli:** „hotovo“, koľko staníc si navštívil a screenshot Konvojov a Deníka.

## 30. Skupiny komodít: hromadný predaj mimo 134 komodít [save] (10 min)

Predpoklad: planéta so stanicou (terminál) a obchodníkom.

1. Terminál, záložka Trh, filter „všetko“. Po najbližšom ekonomickom dni (alebo „Další den“) **má byť** 9 nových
   riadkov s ikonou: Plodiny a suroviny, Hotová jídla, Materiály, Součástky... (názvy v jazyku terminálu).
2. `/spawnitem applemash 500` a `/spawnitem fubrain 500`, predaj oboje obchodníkovi naraz. V logu
   `[SB2_TRADE] report ... sb2grp_crop ...` a `sb2grp_material`, agent `pressure` klesne.
3. Terminál → Obnoviť: riadky oboch skupín sú lacnejšie, dôvod „Hráčský tlak“.
4. Znova otvor obchodníka, ktorý predáva jedlo alebo materiál (napr. foodmerchant, automat): cena takej veci je
   nižšia a tooltip má riadok „Cena skupiny: …“.
5. `/spawnitem densiniumbar 101`, predaj 100 ks, znova otvor obchodníka a daj do predaja 1 ks: výkupná suma je
   nižšia ako cena FU (840) × 20 % = 168.

**Pošli:** screenshot záložky Trh a tooltipu z kroku 4.

## Koniec

Hru zavri cez menu a napíš **„hotovo“** (+ čísla blokov a screenshoty). Log si prečítam sám
(`python3 tools/local_dev.py results` vypíše aj počty riadkov podľa značky). Sledujem značky `[SB2]`,
`[SB2_UNIVERSE]`, `[SB2_COMPANY]`, `[SB2_POWER]`, `[SB2_ALMANAC]`, `[SB2_CONTRACTS]`, `[SB2_SMUGGLING]`, `[SB2_REP]`,
`[SB2_GOSSIP]`, `[SB2_TF]`, `[SB2_MAP]`, `[SB2_ESCORT_PROBE]`, `[SB2_ASL_PROBE]`, `[SB2_OE_PROBE]`, `[SB2_ORBITAL]`, `[SB2_ASSAULT]`, `[SB2_CHAINS]`, `[SB2] grid:`, plus každý `[Error]`.
`[SB2_GOSSIP]`, `[SB2_TF]`, `[SB2_MAP]`, `[SB2_ESCORT_PROBE]`, `[SB2_ASL_PROBE]`, `[SB2_FLEET]`, `[SB2_CHAINS]`, `[SB2] grid:`, plus každý `[Error]`.

## Vyhodnotenie

`python3 tools/local_dev.py results` vypíše pre rýchly test (Q) a bloky 1–26 stav z logu forku:
**PASS** (všetky kontrolné riadky bloku sú v logu, žiadna chyba), **FAIL** (riadok chyby bloku), **PARTIAL**
(blok bežal, chýbajú riadky, vypíše ktoré), **NOT RUN** (žiadna stopa), **MANUAL** (log blok nevie rozhodnúť,
kontroluje iba chybové riadky: 3, 8, 9, 10, 13, 16, 17, 21). Aj PASS pri blokoch s obrazovkou znamená iba
časť z logu, screenshot ostáva. Pri každom bloku sú 1–2 rozhodujúce riadky, na konci SB2 `[Error]`/`[Warn]`
zoskupené s počtom a jeden súčet chýb iných modov. Predvolene iba posledné sedenie (`starbound.log`);
`--since 08:30`, `--since "2027-01-01 08:30"` alebo `--since all` pridá staršie `starbound.log.N`
(dátum sedenia je odhad z času zmeny súboru). `--json` pre strojový výstup. Vzory sú v jednej tabuľke
`BLOCKS` v `tools/checklist_results.py`; nový blok checklistu = nový riadok tam a v teste
`tools/test_checklist_results.py`.
