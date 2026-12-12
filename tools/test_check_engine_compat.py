"""Tests for tools/check_engine_compat.py using fixtures in a temp dir.
Run: python tools/test_check_engine_compat.py"""
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import check_engine_compat as cec  # noqa: E402

ALLOW = {"world": {"entityQuery"}, "root": {"assetJson"}, "config": {"getParameter"}}


def write(base, rel, text):
    p = os.path.join(base, rel)
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)
    return p


class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.t = self.tmp.name
        self.mod = os.path.join(self.t, "mod")
        self.van = os.path.join(self.t, "van")
        self.fu = os.path.join(self.t, "fu")
        for d in (self.mod, self.van, self.fu):
            os.makedirs(d)
        write(self.van, "interface/ok.png", "x")
        write(self.fu, "zb/fu.png", "x")

    def tearDown(self):
        self.tmp.cleanup()

    def run_check(self, kind="mod", allow=ALLOW, van=None, fu=None):
        ck = cec.Checker(self.t, self.van if van is None else van, self.fu if fu is None else fu,
                         allow, [(self.mod, kind)])
        res = ck.run()
        return res, ck

    def errs(self, res, check):
        return [i for i in res.items if i[0] == "ERROR" and i[3] == check]


class ApiTest(Base):
    def test_fail_unknown_function(self):
        write(self.mod, "scripts/a.lua", "local x = world.id()\n")
        res, _ = self.run_check()
        e = self.errs(res, "API")
        self.assertEqual(len(e), 1)
        self.assertIn("world.id", e[0][4])
        self.assertEqual(e[0][2], 1)

    def test_pass_known_and_ignores_strings_comments(self):
        write(self.mod, "scripts/a.lua",
              '-- world.id() in comment\nlocal s = "world.id()"\nlocal q = world.entityQuery({0,0}, 5)\n'
              '--[[ root.assetExists(x) ]]\n')
        res, _ = self.run_check()
        self.assertEqual(res.items, [])

    def test_guarded_is_info(self):
        write(self.mod, "scripts/a.lua",
              'if type(world.id) == "function" then return world.id() end\n')
        res, _ = self.run_check()
        self.assertEqual(self.errs(res, "API"), [])
        self.assertEqual([i[0] for i in res.items], ["INFO"])

    def test_local_shadow_not_engine(self):
        write(self.mod, "scripts/a.lua", "local message = {}\nmessage.foo()\n")
        res, _ = self.run_check()
        self.assertEqual(res.items, [])

    def test_prefixed_module_not_engine(self):
        write(self.mod, "scripts/a.lua", "sb2_storage.load()\nx.world.id()\n")
        res, _ = self.run_check()
        self.assertEqual(res.items, [])

    def test_fu_copy_skips_api(self):
        write(self.mod, "a.lua", "world.openstarbound()\n_G.x = 1\n")
        res, _ = self.run_check(kind="fu_copy")
        self.assertEqual(res.items, [])

    def test_allowlist_loader_merges_manual(self):
        p = os.path.join(self.t, "al.json")
        write(self.t, "al.json", '{"tables": {"sb": ["logInfo"]}, "manual": {"sb": {"logWarn": "why"}}}')
        a = cec.load_allowlist(p)
        self.assertEqual(a["sb"], {"logInfo", "logWarn"})


class GlobalTest(Base):
    def test_fail_missing_decl(self):
        write(self.mod, "scripts/a.lua", "x = 1\n_G['a'] = 1\n")
        res, _ = self.run_check()
        self.assertEqual(len(self.errs(res, "GLOBAL")), 1)

    def test_fail_decl_after_use(self):
        write(self.mod, "scripts/a.lua", "_G.a = 1\nlocal _G = _G or _ENV\n")
        res, _ = self.run_check()
        self.assertEqual(len(self.errs(res, "GLOBAL")), 1)

    def test_pass_decl_first(self):
        write(self.mod, "scripts/a.lua", "local _G = _G or _ENV -- note\n_G['a'] = 1\n")
        res, _ = self.run_check()
        self.assertEqual(res.items, [])

    def test_pass_no_use(self):
        write(self.mod, "scripts/a.lua", "-- _G in comment\nlocal s = '_G'\n")
        res, _ = self.run_check()
        self.assertEqual(res.items, [])


class AssetTest(Base):
    def test_fail_missing_asset(self):
        write(self.mod, "objects/x/pane.config",
              '{"gui": {"background": {"fileBody": "/interface/scripted/blockbuilder/bg.png"}}}')
        res, _ = self.run_check()
        e = self.errs(res, "ASSET")
        self.assertEqual(len(e), 1)
        self.assertIn("blockbuilder", e[0][4])

    def test_pass_in_vanilla_fu_mod_with_suffixes(self):
        write(self.mod, "objects/x/own.png", "x")
        write(self.mod, "objects/x/pane.config",
              '{ // comment\n "a": "/interface/ok.png:idle", "b": "/zb/fu.png?hueshift=10",\n'
              ' "c": "/objects/x/own.png", "d": "/objects/x/%s.png", "e": "/objects/<n>.png"}')
        res, _ = self.run_check()
        self.assertEqual(res.items, [])

    def test_lua_string_asset(self):
        write(self.mod, "scripts/a.lua", 'local p = "/scripts/nope.lua"\nlocal q = "/interface/ok.png"\n')
        res, _ = self.run_check()
        e = self.errs(res, "ASSET")
        self.assertEqual([x[2] for x in e], [1])

    def test_relative_in_object(self):
        write(self.mod, "objects/x/x.png", "x")
        write(self.mod, "objects/x/x.object",
              '{"inventoryIcon": "x_icon.png", "orientations": [{"image": "x.png:<color>.0"}, {"image": "x.png"}]}')
        res, _ = self.run_check()
        e = self.errs(res, "ASSET")
        self.assertEqual(len(e), 1)
        self.assertIn("x_icon.png", e[0][4])

    def test_fu_copy_assets_checked(self):
        write(self.mod, "a.lua", 'local p = "/interface/missing.png"\n')
        res, _ = self.run_check(kind="fu_copy")
        self.assertEqual(len(self.errs(res, "ASSET")), 1)

    def test_missing_tree_is_skip_not_pass(self):
        write(self.mod, "a.lua", "x = 1\n")
        _, ck = self.run_check(van=os.path.join(self.t, "nonexistent"))
        self.assertTrue(any("vanilla" in s for s in ck.skipped))

    def test_ignore_marker(self):
        write(self.mod, "a.lua", 'local p = "/nope.config" -- sb2-compat-ignore\n')
        res, _ = self.run_check()
        self.assertEqual(res.items, [])


PANE = '''{
  "scriptWidgetCallbacks" : [%s],
  "scripts" : ["/objects/x/pane.lua"],
  "gui" : {
    "a" : {"type": "button", "callback": "doA"},
    "b" : {"type": "button", "callback": "close"},
    "lst" : {"type": "list", "callback": "rowSel", "schema": {"listTemplate": {"x": {"callback": "inner"}}}}
  }
}'''


class PaneTest(Base):
    def setUp(self):
        super().setUp()
        write(self.mod, "objects/x/pane.lua", "function doA() end\nfunction rowSel() end\nfunction inner() end\n")

    def test_fail_missing_callback(self):
        write(self.mod, "objects/x/pane.config", PANE % '"doA", "rowSel"')
        res, _ = self.run_check()
        e = self.errs(res, "PANE")
        self.assertEqual(len(e), 1)
        self.assertIn("inner", e[0][4])

    def test_pass_all_listed(self):
        write(self.mod, "objects/x/pane.config", PANE % '"doA", "rowSel", "inner"')
        res, _ = self.run_check()
        self.assertEqual(res.items, [])

    def test_warn_listed_but_undefined(self):
        write(self.mod, "objects/x/pane.config", PANE % '"doA", "rowSel", "inner", "ghost"')
        res, _ = self.run_check()
        self.assertEqual(self.errs(res, "PANE"), [])
        w = [i for i in res.items if i[0] == "WARN"]
        self.assertEqual(len(w), 1)
        self.assertIn("ghost", w[0][4])

    def test_callback_list_form(self):
        write(self.mod, "objects/y/pane.config",
              '{"scripts": ["/objects/x/pane.lua"], "scriptWidgetCallbacks": ["doA"],'
              ' "gui": {"a": {"callback": ["doA", "other"]}}}')
        res, _ = self.run_check()
        e = self.errs(res, "PANE")
        self.assertEqual(len(e), 1)
        self.assertIn("other", e[0][4])


class MainTest(Base):
    def test_exit_codes(self):
        write(self.mod, "a.lua", "x = 1\n")
        al = os.path.join(self.t, "al.json")
        write(self.t, "al.json", '{"tables": {}}')
        base = ["--repo", self.t, "--scope", self.mod, "--allowlist", al]
        self.assertEqual(cec.main(base + ["--vanilla", self.van, "--fu", self.fu]), 0)
        self.assertEqual(cec.main(base + ["--vanilla", self.van, "--fu", os.path.join(self.t, "nope")]), 2)
        write(self.mod, "b.lua", "_G.x = 1\n")
        self.assertEqual(cec.main(base + ["--vanilla", self.van, "--fu", self.fu]), 1)


if __name__ == "__main__":
    unittest.main(verbosity=1)
