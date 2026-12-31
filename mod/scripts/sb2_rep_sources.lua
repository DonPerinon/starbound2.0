-- mod/scripts/sb2_rep_sources.lua
-- Preklad udalosti na zmeny reputacie (docs/faction-reputation.md 4): obchod (cisty objem, strategicky tovar,
-- prelomenie blokady), uzavreta zmluva, frakcna zakazka a mier. Zmeny ida cez sb2_rep_rules.apply.
-- Used by: sb2_rep_host
-- Performance: obchod O(riadky <= 24); zmluvy O(zmluvy <= desiatky) raz za den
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
local sb2_rep_rules = sb2_load("sb2_rep_rules")

local sb2_rep_sources = {}

-- Internal
local function _int(v) return type(v) == "number" and v == v and v == math.floor(v) and v >= 0 and v < 1e12 end

local function _lines(list, max)
  if list == nil then return {} end
  if type(list) ~= "table" or #list > max then return nil end
  for i = 1, #list do
    local l = list[i]
    if type(l) ~= "table" or type(l.item) ~= "string" or l.item == "" or not _int(l.total) then return nil end
  end
  return list
end

-- Internal: body za `px` s prenosom zvysku v ramci dna (carry)
local function _points(rec, key, px, per_point)
  local total = (rec.carry[key] or 0) + px
  local points = math.floor(total / per_point)
  rec.carry[key] = total - points * per_point
  return points
end

-- Public API (stable)
-- Obchod hraca na stanici. msg = { report_id, station_id, kind = "buy"|"sell", player = { uuid, name },
-- lines = { {item, total} }, rep_lines = { {item, total, tag} } }.
-- ctx = { owner = frakcia|nil, enemy = nepriatel vlastnika|nil, blockader = frakcia|nil, station = text,
--         strategic_item = fn(item) -> bool (kategoria zo strategic.categories) }
-- Vrati "accepted" | "duplicate" | "skipped", reason.
function sb2_rep_sources.trade(state, msg, day, env, ctx, out)
  local cfg = env.cfg
  local player = type(msg) == "table" and msg.player or nil
  if type(msg) ~= "table" or type(msg.report_id) ~= "string" or msg.report_id == "" or #msg.report_id > 160
      or (msg.kind ~= "buy" and msg.kind ~= "sell") then
    return "skipped", "bad_request"
  end
  local lines, rep_lines = _lines(msg.lines, 16), _lines(msg.rep_lines, 16)
  if lines == nil or rep_lines == nil then return "skipped", "bad_request" end
  if type(player) ~= "table" or not sb2_rep_rules.validUuid(player.uuid) then
    state.stats.skipped_no_uuid = state.stats.skipped_no_uuid + 1
    return "skipped", "no_uuid"
  end
  local id = "trade:" .. msg.report_id
  local rep_state = sb2_load("sb2_rep_state")
  if rep_state.seen(state, id) then return "duplicate" end
  rep_state.mark(state, id, cfg)
  local rec = rep_state.player(state, player.uuid, player.name, day, cfg)
  if rec == nil then return "skipped", "player_limit" end
  if rec.daily.day ~= day then rec.daily = { day = day, g = {} }; rec.carry = {} end
  if state.ledger.day ~= day then state.ledger = { day = day, k = {} } end
  local ledger = state.ledger.k
  local keys = sb2_util.count(ledger)
  -- ucet dna na (hrac, stanica, predmet): [nakup, predaj, zapocitany cisty objem, zapocitany cisty predaj]
  local function account(item, total)
    local key = player.uuid .. "|" .. msg.station_id .. "|" .. item
    local a = ledger[key]
    if a == nil then
      if keys >= cfg.limits.ledger_max_keys then
        if state.ledger.warned == nil then
          state.ledger.warned = true
          env.log("trade ledger full, further trades of the day are counted without netting", "warn")
        end
        return total, msg.kind == "sell" and total or 0
      end
      a = { 0, 0, 0, 0 }
      ledger[key] = a
      keys = keys + 1
    end
    local side = msg.kind == "buy" and 1 or 2
    a[side] = a[side] + total
    local gain = math.max(0, math.abs(a[1] - a[2]) - a[3])
    a[3] = a[3] + gain
    local sell = math.max(0, a[2] - a[1] - a[4])
    a[4] = a[4] + sell
    return gain, sell
  end
  local volume, sold, strategic = 0, 0, 0
  for i = 1, #lines do
    local gain, sell = account(lines[i].item, lines[i].total)
    volume, sold = volume + gain, sold + sell
    if ctx.strategic_item(lines[i].item) then strategic = strategic + sell end
  end
  for i = 1, #rep_lines do  -- nesledovane strategicke predmety (zbrane): iba strategic_sale
    if rep_lines[i].tag ~= "contraband" then  -- kontraband riesi sb2_smuggling_host (contraband_sale)
      local _, sell = account(rep_lines[i].item, rep_lines[i].total)
      strategic = strategic + sell
    end
  end
  local owner = ctx.owner
  if owner == nil then return "accepted" end
  local function change(faction, src, delta, cap, ceiling)
    if faction == nil or delta == 0 then return end
    sb2_rep_rules.apply(state, { uuid = player.uuid, name = player.name, faction = faction, src = src, delta = delta,
      cap = cap, ceiling = ceiling, st = ctx.station }, day, env, out)
  end
  local t = cfg.sources.trade
  change(owner, "trade", _points(rec, owner .. "|trade", volume, t.px_per_point) * t.per_point, t.daily_cap, t.ceiling)
  local s = cfg.sources.strategic_sale
  if ctx.enemy ~= nil and strategic > 0 then
    local n = _points(rec, owner .. "|strategic_sale", strategic, s.px_per_point)
    change(ctx.enemy, "strategic_sale", n * s.enemy_per_point, s.daily_cap_enemy, s.ceiling)
    change(owner, "strategic_sale", n * s.owner_per_point, s.daily_cap_owner, s.ceiling)
  end
  local b = cfg.sources.blockade_run
  if ctx.blockader ~= nil and sold > 0 then
    local n = _points(rec, owner .. "|blockade_run", sold, b.px_per_point)
    change(owner, "blockade_run", n * b.owner_per_point, b.daily_cap_owner, b.ceiling)
    change(ctx.blockader, "blockade_run", n * b.blockader_per_point, b.daily_cap_blockader, b.ceiling)
  end
  return "accepted"
end

-- Public API (stable)
-- Body frakcii za zmluvu pri podiele `share` (0..1): issuer, blockader (nil ak sa netyka). Pre kartu aj uzavretie.
function sb2_rep_sources.contractPoints(cfg, template, share)
  local row = cfg.sources.contract.by_template[template]
  if row == nil then return 0, nil end
  return row.issuer * share, row.blockader and row.blockader * share or nil
end

-- Public API (stable)
-- Uzavrete zmluvy (completed / expired s dodanim / filled_by_convoy), ktore este reputacia nevidela. Podiel hraca =
-- jeho kusy / max(mnozstvo, sucet dodavok). Vrati true ak niektoru oznacila (c.rep_done; volajuci zmluvy ulozi).
function sb2_rep_sources.contracts(state, contract_state, ids, day, env, out)
  local src, marked = env.cfg.sources.contract, false
  for i = 1, #ids do
    local c = contract_state.contracts[ids[i]]
    if c.status ~= "open" and c.status ~= "cancelled" and not c.rep_done and c.contrib_uuid ~= nil then
      local delivered = 0
      for _, n in pairs(c.contributions or {}) do delivered = delivered + n end
      local denom = math.max(c.quantity, delivered, 1)
      local blockader = type(c.why) == "table" and type(c.why.params) == "table" and c.why.params.faction or nil
      for _, uuid in ipairs(sb2_util.sortedKeys(c.contrib_uuid)) do
        local share = c.contrib_uuid[uuid] / denom
        local issuer_pts, blocker_pts = sb2_rep_sources.contractPoints(env.cfg, c.template, share)
        local name = c.contrib_names and c.contrib_names[uuid] or nil
        local function change(faction, delta, suffix)
          if faction == nil or delta == nil or delta == 0 then return end
          sb2_rep_rules.apply(state, { id = "contract:" .. c.id .. ":" .. uuid .. suffix, uuid = uuid, name = name,
            faction = faction, src = "contract", delta = delta, cap = src.daily_cap, ceiling = src.ceiling,
            n = c.log_n, st = c.station_name or c.station_id, x = c.item, sh = math.floor(share * 100 + 0.5) / 100 },
            day, env, out)
        end
        change(c.issuer, issuer_pts, "")
        change(blockader, blocker_pts, ":b")
      end
      c.rep_done, marked = true, true
    end
  end
  return marked
end

-- Public API (stable)
-- Frakcna zakazka vyriesena hracom (`offer` z bounty stavu): zaradi zmeny do fronty (aplikuje ich denny krok).
function sb2_rep_sources.queueBounty(state, report_id, uuid, offer, day, cfg)
  local src = cfg.sources.bounty_contract
  if not sb2_rep_rules.validUuid(uuid) then
    state.stats.skipped_no_uuid = state.stats.skipped_no_uuid + 1
    return
  end
  local function add(faction, delta, suffix)
    if type(faction) ~= "string" or faction == "" then return end
    state.queue[#state.queue + 1] = { id = "bounty:" .. report_id .. suffix, uuid = uuid, faction = faction,
      src = "bounty_contract", delta = delta, cap = src.daily_cap, ceiling = src.ceiling, st = offer.target_station }
  end
  add(offer.victim, src.beneficiary, ":v")
  add(offer.faction, src.target_faction, ":t")
  while #state.queue > 64 do table.remove(state.queue, 1) end
end

_G["sb2_rep_sources"] = sb2_rep_sources
return sb2_rep_sources
