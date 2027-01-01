-- mod/tests/sb2_diag_test.lua – diagnostika `/sb2` (docs/diagnostics.md): parse a smerovanie (sb2_diag, sb2_commands),
-- formatovanie status / station / price / trades, world skript (sb2_world_diag) nad market stavom, universe host
-- (sprava sb2.universe.diag: status, day, export kroniky cez write_export) a texty v en/sk/cs.
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local util = require("sb2_util")
local sb2_config = require("sb2_config")
local diag = require("sb2_diag")
local i18n = require("sb2_i18n")
local proto = require("sb2_host_protocol")
local storage = require("sb2_storage")
local agent = require("sb2_station_agent")
local tr = require("sb2_trade_report")
local ed = require("sb2_economy_day")
local ms = require("sb2_market_state")
local wdiag = require("sb2_world_diag")
local commands = require("sb2_commands")

local logs = {}
local function log(m, level) logs[#logs + 1] = (level or "info") .. ": " .. m end
local function has(text, needle) return type(text) == "string" and text:find(needle, 1, true) ~= nil end

i18n.reset()
i18n.load("en")
local T = i18n.t
local hcfg = proto.loadConfig()
local tcfg = tr.loadConfig()
local ctx = ed.buildContext({ log = log })

-- 1) parse
local p = diag.parse({})
t.check(p.sub == "help", "empty /sb2 -> help")
p = diag.parse({ "STATUS" })
t.check(p.sub == "status", "subcommand is case-insensitive")
local np, e1, a1 = diag.parse({ "frobnicate" })
t.check(np == nil and e1 == "diag.error.unknownSub" and a1 == "frobnicate", "unknown subcommand -> i18n error with the token")
np, e1 = diag.parse({ "price" })
t.check(np == nil and e1 == "diag.error.needItem", "price without item -> usage error")
p = diag.parse({ "price", "cannedfood" })
t.check(p.sub == "price" and p.item == "cannedfood", "price <item>")
np, e1 = diag.parse({ "price", string.rep("x", 200) })
t.check(np == nil and e1 == "diag.error.badItem", "overlong item name refused")
p = diag.parse({ "trades" })
t.check(p.n == diag.DEFAULT_TRADES, "trades default N")
p = diag.parse({ "trades", "999" })
t.check(p.n == diag.MAX_TRADES, "trades N is capped")
for _, bad in ipairs({ "0", "-3", "1.5", "abc" }) do
  np, e1 = diag.parse({ "trades", bad })
  t.check(np == nil and e1 == "diag.error.badCount", "trades N '" .. bad .. "' refused")
end
p = diag.parse({ "lang", "SK" })
t.check(p.sub == "lang" and p.lang == "sk", "lang argument lowercased")
t.check(diag.ROUTE.status == "universe" and diag.ROUTE.station == "world" and diag.ROUTE.help == "local", "routes")
t.check(diag.ADMIN.day and diag.ADMIN.export and not diag.ADMIN.status, "admin subcommands")

-- 2) help
local h_user, h_admin = diag.help(T, false), diag.help(T, true)
t.check(has(h_user, "/sb2 status") and has(h_user, "/sb2 price") and not has(h_user, "/sb2 day"), "user help hides admin commands")
t.check(has(h_admin, "/sb2 day") and has(h_admin, "/sb2 export"), "admin help lists day and export")

-- 3) status
local st = diag.status({ host_state = "running", day = 12, backend = "mod_storage", uid = "ab12", stations = 7, clients = 2,
  storage = { bytes = 320 * 1024, hard = 4194304 }, events = { state = "ok", mode = "own", count = 140, bytes = 86000 } }, T)
t.check(has(st, "universe host: running") and has(st, "economy day 12") and has(st, "backend mod_storage"), "status: host, day, backend")
t.check(has(st, "stations: 7") and has(st, "320 KB / 4096 KB (8 %)"), "status: stations and storage KB / 4096")
t.check(has(st, "event log: 140 records (own storage, 84 KB)"), "status: event log size")
local st2 = diag.status({ host_state = "awaiting" }, T)
t.check(has(st2, "awaiting") and has(st2, "usage unknown") and has(st2, "not attached"), "status without state shows what is missing")
local st3 = diag.status({ host_state = "running", events = { state = "disabled", reason = "damaged manifest" } }, T)
t.check(has(st3, "disabled (disabled: damaged manifest)"), "disabled event log with reason")

-- 4) market stav na svete stanice (rovnake kluce ako agent a merchant glue)
local UID = "uid00001"
local WID = "CelestialWorld:1:2:3:4"
local SID = "CelestialWorld_1_2_3_4"
local props = storage.newMemoryBackend()
local prices = { cannedfood = 20, carrot = 5 }
local aenv = { station_id = SID, backend = props, ctx = ctx, hcfg = hcfg, log = log, trade_cfg = tcfg,
  base_price = function(n) return prices[n] or 20 end }
local state0 = agent.newStationState(aenv, 3)
storage.saveState(props, storage.marketKey(SID, UID), state0)
local function report(kind, item, n, seq, who)
  local summary = kind == "buy" and { item = { name = item, count = n }, total = n * 20 }
    or { items = { { name = item, count = n } }, total = n * 4 }
  summary.player = who
  return (tr.build(kind, summary, { world_id = WID, entity_id = 7, seq = seq, station_id = SID, at = 1,
    tracked = function(x) return ctx.tags.item_overrides[x] ~= nil end, unit_price = function(x) return prices[x] end }))
end
local function trade(r) return agent.handleTrade(aenv, { protocol = hcfg.protocol_version, uid = UID, report = r }) end
t.check(trade(report("buy", "cannedfood", 60, 1, { name = "Gamma", uuid = "u-gamma" })).result == "applied", "fixture: buy applied")
t.check(trade(report("sell", "carrot", 100, 2, { name = "Gamma", uuid = "u-gamma" })).result == "applied", "fixture: sell applied")
local cap = tcfg.max_units_per_player_item_day
for seq = 3, 4 do trade(report("buy", "cannedfood", tcfg.max_units_per_line, seq, { name = "Gamma", uuid = "u-gamma" })) end

local world_props = { [hcfg.agent_uid_property] = UID }
local wenv = { hcfg = hcfg, ecfg = ctx.ecfg, trade_cfg = tcfg, log = log,
  get_property = function(k) if world_props[k] ~= nil then return world_props[k] end return props.load(k) end,
  world_id = function() return WID end }

local s_station = wdiag.handle(wenv, { sub = "station", lang = "en" })
t.check(has(s_station, "Station " .. SID .. ":") and has(s_station, "market day 3"), "station: id and market day")
t.check(has(s_station, "price changes against base") and has(s_station, "cannedfood:") and has(s_station, "carrot:"),
  "station: top changes list both traded items")
t.check(has(s_station, "Player pressure (Gamma)"), "station: reasons name the pressing player")
local first_c, first_k = s_station:find("cannedfood:", 1, true), s_station:find("carrot:", 1, true)
t.check(first_c ~= nil and first_k ~= nil, "station: both lines present for ordering check")

-- chain reasons show display names (the same resolver as the terminal)
local crow = { item = "titaniumbar", final = 70, base = 60, delta_pct = 2,
  top_reasons = { { label = "chain", delta_pct = 12, chain = { input = "titaniumore", pct = 20 } } } }
local function iname(id) return id == "titaniumore" and "Titanium Ore" or id end
local T = require("sb2_i18n").t
local cstate = { station_id = SID, day_index = 3, last_recompute_day = 3 }
local c_price = diag.price(cstate, { crow }, "titaniumbar", T, {}, {}, iname)
t.check(has(c_price, "Titanium Ore") and not has(c_price, "titaniumore"), "price: chain reason uses the display name")
local c_station = diag.station(cstate, { crow }, T, {}, {}, iname)
t.check(has(c_station, "Titanium Ore") and not has(c_station, "titaniumore"), "station: chain reason uses the display name")

local rows = ms.breakdownRows(props.load(storage.marketKey(SID, UID)), ctx.ecfg)
local top = diag.topChanges(rows, 5)
t.check(#top >= 2 and #top <= 5, "topChanges returns at most 5 changed rows")
local ordered = true
for i = 2, #top do
  local a = math.abs((top[i - 1].final - top[i - 1].base) / top[i - 1].base)
  local b = math.abs((top[i].final - top[i].base) / top[i].base)
  if b > a + 1e-9 then ordered = false end
end
t.check(ordered, "topChanges ordered by |change vs base|")

local s_price = wdiag.handle(wenv, { sub = "price", item = "cannedfood", lang = "en" })
t.check(has(s_price, "Price of cannedfood on " .. SID) and has(s_price, "base 20") and has(s_price, "factors: local"),
  "price: base, reasons and factors")
local s_unknown = wdiag.handle(wenv, { sub = "price", item = "nosuchitem", lang = "en" })
t.check(has(s_unknown, "nosuchitem is not on the market"), "price: untracked item says so")

local s_trades = wdiag.handle(wenv, { sub = "trades", n = 2, lang = "en" })
t.check(has(s_trades, "last 2 of 4 remembered reports") and has(s_trades, WID .. ":7:4") and has(s_trades, WID .. ":7:3")
  and not has(s_trades, WID .. ":7:2"),
  "trades: newest N report ids")
t.check(has(s_trades, "u-gamma|cannedfood: " .. cap .. "/" .. cap .. " (cap reached)"), "trades: daily cap per player and item")
t.check(has(s_trades, "u-gamma|carrot: 100/" .. cap), "trades: sell counted too")

-- svety bez stanice / stavu
local s_no = wdiag.handle({ hcfg = hcfg, ecfg = ctx.ecfg, get_property = function() return nil end, world_id = function() return WID end },
  { sub = "station", lang = "en" })
t.check(has(s_no, "No economy station on this world"), "world without agent uid")
local s_ns = wdiag.handle({ hcfg = hcfg, ecfg = ctx.ecfg, world_id = function() return "CelestialWorld:9:9:9:9" end,
  get_property = function(k) return world_props[k] end }, { sub = "station", lang = "en" })
t.check(has(s_ns, "has no market state yet"), "world with uid but no market state")
local broken = util.deepCopy(props.load(storage.marketKey(SID, UID))); broken.items = "x"
local s_bad = wdiag.handle({ hcfg = hcfg, ecfg = ctx.ecfg, world_id = function() return WID end,
  get_property = function(k) if k == hcfg.agent_uid_property then return UID end return broken end }, { sub = "station", lang = "en" })
t.check(has(s_bad, "is damaged"), "damaged market state is reported, not hidden")
logs = {}
local s_err = wdiag.handle({ hcfg = hcfg, ecfg = ctx.ecfg, world_id = function() error("boom") end, log = log,
  get_property = function(k) return world_props[k] end }, { sub = "station", lang = "en" })
t.check(has(s_err, "Reading the station failed") and #logs == 1 and has(logs[1], "boom"), "engine error -> short reply + error log")
local s_sk = wdiag.handle(wenv, { sub = "station", lang = "sk" })
t.check(has(s_sk, "Stanica " .. SID), "world reply in the requested language")
i18n.load("en")

-- 5) export: zbieranie zaznamov po strankach a text
local fake = {}
for n = 1, 23 do fake[n] = { n = n, d = math.floor(n / 5), t = (n % 2 == 0) and "market.price_spike" or "faction.war_declared", s = 1,
  p = {}, c = n > 2 and { n - 1, n - 2 } or nil } end
local calls = 0
local function query(f)
  calls = calls + 1
  local out = {}
  for n = 23, 1, -1 do
    if (f.before == nil or n < f.before) and #out < f.limit then out[#out + 1] = util.deepCopy(fake[n]) end
  end
  return out, { damaged = 0, truncated = #out == f.limit }
end
local all, info = diag.collectRecords(query, 5, 100)
t.check(#all == 23 and calls == 5 and info.truncated == false, "collectRecords pages through the whole log (" .. calls .. " pages)")
local seen = {}
for i = 1, #all do seen[all[i].n] = (seen[all[i].n] or 0) + 1 end
local unique = true
for n = 1, 23 do if seen[n] ~= 1 then unique = false end end
t.check(unique, "every record exactly once")
local _, info2 = diag.collectRecords(query, 5, 2)
t.check(info2.truncated == true, "page limit marks the export as truncated")

local text = diag.exportText(all, { uid = "ab12", log_uid = "L1", day = 4, lang = "en", damaged = 0 }, T)
local lines = {}
for line in text:gmatch("([^\n]*)\n") do lines[#lines + 1] = line end
t.check(#lines == 25 and lines[1]:sub(1, 2) == "# " and has(lines[2], "universe ab12 | log L1 | day 4 | 23 records | language en"),
  "export header + one line per record")
t.check(lines[3]:sub(1, 3) == "#1 " and lines[25]:sub(1, 4) == "#23 ", "records in chronological order")
t.check(has(lines[25], "#23 | day 4 | ") and has(lines[25], "| causes: #22, #21"), "line has number, day, category, text, causes")
t.check(has(lines[3], "| FACTIONS |") and has(lines[4], "| MARKET |"), "category from the record type")
t.check(not has(diag.exportLine({ n = 1, d = 1, t = "x.y", p = { a = "line\nbreak" } }, T), "\n"), "line breaks inside a record are flattened")
local inc = diag.exportText({}, { uid = "u", day = 1, damaged = 2 }, T)
t.check(has(inc, "incomplete: 2 damaged"), "damaged segments are announced in the header")
t.check(diag.exportName("AB-12", 7) == "chronicle_ab12_day7" and diag.exportName(nil, nil) == "chronicle_universe_day0", "export name")
t.check(has(diag.exportReply("C:/sb/storage/sb2_exports/x.txt", nil, 5, T), "Exported 5 records to C:/sb/storage/sb2_exports/x.txt"),
  "export reply with path")
t.check(has(diag.exportReply(nil, "too big", 5, T), "Export failed: too big"), "export reply with error")

-- 6) sb2_commands: smerovanie, admin, jazyk
do
  commands.reset()
  local sent = {}
  local env = {
    is_admin = function(cid) return cid == 1 end,
    uuid = function(cid) return "uuid-" .. cid end,
    client_world = function(cid) if cid == 3 then return "" end return WID end,
    send_universe = function(name, payload) sent[#sent + 1] = { to = "universe", name = name, payload = payload }; return "PROMISE_U" end,
    send_world = function(wid, name, payload) sent[#sent + 1] = { to = wid, name = name, payload = payload }; return "PROMISE_W" end,
  }
  t.check(has(commands.handle(env, 2, {}), "/sb2 status") and #sent == 0, "help answered locally")
  t.check(commands.handle(env, 2, { "status" }) == "PROMISE_U" and sent[1].name == "sb2.universe.diag"
    and sent[1].payload.sub == "status" and sent[1].payload.admin == false, "status -> local universe message, promise returned")
  t.check(has(commands.handle(env, 2, { "day" }), "Only an admin") and #sent == 1, "non-admin day refused before any message")
  t.check(commands.handle(env, 1, { "export" }) == "PROMISE_U" and sent[2].payload.admin == true, "admin export -> universe with admin flag")
  t.check(commands.handle(env, 2, { "price", "carrot" }) == "PROMISE_W" and sent[3].to == WID and sent[3].name == "sb2.world.diag"
    and sent[3].payload.item == "carrot", "price -> world message to the player's world")
  t.check(has(commands.handle(env, 3, { "station" }), "not in a world"), "no world -> local reply")
  t.check(has(commands.handle(env, 2, { "lang", "xx" }), "en|sk|cs"), "unsupported language -> usage")
  t.check(has(commands.handle(env, 2, { "lang", "cs" }), "česky"), "language set for this player")
  commands.handle(env, 2, { "trades", "3" })
  t.check(sent[4].payload.lang == "cs" and sent[4].payload.n == 3, "player's language travels with the request")
  commands.handle(env, 1, { "status" })
  t.check(sent[5].payload.lang == "en", "other players keep the default language")
  t.check(has(commands.handle(env, 2, { "nope" }), "Neznámý příkaz"), "errors in the player's language")
  env.name = function(cid) return "Nick" .. cid end
  commands.handle(env, 2, { "power", "tariff", "5" })
  t.check(sent[6].payload.sub == "power" and sent[6].payload.name == "Nick2" and sent[6].payload.uuid == "uuid-2",
    "/sb2 power carries the player's name for the power journal")
  env.name = nil
  -- zretazenie s inym `command` (OpenStarbound servercommands / iny mod)
  t.check(type(command) == "function", "global command hook installed")
  commands.reset()
  i18n.load("en")
end

-- 7) universe host: sprava sb2.universe.diag
do
  local host_mod = require("sb2_universe_host")
  local elog = require("sb2_event_log")
  local emit = require("sb2_event_emit")
  local function newApi()
    local files = {}
    local api = { files = files }
    api.get = function(k) return util.deepCopy(files[k]) end
    api.set = function(k, v) files[k] = util.deepCopy(v) end
    api.keys = function() local o = {}; for k in pairs(files) do o[#o + 1] = k end; return o end
    api.flush = function() end
    return api
  end
  local exports = {}
  local function newHost(write_export)
    local main_api, hist_api = newApi(), newApi()
    local inner = storage.newModStorageBackend({ api = main_api, marker = false, log = log })
    local ecfg = elog.loadConfig()
    return host_mod.new({ inner = inner, backend = storage.newUniverseBackend(inner), ctx = ctx, cfg = hcfg, log = log,
      make_seed = function() return "seedD" end, make_uid = function() return "uidd0001" end, clock = function() return 5000000 end,
      is_admin_uuid = function() return false end, write_export = write_export,
      make_events = function(uid)
        local backend = storage.newModStorageBackend({ api = hist_api, marker = false, log = log })
        local l = elog.new({ backend = backend, types = elog.loadTypes(), cfg = ecfg, limits = ecfg.own, mode = "own", log = log })
        l:open(uid)
        return emit.new({ log = l, cfg = ecfg, factions = ctx.factions, tfcfg = ctx.tfcfg, food_category = "food" })
      end })
  end
  local h = newHost(function(name, text) exports[#exports + 1] = { name = name, text = text }; return "C:/sb/storage/sb2_exports/" .. name .. ".txt" end)
  t.check(h:init() and h.state == "running", "host running")
  h:handleMessage(proto.UMSG.register, { station_id = "st_alpha", info = { home_race = "human", world_coords = { 1, 1, 1 } } })
  h:handleMessage(proto.UMSG.register, { station_id = "st_beta", info = { home_race = "apex", world_coords = { 2, 1, 1 } } })
  local s = h:diag({ sub = "status", lang = "en" })
  t.check(has(s, "universe host: running") and has(s, "stations: 2") and has(s, "KB / 4096 KB") and has(s, "event log: 2 records (own"),
    "status from the live host")
  local day0 = h.core:day()
  t.check(has(h:diag({ sub = "day", lang = "en", admin = false }), "Only an admin") and h.core:day() == day0, "day without admin flag refused")
  local d = h:diag({ sub = "day", lang = "en", admin = true })
  t.check(has(d, "Economy day " .. day0 .. " -> " .. (day0 + 1)) and h.core:day() == day0 + 1, "admin day advances one day")
  t.check(h:advanceDay({ uuids = { "x" } }).reason == "not_admin", "terminal advanceDay still checks the uuid")
  t.check(has(h:diag({ sub = "export", lang = "en", admin = false }), "Only an admin") and #exports == 0, "export without admin refused")
  local ex = h:diag({ sub = "export", lang = "en", admin = true })
  local n_records = h.events.log:count()
  t.check(#exports == 1 and exports[1].name == "chronicle_uidd0001_day" .. h.core:day(), "export written once with the chronicle name")
  t.check(has(ex, "Exported " .. n_records .. " records to C:/sb/storage/sb2_exports/"), "export reply names count and path")
  t.check(has(exports[1].text, "# Starbound 2.0 chronicle export") and has(exports[1].text, "st_alpha") and has(exports[1].text, "#1 | day "),
    "export text has header and formatted records")
  local ex_sk = h:diag({ sub = "export", lang = "sk", admin = true })
  t.check(has(ex_sk, "Exportovaných") and has(exports[2].text, "deň "), "export in the requested language")
  local hf = newHost(function() return nil, "export 'x' is 3000000 bytes, the limit is 2097152 bytes" end)
  hf:init()
  t.check(has(hf:diag({ sub = "export", lang = "en", admin = true }), "Export failed: export 'x' is 3000000 bytes"), "engine refusal is shown")
  local hn = newHost(nil)
  hn:init()
  t.check(has(hn:diag({ sub = "export", lang = "en", admin = true }), "cannot write exports"), "engine without writeExport says so")
  t.check(has(h:diag({ sub = "weird", lang = "en" }), "Unknown /sb2 command"), "unknown sub on the host")
  t.check(type(h:diag(nil)) == "string", "nil args still answer a string")
  i18n.load("en")
end

-- 8) texty: vsetky diag kluce v en/sk/cs, rovnaky pocet %-parametrov
do
  local packs = {}
  for _, lang in ipairs({ "en", "sk", "cs" }) do packs[lang] = sb2_config.load("/configs/lang/" .. lang .. ".config").strings end
  local ok, n = true, 0
  for key, text in pairs(packs.en) do
    if key:sub(1, 5) == "diag." then
      n = n + 1
      local _, c_en = text:gsub("%%[sd]", "")
      for _, lang in ipairs({ "sk", "cs" }) do
        local other = packs[lang][key]
        local _, c = (other or ""):gsub("%%[sd]", "")
        if other == nil or c ~= c_en then ok = false; print("  mismatch " .. lang .. " " .. key) end
      end
    end
  end
  t.check(ok and n > 40, "diag keys present in sk/cs with the same placeholders (" .. n .. " keys)")
end

t.finish()
