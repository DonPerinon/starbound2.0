#!/usr/bin/env python3
"""Sprites and icons of the terraforming T1 objects (core and three processors). Needs Pillow."""
import os
from PIL import Image, ImageDraw

OUT = os.path.join(os.path.dirname(__file__), "..", "..", "mod", "objects", "sb2_terraform")
OUTLINE, DARK, BODY, LIGHT = (26, 28, 34, 255), (58, 64, 76, 255), (96, 106, 122, 255), (150, 162, 178, 255)

OBJECTS = {  # name: (width, height, accent, shape)
    "sb2_terraform_core": (24, 32, (96, 220, 130, 255), "dome"),
    "sb2_tf_atmo_processor": (24, 24, (110, 200, 255, 255), "vents"),
    "sb2_tf_scrubber": (24, 24, (190, 140, 255, 255), "filter"),
    "sb2_tf_thermal": (24, 24, (255, 150, 70, 255), "coil"),
}


def draw(w, h, accent, shape):
    im = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    d.rectangle([1, h - 5, w - 2, h - 1], fill=DARK, outline=OUTLINE)
    top = 9 if shape == "dome" else 4
    d.rectangle([3, top, w - 4, h - 6], fill=BODY, outline=OUTLINE)
    d.line([4, top + 1, w - 5, top + 1], fill=LIGHT)
    if shape == "dome":
        d.pieslice([4, 1, w - 5, 17], 180, 360, fill=accent, outline=OUTLINE)
        d.rectangle([8, h - 17, w - 9, h - 9], fill=OUTLINE)
        d.rectangle([9, h - 16, w - 10, h - 10], fill=accent)
    elif shape == "vents":
        for y in range(top + 4, h - 8, 3):
            d.line([6, y, w - 7, y], fill=OUTLINE)
        d.rectangle([9, 1, 14, 4], fill=accent, outline=OUTLINE)
    elif shape == "filter":
        for x in range(6, w - 6, 3):
            d.line([x, top + 4, x, h - 9], fill=accent)
    else:
        for i, y in enumerate(range(top + 3, h - 8, 3)):
            d.line([6 + i % 2, y, w - 7 - (1 - i % 2), y], fill=accent)
    d.point([w - 6, h - 3], fill=accent)
    return im


for name, spec in OBJECTS.items():
    sprite = draw(*spec)
    sprite.save(os.path.join(OUT, name + ".png"))
    icon = Image.new("RGBA", (16, 16), (0, 0, 0, 0))
    small = sprite.copy()
    small.thumbnail((16, 16), Image.NEAREST)
    icon.paste(small, ((16 - small.width) // 2, 16 - small.height))
    icon.save(os.path.join(OUT, name + "_icon.png"))
    print("wrote", name)
