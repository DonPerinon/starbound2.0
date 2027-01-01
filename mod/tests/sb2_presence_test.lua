-- mod/tests/sb2_presence_test.lua – obsah C1: stropy a odchod NPC, reakcie na reputaciu, sluzby uradnika,
-- validacia configov, doklady na colnici
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local sb2_config = require("sb2_config")
local sb2_i18n = require("sb2_i18n")
local presence = require("sb2_presence")
local items = require("sb2_content_items")
local desk_mod = require("sb2_presence_desk")
local rules = require("sb2_customs_rules")
local rep = require("sb2_rep_config")

local cfg = presence.validateConfig(sb2_config.load(presence.CONFIG_PATH))
local icfg = items.load()
local rcfg = rep.load()
t.check(presence.loadConfig() ~= nil, "shipped content config enables presence")
local bad = { schema_version = 1 }
t.expectError(function() presence.validateConfig(bad) end, "max_npcs", "broken presence config is rejected")
t.expectError(function() items.validate({ schema_version = 2 }) end, "schema_version", "broken item config is rejected")
for f in pairs(sb2_config.load("/configs/sb2_factions.config").factions) do
  t.check(cfg.factions[f] ~= nil, "presence config covers faction " .. f)
end
t.check(items.validate(icfg) == icfg, "shipped item config is valid")
for id, def in pairs(icfg.items) do
  t.check(icfg.classes[def.class].sellable == false, id .. " cannot be sold")
end

-- spawn: strop, dedupe, vlastnik, zabitie, svet hraca
local world = { props = {}, time = 100, npcs = {}, next = 0, dismissed = {}, built = false, id = "CelestialWorld:1:2:3:4" }
local env = {
  get = function(k) return world.props[k] end, set = function(k, v) world.props[k] = v end,
  now = function() return world.time end, world_id = function() return world.id end,
  alive = function(id, type) return world.npcs[id] == type end,
  dismiss = function(id) world.dismissed[#world.dismissed + 1] = id; world.npcs[id] = nil end,
  position = function() return { 10, 10 } end, player_built = function() return world.built end,
  resolve = function(p) return p end,
  spawn = function(pos, species, npc_type, level, seed, params)
    world.next = world.next + 1
    world.npcs[world.next] = npc_type
    world.species, world.params = species, params
    return world.next
  end,
  level = function() return 2 end, home_race = function(f) return f end, log = function() end,
}
local function count() local n = 0; for _ in pairs(world.npcs) do n = n + 1 end; return n end
local function info(owner) return { owner = owner, tiers = {}, day = 5 } end

t.check(presence.spawn(env, cfg, info("floran")) == 2 and count() == 2, "guard and official spawn near the merchant")
t.check(world.species == "floran" and world.params.scriptConfig.sb2_presence.faction == "floran", "species and faction of the owner")
t.check(presence.spawn(env, cfg, info("floran")) == 0 and count() == 2, "a second opening does not duplicate them")
local added = presence.spawn(env, cfg, info("apex"))
t.check(added == 2 and #world.dismissed == 2 and count() == 2, "owner change dismisses the old NPCs and spawns the new")

local many = { schema_version = 1 }
for k, v in pairs(cfg) do many[k] = v end
many.npc_slots = { foreign_world = { { type = "sb2_faction_guard", count = 9 } } }
world.npcs, world.props = {}, {}
t.check(presence.spawn(env, many, info("apex")) == 4 and count() == 4, "cap of 4 per foreign world")

world.npcs, world.props = {}, {}
presence.spawn(env, cfg, info("apex"))
world.npcs = {}
presence.markKilled(env)
local n, why = presence.spawn(env, cfg, info("apex"))
t.check(n == 0 and why == "cooldown", "a killed guard is not replaced at once")
world.time = world.time + cfg.respawn_cooldown_seconds + 1
t.check(presence.spawn(env, cfg, info("apex")) == 2, "replaced after the cooldown")

world.npcs, world.props = {}, {}
n, why = presence.spawn(env, cfg, info(nil))
t.check(n == 0 and why == "no_owner", "no owner, no NPCs")
world.built = true
n, why = presence.spawn(env, cfg, info("apex"))
t.check(n == 0 and why == "player_built", "nothing spawns next to a player's own build")
world.built, world.id = false, "ClientShipWorld:abc"
n, why = presence.spawn(env, cfg, info("apex"))
t.check(n == 0 and why == "excluded_world", "nothing spawns on a ship")
t.check(presence.stationInfo({}) == nil and presence.stationInfo({ rep_tiers = {}, day_index = 1 }).owner == nil,
  "station info without reputation / owner")

-- utok (otazka 4)
t.check(presence.hostility(cfg, "nemesis", 1, false) == "attack", "singleplayer: guard attacks a nemesis")
t.check(presence.hostility(cfg, "nemesis", 2, false) == "warn", "co-op without F33: warning only")
t.check(presence.hostility(cfg, "nemesis", 2, true) == "attack_one", "co-op with F33: only that player")
t.check(presence.hostility(cfg, "hostile", 1, true) == nil, "hostile is not attacked")

-- agent NPC: pozdrav raz za cooldown, odchod
local function promise(result)
  return { finished = function() return true end, succeeded = function() return true end, result = function() return result end }
end
local a = { props = {}, time = 0, said = {}, sent = {}, left = 0, attacked = 0, calmed = 0, players = { 7 }, tier = "neutral", owner = "floran" }
local aenv = {
  get = function(k) return a.props[k] end, set = function(k, v) a.props[k] = v end, now = function() return a.time end,
  station = function() return { owner = a.owner, tiers = { u7 = a.tier }, day = 1, station_id = "s" } end,
  players = function() return a.players end, player_count = function() return 1 end, uuid = function(id) return "u" .. id end,
  send = function(id, msg, args) a.sent[#a.sent + 1] = args; return promise({ text = "hello " .. args.tier }) end,
  say = function(x) a.said[#a.said + 1] = x end, leave = function() a.left = a.left + 1 end,
  attack = function() a.attacked = a.attacked + 1 end, calm = function() a.calmed = a.calmed + 1 end,
  has_f33 = function() return false end, level = function() return 1 end,
}
local function tick(agent, times) for _ = 1, times do a.time = a.time + 1; agent:update(1) end end
local agent = presence.newAgent(aenv, cfg, "floran", "sb2_faction_guard")
tick(agent, 5)
t.check(#a.sent == 1 and a.said[1] == "hello neutral", "one greeting per player and cooldown")
a.tier = "nemesis"
tick(agent, 2)
t.check(a.attacked > 0, "nemesis in singleplayer is attacked")
a.players = {}
tick(agent, 1)
t.check(a.calmed == 1, "the guard calms down when the nemesis leaves")
tick(agent, cfg.idle_despawn_seconds + 1)
t.check(a.left == 1, "leaves once without players")
a.players, a.owner, a.left = { 7 }, "apex", 0
local agent2 = presence.newAgent(aenv, cfg, "floran", "sb2_faction_guard")
tick(agent2, 1)
t.check(a.left == 1, "leaves when the owner changed")
local mute = presence.newAgent(aenv, cfg, "apex", "sb2_faction_guard")
a.props, a.said = {}, {}
aenv.send = function() return { finished = function() return false end } end
tick(mute, 5)
t.check(#a.said == 0 and #mute.pending == 0, "a client that does not answer: the NPC stays silent")

-- vety: kazda rola a situacia vo vsetkych jazykoch
for _, lang in ipairs(sb2_i18n.languages()) do
  sb2_i18n.load(lang)
  local missing = 0
  for _, role in ipairs({ "guard", "official" }) do
    for _, situation in pairs(cfg.situations) do
      for i = 1, cfg.line_variants do
        local key = "presence." .. role .. "." .. situation .. "." .. i
        if sb2_i18n.t(key) == key then missing = missing + 1 end
      end
    end
  end
  t.check(missing == 0, lang .. " has every presence line")
end
sb2_i18n.load("en")

-- sluzby uradnika
local p = { props = {}, money = 10000, given = {}, blueprints = {}, confirms = 0, answer = true, radios = 0 }
local function documents(id)
  local list = {}
  for _, d in ipairs(p.given) do if d.name == id then list[#list + 1] = d end end
  return items.documents(list)
end
local denv = {
  cfg = cfg, items = icfg, license_mod = -0.10, T = sb2_i18n.t,
  item_text = function(name) return { shortdescription = "Name of " .. name, description = "Desc of " .. name } end, faction_color = function() return { 100, 200, 100 } end,
  tier_index = function(x) return rep.tierIndex(rcfg, x) end,
  get_property = function(k) return p.props[k] end, set_property = function(k, v) p.props[k] = v end,
  uuid = function() return "u1" end,
  pay = function(px) if p.money < px then return false end p.money = p.money - px return true end,
  give = function(d) p.given[#p.given + 1] = d end, documents = documents,
  blueprint_known = function(i) return p.blueprints[i] == true end, give_blueprint = function(i) p.blueprints[i] = true end,
  confirm = function(d) p.confirms = p.confirms + 1 p.dialog = d return promise(p.answer) end,
  radio = function() p.radios = p.radios + 1 end, request_gossip = function() return promise({}) end,
  gossip_line = function() return "gossip!" end, log = function() end,
}
local desk = desk_mod.new(denv)
local function ask(tier) return desk:official({ v = 1, role = "official", faction = "floran", tier = tier, day = 10, level = 2 }) end

for _, tier in ipairs({ "nemesis", "hostile", "suspect" }) do ask(tier) end
t.check(#p.given == 0 and p.confirms == 0, "no services below neutral")
ask("neutral")
t.check(#p.given == 0 and p.confirms == 1, "neutral: only a book is offered")
t.check(p.dialog.subtitle == "Name of sb2_codex_trade-codex" and p.dialog.title:find("Floran", 1, true) ~= nil
  and p.dialog.message:find("Desc of sb2_codex_trade-codex", 1, true) ~= nil
  and p.dialog.message:find("5 px", 1, true) ~= nil
  and p.dialog.message:find(sb2_i18n.t("rep.tier.neutral"), 1, true) ~= nil, "window shows description, price, standing")
desk:step()
t.check(#p.given == 1 and p.given[1].name == "sb2_codex_trade-codex" and p.money == 9995, "book bought for 5 px")
t.check(p.radios == 1, "purchase is confirmed")
p.radios = 0

p.given, p.props, p.confirms = {}, {}, 0
ask("honored")
t.check(#p.given == 1 and p.given[1].name == "sb2_faction_medal_honored", "honored: medal")
t.check(p.given[1].parameters.inventoryIcon:find("?replace;e8e8e8=", 1, true) ~= nil, "medal recoloured by the faction")
ask("honored")
t.check(p.blueprints.sb2_faction_flag == true and #p.given == 1, "then the flag blueprint, medal only once")
local before = p.money
ask("honored")
t.check(p.dialog.message:find("-10", 1, true) ~= nil, "licence window shows the effect")
desk:step()
t.check(p.given[2].name == "sb2_trade_license" and p.money == before - 400, "licence: fee by world tier 2")
p.radios = 0
local doc = documents("sb2_trade_license")[1]
t.check(doc.faction == "floran" and doc.owner == "u1" and doc.expires_day == 24, "licence parameters")
t.check(items.valid(doc, "floran", "u1", 23) and not items.valid(doc, "floran", "u1", 24)
  and not items.valid(doc, "apex", "u1", 11) and not items.valid(doc, "floran", "u2", 11), "validity: faction, owner, day")
p.money = 0
ask("honored")
desk:step()
t.check(#p.given == 2 and p.radios == 1, "no money: nothing given, said why")
p.money, p.answer = 10000, false
ask("honored")
desk:step()
t.check(#p.given == 2 and p.money == 10000, "declined: nothing charged")

local react = desk:react({ v = 1, role = "guard", faction = "floran", tier = "neutral", day = 1, station_id = "s" })
t.check(react.gossip == true and react.text:find("Floran", 1, true) ~= nil, "guard greets with the faction name")
desk:step()
t.check(desk:react({ v = 1, role = "guard", faction = "floran", tier = "neutral", station_id = "s", gossip = true }).text == "gossip!",
  "then passes on a rumour")
t.check(not desk:react({ v = 1, role = "guard", faction = "floran", tier = "hostile", station_id = "s" }).gossip,
  "no rumours for the hostile")

desk:flag({ faction = "floran" })
t.check(p.radios == 2, "a flag tells who holds the station")

-- colnica: riadok licencie
local scfg = sb2_config.load("/configs/sb2_smuggling.config")
local plain = rules.inspectRisk(scfg, { faction = "floran", tier = "neutral" })
local with, lines = rules.inspectRisk(scfg, { faction = "floran", tier = "neutral", license = true })
local found = false
for _, l in ipairs(lines) do if l.id == "license" then found = true end end
t.check(found and with < plain, "licence lowers the inspection chance and shows a reason row")

-- cache stationInfo (review 5): NPC sa pytaju kazdu sekundu, velky market state sa cita iba pri zmene revizie / TTL
do
  local clock, rev, reads = 0, 1, 0
  local state = { day_index = 3, rep_tiers = { owner = "floran", by_uuid = { u1 = "hostile" } } }
  local cache = presence.newStationCache({ ttl = cfg.station_cache_seconds, now = function() return clock end,
    get_rev = function() return rev end,
    read = function() reads = reads + 1; return presence.stationInfo(state) end })
  t.check(cfg.station_cache_seconds == 20, "station_cache_seconds from the config")
  -- 4 NPC (kazde ma vlastny Lua stav, teda vlastnu cache), 60 s po 1 s
  local caches = { cache }
  for i = 2, 4 do
    caches[i] = presence.newStationCache({ ttl = cfg.station_cache_seconds, now = function() return clock end,
      get_rev = function() return rev end,
      read = function() reads = reads + 1; return presence.stationInfo(state) end })
  end
  for sec = 1, 60 do
    clock = sec
    for i = 1, 4 do caches[i]:get() end
  end
  t.check(reads == 12, "4 NPCs x 60 s: " .. reads .. " market state reads instead of 240")
  local info = cache:get()
  t.check(info.owner == "floran" and info.tiers.u1 == "hostile", "cached info is the station info")
  state.rep_tiers.owner = "apex"
  local before = reads
  t.check(cache:get().owner == "floran" and reads == before, "unchanged revision within the TTL: no read")
  rev = 2
  t.check(cache:get().owner == "apex" and reads == before + 1, "a new market revision is read at once")
  state.rep_tiers.by_uuid.u1 = "ally"
  clock = clock + cfg.station_cache_seconds
  t.check(cache:get().tiers.u1 == "ally", "TTL expiry re-reads (the daily delivery need not bump the revision)")
  state.rep_tiers = nil
  t.check(cache:get(true) == nil, "fresh = true always reads")
  clock = clock - 100
  state.rep_tiers = { owner = "hylotl", by_uuid = {} }
  t.check(cache:get().owner == "hylotl", "clock going back re-reads")
end

t.finish()
