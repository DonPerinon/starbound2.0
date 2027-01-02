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
      [--skip-files-in <dir>]...   (repeatable; vanilla: skip assets FU replaces whole, --skip-files-in <unpacked FU>)
      [--base-assets <dir>]        (unpacked base game; FU: addresses what FU appends to quest pools)
      [--skip-ext <.ext>]...       (repeatable; leave out files with this extension)
  Our own mod (names and descriptions of its items, objects and codex books; its .config files
  are UI strings that sb2_i18n translates at runtime, in mod/configs/lang):
  python3 tools/fu_i18n/extract_strings.py mod translations/sb2_cs.json --source starbound-2.0 --skip-ext .config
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
# Keys whose value is player-visible text, also as a (nested) list of strings:
# any key ending in "description" (race descriptions of FU and modded races,
# lowercase variants in .matitem, turnInDescription, shortDescription in .tech) plus these.
DESCRIPTION_KEY_RE = re.compile(r"description$", re.I)
TEXT_KEYS = {
    "chatOptions", "contentPages", "longContentPages", "failMessage", "notOnPlanetMessage",
    "charGenTextLabels", "subTitle", "tooltip", "weaponType",
    # player.config notifications (in-game 2026-12-12: "Learned to craft:" stayed English)
    "blueprintUnlock", "blueprintAlreadyKnown", "collectableUnlock",
}
# Subtrees that hold dialogue or UI strings under arbitrary keys (species names, moods,
# research ids...). Inside them only sentence-like strings are taken, never paths or ids.
SUBTREE_KEYS = {"dialog", "converse", "wakeUp", "wakePlayer", "outOfRangeText", "statuses",
                "descriptions", "strings"}
# Asset folders where every sentence-like string is dialogue.
SUBTREE_DIRS = ("/dialog/",)
LETTERS_RE = re.compile(r"[A-Za-z]{2}")


def has_letter(value):
    """Placeholders such as "0", "%" or "-" in tooltip labels are not translatable."""
    return any(c.isalpha() for c in value)


def is_text_key(key):
    return key in FIELDS or key in TEXT_KEYS or bool(DESCRIPTION_KEY_RE.search(key))


LABEL_WORD_RE = re.compile(r"^[A-Z][A-Za-z0-9'&-]*$")


def is_label_word(value):
    """A single capitalised word such as a research tree or immunity name ("Craftsmanship",
    "^#FDBE4B;Burning"). Ids are lower case or contain / _ . so they never match."""
    return bool(LABEL_WORD_RE.match(TAG_STRIP_RE.sub("", value).strip()))


TAG_STRIP_RE = re.compile(r"\^[^;^]*;")


def is_sentence(value):
    """A string with letters and whitespace that is not a path: dialogue, not an id."""
    s = value.strip()
    return (not s.startswith("/") and any(c.isspace() for c in s)
            and bool(LETTERS_RE.search(s)))
# Asset extensions that hold JSON with translatable fields.
EXTENSIONS = (
    ".item", ".object", ".consumable", ".matitem", ".liquitem", ".thrownitem", ".activeitem",
    ".augment", ".back", ".chest", ".head", ".legs", ".beamaxe", ".codex", ".questtemplate",
    ".tech", ".currency", ".material", ".liquid", ".monstertype", ".npctype", ".config",
    ".recipe", ".treasurepools", ".statuseffect", ".harvestingtool", ".miningtool",
    ".flashlight", ".instrument", ".painttool", ".wiretool", ".tillingtool", ".inspectiontool",
    ".projectile", ".vehicle", ".species", ".radiomessages", ".cinematic", ".dialog",
    ".tooltip", ".weaponability",
)
# Item category labels shown in tooltips ("broadsword" -> "Broadsword"). Mods add labels
# with a patch, which is read as if its ops were the file itself.
CATEGORIES = "/items/categories.config"
# Word tables the quest scripts substitute into texts (<giver.pronoun.subject>, objective
# lines, <spawnPoint.direction>). Their keys are arbitrary and many values are one word,
# so the generic walk misses them. FU adds an objective line by patch.
QUESTS = "/quests/quests.config"
QUEST_WORD_TABLES = ("pronouns", "objectiveDescriptions")
# Generated quests (/scripts/quest/text_generation.lua): scriptConfig.generatedText holds
# title/text/goalText/completionText/failureText variants nested by arc position and species
# ({"first": {"floran": [..], "default": [..]}} or a plain list), and "fluff": a list of
# [tagName, [words...]] pairs substituted into those sentences; only the words are text.
GENERATED_TEXT = "generatedText"
# Note and parcel templates a generated quest fills with the same tags.
QUEST_NOTE_KEYS = ("treasureNote", "crimeNotice", "secretNote", "responseNote", "parcelName",
                   "parcelDescription")
# Quest location names (<spawnPoint>, <treasureLocation>): /<dungeon>/<location>/name.
# Mods add dungeons by patch (FU adds /fuencounters... as whole objects).
LOCATIONS = "/quests/generated/locations.config"
# Quest parameter pools whose "name" is shown in quest text (<threat>, <monster>, themes,
# weapon kinds). Other pools hold item ids in "name". Mods append entries by patch ("/0/1/-").
POOLS_DIR = "/quests/generated/pools/"
TEXT_POOLS = ("buildingthemes.config", "capturablemonsters.config", "guardthemes.config",
              "monsterthreats.config", "npcthreats.config", "singlemonsterthreats.config",
              "singlenpcthreats.config", "tradablemonsters.config", "weapon.config")
# Pools of [text, item] pairs whose text is a quest parameter shown as is ("<adjective>").
PAIR_POOLS = ("hatadjectives.config",)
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


def collect_strings(node, pointer, out, sentences_only):
    """All non-empty strings in a value (string, or nested lists/dicts of strings)."""
    if isinstance(node, str):
        if has_letter(node) and (not sentences_only or is_sentence(node)):
            out.append((pointer, node))
    elif isinstance(node, list):
        for i, value in enumerate(node):
            collect_strings(value, pointer + "/" + str(i), out, sentences_only)
    elif isinstance(node, dict):
        for key, value in node.items():
            collect_strings(value, pointer + "/" + escape_pointer(key), out, sentences_only)


def generated_text_strings(node, pointer, out):
    """Every variant of a generatedText block; of "fluff" only the word pools."""
    for field, value in node.items():
        child = pointer + "/" + escape_pointer(field)
        if field == "fluff" and isinstance(value, list):
            for i, entry in enumerate(value):
                if isinstance(entry, list) and len(entry) == 2 and isinstance(entry[1], list):
                    collect_strings(entry[1], "%s/%d/1" % (child, i), out, sentences_only=False)
        else:
            collect_strings(value, child, out, sentences_only=False)


def collect_names(node, pointer, out):
    """Every string "name" member in a tree (location names, quest pool names)."""
    if isinstance(node, dict):
        for key, value in node.items():
            child = pointer + "/" + escape_pointer(key)
            if key == "name" and isinstance(value, str):
                if has_letter(value):
                    out.append((child, value))
            else:
                collect_names(value, child, out)
    elif isinstance(node, list):
        for i, value in enumerate(node):
            collect_names(value, pointer + "/" + str(i), out)


def is_text_pool(asset_path):
    return asset_path.startswith(POOLS_DIR) and asset_path[len(POOLS_DIR):] in TEXT_POOLS + PAIR_POOLS


def pair_pool_strings(data, out):
    """[[weight, [[text, item], ...]], ...]: the text of each pair."""
    for i, group in enumerate(data if isinstance(data, list) else []):
        if isinstance(group, list) and len(group) == 2 and isinstance(group[1], list):
            for j, pair in enumerate(group[1]):
                if isinstance(pair, list) and pair and isinstance(pair[0], str) and has_letter(pair[0]):
                    out.append(("/%d/1/%d/0" % (i, j), pair[0]))


def _iter_ops(ops):
    for op in ops if isinstance(ops, list) else []:
        if isinstance(op, list):
            yield from _iter_ops(op)
        elif isinstance(op, dict):
            yield op


def resolve_pointer(node, pointer):
    for token in [t.replace("~1", "/").replace("~0", "~") for t in pointer.split("/")[1:]]:
        if isinstance(node, list) and token.isdigit() and int(token) < len(node):
            node = node[int(token)]
        elif isinstance(node, dict) and token in node:
            node = node[token]
        else:
            return None
    return node


def _named_patch_strings(ops, base=None):
    """(pointer, name) for names a mod adds to locations or quest pools by patch.
    An append ("/0/1/-") is addressed by its index in the patched list, counted from the
    length of that list in base (the unpatched asset); without base appends are left out
    (returned as the second value, a count)."""
    found, skipped, appended = [], 0, {}
    for op in _iter_ops(ops):
        if op.get("op") not in ("add", "replace"):
            continue
        path = str(op.get("path", ""))
        if path.endswith("/-"):
            parent = path[:-2]
            target = resolve_pointer(base, parent) if base is not None else None
            if not isinstance(target, list):
                skipped += 1
                continue
            index = appended.get(parent, len(target))
            appended[parent] = index + 1
            path = "%s/%d" % (parent, index)
        collect_names(op.get("value"), path, found)
    return found, skipped


def walk(node, pointer, out, in_subtree=False):
    if isinstance(node, dict):
        for key, value in node.items():
            child = pointer + "/" + escape_pointer(key)
            if key == GENERATED_TEXT and isinstance(value, dict):
                generated_text_strings(value, child, out)
            elif key in FIELDS and isinstance(value, str):
                if has_letter(value):
                    out.append((child, value))
            elif is_text_key(key) and isinstance(value, (str, list)):
                collect_strings(value, child, out, sentences_only=False)
            elif key == "value" and node.get("type") == "label" and isinstance(value, str):
                if has_letter(value):   # "0", "...", "19/99" placeholders are not text
                    out.append((child, value))
            elif key == "hint" and node.get("type") == "textbox" and isinstance(value, str):
                # placeholder text of a search / name box ("Search" in crafting windows,
                # in-game 2026-12-13 it stayed English)
                if has_letter(value):
                    out.append((child, value))
            elif in_subtree or key in SUBTREE_KEYS:
                if isinstance(value, str):
                    # single-word names: research trees (/strings/trees/x), immunities (.../name)
                    named = key == "name" or pointer.endswith("/trees")
                    if in_subtree and (is_sentence(value) or (named and is_label_word(value))):
                        out.append((child, value))
                else:
                    walk(value, child, out, in_subtree=True)
            else:
                walk(value, child, out, in_subtree)
    elif isinstance(node, list):
        for i, value in enumerate(node):
            if in_subtree and isinstance(value, str):
                if is_sentence(value):
                    out.append((pointer + "/" + str(i), value))
            else:
                walk(value, pointer + "/" + str(i), out, in_subtree)


def _category_patch_labels(ops):
    """(pointer, text) for every add/replace of a /labels/<key> string in a patch file
    (a list of ops, or a list of op lists)."""
    for op in ops if isinstance(ops, list) else []:
        if isinstance(op, list):
            yield from _category_patch_labels(op)
        elif (isinstance(op, dict) and op.get("op") in ("add", "replace")
              and str(op.get("path", "")).startswith("/labels/") and isinstance(op.get("value"), str)):
            yield op["path"], op["value"]


def _tooltip_patch_labels(ops):
    """(pointer, text) for label texts a mod adds to a tooltip by patch (FU adds
    "Damage:", "Attack Speed:", "Tier"... this way): add of a label object with a
    string "value", or add/replace of a ".../value" string."""
    for op in ops if isinstance(ops, list) else []:
        if isinstance(op, list):
            yield from _tooltip_patch_labels(op)
            continue
        if not isinstance(op, dict) or op.get("op") not in ("add", "replace"):
            continue
        path, value = str(op.get("path", "")), op.get("value")
        if isinstance(value, dict) and isinstance(value.get("value"), str) and has_letter(re.sub(r"\^[^;]*;", "", value["value"])):
            yield path + "/value", value["value"]
        elif path.endswith("/value") and isinstance(value, str) and has_letter(re.sub(r"\^[^;]*;", "", value)):
            yield path, value


def _quest_word_strings(data):
    out = []
    if not isinstance(data, dict):
        return out
    for key in QUEST_WORD_TABLES:
        collect_strings(data.get(key, {}), "/" + key, out, sentences_only=False)
    for i, direction in enumerate(data.get("directions", [])):
        collect_strings(direction.get("descriptions", []), "/directions/%d/descriptions" % i,
                        out, sentences_only=False)
    return out


def _quest_patch_strings(ops):
    """(pointer, text) a mod adds to the quest word tables by patch."""
    for op in ops if isinstance(ops, list) else []:
        if isinstance(op, list):
            yield from _quest_patch_strings(op)
        elif isinstance(op, dict) and op.get("op") in ("add", "replace"):
            path = str(op.get("path", ""))
            if path.split("/")[1:2] and path.split("/")[1] in QUEST_WORD_TABLES:
                found = []
                collect_strings(op.get("value"), path, found, sentences_only=False)
                yield from found


def iter_assets(root):
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = sorted(d for d in dirnames if d not in SKIP_DIRS)
        for name in sorted(filenames):
            full = os.path.join(dirpath, name)
            asset_path = "/" + os.path.relpath(full, root).replace(os.sep, "/")
            if (name.lower().endswith(EXTENSIONS) or name == "categories.config.patch"
                    or name.lower().endswith(".tooltip.patch") or name == "quests.config.patch"
                    or asset_path == LOCATIONS + ".patch"
                    or is_text_pool(asset_path[: -len(".patch")])):
                yield asset_path, full


def extract(root, skip_files_in=None, base_assets=None, skip_exts=()):
    """skip_files_in: a dir or a list of dirs; assets that also exist as a file in one of
    them are left out (another source, e.g. FU, has them and its own table covers them).
    skip_exts: extensions left out (".config" for our mod: its UI strings go through sb2_i18n).
    base_assets: unpacked base game, needed to address what a mod appends to a quest pool."""
    if isinstance(skip_files_in, str):
        skip_files_in = [skip_files_in]
    entries = {}
    skipped = []
    unaddressed = 0
    skip_exts = tuple(e.lower() for e in skip_exts)
    for asset_path, full in iter_assets(root):
        if skip_exts and asset_path.lower().endswith(skip_exts):
            continue
        if skip_files_in and any(os.path.isfile(os.path.join(d, asset_path.lstrip("/"))) for d in skip_files_in):
            continue
        data = load_json_lenient(full)
        if data is None:
            skipped.append(asset_path)
            continue
        found = []
        if asset_path == CATEGORIES + ".patch":
            asset_path = CATEGORIES
            found = list(_category_patch_labels(data))
        elif asset_path.lower().endswith(".tooltip.patch"):
            asset_path = asset_path[: -len(".patch")]
            found = list(_tooltip_patch_labels(data))
        elif asset_path == QUESTS + ".patch":
            asset_path = QUESTS
            found = list(_quest_patch_strings(data))
        elif asset_path == LOCATIONS + ".patch" or is_text_pool(asset_path[: -len(".patch")]):
            asset_path = asset_path[: -len(".patch")]
            base = None
            if base_assets and os.path.isfile(os.path.join(base_assets, asset_path.lstrip("/"))):
                base = load_json_lenient(os.path.join(base_assets, asset_path.lstrip("/")))
            found, missed = _named_patch_strings(data, base)
            unaddressed += missed
        elif asset_path == CATEGORIES:
            collect_strings(data.get("labels", {}), "/labels", found, sentences_only=False)
        elif is_text_pool(asset_path) and asset_path[len(POOLS_DIR):] in PAIR_POOLS:
            pair_pool_strings(data, found)
        elif asset_path == LOCATIONS or is_text_pool(asset_path):
            collect_names(data, "", found)
        else:
            walk(data, "", found, in_subtree=asset_path.startswith(SUBTREE_DIRS))
            ability = data.get("ability") if asset_path.endswith(".weaponability") else None
            if isinstance(ability, dict) and isinstance(ability.get("name"), str) and ability["name"].strip():
                found.append(("/ability/name", ability["name"]))
            if asset_path == QUESTS:
                found.extend(_quest_word_strings(data))
            script_config = data.get("scriptConfig") if asset_path.endswith(".questtemplate") else None
            if isinstance(script_config, dict):
                for key in QUEST_NOTE_KEYS:
                    if key in script_config:
                        collect_strings(script_config[key], "/scriptConfig/" + key, found, sentences_only=False)
        for pointer, text in found:
            entries[asset_path + "|" + pointer] = text
    if unaddressed:
        print(f"note: {unaddressed} quest pool appends left out (pass --base-assets <unpacked base game>)",
              file=sys.stderr)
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
    skip_files_in = [argv[i + 1] for i, a in enumerate(argv) if a == "--skip-files-in"]
    base_assets = argv[argv.index("--base-assets") + 1] if "--base-assets" in argv else None
    skip_exts = [argv[i + 1] for i, a in enumerate(argv) if a == "--skip-ext"]
    old = None
    if os.path.exists(table_path):
        with open(table_path, encoding="utf-8") as fh:
            old = json.load(fh)
    entries, skipped = extract(root, skip_files_in, base_assets, skip_exts)
    table, stats = merge(old, entries, source, lang)
    with open(table_path, "w", encoding="utf-8") as fh:
        json.dump(table, fh, ensure_ascii=False, indent=1, sort_keys=True)
    print(f"strings: {len(entries)}  new: {stats['new']}  kept: {stats['kept']}  stale: {stats['stale']}  removed: {stats['removed']}  unparsable files: {len(skipped)}")
    for path in skipped[:20]:
        print("  skipped:", path)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
