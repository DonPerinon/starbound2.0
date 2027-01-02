-- mod/scripts/sb2_host_protocol.lua
-- Spolocny protokol medzi host skriptom hraca (universe stav), svetom stanice (agent v
-- objekte sb2_market) a panelom terminalu (docs/m4-decision-options.md 2.2, variant S-B).
-- Obsahuje nazvy sprav, config hosta a validatory payloadov, aby obe strany ticho
-- neinterpretovali zly tvar dat (no silent failures). Cisty modul, ziadne engine API.
-- Sprava = request/reply cez world.sendEntityMessage, odpoved je tabulka { ok, ... }.
--   sb2.agent.hello    host -> agent (unique id)  { protocol, uid, day } -> { ok, station_id, has_state, state_ok, market_day }
--   sb2.agent.deliver  host -> agent              { protocol, uid, day, delivery } -> { ok, result } | { ok=false, reason }
--   sb2.agent.trade    obchodnik -> agent (svet)  { protocol, uid, report } -> { ok, result, lines } | { ok=false, reason }
--   sb2.host.register  pane -> host (player id)   { station_id, info } -> status reply
--   sb2.host.status    pane -> host               { station_id } -> status reply
--   sb2.host.getFactions pane -> host             {} -> { ok, day, state, stations }
--   sb2.host.mirror    pane -> host (player id)   { station_id } -> { ok, source="mirror", seq, day, state, stations, station } | { ok=false, reason }
--   sb2.host.mirrorKeys pane -> host              { prefixes = {"c/", "lm"} } -> { ok, source="mirror", seq, day, economy_day, entries } | { ok=false, reason }
-- Used by: sb2_host_core, sb2_station_agent, sb2_market (object), sb2_market_pane
-- Performance: cold path
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_util = sb2_load("sb2_util")
local sb2_config = sb2_load("sb2_config")

local sb2_host_protocol = {}

sb2_host_protocol.CONFIG_PATH = "/configs/sb2_host.config"
sb2_host_protocol.MSG = {
  hello = "sb2.agent.hello",
  deliver = "sb2.agent.deliver",
  register = "sb2.host.register",
  status = "sb2.host.status",
  factions = "sb2.host.getFactions",
  mirror = "sb2.host.mirror",
  mirrorKeys = "sb2.host.mirrorKeys",
  -- encounter bossa -> player host: report o zabitom bossovi (docs/bosses.md 11.4), host ho preposle serveru
  bossReport = "sb2.host.bossReport",
  -- obchodnik (NPC / objekt na svete stanice) -> agent stanice (ten isty svet, unique id agent_unique_id):
  -- { protocol, uid, report = TradeReport v1 } -> { ok, result = applied|duplicate|ignored, lines } | { ok=false, reason, detail }
  -- (docs/player-trade-loop.md 4, sb2_trade_report)
  trade = "sb2.agent.trade",
}
-- Spravy hosta hraca <-> serverovy universe kontext (OpenStarbound, sb2_universe_host):
--   status    {} -> { ok, context="universe", since, day, backend, uid, protocol, awaiting_migration }
--   register/factions: ako sb2.host.* (pane, ked player host odpovie reason "use_universe")
--   relayHello  { reply = hello reply agenta } -> { ok, deliver, args }   (args = payload pre sb2.agent.deliver)
--   relayCommit { station_id, delivery_id, reply = deliver reply agenta } -> { ok, committed }
--   migrate   { uuids, decision = "state"|"none", universe, faction } -> { ok, migrated }
sb2_host_protocol.UMSG = {
  repHello = "sb2.universe.repHello",        -- hrac (klient): uuid, meno, rasa (rasovy start)
  repTrade = "sb2.universe.repTrade",        -- agent stanice: obchod hraca
  reputation = "sb2.universe.reputation",    -- terminal: standing hracov
  repAdmin = "sb2.universe.repAdmin",        -- admin +-100 (test)
  -- Pasovanie (docs/smuggling.md 13.5), viz sb2_smuggling_host
  customsArrival = "sb2.universe.customsArrival",
  customsResolve = "sb2.universe.customsResolve",
  customsDone = "sb2.universe.customsDone",
  customsOfficerKill = "sb2.universe.customsOfficerKill",
  customsRisk = "sb2.universe.customsRisk",
  customsAdmin = "sb2.universe.customsAdmin",
  status = "sb2.universe.status",
  -- Galakticky almanach (docs/galactic-almanac.md 6.3): almanac { v = 1, station_id } -> { ok, day, horizon, rev,
  -- stale?, convoys, supply, politics, contracts, days, ... } | { ok = false, reason = disabled|computing|
  -- unknown_station|failed|bad_request }
  sectorEnter = "sb2.universe.sectorEnter", -- named-sectors.md 11.5
  sectorInfo = "sb2.universe.sectorInfo",
  almanac = "sb2.universe.almanac",
  -- Mocnost hracov (docs/player-power.md 16.8, P0): powerStatus { v, uuid, station_id?, tier? } -> { ok, dormant? | rows, color? };
  -- color = nazov farby firmy (sb2_company.config colors), volitelne: stary klient ho ignoruje a novy bez neho
  -- (stary host) kresli firmu neutralne bielou, preto bez zvysenia v
  -- powerInvest { v, op_id, uuid, station_id, px, tier? } -> { ok, pct, px } | { ok = false, reason }
  powerStatus = "sb2.universe.powerStatus",
  powerInvest = "sb2.universe.powerInvest",
  -- P1: powerPolicy { v, op_id, uuid, station_id, tariff } -> { ok, tariff } | { ok = false, reason };
  -- powerDiplomacy { v, op_id, uuid, offer_id, action = accept|decline } -> { ok, kind, faction } | { ok = false, reason }
  powerPolicy = "sb2.universe.powerPolicy",
  powerDiplomacy = "sb2.universe.powerDiplomacy",
  -- Utok na stanicu (docs/station-assault.md 8.5, A0), viz sb2_assault_host: assaultPreview { v, world_id, mercs,
  -- tier?, dock?, rescan? } -> karta; assaultStart { v, op_id, world_id, mercs, preview_seq, confirm_war } -> { ok,
  -- assault_id }; assaultCheckin { v, assault_id }; assaultRetreat { v, op_id, assault_id }; assaultGarrison { v,
  -- world_id|station_id, level }; assaultStatus { v }; assaultReport (svet stanice -> host, token) { v, kind =
  -- field|countdown|progress|result, ... }
  assaultPreview = "sb2.universe.assaultPreview",
  assaultStart = "sb2.universe.assaultStart",
  assaultCheckin = "sb2.universe.assaultCheckin",
  assaultRetreat = "sb2.universe.assaultRetreat",
  assaultGarrison = "sb2.universe.assaultGarrison",
  assaultStatus = "sb2.universe.assaultStatus",
  assaultReport = "sb2.universe.assaultReport",
  -- P2 flotila (sb2_fleet_host, pult sb2_command_console): fleetList { v, uuid, world_id?, system? } -> prehlad;
  -- fleetBuy { v, op_id, uuid, type, world_id?, system? }; fleetShip { v, op_id, uuid, ship_id, action, count?, role? };
  -- orderPreview { v, uuid, type, ships, from?, to?, target?, days?, category? } -> sance a dovody;
  -- orderIssue { ... + op_id, odds, confirm_war? }; orderCancel { v, op_id, uuid, order_id }
  fleetList = "sb2.universe.fleetList",
  fleetBuy = "sb2.universe.fleetBuy",
  fleetShip = "sb2.universe.fleetShip",
  orderPreview = "sb2.universe.orderPreview",
  orderIssue = "sb2.universe.orderIssue",
  orderCancel = "sb2.universe.orderCancel",
  register = "sb2.universe.register",
  factions = "sb2.universe.getFactions",
  -- orbitalne udalosti (docs/orbital-events.md 11.4): orbitalList {} -> { ok, day, events = karty } | { ok = false, reason }
  orbitalList = "sb2.universe.orbitalList",
  relayHello = "sb2.universe.relayHello",
  relayCommit = "sb2.universe.relayCommit",
  migrate = "sb2.universe.migrate",
  mirrorResync = "sb2.universe.mirrorResync",
  -- Galaxy Event Log: eventLog { since?, before?, limit?, prefix? } -> { ok, disabled, total, records } | { ok = false, error };
  -- eventLogReset { uuids } (iba admin) -> { ok, log_uid, backed_up } | { ok = false, error }
  eventLog = "sb2.universe.eventLog",
  eventLogReset = "sb2.universe.eventLogReset",
  -- bossReport { report, system = {x,y,z}|nil } -> { ok = true, accepted, duplicate?, n? } | { ok = false, error }
  bossReport = "sb2.universe.bossReport",
  -- bossDeath { v = 1, type_name, world_id, entity_id?, unique_id?, killer_uuid?, killer_type?, position?, at, system?, level,
  --   players = {meno}, player_count } (world skript sb2_world_deaths, hook entityDeath F12; sb2_boss_death.check)
  --   -> { ok = true, accepted, duplicate?, n? } | { ok = false, error }
  bossDeath = "sb2.universe.bossDeath",
  -- monitor elektrickej siete (objekt sb2_grid_monitor, sb2_grid_events.check): gridReport { v = 1, kind =
  -- brownout|blackout|restored, world_id, at, deficit_w?, shed?, cause?, minutes? } -> { ok, accepted, n? }
  gridReport = "sb2.universe.gridReport",
  -- terraforming core (sb2_tf_events.check): terraformReport { v = 1, kind, world_id, planet, from?, to? }
  terraformReport = "sb2.universe.terraformReport",
  -- Bounty Integration (docs/bounty-integration.md 3.4): bountyReport { report } -> { ok, result = accepted|duplicate|rejected,
  -- effect?, reason? } | { ok = false, error }; bountyOffers {} -> { ok, day, offers, recent, stats } | { ok = false, error }
  bountyReport = "sb2.universe.bountyReport",
  bountyOffers = "sb2.universe.bountyOffers",
  -- admin tlacidlo "Dalsi den" v terminali (docs/player-trade-loop.md 4.4): advanceDay { uuids } -> { ok, day_before, day }
  -- | { ok = false, reason = not_admin|host_<state> }; jeden ekonomicky den hned, rovnaka cesta ako planovany krok
  advanceDay = "sb2.universe.advanceDay",
  -- Zmluvy na dodavky (docs/delivery-contracts.md 9.3): contracts {} -> { ok, day, contracts }; contractClaim
  -- { v, contract_id, station_id, count, player, claim_id } -> { ok, granted, unit_reward } | { ok = false, reason };
  -- contractRelease { v, claim_id }; contractDeliver { v, claim_id, report_id, contract_id, count, unit_reward, player }
  -- -> { ok, result = accepted|duplicate, payout, remaining }; contractPost { uuids, station_id } (iba admin)
  contracts = "sb2.universe.contracts",
  contractClaim = "sb2.universe.contractClaim",
  contractRelease = "sb2.universe.contractRelease",
  contractDeliver = "sb2.universe.contractDeliver",
  contractPost = "sb2.universe.contractPost",
  -- Nastenka zakaziek (docs/quests-bosses-arenas.md 9.7, sb2_job_host): jobs { giver, station_id?, faction?, uuid?,
  -- visit?, tier? } -> { ok, day, cards, unavailable }; jobAccept { v, job_id, uuid, name } -> { ok, track };
  -- jobReport { v, job_id, report_id, uuid, name, station_id } -> { ok, result = accepted|duplicate, reward_px }
  jobs = "sb2.universe.jobs",
  jobAccept = "sb2.universe.jobAccept",
  jobReport = "sb2.universe.jobReport",
  -- Obchodna firma (docs/trading-company.md 15.4), vsetky { v, player = {uuid,name}, ... }, viz sb2_company_host
  companyStatus = "sb2.universe.companyStatus",
  companyLedger = "sb2.universe.companyLedger",
  companyCreate = "sb2.universe.companyCreate",
  companyInvite = "sb2.universe.companyInvite",
  companyJoin = "sb2.universe.companyJoin",
  companyDecline = "sb2.universe.companyDecline",
  companyLeave = "sb2.universe.companyLeave",
  companyKick = "sb2.universe.companyKick",
  companyWake = "sb2.universe.companyWake",
  companyClaimFounder = "sb2.universe.companyClaimFounder",
  companySettings = "sb2.universe.companySettings",
  companyDissolve = "sb2.universe.companyDissolve",
  companyDeposit = "sb2.universe.companyDeposit",
  companyWithdraw = "sb2.universe.companyWithdraw",
  companyTransfer = "sb2.universe.companyTransfer",
  companyAdjust = "sb2.universe.companyAdjust",
  companyAdmin = "sb2.universe.companyAdmin",    -- admin test +pixely do fondu (uuids)
}

-- Lokalne spravy universe hosta (iba zo serverovych skriptov, handler odmietne spravu od klienta). Nie su v UMSG,
-- lebo UMSG handlery su dostupne aj klientom (sendServerUniverseMessage).
-- diag { sub = status|day|export, lang, admin } -> string (hotova odpoved /sb2 z command processora, sb2_commands)
sb2_host_protocol.LOCAL_UMSG = {
  diag = "sb2.universe.diag",
}

-- Spravy world skriptov (universe.sendWorldMessage na svet hraca). diag { sub = station|price|trades, item?, n?, lang }
-- -> string (sb2_world_diag)
sb2_host_protocol.WMSG = {
  diag = "sb2.world.diag",
}
-- Co-op zrkadlenie (F4, sb2_mirror): server -> klient cez universe.broadcast / sendToClient.
-- Prefix `sb2.mirror.` (aby sa nezrazili s vstavanymi spravami hraca); sprava nema odpoved.
--   full   { v, epoch, seq, kind="full", day, part, parts, more, set = {kluc = hodnota}, truncated? }
--   delta  { v, epoch, seq, kind="delta", day, part, parts, more, set?, del? = {kluc} }
--   reset  { v, epoch, seq, reason, parts? }   (marker "potrebny resync")
-- resync (klient -> server, UMSG.mirrorResync): { client_id, reason, seq, epoch } -> { ok, seq, parts } | { ok=false, reason }
sb2_host_protocol.MIRROR = {
  full = "sb2.mirror.full",
  delta = "sb2.mirror.delta",
  reset = "sb2.mirror.reset",
}
-- reason v odpovedi player hosta: "stav je na serveri, posli to isste cez UMSG" (pane)
sb2_host_protocol.REASON_USE_UNIVERSE = "use_universe"

local NUMBER_FIELDS = {
  protocol_version = 1, step_seconds = 0.0001, hello_interval_seconds = 0.0001,
  hello_after_warp_seconds = 0, request_timeout_seconds = 0.0001, retry_seconds = 0.0001,
  autosave_seconds = 0.0001, universe_id_length = 4, agent_default_base_price = 0.0001,
  probe_timeout_seconds = 0.0001, migration_grace_seconds = 0,
  mirror_throttle_seconds = 0, mirror_max_delta_parts = 1, mirror_max_full_parts = 1,
  mirror_resync_cooldown_seconds = 0.0001, mirror_initial_wait_seconds = 0,
  mirror_server_resync_cooldown_seconds = 0,
}
local MOD_STORAGE_HARD_LIMIT = 4194304  -- engine konstanta (StarModStorage.hpp), zhodna so sb2_storage

-- Internal
local function _isInt(v) return type(v) == "number" and v == math.floor(v) and v == v end
local function _nonEmpty(v) return type(v) == "string" and #v > 0 end

-- Public API (stable)
function sb2_host_protocol.validateConfig(cfg)
  sb2_util.require(type(cfg) == "table", "host config must be a table")
  sb2_util.require(cfg.schema_version == 1, "host config schema_version must be 1")
  for name, minimum in pairs(NUMBER_FIELDS) do
    sb2_util.require(type(cfg[name]) == "number" and cfg[name] >= minimum,
      "host config: '" .. name .. "' must be a number >= " .. minimum)
  end
  sb2_util.require(type(cfg.mod_storage_soft_limit_bytes) == "number" and cfg.mod_storage_soft_limit_bytes >= 1024
    and cfg.mod_storage_soft_limit_bytes <= MOD_STORAGE_HARD_LIMIT and cfg.mod_storage_soft_limit_bytes == math.floor(cfg.mod_storage_soft_limit_bytes),
    "host config: 'mod_storage_soft_limit_bytes' must be an integer in 1024.." .. MOD_STORAGE_HARD_LIMIT)
  -- co-op zrkadlo (sb2_mirror): limit spravy musi byt pod broadcastMaxBytes enginu (65536)
  sb2_util.require(_isInt(cfg.mirror_max_bytes) and cfg.mirror_max_bytes >= 1024 and cfg.mirror_max_bytes <= 65536,
    "host config: 'mirror_max_bytes' must be an integer in 1024..65536")
  sb2_util.require(_isInt(cfg.mirror_max_delta_parts) and _isInt(cfg.mirror_max_full_parts),
    "host config: mirror_max_delta_parts / mirror_max_full_parts must be integers")
  sb2_util.require(type(cfg.mirror_enabled) == "boolean", "host config: 'mirror_enabled' must be a boolean")
  sb2_util.require(cfg.universe_id_length <= 32, "host config: universe_id_length must be <= 32")
  sb2_util.require(_nonEmpty(cfg.agent_unique_id), "host config: agent_unique_id must be a non-empty string")
  sb2_util.require(_nonEmpty(cfg.agent_uid_property), "host config: agent_uid_property must be a non-empty string")
  sb2_host_protocol.validateStationInfo(cfg.default_station_info, "host config default_station_info")
  return true
end

-- Public API (stable)
function sb2_host_protocol.loadConfig()
  local cfg = sb2_config.load(sb2_host_protocol.CONFIG_PATH)
  sb2_host_protocol.validateConfig(cfg)
  return cfg
end

-- Public API (stable)
-- uid = kratke id vesmiru hraca (8+ znakov [A-Za-z0-9]); pouziva sa v kluci market stavu.
function sb2_host_protocol.validateUid(uid)
  sb2_util.require(type(uid) == "string" and uid:match("^%w+$") ~= nil and #uid >= 4 and #uid <= 32,
    "protocol: uid must be 4-32 alphanumeric characters, got " .. tostring(uid))
  return true
end

-- Public API (stable)
-- info stanice: { home_race = string, exports = {string}, export_items = {kategoria = {item}},
-- world_coords = {x, y, z} }, vsetko volitelne. Zoznamy musia byt bez dier (inak sa po reloade zmenia na mapu).
function sb2_host_protocol.validateStationInfo(info, where)
  where = where or "station info"
  sb2_util.require(type(info) == "table", where .. " must be a table")
  sb2_util.require(info.home_race == nil or _nonEmpty(info.home_race), where .. ": home_race must be a non-empty string")
  local function stringList(list, what)
    sb2_util.require(sb2_util.isSequence(list), where .. ": " .. what .. " must be a list")
    for i = 1, #list do
      sb2_util.require(_nonEmpty(list[i]), where .. ": " .. what .. " must contain non-empty strings")
    end
  end
  if info.exports ~= nil then stringList(info.exports, "exports") end
  if info.export_items ~= nil then
    sb2_util.require(type(info.export_items) == "table", where .. ": export_items must be a map category -> list")
    for category, list in pairs(info.export_items) do
      sb2_util.require(_nonEmpty(category), where .. ": export_items keys must be category names")
      stringList(list, "export_items." .. category)
    end
  end
  if info.world_coords ~= nil then
    local c = info.world_coords
    sb2_util.require(sb2_util.isSequence(c) and #c >= 3 and type(c[1]) == "number" and type(c[2]) == "number"
      and type(c[3]) == "number", where .. ": world_coords must be {x, y, z} numbers")
  end
  return true
end

-- Public API (stable)
function sb2_host_protocol.validateHelloArgs(args, protocol_version)
  sb2_util.require(type(args) == "table", "hello: args must be a table")
  sb2_util.require(args.protocol == protocol_version, "hello: protocol " .. tostring(args.protocol)
    .. " != " .. tostring(protocol_version))
  sb2_host_protocol.validateUid(args.uid)
  sb2_util.require(_isInt(args.day) and args.day >= 0, "hello: day must be an integer >= 0")
  return true
end

-- Public API (stable)
function sb2_host_protocol.validateHelloReply(reply)
  sb2_util.require(type(reply) == "table", "hello reply must be a table")
  if reply.ok ~= true then return false end
  sb2_util.require(_nonEmpty(reply.station_id), "hello reply: station_id missing")
  sb2_util.require(type(reply.has_state) == "boolean", "hello reply: has_state missing")
  sb2_util.require(reply.market_day == nil or _isInt(reply.market_day), "hello reply: market_day must be an integer")
  return true
end

-- Public API (stable)
function sb2_host_protocol.validateDeliverArgs(args, protocol_version)
  sb2_util.require(type(args) == "table", "deliver: args must be a table")
  sb2_util.require(args.protocol == protocol_version, "deliver: protocol " .. tostring(args.protocol)
    .. " != " .. tostring(protocol_version))
  sb2_host_protocol.validateUid(args.uid)
  sb2_util.require(_isInt(args.day) and args.day >= 0, "deliver: day must be an integer >= 0")
  sb2_util.require(type(args.delivery) == "table" and _nonEmpty(args.delivery.station_id),
    "deliver: delivery with station_id required")
  return true
end

-- Public API (stable)
-- Vrati true (ok), false (ok=false, caller si precita reason), alebo error pri znetvorenom tvare.
function sb2_host_protocol.validateDeliverReply(reply, station_id, delivery_id)
  sb2_util.require(type(reply) == "table", "deliver reply must be a table")
  if reply.ok ~= true then return false end
  local r = reply.result
  sb2_util.require(type(r) == "table" and r.station_id == station_id, "deliver reply: result is for another station")
  sb2_util.require(r.delivery_id == delivery_id, "deliver reply: result is for another delivery")
  sb2_util.require(type(r.snapshot) == "table" and _isInt(r.day), "deliver reply: result lacks snapshot/day")
  return true
end

-- Public API (stable)
function sb2_host_protocol.validateRegisterArgs(args)
  sb2_util.require(type(args) == "table" and _nonEmpty(args.station_id), "register: station_id required")
  if args.info ~= nil then sb2_host_protocol.validateStationInfo(args.info, "register info") end
  return true
end

_G["sb2_host_protocol"] = sb2_host_protocol
return sb2_host_protocol
