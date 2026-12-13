-- mod/tests/sb2_boss_overview_test.lua – cisty sb2_boss_overview_view (Prehled bossu v zalozke Denik):
-- zber stran, agregacia, zoradenie, texty, skratenie dennika, registry icon pole.
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local registry = require("sb2_boss_registry")
local ov = require("sb2_boss_overview_view")
local i18n = require("sb2_i18n")

i18n.reset()
i18n.load("en")
local T = i18n.t

local function boss(n, d, id, ctx, players)
  local sub = { "sys:1_2_3" }
  for _, p in ipairs(players or {}) do sub[#sub + 1] = "pl:" .. p end
  return { n = n, d = d, t = "boss.defeated", s = 2, p = { boss = id, context = ctx, level = 3, players = #(players or {}), system = "1:2:3" }, sub = sub }
end

-- registry: ids v poradi configu, jeden boss = jeden id (ancientguardian ma viac typov)
local idx = registry.load()
t.check(#idx.ids < idx.count and #idx.ids == 25, "registry: ids are distinct bosses (" .. #idx.ids .. " of " .. idx.count .. " types)")
t.check(idx.by_id.ancientguardian ~= nil and idx.by_id.bigape.type == "apeboss", "registry: by_id")

-- volitelne icon pole: validovane, aditivne
local base = { schema_version = 1, categories = { other = "other" }, encounter_unique_id_prefixes = {},
  bosses = { { type = "a", kind = "monster", id = "a", name_key = "boss.name.a", category = "other", icon = "/x/a.png" } } }
t.check(registry.build(base).by_id.a.icon == "/x/a.png", "registry: optional icon is kept")
base.bosses[1].icon = "a.png"
t.expectError(function() registry.build(base) end, "bosses[1] (a).icon", "registry: bad icon path is an error with the field name")

-- agregacia
local state = ov.newState()
local page1 = { records = {
  boss(40, 30, "dreadwing", "summon", { "Jan", "Eva" }),
  boss(30, 20, "bigape", "mission", { "Jan" }),
  { n = 25, d = 18, t = "boss.other", s = 1, p = {} },
  boss(20, 10, "bigape", "mission", { "Eva" }),
  boss(10, 5, "gone_boss", "other", {}),
}, compacted = false }
t.check(ov.addPage(state, page1) == false and state.done and not state.capped, "addPage: short page ends the collection")
local view = ov.build(idx, state)
t.check(view.kills == 4 and view.defeated == 2 and view.registry_total == #idx.ids, "build: kills / distinct defeated / registry size")
local ape
for _, r in ipairs(view.rows) do if r.id == "bigape" then ape = r end end
t.check(ape.count == 2 and ape.first.day == 10 and ape.last.day == 20 and ape.first.players[1] == "Eva" and ape.last.players[1] == "Jan",
  "build: count, first and last kill (day + players)")
t.check(view.top.name == "Eva" and view.top.kills == 2, "build: top killer counts players per kill record, ties by name")
t.check(not view.truncated, "build: not truncated")
local unknown
for _, r in ipairs(view.rows) do if r.id == "gone_boss" then unknown = r end end
t.check(unknown ~= nil and unknown.defeated and not unknown.registry and view.defeated == 2, "build: boss not in the registry is shown but not counted in x of y")

-- zoradenie
local function ids(rows) local o = {} for i, r in ipairs(rows) do o[i] = r.id end return o end
local by_count = ov.sorted(view.rows, "count", T)
t.check(by_count[1].id == "bigape" and by_count[2].defeated, "sort count: most kills first, defeated before undefeated")
local last_undefeated
for i = 1, #by_count do if not by_count[i].defeated then last_undefeated = i break end end
t.check(last_undefeated == 4 and by_count[#by_count].defeated == false, "sort: undefeated bosses stay at the end")
local by_last = ov.sorted(view.rows, "last", T)
t.check(by_last[1].id == "dreadwing", "sort last: newest kill first")
local by_name = ov.sorted(view.rows, "name", T)
t.check(by_name[1].id == "bigape" and by_name[2].id == "dreadwing", "sort name: alphabetical among defeated")
t.check(ov.nextSort("count") == "name" and ov.nextSort("name") == "last" and ov.nextSort("last") == "count", "nextSort cycles")
local again = ov.sorted(view.rows, "count", T)
t.check(table.concat(ids(again), ",") == table.concat(ids(by_count), ","), "sort is deterministic")

-- texty
local f = ov.formatRow(ape, T, false)
t.check(f.name == T("boss.name.bigape") and f.name ~= "bigape", "formatRow: localized name")
t.check(f.count == "2x" and f.detail == "first: day 10, Eva  |  last: day 20, Jan", "formatRow: count and first/last")
t.check(f.origin:find("Mission", 1, true) and f.origin:sub(1, 1) == "^", "formatRow: origin label with colour")
t.check(f.icon == idx.by_id.bigape.icon and f.icon ~= nil, "formatRow: registry icon is used")
local noicon = { id = "x", name_key = "boss.name.bigape", src = "mission", count = 1, defeated = true, first = ape.first, last = ape.last }
t.check(ov.formatRow(noicon, T, false).icon == ov.GENERIC_ICON, "formatRow: generic icon fallback when the registry has no icon")
local never
for _, r in ipairs(view.rows) do if not r.defeated then never = r break end end
local fn = ov.formatRow(never, T, false)
t.check(fn.name == "? ? ?" and fn.detail == "not defeated yet", "formatRow: undefeated hides the name")
t.check(fn.name == "? ? ?" and fn.icon == ov.UNKNOWN_ICON and fn.count == "", "formatRow: silhouette icon")
t.check(not fn.name:find(never.id, 1, true), "formatRow: undefeated name never leaks")
local fsingle = ov.formatRow({ id = "dreadwing", name_key = "boss.name.dreadwing", src = "summon", count = 1, defeated = true,
  first = { n = 1, day = 3, players = {} }, last = { n = 1, day = 3, players = {} } }, T, true)
t.check(fsingle.count == ">=1x" and fsingle.detail == "defeated: day 3, " .. T("bossov.noPlayers"), "formatRow: single kill, no players, truncated prefix")
t.check(ov.formatRow({ id = "zzz", name_key = "boss.name.zzz", src = "weird", count = 1, defeated = true, first = { n = 1, day = 1, players = { "A" } },
  last = { n = 1, day = 1, players = { "A" } } }, T, false).name == "zzz", "formatRow: missing name key falls back to id")

-- paticka
local foot = ov.footer(view, T)
t.check(foot:find("Defeated 2 of " .. view.registry_total, 1, true) and foot:find("kills: 4", 1, true) and foot:find("top killer: Eva (2)", 1, true),
  "footer: defeated of total, kills, top killer")
t.check(not foot:find("may be missing", 1, true), "footer: no truncation note when complete")

-- strankovanie a skratenie
local st2 = ov.newState()
local recs = {}
for i = 1, ov.PAGE_SIZE do recs[i] = boss(1000 - i, 50, "bigape", "mission", { "Jan" }) end
t.check(ov.addPage(st2, { records = recs }) == true and st2.oldest == 1000 - ov.PAGE_SIZE and not st2.done, "addPage: full page asks for the next one")
local args = ov.pageArgs(st2.oldest)
t.check(args.prefix == "boss." and args.before == st2.oldest and args.limit == 100 and ov.pageArgs(nil).before == nil, "pageArgs: prefix, before exclusive, limit 100")
t.check(ov.addPage(st2, { records = recs, compacted = true }) == true and #st2.records == ov.PAGE_SIZE, "addPage: duplicates by n are ignored")
t.check(st2.compacted == true and ov.build(idx, st2).truncated, "build: server compaction flag marks counts as truncated")
local trunc_foot = ov.footer(ov.build(idx, st2), T)
t.check(trunc_foot:find("kills: >=" .. ov.PAGE_SIZE, 1, true) and trunc_foot:find("may be missing", 1, true), "footer: truncated shows >= and a note")
local st3 = ov.newState()
local more = true
for page = 1, ov.MAX_PAGES + 2 do
  if not more then break end
  local pr = {}
  for i = 1, ov.PAGE_SIZE do pr[i] = boss(100000 - page * 1000 - i, 1, "bigape", "mission", {}) end
  more = ov.addPage(st3, { records = pr })
end
t.check(st3.capped and st3.done and st3.pages == ov.MAX_PAGES and ov.build(idx, st3).truncated, "addPage: page cap stops the collection and marks truncation")
local st4 = ov.newState()
t.check(ov.addPage(st4, { records = {} }) == false and ov.build(idx, st4).defeated == 0, "empty log: nothing defeated, all rows undefeated")
t.expectError(function() ov.build({}, state) end, "registry index required", "build: bad registry is an error")
t.expectError(function() ov.addPage(state, nil) end, "addPage", "addPage: bad input is an error")

t.finish()
