-- mod/tests/sb2_commodity_groups_test.lua – skupiny komodit (docs/commodities.md 6): config, trhove zaznamy,
-- merchant ceny clenov skupiny, trade report (objem podla hodnoty)
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local sb2_config = require("sb2_config")
local sb2_util = require("sb2_util")
local groups = require("sb2_commodity_groups")
local ms = require("sb2_market_state")
local hook = require("sb2_merchant_hook")
local report = require("sb2_trade_report")
local i18n = require("sb2_i18n")

local tc = sb2_config.load("/configs/sb2_economy_tags.config")
local ecfg = sb2_config.load("/configs/sb2_economy.config")
local mcfg = sb2_config.load("/configs/sb2_merchants.config")

local data = groups.data()
t.check(#data.ids == 9, "nine commodity groups shipped")
local total, overlap = 0, 0
for name in pairs(data.index) do
  total = total + 1
  if tc.item_overrides[name] ~= nil then overlap = overlap + 1 end
end
t.check(total >= 700 and total <= 1500, "700..1500 grouped items (got " .. total .. ")")
t.check(overlap == 0, "no grouped item is also tracked individually")
for _, id in ipairs(data.ids) do
  t.check(tc.category_defaults[data.cfg.groups[id].category] ~= nil, "group " .. id .. " uses a known category")
  t.check(tc.item_overrides[data.cfg.groups[id].icon] ~= nil or data.index[data.cfg.groups[id].icon] ~= nil,
    "group " .. id .. " icon is a known item")
end
t.check(groups.member(data, "densiniumbar").group == "metal" and groups.member(data, "fubrain").group == "material"
  and groups.member(data, "fubrain").price > 0 and groups.member(data, "nothing_at_all") == nil, "membership lookup")
t.check(groups.groupOfEntry(groups.entryId("crop")) == "crop" and groups.groupOfEntry("ironore") == nil
  and groups.groupOfEntry(nil) == nil, "entry id round trip")
local bad = sb2_util.deepCopy(data.cfg)
bad.members.ore.densiniumbar = 5
t.expectError(function() groups.build(bad) end, "in two groups", "item in two groups is an error")
bad = sb2_util.deepCopy(data.cfg)
bad.ratio_min = 2
t.expectError(function() groups.build(bad) end, "ratio_min", "bad ratio band is an error")
for _, lang in ipairs({ "en", "sk", "cs" }) do
  i18n.reset()
  i18n.load(lang)
  for _, id in ipairs(data.ids) do
    t.check(groups.displayName(groups.entryId(id), i18n.t) ~= "group." .. id, lang .. " name of group " .. id)
  end
end
i18n.reset()
i18n.load("en")

-- market entries
local state = ms.new("st", {}, 1)
t.check(groups.ensureEntries(data, state, tc, ecfg) == 9, "nine entries added")
t.check(groups.ensureEntries(data, state, tc, ecfg) == 0, "second call adds nothing")
t.check(ms.validate(state), "state with group entries validates (no schema change)")
local crop = groups.entryId("crop")
t.check(state.items[crop].params.category == "food" and state.items[crop].base_price == data.cfg.groups.crop.ref_price,
  "entry: category and base price of the group")

-- bulk selling pushes the group price down (player pressure on the group entry)
ms.recomputeAll(state, ecfg)
ms.applyTransaction(state, crop, 1000, true, ecfg)
t.check(state.items[crop].last_final_price < state.items[crop].base_price, "selling the group lowers its price")

-- merchant snapshot: members get the group ratio, clamped
local function snapshot(s)
  return hook.buildSnapshot(s, { cfg = mcfg, labels = i18n.section("reason"), suffix_labels = i18n.section("faction"),
    translate = i18n.t, groups = data })
end
local snap = snapshot(state)
local ratio = state.items[crop].last_final_price / state.items[crop].base_price
local m = snap.items.applemash
t.check(m ~= nil and m.group == true and m.ratio < 1, "crop member is cheaper after the dump")
t.approx(m.ratio, groups.clampRatio(data, ratio), 1e-9, "member ratio = clamped group ratio")
t.check(m.reason ~= nil and string.find(m.reason, "Group price: Farm produce", 1, true) ~= nil, "reason names the group")
t.check(snap.items[crop] == nil, "the group entry itself is not offered to merchants")
t.check(snap.items.densiniumbar == nil, "members of unchanged groups are left alone")
local s2 = sb2_util.deepCopy(state)
s2.items[crop].last_final_price = s2.items[crop].base_price * 9
t.approx(snapshot(s2).items.applemash.ratio, data.cfg.ratio_max, 1e-9, "ratio clamped to ratio_max")

-- sell prices: only where an integer unit price is accurate enough
local fake = { items = { pricey = { ratio = 0.7, base = 500, group = true }, cheap = { ratio = 0.7, base = 10, group = true },
  zero = { ratio = 0.7, base = 1, group = true } } }
local out = hook.decorate({ items = {}, sellFactor = 0.2 }, fake, { cfg = mcfg, sell_max_error = data.cfg.sell_max_error,
  unit_price = function() error("group members must not call unit_price for selling") end })
t.check(out.sellPrices.pricey == 70 and out.sellPrices.cheap == nil and out.sellPrices.zero == nil,
  "sell override only when the integer price is within 10 % (cheap members keep the engine formula)")

-- trade report: untracked members add up to one line per group, volume by value
local function groupOf(name)
  local mem = groups.member(data, name)
  if mem == nil then return nil end
  return { id = groups.entryId(mem.group), ref_price = data.cfg.groups[mem.group].ref_price, price = mem.price }
end
local ctx = { world_id = "w", entity_id = 1, seq = 1, station_id = "st", group = groupOf,
  tracked = function(n) return tc.item_overrides[n] ~= nil end,
  unit_price = function(n) local mem = data.index[n]; return mem and mem.price or 10 end }
local sold = report.build("sell", { total = 1000, items = { { name = "applemash", count = 100 }, { name = "cherrymash", count = 100 },
  { name = "ironore", count = 5 }, { name = "torch", count = 3 } } }, ctx)
local by = {}
for i = 1, #sold.lines do by[sold.lines[i].item] = sold.lines[i] end
local ref = data.cfg.groups.crop.ref_price
local value = 100 * data.index.applemash.price + 100 * data.index.cherrymash.price
t.check(#sold.lines == 2 and by.ironore ~= nil and by[crop] ~= nil, "tracked line plus one group line; unknown item ignored")
t.check(by[crop].count == math.max(1, math.floor(value / ref + 0.5)), "group volume = value / ref_price (got " .. tostring(by[crop].count) .. ")")
t.check(report.check(sold), "report with a group line passes the check")
local bought = report.build("buy", { total = 50, item = { name = "densiniumbar", count = 2 } }, ctx)
t.check(bought.lines[1].item == groups.entryId("metal") and bought.lines[1].count >= 1, "buy of a member counts for its group")
ctx.group = nil
local none, why = report.build("buy", { total = 5, item = { name = "densiniumbar", count = 1 } }, ctx)
t.check(none == nil and why == "no_tracked_items", "without groups untracked items are ignored as before")

t.finish()
