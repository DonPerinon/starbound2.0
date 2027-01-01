#!/usr/bin/env python3
"""Smoke test for extract_strings + build_patches on the bundled fixture."""
import json, os, shutil, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
PY = sys.executable


def run(*args):
    return subprocess.run([PY, *args], check=True, capture_output=True, text=True).stdout


def check_tooltips_abilities_categories(tmp):
    # .tooltip labels, .weaponability names, category labels from the config and from a mod's patch
    sys.path.insert(0, HERE)
    from extract_strings import extract
    root = os.path.join(tmp, "cat_root")
    files = {
        "interface/tooltips/sword.tooltip": {"speed": {"type": "label", "value": "Attack Speed:"}},
        "abilities/spin.weaponability": {"animationParts": {}, "ability": {"name": "Spin Slash", "type": "spinslash"}},
        "items/categories.config": {"labels": {"broadsword": "Broadsword"}},
    }
    for rel, data in files.items():
        os.makedirs(os.path.dirname(os.path.join(root, rel)), exist_ok=True)
        json.dump(data, open(os.path.join(root, rel), "w", encoding="utf-8"))
    mod = os.path.join(tmp, "cat_mod")
    os.makedirs(os.path.join(mod, "items"))
    json.dump([[{"op": "add", "path": "/labels/beecomb", "value": "Bee Comb"}, {"op": "remove", "path": "/labels/x"}]],
              open(os.path.join(mod, "items/categories.config.patch"), "w", encoding="utf-8"))
    got = extract(root)[0]
    assert got == {"/interface/tooltips/sword.tooltip|/speed/value": "Attack Speed:",
                   "/abilities/spin.weaponability|/ability/name": "Spin Slash",
                   "/items/categories.config|/labels/broadsword": "Broadsword"}, got
    got = extract(mod)[0]
    assert got == {"/items/categories.config|/labels/beecomb": "Bee Comb"}, got


def check_generated_quests(tmp):
    # generatedText variants (arc position / species / plain lists), fluff word pools (not the
    # tag names), note templates, quest locations and text pools, also what a mod appends by
    # patch (pool appends addressed from the base game list); both build modes carry them
    sys.path.insert(0, HERE)
    from extract_strings import extract
    import build_patches
    root, mod = os.path.join(tmp, "gen_root"), os.path.join(tmp, "gen_mod")
    files = {
        "quests/generated/templates/fetch.questtemplate": {"id": "fetch", "parameters": {"item": {"type": "item"}},
            "scriptConfig": {"portraits": {"default": "questGiver"}, "treasureNote": ["Loot at <treasureLocation>"],
                "generatedText": {
                    "title": ["Fetch for <questGiver>"],
                    "text": {"first": {"floran": ["Floran needsss <item>."], "default": ["Get <item>, <friend>."]},
                             "default": {"default": ["Next, <item>."]}},
                    "fluff": [["friend", ["pal", "buddy"]], ["mood", ["<questGiver.pronoun.subject> is sad"]]]}}},
        "quests/generated/locations.config": {"garden": {"grave1": {"name": "lone grave", "tags": ["generic"], "range": 600}}},
        "quests/generated/pools/npcthreats.config": [[0, [[["generic"], {"name": "bandits", "typeName": "bandit"}]]]],
        "quests/generated/pools/furniture.config": [[0, [[["x"], {"name": "woodenchair"}]]]],
        "quests/generated/pools/hatadjectives.config": [[0, [["stylish", "caphead"]]]],
    }
    for rel, data in files.items():
        os.makedirs(os.path.dirname(os.path.join(root, rel)), exist_ok=True)
        json.dump(data, open(os.path.join(root, rel), "w", encoding="utf-8"))
    t = "/quests/generated/templates/fetch.questtemplate|/scriptConfig/"
    got = extract(root)[0]
    assert got == {
        t + "generatedText/title/0": "Fetch for <questGiver>",
        t + "generatedText/text/first/floran/0": "Floran needsss <item>.",
        t + "generatedText/text/first/default/0": "Get <item>, <friend>.",
        t + "generatedText/text/default/default/0": "Next, <item>.",
        t + "generatedText/fluff/0/1/0": "pal", t + "generatedText/fluff/0/1/1": "buddy",
        t + "generatedText/fluff/1/1/0": "<questGiver.pronoun.subject> is sad",
        t + "treasureNote/0": "Loot at <treasureLocation>",
        "/quests/generated/locations.config|/garden/grave1/name": "lone grave",
        "/quests/generated/pools/npcthreats.config|/0/1/0/1/name": "bandits",
        "/quests/generated/pools/hatadjectives.config|/0/1/0/0": "stylish",
    }, got
    os.makedirs(os.path.join(mod, "quests/generated/pools"))
    json.dump([{"op": "add", "path": "/fuencounters", "value": {"camp": {"name": "prisoner camp", "range": 600}}}],
              open(os.path.join(mod, "quests/generated/locations.config.patch"), "w", encoding="utf-8"))
    json.dump([{"op": "add", "path": "/0/1/-", "value": [["generic"], {"name": "hobos"}]},
               {"op": "add", "path": "/0/1/-", "value": [["generic"], {"name": "raiders"}]}],
              open(os.path.join(mod, "quests/generated/pools/npcthreats.config.patch"), "w", encoding="utf-8"))
    pool = "/quests/generated/pools/npcthreats.config|"
    loc = {"/quests/generated/locations.config|/fuencounters/camp/name": "prisoner camp"}
    assert extract(mod)[0] == loc                      # appends need the base game list
    got = extract(mod, base_assets=root)[0]
    assert got == dict(loc, **{pool + "/0/1/1/1/name": "hobos", pool + "/0/1/2/1/name": "raiders"}), got
    table = {"schema_version": 1, "language": "cs", "entries": {
        pool + "/0/1/1/1/name": {"en": "hobos", "cs": "vandráci", "status": "draft"},
        t + "generatedText/fluff/0/1/0": {"en": "pal", "cs": "kámoš", "status": "draft"}}}
    out = os.path.join(tmp, "gen_out")
    build_patches.build(table, out, include_draft=True)
    ops = json.load(open(os.path.join(out, "quests/generated/pools/npcthreats.config.patch"), encoding="utf-8"))
    # a pool name is replaced only while the entry still holds the English text
    assert ops == [[{"op": "test", "path": "/0/1/1/1/name", "value": "hobos"},
                    {"op": "add", "path": "/0/1/1/1/name", "value": "vandráci"}]], ops
    ops = json.load(open(os.path.join(out, "quests/generated/templates/fetch.questtemplate.patch"), encoding="utf-8"))
    assert ops == [[{"op": "test", "path": "/scriptConfig/generatedText/fluff/0/1/0"},
                    {"op": "replace", "path": "/scriptConfig/generatedText/fluff/0/1/0", "value": "kámoš"}]], ops
    build_patches.build_table(table, out, include_draft=True)
    data = json.load(open(os.path.join(out, "sb2_fu_cs_strings/translations.json"), encoding="utf-8"))["assets"]
    assert ["/0/1/1/1/name", "hobos", "vandráci"] in data["/quests/generated/pools/npcthreats.config"], data
    # the real vanilla table has no English generated quest text left
    real = json.load(open(os.path.join(HERE, "../../translations/vanilla_cs.json"), encoding="utf-8"))["entries"]
    left = [k for k, e in real.items() if "/generatedText/" in k and not e.get("cs")]
    assert not left, left[:5]
    print("  generated quest text, locations and pools are extracted and built")


def check_quest_word_tables(tmp):
    # pronoun table, objective lines and single-word directions of /quests/quests.config,
    # also what a mod adds there by patch; then the table build carries them
    sys.path.insert(0, HERE)
    from extract_strings import extract
    import build_patches
    root, mod = os.path.join(tmp, "quest_root"), os.path.join(tmp, "quest_mod")
    for base in (root, mod):
        os.makedirs(os.path.join(base, "quests"))
    json.dump({"pronouns": {"male": {"subject": "he", "copulative": "he is"}},
               "pronounGenders": {"floran": {"male": "neutral"}},
               "objectiveDescriptions": {"return": "Return to <questGiver>"},
               "directions": [{"angleRange": [1, 2], "descriptions": [" above", " above us"]}],
               "spawnEntities": {"monsterEvolution": {"poptop": "adultpoptop"}}},
              open(os.path.join(root, "quests/quests.config"), "w", encoding="utf-8"))
    json.dump([{"op": "add", "path": "/objectiveDescriptions/kill", "value": "Kill <current>"},
               {"op": "add", "path": "/pronounGenders/cat", "value": {"male": "neutral"}}],
              open(os.path.join(mod, "quests/quests.config.patch"), "w", encoding="utf-8"))
    q = "/quests/quests.config|"
    got = extract(root)[0]
    assert got == {q + "/pronouns/male/subject": "he", q + "/pronouns/male/copulative": "he is",
                   q + "/objectiveDescriptions/return": "Return to <questGiver>",
                   q + "/directions/0/descriptions/0": " above",
                   q + "/directions/0/descriptions/1": " above us"}, got
    assert extract(mod)[0] == {q + "/objectiveDescriptions/kill": "Kill <current>"}
    table = {"schema_version": 1, "language": "cs", "entries": {
        k: {"en": v, "cs": "x" + v, "status": "draft"} for k, v in got.items()}}
    out = os.path.join(tmp, "quest_out")
    build_patches.build_table(table, out, include_draft=True)
    data = json.load(open(os.path.join(out, "sb2_fu_cs_strings/translations.json"), encoding="utf-8"))
    assert ["/pronouns/male/subject", "he", "xhe"] in data["assets"]["/quests/quests.config"], data
    # the real tables cover every pronoun form for all three genders
    real = json.load(open(os.path.join(HERE, "../../translations/vanilla_cs.json"), encoding="utf-8"))["entries"]
    forms = [k.split("/")[-1] for k in real if k.startswith(q + "/pronouns/male/")]
    assert len(forms) == 12, forms
    for gender in ("male", "female", "neutral"):
        for form in forms:
            assert real["%s/pronouns/%s/%s" % (q, gender, form)]["cs"], (gender, form)
    print("  quest word tables are extracted and built")


def check_lenient_parser(tmp):
    # Real FU cases: // after a value, tab inside a string, // and ", }" inside strings,
    # /* */ comments, trailing commas.
    sys.path.insert(0, HERE)
    from extract_strings import load_json_lenient
    path = os.path.join(tmp, "lenient.item")
    with open(path, "w", encoding="utf-8") as fh:
        fh.write('{\n  "a" : 1,   // trailing comment\n  "b" : "x\ty",\n'
                 '  "url" : "http://example.org/x, }",\n  /* block */ "c" : [1, 2,],\n}\n')
    data = load_json_lenient(path)
    assert data == {"a": 1, "b": "x\ty", "url": "http://example.org/x, }", "c": [1, 2]}, data


def check_placeholders_skipped():
    from extract_strings import collect_strings
    out = []
    collect_strings({"priceLabel": {"value": "0"}, "pct": {"value": "%"}, "name": {"value": "Price"}}, "", out, False)
    assert [p for p, _ in out] == ["/name/value"], out
    print("  placeholders without letters are skipped")


def check_walk_rules():
    from extract_strings import walk
    data = {
        "shortdescription": "Ore",
        "fupeglaciDescription": "Cold as Ithraax Var.",
        "chatOptions": ["Hey you!", "Deals"],
        "scriptConfig": {"dialog": {"converse": {"default": {"default": ["We will never be free."]}},
                                    "portrait": "/npcs/portrait.png", "mood": "angry"},
                         "turnInDescription": "Explore the ruins."},
        "gui": {"title": {"type": "label", "value": "Drag & Drop"},
                "button": {"type": "button", "value": "should stay"},
                "count": {"type": "label", "value": "19/99"},
                "filter": {"type": "textbox", "hint": "Search"},
                "amount": {"type": "textbox", "hint": "0"},
                "other": {"type": "image", "hint": "not a textbox"}},
        "description": "...",
        "buttons": [{"name": "Frackin' Ship"}],
        "dialog": "/dialog/merchant.config",
    }
    out = []
    walk(data, "", out)
    got = dict(out)
    expected = {
        "/shortdescription": "Ore",
        "/fupeglaciDescription": "Cold as Ithraax Var.",
        "/chatOptions/0": "Hey you!", "/chatOptions/1": "Deals",
        "/scriptConfig/dialog/converse/default/default/0": "We will never be free.",
        "/scriptConfig/turnInDescription": "Explore the ruins.",
        "/gui/title/value": "Drag & Drop",
        "/gui/filter/hint": "Search",
    }
    assert got == expected, got


def check_two_tables(tmp):
    """FU + vanilla table into one mod: earlier table wins on the same key; skip-files-in."""
    def entry(en, cs):
        return {"en": en, "cs": cs, "status": "done"}
    fu = {"schema_version": 1, "language": "cs", "entries": {
        "/items/a.item|/shortdescription": entry("A", "FU A")}}
    van = {"schema_version": 1, "language": "cs", "entries": {
        "/items/a.item|/shortdescription": entry("A", "vanilla A"),
        "/items/b.item|/shortdescription": entry("B", "vanilla B")}}
    paths = []
    for name, t in (("fu.json", fu), ("van.json", van)):
        paths.append(os.path.join(tmp, name))
        json.dump(t, open(paths[-1], "w", encoding="utf-8"), ensure_ascii=False)
    mod_dir = os.path.join(tmp, "mod_two")
    out = run(os.path.join(HERE, "build_patches.py"), *paths, mod_dir)
    assert "patch files: 2" in out, out
    a = json.load(open(os.path.join(mod_dir, "items/a.item.patch"), encoding="utf-8"))
    assert a[0]["value"] == "FU A", a
    # skip-files-in: vanilla asset that FU also ships is left out of the vanilla table
    van_root, fu_root = os.path.join(tmp, "van_root"), os.path.join(tmp, "fu_root")
    for root in (van_root, fu_root):
        os.makedirs(os.path.join(root, "items"))
    for root, name in ((van_root, "a.item"), (van_root, "b.item"), (fu_root, "a.item")):
        json.dump({"shortdescription": name}, open(os.path.join(root, "items", name), "w"))
    table = os.path.join(tmp, "van_table.json")
    out = run(os.path.join(HERE, "extract_strings.py"), van_root, table, "--skip-files-in", fu_root)
    keys = set(json.load(open(table, encoding="utf-8"))["entries"])
    assert keys == {"/items/b.item|/shortdescription"}, keys
    # skip-ext: our mod's table takes item and object names, not pane .config files
    os.makedirs(os.path.join(van_root, "interface"))
    json.dump({"title": "Pane"}, open(os.path.join(van_root, "interface", "p.config"), "w"))
    table = os.path.join(tmp, "own_table.json")
    run(os.path.join(HERE, "extract_strings.py"), van_root, table, "--skip-ext", ".config")
    keys = set(json.load(open(table, encoding="utf-8"))["entries"])
    assert keys == {"/items/a.item|/shortdescription", "/items/b.item|/shortdescription"}, keys


def check_table_mode(tmp):
    """--mode table: compact data, no patches, FONT_SAFE applied, split by letter, marker cleanup."""
    def entry(en, cs, status="draft"):
        return {"en": en, "cs": cs, "status": status}
    table = {"schema_version": 1, "language": "cs", "entries": {
        "/items/a.item|/shortdescription": entry("^orange;Ore^reset;", "^orange;Ruda „x“ – a…^reset;"),
        "/items/a.item|/a~1b/0": entry("Slash", "Lomítko"),
        "/zeta/b.object|/description": entry("B", "Be"),
        "/zeta/c.object|/description": entry("C", "Ce", "todo"),
        "/zeta/d.object|/description": entry("^red;D", "D"),   # tag mismatch: skipped
    }}
    tpath = os.path.join(tmp, "table_mode.json")
    json.dump(table, open(tpath, "w", encoding="utf-8"), ensure_ascii=False)
    out_dir = os.path.join(tmp, "mod_table")
    os.makedirs(os.path.join(out_dir, "items"))
    old = os.path.join(out_dir, "items", "a.item.patch")      # a previous patch build
    open(old, "w").write("[]")
    open(os.path.join(out_dir, ".generated_by_sb2_fu_i18n"), "w").write("items/a.item.patch")
    # draft is not emitted without --include-draft
    out = run(os.path.join(HERE, "build_patches.py"), tpath, out_dir, "--mode", "table")
    assert "entries: 0" in out, out
    out = run(os.path.join(HERE, "build_patches.py"), tpath, out_dir, "--include-draft", "--mode", "table")
    assert "table files: 1  assets: 2  entries: 3" in out, out
    assert not os.path.exists(old), "old patch must be removed in table mode"
    assert not any(f.endswith(".patch") for _, _, fs in os.walk(out_dir) for f in fs)
    data = json.load(open(os.path.join(out_dir, "sb2_fu_cs_strings", "translations.json"), encoding="utf-8"))
    assert data["schema_version"] == 1 and data["language"] == "cs"
    rows = data["assets"]["/items/a.item"]
    assert ["/shortdescription", "^orange;Ore^reset;", '^orange;Ruda "x" - a...^reset;'] in rows, rows
    assert ["/a~1b/0", "Slash", "Lomítko"] in rows
    # back to patch mode removes the table; patch mode is unchanged
    out = run(os.path.join(HERE, "build_patches.py"), tpath, out_dir, "--include-draft")
    assert "patch files: 2" in out, out
    assert not os.path.exists(os.path.join(out_dir, "sb2_fu_cs_strings", "translations.json"))
    # split by first letter when over the size limit
    from build_patches import build_table, load_tables
    split_dir = os.path.join(tmp, "mod_split")
    _, written = build_table(load_tables([tpath]), split_dir, True, max_bytes=200)
    assert sorted(written) == ["sb2_fu_cs_strings/translations_i.json", "sb2_fu_cs_strings/translations_z.json"], written


def check_onload_lua(tmp):
    """Run the postLoad script under Lua 5.1 (lupa) against a mock of `assets` and `sb`."""
    try:
        from lupa.lua51 import LuaRuntime
    except ImportError:
        print("  lupa lua51 missing: onLoad Lua test skipped")
        return
    rt = LuaRuntime(unpack_returned_tuples=True)
    script = os.path.join(HERE, "..", "..", "mod_fu_cs", "scripts", "assets", "sb2_fu_cs_onload.lua")
    rt.execute("SB2_FU_CS_TEST = true")
    run_fn = rt.eval("function(src) return loadstring(src, 'onload')() end")(open(script, encoding="utf-8").read())
    rt.globals().SB2_RUN = run_fn
    assert run_fn is not None, "test hook did not return run()"
    harness = rt.execute(r"""
      local run = SB2_RUN
      local H = {logs = {}, store = {}, added = {}, erased = {}}
      local function t(x) return x end
      H.store["/items/a.item"] = {shortdescription = "^orange;Ore^reset;", ["a/b"] = {"Slash", "Keep"},
        nested = {name = "Old"}, tilde = {["x~y"] = "Tilde"}}
      H.store["/items/changed.item"] = {shortdescription = "Edited by another mod"}
      H.store["/items/glyph.item"] = {description = "Cost \238\128\128 fuel"}
      H.store["/bad.item"] = "boom"
      H.data = {schema_version = 1, language = "cs", assets = {
        ["/items/a.item"] = {
          {"/shortdescription", "^orange;Ore^reset;", "^orange;Ruda^reset;"},
          {"/a~1b/0", "Slash", "Lom\195\173tko"},
          {"/a~1b/1", "Nope", "never"},
          {"/nested/name", "Old", "Nov\195\169"},
          {"/tilde/x~0y", "Tilde", "Vlnka"},
          {"/gone/value", "x", "y"},
          {"/nested/missing", "x", "y"},
          "malformed"},
        ["/items/changed.item"] = {{"/shortdescription", "Original", "P\197\153eklad"}},
        ["/items/glyph.item"] = {{"/description", "Cost \238\128\128 fuel", "Cena \238\128\128 palivo"}},
        ["/items/absent.item"] = {{"/description", "x", "y"}},
        ["/bad.item"] = {{"/description", "x", "y"}}}}
      local assets = {
        scan = function(prefix, suffix) return {"/sb2_fu_cs_strings/translations.json"} end,
        json = function(path)
          if path == "/sb2_fu_cs_strings/translations.json" then return H.data end
          if path == "/bad.item" then error("cannot parse") end
          return H.store[path]
        end,
        exists = function(path) return path == "/sb2_fu_cs_strings/translations.json" or H.store[path] ~= nil end,
        erase = function(path) H.erased[#H.erased + 1] = path return true end,
        add = function(path, doc) H.added[path] = doc end,
      }
      local sb = {
        logInfo = function(fmt, ...) H.logs[#H.logs + 1] = string.format(fmt, ...) end,
        logError = function(fmt, ...) H.logs[#H.logs + 1] = "ERR " .. string.format(fmt, ...) end,
      }
      H.stats = run(assets, sb)
      return H
    """)
    H = harness
    a = H.added["/items/a.item"]
    assert a.shortdescription == "^orange;Ruda^reset;"          # colour tags survive
    assert a["a/b"][1] == "Lomítko" and a["a/b"][2] == "Keep"   # ~1 escape, array index 0 -> 1
    assert a.nested.name == "Nové" and a.tilde["x~y"] == "Vlnka"   # ~0 escape
    glyph = H.added["/items/glyph.item"].description
    assert "\ue000" in glyph and "Cena" in glyph, repr(glyph)   # PUA glyph kept
    assert "/items/changed.item" not in H.added                 # English changed: left alone
    assert "/items/absent.item" not in H.added and "/bad.item" not in H.added
    st = H.stats
    assert (st.assets, st.applied, st.changed, st.noAsset, st.failed) == (2, 5, 2, 1, 1), dict(st)
    assert st.missing == 3 and len(H.logs) == 1 and H.logs[1].startswith("[SB2_FU_CS] onLoad: 2 assets, 5 strings"), list(H.logs.values())
    assert sorted(H.erased.values()) == ["/items/a.item", "/items/glyph.item"]   # erase before add: no double patches
    # a broken data file must not crash the load
    out = rt.execute(r"""
      local run = SB2_RUN
      local logs = {}
      local assets = {scan = function() return {"/sb2_fu_cs_strings/translations.json"} end,
        json = function() error("parse error") end, exists = function() return true end}
      local sb = {logInfo = function(f, ...) logs[#logs + 1] = string.format(f, ...) end,
                  logError = function(f, ...) logs[#logs + 1] = "ERR " .. string.format(f, ...) end}
      local st = run(assets, sb)
      return st.failed, logs[1]
    """)
    assert out[0] == 1 and out[1].startswith("ERR"), out
    print("  onLoad Lua: pointer setter, guards, escapes, tags, glyphs OK")
    check_onload_language(rt)


def check_onload_language(rt):
    """sb2Language: cs (default) applies, en applies nothing and empties the UI string tables,
    unknown warns and acts like en; the options menu button only on an engine with scriptPaneButtons."""
    make = rt.execute(r"""
      local run = SB2_RUN
      -- language: value returned by getConfiguration ("NOCALL" = engine without getConfiguration)
      -- menu: "fork" (scriptPaneButtons present), "upstream" (absent) or nil (no options menu)
      return function(language, menu, noTables)
        local H = {logs = {}, warns = {}, added = {}, erased = {}, store = {}, configKeys = {}}
        H.store["/items/a.item"] = {shortdescription = "Ore"}
        H.store["/sb2_fu_cs_strings/ui.config"] = {sail_confirm = "POTVRDIT"}
        H.store["/zb/researchTree/sb2_fu_cs_strings.config"] = {consume = "Spotrebuje"}
        if menu then
          H.store["/interface/optionsmenu/optionsmenu.config"] = {paneLayout = {volumeLabel = {value = "VOLUME"}},
            scriptPaneButtons = (menu == "fork") and {} or nil}
        end
        local data = {schema_version = 1, language = "cs", assets = {
          ["/items/a.item"] = {{"/shortdescription", "Ore", "Ruda"}},
          ["/interface/optionsmenu/optionsmenu.config"] = {{"/paneLayout/volumeLabel/value", "VOLUME", "HLASITOST"}}}}
        local erasedNow = {}
        local assets = {
          scan = function() if noTables then return {} end return {"/sb2_fu_cs_strings/translations.json"} end,
          json = function(path)
            if erasedNow[path] then error("asset erased: " .. path) end
            if path == "/sb2_fu_cs_strings/translations.json" then return data end
            return H.store[path]
          end,
          exists = function(path)
            if erasedNow[path] then return false end
            return path == "/sb2_fu_cs_strings/translations.json" or H.store[path] ~= nil
          end,
          erase = function(path) erasedNow[path] = true H.erased[#H.erased + 1] = path return true end,
          add = function(path, doc) H.added[path] = doc end,
        }
        if language ~= "NOCALL" then
          assets.getConfiguration = function(key) H.configKeys[#H.configKeys + 1] = key return language end
        end
        local sb = {
          logInfo = function(fmt, ...) H.logs[#H.logs + 1] = string.format(fmt, ...) end,
          logWarn = function(fmt, ...) H.warns[#H.warns + 1] = string.format(fmt, ...) end,
          logError = function(fmt, ...) H.logs[#H.logs + 1] = "ERR " .. string.format(fmt, ...) end,
          printJson = function(v) return '"' .. tostring(v) .. '"' end,
        }
        H.stats = run(assets, sb)
        return H
      end
    """)
    menu_path = "/interface/optionsmenu/optionsmenu.config"
    ui_paths = ["/sb2_fu_cs_strings/ui.config", "/zb/researchTree/sb2_fu_cs_strings.config"]

    # unset key (nil) = cs; fork menu: translation and button land in ONE added doc, erased once
    H = make(None, "fork")
    assert H.configKeys[1] == "sb2Language" and H.stats.language == "cs"
    assert H.added["/items/a.item"].shortdescription == "Ruda"
    m = H.added[menu_path]
    assert m.paneLayout.volumeLabel.value == "HLASITOST", "translation of the menu lost"
    assert m.scriptPaneButtons.sb2FuCsLanguage == "/interface/sb2_fu_cs_language/sb2_fu_cs_language.config"
    btn = m.paneLayout.sb2FuCsLanguage
    assert btn.type == "button" and btn.caption == "Jazyk" and btn.position[1] == 140, dict(btn)
    assert list(H.erased.values()).count(menu_path) == 1 and H.stats.button
    assert all(p not in H.added for p in ui_paths), "cs must keep the Czech UI strings"
    assert len(H.warns) == 0 and len(H.logs) == 1 and "language cs (sb2Language)" in H.logs[1], list(H.logs.values())
    assert "options button yes" in H.logs[1]

    # explicit cs and an engine without getConfiguration behave the same
    for lang in ("cs", "NOCALL"):
        H = make(lang, None)
        assert H.stats.language == "cs" and H.added["/items/a.item"].shortdescription == "Ruda" and not H.stats.button

    # en: nothing translated, both UI string tables replaced by "{}", button captioned in English
    H = make("en", "fork")
    assert H.stats.language == "en" and H.stats.applied == 0 and "/items/a.item" not in H.added
    assert all(H.added[p] == "{}" for p in ui_paths) and H.stats.uiEmptied == 2
    m = H.added[menu_path]
    assert m.paneLayout.volumeLabel.value == "VOLUME" and m.paneLayout.sb2FuCsLanguage.caption == "Language"
    assert len(H.warns) == 0 and "options button yes" in H.logs[1]

    # upstream engine (no scriptPaneButtons): no button, menu untouched
    H = make("en", "upstream")
    assert menu_path not in H.added and not H.stats.button and "options button no" in H.logs[1]

    # unknown value: one warning naming the key and value, Czech not applied, UI strings emptied
    H = make("de", "fork")
    assert H.stats.language == "unknown" and H.stats.applied == 0 and "/items/a.item" not in H.added
    assert len(H.warns) == 1 and "sb2Language" in H.warns[1] and '"de"' in H.warns[1], list(H.warns.values())
    assert all(H.added[p] == "{}" for p in ui_paths)
    H = make(42, None)
    assert H.stats.language == "unknown" and len(H.warns) == 1

    # patch build: the setting is ignored, nothing is touched, getConfiguration is not even read
    H = make("en", "fork", True)
    assert len(H.added) == 0 and len(H.erased) == 0 and len(H.configKeys) == 0
    assert "patch build" in H.logs[1]
    print("  onLoad Lua: sb2Language cs/en/unknown/unset, UI strings, options button OK")
    check_language_pane(rt)


def check_language_pane(rt):
    """The options-menu pane stores sb2Language and tells the player to restart."""
    root_dir = os.path.join(HERE, "..", "..", "mod_fu_cs", "interface", "sb2_fu_cs_language")
    cfg = json.load(open(os.path.join(root_dir, "sb2_fu_cs_language.config"), encoding="utf-8"))
    assert cfg["scriptWidgetCallbacks"] == ["selectLanguage"] and cfg["configKey"] == "sb2Language"
    gui = cfg["gui"]
    assert gui["csButton"]["data"] == "cs" and gui["enButton"]["data"] == "en" and "close" in gui
    assert "restart" in cfg["texts"]["note"] and "restart" in cfg["texts"]["saved"].lower()
    rt.globals().SB2_PANE_CFG = rt.table_from(
        {"texts": rt.table_from({**{k: v for k, v in cfg["texts"].items() if k != "names"},
                                 "names": rt.table_from(cfg["texts"]["names"])}),
         "configKey": cfg["configKey"], "defaultLanguage": cfg["defaultLanguage"]})
    src = open(os.path.join(root_dir, "sb2_fu_cs_language.lua"), encoding="utf-8").read()
    H = rt.execute(r"""
      local src = ...
      local H = {text = {}, conf = {}}
      root = {getConfiguration = function(k) return H.conf[k] end,
              setConfiguration = function(k, v) H.conf[k] = v end}
      widget = {setText = function(n, t) H.text[n] = t end}
      config = {getParameter = function(n, d) local v = SB2_PANE_CFG[n] if v == nil then return d end return v end}
      sb = {printJson = function(v) return tostring(v) end}
      assert(loadstring(src, "pane"))()
      init()
      H.initial = H.text.currentLabel
      H.note = H.text.noteLabel
      selectLanguage("enButton", "en")
      H.afterEn = H.text.currentLabel
      H.saved = H.text.noteLabel
      return H
    """, src)
    assert "Čeština" in H.initial and "default" in H.initial, H.initial   # unset = cs (default)
    assert "restart" in H.note
    assert H.conf["sb2Language"] == "en" and "English" in H.afterEn and "Restart" in H.saved
    print("  language pane: stores sb2Language, restart note OK")


def main():
    tmp = tempfile.mkdtemp(prefix="fu_i18n_")
    check_lenient_parser(tmp)
    check_tooltips_abilities_categories(tmp)
    check_placeholders_skipped()
    check_quest_word_tables(tmp)
    check_generated_quests(tmp)
    check_walk_rules()
    check_two_tables(tmp)
    check_table_mode(tmp)
    check_onload_lua(tmp)
    table = os.path.join(tmp, "table.json")
    out = run(os.path.join(HERE, "extract_strings.py"), os.path.join(HERE, "fixture"), table, "--source", "fixture@1")
    assert "strings: 5" in out, out
    data = json.load(open(table, encoding="utf-8"))
    key = "/items/generic/testore.item|/shortdescription"
    assert data["entries"][key]["en"] == "Test Ore" and data["entries"][key]["status"] == "todo"
    # translate one, leave others todo, rerun extract: translation must survive
    data["entries"][key].update({"cs": "Testovací ruda", "status": "done"})
    json.dump(data, open(table, "w", encoding="utf-8"), ensure_ascii=False)
    out = run(os.path.join(HERE, "extract_strings.py"), os.path.join(HERE, "fixture"), table, "--source", "fixture@2")
    assert "kept: 5" in out, out
    data = json.load(open(table, encoding="utf-8"))
    assert data["entries"][key]["cs"] == "Testovací ruda" and data["entries"][key]["status"] == "done"
    # build patches: only the done entry is emitted
    mod_dir = os.path.join(tmp, "mod_fu_cs")
    out = run(os.path.join(HERE, "build_patches.py"), table, mod_dir)
    assert "patch files: 1  operations: 1" in out, out
    patch = json.load(open(os.path.join(mod_dir, "items/generic/testore.item.patch"), encoding="utf-8"))
    assert patch == [{"op": "add", "path": "/shortdescription", "value": "Testovací ruda"}], patch
    from build_patches import patch_op
    assert patch_op("/chatOptions/2") == "replace" and patch_op("/scriptConfig/x/0/name") == "add"
    # stale detection: change english source
    fixture_copy = os.path.join(tmp, "fixture")
    shutil.copytree(os.path.join(HERE, "fixture"), fixture_copy)
    item = os.path.join(fixture_copy, "items/generic/testore.item")
    src = json.load(open(item, encoding="utf-8")); src["shortdescription"] = "Test Ore v2"
    json.dump(src, open(item, "w", encoding="utf-8"))
    out = run(os.path.join(HERE, "extract_strings.py"), fixture_copy, table, "--source", "fixture@3")
    assert "stale: 1" in out, out
    data = json.load(open(table, encoding="utf-8"))
    assert data["entries"][key]["status"] == "stale" and data["entries"][key]["en_previous"] == "Test Ore"
    # rebuild: stale entry no longer emitted, old patch removed
    out = run(os.path.join(HERE, "build_patches.py"), table, mod_dir)
    assert "patch files: 0" in out, out
    assert not os.path.exists(os.path.join(mod_dir, "items/generic/testore.item.patch"))
    # import mapping as draft: not emitted by default, emitted with --include-draft;
    # tag mismatch is refused by the importer
    data = json.load(open(table, encoding="utf-8"))
    key2 = "/objects/testbench.object|/shortdescription"
    en2 = data["entries"][key2]["en"]
    data["entries"]["/x/tagged.item|/shortdescription"] = {"en": "^orange;Hot^reset; Ore", "cs": "", "status": "todo"}
    json.dump(data, open(table, "w", encoding="utf-8"), ensure_ascii=False)
    mapping = os.path.join(tmp, "map.json")
    json.dump({en2: "Testovací stůl", "^orange;Hot^reset; Ore": "Horká ruda", "Nope": "x"}, open(mapping, "w", encoding="utf-8"), ensure_ascii=False)
    out = run(os.path.join(HERE, "import_translations.py"), table, mapping, "--field", "shortdescription", "--status", "draft")
    assert "applied: 1" in out and "tag mismatch: 1" in out and "unused keys: 1" in out, out
    data = json.load(open(table, encoding="utf-8"))
    assert data["entries"][key2]["cs"] == "Testovací stůl" and data["entries"][key2]["status"] == "draft"
    out = run(os.path.join(HERE, "build_patches.py"), table, mod_dir)
    assert "patch files: 0" in out, out
    out = run(os.path.join(HERE, "build_patches.py"), table, mod_dir, "--include-draft")
    assert "patch files: 1  operations: 1" in out and "draft included" in out, out
    # build refuses a draft whose tags were broken by hand
    data["entries"]["/x/tagged.item|/shortdescription"].update({"cs": "^orange;Horká ruda", "status": "draft"})
    json.dump(data, open(table, "w", encoding="utf-8"), ensure_ascii=False)
    res = subprocess.run([PY, os.path.join(HERE, "build_patches.py"), table, mod_dir, "--include-draft"], capture_output=True, text=True, check=True)
    assert "patch files: 1  operations: 1" in res.stdout and "tag mismatch" in res.stderr, (res.stdout, res.stderr)
    shutil.rmtree(tmp)
    print("fu_i18n smoke test: OK")


if __name__ == "__main__":
    main()
