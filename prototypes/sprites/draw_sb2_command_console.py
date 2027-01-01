#!/usr/bin/env python3
"""Generator for the sb2_command_console sprite, icon and half-width list rows (not shipped in the mod).

Desk console (32x24): metal body on two legs, slanted dark screen with a small star map (three system
dots joined by an amber route and a green fleet marker) and a row of buttons. The pane reuses the grid
monitor background art by reference; only the half-width list rows (158x13) are new. Reuses the Canvas /
palette of draw_sb2_market.py.

Usage: python prototypes/sprites/draw_sb2_command_console.py
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from draw_sb2_market import P, Canvas, write_png  # noqa: E402

ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
OBJ_DIR = os.path.join(ROOT, "mod", "objects", "sb2_command_console")


def draw_object():
    cv = Canvas(32, 24)
    # nohy a podstava
    cv.rect(4, 0, 6, 9, "m0")
    cv.rect(25, 0, 27, 9, "m0")
    cv.rect(3, 0, 7, 0, "out")
    cv.rect(24, 0, 28, 0, "out")
    # telo pultu
    cv.bevel(1, 8, 30, 13)
    for i, c in enumerate(("g1", "a2", "led", "m3", "a1")):
        cv.rect(4 + i * 5, 10, 5 + i * 5, 11, c)
    # obrazovka (sikma: horny okraj dlhsi)
    cv.bevel(2, 14, 29, 23)
    cv.rect(4, 15, 27, 21, "scr0")
    for x in range(6, 27, 5):
        cv.set(x, 18, "scr1")
    cv.line([(7, 16), (15, 20), (24, 17)], "a1")
    for x, y in ((7, 16), (15, 20), (24, 17)):
        cv.set(x, y, "a3")
    cv.set(12, 18, "g2")
    cv.set(13, 18, "g1")
    cv.px.reverse()  # kreslene s y hore (podstava y 0), Canvas ma y 0 hore
    return cv


def draw_icon():
    cv = Canvas(16, 16)
    cv.rect(2, 0, 3, 4, "m0")
    cv.rect(12, 0, 13, 4, "m0")
    cv.bevel(0, 4, 15, 7)
    cv.set(3, 5, "g1")
    cv.set(6, 5, "a2")
    cv.set(9, 5, "led")
    cv.bevel(1, 8, 14, 15)
    cv.rect(2, 9, 13, 14, "scr0")
    cv.line([(3, 10), (8, 13), (12, 11)], "a1")
    cv.set(6, 12, "g2")
    cv.px.reverse()
    return cv


def row(selected):
    cv = Canvas(158, 13)
    cv.rect(0, 0, 157, 12, (120, 140, 190, 255) if selected else (46, 52, 68, 255))
    cv.rect(1, 1, 156, 11, (70, 86, 120, 255) if selected else (38, 43, 57, 255))
    return cv


def main():
    os.makedirs(OBJ_DIR, exist_ok=True)
    write_png(os.path.join(OBJ_DIR, "sb2_command_console.png"), draw_object())
    write_png(os.path.join(OBJ_DIR, "sb2_command_console_icon.png"), draw_icon())
    write_png(os.path.join(OBJ_DIR, "sb2_console_row.png"), row(False))
    write_png(os.path.join(OBJ_DIR, "sb2_console_row_selected.png"), row(True))
    print("ok", len(P))


if __name__ == "__main__":
    main()
