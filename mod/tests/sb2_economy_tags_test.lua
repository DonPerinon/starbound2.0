-- mod/tests/sb2_economy_tags_test.lua – coverage pravidlo 4.3 a drift scan 6.4
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local sb2_config = require("sb2_config")
local tags = require("sb2_economy_tags")

local cfg = sb2_config.load("/configs/sb2_economy.config")
local tc = sb2_config.load("/configs/sb2_economy_tags.config")

t.check(tags.validate(tc) == true, "shipped tags config validates")
t.expectError(function() tags.validate({ schema_version = 1, tracked_fu_tags = { "ghost" }, category_defaults = {} }) end, "no category_defaults", "tracked tag without defaults errors")

t.check(tags.resolveCategory("ironore", { "ore", "misc" }, tc) == "ore", "tracked tag resolves category")
t.check(tags.resolveCategory("ironore", { "ore", "sb2_static" }, tc) == nil, "sb2_static override wins")
t.check(tags.resolveCategory("liquidwater", { "misc" }, tc) == "food", "item_overrides.category wins over missing tag")
t.check(tags.resolveCategory("mysterygoo", { "sb2_dynamic" }, tc) == tc.tracked_fu_tags[1], "sb2_dynamic without known tag falls back to first category")
t.check(tags.resolveCategory("dirt", { "block" }, tc) == nil, "untagged item is not tracked")
t.check(tags.resolveCategory("bar", { "food", "ore" }, tc) == "ore", "first tag in tracked_fu_tags order decides")

local params = tags.getItemParams("liquidwater", "food", tc, cfg)
t.check(params.daily_turnover_baseline == 600, "item override baseline applied (600)")
t.approx(params.decay_factor, 0.80, 1e-9, "category default decay applied")
t.approx(params.jitter_amplitude, 0.08, 1e-9, "category default jitter applied")
t.expectError(function() tags.getItemParams("x", "nope", tc, cfg) end, "unknown category", "unknown category errors")

-- drift scan: vzorka 20 itemov (zoradene podla nazvu); vsetky stratili tag -> drift
local total = 0
for _ in pairs(tc.item_overrides) do total = total + 1 end
local scan = tags.scanTaxonomyDrift(tc, function(name) return { "misc" } end)
t.check(scan.checked == math.min(20, total), "scan checks the sample of override items (max 20)")
t.check(#scan.mismatched == scan.checked and scan.drift == true, "drift detected when >20% mismatch")
scan = tags.scanTaxonomyDrift(tc, function(name) return { tc.item_overrides[name].category } end, 1000)
t.check(scan.checked == total and #scan.mismatched == 0 and scan.drift == false, "no drift when tags match (full scan)")

-- shipped commodity list (docs/commodities.md): kazdy item ma platnu kategoriu a baseline
t.check(total >= 80 and total <= 200, "shipped commodity list has 80..200 items (got " .. total .. ")")
local per_cat = {}
for name, ov in pairs(tc.item_overrides) do
  t.check(tc.category_defaults[ov.category] ~= nil, "item '" .. name .. "' has a known category")
  local base = ov.daily_turnover_baseline
  t.check(base == nil or (type(base) == "number" and base >= 1 and base == math.floor(base)),
    "item '" .. name .. "' baseline is a positive integer")
  per_cat[ov.category] = (per_cat[ov.category] or 0) + 1
end
for _, cat in ipairs(tc.tracked_fu_tags) do
  -- crafting_material starts with 4 items (industrial chains I1); the rest comes with phase I2
  local min = cat == "crafting_material" and 4 or 10
  t.check((per_cat[cat] or 0) >= min, "category '" .. cat .. "' has at least " .. min .. " commodities")
end
t.check(tags.resolveCategory("ironbar", {}, tc) == "refined_metal", "listed item resolves without FU tags")
t.check(tags.getItemParams("ironbar", "refined_metal", tc, cfg).daily_turnover_baseline > 0, "listed item params resolve")

t.finish()
