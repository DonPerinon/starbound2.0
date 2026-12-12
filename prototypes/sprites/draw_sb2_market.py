#!/usr/bin/env python3
"""Generator for the sb2_market terminal sprite (not shipped in the mod).

Draws an original, free-standing trade/market terminal in Starbound pixel-art
style: dark 1px outline, 4-tone metal shading lit from top-left, a screen with
a rising green price chart and an amber price tick, a gold coin on the
pedestal. No anti-aliasing, transparent background. Pure Python (zlib only),
no Pillow needed.

Outputs:
  mod/objects/sb2_market/sb2_market.png       24x32, 1 frame (object image)
  mod/objects/sb2_market/sb2_market_icon.png  16x16 (inventory icon)
  prototypes/sprites/sb2_market_preview.png   6x enlarged review sheet

Usage: python prototypes/sprites/draw_sb2_market.py
"""
import os
import struct
import zlib

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
OBJ_DIR = os.path.join(ROOT, "mod", "objects", "sb2_market")
OUT_DIR = os.path.dirname(os.path.abspath(__file__))


def hexc(s):
    s = s.lstrip("#")
    return (int(s[0:2], 16), int(s[2:4], 16), int(s[4:6], 16), 255)


# Palette (Starbound-like: near-black outline, 4-tone grey metal, saturated
# accents). Every colour used in the sprite is listed here.
P = {
    "out": hexc("151515"),   # outline
    "m0": hexc("383838"),    # metal shadow
    "m1": hexc("555555"),    # metal mid
    "m2": hexc("808080"),    # metal light
    "m3": hexc("b5b5b5"),    # metal highlight (top-left edges)
    "scr0": hexc("0b1f1a"),  # screen background
    "scr1": hexc("16362c"),  # screen grid / glass reflection
    "g0": hexc("1f9a3a"),    # chart green dark (area fill)
    "g1": hexc("3fd84a"),    # chart line
    "g2": hexc("b6ff9c"),    # chart line peak highlight
    "a0": hexc("8a4c14"),    # amber / gold shadow
    "a1": hexc("c47d1e"),    # amber / gold mid
    "a2": hexc("f2b43c"),    # amber / gold light
    "a3": hexc("ffe58a"),    # gold highlight
    "led": hexc("00e4ff"),   # status LED
}
T = (0, 0, 0, 0)


class Canvas:
    def __init__(self, w, h):
        self.w, self.h = w, h
        self.px = [[T] * w for _ in range(h)]

    def set(self, x, y, c):
        if 0 <= x < self.w and 0 <= y < self.h:
            self.px[y][x] = P[c] if isinstance(c, str) else c

    def rect(self, x0, y0, x1, y1, c):
        for y in range(y0, y1 + 1):
            for x in range(x0, x1 + 1):
                self.set(x, y, c)

    def bevel(self, x0, y0, x1, y1, fill="m1", hi="m2", top="m3", sh="m0"):
        """Outlined box, light from top-left: top/left edge light, bottom/right dark."""
        self.rect(x0, y0, x1, y1, "out")
        self.rect(x0 + 1, y0 + 1, x1 - 1, y1 - 1, fill)
        for x in range(x0 + 1, x1):
            self.set(x, y0 + 1, top)
            self.set(x, y1 - 1, sh)
        for y in range(y0 + 1, y1):
            self.set(x0 + 1, y, hi)
            self.set(x1 - 1, y, sh)
        self.set(x0 + 1, y0 + 1, top)
        self.set(x1 - 1, y0 + 1, hi)
        self.set(x0 + 1, y1 - 1, hi)
        # rounded corners: drop the outline corner pixels
        for cx, cy in ((x0, y0), (x1, y0), (x0, y1), (x1, y1)):
            self.set(cx, cy, T)

    def line(self, pts, c):
        """Pixel polyline through integer points (Bresenham, no AA)."""
        for (xa, ya), (xb, yb) in zip(pts, pts[1:]):
            dx, dy = abs(xb - xa), -abs(yb - ya)
            sx = 1 if xa < xb else -1
            sy = 1 if ya < yb else -1
            err = dx + dy
            x, y = xa, ya
            while True:
                self.set(x, y, c)
                if x == xb and y == yb:
                    break
                e2 = 2 * err
                if e2 >= dy:
                    err += dy
                    x += sx
                if e2 <= dx:
                    err += dx
                    y += sy

    def get(self, x, y):
        return self.px[y][x]


def coin(cv, cx, cy):
    """5x5 gold coin centred at (cx, cy), outlined, lit from top-left."""
    shape = [
        ".ooo.",
        "oabco",
        "obcdo",
        "ocddo",
        ".ooo.",
    ]
    cmap = {"o": "out", "a": "a3", "b": "a2", "c": "a1", "d": "a0"}
    for j, row in enumerate(shape):
        for i, ch in enumerate(row):
            if ch != ".":
                cv.set(cx - 2 + i, cy - 2 + j, cmap[ch])


def draw_screen(cv, x0, y0, x1, y1, chart):
    """Screen interior (inclusive bounds) with grid, filled area and chart line."""
    cv.rect(x0, y0, x1, y1, "scr0")
    for x in range(x0 + 1, x1 + 1, 3):         # dotted vertical grid
        for y in range(y0 + 1, y1 + 1, 2):
            cv.set(x, y, "scr1")
    pts = [(x0 + dx, y0 + dy) for dx, dy in chart]
    # area under the line
    tmp = Canvas(cv.w, cv.h)
    tmp.line(pts, "g1")
    for x in range(x0, x1 + 1):
        ys = [y for y in range(y0, y1 + 1) if tmp.get(x, y) != T]
        if ys:
            for y in range(max(ys) + 1, y1 + 1):
                if (x + y) % 2 == 0:
                    cv.set(x, y, "g0")
    cv.line(pts, "g1")
    px, py = pts[-1]
    cv.set(px, py, "g2")
    # glass reflection, top-left corner
    cv.set(x0, y0, "scr1")
    cv.set(x0 + 1, y0, "scr1")
    cv.set(x0, y0 + 1, "scr1")


def draw_object():
    cv = Canvas(24, 32)
    # --- pedestal base (y 26..31) ---
    cv.bevel(3, 26, 20, 31)
    cv.rect(2, 30, 21, 31, "out")           # foot plate
    cv.rect(3, 30, 20, 30, "m0")
    cv.set(3, 30, "m1")
    cv.set(2, 30, "out")
    # --- pedestal column with coin plate (y 19..27) ---
    cv.bevel(6, 18, 17, 28)
    cv.rect(8, 21, 15, 26, "m0")            # recessed front plate
    cv.rect(8, 21, 15, 21, "out")
    cv.set(8, 22, "out")
    coin(cv, 12, 24)
    # --- slanted console / keypad shelf (y 16..19) ---
    cv.rect(1, 16, 22, 19, "out")
    cv.rect(2, 17, 21, 18, "m1")
    cv.rect(2, 17, 21, 17, "m3")
    cv.rect(2, 18, 21, 18, "m0")
    cv.set(2, 18, "m2")
    cv.set(1, 16, T)
    cv.set(22, 16, T)
    for i, x in enumerate(range(4, 12, 2)):  # keys
        cv.set(x, 17, "m2" if i % 2 else "m1")
    cv.set(15, 17, "a2")                     # card/coin slot
    cv.set(16, 17, "a1")
    cv.set(17, 17, "a0")
    cv.set(19, 17, "led")                    # status LED
    # --- monitor housing (y 0..16) ---
    cv.bevel(2, 0, 21, 16)
    cv.rect(4, 2, 19, 14, "out")             # screen bezel
    draw_screen(cv, 5, 3, 18, 13, [(0, 9), (3, 7), (5, 8), (8, 4), (10, 5), (13, 1)])
    # amber up-arrow price tick in the top-left of the screen
    cv.set(7, 4, "a2")
    cv.set(6, 5, "a1")
    cv.set(7, 5, "a2")
    cv.set(8, 5, "a1")
    cv.set(7, 6, "a1")
    cv.set(7, 7, "a0")
    # vents on the housing bottom strip
    for x in (6, 8, 10):
        cv.set(x, 15, "m0")
    cv.set(17, 15, "led")
    return cv


def draw_icon():
    cv = Canvas(16, 16)
    cv.bevel(0, 1, 15, 12)
    cv.rect(2, 3, 13, 10, "out")
    draw_screen(cv, 3, 4, 12, 9, [(0, 5), (3, 3), (5, 4), (9, 0)])
    cv.set(4, 5, "a2")
    cv.set(3, 6, "a1")
    cv.set(4, 6, "a2")
    cv.set(5, 6, "a1")
    cv.set(4, 7, "a0")
    cv.rect(5, 12, 10, 15, "out")            # stand
    cv.rect(6, 12, 9, 14, "m1")
    cv.set(6, 12, "m2")
    cv.set(9, 13, "m0")
    cv.set(9, 14, "m0")
    coin(cv, 12, 13)
    return cv


def write_png(path, cv, scale=1, bg=None):
    w, h = cv.w * scale, cv.h * scale
    raw = bytearray()
    for y in range(h):
        raw.append(0)
        for x in range(w):
            c = cv.px[y // scale][x // scale]
            if c[3] == 0 and bg is not None:
                c = bg(x // scale, y // scale)
            raw.extend(c)

    def chunk(tag, data):
        return (struct.pack(">I", len(data)) + tag + data
                + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF))

    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(bytes(raw), 9))
    png += chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(png)


def preview(obj, icon):
    """Object and icon side by side on a checkerboard, both drawn at 1px."""
    sheet = Canvas(obj.w + 4 + icon.w + 4, obj.h + 4)
    for y in range(obj.h):
        for x in range(obj.w):
            sheet.px[y + 2][x + 2] = obj.px[y][x]
    for y in range(icon.h):
        for x in range(icon.w):
            sheet.px[y + 2 + obj.h - icon.h][x + obj.w + 4] = icon.px[y][x]

    def checker(x, y):
        return (58, 64, 82, 255) if (x // 2 + y // 2) % 2 else (46, 51, 66, 255)
    return sheet, checker


def main():
    obj, icon = draw_object(), draw_icon()
    write_png(os.path.join(OBJ_DIR, "sb2_market.png"), obj)
    write_png(os.path.join(OBJ_DIR, "sb2_market_icon.png"), icon)
    sheet, bg = preview(obj, icon)
    write_png(os.path.join(OUT_DIR, "sb2_market_preview.png"), sheet, scale=6, bg=bg)
    print("ok")


if __name__ == "__main__":
    main()
