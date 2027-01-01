-- mod/scripts/sb2_presence.lua
-- Frakcna pritomnost vo svete (docs/content-v05.md 5.2, faza C1): neperzistentne NPC pri hooknutom
-- obchodnikovi, reakcia na reputaciu, odchod. Jadro bez engine API (env je injektovane); engine env
-- dodava engineEnv(). Obsah iba CITA market state (rep_tiers), nikdy nepise do ekonomiky ani reputacie.
-- Used by: sb2_merchant_glue (spawn), sb2_presence_npc (agent), sb2_faction_flag, testy
-- Performance: spawn = event-driven (otvorenie obchodnika), agent = raz za tick_seconds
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
local sb2_station = sb2_load("sb2_station")
local sb2_storage = sb2_load("sb2_storage")
local sb2_trade_report = sb2_load("sb2_trade_report")

local sb2_presence = {}

sb2_presence.CONFIG_PATH = "/configs/sb2_presence.config"
sb2_presence.CONTENT_PATH = "/configs/sb2_content.config"
sb2_presence.STATE_PROPERTY = "sb2_presence_state"     -- { schema_version, owner, spawned = {{id,type}}, killed_at }
sb2_presence.REACTED_PROPERTY = "sb2_presence_reacted" -- { [uuid] = world time }
sb2_presence.MSG_REACT = "sb2.presence.react"
sb2_presence.MSG_DESK = "sb2.presence.official"
-- vlastnik "firma" (stanica hracskej firmy, docs/station-assault.md 6.1): firemne stráže a uradnik
sb2_presence.COMPANY = "@co"
-- = sb2_assault_world.ACTIVE: pocas utoku na svet sa pritomnost nedopina ani nemeni (test to kontroluje)
sb2_presence.ASSAULT_PROPERTY = "sb2_asl_active"

local function _num(v, min) return type(v) == "number" and v >= min end

-- default pre `station_cache_seconds` (starsie configy ho nemaju): ako dlho NPC a vlajka veria nacitanemu
-- vlastnikovi a reputacnym urovniam, ak sa revizia market stavu nezmenila
sb2_presence.STATION_CACHE_SECONDS = 20

-- Public API (stable)
function sb2_presence.validateConfig(cfg)
  local req = sb2_util.require
  req(type(cfg) == "table" and cfg.schema_version == 1, "sb2_presence.config: unsupported schema_version")
  req(type(cfg.max_npcs) == "table" and _num(cfg.max_npcs.foreign_world, 0) and cfg.max_npcs.foreign_world <= 8,
    "sb2_presence.config: max_npcs.foreign_world must be 0..8")
  req(type(cfg.npc_slots) == "table" and type(cfg.npc_slots.foreign_world) == "table"
    and type(cfg.npc_roles) == "table", "sb2_presence.config: npc_slots and npc_roles required")
  for _, slot in ipairs(cfg.npc_slots.foreign_world) do
    req(type(slot.type) == "string" and cfg.npc_roles[slot.type] ~= nil and _num(slot.count, 0),
      "sb2_presence.config: slot needs a type from npc_roles and a count")
  end
  if cfg.station_cache_seconds == nil then cfg.station_cache_seconds = sb2_presence.STATION_CACHE_SECONDS end
  for _, key in ipairs({ "station_cache_seconds", "respawn_cooldown_seconds", "idle_despawn_seconds", "tick_seconds", "react_radius",
    "idle_radius", "react_cooldown_seconds", "react_timeout_seconds", "gossip_delay_seconds", "player_built_radius", "line_variants", "armor_tier_max" }) do
    req(_num(cfg[key], 0), "sb2_presence.config: " .. key .. " must be a number >= 0")
  end
  req(type(cfg.spawn_offsets) == "table" and #cfg.spawn_offsets >= 1, "sb2_presence.config: spawn_offsets required")
  req(type(cfg.exclude_world_prefixes) == "table", "sb2_presence.config: exclude_world_prefixes required")
  req(type(cfg.attack) == "table" and type(cfg.attack.enabled) == "boolean" and type(cfg.attack.tier) == "string",
    "sb2_presence.config: attack.enabled and attack.tier required")
  req(type(cfg.situations) == "table" and cfg.situations.neutral ~= nil and type(cfg.gossip_situations) == "table",
    "sb2_presence.config: situations and gossip_situations required")
  req(type(cfg.factions) == "table" and type(cfg.neutral_flag) == "table" and type(cfg.neutral_flag.image) == "string"
    and type(cfg.armor_fallback) == "string", "sb2_presence.config: factions, neutral_flag, armor_fallback required")
  for id, f in pairs(cfg.factions) do
    req(type(f.flag) == "string" and type(f.armor) == "string", "sb2_presence.config: factions." .. id .. " needs flag and armor")
  end
  local co = cfg.company
  if co ~= nil then
    req(type(co) == "table" and cfg.npc_roles[co.guard_type] ~= nil and cfg.npc_roles[co.official_type] ~= nil,
      "sb2_presence.config: company.guard_type and company.official_type must be npc_roles")
    req(_num(co.default_guards, 0) and _num(co.guard_max, 0) and co.guard_max <= 3 and co.default_guards <= co.guard_max,
      "sb2_presence.config: company.default_guards <= company.guard_max <= 3")
    req(type(co.species) == "string" and type(co.species_allowed) == "table" and type(co.armor) == "string"
      and type(co.color_index) == "table", "sb2_presence.config: company needs species, species_allowed, armor, color_index")
  end
  return cfg
end

-- Public API (stable): validovany config alebo nil, ked je obsah / cast vypnuta
function sb2_presence.loadConfig()
  local content = sb2_config.load(sb2_presence.CONTENT_PATH)
  sb2_util.require(content.schema_version == 1 and type(content.parts) == "table", "sb2_content.config is invalid")
  if content.enabled ~= true or content.parts.presence ~= true then return nil end
  return sb2_presence.validateConfig(sb2_config.load(sb2_presence.CONFIG_PATH))
end

-- Public API (stable): z market state -> { owner, tiers = { uuid = tier }, day } alebo nil (bez reputacie).
-- Stanica firmy (power_rows.co z dorucenia): owner = COMPANY, members = { uuid = true }, company = riadok `co`.
function sb2_presence.stationInfo(state)
  local pr = type(state) == "table" and state.power_rows or nil
  if type(pr) == "table" and type(pr.co) == "table" and type(pr.home) == "table" then
    local members = {}
    for _, u in ipairs(pr.home.uuids or {}) do members[u] = true end
    return { owner = sb2_presence.COMPANY, tiers = {}, members = members, company = pr.co, day = state.day_index }
  end
  local rt = type(state) == "table" and state.rep_tiers or nil
  if type(rt) ~= "table" then return nil end
  return { owner = rt.owner, tiers = rt.by_uuid or {}, day = state.day_index }
end

-- Public API (stable)
function sb2_presence.situation(cfg, tier)
  return cfg.situations[tier] or cfg.situations.neutral
end

-- Public API (stable): "attack" (jediny hrac), "attack_one" (F33), "warn" alebo nil (otazka 4)
function sb2_presence.hostility(cfg, tier, player_count, has_f33)
  if tier ~= cfg.attack.tier then return nil end
  if not cfg.attack.enabled then return "warn" end
  if player_count == 1 then return "attack" end
  if has_f33 then return "attack_one" end
  return "warn"
end

local function _read(env)
  local s = env.get(sb2_presence.STATE_PROPERTY)
  if type(s) ~= "table" or s.schema_version ~= 1 or type(s.spawned) ~= "table" then
    s = { schema_version = 1, spawned = {} }
  end
  return s
end

local function _excluded(cfg, world_id)
  for _, prefix in ipairs(cfg.exclude_world_prefixes) do
    if type(world_id) == "string" and world_id:sub(1, #prefix) == prefix then return true end
  end
  return false
end

-- Public API (stable)
-- Doplni pritomnost do stropu. info = stationInfo. env = { get, set, now, world_id, alive(id, type), dismiss(id),
-- position() -> {x,y}, player_built(pos, r), resolve(pos), spawn(pos, species, type, level, seed, params), level(),
-- home_race(faction), log(msg, level) }. Vrati pocet novych NPC a dovod, preco pripadne nic.
-- Public API (stable): sloty pritomnosti pre vlastnika: frakcia = npc_slots.foreign_world, firma = stráže podla
-- urovne posadky z okupacie (inak company.default_guards, 0..guard_max) + uradnik
function sb2_presence.slotsFor(cfg, info)
  if info == nil or info.owner ~= sb2_presence.COMPANY then return cfg.npc_slots.foreign_world end
  local co = cfg.company
  local g = type(info.company) == "table" and tonumber(info.company.garrison) or nil
  if g == nil then g = co.default_guards end
  g = math.max(0, math.min(co.guard_max, math.floor(g)))
  return { { type = co.guard_type, count = g }, { type = co.official_type, count = 1 } }
end

-- Internal: species firemnych NPC (vanilla humanoid zakladatela, inak neutralny default)
local function _companySpecies(cfg, info)
  local want = type(info.company) == "table" and info.company.species or nil
  for _, s in ipairs(cfg.company.species_allowed) do if s == want then return want end end
  return cfg.company.species
end

function sb2_presence.spawn(env, cfg, info)
  -- utok na tento svet: stráže bojuju alebo lezia, nic sa nedopina ani neodvolava (docs/station-assault.md 3.2)
  local busy = env.get(sb2_presence.ASSAULT_PROPERTY)
  if busy ~= nil then return 0, "assault" end
  local s = _read(env)
  local owner = info and info.owner or nil
  if owner == sb2_presence.COMPANY and cfg.company == nil then owner = nil end
  local slots = sb2_presence.slotsFor(cfg, info)
  local want = {}
  for _, slot in ipairs(slots) do want[slot.type] = (want[slot.type] or 0) + slot.count end
  local alive, have = {}, {}
  for i = 1, #s.spawned do
    local e = s.spawned[i]
    if type(e) == "table" and env.alive(e.id, e.type) then
      -- iny vlastnik alebo nizsia posadka: prebytocne NPC odidu
      if owner ~= nil and s.owner == owner and (have[e.type] or 0) < (want[e.type] or 0) then
        alive[#alive + 1] = e
        have[e.type] = (have[e.type] or 0) + 1
      else
        env.dismiss(e.id)
      end
    end
  end
  if s.owner ~= owner then s.killed_at = nil end
  s.owner, s.spawned = owner, alive
  local reason = nil
  if owner == nil or (owner ~= sb2_presence.COMPANY and cfg.factions[owner] == nil) then reason = "no_owner"
  elseif _excluded(cfg, env.world_id()) then reason = "excluded_world"
  elseif s.killed_at ~= nil and env.now() >= s.killed_at and env.now() - s.killed_at < cfg.respawn_cooldown_seconds then
    reason = "cooldown"
  end
  local origin = reason == nil and env.position() or nil
  if reason == nil and env.player_built(origin, cfg.player_built_radius) then reason = "player_built" end
  local added = 0
  if reason == nil then
    local company = owner == sb2_presence.COMPANY
    local species = company and _companySpecies(cfg, info) or env.home_race(owner) or cfg.armor_fallback
    local pinfo = { faction = owner }
    if company then pinfo.company = { name = info.company.name, color = info.company.color, species = species } end
    for _, slot in ipairs(slots) do
      for _ = (have[slot.type] or 0) + 1, slot.count do
        if #s.spawned >= cfg.max_npcs.foreign_world then break end
        local n = #s.spawned + 1
        local dx = cfg.spawn_offsets[(n - 1) % #cfg.spawn_offsets + 1]
        local at = { origin[1] + dx, origin[2] + 1 }
        local params = { scriptConfig = { sb2_presence = pinfo } }
        local ok, id = pcall(env.spawn, env.resolve(at) or origin, species, slot.type, env.level(), n, params)
        if ok and id ~= nil then
          s.spawned[n] = { id = id, type = slot.type }
          added = added + 1
        else
          env.log("cannot spawn " .. slot.type .. " (" .. species .. "): " .. tostring(id), "warn")
        end
      end
    end
  end
  env.set(sb2_presence.STATE_PROPERTY, s)
  return added, reason
end

local Agent = {}
Agent.__index = Agent

-- Public API (stable)
-- Spravanie jedneho NPC. env = { get, set, now, station() -> stationInfo|nil, players(radius) -> {ids},
-- player_count(), uuid(id), send(id, msg, args) -> promise|nil, say(text), leave(), attack(id, kind), calm(),
-- has_f33(), level(), log(msg, level) }
function sb2_presence.newAgent(env, cfg, faction, npc_type)
  local role = cfg.npc_roles[npc_type]
  sb2_util.require(role ~= nil, "presence agent: unknown npc type " .. tostring(npc_type))
  return setmetatable({ env = env, cfg = cfg, faction = faction, role = role, t = 0, idle = 0, gone = false,
    pending = {} }, Agent)
end

function Agent:_leave()
  if self.gone then return end
  self.gone = true
  self.env.leave()
end

-- Internal: dokoncene odpovede klientov -> bublina; klient bez odpovede = NPC mlci
function Agent:_poll()
  local now, keep = self.env.now(), {}
  for _, p in ipairs(self.pending) do
    if p.promise == nil then
      if now < p.at then
        keep[#keep + 1] = p
      else
        p.promise = self.env.send(p.id, sb2_presence.MSG_REACT, p.args)
        p.at = now
        if p.promise ~= nil then keep[#keep + 1] = p end
      end
    elseif p.promise:finished() then
      if p.promise:succeeded() then
        local r = p.promise:result()
        if type(r) == "table" and type(r.text) == "string" then self.env.say(r.text) end
        if type(r) == "table" and r.gossip == true and not p.args.gossip then
          local args = sb2_util.deepCopy(p.args)
          args.gossip = true
          keep[#keep + 1] = { id = p.id, args = args, at = now + self.cfg.gossip_delay_seconds }
        end
      end
    elseif now - p.at <= self.cfg.react_timeout_seconds then
      keep[#keep + 1] = p
    end
  end
  self.pending = keep
end

-- Internal: pozdrav / varovanie raz za cooldown a hraca
function Agent:_react(id, info)
  local env, cfg = self.env, self.cfg
  local uuid = env.uuid(id)
  if type(uuid) ~= "string" or uuid == "" then return end
  local tier = info.tiers[uuid] or "neutral"
  if self.faction == sb2_presence.COMPANY then tier = (info.members or {})[uuid] and "member" or "outsider" end
  local how = self.role.attacks and sb2_presence.hostility(cfg, tier, env.player_count(), env.has_f33()) or nil
  if how == "attack" or how == "attack_one" then
    self.hostile_now = true
    env.attack(id, how)
  end
  local reacted = env.get(sb2_presence.REACTED_PROPERTY)
  if type(reacted) ~= "table" then reacted = {} end
  local now = env.now()
  local last = reacted[uuid]
  if last ~= nil and now >= last and now - last < cfg.react_cooldown_seconds then return end
  for k, at in pairs(reacted) do
    if now - at >= cfg.react_cooldown_seconds or now < at then reacted[k] = nil end
  end
  reacted[uuid] = now
  env.set(sb2_presence.REACTED_PROPERTY, reacted)
  local args = { v = 1, role = self.role.role, faction = self.faction, tier = tier,
    station_id = info.station_id, day = info.day, company = info.company and info.company.name or nil }
  self:ask(id, sb2_presence.MSG_REACT, args)
end

-- Public API (stable): volaj z update(dt) NPC
function Agent:update(dt)
  if self.gone then return end
  self.t = self.t + dt
  if self.t < self.cfg.tick_seconds then return end
  local elapsed = self.t
  self.t = 0
  self:_poll()
  local info = self.env.station()
  if info == nil or info.owner ~= self.faction then self:_leave() return end
  local near = self.env.players(self.cfg.idle_radius)
  self.idle = #near == 0 and self.idle + elapsed or 0
  if self.idle >= self.cfg.idle_despawn_seconds then self:_leave() return end
  if not self.role.greets then return end
  self.hostile_now = false
  for _, id in ipairs(self.env.players(self.cfg.react_radius)) do self:_react(id, info) end
  if self.hostile and not self.hostile_now then self.env.calm() end
  self.hostile = self.hostile_now
end

-- Public API (stable): posle spravu hracovi a odpoved povie ako bublinu
function Agent:ask(id, msg, args)
  local promise = self.env.send(id, msg, args)
  if promise ~= nil then self.pending[#self.pending + 1] = { id = id, args = args, promise = promise, at = self.env.now() } end
end

-- Public API (stable): args pre sb2.presence.official (interakcia s uradnikom) alebo nil
function Agent:deskArgs(source_id)
  local info = self.env.station()
  local uuid = self.env.uuid(source_id)
  if info == nil or type(uuid) ~= "string" then return nil end
  if self.faction == sb2_presence.COMPANY then
    -- firemny uradnik: stav stanice (okupacia, nepokoje, posadka, clo), ziadny obchod frakcie
    local c = info.company or {}
    return { v = 1, faction = self.faction, tier = (info.members or {})[uuid] and "member" or "outsider", day = info.day,
      level = self.env.level(), company = c.name, status = c.status, u = c.u, garrison = c.garrison, tariff = c.tariff }
  end
  return { v = 1, faction = self.faction, tier = info.tiers[uuid] or "neutral", day = info.day,
    level = self.env.level(), station_id = info.station_id }
end

-- Public API (stable): zabitie NPC zastavi dopinanie na respawn_cooldown_seconds
function sb2_presence.markKilled(env)
  local s = _read(env)
  s.killed_at = env.now()
  env.set(sb2_presence.STATE_PROPERTY, s)
end

-- Internal: market state tohto sveta (ako sb2_merchant_glue), nil ak svet nie je stanica
local function _engineMarketState()
  local hcfg = sb2_config.load("/configs/sb2_host.config")
  local uid = world.getProperty(hcfg.agent_uid_property)
  if type(uid) ~= "string" or uid == "" then return nil end
  local wid = sb2_presence.worldId()
  if type(wid) ~= "string" or wid == "" then return nil end
  local station_id = sb2_station.resolveStationId(nil, wid)
  return world.getProperty(sb2_storage.marketKey(station_id, uid)), station_id
end

-- Public API (stable)
-- Cache stationInfo (docs/performance-baseline.md): market state stanice je velky a world.getProperty ho cely
-- konvertuje, NPC sa pytaju kazdu sekundu. Znovu sa cita iba ked sa zmeni revizia (get_rev, zvysi ju agent po
-- obchode / zmene), po `ttl` sekundach (denna dodavka reviziu nemusi zvysit) alebo na vyziadanie (fresh).
-- opts = { read() -> info|nil, get_rev() -> any, now() -> sekundy, ttl }. Vrati objekt s :get(fresh).
function sb2_presence.newStationCache(opts)
  local c = { read = opts.read, get_rev = opts.get_rev, now = opts.now, ttl = opts.ttl, have = false, reads = 0 }
  function c:get(fresh)
    local now = self.now()
    local rok, rev = pcall(self.get_rev)
    if not rok then rev = nil end
    if not fresh and self.have and self.rev == rev and now >= self.at and now - self.at < self.ttl then return self.info end
    self.info, self.rev, self.at, self.have = self.read(), rev, now, true
    self.reads = self.reads + 1
    return self.info
  end
  return c
end

-- Public API (stable): identita sveta v server kontexte
function sb2_presence.worldId()
  if type(world.id) == "function" then return world.id() end
  return world.getProperty("sb2_world_id")
end

-- Internal: stationInfo z market stavu sveta (drahe: cely stav sa konvertuje)
local function _engineReadStation()
  local ok, state, station_id = pcall(_engineMarketState)
  if not ok then
    sb.logWarn((("[SB2_PRESENCE] cannot read the station state: " .. tostring(state)):gsub("%%", "%%%%")))
    return nil
  end
  local info = sb2_presence.stationInfo(state)
  if info ~= nil then info.station_id = station_id end
  return info
end

local engine_cache = nil  -- per entita (kazdy skript ma vlastny Lua stav)

-- Public API (stable): stationInfo tohto sveta pre NPC a vlajku (nil pri chybe / neznamej stanici). Vysledok je
-- z cache (newStationCache), nemenit ho. fresh = true vynuti nove citanie (vlajka na spravu obchodnika).
function sb2_presence.engineStation(fresh)
  if engine_cache == nil then
    local ttl = sb2_presence.STATION_CACHE_SECONDS
    local cok, cfg = pcall(sb2_presence.loadConfig)
    if cok and type(cfg) == "table" then ttl = cfg.station_cache_seconds end
    engine_cache = sb2_presence.newStationCache({ read = _engineReadStation, ttl = ttl,
      get_rev = function() return world.getProperty(sb2_trade_report.REV_PROPERTY) end,
      now = function() return world.time() end })
  end
  return engine_cache:get(fresh == true)
end

local function _log(msg, level)
  local text = ("[SB2_PRESENCE] " .. msg):gsub("%%", "%%%%")
  if level == "warn" then sb.logWarn(text) else sb.logInfo(text) end
end

-- Public API (stable): env pre spawn v server kontexte obchodnika
function sb2_presence.engineEnv(cfg)
  return {
    get = function(k) return world.getProperty(k) end,
    set = function(k, v) world.setProperty(k, v) end,
    now = function() return world.time() end,
    world_id = function() return sb2_presence.worldId() end,
    alive = function(id, npc_type)
      return type(id) == "number" and world.entityExists(id) and world.entityType(id) == "npc" and world.npcType(id) == npc_type
    end,
    dismiss = function(id) world.callScriptedEntity(id, "sb2_presence_dismiss") end,
    position = function() return entity.position() end,
    player_built = function(p, r) return world.isPlayerModified({ p[1] - r, p[2] - r, p[1] + r, p[2] + r }) end,
    resolve = function(pos)
      return world.resolvePolyCollision({ { -0.75, -2.5 }, { 0.75, -2.5 }, { 0.75, 1.5 }, { -0.75, 1.5 } }, pos, 4)
    end,
    spawn = function(pos, species, npc_type, level, seed, params)
      return world.spawnNpc(pos, species, npc_type, level, seed, params)
    end,
    level = function() return world.threatLevel() end,
    home_race = function(f)
      local row = sb2_config.load("/configs/sb2_factions.config").factions[f]
      return row and row.home_races and row.home_races[1] or nil
    end,
    log = _log,
  }
end

-- Public API (stable)
-- Vola merchant glue po uspesnom otvoreni obchodnika na stanici s market state.
function sb2_presence.onMerchant(state)
  local cfg = sb2_presence.loadConfig()
  if cfg == nil then return end
  local added = sb2_presence.spawn(sb2_presence.engineEnv(cfg), cfg, sb2_presence.stationInfo(state))
  if added > 0 then _log("spawned " .. added .. " faction NPC(s)") end
  for _, id in ipairs(world.objectQuery(entity.position(), 100, { name = "sb2_faction_flag" })) do
    world.sendEntityMessage(id, "sb2.flag.refresh")
  end
end

_G["sb2_presence"] = sb2_presence
return sb2_presence
