"""Tests for tools/gen_commodities.py.
Run: python tools/test_gen_commodities.py
Real FU/vanilla existence check runs only if SB2_FU_DIR and SB2_VANILLA_DIR are set,
otherwise skipped. The offline checks always run."""
import json
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gen_commodities as gc  # noqa: E402

FU = os.environ.get("SB2_FU_DIR", "")
VAN = os.environ.get("SB2_VANILLA_DIR", "")


def write(base, rel, text):
    p = os.path.join(base, rel)
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)


class Offline(unittest.TestCase):
    def test_curated_and_config_in_sync(self):
        self.assertEqual(gc.main(["--offline-check"]), 0)

    def test_no_duplicate_keys_in_config(self):
        gc.load_strict(gc.TAGS)      # raises on duplicate JSON keys
        gc.load_strict(gc.CURATED)

    def test_category_and_count_limits(self):
        tags = gc.load_strict(gc.TAGS)
        n = len(tags["item_overrides"])
        self.assertTrue(80 <= n <= 200, n)
        for name, ent in tags["item_overrides"].items():
            self.assertIn(ent["category"], tags["category_defaults"], name)

    def test_baseline_scaling(self):
        tags = {"category_defaults": {"ore": {"daily_turnover_baseline": 200}}}
        sc = {"reference_price": {"ore": 20}, "price_exponent": 0.5, "min_multiplier": 0.05,
              "max_multiplier": 2.5, "rarity_factor": {"common": 1.0, "rare": 0.35}}
        cheap = gc.compute_baseline("ore", {"price": 5, "rarity": "common"}, tags, sc)
        mid = gc.compute_baseline("ore", {"price": 20, "rarity": "common"}, tags, sc)
        dear = gc.compute_baseline("ore", {"price": 500, "rarity": "rare"}, tags, sc)
        self.assertEqual(mid, 200)
        self.assertGreater(cheap, mid)
        self.assertLess(dear, mid)
        self.assertEqual(gc.compute_baseline("ore", {"price": 0, "rarity": "common"}, tags, sc), 200)

    def test_validate_catches_duplicates_and_unknown_category(self):
        tags = {"category_defaults": {"ore": {}}}
        cur = {"categories": {"ore": ["a", "a2"], "ghost": ["a"]}, "overrides": {"zzz": {}},
               "scaling": {"reference_price": {"ore": 1}}}
        problems = gc.validate_curated(cur, tags)
        self.assertTrue(any("duplicate item 'a'" in p for p in problems))
        self.assertTrue(any("unknown category 'ghost'" in p for p in problems))
        self.assertTrue(any("unlisted item 'zzz'" in p for p in problems))


class Fixtures(unittest.TestCase):
    def test_lookup_fu_wins_and_patch_applies(self):
        with tempfile.TemporaryDirectory() as t:
            fu, van = os.path.join(t, "fu"), os.path.join(t, "van")
            write(van, "items/generic/crafting/ironore.item", '{"itemName":"ironore","price":20,"rarity":"Common"}')
            write(fu, "items/generic/crafting/ironore.item.patch",
                  '[ // comment\n [ {"op":"replace","path":"/price","value":30} ] ]')
            write(fu, "items/generic/crafting/weird.item", '{"itemName":"fuweird","price":7,"rarity":"rare"}')
            idx = gc.ItemIndex(fu, van)
            self.assertEqual(idx.lookup("ironore")["price"], 30)
            self.assertEqual(idx.lookup("fuweird")["source"], "fu")   # file name != itemName
            self.assertEqual(idx.lookup("fuweird")["rarity"], "rare")
            self.assertIsNone(idx.lookup("nothere"))


@unittest.skipUnless(os.path.isdir(os.path.join(FU, "items")) and os.path.isdir(os.path.join(VAN, "items")),
                     "FU/vanilla unpacked data not available")
class RealData(unittest.TestCase):
    def test_every_listed_item_exists_and_config_is_current(self):
        self.assertEqual(gc.main(["--fu", FU, "--vanilla", VAN, "--check"]), 0)


if __name__ == "__main__":
    unittest.main()
