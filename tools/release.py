#!/usr/bin/env python3
"""Build release packages: dist/sb2.pak and dist/sb2_fu_cs.pak (or zips).

  python3 tools/release.py [--include-draft] [--version X.Y.Z] [--starbound <dir>]

Steps:
 0. Check content compatibility with vanilla/FU (tools/check_content_compat.py --strict-lock,
    needs the unpacked trees, SB2_VANILLA_DIR / SB2_FU_DIR; not skippable).
 1. Run the Lua test suite and the fu_i18n smoke test (abort on failure).
 2. Generate mod_fu_cs/ patches from translations/fu_cs.json (only status "done"
    unless --include-draft).
 3. Stage mod/ and mod_fu_cs/ into dist/stage/<name>/ without dev files
    (tests, __pycache__, generated marker).
 4. Pack each with Starbound's asset_packer if the game is found, otherwise
    write dist/<name>.zip. Both forms work when dropped into mods/.

Workshop upload itself is manual (v1.0+ per roadmap); this only prepares the files.
"""
import argparse, json, os, shutil, subprocess, sys, zipfile

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(REPO, "tools"))
from local_dev import find_starbound  # noqa: E402

MODS = {"sb2": "mod", "sb2_history": "mod_history", "sb2_fu_cs": "mod_fu_cs"}
EXCLUDE_DIRS = {"tests", "__pycache__"}
EXCLUDE_FILES = {".generated_by_sb2_fu_i18n", ".generated_layout_patches", "README.md"}


def run(cmd, quiet=False):
    print("$", " ".join(cmd))
    if quiet:
        res = subprocess.run(cmd, cwd=REPO, capture_output=True, text=True)
        tail = "\n".join((res.stdout + res.stderr).strip().splitlines()[-3:])
        print("  " + tail.replace("\n", "\n  "))
        if res.returncode != 0:
            raise SystemExit(f"step failed: {' '.join(cmd)}")
    else:
        subprocess.check_call(cmd, cwd=REPO)


def find_packer(sb_dir):
    import platform
    sub, exe = {"Windows": ("win32", "asset_packer.exe"), "Darwin": ("osx", "asset_packer")}.get(
        platform.system(), ("linux", "asset_packer"))
    p = os.path.join(sb_dir, sub, exe)
    return p if os.path.exists(p) else None


def stage(src, dst, version):
    if os.path.exists(dst):
        shutil.rmtree(dst)
    shutil.copytree(src, dst, ignore=lambda d, names: [n for n in names if n in EXCLUDE_DIRS or n in EXCLUDE_FILES])
    meta_path = os.path.join(dst, "_metadata")
    if version and os.path.isfile(meta_path):
        meta = json.load(open(meta_path, encoding="utf-8"))
        meta["version"] = version
        json.dump(meta, open(meta_path, "w", encoding="utf-8"), ensure_ascii=False, indent=2)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--include-draft", action="store_true", help="include draft translations (test release)")
    ap.add_argument("--version", help="write this version into both _metadata files")
    ap.add_argument("--starbound", help="Starbound dir for asset_packer (auto-detected)")
    ap.add_argument("--skip-tests", action="store_true")
    a = ap.parse_args()

    # content compatibility (docs/content-v05.md 3): a mismatch with the unpacked FU refuses the build
    run([sys.executable, "tools/check_content_compat.py", "--strict-lock"])
    if not a.skip_tests:
        run([sys.executable, "tools/run_lua_tests.py"], quiet=True)
        run([sys.executable, "tools/fu_i18n/test_fu_i18n.py"], quiet=True)
        run([sys.executable, "tools/fu_i18n/test_check_overflow.py"], quiet=True)
    tables = ["translations/fu_cs.json"]
    for name in ("vanilla_cs.json", "arcana_cs.json", "elithian_cs.json", "sb2_cs.json"):
        if os.path.isfile(os.path.join(REPO, "translations", name)):
            tables.append("translations/" + name)
    cmd = [sys.executable, "tools/fu_i18n/build_patches.py", *tables, "mod_fu_cs"]
    if a.include_draft:
        cmd.append("--include-draft")
    run(cmd)

    dist = os.path.join(REPO, "dist")
    os.makedirs(dist, exist_ok=True)
    sb = find_starbound(a.starbound)
    packer = find_packer(sb) if sb else None
    for name, rel in MODS.items():
        staged = os.path.join(dist, "stage", name)
        stage(os.path.join(REPO, rel), staged, a.version)
        if packer:
            out = os.path.join(dist, name + ".pak")
            run([packer, staged, out])
        else:
            out = os.path.join(dist, name + ".zip")
            with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
                for dp, _, fns in os.walk(staged):
                    for fn in fns:
                        full = os.path.join(dp, fn)
                        z.write(full, os.path.join(name, os.path.relpath(full, staged)))
        print(f"built {out} ({os.path.getsize(out) // 1024} KB)")
    print("Done." + ("" if packer else "  (asset_packer not found: zips written; unzip into mods/)"))


if __name__ == "__main__":
    main()
