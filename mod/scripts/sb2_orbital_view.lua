-- mod/scripts/sb2_orbital_view.lua
-- Text karty orbitalnej udalosti (docs/orbital-events.md 5.1) z dat sb2_orbital_rules.card. Cisty modul;
-- vsetky texty cez translate (sb2_i18n.t). O0 ich pouziva `/sb2 oe list`; terminal a nastenka neskor.
-- Used by: sb2_orbital_host, testy
-- Performance: cold path
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local sb2_orbital_view = {}

-- Public API (stable): "m:ss", od jedneho ekonomickeho dna "N d m:ss"
function sb2_orbital_view.time(seconds, day_seconds, T)
  seconds = math.max(0, math.floor(seconds))
  local days = math.floor(seconds / day_seconds)
  local rest = seconds - days * day_seconds
  local clock = string.format("%d:%02d", math.floor(rest / 60), rest % 60)
  if days > 0 then return T("oe.time.days", days, clock) end
  return clock
end

-- Public API (stable)
-- Riadky karty. names = { system = fn(key) -> string, faction = fn(id) -> string } (volitelne).
function sb2_orbital_view.cardLines(card, day_seconds, T, names)
  names = names or {}
  local system = names.system and names.system(card.system_key) or card.system_key
  local title = T("oe.kind." .. card.kind)
  if card.subtype ~= nil then title = title .. " (" .. T("oe.sub." .. card.subtype) .. ")" end
  if card.owner ~= nil then title = title .. " - " .. (names.faction and names.faction(card.owner) or card.owner) end
  local lines = { T("oe.card.head", card.id, title, system, sb2_orbital_view.time(card.due_in, day_seconds, T)),
    "  " .. T("oe.card.cause", T("oe.cause." .. card.cause)) }
  if card.survivors ~= nil then
    lines[#lines + 1] = "  " .. T("oe.card.survivors", card.survivors, card.survivors_total, card.injured, card.survivors_later)
  end
  if card.nodes_total ~= nil then
    local box = card.blackbox and T("oe.card.blackbox") or ""
    lines[#lines + 1] = "  " .. T("oe.card.nodes", card.nodes_left, card.nodes_total, card.nodes_next) .. box
  end
  lines[#lines + 1] = "  " .. T("oe.card.noScene")
  return lines
end

_G["sb2_orbital_view"] = sb2_orbital_view
return sb2_orbital_view
