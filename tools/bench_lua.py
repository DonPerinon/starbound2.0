#!/usr/bin/env python3
"""CPU benchmark of the mod's Lua outside the game (not part of the test run).

Usage from the repo root:
  python tools/bench_lua.py                      # all suites, Lua 5.1 + 5.3, 8/30/100 stations
  python tools/bench_lua.py --stations 30 --lua 51 --suite host --json out.json
Requires lupa (as run_lua_tests.py). Suites live in mod/tests/bench/; numbers are PUC Lua on the
developer machine, engine marshalling is excluded (see docs/performance-baseline.md).
"""
import argparse, json, os, sys, time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
import run_lua_tests  # noqa: E402  (also chdirs to the repo root)

SUITES = {
    "host": "mod/tests/bench/bench_host.lua",
    "client": "mod/tests/bench/bench_client.lua",
}
# suites too expensive for 100 stations are still run there: the fixture is the main cost
DEFAULT_STATIONS = (8, 30, 100)


def run(version, suite, stations, scale, warmup):
    mod = __import__(f"lupa.lua{version}", fromlist=["LuaRuntime"])
    rt = mod.LuaRuntime(unpack_returned_tuples=True)
    run_lua_tests.load_configs(rt)
    g = rt.globals()
    g["BENCH_CLOCK"] = time.perf_counter
    g["BENCH_STATIONS"] = stations
    g["BENCH_SCALE"] = scale
    g["BENCH_WARMUP"] = warmup
    B = rt.execute(open(SUITES[suite], encoding="utf-8").read())
    results = [dict(r.items()) for r in B.results.values()]
    sizes = [dict(r.items()) for r in B.sizes.values()]
    errors = list(B.log_errors.values())
    for row in results + sizes:
        row.update(lua=version, stations=stations, suite=suite)
    return results, sizes, errors


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--stations", type=int, nargs="+", default=list(DEFAULT_STATIONS))
    ap.add_argument("--lua", nargs="+", default=["51", "53"], choices=["51", "53", "54"])
    ap.add_argument("--suite", nargs="+", default=list(SUITES), choices=list(SUITES))
    ap.add_argument("--scale", type=float, default=1.0, help="multiplier of the sample counts")
    ap.add_argument("--warmup", type=int, default=40, help="simulated economy days before measuring")
    ap.add_argument("--json", help="write raw results to this file")
    a = ap.parse_args()
    all_results, all_sizes = [], []
    for version in a.lua:
        for stations in a.stations:
            for suite in a.suite:
                t0 = time.perf_counter()
                results, sizes, errors = run(version, suite, stations, a.scale, a.warmup)
                print(f"\n== Lua {version} | {stations} stations | {suite} "
                      f"({time.perf_counter() - t0:.0f} s, {len(errors)} logged errors)")
                for e in sorted(set(errors))[:5]:
                    print("   logged error:", e[:200])
                print(f"{'group':10} {'name':58} {'gc':4} {'n':>5} {'median':>9} {'p99':>9} {'max':>9}  note")
                for r in results:
                    print(f"{r['group']:10} {r['name'][:58]:58} {r['gc']:4} {r['n']:5d} {r['median']:9.3f} "
                          f"{r['p99']:9.3f} {r['max']:9.3f}  {r['note']}")
                for s in sizes:
                    print(f"size       {s['name'][:58]:58} {s['kb']:9.1f} KB  {s['note']}")
                sys.stdout.flush()
                all_results += results
                all_sizes += sizes
    if a.json:
        with open(a.json, "w", encoding="utf-8") as fh:
            json.dump({"results": all_results, "sizes": all_sizes}, fh, indent=1)
    return 0


if __name__ == "__main__":
    sys.exit(main())
