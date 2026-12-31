"""Tests for the pure parts of tools/make_friends_package.py.
Run: python tools/test_make_friends_package.py
The launcher itself (.bat) is only checked for shape here; docs/release-friends.md has the manual check."""
import datetime
import json
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import make_friends_package as mfp  # noqa: E402

NEW_VDF = r'''"libraryfolders"
{
	"0"
	{
		"path"		"C:\\Program Files (x86)\\Steam"
		"label"		""
		"apps"
		{
			"228980"		"484138290"
		}
	}
	"1"
	{
		"path"		"D:\\SteamLibrary"
		"apps"
		{
			"211820"		"3790000000"
		}
	}
}
'''

OLD_VDF = r'''"LibraryFolders"
{
	"TimeNextStatsReport"		"1234"
	"ContentStatsID"		"-123"
	"1"		"E:\\Games\\Steam"
}
'''


class Vdf(unittest.TestCase):
    def test_new_format_paths(self):
        self.assertEqual(mfp.parse_libraryfolders(NEW_VDF),
                         [r"C:\Program Files (x86)\Steam", r"D:\SteamLibrary"])

    def test_old_format_has_no_path_keys(self):
        # pre-2021 format keeps libraries as "1" "<path>"; the launcher reads only "path" keys,
        # Steam rewrites the file in the new format on every start since 2021
        self.assertEqual(mfp.parse_libraryfolders(OLD_VDF), [])

    def test_candidates_root_first_no_duplicates(self):
        c = mfp.candidate_packed_paks("c:/program files (x86)/steam", NEW_VDF)
        self.assertEqual(c, [
            r"c:\program files (x86)\steam\steamapps\common\Starbound\assets\packed.pak",
            r"D:\SteamLibrary\steamapps\common\Starbound\assets\packed.pak",
        ])

    def test_candidates_without_vdf(self):
        self.assertEqual(len(mfp.candidate_packed_paks(r"C:\Steam", "")), 1)
        self.assertEqual(mfp.candidate_packed_paks("", ""), [])


class Sbinit(unittest.TestCase):
    def test_template_has_no_base_game(self):
        cfg = json.loads(mfp.sbinit_config())
        self.assertNotIn("assetSources", cfg)
        self.assertEqual(cfg["assetDirectories"], ["assets/", "../mods/"])
        self.assertEqual(cfg["storageDirectory"], "../storage/")
        self.assertEqual(cfg["logDirectory"], "../logs/")

    def test_packed_pak_forward_slashes(self):
        cfg = json.loads(mfp.sbinit_config(r"C:\Program Files (x86)\Steam\steamapps\common\Starbound\assets\packed.pak"))
        self.assertEqual(cfg["assetSources"],
                         ["C:/Program Files (x86)/Steam/steamapps/common/Starbound/assets/packed.pak"])

    def test_extra_dirs(self):
        cfg = json.loads(mfp.sbinit_config("x.pak", [r"D:\ws\729480149"]))
        self.assertEqual(cfg["assetDirectories"][-1], "D:/ws/729480149")

    def test_launcher_writes_same_keys_as_template(self):
        bat = mfp.START_CLIENT_BAT
        for key in ("assetDirectories", "assetSources", "storageDirectory", "logDirectory"):
            self.assertIn('"%s"' % key, bat)
        self.assertIn('"assets/", "../mods/"', bat)
        self.assertIn('"../storage/"', bat)


class Version(unittest.TestCase):
    def test_version_text(self):
        t = mfp.version_text(datetime.date(2026, 12, 31), "a" * 40, "claude/release-main", "b" * 40,
                             "origin/sb2/release-main", "0.1.0-sb2",
                             {"client_sha256": "c" * 64, "client_mtime": "2026-12-20 13:01"}, "table", True)
        self.assertIn("datum / date: 2026-12-31", t)
        self.assertIn("a" * 40 + " (claude/release-main)", t)
        self.assertIn("b" * 40 + " (origin/sb2/release-main), version 0.1.0-sb2", t)
        self.assertIn("server included: yes", t)
        self.assertTrue(t.endswith("\n"))

    def test_package_name(self):
        self.assertEqual(mfp.package_name(datetime.date(2026, 1, 5), "0123456789abcdef"),
                         "sb2-coop-20260105-0123456.zip")


class FileList(unittest.TestCase):
    def test_forbidden(self):
        for bad in ("engine/assets/packed.pak", "mods/x/Packed.PAK", "mods/fu/contents.pak",
                    "mods/steamapps/workshop/content/211820/1/a", "x/workshop/content/1"):
            self.assertTrue(mfp.is_forbidden(bad), bad)
        for ok in ("engine/assets/opensb.pak", "mods/sb2/_metadata", "engine/starbound.exe"):
            self.assertFalse(mfp.is_forbidden(ok), ok)

    def test_check_file_list_raises(self):
        with self.assertRaises(SystemExit):
            mfp.check_file_list([("a", "engine/assets/packed.pak")])
        with self.assertRaises(SystemExit):
            mfp.check_file_list([("a", "x"), ("b", "x")])
        self.assertTrue(mfp.check_file_list([("a", "x"), ("b", "y")]))

    def test_engine_files(self):
        names = ["starbound.exe", "starbound_server.exe", "starbound.pdb", "asset_packer.exe",
                 "SDL3.dll", "steam_api64.dll", "discord_game_sdk.dll", "game_tests.exe"]
        files = mfp.engine_files("D", True, listdir=lambda _d: names)
        arcs = [a for _, a in files]
        self.assertEqual(arcs, ["engine/starbound.exe", "engine/starbound_server.exe", "engine/SDL3.dll",
                                "engine/discord_game_sdk.dll", "engine/steam_api64.dll"])
        no_server = [a for _, a in mfp.engine_files("D", False, listdir=lambda _d: names)]
        self.assertNotIn("engine/starbound_server.exe", no_server)

    def test_engine_files_missing(self):
        with self.assertRaises(SystemExit):
            mfp.engine_files("D", True, listdir=lambda _d: ["starbound.exe", "SDL3.dll"])

    def test_mod_files_excludes_dev(self):
        with tempfile.TemporaryDirectory() as d:
            for rel in ("_metadata", "scripts/a.lua", "tests/t.lua", "README.md", ".generated_by_sb2_fu_i18n"):
                p = os.path.join(d, rel)
                os.makedirs(os.path.dirname(p), exist_ok=True)
                open(p, "w").close()
            arcs = [a for _, a in mfp.mod_files(d, "mods/m")]
            self.assertEqual(arcs, ["mods/m/_metadata", "mods/m/scripts/a.lua"])

    def test_generated_chain_config_is_packaged(self):
        arcs = [a for _, a in mfp.mod_files(os.path.join(mfp.REPO, "mod"), "mods/sb2")]
        for name in ("sb2_chains.config", "sb2_chains_rules.config"):
            self.assertIn("mods/sb2/configs/" + name, arcs)

    def test_mod_set_has_no_prototypes(self):
        self.assertEqual(set(mfp.MODS), {"sb2", "sb2_history", "sb2_fu_cs"})
        self.assertFalse(any("prototypes" in v for v in mfp.MODS.values()))


class Generated(unittest.TestCase):
    def test_files_and_line_endings(self):
        g = mfp.generated_files("v\n", server=True)
        for n in ("START_SB2.bat", "START_SERVER.bat", "engine/find_starbound.cmd", "engine/sbinit.config",
                  "engine/steam_appid.txt", "NAVOD_CS.txt", "NAVOD_SK.txt", "VERSION.txt"):
            self.assertIn(n, g)
        for n in ("START_SB2.bat", "START_SERVER.bat", "engine/find_starbound.cmd"):
            data = g[n]
            data.decode("ascii")  # cmd.exe reads bat files in the OEM code page: ASCII only
            self.assertNotIn(b"\n", data.replace(b"\r\n", b""), n)
        self.assertEqual(g["engine/steam_appid.txt"], b"211820")
        self.assertTrue(g["NAVOD_CS.txt"].startswith(b"\xef\xbb\xbf"))

    def test_no_server(self):
        g = mfp.generated_files("v\n", server=False)
        self.assertNotIn("START_SERVER.bat", g)
        self.assertNotIn(b"START_SERVER.bat", g["NAVOD_SK.txt"])
        self.assertIn("JAZYK", mfp.navod_text("cs", server=False))

    def test_navod_mentions_essentials(self):
        for lang in ("cs", "sk"):
            t = mfp.navod_text(lang)
            for word in ("729480149", "START_SB2.bat", "Smart App Control", "SmartScreen", "Jazyk",
                         "storage", "starbound_path.txt", "21025", "START_SERVER.bat"):
                self.assertIn(word, t, (lang, word))


if __name__ == "__main__":
    unittest.main()
