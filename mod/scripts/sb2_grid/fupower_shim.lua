-- sb2: F17 shim for Frackin' Universe /scripts/fupower.lua
--
-- Lives in the sb2 mod as /scripts/sb2_grid/fupower_shim.lua.  It is NOT a
-- replacement of the FU file: the postLoad script sb2_grid_postload.lua
-- appends it to the end of the original FU fupower.lua, and only when the
-- FU file has the known hash.  The original FU functions stay defined above
-- this code and are used unchanged whenever the engine grid is not
-- available (vanilla OpenStarbound, `enabled: false`, client side).
--
-- Lua 5.1, no globals besides the ones FU already defines plus
-- sb2_powerGridSync (engine -> battery storage write back).

do
  local fu = {}
  for k, v in pairs(power) do
    fu[k] = v
  end
  power.sb2_fu = fu

  -- "engine" or "fu", decided once per object at power.init()
  local function engineMode()
    if power.sb2_mode == nil then
      local ok, available = false, false
      if type(powerGrid) == "table" and type(powerGrid.available) == "function" then
        ok, available = pcall(powerGrid.available)
      end
      power.sb2_mode = (ok and available) and "engine" or "fu"
    end
    return power.sb2_mode == "engine"
  end

  -- FU isPower() truthiness: a switched-off conduit returns false, objects
  -- may override isPower; errors count as conductive (FU would traverse).
  local function conductive()
    if type(isPower) ~= "function" then
      return true
    end
    local ok, result = pcall(isPower, 0)
    if not ok then
      return true
    end
    return result and true or false
  end

  local function register()
    local stored = (storage.storedenergy or 0) + (storage.energy or 0)
    storage.storedenergy = stored
    storage.energy = 0
    powerGrid.register({
      type = power.objectPowerType,
      capacity = storage.maxenergy or config.getParameter("isn_batteryCapacity") or 0,
      stored = stored,
      conductive = conductive()
    })
    if storage.power and power.objectPowerType ~= "battery" then
      powerGrid.setSupply(storage.power)
    end
  end

  function power.init()
    power.objectPowerType = config.getParameter("powertype")
    if not engineMode() then
      return fu.init()
    end
    if power.objectPowerType then
      register()
    end
    power.pulseCounter = 0
    power.didInit = true
    power.warmedUp = true
  end

  function power.update(dt)
    if not engineMode() then
      return fu.update(dt)
    end
    if not power.didInit then
      power.init()
    end
    if power.objectPowerType == "battery" then
      -- working copy -> FU storage, local and O(1)
      storage.storedenergy = powerGrid.batteryStored() or storage.storedenergy or 0
      storage.energy = 0
    end
  end

  function power.consume(amount)
    if not engineMode() then
      return fu.consume(amount)
    end
    if type(amount) == "number" then
      if amount > 0 then
        return powerGrid.request(amount)
      end
      return true
    end
  end

  function power.sendPowerToBatteries()
    if not engineMode() then
      return fu.sendPowerToBatteries()
    end
  end

  function power.onNodeConnectionChange(arg, iterations)
    if not engineMode() then
      return fu.onNodeConnectionChange(arg, iterations)
    end
    if arg then
      return arg
    end
    if power.objectPowerType then
      powerGrid.setConductive(conductive())
    end
  end

  function power.getTotalEnergy(excludeBatteries)
    if not engineMode() then
      return fu.getTotalEnergy(excludeBatteries)
    end
    return powerGrid.energy(excludeBatteries and true or false)
  end

  function power.getEnergy(id)
    if not engineMode() then
      return fu.getEnergy(id)
    end
    if id and id ~= entity.id() then
      return callEntity(id, "power.getEnergy") or 0
    end
    return powerGrid.nodeEnergy()
  end

  function power.receivePower(amount)
    if not engineMode() then
      return fu.receivePower(amount)
    end
    powerGrid.addBatteryEnergy(amount or 0)
    storage.storedenergy = powerGrid.batteryStored() or storage.storedenergy
  end

  function power.setStoredEnergy(energy)
    if not engineMode() then
      return fu.setStoredEnergy(energy)
    end
    storage.storedenergy = energy or 0
    powerGrid.setBatteryStored(storage.storedenergy)
  end

  function power.setMaxEnergy(energy)
    if not engineMode() then
      return fu.setMaxEnergy(energy)
    end
    storage.maxenergy = energy or 0
    powerGrid.setBatteryCapacity(storage.maxenergy)
  end

  function power.setPower(watts)
    if not engineMode() then
      return fu.setPower(watts)
    end
    storage.power = watts or 0
    if power.objectPowerType ~= "battery" then
      powerGrid.setSupply(storage.power)
    end
  end

  function power.getStoredEnergy()
    if not engineMode() then
      return fu.getStoredEnergy()
    end
    if power.objectPowerType == "battery" then
      return powerGrid.batteryStored() or storage.storedenergy or 0
    end
    return fu.getStoredEnergy()
  end

  function power.getStorageLeft()
    if not engineMode() then
      return fu.getStorageLeft()
    end
    return (storage.maxenergy or 0) - power.getStoredEnergy()
  end

  function power.remove(amount)
    if not engineMode() then
      return fu.remove(amount)
    end
    if power.objectPowerType == "battery" then
      powerGrid.addBatteryEnergy(-(amount or 0))
      storage.storedenergy = powerGrid.batteryStored() or storage.storedenergy
    end
  end

  function power.kick()
    if not engineMode() then
      return fu.kick()
    end
    power.pulseCounter = 0
    if power.objectPowerType then
      powerGrid.setConductive(conductive())
    end
  end

  -- Engine -> Lua: battery working copy written back (solve, unload)
  function sb2_powerGridSync(stored)
    storage.storedenergy = stored or 0
    storage.energy = 0
  end
end
