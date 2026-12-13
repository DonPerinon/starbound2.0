-- mod/scripts/sb2_boss_say.lua
-- Lokalizovane spravy hracovi zo serverovej strany (objekt / stagehand): server nepozna jazyk
-- klienta, preto sa pyta hraca entity spravou (cfg.messages.language, handler je
-- sb2_merchant_client.lua), pocka najviac limits.language_wait_seconds (potom default jazyk) a
-- posle radio spravu (queueRadioMessage) uz s hotovym textom. Argumenty { key = "..." } sa
-- prelozia az v jazyku hraca (napr. meno bossa). Ziadne engine volania priamo: vsetko cez env,
-- takze sa to testuje bez enginu.
-- Used by: sb2_boss_summon, sb2_boss_encounter
-- Performance: event-driven; update() bez cakajucich sprav = jedno porovnanie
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
local unpack = unpack or table.unpack -- Lua 5.1 (Starbound) vs standalone 5.3/5.4

local sb2_boss_say = {}
local Say = {}
Say.__index = Say

local LANG_CACHE_SECONDS = 120
local MAX_QUEUE = 32

-- Public API (stable)
-- env = { cfg = sb2_bosses cfg, i18n = sb2_i18n, now = fn() seconds, request_language = fn(pid) -> promise|nil,
--         send = fn(pid, message, payload), log = fn(msg, level) }
function sb2_boss_say.new(env)
  sb2_util.require(type(env) == "table" and type(env.cfg) == "table" and type(env.i18n) == "table"
    and type(env.now) == "function" and type(env.send) == "function" and type(env.log) == "function",
    "sb2_boss_say.new: env needs cfg, i18n, now, send, log")
  return setmetatable({ env = env, queue = {}, langs = {}, pending = {}, seq = 0 }, Say)
end

-- Internal: preklad kluca v jazyku hraca (argumenty { key = k } sa prekladaju tiez)
local function _text(self, lang, key, args)
  local i18n = self.env.i18n
  i18n.load(lang)
  local resolved = {}
  for i = 1, #args do
    local a = args[i]
    if type(a) == "table" and type(a.key) == "string" then a = i18n.t(a.key) end
    resolved[i] = a
  end
  return i18n.t(key, unpack(resolved))
end

-- Internal: odosle radio spravu
local function _deliver(self, item, lang)
  local ok, text = pcall(_text, self, lang, item.key, item.args)
  if not ok then
    self.env.log("[SB2_BOSS] cannot format message '" .. tostring(item.key) .. "': " .. tostring(text), "error")
    return
  end
  self.seq = self.seq + 1
  local payload = { messageId = "sb2_boss_" .. self.seq, unique = false, type = "generic", text = text,
    senderName = self.env.i18n.t("boss.sender") }
  local sok, err = pcall(self.env.send, item.pid, self.env.cfg.messages.radio, payload)
  if not sok then self.env.log("[SB2_BOSS] message to player " .. tostring(item.pid) .. " failed: " .. tostring(err), "warn") end
end

-- Internal: dokonci cakajuci promise jazyka hraca (ak je hotovy)
local function _pollLanguage(self, pid)
  local p = self.pending[pid]
  if p == nil then return end
  local fok, finished = pcall(p.finished, p)
  if not (fok and finished) then return end
  self.pending[pid] = nil
  local sok, succeeded = pcall(p.succeeded, p)
  if sok and succeeded then
    local rok, lang = pcall(p.result, p)
    if rok and type(lang) == "string" and self.env.i18n.isSupported(lang) then
      self.langs[pid] = { lang = lang, at = self.env.now() }
    end
  end
end

-- Public API (stable)
-- Zaradi spravu pre hraca (entity id). key = i18n kluc, ... = argumenty pre string.format.
function Say:say(pid, key, ...)
  if pid == nil then return end
  if #self.queue >= MAX_QUEUE then
    self.env.log("[SB2_BOSS] message queue full, dropping '" .. tostring(key) .. "'", "warn")
    return
  end
  local now = self.env.now()
  local cached = self.langs[pid]
  if (cached == nil or now - cached.at >= LANG_CACHE_SECONDS) and self.pending[pid] == nil
    and type(self.env.request_language) == "function" then
    local ok, promise = pcall(self.env.request_language, pid)
    if ok and promise ~= nil then self.pending[pid] = promise end
  end
  self.queue[#self.queue + 1] = { pid = pid, key = key, args = { ... }, t0 = now }
end

-- Public API (stable)
-- Volaj z update(). Odosle spravy, ktorym prisiel jazyk alebo vyprsal cas cakania.
function Say:update()
  if #self.queue == 0 then return end
  local now = self.env.now()
  local wait = self.env.cfg.limits.language_wait_seconds
  local default = self.env.i18n.languages()[1]
  local rest = {}
  for _, item in ipairs(self.queue) do
    _pollLanguage(self, item.pid)
    local cached = self.langs[item.pid]
    if cached ~= nil then
      _deliver(self, item, cached.lang)  -- aj mierne stary jazyk je lepsi nez cakanie
    elseif now - item.t0 >= wait or self.pending[item.pid] == nil then
      _deliver(self, item, default)      -- hrac neodpovedal (alebo nema handler): default jazyk
    else
      rest[#rest + 1] = item
    end
  end
  self.queue = rest
end

-- Public API (stable)
-- Cakaju este nejake spravy? (stagehand pred zanikom pocka na dorucenie)
function Say:busy()
  return #self.queue > 0
end

_G["sb2_boss_say"] = sb2_boss_say
return sb2_boss_say
