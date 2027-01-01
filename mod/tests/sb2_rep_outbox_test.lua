-- mod/tests/sb2_rep_outbox_test.lua – outbox reputacnych hlaseni z obchodu: retry, perzistencia cez unload sveta,
-- strop pokusov a idempotentnost (rovnaky report_id sa do fronty nezaradi dvakrat).
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local storage = require("sb2_storage")
local outbox = require("sb2_rep_outbox")

local props = storage.newMemoryBackend()
local sent, mode, active, logs = {}, "ok", false, {}
local function promise(good, reply)
  return { finished = function() return true end, succeeded = function() return good end,
    result = function() return reply end, error = function() return "lost" end }
end
local function newBox()
  return outbox.new({ backend = props, set_active = function(on) active = on end,
    log = function(m, level) logs[#logs + 1] = (level or "info") .. ": " .. m end,
    send = function(msg)
      sent[#sent + 1] = msg.report_id
      if mode == "raise" then error("boom") end
      if mode == "nobinding" then return nil end
      if mode == "lost" then return promise(false) end
      if mode == "busy" then return promise(true, { ok = false, reason = "busy" }) end
      if mode == "disabled" then return promise(true, { ok = false, reason = "disabled" }) end
      return promise(true, { ok = true, result = "accepted" })
    end })
end
local function queued()
  local raw = props.load(outbox.PROPERTY)
  return raw and #raw.items or 0
end
local function msg(id) return { v = 1, report_id = id, lines = {}, rep_lines = {} } end
local S = outbox.RETRY_SECONDS

local box = newBox()
box:add(msg("r1"))
t.check(#sent == 1 and queued() == 1 and active, "report stays queued until the host answers")
box:update(1)
t.check(queued() == 0 and not active, "accepted -> removed, update switched off")

mode, sent = "lost", {}
box:add(msg("r2"))
box:add(msg("r2"))
t.check(#sent == 1 and queued() == 1, "same report id is queued once")
box:update(1)
box:update(1)
t.check(#sent == 1 and queued() == 1, "failed message kept, not resent before the retry delay")
mode = "ok"
box:update(S)
box:update(1)
t.check(#sent == 2 and queued() == 0, "lost message is sent again and then removed")

mode, sent, active = "lost", {}, false
box:add(msg("r3"))
box = newBox()  -- world unloaded before the answer: only the world property survives
box:resume()
t.check(active, "resume switches update on when something is queued")
mode = "ok"
box:update(1)
box:update(1)
t.check(sent[#sent] == "r3" and queued() == 0, "report survives a world reload")

mode, sent, logs = "lost", {}, {}
box:add(msg("r4"))
for _ = 1, 3 * outbox.MAX_ATTEMPTS do box:update(S) end
t.check(#sent == outbox.MAX_ATTEMPTS and queued() == 0, "gives up after MAX_ATTEMPTS")
t.check(#logs == 1 and logs[1]:find("error: reputation report r4 dropped", 1, true) == 1, "giving up is logged as an error")

mode, sent, logs = "disabled", {}, {}
box:add(msg("r5"))
for _ = 1, 3 * outbox.MAX_ATTEMPTS do box:update(S) end
t.check(queued() == 0 and #logs == 1 and logs[1]:find("info:", 1, true) == 1, "reputation disabled: dropped quietly")

mode, sent = "raise", {}
box:add(msg("r6"))
t.check(queued() == 1, "a raising send keeps the report")
mode = "ok"
box:update(S)
box:update(1)
t.check(queued() == 0, "and it is retried")

mode, logs = "nobinding", {}
box:add(msg("r7"))
box:add(msg("r8"))
t.check(queued() == 0 and #logs == 1, "engine without the binding: nothing queued, one warning")

mode = "lost"
for i = 1, outbox.MAX_PENDING + 3 do box:add(msg("f" .. i)) end
t.check(queued() == outbox.MAX_PENDING, "queue is bounded")

do -- "busy" (host pocita ekonomicky den): report caka a neminie pokus
  props.delete(outbox.PROPERTY)
  box, mode, sent = newBox(), "busy", {}
  box:add(msg("busy1"))
  for _ = 1, outbox.MAX_ATTEMPTS + 3 do box:update(S); box:update(1) end
  t.check(queued() == 1, "busy replies never drop the report")
  mode = "ok"
  box:update(S)
  box:update(1)
  t.check(queued() == 0, "the report is delivered once the host is free")
end

t.finish()
