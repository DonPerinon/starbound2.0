# Merchant hook (M6)

Stav: implementované 2026-12-13, čaká na in-game test na forku (`docs/m4-decision-options.md` varianta **P-A**, sekcia 2.6/3.1).

## 1. Čo robí

Keď sa otvorí obchodník (NPC alebo objekt) na svete, ktorý je stanicou ekonomiky, jeho `OpenMerchantInterface` config sa zdekoruje:

| Pole | Hodnota | Zdroj |
|---|---|---|
| `items[i].price` | `round(FU cena záznamu × final/base)`, min. 1 | `last_final_price / base_price` z market stavu stanice |
| `items[i].priceReason` | hlavička „Trhová cena +30 % oproti základu“ + top 3 dôvody (`^orange;+30% Blokáda Apex^reset;`), v jazyku hráča | `top_reasons_cache`, `sb2_i18n`, `sb2_market_view.reasonLines` |
| `sellPrices[item]` | `round(FU cena kusu × final/base × sellFactor obchodníka)` | rovnaký pomer; `sellFactor` je obchodníkov vlastný |

Pravidlá:
- **FU je základ, ekonomika ho škáluje pomerom.** FU `price`, `buyFactor` a `sellFactor` ostávajú; nemeníme FU balance (CLAUDE.md out of scope). Položky, ktoré ekonomika nesleduje (`sb2_economy_tags.config` `item_overrides`), a položky s `final == base` ostanú bajt po bajte nedotknuté.
- Vlastný záznam obchodníka v `sellPrices` má prednosť.
- Na vanilla engine (bez F1) funguje nákupná cena (`price` je vanilla pole); `priceReason` a `sellPrices` engine ignoruje.

## 2. Kde sú dáta

Univerzum drží iba kategóriové snapshoty (trade flow), per-item ceny sú v **market stave stanice** vo world property `sb2_market_state_<uid>_<station_id>` (zapisuje ho agent stanice, `sb2_station_agent`). Merchant skripty bežia na serverovom svete, kde je táto property synchrónne čitateľná, takže nie je potrebná universe správa ani universe skript (`universe_server.config.patch` sa nemení).

- `uid` = world property `sb2_agent_uid` (agent ju nastaví pri `hello`).
- `station_id` = sanitizované `world.id()` (rovnako ako `sb2_market`; svet = stanica, v0.1 rozhodnutie v `sb2_station`). Parameter objektu `sb2_station_id` sa v hooku nepoužíva.
- Čítanie je read-only a bez migrácií: stav inej schémy alebo poškodený sa nepoužije (agent ho aj tak neprepíše).
- **Stanicou je svet s `sb2_market` terminálom**, ktorý hostiteľ obslúžil (hello/deliver), **alebo svet s obchodníkom, ktorý sa sám zaregistroval** (automatické stanice, `docs/auto-stations.md`: kvalifikácia sveta, stropy, agent ako stagehand). Kým stav nevznikne (prvé otvorenie), obchodníci ostávajú na FU cenách (info log `no market state`).

## 3. Čo je hooknuté

| Typ | Ako | Súbory |
|---|---|---|
| NPC obchodníci (všetky s `behavior: "merchant"`, vanilla aj FU: napr. `merchant`, `catmerchant`, `elduukharmerchant`, `barista`, `foolcook`, `humansmuggler`, biome a tenant obchodníci) | patch `behaviors/npc/merchant.behavior` pridá `sb2_merchant_npc.lua` do `scripts`; ten obalí globálne `interact()` z `/npcs/bmain.lua` | `mod/behaviors/npc/merchant.behavior.patch`, `sb2_merchant_npc.lua` |
| Obchodné objekty (16 vanilla + 8 FU, napr. Ursa Miner, Terramart, automaty, FU vending, `shipyardwelding`) | `<objekt>.object.patch` pridá `sb2_merchant_object.lua` do `scripts`; `onInteraction` vráti dekorovaný `interactData` | `mod/objects/**/*.object.patch` (generuje `tools/gen_merchant_patches.py`, `--check` v CI), `sb2_merchant_object.lua` |
| Testovací stánok | `sb2_trade_stall` (predáva `liquidwater`, `titaniumbar`, `corefragment`, `torch`) | `mod/objects/sb2_trade_stall/` |

Peacekeeper stanice: `peacekeepervendingmachine` (vanilla `OpenMerchantInterface` s `interactData`) je medzi hooknutými objektmi a svet stanice sa kvalifikuje ako auto stanica (`docs/auto-stations.md` 2.1). Objekt s inou ako merchant akciou (napr. `peacekeeperstore1..4` = `OpenCraftingInterface`) sa nehookuje a ostáva čisto FU/vanilla.

Nehooknuté: FU `goodstrader` (ScriptPane, nie merchant okno), obchodníci s vlastným `interact` ktorý nevracia `OpenMerchantInterface`, monštrá. Wrapper beží pri **otvorení**, nie pri `buildTradingConfig`, preto ceny sledujú aktuálny deň aj pri NPC, ktoré si config cachujú.

Žiadny FU/vanilla súbor sa neprepisuje; patche iba pridávajú skript do zoznamu `scripts`.

## 4. Jazyk

Server nepozná jazyk klienta. `sb2_merchant_client.lua` (generic script kontext hráča) odpovedá na entity správu `sb2.merchant.language`; glue si jazyk vyžiada pri otvorení a drží ho 10 minút. **Prvé otvorenie hráča po načítaní sveta ide v default jazyku (en)**, ďalšie v jeho jazyku. Text je stále cez `sb2_i18n` (`merchant.header`, `reason.*`, `faction.*`).

## 5. Bezpečnosť a výkon

- Každá cesta je v `pcall`; pri akejkoľvek chybe sa otvorí neupravený FU config a chyba sa zaloguje raz (`[SB2_MERCHANT]`).
- Cache: market stav + snapshot per jazyk `cache_ttl_seconds` (20 s). Mimo TTL jedno `world.getProperty` (~13 KB), zložiť snapshot pre 3–30 položiek. Per otvorenie O(počet položiek).
- Konfigurácia (`mod/configs/sb2_merchants.config`): `enabled`, TTL, farby, počet riadkov dôvodov, `sell_prices`, `npc.exclude_types`, `objects.exclude_names`.

## 6. Test plan

Pozri popis PR; skrátene: terminál → Seed demo → `sb2_trade_stall` → ceny a tooltip; Ursa Miner / FU NPC obchodník.

## 7. Známe obmedzenia

1. Iba 3 sledované položky (`item_overrides`), kým sa nerozšíri tag config (FU tag `ore/food/...` auto-sledovanie je v `sb2_economy_tags`, ale agent zakladá stav iba z `item_overrides`).
2. Stanica už nepotrebuje terminál (viď `docs/auto-stations.md`); prvé otvorenie na svete bez stavu ostáva na FU cenách.
3. S-B (bez universe hostu) funguje rovnako, ak je `sb2_agent_uid` nastavený; vanilla engine bez F1 ukáže iba nákupnú cenu.
4. Prvé otvorenie v default jazyku (viď 4).
5. Hook iba číta a dekoruje ceny; nákupy z merchant okna neposiela (engine na ne nemá callback), takže hráčsky tlak a jeho meno (`pressure_player`, KI-018) vznikajú zatiaľ iba cez `sb2_market_state.applyTransaction(..., player)` (Seed demo, neskôr terminálový `commit`).
