#!/usr/bin/env python3
"""Generator for the sb2_grid_monitor sprite, icon and pane art (not shipped in the mod).

Wall-mounted panel: metal frame, dark screen with a green supply line over an amber demand bar
chart and three status LEDs. Reuses the Canvas / palette of draw_sb2_market.py and the PNG writer of
the pane art.

Usage: python prototypes/sprites/draw_sb2_grid_monitor.py
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from draw_sb2_market import P, Canvas, write_png  # noqa: E402

ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
OBJ_DIR = os.path.join(ROOT, "mod", "objects", "sb2_grid_monitor")

RIM, BAND, BASE, WELL, BLACK = (28, 79, 111, 255), (15, 49, 69, 255), (40, 40, 45, 255), (20, 20, 20, 255), (0, 0, 0, 255)
PANE_W, HEADER_H, BODY_H, FOOTER_H = 360, 25, 270, 22


def draw_object():
    cv = Canvas(16, 16)
    cv.bevel(0, 1, 15, 14)
    cv.rect(2, 3, 13, 10, "scr0")
    for x, h in ((3, 2), (5, 4), (7, 3), (9, 5), (11, 2)):
        cv.rect(x, 10 - h + 1, x + 1, 10, "a1")
        cv.rect(x, 10 - h + 1, x + 1, 10 - h + 1, "a2")
    cv.line([(2, 6), (5, 4), (8, 5), (13, 3)], "g1")
    for x, c in ((3, "g1"), (5, "a2"), (7, "led")):
        cv.set(x, 12, c)
    cv.rect(10, 12, 12, 12, "m0")
    return cv


def pane_art(w, h, kind):
    def px(x, y):
        edge = x in (0, w - 1)
        if kind == "header":
            if y == 0 or edge:
                return RIM
            return BLACK if y == h - 1 else BAND
        if kind == "footer":
            if y == h - 1 or edge:
                return RIM
            return BLACK if y == 0 else BAND
        if edge:
            return RIM
        if 4 <= x <= w - 5 and 3 <= y <= h - 4:
            return BLACK if x in (4, w - 5) or y in (3, h - 4) else WELL
        return BASE
    cv = Canvas(w, h)
    for y in range(h):
        for x in range(w):
            cv.set(x, y, px(x, y))
    return cv


def row(selected):
    cv = Canvas(334, 13)
    cv.rect(0, 0, 333, 12, (120, 140, 190, 255) if selected else (46, 52, 68, 255))
    cv.rect(1, 1, 332, 11, (70, 86, 120, 255) if selected else (38, 43, 57, 255))
    return cv


def main():
    obj = draw_object()
    write_png(os.path.join(OBJ_DIR, "sb2_grid_monitor.png"), obj)
    write_png(os.path.join(OBJ_DIR, "sb2_grid_monitor_icon.png"), obj)
    for name, h in (("header", HEADER_H), ("body", BODY_H), ("footer", FOOTER_H)):
        write_png(os.path.join(OBJ_DIR, "sb2_grid_%s.png" % name), pane_art(PANE_W, h, name))
    write_png(os.path.join(OBJ_DIR, "sb2_grid_row.png"), row(False))
    write_png(os.path.join(OBJ_DIR, "sb2_grid_row_selected.png"), row(True))
    print("ok", len(P))


if __name__ == "__main__":
    main()
