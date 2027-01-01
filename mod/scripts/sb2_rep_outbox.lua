-- mod/scripts/sb2_rep_outbox.lua
-- Outbox reputacnych hlaseni z obchodu (docs/faction-reputation.md 4): agent stanice -> universe host
-- (`sb2.universe.repTrade`). Rovnaky vzor ako forwarder smrti bossa (sb2_boss_death): promise + retry, navyse
-- fronta vo world property, aby prezila unload sveta. Opakovane odoslanie je bezpecne: host dedupuje report_id.
-- Used by: objects/sb2_market/sb2_market.lua, sb2_agent_stagehand.lua, testy
-- Performance: cold path; update bezi iba ked je fronta neprazdna
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_storage = sb2_load("sb2_storage")
local sb2_host_protocol = sb2_load("sb2_host_protocol")

local sb2_rep_outbox = {}
sb2_rep_outbox.PROPERTY = "sb2_rep_outbox"
sb2_rep_outbox.MAX_PENDING = 32
sb2_rep_outbox.MAX_ATTEMPTS = 5
sb2_rep_outbox.RETRY_SECONDS = 15
sb2_rep_outbox.UPDATE_DELTA = 60

local Outbox = {}
Outbox.__index = Outbox

-- Public API (stable)
-- env = { backend (world property), send(msg) -> promise|nil (nil = engine nema binding),
--         set_active(bool) (zapne / vypne update skriptu), log(msg, level) }
function sb2_rep_outbox.new(env)
  return setmetatable({ env = env, flight = {}, due = {}, t = 0, warned = false }, Outbox)
end

-- Internal: fronta sa cita vzdy z property (na svete moze byt viac entit s tymto skriptom)
local function _load(self)
  local raw = self.env.backend.load(sb2_rep_outbox.PROPERTY)
  if raw == nil then return {} end
  if raw.schema_version ~= 1 or type(raw.items) ~= "table" then
    self.env.log("reputation outbox is malformed, queued reports are discarded", "error")
    return {}
  end
  return raw.items
end

local function _store(self, items)
  if #items == 0 then
    self.env.backend.delete(sb2_rep_outbox.PROPERTY)
  else
    self.env.backend.save(sb2_rep_outbox.PROPERTY, { schema_version = 1, items = items })
  end
  self.env.set_active(#items > 0)
end

-- Internal: neuspesny pokus; true = vzdavame to
local function _failed(self, item, why, disabled)
  local id = item.msg.report_id
  item.failed = (item.failed or 0) + 1
  if item.failed >= sb2_rep_outbox.MAX_ATTEMPTS then
    self.env.log("reputation report " .. id .. " dropped after " .. item.failed .. " attempts (" .. why .. ")",
      disabled and "info" or "error")
    return true
  end
  self.due[id] = self.t + sb2_rep_outbox.RETRY_SECONDS
  return false
end

-- Internal: odosle report; true = vyhodit z fronty
local function _send(self, item)
  local ok, promise = pcall(self.env.send, item.msg)
  if not ok then return _failed(self, item, "send failed: " .. tostring(promise)) end
  if promise == nil then
    if not self.warned then
      self.warned = true
      self.env.log("universe.sendOwnUniverseMessage is not available, trades give no reputation", "warn")
    end
    return true
  end
  self.flight[item.msg.report_id] = promise
  return false
end

-- Internal: odpoved hosta; true = vyhodit z fronty
local function _settle(self, item, promise)
  local good = promise:succeeded()
  local reply = nil
  if good then reply = promise:result() end
  if type(reply) == "table" and (reply.ok == true or reply.reason == "bad_request") then
    if reply.ok ~= true then self.env.log("reputation report " .. item.msg.report_id .. " refused: bad request", "warn") end
    return true
  end
  if type(reply) == "table" and reply.reason == "busy" then
    -- host prave pocita ekonomicky den, nic neaplikoval: zopakovat bez minutia pokusu
    self.due[item.msg.report_id] = self.t + sb2_rep_outbox.RETRY_SECONDS
    return false
  end
  local why = good and ("reply " .. tostring(type(reply) == "table" and reply.reason or reply))
    or ("message failed: " .. tostring(promise:error()))
  return _failed(self, item, why, type(reply) == "table" and reply.reason == "disabled")
end

-- Public API (stable): zaradi report (najprv ulozi, potom odosle)
function Outbox:add(msg)
  local items = _load(self)
  for i = 1, #items do
    if items[i].msg.report_id == msg.report_id then return end
  end
  if #items >= sb2_rep_outbox.MAX_PENDING then
    local dropped = table.remove(items, 1)
    self.env.log("reputation outbox full, dropped the oldest report " .. dropped.msg.report_id, "warn")
  end
  local item = { msg = msg, failed = 0 }
  items[#items + 1] = item
  _store(self, items)
  if _send(self, item) then
    table.remove(items)
    _store(self, items)
  end
end

-- Public API (stable): vyhodnoti odpovede a zopakuje neuspesne odoslania
function Outbox:update(dt)
  self.t = self.t + (dt or 0)
  local keep, changed = {}, false
  local items = _load(self)
  for i = 1, #items do
    local item = items[i]
    local id, failed = item.msg.report_id, item.failed
    local promise, done = self.flight[id], false
    if promise ~= nil then
      if promise:finished() then
        self.flight[id] = nil
        done = _settle(self, item, promise)
      end
    elseif (self.due[id] or 0) <= self.t then
      done = _send(self, item)
    end
    if done then self.due[id] = nil else keep[#keep + 1] = item end
    changed = changed or done or item.failed ~= failed
  end
  if changed then _store(self, keep) end
end

-- Public API (stable): po nacitani sveta pokracuje s tym, co ostalo vo fronte
function Outbox:resume()
  if #_load(self) > 0 then self.env.set_active(true) end
end

-- Public API (stable): outbox nad skutocnym enginom (objekt / stagehand)
function sb2_rep_outbox.engine(log)
  return sb2_rep_outbox.new({
    backend = sb2_storage.newWorldPropertyBackend(), log = log,
    send = function(msg)
      -- fork: svet smie posielat spravy universe hostu; bez bindingu sa reputacia z obchodu nepocita
      if type(universe) ~= "table" or type(universe.sendOwnUniverseMessage) ~= "function" then return nil end
      return universe.sendOwnUniverseMessage(sb2_host_protocol.UMSG.repTrade, msg)
    end,
    set_active = function(on) script.setUpdateDelta(on and sb2_rep_outbox.UPDATE_DELTA or 0) end,
  })
end

_G["sb2_rep_outbox"] = sb2_rep_outbox
return sb2_rep_outbox
