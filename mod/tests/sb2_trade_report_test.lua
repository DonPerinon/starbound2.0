-- mod/tests/sb2_trade_report_test.lua – hlavna slucka obchodu (docs/player-trade-loop.md 4): TradeReport v1
-- (buy, sell s viac predmetmi, nesledovane predmety, chybajuci hrac, strop 16 riadkov), agent stanice (dedupe,
-- denny strop, znamienko tlaku, okamzita zmena ceny, revizia cache), merchant glue (onTrade, handlery onBuy/onSell
-- a ich zretazenie), admin "Dalsi den" (universe host) a meno hraca v denniku po dalsom dni.
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local util = require("sb2_util")
local sb2_config = require("sb2_config")
local tr = require("sb2_trade_report")
local ms = require("sb2_market_state")
local storage = require("sb2_storage")
local proto = require("sb2_host_protocol")
local agent = require("sb2_station_agent")
local ed = require("sb2_economy_day")
local glue = require("sb2_merchant_glue")
local view = require("sb2_market_view")
local i18n = require("sb2_i18n")

local logs = {}
local function log(m, level) logs[#logs + 1] = (level or "info") .. ": " .. m end
local function count(needle, level)
  local n = 0
  for _, l in ipairs(logs) do
    if l:find(needle, 1, true) and (level == nil or l:sub(1, #level + 1) == level .. ":") then n = n + 1 end
  end
  return n
end

local tcfg = tr.loadConfig()
local hcfg = proto.loadConfig()
local ctx = ed.buildContext({ log = log })
local tags = sb2_config.load("/configs/sb2_economy_tags.config").item_overrides
local function tracked(name) return tags[name] ~= nil end
local prices = { cannedfood = 20, carrot = 5, dirtmaterial = 1, titaniumbar = 60 }
local function unit_price(name) return prices[name] end
local function bctx(extra)
  local c = { world_id = "CelestialWorld:1:2:3:4", entity_id = 77, seq = 5, station_id = "CelestialWorld_1_2_3_4",
    at = 123.5, tracked = tracked, unit_price = unit_price }
  for k, v in pairs(extra or {}) do c[k] = v end
  return c
end

-- 1) config
t.check(tr.validateConfig(tcfg) == true and tcfg.max_lines == 16, "shipped trade config is valid (max 16 lines)")
local badc = util.deepCopy(tcfg); badc.max_lines = 17
t.expectError(function() tr.validateConfig(badc) end, "max_lines", "max_lines above 16 rejected")
badc = util.deepCopy(tcfg); badc.dedupe_ring = 0
t.expectError(function() tr.validateConfig(badc) end, "dedupe_ring", "dedupe_ring 0 rejected")

-- 2) build: buy (count z descriptora, total, report_id, bez hraca)
local buy, why = tr.build("buy", { item = { name = "cannedfood", count = 40, parameters = {} }, total = 800 }, bctx())
t.check(buy ~= nil and why == nil, "buy report built")
t.check(buy.v == 1 and buy.kind == "buy" and buy.station_id == "CelestialWorld_1_2_3_4" and buy.at == 123.5, "buy report header")
t.check(buy.report_id == "CelestialWorld:1:2:3:4:77:5", "report_id = <world_id>:<entity_id>:<seq>")
t.check(#buy.lines == 1 and buy.lines[1].item == "cannedfood" and buy.lines[1].count == 40 and buy.lines[1].total == 800,
  "buy line: count from the descriptor, total from the summary")
t.check(buy.player == nil, "missing player (vanilla engine, no F13) -> player nil")
t.check(tr.check(buy) == true, "built buy report passes check")
local withp = tr.build("buy", { item = { name = "cannedfood", count = 1 }, total = 20, player = { name = "Gamma", uuid = "abc123" } }, bctx())
t.check(withp.player ~= nil and withp.player.name == "Gamma" and withp.player.uuid == "abc123", "F13 player {name, uuid} carried")
t.check(tr.build("buy", { item = { name = "cannedfood", count = 1 }, total = 20, player = { name = "" } }, bctx()).player == nil,
  "empty player name -> nil")
local untracked_buy, uwhy = tr.build("buy", { item = { name = "dirtmaterial", count = 500 }, total = 10 }, bctx())
t.check(untracked_buy == nil and uwhy == "no_tracked_items", "buy of an untracked item: no report")
local bad, bwhy = tr.build("buy", { item = 5, total = 1 }, bctx())
t.check(bad == nil and bwhy == "bad_summary", "malformed buy summary -> bad_summary")
t.check(select(2, tr.build("sell", { total = 3 }, bctx())) == "bad_summary", "sell without items -> bad_summary")

-- 3) build: sell s viac predmetmi (sucet kusov, nil sloty, total podla podielu ceny kusu, nesledovane von)
local sell = tr.build("sell", { total = 100, items = {
  { name = "cannedfood", count = 10, parameters = {} }, { name = "carrot", count = 20, parameters = {} },
  { name = "dirtmaterial", count = 100, parameters = {} }, { name = "cannedfood", count = 5, parameters = {} } } }, bctx())
-- vahy: cannedfood 15*20 = 300, carrot 20*5 = 100, dirt 100*1 = 100 -> spolu 500
t.check(sell ~= nil and #sell.lines == 2, "sell: two tracked lines (untracked dirt filtered)")
local byitem = {}
for _, l in ipairs(sell.lines) do byitem[l.item] = l end
t.check(byitem.cannedfood.count == 15 and byitem.carrot.count == 20, "sell: counts summed per item")
t.check(byitem.cannedfood.total == 60 and byitem.carrot.total == 20, "sell: total split by unit price share (60 + 20, dirt's 20 not reported)")
t.check(tr.check(sell) == true, "built sell report passes check")
local holes = tr.build("sell", { total = 10, items = { nil, { name = "carrot", count = 2 } } }, bctx())
t.check(holes ~= nil and holes.lines[1].count == 2 and holes.lines[1].total == 10, "sell bag with empty slots")
-- engine ItemBag: JSON null v slotoch 1..3, predmety az v slote 4 a 6 (#items v Lua moze byt 0)
local sparse = {}; sparse[4] = { name = "carrot", count = 3 }; sparse[6] = { name = "cannedfood", count = 1 }
local sp = tr.build("sell", { total = 40, items = sparse }, bctx())
t.check(sp ~= nil and #sp.lines == 2, "sell bag with leading empty slots still counts both items")
local noprice = tr.build("sell", { total = 30, items = { { name = "cannedfood", count = 1 }, { name = "titaniumbar2", count = 2 } } },
  bctx({ unit_price = function() return nil end }))
t.check(noprice.lines[1].total == 10, "no unit prices: total split by count")

-- 4) strop 16 riadkov
local many, names = {}, util.sortedKeys(tags)
for i = 1, 20 do many[i] = { name = names[i], count = i } end
local big, _, truncated = tr.build("sell", { total = 1000, items = many }, bctx())
t.check(#big.lines == 16 and truncated == 4, "sell with 20 tracked items -> 16 lines, 4 dropped")
t.check(big.lines[16].count == 5, "the largest volumes are kept")
local small = tr.build("sell", { total = 1000, items = many }, bctx({ max_lines = 3 }))
t.check(#small.lines == 3, "config max_lines lowers the cap")

-- 5) check odmietne zle tvary
local function broken(mut, label)
  local r = util.deepCopy(buy)
  mut(r)
  local ok, reason = tr.check(r)
  t.check(ok == false and type(reason) == "string", label .. " (" .. tostring(reason) .. ")")
end
broken(function(r) r.v = 2 end, "check: wrong version")
broken(function(r) r.kind = "steal" end, "check: unknown kind")
broken(function(r) r.lines = {} end, "check: no lines")
broken(function(r) r.lines[1].count = 0 end, "check: count 0")
broken(function(r) r.lines[1].count = 1.5 end, "check: fractional count")
broken(function(r) r.report_id = "" end, "check: empty report_id")
broken(function(r) r.player = { uuid = "x" } end, "check: player without name")
broken(function(r) for i = 1, 17 do r.lines[i] = { item = "carrot", count = 1, total = 0 } end end, "check: 17 lines")
t.check(tr.check(nil) == false, "check: nil report")

-- 6) agent stanice: handleTrade nad world property stavom
local UID = "uid00001"
local SID = "CelestialWorld_1_2_3_4"
local function newWorld()
  local props = storage.newMemoryBackend()
  local w = { props = props, revs = 0 }
  w.env = { station_id = SID, backend = props, ctx = ctx, hcfg = hcfg, log = log, trade_cfg = tcfg,
    base_price = function(n) return prices[n] or 20 end, bump_rev = function() w.revs = w.revs + 1 end }
  return w
end
local function seed(w, day)
  local st = agent.newStationState(w.env, day or 0)
  storage.saveState(w.props, storage.marketKey(SID, UID), st)
end
local function marketOf(w) return w.props.load(storage.marketKey(SID, UID)) end
local function tradeArgs(report) return { protocol = hcfg.protocol_version, uid = UID, report = report } end
local function mk(kind, item, n, seqn, player)
  local summary = kind == "buy" and { item = { name = item, count = n }, total = n * 20 }
    or { items = { { name = item, count = n } }, total = n * 4 }
  summary.player = player
  return (tr.build(kind, summary, bctx({ seq = seqn })))
end

local w = newWorld()
t.check(agent.handleTrade(w.env, tradeArgs(mk("buy", "cannedfood", 40, 1))).reason == "no_state", "no market state yet -> no_state, nothing created")
t.check(marketOf(w) == nil, "trade does not bootstrap a market state")
seed(w, 0)
local price0 = marketOf(w).items.cannedfood.last_final_price
logs = {}
local r1 = agent.handleTrade(w.env, tradeArgs(mk("buy", "cannedfood", 40, 1, { name = "Gamma", uuid = "u-gamma" })))
local m1 = marketOf(w)
t.check(r1.ok and r1.result == "applied", "buy applied")
t.check(m1.items.cannedfood.player_pressure > 0, "buy -> demand -> positive pressure (is_sell = false)")
t.check(m1.items.cannedfood.last_final_price > price0, "price of the touched item recomputed immediately (higher)")
t.check(m1.items.cannedfood.pressure_player == "Gamma", "pressure attributed to the player name")
t.check(w.revs == 1, "merchant cache revision bumped after the write")
t.check(count("[SB2_TRADE] trade CelestialWorld:1:2:3:4:77:1 applied: cannedfood buy 40, pressure +0.0% -> +", "info") == 1,
  "agent log line: trade <id> applied: <item> ... pressure before -> after")
t.check(count(", price " .. string.format("%.2f", price0) .. " -> ") == 1 and count("player Gamma") == 1, "log line has price before -> after and the player")
local press1 = m1.items.cannedfood.player_pressure

-- dedupe (retry toho isteho reportu)
local dup = agent.handleTrade(w.env, tradeArgs(mk("buy", "cannedfood", 40, 1, { name = "Gamma", uuid = "u-gamma" })))
t.check(dup.ok and dup.result == "duplicate", "same report_id again -> duplicate")
t.check(marketOf(w).items.cannedfood.player_pressure == press1 and w.revs == 1, "duplicate changes nothing")
t.check(count("duplicate, ignored") == 1, "duplicate logged")

-- predaj tlaci cenu dole
local p_before = marketOf(w).items.carrot.last_final_price
local rs = agent.handleTrade(w.env, tradeArgs(mk("sell", "carrot", 100, 2, { name = "Gamma", uuid = "u-gamma" })))
t.check(rs.ok and rs.result == "applied" and marketOf(w).items.carrot.player_pressure < 0, "sell -> supply -> negative pressure (is_sell = true)")
t.check(marketOf(w).items.carrot.last_final_price < p_before, "sell lowers the price immediately")

-- vanilla engine (bez F13): meno "?" v logu, tlak sa zapocita
logs = {}
local rv = agent.handleTrade(w.env, tradeArgs(mk("buy", "carrot", 10, 3)))
t.check(rv.ok and rv.result == "applied" and count("player ?") == 1, "trade without player is counted, logged as player ?")

-- denny strop na hraca a polozku: clamp + warn
logs = {}
local cap = tcfg.max_units_per_player_item_day
local r_over = agent.handleTrade(w.env, tradeArgs(mk("buy", "titaniumbar", 999, 4, { name = "Gamma", uuid = "u-gamma" })))
local r_over2 = agent.handleTrade(w.env, tradeArgs(mk("buy", "titaniumbar", 999, 5, { name = "Gamma", uuid = "u-gamma" })))
local r_over3 = agent.handleTrade(w.env, tradeArgs(mk("buy", "titaniumbar", 999, 6, { name = "Gamma", uuid = "u-gamma" })))
t.check(r_over.lines[1].applied == 999 and r_over2.lines[1].applied == 999, "under the cap everything counts")
t.check(r_over3.lines[1].applied == cap - 1998 and r_over3.lines[1].clamped == true, "over the daily cap: clamped to what is left")
t.check(count("daily cap", "warn") == 1, "cap clamp is a warning in the log")
local r_over4 = agent.handleTrade(w.env, tradeArgs(mk("buy", "titaniumbar", 5, 7, { name = "Gamma", uuid = "u-gamma" })))
t.check(r_over4.ok and r_over4.result == "ignored" and r_over4.lines[1].skipped == "cap", "cap exhausted: nothing applied, result ignored")
local r_other = agent.handleTrade(w.env, tradeArgs(mk("buy", "titaniumbar", 5, 8, { name = "Delta", uuid = "u-delta" })))
t.check(r_other.result == "applied", "another player has their own cap")
local r_line = agent.handleTrade(w.env, tradeArgs(mk("sell", "carrot", tcfg.max_units_per_line + 50, 9, { name = "Eps", uuid = "u-eps" })))
t.check(r_line.lines[1].applied == tcfg.max_units_per_line and r_line.lines[1].clamped, "max_units_per_line clamps one line")
-- novy den trhu = nove stropy
local mday = marketOf(w)
ms.advanceTo(mday, 1, ctx.ecfg, "seed")
storage.saveState(w.props, storage.marketKey(SID, UID), mday)
local r_newday = agent.handleTrade(w.env, tradeArgs(mk("buy", "titaniumbar", 5, 10, { name = "Gamma", uuid = "u-gamma" })))
t.check(r_newday.result == "applied" and r_newday.lines[1].applied == 5, "next market day resets the caps")
t.check(tr.seen(marketOf(w), "CelestialWorld:1:2:3:4:77:1"), "dedupe ring survives the day change (persisted in the market state)")
t.check(ms.validate(marketOf(w)) == true, "market state with player_trades validates")

-- zly report / zla stanica / zly protokol: hlasne, nic sa nezapise
logs = {}
local before_bad = util.deepCopy(marketOf(w))
local rb = agent.handleTrade(w.env, tradeArgs({ v = 1, report_id = "x", station_id = SID, kind = "buy", lines = {}, at = 0 }))
t.check(rb.ok == false and rb.reason == "bad_request" and count("trade report refused", "error") == 1, "malformed report -> loud error, refused")
local other = mk("buy", "carrot", 1, 11); other.station_id = "elsewhere"
t.check(agent.handleTrade(w.env, tradeArgs(other)).reason == "wrong_station", "report for another station refused")
t.check(agent.handleTrade(w.env, { protocol = 99, uid = UID, report = mk("buy", "carrot", 1, 12) }).reason == "bad_request", "wrong protocol refused")
local unk = mk("buy", "carrot", 1, 13); unk.lines[1].item = "notanitem"
t.check(agent.handleTrade(w.env, tradeArgs(unk)).result == "ignored", "item the station does not trade -> ignored")
local disabled_env = util.deepCopy(w.env); disabled_env.trade_cfg = nil
disabled_env.backend, disabled_env.log = w.props, log
t.check(agent.handleTrade(disabled_env, tradeArgs(mk("buy", "carrot", 1, 14))).reason == "disabled", "no trade config -> disabled")
local after_bad = marketOf(w)
t.check(after_bad.items.carrot.player_pressure == before_bad.items.carrot.player_pressure, "refused reports do not touch the pressure")
-- poskodeny stav sa neprepise
local wbad = newWorld()
wbad.props.save(storage.marketKey(SID, UID), { schema_version = 2, station_id = SID, day_index = 0, items = { x = {} } })
local rbad = agent.handleTrade(wbad.env, tradeArgs(mk("buy", "carrot", 1, 15)))
t.check(rbad.reason == "invalid_state" and wbad.props.load(storage.marketKey(SID, UID)).items.x.base_price == nil,
  "damaged market state: invalid_state, not overwritten")

-- 7) terminal: riadok detailu "Hracsky tlak: +N % (meno)"
local rows = ms.breakdownRows(marketOf(w), ctx.ecfg)
local crow = nil
for _, r in ipairs(rows) do if r.item == "titaniumbar" then crow = r end end
t.check(crow ~= nil and crow.pressure_player == "Gamma", "breakdown row carries pressure_player")
i18n.reset()
i18n.load("sk")
local line = view.pressureLine(crow, i18n.t)
t.check(line ~= nil and line:find("^Hráčsky tlak: %+%d+ %% %(Gamma%)$") ~= nil, "sk detail line (got " .. tostring(line) .. ")")
i18n.load("en")
t.check(view.pressureLine({ p_pressure = -0.12 }, i18n.t) == "Player pressure: -12 % (?)", "en line, negative, unknown player")
t.check(view.pressureLine({ p_pressure = 0.001, pressure_player = "x" }, i18n.t) == nil, "no line without pressure")

-- 8) merchant glue: onTrade -> agent (synchronny loopback ako na serveri), cache, log
local hook_cfg = sb2_config.load("/configs/sb2_merchants.config")
do
  local wg = newWorld()
  seed(wg, 0)
  local props = { [hcfg.agent_uid_property] = UID }
  local seqn = 100
  local sent = 0
  local fail_next = 0
  local function promiseOf(reply, failed)
    return { finished = function() return true end, succeeded = function() return not failed end,
      result = function() return reply end, error = function() return "Unknown entity" end }
  end
  local env = {
    cfg = hook_cfg, hcfg = hcfg, now = function() return 1000 end,
    get_property = function(k)
      if k == storage.marketKey(SID, UID) then return wg.props.load(k) end
      if k == tr.REV_PROPERTY then return wg.revs end
      return props[k]
    end,
    world_id = function() return "CelestialWorld:1:2:3:4" end, unit_price = unit_price, log = log,
    trade_cfg = tcfg, tracked = tracked, entity_id = function() return 42 end,
    next_seq = function() seqn = seqn + 1; return seqn end, world_time = function() return 55 end,
    send_agent = function(name, args)
      sent = sent + 1
      t.check(name == proto.MSG.trade, "glue sends sb2.agent.trade")
      if fail_next > 0 then fail_next = fail_next - 1; return promiseOf(nil, true) end
      return promiseOf(agent.handleTrade(wg.env, util.deepCopy(args)))
    end,
  }
  local p = glue.new(env)
  local trading = { items = { { item = "cannedfood" } } }
  p:decorate(trading, "npc", "merchant", nil)
  t.check(p.cache ~= nil and p.cache.state ~= nil, "glue cache filled by the first open")
  logs = {}
  local rep = p:onTrade("buy", { item = { name = "cannedfood", count = 40, parameters = {} }, total = 800,
    player = { name = "Gamma", uuid = "u-gamma" } })
  t.check(rep ~= nil and rep.report_id == "CelestialWorld:1:2:3:4:42:101" and rep.at == 55, "glue report id <world>:<entity>:<seq>")
  t.check(count("[SB2_TRADE] report CelestialWorld:1:2:3:4:42:101 buy 40xcannedfood station " .. SID .. " player Gamma", "info") == 1,
    "entity log line [SB2_TRADE] report <id> <kind> <count>x<item> station <sid> player <name>")
  t.check(p.cache == nil, "own snapshot cache dropped after the applied trade")
  t.check(wg.props.load(storage.marketKey(SID, UID)).items.cannedfood.player_pressure > 0, "pressure written via the agent")
  local rep2 = p:onTrade("sell", { items = { { name = "cannedfood", count = 3 } }, total = 30 })
  t.check(rep2.report_id == "CelestialWorld:1:2:3:4:42:102" and count("42:102 sell 3xcannedfood station " .. SID .. " player ?") == 1,
    "seq monotonic per entity; no player -> ?")
  local none, nwhy = p:onTrade("buy", { item = { name = "dirtmaterial", count = 9 }, total = 9 })
  t.check(none == nil and nwhy == "no_tracked_items" and sent == 2, "untracked trade: nothing sent")
  -- doruceni zlyhalo: retry pri dalsom otvoreni, agent dedupuje
  fail_next = 1
  local rep3 = p:onTrade("buy", { item = { name = "carrot", count = 2 }, total = 10 })
  t.check(rep3 ~= nil and #p.trade_pending == 1 and count("will retry", "warn") == 1, "failed delivery stays pending with a warning")
  p:decorate(trading, "npc", "merchant", nil)
  t.check(#p.trade_pending == 0 and sent == 4, "pending report delivered on the next open")
  -- bez uid sveta (ziadna ekonomika): nic sa neposiela, info raz
  props[hcfg.agent_uid_property] = nil
  logs = {}
  local nr, nrwhy = p:onTrade("buy", { item = { name = "cannedfood", count = 1 }, total = 20 })
  p:onTrade("buy", { item = { name = "cannedfood", count = 1 }, total = 20 })
  t.check(nr == nil and nrwhy == "no_uid" and count("trades are not counted") == 1, "no economy on the world: not counted, logged once")
  local off = glue.new((function() local e = util.deepCopy(env); e.send_agent = env.send_agent; e.trade_cfg = nil; return e end)())
  t.check(select(2, off:onTrade("buy", {})) == "disabled", "no trade config: onTrade disabled")
end

-- 9) handlery onBuy/onSell: registracia a zretazenie s cudzim handlerom
do
  local registered = {}
  local msg = { setHandler = function(name, fn) registered[type(name) == "table" and name.name or name] = fn end }
  local seen = {}
  t.check(glue.installTradeHandlers(msg, function(kind, summary) seen[#seen + 1] = { kind, summary } end, log) == true, "trade handlers installed")
  t.check(type(registered.onBuy) == "function" and type(registered.onSell) == "function", "onBuy and onSell registered")
  t.check(glue.installTradeHandlers(msg, function() end, log) == true and seen[1] == nil, "second install is a no-op")
  registered.onBuy("onBuy", false, { item = "x", total = 1 })
  t.check(seen[1][1] == "buy" and seen[1][2].total == 1, "onBuy -> kind buy with the summary")
  registered.onSell("onSell", false, { items = {}, total = 2 })
  t.check(seen[2][1] == "sell", "onSell -> kind sell")
  -- iny skript entity neskor zaregistruje onBuy (string forma) a onSell (config, passName = false)
  local foreign = {}
  msg.setHandler("onBuy", function(name, is_local, summary) foreign[#foreign + 1] = { name, is_local, summary.total }; return "theirs" end)
  msg.setHandler({ name = "onSell", passName = false }, function(is_local, summary) foreign[#foreign + 1] = { "noname", summary.total } end)
  msg.setHandler("other", function() return 1 end)
  t.check(type(registered.other) == "function", "other messages pass through to the engine")
  local res = registered.onBuy("onBuy", false, { item = "y", total = 3 })
  t.check(res == "theirs" and foreign[1][1] == "onBuy" and foreign[1][3] == 3 and seen[3][2].total == 3,
    "later foreign onBuy chained (called, its result returned) and ours still runs")
  registered.onSell("onSell", false, { items = {}, total = 4 })
  t.check(foreign[2][1] == "noname" and foreign[2][2] == 4 and seen[4][1] == "sell", "passName = false convention respected")
  msg.setHandler("onBuy", function() error("their bug") end)
  logs = {}
  registered.onBuy("onBuy", false, { total = 5 })
  t.check(seen[5][2].total == 5 and count("chained onBuy handler failed", "error") == 1, "foreign handler error is logged, ours still runs")
  local msg2 = { setHandler = function() end }
  glue.installTradeHandlers(msg2, function() error("ours broke") end, log)
  t.check(glue.installTradeHandlers({}, function() end, log) == false, "without message.setHandler: not installed")
end

-- 10) admin "Dalsi den" na universe hoste + meno v denniku po dalsom dni (end-to-end bez enginu)
do
  local host_mod = require("sb2_universe_host")
  local elog = require("sb2_event_log")
  local emit = require("sb2_event_emit")
  local function newApi()
    local files = {}
    local api = { files = files, flushes = 0 }
    api.get = function(k) return util.deepCopy(files[k]) end
    api.set = function(k, v) files[k] = util.deepCopy(v) end
    api.keys = function() local o = {}; for k in pairs(files) do o[#o + 1] = k end; return o end
    api.flush = function() api.flushes = api.flushes + 1 end
    return api
  end
  local main_api, hist_api = newApi(), newApi()
  local wall = 3000000
  local inner = storage.newModStorageBackend({ api = main_api, marker = false, log = log })
  local ecfg = elog.loadConfig()
  local h = host_mod.new({ inner = inner, backend = storage.newUniverseBackend(inner), ctx = ctx, cfg = hcfg, log = log,
    make_seed = function() return "seedT" end, make_uid = function() return UID end, clock = function() return wall end,
    is_admin_uuid = function(uuids) return type(uuids) == "table" and uuids[1] == "admin-uuid" end,
    make_events = function(uid)
      local backend = storage.newModStorageBackend({ api = hist_api, marker = false, log = log })
      local l = elog.new({ backend = backend, types = elog.loadTypes(), cfg = ecfg, limits = ecfg.own, mode = "own", log = log })
      l:open(uid)
      return emit.new({ log = l, cfg = ecfg, factions = ctx.factions, tfcfg = ctx.tfcfg, food_category = "food" })
    end })
  t.check(h:init() == true and h.state == "running", "universe host running")
  local M = proto.UMSG
  t.check(h:handleMessage(M.register, { station_id = SID, info = { world_coords = { 1, 2, 3 } } }).ok, "station registered")
  local ws = newWorld()
  local function relay()
    local st = h:handleMessage(M.status)
    local hello = agent.handleHello(ws.env, { protocol = 1, uid = st.uid, day = st.day })
    local rh = h:handleMessage(M.relayHello, { reply = hello })
    if not (rh.ok and rh.deliver) then return false end
    local rc = h:handleMessage(M.relayCommit, { station_id = SID, delivery_id = rh.args.delivery.delivery_id,
      reply = agent.handleDeliver(ws.env, rh.args) })
    return rc.ok and rc.committed
  end
  t.check(relay() == true and marketOf(ws) ~= nil, "first delivery bootstraps the station market")
  local day0 = h.core:day()
  local market_day0 = marketOf(ws).day_index
  t.check(market_day0 == day0, "market at the universe day")
  -- hrac kupi 40 konzerv
  local rb40 = agent.handleTrade(ws.env, tradeArgs(mk("buy", "cannedfood", 40, 50, { name = "Gamma", uuid = "u-gamma" })))
  t.check(rb40.ok and rb40.result == "applied", "40 cans bought")
  -- admin "Dalsi den": iba admin
  logs = {}
  local deny = h:handleMessage(M.advanceDay, { uuids = { "someone" } })
  t.check(deny.ok == false and deny.reason == "not_admin" and h.core:day() == day0, "non-admin cannot advance the day")
  t.check(h:handleMessage(M.advanceDay, nil).ok == false, "advanceDay without args refused")
  local flushes = main_api.flushes
  local adv = h:handleMessage(M.advanceDay, { uuids = { "admin-uuid" } })
  t.check(adv.ok == true and adv.day_before == day0 and adv.day == day0 + 1 and h.core:day() == day0 + 1, "admin advances exactly one day")
  t.check(count("[SB2_UNIVERSE] admin advance day " .. day0 .. " -> " .. (day0 + 1), "info") == 1, "advance logged: admin advance day N -> N+1")
  t.check(main_api.flushes > flushes, "state flushed to mod storage after the advanced day")
  t.check(count("day " .. (day0 + 1) .. " (ran 1") == 1, "the same day step ran (host core day log)")
  t.check(h.core.universe.economy_last_day == day0 + 1 and h.core.universe.clock_seconds == (day0 + 1) * ctx.ecfg.tick_realtime_seconds,
    "clock moved to the start of the next day")
  -- ten isty den sa nespusti znova pri beznom update (hodiny su uz na zaciatku dna)
  wall = wall + 1; h:update()
  t.check(h.core:day() == day0 + 1, "regular update does not run the day again")
  local adv2 = h:handleMessage(M.advanceDay, { uuids = { "admin-uuid" } })
  t.check(adv2.ok and adv2.day == day0 + 2, "second click = one more day")
  -- stanica dobehne den pri dalsom doruceni -> dennik market.player_pressure s menom hraca
  t.check(relay() == true and marketOf(ws).day_index == day0 + 2, "next delivery catches the station up")
  t.check(marketOf(ws).items.cannedfood.player_pressure == 0, "daily reset of the player pressure after the day")
  local lr = h:handleMessage(M.eventLog, { limit = 50 })
  local found = nil
  for _, rec in ipairs(lr.records or {}) do
    if rec.t == "market.player_pressure" and rec.p and rec.p.item == "cannedfood" then found = rec end
  end
  t.check(found ~= nil and found.p.player == "Gamma" and found.p.pct >= 10 and found.p.station == SID,
    "event log: market.player_pressure with the player name after the day (got " .. tostring(found and found.p.player) .. ")")
  -- host, ktory nebezi
  h.state = "failed"
  t.check(h:handleMessage(M.advanceDay, { uuids = { "admin-uuid" } }).reason == "host_failed", "failed host refuses advanceDay")
end

-- 11) host core advanceDay mimo behu
do
  local core = require("sb2_host_core")
  local c = core.new({ backend = storage.newUniverseBackend(storage.newMemoryBackend()), ctx = ctx, cfg = hcfg, log = log,
    make_seed = function() return "s" end, make_uid = function() return UID end })
  local b, why = c:advanceDay()
  t.check(b == nil and why == "host_new", "core advanceDay before init refused")
end

t.finish()
