#!/usr/bin/env python3
"""Generator for the sb2_ironbeacon placeholder sprite (not shipped in the mod).

The vanilla Iron Beacon art does not exist in the game files (only the leftover
Lua), so this draws an ORIGINAL placeholder in Starbound pixel-art style: dark
1px outline, 4-tone iron shading lit from top-left, a signal mast with two
cross arms on a foot plate and a red beacon lamp on top. No anti-aliasing,
transparent background. Pure Python (zlib only), reuses helpers of
draw_sb2_market.py. No game art is copied.

Outputs:
  mod/objects/sb2_bosses/sb2_ironbeacon/sb2_ironbeacon.png       16x32 (object image)
  mod/objects/sb2_bosses/sb2_ironbeacon/sb2_ironbeacon_icon.png  16x16 (inventory icon)
  prototypes/sprites/sb2_ironbeacon_preview.png                  6x enlarged review sheet

Usage: python prototypes/sprites/draw_sb2_ironbeacon.py
"""
import os

import draw_sb2_market as base

ROOT = base.ROOT
OBJ_DIR = os.path.join(ROOT, "mod", "objects", "sb2_bosses", "sb2_ironbeacon")
OUT_DIR = base.OUT_DIR

# Extra palette entries (red signal lamp), added to the shared palette dict.
base.P["r0"] = base.hexc("7a1414")   # lamp shadow
base.P["r1"] = base.hexc("c42626")   # lamp mid
base.P["r2"] = base.hexc("ff5a4a")   # lamp light
base.P["r3"] = base.hexc("ffc1a8")   # lamp highlight

Canvas = base.Canvas


def lamp(cv, cx, cy):
    """5x5 round signal lamp centred at (cx, cy), lit from top-left."""
    shape = [
        ".ooo.",
        "oabco",
        "obccd",
        "ocddo",
        ".ooo.",
    ]
    cmap = {"o": "out", "a": "r3", "b": "r2", "c": "r1", "d": "r0"}
    for j, row in enumerate(shape):
        for i, ch in enumerate(row):
            if ch != ".":
                cv.set(cx - 2 + i, cy - 2 + j, cmap[ch])


def draw_object():
    cv = Canvas(16, 32)
    # foot plate (y 27..31)
    cv.bevel(1, 27, 14, 31)
    cv.rect(0, 30, 15, 31, "out")
    cv.rect(1, 30, 14, 30, "m0")
    cv.set(0, 30, "out")
    cv.set(1, 30, "m1")
    # control box on the plate (y 22..27)
    cv.bevel(4, 21, 11, 27)
    cv.set(6, 24, "led")
    cv.set(8, 24, "a2")
    cv.set(9, 24, "a1")
    # mast (x 6..9, y 7..21): outline + two tones
    cv.rect(6, 7, 9, 21, "out")
    cv.rect(7, 7, 8, 21, "m1")
    for y in range(7, 21):
        cv.set(7, y, "m2")
        cv.set(8, y, "m0")
    # cross arms (y 11 and y 16)
    for y, half in ((11, 5), (16, 4)):
        cv.rect(8 - half - 1, y - 1, 7 + half + 1, y + 1, "out")
        cv.rect(8 - half, y, 7 + half, y, "m2")
        cv.rect(8 - half, y + 1, 7 + half, y + 1, "m1")
        cv.set(8 - half - 1, y - 1, base.T)
        cv.set(7 + half + 1, y - 1, base.T)
        cv.set(8 - half, y - 1, "out")
        cv.set(7 + half, y - 1, "out")
    # arm-end insulators
    for x in (2, 13):
        cv.set(x, 12, "a2")
    for x in (3, 12):
        cv.set(x, 17, "a1")
    # beacon lamp on top (y 1..5)
    lamp(cv, 8, 4)
    cv.set(7, 7, "m3")
    return cv


def draw_icon():
    cv = Canvas(16, 16)
    cv.bevel(2, 12, 13, 15)
    cv.rect(7, 4, 8, 12, "out")
    for y in range(4, 12):
        cv.set(7, y, "m2")
        cv.set(8, y, "m0")
    cv.rect(4, 7, 11, 8, "out")
    cv.rect(5, 8, 10, 8, "m1")
    cv.rect(5, 7, 10, 7, "m2")
    lamp(cv, 8, 3)
    return cv


def main():
    os.makedirs(OBJ_DIR, exist_ok=True)
    obj, icon = draw_object(), draw_icon()
    base.write_png(os.path.join(OBJ_DIR, "sb2_ironbeacon.png"), obj)
    base.write_png(os.path.join(OBJ_DIR, "sb2_ironbeacon_icon.png"), icon)
    sheet, bg = base.preview(obj, icon)
    base.write_png(os.path.join(OUT_DIR, "sb2_ironbeacon_preview.png"), sheet, scale=6, bg=bg)
    print("ok")


if __name__ == "__main__":
    main()
