-- mod/scripts/sb2_customs_scan.lua
-- Manifest z inventara hraca (docs/smuggling.md 4.2): iba polozky, ktore mozu byt niekde kontraband.
-- S engine F31 (player.inventoryItems) cita vsetky sloty; bez neho player.hasCountOfItem / itemsWithTag / currency.
-- Used by: sb2_customs_client, sb2_customs_info, testy
-- Performance: raz za prichod na stanicu, O(kandidati + zhody tagov); itemConfig cache na session
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local sb2_customs_scan = {}
local Scanner = {}
Scanner.__index = Scanner

-- Public API (stable)
-- env = { player = { hasCountOfItem, itemsWithTag, currency, inventoryItems? }, item_config(name) -> config|nil,
--         candidates = sb2_contraband.candidates(..), currency_prices, max_rows }
function sb2_customs_scan.new(env)
  return setmetatable({ env = env, cache = {} }, Scanner)
end

function Scanner:info(name)
  local c = self.cache[name]
  if c == nil then
    local cfg = self.env.item_config(name)
    c = { price = cfg and type(cfg.price) == "number" and cfg.price or 0, tags = {},
      rarity = cfg and type(cfg.rarity) == "string" and string.lower(cfg.rarity) or nil }
    for _, tag in ipairs(cfg and cfg.itemTags or {}) do
      for _, wanted in ipairs(self.env.candidates.tags) do
        if tag == wanted then c.tags[#c.tags + 1] = tag end
      end
    end
    self.cache[name] = c
  end
  return c
end

-- Internal: { [name] = count } zo zoznamu descriptorov
-- rarities (volitelne): { [name] = rarity } z parametrov instancie (nahodne zbrane nesu rarity v parametroch)
local function _sum(list, into, rarities)
  for _, d in pairs(list or {}) do
    if type(d) == "table" and type(d.name) == "string" then
      into[d.name] = (into[d.name] or 0) + (d.count or 1)
      local r = rarities ~= nil and type(d.parameters) == "table" and d.parameters.rarity or nil
      if type(r) == "string" and rarities[d.name] == nil then rarities[d.name] = string.lower(r) end
    end
  end
end

-- Public API (stable): riadky { k, name, count, unit, tags, cat } zoradene podla hodnoty (najviac max_rows)
function Scanner:scan()
  local env, p, cand = self.env, self.env.player, self.env.candidates
  local counts, rarities = {}, {}
  if type(p.inventoryItems) == "function" then  -- fork F31
    local all = {}
    _sum(p.inventoryItems(), all, rarities)
    for name, n in pairs(all) do
      if cand.items[name] ~= nil or #self:info(name).tags > 0 then counts[name] = n end
    end
  else
    for name in pairs(cand.items) do
      local n = p.hasCountOfItem({ name = name }, false)
      if type(n) == "number" and n > 0 then counts[name] = n end
    end
    for _, tag in ipairs(cand.tags) do
      local found = {}
      _sum(p.itemsWithTag(tag), found, rarities)
      for name, n in pairs(found) do
        if counts[name] == nil then counts[name] = n end
      end
    end
  end
  local rows = {}
  for name, n in pairs(counts) do
    local i = self:info(name)
    rows[#rows + 1] = { k = "item", name = name, count = n, unit = i.price, tags = i.tags, cat = cand.items[name] or nil,
      rarity = rarities[name] or i.rarity }
  end
  for _, name in ipairs(cand.currencies) do
    local n = p.currency(name)
    if type(n) == "number" and n > 0 then
      rows[#rows + 1] = { k = "cur", name = name, count = n, unit = env.currency_prices[name] or 0, tags = {} }
    end
  end
  table.sort(rows, function(a, b)
    local va, vb = a.count * a.unit, b.count * b.unit
    if va ~= vb then return va > vb end
    return a.name < b.name
  end)
  while #rows > env.max_rows do rows[#rows] = nil end
  return rows
end

_G["sb2_customs_scan"] = sb2_customs_scan
return sb2_customs_scan
