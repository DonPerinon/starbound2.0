-- mod/scripts/sb2_fleet_radio.lua
-- Radio hlasenia flotily u clena firmy (docs/player-power.md 9.5 "Hlasenia", 16.8): zo zrkadla `fr` (sb2_fleet_host
-- :mirrorEntries) precita nove hlasenia s >= 2 a posle ich ako radiovu spravu, najviac jednu za `interval` sekund
-- (dalsie sa zlucia). Posledne videne cislo je v player property, po prihlaseni sa stare hlasenia neopakuju.
-- Used by: sb2_economy_host (player script, standby), testy
-- Performance: jedna kontrola za `check` sekund, O(#hlasenia v zrkadle <= 3)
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
local sb2_fleet_view = sb2_load("sb2_fleet_view")

local sb2_fleet_radio = {}
local Radio = {}
Radio.__index = Radio

sb2_fleet_radio.PROPERTY = "sb2_fleet_radio_seen"

-- Public API (stable)
-- env = { mirror_entry = fn(key), uuid = fn() -> uuid|nil, radio = fn(payload), T = fn(key, ...),
--         get_property = fn(key), set_property = fn(key, v), interval = s (volitelne 60), check = s (volitelne 2) }
function sb2_fleet_radio.new(env)
  sb2_util.require(type(env) == "table" and type(env.mirror_entry) == "function" and type(env.radio) == "function"
    and type(env.T) == "function" and type(env.uuid) == "function", "fleet radio: env needs mirror_entry, radio, T, uuid")
  return setmetatable({ env = env, interval = env.interval or 60, check = env.check or 2, t = 0, cooldown = 0,
    seen = nil, queue = {}, serial = 0 }, Radio)
end

local function _member(entry, uuid)
  if uuid == nil or type(entry.m) ~= "table" then return false end
  for _, m in ipairs(entry.m) do if m == uuid then return true end end
  return false
end

-- Public API (stable): krok (dt v sekundach). Vrati true, ak odoslal radio.
function Radio:step(dt)
  self.t = self.t + dt
  self.cooldown = math.max(0, self.cooldown - dt)
  if self.t >= self.check then
    self.t = 0
    self:_collect()
  end
  if #self.queue == 0 or self.cooldown > 0 then return false end
  local text = sb2_fleet_view.radioText(self.env.T, self.queue)
  self.queue = {}
  self.cooldown = self.interval
  self.serial = self.serial + 1
  self.env.radio({ messageId = "sb2_fleet_" .. tostring(self.seen or 0) .. "_" .. self.serial, unique = false,
    text = text, senderName = self.env.T("fleet.radio.sender") })
  return true
end

-- Internal: nove hlasenia zo zrkadla do fronty
function Radio:_collect()
  local entry = self.env.mirror_entry("fr")
  if type(entry) ~= "table" or type(entry.n) ~= "number" then return end
  if self.seen == nil then
    local stored = self.env.get_property and self.env.get_property(sb2_fleet_radio.PROPERTY) or nil
    -- prve spustenie: stare hlasenia sa neohlasuju
    self.seen = type(stored) == "number" and stored or entry.n
    if stored == nil and self.env.set_property then self.env.set_property(sb2_fleet_radio.PROPERTY, self.seen) end
  end
  if entry.n < self.seen then self.seen = entry.n end  -- novy svet / nova firma: cislovanie od zaciatku
  if entry.n == self.seen then return end
  local uuid = self.env.uuid()
  if _member(entry, uuid) then
    for _, r in ipairs(entry.r or {}) do
      if type(r) == "table" and type(r.n) == "number" and r.n > self.seen and type(r.k) == "string" then
        self.queue[#self.queue + 1] = r
      end
    end
  end
  self.seen = entry.n
  if self.env.set_property then self.env.set_property(sb2_fleet_radio.PROPERTY, self.seen) end
end

_G["sb2_fleet_radio"] = sb2_fleet_radio
return sb2_fleet_radio
