#!/usr/bin/env python3
"""Generate mod/objects/**/<object>.object.patch for merchant objects (M6 merchant hook).

Scans unpacked vanilla and FU `objects/` for `.object` / `.object.patch` files that mention
OpenMerchantInterface and writes a patch that appends /scripts/sb2_merchant_object.lua to the
object's "scripts" (or creates the list). Two guarded sets: [[test /scripts, add /scripts/-],
[test /scripts inverse, add /scripts [..]]]. The engine applies EVERY set whose tests pass
(Assets::checkPatchArray), not just the first one, so the second set must be guarded with an
inverse test - otherwise it would replace an existing list and drop the object's own scripts
(penguinweaponshop.lua, npcToyObject.lua, ...). Objects with and without "scripts" are both
covered without parsing their (comment-tolerant) JSON.

Usage:
  python tools/gen_merchant_patches.py            write/refresh patches
  python tools/gen_merchant_patches.py --check    exit 1 if patches on disk differ from the scan
Env: SB2_VANILLA_DIR, SB2_FU_DIR (same defaults as check_engine_compat.py).
Python 3 stdlib only.
"""
import argparse
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
VANILLA = os.environ.get("SB2_VANILLA_DIR", "C:/Users/rasti/sb_vanilla_unpacked")
FU = os.environ.get("SB2_FU_DIR", "C:/Users/rasti/fu_unpacked")
SCRIPT = "/scripts/sb2_merchant_object.lua"
MARKER = "OpenMerchantInterface"

PATCH = [
    [
        {"op": "test", "path": "/scripts"},
        {"op": "add", "path": "/scripts/-", "value": SCRIPT},
    ],
    [
        {"op": "test", "path": "/scripts", "inverse": True},
        {"op": "add", "path": "/scripts", "value": [SCRIPT]},
    ],
]


def scan(root):
    """Return sorted list of asset-relative paths like objects/x/y.object (patch suffix stripped to the object)."""
    found = set()
    base = os.path.join(root, "objects")
    for d, _, files in os.walk(base):
        for f in files:
            if not (f.endswith(".object") or f.endswith(".object.patch")):
                continue
            path = os.path.join(d, f)
            try:
                with open(path, encoding="utf-8", errors="replace") as fh:
                    if MARKER not in fh.read():
                        continue
            except OSError:
                continue
            rel = os.path.relpath(path, root).replace(os.sep, "/")
            if rel.endswith(".patch"):
                rel = rel[: -len(".patch")]
            found.add(rel)
    return sorted(found)


def render():
    return json.dumps(PATCH, indent=2) + "\n"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--check", action="store_true")
    ap.add_argument("--vanilla", default=VANILLA)
    ap.add_argument("--fu", default=FU)
    args = ap.parse_args()
    targets = set()
    for root in (args.vanilla, args.fu):
        if not os.path.isdir(os.path.join(root, "objects")):
            print("ERROR: no objects/ in " + root)
            return 2
        targets.update(scan(root))
    targets = sorted(targets)
    out_root = os.path.join(REPO, "mod")
    bad = 0
    for rel in targets:
        path = os.path.join(out_root, rel + ".patch")
        if args.check:
            ok = os.path.isfile(path) and open(path, encoding="utf-8").read() == render()
            if not ok:
                print("DIFF " + rel)
                bad += 1
        else:
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path, "w", encoding="utf-8", newline="\n") as fh:
                fh.write(render())
    print("%d merchant objects %s" % (len(targets), "checked, %d differ" % bad if args.check else "patched"))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
