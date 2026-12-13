#!/usr/bin/env python3
"""Smoke test for extract_strings + build_patches on the bundled fixture."""
import json, os, shutil, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
PY = sys.executable


def run(*args):
    return subprocess.run([PY, *args], check=True, capture_output=True, text=True).stdout


def check_tooltips_abilities_categories(tmp):
    # .tooltip labels, .weaponability names, category labels from the config and from a mod's patch
    sys.path.insert(0, HERE)
    from extract_strings import extract
    root = os.path.join(tmp, "cat_root")
    files = {
        "interface/tooltips/sword.tooltip": {"speed": {"type": "label", "value": "Attack Speed:"}},
        "abilities/spin.weaponability": {"animationParts": {}, "ability": {"name": "Spin Slash", "type": "spinslash"}},
        "items/categories.config": {"labels": {"broadsword": "Broadsword"}},
    }
    for rel, data in files.items():
        os.makedirs(os.path.dirname(os.path.join(root, rel)), exist_ok=True)
        json.dump(data, open(os.path.join(root, rel), "w", encoding="utf-8"))
    mod = os.path.join(tmp, "cat_mod")
    os.makedirs(os.path.join(mod, "items"))
    json.dump([[{"op": "add", "path": "/labels/beecomb", "value": "Bee Comb"}, {"op": "remove", "path": "/labels/x"}]],
              open(os.path.join(mod, "items/categories.config.patch"), "w", encoding="utf-8"))
    got = extract(root)[0]
    assert got == {"/interface/tooltips/sword.tooltip|/speed/value": "Attack Speed:",
                   "/abilities/spin.weaponability|/ability/name": "Spin Slash",
                   "/items/categories.config|/labels/broadsword": "Broadsword"}, got
    got = extract(mod)[0]
    assert got == {"/items/categories.config|/labels/beecomb": "Bee Comb"}, got


def check_lenient_parser(tmp):
    # Real FU cases: // after a value, tab inside a string, // and ", }" inside strings,
    # /* */ comments, trailing commas.
    sys.path.insert(0, HERE)
    from extract_strings import load_json_lenient
    path = os.path.join(tmp, "lenient.item")
    with open(path, "w", encoding="utf-8") as fh:
        fh.write('{\n  "a" : 1,   // trailing comment\n  "b" : "x\ty",\n'
                 '  "url" : "http://example.org/x, }",\n  /* block */ "c" : [1, 2,],\n}\n')
    data = load_json_lenient(path)
    assert data == {"a": 1, "b": "x\ty", "url": "http://example.org/x, }", "c": [1, 2]}, data


def check_placeholders_skipped():
    from extract_strings import collect_strings
    out = []
    collect_strings({"priceLabel": {"value": "0"}, "pct": {"value": "%"}, "name": {"value": "Price"}}, "", out, False)
    assert [p for p, _ in out] == ["/name/value"], out
    print("  placeholders without letters are skipped")


def check_walk_rules():
    from extract_strings import walk
    data = {
        "shortdescription": "Ore",
        "fupeglaciDescription": "Cold as Ithraax Var.",
        "chatOptions": ["Hey you!", "Deals"],
        "scriptConfig": {"dialog": {"converse": {"default": {"default": ["We will never be free."]}},
                                    "portrait": "/npcs/portrait.png", "mood": "angry"},
                         "turnInDescription": "Explore the ruins."},
        "gui": {"title": {"type": "label", "value": "Drag & Drop"},
                "button": {"type": "button", "value": "should stay"},
                "count": {"type": "label", "value": "19/99"},
                "filter": {"type": "textbox", "hint": "Search"},
                "amount": {"type": "textbox", "hint": "0"},
                "other": {"type": "image", "hint": "not a textbox"}},
        "description": "...",
        "buttons": [{"name": "Frackin' Ship"}],
        "dialog": "/dialog/merchant.config",
    }
    out = []
    walk(data, "", out)
    got = dict(out)
    expected = {
        "/shortdescription": "Ore",
        "/fupeglaciDescription": "Cold as Ithraax Var.",
        "/chatOptions/0": "Hey you!", "/chatOptions/1": "Deals",
        "/scriptConfig/dialog/converse/default/default/0": "We will never be free.",
        "/scriptConfig/turnInDescription": "Explore the ruins.",
        "/gui/title/value": "Drag & Drop",
        "/gui/filter/hint": "Search",
    }
    assert got == expected, got


def check_two_tables(tmp):
    """FU + vanilla table into one mod: earlier table wins on the same key; skip-files-in."""
    def entry(en, cs):
        return {"en": en, "cs": cs, "status": "done"}
    fu = {"schema_version": 1, "language": "cs", "entries": {
        "/items/a.item|/shortdescription": entry("A", "FU A")}}
    van = {"schema_version": 1, "language": "cs", "entries": {
        "/items/a.item|/shortdescription": entry("A", "vanilla A"),
        "/items/b.item|/shortdescription": entry("B", "vanilla B")}}
    paths = []
    for name, t in (("fu.json", fu), ("van.json", van)):
        paths.append(os.path.join(tmp, name))
        json.dump(t, open(paths[-1], "w", encoding="utf-8"), ensure_ascii=False)
    mod_dir = os.path.join(tmp, "mod_two")
    out = run(os.path.join(HERE, "build_patches.py"), *paths, mod_dir)
    assert "patch files: 2" in out, out
    a = json.load(open(os.path.join(mod_dir, "items/a.item.patch"), encoding="utf-8"))
    assert a[0]["value"] == "FU A", a
    # skip-files-in: vanilla asset that FU also ships is left out of the vanilla table
    van_root, fu_root = os.path.join(tmp, "van_root"), os.path.join(tmp, "fu_root")
    for root in (van_root, fu_root):
        os.makedirs(os.path.join(root, "items"))
    for root, name in ((van_root, "a.item"), (van_root, "b.item"), (fu_root, "a.item")):
        json.dump({"shortdescription": name}, open(os.path.join(root, "items", name), "w"))
    table = os.path.join(tmp, "van_table.json")
    out = run(os.path.join(HERE, "extract_strings.py"), van_root, table, "--skip-files-in", fu_root)
    keys = set(json.load(open(table, encoding="utf-8"))["entries"])
    assert keys == {"/items/b.item|/shortdescription"}, keys


def main():
    tmp = tempfile.mkdtemp(prefix="fu_i18n_")
    check_lenient_parser(tmp)
    check_tooltips_abilities_categories(tmp)
    check_placeholders_skipped()
    check_walk_rules()
    check_two_tables(tmp)
    table = os.path.join(tmp, "table.json")
    out = run(os.path.join(HERE, "extract_strings.py"), os.path.join(HERE, "fixture"), table, "--source", "fixture@1")
    assert "strings: 5" in out, out
    data = json.load(open(table, encoding="utf-8"))
    key = "/items/generic/testore.item|/shortdescription"
    assert data["entries"][key]["en"] == "Test Ore" and data["entries"][key]["status"] == "todo"
    # translate one, leave others todo, rerun extract: translation must survive
    data["entries"][key].update({"cs": "Testovací ruda", "status": "done"})
    json.dump(data, open(table, "w", encoding="utf-8"), ensure_ascii=False)
    out = run(os.path.join(HERE, "extract_strings.py"), os.path.join(HERE, "fixture"), table, "--source", "fixture@2")
    assert "kept: 5" in out, out
    data = json.load(open(table, encoding="utf-8"))
    assert data["entries"][key]["cs"] == "Testovací ruda" and data["entries"][key]["status"] == "done"
    # build patches: only the done entry is emitted
    mod_dir = os.path.join(tmp, "mod_fu_cs")
    out = run(os.path.join(HERE, "build_patches.py"), table, mod_dir)
    assert "patch files: 1  operations: 1" in out, out
    patch = json.load(open(os.path.join(mod_dir, "items/generic/testore.item.patch"), encoding="utf-8"))
    assert patch == [{"op": "add", "path": "/shortdescription", "value": "Testovací ruda"}], patch
    from build_patches import patch_op
    assert patch_op("/chatOptions/2") == "replace" and patch_op("/scriptConfig/x/0/name") == "add"
    # stale detection: change english source
    fixture_copy = os.path.join(tmp, "fixture")
    shutil.copytree(os.path.join(HERE, "fixture"), fixture_copy)
    item = os.path.join(fixture_copy, "items/generic/testore.item")
    src = json.load(open(item, encoding="utf-8")); src["shortdescription"] = "Test Ore v2"
    json.dump(src, open(item, "w", encoding="utf-8"))
    out = run(os.path.join(HERE, "extract_strings.py"), fixture_copy, table, "--source", "fixture@3")
    assert "stale: 1" in out, out
    data = json.load(open(table, encoding="utf-8"))
    assert data["entries"][key]["status"] == "stale" and data["entries"][key]["en_previous"] == "Test Ore"
    # rebuild: stale entry no longer emitted, old patch removed
    out = run(os.path.join(HERE, "build_patches.py"), table, mod_dir)
    assert "patch files: 0" in out, out
    assert not os.path.exists(os.path.join(mod_dir, "items/generic/testore.item.patch"))
    # import mapping as draft: not emitted by default, emitted with --include-draft;
    # tag mismatch is refused by the importer
    data = json.load(open(table, encoding="utf-8"))
    key2 = "/objects/testbench.object|/shortdescription"
    en2 = data["entries"][key2]["en"]
    data["entries"]["/x/tagged.item|/shortdescription"] = {"en": "^orange;Hot^reset; Ore", "cs": "", "status": "todo"}
    json.dump(data, open(table, "w", encoding="utf-8"), ensure_ascii=False)
    mapping = os.path.join(tmp, "map.json")
    json.dump({en2: "Testovací stůl", "^orange;Hot^reset; Ore": "Horká ruda", "Nope": "x"}, open(mapping, "w", encoding="utf-8"), ensure_ascii=False)
    out = run(os.path.join(HERE, "import_translations.py"), table, mapping, "--field", "shortdescription", "--status", "draft")
    assert "applied: 1" in out and "tag mismatch: 1" in out and "unused keys: 1" in out, out
    data = json.load(open(table, encoding="utf-8"))
    assert data["entries"][key2]["cs"] == "Testovací stůl" and data["entries"][key2]["status"] == "draft"
    out = run(os.path.join(HERE, "build_patches.py"), table, mod_dir)
    assert "patch files: 0" in out, out
    out = run(os.path.join(HERE, "build_patches.py"), table, mod_dir, "--include-draft")
    assert "patch files: 1  operations: 1" in out and "draft included" in out, out
    # build refuses a draft whose tags were broken by hand
    data["entries"]["/x/tagged.item|/shortdescription"].update({"cs": "^orange;Horká ruda", "status": "draft"})
    json.dump(data, open(table, "w", encoding="utf-8"), ensure_ascii=False)
    res = subprocess.run([PY, os.path.join(HERE, "build_patches.py"), table, mod_dir, "--include-draft"], capture_output=True, text=True, check=True)
    assert "patch files: 1  operations: 1" in res.stdout and "tag mismatch" in res.stderr, (res.stdout, res.stderr)
    shutil.rmtree(tmp)
    print("fu_i18n smoke test: OK")


if __name__ == "__main__":
    main()
