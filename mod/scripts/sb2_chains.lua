-- mod/scripts/sb2_chains.lua
-- Industrial chains (docs/industrial-chains.md): a change of an input price travels to the product of
-- the FU recipe on the same station, damped (pass_through), bounded and one economic day late.
-- Recipes come from the generated /configs/sb2_chains.config (tools/gen_chains.py), design rules from
-- /configs/sb2_chains_rules.config. FU recipes and prices are only read, never changed.
-- Pure module over tables; the only engine calls are in runtime() (asset load, recipe fingerprint).
-- Used by: sb2_economy_day (station step), sb2_supply (production cut), sb2_market object and pane
-- Performance: runtime() once per context; snapshot/apply once per station and day (< 1 ms)
-- Lua 5.1 only.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_budget = sb2_load("sb2_budget")
local sb2_util = sb2_load("sb2_util")
local sb2_config = sb2_load("sb2_config")
local sb2_pricing = sb2_load("sb2_pricing")
local sb2_supply = sb2_load("sb2_supply")

local sb2_chains = {}

sb2_chains.RULES_PATH = "/configs/sb2_chains_rules.config"
sb2_chains.DATA_PATH = "/configs/sb2_chains.config"
sb2_chains.TAGS_PATH = "/configs/sb2_economy_tags.config"

local cached = nil

local function _log(level, msg)
  if type(sb) ~= "table" then return end
  local f = (level == "error" and sb.logError) or (level == "warn" and sb.logWarn) or sb.logInfo
  f((("[SB2_CHAINS] " .. msg):gsub("%%", "%%%%")))
end

local function _number(v) return type(v) == "number" and v == v end

local function _bounds(b, what)
  sb2_util.require(type(b) == "table" and _number(b.min) and _number(b.max) and b.min > 0 and b.min <= b.max,
    "chain rules: " .. what .. " needs 0 < min <= max")
end

local function _share(v, what)
  sb2_util.require(_number(v) and v >= 0 and v < 1, "chain rules: " .. what .. " must be in [0, 1)")
end

-- Public API (stable): validation of sb2_chains_rules.config, error on any problem (no silent failures)
function sb2_chains.validateRules(rules, tags)
  sb2_util.require(type(rules) == "table" and rules.schema_version == 1, "chain rules: schema_version must be 1")
  sb2_util.require(type(rules.enabled) == "boolean", "chain rules: enabled must be true or false")
  sb2_util.require(type(tags) == "table" and type(tags.category_defaults) == "table", "chain rules: economy tags required")
  local function category(c, what)
    sb2_util.require(tags.category_defaults[c] ~= nil, "chain rules: unknown category '" .. tostring(c) .. "' in " .. what)
  end
  sb2_util.require(type(rules.pass_through) == "table", "chain rules: pass_through required")
  _share(rules.pass_through.default, "pass_through.default")
  for role, by_category in pairs(rules.pass_through.role or {}) do
    for c, v in pairs(by_category) do
      category(c, "pass_through.role." .. role)
      _share(v, "pass_through.role." .. role .. "." .. c)
    end
  end
  _bounds(rules.chain_bounds, "chain_bounds")
  _bounds(rules.derived_bounds, "derived_bounds")
  sb2_util.require(type(rules.category_chains) == "table", "chain rules: category_chains required")
  for i = 1, #rules.category_chains do
    local row = rules.category_chains[i]
    category(row["out"], "category_chains")
    category(row["in"], "category_chains")
    sb2_util.require(_number(row.draw) and row.draw >= 0, "chain rules: category_chains draw must be >= 0")
  end
  sb2_util.require(type(rules.supply) == "table", "chain rules: supply required")
  _share(rules.supply.low, "supply.low")
  sb2_util.require(_number(rules.supply.full) and rules.supply.full > rules.supply.low,
    "chain rules: supply.full must be above supply.low")
  sb2_util.require(_number(rules.supply.floor) and rules.supply.floor >= 0 and rules.supply.floor <= 1,
    "chain rules: supply.floor must be in [0, 1]")
  sb2_util.require(type(rules.roles) == "table" and type(rules.role_order) == "table", "chain rules: roles and role_order required")
  for i = 1, #rules.role_order do
    local role = rules.roles[rules.role_order[i]]
    sb2_util.require(type(role) == "table", "chain rules: role_order names unknown role " .. tostring(rules.role_order[i]))
    category(role.when_exports, "roles." .. rules.role_order[i])
  end
  local a = rules.anti_exploit
  sb2_util.require(type(a) == "table" and _number(a.guard) and a.guard > 0 and a.guard <= 1,
    "chain rules: anti_exploit.guard must be in (0, 1]")
  _share(a.min_headroom, "anti_exploit.min_headroom")
  local e = rules.events
  sb2_util.require(type(e) == "table" and _number(e.cut_threshold) and _number(e.end_threshold)
    and e.cut_threshold <= e.end_threshold and _number(e.chain_events_per_day),
    "chain rules: events needs cut_threshold <= end_threshold and chain_events_per_day")
  sb2_util.require(_number(rules.sentinel_drift_threshold), "chain rules: sentinel_drift_threshold required")
  return true
end

-- Public API (stable): validation of the generated recipe data
function sb2_chains.validateData(data)
  sb2_util.require(type(data) == "table" and data.schema_version == 1, "chain data: schema_version must be 1")
  sb2_util.require(type(data.fu_fingerprint) == "string", "chain data: fu_fingerprint missing")
  sb2_util.require(type(data.edges) == "table" and type(data.sentinels) == "table", "chain data: edges and sentinels required")
  for name, edge in pairs(data.edges) do
    sb2_util.require(type(edge) == "table" and type(edge["in"]) == "table" and _number(edge.safe_ratio)
      and _number(edge.count) and edge.count > 0, "chain data: bad edge " .. tostring(name))
    local total = 0
    for i = 1, #edge["in"] do
      local e = edge["in"][i]
      sb2_util.require(type(e[1]) == "string" and _number(e[2]) and e[2] > 0 and _number(e[3]),
        "chain data: bad input of " .. tostring(name))
      total = total + e[2]
    end
    sb2_util.require(total <= 1.001, "chain data: weights of " .. tostring(name) .. " exceed 1")
  end
  return true
end

-- Internal: does recipe `r` (root.recipesForItem entry) match the sentinel?
local function _matches(r, s)
  local out = r.output or {}
  if (out.count or 1) ~= s.count then return false end
  local have = {}
  for _, entry in ipairs(r.input or {}) do
    local name = entry.name or entry.item
    if name == nil then return false end
    have[name] = (have[name] or 0) + (entry.count or 1)
  end
  for name, count in pairs(s["in"]) do
    if have[name] ~= count then return false end
    have[name] = nil
  end
  return next(have) == nil
end

-- Public API (stable): compare the sentinel recipes with the running game.
-- recipes_for(item) -> list of recipes. Returns { checked, mismatched = { names }, drift = bool }.
function sb2_chains.checkSentinels(sentinels, recipes_for, threshold)
  local result = { checked = 0, mismatched = {}, drift = false }
  for i = 1, #sentinels do
    local s = sentinels[i]
    local ok, list = pcall(recipes_for, s.out)
    local found = false
    if ok and type(list) == "table" then
      for _, r in ipairs(list) do
        if _matches(r, s) then found = true break end
      end
    end
    result.checked = result.checked + 1
    if not found then result.mismatched[#result.mismatched + 1] = s.out end
  end
  result.drift = result.checked > 0 and (#result.mismatched / result.checked) > threshold
  return result
end

-- Internal: generated data; broken or missing data only turns the chains off (the economy runs on)
local function _loadData()
  local ok, data = pcall(sb2_config.load, sb2_chains.DATA_PATH)
  if not ok then return nil, tostring(data) end
  local vok, verr = pcall(sb2_chains.validateData, data)
  if not vok then return nil, tostring(verr) end
  return data
end

-- Public API (stable): build the runtime object. env (tests) may give recipes_for / item_exists.
-- Returns { active = bool, status = "ok"|"disabled"|"broken"|"drift", rules, data|nil }.
function sb2_chains.build(rules, data, env)
  local out = { active = false, status = "disabled", rules = rules }
  if not rules.enabled then return out end
  if data == nil then
    out.status = "broken"
    return out
  end
  env = env or {}
  local recipes_for = env.recipes_for
  if recipes_for == nil and type(root) == "table" and type(root.recipesForItem) == "function" then
    recipes_for = root.recipesForItem
  end
  if recipes_for ~= nil then
    local check = sb2_chains.checkSentinels(data.sentinels, recipes_for, rules.sentinel_drift_threshold)
    if #check.mismatched > 0 then
      _log("warn", "chains: FU recipe drift, " .. #check.mismatched .. "/" .. check.checked
        .. " sentinels mismatched (" .. table.concat(check.mismatched, ", ") .. "), run tools/gen_chains.py"
        .. (check.drift and "; chains are OFF" or ""))
    end
    if check.drift then
      out.status = "drift"
      return out
    end
  else
    _log("info", "recipe fingerprint not checked (no root.recipesForItem in this context)")
  end
  local item_exists = env.item_exists
  if item_exists == nil and type(root) == "table" and type(root.itemConfig) == "function" then
    item_exists = function(name)
      local ok, cfg = pcall(root.itemConfig, name)
      return ok and cfg ~= nil
    end
  end
  if item_exists ~= nil then
    local seen, missing, edges = {}, {}, {}
    local function exists(name)
      if seen[name] == nil then
        seen[name] = item_exists(name) and true or false
        if not seen[name] then missing[#missing + 1] = name end
      end
      return seen[name]
    end
    for name, edge in pairs(data.edges) do
      local all = exists(name)
      for i = 1, #edge["in"] do all = exists(edge["in"][i][1]) and all end
      if all then edges[name] = edge end
    end
    if #missing > 0 then
      table.sort(missing)
      _log("warn", "items missing in game, their chain edges are skipped: " .. table.concat(missing, ", "))
      local copy = {}
      for k, v in pairs(data) do copy[k] = v end
      copy.edges = edges
      data = copy
    end
  end
  out.active, out.status, out.data = true, "ok", data
  return out
end

-- Public API (stable): runtime object of this script context (loaded once)
function sb2_chains.runtime()
  if cached ~= nil then return cached end
  local rules = sb2_chains.rules()
  local data, err
  if rules.enabled then
    data, err = _loadData()
    if data == nil then _log("error", "chain data unusable, chains are OFF: " .. tostring(err)) end
  end
  cached = sb2_chains.build(rules, data)
  return cached
end

-- Public API (stable): validated design rules (a bad file is an error)
function sb2_chains.rules()
  local rules = sb2_config.load(sb2_chains.RULES_PATH)
  sb2_chains.validateRules(rules, sb2_config.load(sb2_chains.TAGS_PATH))
  return rules
end

-- Internal (tests)
function sb2_chains.reset()
  cached = nil
end

local function _contains(list, value)
  for i = 1, #(list or {}) do
    if list[i] == value then return true end
  end
  return false
end

-- Public API (stable): first role (rules.role_order) the exports give the station, or nil
function sb2_chains.roleOf(exports, rules)
  for i = 1, #rules.role_order do
    local name = rules.role_order[i]
    if _contains(exports, rules.roles[name].when_exports) then return name end
  end
  return nil
end

-- Public API (stable): the first role whose production depends on an input (category_chains) and the
-- category it produces, e.g. { name = "refinery", category = "refined_metal" }; nil = none
function sb2_chains.producerRole(exports, rules)
  for i = 1, #rules.role_order do
    local name = rules.role_order[i]
    local category = rules.roles[name].when_exports
    if _contains(exports, category) then
      for k = 1, #rules.category_chains do
        if rules.category_chains[k]["out"] == category then return { name = name, category = category } end
      end
    end
  end
  return nil
end

-- Public API (stable): share of the input change that reaches a product of `category` on this station
function sb2_chains.passThrough(rules, category, exports)
  for role, by_category in pairs(rules.pass_through.role or {}) do
    local def = rules.roles[role]
    if def ~= nil and def.when_exports == category and by_category[category] ~= nil
        and _contains(exports, category) then
      return by_category[category]
    end
  end
  return rules.pass_through.default
end

-- Internal: copy of an item without the parts that must not travel down a chain (player, noise)
local function _clean(item)
  return {
    base_price = item.base_price,
    local_modifiers = item.local_modifiers,
    regional_modifiers_cached = item.regional_modifiers_cached,
    global_modifiers_cached = item.global_modifiers_cached,
    player_pressure = 0, jitter = 0,
  }
end

-- Public API (stable): price / base of an item without player pressure and jitter
function sb2_chains.cleanFactor(item, ecfg)
  if not _number(item.base_price) or item.base_price <= 0 then return 1 end
  local raw = sb2_pricing.computePrice(_clean(item), ecfg).raw_price / item.base_price
  return sb2_util.clamp(raw, ecfg.min_price_factor, ecfg.max_price_factor)
end

-- Internal: factor of an input the station does not stock: availability of its category
local function _categoryFactor(state, name, tags)
  local def = tags.item_overrides[name]
  if def == nil or state.supply == nil or state.supply[def.category] == nil then return 1 end
  local scfg = sb2_supply.config()
  return sb2_supply.priceFactor(sb2_supply.pricedLevel(state, def.category, scfg), scfg)
end

local function _factor(state, name, tags, ecfg)
  local item = state.items[name]
  if item == nil then return _categoryFactor(state, name, tags) end
  return sb2_chains.cleanFactor(item, ecfg)
end

-- Internal: main reason of an input's price { label, reason|nil }; a chain reason passes its root cause on
local function _rootCause(item, ecfg)
  local reasons = sb2_pricing.topReasons(_clean(item), ecfg)
  for i = 1, #reasons do
    local label = reasons[i].label
    if label == "chain_input" then
      local c = item.chain_reason and item.chain_reason.cause
      return c and { label = c.label, reason = c.reason } or nil
    end
    if label ~= "chain_cap" then
      return { label = label, reason = item.event_reasons and item.event_reasons[label] or nil }
    end
  end
  return nil
end

-- Public API (stable): YESTERDAY's factors of all chain inputs; call BEFORE the day advances.
-- Returns { [input] = { m, cause } } or nil when the chains are off.
function sb2_chains.snapshot(state, chains, ecfg)
  if not chains.active then return nil end
  local tags = sb2_config.load(sb2_chains.TAGS_PATH)
  local out = {}
  for name, edge in pairs(chains.data.edges) do
    sb2_budget.tick()
    if state.items[name] ~= nil then
      for i = 1, #edge["in"] do
        local input = edge["in"][i][1]
        if out[input] == nil then
          local item = state.items[input]
          out[input] = { m = _factor(state, input, tags, ecfg), cause = item and _rootCause(item, ecfg) or nil }
        end
      end
    end
  end
  return out
end

-- Internal: chain depth of an item over tracked edges (processing order for the price cap)
local function _depth(edges, name, seen)
  local edge = edges[name]
  if edge == nil or seen[name] then return 0 end
  seen[name] = true
  local best = 0
  for i = 1, #edge["in"] do best = math.max(best, _depth(edges, edge["in"][i][1], seen) + 1) end
  seen[name] = nil
  return best
end

-- Public API (stable): highest price factor of a product (design 8.4). Buying the inputs and selling the
-- product on the same station pays when factor > inputs_factor * safe_ratio.
-- safe_ratio >= 1: the product may rise up to min_headroom, but never past that break-even (no new loop).
-- safe_ratio < 1: FU itself already pays for the craft, a cap at the input factor would only freeze the
-- product's own shortage or blockade; it may rise min_headroom above its inputs, no further.
function sb2_chains.capFactor(inputs_factor, safe_ratio, guard, min_headroom)
  local headroom = 1 + min_headroom
  if safe_ratio >= 1 then headroom = math.min(headroom, safe_ratio) end
  return inputs_factor * math.max(headroom, safe_ratio * guard)
end

-- Public API (stable): remove all chain modifiers. Returns the names of changed items.
function sb2_chains.clear(state)
  local changed = {}
  for name, item in pairs(state.items) do
    if item.local_modifiers.chain_input ~= nil or item.local_modifiers.chain_cap ~= nil then
      changed[#changed + 1] = name
    end
    item.local_modifiers.chain_input = nil
    item.local_modifiers.chain_cap = nil
    item.chain_reason = nil
  end
  table.sort(changed)
  return changed
end

-- Public API (stable): set local_modifiers.chain_input / chain_cap from the snapshot `prev`.
-- recompute(name) must recompute the price of one item (sb2_market_state.recomputeItem).
function sb2_chains.apply(state, chains, ecfg, prev, recompute)
  local dirty = {}
  for _, name in ipairs(sb2_chains.clear(state)) do dirty[name] = true end
  local edges = chains.active and chains.data.edges or {}
  local order, depth = {}, {}
  for name in pairs(edges) do
    if state.items[name] ~= nil then
      order[#order + 1] = name
      depth[name] = _depth(edges, name, {})
    end
  end
  table.sort(order, function(a, b)
    if depth[a] ~= depth[b] then return depth[a] < depth[b] end
    return a < b
  end)
  for name in pairs(dirty) do
    sb2_budget.tick()
    recompute(name)
  end
  if #order == 0 then return 0 end
  local rules = chains.rules
  local tags = sb2_config.load(sb2_chains.TAGS_PATH)
  local exports = state.chain_station and state.chain_station.exports
  local applied = 0
  for i = 1, #order do
    sb2_budget.tick()
    local name = order[i]
    local edge, item = edges[name], state.items[name]
    local sum, main, main_size = 0, nil, 0
    for k = 1, #edge["in"] do
      local input, w = edge["in"][k][1], edge["in"][k][2]
      local p = prev and prev[input]
      if p ~= nil then
        local part = w * (p.m - 1)
        sum = sum + part
        if math.abs(part) > main_size then main, main_size = { input = input, m = p.m, cause = p.cause }, math.abs(part) end
      end
    end
    local factor = sb2_util.clamp(1 + sb2_chains.passThrough(rules, item.params.category, exports) * sum,
      rules.chain_bounds.min, rules.chain_bounds.max)
    if math.abs(factor - 1) >= 0.001 and main ~= nil then
      item.local_modifiers.chain_input = factor
      item.chain_reason = { input = main.input, pct = sb2_util.round((main.m - 1) * 100), cause = main.cause }
      applied = applied + 1
      recompute(name)
    end
    -- anti-exploit cap against TODAY's input factors (untracked inputs count as 1.0)
    local inputs_factor, used = 0, 0
    for k = 1, #edge["in"] do
      local input, w = edge["in"][k][1], edge["in"][k][2]
      inputs_factor = inputs_factor + w * _factor(state, input, tags, ecfg)
      used = used + w
    end
    inputs_factor = inputs_factor + math.max(0, 1 - used)
    local cap = sb2_chains.capFactor(inputs_factor, edge.safe_ratio, rules.anti_exploit.guard,
      rules.anti_exploit.min_headroom)
    local own = sb2_chains.cleanFactor(item, ecfg)
    if own > cap * 1.0001 then
      item.local_modifiers.chain_cap = cap / own
      recompute(name)
    end
  end
  return applied
end

-- ------------------------------------------------------------------ terminal

-- Public API (stable): "process it here" for a raw item: products made from it alone, valued at the
-- station prices. rows = { [item] = breakdown row }. Returns nil or
-- { units, value, options = { { item, units, value, qty, count } }, best = index|0 (0 = sell raw) }
function sb2_chains.processRows(name, rows, data)
  local raw = rows[name]
  if raw == nil then return nil end
  local products = {}
  for product, edge in pairs(data.edges) do
    local e = edge["in"][1]
    if rows[product] ~= nil and #edge["in"] == 1 and e[1] == name and e[2] >= 0.999 then
      products[#products + 1] = product
    end
  end
  if #products == 0 then return nil end
  table.sort(products)
  local first = data.edges[products[1]]["in"][1][3]
  local units = first * 10
  local out = { units = units, value = units * raw.final, options = {}, best = 0 }
  local best = out.value
  for i = 1, #products do
    local edge = data.edges[products[i]]
    local qty, count = edge["in"][1][3], edge.count
    local made = math.floor(units / qty) * count
    local value = made * rows[products[i]].final
    out.options[i] = { item = products[i], units = made, value = value, qty = qty, count = count }
    if value > best then out.best, best = i, value end
  end
  return out
end

local function _change(row)
  if row.base == nil or row.base <= 0 then return 0 end
  return (row.final - row.base) / row.base * 100
end

-- Internal: "blockade Apex" / "convoy took the stock" / "own consumption"
local function _causeText(cause, ctx)
  if cause == nil then return ctx.translate("chain.cause.use") end
  if cause.kind == "blockade" then
    if cause.faction == nil then return ctx.translate("chain.cause.blockadeUnknown") end
    return ctx.translate("chain.cause.blockade", ctx.translate("faction." .. cause.faction))
  end
  return ctx.translate("chain.cause." .. tostring(cause.kind))
end

local function _roleLine(info, ctx)
  local role = info.role
  if role == nil then return nil end
  local title = ctx.translate("chain.role." .. role.name)
  local ratio = info.cut and info.cut[role.category] or nil
  if ratio == nil then return { text = ctx.translate("chain.role.full", title) } end
  local cause = info.cause and info.cause[role.category] or nil
  local missing = cause and ctx.translate("chain.missing", ctx.translate("market.cat." .. cause["in"]), _causeText(cause, ctx)) or "?"
  return { text = ctx.translate("chain.role.output", title, ctx.percent(sb2_util.round(ratio * 100)), missing) }
end

-- Public API (stable): lines of the terminal chain block of one selected item.
-- rows = { [item] = breakdown row }, info = { role, cut, cause } from the station,
-- ctx = { translate, percent(n) -> text, int(n) -> text, name(item) -> text, reason(row) -> text|nil,
--         max = number of lines }
-- Returns { { pct = number|nil, text } }, empty when the item has no chain.
function sb2_chains.blockLines(name, rows, data, info, ctx)
  local T, out = ctx.translate, {}
  local edge = data.edges[name]
  local process = edge == nil and sb2_chains.processRows(name, rows, data) or nil
  if edge ~= nil then
    for i = 1, math.min(#edge["in"], ctx.max - 1) do
      local input = edge["in"][i][1]
      local row = rows[input]
      if row == nil then
        out[#out + 1] = { text = T("chain.fromMissing", ctx.name(input)) }
      else
        out[#out + 1] = { pct = _change(row),
          text = T("chain.from", ctx.name(input), ctx.int(row.final), ctx.reason(row) or T("market.noReasons")) }
      end
    end
  elseif process ~= nil then
    local best = T("chain.process.best")
    out[#out + 1] = { text = T("chain.process.title") }
    out[#out + 1] = { text = T("chain.process.raw", ctx.int(process.units), ctx.name(name), ctx.int(process.value))
      .. (process.best == 0 and best or "") }
    for i = 1, #process.options do
      local o = process.options[i]
      if #out >= ctx.max then break end
      out[#out + 1] = { text = T("chain.process.option", ctx.int(o.units), ctx.name(o.item), ctx.int(o.qty),
        ctx.int(o.count), ctx.int(o.value)) .. (process.best == i and best or "") }
    end
  end
  local use = data.consumers and data.consumers[name]
  if use ~= nil and #out < ctx.max then
    local names = {}
    for i = 1, #use.top do names[i] = ctx.name(use.top[i]) end
    out[#out + 1] = { text = T("chain.to", ctx.int(use.count), table.concat(names, ", ")) }
  end
  if #out > 0 and #out < ctx.max then
    local role = _roleLine(info, ctx)
    if role ~= nil then out[#out + 1] = role end
  end
  return out
end

_G["sb2_chains"] = sb2_chains
return sb2_chains
