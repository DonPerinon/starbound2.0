-- mod/scripts/sb2_rep_view.lua
-- Riadky a detail sekcie REPUTACIA v zalozke Frakcie (docs/faction-reputation.md 7.1) z odpovede
-- sb2.universe.reputation (zaznamy `r/<uuid>`). Cisty modul, texty cez `translate`.
-- Used by: objects/sb2_market/sb2_market_pane.lua, testy, nahlad pane
-- Performance: cold path (otvorenie zalozky, klik)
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
local sb2_rep_config = sb2_load("sb2_rep_config")

local sb2_rep_view = {}

local OTHERS_MAX = 3
local HISTORY_LINES = 2

-- Internal
local function _neutral(cfg) return sb2_rep_config.tierFor(cfg, cfg.scale.start) end

-- Internal: hodnota a uroven zo zaznamu (frakcia bez zaznamu = start / neutral)
local function _standing(cfg, entry, faction)
  local v = entry and entry.v and entry.v[faction] or cfg.scale.start
  return v, entry and entry.t and entry.t[faction] or _neutral(cfg)
end

-- Internal: kratky suhrn efektov urovne alebo nil
local function _effects(cfg, tier, T)
  local e = sb2_rep_config.effects(cfg, tier)
  if e.refuse_all then return T("rep.panel.refuses_all") end
  local parts = {}
  if e.price ~= 0 then parts[#parts + 1] = T("rep.panel.prices", sb2_util.round(e.price * 100)) end
  if e.bonus > 0 then parts[#parts + 1] = T("rep.panel.bonus", sb2_util.round(e.bonus * 100)) end
  if e.refuse_strategic then parts[#parts + 1] = T("rep.panel.refuses_strategic") end
  if not e.can_claim then parts[#parts + 1] = T("rep.panel.no_contracts") end
  return #parts > 0 and table.concat(parts, "  ") or nil
end

local function _today(entry, faction, day)
  local sum = 0
  for _, h in ipairs(entry and entry.h or {}) do
    if h.f == faction and h.d == day then sum = sum + h.dv end
  end
  return sum
end

-- Internal: dalsia lepsia uroven (smerom hore) alebo nil
local function _next(cfg, tier)
  local i = sb2_rep_config.tierIndex(cfg, tier)
  return i and cfg.tiers[i + 1] or nil
end

local function _detail(ctx, faction, v, tier)
  local cfg, T, entry = ctx.cfg, ctx.translate, ctx.entry
  local lines = {}
  local head = T("rep.panel.head", ctx.faction_name(faction), T("rep.tier." .. tier), v)
  local nxt = _next(cfg, tier)
  if nxt ~= nil and nxt.min > v then
    head = head .. " " .. T("rep.panel.next", T("rep.tier." .. nxt.id), nxt.min, _effects(cfg, nxt.id, T) or "-")
  end
  lines[1] = head
  local notes = {}
  if v ~= 0 then
    local pct = v > 0 and cfg.decay.positive_pct or cfg.decay.negative_pct
    notes[#notes + 1] = T("rep.panel.decay", math.max(cfg.decay.min_step, math.ceil(math.abs(v) * pct - 1e-9)),
      cfg.decay.grace_days)
  end
  local mult = cfg.tier_gain_mult[tier]
  if mult ~= nil then notes[#notes + 1] = T("rep.panel.diminished", sb2_util.round(mult * 100)) end
  local ceiling = cfg.sources.trade.ceiling
  if v >= ceiling then notes[#notes + 1] = T("rep.panel.ceiling", ceiling) end
  if #notes > 0 then lines[#lines + 1] = table.concat(notes, " ") end
  local shown = 0
  local h = entry and entry.h or {}
  for i = #h, 1, -1 do
    local e = h[i]
    if e.f == faction and shown < HISTORY_LINES then
      shown = shown + 1
      local what = T("rep.src." .. e.src)
      if e.st ~= nil then what = what .. " " .. e.st end
      if e.by ~= nil then what = T("rep.panel.party", e.by, what) end
      local line = T("rep.panel.history", e.d, e.dv, what)
      if e.n ~= nil then line = line .. " " .. T("rep.panel.log", e.n) end
      lines[#lines + 1] = line
    end
  end
  local others = {}
  for _, key in ipairs(sb2_util.sortedKeys(ctx.entries)) do
    local o = ctx.entries[key]
    if key ~= ctx.own_key and #others < OTHERS_MAX and o.v and o.v[faction] then
      local ov, ot = _standing(cfg, o, faction)
      others[#others + 1] = T("rep.panel.other", o.n or "?", ov, T("rep.tier." .. ot))
    end
  end
  if #others > 0 then lines[#lines + 1] = T("rep.panel.others", table.concat(others, ", ")) end
  return lines
end

-- Public API (stable)
-- opts = { cfg = sb2_reputation config, translate = sb2_i18n.t, faction_name(id) -> string, factions = {id,...},
--   entries = { ["r/<uuid>"] = entry }, uuid = vlastne uuid, day }. Vrati riadky (najvyssia hodnota prva)
-- { kind = "row", section = "reputation", tag, faction, text, reason|nil, detail = text }.
function sb2_rep_view.rows(opts)
  sb2_util.require(type(opts) == "table" and type(opts.cfg) == "table" and type(opts.translate) == "function"
    and type(opts.factions) == "table" and type(opts.entries) == "table", "reputation view: incomplete options")
  local cfg, T = opts.cfg, opts.translate
  local own_key = "r/" .. tostring(opts.uuid)
  local entry = opts.entries[own_key]
  local ctx = { cfg = cfg, translate = T, faction_name = opts.faction_name, entries = opts.entries, entry = entry,
    own_key = own_key }
  local rows = {}
  for i = 1, #opts.factions do
    local f = opts.factions[i]
    local v, tier = _standing(cfg, entry, f)
    local text = T("rep.panel.row", opts.faction_name(f), T("rep.tier." .. tier), v)
    local today = _today(entry, f, opts.day)
    if today ~= 0 then text = text .. "  " .. T("rep.panel.today", today) end
    rows[#rows + 1] = { kind = "row", section = "reputation", tag = T("rep.panel.tag"), faction = f, value = v,
      text = text, reason = _effects(cfg, tier, T), detail = table.concat(_detail(ctx, f, v, tier), "\n") }
  end
  table.sort(rows, function(a, b)
    if a.value ~= b.value then return a.value > b.value end
    return a.faction < b.faction
  end)
  return rows
end

_G["sb2_rep_view"] = sb2_rep_view
return sb2_rep_view
