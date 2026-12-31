#!/usr/bin/env python3
"""13x13 layer toggle buttons of the galaxy map (docs/galaxy-map.md 2.7).
Writes mod/interface/sb2/map/layerbutton.png + .frames. Columns: on, off, hover; rows: layers.
Glyphs and colours match prototypes/visual-mockup/render_galaxy_map.py. Needs Pillow."""
import json
import os

from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OUT = os.path.join(ROOT, "mod", "interface", "sb2", "map")
G_HI, G_MID, G_DK, BLACK = (23, 178, 0, 255), (35, 110, 14, 255), (19, 59, 8, 255), (0, 0, 0, 255)

GLYPHS = [
    ("factions", ["..GG.....", "..GGGGG..", "..GGGGGG.", "..GGGGG..", "..G......", "..G......", "..G......",
                  ".GGG.....", "GGGGG...."]),
    ("conflicts", ["G.......G", ".G.....G.", "..G...G..", "...G.G...", "....G....", "...G.G...", "GGG...GGG",
                   "GG.....GG", "G.......G"]),
    ("trade", [".........", "GGGGGGGG.", "G...G..G.", "GGGGGGGG.", "G...G..G.", "G...G..G.", "GGGGGGGG.",
               ".........", "........."]),
    ("prices", ["...GGG...", "..G...G..", ".G..G..G.", ".G.GGG.G.", ".G..G..G.", ".G.GGG.G.", ".G..G..G.",
                "..G...G..", "...GGG..."]),
    ("danger", ["..GGGGG..", ".GGGGGGG.", ".G..G..G.", ".G..G..G.", ".GGGGGGG.", "..GG.GG..", "..GGGGG..",
                "..G.G.G..", "........."]),
    ("trail", ["...GGG...", "..GGGGG..", "..GG.GG..", "..GGGGG..", "...GGG...", "....G....", "....G....",
               ".........", "........."]),
]
STATES = [("on", G_HI, G_DK, G_HI), ("off", G_MID, BLACK, G_MID), ("hover", G_HI, G_DK, G_HI)]


def main():
    os.makedirs(OUT, exist_ok=True)
    img = Image.new("RGBA", (13 * len(STATES), 13 * len(GLYPHS)), (0, 0, 0, 0))
    names = []
    for row, (layer, glyph) in enumerate(GLYPHS):
        names.append(["%s_%s" % (layer, s[0]) for s in STATES])
        for col, (_state, border, fill, ink) in enumerate(STATES):
            x0, y0 = col * 13, row * 13
            for y in range(13):
                for x in range(13):
                    img.putpixel((x0 + x, y0 + y), border if x in (0, 12) or y in (0, 12) else fill)
            for j, line in enumerate(glyph):
                for i, ch in enumerate(line):
                    if ch != ".":
                        img.putpixel((x0 + 2 + i, y0 + 2 + j), ink)
    img.save(os.path.join(OUT, "layerbutton.png"))
    frames = {"frameGrid": {"size": [13, 13], "dimensions": [len(STATES), len(GLYPHS)], "names": names}}
    with open(os.path.join(OUT, "layerbutton.frames"), "w", encoding="utf-8", newline="\n") as fh:
        json.dump(frames, fh, indent=2)
        fh.write("\n")


if __name__ == "__main__":
    main()
