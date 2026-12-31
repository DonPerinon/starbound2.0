#!/usr/bin/env python3
"""Write prototypes/pane_preview/sb2_terraform_core_scenarios.json from the real core pane view
(mod/scripts/sb2_tf_project_view.lua).

Usage (repo root, needs lupa):  python tools/gen_tf_core_preview.py
Then:  python tools/render_pane_preview.py prototypes/pane_preview/sb2_terraform_core_scenarios.json
"""
import json
import os
import sys

from lupa.lua51 import LuaRuntime

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import run_lua_tests  # noqa: E402  (changes to the repo root, loads configs)

PANE = "mod/objects/sb2_terraform/sb2_terraform_core_pane.config"
OUT = "prototypes/pane_preview/sb2_terraform_core_scenarios.json"

LUA = r'''
package.path = "./mod/scripts/?.lua;" .. package.path
local tf, P, view, i18n = require("sb2_terraform"), require("sb2_tf_project"), require("sb2_tf_project_view"),
  require("sb2_i18n")
local rules, effects = SB2_TEST_CONFIGS[tf.RULES_PATH], SB2_TEST_CONFIGS[tf.EFFECTS_PATH]
local ui = SB2_TEST_CONFIGS["/objects/sb2_terraform/sb2_terraform_core_pane.config"].sb2
local items = { fu_oxygen = "Oxygen", fu_nitrogen = "Nitrogen", liquidnitrogenitem = "Liquid Nitrogen" }
local labels = { ffbiomeheat1 = "Mild Heat (Resist: Fire)", ffbiomeheat2 = "Moderate Heat (Resist: Fire)",
  biomeairless = "Vacuum" }
local names = { item = function(n) return items[n] or n end, effect = function(n) return labels[n] or n end }
return function(lang, case)
  i18n.load(lang)
  local list = { "ffbiomeheat2", "biomeairless" }
  local reading = { terrestrial = true, world_type = "moon_volcanic", biome = "moon_volcanic", effects = list,
    airless = true, size_name = "medium", planet_name = "Sigma Draconis IV a", cave_liquids = {} }
  local model = { state = { v = 1 }, reading = reading, progress = { elapsed = 900, core_s = 900 }, is_owner = true,
    is_admin = case == "running", units = {} }
  if case ~= "new" then
    local state = P.start({ v = 1 }, reading, { effects = list, airless = true }, rules, effects,
      { id = "p", uuid = "u", name = "Rasti" })
    if case == "running" then
      state = P.closeDay(state, { day_seconds = 1800, core_s = 1800, reports = {
        { id = 1, type = "atmo", powered_s = 1500, have = { fu_oxygen = 30, fu_nitrogen = 100 } } } }, rules, effects)
      model.units = { { id = 1, type = "atmo", powered_s = 700, have = { fu_oxygen = 5, fu_nitrogen = 60 } } }
    elseif case == "done" then
      state.project.status, state.project.vector.atm, state.project.vector.temp = "completed", 60, 0.4
      state.project.last_day = { stabilized = 1 }
    end
    model.state = state
  end
  local v = view.render({ model = model, rules = rules, effects = effects, T = i18n.t, names = names,
    width = ui.lineChars })
  local rows = {}
  for i = 1, #v.lines do rows[i] = (ui.colors[v.lines[i].color or ""] or "") .. v.lines[i].text .. "^reset;" end
  local buttons = {}
  for slot, b in pairs(v.buttons) do buttons["btn_" .. slot] = i18n.t(b.key) end
  return v.header, rows, buttons, i18n.t("tf.core.title"), i18n.t("tf.core.subtitle")
end
'''


def main():
    rt = LuaRuntime(unpack_returned_tuples=True)
    run_lua_tests.load_configs(rt)
    render = rt.execute(LUA)
    scenarios = []
    for lang in ("en", "sk", "cs"):
        for case in ("new", "running", "done"):
            header, rows, buttons, title, subtitle = render(lang, case)
            names = sorted(buttons.keys())
            texts = {"planetLabel": header}
            texts.update({k: buttons[k] for k in names})
            scenarios.append({"name": "%s_%s" % (case, lang), "title": title, "subtitle": subtitle,
                              "visible": ["planetLabel", "report"] + names, "texts": texts,
                              "lists": {"report.list": [{"text": rows[i]} for i in range(1, len(rows) + 1)]}})
    spec = {"pane": PANE, "lang": "mod/configs/lang/{lang}.config",
            "common": ["background", "windowtitle", "close"], "scenarios": scenarios}
    with open(OUT, "w", encoding="utf-8", newline="\n") as fh:
        json.dump(spec, fh, ensure_ascii=False, indent=1)
        fh.write("\n")
    print("wrote", OUT, len(scenarios), "scenarios")


if __name__ == "__main__":
    main()
