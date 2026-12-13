"""Starbound script contexts have no _G (KI-011). Load every mod/scripts module in a
Lua 5.4 state where _G is nil, the way the game does, and check each registers itself.
Run: python tools/test_no_global_G.py   (needs lupa, same as run_lua_tests.py)"""
import glob, os, sys
import lupa.lua54 as L

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
lua = L.LuaRuntime(unpack_returned_tuples=True)
_root = ROOT.replace("\\", "/")
lua.execute("package.path = [[%s/mod/scripts/?.lua;%s/mod_history/scripts/?.lua;]] .. package.path" % (_root, _root))
lua.execute("SB2_TEST_CONFIGS = {}; _G = nil")
fails = []
for path in sorted(glob.glob(os.path.join(ROOT, "mod", "scripts", "sb2_*.lua"))
                   + glob.glob(os.path.join(ROOT, "mod_history", "scripts", "sb2_*.lua"))):
    name = os.path.splitext(os.path.basename(path))[0]
    ok, err = lua.execute('local ok, e = pcall(require, "%s"); return ok, tostring(e)' % name)
    registered = lua.execute('return rawget(_ENV, "%s") ~= nil' % name)
    status = "OK" if ok and registered else "FAIL"
    if status == "FAIL":
        fails.append(name)
    print(f"{status} {name}" + ("" if ok else f": {err}"))
lua.execute('assert(_G == nil, "test setup: _G should be nil")')
print("ALL PASS" if not fails else "FAILED: " + ", ".join(fails))
sys.exit(1 if fails else 0)
