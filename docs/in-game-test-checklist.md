# In-game test – checklist (fork, 2026-12-31)

Cieľ: za 15 minút overiť, že všetko od 13. 12. naozaj beží v hre. Každý krok hovorí **čo spustiť**, **prečo**
a **čo má byť vidieť**. Ak niečo nesedí, stačí screenshot; zvyšok si prečítam z logu
(`C:\Users\rasti\sb2_engine\logs\starbound.log`).

## 0. Príprava
1. Spusti **Steam** (fork načíta FU a mody z Workshopu cez Steam).
2. Steam Starbound **nesmie** bežať. Spusti `C:\Users\rasti\sb2_engine\win\starbound.exe`.
3. Načítaj postavu a choď na **planétu** (nie loď: na lodi stanica nevzniká). Do chatu `/admin`.

## 1. Diagnostika – `/sb2 status`
- **Prečo:** jedným príkazom ukáže, či beží ekonomika na serveri, úložisko a denník.
- **Má byť:** `universe host: running`, deň, počet staníc, úložisko v KB.
- Ak napíše, že príkaz nepozná, mod sa nenačítal – pošli screenshot.

## 2. Terminál – vzhľad
1. `/spawnitem sb2_market`, polož, otvor, klikni **Seed demo**.
2. **Prečo:** nový vzhľad (čitateľné stĺpce, ikony predmetov, detail s dôvodmi) zatiaľ nikto nevidel v hre.
3. **Má byť:** stĺpce Předmět / Základ / Cena / Změna / Za den / Hlavní důvod, ikony pred názvami,
   čísla s medzerou (`12 500`, nie štvorček), prepínač **Rozpis** ukáže násobiče.
4. Prejdi záložky **Frakce, Konvoje, Deník**. **Screenshot Trhu** mi pošli.

## 3. Hlavná slučka – tvoj obchod hýbe trhom
1. `/spawnitem vendingmachine`, polož, otvor, kúp **40 kusov** jedla alebo liekov.
2. **Prečo:** toto je jadro modu – nákup má hneď zdvihnúť cenu a ukázať prečo.
3. Zavri a znova otvor automat. **Má byť:** vyššia cena, tooltip „Hráčský tlak“.
4. `/sb2 trades` – **má byť** tvoj nákup v zozname.
5. V termináli **Obnovit**, vyber ten predmet: v detaile „Hráčský tlak … (tvoje meno)“.
6. Klikni **Další den**, počkaj ~30 s, **Deník**: záznam s tvojím menom.
7. Predaj niečo späť: cena má klesnúť.

## 4. Boss (voliteľné)
1. `/spawnitem sb2_inactiverobot`, polož na **voľný povrch pod oblohou**, použi 2× do 20 s, poraz bossa.
2. **Prečo:** oltáre a zápis porážky do denníka ešte nebežali v hre.
3. **Má byť:** boss nad zemou s grafikou, po porážke záznam v Deníku (tlačidlo **bossové** ukáže ikonu).

## 5. Čeština (len pozrieť)
- Tooltip predmetu: rarita **Neobvyklý / Vzácný** (nie „Uncommon“), zbraň **Obouruční**.
- Pracovný stôl: dlhé názvy sa neprekrývajú, odznak **NOVÉ**, pole **Hledat**.

## 6. Export (voliteľné)
- `/sb2 export` – **má byť** cesta k súboru v `storage\sb2_exports\`; otvor ho, diakritika má sedieť.

## 7. Nedostatok a vojna (KI-021, voliteľné, ~5 min)
- **Prečo:** nedostatok tovaru teraz vzniká sám (spotreba, konvoje, tvoje obchody) a z hladu frakcie môže vzniknúť blokáda a vojna.
- **Nová galaxia** (nová postava alebo nový vesmír): v starom save môžu mať všetky stanice rovnaký export (KI-030) a hlad nevznikne.
- Polož terminál aspoň na 2–3 svetoch rôznych rás, potom v termináli ~10× **Další den** (vždy počkaj pár sekúnd).
- **Má byť:** v Deníku nedostatok jedla, rastúca agresia, blokáda, vojna; pri cene dôvod „Nedostatek“.

## Koniec
Hru zavri a napíš **„hotovo“** (+ screenshoty). Log si prečítam sám.
