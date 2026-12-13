"""Checks that every `icon` in mod/configs/sb2_boss_registry.config points to a real image (KI-010 class bug).
Run: python tools/test_boss_icons.py
Search order for a path "/a/b.png": mod/, then vanilla and FU unpacked assets
(SB2_VANILLA_DIR / SB2_FU_DIR, defaults C:/Users/rasti/sb_vanilla_unpacked and fu_unpacked).
If a path is not in mod/ and no unpacked folder is available, the test is skipped (not passed silently)."""
import json
import os
import sys
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CFG = os.path.join(ROOT, "mod", "configs", "sb2_boss_registry.config")
VAN = os.environ.get("SB2_VANILLA_DIR", "C:/Users/rasti/sb_vanilla_unpacked")
FU = os.environ.get("SB2_FU_DIR", "C:/Users/rasti/fu_unpacked")


def exists_ci(base, rel):
    """Starbound asset paths are case-insensitive; compare segment by segment."""
    cur = base
    for part in rel.strip("/").split("/"):
        if not os.path.isdir(cur):
            return False
        hit = [n for n in os.listdir(cur) if n.lower() == part.lower()]
        if not hit:
            return False
        cur = os.path.join(cur, hit[0])
    return os.path.isfile(cur)


class BossIcons(unittest.TestCase):
    def test_icons_exist(self):
        with open(CFG, encoding="utf-8") as fh:
            cfg = json.load(fh)
        icons = [(b["type"], b["icon"]) for b in cfg["bosses"] if "icon" in b]
        self.assertGreater(len(icons), 0)
        roots = [r for r in (os.path.join(ROOT, "mod"), VAN, FU) if os.path.isdir(r)]
        for typ, icon in icons:
            self.assertRegex(icon, r"^/.+\.png$", typ)
            if any(exists_ci(r, icon) for r in roots):
                continue
            if len(roots) < 3:
                self.skipTest("unpacked vanilla/FU not available, cannot verify " + icon)
            self.fail("boss %s: icon %s not found in mod, vanilla or FU" % (typ, icon))


if __name__ == "__main__":
    sys.exit(0 if unittest.main(exit=False).result.wasSuccessful() else 1)
