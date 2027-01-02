#!/usr/bin/env python3
"""Evaluates the in-game checklist (docs/in-game-test-checklist.md, blocks 1-25, 28, 29 + quick test) from starbound.log.

Used by `python tools/local_dev.py results`. Pure functions, no game needed; tested by
tools/test_checklist_results.py on small fixture logs.

Each block is judged from the log lines the mod (and the fork engine) really writes. The table
BLOCKS is the single place that maps a block to its log patterns:

  ran   - any match = the block was (at least partly) played in the selected sessions
  pass  - every pattern must match for PASS (missing ones make it PARTIAL)
  fail  - any match = FAIL (checked first)
  info  - lines worth showing, never decide anything

Patterns are matched against "[Level] message" (timestamp cut off). A pattern is a regex string or
a dict {"re": regex with one number group, "min"/"max": bound, "what": label}.

Statuses:
  PASS     every log checkpoint of the block is in the log and no failure line
  FAIL     a failure line from the table is in the log
  PARTIAL  the block ran, but some log checkpoints are missing (listed)
  NOT RUN  no evidence that the block was played
  MANUAL   the log cannot decide the block (UI / screenshot); only failure lines are checked
"""
import datetime
import os
import re

SCHEMA_VERSION = 1
ST_PASS, ST_FAIL, ST_PARTIAL, ST_NOT_RUN, ST_MANUAL = "PASS", "FAIL", "PARTIAL", "NOT RUN", "MANUAL"
EVIDENCE_MAX = 160
LINE_RE = re.compile(r"^\[(\d\d):(\d\d):(\d\d)(?:\.\d+)?\] \[(\w+)\] ?(.*)$")
SB2_RE = re.compile(r"\[SB2|sb2", re.IGNORECASE)
TAG_RE = re.compile(r"^\[(SB2[A-Z0-9_]*)\]")
MIB32 = 32 * 1024 * 1024

# ---------------------------------------------------------------------------
# Block table (the only place with log patterns). Sources: mod/scripts, mod/objects, mod/interface,
# fork engine (OpenStarbound source/game/StarSystemWorldServer.cpp, StarUniverseServer.cpp,
# StarSb2ScriptTiming.cpp, windowing/StarCanvasLayer.cpp).
# judge: "log" = the log decides the block, "partial" = the log decides only part of it (rest is UI),
#        "manual" = the log cannot decide it.
# ---------------------------------------------------------------------------
BLOCKS = [
    {"id": "1", "title": "Storage 32 MB and event log after restart", "judge": "partial",
     "ran": [r"\[SB2_UNIVERSE\] event log storage:", r"\[SB2\] event log: open"],
     "pass": [{"re": r"\[SB2_UNIVERSE\] event log storage: MAIN mod storage \(limit (\d+) bytes", "min": MIB32,
               "what": "event log storage: MAIN mod storage (limit >= 32 MiB)"},
              {"re": r"\[SB2\] event log: open \(main storage\)", "what": "event log: open (main storage)"}],
     "fail": [{"re": r"\[SB2_UNIVERSE\] event log storage: MAIN mod storage \(limit (\d+) bytes", "max": MIB32 - 1},
              r"\[SB2_UNIVERSE\] event log storage: (OWN 4 MiB|using the main mod storage with a small cap)",
              r"\[SB2_UNIVERSE\] warning: event log",
              r"\[SB2_UNIVERSE\] mod storage / universe API not available",
              r"\[Error\] \[SB2\] event log:"],
     "info": [r"\[SB2\] event log: moved "],
     "manual": "Denik shows the same records after restart, footer 'Uloziste X z 32 MB'"},
    {"id": "2", "title": "Company: found, deposit, withdraw, ledger", "judge": "partial",
     "ran": [r"\[SB2_COMPANY\] (create|deposit|withdraw|adjust) by "],
     "pass": [{"re": r"\[SB2_COMPANY\] running, company '", "what": "running, company '<name>', pool N px"},
              {"re": r"\[SB2_COMPANY\] withdraw by .* px -> ", "what": "withdraw by ... px"},
              {"re": r"\[SB2_COMPANY\] deposit by .* px -> ", "what": "deposit by ... px"}],
     "fail": [r"\[SB2_COMPANY\] .*ledger does not match the balances", r"\[SB2_COMPANY\] forced player save failed",
              r"\[SB2_COMPANY\] error:", r"\[SB2_COMPANY\] .*disabled this session", r"\[SB2_COMPANY\] player watcher",
              r"\[Error\] \[SB2_COMPANY\]"],
     "info": [r"\[SB2_COMPANY\] running, no company yet", r"\[SB2_COMPANY\] \S+ \S+ not confirmed"],
     "manual": "Kniha rows, pool after restart equals the panel, ~2.5 s confirmation delay (F42)"},
    {"id": "3", "title": "Crash right after deposit (F42)", "judge": "manual",
     "ran": [], "pass": [],
     "fail": [r"\[SB2_COMPANY\] forced player save failed", r"\[SB2_COMPANY\] .*ledger does not match the balances"],
     "info": [r"\[SB2_COMPANY\] (deposit|withdraw) by "],
     "manual": "pixels before/after kill, Kniha (never both or neither)"},
    {"id": "4", "title": "Contracts, merchant button, company tithe", "judge": "partial",
     "ran": [r"\[SB2_CONTRACTS\] (posted|deliver|delivery|claim) "],
     "pass": [{"re": r"\[SB2_CONTRACTS\] posted ", "what": "posted <id> ..."},
              {"re": r"\[SB2_CONTRACTS\] deliver \S+ accepted: \d+ units", "what": "deliver ... accepted (host)"},
              {"re": r"\[SB2_CONTRACTS\] delivery \S+ paid \d+ px", "what": "delivery ... paid N px (client)"}],
     "fail": [r"\[Error\] \[SB2_CONTRACTS\]", r"\[SB2_CONTRACTS\] forced player save failed",
              r"\[SB2_CONTRACTS\] delivery refused", r"\[SB2_CONTRACTS\] delivery for unknown contract"],
     "info": [r"\[SB2_CONTRACTS\] claim "],
     "manual": "Zakazky (1) button at the merchant, tithe row in Kniha"},
    {"id": "5", "title": "Customs: fine, bribe, war mode", "judge": "partial",
     "ran": [r"\[SB2_SMUGGLING\] (inspection at|admin: force inspection)"],
     "pass": [{"re": r"\[SB2_SMUGGLING\] admin: force inspection true", "what": "admin: force inspection true"},
              {"re": r"\[SB2_SMUGGLING\] inspection at .*: [1-9]\d* contraband row", "what": "inspection at ...: N contraband row(s)"},
              {"re": r"\[SB2_SMUGGLING\] admin: force inspection false", "what": "admin: force inspection false (Test 100 %: ne)"}],
     "fail": [r"\[Error\] \[SB2_SMUGGLING\]", r"\[Warn\] \[SB2_SMUGGLING\]", r"\[SB2_SMUGGLING\] error:"],
     "info": [r"\[SB2_SMUGGLING\] pending inspection"],
     "manual": "customs window, pay/bribe result, rifle listed and kluexstaff not"},
    {"id": "6", "title": "Almanac (3-day outlook)", "judge": "partial",
     "ran": [r"\[SB2_ALMANAC\] running"],
     "pass": [{"re": r"\[SB2_ALMANAC\] running, horizon 3 days", "what": "[SB2_ALMANAC] running, horizon 3 days"}],
     "fail": [r"\[SB2_ALMANAC\] error", r"\[SB2_ALMANAC\] disabled", r"\[SB2_ALMANAC\] reply for .* trimmed"],
     "info": [],
     "manual": "Vyhled tab, filters, convoy prediction, /sb2 status 'predpoved' line"},
    {"id": "7", "title": "Reputation", "judge": "partial",
     "ran": [r"\[SB2_REP\] admin change "],
     "pass": [{"re": r"\[SB2_REP\] admin change \+?100(\.0)? with", "what": "admin change 100 (Rep +100)"},
              {"re": r"\[SB2_REP\] admin change -100(\.0)? with", "what": "admin change -100 (Rep -100)"}],
     "fail": [r"\[Error\] \[SB2_REP\]", r"\[Warn\] \[SB2_REP\]", r"\[SB2_REP\] error:"],
     "info": [],
     "manual": "+N after leaving the world, prices and tooltip, refusal window"},
    {"id": "8", "title": "Market: price graph, merchant count field", "judge": "manual",
     "ran": [], "pass": [],
     "fail": [r"\[Error\] \[SB2_MARKET", r"\[Error\] .*sb2_market"],
     "info": [r"\[SB2_MARKET\] demo state seeded"],
     "manual": "graph grows by points, count field 25 recalculates"},
    {"id": "9", "title": "Industrial chains", "judge": "manual",
     "ran": [], "pass": [],
     "fail": [r"\[SB2_CHAINS\] chain data unusable", r"\[SB2_CHAINS\] chains: FU recipe drift",
              r"\[SB2_CHAINS\] items missing in game"],
     "info": [],
     "manual": "Retezec block, reason with the ore name"},
    {"id": "10", "title": "Convoy risk", "judge": "manual",
     "ran": [], "pass": [],
     "fail": [r"\[SB2_ESCORT\] error: convoy risk"],
     "info": [],
     "manual": "risk column, PREPADEN state"},
    {"id": "11", "title": "Arrival summary and gossip", "judge": "log",
     "ran": [r"\[SB2_GOSSIP\] (probe:|station )"],
     "pass": [{"re": r"\[SB2_GOSSIP\] station \S+: \w+, [1-9]\d* shown", "what": "station ...: N shown (arrival summary)"},
              {"re": r"\[SB2_GOSSIP\] probe: CALLED npc=\S+ returned=true", "what": "probe: CALLED npc=... returned=true"}],
     "fail": [r"\[SB2_GOSSIP\] probe: FAILED", r"\[SB2_GOSSIP\] disabled", r"\[SB2_GOSSIP\] summary failed",
              r"\[SB2_GOSSIP\] P1 ", r"\[SB2_GOSSIP\] event log request (failed|timed out)",
              r"\[SB2_GOSSIP\] cannot send the event log request"],
     "info": [r"\[SB2_GOSSIP\] probe: NO_"],
     "manual": "radio message, speech bubble without '@co'"},
    {"id": "12", "title": "Power grid and /sb2perf", "judge": "partial",
     "ran": [r"sb2: script timing on", r"\[SB2_GRID"],
     "pass": [{"re": r"\[SB2\] grid: fupower\.lua shim installed", "what": "[SB2] grid: fupower.lua shim installed"},
              {"re": r"sb2: script timing on", "what": "sb2: script timing on (/sb2perf on)"}],
     "fail": [r"\[SB2\] grid: FU fupower\.lua changed", r"\[SB2\] grid: shim install failed",
              r"\[SB2\] grid: .*shim not installed", r"\[SB2_GRID\] .*failed", r"\[SB2_GRID\] monitor inactive",
              r"\[Error\] \[SB2_GRID"],
     "info": [],
     "manual": "monitor Stabilni, shed order, /sb2perf show"},
    {"id": "13", "title": "Fluids (F19)", "judge": "manual",
     "ran": [], "pass": [],
     "fail": [r"\[SB2_MACHINE\] (?!field).* inactive:", r"\[Error\] \[SB2_MACHINE\] (?!field)",
              r"\[SB2_MACHINE_PANE\] reply handling failed"],
     "info": [],
     "manual": "tank window, flow, lava refused"},
    {"id": "14", "title": "Force field (F20)", "judge": "partial",
     "ran": [r"\[SB2_MACHINE\] field "],
     "pass": [{"re": r"\[SB2_MACHINE\] field \w+ \(", "what": "[SB2_MACHINE] field <event> (<reason>)"}],
     "fail": [r"\[SB2_MACHINE\] field generator inactive", r"\[SB2_MACHINE\] field not created"],
     "info": [],
     "manual": "radius, stopped hits, overload"},
    {"id": "15", "title": "Player power: territory and takeover", "judge": "partial",
     "ran": [r"\[SB2_POWER\] (active for company|dormant|invest |day \d+: station)"],
     "pass": [{"re": r"\[SB2_POWER\] active for company", "what": "[SB2_POWER] active for company ..."},
              {"re": r"\[SB2_POWER\] invest \d+ px at ", "what": "invest N px at <station>"}],
     "fail": [r"\[SB2_POWER\] P1 ", r"\[SB2_POWER\] error:", r"\[Error\] \[SB2_POWER\]",
              r"\[SB2_POWER\] warning: territory income"],
     "info": [r"\[SB2_POWER\] day \d+: station \S+ taken", r"\[SB2_POWER\] dormant"],
     "manual": "Uzemi panel, share +3 %, daily limit"},
    {"id": "16", "title": "Terraforming T0: scanner", "judge": "manual",
     "ran": [], "pass": [],
     "fail": [r"\[SB2_TF\] survey", r"\[SB2_TF_PANE\]"],
     "info": [],
     "manual": "scanner window; the block expects no [SB2_TF] line at all"},
    {"id": "17", "title": "Terraforming T1: core and revert", "judge": "manual",
     "ran": [], "pass": [],
     "fail": [r"\[SB2_TF\] (?!survey)", r"\[SB2_TF_PANE\]"],
     "info": [],
     "manual": "core panel, Denik, revert restores the planet; restore the backup"},
    {"id": "18", "title": "Escort probes /sb2 escortprobe", "judge": "log",
     "ran": [r"\[SB2_ESCORT_PROBE\]"],
     "pass": [{"re": r"\[SB2_ESCORT_PROBE\] summary all pass=\d+ fail=0", "what": "summary all ... fail=0"},
              {"re": r"\[SB2_ESCORT_PROBE\] summary arrival pass=\d+ fail=0", "what": "summary arrival ... fail=0 (warp step)"}],
     "fail": [r"\[SB2_ESCORT_PROBE\] \S+ FAIL\b", r"\[SB2_ESCORT_PROBE\] summary \S+ pass=\d+ fail=[1-9]",
              r"\[SB2_ESCORT_PROBE\] /sb2 escortprobe failed"],
     "info": [r"\[SB2_ESCORT_PROBE\] summary "],
     "manual": "contact 'SB2 zkusebni kontakt' in ship navigation"},
    {"id": "19", "title": "Map: names, events, convoys", "judge": "partial",
     "ran": [r"\[SB2_MAP\]"],
     "pass": [{"re": r"\[SB2_MAP\] layer check: .*on screen [1-9]\d*, drawLayer yes", "what": "layer check: on screen > 0, drawLayer yes"}],
     "fail": [r"\[SB2_MAP\] layer check: .*on screen 0,", r"\[SB2_MAP\] layer check: .*drawLayer no",
              r"canvas layer .*outside", r"\[SB2_MAP\] fallback \(no F14\)", r"\[SB2_MAP\] .*map layers disabled",
              r"\[SB2_MAP\] engine canvas layers failed", r"\[Error\] \[SB2_MAP\]"],
     "info": [r"\[SB2_MAP\] engine canvas layers \(F14\)", r"\[SB2_MAP\] PREVIEW data"],
     "manual": "preview map: names, war, blockade, convoy routes and tooltips; real routes after /sb2 day"},
    {"id": "20", "title": "F50: system object of unknown type", "judge": "log",
     "ran": [r"SystemWorldServer: skipping system object", r"UniverseServer: Failed to load system .* re-creating"],
     "pass": [{"re": r"SystemWorldServer: skipping system object \S+ of unknown type", "what": "skipping system object ... of unknown type"}],
     "fail": [r"UniverseServer: Failed to load system .* re-creating"],
     "info": [],
     "manual": "station in navigation, no new *.system.*.fail file"},
    {"id": "21", "title": "War on its own (new universe)", "judge": "manual",
     "ran": [], "pass": [], "fail": [], "info": [],
     "manual": "Denik: aggression, blockade, war; lost convoys"},
    {"id": "22", "title": "Player power P1: owned station, tariff, faction reactions", "judge": "partial",
     "ran": [r"\[SB2_POWER\] (admin: |tariff at |offer of_\d+ )"],
     "pass": [{"re": r"\[SB2_POWER\] admin: take at \S+ -> company", "what": "admin: take at <station>"},
              {"re": r"\[SB2_POWER\] tariff at \S+ set to \d+ %", "what": "tariff at <station> set to N %"},
              {"re": r"\[SB2_POWER\] admin: reaction [A-Z_]+ of \S+", "what": "admin: reaction <TYPE> of <faction>"},
              {"re": r"\[SB2_POWER\] day \d+: \S+ (C\d|admin) [A-Z_]+ \(grievance|\[SB2_POWER\] day \d+: (gang|tariff income)",
               "what": "day N: a reaction, a gang raid or tariff income"}],
     "fail": [r"\[SB2_POWER\] P1 ", r"\[SB2_POWER\] error:", r"\[Error\] \[SB2_POWER\]",
              r"\[SB2_POWER\] warning: tariff income", r"player power price events not routed",
              r"player power price rows failed"],
     "info": [r"\[SB2_POWER\] day \d+: station \S+ lost to the siege", r"\[SB2_POWER\] day \d+: quadrant",
              r"\[SB2_POWER\] state migrated from schema"],
     "manual": "Uzemie: FRAKCIA/PONUKA rows, price reason 'clo firmy', merchant row 'domovska stanica'"},
    {"id": "23", "title": "Station assault and planet probes /sb2 probe", "judge": "partial",
     "ran": [r"\[SB2_ASL_PROBE\]"],
     "pass": [{"re": r"\[SB2_ASL_PROBE\] S-A5 PASS verdict=station", "what": "S-A5 PASS verdict=station (station battlefield)"},
              {"re": r"\[SB2_ASL_PROBE\] PC-P1 PASS system ", "what": "PC-P1 PASS system ... (planet dungeon lists)"},
              {"re": r"\[SB2_ASL_PROBE\] PC-P2 PASS npc=", "what": "PC-P2 PASS npc=... restored=true (guard team)"},
              {"re": r"\[SB2_ASL_PROBE\] PC-P3 PASS dungeon=", "what": "PC-P3 PASS dungeon=... (settlement survey)"}],
     "fail": [r"\[SB2_ASL_PROBE\] \S+ FAIL\b", r"\[SB2_ASL_PROBE\] /sb2 probe failed", r"\[SB2_ASL_PROBE\] update failed",
              r"\[SB2_ASL_PROBE\] PC-P2 restore .*FAILED", r"\[SB2_ASL_PROBE\] PC-P2 cleanup on world init failed"],
     "info": [r"\[SB2_ASL_PROBE\] summary ", r"\[SB2_ASL_PROBE\] S-A5 INFO (verdict|timing)", r"\[SB2_ASL_PROBE\] PC-P3-field ",
              r"\[SB2_ASL_PROBE\] \S+ PENDING ", r"\[SB2_ASL_PROBE\] CAPS ", r"\[SB2_ASL_PROBE\] PC-P2 cleanup: "],
     "manual": "debug marks (/debug) of the anchors lie in corridors, not in the dock or in vacuum; guard turned hostile for a few s"},
    {"id": "24", "title": "Station assault A0 /sb2 assault", "judge": "partial",
     "ran": [r"\[SB2_ASSAULT\] (assault as_\d+|field survey of |admin: )"],
     "pass": [{"re": r"\[SB2_ASSAULT\] field survey of \S+: verdict station", "what": "field survey of <station>: verdict station"},
              {"re": r"\[SB2_ASSAULT\] assault as_\d+ on \S+ \(\S+\) started by ", "what": "assault as_N on <station> started by"},
              {"re": r"\[SB2_ASSAULT\] assault as_\d+ wave 1/\d+ ", "what": "assault as_N wave 1/N"},
              {"re": r"\[SB2_ASSAULT\] assault as_\d+ on \S+ resolved: won \(live\)", "what": "resolved: won (live)"},
              {"re": r"\[SB2_ASSAULT\] cleanup of as_\d+ done \(won\): .*missing types 0", "what": "cleanup of as_N done (won) ... missing types 0"},
              {"re": r"\[SB2_ASSAULT\] assault as_\d+: [1-9]\d* faction NPC\(s\) joined the defenders",
               "what": "assault as_N: N faction NPC(s) joined the defenders"},
              {"re": r"\[SB2_ASSAULT\] assault as_\d+ finished abstractly: ", "what": "finished abstractly (players left)"}],
     "fail": [r"\[SB2_ASSAULT\] sb2_asl_npc_missing", r"\[SB2_ASSAULT\] deferred snapshot check failed",
              r"\[SB2_ASSAULT\] (enlist|release of enlisted NPC) .*failed", r"\[SB2_ASSAULT\] sleeping newly loaded NPCs .*failed",
              r"\[SB2_ASSAULT\] world backup restore of .*failed", r"\[SB2_ASSAULT\] director failed", r"\[SB2_ASSAULT\] field survey failed",
              r"\[SB2_ASSAULT\] cleanup on world init failed", r"station assault disabled", r"station assault tick failed",
              r"station assault step failed", r"station assault price events not routed", r"\[SB2_ASSAULT\] .*never acknowledged",
              r"\[SB2_ASSAULT\] occupation step of \S+ failed", r"\[SB2_ASSAULT\] refund of \S+ .*failed",
              r"\[SB2_ASSAULT\] cannot save "],
     "info": [r"\[SB2_ASSAULT\] assault as_\d+ aborted", r"\[SB2_ASSAULT\] assault as_\d+ on \S+ resolved: (lost|retreated|expired)",
              r"\[SB2_ASSAULT\] occupation of \S+ ended", r"\[SB2_ASSAULT\] revolt at ", r"\[SB2_ASSAULT\] cleanup of as_\d+ done \(world_init\)",
              r"\[SB2_ASSAULT\] field survey of \S+: verdict instance", r"\[SB2_ASSAULT\] deferred snapshot check of ",
              r"\[SB2_ASSAULT\] snapshot check of as_\d+ skipped", r"newly loaded station NPC\(s\) slept",
              r"\[SB2_ASSAULT\] assault as_\d+ interrupted after the battle started", r"\[SB2_ASSAULT\] station world refused the ",
              r"\[SB2_ASSAULT\] world backups of \S+: \d+ old assault backup"],
     "manual": "card rows P1-P11 and defence D, HUD wave/point/time, station NPCs gone during the battle and back after, "
               "faction guard and official defend the point, after a win company guards and official (status radio)"},
    {"id": "25", "title": "Player power P2: company fleet and command console", "judge": "partial",
     "ran": [r"\[SB2_FLEET\] (bought |order or_\d+ |admin: |day \d+: )"],
     "pass": [{"re": r"\[SB2_FLEET\] bought \S+ sh_\d+ ", "what": "bought <type> sh_N at <station>"},
              {"re": r"\[SB2_FLEET\] order or_\d+ \S+ issued by ", "what": "order or_N <type> issued by <player>"},
              {"re": r"\[SB2_FLEET\] day \d+: order or_\d+ \S+ -> (ok|damaged|lost) ", "what": "day N: order or_N <type> -> <result>"},
              {"re": r"\[SB2_FLEET\] day \d+: fleet upkeep \d+ px", "what": "day N: fleet upkeep N px"}],
     "fail": [r"\[SB2_FLEET\] P2 fleet disabled this session", r"\[SB2_FLEET\] P2 fleet not available",
              r"\[SB2_FLEET\] error:", r"\[Error\] \[SB2_FLEET\]", r"\[SB2_FLEET\] warning: fleet upkeep",
              r"\[SB2_FLEET\] warning: salvage"],
     "info": [r"\[SB2_FLEET\] day \d+: ship \S+ .*wrecked", r"\[SB2_FLEET\] day \d+: \d+ crew deserted",
              r"\[SB2_FLEET\] day \d+: guard at ", r"\[SB2_FLEET\] day \d+: ship \S+ moved to the reserve",
              r"\[SB2_POWER\] day \d+: raid of gang .* stopped by the company fleet", r"\[SB2_FLEET\] admin: "],
     "manual": "Velitelsky pult: tabs Flotila / Rozkazy / Hlaseni, odds with reasons, radio report; Kniha rows 'udrzba flotily'"},
    {"id": "26", "title": "Named sectors S0/S1: names, radio, Sector tab, tooltip", "judge": "partial",
     "ran": [r"\[SB2_SECTORS\] (running, \d+ known sector|sector sc_|day \d+: sector\.)"],
     "pass": [{"re": r"\[SB2_SECTORS\] running, \d+ known sector\(s\), cell \d+", "what": "running, N known sector(s), cell 80"},
              {"re": r"\[SB2_SECTORS\] sector sc_-?\d+_-?\d+ \(.+\) discovered on day \d+ by ",
               "what": "sector sc_i_j (name) discovered on day N by <player>"}],
     "fail": [r"galaxy sectors disabled", r"sector step failed on day", r"\[SB2_SECTORS\] sectorEnter failed",
              r"\[SB2_SECTORS\] radio disabled", r"sector card failed", r"sector tooltip line failed",
              r"\[Error\] \[SB2_SECTORS\]"],
     "info": [r"\[SB2_SECTORS\] day \d+: sector\.", r"\[SB2_SECTORS\] config geometry differs from locked geometry",
              r"\[SB2_SECTORS\] client sector \S+ differs from host", r"\[SB2_SECTORS\] sector limit reached"],
     "manual": "/sb2 sectors and stats, radio once per sector and the Denik switch, Sektor tab, first SB2 tooltip line, "
               "same names for both co-op players and after a server restart"},
    {"id": "27", "title": "Job board and jobs from state (Q0)", "judge": "partial",
     "ran": [r"\[SB2_JOBS\] (posted jb_|jb_\d+ (accepted|resolved) by )"],
     "pass": [{"re": r"\[SB2_JOBS\] posted jb_\d+ \(market_survey\) at ", "what": "posted jb_N (market_survey) at <station>"},
              {"re": r"\[SB2_JOBS\] jb_\d+ resolved by ", "what": "jb_N resolved by <player>, N px"}],
     "fail": [r"\[SB2_JOBS\] P1 jobs disabled", r"\[SB2_UNIVERSE\] error: job (board disabled|reputation failed)",
              r"error: job step failed", r"\[Error\] \[SB2_JOBS\]"],
     "info": [r"\[SB2_JOBS\] report refused: ", r"\[SB2_JOBS\] warning: board source"],
     "manual": "terminal Zakazky tab: Prec / Po splneni / Bez zasahu, filter, F15 and official board, tracking quest"},
    {"id": "28", "title": "Orbital events O0: probes and /sb2 oe", "judge": "partial",
     "ran": [r"\[SB2_OE_PROBE\]", r"\[SB2_ORBITAL\] (spawned|expired) "],
     "pass": [{"re": r"\[SB2_OE_PROBE\] O-S1 PASS", "what": "O-S1 PASS (dungeon air and gravity at runtime)"},
              {"re": r"\[SB2_OE_PROBE\] O-S2 (PASS|INFO) world=", "what": "O-S2 result (dungeon ids)"},
              {"re": r"\[SB2_OE_PROBE\] O-S3 PASS", "what": "O-S3 PASS (spawnItem in a protected dungeon)"},
              {"re": r"\[SB2_OE_PROBE\] O-S4 PASS", "what": "O-S4 PASS (matter manipulator detected)"},
              {"re": r"\[SB2_OE_PROBE\] O-S5 PASS", "what": "O-S5 PASS (evacuation to the own ship)"},
              {"re": r"\[SB2_OE_PROBE\] O-S6 PASS", "what": "O-S6 PASS (npc interaction and removal)"},
              {"re": r"\[SB2_OE_PROBE\] O-S7 PASS", "what": "O-S7 PASS (FU research currency)"},
              {"re": r"\[SB2_ORBITAL\] spawned oe_\d+", "what": "[SB2_ORBITAL] spawned oe_N"},
              {"re": r"\[SB2_ORBITAL\] expired oe_\d+", "what": "[SB2_ORBITAL] expired oe_N"}],
     "fail": [r"\[SB2_OE_PROBE\] O-S\d FAIL", r"\[SB2_OE_PROBE\] \w+ FAIL probe error", r"\[SB2_OE_PROBE\] /sb2 oe probe failed",
              r"\[SB2_OE_PROBE\] O-S\d arrival check failed", r"\[SB2_ORBITAL\] error:",
              r"\[SB2_UNIVERSE\] error: orbital events", r"orbital events step failed",
              r"\[Error\] \[SB2_ORBITAL\]"],
     "info": [r"\[SB2_OE_PROBE\] O-S\d (INFO|SKIP)", r"\[SB2_ORBITAL\] (running|warning|auto spawn)"],
     "manual": "breath bar and floating in O-S1, research count in S.A.I.L., cards in /sb2 oe list"},
    {"id": "29", "title": "One hour without admin: the galaxy lives on its own", "judge": "partial",
     "ran": [r"\[SB2\] host: station \S+ registered .*\[auto\]"],
     "pass": [{"re": r"\[SB2\] host: station \S+ registered .*\[auto\]", "what": "a merchant registered a station"},
              {"re": r"\[SB2\] host: day [1-9]\d* \(.*convoys \+[1-9]", "what": "day N (... convoys +N)"},
              {"re": r"\[SB2_JOBS\] posted ", "what": "[SB2_JOBS] posted (job board by itself)"}],
     "fail": [r"\[SB2_UNIVERSE\] P0 ", r"\[Error\] \[SB2\] host:", r"day step failed"],
     "info": [r"\[SB2_ORBITAL\] spawned ", r"\[SB2_UNIVERSE\] day \d+", r"station \S+ delivered"],
     "manual": "no admin buttons in the terminal, Convoys and Log tabs have rows, visit summary on return"},
    {"id": "30", "title": "Commodity groups: bulk selling outside the tracked list", "judge": "partial",
     "ran": [r"\[SB2_TRADE\] report .*sb2grp_"],
     "pass": [{"re": r"\[SB2_TRADE\] report \S+ sell .*x sb2grp_", "what": "sell report with a commodity group line"},
              {"re": r"\[SB2_TRADE\] trade \S+ applied: sb2grp_", "what": "trade applied to a group entry"}],
     "fail": [r"commodity groups invalid", r"\[SB2_TRADE\] .*unknown_item.*sb2grp_"],
     "info": [r"\[SB2_TRADE\] .*sb2grp_"],
     "manual": "group rows in the Market tab, tooltip line 'Group price', lower sell price of a pricey member"},
]
QUICK = {"id": "Q", "title": "Quick test 15 min (blocks 1, 2, 4)", "from": ["1", "2", "4"]}


# ---------------------------------------------------------------------------
# Sessions: every starbound.log(.N) is one game session (the game rotates on start).
# The log has only times of day; dates are estimated from the newest file's mtime, walking back
# (each older session ends before the next one starts; assumes gaps shorter than 24 h).
# ---------------------------------------------------------------------------
def _times(path):
    first = last = None
    with open(path, encoding="utf-8", errors="replace") as f:
        for raw in f:
            m = LINE_RE.match(raw)
            if m:
                t = datetime.time(int(m.group(1)), int(m.group(2)), int(m.group(3)))
                first = first or t
                last = t
    return first, last


def _before(ref, t):
    """Latest datetime with time t that is <= ref."""
    d = datetime.datetime.combine(ref.date(), t)
    return d if d <= ref else d - datetime.timedelta(days=1)


def session_times(files_newest_first, newest_mtime=None):
    """[{path, start, end}] newest first; start/end are datetimes (estimated) or None (no timestamps)."""
    out = []
    ref = None
    for i, path in enumerate(files_newest_first):
        first, last = _times(path)
        if i == 0:
            ref = newest_mtime or datetime.datetime.fromtimestamp(os.path.getmtime(path))
            ref = ref + datetime.timedelta(seconds=1)
        if first is None:
            out.append({"path": path, "start": None, "end": None})
            continue
        end = _before(ref, last)
        start = _before(end, first)
        out.append({"path": path, "start": start, "end": end})
        ref = start
    return out


def parse_since(text, now=None):
    """'all' -> None (every session); 'YYYY-MM-DD HH:MM[:SS]', 'YYYY-MM-DDTHH:MM' or 'HH:MM' (today,
    yesterday if that is in the future). Raises ValueError on anything else."""
    now = now or datetime.datetime.now()
    s = text.strip()
    if s.lower() == "all":
        return None
    for fmt in ("%Y-%m-%d %H:%M:%S", "%Y-%m-%d %H:%M", "%Y-%m-%dT%H:%M:%S", "%Y-%m-%dT%H:%M", "%Y-%m-%d"):
        try:
            return datetime.datetime.strptime(s, fmt)
        except ValueError:
            pass
    for fmt in ("%H:%M:%S", "%H:%M"):
        try:
            t = datetime.datetime.strptime(s, fmt).time()
            return _before(now, t)
        except ValueError:
            pass
    raise ValueError("bad --since '%s' (use 'YYYY-MM-DD HH:MM', 'HH:MM' or 'all')" % text)


def select_sessions(sessions, since=None, use_all=False):
    """Default: newest session only. since: every session that ended at/after since. use_all: all."""
    if use_all:
        return list(sessions)
    if since is None:
        return sessions[:1]
    return [s for s in sessions if s["end"] is not None and s["end"] >= since]


# ---------------------------------------------------------------------------
# Records and evaluation
# ---------------------------------------------------------------------------
def load_records(paths_oldest_first):
    """Timestamped lines of the given files, chronological. Continuation lines (stack traces) are dropped."""
    recs = []
    for path in paths_oldest_first:
        name = os.path.basename(path)
        with open(path, encoding="utf-8", errors="replace") as f:
            for i, raw in enumerate(f):
                m = LINE_RE.match(raw.rstrip("\r\n"))
                if not m:
                    continue
                level, msg = m.group(4), m.group(5)
                recs.append({"file": name, "line": i + 1, "level": level, "msg": msg,
                             "key": "[%s] %s" % (level, msg)})
    return recs


def _pat(p):
    return p if isinstance(p, dict) else {"re": p}


_RE_CACHE = {}


def _match(p, rec):
    p = _pat(p)
    rx = _RE_CACHE.get(p["re"])
    if rx is None:
        rx = _RE_CACHE[p["re"]] = re.compile(p["re"])
    m = rx.search(rec["key"])
    if not m:
        return False
    if "min" in p or "max" in p:
        v = int(m.group(1))
        if "min" in p and v < p["min"]:
            return False
        if "max" in p and v > p["max"]:
            return False
    return True


def _hits(pats, recs):
    return [r for r in recs if any(_match(p, r) for p in pats)]


def _ev(r):
    t = r["key"]
    return {"file": r["file"], "line": r["line"],
            "text": t if len(t) <= EVIDENCE_MAX else t[:EVIDENCE_MAX - 3] + "..."}


def evaluate_block(b, recs):
    fails = _hits(b["fail"], recs)
    ran = _hits(b["ran"], recs)
    passed, missing = [], []
    for p in b["pass"]:
        h = [r for r in recs if _match(p, r)]
        if h:
            passed.append(h[-1])
        else:
            missing.append(_pat(p).get("what", _pat(p)["re"]))
    info = _hits(b["info"], recs)
    if fails:
        status, finding, ev = ST_FAIL, "%d failure line(s), last shown" % len(fails), fails[-2:]
    elif b["judge"] == "manual":
        status = ST_MANUAL
        finding = "log cannot decide (%s); no failure lines" % b["manual"]
        ev = (ran or info)[-2:]
    elif not ran:
        status, finding, ev = ST_NOT_RUN, "no evidence in the log", []
    elif missing:
        status, finding, ev = ST_PARTIAL, "missing: " + "; ".join(missing), (passed + ran)[-2:]
    else:
        status = ST_PASS
        finding = "log checkpoints OK" + ("; still check by eye: " + b["manual"] if b["judge"] == "partial" else "")
        ev = passed[-2:]
    return {"id": b["id"], "title": b["title"], "judge": b["judge"], "status": status, "finding": finding,
            "evidence": [_ev(r) for r in ev], "missing": missing, "info": [_ev(r) for r in info[-3:]],
            "fail_count": len(fails)}


def _quick(blocks):
    parts = [b for b in blocks if b["id"] in QUICK["from"]]
    st = [b["status"] for b in parts]
    if ST_FAIL in st:
        status = ST_FAIL
    elif all(s == ST_NOT_RUN for s in st):
        status = ST_NOT_RUN
    elif all(s == ST_PASS for s in st):
        status = ST_PASS
    else:
        status = ST_PARTIAL
    finding = ", ".join("%s %s" % (b["id"], b["status"]) for b in parts) + "; restart check is manual"
    ev = [e for b in parts if b["status"] == ST_FAIL for e in b["evidence"]][:2]
    return {"id": QUICK["id"], "title": QUICK["title"], "judge": "partial", "status": status,
            "finding": finding, "evidence": ev, "missing": [], "info": [], "fail_count": 0}


def _norm(msg):
    msg = re.sub(r"0x[0-9a-fA-F]+|\b[0-9a-f]{8,}\b", "#", msg)
    msg = re.sub(r"\d+(\.\d+)?", "#", msg)
    return msg[:EVIDENCE_MAX]


def group_issues(recs):
    """[Error]/[Warn] lines: sb2 ones grouped (normalised numbers), others only counted."""
    groups, other = {}, {"Error": 0, "Warn": 0}
    sb2_total = 0
    for r in recs:
        if r["level"] not in ("Error", "Warn"):
            continue
        if not SB2_RE.search(r["msg"]):
            other[r["level"]] += 1
            continue
        sb2_total += 1
        m = TAG_RE.match(r["msg"])
        k = (r["level"], _norm(r["msg"]))
        g = groups.get(k)
        if g is None:
            g = groups[k] = {"level": r["level"], "tag": m.group(1) if m else "-", "count": 0, "first": _ev(r)}
        g["count"] += 1
    out = sorted(groups.values(), key=lambda g: (g["level"] != "Error", g["tag"], -g["count"]))
    return {"sb2_count": sb2_total, "sb2_groups": out, "other_errors": other["Error"], "other_warnings": other["Warn"]}


def evaluate(recs, sessions):
    blocks = [evaluate_block(b, recs) for b in BLOCKS]
    counts = {}
    for b in blocks:
        counts[b["status"]] = counts.get(b["status"], 0) + 1
    fmt = lambda d: d.strftime("%Y-%m-%d %H:%M") if d else None  # noqa: E731
    return {"schema_version": SCHEMA_VERSION, "checklist": "docs/in-game-test-checklist.md",
            "sessions": [{"file": os.path.basename(s["path"]), "path": s["path"], "start": fmt(s["start"]),
                          "end": fmt(s["end"])} for s in sessions],
            "summary": counts, "blocks": [_quick(blocks)] + blocks, "issues": group_issues(recs)}


def evaluate_files(log_files_newest_first, since=None, use_all=False, newest_mtime=None):
    sessions = session_times(log_files_newest_first, newest_mtime)
    chosen = select_sessions(sessions, since, use_all)
    recs = load_records([s["path"] for s in reversed(chosen)])
    return evaluate(recs, chosen)


def render_text(rep):
    out = ["In-game checklist (%s)" % rep["checklist"]]
    if not rep["sessions"]:
        out.append("  no session selected (check --since)")
    for s in rep["sessions"]:
        out.append("  session %s: %s .. %s" % (s["file"], s["start"] or "?", (s["end"] or "?")[-5:]))
    out.append("  " + ", ".join("%s %d" % (k, v) for k, v in sorted(rep["summary"].items())))
    if len(rep["sessions"]) == 1 and set(rep["summary"]) <= {ST_NOT_RUN, ST_MANUAL}:
        out.append("  (no checklist evidence in this session; older sessions: --since HH:MM or --since all)")
    out.append("")
    out.append("%-5s %-8s %s" % ("Block", "Status", "Title / finding / deciding line"))
    for b in rep["blocks"]:
        out.append("%-5s %-8s %s" % (b["id"], b["status"], b["title"]))
        if b["status"] not in (ST_MANUAL, ST_NOT_RUN) or b["evidence"]:
            out.append("               %s" % b["finding"])
        for e in b["evidence"]:
            out.append("               %s:%d %s" % (e["file"], e["line"], e["text"]))
    iss = rep["issues"]
    out += ["", "SB2 [Error]/[Warn] lines: %d in %d group(s)" % (iss["sb2_count"], len(iss["sb2_groups"]))]
    for g in iss["sb2_groups"]:
        out.append("  %4dx %s:%d %s" % (g["count"], g["first"]["file"], g["first"]["line"], g["first"]["text"]))
    out.append("Other mods / engine: %d [Error], %d [Warn] (not sb2, not listed)" %
               (iss["other_errors"], iss["other_warnings"]))
    return "\n".join(out) + "\n"
