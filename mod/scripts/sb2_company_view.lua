-- mod/scripts/sb2_company_view.lua
-- Texty a obsah panelu Firma (docs/trading-company.md 11) z odpovede companyStatus / companyLedger a T = sb2_i18n.t.
-- Ciste funkcie, ziadne engine API.
-- Used by: sb2_company_pane, testy
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local sb2_company_view = {}

sb2_company_view.MAX_BUTTONS = 8

-- Public API (stable): 48210 -> "48 210"
function sb2_company_view.px(n)
  local s = string.format("%.0f", math.abs(n or 0))
  local out = s:reverse():gsub("(%d%d%d)", "%1 "):reverse():gsub("^ ", "")
  if (n or 0) < 0 then out = "-" .. out end
  return out
end
local px = sb2_company_view.px

local function _signed(n) return (n > 0 and "+" or "") .. px(n) end

-- Public API (stable): "5 000", "-200" -> cislo alebo nil (desatinne a text = nil)
function sb2_company_view.parseAmount(text)
  if type(text) ~= "string" then return nil end
  local s = text:gsub("%s", "")
  if not s:match("^%-?%d+$") or #s > 15 then return nil end
  return tonumber(s)
end

-- Internal: text kluca alebo nahrada, ked preklad neexistuje (nove typy riadkov z inych modulov)
local function _or(T, key, fallback)
  local text = T(key)
  if text == key then return fallback end
  return text
end

-- Public API (stable): jeden riadok knihy jednou vetou; names = { uuid = meno } pre podúcty
function sb2_company_view.ledgerLine(T, row, names)
  local account = row.acct == "pool" and T("company.account.pool")
    or T("company.account.sub", names[tostring(row.acct):sub(3)] or row.an or "?")
  local who = row.an == "system" and T("company.system") or row.an or "?"
  local text = T("company.ledger.line", row.d, who, _or(T, "ledger.type." .. row.t, row.t), _signed(row.px), account,
    px(row.bal))
  for _, flag in ipairs(row.f or {}) do text = text .. " [" .. _or(T, "ledger.flag." .. flag, flag) .. "]" end
  if row.why ~= nil then text = text .. " - " .. row.why end
  return text
end

local function _button(list, id, label) list[#list + 1] = { id = id, label = label } end

local function _names(company)
  local out = {}
  for _, m in ipairs(company and company.members or {}) do out[m.uuid] = m.name end
  return out
end

local function _header(T, c)
  return T("company.header", c.name, _or(T, "company.emblem." .. c.emblem, c.emblem),
    _or(T, "company.color." .. c.color, c.color))
end

local function _memberRow(T, m)
  local text = T("company.member.row", m.name, T("company.role." .. m.role))
  if m.sub ~= nil then text = text .. "  |  " .. T("company.member.sub", px(m.sub), m.last_seen_day or 0) end
  return { id = "member:" .. m.uuid, text = text }
end

local function _inviteRows(T, reply, rows)
  for _, inv in ipairs(reply.invites or {}) do
    rows[#rows + 1] = { id = "invite:" .. inv.id, text = T("company.invite.row", inv.by, inv.company) }
  end
end

local function _draftLine(T, ui)
  return T("company.draft", _or(T, "company.emblem." .. ui.emblem, ui.emblem),
    _or(T, "company.color." .. ui.color, ui.color))
end

-- Bez firmy / host / byvaly clen
local function _outside(T, reply, ui, out)
  local c = reply.company
  if c == nil then
    out.body = { T("company.none"), _draftLine(T, ui) }
    out.detail = T("company.none.hint")
    _button(out.buttons, "create", T("company.button.create"))
    _button(out.buttons, "emblem", T("company.button.emblem"))
    _button(out.buttons, "color", T("company.button.color"))
    return out
  end
  out.body = { _header(T, c), c.status == "dormant" and T("company.dormant") or T("company.guest") }
  if reply.me.role == "former" then
    out.body[#out.body + 1] = T("company.former", px(reply.me.sub), reply.me.hold_until_day or 0)
    if reply.me.sub > 0 then _button(out.buttons, "wd_mine", T("company.button.wdMine")) end
    if reply.me.can_wake then _button(out.buttons, "wake", T("company.button.wake")) end
  end
  _inviteRows(T, reply, out.rows)
  if #out.rows > 0 then
    _button(out.buttons, "join", T("company.button.join"))
    _button(out.buttons, "decline", T("company.button.decline"))
  end
  for _, m in ipairs(c.members) do out.rows[#out.rows + 1] = _memberRow(T, m) end
  return out
end

local function _money(T, reply, ui, out)
  local c, me = reply.company, reply.me
  out.body = { _header(T, c), T("company.pool", px(c.pool)), T("company.mine", px(me.sub)),
    T("company.rules", math.floor(c.tithe_pct * 100 + 0.5),
      c.pool_daily_limit > 0 and px(c.pool_daily_limit) or T("company.noLimit")) }
  if c.alert ~= nil and c.alert.seq > (ui.seen_alert or 0) then
    out.detail = T("company.alert.withdraw_large", c.alert.name, px(c.alert.px), c.alert.pct, c.alert.day)
  elseif (ui.pending or 0) > 0 then
    out.detail = T("company.pending", ui.pending)
  else
    out.detail = T("company.money.hint")
  end
  _button(out.buttons, "dep_pool", T("company.button.depPool"))
  _button(out.buttons, "dep_mine", T("company.button.depMine"))
  _button(out.buttons, "wd_pool", T("company.button.wdPool"))
  _button(out.buttons, "wd_mine", T("company.button.wdMine"))
  _button(out.buttons, "to_mine", T("company.button.toMine"))
  _button(out.buttons, "to_pool", T("company.button.toPool"))
  if ui.is_admin then _button(out.buttons, "admin_grant", T("company.button.adminGrant")) end
  return out
end

local function _members(T, reply, ui, out)
  local c, me = reply.company, reply.me
  out.body = { _header(T, c), T("company.members.count", #c.members) }
  out.detail = T("company.members.hint")
  for _, m in ipairs(c.members) do out.rows[#out.rows + 1] = _memberRow(T, m) end
  for _, p in ipairs(reply.players or {}) do
    out.rows[#out.rows + 1] = { id = "player:" .. p.uuid, text = T("company.player.row", p.name) }
  end
  _button(out.buttons, "invite", T("company.button.invite"))
  _button(out.buttons, "give", T("company.button.give"))
  if me.role == "founder" then _button(out.buttons, "kick", T("company.button.kick")) end
  if c.founder_absent and me.role ~= "founder" then _button(out.buttons, "claim", T("company.button.claim")) end
  _button(out.buttons, "leave", T("company.button.leave"))
  return out
end

local function _settings(T, reply, ui, out)
  local c = reply.company
  out.body = { _header(T, c), _draftLine(T, ui) }
  if reply.me.role ~= "founder" then
    out.detail = T("company.error.not_founder")
    return out
  end
  out.detail = T("company.settings.hint")
  out.rows[#out.rows + 1] = { id = "account:pool", text = T("company.account.row", T("company.account.pool"), px(c.pool)) }
  for _, m in ipairs(c.members) do
    out.rows[#out.rows + 1] = { id = "account:m:" .. m.uuid,
      text = T("company.account.row", T("company.account.sub", m.name), px(m.sub or 0)) }
  end
  _button(out.buttons, "tithe", T("company.button.tithe"))
  _button(out.buttons, "limit", T("company.button.limit"))
  _button(out.buttons, "rename", T("company.button.rename"))
  _button(out.buttons, "look", T("company.button.look"))
  _button(out.buttons, "emblem", T("company.button.emblem"))
  _button(out.buttons, "color", T("company.button.color"))
  _button(out.buttons, "adjust", T("company.button.adjust"))
  _button(out.buttons, "dissolve", T("company.button.dissolve"))
  return out
end

local function _ledger(T, reply, ui, out)
  local c = reply.company
  out.body = { _header(T, c), T("company.pool", px(c.pool)) }
  local names = _names(c)
  for _, row in ipairs(ui.ledger and ui.ledger.entries or {}) do
    out.rows[#out.rows + 1] = { id = "row:" .. row.n, text = sb2_company_view.ledgerLine(T, row, names) }
  end
  out.empty = ui.ledger and T("company.ledger.empty") or T("market.loading")
  if ui.ledger and ui.ledger.damaged and #ui.ledger.damaged > 0 then
    out.detail = T("company.ledger.damaged", table.concat(ui.ledger.damaged, ", "))
  end
  if ui.ledger and ui.ledger.more then _button(out.buttons, "older", T("company.button.older")) end
  if ui.ledger and ui.ledger.before then _button(out.buttons, "newest", T("company.button.newest")) end
  return out
end

-- Public API (stable)
-- reply = odpoved companyStatus; ui = { view = money|members|settings|ledger, emblem, color, is_admin, pending,
-- seen_alert, ledger = { entries, more, before, damaged } }.
-- Vrati { body = {riadky}, rows = {{id, text}}, empty = text, detail = text, buttons = {{id, label}}, tabs = bool }
function sb2_company_view.screen(T, reply, ui)
  local out = { body = {}, rows = {}, buttons = {}, detail = "", empty = "", tabs = false }
  local role = reply.me.role
  if reply.company == nil or (role ~= "founder" and role ~= "member") then return _outside(T, reply, ui, out) end
  out.tabs = true
  local fn = ({ members = _members, settings = _settings, ledger = _ledger })[ui.view] or _money
  fn(T, reply, ui, out)
  if reply.readonly then out.detail = T("company.error.readonly") end
  return out
end

_G["sb2_company_view"] = sb2_company_view
return sb2_company_view
