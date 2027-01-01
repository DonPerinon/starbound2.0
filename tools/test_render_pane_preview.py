"""Tests for tools/render_pane_preview.py using a tiny pane in a temp dir (no game assets needed).
Run: python tools/test_render_pane_preview.py"""
import importlib.util
import json
import os
import sys
import tempfile
import unittest

from PIL import Image

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import render_pane_preview as rpp  # noqa: E402


def png(path, size, color):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    Image.new("RGBA", size, color).save(path)


class PanePreviewTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.repo = self.tmp.name
        self.van = os.path.join(self.repo, "van")      # empty vanilla dir: fallback font
        os.makedirs(self.van)
        d = os.path.join(self.repo, "mod", "objects", "x")
        png(os.path.join(d, "header.png"), (200, 20), (10, 40, 60, 255))
        png(os.path.join(d, "body.png"), (200, 100), (20, 20, 20, 255))
        png(os.path.join(d, "footer.png"), (200, 10), (10, 40, 60, 255))
        png(os.path.join(d, "glass.png"), (200, 100), (20, 20, 20, 200))
        png(os.path.join(d, "row.png"), (150, 12), (40, 40, 40, 255))
        png(os.path.join(d, "btn.png"), (40, 14), (80, 80, 80, 255))
        self.pane = {
            "gui": {
                "background": {"type": "background", "fileHeader": "/objects/x/header.png",
                               "fileBody": "/objects/x/body.png", "fileFooter": "/objects/x/footer.png"},
                "title": {"type": "title", "title": "T", "subtitle": "S"},
                "ok": {"type": "label", "position": [10, 60], "value": "fits"},
                "long": {"type": "label", "position": [10, 30], "value": "x" * 200},
                "missing": {"type": "image", "file": "/objects/x/nope.png", "position": [150, 60]},
                "btn": {"type": "button", "base": "/objects/x/btn.png", "position": [10, 80], "caption": "a very long caption"},
                "area": {"type": "scrollArea", "rect": [5, 12, 170, 50], "children": {
                    "list": {"type": "list", "schema": {"unselectedBG": "/objects/x/row.png", "memberSize": [150, 12],
                                                        "spacing": [0, 1], "listTemplate": {
                        "a": {"type": "label", "position": [2, 2], "value": ""},
                        "b": {"type": "label", "position": [140, 2], "hAnchor": "right", "value": ""}}}}}},
                "hidden": {"type": "label", "position": [10, 60], "value": "overlapping but hidden", "visible": False},
            },
            "sb2": {"views": {"main": ["ok", "area"]}},
        }
        self.write_pane()
        lang = os.path.join(self.repo, "lang_cs.json")
        with open(lang, "w", encoding="utf-8") as fh:
            json.dump({"strings": {"k.hello": "Ahoj %s", "k.plain": "plain"}}, fh)

    def tearDown(self):
        self.tmp.cleanup()

    def write_pane(self):
        with open(os.path.join(self.repo, "mod", "objects", "x", "x_pane.config"), "w", encoding="utf-8") as fh:
            json.dump(self.pane, fh)

    def run_scenarios(self, scenarios, **extra):
        spec = {"pane": "mod/objects/x/x_pane.config", "lang": "lang_{lang}.json", "scenarios": scenarios}
        spec.update(extra)
        path = os.path.join(self.repo, "sc.json")
        with open(path, "w", encoding="utf-8") as fh:
            json.dump(spec, fh)
        out = os.path.join(self.repo, "out")
        sheet = os.path.join(self.repo, "sheet.png")
        res = rpp.run(path, "cs", out, sheet, vanilla=self.van, fu=self.van, repo=self.repo, quiet=True)
        return res, out, sheet

    def test_clean_scenario_and_outputs(self):
        res, out, sheet = self.run_scenarios([{"name": "clean", "visibleFrom": [["sb2", "views", "main"]],
                                               "texts": {"ok": "@k.plain"},
                                               "lists": {"area.list": [{"a": {"key": "k.hello", "args": ["X"]}, "b": "1"}]}}])
        self.assertEqual(res["clean"], [])
        self.assertTrue(os.path.isfile(os.path.join(out, "clean_cs.png")))
        self.assertTrue(os.path.isfile(sheet))
        with Image.open(os.path.join(out, "clean_cs.png")) as im:
            self.assertEqual(im.size[0], (200 + 2 * rpp.MARGIN) * rpp.SCALE)

    def test_problems_are_reported(self):
        self.pane["gui"]["area"]["rect"] = [5, 12, 160, 50]   # content 146 px < member 150 px
        self.write_pane()
        res, _, _ = self.run_scenarios([{"name": "bad", "visible": ["long", "missing", "btn", "area"],
                                         "lists": {"area.list": [{"a": "left cell text that is much too long for this narrow row", "b": "right"}]}}])
        text = "\n".join(res["bad"])
        self.assertIn("missing image /objects/x/nope.png", text)
        self.assertIn("long runs past the pane edge", text)
        self.assertIn("caption 'a very long caption'", text)
        self.assertIn("cells overlap", text)
        self.assertIn("member width 150 is wider than the scroll area content", text)

    def test_missing_image_is_magenta(self):
        res, out, _ = self.run_scenarios([{"name": "m", "visible": ["missing"]}])
        with Image.open(os.path.join(out, "m_cs.png")) as im:
            x, y = (rpp.MARGIN + 150 + 4) * rpp.SCALE, (rpp.MARGIN + 130 - 60 - 4) * rpp.SCALE
            self.assertEqual(im.convert("RGB").getpixel((x, y)), (255, 0, 255))

    def test_centered_scaled_list_icon(self):
        png(os.path.join(self.repo, "mod", "objects", "x", "icon.png"), (8, 16), (200, 10, 10, 255))
        tpl = self.pane["gui"]["area"]["children"]["list"]["schema"]["listTemplate"]
        tpl["icon"] = {"type": "image", "position": [75, 6], "centered": True, "file": "/objects/x/icon.png"}
        self.write_pane()
        res, out, _ = self.run_scenarios([{"name": "ic", "visible": ["area"],
                                           "lists": {"area.list": [{"icon": {"image": "/objects/x/icon.png", "scale": 0.5}}]}}])
        self.assertEqual(res["ic"], [])
        with Image.open(os.path.join(out, "ic_cs.png")) as im:
            # row 0 spans gui y 38..50; centre (5 + 75, 38 + 6) = (80, 44); scaled icon 4x8 -> x 78..82, y 40..48
            px = lambda gx, gy: im.convert("RGB").getpixel((int((rpp.MARGIN + gx) * rpp.SCALE), int((rpp.MARGIN + 130 - gy) * rpp.SCALE)))
            self.assertEqual(px(80, 44), (200, 10, 10))
            self.assertNotEqual(px(83.5, 44), (200, 10, 10))
            self.assertNotEqual(px(80, 49), (200, 10, 10))
        res, _, _ = self.run_scenarios([{"name": "tall", "visible": ["area"], "lists": {"area.list": [{"icon": {"image": "/objects/x/icon.png"}}]}}])
        self.assertIn("image icon (8x16) is taller than the row", "\n".join(res["tall"]))

    def test_translucent_background_and_missing_lang_key(self):
        self.pane["gui"]["background"]["fileBody"] = "/objects/x/glass.png"
        self.write_pane()
        res, _, _ = self.run_scenarios([{"name": "glass", "visible": ["ok"], "texts": {"ok": "@k.nope"}}])
        text = "\n".join(res["glass"])
        self.assertIn("not opaque inside (min alpha 200)", text)
        self.assertIn("lang key k.nope missing", text)

    def test_hidden_widgets_are_not_drawn_or_checked(self):
        res, _, _ = self.run_scenarios([{"name": "h", "visible": ["ok"]}])
        self.assertEqual(res["h"], [])

    def test_label_anchor_and_wrap(self):
        fonts = rpp.Fonts(None, 1.0)
        r = rpp.PaneRenderer({"gui": {"background": {"type": "background", "fileBody": "/x.png"}}},
                             rpp.Assets([], self.repo), fonts, rpp.Texts({}))
        box, lines, _ = r.label_box("l", {"position": [100, 50], "vAnchor": "top", "hAnchor": "right", "wrapWidth": 30},
                                    "aa bb cc dd ee ff")
        self.assertGreater(len(lines), 1)
        self.assertAlmostEqual(box.y1, 50)
        self.assertAlmostEqual(box.x1, 100, delta=0.01)
        self.assertLess(box.y0, 50 - 8)

    def test_color_codes(self):
        runs = rpp.parse_runs("a^red;b^reset;c^#00ff00;d", (1, 2, 3))
        self.assertEqual(runs, [("a", (1, 2, 3)), ("b", rpp.NAMED_COLORS["red"]), ("c", (1, 2, 3)), ("d", (0, 255, 0))])

    def test_composite_texts(self):
        t = rpp.Texts({"num.pct": "%s\u00a0%%", "a.b": "x %s y", "c": "C"})
        self.assertEqual(t.resolve(["^red;", {"key": "num.pct", "args": ["+30"]}, "^reset; ", "@c"]), "^red;+30\u00a0%^reset; C")
        self.assertEqual(t.resolve({"key": "a.b", "args": [["<", "@c", ">"]]}), "x <C> y")
        self.assertEqual(t.resolve({"key": "a.b", "args": ["@c"]}), "x C y")
        self.assertEqual(t.missing, [])

    def test_fit_wrap_texts(self):
        m = rpp.Metrics({"default": 5, "slack": 1.0, "ellipsis": "..", "widths": [[2, "il.,"], [2.5, " \u00a0"]]})
        t = rpp.Texts({"k": "hello %s"}, m)
        self.assertEqual(t.resolve({"fit": "short", "px": 50}), "short")
        cut = t.resolve({"fit": {"key": "k", "args": ["world and more"]}, "px": 40})
        self.assertTrue(cut.endswith("..") and m.width(cut) <= 40)
        wrapped = t.resolve({"wrap": "aaaa bbbb cccc dddd", "px": 50, "first": "  < ", "cont": "     ", "color": "^gray;"})
        lines = wrapped.split("\n")
        self.assertTrue(lines[0].startswith("  < ^gray;") and lines[1].startswith("     ^gray;"))
        self.assertTrue(all(line.endswith("^reset;") for line in lines))
        self.assertEqual(t.resolve({"join": ["a", "@k"], "sep": "|"}), "a|hello %s")
        self.assertEqual(len(m.wrap("x\u00a0%", 100)), 1)                      # U+00A0 does not break (like Lua %S+)
        with self.assertRaises(ValueError):
            rpp.Texts({}).resolve({"fit": "x", "px": 1})

    @unittest.skipUnless(importlib.util.find_spec("lupa"), "lupa not installed")
    def test_metrics_match_lua(self):
        """Preview fit/wrap = pane Lua (sb2_market_view) with the real glyph table, so previews show the game cut."""
        import lupa.lua51 as lupa51
        repo = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        cfg = rpp.load_json(os.path.join(repo, "mod/objects/sb2_market/sb2_market_pane.config"))["sb2"]["textMetrics"]
        rt = lupa51.LuaRuntime(unpack_returned_tuples=True)
        rt.execute('package.path = "%s/mod/scripts/?.lua;" .. package.path' % repo.replace("\\", "/"))
        view = rt.eval('require("sb2_market_view")')
        lm = view.newMetrics(rt.table_from(cfg, recursive=True))
        pm = rpp.Metrics(cfg)
        samples = ["Nedostatek: Lékárnička na stanici Fenrir hub (index nabídky 0.29)",
                   "Boss Major Kruul poražen (velitel, úroveň 4, 3 hráči)", "^#ff6056;+30\u00a0%^reset; Blokáda Apex",
                   "Žluťoučký kůň úpěl ďábelské ódy", "WWWWWWWWWWWWWWWWWWWWWWWWWWWW"]
        for s in samples:
            for px in (60, 124, 186, 234):
                self.assertEqual(pm.fit(s, px), view.fitText(s, px, lm), "fit %r %d" % (s, px))
                lua_lines = view.wrapText(s, px, lm, "    < ", "      ")
                self.assertEqual(pm.wrap(s, px, "    < ", "      "), [lua_lines[i + 1] for i in range(len(lua_lines))],
                                 "wrap %r %d" % (s, px))

    def test_comments_in_json(self):
        self.assertEqual(rpp.strip_comments('{"a": "//x", /* c */ "b": 1} // tail'), '{"a": "//x",  "b": 1} ')

class CanvasPreviewTest(unittest.TestCase):
    def test_canvas_ops_drawn_in_local_coords(self):
        pane = {"gui": {"background": {"type": "background", "fileHeader": "/h.png", "fileBody": "/b.png",
                                       "fileFooter": "/f.png"},
                        "cv": {"type": "canvas", "rect": [10, 10, 110, 60]}}}
        with tempfile.TemporaryDirectory() as d:
            for name, h in (("h", 10), ("b", 80), ("f", 10)):
                png(os.path.join(d, name + ".png"), (200, h), (20, 20, 20, 255))
            fonts = rpp.Fonts(os.path.join(d, "nofont.ttf"))
            r = rpp.PaneRenderer(pane, rpp.Assets([d], d), fonts, rpp.Texts({}))
            ops = [{"kind": "rect", "rect": [0, 0, 10, 10], "color": [255, 0, 0, 255]},
                   {"kind": "line", "from": [0, 40], "to": [50, 40], "color": [0, 255, 0, 255], "width": 2},
                   {"kind": "text", "text": "x" * 80, "position": [0, 20], "color": [255, 255, 255, 255]}]
            im = r.render({"name": "c", "canvas": {"cv": ops}}, ["cv"])
            self.assertEqual(im.getpixel(r.to_px(15, 15))[:3], (255, 0, 0))
            self.assertEqual(im.getpixel(r.to_px(30, 50))[:3], (0, 255, 0))
            self.assertTrue(any("leaves the canvas" in w for w in r.warnings))


class DirectivesTest(unittest.TestCase):
    def test_crop_and_multiply(self):
        src = Image.new("RGBA", (30, 5), (0, 0, 0, 0))
        for x in range(10, 20):
            for y in range(5):
                src.putpixel((x, y), (255, 255, 255, 255))
        im = rpp.apply_directives(src, "/x.png?crop=16;0;26;5?multiply=8fd46a")
        self.assertEqual(im.size, (10, 5))
        self.assertEqual(im.getpixel((0, 2)), (0x8f, 0xd4, 0x6a, 255))   # white part starts left: 4 px
        self.assertEqual(im.getpixel((3, 2))[:3], (0x8f, 0xd4, 0x6a))
        self.assertEqual(im.getpixel((4, 2))[3], 0)                      # then transparent
        self.assertEqual(rpp.apply_directives(src, "/x.png?flipx").size, (30, 5))   # unknown: ignored


if __name__ == "__main__":
    unittest.main()
