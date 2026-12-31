-- mod/scripts/sb2_convoy_risk.lua
-- Riziko prepadu konvoja a abstraktna strata (docs/convoy-escort.md 3, faza A): zdroje rizika
-- (gang / vojna / blokada / base), kombinacia 1 - Π(1 - p), deterministicky hod v den prichodu a
-- cenovy event straty. Cisty modul nad universe + faction stavom; nic nezapisuje (jediny zapisovatel
-- konvoja je sb2_trade_flow).
-- Used by: sb2_trade_flow, sb2_economy_day (config), sb2_convoy_view (predpoved), testy
-- Performance: cold path (day tick): O(vojny * stanice) na konvoj, jeden PRNG hod na konvoj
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
local sb2_prng = sb2_load("sb2_prng")
local sb2_faction_state = sb2_load("sb2_faction_state")
local sb2_station = sb2_load("sb2_station")

local sb2_convoy_risk = {}

sb2_convoy_risk.CONFIG_PATH = "/configs/sb2_escort.config"

local PROBABILITIES = { risk = { "base_risk", "max_risk", "war_risk", "blockade_risk", "gang_loss_factor" },
  losses = { "lost_price_max" } }
local NUMBERS = { risk = { vendetta_mult = 0, war_max_factions = 0 },
  losses = { max_losses_per_day = 0, lost_price_factor = 0, lost_price_days = 1 } }
-- poradie pri remize najvacsieho zdroja
local KIND_ORDER = { gang = 1, war = 2, blockade = 3, base = 4 }

-- Public API (stable)
-- Validacia configu; chyba pomenuje pole (no silent failures).
function sb2_convoy_risk.validateConfig(cfg)
  sb2_util.require(type(cfg) == "table" and cfg.schema_version == 1, "escort config: schema_version must be 1")
  sb2_util.require(type(cfg.enabled) == "boolean", "escort config: 'enabled' must be a boolean")
  for _, block in ipairs({ "risk", "losses" }) do
    local t = cfg[block]
    sb2_util.require(type(t) == "table", "escort config: '" .. block .. "' must be an object")
    local known = { enabled = block == "losses" or nil }
    for _, name in ipairs(PROBABILITIES[block]) do
      known[name] = true
      sb2_util.require(type(t[name]) == "number" and t[name] >= 0 and t[name] <= 1,
        "escort config: '" .. block .. "." .. name .. "' must be a number in 0..1")
    end
    for name, minimum in pairs(NUMBERS[block]) do
      known[name] = true
      sb2_util.require(type(t[name]) == "number" and t[name] >= minimum,
        "escort config: '" .. block .. "." .. name .. "' must be a number >= " .. minimum)
    end
    for name in pairs(t) do
      sb2_util.require(known[name], "escort config: unknown field '" .. block .. "." .. tostring(name) .. "'")
    end
  end
  sb2_util.require(type(cfg.losses.enabled) == "boolean", "escort config: 'losses.enabled' must be a boolean")
  return true
end

-- Public API (stable)
function sb2_convoy_risk.loadConfig()
  local cfg = sb2_config.load(sb2_convoy_risk.CONFIG_PATH)
  sb2_convoy_risk.validateConfig(cfg)
  return cfg
end

-- Public API (stable)
-- Riziko a straty bezia? Vypnute (enabled alebo losses.enabled = false) = konvoje presne ako bez modulu.
function sb2_convoy_risk.active(cfg)
  return cfg ~= nil and cfg.enabled == true and cfg.losses.enabled == true
end

-- Public API (stable)
-- Zdroj s najvacsou pravdepodobnostou (alebo nil).
function sb2_convoy_risk.mainSource(risk)
  local best = nil
  for i = 1, #(risk and risk.src or {}) do
    local s = risk.src[i]
    if best == nil or s.p > best.p or (s.p == best.p and (KIND_ORDER[s.k] or 9) < (KIND_ORDER[best.k] or 9)) then
      best = s
    end
  end
  return best
end

-- Public API (stable)
-- inputs = { blocked_by = faction|nil, war = { { f, at } }, gangs = { { id, raid_chance, strength,
-- vendetta, at } } } -> { p, src = { { k, p, [id|f], [at] } } } alebo nil (ziadny zdroj).
function sb2_convoy_risk.compute(cfg, inputs)
  local r = cfg.risk
  local src = {}
  local function add(k, p, extra)
    if p > 0 then
      extra.k, extra.p = k, math.min(1, p)
      src[#src + 1] = extra
    end
  end
  for _, g in ipairs(inputs.gangs or {}) do
    add("gang", r.gang_loss_factor * g.raid_chance * g.strength * (g.vendetta and r.vendetta_mult or 1),
      { id = g.id, at = g.at })
  end
  local wars = inputs.war or {}
  for i = 1, math.min(#wars, r.war_max_factions) do add("war", r.war_risk, { f = wars[i].f, at = wars[i].at }) end
  if inputs.blocked_by then add("blockade", r.blockade_risk, { f = inputs.blocked_by }) end
  add("base", r.base_risk, {})
  local survive = 1
  for i = 1, #src do survive = survive * (1 - src[i].p) end
  local p = math.min(r.max_risk, 1 - survive)
  if p <= 0 then return nil end
  return { p = p, src = src }
end

-- Internal
local function _systemKey(rec)
  if rec.system_key then return rec.system_key end
  if type(rec.world_coords) == "table" and #rec.world_coords >= 3 then return sb2_station.systemKey(rec.world_coords) end
  return nil
end

-- Internal: Cebysev v X/Y (ako FIS neighbour_distance)
local function _near(a, b, limit)
  local x, y = a.world_coords, b.world_coords
  if type(x) ~= "table" or type(y) ~= "table" or #x < 2 or #y < 2 then return false end
  return math.max(math.abs(x[1] - y[1]), math.abs(x[2] - y[2])) <= limit
end

-- Internal: nepriatelia frakcie konvoja, ktorych sfera zasahuje trasu (zdroj, ciel, susedne stanice)
local function _warEnemies(universe, convoy, src, dst, ctx)
  local fs, fcfg = ctx.faction_state, ctx.factions
  local own = fs and fs.factions[convoy.faction]
  if own == nil or not sb2_faction_state.isActive(fs, convoy.faction, fcfg) then return {} end
  local enemies = {}
  for fid, f in pairs(fs.factions) do
    if fid == own.at_war_with or f.at_war_with == convoy.faction then
      if sb2_faction_state.isActive(fs, fid, fcfg) then enemies[fid] = true end
    end
  end
  if next(enemies) == nil then return {} end
  local found = {}
  local function mark(rec, at)
    local owner = rec and sb2_faction_state.sphereOwner(fs, rec.station_id, fcfg)
    if owner and enemies[owner] and found[owner] == nil then found[owner] = at end
  end
  mark(dst, "dest")
  mark(src, "source")
  local limit = fcfg.thresholds.neighbour_distance
  for i = 1, #universe.known_stations do
    local rec = universe.known_stations[i]
    if (src and _near(rec, src, limit)) or (dst and _near(rec, dst, limit)) then mark(rec, "near") end
  end
  local out = {}
  for _, fid in ipairs(sb2_util.sortedKeys(found)) do out[#out + 1] = { f = fid, at = found[fid] } end
  return out
end

-- Internal: blokada tej frakcie v systeme zdroja/ciela este trva
local function _stillBlocked(convoy, src, dst, day, ctx)
  if not convoy.blocked_by or not ctx.faction_state then return nil end
  local a, b = src and _systemKey(src), dst and _systemKey(dst)
  for _, ev in ipairs(sb2_faction_state.activeEvents(ctx.faction_state, day, "blockade")) do
    if ev.faction == convoy.blocked_by and (ev.regional_key == a or ev.regional_key == b) then return ev.faction end
  end
  return nil
end

-- Internal
local function _stations(universe, convoy)
  local src, dst
  for i = 1, #universe.known_stations do
    local rec = universe.known_stations[i]
    if rec.station_id == convoy.source_station then src = rec end
    if rec.station_id == convoy.dest_station then dst = rec end
  end
  return src, dst
end

-- Public API (stable)
-- Riziko konvoja pre stav galaxie v den `day` (odchod aj prepocet pri prichode) alebo nil.
-- ctx = { risk_cfg, factions, faction_state, [gang_sources = fn(src_rec, dst_rec, day)] }.
-- Gangy (27) este nie su implementovane: bez ctx.gang_sources prispievaju 0.
function sb2_convoy_risk.assess(universe, convoy, day, ctx, at_departure)
  local src, dst = _stations(universe, convoy)
  local blocked = at_departure and convoy.blocked_by or _stillBlocked(convoy, src, dst, day, ctx)
  return sb2_convoy_risk.compute(ctx.risk_cfg, {
    blocked_by = blocked,
    war = _warEnemies(universe, convoy, src, dst, ctx),
    gangs = ctx.gang_sources and ctx.gang_sources(src, dst, day) or nil,
  })
end

-- Public API (stable)
-- Deterministicky hod [0, 1) pre konvoj. Sucin dvoch zahriatych vystupov s roznym poradim vstupov:
-- jeden LCG vystup je pre po sebe iduce id takmer linearny.
function sb2_convoy_risk.roll(world_seed, convoy_id)
  local function draw(seed)
    local prng = sb2_prng.new(seed)
    prng:next(); prng:next(); prng:next()
    return prng:next()
  end
  return (draw(sb2_prng.hash(world_seed, "convoy_raid", convoy_id))
    * draw(sb2_prng.hash(convoy_id, "raid2", world_seed)) * 1000) % 1
end

-- Public API (stable)
-- Pravdepodobnost straty v den prichodu BEZ hodu: p = min(zmrazene, prepocitane) a hlavny zdroj
-- (pri p = 0 nil). Pouziva ju aj predpoved (docs/galactic-almanac.md 3.2): vysledok hodu sa nesmie uniknut.
function sb2_convoy_risk.odds(universe, convoy, day, ctx)
  local now = sb2_convoy_risk.assess(universe, convoy, day, ctx, false)
  local p = math.min(convoy.risk.p, now and now.p or 0)
  if p <= 0 then return 0, nil end
  return p, sb2_convoy_risk.mainSource(now)
end

-- Public API (stable)
-- Vyhodnotenie konvoja s rizikom v den prichodu: p = min(zmrazene, prepocitane). Vrati
-- lost (bool), p, pricina (zdroj aktualneho rizika; pri p = 0 nil).
function sb2_convoy_risk.evaluate(universe, convoy, day, ctx)
  local p, by = sb2_convoy_risk.odds(universe, convoy, day, ctx)
  if p <= 0 then return false, 0, nil end
  return sb2_convoy_risk.roll(universe.world_seed, convoy.id) < p, p, by
end

-- Public API (stable)
-- Cena: o kolko (0..lost_price_max) zdvihne strata konvoja cenu v cieli.
function sb2_convoy_risk.lossMagnitude(cfg, magnitude)
  return math.min(cfg.losses.lost_price_max, magnitude * cfg.losses.lost_price_factor)
end

-- Public API (stable)
-- Regional event straty pre hook-inbox ciela. names = itemy konvoja, from_name = nazov zdroja.
function sb2_convoy_risk.lossEvent(cfg, convoy, names, from_name, by)
  local key, params = "reason.convoy_lost", { { value = from_name } }
  if by and (by.k == "war" or by.k == "blockade") then
    key = "reason.convoy_lost_" .. by.k
    params[2] = { i18n = "faction." .. by.f }
  elseif by and by.k == "gang" then
    key = "reason.convoy_lost_gang"
    params[2] = { value = by.id }
  end
  return { type = "regional_event", label = "convoy_lost_" .. convoy.category,
    magnitude = sb2_convoy_risk.lossMagnitude(cfg, convoy.magnitude), categories = { convoy.category },
    items = names, day = convoy.arrive_day, expires_day = convoy.arrive_day + cfg.losses.lost_price_days,
    reason = { key = key, params = params } }
end

_G["sb2_convoy_risk"] = sb2_convoy_risk
return sb2_convoy_risk
