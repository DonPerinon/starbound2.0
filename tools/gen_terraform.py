#!/usr/bin/env python3
"""Generate mod/configs/sb2_terraform_effects.config from FU + vanilla assets (docs/terraforming.md 5.3).

FU is only READ. The output lists every biome hazard effect with its axis/value/family (rules come
from mod/configs/sb2_terraform.config), the asset path of the status effect (for its FU label) and the
FU terraformer targets. A biome effect without a rule is reported and left out: the survey then says
"unknown effect" instead of guessing.

Usage (repo root):
  python tools/gen_terraform.py --fu DIR --vanilla DIR            # rewrite config
  python tools/gen_terraform.py --fu DIR --vanilla DIR --check    # exit 1 if stale
FU/vanilla dirs may also come from env SB2_FU_DIR / SB2_VANILLA_DIR.
"""
import argparse
import json
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gen_chains as gch  # noqa: E402  (Assets: lenient JSON + fingerprint, apply_patch)
import gen_commodities as gc  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RULES = os.path.join(ROOT, "mod", "configs", "sb2_terraform.config")
OUT = os.path.join(ROOT, "mod", "configs", "sb2_terraform_effects.config")
BIOME_DIRS = ("biomes/surface", "biomes/surface_detached")


class TerraformGenError(Exception):
    pass


def _load(assets, root, rel):
    try:
        return assets.read(root, rel)
    except ValueError as exc:
        raise TerraformGenError("cannot parse %s: %s" % (rel, exc))


def biomes(assets):
    """name -> (statusEffects, airless); FU wins over vanilla, FU patches applied."""
    out = {}
    for sub in BIOME_DIRS:
        files = {}
        for root in (assets.vanilla, assets.fu):
            base = os.path.join(root, sub)
            if os.path.isdir(base):
                for f in sorted(os.listdir(base)):
                    if f.endswith(".biome"):
                        files[f] = root
        for f, root in sorted(files.items()):
            rel = sub + "/" + f
            data = _load(assets, root, rel)
            patch = os.path.join(assets.fu, rel + ".patch")
            if os.path.isfile(patch):
                data = gch.apply_patch(data, _load(assets, assets.fu, rel + ".patch"))
            out[data.get("name", f[:-6])] = (list(data.get("statusEffects", [])), bool(data.get("airless", False)))
    return out


def status_effects(assets):
    """effect name -> (root, rel path); FU wins."""
    found = {}
    for root in (assets.vanilla, assets.fu):
        base = os.path.join(root, "stats", "effects")
        for dp, dirs, files in os.walk(base):
            dirs.sort()
            for f in sorted(files):
                if not f.endswith(".statuseffect"):
                    continue
                with open(os.path.join(dp, f), encoding="utf-8", errors="replace") as fh:
                    m = re.search(r'"name"\s*:\s*"([^"]+)"', gc.strip_comments(fh.read()))
                if m:
                    found[m.group(1)] = (root, os.path.relpath(os.path.join(dp, f), root).replace(os.sep, "/"))
    return found


def targets(assets):
    out = []
    base = os.path.join(assets.fu, "objects", "terraformer")
    for dp, dirs, files in os.walk(base):
        dirs.sort()
        for f in sorted(files):
            if not f.endswith(".object"):
                continue
            data = _load(assets, assets.fu, os.path.relpath(os.path.join(dp, f), assets.fu).replace(os.sep, "/"))
            if data.get("terraformBiome") and data.get("terraformPlanetType"):
                out.append({"biome": data["terraformBiome"], "planet_type": data["terraformPlanetType"],
                            "terraformer": data["objectName"]})
    return sorted(out, key=lambda t: t["biome"])


def build(fu, vanilla, rules):
    assets = gch.Assets(fu, vanilla)
    all_biomes = biomes(assets)
    paths = status_effects(assets)
    used = sorted({e for effects, _ in all_biomes.values() for e in effects})

    table, uncovered = {}, []
    for name, rule in rules["effect_rules"].items():
        if name not in paths:
            raise TerraformGenError("effect_rules: status effect '%s' does not exist in FU/vanilla" % name)
        table[name] = dict(rule)
    for name in used:
        if name in table:
            continue
        if any(name.startswith(p) for p in rules["untouchable_prefixes"]):
            table[name] = {"untouchable": True}
        else:
            uncovered.append(name)
    for ladder, steps in rules["ladders"].items():
        for _, effect in steps:
            if effect not in table:
                raise TerraformGenError("ladder %s: effect '%s' has no rule" % (ladder, effect))
    for name, entry in table.items():
        if name in paths:
            root, rel = paths[name]
            assets.read(root, rel)
            entry["path"] = "/" + rel

    target_list = []
    for t in targets(assets):
        if t["biome"] not in all_biomes:
            raise TerraformGenError("terraformer %s: biome '%s' not found" % (t["terraformer"], t["biome"]))
        effects, airless = all_biomes[t["biome"]]
        t["habitable"] = not effects and not airless
        target_list.append(t)

    config = {
        "schema_version": 1,
        "fu_fingerprint": assets.fingerprint(),
        "effects": {k: table[k] for k in sorted(table)},
        "targets": target_list,
        "uncovered_effects": uncovered,
    }
    return config


def render(config):
    lines = ["{", '  "schema_version": %d,' % config["schema_version"],
             '  "fu_fingerprint": %s,' % json.dumps(config["fu_fingerprint"]), '  "effects": {']
    lines.append(",\n".join("    %s: %s" % (json.dumps(k), json.dumps(v, sort_keys=True))
                            for k, v in config["effects"].items()))
    lines.append("  },")
    lines.append('  "targets": [')
    lines.append(",\n".join("    " + json.dumps(t, sort_keys=True) for t in config["targets"]))
    lines.append("  ],")
    lines.append('  "uncovered_effects": %s' % json.dumps(config["uncovered_effects"]))
    lines.append("}")
    return "\n".join(lines) + "\n"


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--fu", default=os.environ.get("SB2_FU_DIR", "C:/Users/rasti/fu_unpacked"))
    ap.add_argument("--vanilla", default=os.environ.get("SB2_VANILLA_DIR", "C:/Users/rasti/sb_vanilla_unpacked"))
    ap.add_argument("--check", action="store_true")
    args = ap.parse_args(argv)
    with open(RULES, encoding="utf-8") as fh:
        rules = json.load(fh)
    text = render(build(args.fu, args.vanilla, rules))
    json.loads(text)
    if args.check:
        with open(OUT, encoding="utf-8") as fh:
            if fh.read() != text:
                print("sb2_terraform_effects.config is stale, run tools/gen_terraform.py")
                return 1
        print("up to date")
        return 0
    with open(OUT, "w", encoding="utf-8", newline="\n") as fh:
        fh.write(text)
    print("wrote", OUT)
    return 0


if __name__ == "__main__":
    sys.exit(main())
