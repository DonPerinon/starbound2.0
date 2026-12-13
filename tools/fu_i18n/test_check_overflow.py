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
