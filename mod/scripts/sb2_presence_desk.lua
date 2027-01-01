-- mod/scripts/sb2_presence_desk.lua
-- Klientska logika pritomnosti: veta straze / uradnika v jazyku hraca, klebeta, a sluzby uradnika
-- (medaila, recept vlajky, licencia, priepustka, knihy). Bez engine API (env je injektovane).
-- Doklady a odmeny su iba dokaz a vstup; ziadny zapis do ekonomiky ani reputacie.
-- Used by: sb2_presence_client, testy
-- Performance: cold path (NPC sprava), update = kontrola jedneho dialogu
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
local sb2_prng = sb2_load("sb2_prng")
local sb2_presence = sb2_load("sb2_presence")
local sb2_content_items = sb2_load("sb2_content_items")

local sb2_presence_desk = {}

sb2_presence_desk.MEDALS_PROPERTY = "sb2_medals" -- { ["<frakcia>:<uroven>"] = true }
sb2_presence_desk.BOOKS_PROPERTY = "sb2_books"   -- { [item] = true }
local MEDALS = { "sb2_faction_medal_honored", "sb2_faction_medal_ally" }
local DOCUMENTS = { sb2_content_items.LICENSE, sb2_content_items.PERMIT }

local Desk = {}
Desk.__index = Desk

-- Public API (stable)
-- env = { cfg (sb2_presence), items (sb2_items), license_mod (customs.license_mod), item_text(name) -> {
--   shortdescription, description }|nil, T(key, ...), faction_color(f), tier_index(tier) -> int|nil,
--   get_property(k), set_property(k, v), uuid(), money(), pay(px) -> bool, give(descriptor), documents(id) -> docs,
--   blueprint_known(item), give_blueprint(item), confirm(dialog) -> promise, radio(text),
--   request_gossip(args) -> promise|nil, gossip_line(reply, args) -> text|nil, log(msg, level),
--   open_board(args)? (nastenka zakaziek, docs/quests-bosses-arenas.md 3.1.2) }
function sb2_presence_desk.new(env)
  sb2_util.require(type(env) == "table" and env.cfg ~= nil and env.items ~= nil, "presence desk: env incomplete")
  return setmetatable({ env = env, gossip = {}, confirm = nil, offered = {} }, Desk)
end

local function _valid(args)
  return type(args) == "table" and args.v == 1 and type(args.faction) == "string" and type(args.tier) == "string"
end

function Desk:_faction(id) return self.env.T("faction." .. id) end

-- Internal: deterministicky variant vety (ziadny math.random)
function Desk:_line(role, situation, args)
  local rng = sb2_prng.new(sb2_prng.hash(args.faction, args.day or 0, role, situation, args.station_id or ""))
  rng:next()
  local n = 1 + math.floor(rng:next() * self.env.cfg.line_variants) % self.env.cfg.line_variants
  return self.env.T("presence." .. role .. "." .. situation .. "." .. n, self:_faction(args.faction))
end

-- Internal: veta firemnej straze / uradnika (clen firmy vs cudzi), deterministicky variant
function Desk:_companyLine(role, args)
  local tier = args.tier == "member" and "member" or "outsider"
  local rng = sb2_prng.new(sb2_prng.hash("@co", args.day or 0, role, tier, args.station_id or ""))
  rng:next()
  local n = 1 + math.floor(rng:next() * self.env.cfg.line_variants) % self.env.cfg.line_variants
  return self.env.T("presence.company." .. role .. "." .. tier .. "." .. n, tostring(args.company or "?"))
end

-- Internal: uradnik firmy: stav stanice radiom (okupacia, nepokoje, posadka, clo), bez obchodu frakcie
function Desk:_companyOffice(args)
  local env = self.env
  local state = env.T(args.status == "occupied" and "presence.company.state.occupied" or "presence.company.state.owned")
  local u = type(args.u) == "number" and tostring(args.u) or "-"
  local g = type(args.garrison) == "number" and tostring(args.garrison) or "-"
  local tariff = tostring(math.floor((tonumber(args.tariff) or 0) * 100 + 0.5))
  env.radio(env.T("presence.company.official.status", tostring(args.company or "?"), state, u, g, tariff))
  return { text = env.T("presence.company.official.greet", tostring(args.company or "?")) }
end

local function _gossipAllowed(cfg, situation)
  for _, s in ipairs(cfg.gossip_situations) do
    if s == situation then return true end
  end
  return false
end

-- Public API (stable): odpoved na sb2.presence.react -> { text|nil, gossip = true ked sa ma NPC spytat znova }
function Desk:react(args)
  if not _valid(args) or (args.role ~= "guard" and args.role ~= "official") then return nil end
  if args.faction == sb2_presence.COMPANY then return { text = self:_companyLine(args.role, args) } end
  local key = tostring(args.station_id)
  if args.gossip then
    local g = self.gossip[key]
    return { text = g and g.text or nil }
  end
  local situation = sb2_presence.situation(self.env.cfg, args.tier)
  local reply = { text = self:_line(args.role, situation, args) }
  if args.role == "guard" and args.station_id ~= nil and _gossipAllowed(self.env.cfg, situation) then
    local promise = self.env.request_gossip(args)
    if promise ~= nil then
      self.gossip[key] = { promise = promise, args = args }
      reply.gossip = true
    end
  end
  return reply
end

-- Internal: hrac ma platny doklad tohto druhu u frakcie
function Desk:_holds(id, args)
  return sb2_content_items.find(self.env.documents(id), args.faction, self.env.uuid(), args.day) ~= nil
end

local function _atLeast(self, tier, min)
  local a, b = self.env.tier_index(tier), self.env.tier_index(min)
  return a ~= nil and b ~= nil and a >= b
end

local function _set(self, property)
  local t = self.env.get_property(property)
  return type(t) == "table" and t or {}
end

-- Internal: medaila raz na (frakcia, uroven); zadarmo
function Desk:_medal(args)
  local awarded = _set(self, sb2_presence_desk.MEDALS_PROPERTY)
  for _, id in ipairs(MEDALS) do
    local def = self.env.items.items[id]
    local key = args.faction .. ":" .. def.tier
    if awarded[key] ~= true and _atLeast(self, args.tier, def.tier) then
      local name = self.env.T("item." .. id .. ".name", self:_faction(args.faction))
      self.env.give(sb2_content_items.descriptor(self.env.items, id, { faction = args.faction, owner = self.env.uuid(),
        color = self.env.faction_color(args.faction), name = name,
        description = self.env.T("item." .. id .. ".desc", self:_faction(args.faction)) }))
      awarded[key] = true
      self.env.set_property(sb2_presence_desk.MEDALS_PROPERTY, awarded)
      return self.env.T("presence.official.medal", name)
    end
  end
  return nil
end

-- Internal: telo okna: popis itemu (z item configu, plati preklad FU), ucinok, cena, uroven reputacie
local function _body(self, args, description, effect, price)
  return self.env.T("presence.offer.body", description, effect, price, self.env.T("rep.tier." .. args.tier))
end

local function _itemText(self, name)
  local t = self.env.item_text(name)
  return type(t) == "table" and t or {}
end

-- Internal: jedna ponuka za interakciu: doklad, potom kniha
function Desk:_offer(args)
  local env = self.env
  if type(args.day) ~= "number" then return nil end
  local level = math.max(1, math.min(6, math.floor(tonumber(args.level) or 1)))
  for _, id in ipairs(DOCUMENTS) do
    local def = env.items.items[id]
    if _atLeast(self, args.tier, def.min_tier) and not self:_holds(id, args) then
      local fee = def.fee_px_by_tier[level]
      local faction = self:_faction(args.faction)
      local effect
      if id == sb2_content_items.LICENSE then
        effect = env.T("presence.offer.effect." .. id, math.floor(math.abs(env.license_mod) * 100 + 0.5), def.valid_days)
      else
        effect = env.T("presence.offer.effect." .. id, def.valid_days)
      end
      return { id = id, price = fee, name = env.T("item." .. id .. ".name", faction),
        message = _body(self, args, _itemText(self, id).description or "", effect, fee), give = function()
          env.give(sb2_content_items.descriptor(env.items, id, { faction = args.faction, owner = env.uuid(),
            expires_day = args.day + def.valid_days, color = env.faction_color(args.faction),
            name = env.T("item." .. id .. ".name", faction),
            description = env.T("item." .. id .. ".desc", faction, args.day + def.valid_days) }))
        end }
    end
  end
  local bought = _set(self, sb2_presence_desk.BOOKS_PROPERTY)
  for _, book in ipairs(env.items.books) do
    if bought[book.item] ~= true then
      local text = _itemText(self, book.item)
      local name = text.shortdescription or env.T("presence.book." .. book.item)
      return { id = book.item, price = book.price, name = name,
        message = _body(self, args, text.description or "", env.T("presence.offer.effect.book"), book.price),
        give = function()
          env.give({ name = book.item, count = 1 })
          local now = _set(self, sb2_presence_desk.BOOKS_PROPERTY)
          now[book.item] = true
          env.set_property(sb2_presence_desk.BOOKS_PROPERTY, now)
        end }
    end
  end
  return nil
end

-- Internal: nastenka zakaziek uradnika (nikdy nezhodi rozhovor); Uhlavny nepriatel ju nedostane
function Desk:_board(args)
  if self.env.open_board == nil or args.tier == "nemesis" then return end
  local ok, err = pcall(self.env.open_board, args)
  if not ok then self.env.log("cannot open the job board: " .. tostring(err), "warn") end
end

-- Public API (stable): interakcia s uradnikom / strazou -> { text }
function Desk:official(args)
  if not _valid(args) then return nil end
  local env, situation = self.env, sb2_presence.situation(self.env.cfg, args.tier)
  local role = args.role == "guard" and "guard" or "official"
  if args.faction == sb2_presence.COMPANY then
    if role == "guard" then return { text = self:_companyLine("guard", args) } end
    if args.tier ~= "member" then return { text = self:_companyLine("official", args) } end
    return self:_companyOffice(args)
  end
  if role == "official" and (situation == "friend" or situation == "neutral") then
    local medal = self:_medal(args)
    if medal ~= nil then return { text = medal } end
    local bp = env.items.flag_blueprint
    if _atLeast(self, args.tier, bp.min_tier) and not env.blueprint_known(bp.item) then
      env.give_blueprint(bp.item)
      return { text = env.T("presence.official.blueprint", self:_faction(args.faction)) }
    end
    if self.confirm == nil then
      local offer = self:_offer(args)
      -- ponuka dokladu / knihy raz za reláciu; dalsia interakcia uz otvori rovno nastenku
      if offer ~= nil and not self.offered[offer.id] then
        self.offered[offer.id] = true
        self.confirm = { offer = offer, args = args, promise = env.confirm({
          paneLayout = "/interface/windowconfig/simpleconfirmation.config:paneLayout",
          icon = "/interface/warping/icon.png", title = env.T("presence.offer.title", self:_faction(args.faction)),
          subtitle = offer.name, message = offer.message, okCaption = env.T("presence.offer.ok"),
          cancelCaption = env.T("presence.offer.cancel") }) }
        return { text = env.T("presence.official.offer", self:_faction(args.faction)) }
      end
    end
  end
  if role == "official" and self.confirm == nil then self:_board(args) end
  return { text = self:_line(role, situation, args) }
end

-- Public API (stable): interakcia s vlajkou: radio s vlastnikom stanice
function Desk:flag(args)
  if type(args) ~= "table" or type(args.faction) ~= "string" then return nil end
  if args.faction == sb2_presence.COMPANY then
    self.env.radio(self.env.T("presence.company.flag", tostring(args.company or "?")))
    return nil
  end
  self.env.radio(self.env.T("presence.flag.owner", self:_faction(args.faction)))
  return nil
end

-- Public API (stable): dokonci dialog kupy a poziadavky na klebety
function Desk:step()
  local c = self.confirm
  if c ~= nil and c.promise:finished() then
    self.confirm = nil
    if c.promise:succeeded() and c.promise:result() == true then
      if not self.env.pay(c.offer.price) then
        self.env.radio(self.env.T("presence.offer.no_money", c.offer.price))
      else
        c.offer.give()
        self.env.radio(self.env.T("presence.offer.bought", c.offer.name, c.offer.price))
      end
    end
    self:_board(c.args) -- po dialogu (kupene aj odmietnute) nastenka
  end
  for _, g in pairs(self.gossip) do
    if g.promise ~= nil and g.promise:finished() then
      if g.promise:succeeded() then g.text = self.env.gossip_line(g.promise:result(), g.args) end
      g.promise = nil
    end
  end
end

-- Public API (stable): ci ma step() co robit (pre lacny update)
function Desk:busy()
  if self.confirm ~= nil then return true end
  for _, g in pairs(self.gossip) do
    if g.promise ~= nil then return true end
  end
  return false
end

_G["sb2_presence_desk"] = sb2_presence_desk
return sb2_presence_desk
