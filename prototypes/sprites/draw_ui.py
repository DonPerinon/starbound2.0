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


# Narrow terminal tabs (50x18, seven of them fit in front of the Refresh button), vanilla tab look:
# dark rounded border, grey face, the selected one darker and open at the bottom
def tab(face, selected=False):
    edge, clear = (0, 0, 0, 255), (0, 0, 0, 0)
    def px(x, y):
        if (x in (0, 49) and y in (0, 17)):
            return clear
        if x in (0, 49) or y == 0 or (y == 17 and not selected):
            return edge
        if y == 1:
            return tuple(min(255, c + 24) for c in face) + (255,)
        return face + (255,)
    return px


for name, face, selected in (("", (74, 74, 74), False), ("_hover", (96, 96, 96), False),
                             ("_selected", (44, 44, 44), True), ("_selectedover", (58, 58, 58), True)):
    write_png(os.path.join(market, "sb2_tab50" + name + ".png"), 50, 18, tab(face, selected))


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


# ---------------------------------------------------------------------------------------------
# sb2_market window in the vanilla style (2026-12-13, in-game feedback "terrible"):
# opaque header / body / footer like the vanilla crafting window (blue bands, dark body,
# framed content well), vanilla-coloured wide buttons, rows, detail boxes. Fully opaque:
# the old body had alpha 245 and the world showed through. Layout: sb2_market_pane.config.
# ---------------------------------------------------------------------------------------------
RIM, BAND, BASE, WELL, BLACK = (28, 79, 111, 255), (15, 49, 69, 255), (40, 40, 45, 255), (20, 20, 20, 255), (0, 0, 0, 255)
CLEAR = (0, 0, 0, 0)
PANE_W, HEADER_H, BODY_H, FOOTER_H = 488, 25, 300, 22
WELL_TOP, WELL_BOTTOM = 300, 48   # gui y of the content well (body spans gui y 22..322)


def corner(x, y, w, h, top):
    """Rounded 2 px corners (transparent outside the window)."""
    yy = y if top else h - 1 - y
    return (x in (0, w - 1) and yy in (0, 1)) or (x in (1, w - 2) and yy == 0)


def market_header(w, h):
    def px(x, y):
        if corner(x, y, w, h, True):
            return CLEAR
        if y == 0 or x in (0, w - 1) or (y == 1 and x in (1, w - 2)):
            return RIM
        if y == h - 1:
            return BLACK
        return BAND
    return px


def market_footer(w, h):
    def px(x, y):
        if corner(x, y, w, h, False):
            return CLEAR
        if y == h - 1 or x in (0, w - 1) or (y == h - 2 and x in (1, w - 2)):
            return RIM
        if y == 0:
            return BLACK
        return BAND
    return px


def market_body(w, h):
    top_row = (FOOTER_H + h) - WELL_TOP          # image row of the well's top edge
    bottom_row = (FOOTER_H + h) - WELL_BOTTOM - 1

    def px(x, y):
        if x in (0, w - 1):
            return RIM
        if x in (1, w - 2):
            return BLACK
        if 4 <= x <= w - 5 and top_row <= y <= bottom_row:
            if x in (4, w - 5) or y in (top_row, bottom_row):
                return BLACK
            return WELL
        return BASE
    return px


def flat_button(w, h, rim, face, inner, low):
    """Vanilla button look (interface/button.png): black outline, light top rim, framed face."""
    def px(x, y):
        if (x in (0, w - 1)) and (y in (0, h - 1)):
            return CLEAR
        if x in (0, w - 1) or y in (0, h - 1):
            return BLACK
        if y == 1:
            return rim
        if y == h - 2:
            return low
        if x in (1, 2, w - 3, w - 2) or y == h - 3:
            return inner
        return face
    return px


GREY_BTN = ((147, 147, 149, 255), (38, 38, 38, 255), (81, 84, 87, 255), (39, 42, 43, 255))
GREY_HOVER = ((193, 193, 197, 255), (81, 84, 87, 255), (147, 147, 149, 255), (81, 84, 87, 255))
GOLD_BTN = ((193, 161, 0, 255), (112, 93, 0, 255), (160, 133, 0, 255), (73, 61, 0, 255))
GOLD_HOVER = ((230, 196, 30, 255), (140, 117, 0, 255), (193, 161, 0, 255), (90, 75, 0, 255))


def vbuttons(prefix, w, h=14):
    write_png(prefix + ".png", w, h, flat_button(w, h, *GREY_BTN))
    write_png(prefix + "_hover.png", w, h, flat_button(w, h, *GREY_HOVER))
    write_png(prefix + "_press.png", w, h, flat_button(w, h, *GREY_HOVER))
    write_png(prefix + "_active.png", w, h, flat_button(w, h, *GOLD_BTN))
    write_png(prefix + "_active_hover.png", w, h, flat_button(w, h, *GOLD_HOVER))


def framed(w, h, fill, edge):
    return lambda x, y: edge if x in (0, w - 1) or y in (0, h - 1) else fill


def list_row(w, h, selected):
    fill = (52, 66, 84, 255) if selected else (32, 32, 36, 255)
    edge = (110, 150, 190, 255) if selected else (46, 46, 52, 255)
    return framed(w, h, fill, edge)


write_png(os.path.join(market, "sb2_market_header.png"), PANE_W, HEADER_H, market_header(PANE_W, HEADER_H))
write_png(os.path.join(market, "sb2_market_body.png"), PANE_W, BODY_H, market_body(PANE_W, BODY_H))
write_png(os.path.join(market, "sb2_market_footer.png"), PANE_W, FOOTER_H, market_footer(PANE_W, FOOTER_H))
vbuttons(os.path.join(market, "sb2_btn_wide"), 120)
# 2026-12-30: two toggles (Changed only, Factors/Rozpis) share the filter row -> 66 px; category buttons 47 px
vbuttons(os.path.join(market, "sb2_btn_toggle"), 66)
vbuttons(os.path.join(market, "sb2_btn_cat"), 47)
# sb2_row_icon: market rows with a 16x16 item icon (2026-12-13, 17 px instead of 13)
for name, w, h in (("sb2_row", 462, 13), ("sb2_row_tall", 462, 24), ("sb2_row_log", 250, 24), ("sb2_row_icon", 462, 17)):
    write_png(os.path.join(market, name + ".png"), w, h, list_row(w, h, False))
    write_png(os.path.join(market, name + "_selected.png"), w, h, list_row(w, h, True))

# Fallback icon of a market row whose item has no config / no loadable inventory icon:
# a framed box with a question mark (x frame, , fill, o mark).
ITEM_UNKNOWN = (
    "................",
    "................",
    "..xxxxxxxxxxxx..",
    "..x,,,,,,,,,,x..",
    "..x,,,oooo,,,x..",
    "..x,,oo,,oo,,x..",
    "..x,,,,,,oo,,x..",
    "..x,,,,,oo,,,x..",
    "..x,,,,oo,,,,x..",
    "..x,,,,oo,,,,x..",
    "..x,,,,,,,,,,x..",
    "..x,,,,oo,,,,x..",
    "..x,,,,,,,,,,x..",
    "..xxxxxxxxxxxx..",
    "................",
    "................",
)


def item_unknown(x, y):
    c = ITEM_UNKNOWN[y][x]
    return {"x": (96, 104, 124, 255), ",": (40, 44, 54, 255), "o": (170, 176, 196, 255)}.get(c, CLEAR)


write_png(os.path.join(market, "sb2_item_unknown.png"), 16, 16, item_unknown)
write_png(os.path.join(market, "sb2_colhdr.png"), 462, 12, framed(462, 12, (44, 44, 50, 255), (56, 56, 62, 255)))
# detail box: title line + 4 reason lines (2026-12-30)
write_png(os.path.join(market, "sb2_detail_box.png"), 472, 60, framed(472, 60, (14, 14, 16, 255), (64, 64, 70, 255)))
write_png(os.path.join(market, "sb2_cause_box.png"), 206, 212, framed(206, 212, (14, 14, 16, 255), (64, 64, 70, 255)))
