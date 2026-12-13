"""Generates small boss icons for the boss overview (Journal tab, sb2_market terminal).

13 bosses in mod/configs/sb2_boss_registry.config have no vanilla action-figure icon. This script
cuts a representative frame from each boss's real sprite (unpacked vanilla / FU assets, read only),
composites multi-part monsters the way their .animation stacks them, crops to content and shrinks
the result into a 16x16 icon: area downscale (premultiplied alpha), hard alpha, a dark 1 px outline
like the vanilla action-figure icons. Tiny derived icons only, shipped next to the game assets
(the same way FU ships art derived from vanilla).

Run (Pillow, without -I so user site-packages load):
  python prototypes/sprites/draw_boss_icons.py              writes mod/interface/sb2_bosses/*.png
  python prototypes/sprites/draw_boss_icons.py --sheet OUT  also a 4x contact sheet of all registry icons
Env: SB2_VANILLA_DIR, SB2_FU_DIR (defaults C:/Users/rasti/sb_vanilla_unpacked, C:/Users/rasti/fu_unpacked).
The icon paths are set by hand in the registry ("icon" : "/interface/sb2_bosses/<id>.png");
tools/test_boss_icons.py checks that every path exists.
"""
import argparse
import json
import os
import re
import sys

from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
VANILLA = os.environ.get("SB2_VANILLA_DIR", "C:/Users/rasti/sb_vanilla_unpacked")
FU = os.environ.get("SB2_FU_DIR", "C:/Users/rasti/fu_unpacked")
OUT_DIR = os.path.join(ROOT, "mod", "interface", "sb2_bosses")
REGISTRY = os.path.join(ROOT, "mod", "configs", "sb2_boss_registry.config")

SIZE = 16                      # icon canvas (the boss row icon cell is 16x16)
OUTLINE = (24, 20, 28, 255)    # dark outline like the action-figure icons
ALPHA_CUT = 110                # alpha threshold after the downscale
HEART_CROP = 92                # half size of the square cut around the Heart of Ruin eye (px)


def strip_comments(text):
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    return "\n".join(re.sub(r"^(([^\"]|\"([^\"\\]|\\.)*\")*?)//.*$", r"\1", line) for line in text.split("\n"))


def asset(path):
    """Asset path -> file on disk (FU overrides vanilla when both have it)."""
    for base in (FU, VANILLA):
        p = os.path.join(base, path.lstrip("/"))
        if os.path.isfile(p):
            return p
    raise SystemExit("asset not found: %s (unpacked vanilla / FU missing?)" % path)


def frame(path, name=None, frames_of=None):
    """Cut frame `name` of a sprite sheet using its .frames (or default.frames) frameGrid;
    frames_of: take the grid of another sheet (a fullbright overlay uses its base sheet's .frames)."""
    im = Image.open(asset(path)).convert("RGBA")
    if name is None:
        return im
    cands = []
    for base in (FU, VANILLA):   # FU may override the png but keep vanilla's .frames
        file = os.path.join(base, (frames_of or path).lstrip("/"))
        cands += [os.path.splitext(file)[0] + ".frames", os.path.join(os.path.dirname(file), "default.frames")]
    for cand in cands:
        if not os.path.isfile(cand):
            continue
        with open(cand, encoding="utf-8-sig") as fh:
            cfg = json.loads(strip_comments(fh.read()))
        name = (cfg.get("aliases") or {}).get(name, name)
        grid = cfg.get("frameGrid") or {}
        w, h = grid["size"]
        for r, row in enumerate(grid.get("names") or []):
            for c, n in enumerate(row or []):
                if n == name:
                    return im.crop((c * w, r * h, c * w + w, r * h + h))
        raise SystemExit("frame %s not in %s" % (name, cand))
    raise SystemExit("no .frames for %s" % path)


def stack(layers):
    """Composite layers [(image, dx, dy)] centred on a common origin; dx/dy in pixels, +y up."""
    w = max(im.size[0] + 2 * abs(dx) for im, dx, dy in layers)
    h = max(im.size[1] + 2 * abs(dy) for im, dx, dy in layers)
    out = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    for im, dx, dy in layers:
        x = (w - im.size[0]) // 2 + dx
        y = (h - im.size[1]) // 2 - dy
        out.alpha_composite(im, (x, y))
    return out


def crop_content(im, box=None):
    if box is not None:
        im = im.crop(box)
    bbox = im.getchannel("A").point(lambda a: 255 if a > 8 else 0).getbbox()
    return im.crop(bbox) if bbox else im


def iconify(src, size=SIZE, boost=1.15):
    """Fit src into size-2 (room for the outline), hard alpha, outline, centred on a size canvas."""
    inner = size - 2
    scale = min(inner / src.size[0], inner / src.size[1], 1.0)
    w, h = max(1, round(src.size[0] * scale)), max(1, round(src.size[1] * scale))
    small = src.resize((w, h), Image.LANCZOS if scale < 1 else Image.NEAREST, reducing_gap=None)
    px = small.load()
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            if a < ALPHA_CUT:
                px[x, y] = (0, 0, 0, 0)
            else:
                px[x, y] = (min(255, int(r * boost)), min(255, int(g * boost)), min(255, int(b * boost)), 255)
    canvas = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    ox, oy = (size - w) // 2, size - 1 - h if h < inner else 1   # stand on the bottom edge like a figure
    canvas.alpha_composite(small, (ox, oy))
    cp = canvas.load()
    solid = [[cp[x, y][3] > 0 for x in range(size)] for y in range(size)]
    for y in range(size):
        for x in range(size):
            if solid[y][x]:
                continue
            if any(0 <= x + dx < size and 0 <= y + dy < size and solid[y + dy][x + dx]
                   for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1))):
                cp[x, y] = OUTLINE
    return canvas


def fullbright(path, base_frame, name):  # base_frame: the fullbright sheet
    """Base frame + its fullbright overlay (same grid)."""
    return stack([(frame(path, name), 0, 0), (frame(base_frame, name, frames_of=path), 0, 0)])


# ------------------------------------------------------------------------------------- bosses --
def heartofruin():
    # eyeboss: eye (z20, offset -8.375 tiles) behind its lid (z60, +3.75 tiles): 97 px apart; square crop on the eye
    lid = frame("/monsters/boss/eyeboss/parts/eyelid.png", "idle.1")
    eye = frame("/monsters/boss/eyeboss/parts/eye.png", "idle.1")
    im = stack([(eye, 0, -97), (lid, 0, 0)])
    cx, cy = im.size[0] // 2, im.size[1] // 2 + 97
    r = HEART_CROP
    im = im.crop((cx - r, cy - r, cx + r, cy + r))
    mask = Image.new("L", im.size, 0)
    ImageDraw.Draw(mask).ellipse((0, 0, 2 * r - 1, 2 * r - 1), fill=255)   # round, not a square tile
    im.putalpha(Image.composite(im.getchannel("A"), mask, mask))
    return crop_content(im)


def nuru():
    # Nuru (npc): the vanilla chat-bubble portrait, left half
    im = frame("/interface/chatbubbles/nuru.png")
    return crop_content(im, (0, 0, im.size[0] // 2, im.size[1]))


def ancientguardian():
    # guardianboss parts share a 64x80 grid; z order from guardianboss.animation: leftleg 3,
    # bodyfullbright 4, body 5, headfullbright 6, head 7, hip 8, rightleg 11. The icon keeps the head
    # and torso (the totem face is what players remember); legs would make it a thin stick at 16 px.
    d = "/monsters/boss/guardianboss/parts/"
    f = lambda part, img: (frame(d + part + "/" + img + ".png", "idle.1"), 0, 0)
    im = crop_content(stack([f("body", "bodyfullbright"), f("body", "body"), f("head", "cyclopsfullbright"),
                             f("head", "cyclops"), f("hip", "round")]))
    return im.crop((0, 0, im.size[0], min(im.size[1], im.size[0] + 4)))


def fleshtyrant():
    # alienboss: robot body + arm, same 96x72 grid and offset
    d = "/monsters/boss/alienboss/robot/"
    return crop_content(stack([(frame(d + "robotbody.png", "idle.1"), 0, 0), (frame(d + "robotarm.png", "idle.1"), 0, 0)]))


def dollface():
    d = "/monsters/boss/dollboss/parts/"
    return crop_content(stack([(frame(d + "hair.png", "idle.1"), 0, 0), (frame(d + "head.png", "idle"), 0, 0)]))


def pyrobot():
    d = "/monsters/boss/infernusbot/"
    # infernusdroid.animation has a single body part: the fullbright sheet is unused
    return crop_content(frame(d + "infernusdroid.png", "idle.1"))


def megarachnid():
    return crop_content(frame("/monsters/boss/megaspider/bighairyfrank2.png", "fly.1"))


def precursorwarbot():
    d = "/monsters/boss/precursorwarbot/"
    return crop_content(frame(d + "precursorwarbot.png", "idle.1"))


def warbot():
    return crop_content(frame("/monsters/boss/warbot/warbot.png", "idle.1"))


def ocumera():
    # the frame with the eye wide open (fire wind-down), the boss's signature look
    return crop_content(frame("/monsters/flyers/ocumera/ocumera.png", "firewinddown.3"))


def ancientcannon():
    # futwigun: body, bodyfullbright, turret (+0.25 tiles = 2 px right), turretfullbright
    d = "/monsters/space/futwigun/"
    return crop_content(stack([(frame(d + "body.png", "idle.1"), 0, 0), (frame(d + "bodyfullbright.png", "idle.1", d + "body.png"), 0, 0),
                               (frame(d + "turret.png", "idle.1"), 2, 0), (frame(d + "turretfullbright.png", "idle.1", d + "turret.png"), 2, 0)]))


def fatalcircuit():
    return crop_content(frame("/monsters/walkers/fatalcircuit/fatalcircuit.png", "idle.1"))


def letheiaboss():
    # Letheia boss is a random hylotl npc: use the Letheia corporation sign icon instead
    return crop_content(frame("/objects/hylotl/letheiasign/letheiasignicon.png"))


BOOST = {"megarachnid": 1.6, "ancientcannon": 1.3}   # dark sprites on the dark row background

BOSSES = [heartofruin, nuru, ancientguardian, fleshtyrant, dollface, pyrobot, megarachnid, precursorwarbot,
          warbot, ocumera, ancientcannon, fatalcircuit, letheiaboss]


def registry_icons():
    with open(REGISTRY, encoding="utf-8") as fh:
        cfg = json.load(fh)
    seen, out = set(), []
    for b in cfg["bosses"]:
        if b["id"] in seen:
            continue
        seen.add(b["id"])
        out.append((b["id"], b.get("icon")))
    return out


def find_icon(path):
    for base in (os.path.join(ROOT, "mod"), FU, VANILLA):
        p = os.path.join(base, path.lstrip("/"))
        if os.path.isfile(p):
            return p
    return None


def contact_sheet(path, zoom=4):
    items = registry_icons()
    cols, cell = 5, SIZE * zoom + 16
    rows = (len(items) + cols - 1) // cols
    sheet = Image.new("RGBA", (cols * cell, rows * (cell + 12)), (32, 32, 36, 255))
    draw = ImageDraw.Draw(sheet)
    for k, (bid, icon) in enumerate(items):
        x, y = (k % cols) * cell + 8, (k // cols) * (cell + 12) + 8
        draw.rectangle((x - 1, y - 1, x + SIZE * zoom, y + SIZE * zoom), fill=(52, 66, 84, 255))
        p = find_icon(icon) if icon else find_icon("/objects/sb2_market/sb2_boss_icon.png")
        im = Image.open(p).convert("RGBA")
        big = im.resize((im.size[0] * zoom, im.size[1] * zoom), Image.NEAREST)
        sheet.alpha_composite(big, (x + (SIZE * zoom - big.size[0]) // 2, y + (SIZE * zoom - big.size[1]) // 2))
        draw.text((x, y + SIZE * zoom + 2), bid[:14], fill=(220, 220, 220, 255))
    sheet.save(path)
    print("wrote", path)


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--sheet", help="also write a 4x contact sheet of all registry boss icons")
    ap.add_argument("--raw", help="debug: write the cropped source composites (before shrinking) here")
    args = ap.parse_args(argv)
    os.makedirs(OUT_DIR, exist_ok=True)
    raws = []
    for fn in BOSSES:
        src = fn()
        raws.append(src)
        icon = iconify(src, boost=BOOST.get(fn.__name__, 1.15))
        out = os.path.join(OUT_DIR, fn.__name__ + ".png")
        icon.save(out)
        print("wrote", os.path.relpath(out, ROOT), "from", "%dx%d" % src.size)
    if args.raw:
        h = max(r.size[1] for r in raws)
        sheet = Image.new("RGBA", (sum(r.size[0] + 8 for r in raws), h), (60, 60, 70, 255))
        x = 0
        for r in raws:
            sheet.alpha_composite(r, (x, h - r.size[1]))
            x += r.size[0] + 8
        sheet.save(args.raw)
    if args.sheet:
        contact_sheet(args.sheet)
    return 0


if __name__ == "__main__":
    sys.exit(main())
