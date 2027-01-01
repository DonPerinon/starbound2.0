# Obchodná firma co-op skupiny – Design Document (feature 24 Trading Company, jadro v0.5+, plná verzia v1.0)

Skupinka kamarátov, ktorá hrá v jednej galaxii, si založí **firmu**: má meno a znak, spoločnú pokladnicu, knihu, kde je čierne na bielom, kto čo vložil, vybral a zarobil, neskôr sklady na staniciach a zmluvy, ktoré prijme celá partia. Firma nie je nový ekonomický svet. Je to **účtovná a organizačná vrstva** nad tým, čo mod už robí (obchod hráča, zmluvy, eskorty, reputácia), a jediný nový pohyb hodnoty sú pixely a itemy, ktoré hráči do firmy sami vložia.

Primárny používateľ je autor a jeho skupinka (2–8 hráčov, jeden hostiteľ, `CLAUDE.md` cieľová skupina 0). Firma preto stavia na dôvere: **všetko sa zapisuje, takmer nič sa nezamyká**. Spory rieši kniha, nie oprávnenia.

Súvisiace: `docs/vision.md` (co-op trust-based, bez PvP), `docs/coop-mirror.md` (F4 zrkadlo), `docs/economy-system.md`, `docs/player-trade-loop.md` (TradeReport, agent stanice), `docs/delivery-contracts.md` (claim/outbox/dedupe, v1.0 prijatie so zálohou), `docs/convoy-escort.md` (prijatie zákazky, `escortCollect`), `docs/faction-reputation.md` (5: osobná reputácia + `party_share` 25 %, 6.4 pokuta), `docs/smuggling.md` (zásielky, osobné riziko), `docs/event-log.md` (register typov, vlastné úložisko `sb2_history`), `docs/terminal-ui.md` (záložky terminálu), `docs/station-gossip.md`, `docs/roadmap.md` (03, 24), `docs/engine-fork.md` (nové riadky od F41).

## Out of scope tohto dokumentu

- **PvP a konkurencia firiem.** Žiadne nepriateľské prevzatie, krádež zo skladu, súboje firiem, obchodná vojna medzi hráčmi (`vision.md` Out of scope). Jedna firma na vesmír (otázka 1).
- **Ťažké oprávnenia a anti-cheat.** Žiadne role s desiatkami práv, žiadne overovanie inventára. Trust-based co-op: host overuje tvar, stropy a stav, nie poctivosť klienta.
- **Úroky, pôžičky, akcie, dividendy, dane frakciám.** Firma nie je banka ani burza. Možná nadstavba v2.0+, ak o ňu skupina požiada.
- **Hráčske NPC obchody a pobočky.** To je 03 Player Trade Post; tento doc iba definuje, kam pôjde ich výnos (pokladnica) a odkiaľ berú tovar (sklad v kolónii), sekcia 10.
- **Vlastné obchodné lode a trasy** (nápad autora 2026-12-31, roadmapa riadok 107). Iba rozhranie na v2.0 (sekcia 10.2).
- **Prepis FU.** Žiadne zmeny FU kontajnerov, kheAA logistiky, cien ani receptov. Sklad v kolónii je náš vlastný objekt, ktorý sa pre FU tvári ako obyčajný kontajner.
- Steam Workshop, externé služby, telemetria.

---

## 1. Ciele

| Cieľ | Prečo (pillar) |
|---|---|
| Skupina má spoločné pixely bez „pošli mi to cez zem v ship lockeri“ a bez dôvery v jedného pokladníka | co-op (cieľová skupina 0) |
| Každý pohyb hodnoty je riadok knihy s id, dňom, autorom a zostatkom; nič sa neprepisuje | Transparent depth, No silent failures |
| Výkaz „kto čo zarobil a minul“ zo zdrojov, ktoré mod už má (obchod, zmluvy, eskorty, bounty) | Transparent depth, Emergent storytelling (príbeh skupiny) |
| Firma mení reputáciu len tak, ako ju už definuje 05: `party_share` platí pre členov firmy | FU-native, žiadny paralelný systém |
| Sklady na staniciach dávajú logistike váhu (tovar je tam, kde ste ho nechali), nie teleport | depth loop obchodníka |
| Žiadne straty pixelov ani itemov bez stopy: outbox + dedupe ako zmluvy | Stability standards |
| Žiadny per-frame kód, stav ≤ desiatky KiB | Performance < 1 ms |
| Znaky, rozdeľovacie pravidlá a limity v JSON | Data-driven |

**Nie je cieľom:** chrániť skupinu pred vlastným členom. Ak kamarát vybral pokladnicu, kniha to ukáže a zvyšok je vec skupiny.

---

## 2. Čo už existuje a čo z toho vyplýva

### 2.1 Vanilla a FU

| Čo | Kde | Záver |
|---|---|---|
| Mena `money`, strop hráča `playerMax` 9 999 999 | `currencies.config` | pokladnica môže držať viac, ale výber nesmie hráča dostať nad strop (prebytok by engine zahodil), sekcia 4.5 |
| `player.consumeCurrency("money", n)` z ScriptPane | FU `interface/scripted/spaceStation/spaceStation.lua:600`, `fuvehiclerepairgui.lua:38` | overený vzor platby z UI (vráti `false`, keď hráč nemá dosť). Výplata `player.giveItem({ name = "money", count })` ako zmluvy (`sb2_contract_client.lua:117`) |
| Kontajnery (lockery, FU „Dimensional Storage“ 200 slotov) | `objects/**/storage*`, `voidstoragenew.object` | obsah žije vo svete; zdieľanie v kolónii už funguje fyzicky (kto príde, otvorí) |
| kheAA logistika FU (`kheAA_containerLink`, `kheAA_terminal`) | `fu_unpacked/objects/kheAA/` | sieť kontajnerov **v jednom svete**; náš sklad v kolónii je kontajner, takže ho kheAA vidí bez úprav. Nič nekopírujeme |
| Firma, cech, spoločný účet | – | vanilla ani FU nič také nemajú (grep `company`, `guild`, `treasury` v `fu_unpacked`: iba texty). Feature nič neduplikuje |

### 2.2 Náš mod

| Súčasť | Čo dáva firme |
|---|---|
| Universe host (`sb2_universe_host`, `sb2_host_core`) | jeden Lua stav, sekvenčné spracovanie správ: pokladnica bez pretekov, žiadne zámky |
| Handler správy dostane `conn` (`sb2_universe_host.lua:880`) a host pozná `universe.uuidForClient` (`engineIsAdminUuid`) | autor operácie sa dá zistiť zo spojenia, nie z payloadu (sonda C0.2, inak F41) |
| Outbox + retry + dedupe (`sb2_contract_client`, `sb2_bounty_report`) | vzor pre vklad a výber: zapíš úmysel, pohni hodnotou, potvrď, opakuj |
| `sb2.universe.repTrade` (agent stanice posiela TradeReport hosta, `sb2_station_agent.lua:150`) | zdroj obratu člena bez novej cesty; **iba sledované komodity** (`no_tracked_items` sa neposiela), výkaz to musí povedať |
| `contractDeliver`, `escortCollect` počítajú výplatu na hoste | desiatok firmy a rozdelenie odmeny sa dajú urobiť na hoste bez pohybu pixelov na klientovi (4.4, 9) |
| Reputácia (`sb2_rep_host`, `players[uuid]` so `seen_day`) | register hráčov (uuid, meno), skupina pre `party_share` |
| Event Log (`sb2_event_log`, register typov, vlastné úložisko `sb2_history`) | záznamy o firme pre denník a kroniku; vzor segmentov pre knihu |
| Zrkadlo F4 (`sb2_mirror`) | hlavička firmy u všetkých klientov |
| Terminál `sb2_market` (záložky Trh, Frakce, Konvoje, Deník, Zakázky) | nová záložka Firma |

---

## 3. Model firmy

### 3.1 Jedna firma na vesmír

Vesmír hostiteľa = jedna skupina. Firma je preto **jediná** (`company` v stave, nie mapa firiem). Hráč, ktorý nie je člen, je **hosť**: vidí meno a znak firmy, nevidí knihu (otázka 2), nedostáva `party_share`.

### 3.2 Roly

| Rola | Kto | Môže | Nemôže |
|---|---|---|---|
| **Zakladateľ** | kto firmu založil, potom nástupca (3.4) | všetko, čo člen; premenovať, znak, desiatok, predvolené rozdelenie, limity, vylúčiť člena, oprava v knihe (`adjust`), prenájom skladu, zrušiť firmu | siahnuť na podúčet iného člena (iba `adjust` s povinným dôvodom, viditeľný všetkým) |
| **Člen** | prijal pozvánku | vklad a výber z pokladnice a z vlastného podúčtu, prevod, sklady, prijatie zmluvy za firmu, pozvať hráča, odísť | meniť nastavenia firmy |
| Hosť | ostatní hráči vo vesmíre | vidieť meno, znak, zoznam členov | čokoľvek s pokladnicou |

Žiadne ďalšie roly (pokladník, skladník). Dôvod: v skupinke 2–8 kamarátov je jemné oprávnenie iba trenie; kniha a oznámenia (14) robia to isté bez blokovania.

### 3.3 Životný cyklus

| Akcia | Kto | Pravidlo |
|---|---|---|
| Založenie | ktorýkoľvek hráč, ak firma neexistuje | meno 3–32 znakov (UTF-8, orez cez `truncateUtf8`), znak + farba zo zoznamu (3.6); poplatok `found_fee_px` (default 0) |
| Pozvánka | člen | cieľ musí byť pripojený hráč; pozvánka platí `invite_hours` (2 h hrania), max 4 otvorené |
| Vstup | pozvaný hráč | prijme v termináli; od toho dňa je člen, `joined_day`; minulé riadky knihy vidí, minulé podiely nezdedí |
| Odchod | člen | kedykoľvek; **podúčet ostáva jeho** a môže ho vybrať pred odchodom; nevybraný zostatok sa po odchode drží `leaver_hold_days` (30) a potom prejde do pokladnice riadkom `forfeit` (otázka 5) |
| Vylúčenie | zakladateľ | ako odchod, iba s riadkom `kick` a dôvodom; vylúčený dostane rovnakú lehotu na výber podúčtu (cez terminál ako bývalý člen) |
| Odchod zakladateľa | – | rola prejde na člena s najstarším `joined_day` (pri zhode menšie uuid), riadok `founder_changed` |
| Posledný člen odíde | – | firma je **spiaca** (`dormant`): stav, kniha a sklady ostávajú, pokladnica sa nedá vybrať, nájom skladov sa nestrháva; ktorýkoľvek bývalý člen ju „prebudí“ a stane sa zakladateľom |
| Zrušenie | zakladateľ, iba ak pokladnica, podúčty aj sklady sú prázdne | stav sa archivuje (premenuje kľúč, vzor `eventLogReset`), denník `company.dissolved` |

### 3.4 Identita

Kľúč člena je **uuid hráča** (rovnako ako reputácia, `faction-reputation.md` 5.3). Meno je iba na zobrazenie a aktualizuje sa pri každej operácii. Bez uuid (vanilla engine) firma nefunguje a terminál to povie (`company.error.no_uuid`).

### 3.5 Hlasovanie: nie (rozhodnutie návrhu)

| Za hlasovanie | Proti |
|---|---|
| veľké výbery a záväzky by neboli rozhodnutím jedného | skupinka hrá spolu a hovorí spolu (voice), hlasovanie v UI je obradnosť navyše |
| pocit „spoločnej“ firmy | offline členovia by blokovali (kvórum v hre, kde polovica skupiny hrá v iné dni) |
| | vo v1.0 nie je o čom hlasovať: strana vo vojne neexistuje (FIS nemá hráčsku stranu, postoj vyjadruje osobná reputácia), veľké záväzky (Letters of Marque 14) prídu až neskôr |
| | časový zámok výberu kazí presne situáciu, kvôli ktorej pokladnica existuje („potrebujem 40k na loď, hneď“) |

**Návrh:** vo v1.0 žiadne hlasovanie. Namiesto neho **oznámenie** veľkých operácií (14.1) a voliteľný denný limit výberu z pokladnice na člena (default vypnutý). Hlasovanie sa vráti na stôl, keď bude existovať záväzok celej firmy, ktorý sa nedá vziať späť (14 Letters of Marque, vojnová strana firmy); vtedy ako jednoduchá „dohoda“: návrh zakladateľa, súhlas väčšiny aktívnych členov do 1 ekonomického dňa (otázka 9).

### 3.6 Meno a znak

- Znak = ikona zo zoznamu `mod/configs/sb2_company.config` `emblems` (napr. 16 ikon 16×16 v štýle Starbound: kotva, kométa, ozubené koleso, lebka …) + farba z palety `colors` (8 farieb). Žiadne vlastné obrázky (bez uploadu, bez sieťových volaní). Extension mod pridá ikony JSON patchom.
- Meno sa zobrazuje v termináli, v denníku a v klebetách (23), s F43 aj ako značka pri mene hráča.
- Premenovanie: najviac raz za `rename_cooldown_days` (7), riadok `rename` v knihe, udalosť `company.renamed`.

---

## 4. Pokladnica

### 4.1 Účty

Pokladnica má dva druhy účtov. Oba sú iba čísla v stave hosta.

| Účet | Kľúč | Kto vkladá | Kto vyberá | Na čo |
|---|---|---|---|---|
| **Spoločný fond** | `pool` | ktorýkoľvek člen, desiatok, rozdelenie zmlúv (9), výnos trade postu (03) | ktorýkoľvek člen (trust), oznámenie nad prahom | spoločné nákupy, nájom skladov, zálohy zmlúv, pokuty |
| **Podúčet člena** | `m:<uuid>` | člen sám, prevod od iného člena, rovnaký podiel zo zmluvy (9.3) | iba ten člen | „moje peniaze vo firme“, výplata podielu, peniaze pre offline kamaráta |

Podúčty riešia dve situácie bez sporov: (1) rovnaký podiel zo spoločnej zmluvy sa dá pripísať aj offline členovi, (2) odchádzajúci člen si berie svoje, nie „podiel z fondu“, ktorý by sa musel dohadovať.

### 4.2 Operácie

| Operácia | Zdroj → cieľ | Kde | Pohyb na klientovi |
|---|---|---|---|
| Vklad | peňaženka hráča → `pool` alebo vlastný `m:` | terminál, PDA (01/15) | `consumeCurrency` |
| Výber | `pool` alebo vlastný `m:` → peňaženka | terminál, PDA | `giveItem money` |
| Prevod | `pool` ↔ vlastný `m:`, vlastný `m:` → `m:` iného člena | terminál, PDA | žiadny |
| Desiatok | časť výplaty zmluvy / eskorty / zásielky → `pool` | host pri výplate | žiadny (hráč dostane menšiu výplatu) |
| Nájom skladu | `pool` → preč (pixel sink) | denný krok | žiadny |
| Záloha zmluvy | `pool` → zmluva, späť pri splnení | prijatie zmluvy (9) | žiadny |
| Pokuta z fondu | `pool` → frakcia (reputácia, `faction-reputation.md` 6.4) | terminál, detail frakcie | žiadny (v1.0, otázka 11) |
| Oprava | ľubovoľný účet ± | zakladateľ, povinný dôvod | žiadny |

Pixely sa fyzicky hýbu **iba pri vklade a výbere**. Všetko ostatné sú riadky knihy na hoste, takže nemôžu zlyhať na klientovi.

Kde sa dá vkladať a vyberať: všade, kde je terminál alebo PDA. Pixely sú abstraktné (bankový prevod), logistickú váhu nesú sklady (8), nie peniaze.

### 4.3 Protokol vkladu a výberu

Vzor `delivery-contracts.md` 4.3: outbox v player property **pred** pohybom hodnoty, host dedupuje podľa `op_id`, odpoveď na duplikát je rovnaká ako na prvé spracovanie.

**Vklad**

```
pane (klient)
  1. player.currency("money") >= amount, inak hneď "nedostatok pixelov"
  2. outbox (player property sb2_company_player): { op_id, kind = "deposit", account, amount, state = "consuming" }
  3. player.consumeCurrency("money", amount)
       false -> záznam z outboxu preč, koniec ("nedostatok pixelov")
  4. outbox state = "sending"; sb2.universe.companyDeposit { v, op_id, account, amount }      (retry s backoffom)
universe host
  5. autor = uuid zo spojenia (C0.2); overí člena, účet, strop amount, dedupe op_id
  6. účet += amount; riadok knihy; ring op_id -> výsledok; odpoveď { ok, result = accepted|duplicate, bal }
pane
  7. záznam z outboxu preč
```

**Výber**

```
pane
  1. player.currency("money") + amount <= playerMax (z currencies.config), inak "prekročil by si strop peňaženky" (4.5)
  2. outbox: { op_id, kind = "withdraw", account, amount, state = "requested" }
  3. sb2.universe.companyWithdraw { v, op_id, account, amount }                                (retry)
universe host
  4. overí člena, účet (pool alebo vlastný m:), zostatok, voliteľný denný limit, dedupe op_id
  5. účet -= amount; riadok knihy; ring op_id -> { amount }; nad prahom oznámenie (14.1)
  6. odpoveď { ok, result = accepted|duplicate, amount, bal }  |  { ok = false, reason }
pane
  7. v tom istom update: záznam z outboxu preč, potom player.giveItem({ name = "money", count = amount })
     ok = false -> záznam preč, hláška podľa reason
```

Pravidlá:

- `op_id = "<uuid krátko>_<sb.makeUuid()>"`, ring `op_ring` (512) v stave hosta, prežije reštart.
- Zmena záznamu outboxu a `giveItem` / `consumeCurrency` v tom istom update znamená, že sa do súboru hráča uložia spolu (property aj peňaženka sú v tom istom player save). Zostávajúce okno je pád klienta **medzi** krokom 2 a najbližším uložením hráča (sekcia 4.6).
- Odmietnutie hostom nikdy nič nevezme: vklad už zaplatený a odmietnutý (napr. firma medzitým zrušená) sa vráti ako výber (`refund`, rovnaký `op_id` + `:r`).
- Vesmír (outbox schema 2): záznam nesie `u` (id vesmíru z `companyStatus`) a `n` (`ledger.next_n`). Host iného vesmíru odpovie nekonečným `wrong_universe`; konečné odmietnutie klient vykoná iba od hosta s rovnakým `u`. Staré záznamy bez `u` dostanú konečné odmietnutie iba od hosta, ktorý `op_id` pozná (`known`), nikdy pri `no_company`.
- Po orezaní ringu host hľadá `op_id` v knihe (`ref`); keď relevantné riadky už sú v uzávierke, vklad / výber dostane `stale` (nič sa nezaúčtuje, opraví zakladateľ cez `adjust`).
- Outbox strop 8 záznamov na vesmír; necitateľná property = error v logu, property sa neprepíše, operácie s pixelmi sa pre session vypnú (vzor `sb2_contract_client`).

### 4.4 Desiatok (automatický podiel firmy)

- Nastavenie zakladateľa `tithe_pct` (0–50 %, default 0) a zoznam zdrojov `tithe_sources` (`contract`, `escort`, `smuggling_shipment`; default všetky).
- Uplatní sa **na hoste** pri výpočte výplaty: `firm = floor(payout × tithe_pct)`, hráč dostane `payout − firm` cez existujúcu cestu (`contractDeliver`, `escortCollect`), `pool += firm` s riadkom `tithe` a `ref` na zmluvu.
- Odpoveď hosta dostane aditívne pole `company_part`; karta zmluvy ukáže „56 px/ks, z toho 10 % firme“. Predaj obchodníkovi (vanilla platba, nie výplata hosta) desiatok **nemá**: mod tam do platby nesiaha (FU compatibility, `player-trade-loop.md`).
- Hosť (nečlen) desiatok nikdy neplatí.

### 4.5 Stropy a čísla

| Strop | Default | Prečo |
|---|---|---|
| `amount` jednej operácie | 1 … 9 999 999 | rovnaký ako `playerMax`; väčší výber aj tak neprejde |
| Výber nad `playerMax − currency` | odmietnutý na klientovi aj hostom (`wallet_cap`) | engine by prebytok zahodil (strata bez stopy) |
| Zostatok účtu | ≤ 10^12 | celé čísla presné v Lua 5.1 double; nad stropom vklad `balance_cap` |
| Denný limit výberu z `pool` na člena | vypnutý (`0`) | voliteľná poistka pre skupiny, ktoré chcú |
| Prah oznámenia | `notice_px` 20 000 alebo ≥ 25 % fondu | 14.1 |

### 4.6 Okno pádu (poctivo)

Ak klient spadne po `consumeCurrency`, ale skôr než engine uloží súbor hráča, po reštarte má hráč pixely späť a outbox môže byť buď prázdny (vklad sa nestal, v poriadku), alebo `consuming` (nevedno, či odišli). Záznam v stave `consuming` sa po reštarte pošle s príznakom `uncertain = true`; host ho prijme a riadok knihy dostane značku **„obnovené po páde“** (viditeľnú všetkým). V trust-based skupine je to správne riešenie: nič sa nestratí potichu a prípadný duplikát je vidno. F42 (vynútené uloženie hráča) okno zatvorí úplne; pri pixeloch je voliteľné, pri skladoch (8) odporúčané.

Kedy engine ukladá hráča (periodicky, pri warpe, pri odchode), overí sonda C0.4.

---

## 5. Účtovná kniha

### 5.1 Pravidlá

- **Append-only.** Riadok sa nikdy nemení ani nemaže okrem kompakcie (5.4), ktorá zachová súčty.
- Každý riadok mení **jeden** účet a nesie zostatok po zmene (`bal`). Prevod = dva riadky s rovnakým `ref`.
- Chyba sa opravuje novým riadkom `adjust` s dôvodom, nie úpravou starého (účtovnícky storno).
- Invariant pri načítaní: pre každý účet `balances[acct] == bal` posledného riadku toho účtu (alebo uzávierky, 5.4). Nezhoda = **fail-closed**: firma sa vypne (pokladnica iba na čítanie), error v logu s účtom a rozdielom, nič sa neprepíše (P1). Oprava je admin príkaz `/sb2 company verify --rebuild` so zálohou.

### 5.2 Typy riadkov

| `t` | Účet | Znamienko | `ref` |
|---|---|---|---|
| `deposit` | pool / m: | + | `op_id` |
| `withdraw` | pool / m: | − | `op_id` |
| `transfer_out` / `transfer_in` | pool / m: | − / + | `op_id` |
| `tithe` | pool | + | `contract:<id>` / `escort:<id>` / `shipment:<id>` |
| `contract_pool` | pool | + | `contract:<id>` (rozdelenie `pool`, 9.3) |
| `contract_share` | m: | + | `contract:<id>` (rozdelenie `equal`) |
| `deposit_hold` / `deposit_return` / `deposit_forfeit` | pool | − / + / 0 (iba záznam) | `contract:<id>` |
| `rent` | pool | − | `depot:<id>` |
| `fine` | pool | − | `fine:<frakcia>:<op_id>` |
| `post_revenue` | pool | + | `post:<id>` (03, v1.0) |
| `forfeit` | m: → pool | − / + | odchod člena po lehote |
| `refund` | pool / m: | − | `op_id` odmietnutého vkladu |
| `adjust` | ľubovoľný | ± | `op_id`, povinný `why` (≤ 64 znakov) |
| `close` | – | – | uzávierka (5.4) |

Udalosti bez pixelov (vstup, odchod, premenovanie, pohyb vo sklade) nie sú v knihe, ale v **zázname firmy** `journal` (5.5).

### 5.3 Riadok

```json
{ "n": 412, "d": 151, "t": "withdraw", "a": "9f3c…", "acct": "pool", "px": -5000, "bal": 48210, "ref": "9f3c_7b1e…", "f": ["uncertain"] }
```

| Pole | Význam |
|---|---|
| `n` | poradové číslo knihy, monotónne, nikdy sa neopakuje |
| `d` | ekonomický deň |
| `t` | typ (5.2) |
| `a` | uuid autora (pri desiatku hráč, ktorému sa výplata krátila; pri nájme `system`) |
| `acct` | `pool` alebo `m:<uuid>` |
| `px` | zmena, celé číslo |
| `bal` | zostatok účtu po zmene |
| `ref` | väzba (op_id, zmluva, sklad) |
| `f` | voliteľné značky: `uncertain` (4.6), `large` (14.1) |
| `why` | iba pri `adjust`, `kick` |

~110 B na riadok.

### 5.4 Úložisko a kompakcia

- Segmenty po `ledger_segment` (100) riadkov, hot ring `ledger_hot_segments` (20) = 2000 riadkov. Pri skupine 4 hráčov a ~20 operáciách za večer to je 100 večerov.
- Pri mazaní najstaršieho segmentu vznikne **uzávierka** (`close`): pre každý účet a typ súčet `px` a počet za rozsah `from_n..to_n` a zostatok na konci. Uzávierky sa držia v `closings` (strop 240, potom sa zlučujú po dvoch, súčty ostávajú).
- Súčty sú teda vždy dohľadateľné až od založenia firmy; jednotlivé riadky iba za posledných 2000. Spory „kto vybral 40k v deň 30“ sú rozhodnuteľné, kým je riadok v hot ringu; potom už iba „Beta vybral v dňoch 1–60 spolu 120 000 px“.
- Kľúče: `sb2/universe/sb2_company_ledger` (manifest: `next_n`, segmenty s odtlačkom `sum`, `closings`), `sb2/universe/sb2_company_ledger__seg_<k>`. Vzor a odtlačky ako `event-log.md` 3.1.
- Kde: kniha je história, preto ide do **vlastného úložiska `sb2_history`** spolu s denníkom (`event-log.md` 5.0), ak je dostupné; inak do hlavného mod storage so stropom `ledger_max_bytes_shared` (128 KiB, hot ring sa zmenší na 10 segmentov). S F34 (väčší limit mod storage) sa stropy iba zväčšia v configu.

### 5.5 Záznam firmy (`journal`)

Malý ring (100) neúčtovných udalostí: `founded`, `invited`, `joined`, `left`, `kicked`, `founder_changed`, `renamed`, `settings`, `depot_put`, `depot_take`, `depot_opened`, `depot_frozen`, `contract_accepted`. Tvar ako riadok knihy bez `px/bal`, s `p` (parametre ≤ 6). Je v stave firmy (nie v segmentoch). Dôležité kusy idú aj do Event Logu (12).

### 5.6 Zápis knihy a rozpočet rezu (implementácia, 2027-01)

Stav firmy (`sb2_company_state`: zostatky, otvorený segment knihy, ringy `ops` / `host_refs` / `tithes`, `journal`, metadáta segmentov a uzávierky) je **jeden kľúč**. Peniaze a idempotentný kľúč (`kind|ref` v `host_refs`) sa preto zapíšu vždy spolu, alebo vôbec. Rozloženie úložiska sa nemení (schema ostáva 1).

- **Lacná záloha.** `credit` / `debit` / `tithe` (`sb2_company.hostPost`, `.tithe`) iba pridávajú: zostatok, riadok do `ledger.open`, záznam do ringu, `alert`, orezanie `journal`. Pred zmenou sa preto robí plytká kópia týchto tabuliek (nie `deepCopy` celého stavu); pri chybe zápisu alebo chybe uprostred zmeny sa obsah vráti na mieste (iné moduly držia odkazy na tabuľky stavu). Keď zápis môže zapečatiť segment alebo zložiť uzávierku (menia `sealed` / `closings` na mieste), ostáva plná kópia.
- **Jeden zápis za deň.** `sb2_economy_day` obalí krok mocnosti po FIS (`ctx.power.afterFaction`: správa a clo P1, údržba a záchrana flotily P2) do `company_host:batch`: riadky sa zaúčtujú iba v pamäti (výsledky `ok` / `duplicate` / `ref_conflict` / `insufficient` sú rovnaké ako pri okamžitom zápise). Hneď potom, v **samostatnej jednotke rezu** (`sb2_budget.cut` + `sb2_budget.pcall`, hlavné vlákno), `company_host:commit()` zapíše stav jedným zápisom bez flushu (flush spraví universe host po uložení dňa).
- **Poradie zápisov (bariéra).** Stav, ktorý riadky dňa považuje za zaúčtované, sa smie uložiť až po nich: `commit` volá `power:save()` (aj za flotilu), `_persist` universe hostu a `uninit` pred uložením subsystémov. Každá iná zmena firmy (správa hráča, `tithe`, denný `tick`) zapíše celý stav v pamäti, teda aj odložené riadky. Mimo `batch` (správy, tick útoku, zmluvy) sa zapisuje okamžite ako predtým.
- **Okno pádu.** Pád medzi zaúčtovaním v pamäti a `commit` stratí riadky dňa **spolu** s ich `ref` (kniha a zostatky sedia, nič sa nezdvojí). Deň jadra sa ukladá až po hookoch (počas rozrobeného dňa host neukladá) a stav mocnosti / flotily až po `commit` (bariéra), takže po reštarte sa deň prepočíta a riadky sa zaúčtujú znova – `ref` ešte nie je zapísaný, nič sa nestratí ani nezdvojí. Pád po `commit` a pred uložením stavu mocnosti je známe okno KI-063 (peniaze ostanú zaúčtované, opakovanie je idempotentné podľa `ref`), rovnako ako pri okamžitom zápise. Zlyhaný `commit` (napr. plné úložisko) nechá riadky v pamäti, zaloguje P1 a skúsi sa pri ďalšom zápise firmy; `power:save` potom beží ďalej (zlyhá spravidla tiež, úložisko je spoločné).
- **Segmenty.** `commit` zapečatí naraz všetky riadky otvoreného segmentu, segment preto môže mať o riadky jedného dňa viac ako `segment`. Zloženie najstaršieho segmentu do uzávierky (`fold`) prebehne až v nasledujúcom zápise po zapečatení, aby jeden zápis odtláčal najviac jeden segment; poškodený segment sa skúsi znova až po ďalšom zapečatení (ako predtým).

---

## 6. Výkaz členov („kto čo zarobil a minul“)

Výkaz je **informatívny** a pokladnicu nemení. Skladá sa z ciest, ktoré už existujú, na hoste pri ich spracovaní:

| Zdroj | Kde ho host vidí | Čo sa pripočíta členovi | Poznámka |
|---|---|---|---|
| TradeReport (obchod u obchodníka) | `sb2.universe.repTrade` (`player.uuid`, `lines[].total`, `kind`) | `buy_px`, `sell_px`, `units` | iba **sledované komodity** + strategické `rep_lines`; nákup FU zbrane, ktorú mod nesleduje, sa nezapočíta. UI to píše pod tabuľkou |
| Zmluvy | `contractDeliver` | `contract_px`, `contract_units` | po desiatku (hráčova časť) |
| Eskorta | `escortCollect` | `escort_px`, `escorts` | |
| Zásielky pašovania | výplata zásielky (`smuggling.md`) | `shipment_px` | vidia ho všetci členovia (trust-based, rovnako ako riziko v `smuggling.md` 12) |
| Bounty a bossovia | `bountyReport`, `bossDeath` (`players`) | `bounties`, `bosses` (počty) | výplatu dáva vanilla quest, mod ju nevidí |
| Pokuty | `repFinePay` | `fines_px` | |
| Pokladnica | kniha | `deposited`, `withdrawn` | |

Uloženie: `stats[uuid] = { life = {…}, days = ring 14 × { d, buy, sell, ct, es, sh, bo } }` (≈ 0,9 KB na člena). Hosť má výkaz tiež (keď sa stane členom, vidí históriu od `joined_day`; staršie dni nezapočítava, otázka 6).

UI ukazuje „obrat“ a „čistý tok do peňaženky“ (`sell + contract + escort + shipment − buy − fines`), **nie zisk**: mod nevie, za koľko hráč tovar získal mimo trhu (ťažba, výroba). Nápis pod tabuľkou: „Iba sledované komodity a výplaty modu, nie ťažba ani crafting“.

---

## 7. Reputácia firmy vs. osobná

Firma **nezavádza druhé reputačné číslo**. `faction-reputation.md` 5 už má osobnú reputáciu, `party_share` 25 % a „reputáciu skupiny“ = priemer aktívnych hráčov. Firma iba spresní, **kto je skupina**:

| Situácia | Bez firmy (dnes) | S firmou |
|---|---|---|
| Kto dostane `party_share` | všetci aktívni hráči vesmíru (`seen_day` v okne 7 dní) | iba **aktívni členovia** firmy; hosť nič nedostane a nič neodovzdá |
| Reputácia skupiny (nájazdy 08, spojenci) | priemer aktívnych hráčov | priemer aktívnych členov = **reputácia firmy** (zobrazená v záložke Firma) |
| Ceny, odmietnutie, zmluvy | osobné | osobné (bez zmeny) |
| Hráč vstúpi | – | nezdedí minulé podiely (rovnako ako `5.2`) |

Zmena v rep docu je jedna veta v 5.2 („aktívny hráč skupiny = aktívny člen firmy, ak firma existuje“) a jedna funkcia `groupMembers()` v `sb2_rep_host`, ktorú dodá firma. Bez firmy sa správanie nemení (SP aj co-op bez firmy). Otázka 7.

Denník a klebety (23) môžu firmu menovať („Firma Hviezdny prach zásobila Fenrir Hub“), keď ku zmluve prispeli aspoň dvaja členovia; reputácia sa tým nemení.

---

## 8. Sklady

### 8.1 Voľba modelu

| Možnosť | Za | Proti |
|---|---|---|
| A. Iba vanilla/FU kontajnery v kolónii | nulové riziko duplikácie, kheAA funguje, nič nové | firma o nich nič nevie, žiadny prehľad v termináli, nie sú „na stanici“ |
| B. **Sklad na stanici: virtuálny, obsah v universe storage** | logistika: tovar čaká na stanici, kde ho kúpili alebo kde ho budú odovzdávať; prístupný aj keď hostiteľova loď je inde; offline člen nechá tovar kamarátovi | pohyb itemov musí ísť cez outbox (ako pixely); stropy veľkosti; parametre itemov |
| C. Globálny „sklad všade“ | pohodlné | teleport tovaru = arbitráž bez cesty, ruší zmysel staníc a konvojov; odmietnuté |
| D. Kontajner-objekt, ktorého obsah žije v universe storage | jeden sklad viditeľný z viacerých svetov | v podstate C cez objekt, k tomu synchronizácia kontajnera sveta s universe stavom = dvojitý zdroj pravdy a duplikácie; odmietnuté |

**Návrh: B + A s prehľadom.**

1. **Sklad na stanici** (`depot`, virtuálny): prenajatý na konkrétnej ekonomickej stanici, otvoriť sa dá **iba na tej stanici** (terminál, s F15 tlačidlo u obchodníka). Obsah je v stave hosta.
2. **Sklad v kolónii** (`sb2_company_depot` objekt): obyčajný kontajner (32 slotov, `objectType container`) s malým skriptom, ktorý pri zmene obsahu (`containerCallback`) pošle hosta **súhrn** (top 16 itemov, počty). Obsah žije vo svete ako u každého kontajnera, firma ho nevlastní, iba ukazuje. Žiadna duplikácia, kheAA ho vidí, 03 Trade Post z neho neskôr predáva.

### 8.2 Sklad na stanici: pravidlá

| Pravidlo | Default | Poznámka |
|---|---|---|
| Počet skladov firmy | `max_depots` 3 | jeden na stanicu |
| Kapacita | `slots` 40 položiek, každá ≤ 9 999 kusov | položka = item + parametre (8.4) |
| Bajtový strop skladu | `depot_max_bytes` 24 KiB | `estimateJsonSize` pri každom vklade; nad stropom `depot_full_bytes` |
| Nájom | `rent_px_per_day` 50 × tier stanice (FU tier podľa sveta, 1–6) z `pool` | pixel sink; počíta denný krok |
| Nezaplatený nájom | sklad **zmrazený**: vklad nejde, výber ide | nikdy sa nič neskonfiškuje ani nezmaže |
| Zrušenie prenájmu | iba prázdny sklad | |
| Stanica zmizla (reset sveta, strop staníc) | sklad `orphaned`: výber ide z ktoréhokoľvek terminálu za poplatok `orphan_fee_pct` 10 % hodnoty | jediná výnimka z „iba na stanici“, aby tovar neprepadol |

### 8.3 Protokol

**Vloženie** (tovar z inventára do skladu): ako vklad pixelov a ako odovzdanie zmluvy.

```
pane: outbox { op_id, kind = "depot_put", depot, item = descriptor, count, state = "consuming" }
      player.consumeItem(descriptor s count, consumePartial = false, exactMatch = true)
        false -> záznam preč
      state = "sending"; sb2.universe.depotPut { v, op_id, depot, station_id, item, count }
host: autor zo spojenia, člen, sklad patrí stanici, nie je zmrazený, kapacita, dedupe op_id
      položka += count; journal depot_put; odpoveď { ok, result, slot_count }
      plný sklad pri už skonzumovanom tovare -> prijme aj tak (overfill, warn) — tovar sa nestratí
pane: záznam preč
```

**Výber** (zo skladu do inventára): host najprv odpíše, klient potom dá item.

```
pane: kontrola voľného miesta v inventári (odhad; giveItem pri plnom inventári pustí item na zem, nestratí ho)
      outbox { op_id, kind = "depot_take", depot, item, count, state = "requested" }
      sb2.universe.depotTake { v, op_id, depot, station_id, item_key, count }
host: overí, odpíše, ring op_id -> { descriptor, count }; odpoveď
pane: v tom istom update záznam preč a player.giveItem(descriptor s count)
```

Okno pádu je rovnaké ako pri pixeloch (4.6). Pri itemoch je cennejšie (unikátna zbraň), preto sa pre sklady odporúča F42 a bez neho riadok `journal` so značkou `uncertain`.

### 8.4 Itemy s parametrami

- Ukladá sa celý descriptor `{ name, count, parameters }`, ako ho vráti engine. Kľúč položky = `name` + odtlačok parametrov (`sb2_storage` fingerprint), rovnaké sa sčítajú.
- `parameters` ≤ `max_param_bytes` 2 KiB (FU zbrane s augmentmi, pomenované itemy sa zmestia; väčšie odmietne `item_too_complex` ešte **pred** konzumáciou).
- Item, ktorý `root.itemConfig` po update nepozná (FU ho odstránilo, mod chýba): ostáva v sklade so značkou „neznámy item“, výber sa odmietne (`unknown_item`), nič sa nemaže. Po návrate modu funguje.
- Mena (`money`, `essence`) a questové itemy (`questitem` kategória) do skladu nejdú (`not_storable`): mena má pokladnicu, questové by rozbili quest.

### 8.5 Duplikačné exploity (prehľad)

| Pokus | Ochrana |
|---|---|
| Dvaja členovia vyberú tú istú položku naraz | jeden Lua stav hosta; druhý dostane zvyšok alebo `nothing_left` |
| Opakovanie správy (retry, sieť) | dedupe `op_id`, ring prežije reštart |
| Pád klienta medzi konzumáciou a uložením | značka `uncertain` v zázname, F42 |
| Upravený klient pošle `depotPut` bez konzumácie | trust-based (`vision.md`); host overuje tvar a stropy, nie inventár |
| Sklad v kolónii | obsah je vo svete, firma iba číta súhrn; nič sa nekopíruje |
| Duplikácia chybou enginu | mimo rozsahu |

---

## 9. Spoločné zmluvy

### 9.1 Čo platí dnes a čo pridá firma

Dnes sú dodávkové zmluvy otvorená ponuka bez prijatia (`delivery-contracts.md` 6), eskorta sa prijíma jedným hráčom (`convoy-escort.md`, `accepted_by`). V1.0 zmlúv plánuje **prijatie s rezerváciou a zálohou** (`delivery-contracts.md` 13). Firma na to nadviaže:

| Prvok | Bez firmy | S firmou |
|---|---|---|
| Prijatie | hráč (v1.0) | hráč **alebo firma** (`accepted_by = { company = true, by = uuid }`) |
| Záloha | z peňaženky hráča | z `pool` (`deposit_hold`), pri splnení späť (`deposit_return`), pri prepadnutí sink (`deposit_forfeit`) |
| Kto smie dodávať do rezervácie | ten hráč | ktorýkoľvek člen |
| Výplata | tranža hráčovi | podľa **pravidla rozdelenia** (9.2) |
| Reputácia | podľa `contrib_uuid` | bez zmeny: každý člen dostane reputáciu za svoje kusy, `party_share` medzi členmi (7) |
| Eskorta | `accepted_by` hráč, účastníci plnú sumu | `accepted_by` firma; výplata účastníkov podľa pravidla |

### 9.2 Pravidlá rozdelenia

| Pravidlo | Výplata pri tranži | Pri uzavretí | Kedy dáva zmysel |
|---|---|---|---|
| `own` (default) | celá tranža hráčovi (mínus desiatok) | – | každý vezie svoje |
| `pool` | hráčovi 0, všetko do `pool` (`contract_pool`) | – | skupina šetrí na spoločnú vec |
| `equal` | hráčovi 0, suma do úschovy zmluvy (`company_escrow`) | úschova / počet členov s príspevkom ≥ `min_share_units` → podúčty (`contract_share`), zvyšok po delení do `pool` | jeden vezie, druhý bráni konvoj, podiel rovnaký |

Pravidlo sa volí pri prijatí (default z nastavení firmy) a je zmrazené v zmluve; karta ho ukazuje („rozdelenie: rovným dielom medzi prispievateľov“). Pri `pool` a `equal` hráč pri odovzdaní vidí „výplata 0 px, 4 480 px do firmy“, aby nebol prekvapený.

### 9.3 Prečo podúčty a nie priama výplata pri `equal`

Host nevie pixely poslať offline hráčovi ani hráčovi na inom svete bez jeho klienta. Pripísanie na podúčet je riadok knihy; člen si ho vyberie, kedy chce (4.3). Žiadne „čakajúce výplaty“, ktoré by sa mohli stratiť.

---

## 10. Väzby na budúce features

### 10.1 03 Player Trade Post (v1.0)

- Trade post patrí firme (ak existuje), inak hráčovi.
- Tovar: zo skladu v kolónii (8.1 bod 2), ktorý je fyzickým kontajnerom pri poste.
- Výnos z predaja NPC: `post_revenue` do `pool` (denný súčet jedným riadkom na post, nie riadok na predaj).
- Detaily patria do návrhu 03.

### 10.2 Vlastné lode a trasy (v2.0, nápad autora)

Rozhranie: trasa je „konvoj firmy“ v `sb2_trade_flow` s `owner = company`, náklad zo skladu stanice A do skladu stanice B, riziko prepadu ako NPC konvoj (`convoy-escort.md` fáza A), poplatok z `pool`. Sklady na staniciach (8.2) sú presne uzly, ktoré to potrebuje. Návrh až v2.0.

### 10.3 Ostatné

| Feature | Väzba |
|---|---|
| 05 Reputácia | 7; pokuta z fondu (otázka 11) |
| 14 Letters of Marque | záväzok firmy → dôvod na dohodu/hlasovanie (3.5) |
| 10 Insurance & Salvage | poistné z `pool` (riadok `insurance`) |
| 23 Klebety a kronika | meno firmy v udalostiach |
| 32 Pašovanie | zásielky s desiatkom; riziko ostáva osobné (`smuggling.md` 12) |

---

## 11. UI: záložka „Firma“ v termináli

Šiesta záložka terminálu `sb2_market` (`tabs.company`: en Company, sk Firma, cs Firma). Šírku riadku záložiek treba overiť cez `sb2.textMetrics` (pane 488 px, 6 záložiek ≈ 72 px na záložku). Rovnaký pane otvorí PDA (01/15) bez sekcie Sklady.

| Pod-pohľad | Obsah | Akcie |
|---|---|---|
| **Prehľad** | znak + meno, reputácia firmy (priemer členov u 3 najdôležitejších frakcií), fond, môj podúčet, desiatok, predvolené rozdelenie; členovia: meno, rola, online / naposledy (deň), podúčet, 14-dňový obrat | Vložiť, Vybrať, Previesť; zakladateľ: Nastavenia, Pozvať, Vylúčiť |
| **Kniha** | riadky (najnovšie hore): deň, kto, typ, suma, zostatok, väzba (klik na zmluvu otvorí Zakázky), značky `uncertain`/`large`; filter člen / typ / účet; stránkovanie po 20 | – |
| **Výkaz** | tabuľka členov × (nákup, predaj, zmluvy, eskorty, zásielky, bounty, vklady, výbery) za 14 dní a celkom; poznámka o sledovaných komoditách (6) | prepínač 14 dní / celkom |
| **Sklady** | zoznam skladov (stanica, zaplnenie slotov a bajtov, nájom, stav), súhrn skladov v kolóniách (zo súhrnu objektu, s dňom poslednej aktualizácie) | na stanici skladu: Vložiť z inventára, Vybrať; Prenajať tu (zakladateľ) |
| **Zmluvy** | zmluvy prijaté firmou: rezervácia, termín, pravidlo, kto koľko doviezol, úschova | Prijať za firmu (z karty v Zakázkach) |

Bez firmy záložka ukáže „Firma neexistuje“ a tlačidlo Založiť (alebo pozvánky, ak nejaké hráč má). Hosť vidí iba hlavičku a členov.

Čitateľnosť (Transparent depth): každý riadok knihy sa dá vysvetliť jednou vetou z i18n kľúča `ledger.type.<t>` s parametrami („Beta vybral 5 000 px z fondu“, „Desiatok 10 % zo zmluvy Fenrir Hub (Gamma)“).

Admin (test): tlačidlo „+10 000 px do fondu (test)“ iba pre admina, riadok `adjust` s `why = "admin test"`.

---

## 12. Denník udalostí

Nové typy v `sb2_event_types.config` (blok `// company`), všetky so subjektom `pl:<meno>` a nový subjekt `co` (filter „Firma“ v Deníku):

| `t` | `s` | `p` | Kedy |
|---|---|---|---|
| `company.founded` | 2 | `company`, `player` | založenie |
| `company.member_joined` / `company.member_left` | 1 | `company`, `player`, `kicked?` | vstup, odchod, vylúčenie |
| `company.renamed` | 1 | `old`, `new` | |
| `company.withdraw_large` | 2 | `player`, `px`, `pct` | výber nad prahom (14.1) |
| `company.adjust` | 2 | `player`, `px`, `why` (`text`) | každá oprava |
| `company.depot_opened` / `company.depot_frozen` | 1 / 2 | `station`, `rent` | prenájom, nezaplatený nájom |
| `company.contract_accepted` | 1 | `station`, `item`, `rule` | prijatie za firmu |
| `company.contract_split` | 1 | `station`, `px`, `members` | uzavretie zmluvy s `pool`/`equal` |

- Bežné vklady, výbery pod prahom a desiatky **nejdú** do denníka (sú v knihe). Strop firemných udalostí `max_company_events_per_day` 8, nad ním sa zahodia (s=1) a počet sa pripíše do `system.events_truncated`.
- `contract.completed` dostane aditívny parameter `company` (meno), keď ku zmluve prispeli aspoň 2 členovia.

---

## 13. Co-op, zrkadlo, offline

| Situácia | Správanie |
|---|---|
| Zdroj pravdy | universe host (server hostiteľa); klient nemá vlastnú kópiu pokladnice |
| Offline člen | nič nepotrebuje: podúčet a výkaz sa mu píšu na hoste; pri ďalšom prihlásení vidí knihu a zostatok |
| Hostiteľ offline | firma neexistuje pre nikoho (vesmír nebeží); outboxy klientov čakajú |
| Dvaja vyberajú z fondu naraz | sekvenčné spracovanie; druhý dostane `insufficient` s aktuálnym zostatkom |
| Eventual consistency | zrkadlo `co` s throttlom 10 s; pred výberom pane vždy pýta hosta (zostatok v odpovedi je autoritatívny) |
| S-B (vanilla player host) | firma je iba na universe hoste (ako zmluvy); záložka ukáže „Firma nie je dostupná“ |
| Hráč v inom jazyku | texty z kľúčov na klientovi; meno firmy je dáta (nepreložiteľné, zámerne) |

**Zrkadlo** kľúč `co` (≤ 3 KB): `{ nm, em, cl, st (active|dormant), f (uuid zakladateľa), m = [{ u, n, r, j, ls, sub }], pool, tp (desiatok), sp (pravidlo), last = posledných 8 riadkov knihy v skrátenom tvare, wh = [{ id, st, used, cap, fz }] }`. Celá kniha, výkaz a obsah skladu idú request cestou (`companyLedger`, `companyStats`, `depotList`), lebo sa čítajú iba pri otvorení pod-pohľadu.

---

## 14. Proti zneužitiu v dôveryhodnej skupine

Princíp: **logy a oznámenia, nie zámky.**

### 14.1 Oznámenia

- Výber z fondu nad `notice_px` (20 000) alebo ≥ 25 % fondu: riadok so značkou `large`, udalosť `company.withdraw_large`, a online členom príde krátka správa cez zrkadlo (`co.alert` s `seq`, terminál a PDA ukážu pásik „Beta vybral 40 000 px z fondu (32 %)“ pri najbližšom otvorení; s F28 aj bublina/chat).
- Každý `adjust` a `kick` je udalosť s dôvodom.

### 14.2 Tabuľka

| Obava | Riešenie |
|---|---|
| Člen vyberie celý fond | povolené; je to vidno (14.1); voliteľný denný limit na člena |
| Zakladateľ „opraví“ podúčet iného | iba `adjust` s dôvodom, udalosť s=2 viditeľná všetkým; žiadne tiché zmeny |
| Člen vylúči ostatných a zoberie firmu | vylúčiť smie iba zakladateľ; vylúčený si podúčet vyberie v lehote 30 dní |
| Podvrhnutie autora (klient pošle cudzie uuid) | autor sa berie zo spojenia (`conn` → `uuidForClient`), payload uuid sa ignoruje; bez toho (sonda zlyhá) trust-based + F41 |
| Spam operácií | strop `ops_per_minute` 30 na hráča na hoste, nad ním `rate_limited` |
| Hosť zasahuje | všetky zápisové správy overujú členstvo |
| Duplikácia cez pád | značka `uncertain`, F42 (4.6, 8.5) |

PvP ochrany (krádež, sabotáž) sa nenavrhujú (`vision.md`).

---

## 15. Dátové štruktúry

Všetko so `schema_version`, migrácie cez `sb2_migrations` so zálohou.

### 15.1 Config `mod/configs/sb2_company.config` (schema 1)

```json
{
  "schema_version": 1,
  "enabled": true,
  "company": { "name_min": 3, "name_max": 32, "found_fee_px": 0, "rename_cooldown_days": 7,
               "invite_hours": 2, "max_open_invites": 4, "max_members": 16, "leaver_hold_days": 30,
               "founder_absent_days": 30, "state_max_bytes": 49152 },
  "treasury": { "op_max_px": 9999999, "balance_cap": 1000000000000, "notice_px": 20000, "notice_pct": 0.25,
                "pool_daily_limit_per_member": 0, "tithe_max_pct": 0.5, "ops_per_minute": 30,
                "retry_seconds": [5, 15, 60, 300], "outbox_max": 8, "op_ring": 512 },
  "ledger": { "segment": 100, "hot_segments": 20, "closings_max": 240, "shared_max_bytes": 131072 },
  "stats": { "days": 14 },
  "depots": { "enabled": false, "max_depots": 3, "slots": 40, "max_count": 9999, "max_param_bytes": 2048,
              "depot_max_bytes": 24576, "rent_px_per_day_per_tier": 50, "orphan_fee_pct": 0.10,
              "not_storable_categories": ["currency", "questitem"] },
  "split_rules": ["own", "pool", "equal"],
  "min_share_units": 1,
  "emblems": [ { "id": "anchor", "icon": "/interface/sb2_company/emblems/anchor.png" } ],
  "colors": [ "#d9a43b", "#4fa0d9" ],
  "max_company_events_per_day": 8
}
```

Validácia pri init: chyba pomenuje pole, firma sa nespustí, zvyšok modu beží.

### 15.2 Universe stav `sb2_company_state` (schema 1)

```json
{
  "schema_version": 1,
  "company": {
    "id": "co_1", "name": "Hviezdny prach", "emblem": "anchor", "color": "#d9a43b",
    "status": "active", "founded_day": 140, "founder": "9f3c…", "renamed_day": 140,
    "settings": { "tithe_pct": 0.10, "tithe_sources": ["contract", "escort", "smuggling_shipment"],
                  "split_default": "own", "pool_daily_limit_per_member": 0 },
    "members": { "9f3c…": { "name": "Gamma", "role": "founder", "joined_day": 140, "last_seen_day": 151 } },
    "former": { "a1b2…": { "name": "Delta", "left_day": 149, "hold_until_day": 179, "kicked": false } },
    "invites": { "inv_3": { "to": "c4d5…", "by": "9f3c…", "expires_clock": 302100.0 } }
  },
  "balances": { "pool": 48210, "m:9f3c…": 1200, "m:a1b2…": 300 },
  "ledger_tip": { "n": 412, "by_acct_n": { "pool": 412, "m:9f3c…": 398 } },
  "daily_out": { "day": 151, "by_member": { "9f3c…": 5000 } },
  "op_ring": [ ["9f3c_7b1e…", { "r": "accepted", "px": 5000 }] ],
  "journal": [ { "n": 37, "d": 149, "t": "left", "a": "a1b2…", "p": {} } ],
  "stats": { "9f3c…": { "life": { "buy": 81200, "sell": 120400, "ct": 33100, "es": 4200, "sh": 0, "bo": 3, "dep": 20000, "wd": 5000 },
                        "days": [ { "d": 151, "buy": 2100, "sell": 4800, "ct": 0, "es": 0, "sh": 0, "bo": 0 } ] } },
  "depots": { "dp_1": { "station_id": "fenrir_hub", "tier": 3, "opened_day": 145, "paid_until_day": 151, "status": "active" } },
  "colony_depots": { "w_ab12:obj_77": { "world": "…", "summary": [ ["fu_ironbar", 340] ], "at_day": 150 } },
  "alert": { "seq": 4, "text_key": "company.alert.withdraw_large", "params": ["Beta", 40000, 32] },
  "migration_history": []
}
```

Obsah skladu na stanici je v samostatnom kľúči `sb2/universe/sb2_company_depot_<id>` (schema 1): `{ schema_version, depot_id, items = { "<name>#<fp>": { d = descriptor bez count, c = počet } }, bytes }`, aby zmena jedného skladu neprepisovala celý stav.

Odhad pri 8 členoch: výkaz ≈ 7 KiB, členovia + nastavenia + journal ≈ 8 KiB, `op_ring` 512 × ~40 B ≈ 20 KiB (výsledok sa drží iba pri posledných 256, staršie iba id) → spolu ≈ 30–35 KiB pod stropom `state_max_bytes` 48 KiB. Sklady 3 × ≤ 24 KiB v samostatných kľúčoch.

### 15.3 Player property `sb2_company_player` (schema 1)

`{ schema_version, outbox = [ { op_id, kind = deposit|withdraw|depot_put|depot_take, account?, amount?, depot?, item?, count?, state, tries, uncertain? } ], seen_alert_seq }`, strop 8. Nečitateľná property: error, neprepíše sa, operácie s hodnotou sa vypnú pre session.

### 15.4 Správy (protokol, `v = 1`, prefix `sb2.universe.company*` / `depot*`)

| Správa | Kto → kto | Odpoveď |
|---|---|---|
| `companyStatus {}` | pane → host | `{ ok, company?, me = { role, sub }, invites }` |
| `companyCreate { v, name, emblem, color }` | → host | `{ ok }` / `{ ok = false, reason = exists|bad_name|bad_emblem|no_uuid }` |
| `companyInvite { v, target }` / `companyJoin { v, invite_id }` / `companyLeave { v }` / `companyKick { v, uuid, why }` | → host | `{ ok }` / `reason` |
| `companySettings { v, name?, emblem?, color?, tithe_pct?, tithe_sources?, split_default?, pool_daily_limit_per_member? }` | zakladateľ → host | `{ ok, changed }` |
| `companyDeposit { v, op_id, account, amount, uncertain? }` | outbox → host | `{ ok, result = accepted|duplicate, bal }` / `reason = not_member|balance_cap|disabled` |
| `companyWithdraw { v, op_id, account, amount, wallet }` | outbox → host | `{ ok, result, amount, bal }` / `reason = insufficient|daily_limit|wallet_cap|not_member` |
| `companyTransfer { v, op_id, from, to, amount }` | → host | `{ ok, bal_from, bal_to }` |
| `companyAdjust { v, op_id, account, amount, why }` | zakladateľ → host | `{ ok, bal }` |
| `companyLedger { before?, limit ≤ 50, member?, type?, account? }` | → host | `{ ok, entries, closings?, more }` |
| `companyStats { window = 14|life }` | → host | `{ ok, members }` |
| `depotList { depot_id }`, `depotOpen { v, station_id }`, `depotClose { v, depot_id }` | → host (C2) | |
| `depotPut { v, op_id, depot_id, station_id, item, count }`, `depotTake { v, op_id, depot_id, station_id, item_key, count }` | outbox → host (C2) | `{ ok, result, … }` |
| `colonyDepotSummary { v, key, summary }` | objekt (server) → host (C2) | `{ ok }` |
| `contractAccept { v, contract_id, by_company, rule }` | → host (v1.0, rozšírenie zmlúv) | `{ ok, reserved, deposit }` |

Pole `wallet` vo výbere = aktuálne pixely hráča, aby host vedel odmietnuť `wallet_cap` aj sám (trust-based). Autor operácie sa vždy berie zo spojenia, ak je k dispozícii (C0.2).

### 15.5 Aditívne polia v existujúcich schémach (bez bumpu)

| Kde | Pole | Účel |
|---|---|---|
| odpoveď `contractDeliver`, `escortCollect`, výplata zásielky | `company_part`, `rule` | UI ukáže desiatok / rozdelenie |
| zmluva (`sb2_contract_state.contracts[*]`) | `accepted_by.company`, `split_rule`, `company_escrow`, `deposit_px` | 9 |
| `sb2_rep_host` | `groupMembers()` z firmy | 7 |
| `contract.completed` v denníku | `company` | 12 |

### 15.6 i18n

`tabs.company`, `company.*` (nadpisy, tlačidlá, nastavenia, prázdne stavy), `company.role.*`, `company.error.*`, `company.alert.*`, `ledger.type.*`, `ledger.flag.*`, `company.split.*`, `depot.*`, `event.company.*`, názvy znakov `company.emblem.<id>` vo všetkých troch balíkoch (en, sk, cs); existujúci test kontroluje zhodu kľúčov a placeholderov.

---

## 16. Kto čo vlastní

| Modul / súbor | Kontext | Vlastní | Typ |
|---|---|---|---|
| `sb2_company_config.lua` | čistý | validácia configu | nový |
| `sb2_company_state.lua` | čistý | schéma, invariant zostatkov, stropy, dedupe ring, migrácie, fail-closed | nový |
| `sb2_company_ledger.lua` | čistý | append, segmenty, uzávierky, overenie odtlačkov, čítanie s filtrom | nový |
| `sb2_company_rules.lua` | čistý | členstvo, operácie pokladnice, desiatok, rozdelenie, limity, oznámenia | nový |
| `sb2_company_stats.lua` | čistý | výkaz z TradeReportu a výplat | nový |
| `sb2_company_view.lua` | čistý | riadky knihy na vetu, tabuľky, formát súm | nový |
| `sb2_company_host.lua` | universe host | stavový wrapper: správy, denný krok (nájom, lehoty, rollover výkazu), flush, zrkadlo `co` | nový |
| `sb2_company_client.lua` | pane + player skript | outbox, vklad/výber/sklad, retry | nový |
| `sb2_company_panel.lua` | ScriptPane | záložka Firma | nový |
| `sb2_company_depot.lua` + `objects/sb2_company_depot/` | world (C2) | sklad v kolónii (kontajner + súhrn), virtuálny sklad stanice | nový |
| `sb2_contract_claims`, `sb2_contract_escort` | čistý | desiatok a pravidlo pri výplate (hook z firmy) | rozšírenie |
| `sb2_rep_host` | universe | `groupMembers` | rozšírenie |
| `sb2_universe_host` | universe | registrácia správ, `repTrade` → aj výkaz | rozšírenie |
| `sb2_market_pane`, `sb2_mirror`, `sb2_event_types.config`, `lang/*.config` | – | záložka, kľúč `co`, typy, texty | rozšírenie |

### Čo ostáva nedotknuté

FU kontajnery a kheAA, vanilla platby obchodníka, ceny a recepty FU, `merchant.lua`, pravidlá FIS, výpočet reputácie (iba zoznam členov skupiny).

---

## 17. Výkon a úložisko

| Miesto | Frekvencia | Cena |
|---|---|---|
| Vklad / výber / prevod | pri akcii hráča | O(1) + append riadku (~110 B) + dirty príznak; < 0,05 ms |
| Výkaz z `repTrade` | pri obchode | O(riadky reportu ≤ 16) sčítanie do bucketu; < 0,02 ms |
| Desiatok | pri výplate zmluvy / eskorty | O(1) |
| Denný krok firmy | raz za ekonomický deň | nájom O(sklady ≤ 3), lehoty O(bývalí členovia), rollover výkazu O(členovia); < 0,05 ms |
| Kompakcia knihy | raz za 100 riadkov | O(100) súčet; < 0,2 ms, mimo denného kroku |
| Zápis stavu firmy (credit/debit, `commit`) | pri zmene; riadky dňa mocnosti raz za deň (5.6) | odhad veľkosti + kontrola celého kľúča (~30 KiB): ~1 ms mimo hry; so zapečatením segmentu ~3–4 ms (raz za ~100 riadkov) |
| Zrkadlo `co` | pri zmene, throttle 10 s | ≤ 3 KB |
| Pane | iba pri otvorení / Refresh | request ≤ 50 riadkov |

Žiadny per-frame kód na serveri; klient v `update()` iba posúva outbox (vzor `sb2_contract_client`, kontrola raz za 5 s).

**Rozpočet úložiska**

| Kľúč | Strop | Kde |
|---|---|---|
| `sb2_company_state` | 48 KiB | hlavné mod storage |
| `sb2_company_depot_<id>` × 3 | 3 × 24 KiB | hlavné mod storage |
| `sb2_company_ledger*` | ≤ 256 KiB (vlastné úložisko) / 128 KiB (zdieľané) | `sb2_history` ak dostupné, inak hlavné |

Spolu v hlavnom storage ≤ 120 KiB, čo sa zmestí do rezervy `event-log.md` 5.4 (~250 KiB). Pri prekročení soft limitu ustupuje kniha (kompakcia na polovicu hot ringu, warn), nikdy pokladnica. S F34 (väčší limit mod storage) sa stropy zvýšia iba v configu.

---

## 18. Engine (návrh riadkov pre `docs/engine-fork.md`)

| # | Zmena | Prečo | Rozsah | Kedy |
|---|---|---|---|---|
| F41 | Overený odosielateľ universe správy: handler dostane `clientId` (a `universe.uuidForClient` ho preloží) pre `sendServerUniverseMessage` | autor operácie s pokladnicou bez dôvery v payload; ak sonda C0.2 ukáže, že `conn` už je id klienta, riadok odpadá | S | iba ak C0.2 zlyhá |
| F42 | `player.saveToDisk()` (nie `player.save()`, ten iba vracia JSON) – vynútené uloženie súboru hráča z Lua (throttle max raz za 2 s, volania sa zlučujú) | zatvorí okno pádu medzi outboxom a pohybom pixelov / itemov (4.6, 8.3); využijú ho aj zmluvy a pokuty | S | odporúčané pre C2 (sklady), voliteľné pre C1 |
| F43 | Značka skupiny pri mene hráča (nameplate a chat prefix `[Tag]`, `player.setNametagPrefix`/sieťovaný údaj) | identita firmy v co-ope; čisto kozmetické | S–M | voliteľné, v1.0+ |

Test riadkov: F41 gtest + in-game dvaja klienti, každý vidí vlastné uuid v logu hosta; F42 in-game: vklad, kill procesu do 1 s, po reštarte outbox aj peňaženka konzistentné; F43 vizuálna kontrola v co-ope.

---

## 19. Edge cases a zlyhania (no silent failures)

| Prípad | Správanie | Trieda |
|---|---|---|
| `sb2_company_state` poškodený / neznáma `schema_version` | fail-closed: nič sa nenačíta ani neprepíše, firma vypnutá, záložka „Firma je po chybe vypnutá, pozri log“; zvyšok modu beží | P1 |
| Invariant zostatku nesedí s knihou | pokladnica iba na čítanie, error s účtom a rozdielom, `/sb2 company verify` | P1 |
| Segment knihy s chybným odtlačkom | segment sa nenačíta, kniha ukáže medzeru „poškodený segment k“, zostatky ostávajú (sú v stave) | P2 |
| Chyba configu | jasná správa s poľom, firma sa nespustí | P1 |
| Výnimka v kroku firmy počas `universeDay` | `pcall`, deň sa dokončí, error s dňom (vzor bounty) | P1 |
| Vklad prijatý klientom, host nedostupný | outbox retry `[5, 15, 60, 300]` s; po 24 h hrania error, záznam ostane | – |
| Vklad po zrušení firmy / odchode | host vráti `refund` (výber s `op_id:r`) | – |
| Výber nad strop peňaženky | odmietnutý pred odpisom (`wallet_cap`) | – |
| `giveItem` pri plnom inventári (sklad) | engine pustí item na zem pri hráčovi (vanilla správanie), pane varuje vopred | – |
| Hráč odíde a nevyberie podúčet | 30 dní lehota, potom `forfeit` do fondu s udalosťou | – |
| Zakladateľ zmizne (nehrá) | rola sa neprenáša sama; ktorýkoľvek člen po `founder_absent_days` (30) môže rolu prevziať, riadok `founder_changed` | – |
| Nájom nezaplatený | sklad zmrazený, výber ide | – |
| Stanica skladu zmizla | `orphaned`, výber odkiaľkoľvek s poplatkom | – |
| Item zo skladu po update FU neznámy | ostáva, výber odmietnutý, značka v UI | P2 |
| Hráč zmenil meno | uuid ostáva, meno sa prepíše pri ďalšej operácii | – |
| Catch-up po dlhej pauze | nájom za každý simulovaný deň (môže zmraziť sklad), výkazové buckety sa preskočia (prázdne dni nevytvárajú záznamy) | – |
| Dvaja zakladajú firmu naraz | druhý dostane `exists` a pozvánku od prvého automaticky | – |
| Prekročený `state_max_bytes` | ring skrátený, journal skrátený, warn; zostatky ani členovia sa neorezávajú nikdy | – |

---

## 20. Fázy a rozsah verzií

| Fáza | Verzia | Obsah | Závislosti |
|---|---|---|---|
| **C0 – sondy** | pred C1 | (1) `consumeCurrency` / `giveItem money` z ScriptPane terminálu na forku; (2) čo je `conn` v handleri universe správy (id klienta?) a `uuidForClient`; (3) `playerMax` z `currencies.config` cez `root.assetJson`; (4) kedy engine ukladá súbor hráča (warp, interval, odchod) | – |
| **C1 – jadro** | v0.5+ | firma (meno, znak, členovia, pozvánky, odchod, spiaca firma), fond + podúčty, vklad / výber / prevod / oprava, kniha s uzávierkami, výkaz, desiatok zo zmlúv a eskort, `party_share` podľa členov, záložka Firma (Prehľad, Kniha, Výkaz), zrkadlo `co`, denník, oznámenia | universe host, zmluvy v0.5, reputácia 05, Event Log |
| **C2 – sklady a zmluvy** | v1.0 | sklady na staniciach (virtuálne, nájom), sklad v kolónii (kontajner + súhrn), prijatie zmluvy firmou so zálohou a pravidlami `pool`/`equal`, eskorta prijatá firmou, pokuta z fondu, sub-pohľady Sklady a Zmluvy, F15 hub u obchodníka, odporúčané F42 | prijatie zmlúv v1.0 (`delivery-contracts.md` 13), F15 |
| **C3** | v1.0 | 03 Trade Post: výnos do fondu, tovar zo skladu v kolónii | návrh 03 |
| **C4** | v2.0+ | vlastné lode a trasy medzi skladmi, dohoda/hlasovanie pri záväzkoch (14), poistenie (10), F43 | 14, 10, combat |

Platí brzda z `CLAUDE.md`: implementácia až po overení hlavnej slučky v hre.

---

## 21. Otvorené otázky pre autora (s navrhnutou odpoveďou)

| # | Otázka | Návrh |
|---|---|---|
| 1 | Jedna firma na vesmír, alebo viac? | **jedna**; viac firiem v jednej skupinke vedie k súpereniu (PvP-ish) a komplikuje `party_share`. Hosť môže byť mimo firmy |
| 2 | Vidí hosť (nečlen) knihu a zostatky? | nie, iba hlavičku a členov; kniha je vec členov |
| 3 | Smie každý člen vyberať zo spoločného fondu? | áno (trust-based) s oznámením nad prahom; denný limit voliteľný, default vypnutý |
| 4 | Hlasovanie o veľkých rozhodnutiach? | **nie vo v1.0** (3.5); vrátiť sa k nemu s 14 Letters of Marque ako „dohoda“ väčšiny aktívnych do 1 dňa |
| 5 | Čo s peniazmi odchádzajúceho člena? | podúčet je jeho a vyberie si ho; fond ostáva firme; nevybraný podúčet po 30 dňoch do fondu s udalosťou. Žiadne automatické „vyplatenie podielu z fondu“ |
| 6 | Výkaz pre nového člena od `joined_day`, alebo aj spätne z TradeReportov? | od `joined_day`; spätne by sa musel uchovávať výkaz všetkých hráčov aj bez firmy (dá sa: výkaz sa môže zbierať vždy a firma ho iba ukáže, +~1 KB na hráča). Návrh: zbierať vždy od C1, ukazovať od vstupu |
| 7 | `party_share` iba medzi členmi firmy (hosť nič nedostane ani neodovzdá)? | áno, s firmou je skupina = firma; bez firmy ako dnes |
| 8 | Desiatok: aj z predaja obchodníkovi? | nie, mod do vanilla platby nesiaha; iba výplaty, ktoré počíta host (zmluvy, eskorty, zásielky) |
| 9 | Pravidlo `equal`: delí sa medzi všetkých členov, alebo iba prispievateľov? | iba tých, čo prispeli (dodali kus alebo sa zúčastnili eskorty); kto nehral, nedostane |
| 10 | Sklady: virtuálne na stanici (B), alebo iba kontajnery v kolónii (A)? | oboje (8.1): B prináša logistiku, A je nulové riziko a pripravuje 03 |
| 11 | Pokuta za reputáciu z fondu? | áno vo v1.0 (C2): riadok `fine`, reputácia ide hráčovi, za ktorého sa platí |
| 12 | Nájom skladu: koľko? | 50 px × tier stanice za deň (deň = 30 min); pri tier 4 ≈ 400 px za hodinu hrania; kalibrovať v playteste |
| 13 | Itemy s parametrami (FU zbrane s augmentmi) do skladu? | áno do 2 KiB parametrov; mena a questové itemy nie |
| 14 | F42 (vynútené uloženie hráča) robiť hneď s C1, alebo až pri skladoch? | až pri C2; pri pixeloch stačí značka `uncertain` |
| 15 | Kniha do vlastného úložiska `sb2_history`, alebo do hlavného? | do `sb2_history` (je to história, rovnaký vzor ako denník), fallback hlavné so stropom 128 KiB |
| 16 | Poplatok za založenie firmy? | 0 (je to pre kamarátov, nie bariéra); knob ostáva |

---

**Rozhodnutie autora 2026-12-31:** všetky navrhnuté odpovede v sekcii 21 sú prijaté. Firma je zároveň základ návrhu `docs/player-power.md` (vplyv, územie, flotila).

## 22. Test plan

### 22.1 Unit testy (`python3 tools/run_lua_tests.py`, Lua 5.1/5.3/5.4)

1. Config: platný prejde; `tithe_max_pct` 1.5, záporný nájom, prázdny `emblems`, neznáme pravidlo v `split_rules` = chyba s názvom poľa.
2. Založenie: meno 2 / 33 znakov odmietnuté, UTF-8 orez, druhé založenie `exists`.
3. Členstvo: pozvánka, vypršanie, vstup, odchod, vylúčenie len zakladateľom, prenos roly na najstaršieho, posledný odchod → `dormant`, prebudenie bývalým členom.
4. Vklad: dedupe `op_id` (dvakrát → `accepted`, `duplicate`, zostatok raz), `uncertain` značka, vklad po zrušení → `refund`.
5. Výber: `insufficient`, `wallet_cap` (9 999 000 + 1 000), denný limit, výber z cudzieho podúčtu odmietnutý, oznámenie nad prahom (absolútnym aj 25 %).
6. Prevod: dva riadky s rovnakým `ref`, súčet zostatkov sa nemení.
7. Kniha: append-only, `bal` po každom riadku, kompakcia 2100 riadkov → 2000 + uzávierka so správnymi súčtami, zlúčenie uzávierok nad stropom zachová súčty.
8. Invariant: ručne pokazený zostatok → fail-closed, backend nedostal zápis.
9. Desiatok: 10 % z výplaty 4 480 → hráč 4 032, fond +448, `company_part` v odpovedi; hosť bez desiatku.
10. Rozdelenie: `pool` (hráč 0), `equal` s 3 prispievateľmi a nedeliteľnou sumou (zvyšok do fondu), neprispievajúci člen nič.
11. Výkaz: TradeReport buy/sell do bucketu, rollover dňa, ring 14 dní, iba sledované riadky.
12. `party_share`: s firmou dostanú podiel iba aktívni členovia, bez firmy ako dnes (regresia rep testov).
13. Sklady (C2): put/take, dedupe, kapacita slotov a bajtov, overfill pri už skonzumovanom, zmrazenie pri nezaplatenom nájme (výber ide), neznámy item, `not_storable`.
14. Odchádzajúci člen: lehota 30 dní, `forfeit` do fondu raz (opakovaný deň ho neaplikuje dvakrát).
15. Zrkadlo: `co` < 3 KB pri 8 členoch, `last` 8 riadkov.
16. Denník: typy v registri, strop 8 za deň, `withdraw_large` a `adjust` vždy.
17. i18n: všetky nové kľúče v en/sk/cs so zhodnými placeholdermi.
18. Výkon: 1000 operácií za sebou < 50 ms spolu (fake backend).

### 22.2 In-game test (fork build v `C:\Users\rasti\sb2_engine`, hra pred inštaláciou vypnutá)

1. (C0, 5 min) Sondy: vklad 100 px cez test tlačidlo (`consumeCurrency`), výber 100 px (`giveItem money`), v logu hosta uuid odosielateľa zo spojenia, `playerMax` = 9 999 999, log uloženia hráča pri warpe.
2. (2 min) Terminál → Firma → Založiť „Test Co“; denník `company.founded`; záložka Prehľad ukáže zakladateľa, fond 0.
3. (2 min) Vlož 5 000 px do fondu, 1 000 na podúčet; peňaženka −6 000 presne raz; Kniha má dva riadky so zostatkami.
4. (2 min) Vyber 2 000 z fondu; peňaženka +2 000; s peňaženkou blízko stropu (`/admin` + money) výber odmietnutý so správou.
5. (2 min) Nastav desiatok 10 %, odovzdaj zmluvu (admin testovacia zmluva): výplata −10 %, fond + desiatok, karta ukazuje „z toho 10 % firme“.
6. (2 min) Odolnosť: počas výberu (po odoslaní) zabi proces; po reštarte peniaze prišli presne raz (alebo riadok s `uncertain`), log vysvetľuje.
7. (co-op, 5 min) Druhý hráč: pozvánka, vstup; obaja vyberajú z fondu naraz viac, než je; súčet výberov = fond; výber 40 % → druhý hráč vidí pásik oznámenia.
8. (co-op, 2 min) Hráč B predá palivo nepriateľskej frakcii: A (člen) dostane 25 % podiel; hosť C (nečlen) nie.
9. (C2, 5 min) Prenajmi sklad na stanici A, vlož 200 železných tyčí, odleť na B: sklad sa nedá otvoriť; vráť sa na A, vyber 100; „Ďalší deň“ strhne nájom.
10. (C2, 3 min) Polož `sb2_company_depot` v kolónii, vlož itemy, Sklady ukážu súhrn; kheAA terminál ho vidí ako kontajner.
11. Výsledky: `python3 tools/local_dev.py results` (počty operácií, zostatky, overenie invariantu, max čas kroku firmy < 0,05 ms).

---

## Status

- **Verzia**: v1 (otázky rozhodnuté 2026-12-31)
- **Dátum**: 2026-12-31
- **Fáza**: návrh, 16 otvorených otázok s navrhnutou odpoveďou (sekcia 21)
- **Cieľová release**: jadro C1 v0.5+ (po zmluvách a reputácii), sklady a spoločné zmluvy C2 v1.0
- **Závislosti**: universe host (F2), zrkadlo (F4), zmluvy (02, v1.0 prijatie), eskorta (31), reputácia (05), Event Log + `sb2_history`, F15 (C2); voliteľne F41–F43, F34
- **Zistenie pri návrhu**: `faction-reputation.md` 6.4 opisuje platbu pokuty cez `player.consumeItem("money")`; mena nie je item v batohu, FU aj vanilla platia cez `player.consumeCurrency("money", n)` (`spaceStation.lua:600`). Pri implementácii pokút použiť `consumeCurrency` (overí sonda C0.1)
- **Súvisiace zmeny mimo tohto docu** (pri implementácii): `docs/faction-reputation.md` 5.2 (skupina = členovia firmy), `docs/delivery-contracts.md` 13 (prijatie firmou, pravidlá rozdelenia), `docs/convoy-escort.md` (`accepted_by` firma), `docs/terminal-ui.md` (6. záložka), `docs/engine-fork.md` (F41–F43, doplní autor), `docs/roadmap.md` (24 → odkaz na tento doc)

---

## Stav implementácie (2026-12-31, fáza C1 bez skladov)

Hotové: `sb2_company` (stav, členstvo, pokladnica, desiatok, stable API), `sb2_company_ledger`, `sb2_company_host` (`credit` / `debit` pre iné moduly), `sb2_company_client` + `sb2_company_player` (outbox), `sb2_company_view` + panel `interface/scripted/sb2_company/` (tlačidlo v termináli, nie šiesta záložka), config `sb2_company.config`, udalosti `company.*`, testy `mod/tests/sb2_company_test.lua`.

Odchýlky od návrhu:

- Sonda C0.2 (z kódu forku): handler universe správy nedostáva id klienta (dostane názov správy a príznak `local`). Autor je preto uuid z payloadu, ktoré musí patriť pripojenému klientovi; overený odosielateľ čaká na F41.
- F42: `player.save()` vo forku už existuje a iba vracia JSON hráča, nič nezapíše, preto sa F42 volá `player.saveToDisk()` (fork PR DonPerinon/OpenStarbound `sb2/f42-player-save`). Engine zapíše súbor hráča tou istou cestou ako periodické ukladanie, na konci aktuálneho update klienta (player skript: ten istý frame, pane: ďalší), throttle max jedno vynútené uloženie za 2 s, volania v okne sa zlúčia do jedného na jeho konci; vráti `true`, ak je zápis naplánovaný. Mod ho volá s detekciou (bez neho správanie ako doteraz): firma po `consumeCurrency` vkladu, po zápise žiadosti o výber a po pripísaní pixelov (výber / vrátenie); zmluvy po konzumácii itemu a po výplate; colnica po vykonaní výsledku (konfiškácia, pokuta). Záznam outboxu dostane `save_wait` a správa hostovi (vklad, výber, doručenie zmluvy, potvrdenie colnice) odíde až po `SAVE_SETTLE_SECONDS` = 2,5 s (throttle 2 s + rezerva) v oboch kontextoch (pane aj player skript, každý čaká od prvého videnia záznamu). Tým sa poradie stane „súbor hráča uložený → host účtuje“. Zostáva: pád počas samotného zápisu súboru (engine píše cez dočasný súbor), zápis, ktorý engine preskočí, lebo hráč nie je pripojený (`false`, okno ako bez F42, rieši `uncertain`), a pády medzi pohybom pixelov a zápisom (≤ 2,5 s), pri ktorých sa nič neodoslalo, takže po reštarte je stav konzistentný (pixely späť, záznam buď chýba, alebo `consuming` → `uncertain`).
- Kniha je v hlavnom mod storage (F34); otvorený segment je súčasť `sb2_company_state` (jeden zápis so zostatkami), zapečatené segmenty vo vlastných kľúčoch.
- Konečné odmietnutie vkladu / výberu sa ukladá do dedupe ringu; vrátenie pixelov nemá riadok v knihe (host nič nezaúčtoval).
- Desiatok iba zo zmlúv na dodávky.

Odložené: sklady a spoločné zmluvy (C2), Výkaz členov, zrkadlo `co` (oznámenie sa ukáže pri otvorení panelu), `party_share` iba medzi členmi (`sb2_rep_host`), filter „Firma“ v Deníku, `/sb2 company verify`, ikony znakov, F41 / F43 (F42 napojené, čaká na merge forku a in-game test).
