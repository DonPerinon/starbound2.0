#!/usr/bin/env python3
"""Render a Starbound ScriptPane config to PNG (layout preview without the game).

Claude agents cannot run Starbound, so a pane layout used to be checked only by the author in game.
This tool draws a pane the way the engine lays it out, close enough to catch the usual mistakes:
text running past the window edge, labels overlapping buttons, column headers that do not line
up with row cells, missing images (KI-010) and see-through window art.

What it draws:
  background  fileHeader / fileBody / fileFooter stacked (footer at gui y 0), checked for transparency
  title       icon at paneIconOffset, title / subtitle at paneTitleOffset / paneSubTitleOffset
  image       file at position (directives ?crop=x0;y0;x1;y1 and ?multiply=rrggbb are applied)
  label       hobo.ttf at fontSize (default 8), color, hAnchor / vAnchor, wrapWidth, ^color; codes
  canvas      draw commands from the scenario ("canvas": { "widget": list | "file.json" next to the
              scenario file }), local canvas coords y-up: {kind: rect|line|text, ...} as sb2_price_graph emits
  button      base image (or a scenario override) with the caption centred
  scrollArea  children; a list gets sample rows from the scenario (memberSize, spacing, selected/
              unselected BG, listTemplate cells incl. "centered" images and a row "scale"
              like widget.setImageScale); the vertical scroll bar is drawn like vanilla
Images resolve from the mod folder, then vanilla, then FU unpacked assets; a missing image is a
magenta box plus a warning.

Scenario file (JSON):
  { "pane": "mod/objects/x/x_pane.config",          repo-relative
    "lang": "mod/configs/lang/{lang}.config",        optional, for "@key" texts
    "common": ["background", "close", ...],          widgets visible in every scenario
    "commonTexts": {...}, "commonImages": {...},     defaults for every scenario
    "scenarios": [ { "name": "market", "visible": ["scrollArea", ...],
                     "visibleFrom": [["sb2", "viewWidgets", "market"]],   lists from the pane config
                     "hide": [...], "hideFrom": [[...]],
                     "title": "...", "subtitle": "...",
                     "texts": { "statusLabel": "@market.loading", "x": {"key": "k", "args": [1]} },
                     "images": { "widget": "/path.png" },      image / button base override
                     "lists": { "scrollArea.rowList": [ {"label": "text", "icon": {"image": "/p.png", "scale": 0.5}} ] },
                     "selected": { "scrollArea.rowList": 0 } } ] }
  A text is a literal string, "@lang.key", {"key": ..., "args": [...]} (printf like Lua) or a list of
  texts joined together (["^#ff6056;", {"key": "num.pct", "args": ["+30"]}, "^reset;"]); args may be texts too.
  With "textMetrics": ["sb2", "textMetrics"] in the scenario file (path in the pane config) two more forms
  mirror the pane Lua (sb2_market_view.fitText / wrapText, same glyph table):
    {"fit": text, "px": 140}                                   cut to px, ends with the ellipsis
    {"wrap": text, "px": 186, "first": "  < ", "cont": "     ", "color": "^gray;"}   hanging indent, colour per line
    {"join": [text, ...], "sep": "\n"}                         parts joined with sep (sep is a text too)

Usage (Pillow needed; run without -I so the user site-packages load):
  python tools/render_pane_preview.py prototypes/pane_preview/sb2_market_scenarios.json
         [--lang cs] [--out prototypes/pane_preview/out] [--sheet PATH] [--strict]
Exit code: 0 ok, 1 warnings with --strict, 2 bad input.
Env: SB2_VANILLA_DIR, SB2_FU_DIR (defaults C:/Users/rasti/sb_vanilla_unpacked, C:/Users/rasti/fu_unpacked).
"""
import argparse
import json
import os
import re
import sys

from PIL import Image, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
DEFAULT_VANILLA = os.environ.get("SB2_VANILLA_DIR", "C:/Users/rasti/sb_vanilla_unpacked")
DEFAULT_FU = os.environ.get("SB2_FU_DIR", "C:/Users/rasti/fu_unpacked")

SCALE = 3                 # output pixels per interface pixel (the engine at interface scale 3)
LINE_SPACING = 1.3        # TextPainter default line spacing
SCROLLBAR_W = 9           # vanilla vertical scroll bar width (interface/scrollarea/vbg-mid.png)
MARGIN = 10               # backdrop around the pane (interface px)
ICON_OFFSET = (4, 1)      # interface.config paneIconOffset
TITLE_OFFSET = (29, 13)   # paneTitleOffset
SUBTITLE_OFFSET = (29, 3)  # paneSubTitleOffset
TITLE_COLOR = (253, 253, 253)
SUBTITLE_COLOR = (185, 181, 178)
MAGENTA = (255, 0, 255, 255)
# In game (2026-12-13) a 433 px footer line (Pillow width) wrapped at wrapWidth 460, so the engine
# measures hobo at least ~6 % wider; checks use measured width x this slack.
DEFAULT_TEXT_SLACK = 1.08

# Starbound named text colours (Color::fromName)
NAMED_COLORS = {
    "red": (255, 73, 66), "orange": (255, 180, 47), "yellow": (255, 239, 30), "green": (79, 230, 70),
    "blue": (38, 96, 255), "indigo": (75, 0, 130), "violet": (160, 119, 255), "black": (0, 0, 0),
    "white": (255, 255, 255), "magenta": (221, 92, 249), "darkmagenta": (142, 33, 144),
    "cyan": (0, 220, 233), "darkcyan": (0, 137, 165), "cornflowerblue": (100, 149, 237),
    "gray": (160, 160, 160), "grey": (160, 160, 160), "lightgray": (192, 192, 192),
    "lightgrey": (192, 192, 192), "darkgray": (128, 128, 128), "darkgrey": (128, 128, 128),
    "darkgreen": (0, 128, 0), "pink": (255, 162, 187),
}


# ------------------------------------------------------------------------------------------ input --
def strip_comments(text):
    """Starbound JSON allows // and /* */ comments; drop them outside strings."""
    out, i, n, in_str = [], 0, len(text), False
    while i < n:
        c = text[i]
        if in_str:
            out.append(c)
            if c == "\\" and i + 1 < n:
                out.append(text[i + 1])
                i += 1
            elif c == '"':
                in_str = False
        elif c == '"':
            in_str = True
            out.append(c)
        elif text.startswith("//", i):
            while i < n and text[i] != "\n":
                i += 1
            continue
        elif text.startswith("/*", i):
            end = text.find("*/", i + 2)
            i = n if end < 0 else end + 2
            continue
        else:
            out.append(c)
        i += 1
    return "".join(out)


def load_json(path):
    with open(path, encoding="utf-8-sig") as fh:
        return json.loads(strip_comments(fh.read()))


def lua_format(fmt, args):
    """printf as Lua string.format does for the subset the lang packs use (%s %d %+d %.2f %%)."""
    conv = []
    for a in args:
        conv.append(a)
    try:
        return fmt % tuple(conv)
    except (TypeError, ValueError):
        return fmt + " " + " ".join(str(a) for a in args)


class Metrics:
    """Glyph width table of the pane (sb2.textMetrics); same algorithm as sb2_market_view.fitText/wrapText."""
    CODE = re.compile(r"\^[^;^]*;")

    def __init__(self, cfg):
        if not isinstance(cfg, dict) or not isinstance(cfg.get("default"), (int, float)):
            raise ValueError("textMetrics: default width required")
        self.default = cfg["default"]
        self.slack = cfg.get("slack", 1)
        self.ellipsis = cfg.get("ellipsis", "..")
        self.map = {}
        for px, chars in cfg.get("widths", []):
            for ch in chars:
                self.map[ch] = px

    def width(self, s):
        return sum(self.map.get(ch, self.default) for ch in self.CODE.sub("", s)) * self.slack

    def tokens(self, s):
        out, i = [], 0
        while i < len(s):
            m = self.CODE.match(s, i)
            if m:
                out.append((m.group(0), 0))
                i = m.end()
            else:
                out.append((s[i], self.map.get(s[i], self.default) * self.slack))
                i += 1
        return out

    def fit(self, s, px):
        if self.width(s) <= px:
            return s
        budget, w, parts = px - self.width(self.ellipsis), 0, []
        for tok, tw in self.tokens(s):
            if w + tw > budget:
                break
            w += tw
            parts.append(tok)
        return "".join(parts).rstrip(" \t\n\r\f\v") + self.ellipsis

    def wrap(self, s, px, first="", cont=""):
        lines, cur, cur_w, has = [], first, self.width(first), False
        cont_w, space_w = self.width(cont), self.map.get(" ", self.default) * self.slack
        for word in re.findall(r"[^ \t\n\r\f\v]+", s):   # Lua %S+ (ASCII whitespace, not U+00A0)
            ww = self.width(word)
            if has and cur_w + space_w + ww > px:
                lines.append(cur)
                cur, cur_w, has = cont, cont_w, False
            if ww > px - cur_w:
                for tok, tw in self.tokens(word):
                    if has and cur_w + tw > px:
                        lines.append(cur)
                        cur, cur_w, has = cont, cont_w, False
                    cur, cur_w, has = cur + tok, cur_w + tw, True
            else:
                if has:
                    cur, cur_w = cur + " ", cur_w + space_w
                cur, cur_w, has = cur + word, cur_w + ww, True
        if has or not lines:
            lines.append(cur)
        return lines


class Texts:
    def __init__(self, strings, metrics=None):
        self.strings = strings or {}
        self.metrics = metrics
        self.missing = []

    def resolve(self, value):
        if isinstance(value, list):     # composite text: parts joined (colour codes + lang keys)
            return "".join(self.resolve(v) for v in value)
        if isinstance(value, dict) and ("fit" in value or "wrap" in value):
            if self.metrics is None:
                raise ValueError("fit/wrap text needs \"textMetrics\" in the scenario file")
            if "fit" in value:
                return self.metrics.fit(self.resolve(value["fit"]), value["px"])
            out = []
            color = value.get("color", "")
            for line in self.metrics.wrap(self.resolve(value["wrap"]), value["px"], value.get("first", ""),
                                          value.get("cont", "")):
                m = re.match(r"^( *<? ?)(.*)$", line)
                out.append(m.group(1) + color + m.group(2) + ("^reset;" if color else ""))
            return "\n".join(out)
        if isinstance(value, dict) and "join" in value:
            return self.resolve(value.get("sep", "")).join(self.resolve(v) for v in value["join"])
        if isinstance(value, dict) and "key" in value:
            args = [self.resolve(a) if isinstance(a, (list, dict)) or (isinstance(a, str) and a.startswith("@"))
                    else a for a in value.get("args", [])]
            return self.lookup(value["key"], args)
        if isinstance(value, str) and value.startswith("@"):
            return self.lookup(value[1:], [])
        return "" if value is None else str(value)

    def lookup(self, key, args):
        if key not in self.strings:
            self.missing.append(key)
            return key
        s = self.strings[key]
        return lua_format(s, args) if args else s


# ----------------------------------------------------------------------------------------- assets --
class Assets:
    def __init__(self, roots, pane_dir):
        self.roots = [r for r in roots if r and os.path.isdir(r)]
        self.pane_dir = pane_dir
        self.cache = {}

    def find(self, path):
        """Asset path (/abs, or relative to the pane config) -> file on disk or None."""
        rel = path.split("?", 1)[0].split(":", 1)[0]
        if not rel:
            return None
        if rel.startswith("/"):
            for root in self.roots:
                p = os.path.join(root, rel.lstrip("/"))
                if os.path.isfile(p):
                    return p
            return None
        p = os.path.join(self.pane_dir, rel)
        return p if os.path.isfile(p) else None

    def image(self, path):
        if path in self.cache:
            return self.cache[path]
        im = None
        p = self.find(path)
        if p is not None:
            with Image.open(p) as raw:
                im = raw.convert("RGBA")
            frame = path.split("?", 1)[0].split(":", 1)[1] if ":" in path.split("?", 1)[0] else None
            if frame:
                im = self._frame(p, im, frame)
            im = apply_directives(im, path)
        self.cache[path] = im
        return im

    def _frame(self, file_path, im, frame):
        """Simple frameGrid support (size + names) for "image.png:frame"."""
        base = os.path.splitext(file_path)[0]
        for cand in (base + ".frames", os.path.join(os.path.dirname(file_path), "default.frames")):
            if os.path.isfile(cand):
                cfg = load_json(cand)
                grid = cfg.get("frameGrid") or {}
                size = grid.get("size")
                names = grid.get("names") or []
                for row_i, row in enumerate(names):
                    for col_i, name in enumerate(row or []):
                        if name == frame and size:
                            x, y = col_i * size[0], row_i * size[1]
                            return im.crop((x, y, x + size[0], y + size[1]))
                frames = cfg.get("frameList") or {}
                if frame in frames:
                    x0, y0, x1, y1 = frames[frame]
                    return im.crop((x0, im.size[1] - y1, x1, im.size[1] - y0))
        return im


def apply_directives(im, path):
    """Image directives after "?": crop=x0;y0;x1;y1 (engine coords, y from the bottom) and multiply=rrggbb[aa];
    other directives are ignored (drawn as the plain image)."""
    for op in path.split("?")[1:]:
        name, _, arg = op.partition("=")
        if name == "crop":
            x0, y0, x1, y1 = [int(v) for v in arg.split(";")]
            h = im.size[1]
            im = im.crop((x0, h - y1, x1, h - y0))
        elif name == "multiply" and len(arg) in (6, 8):
            rgba = [int(arg[i:i + 2], 16) for i in range(0, len(arg), 2)] + ([255] if len(arg) == 6 else [])
            bands = im.split()
            im = Image.merge("RGBA", [b.point(lambda v, m=m: v * m // 255) for b, m in zip(bands, rgba)])
    return im


# ------------------------------------------------------------------------------------------- text --
class Fonts:
    def __init__(self, font_path, slack=1.0):
        self.font_path = font_path
        self.slack = slack      # measured widths x slack: the engine wraps earlier than Pillow measures
        self.cache = {}

    def get(self, size):
        if size not in self.cache:
            if self.font_path and os.path.isfile(self.font_path):
                self.cache[size] = ImageFont.truetype(self.font_path, size * SCALE)
            else:
                try:
                    self.cache[size] = ImageFont.load_default(size=size * SCALE)
                except TypeError:   # Pillow < 10.1: bitmap font, no anchors / sizes
                    raise SystemExit("hobo.ttf not found and this Pillow has no scalable default font")
        return self.cache[size]

    def width(self, s, size):
        """Width in interface px (with the safety slack)."""
        return self.get(size).getlength(s) / SCALE * self.slack


COLOR_CODE = re.compile(r"\^([^;^]*);")


def parse_runs(text, base_color):
    """'a ^red;b^reset; c' -> [(chars, color)]; unknown codes are dropped like the engine does."""
    runs, color, pos = [], base_color, 0
    for m in COLOR_CODE.finditer(text):
        if m.start() > pos:
            runs.append((text[pos:m.start()], color))
        code = m.group(1).strip().lower()
        for part in code.split(","):
            if part == "reset":
                color = base_color
            elif part.startswith("#") and len(part) in (7, 9):
                color = tuple(int(part[i:i + 2], 16) for i in (1, 3, 5))
            elif part in NAMED_COLORS:
                color = NAMED_COLORS[part]
        pos = m.end()
    if pos < len(text):
        runs.append((text[pos:], color))
    return runs


def wrap_runs(runs, width, fonts, size):
    """Word wrap coloured runs at width (interface px); returns lines of runs. width None = no wrap."""
    chars = [(c, col) for s, col in runs for c in s]
    lines, cur = [], []
    paragraphs, para = [], []
    for c in chars:
        if c[0] == "\n":
            paragraphs.append(para)
            para = []
        else:
            para.append(c)
    paragraphs.append(para)
    for para in paragraphs:
        if width is None:
            lines.append(para)
            continue
        cur = []
        words, w = [], []
        for c in para:
            w.append(c)
            if c[0] == " ":
                words.append(w)
                w = []
        if w:
            words.append(w)
        for word in words:
            cand = cur + word
            text = "".join(c for c, _ in cand).rstrip(" ")
            if cur and fonts.width(text, size) > width:
                lines.append(cur)
                cur = list(word)
            else:
                cur = cand
        lines.append(cur)
    out = []
    for line in lines:
        while line and line[-1][0] == " ":
            line = line[:-1]
        merged = []
        for c, col in line:
            if merged and merged[-1][1] == col:
                merged[-1] = (merged[-1][0] + c, col)
            else:
                merged.append((c, col))
        out.append(merged)
    return out


# ---------------------------------------------------------------------------------------- render --
class Box:
    def __init__(self, name, kind, x0, y0, x1, y1, parent=None):
        self.name, self.kind, self.parent = name, kind, parent
        self.x0, self.y0, self.x1, self.y1 = x0, y0, x1, y1

    def overlaps(self, o, slack=0.5):
        return (self.x0 < o.x1 - slack and o.x0 < self.x1 - slack and
                self.y0 < o.y1 - slack and o.y0 < self.y1 - slack)

    def __repr__(self):
        return "%s[%g,%g..%g,%g]" % (self.name, self.x0, self.y0, self.x1, self.y1)


class PaneRenderer:
    def __init__(self, pane_cfg, assets, fonts, texts):
        self.cfg = pane_cfg
        self.gui = pane_cfg.get("gui", {})
        self.assets = assets
        self.fonts = fonts
        self.texts = texts
        self.warnings = []
        self.bg = self._background()

    # --- geometry: gui coordinates are interface px with y up from the pane bottom-left ---
    def _background(self):
        parts = []
        for name, w in self.gui.items():
            if w.get("type") == "background":
                for key in ("fileFooter", "fileBody", "fileHeader"):
                    if w.get(key):
                        parts.append((key, w[key]))
        imgs = []
        for key, path in parts:
            im = self.assets.image(path)
            if im is None:
                self.warn("missing image %s (%s)" % (path, key))
                im = Image.new("RGBA", (100, 20), MAGENTA)
            imgs.append((key, path, im))
        if not imgs:
            size = (self.cfg.get("paneLayout") or {}).get("size") or [200, 100]
            imgs.append(("fileBody", None, Image.new("RGBA", tuple(size), (0, 0, 0, 0))))
            self.warn("pane has no background widget")
        width = max(im.size[0] for _, _, im in imgs)
        height = sum(im.size[1] for _, _, im in imgs)
        return {"parts": imgs, "w": width, "h": height,
                "header_y": height - (imgs[-1][2].size[1] if imgs[-1][0] == "fileHeader" else 0),
                "has_header": imgs[-1][0] == "fileHeader"}

    def warn(self, msg):
        if msg not in self.warnings:
            self.warnings.append(msg)

    def to_px(self, x, y):
        """gui (x, y) -> output pixel (top-left origin, scaled, margin included)."""
        return (round((MARGIN + x) * SCALE), round((MARGIN + self.bg["h"] - y) * SCALE))

    # --- drawing helpers ---
    def paste(self, layer, im, x, y):
        """Image with its bottom-left corner at gui (x, y)."""
        big = im.resize((im.size[0] * SCALE, im.size[1] * SCALE), Image.NEAREST)
        px, py = self.to_px(x, y + im.size[1])
        layer.alpha_composite(big, (max(0, px), max(0, py)),
                              (max(0, -px), max(0, -py)))

    def image_or_placeholder(self, path, name, size_hint=(16, 16)):
        im = self.assets.image(path) if path else None
        if im is None:
            self.warn("missing image %s (widget %s)" % (path, name))
            im = Image.new("RGBA", size_hint, MAGENTA)
        return im

    def text_layout(self, text, size, wrap):
        runs = parse_runs(text, (255, 255, 255))
        lines = wrap_runs(runs, wrap, self.fonts, size)
        widths = [self.fonts.width("".join(s for s, _ in line), size) for line in lines]
        return lines, widths

    def label_box(self, name, w, text, ox=0.0, oy=0.0):
        """Bounding box (gui coords) of a label's text, plus its layout."""
        size = w.get("fontSize", 8)
        wrap = w.get("wrapWidth")
        lines, widths = self.text_layout(text, size, wrap)
        line_h = size * LINE_SPACING
        block_h = size + line_h * (len(lines) - 1)
        x, y = w.get("position", [0, 0])
        x, y = x + ox, y + oy
        width = max(widths) if widths else 0
        ha, va = w.get("hAnchor", "left"), w.get("vAnchor", "bottom")
        x0 = x - (width if ha == "right" else (width / 2 if ha == "mid" else 0))
        if va == "top":
            top = y
        elif va == "mid":
            top = y + block_h / 2
        else:
            top = y + block_h
        return Box(name, "label", x0, top - block_h, x0 + width, top), lines, widths

    def draw_text(self, draw, box, lines, widths, size, base_color, ha):
        font = self.fonts.get(size)
        line_h = size * LINE_SPACING
        for i, line in enumerate(lines):
            if ha == "right":
                lx = box.x1 - widths[i]
            elif ha == "mid":
                lx = (box.x0 + box.x1) / 2 - widths[i] / 2
            else:
                lx = box.x0
            top = box.y1 - i * line_h
            px, py = self.to_px(lx, top)
            for s, col in line:
                col = base_color if col == (255, 255, 255) else col
                draw.text((px, py), s, font=font, fill=tuple(col[:3]) + (255,), anchor="la")
                px += font.getlength(s)

    def draw_canvas(self, canvas, draw, name, w, ops):
        """canvas widget: replay draw commands (gui_x = rect left + x, gui_y = rect bottom + y)."""
        x0, y0, x1, y1 = w["rect"]
        layer = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
        d = ImageDraw.Draw(layer)

        def px(point):
            return self.to_px(x0 + point[0], y0 + point[1])

        for op in ops:
            color = tuple(op["color"])
            if op["kind"] == "rect":
                r = op["rect"]
                (ax, ay), (bx, by) = px((r[0], r[1])), px((r[2], r[3]))
                d.rectangle([ax, by, bx - 1, ay - 1], fill=color)
            elif op["kind"] == "line":
                d.line([px(op["from"]), px(op["to"])], fill=color, width=max(1, int(op.get("width", 1) * SCALE)))
            elif op["kind"] == "text":
                size = op.get("size", 8)
                anchor = {"left": "l", "mid": "m", "right": "r"}[op.get("h", "left")] + \
                         {"bottom": "d", "mid": "m", "top": "a"}[op.get("v", "bottom")]
                font = self.fonts.get(size)
                tx, ty = op["position"]
                left = tx - {"l": 0, "m": 0.5, "r": 1}[anchor[0]] * self.fonts.width(op["text"], size)
                if left < 0 or left + self.fonts.width(op["text"], size) > x1 - x0:
                    self.warn("canvas %s: text '%s' leaves the canvas" % (name, op["text"]))
                d.text(px((tx, ty)), op["text"], font=font, fill=color, anchor=anchor)
            else:
                raise ValueError("canvas %s: unknown op %r" % (name, op["kind"]))
        canvas.alpha_composite(layer)

    # --- scenario ---
    def config_list(self, path):
        """["sb2", "viewWidgets", "log"] -> that list in the pane config (data-driven view widgets)."""
        node = self.cfg
        for key in path:
            if not isinstance(node, dict) or key not in node:
                raise KeyError("pane config has no %s" % "/".join(path))
            node = node[key]
        return list(node)

    def render(self, scenario, common, common_texts=None, common_images=None):
        visible = set(common) | set(scenario.get("visible", []))
        for path in scenario.get("visibleFrom", []):
            visible |= set(self.config_list(path))
        hidden = set(scenario.get("hide", []))
        for path in scenario.get("hideFrom", []):
            hidden |= set(self.config_list(path))
        texts = dict(common_texts or {})
        texts.update(scenario.get("texts", {}))
        images = dict(common_images or {})
        images.update(scenario.get("images", {}))
        lists = scenario.get("lists", {})
        selected = scenario.get("selected", {})
        W = (self.bg["w"] + 2 * MARGIN) * SCALE
        H = (self.bg["h"] + 2 * MARGIN) * SCALE
        canvas = backdrop(W, H)
        self.check_transparency()
        y = 0
        for key, path, im in self.bg["parts"]:
            self.paste(canvas, im, 0, y)
            y += im.size[1]
        boxes = []
        pane_box = Box("pane", "pane", 0, 0, self.bg["w"], self.bg["h"])

        def is_visible(name, w):
            if name in hidden:
                return False
            if name in visible:
                return True
            return w.get("visible", True) and not scenario.get("onlyListed", True)

        order = sorted(((w.get("zlevel", 0), i, name, w) for i, (name, w) in enumerate(self.gui.items())
                        if isinstance(w, dict)), key=lambda t: (t[0], t[1]))
        draw = ImageDraw.Draw(canvas)
        draw.fontmode = "1"
        for _, _, name, w in order:
            t = w.get("type")
            if t == "background":
                continue
            if t == "title":
                self.draw_title(canvas, draw, w, scenario, texts)
                continue
            if not is_visible(name, w):
                continue
            if t == "image":
                im = self.image_or_placeholder(images.get(name, w.get("file")), name)
                x, y = w.get("position", [0, 0])
                self.paste(canvas, im, x, y)
                boxes.append(Box(name, "image", x, y, x + im.size[0], y + im.size[1]))
            elif t == "label":
                text = self.texts.resolve(texts[name]) if name in texts else w.get("value", "")
                if not text:
                    continue
                box, lines, widths = self.label_box(name, w, text)
                self.draw_text(draw, box, lines, widths, w.get("fontSize", 8), tuple(w.get("color", [255, 255, 255])),
                               w.get("hAnchor", "left"))
                boxes.append(box)
            elif t == "button":
                boxes.append(self.draw_button(canvas, draw, name, w, texts, images))
            elif t == "canvas":
                ops = scenario.get("canvas", {}).get(name)
                if ops is None:
                    continue
                self.draw_canvas(canvas, draw, name, w, ops)
                x0, y0, x1, y1 = w["rect"]
                boxes.append(Box(name, "image", x0, y0, x1, y1))
            elif t == "scrollArea":
                boxes.append(self.draw_scroll_area(canvas, name, w, lists, selected, texts))
            else:
                x, y = w.get("position", [0, 0])
                sx, sy = w.get("size", [20, 10])
                draw.rectangle([*self.to_px(x, y + sy), *self.to_px(x + sx, y)], outline=(255, 0, 255, 255))
                boxes.append(Box(name, t or "?", x, y, x + sx, y + sy))
        self.check_boxes(boxes, pane_box)
        return canvas

    def draw_title(self, canvas, draw, w, scenario, texts):
        if not self.bg["has_header"]:
            self.warn("title widget without fileHeader: the engine draws no title")
            return
        hy = self.bg["header_y"]
        icon = w.get("icon")
        if isinstance(icon, dict) and icon.get("file"):
            im = self.image_or_placeholder(icon["file"], "title.icon")
            self.paste(canvas, im, ICON_OFFSET[0], hy + ICON_OFFSET[1])
        title = self.texts.resolve(scenario.get("title", texts.get("title", w.get("title", ""))))
        sub = self.texts.resolve(scenario.get("subtitle", texts.get("subtitle", w.get("subtitle", ""))))
        for text, off, col in ((title, TITLE_OFFSET, TITLE_COLOR), (sub, SUBTITLE_OFFSET, SUBTITLE_COLOR)):
            if text:
                lw = {"position": [off[0], hy + off[1]]}
                box, lines, widths = self.label_box("title", lw, text)
                self.draw_text(draw, box, lines, widths, 8, col, "left")
                if box.x1 > self.bg["w"] - 18:
                    self.warn("title text '%s' runs under the close button / past the header" % text)

    def draw_button(self, canvas, draw, name, w, texts, images):
        base = images.get(name, w.get("base"))
        im = self.image_or_placeholder(base, name, (60, 14))
        x, y = w.get("position", [0, 0])
        self.paste(canvas, im, x, y)
        box = Box(name, "button", x, y, x + im.size[0], y + im.size[1])
        caption = self.texts.resolve(texts[name]) if name in texts else w.get("caption", "")
        if caption:
            size = w.get("fontSize", 8)
            tw = self.fonts.width(COLOR_CODE.sub("", caption), size)
            if tw > im.size[0] - 4:
                self.warn("button %s: caption '%s' (%d px) wider than the button (%d px)" % (name, caption, tw, im.size[0]))
            off = w.get("textOffset", [0, 0])
            lw = {"position": [x + im.size[0] / 2 + off[0], y + im.size[1] / 2 + off[1]], "hAnchor": "mid",
                  "vAnchor": "mid", "fontSize": size}
            tbox, lines, widths = self.label_box(name, lw, caption)
            col = tuple(w.get("fontColor", [255, 255, 255]))
            self.draw_text(draw, tbox, lines, widths, size, col, "mid")
        return box

    def draw_scroll_area(self, canvas, name, w, lists, selected, texts):
        x0, y0, x1, y1 = w.get("rect", [0, 0, 10, 10])
        area = Box(name, "scrollArea", x0, y0, x1, y1)
        layer = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
        draw = ImageDraw.Draw(layer)
        draw.fontmode = "1"
        content_w = x1 - x0 - SCROLLBAR_W
        content_h = 0
        for cname, c in (w.get("children") or {}).items():
            path = name + "." + cname
            if c.get("type") == "list":
                content_h = max(content_h, self.draw_list(layer, draw, path, c, area, content_w, lists.get(path, []),
                                                          selected.get(path)))
            elif c.get("type") == "label":
                text = self.texts.resolve(texts[path]) if path in texts else c.get("value", "")
                box, lines, widths = self.label_box(path, c, text, x0, y0)
                self.draw_text(draw, box, lines, widths, c.get("fontSize", 8), tuple(c.get("color", [255, 255, 255])),
                               c.get("hAnchor", "left"))
        # clip the content to the area (minus the scroll bar)
        cx0, cy0 = self.to_px(x0, y1)
        cx1, cy1 = self.to_px(x1 - SCROLLBAR_W, y0)
        clipped = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
        clipped.paste(layer.crop((cx0, cy0, cx1, cy1)), (cx0, cy0))
        canvas.alpha_composite(clipped)
        self.draw_scrollbar(canvas, x1 - SCROLLBAR_W, y0, y1 - y0, content_h)
        return area

    def draw_scrollbar(self, canvas, x, y, h, content_h):
        parts = {k: self.assets.image("/interface/scrollarea/%s.png" % k)
                 for k in ("varrow-backward", "varrow-forward", "vbg-top", "vbg-mid", "vbg-bottom",
                           "vthumb-begin", "vthumb-inner", "vthumb-end")}
        if any(v is None for v in parts.values()):
            d = ImageDraw.Draw(canvas)
            d.rectangle([*self.to_px(x, y + h), *self.to_px(x + SCROLLBAR_W, y)], fill=(60, 60, 60, 255))
            return
        top = y + h
        self.paste(canvas, parts["varrow-backward"], x, top - 6)
        self.paste(canvas, parts["varrow-forward"], x, y)
        self.paste(canvas, parts["vbg-top"], x, top - 10)
        yy = y + 10
        while yy < top - 10:
            self.paste(canvas, parts["vbg-mid"], x, yy)
            yy += 4
        self.paste(canvas, parts["vbg-bottom"], x, y + 6)
        track = h - 12
        frac = 1.0 if content_h <= h else h / float(content_h)
        th = max(9, int(track * frac))
        ty = top - 6 - th
        self.paste(canvas, parts["vthumb-end"], x, ty)
        yy = ty + 3
        while yy < ty + th - 3:
            self.paste(canvas, parts["vthumb-inner"], x, yy)
            yy += 3
        self.paste(canvas, parts["vthumb-begin"], x, ty + th - 3)

    def draw_list(self, layer, draw, path, w, area, content_w, rows, selected_index):
        schema = w.get("schema", {})
        mw, mh = schema.get("memberSize", [100, 12])
        sx, sy = schema.get("spacing", [0, 0])
        tpl = schema.get("listTemplate", {})
        if mw > content_w:
            self.warn("%s: member width %d is wider than the scroll area content (%d px, scroll bar %d px)"
                      % (path, mw, content_w, SCROLLBAR_W))
        top = area.y1
        for i, row in enumerate(rows):
            ry = top - (i + 1) * mh - i * sy
            bg_path = schema.get("selectedBG") if i == selected_index else schema.get("unselectedBG")
            if bg_path:
                self.paste(layer, self.image_or_placeholder(bg_path, path + ".bg", (mw, mh)), area.x0, ry)
            cells = []
            for cname, c in sorted(tpl.items(), key=lambda kv: kv[1].get("zlevel", 0)):
                val = row.get(cname)
                if c.get("type") == "image":
                    file = val.get("image") if isinstance(val, dict) else c.get("file")
                    im = self.image_or_placeholder(file, path + "." + cname)
                    scale = val.get("scale") if isinstance(val, dict) else None
                    if scale:   # widget.setImageScale (nearest, like the engine's pixel-art quads)
                        im = im.resize((max(1, round(im.size[0] * scale)), max(1, round(im.size[1] * scale))), Image.NEAREST)
                    px, py = c.get("position", [0, 0])
                    if c.get("centered"):   # image widget "centered": position is the image centre
                        px, py = px - im.size[0] / 2.0, py - im.size[1] / 2.0
                    self.paste(layer, im, area.x0 + px, ry + py)
                    if ry + py < ry - 0.5 or ry + py + im.size[1] > ry + mh + 0.5:
                        self.warn("%s row %d: image %s (%dx%d) is taller than the row" % (path, i, cname, im.size[0], im.size[1]))
                elif c.get("type") == "label":
                    text = self.texts.resolve(val) if val is not None else c.get("value", "")
                    if not text:
                        continue
                    box, lines, widths = self.label_box("%s[%d].%s" % (path, i, cname), c, text, area.x0, ry)
                    self.draw_text(draw, box, lines, widths, c.get("fontSize", 8),
                                   tuple(c.get("color", [255, 255, 255])), c.get("hAnchor", "left"))
                    cells.append(box)
                    if box.x1 > area.x0 + mw + 0.5 or box.x0 < area.x0 - 0.5:
                        self.warn("%s row %d: cell %s '%s' runs past the row (%d px wide)"
                                  % (path, i, cname, COLOR_CODE.sub("", text), mw))
                    if box.y0 < ry - 1 or box.y1 > ry + mh + 1:
                        self.warn("%s row %d: cell %s '%s' is taller than the row" % (path, i, cname, COLOR_CODE.sub("", text)))
            for a in range(len(cells)):
                for b in range(a + 1, len(cells)):
                    if cells[a].overlaps(cells[b]):
                        self.warn("%s row %d: cells overlap: %s / %s" % (path, i, cells[a].name, cells[b].name))
        n = len(rows)
        return n * mh + max(0, n - 1) * sy

    # --- checks ---
    def check_boxes(self, boxes, pane_box):
        for b in boxes:
            if b.x0 < pane_box.x0 - 0.5 or b.y0 < pane_box.y0 - 0.5 or b.x1 > pane_box.x1 + 0.5 or b.y1 > pane_box.y1 + 0.5:
                self.warn("%s %s runs past the pane edge (pane %dx%d)" % (b.kind, b.name, pane_box.x1, pane_box.y1))
            if self.bg["has_header"] and b.kind != "image" and b.y1 > self.bg["header_y"] + 0.5 and b.name != "close":
                self.warn("%s %s reaches into the header band (y %g > %d)" % (b.kind, b.name, b.y1, self.bg["header_y"]))
        solid = [b for b in boxes if b.kind in ("label", "button", "scrollArea")]
        for a in range(len(solid)):
            for b in range(a + 1, len(solid)):
                if solid[a].overlaps(solid[b]):
                    self.warn("overlap: %s and %s" % (solid[a], solid[b]))

    def check_transparency(self):
        for key, path, im in self.bg["parts"]:
            a = im.getchannel("A")
            w, h = im.size
            # rounded corners and an outer shadow are fine; the inside of the window must be opaque
            inner = a.crop((4, 1 if key != "fileHeader" else 4, w - 4, h - (4 if key == "fileFooter" else 1)))
            lo = inner.getextrema()[0]
            if lo < 255:
                self.warn("background %s (%s) is not opaque inside (min alpha %d): the world shows through"
                          % (key, path, lo))


def backdrop(w, h):
    """Bright striped 'world' so a translucent window is obvious."""
    im = Image.new("RGBA", (w, h), (120, 170, 220, 255))
    d = ImageDraw.Draw(im)
    step = 12 * SCALE
    for i in range(-h, w, step):
        d.line([(i, h), (i + h, 0)], fill=(240, 200, 90, 255), width=SCALE * 3)
    return im


def caption_strip(im, text, fonts):
    font = fonts.get(8)
    bar_h = 14 * SCALE
    out = Image.new("RGBA", (im.size[0], im.size[1] + bar_h), (24, 24, 30, 255))
    out.alpha_composite(im, (0, bar_h))
    d = ImageDraw.Draw(out)
    d.fontmode = "1"
    d.text((4 * SCALE, 3 * SCALE), text, font=font, fill=(255, 255, 255, 255))
    return out


def make_sheet(images, cols=2, gap=6 * SCALE):
    rows = (len(images) + cols - 1) // cols
    cw = max(i.size[0] for i in images)
    ch = max(i.size[1] for i in images)
    sheet = Image.new("RGBA", (cols * cw + (cols + 1) * gap, rows * ch + (rows + 1) * gap), (16, 16, 20, 255))
    for k, im in enumerate(images):
        r, c = divmod(k, cols)
        sheet.alpha_composite(im, (gap + c * (cw + gap), gap + r * (ch + gap)))
    return sheet


def run(scenario_path, lang="cs", out_dir=None, sheet_path=None, vanilla=DEFAULT_VANILLA, fu=DEFAULT_FU,
        repo=REPO, quiet=False, text_slack=DEFAULT_TEXT_SLACK):
    """Render every scenario; returns {scenario name: [warnings]} and writes PNGs."""
    spec = load_json(scenario_path)
    pane_path = os.path.join(repo, spec["pane"])
    pane_cfg = load_json(pane_path)
    strings = {}
    if spec.get("lang"):
        lang_file = os.path.join(repo, spec["lang"].replace("{lang}", lang))
        strings = load_json(lang_file).get("strings", {})
    metrics = None
    if spec.get("textMetrics"):
        node = pane_cfg
        for key in spec["textMetrics"]:
            node = node[key]
        metrics = Metrics(node)
    mod_root = os.path.join(repo, spec.get("modRoot", "mod"))
    assets = Assets([mod_root, vanilla, fu], os.path.dirname(pane_path))
    fonts = Fonts(os.path.join(vanilla, "hobo.ttf"), text_slack)
    out_dir = out_dir or os.path.join(os.path.dirname(os.path.abspath(scenario_path)), "out")
    os.makedirs(out_dir, exist_ok=True)
    results, shots = {}, []
    for sc in spec.get("scenarios", []):
        texts = Texts(strings, metrics)
        for name, ops in sc.get("canvas", {}).items():
            if isinstance(ops, str):    # file next to the scenario file
                sc["canvas"][name] = load_json(os.path.join(os.path.dirname(os.path.abspath(scenario_path)), ops))
        r = PaneRenderer(pane_cfg, assets, fonts, texts)
        im = r.render(sc, spec.get("common", []), spec.get("commonTexts"), spec.get("commonImages"))
        for key in sorted(set(texts.missing)):
            r.warn("lang key %s missing in %s" % (key, lang))
        results[sc["name"]] = r.warnings
        im.convert("RGB").save(os.path.join(out_dir, "%s_%s.png" % (sc["name"], lang)))
        shots.append(caption_strip(im, "%s  (%s)" % (sc.get("caption", sc["name"]), lang), fonts))
        if not quiet:
            print("%-22s %s" % (sc["name"], "ok" if not r.warnings else "%d warning(s)" % len(r.warnings)))
            for w in r.warnings:
                print("    WARN " + w)
    if shots:
        sheet = make_sheet(shots)
        sheet.convert("RGB").save(os.path.join(out_dir, "sheet_%s.png" % lang))
        if sheet_path:
            os.makedirs(os.path.dirname(os.path.abspath(sheet_path)), exist_ok=True)
            sheet.convert("RGB").save(sheet_path)
    return results


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("scenario")
    ap.add_argument("--lang", default="cs")
    ap.add_argument("--out")
    ap.add_argument("--sheet", help="also write the combined sheet here")
    ap.add_argument("--vanilla", default=DEFAULT_VANILLA)
    ap.add_argument("--fu", default=DEFAULT_FU)
    ap.add_argument("--strict", action="store_true", help="exit 1 when any scenario has warnings")
    ap.add_argument("--text-slack", type=float, default=DEFAULT_TEXT_SLACK,
                    help="multiply measured text widths (default %(default)s, engine wraps earlier than Pillow)")
    args = ap.parse_args(argv)
    if not os.path.isfile(os.path.join(args.vanilla, "hobo.ttf")):
        print("WARN vanilla hobo.ttf not found in %s, using a fallback font (widths are not exact)" % args.vanilla)
    try:
        results = run(args.scenario, args.lang, args.out, args.sheet, args.vanilla, args.fu,
                      text_slack=args.text_slack)
    except (OSError, ValueError, KeyError) as exc:
        print("ERROR %s" % exc)
        return 2
    total = sum(len(v) for v in results.values())
    print("%d scenario(s), %d warning(s)" % (len(results), total))
    return 1 if (args.strict and total) else 0


if __name__ == "__main__":
    sys.exit(main())
