-- mod/scripts/sb2_auto_station.lua
-- Automaticke stanice (docs/auto-stations.md): svet s obchodnikom sa sam zaregistruje ako
-- stanica ekonomiky bez toho, aby hrac polozil terminal sb2_market. Tento modul ma tri casti:
--   1. cisty config + kvalifikacia sveta (validateConfig, qualify, stationInfo),
--   2. cisty "requester" (new(env):consider) - bezi vo world kontexte NPC/objektu obchodnika,
--      dedupuje cez world property, zabezpeci agenta (stagehand) a posle serveru-hostovi
--      registraciu CEZ HRACA (entity sprava, ktoru klient preposle tou istou cestou ako pane
--      terminalu: sb2.host.register / sb2.universe.register). Svet nikdy nepise do ekonomiky sam,
--   3. serverovy strop (refusal) - vola ho sb2_host_core pri registracii s origin = "auto".
-- Prve otvorenie obchodnika ostava na FU cenach (decorate nema market stav); ked agent
-- dorucenim stav vytvori, dalsie otvorenia dostanu ceny ekonomiky.
-- Used by: sb2_merchant_glue (requester), sb2_merchant_client (spracovanie spravy), sb2_host_core (strop)
-- Performance: cold path (raz za retry_seconds a svet); ziadny per-tick kod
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
local sb2_prng = sb2_load("sb2_prng")
local sb2_faction_state = sb2_load("sb2_faction_state")
local sb2_config = sb2_load("sb2_config")
local sb2_station = sb2_load("sb2_station")
local sb2_host_protocol = sb2_load("sb2_host_protocol")

local sb2_auto_station = {}

sb2_auto_station.CONFIG_PATH = "/configs/sb2_auto_station.config"
sb2_auto_station.ORIGIN = "auto"                       -- hodnota args.origin a rec.origin v known_stations
sb2_auto_station.MESSAGE = "sb2.merchant.registerStation"  -- world (server) -> hrac (klient), sendEntityMessage
sb2_auto_station.PROPERTY = "sb2_auto_station"         -- world property { station_id, at } (dedupe medzi kontextmi)
sb2_auto_station.REFUSED = "auto_station_refused"      -- reason v odpovedi hosta
sb2_auto_station.WORLD_ID_PROPERTY = "sb2_world_id"    -- rovnaky kluc ako objects/sb2_market

local Requester = {}
Requester.__index = Requester

-- Internal
local function _isStringList(v)
  if type(v) ~= "table" then return false end
  for i = 1, #v do if type(v[i]) ~= "string" or v[i] == "" then return false end end
  return true
end
local function _isInt(v) return type(v) == "number" and v == math.floor(v) and v == v end
local function _contains(list, value)
  for i = 1, #list do if list[i] == value then return true end end
  return false
end

-- Public API (stable)
function sb2_auto_station.validateConfig(cfg)
  sb2_util.require(type(cfg) == "table", "auto station config must be a table")
  sb2_util.require(cfg.schema_version == 1, "auto station config schema_version must be 1")
  for _, name in ipairs({ "enabled", "allow_ship_worlds", "allow_ephemeral_instances", "spawn_agent" }) do
    sb2_util.require(type(cfg[name]) == "boolean", "auto station config: '" .. name .. "' must be a boolean")
  end
  for _, name in ipairs({ "allowed_world_kinds", "exclude_world_types", "persistent_instances" }) do
    sb2_util.require(_isStringList(cfg[name]), "auto station config: '" .. name .. "' must be a list of non-empty strings")
  end
  sb2_util.require(type(cfg.retry_seconds) == "number" and cfg.retry_seconds >= 1,
    "auto station config: retry_seconds must be a number >= 1")
  for _, name in ipairs({ "max_auto_stations", "max_stations_total" }) do
    sb2_util.require(_isInt(cfg[name]) and cfg[name] >= 0, "auto station config: '" .. name .. "' must be an integer >= 0")
  end
  sb2_util.require(cfg.max_auto_stations <= cfg.max_stations_total,
    "auto station config: max_auto_stations must be <= max_stations_total")
  sb2_util.require(_isInt(cfg.max_station_id_length) and cfg.max_station_id_length >= 8 and cfg.max_station_id_length <= 200,
    "auto station config: max_station_id_length must be an integer in 8..200")
  sb2_util.require(type(cfg.agent_stagehand_type) == "string" and cfg.agent_stagehand_type ~= "",
    "auto station config: agent_stagehand_type must be a non-empty string")
  sb2_util.require(type(cfg.specialization) == "table", "auto station config: specialization must be an object")
  sb2_util.require(type(cfg.assign_faction) == "boolean", "auto station config: assign_faction must be a boolean")
  for world_type, info in pairs(cfg.specialization) do
    sb2_util.require(type(world_type) == "string" and world_type ~= "", "auto station config: specialization keys must be world types")
    sb2_host_protocol.validateStationInfo(info, "auto station specialization '" .. world_type .. "'")
  end
  return true
end

-- Public API (stable)
function sb2_auto_station.loadConfig()
  local cfg = sb2_config.load(sb2_auto_station.CONFIG_PATH)
  sb2_auto_station.validateConfig(cfg)
  return cfg
end

-- Public API (stable)
-- Rozparsuje world.id() (OpenStarbound): "CelestialWorld:...", "InstanceWorld:<nazov>:<uuid|->:<level|->",
-- "ClientShipWorld:<uuid>", ... Vrati { kind, instance, ephemeral } alebo nil, ak id nie je string.
function sb2_auto_station.parseWorldId(id)
  if type(id) ~= "string" or id == "" then return nil end
  local kind, rest = id:match("^([^:]+):?(.*)$")
  local out = { kind = kind, ephemeral = false }
  if kind == "InstanceWorld" then
    local name, uuid = rest:match("^([^:]*):([^:]*)")
    out.instance = name
    out.ephemeral = uuid ~= nil and uuid ~= "-" and uuid ~= ""
  end
  return out
end

-- Public API (stable)
-- Kvalifikacia sveta. w = { id = string|nil (world.id(), iba OSB), type = string|nil, terrestrial = bool|nil,
-- station_source = string|nil (id pre station_id: world.id() alebo generovane id na vanille) }.
-- Vrati true | false, dovod. Bez world.id() (vanilla) sa rozlisuje iba podla world.type():
-- "unknown" bez planety = lod / generic svet = nekvalifikuje sa.
function sb2_auto_station.qualify(cfg, w)
  if not cfg.enabled then return false, "disabled" end
  if type(w) ~= "table" then return false, "no_world_info" end
  if type(w.type) == "string" and _contains(cfg.exclude_world_types, w.type) then
    return false, "excluded_world_type"
  end
  local parsed = sb2_auto_station.parseWorldId(w.id)
  if parsed ~= nil then
    if parsed.kind == "ClientShipWorld" then
      if not cfg.allow_ship_worlds then return false, "ship_world" end
    elseif not _contains(cfg.allowed_world_kinds, parsed.kind) then
      return false, "world_kind_" .. tostring(parsed.kind)
    end
    -- InstanceWorld s uuid: bud docasna misia (odmietnute), alebo perzistentny svet systemoveho objektu
    -- (stanica, uuid = uuid objektu v systeme, stabilne medzi navstevami). Rozlisuje explicitny
    -- allowlist nazvov instancii `persistent_instances`, nie odhad.
    if parsed.ephemeral and not cfg.allow_ephemeral_instances
      and not _contains(cfg.persistent_instances, parsed.instance) then
      return false, "ephemeral_instance"
    end
    if parsed.instance ~= nil and _contains(cfg.exclude_world_types, parsed.instance) then
      return false, "excluded_world_type"
    end
    return true
  end
  -- vanilla: bez world.id(); lod/generic svet ma type "unknown" a nie je terrestrial
  if w.terrestrial == true or (type(w.type) == "string" and w.type ~= "" and w.type ~= "unknown") then return true end
  if cfg.allow_ship_worlds then return true end
  return false, "ship_world"
end

-- Public API (stable)
-- Info stanice pre registraciu: specializacia podla world.type() (config `specialization`,
-- design ju zatial nedefinuje, preto je default prazdna) a world_coords doplni klient.
-- home_race = rasa NPC obchodnika (w.species), ak ju specializacia neurcuje; rasu bez frakcie alebo
-- chybajucu nahradi host (homeRace). Bez toho by bola kazda auto stanica "human" (default_station_info).
function sb2_auto_station.stationInfo(cfg, w)
  local info = {}
  local spec = type(w) == "table" and type(w.type) == "string" and cfg.specialization[w.type] or nil
  if spec ~= nil then
    for k, v in pairs(spec) do info[k] = sb2_util.deepCopy(v) end
  end
  if cfg.assign_faction and info.home_race == nil and type(w) == "table"
      and type(w.species) == "string" and w.species ~= "" then
    info.home_race = w.species
  end
  return info
end

-- Public API (stable)
-- Rasa novej auto stanice (server): `race` patriaca niektorej frakcii ostava; inak deterministicka volba
-- frakcie zo seedu vesmiru a id stanice (docs/auto-stations.md 2.2). factions = sb2_factions config.
function sb2_auto_station.homeRace(factions, world_seed, station_id, race)
  if sb2_faction_state.factionForRace(race, factions) ~= nil then return race end
  local races = {}
  for _, id in ipairs(sb2_util.sortedKeys(factions.factions)) do
    local home = factions.factions[id].home_races
    if home ~= nil and home[1] ~= nil then races[#races + 1] = home[1] end
  end
  if #races == 0 then return race end
  local prng = sb2_prng.new(sb2_prng.hash(world_seed, "home_race", station_id))
  prng:next(); prng:next(); prng:next()
  return races[prng:nextInt(1, #races)]
end

-- Public API (stable)
-- Serverovy strop (volaj iba pre NOVU stanicu s origin = auto). stations = known_stations.
-- Vrati nil (povolene) alebo dovod odmietnutia (string). Nikdy nezahadzuje ticho: volajuci loguje.
function sb2_auto_station.refusal(cfg, stations, station_id)
  if cfg == nil or not cfg.enabled then return "auto_disabled" end
  if type(station_id) ~= "string" or station_id == "" or #station_id > cfg.max_station_id_length
    or station_id:match("^[%w_%-]+$") == nil then
    return "bad_station_id"
  end
  local auto = 0
  for i = 1, #stations do
    if stations[i].origin == sb2_auto_station.ORIGIN then auto = auto + 1 end
  end
  if auto >= cfg.max_auto_stations then return "cap_auto_stations" end
  if #stations >= cfg.max_stations_total then return "cap_total_stations" end
  return nil
end

-- Public API (stable)
-- env = { cfg, world() -> { id, type, terrestrial }, now() -> s, get_property(k), set_property(k, v),
--         is_player(entity_id) -> bool, position() -> {x, y}|nil,
--         ensure_agent(position) -> "present"|"spawned"|nil, err, send_player(entity_id, msg, args) -> bool,
--         log(msg, level) }
function sb2_auto_station.new(env)
  sb2_util.require(type(env) == "table", "auto station requester: env required")
  sb2_auto_station.validateConfig(env.cfg)
  for _, name in ipairs({ "world", "now", "get_property", "set_property", "is_player", "position",
    "ensure_agent", "send_player", "log" }) do
    sb2_util.require(type(env[name]) == "function", "auto station requester: env." .. name .. " must be a function")
  end
  return setmetatable({ env = env, warned = {} }, Requester)
end

-- Internal: log raz na kluc
local function _logOnce(self, key, msg, level)
  if self.warned[key] then return end
  self.warned[key] = true
  self.env.log("[SB2_AUTO_STATION] " .. msg, level)
end

-- Public API (stable)
-- Zavolaj, ked obchodnik nema market stav sveta. ctx = { kind, name, source_id }.
-- Vrati stav: "disabled" | "not_eligible" | "no_player" | "pending" | "requested" | "send_failed".
function Requester:consider(ctx)
  local env, cfg = self.env, self.env.cfg
  if not cfg.enabled then return "disabled" end
  local w = env.world()
  local ok, why = sb2_auto_station.qualify(cfg, w)
  if not ok then
    _logOnce(self, "skip:" .. tostring(why), "world is not eligible for an automatic station (" .. tostring(why)
      .. "), merchants keep FU prices", "info")
    return "not_eligible"
  end
  if not env.is_player(ctx.source_id) then
    _logOnce(self, "noplayer", "merchant opened without a player source, cannot request a station", "info")
    return "no_player"
  end
  if type(w.station_source) ~= "string" and type(w.id) ~= "string" then
    _logOnce(self, "noworldid", "world has no usable id, merchants keep FU prices", "info")
    return "not_eligible"
  end
  local sid = sb2_station.resolveStationId(nil, w.station_source or w.id)
  local now = env.now()
  local rec = env.get_property(sb2_auto_station.PROPERTY)
  if type(rec) == "table" and rec.station_id == sid and type(rec.at) == "number"
    and now >= rec.at and now - rec.at < cfg.retry_seconds then
    return "pending"  -- ine obchodnik / predchadzajuce otvorenie uz zadost poslali
  end
  env.set_property(sb2_auto_station.PROPERTY, { station_id = sid, at = now })  -- najprv znacka, potom prace
  local agent, agent_err = "skipped", nil
  if cfg.spawn_agent then
    local aok, a, aerr = pcall(env.ensure_agent, env.position())
    if aok then agent, agent_err = a, aerr else agent, agent_err = nil, a end
    if agent == nil then
      self.env.log("[SB2_AUTO_STATION] station " .. sid .. ": cannot ensure the station agent ("
        .. tostring(agent_err) .. "); the host will not be able to deliver until a terminal or agent exists", "warn")
    end
  end
  local info = sb2_auto_station.stationInfo(cfg, w)
  local sent = env.send_player(ctx.source_id, sb2_auto_station.MESSAGE, { station_id = sid, info = info })
  if not sent then
    env.set_property(sb2_auto_station.PROPERTY, nil)  -- dalsie otvorenie skusi znova
    self.env.log("[SB2_AUTO_STATION] station " .. sid .. ": cannot message the player, will retry on the next opening", "warn")
    return "send_failed"
  end
  self.env.log("[SB2_AUTO_STATION] " .. tostring(ctx.kind) .. " " .. tostring(ctx.name) .. " requested station " .. sid
    .. " (agent: " .. tostring(agent) .. ", world type " .. tostring(w.type) .. ")", "info")
  return "requested"
end

-- Public API (stable)
-- Requester nad skutocnym enginom (server world kontext NPC / objektu). Vrati nil + dovod, ak
-- chyba nutne API (volajuci zostane na FU cenach). Kazdy OSB / nezakladny call je za type() guardom.
function sb2_auto_station.engineRequester(hcfg, log)
  local cfg = sb2_auto_station.loadConfig()
  if not cfg.enabled then return nil, "disabled" end
  if type(world) ~= "table" or type(world.getProperty) ~= "function" or type(world.setProperty) ~= "function"
    or type(world.sendEntityMessage) ~= "function" then
    return nil, "world property / entity message API not available"
  end
  return sb2_auto_station.new({
    cfg = cfg,
    now = function() return os.time() end,
    get_property = function(k) return world.getProperty(k) end,
    set_property = function(k, v) world.setProperty(k, v) end,
    log = log,
    world = function()
      local w = {}
      if type(world.id) == "function" then w.id = world.id() end
      if type(world.type) == "function" then w.type = world.type() end
      if type(world.terrestrial) == "function" then w.terrestrial = world.terrestrial() end
      -- kontext NPC obchodnika: jeho rasa urcuje frakciu novej stanice (objekty nemaju `npc`)
      if type(npc) == "table" and type(npc.species) == "function" then w.species = npc.species() end
      if w.id == nil then
        -- vanilla: svet nema id; rovnaky generovany kluc ako terminal (objects/sb2_market)
        local id = world.getProperty(sb2_auto_station.WORLD_ID_PROPERTY)
        if (type(id) ~= "string" or id == "") and sb2_auto_station.qualify(cfg, w) then
          id = "world_" .. sb.makeUuid()
          world.setProperty(sb2_auto_station.WORLD_ID_PROPERTY, id)
          log("[SB2_AUTO_STATION] new world id " .. id, "info")
        end
        w.station_source = id
      end
      return w
    end,
    is_player = function(entity_id)
      if entity_id == nil then return false end
      if type(world.entityType) ~= "function" then return true end
      local ok, kind = pcall(world.entityType, entity_id)
      return ok and kind == "player"
    end,
    position = function()
      if type(entity) == "table" and type(entity.position) == "function" then
        local ok, pos = pcall(entity.position)
        if ok and type(pos) == "table" then return pos end
      end
      return { 0, 0 }
    end,
    ensure_agent = function(position)
      -- agent uz existuje (terminal alebo skorsi stagehand): loadUniqueEntity vrati id alebo 0
      if type(world.loadUniqueEntity) == "function" then
        local eid = world.loadUniqueEntity(hcfg.agent_unique_id)
        if type(eid) == "number" and eid ~= 0 then return "present" end
      end
      if type(world.spawnStagehand) ~= "function" then return nil, "world.spawnStagehand not available" end
      local eid = world.spawnStagehand(position, cfg.agent_stagehand_type, { uniqueId = hcfg.agent_unique_id })
      if eid == nil then return nil, "spawnStagehand failed (see engine log)" end
      return "spawned"
    end,
    send_player = function(entity_id, msg, args)
      local ok = pcall(world.sendEntityMessage, entity_id, msg, args)
      return ok
    end,
  })
end

_G["sb2_auto_station"] = sb2_auto_station
return sb2_auto_station
