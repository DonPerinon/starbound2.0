#!/usr/bin/env python3
"""Generator for the sb2_tf_scanner sprite and icon (not shipped in the mod).

Standing planet scanner: dish on a short mast over a metal base with a small planet screen. Reuses the
Canvas / palette of draw_sb2_market.py. The pane reuses the grid monitor art.

Usage: python prototypes/sprites/draw_sb2_tf_scanner.py
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from draw_sb2_market import Canvas, write_png  # noqa: E402

ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
OBJ_DIR = os.path.join(ROOT, "mod", "objects", "sb2_terraform")


def draw_object():
    cv = Canvas(16, 24)
    # base cabinet with planet screen
    cv.bevel(1, 12, 14, 23)
    cv.rect(3, 14, 12, 20, "scr0")
    for y, x0, x1 in ((15, 6, 9), (16, 5, 10), (17, 5, 10), (18, 5, 10), (19, 6, 9)):
        cv.rect(x0, y, x1, y, "g1")
    cv.rect(6, 16, 7, 17, "a1")
    cv.line([(3, 18), (12, 15)], "a2")
    cv.set(4, 22, "led")
    cv.set(6, 22, "a2")
    cv.rect(9, 22, 12, 22, "m0")
    # mast and dish
    cv.rect(7, 8, 8, 11, "m0")
    cv.line([(2, 2), (5, 6), (10, 7), (13, 4)], "a1")
    cv.line([(3, 2), (6, 5), (10, 6), (12, 4)], "a2")
    cv.line([(8, 5), (10, 1)], "m0")
    cv.set(10, 1, "led")
    return cv


def main():
    obj = draw_object()
    write_png(os.path.join(OBJ_DIR, "sb2_tf_scanner.png"), obj)
    # icon: the dish and the planet screen, cropped from the object
    cv = Canvas(16, 16)
    for y, x0, x1 in ((5, 6, 9), (6, 4, 11), (7, 3, 12), (8, 3, 12), (9, 3, 12), (10, 3, 12), (11, 4, 11), (12, 6, 9)):
        cv.rect(x0, y, x1, y, "g1")
    cv.rect(5, 7, 7, 8, "a1")
    cv.line([(1, 12), (14, 5)], "a2")
    cv.set(14, 2, "led")
    cv.line([(11, 3), (13, 5)], "m0")
    write_png(os.path.join(OBJ_DIR, "sb2_tf_scanner_icon.png"), cv)
    print("ok")


if __name__ == "__main__":
    main()
