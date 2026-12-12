-- mod/tests/sb2_fu_check_test.lua – runtime kontrola zavislosti na FU
package.path = "./mod/scripts/?.lua;./mod/tests/?.lua;" .. package.path
local t = require("sb2_test_harness")
local sb2_config = require("sb2_config")
local check = require("sb2_fu_check")

local cfg = sb2_config.load("/configs/sb2_dependencies.config")
t.check(#cfg.dependencies >= 1 and cfg.dependencies[1].id == "FrackinUniverse", "shipped config lists FrackinUniverse first")

local function existsIn(set) return function(path) return set[path] == true end end

-- 1. vsetky assety pritomne
local present = existsIn({ ["/_FUversioning.config"] = true, ["/zb/zb_textTyper.lua"] = true })
t.check(#check.missing(present) == 0, "no missing when FU assets exist")

-- 2. staci jeden z any_of_assets (FU presunie subor)
local onlyOne = existsIn({ ["/scripts/fu_storageutils.lua"] = true })
t.check(#check.missing(onlyOne) == 0, "one matching asset is enough")

-- 3. nic nepritomne -> chyba s id a hintom
local none = existsIn({})
local miss = check.missing(none)
t.check(#miss == 1 and miss[1].id == "FrackinUniverse" and miss[1].hint:find("Workshop", 1, true) ~= nil, "missing lists FU with hint")

-- 4. "neviem" (nil) sa pocita ako chybajuce – ziadny tichy pass bez engine API
t.check(#check.missing(function() return nil end) == 1, "unknown asset state counts as missing")

-- 5. assertPresent pada s jasnou spravou, cache sa nenastavi
check.reset()
t.expectError(function() check.assertPresent(none) end, "[SB2] FATAL: missing hard dependency: FrackinUniverse", "assertPresent errors with clear message")
t.expectError(function() check.assertPresent(none) end, "FrackinUniverse", "failed check is not cached")

-- 6. uspesny assert sa cache-uje: druhe volanie neskusa existsFn
check.reset()
t.check(check.assertPresent(present) == true, "assertPresent passes with FU")
local calls = 0
t.check(check.assertPresent(function() calls = calls + 1 return false end) == true and calls == 0, "second call is a cached no-op")
check.reset()

-- 7. zly config -> error, nie tichy pass
t.expectError(function() check.missing(present, { schema_version = 1, dependencies = { { id = "X" } } }) end, "any_of_assets", "malformed dependency errors")
t.expectError(function() check.missing(present, { schema_version = 1 }) end, "must be a list", "missing dependencies list errors")

-- 8. vanilla engine bez root.assetExists: default detektor pouzije root.assetJson (KI-012)
local savedRoot = root
root = { assetJson = function(path)
  if path == "/_FUversioning.config" then return { version = "6.5.8" } end
  error("Could not read JSON asset " .. path)
end }
check.reset()
t.check(#check.missing() == 0, "FU found via root.assetJson when assetExists is missing")
root = { assetJson = function(path) error("Could not read JSON asset " .. path) end }
t.check(#check.missing() == 1, "FU missing when assetJson cannot read the marker")
root = savedRoot
check.reset()
t.finish()
