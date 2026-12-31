#!/usr/bin/env python3
"""Write prototypes/pane_preview/sb2_tf_scanner_scenarios.json from the real survey view module
(mod/scripts/sb2_terraform_view.lua), so the preview shows the lines and wrapping the game would.

Usage (repo root, needs lupa):  python tools/gen_tf_preview.py
Then:  python tools/render_pane_preview.py prototypes/pane_preview/sb2_tf_scanner_scenarios.json
"""
import json
import os
import sys

from lupa.lua51 import LuaRuntime

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import run_lua_tests  # noqa: E402  (changes to the repo root, loads configs)

PANE = "mod/objects/sb2_terraform/sb2_tf_scanner_pane.config"
OUT = "prototypes/pane_preview/sb2_tf_scanner_scenarios.json"

LUA = r'''
package.path = "./mod/scripts/?.lua;" .. package.path
local tf, view, i18n = require("sb2_terraform"), require("sb2_terraform_view"), require("sb2_i18n")
local rules, effects = SB2_TEST_CONFIGS[tf.RULES_PATH], SB2_TEST_CONFIGS[tf.EFFECTS_PATH]
local items = { fu_oxygen = "Oxygen", fu_nitrogen = "Nitrogen", liquidnitrogenitem = "Liquid Nitrogen",
  solidfuel = "Solid Fuel", liquidwater = "Water", ff_fertilizer = "Fertilizer", biospore = "Biospore",
  wheatseed = "Wheat Seed", fu_carbon = "Carbon", terraformereden = "Garden of Eden Terraformer" }
local labels = { ffbiomeheat1 = "Mild Heat (Resist: Fire)", ffbiomeheat2 = "Moderate Heat (Resist: Fire)",
  biomeairless = "Vacuum", insanitynew = "Maddening Atmosphere" }
local types = { moon = "Lunar", moon_volcanic = "Volcanic Moon", eden = "Eden", arboreal = "Primeval Forest",
  atropus = "Atropus" }
local names = { item = function(n) return items[n] or n end, price = function(n) if n ~= "liquidwater" then return 10 end end,
  liquid = function(id) return id == 2 and "Lava" or "Water" end, effect = function(n) return labels[n] or n end,
  planetType = function(n) return types[n] or n end }
return function(lang, list, airless, biome, project, terrestrial)
  i18n.load(lang)
  local reading = { terrestrial = terrestrial, world_type = biome, biome = biome, airless = airless,
    size_name = "medium", threat = 4, gravity = 68, planet_name = "Sigma Draconis IV a", cave_liquids = { 2 }, effects = {} }
  for effect in list:gmatch("%S+") do reading.effects[#reading.effects + 1] = effect end
  local a = tf.assess(reading, rules, effects)
  local v = view.render({ reading = reading, assessment = a, project = project, count = 1, rules = rules,
    effects = effects, T = i18n.t, names = names, width = SB2_TEST_CONFIGS["/objects/sb2_terraform/sb2_tf_scanner_pane.config"].sb2.lineChars })
  local rows = {}
  for i = 1, #v.lines do
    local color = v.lines[i].color
    local codes = SB2_TEST_CONFIGS["/objects/sb2_terraform/sb2_tf_scanner_pane.config"].sb2.colors
    rows[i] = (codes[color or ""] or "") .. v.lines[i].text .. "^reset;"
  end
  local buttons = { modeStabilize = i18n.t("tf.button.stabilize"), modeConvert = i18n.t("tf.button.convert"),
    targetPrev = "<", targetNext = ">", countMinus = i18n.t("tf.button.fewer"), countPlus = i18n.t("tf.button.more"),
    rescan = i18n.t("tf.button.rescan") }
  return v.header, v.info, v.size, rows, buttons, i18n.t("tf.units", "1"), i18n.t("tf.title"), i18n.t("tf.subtitle"),
    a.terraformable, project
end
'''

CASES = (("moon", "ffbiomeheat2 biomeairless", True, "moon_volcanic", 1, True),
         ("convert", "ffbiomeheat2 biomeairless", True, "moon_volcanic", 3, True),
         ("blocked", "insanitynew", False, "atropus", 1, True),
         ("ship", "", False, "unknown", 1, False))


def main():
    rt = LuaRuntime(unpack_returned_tuples=True)
    run_lua_tests.load_configs(rt)
    render = rt.execute(LUA)
    scenarios = []
    for lang in ("en", "sk", "cs"):
        for name, effects, airless, biome, project, terrestrial in CASES:
            header, info, size, rows, buttons, units, title, subtitle, ok, proj = render(
                lang, effects, airless, biome, project, terrestrial)
            visible = ["planetLabel", "infoLabel", "sizeLabel", "report", "rescan"]
            texts = {"planetLabel": header, "infoLabel": info, "sizeLabel": size, "rescan": buttons["rescan"]}
            if ok:
                controls = ["modeStabilize", "modeConvert", "countMinus", "countPlus"]
                if proj > 1:
                    controls += ["targetPrev", "targetNext"]
                visible += controls + ["countLabel"]
                texts.update({k: buttons[k] for k in controls})
                texts["countLabel"] = units
            scenarios.append({"name": "%s_%s" % (name, lang), "visible": visible, "texts": texts,
                              "title": title, "subtitle": subtitle,
                              "lists": {"report.list": [{"text": rows[i]} for i in range(1, len(rows) + 1)]}})
    spec = {"pane": PANE, "lang": "mod/configs/lang/{lang}.config",
            "common": ["background", "windowtitle", "close"], "scenarios": scenarios}
    with open(OUT, "w", encoding="utf-8", newline="\n") as fh:
        json.dump(spec, fh, ensure_ascii=False, indent=1)
        fh.write("\n")
    print("wrote", OUT, len(scenarios), "scenarios")


if __name__ == "__main__":
    main()
