-- mod/scripts/sb2_fu_check.lua
-- Runtime kontrola tvrdych zavislosti (Frackin' Universe).
-- Preco runtime: `requires` v _metadata pada pri FU zo Steam Workshopu
-- (Starbound nacita Workshop obsah az v druhom kole, viz commit 6595990),
-- preto _metadata pouziva `includes` a tvrdost zavislosti vynucuje tento modul.
-- Pravidlo "no silent failures": chybajuca zavislost = error s jasnou spravou,
-- nie tiche pokracovanie s rozbitymi receptami.
-- Used by: sb2_market (object init), sb2_market_pane (pane init), neskor day tick host
-- Performance: jeden prechod pri init, vysledok sa cache-uje per Lua kontext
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

local sb2_fu_check = {}

local CONFIG_PATH = "/configs/sb2_dependencies.config"
local checked = nil -- cache: nil = nekontrolovane, true = vsetko pritomne

-- Internal: default detektor assetov, v Starbounde root.assetExists.
local function defaultExists(path)
  -- Vanilla Starbound nema root.assetExists (ma ho iba OpenStarbound); in-game beh
  -- 2026-12-12 preto hlasil chybajuce FU, hoci bolo nacitane (KI-012). JSON asset
  -- sa da overit cez root.assetJson v pcall; .lua/.png bez assetExists overit nevieme.
  if type(root) ~= "table" then return nil end -- standalone, nevieme rozhodnut
  if type(root.assetExists) == "function" then
    return root.assetExists(path) == true
  end
  if type(root.assetJson) == "function" and (path:match("%.config$") or path:match("%.json$")) then
    local ok, value = pcall(root.assetJson, path)
    return ok and value ~= nil
  end
  return nil
end

-- Public API (stable)
-- Vrati zoznam chybajucich zavislosti ({ {id=, hint=}, ... }), prazdny ak je vsetko OK.
-- `existsFn(path) -> boolean|nil` je volitelne (testy); nil znamena "neviem", co sa
-- pocita ako chybajuce, aby sa nedalo tichym spôsobom prejst bez kontroly.
function sb2_fu_check.missing(existsFn, cfg)
  existsFn = existsFn or defaultExists
  cfg = cfg or sb2_config.load(CONFIG_PATH)
  sb2_util.require(type(cfg.dependencies) == "table", "sb2_dependencies.config: dependencies must be a list")
  local missing = {}
  for _, dep in ipairs(cfg.dependencies) do
    sb2_util.require(type(dep.id) == "string" and type(dep.any_of_assets) == "table" and #dep.any_of_assets > 0,
      "sb2_dependencies.config: each dependency needs id and non-empty any_of_assets")
    local found = false
    for _, asset in ipairs(dep.any_of_assets) do
      if existsFn(asset) == true then found = true break end
    end
    if not found then
      missing[#missing + 1] = { id = dep.id, hint = dep.hint or "" }
    end
  end
  return missing
end

-- Public API (stable)
-- Vyhodi error, ak chyba zavislost. Volat raz v init() kazdeho engine entry pointu.
-- Druhe volanie v tom istom Lua kontexte je no-op (cache), takze je lacne.
function sb2_fu_check.assertPresent(existsFn, cfg)
  if checked == true then return true end
  local missing = sb2_fu_check.missing(existsFn, cfg)
  if #missing > 0 then
    local parts = {}
    for i, m in ipairs(missing) do
      parts[i] = m.id .. (m.hint ~= "" and (" (" .. m.hint .. ")") or "")
    end
    local msg = "[SB2] FATAL: missing hard dependency: " .. table.concat(parts, "; ")
    if type(sb) == "table" and type(sb.logError) == "function" then sb.logError(((msg):gsub("%%", "%%%%"))) end
    error(msg)
  end
  checked = true
  return true
end

-- Internal (testy): zrusi cache.
function sb2_fu_check.reset()
  checked = nil
end

_G["sb2_fu_check"] = sb2_fu_check
return sb2_fu_check
