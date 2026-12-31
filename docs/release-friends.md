# Co-op balík pre kamarátov (sb2-coop zip)

Jeden zip, ktorý kamarát rozbalí a spustí: engine fork (OpenStarbound), naše mody a launcher.
Nič sa nebuildí, hra zo Steamu sa nemení. Skript: `tools/make_friends_package.py`,
testy: `python tools/test_make_friends_package.py`.

## Výroba

Predpoklady na stroji autora: zbuildený fork (`C:\Users\rasti\openstarbound\dist` so `starbound.exe`,
`starbound_server.exe`, DLL a `asset_packer.exe`), git checkout forku s refom, z ktorého binárky sú,
čistý commit mod repa (inak `--allow-dirty`).

```bat
python tools/make_friends_package.py --out C:\temp\sb2-coop --dry-run
python tools/make_friends_package.py --out C:\temp\sb2-coop
```

Voľby: `--engine-dir` (default `~/openstarbound/dist`), `--fork-repo` (default `~/openstarbound`),
`--fork-ref` (default `origin/sb2/release-main`, ide do VERSION.txt a z neho sa balí `opensb.pak`),
`--opensb-pak <súbor>` (hotový pak namiesto balenia), `--no-server`, `--skip-tests`, `--allow-dirty`.

Postup skriptu:
1. Lua testy a `fu_i18n` test (ak nie `--skip-tests`).
2. Skopíruje `mod/`, `mod_history/`, `mod_fu_cs/` do dočasného priečinka (bez `tests/`) a v kópii
   postaví český balík vo **variante pre OpenStarbound** (`build_patches.py --mode table --include-draft`,
   `docs/fu-translation-cs.md` 9.1). Pracovná kópia repa sa nemení. Testovacie mody z `prototypes/` v balíku nie sú.
3. `opensb.pak` zabalí z `assets/opensb` forku na `--fork-ref` (`git archive` + `asset_packer -c scripts/packing.config`).
4. Zapíše zip `sb2-coop-<YYYYMMDD>-<mod sha7>.zip`. Odmietne `packed.pak`, `contents.pak` a čokoľvek
   z `steamapps/` alebo `workshop/content/`; chýbajúci vstup = chyba, nie tichý skip.

## Obsah zipu

```
START_SB2.bat        launcher
START_SERVER.bat     dedikovaný server (bez --no-server)
NAVOD_CS.txt, NAVOD_SK.txt, VERSION.txt
engine/              starbound.exe, starbound_server.exe, SDL3.dll, steam_api64.dll, discord_game_sdk.dll,
                     steam_appid.txt (211820), sbinit.config (šablóna), find_starbound.cmd, assets/opensb.pak
mods/                sb2, sb2_history, sb2_fu_cs
```

Za behu pribudnú `storage/` (postavy, svety, `starbound.config`) a `logs/` vedľa `engine/`.

## Ako launcher nájde hru

`engine/find_starbound.cmd` (volajú ho oba .bat):
1. `starbound_path.txt` vedľa launchera, prvý riadok = priečinok Starbound (ručná náhrada, úvodzovky a koncové `\` nevadia);
2. Steam z registra (`HKCU\Software\Valve\Steam` `SteamPath`, inak `HKLM\SOFTWARE\WOW6432Node\Valve\Steam` `InstallPath`),
   knižnica v koreni Steamu;
3. všetky `"path"` z `<Steam>\steamapps\libraryfolders.vdf`.
Prvá knižnica s `steamapps\common\Starbound\assets\packed.pak` vyhrá.

`START_SB2.bat` potom overí, že beží `steam.exe` a nebeží žiadny `starbound.exe` (Steam verzia aj fork majú
Steam ID 211820), varuje, ak FU (`workshop\content\211820\729480149`) nie je stiahnuté, prepíše
`engine\sbinit.config` (`assetDirectories` `assets/` + `../mods/`, `assetSources` = cesta k `packed.pak`
v Steame, storage `../storage/`) a spustí `engine\starbound.exe`. Workshop mody načíta klient cez Steam ako doteraz.
`START_SB2.bat /check` iba vypíše nájdené cesty.

`START_SERVER.bat` zapíše `engine\sbinit_server.config` a spustí `starbound_server.exe -bootconfig ...`.
Server sa Steamu na Workshop nepýta (UGC načítava iba klient, `StarClientApplication::loadMods`), preto do
`assetDirectories` pridá každý priečinok `workshop\content\211820\<id>`.

## Pred poslaním skontrolovať

- [ ] `python tools/test_make_friends_package.py` a `--dry-run` bez chyby.
- [ ] VERSION.txt: mod sha je pushnutý commit, fork sha zodpovedá binárkam v `dist` (skript to overiť nevie,
      zapisuje sha256 a dátum `starbound.exe`).
- [ ] V zipe nie je `packed.pak`, `contents.pak`, `.pdb`, nič z Workshopu (`python -m zipfile -l <zip>`).
- [ ] Rozbaliť do nového priečinka (napr. `C:\Hry\sb2-test`), `START_SB2.bat /check`, potom ostrý štart
      **pri vypnutej Steam verzii a vypnutom vlastnom builde** (pamäť: neinštalovať počas hry).
- [ ] V `logs\starbound.log`: `Detected asset source named 'base'` z cesty Steamu, `opensb`, `starbound-2.0`,
      `starbound-2.0-fu-cs`, FU z Workshopu, `[SB2_FU_CS] onLoad` súhrn, žiadne `[Error]` so `sb2`.
- [ ] Options menu má tlačidlo „Jazyk“; terminál trhu prepína EN/SK/CS.
- [ ] Co-op: všetci (aj hostiteľ/server) musia mať rovnaký jazyk v tlačidle „Jazyk“, inak hostiteľ pripojenie odmietne
      (nezhoda assetov, KI-022); je to aj v návode v balíku.
- [ ] Co-op: druhý počítač (alebo kamarát) sa pripojí cez Steam „Join Game“ aj cez `START_SERVER.bat` + Join Server.
- [ ] Na čistom Windows 11 skúsiť, či Smart App Control blokuje `SDL3.dll` (README-sb2.md forku: blokoval).

## Otvorené rozhodnutia

- **Server v balíku**: default áno (`starbound_server.exe` + `START_SERVER.bat`, ~+10 MB v zipe); `--no-server` ho vynechá.
- **Testovacie mody** (`prototypes/q1_q2_storage_test`, `q3_merchant_price_test`): v balíku nie sú; pre kamarátov
  nemajú hodnotu a pridávajú admin tlačidlá.
- **Podpis binárok**: bez podpisu SmartScreen varuje a Smart App Control blokuje; podpis (certifikát) je mimo rozsahu.
- **Draft preklad**: balík ide s `--include-draft`, kým tabuľky nie sú `done`.
