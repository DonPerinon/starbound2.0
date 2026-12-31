-- mod/scripts/sb2_customs_world.lua
-- Svet stanice pre colnu kontrolu (docs/smuggling.md 4.6): zakaz obchodu (world property `sb2_customs_bans`,
-- cita ho merchant hook) a spawn colnikov po odmietnuti. Spravy posiela klient hraca agentovi stanice
-- (terminal alebo stagehand). Co-op je trust-based; pocet a tvar su obmedzene.
-- Used by: objects/sb2_market, sb2_agent_stagehand, sb2_merchant_glue
-- Performance: event-driven, ziadny update
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local sb2_customs_world = {}

sb2_customs_world.BAN_PROPERTY = "sb2_customs_bans"
sb2_customs_world.OFFICERS_PROPERTY = "sb2_customs_officers"
sb2_customs_world.MSG = { ban = "sb2.agent.customsBan", officers = "sb2.agent.customsOfficers" }
sb2_customs_world.NPC_TYPE = "sb2_customs_officer"
local MAX_OFFICERS, MAX_BANS, MAX_SPAWNED = 8, 64, 16
local OFFSETS = { -10, 10, -13, 13, -8, 8, -15, 15 }

local function _uuid(v) return type(v) == "string" and v ~= "" and #v <= 64 end

-- Public API (stable): aktivny zakaz { until_day, faction } alebo nil
function sb2_customs_world.banFor(bans, uuid, day)
  local b = type(bans) == "table" and uuid and bans[uuid] or nil
  if type(b) == "table" and type(b.until_day) == "number" and day < b.until_day then return b end
  return nil
end

-- Public API (stable): env = { get(key), set(key, v) }; args = { v = 1, uuid, faction, until_day }
function sb2_customs_world.addBan(env, args)
  if type(args) ~= "table" or args.v ~= 1 or not _uuid(args.uuid) or type(args.faction) ~= "string"
      or type(args.until_day) ~= "number" then
    return { ok = false, reason = "bad_request" }
  end
  local bans = env.get(sb2_customs_world.BAN_PROPERTY)
  if type(bans) ~= "table" then bans = {} end
  local n = 0
  for _ in pairs(bans) do n = n + 1 end
  if bans[args.uuid] == nil and n >= MAX_BANS then bans = {} end
  bans[args.uuid] = { until_day = args.until_day, faction = args.faction }
  env.set(sb2_customs_world.BAN_PROPERTY, bans)
  return { ok = true }
end

-- Public API (stable)
-- env = { get, set, position(entity_id) -> {x,y}|nil, resolve(pos) -> pos|nil, spawn(pos, species, type, level,
--         seed, params) -> id, level() -> number, home_race(faction) -> species|nil, log(msg, level) }
-- args = { v = 1, arrival_id, player_id, uuid, faction, count, timeout }. Jeden arrival_id = jeden spawn.
function sb2_customs_world.spawnOfficers(env, args)
  if type(args) ~= "table" or args.v ~= 1 or type(args.arrival_id) ~= "string" or not _uuid(args.uuid)
      or type(args.faction) ~= "string" or type(args.count) ~= "number" or type(args.player_id) ~= "number" then
    return { ok = false, reason = "bad_request" }
  end
  local done = env.get(sb2_customs_world.OFFICERS_PROPERTY)
  if type(done) ~= "table" then done = {} end
  for i = 1, #done do
    if done[i] == args.arrival_id then return { ok = true, duplicate = true, spawned = 0 } end
  end
  local origin = env.position(args.player_id)
  if origin == nil then return { ok = false, reason = "no_player" } end
  done[#done + 1] = args.arrival_id
  while #done > MAX_SPAWNED do table.remove(done, 1) end
  env.set(sb2_customs_world.OFFICERS_PROPERTY, done)
  local species = env.home_race(args.faction) or "human"
  local count = math.max(0, math.min(MAX_OFFICERS, math.floor(args.count)))
  local spawned = 0
  for i = 1, count do
    local want = { origin[1] + OFFSETS[i], origin[2] + 1 }
    local pos = env.resolve(want) or origin
    local params = { scriptConfig = { sb2_customs = { faction = args.faction, officer_id = args.arrival_id .. ":" .. i,
      target = args.player_id, timeout = type(args.timeout) == "number" and args.timeout or 120 } } }
    local ok, err = pcall(env.spawn, pos, species, sb2_customs_world.NPC_TYPE, env.level(), i, params)
    if ok then spawned = spawned + 1
    else env.log("cannot spawn a customs officer: " .. tostring(err), "warn") end
  end
  if spawned == 0 and count > 0 then env.log("no customs officer could be spawned, the refusal stands", "warn") end
  return { ok = true, spawned = spawned }
end

-- Internal: engine env (world kontext agenta)
local function _engineEnv()
  local function log(msg, level)
    local text = ("[SB2_SMUGGLING] " .. msg):gsub("%%", "%%%%")
    if level == "warn" then sb.logWarn(text) else sb.logInfo(text) end
  end
  return {
    get = function(k) return world.getProperty(k) end,
    set = function(k, v) world.setProperty(k, v) end,
    position = function(id) return world.entityPosition(id) end,
    resolve = function(pos)
      local poly = { { -0.75, -2.5 }, { 0.75, -2.5 }, { 0.75, 1.5 }, { -0.75, 1.5 } }
      return world.resolvePolyCollision(poly, pos, 4)
    end,
    spawn = function(pos, species, npc_type, level, seed, params)
      return world.spawnNpc(pos, species, npc_type, level, seed, params)
    end,
    level = function() return world.threatLevel() end,
    home_race = function(f)
      local cfg = root.assetJson("/configs/sb2_factions.config")
      local row = cfg.factions[f]
      return row and row.home_races and row.home_races[1] or nil
    end,
    log = log,
  }
end

-- Public API (stable): zaregistruje handlery agenta (volat z init world skriptu)
function sb2_customs_world.install()
  local function guarded(fn)
    return function(_, _, args)
      local ok, res = pcall(fn, _engineEnv(), args)
      if ok then return res end
      sb.logError((("[SB2_SMUGGLING] agent handler failed: " .. tostring(res)):gsub("%%", "%%%%")))
      return { ok = false, reason = "error" }
    end
  end
  message.setHandler(sb2_customs_world.MSG.ban, guarded(sb2_customs_world.addBan))
  message.setHandler(sb2_customs_world.MSG.officers, guarded(sb2_customs_world.spawnOfficers))
end

_G["sb2_customs_world"] = sb2_customs_world
return sb2_customs_world
