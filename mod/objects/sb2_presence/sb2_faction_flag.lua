-- mod/objects/sb2_presence/sb2_faction_flag.lua
-- Vlajka vlastnika stanice (docs/content-v05.md 5.3). Vlastnika cita z market state tohto sveta; bez
-- vlastnika (svet hraca) hrac frakciu vyberie interakciou. Bez update: stav pri init a na spravu.
-- Performance: init + sprava pri otvoreni obchodnika
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

require("/scripts/sb2_presence.lua")
local sb2_presence = _G.sb2_presence

local cfg, order, owner, company = nil, {}, nil, nil

local function apply()
  local info = sb2_presence.engineStation(true)  -- iba init a sprava: vzdy cerstvy vlastnik
  owner = info and info.owner or nil
  company = info and info.company and info.company.name or nil
  local shown = owner or storage.sb2_flag_faction
  local f = shown and cfg.factions[shown] or nil
  animator.setGlobalTag("sb2_flag_image", f and f.flag or cfg.neutral_flag.image)
  animator.setGlobalTag("sb2_flag_directives", f and "" or cfg.neutral_flag.directives or "")
end

function init()
  local ok, err = pcall(function()
    cfg = sb2_presence.loadConfig()
    if cfg == nil then return end
    for id in pairs(cfg.factions) do order[#order + 1] = id end
    table.sort(order)
    message.setHandler("sb2.flag.refresh", function() apply() end)
    apply()
  end)
  if not ok then
    cfg = nil
    sb.logError((("[SB2_PRESENCE] flag failed: " .. tostring(err)):gsub("%%", "%%%%")))
  end
end

-- s vlastnikom: hracovi sa povie, kto stanicu drzi (v jeho jazyku); bez neho sa vybera frakcia
function onInteraction(args)
  if cfg == nil then return nil end
  if owner ~= nil then
    world.sendEntityMessage(args.sourceId, "sb2.presence.flag", { faction = owner, company = company })
    return nil
  end
  local at = 0
  for i = 1, #order do
    if order[i] == storage.sb2_flag_faction then at = i end
  end
  storage.sb2_flag_faction = order[at + 1] -- po poslednej frakcii neutralna
  apply()
  return nil
end
