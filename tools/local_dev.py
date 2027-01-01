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
  python3 tools/local_dev.py results [--log <file>] [--since <time>|all] [--json] [--out <dir>] [--force]
                                                       # checklist blocks PASS/FAIL/NOT RUN + M0/M3 -> prototypes/results/
  python3 tools/local_dev.py unpack-fu [<out_dir>]     # asset_unpacker on FU contents.pak
  python3 tools/local_dev.py extract-fu [<out_dir>]    # run fu_i18n extractor on unpacked FU
  python3 tools/local_dev.py unpack-vanilla [<out_dir>]   # asset_unpacker on assets/packed.pak
  python3 tools/local_dev.py extract-vanilla [<out_dir>]  # base game texts -> translations/vanilla_cs.json

Override detection with --starbound <dir> or env SB2_STARBOUND_DIR.
Symlinks are preferred (edit in repo, restart game); --copy copies instead
(needed when the mods/ drive does not allow symlinks, e.g. some Windows setups).
"""
import argparse
import datetime
import json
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
    "sb2_history": "mod_history",  # own 4 MiB mod storage for the event log (docs/event-log.md 5)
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
EXTRA_TABLES = ("vanilla_cs.json", "arcana_cs.json", "elithian_cs.json", "sb2_cs.json")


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
                if f"[SB2_TEST_{k}]" in l or f"[SB2_TEST_{k}_" in l:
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
    vanilla = os.path.join(REPO, "..", "sb_vanilla_unpacked")
    if os.path.isdir(vanilla):   # addresses the threats FU appends to quest pools
        cmd += ["--base-assets", os.path.abspath(vanilla)]
    else:
        print("(no ../sb_vanilla_unpacked: FU quest pool names are left out; run unpack-vanilla)")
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


# ---------------------------------------------------------------------------
# results: starbound.log -> prototypes/results/m0_m3_results.{md,json}
# Pure functions (no game needed): tools/test_collect_results.py tests them on synthetic logs.
# ---------------------------------------------------------------------------
RESULTS_SCHEMA_VERSION = 1
ST_PASS, ST_FAIL, ST_NOT_RUN, ST_REVIEW = "PASS", "FAIL", "NOT RUN", "NEEDS REVIEW"
SB2_TAG_RE = re.compile(r"\[(SB2[A-Z0-9_]*)\] ?(.*)$")
SB2_ERROR_RE = re.compile(r"sb2_|/objects/sb2|sb2_fu_cs|Failed to find callback", re.IGNORECASE)
EXCERPT_MAX = 240          # one excerpt line in md/json (the LOGTRUNC probe line has 10 KB)
ERROR_CONTEXT_LINES = 4    # continuation lines (stack trace) kept after an [Error] line
Q1_SWEEP_SIZES = [1, 10, 50, 100, 250, 500, 1024, 5120]   # SIZE_SWEEP_KB in sb2_test_world_property.lua
Q1_ROW_RE = re.compile(r"^\s*(\d+) KB -> write: (.*?) \| read: (.*?) \| integrity: (.*)$")
Q3_OPEN_RE = re.compile(r"^open #(\d+): (\w+) base=(\d+) -> price=(\d+)")
M3_SEED_RE = re.compile(r"demo state seeded for (.+?) \((\d+) items\)")
M3_EXPECTED_SEED_ITEMS = 3   # docs/tasks/local-agent-m0-m3.md section 3.5 ("Seed demo vytvorilo 3 riadky")


def rotated_logs(path):
    """[path, path.1, path.2, ...] newest first (the game rotates starbound.log -> .1 -> .2).
    Only numeric suffixes; starbound.log.before-sb2 is ignored."""
    base = os.path.abspath(path)
    d, name = os.path.split(base)
    found = []
    for f in os.listdir(d):
        m = re.fullmatch(re.escape(name) + r"\.(\d+)", f)
        if m:
            found.append((int(m.group(1)), os.path.join(d, f)))
    found.sort()
    return [base] + [p for _, p in found]


def load_log_records(files_newest_first):
    """Reads the files oldest -> newest (chronological). Returns (records, sources).
    Record: file, line, raw, tag (SB2... or None), msg, error (bool), context (list of str).
    Only lines that carry an SB2 tag or are SB2-related [Error] lines are kept."""
    recs, sources = [], []
    for path in reversed(files_newest_first):
        with open(path, encoding="utf-8", errors="replace") as f:
            lines = [l.rstrip("\r") for l in f.read().split("\n")]
        kept = 0
        for i, raw in enumerate(lines):
            m = SB2_TAG_RE.search(raw)
            is_err = "[Error]" in raw and bool(SB2_ERROR_RE.search(raw) or (m and m.group(1) == "SB2"))
            if not m and not is_err:
                continue
            rec = {"file": os.path.basename(path), "line": i + 1, "raw": raw,
                   "tag": m.group(1) if m else None, "msg": m.group(2) if m else raw,
                   "error": is_err, "context": []}
            if is_err:
                for nxt in lines[i + 1:i + 1 + ERROR_CONTEXT_LINES]:
                    if not nxt.strip() or nxt.startswith("["):
                        break
                    rec["context"].append(nxt)
            recs.append(rec)
            kept += 1
        sources.append({"path": path, "lines": len(lines), "sb2_lines": kept})
    return recs, sources


def _tag(recs, tag):
    return [r for r in recs if r["tag"] == tag]


def _last_run(trecs, start_pred, end_pred, stop_pred=None):
    """Last test run in chronological records: from the last start marker to the end marker
    (inclusive), or to a stop marker (exclusive) / end of records. Returns (segment, run_count)."""
    starts = [i for i, r in enumerate(trecs) if start_pred(r["msg"])]
    if not starts:
        return [], 0
    seg = []
    for r in trecs[starts[-1]:]:
        if seg and stop_pred and stop_pred(r["msg"]):
            break
        seg.append(r)
        if end_pred(r["msg"]):
            break
    return seg, len(starts)


def _find(recs, pred):
    return [r for r in recs if pred(r["msg"])]


def _step(sid, title, status, finding, criterion, source, recs=None):
    return {"id": sid, "title": title, "status": status, "finding": finding,
            "criterion": criterion, "criterion_source": source, "lines": list(recs or [])}


def _manual(sid, title, what, source):
    return _step(sid, title, ST_REVIEW, "manuálne: " + what + " (nie je v logu)",
                 "zrakový test, log ho nevie rozhodnúť", source)


# ---- Q1 size sweep ---------------------------------------------------------
def _eval_q1_size(recs):
    src = "prototypes/q1_q2_storage_test/README.md sekcie 4 (krok 3), 5, 6, 8"
    q1 = _tag(recs, "SB2_TEST_Q1")
    seg, runs = _last_run(q1, lambda m: "world.setProperty size sweep" in m, lambda m: "runSizeTest COMPLETE" in m)
    note = " (v logu %d behov, použitý posledný)" % runs if runs > 1 else ""
    steps = []

    # --- sweep rows
    rows = {}
    for r in seg:
        m = Q1_ROW_RE.match(r["msg"])
        if m:
            ok = m.group(2) == "OK" and m.group(3) == "OK" and m.group(4) == "PASS"
            rows[int(m.group(1))] = (ok, r)
    row_recs = [rows[s][1] for s in Q1_SWEEP_SIZES if s in rows]
    limit_recs = _find(seg, lambda m: m.startswith("LIMIT DETECTED"))
    crit = ("všetkých %d riadkov sweepu + 'runSizeTest COMPLETE'; limit = prvá veľkosť bez write OK / read OK / "
            "integrity PASS; interpretácia podľa tabuľky v README sekcii 8 (limit < 50 KB vs >= 50 KB)" % len(Q1_SWEEP_SIZES))
    t = "Q1 size sweep world.setProperty"
    if not seg:
        steps.append(_step("q1.sweep", t, ST_NOT_RUN, "žiadne riadky size sweepu v logu", crit, src))
    else:
        complete = any("runSizeTest COMPLETE" in r["msg"] for r in seg)
        missing = [s for s in Q1_SWEEP_SIZES if s not in rows]
        if not complete or missing:
            why = []
            if missing:
                why.append("chýbajú riadky pre KB: " + ", ".join(map(str, missing)))
            if not complete:
                why.append("chýba 'runSizeTest COMPLETE' (beh sa prerušil)")
            steps.append(_step("q1.sweep", t, ST_FAIL, "; ".join(why) + note, crit, src, row_recs + limit_recs))
        else:
            oks = [rows[s][0] for s in Q1_SWEEP_SIZES]
            first_fail = next((i for i, o in enumerate(oks) if not o), None)
            if first_fail == 0:
                steps.append(_step("q1.sweep", t, ST_REVIEW,
                                   "zlyhal už 1 KB (limit pod 1 KB), README to nedefinuje" + note, crit, src, row_recs + limit_recs))
            elif first_fail is not None and any(oks[first_fail:]):
                steps.append(_step("q1.sweep", t, ST_REVIEW,
                                   "nemonotónny výsledok (po zlyhaní nasleduje úspech), surové hodnoty v riadkoch" + note,
                                   crit, src, row_recs + limit_recs))
            else:
                if first_fail is None:
                    finding = "bez limitu do %d KB; README: >= 50 KB, 13 KB stav stanice sa zmestí" % Q1_SWEEP_SIZES[-1]
                else:
                    last_pass, first_bad = Q1_SWEEP_SIZES[first_fail - 1], Q1_SWEEP_SIZES[first_fail]
                    interp = ("limit < 50 KB: stav stanice treba deliť na viac kľúčov" if first_bad <= 50
                              else "limit >= 50 KB: 13 KB stav stanice sa zmestí")
                    finding = "limit medzi %d KB (ešte OK) a %d KB (zlyhalo); README: %s" % (last_pass, first_bad, interp)
                steps.append(_step("q1.sweep", t, ST_PASS, finding + note, crit, src, row_recs + limit_recs))

    # --- nil behavior
    nil = _find(seg, lambda m: m.startswith("NIL_BEHAVIOR:"))
    crit = "'NIL_BEHAVIOR: delete OK (key removed)'; iné výsledky README nehodnotí, takže ich nechávame na posúdenie"
    t = "Q1 world.setProperty(key, nil) maže kľúč"
    if not nil:
        steps.append(_step("q1.nil_behavior", t, ST_NOT_RUN, "žiadny riadok NIL_BEHAVIOR", crit, src))
    elif "delete OK" in nil[-1]["msg"]:
        steps.append(_step("q1.nil_behavior", t, ST_PASS, nil[-1]["msg"], crit, src, nil))
    else:
        steps.append(_step("q1.nil_behavior", t, ST_REVIEW, nil[-1]["msg"], crit, src, nil))

    # --- log truncation probe: measured length of the probe line vs the 'expected line length' line
    crit = ("README sekcia 5: dĺžka riadku LOGTRUNC_PROBE (od '[SB2_TEST_Q1]') == 'expected line length', "
            "kratší = log je skracovaný; riadok end-marker musí existovať")
    t = "Q1 skracovanie dlhých riadkov v logu"
    probe_tag = "[SB2_TEST_Q1] LOGTRUNC_PROBE: "
    probe = [r for r in seg if r["msg"].startswith("LOGTRUNC_PROBE: ")
             and "end-marker" not in r["msg"] and "expected line length" not in r["msg"] and probe_tag in r["raw"]
             and "itself errored" not in r["msg"]]
    marker = _find(seg, lambda m: m.startswith("LOGTRUNC_PROBE: end-marker"))
    expected = _find(seg, lambda m: m.startswith("LOGTRUNC_PROBE: expected line length"))
    errored = _find(seg, lambda m: m.startswith("LOGTRUNC_PROBE: sb.logInfo itself errored"))
    if not probe and not errored:
        steps.append(_step("q1.logtrunc", t, ST_NOT_RUN, "žiadny riadok LOGTRUNC_PROBE", crit, src))
    elif errored:
        steps.append(_step("q1.logtrunc", t, ST_FAIL, errored[-1]["msg"], crit, src, errored))
    else:
        pr = probe[-1]
        measured = len(pr["raw"][pr["raw"].index(probe_tag):])
        exp_m = re.search(r"expected line length.*?=\s*(\d+)", expected[-1]["msg"]) if expected else None
        shown = probe + marker + expected
        if not exp_m:
            steps.append(_step("q1.logtrunc", t, ST_REVIEW,
                               "namerané %d znakov, chýba riadok 'expected line length'" % measured, crit, src, shown))
        else:
            want = int(exp_m.group(1))
            if measured < want:
                steps.append(_step("q1.logtrunc", t, ST_FAIL,
                                   "riadok skrátený: %d z %d znakov (log skracuje dlhé riadky)" % (measured, want), crit, src, shown))
            elif measured > want:
                steps.append(_step("q1.logtrunc", t, ST_REVIEW,
                                   "riadok dlhší než očakávaný: %d vs %d (zrejme iný prefix v logu)" % (measured, want), crit, src, shown))
            elif not marker:
                steps.append(_step("q1.logtrunc", t, ST_FAIL,
                                   "dĺžka sedí (%d), ale chýba riadok end-marker" % measured, crit, src, shown))
            else:
                steps.append(_step("q1.logtrunc", t, ST_PASS,
                                   "riadok nie je skrátený: %d znakov = očakávaných" % measured, crit, src, shown))
    return steps


# ---- Q1 cross-world marker ---------------------------------------------------
def _eval_q1_xworld(recs):
    src = "prototypes/q1_q2_storage_test/README.md sekcia 4 (krok 4); sb2_test_world_property.lua crossWorldStep1..4"
    xw = _tag(recs, "SB2_TEST_Q1_XW")
    steps = []
    titles = {1: "krok 1: zápis markera na svete A", 2: "krok 2: čítanie markera na svete B",
              3: "krok 3: prepis markera na svete B", 4: "krok 4: čítanie markera späť na svete A"}
    found = {}
    for n in (1, 2, 3, 4):
        rx = re.compile(r"^Step %d (DONE|FAILED|READ ERROR|value on world [AB]:)" % n)
        hits = [r for r in xw if rx.match(r["msg"])]
        crit = "riadok 'Step %d DONE' (resp. 'value on world ...' pri čítaní); FAILED / READ ERROR = FAIL" % n
        t = "Q1 cross-world " + titles[n]
        if not hits:
            steps.append(_step("q1xw.step%d" % n, t, ST_NOT_RUN, "žiadny riadok Step %d" % n, crit, src))
            continue
        last = hits[-1]
        found[n] = last
        bad = last["msg"].startswith("Step %d FAILED" % n) or "READ ERROR" in last["msg"]
        steps.append(_step("q1xw.step%d" % n, t, ST_FAIL if bad else ST_PASS, last["msg"], crit, src, hits))

    crit = ("README krok 4: posledný riadok 'WORLD_PROPERTY_SCOPE: per-world | universe | undefined'; per-world/universe = rozhodnuté, "
            "undefined = na posúdenie; krok 2 (PRELIMINARY) musí byť konzistentný s verdiktom")
    t = "Q1 cross-world: scope world.setProperty"
    verdicts = _find(xw, lambda m: m.startswith("WORLD_PROPERTY_SCOPE:"))
    prelim = _find(xw, lambda m: m.startswith("PRELIMINARY:"))
    wtypes = _find(xw, lambda m: m.startswith("Current world type:"))
    shown = verdicts + prelim + wtypes
    if not verdicts:
        if xw:
            finding = "krok 4 (verdikt) sa nespustil, kroky v logu: " + (", ".join(str(n) for n in sorted(found)) or "žiadne")
            steps.append(_step("q1xw.scope", t, ST_REVIEW, finding, crit, src, shown))
        else:
            steps.append(_step("q1xw.scope", t, ST_NOT_RUN, "žiadne XW riadky", crit, src))
    else:
        v = verdicts[-1]["msg"].split(":", 1)[1].strip()
        scope = v.split()[0] if v else ""
        visible = bool(prelim) and "value visible" in prelim[-1]["msg"]
        nil_b = bool(prelim) and "nil on world B" in prelim[-1]["msg"]
        if scope not in ("per-world", "universe"):
            steps.append(_step("q1xw.scope", t, ST_REVIEW, "verdikt: " + v, crit, src, shown))
        elif (scope == "per-world" and visible) or (scope == "universe" and nil_b):
            steps.append(_step("q1xw.scope", t, ST_REVIEW,
                               "verdikt %s, ale krok 2 hovorí opak (%s); možno ten istý svet" % (scope, prelim[-1]["msg"]), crit, src, shown))
        else:
            steps.append(_step("q1xw.scope", t, ST_PASS, "scope: " + scope, crit, src, shown))
    return steps

# ---- Q1d OpenStarbound mod storage (E0) ------------------------------------------
Q1D_ROW_RE = re.compile(r"^\s*(\d+) KB -> write: (.*?) \| read: (.*?) \| integrity: (.*)$")


def _eval_q1d(recs):
    src = "docs/tasks/local-agent-openstarbound.md časť B; sb2_test_mod_storage.lua runQ1d"
    q = _tag(recs, "SB2_TEST_Q1D")
    steps = []
    avail = _find(q, lambda m: m.startswith("AVAILABLE:"))
    t = "Q1d AVAILABLE: root.setModStorage existuje"
    crit = "riadok 'AVAILABLE: yes' (OpenStarbound); 'AVAILABLE: no' = vanilla, ostatné kroky sa nespúšťajú"
    if not avail:
        return [_step("q1d.available", t, ST_NOT_RUN, "žiadny riadok AVAILABLE (tlačidlo [9] nespustené)", crit, src)]
    yes = [r for r in avail if r["msg"].startswith("AVAILABLE: yes")]
    if not yes:
        return [_step("q1d.available", t, ST_REVIEW, "vanilla engine: " + avail[-1]["msg"], crit, src, avail[-1:])]
    steps.append(_step("q1d.available", t, ST_PASS, "OpenStarbound mod storage je dostupné", crit, src, yes[-1:]))

    writes = _find(q, lambda m: m.startswith("WRITE:"))
    t = "Q1d zápis a čítanie markera na svete A"
    crit = "riadok 'WRITE: PASS'"
    if not writes:
        steps.append(_step("q1d.write", t, ST_NOT_RUN, "žiadny riadok WRITE", crit, src))
    else:
        w = writes[-1]
        steps.append(_step("q1d.write", t, ST_PASS if w["msg"].startswith("WRITE: PASS") else ST_FAIL, w["msg"], crit, src, [w]))

    limits = _find(q, lambda m: m.startswith("LIMIT:"))
    t = "Q1d LIMIT: veľkosť dát na mod"
    crit = ("riadok 'LIMIT: ...'; dokumentácia OSB: 4 MiB serializovaných dát na mod "
            "(prvá chyba medzi 4000 a 4200 KB je v súlade); limit pod 1 MB = FAIL")
    if not limits:
        steps.append(_step("q1d.limit", t, ST_NOT_RUN, "žiadny riadok LIMIT", crit, src))
    else:
        l = limits[-1]
        m = re.search(r"last ok (\d+) KB, first fail (\d+) KB", l["msg"])
        rows = [r for r in q if Q1D_ROW_RE.match(r["msg"])]
        bad_integrity = [r for r in rows if "integrity: FAIL" in r["msg"]]
        if bad_integrity:
            steps.append(_step("q1d.limit", t, ST_FAIL, "integrita zlyhala: " + bad_integrity[-1]["msg"], crit, src, bad_integrity))
        elif m and int(m.group(1)) < 1024:
            steps.append(_step("q1d.limit", t, ST_FAIL, "limit pod 1 MB: " + l["msg"], crit, src, [l]))
        elif m:
            steps.append(_step("q1d.limit", t, ST_PASS, "limit medzi %s a %s KB" % (m.group(1), m.group(2)), crit, src, [l]))
        else:
            steps.append(_step("q1d.limit", t, ST_PASS, l["msg"], crit, src, [l]))

    scopes = _find(q, lambda m: m.startswith("SCOPE:"))
    t = "Q1d SCOPE: marker zo sveta A čitateľný na svete B"
    crit = "riadok 'SCOPE: SHARED' = universe scope na serveri; 'SCOPE: NOT_SHARED' = FAIL"
    if not scopes:
        steps.append(_step("q1d.scope", t, ST_NOT_RUN, "žiadny riadok SCOPE (po warpe sa [9] nestlačilo)", crit, src))
    else:
        sc = scopes[-1]
        steps.append(_step("q1d.scope", t, ST_PASS if sc["msg"].startswith("SCOPE: SHARED") else ST_FAIL, sc["msg"], crit, src, [sc]))

    reloads = _find(q, lambda m: m.startswith("RELOAD:"))
    restarts = _find(q, lambda m: m.startswith("RESTART_DETECTED:"))
    t = "Q1d RELOAD: dáta prežijú reštart hry"
    crit = ("riadok 'RELOAD: CONFIRMED' po úplnom reštarte hry; 'LOST' = FAIL; "
            "RESTART_DETECTED iné ako 'yes' = na posúdenie (možno bez reštartu)")
    if not reloads:
        steps.append(_step("q1d.reload", t, ST_NOT_RUN, "žiadny riadok RELOAD (po reštarte sa [9] nestlačilo)", crit, src))
    else:
        rl = reloads[-1]
        shown = restarts[-1:] + [rl]
        if rl["msg"].startswith("RELOAD: LOST"):
            steps.append(_step("q1d.reload", t, ST_FAIL, rl["msg"], crit, src, shown))
        elif restarts and not restarts[-1]["msg"].startswith("RESTART_DETECTED: yes"):
            steps.append(_step("q1d.reload", t, ST_REVIEW,
                               rl["msg"] + "; reštart nepotvrdený (" + restarts[-1]["msg"] + ")", crit, src, shown))
        else:
            steps.append(_step("q1d.reload", t, ST_PASS, rl["msg"], crit, src, shown))

    cleans = _find(q, lambda m: m.startswith("CLEANUP:"))
    t = "Q1d cleanup sb2_test_* kľúčov"
    crit = "riadok 'CLEANUP: removed=N failed=0'"
    if not cleans:
        steps.append(_step("q1d.cleanup", t, ST_NOT_RUN, "žiadny riadok CLEANUP", crit, src))
    else:
        c = cleans[-1]
        steps.append(_step("q1d.cleanup", t, ST_PASS if "failed=0" in c["msg"] else ST_FAIL, c["msg"], crit, src, [c]))
    return steps


# ---- Q2 atomic writes / chunks -------------------------------------------------
def _eval_q2(recs):
    src = "prototypes/q1_q2_storage_test/README.md sekcie 4 (krok 5, 6), 6, 8"
    q2 = _tag(recs, "SB2_TEST_Q2")
    seg, runs = _last_run(q2, lambda m: "Atomic Write Methods" in m and "full test run" in m, lambda m: "runAll COMPLETE" in m,
                          stop_pred=lambda m: "checkChunksAfterReload" in m)
    note = " (v logu %d behov, použitý posledný)" % runs if runs > 1 else ""
    steps = []

    # sub-test 1: root.assetJson
    crit = "sub-test dobehol a vypísal verdikt 'ASSETJSON_WRITE: ...'; interná chyba = FAIL; zápis cez root = nečakané, README ho berie len ako možnú alternatívu"
    t = "Q2 (a) root.assetJson zápis"
    verdict = _find(seg, lambda m: re.match(r"^ASSETJSON_WRITE: ", m))
    asset = _find(seg, lambda m: m.startswith("ASSETJSON_") or m.startswith("Sub-test 1"))
    if _find(seg, lambda m: m.startswith("Sub-test 1 internal error")):
        steps.append(_step("q2.assetjson", t, ST_FAIL, "interná chyba sub-testu 1", crit, src, asset))
    elif not verdict:
        steps.append(_step("q2.assetjson", t, ST_NOT_RUN, "žiadny verdikt ASSETJSON_WRITE", crit, src, asset))
    elif "unavailable" in verdict[-1]["msg"]:
        steps.append(_step("q2.assetjson", t, ST_PASS, "zápis cez root.* nie je dostupný" + note, crit, src, asset))
    else:
        steps.append(_step("q2.assetjson", t, ST_REVIEW, verdict[-1]["msg"] + " (nečakané, overiť)", crit, src, asset))

    # sub-test 2: io.*
    crit = ("io.* sandbox: 'io table is nil' / 'io.open errored|blocked' = blokované; 'io.open returns handle' + write OK + close OK + "
            "read-back integrity PASS = dostupné; rename (atomicita) prototyp netestuje")
    t = "Q2 (b) io.* sandbox"
    io = _find(seg, lambda m: m.startswith("IO_SANDBOX:") or m.startswith("Sub-test 2"))
    msgs = " || ".join(r["msg"] for r in io)
    if _find(seg, lambda m: m.startswith("Sub-test 2 internal error")):
        steps.append(_step("q2.io", t, ST_FAIL, "interná chyba sub-testu 2", crit, src, io))
    elif not io:
        steps.append(_step("q2.io", t, ST_NOT_RUN, "žiadne riadky IO_SANDBOX", crit, src))
    elif "io table is nil" in msgs or "io.open errored" in msgs or "io.open blocked" in msgs:
        steps.append(_step("q2.io", t, ST_PASS, "io.* je blokované (sandbox)" + note, crit, src, io))
    elif "io.open returns handle" in msgs:
        good = all(s in msgs for s in ("handle:write OK", "handle:close OK", "read-back integrity PASS"))
        steps.append(_step("q2.io", t, ST_PASS if good else ST_REVIEW,
                           "io.* je DOSTUPNÉ, zápis+čítanie " + ("sedí (rename netestované)" if good else "má problém, pozri riadky"),
                           crit, src, io))
    else:
        steps.append(_step("q2.io", t, ST_REVIEW, "nečakaný výsledok, pozri riadky", crit, src, io))

    # sub-test 3: chunked round trip
    crit = "'CHUNKED_WSP: round-trip PASS' (2 x 25 KB chunk); 'round-trip FAIL ...' = FAIL"
    t = "Q2 (c) chunkovaný world.setProperty round-trip"
    ch = _find(seg, lambda m: m.startswith("CHUNKED_WSP:") or m.startswith("Sub-test 3"))
    rt = _find(seg, lambda m: m.startswith("CHUNKED_WSP: round-trip"))
    if _find(seg, lambda m: m.startswith("Sub-test 3 internal error")):
        steps.append(_step("q2.chunked", t, ST_FAIL, "interná chyba sub-testu 3", crit, src, ch))
    elif not rt:
        steps.append(_step("q2.chunked", t, ST_NOT_RUN, "žiadny riadok round-trip", crit, src, ch))
    elif "round-trip PASS" in rt[-1]["msg"]:
        steps.append(_step("q2.chunked", t, ST_PASS, rt[-1]["msg"] + note, crit, src, ch))
    else:
        steps.append(_step("q2.chunked", t, ST_FAIL, rt[-1]["msg"], crit, src, ch))

    # completion + table
    crit = "beh dobehol po 'runAll COMPLETE' a vypísal tabuľku 'atomic write methods comparison' a RECOMMENDATION"
    t = "Q2 záverečná tabuľka a odporúčanie"
    table = _find(seg, lambda m: re.match(r"^\s*\([abc]\) ", m) or m.startswith("RECOMMENDATION:") or "runAll COMPLETE" in m)
    if not seg:
        steps.append(_step("q2.summary", t, ST_NOT_RUN, "Q2 runAll sa nespustil", crit, src))
    elif any("runAll COMPLETE" in r["msg"] for r in seg) and any(r["msg"].startswith("RECOMMENDATION:") for r in seg):
        rec = [r for r in seg if r["msg"].startswith("RECOMMENDATION:")][-1]["msg"]
        steps.append(_step("q2.summary", t, ST_PASS, rec, crit, src, table))
    else:
        steps.append(_step("q2.summary", t, ST_FAIL, "chýba 'runAll COMPLETE' alebo RECOMMENDATION (beh sa prerušil)", crit, src, table))

    # reload check (may be in a later/other log file after restart)
    crit = ("README krok 6: po reloade 'CHUNK_RELOAD: CONFIRMED partial persistence' = PASS (očakávané správanie); "
            "'both chunks are empty' alebo 'mixed state' README nehodnotí, na posúdenie; read error = FAIL")
    t = "Q2 chunky po reloade savu (crash-mid-write)"
    seg2, _n = _last_run(q2, lambda m: "checkChunksAfterReload: verifying" in m, lambda m: "checkChunksAfterReload COMPLETE" in m)
    cr = _find(seg2, lambda m: m.startswith("CHUNK_RELOAD:"))
    if not seg2:
        steps.append(_step("q2.reload", t, ST_NOT_RUN, "tlačidlo [7] sa nespustilo (alebo reload ešte nebol)", crit, src))
    elif any("read error" in r["msg"] for r in cr):
        steps.append(_step("q2.reload", t, ST_FAIL, "chyba čítania chunku po reloade", crit, src, cr))
    elif any("CONFIRMED partial persistence" in r["msg"] for r in cr):
        steps.append(_step("q2.reload", t, ST_PASS, "world.setProperty nie je atomické naprieč kľúčmi (chunk1 nový, chunk2 starý)", crit, src, cr))
    elif any("both chunks are empty" in r["msg"] or "mixed state" in r["msg"] for r in cr):
        steps.append(_step("q2.reload", t, ST_REVIEW, cr[-1]["msg"], crit, src, cr))
    else:
        steps.append(_step("q2.reload", t, ST_FAIL, "kontrola nevypísala verdikt", crit, src, cr))
    return steps


def _eval_cleanup(recs):
    src = "prototypes/q1_q2_storage_test/README.md sekcia 4 (krok 7); sb2_test_terminal.lua button8"
    crit = "'button8: cleanup done. cleaned=N failed=M' s failed=0"
    t = "Q1/Q2 cleanup (tlačidlo [8])"
    term = _tag(recs, "SB2_TERMINAL")
    done = _find(term, lambda m: "cleanup done." in m)
    bad = _find(term, lambda m: "CLEANUP FAILED" in m)
    if not done:
        return [_step("cleanup.q12", t, ST_NOT_RUN, "tlačidlo [8] sa nespustilo", crit, src, bad)]
    m = re.search(r"cleaned=(\d+) failed=(\d+)", done[-1]["msg"])
    if not m:
        return [_step("cleanup.q12", t, ST_REVIEW, done[-1]["msg"], crit, src, done + bad)]
    st = ST_PASS if m.group(2) == "0" else ST_FAIL
    return [_step("cleanup.q12", t, st, "vymazané %s, zlyhalo %s" % (m.group(1), m.group(2)), crit, src, done + bad)]


# ---- Q3 merchant prices -----------------------------------------------------------
def _eval_q3(recs, errors):
    src = "prototypes/q3_merchant_price_test/README.md sekcie 3, 4, 5"
    q3 = _tag(recs, "SB2_TEST_Q3")
    steps = []
    crit = ("Q3b: onInteraction sa vykonal pri každom otvorení a ceny rastú (README: +10 % base za otvorenie; corefragment 33, 36, 39, 42; "
            "liquidwater 6, 6, 7, 7); to, že sa okno naozaj otvorilo a ukázalo ceny, log nevie rozhodnúť (viď manuálny krok)")
    t = "Q3b dynamický shop: onInteraction počíta rastúce ceny (log)"
    opens = []   # sessions of (n, item, price, rec); a new session starts when #n goes back
    last_n = 0
    for r in q3:
        m = Q3_OPEN_RE.match(r["msg"])
        if not m:
            continue
        n = int(m.group(1))
        if n < last_n or not opens:
            opens.append([])
        last_n = n
        opens[-1].append((n, m.group(2), int(m.group(4)), r))
    shop_errs = [e for e in errors if "sb2_test_shop" in e["raw"].lower()]
    init = _find(q3, lambda m: m.startswith("dynamic shop init"))
    if shop_errs:
        steps.append(_step("q3.dynamic_log", t, ST_FAIL, "chyba v logu pre sb2_test_shop (README: okno sa neotvorilo)", crit, src, shop_errs))
    elif not opens:
        steps.append(_step("q3.dynamic_log", t, ST_NOT_RUN, "žiadne riadky 'open #N' (dynamický shop sa neotvoril)", crit, src, init))
    else:
        ses = max(opens, key=len)
        by_item = {}
        for _n, item, price, _r in ses:
            by_item.setdefault(item, []).append(price)
        shown = [x[3] for x in ses]
        seq = ", ".join("%s: %s" % (k, "/".join(map(str, v))) for k, v in sorted(by_item.items()))
        core = by_item.get("corefragment", [])
        if len(core) < 2:
            steps.append(_step("q3.dynamic_log", t, ST_REVIEW, "menej než 2 otvorenia, nedá sa posúdiť rast (%s)" % seq, crit, src, shown))
        elif all(all(b >= a for a, b in zip(v, v[1:])) for v in by_item.values()) and all(b > a for a, b in zip(core, core[1:])):
            steps.append(_step("q3.dynamic_log", t, ST_PASS, "ceny rastú (%s)" % seq, crit, src, shown))
        else:
            steps.append(_step("q3.dynamic_log", t, ST_FAIL, "ceny nerastú ako sa čakalo (%s)" % seq, crit, src, shown))
    steps.append(_manual("q3.visual_prices", "Q3a per-item cena v statickom shope (4 riadky, Liquid Water 2x)",
                         "porovnať ceny v okne s tabuľkou v README sekcia 3 krok 1; statický shop nič nelogguje", src))
    steps.append(_manual("q3.visual_tooltip", "Q3c dôvod ceny v tooltipe Core Fragmentu (+ stackovanie kúpenej položky)",
                         "tooltip s '+30% Blokada Apexov...' alebo pôvodný popis", src))
    steps.append(_manual("q3.visual_dynamic_window", "Q3b okno dynamického shopu sa otvorilo a zobrazilo rastúce ceny",
                         "pozrieť okno pri 3 otvoreniach", src))
    steps.append(_manual("q3.npc_hook", "Q3d miesto hooku pre NPC obchodníka (investigácia assetov)",
                         "grep OpenMerchantInterface v rozbalených assetoch, bez kódu", src))
    return steps


# ---- M3 terminal / i18n -------------------------------------------------------------
def _eval_m3(recs, errors):
    src = "docs/tasks/local-agent-m0-m3.md sekcia 3; docs/local-testing.md sekcia 3"
    steps = []
    market = _tag(recs, "SB2_MARKET")
    pane = _tag(recs, "SB2_MARKET_PANE")
    i18n = _tag(recs, "SB2_I18N")
    fatal = [r for r in recs if r["tag"] == "SB2" and "FATAL" in r["msg"]]

    crit = "'demo state seeded for <stanica> (3 items)' (task doc: Seed demo vytvorilo 3 riadky); 'seedDemo failed' = FAIL"
    seeded = _find(market, lambda m: M3_SEED_RE.search(m) is not None)
    failed = _find(market, lambda m: m.startswith("seedDemo failed"))
    t = "M3 Seed demo"
    if failed:
        steps.append(_step("m3.seed_demo", t, ST_FAIL, failed[-1]["msg"], crit, src, failed + seeded))
    elif not seeded:
        steps.append(_step("m3.seed_demo", t, ST_NOT_RUN, "žiadny riadok 'demo state seeded'", crit, src))
    else:
        n = int(M3_SEED_RE.search(seeded[-1]["msg"]).group(2))
        steps.append(_step("m3.seed_demo", t, ST_PASS if n == M3_EXPECTED_SEED_ITEMS else ST_FAIL,
                           "nasadených %d položiek (očakávané %d)" % (n, M3_EXPECTED_SEED_ITEMS), crit, src, seeded))

    crit = ("žiadny riadok '... failed' / '... error' z [SB2_MARKET] a [SB2_MARKET_PANE], žiadny '[SB2] FATAL' (chýbajúci FU), "
            "žiadny [Error] s sb2_market / Failed to find callback; PASS len ak terminál zároveň zbehol (Seed demo)")
    t = "M3 terminál bez chýb v logu"
    bad = [r for r in market + pane if re.search(r"failed|error", r["msg"], re.I) and not M3_SEED_RE.search(r["msg"])]
    err_m = [e for e in errors if re.search(r"sb2_market|/objects/sb2_market|Failed to find callback|sb2_fu_check", e["raw"], re.I)]
    all_bad = fatal + bad + [e for e in err_m if e not in fatal and e not in bad]
    if all_bad:
        steps.append(_step("m3.terminal_errors", t, ST_FAIL, "%d chybových riadkov" % len(all_bad), crit, src, all_bad))
    elif seeded:
        steps.append(_step("m3.terminal_errors", t, ST_PASS, "terminál zbehol, bez chybových riadkov", crit, src))
    else:
        steps.append(_step("m3.terminal_errors", t, ST_NOT_RUN, "terminál sa nespustil, nie je čo hodnotiť", crit, src))

    crit = "žiadne [SB2_I18N] varovania (chýbajúci kľúč alebo nepodporovaný jazyk); PASS len ak terminál zbehol"
    t = "M3 i18n bez varovaní"
    if i18n:
        steps.append(_step("m3.i18n", t, ST_FAIL, "%d varovaní i18n" % len(i18n), crit, src, i18n))
    elif seeded:
        steps.append(_step("m3.i18n", t, ST_PASS, "bez varovaní", crit, src))
    else:
        steps.append(_step("m3.i18n", t, ST_NOT_RUN, "terminál sa nespustil", crit, src))
    steps.append(_manual("m3.font", "M3 test fontu s diakritikou (sk: čšťžľĺôäéíý, cs: ěščřžýáíéůú)",
                         "znaky alebo štvorčeky v stavovom riadku, zvlášť sk a cs", src))
    steps.append(_manual("m3.reasons", "M3 dôvody ceny pri riadku corefragment ('+30% Blokáda Apex')", "obsah dôvodov, screenshot", src))
    steps.append(_manual("m3.ui", "M3 zarovnanie stĺpcov, filtre kategórií, 'Len zmenené', prepínanie jazyka EN/SK/CS",
                         "vizuálna kontrola, screenshot", src))
    return steps


def classify_error(rec):
    s = rec["raw"]
    if "[SB2] FATAL" in s or "missing hard dependency" in s:
        return "fu_dependency"
    if "Failed to find callback" in s:
        return "missing_callback"
    return "sb2_error"


GROUP_TITLES = [("q1_size", "Q1: size sweep world.setProperty"), ("q1_xworld", "Q1: cross-world marker"),
                ("q2", "Q2: atomic zápis a chunky po reloade"), ("q1d", "Q1d: OpenStarbound mod storage (S-D)"), ("cleanup", "Q1/Q2: cleanup"),
                ("q3", "Q3: ceny obchodníka (statický / dynamický shop)"), ("m3", "M3: terminál sb2_market a i18n")]


def analyze_records(recs, sources, now=None):
    """Pure: records -> report dict (schema_version 1)."""
    errors = [r for r in recs if r["error"]]
    groups = [("q1_size", _eval_q1_size(recs)), ("q1_xworld", _eval_q1_xworld(recs)), ("q2", _eval_q2(recs)), ("q1d", _eval_q1d(recs)),
              ("cleanup", _eval_cleanup(recs)), ("q3", _eval_q3(recs, errors)), ("m3", _eval_m3(recs, errors))]
    counts = {ST_PASS: 0, ST_FAIL: 0, ST_NOT_RUN: 0, ST_REVIEW: 0}
    tag_counts = {}
    for r in recs:
        if r["tag"]:
            tag_counts[r["tag"]] = tag_counts.get(r["tag"], 0) + 1

    def ex(r):
        text = r["raw"]
        return {"file": r["file"], "line": r["line"], "length": len(text),
                "text": text if len(text) <= EXCERPT_MAX else text[:EXCERPT_MAX] + " ...[skrátené, %d znakov]" % len(text)}

    titles = dict(GROUP_TITLES)
    out_groups = []
    for gid, steps in groups:
        for s in steps:
            counts[s["status"]] += 1
            s["lines"] = [ex(r) for r in s["lines"]]
        out_groups.append({"id": gid, "title": titles[gid], "steps": steps})
    err_out = []
    for e in errors:
        d = ex(e)
        d["category"] = classify_error(e)
        d["context"] = e["context"]
        err_out.append(d)
    now = now or datetime.datetime.now()
    return {"schema_version": RESULTS_SCHEMA_VERSION, "generated_at": now.strftime("%Y-%m-%dT%H:%M:%S"),
            "generator": "tools/local_dev.py results", "sources": sources, "tag_counts": tag_counts,
            "summary": counts, "groups": out_groups, "errors": err_out}


def _cell(s):
    return str(s).replace("|", "\\|").replace("\n", " ")


def render_markdown(rep):
    c = rep["summary"]
    out = ["# Výsledky in-game testov M0/M3", "",
           "Vygenerované `python tools/local_dev.py results` (%s). Neupravovať ručne, spusti znova." % rep["generated_at"], "",
           "Zdroje (od najstaršieho): " + ", ".join("`%s` (%d SB2 riadkov)" % (s["path"], s["sb2_lines"]) for s in rep["sources"]), "",
           "Súhrn: **PASS %d**, **FAIL %d**, **NOT RUN %d**, **NEEDS REVIEW %d**" % (c[ST_PASS], c[ST_FAIL], c[ST_NOT_RUN], c[ST_REVIEW]), "",
           "PASS znamená, že krok dobehol a dal jednoznačný výsledok podľa kritéria (nález je v stĺpci Nález). "
           "NEEDS REVIEW = kritérium nie je definované alebo ide o zrakový test; surové hodnoty sú pod krokom.", "",
           "## Tabuľka", "", "| Krok | Stav | Nález |", "|---|---|---|"]
    for g in rep["groups"]:
        for s in g["steps"]:
            out.append("| %s | %s | %s |" % (_cell(s["title"]), s["status"], _cell(s["finding"])))
    out.append("| SB2 chyby v logu | %s | %d riadkov |" % ("FAIL" if rep["errors"] else "PASS", len(rep["errors"])))
    for g in rep["groups"]:
        out += ["", "## " + g["title"]]
        for s in g["steps"]:
            out += ["", "### %s: %s" % (s["status"], s["title"]), "", "- Nález: " + s["finding"],
                    "- Kritérium: %s (zdroj: %s)" % (s["criterion"], s["criterion_source"])]
            if s["lines"]:
                out += ["", "```text"] + ["%s:%d: %s" % (x["file"], x["line"], x["text"]) for x in s["lines"]] + ["```"]
    out += ["", "## SB2 chyby v logu", ""]
    if not rep["errors"]:
        out.append("Žiadne [Error] riadky s sb2_, /objects/sb2, sb2_fu_cs alebo 'Failed to find callback'.")
    else:
        out.append("```text")
        for e in rep["errors"]:
            out.append("[%s] %s:%d: %s" % (e["category"], e["file"], e["line"], e["text"]))
            out += ["    " + x for x in e["context"]]
        out.append("```")
    out += ["", "## Počty riadkov podľa tagu", ""] + ["- `%s`: %d" % (k, v) for k, v in sorted(rep["tag_counts"].items())]
    return "\n".join(out) + "\n"


def write_results(rep, out_dir, force=False, now=None):
    """Writes m0_m3_results.md/.json. Existing files are never silently overwritten:
    without force a timestamp suffix is added. Returns (md_path, json_path)."""
    os.makedirs(out_dir, exist_ok=True)
    md, js = (os.path.join(out_dir, "m0_m3_results" + e) for e in (".md", ".json"))
    if not force and (os.path.exists(md) or os.path.exists(js)):
        stamp = (now or datetime.datetime.now()).strftime("%Y%m%d-%H%M%S")
        md, js = (os.path.join(out_dir, "m0_m3_results_%s%s" % (stamp, e)) for e in (".md", ".json"))
        if os.path.exists(md) or os.path.exists(js):
            sys.exit("Results with suffix %s already exist in %s; use --force." % (stamp, out_dir))
    with open(md, "w", encoding="utf-8", newline="\n") as f:
        f.write(render_markdown(rep))
    with open(js, "w", encoding="utf-8", newline="\n") as f:
        json.dump(rep, f, ensure_ascii=False, indent=2)
        f.write("\n")
    return md, js


def fork_log_path():
    """Log of the sb2 engine fork: $SB2_ENGINE_DIR/logs/starbound.log, else ~/sb2_engine/logs/starbound.log."""
    base = os.environ.get("SB2_ENGINE_DIR") or os.path.join(os.path.expanduser("~"), "sb2_engine")
    return os.path.join(base, "logs", "starbound.log")


def results_log_path(args):
    """--log, else the fork log when it exists, else <Steam Starbound>/storage/starbound.log."""
    if args.log:
        return os.path.abspath(args.log)
    fork = fork_log_path()
    if os.path.isfile(fork) and not args.starbound:
        return fork
    return log_path(paths(args))


def cmd_results(args):
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))   # -I / safe_path does not add it
    import checklist_results as cr
    lp = results_log_path(args)
    if not os.path.isfile(lp):
        sys.exit("Log not found: %s (start the game once, or pass --log <path>)" % lp)
    since = None
    if args.since:
        try:
            since = cr.parse_since(args.since)
        except ValueError as e:
            sys.exit(str(e))
    use_all = bool(args.since) and since is None
    files = rotated_logs(lp)
    sessions = cr.select_sessions(cr.session_times(files), since, use_all)
    if args.since:   # M0/M3 over the same sessions; without --since it reads every rotated log as before
        files = [s["path"] for s in sessions]
    recs, sources = load_log_records(files) if files else ([], [])
    if not recs:
        sys.exit("No SB2 lines in %s (checked %d file(s)). The mods were not loaded or did not run; "
                 "check `python tools/local_dev.py install` and `log --all | tail -200`." % (lp, len(files)))
    check = cr.evaluate(cr.load_records([s["path"] for s in reversed(sessions)]), sessions)
    rep = analyze_records(recs, sources)
    md, js = write_results(rep, os.path.abspath(args.out or os.path.join(REPO, "prototypes", "results")), args.force)
    c = rep["summary"]
    if args.json:
        out = {"schema_version": 1, "log": lp, "checklist": check,
               "m0_m3": {"summary": c, "sb2_errors": len(rep["errors"]), "written": [md, js]}}
        sys.stdout.write(json.dumps(out, ensure_ascii=False, indent=2) + "\n")
        return
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(errors="replace")
    print("Log: %s" % lp)
    print(cr.render_text(check))
    print("M0/M3 prototype tests: PASS %d | FAIL %d | NOT RUN %d | NEEDS REVIEW %d | SB2 errors %d" %
          (c[ST_PASS], c[ST_FAIL], c[ST_NOT_RUN], c[ST_REVIEW], len(rep["errors"])))
    for g in rep["groups"]:
        for s in g["steps"]:
            print("  %-13s %s" % (s["status"], s["title"].encode("ascii", "replace").decode()))
    print("Written:\n  %s\n  %s" % (md, js))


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
    p = sub.add_parser("results", help="evaluate the in-game checklist blocks and M0/M3 tests from starbound.log(.N)")
    p.add_argument("--log", help="log file (default: ~/sb2_engine/logs/starbound.log of the fork if it exists, "
                   "else <starbound>/storage/starbound.log); rotated .1..N are found next to it")
    p.add_argument("--since", help="sessions that ended at/after this time: 'YYYY-MM-DD HH:MM', 'HH:MM' or 'all' "
                   "(default: checklist = newest session, M0/M3 = every rotated log)")
    p.add_argument("--json", action="store_true", help="print the checklist + M0/M3 summary as JSON instead of text")
    p.add_argument("--out", help="output dir (default prototypes/results)")
    p.add_argument("--force", action="store_true", help="overwrite existing results (default: add a timestamp suffix)")
    p.set_defaults(fn=cmd_results)
    p = sub.add_parser("unpack-fu"); p.add_argument("out", nargs="?"); p.set_defaults(fn=cmd_unpack_fu)
    p = sub.add_parser("extract-fu"); p.add_argument("out", nargs="?"); p.set_defaults(fn=cmd_extract_fu)
    p = sub.add_parser("unpack-vanilla"); p.add_argument("out", nargs="?"); p.set_defaults(fn=cmd_unpack_vanilla)
    p = sub.add_parser("extract-vanilla"); p.add_argument("out", nargs="?")
    p.add_argument("--fu", help="unpacked FU dir (default ../fu_unpacked)"); p.set_defaults(fn=cmd_extract_vanilla)
    args = ap.parse_args()
    args.fn(args)


if __name__ == "__main__":
    main()
