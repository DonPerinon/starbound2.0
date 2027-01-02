-- mod/scripts/sb2_job_envelope.lua
-- Nastenka zakaziek: adaptery zdrojov do spolocnej obalky karty (docs/quests-bosses-arenas.md 3.1). Obalka je
-- view model, neuklada sa; zdroje si nechavaju vlastny stav a protokol. Riadky Prec / Po splneni / Bez zasahu su
-- { key = i18n kluc, args = { cislo | text | { t = faction|category|item|station, v = id } } }, sklada ich
-- klient (sb2_job_panel.line) v jazyku hraca. Cisty modul.
-- Novy zdroj (eskorta, arena): host dostane objekt s metodou `jobCards(universe, day)`,
-- ktora vrati hotove obalky (overi ich `sb2_job_envelope.check`).
-- Used by: sb2_job_host, testy
-- Performance: cold path (otvorenie nastenky), O(karty + stanice)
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
local sb2_job_state = sb2_load("sb2_job_state")

local sb2_job_envelope = {}

sb2_job_envelope.VERSION = 1
sb2_job_envelope.SOURCES = { "contract", "bounty", "escort", "orbital", "job", "arena" }

local function _line(key, ...) return { key = key, args = { ... } } end
local function _f(id) return { t = "faction", v = id } end
local function _s(name) return { t = "station", v = name } end

-- Internal: odkaz do dennika { {log_uid, n} }
local function _chain(log_uid, n)
  if log_uid == nil or n == nil then return nil end
  return { { log_uid = log_uid, n = n } }
end

-- Public API (stable): overi tvar obalky cudzieho zdroja; chyba = error s nazvom pola
function sb2_job_envelope.check(card)
  local R = sb2_util.require
  R(type(card) == "table" and card.v == sb2_job_envelope.VERSION, "job card: v must be " .. sb2_job_envelope.VERSION)
  for _, f in ipairs({ "id", "src", "kind", "station_id", "status" }) do
    R(type(card[f]) == "string" and card[f] ~= "", "job card: '" .. f .. "' must be a string")
  end
  R(type(card.why) == "table" and type(card.why.key) == "string", "job card: 'why.key' required")
  for _, f in ipairs({ "tags", "effects", "unattended", "competition" }) do
    R(type(card[f]) == "table", "job card: '" .. f .. "' must be a list")
  end
  return true
end

-- Internal: spolocna kostra karty
local function _card(src, sid, t)
  t.v, t.src = sb2_job_envelope.VERSION, src
  t.id = src .. ":" .. sid
  t.ref = sid
  t.effects, t.unattended, t.competition = t.effects or {}, t.unattended or {}, t.competition or {}
  return t
end

-- Public API (stable): e = polozka sb2_contract_view.list (iba otvorene)
function sb2_job_envelope.fromContract(e)
  local war = e.template == "war_supply"
  local p = e.why and e.why.params or {}
  local why
  local category = p.category and { t = "category", v = p.category } or nil
  local wkey = e.why and e.why.key or "contract.why.test"
  if wkey == "contract.why.shortage" then why = _line("job.why.shortage", category, p.pct or 0, e.posted_day)
  elseif wkey == "contract.why.shortage_blockade" then why = _line("job.why.shortage_blockade", _f(p.faction), category, p.pct or 0)
  elseif wkey == "contract.why.blockade" then why = _line("job.why.blockade", _f(p.faction), p.since or 0)
  elseif wkey == "contract.why.war_supply" then
    why = _line("job.why.war_supply", _f(p.owner), _f(p.faction), p.since or 0, category, p.pct or 0)
  else why = _line("job.why.test") end
  if e.why and e.why.cause then why.chain = _chain(e.why.cause.log_uid, e.why.cause.n) end

  local eff = e.effects or {}
  local effects = { _line("job.fx.price", { t = "item", v = e.item },
    sb2_util.round(100 * (eff.price_max or 0)), eff.price_days or 0) }
  if e.issuer and (eff.influence_issuer or 0) > 0 then
    effects[#effects + 1] = _line("job.fx.influence", _f(e.issuer), tostring(sb2_util.round(1000 * eff.influence_issuer) / 10))
  end
  if e.rep_points then
    if e.issuer and e.rep_points.issuer then effects[#effects + 1] = _line("job.fx.rep", _f(e.issuer), e.rep_points.issuer) end
    if e.rep_points.faction and e.rep_points.blockader then
      effects[#effects + 1] = _line("job.fx.rep", _f(e.rep_points.faction), e.rep_points.blockader)
    end
  end

  local unattended
  if war then unattended = { _line("job.na.war", _f(p.owner)) }
  elseif wkey == "contract.why.blockade" or wkey == "contract.why.shortage_blockade" then
    unattended = { _line("job.na.blockade", e.expires_day) }
  else unattended = { _line("job.na.shortage", e.expires_day) } end

  local competition = {}
  if e.convoys and e.convoys[1] then
    local c = e.convoys[1]
    competition[#competition + 1] = _line("job.comp.convoy", c.day, c.count)
  end
  if e.lost_convoy then competition[#competition + 1] = _line("job.comp.convoy_lost", e.lost_convoy.from, e.lost_convoy.count) end
  local names = sb2_util.sortedKeys(e.contributions or {})
  if #names > 0 then
    for i = 1, #names do names[i] = names[i] .. " " .. e.contributions[names[i]] end
    competition[#competition + 1] = _line("job.comp.delivered", table.concat(names, ", "))
  end

  return _card("contract", e.id, { kind = war and "war_supply" or "relief_delivery", station_id = e.station_id,
    station_name = e.station_name, issuer = e.issuer, tags = { "trade" }, accept = "open", why = why,
    effects = effects, unattended = unattended, competition = competition,
    reward = { px = e.unit_reward, unit = true, paid_by = e.issuer and "issuer" or "neutral" },
    item = e.item, quantity = e.quantity, remaining = e.remaining, expires_day = e.expires_day,
    seconds_left = e.seconds_left, status = "open",
    progress = { done = e.quantity - e.remaining, total = e.quantity }, contract = e })
end

-- Public API (stable): o = otvorena ponuka sb2_bounty_contracts.openOffers
-- env = { cfg = sb2_bounty_config, rep = sources.bounty_contract | nil, cause = fn(key) -> n, log_uid | nil }
function sb2_job_envelope.fromBounty(o, env)
  local kcfg = env.cfg.contracts.kinds[o.kind]
  local station = o.station_name or o.target_station
  local why, effects, unattended
  if o.kind == "war_raider" then
    why = _line("job.why.war_raider", _f(o.faction), _f(o.victim), _s(station))
    effects = { _line("job.fx.war_raider", kcfg and kcfg.effects.war_days or 0) }
    unattended = { _line("job.na.war_raider", _f(o.faction), o.expires_day) }
  else
    why = _line("job.why." .. o.kind, _f(o.faction), _s(station), o.created_day)
    effects = { _line("job.fx." .. o.kind) }
    unattended = { _line("job.na.blockade_captain", o.expires_day) }
  end
  local n, log_uid
  if env.cause ~= nil and o.event_id ~= nil then n, log_uid = env.cause("fev:" .. tostring(o.event_id)) end
  why.chain = _chain(log_uid, n)
  local victim = o.victim ~= nil and o.victim ~= "" and o.victim or nil
  if env.rep ~= nil then
    if victim then effects[#effects + 1] = _line("job.fx.rep", _f(victim), env.rep.beneficiary) end
    effects[#effects + 1] = _line("job.fx.rep", _f(o.faction), env.rep.target_faction)
  end
  return _card("bounty", o.id, { kind = o.kind, station_id = o.target_station, station_name = o.station_name,
    issuer = victim, against = o.faction, tags = { "combat" }, accept = "commit", why = why, effects = effects,
    unattended = unattended, reward = { preview = "bounty", paid_by = "bounty" }, expires_day = o.expires_day,
    status = "open", offer = o })
end

-- Public API (stable): j = zaznam sb2_job_state, kind = config druhu
function sb2_job_envelope.fromJob(j, kind, day, log_uid)
  local why = sb2_util.deepCopy(j.why)
  why.chain = _chain(log_uid, j.log_n)
  local effects = { _line("job.fx." .. j.kind) }
  if j.issuer and kind.rep.issuer then effects[#effects + 1] = _line("job.fx.rep", _f(j.issuer), kind.rep.issuer) end
  local competition = {}
  if j.accepted_by then
    local names = {}
    for _, name in pairs(j.accepted_by) do names[#names + 1] = name end
    table.sort(names)
    competition[1] = _line("job.comp.accepted", table.concat(names, ", "))
  end
  return _card("job", j.id, { kind = j.kind, station_id = j.station_id, station_name = j.station_name,
    system_key = j.system_key, coords = j.coords, issuer = j.issuer, tags = kind.tags, accept = kind.accept,
    exec = kind.exec, why = why, effects = effects, unattended = { _line("job.na." .. j.kind) },
    competition = competition, reward = { px = j.reward_px, paid_by = j.issuer and "issuer" or "neutral" },
    expires_day = j.expires_day, status = sb2_job_state.isLive(j) and j.status or "closed" })
end

-- Public API (stable): c = karta sb2_orbital_host:cards(clock) (docs/orbital-events.md, Status). Iba na citanie:
-- sceny este nie su, takze karta nema akciu ani odmenu. station_name = meno znamej stanice | nil,
-- system_name = meno systemu (stanica v nom) | nil; surovy system_key iba ked nic z toho nie je.
function sb2_job_envelope.fromOrbital(c, station_name, system_name)
  local left = c.survivors ~= nil and "rescue" or (c.nodes_left ~= nil and "wreck" or "anomaly")
  local unattended
  if left == "rescue" then unattended = _line("job.na.oe_rescue", c.survivors, c.survivors_later)
  elseif left == "wreck" then unattended = _line("job.na.oe_wreck", c.nodes_left, c.nodes_total)
  else unattended = _line("job.na.oe_anomaly") end
  return _card("orbital", c.id, { kind = c.kind, station_id = c.station_id or ("system:" .. tostring(c.system_key)),
    station_name = station_name or system_name or c.system_key, system_key = c.system_key, issuer = c.owner,
    tags = { "other" }, accept = "open",
    why = _line("job.why.orbital", { t = "cause", v = c.cause }, system_name or station_name or c.system_key),
    effects = { _line("job.fx.oe_no_scene") }, unattended = { unattended }, reward = { preview = "none" },
    seconds_left = c.due_in, status = "open" })
end

-- Internal: patri karta k davatelovi?
local function _visible(card, giver, station_id, faction)
  if giver == "merchant" then return card.station_id == station_id end
  if giver == "official" then return card.station_id == station_id or (faction ~= nil and card.issuer == faction) end
  return true -- terminal: cela galaxia
end

-- Public API (stable)
-- Vyber a poradie: filter davatela, potom tato stanica, vzdialenost, termin, id; najviac max_cards.
-- ctx = { giver, station_id?, faction?, distance = fn(station_id) -> number|nil, max_cards }
function sb2_job_envelope.select(cards, ctx)
  local out = {}
  for i = 1, #cards do
    local c = cards[i]
    if _visible(c, ctx.giver, ctx.station_id, ctx.faction) then
      if c.station_id == ctx.station_id then c.dist = 0
      else c.dist = ctx.distance and ctx.distance(c.station_id) or nil end
      c.here = c.station_id == ctx.station_id
      out[#out + 1] = c
    end
  end
  table.sort(out, function(a, b)
    if a.here ~= b.here then return a.here end
    local ad, bd = a.dist or 1e9, b.dist or 1e9
    if ad ~= bd then return ad < bd end
    local ae, be = a.expires_day or 1e9, b.expires_day or 1e9
    if ae ~= be then return ae < be end
    return a.id < b.id
  end)
  while #out > ctx.max_cards do table.remove(out) end
  return out
end

_G["sb2_job_envelope"] = sb2_job_envelope
return sb2_job_envelope
