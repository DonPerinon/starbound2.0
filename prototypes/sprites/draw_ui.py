"""Generates pane backgrounds and wide buttons for the sb2 terminals.

The panes used to reference /interface/scripted/blockbuilder/*.png, which does
not exist in vanilla or FU, so the game drew no background (KI-010).
Run: python prototypes/sprites/draw_ui.py
"""
import os
import struct
import zlib

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))


def write_png(path, w, h, px):
    raw = b"".join(b"\x00" + bytes(c for x in range(w) for c in px(x, y)) for y in range(h))
    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)
    data = (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(data)
    print("wrote", os.path.relpath(path, ROOT), w, "x", h)


def panel(w, h, header=22):
    edge, inner, body, head = (14, 16, 22, 255), (60, 66, 84, 255), (32, 36, 48, 245), (44, 52, 72, 255)
    def px(x, y):
        if x in (0, w - 1) or y in (0, h - 1):
            return edge
        if x in (1, w - 2) or y in (1, h - 2):
            return inner
        if y < header:
            return inner if y == header - 1 else head
        return body
    return px


def button(w, h, face):
    edge, hi, lo = (18, 20, 26, 255), tuple(min(255, c + 30) for c in face[:3]) + (255,), tuple(max(0, c - 30) for c in face[:3]) + (255,)
    def px(x, y):
        if x in (0, w - 1) or y in (0, h - 1):
            return edge
        if y == 1:
            return hi
        if y == h - 2:
            return lo
        return face
    return px


def buttons(prefix, w, h=14):
    write_png(prefix + ".png", w, h, button(w, h, (72, 80, 100, 255)))
    write_png(prefix + "_hover.png", w, h, button(w, h, (96, 108, 136, 255)))
    write_png(prefix + "_press.png", w, h, button(w, h, (52, 58, 74, 255)))


market = os.path.join(ROOT, "mod", "objects", "sb2_market")
# 324 px high: 24 px more than before for the tab row (Trh / Frakce / Konvoje / Denik)
write_png(os.path.join(market, "sb2_market_bg.png"), 488, 324, panel(488, 324))
buttons(os.path.join(market, "sb2_btn"), 60)
buttons(os.path.join(market, "sb2_btn_wide"), 120)

term = os.path.join(ROOT, "prototypes", "q1_q2_storage_test", "objects", "sb2_test_terminal")
write_png(os.path.join(term, "sb2_test_terminal_bg.png"), 300, 290, panel(300, 290))
buttons(os.path.join(term, "sb2_test_btn"), 260, 16)


def row(w, h, selected):
    """List row background. The list widget takes its click area from these images;
    the panes used /interface/crafting/craftable(un)selected.png, which does not exist,
    so rows were not clickable (in-game 2026-12-12)."""
    fill = (70, 86, 120, 255) if selected else (38, 43, 57, 255)
    edge = (120, 140, 190, 255) if selected else (46, 52, 68, 255)
    def px(x, y):
        if y == 0 or y == h - 1 or x == 0 or x == w - 1:
            return edge
        return fill
    return px


for name, w, h in (("sb2_row", 456, 13), ("sb2_row_tall", 456, 24)):
    write_png(os.path.join(market, name + ".png"), w, h, row(w, h, False))
    write_png(os.path.join(market, name + "_selected.png"), w, h, row(w, h, True))


# Terminal tabs: tab buttons (76x14), the active tab is brighter and borderless at the bottom
buttons(os.path.join(market, "sb2_tab"), 76)
write_png(os.path.join(market, "sb2_tab_active.png"), 76, 14, button(76, 14, (30, 36, 52, 255)))


def stripe(w, h, color):
    """Severity stripe of an event log row (1 grey, 2 gold, 3 red)."""
    return lambda x, y: color + (255,)


for level, color in ((1, (120, 124, 136)), (2, (232, 190, 60)), (3, (226, 72, 72))):
    write_png(os.path.join(market, "sb2_stripe_%d.png" % level), 3, 24, stripe(3, 24, color))

# Event log row backgrounds (left column, narrower than the 456 px rows)
write_png(os.path.join(market, "sb2_row_log.png"), 250, 24, row(250, 24, False))
write_png(os.path.join(market, "sb2_row_log_selected.png"), 250, 24, row(250, 24, True))


# Boss overview portraits (16x16): generic boss icon (skull) and the "? ? ?" silhouette of a never defeated boss
SKULL = (
    "................",
    "....xxxxxxxx....",
    "...xxxxxxxxxx...",
    "..xxxxxxxxxxxx..",
    "..xxxxxxxxxxxx..",
    "..xxooxxxxooxx..",
    "..xxooxxxxooxx..",
    "..xxxxxxxxxxxx..",
    "...xxxxooxxxx...",
    "....xxxxxxxx....",
    "....xxxxxxxx....",
    "....x.x..x.x....",
    "....x.x..x.x....",
    "....xxxxxxxx....",
    "................",
    "................",
)
QUESTION = (
    "................",
    "......xxxx......",
    "....xxxxxxxx....",
    "....xxx..xxx....",
    "...........xx...",
    "..........xxx...",
    ".........xxx....",
    "........xxx.....",
    ".......xxx......",
    ".......xx.......",
    ".......xx.......",
    "................",
    ".......xx.......",
    ".......xx.......",
    "................",
    "................",
)


def sprite(rows, body, hole):
    def px(x, y):
        c = rows[y][x]
        return body if c == "x" else (hole if c == "o" else (0, 0, 0, 0))
    return px


write_png(os.path.join(market, "sb2_boss_icon.png"), 16, 16, sprite(SKULL, (214, 206, 188, 255), (30, 24, 28, 255)))
write_png(os.path.join(market, "sb2_boss_unknown.png"), 16, 16, sprite(QUESTION, (84, 90, 110, 255), (0, 0, 0, 0)))
