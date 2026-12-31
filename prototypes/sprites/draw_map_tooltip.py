#!/usr/bin/env python3
"""Panel tooltipu mapy galaxie (farby vanilla systemtooltip.png: cierna, 1 px zeleny ram).

tooltiptop.png  176x24  horny diel (ram hore a po stranach), nahradza vanilla telo
tooltiprows.png 176x160 riadky SB2 (ram po stranach a dole), orezava sa zdola cez ?crop
Iba standardna kniznica.
"""
import os
import struct
import zlib

OUT = os.path.join(os.path.dirname(__file__), "..", "..", "mod", "interface", "sb2", "map")
GREEN, BLACK = (23, 178, 0, 255), (0, 0, 0, 255)
WIDTH = 176


def chunk(tag, data):
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))


def write(name, height, top, bottom):
    raw = bytearray()
    for y in range(height):  # y = 0 je horny riadok PNG
        raw.append(0)
        for x in range(WIDTH):
            frame = x in (0, WIDTH - 1) or (top and y == 0) or (bottom and y == height - 1)
            raw.extend(GREEN if frame else BLACK)
    png = (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", WIDTH, height, 8, 6, 0, 0, 0))
           + chunk(b"IDAT", zlib.compress(bytes(raw), 9)) + chunk(b"IEND", b""))
    with open(os.path.join(OUT, name), "wb") as fh:
        fh.write(png)


if __name__ == "__main__":
    write("tooltiptop.png", 24, True, False)
    write("tooltiprows.png", 160, False, True)
