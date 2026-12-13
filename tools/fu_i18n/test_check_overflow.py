#!/usr/bin/env python3
"""Test for check_overflow.py on a generated pane (fixed 5 px per char, no font needed).

  python3 tools/fu_i18n/test_check_overflow.py
"""
import json, os, shutil, struct, sys, tempfile, zlib

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from check_overflow import Measurer, png_size, run  # noqa: E402


def write_png(path, w, h):
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)
    raw = b"".join(b"\x00" + b"\x00\x00\x00\x00" * w for _ in range(h))
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as fh:
        fh.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
                 + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))


def check_lists(tmp, root, e):
    """list_layout: which list labels get a layout fix, the patch it writes, and the
    --lists wrap statistics (5 px per char, wrapWidth 50 = 10 chars a line)."""
    import list_layout
    from check_overflow import run_lists
    slot = {"type": "itemslot", "position": [3, 1]}
    crafting = {"type": "label", "position": [25, 5], "hAnchor": "left", "wrapWidth": 50, "value": "x"}
    shop = {"type": "label", "position": [21, 11], "hAnchor": "left", "wrapWidth": 50, "value": "x"}
    merchant = {"type": "label", "position": [22, 18], "vAnchor": "top", "lineSpacing": 1.05,
                "wrapWidth": 50, "value": "x"}
    atlas = {"type": "label", "position": [70, 10], "vAnchor": "top", "wrapWidth": 50, "value": "x"}
    tiny = {"type": "label", "position": [0, 0], "wrapWidth": 50, "value": "x"}
    pane = {"gui": {"scroll": {"type": "scrollArea", "children": {
        "craft": {"type": "list", "schema": {"memberSize": [159, 20], "listTemplate": {
            "itemIcon": slot, "itemName": crafting}}},
        "shop": {"type": "list", "schema": {"memberSize": [156, 20], "listTemplate": {
            "itemIcon": slot, "itemName": shop}}},
        "merchant": {"type": "list", "schema": {"memberSize": [156, 20], "listTemplate": {
            "itemIcon": slot, "itemName": merchant}}},
        "atlas": {"type": "list", "schema": {"memberSize": [182, 32], "listTemplate": {"name": atlas}}},
        "tiny": {"type": "list", "schema": {"memberSize": [268, 10], "listTemplate": {"message": tiny}}},
        "noSize": {"type": "list", "schema": {"listTemplate": {"itemName": crafting}}}}}}}
    with open(os.path.join(root, "interface/test/list.config"), "w", encoding="utf-8") as fh:
        json.dump(pane, fh)
    found = {x["pointer"].split("/")[4]: x for x in list_layout.scan({"test": root})
             if x["asset"] == "/interface/test/list.config"}
    assert set(found) == {"craft", "shop", "merchant", "atlas", "tiny"}, sorted(found)
    # crafting: bottom anchored at 5, two lines (5 + 18.4) poke out of the 20 px row -> centred
    assert found["craft"]["fix"] == ("centre", "mid", [25, 10], 1.0), found["craft"]["fix"]
    # shop row with a price below: one line keeps its place (top 19), the second goes down
    assert found["shop"]["fix"] == ("keep", "top", [21, 19], 1.0), found["shop"]["fix"]
    # merchant fits two lines already; atlas would move 10 px (a quest name sits above);
    # a 10 px row never fits two lines
    assert found["merchant"]["fix"] is None and found["atlas"]["fix"] is None and found["tiny"]["fix"] is None
    assert list_layout.fitting_lines(found["craft"]) == 2 and list_layout.fitting_lines(found["merchant"]) == 2
    assert list_layout.max_lines(5, "bottom", 8, 1.3, 20) == 1

    out = os.path.join(tmp, "mod")
    os.makedirs(out)
    per = list_layout.write(list(found.values()), out)
    assert sorted(per) == ["/interface/test/list.config"], per
    with open(os.path.join(out, "interface/test/list.config.patch1"), encoding="utf-8") as fh:
        sets = json.load(fh)
    assert len(sets) == 2, sets
    craft = sets[0]
    p = "/gui/scroll/children/craft/schema/listTemplate/itemName"
    assert craft[0] == {"op": "test", "path": p + "/position", "value": [25, 5]}, craft[0]
    assert craft[1] == {"op": "test", "path": p + "/vAnchor", "inverse": True}, craft[1]
    assert {o["op"] for o in craft[2:]} == {"replace", "add"}
    # the patch applied by hand gives the fixed layout
    label = dict(crafting)
    for o in craft[2:]:
        label[o["path"].rsplit("/", 1)[-1]] = o["value"]
    assert label["position"] == [25, 10] and label["vAnchor"] == "mid" and label["lineSpacing"] == 1.0
    list_layout.write([], out)   # a rerun removes what it wrote before
    assert not os.path.exists(os.path.join(out, "interface/test/list.config.patch1"))

    # wrap statistics over item names (atlas / tiny show no item slot, so they are left out)
    os.makedirs(os.path.join(root, "objects"), exist_ok=True)
    table = {"schema_version": 1, "language": "cs", "entries": {
        "/objects/a.object|/shortdescription": e("Lamp", "Lampa"),                     # 1 / 1 line
        "/objects/b.object|/shortdescription": e("Big lamp", "Velka lampa"),           # 1 / 2 lines
        "/objects/c.object|/shortdescription": e("Tiny lamp", "Mala zavesna lampa na zed"),  # 1 / 3
        "/objects/c.object|/description": e("Not a name", "Neni to nazev predmetu"),
    }}
    tpath = os.path.join(tmp, "list_cs.json")
    with open(tpath, "w", encoding="utf-8") as fh:
        json.dump(table, fh)
    text, data = run_lists([("test", tpath)], {"test": root}, None)
    assert data["names"] == 3, data["names"]
    groups = {(g["fit_before"], g["fit_after"]): g for g in data["groups"]}
    assert set(groups) == {(1, 2), (2, 2)}, sorted(groups)
    g = groups[(1, 2)]
    assert g["lines"]["en"] == {"1": 3} and g["lines"]["cs"] == {"1": 1, "2": 1, "3+": 1}, g["lines"]
    assert [b["cs"] for b in g["not_fitting"]] == ["Mala zavesna lampa na zed"], g["not_fitting"]
    assert "cs names that do not fit (1" in text
    print("  list rows checked")


def main():
    tmp = tempfile.mkdtemp(prefix="overflow_")
    root = os.path.join(tmp, "assets")
    write_png(os.path.join(root, "interface/test/body.png"), 200, 100)
    write_png(os.path.join(root, "interface/test/check.png"), 8, 8)
    write_png(os.path.join(root, "interface/test/button.png"), 40, 12)
    assert png_size(os.path.join(root, "interface/test/button.png")) == [40, 12]
    pane = {"gui": {
        "background": {"type": "background", "fileBody": "/interface/test/body.png"},
        "windowtitle": {"type": "title", "title": "Pane", "subtitle": "Short"},
        # label at x=10, checkbox at x=60 on the same row: 50 px for the text
        "rowLabel": {"type": "label", "position": [10, 50], "value": "ROW"},
        "rowCheck": {"type": "button", "position": [60, 50], "base": "check.png"},
        "fitLabel": {"type": "label", "position": [10, 30], "value": "FIT"},
        "fitCheck": {"type": "button", "position": [60, 30], "base": "check.png"},
        # right anchored at x=150, nothing to the left on the row: 150 px
        "rightLabel": {"type": "label", "position": [150, 70], "hAnchor": "right", "value": "RIGHT"},
        "btn": {"type": "button", "position": [100, 10], "base": "/interface/test/button.png", "caption": "Go"},
        "wrapped": {"type": "label", "position": [10, 10], "wrapWidth": 60, "value": "one two"},
        "scroll": {"type": "scrollArea", "rect": [0, 0, 50, 50], "children": {
            "long": {"type": "label", "position": [0, 0], "wrapWidth": 40, "value": "scrolls fine"}}},
    }}
    os.makedirs(os.path.join(root, "interface/test"), exist_ok=True)
    with open(os.path.join(root, "interface/test/pane.config"), "w", encoding="utf-8") as fh:
        json.dump(pane, fh)

    def e(en, cs):
        return {"en": en, "cs": cs, "status": "draft"}
    f = "/interface/test/pane.config|/gui/"
    table = {"schema_version": 1, "language": "cs", "entries": {
        f + "rowLabel/value": e("ROW", "MUCH LONGER ROW"),        # 75 px > 50
        f + "fitLabel/value": e("FIT", "FITS OK"),                # 35 px <= 50
        f + "rightLabel/value": e("RIGHT", "A" * 29),             # 145 px <= 150
        f + "btn/caption": e("Go", "Go go go go"),                # 55 px > 40
        f + "windowtitle/subtitle": e("Short", "S" * 40),         # 200 > 200-29-14
        f + "windowtitle/title": e("Pane", "Okno"),
        f + "wrapped/value": e("one two", "jedna dva tri ctyri"),  # 1 -> 2 lines at 60 px
        f + "scroll/children/long/value": e("scrolls fine", "posouva se v pohode i dlouhy"),
        "/items/x.item|/description": e("Not a widget", "Vubec ne widget, dlouhy text"),
    }}
    tpath = os.path.join(tmp, "test_cs.json")
    with open(tpath, "w", encoding="utf-8") as fh:
        json.dump(table, fh)

    findings, checked = run([("test", tpath)], {"test": root}, None)
    got = {(x["path"].split("/")[2], x["kind"]) for x in findings}
    assert got == {("rowLabel", "row"), ("btn", "button"), ("windowtitle", "title"), ("wrapped", "wrap")}, got
    assert checked == 7, checked   # the .item description and the scroll-area label are not checked
    row = next(x for x in findings if x["kind"] == "row")
    assert row["available"] == 50 and row["cs_width"] == 75 and row["over"] == 25, row
    assert findings[0]["kind"] in ("row", "button", "title") and findings[-1]["kind"] == "wrap"

    # no width derivable: ratio rule
    pane2 = {"gui": {"lonely": {"type": "label", "position": [10, 10], "hAnchor": "mid", "value": "x"}}}
    with open(os.path.join(root, "interface/test/pane2.config"), "w", encoding="utf-8") as fh:
        json.dump(pane2, fh)
    table["entries"] = {"/interface/test/pane2.config|/gui/lonely/value": e("Sell", "Prodejni hodnota")}
    with open(tpath, "w", encoding="utf-8") as fh:
        json.dump(table, fh)
    findings, _ = run([("test", tpath)], {"test": root}, None)
    assert [x["kind"] for x in findings] == ["ratio"], findings

    check_lists(tmp, root, e)

    # the real font, when the unpacked base game is around: Czech is wider than English
    font = os.path.join(os.path.expanduser("~"), "sb_vanilla_unpacked", "hobo.ttf")
    try:
        import PIL  # noqa: F401
        have_pil = True
    except ImportError:
        have_pil = False
    if os.path.isfile(font) and have_pil:
        m = Measurer(font)
        assert m.width("VÍCENÁSOBNÉ TEXTUROVÁNÍ") > 79 >= m.width("MULTI TEXTURING"), "hobo widths"
        assert m.width("^red;AB^reset;") == m.width("AB")
        print("  hobo.ttf widths checked")
    shutil.rmtree(tmp)
    print("check_overflow test: OK")


if __name__ == "__main__":
    main()
