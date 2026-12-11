# Zadanie pre prekladateľského agenta (FU → čeština)

Používa sa pre každú dávku vo fáze T1 (názvy) a neskôr T2/T3. Lacný model (Sonnet alebo
podobný) stačí; drahý model na hromadný preklad nepoužívať. Jedna dávka = cca 1 000 reťazcov.

## Vstup a výstup

- Vstup: JSON pole anglických reťazcov `in_NN.json`.
- Pravidlá: `translations/glossary_cs.md`, prečítať celé a dodržať.
- Výstup: `out_NN.json`, jeden JSON objekt `{"anglický reťazec": "český preklad"}`. Kľúč
  musí byť bajt po bajte zhodný so vstupom, každý vstup práve raz, žiadne prázdne hodnoty,
  UTF-8 s diakritikou.

## Validácia pred odovzdaním (Python)

1. `set(out) == set(in)`.
2. Žiadna prázdna hodnota.
3. Pre každý pár rovnaký počet a poradie značiek `^…;` a glyfov `\ue0xx`.
4. Vypísať počet hodnôt dlhších než `1.3 * len(en) + 4` a skrátiť ich.

## Kvalita

Prirodzená česká herná lokalizácia, konzistentná terminológia („X Ship Door“ → „Lodní dveře X“
všade), zhoda rodu a pádu, malé písmená pri obecných podstatných menách, nepreklápať anglický
slovosled mechanicky. Vlastné mená, čísla, Mk, rímske číslice a skratky bez zmeny.

## Hlásenie

Tri riadky: počet položiek, výsledok validácie, max 10 neistých termínov s voľbou.
