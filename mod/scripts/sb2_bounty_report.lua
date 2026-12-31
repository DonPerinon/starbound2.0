-- mod/scripts/sb2_bounty_report.lua
-- Report o vysledku bounty (docs/bounty-integration.md 3.2, 4.3, 4.5): cisty modul bez engine API.
--  * strana klienta: z property `newBountyEvents` + `bountyData[serverUuid]` (iba CITANIE, vanilla
--    properties sa nikdy nemenia) poskladat reporty, drzat hracsky stav `sb2_bounty_player` (seen ring,
--    outbox, prijate zakazky) a retry s backoffom;
--  * strana servera: overit tvar reportu (`check`).
-- Report: { v = 1, report_id, source = "vanilla"|"sb2", status = "captured"|"failed", category, end_step,
--           target = { type, name, species, gang }, systems = { "system_x_y_z" }, offer_id, player, reported_clock }
-- Used by: sb2_bounty_client (hrac), sb2_bounty_state (server), testy
-- Performance: cold path (raz za dokoncenu bounty; scan sa pri nezmenenej mnozine kluov nespusta)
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
local sb2_station = sb2_load("sb2_station")

local sb2_bounty_report = {}

sb2_bounty_report.VERSION = 1
sb2_bounty_report.PLAYER_SCHEMA = 1
sb2_bounty_report.MAX_ID = 96
sb2_bounty_report.MAX_SYSTEMS = 8
local STATUS = { captured = true, failed = true }
local SOURCES = { vanilla = true, sb2 = true }
-- vanilla stav (newBountyEvents[*].status) -> nas stav
local VANILLA_STATUS = { Captured = "captured", Failed = "failed" }

-- Internal
local function _short(v, n) return sb2_util.truncateUtf8(tostring(v), n or 64) end

-- Public API (stable)
-- Hracsky stav `sb2_bounty_player` (4.5).
function sb2_bounty_report.newPlayerState()
  return { schema_version = sb2_bounty_report.PLAYER_SCHEMA, seen = {}, outbox = {}, accepted = {} }
end

-- Public API (stable)
-- Overi nacitany hracsky stav. Vrati true | false + dovod (volajuci property NEPREPISE a watcher vypne).
function sb2_bounty_report.checkPlayerState(ps)
  if type(ps) ~= "table" then return false, "player state is not a table" end
  if ps.schema_version ~= sb2_bounty_report.PLAYER_SCHEMA then
    return false, "player state schema_version " .. tostring(ps.schema_version) .. " is not " .. sb2_bounty_report.PLAYER_SCHEMA
  end
  if type(ps.seen) ~= "table" or type(ps.outbox) ~= "table" or type(ps.accepted) ~= "table" then
    return false, "player state lacks seen/outbox/accepted tables"
  end
  for i = 1, #ps.outbox do
    local it = ps.outbox[i]
    if type(it) ~= "table" or type(it.report) ~= "table" or type(it.tries) ~= "number" then
      return false, "player state outbox item #" .. i .. " is malformed"
    end
  end
  return true
end

-- Public API (stable)
-- system_key zo suradnice vanilla (`{ location = {x, y, z}, planet, satellite }`); nil ak tvar nesedi.
function sb2_bounty_report.systemKeyOf(coordinate)
  if type(coordinate) ~= "table" then return nil end
  local loc = coordinate.location
  if type(loc) ~= "table" or type(loc[1]) ~= "number" or type(loc[2]) ~= "number" or type(loc[3]) ~= "number" then
    return nil
  end
  return sb2_station.systemKey(loc)
end

-- Internal: unikatne system_key z poster.worlds (najviac MAX_SYSTEMS)
local function _systems(worlds)
  local out, seen = {}, {}
  for i = 1, #(type(worlds) == "table" and worlds or {}) do
    local key = sb2_bounty_report.systemKeyOf(worlds[i])
    if key ~= nil and not seen[key] and #out < sb2_bounty_report.MAX_SYSTEMS then
      seen[key] = true
      out[#out + 1] = key
    end
  end
  return out
end

-- Internal: plagat, ktoreho arc obsahuje questId (nil ak ziadny)
local function _posterFor(posters, quest_id)
  for i = 1, #(type(posters) == "table" and posters or {}) do
    local p = posters[i]
    local quests = type(p) == "table" and type(p.arc) == "table" and p.arc.quests or nil
    for j = 1, #(type(quests) == "table" and quests or {}) do
      if quests[j].questId == quest_id then return p end
    end
  end
  return nil
end

-- Internal: prijata zakazka s quest id (offer_id) alebo nil
local function _acceptedFor(accepted, quest_id)
  for _, offer_id in ipairs(sb2_util.sortedKeys(accepted)) do
    local ids = accepted[offer_id] and accepted[offer_id].quest_ids
    for i = 1, #(type(ids) == "table" and ids or {}) do
      if ids[i] == quest_id then return offer_id end
    end
  end
  return nil
end

-- Internal: je plagat vylucny z reportovania (config exclude)?
local function _excluded(poster, assignment, cfg)
  local x = cfg.exclude
  if x.final_assignment and type(assignment) == "table" and (assignment.final == true or assignment.tutorial == true) then
    return true
  end
  for i = 1, #x.categories do if poster.category == x.categories[i] then return true end end
  local qc = type(poster.questConfig) == "table" and poster.questConfig or {}
  for i = 1, #x.end_steps do if qc.endStep == x.end_steps[i] then return true end end
  return false
end

-- Public API (stable)
-- Zo vstupu zostavi nove reporty. input = { events = newBountyEvents, posters = bountyData[server].posters,
-- assignment = bountyData[server].assignment, seen = {questId...}, accepted = { offer_id = { quest_ids } },
-- player = uuid, clock = number }, cfg = sb2_bounty_config. Pure: nic nemeni.
-- Vrati { reports = {...}, seen = {novo spracovane questId}, dropped_offers = {offer_id}, notes = {text} }.
-- Neznamy questId (spotrebovany nastenkou pred watcherom, cudzi quest) sa iba oznaci ako videny a zapise do notes.
function sb2_bounty_report.build(input, cfg)
  local out = { reports = {}, seen = {}, dropped_offers = {}, notes = {} }
  local seen_set = {}
  for i = 1, #(input.seen or {}) do seen_set[input.seen[i]] = true end
  local events = type(input.events) == "table" and input.events or {}
  local made = {}  -- report_id -> true (jeden plagat = jeden report aj ked ma viac questId)
  for _, quest_id in ipairs(sb2_util.sortedKeys(events)) do
    local ev = events[quest_id]
    local status = type(ev) == "table" and VANILLA_STATUS[ev.status] or nil
    if not seen_set[quest_id] then
      out.seen[#out.seen + 1] = quest_id
      if status == nil then
        out.notes[#out.notes + 1] = "bounty event " .. tostring(quest_id) .. " has unknown status " .. tostring(type(ev) == "table" and ev.status or ev)
      else
        local poster = _posterFor(input.posters, quest_id)
        local offer_id = (poster == nil) and _acceptedFor(input.accepted or {}, quest_id) or nil
        if poster ~= nil then
          if _excluded(poster, input.assignment, cfg) then
            out.notes[#out.notes + 1] = "bounty " .. quest_id .. " excluded by config (category/end step/final assignment)"
          else
            local arc = poster.arc
            local rid = "van:" .. _short(type(arc.stagehandUniqueId) == "string" and arc.stagehandUniqueId or quest_id, 80)
            if made[rid .. status] then
              out.notes[#out.notes + 1] = "bounty " .. quest_id .. " already reported through another quest of the same poster"
            else
              made[rid .. status] = true
              local target = type(poster.target) == "table" and poster.target or {}
              local gang = type(target.gang) == "table" and target.gang.name or nil
              out.reports[#out.reports + 1] = { v = sb2_bounty_report.VERSION, report_id = rid, source = "vanilla",
                status = status, category = _short(poster.category or "minor", 32),
                end_step = _short(type(poster.questConfig) == "table" and poster.questConfig.endStep or "", 48),
                target = { type = _short(target.type or "npc", 16), name = _short(target.name or "?", 64),
                  species = _short(target.species or "", 32), gang = _short(gang or "", 64) },
                systems = _systems(poster.worlds), player = _short(input.player or "?", 64),
                reported_clock = tonumber(input.clock) or 0 }
            end
          end
        elseif offer_id ~= nil then
          -- nasa zakazka: hlasenie ide z questu sb2_bounty_report; zlyhanie capture questu iba uvolni prijatu zakazku
          if status == "failed" then out.dropped_offers[#out.dropped_offers + 1] = offer_id end
        else
          out.notes[#out.notes + 1] = "bounty event " .. quest_id .. " matches no poster (consumed before the watch, or not ours)"
        end
      end
    end
  end
  return out
end

-- Public API (stable)
-- Report zakazky (zo scriptu questu sb2_bounty_report). report_id = sb2:<offer_id>:<questId>.
function sb2_bounty_report.contractReport(offer_id, quest_id, player, clock)
  sb2_util.require(type(offer_id) == "string" and #offer_id > 0 and #offer_id <= 32, "contractReport: offer_id required")
  sb2_util.require(type(quest_id) == "string" and #quest_id > 0, "contractReport: quest_id required")
  return { v = sb2_bounty_report.VERSION, report_id = "sb2:" .. offer_id .. ":" .. _short(quest_id, 48), source = "sb2",
    status = "captured", category = "contract", end_step = "", target = { type = "npc", name = "?", species = "", gang = "" },
    systems = {}, offer_id = offer_id, player = _short(player or "?", 64), reported_clock = tonumber(clock) or 0 }
end

-- Public API (stable)
-- Overi tvar reportu na serveri (trust-based: tvar, nie pravdivost). Vrati true | false + dovod; nikdy nehadze.
function sb2_bounty_report.check(report)
  if type(report) ~= "table" then return false, "report must be a table" end
  if report.v ~= sb2_bounty_report.VERSION then return false, "unsupported report version " .. tostring(report.v) end
  local id = report.report_id
  if type(id) ~= "string" or #id < 5 or #id > sb2_bounty_report.MAX_ID then
    return false, "report_id must be a string of 5.." .. sb2_bounty_report.MAX_ID .. " chars"
  end
  if not SOURCES[report.source] then return false, "source must be vanilla or sb2" end
  if not STATUS[report.status] then return false, "status must be captured or failed" end
  if (report.source == "vanilla") ~= (id:sub(1, 4) == "van:") then return false, "report_id prefix does not match the source" end
  if type(report.category) ~= "string" or #report.category > 32 then return false, "category must be a string" end
  if type(report.systems) ~= "table" or #report.systems > sb2_bounty_report.MAX_SYSTEMS then
    return false, "systems must be a list of at most " .. sb2_bounty_report.MAX_SYSTEMS
  end
  for i = 1, #report.systems do
    local s = report.systems[i]
    if type(s) ~= "string" or #s > 64 or not s:match("^system_%-?%d+_%-?%d+_%-?%d+$") then
      return false, "systems[" .. i .. "] must be a system_x_y_z key"
    end
  end
  if report.source == "sb2" then
    if type(report.offer_id) ~= "string" or #report.offer_id < 1 or #report.offer_id > 32 then
      return false, "contract report needs offer_id"
    end
  end
  if type(report.target) ~= "table" then return false, "target must be a table" end
  return true
end

-- Public API (stable)
-- Prida report do outboxu hracskeho stavu (dedupe podla report_id, strop outbox_max: zahodi najstarsi).
-- Vrati "queued" | "duplicate".
function sb2_bounty_report.addToOutbox(ps, report, cfg)
  for i = 1, #ps.outbox do
    if ps.outbox[i].report.report_id == report.report_id and ps.outbox[i].report.status == report.status then return "duplicate" end
  end
  ps.outbox[#ps.outbox + 1] = { report = report, tries = 0 }
  local dropped = nil
  while #ps.outbox > cfg.watch.outbox_max do dropped = table.remove(ps.outbox, 1) end
  return "queued", dropped
end

-- Public API (stable)
-- Pauza pred dalsim pokusom po `tries` neuspesnych pokusoch (retry_seconds, posledna hodnota sa opakuje).
function sb2_bounty_report.retryDelay(cfg, tries)
  local list = cfg.watch.retry_seconds
  return list[math.min(math.max(tries, 1), #list)]
end

-- Public API (stable)
-- Zaznamena `seen` (ring seen_ring) a zakazky na uvolnenie.
function sb2_bounty_report.markSeen(ps, quest_ids, cfg)
  for i = 1, #quest_ids do ps.seen[#ps.seen + 1] = quest_ids[i] end
  while #ps.seen > cfg.watch.seen_ring do table.remove(ps.seen, 1) end
end

-- Public API (stable)
-- Odpoved servera na report: vrati "sent" (vyhodi z outboxu), "retry" (zostane, tries + 1) alebo "dropped"
-- (server ho odmietol natrvalo; vyhodi sa s varovanim). reply = { ok, result, reason }.
function sb2_bounty_report.onReply(ps, report_id, status, reply, cfg)
  local idx = nil
  for i = 1, #ps.outbox do
    if ps.outbox[i].report.report_id == report_id and ps.outbox[i].report.status == status then idx = i end
  end
  if idx == nil then return "sent" end
  local ok = type(reply) == "table" and reply.ok == true
  if ok then
    table.remove(ps.outbox, idx)
    return "sent"
  end
  -- server rozhodol natrvalo (zly tvar, denny strop): opakovanie by nic nezmenilo
  if type(reply) == "table" and reply.result == "rejected" then
    table.remove(ps.outbox, idx)
    return "dropped"
  end
  ps.outbox[idx].tries = ps.outbox[idx].tries + 1
  return "retry"
end

_G["sb2_bounty_report"] = sb2_bounty_report
return sb2_bounty_report
