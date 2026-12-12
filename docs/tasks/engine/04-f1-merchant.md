# 04 – F1: ceny a dôvody v merchant okne (vetva `sb2/f1-merchant`, repo fork)

Cieľ: merchant okno zoberie per-item výkupnú cenu a zobrazí dôvod ceny, aby P-A z
`docs/m4-decision-options.md` 3.1 fungoval bez triku s popisom položky. Prečítaj
`docs/engine-fork.md` sekciu 3 (F1) a `source/frontend/StarMerchantInterface.{hpp,cpp}`.

## Čo už funguje (neprepisovať)

Nákup: `StarMerchantInterface.cpp:247` berie `itemConfig.getInt("price", item->price())`, takže
per-item `price` v `interactData.items[]` sa rešpektuje. Výkup: `:337` používa iba
`item->price() * sellFactor`.

## Zmeny

1. **Výkup per položka**: v `interactData` nový voliteľný objekt `sellPrices: { "<itemName>": <int> }`.
   Pri výpočte `m_sellTotal` a pri zobrazení výkupnej ceny použi `sellPrices[name]` ak existuje,
   inak dnešný výpočet. Bez `sellPrices` sa správanie nemení (vanilla kompatibilita).
2. **Dôvod ceny**: v `interactData.items[]` nový voliteľný reťazec `priceReason` (už preložený text,
   môže obsahovať `^color;` značky). Zobraz ho v tooltipe položky pod cenou; ak chýba, tooltip je
   ako dnes. Nájdi, kde okno skladá tooltip (hľadaj `tooltip`/`ItemTooltipBuilder` vo
   `source/frontend/`), neduplikuj logiku.
3. **Callback do Lua (voliteľné, ak 1 a 2 sú hotové)**: `interactData.priceScript` s funkciou
   `price(itemDescriptor, count) -> {buy=, sell=, reason=}` volanou pri otvorení okna cez existujúci
   ScriptPane mechanizmus. Ak by to znamenalo nový Lua kontext v okne, nerob to, zapíš návrh.
4. Dokumentácia: `doc/lua/openstarbound/merchant.md` (nový) s popisom `items[].price`,
   `items[].priceReason`, `sellPrices`.
5. Test: `source/test/merchant_price_test.cpp` (gtest) na čistú funkciu výpočtu ceny, ktorú vyčleníš
   z okna (`MerchantPricing::buyPrice(itemConfig, item, buyFactor)`, `sellPrice(...)`), aby sa dala
   testovať bez UI. Pridaj do `source/test/CMakeLists.txt`.
6. Verzia: žiadna zmena sieťového protokolu ani savu (`interactData` je JSON, klient bez tejto zmeny
   polia ignoruje). Zapíš to do PR.

## Odovzdanie

Build prejde, gtest prejde. PR na `main` forku. Test plan pre hru: prototyp
`prototypes/q3_merchant_price_test/` z repa modu, krok s dynamickým shopom ukáže výkup 2× a dôvod
v tooltipe. Do `docs/engine-fork.md` sekcie 3 (repo mod, samostatný malý PR) doplň F1 ako
„implementované vo forku, commit <sha>“.
