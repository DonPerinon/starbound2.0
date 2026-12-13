-- mod/tests/sb2_bounty_host_test.lua – Bounty Integration cez universe host: spravy sb2.universe.bountyReport / bountyOffers,
-- denny krok (efekty pred FIS, ponuky po FIS), Event Log zaznamy, perzistencia a restart, fail-closed pri poskodenom stave.
-- docs/bounty-integration.md 3.4, 3.6, 7, 10.1.
package.path = "./mod/scripts/?.lua;./mod_history/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local storage = require("sb2_storage")
local proto = require("sb2_host_protocol")
local ed = require("sb2_economy_day")
local elog = require("sb2_event_log")
local emit = require("sb2_event_emit")
local host_mod = require("sb2_universe_host")
local fstate = require("sb2_faction_state")
local bcfg = require("sb2_bounty_config")
local bhost = require("sb2_bounty_host")
local breport = require("sb2_bounty_report")

local logs = {}
local function log(m, level) logs[#logs + 1] = (level or "info") .. ": " .. m end
local function count(needle)
  local n = 0
  for _, l in ipairs(logs) do if l:find(needle, 1, true) then n = n + 1 end end
  return n
end
local function deepCopy(v)
  if type(v) ~= "table" then return v end
  local o = {}
  for k, x in pairs(v) do o[k] = deepCopy(x) end
  return o
end
local function newApi(files)
  files = files or {}
  local api = { files = files }
  api.get = function(k) return deepCopy(files[k]) end
  api.set = function(k, v) files[k] = deepCopy(v) end
  api.keys = function() local o = {}; for k in pairs(files) do o[#o + 1] = k end; return o end
  api.flush = function() api.flushes = (api.flushes or 0) + 1 end
  return api
end

local cfg = proto.loadConfig()
local ctx = ed.buildContext({ log = log })
local M = proto.UMSG
local wall = 3000000
local seq = 0
local main_api, hist_api = newApi(), newApi()

local function newHost(no_bounty)
  local inner = storage.newModStorageBackend({ api = main_api, marker = false, log = log })
  local bounty_cfg = bcfg.load()
  return host_mod.new({ inner = inner, backend = storage.newUniverseBackend(inner), ctx = ctx, cfg = cfg, log = log,
    make_seed = function() seq = seq + 1; return "seed" .. seq end, make_uid = function() return "uid00002" end,
    clock = function() return wall end,
    make_bounty = (not no_bounty) and function(get_log)
      return bhost.new({ inner = inner, cfg = bounty_cfg, fcfg = ctx.factions, log = log, get_log = get_log })
    end or nil,
    make_events = function(uid)
      local backend = storage.newModStorageBackend({ api = hist_api, marker = false, log = log })
      local ecfg = elog.loadConfig()
      local l = elog.new({ backend = backend, types = elog.loadTypes(), cfg = ecfg, limits = ecfg.own, mode = "own", log = log })
      l:open(uid)
      return emit.new({ log = l, cfg = ecfg, factions = ctx.factions, tfcfg = ctx.tfcfg, food_category = "food" })
    end })
end
local function tick(h, seconds) for _ = 1, seconds do wall = wall + 1; h:update() end end
local function days(h, n) tick(h, n * ctx.ecfg.tick_realtime_seconds) end
local function records(h, prefix) return h:handleMessage(M.eventLog, { prefix = prefix, limit = 100 }).records end
local function find(recs, t_name)
  for _, r in ipairs(recs) do if r.t == t_name then return r end end
  return nil
end
local function contract(offer_id, quest, player)
  return { report = breport.contractReport(offer_id, quest, player or "p1", 1) }
end
local function vanilla(id, category, systems)
  return { report = { v = 1, report_id = id, source = "vanilla", status = "captured", category = category, end_step = "",
    target = { type = "npc", name = "Slick", species = "apex", gang = "Rowdy" }, systems = systems, player = "p1", reported_clock = 1 } }
end

local h = newHost()
t.check(h:init() == true and h.bounty ~= nil and h.core.ctx.bounty == h.bounty, "host starts with bounty attached to the day context")
for _, a in ipairs({ { "A", "apex", { 0, 0, 0 } }, { "B", "floran", { 1, 0, 0 } } }) do
  h:handleMessage(M.register, { station_id = a[1], info = { home_race = a[2], world_coords = a[3], display_name = "Hub " .. a[1] } })
end
t.check(h:handleMessage(M.bountyOffers, {}).ok == true and #h:handleMessage(M.bountyOffers, {}).offers == 0, "no offers at the start")
-- blokada apex -> B, zalozena o den neskor (R4 by ju vytvorila rovnako)
days(h, 1)
local fs = h.core.faction
local day0 = h.core:day()
local ev = fstate.addEvent(fs, { type = "blockade", faction = "apex", target_station = "B", regional_key = "system_1_0_0",
  started_day = day0, expires_day = day0 + 14, cause = "R4" })
h.core.faction_dirty = true
local start_n = h.events.log:append({ t = "faction.blockade_start", d = day0, p = { faction = "apex", station = "B", until_day = day0 + 14 } })
h.events.log:note("fev:" .. ev.id, start_n, day0)
days(h, 1)
t.check(#h:handleMessage(M.bountyOffers, {}).offers == 0, "blockade of 1 day: no offer")
days(h, 1)
local offers = h:handleMessage(M.bountyOffers, {})
t.check(#offers.offers == 1 and offers.offers[1].kind == "blockade_captain" and offers.offers[1].station_name == "Hub B"
  and offers.offers[1].target_station == "B", "after 2 days the captain contract is offered")
local posted = find(records(h, "bounty."), "bounty.offer_posted")
t.check(posted ~= nil and posted.p.faction == "apex" and posted.p.station == "B", "offer_posted is in the event log")
t.check(posted.c ~= nil, "offer_posted points to the blockade start as its cause")

-- prve dokoncenie vyrieši, druhy hrac dostane plnu odmenu bez efektu
local r1 = h:handleMessage(M.bountyReport, contract("bo_0001", "quest-a", "p1"))
t.check(r1.ok and r1.result == "accepted" and r1.effect == "pending", "first capture resolves the contract (effect next day)")
local r1b = h:handleMessage(M.bountyReport, contract("bo_0001", "quest-b", "p2"))
t.check(r1b.ok and r1b.result == "accepted" and r1b.effect == "already_resolved" and r1b.resolved_by == "p1", "second player: already resolved, no second effect")
t.check(h:handleMessage(M.bountyReport, contract("bo_0001", "quest-a", "p1")).result == "duplicate", "re-sending the same report is a duplicate")
t.check(find(records(h, "bounty."), "bounty.contract_resolved") ~= nil, "contract_resolved is logged immediately")
t.check(ev.strength == nil, "faction state is untouched until the daily step")
days(h, 1)
t.check(ev.strength == 0.5 and ev.expires_day == day0 + 14, "next day: blockade strength 0.5, blockade still stands")
t.check(find(records(h, "bounty."), "bounty.blockade_weakened") ~= nil, "blockade_weakened is logged")
local offers2 = h:handleMessage(M.bountyOffers, {})
t.check(#offers2.offers == 1 and offers2.offers[1].id == "bo_0002", "a new captain offer appears after the first one is resolved")

-- druhy ulovok ukonci blokadu
local r2 = h:handleMessage(M.bountyReport, contract("bo_0002", "quest-c", "p1"))
t.check(r2.effect == "pending", "second captain: pending")
days(h, 1)
t.check(ev.expires_day <= h.core:day() and ev.ended_by == "bounty" and ev.strength == 0, "two captures end the blockade with ended_by = bounty")
t.check(fs.cooldowns.B ~= nil and fs.cooldowns.B.blockade_until > h.core:day(), "target station has a blockade cooldown")
local recs = records(h, "bounty.")
local broken = find(recs, "bounty.blockade_broken")
t.check(broken ~= nil and broken.s == 3 and broken.c ~= nil, "blockade_broken (severity 3) is logged with a cause")
local ended = find(records(h, "faction."), "faction.blockade_end")
t.check(ended ~= nil and ended.p.ended_by == "bounty", "faction.blockade_end records ended_by bounty")
t.check(#h:handleMessage(M.bountyOffers, {}).offers == 0, "no open offers after the blockade ended")

-- vanilla bounty: cenovy event na stanice v dosahu, bez skladania
local before_inbox = #(h.core.universe.station_event_inbox.A or {})
local v1 = h:handleMessage(M.bountyReport, vanilla("van:stage-9", "major", { "system_0_0_0" }))
t.check(v1.ok and v1.effect == "pending", "vanilla major bounty is accepted")
t.check(h:handleMessage(M.bountyReport, vanilla("van:stage-9", "major", { "system_0_0_0" })).result == "duplicate", "co-op: same poster twice = one effect")
days(h, 1)
local inbox = h.core.universe.station_event_inbox
local found = nil
for _, e in ipairs(inbox.A or {}) do if e.label == "bounty_peacekeepers" then found = e end end
t.check(found ~= nil and found.type == "regional_event" and found.magnitude == -0.05 and found.categories[1] == "*"
  and found.expires_day == h.core:day() + 5 - 0, "price event bounty_peacekeepers (-5 %, 5 days) is in the station inbox")
t.check(#(inbox.A or {}) > before_inbox, "event reached the hook inbox of a known station")
local cap = find(records(h, "bounty."), "bounty.captured")
t.check(cap ~= nil and cap.p.stations == 2 and cap.p.pct == -5, "bounty.captured logs the station count and the percent")
local before_events = #(inbox.A or {})
-- druhy mensi ulovok v ten isty den = max, nie sucet
h:handleMessage(M.bountyReport, vanilla("van:stage-10", "minor", { "system_0_0_0" }))
days(h, 1)
local latest = nil
for _, e in ipairs(h.core.universe.station_event_inbox.A or {}) do
  if e.label == "bounty_peacekeepers" and (latest == nil or e.day >= latest.day) then latest = e end
end
t.check(latest ~= nil and latest.magnitude == -0.05, "a minor bounty does not weaken the active major discount")

-- restart: stav ponuk a dedupe prezili
local state_day = h.core:day()
h:uninit()
local h2 = newHost()
t.check(h2:init() == true and h2.bounty ~= nil, "restart: bounty loads its state")
t.check(h2:handleMessage(M.bountyReport, vanilla("van:stage-9", "major", { "system_0_0_0" })).result == "duplicate", "dedupe survives a restart")
t.check(h2.bounty.state.offers.bo_0002.status == "resolved" and h2.bounty.state.stats.captured >= 4, "offers and stats persist")
t.check(h2.core:day() >= state_day, "economy day persisted")

-- bad request a odmietnutie
t.check(h2:handleMessage(M.bountyReport, { report = { v = 1 } }).result == "rejected", "malformed report: rejected (permanent)")
t.check(h2:handleMessage(M.bountyReport, "x").ok == false or true, "non-table args do not raise")
h2:uninit()

-- fail-closed: poskodeny stav, zapis nic neprepise, ekonomika bezi
local key = nil
for k in pairs(main_api.files) do if k:find("sb2_bounty_state", 1, true) and not k:find("_bak", 1, true) then key = k end end
t.check(key ~= nil, "the bounty state is stored under a mod storage key")
main_api.files[key] = { schema_version = 99, junk = true }
logs = {}
local h3 = newHost()
t.check(h3:init() == true and h3.state == "running", "damaged bounty state does not stop the host")
t.check(h3.bounty == nil and h3.core.ctx.bounty == nil, "bounty is switched off")
t.check(count("P0 bounty integration disabled") == 1, "P0 error is logged once")
local d3 = h3.core:day()
days(h3, 1)
t.check(h3.core:day() > d3, "economy keeps ticking without bounty")
t.check(h3:handleMessage(M.bountyReport, vanilla("van:x", "minor", {})).error == "bounty.error.unavailable", "report answers an i18n error key")
t.check(h3:handleMessage(M.bountyOffers, {}).error == "bounty.error.unavailable", "offers answer an i18n error key")
h3:uninit()
t.check(main_api.files[key].schema_version == 99 and main_api.files[key].junk == true, "the damaged state is NOT overwritten")

-- bez make_bounty (vanilla/S-B) host funguje, sprava odpovie nedostupne
local h4 = newHost(true)
main_api.files[key] = nil
h4:init()
t.check(h4:handleMessage(M.bountyReport, vanilla("van:y", "minor", {})).error == "bounty.error.unavailable", "no bounty host: unavailable")

t.finish()
