#!/usr/bin/env python3
"""Generator for the sb2 fluid and force field sprites, icons and pane art (not shipped in the mod).

Pipes are one 8x8 four-way joint (they connect by touching, so one image fits every neighbour), the
tier is the metal colour. Valve, outlet and field generator have two frames (closed/off, open/on).
Reuses the Canvas / palette of draw_sb2_market.py and the pane art of draw_sb2_grid_monitor.py.

Usage: python prototypes/sprites/draw_sb2_fluid.py
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from draw_sb2_market import P, Canvas, write_png  # noqa: E402
import draw_sb2_grid_monitor as grid_art  # noqa: E402

ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
FLUID = os.path.join(ROOT, "mod", "objects", "sb2_fluid")
FIELD = os.path.join(ROOT, "mod", "objects", "sb2_field")

# shadow, mid, light
TIERS = {1: ("a0", "a1", "a2"), 2: ("m0", "m2", "m3"), 3: ((30, 70, 110, 255), (70, 140, 190, 255), "led")}


def pipe(tier):
    lo, mid, hi = TIERS[tier]
    cv = Canvas(8, 8)
    for x0, y0, x1, y1 in ((0, 2, 7, 5), (2, 0, 5, 7)):
        cv.rect(x0, y0, x1, y1, mid)
    cv.rect(0, 2, 7, 2, hi)
    cv.rect(2, 0, 2, 7, hi)
    cv.rect(0, 5, 7, 5, lo)
    cv.rect(5, 0, 5, 7, lo)
    cv.rect(2, 2, 5, 5, mid)
    cv.rect(3, 3, 4, 4, lo)
    return cv


def port():
    cv = Canvas(8, 8)
    cv.bevel(0, 0, 7, 7)
    cv.rect(2, 2, 5, 5, "scr0")
    cv.line([(3, 2), (3, 4)], "g1")
    cv.line([(2, 4), (3, 5), (4, 4)], "g1")
    cv.set(5, 2, "a2")
    return cv


def two_frames(draw, size):
    cv = Canvas(size * 2, size)
    for frame, on in enumerate((False, True)):
        one = draw(on)
        for y in range(size):
            for x in range(size):
                cv.set(frame * size + x, y, one.px[y][x])
    return cv


def valve(on):
    cv = pipe(2)
    cv.rect(1, 1, 6, 6, "out")
    cv.rect(2, 2, 5, 5, "g0" if on else (150, 40, 40, 255))
    if on:
        cv.rect(2, 3, 5, 4, "g2")
    else:
        cv.rect(3, 2, 4, 5, (240, 90, 80, 255))
    return cv


def outlet(on):
    cv = Canvas(8, 8)
    cv.bevel(0, 0, 7, 4)
    cv.rect(2, 4, 5, 6, "m1")
    cv.rect(2, 6, 5, 6, "out")
    cv.set(2, 2, "led" if on else "m0")
    if on:
        cv.rect(3, 7, 4, 7, "led")
    return cv


def tank():
    cv = Canvas(16, 16)
    cv.bevel(1, 0, 14, 15)
    cv.rect(2, 3, 13, 3, "m0")
    cv.rect(2, 12, 13, 12, "m0")
    cv.rect(6, 4, 9, 11, "out")
    cv.rect(7, 5, 8, 10, "scr1")
    cv.rect(7, 8, 8, 10, "led")
    return cv


def generator(on):
    cv = Canvas(16, 16)
    cv.bevel(0, 9, 15, 15)
    cv.rect(3, 12, 4, 13, "g1" if on else "m0")
    cv.rect(7, 12, 12, 13, "scr0")
    cv.bevel(5, 3, 10, 9, fill="m2")
    core = "led" if on else "m0"
    cv.rect(6, 1, 9, 5, "out")
    cv.rect(7, 2, 8, 4, core)
    if on:
        for x, y in ((3, 4), (12, 4), (4, 1), (11, 1), (2, 7), (13, 7)):
            cv.set(x, y, "led")
    return cv


def scaled(cv, k):
    out = Canvas(cv.w * k, cv.h * k)
    for y in range(out.h):
        for x in range(out.w):
            out.set(x, y, cv.px[y // k][x // k])
    return out


def main():
    os.makedirs(FLUID, exist_ok=True)
    os.makedirs(FIELD, exist_ok=True)

    def save(folder, name, cv):
        write_png(os.path.join(folder, name + ".png"), cv)

    for tier in TIERS:
        save(FLUID, "sb2_pipe_t%d" % tier, pipe(tier))
        save(FLUID, "sb2_pipe_t%d_icon" % tier, scaled(pipe(tier), 2))
    for name, cv in (("sb2_pipe_port", port()), ("sb2_pipe_outlet", outlet(True)), ("sb2_valve", valve(True))):
        save(FLUID, name + "_icon", scaled(cv, 2))
    save(FLUID, "sb2_pipe_port", port())
    save(FLUID, "sb2_pipe_outlet", two_frames(outlet, 8))
    save(FLUID, "sb2_valve", two_frames(valve, 8))
    save(FLUID, "sb2_fluid_tank", tank())
    save(FLUID, "sb2_fluid_tank_icon", tank())
    save(FIELD, "sb2_field_generator", two_frames(generator, 16))
    save(FIELD, "sb2_field_generator_icon", generator(True))
    for name, h in (("header", 25), ("body", 140), ("footer", 22)):
        save(FLUID, "sb2_machine_" + name, grid_art.pane_art(240, h, name))
    print("ok", len(P))


if __name__ == "__main__":
    main()
