#!/usr/bin/env python3
"""Find Czech GUI texts that overflow their widget.

For every translated table entry that sits in a GUI widget (label `value`, button
`caption`, pane `title` / `subtitle`, radio button `text`, labels in .tooltip files,
`interactData` panes of objects) the tool renders en and cs with the game font
(hobo.ttf, widget `fontSize`, default 8) and estimates the width the widget has:

  wrap    label with `wrapWidth`: overflow = cs needs more lines than en
  button  caption wider than the button (`size` or the `base` / `baseImage` width)
  title   pane title / subtitle wider than the pane minus the title offset (29 px)
  row     label wider than the gap to the next widget on the same row, or to the
          pane / container edge (left, mid and right anchored labels)
          (not in a scroll area, where more lines just scroll)
  ratio   no width derivable: cs is `--ratio` times wider than en (and 12+ px wider)

  --lists  labels of list templates (crafting / shop / station rows, see list_layout.py)
          that show item names: every item `shortdescription` of the tables is wrapped
          at the label's wrapWidth and compared with the lines that fit the row (after
          the mod_fu_cs .patch1 layout fix); prints how many names wrap to 2 / 3+ lines
          in en and cs and lists the cs names that do not fit (en does)

A widget is reported only when the cs text does not fit and the en text does, so
layouts the heuristic misreads (en would overflow too) are left out; `--all`
lists them as well. Widths are in GUI pixels (interface scale 1).

  python3 tools/fu_i18n/check_overflow.py                 # all four tables, sorted table
  python3 tools/fu_i18n/check_overflow.py --top 30
  python3 tools/fu_i18n/check_overflow.py --json out.json  (or --json - for stdout)
  python3 tools/fu_i18n/check_overflow.py --table translations/vanilla_cs.json --root vanilla=../sb_vanilla_unpacked
  python3 tools/fu_i18n/check_overflow.py --lists [--top 40]

Asset roots default to <repo>/../<name>_unpacked or ~/<name>_unpacked
(fu_unpacked, sb_vanilla_unpacked, arcana_unpacked, elithian_unpacked); the font
is the engine fork's hobo.ttf (<repo>/../openstarbound/assets/opensb/hobo.ttf or
~/openstarbound/..., the game loads it over the base one; its glyphs are 0-4 px narrower
per name), else hobo.ttf in the vanilla root (override with --font). Needs Pillow.
"""
import argparse, json, os, re, sys, unicodedata

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, HERE)
from extract_strings import load_json_lenient  # noqa: E402

TABLES = {"fu": "fu_cs.json", "vanilla": "vanilla_cs.json", "arcana": "arcana_cs.json", "elithian": "elithian_cs.json"}
ROOT_DIRS = {"fu": "fu_unpacked", "vanilla": "sb_vanilla_unpacked", "arcana": "arcana_unpacked", "elithian": "elithian_unpacked"}
TEXT_KEYS = {"value", "caption", "title", "subtitle", "text"}
DEFAULT_FONT_SIZE = 8
TITLE_OFFSET = 29        # interface.config paneTitleOffset / paneSubTitleOffset x
CLOSE_BUTTON_ROOM = 14   # pane close button at the top right
TOLERANCE = 2            # px; the font's last advance includes 1 px spacing
TAG_RE = re.compile(r"\^[^;^]*;")


# ---------------------------------------------------------------- text width

class Measurer:
    """Text width with the game font. `font_path` None -> fixed 5 px per char (tests)."""

    def __init__(self, font_path):
        self.font_path = font_path
        self._fonts = {}
        self._notdef = {}
        self._widths = {}

    def _font(self, size):
        if size not in self._fonts:
            from PIL import ImageFont
            self._fonts[size] = ImageFont.truetype(self.font_path, size)
            self._notdef[size] = bytes(self._fonts[size].getmask("\U0010fffd"))
        return self._fonts[size]

    def _char_ok(self, font, size, ch):
        return ch.isspace() or bytes(font.getmask(ch)) != self._notdef[size]

    def line_width(self, line, size):
        key = (line, size)
        if key not in self._widths:
            self._widths[key] = self._line_width(line, size)
        return self._widths[key]

    def _line_width(self, line, size):
        if self.font_path is None:
            return 5 * len(line) * size / DEFAULT_FONT_SIZE
        font = self._font(size)
        # a glyph the font lacks is drawn by the engine's fallback font; approximate it
        # with the base letter instead of the .notdef box
        fixed = "".join(c if self._char_ok(font, size, c) else
                        (unicodedata.normalize("NFD", c)[0] or c) for c in line)
        return font.getlength(fixed)

    def width(self, text, size=DEFAULT_FONT_SIZE):
        return max((self.line_width(l, size) for l in plain(text).split("\n")), default=0.0)

    def lines(self, text, size, wrap):
        """Line count when wrapped at `wrap` px (greedy word wrap, like the engine)."""
        total = 0
        for para in plain(text).split("\n"):
            n, cur = 1, ""
            for word in para.split(" "):
                cand = word if not cur else cur + " " + word
                if cur and self.line_width(cand, size) > wrap:
                    n, cur = n + 1, word
                else:
                    cur = cand
            total += n
        return total


def plain(text):
    return TAG_RE.sub("", text)


# ---------------------------------------------------------------- assets

class Assets:
    """Source JSON and image sizes, looked up in the entry's own root first, then all roots."""

    def __init__(self, roots):
        self.roots = roots          # name -> dir (only existing dirs)
        self._json = {}
        self._img = {}

    def load(self, root_name, asset):
        key = (root_name, asset)
        if key not in self._json:
            data = None
            root = self.roots.get(root_name)
            if root:
                full = os.path.join(root, asset.lstrip("/"))
                if os.path.isfile(full):
                    data = load_json_lenient(full)
            self._json[key] = data
        return self._json[key]

    def load_any(self, root_name, asset):
        """Like load, but the asset may come from any root (an object of one mod
        opening a pane of another)."""
        for name in [root_name] + [n for n in self.roots if n != root_name]:
            data = self.load(name, asset)
            if data is not None:
                return data
        return None

    def _find(self, root_name, rel):
        order = [root_name] + [n for n in self.roots if n != root_name]
        for name in order:
            d = self.roots.get(name)
            if d and os.path.isfile(os.path.join(d, rel)):
                return os.path.join(d, rel)
        return None

    def image_size(self, root_name, asset_dir, ref):
        """[w, h] of an image reference ("/a/b.png:frame?dir"), or None."""
        if not isinstance(ref, str) or not ref.strip():
            return None
        path, _, frame = ref.split("?", 1)[0].partition(":")
        path = path if path.startswith("/") else asset_dir.rstrip("/") + "/" + path
        key = (root_name, path, bool(frame))
        if key in self._img:
            return self._img[key]
        size = None
        full = self._find(root_name, path.lstrip("/"))
        if full:
            size = png_size(full)
            if size and frame:
                size = self._frame_size(full) or size
        self._img[key] = size
        return size

    def _frame_size(self, png):
        base = os.path.splitext(png)[0]
        for cand in (base + ".frames", os.path.join(os.path.dirname(png), "default.frames")):
            if os.path.isfile(cand):
                data = load_json_lenient(cand) or {}
                grid = data.get("frameGrid") or {}
                if isinstance(grid.get("size"), list) and len(grid["size"]) == 2:
                    return list(grid["size"])
        return None


def png_size(path):
    """[w, h] from the PNG header (no Pillow needed), or None."""
    try:
        with open(path, "rb") as fh:
            head = fh.read(24)
    except OSError:
        return None
    if len(head) < 24 or head[:8] != b"\x89PNG\r\n\x1a\n":
        return None
    return [int.from_bytes(head[16:20], "big"), int.from_bytes(head[20:24], "big")]


# ---------------------------------------------------------------- layout

def resolve(data, pointer):
    """[(node, token)] chain from the root down to the parent of the pointer's last token."""
    tokens = [t.replace("~1", "/").replace("~0", "~") for t in pointer.split("/")[1:]]
    chain, node = [], data
    for tok in tokens:
        chain.append((node, tok))
        if isinstance(node, dict) and tok in node:
            node = node[tok]
        elif isinstance(node, list) and tok.isdigit() and int(tok) < len(node):
            node = node[int(tok)]
        else:
            return None
    return chain


def is_widget(node):
    return isinstance(node, dict) and ("type" in node or "position" in node)


def font_size(widget):
    fs = widget.get("fontSize", DEFAULT_FONT_SIZE)
    return fs if isinstance(fs, (int, float)) and fs > 0 else DEFAULT_FONT_SIZE


def position(widget):
    p = widget.get("position")
    if isinstance(p, list) and len(p) == 2 and all(isinstance(v, (int, float)) for v in p):
        return p
    r = widget.get("rect")
    if isinstance(r, list) and len(r) == 4 and all(isinstance(v, (int, float)) for v in r):
        return r[:2]
    return None


class Layout:
    def __init__(self, assets, measure, root_name, asset):
        self.assets, self.m, self.root, self.asset = assets, measure, root_name, asset
        self.dir = asset.rsplit("/", 1)[0] or "/"

    def img(self, ref):
        return self.assets.image_size(self.root, self.dir, ref)

    def widget_size(self, w):
        """[w, h] of a non-label widget, or None."""
        s = w.get("size")
        if isinstance(s, list) and len(s) == 2 and all(isinstance(v, (int, float)) for v in s):
            return s
        r = w.get("rect")
        if isinstance(r, list) and len(r) == 4 and all(isinstance(v, (int, float)) for v in r):
            return [r[2] - r[0], r[3] - r[1]]
        for k in ("base", "baseImage", "file", "background", "fileBody", "foreground", "inactiveImage"):
            got = self.img(w.get(k))
            if got:
                return got
        return None

    def label_box(self, w, text, fs):
        """(x0, y0, x1, y1) of a label with `text`."""
        x, y = position(w)
        tw = self.m.width(text, fs)
        ha, va = w.get("hAnchor", "left"), w.get("vAnchor", "bottom")
        x0 = x - tw / 2 if ha == "mid" else x - tw if ha == "right" else x
        y0 = y - fs / 2 if va == "mid" else y - fs if va == "top" else y
        return (x0, y0, x0 + tw, y0 + fs)

    def box(self, w):
        pos = position(w)
        if pos is None:
            return None
        if w.get("type") == "label" and isinstance(w.get("value"), str):
            return self.label_box(w, w["value"], font_size(w))
        size = self.widget_size(w)
        if not size:
            return None
        return (pos[0], pos[1], pos[0] + size[0], pos[1] + size[1])

    def pane_width(self, container):
        """Width of the pane or container whose children are `container`."""
        items = container.values() if isinstance(container, dict) else container
        for w in items:
            if isinstance(w, dict) and w.get("type") == "background":
                for k in ("fileHeader", "fileBody", "fileFooter"):
                    got = self.img(w.get(k))
                    if got:
                        return got[0]
        return None


def override_pane_width(layout, chain):
    """Object `interactData` with `paneLayoutOverride`: width of the pane in its `config`."""
    for node, tok in chain:
        if tok == "paneLayoutOverride" and isinstance(node, dict) and isinstance(node.get("config"), str):
            cfg = layout.assets.load_any(layout.root, node["config"])
            if isinstance(cfg, dict):
                for k in ("paneLayout", "gui"):
                    if isinstance(cfg.get(k), (dict, list)):
                        pw = layout.pane_width(cfg[k])
                        if pw:
                            return pw
    return None


def available(layout, chain, key, widget):
    """(kind, available px or None, extra) for the text under `key` of `widget`."""
    fs = font_size(widget)
    parent, _ = chain[-2] if len(chain) >= 2 else (None, None)
    container = parent if isinstance(parent, (dict, list)) else None
    owner = chain[-3][0] if len(chain) >= 3 else None
    wtype = widget.get("type")

    if key in ("title", "subtitle") and (wtype == "title" or "type" not in widget):
        pw = layout.pane_width(container) if container is not None else None
        if pw is None and isinstance(owner, dict):
            pw = layout.pane_width(owner)
        if pw is None:
            pw = override_pane_width(layout, chain)
        if pw:
            return "title", pw - TITLE_OFFSET - CLOSE_BUTTON_ROOM, fs
        return None, None, fs

    if key == "value" and wtype == "label" and isinstance(widget.get("wrapWidth"), (int, float)):
        if any(isinstance(n, dict) and n.get("type") == "scrollArea" for n, _ in chain):
            return "scroll", None, fs   # wraps inside a scroll area: more lines are fine
        return "wrap", widget["wrapWidth"], fs

    if key in ("caption", "text") and wtype in ("button", None):
        size = layout.widget_size(widget)
        if size:
            return "button", size[0], fs
        return None, None, fs

    if key != "value" or wtype != "label" or position(widget) is None or container is None:
        return None, None, fs

    # label on a row: gap to the nearest sibling on the same line or to the pane edge
    x, y = position(widget)
    ha = widget.get("hAnchor", "left")
    _, y0, _, y1 = layout.label_box(widget, "", fs)
    # children coordinates start at the pane / container origin, so 0 is always a left edge
    right_limit, left_limit = layout.pane_width(container), 0
    if right_limit is None and isinstance(owner, dict) and owner.get("type") in ("layout", "scrollArea"):
        size = layout.widget_size(owner)
        right_limit = size[0] if size else None
    items = container.values() if isinstance(container, dict) else container
    for sib in items:
        if sib is widget or not is_widget(sib) or sib.get("visible") is False:
            continue
        if sib.get("type") in ("background", "title"):
            continue
        b = layout.box(sib)
        if b is None or min(y1, b[3]) - max(y0, b[1]) <= 1:
            continue
        if b[0] > x and (right_limit is None or b[0] < right_limit):
            right_limit = b[0]
        if b[2] <= x and (left_limit is None or b[2] > left_limit):
            left_limit = b[2]
    if ha == "left":
        return ("row", right_limit - x, fs) if right_limit is not None else (None, None, fs)
    if ha == "right":
        return ("row", x - left_limit, fs) if left_limit is not None else (None, None, fs)
    if right_limit is None or left_limit is None:
        return None, None, fs
    return "row", 2 * min(x - left_limit, right_limit - x), fs


# ---------------------------------------------------------------- check

def check_entry(assets, measure, root_name, key, entry, lang, ratio):
    """A finding dict, or None when the entry is not a GUI text."""
    cs = entry.get(lang) or ""
    en = entry.get("en") or ""
    if not cs.strip() or not en.strip() or cs == en:
        return None
    asset, _, pointer = key.partition("|")
    last = pointer.rsplit("/", 1)[-1]
    if last not in TEXT_KEYS:
        return None
    data = assets.load(root_name, asset)
    chain = resolve(data, pointer) if data is not None else None
    if not chain:
        return None
    widget = chain[-1][0]
    if not is_widget(widget) and last not in ("title", "subtitle"):
        return None
    if not isinstance(widget, dict):
        return None
    wtype = widget.get("type")
    if last == "value" and wtype != "label":
        return None
    if last == "text" and wtype not in ("button", None):
        return None
    if last in ("title", "subtitle") and wtype not in ("title", None):
        return None
    if last in ("title", "subtitle") and wtype is None and "/gui/" not in pointer + "/" \
            and not pointer.startswith(("/gui", "/paneLayout")) and "interactData" not in pointer:
        return None   # quest / npc titles, not pane titles
    layout = Layout(assets, measure, root_name, asset)
    kind, avail, fs = available(layout, chain, last, widget)
    if kind == "scroll":
        return None
    en_w, cs_w = measure.width(en, fs), measure.width(cs, fs)
    f = {"table": root_name, "file": asset, "path": pointer, "en": en, "cs": cs,
         "font_size": fs, "en_width": round(en_w), "cs_width": round(cs_w),
         "available": None if avail is None else round(avail), "kind": kind or "ratio",
         "status": entry.get("status")}
    if kind == "wrap":
        en_l, cs_l = measure.lines(en, fs, avail), measure.lines(cs, fs, avail)
        f.update(en_lines=en_l, cs_lines=cs_l, over=(cs_l - en_l) * fs, overflow=cs_l > en_l,
                 en_fits=True)
        return f
    if kind is None:
        f["over"] = round(cs_w - en_w)
        f["overflow"] = en_w > 0 and cs_w > en_w * ratio and cs_w - en_w >= 12
        f["en_fits"] = True
        return f
    f["over"] = round(cs_w - avail)
    f["overflow"] = cs_w > avail + TOLERANCE
    f["en_fits"] = en_w <= avail + TOLERANCE
    return f


# ---------------------------------------------------------------- list rows

# assets whose shortdescription is an item / object name (what crafting and shop lists show)
ITEM_EXT = (".item", ".object", ".consumable", ".matitem", ".liquitem", ".thrownitem", ".activeitem",
            ".augment", ".back", ".chest", ".head", ".legs", ".beamaxe", ".harvestingtool",
            ".miningtool", ".flashlight", ".instrument", ".painttool", ".wiretool", ".tillingtool",
            ".inspectiontool", ".currency", ".codexitem")
NAME_KEYS = ("itemName", "name", "title")


def item_names(tables):
    """{key: (en, cs)} of item names; an earlier table wins on the same key (as in build)."""
    names = {}
    for _, table_path in tables:
        table = json.load(open(table_path, encoding="utf-8"))
        lang = table.get("language", "cs")
        for key, e in table["entries"].items():
            asset, _, pointer = key.partition("|")
            if pointer != "/shortdescription" or not asset.lower().endswith(ITEM_EXT) or key in names:
                continue
            en, cs = e.get("en") or "", e.get(lang) or ""
            if en.strip() and cs.strip() and e.get("status") in ("done", "draft"):
                names[key] = (en, cs)
    return names


def shows_item_names(entry):
    """A name label in a row with an item slot (the S.A.I.L. mission / crew lists also call
    their label itemName, but show no items)."""
    tmpl = entry.get("template") or {}
    has_slot = any(isinstance(w, dict) and w.get("type") == "itemslot" for w in tmpl.values())
    return has_slot and entry["key"] in NAME_KEYS


def run_lists(tables, roots, font, top=0):
    """Wrap statistics of item names in list rows; returns (report text, data dict)."""
    import list_layout
    measure = Measurer(font)
    found = [e for e in list_layout.scan(roots) if shows_item_names(e)]
    names = item_names(tables)
    groups = {}
    for e in found:
        fs = font_size(e["label"])
        fs_before, ls_before, va_before = list_layout.label_style(e["label"])
        pos = e["label"].get("position")
        before = list_layout.max_lines(pos[1], va_before, fs_before, ls_before, e["row_h"]) \
            if isinstance(pos, list) and len(pos) == 2 else 0
        g = (e["label"]["wrapWidth"], fs, before, list_layout.fitting_lines(e))
        groups.setdefault(g, []).append(e["asset"])
    out, data = [], {"names": len(names), "groups": []}
    for (wrap, fs, before, after), assets in sorted(groups.items(), key=lambda kv: -len(kv[1])):
        dist = {"en": {}, "cs": {}}
        bad = []
        for key, (en, cs) in names.items():
            en_l, cs_l = measure.lines(en, fs, wrap), measure.lines(cs, fs, wrap)
            for lang, n in (("en", en_l), ("cs", cs_l)):
                b = str(min(n, 3)) if n < 3 else "3+"
                dist[lang][b] = dist[lang].get(b, 0) + 1
            if cs_l > after and en_l <= after:
                bad.append((cs_l, round(measure.width(cs, fs)), cs, en, key))
        bad.sort(key=lambda b: (-b[0], -b[1], b[2]))
        fmt = lambda d: "  ".join(f"{k} line{'s' if k != '1' else ''}: {d.get(k, 0)}" for k in ("1", "2", "3+"))
        out.append(f"wrapWidth {wrap}, font {fs}: {len(assets)} list(s), e.g. {', '.join(sorted(set(assets))[:3])}")
        out.append(f"  rows fit {before} line(s) as shipped, {after} with the mod_fu_cs layout patch")
        out.append(f"  en  {fmt(dist['en'])}")
        out.append(f"  cs  {fmt(dist['cs'])}")
        out.append(f"  cs names that do not fit ({len(bad)}, en fits):")
        for cs_l, w, cs, en, key in (bad[:top] if top else bad):
            out.append(f"    {cs_l} lines {w:4} px  {cs}  ({en})  {key}")
        data["groups"].append({"wrapWidth": wrap, "font_size": fs, "lists": sorted(set(assets)),
                               "fit_before": before, "fit_after": after, "lines": dist,
                               "not_fitting": [{"lines": b[0], "width": b[1], "cs": b[2], "en": b[3], "key": b[4]}
                                               for b in bad]})
    out.append(f"\nitem names: {len(names)}  list labels with item names: {len(found)}")
    return "\n".join(out) + "\n", data


def default_font(roots):
    """The font the game draws with: the fork's opensb hobo.ttf, else the base game's."""
    for base in (os.path.join(REPO, ".."), os.path.expanduser("~")):
        cand = os.path.join(base, "openstarbound", "assets", "opensb", "hobo.ttf")
        if os.path.isfile(cand):
            return os.path.abspath(cand)
    return os.path.join(roots["vanilla"], "hobo.ttf") if "vanilla" in roots else None


def default_roots():
    roots = {}
    for name, d in ROOT_DIRS.items():
        for cand in (os.path.join(REPO, "..", d), os.path.join(os.path.expanduser("~"), d)):
            if os.path.isdir(cand):
                roots[name] = os.path.abspath(cand)
                break
    return roots


KIND_ORDER = {"row": 0, "button": 0, "title": 0, "wrap": 1, "ratio": 2}


def run(tables, roots, font, ratio=1.5, show_all=False):
    measure = Measurer(font)
    assets = Assets(roots)
    findings, checked = [], 0
    for root_name, table_path in tables:
        table = json.load(open(table_path, encoding="utf-8"))
        lang = table.get("language", "cs")
        for key, entry in sorted(table["entries"].items()):
            f = check_entry(assets, measure, root_name, key, entry, lang, ratio)
            if f is None:
                continue
            checked += 1
            if f["overflow"] and (f["en_fits"] or show_all):
                findings.append(f)
    findings.sort(key=lambda f: (KIND_ORDER[f["kind"]], -f["over"], f["file"], f["path"]))
    return findings, checked


def short(s, n):
    s = s.replace("\n", "\\n")
    return s if len(s) <= n else s[: n - 1] + "…"


def render(findings):
    rows = ["kind   | over | cs_w | en_w | avail | file | path | en | cs", "---|---|---|---|---|---|---|---|---"]
    for f in findings:
        avail = "" if f["available"] is None else str(f["available"])
        if f["kind"] == "wrap":
            avail += f" ({f['en_lines']}->{f['cs_lines']} lines)"
        flag = "" if f["en_fits"] else " (en over too)"
        rows.append(f"{f['kind']}{flag} | {f['over']} | {f['cs_width']} | {f['en_width']} | {avail} | "
                    f"{f['table']}:{f['file']} | {f['path']} | {short(f['en'], 40)} | {short(f['cs'], 40)}")
    return "\n".join(rows)


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--table", action="append", default=[],
                    help="table json (repeatable; name from file: fu/vanilla/arcana/elithian_cs.json); default all four")
    ap.add_argument("--root", action="append", default=[], help="name=dir of unpacked assets (repeatable)")
    ap.add_argument("--font", help="path to hobo.ttf (default: the fork's opensb hobo.ttf, else <vanilla root>/hobo.ttf)")
    ap.add_argument("--top", type=int, default=0, help="show only the N worst")
    ap.add_argument("--json", help="write findings as JSON to this file ('-' = stdout)")
    ap.add_argument("--ratio", type=float, default=1.5, help="cs/en width factor when no width is known")
    ap.add_argument("--all", action="store_true", help="also list widgets where en overflows too")
    ap.add_argument("--lists", action="store_true", help="wrap statistics of item names in list rows")
    a = ap.parse_args(argv)

    roots = default_roots()
    for spec in a.root:
        name, _, d = spec.partition("=")
        roots[name] = os.path.abspath(d)
    tables = []
    for t in a.table or [os.path.join(REPO, "translations", f) for f in TABLES.values()]:
        name = next((n for n, f in TABLES.items() if os.path.basename(t) == f), os.path.basename(t).split("_")[0])
        tables.append((name, t))
    font = a.font or default_font(roots)
    if not font or not os.path.isfile(font):
        sys.exit("hobo.ttf not found; pass --font or --root vanilla=<unpacked base assets>")
    missing = [n for n, _ in tables if n not in roots]
    if missing:
        print("warning: no unpacked assets for " + ", ".join(missing) + " (use --root name=dir)", file=sys.stderr)

    if a.lists:
        text, data = run_lists(tables, roots, font, a.top)
        if a.json:
            out = json.dumps(data, ensure_ascii=False, indent=1)
            if a.json == "-":
                sys.stdout.buffer.write(out.encode("utf-8") + b"\n")
                return 0
            with open(a.json, "w", encoding="utf-8") as fh:
                fh.write(out + "\n")
        sys.stdout.buffer.write(text.encode("utf-8"))
        return 0

    findings, checked = run(tables, roots, font, a.ratio, a.all)
    shown = findings[: a.top] if a.top else findings
    if a.json:
        out = json.dumps({"checked": checked, "overflows": len(findings), "findings": shown},
                         ensure_ascii=False, indent=1)
        if a.json == "-":
            sys.stdout.buffer.write(out.encode("utf-8") + b"\n")
            return 0
        with open(a.json, "w", encoding="utf-8") as fh:
            fh.write(out + "\n")
    by_kind = {}
    for f in findings:
        by_kind[f["kind"]] = by_kind.get(f["kind"], 0) + 1
    text = render(shown) + f"\n\nGUI texts checked: {checked}  overflows: {len(findings)}  " + \
        "  ".join(f"{k}: {v}" for k, v in sorted(by_kind.items())) + "\n"
    sys.stdout.buffer.write(text.encode("utf-8"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
