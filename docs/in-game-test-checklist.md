# In-game test – checklist (fork, 2026-12-31)

Cieľ: overiť v hre všetko, čo je nainštalované vo forku a ešte nebežalo (mod PR #35–#48, fork PR #9–#18).
Bloky sú zoradené podľa dôležitosti; každý trvá 3–10 minút. Stačí spraviť toľko blokov, koľko je čas,
vždy od začiatku. Pri každom bloku je, čo poslať späť: **screenshot** alebo len **„hotovo“**. Log si prečítam sám.

Už overené skôr (netreba opakovať): nákup v automate zdvihne cenu s dôvodom „Hráčský tlak“, Deník ukazuje
udalosti, terminál sa otvorí, starý svet sa načíta.

Značky: **[save]** = stačí existujúci save, **[nový]** = nová postava alebo nový vesmír.

## 0. Príprava (5 min)

1. Hra nesmie bežať. V PowerShelli: `tasklist /FI "IMAGENAME eq starbound.exe"` musí napísať, že nič nebeží.
2. Záloha: priečinok `C:\Users\rasti\sb2_engine\storage.bak-20261231-before-history-move` musí existovať.
   Ak chýba, skopíruj `C:\Users\rasti\sb2_engine\storage` vedľa pod týmto menom ešte pred spustením.
3. Spusti **Steam**, potom `C:\Users\rasti\sb2_engine\win\starbound.exe` (nie Steam Starbound).
4. Načítaj postavu, choď na **planétu** (nie loď). Do chatu `/admin`.
5. Užitočné príkazy:
   - `/spawnitem money 10000` – pixely
   - `/spawnitem sb2_market` – terminál (stanica vznikne tam, kde stojí)
   - `/spawnitem vendingmachine` – obchodník (automat)
   - `/spawnitem sb2_grid_monitor` – monitor elektrickej siete
   - `/spawnitem powderednarcotics 5` – kontraband
   - `/spawnitem commonassaultrifle` a `/spawnitem kluexstaff` – bežná a legendárna zbraň
   - `/spawnitem titaniumore 50`, `/spawnitem titaniumbar 20` – suroviny pre reťazce
   - `/sb2 status`, `/sb2 day` (ďalší ekonomický deň), `/sb2 trades`, `/sb2 help`

## 1. Úložisko 32 MiB a presun Denníka [save] (5 min)

Fork F34 (#13) + mod #45, migrácia trhu v2 → v3 (#38), export pre staré savy (#48).

1. Po načítaní sveta `/sb2 status`.
   **Má byť:** úložisko s limitom **32 MB** (nie 4), percento nízke.
2. Polož/otvor terminál, záložka **Deník**: staré udalosti z predchádzajúceho hrania sú stále tam,
   v pätičke „Úložiště: X z 32 MB (Z %)“.
3. Zavri hru úplne (menu → Quit), znova spusti, načítaj tú istú postavu, otvor Deník.
   **Má byť:** tie isté udalosti, žiadne duplikáty, nič nezmizlo.
4. V logu má byť raz `[SB2] event log: moved ...` (pri prvom štarte), potom už iba
   `[SB2_UNIVERSE] event log storage: MAIN mod storage`.

**Pošli:** screenshot `/sb2 status` + pätičky Denníka. Ak Deník po reštarte chýba, **ďalej nehraj** a napíš mi.

## 2. Trh: graf ceny a množstvo u obchodníka [save] (6 min)

Mod #38 (graf), fork #10 (zadanie počtu).

1. Terminál → **Seed demo** → záložka **Trh** → vyber titánovú rudu → tlačidlo **Graf**.
   **Má byť:** čiara s bodmi za dni, konvoj v legende.
2. 2× **Další den** (vždy pár sekúnd počkaj), **Obnovit**: graf pribudol o body.
3. Prepni záložky a jazyk (Lang) s otvoreným grafom: graf nepresakuje do iných záložiek.
4. Automat: vyber tovar, klikni do poľa s počtom, napíš `25`. **Má byť:** počet 25, celková cena sa hneď
   prepočíta; číslo nad maximum sa oreže na maximum; Enter iba potvrdí, nekúpi. Kúp.
5. Terminál → **Další den** → graf toho tovaru: dnešný bod vyšší, značka tlaku.

**Pošli:** screenshot grafu.

## 3. Priemyselné reťazce [save] (4 min)

Mod #43, ladenie #48.

1. Terminál → Trh → vyber titánovú tyč → v detaile prepínač **Řetězec**.
   **Má byť:** blok s rudou a počtom receptov, texty bez rozbitých znakov (šípky `←`).
2. Ak je v deme blokáda: 2× **Další den** → pri tyči dôvod „vstup: titánová ruda … (blokáda …)“.
3. V logu nesmie byť `[SB2_CHAINS]` hláška o vypnutí reťazcov (rozdielne recepty).

**Pošli:** screenshot detailu s reťazcom.

## 4. Zakázky a tlačidlo u obchodníka [save] (8 min)

Mod #35–#37, fork #9.

1. Terminál → záložka **Zakázky** → admin **+ Test**.
   **Má byť:** karta s tovarom, množstvom, odmenou nad trhom, dôvodom; v Deníku „Nová zakázka: …“.
2. Otvor automat na tej istej stanici. **Má byť:** tlačidlo **Zakázky (1)** vpravo od Kúpiť/Predať;
   tovar zo zakázky v ponuke chýba.
3. Klikni **Zakázky (1)**: okno obchodníka sa zavrie, otvorí sa okno zakázok stanice.
4. `/spawnitem <tovar z karty> <polovica množstva>` (ak je to jedlo, vezmi ho z hry alebo spawnni;
   jedlo s hnitím musí ísť odovzdať), **Odevzdat N**.
   **Má byť:** pixely pribudnú **raz**, karta „zostáva N“; do ~30 s v Trhu dôvod „dodávka zo zakázky“.
5. Odovzdaj zvyšok: zakázka hotová, obchodník tovar zase predáva.

**Pošli:** screenshot okna obchodníka s tlačidlom + „hotovo“.

## 5. Reputácia [save] (6 min)

Mod #39.

1. Terminál → **Frakce**: sekcia REPUTACE, domovská frakcia tvojej rasy +100 (Důvěryhodný), ostatné 0.
2. Predaj v automate tovar za ~5000 px, po ~10 s Obnovit: pri frakcii stanice „+N obchod“.
3. Admin **Rep +100** 2× → Ctěný. Otvor automat: ceny nižšie, v tooltipe riadok s reputáciou.
   Deník: zmena úrovne.
4. Admin **Rep −100** 4× → Nepřítel: palivo a zbrane v ponuke chýbajú, ceny vyššie s dôvodom.
   Ďalšie 4× −100 → Úhlavní nepřítel: automat sa neotvorí, vyskočí okno s dôvodom.
5. Vráť reputáciu späť (Rep +100 až na neutrál), aby nekazila ďalšie bloky.

**Pošli:** screenshot tooltipu ceny pri Ctěný + okna odmietnutia.

## 6. Colnica a vojnový režim [save] (10 min)

Mod #47 (vojnový režim neberie legendárne a nevyhnutné zbrane).

1. Terminál → tlačidlo **Celnice**: kontrola v %, zoznam kontrabandu, frakcie. Zapni **100%** (Test 100 %: ano).
2. `/spawnitem powderednarcotics 5`, daj ich postupne do inventára, do akčnej lišty, do ruky:
   v Celnici **Obnovit** → „Máte u sebe“ ich vidí vždy.
3. Odíď na loď a beamni sa späť na planétu s terminálom.
   **Má byť:** okno CELNÍ KONTROLA s tovarom, hodnotou, dôvodom a voľbami Zaplatit / Úplatek / Odmítnout.
4. **Zaplatit**: narkotiká zmiznú, pixely ubudnú **raz**, Deník `customs.seized`.
5. Znova narkotiká, znova príchod → **Úplatek** (výsledok podľa šance v okne).
6. Znova príchod → **Odmítnout**: objavia sa colníci a útočia; utečieš na loď. Automat na stanici potom
   odmietne obchod s dôvodom.
7. Vojnový režim: Seed demo má vojnu; ak stanica patrí frakcii vo vojne, daj do inventára
   `commonassaultrifle` aj `kluexstaff`, Celnice → Obnovit.
   **Má byť:** bežná puška je v „Máte u sebe“ (vojnový režim), **legendárna kluexstaff nie**, ani manipulátor.
8. Na konci vypni **100%**.

**Pošli:** screenshot colného okna + Celnice z kroku 7.

## 7. Riziko konvojov [save] (4 min)

Mod #41, ladenie #48.

1. Terminál → Seed demo (ak ešte nie) → 2× **Další den** → záložka **Konvoje**.
   **Má byť:** stĺpec Riziko; konvoj z vojnovej zóny alebo blokády má riziko > 0 s riadkom „vojna …“ /
   „blokáda …“ v detaile a dve predpovede ceny (príchod aj prepad).
2. Ďalších ~5× **Další den**. Ak sa niektorý konvoj stratí: stav PŘEPADEN, v cieli dôvod ceny
   „konvoj … přepaden“, v Deníku `convoy.lost`. (Strata nie je istá, ide o náhodu.)

**Pošli:** screenshot Konvojov s rizikom.

## 8. Súhrn pri príchode a klebetná sonda [save] (5 min)

Mod #40.

1. Pri stanici s terminálom: odíď na loď, `/sb2 day` 2×, vráť sa na planétu.
   **Má byť:** do ~5 s rádiová správa, max 3 udalosti a „(+N ďalších)“; v ten istý deň druhý príchod nič.
2. Deník → prepínač **Souhrn příletu**: vypni, odíď/príď s `/sb2 day` → nič. Zapni späť.
3. Postav sa k NPC na stanici (ak tam nie je, `/spawnnpc human villager`), `/sb2 gossipprobe`.
   **Má byť:** v chate `CALLED` a NPC povie vetu v bubline. Ak chat povie `CALLED`, ale bublina nie je, napíš.

**Pošli:** screenshot rádiovej správy + „bublina áno/nie“.

## 9. Galaktická mapa a vrstvy canvasu [save] (6 min)

Mod #42 a #46, fork #14.

1. Na lodi otvor navigačnú konzolu. **Má byť:** tlačidlá vrstiev **Frakce** a **Konflikty**,
   farebné územia frakcií, sporný systém šachovnicou, blokáda kruhom, vojna hrubou hranicou, štítky s dňami.
2. Posun a zoom: územie sa hýbe s hviezdami, okraje ostré, bez sekania.
3. Prejdi myšou nad systém so stanicou: tooltip s vlastníkom/podielmi, blokádou, vojnou, nedostatkom,
   počtom staníc a vekom dát.
4. `/scriptpane` (bez parametra): demo okno vrstiev. Posuň, klikni **300x300**,
   v stavovom riadku `drawMicros`; obraz ostrý aj pri inej mierke UI (Options → Interface scale 2 a 3).

**Pošli:** screenshot mapy s tooltipom + screenshot dema.

## 10. Elektrická sieť [save] (10 min)

Fork #15 a #17, mod #44, shim `fupower.lua`.

1. Log po štarte: `[SB2] grid: fupower.lua shim installed`. Ak je tam `FU fupower.lua changed`, napíš (sieť beží po starom).
2. Postav: `isn_solarpanel`, `isn_thermalgenerator` (s uhlím), `isn_battery_t1`, `isn_arcsmelter`,
   `fu_growingtray`, `isn_radiostationnew`, `isn_atmosregulator`; prepoj `wiretool`, generátory cez
   `smallwallswitch`. Pridaj `sb2_grid_monitor` a pripoj ho drôtom k sieti.
3. Otvor monitor. **Má byť:** stav Stabilní, výroba vs spotreba, nabitie batérie, výdrž, poradie vypínania.
   Stroje bežia ako predtým.
4. Vypni solárny panel aj generátor vypínačom. **Má byť:** Běží na baterie; keď batéria dôjde, Nedostatek proudu:
   najprv sa vypne rádio, potom tray, atmos regulátor posledný. Zapni späť: stroje sa vracajú postupne, bez blikania.
5. V monitore u stroja **Držet déle** / **Shodit dřív**: poradie sa zmení.
6. Rozbi čiastočne nabitú batériu a polož ju inde: náboj ostal.
7. Ulož a odíď zo sveta (na loď), vráť sa: monitor ukazuje tú istú sieť a poradie (fix #17: uzly sa zaregistrujú hneď).
8. Nechaj dobehnúť palivo pri prázdnej batérii: Výpadek, v Deníku výpadok proudu; po doplnení obnovené.

**Pošli:** screenshot monitora pri stave Nedostatek proudu.

## 11. Výkon skriptov `/sb2perf` [save] (3 min)

Fork #11.

1. Pri sieti z bloku 10: `/sb2perf on`, počkaj 15 s, `/sb2perf show`.
   **Má byť:** súčty za svet, top skripty, top entity v ms.
2. `/sb2perf dump` → súbor v `C:\Users\rasti\sb2_engine\storage\sb2_perf\`. `/sb2perf off`.

**Pošli:** screenshot výpisu `show`.

## 12. Kvapaliny (F19) – čaká na objekty

Fork #16 je v engine, ale mod ešte nemá rúry, nádrž, port ani výpust. Netestovať, doplním po ich pridaní.

## 13. Silové polia (F20) – čaká na objekty

Fork #18 je v engine, ale mod ešte nemá generátor poľa. Netestovať, doplním po jeho pridaní.

## 14. Nedostatok a vojna sami od seba [nový] (voliteľné, 10 min)

1. Nová postava alebo nový vesmír. Polož terminál aspoň na 2–3 svetoch rôznych rás.
2. V termináli ~10× **Další den** (vždy počkaj pár sekúnd).
3. **Má byť:** v Deníku nedostatok jedla, rastúca agresia, blokáda, vojna; pri cene dôvod „Nedostatek“;
   v Konvojoch riziko a občas stratený konvoj (do ~5 %).

**Pošli:** „hotovo“ + screenshot Deníka.

## 15. Prieskum planéty – terraformácia T0 [nový] (6 min)

1. `/spawnitem sb2_tf_scanner`, polož na zem, otvor. Nič sa v logu nesmie objaviť s `[SB2_TF]`.
2. Na mesiaci alebo sopečnej planéte: hrozby s menami ako v ikonách FU, vzduch, osi s cieľmi, odhad dní, procesory, vstupy.
3. `Ustáliť` / `Premeniť`, šípky menia cieľový bióm, `Viac`/`Menej` mení počet procesorov (dni klesajú, príkon rastie).
4. Na záhradnej planéte: „Nie je čo ustáliť“, premena ostáva. Na lodi: „Nedá sa terraformovať“.
5. Po použití FU terraformera na KÓPII sveta: skener ukáže nové hrozby a vetu, že planéta bola zmenená.
6. Prieskum nič nemení: počasie, bloky a efekty sú po skene rovnaké.

## Koniec

Hru zavri cez menu a napíš **„hotovo“** (+ screenshoty, pri ktorých blokoch). Log si prečítam sám z
`C:\Users\rasti\sb2_engine\logs\starbound.log`. Sledujem v ňom značky `[SB2]`, `[SB2_UNIVERSE]`,
`[SB2_SMUGGLING]`, `[SB2_GRID]`, `[SB2_MAP]` a `[SB2] grid:`, plus každý `[Error]`.
