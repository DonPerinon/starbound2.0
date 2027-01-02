-- mod/scripts/sb2_merchant_hook.lua
-- Ciste jadro merchant hooku (M6, docs/merchant-hook.md): z market stavu stanice zlozi
-- snapshot cien (pomer ku zakladnej cene + text dovodov) a dekoruje merchant config
-- (OpenMerchantInterface) per-item `price`, `priceReason` a `sellPrices` (OpenStarbound F1).
-- Ziadne engine API: texty, ceny polozky a config dostane cez parametre, preto je testovatelne.
-- Pravidlo: FU cena je zaklad, ekonomika ju iba skaluje pomerom final/base; polozky, ktore
-- ekonomika nesleduje, ostanu bajt po bajte nedotknute (FU compatibility first).
-- Used by: sb2_merchant_glue (engine strana), tests
-- Performance: buildSnapshot raz za cache_ttl_seconds; decorate per otvorenie obchodnika
--   (O(pocet poloziek), ziadny JSON parse)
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
local sb2_market_view = sb2_load("sb2_market_view")
local sb2_commodity_groups = sb2_load("sb2_commodity_groups")

local sb2_merchant_hook = {}

sb2_merchant_hook.CONFIG_PATH = "/configs/sb2_merchants.config"
sb2_merchant_hook.OPEN_ACTION = "OpenMerchantInterface"
-- pane tlacidla zmluv v okne obchodnika (fork F15, interactData.scriptPaneButton)
sb2_merchant_hook.CONTRACTS_PANE = "/interface/scripted/sb2_jobs/sb2_jobs.config" -- cela nastenka stanice
-- pane zmluv pred nastenkou: otvorene okna obchodnika ho mozu este mat v configu
local OLD_CONTRACTS_PANE = "/sb2_contracts/" -- cast cesty, subor uz neexistuje

local STRING_FIELDS = { "reason_line_format", "color_price_up", "color_price_down", "color_header", "color_reset" }

-- Internal
local function _isNonNegNumber(v) return type(v) == "number" and v >= 0 and v == v end

-- Public API (stable)
function sb2_merchant_hook.validateConfig(cfg)
  sb2_util.require(type(cfg) == "table", "merchant config must be a table")
  sb2_util.require(cfg.schema_version == 1, "merchant config schema_version must be 1")
  sb2_util.require(type(cfg.enabled) == "boolean", "merchant config: 'enabled' must be a boolean")
  sb2_util.require(type(cfg.show_header) == "boolean", "merchant config: 'show_header' must be a boolean")
  sb2_util.require(type(cfg.sell_prices) == "boolean", "merchant config: 'sell_prices' must be a boolean")
  sb2_util.require(type(cfg.cache_ttl_seconds) == "number" and cfg.cache_ttl_seconds >= 0, "merchant config: 'cache_ttl_seconds' must be >= 0")
  sb2_util.require(_isNonNegNumber(cfg.language_cache_seconds), "merchant config: 'language_cache_seconds' must be >= 0")
  sb2_util.require(type(cfg.default_sell_factor) == "number" and cfg.default_sell_factor >= 0, "merchant config: 'default_sell_factor' must be >= 0")
  sb2_util.require(type(cfg.max_reason_lines) == "number" and cfg.max_reason_lines >= 0 and cfg.max_reason_lines == math.floor(cfg.max_reason_lines),
    "merchant config: 'max_reason_lines' must be an integer >= 0")
  for _, name in ipairs(STRING_FIELDS) do
    sb2_util.require(type(cfg[name]) == "string", "merchant config: '" .. name .. "' must be a string")
  end
  for _, section in ipairs({ { "npc", "exclude_types" }, { "objects", "exclude_names" } }) do
    local s = cfg[section[1]]
    sb2_util.require(type(s) == "table" and type(s.enabled) == "boolean", "merchant config: '" .. section[1] .. ".enabled' must be a boolean")
    sb2_util.require(type(s[section[2]]) == "table", "merchant config: '" .. section[1] .. "." .. section[2] .. "' must be a list")
    for i = 1, #s[section[2]] do
      sb2_util.require(type(s[section[2]][i]) == "string", "merchant config: '" .. section[1] .. "." .. section[2] .. "' must contain strings")
    end
  end
  return true
end

-- Public API (stable)
-- true, ak je `name` v zozname vynimiek (config.npc.exclude_types / objects.exclude_names).
function sb2_merchant_hook.isExcluded(list, name)
  for i = 1, #list do
    if list[i] == name then return true end
  end
  return false
end

-- Internal: top_reasons polozky + text z eventu (`event_reasons`), rovnako ako breakdownRows
local function _reasonsFor(item)
  local out = {}
  local src = item.top_reasons_cache or {}
  for i = 1, #src do
    local r = sb2_util.deepCopy(src[i])
    local ev = item.event_reasons and item.event_reasons[r.label]
    if ev ~= nil then r.reason = ev end
    if r.label == "chain_input" and item.chain_reason ~= nil then r.chain = sb2_util.deepCopy(item.chain_reason) end
    out[i] = r
  end
  return out
end

-- Public API (stable)
-- Snapshot cien stanice pre jeden jazyk.
-- state: validovany market state (schema 2); opts = { cfg = merchant config, labels = i18n "reason",
--   suffix_labels = i18n "faction", translate = sb2_i18n.t }
-- opts.groups (volitelne, sb2_commodity_groups.data()): zaznamy skupin komodit "sb2grp_*" sa rozpisu na
-- cleny skupiny (pomer orezany na ratio_min..max, polozka ma group = true a base = cena FU z dat).
-- Vrati { day, items = { [name] = { ratio, base, final, reason = string|nil, group = bool|nil } } }.
-- Polozky s pomerom 1 (final == base) sa vynechaju: nic sa na nich nemeni.
function sb2_merchant_hook.buildSnapshot(state, opts)
  sb2_util.require(type(state) == "table" and type(state.items) == "table", "buildSnapshot: market state required")
  sb2_util.require(type(opts) == "table" and type(opts.cfg) == "table" and type(opts.translate) == "function"
    and type(opts.labels) == "table", "buildSnapshot: opts.cfg, opts.labels and opts.translate required")
  local cfg = opts.cfg
  local snapshot = { day = state.day_index, items = {} }
  local names = sb2_util.sortedKeys(state.items)
  for i = 1, #names do
    local item = state.items[names[i]]
    local base = item.base_price
    local final = item.last_final_price or base
    if type(base) == "number" and base > 0 and type(final) == "number" and final > 0 then
      local ratio = final / base
      local lines = {}
      local reasons = _reasonsFor(item)
      if cfg.max_reason_lines > 0 and #reasons > 0 then
        local texts = sb2_market_view.reasonLines(reasons, opts.labels, cfg.reason_line_format, opts.suffix_labels, opts.translate, opts.item_name)
        for j = 1, math.min(#texts, cfg.max_reason_lines) do
          local color = reasons[j].delta_pct >= 0 and cfg.color_price_up or cfg.color_price_down
          lines[#lines + 1] = color .. texts[j] .. cfg.color_reset
        end
      end
      local group = opts.groups and sb2_commodity_groups.groupOfEntry(names[i]) or nil
      if group ~= nil then ratio = sb2_commodity_groups.clampRatio(opts.groups, ratio) end
      -- cena sa nezmenila (final == base): FU cena ostane, nie je co vysvetlovat
      if ratio ~= 1 then
        local reason = nil
        if #lines > 0 then
          if cfg.show_header then
            local pct = sb2_util.round((ratio - 1) * 100)
            table.insert(lines, 1, cfg.color_header .. opts.translate("merchant.header", pct) .. cfg.color_reset)
          end
          if group ~= nil then
            table.insert(lines, cfg.color_header .. opts.translate("merchant.group",
              opts.translate("group." .. group)) .. cfg.color_reset)
          end
          reason = table.concat(lines, "\n")
        end
        if group == nil then
          snapshot.items[names[i]] = { ratio = ratio, base = base, final = final, reason = reason }
        else
          -- cleny skupiny; predmet s vlastnym zaznamom v trhu ma prednost
          for member, price in pairs(opts.groups.cfg.members[group] or {}) do
            if state.items[member] == nil then
              snapshot.items[member] = { ratio = ratio, base = price, final = price * ratio, reason = reason, group = true }
            end
          end
        end
      end
    end
  end
  return snapshot
end

-- Internal: nazov polozky a pocet z `items[i].item` (string alebo descriptor)
local function _entryItem(entry)
  local it = entry.item
  if type(it) == "string" then return it, 1 end
  if type(it) == "table" and type(it.name) == "string" then
    local count = it.count
    if type(count) ~= "number" or count < 1 then count = 1 end
    return it.name, count
  end
  return nil, 1
end

-- Public API (stable)
-- Vrati { config, stats } - NOVY config (vstup sa nemeni); stats = { priced, reasons, sell }.
-- trading = config pre OpenMerchantInterface; snapshot z buildSnapshot;
-- opts = { cfg = merchant config, unit_price = fn(name) -> number|nil (FU/vanilla cena kusu),
--   sell_max_error (cleny skupin, default 0.1) }.
-- Ak sa nic nezmenilo, vrati sa ten isty `trading` (stats samé nuly).
function sb2_merchant_hook.decorate(trading, snapshot, opts)
  sb2_util.require(type(trading) == "table", "decorate: trading config must be a table")
  sb2_util.require(type(snapshot) == "table" and type(snapshot.items) == "table", "decorate: snapshot required")
  sb2_util.require(type(opts) == "table" and type(opts.cfg) == "table" and type(opts.unit_price) == "function",
    "decorate: opts.cfg and opts.unit_price required")
  local stats = { priced = 0, reasons = 0, sell = 0 }
  opts.sell_max_error = opts.sell_max_error or 0.1
  local out = nil
  local function ensure()
    if out == nil then
      out = {}
      for k, v in pairs(trading) do out[k] = v end
    end
    return out
  end

  -- zmluva na dodavku: item otvorenej zmluvy obchodnici stanice nepredavaju ("vypredane"); ak by ostala
  -- ponuka prazdna, necha sa povodna (prazdny zoznam by engine nemusel zniest)
  if opts.hidden ~= nil and next(opts.hidden) ~= nil and type(trading.items) == "table" then
    local keep = {}
    for i = 1, #trading.items do
      local entry = trading.items[i]
      local name = type(entry) == "table" and _entryItem(entry) or nil
      if name == nil or not opts.hidden[name] then keep[#keep + 1] = entry end
    end
    if #keep > 0 and #keep < #trading.items then
      stats.hidden = #trading.items - #keep
      ensure().items = keep
      trading = out
    end
  end

  if type(trading.items) == "table" then
    local new_items = nil
    for i = 1, #trading.items do
      local entry = trading.items[i]
      local name, count = nil, 1
      if type(entry) == "table" then name, count = _entryItem(entry) end
      local snap = name and snapshot.items[name] or nil
      if snap ~= nil then
        local unit = opts.unit_price(name)
        local base_price = entry.price
        if type(base_price) ~= "number" and type(unit) == "number" and unit > 0 then base_price = unit * count end
        if type(base_price) == "number" and base_price > 0 then
          if new_items == nil then
            new_items = {}
            for j = 1, #trading.items do new_items[j] = trading.items[j] end
          end
          local copy = {}
          for k, v in pairs(entry) do copy[k] = v end
          copy.price = math.max(1, sb2_util.round(base_price * snap.ratio))
          if snap.reason ~= nil then
            copy.priceReason = snap.reason
            stats.reasons = stats.reasons + 1
          end
          new_items[i] = copy
          stats.priced = stats.priced + 1
        end
      end
    end
    if new_items ~= nil then ensure().items = new_items end
  end

  if opts.cfg.sell_prices then
    local factor = trading.sellFactor
    if type(factor) ~= "number" or factor < 0 then factor = opts.cfg.default_sell_factor end
    local sell = nil
    local existing = type(trading.sellPrices) == "table" and trading.sellPrices or nil
    for name, snap in pairs(snapshot.items) do
      -- vlastny zaznam obchodnika ma prednost (obchodnik, ktory vykupuje inak, sa neprepisuje)
      if existing == nil or existing[name] == nil then
        -- cleny skupin (stovky): cena z dat, ziadny root.itemConfig na kazdy
        local unit = not snap.group and opts.unit_price(name) or nil
        if type(unit) ~= "number" or unit <= 0 then unit = snap.base end
        local exact = unit * snap.ratio * factor
        local value = math.max(0, sb2_util.round(exact))
        -- sellPrices je cele cislo za kus: pri lacnych clenoch skupin by zaokruhlenie skreslilo cenu
        -- (1.4 -> 1), vtedy ostane vypocet enginu z ceny FU (round za cely stoh)
        if not snap.group or (exact > 0 and math.abs(value - exact) <= exact * opts.sell_max_error
            and value ~= sb2_util.round(unit * factor)) then
          if sell == nil then
            sell = {}
            if existing ~= nil then for k, v in pairs(existing) do sell[k] = v end end
          end
          sell[name] = value
          stats.sell = stats.sell + 1
        end
      end
    end
    if sell ~= nil then ensure().sellPrices = sell end
  end

  if out == nil then return trading, stats end
  return out, stats
end

-- Public API (stable)
-- Reputacia hraca u vlastnika stanice (docs/faction-reputation.md 6.1, 6.2): per-hrac prirazka na uz zlozeny
-- config (market stav sa nemeni). opts = { price = prirazka nakupu (+0.15 = o 15 % drahsie, vykup opacne),
--   reason = text riadku dovodu|nil, hide_strategic = bool, is_strategic(name) -> bool, unit_price(name),
--   tracked(name) -> bool, buy_factor, sell_factor, max_sell_ratio, warn(name) (volitelne) }.
-- Vrati novy config (alebo povodny ak sa nic nemeni) a stats = { priced, hidden, empty }. empty = po skryti
-- strategickych poloziek neostalo nic -> volajuci obchod neotvori.
-- Invariant: vykup <= max_sell_ratio x nakup pre kazdu ponukanu polozku s vlastnou vykupnou cenou.
function sb2_merchant_hook.applyReputation(trading, opts)
  sb2_util.require(type(trading) == "table" and type(opts) == "table" and type(opts.unit_price) == "function",
    "applyReputation: trading and opts.unit_price required")
  local m = opts.price or 0
  local stats = { priced = 0, hidden = 0, empty = false }
  local hide = opts.hide_strategic and type(opts.is_strategic) == "function"
  if m == 0 and not hide then return trading, stats end
  local out = {}
  for k, v in pairs(trading) do out[k] = v end
  local buy_factor = type(trading.buyFactor) == "number" and trading.buyFactor or opts.buy_factor or 1
  local factor = type(trading.sellFactor) == "number" and trading.sellFactor >= 0 and trading.sellFactor
    or opts.sell_factor or 0
  local sell = {}
  if type(trading.sellPrices) == "table" then
    for name, v in pairs(trading.sellPrices) do sell[name] = v end
  end
  local buy_unit = {}
  if type(trading.items) == "table" then
    local items = {}
    for i = 1, #trading.items do
      local entry = trading.items[i]
      local name, count = nil, 1
      if type(entry) == "table" then name, count = _entryItem(entry) end
      if name ~= nil and hide and opts.is_strategic(name) then
        stats.hidden = stats.hidden + 1
      else
        if name ~= nil then
          local unit = opts.unit_price(name)
          local base = entry.price
          if type(base) ~= "number" and type(unit) == "number" and unit > 0 then base = unit * count end
          if type(base) == "number" and base > 0 then
            if m ~= 0 then
              local copy = {}
              for k, v in pairs(entry) do copy[k] = v end
              base = math.max(1, sb2_util.round(base * (1 + m)))
              copy.price = base
              if opts.reason ~= nil then
                copy.priceReason = copy.priceReason and (copy.priceReason .. "\n" .. opts.reason) or opts.reason
              end
              entry = copy
              stats.priced = stats.priced + 1
            end
            buy_unit[name] = base * buy_factor / count
            -- sledovany ponukany tovar bez vlastnej vykupnej ceny: doplnit (generovane zbrane sa nikdy neprepisu)
            if sell[name] == nil and type(unit) == "number" and unit > 0 and opts.tracked ~= nil and opts.tracked(name) then
              sell[name] = sb2_util.round(unit * factor)
            end
          end
        end
        items[#items + 1] = entry
      end
    end
    out.items = items
    stats.empty = #items == 0 and stats.hidden > 0
  end
  local any = false
  for name, v in pairs(sell) do
    any = true
    if type(v) == "number" then
      local price = math.max(0, sb2_util.round(v * (1 - m)))
      local limit = buy_unit[name] and math.floor(buy_unit[name] * (opts.max_sell_ratio or 0.9)) or nil
      if limit ~= nil and price > limit then
        price = math.max(0, limit)
        if opts.warn ~= nil then opts.warn(name) end
      end
      sell[name] = price
    end
  end
  if any then out.sellPrices = sell end
  return out, stats
end

-- Public API (stable)
-- Pomocne: je to merchant akcia? (action = { "OpenMerchantInterface", config })
function sb2_merchant_hook.isMerchantAction(action)
  return type(action) == "table" and action[1] == sb2_merchant_hook.OPEN_ACTION and type(action[2]) == "table"
end

-- Public API (stable)
-- Tlacidlo "Zmluvy (N)" v okne obchodnika (fork F15; iny engine kluc ignoruje). count > 0 prida
-- scriptPaneButton, inak sa odstrani nase (stare) tlacidlo. Cudzie tlacidlo ineho modu ostava.
-- Nikdy nemeni vstupnu tabulku (pri zmene vrati plytku kopiu).
function sb2_merchant_hook.withContractButton(trading, count, caption)
  local old = trading.scriptPaneButton
  local ours = type(old) == "table" and (old.pane == sb2_merchant_hook.CONTRACTS_PANE or type(old.pane) == "string" and old.pane:find(OLD_CONTRACTS_PANE, 1, true) ~= nil)
  if old ~= nil and not ours then return trading end
  local button = nil
  if count > 0 and type(caption) == "string" and caption ~= "" then
    button = { caption = caption, pane = sb2_merchant_hook.CONTRACTS_PANE, count = count }
  end
  if button == nil and old == nil then return trading end
  local out = {}
  for k, v in pairs(trading) do out[k] = v end
  out.scriptPaneButton = button
  return out
end

_G["sb2_merchant_hook"] = sb2_merchant_hook
return sb2_merchant_hook
