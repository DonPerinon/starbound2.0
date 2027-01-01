#!/usr/bin/env python3
"""Static engine-compat checker (vanilla Starbound 1.4), Python 3 stdlib only.

Our Lua tests run in plain Lua and cannot see engine-only failure classes
(KI-001, KI-010..KI-013). This checker catches them statically:

  API     engine API call/reference not in the vanilla allowlist (tools/engine_api_vanilla.json)
  GLOBAL  `_G` used without `local _G = _G or _ENV` before the first use (KI-011)
  ASSET   absolute/relative asset path that exists neither in the mod itself, vanilla nor FU
  PANE    ScriptPane widget callback missing in scriptWidgetCallbacks (KI-001) or
          listed callback not defined as a global function in the pane scripts

Usage:
  python tools/check_engine_compat.py [--vanilla DIR] [--fu DIR] [--repo DIR] [--scope DIR ...]
  A line containing `sb2-compat-ignore` (in a comment) silences findings on that line.
  python tools/check_engine_compat.py --build-allowlist     (regenerate tools/engine_api_vanilla.json)

Env: SB2_VANILLA_DIR, SB2_FU_DIR (defaults C:/Users/rasti/sb_vanilla_unpacked, C:/Users/rasti/fu_unpacked).
Exit code: 0 ok, 1 errors found, 2 some checks were SKIPPED (missing unpacked tree) and no errors.
"""
import argparse
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
ALLOWLIST_FILE = os.path.join(HERE, "engine_api_vanilla.json")
DEFAULT_VANILLA = os.environ.get("SB2_VANILLA_DIR", "C:/Users/rasti/sb_vanilla_unpacked")
DEFAULT_FU = os.environ.get("SB2_FU_DIR", "C:/Users/rasti/fu_unpacked")

ENGINE_TABLES = ["root", "world", "sb", "player", "entity", "object", "config", "message", "widget",
                 "pane", "animator", "status", "mcontroller", "celestial", "interface", "activeItem",
                 "npc", "monster", "stagehand", "vehicle", "storage", "tech", "localAnimator"]
# `storage` is a plain data table in scripts: only calls are meaningful, bare refs are data access.
CALL_ONLY_TABLES = {"storage"}

# Manual allowlist: functions that exist in vanilla 1.4 but that vanilla scripts do not happen to call
# (verified against the vanilla Lua API docs from memory, each justified). Merged into the JSON on build.
MANUAL_ALLOW = {
    "root": {
        "assetJson": "core root API, used by FU and every mod config loader",
    },
    "world": {
        "setProperty": "vanilla 1.4 world property store (world.getProperty counterpart)",
        "getProperty": "vanilla 1.4 world property store",
    },
    "sb": {
        "printJson": "core sb API (print JSON), documented in vanilla Lua docs",
        "parseJson": "core sb API, counterpart of printJson",
        "makeUuid": "core sb API",
        "logInfo": "core sb API",
        "logWarn": "core sb API",
        "logError": "core sb API",
        "jsonMerge": "core sb API",
        "replaceTags": "core sb API",
        "print": "core sb API",
        "nrand": "core sb API (non-deterministic by design; mod uses sb2_prng instead)",
    },
    "player": {
        "setProperty": "vanilla 1.4 player property store",
        "getProperty": "vanilla 1.4 player property store",
    },
}

ASSET_EXTS = ("png", "jpg", "config", "lua", "object", "item", "frames", "wav", "ogg", "json", "animation",
              "particle", "projectile", "activeitem", "consumable", "tech", "statuseffect", "recipe",
              "head", "chest", "legs", "back", "liqitem", "matitem", "npctype", "monstertype",
              "behavior", "combinator", "treasurepools", "weather", "material", "matmod")
SCAN_EXTS = {".config", ".object", ".item", ".lua", ".patch", ".json", ".frames", ".animation",
             ".activeitem", ".consumable", ".recipe", ".head", ".chest", ".legs", ".back",
             ".liqitem", ".matitem", ".particle", ".projectile", ".statuseffect", ".tech"}
LUA_EXT = ".lua"
CALLBACK_KEYS = {"callback", "enterKey", "escKey", "focusLost", "blur"}
BUILTIN_CALLBACKS = {"close", "null"}  # pane built-ins, not script functions


# --------------------------------------------------------------------------- text helpers
ENGINE_EXTRA_KEYWORDS = ("defer", "goto")


def read_text(path):
    with open(path, "rb") as f:
        return f.read().decode("utf-8", "replace")


def lex_lua(text):
    """Return (code, strings): code = text with comments removed and string bodies blanked
    (newlines preserved so line numbers stay valid); strings = [(line, value)]."""
    out, strings = [], []
    i, n, line = 0, len(text), 1
    while i < n:
        c = text[i]
        if c == "-" and text.startswith("--", i):
            m = re.match(r"--\[(=*)\[", text[i:])
            if m:
                close = "]" + m.group(1) + "]"
                j = text.find(close, i)
                j = n if j < 0 else j + len(close)
                seg = text[i:j]
            else:
                j = text.find("\n", i)
                j = n if j < 0 else j
                seg = ""
            out.append("\n" * seg.count("\n"))
            line += seg.count("\n")
            i = j
        elif c in "\"'":
            j, buf = i + 1, []
            while j < n and text[j] != c and text[j] != "\n":
                if text[j] == "\\" and j + 1 < n:
                    buf.append(text[j + 1])
                    j += 2
                else:
                    buf.append(text[j])
                    j += 1
            strings.append((line, "".join(buf)))
            out.append('""')
            i = j + 1
        elif c == "[" and re.match(r"\[=*\[", text[i:i + 8]):
            m = re.match(r"\[(=*)\[", text[i:])
            close = "]" + m.group(1) + "]"
            j = text.find(close, i + len(m.group(0)))
            j = n if j < 0 else j + len(close)
            seg = text[i:j]
            strings.append((line, seg[len(m.group(0)):-len(close)]))
            out.append('""' + "\n" * seg.count("\n"))
            line += seg.count("\n")
            i = j
        else:
            if c == "\n":
                line += 1
            out.append(c)
            i += 1
    return "".join(out), strings


def strip_json_comments(text):
    """Remove // and /* */ comments outside strings (Starbound JSON allows them); keep newlines."""
    out, i, n = [], 0, len(text)
    while i < n:
        c = text[i]
        if c == '"':
            j = i + 1
            while j < n and text[j] != '"':
                j += 2 if text[j] == "\\" else 1
            out.append(text[i:j + 1])
            i = j + 1
        elif text.startswith("//", i):
            j = text.find("\n", i)
            i = n if j < 0 else j
        elif text.startswith("/*", i):
            j = text.find("*/", i + 2)
            j = n if j < 0 else j + 2
            out.append("\n" * text[i:j].count("\n"))
            i = j
        else:
            out.append(c)
            i += 1
    return "".join(out)


def json_strings(text):
    """[(line, value)] of every JSON string literal (comments stripped)."""
    clean = strip_json_comments(text)
    res = []
    for m in re.finditer(r'"((?:[^"\\\n]|\\.)*)"', clean):
        line = clean.count("\n", 0, m.start()) + 1
        res.append((line, m.group(1).replace("\\/", "/")))
    return res


def load_json_tolerant(text):
    clean = strip_json_comments(text)
    clean = re.sub(r",(\s*[}\]])", r"\1", clean)  # trailing commas
    return json.loads(clean)


def lineno(text, pos):
    return text.count("\n", 0, pos) + 1


# --------------------------------------------------------------------------- API scanning
def shadowed(code, name):
    """True when the file declares its own local/parameter called `name` (not the engine table)."""
    if re.search(r"\blocal\s+(?:function\s+)?(?:\w+\s*,\s*)*%s\b" % re.escape(name), code):
        return True
    if re.search(r"\bfunction\s*[\w.:]*\s*\([^)]*\b%s\b[^)]*\)" % re.escape(name), code):
        return True
    if re.search(r"\bfor\s+(?:\w+\s*,\s*)*%s\b" % re.escape(name), code):
        return True
    return False


def scan_api_refs(code, tables=ENGINE_TABLES):
    """Yield (line, table, fn, is_call) for engine table member uses."""
    for t in tables:
        if shadowed(code, t):
            continue
        for m in re.finditer(r"(?<![\w.:])%s\.(\w+)(\s*\()?" % re.escape(t), code):
            yield lineno(code, m.start()), t, m.group(1), bool(m.group(2))


def is_guarded(code, table, fn):
    t, f = re.escape(table), re.escape(fn)
    pats = [r"\btype\s*\(\s*%s\.%s\s*\)" % (t, f),
            r"\b(?:if|elseif|and|or|not)\s+%s\.%s\b(?!\s*\()" % (t, f),
            r"\b%s\.%s\b(?!\s*\()\s*(?:and|or|then|~=|==)" % (t, f)]
    return any(re.search(p, code) for p in pats)


def build_allowlist(vanilla_dir):
    found = {t: set() for t in ENGINE_TABLES}
    count = 0
    for dp, _, fns in os.walk(vanilla_dir):
        for fn in fns:
            if not fn.endswith(LUA_EXT):
                continue
            count += 1
            code, _ = lex_lua(read_text(os.path.join(dp, fn)))
            for _line, t, f, is_call in scan_api_refs(code):
                if is_call:
                    found[t].add(f)
    data = {
        "note": ("Allowlist of vanilla Starbound 1.4 Lua API functions. Generated by "
                 "`python tools/check_engine_compat.py --build-allowlist`: union of every "
                 "`<table>.<fn>(` call found in the %d vanilla .lua scripts of the unpacked base game "
                 "(no vanilla Lua docs are shipped in the unpacked assets). FU Lua is deliberately NOT a "
                 "source (FU may use OpenStarbound extras). `manual` = functions vanilla scripts do not "
                 "call but that exist in vanilla, each with a justification (MANUAL_ALLOW in the tool)."
                 % count),
        "tables": {t: sorted(v) for t, v in found.items()},
        "manual": {t: dict(sorted(v.items())) for t, v in MANUAL_ALLOW.items()},
    }
    with open(ALLOWLIST_FILE, "w", encoding="utf-8", newline="\n") as f:
        json.dump(data, f, indent=2, sort_keys=False)
        f.write("\n")
    return data, count


def load_allowlist(path):
    with open(path, encoding="utf-8") as f:
        d = json.load(f)
    allow = {t: set(v) for t, v in d["tables"].items()}
    for t, v in d.get("manual", {}).items():
        allow.setdefault(t, set()).update(v.keys())
    return allow


# --------------------------------------------------------------------------- the checker
class Findings:
    def __init__(self):
        self.items = []  # (severity, file, line, check, msg)

    def add(self, sev, path, line, check, msg):
        self.items.append((sev, path, line, check, msg))

    def count(self, sev):
        return sum(1 for i in self.items if i[0] == sev)


class Checker:
    def __init__(self, repo, vanilla, fu, allow, scopes):
        self.repo, self.vanilla, self.fu, self.allow = repo, vanilla, fu, allow
        self.scopes = scopes  # [(dir, kind)] kind: "mod" (all checks) or "fu_copy" (assets only)
        self.f = Findings()
        self.skipped = []
        self.roots = [r for r in (vanilla, fu) if r and os.path.isdir(r)]
        if not (vanilla and os.path.isdir(vanilla)):
            self.skipped.append("ASSET/PANE: vanilla tree missing (%s)" % vanilla)
        if not (fu and os.path.isdir(fu)):
            self.skipped.append("ASSET/PANE: FU tree missing (%s)" % fu)
        if allow is None:
            self.skipped.append("API: allowlist file missing (%s)" % ALLOWLIST_FILE)

    def rel(self, p):
        try:
            return os.path.relpath(p, self.repo).replace("\\", "/")
        except ValueError:
            return p.replace("\\", "/")

    def asset_exists(self, scope_root, asset):
        path = asset.lstrip("/")
        for root in [scope_root] + self.roots:
            if os.path.isfile(os.path.join(root, path)):
                return True
        return False

    def files(self, scope_root):
        for dp, dns, fns in os.walk(scope_root):
            dns[:] = [d for d in dns if d not in ("tests", ".git", "__pycache__")]
            for fn in sorted(fns):
                ext = os.path.splitext(fn)[1].lower()
                if ext in SCAN_EXTS or fn == "_metadata":
                    yield os.path.join(dp, fn)

    def run(self):
        for scope_root, kind in self.scopes:
            if not os.path.isdir(scope_root):
                self.skipped.append("scope missing: %s" % scope_root)
                continue
            for path in self.files(scope_root):
                if kind == "fu_copy" and path.endswith(".patch"):
                    continue  # generated translation patches, not in git
                self.check_file(scope_root, kind, path)
        return self.f

    def check_file(self, scope_root, kind, path):
        start = len(self.f.items)
        self._check_file(scope_root, kind, path)
        # Suppression: a raw line containing `sb2-compat-ignore` silences findings on that line
        # (for deliberate probes of missing assets/APIs); duplicates (same line+message) are merged.
        lines = read_text(path).split("\n")
        kept, seen = [], set()
        for it in self.f.items[start:]:
            sev, rp, ln, check, msg = it
            if 0 < ln <= len(lines) and "sb2-compat-ignore" in lines[ln - 1]:
                continue
            if (rp, ln, check, msg) in seen:
                continue
            seen.add((rp, ln, check, msg))
            kept.append(it)
        self.f.items[start:] = kept

    def _check_file(self, scope_root, kind, path):
        text = read_text(path)
        rp = self.rel(path)
        is_lua = path.endswith(LUA_EXT)
        if is_lua:
            code, strings = lex_lua(text)
        else:
            code, strings = "", json_strings(text)
        if is_lua and kind == "mod":
            self.check_global(rp, code)
            self.check_keywords(rp, code)
            self.check_api(rp, code)
        if self.roots or os.path.isdir(scope_root):
            self.check_assets(scope_root, path, rp, strings)
        if not is_lua and kind == "mod" and path.endswith(".config"):
            self.check_pane(scope_root, rp, text)

    # -- 2a: keywords of the fork's Lua (source/extern/lua/llex.c luaX_tokens) that plain Lua 5.1 lacks:
    # a mod file using one as a name (local, field, parameter) fails to load in the game, while the
    # Lua 5.1/5.3/5.4 unit tests still pass (the universe script crashed on `local defer` in 2027-01).
    def check_keywords(self, rp, code):
        for word in ENGINE_EXTRA_KEYWORDS:
            for m in re.finditer(r"(?<![\w])%s(?![\w])" % word, code):
                self.f.add("ERROR", rp, lineno(code, m.start()), "KEYWORD",
                           "`%s` is a reserved word in the engine's Lua; rename it (file will not load)" % word)

    # -- 2: _G
    def check_global(self, rp, code):
        decl = re.compile(r"\blocal\s+_G\s*=\s*_G\s+or\s+_ENV\b")
        decl_line = None
        for m in decl.finditer(code):
            decl_line = lineno(code, m.start())
            break
        for m in re.finditer(r"(?<![\w.])_G\b", code):
            ln = lineno(code, m.start())
            if decl_line == ln:
                continue
            if decl_line is None or decl_line > ln:
                self.f.add("ERROR", rp, ln, "GLOBAL",
                           "`_G` used without preceding `local _G = _G or _ENV` (nil in Starbound scripts, KI-011)")
            break

    # -- 1: API
    def check_api(self, rp, code):
        if self.allow is None:
            return
        for ln, t, fn, is_call in scan_api_refs(code):
            if not is_call and t in CALL_ONLY_TABLES:
                continue
            if fn in self.allow.get(t, ()):
                continue
            if is_guarded(code, t, fn):
                self.f.add("INFO", rp, ln, "API",
                           "%s.%s is not in the vanilla API but is guarded by a type()/nil check" % (t, fn))
            else:
                self.f.add("ERROR", rp, ln, "API",
                           "%s.%s is not a vanilla Starbound API function (OpenStarbound-only?)" % (t, fn))

    # -- 3: assets
    def check_assets(self, scope_root, path, rp, strings):
        relative_ok = path.endswith((".object", ".item"))
        ext_re = "|".join(ASSET_EXTS)
        abs_re = re.compile(r"^/[^\s]*\.(?:%s)(?:[:?].*)?$" % ext_re, re.I)
        rel_re = re.compile(r"^[\w\-./]+\.(?:png|jpg)(?:[:?].*)?$", re.I)
        seen = set()
        for ln, s in strings:
            if abs_re.match(s):
                target = re.split(r"[:?]", s, 1)[0]
                base = None
            elif relative_ok and rel_re.match(s):
                target = re.split(r"[:?]", s, 1)[0]
                base = os.path.dirname(path)
            else:
                continue
            if any(x in target for x in ("..", "<", ">", "%", "{", "}")):
                continue
            if (ln, target) in seen:
                continue
            seen.add((ln, target))
            if base is not None:
                ok = os.path.isfile(os.path.join(base, target)) or self.asset_exists(scope_root, "/" + target)
                shown = target
            else:
                ok = self.asset_exists(scope_root, target)
                shown = target
            if not ok:
                if not self.roots:
                    continue  # nothing to compare to beyond own folder: reported as SKIP
                self.f.add("ERROR", rp, ln, "ASSET",
                           "asset %s not found in mod, vanilla or FU" % shown)

    # -- 4: ScriptPane
    def check_pane(self, scope_root, rp, text):
        try:
            d = load_json_tolerant(text)
        except ValueError:
            return  # not strict-parsable (e.g. patch fragments); other checks still ran
        if not isinstance(d, dict) or not isinstance(d.get("gui"), dict):
            return
        if "scripts" not in d and "scriptWidgetCallbacks" not in d:
            return
        listed = d.get("scriptWidgetCallbacks", [])
        if not isinstance(listed, list):
            listed = []
        used = {}

        def walk(node, key_path):
            if isinstance(node, dict):
                for k, v in node.items():
                    if k in CALLBACK_KEYS:
                        for cb in (v if isinstance(v, list) else [v]):
                            if isinstance(cb, str):
                                used.setdefault(cb, key_path)
                    walk(v, key_path + [k])
            elif isinstance(node, list):
                for v in node:
                    walk(v, key_path)
        walk(d["gui"], ["gui"])
        for cb, kp in sorted(used.items()):
            if cb in BUILTIN_CALLBACKS or cb in listed:
                continue
            self.f.add("ERROR", rp, line_of_string(text, cb), "PANE",
                       "widget callback '%s' (%s) missing in scriptWidgetCallbacks (crash on open, KI-001)"
                       % (cb, "/".join(kp)))
        defined, unresolved = set(), []
        for s in d.get("scripts", []):
            self.collect_globals(scope_root, s, defined, set(), unresolved)
        for s in unresolved:
            self.f.add("WARN", rp, line_of_string(text, s), "PANE", "script %s not found, cannot verify callbacks" % s)
        if not unresolved:
            for cb in listed:
                if cb not in defined:
                    self.f.add("WARN", rp, line_of_string(text, cb), "PANE",
                               "listed callback '%s' is not a global function in the pane scripts" % cb)

    def collect_globals(self, scope_root, asset, defined, seen, unresolved):
        if asset in seen:
            return
        seen.add(asset)
        found = None
        for root in [scope_root] + self.roots:
            p = os.path.join(root, asset.lstrip("/"))
            if os.path.isfile(p):
                found = p
                break
        if not found:
            unresolved.append(asset)
            return
        code, strings = lex_lua(read_text(found))
        for m in re.finditer(r"^function\s+(\w+)\s*\(", code, re.M):
            defined.add(m.group(1))
        for m in re.finditer(r"^(\w+)\s*=\s*function\b", code, re.M):
            defined.add(m.group(1))
        for m in re.finditer(r"\brequire\s*\(?\s*\"\s*(/[^\"]+)\"", read_text(found)):
            self.collect_globals(scope_root, m.group(1), defined, seen, [])


def line_of_string(text, s):
    m = re.search(r'"%s"' % re.escape(s), text)
    return lineno(text, m.start()) if m else 1


def default_scopes(repo):
    return [(os.path.join(repo, "mod"), "mod"),
            (os.path.join(repo, "mod_history"), "mod"),
            (os.path.join(repo, "prototypes", "q1_q2_storage_test"), "mod"),
            (os.path.join(repo, "prototypes", "q3_merchant_price_test"), "mod"),
            (os.path.join(repo, "mod_fu_cs"), "fu_copy")]


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--vanilla", default=DEFAULT_VANILLA)
    ap.add_argument("--fu", default=DEFAULT_FU)
    ap.add_argument("--repo", default=REPO)
    ap.add_argument("--allowlist", default=ALLOWLIST_FILE)
    ap.add_argument("--scope", action="append", help="mod dir to check with all checks (repeatable); default: repo scopes")
    ap.add_argument("--build-allowlist", action="store_true")
    a = ap.parse_args(argv)

    if a.build_allowlist:
        if not os.path.isdir(a.vanilla):
            print("ERROR: vanilla tree missing: %s" % a.vanilla)
            return 1
        data, n = build_allowlist(a.vanilla)
        total = sum(len(v) for v in data["tables"].values())
        print("wrote %s: %d functions from %d vanilla scripts (+ manual)" % (ALLOWLIST_FILE, total, n))
        return 0

    allow = load_allowlist(a.allowlist) if os.path.isfile(a.allowlist) else None
    scopes = [(s, "mod") for s in a.scope] if a.scope else default_scopes(a.repo)
    ck = Checker(a.repo, a.vanilla, a.fu, allow, scopes)
    res = ck.run()
    order = {"ERROR": 0, "WARN": 1, "INFO": 2}
    for sev, p, ln, check, msg in sorted(res.items, key=lambda x: (order[x[0]], x[1], x[2])):
        print("%s:%d: %s [%s] %s" % (p, ln, sev, check, msg))
    for s in ck.skipped:
        print("SKIP: %s" % s)
    print("summary: %d error(s), %d warning(s), %d info, %d skipped check group(s)"
          % (res.count("ERROR"), res.count("WARN"), res.count("INFO"), len(ck.skipped)))
    if res.count("ERROR"):
        return 1
    return 2 if ck.skipped else 0


if __name__ == "__main__":
    sys.exit(main())
