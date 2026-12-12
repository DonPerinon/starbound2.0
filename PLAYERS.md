# Starbound 2.0 – pro hráče / pre hráčov

Rozšíření pro **Starbound + Frackin' Universe**. Verze 0.1 je ve vývoji: obsahuje tržní terminál s ukázkovými daty a úplný český překlad. Živá ekonomika (ceny, konvoje, frakce) se do hry teprve napojuje.

---

## Čeština

### Co mod dělá
- **Tržní terminál `sb2_market`** – ukazuje ceny zboží a hlavně *proč* jsou takové („+30 % blokáda Apexů“). Záložka **Frakce** ukazuje, kdo ovládá které systémy, blokády a války.
- **Živá ekonomika (připravuje se)** – ceny podle nabídky a poptávky, konvoje NPC mezi stanicemi, frakce, které obchod ovlivňují.
- **Český překlad** – Frackin' Universe, základní hra, Arcana a Elithian Races (přes 124 000 textů, zatím pracovní verze).

### Co potřebuješ
- Starbound ze Steamu.
- **Frackin' Universe** ze Steam Workshopu (povinné).
- Volitelně Arcana a Elithian Races: překlad se jich týká, jen když je máš.

### Instalace
1. Soubory `sb2.pak` a `sb2_fu_cs.pak` zkopíruj do složky `Starbound\mods\` (ve Steamu: pravý klik na Starbound → Spravovat → Procházet místní soubory).
2. Hru spouštěj **přes Steam**, jinak se nenačte Frackin' Universe a hra spadne.
3. Překlad funguje sám, nic se nezapíná. Jazyk terminálu `sb2_market` přepneš tlačítkem v terminálu (EN / SK / CS).

### Vyzkoušení terminálu
1. V chatu napiš `/admin`, pak `/spawnitem sb2_market`.
2. Terminál polož a otevři (**E**). Tlačítko **Seed demo** naplní ukázková data.

### Známé problémy
- Překlad je pracovní verze: najdeš v něm chyby a místy angličtinu (texty napevno v kódu hry nebo FU, nápisy v obrázcích).
- Seznam chyb: `KNOWN_ISSUES.md`. Chybu nahlas s screenshotem (**F12**) a souborem `Starbound\storage\starbound.log`.

---

## Slovenčina

### Čo mod robí
- **Trhový terminál `sb2_market`** – ukazuje ceny tovaru a hlavne *prečo* sú také („+30 % blokáda Apexov“). Záložka **Frakcie** ukazuje, kto ovláda ktoré systémy, blokády a vojny.
- **Živá ekonomika (pripravuje sa)** – ceny podľa ponuky a dopytu, konvoje NPC medzi stanicami, frakcie, ktoré obchod ovplyvňujú.
- **Český preklad** – Frackin' Universe, základná hra, Arcana a Elithian Races. Slovenský preklad hry zatiaľ nie je, terminál `sb2_market` je po slovensky.

### Čo potrebuješ
- Starbound zo Steamu.
- **Frackin' Universe** zo Steam Workshopu (povinné).
- Voliteľne Arcana a Elithian Races.

### Inštalácia
1. Súbory `sb2.pak` a `sb2_fu_cs.pak` skopíruj do priečinka `Starbound\mods\` (v Steame: pravý klik na Starbound → Spravovať → Prehľadávať lokálne súbory). Ak nechceš češtinu v hre, `sb2_fu_cs.pak` vynechaj.
2. Hru spúšťaj **cez Steam**, inak sa nenačíta Frackin' Universe a hra spadne.
3. Jazyk terminálu `sb2_market` prepneš tlačidlom v termináli (EN / SK / CS).

### Vyskúšanie terminálu
1. Do chatu napíš `/admin`, potom `/spawnitem sb2_market`.
2. Terminál polož a otvor (**E**). Tlačidlo **Seed demo** naplní ukážkové dáta.

### Známe problémy
- Preklad je pracovná verzia, nájdeš v ňom chyby a miestami angličtinu.
- Zoznam chýb: `KNOWN_ISSUES.md`. Chybu nahlás so screenshotom (**F12**) a súborom `Starbound\storage\starbound.log`.

---

Pro vývojáře / pre vývojárov: `README.md`, `docs/MODDING.md`. Balíky sa stavajú príkazom `python tools/release.py --include-draft`.
