-- mod/scripts/sb2_oe_probe.lua
-- Sondy O-S1..O-S7 orbitalnych udalosti pred kodom scen (docs/orbital-events.md 14.1): admin
-- `/sb2 oe probe <env|air|items|tool|evac|npc|currency [keep]|stop>` na svete hraca (sb2_world_diag).
--   env      O-S2 dungeonId pri hracovi proti okoliu (da sa dekompresia obmedzit na lod?)
--   air      O-S1 setDungeonBreathable / setDungeonGravity za behu; iba v InstanceWorld a skutocnom dungeone (nie
--            meta id), prepis na konci zmaze (nil), iba ked to engine odmietne, zapise povodne precitane hodnoty
--   items    O-S3 world.spawnItem FU itemu s poctom v chranenom dungeone; drop po meranii zoberie (takeItemDrop)
--   tool     O-S4 world.entityHandItem + root.itemType (Matter Manipulator = beamminingtool)
--   evac     O-S5 sprava sb2.oe.evac -> player.warp("OwnShip"); vysledok hlasi hracsky skript
--   npc      O-S6 friendly NPC s interakciou, odchod beamoutanddie bez dropu; bez interakcie / pri stop ho odvola
--   currency O-S7 player.addCurrency (FU vyskum) v hracskom skripte
-- Kazdy vysledok = riadok "[SB2_OE_PROBE] <sonda> PASS|FAIL|SKIP|INFO <detail>" v logu a chate hraca.
-- Sondy eskorty S1/S3/S8 uz existuju (`/sb2 escortprobe`), tu sa neopakuju.
-- Used by: sb2_world_diag (start/update/abort), sb2_oe_probe_player (konstanty), testy
-- Performance: bez ulohy nic; uloha = par volani za tick
-- Lua 5.1 striktne.
local _G = _G or _ENV -- sb2: Starbound script contexts have no _G (KI-011); _ENV is the same globals table

local function sb2_load(name)
  if _G[name] ~= nil then return _G[name] end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then return mod end
  require("/scripts/" .. name .. ".lua")
  return _G[name]
end

local sb2_orbital_config = sb2_load("sb2_orbital_config")

local sb2_oe_probe = {}

sb2_oe_probe.TAG = "[SB2_OE_PROBE]"
sb2_oe_probe.SAY_MESSAGE = "sb2.oeprobe.say"    -- svet -> hrac: { line }
sb2_oe_probe.RUN_MESSAGE = "sb2.oeprobe.run"    -- svet -> hrac: { probe = "currency", keep, lang }
sb2_oe_probe.EVAC_MESSAGE = "sb2.oe.evac"       -- svet -> hrac: { reason } (rovnake meno pouzije director)
sb2_oe_probe.NPC_PROPERTY = "sb2_oe_probe_npc"  -- world property: NPC zapise interakciu
sb2_oe_probe.PROBES = { env = true, air = true, items = true, tool = true, evac = true, npc = true, currency = true,
  stop = true }
sb2_oe_probe.META_DUNGEON = 65520               -- od tohto id su meta dungeony (ziadny, spawn, ...)

local job = nil   -- { co, env, restore = fn|nil, player }
local engine = nil

-- Public API (stable): slova za `/sb2 oe probe` -> { probe, opt? } alebo nil, i18n kluc chyby
function sb2_oe_probe.parseArgs(words)
  local name = type(words[1]) == "string" and string.lower(words[1]) or nil
  if name == nil or not sb2_oe_probe.PROBES[name] then return nil, "diag.oeprobe.usage" end
  local out = { probe = name }
  if words[2] ~= nil then
    if name ~= "currency" or string.lower(tostring(words[2])) ~= "keep" then return nil, "diag.oeprobe.usage" end
    out.opt = "keep"
  end
  if words[3] ~= nil then return nil, "diag.oeprobe.usage" end
  return out
end

-- Public API (stable)
function sb2_oe_probe.isInstanceWorld(id) return type(id) == "string" and id:lower():match("^instanceworld:") ~= nil end

-- Internal
local function _report(j, probe, verdict, detail)
  local line = string.format("%s %s %s %s", sb2_oe_probe.TAG, probe, verdict, tostring(detail or ""))
  j.env.log(line, verdict == "FAIL" and "warn" or "info")
  pcall(j.env.send, j.player, sb2_oe_probe.SAY_MESSAGE, { line = line })
end

local function _sleep(seconds)
  local t = 0
  while t < seconds do t = t + (coroutine.yield() or 0) end
end

local function _dungeonAt(env, p)
  return env.dungeon(math.floor(p[1]), math.floor(p[2]))
end

-- Internal: zrusi prepis vzduchu / gravitacie dungeonu (nil); engine bez Maybe -> zapise povodnu hodnotu
local function _clearOverride(set, id, original)
  if pcall(set, id, nil) then return "cleared" end
  set(id, original)
  return "pinned"
end

local PROBES = {}

-- O-S2
function PROBES.env(j, cfg, pos)
  local env = j.env
  local here = _dungeonAt(env, pos)
  local counts, order, total = {}, {}, 0
  local hw, hh, step = cfg.sample_half[1], cfg.sample_half[2], cfg.sample_step
  for dx = -hw, hw, step do
    for dy = -hh, hh, step do
      local id = env.dungeon(math.floor(pos[1]) + dx, math.floor(pos[2]) + dy)
      if counts[id] == nil then counts[id] = 0; order[#order + 1] = id end
      counts[id] = counts[id] + 1
      total = total + 1
    end
  end
  table.sort(order)
  local parts = {}
  for i = 1, math.min(#order, 8) do parts[i] = tostring(order[i]) .. "=" .. counts[order[i]] end
  local separate = type(here) == "number" and here < sb2_oe_probe.META_DUNGEON and #order > 1
  _report(j, "O-S2", separate and "PASS" or "INFO", string.format("world=%s here=%s samples=%d ids[%s] gravity=%s breathable=%s%s",
    tostring(env.world_id()), tostring(here), total, table.concat(parts, " "), tostring(env.gravity(pos)),
    tostring(env.breathable(pos)), separate and "" or " (one dungeon or no dungeon here: decompression would hit everything)"))
end

-- O-S1
function PROBES.air(j, cfg, pos)
  local env = j.env
  local wid = env.world_id()
  if not sb2_oe_probe.isInstanceWorld(wid) then
    _report(j, "O-S1", "SKIP", "world " .. tostring(wid) .. " is not an instance; run /sb2 escortprobe, then /sb2 escortprobe warp beam")
    return
  end
  local id = _dungeonAt(env, pos)
  if type(id) ~= "number" or id >= sb2_oe_probe.META_DUNGEON then
    _report(j, "O-S1", "SKIP", "no real dungeon here (id " .. tostring(id) .. "); stand inside the instance ship")
    return
  end
  local air0, g0 = env.breathable(pos), env.gravity(pos)
  local how = {}
  j.restore = function()
    _clearOverride(env.set_breathable, id, air0 == true)
    _clearOverride(env.set_gravity, id, g0)
  end
  env.set_breathable(id, false)
  _sleep(1)
  local air_off = env.breathable(pos)
  _report(j, "O-S1", "INFO", "dungeon " .. tostring(id) .. " airless for " .. cfg.air_hold_seconds
    .. " s: watch your breath bar (FU breathing gear should still protect you)")
  _sleep(cfg.air_hold_seconds)
  how.air = _clearOverride(env.set_breathable, id, air0 == true)
  _sleep(1)
  local air_back = env.breathable(pos)
  local new_g = (g0 == 0) and 80 or 0
  env.set_gravity(id, new_g)
  _sleep(1)
  local g_changed = env.gravity(pos)
  _report(j, "O-S1", "INFO", "gravity " .. tostring(g_changed) .. " for " .. cfg.air_hold_seconds .. " s: you should float or fall")
  _sleep(cfg.air_hold_seconds)
  how.g = _clearOverride(env.set_gravity, id, g0)
  _sleep(1)
  local g_back = env.gravity(pos)
  j.restore = nil
  local air_ok = air_off == false and air_back == air0
  local g_ok = g_changed == new_g and g_back == g0
  _report(j, "O-S1", (air_ok and g_ok) and "PASS" or "FAIL", string.format(
    "dungeon=%s breathable %s -> %s -> %s gravity %s -> %s -> %s restore air=%s gravity=%s", tostring(id), tostring(air0),
    tostring(air_off), tostring(air_back), tostring(g0), tostring(g_changed), tostring(g_back), how.air, how.g))
end

-- O-S3
function PROBES.items(j, cfg, pos)
  local env = j.env
  if not env.item_exists(cfg.item) then
    _report(j, "O-S3", "FAIL", "item " .. cfg.item .. " does not exist (FU not loaded?)")
    return
  end
  local at = { pos[1] + 6, pos[2] + 1 }
  local protected = env.protected(at)
  local id = env.spawn_item(cfg.item, at, cfg.item_count)
  -- upratanie: drop sondy sa zoberie aj pri stop / chybe (inak by ostal ako korist zadarmo)
  j.restore = function() if id ~= nil and env.entity_exists(id) then env.take_item(id) end end
  _sleep(0.5)
  local alive = id ~= nil and env.entity_exists(id) == true
  local rok = pcall(j.restore)
  j.restore = nil
  local verdict = (alive and protected == true) and "PASS" or (alive and "INFO" or "FAIL")
  _report(j, "O-S3", verdict, string.format("spawnItem %s x%d entity=%s exists=%s protected_dungeon=%s%s", cfg.item,
    cfg.item_count, tostring(id), tostring(alive), tostring(protected),
    protected == true and "" or " (repeat inside a protected instance)") .. (rok and "; drop removed" or "; drop NOT removed"))
end

-- O-S4
function PROBES.tool(j, cfg)
  local env = j.env
  _report(j, "O-S4", "INFO", "hold the Matter Manipulator within " .. cfg.tool_wait_seconds .. " s")
  local t, seen, list = 0, {}, {}
  while t <= cfg.tool_wait_seconds do
    for _, hand in ipairs({ "primary", "alt" }) do
      local name = env.hand_item(j.player, hand)
      if name ~= nil and not seen[name] then
        local kind = env.item_type(name)
        seen[name] = true
        list[#list + 1] = name .. "(" .. tostring(kind) .. ")"
        if kind == "beamminingtool" then
          _report(j, "O-S4", "PASS", hand .. "=" .. name .. " itemType=beamminingtool")
          return
        end
      end
    end
    t = t + (coroutine.yield() or 0)
  end
  _report(j, "O-S4", "INFO", "no beamminingtool seen in " .. cfg.tool_wait_seconds .. " s, held: "
    .. (#list > 0 and table.concat(list, ", ") or "nothing"))
end

-- O-S5 (verdikt pise hracsky skript po prilete)
function PROBES.evac(j)
  _report(j, "O-S5", "INFO", "sending " .. sb2_oe_probe.EVAC_MESSAGE .. " from " .. tostring(j.env.world_id()))
  j.env.send(j.player, sb2_oe_probe.EVAC_MESSAGE, { reason = "probe" })
end

-- O-S6
function PROBES.npc(j, cfg, pos)
  local env = j.env
  env.set_prop(sb2_oe_probe.NPC_PROPERTY, nil)
  local before = #env.item_drops(pos, 20)
  local id = env.spawn_npc({ pos[1] + 3, pos[2] + 1 }, cfg.npc_species, cfg.npc_type)
  if id == nil or id == 0 then
    _report(j, "O-S6", "FAIL", "world.spawnNpc returned " .. tostring(id))
    return
  end
  _sleep(1)
  if not env.entity_exists(id) then
    _report(j, "O-S6", "FAIL", "npc " .. tostring(id) .. " disappeared right after spawn")
    return
  end
  -- upratanie: NPC sondy sa odvola aj pri stop / chybe / uplynuti casu
  j.restore = function() if env.entity_exists(id) then env.despawn_npc(id) end end
  _report(j, "O-S6", "INFO", "interact (E) with the survivor next to you within " .. cfg.npc_wait_seconds .. " s")
  local t = 0
  while env.entity_exists(id) and t < cfg.npc_wait_seconds do t = t + (coroutine.yield() or 0) end
  local mark = env.get_prop(sb2_oe_probe.NPC_PROPERTY)
  env.set_prop(sb2_oe_probe.NPC_PROPERTY, nil)
  if env.entity_exists(id) then
    local rok = pcall(j.restore)
    j.restore = nil
    local gone = rok and " (probe npc sent away)" or " (probe npc NOT removed)"
    if mark ~= nil then _report(j, "O-S6", "FAIL", "interaction ran but the npc is still there (beamoutanddie did not remove it)" .. gone)
    else _report(j, "O-S6", "INFO", "nobody interacted; run the probe again" .. gone) end
    return
  end
  j.restore = nil
  _sleep(1)
  local drops = #env.item_drops(pos, 20) - before
  local ok = mark ~= nil and drops <= 0
  _report(j, "O-S6", ok and "PASS" or "FAIL", string.format("interacted=%s removed=true new_item_drops=%d", tostring(mark ~= nil), drops))
end

-- O-S7 (bezi u hraca)
function PROBES.currency(j, _, _, opt)
  j.env.send(j.player, sb2_oe_probe.RUN_MESSAGE, { probe = "currency", keep = opt == "keep", lang = j.lang })
end

-- Public API (stable)
-- Spusti sondu. env = { log, send(id, name, payload), players(), unique_id(id), position(id), world_id(),
-- dungeon(x, y), gravity(pos), breathable(pos), set_gravity(id, g), set_breathable(id, b), protected(pos),
-- spawn_item(name, pos, count), entity_exists(id), item_exists(name), item_type(name), hand_item(id, hand),
-- spawn_npc(pos, species, type), despawn_npc(id), take_item(id), item_drops(pos, r), get_prop(k), set_prop(k, v),
-- config() }. set_gravity / set_breathable s nil zrusia prepis dungeonu.
-- args = { probe, opt?, player = uuid, lang? }. Vrati text odpovede.
function sb2_oe_probe.start(env, args, T)
  local name = args.probe
  if name == "stop" then
    local was = job ~= nil
    sb2_oe_probe.abort("stop")
    return T(was and "diag.oeprobe.stopped" or "diag.oeprobe.idle")
  end
  if PROBES[name] == nil then return T("diag.oeprobe.usage") end
  if job ~= nil then return T("diag.oeprobe.busy") end
  local target = nil
  local list = env.players()
  for i = 1, #list do
    if args.player ~= nil and env.unique_id(list[i]) == args.player then target = list[i] break end
  end
  if target == nil then return T("diag.oeprobe.noPlayer") end
  local cfg = env.config()
  local j = { env = env, player = target, lang = args.lang, name = name }
  j.co = coroutine.create(function() PROBES[name](j, cfg, env.position(target), args.opt) end)
  job = j
  sb2_oe_probe.update(0)
  return T("diag.oeprobe.sent", name)
end

-- Public API (stable)
function sb2_oe_probe.active() return job ~= nil end

-- Public API (stable): zrusi bezucu sondu a vrati zmeny sveta (vzduch, gravitacia, drop, NPC sondy)
function sb2_oe_probe.abort(why)
  local j = job
  job = nil
  if j == nil then return end
  if j.restore ~= nil then
    local ok, err = pcall(j.restore)
    j.env.log(sb2_oe_probe.TAG .. " " .. j.name .. " aborted (" .. tostring(why) .. "), probe changes "
      .. (ok and "cleaned up" or ("NOT cleaned up: " .. tostring(err))), ok and "warn" or "error")
  end
end

-- Public API (stable): jeden krok bezucej sondy
function sb2_oe_probe.update(dt)
  local j = job
  if j == nil then return end
  local ok, err = coroutine.resume(j.co, dt or 0)
  if not ok then
    _report(j, j.name, "FAIL", "probe error: " .. tostring(err))
    sb2_oe_probe.abort("error")
  elseif coroutine.status(j.co) == "dead" then
    job = nil
  end
end

-- Public API (stable): engine env sveta (world API sa overuje pri pouziti)
function sb2_oe_probe.engineEnv()
  if engine ~= nil then return engine end
  engine = {
    log = function(msg, level)
      if level == "error" then sb.logError("%s", msg) elseif level == "warn" then sb.logWarn("%s", msg) else sb.logInfo("%s", msg) end
    end,
    config = function() return sb2_orbital_config.load().probes end,
    players = function() local v = world.players(); return v end,
    unique_id = function(id) local v = world.entityUniqueId(id); return v end,
    position = function(id) local v = world.entityPosition(id); return v end,
    send = function(id, name, payload) world.sendEntityMessage(id, name, payload) end,
    world_id = function()
      if type(world.id) == "function" then local id = world.id(); return id end -- sb2-compat-ignore (OpenStarbound)
      local t = world.type()
      return t
    end,
    dungeon = function(x, y) local v = world.dungeonId({ x, y }); return v end,
    gravity = function(pos) local v = world.gravity(pos); return v end,
    breathable = function(pos) local v = world.breathable(pos); return v end,
    set_gravity = function(id, g) world.setDungeonGravity(id, g) end,
    set_breathable = function(id, b) world.setDungeonBreathable(id, b) end,
    protected = function(pos) local v = world.isTileProtected({ math.floor(pos[1]), math.floor(pos[2]) }); return v end,
    spawn_item = function(name, pos, count) local v = world.spawnItem(name, pos, count); return v end,
    entity_exists = function(id) local v = world.entityExists(id); return v end,
    item_exists = function(name) local ok, c = pcall(root.itemConfig, name); return ok and c ~= nil end,
    item_type = function(name) local ok, v = pcall(root.itemType, name); return ok and v or nil end,
    hand_item = function(id, hand) local v = world.entityHandItem(id, hand); return v end,
    spawn_npc = function(pos, species, npc_type)
      local v = world.spawnNpc(pos, species, npc_type, math.max(1, world.threatLevel()), 1)
      return v
    end,
    despawn_npc = function(id) world.callScriptedEntity(id, "sb2OeProbeDespawn") end,
    take_item = function(id) world.takeItemDrop(id) end,
    item_drops = function(pos, r) local v = world.entityQuery(pos, r, { includedTypes = { "itemDrop" } }); return v end,
    get_prop = function(k) local v = world.getProperty(k); return v end,
    set_prop = function(k, v) world.setProperty(k, v) end,
  }
  return engine
end

-- Internal: pre testy
function sb2_oe_probe._reset() job, engine = nil, nil end

_G["sb2_oe_probe"] = sb2_oe_probe
return sb2_oe_probe
