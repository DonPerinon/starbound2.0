-- interface/scripted/sb2_customs/sb2_customs.lua
-- Okno colnej kontroly (docs/smuggling.md 11.3): iba zobrazuje stav z player skriptu (sb2_customs_client)
-- a posiela volbu. Kazda otazka na stav je aj heartbeat: zatvorene okno bez rozhodnutia sa otvori znova.
-- Used by: sb2_customs_client (player.interact ScriptPane)
-- Performance: jedna lokalna sprava za update panelu
-- Lua 5.1 striktne.
local promise = nil
local BUTTONS = { pay = "payButton", bribe = "bribeButton", resist = "resistButton" }

local function _show(view)
  if view.closed then pane.dismiss(); return end
  widget.setText("bodyLabel", view.body or "")
  if type(pane.setTitle) == "function" then pane.setTitle(view.title or "", "") end
  for key, name in pairs(BUTTONS) do
    widget.setVisible(name, view[key] ~= nil)
    if view[key] ~= nil then widget.setText(name, view[key]) end
  end
end

function init() end

function update(dt)
  if promise ~= nil then
    if not promise:finished() then return end
    local p = promise
    promise = nil
    if p:succeeded() and type(p:result()) == "table" then _show(p:result()) end
    return
  end
  promise = world.sendEntityMessage(player.id(), "sb2.customs.state")
end

local function _choose(choice) world.sendEntityMessage(player.id(), "sb2.customs.choose", choice) end
function pay() _choose("pay") end
function bribe() _choose("bribe") end
function resist() _choose("resist") end
