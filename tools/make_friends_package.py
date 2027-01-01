#!/usr/bin/env python3
"""Build the co-op package for friends: one zip with the engine fork, our mods and a launcher.

  python tools/make_friends_package.py --out <dir> [--engine-dir <dist>] [--fork-repo <dir>]
         [--fork-ref origin/sb2/release-main] [--opensb-pak <file>] [--no-server]
         [--skip-tests] [--allow-dirty] [--dry-run]

Writes <out>/sb2-coop-<YYYYMMDD>-<modsha>.zip. Layout inside the zip (no top folder,
Windows "Extract all" makes one):

  START_SB2.bat          launcher: checks Steam, finds the player's own Steam packed.pak,
                         writes engine/sbinit.config, starts engine/starbound.exe
  START_SERVER.bat       dedicated server (only without --no-server); also adds Workshop items
  NAVOD_CS.txt, NAVOD_SK.txt, VERSION.txt
  engine/                starbound.exe (+ starbound_server.exe), DLLs, steam_appid.txt,
                         sbinit.config template, find_starbound.cmd, assets/opensb.pak
  mods/                  sb2, sb2_history, sb2_fu_cs (OpenStarbound "table" build, drafts included)

At run time the game writes storage/ and logs/ next to engine/. The Steam install is only
read (packed.pak via "assetSources"); Workshop mods (FU) come through Steam as usual.

Never packed: packed.pak, anything from the Steam install or Workshop, prototype test mods,
debug symbols (.pdb) and dev tools. The script stops with an error if an input is missing.
Docs: docs/release-friends.md. Tests: python tools/test_make_friends_package.py
"""
import argparse
import datetime
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import zipfile

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(REPO, "tools"))

STARBOUND_APP_ID = "211820"
FU_WORKSHOP_ID = "729480149"
DEFAULT_FORK_REF = "origin/sb2/release-main"

# name in package mods/ -> repo path. Prototype test mods (prototypes/q*) are left out on purpose.
MODS = {"sb2": "mod", "sb2_history": "mod_history", "sb2_fu_cs": "mod_fu_cs"}
MOD_EXCLUDE_DIRS = {"tests", "__pycache__", ".git"}
MOD_EXCLUDE_FILES = {".generated_by_sb2_fu_i18n", ".generated_layout_patches", "README.md", ".DS_Store"}
TRANSLATION_TABLES = ("fu_cs.json", "vanilla_cs.json", "arcana_cs.json", "elithian_cs.json", "sb2_cs.json")

CLIENT_EXE = "starbound.exe"
SERVER_EXE = "starbound_server.exe"
REQUIRED_DLLS = ("SDL3.dll", "steam_api64.dll", "discord_game_sdk.dll")

# Never in the zip, whatever the inputs contain.
FORBIDDEN_NAMES = {"packed.pak", "contents.pak"}
FORBIDDEN_PATH_PARTS = ("steamapps/", "workshop/content/")


class PackageError(SystemExit):
    pass


def fail(msg):
    raise PackageError("error: " + msg)


# ---------------------------------------------------------------- pure helpers (tested)

def package_name(date, mod_sha):
    """stable: sb2-coop-<YYYYMMDD>-<7 char sha>.zip"""
    return "sb2-coop-%s-%s.zip" % (date.strftime("%Y%m%d"), mod_sha[:7])


def sbinit_config(packed_pak=None, extra_asset_dirs=()):
    """sbinit.config for engine/ (cwd of the game). packed_pak None = template without the base
    game (the engine then stops with its own "copy packed.pak" message). Paths use '/'."""
    cfg = {
        "assetDirectories": ["assets/", "../mods/"] + [p.replace("\\", "/") for p in extra_asset_dirs],
        "storageDirectory": "../storage/",
        "logDirectory": "../logs/",
    }
    if packed_pak:
        cfg["assetSources"] = [packed_pak.replace("\\", "/")]
    return json.dumps(cfg, indent=2) + "\n"


def parse_libraryfolders(text):
    """Library roots from Steam's steamapps/libraryfolders.vdf (old and new format):
    every "path" value, with the VDF escape \\\\ turned into \\. Same rule as find_starbound.cmd."""
    out = []
    for m in re.finditer(r'^\s*"path"\s*"((?:[^"\\]|\\.)*)"', text, re.MULTILINE | re.IGNORECASE):
        p = m.group(1).replace("\\\\", "\\")
        if p not in out:
            out.append(p)
    return out


def candidate_packed_paks(steam_root, vdf_text):
    """packed.pak candidates in the launcher's order: Steam root library first, then the others."""
    roots = [steam_root.replace("/", "\\")] if steam_root else []
    for p in parse_libraryfolders(vdf_text or ""):
        if p.lower().rstrip("\\") not in [r.lower().rstrip("\\") for r in roots]:
            roots.append(p)
    return [r.rstrip("\\") + "\\steamapps\\common\\Starbound\\assets\\packed.pak" for r in roots]


def version_text(date, mod_sha, mod_branch, fork_sha, fork_ref, fork_version, engine_info, fu_cs_info, server):
    lines = [
        "Starbound 2.0 - co-op balik / co-op package",
        "datum / date: %s" % date.strftime("%Y-%m-%d"),
        "mod (DonPerinon/starbound2.0): %s (%s)" % (mod_sha, mod_branch),
        "engine fork (DonPerinon/OpenStarbound): %s (%s), version %s" % (fork_sha, fork_ref, fork_version),
        "starbound.exe sha256: %s" % engine_info.get("client_sha256", "?"),
        "starbound.exe built: %s" % engine_info.get("client_mtime", "?"),
        "server included: %s" % ("yes" if server else "no"),
        "czech translation: %s" % fu_cs_info,
        "",
        "Everybody in one co-op game must use the same package (compare the mod line above).",
    ]
    return "\n".join(lines) + "\n"


def is_forbidden(arcname):
    low = arcname.replace("\\", "/").lower()
    if os.path.basename(low) in FORBIDDEN_NAMES:
        return True
    return any(part in low for part in FORBIDDEN_PATH_PARTS)


def engine_files(engine_dir, server=True, listdir=os.listdir):
    """(source, arcname) for engine/: exe(s) and every DLL; no .pdb, no dev tools."""
    names = set(listdir(engine_dir))
    want = [CLIENT_EXE] + ([SERVER_EXE] if server else [])
    missing = [n for n in want + list(REQUIRED_DLLS) if n not in names]
    if missing:
        fail("%s is missing %s (build the fork, scripts/ci/windows/post_build.bat)" % (engine_dir, ", ".join(missing)))
    dlls = sorted(n for n in names if n.lower().endswith(".dll"))
    return [(os.path.join(engine_dir, n), "engine/" + n) for n in want + dlls]


def mod_files(mod_root, arc_prefix):
    """(source, arcname) for one staged mod directory, sorted, dev files left out."""
    out = []
    for base, dirs, names in os.walk(mod_root):
        dirs[:] = sorted(d for d in dirs if d not in MOD_EXCLUDE_DIRS)
        for n in sorted(names):
            if n in MOD_EXCLUDE_FILES:
                continue
            full = os.path.join(base, n)
            rel = os.path.relpath(full, mod_root).replace(os.sep, "/")
            out.append((full, arc_prefix + "/" + rel))
    return out


def check_file_list(files):
    """Every arcname unique and allowed; raises on packed.pak / Workshop content."""
    seen = set()
    for _src, arc in files:
        if is_forbidden(arc):
            fail("refusing to pack %s (game asset or Workshop content)" % arc)
        if arc in seen:
            fail("duplicate path in package: %s" % arc)
        seen.add(arc)
    return True


# ---------------------------------------------------------------- generated text files

FIND_STARBOUND_CMD = r"""@echo off
rem Starbound 2.0 co-op package: finds the player's own Steam Starbound.
rem Sets SB2_PACKED_PAK (assets\packed.pak) and SB2_STEAMAPPS (its steamapps folder).
rem Order: ..\starbound_path.txt (first line = Starbound folder), Steam root, libraryfolders.vdf.
rem Only reads: nothing in the Steam folder is changed. No ( ) blocks around paths: "Program Files (x86)".
set "SB2_PACKED_PAK="
set "SB2_STEAMAPPS="
set "SB2_STEAM="
set "SB2_OVERRIDE="
if not exist "%~dp0..\starbound_path.txt" goto :steam
set /p SB2_OVERRIDE=<"%~dp0..\starbound_path.txt"
if not defined SB2_OVERRIDE goto :steam
set "SB2_OVERRIDE=%SB2_OVERRIDE:"=%"
if "%SB2_OVERRIDE:~-1%"=="\" set "SB2_OVERRIDE=%SB2_OVERRIDE:~0,-1%"
if not exist "%SB2_OVERRIDE%\assets\packed.pak" goto :badoverride
set "SB2_PACKED_PAK=%SB2_OVERRIDE%\assets\packed.pak"
for %%i in ("%SB2_OVERRIDE%\..\..") do set "SB2_STEAMAPPS=%%~fi"
goto :eof
:badoverride
echo [SB2] starbound_path.txt: "%SB2_OVERRIDE%\assets\packed.pak" neexistuje / does not exist

:steam
for /f "tokens=2,*" %%a in ('reg query "HKCU\Software\Valve\Steam" /v SteamPath 2^>nul ^| find /i "SteamPath"') do set "SB2_STEAM=%%b"
if defined SB2_STEAM goto :havesteam
for /f "tokens=2,*" %%a in ('reg query "HKLM\SOFTWARE\WOW6432Node\Valve\Steam" /v InstallPath 2^>nul ^| find /i "InstallPath"') do set "SB2_STEAM=%%b"
if not defined SB2_STEAM goto :eof
:havesteam
set "SB2_STEAM=%SB2_STEAM:/=\%"
call :try "%SB2_STEAM%"
if defined SB2_PACKED_PAK goto :eof
if not exist "%SB2_STEAM%\steamapps\libraryfolders.vdf" goto :eof
for /f usebackq^ tokens^=2^,4^ delims^=^" %%a in ("%SB2_STEAM%\steamapps\libraryfolders.vdf") do if /i "%%a"=="path" if not defined SB2_PACKED_PAK call :try "%%b"
goto :eof

:try
set "SB2_LIB=%~1"
set "SB2_LIB=%SB2_LIB:\\=\%"
if "%SB2_LIB:~-1%"=="\" set "SB2_LIB=%SB2_LIB:~0,-1%"
if not exist "%SB2_LIB%\steamapps\common\Starbound\assets\packed.pak" goto :eof
set "SB2_PACKED_PAK=%SB2_LIB%\steamapps\common\Starbound\assets\packed.pak"
set "SB2_STEAMAPPS=%SB2_LIB%\steamapps"
goto :eof
"""

START_CLIENT_BAT = r"""@echo off
rem Starbound 2.0 co-op package launcher. "START_SB2.bat /check" only prints what it found.
chcp 65001 >nul
setlocal EnableDelayedExpansion
cd /d "%~dp0engine" || (echo [SB2] chyba priecinok engine / engine folder missing & pause & exit /b 1)

call "%~dp0engine\find_starbound.cmd"
if not defined SB2_PACKED_PAK (
  echo [SB2] Nenasiel som Starbound zo Steamu ^(assets\packed.pak^).
  echo       Nainstaluj Starbound v Steame, alebo zapis cestu k priecinku Starbound
  echo       do suboru starbound_path.txt vedla tohto .bat ^(napr. D:\SteamLibrary\steamapps\common\Starbound^).
  echo [SB2] Steam Starbound not found. Install it in Steam or put its folder into starbound_path.txt.
  pause & exit /b 1
)
echo [SB2] packed.pak: !SB2_PACKED_PAK!
if /i "%~1"=="/check" (
  echo [SB2] steamapps: !SB2_STEAMAPPS!
  if exist "!SB2_STEAMAPPS!\workshop\content\211820\729480149" (echo [SB2] Frackin' Universe: OK) else (echo [SB2] Frackin' Universe: NENAJDENY / NOT FOUND - subscribe on Workshop)
  exit /b 0
)

tasklist /fi "imagename eq steam.exe" 2>nul | find /i "steam.exe" >nul
if errorlevel 1 (
  echo [SB2] Steam nebezi. Spusti Steam ^(prihlaseny ucet so Starboundom^) a skus znova.
  echo [SB2] Steam is not running. Start Steam and try again.
  pause & exit /b 1
)
tasklist /fi "imagename eq starbound.exe" 2>nul | find /i "starbound.exe" >nul
if not errorlevel 1 (
  echo [SB2] Starbound uz bezi ^(Steam verzia alebo tato^). Zavri ho a skus znova.
  echo [SB2] Starbound is already running ^(Steam or this one^). Close it first.
  pause & exit /b 1
)
if not exist "!SB2_STEAMAPPS!\workshop\content\211820\729480149" (
  echo [SB2] VAROVANIE: Frackin' Universe nie je stiahnute z Workshopu ^(Subscribe a pockaj na stiahnutie^).
  echo [SB2] WARNING: Frackin' Universe not found in Workshop downloads.
)

set "SB2_PAK_FWD=!SB2_PACKED_PAK:\=/!"
rem (call ) clears the errorlevel left by tasklist/find, so the check below sees only the write
(call )
> sbinit.config (
  echo {
  echo   "assetDirectories" : [ "assets/", "../mods/" ],
  echo   "assetSources" : [ "!SB2_PAK_FWD!" ],
  echo   "storageDirectory" : "../storage/",
  echo   "logDirectory" : "../logs/"
  echo }
)
if errorlevel 1 (echo [SB2] Neviem zapisat engine\sbinit.config - rozbal balik mimo Program Files. & pause & exit /b 1)
echo [SB2] Spustam / starting Starbound 2.0 ...
start "" "%~dp0engine\starbound.exe"
exit /b 0
"""

START_SERVER_BAT = r"""@echo off
rem Starbound 2.0 dedicated server (port 21025). Loads the Workshop mods from the Steam folder itself,
rem because the server cannot ask Steam for them. Writes engine\sbinit_server.config.
chcp 65001 >nul
setlocal EnableDelayedExpansion
cd /d "%~dp0engine" || (echo [SB2] chyba priecinok engine & pause & exit /b 1)
call "%~dp0engine\find_starbound.cmd"
if not defined SB2_PACKED_PAK (
  echo [SB2] Nenasiel som Starbound zo Steamu. Pozri NAVOD, cast Problemy / starbound_path.txt.
  pause & exit /b 1
)
set "WS=!SB2_STEAMAPPS!\workshop\content\211820"
if not exist "!WS!\729480149" (
  echo [SB2] Frackin' Universe nie je stiahnute z Workshopu. Server bez FU nespustim.
  echo [SB2] Frackin' Universe missing from Workshop downloads.
  pause & exit /b 1
)
set "PAK=!SB2_PACKED_PAK:\=/!"
> sbinit_server.config (
  echo {
  echo   "assetSources" : [ "!PAK!" ],
  echo   "storageDirectory" : "../storage/",
  echo   "logDirectory" : "../logs/",
  echo   "assetDirectories" : [
  echo     "assets/",
  echo     "../mods/"
  for /d %%d in ("!WS!\*") do (
    set "D=%%~fd"
    set "D=!D:\=/!"
    echo     ,"!D!"
  )
  echo   ]
  echo }
)
echo [SB2] Server: port 21025, Workshop mody z !WS!
echo [SB2] Zastavenie: zavri toto okno alebo Ctrl+C. / Stop: close this window or Ctrl+C.
"%~dp0engine\starbound_server.exe" -bootconfig sbinit_server.config
pause
"""

NAVOD_CS = """STARBOUND 2.0 - CO-OP BALÍČEK (návod česky)
=============================================
Verze balíčku je v VERSION.txt. Ve společné hře musí mít všichni stejnou verzi.

CO POTŘEBUJEŠ
- Starbound koupený na Steamu (nainstalovaný; hra ze Steamu se NEMĚNÍ, jen se čte packed.pak).
- Na Steam Workshopu odebírat (Subscribe) Frackin' Universe:
  https://steamcommunity.com/sharedfiles/filedetails/?id=729480149
  Volitelně Arcana a Elithian Races (český překlad je umí, když je máš).
  Všichni v jedné hře by měli mít stejné Workshop mody.
- Windows 10/11, 64 bit.

INSTALACE A PRVNÍ SPUŠTĚNÍ
1. Zip před rozbalením: pravý klik > Vlastnosti > zaškrtni "Odblokovat" (pokud tam je) > OK.
2. Rozbal kamkoliv, kam můžeš zapisovat, např. C:\\Hry\\sb2-coop\\
   (NE do Program Files a NE do složky Steamu; OneDrive složky raději ne).
3. Spusť Steam a přihlas se. V knihovně se ujisti, že Frackin' Universe je stažené
   (Workshop > Odebírané položky).
4. Steam verzi Starboundu NESPOUŠTĚJ (obě mají stejné Steam ID, nesmí běžet naráz).
5. Spusť START_SB2.bat. Najde tvůj Starbound přes Steam, nastaví hru a spustí ji.
   První start trvá déle (FU + překlad).
6. Kontrola bez spuštění hry: v příkazovém řádku "START_SB2.bat /check".

WINDOWS VAROVÁNÍ
- SmartScreen ("Systém Windows ochránil počítač"): Další informace > Přesto spustit.
  Soubory nejsou podepsané, to je normální u fanouškovské verze.
- Smart App Control (Windows 11): může zablokovat nepodepsané DLL (chyba 0xc0e90002 / "Bad Image").
  Výjimka v Defenderu nepomůže. Řešení je Smart App Control vypnout
  (Zabezpečení Windows > Řízení aplikací a prohlížeče) - pozor, vypnutí nejde vrátit bez reinstalace
  Windows. Rozhodni se sám; když nechceš, tenhle balíček nepůjde spustit.
- Chybí VCRUNTIME140.dll / MSVCP140.dll: nainstaluj "Microsoft Visual C++ Redistributable x64"
  ze stránek Microsoftu.

CO-OP: HOSTOVÁNÍ A PŘIPOJENÍ
Varianta A - přes Steam (nejjednodušší, bez portů):
  1. Hostitel spustí hru přes START_SB2.bat a vejde do světa s postavou.
  2. Ostatní spustí hru přes START_SB2.bat (jen do menu), pak ve Steamu
     v seznamu přátel klik na hostitele > "Připojit ke hře" (Join Game).
     Nebo hostitel pošle pozvánku přes Steam (Shift+Tab > přátelé > Pozvat).
Varianta B - vlastní server (běží i když hostitel nehraje):
  1. Hostitel spustí START_SERVER.bat (okno serveru nechá otevřené). Server bere
     Workshop mody přímo ze složky Steamu, Steam nemusí běžet.
  2. Hostitel spustí hru přes START_SB2.bat > Join Server > adresa 127.0.0.1
  3. Ostatní: START_SB2.bat > Join Server > veřejná IP hostitele (port 21025).
     Hostitel musí na routeru přesměrovat TCP port 21025, nebo použijte VPN
     (např. ZeroTier, Tailscale, Radmin VPN) a IP adresu z ní.
  Svět serveru i hostitelův svět pro jednoho hráče jsou ve stejné složce storage/universe.

JAZYK
- Překlad hry (FU + základní hra): Options (Nastavení) > tlačítko "Jazyk" > Čeština / English.
  Projeví se po restartu hry. Výchozí je čeština.
- Ve společné hře musí mít všichni (i hostitel a server) stejný jazyk v tlačítku
  "Jazyk", jinak hostitel připojení odmítne (nesedí assety). Po změně hru restartuj.
- Texty Starbound 2.0 (terminál trhu, frakce): v terminálu tlačítko "Jazyk: ..."
  přepíná EN / SK / CS.
- Překlad je pracovní verze (draft): chyby hlas autorovi, ideálně se screenshotem.

KDE JSOU ULOŽENÉ HRY
- Ve složce balíčku: storage\\ (postavy v storage\\player, světy v storage\\universe).
- Logy: logs\\starbound.log (při chybě pošli tenhle soubor).
- Postavy ze Steam Starboundu se nekopírují samy; nemíchej je s FU světy bez zálohy.

AKTUALIZACE
1. Zavři hru (i server).
2. Zálohuj složku storage\\ (zkopíruj někam jinam).
3. Rozbal nový zip do NOVÉ složky a přesuň do ní storage\\ ze staré složky.
   (Případně i starbound_path.txt, pokud ho používáš.)
4. Spusť START_SB2.bat. Starou složku smaž, až všechno funguje.

PROBLÉMY
- "Nenašel jsem Starbound": vytvoř vedle START_SB2.bat soubor starbound_path.txt
  a do prvního řádku napiš složku hry, např. D:\\SteamLibrary\\steamapps\\common\\Starbound
- "Steam neběží": spusť Steam a přihlas účet, na kterém máš Starbound.
- "Starbound už běží": zavři Steam verzi (nebo předchozí spuštění) ve Správci úloh.
- Hra spadne hned po startu: pošli autorovi logs\\starbound.log a VERSION.txt.
- Steam při startu Steam verze hlásí, že hra běží: zavři tenhle balíček.
- Nesedí mody při připojení: všichni stejná verze balíčku (VERSION.txt) a stejné Workshop mody.
"""

NAVOD_SK = """STARBOUND 2.0 - CO-OP BALÍK (návod po slovensky)
=================================================
Verzia balíka je vo VERSION.txt. V spoločnej hre musia mať všetci rovnakú verziu.

ČO POTREBUJEŠ
- Starbound kúpený na Steame (nainštalovaný; hra zo Steamu sa NEMENÍ, iba sa číta packed.pak).
- Na Steam Workshope odoberať (Subscribe) Frackin' Universe:
  https://steamcommunity.com/sharedfiles/filedetails/?id=729480149
  Voliteľne Arcana a Elithian Races (český preklad ich pozná, ak ich máš).
  Všetci v jednej hre by mali mať rovnaké Workshop mody.
- Windows 10/11, 64 bit.

INŠTALÁCIA A PRVÉ SPUSTENIE
1. Zip pred rozbalením: pravý klik > Vlastnosti > zaškrtni "Odblokovať" (ak tam je) > OK.
2. Rozbaľ kamkoľvek, kam môžeš zapisovať, napr. C:\\Hry\\sb2-coop\\
   (NIE do Program Files a NIE do priečinka Steamu; OneDrive priečinky radšej nie).
3. Spusti Steam a prihlás sa. Over, že Frackin' Universe je stiahnuté
   (Workshop > Odoberané položky).
4. Steam verziu Starboundu NESPÚŠŤAJ (obe majú rovnaké Steam ID, nesmú bežať naraz).
5. Spusti START_SB2.bat. Nájde tvoj Starbound cez Steam, nastaví hru a spustí ju.
   Prvý štart trvá dlhšie (FU + preklad).
6. Kontrola bez spustenia hry: v príkazovom riadku "START_SB2.bat /check".

WINDOWS VAROVANIA
- SmartScreen ("Systém Windows ochránil váš počítač"): Ďalšie informácie > Spustiť aj tak.
  Súbory nie sú podpísané, to je pri fanúšikovskej verzii normálne.
- Smart App Control (Windows 11): môže zablokovať nepodpísané DLL (chyba 0xc0e90002 / "Bad Image").
  Výnimka v Defenderi nepomôže. Riešenie je Smart App Control vypnúť
  (Zabezpečenie Windows > Ovládanie aplikácií a prehliadača) - pozor, vypnutie sa nedá vrátiť bez
  reinštalácie Windows. Rozhodni sa sám; ak nechceš, tento balík nepôjde spustiť.
- Chýba VCRUNTIME140.dll / MSVCP140.dll: nainštaluj "Microsoft Visual C++ Redistributable x64"
  zo stránok Microsoftu.

CO-OP: HOSTOVANIE A PRIPOJENIE
Varianta A - cez Steam (najjednoduchšie, bez portov):
  1. Hostiteľ spustí hru cez START_SB2.bat a vojde do sveta s postavou.
  2. Ostatní spustia hru cez START_SB2.bat (iba do menu), potom v Steame
     v zozname priateľov klik na hostiteľa > "Pripojiť sa k hre" (Join Game).
     Alebo hostiteľ pošle pozvánku cez Steam (Shift+Tab > priatelia > Pozvať).
Varianta B - vlastný server (beží aj keď hostiteľ nehrá):
  1. Hostiteľ spustí START_SERVER.bat (okno servera nechá otvorené). Server berie
     Workshop mody priamo z priečinka Steamu, Steam nemusí bežať.
  2. Hostiteľ spustí hru cez START_SB2.bat > Join Server > adresa 127.0.0.1
  3. Ostatní: START_SB2.bat > Join Server > verejná IP hostiteľa (port 21025).
     Hostiteľ musí na routeri presmerovať TCP port 21025, alebo použite VPN
     (napr. ZeroTier, Tailscale, Radmin VPN) a IP adresu z nej.
  Svet servera aj hostiteľov svet pre jedného hráča sú v tom istom priečinku storage/universe.

JAZYK
- Preklad hry (FU + základná hra) je český: Options (Nastavenia) > tlačidlo "Jazyk" >
  Čeština / English. Prejaví sa po reštarte hry. Predvolená je čeština.
- V spoločnej hre musia mať všetci (aj hostiteľ a server) rovnaký jazyk v tlačidle
  "Jazyk", inak hostiteľ pripojenie odmietne (nesedia assety). Po zmene hru reštartuj.
- Texty Starbound 2.0 (terminál trhu, frakcie): v termináli tlačidlo "Jazyk: ..."
  prepína EN / SK / CS.
- Preklad je pracovná verzia (draft): chyby hlás autorovi, ideálne so screenshotom.

KDE SÚ ULOŽENÉ HRY
- V priečinku balíka: storage\\ (postavy v storage\\player, svety v storage\\universe).
- Logy: logs\\starbound.log (pri chybe pošli tento súbor).
- Postavy zo Steam Starboundu sa nekopírujú samy; nemiešaj ich s FU svetmi bez zálohy.

AKTUALIZÁCIA
1. Zavri hru (aj server).
2. Zálohuj priečinok storage\\ (skopíruj ho inam).
3. Rozbaľ nový zip do NOVÉHO priečinka a presuň doň storage\\ zo starého.
   (Prípadne aj starbound_path.txt, ak ho používaš.)
4. Spusti START_SB2.bat. Starý priečinok zmaž, keď všetko funguje.

PROBLÉMY
- "Nenasiel som Starbound": vytvor vedľa START_SB2.bat súbor starbound_path.txt
  a do prvého riadku napíš priečinok hry, napr. D:\\SteamLibrary\\steamapps\\common\\Starbound
- "Steam nebezi": spusti Steam a prihlás účet, na ktorom máš Starbound.
- "Starbound uz bezi": zavri Steam verziu (alebo predchádzajúce spustenie) v Správcovi úloh.
- Hra spadne hneď po štarte: pošli autorovi logs\\starbound.log a VERSION.txt.
- Steam pri štarte Steam verzie hlási, že hra beží: zavri tento balík.
- Nesedia mody pri pripojení: všetci rovnaká verzia balíka (VERSION.txt) a rovnaké Workshop mody.
"""


def navod_text(lang, server=True):
    text = NAVOD_CS if lang == "cs" else NAVOD_SK
    if not server:
        # the server part only makes sense with START_SERVER.bat in the package
        start = text.index("Varianta B")
        end = text.index("\n\nJAZYK")
        text = text[:start] + ("Varianta B (vlastní server) v tomto balíčku není."
                               if lang == "cs" else "Varianta B (vlastný server) v tomto balíku nie je.") + text[end:]
    return text


def crlf(text):
    return text.replace("\r\n", "\n").replace("\n", "\r\n")


def generated_files(version, server=True):
    """arcname -> bytes for the text files the script writes (bat files CRLF + ASCII)."""
    files = {
        "START_SB2.bat": crlf(START_CLIENT_BAT).encode("ascii"),
        "engine/find_starbound.cmd": crlf(FIND_STARBOUND_CMD).encode("ascii"),
        "engine/sbinit.config": crlf(sbinit_config()).encode("utf-8"),
        "engine/steam_appid.txt": STARBOUND_APP_ID.encode("ascii"),
        "NAVOD_CS.txt": b"\xef\xbb\xbf" + crlf(navod_text("cs", server)).encode("utf-8"),
        "NAVOD_SK.txt": b"\xef\xbb\xbf" + crlf(navod_text("sk", server)).encode("utf-8"),
        "VERSION.txt": crlf(version).encode("utf-8"),
    }
    if server:
        files["START_SERVER.bat"] = crlf(START_SERVER_BAT).encode("ascii")
    return files


# ---------------------------------------------------------------- side effects

def git(repo, *args):
    res = subprocess.run(["git", "-C", repo, *args], capture_output=True, text=True, encoding="utf-8", errors="replace")
    if res.returncode != 0:
        fail("git %s in %s failed: %s" % (" ".join(args), repo, res.stderr.strip()))
    return res.stdout.strip()


def run(cmd, cwd=REPO):
    print("$", " ".join(cmd))
    res = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True, encoding="utf-8", errors="replace")
    tail = "\n".join(((res.stdout or "") + (res.stderr or "")).strip().splitlines()[-3:])
    if tail:
        print("  " + tail.replace("\n", "\n  "))
    if res.returncode != 0:
        fail("step failed: " + " ".join(cmd))


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def stage_mods(stage_dir):
    """Copy the three mods into stage_dir and build the Czech pack in OpenStarbound table mode."""
    for name, rel in MODS.items():
        src = os.path.join(REPO, rel)
        if not os.path.isfile(os.path.join(src, "_metadata")):
            fail("%s has no _metadata" % src)
        dst = os.path.join(stage_dir, name)
        # markers are copied so build_patches can remove files an earlier build generated
        shutil.copytree(src, dst, ignore=lambda d, n: [x for x in n if x in MOD_EXCLUDE_DIRS])
    tables = [os.path.join(REPO, "translations", t) for t in TRANSLATION_TABLES
              if os.path.isfile(os.path.join(REPO, "translations", t))]
    if not tables or not tables[0].endswith("fu_cs.json"):
        fail("translations/fu_cs.json missing")
    fu_cs = os.path.join(stage_dir, "sb2_fu_cs")
    run([sys.executable, os.path.join(REPO, "tools", "fu_i18n", "build_patches.py"), *tables, fu_cs,
         "--include-draft", "--mode", "table"])
    data = [n for n in os.listdir(os.path.join(fu_cs, "sb2_fu_cs_strings")) if n.startswith("translations")]
    if not data:
        fail("table build wrote no sb2_fu_cs_strings/translations*.json")
    # hand-maintained patches that belong to the onLoad variant too (engine strings, docs: mod_fu_cs/README.md)
    HAND_PATCHES = {"sb2_strings.config.patch"}
    leftover = [os.path.join(b, n) for b, _, ns in os.walk(fu_cs) for n in ns if n.endswith(".patch") and n not in HAND_PATCHES]
    if leftover:
        fail("table build left %d .patch files (e.g. %s); the package must be the onLoad variant"
             % (len(leftover), leftover[0]))
    return "OpenStarbound onLoad (table) build, drafts included, %d data files" % len(data)


def build_opensb_pak(fork_repo, fork_ref, engine_dir, work_dir):
    """opensb.pak from the fork's assets/opensb at fork_ref, packed with the fork's own asset_packer."""
    packer = os.path.join(engine_dir, "asset_packer.exe")
    if not os.path.isfile(packer):
        fail("%s missing; pass --opensb-pak <file> instead" % packer)
    src = os.path.join(work_dir, "fork_src")
    os.makedirs(src)
    tar = os.path.join(work_dir, "opensb.tar")
    git(fork_repo, "archive", "--format=tar", "-o", tar, fork_ref, "assets/opensb", "scripts/packing.config")
    with tarfile.open(tar) as t:
        if hasattr(tarfile, "data_filter"):
            t.extractall(src, filter="data")
        else:
            t.extractall(src)
    out = os.path.join(work_dir, "opensb.pak")
    run([packer, "-c", os.path.join(src, "scripts", "packing.config"), os.path.join(src, "assets", "opensb"), out],
        cwd=work_dir)
    if not os.path.isfile(out) or os.path.getsize(out) < 100_000:
        fail("asset_packer did not produce a plausible opensb.pak")
    return out


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    home = os.path.expanduser("~")
    ap.add_argument("--out", required=True, help="output directory for the zip")
    ap.add_argument("--engine-dir", default=os.path.join(home, "openstarbound", "dist"),
                    help="built fork binaries (starbound.exe, DLLs); default ~/openstarbound/dist")
    ap.add_argument("--fork-repo", default=os.path.join(home, "openstarbound"), help="fork git checkout")
    ap.add_argument("--fork-ref", default=DEFAULT_FORK_REF, help="fork commit the binaries were built from")
    ap.add_argument("--opensb-pak", help="use this opensb.pak instead of packing assets/opensb at --fork-ref")
    ap.add_argument("--no-server", action="store_true", help="leave out starbound_server.exe and START_SERVER.bat")
    ap.add_argument("--skip-tests", action="store_true", help="do not run the Lua / fu_i18n tests first")
    ap.add_argument("--allow-dirty", action="store_true", help="allow uncommitted changes in the mod repo")
    ap.add_argument("--dry-run", action="store_true", help="list what would be packed, write nothing")
    a = ap.parse_args(argv)
    server = not a.no_server

    for path, what in ((a.engine_dir, "--engine-dir"), (a.fork_repo, "--fork-repo")):
        if not os.path.isdir(path):
            fail("%s %s does not exist" % (what, path))
    if a.opensb_pak and not os.path.isfile(a.opensb_pak):
        fail("--opensb-pak %s does not exist" % a.opensb_pak)

    mod_sha = git(REPO, "rev-parse", "HEAD")
    mod_branch = git(REPO, "rev-parse", "--abbrev-ref", "HEAD")
    dirty = git(REPO, "status", "--porcelain", "--", "mod", "mod_history", "mod_fu_cs", "translations", "tools")
    if dirty and not a.allow_dirty:
        fail("mod repo has uncommitted changes (VERSION.txt would lie); commit or pass --allow-dirty:\n" + dirty)
    fork_sha = git(a.fork_repo, "rev-parse", a.fork_ref)
    fork_version = git(a.fork_repo, "show", "%s:scripts/sb2/version.txt" % a.fork_ref).strip()
    date = datetime.date.today()
    client = os.path.join(a.engine_dir, CLIENT_EXE)
    eng = engine_files(a.engine_dir, server)
    engine_info = {"client_sha256": sha256(client) if not a.dry_run else "(dry run)",
                   "client_mtime": datetime.datetime.fromtimestamp(os.path.getmtime(client)).strftime("%Y-%m-%d %H:%M")}
    name = package_name(date, mod_sha)
    out_zip = os.path.join(os.path.abspath(a.out), name)

    if a.dry_run:
        files = list(eng) + [(a.opensb_pak or "<packed from %s:assets/opensb>" % a.fork_ref, "engine/assets/opensb.pak")]
        for mod, rel in MODS.items():
            files += mod_files(os.path.join(REPO, rel), "mods/" + mod)
        files += [("<generated>", n) for n in generated_files("", server)]
        files.append(("<generated>", "mods/sb2_fu_cs/sb2_fu_cs_strings/translations*.json"))
        check_file_list(files)
        print("would write", out_zip)
        print("mod %s (%s), fork %s (%s)" % (mod_sha[:12], mod_branch, fork_sha[:12], a.fork_ref))
        for src, arc in sorted(files, key=lambda x: x[1]):
            size = os.path.getsize(src) if os.path.isfile(src) else 0
            print("  %-70s %10s" % (arc, size or ""))
        print("%d entries (mods listed from the repo before the table build)" % len(files))
        return 0

    if not a.skip_tests:
        run([sys.executable, "tools/run_lua_tests.py"])
        run([sys.executable, "tools/fu_i18n/test_fu_i18n.py"])
    os.makedirs(a.out, exist_ok=True)
    work = tempfile.mkdtemp(prefix="sb2_friends_")
    try:
        stage = os.path.join(work, "mods")
        os.makedirs(stage)
        fu_cs_info = stage_mods(stage)
        opensb = a.opensb_pak or build_opensb_pak(a.fork_repo, a.fork_ref, a.engine_dir, work)
        files = list(eng) + [(opensb, "engine/assets/opensb.pak")]
        for mod in MODS:
            files += mod_files(os.path.join(stage, mod), "mods/" + mod)
        version = version_text(date, mod_sha, mod_branch, fork_sha, a.fork_ref, fork_version,
                               engine_info, fu_cs_info, server)
        gen = generated_files(version, server)
        check_file_list(files + [("", n) for n in gen])
        tmp_zip = out_zip + ".part"
        with zipfile.ZipFile(tmp_zip, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
            for arc, data in gen.items():
                z.writestr(arc, data)
            for src, arc in files:
                z.write(src, arc)
        os.replace(tmp_zip, out_zip)
    finally:
        shutil.rmtree(work, ignore_errors=True)
    print("wrote %s (%.1f MB, %d files)" % (out_zip, os.path.getsize(out_zip) / 1e6, len(files) + len(gen)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
