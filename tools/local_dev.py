#!/usr/bin/env python3
"""Local Starbound dev helper: install mods, read SB2 log lines, unpack FU, extract texts.

Runs on the machine where Starbound is installed (Windows / Linux / macOS).
Everything is driven from the repository checkout:

  python3 tools/local_dev.py where                     # show detected paths
  python3 tools/local_dev.py install [--copy]          # mod/ + prototypes + Czech FU translation into mods/
  python3 tools/local_dev.py install --no-fu-cs        # without the Czech FU translation
  python3 tools/local_dev.py install-fu-cs [--final]   # only the translation (rebuild patches, link mod_fu_cs/)
  python3 tools/local_dev.py uninstall                 # remove everything this tool installed
  python3 tools/local_dev.py log [--all]               # print [SB2...] lines from starbound.log
  python3 tools/local_dev.py unpack-fu [<out_dir>]     # asset_unpacker on FU contents.pak
  python3 tools/local_dev.py extract-fu [<out_dir>]    # run fu_i18n extractor on unpacked FU
  python3 tools/local_dev.py unpack-vanilla [<out_dir>]   # asset_unpacker on assets/packed.pak
  python3 tools/local_dev.py extract-vanilla [<out_dir>]  # base game texts -> translations/vanilla_cs.json

Override detection with --starbound <dir> or env SB2_STARBOUND_DIR.
Symlinks are preferred (edit in repo, restart game); --copy copies instead
(needed when the mods/ drive does not allow symlinks, e.g. some Windows setups).
"""
import argparse
import os
import platform
import re
import shutil
import subprocess
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FU_WORKSHOP_ID = "729480149"
STARBOUND_APP_ID = "211820"

# name in mods/ -> path in repo
INSTALL_SET = {
    "sb2": "mod",
    "sb2_q1_q2_storage_test": os.path.join("prototypes", "q1_q2_storage_test"),
    "sb2_q3_merchant_price_test": os.path.join("prototypes", "q3_merchant_price_test"),
}
FU_CS_SET = {"sb2_fu_cs": "mod_fu_cs"}
MARKER = ".installed_by_sb2_local_dev"


def candidate_starbound_dirs():
    home = os.path.expanduser("~")
    system = platform.system()
    cands = []
    if system == "Windows":
        for drive in "CDEFG":
            cands.append(f"{drive}:\\Program Files (x86)\\Steam\\steamapps\\common\\Starbound")
            cands.append(f"{drive}:\\SteamLibrary\\steamapps\\common\\Starbound")
            cands.append(f"{drive}:\\Steam\\steamapps\\common\\Starbound")
            cands.append(f"{drive}:\\GOG Games\\Starbound")
    elif system == "Darwin":
        cands.append(os.path.join(home, "Library/Application Support/Steam/steamapps/common/Starbound"))
    else:
        cands += [
            os.path.join(home, ".local/share/Steam/steamapps/common/Starbound"),
            os.path.join(home, ".steam/steam/steamapps/common/Starbound"),
            os.path.join(home, ".var/app/com.valvesoftware.Steam/.local/share/Steam/steamapps/common/Starbound"),
            os.path.join(home, "GOG Games/Starbound/game"),
        ]
    return cands


def find_starbound(explicit):
    if explicit:
        return os.path.abspath(explicit)
    env = os.environ.get("SB2_STARBOUND_DIR")
    if env:
        return os.path.abspath(env)
    for c in candidate_starbound_dirs():
        if os.path.isdir(os.path.join(c, "assets")) or os.path.isfile(os.path.join(c, "assets", "packed.pak")):
            return c
    return None


def steamapps_dir(sb_dir):
    # <steamapps>/common/Starbound -> <steamapps>
    parent = os.path.dirname(os.path.dirname(sb_dir))
    return parent if os.path.basename(parent) == "steamapps" else None


def find_fu_pak(sb_dir):
    local = os.path.join(sb_dir, "mods", "FrackinUniverse")
    for p in (os.path.join(local, "contents.pak"), local + ".pak"):
        if os.path.exists(p):
            return p
    if os.path.isdir(local) and os.path.isfile(os.path.join(local, "_metadata")):
        return local  # already unpacked (git clone of FU)
    sa = steamapps_dir(sb_dir)
    if sa:
        p = os.path.join(sa, "workshop", "content", STARBOUND_APP_ID, FU_WORKSHOP_ID, "contents.pak")
        if os.path.exists(p):
            return p
    return None


def find_unpacker(sb_dir):
    names = {"Windows": ("win32", "asset_unpacker.exe"),
             "Darwin": ("osx", "asset_unpacker"),
             "Linux": ("linux", "asset_unpacker")}
    sub, exe = names.get(platform.system(), ("linux", "asset_unpacker"))
    p = os.path.join(sb_dir, sub, exe)
    return p if os.path.exists(p) else None


def log_path(sb_dir):
    return os.path.join(sb_dir, "storage", "starbound.log")


def mods_dir(sb_dir):
    return os.path.join(sb_dir, "mods")


def paths(args):
    sb = find_starbound(args.starbound)
    if not sb:
        sys.exit("Starbound not found. Pass --starbound <dir> or set SB2_STARBOUND_DIR.")
    return sb


def cmd_where(args):
    sb = paths(args)
    print("Starbound:     ", sb)
    print("mods/:         ", mods_dir(sb), "(exists)" if os.path.isdir(mods_dir(sb)) else "(missing)")
    print("log:           ", log_path(sb), "(exists)" if os.path.exists(log_path(sb)) else "(missing)")
    print("asset_unpacker:", find_unpacker(sb) or "NOT FOUND")
    print("FU:            ", find_fu_pak(sb) or "NOT FOUND (install Frackin' Universe from Workshop or clone it into mods/FrackinUniverse)")
    md = mods_dir(sb)
    if os.path.isdir(md):
        ours = [n for n in sorted(os.listdir(md)) if n.startswith("sb2")]
        print("installed sb2*: ", ", ".join(ours) if ours else "none")


def _install_one(md, name, rel, copy):
    src = os.path.join(REPO, rel)
    dst = os.path.join(md, name)
    if not os.path.isdir(src):
        print(f"  skip {name}: {src} missing")
        return
    if os.path.lexists(dst):
        _remove(dst)
    if copy:
        shutil.copytree(src, dst)
        open(os.path.join(dst, MARKER), "w").write(rel + "\n")
        print(f"  copied  {name} <- {rel}")
    else:
        try:
            os.symlink(src, dst, target_is_directory=True)
            print(f"  linked  {name} -> {src}")
        except OSError as e:
            print(f"  symlink failed ({e}); copying instead")
            shutil.copytree(src, dst)
            open(os.path.join(dst, MARKER), "w").write(rel + "\n")
            print(f"  copied  {name} <- {rel}")


def _remove(dst):
    if os.path.islink(dst):
        os.unlink(dst)
    elif os.path.isdir(dst):
        shutil.rmtree(dst)


# Optional tables after fu_cs.json. Mod tables leave out files FU or the base game also
# ship (extract with --skip-files-in), so their keys do not collide with the others.
EXTRA_TABLES = ("vanilla_cs.json", "arcana_cs.json", "elithian_cs.json")


def _build_fu_cs(final=False):
    """Generate mod_fu_cs/ patches from translations/fu_cs.json (+ the optional tables in
    EXTRA_TABLES: base game and supported Workshop mods, if present).
    Returns False if there is no FU table."""
    table = os.path.join(REPO, "translations", "fu_cs.json")
    if not os.path.isfile(table):
        return False
    tables = [table]  # FU first: on the same key its text wins
    for name in EXTRA_TABLES:
        extra = os.path.join(REPO, "translations", name)
        if os.path.isfile(extra):
            tables.append(extra)
    cmd = [sys.executable, os.path.join(REPO, "tools", "fu_i18n", "build_patches.py"), *tables, os.path.join(REPO, "mod_fu_cs")]
    if not final:
        cmd.append("--include-draft")
    print(" ".join(cmd))
    subprocess.check_call(cmd)
    return True


def cmd_install(args, install_set=INSTALL_SET):
    sb = paths(args)
    md = mods_dir(sb)
    os.makedirs(md, exist_ok=True)
    print(f"Installing into {md}")
    for name, rel in install_set.items():
        _install_one(md, name, rel, args.copy)
    if install_set is INSTALL_SET and not getattr(args, "no_fu_cs", False):
        if _build_fu_cs(getattr(args, "final", False)):
            for name, rel in FU_CS_SET.items():
                _install_one(md, name, rel, args.copy)
        else:
            print("  (translations/fu_cs.json missing, Czech FU translation not installed)")
    print("Done. Restart Starbound, then: python3 tools/local_dev.py log")


def cmd_install_fu_cs(args):
    """Only the Czech FU translation: generate patches (drafts included unless --final), link mod_fu_cs/."""
    if not _build_fu_cs(args.final):
        sys.exit("translations/fu_cs.json missing; run extract-fu first.")
    cmd_install(args, FU_CS_SET)


def cmd_uninstall(args):
    sb = paths(args)
    md = mods_dir(sb)
    for name in list(INSTALL_SET) + list(FU_CS_SET):
        dst = os.path.join(md, name)
        if os.path.islink(dst) or (os.path.isdir(dst) and os.path.exists(os.path.join(dst, MARKER))):
            _remove(dst)
            print(f"  removed {name}")
        elif os.path.exists(dst):
            print(f"  kept    {name} (not installed by this tool)")
    print("Done.")


SB2_LINE = re.compile(r"\[SB2|sb2_|Error.*sb2|Exception.*sb2", re.IGNORECASE)


def cmd_log(args):
    sb = paths(args)
    lp = log_path(sb)
    if not os.path.exists(lp):
        sys.exit(f"Log not found: {lp} (start the game once)")
    with open(lp, encoding="utf-8", errors="replace") as f:
        lines = f.readlines()
    hits = lines if args.all else [l for l in lines if SB2_LINE.search(l)]
    sys.stdout.write("".join(hits) if hits else "(no [SB2 lines in log)\n")
    if not args.all:
        q = {"Q1": 0, "Q2": 0, "Q3": 0}
        for l in hits:
            for k in q:
                if f"[SB2_TEST_{k}]" in l:
                    q[k] += 1
        print(f"\n-- summary: SB2 lines={len(hits)} Q1={q['Q1']} Q2={q['Q2']} Q3={q['Q3']} "
              f"errors={sum(1 for l in hits if 'error' in l.lower() or 'exception' in l.lower())}")
        print("Send this output back (redact nothing, it has no personal data beyond the install path).")


def cmd_unpack_fu(args):
    sb = paths(args)
    pak = find_fu_pak(sb)
    if not pak:
        sys.exit("FU not found. Install Frackin' Universe via Steam Workshop or clone it into mods/FrackinUniverse.")
    out = os.path.abspath(args.out or os.path.join(REPO, "..", "fu_unpacked"))
    if os.path.isdir(pak):
        print(f"FU is already unpacked at {pak}; use it directly:\n  python3 tools/local_dev.py extract-fu {pak}")
        return
    unpacker = find_unpacker(sb)
    if not unpacker:
        sys.exit("asset_unpacker not found next to the game (win32/, linux/ or osx/ folder).")
    os.makedirs(out, exist_ok=True)
    print(f"Unpacking {pak}\n      -> {out}\n(this takes a minute or two)")
    subprocess.check_call([unpacker, pak, out])
    print("Done. Next:\n  python3 tools/local_dev.py extract-fu", out)


def cmd_extract_fu(args):
    src = os.path.abspath(args.out or os.path.join(REPO, "..", "fu_unpacked"))
    if not os.path.isfile(os.path.join(src, "_metadata")):
        sys.exit(f"{src} does not look like unpacked FU (no _metadata). Run unpack-fu first.")
    version = "unknown"
    try:
        import json
        meta = json.load(open(os.path.join(src, "_metadata"), encoding="utf-8"))
        version = meta.get("version", version)
    except Exception as e:  # lenient: metadata may have comments
        print(f"(could not read FU version: {e})")
    table = os.path.join(REPO, "translations", "fu_cs.json")
    os.makedirs(os.path.dirname(table), exist_ok=True)
    cmd = [sys.executable, os.path.join(REPO, "tools", "fu_i18n", "extract_strings.py"),
           src, table, "--source", f"FrackinUniverse@{version}"]
    print(" ".join(cmd))
    subprocess.check_call(cmd)
    print(f"\nTable written: {table}\nCommit it (git add translations/fu_cs.json) or send it back.")


def cmd_unpack_vanilla(args):
    sb = paths(args)
    pak = os.path.join(sb, "assets", "packed.pak")
    if not os.path.isfile(pak):
        sys.exit(f"Base game assets not found: {pak}")
    unpacker = find_unpacker(sb)
    if not unpacker:
        sys.exit("asset_unpacker not found next to the game (win32/, linux/ or osx/ folder).")
    out = os.path.abspath(args.out or os.path.join(REPO, "..", "sb_vanilla_unpacked"))
    os.makedirs(out, exist_ok=True)
    print(f"Unpacking {pak}\n      -> {out}\n(this takes a minute or two)")
    subprocess.check_call([unpacker, pak, out])
    print("Done. Next:\n  python3 tools/local_dev.py extract-vanilla", out)


def cmd_extract_vanilla(args):
    """Base game texts into translations/vanilla_cs.json, without assets FU replaces whole
    (their FU version is already in fu_cs.json)."""
    src = os.path.abspath(args.out or os.path.join(REPO, "..", "sb_vanilla_unpacked"))
    if not os.path.isdir(os.path.join(src, "items")):
        sys.exit(f"{src} does not look like unpacked base game assets. Run unpack-vanilla first.")
    fu = os.path.abspath(args.fu or os.path.join(REPO, "..", "fu_unpacked"))
    if not os.path.isfile(os.path.join(fu, "_metadata")):
        sys.exit(f"Unpacked FU not found at {fu} (needed to skip files FU replaces). Run unpack-fu or pass --fu.")
    table = os.path.join(REPO, "translations", "vanilla_cs.json")
    cmd = [sys.executable, os.path.join(REPO, "tools", "fu_i18n", "extract_strings.py"),
           src, table, "--source", "Starbound@vanilla", "--skip-files-in", fu]
    print(" ".join(cmd))
    subprocess.check_call(cmd)
    print(f"\nTable written: {table}\nCommit it (git add translations/vanilla_cs.json).")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--starbound", help="Starbound install dir (auto-detected if omitted)")
    sub = ap.add_subparsers(dest="cmd", required=True)
    sub.add_parser("where").set_defaults(fn=cmd_where)
    p = sub.add_parser("install"); p.add_argument("--copy", action="store_true")
    p.add_argument("--no-fu-cs", dest="no_fu_cs", action="store_true", help="skip the Czech FU translation")
    p.add_argument("--final", action="store_true", help="translation: only entries with status done"); p.set_defaults(fn=cmd_install)
    p = sub.add_parser("install-fu-cs"); p.add_argument("--copy", action="store_true")
    p.add_argument("--final", action="store_true", help="only entries with status done (no drafts)"); p.set_defaults(fn=cmd_install_fu_cs)
    sub.add_parser("uninstall").set_defaults(fn=cmd_uninstall)
    p = sub.add_parser("log"); p.add_argument("--all", action="store_true"); p.set_defaults(fn=cmd_log)
    p = sub.add_parser("unpack-fu"); p.add_argument("out", nargs="?"); p.set_defaults(fn=cmd_unpack_fu)
    p = sub.add_parser("extract-fu"); p.add_argument("out", nargs="?"); p.set_defaults(fn=cmd_extract_fu)
    p = sub.add_parser("unpack-vanilla"); p.add_argument("out", nargs="?"); p.set_defaults(fn=cmd_unpack_vanilla)
    p = sub.add_parser("extract-vanilla"); p.add_argument("out", nargs="?")
    p.add_argument("--fu", help="unpacked FU dir (default ../fu_unpacked)"); p.set_defaults(fn=cmd_extract_vanilla)
    args = ap.parse_args()
    args.fn(args)


if __name__ == "__main__":
    main()
