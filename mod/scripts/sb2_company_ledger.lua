-- mod/scripts/sb2_company_ledger.lua
-- Uctovna kniha firmy (docs/trading-company.md 5): append-only riadky, segmenty, uzavierky, overenie zostatkov.
-- Cisty modul, ziadne engine API. Kniha (tabulka `ledger`) je sucast stavu firmy: otvoreny segment zije v tom
-- istom kluci ako zostatky (jeden zapis = ziadny rozpor po pade). Zapecatene segmenty idu do vlastnych klucov.
-- Used by: sb2_company, sb2_company_host, testy
-- Performance: append O(1); zapecatenie raz za `segment` riadkov; query iba pri otvoreni knihy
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
local sb2_storage = sb2_load("sb2_storage")

local sb2_company_ledger = {}

sb2_company_ledger.SEGMENT_PREFIX = "sb2_company_ledger__seg_"
sb2_company_ledger.QUERY_MAX = 50

-- Public API (stable)
function sb2_company_ledger.new()
  return { next_n = 1, next_k = 1, open = {}, sealed = {}, tips = {}, closings = {} }
end

-- Public API (stable)
function sb2_company_ledger.segmentKey(k) return sb2_company_ledger.SEGMENT_PREFIX .. k end

-- Public API (stable): prida riadok (pridelí `n`); volajuci uz nastavil acct, px, bal
function sb2_company_ledger.append(ledger, row)
  row.n = ledger.next_n
  ledger.next_n = row.n + 1
  ledger.open[#ledger.open + 1] = row
  return row
end

-- Public API (stable)
-- Ak je otvoreny segment plny, presunie ho do zapecateneho. Vrati { key, value } na zapis, inak nil.
-- Volajuci zapise segment PRED stavom (sirota po pade sa neskor prepise).
function sb2_company_ledger.seal(ledger, cfg)
  local rows = ledger.open
  if #rows < cfg.segment then return nil end
  local k = ledger.next_k
  local value = { schema_version = 1, k = k, rows = rows }
  ledger.sealed[#ledger.sealed + 1] = { k = k, from_n = rows[1].n, to_n = rows[#rows].n, count = #rows,
    sum = sb2_storage.fingerprint(value) }
  for i = 1, #rows do ledger.tips[rows[i].acct] = rows[i].bal end
  ledger.next_k = k + 1
  ledger.open = {}
  return { key = sb2_company_ledger.segmentKey(k), value = value }
end

-- Public API (stable): riadky zapecateneho segmentu, alebo nil, dovod (chybajuci / poskodeny sa nepouzije)
function sb2_company_ledger.readSegment(meta, load)
  local ok, value = pcall(load, sb2_company_ledger.segmentKey(meta.k))
  if not ok then return nil, tostring(value) end
  if type(value) ~= "table" or type(value.rows) ~= "table" then return nil, "missing" end
  if sb2_storage.fingerprint(value) ~= meta.sum then return nil, "fingerprint mismatch" end
  return value.rows
end

local function _addSum(sums, acct, t, px, count)
  sums[acct] = sums[acct] or {}
  local s = sums[acct][t] or { px = 0, count = 0 }
  s.px, s.count = s.px + px, s.count + count
  sums[acct][t] = s
end

local function _merge(a, b)
  for acct, types in pairs(b.sums) do
    for t, s in pairs(types) do _addSum(a.sums, acct, t, s.px, s.count) end
  end
  for acct, bal in pairs(b.bal) do a.bal[acct] = bal end
  a.to_n, a.to_d = b.to_n, b.to_d
end

-- Public API (stable)
-- Zlozi najstarsie segmenty nad hot_segments do uzavierok (sucty po ucte a type ostavaju). Vrati zoznam klucov
-- na zmazanie (mazat AZ po zapise stavu). Poskodeny segment sa nezmaze a kompakcia sa zastavi (vrati aj dovod).
function sb2_company_ledger.fold(ledger, cfg, load)
  local deletes = {}
  while #ledger.sealed > cfg.hot_segments do
    local meta = ledger.sealed[1]
    local rows, why = sb2_company_ledger.readSegment(meta, load)
    if rows == nil then return deletes, "segment " .. meta.k .. ": " .. why end
    local c = { from_n = meta.from_n, to_n = meta.to_n, from_d = rows[1].d, to_d = rows[#rows].d, sums = {}, bal = {} }
    for i = 1, #rows do
      local r = rows[i]
      _addSum(c.sums, r.acct, r.t, r.px, 1)
      c.bal[r.acct] = r.bal
    end
    ledger.closings[#ledger.closings + 1] = c
    table.remove(ledger.sealed, 1)
    deletes[#deletes + 1] = sb2_company_ledger.segmentKey(meta.k)
  end
  while #ledger.closings > cfg.closings_max do
    _merge(ledger.closings[1], ledger.closings[2])
    table.remove(ledger.closings, 2)
  end
  return deletes
end

-- Public API (stable)
-- Invariant (docs 5.1): zostatok uctu == `bal` posledneho riadku, retaz `bal` v otvorenom segmente sedi.
-- Vrati true | false, popis (ucet a rozdiel).
function sb2_company_ledger.verify(ledger, balances)
  local at = {}
  for acct, bal in pairs(ledger.tips) do at[acct] = bal end
  for i = 1, #ledger.open do
    local r = ledger.open[i]
    local prev = at[r.acct] or 0
    if prev + r.px ~= r.bal then
      return false, string.format("row %s account %s: %.0f %+.0f is not %.0f", tostring(r.n), tostring(r.acct), prev,
        r.px, r.bal)
    end
    at[r.acct] = r.bal
  end
  for acct, bal in pairs(balances) do
    if (at[acct] or 0) ~= bal then
      return false, string.format("account %s: balance %.0f, ledger says %.0f", acct, bal, at[acct] or 0)
    end
  end
  for acct, bal in pairs(at) do
    if (balances[acct] or 0) ~= bal then
      return false, string.format("account %s: balance %.0f, ledger says %.0f", acct, balances[acct] or 0, bal)
    end
  end
  return true
end

local function _match(r, opts)
  if opts.before ~= nil and r.n >= opts.before then return false end
  if opts.member ~= nil and r.a ~= opts.member and r.acct ~= "m:" .. opts.member then return false end
  if opts.type ~= nil and r.t ~= opts.type then return false end
  if opts.account ~= nil and r.acct ~= opts.account then return false end
  return true
end

-- Public API (stable)
-- Riadky od najnovsieho. opts = { before = n, limit <= 50, member, type, account }.
-- Vrati { entries, more, damaged = { k } }.
function sb2_company_ledger.query(ledger, load, opts)
  opts = opts or {}
  local limit = sb2_util.clamp(math.floor(tonumber(opts.limit) or 20), 1, sb2_company_ledger.QUERY_MAX)
  local out, damaged = {}, {}
  local function take(rows)
    for i = #rows, 1, -1 do
      if _match(rows[i], opts) then
        if #out >= limit then return false end
        out[#out + 1] = sb2_util.deepCopy(rows[i])
      end
    end
    return true
  end
  local room = take(ledger.open)
  local i = #ledger.sealed
  while room and i >= 1 do
    local meta = ledger.sealed[i]
    if opts.before == nil or meta.from_n < opts.before then
      local rows = sb2_company_ledger.readSegment(meta, load)
      if rows == nil then damaged[#damaged + 1] = meta.k else room = take(rows) end
    end
    i = i - 1
  end
  return { entries = out, more = not room, damaged = damaged }
end

-- Public API (stable)
-- Riadky s `ref` (detekcia duplikatu po orezani ringu operacii). `since` = ledger.next_n v case, ked operacia
-- vznikla (nil = neznamy): starsie riadky ju obsahovat nemozu. Vrati riadky, conclusive; conclusive = false,
-- ked cast relevantnych riadkov uz je zlozena do uzavierok alebo sa neda precitat (nepritomnost nic nedokazuje).
function sb2_company_ledger.findRef(ledger, load, ref, since)
  local out, conclusive = {}, true
  local function take(rows)
    for i = 1, #rows do
      if rows[i].ref == ref then out[#out + 1] = rows[i] end
    end
  end
  take(ledger.open)
  for i = 1, #ledger.sealed do
    local meta = ledger.sealed[i]
    if since == nil or meta.to_n >= since then
      local rows = load ~= nil and sb2_company_ledger.readSegment(meta, load) or nil
      if rows == nil then conclusive = false else take(rows) end
    end
  end
  for i = 1, #ledger.closings do
    if since == nil or ledger.closings[i].to_n >= since then conclusive = false end
  end
  return out, conclusive
end

_G["sb2_company_ledger"] = sb2_company_ledger
return sb2_company_ledger
