-- mod/scripts/sb2_contract_claims.lua
-- Odovzdanie zmluvy na universe hoste (docs/delivery-contracts.md 4.3, 5.1): atomova rezervacia (jeden Lua stav),
-- uvolnenie, dorucenie s dedupe podla claim_id a cenovy event dodavky. Tovar, ktory hrac skonzumoval, sa VZDY
-- vyplati (po vyprsani rezervacie aj po uzavreti zmluvy: overfill). Cisty modul.
-- Used by: sb2_contract_host
-- Performance: O(claimy) na spravu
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
local sb2_contract_state = sb2_load("sb2_contract_state")

local sb2_contract_claims = {}

sb2_contract_claims.PRICE_LABEL = "contract_supply"
local PROTOCOL = 1
local MAX_UNIT_REWARD = 100000  -- poistka pre neznamu zmluvu (retencia uz zmazala zaznam)

-- Internal
local function _id(v) return type(v) == "string" and #v >= 1 and #v <= 96 end
local function _int(v) return type(v) == "number" and v == v and v == math.floor(v) and v >= 1 and v < 1e9 end

local function _player(p)
  if type(p) ~= "table" then return nil end
  local name = type(p.name) == "string" and #p.name > 0 and sb2_util.truncateUtf8(p.name, 48) or "?"
  local uuid = type(p.uuid) == "string" and #p.uuid <= 64 and p.uuid or "?"
  return { name = name, uuid = uuid }
end

-- Vrati { payout, contract_id? }: globalny kruh, potom zoznamy zmluv (prezije pretocenie kruhu)
local function _delivered(state, claim_id)
  for i = #state.delivered_ring, 1, -1 do
    if state.delivered_ring[i].id == claim_id then return { payout = state.delivered_ring[i].payout, bonus = state.delivered_ring[i].bonus } end
  end
  for contract_id, c in pairs(state.contracts) do
    if c.delivered ~= nil and c.delivered[claim_id] ~= nil then
      return { payout = c.delivered[claim_id], contract_id = contract_id }
    end
  end
  return nil
end

-- Public API (stable): uvolni prepadnute rezervacie; vrati pocet
function sb2_contract_claims.expire(state, now)
  local n = 0
  for id, cl in pairs(state.claims) do
    if cl.expires_clock <= now then state.claims[id] = nil; n = n + 1 end
  end
  return n
end

-- Public API (stable)
-- args = { v, contract_id, station_id, count, player = {name, uuid}, claim_id }. now = hodiny hosta (s).
-- { ok, granted, unit_reward, expires_in, item } | { ok = false, reason = bad_request|closed|wrong_station|nothing_left|claim_limit }
function sb2_contract_claims.claim(state, cfg, args, now)
  local player = type(args) == "table" and _player(args.player) or nil
  if player == nil or args.v ~= PROTOCOL or not _id(args.claim_id) or not _id(args.contract_id)
      or not _id(args.station_id) or not _int(args.count) then
    return { ok = false, reason = "bad_request" }
  end
  sb2_contract_claims.expire(state, now)
  local c = state.contracts[args.contract_id]
  if _delivered(state, args.claim_id) ~= nil or c == nil or c.status ~= "open" then return { ok = false, reason = "closed" } end
  if c.station_id ~= args.station_id then return { ok = false, reason = "wrong_station" } end
  local old = state.claims[args.claim_id]
  if old ~= nil then  -- opakovana sprava (stratena odpoved): ta ista rezervacia
    return { ok = true, granted = old.granted, unit_reward = old.unit_reward, item = c.item,
      expires_in = old.expires_clock - now }
  end
  local mine = 0
  for _, cl in pairs(state.claims) do
    if cl.uuid == player.uuid then mine = mine + 1 end
  end
  if mine >= cfg.claims.max_open_per_player then return { ok = false, reason = "claim_limit" } end
  -- kazdy claim musi mat miesto v zozname dorucenych zmluvy (inak by sa dedupe po pretoceni kruhu stratil)
  local slots = sb2_util.count(c.delivered or {})
  for _, cl in pairs(state.claims) do
    if cl.contract_id == c.id then slots = slots + 1 end
  end
  if slots >= cfg.limits.delivered_per_contract then return { ok = false, reason = "nothing_left" } end
  local free = c.remaining - sb2_contract_state.reserved(state, c.id)
  local granted = math.floor(math.min(args.count, free, cfg.claims.max_units_per_claim))
  if granted < 1 then return { ok = false, reason = "nothing_left" } end
  state.claims[args.claim_id] = { contract_id = c.id, player = player.name, uuid = player.uuid, granted = granted,
    unit_reward = c.unit_reward, expires_clock = now + cfg.claims.ttl_seconds }
  return { ok = true, granted = granted, unit_reward = c.unit_reward, item = c.item, expires_in = cfg.claims.ttl_seconds }
end

-- Public API (stable): args = { v, claim_id }
function sb2_contract_claims.release(state, args)
  if type(args) ~= "table" or args.v ~= PROTOCOL or not _id(args.claim_id) then return { ok = false, reason = "bad_request" } end
  state.claims[args.claim_id] = nil
  return { ok = true }
end

-- Public API (stable)
-- args = { v, claim_id, report_id, contract_id, count, unit_reward, player }. `day` = ekonomicky den.
-- bonus_of(uuid, issuer) (volitelne, reputacia) -> podiel priplatku k vyplate; unit_reward sa nemeni, priplatok
-- ide ako samostatne pole reply.payout_bonus a je zahrnuty v payout.
-- Vrati reply { ok, result = accepted|duplicate, payout, remaining } a (iba pre accepted) info
-- { contract|nil, count, player, price_event|nil, completed }.
function sb2_contract_claims.deliver(state, cfg, args, day, bonus_of)
  local player = type(args) == "table" and _player(args.player) or nil
  if player == nil or args.v ~= PROTOCOL or not _id(args.claim_id) or not _id(args.contract_id)
      or not _int(args.count) or type(args.unit_reward) ~= "number" or not (args.unit_reward >= 1) then
    return { ok = false, result = "rejected", reason = "bad_request" }
  end
  local c = state.contracts[args.contract_id]
  local done = _delivered(state, args.claim_id)
  if done ~= nil then
    -- nic sa nezauctuje; vyplata sa iba zopakuje (klient plati raz podla outboxu, odpoved sa mohla stratit)
    local dc = done.contract_id and state.contracts[done.contract_id] or c
    return { ok = true, result = "duplicate", payout = done.payout, payout_bonus = done.bonus,
      remaining = dc and dc.remaining or 0 }
  end
  local claim = state.claims[args.claim_id]
  local count = claim and claim.granted or math.min(args.count, cfg.claims.max_units_per_claim)
  local unit = (claim and claim.unit_reward) or (c and c.unit_reward)
    or math.min(math.floor(args.unit_reward), MAX_UNIT_REWARD)
  local contract_id = claim and claim.contract_id or args.contract_id
  c = state.contracts[contract_id]
  local payout = count * unit
  local uuid = (claim and claim.uuid) or player.uuid
  if uuid == "?" then uuid = nil end
  local bonus = nil
  if bonus_of ~= nil and uuid ~= nil and c ~= nil and c.issuer ~= nil then
    local pct = bonus_of(uuid, c.issuer)
    if type(pct) == "number" and pct > 0 then
      bonus = math.floor(payout * pct + 0.5)
      payout = payout + bonus
    end
  end
  state.claims[args.claim_id] = nil
  state.delivered_ring[#state.delivered_ring + 1] = { id = args.claim_id, payout = payout, bonus = bonus }
  while #state.delivered_ring > cfg.limits.delivered_ring do table.remove(state.delivered_ring, 1) end
  state.stats.paid_total = state.stats.paid_total + payout
  local info = { contract = c, count = count, player = player.name, payout = payout }
  if c == nil then return { ok = true, result = "accepted", payout = payout, payout_bonus = bonus, remaining = 0 }, info end
  c.delivered = c.delivered or {}
  if sb2_util.count(c.delivered) < cfg.limits.delivered_per_contract then c.delivered[args.claim_id] = payout end
  c.overfill = c.overfill + math.max(0, count - math.max(0, c.remaining))
  c.remaining = math.max(0, c.remaining - count)
  c.contributions[player.name] = (c.contributions[player.name] or 0) + count
  if uuid ~= nil and #uuid <= 64 then  -- aditivne pole pre reputaciu (stare save ho nemaju)
    c.contrib_uuid, c.contrib_names = c.contrib_uuid or {}, c.contrib_names or {}
    c.contrib_uuid[uuid] = (c.contrib_uuid[uuid] or 0) + count
    c.contrib_names[uuid] = player.name
  end
  local e, pe = c.effects, c.price_effect
  pe.delivered_total = pe.delivered_total + count
  -- kumulativna hodnota za celu zmluvu (label sa prepisuje), zaporna = viac ponuky = nizsia cena
  pe.magnitude = -math.min(e.price_max, e.price_per_baseline * pe.delivered_total / math.max(1, c.baseline))
  info.price_event = { type = "regional_event", label = sb2_contract_claims.PRICE_LABEL, items = { c.item },
    categories = { c.category }, magnitude = pe.magnitude, day = day, expires_day = day + e.price_days,
    reason = { key = "reason.contract_supply", params = { { value = c.station_name or c.station_id } } } }
  if c.status == "open" and c.remaining <= 0 then
    info.completed = sb2_contract_state.close(state, c, "completed", day, cfg)
  end
  return { ok = true, result = "accepted", payout = payout, payout_bonus = bonus, remaining = c.remaining }, info
end

_G["sb2_contract_claims"] = sb2_contract_claims
return sb2_contract_claims
