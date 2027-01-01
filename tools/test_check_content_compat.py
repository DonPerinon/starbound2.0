#!/usr/bin/env python3
"""Tests of tools/check_content_compat.py on fixture trees. Each planted violation = exactly one
finding with its rule number. Stdlib only."""
import contextlib
import io
import json
import os
import shutil
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import check_content_compat as cc  # noqa: E402

PNG = b"\x89PNG fixture vanilla image"
FAILED = []


def check(cond, label):
    print(("PASS  " if cond else "FAIL  ") + label)
    if not cond:
        FAILED.append(label)


def put(root, rel, data):
    path = os.path.join(root, rel)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    if not isinstance(data, bytes):
        data = (data if isinstance(data, str) else json.dumps(data)).encode()
    with open(path, "wb") as fh:
        fh.write(data)


def base(tmp):
    van, fu, repo = (os.path.join(tmp, n) for n in ("vanilla", "fu", "repo"))
    put(van, "items/ironbar.item", {"itemName": "ironbar", "price": 10})
    put(van, "objects/flag.png", PNG)
    put(van, "objects/shop.object", '// comment\n{"objectName": "shop", "scripts": ["/a.lua"],}')
    put(van, "recipes/x.recipe", {"input": [], "output": {"item": "ironbar"}, "groups": ["craftinganvil2"]})
    put(fu, "_metadata", {"version": "1.0"})
    put(fu, "items/fubar.item", {"itemName": "fubar", "price": 100})
    put(repo, "mod/_metadata", {"name": "x"})
    put(repo, "mod/sb2_b.lua", "return 1")
    put(repo, "mod/objects/sb2_x/sb2_flag.object", {"objectName": "sb2_flag", "image": "/objects/flag.png", "price": 0})
    put(repo, "mod/objects/shop.object.patch", [
        [{"op": "test", "path": "/scripts"}, {"op": "add", "path": "/scripts/-", "value": "/sb2_b.lua"}],
        [{"op": "test", "path": "/scripts", "inverse": True}, {"op": "add", "path": "/scripts", "value": []}]])
    put(repo, "mod/recipes/sb2_x/sb2_flag.recipe",
        {"input": [{"item": "ironbar", "count": 2}], "output": {"item": "sb2_flag", "count": 1},
         "groups": ["craftinganvil2"]})
    put(repo, "tools/content_compat.json", {"schema_version": 1, "scopes": ["mod"],
                                            "prefix_path_exceptions": {"_metadata": "x", "configs/lang/": "x"}})
    return van, fu, repo


def run(van, fu, repo, *extra):
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        code = cc.main(["--vanilla", van, "--fu", fu, "--repo", repo,
                        "--config", os.path.join(repo, "tools", "content_compat.json")] + list(extra))
    lines = [l for l in out.getvalue().split("\n") if l.startswith(("ERROR", "WARN"))]
    return code, lines


def case(label, rule, mutate, lock_after=True, count=1):
    tmp = tempfile.mkdtemp()
    try:
        van, fu, repo = base(tmp)
        if not lock_after:
            run(van, fu, repo, "--update-lock")
        mutate(van, fu, repo)
        if lock_after:
            # lock of the clean part; a violation may keep --update-lock from writing, check separately
            run(van, fu, repo, "--update-lock")
        code, lines = run(van, fu, repo, "--strict-lock")
        lines = [l for l in lines if "lock file is missing" not in l]
        check(code == 1 and len(lines) == count and all("[%s]" % rule in l for l in lines),
              "%s -> [%s] x%d (got %s)" % (label, rule, count, lines))
    finally:
        shutil.rmtree(tmp)


def main():
    tmp = tempfile.mkdtemp()
    try:
        van, fu, repo = base(tmp)
        code, lines = run(van, fu, repo, "--update-lock")
        check(code == 0 and not lines, "clean mod writes the lock (%s)" % lines)
        code, lines = run(van, fu, repo, "--strict-lock")
        check(code == 0 and not lines, "clean mod passes (%s)" % lines)
        put(van, "objects/flag.png", PNG + b"!")
        code, lines = run(van, fu, repo)
        check(code == 0 and len(lines) == 1 and lines[0].startswith("WARN"), "changed hash warns (%s)" % lines)
        code, lines = run(van, fu, repo, "--strict-lock")
        check(code == 1, "changed hash fails --strict-lock")
        os.remove(os.path.join(van, "objects", "flag.png"))
        code, lines = run(van, fu, repo)
        check(code == 1 and any("does not exist" in l for l in lines), "removed asset is an error (%s)" % lines)
    finally:
        shutil.rmtree(tmp)
    check(cc.main(["--vanilla", "/nonexistent", "--fu", "/nonexistent"]) == 2, "missing tree exits 2")

    def mod(rel, data):
        return lambda van, fu, repo: put(repo, "mod/" + rel, data)

    case("file path of vanilla", "R2", lambda v, f, r: (put(v, "sb2_x/a.config", {}), put(r, "mod/sb2_x/a.config", {})))
    case("new file without sb2", "R1", mod("items/thing.png", b"mine"))
    case("id without sb2", "R1", mod("items/sb2_a.item", {"itemName": "thing", "price": 0}))
    case("copied PNG", "R4", mod("objects/sb2_x/sb2_copy.png", PNG))
    case("material", "R6", mod("tiles/sb2_rock.material", {}))
    case("replace in a patch", "R7", mod("items/ironbar.item.patch", [{"op": "replace", "path": "/price", "value": 1}]),
         count=1)
    case("add over an existing key", "R7a", mod("objects/shop.object.patch",
                                                [{"op": "add", "path": "/scripts", "value": []}]))
    case("unguarded new key", "R7a", mod("objects/shop.object.patch",
                                         [{"op": "add", "path": "/newKey", "value": 1}]))
    case("recipe of a FU item", "R8", mod("recipes/sb2_x/sb2_y.recipe",
                                          {"input": [{"item": "ironbar"}], "output": {"item": "fubar"}, "groups": []}))
    case("unknown recipe group", "R13", mod("recipes/sb2_x/sb2_y.recipe",
         {"input": [{"item": "ironbar"}], "output": {"item": "sb2_flag"}, "groups": ["newstation"]}))
    items = {"schema_version": 1, "price_ratio_max": 0.8, "books": [],
             "items": {"sb2_doc": {"class": "document"}, "sb2_part": {"class": "crafted"}}}

    def priced(doc_price, part_price):
        def f(van, fu, repo):
            put(repo, "mod/configs/sb2_items.config", items)
            put(repo, "mod/items/sb2_x/sb2_doc.item", {"itemName": "sb2_doc", "price": doc_price})
            put(repo, "mod/items/sb2_x/sb2_part.item", {"itemName": "sb2_part", "price": part_price})
            put(repo, "mod/recipes/sb2_x/sb2_part.recipe",
                {"input": [{"item": "ironbar", "count": 1}], "output": {"item": "sb2_part"}, "groups": []})
        return f
    case("document with a price", "R14", priced(5, 8))
    case("crafted price above 0.8 of the inputs", "R14", priced(0, 9))
    case("stale lock", "LOCK", lambda v, f, r: put(r, "mod/objects/sb2_x/sb2_other.object",
                                                   {"objectName": "sb2_other", "image": "/items/fubar.item"}),
         lock_after=False)

    print("ALL PASS" if not FAILED else "%d FAILED" % len(FAILED))
    return 1 if FAILED else 0


if __name__ == "__main__":
    sys.exit(main())
