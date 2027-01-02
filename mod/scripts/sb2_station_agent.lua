-- mod/scripts/sb2_station_agent.lua
-- Svetova strana S-B (m4 doc 2.2): agent stanice. Bezi v objekte sb2_market na svete
-- stanice, spracuje hello / deliver od hosta (hrac), nad market stavom vo world property
-- spusti sb2_economy_day.stationStepWorld a odpovie vysledkom. Cisty modul: engine veci
-- (backend, base_price, log) dostane cez `env`.
-- env = { station_id, backend (world property), ctx (sb2_economy_day ctx), hcfg (host config),
--         base_price = fn(item_name) -> number|nil, log = fn(msg, level) }
-- Fail-closed: poskodeny / nevalidny market stav sa NIKDY neprepise (reason "invalid_state").
-- Used by: objects/sb2_market/sb2_market.lua
-- Performance: cold path (raz za herny den a stanicu)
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
local sb2_economy_tags = sb2_load("sb2_economy_tags")
local sb2_market_state = sb2_load("sb2_market_state")
local sb2_economy_day = sb2_load("sb2_economy_day")
local sb2_host_protocol = sb2_load("sb2_host_protocol")
local sb2_trade_report = sb2_load("sb2_trade_report")
local sb2_commodity_groups = sb2_load("sb2_commodity_groups")

local sb2_station_agent = {}

-- Internal
local function _log(env, msg, level)
  if env.log then env.log("[SB2] agent " .. tostring(env.station_id) .. ": " .. msg, level) end
end

-- Internal: nacita stav pod kluc s uid. Vrati state|nil, err (err = text pri poskodeni).
local function _load(env, uid)
  local key = sb2_storage.marketKey(env.station_id, uid)
  local ok, state = pcall(sb2_storage.loadState, env.backend, key, sb2_market_state.STATE_TYPE,
    sb2_market_state.SCHEMA_VERSION, { log = function(m) _log(env, m) end })
  if not ok then return nil, tostring(state) end
  if state ~= nil then
    local vok, verr = pcall(sb2_market_state.validate, state)
    if not vok then return nil, tostring(verr) end
    if state.station_id ~= env.station_id then
      return nil, "stored state belongs to station " .. tostring(state.station_id)
    end
  end
  return state, nil
end

-- Public API (stable)
-- Novy market stav stanice pre prvu dodavku: polozky z item_overrides tags configu,
-- zakladna cena z env.base_price (hra) alebo hcfg.agent_default_base_price.
function sb2_station_agent.newStationState(env, day)
  local ctx = env.ctx
  local state = sb2_market_state.new(env.station_id, {}, day)
  local names = sb2_util.sortedKeys(ctx.tags.item_overrides)
  for i = 1, #names do
    local name = names[i]
    local params = sb2_economy_tags.getItemParams(name, ctx.tags.item_overrides[name].category, ctx.tags, ctx.ecfg)
    local base = env.base_price and env.base_price(name) or nil
    if type(base) ~= "number" or base <= 0 then base = env.hcfg.agent_default_base_price end
    sb2_market_state.ensureItem(state, name, base, params)
  end
  sb2_commodity_groups.ensureEntries(sb2_commodity_groups.data(), state, ctx.tags, ctx.ecfg)
  sb2_market_state.recomputeAll(state, ctx.ecfg)
  sb2_market_state.recordHistory(state)
  return state
end

-- Public API (stable): items tracked since the state was created (new commodities) are added with their
-- defaults; nothing existing is touched. Returns the number of added items.
function sb2_station_agent.ensureTracked(env, state)
  local ctx, added = env.ctx, 0
  local names = sb2_util.sortedKeys(ctx.tags.item_overrides)
  for i = 1, #names do
    local name = names[i]
    if state.items[name] == nil then
      local params = sb2_economy_tags.getItemParams(name, ctx.tags.item_overrides[name].category, ctx.tags, ctx.ecfg)
      local base = env.base_price and env.base_price(name) or nil
      if type(base) ~= "number" or base <= 0 then base = env.hcfg.agent_default_base_price end
      sb2_market_state.ensureItem(state, name, base, params)
      added = added + 1
    end
  end
  return added + sb2_commodity_groups.ensureEntries(sb2_commodity_groups.data(), state, ctx.tags, ctx.ecfg)
end

-- Public API (stable)
-- Sprava sb2.agent.hello. Odpoved { ok, protocol, station_id, uid, has_state, state_ok, market_day, detail }.
function sb2_station_agent.handleHello(env, args)
  local pv = env.hcfg.protocol_version
  local ok, err = pcall(sb2_host_protocol.validateHelloArgs, args, pv)
  if not ok then return { ok = false, reason = "bad_request", detail = tostring(err) } end
  local state, lerr = _load(env, args.uid)
  local reply = { ok = true, protocol = pv, station_id = env.station_id, uid = args.uid,
    has_state = state ~= nil or lerr ~= nil, state_ok = lerr == nil }
  if state ~= nil then reply.market_day = state.day_index end
  if lerr ~= nil then reply.detail = lerr end
  return reply
end

-- Public API (stable)
-- Sprava sb2.agent.deliver. Odpoved { ok = true, result, bootstrapped } alebo
-- { ok = false, reason = bad_request|wrong_station|invalid_state|step_failed|save_failed, detail }.
-- Market stav sa uklada az po uspesnom kroku; chyba nikdy nepusti polovicny zapis.
function sb2_station_agent.handleDeliver(env, args)
  local pv = env.hcfg.protocol_version
  local ok, err = pcall(sb2_host_protocol.validateDeliverArgs, args, pv)
  if not ok then return { ok = false, reason = "bad_request", detail = tostring(err) } end
  if args.delivery.station_id ~= env.station_id then
    return { ok = false, reason = "wrong_station",
      detail = "delivery for " .. tostring(args.delivery.station_id) .. ", this is " .. tostring(env.station_id) }
  end
  local state, lerr = _load(env, args.uid)
  if lerr ~= nil then
    _log(env, "P0 market state cannot be loaded, NOT overwriting it: " .. lerr, "error")
    return { ok = false, reason = "invalid_state", detail = lerr }
  end
  local bootstrapped = false
  if state == nil then
    local bok, built = pcall(sb2_station_agent.newStationState, env, args.day)
    if not bok then return { ok = false, reason = "step_failed", detail = "bootstrap: " .. tostring(built) } end
    state, bootstrapped = built, true
    _log(env, "market state created at day " .. args.day .. " (" .. sb2_util.count(state.items) .. " items)")
  else
    local aok, added = pcall(sb2_station_agent.ensureTracked, env, state)
    if not aok then return { ok = false, reason = "step_failed", detail = "new items: " .. tostring(added) } end
    if added > 0 then _log(env, added .. " newly tracked items added to the market") end
  end
  local sok, result = pcall(sb2_economy_day.stationStepWorld, state, args.delivery, args.day, env.ctx)
  if not sok then
    _log(env, "delivery " .. tostring(args.delivery.delivery_id) .. " failed: " .. tostring(result), "error")
    return { ok = false, reason = "step_failed", detail = tostring(result) }
  end
  local wok, werr = pcall(sb2_storage.saveState, env.backend, sb2_storage.marketKey(env.station_id, args.uid), state)
  if not wok then
    _log(env, "P0 save failed: " .. tostring(werr), "error")
    return { ok = false, reason = "save_failed", detail = tostring(werr) }
  end
  if result.watch_changed and type(env.bump_rev) == "function" then
    local bok, berr = pcall(env.bump_rev)  -- obchodnici: zoznam skrytych itemov sa zmenil
    if not bok then _log(env, "warning: merchant cache revision not bumped: " .. tostring(berr), "warn") end
  end
  return { ok = true, result = result, bootstrapped = bootstrapped }
end

-- Internal: obchod hraca pre reputaciu (docs/faction-reputation.md 4): iba s uuid, so skutocne zapocitanymi
-- kusmi (strop plati aj tu) plus nesledovane strategicke riadky. Chyba nikdy nezhodi obchod.
local function _reportRep(env, report, res)
  local p = report.player
  if type(env.send_rep) ~= "function" or p == nil or p.uuid == nil then return end
  local lines = {}
  for i = 1, #res.lines do
    local l, src = res.lines[i], report.lines[i]
    if l.applied > 0 and sb2_commodity_groups.groupOfEntry(l.item) == nil then
      lines[#lines + 1] = { item = l.item, total = math.floor(src.total * l.applied / src.count) }
    end
  end
  local rep_lines = report.rep_lines or {}
  if #lines == 0 and #rep_lines == 0 then return end
  local ok, err = pcall(env.send_rep, { v = 1, report_id = report.report_id, station_id = report.station_id,
    kind = report.kind, player = { uuid = p.uuid, name = p.name }, lines = lines, rep_lines = rep_lines })
  if not ok then _log(env, "warning: reputation report not sent: " .. tostring(err), "warn") end
end

-- Public API (stable)
-- Sprava sb2.agent.trade od obchodnika na tomto svete (docs/player-trade-loop.md 4): hracov nakup/predaj
-- -> hracsky tlak v market stave (dedupe podla report_id, denny strop na hraca a polozku), cena dotknutych
-- poloziek sa prepocita hned a stav sa ulozi; env.bump_rev() (volitelne) zneplatni cache snapshotu obchodnikov.
-- env navyse: trade_cfg (sb2_trade_report config), send_rep(msg) (volitelne: zaradi
-- sb2.universe.repTrade do sb2_rep_outbox, ktory ho dorucuje s retry).
-- args = { protocol, uid, report }.
-- Odpoved { ok = true, result = applied|duplicate|ignored, lines } alebo
-- { ok = false, reason = bad_request|disabled|wrong_station|no_state|invalid_state|apply_failed|save_failed, detail }.
-- Bez market stavu sa nic nezaklada (stav vznikne az pri doruceni od hosta, obchod sa nezapocita).
function sb2_station_agent.handleTrade(env, args)
  local pv = env.hcfg.protocol_version
  if type(args) ~= "table" or args.protocol ~= pv then
    return { ok = false, reason = "bad_request", detail = "protocol " .. tostring(type(args) == "table" and args.protocol) .. " != " .. tostring(pv) }
  end
  local uok, uerr = pcall(sb2_host_protocol.validateUid, args.uid)
  if not uok then return { ok = false, reason = "bad_request", detail = tostring(uerr) } end
  local cfg = env.trade_cfg
  if type(cfg) ~= "table" or cfg.enabled ~= true then return { ok = false, reason = "disabled" } end
  local valid, why = sb2_trade_report.check(args.report)
  if not valid then
    _log(env, "trade report refused: " .. tostring(why), "error")
    return { ok = false, reason = "bad_request", detail = why }
  end
  local report = args.report
  if report.station_id ~= env.station_id then
    return { ok = false, reason = "wrong_station", detail = "report for " .. report.station_id .. ", this is " .. tostring(env.station_id) }
  end
  local state, lerr = _load(env, args.uid)
  if lerr ~= nil then
    _log(env, "P0 market state cannot be loaded, trade " .. report.report_id .. " NOT applied: " .. lerr, "error")
    return { ok = false, reason = "invalid_state", detail = lerr }
  end
  if state == nil then return { ok = false, reason = "no_state" } end
  local aok, res = pcall(sb2_trade_report.apply, state, report, cfg, env.ctx.ecfg)
  if not aok then
    _log(env, "trade " .. report.report_id .. " failed, market state not saved: " .. tostring(res), "error")
    return { ok = false, reason = "apply_failed", detail = tostring(res) }
  end
  for i = 1, #res.warnings do
    if env.log then env.log("[SB2_TRADE] warning: trade " .. report.report_id .. ": " .. res.warnings[i], "warn") end
  end
  if res.result ~= "duplicate" then
    local wok, werr = pcall(sb2_storage.saveState, env.backend, sb2_storage.marketKey(env.station_id, args.uid), state)
    if not wok then
      _log(env, "P0 save failed after trade " .. report.report_id .. ": " .. tostring(werr), "error")
      return { ok = false, reason = "save_failed", detail = tostring(werr) }
    end
    if res.result == "applied" and type(env.bump_rev) == "function" then
      local bok, berr = pcall(env.bump_rev)
      if not bok then _log(env, "warning: merchant cache revision not bumped: " .. tostring(berr), "warn") end
    end
    _reportRep(env, report, res)
  end
  local lines = sb2_trade_report.applyLog(report, res)
  for i = 1, #lines do
    if env.log then env.log(lines[i], "info") end
  end
  return { ok = true, result = res.result, lines = res.lines }
end

_G["sb2_station_agent"] = sb2_station_agent
return sb2_station_agent
