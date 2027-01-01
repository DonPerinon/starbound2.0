#!/usr/bin/env python3
"""Ikony obsahu C1: doklady (licencia, priepustka) a medaily, 16x16, neutralna 4-farebna rampa
(configs/sb2_items.config neutral_ramp), farbu frakcie doplni ?replace za behu. Python stdlib."""
import os, struct, zlib

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "mod", "items", "sb2_presence")
PAL = {".": (0, 0, 0, 0), "o": (40, 32, 28, 255), "p": (236, 224, 190, 255), "q": (190, 172, 134, 255),
       "a": (0xe8, 0xe8, 0xe8, 255), "b": (0xb8, 0xb8, 0xb8, 255), "c": (0x85, 0x85, 0x85, 255),
       "d": (0x55, 0x55, 0x55, 255), "g": (255, 210, 80, 255), "h": (190, 140, 40, 255)}

LICENSE = ["................", "..oooooooooo....", "..opppppppppo...", "..opooooooqpo...",
           "..opppppppppo...", "..opoooooppqo...", "..opppppppppo...", "..opooooppppo...",
           "..opppppppppo...", "..opppppaaaaoo..", "..opoooabbbbco..", "..opppabbccbco..",
           "..opppabbccbco..", "..oqqqqcbbbcdo..", "..ooooooccccoo..", "........c..c...."]
PERMIT = ["................", "................", ".oooooooooooooo.", ".oaaaaaaaaaaabo.",
          ".oabbbbbbbbbbco.", ".oppppppppppppo.", ".opoooooopgggpo.", ".oppppppppghhgo.",
          ".opooooppphggho.", ".opppppppppgggo.", ".opoooooooppppo.", ".occcccccccccdo.",
          ".oddddddddddddo.", ".oooooooooooooo.", "................", "................"]
HONORED = ["................", "...oooo..oooo...", "...obbo..obbo...", "...obco..ocbo...",
           "....obco.ocbo...", ".....obcocbo....", "......obbbo.....", "......oooo......",
           "....ooggggoo....", "...ogggaagggo...", "...oggaabbggo...", "...oggabbcggo...",
           "...ohggbccghho..", "....ohhggghho...", "......ohhho.....", ".......ooo......"]
ALLY = ["................", "..oooooooooooo..", "..oaabbccbbaao..", "..oabbccccbbao..",
        "...obbccccbbo...", "....obbccbbo....", ".....obbbbo.....", ".......gg.......",
        "......oggo......", "..ooooggggoooo..", "..oggggaagggho..", "...ohgaabbgho...",
        "....ogabbcgo....", "....oghhhhgo....", "...ogho..ohgo...", "...ooo....ooo..."]


def png(path, frames):
    rows = [b"\x00" + b"".join(bytes(PAL[f[y][x]]) for f in frames for x in range(16)) for y in range(16)]
    chunk = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
    data = (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 16 * len(frames), 16, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(b"".join(rows), 9)) + chunk(b"IEND", b""))
    with open(path, "wb") as fh:
        fh.write(data)


if __name__ == "__main__":
    for name, frames in (("sb2_documents.png", [LICENSE, PERMIT]), ("sb2_medals.png", [HONORED, ALLY])):
        for f in frames:
            assert len(f) == 16 and all(len(r) == 16 for r in f), name
        png(os.path.join(OUT, name), frames)
