#!/usr/bin/env python3
"""FU/vanilla compatibility check of the mod content (docs/content-v05.md section 3), stdlib only.

  python tools/check_content_compat.py                 check (hash change in the lock = warning)
  python tools/check_content_compat.py --strict-lock   hash or FU version change = error (release)
  python tools/check_content_compat.py --update-lock   rewrite tools/fu_content_refs.json

Rules: R1 sb2_ ids and paths, R2 no path shared with vanilla/FU, R3 no id collision, R4 no copied PNG,
R6 no materials/biomes/weather, R7/R7a patches only add/test and guarded, R8 recipes only for our
items and no patches of FU recipes, R13 recipe inputs and groups exist, R14 item prices, LOCK every
referenced vanilla/FU asset and item exists and matches tools/fu_content_refs.json.
Env: SB2_VANILLA_DIR, SB2_FU_DIR. Exit: 0 ok, 1 errors, 2 an unpacked tree is missing.
"""
import argparse
import hashlib
import json
import os
import re
import sys
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import check_engine_compat as engine  # noqa: E402

REPO = os.path.dirname(HERE)
ID_KEYS = {".object": "objectName", ".npctype": "type", ".codex": "id", ".stagehand": "type",
           ".monstertype": "type", ".questtemplate": "id"}
ITEM_EXTS = (".item", ".activeitem", ".consumable", ".head", ".chest", ".legs", ".back", ".thrownitem",
             ".matitem", ".liqitem", ".augment", ".beamaxe", ".flashlight", ".miningtool", ".harvestingtool",
             ".tillingtool", ".painttool", ".wiretool", ".inspectiontool", ".instrument", ".currency",
             ".unlock", ".codexitem")
FORBIDDEN_EXTS = (".material", ".matmod", ".liquid", ".biome", ".weather", ".surfacebiome",
                  ".undergroundbiome", ".corebiome", ".spacebiome", ".terrain")
REF_EXTS = (".png", ".config", ".lua", ".object", ".item", ".animation", ".frames", ".behavior", ".ogg")
REF_RE = re.compile(r'"(/[^"\\\s:?<>%{}]+\.(?:' + "|".join(e[1:] for e in REF_EXTS) + r'))(?=["?:])', re.I)
NAME_RE = re.compile(r'"(itemName|objectName)"\s*:\s*"([^"]+)"')


def read_bytes(path):
    with open(path, "rb") as fh:
        return fh.read()


def read_many(paths):
    """[(path, bytes)] read in parallel: tens of thousands of small files, I/O bound."""
    with ThreadPoolExecutor(max_workers=16) as pool:
        return list(zip(paths, pool.map(read_bytes, paths)))


def load_json(path):
    text = engine.strip_json_comments(read_bytes(path).decode("utf-8-sig", "replace"))
    return json.loads(re.sub(r",(\s*[}\]])", r"\1", text), strict=False)


def sha(path):
    return hashlib.sha256(read_bytes(path)).hexdigest()


class Tree:
    """Index of one unpacked asset tree."""

    def __init__(self, root):
        self.root = root
        self.files = {}  # lower-case relative path -> absolute path
        for dp, dns, fns in os.walk(root):
            dns[:] = [d for d in dns if d not in (".git", "__pycache__")]
            rel = os.path.relpath(dp, root).replace(os.sep, "/")
            for fn in fns:
                r = fn if rel == "." else rel + "/" + fn
                self.files[r.lower()] = os.path.join(dp, fn)
        self._ids = None
        self._groups = None
        self._png_sizes = None

    def get(self, rel):
        return self.files.get(rel.lstrip("/").lower())

    def ids(self):
        """{name: path} of items and objects."""
        if self._ids is None:
            self._ids = {}
            wanted = (".object", ".codex") + ITEM_EXTS
            for path, data in read_many([p for rel, p in self.files.items() if rel.endswith(wanted)]):
                if not path.lower().endswith(".codex"):
                    m = NAME_RE.search(data.decode("utf-8", "replace"))
                    if m:
                        self._ids.setdefault(m.group(2), path)
                else:
                    m = re.search(rb'"id"\s*:\s*"([^"]+)"', data)
                    if m:
                        self._ids.setdefault(m.group(1).decode() + "-codex", path)
        return self._ids

    def groups(self):
        if self._groups is None:
            self._groups = set()
            for _, data in read_many([p for rel, p in self.files.items() if rel.endswith(".recipe")]):
                    m = re.search(rb'"groups"\s*:\s*\[([^\]]*)\]', data)
                    if m:
                        self._groups.update(g.decode() for g in re.findall(rb'"([^"]+)"', m.group(1)))
        return self._groups

    def png_by_size(self):
        if self._png_sizes is None:
            self._png_sizes = {}
            for rel, path in self.files.items():
                if rel.endswith(".png"):
                    self._png_sizes.setdefault(os.path.getsize(path), []).append(path)
        return self._png_sizes


class Check:
    def __init__(self, repo, vanilla, fu, cfg, extra=()):
        self.repo, self.cfg = repo, cfg
        self.fu, self.vanilla = Tree(fu), Tree(vanilla)
        self.extra = [Tree(e) for e in extra]
        self.errors, self.warnings = [], []
        self.mods = []  # (scope name, Tree)
        for scope in cfg["scopes"]:
            d = os.path.join(repo, scope)
            if os.path.isdir(d):
                tree = Tree(d)
                for rel in list(tree.files):
                    if rel.startswith("tests/"):
                        del tree.files[rel]
                self.mods.append((scope, tree))

    def error(self, rule, where, msg):
        self.errors.append("%s: [%s] %s" % (where, rule, msg))

    def warn(self, rule, where, msg):
        self.warnings.append("%s: [%s] %s" % (where, rule, msg))

    # FU first: its file wins over vanilla
    def foreign(self, rel):
        return self.fu.get(rel) or self.vanilla.get(rel)

    def foreign_id(self, name):
        return self.fu.ids().get(name) or self.vanilla.ids().get(name)

    def mod_files(self):
        for scope, tree in self.mods:
            for rel, path in sorted(tree.files.items()):
                real = os.path.relpath(path, tree.root).replace(os.sep, "/")
                yield scope, real, path

    def json_of(self, rule, where, path):
        try:
            return load_json(path)
        except ValueError as exc:
            self.error(rule, where, "cannot parse JSON: %s" % exc)
            return None

    def mod_ids(self):
        """[(id, where, ext)] of everything the mod defines."""
        out = []
        for scope, rel, path in self.mod_files():
            ext = os.path.splitext(rel)[1].lower()
            key = "itemName" if ext in ITEM_EXTS else ID_KEYS.get(ext)
            if key is None and ext != ".recipe":
                continue
            where = scope + "/" + rel
            d = self.json_of("R1", where, path)
            if not isinstance(d, dict):
                continue
            if ext == ".recipe":
                out.append(((d.get("output") or {}).get("item"), where, ext))
            elif d.get(key) is not None:
                out.append((d[key], where, ext))
        return out

    # --- rules
    def check_names(self):
        exceptions = self.cfg.get("prefix_path_exceptions", {})
        for scope, rel, _ in self.mod_files():
            where = scope + "/" + rel
            if rel.endswith(".patch"):
                continue
            if self.foreign(rel) and rel != "_metadata":
                self.error("R2", where, "a vanilla/FU file has the same path: it would be silently overwritten")
            if any(rel == e or (e.endswith("/") and rel.startswith(e)) for e in exceptions):
                continue
            if not any(part.startswith("sb2") for part in rel.split("/")):
                self.error("R1", where, "new file must live under sb2_*/ or be named sb2_*")
        for name, where, ext in self.mod_ids():
            full = name + "-codex" if ext == ".codex" else name
            if not str(name).startswith("sb2_"):
                self.error("R8" if ext == ".recipe" else "R1", where,
                           "recipe output %s is not ours (sb2_)" % name if ext == ".recipe"
                           else "id %s must start with sb2_" % name)
            elif ext != ".recipe":
                for tree in [self.fu, self.vanilla] + self.extra:
                    if full in tree.ids():
                        self.error("R3", where, "id %s already exists: %s" % (full, tree.ids()[full]))

    def check_assets(self):
        index = self.fu.png_by_size(), self.vanilla.png_by_size()
        for scope, rel, path in self.mod_files():
            low, where = rel.lower(), scope + "/" + rel
            if low.endswith(FORBIDDEN_EXTS):
                self.error("R6", where, "materials, biomes, liquids and weather are not allowed in the content")
            if low.endswith(".png"):
                mine = None
                for sizes in index:
                    for other in sizes.get(os.path.getsize(path), []):
                        mine = mine or sha(path)
                        if sha(other) == mine:
                            self.error("R4", where, "copy of %s: reference it by its absolute path" % other)
                            break

    def check_patches(self):
        for scope, rel, path in self.mod_files():
            if not rel.endswith(".patch"):
                continue
            where, target = scope + "/" + rel, rel[:-len(".patch")]
            doc = self.json_of("R7", where, path)
            if doc is None:
                continue
            sets = doc if doc and all(isinstance(s, list) for s in doc) else [doc]
            if target in self.cfg.get("engine_patches", {}):
                continue
            base = self.foreign(target)
            if base is None and not any(t.get(target) for _, t in self.mods):
                self.error("R7", where, "patch target %s does not exist in vanilla, FU or the mod" % target)
                continue
            if base is None:
                continue  # patch of our own file
            if target.startswith("recipes/"):
                self.error("R8", where, "patching a vanilla/FU recipe is not allowed")
            if os.path.splitext(target)[1].lower() in ITEM_EXTS:
                if any(op.get("op") == "add" and not str(op.get("path", "")).startswith("/scripts")
                       for s in sets for op in s):
                    self.error("R8", where, "patches of vanilla/FU items may only add /scripts")
            data = None
            for ops in sets:
                guards = {op.get("path") for op in ops if op.get("op") == "test" and op.get("inverse") is True}
                present = {op.get("path") for op in ops if op.get("op") == "test" and not op.get("inverse")}
                for op in ops:
                    kind, pointer = op.get("op"), str(op.get("path", ""))
                    if kind not in ("add", "test"):
                        self.error("R7", where, "operation %s %s: only add and test are allowed" % (kind, pointer))
                        continue
                    if kind != "add" or pointer.endswith("/-") or pointer in guards:
                        continue
                    if data is None:
                        data = self.json_of("R7a", where, base)
                    last = pointer.rsplit("/", 1)[-1]
                    if last.isdigit():
                        continue  # insert into a list
                    if _exists(data, pointer):
                        self.error("R7a", where, "add %s replaces a value that exists in %s" % (pointer, base))
                    elif not last.startswith("sb2") and pointer.rsplit("/", 1)[0] not in present:
                        self.error("R7a", where, "add %s needs a test with inverse=true (or an sb2 key)" % pointer)

    def check_recipes_and_prices(self):
        ours = {}
        for scope, rel, path in self.mod_files():
            ext = os.path.splitext(rel)[1].lower()
            key = "itemName" if ext in ITEM_EXTS else "objectName" if ext == ".object" else None
            if key:
                d = self.json_of("R14", scope + "/" + rel, path)
                if isinstance(d, dict) and d.get(key):
                    ours[d[key]] = (d, scope + "/" + rel)
            elif ext == ".codex":
                d = self.json_of("R14", scope + "/" + rel, path)
                if isinstance(d, dict) and d.get("id"):
                    ours[d["id"] + "-codex"] = (d.get("itemConfig") or {}, scope + "/" + rel)
        recipes = []
        for scope, rel, path in self.mod_files():
            if rel.endswith(".recipe"):
                d = self.json_of("R13", scope + "/" + rel, path)
                if isinstance(d, dict):
                    recipes.append((scope + "/" + rel, d))
        for where, d in recipes:
            for line in d.get("input", []):
                name = line.get("item") or line.get("name")
                if name not in ours and not self.foreign_id(name) and name != "money":
                    self.error("R13", where, "recipe input %s does not exist" % name)
            for group in d.get("groups", []):
                if not group.startswith("sb2_") and group not in self.fu.groups() and group not in self.vanilla.groups():
                    self.error("R13", where, "recipe group %s is not used by vanilla or FU" % group)
        self.check_item_config(ours, recipes)

    def price(self, name, ours):
        if name == "money":
            return 1
        if name in ours:
            return ours[name][0].get("price", 0)
        path = self.foreign_id(name)
        return load_json(path).get("price", 0) if path else None

    def check_item_config(self, ours, recipes):
        for scope, tree in self.mods:
            path = tree.get("configs/sb2_items.config")
            if not path:
                continue
            where = scope + "/configs/sb2_items.config"
            cfg = self.json_of("R14", where, path)
            if cfg is None:
                continue
            ratio = cfg.get("price_ratio_max", 0.8)
            for name, item in sorted(cfg.get("items", {}).items()):
                if item.get("class") != "crafted":
                    if name in ours and ours[name][0].get("price", 0) != 0:
                        self.error("R14", ours[name][1], "%s items must have price 0" % item.get("class"))
                    continue
                for rwhere, d in recipes:
                    out = d.get("output") or {}
                    if out.get("item") != name or name not in ours:
                        continue
                    total = sum((self.price(i.get("item") or i.get("name"), ours) or 0) * i.get("count", 1)
                                for i in d.get("input", []))
                    if ours[name][0].get("price", 0) * out.get("count", 1) > ratio * total:
                        self.error("R14", rwhere, "price of %s is above %s x the FU value of its inputs (%s)"
                                   % (name, ratio, total))
            for book in cfg.get("books", []):
                if book["item"] not in ours:
                    self.error("R14", where, "book %s has no codex in the mod" % book["item"])
                elif ours[book["item"]][0].get("price", 0) > 10:
                    self.error("R14", ours[book["item"]][1], "a codex book may cost at most 10 px")

    # --- lock
    def references(self):
        """(files {asset: abs path}, items [names], patched {target: abs path}) the mod takes from vanilla/FU."""
        files, items, patched = {}, {}, {}
        own = {rel for _, t in self.mods for rel in t.files}

        def item(name, where):
            if not name or str(name).startswith("sb2_") or name == "money":
                return
            if self.foreign_id(name) is None:
                self.error("LOCK", where, "item %s does not exist in vanilla or FU" % name)
            else:
                items[name] = True

        for scope, rel, path in self.mod_files():
            where, ext = scope + "/" + rel, os.path.splitext(rel)[1].lower()
            if ext == ".patch":
                target = rel[:-len(".patch")]
                if self.foreign(target):
                    patched["/" + target] = self.foreign(target)
            if ext in engine.SCAN_EXTS or ext in (".npctype", ".codex"):
                raw = read_bytes(path).decode("utf-8", "replace")
                if ext == ".lua":
                    strings = [s for _, s in engine.lex_lua(raw)[1]]
                    raw = " ".join('"%s"' % s for s in strings)
                else:
                    raw = engine.strip_json_comments(raw)
                for m in REF_RE.finditer(raw):
                    ref = m.group(1)
                    if ref.lstrip("/").lower() in own or "sb2-compat-ignore" in raw:
                        continue
                    if self.foreign(ref):
                        files[ref] = self.foreign(ref)
                    else:
                        self.error("LOCK", where, "referenced asset %s does not exist in vanilla or FU" % ref)
            if ext == ".recipe":
                d = self.json_of("LOCK", where, path)
                for line in (d or {}).get("input", []):
                    item(line.get("item") or line.get("name"), where)
        for scope, tree in self.mods:
            path = tree.get("configs/sb2_presence.config")
            if path:
                cfg = load_json(path)
                where = scope + "/configs/sb2_presence.config"
                for faction in cfg.get("factions", {}).values():
                    for tier in range(1, cfg.get("armor_tier_max", 6) + 1):
                        for part in ("head", "chest", "pants"):
                            item("%stier%d%s" % (faction["armor"], tier, part), where)
                for role in cfg.get("npc_roles", {}).values():
                    for weapon in role.get("weapons", {}).values():
                        item(weapon, where)
        return files, sorted(items), patched

    def fu_version(self):
        path = self.fu.get("_metadata")
        return load_json(path).get("version", "?") if path else "?"

    def lock(self):
        files, items, patched = self.references()
        return {"schema_version": 1, "fu_version": self.fu_version(),
                "files": {k: sha(v) for k, v in sorted(files.items())},
                "items": items,
                "patched": {k: sha(v) for k, v in sorted(patched.items())}}

    def check_lock(self, path, strict):
        current = self.lock()
        if not os.path.isfile(path):
            self.error("LOCK", path, "lock file is missing, run --update-lock")
            return
        locked = load_json(path)
        changed = self.error if strict else self.warn
        if locked.get("fu_version") != current["fu_version"]:
            changed("LOCK", "fu_content_refs", "FU version %s, lock has %s"
                    % (current["fu_version"], locked.get("fu_version")))
        for section in ("files", "patched"):
            old, new = locked.get(section, {}), current[section]
            for ref in sorted(set(old) ^ set(new)):
                self.error("LOCK", "fu_content_refs", "%s %s: lock is stale, run --update-lock" % (section, ref))
            for ref in sorted(set(old) & set(new)):
                if old[ref] != new[ref]:
                    changed("LOCK", "fu_content_refs", "%s changed in vanilla/FU: %s" % (section, ref))
        for ref in sorted(set(locked.get("items", [])) ^ set(current["items"])):
            self.error("LOCK", "fu_content_refs", "item %s: lock is stale, run --update-lock" % ref)

    def run(self):
        self.check_names()
        self.check_assets()
        self.check_patches()
        self.check_recipes_and_prices()


def _exists(data, pointer):
    for part in pointer.lstrip("/").split("/"):
        part = part.replace("~1", "/").replace("~0", "~")
        if isinstance(data, dict) and part in data:
            data = data[part]
        elif isinstance(data, list) and part.isdigit() and int(part) < len(data):
            data = data[int(part)]
        else:
            return False
    return True


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--repo", default=REPO)
    ap.add_argument("--vanilla", default=engine.DEFAULT_VANILLA)
    ap.add_argument("--fu", default=engine.DEFAULT_FU)
    ap.add_argument("--extra", action="append", default=[], help="unpacked mod of the group (id collisions, R3)")
    ap.add_argument("--config", default=os.path.join(HERE, "content_compat.json"))
    ap.add_argument("--lock", help="default: <repo>/tools/fu_content_refs.json")
    ap.add_argument("--update-lock", action="store_true")
    ap.add_argument("--strict-lock", action="store_true")
    a = ap.parse_args(argv)
    for d in [a.vanilla, a.fu] + a.extra:
        if not os.path.isdir(d):
            print("ERROR: asset tree missing: %s" % d)
            return 2
    lock_path = a.lock or os.path.join(a.repo, "tools", "fu_content_refs.json")
    check = Check(a.repo, a.vanilla, a.fu, load_json(a.config), a.extra)
    check.run()
    if a.update_lock:
        data = check.lock()
        if not check.errors:
            with open(lock_path, "w", encoding="utf-8", newline="\n") as fh:
                json.dump(data, fh, indent=2)
                fh.write("\n")
            print("wrote %s: %d files, %d items, %d patched" %
                  (lock_path, len(data["files"]), len(data["items"]), len(data["patched"])))
    else:
        check.check_lock(lock_path, a.strict_lock)
    for line in dict.fromkeys(check.errors):
        print("ERROR " + line)
    for line in dict.fromkeys(check.warnings):
        print("WARN  " + line)
    print("content compat: %d error(s), %d warning(s)" % (len(set(check.errors)), len(set(check.warnings))))
    return 1 if check.errors else 0


if __name__ == "__main__":
    sys.exit(main())
