-- mod/quests/sb2/sb2_job_track.lua
-- Sledovaci quest zakazky (docs/quests-bosses-arenas.md 3.5): titul, text a ciel pridu z nastenky v jazyku hraca
-- (parameter `sb2`), navigacia ukaze system. Ziadna odmena ani pokuta; quest sa da zrusit. Skonci, ked nastenka
-- zapise zakazku do `sb2_job_player.done`.
-- Used by: sb2_job_panel (player.startQuest)
-- Performance: update raz za sekundu, jedno citanie player property
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local params = nil

function init()
  params = quest.parameters().sb2
  if type(params) ~= "table" or type(params.job_id) ~= "string" then
    sb.logError((("[SB2_JOBS] tracking quest without parameter 'sb2'"):gsub("%%", "%%%%")))
    params = nil
    return
  end
  quest.setTitle(params.title or params.job_id)
  quest.setText(params.text or "")
  quest.setObjectiveList({ { params.objective or "", false } })
  local s = params.system
  if type(s) == "table" and type(s[1]) == "number" and type(s[2]) == "number" then
    local ok, err = pcall(quest.setLocation, { system = { s[1], s[2], s[3] or 0 } })
    if not ok then sb.logWarn((("[SB2_JOBS] quest.setLocation failed: " .. tostring(err)):gsub("%%", "%%%%"))) end
  end
end

function update(dt)
  if params == nil then return quest.complete() end
  local state = player.getProperty("sb2_job_player")
  if type(state) == "table" and type(state.done) == "table" and state.done[params.job_id] then quest.complete() end
end
