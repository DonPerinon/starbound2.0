-- mod/scripts/sb2_sector_watch.lua
-- Rozhodnutie o radiu pri vstupe do sektora (docs/named-sectors.md 9.1, 9.5): iba pri zmene sektora; novy
-- sektor, po repeat_minutes alebo pri zmene titulu / vlastnika; rychle preskakovanie = iba posledny;
-- pamat per hrac (player property, kruh 50). Cisty modul (cas a ulozenie injectovane).
-- Used by: sb2_sector_client, testy
-- Performance: par porovnani za watch_seconds
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local sb2_sector_watch = {}
local Watch = {}
Watch.__index = Watch

sb2_sector_watch.SEEN_PROPERTY = "sb2_sector_seen"
sb2_sector_watch.ENABLED_PROPERTY = "sb2_sector_radio"  -- false = radio sektora vypnute
sb2_sector_watch.SEEN_MAX = 50

-- Public API (stable)
-- env = { cfg = sectors config .radio, get_property(key), set_property(key, value), clock() -> sekundy }
function sb2_sector_watch.new(env)
  assert(type(env) == "table" and type(env.cfg) == "table" and env.get_property and env.set_property and env.clock,
    "sector watch: cfg, get_property, set_property and clock required")
  return setmetatable({ env = env, current = nil, pending = nil, since = 0, last_radio = nil }, Watch)
end

-- Public API (stable)
function Watch:enabled()
  local v = self.env.get_property(sb2_sector_watch.ENABLED_PROPERTY)
  if v == nil then return self.env.cfg.enabled_default end
  return v ~= false
end

-- Public API (stable): hrac je v sektore `id`; vrati true pri zmene sektora (volajuci posle sectorEnter)
function Watch:enter(id)
  if id == nil or id == self.current then return false end
  self.current, self.pending, self.since = id, id, self.env.clock()
  return true
end

local function _seen(self)
  local list = self.env.get_property(sb2_sector_watch.SEEN_PROPERTY)
  return type(list) == "table" and list or {}
end

local function _find(list, id)
  for i = 1, #list do
    if list[i].id == id then return i, list[i] end
  end
  return nil
end

local function _remember(self, list, i, id, row, now)
  if i then table.remove(list, i) end
  list[#list + 1] = { id = id, title = row and row.t or nil, owner = row and row.o or nil, t = now }
  while #list > sb2_sector_watch.SEEN_MAX do table.remove(list, 1) end
  self.env.set_property(sb2_sector_watch.SEEN_PROPERTY, list)
end

-- Public API (stable): caka sektor na spravu a uz presiel cas usadenia aj strop medzi spravami?
function Watch:ready()
  if self.pending == nil then return nil end
  local now = self.env.clock()
  if now - self.since < self.env.cfg.settle_seconds then return nil end
  if self.last_radio ~= nil and now - self.last_radio < self.env.cfg.radio_min_seconds then return nil end
  return self.pending
end

-- Public API (stable)
-- Rozhodne o sprave pre cakajuci sektor (row = zaznam sc/ alebo nil). Vzdy si vstup zapamata.
-- Vrati "enter" (ohlasit) alebo nil.
function Watch:decide(row)
  local id = self.pending
  if id == nil then return nil end
  self.pending = nil
  local now = self.env.clock()
  local list = _seen(self)
  local i, old = _find(list, id)
  local speak = old == nil or now - old.t >= self.env.cfg.repeat_minutes * 60
    or (row ~= nil and (old.title ~= row.t or old.owner ~= row.o))
  _remember(self, list, i, id, row, now)
  if not speak or not self:enabled() then return nil end
  self.last_radio = now
  return "enter"
end

-- Public API (stable)
-- Zmena vlastnika sektora, v ktorom hrac prave je (9.5). Vrati "owner" + povodny vlastnik alebo nil.
function Watch:present(row)
  if self.current == nil or self.pending ~= nil or row == nil then return nil end
  local now = self.env.clock()
  local list = _seen(self)
  local i, old = _find(list, self.current)
  if old == nil or old.owner == row.o then return nil end
  if self.last_radio ~= nil and now - self.last_radio < self.env.cfg.radio_min_seconds then return nil end
  local from = old.owner
  _remember(self, list, i, self.current, row, now)
  if row.o == nil or not self:enabled() then return nil end
  self.last_radio = now
  return "owner", from
end

_G["sb2_sector_watch"] = sb2_sector_watch
return sb2_sector_watch
