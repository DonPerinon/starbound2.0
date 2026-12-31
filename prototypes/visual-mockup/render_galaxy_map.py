#!/usr/bin/env python3
"""Galaxy map layers (feature 28, docs/galaxy-map.md) on the real navigation console.

The navigation console is a vanilla ScriptPane (interface/cockpit/cockpit.config,
FU ships its own copy). Every screen here is that pane at its native size
(404x393 interface px: consoleheader.png + FU consolebody.png) with the canvas
content drawn the way cockpitview.lua draws it: tiled nebula1/bgstars tinted by
backgroundColor, constellation lines, twinkle star sprites from celestial/stars,
the reticle hover image and the 128x24 system tooltip frame.

Overlay rules (author's style brief, 2026-12-31): everything is drawn at native
interface pixels and upscaled with nearest neighbour by an integer factor. No
anti-aliasing, no gradients, no alpha blur. Territories are grid-aligned cells
(stepped edges) with a 1 px darker border, contested cells a 1 px checker of
both factions, blockades a dashed pixel ring, wars a 2 px red border, convoy
routes the vanilla travelLine dash (4 on, 2 off) with 5x5 convoy markers,
icons 9x9 in the 13x13 cockpit button frame. Colours are sampled from the
cockpit PNGs; faction colours come from mod/configs/sb2_factions.config, muted.

Outputs contain original game art, so they go to out_real/ (git-ignored).

Run:  python3 prototypes/visual-mockup/render_galaxy_map.py [vanilla_assets] [fu_assets] [copy_to.png]
Out:  out_real/28_galaxy_map_*.png (each pane 3x) and out_real/sb2_mockup_sheet_5.png
"""
import json
import math
import os
import re
import sys

from PIL import Image, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
ASSETS = sys.argv[1] if len(sys.argv) > 1 else "C:/Users/rasti/sb_vanilla_unpacked"
FU = sys.argv[2] if len(sys.argv) > 2 else "C:/Users/rasti/fu_unpacked"
COPY_TO = sys.argv[3] if len(sys.argv) > 3 else None
OUT = os.path.join(HERE, "out_real")

PW, PH = 404, 393            # pane: consoleheader 25 + FU consolebody 368
CX, CY, CW, CH = 1, 25, 394, 321   # consoleScreenCanvas [1, 47, 395, 368] in top-left coordinates
K = 3                        # interface scale on a 1080p monitor

# ---- palette sampled from interface/cockpit/*.png -----------------------------------------
G_HI = (23, 178, 0)          # zoombutton border / reticle / tooltip border
G_MID = (35, 110, 14)        # inactive button border
G_DK = (19, 59, 8)           # button fill (hover)
BLACK = (0, 0, 0)
LINE = (150, 150, 150)       # constellationLineColor
TRAVEL = (255, 255, 255)     # travelLine colour, dash 4 gap 2
WHITE = (255, 255, 255)
GRAY = (128, 128, 128)       # tooltip "UNEXPLORED" (label colour gray)
SUB = (185, 181, 178)        # subtitle ^#b9b5b2
RED = (196, 44, 30)          # war / blockade / delay: muted, close to vanilla damage red
RED_DK = (96, 20, 14)
STALE = (88, 88, 88)
BACKDROP = (28, 31, 43)       # sheet card colour behind the pane shadow

FACTIONS = {                 # sb2_factions.config colours
    "apex": ("Apex", (198, 120, 221)),
    "floran": ("Floran", (123, 216, 106)),
    "human": ("Lidé", (86, 168, 255)),
}


def muted(c, k):
    return tuple(int(v * k) for v in c)


FILL = {f: muted(c, 0.30) for f, (_, c) in FACTIONS.items()}
EDGE = {f: muted(c, 0.62) for f, (_, c) in FACTIONS.items()}
BRIGHT = {f: c for f, (_, c) in FACTIONS.items()}

PRICE_SCALE = [(72, 160, 52), (140, 176, 40), (214, 176, 40), (214, 112, 34), (196, 44, 30)]


# ---- assets --------------------------------------------------------------------------------
def apath(rel):
    for root in (FU, ASSETS):
        p = os.path.join(root, rel.lstrip("/"))
        if os.path.exists(p):
            return p
    raise FileNotFoundError(rel)


def vpath(rel):
    return os.path.join(ASSETS, rel.lstrip("/"))


def img(rel, vanilla=False):
    return Image.open(vpath(rel) if vanilla else apath(rel)).convert("RGBA")


def cell_frame(rel, i, fw, fh, vanilla=True):
    sheet = img(rel, vanilla)
    cols = sheet.size[0] // fw
    return sheet.crop(((i % cols) * fw, (i // cols) * fh, (i % cols + 1) * fw, (i // cols + 1) * fh))


FONT_PATH = os.path.join(ASSETS, "hobo.ttf")
_fonts = {}


def font(px):
    if px not in _fonts:
        _fonts[px] = ImageFont.truetype(FONT_PATH, px)
    return _fonts[px]


def tw(s):
    return int(round(font(8 * K).getlength(s) / K))


def sfont(size, bold=False):
    for name in (("segoeuib.ttf" if bold else "segoeui.ttf"), ("DejaVuSans-Bold.ttf" if bold else "DejaVuSans.ttf")):
        for d in ("C:/Windows/Fonts", "/usr/share/fonts/truetype/dejavu"):
            p = os.path.join(d, name)
            if os.path.exists(p):
                return ImageFont.truetype(p, size)
    return font(size)


# ---- a pane with deferred text, rendered at an integer scale -------------------------------
class Pane:
    def __init__(self):
        self.im = Image.new("RGBA", (PW, PH), (0, 0, 0, 0))
        self.texts = []    # (x, y, s, col, border)
        self.marks = []    # (n, x, y) in native px
        self.px = self.im.load()

    def paste(self, im, x, y):
        self.im.alpha_composite(im, (int(x), int(y)))

    def put(self, x, y, col):
        x, y = int(x), int(y)
        if 0 <= x < PW and 0 <= y < PH:
            self.px[x, y] = col + (255,) if len(col) == 3 else col

    def cput(self, x, y, col):
        """Pixel inside the console canvas only (overlay is clipped like the canvas widget)."""
        if 0 <= x < CW and 0 <= y < CH:
            self.put(CX + x, CY + y, col)

    def rect(self, x, y, w, h, col):
        ImageDraw.Draw(self.im).rectangle([x, y, x + w - 1, y + h - 1], fill=col + (255,))

    def frame(self, x, y, w, h, border=G_HI, fill=BLACK):
        self.rect(x, y, w, h, border)
        self.rect(x + 1, y + 1, w - 2, h - 2, fill)

    def text(self, x, y, s, col=WHITE, anchor="l", border=False):
        if anchor == "m":
            x -= tw(s) / 2
        elif anchor == "r":
            x -= tw(s)
        self.texts.append((x, y, s, col, border))
        return tw(s)

    def mark(self, n, x, y):
        self.marks.append((n, x, y))

    def render(self, k=K, crop=None):
        bg = Image.new("RGBA", self.im.size, BACKDROP + (255,))
        bg.alpha_composite(self.im)
        base = bg if crop is None else bg.crop(crop)
        ox, oy = (0, 0) if crop is None else crop[:2]
        big = base.resize((base.size[0] * k, base.size[1] * k), Image.NEAREST)
        d = ImageDraw.Draw(big)
        d.fontmode = "1"
        f = font(8 * k)
        for x, y, s, col, border in self.texts:
            px, py = round((x - ox) * k), round((y - oy) * k)
            if border:
                for dx in (-k, 0, k):
                    for dy in (-k, 0, k):
                        d.text((px + dx, py + dy), s, font=f, fill=(0, 0, 0))
            d.text((px, py), s, font=f, fill=col)
        return big


# ---- pixel primitives (what F14 / the Lua fallback would rasterise) ------------------------
def bresenham(x0, y0, x1, y1):
    x0, y0, x1, y1 = int(x0), int(y0), int(x1), int(y1)
    dx, dy = abs(x1 - x0), -abs(y1 - y0)
    sx, sy = (1 if x0 < x1 else -1), (1 if y0 < y1 else -1)
    err = dx + dy
    while True:
        yield x0, y0
        if x0 == x1 and y0 == y1:
            return
        e2 = 2 * err
        if e2 >= dy:
            err += dy
            x0 += sx
        if e2 <= dx:
            err += dx
            y0 += sy


def dash_line(p, a, b, col, on=4, off=2, width=1, phase=0, skip=0):
    pts = list(bresenham(a[0], a[1], b[0], b[1]))
    for i, (x, y) in enumerate(pts):
        if i < skip or i > len(pts) - 1 - skip:
            continue
        if (i + phase) % (on + off) < on:
            p.cput(x, y, col)
            if width == 2:
                p.cput(x + 1, y, col)
    return pts


def circle_pts(cx, cy, r):
    """Midpoint circle, points in angular order (for dashes)."""
    pts = set()
    x, y, err = r, 0, 1 - r
    while x >= y:
        for px, py in ((x, y), (y, x), (-y, x), (-x, y), (-x, -y), (-y, -x), (y, -x), (x, -y)):
            pts.add((cx + px, cy + py))
        y += 1
        if err < 0:
            err += 2 * y + 1
        else:
            x -= 1
            err += 2 * (y - x) + 1
    return sorted(pts, key=lambda q: math.atan2(q[1] - cy, q[0] - cx))


def ring(p, cx, cy, r, col, on=3, off=2, outline=None):
    pts = circle_pts(cx, cy, r)
    if outline:
        for i, (x, y) in enumerate(pts):
            if on == 0 or i % (on + off) < on:
                for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                    q = (x + dx, y + dy)
                    if math.hypot(q[0] - cx, q[1] - cy) > r + 0.4:
                        p.cput(q[0], q[1], outline)
    for i, (x, y) in enumerate(pts):
        if on == 0 or i % (on + off) < on:
            p.cput(x, y, col)


# ---- 9x9 icon glyphs (cockpit button style: one bright colour on the frame) ----------------
GLYPHS = {
    "frakce": ["..GG.....", "..GGGGG..", "..GGGGGG.", "..GGGGG..", "..G......", "..G......", "..G......",
               ".GGG.....", "GGGGG...."],
    "konflikty": ["G.......G", ".G.....G.", "..G...G..", "...G.G...", "....G....", "...G.G...", "GGG...GGG",
                  "GG.....GG", "G.......G"],
    "obchod": [".........", "GGGGGGGG.", "G...G..G.", "GGGGGGGG.", "G...G..G.", "G...G..G.", "GGGGGGGG.",
               ".........", "........."],
    "ceny": ["...GGG...", "..G...G..", ".G..G..G.", ".G.GGG.G.", ".G..G..G.", ".G.GGG.G.", ".G..G..G.",
             "..G...G..", "...GGG..."],
    "nebezpeci": ["..GGGGG..", ".GGGGGGG.", ".G..G..G.", ".G..G..G.", ".GGGGGGG.", "..GG.GG..", "..GGGGG..",
                  "..G.G.G..", "........."],
    "stopy": ["...GGG...", "..GGGGG..", "..GG.GG..", "..GGGGG..", "...GGG...", "....G....", "....G....",
              ".........", "........."],
}
CAT_GLYPH = {  # 5x5 station badges: category colour on black, border G_MID
    "ore": (["..X..", ".XXX.", "XXX.X", "XX.XX", ".XXX."], (168, 168, 176)),
    "food": (["X.X.X", ".XXX.", "..X..", "..X..", "..X.."], (222, 186, 64)),
    "med": (["..X..", "..X..", "XXXXX", "..X..", "..X.."], (210, 54, 44)),
    "fuel": (["..X..", ".XXX.", ".XXX.", "XXXXX", ".XXX."], (232, 132, 40)),
}


def glyph(p, x, y, rows, col):
    for j, row in enumerate(rows):
        for i, ch in enumerate(row):
            if ch != ".":
                p.put(x + i, y + j, col)


def layer_button(p, x, y, name, on=True, hover=False):
    """13x13 like zoombutton.png: hover frame = bright border + dark fill, inactive = mid border + black."""
    border, fill, ic = (G_HI, G_DK, G_HI) if on else (G_MID, BLACK, G_MID)
    if hover:
        border = G_HI
    p.frame(x, y, 13, 13, border, fill)
    glyph(p, x + 2, y + 2, GLYPHS[name], ic)


def station_badge(p, sx, sy, cat, trade=None, stale=False):
    """9x9 badge at canvas (sx, sy) top-left; trade = 'exp' / 'imp' adds a 3x2 arrow."""
    rows, col = CAT_GLYPH[cat]
    if stale:
        col = STALE
    x, y = CX + sx, CY + sy
    p.frame(x, y, 9, 9, STALE if stale else G_MID, BLACK)
    for j, row in enumerate(rows):
        for i, ch in enumerate(row):
            if ch == "X":
                p.put(x + 2 + i, y + 2 + j, col)
    if trade:
        ax, ay = x + 10, y
        c = G_HI if trade == "exp" else (232, 132, 40)
        shape = (["..X..", ".XXX.", "XXXXX"] if trade == "exp" else ["XXXXX", ".XXX.", "..X.."])
        for j, row in enumerate(shape):
            for i, ch in enumerate(row):
                if ch == "X":
                    p.put(ax + i, ay + j + (0 if trade == "exp" else 6), c)


def convoy_marker(p, x, y, fac, delayed=False):
    """5x5 marker: black outline, faction colour body, white core (red core when delayed)."""
    for dx in range(-2, 3):
        for dy in range(-2, 3):
            edge = abs(dx) == 2 or abs(dy) == 2
            if edge and abs(dx) == 2 and abs(dy) == 2:
                continue
            p.cput(x + dx, y + dy, BLACK if edge else BRIGHT[fac])
    p.cput(x, y, RED if delayed else WHITE)


# ---- the console scene ---------------------------------------------------------------------
# canvas coordinates (0..393, 0..320). size: 7 / 13 / 17 px twinkle sprites, colour name
SYSTEMS = {
    "kessel": (128, 186, 13, "Yellow", "Kessel IV"),
    "a1": (86, 92, 17, "Orange", "Apex Prime"),
    "a2": (168, 58, 7, "White", "Tesla"),
    "a3": (58, 150, 7, "Red", "Miniknog"),
    "a4": (162, 118, 13, "Blue", "Rafinérie 02"),
    "f1": (256, 62, 13, "Yellow", "Bluhm"),
    "f2": (318, 120, 7, "Orange", "Greenfinger"),
    "fen": (232, 132, 13, "White", "Fenrir"),
    "h1": (196, 270, 17, "Yellow", "Terramart"),
    "h2": (104, 278, 7, "White", "Port Kolumbus"),
    "h3": (252, 230, 7, "Blue", "Nová Praha"),
    "n1": (36, 44, 7, "White", ""),
    "n2": (356, 34, 7, "Red", ""),
    "n3": (360, 226, 13, "Orange", ""),
    "n4": (318, 288, 7, "White", ""),
    "n5": (30, 286, 7, "Yellow", ""),
    "n6": (206, 22, 7, "Blue", ""),
    "n7": (212, 186, 7, "Red", ""),
    "n8": (370, 166, 7, "White", ""),
    "n9": (20, 210, 7, "Orange", ""),
}
CONSTELLATIONS = [("n1", "a1"), ("a1", "a2"), ("a2", "n6"), ("f1", "f2"), ("f2", "n8"), ("h2", "h1"),
                  ("h1", "n4"), ("n9", "n5")]
# owner, strength (0..1) per owned system
OWN = {
    "a1": ("apex", 0.9), "a2": ("apex", 0.7), "a3": ("apex", 0.6), "a4": ("apex", 0.8),
    "f1": ("floran", 0.85), "f2": ("floran", 0.7), "fen": ("floran", 0.75),
    "h1": ("human", 0.9), "h2": ("human", 0.7), "h3": ("human", 0.65),
    "kessel": ("apex", 0.62),
}
SECOND = {"kessel": ("human", 0.58)}   # contested system: influence of the runner-up
REACH = 54                                # territory reach in canvas px (config: territory_radius_units)
CELL = 6                                  # grid cell in canvas px (config: cell_units = 2 at 3 px/unit)


def territory():
    """Grid-aligned owner per cell: the owned system with the strongest falloff field wins the cell
    (Voronoi with reach); a contested system (top two factions within contested_margin) gives a checker."""
    cols, rows = CW // CELL + 1, CH // CELL + 1
    grid = {}
    for j in range(rows):
        for i in range(cols):
            cx, cy = i * CELL + CELL / 2, j * CELL + CELL / 2
            best, best_sid = 0.0, None
            for sid, (fac, s) in OWN.items():
                x, y = SYSTEMS[sid][:2]
                d = math.hypot(cx - x, cy - y)
                if d < REACH:
                    v = s * (1 - d / REACH) ** 0.6
                    if v > best:
                        best, best_sid = v, sid
            if best_sid is None or best < 0.10:
                continue
            fac = OWN[best_sid][0]
            if best_sid in SECOND:
                grid[(i, j)] = ("contested", fac, SECOND[best_sid][0])
            else:
                grid[(i, j)] = (fac,)
    return grid


GRID = territory()


def owner(i, j):
    v = GRID.get((i, j))
    return None if v is None else v[0]


def draw_territory(p, mode="fill", war=None):
    """mode fill: flat muted fill + 1 px border; outline: border only (other layers keep context)."""
    for (i, j), v in GRID.items():
        x0, y0 = i * CELL, j * CELL
        for y in range(y0, y0 + CELL):
            for x in range(x0, x0 + CELL):
                if mode == "fill":
                    if v[0] == "contested":
                        col = FILL[v[1]] if (x + y) % 2 == 0 else FILL[v[2]]
                    else:
                        col = FILL[v[0]]
                    p.cput(x, y, col)
    for (i, j), v in GRID.items():
        x0, y0 = i * CELL, j * CELL
        me = v[0]
        fac = v[1] if me == "contested" else me
        for (di, dj) in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            nb = owner(i + di, j + dj)
            if nb == me:
                continue
            is_war = war and {me, nb} == set(war)
            if (is_war and (me, nb) != war) or (me == "contested" and nb is not None):
                continue   # war edges drawn once from one side; contested inner edges are open
            col = RED if is_war else EDGE[fac]
            w = 2 if is_war else 1
            for t in range(CELL):
                for k in range(w):
                    if di == 1:
                        p.cput(x0 + CELL - 1 + k, y0 + t, col)
                    elif di == -1:
                        p.cput(x0 - k, y0 + t, col)
                    elif dj == 1:
                        p.cput(x0 + t, y0 + CELL - 1 + k, col)
                    else:
                        p.cput(x0 + t, y0 - k, col)


def console(subtitle="Vyber cíl cesty", active=None, hover_btn=None):
    p = Pane()
    p.paste(img("interface/cockpit/consolebody.png"), 0, 25)
    p.paste(img("interface/cockpit/consoleheader.png", True), 0, 0)
    # canvas background: nebula1 + bgstars tiled, tinted by backgroundColor [175,175,175]
    bg = Image.new("RGBA", (CW, CH), (0, 0, 0, 255))
    for rel, off in (("interface/cockpit/nebula1.png", (310, 420)), ("interface/cockpit/bgstars.png", (140, 60))):
        t = img(rel, True).crop((off[0], off[1], off[0] + CW, off[1] + CH))
        r, g, b, a = t.split()
        t = Image.merge("RGBA", (r.point(lambda v: v * 175 // 255), g.point(lambda v: v * 175 // 255),
                                 b.point(lambda v: v * 175 // 255), a))
        bg.alpha_composite(t)
    p.paste(bg, CX, CY)
    # title (windowtitle: cockpit.png icon, title + ^#b9b5b2 subtitle)
    p.paste(img("interface/cockpit/cockpit.png", True), 4, 1)
    p.text(30, 3, "Navigační konzole", WHITE)
    p.text(30, 13, subtitle, SUB)
    p.paste(img("interface/x.png", True), 378, 8)
    return p


def draw_stars(p, hover=None, current="a4", dim=None):
    for a, b in CONSTELLATIONS:
        for x, y in bresenham(*SYSTEMS[a][:2], *SYSTEMS[b][:2]):
            p.cput(x, y, LINE)
    for sid, (x, y, size, colname, _) in SYSTEMS.items():
        halo = img("celestial/stars/backgrounds/star%dpx.png" % size, True)
        tw_ = cell_frame("celestial/stars/star%dpx%s.png" % (size, colname), (sum(map(ord, sid)) & 3), size, size)
        if dim and sid in dim:
            tw_ = Image.blend(Image.new("RGBA", tw_.size, (0, 0, 0, 0)), tw_, 0.55)
        p.paste(halo, CX + x - halo.size[0] // 2, CY + y - halo.size[1] // 2)
        p.paste(tw_, CX + x - size // 2, CY + y - size // 2)
    if current:
        m = img("interface/cockpit/positionmarker.png", True)
        m = m.resize((m.size[0] // 2, m.size[1] // 2), Image.NEAREST)   # drawn at scale 0.5 in cockpitview
        x, y = SYSTEMS[current][:2]
        p.paste(m, CX + x - m.size[0] // 2, CY + y - 6 - m.size[1] // 2)
    if hover:
        r = cell_frame("interface/cockpit/reticle.png", 0, 25, 25)
        x, y = SYSTEMS[hover][:2]
        p.paste(r, CX + x - 12, CY + y - 12)


def layer_column(p, active, hover=None, x=4, y0=142):
    names = ["frakce", "konflikty", "obchod", "ceny", "nebezpeci", "stopy"]
    for i, n in enumerate(names):
        layer_button(p, x, y0 + 15 * i, n, on=(n in active), hover=(n == hover))
    # vanilla buttons above (bookmarks, ship, quest, coordinates, peacekeeper) stay where they are
    for rel, top in (("bookmarksbutton", 30), ("gotoshipbutton", 45), ("questbutton", 60),
                     ("coordinatesbutton", 75), ("peacekeeperbutton", 125)):
        p.paste(cell_frame("interface/cockpit/%s.png" % rel, 1, 13, 13), x, top)


def small_box(p, x, y, lines, border=G_HI):
    """Tiny label box in the systemtooltip style (black, 1 px border), lines = [(text, colour)]."""
    w = max(tw(s) for s, _ in lines) + 6
    h = 10 * len(lines) + 2
    p.frame(CX + x, CY + y, w, h, border, BLACK)
    for i, (s, c) in enumerate(lines):
        p.text(CX + x + 3, CY + y + 1 + 10 * i, s, c)
    return w, h


def system_tooltip(p, x, y, star_type, explored, name, rows, w=150):
    """Vanilla systemTooltipConfig (128x24 black, green border, type white left, explored gray right,
    name green centred at the bottom), stretched taller for the SB2 rows in between."""
    h = 24 + 10 * len(rows) + 2
    src = img("interface/cockpit/systemtooltip.png", True)
    part = Image.new("RGBA", (w, h))
    part.paste(src.crop((0, 0, 4, 4)), (0, 0))
    part.paste(src.crop((124, 0, 128, 4)), (w - 4, 0))
    part.paste(src.crop((0, 20, 4, 24)), (0, h - 4))
    part.paste(src.crop((124, 20, 128, 24)), (w - 4, h - 4))
    part.paste(src.crop((4, 0, 124, 4)).resize((w - 8, 4), Image.NEAREST), (4, 0))
    part.paste(src.crop((4, 20, 124, 24)).resize((w - 8, 4), Image.NEAREST), (4, h - 4))
    part.paste(src.crop((0, 4, 4, 20)).resize((4, h - 8), Image.NEAREST), (0, 4))
    part.paste(src.crop((124, 4, 128, 20)).resize((4, h - 8), Image.NEAREST), (w - 4, 4))
    part.paste(src.crop((4, 4, 124, 20)).resize((w - 8, h - 8), Image.NEAREST), (4, 4))
    p.paste(part, x, y)
    p.text(x + 4, y + 2, star_type, WHITE)
    p.text(x + w - 4, y + 2, explored, GRAY, anchor="r")
    for i, parts in enumerate(rows):
        tx = x + 4
        for s, c in parts:
            if s == "■":
                p.rect(tx, y + 15 + 10 * i, 5, 5, c)
                tx += 7
            else:
                tx += p.text(tx, y + 12 + 10 * i, s, c)
    # 1 px separator between vanilla header and SB2 rows (dark green, from the button palette)
    p.rect(x + 3, y + 11, w - 6, 1, G_DK)
    p.text(x + w / 2, y + h - 11, name, G_HI, anchor="m")
    return w, h


# ---- screens ------------------------------------------------------------------------------
def screen_factions():
    p = console("Vyber cíl cesty  ·  vrstva Frakce")
    draw_territory(p, "fill")
    draw_stars(p, hover="kessel")
    layer_column(p, active={"frakce"})
    # faction legend chip (top right of canvas), vanilla tooltip look
    lx, ly = 300, 6
    small_box(p, lx, ly, [("     Apex", BRIGHT["apex"]), ("     Floran", BRIGHT["floran"]),
                          ("     Lidé", BRIGHT["human"]), ("     sporné", SUB)])
    for i, f in enumerate(["apex", "floran", "human"]):
        p.rect(CX + lx + 4, CY + ly + 4 + 10 * i, 6, 5, FILL[f])
        p.rect(CX + lx + 4, CY + ly + 4 + 10 * i, 6, 1, EDGE[f])
    for yy in range(5):
        for xx in range(6):
            p.put(CX + lx + 4 + xx, CY + ly + 34 + yy, FILL["apex"] if (xx + yy) % 2 == 0 else FILL["human"])
    tx, ty = CX + 140, CY + 196
    system_tooltip(p, tx, ty, "Žlutá hvězda", "PROZKOUMÁNO", "Kessel IV", [
        [("■", BRIGHT["apex"]), ("Apex 46 %", WHITE), ("  ", WHITE), ("■", BRIGHT["human"]), ("Lidé 41 %", WHITE)],
        [("Sporné území, rozdíl pod 10 %", SUB)],
        [("Stanice: 1 · data před 3 dny", GRAY)],
    ])
    p.mark(1, 10, 175)
    p.mark(2, CX + 86, CY + 70)
    p.mark(3, CX + 112, CY + 172)
    p.mark(4, tx + 150, ty + 4)
    p.mark(5, CX + lx - 9, CY + 8)
    return p


def screen_conflicts():
    p = console("Vyber cíl cesty  ·  vrstva Konflikty")
    draw_territory(p, "fill", war=("apex", "floran"))
    draw_stars(p, current="a4")
    layer_column(p, active={"frakce", "konflikty"})
    x, y = SYSTEMS["fen"][:2]
    ring(p, x, y, 13, RED, on=3, off=2, outline=RED_DK)
    small_box(p, x + 14, y + 8, [("Blokáda Apex", RED), ("zbývá 9 dní", SUB)], border=RED)
    # war label on the front line
    small_box(p, 186, 36, [("VÁLKA Apex × Floran", RED), ("den 6 z 20", SUB)], border=RED)
    p.mark(1, CX + 206, CY + 96)
    p.mark(2, CX + x - 16, CY + y - 16)
    p.mark(3, CX + 290, CY + 40)
    p.mark(4, 10, 160)
    return p


ROUTES = [  # from, to, faction, progress (0..1), delayed
    ("a2", "kessel", "apex", 0.55, False),
    ("f1", "f2", "floran", 0.35, False),
    ("f2", "fen", "floran", 0.6, True),
    ("h1", "h3", "human", 0.5, False),
    ("a4", "fen", "apex", 0.3, False),
    ("h2", "a3", "human", 0.7, False),
]
BADGES = {  # system: (category, trade, stale)
    "a1": ("ore", "exp", False), "a4": ("fuel", "exp", False), "f1": ("food", "exp", False),
    "fen": ("food", "imp", False), "kessel": ("ore", "imp", False), "h1": ("med", "exp", False),
    "h3": ("med", "imp", False), "f2": ("food", "imp", True), "h2": ("ore", "imp", False),
}


def screen_trade():
    p = console("Vyber cíl cesty  ·  vrstva Obchod")
    draw_territory(p, "outline")
    draw_stars(p, current="a4")
    layer_column(p, active={"obchod"})
    for a, b, fac, prog, delayed in ROUTES:
        pa, pb = SYSTEMS[a][:2], SYSTEMS[b][:2]
        pts = dash_line(p, pa, pb, RED if delayed else TRAVEL, on=4, off=2, skip=8)
        mx, my = pts[int(len(pts) * prog)]
        convoy_marker(p, mx, my, fac, delayed)
    for sid, (cat, trade, stale) in BADGES.items():
        x, y = SYSTEMS[sid][:2]
        station_badge(p, x + 7, y + 5, cat, trade, stale)
    x, y = SYSTEMS["f2"][:2]
    small_box(p, x - 6, y - 26, [("před 6 dny", GRAY)], border=STALE)
    x, y = SYSTEMS["fen"][:2]
    small_box(p, x + 20, y + 10, [("Konvoj Floran", BRIGHT["floran"]), ("zdržen blokádou +2 d", RED)], border=RED)
    p.mark(1, CX + 134, CY + 96)
    p.mark(2, CX + 268, CY + 110)
    p.mark(3, CX + 86, CY + 200)
    p.mark(4, CX + 226, CY + 292)
    p.mark(5, CX + 374, CY + 88)
    return p


PRICES = {  # system: (price, stale_days)
    "a1": (318, 1), "a4": (296, 0), "a2": (344, 2), "kessel": (402, 3), "fen": (588, 1), "f1": (476, 2),
    "f2": (530, 7), "h1": (372, 1), "h3": (418, 4), "h2": (356, 2), "a3": (330, 5),
}


def screen_prices():
    p = console("Vyber cíl cesty  ·  vrstva Ceny")
    draw_territory(p, "outline")
    draw_stars(p, current="a4")
    layer_column(p, active={"ceny"})
    lo, hi = 296, 588
    for sid, (price, age) in PRICES.items():
        x, y = SYSTEMS[sid][:2]
        if age > 5:
            ring(p, x, y, 9, STALE, on=2, off=2)
            p.text(CX + x - 3, CY + y + 10, "?", STALE, border=True)
            continue
        step = min(4, int((price - lo) / (hi - lo + 1) * 5))
        ring(p, x, y, 9, PRICE_SCALE[step], on=0)
        ring(p, x, y, 10, BLACK, on=0)
        p.text(CX + x, CY + y + 11, str(price), WHITE, anchor="m", border=True)
    # arbitrage: cheapest known -> dearest known, dotted green with the margin
    a, b = SYSTEMS["a4"][:2], SYSTEMS["fen"][:2]
    dash_line(p, a, b, G_HI, on=2, off=2, skip=11)
    small_box(p, 172, 116, [("+99 %", G_HI)], border=G_HI)
    # item selector (top of canvas): real item icon, name, ◄ ► arrows
    sx, sy, sw = 128, 5, 138
    p.frame(CX + sx, CY + sy, sw, 20, G_HI, BLACK)
    p.paste(img("items/generic/crafting/titaniumore.png", True), CX + sx + 14, CY + sy + 2)
    p.text(CX + sx + 34, CY + sy + 6, "Titanová ruda", WHITE)
    for i, row in enumerate(["..X", ".XX", "XXX", ".XX", "..X"]):
        for j, ch in enumerate(row):
            if ch == "X":
                p.put(CX + sx + 4 + j, CY + sy + 8 + i, G_HI)
                p.put(CX + sx + sw - 7 + 2 - j, CY + sy + 8 + i, G_HI)
    # legend (bottom right of canvas)
    lx, ly, lw = 262, 278, 126
    p.frame(CX + lx, CY + ly, lw, 38, G_HI, BLACK)
    p.text(CX + lx + 4, CY + ly + 2, "levné", PRICE_SCALE[0])
    p.text(CX + lx + lw - 4, CY + ly + 2, "drahé", PRICE_SCALE[4], anchor="r")
    for i, c in enumerate(PRICE_SCALE):
        p.rect(CX + lx + 4 + i * 24, CY + ly + 13, 22, 5, c)
    ring_x = CX + lx + 8
    for i, (xx, yy) in enumerate(circle_pts(ring_x, CY + ly + 29, 3)):
        if i % 4 < 2:
            p.put(xx, yy, STALE)
    p.text(CX + lx + 15, CY + ly + 24, "data starší 5 dní", GRAY)
    p.mark(1, CX + sx + sw + 12, CY + sy + 2)
    p.mark(2, CX + 236, CY + 162)
    p.mark(3, CX + 196, CY + 108)
    p.mark(4, CX + 332, CY + 106)
    p.mark(5, CX + lx - 10, CY + ly + 4)
    return p


def screen_vanilla():
    p = console()
    draw_stars(p, current="a4")
    layer_column(p, active=set())
    return p


# ---- sheet ---------------------------------------------------------------------------------
SHEET_BG = (18, 20, 28)
CARD = (28, 31, 43)
CARD_LINE = (52, 57, 78)
INK = (236, 238, 244)
INK_DIM = (150, 156, 176)
ACCENT = (255, 150, 52)


def badge(d, cx, cy, n, r=19):
    d.ellipse([cx - r - 3, cy - r - 3, cx + r + 3, cy + r + 3], fill=(10, 10, 14))
    d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=ACCENT)
    f = sfont(int(r * 1.25), True)
    t = str(n)
    d.text((cx - f.getlength(t) / 2, cy - r * 0.78), t, font=f, fill=(20, 14, 6))


def swrap(s, f, width):
    out, line = [], ""
    for word in s.split(" "):
        cand = (line + " " + word).strip()
        if f.getlength(cand) <= width or not line:
            line = cand
        else:
            out.append(line)
            line = word
    return out + ([line] if line else [])


def legend(d, x, y, w, items):
    f, fb = sfont(24), sfont(24, True)
    for idx, (title, body) in enumerate(items):
        badge(d, x + 16, y + 16, idx + 1, r=15)
        lines = swrap(title + " " + body, f, w - 52)
        for li, line in enumerate(lines):
            tx = x + 46
            if li == 0:
                d.text((tx, y), title, font=fb, fill=INK)
                tx += fb.getlength(title + " ")
                line = line[len(title) + 1:]
            d.text((tx, y + li * 32), line, font=f, fill=(206, 210, 224))
        y += len(lines) * 32 + 14
    return y


def legend_h(w, items):
    f = sfont(24)
    return sum(len(swrap(t + " " + b, f, w - 52)) * 32 + 14 for t, b in items)


PANELS = [
    ("a", "Vrstva Frakce", "P1 · v1.0 · fork F14 (retained vrstva canvasu)", screen_factions, [
        ("Přepínače vrstev", "sloupec 13x13 tlačítek pod vanilla tlačítky (záložky, loď, úkol, souřadnice, "
                             "Peacekeepers), stejný rám jako zoombutton.png; zapnuto = světlý okraj."),
        ("Území", "buňky mřížky v souřadnicích vesmíru (2 jednotky), tlumená barva frakce a 1 px tmavší okraj."),
        ("Sporné", "rozdíl vlivu pod 10 %: šachovnice 1 px z barev obou frakcí."),
        ("Tooltip systému", "vanilla systemTooltip (černý, zelený rám, jméno dole) rozšířený o řádky SB2."),
        ("Legenda", "frakce viditelné v okně, barvy ze sb2_factions.config, tlumené."),
    ]),
    ("b", "Vrstva Konflikty", "P1 · zapnutá spolu s Frakcemi", screen_conflicts, [
        ("Válka", "hranice dvou válčících území 2 px červeně, bez tenké čáry přes mapu."),
        ("Blokáda", "přerušovaný pixelový kruh (3 zap / 2 vyp) s tmavým lemem, jako výběrový kruh."),
        ("Štítek", "co a do kdy: z faction_state (den války, expires_day blokády)."),
        ("Kombinace", "vrstvy se sčítají; Konflikty bez Frakcí kreslí jen obrys území."),
    ]),
    ("c", "Vrstva Obchod", "P2 · data z mirror klíčů c/ a s/", screen_trade, [
        ("Trasa konvoje", "čárkovaná čára stylem vanilla travelLine (4 px čára, 2 px mezera)."),
        ("Zdržený konvoj", "červená trasa a štítek s důvodem (blokáda, +2 dny)."),
        ("Konvoj", "značka 5x5 v barvě frakce; poloha = podíl cesty podle dne odjezdu a příjezdu."),
        ("Stanice", "odznak 9x9: kategorie (ruda, jídlo, léky, palivo), šipka export ▲ / import ▼."),
        ("Stáří dat", "šedý odznak a štítek, když je snapshot starší než stale_days (5)."),
    ]),
    ("d", "Vrstva Ceny", "P2 · jedna komodita, arbitráž na první pohled", screen_prices, [
        ("Výběr komodity", "skutečná ikona itemu, šipky listují sledované komodity (data-driven seznam)."),
        ("Kruh ceny", "5 stupňů od levné po drahé, cena pod hvězdou; škála v rámci známých stanic."),
        ("Arbitráž", "nejlevnější a nejdražší známá stanice v okně, marže v procentech."),
        ("Neznámé", "starší než 5 dní: šedý přerušovaný kruh a otazník, žádná cena."),
        ("Legenda", "škála a význam šedé; texty z jazykových balíčků (cs)."),
    ]),
]


def detail_panel(fac):
    """Panel e: 6x zoom on the toggle column and the system tooltip of screen a."""
    btn = fac.render(6, crop=(2, 138, 20, 236))
    tip = fac.render(6, crop=(122, 196, 296, 282))
    out = Image.new("RGBA", (btn.size[0] + 36 + tip.size[0], max(btn.size[1], tip.size[1])), BACKDROP + (255,))
    out.paste(btn, (0, 0))
    out.paste(tip, (btn.size[0] + 36, 0))
    return out, btn.size[0] + 36


def compare_panel():
    """Panel f: same crop, vanilla console vs. the Frakce + Konflikty overlay, both 3x."""
    v = screen_vanilla()
    o = console()
    draw_territory(o, "fill", war=("apex", "floran"))
    draw_stars(o, current="a4")
    layer_column(o, active={"frakce", "konflikty"})
    x, y = SYSTEMS["fen"][:2]
    ring(o, x, y, 13, RED, on=3, off=2, outline=RED_DK)
    crop = (0, 40, 196, 236)
    return v.render(3, crop), o.render(3, crop)


def palette_strip(d, x, y):
    f = sfont(22)
    items = [("G_HI", G_HI), ("G_MID", G_MID), ("G_DK", G_DK), ("čára", LINE), ("trasa", TRAVEL),
             ("válka", RED), ("staré", STALE)]
    items += [(FACTIONS[k][0], FILL[k]) for k in FACTIONS] + [(FACTIONS[k][0] + " okraj", EDGE[k]) for k in FACTIONS]
    cx = x
    for name, c in items:
        d.rectangle([cx, y, cx + 36, y + 36], fill=c, outline=(70, 76, 100))
        d.text((cx, y + 42), name, font=f, fill=INK_DIM)
        cx += max(60, int(f.getlength(name)) + 18)
    return cx


def sheet():
    shots = [fn() for _, _, _, fn, _ in PANELS]
    os.makedirs(OUT, exist_ok=True)
    for (key, cap, _, _, _), s in zip(PANELS, shots):
        s.render().save(os.path.join(OUT, "28_galaxy_map_%s.png" % key))
    pw, ph = PW * K, PH * K
    M, G = 72, 72
    colw = pw
    width = 2 * M + 3 * pw + 2 * G
    lw = (colw - 40) // 2
    # row 1: a b c, row 2: d e f
    det, tip_x = detail_panel(shots[0])
    van, ovl = compare_panel()
    items_e = [
        ("Přepínač", "13x13, ikona 9x9 jednou barvou palety konzole; vypnuto = G_MID okraj, černá výplň."),
        ("Řádky SB2", "vliv s barevným čtverečkem, důvod a stáří dat; text hobo 8 px, bez vyhlazení."),
        ("Šachovnice", "sporné buňky po 1 px, při zvětšení 3x čisté čtverce 3x3."),
    ]
    items_f = [
        ("Vanilla", "stejný výřez konzole bez SB2: pozadí, souhvězdí, hvězdy a tlačítka beze změny."),
        ("Se SB2", "území pod hvězdami, hvězdy a kurzor nad nimi; žádný nový rám ani záře."),
        ("Paleta", "zelené odstíny vzorkované z cockpit PNG, frakce tlumené na 30 % (výplň) a 62 % (okraj)."),
    ]

    def cell_h(items, img_h):
        hs = [legend_h(lw, items[:(len(items) + 1) // 2]), legend_h(lw, items[(len(items) + 1) // 2:])]
        return 82 + img_h + 30 + max(hs) + 20

    row1 = max(cell_h(it, ph) for _, _, _, _, it in PANELS[:3])
    row2 = max(cell_h(PANELS[3][4], ph), cell_h(items_e, det.size[1]), cell_h(items_f, van.size[1] + 120))
    head = 236
    height = head + row1 + row2 + 2 * 84 + 90
    im = Image.new("RGB", (width, height), SHEET_BG)
    d = ImageDraw.Draw(im)
    d.text((M, 50), "Starbound 2.0 – vrstvy mapy galaxie", font=sfont(72, True), fill=INK)
    d.text((M, 140), "Navigační konzole (vanilla ScriptPane, FU verze) s vrstvami SB2. Vše v nativních pixelech "
                     "rozhraní a zvětšeno 3x bez vyhlazení; reálné assety konzole, hvězd a itemů, font hobo. "
                     "docs/galaxy-map.md, feature 28.", font=sfont(28), fill=INK_DIM)
    note = "mockup, čísla jsou ilustrační"
    nf = sfont(26, True)
    nw = nf.getlength(note)
    d.rounded_rectangle([width - M - nw - 40, 58, width - M, 108], radius=25, outline=ACCENT, width=3)
    d.text((width - M - nw - 20, 64), note, font=nf, fill=ACCENT)

    def card(x, y, h, title, ref):
        d.rounded_rectangle([x - 24, y - 24, x + colw + 24, y + h + 8], radius=18, fill=CARD, outline=CARD_LINE,
                            width=2)
        d.text((x, y), title, font=sfont(38, True), fill=INK)
        d.text((x, y + 48), ref, font=sfont(22), fill=INK_DIM)

    def legends(x, y, items):
        half = (len(items) + 1) // 2
        legend(d, x, y, lw, items[:half])
        if items[half:]:
            # continue numbering in the right column
            f, fb = sfont(24), sfont(24, True)
            yy = y
            for idx, (title, body) in enumerate(items[half:]):
                lx = x + lw + 40
                badge(d, lx + 16, yy + 16, half + idx + 1, r=15)
                lines = swrap(title + " " + body, f, lw - 52)
                for li, line in enumerate(lines):
                    tx = lx + 46
                    if li == 0:
                        d.text((tx, yy), title, font=fb, fill=INK)
                        tx += fb.getlength(title + " ")
                        line = line[len(title) + 1:]
                    d.text((tx, yy + li * 32), line, font=f, fill=(206, 210, 224))
                yy += len(lines) * 32 + 14

    def put_marks(shot, x, y, k):
        for n, mx, my in shot.marks:
            badge(d, x + mx * k, y + my * k, n)

    y = head
    letters = "abcdef"
    for c in range(3):
        key, cap, ref, _, items = PANELS[c]
        x = M + c * (pw + G)
        card(x, y, row1, "%s  %s" % (letters[c], cap), ref)
        im.paste(shots[c].render().convert("RGB"), (x, y + 82))
        put_marks(shots[c], x, y + 82, K)
        legends(x, y + 82 + ph + 30, items)
    y += row1 + 84
    # d
    key, cap, ref, _, items = PANELS[3]
    x = M
    card(x, y, row2, "d  " + cap, ref)
    im.paste(shots[3].render().convert("RGB"), (x, y + 82))
    put_marks(shots[3], x, y + 82, K)
    legends(x, y + 82 + ph + 30, items)
    # e
    x = M + pw + G
    card(x, y, row2, "e  Tooltip a přepínače zblízka", "výřez z a, zvětšeno 6x")
    dx = x + (colw - det.size[0]) // 2
    im.paste(det.convert("RGB"), (dx, y + 82))
    badge(d, dx + 18 * 6 + 20, y + 82 + 30, 1)
    badge(d, dx + tip_x + (CX + 140 + 150 - 122) * 6 - 10, y + 82 + (CY + 196 + 15 - 196) * 6, 2)
    badge(d, dx + tip_x + (CX + 118 - 122) * 6 + 40, y + 82 + (CY + 186 - 196) * 6 + 30, 3)
    legends(x, y + 82 + det.size[1] + 30, items_e)
    # f
    x = M + 2 * (pw + G)
    card(x, y, row2, "f  Vanilla vedle SB2", "stejný výřez konzole, 3x; rekonstrukce z assetů, ne snímek ze hry")
    gx = x + (colw - 2 * van.size[0] - 24) // 2
    im.paste(van.convert("RGB"), (gx, y + 82))
    im.paste(ovl.convert("RGB"), (gx + van.size[0] + 24, y + 82))
    lf = sfont(24, True)
    d.text((gx, y + 82 + van.size[1] + 10), "vanilla", font=lf, fill=INK_DIM)
    d.text((gx + van.size[0] + 24, y + 82 + van.size[1] + 10), "Frakce + Konflikty", font=lf, fill=INK_DIM)
    badge(d, gx + 30, y + 82 + 30, 1)
    badge(d, gx + van.size[0] + 54, y + 82 + 30, 2)
    py = y + 82 + van.size[1] + 56
    palette_strip(d, x, py)
    badge(d, x + colw - 20, py + 18, 3)
    legends(x, py + 100, items_f)
    d.text((M, height - 70), "Generátor: prototypes/visual-mockup/render_galaxy_map.py  ·  výstupy obsahují originální "
                             "herní assety, proto jsou v out_real/ mimo git", font=sfont(22), fill=(110, 116, 136))
    return im


if __name__ == "__main__":
    if not os.path.exists(FONT_PATH):
        sys.exit("hobo.ttf not found in %s (pass the unpacked vanilla assets path)" % ASSETS)
    out = sheet()
    path = os.path.join(OUT, "sb2_mockup_sheet_5.png")
    out.save(path)
    if COPY_TO:
        out.save(COPY_TO)
    print(path, out.size)
