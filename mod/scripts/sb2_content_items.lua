-- mod/scripts/sb2_content_items.lua
-- Vlastne itemy obsahu (docs/content-v05.md 5.9): validacia sb2_items.config, parametre dokladov a medaili,
-- platnost dokladu a farebna direktiva frakcie. Cisty modul bez engine API.
-- Used by: sb2_presence_desk, sb2_customs_client, sb2_smuggling_host, testy
-- Performance: cold path (interakcia, prichod na stanicu)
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

local sb2_content_items = {}

sb2_content_items.CONFIG_PATH = "/configs/sb2_items.config"
sb2_content_items.LICENSE = "sb2_trade_license"
sb2_content_items.PERMIT = "sb2_transit_permit"

local function _int(v, min) return type(v) == "number" and v == math.floor(v) and v >= min end

-- Public API (stable)
function sb2_content_items.validate(cfg)
  local req = sb2_util.require
  req(type(cfg) == "table" and cfg.schema_version == 1, "sb2_items.config: unsupported schema_version")
  req(type(cfg.classes) == "table" and type(cfg.items) == "table", "sb2_items.config: classes and items required")
  for id, def in pairs(cfg.items) do
    local where = "sb2_items.config: items." .. tostring(id)
    req(type(id) == "string" and id:sub(1, 4) == "sb2_", where .. " must start with sb2_")
    req(type(def) == "table" and cfg.classes[def.class] ~= nil, where .. ".class is unknown")
    req(type(def.icon) == "string" and def.icon:sub(1, 1) == "/", where .. ".icon must be an absolute path")
    if def.valid_days ~= nil then req(_int(def.valid_days, 1), where .. ".valid_days must be a positive integer") end
    if def.fee_px_by_tier ~= nil then
      req(type(def.fee_px_by_tier) == "table" and #def.fee_px_by_tier == 6, where .. ".fee_px_by_tier needs 6 values")
      for i = 1, 6 do req(_int(def.fee_px_by_tier[i], 0), where .. ".fee_px_by_tier must be integers") end
      req(type(def.min_tier) == "string", where .. ".min_tier required")
    end
  end
  req(type(cfg.neutral_ramp) == "table" and type(cfg.ramp_shades) == "table" and #cfg.neutral_ramp == #cfg.ramp_shades,
    "sb2_items.config: neutral_ramp and ramp_shades must have the same length")
  req(type(cfg.flag_blueprint) == "table" and type(cfg.flag_blueprint.item) == "string", "sb2_items.config: flag_blueprint")
  req(type(cfg.books) == "table", "sb2_items.config: books must be a list")
  for _, b in ipairs(cfg.books) do
    req(type(b.item) == "string" and b.item:sub(1, 4) == "sb2_" and _int(b.price, 0) and b.price <= 10,
      "sb2_items.config: book needs an sb2_ item and a price of at most 10")
  end
  return cfg
end

-- Public API (stable)
function sb2_content_items.load()
  return sb2_content_items.validate(sb2_config.load(sb2_content_items.CONFIG_PATH))
end

-- Public API (stable): "?replace;neutral=farba;..." z RGB frakcie
function sb2_content_items.directive(cfg, color)
  if type(color) ~= "table" or #color < 3 then return "" end
  local out = "?replace"
  for i = 1, #cfg.neutral_ramp do
    local shade = cfg.ramp_shades[i]
    local hex = ""
    for c = 1, 3 do
      hex = hex .. string.format("%02x", math.max(0, math.min(255, math.floor(color[c] * shade + 0.5))))
    end
    out = out .. ";" .. cfg.neutral_ramp[i] .. "=" .. hex
  end
  return out
end

-- Public API (stable)
-- Descriptor itemu s textom v jazyku prijemcu (otazka 15). data = { faction, owner, expires_day, color,
-- name, description }; kluc a argumenty ostavaju v parameters.sb2 pre pregenerovanie.
function sb2_content_items.descriptor(cfg, id, data)
  local def = cfg.items[id]
  sb2_util.require(def ~= nil, "unknown content item " .. tostring(id))
  sb2_util.require(type(data) == "table" and type(data.faction) == "string", id .. ": faction required")
  return { name = id, count = 1, parameters = {
    sb2 = { version = 1, faction = data.faction, owner = data.owner, expires_day = data.expires_day },
    shortdescription = data.name, description = data.description,
    inventoryIcon = def.icon .. sb2_content_items.directive(cfg, data.color),
  } }
end

-- Public API (stable): doklad plati pre `uuid` u frakcie v den `day`
function sb2_content_items.valid(doc, faction, uuid, day)
  return type(doc) == "table" and doc.faction == faction and doc.owner == uuid
    and type(doc.expires_day) == "number" and type(day) == "number" and day < doc.expires_day
end

-- Public API (stable): z descriptorov inventara (player.itemsWithTag) vyberie zaznamy dokladov
function sb2_content_items.documents(descriptors, max)
  local out = {}
  for _, d in ipairs(descriptors or {}) do
    local p = type(d) == "table" and type(d.parameters) == "table" and d.parameters.sb2 or nil
    if type(p) == "table" and type(p.faction) == "string" and type(p.owner) == "string"
        and type(p.expires_day) == "number" and #out < (max or 16) then
      out[#out + 1] = { faction = p.faction, owner = p.owner, expires_day = p.expires_day }
    end
  end
  return out
end

-- Public API (stable): prvy platny zaznam alebo nil
function sb2_content_items.find(docs, faction, uuid, day)
  if type(docs) ~= "table" then return nil end
  for i = 1, math.min(#docs, 16) do
    if sb2_content_items.valid(docs[i], faction, uuid, day) then return docs[i] end
  end
  return nil
end

_G["sb2_content_items"] = sb2_content_items
return sb2_content_items
