#!/usr/bin/env python3
"""Generate a Starbound patch mod from a translation table (see extract_strings.py).

For every entry with a non-empty translation and status "done", one RFC 6902
"replace" operation is emitted into <out_mod>/<asset path>.patch, grouped per
asset file. Entries with status "todo"/"stale" are skipped (English stays), so a
partial translation is always a valid mod. Existing generated patches are
removed first so deleted translations do not linger.

Usage:
  python3 tools/fu_i18n/build_patches.py <table.json> <out_mod_dir>
"""
import json, os, shutil, sys

GENERATED_MARKER = ".generated_by_sb2_fu_i18n"


def build(table, out_dir):
    entries = table.get("entries", {})
    lang = table.get("language", "cs")
    per_file = {}
    for key, entry in sorted(entries.items()):
        asset_path, pointer = key.split("|", 1)
        text = entry.get(lang, "")
        if entry.get("status") != "done" or not text.strip():
            continue
        per_file.setdefault(asset_path, []).append({"op": "replace", "path": pointer, "value": text})
    for asset_path, ops in per_file.items():
        target = os.path.join(out_dir, asset_path.lstrip("/") + ".patch")
        os.makedirs(os.path.dirname(target), exist_ok=True)
        with open(target, "w", encoding="utf-8") as fh:
            json.dump(ops, fh, ensure_ascii=False, indent=1)
    return per_file


def clean_generated(out_dir):
    marker = os.path.join(out_dir, GENERATED_MARKER)
    if not os.path.exists(marker):
        return
    with open(marker, encoding="utf-8") as fh:
        for rel in fh.read().split("\n"):
            path = os.path.join(out_dir, rel)
            if rel and os.path.isfile(path):
                os.remove(path)
    for dirpath, dirnames, filenames in os.walk(out_dir, topdown=False):
        if not dirnames and not filenames and dirpath != out_dir:
            os.rmdir(dirpath)


def main(argv):
    if len(argv) < 3:
        print(__doc__)
        return 2
    table_path, out_dir = argv[1], argv[2]
    with open(table_path, encoding="utf-8") as fh:
        table = json.load(fh)
    if table.get("schema_version") != 1:
        raise SystemExit(f"unsupported table schema_version {table.get('schema_version')}")
    clean_generated(out_dir)
    per_file = build(table, out_dir)
    with open(os.path.join(out_dir, GENERATED_MARKER), "w", encoding="utf-8") as fh:
        fh.write("\n".join(p.lstrip("/") + ".patch" for p in sorted(per_file)))
    total = sum(len(v) for v in per_file.values())
    done = total
    all_entries = len(table.get("entries", {}))
    print(f"patch files: {len(per_file)}  operations: {total}  translated: {done}/{all_entries} ({(100 * done // all_entries) if all_entries else 0}%)")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
