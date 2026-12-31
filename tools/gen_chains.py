#!/usr/bin/env python3
"""Generate mod/configs/sb2_chains.config from FU + vanilla recipes (docs/industrial-chains.md 4).

FU is only READ. The output is a view of FU recipes: relative price weights of inputs,
never a change of recipes or prices.

Usage (repo root):
  python tools/gen_chains.py --fu DIR --vanilla DIR                    # rewrite config
  python tools/gen_chains.py --fu DIR --vanilla DIR --check            # exit 1 if stale
  python tools/gen_chains.py --fu DIR --vanilla DIR --report FILE      # write measurement report
FU/vanilla dirs may also come from env SB2_FU_DIR / SB2_VANILLA_DIR.
"""
import argparse
import collections
import copy
import hashlib
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gen_commodities as gc  # noqa: E402  (lenient JSON, patch ops)

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TAGS = os.path.join(ROOT, "mod", "configs", "sb2_economy_tags.config")
RULES = os.path.join(ROOT, "mod", "configs", "sb2_chains_rules.config")
OUT = os.path.join(ROOT, "mod", "configs", "sb2_chains.config")

GENERATOR_VERSION = 1
SENTINELS = 20
MIN_PRICE = 5
# fu_furnace_common.lua consumes `count = 2` ore per craft and emits one bar (arc smelter and blast
# furnace); the bonus table only adds by-products. Verified against the script on every run.
FURNACE_SCRIPT = "objects/power/fu_furnace_common.lua"
FURNACE_INPUT_COUNT = 2
FURNACES = ("objects/power/isn_arcsmelter/isn_arcsmelter.object",
            "objects/power/fu_blastfurnace/fu_blastfurnace.object")
# (label, file) of list-style machine recipes; output amounts may be [t1, t2, t3] (t1 is used)
MACHINES = (("extractionlab", "objects/generic/extractionlab_recipes.config"),
            ("xenolab", "objects/generic/xenostation_recipes.config"),
            ("fu_liquidmixer", "objects/power/fu_liquidmixer/fu_liquidmixer_recipes.config"))
PRICE_DIRS = ("items", "objects")
PIXELS = "money"


class ChainError(Exception):
    pass


# ------------------------------------------------------------------ JSON patch (RFC 6902 subset)

def _pointer(doc, path):
    parts = [p.replace("~1", "/").replace("~0", "~") for p in path.split("/")[1:]]
    node = doc
    for p in parts[:-1]:
        node = node[int(p)] if isinstance(node, list) else node[p]
    return node, parts[-1]


def _apply_op(doc, op):
    node, key = _pointer(doc, op["path"])
    kind = op["op"]
    if isinstance(node, list):
        idx = len(node) if key == "-" else int(key)
        if kind == "add":
            node.insert(idx, copy.deepcopy(op["value"]))
        elif kind == "replace":
            node[idx] = copy.deepcopy(op["value"])
        elif kind == "remove":
            del node[idx]
        elif kind == "test":
            ok = idx < len(node) and node[idx] == op.get("value")
            if ok == bool(op.get("inverse")):
                raise KeyError("test failed")
        else:
            raise ChainError("unsupported patch op " + kind)
    else:
        if kind in ("add", "replace"):
            node[key] = copy.deepcopy(op["value"])
        elif kind == "remove":
            del node[key]
        elif kind == "test":
            ok = key in node and ("value" not in op or node[key] == op["value"])
            if ok == bool(op.get("inverse")):
                raise KeyError("test failed")
        else:
            raise ChainError("unsupported patch op " + kind)


def apply_patch(data, patch):
    """Starbound patch: a list of ops, or a list of op batches (a failing batch is skipped)."""
    batches = patch if patch and isinstance(patch[0], list) else [patch]
    for batch in batches:
        work = copy.deepcopy(data)
        try:
            for op in batch:
                _apply_op(work, op)
        except (KeyError, IndexError, ValueError, TypeError):
            continue
        data = work
    return data


# ------------------------------------------------------------------ loading

def _walk(base, suffix):
    for dp, dirs, files in os.walk(base):
        dirs.sort()
        for f in sorted(files):
            if f.endswith(suffix):
                path = os.path.join(dp, f)
                yield path, os.path.relpath(path, base).replace(os.sep, "/")


class Assets:
    def __init__(self, fu_dir, vanilla_dir):
        self.fu, self.vanilla = fu_dir, vanilla_dir
        self.digest = {}  # "rel" -> sha1 of every used source file (fingerprint)

    def read(self, root, rel):
        path = os.path.join(root, rel)
        with open(path, "rb") as fh:
            raw = fh.read().replace(b"\r\n", b"\n")
        tag = ("fu:" if root == self.fu else "vanilla:") + rel
        self.digest[tag] = hashlib.sha1(raw).hexdigest()
        return json.loads(gc.strip_comments(raw.decode("utf-8", errors="replace")))

    def fingerprint(self):
        h = hashlib.sha1()
        for key in sorted(self.digest):
            h.update(("%s %s\n" % (key, self.digest[key])).encode("utf-8"))
        return "sha1:" + h.hexdigest()

    # prices -------------------------------------------------------------
    def prices(self, warnings):
        """name -> price from every item/object file (FU wins), FU patches applied."""
        files = {}
        for root in (self.vanilla, self.fu):
            for sub in PRICE_DIRS:
                for path, rel in _walk(os.path.join(root, sub), ""):
                    ext = os.path.splitext(rel)[1]
                    if ext in (".png", ".frames", ".animation", ".lua", ".ogg", ".wav", ".patch", ".disabled",
                               ".particle", ".config", ".treasurepools", ".weaponability", ".material", ".matmod"):
                        continue
                    files[sub + "/" + rel] = root
        out = {}
        for rel in sorted(files):
            try:
                data = self.read_silent(files[rel], rel)
            except (ValueError, UnicodeDecodeError):
                continue
            if not isinstance(data, dict):
                continue
            name = data.get("itemName") or data.get("objectName")
            if not name:
                continue
            patch = os.path.join(self.fu, rel + ".patch")
            if os.path.isfile(patch):
                try:
                    data = apply_patch(data, gc.load_json_lenient(patch))
                except ValueError:
                    warnings.append("unreadable patch " + rel + ".patch")
            price = data.get("price")
            out[name] = float(price) if isinstance(price, (int, float)) and price > 0 else 0.0
        return out

    def read_silent(self, root, rel):
        with open(os.path.join(root, rel), encoding="utf-8", errors="replace") as fh:
            return json.loads(gc.strip_comments(fh.read()))

    # recipes ------------------------------------------------------------
    def recipes(self, warnings):
        """[{path, inputs{}, output, count, groups[], machine}] after overrides and patches."""
        files = {}
        for root in (self.vanilla, self.fu):
            for _, rel in _walk(os.path.join(root, "recipes"), ".recipe"):
                files["recipes/" + rel] = root
        stats = collections.Counter()
        stats["vanilla_recipes"] = sum(1 for _ in _walk(os.path.join(self.vanilla, "recipes"), ".recipe"))
        stats["fu_recipes"] = sum(1 for _ in _walk(os.path.join(self.fu, "recipes"), ".recipe"))
        out = []
        for rel in sorted(files):
            try:
                data = self.read(files[rel], rel)
            except ValueError:
                warnings.append("unreadable recipe " + rel)
                continue
            if os.path.isfile(os.path.join(self.fu, rel + ".patch")):
                data = apply_patch(data, self.read(self.fu, rel + ".patch"))
                stats["patched"] += 1
            rec = self.normalize(data, rel, stats, warnings)
            if rec:
                out.append(rec)
        return out, stats

    @staticmethod
    def normalize(data, rel, stats, warnings):
        groups = data.get("groups") or []
        inputs = collections.OrderedDict()
        for entry in data.get("input") or []:
            name = entry.get("item") or entry.get("name")
            if not name:
                warnings.append("recipe %s: input without item" % rel)
                return None
            inputs[name] = inputs.get(name, 0) + amount_of(entry.get("count") or 1)
        output = data.get("output") or {}
        name = output.get("item") or output.get("name")
        if not name:
            warnings.append("recipe %s: no output" % rel)
            return None
        if PIXELS in inputs or data.get("currencyInputs"):
            stats["excluded_pixel_input"] += 1
            return None
        if "refinery" in groups or name == PIXELS:
            stats["excluded_refinery"] += 1
            return None
        if not inputs:
            stats["excluded_no_input"] += 1
            return None
        return {"path": rel, "inputs": dict(inputs), "output": name, "count": amount_of(output.get("count") or 1),
                "groups": list(groups), "machine": None}

    def machine_recipes(self, warnings):
        out = []
        script = os.path.join(self.fu, FURNACE_SCRIPT)
        furnaces = [f for f in FURNACES if os.path.isfile(os.path.join(self.fu, f))]
        if furnaces:
            if not os.path.isfile(script):
                raise ChainError("furnaces present but %s is missing" % FURNACE_SCRIPT)
            with open(script, encoding="utf-8", errors="replace") as fh:
                if "count = %d, data={}" % FURNACE_INPUT_COUNT not in fh.read():
                    raise ChainError("%s no longer consumes %d per craft, update gen_chains.py"
                                     % (FURNACE_SCRIPT, FURNACE_INPUT_COUNT))
        for rel in furnaces:
            label = os.path.splitext(os.path.basename(rel))[0]
            data = self.read(self.fu, rel)
            for src, dst in sorted(data.get("inputsToOutputs", {}).items()):
                out.append({"path": rel + "#" + src, "inputs": {src: FURNACE_INPUT_COUNT}, "output": dst,
                            "count": 1, "groups": [], "machine": label})
        for label, rel in MACHINES:
            if not os.path.isfile(os.path.join(self.fu, rel)):
                warnings.append("machine config missing: " + rel)
                continue
            for i, entry in enumerate(self.read(self.fu, rel)):
                inputs = {k: amount_of(v) for k, v in (entry.get("inputs") or {}).items()}
                if not inputs or PIXELS in inputs:
                    continue
                for dst, amount in sorted((entry.get("outputs") or {}).items()):
                    amount = amount_of(amount)
                    if amount and amount > 0 and dst != PIXELS:
                        out.append({"path": "%s#%04d" % (rel, i), "inputs": inputs, "output": dst,
                                    "count": amount, "groups": [], "machine": label})
        return out


# ------------------------------------------------------------------ graph

def amount_of(value):
    """Item amount: number, numeric string or [t1, t2, t3] (t1 = lowest machine tier)."""
    if isinstance(value, list):
        value = value[0] if value else 0
    try:
        return float(value) if not float(value).is_integer() else int(float(value))
    except (TypeError, ValueError):
        raise ChainError("bad item amount %r" % (value,))


def input_value(recipe, prices):
    return sum(prices.get(i, 0.0) * q for i, q in recipe["inputs"].items())


def canonical(recipes, prices, tracked, raw):
    """output -> (recipe, alternative count). Normal recipe before machine, a recipe with a tracked
    input before one without, then cheapest input value, then path. Raw items never have a recipe."""
    by_out = collections.defaultdict(list)
    for r in recipes:
        if r["output"] not in raw:
            by_out[r["output"]].append(r)
    out = {}
    for name, lst in by_out.items():
        def key(r):
            return (r["machine"] is not None, not any(i in tracked for i in r["inputs"]),
                    input_value(r, prices) / r["count"], r["path"])
        out[name] = (min(lst, key=key), len(lst) - 1)
    return out


def strongly_connected(graph):
    """Tarjan, iterative. graph: node -> list of successors. Returns list of components."""
    index, low, stack, on, result = {}, {}, [], set(), []
    counter = 0
    for root in sorted(graph):
        if root in index:
            continue
        work = [(root, iter(graph.get(root, ())))]
        index[root] = low[root] = counter
        counter += 1
        stack.append(root)
        on.add(root)
        while work:
            node, it = work[-1]
            advanced = False
            for nxt in it:
                if nxt not in index:
                    index[nxt] = low[nxt] = counter
                    counter += 1
                    stack.append(nxt)
                    on.add(nxt)
                    work.append((nxt, iter(graph.get(nxt, ()))))
                    advanced = True
                    break
                if nxt in on:
                    low[node] = min(low[node], index[nxt])
            if advanced:
                continue
            work.pop()
            if work:
                low[work[-1][0]] = min(low[work[-1][0]], low[node])
            if low[node] == index[node]:
                comp = []
                while True:
                    n = stack.pop()
                    on.discard(n)
                    comp.append(n)
                    if n == node:
                        break
                result.append(comp)
    return result


def break_cycles(canon):
    """Drop every edge inside a strongly connected component. Returns (inputs map, cycles)."""
    graph = {o: sorted(r["inputs"]) for o, (r, _) in canon.items()}
    cycles, comp_of = [], {}
    for comp in strongly_connected(graph):
        self_loop = len(comp) == 1 and comp[0] in graph.get(comp[0], ())
        if len(comp) > 1 or self_loop:
            comp = sorted(comp)
            cycles.append(comp)
            for n in comp:
                comp_of[n] = len(cycles)
    edges = {}
    for o, succ in graph.items():
        edges[o] = [i for i in succ if not (o in comp_of and comp_of.get(i) == comp_of[o])]
    return edges, sorted(cycles)


def weights(recipe, prices):
    total = input_value(recipe, prices)
    if total <= 0:
        return {}
    return {i: prices.get(i, 0.0) * q / total for i, q in recipe["inputs"].items() if prices.get(i, 0.0) > 0}


def safe_ratio(recipe, prices, anti):
    out_value = recipe["count"] * prices.get(recipe["output"], 0.0) * anti["sell_factor_ref"]
    if out_value <= 0:
        return 100.0  # FU: unsellable output, no loop possible
    return min(100.0, input_value(recipe, prices) * anti["buy_factor_ref"] / out_value)


def group_match(groups, patterns):
    for g in groups:
        for p in patterns:
            if g == p or (p.endswith("*") and g.startswith(p[:-1])):
                return True
    return False


def chain_depth(node, edges, tracked, memo):
    """Longest path (number of recipe steps) from a raw tracked item; 0 for a leaf."""
    if node in memo:
        return memo[node]
    stack = [node]
    while stack:
        n = stack[-1]
        pending = [i for i in edges.get(n, ()) if i not in memo]
        if pending:
            stack.extend(pending)
            continue
        below = [memo[i] + 1 for i in edges.get(n, ()) if memo[i] > 0 or i in tracked]
        memo[n] = max(below) if below else 0
        stack.pop()
    return memo[node]


def _tracked_depth(node, edges, seen):
    """Depth over runtime edges only (tracked inputs) = economic days until a change arrives."""
    if node not in edges or node in seen:
        return 0
    return 1 + max(_tracked_depth(i[0], edges, seen + (node,)) for i in edges[node]["in"])


def expand(node, canon, edges, prices, tracked, max_depth, memo):
    """{tracked leaf: (weight, depth, via path)} of a derived node; weights of parallel paths add up,
    depth and via come from the heaviest path. Returns None if it has no tracked leaf within max_depth."""
    key = (node, max_depth)
    if key in memo:
        return memo[key]
    result = {}
    if max_depth > 0 and node in canon:
        for child, w in sorted(weights(canon[node][0], prices).items()):
            if child not in edges.get(node, ()):
                continue
            if child in tracked:
                parts = {child: (1.0, 0, [])}
            else:
                parts = expand(child, canon, edges, prices, tracked, max_depth - 1, memo) or {}
            for leaf, (lw, depth, via) in parts.items():
                entry = (w * lw, depth + 1, [child] + via if child != leaf else [child], w * lw)
                old = result.get(leaf)
                if old is None:
                    result[leaf] = entry
                else:
                    best = entry if entry[3] > old[3] else old
                    result[leaf] = (old[0] + entry[0], best[1], best[2], best[3])
    memo[key] = {k: (v[0], v[1], v[2]) for k, v in result.items()} or None
    return memo[key]


def build(recipes, prices, tracked, rules):
    """tracked: {name: category}. Returns (config without fingerprint, measurements)."""
    gen = rules["generator"]
    anti = rules["anti_exploit"]
    raw = {n for n, c in tracked.items() if c in gen.get("raw_categories", [])}
    canon = canonical(recipes, prices, tracked, raw)
    edges_graph, cycles = break_cycles(canon)

    edges = {}
    for name in sorted(tracked):
        if name not in canon:
            continue
        recipe, alts = canon[name]
        w = weights(recipe, prices)
        inputs = [[i, round(w[i], 4), recipe["inputs"][i]] for i in sorted(w)
                  if i in tracked and i in edges_graph[name]]
        inputs = [e for e in inputs if e[1] > 0]
        if not inputs:
            continue
        inputs.sort(key=lambda e: (-e[1], e[0]))
        edges[name] = {"in": inputs, "count": recipe["count"], "recipe": recipe["path"], "alt_count": alts,
                       "safe_ratio": round(safe_ratio(recipe, prices, anti), 3)}

    memo, derived = {}, {}
    for name in sorted(canon):
        recipe = canon[name][0]
        groups = recipe["groups"]
        # a price under 5 px cannot visibly move (the 0.1x clamp rounds to 0-1 px)
        if name in tracked or recipe["machine"] is not None or prices.get(name, 0.0) < MIN_PRICE:
            continue
        if not group_match(groups, gen["derived_groups"]) or group_match(groups, gen["excluded_groups"]):
            continue
        parts = expand(name, canon, edges_graph, prices, tracked, gen["max_derived_depth"], memo)
        if not parts:
            continue
        # coverage: share of the recipe input value carried by inputs that reach tracked items
        w = weights(recipe, prices)
        coverage = sum(v for i, v in w.items() if i in edges_graph[name]
                       and (i in tracked or expand(i, canon, edges_graph, prices, tracked,
                                                   gen["max_derived_depth"] - 1, memo)))
        if coverage < gen["min_coverage"]:
            continue
        leaves = sorted(parts.items(), key=lambda kv: (-kv[1][0], kv[0]))
        leaves = [(l, v) for l, v in leaves if v[0] >= gen["min_leaf_weight"]][:gen["max_leaves"]]
        if not leaves:
            continue
        derived[name] = {"leaves": [[l, round(v[0], 4), v[1]] for l, v in leaves], "via": leaves[0][1][2],
                         "safe_ratio": round(safe_ratio(recipe, prices, anti), 3),
                         "uncraftable": "nouncrafting" not in groups}
    if len(derived) > gen["max_derived_nodes"]:
        raise ChainError("derived nodes %d exceed max_derived_nodes %d (narrow derived_groups or raise the limit)"
                         % (len(derived), gen["max_derived_nodes"]))

    use_count, use_out = collections.Counter(), collections.defaultdict(set)
    for r in recipes:
        if r["machine"] is not None:
            continue
        for i in r["inputs"]:
            if i in tracked:
                use_count[i] += 1
                use_out[i].add(r["output"])
    consumers = {}
    for item in sorted(use_count):
        best = sorted(use_out[item], key=lambda o: (o not in derived, -prices.get(o, 0.0), o))[:3]
        consumers[item] = {"count": use_count[item], "top": best}

    sentinels = []
    normal = sorted((n for n in edges if not edges[n]["recipe"].count("#")),
                    key=lambda n: (prices.get(n, 0.0), n))
    by_path = {r["path"]: r for r in recipes}
    for k in range(min(SENTINELS, len(normal))):
        name = normal[k * len(normal) // min(SENTINELS, len(normal))]
        r = by_path[edges[name]["recipe"]]
        sentinels.append({"out": name, "in": dict(sorted(r["inputs"].items())), "count": r["count"]})

    depth_memo = {}
    all_depth = collections.Counter(chain_depth(n, edges_graph, tracked, depth_memo) for n in canon)
    measure = {
        "outputs_with_recipe": len(canon),
        "depth_hist": dict(sorted((d, c) for d, c in all_depth.items() if d > 0)),
        "tracked_depth_hist": dict(sorted(collections.Counter(
            chain_depth(n, edges_graph, tracked, depth_memo) for n in edges).items())),
        "cycles": cycles,
        "tracked_in_cycles": sorted({n for c in cycles for n in c if n in tracked}),
        "edges": len(edges),
        "derived": len(derived),
        "low_safe_edges": sorted((n, e["safe_ratio"]) for n, e in edges.items() if e["safe_ratio"] < 1.2),
        "low_safe_derived": sum(1 for e in derived.values() if e["safe_ratio"] < 1.2),
        # buy the product, uncraft it, sell the parts: out*buy / (in*sell) = (buy/sell)^2 / safe_ratio
        "low_safe_uncraftable": sum(1 for e in derived.values() if e["uncraftable"] and e["safe_ratio"] > 0
                                    and (anti["buy_factor_ref"] / anti["sell_factor_ref"]) ** 2 / e["safe_ratio"] < 1.5),
        "runtime_depth_hist": dict(sorted(collections.Counter(
            _tracked_depth(n, edges, ()) for n in edges).items())),
    }
    for e in derived.values():
        del e["uncraftable"]
    config = {
        "schema_version": 1,
        "generator_version": GENERATOR_VERSION,
        "sentinels": sentinels,
        "edges": edges,
        "consumers": consumers,
        "cycles": [c for c in cycles if any(n in tracked for n in c)],
        "derived": derived,
    }
    return config, measure


# ------------------------------------------------------------------ output

def render(config):
    """Deterministic, one entry per line (readable diff)."""
    def line(v):
        return json.dumps(v, ensure_ascii=False, sort_keys=True, separators=(",", ":"))
    order = ["schema_version", "generator_version", "fu_fingerprint", "generated_from", "sentinels",
             "edges", "consumers", "cycles", "derived"]
    parts = []
    for key in order:
        v = config[key]
        if isinstance(v, dict) and key != "generated_from":
            inner = ",\n".join("    %s: %s" % (json.dumps(k), line(v[k])) for k in sorted(v))
            parts.append('  "%s": {\n%s\n  }' % (key, inner))
        elif isinstance(v, list):
            inner = ",\n".join("    " + line(x) for x in v)
            parts.append('  "%s": [\n%s\n  ]' % (key, inner))
        else:
            parts.append('  "%s": %s' % (key, line(v)))
    return "{\n" + ",\n".join(parts) + "\n}\n"


def render_report(config, measure, stats, warnings, size):
    lines = ["# Industrial chains: phase I0 measurements (generated by tools/gen_chains.py)", "",
             "| Measure | Value |", "|---|---|"]

    def row(k, v):
        lines.append("| %s | %s |" % (k, v))
    row("FU recipe files / vanilla recipe files", "%d / %d" % (stats["fu_recipes"], stats["vanilla_recipes"]))
    row("recipes with a FU .recipe.patch applied", stats["patched"])
    row("excluded: pixel input (shops)", stats["excluded_pixel_input"])
    row("excluded: refinery-to-pixels", stats["excluded_refinery"])
    row("machine recipes added", stats["machine"])
    row("outputs with a canonical recipe", measure["outputs_with_recipe"])
    row("tracked items with chain edges", measure["edges"])
    row("derived (finished goods) nodes", measure["derived"])
    row("cycles (strongly connected components)", len(measure["cycles"]))
    row("derived nodes with safe_ratio < 1.2", measure["low_safe_derived"])
    row("derived, uncraftable, loop ratio under 1.5", measure["low_safe_uncraftable"])
    row("sb2_chains.config size", "%d KB" % (size // 1024))
    lines += ["", "## Chain depth (longest path of recipe steps from a tracked item, all canonical outputs)",
              "", "| depth | outputs |", "|---|---|"]
    lines += ["| %d | %d |" % (d, c) for d, c in measure["depth_hist"].items()]
    lines += ["", "## Runtime depth of tracked edges (tracked inputs only = days of lag)", "",
              "| depth | items |", "|---|---|"]
    lines += ["| %d | %d |" % (d, c) for d, c in measure["runtime_depth_hist"].items()]
    lines += ["", "## Depth of tracked items with edges (full recipe graph)", "", "| depth | items |", "|---|---|"]
    lines += ["| %d | %d |" % (d, c) for d, c in measure["tracked_depth_hist"].items()]
    lines += ["", "## Tracked edges", "", "| item | inputs (weight x qty) | recipe | safe_ratio |", "|---|---|---|---|"]
    for name in sorted(config["edges"]):
        e = config["edges"][name]
        lines.append("| %s | %s | %s | %s |" % (name, ", ".join("%s %.2f x%s" % tuple(i) for i in e["in"]),
                                              e["recipe"], e["safe_ratio"]))
    lines += ["", "## Cycles with a tracked item (edges inside are dropped)", ""]
    for c in config["cycles"]:
        shown = ", ".join(c[:12]) + (" ... (%d items)" % len(c) if len(c) > 12 else "")
        lines.append("- " + shown)
    lines += ["", "Cycles without a tracked item: %d." % (len(measure["cycles"]) - len(config["cycles"]))]
    lines += ["", "## Tracked edges with safe_ratio < 1.2", ""]
    lines += ["- %s: %s" % p for p in measure["low_safe_edges"]] or ["- none"]
    lines += ["", "## Notes", "",
              "- Arc smelter and blast furnace consume 2 ore per bar (`fu_furnace_common.lua`), not 1 as the design"
              " draft said; their only advantage is the by-product table.",
              "- Depth in the full recipe graph is long (transmutation and machine recipes), but it does not reach the"
              " runtime: prices follow tracked inputs only and derived nodes are capped at max_derived_depth.",
              "- `root.assetJson` subpath cost in game is not measured (no game run); derived nodes are not read at"
              " runtime before phase I3."]
    lines += ["", "## Warnings", "", "%d warnings." % len(warnings)]
    lines += ["- " + w for w in sorted(warnings)[:20]]
    return "\n".join(lines) + "\n"


def generate(fu, vanilla, tags_cfg, rules):
    warnings = []
    assets = Assets(fu, vanilla)
    recipes, stats = assets.recipes(warnings)
    machine = assets.machine_recipes(warnings)
    stats["machine"] = len(machine)
    prices = assets.prices(warnings)
    tracked = {n: e["category"] for n, e in tags_cfg["item_overrides"].items()}
    config, measure = build(recipes + machine, prices, tracked, rules)
    config["fu_fingerprint"] = assets.fingerprint()
    config["generated_from"] = {"fu_recipes": stats["fu_recipes"], "vanilla_recipes": stats["vanilla_recipes"],
                                "machines": sorted({r["machine"] for r in machine})}
    return config, measure, stats, warnings


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--fu", default=os.environ.get("SB2_FU_DIR"))
    ap.add_argument("--vanilla", default=os.environ.get("SB2_VANILLA_DIR"))
    ap.add_argument("--check", action="store_true")
    ap.add_argument("--report")
    args = ap.parse_args(argv)
    if not args.fu or not args.vanilla:
        ap.error("--fu and --vanilla (or SB2_FU_DIR / SB2_VANILLA_DIR) are required")
    for d in (args.fu, args.vanilla):
        if not os.path.isdir(os.path.join(d, "recipes")):
            ap.error("not an unpacked asset dir (no recipes/): " + d)
    with open(TAGS, encoding="utf-8") as fh:
        tags_cfg = json.load(fh)
    with open(RULES, encoding="utf-8") as fh:
        rules = json.load(fh)
    try:
        config, measure, stats, warnings = generate(args.fu, args.vanilla, tags_cfg, rules)
    except ChainError as exc:
        print("ERROR: %s" % exc)
        return 1
    text = render(config)
    if args.report:
        with open(args.report, "w", encoding="utf-8", newline="\n") as fh:
            fh.write(render_report(config, measure, stats, warnings, len(text.encode("utf-8"))))
    if args.check:
        current = ""
        if os.path.isfile(OUT):
            with open(OUT, encoding="utf-8") as fh:
                current = fh.read().replace("\r\n", "\n")
        if current != text:
            print("ERROR: sb2_chains.config is stale, run tools/gen_chains.py")
            return 1
        print("chains OK: %d edges, %d derived" % (measure["edges"], measure["derived"]))
        return 0
    with open(OUT, "w", encoding="utf-8", newline="\n") as fh:
        fh.write(text)
    print("wrote %s: %d edges, %d derived, %d cycles, %d warnings"
          % (os.path.relpath(OUT, ROOT), measure["edges"], measure["derived"], len(measure["cycles"]), len(warnings)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
