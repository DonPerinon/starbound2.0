#!/usr/bin/env python3
"""Generate a Starbound patch mod from a translation table (see extract_strings.py).

For every entry with a non-empty translation and status "done" (or "draft" with
--include-draft), one RFC 6902 operation is emitted into
<out_mod>/<asset path>.patch, grouped per asset file. Entries with status
"todo"/"stale" are skipped (English stays), so a partial translation is always a
valid mod. Existing generated patches are removed first so deleted translations
do not linger. Entries whose formatting tags (^color;, ^reset;) do not match the
English source in count are skipped with a warning (a broken tag would garble
the whole name in game).

Usage:
  python3 tools/fu_i18n/build_patches.py <table.json> [<table2.json> ...] <out_mod_dir> [--include-draft]

Several tables (e.g. fu_cs.json and vanilla_cs.json) go into one mod; when two tables
have the same key, the earlier table wins (list FU first: its text is what the game shows).
"""
import json, os, re, shutil, sys

GENERATED_MARKER = ".generated_by_sb2_fu_i18n"


TAG_RE = re.compile(r"\^[^;^]*;")


def tags_match(en, cs):
    """Formatting tags must appear in the same number and order; glyph PUA chars too."""
    if TAG_RE.findall(en) != TAG_RE.findall(cs):
        return False
    pua = lambda s: [c for c in s if "\ue000" <= c <= "\uf8ff"]
    return pua(en) == pua(cs)


# The game font (hobo.ttf) has no typographic quotes, dashes, ellipsis or bullet: they
# render as boxes (in-game 2026-12-12). Translations may keep them; the patch gets the
# ASCII form. Checked against the font's cmap: every other char in the tables is present.
FONT_SAFE = str.maketrans({
    "\u201e": '"', "\u201c": '"', "\u201d": '"',   # „ “ ”
    "\u201a": "'", "\u2018": "'", "\u2019": "'",   # ‚ ‘ ’
    "\u2013": "-", "\u2014": "-", "\u2212": "-",   # – — −
    "\u2026": "...", "\u2022": "*", "\u2122": "(TM)",
})


def font_safe(text):
    return text.translate(FONT_SAFE)


def patch_op(pointer):
    """"add" for an object member: it sets the value even when another mod replaced the
    whole asset with a copy that lacks the key (replace would fail and drop the patch).
    "replace" for a list element, where "add" would insert and shift the rest."""
    return "replace" if pointer.rsplit("/", 1)[-1].isdigit() else "add"


def guarded(ops):
    """Patch file content for ops. A top-level member add always applies, so those stay
    in one set. Any deeper op gets its own set that starts with a "test" of the node it
    needs (the list element for a replace, the parent for an add): when another mod has
    reshaped the asset (no chatOptions, shorter list...) the game skips that one set
    quietly instead of rejecting the whole file with an error (seen in-game 2026-12-12)."""
    top = [op for op in ops if op["path"].count("/") == 1 and op["op"] == "add"]
    deep = [op for op in ops if op not in top]
    if not deep:
        return ops
    sets = [top] if top else []
    for op in deep:
        need = op["path"] if op["op"] == "replace" else op["path"].rsplit("/", 1)[0]
        sets.append([{"op": "test", "path": need}, op])
    return sets


def build(table, out_dir, include_draft=False):
    entries = table.get("entries", {})
    lang = table.get("language", "cs")
    allowed = {"done", "draft"} if include_draft else {"done"}
    per_file, skipped = {}, []
    for key, entry in sorted(entries.items()):
        asset_path, pointer = key.split("|", 1)
        text = entry.get(lang, "")
        if entry.get("status") not in allowed or not text.strip():
            continue
        if not tags_match(entry.get("en", ""), text):
            skipped.append(key)
            continue
        per_file.setdefault(asset_path, []).append({"op": patch_op(pointer), "path": pointer, "value": font_safe(text)})
    for key in skipped:
        print(f"warning: tag mismatch, skipped {key}", file=sys.stderr)
    for asset_path, ops in per_file.items():
        target = os.path.join(out_dir, asset_path.lstrip("/") + ".patch")
        os.makedirs(os.path.dirname(target), exist_ok=True)
        with open(target, "w", encoding="utf-8") as fh:
            json.dump(guarded(ops), fh, ensure_ascii=False, indent=1)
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


def load_tables(paths):
    """Merge several tables into one; an earlier table wins on the same key."""
    merged = {"schema_version": 1, "language": None, "entries": {}}
    for path in paths:
        with open(path, encoding="utf-8") as fh:
            table = json.load(fh)
        if table.get("schema_version") != 1:
            raise SystemExit(f"{path}: unsupported table schema_version {table.get('schema_version')}")
        lang = table.get("language", "cs")
        if merged["language"] not in (None, lang):
            raise SystemExit(f"{path}: language {lang} differs from {merged['language']}")
        merged["language"] = lang
        for key, entry in table.get("entries", {}).items():
            merged["entries"].setdefault(key, entry)
    merged["language"] = merged["language"] or "cs"
    return merged


def main(argv):
    args = [a for a in argv[1:] if not a.startswith("--")]
    if len(args) < 2:
        print(__doc__)
        return 2
    table_paths, out_dir = args[:-1], args[-1]
    include_draft = "--include-draft" in argv[1:]
    table = load_tables(table_paths)
    clean_generated(out_dir)
    per_file = build(table, out_dir, include_draft)
    with open(os.path.join(out_dir, GENERATED_MARKER), "w", encoding="utf-8") as fh:
        fh.write("\n".join(p.lstrip("/") + ".patch" for p in sorted(per_file)))
    total = sum(len(v) for v in per_file.values())
    all_entries = len(table.get("entries", {}))
    print(f"patch files: {len(per_file)}  operations: {total}  translated: {total}/{all_entries} ({(100 * total // all_entries) if all_entries else 0}%)"
          + ("  [draft included]" if include_draft else ""))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
