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
  python3 tools/fu_i18n/build_patches.py <table.json> [<table2.json> ...] <out_mod_dir> [--include-draft] [--mode patch|table]

--mode patch (default): the .patch files above; works on vanilla Starbound and OpenStarbound.
--mode table (OpenStarbound only): no patches; instead one compact data file
<out_mod_dir>/sb2_fu_cs_strings/translations.json (split into translations_<c>.json by the
first letter of the asset path when over TABLE_MAX_BYTES) that the postLoad script
scripts/assets/sb2_fu_cs_onload.lua applies. Vanilla ignores the script, so a table build
shows English there: build the mode for the engine the mod is going to run on.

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
        if "expect" in op:
            # the node must still hold the English text (see VALUE_GUARDED)
            op = dict(op)
            sets.append([{"op": "test", "path": op["path"], "value": op.pop("expect")}, op])
            continue
        need = op["path"] if op["op"] == "replace" else op["path"].rsplit("/", 1)[0]
        sets.append([{"op": "test", "path": need}, op])
    return sets


# Assets whose pointers count list entries a mod appended (FU adds quest threats with
# "/0/1/-"; the extractor numbers them from the base game list). Another mod appending first
# shifts them, so their op also tests the English value and is skipped when it differs.
VALUE_GUARDED = ("/quests/generated/pools/",)


def select_entries(table, include_draft=False):
    """Translated entries to emit: [(asset_path, pointer, en, cs_font_safe)] sorted by key.
    Skips todo/stale, empty cs and tag mismatches (warning on stderr). Shared by both modes."""
    entries = table.get("entries", {})
    lang = table.get("language", "cs")
    allowed = {"done", "draft"} if include_draft else {"done"}
    out = []
    for key, entry in sorted(entries.items()):
        asset_path, pointer = key.split("|", 1)
        text = entry.get(lang, "")
        if entry.get("status") not in allowed or not text.strip():
            continue
        if not tags_match(entry.get("en", ""), text):
            print(f"warning: tag mismatch, skipped {key}", file=sys.stderr)
            continue
        out.append((asset_path, pointer, entry.get("en", ""), font_safe(text)))
    return out


def build(table, out_dir, include_draft=False):
    per_file = {}
    for asset_path, pointer, en, cs in select_entries(table, include_draft):
        op = {"op": patch_op(pointer), "path": pointer, "value": cs}
        if asset_path.startswith(VALUE_GUARDED):
            op["expect"] = en
        per_file.setdefault(asset_path, []).append(op)
    for asset_path, ops in per_file.items():
        target = os.path.join(out_dir, asset_path.lstrip("/") + ".patch")
        os.makedirs(os.path.dirname(target), exist_ok=True)
        with open(target, "w", encoding="utf-8") as fh:
            json.dump(guarded(ops), fh, ensure_ascii=False, indent=1)
    return per_file


# One data file stays comfortably small for the engine's JSON parser; bigger builds are
# split by the first letter of the asset path (the script reads every translations*.json).
TABLE_MAX_BYTES = 16 * 1024 * 1024
TABLE_DIR = "sb2_fu_cs_strings"


def build_table(table, out_dir, include_draft=False, max_bytes=TABLE_MAX_BYTES):
    """OpenStarbound onLoad data: {"schema_version":1,"language":..,"assets":{path:[[pointer,en,cs],..]}}.
    "en" is the guard: the script only replaces a value that still equals it (another mod
    that changed the text keeps its version). Returns (per_file, written relative paths)."""
    per_file = {}
    for asset_path, pointer, en, cs in select_entries(table, include_draft):
        per_file.setdefault(asset_path, []).append([pointer, en, cs])
    lang = table.get("language", "cs")

    def dump(assets):
        return json.dumps({"schema_version": 1, "language": lang, "assets": assets},
                          ensure_ascii=False, separators=(",", ":"))

    parts = {"translations.json": dump(per_file)}
    if len(parts["translations.json"].encode("utf-8")) > max_bytes:
        groups = {}
        for asset_path, rows in per_file.items():
            groups.setdefault(asset_path.lstrip("/")[:1].lower() or "_", {})[asset_path] = rows
        parts = {}
        for letter, assets in sorted(groups.items()):
            name = "translations_%s.json" % (letter if letter.isalnum() else "x%02x" % ord(letter))
            parts[name] = dump(assets)
        for name, text in parts.items():
            if len(text.encode("utf-8")) > max_bytes:
                raise SystemExit(f"{name} is over {max_bytes} bytes; split by a finer key")
    os.makedirs(os.path.join(out_dir, TABLE_DIR), exist_ok=True)
    written = []
    for name, text in parts.items():
        rel = TABLE_DIR + "/" + name
        with open(os.path.join(out_dir, rel), "w", encoding="utf-8") as fh:
            fh.write(text)
        written.append(rel)
    return per_file, written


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
    argv = list(argv)
    mode = "patch"
    if "--mode" in argv:
        i = argv.index("--mode")
        if i + 1 >= len(argv) or argv[i + 1] not in ("patch", "table"):
            raise SystemExit("--mode needs patch or table")
        mode = argv[i + 1]
        del argv[i:i + 2]
    args = [a for a in argv[1:] if not a.startswith("--")]
    if len(args) < 2:
        print(__doc__)
        return 2
    table_paths, out_dir = args[:-1], args[-1]
    include_draft = "--include-draft" in argv[1:]
    table = load_tables(table_paths)
    clean_generated(out_dir)
    os.makedirs(out_dir, exist_ok=True)
    if mode == "table":
        per_file, written = build_table(table, out_dir, include_draft)
        listed = written
    else:
        per_file = build(table, out_dir, include_draft)
        listed = [p.lstrip("/") + ".patch" for p in sorted(per_file)]
    with open(os.path.join(out_dir, GENERATED_MARKER), "w", encoding="utf-8") as fh:
        fh.write("\n".join(listed))
    total = sum(len(v) for v in per_file.values())
    all_entries = len(table.get("entries", {}))
    pct = (100 * total // all_entries) if all_entries else 0
    tail = "  [draft included]" if include_draft else ""
    if mode == "table":
        size = sum(os.path.getsize(os.path.join(out_dir, r)) for r in written)
        print(f"table files: {len(written)}  assets: {len(per_file)}  entries: {total}  bytes: {size}  translated: {total}/{all_entries} ({pct}%)" + tail)
    else:
        print(f"patch files: {len(per_file)}  operations: {total}  translated: {total}/{all_entries} ({pct}%)" + tail)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
