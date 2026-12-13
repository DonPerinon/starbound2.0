#!/usr/bin/env python3
"""Generate item_overrides of mod/configs/sb2_economy_tags.config from FU/vanilla item data.

Input : tools/commodities_curated.json  (hand-maintained item list per category,
        scaling constants, a few explicit baseline overrides)
        + unpacked FU and vanilla assets (read only; price/rarity of each item).
Output: the "item_overrides" object of mod/configs/sb2_economy_tags.config
        (everything else in the config file is preserved byte-for-byte in meaning).

FU prices are never modified: daily_turnover_baseline is derived from them.
  baseline = category_default * clamp((ref_price / price) ** exp, min, max) * rarity_factor
  (price missing or 0 -> multiplier 1; explicit "baseline" in overrides wins;
   "baseline": null means "inherit the category default", no field written)

Usage (repo root):
  python tools/gen_commodities.py --fu DIR --vanilla DIR          # rewrite config
  python tools/gen_commodities.py --fu DIR --vanilla DIR --check  # exit 1 if stale / item missing
  python tools/gen_commodities.py --fu DIR --vanilla DIR --report # table to stdout
  python tools/gen_commodities.py --offline-check                 # no asset dirs needed
FU/vanilla dirs may also come from env SB2_FU_DIR / SB2_VANILLA_DIR.
"""
import argparse
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CURATED = os.path.join(ROOT, "tools", "commodities_curated.json")
TAGS = os.path.join(ROOT, "mod", "configs", "sb2_economy_tags.config")
ITEM_EXT = (".item", ".liqitem", ".matitem", ".consumable", ".currency", ".augment")


def strip_comments(text):
    """Starbound JSON allows /* */ and // comments."""
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    out = []
    for line in text.split("\n"):
        in_str = False
        i = 0
        while i < len(line):
            c = line[i]
            if c == '"' and (i == 0 or line[i - 1] != "\\"):
                in_str = not in_str
            elif c == "/" and not in_str and line[i:i + 2] == "//":
                line = line[:i]
                break
            i += 1
        out.append(line)
    return "\n".join(out)


def load_json_lenient(path):
    with open(path, encoding="utf-8", errors="replace") as fh:
        return json.loads(strip_comments(fh.read()))


def reject_duplicates(pairs):
    keys = [k for k, _ in pairs]
    dup = {k for k in keys if keys.count(k) > 1}
    if dup:
        raise ValueError("duplicate JSON keys: " + ", ".join(sorted(dup)))
    return dict(pairs)


def load_strict(path):
    with open(path, encoding="utf-8") as fh:
        return json.load(fh, object_pairs_hook=reject_duplicates)


def flatten_ops(patch):
    for entry in patch:
        if isinstance(entry, list):
            yield from flatten_ops(entry)
        elif isinstance(entry, dict):
            yield entry


class ItemIndex:
    """Resolve item name -> {price, rarity, source, path} from FU (wins) and vanilla."""

    def __init__(self, fu_dir, vanilla_dir):
        self.roots = [("fu", fu_dir), ("vanilla", vanilla_dir)]
        self.stems = {}   # stem -> [(source, root, path)]
        for source, root in self.roots:
            for sub in ("items",):
                base = os.path.join(root, sub)
                for dp, _, fs in os.walk(base):
                    for f in fs:
                        if f.endswith(ITEM_EXT):
                            stem = f.rsplit(".", 1)[0]
                            self.stems.setdefault(stem, []).append((source, root, os.path.join(dp, f)))
        self._full = None

    def _apply_fu_patch(self, data, path, fu_root):
        rel = os.path.relpath(path, fu_root) if path.startswith(fu_root) else None
        if rel is None:
            return data
        patch = path + ".patch"
        if not os.path.isfile(patch):
            return data
        try:
            ops = list(flatten_ops(load_json_lenient(patch)))
        except ValueError:
            return data
        for op in ops:
            if op.get("op") in ("replace", "add") and op.get("path") in ("/price", "/rarity", "/category"):
                data[op["path"][1:]] = op.get("value")
        return data

    def _candidates_for(self, name):
        found = []
        for source, root, path in self.stems.get(name, []):
            found.append((source, root, path))
        return found

    def _full_scan(self):
        """Fallback for items whose file name differs from itemName (rare)."""
        if self._full is not None:
            return self._full
        self._full = {}
        for stem_list in self.stems.values():
            for source, root, path in stem_list:
                try:
                    data = load_json_lenient(path)
                except ValueError:
                    continue
                n = data.get("itemName")
                if n:
                    self._full.setdefault(n, []).append((source, root, path))
        return self._full

    def lookup(self, name):
        cands = [c for c in self._candidates_for(name)]
        ok = []
        for source, root, path in cands:
            try:
                data = load_json_lenient(path)
            except ValueError:
                continue
            if data.get("itemName", name) == name:
                ok.append((source, root, path, data))
        if not ok:
            for source, root, path in self._full_scan().get(name, []):
                ok.append((source, root, path, load_json_lenient(path)))
        if not ok:
            return None
        # FU overrides vanilla: sources are ordered fu first
        source, root, path, data = ok[0]
        fu_root = dict(self.roots)["fu"]
        if source == "fu":
            data = self._apply_fu_patch(data, path, fu_root)
        else:
            # vanilla item patched by FU?
            rel = os.path.relpath(path, root)
            fu_patch = os.path.join(fu_root, rel + ".patch")
            if os.path.isfile(fu_patch):
                data = dict(data)
                for op in flatten_ops(load_json_lenient(fu_patch)):
                    if op.get("op") in ("replace", "add") and op.get("path") in ("/price", "/rarity", "/category"):
                        data[op["path"][1:]] = op.get("value")
        return {"source": source, "path": path, "price": data.get("price"),
                "rarity": str(data.get("rarity", "common")).lower()}


def nice(value):
    """Round to 2 significant figures, at least 1."""
    if value < 10:
        return max(1, int(round(value)))
    digits = len(str(int(value))) - 2
    q = 10 ** digits
    return int(round(value / q) * q)


def compute_baseline(category, info, tags_cfg, scaling):
    default = tags_cfg["category_defaults"][category]["daily_turnover_baseline"]
    price = info.get("price") if info else None
    if isinstance(price, (int, float)) and price > 0:
        mult = (scaling["reference_price"][category] / float(price)) ** scaling["price_exponent"]
        mult = min(scaling["max_multiplier"], max(scaling["min_multiplier"], mult))
    else:
        mult = 1.0
    rarity = scaling["rarity_factor"].get(info["rarity"] if info else "common", 1.0)
    return nice(default * mult * rarity)


def validate_curated(cur, tags_cfg):
    problems = []
    cats = tags_cfg["category_defaults"]
    seen = {}
    for cat, names in cur["categories"].items():
        if cat not in cats:
            problems.append("unknown category '%s'" % cat)
        for n in names:
            if n in seen:
                problems.append("duplicate item '%s' (%s, %s)" % (n, seen[n], cat))
            seen[n] = cat
    for n in cur.get("legacy_unverified", {}):
        if n in seen:
            problems.append("legacy item '%s' also listed in categories" % n)
        if cur["legacy_unverified"][n].get("category") not in cats:
            problems.append("legacy item '%s' has unknown category" % n)
    for n in cur.get("overrides", {}):
        if n not in seen:
            problems.append("override for unlisted item '%s'" % n)
    for cat in cats:
        if cat not in cur["scaling"]["reference_price"]:
            problems.append("no reference_price for category '%s'" % cat)
    return problems


def build_overrides(cur, tags_cfg, index):
    """Return (item_overrides dict, missing names, info dict)."""
    out, missing, infos = {}, [], {}
    for cat in sorted(cur["categories"]):
        for name in cur["categories"][cat]:
            info = index.lookup(name) if index else None
            if index and info is None:
                missing.append(name)
                continue
            infos[name] = info
            ov = cur["overrides"].get(name, {})
            entry = {"category": cat}
            if "baseline" in ov:
                if ov["baseline"] is not None:
                    entry["daily_turnover_baseline"] = int(ov["baseline"])
            elif index:
                entry["daily_turnover_baseline"] = compute_baseline(cat, info, tags_cfg, cur["scaling"])
            out[name] = entry
    for name, ent in cur.get("legacy_unverified", {}).items():
        e = {"category": ent["category"]}
        if ent.get("baseline") is not None:
            e["daily_turnover_baseline"] = int(ent["baseline"])
        out[name] = e
    return dict(sorted(out.items())), missing, infos


def render_tags(current_text, overrides):
    """Keep everything before "item_overrides" verbatim, rewrite only that object."""
    text = current_text.replace("\r\n", "\n")
    marker = '  "item_overrides": {'
    pos = text.index(marker)
    lines = []
    for name, ent in overrides.items():
        parts = ['"category": "%s"' % ent["category"]]
        if "daily_turnover_baseline" in ent:
            parts.append('"daily_turnover_baseline": %d' % ent["daily_turnover_baseline"])
        lines.append('    "%s": { %s }' % (name, ", ".join(parts)))
    return text[:pos] + marker + "\n" + ",\n".join(lines) + "\n  }\n}\n"


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--fu", default=os.environ.get("SB2_FU_DIR"))
    ap.add_argument("--vanilla", default=os.environ.get("SB2_VANILLA_DIR"))
    ap.add_argument("--check", action="store_true")
    ap.add_argument("--report", action="store_true")
    ap.add_argument("--offline-check", action="store_true")
    args = ap.parse_args(argv)

    cur = load_strict(CURATED)
    tags_cfg = load_strict(TAGS)
    problems = validate_curated(cur, tags_cfg)
    listed = {n for names in cur["categories"].values() for n in names} | set(cur.get("legacy_unverified", {}))
    cfg_items = set(tags_cfg.get("item_overrides", {}))
    if args.offline_check:
        for n in sorted(listed - cfg_items):
            problems.append("curated item '%s' missing in sb2_economy_tags.config" % n)
        for n in sorted(cfg_items - listed):
            problems.append("config item '%s' not in curated list" % n)
        for n, ent in tags_cfg["item_overrides"].items():
            if ent.get("category") not in tags_cfg["category_defaults"]:
                problems.append("config item '%s' has invalid category" % n)
        for p in problems:
            print("ERROR: " + p)
        print("offline check: %d items, %d problems" % (len(cfg_items), len(problems)))
        return 1 if problems else 0

    if not args.fu or not args.vanilla:
        ap.error("--fu and --vanilla (or SB2_FU_DIR / SB2_VANILLA_DIR) are required")
    for d in (args.fu, args.vanilla):
        if not os.path.isdir(os.path.join(d, "items")):
            ap.error("not an unpacked asset dir (no items/): " + d)
    index = ItemIndex(args.fu, args.vanilla)
    overrides, missing, infos = build_overrides(cur, tags_cfg, index)
    for n in missing:
        problems.append("item '%s' not found in FU or vanilla data" % n)
    for p in problems:
        print("ERROR: " + p)
    if problems:
        return 1
    if args.report:
        print("%-26s %-18s %-8s %7s %-10s %8s" % ("item", "category", "source", "price", "rarity", "baseline"))
        for n, ent in overrides.items():
            i = infos.get(n) or {}
            print("%-26s %-18s %-8s %7s %-10s %8s" % (n, ent["category"], i.get("source", "legacy"),
                  i.get("price"), i.get("rarity", ""), ent.get("daily_turnover_baseline", "(default)")))
    with open(TAGS, encoding="utf-8", newline="") as fh:
        current = fh.read()
    text = render_tags(current, overrides)
    if args.check:
        if current.replace("\r\n", "\n") != text:
            print("ERROR: sb2_economy_tags.config is stale, run tools/gen_commodities.py")
            return 1
        print("commodities OK: %d items" % len(overrides))
        return 0
    with open(TAGS, "w", encoding="utf-8", newline="\n") as fh:
        fh.write(text)
    print("wrote %d item_overrides" % len(overrides))
    return 0


if __name__ == "__main__":
    sys.exit(main())
