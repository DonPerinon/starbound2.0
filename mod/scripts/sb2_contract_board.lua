-- mod/scripts/sb2_contract_board.lua
-- Denny krok zmluv (docs/delivery-contracts.md 3, 6): expiracia, konvoje, vypisanie novych zmluv. Cisty modul:
-- meni iba sb2_contract_state, vracia udalosti pre dennik a zoznam dotknutych stanic.
-- Signal nedostatku je AVAILABILITY (economy-system.md 2.5, `category_snapshot`), nie cenovy index.
-- env = { cfg, tags, factions, supply_cfg, base_price = fn(item) -> number|nil, world_seed, log = fn(msg, level) }
-- Used by: sb2_contract_host
-- Performance: raz za ekonomicky den, O(stanice x sablony x kategorie)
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
local sb2_supply = sb2_load("sb2_supply")
local sb2_station = sb2_load("sb2_station")
local sb2_faction_state = sb2_load("sb2_faction_state")
local sb2_contract_state = sb2_load("sb2_contract_state")

local sb2_contract_board = {}

-- Internal: raz za (kluc) warning o itemi
local function _warnItem(env, item, why)
  env.warned = env.warned or {}
  if env.warned[item] then return end
  env.warned[item] = true
  env.log("item " .. item .. " skipped: " .. why, "warn")
end

-- Internal
local function _basePrice(env, item)
  local v = env.base_price(item)
  if type(v) == "number" and v >= 1 then return v end
  _warnItem(env, item, v == nil and "no FU price (item missing?)" or "FU price below 1")
  return nil
end

-- Internal: denny obrat itemu (override, inak default kategorie)
local function _baseline(env, item, category)
  local row = env.tags.item_overrides[item]
  local v = row and row.daily_turnover_baseline
  if v == nil then
    local def = env.tags.category_defaults[category]
    v = def and def.daily_turnover_baseline
  end
  return v or 100
end

-- Internal: deterministicky vazeny vyber itemu kategorie
local function _pickItem(env, station_id, category, day)
  local names, total = {}, 0
  for _, name in ipairs(sb2_util.sortedKeys(env.tags.item_overrides)) do
    if env.tags.item_overrides[name].category == category and _basePrice(env, name) ~= nil then
      names[#names + 1] = name
      total = total + math.max(1, math.floor(_baseline(env, name, category)))
    end
  end
  if total == 0 then return nil end
  local roll = sb2_prng.new(sb2_prng.hash(env.world_seed, "contract", station_id, day, category)):nextInt(1, total)
  for i = 1, #names do
    roll = roll - math.max(1, math.floor(_baseline(env, names[i], category)))
    if roll <= 0 then return names[i] end
  end
  return names[#names]
end

-- Internal
local function _systemKey(rec)
  if rec.system_key ~= nil then return rec.system_key end
  if type(rec.world_coords) == "table" and #rec.world_coords >= 3 then return sb2_station.systemKey(rec.world_coords) end
  return nil
end

-- Public API (stable)
-- Aktivna blokada cudzej frakcie nad stanicou (najstarsia) alebo nil.
function sb2_contract_board.blockadeOf(fs, rec, day, factions)
  local events = sb2_faction_state.activeEvents(fs, day, "blockade")
  if #events == 0 then return nil end
  local owner = sb2_faction_state.sphereOwner(fs, rec.station_id, factions)
  local key = _systemKey(rec)
  for i = 1, #events do
    local ev = events[i]
    if ev.faction ~= owner and (ev.target_station == rec.station_id or (key ~= nil and ev.regional_key == key)) then
      return ev
    end
  end
  return nil
end

-- Internal: dovod zmluvy (7.2) a pripadny kluc priciny v denniku
local function _why(template_type, blockade, category, level)
  local pct = sb2_util.round((1 - level) * 100)
  if template_type == "blockade" then
    return { key = "contract.why.blockade", params = { faction = blockade.faction, since = blockade.started_day or 0 } },
      "fev:" .. blockade.id
  end
  if blockade ~= nil then
    return { key = "contract.why.shortage_blockade", params = { faction = blockade.faction, category = category, pct = pct } },
      "fev:" .. blockade.id
  end
  return { key = "contract.why.shortage", params = { category = category, pct = pct } }, nil
end

-- Internal: vojna vlastnika sfery stanice (docs/quests-bosses-arenas.md 3.2 war_supply): { owner, enemy, days } | nil
local function _warOf(fs, rec, factions)
  local owner = sb2_faction_state.sphereOwner(fs, rec.station_id, factions)
  local f = owner and fs.factions[owner] or nil
  if f == nil or f.at_war_with == nil then return nil end
  return { owner = owner, enemy = f.at_war_with, days = f.war_days or 0 }
end

-- Public API (stable)
-- Zlozi a zapise zmluvu. opts = { template_id, rec, category, day, blockade?, why?, cause_key? }.
-- Vrati zmluvu alebo nil (ziadny pouzitelny item).
function sb2_contract_board.post(state, env, fs, opts)
  local t = env.cfg.templates[opts.template_id]
  local rec, category, day = opts.rec, opts.category, opts.day
  local item = _pickItem(env, rec.station_id, category, day)
  if item == nil then return nil end
  local base = _basePrice(env, item)
  local level = (rec.category_snapshot and rec.category_snapshot[category]) or 1.0
  local ref = base * sb2_supply.priceFactor(level, env.supply_cfg)
  if opts.blockade ~= nil then ref = ref * (1 + env.factions.effects.blockade_price_modifier) end
  local reward = math.ceil(math.min(ref * (1 + t.reward.premium), base * t.reward.max_base_multiple))
  local baseline = _baseline(env, item, category)
  local q = t.quantity
  local quantity = sb2_util.round(baseline * q.baseline_days / q.round_to) * q.round_to
  quantity = math.floor(sb2_util.clamp(quantity, q.min, q.max))
  local expires = day + t.duration_days
  if t.duration_until_event_end and opts.blockade ~= nil then
    expires = math.max(day + 1, math.min(expires, opts.blockade.expires_day))
  end
  local why, cause_key = opts.why, opts.cause_key
  if why == nil and opts.war ~= nil then
    local w = opts.war
    why = { key = "contract.why.war_supply", params = { owner = w.owner, faction = w.enemy, category = category,
      pct = sb2_util.round((1 - level) * 100), since = math.max(0, day - w.days) } }
    local a, b = w.owner, w.enemy
    if b < a then a, b = b, a end
    cause_key = "war:" .. a .. "|" .. b
  end
  if why == nil then why, cause_key = _why(t.trigger.type, opts.blockade, category, level) end
  local id = string.format("ct_%04d", state.next_seq)
  state.next_seq = state.next_seq + 1
  local c = { id = id, kind = "delivery", template = opts.template_id, station_id = rec.station_id,
    station_name = rec.display_name, system_key = _systemKey(rec), category = category, item = item,
    quantity = quantity, remaining = quantity, overfill = 0, unit_reward = reward, ref_price = math.ceil(ref),
    base_price = base, baseline = baseline, issuer = sb2_faction_state.sphereOwner(fs, rec.station_id, env.factions),
    posted_day = day, expires_day = expires, status = "open", why = why, contributions = {}, convoy_reduced = {},
    price_effect = { delivered_total = 0, magnitude = 0 }, severity = t.severity,
    effects = sb2_util.deepCopy(t.effects), hide = t.hide_at_station_merchants }
  state.contracts[id] = c
  state.stats.posted = state.stats.posted + 1
  return c, cause_key
end

-- Internal: expiracia, stanica/item zmizli, konvoje
local function _adjust(state, env, universe, stations, day, out)
  local ids = sb2_contract_state.ids(state)
  for i = 1, #ids do
    local c = state.contracts[ids[i]]
    if c.status == "open" then
      if stations[c.station_id] == nil or _basePrice(env, c.item) == nil then
        sb2_contract_state.close(state, c, "cancelled", day, env.cfg)
        out.touched[c.station_id] = true
      else
        for j = 1, #(universe.trade_flows or {}) do
          local v = universe.trade_flows[j]
          local n = v.items and v.items[c.item]
          if c.status == "open" and n and v.status ~= "lost" and v.dest_station == c.station_id and v.arrive_day > c.posted_day
              and v.arrive_day <= day and c.convoy_reduced[v.id] == nil then
            local reserved = sb2_contract_state.reserved(state, c.id)
            local cut = math.max(0, math.min(n, c.remaining - reserved))
            c.convoy_reduced[v.id] = cut
            if cut > 0 then
              c.remaining = c.remaining - cut
              out.events[#out.events + 1] = { type = "reduced", contract = c, count = cut }
              if c.remaining <= 0 then
                sb2_contract_state.close(state, c, "filled_by_convoy", day, env.cfg)
                out.touched[c.station_id] = true
              end
            end
          end
        end
        if c.status == "open" and day >= c.expires_day then
          sb2_contract_state.close(state, c, "expired", day, env.cfg)
          out.events[#out.events + 1] = { type = "expired", contract = c }
          out.touched[c.station_id] = true
        end
      end
    end
  end
end

-- Internal: kandidati na novu zmluvu (zoradene podla skore, stanice, kategorie, sablony)
local function _candidates(state, env, universe, fs, day)
  local list = {}
  local template_ids = sb2_util.sortedKeys(env.cfg.templates)
  for i = 1, #universe.known_stations do
    local rec = universe.known_stations[i]
    -- bez doruceni (no_state) nema stanica trh ani ceny: zmluvu nedostane (3.4)
    if rec.snapshot_day ~= nil then
      local blockade = sb2_contract_board.blockadeOf(fs, rec, day, env.factions)
      local war = _warOf(fs, rec, env.factions)
      for t = 1, #template_ids do
        local tid = template_ids[t]
        local tpl = env.cfg.templates[tid]
        if tpl.enabled then
          for k = 1, #tpl.categories do
            local category = tpl.categories[k]
            local level = rec.category_snapshot and rec.category_snapshot[category]
            local score, bl = nil, blockade
            if tpl.trigger.type == "shortage" and level ~= nil and level <= tpl.trigger.max_level then
              score = tpl.priority + (tpl.trigger.max_level - level)
            elseif tpl.trigger.type == "blockade" and blockade ~= nil
                and day - (blockade.started_day or day) >= tpl.trigger.min_event_days then
              score = tpl.priority
            elseif tpl.trigger.type == "war" and war ~= nil and war.days >= tpl.trigger.min_war_days
                and level ~= nil and level <= tpl.trigger.max_level then
              score = tpl.priority + (tpl.trigger.max_level - level)
            end
            if score ~= nil then
              list[#list + 1] = { score = score, rec = rec, category = category, template_id = tid, blockade = bl,
                war = tpl.trigger.type == "war" and war or nil }
            end
          end
        end
      end
    end
  end
  table.sort(list, function(a, b)
    if a.score ~= b.score then return a.score > b.score end
    if a.rec.station_id ~= b.rec.station_id then return a.rec.station_id < b.rec.station_id end
    if a.category ~= b.category then return a.category < b.category end
    return a.template_id < b.template_id
  end)
  return list
end

-- Public API (stable)
-- Jeden den: uprava zmluv a (ak opts.post) vypisanie novych. Pri catch-upe sa nove zmluvy vypisu iba v
-- poslednom dni okna. Vrati { events = { {type, contract, count?, cause_key?} }, touched = {station_id=true} }.
function sb2_contract_board.day(state, env, universe, fs, day, opts)
  local out = { events = {}, touched = {} }
  local stations = {}
  for i = 1, #universe.known_stations do stations[universe.known_stations[i].station_id] = universe.known_stations[i] end
  _adjust(state, env, universe, stations, day, out)
  for key, until_day in pairs(state.cooldowns) do
    if until_day <= day then state.cooldowns[key] = nil end
  end
  if opts.post then
    local list = _candidates(state, env, universe, fs, day)
    local limits = env.cfg.limits
    for i = 1, #list do
      if sb2_contract_state.openCount(state) >= limits.max_open_total then break end
      local x = list[i]
      local sid = x.rec.station_id
      if not sb2_contract_state.hasOpen(state, sid, x.category)
          and state.cooldowns[sid .. "|" .. x.category] == nil
          and sb2_contract_state.openCount(state, sid) < limits.max_open_per_station then
        local c, cause_key = sb2_contract_board.post(state, env, fs, { template_id = x.template_id, rec = x.rec,
          category = x.category, day = day, blockade = x.blockade, war = x.war })
        if c ~= nil then
          out.events[#out.events + 1] = { type = "posted", contract = c, cause_key = cause_key }
          out.touched[sid] = true
        end
      end
    end
  end
  return out
end

_G["sb2_contract_board"] = sb2_contract_board
return sb2_contract_board
