# Český preklad Frackin' Universe – companion mod `mod_fu_cs/`

Rozhodnutie autora (2026-12-11): český preklad FU neexistuje a tento projekt ho dodá. Je to **samostatný companion mod** v tom istom repozitári, nie súčasť `mod/`: hráč si môže nainštalovať preklad bez ekonomiky a naopak. Hlavný mod má vlastnú jazykovú vrstvu (`docs/roadmap.md`, sekcia 2, `sb2_i18n`), tento dokument rieši iba texty FU.

## Out of scope of this document
- Preklad vanilla Starboundu (iný asset strom; ten istý nástroj by fungoval, ale je to ďalší projekt).
- Preklad textov hlavného modu (rieši `sb2_i18n` a balíky `mod/configs/lang/`).
- Ručné grafické lokalizácie (nápisy v sprite-och).

## 1. Cieľ

1. Hráč s FU + `mod_fu_cs` vidí názvy a popisy itemov, objektov, questov a codexu po česky, mechaniky sa nemenia.
2. Preklad **prežije update FU**: nová verzia FU sa znova extrahuje, nezmenené texty ostanú preložené, zmenené sa označia `stale`, nové `todo`.
3. Čiastočný preklad je vždy funkčný mod: nepreložené texty ostávajú anglické, nikdy prázdne.
4. Žiadne ručné editovanie patchov: všetko sa generuje z jednej tabuľky.

## 2. Ako Starbound lokalizuje (a prečo patche)

Starbound nemá jazykové súbory. Text je priamo v asset JSON (`shortdescription`, `description`, rasové popisy `apexDescription`…, questy, codex, dialógy). Jediný spôsob prekladu bez prepisovania FU je **patch mod**: pre každý asset súbor `cesta.item` existuje `cesta.item.patch` s RFC 6902 operáciami `replace`. Tak fungujú existujúce ruské a čínske preklady. Patch mod sa načíta po FU (`includes: [FrackinUniverse, Arcana, Elithian_Races_Mod]`, nižšia priorita než hlavný mod; `requires` nejde, s Workshop FU zhodí hru pri štarte, viď README hlavného modu), takže poradie je FU → preklad → Starbound 2.0.

Dôsledok: preklad je citlivý na štruktúru FU súborov. Ak FU pole presunie alebo zmaže, `replace` na neexistujúcu cestu Starbound zaloguje a patch súbor preskočí. Nástroj preto generuje iba položky, ktorých anglický zdroj sa zhoduje s aktuálnou extrakciou (`status = done` a nie `stale`).

## 3. Workflow

```
FU assety (rozbalené)  --extract_strings.py-->  translations/fu_cs.json  --build_patches.py-->  mod_fu_cs/**/*.patch
```

1. **Extrakcia** (`tools/fu_i18n/extract_strings.py <FU> translations/fu_cs.json --source FU@<verzia>`): prejde asset strom, nájde polia zo zoznamu `FIELDS` v súboroch s príponami z `EXTENSIONS`, zlúči s existujúcou tabuľkou (`new` / `kept` / `stale` / `removed`). Toleruje `//` komentáre a trailing čiarky, ktoré sú v Starbound JSON bežné; nečitateľné súbory vypíše.
2. **Preklad**: tabuľka `translations/fu_cs.json` má položky `"<asset>|<json pointer>": { "en", "cs", "status" }`. Prekladateľ vyplní `cs` a nastaví `status: "done"`. Tabuľka je jediný ručne editovaný súbor a je v gite, takže preklad má históriu a dá sa robiť po častiach.
3. **Generovanie** (`tools/fu_i18n/build_patches.py translations/fu_cs.json mod_fu_cs`): zmaže predošlé vygenerované patche (zoznam v `.generated_by_sb2_fu_i18n`) a vytvorí nové. Výstup je commitnutý, aby si hráč mohol stiahnuť hotový mod bez spúšťania Pythonu.
4. **Test v hre**: autor načíta FU + `mod_fu_cs`, skontroluje `starbound.log` na riadky `patch ... failed` a vzorku itemov. Agenti Starbound spustiť nevedia.

Smoke test nástroja: `python3 tools/fu_i18n/test_fu_i18n.py` (fixture v `tools/fu_i18n/fixture/`).

**Kontrola pretečenia UI** (`python3 tools/fu_i18n/check_overflow.py [--top N] [--json out.json]`): pre preložené texty v GUI widgetoch (label `value`, `caption` tlačidla, `title`/`subtitle` panelu, labely v `.tooltip`) zmeria šírku en a cs fontom hobo.ttf (veľkosť z `fontSize`, default 8) a porovná ju s dostupným miestom (`wrapWidth`, šírka tlačidla, šírka panelu pri titulku, medzera k ďalšiemu widgetu v riadku). Hlási iba prípady, kde en sa zmestí a cs nie; bez známej šírky pravidlo cs > 1,5 × en. Potrebuje rozbalené assety (`../fu_unpacked`, `../sb_vanilla_unpacked`, …, alebo `--root meno=priečinok`) a Pillow. Je to odhad: layouty, ktoré mení skript alebo engine fork (napr. grafické nastavenia OpenStarboundu), nevidí. Test: `tools/fu_i18n/test_check_overflow.py`.

**Riadky zoznamov** (`python tools/fu_i18n/list_layout.py [--write]`, `check_overflow.py --lists`): v šablónach zoznamov (crafting, obchody, stanica) je názov predmetu label s `wrapWidth` ukotvený dole, takže druhý riadok českého názvu lezie do riadku nad ním (in-game 2026-12-13). `list_layout.py --write` nájde v rozbalených assetoch všetky `listTemplate` labely, kde sa dva riadky nezmestia do `memberSize`, a zapíše `mod_fu_cs/<asset>.patch1` (číslovaný patch OpenStarboundu, nekoliduje s textovým `.patch`): `vAnchor` `mid` v strede riadku alebo `top` na pôvodnom mieste jedného riadku, `lineSpacing` 1.0; každý label je samostatná sada s `test` na pôvodnú pozíciu a `vAnchor`, takže zmenu od FU ticho preskočí. Súbory `.patch1` sú v gite (závisia od rozbalených assetov); po update FU spustiť znova. `--lists` zalomí všetky názvy predmetov na šírku každej takej šablóny a vypíše počty 1/2/3+ riadkov en vs cs a české názvy, ktoré sa nezmestia ani po oprave. Font: hobo.ttf z enginu forku (`../openstarbound/assets/opensb/hobo.ttf`), inak zo základnej hry.

## 4. Rozsah a poradie

FU má rádovo desaťtisíce textov. Preklad ide po vrstvách, každá vrstva je samostatný, hrateľný stav:

| Fáza | Čo | Prečo prvé | Odhad položiek |
|---|---|---|---|
| T0 | nástroj + tabuľka + prázdny companion mod | bez toho nič | hotové |
| T1 | `shortdescription` itemov a objektov (názvy) | názvy sú to, čo hráč číta najviac; krátke, lacné | 10 293 (8 496 unikátnych) – **draft hotový 2026-12-11** |
| T2 | `description` itemov a objektov, rasové popisy | tooltipy | 27 903 (17 504 unikátnych) – **draft hotový 2026-12-11** |
| T3 | questy, codex, rádiové správy, statusové efekty, UI | dlhé texty | 3 173 (2 557 unikátnych) – **draft hotový 2026-12-11** |

Čísla sú odhad do prvej extrakcie; po nej sa nahradia reálnymi z výstupu nástroja (`strings:`).

## 5. Pravidlá prekladu

- **Herné termíny**: názvy rás (Apex, Floran, Hylotl…) a ustálené FU pojmy (Erchius, Precursor, Elder) sa neprekladajú. Glosár v `translations/glossary_cs.md` (vznikne pri T1), aby bol preklad konzistentný medzi prekladateľmi.
- **Dĺžka**: `shortdescription` sa zobrazuje v úzkych slotoch; český názov nemá byť výrazne dlhší než anglický (orientačne +30 %).
- **Formátovacie značky**: Starbound používa `^orange;…^reset;` farby a `\n`; musia ostať zachované, build aj import overia, že značky sedia v počte a poradí, inak položku preskočia s varovaním.
- **Diakritika**: vanilla font podporuje časť diakritiky; overí in-game test fontu v termináli hlavného modu (`market.fontCheck`). Ak chýbajú znaky `ě ř ů`, companion mod dodá vlastný font (Starbound dovoľuje `font` asset), to je súčasť T1.
- **Strojový / agentný preklad**: je povolený ako prvý návrh so `status: "draft"`; `done` až po ľudskej kontrole. Build generuje `draft` položky iba s prepínačom `--include-draft` (testovací build pre in-game kontrolu), ostrý build iba `done`. Stavy: `todo`, `draft`, `done`, `stale`.
- **Glosár**: `translations/glossary_cs.md` je záväzný; preklad ide cez mapovanie `{"EN": "CS"}` a nástroj `tools/fu_i18n/import_translations.py`, ktorý ho zapíše do tabuľky a odmietne položky s rozbitými značkami.

## 6. Dátové štruktúry

`translations/fu_cs.json`:

```json
{
  "schema_version": 1,
  "source": "FU@6.4.x",
  "language": "cs",
  "entries": {
    "/items/generic/crafting/liquidwater.item|/shortdescription": { "en": "Water", "cs": "Voda", "status": "done" },
    "/items/generic/crafting/liquidwater.item|/description": { "en": "...", "cs": "", "status": "todo" }
  }
}
```

`status` ∈ `todo` | `done` | `stale` (anglický zdroj sa zmenil, pole `en_previous` drží starý). Schema versioning ako všade v projekte.

## 7. Edge cases

- **FU presunie súbor**: položka zmizne (`removed`), nová vznikne ako `todo`; preklad sa dá preniesť ručne podľa rovnakého `en` (TODO nástroj `suggest_moves` v T2).
- **Iný mod patchuje to isté pole**: platí poradie načítania; preklad má nízku prioritu (`priority: 9990`), hlavný mod 9999, takže SB2 texty vyhrajú, FU preklad prehrá s inými prekladmi. Zámerne.
- **Hráč bez FU / bez Arcany / bez Elithian**: `includes` načítanie nezablokuje. Ako sa hra správa k patchom na súbory, ktoré hráč nemá (ignoruje, alebo loguje chybu), zatiaľ nie je overené v hre; hlavný mod bez FU zastaví runtime kontrola `sb2_fu_check`.
- **Chýbajúci font glyf**: zobrazí sa prázdny štvorček, nie crash. Riešenie T1 (vlastný font).

## 8. Test plan

- Nástroj: `tools/fu_i18n/test_fu_i18n.py` (extrakcia, zachovanie prekladu pri reextrakcii, stale detekcia, generovanie a čistenie patchov).
- In-game (autor): po T1 skontrolovať 20 náhodných itemov z rôznych FU kategórií, `starbound.log` bez `patch` chýb, inventár a crafting okno s dlhými názvami.

## 9. Otvorené otázky

1. Odkiaľ brať FU assety: lokálny klon FU repozitára (GitHub `sayterdarkwynd/FrackinUniverse`) alebo rozbalený `.pak` zo Steamu; nástroj je na to agnostický, ale zdroj treba zapísať do `source`.
2. Licencia FU dovoľuje preklady ako patch mody (bežná prax), ale companion mod nesmie obsahovať FU assety samotné; preto sa commitujú iba `.patch` súbory a tabuľka s textami. Overiť pri prvom release.
3. Koľko prekladateľov a ako riešiť konflikty v jednej JSON tabuľke: na začiatok jeden súbor, pri viacerých ľuďoch rozdelenie podľa priečinkov FU.

## Status

- **Verzia**: v1 draft
- **Dátum**: 2026-12-12
- **Stav**: T0 hotové; FU 6.5.8 tabuľka rozšírená o dialógy, codex, tooltipy, schopnosti a kategórie (50 810 reťazcov, 100 % `draft`); k tomu tabuľky základnej hry `vanilla_cs.json` (40 775), Arcana `arcana_cs.json` (10 268) a Elithian Races `elithian_cs.json` (22 018), všetky 100 % `draft`; spolu 123 871 reťazcov (placeholdery bez písmen ako „0“ a „%“ extraktor vynecháva); prvá korektúra hotová (cutscény, questy, S.A.I.L., codex, dialógy, názvy, popisy), sporné voľby čakajú na autora v `translations/review_cs.md`; build do jedného modu `mod_fu_cs/` (skoršia tabuľka vyhráva pri rovnakom kľúči). S.A.I.L. typer opravený na UTF-8 (`mod_fu_cs/zb/zb_textTyper.lua`, jediný ručne udržiavaný súbor). Objektové členy sa patchujú `add` (Starbound Awakens maže niektoré rasové popisy). Čaká: in-game kontrola kvality, prepnutie na `done` po častiach, overenie správania patchov na chýbajúce mody
