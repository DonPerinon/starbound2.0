#!/usr/bin/env python3
"""Tests of tools/gen_chains.py on small fixture assets (docs/industrial-chains.md 12.1 points 1-4).
Usage (repo root): python tools/test_gen_chains.py"""
import json
import os
import shutil
import sys
import tempfile
import unittest

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gen_chains as g  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
with open(os.path.join(ROOT, "mod", "configs", "sb2_chains_rules.config"), encoding="utf-8") as fh:
    RULES = json.load(fh)

PRICES = {"ore": 40, "coalore": 5, "bar": 80, "gear": 100, "cheap": 2, "chest": 400, "fu_carbon": 4,
          "carbonpure": 6, "salt": 3, "water": 3, "part": 50, "hide": 10}
TRACKED = {"ore": "ore", "coalore": "ore", "bar": "refined_metal", "gear": "advanced_component",
           "fu_carbon": "ore_x", "water": "food"}


def recipe(out, inputs, count=1, groups=()):
    return {"input": [{"item": k, "count": v} for k, v in inputs.items()],
            "output": {"item": out, "count": count}, "groups": list(groups)}


class Fixture:
    def __init__(self):
        self.dir = tempfile.mkdtemp(prefix="sb2chains")
        self.fu = os.path.join(self.dir, "fu")
        self.vanilla = os.path.join(self.dir, "vanilla")
        for root in (self.fu, self.vanilla):
            os.makedirs(os.path.join(root, "recipes"))
        for name, price in PRICES.items():
            self.write(self.vanilla, "items/%s.item" % name, {"itemName": name, "price": price})

    def write(self, root, rel, data):
        path = os.path.join(root, rel)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w", encoding="utf-8") as fh:
            json.dump(data, fh)

    def close(self):
        shutil.rmtree(self.dir, ignore_errors=True)


class GenChainsTest(unittest.TestCase):
    def setUp(self):
        self.f = Fixture()
        w = self.f.write
        v, fu = self.f.vanilla, self.f.fu
        w(v, "recipes/bar.recipe", recipe("bar", {"ore": 3}))
        w(fu, "recipes/bar.recipe", recipe("bar", {"ore": 2}))                 # FU wins by path
        w(v, "recipes/gear.recipe", recipe("gear", {"bar": 1, "hide": 2}))
        w(fu, "recipes/gear.recipe.patch", [{"op": "add", "path": "/groups/-", "value": "nouncrafting"}])
        w(v, "recipes/chest.recipe", recipe("chest", {"bar": 4, "gear": 1}, groups=["armors"]))
        w(v, "recipes/shop.recipe", recipe("part", {"money": 100}))
        w(v, "recipes/refine.recipe", recipe("money", {"bar": 1}, groups=["refinery"]))
        with open(os.path.join(fu, "recipes", "dead.recipe.disabled"), "w") as fh:
            fh.write("garbage")

    def tearDown(self):
        self.f.close()

    def gen(self, rules=RULES, tracked=TRACKED):
        tags = {"item_overrides": {n: {"category": c} for n, c in tracked.items()}}
        return g.generate(self.f.fu, self.f.vanilla, tags, rules)

    def test_overrides_patches_exclusions(self):
        cfg, measure, stats, _ = self.gen()
        self.assertEqual(cfg["edges"]["bar"]["in"], [["ore", 1.0, 2]])
        self.assertEqual(cfg["edges"]["gear"]["in"], [["bar", 0.8, 1]])  # hide untracked: 20 %
        self.assertEqual(stats["patched"], 1)
        self.assertEqual(stats["excluded_pixel_input"], 1)
        self.assertEqual(stats["excluded_refinery"], 1)
        self.assertEqual(measure["runtime_depth_hist"], {1: 1, 2: 1})

    def test_canonical_and_determinism(self):
        w = self.f.write
        w(self.f.vanilla, "recipes/alt_b.recipe", recipe("bar", {"ore": 5}))
        w(self.f.vanilla, "recipes/alt_a.recipe", recipe("bar", {"ore": 2}))
        w(self.f.fu, "objects/power/fu_blastfurnace/fu_blastfurnace.object", {"inputsToOutputs": {"cheap": "bar"}})
        w(self.f.fu, "objects/power/fu_blastfurnace/x.txt", {})
        os.makedirs(os.path.join(self.f.fu, "objects", "power"), exist_ok=True)
        with open(os.path.join(self.f.fu, g.FURNACE_SCRIPT), "w") as fh:
            fh.write("containerConsume(id, {name = x, count = 2, data={}})")
        first = self.gen()[0]
        edge = first["edges"]["bar"]
        # normal recipe before the (cheaper) machine, cheapest inputs, then path
        self.assertEqual(edge["recipe"], "recipes/alt_a.recipe")
        self.assertEqual(edge["alt_count"], 3)
        self.assertEqual(g.render(first), g.render(self.gen()[0]))
        w(self.f.vanilla, "recipes/alt_a.recipe", recipe("bar", {"ore": 3}))
        self.assertNotEqual(first["fu_fingerprint"], self.gen()[0]["fu_fingerprint"])

    def test_furnace_input_count_is_verified(self):
        self.f.write(self.f.fu, "objects/power/fu_blastfurnace/fu_blastfurnace.object", {"inputsToOutputs": {}})
        os.makedirs(os.path.join(self.f.fu, "objects", "power"), exist_ok=True)
        with open(os.path.join(self.f.fu, g.FURNACE_SCRIPT), "w") as fh:
            fh.write("containerConsume(id, {name = x, count = 1, data={}})")
        with self.assertRaises(g.ChainError):
            self.gen()

    def test_cycles_dropped(self):
        w = self.f.write
        v = self.f.vanilla
        tracked = dict(TRACKED, carbonpure="refined_metal", salt="food")
        w(v, "recipes/c1.recipe", recipe("fu_carbon", {"carbonpure": 1}))
        w(v, "recipes/c2.recipe", recipe("carbonpure", {"fu_carbon": 1}))
        w(v, "recipes/loop.recipe", recipe("salt", {"salt": 1, "water": 1}, count=2))
        cfg, measure, _, _ = self.gen(tracked=tracked)
        self.assertNotIn("fu_carbon", cfg["edges"])
        self.assertNotIn("carbonpure", cfg["edges"])
        self.assertIn(["carbonpure", "fu_carbon"], cfg["cycles"])
        self.assertIn(["salt"], cfg["cycles"])
        self.assertEqual(cfg["edges"]["salt"]["in"], [["water", 0.5, 1]])

    def test_weights_leaves_and_caps(self):
        cfg = self.gen()[0]
        for edge in cfg["edges"].values():
            self.assertLessEqual(sum(i[1] for i in edge["in"]), 1.0001)
        chest = cfg["derived"]["chest"]
        self.assertEqual(chest["leaves"][0][0], "bar")
        self.assertEqual(chest["via"], ["bar"])
        for leaf, weight, depth in chest["leaves"]:
            self.assertGreaterEqual(weight, RULES["generator"]["min_leaf_weight"])
            self.assertLessEqual(depth, RULES["generator"]["max_derived_depth"])
        self.assertLessEqual(len(chest["leaves"]), RULES["generator"]["max_leaves"])
        capped = json.loads(json.dumps(RULES))
        capped["generator"]["max_derived_nodes"] = 0
        with self.assertRaises(g.ChainError):
            self.gen(rules=capped)

    def test_raw_items_have_no_edges(self):
        self.f.write(self.f.vanilla, "recipes/ore_back.recipe", recipe("ore", {"bar": 1}))
        cfg = self.gen()[0]
        self.assertNotIn("ore", cfg["edges"])
        self.assertIn("bar", cfg["edges"])


class CommittedConfigTest(unittest.TestCase):
    def test_committed_config_is_consistent(self):
        with open(g.OUT, encoding="utf-8") as fh:
            cfg = json.load(fh)
        with open(g.TAGS, encoding="utf-8") as fh:
            tracked = json.load(fh)["item_overrides"]
        self.assertEqual(cfg["schema_version"], 1)
        self.assertTrue(cfg["fu_fingerprint"].startswith("sha1:"))
        self.assertEqual(len(cfg["sentinels"]), g.SENTINELS)
        for name, edge in cfg["edges"].items():
            self.assertIn(name, tracked)
            self.assertNotEqual(tracked[name]["category"], "ore")
            self.assertLessEqual(sum(i[1] for i in edge["in"]), 1.0005)
            for item, _, _ in edge["in"]:
                self.assertIn(item, tracked)
        self.assertLessEqual(len(cfg["derived"]), RULES["generator"]["max_derived_nodes"])


if __name__ == "__main__":
    unittest.main()
