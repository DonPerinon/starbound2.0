#!/usr/bin/env python3
"""Apply an English->Czech mapping to the translation table.

Translators (human or agent) work on a flat mapping {"English name": "Český název"}
per field; this tool writes it into every table entry whose English source equals
the key, sets the status and reports what did not match.

  python3 tools/fu_i18n/import_translations.py <table.json> <mapping.json> \
      --field shortdescription --status draft [--overwrite]

--field     only entries whose JSON pointer ends with /<field> (default: any field)
--status    status to set on imported entries: draft (default) or done
--overwrite also replace entries that already have a translation (default: skip done)
"""
import argparse, json, re, sys

TAG_RE = re.compile(r"\^[^;^]*;")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("table"); ap.add_argument("mapping")
    ap.add_argument("--field"); ap.add_argument("--status", default="draft", choices=["draft", "done"])
    ap.add_argument("--overwrite", action="store_true")
    a = ap.parse_args()
    table = json.load(open(a.table, encoding="utf-8"))
    mapping = json.load(open(a.mapping, encoding="utf-8"))
    lang = table.get("language", "cs")
    used, applied, skipped_done, bad_tags, empty = set(), 0, 0, [], 0
    for key, entry in table["entries"].items():
        if a.field and not key.endswith("/" + a.field):
            continue
        en = entry.get("en", "")
        if en not in mapping:
            continue
        cs = mapping[en]
        used.add(en)
        if not isinstance(cs, str) or not cs.strip():
            empty += 1
            continue
        if TAG_RE.findall(en) != TAG_RE.findall(cs):
            bad_tags.append(en)
            continue
        if entry.get("status") == "done" and not a.overwrite:
            skipped_done += 1
            continue
        entry[lang] = cs
        entry["status"] = a.status
        applied += 1
    json.dump(table, open(a.table, "w", encoding="utf-8"), ensure_ascii=False, indent=1, sort_keys=True)
    unused = sorted(set(mapping) - used)
    print(f"applied: {applied}  kept done: {skipped_done}  empty: {empty}  tag mismatch: {len(bad_tags)}  unused keys: {len(unused)}")
    for en in bad_tags[:20]:
        print("  tag mismatch:", repr(en), "->", repr(mapping[en]), file=sys.stderr)
    for en in unused[:20]:
        print("  unused:", repr(en), file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
