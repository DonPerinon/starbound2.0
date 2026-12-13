#!/usr/bin/env python3
"""Pixel-art mockup generator for Starbound 2.0 in-game screens.

Draws every screen at Starbound's native interface resolution (640x360 at
interface scale 3 on 1080p) and upscales 3x with nearest neighbour, so the
result looks like a real screenshot: 1 interface pixel = 3 screen pixels,
no font antialiasing, 8x8 tiles.

Run:  python3 prototypes/visual-mockup/render_mockup.py
Out:  prototypes/visual-mockup/*.png (1920x1080) and *_native.png (640x360)
Font: Pixelify Sans (OFL), closest free match to the vanilla Starbound font.
"""
import os, random
from PIL import Image, ImageDraw, ImageFont, ImageChops

HERE = os.path.dirname(os.path.abspath(__file__))
W, H = 640, 360
F = ImageFont.truetype(os.path.join(HERE, "PixelifySans.ttf"), 10)
FB = ImageFont.truetype(os.path.join(HERE, "PixelifySans.ttf"), 10)
try:
    FB.set_variation_by_axes([700])
except Exception:
    pass

# Starbound-ish palette
BODY, BODY2 = (36, 36, 48), (47, 47, 62)
BD, BL = (11, 11, 16), (99, 99, 122)
WELL, WELLB = (18, 18, 26), (58, 58, 76)
TXT, DIM, MUTE = (255, 255, 255), (154, 154, 176), (96, 96, 118)
ORANGE, GOLD = (255, 166, 77), (255, 208, 74)
GREEN, RED, TEAL = (113, 224, 122), (255, 106, 94), (95, 217, 198)
APEX, FLORAN, HUMAN, PIRATE = (198, 120, 221), (123, 216, 106), (86, 168, 255), (226, 72, 77)

ICON_PAL = {
    "ore":   {"a": (120, 128, 150), "b": (70, 76, 95), "c": (170, 178, 200)},
    "food":  {"a": (228, 120, 40), "b": (140, 70, 20), "c": (255, 200, 120)},
    "fuel":  {"a": (240, 100, 200), "b": (130, 40, 110), "c": (255, 190, 240)},
    "bar":   {"a": (205, 212, 235), "b": (110, 120, 150), "c": (240, 244, 255)},
    "core":  {"a": (255, 210, 70), "b": (170, 110, 10), "c": (255, 245, 180)},
    "water": {"a": (90, 170, 255), "b": (30, 80, 160), "c": (190, 225, 255)},
    "med":   {"a": (235, 235, 240), "b": (200, 50, 60), "c": (150, 150, 160)},
    "gun":   {"a": (150, 158, 180), "b": (60, 64, 80), "c": (220, 226, 240)},
    "flak":  {"a": (200, 130, 60), "b": (90, 50, 20), "c": (255, 200, 120)},
    "shield":{"a": (120, 200, 255), "b": (30, 90, 160), "c": (220, 240, 255)},
    "clamp": {"a": (200, 150, 90), "b": (90, 60, 30), "c": (240, 210, 160)},
    "ecm":   {"a": (160, 120, 230), "b": (70, 40, 130), "c": (220, 200, 255)},
}
ICONS = {
    "ore":   ["....aa....", "...abba...", "..abbcba..", ".abbbccba.", ".abbbbbba.", "aabbbbbbaa", "abbbbbbbba", ".aabbbbaa.", "..aaaaaa..", ".........."],
    "food":  ["..cccccc..", ".caaaaaac.", ".caaaaaac.", ".cbbbbbbc.", ".caaaaaac.", ".caccccac.", ".caaaaaac.", ".cbbbbbbc.", ".caaaaaac.", "..cccccc.."],
    "fuel":  ["....c.....", "...cac....", "..caaac...", ".caaaaac..", ".caabaac..", ".caabaac..", "..cabac...", "..cabac...", "...cbc....", "....b....."],
    "bar":   ["..........", "..........", ".cccccccc.", ".caaaaaab.", ".caaaaaab.", ".cbbbbbbb.", "..........", ".cccccccc.", ".caaaaaab.", ".cbbbbbbb."],
    "core":  ["....c.....", "...cac....", "..caaac...", ".caaaaac..", "caaabaaac.", ".caaaaac..", "..caaac...", "...cac....", "....b.....", ".........."],
    "water": ["...cccc...", "...caac...", "...caac...", "..caaaac..", ".caaaaaac.", ".caacaaac.", ".caaaaaac.", ".cbaaaabc.", "..cbbbbc..", "...cccc..."],
    "med":   [".aaaaaaaa.", "aaaacaaaaa", "aaaabaaaaa", "aaabbbaaaa", "aabbbbbaaa", "aaabbbaaaa", "aaaabaaaaa", "aaaacaaaaa", ".aaaaaaaa.", ".........."],
    "gun":   ["..........", "..........", "bbbbbbbbbb", "baaaaaaaac", "bccccccccc", "..bbbbb...", "..baaab...", "..bbbbb...", "..........", ".........."],
    "flak":  ["..........", "...b..b...", "..ba..ab..", "..ba..ab..", "bbbbbbbbbb", "baaaaaaaab", "bcccccccab", "bbbbbbbbbb", "..bbbbbb..", ".........."],
    "shield":["...cccc...", "..caaaac..", ".caaaaaac.", ".caacbaac.", ".caacbaac.", ".caaaaaac.", "..baaaab..", "..bbaabb..", "...bbbb...", "....bb...."],
    "clamp": ["b........b", "ba......ab", "baa....aab", ".baaccaab.", "..baccab..", "...bccb...", "...bccb...", "..bccccb..", "..bcccca..", "..bbbbbb.."],
    "ecm":   ["....c.....", "...cac....", "..c.a.c...", ".c..a..c..", "....a.....", "...bab....", "..baaab...", "..baaab...", "..bbbbb...", ".........."],
}


def rect(d, x, y, w, h, fill=None, outline=None):
    d.rectangle([x, y, x + w - 1, y + h - 1], fill=fill, outline=outline)


def txt(d, x, y, s, c=TXT, f=F):
    try:
        d.text((x, y), s, font=f, fill=c, features=["-liga"])
    except KeyError:  # Pillow without libraqm
        d.text((x, y), s, font=f, fill=c)


def tw(s, f=F):
    try:
        return int(f.getlength(s, features=["-liga"]))
    except KeyError:  # Pillow without libraqm
        return int(f.getlength(s))


def txt_r(d, x_right, y, s, c=TXT, f=F):
    txt(d, x_right - tw(s, f), y, s, c, f)


def icon(d, x, y, name, scale=1):
    rows, pal = ICONS[name], ICON_PAL[name]
    for j, row in enumerate(rows):
        for i, ch in enumerate(row):
            if ch != ".":
                rect(d, x + i * scale, y + j * scale, scale, scale, fill=pal[ch])


def window(d, x, y, w, h, title, sub=None, ic=ORANGE):
    rect(d, x, y, w, h, fill=BODY, outline=BD)
    rect(d, x + 1, y + 1, w - 2, h - 2, outline=BL)
    rect(d, x + 2, y + 2, w - 4, 13, fill=BODY2)
    d.line([x + 2, y + 15, x + w - 3, y + 15], fill=BD)
    rect(d, x + 5, y + 5, 7, 7, fill=ic, outline=BD)
    txt(d, x + 15, y + 2, title, TXT, FB)
    if sub:
        txt(d, x + 15 + tw(title, FB) + 5, y + 2, sub, DIM)
    rect(d, x + w - 13, y + 4, 9, 9, fill=(178, 58, 58), outline=BD)
    txt(d, x + w - 11, y + 2, "x", TXT)


def button(d, x, y, w, cap, active=False, h=12, warn=False):
    fill, top = (75, 75, 96), (110, 110, 136)
    if active:
        fill, top = (122, 74, 28), (196, 122, 44)
    if warn:
        fill, top = (120, 40, 40), (190, 80, 80)
    rect(d, x, y, w, h, fill=fill, outline=BD)
    d.line([x + 1, y + 1, x + w - 2, y + 1], fill=top)
    txt(d, x + (w - tw(cap)) // 2, y, cap, TXT)


def tab(d, x, y, w, cap, active=False):
    fill = BODY if active else (28, 28, 38)
    rect(d, x, y, w, 13, fill=fill, outline=BD)
    if active:
        d.line([x + 1, y + 12, x + w - 2, y + 12], fill=BODY)
        d.line([x + 1, y + 1, x + w - 2, y + 1], fill=ORANGE)
    txt(d, x + (w - tw(cap)) // 2, y + 1, cap, TXT if active else DIM)


def well(d, x, y, w, h):
    rect(d, x, y, w, h, fill=WELL, outline=WELLB)


def slot(d, x, y, name=None, size=18):
    rect(d, x, y, size, size, fill=(21, 21, 29), outline=(69, 69, 90))
    if name:
        icon(d, x + 4, y + 4, name)


def bar(d, x, y, w, h, frac, col):
    rect(d, x, y, w, h, fill=(14, 14, 22), outline=BD)
    if frac > 0:
        rect(d, x + 1, y + 1, max(1, int((w - 2) * frac)), h - 2, fill=col)


def cursor(d, x, y):
    pts = ["x.......", "xx......", "xox.....", "xoox....", "xooox...", "xoooox..", "xooooox.", "xoooxxxx", "xoxox...", "xx.xox..", "x...xox.", ".....xx."]
    for j, row in enumerate(pts):
        for i, ch in enumerate(row):
            if ch == "x":
                rect(d, x + i, y + j, 1, 1, fill=BD)
            elif ch == "o":
                rect(d, x + i, y + j, 1, 1, fill=TXT)


def dither_circle(d, cx, cy, r, col):
    for yy in range(cy - r, cy + r + 1):
        for xx in range(cx - r, cx + r + 1):
            if (xx - cx) ** 2 + (yy - cy) ** 2 <= r * r and (xx + yy) % 2 == 0:
                rect(d, xx, yy, 1, 1, fill=col)


def dashed(d, x1, y1, x2, y2, col, on=3, off=3):
    dx, dy = x2 - x1, y2 - y1
    n = max(abs(dx), abs(dy))
    for i in range(n + 1):
        if (i % (on + off)) < on:
            rect(d, x1 + dx * i // n, y1 + dy * i // n, 1, 1, fill=col)


# ---------------------------------------------------------------- world --
def _noise(x, y, seed=0):
    v = (x * 374761393 + y * 668265263 + seed * 1442695041) & 0xffffffff
    v = (v ^ (v >> 13)) * 1274126177 & 0xffffffff
    return (v >> 8) & 0xff


def _shade(c, k):
    return tuple(max(0, min(255, int(ch * k))) for ch in c)


def tile(d, x, y, base, seam, hi, seed=0, size=8):
    """Textured 8x8 plating tile: 2px noise blocks, dark seam right/bottom, highlight top/left."""
    for j in range(0, size, 2):
        for i in range(0, size, 2):
            n = _noise(x + i, y + j, seed) % 3
            rect(d, x + i, y + j, 2, 2, fill=_shade(base, 0.92 + 0.06 * n))
    d.line([x, y + size - 1, x + size - 1, y + size - 1], fill=seam)
    d.line([x + size - 1, y, x + size - 1, y + size - 1], fill=seam)
    d.line([x, y, x + size - 2, y], fill=hi)
    d.line([x, y, x, y + size - 2], fill=hi)


def asteroid(d, cx, cy, r, rnd):
    for yy in range(cy - r, cy + r + 1):
        for xx in range(cx - r, cx + r + 1):
            dd = ((xx - cx) ** 2 + (yy - cy) ** 2) ** 0.5
            wob = r - 1 + (_noise(xx // 3, yy // 3, 9) % 3)
            if dd <= wob:
                k = 1.0 if dd < wob - 2 else 0.55
                col = (120, 92, 60) if (_noise(xx, yy, 4) % 5) else (150, 118, 80)
                rect(d, xx, yy, 1, 1, fill=_shade(col, k))


def planet(d, cx, cy, r, seed=1):
    for yy in range(cy - r, cy + r + 1):
        for xx in range(cx - r, cx + r + 1):
            dd = (xx - cx) ** 2 + (yy - cy) ** 2
            if dd > r * r:
                continue
            land = (_noise(xx // 4 + seed, yy // 3, 2) + _noise(xx // 9, yy // 7, 3)) > 300
            col = (88, 150, 70) if land else (60, 120, 200)
            if land and _noise(xx // 2, yy // 2, 5) % 4 == 0:
                col = (120, 180, 90)
            lt = ((xx - (cx - r // 2)) ** 2 + (yy - (cy - r // 2)) ** 2) ** 0.5
            k = 1.1 if lt < r * 0.7 else 0.8 if lt < r * 1.2 else 0.45
            if dd > (r - 2) ** 2:
                k *= 0.7
            rect(d, xx, yy, 1, 1, fill=_shade(col, k))


def humanoid(d, x, y, skin, hair, shirt, pants, facing=1):
    """~34 px tall character, Starbound proportions (1 interface px = 1 world px)."""
    rect(d, x + 2, y, 12, 12, fill=skin)                      # head
    rect(d, x + 2, y, 12, 4, fill=hair)                       # hair
    rect(d, x + 1, y + 1, 1, 6, fill=hair)
    rect(d, x + 14, y + 1, 1, 4, fill=hair)
    ex = x + 9 if facing > 0 else x + 4
    rect(d, ex, y + 5, 2, 3, fill=(20, 20, 30)); rect(d, ex, y + 5, 1, 1, fill=(255, 255, 255))
    rect(d, x + 3, y + 12, 10, 12, fill=shirt)               # torso
    rect(d, x + 3, y + 12, 10, 2, fill=_shade(shirt, 0.7))
    rect(d, x + 1, y + 13, 2, 9, fill=shirt); rect(d, x + 1, y + 22, 2, 3, fill=skin)   # arms
    rect(d, x + 13, y + 13, 2, 9, fill=shirt); rect(d, x + 13, y + 22, 2, 3, fill=skin)
    rect(d, x + 3, y + 24, 4, 8, fill=pants); rect(d, x + 9, y + 24, 4, 8, fill=pants)  # legs
    rect(d, x + 2, y + 32, 5, 2, fill=(30, 30, 40)); rect(d, x + 9, y + 32, 5, 2, fill=(30, 30, 40))
    rect(d, x + 2, y + 10, 12, 1, fill=_shade(skin, 0.8))


def apply_lighting(img, lamps, top=140, ambient=0.28):
    L = Image.new("L", (W, H), int(255 * ambient))
    dl = ImageDraw.Draw(L)
    dl.rectangle([0, 0, W - 1, top - 1], fill=255)
    for lx, ly, r, power in lamps:
        for k in range(r, 0, -4):
            t = 1 - k / r
            v = int(255 * (ambient + (power - ambient) * (t ** 1.4)))
            dl.ellipse([lx - k, ly - int(k * 0.75), lx + k, ly + int(k * 0.75)], fill=v)
    L = L.point(lambda v: min(255, (v // 20) * 20 + 8))
    warm = Image.merge("RGB", (L, L.point(lambda v: int(v * 0.93)), L.point(lambda v: int(v * 0.82))))
    lit = ImageChops.multiply(img, warm)
    lit.paste(img.crop((0, 0, W, top)), (0, 0))
    return lit


def space(d, rnd, with_planet=True, full=False):
    rect(d, 0, 0, W, H, fill=(6, 7, 14))
    for _ in range(260):
        x, y = rnd.randrange(W), rnd.randrange(H if full else 150)
        c = rnd.choice([(255, 255, 255), (255, 255, 255), (190, 200, 230), (255, 220, 200), (140, 160, 220)])
        rect(d, x, y, 1, 1, fill=c)
        if rnd.random() < 0.08:
            rect(d, x - 1, y, 3, 1, fill=_shade(c, 0.5)); rect(d, x, y - 1, 1, 3, fill=_shade(c, 0.5))
    # nebula dither band
    for yy in range(0, H if full else 150):
        for xx in range(W):
            if (xx + yy) % 3 == 0 and 40 < (yy - xx * 0.15) % 200 < 90 and _noise(xx // 6, yy // 6, 11) % 4 == 0:
                rect(d, xx, yy, 1, 1, fill=(50, 30, 70))
    if with_planet:
        planet(d, 548, 62, 54)
    for (ax, ay, ar) in ((70, 40, 6), (180, 90, 4), (330, 30, 8), (420, 110, 5), (120, 120, 3), (610, 150, 7)):
        if full or ay + ar < 140:
            asteroid(d, ax, ay, ar, rnd)


def world(space_only=False):
    img = Image.new("RGB", (W, H), (6, 7, 14))
    d = ImageDraw.Draw(img)
    d.fontmode = "1"
    rnd = random.Random(7)
    space(d, rnd, full=space_only)
    if space_only:
        return img
    HULL, HSEAM, HHI = (46, 54, 78), (24, 28, 42), (72, 82, 112)
    WALL, WSEAM, WHI = (58, 64, 84), (36, 40, 54), (84, 92, 116)
    FLOOR, FSEAM, FHI = (104, 112, 136), (60, 66, 84), (150, 158, 184)
    # outer hull (top) and under-floor hull
    for tx in range(0, W, 8):
        for ty in (136, 144):
            tile(d, tx, ty, HULL, HSEAM, HHI, 1)
        for ty in range(312, H, 8):
            tile(d, tx, ty, HULL, HSEAM, HHI, 2)
    rect(d, 0, 328, W, 3, fill=(200, 120, 40))                     # hull stripe
    for tx in range(0, W, 32):
        rect(d, tx + 12, 320, 8, 24, fill=(30, 34, 50))
    # interior wall
    for ty in range(152, 304, 8):
        for tx in range(0, W, 8):
            tile(d, tx, ty, WALL, WSEAM, WHI, 3)
    for px_ in range(0, W, 48):                                     # panel joints
        rect(d, px_, 152, 2, 152, fill=(40, 44, 60))
    # ceiling pipe
    rect(d, 0, 158, W, 5, fill=(90, 98, 120), outline=(40, 44, 60))
    for jx in range(20, W, 70):
        rect(d, jx, 156, 6, 9, fill=(120, 128, 150), outline=(40, 44, 60))
    # windows
    for wx in (36, 480):
        rect(d, wx, 176, 112, 80, fill=(8, 10, 22), outline=(120, 128, 150))
        rect(d, wx + 1, 177, 110, 78, outline=(60, 66, 86))
        r2 = random.Random(wx)
        for _ in range(30):
            rect(d, wx + 3 + r2.randrange(106), 179 + r2.randrange(74), 1, 1, fill=(220, 225, 240))
        if wx > 300:
            planet(d, wx + 96, 190, 30, seed=5)
            rect(d, wx, 176, 112, 80, outline=(120, 128, 150))
        rect(d, wx + 55, 176, 2, 80, fill=(120, 128, 150))
        rect(d, wx, 215, 112, 2, fill=(120, 128, 150))
    # floor and platform lip
    for ty in (304,):
        for tx in range(0, W, 8):
            tile(d, tx, ty, FLOOR, FSEAM, FHI, 4)
    rect(d, 0, 302, W, 2, fill=FHI)
    rect(d, 0, 300, W, 2, fill=(70, 76, 96))
    # door at right
    rect(d, 596, 236, 28, 66, fill=(70, 78, 100), outline=(30, 34, 50))
    rect(d, 598, 238, 24, 62, outline=(100, 108, 132))
    rect(d, 608, 240, 4, 58, fill=(40, 44, 60))
    rect(d, 600, 266, 20, 3, fill=(255, 200, 90))
    # vending machine
    rect(d, 404, 262, 20, 40, fill=(60, 70, 110), outline=(24, 28, 42))
    rect(d, 407, 266, 14, 18, fill=(10, 14, 30)); rect(d, 408, 267, 12, 16, outline=(90, 160, 255))
    for i in range(3):
        rect(d, 409 + i * 4, 270, 2, 3, fill=(255, 120, 80)); rect(d, 409 + i * 4, 276, 2, 3, fill=(255, 210, 60))
    rect(d, 407, 288, 14, 10, fill=(30, 34, 50)); rect(d, 409, 291, 10, 2, fill=(90, 160, 255))
    # crates
    for (cx, cy) in ((80, 286), (96, 286), (88, 270)):
        rect(d, cx, cy, 16, 16, fill=(130, 100, 56), outline=(60, 42, 20))
        d.line([cx + 1, cy + 8, cx + 14, cy + 8], fill=(60, 42, 20)); d.line([cx + 8, cy + 1, cx + 8, cy + 14], fill=(60, 42, 20))
        rect(d, cx + 2, cy + 2, 4, 1, fill=(180, 150, 90))
    # potted plant (FU greenhouse vibe)
    rect(d, 140, 290, 12, 12, fill=(160, 90, 50), outline=(70, 40, 20))
    for (lx, ly) in ((141, 282), (146, 276), (150, 283), (144, 270), (138, 278)):
        rect(d, lx, ly, 5, 5, fill=(70, 160, 70)); rect(d, lx + 1, ly + 1, 2, 2, fill=(120, 220, 100))
    rect(d, 145, 282, 2, 9, fill=(50, 110, 40))
    # sb2_market terminal object (2x4 tiles)
    tx_, ty_ = 236, 270
    rect(d, tx_, ty_, 16, 32, fill=(66, 72, 92), outline=(28, 32, 46))
    rect(d, tx_ + 2, ty_ + 2, 12, 11, fill=(14, 40, 40)); rect(d, tx_ + 3, ty_ + 3, 10, 9, fill=(40, 170, 150))
    for i in range(3):
        rect(d, tx_ + 4, ty_ + 4 + i * 3, 4 + i * 2, 1, fill=(14, 40, 40))
    rect(d, tx_ + 3, ty_ + 16, 10, 4, fill=(40, 44, 60)); rect(d, tx_ + 5, ty_ + 17, 2, 2, fill=(255, 200, 90))
    rect(d, tx_ + 2, ty_ + 22, 12, 8, fill=(50, 54, 72))
    # ceiling lamps
    for lx in (200, 430):
        rect(d, lx - 6, 163, 12, 4, fill=(80, 88, 110), outline=(30, 34, 50))
        rect(d, lx - 4, 167, 8, 2, fill=(255, 240, 200))
    # characters
    humanoid(d, 262, 268, (240, 200, 160), (90, 60, 30), (58, 111, 216), (40, 44, 60))
    humanoid(d, 334, 268, (210, 180, 220), (110, 60, 120), (140, 70, 160), (50, 30, 60), facing=-1)
    img = apply_lighting(img, [(200, 170, 150, 1.05), (430, 170, 150, 1.05), (244, 280, 40, 0.9), (414, 276, 36, 0.8), (610, 268, 30, 0.8)])
    return img


def hud(d, chat=None, pixels=None):
    rect(d, 3, 3, 72, 22, fill=(14, 14, 22), outline=BD)
    bar(d, 6, 6, 66, 7, 0.82, (226, 72, 77))
    bar(d, 6, 15, 66, 7, 0.6, (203, 221, 70))
    # action bar
    x0 = (W - 6 * 22) // 2
    for i in range(6):
        x = x0 + i * 22
        rect(d, x, 338, 20, 20, fill=(18, 18, 26), outline=(69, 69, 90))
        txt(d, x + 1, 326, str(i + 1), DIM)
    rect(d, x0 + 1, 339, 18, 18, outline=GOLD)
    icon(d, x0 + 5, 343, "gun")
    icon(d, x0 + 22 + 5, 343, "med")
    icon(d, x0 + 44 + 5, 343, "ore")
    if chat:
        rect(d, 3, 296, 200, 40, fill=(10, 10, 16))
        y = 298
        for line in chat:
            txt(d, 6, y, "[SB2]", TEAL)
            txt(d, 34, y, line, (200, 206, 224))
            y += 12


def delta_tag(d, x, y, s):
    col = GREEN if s.startswith("-") else RED if s.startswith("+") and s != "+0%" else DIM
    rect(d, x, y, tw(s) + 4, 10, fill=(24, 24, 34), outline=(50, 50, 66))
    txt(d, x + 2, y - 1, s, col)


def finish(img, name):
    img.save(os.path.join(HERE, name + "_native.png"))
    img.resize((W * 3, H * 3), Image.NEAREST).save(os.path.join(HERE, name + ".png"))


# ---------------------------------------------------------------- scenes --
def scene_merchant():
    img = world()
    d = ImageDraw.Draw(img); d.fontmode = "1"
    hud(d, chat=["Apex refinery 02: den 157, blokada Fenrir hubu 2. den", "Konvoj Floran -> Terramart 01 dorazi zajtra (ore, food)"])
    x, y, w, h = 150, 48, 310, 206
    window(d, x, y, w, h, "Apex refinery 02", "Quartermaster Vrax", ic=APEX)
    tab(d, x + 6, y + 18, 44, "KUPIT", True)
    tab(d, x + 50, y + 18, 44, "PREDAT")
    well(d, x + 6, y + 30, 176, 150)
    items = [("Core Fragment", "core", "312", "+30%"), ("Canned Food", "food", "58", "+34%"), ("Titanium Ore", "ore", "71", "-15%"),
             ("Liquid Water", "water", "4", "+0%"), ("Erchius Fuel", "fuel", "22", "+6%"), ("Titanium Bar", "bar", "140", "-9%")]
    ry = y + 33
    for i, (nm, ic, pr, dl) in enumerate(items):
        sel = i == 1
        if sel:
            rect(d, x + 8, ry - 1, 172, 23, fill=(70, 50, 30), outline=ORANGE)
        slot(d, x + 10, ry + 1, ic)
        txt(d, x + 32, ry + 5, nm, TXT)
        txt_r(d, x + 140, ry + 5, pr, GOLD)
        delta_tag(d, x + 146, ry + 6, dl)
        ry += 24
    # right column
    rx = x + 190
    well(d, rx, y + 30, 112, 44)
    rect(d, rx + 41, y + 37, 30, 30, fill=(21, 21, 29), outline=(69, 69, 90))
    icon(d, rx + 46, y + 42, "food", 2)
    txt(d, rx, y + 78, "Canned Food", TXT, FB)
    txt(d, rx, y + 90, "Potraviny  FU: food", DIM)
    button(d, rx, y + 106, 34, "- 1 +")
    button(d, rx + 38, y + 106, 70, "KUPIT  58", active=True)
    txt(d, rx, y + 124, "Cena sa prepocita po", DIM)
    txt(d, rx, y + 134, "kazdom obchode.", DIM)
    txt(d, rx, y + 144, "Rozpis: terminal", DIM)
    txt(d, rx, y + 154, "SB2 Market.", DIM)
    txt(d, x + 6, y + 186, "Pixely:", DIM); txt(d, x + 40, y + 186, "12 480", GOLD)
    # tooltip
    tx, ty = 466, 96
    rect(d, tx, ty, 170, 82, fill=(12, 12, 20), outline=BL)
    txt(d, tx + 4, ty + 2, "Canned Food", TXT, FB)
    txt(d, tx + 4, ty + 12, "Potraviny  base 42 px", DIM)
    d.line([tx + 4, ty + 24, tx + 155, ty + 24], fill=(50, 50, 66))
    txt(d, tx + 4, ty + 26, "SB2  preco 58 px", TEAL)
    txt(d, tx + 4, ty + 37, "+30%", RED); txt(d, tx + 34, ty + 37, "Blokada Apex (Fenrir hub)", TXT)
    txt(d, tx + 4, ty + 47, "+6%", RED); txt(d, tx + 34, ty + 47, "Ponuka / dopyt", TXT)
    txt(d, tx + 4, ty + 57, "-2%", GREEN); txt(d, tx + 34, ty + 57, "Konvoje (Floran, vcera)", TXT)
    txt(d, tx + 4, ty + 69, "+2% sum, tlak hraca 0%", MUTE)
    cursor(d, 300, 86)
    finish(img, "01_merchant")


def scene_terminal():
    img = world()
    d = ImageDraw.Draw(img); d.fontmode = "1"
    hud(d)
    x, y = 76, 30                                  # pane 488x300, 1:1 with sb2_market_pane.config
    window(d, x, y, 488, 300, "SB2 Market", "rozpis dynamickych cien", ic=TEAL)
    txt(d, x + 10, y + 24, "apex_refinery_02  |  den 157  |  posledny prepocet den 157  |  6 riadkov", DIM)
    caps = ["vsetko", "ore", "food", "fuel", "metal", "medicine", "advanced"]
    for i, c in enumerate(caps):
        button(d, x + 10 + i * 62, y + 38, 60, c, active=(c == "food"))
    button(d, x + 10, y + 60, 120, "Len zmenene: ANO")
    button(d, x + 134, y + 60, 60, "Obnovit")
    button(d, x + 382, y + 60, 96, "Seed demo", warn=True)
    cols = [("item", 3), ("base", 120), ("M_loc", 160), ("A_reg", 200), ("M_glob", 244), ("tlak", 288), ("final", 326), ("d.vcera", 372)]
    for c, cx in cols:
        txt(d, x + 8 + cx, y + 80, c, DIM)
    well(d, x + 8, y + 94, 472, 136)
    rows = [("cannedfood", "42", "1.06", "+0.30", "1.00", "+0%", "58", "+34%"),
            ("corefragment", "240", "0.98", "+0.30", "1.00", "+2%", "312", "+30%"),
            ("titaniumore", "84", "0.85", "+0.00", "1.00", "-0%", "71", "-15%"),
            ("erchiusfuel", "21", "1.04", "+0.00", "1.00", "+1%", "22", "+6%"),
            ("titaniumbar", "154", "0.91", "+0.00", "1.00", "-0%", "140", "-9%"),
            ("medkit", "96", "1.00", "+0.00", "1.00", "+0%", "96", "+0%")]
    ry = y + 96
    for i, r in enumerate(rows):
        rect(d, x + 10, ry, 456, 13, fill=(70, 50, 30) if i == 0 else (24, 24, 34) if i % 2 else (18, 18, 26))
        if i == 0:
            rect(d, x + 10, ry, 456, 13, outline=ORANGE)
        for (c, cx), v in zip(cols, r):
            col = TXT if c == "item" else (RED if v.startswith("+") and v not in ("+0%", "+0.00") else GREEN if v.startswith("-") and v != "-0%" else TXT)
            if c in ("item",):
                txt(d, x + 10 + cx, ry + 1, v, col)
            else:
                txt_r(d, x + 10 + cx + 28, ry + 1, v, col)
        ry += 14
    txt(d, x + 10, y + 236, "cannedfood:", TEAL)
    txt(d, x + 70, y + 236, "+30% Blokada", RED); txt(d, x + 140, y + 236, "|", MUTE)
    txt(d, x + 148, y + 236, "+6% Ponuka / dopyt", RED); txt(d, x + 244, y + 236, "|", MUTE)
    txt(d, x + 252, y + 236, "-2% Konvoje", GREEN)
    txt(d, x + 10, y + 284, "final = base x M_loc x (1 + A_reg) x M_glob x (1 + tlak)   clamp [0.1x .. 10x]", DIM)
    cursor(d, x + 200, y + 104)
    finish(img, "02_market_terminal")


def scene_faction():
    img = world()
    d = ImageDraw.Draw(img); d.fontmode = "1"
    hud(d)
    x, y = 76, 30
    window(d, x, y, 488, 300, "SB2 Market", "apex_refinery_02   den 157", ic=TEAL)
    for i, (c, a) in enumerate([("TRH", False), ("FRAKCIA", True), ("KONVOJE", False), ("DEBUG", False)]):
        tab(d, x + 8 + i * 58, y + 20, 56, c, a)
    well(d, x + 8, y + 32, 472, 258)
    lx = x + 16
    txt(d, lx, y + 38, "VPLYV NA TEJTO STANICI", DIM, FB)
    for i, (nm, col, v, star) in enumerate([("Apex", APEX, 0.72, True), ("Human", HUMAN, 0.18, False), ("Floran", FLORAN, 0.10, False)]):
        yy = y + 52 + i * 14
        txt(d, lx, yy, nm, col)
        bar(d, lx + 44, yy + 2, 150, 8, v, col)
        txt(d, lx + 200, yy, f"{v:.2f}" + ("  sfera" if star else ""), GOLD if star else TXT)
    txt(d, lx, y + 96, "sfera = vplyv >= 0.5.  Za 7 dni: Apex +0.04 (konvoje), Floran -0.03 (blokada)", MUTE)
    txt(d, lx, y + 114, "VLASTNIK:", DIM, FB); txt(d, lx + 52, y + 114, "APEX", APEX, FB)
    kv = [("stav", "agresia 3/5   hunger 0.71", TXT), ("vo vojne s", "Floran (2. den)", FLORAN),
          ("motivacia", "pravidlo R2: vo vojne -> drzi blokadu", TXT), ("planovana akcia", "CONTINUE_WAR -> fenrir_hub (do dna 171)", ORANGE),
          ("dalsie pravidlo", "R1 PEACE, ked war_days >= 20 (den 176)", DIM)]
    for i, (k, v, col) in enumerate(kv):
        yy = y + 128 + i * 12
        txt(d, lx, yy, k, DIM); txt(d, lx + 86, yy, v, col)
    txt(d, lx, y + 196, "DOPAD NA TRH", DIM, FB)
    txt(d, lx, y + 208, "+30% blokada", RED); txt(d, lx + 70, y + 208, "na food / medicine vo Fenrir systeme (12 dni)", TXT)
    # right box
    rx = x + 290
    txt(d, rx, y + 38, "PRECO R2 (vstupy)", DIM, FB)
    well(d, rx, y + 50, 182, 118)
    lines = [("hunger = 1 - avail(food)", TXT), ("avail = clamp(sd / 2) = 0.29", TXT), ("hunger 0.71 > prah 0.60", RED),
             ("at_war_with = floran", TXT), ("war_days 2 < max 20", TXT), ("", TXT), ("Co by zmenilo rozhodnutie:", DIM),
             ("- food sd >= 0.8 na 3 staniciach", TXT), ("- alebo den 176 (R1 PEACE)", TXT)]
    for i, (s, col) in enumerate(lines):
        txt(d, rx + 4, y + 53 + i * 11, s, col)
    button(d, rx, y + 176, 88, "Historia")
    button(d, rx + 92, y + 176, 90, "Vsetky frakcie")
    cursor(d, rx + 60, y + 150)
    finish(img, "03_faction_panel")


def scene_map():
    img = world(space_only=True)
    d = ImageDraw.Draw(img); d.fontmode = "1"
    hud(d)
    x, y, w, h = 70, 28, 500, 304
    window(d, x, y, w, h, "SB2 Sektor", "Alfa kvadrant   den 157   4 beacony, 2 stanice z pamate", ic=GOLD)
    mx, my, mw, mh = x + 8, y + 20, 330, 276
    well(d, mx, my, mw, mh)
    rnd = random.Random(3)
    for _ in range(60):
        rect(d, mx + 2 + rnd.randrange(mw - 4), my + 2 + rnd.randrange(mh - 4), 1, 1, fill=(120, 130, 160))
    nodes = {"apex": (mx + 70, my + 90, APEX, "Apex refinery 02", "* Apex 0.72"), "terra": (mx + 150, my + 70, APEX, "Terramart 01", "Apex 0.55"),
             "human": (mx + 250, my + 40, HUMAN, "Human outpost", "Human 0.81"), "fenrir": (mx + 110, my + 170, FLORAN, "Fenrir hub", "Floran 0.61"),
             "grove": (mx + 230, my + 180, FLORAN, "Floran grove", "Floran 0.90"), "leth": (mx + 290, my + 240, MUTE, "Letheia depot", "bez beaconu 9d"),
             "nek": (mx + 60, my + 240, PIRATE, "Nekola wreck", "heat vysoky")}
    dither_circle(d, mx + 105, my + 75, 70, (60, 30, 70))
    dither_circle(d, mx + 175, my + 185, 72, (25, 60, 30))
    dither_circle(d, mx + 255, my + 45, 48, (20, 45, 80))
    for a, b in [("apex", "terra"), ("apex", "fenrir"), ("terra", "human"), ("fenrir", "grove"), ("human", "grove"), ("grove", "leth"), ("fenrir", "nek")]:
        (x1, y1), (x2, y2) = nodes[a][:2], nodes[b][:2]
        dashed(d, x1, y1, x2, y2, (70, 76, 100))
    for a, b in [("terra", "human"), ("grove", "fenrir")]:
        (x1, y1), (x2, y2) = nodes[a][:2], nodes[b][:2]
        d.line([x1, y1, x2, y2], fill=GOLD)
        cxm, cym = (x1 + x2) // 2, (y1 + y2) // 2
        for j, row in enumerate(["..x..", ".xxx.", "xxxxx", ".xxx.", "..x.."]):
            for i, ch in enumerate(row):
                if ch == "x":
                    rect(d, cxm - 2 + i, cym - 2 + j, 1, 1, fill=GOLD)
    for k, (nx, ny, col, nm, sub) in nodes.items():
        for j, row in enumerate([".xxx.", "xxxxx", "xxxxx", "xxxxx", ".xxx."]):
            for i, ch in enumerate(row):
                if ch == "x":
                    rect(d, nx - 2 + i, ny - 2 + j, 1, 1, fill=col)
        rect(d, nx - 3, ny - 3, 7, 7, outline=BD)
        txt(d, nx + 6, ny - 9, nm, TXT, FB)
        txt(d, nx + 6, ny, sub, col if k != "leth" else MUTE)
    rect(d, mx + 78, my + 150, 102, 11, fill=(42, 15, 18), outline=RED)
    txt(d, mx + 81, my + 150, "BLOKADA APEX 12d", RED)
    # player marker
    px, py = mx + 40, my + 120
    for j, row in enumerate(["..x..", ".xxx.", "xxxxx", ".xxx.", "..x.."]):
        for i, ch in enumerate(row):
            if ch == "x":
                rect(d, px - 2 + i, py - 2 + j, 1, 1, fill=TEAL)
    txt(d, px + 6, py - 5, "TY", TEAL)
    # right column
    rx = mx + mw + 8
    txt(d, rx, my + 2, "LEGENDA", DIM, FB)
    for i, (nm, col) in enumerate([("Apex", APEX), ("Floran", FLORAN), ("Human", HUMAN)]):
        rect(d, rx + i * 50, my + 15, 6, 6, fill=col); txt(d, rx + 8 + i * 50, my + 12, nm, TXT)
    rect(d, rx, my + 27, 6, 6, fill=GOLD); txt(d, rx + 8, my + 24, "konvoj", TXT)
    rect(d, rx + 50, my + 27, 6, 6, outline=RED); txt(d, rx + 58, my + 24, "blokada", TXT)
    rect(d, rx + 100, my + 27, 6, 6, fill=MUTE); txt(d, rx + 108, my + 24, "len pamat", TXT)
    txt(d, rx, my + 42, "KONVOJE (3 dni)", DIM, FB)
    well(d, rx, my + 54, 150, 52)
    txt(d, rx + 4, my + 56, "Terramart -> Human outpost", GOLD)
    txt(d, rx + 4, my + 67, "ore 120, zajtra", DIM); txt(d, rx + 90, my + 67, "ore -8%", GREEN)
    txt(d, rx + 4, my + 80, "Floran grove -> Fenrir hub", GOLD)
    txt(d, rx + 4, my + 91, "food 80,", DIM); txt(d, rx + 50, my + 91, "prejde cez blokadu?", RED)
    txt(d, rx, my + 114, "ALMANACH  Fenrir hub", DIM, FB)
    well(d, rx, my + 126, 150, 62)
    txt(d, rx + 4, my + 128, "cannedfood  dnes 58", TXT)
    txt(d, rx + 4, my + 139, "D+1", DIM); txt(d, rx + 30, my + 139, "61", RED); txt(d, rx + 50, my + 139, "decay + blokada", MUTE)
    txt(d, rx + 4, my + 150, "D+2", DIM); txt(d, rx + 30, my + 150, "63", RED)
    txt(d, rx + 4, my + 161, "D+3", DIM); txt(d, rx + 30, my + 161, "52", GREEN); txt(d, rx + 50, my + 161, "ak konvoj dorazi", MUTE)
    txt(d, rx + 4, my + 175, "bez sumu, decay 0.85", MUTE)
    button(d, rx, my + 196, 70, "Trasa sem", active=True)
    button(d, rx + 74, my + 196, 76, "Kronika")
    button(d, rx, my + 212, 150, "Polozit intel beacon")
    cursor(d, mx + 160, my + 150)
    finish(img, "04_sector_map")


def scene_shipyard():
    img = world()
    d = ImageDraw.Draw(img); d.fontmode = "1"
    hud(d)
    x, y, w, h = 60, 26, 520, 308
    window(d, x, y, w, h, "SB2 Lodenica", "Terramart 01   servis v cenach DPS tejto stanice", ic=ORANGE)
    # ship view
    sx, sy, sw, sh = x + 8, y + 20, 330, 150
    well(d, sx, sy, sw, sh)
    rnd = random.Random(5)
    for _ in range(40):
        rect(d, sx + 2 + rnd.randrange(sw - 4), sy + 2 + rnd.randrange(sh - 4), 1, 1, fill=(90, 100, 130))
    txt(d, sx + 4, sy + 2, "Trup: Kestrel Mk II (FU titanium)   2 zbrane, 1 stit, 2 systemy", DIM)
    hx, hy = sx + 60, sy + 60
    rect(d, hx, hy, 170, 36, fill=(80, 90, 120), outline=BD)        # hull
    rect(d, hx + 1, hy + 1, 168, 34, outline=(120, 132, 165))
    rect(d, hx + 10, hy + 8, 150, 4, fill=(60, 68, 92))
    rect(d, hx + 10, hy + 24, 150, 4, fill=(60, 68, 92))
    for i in range(3):
        rect(d, hx + 120 + i * 12, hy + 14, 8, 8, fill=(140, 200, 255), outline=(40, 60, 90))  # windows
    rect(d, hx + 170, hy + 8, 22, 20, fill=(70, 78, 104), outline=BD)   # nose
    rect(d, hx + 192, hy + 13, 8, 10, fill=(60, 68, 92), outline=BD)
    rect(d, hx - 18, hy + 4, 18, 28, fill=(60, 66, 88), outline=BD)      # engine
    rect(d, hx - 28, hy + 12, 10, 12, fill=(255, 160, 60))
    rect(d, hx - 34, hy + 15, 6, 6, fill=(255, 230, 120))
    mounts = [(hx + 30, hy - 26, "gun", "ZBRAN 1", 0.9, GREEN), (hx + 80, hy - 26, "flak", "ZBRAN 2", 0.45, (203, 221, 70)),
              (hx + 40, hy + 44, "shield", "STIT", 1.0, GREEN), (hx + 100, hy + 44, "clamp", "SYSTEM", 0.7, GREEN), (hx + 150, hy + 44, None, "SYSTEM", None, None)]
    for mx_, my_, ic, lab, hp, col in mounts:
        slot(d, mx_, my_, ic)
        if hp is not None:
            bar(d, mx_, my_ - 5, 18, 4, hp, col)
        txt(d, mx_ - 4, (my_ - 15) if my_ < hy else (my_ + 18), lab, DIM)
        d.line([mx_ + 9, my_ + (18 if my_ < hy else 0), mx_ + 9, hy + (0 if my_ < hy else 36)], fill=(120, 132, 165))
    rect(d, hx + 150, hy + 44, 18, 18, outline=(110, 110, 136))
    txt(d, sx + 4, sy + 138, "Energia: 30 / 48 za s", DIM); txt(d, sx + 120, sy + 138, "HP trupu 640 / 800", DIM)
    # inventory
    txt(d, sx, sy + sh + 6, "INVENTAR MODULOV", DIM, FB)
    inv = ["gun", "gun", "flak", "shield", "clamp", "ecm", None, None, None, None, None, None]
    for i, ic in enumerate(inv):
        slot(d, sx + i * 20, sy + sh + 18, ic)
    rect(d, sx, sy + sh + 18, 18, 18, outline=ORANGE)
    button(d, sx, sy + sh + 44, 60, "Nasadit", active=True)
    button(d, sx + 64, sy + sh + 44, 60, "Odobrat")
    button(d, sx + 128, sy + sh + 44, 130, "Servis 2 moduly  410 px", warn=True)
    txt(d, sx, sy + sh + 62, "Moduly su JSON, tretie strany ich pridaju bez Lua.", MUTE)
    # right tooltips
    rx, ry = sx + sw + 8, sy
    rect(d, rx, ry, 166, 118, fill=(12, 12, 20), outline=BL)
    txt(d, rx + 4, ry + 2, "SB2 Railcannon Mk I", TXT, FB)
    txt(d, rx + 4, ry + 12, "Lodny modul  zbran  tier 3", DIM)
    d.line([rx + 4, ry + 24, rx + 161, ry + 24], fill=(50, 50, 66))
    kv = [("poskodenie", "48 / vystrel", TXT), ("prieraz", "20% stitu", TXT), ("odber", "12 / s", ORANGE), ("HP modulu", "90 / 100", GREEN),
          ("opotrebenie", "-1 / skok, -3 / zasah", TXT), ("servis tu", "60 Ti bar x 140 = 8 400", GOLD)]
    for i, (k, v, col) in enumerate(kv):
        txt(d, rx + 4, ry + 27 + i * 11, k, DIM); txt(d, rx + 70, ry + 27 + i * 11, v, col)
    d.line([rx + 4, ry + 94, rx + 161, ry + 94], fill=(50, 50, 66))
    txt(d, rx + 4, ry + 96, "Taktika: vyradenie STITU", TEAL)
    txt(d, rx + 4, ry + 106, "otvori boarding bez boja o trup.", TEAL)
    ry2 = ry + 126
    rect(d, rx, ry2, 166, 62, fill=(12, 12, 20), outline=BL)
    txt(d, rx + 4, ry2 + 2, "SB2 Deflector Array", TXT, FB)
    txt(d, rx + 4, ry2 + 12, "Lodny modul  stit  tier 3", DIM)
    d.line([rx + 4, ry2 + 24, rx + 161, ry2 + 24], fill=(50, 50, 66))
    for i, (k, v, col) in enumerate([("kapacita", "320, regen 8 / s", TXT), ("odber", "18 / s", ORANGE), ("slabina", "flak x1.5", RED)]):
        txt(d, rx + 4, ry2 + 27 + i * 11, k, DIM); txt(d, rx + 70, ry2 + 27 + i * 11, v, col)
    ry3 = ry2 + 70
    rect(d, rx, ry3, 166, 60, fill=(12, 12, 20), outline=BL)
    txt(d, rx + 4, ry3 + 2, "Dalsie moduly (v1.0)", TXT, FB)
    for i, (ic, nm) in enumerate([("gun", "Laser Lance"), ("flak", "Flak Battery"), ("ecm", "ECM Jammer"), ("clamp", "Board. Clamp")]):
        icon(d, rx + 6 + (i % 2) * 80, ry3 + 16 + (i // 2) * 18, ic)
        txt(d, rx + 20 + (i % 2) * 80, ry3 + 16 + (i // 2) * 18, nm, DIM)
    cursor(d, hx + 36, hy - 20)
    finish(img, "05_shipyard")


def scene_inventory():
    """Vanilla inventory with SB2 items in bag and an item tooltip (what the items look like as items)."""
    img = world()
    d = ImageDraw.Draw(img); d.fontmode = "1"
    hud(d)
    x, y, w, h = 190, 40, 262, 260
    window(d, x, y, w, h, "Inventar", None, ic=(120, 120, 150))
    for i, (c, a) in enumerate([("Veci", False), ("Materialy", False), ("SB2", True), ("Jedlo", False)]):
        tab(d, x + 6 + i * 56, y + 18, 54, c, a)
    well(d, x + 6, y + 30, 250, 200)
    grid = ["core", "food", "ore", "water", "fuel", "bar", "med", None, "gun", "gun", "flak", "shield", "clamp", "ecm", None, None,
            "beacon", "ledger", None, None, None, None, None, None]
    ICONS["beacon"] = ["....cc....", "...caac...", "..caaaac..", "..c.aa.c..", "....aa....", "....aa....", "...baab...", "..baaaab..", ".bbbbbbbb.", ".........."]
    ICON_PAL["beacon"] = {"a": GOLD, "b": (110, 70, 10), "c": (255, 245, 180)}
    ICONS["ledger"] = ["bbbbbbbb..", "baaaaaab..", "bacccaab..", "baaaaaab..", "baccccab..", "baaaaaab..", "bacccaab..", "baaaaaab..", "bbbbbbbb..", ".........."]
    ICON_PAL["ledger"] = {"a": (40, 70, 70), "b": (20, 30, 40), "c": TEAL}
    for i, ic in enumerate(grid):
        cx, cy = x + 10 + (i % 8) * 30, y + 34 + (i // 8) * 30
        rect(d, cx, cy, 26, 26, fill=(21, 21, 29), outline=(69, 69, 90))
        if ic:
            icon(d, cx + 3, cy + 3, ic, 2)
    rect(d, x + 10 + 3 * 30, y + 34 + 30, 26, 26, outline=ORANGE)
    txt(d, x + 8, y + 236, "Pixely:", DIM); txt(d, x + 44, y + 236, "12 480", GOLD)
    txt(d, x + 120, y + 236, "Zaloha SB2: 14 itemov", MUTE)
    # tooltip for shield
    tx, ty = 330, 128
    rect(d, tx, ty, 180, 96, fill=(12, 12, 20), outline=BL)
    txt(d, tx + 4, ty + 2, "SB2 Deflector Array", TXT, FB)
    txt(d, tx + 4, ty + 12, "Lodny modul  stit  tier 3", DIM)
    txt(d, tx + 4, ty + 22, "Vzacnost: neobvykly", (113, 224, 122))
    d.line([tx + 4, ty + 34, tx + 175, ty + 34], fill=(50, 50, 66))
    txt(d, tx + 4, ty + 36, "Stitovy modul s regeneraciou.", TXT)
    txt(d, tx + 4, ty + 46, "Kapacita 320, regen 8/s, odber 18/s.", TXT)
    txt(d, tx + 4, ty + 56, "Slabina: flak x1.5.", TXT)
    d.line([tx + 4, ty + 68, tx + 175, ty + 68], fill=(50, 50, 66))
    txt(d, tx + 4, ty + 70, "Nasadit v lodenici (SB2 Lodenica).", TEAL)
    txt(d, tx + 4, ty + 80, "Hodnota: ", DIM); txt(d, tx + 50, ty + 80, "1 450 px", GOLD); txt(d, tx + 96, ty + 80, "(Terramart 01)", MUTE)
    cursor(d, 322, 118)
    finish(img, "06_inventory_items")


# ------------------------------------------------------------ v0.5 scenes --
SEV = {1: MUTE, 2: GOLD, 3: RED}


def scene_event_log():
    img = world()
    d = ImageDraw.Draw(img); d.fontmode = "1"
    hud(d)
    x, y = 76, 30
    window(d, x, y, 488, 300, "SB2 Market", "apex_refinery_02   den 157", ic=TEAL)
    for i, (c, a) in enumerate([("TRH", False), ("FRAKCE", False), ("KONVOJE", False), ("DENÍK", True)]):
        tab(d, x + 8 + i * 58, y + 20, 56, c, a)
    filters = [("vše", True), ("trh", False), ("frakce", False), ("bounty", False), ("konvoje: skryté", False)]
    fx = x + 10
    for cap, act in filters:
        w = tw(cap) + 12
        button(d, fx, y + 36, w, cap, active=act); fx += w + 4
    button(d, x + 382, y + 36, 96, "Skrýt deník: NE")
    well(d, x + 8, y + 52, 270, 238)
    ev = [(157, 3, "Blokáda: Apex uzavřel Fenrir hub"),
          (157, 2, "Konvoj Floran zdržen (blokáda)"),
          (156, 2, "Cenový šok: Konzervy +34 %"),
          (155, 2, "Apex: agrese 3/5"),
          (154, 2, "Nedostatek jídla na Fenrir hub"),
          (153, 1, "Tlak hráče: Gamma vykoupil 40x Konzervy"),
          (152, 1, "Nová stanice: Terramart 01"),
          (151, 3, "Bounty: Kapitán blokády dopaden (Gamma)"),
          (150, 1, "Souhrn obchodu: 3 konvoje, 2 doručeny"),
          (149, 2, "Floran: uklidnění, agrese 1/5")]
    ry = y + 55
    for i, (day, sev, s) in enumerate(ev):
        sel = i == 0
        rect(d, x + 10, ry, 266, 21, fill=(70, 50, 30) if sel else (24, 24, 34) if i % 2 else (18, 18, 26), outline=ORANGE if sel else None)
        rect(d, x + 12, ry + 3, 3, 15, fill=SEV[sev])
        txt(d, x + 18, ry + 1, "den " + str(day), DIM)
        txt(d, x + 18, ry + 10, s, TXT)
        ry += 23
    rx = x + 286
    txt(d, rx, y + 54, "PROČ SE TO STALO", DIM, FB)
    well(d, rx, y + 66, 194, 150)
    chain = [("den 157", "Blokáda Fenrir hub", RED),
             ("  <- den 155", "Apex agrese 3/5", GOLD),
             ("  <- den 154", "Nedostatek jídla (0.29)", GOLD),
             ("  <- den 153", "Gamma vykoupil 40x Konzervy", MUTE)]
    cy = y + 70
    for a, b, col in chain:
        txt(d, rx + 4, cy, a, DIM); txt(d, rx + 4, cy + 10, b, col); cy += 24
    txt(d, rx + 4, cy + 4, "Dopad: +30 % food, medicine", RED)
    txt(d, rx + 4, cy + 14, "ve Fenrir systému (12 dní)", TXT)
    txt(d, rx + 4, cy + 28, "Konec: 2 úlovky kapitána", TEAL)
    txt(d, rx + 4, cy + 38, "nebo den 171 (R1 mír)", DIM)
    button(d, rx, y + 222, 94, "Ukázat na mapě")
    button(d, rx + 98, y + 222, 96, "Export kroniky")
    txt(d, rx, y + 246, "Kronika: 1 042 událostí", MUTE)
    txt(d, rx, y + 256, "trvale: 63   úložiště 0.4/4 MB", MUTE)
    cursor(d, x + 150, y + 64)
    finish(img, "07_event_log")


def scene_bounty_board():
    img = world()
    d = ImageDraw.Draw(img); d.fontmode = "1"
    hud(d, chat=["Nová frakční zakázka na nástěnce: Kapitán blokády"])
    x, y, w, h = 90, 30, 460, 262
    window(d, x, y, w, h, "Nástěnka odměn", "Peacekeeper Station 3   hodnost: Detektiv", ic=GOLD)
    # posters
    posters = [("VANILLA", "Kruk", "zloděj", False), ("VANILLA", "Gang Skull", "3 cíle", False), ("FRAKCE", "Kapitán", "blokáda Apex", True)]
    for i, (kind, nm, sub, fac) in enumerate(posters):
        px = x + 10 + i * 82
        rect(d, px, y + 22, 76, 104, fill=(214, 196, 150), outline=ORANGE if fac else (120, 100, 70))
        if fac:
            rect(d, px - 1, y + 21, 78, 106, outline=GOLD)
        txt(d, px + 4, y + 24, kind, (120, 40, 30) if fac else (90, 70, 40))
        rect(d, px + 18, y + 36, 40, 44, fill=(170, 150, 110))
        humanoid(d, px + 30, y + 42, (198, 120, 221) if fac else (230, 190, 150), (60, 40, 30), (70, 70, 90) if fac else (110, 60, 40), (40, 40, 50))
        txt(d, px + 4, y + 84, nm[:13], (40, 30, 20))
        txt(d, px + 4, y + 94, sub, (90, 70, 40))
        txt(d, px + 4, y + 110, "*" * (3 if fac else i + 1), (150, 40, 30))
    # detail
    dx = x + 262
    txt(d, dx, y + 22, "KAPITÁN BLOKÁDY", GOLD, FB)
    txt(d, dx, y + 34, "Frakční zakázka  (Peacekeepers)", DIM)
    kv = [("cíl", "kapitán Apex blokády", TXT), ("kde", "Fenrir hub, orbita", TXT), ("od", "den 157 (blokáda 2. den)", TXT),
          ("odměna", "1 200 px + 40 bodů", GOLD), ("", "", TXT)]
    for i, (k, v, col) in enumerate(kv):
        txt(d, dx, y + 50 + i * 11, k, DIM); txt(d, dx + 44, y + 50 + i * 11, v, col)
    txt(d, dx, y + 106, "DOPAD NA GALAXII", DIM, FB)
    well(d, dx, y + 118, 186, 74)
    eff = [("-50 % síla blokády za úlovek", TEAL), ("2 úlovky = konec blokády", TEAL), ("food -30 % ve Fenrir systému", GREEN),
           ("Apex vliv v systému -0.03", RED), ("stanice 5 dní v klidu", TXT)]
    for i, (s, col) in enumerate(eff):
        txt(d, dx + 4, y + 121 + i * 13, s, col)
    button(d, dx, y + 198, 90, "PŘIJMOUT", active=True)
    button(d, dx + 96, y + 198, 90, "Zavřít")
    txt(d, x + 10, y + 136, "Vanilla odměny: beze změn.", MUTE)
    txt(d, x + 10, y + 146, "Frakční zakázky vznikají", MUTE)
    txt(d, x + 10, y + 156, "z událostí v galaxii.", MUTE)
    bar(d, x + 10, y + 176, 230, 7, 0.46, GOLD)
    txt(d, x + 10, y + 186, "Hodnost Detektiv  330 / 760 bodů", DIM)
    cursor(d, x + 200, y + 70)
    finish(img, "08_bounty_board")


def scene_raid():
    img = world()
    d = ImageDraw.Draw(img); d.fontmode = "1"
    hud(d, chat=["Varování: Apex chystá nájezd na kolonii Gamma Base", "Důvod: zničený konvoj Apex (den 160)"])
    # banner
    rect(d, 150, 30, 340, 22, fill=(60, 16, 18), outline=RED)
    txt(d, 158, 31, "NÁJEZD APEX ZA 2 DNY", RED, FB)
    txt(d, 158, 41, "Gamma Base  •  síla 3/5  •  příčina v deníku", (230, 200, 200))
    x, y = 150, 60
    window(d, x, y, 340, 214, "Obrana kolonie", "Gamma Base   (v2.0+ návrh)", ic=RED)
    txt(d, x + 10, y + 22, "PROČ", DIM, FB)
    for i, (s, col) in enumerate([("den 160  Gamma zničil konvoj Apex", TXT), ("den 158  Apex válka s Floran (Gamma pomohl)", TXT), ("Apex vztah k tobě: nepřátelský (-0.62)", RED)]):
        txt(d, x + 10, y + 34 + i * 11, s, col)
    txt(d, x + 10, y + 74, "ÚTOČNÍCI (odhad)", DIM, FB)
    for i, (s, v) in enumerate([("vojáci Apex", "8-10"), ("těžký mech", "1"), ("velitel (boss)", "Major Kruul")]):
        txt(d, x + 10, y + 86 + i * 11, s, TXT); txt_r(d, x + 160, y + 86 + i * 11, v, GOLD)
    txt(d, x + 176, y + 74, "TVOJE OBRANA", DIM, FB)
    defs = [("turrety", 3, 0.6, GREEN), ("stráže", 2, 0.4, GREEN), ("hradby", 1, 0.3, GOLD), ("co-op", 3, 1.0, TEAL)]
    for i, (s, n, fr, col) in enumerate(defs):
        yy = y + 86 + i * 12
        txt(d, x + 176, yy, s, TXT); bar(d, x + 236, yy + 2, 70, 7, fr, col); txt(d, x + 310, yy, str(n), col)
    rect(d, x + 10, y + 140, 320, 1, fill=(50, 50, 66))
    txt(d, x + 10, y + 146, "Šance na obranu: 64 %", GOLD, FB)
    txt(d, x + 10, y + 158, "Výhra: Apex vliv -0.05, kořist velitele, klid 10 dní", GREEN)
    txt(d, x + 10, y + 168, "Prohra: ztráta zásob, ceny v kolonii +20 % (5 dní)", RED)
    button(d, x + 10, y + 186, 100, "Připravit", active=True)
    button(d, x + 116, y + 186, 110, "Výkupné 2 000 px")
    button(d, x + 232, y + 186, 98, "Spojenci")
    cursor(d, x + 60, y + 196)
    finish(img, "09_raid_warning")


def scene_convoys():
    img = world()
    d = ImageDraw.Draw(img); d.fontmode = "1"
    hud(d)
    x, y = 76, 30
    window(d, x, y, 488, 300, "SB2 Market", "terramart_01   den 162", ic=TEAL)
    for i, (c, a) in enumerate([("TRH", False), ("FRAKCE", False), ("KONVOJE", True), ("DENÍK", False)]):
        tab(d, x + 8 + i * 58, y + 20, 56, c, a)
    txt(d, x + 10, y + 38, "Vyváží: food, metal  (přiřazeno ze seedu)   Dováží: ore, medicine", DIM)
    cols = [("konvoj", 0), ("odkud -> kam", 70), ("náklad", 230), ("stav", 330), ("dorazí", 410)]
    for c, cx in cols:
        txt(d, x + 12 + cx, y + 54, c, DIM)
    well(d, x + 8, y + 66, 472, 120)
    rows = [("#a31f", "Apex refinery 02 -> zde", "ore 40, bar 12", "na cestě", "den 163", TXT),
            ("#7c02", "zde -> Floran grove 04", "food 60", "na cestě", "den 164", TXT),
            ("#51e9", "Floran grove 04 -> zde", "medicine 8", "zdržen", "blokáda", RED),
            ("#0d44", "Apex refinery 02 -> zde", "ore 35", "doručen", "den 160", GREEN),
            ("#33b1", "zde -> Apex refinery 02", "food 45", "doručen", "den 159", GREEN)]
    ry = y + 69
    for i, (cid, route, cargo, st, eta, col) in enumerate(rows):
        rect(d, x + 10, ry, 468, 21, fill=(24, 24, 34) if i % 2 else (18, 18, 26))
        txt(d, x + 12, ry + 5, cid, MUTE); txt(d, x + 82, ry + 5, route, TXT)
        txt(d, x + 242, ry + 5, cargo, TXT); txt(d, x + 342, ry + 5, st, col); txt(d, x + 422, ry + 5, eta, col)
        ry += 23
    txt(d, x + 10, y + 194, "DOPAD NA CENY ZDE", DIM, FB)
    well(d, x + 8, y + 206, 472, 60)
    imp = [("-12 %", "Titanová ruda", "Konvoj dorazil z Apex refinery 02 (den 160)", GREEN),
           ("+5 %", "Konzervy", "Konvoj odjel do Floran grove 04 (den 161)", RED),
           ("+8 %", "Medkit", "Konvoj zdržen blokádou Apex", RED)]
    for i, (p, it, why, col) in enumerate(imp):
        yy = y + 210 + i * 17
        delta_tag(d, x + 12, yy + 1, p); txt(d, x + 52, yy, it, TXT); txt(d, x + 140, yy, why, DIM)
    txt(d, x + 10, y + 274, "Konvoje jezdí 1x za ekonomický den (30 min hraní). Max 2 odjezdy/den, 40 aktivních.", MUTE)
    cursor(d, x + 200, y + 110)
    finish(img, "10_convoys")


if __name__ == "__main__":
    scene_merchant(); scene_terminal(); scene_faction(); scene_map(); scene_shipyard(); scene_inventory()
    scene_event_log(); scene_bounty_board(); scene_raid(); scene_convoys()
    print("ok")
