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
    for root in (ASSETS, MOD):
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
            for root in (ASSETS, MOD):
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

    def text(self, x, y, s, col=WHITE, size=8, anchor="l"):
        """Label with its cap top at native (x, y). anchor l / m / r."""
        if anchor == "m":
            x -= tw(s, size) / 2
        elif anchor == "r":
            x -= tw(s, size)
        self.texts.append((x, y, s, col, size))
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
        for x, y, s, col, size in self.texts:
            d.text((round(x * SCALE), round(y * SCALE)), s, font=font(size * SCALE), fill=col)
        return big

    def render_native(self):
        """640x360 = interface scale 1: the same labels drawn with hobo at 8 px.
        (Lowercase diacritics survive; capital carons get cramped, as in the engine.)"""
        out = self.base.copy()
        d = ImageDraw.Draw(out)
        d.fontmode = "1"
        for x, y, s, col, size in self.texts:
            d.text((round(x), round(y)), s, font=font(size), fill=col)
        return out


# --------------------------------------------------------------- humanoids --
SPECIES = {}


def species(name):
    if name not in SPECIES:
        SPECIES[name] = jload("species/%s.species" % name)
    return SPECIES[name]


def humanoid(race="human", gender="male", hair="1", body_color=2, hair_color=1,
             chest=None, legs=None, facing=1, emote="idle.1"):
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

    layers.append(part(base + "backarm.png", "idle.1", body_map))
    if chest:
        layers.append(frame("items/armors/%s/bsleeve.png" % chest, "idle.1"))
    layers.append(part(base + "%sbody.png" % g, "idle.1", body_map))
    if legs:
        layers.append(frame("items/armors/%s/pants.png" % legs, "idle.1"))
    if chest:
        try:
            layers.append(frame("items/armors/%s/chest%s.png" % (chest, g[0]), "idle.1"))
        except FileNotFoundError:
            layers.append(frame("items/armors/%s/chest.png" % chest, "idle.1"))
    layers.append(part(base + "%shead.png" % g, "normal", body_map))
    layers.append(part(base + "emote.png", emote, body_map))
    try:
        layers.append(part(base + "%s/%s.png" % (hair_group, hair), "normal", hair_map))
    except FileNotFoundError:
        pass
    layers.append(part(base + "frontarm.png", "idle.1", body_map))
    if chest:
        layers.append(frame("items/armors/%s/fsleeve.png" % chest, "idle.1"))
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


def hud(shot, name="Gamma", hp=0.82, en=0.64, food=0.7, chat=None, selected=0):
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
        y = H - 8 - 10 * len(chat)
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


def scene_bounty_board():
    shot = ship_scene(cam=150, with_terminal=False)
    hud(shot)
    BB = "interface/scripted/bountyboard/"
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
    x = px + 172 - tw("Vyšetři gang Lebka poblíž Fenrir hub") / 2
    shot.runs(x, py + PH - 258 - 3, [("Vyšetři gang ", WHITE), ("Lebka", (255, 255, 0)), (" poblíž ", WHITE),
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
    captain = humanoid("apex", "male", "1", 1, 1, chest="apex/apexofficer", legs="apex/apexofficer")
    poster(shot, *slot(1, 2, True), "FBBC64", True, "Durn Lebka", thug, "CENNÝ CÍL", title_img=3)
    poster(shot, *slot(2, 2, False), "7CBAF4", False, "Kruk", thief, title_img=5)
    # SB2 faction contract: large poster recoloured to Peacekeeper red, text title instead of WANTED
    red = recolor(img(BB + "poster_large_F77EC8.png"), {"f77ec8": "e8564a", "7cbaf4": "f6c45a"})
    fx, fy = slot(3, 2, True)
    shot.rect(fx - 2, fy - 2, 71, 97, outline=(255, 214, 92, 255))
    poster(shot, fx, fy, "F77EC8", True, "Kapitán blokády", captain, "FRAKČNÍ", title_text="ZAKÁZKA",
           art=red, name_col=(246, 196, 90))
    shot.mark(1, fx + 78, fy + 30)
    poster(shot, *slot(1, 1, False), "BCE68A", False, "Sela Vorn", avian, title_img=8)
    poster(shot, *slot(2, 1, False), "F77EC8", False, "Bzz-7", glitch, title_img=2)
    poster(shot, *slot(3, 1, False), "FBBC65", False, "Jeb Sloan", novakid, title_img=13)
    shot.mark(2, slot(1, 2, True)[0] - 10, slot(1, 2, True)[1] + 30)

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


def sky(top, bottom):
    bg = Image.new("RGBA", (W, H))
    d = ImageDraw.Draw(bg)
    for y in range(H):
        t = min(1.0, y / 260)
        d.line([0, y, W, y], fill=tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3)) + (255,))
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


def scene_raid():
    shot = Shot(sky((40, 30, 70), (214, 120, 92)))
    fb = img("parallax/images/forestback/base/1.png")
    shot.paste(fb.crop((60, 30, 60 + W, 600)), 0, 96)
    ground = 40  # tile row of the surface (y = 320)
    gy = ground * 8
    # house: background wood wall, foreground roof and floor
    hx0, hx1 = 38, 58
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
    for name, x in (("woodenlamp1", 41 * 8), ("woodenlamp1", 55 * 8), ("flaghuman", 64 * 8), ("metalbarrel1", 61 * 8)):
        try:
            place_object(shot, find_object(name), x, gy)
        except Exception as ex:
            print("skip", name, ex)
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


def sheet(shots):
    M, CW, G = 72, 1440, 80
    SW, SH = CW, CW * H // W
    k = SW / W
    width = 2 * M + 2 * CW + G
    colw = (CW - 40) // 2
    cells = []
    for (name, cap, ref, _, items), shot in zip(SCREENS, shots):
        hs = legend_height(items, colw)
        half = (len(items) + 1) // 2
        lh = max(sum(hs[:half]), sum(hs[half:]))
        cells.append((name, cap, ref, items, shot, hs, half, 70 + SH + 30 + lh + 20))
    head = 236
    rows = [max(cells[0][7], cells[1][7]), max(cells[2][7], cells[3][7])]
    height = head + sum(rows) + 60 * 2 + 90
    im = Image.new("RGB", (width, height), SHEET_BG)
    d = ImageDraw.Draw(im)
    d.text((M, 50), "Starbound 2.0 – mockupy v0.5+", font=sfont(72, True), fill=INK)
    d.text((M, 140), "In-game obrazovky zložené z reálnych assetov Starboundu (vanilla GUI, loď, parallax, sprity) "
                     "a artu terminálu sb2_market; text vo vanilla fonte hobo, čeština ako jazyk hry.",
           font=sfont(28), fill=INK_DIM)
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
    d.text((M, height - 70), "Generátor: prototypes/visual-mockup/render_real.py  ·  výstupy obsahujú originálne "
                             "herné assety, preto sú v out_real/ mimo gitu", font=sfont(22), fill=(110, 116, 136))
    return im


if __name__ == "__main__":
    if not os.path.exists(FONT_PATH):
        sys.exit("hobo.ttf not found in %s (pass the unpacked vanilla assets path)" % ASSETS)
    shots = []
    for name, _, _, fn, _ in SCREENS:
        shot = fn()
        save(shot, name)
        shots.append(shot)
    sheet(shots).save(os.path.join(OUT, "sb2_mockup_sheet.png"))
    print("ok")
