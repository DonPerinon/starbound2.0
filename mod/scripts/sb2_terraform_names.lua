-- mod/scripts/sb2_terraform_names.lua
-- Display names for terraforming: FU's own status effect labels and item short descriptions, cached.
-- Used by: sb2_terraform_core.lua (journal parameters), sb2_terraform_core_pane.lua
-- Performance: cold path, one asset read per name
-- Lua 5.1 only.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local sb2_terraform_names = {}

local function plain(text) return (tostring(text):gsub("%^[^;^]*;", "")) end

-- Public API (stable)
-- effects = sb2_terraform_effects config, fallback = fn(name) for effects without a label
function sb2_terraform_names.new(effects, fallback)
  local cache = { effect = {}, item = {} }
  return {
    effect = function(name)
      if cache.effect[name] == nil then
        local rule, label = effects.effects[name], nil
        if rule and rule.path then
          local ok, data = pcall(root.assetJson, rule.path)
          if ok and type(data) == "table" and data.label then label = plain(data.label) end
        end
        cache.effect[name] = label or (fallback and fallback(name)) or name
      end
      return cache.effect[name]
    end,
    item = function(name)
      if cache.item[name] == nil then
        local ok, item = pcall(root.itemConfig, name)
        local config = ok and item and item.config or {}
        cache.item[name] = plain(config.shortdescription or name)
      end
      return cache.item[name]
    end
  }
end

_G["sb2_terraform_names"] = sb2_terraform_names
return sb2_terraform_names
