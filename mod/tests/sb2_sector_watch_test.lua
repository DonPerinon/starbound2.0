-- mod/tests/sb2_sector_watch_test.lua – radio pri vstupe do sektora (docs/named-sectors.md 17.1 bod 14).
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local sb2_sector_watch = require("sb2_sector_watch")
local sb2_sector_client = require("sb2_sector_client")
local sb2_sector_config = require("sb2_sector_config")
local sb2_sectors = require("sb2_sectors")
local sb2_i18n = require("sb2_i18n")
local t = require("sb2_test_harness")
local check = t.check

local cfg = sb2_sector_config.load()
local names = sb2_sector_config.loadNames()

local props, now = {}, 0
local watch = sb2_sector_watch.new({ cfg = cfg.radio, get_property = function(k) return props[k] end,
  set_property = function(k, v) props[k] = v end, clock = function() return now end })
local function visit(id, row, wait)
  watch:enter(id)
  now = now + (wait or 40)
  if watch:ready() == nil then return "not ready" end
  return watch:decide(row)
end
local row = { t = "core|apex", o = "apex" }
check(visit("sc_1_1", row) == "enter", "14: first visit of a sector is announced")
check(watch:enter("sc_1_1") == false, "14: staying in the sector is silent")
check(visit("sc_2_1", row) == "enter", "14: next new sector")
check(visit("sc_1_1", row) == nil, "14: return within 20 minutes without change is silent")
check(visit("sc_2_1", { t = "front|apex", o = "apex" }) == "enter", "14: changed title is announced")
now = now + 21 * 60
check(visit("sc_1_1", row) == "enter", "14: after repeat_minutes it is announced again")
-- rychle preskakovanie: iba posledny
local said = {}
now = now + 100
for i = 1, 5 do
  watch:enter("sc_" .. i .. "_9")
  now = now + 2
  if watch:ready() then said[#said + 1] = watch:ready(); watch:decide(row) end
end
now = now + 40
if watch:ready() then said[#said + 1] = watch:ready(); watch:decide(row) end
check(#said == 1 and said[1] == "sc_5_9", "14: five sectors in ten seconds announce only the last one")
-- zmena vlastnika pocas pritomnosti
now = now + 40
local what, from = watch:present({ t = "core|floran", o = "floran" })
check(what == "owner" and from == "apex", "14: owner change while present")
check(watch:present({ t = "core|floran", o = "floran" }) == nil, "14: only once")
props[sb2_sector_watch.ENABLED_PROPERTY] = false
now = now + 40
check(visit("sc_7_7", row) == nil, "14: switched off = silent")
for i = 1, 80 do visit("sc_" .. i .. "_3", row) end
check(#props[sb2_sector_watch.SEEN_PROPERTY] == sb2_sector_watch.SEEN_MAX, "14: memory is a ring of 50")

-- pamat v nastennom case: navrat po restarte hry (cas relacie znova od 0) sa riadi repeat_minutes
do
  local store, session, wall = {}, 0, 1700000000
  local function fresh()
    session = 0
    return sb2_sector_watch.new({ cfg = cfg.radio, get_property = function(k) return store[k] end,
      set_property = function(k, v) store[k] = v end, clock = function() return session end,
      now = function() return wall end })
  end
  local function go(w, id, r)
    w:enter(id)
    session, wall = session + 40, wall + 40
    if w:ready() == nil then return "not ready" end
    return w:decide(r)
  end
  local w = fresh()
  for i = 1, 30 do session, wall = session + 60, wall + 60 end  -- dlha relacia
  check(go(w, "sc_4_4", row) == "enter", "14b: first visit announced")
  wall = wall + 5 * 60
  w = fresh()  -- restart: relacia od 0, pamat ostala v property
  check(go(w, "sc_4_4", row) == nil, "14b: return 5 min after a restart is silent (wall clock)")
  wall = wall + 21 * 60
  w = fresh()
  check(go(w, "sc_4_4", row) == "enter", "14b: return after repeat_minutes across a restart is announced")
  store[sb2_sector_watch.SEEN_PROPERTY] = { { id = "sc_5_5", title = row.t, owner = row.o, t = 999999 } }
  w = fresh()
  check(go(w, "sc_5_5", row) == "enter", "14b: old entry with session time only is treated as expired")
  local list = store[sb2_sector_watch.SEEN_PROPERTY]
  check(list[#list].ts == wall and list[#list].t == nil, "14b: the entry is rewritten with wall time")
  store[sb2_sector_watch.SEEN_PROPERTY] = { { id = "sc_6_6", title = row.t, owner = row.o, ts = wall + 3600 } }
  w = fresh()
  check(go(w, "sc_6_6", row) == "enter", "14b: entry from the future (clock changed) is expired")
  local c2 = {}
  for k, v in pairs(cfg.radio) do c2[k] = v end
  c2.enabled_default = false
  local w2 = sb2_sector_watch.new({ cfg = c2, get_property = function() return nil end, set_property = function() end,
    clock = function() return 0 end })
  check(w2:enabled() == false, "14b: radio.enabled_default = false is honoured without the property")
end

-- cely klient: geometria zo zrkadla, sectorEnter, radio
do
  local G = sb2_sectors.newGeometry("client", cfg.geometry)
  local mirror = {}
  local sent, radio, system = {}, {}, { 10, 20, 0 }
  local store = {}
  local client = sb2_sector_client.new({ cfg = cfg, names = names, log = function() end,
    mirror_entry = function(k) return mirror[k] end, system = function() return system end,
    request = function(msg, args)
      sent[#sent + 1] = { msg = msg, args = args }
      return { finished = function() return true end, succeeded = function() return true end,
        result = function() return { ok = true, discovered = true, sector_id = args.sector_id, name = "Kesova" } end }
    end,
    radio = function(p) radio[#radio + 1] = p end,
    T = function(k, ...) sb2_i18n.load("en"); return sb2_i18n.t(k, ...) end,
    get_property = function(k) return store[k] end, set_property = function(k, v) store[k] = v end,
    player_name = function() return "Ann" end })
  for _ = 1, 10 do client:step(1) end
  check(#sent == 0 and #radio == 0, "client without m.sg computes nothing")
  mirror.m = { sg = { v = G.v, s = G.seed, c = G.cell, mg = G.margin, cs = G.culture_scale } }
  for _ = 1, 10 do client:step(1) end
  check(#sent == 1 and sent[1].msg == "sb2.universe.sectorEnter"
    and sent[1].args.sector_id == sb2_sectors.sectorOf(G, 10, 20), "client reports the sector once")
  check(#radio == 1 and radio[1].text:find("New sector: Kesova", 1, true) ~= nil
    and radio[1].text:find("unexplored", 1, true) ~= nil, "discovery of an unexplored sector on the radio")
  system = { 1000, 20, 0 }
  for _ = 1, 60 do client:step(1) end
  check(#sent == 2 and #radio == 2, "flying on announces the next sector")
end

t.finish()
