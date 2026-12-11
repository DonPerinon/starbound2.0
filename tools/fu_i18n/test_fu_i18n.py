#!/usr/bin/env python3
"""Smoke test for extract_strings + build_patches on the bundled fixture."""
import json, os, shutil, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
PY = sys.executable


def run(*args):
    return subprocess.run([PY, *args], check=True, capture_output=True, text=True).stdout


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


def main():
    tmp = tempfile.mkdtemp(prefix="fu_i18n_")
    check_lenient_parser(tmp)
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
    assert patch == [{"op": "replace", "path": "/shortdescription", "value": "Testovací ruda"}], patch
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
    shutil.rmtree(tmp)
    print("fu_i18n smoke test: OK")


if __name__ == "__main__":
    main()
