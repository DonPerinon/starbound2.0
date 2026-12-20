# Hlavná slučka: hráčov obchod hýbe trhom (v0.1)

Stav: návrh 2026-12-20, schválený autorom ("navrhuj a rob"). Priorita pred všetkými novými funkciami
(brzda z 2026-12-13, `CLAUDE.md`).

## 1. Cieľ

Prvá slučka, v ktorej hráč cíti hĺbku: *hráč obchoduje → trh stanice zareaguje → hráč to vidí a využije*.

Akceptačný test v hre (10 minút, fork, jeden hráč):
1. Na stanici A kúpim 40 konzerv u obchodníka. Pri ďalšom otvorení obchodu je cena konzerv vyššia
   a tooltip ukazuje dôvod "Hráčsky tlak" (napr. "+12 % Hráčsky tlak").
2. Terminál (Trh) ukazuje rovnakú cenu a dôvod, Deník po ďalšom ekonomickom dni zápis
   `market.player_pressure` s mojím menom (nie "?").
3. Na stanici B (iný svet) predám konzervy; výkupná cena tam nie je ovplyvnená mojím nákupom na A.
4. Predaj na A naopak tlačí výkupnú cenu dole (ponuka rastie).
5. Admin tlačidlo "Další den" v termináli posunie ekonomický deň, aby sa test nemusel čakať 30 minút.

## 2. Čo už existuje

- Vanilla `MerchantPane` (fork `source/frontend/StarMerchantInterface.cpp`) po kúpe pošle zdrojovej
  entite (NPC obchodník / objekt) entity message `onBuy {item = descriptor, total}` a po predaji
  `onSell {items = [descriptors], total}`. Nikto ich dnes nespracúva (ani vanilla, ani FU).
- Merchant hook (M6, `sb2_merchant_glue`, `sb2_merchant_npc`, `sb2_merchant_object`) beží v skriptoch
  tých istých entít a dekoruje ceny zo snapshotu stanice.
- `sb2_market_state.applyTransaction(state, item, volume, is_sell, cfg, player)` (KI-018) zapisuje
  tlak a `pressure_player`; `sb2_economy_day` z neho robí `market.player_pressure` v denníku.
- Universe host (`sb2_universe_host`) vlastní stav staníc; reporty z klientov/svetov chodia cez
  outbox + dedupe podľa `report_id` (vzor: `sb2_boss_report`, `sb2_bounty_report`).

## 3. Engine (fork) – F13

Aditívna zmena v `MerchantPane::buy()` a `MerchantPane::sell()`:
- do summary pridať `player = { name = <meno hráča>, uuid = <uuid hex> }`,
- `onSell` posielať iba ak `m_sourceEntityId != NullEntityId` (dnes sa posiela aj bez zdroja),
- nič iné sa nemení; vanilla/FU skripty, ktoré `onBuy`/`onSell` nespracúvajú, sa nič nedozvedia.

Bez F13 (vanilla engine) príde summary bez `player`: mod obchod započíta, meno bude "?".

## 4. Mod

### 4.1 Zachytenie (entita obchodníka, server)
`sb2_merchant_glue` zaregistruje `message.setHandler("onBuy"/"onSell")`. Handler:
- zistí stanicu sveta (rovnako ako hook pre ceny),
- pre každý predmet sledovaný ekonomikou (`sb2_economy_tags`) zostaví položku
  `{ item, count, total }` (count = počet kusov z descriptora, pri `onSell` súčet po predmetoch,
  total sa pri predaji rozdelí podľa ceny kusu),
- nesledované predmety ignoruje (FU compatibility first),
- pošle report hostovi.

### 4.2 Report (pevné rozhranie)
```
TradeReport v1 = {
  v = 1,
  report_id = "<world_id>:<entity_id>:<monotonic seq>",
  station_id = "<sanitized world id>",
  kind = "buy" | "sell",          -- z pohľadu hráča
  player = { name, uuid } | nil,  -- z F13
  lines = { { item = "<name>", count = <int ≥ 1>, total = <int ≥ 0> }, ... },  -- max 16 riadkov
  at = <world time>
}
```
Cesta: entita → universe host správou `sb2.universe.tradeReport` (rovnaký mechanizmus ako ostatné
reporty zo sveta, s outboxom a retry). Universe host:
- dedupe podľa `report_id` (ring, prežije reštart),
- limity proti zneužitiu: max kusov na report a na hráča a deň (config), nad limit sa zápis oreže
  a do logu ide warn,
- `kind = buy` → hráč kupuje = dopyt rastie (`is_sell = false`), `sell` → ponuka rastie,
- `applyTransaction(station_state, item, count, is_sell, cfg, player.name)`,
- **hneď** prepočíta cenu dotknutých položiek tej stanice (nie až pri dennom kroku), uloží stav
  a zneplatní snapshot cien, takže ďalšie otvorenie obchodu ukáže novú cenu,
- denník zapisuje ako doteraz pri dennom kroku (`market.player_pressure` s menom).

### 4.3 Viditeľnosť
- Dôvod ceny "Hráčsky tlak" už existuje (`reason.player_pressure`); tooltip a terminál ho ukážu.
- Terminál Trh: pri vybranom riadku v detaile "Hráčsky tlak: +N % (Gamma)".

### 4.4 Admin "Další den"
Tlačidlo v termináli (iba admin, rovnaká kontrola ako Seed demo) → `sb2.universe.advanceDay`
spustí jeden ekonomický deň hneď (rovnaký kód ako pravidelný krok), zapíše log
`[SB2_UNIVERSE] admin advance day N -> N+1`.

## 5. Co-op
Každý klient posiela vlastné obchody; tlak sa sčíta. `pressure_player` = najväčší objem (KI-018).
Dedupe podľa `report_id` zabráni dvojitému započítaniu pri retry.

## 6. Výkon
Handler beží iba pri obchode (nie v update). Prepočet ceny iba dotknutých položiek jednej stanice.

## 7. Test plan
Akceptačný test (sekcia 1) + logy:
- `[SB2_TRADE] report <id> buy 40x cannedfood station <id> player Gamma` (entita),
- `[SB2_UNIVERSE] trade <id> applied: cannedfood pressure +X, price A -> B`,
- obchod s nesledovaným predmetom: žiadny report,
- dvojité doručenie toho istého `report_id`: `duplicate`,
- vanilla engine (bez F13): obchod sa započíta, meno "?".
