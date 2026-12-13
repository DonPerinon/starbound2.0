#!/usr/bin/env python3
"""Row layout of wrapping labels in list templates (crafting, shop, station lists).

Czech item names are longer than English ones, so a name that fit one line now wraps to
two. In the crafting list template (vanilla and ~150 FU / Arcana / Elithian copies) the
`itemName` label is bottom anchored at y=5 in a 20 px row: the engine grows a wrapped
label upwards (TextPainter: block height = (lines-1) * lineSpacing * fontSize + fontSize,
default lineSpacing 1.3), so the second line pushes 3-4 px into the row above
(in-game 2026-12-13, "Základní výroba").

This module finds every list `schema` with a `listTemplate` and a `memberSize` in the
unpacked assets (the copy the game sees: Elithian > Arcana > FU > vanilla), takes each
label with `wrapWidth` and checks whether two lines fit the row. If not, it computes a
layout where they do, with lineSpacing 1.0 (vanilla's own merchant / crafting tooltip
lists use 1.0-1.05):

  keep    one line stays where it was: vAnchor "top" at the old top of the line, a second
          line goes down (shop rows with a price under the name, FU spaceStation)
  centre  vAnchor "mid" in the middle of the row (crafting rows: one line moves 1 px);
          only when a single line moves at most 2 px (Arcana atlas rows are skipped)

Labels that already fit two lines (merchant, quest log, S.A.I.L. lists) or whose row is
too low for two lines are left alone. Positions are whole pixels.

The fix ships as OpenStarbound numbered patches `mod_fu_cs/<asset>.patch1` (the engine
reads `.patch0`-`.patch9` next to `.patch`, base/StarAssets.cpp), so they never collide
with the generated text patch `<asset>.patch` of the same file. Every label is its own op
set that starts with `test` ops on the original position and vAnchor: when FU or another
mod changes the template, the set is skipped quietly instead of fighting it.

  python tools/fu_i18n/list_layout.py              # list the labels and their fix
  python tools/fu_i18n/list_layout.py --write      # (re)write mod_fu_cs/**/*.patch1

The .patch1 files are committed (they depend on the unpacked assets, which are not in
the repo); rerun --write after an FU update. check_overflow.py --lists uses the same
geometry for its wrap statistics.
"""
import argparse, json, os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, HERE)
from extract_strings import escape_pointer, load_json_lenient  # noqa: E402

DEFAULT_FONT_SIZE = 8
DEFAULT_LINE_SPACING = 1.3          # core/StarText.hpp DefaultLineSpacing
NEW_LINE_SPACING = 1.0
ROOT_ORDER = ("vanilla", "fu", "arcana", "elithian")   # load order, the last copy wins
ROOT_DIRS = {"fu": "fu_unpacked", "vanilla": "sb_vanilla_unpacked", "arcana": "arcana_unpacked",
             "elithian": "elithian_unpacked"}
SCAN_EXT = (".config", ".object")
PATCH_SUFFIX = ".patch1"
MARKER = ".generated_layout_patches"
SLACK = 0.5                         # px a block may poke out of the row
MAX_SHIFT = 2                       # px a single line may move when centred


def default_roots():
    roots = {}
    for name in ROOT_ORDER:
        d = ROOT_DIRS[name]
        for cand in (os.path.join(REPO, "..", d), os.path.join(os.path.expanduser("~"), d)):
            if os.path.isdir(cand):
                roots[name] = os.path.abspath(cand)
                break
    return roots


def _num(v):
    return isinstance(v, (int, float)) and not isinstance(v, bool)


# ---------------------------------------------------------------- geometry

def label_style(w):
    fs = w.get("fontSize", DEFAULT_FONT_SIZE)
    fs = fs if _num(fs) and fs > 0 else DEFAULT_FONT_SIZE
    ls = w.get("lineSpacing", DEFAULT_LINE_SPACING)
    ls = ls if _num(ls) and ls > 0 else DEFAULT_LINE_SPACING
    va = w.get("vAnchor", "bottom")
    return fs, ls, va if va in ("bottom", "mid", "top") else "bottom"


def block_span(y, va, fs, ls, lines):
    """(bottom, top) of a label block of `lines` lines anchored at y."""
    height = (lines - 1) * ls * fs + fs
    if va == "bottom":
        return y, y + height
    if va == "mid":
        return y - height / 2, y + height / 2
    return y - height, y


def fits(y, va, fs, ls, lines, row_h):
    lo, hi = block_span(y, va, fs, ls, lines)
    return lo >= -SLACK and hi <= row_h + SLACK


def max_lines(y, va, fs, ls, row_h, limit=6):
    """How many lines of the label fit inside the row (0 if not even one)."""
    n = 0
    while n < limit and fits(y, va, fs, ls, n + 1, row_h):
        n += 1
    return n


def fix_for(w, row_h):
    """None when two lines already fit (or never can), else
    (mode, new vAnchor, new [x, y], new lineSpacing)."""
    pos = w.get("position")
    if not (isinstance(pos, list) and len(pos) == 2 and all(_num(v) for v in pos)):
        return None
    x, y = pos
    fs, ls, va = label_style(w)
    if fits(y, va, fs, ls, 2, row_h) or row_h < 2 * fs:
        return None
    ls2 = NEW_LINE_SPACING
    # top of a single line now
    top1 = {"bottom": y + fs, "mid": y + fs / 2, "top": y}[va]
    top1 = int(round(top1))
    if fits(top1, "top", fs, ls2, 2, row_h):
        return ("keep", "top", [x, top1], ls2)
    mid = int(row_h // 2)
    # centring must not move a single line far: other widgets of the row (a quest name
    # above, a price below) are laid out around the old place
    if fits(mid, "mid", fs, ls2, 2, row_h) and abs(mid - (top1 - fs / 2)) <= MAX_SHIFT:
        return ("centre", "mid", [x, mid], ls2)
    return None


# ---------------------------------------------------------------- scan

def effective_assets(roots):
    """{asset path: (root name, full path)} for list-bearing files, last root wins."""
    out = {}
    for name in [n for n in ROOT_ORDER if n in roots] + [n for n in roots if n not in ROOT_ORDER]:
        root = roots.get(name)
        if not root:
            continue
        for dirpath, dirnames, filenames in os.walk(root):
            dirnames[:] = sorted(d for d in dirnames if d not in (".git", "__pycache__"))
            for fn in sorted(filenames):
                if fn.lower().endswith(SCAN_EXT):
                    full = os.path.join(dirpath, fn)
                    out["/" + os.path.relpath(full, root).replace(os.sep, "/")] = (name, full)
    return out


def _schemas(node, pointer, out):
    if isinstance(node, dict):
        if isinstance(node.get("listTemplate"), dict):
            out.append((pointer, node))
        for k, v in node.items():
            _schemas(v, pointer + "/" + escape_pointer(k), out)
    elif isinstance(node, list):
        for i, v in enumerate(node):
            _schemas(v, pointer + "/" + str(i), out)


def scan(roots):
    """Every wrapping label of a list template with a row height:
    dicts with asset, root, pointer (to the label), label (dict), row_h, fix."""
    found = []
    for asset, (root_name, full) in sorted(effective_assets(roots).items()):
        try:
            with open(full, encoding="utf-8", errors="replace") as fh:
                if "listTemplate" not in fh.read():
                    continue
        except OSError:
            continue
        data = load_json_lenient(full)
        if data is None:
            continue
        schemas = []
        _schemas(data, "", schemas)
        for sp, schema in schemas:
            ms = schema.get("memberSize")
            if not (isinstance(ms, list) and len(ms) == 2 and all(_num(v) for v in ms)):
                continue
            for key, w in schema["listTemplate"].items():
                if not (isinstance(w, dict) and w.get("type") == "label" and _num(w.get("wrapWidth"))):
                    continue
                found.append({"asset": asset, "root": root_name,
                              "pointer": sp + "/listTemplate/" + escape_pointer(key), "key": key,
                              "label": w, "template": schema["listTemplate"], "row_h": ms[1],
                              "fix": fix_for(w, ms[1])})
    return found


def fitting_lines(entry):
    """Lines that fit the row after the layout patch (or as is, when none is needed)."""
    w, row_h = entry["label"], entry["row_h"]
    fs, ls, va = label_style(w)
    if entry["fix"]:
        _, va2, pos2, ls2 = entry["fix"]
        return max_lines(pos2[1], va2, fs, ls2, row_h)
    return max_lines(w["position"][1], va, fs, ls, row_h) if isinstance(w.get("position"), list) else 0


# ---------------------------------------------------------------- patches

def op_set(entry):
    w, p = entry["label"], entry["pointer"]
    _, va2, pos2, ls2 = entry["fix"]
    ops = [{"op": "test", "path": p + "/position", "value": w["position"]}]
    if "vAnchor" in w:
        ops.append({"op": "test", "path": p + "/vAnchor", "value": w["vAnchor"]})
    else:
        ops.append({"op": "test", "path": p + "/vAnchor", "inverse": True})
    ops += [{"op": "replace", "path": p + "/position", "value": pos2},
            {"op": "add", "path": p + "/vAnchor", "value": va2},
            {"op": "add", "path": p + "/lineSpacing", "value": ls2}]
    return ops


def patches(found):
    """{asset: [op set, ...]} for the labels that need a fix."""
    out = {}
    for e in found:
        if e["fix"]:
            out.setdefault(e["asset"], []).append(op_set(e))
    return out


def clean(out_dir):
    marker = os.path.join(out_dir, MARKER)
    if not os.path.isfile(marker):
        return
    with open(marker, encoding="utf-8") as fh:
        for rel in fh.read().split("\n"):
            path = os.path.join(out_dir, rel)
            if rel and os.path.isfile(path):
                os.remove(path)
    for dirpath, dirnames, filenames in os.walk(out_dir, topdown=False):
        if not dirnames and not filenames and dirpath != out_dir:
            os.rmdir(dirpath)


def write(found, out_dir):
    clean(out_dir)
    per = patches(found)
    for asset, sets in per.items():
        target = os.path.join(out_dir, asset.lstrip("/") + PATCH_SUFFIX)
        os.makedirs(os.path.dirname(target), exist_ok=True)
        with open(target, "w", encoding="utf-8", newline="\n") as fh:
            json.dump(sets, fh, ensure_ascii=False, indent=1)
            fh.write("\n")
    with open(os.path.join(out_dir, MARKER), "w", encoding="utf-8", newline="\n") as fh:
        fh.write("\n".join(a.lstrip("/") + PATCH_SUFFIX for a in sorted(per)) + "\n")
    return per


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--root", action="append", default=[], help="name=dir of unpacked assets (repeatable)")
    ap.add_argument("--write", action="store_true", help="write the .patch1 files into --out")
    ap.add_argument("--out", default=os.path.join(REPO, "mod_fu_cs"))
    a = ap.parse_args(argv)
    roots = default_roots()
    for spec in a.root:
        name, _, d = spec.partition("=")
        roots[name] = os.path.abspath(d)
    if "fu" not in roots or "vanilla" not in roots:
        sys.exit("need unpacked FU and vanilla assets (--root fu=... --root vanilla=...)")
    found = scan(roots)
    lines = []
    modes = {}
    for e in found:
        fix = e["fix"]
        mode = fix[0] if fix else "ok"
        modes[mode] = modes.get(mode, 0) + 1
        w = e["label"]
        what = f"-> {fix[1]} {fix[2]} ls {fix[3]}" if fix else ""
        lines.append(f"{mode:6} {e['root']}:{e['asset']} {e['pointer']} row {e['row_h']} "
                     f"pos {w.get('position')} {w.get('vAnchor', 'bottom')} {what}")
    out = "\n".join(lines) + "\n\nlabels: " + str(len(found)) + "  " + \
        "  ".join(f"{k}: {v}" for k, v in sorted(modes.items())) + "\n"
    if a.write:
        per = write(found, a.out)
        out += f"wrote {len(per)} {PATCH_SUFFIX} files into {a.out}\n"
    sys.stdout.buffer.write(out.encode("utf-8"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
