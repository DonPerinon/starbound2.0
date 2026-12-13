#!/usr/bin/env python3
"""Starbound 2.0 mockups composed from real (unpacked) Starbound assets.

Every screen is assembled at the native interface resolution (640x360, i.e.
interface scale 3 on a 1080p monitor) from the vanilla GUI art (bounty board,
popup, radio message, action bar, party bar, buttons, scroll bars), real ship
and parallax backgrounds, real object and humanoid sprites, and our own
`sb2_market` terminal art. The image is upscaled 3x nearest neighbour and the
text is drawn afterwards with the vanilla UI font (hobo.ttf) at 24 px, exactly
as the engine does it (font size 8 x interface scale 3). The 640x360 *_native
images draw the labels at 8 px instead (interface scale 1); hobo is cramped
there, so the 1080p images are the reference.

Outputs contain original game art, so they go to out_real/ (git-ignored).

Run:  python3 prototypes/visual-mockup/render_real.py [path/to/unpacked/vanilla/assets]
Out:  prototypes/visual-mockup/out_real/{11..14}_*.png (1920x1080),
      *_native.png (640x360) and sb2_mockup_sheet.png
"""
import json
import os
import re
import sys
from functools import lru_cache

from PIL import Image, ImageDraw, ImageFont, ImageFilter

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
MOD = os.path.join(REPO, "mod")
ASSETS = sys.argv[1] if len(sys.argv) > 1 else "C:/Users/rasti/sb_vanilla_unpacked"
FU = sys.argv[2] if len(sys.argv) > 2 else "C:/Users/rasti/fu_unpacked"   # optional, sheet 2 summon props
OUT = os.path.join(HERE, "out_real")
W, H, SCALE = 640, 360, 3

# Text colours (vanilla UI uses white labels, grey subtitles, teal quest headings)
WHITE = (255, 255, 255)
SUB = (185, 181, 178)          # paneSubTitleColor
DIM = (150, 150, 165)
MUTE = (110, 110, 126)
TEAL = (155, 227, 214)         # quest dialog label colour
GOLD = (255, 214, 92)
ORANGE = (255, 160, 64)
RED = (255, 96, 86)
GREEN = (120, 226, 110)
NAVY = (2, 3, 59)              # bounty board header label colour #02033B


# ------------------------------------------------------------ asset access --
def apath(rel):
    rel = rel.lstrip("/")
    for root in (ASSETS, MOD, FU):
        p = os.path.join(root, rel)
        if os.path.exists(p):
            return p
    raise FileNotFoundError(rel)


_JSON_RE = re.compile(r'("(?:\\.|[^"\\])*")|//[^\n]*|/\*.*?\*/', re.S)


@lru_cache(None)
def jload(rel):
    with open(apath(rel), encoding="utf-8") as fh:
        txt = _JSON_RE.sub(lambda m: m.group(1) or "", fh.read())
    return json.loads(txt)


@lru_cache(None)
def img(rel):
    return Image.open(apath(rel)).convert("RGBA")


def _frames_file(rel):
    """Engine lookup: <name>.frames, then default.frames, walking up the directories."""
    d, base = os.path.split(rel.lstrip("/"))
    stem = os.path.splitext(base)[0]
    while True:
        for cand in (stem + ".frames", "default.frames"):
            c = os.path.join(d, cand)
            for root in (ASSETS, MOD, FU):
                if os.path.exists(os.path.join(root, c)):
                    return c
        if not d:
            return None
        d = os.path.dirname(d)


@lru_cache(None)
def frame(rel, name=None):
    """Crop a named frame (frameGrid or frameList) out of a sprite sheet."""
    sheet = img(rel)
    ff = _frames_file(rel)
    if not ff:
        return sheet
    fr = jload(ff)
    name = fr.get("aliases", {}).get(name, name)
    if "frameList" in fr:
        fl = fr["frameList"]
        if name not in fl:
            name = next(iter(fl))
        x0, y0, x1, y1 = fl[name]
        return sheet.crop((x0, y0, x1, y1))
    g = fr["frameGrid"]
    fw, fh = g["size"]
    for j, row in enumerate(g.get("names", [])):
        for i, n in enumerate(row):
            if n is not None and (name is None or n == name):
                return sheet.crop((i * fw, j * fh, (i + 1) * fw, (j + 1) * fh))
    return sheet.crop((0, 0, fw, fh))


def recolor(im, mapping):
    """Starbound ?replace directive: exact RGB(A) colour swaps."""
    src = {}
    for a, b in mapping.items():
        ca = tuple(int(a[i:i + 2], 16) for i in (0, 2, 4))
        cb = tuple(int(b[i:i + 2], 16) for i in (0, 2, 4))
        src[ca] = cb
    out = im.copy()
    px = out.load()
    for y in range(out.size[1]):
        for x in range(out.size[0]):
            r, g, b, a = px[x, y]
            if a and (r, g, b) in src:
                px[x, y] = src[(r, g, b)] + (a,)
    return out


def hue(im, deg):
    """Starbound ?hueshift directive (armour in faction colours)."""
    a = im.split()[3]
    h, s_, v = im.convert("RGB").convert("HSV").split()
    h = h.point(lambda x: (x + int(deg * 256 / 360)) % 256)
    out = Image.merge("HSV", (h, s_, v)).convert("RGB")
    out.putalpha(a)
    return out


def scaled(im, k):
    return im.resize((int(im.size[0] * k), int(im.size[1] * k)), Image.NEAREST)


def stretch(im, w, h, l=4, t=4, r=4, b=4):
    """9-slice stretch of a pane part (borders kept, middle stretched)."""
    sw, sh = im.size
    out = Image.new("RGBA", (w, h))
    xs = [(0, l, 0, l), (l, sw - r, l, w - r), (sw - r, sw, w - r, w)]
    ys = [(0, t, 0, t), (t, sh - b, t, h - b), (sh - b, sh, h - b, h)]
    for sx0, sx1, dx0, dx1 in xs:
        for sy0, sy1, dy0, dy1 in ys:
            if sx1 > sx0 and sy1 > sy0 and dx1 > dx0 and dy1 > dy0:
                part = im.crop((sx0, sy0, sx1, sy1)).resize((dx1 - dx0, dy1 - dy0), Image.NEAREST)
                out.paste(part, (dx0, dy0))
    return out


# ------------------------------------------------------------------- fonts --
FONT_PATH = os.path.join(ASSETS, "hobo.ttf")


@lru_cache(None)
def font(px):
    return ImageFont.truetype(FONT_PATH, px)


def tw(s, size=8):
    """Width of a label in interface pixels (font size in interface px)."""
    return int(round(font(size * SCALE).getlength(s) / SCALE))


def wrap(s, width, size=8):
    out, line = [], ""
    for word in s.split(" "):
        cand = (line + " " + word).strip()
        if tw(cand, size) <= width or not line:
            line = cand
        else:
            out.append(line)
            line = word
    if line:
        out.append(line)
    return out


# ------------------------------------------------------------------ canvas --
class Shot:
    """A 640x360 screen: native-resolution art plus deferred text and callouts."""

    def __init__(self, base):
        self.base = base.convert("RGBA")
        self.texts = []
        self.marks = []
        self.top = []      # (art, x, y, texts): popups drawn over the labels below them

    def overlay(self, im, x, y, texts):
        """Art plus its own labels above everything else (texts as (x, y, s, col)), e.g. a tooltip over a list."""
        self.top.append((im, int(x), int(y), texts))

    def paste(self, im, x, y):
        x, y = int(x), int(y)
        if x >= W or y >= H or x + im.size[0] <= 0 or y + im.size[1] <= 0:
            return
        cx0, cy0 = max(0, -x), max(0, -y)
        cx1, cy1 = min(im.size[0], W - x), min(im.size[1], H - y)
        self.base.alpha_composite(im.crop((cx0, cy0, cx1, cy1)), (x + cx0, y + cy0))

    def rect(self, x, y, w, h, fill=None, outline=None):
        d = ImageDraw.Draw(self.base)
        d.rectangle([x, y, x + w - 1, y + h - 1], fill=fill, outline=outline)

    def text(self, x, y, s, col=WHITE, size=8, anchor="l", border=0):
        """Label with its cap top at native (x, y). anchor l / m / r; border = ?border px (black)."""
        if anchor == "m":
            x -= tw(s, size) / 2
        elif anchor == "r":
            x -= tw(s, size)
        self.texts.append((x, y, s, col, size, border))
        return tw(s, size)

    def runs(self, x, y, parts, size=8):
        """Several coloured runs on one line, like ^color; codes in labels."""
        for s, col in parts:
            x += self.text(x, y, s, col, size)
        return x

    def para(self, x, y, s, width, col=WHITE, lh=10, size=8):
        for line in wrap(s, width, size):
            self.text(x, y, line, col, size)
            y += lh
        return y

    def mark(self, n, x, y):
        self.marks.append((n, x, y))

    def render(self):
        """1080p screenshot: art upscaled 3x, text drawn at 24 px like the engine."""
        big = self.base.resize((W * SCALE, H * SCALE), Image.NEAREST)
        d = ImageDraw.Draw(big)
        d.fontmode = "1"
        for x, y, s, col, size, border in self.texts:
            pos = (round(x * SCALE), round(y * SCALE))
            if border:
                b = border * SCALE // 2
                for dx in range(-b, b + 1, max(1, b)):
                    for dy in range(-b, b + 1, max(1, b)):
                        d.text((pos[0] + dx, pos[1] + dy), s, font=font(size * SCALE), fill=(0, 0, 0))
            d.text(pos, s, font=font(size * SCALE), fill=col)
        for im, x, y, texts in self.top:
            big.alpha_composite(im.resize((im.size[0] * SCALE, im.size[1] * SCALE), Image.NEAREST), (x * SCALE, y * SCALE))
            d = ImageDraw.Draw(big)
            d.fontmode = "1"
            for tx, ty, s, col in texts:
                d.text((round(tx * SCALE), round(ty * SCALE)), s, font=font(8 * SCALE), fill=col)
        return big

    def render_native(self):
        """640x360 = interface scale 1: the same labels drawn with hobo at 8 px.
        (Lowercase diacritics survive; capital carons get cramped, as in the engine.)"""
        out = self.base.copy()
        d = ImageDraw.Draw(out)
        d.fontmode = "1"
        for x, y, s, col, size, border in self.texts:
            if border:
                for dx in (-1, 0, 1):
                    for dy in (-1, 0, 1):
                        d.text((round(x) + dx, round(y) + dy), s, font=font(size), fill=(0, 0, 0))
            d.text((round(x), round(y)), s, font=font(size), fill=col)
        for im, x, y, texts in self.top:
            out.alpha_composite(im, (x, y))
            d = ImageDraw.Draw(out)
            d.fontmode = "1"
            for tx, ty, s, col in texts:
                d.text((round(tx), round(ty)), s, font=font(8), fill=col)
        return out


# --------------------------------------------------------------- humanoids --
SPECIES = {}


def species(name):
    if name not in SPECIES:
        SPECIES[name] = jload("species/%s.species" % name)
    return SPECIES[name]


def humanoid(race="human", gender="male", hair="1", body_color=2, hair_color=1,
             chest=None, legs=None, facing=1, emote="idle.1", armor_hue=0):
    """43x43 idle frame built like the engine: arms, body, armour, head, emote, hair."""
    sp = species(race)
    bc = sp["genders"][0 if gender == "male" else 1]
    body_map = sp["bodyColor"][body_color % len(sp["bodyColor"])] if sp.get("bodyColor") else {}
    hair_map = sp["hairColor"][hair_color % len(sp["hairColor"])] if sp.get("hairColor") else body_map
    if sp.get("altOptionAsHairColor"):
        hair_map = body_map
    base = "humanoid/%s/" % race
    g = gender
    hair_group = bc.get("hairGroup", "hair")
    layers = []

    def part(rel, name, cmap):
        im = frame(rel, name)
        return recolor(im, cmap) if cmap else im

    def armour(rel, name="idle.1"):
        im = frame(rel, name)
        return hue(im, armor_hue) if armor_hue else im

    layers.append(part(base + "backarm.png", "idle.1", body_map))
    if chest:
        layers.append(armour("items/armors/%s/bsleeve.png" % chest))
    layers.append(part(base + "%sbody.png" % g, "idle.1", body_map))
    if legs:
        layers.append(armour("items/armors/%s/pants.png" % legs))
    if chest:
        try:
            layers.append(armour("items/armors/%s/chest%s.png" % (chest, g[0])))
        except FileNotFoundError:
            layers.append(armour("items/armors/%s/chest.png" % chest))
    layers.append(part(base + "%shead.png" % g, "normal", body_map))
    layers.append(part(base + "emote.png", emote, body_map))
    try:
        layers.append(part(base + "%s/%s.png" % (hair_group, hair), "normal", hair_map))
    except FileNotFoundError:
        pass
    layers.append(part(base + "frontarm.png", "idle.1", body_map))
    if chest:
        layers.append(armour("items/armors/%s/fsleeve.png" % chest))
    out = Image.new("RGBA", (43, 43))
    for l in layers:
        out.alpha_composite(l)
    return out.transpose(Image.FLIP_LEFT_RIGHT) if facing < 0 else out


def bust(fig, k=1.5, w=27, h=26):
    """Portrait crop like the bounty poster portraitContainer (scale 1.5)."""
    big = scaled(fig, k)
    cx = big.size[0] // 2
    return big.crop((cx - w // 2 - 1, int(7 * k), cx - w // 2 - 1 + w, int(7 * k) + h))


# ----------------------------------------------------------------- objects --
def object_sprite(objfile):
    """First orientation image of an object (frame 1) and its imagePosition."""
    cfg = jload(objfile)
    d = os.path.dirname(objfile)
    ori = cfg["orientations"][0]
    spec = ori.get("image") or ori.get("dualImage") or ori.get("leftImage") or ori["imageLayers"][0]["image"]
    file, _, fname = spec.partition(":")
    fname = fname.replace("<color>", "default").replace("<frame>", "0").replace("<key>", "default")
    rel = file if file.startswith("/") else d + "/" + file
    try:
        im = frame(rel, fname or None)
    except Exception:
        im = img(rel)
    if "imageLayers" in ori and len(ori["imageLayers"]) > 1:
        im = im.copy()
        for layer in ori["imageLayers"][1:]:
            f2, _, n2 = layer["image"].partition(":")
            r2 = f2 if f2.startswith("/") else d + "/" + f2
            try:
                im.alpha_composite(frame(r2, (n2.replace("<color>", "default").replace("<frame>", "0")) or None))
            except Exception:
                pass
    return im, ori.get("imagePosition", [0, 0])


def find_object(name):
    for root, _, files in os.walk(os.path.join(ASSETS, "objects")):
        if name + ".object" in files:
            return os.path.relpath(os.path.join(root, name + ".object"), ASSETS).replace("\\", "/")
    raise FileNotFoundError(name)


def place_object(shot, objfile, ground_x, ground_y, flip=False):
    """Place an object whose anchor tile's bottom-left corner is at (ground_x, ground_y)."""
    im, (ix, iy) = object_sprite(objfile)
    if flip:
        im = im.transpose(Image.FLIP_LEFT_RIGHT)
    shot.paste(im, ground_x + ix, ground_y - iy - im.size[1])


def place_figure(shot, fig, foot_x, foot_y):
    """Humanoid 43x43 frame: feet 1 px above the frame bottom row ~ y+40."""
    shot.paste(fig, foot_x - 21, foot_y - 40)


# ------------------------------------------------------------- backgrounds --
def starfield():
    bg = Image.new("RGBA", (W, H), (4, 5, 12, 255))
    sp = img("parallax/images/space/base/1.png")
    bg.alpha_composite(sp.crop((120, 0, 120 + W, min(H, sp.size[1]))), (0, 0))
    st = img("parallax/images/stars/base/1.png")
    bg.alpha_composite(st.crop((0, 0, W, H)))
    return bg


def light_glow(base, lights, top, bottom, strength=0.55):
    """Cheap stand-in for the engine light map: warm additive pools."""
    L = Image.new("L", base.size, 0)
    d = ImageDraw.Draw(L)
    for x, y, r in lights:
        d.ellipse([x - r, y - r * 0.8, x + r, y + r * 0.8], fill=int(255 * strength))
    L = L.filter(ImageFilter.GaussianBlur(28))
    mask = Image.new("L", base.size, 0)
    ImageDraw.Draw(mask).rectangle([0, top, W, bottom], fill=255)
    L = Image.composite(L, Image.new("L", base.size, 0), mask)
    warm = Image.new("RGBA", base.size, (255, 214, 160, 255))
    return Image.composite(warm, base, L.point(lambda v: v // 3))


def ship_scene(cam=130, with_terminal=True):
    """Player's human T4 ship (real background overlay + real ship objects)."""
    shot = Shot(starfield())
    ship = img("ships/human/humanT4.png").copy()
    ship.alpha_composite(img("ships/human/humanT4lit.png"))
    sx, sy = -cam, 62
    shot.paste(ship, sx, sy)
    # objects from the ship block image: overlay sits at block (7, 11.5) tiles
    blocks = img("ships/human/humanT4blocks.png")
    bh = blocks.size[1]
    ox, oy = sx - 7 * 8, sy - (bh * 8 - int(11.5 * 8) - ship.size[1])
    key = {}
    for e in jload("ships/human/blockKey.config")["blockKey"]:
        if "object" in e:
            key[tuple(e["value"])] = e
    floor_y = None
    for by in range(bh):
        for bx in range(blocks.size[0]):
            e = key.get(blocks.getpixel((bx, by)))
            if not e or "booster" in e["object"] or e["object"] == "invisiblelight":
                continue
            gx, gy = ox + bx * 8, oy + (by + 1) * 8
            try:
                place_object(shot, find_object(e["object"]), gx, gy, flip=e.get("objectDirection") == "left")
            except Exception as ex:  # an odd object must not kill the mockup
                print("skip object", e["object"], ex)
            if e["object"] == "humanteleporter":
                floor_y = gy
    shot.floor = floor_y
    shot.base = light_glow(shot.base, [(ox + x * 8, oy + 18 * 8 + 10, 60) for x in (23, 30, 37, 44)] +
                           [(ox + 64 * 8, oy + 22 * 8, 50), (ox + 92 * 8, oy + 24 * 8, 60)],
                           sy + 20, sy + 180)
    if with_terminal:
        place_object(shot, "objects/sb2_market/sb2_market.object", ox + 49 * 8, floor_y)
    return shot


# --------------------------------------------------------------------- HUD --
def item_icon(rel):
    im = img(rel)
    if im.size[0] > 16 or im.size[1] > 16:
        im = frame(rel)
    return im


def tinted(rel, col):
    """Bars like energybar.png are white art tinted at runtime (energyBarColor)."""
    im = img(rel)
    r, g, b, a = im.split()
    out = Image.merge("RGBA", [c.point(lambda v, k=k: v * k // 255) for c, k in zip((r, g, b), col)] + [a])
    return out


def bar(shot, x, y, frac, col=None, art="interface/energybar.png"):
    shot.paste(img("interface/emptybar.png"), x, y)
    im = tinted(art, col) if col else img(art)
    shot.paste(im.crop((0, 0, int(60 * frac), 8)), x, y)


def hud(shot, name="Gamma", hp=0.82, en=0.64, food=0.7, chat=None, selected=0, chat_bottom=H - 8):
    # party bar (top left)
    shot.paste(img("interface/party/playerbar.png"), 0, 0)
    me = humanoid("human", "male", "male3", 2, 3, chest="human/human-tier3", legs="human/human-tier3")
    shot.paste(bust(me, 1.5, 22, 22), 4, 5)
    shot.paste(img("interface/party/playerbar_overportrait.png"), 0, 0)
    bar(shot, 30, 14, hp, art="interface/healthbar.png")
    bar(shot, 30, 22, en, (0x48, 0xEE, 0x3C))
    shot.paste(img("interface/emptybarfood.png"), 30, 30)
    shot.paste(img("interface/foodbar.png").crop((0, 0, int(40 * food), 4)), 30, 30)
    shot.text(33, 4, name, WHITE)
    # action bar (top centre)
    ax = (W - 362) // 2
    shot.paste(img("interface/actionbar/actionbarbg.png"), ax, 0)
    slots = [14, 31, 57, 74, 100, 117, 227, 244, 270, 287, 313, 330]
    icons = ["items/active/weapons/novakid/durasteelassaultrifle.png", None,
             "items/generic/other/medkiticon.png", "items/generic/other/bandage.png",
             "items/tools/flashlight.png", None, "items/generic/shop/cannedfood.png", None,
             "items/generic/crafting/titaniumbar.png", None, None, None]
    for sx_, ic in zip(slots, icons):
        if ic:
            shot.paste(img("interface/actionbar/actionbarcover.png"), ax + sx_, 4)
            icon = item_icon(ic)
            if icon.size[0] > 16:
                icon = icon.resize((16, max(1, int(icon.size[1] * 16 / icon.size[0]))), Image.NEAREST)
            shot.paste(icon, ax + sx_ + 1 + (16 - icon.size[0]) // 2, 5 + (16 - icon.size[1]) // 2)
    shot.paste(img("interface/actionbar/selectedslot-custom.png"), ax + slots[selected * 2] - 1, 2)
    # main bar (top right)
    for i, rel in enumerate(("quest", "inventory", "craftingbutton", "codex", "collections", "mmupgrade",
                             "deploy", "beamdown")):
        p = "interface/%s.png" % rel
        im = frame(p, "base") if rel in ("collections", "mmupgrade") else img(p)
        shot.paste(im, W - 22, 7 + i * 20)
    if chat:
        y = chat_bottom - 10 * len(chat)
        for prefix, line, col in chat:
            x = shot.text(5, y, prefix, ORANGE) + 5
            shot.text(x + 3, y, line, col)
            y += 10


def cursor(shot, x, y):
    shot.paste(frame("cursors/cursors.png", "pointer"), x - 2, y)


# ------------------------------------------------------------------ output --
def save(shot, name):
    os.makedirs(OUT, exist_ok=True)
    big = shot.render()
    big.convert("RGB").save(os.path.join(OUT, name + ".png"))
    shot.render_native().convert("RGB").save(os.path.join(OUT, name + "_native.png"))
    return big


# ------------------------------------------------------------ GUI pieces --
def pane_title(shot, x, y, icon, title, sub=""):
    """Window title the way Pane draws it: icon left, title + subtitle (paneTitleOffset)."""
    if icon is not None:
        shot.paste(icon, x + 3 + (22 - icon.size[0]) // 2, y + 1 + (22 - icon.size[1]) // 2)
    shot.text(x + 29, y + 4, title, WHITE)
    if sub:
        shot.text(x + 29, y + 14, sub, SUB)


def close_x(shot, x, y):
    shot.paste(img("interface/x.png"), x, y)


def button(shot, x, y, w, caption, kind="button", col=WHITE):
    """Vanilla 54x14 button art, 3-slice stretched to width w."""
    art = img("interface/%s.png" % kind) if "/" not in kind else img(kind)
    im = art if w == art.size[0] else stretch(art, w, art.size[1], 3, 3, 3, 3)
    shot.paste(im, x, y)
    shot.text(x + w / 2, y + 4, caption, col, anchor="m")


def sb2_button(shot, x, y, w, caption, state="", col=WHITE):
    """Our terminal button art (sb2_btn*.png), stretched to width w."""
    art = img("objects/sb2_market/sb2_btn%s.png" % state)
    shot.paste(stretch(art, w, 14, 3, 3, 3, 3), x, y)
    shot.text(x + w / 2, y + 4, caption, col, anchor="m")


def vscroll(shot, x, y, h, pos=0.0, frac=0.4):
    """Vanilla vertical scroll bar (interface/scrollarea)."""
    shot.paste(img("interface/scrollarea/varrow-backward.png"), x, y)
    shot.paste(img("interface/scrollarea/vbg-top.png"), x, y + 6)
    for yy in range(y + 10, y + h - 10, 4):
        shot.paste(img("interface/scrollarea/vbg-mid.png"), x, yy)
    shot.paste(img("interface/scrollarea/vbg-bottom.png"), x, y + h - 10)
    shot.paste(img("interface/scrollarea/varrow-forward.png"), x, y + h - 6)
    track = h - 12
    th = max(9, int(track * frac))
    ty = y + 6 + int((track - th) * pos)
    shot.paste(img("interface/scrollarea/vthumb-begin.png"), x, ty)
    for yy in range(ty + 3, ty + th - 3, 3):
        shot.paste(img("interface/scrollarea/vthumb-inner.png"), x, yy)
    shot.paste(img("interface/scrollarea/vthumb-end.png"), x, ty + th - 3)


def bullet(shot, x, y, col):
    shot.rect(x, y + 2, 3, 3, fill=col)


def hline(shot, x, y, w, col=(70, 66, 92, 255)):
    shot.rect(x, y, w, 1, fill=col)


# ----------------------------------------------------------- bounty board --
def poster(shot, x, y, color, major, name, figure, capture=None, title_img=1, title_text=None,
           art=None, name_col=None):
    """One bounty board poster laid out from bountyboardgui.config posterTypes."""
    h = 93 if major else 77
    base = art or img("interface/scripted/bountyboard/poster_%s_%s.png" % ("large" if major else "small", color))
    shot.paste(base, x, y)
    tag = tuple(int(color[i:i + 2], 16) for i in (0, 2, 4)) if name_col is None else name_col
    if title_text:
        size = next(k for k in (12, 11, 10, 9, 8) if tw(title_text, k) <= 60)
        shot.text(x + 32, y + 9 - size * 0.4, title_text, NAVY, size=size, anchor="m")
    else:
        shot.paste(img("interface/scripted/bountyboard/title_%d.png" % title_img), x, y + 1)
    top = 37 if major else 24
    shot.paste(img("interface/scripted/bountyboard/portrait_bg.png"), x + 20, y + top)
    shot.paste(bust(figure), x + 20, y + top)
    if major and capture:
        shot.text(x + 33, y + 22, capture, tag, anchor="m")
    ny = y + (67 if major else 59)
    for line in wrap(name, 58):
        shot.text(x + 33, ny, line, tag, anchor="m")
        ny += 9


BB = "interface/scripted/bountyboard/"


def draw_board(shot, special, gang="Lebka"):
    """Vanilla bounty board window (bountyboardgui.config) with five vanilla posters;
    special(shot, x, y) draws the SB2 contract poster in the top-right slot."""
    px, py = 4, 33
    PH = 313

    def gy(gui_y, h):
        return py + PH - gui_y - h

    shot.paste(img(BB + "header.png"), px, py)
    shot.paste(img(BB + "body.png"), px, py + 25)
    shot.paste(img(BB + "footer.png"), px, py + 25 + 266)
    pane_title(shot, px, py, img(BB + "bountyboardicon.png"), "Nástěnka odměn", "Nejhledanější v galaxii")
    close_x(shot, px + 324, gy(293, 11))
    # rank progress
    shot.paste(img(BB + "bar_underlay.png"), px + 24, gy(264, 18))
    shot.paste(img(BB + "bar_overlay.png").crop((0, 0, int(303 * 0.43), 18)), px + 24, gy(264, 18))
    shot.paste(img(BB + "rank3.png"), px + 8, gy(263, 23))
    shot.text(px + 168, py + PH - 273 - 3, "Detektiv   330 / 760", WHITE, anchor="m")
    # assignment
    shot.paste(img(BB + "gangbar.png"), px + 22, gy(251, 14))
    x = px + 172 - tw("Vyšetři gang %s poblíž Fenrir hub" % gang) / 2
    shot.runs(x, py + PH - 258 - 3, [("Vyšetři gang ", WHITE), (gang, (255, 255, 0)), (" poblíž ", WHITE),
                                     ("Fenrir hub", (0, 255, 255))])
    # posters on the 3x2 board grid (boardLayout rect [3, 23, 333, 252])
    def slot(i, j, major):
        sw, sh = 67, 93 if major else 77
        cx, cy = 330 * (i - 0.5) / 3, 229 * (j - 0.5) / 2
        gx, gyy = int(cx - sw / 2), int(cy - sh / 2)
        return px + 3 + gx, py + PH - (23 + gyy) - sh

    thug = humanoid("human", "male", "male12", 1, 6, chest="human/human-tier2", legs="human/human-tier2")
    thief = humanoid("floran", "male", "1", 2, 2)
    avian = humanoid("avian", "female", "1", 3, 3)
    glitch = humanoid("glitch", "male", "1", 1, 1)
    novakid = humanoid("human", "female", "fem9", 5, 2, chest="human/human-tier1", legs="human/human-tier1")
    poster(shot, *slot(1, 2, True), "FBBC64", True, "Durn " + gang.split()[-1], thug, "CENNÝ CÍL", title_img=3)
    poster(shot, *slot(2, 2, False), "7CBAF4", False, "Kruk", thief, title_img=5)
    fx, fy = slot(3, 2, True)
    shot.rect(fx - 2, fy - 2, 71, 97, outline=(255, 214, 92, 255))
    special(shot, fx, fy)
    poster(shot, *slot(1, 1, False), "BCE68A", False, "Sela Vorn", avian, title_img=8)
    poster(shot, *slot(2, 1, False), "F77EC8", False, "Bzz-7", glitch, title_img=2)
    poster(shot, *slot(3, 1, False), "FBBC65", False, "Jeb Sloan", novakid, title_img=13)
    return (fx, fy), slot(1, 2, True)


def popup_pane(shot, qx, qy, qw, qh, icon, title, sub):
    """Vanilla popup art (header/body/footer) 9-slice stretched to qw x qh."""
    shot.paste(stretch(img("interface/popup/header.png"), qw, 26, 12, 4, 12, 4), qx, qy)
    shot.paste(stretch(img("interface/popup/body.png"), qw, qh - 49, 12, 2, 12, 2), qx, qy + 26)
    shot.paste(stretch(img("interface/popup/footer.png"), qw, 23, 12, 4, 12, 6), qx, qy + qh - 23)
    pane_title(shot, qx, qy, icon, title, sub)
    close_x(shot, qx + qw - 22, qy + 7)


def scene_bounty_board():
    shot = ship_scene(cam=150, with_terminal=False)
    hud(shot)
    captain = humanoid("apex", "male", "1", 1, 1, chest="apex/apexofficer", legs="apex/apexofficer")

    def special(shot, fx, fy):
        # SB2 faction contract: large poster recoloured to Peacekeeper red, text title instead of WANTED
        red = recolor(img(BB + "poster_large_F77EC8.png"), {"f77ec8": "e8564a", "7cbaf4": "f6c45a"})
        poster(shot, fx, fy, "F77EC8", True, "Kapitán blokády", captain, "FRAKČNÍ", title_text="ZAKÁZKA",
               art=red, name_col=(246, 196, 90))

    (fx, fy), (vx, vy) = draw_board(shot, special)
    shot.mark(1, fx + 78, fy + 30)
    shot.mark(2, vx - 10, vy + 30)

    # --- SB2 side panel in vanilla popup art: "Dopad na galaxii"
    qx, qy, qw, qh = 356, 33, 258, 238
    shot.paste(stretch(img("interface/popup/header.png"), qw, 26, 12, 4, 12, 4), qx, qy)
    shot.paste(stretch(img("interface/popup/body.png"), qw, qh - 49, 12, 2, 12, 2), qx, qy + 26)
    shot.paste(stretch(img("interface/popup/footer.png"), qw, 23, 12, 4, 12, 6), qx, qy + qh - 23)
    pane_title(shot, qx, qy, img("interface/quests/quest.png"), "Frakční zakázka", "Peacekeepers  ·  hodnost 3")
    close_x(shot, qx + qw - 22, qy + 7)
    ix = qx + 12
    y = qy + 34
    big = scaled(captain, 2).crop((22, 12, 22 + 38, 12 + 36))
    shot.paste(stretch(img(BB + "portrait_bg.png"), 40, 38, 3, 3, 3, 3), ix, y)
    shot.paste(big, ix + 1, y + 1)
    tx = ix + 48
    shot.text(tx, y + 1, "KAPITÁN BLOKÁDY", GOLD)
    shot.text(tx, y + 12, "Apex  ·  velitel blokády", SUB)
    shot.text(tx, y + 22, "Fenrir hub, orbita", WHITE)
    shot.text(tx, y + 32, "od dne 157 (blokáda 2. den)", SUB)
    y += 46
    shot.text(ix, y, "ODMĚNA:", TEAL)
    shot.paste(img("interface/merchant/pixels.png"), ix + 50, y + 1)
    shot.runs(ix + 63, y, [("1 200", WHITE), ("   +40 bodů hodnosti", SUB)])
    y += 13
    hline(shot, ix, y, qw - 32)
    y += 6
    shot.text(ix, y, "DOPAD NA GALAXII", TEAL)
    shot.mark(3, qx + qw - 30, y + 3)
    y += 13
    for s_, col in (("-50 % síla blokády za každý úlovek", TEAL),
                    ("2 úlovky = konec blokády Fenrir hubu", TEAL),
                    ("jídlo -30 % ve Fenrir systému", GREEN),
                    ("vliv Apex v systému -0,03", RED),
                    ("stanice 5 dní v klidu", WHITE)):
        bullet(shot, ix + 2, y, col)
        shot.text(ix + 10, y, s_, col)
        y += 11
    y += 3
    hline(shot, ix, y, qw - 32)
    y += 6
    shot.text(ix, y, "PROČ VZNIKLA", TEAL)
    shot.mark(4, qx + qw - 30, y + 3)
    y += 12
    y = shot.para(ix, y, "Apex zablokoval Fenrir hub (den 157). Zakázka zmizí, když blokáda skončí sama.",
                  qw - 30, SUB)
    by = qy + qh - 23 + 2
    button(shot, qx + qw // 2 - 60, by, 54, "Odmítnout", "interface/popup/declineup.png")
    button(shot, qx + qw // 2 + 6, by, 54, "Přijmout", "interface/popup/acceptup.png")
    cursor(shot, fx + 44, fy + 52)
    return shot


# --------------------------------------------------------- sb2 terminal --
TABS = ["TRH", "FRAKCE", "KONVOJE", "DENÍK"]


def terminal(shot, x, y, station, day, active):
    """Our sb2_market pane (488x300, sb2_market_bg.png) with a tab strip."""
    shot.paste(img("objects/sb2_market/sb2_market_bg.png"), x, y)
    shot.paste(img("objects/sb2_market/sb2_market_icon.png"), x + 5, y + 3)
    w = shot.text(x + 26, y + 8, "SB2 Market", WHITE)
    shot.text(x + 26 + w + 8, y + 8, "%s  ·  den %d" % (station, day), SUB)
    close_x(shot, x + 488 - 16, y + 6)
    tx = x + 8
    for t in TABS:
        on = t == active
        art = img("interface/merchant/%s.png" % ("tabselected" if on else "tabbase"))
        tw_ = max(56, tw(t) + 16)
        shot.paste(stretch(art, tw_, 12, 4, 3, 4, 3), tx, y + 27)
        shot.text(tx + tw_ / 2, y + 30, t, WHITE if on else SUB, anchor="m")
        tx += tw_ + 2
    hline(shot, x + 6, y + 39, 476, (88, 96, 128, 255))


def row_bg(w, h, selected=False):
    name = "sb2_row_tall" if h > 13 else "sb2_row"
    art = img("objects/sb2_market/%s%s.png" % (name, "_selected" if selected else ""))
    return stretch(art, w, h, 3, 3, 3, 3)


SEV = {1: (110, 110, 126), 2: GOLD, 3: RED}


def scene_event_log():
    shot = ship_scene(cam=40)
    me = humanoid("human", "male", "male3", 2, 3, chest="human/human-tier3", legs="human/human-tier3")
    place_figure(shot, me, 370, shot.floor)
    hud(shot)
    x, y = 76, 36
    terminal(shot, x, y, "Apex refinery 02", 157, "DENÍK")
    shot.mark(1, x + 8 + 3 * 58 + 50, y + 28)
    # filter row
    fx = x + 8
    for cap, st in (("vše", "_press"), ("trh", ""), ("frakce", ""), ("bounty", ""), ("konvoje: skryté", "")):
        w = max(40, tw(cap) + 14)
        sb2_button(shot, fx, y + 45, w, cap, st, WHITE if st else SUB)
        fx += w + 3
    shot.mark(2, fx + 8, y + 52)
    sb2_button(shot, x + 488 - 8 - 112, y + 45, 112, "Skrýt deník: NE")
    shot.mark(6, x + 488 - 16, y + 46)
    # event list
    me_icon = bust(me, 1, 16, 16)
    ev = [(157, 3, "BLOKÁDA", "Apex uzavřel Fenrir hub", "objects/generic/flagapex/flagapexicon.png"),
          (157, 2, "KONVOJ", "Konvoj Floran zdržen blokádou (+2 dny)", "objects/outpost/outpostcargocrate/icon.png"),
          (156, 1, "CENA", "Cenový šok: Konzervy +34 %", "items/generic/shop/cannedfood.png"),
          (155, 2, "FRAKCE", "Apex: agrese 3/5", "interface/statuses/rage.png"),
          (154, 2, "TRH", "Nedostatek jídla na Fenrir hubu", "interface/statuses/hungry.png"),
          (153, 2, "HRÁČ", "Gamma vykoupil 40x Konzervy", me_icon),
          (152, 1, "STANICE", "Nová stanice: Terramart 01", "objects/sb2_market/sb2_market_icon.png"),
          (151, 3, "BOUNTY", "Kapitán blokády dopaden (Gamma)", "items/augments/back/peacekeeperaugment.png")]
    lx, ly, lw = x + 8, y + 64, 280
    for i, (day, sev, cat, s_, ic) in enumerate(ev):
        ry = ly + i * 25
        shot.paste(row_bg(lw, 24, i == 0), lx, ry)
        shot.rect(lx + 1, ry + 1, 2, 22, fill=SEV[sev] + (255,))
        icon = ic if isinstance(ic, Image.Image) else img(ic)
        shot.paste(icon, lx + 7 + (16 - icon.size[0]) // 2, ry + 4 + (16 - icon.size[1]) // 2)
        shot.runs(lx + 28, ry + 3, [("den %d  " % day, DIM), (cat, SEV[sev] if sev > 1 else SUB)])
        shot.text(lx + 28, ry + 13, s_, WHITE)
    vscroll(shot, lx + lw + 2, ly, 199, 0.0, 0.35)
    shot.mark(3, lx - 6, ly + 12)
    # cause chain
    rx, rw = x + 302, 178
    shot.text(rx, y + 64, "PROČ SE TO STALO", TEAL)
    chain = [("den 157", "Blokáda Fenrir hubu", RED),
             ("den 155", "Apex agrese 3/5", GOLD),
             ("den 154", "Nedostatek jídla (0,29)", GOLD),
             ("den 153", "Gamma vykoupil 40x Konzervy", WHITE)]
    cy = y + 78
    for k, (d_, t_, col) in enumerate(chain):
        nx = rx + 2 + k * 8
        shot.paste(row_bg(rw - k * 8, 22, k == 0), nx, cy)
        shot.rect(nx + 1, cy + 1, 2, 20, fill=col + (255,))
        shot.text(nx + 7, cy + 3, d_, DIM)
        shot.text(nx + 7, cy + 12, t_, col)
        if k < len(chain) - 1:
            shot.rect(nx + 4, cy + 22, 1, 4, fill=(120, 128, 160, 255))
            shot.rect(nx + 4, cy + 25, 8, 1, fill=(120, 128, 160, 255))
        cy += 26
    shot.mark(4, rx + rw - 8, y + 80)
    cy += 4
    shot.runs(rx, cy, [("Dopad: ", TEAL), ("+30 % jídlo, léky", RED)])
    shot.text(rx, cy + 10, "ve Fenrir systému (12 dní)", WHITE)
    shot.runs(rx, cy + 24, [("Konec: ", TEAL), ("2 úlovky kapitána", WHITE)])
    shot.text(rx, cy + 34, "nebo den 171 (mír, pravidlo R1)", SUB)
    shot.mark(5, rx + rw - 8, cy + 2)
    sb2_button(shot, rx, y + 250, 86, "Ukázat na mapě")
    sb2_button(shot, rx + 92, y + 250, 86, "Export (F9)")
    shot.mark(7, rx + 186, y + 240)
    shot.runs(x + 10, y + 276, [("Kronika: ", SUB), ("1 042 událostí", WHITE), ("   trvale: ", SUB), ("63", WHITE),
                                ("   úložiště: ", SUB), ("0,4 / 4 MB", WHITE),
                                ("   konvoje skryté filtrem (denní souhrn)", MUTE)])
    cursor(shot, lx + 150, ly + 12)
    return shot


def scene_convoys():
    shot = ship_scene(cam=40)
    me = humanoid("human", "male", "male3", 2, 3, chest="human/human-tier3", legs="human/human-tier3")
    place_figure(shot, me, 370, shot.floor)
    hud(shot)
    x, y = 76, 36
    terminal(shot, x, y, "Terramart 01", 162, "KONVOJE")
    shot.runs(x + 10, y + 47, [("Vyváží: ", SUB), ("jídlo, kovy", WHITE), ("  (přidělil hostitel)", MUTE),
                               ("      Dováží: ", SUB), ("ruda, léky", WHITE)])
    shot.mark(1, x + 262, y + 50)
    cols = [("konvoj", 0), ("odkud -> kam", 62), ("náklad", 214), ("stav", 330), ("dorazí", 404)]
    for c, cx in cols:
        shot.text(x + 12 + cx, y + 62, c, TEAL)
    FL = {"apex": "objects/generic/flagapex/flagapexicon.png", "floran": "objects/generic/flagfloran/flagfloranicon.png",
          "human": "objects/generic/flaghuman/flaghumanicon.png"}
    ORE = "items/generic/crafting/titaniumore.png"
    BAR = "items/generic/crafting/titaniumbar.png"
    FOOD = "items/generic/shop/cannedfood.png"
    MED = "items/generic/other/medkiticon.png"
    rows = [("apex", "#a31f", "Apex refinery 02 -> zde", [(ORE, 40), (BAR, 12)], "na cestě", "den 163", WHITE),
            ("human", "#7c02", "zde -> Floran grove 04", [(FOOD, 60)], "na cestě", "den 164", WHITE),
            ("floran", "#51e9", "Floran grove 04 -> zde", [(MED, 8)], "zdržen", "blokáda +2", RED),
            ("apex", "#0d44", "Apex refinery 02 -> zde", [(ORE, 35)], "doručen", "den 160", GREEN),
            ("human", "#33b1", "zde -> Apex refinery 02", [(FOOD, 45)], "doručen", "den 159", GREEN)]
    ly = y + 74
    for i, (fac, cid, route, cargo, st, eta, col) in enumerate(rows):
        ry = ly + i * 25
        shot.paste(row_bg(456, 24, i == 2), x + 8, ry)
        shot.paste(img(FL[fac]), x + 12, ry + 4)
        shot.text(x + 32, ry + 9, cid, MUTE)
        shot.text(x + 74, ry + 9, route, WHITE)
        cx = x + 226
        for ic, n in cargo:
            shot.paste(item_icon(ic), cx, ry + 4)
            cx += 18 + shot.text(cx + 18, ry + 9, str(n), WHITE) + 6
        shot.text(x + 342, ry + 9, st, col)
        shot.text(x + 416, ry + 9, eta, col)
    vscroll(shot, x + 466, ly, 124, 0.0, 0.8)
    shot.mark(2, x + 482, ly + 12)
    shot.mark(3, x + 394, ly + 2 * 25 + 12)
    # price impact
    py_ = ly + 5 * 25 + 8
    shot.text(x + 10, py_, "DOPAD NA CENY ZDE", TEAL)
    shot.mark(4, x + 130, py_ + 2)
    imp = [("-12 %", ORE, "Titanová ruda", "Konvoj dorazil ze stanice Apex refinery 02 (den 160)", GREEN),
           ("+5 %", FOOD, "Konzervy", "Konvoj odjel do Floran grove 04 (den 161)", RED),
           ("+8 %", MED, "Lékárnička", "Konvoj zdržen blokádou Apex", RED)]
    for i, (pct, ic, name, why, col) in enumerate(imp):
        ry = py_ + 12 + i * 19
        shot.paste(row_bg(456, 18), x + 8, ry)
        shot.text(x + 40, ry + 6, pct, col, anchor="r")
        shot.paste(item_icon(ic), x + 46, ry + 1)
        shot.text(x + 66, ry + 6, name, WHITE)
        shot.text(x + 150, ry + 6, why, SUB)
    shot.text(x + 10, y + 284, "Konvoje vyjíždějí 1x za ekonomický den (30 min hraní), max 2 odjezdy za den, 40 aktivních.",
              MUTE)
    shot.mark(5, x + 470, y + 285)
    cursor(shot, x + 300, ly + 2 * 25 + 12)
    return shot


# --------------------------------------------------------------- planet --
def mat_blob(material, variant=0, hue=0):
    """12x12 'classic material template' piece: tile 8x8 plus 2 px overhang."""
    im = img("tiles/materials/%s.png" % material)
    return im.crop((variant * 16 + 2, hue * 24 + 10, variant * 16 + 14, hue * 24 + 22))


def fill_tiles(shot, material, tx0, ty0, tx1, ty1, hue=0, dark=1.0, top_mod=None):
    for ty in range(ty0, ty1):
        for tx in range(tx0, tx1):
            b = mat_blob(material, (tx * 7 + ty * 3) % 5, hue)
            if dark != 1.0:
                r, g, b_, a = b.split()
                b = Image.merge("RGBA", [c.point(lambda v: int(v * dark)) for c in (r, g, b_)] + [a])
            shot.paste(b, tx * 8 - 2, ty * 8 - 2)
    if top_mod:
        for tx in range(tx0, tx1):
            shot.paste(mat_blob(top_mod, (tx * 3) % 5, 0), tx * 8 - 2, ty0 * 8 - 4)


def sky(top, bottom, stars=True):
    bg = Image.new("RGBA", (W, H))
    d = ImageDraw.Draw(bg)
    for y in range(H):
        t = min(1.0, y / 260)
        d.line([0, y, W, y], fill=tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3)) + (255,))
    if stars:
        st = img("parallax/images/stars/base/1.png").crop((300, 0, 300 + W, H))
        st = Image.merge("RGBA", st.split()[:3] + (st.split()[3].point(lambda v: v // 3),))
        bg.alpha_composite(st)
    return bg


def turret(shot, gx, gy, flip=False):
    stand = frame("objects/wired/standingturret/turretstand.png", "bottom")
    gun = frame("objects/wired/standingturret/turretgun.png", "idle")
    im = Image.new("RGBA", (stand.size[0], max(stand.size[1], 12 + gun.size[1] + 2)))
    oy = im.size[1] - stand.size[1]
    im.alpha_composite(stand, (0, oy))
    im.alpha_composite(gun, (4, im.size[1] - 12 - gun.size[1]))
    if flip:
        im = im.transpose(Image.FLIP_LEFT_RIGHT)
    shot.paste(im, gx - 16, gy - im.size[1])


def colony(shot, ground, hx0=38, hx1=58):
    """Small player colony: darkwood house, doors, colony deed, lamps, dirt + grass ground."""
    gy = ground * 8

    fill_tiles(shot, "darkwood", hx0 + 1, ground - 7, hx1 - 1, ground, dark=0.55)
    fill_tiles(shot, "dirt", 0, ground, 80, 46, top_mod="grassy")
    fill_tiles(shot, "darkwood", hx0, ground - 8, hx1, ground - 7)
    fill_tiles(shot, "darkwood", hx0, ground - 7, hx0 + 1, ground - 3)
    fill_tiles(shot, "darkwood", hx1 - 1, ground - 7, hx1, ground - 3)
    for name, x in (("woodendoor", hx0 * 8 + 4), ("woodendoor", (hx1 - 1) * 8 + 4)):
        try:
            place_object(shot, find_object(name), x, gy)
        except Exception as ex:
            print("skip", name, ex)
    place_object(shot, find_object("colonydeed"), 48 * 8, gy - 4 * 8)
    for name, x in (("woodenlamp1", 41 * 8), ("woodenlamp1", 55 * 8)):
        try:
            place_object(shot, find_object(name), x, gy)
        except Exception as ex:
            print("skip", name, ex)
    return gy


def scene_raid():
    shot = Shot(sky((40, 30, 70), (214, 120, 92)))
    fb = img("parallax/images/forestback/base/1.png")
    shot.paste(fb.crop((60, 30, 60 + W, 600)), 0, 96)
    ground = 40  # tile row of the surface (y = 320)
    gy = colony(shot, ground)
    for name, x in (("flaghuman", 64 * 8), ("metalbarrel1", 61 * 8)):
        place_object(shot, find_object(name), x, gy)
    turret(shot, 35 * 8, gy, flip=True)
    turret(shot, 68 * 8, gy)
    turret(shot, 74 * 8, gy)
    tenant = humanoid("floran", "female", "1", 2, 2)
    me = humanoid("human", "male", "male3", 2, 3, chest="human/human-tier3", legs="human/human-tier3", facing=-1)
    guard = humanoid("human", "female", "fem5", 3, 5, chest="human/human-tier2", legs="human/human-tier2")
    place_figure(shot, tenant, 45 * 8, gy)
    place_figure(shot, me, 52 * 8, gy)
    place_figure(shot, guard, 71 * 8, gy)
    shot.base = light_glow(shot.base, [(41 * 8, gy - 30, 40), (55 * 8, gy - 30, 40)], gy - 70, gy)
    hud(shot, chat=[("[SB2]", "Varování: Apex chystá nájezd na kolonii Gamma Base", (255, 150, 140)),
                    ("[SB2]", "Příčina: zničený konvoj Apex (den 160)", WHITE)])
    # radio message (vanilla, bottom-left, offset [5, 86])
    rx, ry = 5, H - 86 - 60
    shot.paste(img("interface/radiomessage/background.png"), rx, ry)
    shot.paste(frame("ai/portraits/humanportrait.png", "talk.0"), rx - 4, ry - 4)
    shot.para(rx + 61, ry + 7, "Kapitáne, zachytila jsem komunikaci Apexu: za 2 dny udeří na Gamma Base. "
              "Prý odplata za jejich konvoj.", 218, WHITE)
    shot.mark(1, rx + 150, ry - 8)
    # defence pane in vanilla popup art
    qx, qy, qw, qh = 318, 34, 290, 222
    shot.paste(stretch(img("interface/popup/header.png"), qw, 26, 12, 4, 12, 4), qx, qy)
    shot.paste(stretch(img("interface/popup/body.png"), qw, qh - 49, 12, 2, 12, 2), qx, qy + 26)
    shot.paste(stretch(img("interface/popup/footer.png"), qw, 23, 12, 4, 12, 6), qx, qy + qh - 23)
    pane_title(shot, qx, qy, img("interface/popup/warning.png"), "NÁJEZD APEX ZA 2 DNY",
               "Gamma Base  ·  síla 3/5  ·  nápad v2.0+")
    close_x(shot, qx + qw - 22, qy + 7)
    shot.mark(2, qx + 140, qy + 5)
    ix, y = qx + 12, qy + 34
    shot.text(ix, y, "PROČ", TEAL)
    y += 11
    for s_, col in (("den 160  Gamma zničil konvoj Apex", WHITE),
                    ("den 158  válka Apex - Floran, Gamma pomohl Floranům", WHITE),
                    ("vztah Apex k tobě: nepřátelský (-0,62)", RED)):
        shot.text(ix, y, s_, col)
        y += 10
    shot.mark(3, qx + qw - 26, y - 22)
    y += 4
    hline(shot, ix, y, qw - 34)
    y += 6
    top = y
    shot.text(ix, y, "ÚTOČNÍCI (odhad)", TEAL)
    y += 11
    for s_, v in (("vojáci Apex", "8-10"), ("těžký mech", "1"), ("velitel", "Major Kruul")):
        shot.text(ix, y, s_, WHITE)
        shot.text(ix + 118, y, v, GOLD, anchor="r")
        y += 10
    cap = humanoid("apex", "male", "1", 1, 1, chest="apex/apexofficer", legs="apex/apexofficer")
    shot.paste(img("interface/scripted/bountyboard/portrait_bg.png"), ix + 2, y + 2)
    shot.paste(bust(cap), ix + 2, y + 2)
    shot.text(ix + 34, y + 6, "boss, kořist", SUB)
    shot.text(ix + 34, y + 16, "při výhře", SUB)
    dx = ix + 136
    y = top
    shot.text(dx, y, "TVOJE OBRANA", TEAL)
    y += 12
    for s_, n, fr, col in (("turrety", 3, 0.6, (0x48, 0xEE, 0x3C)), ("stráže", 2, 0.4, (0x48, 0xEE, 0x3C)),
                           ("hradby", 1, 0.3, (255, 200, 70)), ("co-op", 3, 1.0, (90, 220, 230))):
        shot.text(dx, y, s_, WHITE)
        bar(shot, dx + 44, y, fr, col)
        shot.text(dx + 120, y, str(n), WHITE, anchor="r")
        y += 12
    shot.mark(4, dx + 126, top + 2)
    y = top + 74
    hline(shot, ix, y, qw - 34)
    y += 6
    shot.runs(ix, y, [("Šance na obranu: ", WHITE), ("64 %", GOLD)])
    shot.mark(5, ix + 110, y + 2)
    y += 12
    shot.runs(ix, y, [("Výhra: ", GREEN), ("vliv Apex -0,05, kořist velitele, 10 dní klid", WHITE)])
    y += 10
    shot.runs(ix, y, [("Prohra: ", RED), ("ztráta zásob, ceny v kolonii +20 % (5 dní)", WHITE)])
    by = qy + qh - 21
    bw = 80
    button(shot, qx + 16, by, bw, "Připravit", "buttonactive")
    button(shot, qx + 16 + bw + 6, by, bw + 8, "Výkupné 2 000", "button")
    button(shot, qx + 16 + 2 * bw + 20, by, bw, "Spojenci", "button")
    shot.mark(6, qx + qw, by + 7)
    cursor(shot, qx + 88, by + 9)
    return shot


# ---------------------------------------------------- sheet 2: bosses, raids --
def check(shot, x, y, ok=True):
    """Tiny pixel check / cross mark (hobo has no check glyph)."""
    col = GREEN if ok else RED
    pts = [(0, 3), (1, 4), (2, 5), (3, 4), (4, 3), (5, 2), (6, 1)] if ok else \
          [(0, 0), (1, 1), (2, 2), (3, 3), (4, 4), (4, 0), (3, 1), (1, 3), (0, 4)]
    for px_, py_ in pts:
        shot.rect(x + px_, y + py_, 1, 2 if ok else 1, fill=col + (255,))


def planet(sky_top, sky_bottom, stars=False, fb_x=60, fb_y=96):
    shot = Shot(sky(sky_top, sky_bottom, stars))
    fb = img("parallax/images/forestback/base/1.png")
    shot.paste(fb.crop((fb_x, 30, fb_x + W, 600)), 0, fb_y)
    return shot


def trimmed(im):
    return im.crop(im.getbbox())


def confirmation_pane(shot, qx, qy, qw, qh, icon, title, sub):
    """Vanilla confirmation dialog art (interface/confirmation), stretched."""
    shot.paste(stretch(img("interface/confirmation/header.png"), qw, 26, 12, 4, 12, 4), qx, qy)
    shot.paste(stretch(img("interface/confirmation/body.png"), qw, qh - 61, 12, 2, 12, 2), qx, qy + 26)
    shot.paste(stretch(img("interface/confirmation/footer.png"), qw, 35, 12, 4, 12, 8), qx, qy + qh - 35)
    pane_title(shot, qx, qy, icon, title, sub)
    close_x(shot, qx + qw - 22, qy + 7)


def coop_party(shot, gy, xs):
    figs = [humanoid("human", "male", "male3", 2, 3, chest="human/human-tier3", legs="human/human-tier3"),
            humanoid("floran", "male", "1", 2, 2, chest="floran/floran-tier3", legs="floran/floran-tier3"),
            humanoid("human", "female", "fem5", 3, 5, chest="human/human-tier2", legs="human/human-tier2")]
    for f, x in zip(figs, xs):
        place_figure(shot, f, x, gy)


def scene_summon():
    shot = planet((86, 140, 214), (186, 212, 232))
    ground = 40
    gy = ground * 8
    fill_tiles(shot, "dirt", 0, ground, 80, 46, top_mod="grassy")
    place_object(shot, "objects/legacy/inactiverobotprop/inactiverobotprop.object", 26 * 8, gy)
    coop_party(shot, gy, (19 * 8, 35 * 8, 39 * 8))
    hud(shot, chat=[("[SB2]", "Na Gamma Base nelze: kolonie do 40 dlaždic", (255, 150, 140)),
                    ("[SB2]", "Miro a Vela jsou v aréně (3 hráči)", WHITE)])
    shot.mark(1, 26 * 8 + 22, gy - 64)
    shot.mark(6, 214, H - 26)
    qx, qy, qw, qh = 322, 34, 286, 290
    confirmation_pane(shot, qx, qy, qw, qh, img("objects/legacy/inactiverobotprop/inactiverobotpropicon.png"),
                      "Inactive Robot", "Přivolat bosse?")
    ix, y = qx + 12, qy + 34
    robot = trimmed(frame("monsters/boss/robotboss/robot/robotbody.png", "idle.1"))
    arm = frame("monsters/boss/robotboss/robot/robotarm.png", "idle.1")
    full = frame("monsters/boss/robotboss/robot/robotbody.png", "idle.1").copy()
    full.alpha_composite(arm)
    full = trimmed(full)
    bw_, bh_ = full.size[0] + 8, full.size[1] + 6
    shot.paste(stretch(img(BB + "portrait_bg.png"), bw_, bh_, 3, 3, 3, 3), ix, y)
    shot.paste(full, ix + 4, y + 3)
    tx = ix + bw_ + 8
    shot.text(tx, y + 1, "SHOCKHOPPER MK I", GOLD)
    shot.runs(tx, y + 12, [("Síla: ", SUB), ("úroveň 5", WHITE)])
    shot.text(tx, y + 22, "(úroveň planety, nejméně 3)", SUB)
    shot.runs(tx, y + 34, [("Ničí bloky: ", SUB), ("ne", GREEN)])
    shot.mark(2, qx + qw - 18, y + 14)
    y += bh_ + 6
    hline(shot, ix, y, qw - 34)
    y += 6
    shot.text(ix, y, "CO-OP", TEAL)
    shot.runs(ix + 48, y, [("3 hráči v aréně: ", WHITE), ("HP ×2,0", GOLD)])
    shot.text(ix + 48, y + 10, "poškození beze změny", SUB)
    shot.mark(3, qx + qw - 18, y + 4)
    y += 24
    shot.text(ix, y, "ODMĚNA", TEAL)
    shot.text(ix + 48, y, "pásmo FU bosse tieru 5", WHITE)
    shot.text(ix + 48, y + 10, "pixely, materiály, 5 % figurka", SUB)
    shot.text(ix + 48, y + 20, "1 hod na hráče (max 4)", SUB)
    shot.mark(4, qx + qw - 18, y + 4)
    y += 34
    hline(shot, ix, y, qw - 34)
    y += 6
    shot.text(ix, y, "KONTROLA", TEAL)
    shot.mark(5, qx + qw - 18, y + 4)
    y += 12
    for line, ok in (("povrch a volné nebe nad objektem", True), ("není loď, outpost ani mise", True),
                     ("žádná kolonie do 40 dlaždic", True), ("na světě neběží jiný souboj", True)):
        check(shot, ix + 2, y + 1, ok)
        shot.text(ix + 12, y, line, WHITE)
        y += 10
    by = qy + qh - 27
    button(shot, qx + qw // 2 - 62, by, 58, "Zrušit")
    button(shot, qx + qw // 2 + 4, by, 58, "Přivolat", "buttonactive")
    cursor(shot, qx + qw // 2 + 40, by + 8)
    return shot


def boss_bar(shot, name, frac):
    """specialDamageBar from interface.config: bottom centre, name above with a black border."""
    bx, by = W // 2 - 160, H - 20 - 13
    shot.paste(img("interface/specialbar.png"), bx, by)
    shot.paste(img("interface/specialbarfill.png").resize((int(314 * frac), 7), Image.NEAREST), W // 2 - 157, H - 23 - 7)
    shot.text(W // 2, H - 30 - 15, name, WHITE, size=14, anchor="m", border=2)


def scene_boss_fight():
    shot = planet((70, 118, 196), (176, 202, 226))
    ground = 40
    gy = ground * 8
    fill_tiles(shot, "dirt", 0, ground, 80, 46, top_mod="grassy")
    body = frame("monsters/boss/dragonboss/body.png", "stage2.fly.2").transpose(Image.FLIP_LEFT_RIGHT)
    head = frame("monsters/boss/dragonboss/head.png", "stage2.idle.1").transpose(Image.FLIP_LEFT_RIGHT)
    cx, cy = 440, 132
    shot.paste(body, cx - body.size[0] // 2, cy - body.size[1] // 2)
    shot.paste(head, cx - 45 - head.size[0] // 2, cy - 28 - head.size[1] // 2)
    coop_party(shot, gy, (236, 276, 316))
    for bxx, byy in ((258, 300), (298, 288), (338, 296)):
        shot.paste(img("projectiles/guns/bullets/standardbullet/standardbullet.png").rotate(25, expand=True), bxx, byy - 30)
    hud(shot, hp=0.55, chat=[("[SB2]", "Kostěný drak, úroveň 6, 3 hráči: HP ×2,0", GOLD),
                             ("[SB2]", "Drak ničí bloky; kolonie v okolí chráněny", WHITE)], chat_bottom=H - 40)
    boss_bar(shot, "Kostěný drak", 0.62)
    shot.mark(1, cx + 60, cy - 110)
    shot.mark(2, W // 2 + 170, H - 26)
    shot.mark(3, 236, gy - 50)
    shot.mark(4, 8, H - 74)
    return shot


def scene_war_commander():
    shot = ship_scene(cam=150, with_terminal=False)
    hud(shot)
    kruul = humanoid("apex", "male", "1", 1, 1, chest="apex/apexofficer", legs="apex/apexofficer", armor_hue=250)
    violet = (196, 150, 246)

    def special(shot, fx, fy):
        art = recolor(img(BB + "poster_large_F77EC8.png"), {"f77ec8": "9a5ce0", "7cbaf4": "d8b4ff"})
        poster(shot, fx, fy, "F77EC8", True, "Major Kruul", kruul, "VÁLKA", title_text="VELITEL",
               art=art, name_col=violet)

    (fx, fy), _ = draw_board(shot, special)
    shot.mark(1, fx + 78, fy + 30)
    qx, qy, qw, qh = 356, 33, 258, 270
    popup_pane(shot, qx, qy, qw, qh, img("interface/quests/quest.png"), "Velitel války",
               "Peacekeepers  ·  Apex × Floran")
    ix, y = qx + 12, qy + 34
    shot.paste(stretch(img(BB + "portrait_bg.png"), 40, 38, 3, 3, 3, 3), ix, y)
    shot.paste(scaled(kruul, 2).crop((22, 12, 60, 48)), ix + 1, y + 1)
    tx = ix + 48
    shot.text(tx, y + 1, "MAJOR KRUUL", violet)
    shot.text(tx, y + 12, "Apex  ·  velitel války", SUB)
    shot.text(tx, y + 22, "Gamma IV, Fenrir systém", WHITE)
    shot.text(tx, y + 32, "válka 6. den (zakázka od 4.)", SUB)
    shot.mark(2, qx + qw - 18, y + 6)
    y += 46
    shot.text(ix, y, "ODMĚNA:", TEAL)
    shot.paste(img("interface/merchant/pixels.png"), ix + 50, y + 1)
    shot.runs(ix + 63, y, [("1 800", WHITE), ("   +60 bodů hodnosti", SUB)])
    y += 13
    hline(shot, ix, y, qw - 32)
    y += 6
    shot.text(ix, y, "DOPAD NA GALAXII", TEAL)
    shot.mark(3, qx + qw - 18, y + 3)
    y += 13
    for s_, col in (("válka Apex × Floran kratší o 3 dny", TEAL),
                    ("vliv Apex v systému -0,05", RED),
                    ("agrese Apex -1", GREEN),
                    ("ústup při 15 % HP: poloviční efekt", GOLD)):
        bullet(shot, ix + 2, y, col)
        shot.text(ix + 10, y, s_, col)
        y += 11
    y += 3
    hline(shot, ix, y, qw - 32)
    y += 6
    shot.text(ix, y, "V DENÍKU PO PORÁŽCE", TEAL)
    shot.mark(4, qx + qw - 18, y + 3)
    y += 12
    shot.paste(row_bg(qw - 24, 24, True), ix - 2, y)
    shot.rect(ix - 1, y + 1, 2, 22, fill=RED + (255,))
    shot.paste(img("items/augments/back/peacekeeperaugment.png"), ix + 4, y + 4)
    shot.runs(ix + 24, y + 3, [("den 166  ", DIM), ("BOSS", RED), ("  boss.defeated", MUTE)])
    shot.text(ix + 24, y + 13, "Major Kruul poražen (Gamma, Miro)", WHITE)
    y += 28
    shot.text(ix, y, "-> válka -3 dny, vliv Apex -0,05, agrese -1", SUB)
    y += 10
    shot.text(ix, y, "   efekt v příštím denním kroku", MUTE)
    by = qy + qh - 21
    button(shot, qx + qw // 2 - 60, by, 54, "Odmítnout", "interface/popup/declineup.png")
    button(shot, qx + qw // 2 + 6, by, 54, "Přijmout", "interface/popup/acceptup.png")
    cursor(shot, fx + 44, fy + 52)
    return shot


def quest_tracker(shot, title, lines, frac):
    """Vanilla quest tracker (top right, offset [-25, -5]) with an expanded objective list."""
    x, y = W - 25 - 131, 32
    body_h = 10 * len(lines) + 6
    shot.paste(stretch(img("interface/questtracker/expandedframetop.png"), 132, 23 + body_h, 4, 20, 4, 2), x, y)
    shot.paste(img("interface/questtracker/expandedframebottom.png"), x, y + 23 + body_h)
    shot.paste(img("interface/questtracker/compassframe_expanded.png"), x - 22, y)
    shot.paste(img("interface/questtracker/compass.png"), x - 21, y)
    shot.text(x + 6, y + 3, title, WHITE, size=7)
    shot.paste(img("interface/questtracker/emptyprogress.png"), x + 3, y + 14)
    shot.paste(img("interface/questtracker/progress.png").crop((0, 0, int(114 * frac), 6)), x + 3, y + 14)
    ly = y + 25
    for line, col in lines:
        shot.text(x + 6, ly, line, col, size=7)
        ly += 10
    return x, y + 23 + body_h + 5


def scene_raid_live():
    shot = planet((52, 34, 74), (226, 128, 90), stars=True)
    ground = 40
    gy = colony(shot, ground)
    place_object(shot, find_object("flaghuman"), 60 * 8, gy)       # stand-in art for sb2_colony_charter
    place_object(shot, find_object("metalbarrel1"), 36 * 8, gy)
    turret(shot, 63 * 8, gy)
    turret(shot, 33 * 8, gy, flip=True)
    tenant = humanoid("floran", "female", "1", 2, 2)
    me = humanoid("human", "male", "male3", 2, 3, chest="human/human-tier3", legs="human/human-tier3")
    guard = humanoid("human", "female", "fem5", 3, 5, chest="human/human-tier2", legs="human/human-tier2")
    friend = humanoid("floran", "male", "1", 2, 2, chest="floran/floran-tier3", legs="floran/floran-tier3")
    place_figure(shot, tenant, 44 * 8, gy)
    place_figure(shot, me, 57 * 8, gy)
    place_figure(shot, friend, 30 * 8, gy)
    place_figure(shot, guard, 66 * 8, gy)
    raider = lambda: humanoid("apex", "male", "1", 1, 1, chest="apex/apexofficer", legs="apex/apexofficer",
                              facing=-1, armor_hue=250)
    place_figure(shot, raider(), 73 * 8, gy)
    place_figure(shot, raider(), 77 * 8, gy)
    place_figure(shot, humanoid("apex", "female", "1", 2, 2, chest="apex/apexofficer", legs="apex/apexofficer",
                                facing=-1, armor_hue=250), 3 * 8, gy)
    # one raider beaming in (vanilla beamin effect frames)
    warp = frame("animations/teleport/playerwarpin.png", "4")
    ghost = raider()
    ghost.putalpha(ghost.split()[3].point(lambda v: v // 2))
    place_figure(shot, ghost, 69 * 8, gy)
    shot.paste(warp, 69 * 8 - 21, gy - 40)
    bullet_im = img("projectiles/guns/bullets/standardbullet/standardbullet.png")
    for bxx, byy in ((520, gy - 20), (540, gy - 18), (470, gy - 22)):
        shot.paste(bullet_im, bxx, byy)
    shot.base = light_glow(shot.base, [(41 * 8, gy - 30, 40), (55 * 8, gy - 30, 40)], gy - 70, gy)
    hud(shot, hp=0.58, chat=[("[SB2]", "Vlna 2/3: 6 nájezdníků (3 hráči: ×2,0)", (255, 150, 140)),
                             ("[SB2]", "Ochrana stavby aktivní do konce boje (max 10 min)", WHITE)])
    shot.text(W // 2, 36, "VLNA 2/3", (255, 120, 100), size=14, anchor="m", border=2)
    shot.mark(1, W // 2 + 52, 42)
    tx, ty = quest_tracker(shot, "Nájezd Apex: Gamma Base",
                           [("- Jádro: integrita 72/100", WHITE), ("- Nájezdníci: 5 naživu", WHITE),
                            ("- Velitel přijde ve 3. vlně", SUB)], 0.72)
    shot.mark(2, W - 25 - 140, 43)
    shot.paste(img("interface/lockicon.png"), tx, ty)
    shot.text(tx + 22, ty + 2, "Ochrana stavby  7:40", GOLD, size=7)
    shot.text(tx + 22, ty + 11, "kopání vypnuto i pro hráče", SUB, size=7)
    shot.mark(3, tx - 10, ty + 8)
    shot.mark(4, 60 * 8 + 4, gy - 58)
    shot.mark(5, 69 * 8, gy - 52)
    shot.mark(6, 63 * 8, gy - 30)
    return shot


# ------------------------------------------------------ sheet 3: gang networks --
HATS = "items/armors/decorative/hats/"
HAT_KEYS = ("ffca8a", "e0975c", "a85636", "6f2919")
GANGS = {
    # id: (name, hat, palette, archetype, colour)
    "snakes": ("Steel Snakes", "bandithat1", ("f4988c", "d93a3a", "932625", "601119"), "piráti", (232, 84, 74)),
    "runners": ("Intelligent Runners", "fedora", ("9be3d6", "3fae9c", "236e66", "0f3b38"), "pašeráci",
                (80, 196, 176)),
    "pharaohs": ("Ancient Pharaohs", "pharaoh", ("ffffa7", "e2c344", "a46e06", "642f00"), "žoldnéři",
                 (232, 196, 70)),
    "skulls": ("Grim Skulls", "skullmask", ("e6e6e6", "b6b6b6", "7b7b7b", "373737"), "piráti", (176, 170, 196)),
}
BAND = [(0.7, "Silný", (240, 96, 80)), (0.4, "Oslabený", GOLD), (0.0, "Rozpadá se", GREEN)]
LEVELS = ["Fáma", "Stopa", "Spis", "Úplný spis"]


def band(strength):
    return next((w, c) for t, w, c in BAND if strength >= t)


def hat_map(pal):
    return dict(zip(HAT_KEYS, pal))


def hat_icon(gang):
    _, hat, pal, _, _ = GANGS[gang]
    return recolor(frame(HATS + "%s/icons.png" % hat, "head"), hat_map(pal))


def gang_member(gang, race="human", gender="male", hair="male3", body=2, hair_col=3, chest="human/human-tier2"):
    """Vanilla-looking bounty NPC: species parts, armour, gang hat (mask clips the hair like the engine)."""
    _, hat, pal, _, _ = GANGS[gang]
    fig = humanoid(race, gender, hair, body, hair_col, chest=chest, legs=chest)
    head = recolor(frame(HATS + "%s/head.png" % hat, "normal"), hat_map(pal))
    out = fig.copy()
    out.alpha_composite(head)
    return out


def portrait(shot, fig, x, y, w=38, h=36, state="ok"):
    shot.paste(stretch(img(BB + "portrait_bg.png"), w + 2, h + 2, 3, 3, 3, 3), x, y)
    p = scaled(fig, 2).crop((43 - w // 2, 12, 43 - w // 2 + w, 12 + h))
    if state == "caught":
        g = p.convert("LA").convert("RGBA")
        g.putalpha(p.split()[3])
        p = g
    elif state == "unknown":
        sil = Image.new("RGBA", p.size, (14, 14, 30, 255))
        sil.putalpha(p.split()[3])
        p = sil
    shot.paste(p, x + 1, y + 1)
    if state == "unknown":
        shot.text(x + 1 + w / 2, y + h / 2 - 3, "?", (150, 150, 190), size=12, anchor="m")


def stamp(shot, x, y, s, col=RED):
    w = tw(s) + 8
    shot.rect(x, y, w, 12, outline=col + (255,))
    shot.rect(x + 1, y + 1, w - 2, 10, fill=(40, 8, 12, 200))
    shot.text(x + 4, y + 2, s, col)


def dots(shot, x, y, n, of, col=GOLD):
    for i in range(of):
        c = col if i < n else (70, 74, 100)
        shot.rect(x + i * 7, y, 5, 5, fill=c + (255,))
        shot.rect(x + i * 7 + 1, y + 1, 3, 3, fill=(c[0] // 2, c[1] // 2, c[2] // 2, 255) if i >= n else c + (255,))


def tooltip(shot, x, y, lines, w=None):
    """Vanilla tooltip frame (interface/tooltips header/body/footer) stretched around a few lines."""
    w = w or max(tw(s) for s, _ in lines) + 14
    h = 10 * len(lines) + 8
    shot.rect(x, y, w, h, fill=(18, 18, 30, 255), outline=(118, 122, 160, 255))
    shot.rect(x + 1, y + 1, w - 2, 1, fill=(60, 62, 90, 255))
    for i, (s, c) in enumerate(lines):
        shot.text(x + 7, y + 5 + 10 * i, s, c)


def gang_list(shot, x, y, sel, rows):
    """Left column of the GANGY tab: one row per gang with hat icon, band and intel level."""
    for i, (gid, strength, level, extra) in enumerate(rows):
        ry = y + i * 33
        shot.paste(row_bg(124, 31, gid == sel), x, ry)
        name, _, _, arch, col = GANGS[gid]
        shot.rect(x + 1, ry + 1, 2, 29, fill=col + (255,))
        shot.paste(hat_icon(gid), x + 6, ry + 3)
        shot.text(x + 26, ry + 3, name, WHITE)
        word, bc = band(strength)
        shot.runs(x + 26, ry + 12, [(arch + "  ", SUB), (word, bc)])
        shot.runs(x + 6, ry + 21, [(LEVELS[level], TEAL), ("  " + extra, MUTE)])


def gang_tab(shot, x, y, station, day, sub="SPIS"):
    TABS_G = ["TRH", "FRAKCE", "KONVOJE", "DENÍK", "GANGY"]
    global TABS
    keep = TABS
    TABS = TABS_G
    terminal(shot, x, y, station, day, "GANGY")
    TABS = keep
    rows = [("snakes", 0.81, 2, "3 z 5 por."), ("pharaohs", 0.49, 3, "šéf odhalen"),
            ("runners", 0.55, 1, "2 systémy"), ("skulls", 0.75, 0, "fáma 2/3")]
    gang_list(shot, x + 8, y + 62, "snakes" if sub == "SPIS" else None, rows)
    sb2_button(shot, x + 8, y + 45, 60, "Spis", "_press" if sub == "SPIS" else "", WHITE if sub == "SPIS" else SUB)
    sb2_button(shot, x + 71, y + 45, 60, "Mapa", "_press" if sub == "MAPA" else "", WHITE if sub == "MAPA" else SUB)
    if sub == "SPIS":
        shot.text(x + 8, y + 256, "ARCHIV", TEAL)
        shot.text(x + 8, y + 266, "Rowdy Bunnies, den 140", SUB)
        shot.text(x + 8, y + 276, "šéfa chytil Gamma, rozpad", MUTE)
    return rows


def scene_gang_dossier():
    shot = ship_scene(cam=40)
    hud(shot)
    x, y = 76, 36
    gang_tab(shot, x, y, "Fenrir hub", 162)
    shot.mark(1, x + 8 + 4 * 58 + 50, y + 28)
    shot.mark(2, x + 136, y + 70)
    dx, dw = x + 142, 338
    name, _, _, arch, col = GANGS["snakes"]
    # header
    shot.paste(scaled(hat_icon("snakes"), 1), dx, y + 46)
    shot.text(dx + 20, y + 46, name.upper(), col)
    shot.text(dx + 20, y + 56, "piráti  ·  od dne 141  ·  aktivní ve 3 systémech  ·  radoví 6/10, nábor za 2 dny", SUB)
    lv = "SPIS 2/3"
    shot.rect(dx + dw - tw(lv) - 12, y + 45, tw(lv) + 10, 11, fill=(28, 70, 66, 255), outline=TEAL + (255,))
    shot.text(dx + dw - tw(lv) - 7, y + 47, lv, TEAL)
    # strength: exact % and breakdown (boss 30 / lieutenants 36 / ranks 15)
    sy = y + 70
    shot.runs(dx, sy, [("SÍLA ", TEAL), ("81 %  Silný", (240, 96, 80))])
    ax = dx + tw("SÍLA 81 %  Silný") + 6
    for i in range(4):
        shot.rect(ax + i, sy + 2 + i, 7 - 2 * i, 1, fill=RED + (255,))
    shot.text(ax + 10, sy, "-9 za 3 dny", SUB)
    bx, bw_ = dx + 128, dw - 128
    shot.rect(bx, sy, bw_, 8, fill=(20, 22, 40, 255), outline=(70, 74, 100, 255))
    segs = [(0.30, (200, 70, 60), "šéf 30"), (0.36, (232, 120, 80), "poručíci 36"), (0.15, (240, 170, 110), "radoví 15")]
    sx = bx + 1
    for frac, c, _ in segs:
        wpx = int((bw_ - 2) * frac)
        shot.rect(sx, sy + 1, wpx - 1, 6, fill=c + (255,))
        sx += wpx
    shot.runs(bx, sy + 11, [(segs[0][2], (200, 70, 60)), ("  /  ", MUTE), (segs[1][2], (232, 120, 80)),
                            ("  /  ", MUTE), (segs[2][2], (240, 170, 110))])
    shot.mark(3, dx + dw - 4, sy + 2)
    # lieutenant cards
    ly = y + 96
    shot.runs(dx, ly, [("PORUČÍCI  ", TEAL), ("3 z 5 identifikováno", WHITE)])
    cy = ly + 11
    cw, gap = 64, 4
    lts = [("Vrask Tul", "apex", gang_member("snakes", "apex", "male", "1", 1, 1, "apex/apex-tier2"), "ok",
            "Fenrir hub", "před 1 dnem", GREEN),
           ("Mira Kell", "člověk", gang_member("snakes", "human", "female", "fem5", 3, 5, "human/human-tier2"),
            "stale", "Gamma IV", "před 6 dny", ORANGE),
           ("Sutt Ka", "avian", gang_member("snakes", "avian", "male", "1", 3, 3, "avian/avian-tier2"), "caught",
            "dopaden", "den 160, Miro", RED),
           (None, None, gang_member("snakes", "floran", "male", "1", 2, 2, "floran/floran-tier2"), "unknown",
            "neznámý", "", MUTE),
           (None, None, gang_member("snakes", "glitch", "male", "1", 1, 1, "glitch/glitch-tier2"), "unknown",
            "neznámý", "", MUTE)]
    for i, (nm, race, fig, st, l1, l2, c) in enumerate(lts):
        cx = dx + i * (cw + gap)
        shot.paste(row_bg(cw, 84, st == "ok"), cx, cy)
        portrait(shot, fig, cx + 12, cy + 3, state="unknown" if st == "unknown" else ("caught" if st == "caught" else "ok"))
        ty = cy + 43
        if nm:
            shot.text(cx + cw / 2, ty, nm, WHITE, anchor="m")
            shot.text(cx + cw / 2, ty + 9, race, SUB, anchor="m")
        else:
            shot.text(cx + cw / 2, ty, "? ? ?", MUTE, anchor="m")
            shot.text(cx + cw / 2, ty + 9, "rasa ?", MUTE, anchor="m")
        shot.text(cx + cw / 2, ty + 20, l1, c if st != "ok" else WHITE, anchor="m")
        if l2:
            shot.text(cx + cw / 2, ty + 29, l2, c if st != "caught" else SUB, anchor="m")
        if st == "caught":
            stamp(shot, cx + 7, cy + 15, "DOPADEN")
    # vacant slot note under the caught card
    shot.mark(4, dx + 2 * (cw + gap) + cw - 6, cy + 4)
    shot.mark(5, dx + 4 * (cw + gap) + cw - 6, cy + 4)
    # boss + successor
    by = cy + 90
    portrait(shot, gang_member("snakes", "human", "male", "male12", 1, 6, "human/human-tier4"), dx, by, 24, 22,
             state="unknown")
    shot.runs(dx + 32, by + 1, [("ŠÉF  ", TEAL), ("skrytý, dokud mají aspoň 2 poručíky", WHITE)])
    shot.runs(dx + 32, by + 11, [("volné místo po Sutt Ka: ", SUB), ("povýšení za 6 dní", GOLD),
                                 ("  (nový poručík = neznámý)", MUTE)])
    shot.mark(6, dx + 26, by + 4)
    # progress + price consequences
    py_ = by + 30
    shot.runs(dx, py_, [("POKROK  ", TEAL), ("úkryty 1 z 3   ·   fáma ", WHITE)])
    dots(shot, dx + 4 + tw("POKROK  úkryty 1 z 3   ·   fáma "), py_ + 1, 2, 3)
    shot.runs(dx + 196, py_, [("šance nástupce: ", SUB), ("až se šéfem", MUTE)])
    shot.runs(dx, py_ + 11, [("DOPAD  ", TEAL), ("+12 % riziko pirátů", RED), (" Fenrir hub, Gamma IV · vše", SUB)])
    shot.mark(7, dx + dw - 4, py_ + 12)
    # contracts + informant
    ky = py_ + 25
    shot.paste(row_bg(dw - 102, 22), dx, ky)
    shot.paste(img("items/augments/back/peacekeeperaugment.png"), dx + 4, ky + 3)
    shot.runs(dx + 22, ky + 2, [("Nástěnka: ", SUB), ("radový člen  600", WHITE)])
    shot.runs(dx + 22, ky + 11, [("poručík Vrask Tul  ", WHITE), ("2 400", GOLD), (" (lokalizován)", SUB)])
    sb2_button(shot, dx + dw - 98, ky + 4, 98, "Informátor 900 px")
    shot.mark(8, dx + dw - 4, ky + 2)
    # attribution tooltip on the first card
    tooltip(shot, x + 8, y + 204, [("Vrask Tul", TEAL), ("identifikoval Miro, den 158", WHITE),
                                   ("lokalizace: Gamma, den 161", WHITE), ("zdroj: datapad gangu", SUB)], w=128)
    cursor(shot, dx + 6, cy + 60)
    shot.mark(9, x + 128, y + 204)
    return shot


def hatched(layer, cx, cy, r, col, step=4):
    d = ImageDraw.Draw(layer)
    for yy in range(-r, r + 1):
        for xx in range(-r, r + 1):
            if xx * xx + yy * yy <= r * r and (xx + yy) % step == 0:
                d.point((cx + xx, cy + yy), fill=col + (170,))
    d.ellipse([cx - r, cy - r, cx + r, cy + r], outline=col + (255,))


def star(shot, x, y, col=(255, 236, 180), big=False):
    shot.rect(x, y, 1, 1, fill=col + (255,))
    for dx_, dy_ in ((1, 0), (-1, 0), (0, 1), (0, -1)):
        shot.rect(x + dx_, y + dy_, 1, 1, fill=col + (150,))
    if big:
        for dx_, dy_ in ((2, 0), (-2, 0), (0, 2), (0, -2)):
            shot.rect(x + dx_, y + dy_, 1, 1, fill=col + (70,))


def scene_gang_map():
    shot = ship_scene(cam=40)
    hud(shot)
    x, y = 76, 36
    gang_tab(shot, x, y, "Fenrir hub", 162, sub="MAPA")
    # canvas
    mx, my, mw, mh = x + 140, y + 45, 340, 248
    bg = img("interface/cockpit/bgstars.png").crop((200, 300, 200 + mw, 300 + mh)).copy()
    canvas = Image.new("RGBA", (mw, mh), (6, 8, 22, 255))
    neb = img("interface/cockpit/nebula1.png").crop((300, 200, 300 + mw, 200 + mh)).copy()
    neb.putalpha(neb.split()[3].point(lambda v: v // 3))
    canvas.alpha_composite(neb)
    bg.putalpha(bg.split()[3].point(lambda v: v // 2))
    canvas.alpha_composite(bg)
    # rumour: blurred circle (level 0)
    from PIL import ImageFilter
    rum = Image.new("RGBA", (mw, mh))
    ImageDraw.Draw(rum).ellipse([30, 150, 120, 236], fill=(176, 170, 196, 110))
    canvas.alpha_composite(rum.filter(ImageFilter.GaussianBlur(9)))
    stations = {"Fenrir hub": (60, 58, "r"), "Gamma IV": (104, 108, "r"), "Lumen": (30, 104, "r"),
                "Apex refinery 02": (196, 26, "r"), "Terramart 01": (300, 46, "l"),
                "Port Lyra": (310, 98, "l"), "Kessel 7": (76, 192, "r"), "Osiris": (214, 186, "l"),
                "Novus": (270, 212, "r")}
    lay = Image.new("RGBA", (mw, mh))
    for st in ("Fenrir hub", "Gamma IV", "Lumen"):          # Steel Snakes, level 2
        hatched(lay, *stations[st][:2], 15, GANGS["snakes"][4])
    for st in ("Terramart 01", "Port Lyra"):                # Intelligent Runners, level 1
        hatched(lay, *stations[st][:2], 15, GANGS["runners"][4])
    for st in ("Osiris", "Novus"):                          # Ancient Pharaohs, level 3
        hatched(lay, *stations[st][:2], 15, GANGS["pharaohs"][4])
    canvas.alpha_composite(lay)
    shot.paste(canvas, mx, my)
    shot.rect(mx, my, mw, mh, outline=(88, 96, 128, 255))
    # convoy route Apex refinery 02 -> Lumen, delayed inside Snakes territory
    a, b = stations["Apex refinery 02"], stations["Lumen"]
    for t in range(0, 100, 4):
        shot.rect(mx + a[0] + (b[0] - a[0]) * t / 100, my + a[1] + (b[1] - a[1]) * t / 100, 2, 1,
                  fill=ORANGE + (255,))
    crate = img("objects/outpost/outpostcargocrate/icon.png")
    cxr, cyr = a[0] + (b[0] - a[0]) * 0.72, a[1] + (b[1] - a[1]) * 0.72
    shot.paste(crate, mx + cxr - 8, my + cyr - 8)
    shot.text(mx + cxr - 2, my + cyr + 10, "+1 den", ORANGE, size=7, anchor="m")
    shot.mark(5, mx + cxr - 20, my + cyr - 6)
    for nm, (sx_, sy_, side) in stations.items():
        star(shot, mx + sx_, my + sy_, big=True)
        if side == "r":
            shot.text(mx + sx_ + 5, my + sy_ + 2, nm, (200, 204, 228), size=7)
        else:
            shot.text(mx + sx_ - 5, my + sy_ + 2, nm, (200, 204, 228), size=7, anchor="r")
    # level 0: rumour
    shot.text(mx + 8, my + 236, "? Grim Skulls · sektor kolem Kessel 7", (176, 170, 196), size=7)
    shot.mark(1, mx + 40, my + 160)
    # level 1: hatched known systems
    shot.text(mx + 332, my + 4, "Intelligent Runners", GANGS["runners"][4], size=7, anchor="r")
    shot.text(mx + 332, my + 13, "2 z ? systémů", GANGS["runners"][4], size=7, anchor="r")
    shot.mark(2, mx + 326, my + 72)
    # level 2: hideouts and lieutenant pins with location age
    shot.text(mx + 8, my + 4, "Steel Snakes · 3 z ? systémů", GANGS["snakes"][4], size=7)
    skull = img("interface/statuses/doomed.png")
    shot.paste(skull, mx + 22, my + 96)
    shot.mark(3, mx + 14, my + 128)
    pin = img("interface/cockpit/trackedquestmarker.png")
    shot.paste(pin, mx + 60 - 5, my + 58 - 26)
    shot.text(mx + 68, my + 38, "1 d", GREEN, size=7)
    shot.paste(pin, mx + 104 - 5, my + 108 - 26)
    shot.text(mx + 112, my + 89, "6 d", ORANGE, size=7)
    # level 3: boss hideout with crown, patron flag
    shot.paste(skull, mx + 262, my + 186)
    crown = frame("items/armors/biome/Bioluminescence/frostcrown/icons.png", "head")
    shot.paste(crown, mx + 262, my + 170)
    shot.paste(img("objects/generic/flagapex/flagapexicon.png"), mx + 192, my + 200)
    shot.text(mx + 332, my + 236, "Ancient Pharaohs · patron Apex", GANGS["pharaohs"][4], size=7, anchor="r")
    shot.mark(4, mx + 290, my + 172)
    shot.mark(6, mx + 184, my + 206)
    # price tooltip at Fenrir hub
    tooltip(shot, mx + 118, my + 120, [("Fenrir hub", WHITE), ("+12 % riziko pirátů", RED),
                                       ("(Steel Snakes, síla 81 %)", SUB), ("všechno zboží, obnova denně", MUTE)])
    shot.mark(7, mx + 118 + 138, my + 120)
    cursor(shot, mx + 62, my + 58)
    # map legend in the left column
    lx, ly = x + 8, y + 198
    shot.text(lx, ly, "LEGENDA", TEAL)
    items = [("kruh = fáma (sektor)", (176, 170, 196)), ("šrafy = známé systémy", GANGS["snakes"][4]),
             ("lebka = úkryt", WHITE), ("pin = poručík, stáří", (120, 200, 255)), ("koruna = úkryt šéfa", GOLD),
             ("vlajka = patron", WHITE), ("oranžová = zdržený konvoj", ORANGE)]
    for k, (t_, c_) in enumerate(items):
        shot.text(lx, ly + 11 + k * 10, t_, c_, size=7)
    return shot


def scene_boss_exposed():
    shot = ship_scene(cam=150, with_terminal=False)
    hud(shot)
    boss = gang_member("pharaohs", "apex", "male", "1", 1, 1, "apex/apexofficer")
    _, _, _, _, gcol = GANGS["pharaohs"]

    def special(shot, fx, fy):
        art = recolor(img(BB + "poster_large_F77EC8.png"), {"f77ec8": "e2c344", "7cbaf4": "f6e08a"})
        poster(shot, fx, fy, "F77EC8", True, "Kapitán Sethu", boss, "GANG", title_text="ŠÉF", art=art,
               name_col=(140, 90, 10))

    (fx, fy), _ = draw_board(shot, special, gang="Ancient Pharaohs")
    shot.mark(1, fx + 78, fy + 30)
    qx, qy, qw, qh = 356, 33, 258, 262
    popup_pane(shot, qx, qy, qw, qh, hat_icon("pharaohs"), "Ancient Pharaohs", "žoldnéři  ·  Úplný spis 3/3")
    ix, y = qx + 12, qy + 32
    # banner
    shot.rect(ix - 2, y, qw - 22, 14, fill=(120, 24, 24, 255), outline=(255, 120, 100, 255))
    shot.text(ix + (qw - 26) / 2, y + 3, "ŠÉF ODHALEN  ·  okno 3 dny", WHITE, anchor="m")
    shot.mark(2, qx + qw - 14, y + 6)
    y += 20
    portrait(shot, boss, ix, y)
    tx = ix + 48
    shot.text(tx, y + 1, "KAPITÁN SETHU", gcol)
    shot.text(tx, y + 11, "Apex  ·  šéf gangu", SUB)
    shot.runs(tx, y + 21, [("úkryt: ", SUB), ("Osiris III, safehouse", WHITE)])
    shot.runs(tx, y + 31, [("skryje se: ", SUB), ("den 165", GOLD), (" (zbývá 3)", SUB)])
    shot.mark(3, qx + qw - 14, y + 22)
    y += 44
    shot.runs(ix, y, [("SÍLA ", TEAL), ("49 %  Oslabený", GOLD), ("   poručíci 1/4, radoví 3/10", SUB)])
    shot.runs(ix, y + 10, [("PATRON ", TEAL), ("Apex", WHITE), ("  zdrží jen konvoje Floranů", SUB)])
    shot.paste(img("objects/generic/flagapex/flagapexicon.png"), qx + qw - 34, y + 1)
    y += 24
    hline(shot, ix, y, qw - 32)
    y += 6
    shot.text(ix, y, "PO DOPADENÍ ŠÉFA", TEAL)
    y += 11
    shot.runs(ix, y, [("šance nástupce ", WHITE), ("35 %", GOLD), (": 3 radoví zbývají", SUB)])
    shot.text(ix, y + 10, "+20 % za patrona, jinak rozpad gangu", SUB)
    shot.text(ix, y + 20, "rozpad: konec rizika na cenách", GREEN)
    shot.mark(4, qx + qw - 14, y + 2)
    y += 34
    shot.text(ix, y, "ZAKÁZKA NA ŠÉFA", TEAL)
    y += 11
    shot.paste(img("interface/merchant/pixels.png"), ix, y + 1)
    shot.runs(ix + 12, y, [("2 500", WHITE), ("  +25 bodů hodnosti  ·  capstone", SUB)])
    shot.text(ix, y + 10, "cíl v úkrytu, vanilla capture_bounty", MUTE)
    shot.mark(5, qx + qw - 14, y + 2)
    by = qy + qh - 21
    button(shot, qx + qw // 2 - 60, by, 54, "Odmítnout", "interface/popup/declineup.png")
    button(shot, qx + qw // 2 + 6, by, 54, "Přijmout", "interface/popup/acceptup.png")
    cursor(shot, fx + 44, fy + 52)
    return shot


class Figure:
    """Infographic panel drawn at 1920x1080 with the sheet fonts; quacks like Shot for save() and sheet()."""

    def __init__(self, draw):
        self.marks = []
        self.im = Image.new("RGBA", (W * SCALE, H * SCALE), CARD + (255,))
        draw(self, ImageDraw.Draw(self.im))

    def mark(self, n, x, y):
        self.marks.append((n, x / SCALE, y / SCALE))

    def render(self):
        return self.im

    def render_native(self):
        return self.im.resize((W, H), Image.LANCZOS)


GANG_DAYS = [  # day, strength, risk %, event kind, label
    (150, 0.86, 13, None, "štart: šéf, 4/5 poručíkov, 8 radových"),
    (151, 0.90, 14, "up", "povýšenie"),
    (152, 0.81, 12, "lt", "poručík"),
    (153, 0.785, 12, "rank", "radový"),
    (154, 0.81, 12, "up", "nábor"),
    (155, 0.72, 11, "lt", "poručík"),
    (156, 0.63, 9, "lt", "poručík"),
    (157, 0.54, 8, "lt", "poručík"),
    (158, 0.45, 10, "lt", "posledný poručík"),
    (159, 0.425, 10, "rank", "radový"),
    (160, 0.125, 0, "boss", "šéf"),
]


def draw_gang_weakening(fig, d):
    f, fb, fs, ft = sfont(30), sfont(32, True), sfont(26), sfont(44, True)
    d.text((70, 44), "Oslabovanie gangu Steel Snakes za 10 ekonomických dní", font=ft, fill=INK)
    d.text((70, 104), "sila = 0,30 šéf + 0,45 poručíci + 0,25 radoví  ·  riziko na cene = 15 % × sila", font=f,
           fill=INK_DIM)
    x0, x1 = 170, 1560
    # strength chart
    t0, t1 = 190, 600
    def X(day):
        return x0 + (day - 150) * (x1 - x0) / 10

    def Y(s):
        return t1 - s * (t1 - t0)
    for lo, hi, col, word in ((0.7, 1.0, (240, 96, 80), "Silný"), (0.4, 0.7, GOLD, "Oslabený"),
                              (0.0, 0.4, GREEN, "Rozpadá sa")):
        d.rectangle([x0, Y(hi), x1, Y(lo)], fill=tuple(int(c * 0.16 + 28 * 0.84) for c in col))
        d.text((x0 + 12, Y(lo) - 34), word, font=sfont(24, True), fill=col)
    for s_ in (0.0, 0.25, 0.5, 0.75, 1.0):
        d.line([x0, Y(s_), x1, Y(s_)], fill=(52, 58, 78), width=1)
        d.text((x0 - 80, Y(s_) - 15), "%d %%" % (s_ * 100), font=fs, fill=INK_DIM)
    d.line([x0, Y(0.5), x1, Y(0.5)], fill=(200, 110, 220), width=2)
    d.text((x0 + 8, Y(0.5) - 34), "prah odvety 50 %", font=sfont(22), fill=(200, 110, 220))
    pts = [(X(day), Y(s)) for day, s, _, _, _ in GANG_DAYS]
    d.line(pts, fill=INK, width=5, joint="curve")
    icons = {"lt": ((232, 84, 74),), "rank": ((240, 170, 110),), "up": ((120, 200, 140),),
             "boss": ((255, 214, 92),)}
    for (day, s, risk, kind, lab), (px_, py_) in zip(GANG_DAYS, pts):
        col = icons[kind][0] if kind else INK
        r = 13 if kind in ("lt", "boss") else 9
        d.ellipse([px_ - r - 3, py_ - r - 3, px_ + r + 3, py_ + r + 3], fill=CARD)
        d.ellipse([px_ - r, py_ - r, px_ + r, py_ + r], fill=col)
        if kind:
            ly = py_ - 52 if kind == "up" or day == 159 else py_ + 22
            d.text((px_ - fs.getlength(lab) / 2, ly), lab, font=fs, fill=col)
    # exposure + vendetta spans
    d.rectangle([X(157), t0 - 34, X(160), t0 - 8], fill=(120, 24, 24))
    d.text((X(157) + 10, t0 - 33), "šéf odhalený (≤ 1 poručík)", font=sfont(22, True), fill=WHITE)
    fig.mark(1, X(157) - 30, t0 - 21)
    fig.mark(2, X(152), Y(0.81) - 42)
    fig.mark(3, X(151), Y(0.90) + 44)
    # price chart (own axis, same days)
    p0, p1 = 690, 900
    d.text((70, p0 - 52), "Riziko na cene v území (Fenrir hub, Gamma IV)", font=fb, fill=INK)
    for day, s, risk, kind, lab in GANG_DAYS:
        bx = X(day)
        h = risk / 16 * (p1 - p0)
        vend = 158 <= day <= 159
        col = (200, 110, 220) if vend else (232, 120, 80)
        d.rounded_rectangle([bx - 30, p1 - h, bx + 30, p1], radius=4, fill=col)
        d.text((bx - fs.getlength("+%d %%" % risk) / 2, p1 - h - 34), "+%d %%" % risk if risk else "0", font=fs,
               fill=INK)
        d.text((bx - fs.getlength(str(day)) / 2, p1 + 10), str(day), font=fs, fill=INK_DIM)
    d.line([x0 - 40, p1, x1 + 40, p1], fill=(90, 96, 120), width=2)
    d.text((X(158) - 40, p0 - 18), "vendeta ×1,5", font=sfont(22, True), fill=(200, 110, 220))
    fig.mark(4, X(158) - 70, p0 - 6)
    d.text((x0 - 120, p1 + 10), "deň", font=fs, fill=INK_DIM)
    # outcome fork
    ox = 1600
    d.text((ox, 240), "Po páde šéfa", font=fb, fill=INK)
    d.rounded_rectangle([ox, 300, ox + 290, 440], radius=12, outline=GREEN, width=3, fill=(24, 40, 32))
    d.text((ox + 18, 312), "rozpad  75 %", font=sfont(30, True), fill=GREEN)
    d.text((ox + 18, 356), "koniec rizika,", font=fs, fill=INK)
    d.text((ox + 18, 392), "gang do archívu", font=fs, fill=INK)
    d.rounded_rectangle([ox, 470, ox + 290, 640], radius=12, outline=GOLD, width=3, fill=(44, 38, 22))
    d.text((ox + 18, 482), "nástupca  25 %", font=sfont(30, True), fill=GOLD)
    d.text((ox + 18, 526), "0,5 × 5/10 radových", font=fs, fill=INK)
    d.text((ox + 18, 562), "Snakes Remnants,", font=fs, fill=INK)
    d.text((ox + 18, 598), "sila 0,4, intel Stopa", font=fs, fill=INK)
    d.line([X(160) + 16, Y(0.125), ox - 10, 370], fill=GREEN, width=3)
    d.line([X(160) + 16, Y(0.125), ox - 10, 555], fill=GOLD, width=3)
    fig.mark(5, ox + 290, 300)
    # legend of markers
    lx, ly = 70, 980
    for kind, txt in (("lt", "poručík chytený (−9)"), ("rank", "radový chytený (−2,5)"),
                      ("up", "nábor / povýšenie (+)"), ("boss", "šéf chytený (−30)")):
        col = icons[kind][0]
        d.ellipse([lx, ly + 4, lx + 24, ly + 28], fill=col)
        d.text((lx + 34, ly), txt, font=fs, fill=INK)
        lx += 400


def scene_gang_weakening():
    return Figure(draw_gang_weakening)



# ------------------------------------------------------------ mockup sheet --
SHEET_BG = (18, 20, 28)
CARD = (28, 31, 43)
CARD_LINE = (52, 57, 78)
INK = (236, 238, 244)
INK_DIM = (150, 156, 176)
ACCENT = (255, 150, 52)

SCREENS = [
    ("11_bounty_board", "Nástenka odmien + frakčná zákazka", "docs/bounty-integration.md  ·  v0.5", scene_bounty_board, [
        ("Frakčná zákazka", "nový plagát medzi vanilla odmenami. Vzniká z udalosti v galaxii (blokáda Apex), "
                            "preto má vlastnú farbu a nápis ZAKÁZKA namiesto WANTED."),
        ("Vanilla bez zmien", "gangy, hodnosť Peacekeepers a ich odmeny fungujú ako doteraz; SB2 iba pridáva."),
        ("Dopad na galaxii", "pred prijatím hráč vidí, čo úlovok zmení: sila blokády, ceny jedla, vplyv frakcie, "
                             "pokoj stanice. Transparent depth, nič sa nehádá."),
        ("Prečo vznikla", "odkaz na príčinu z denníka; zákazka sama zmizne, keď blokáda skončí inak."),
    ]),
    ("12_event_log", "Terminál sb2_market, záložka Deník", "docs/event-log.md  ·  v0.5", scene_event_log, [
        ("Záložka Deník", "v tom istom paneli 488x300 ako Trh, Frakce a Konvoje (art sb2_market)."),
        ("Filtre", "podľa domény; denný súhrn konvojov je predvolene skrytý, zapne sa jedným prepínačom."),
        ("Záznam", "deň, typ a závažnosť: šedý pruh detail, žltý dôležité, červený kronika (ostáva navždy)."),
        ("Reťaz príčin", "vybraná udalosť a jej príčiny až ku koreňu (nákup hráča). Hráč vidí, prečo sa to stalo."),
        ("Dopad a koniec", "čo udalosť robí s cenami a čo ju ukončí (bounty úlovky alebo mier R1)."),
        ("Skryť denník", "per hráč, uložené u hráča; v co-ope to nič nemení ostatným."),
        ("Export a úložisko", "kronika sa exportuje cez fork (F9); denník má vlastné 4 MiB úložisko."),
    ]),
    ("13_convoys", "Terminál sb2_market, záložka Konvoje", "docs/trade-flow-v01.md 2.8  ·  M7", scene_convoys, [
        ("Exporty a importy", "ak ich registrácia stanice nepošle, pridelí ich hostiteľ deterministicky (M7)."),
        ("Zoznam konvojov", "frakcia (vlajka), trasa, náklad s ikonami itemov, stav a deň príchodu."),
        ("Zdržaný konvoj", "blokáda pridá dni na ceste; rovnaká udalosť sa objaví aj v denníku."),
        ("Dopad na ceny", "každý pohyb ceny má dôvod: príchod = viac ponuky = nižšia cena, odchod alebo "
                          "zdržanie = vyššia."),
        ("Limity", "1 krok za ekonomický deň, max 2 odchody za deň, 40 aktívnych konvojov."),
    ]),
    ("14_raid_warning", "Varovanie pred nájazdom na kolóniu", "docs/raids.md  ·  fáza A+B navrhnutá pre v1.0",
     scene_raid, [
        ("Varovanie", "vanilla rádiová správa od lodnej AI + riadok v chate; hráč má 2 dni na prípravu."),
        ("Návrh v1", "docs/raids.md: fáza A (hrozba) a B (boj) navrhnuté pre v1.0, čaká na rozhodnutia autora."),
        ("Prečo", "nájazd je dôsledok činov hráča (zničený konvoj, pomoc nepriateľovi), nie skriptovaná udalosť."),
        ("Obrana kolónie", "turrety, stráže, hradby a co-op hráči ako vanilla pruhy, na prvý pohľad."),
        ("Šanca a dôsledky", "výsledok výhry aj prehry je vopred čitateľný."),
        ("Voľby", "pripraviť obranu, zaplatiť výkupné alebo zavolať spojencov."),
    ]),
]


SCREENS2 = [
    ("21_boss_summon", "Privolanie bossa", "docs/bosses.md 3.1  ·  summon, v0.5", scene_summon, [
        ("Summon objekt", "FU rekvizita Inactive Robot (odkaz na FU sprite, nie kópia) na povrchu; interakcia otvorí "
                          "potvrdenie, objekt sa pri privolaní rozbije ako v becie."),
        ("Kto a aká sila", "Shockhopper MK I, úroveň = úroveň planéty, najmenej 3. Hráč vie silu vopred, nie až "
                           "v boji."),
        ("Co-op škálovanie", "HP ×(1 + 0,5 × (hráči − 1)), započíta najviac 4 hráčov v aréne. Poškodenie sa "
                             "nemení, číslo je viditeľné pred aj po spawne."),
        ("Odmena", "Pásmo FU tieru (pixely, materiály, 5–10 % unikát ako AF figúrka, kódex), jeden hod na hráča, "
                   "najviac 4. Nič OP."),
        ("Kontroly", "Povrch a voľné nebo, nie loď/outpost/misia, žiadna kolónia do 40 dlaždíc, jeden súboj na svet. "
                     "Čo neprejde, je napísané, objekt ostane."),
        ("Odmietnutie", "Pri zlyhaní kontroly popup a riadok v chate s dôvodom (i18n), nikdy tiché zlyhanie."),
    ]),
    ("22_boss_fight", "Súboj s bossom v otvorenom svete", "docs/bosses.md 3.3–3.5  ·  vanilla boss bar",
     scene_boss_fight, [
        ("Vanilla boss", "Kostený drak (dragonboss) s pôvodným monster typom a FU patchmi odolností; náš "
                         "stagehand mu dá úroveň a hover pozíciu."),
        ("Boss bar", "Vanilla specialDamageBar dole v strede, meno z i18n. Žiadne vlastné HUD navyše."),
        ("Co-op skupina", "Traja hráči v aréne: HP ×2,0. Kto príde neskôr, HP už nezvýši; porážka = jeden efekt "
                          "v galaxii, odmena pre každého účastníka."),
        ("Chat oznámenia", "Pri spawne úroveň, počet hráčov a násobok HP; varovanie, že drak ničí bloky a "
                           "kolónie v okolí sú chránené."),
    ]),
    ("23_war_commander", "Zákazka: veliteľ vojny", "docs/bosses.md 3.2.1  ·  bounty systém, v0.5",
     scene_war_commander, [
        ("Plagát VELITEĽ", "Nový druh frakčnej zákazky na vanilla Bounty Board, keď vojna trvá aspoň 4 dni. "
                           "Fialová = frakcia vo vojne."),
        ("Portrét veliteľa", "NPC sb2_commander s výstrojom frakcie (Apex officer v jej farbách), meno a miesto "
                             "zo stavu vojny."),
        ("Dopad na galaxiu", "Vojna o 3 dni kratšia, vplyv Apex −0,05, agresia −1. Ústup pri 15 % HP = útek, "
                             "polovičný efekt."),
        ("Denník", "Porážka sa zapíše ako boss.defeated (závažnosť 3) s menami hráčov; efekt sa prejaví v "
                   "najbližšom dennom kroku."),
    ]),
    ("24_raid_live", "Nájazd naživo: obrana kolónie", "docs/raids.md 5  ·  fáza B, návrh v1.0", scene_raid_live, [
        ("Počítadlo vĺn", "Tri vlny; ďalšia príde, keď žije menej ako 30 % útočníkov alebo po 90 s. Veliteľ "
                          "v poslednej vlne."),
        ("Integrita jadra", "Vanilla quest tracker: integrita 100, −1/s za každého útočníka do 12 dlaždíc od "
                            "chartru. 0 = nájazd uspel."),
        ("Ochrana blokov", "Počas boja setTileProtection: útočníci nekopú, ale ani hráči. Najviac 10 minút, "
                           "odpočet je vidieť."),
        ("Charter kolónie", "sb2_colony_charter (tu zástupná vlajka) robí z kolónie holding s ≥ 3 nájomníkmi; "
                            "jadro, ktoré sa bráni."),
        ("Beam-in útočníkov", "Vanilla teleport efekt 60–90 dlaždíc od jadra, striedavo zľava a sprava; strop "
                              "12 živých + 2 na hráča."),
        ("Obrana", "Veže, stráže (friendlyguardtenant), hradby a spoluhráči sa počítajú do sily obrany D aj pri "
                   "abstraktnom vyhodnotení."),
    ]),
]


def raid_flow_and_bosses(im, d, x, y, w):
    """Bottom panel of sheet 2: raid lifecycle flow (docs/raids.md) and boss inventory (docs/bosses.md 2.1)."""
    fh, fb, fs = sfont(24), sfont(26, True), sfont(21)
    d.text((x, y), "Životný cyklus nájazdu", font=sfont(38, True), fill=INK)
    d.text((x, y + 48), "docs/raids.md 2–6  ·  od nepriateľstva po dôsledky v galaxii", font=sfont(22), fill=INK_DIM)
    fw = 1920
    cols = [
        ("1  Nepriateľstvo", (120, 140, 200), [
            "zákazka na frakciu +0,15", "zničený konvoj +0,25", "pomoc nepriateľovi +0,10",
            "markový list +0,05/deň", "odrazený nájazd +0,10", "rozpad −0,02/deň",
            "≥ 0,5: akcia RAID vo frakčnej AI"]),
        ("2  Varovanie 2 dni", (240, 170, 70), [
            "raid.declared (závažnosť 3)", "rádio správa + denník", "cieľ: holding s chartrom",
            "sila útoku A podľa frakcie", "okno nájazdu 1 deň"]),
        ("3  Voľba hráča", (90, 190, 170), [
            "pripraviť: veže, stráže, hradby", "výkupné: 500 px × sila", "  × (1 + 0,5 × počet)",
            "  = koniec bez boja", "spojenci: +2–4 body,", "  oddiel vo vlne 2"]),
        ("4  Vyhodnotenie", (200, 110, 220), [
            "živo (hráč na svete):", "  3 vlny, integrita jadra,", "  ochrana blokov, max 10 min",
            "abstraktne (nikto tam):", "  p = logistic((D − A) / 3)", "  0,05–0,95, deterministický hod"]),
        ("5  Dôsledky", (230, 96, 86), [
            "odrazený: agresia −1, vplyv −0,05,", "  cooldown 10 dní, ceny −5 % / 3 dni",
            "úspešný: vplyv +0,05,", "  ceny +20 % / 5 dní, budovy ostanú",
            "výkupné: nepriateľstvo −0,30", "-> denník, vplyv a ceny"]),
    ]
    bw, gap = 360, (fw - 5 * 360) // 4
    by, bh = y + 100, 380
    for i, (title, col, lines) in enumerate(cols):
        bx = x + i * (bw + gap)
        d.rounded_rectangle([bx, by, bx + bw, by + bh], radius=14, fill=(22, 25, 35), outline=col, width=3)
        d.rounded_rectangle([bx, by, bx + bw, by + 52], radius=14, fill=col)
        d.rectangle([bx, by + 38, bx + bw, by + 52], fill=col)
        d.text((bx + 18, by + 10), title, font=fb, fill=(16, 16, 22))
        ly = by + 70
        for line in lines:
            d.text((bx + 18, ly), line, font=fs, fill=(206, 210, 224) if not line.startswith("  ") else INK_DIM)
            ly += 42
        if i < 4:
            ax0, ax1, ay = bx + bw + 8, bx + bw + gap - 8, by + bh // 2
            d.line([ax0, ay, ax1 - 10, ay], fill=INK_DIM, width=5)
            d.polygon([(ax1, ay), (ax1 - 18, ay - 12), (ax1 - 18, ay + 12)], fill=INK_DIM)
    # ransom shortcut arrow from column 3 to 5 under the boxes
    x3, x5 = x + 2 * (bw + gap) + bw // 2, x + 4 * (bw + gap) + bw // 2
    ry = by + bh + 34
    d.line([x3, by + bh + 4, x3, ry, x5, ry, x5, by + bh + 16], fill=(240, 170, 70), width=4, joint="curve")
    d.polygon([(x5, by + bh + 4), (x5 - 11, by + bh + 20), (x5 + 11, by + bh + 20)], fill=(240, 170, 70))
    lab = "výkupné preskočí vyhodnotenie"
    d.text(((x3 + x5) / 2 - fs.getlength(lab) / 2, ry + 8), lab, font=fs, fill=(240, 170, 70))

    # boss inventory table
    tx = x + fw + 90
    tw_ = w - fw - 90
    d.text((tx, y), "Inventár bossov", font=sfont(38, True), fill=INK)
    d.text((tx, y + 48), "docs/bosses.md 2.1  ·  vanilla + FU, overené v súboroch", font=sfont(22), fill=INK_DIM)
    groups = [
        ("Privolateľní (SB2 summon)", (90, 190, 120), [
            "Kostený drak (dragonboss) · Decoy Princess · úr. ≥ 4",
            "Shockhopper MK I (robotboss) · Inactive Robot · ≥ 3",
            "Dreadwing (penguinUfo) · Iron Beacon · ≥ 2"]),
        ("Príbehoví, bez summonu", (120, 140, 200), [
            "apeboss, crystalboss, spiderboss, kluexboss,",
            "eyeboss, cultistboss, swansong, guardian bossovia"]),
        ("Aktívni vo FU", (240, 170, 70), [
            "fleshtyrant, warbot (kandidát na vojnový stroj v1.0),",
            "shoggoth, bighairyfrankboss, precursorwarbot,",
            "kluexsentry2, infernusdroid"]),
        ("Siroty a nepoužité", (230, 96, 86), [
            "dollboss: FU sirota, kandidát na summon po teste",
            "warbot2, shoggoth2: bez spawnu",
            "tentaclecomet: nefunkčný (beta Ruin)",
            "jellyboss: odstránený, ostal iba skript"]),
    ]
    gy_ = y + 100
    for title, col, lines in groups:
        d.rounded_rectangle([tx, gy_, tx + tw_, gy_ + 44 + 32 * len(lines) + 10], radius=12, fill=(22, 25, 35),
                            outline=(52, 58, 78), width=2)
        d.rectangle([tx, gy_ + 10, tx + 8, gy_ + 44 + 32 * len(lines)], fill=col)
        d.text((tx + 26, gy_ + 8), title, font=fb, fill=col)
        ly = gy_ + 46
        for line in lines:
            d.text((tx + 26, ly), line, font=fs, fill=(206, 210, 224))
            ly += 32
        gy_ = ly + 20


SCREENS3 = [
    ("31_gang_dossier", "Spis gangu (úroveň 2)", "docs/gang-networks.md 8.2  ·  záložka Gangy, v0.5", scene_gang_dossier, [
        ("Záložka Gangy", "Nová záložka terminálu sb2_market; prepínač Spis / Mapa."),
        ("Zoznam gangov", "Klobúk vo farbe gangu, archetyp, pásmo sily slovom a farbou, úroveň intel (Fáma až "
                          "Úplný spis)."),
        ("Presná sila", "Od úrovne Spis presné % a rozpad šéf / poručíci / radoví, trend za 3 dni."),
        ("Chytený poručík", "Sivý portrét s pečiatkou DOPADEN, kto a kedy; jeho slot sa po 8 dňoch obsadí "
                            "povýšením a nový poručík je opäť neznámy."),
        ("Neznámi poručíci", "Siluety s otáznikom; „3 z 5 identifikovaných“ ukazuje, koľko spisu chýba."),
        ("Šéf", "Silueta, kým majú aspoň 2 poručíkov; šanca nástupcu sa ukáže až pri odhalenom šéfovi."),
        ("Pokrok a dopad", "Úkryty 1 z 3, body fámy (3 = fakt) a dôvod ceny na staniciach v území."),
        ("Zákazky a informátor", "Zákazky idú cez nástenku Peacekeeperov; informátor za pixely dá stopu, raz "
                                 "denne pre celú skupinku."),
        ("Kto to zistil", "Tooltip pri každom fakte: kto ho odhalil, kedy a z akého zdroja (zdieľaný intel "
                          "v co-op)."),
    ]),
    ("32_gang_map", "Mapa území gangov", "docs/gang-networks.md 3.3, 8.2  ·  canvas v termináli", scene_gang_map, [
        ("Fáma", "Iba rozmazaný kruh okolo sektora, bez presných systémov."),
        ("Stopa", "Známe systémy šrafované vo farbe gangu, „2 z ? systémov“."),
        ("Spis", "Ikona úkrytu (lebka) a piny poručíkov s vekom polohy (zelená čerstvá, oranžová zastaraná)."),
        ("Úplný spis", "Úkryt šéfa s korunkou, keď je šéf odhalený."),
        ("Zdržané konvoje", "Trasy cez územie sú oranžové, konvoj stojí +1 deň; príčina je v denníku."),
        ("Patrón", "Vlajka frakcie, ktorá gang platí (Apex pri žoldnieroch); odhalenie stojí patróna vplyv."),
        ("Dôvod ceny", "Tooltip stanice: „+12 % riziko pirátov (Steel Snakes)“, rovnaký text ako na trhu."),
    ]),
    ("33_boss_exposed", "Šéf odhalený: zákazka na šéfa", "docs/gang-networks.md 3.4–3.5, 4.3  ·  bounty systém",
     scene_boss_exposed, [
        ("Plagát ŠÉF", "Zákazka gang_boss na vanilla nástenke vo farbe gangu; cieľ v úkryte cez vanilla "
                       "capture_bounty."),
        ("Banner", "ŠÉF ODHALENÝ, keď gangu ostane najviac 1 poručík; okno 3 dni, potom sa skryje."),
        ("Portrét a úkryt", "Identita šéfa a svet úkrytu (Osiris III, safehouse) a deň, keď sa skryje."),
        ("Nástupca", "35 % = 0,5 × radoví / max + 0,2 za patróna; vyčistiť radových pred šéfom je vedomá "
                     "voľba."),
        ("Odmena", "Vanilla capstone základ (2 500 px, 25 bodov hodnosti) × FU násobok ranku."),
    ]),
    ("34_gang_weakening", "Ako gang slabne", "docs/gang-networks.md 3.1, 3.4, 5  ·  infografika, čísla podľa "
     "vzorca", scene_gang_weakening, [
        ("Odhalenie šéfa", "Po páde predposledného poručíka sa otvorí okno na šéfa."),
        ("Úlovky", "Poručík −9 bodov sily, radový −2,5; každý úlovok znižuje aj riziko na cenách."),
        ("Gang sa bráni", "Nábor radových každé 3 dni a povýšenie na voľný slot vracajú silu: tlak času."),
        ("Vendeta", "Pod 50 % sily a so živým šéfom gang ohlási odvetu: 3 dni riziko ×1,5 a dvojnásobné "
                    "zdržanie konvojov."),
        ("Koniec", "Po šéfovi rozpad alebo nástupca podľa radových, ktorí ostali; nástupca začína na sile "
                   "0,4 a intel Stopa."),
    ]),
]


@lru_cache(None)
def sfont(size, bold=False):
    for name in (("segoeuib.ttf" if bold else "segoeui.ttf"), ("DejaVuSans-Bold.ttf" if bold else "DejaVuSans.ttf")):
        for d in ("C:/Windows/Fonts", "/usr/share/fonts/truetype/dejavu", "/Library/Fonts"):
            p = os.path.join(d, name)
            if os.path.exists(p):
                return ImageFont.truetype(p, size)
    return font(size)  # last resort: the game font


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


def badge(d, cx, cy, n, r=19):
    d.ellipse([cx - r - 3, cy - r - 3, cx + r + 3, cy + r + 3], fill=(10, 10, 14))
    d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=ACCENT)
    f = sfont(int(r * 1.25), True)
    t = str(n)
    d.text((cx - f.getlength(t) / 2, cy - r * 0.78), t, font=f, fill=(20, 14, 6))


def legend_height(items, colw):
    f = sfont(24)
    hs = []
    for title, body in items:
        lines = swrap(title + " " + body, f, colw - 52)
        hs.append(len(lines) * 32 + 14)
    return hs


def sheet(shots, screens=None, title="Starbound 2.0 – mockupy v0.5+", subtitle=None, extra=None):
    """Presentation sheet: 2x2 screens with callouts and legends; extra = (height, draw(im, d, x, y, w))."""
    screens = screens or SCREENS
    subtitle = subtitle or ("In-game obrazovky zložené z reálnych assetov Starboundu (vanilla GUI, loď, parallax, "
                            "sprity) a artu terminálu sb2_market; text vo vanilla fonte hobo, čeština ako jazyk hry.")
    M, CW, G = 72, 1440, 80
    SW, SH = CW, CW * H // W
    k = SW / W
    width = 2 * M + 2 * CW + G
    colw = (CW - 40) // 2
    cells = []
    for (name, cap, ref, _, items), shot in zip(screens, shots):
        hs = legend_height(items, colw)
        half = (len(items) + 1) // 2
        lh = max(sum(hs[:half]), sum(hs[half:]))
        cells.append((name, cap, ref, items, shot, hs, half, 70 + SH + 30 + lh + 20))
    head = 236
    rows = [max(cells[0][7], cells[1][7]), max(cells[2][7], cells[3][7])]
    height = head + sum(rows) + 60 * 2 + 90 + (extra[0] + 84 if extra else 0)
    im = Image.new("RGB", (width, height), SHEET_BG)
    d = ImageDraw.Draw(im)
    d.text((M, 50), title, font=sfont(72, True), fill=INK)
    d.text((M, 140), subtitle, font=sfont(28), fill=INK_DIM)
    note = "mockup, čísla sú ilustračné"
    nf = sfont(26, True)
    nw = nf.getlength(note)
    d.rounded_rectangle([width - M - nw - 40, 58, width - M, 108], radius=25, outline=ACCENT, width=3)
    d.text((width - M - nw - 20, 64), note, font=nf, fill=ACCENT)
    y = head
    for r in range(2):
        for c in range(2):
            name, cap, ref, items, shot, hs, half, ch = cells[r * 2 + c]
            x = M + c * (CW + G)
            d.rounded_rectangle([x - 24, y - 24, x + CW + 24, y + rows[r] + 8], radius=18, fill=CARD,
                                outline=CARD_LINE, width=2)
            num = r * 2 + c + 1
            d.text((x, y), "%d  %s" % (num, cap), font=sfont(38, True), fill=INK)
            d.text((x, y + 48), ref, font=sfont(22), fill=INK_DIM)
            sy = y + 82
            scr = shot.render().resize((SW, SH), Image.LANCZOS).convert("RGB")
            im.paste(scr, (x, sy))
            d.rectangle([x - 1, sy - 1, x + SW, sy + SH], outline=(70, 76, 100), width=2)
            for n, mx, my in shot.marks:
                badge(d, x + mx * k, sy + my * k, n)
            ly = sy + SH + 30
            f, fb = sfont(24), sfont(24, True)
            for idx, (title, body) in enumerate(items):
                col = 0 if idx < half else 1
                if idx == half:
                    ly = sy + SH + 30
                lx = x + col * (colw + 40)
                badge(d, lx + 16, ly + 16, idx + 1, r=15)
                lines = swrap(title + " " + body, f, colw - 52)
                for li, line in enumerate(lines):
                    tx = lx + 46
                    if li == 0:
                        d.text((tx, ly), title, font=fb, fill=INK)
                        tx += fb.getlength(title + " ")
                        line = line[len(title) + 1:]
                    d.text((tx, ly + li * 32), line, font=f, fill=(206, 210, 224))
                ly += hs[idx]
        y += rows[r] + 60 + 24
    if extra:
        d.rounded_rectangle([M - 24, y - 24, width - M + 24, y + extra[0] + 8], radius=18, fill=CARD,
                            outline=CARD_LINE, width=2)
        extra[1](im, d, M, y, width - 2 * M)
    d.text((M, height - 70), "Generátor: prototypes/visual-mockup/render_real.py  ·  výstupy obsahujú originálne "
                             "herné assety, preto sú v out_real/ mimo gitu", font=sfont(22), fill=(110, 116, 136))
    return im


# ------------------------------------------------- sheet 4: boss kills in the log --
LOG_TABS = ["Trh", "Frakce", "Konvoje", "Deník"]
CTX = {"velitel": (196, 150, 246), "summon": GOLD, "mise": TEAL, "fu": ORANGE}
FITS = []   # (label, text, width, limit) collected for the overflow check


def fit(label, s, limit, size=8):
    """Overflow guard for labels with a fixed box (logTextWidth, columns)."""
    w = tw(s, size)
    if w > limit:
        FITS.append((label, s, w, limit))
    return s


def sb2_pane(shot, x, y, station, day, active="Deník"):
    """sb2_market pane as laid out in sb2_market_pane.config (488x324): sb2_tab row at gui y 288,
    Refresh / Lang next to it; screen y = pane top + 324 - gui y - height."""
    shot.paste(img("objects/sb2_market/sb2_market_bg.png"), x, y)
    shot.paste(img("objects/sb2_market/sb2_market_icon.png"), x + 4, y + 3)
    w = shot.text(x + 24, y + 7, "SB2 Market", WHITE)
    shot.text(x + 24 + w + 8, y + 7, "%s  ·  den %d" % (station, day), SUB)
    close_x(shot, x + 488 - 16, y + 5)
    for i, t in enumerate(LOG_TABS):
        on = t == active
        tx = x + 10 + 78 * i
        shot.paste(img("objects/sb2_market/sb2_tab%s.png" % ("_active" if on else "")), tx, y + 22)
        shot.text(tx + 38, y + 26, t, WHITE if on else SUB, anchor="m")
    sb2_button(shot, x + 330, y + 22, 60, "Obnovit", col=SUB)
    sb2_button(shot, x + 392, y + 22, 60, "Jazyk: CS", col=SUB)


def log_filters(shot, x, y, bosses=False):
    """Filter row at gui y 254 (logAll .. logConvoys) plus the proposed 'Přehled bossů' toggle."""
    for cap, bx, bw in (("vše", 10, 60), ("trh", 72, 60), ("frakce", 134, 60), ("bounty", 196, 60),
                        ("konvoje: skryté", 258, 120)):
        on = cap == "vše" and not bosses
        sb2_button(shot, x + bx, y + 56, bw, cap, "_press" if on else "", WHITE if on else SUB)
    sb2_button(shot, x + 382, y + 56, 92, "Přehled bossů", "_press" if bosses else "", GOLD if bosses else SUB)


def top_tooltip(shot, x, y, lines, w=None):
    """tooltip() drawn as an overlay, so the list labels under it do not show through."""
    w = w or max(tw(s) for s, _ in lines) + 14
    h = 10 * len(lines) + 8
    box = Image.new("RGBA", (w, h), (18, 18, 30, 255))
    dd = ImageDraw.Draw(box)
    dd.rectangle([0, 0, w - 1, h - 1], outline=(118, 122, 160, 255))
    dd.rectangle([1, 1, w - 2, 1], fill=(60, 62, 90, 255))
    shot.overlay(box, x, y, [(x + 7, y + 5 + 10 * i, s, c) for i, (s, c) in enumerate(lines)])


def af_icon(name):
    """Vanilla action figure object sprite (24x24), the game's own boss thumbnails."""
    return object_sprite("objects/actionfigure/%s/%saf.object" % (name, name))[0]


def thumb(rel, size=24, frame_name=None):
    """Boss sprite without an action figure (FU bosses): trimmed and boxed down to size."""
    im = trimmed(frame(rel, frame_name))
    k = min(size / im.size[0], size / im.size[1])
    return im.resize((max(1, round(im.size[0] * k)), max(1, round(im.size[1] * k))), Image.BOX)


def boss_portrait(shot, im, x, y, w=28, h=28, unknown=False):
    shot.paste(stretch(img(BB + "portrait_bg.png"), w, h, 3, 3, 3, 3), x, y)
    if unknown:
        sil = Image.new("RGBA", im.size, (14, 14, 30, 255))
        sil.putalpha(im.split()[3])
        im = sil
    shot.paste(im, x + (w - im.size[0]) // 2, y + (h - im.size[1]) // 2)
    if unknown:
        shot.text(x + w / 2, y + h / 2 - 4, "?", (150, 150, 190), size=10, anchor="m")


def log_row(shot, x, y, day, sev, cat, ctx, s_, selected=False, head_only=False):
    """One logList member: sb2_row_log bg 250x24, stripe at [1, 0], head (grey) and label."""
    bg = img("objects/sb2_market/sb2_row_log%s.png" % ("_selected" if selected else ""))
    stripe = img("objects/sb2_market/sb2_stripe_%d.png" % sev)
    if head_only:
        bg, stripe = bg.crop((0, 0, 250, 21)), stripe.crop((0, 0, 3, 21))
    shot.paste(bg, x, y)
    shot.paste(stripe, x + 1, y)
    parts = [("den %d  " % day, DIM), (cat, SEV[sev] if sev > 1 else SUB)]
    if ctx:
        parts.append(("  " + ctx, MUTE))
    shot.runs(x + 8, y + 3, parts)
    if not head_only:
        shot.text(x + 8, y + 13, fit("row", s_, 238), WHITE)


def scene_boss_log():
    shot = ship_scene(cam=40)
    me = humanoid("human", "male", "male3", 2, 3, chest="human/human-tier3", legs="human/human-tier3")
    place_figure(shot, me, 370, shot.floor)
    hud(shot)
    x, y = 76, 30
    sb2_pane(shot, x, y, "Fenrir hub", 168)
    shot.mark(1, x + 244 + 38, y + 46)
    log_filters(shot, x, y)
    ev = [(168, 3, "BOSS", "velitel", "Major Kruul poražen (Gamma, Miro, Vela)"),
          (168, 2, "FRAKCE", "", "Apex: agrese 2/5 (padl velitel)"),
          (167, 2, "BOSS", "privolaný", "Kostěný drak poražen (Gamma, Vela)"),
          (166, 2, "TRH", "", "Nedostatek léků na Fenrir hubu"),
          (165, 3, "BOSS", "mise", "Kluex Avatar poražen (Miro)"),
          (164, 2, "BOSS", "FU", "Shoggoth poražen (Gamma, Miro, Vela)"),
          (163, 1, "BOSS", "FU, 5. porážka", "Warbot poražen (Miro)"),
          (162, 2, "BOSS", "quest", "Dreadwing poražen (Vela)")]
    lx, ly = x + 8, y + 76                       # logArea rect [8, 52, 272, 248]
    for i, (day, sev, cat, ctx, s_) in enumerate(ev):
        log_row(shot, lx, ly + i * 25, day, sev, cat, ctx, s_, selected=i == 2, head_only=i == 7)
    vscroll(shot, lx + 252, ly, 196, 0.0, 0.3)
    shot.mark(2, lx - 6, ly + 12)                 # commander, s3
    shot.mark(3, lx - 6, ly + 2 * 25 + 12)        # summon, s2
    shot.mark(4, lx - 6, ly + 5 * 25 + 12)        # FU co-op kill
    # Kluex hover tooltip: mission context
    cursor(shot, lx + 120, ly + 4 * 25 + 14)
    top_tooltip(shot, lx + 112, ly + 4 * 25 + 26, [("Kluex Avatar  ·  úroveň 4", TEAL),
                                                ("poražen - mise Avianů", WHITE),
                                                ("první porážka v galaxii: kronika", GOLD),
                                                ("hráč: Miro", SUB)], w=150)
    shot.mark(5, lx + 112 + 150, ly + 4 * 25 + 30)
    # detail of the selected record (causeHeader [284, 248], causeLabel [284, 232], wrap 190)
    rx, rw = x + 284, 190
    shot.text(rx, y + 76, "PROČ SE TO STALO", TEAL)
    shot.text(rx + rw, y + 76, "#2211", MUTE, anchor="r")
    py_ = y + 88
    boss_portrait(shot, af_icon("bonedragon"), rx, py_)
    shot.text(rx + 34, py_ + 1, "Kostěný drak poražen", GOLD)
    shot.text(rx + 34, py_ + 11, fit("ctx", "- privolán (Decoy Princess)", rw - 34), WHITE)
    shot.text(rx + 34, py_ + 21, "Gamma IV, Fenrir systém", SUB)
    shot.mark(6, rx + rw + 4, py_ + 6)
    dy = py_ + 34
    for parts in ([("úroveň ", SUB), ("6", WHITE), ("   HP ", SUB), ("×1,5", GOLD), (" (2 hráči)", SUB)],
                  [("hráči: ", SUB), ("Gamma, Vela", WHITE)],
                  [("příčina: ", SUB), ("žádná, summon hráče", WHITE)],
                  [("dopad: ", SUB), ("frakce beze změny", WHITE)]):
        shot.runs(rx, dy, parts)
        dy += 10
    dy += 2
    shot.paste(row_bg(rw, 22, False), rx, dy)
    shot.rect(rx + 1, dy + 1, 2, 20, fill=GOLD + (255,))
    shot.runs(rx + 7, dy + 3, [("PŘEHLED BOSSŮ  ", TEAL), ("4. porážka", GOLD)])
    shot.text(rx + 7, dy + 12, "první: den 121 (Gamma)", WHITE)
    shot.mark(7, rx + rw + 4, dy + 10)
    dy += 28
    shot.text(rx, dy, "KONTEXT ZÁZNAMU", TEAL)
    dy += 11
    for tag, col, s_ in (("velitel", CTX["velitel"], "válka Apex × Floran, s 3"),
                         ("summon", CTX["summon"], "privolán objektem, s 2"),
                         ("mise", CTX["mise"], "mise Avianů, 1. porážka s 3"),
                         ("FU", CTX["fu"], "divočina / dungeon, s 1-2")):
        shot.rect(rx, dy + 2, 3, 3, fill=col + (255,))
        shot.text(rx + 7, dy, tag, col)
        shot.text(rx + 50, dy, fit("ctx2", s_, rw - 50), WHITE)
        dy += 10
    shot.mark(8, rx + rw + 4, dy - 30)
    # bottom row: logOlder [10, 32], logHide [352, 32] (wide)
    sb2_button(shot, x + 10, y + 278, 60, "Starší")
    sb2_button(shot, x + 352, y + 278, 120, "Skrýt deník: NE")
    shot.runs(x + 76, y + 282, [("Kronika: ", SUB), ("1 204 událostí", WHITE), ("   bossové: ", SUB),
                                ("23 porážek", WHITE), ("   0,5 / 4 MB", SUB)])
    return shot


def kruul_fig(facing=1):
    """Major Kruul: vanilla Apex commander uniform + navy trousers + beret, so he stands out from his escort."""
    fig = humanoid("apex", "male", "1", 3, 1, chest="apex/apexcommander", legs="apex/apexnavy", emote="annoyed.1")
    fig = fig.copy()
    fig.alpha_composite(frame(HATS + "beret/head.png", "normal"))
    return fig.transpose(Image.FLIP_LEFT_RIGHT) if facing < 0 else fig


def scene_commander_bar():
    shot = planet((96, 120, 170), (206, 178, 150))
    ground = 40
    gy = ground * 8
    fill_tiles(shot, "dirt", 0, ground, 80, 46, top_mod="grassy")
    place_object(shot, "objects/apex/sandbags/sandbags.object", 52 * 8, gy)
    place_object(shot, find_object("flagapex"), 69 * 8, gy)
    place_object(shot, find_object("metalbarrel1"), 73 * 8, gy)
    coop_party(shot, gy, (13 * 8, 19 * 8, 25 * 8))
    officer = lambda **k: humanoid("apex", k.get("g", "male"), "1", k.get("b", 1), 1, chest="apex/apexofficer",
                                   legs="apex/apexofficer", facing=-1, armor_hue=250)
    place_figure(shot, officer(), 48 * 8, gy)
    place_figure(shot, officer(g="female", b=2), 58 * 8, gy)
    kruul = kruul_fig(-1)
    kx = 62 * 8
    place_figure(shot, kruul, kx, gy)
    # beam-out shimmer reserved for the retreat at 15 %: hinted with the vanilla warp frame, faint
    bullet_im = img("projectiles/guns/bullets/standardbullet/standardbullet.png")
    for bxx, byy in ((240, gy - 22), (300, gy - 20), (360, gy - 23), (430, gy - 21)):
        shot.paste(bullet_im, bxx, byy)
    for bxx, byy in ((330, gy - 24), (280, gy - 22)):
        shot.paste(bullet_im.transpose(Image.FLIP_LEFT_RIGHT), bxx, byy)
    hud(shot, hp=0.47, chat=[("[SB2]", "Major Kruul (velitel Apexů) vstoupil do boje", (200, 160, 250)),
                             ("[SB2]", "3 hráči: HP ×2,0, ústup pod 0,15 HP", WHITE)], chat_bottom=H - 84)
    # F11: specialDamageBar for an NPC (vanilla art, interface.config offsets, name above with border)
    boss_bar(shot, "Major Kruul", 0.41)
    tick = W // 2 - 157 + int(314 * 0.15)
    shot.rect(tick, H - 32, 1, 11, fill=(255, 214, 92, 255))
    shot.text(tick, H - 20, "ústup 0,15", GOLD, size=7, anchor="m")
    tx, ty = quest_tracker(shot, "Velitel války: Major Kruul",
                           [("- Poraz velitele Apexů", WHITE), ("- Válka Apex × Floran, 6. den", SUB)], 0.0)
    shot.mark(1, W // 2 + 172, H - 28)
    shot.mark(2, kx + 12, gy - 54)
    shot.mark(3, tick - 40, H - 16)
    shot.mark(4, 31 * 8, gy - 30)
    shot.mark(5, 8, H - 112)
    shot.mark(6, W - 25 - 140, 43)
    return shot


FU_BOSS = "monsters/boss/"


def scene_boss_trophies():
    shot = ship_scene(cam=40)
    hud(shot)
    x, y = 76, 30
    sb2_pane(shot, x, y, "Fenrir hub", 168)
    log_filters(shot, x, y, bosses=True)
    stamp(shot, x + 382 + 20, y + 72, "NÁVRH", GOLD)
    shot.mark(1, x + 382 + 92 + 6, y + 60)
    cols = [("boss", 44), ("poraženo", 196), ("první porážka", 252), ("naposledy", 358)]
    for c, cx in cols:
        shot.text(x + 8 + cx, y + 90, c, TEAL)
    rows = [(af_icon("bonedragon"), "Kostěný drak", "vanilla · mise Glitchů, summon", "summon", 4,
             ("den 121", "Gamma"), ("den 167", "Gamma, Vela"), False),
            (af_icon("shockhoppermki"), "Shockhopper MK I", "vanilla · quest, summon", "summon", 3,
             ("den 98", "Gamma"), ("den 159", "Miro"), False),
            (af_icon("kluexavatar"), "Kluex Avatar", "vanilla · mise Avianů", "mise", 1,
             ("den 165", "Miro"), ("den 165", "Miro"), False),
            (thumb(FU_BOSS + "shoggoth/parts/shoggothchest.png"), "Shoggoth", "FU · divočina, dungeon", "fu", 2,
             ("den 150", "Vela"), ("den 164", "Gamma, Miro, Vela"), False),
            (bust(kruul_fig(), 1.0, 22, 22), "Major Kruul", "velitel Apexů · válka", "velitel", 1,
             ("den 168", "Gamma, Miro, Vela"), ("den 168", "bez ústupu"), False),
            (thumb(FU_BOSS + "eyeboss/parts/eye.png", 22), "? ? ?", "vanilla · finále", "mise", 0,
             None, None, True)]
    ry = y + 101
    for i, (icon, name, kind, ctx, n, first, last, unknown) in enumerate(rows):
        shot.paste(row_bg(456, 28, i == 0), x + 8, ry)
        shot.rect(x + 9, ry + 1, 2, 26, fill=(MUTE if unknown else CTX[ctx]) + (255,))
        boss_portrait(shot, icon, x + 14, ry, 26, 28, unknown=unknown)
        shot.text(x + 52, ry + 5, name, MUTE if unknown else WHITE)
        shot.text(x + 52, ry + 16, fit("kind", kind, 140), SUB)
        if unknown:
            shot.text(x + 204, ry + 10, "-", MUTE)
            shot.text(x + 260, ry + 10, "zatím neporažen", MUTE)
        else:
            shot.text(x + 204, ry + 8, "×%d" % n, GOLD, size=10)
            for (d_, who), cx in ((first, 260), (last, 366)):
                shot.text(x + cx, ry + 5, d_, WHITE)
                shot.text(x + cx, ry + 16, fit("who", who, 100), SUB)
        ry += 29
    shot.mark(2, x + 6, y + 101 + 14)
    shot.mark(3, x + 236, y + 101 + 10)
    shot.mark(4, x + 342, y + 101 + 3 * 29 + 10)
    shot.mark(5, x + 6, y + 101 + 5 * 29 + 14)
    sb2_button(shot, x + 10, y + 278, 84, "Řadit: počet", col=SUB)
    shot.runs(x + 102, y + 282, [("Poraženo ", SUB), ("9 z 24", WHITE), (" bossů   porážek ", SUB), ("18", WHITE),
                                ("   nejvíc: ", SUB), ("Gamma (11)", GOLD)])
    shot.text(x + 10, y + 300, "zdroj: boss.defeated v deníku + sb2_boss_state.stats, nic nového se neukládá",
              MUTE)
    shot.mark(6, x + 476, y + 302)
    return shot


def draw_boss_flow(fig, d):
    f, fb, fs, ft = sfont(25), sfont(28, True), sfont(23), sfont(44, True)
    d.text((70, 40), "Ako sa zabitie bossa dostane do denníka", font=ft, fill=INK)
    d.text((70, 100), "fork F12 entityDeath + F11 boss bar  ·  docs/bosses.md 3.3, 4.4  ·  docs/event-log.md 2, 6",
           font=f, fill=INK_DIM)

    def box(x, y, w, h, title, lines, col, n=None):
        d.rounded_rectangle([x, y, x + w, y + h], radius=14, fill=(22, 25, 35), outline=col, width=3)
        d.rounded_rectangle([x, y, x + w, y + 50], radius=14, fill=col)
        d.rectangle([x, y + 36, x + w, y + 50], fill=col)
        d.text((x + 16, y + 9), title, font=fb, fill=(16, 16, 22))
        ly = y + 64
        for line in lines:
            d.text((x + 16, ly), line, font=fs, fill=(206, 210, 224) if not line.startswith("  ") else INK_DIM)
            ly += 34
        if n:
            fig.mark(n, x + w - 4, y + 4)

    def arrow(x0, y0, x1, y1, col=INK_DIM, lab=None):
        d.line([x0, y0, x1, y1], fill=col, width=5)
        if x1 != x0:
            s = 1 if x1 > x0 else -1
            d.polygon([(x1, y1), (x1 - 18 * s, y1 - 12), (x1 - 18 * s, y1 + 12)], fill=col)
        else:
            s = 1 if y1 > y0 else -1
            d.polygon([(x1, y1), (x1 - 12, y1 - 18 * s), (x1 + 12, y1 - 18 * s)], fill=col)
        if lab:
            d.text(((x0 + x1) / 2 - fs.getlength(lab) / 2, min(y0, y1) - 36), lab, font=fs, fill=col)

    bw, gap = 400, 72
    xs = [70 + i * (bw + gap) for i in range(4)]
    y1, h1 = 170, 270
    y2, h2 = 630, 270
    box(xs[0], y1, bw, h1, "1  Monštrum / NPC zomrie", [
        "kdekoľvek: planéta, misia,", "  inštancia, dungeon", "smrť, nie despawn ani útek",
        "aj misijní bossovia vanilla", "  (Kluex, Ruin, drak, ...)"], (120, 140, 200), 1)
    box(xs[1], y1, bw, h1, "2  World skript: entityDeath", [
        "fork F12, 1 callback na svet", "  (nie skript v každom bossovi)",
        "entityId, typ, úroveň,", "útočníci, pozícia"], (90, 190, 170), 2)
    # decision
    cx, cy = xs[2] + bw // 2, y1 + h1 // 2
    r = 128
    d.polygon([(cx, cy - r), (cx + r + 70, cy), (cx, cy + r), (cx - r - 70, cy)], fill=(22, 25, 35),
              outline=GOLD, width=3)
    for i, (t_, fnt, col) in enumerate((("Je to boss?", fb, GOLD), ("typ v sb2_bosses", fs, INK),
                                        ("config: tracked", fs, INK), ("vanilla + FU, JSON", fs, INK_DIM))):
        d.text((cx - fnt.getlength(t_) / 2, cy - 68 + i * 34), t_, font=fnt, fill=col)
    fig.mark(3, cx + r + 20, cy - 60)
    box(xs[3], y1, bw, h1, "4  Report zo sveta", [
        "report_id = boss:<svet>:<id>", "kontext: summon / misia /", "  divočina / veliteľ",
        "hráči = útočníci + okruh", "outbox hráča (ako bounty)"], (240, 170, 70), 4)
    arrow(xs[0] + bw + 8, y1 + h1 // 2, xs[1] - 8, y1 + h1 // 2)
    arrow(xs[1] + bw + 8, y1 + h1 // 2, cx - r - 74, y1 + h1 // 2)
    arrow(cx + r + 74, y1 + h1 // 2, xs[3] - 8, y1 + h1 // 2, GREEN, "áno")
    # no branch
    d.line([cx, cy + r + 6, cx, cy + r + 40], fill=(150, 90, 90), width=5)
    d.text((cx + 14, cy + r + 4), "nie", font=fs, fill=(230, 120, 110))
    nb = cy + r + 40
    d.rounded_rectangle([cx - 190, nb, cx + 190, nb + 80], radius=12, fill=(40, 26, 30),
                        outline=(150, 90, 90), width=2)
    d.text((cx - 174, nb + 8), "ignorovať: 1 lookup v tabuľke", font=fs, fill=INK)
    d.text((cx - 174, nb + 42), "bežné monštrá nič nestoja", font=fs, fill=INK_DIM)
    # row 2, right to left
    box(xs[3], y2, bw, h2, "5  Universe host", [
        "dedupe podľa report_id", "co-op: 3 hráči pošlú,", "  zapíše sa 1 záznam",
        "denný strop, stats.defeated", "prvé zabitie typu = s 3"], (200, 110, 220), 5)
    box(xs[2], y2, bw, h2, "6  Denník: boss.defeated", [
        "s 3: veliteľ, 1. porážka", "s 2: summon, FU boss", "s 1: opakovaný FU boss",
        "c = vojna / zákazka / nájazd", "sub = pl:<hráč> × max 3"], (230, 96, 86), 6)
    box(xs[1], y2, bw, h2, "7  Zrkadlo klientom", [
        "F4 mirror l/<n>, lm", "eventual consistency", "hráči bez hostiteľa", "  vidia rovnaký riadok"],
        (120, 200, 255), 7)
    box(xs[0], y2, bw, h2, "8  Deník a Prehľad bossov", [
        "terminál sb2_market", "riadok, pruh, detail", "Prehľad bossov (návrh)",
        "  = agregácia záznamov"], (120, 226, 110), 8)
    arrow(xs[3] + bw // 2, y1 + h1 + 8, xs[3] + bw // 2, y2 - 8)
    arrow(xs[3] - 8, y2 + h2 // 2, xs[2] + bw + 8, y2 + h2 // 2)
    arrow(xs[2] - 8, y2 + h2 // 2, xs[1] + bw + 8, y2 + h2 // 2)
    arrow(xs[1] - 8, y2 + h2 // 2, xs[0] + bw + 8, y2 + h2 // 2)
    d.text((70, 966), "F11 (boss bar pre NPC) je iba UI v boji: veliteľ vyzerá ako boss, do denníka nič "
                      "nepridáva.", font=fs, fill=INK_DIM)
    d.text((70, 1006), "Bez F12 (vanilla / S-B): iba summon cez encounter stagehand (polling HP 1 Hz); "
                       "misijní a FU bossovia by sa nezapísali.", font=fs, fill=INK_DIM)


def scene_boss_flow():
    return Figure(draw_boss_flow)


SCREENS4 = [
    ("41_boss_log", "Deník: porážky bossov medzi udalosťami", "docs/event-log.md 2–3, docs/bosses.md 4.4  ·  F12",
     scene_boss_log, [
        ("Záložka Deník", "Rozloženie podľa sb2_market_pane.config: záložky sb2_tab, filtre, logList 250x24 so "
                          "šedou hlavičkou, Starší a Skrýt dole."),
        ("Veliteľ (s 3)", "Major Kruul, červený pruh: porážka veliteľa mení vojnu, preto kronika; co-op zabitie "
                          "vypíše troch hráčov."),
        ("Privolaný boss (s 2)", "Kostený drak zo summonu, zlatý pruh; vybraný riadok."),
        ("FU boss", "Shoggoth z FU v divočine, traja hráči = jeden záznam. Opakovaný Warbot je už iba s 1 (šedý)."),
        ("Misijný boss", "Tooltip pri Kluexovi: kontext mise Avianov; prvá porážka v galaxii ide do kroniky."),
        ("Detail záznamu", "Portrét z vanilla akčnej figúrky, kontext „privolán (Decoy Princess)“, svet, úroveň, "
                           "HP násobok a hráči. Portrét je návrh, dnešný causeLabel je iba text."),
        ("Väzba na Prehľad", "Koľkatá porážka a kto bol prvý; počíta sa zo záznamov a stats."),
        ("Kontext záznamu", "Ako sa líši veta a závažnosť: veliteľ, summon, misia, FU boss."),
    ]),
    ("42_commander_bar", "Veliteľ vojny v boji s boss barom", "docs/bosses.md 3.2.1  ·  fork F11", scene_commander_bar, [
        ("Boss bar pre NPC (F11)", "Vanilla specialDamageBar s menom „Major Kruul“; dnes ho majú iba monštrá. "
                                   "Pozícia podľa interface.config: dole v strede, nie hore."),
        ("Veliteľ sb2_commander", "Vanilla uniforma Apex commander s baretkou, eskorta dvoch dôstojníkov "
                                  "vo farbe frakcie, vlajka Apex pri pieskových vreciach."),
        ("Ústup pri 15 %", "Značka na bare (návrh): pod 15 % HP sa veliteľ odteleportuje, výsledok escaped "
                           "a polovičný efekt."),
        ("Co-op", "Traja hráči v boji: HP ×2,0; denník neskôr vypíše všetkých troch."),
        ("Chat", "Oznámenie vstupu veliteľa a co-op násobku, i18n; náhrada za bar bez F11."),
        ("Zákazka", "Vanilla quest tracker bounty arcu Veliteľ vojny."),
    ]),
    ("43_boss_trophies", "Prehľad bossov (trofeje)", "NÁVRH  ·  odvodené z denníka, bez nového úložiska",
     scene_boss_trophies, [
        ("Prepínač", "Nové tlačidlo „Přehled bossů“ v rade filtrov Deníku (návrh, nie je v pane configu)."),
        ("Riadok bossa", "Portrét (vanilla akčná figúrka, FU sprite, veliteľ ako NPC), pôvod a farba kontextu."),
        ("Počet porážok", "Z sb2_boss_state.stats.defeated (už navrhnuté v bosses.md 4.3)."),
        ("Prvá a posledná", "Prvá porážka je s 3, takže prežije kompakciu denníka; posledná z hot ringu."),
        ("Neporazení", "Silueta s otáznikom, meno skryté, kým ho niekto neporazí (Heart of Ruin)."),
        ("Zdroj dát", "Iba agregácia boss.defeated a stats; žiadny nový perzistentný kľúč."),
    ]),
    ("44_boss_flow", "Tok: od smrti bossa po Deník", "fork F12 entityDeath  ·  infografika", scene_boss_flow, [
        ("Smrť", "Každá smrť monštra alebo NPC, aj v misiách a dungeonoch; despawn sa nepočíta."),
        ("Hook F12", "Jeden world callback entityDeath vo forku namiesto skriptu v každom bossovi."),
        ("Je to boss?", "Typ v sb2_bosses.config (tracked, vanilla + FU, data-driven); ostatné sa zahodia."),
        ("Report", "report_id = boss:<svet>:<entity>, kontext a hráči; cez outbox ako bounty report."),
        ("Dedupe", "Universe host zapíše co-op zabitie raz; denný strop a štatistika."),
        ("Záznam", "boss.defeated so závažnosťou podľa kontextu a príčinami (vojna, zákazka)."),
        ("Zrkadlo", "F4 mirror, eventual consistency pre všetkých hráčov."),
        ("Deník", "Riadok, detail a Prehľad bossov v termináli."),
    ]),
]


if __name__ == "__main__":
    if not os.path.exists(FONT_PATH):
        sys.exit("hobo.ttf not found in %s (pass the unpacked vanilla assets path)" % ASSETS)
    shots = []
    for name, _, _, fn, _ in SCREENS:
        shot = fn()
        save(shot, name)
        shots.append(shot)
    sheet(shots).save(os.path.join(OUT, "sb2_mockup_sheet.png"))
    shots2 = []
    for name, _, _, fn, _ in SCREENS2:
        shot = fn()
        save(shot, name)
        shots2.append(shot)
    sheet(shots2, SCREENS2, "Starbound 2.0 – bossovia a nájazdy",
          "Privolateľní bossovia, bossovia viazaní na vojny a nájazdy na kolónie hráča; reálne assety vanilla a FU, "
          "text vo vanilla fonte hobo, čeština ako jazyk hry.",
          extra=(770, raid_flow_and_bosses)).save(os.path.join(OUT, "sb2_mockup_sheet_2.png"))
    shots3 = []
    for name, _, _, fn, _ in SCREENS3:
        shot = fn()
        save(shot, name)
        shots3.append(shot)
    sheet(shots3, SCREENS3, "Starbound 2.0 – siete gangov",
          "Gangy s poručíkmi a šéfom, intel ako fog of war, dôsledky na cenách a konvojoch; reálne vanilla assety "
          "a art terminálu sb2_market, text vo fonte hobo.").save(os.path.join(OUT, "sb2_mockup_sheet_3.png"))
    shots4 = []
    for name, _, _, fn, _ in SCREENS4:
        shot = fn()
        save(shot, name)
        shots4.append(shot)
    sheet(shots4, SCREENS4, "Starbound 2.0 – bossovia v denníku",
          "Každé zabitie bossa (vanilla misie, summon, FU, velitelia) do denníka galaxie cez fork hook entityDeath "
          "(F12) a boss bar pre NPC (F11); reálne assety vanilla a FU, text vo fonte hobo.").save(
        os.path.join(OUT, "sb2_mockup_sheet_4.png"))
    for label, s_, w_, lim in FITS:
        print("OVERFLOW %s: %r %d > %d" % (label, s_, w_, lim))
    print("ok")
