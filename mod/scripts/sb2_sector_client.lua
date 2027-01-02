-- mod/scripts/sb2_sector_client.lua
-- Hracova strana sektorov (docs/named-sectors.md 9.1, 9.5): raz za watch_seconds zisti system lode, pri
-- zmene sektora posle sb2.universe.sectorEnter a podla sb2_sector_watch ohlasi radio. Bez geometrie v
-- zrkadle (`m.sg`) alebo bez universe hosta nerobi nic. Ziadne engine volania priamo (vsetko cez env).
-- Used by: sb2_economy_host (standby), testy
-- Performance: par porovnani za watch_seconds; sectorOf iba pri zmene systemu
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_station = sb2_load("sb2_station")
local sb2_sectors = sb2_load("sb2_sectors")
local sb2_sector_view = sb2_load("sb2_sector_view")
local sb2_sector_watch = sb2_load("sb2_sector_watch")
local sb2_host_protocol = sb2_load("sb2_host_protocol")

local sb2_sector_client = {}
local Client = {}
Client.__index = Client

local REPLY_TIMEOUT = 15  -- s; bez odpovede sa ohlasi zo zrkadla

-- Public API (stable)
-- env = { cfg = sectors config, names = names config, mirror_entry(key), system() -> { x, y, z }|nil,
--   request(msg, args) -> promise, radio(payload), T(key, ...), get_property, set_property,
--   player_name() -> string|nil, log(msg, level), now() -> nastenne sekundy (os.time) | nil }
function sb2_sector_client.new(env)
  local self = setmetatable({ env = env, t = 0, acc = 0, system_key = nil, sent_key = nil, pending = nil,
    reply = nil, serial = 0, geometry = nil }, Client)
  self.watch = sb2_sector_watch.new({ cfg = env.cfg.radio, get_property = env.get_property,
    set_property = env.set_property, clock = function() return self.t end, now = env.now })
  return self
end

-- Internal: geometria zo zrkadla (cache podla seedu, aby site cache prezila)
local function _geometry(self)
  local m = self.env.mirror_entry("m")
  local sg = type(m) == "table" and m.sg or nil
  if type(sg) ~= "table" then return nil end
  local G = self.geometry
  if G == nil or G.seed ~= sg.s or G.cell ~= sg.c or G.margin ~= sg.mg or G.culture_scale ~= sg.cs then
    G = { v = sg.v, seed = sg.s, cell = sg.c, margin = sg.mg, culture_scale = sg.cs }
    if not sb2_sectors.validGeometry(G) then return nil end
    self.geometry = G
  end
  return G
end

local function _say(self, lines, id)
  self.serial = self.serial + 1
  local sender = self.env.T("sector.sender")
  for i = 1, #lines do
    self.env.radio({ messageId = "sb2_sector_" .. id .. "_" .. math.floor(self.t) .. "_" .. self.serial .. "_" .. i,
      unique = false, text = lines[i], senderName = sender })
  end
end

local function _row(self, id)
  return self.env.mirror_entry("sc/" .. id)
end

local function _name(self, id, row, reply)
  if row ~= nil and row.n ~= nil then return row.n end
  if reply ~= nil and reply.name ~= nil then return reply.name end
  return sb2_sectors.displayName(nil, self.geometry, self.env.names, id)
end

-- Internal: kontrola polohy
local function _watch(self)
  local G = _geometry(self)
  if G == nil then return end
  local loc = self.env.system()
  if type(loc) ~= "table" or #loc < 3 then return end
  local key = sb2_station.systemKey(loc)
  if key ~= self.system_key then
    self.system_key = key
    local id = sb2_sectors.sectorOfKey(G, key)
    if id ~= nil and self.watch:enter(id) then
      self.reply = nil
      local p = self.env.request(sb2_host_protocol.UMSG.sectorEnter,
        { v = 1, sector_id = id, system_key = key, player = self.env.player_name() })
      self.pending = p ~= nil and { p = p, id = id, t = self.t } or nil
    end
  end
end

-- Internal: odpoved hosta
local function _poll(self)
  local w = self.pending
  if w == nil then return end
  if w.p:finished() then
    self.pending = nil
    if w.p:succeeded() then
      local r = w.p:result()
      if type(r) == "table" and r.ok == true then self.reply = r end
    else
      self.env.log("[SB2_SECTORS] sectorEnter failed: " .. tostring(w.p:error()), "warn")
    end
  elseif self.t - w.t > REPLY_TIMEOUT then
    self.pending = nil
  end
end

-- Public API (stable): volaj z update()
function Client:step(dt)
  self.t = self.t + dt
  _poll(self)
  self.acc = self.acc + dt
  if self.acc < self.env.cfg.radio.watch_seconds then return end
  self.acc = 0
  _watch(self)
  if self.pending ~= nil or self.geometry == nil then return end
  local id = self.watch:ready()
  if id ~= nil then
    local reply = self.reply ~= nil and self.reply.sector_id == id and self.reply or nil
    local row = (reply and reply.sector) or _row(self, id)  -- odpoved hosta je uplna a cerstva
    local discovered = reply ~= nil and reply.discovered == true
    if self.watch:decide(row) == "enter" then
      _say(self, sb2_sector_view.radioLines(_name(self, id, row, reply), row, discovered, self.env.T), id)
    end
    return
  end
  local cur = self.watch.current
  if cur == nil then return end
  local row = _row(self, cur)
  local what = self.watch:present(row)
  if what == "owner" then
    _say(self, { self.env.T("sector.radio.owner", sb2_sector_view.factionName(row.o, self.env.T, row.co),
      _name(self, cur, row)) }, cur)
  end
end

_G["sb2_sector_client"] = sb2_sector_client
return sb2_sector_client
