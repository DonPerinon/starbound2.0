#!/usr/bin/env python3
"""Canvas draw commands of the price graph for the pane preview, produced by the real Lua layout.

The preview renderer (tools/render_pane_preview.py) cannot run Lua, so this runs
sb2_price_graph.markers/layout on sample data and writes prototypes/pane_preview/sb2_price_graph_ops.json.
Run from the repo root after changing the graph: python tools/gen_price_graph_preview.py [--check]
Needs: pip install lupa
"""
import json
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
OUT = os.path.join(ROOT, "prototypes", "pane_preview", "sb2_price_graph_ops.json")

SCRIPT = r"""
package.path = "./mod/scripts/?.lua;" .. package.path
local pg = require("sb2_price_graph")
local view = require("sb2_market_view")
local i18n = require("sb2_i18n")
i18n.reset(); i18n.load("cs")
local T = i18n.t
local pane = SB2_TEST_CONFIGS["/objects/sb2_market/sb2_market_pane.config"].sb2
local prices = { 30, 30, 31, 33, 39, 42, 42, 41, 36, 34, 32, 28, 26, 26, 29, 33, 37, 40, 32, 28 }
local points = {}
for i = 1, #prices do points[i] = { day = 142 + i, price = prices[i] } end
local function rec(d, ty, p) return { n = d, d = d, t = ty, p = p } end
local markers, omitted = pg.markers({ station_id = "s", item = "i", category = "ore", from_day = 143, to_day = 162,
  records = { rec(147, "faction.blockade_start", { faction = "apex", station = "s" }),
    rec(153, "faction.blockade_end", { faction = "apex", station = "s" }),
    rec(154, "market.shortage_end", { category = "ore", station = "s" }),
    rec(159, "market.shortage", { category = "ore", station = "s" }),
    rec(161, "market.player_pressure", { item = "i", station = "s", pct = 12, player = "Gamma" }) },
  arrivals = { 151 }, departures = { 156 }, kinds = pane.priceGraph.kinds, max = pg.markerCapacity(pane.priceGraph, false) })
return pg.layout({ cfg = pane.priceGraph, colors = pane.colors, metrics = view.newMetrics(pane.textMetrics), translate = T,
  faction_name = function(id) return i18n.section("faction")[id] end, thousands = T("num.thousands"),
  points = points, base = 30, markers = markers, omitted = omitted })
"""


def to_py(value):
    if not hasattr(value, "items"):
        return value
    keys = list(value.keys())
    if keys and all(isinstance(k, int) for k in keys):
        return [to_py(value[k]) for k in sorted(keys)]
    return {k: to_py(value[k]) for k in sorted(keys)}


def generate():
    from lupa.lua51 import LuaRuntime
    import run_lua_tests
    os.chdir(ROOT)
    runtime = LuaRuntime(unpack_returned_tuples=True)
    run_lua_tests.load_configs(runtime)
    ops = to_py(runtime.execute(SCRIPT))
    return "[\n" + ",\n".join(json.dumps(op, ensure_ascii=False) for op in ops) + "\n]\n"


def main():
    text = generate()
    if "--check" in sys.argv:
        with open(OUT, encoding="utf-8") as fh:
            if fh.read() != text:
                print("price graph preview ops are stale, run python tools/gen_price_graph_preview.py")
                return 1
        print("price graph preview ops up to date")
        return 0
    with open(OUT, "w", encoding="utf-8", newline="\n") as fh:
        fh.write(text)
    print("wrote", OUT)
    return 0


if __name__ == "__main__":
    sys.exit(main())
