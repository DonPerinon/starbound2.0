-- mod/scripts/sb2_gossip.lua
-- Pohlad na Galaxy Event Log z pozicie jednej stanice (docs/station-gossip.md 4): platnost, dosah, skore a
-- poradie zaznamov, sanitizacia mien. Cisty modul bez engine API (suradnice a vplyv dostane v ctx).
-- G1 ho pouziva pre suhrn "od poslednej navstevy"; ambientne klebety (G2) pouziju tie iste filtre.
-- Used by: sb2_gossip_visits, sb2_visit_summary, testy
-- Performance: cold path (raz za prichod na stanicu), O(zaznamy^2) pri <= 100 zaznamoch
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
local sb2_eventlog_view = sb2_load("sb2_eventlog_view")
local sb2_faction_state = sb2_load("sb2_faction_state")

local sb2_gossip = {}

sb2_gossip.CONFIG_PATH = "/configs/sb2_gossip.config"
sb2_gossip.SCHEMA_VERSION = 1

local SCOPES = { ["local"] = true, regional = true, galactic = true }
-- vahy blizkosti (doc 4.3)
local LOCALITY = { here = 1.0, near = 0.7, region = 0.4, faction = 0.5, galactic = 0.25 }

-- Public API (stable)
function sb2_gossip.validateConfig(cfg)
  sb2_util.require(type(cfg) == "table" and cfg.schema_version == sb2_gossip.SCHEMA_VERSION,
    "sb2_gossip.config: unsupported schema_version " .. tostring(type(cfg) == "table" and cfg.schema_version))
  sb2_util.require(type(cfg.enabled) == "boolean", "sb2_gossip.config: enabled must be a boolean")
  local function num(section, key, min)
    local v = type(cfg[section]) == "table" and cfg[section][key] or nil
    sb2_util.require(type(v) == "number" and v >= min, "sb2_gossip.config: " .. section .. "." .. key .. " must be a number >= " .. min)
  end
  num("select", "radius", 0)
  for _, key in ipairs({ "w_sev", "max_age_days" }) do
    local list = cfg.select[key]
    sb2_util.require(type(list) == "table" and #list == 3, "sb2_gossip.config: select." .. key .. " must have 3 numbers")
    for i = 1, 3 do
      sb2_util.require(type(list[i]) == "number" and list[i] > 0, "sb2_gossip.config: select." .. key .. " must be positive")
    end
  end
  sb2_util.require(type(cfg.summary) == "table" and type(cfg.summary.enabled) == "boolean",
    "sb2_gossip.config: summary.enabled must be a boolean")
  for key, min in pairs({ delay = 0, min_days = 0, lines = 1, visits_max = 1, limit = 1, line_chars = 10,
    name_chars = 4, reply_timeout = 1 }) do
    num("summary", key, min)
  end
  sb2_util.require(type(cfg.types) == "table", "sb2_gossip.config: types must be a table")
  for t, def in pairs(cfg.types) do
    sb2_util.require(type(def) == "table" and SCOPES[def.scope],
      "sb2_gossip.config: types." .. tostring(t) .. ".scope must be local, regional or galactic")
    if def.supersedes ~= nil then
      sb2_util.require(type(def.supersedes) == "table" and (type(def.match) == "table" or type(def.match_pair) == "table"),
        "sb2_gossip.config: types." .. tostring(t) .. ".supersedes needs match or match_pair")
    end
  end
  return cfg
end

-- Public API (stable)
function sb2_gossip.loadConfig()
  return sb2_gossip.validateConfig(sb2_config.load(sb2_gossip.CONFIG_PATH))
end

-- Public API (stable)
-- Meno zvonka (planeta, item, hrac): bez farebnych kodov ^...; a znakov < > (rec NPC nahradza <tag>),
-- orezane na max_chars znakov. Vrati nil pre nie-string alebo prazdny vysledok.
function sb2_gossip.sanitize(name, max_chars)
  if type(name) ~= "string" then return nil end
  local out = name:gsub("%^[^;^]*;", ""):gsub("[<>%^]", "")
  out = out:gsub("%s+", " "):match("^ ?(.-) ?$")
  if out == "" then return nil end
  return sb2_eventlog_view.truncate(out, max_chars or 24)
end

-- Public API (stable)
-- Dominantna frakcia stanice z riadku vplyvu { faction = share }; nil bez kladneho podielu.
function sb2_gossip.dominantFaction(row)
  if type(row) ~= "table" then return nil end
  local best, share = nil, 0
  local keys = sb2_util.sortedKeys(row)
  for i = 1, #keys do
    local v = row[keys[i]]
    -- mocnost hraca ("@co") nie je frakcia
    if type(v) == "number" and v > share and not sb2_faction_state.isPowerKey(keys[i]) then best, share = keys[i], v end
  end
  return best
end

-- Public API (stable)
-- Cebysevova vzdialenost dvoch suradnic { location = {x,y,z} } v rovine X,Y; nil = neznama.
function sb2_gossip.distance(a, b)
  if type(a) ~= "table" or type(b) ~= "table" or type(a.location) ~= "table" or type(b.location) ~= "table" then
    return nil
  end
  return math.max(math.abs(a.location[1] - b.location[1]), math.abs(a.location[2] - b.location[2]))
end

-- Internal: hodnoty subjektov s prefixom ("st:", "fac:", "pl:")
local function _subjects(rec, prefix)
  local out = {}
  local sub = type(rec.sub) == "table" and rec.sub or {}
  for i = 1, #sub do
    local s = sub[i]
    if type(s) == "string" and s:sub(1, #prefix) == prefix then out[#out + 1] = s:sub(#prefix + 1) end
  end
  return out
end

-- Internal: nesie zaznam frakciu fid?
local function _hasFaction(rec, fid)
  if fid == nil then return false end
  local p = type(rec.p) == "table" and rec.p or {}
  if p.faction == fid or p.enemy == fid then return true end
  local subs = _subjects(rec, "fac:")
  for i = 1, #subs do
    if subs[i] == fid then return true end
  end
  return false
end

-- Public API (stable)
-- Blizkost zaznamu k stanici (vaha) alebo nil, ak sa jej netyka (doc 4.2 filter 4).
-- ctx = { cfg, station_id, coordinate = fn(station_id) -> {location}|nil, faction = dominantna|nil, enemy|nil }
function sb2_gossip.locality(rec, def, ctx)
  local stations = _subjects(rec, "st:")
  if type(rec.p) == "table" and type(rec.p.station) == "string" then stations[#stations + 1] = rec.p.station end
  local radius = ctx.cfg.select.radius
  local here = ctx.coordinate(ctx.station_id)
  local nearest = nil
  for i = 1, #stations do
    if stations[i] == ctx.station_id then return LOCALITY.here end
    local d = sb2_gossip.distance(here, ctx.coordinate(stations[i]))
    if d ~= nil and (nearest == nil or d < nearest) then nearest = d end
  end
  if nearest ~= nil and nearest <= radius then return LOCALITY.near end
  if def.scope == "local" then return nil end
  if def.scope == "regional" and nearest ~= nil and nearest <= 2 * radius then return LOCALITY.region end
  if _hasFaction(rec, ctx.faction) or _hasFaction(rec, ctx.enemy) then return LOCALITY.faction end
  if def.scope == "galactic" then return LOCALITY.galactic end
  return nil
end

-- Internal: patria dva zaznamy k tomu istemu stavu?
local function _sameState(a, b, def)
  local pa, pb = a.p or {}, b.p or {}
  if def.match_pair ~= nil then
    local x, y = def.match_pair[1], def.match_pair[2]
    return (pa[x] == pb[x] and pa[y] == pb[y]) or (pa[x] == pb[y] and pa[y] == pb[x])
  end
  for i = 1, #def.match do
    if pa[def.match[i]] ~= pb[def.match[i]] then return false end
  end
  return true
end

-- Internal: existuje novsi zaznam, ktory tento stav rusi (blokada skoncila, nedostatok sa vratil)?
local function _superseded(rec, def, records)
  if def.supersedes == nil then return false end
  for i = 1, #records do
    local other = records[i]
    if other.n > rec.n then
      for k = 1, #def.supersedes do
        if other.t == def.supersedes[k] and _sameState(rec, other, def) then return true end
      end
    end
  end
  return false
end

-- Internal: z viacerych zaznamov typu s merge_by (cenove skoky stanice) ostane ten s najvacsim |merge_max|
local function _merge(list, types)
  local best, out = {}, {}
  for i = 1, #list do
    local c = list[i]
    local def = types[c.rec.t]
    if def.merge_by == nil then
      out[#out + 1] = c
    else
      local key = c.rec.t .. "|" .. tostring((c.rec.p or {})[def.merge_by])
      local size = math.abs(tonumber((c.rec.p or {})[def.merge_max]) or 0)
      local cur = best[key]
      if cur == nil then
        best[key] = { c = c, size = size, at = #out + 1 }
        out[#out + 1] = c
      elseif size > cur.size or (size == cur.size and c.rec.n > cur.c.rec.n) then
        out[cur.at] = c
        cur.c, cur.size = c, size
      end
    end
  end
  return out
end

-- Public API (stable)
-- Vyberie zaznamy tykajuce sa stanice a zoradi ich: zavaznost 3 prva, potom skore, potom novsie.
-- records = z eventLog (lubovolne poradie). ctx navyse: economy_day, player (meno)|nil,
-- min_n (iba n > min_n), use_max_age (bool), accept = fn(rec, def) -> bool|nil.
-- Vrati { { rec, score } }, future_count (zaznamy s d v buducnosti, vynechane).
function sb2_gossip.select(records, ctx)
  local cfg, types = ctx.cfg, ctx.cfg.types
  local out, future = {}, 0
  for i = 1, #records do
    local rec = records[i]
    local def = types[rec.t]
    if def ~= nil and (ctx.min_n == nil or rec.n > ctx.min_n) then
      local age = ctx.economy_day - rec.d
      local s = math.max(1, math.min(3, math.floor(rec.s or 1)))
      local ok = true
      if age < 0 then future, ok = future + 1, false end
      if ok and ctx.use_max_age and age > cfg.select.max_age_days[s] then ok = false end
      if ok and def.require_min ~= nil then
        for key, min in pairs(def.require_min) do
          if (tonumber((rec.p or {})[key]) or 0) < min then ok = false end
        end
      end
      if ok and ctx.accept ~= nil and not ctx.accept(rec, def) then ok = false end
      if ok and _superseded(rec, def, records) then ok = false end
      local loc = ok and sb2_gossip.locality(rec, def, ctx) or nil
      if loc ~= nil then
        local recency = math.max(0.1, 1 - age / cfg.select.max_age_days[s])
        local score = cfg.select.w_sev[s] * loc * recency
        if _hasFaction(rec, ctx.faction) then score = score + 1 end
        if ctx.player ~= nil then
          local players = _subjects(rec, "pl:")
          for k = 1, #players do
            if players[k] == ctx.player then score = score + 2; break end
          end
        end
        out[#out + 1] = { rec = rec, score = score, severity = s }
      end
    end
  end
  out = _merge(out, types)
  table.sort(out, function(a, b)
    if (a.severity == 3) ~= (b.severity == 3) then return a.severity == 3 end
    if a.score ~= b.score then return a.score > b.score end
    return a.rec.n > b.rec.n
  end)
  return out, future
end

_G["sb2_gossip"] = sb2_gossip
return sb2_gossip
