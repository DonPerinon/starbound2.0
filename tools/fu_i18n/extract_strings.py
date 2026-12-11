#!/usr/bin/env python3
"""Extract translatable strings from Starbound/FU asset JSON into a translation table.

Starbound has no localisation layer: UI text lives directly in asset JSON
(shortdescription, description, race descriptions, quest text...). A translation
is therefore a patch mod that overwrites those fields (RFC 6902 patches).

This tool walks an unpacked asset tree (FU repo or unpacked .pak), finds every
JSON-ish asset file and collects the fields listed in FIELDS into a single table:

    { "schema_version": 1,
      "source": "FrackinUniverse@<version>",
      "entries": { "<asset path>|<json pointer>": { "en": "...", "cs": "", "status": "todo" } } }

Running it again on a newer FU keeps existing translations, marks changed
English sources as "stale" and new ones as "todo", so the table survives FU updates.

Usage:
  python3 tools/fu_i18n/extract_strings.py <assets_dir> <table.json> [--source FU@6.4]
  python3 tools/fu_i18n/extract_strings.py tools/fu_i18n/fixture /tmp/t.json   (smoke test)
"""
import json, os, re, sys

# Field names (anywhere in the JSON tree) whose string values are player-visible text.
FIELDS = {
    "shortdescription", "description", "title", "text", "completionText", "failureText",
    "apexDescription", "avianDescription", "floranDescription", "glitchDescription",
    "humanDescription", "hylotlDescription", "novakidDescription", "fuDescription",
    "tooltipText", "displayName", "friendlyName", "label", "caption", "subtitle",
}
# Asset extensions that hold JSON with translatable fields.
EXTENSIONS = (
    ".item", ".object", ".consumable", ".matitem", ".liquitem", ".thrownitem", ".activeitem",
    ".augment", ".back", ".chest", ".head", ".legs", ".beamaxe", ".codex", ".questtemplate",
    ".tech", ".currency", ".material", ".liquid", ".monstertype", ".npctype", ".config",
    ".recipe", ".treasurepools", ".statuseffect", ".harvestingtool", ".miningtool",
    ".flashlight", ".instrument", ".painttool", ".wiretool", ".tillingtool", ".inspectiontool",
    ".projectile", ".vehicle", ".species", ".radiomessages", ".cinematic", ".dialog",
)
SKIP_DIRS = {".git", "node_modules", "_previewimage", "__pycache__"}
# One token at a time: a JSON string (kept as is), a // or /* */ comment (dropped),
# or a trailing comma before } or ] (dropped). Matching strings first means
# "//" or ", }" inside a string value is never touched.
_CLEAN_RE = re.compile(r'"(?:\\.|[^"\\])*"|//[^\n]*|/\*.*?\*/|,(?=\s*[}\]])', re.S)


def _clean(raw):
    return _CLEAN_RE.sub(lambda m: m.group(0) if m.group(0).startswith('"') else "", raw)


def load_json_lenient(path):
    """Starbound JSON often has // comments (also after values), /* */ comments,
    trailing commas and raw tabs/newlines inside strings."""
    with open(path, encoding="utf-8-sig", errors="replace") as fh:
        raw = fh.read()
    for attempt in (raw, _clean(raw)):
        try:
            # strict=False accepts control characters inside strings, as Starbound does.
            return json.loads(attempt, strict=False)
        except json.JSONDecodeError:
            continue
    return None


def escape_pointer(token):
    return str(token).replace("~", "~0").replace("/", "~1")


def walk(node, pointer, out):
    if isinstance(node, dict):
        for key, value in node.items():
            child = pointer + "/" + escape_pointer(key)
            if key in FIELDS and isinstance(value, str) and value.strip():
                out.append((child, value))
            else:
                walk(value, child, out)
    elif isinstance(node, list):
        for i, value in enumerate(node):
            walk(value, pointer + "/" + str(i), out)


def iter_assets(root):
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = sorted(d for d in dirnames if d not in SKIP_DIRS)
        for name in sorted(filenames):
            if name.lower().endswith(EXTENSIONS):
                full = os.path.join(dirpath, name)
                yield "/" + os.path.relpath(full, root).replace(os.sep, "/"), full


def extract(root):
    entries = {}
    skipped = []
    for asset_path, full in iter_assets(root):
        data = load_json_lenient(full)
        if data is None:
            skipped.append(asset_path)
            continue
        found = []
        walk(data, "", found)
        for pointer, text in found:
            entries[asset_path + "|" + pointer] = text
    return entries, skipped


def merge(old_table, new_entries, source, lang):
    old = old_table.get("entries", {}) if old_table else {}
    merged = {}
    stats = {"new": 0, "kept": 0, "stale": 0, "removed": 0}
    for key, en in new_entries.items():
        prev = old.get(key)
        if prev is None:
            merged[key] = {"en": en, lang: "", "status": "todo"}
            stats["new"] += 1
        elif prev.get("en") != en:
            merged[key] = {"en": en, lang: prev.get(lang, ""), "status": "stale", "en_previous": prev.get("en")}
            stats["stale"] += 1
        else:
            merged[key] = prev
            stats["kept"] += 1
    stats["removed"] = len(set(old) - set(new_entries))
    return {"schema_version": 1, "source": source, "language": lang, "entries": merged}, stats


def main(argv):
    if len(argv) < 3:
        print(__doc__)
        return 2
    root, table_path = argv[1], argv[2]
    source = "unknown"
    lang = "cs"
    if "--source" in argv:
        source = argv[argv.index("--source") + 1]
    if "--lang" in argv:
        lang = argv[argv.index("--lang") + 1]
    old = None
    if os.path.exists(table_path):
        with open(table_path, encoding="utf-8") as fh:
            old = json.load(fh)
    entries, skipped = extract(root)
    table, stats = merge(old, entries, source, lang)
    with open(table_path, "w", encoding="utf-8") as fh:
        json.dump(table, fh, ensure_ascii=False, indent=1, sort_keys=True)
    print(f"strings: {len(entries)}  new: {stats['new']}  kept: {stats['kept']}  stale: {stats['stale']}  removed: {stats['removed']}  unparsable files: {len(skipped)}")
    for path in skipped[:20]:
        print("  skipped:", path)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
