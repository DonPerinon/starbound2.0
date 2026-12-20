-- mod/tests/sb2_merchant_hook_test.lua – merchant hook (M6): config, snapshot, decorate, glue (cache, fail-safe)
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local sb2_config = require("sb2_config")
local sb2_util = require("sb2_util")
local hook = require("sb2_merchant_hook")
local glue = require("sb2_merchant_glue")
local ms = require("sb2_market_state")
local tags = require("sb2_economy_tags")
local storage = require("sb2_storage")
local i18n = require("sb2_i18n")

local cfg = sb2_config.load("/configs/sb2_merchants.config")
local ecfg = sb2_config.load("/configs/sb2_economy.config")
local tc = sb2_config.load("/configs/sb2_economy_tags.config")
local hcfg = sb2_config.load("/configs/sb2_host.config")
tags.validate(tc)

t.check(hook.validateConfig(cfg), "shipped merchant config is valid")
local function bad(mut, label)
  local copy = sb2_util.deepCopy(cfg)
  mut(copy)
  t.expectError(function() hook.validateConfig(copy) end, "merchant config", label)
end
bad(function(c) c.schema_version = 2 end, "wrong schema_version rejected")
bad(function(c) c.enabled = "yes" end, "non-boolean enabled rejected")
bad(function(c) c.npc.exclude_types = "x" end, "non-list exclude_types rejected")
bad(function(c) c.color_reset = nil end, "missing colour string rejected")
bad(function(c) c.max_reason_lines = 1.5 end, "fractional max_reason_lines rejected")
t.check(hook.isExcluded({ "a", "b" }, "b") and not hook.isExcluded({ "a" }, "c") and not hook.isExcluded({}, "a"), "isExcluded")

-- trh: liquidwater (blokada + pretlak), titaniumbar (bez zmeny), corefragment (konvoj)
local function makeState(day)
  local s = ms.new("st", {}, day or 10)
  ms.ensureItem(s, "liquidwater", 5, tags.getItemParams("liquidwater", "food", tc, ecfg))
  ms.ensureItem(s, "corefragment", 30, tags.getItemParams("corefragment", "ore", tc, ecfg))
  ms.ensureItem(s, "titaniumbar", 12, tags.getItemParams("titaniumbar", "refined_metal", tc, ecfg))
  ms.recomputeAll(s, ecfg)
  ms.queueEvent(s, { type = "regional_event", label = "blockade_apex", magnitude = 0.30, day = (day or 10) + 1, expires_day = (day or 10) + 10, categories = { "ore" } })
  ms.dayTick(s, ecfg, "seed")
  ms.applyTransaction(s, "liquidwater", 150, true, ecfg)  -- predaj hraca -> lacnejsie
  return s
end
local state = makeState()

local function snapshotFor(lang)
  i18n.reset()
  i18n.load(lang)
  return hook.buildSnapshot(state, { cfg = cfg, labels = i18n.section("reason"), suffix_labels = i18n.section("faction"), translate = i18n.t })
end
local snap = snapshotFor("en")
local core = snap.items.corefragment
t.check(core ~= nil and core.ratio > 1, "corefragment is dearer after the blockade")
t.check(core.reason ~= nil and string.find(core.reason, "+30% Blockade Apex", 1, true) ~= nil, "reason shows '+30% Blockade Apex' (got " .. tostring(core.reason) .. ")")
t.check(string.find(core.reason, "^^orange;", 1) ~= nil or string.find(core.reason, "%^orange;") ~= nil, "price-up line coloured orange")
t.check(string.find(core.reason, "Market price %+%d+%% vs. base") ~= nil, "header line with total percentage")
t.check(select(2, string.gsub(core.reason, "\n", "")) <= cfg.max_reason_lines, "at most max_reason_lines + header lines")
local water = snap.items.liquidwater
t.check(water ~= nil and water.ratio < 1 and string.find(water.reason, "%^green;") ~= nil, "player-pressure cut is green")
t.check(snap.items.titaniumbar == nil, "item whose price did not change is omitted")
t.check(snapshotFor("sk").items.corefragment.reason:find("Trhová cena", 1, true) ~= nil, "snapshot is localized (sk)")
t.check(snapshotFor("cs").items.corefragment.reason:find("Tržní cena", 1, true) ~= nil, "snapshot is localized (cs)")
snap = snapshotFor("en")

-- decorate
local prices = { liquidwater = 5, corefragment = 30, titaniumbar = 12, torch = 4 }
local opts = { cfg = cfg, unit_price = function(n) return prices[n] end }
local trading = {
  config = "/interface/windowconfig/merchant.config", buyFactor = 1.0, sellFactor = 0.2,
  items = {
    { item = "liquidwater" },
    { item = { name = "corefragment", count = 2 } },
    { item = "titaniumbar" },
    { item = "torch" },
    { item = { name = "liquidwater", count = 1 }, price = 8 },
  },
}
local before = sb2_util.deepCopy(trading)
local out, stats = hook.decorate(trading, snap, opts)
t.check(out ~= trading and trading.items[1].price == nil and trading.sellPrices == nil, "input config is not mutated")
t.check(sb2_util.count(trading.items) == sb2_util.count(before.items) and trading.items[2].item.count == 2, "input items unchanged")
t.check(out.items[1].price == sb2_util.round(5 * water.ratio) or out.items[1].price == math.max(1, sb2_util.round(5 * water.ratio)), "string entry repriced from unit price")
t.check(out.items[2].price == sb2_util.round(30 * 2 * core.ratio), "count multiplies unit price (got " .. tostring(out.items[2].price) .. ")")
t.check(out.items[2].priceReason == core.reason and out.items[1].priceReason == water.reason, "priceReason attached")
t.check(out.items[3] == trading.items[3] and out.items[4] == trading.items[4], "untracked / unchanged entries are the same tables (FU price kept)")
t.check(out.items[5].price == math.max(1, sb2_util.round(8 * water.ratio)), "explicit FU entry price is scaled, not replaced")
t.check(out.buyFactor == 1.0 and out.sellFactor == 0.2 and out.config == trading.config, "other fields preserved")
t.check(stats.priced == 3 and stats.reasons == 3, "stats count repriced entries")
t.check(out.sellPrices.corefragment == sb2_util.round(30 * core.ratio * 0.2), "sell price = unit * ratio * sellFactor")
t.check(out.sellPrices.liquidwater ~= nil and out.sellPrices.titaniumbar == nil and stats.sell == 2, "sell prices only for repriced tracked items")
local pre = hook.decorate({ sellFactor = 0.3, sellPrices = { corefragment = 99 }, items = {} }, snap, opts)
t.check(pre.sellPrices.corefragment == 99 and pre.sellPrices.liquidwater ~= nil, "merchant's own sellPrices entry wins, others merged")
local nosell_cfg = sb2_util.deepCopy(cfg); nosell_cfg.sell_prices = false
local ns = hook.decorate(trading, snap, { cfg = nosell_cfg, unit_price = opts.unit_price })
t.check(ns.sellPrices == nil and ns.items[1].price ~= nil, "sell_prices=false leaves sellPrices out")
local same = hook.decorate({ items = { { item = "torch" } } }, { items = {} }, opts)
t.check(same.items[1].price == nil, "nothing tracked: nothing changes")
local nounit = hook.decorate({ items = { { item = "corefragment" } } }, snap, { cfg = cfg, unit_price = function() return nil end })
t.check(nounit.items[1].price == nil and nounit.sellPrices.corefragment == sb2_util.round(30 * core.ratio * 0.2), "no unit price and no entry price: entry untouched, sell falls back to state base")
t.check(hook.isMerchantAction({ "OpenMerchantInterface", {} }) and not hook.isMerchantAction({ "ScriptPane", {} }) and not hook.isMerchantAction(nil), "isMerchantAction")

-- glue (fake engine)
local function makeEnv(props, overrides)
  local logs = {}
  local clock = { now = 1000 }
  local env = {
    cfg = cfg, hcfg = hcfg, now = function() return clock.now end,
    get_property = function(k) return props[k] end,
    world_id = function() return "ClientShipWorld:abc" end,
    unit_price = opts.unit_price,
    log = function(msg, level) logs[#logs + 1] = { msg = msg, level = level or "info" } end,
  }
  for k, v in pairs(overrides or {}) do env[k] = v end
  return env, logs, clock
end
local key = storage.marketKey("ClientShipWorld_abc", "U1D2E3F4")
local function countLogs(logs, level, pat)
  local n = 0
  for _, l in ipairs(logs) do if l.level == level and (pat == nil or l.msg:find(pat, 1, true)) then n = n + 1 end end
  return n
end

i18n.reset()
do -- bez uid: FU config, log raz
  local env, logs = makeEnv({})
  local p = glue.new(env)
  local r1 = p:decorate(trading, "npc", "merchant", nil)
  local r2 = p:decorate(trading, "npc", "merchant", nil)
  t.check(r1 == trading and r2 == trading, "no uid: unmodified FU config returned")
  t.check(countLogs(logs, "info", "no_uid") == 1, "no uid: logged exactly once")
end
do -- uid, ale bez stavu
  local env, logs = makeEnv({ [hcfg.agent_uid_property] = "U1D2E3F4" })
  local p = glue.new(env)
  t.check(p:decorate(trading, "object", "x", nil) == trading, "no state: unmodified config")
  t.check(countLogs(logs, "info", "no_state") == 1, "no state: logged once, mentions the terminal")
end
do -- poskodeny stav
  local env, logs = makeEnv({ [hcfg.agent_uid_property] = "U1D2E3F4", [key] = { schema_version = 99, station_id = "x" } })
  local p = glue.new(env)
  t.check(p:decorate(trading, "object", "x", nil) == trading, "invalid state: unmodified config")
  p:decorate(trading, "object", "x", nil)
  t.check(countLogs(logs, "warn", "invalid") == 1, "invalid state: one warning")
end
do -- chyba vo vnutri (get_property hodi)
  local env, logs = makeEnv({}, { get_property = function() error("boom") end })
  local p = glue.new(env)
  t.check(p:decorate(trading, "npc", "x", nil) == trading, "read error: unmodified config")
  t.check(countLogs(logs, "error", "boom") == 1, "read error: logged once")
end
do -- unit_price hodi v decorate
  local props = { [hcfg.agent_uid_property] = "U1D2E3F4", [key] = state }
  local env, logs = makeEnv(props, { unit_price = function() error("bad price") end })
  local p = glue.new(env)
  t.check(p:decorate(trading, "npc", "x", nil) == trading, "decorate error: unmodified config")
  t.check(countLogs(logs, "error", "decorate failed") == 1, "decorate error: logged once")
end
do -- stastlivy priebeh, cache, jazyk
  local props = { [hcfg.agent_uid_property] = "U1D2E3F4", [key] = state }
  local reads = 0
  local env, logs, clock = makeEnv(props, {
    -- revizia sb2_market_rev (male cislo) sa cita pri kazdom otvoreni; stav (~13 KB) iba po TTL / zmene revizie
    get_property = function(k) if k ~= "sb2_market_rev" then reads = reads + 1 end; return props[k] end,
  })
  local promise = { finished = function() return true end, succeeded = function() return true end, result = function() return "sk" end }
  local requested = 0
  env.request_language = function() requested = requested + 1; return promise end
  local p = glue.new(env)
  local r1 = p:decorate(trading, "npc", "merchant", 77)
  t.check(r1 ~= trading and r1.items[2].priceReason:find("Market price", 1, true) ~= nil, "first open: default language (en) and repriced")
  t.check(requested == 1, "player language requested on first open")
  local reads_after_first = reads
  local r2 = p:decorate(trading, "npc", "merchant", 77)
  t.check(r2.items[2].priceReason:find("Trhová cena", 1, true) ~= nil, "second open: cached player language (sk)")
  t.check(reads == reads_after_first, "no world property read within cache_ttl_seconds")
  props.sb2_market_rev = 1   -- agent zapisal hracov obchod: cache sa zahodi hned, nie az po TTL
  p:decorate(trading, "npc", "merchant", 77)
  t.check(reads > reads_after_first, "changed sb2_market_rev drops the snapshot cache before the TTL")
  t.check(requested == 1, "language not re-requested while cached")
  t.check(countLogs(logs, "info", "price snapshot") == 1, "snapshot log once per station and day")
  -- stav sa zmeni, ale cache este plati
  local newer = makeState(40)
  props[key] = newer
  local r3 = p:decorate(trading, "npc", "merchant", 77)
  t.check(r3.items[2].price == r2.items[2].price, "within TTL the old snapshot is served")
  clock.now = clock.now + cfg.cache_ttl_seconds + 1
  local r4 = p:decorate(trading, "npc", "merchant", 77)
  t.check(r4.items[2].price == sb2_util.round(60 * hook.buildSnapshot(newer, { cfg = cfg, labels = i18n.section("reason"), suffix_labels = i18n.section("faction"), translate = i18n.t }).items.corefragment.ratio),
    "after TTL the new state is read")
  t.check(countLogs(logs, "info", "day " .. newer.day_index) == 1, "new day logged")
  -- nepodporovany jazyk od hraca sa ignoruje
  local env2 = makeEnv(props, {})
  env2.request_language = function() return { finished = function() return true end, succeeded = function() return true end, result = function() return "xx" end } end
  local p2 = glue.new(env2)
  p2:decorate(trading, "npc", "m", 5)
  local r = p2:decorate(trading, "npc", "m", 5)
  t.check(r.items[2].priceReason:find("Market price", 1, true) ~= nil, "unsupported language falls back to default")
end
do -- vypnuty hook
  local off = sb2_util.deepCopy(cfg); off.enabled = false
  local env = makeEnv({ [hcfg.agent_uid_property] = "U1D2E3F4", [key] = state }, { cfg = off })
  t.check(glue.new(env):decorate(trading, "npc", "m", nil) == trading, "enabled=false: unmodified config")
end
t.expectError(function() glue.new({ cfg = cfg }) end, "env", "glue.new validates env")

t.finish()
