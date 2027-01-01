#!/usr/bin/env python3
"""Tests for tools/checklist_results.py (checklist blocks from starbound.log) on small fixture logs.

Run: python tools/test_checklist_results.py
"""
import datetime
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
sys.path.insert(0, HERE)
import checklist_results as cr  # noqa: E402
import local_dev as ld  # noqa: E402


def L(t, level, msg):
    return "[%s.000] [%s] %s" % (t, level, msg)


HEADER = [L("12:00:00", "Info", "Root: Preparing..."), L("12:00:01", "Info", "OpenStarbound Client")]

PASS_LOG = HEADER + [
    L("12:00:10", "Info", "[SB2] grid: fupower.lua shim installed (FU abc123)"),
    L("12:00:20", "Info", "[SB2_UNIVERSE] event log storage: MAIN mod storage (limit 33554432 bytes, log cap 8388608)"),
    L("12:00:20", "Info", "[SB2] event log: open (main storage), uid e4f8_e1, 6 record(s), next n 7"),
    L("12:00:20", "Info", "[SB2_COMPANY] running, company 'RRP', pool 0 px"),
    L("12:00:20", "Info", "[SB2_POWER] running"),
    L("12:00:20", "Info", "[SB2_ALMANAC] running, horizon 3 days"),
    L("12:00:21", "Info", "[SB2_POWER] active for company 1a2b3c4d"),
    L("12:01:00", "Info", "[SB2_COMPANY] withdraw by Stuk 2000 px -> ok (RRP)"),
    L("12:01:05", "Info", "[SB2_COMPANY] withdraw abcd: 2000 px paid to the wallet"),
    L("12:01:10", "Info", "[SB2_COMPANY] deposit by Stuk 1000 px -> ok (RRP)"),
    L("12:02:00", "Info", "[SB2_CONTRACTS] posted c1 (bulk) at st1: titaniumore x40, reward 900 px"),
    L("12:02:30", "Info", "[SB2_CONTRACTS] deliver 1a2b accepted: 20 units, payout 450 px"),
    L("12:02:31", "Info", "[SB2_CONTRACTS] delivery 1a2b paid 405 px (ok)"),
    L("12:03:00", "Info", "[SB2_SMUGGLING] admin: force inspection true"),
    L("12:03:30", "Info", "[SB2_SMUGGLING] inspection at Alpha (apex): 1 contraband row(s), value 500"),
    L("12:04:00", "Info", "[SB2_SMUGGLING] admin: force inspection false"),
    L("12:05:00", "Info", "[SB2_REP] admin change 100 with apex -> 200"),
    L("12:05:10", "Info", "[SB2_REP] admin change -100 with apex -> 100"),
    L("12:06:00", "Info", "[SB2_GOSSIP] station st1: arrival, 3 shown, 2 more"),
    L("12:06:30", "Info", "[SB2_GOSSIP] probe: CALLED npc=77 returned=true"),
    L("12:07:00", "Info", "sb2: script timing on"),
    L("12:07:20", "Info", "[SB2_MACHINE] field collapsed (overload)"),
    L("12:08:00", "Info", "[SB2_POWER] invest 5000 px at st1 (+3.00 %)"),
    L("12:08:10", "Info", "[SB2_POWER] admin: take at st1 -> company 60 %"),
    L("12:08:11", "Info", "[SB2_POWER] tariff at st1 set to 20 %"),
    L("12:08:12", "Info", "[SB2_POWER] admin: reaction BLOCKADE_CO of apex at st1"),
    L("12:08:20", "Info", "[SB2_POWER] day 5: tariff income 120 px"),
    L("12:09:00", "Info", "[SB2_ESCORT_PROBE] S1 PASS uuid=x"),
    L("12:09:01", "Info", "[SB2_ESCORT_PROBE] summary all pass=6 fail=0 skip=0 info=1"),
    L("12:10:00", "Info", "[SB2_ESCORT_PROBE] summary arrival pass=2 fail=0 skip=1 info=0"),
    L("12:11:00", "Info", "[SB2_MAP] layer check: camera (1.00, 2.00) scale 3.0, anchor (0, 0), transform origin (1, 1) "
                          "scale 3.0 offset (0, 0), cells 249, on screen 249, drawLayer yes, engine raster"),
    L("12:12:00", "Warn", "SystemWorldServer: skipping system object 1234 of unknown type 'sb2_escort_contact' in system x; kept"),
    L("12:12:30", "Info", "[SB2_ASL_PROBE] S-A5 INFO timing ticks=40 elapsed_s=0.67 cpu_ms=18.20 avg_ms_per_tick=0.455"),
    L("12:12:31", "Info", "[SB2_ASL_PROBE] S-A5 PASS verdict=station reason=- point=agent p0=(10.0,20.0) anchors=5"),
    L("12:12:40", "Info", "[SB2_ASL_PROBE] PC-P1 PASS system 1:2:3 planets=6 with_params=5 with_dungeon_lists=5"),
    L("12:12:50", "Info", "[SB2_ASL_PROBE] PC-P2 PASS npc=77 type=villageguard team friendly:0 -> enemy:1 held=4/4 restored=true"),
    L("12:12:55", "Info", "[SB2_ASL_PROBE] PC-P3 PASS dungeon=3 (9 of 9 nearby NPCs) race=avian guards=4 civil=5"),
    L("12:12:56", "Info", "[SB2_ASL_PROBE] S-A6 PENDING needs F64 (world.setEntitiesDormant in this engine: no)"),
    L("12:14:00", "Info", "[SB2_ASSAULT] field survey of st2: verdict station reason nil anchors 5"),
    L("12:14:10", "Info", "[SB2_ASSAULT] assault as_1 on st2 (apex) started by Stuk: D 10.5, 5 waves, cost 8400 px"),
    L("12:14:16", "Info", "[SB2_ASSAULT] assault as_1 countdown 5 s"),
    L("12:14:50", "Info", "[SB2_ASSAULT] assault as_1 wave 1/5 (5 units, players 1)"),
    L("12:19:00", "Info", "[SB2_ASSAULT] assault as_1 on st2 resolved: won (live), hold 100 %, waves cleared 3/5"),
    L("12:14:22", "Info", "[SB2_ASSAULT] assault as_1: 2 faction NPC(s) joined the defenders"),
    L("12:19:01", "Info", "[SB2_ASSAULT] cleanup of as_1 done (won): despawned 4, released 2, woken 12, missing types 0"),
    L("12:25:00", "Info", "[SB2_ASSAULT] assault as_2 finished abstractly: p 0.77, roll 0.412 -> won"),
    L("12:12:58", "Info", "[SB2_FLEET] running, 0 ship(s), 0 order(s)"),
    L("12:13:00", "Info", "[SB2_FLEET] bought escort sh_1 (Vigilant) at st1 for 28000 px"),
    L("12:13:01", "Info", "[SB2_FLEET] order or_1 escort issued by Stuk (ok 74 / damaged 17 / lost 9 %, start day 6)"),
    L("12:13:02", "Info", "[SB2_FLEET] day 6: order or_1 escort -> ok (calm, ok 74 / damaged 17 / lost 9 %)"),
    L("12:13:02", "Info", "[SB2_FLEET] day 6: fleet upkeep 280 px"),
    L("12:13:03", "Info", "[SB2_SECTORS] running, 0 known sector(s), cell 80"),
    L("12:13:04", "Info", "[SB2_SECTORS] sector sc_1_-2 (Kesova) discovered on day 6 by Stuk"),
    L("12:13:00", "Error", "Could not apply patch from file /x.patch in source: 'OtherMod'"),
    L("12:13:01", "Warn", "Root: something unrelated"),
]

FAIL_LOG = HEADER + [
    L("12:00:10", "Error", "[SB2] grid: FU fupower.lua changed (expected a, got b), engine grid disabled until sb2 update"),
    L("12:00:20", "Info", "[SB2_UNIVERSE] event log storage: MAIN mod storage (limit 4194304 bytes, log cap 2097152)"),
    L("12:00:20", "Info", "[SB2_COMPANY] running, company 'RRP', pool 0 px"),
    L("12:00:21", "Error", "[SB2_COMPANY] P1 ledger does not match the balances, the treasury is read only: x"),
    L("12:01:00", "Info", "[SB2_COMPANY] deposit by Stuk 1000 px -> ok (RRP)"),
    L("12:02:00", "Error", "[SB2_CONTRACTS] error: cannot save 'sb2_contracts': full (kept in memory)"),
    L("12:03:00", "Error", "[SB2_ALMANAC] error: forecast failed on day 4 in phase run: boom"),
    L("12:04:00", "Warn", "[SB2_ESCORT_PROBE] S3 FAIL unique=false"),
    L("12:04:01", "Warn", "[SB2_ESCORT_PROBE] summary all pass=5 fail=1 skip=0 info=1"),
    L("12:05:00", "Info", "[SB2_MAP] layer check: camera (1, 2) scale 3.0, anchor (0, 0), transform origin (1, 1) scale 3.0 "
                          "offset (0, 0), cells 249, on screen 0, drawLayer yes, engine x"),
    L("12:06:00", "Error", "[SB2_TF] survey failed: nope"),
    L("12:07:00", "Error", "UniverseServer: Failed to load system (1, 2, 3) from disk storage, re-creating. Cause: bad"),
    L("12:07:10", "Error", "[SB2_GOSSIP] probe: FAILED npc=3 error=x"),
    L("12:07:11", "Error", "[SB2_GOSSIP] probe: FAILED npc=4 error=x"),
    L("12:07:20", "Info", "[SB2_POWER] tariff at st1 set to 10 %"),
    L("12:07:21", "Warn", "[SB2_POWER] warning: tariff income of day 4 (50 px) not booked: insufficient"),
    L("12:08:00", "Info", "[SB2_ASL_PROBE] S-A5 PASS verdict=station reason=- point=agent"),
    L("12:08:10", "Warn", "[SB2_ASL_PROBE] PC-P2 FAIL npc=7 type=villageguard held=0/4 restored=true (held<samples = behavior resets the team -> F69)"),
    L("12:09:00", "Info", "[SB2_ASSAULT] assault as_1 on st2 (apex) started by Stuk: D 10.5, 5 waves, cost 8400 px"),
    L("12:09:30", "Error", "[SB2_ASSAULT] sb2_asl_npc_missing assault=as_1 type=merchant missing=1 (offer: /sb2 assault restore)"),
    L("12:09:00", "Info", "[SB2_FLEET] bought patrol sh_2 (Kestrel) at st1 for 16000 px"),
    L("12:09:10", "Error", "[SB2_FLEET] P2 fleet disabled this session: day step (before factions) failed on day 7: boom"),
    L("12:09:20", "Info", "[SB2_SECTORS] running, 3 known sector(s), cell 80"),
    L("12:09:30", "Error", "[SB2_SECTORS] P1 galaxy sectors disabled this session: save failed: boom"),
]


def status(rep):
    return {b["id"]: b["status"] for b in rep["blocks"]}


def write(path, lines, mtime=None):
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")
    if mtime is not None:
        ts = mtime.timestamp()
        os.utime(path, (ts, ts))


class ChecklistTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def rep(self, lines):
        p = os.path.join(self.tmp, "starbound.log")
        write(p, lines)
        return cr.evaluate_files([p])

    def test_table_is_complete_and_valid(self):
        ids = [b["id"] for b in cr.BLOCKS]
        self.assertEqual(ids, [str(i) for i in range(1, 27)] + ["28"])  # 27: job board branch
        for b in cr.BLOCKS:
            self.assertIn(b["judge"], ("log", "partial", "manual"))
            for key in ("ran", "pass", "fail", "info"):
                for p in b[key]:
                    re.compile(p["re"] if isinstance(p, dict) else p)
            if b["judge"] != "manual":
                self.assertTrue(b["ran"] and b["pass"], b["id"])

    def test_pass(self):
        st = status(self.rep(PASS_LOG))
        for bid in ("Q", "1", "2", "4", "5", "6", "7", "11", "12", "14", "15", "18", "19", "20", "22", "23", "24", "25", "26"):
            self.assertEqual(st[bid], "PASS", bid)
        for bid in ("3", "8", "9", "10", "13", "16", "17", "21"):
            self.assertEqual(st[bid], "MANUAL", bid)

    def test_pass_evidence_and_issue_split(self):
        rep = self.rep(PASS_LOG)
        b1 = [b for b in rep["blocks"] if b["id"] == "1"][0]
        self.assertTrue(any("limit 33554432" in e["text"] for e in b1["evidence"]))
        iss = rep["issues"]
        self.assertEqual(iss["sb2_count"], 1)                                    # F50 warn names an sb2 type
        self.assertEqual((iss["other_errors"], iss["other_warnings"]), (1, 1))

    def test_fail(self):
        rep = self.rep(FAIL_LOG)
        st = status(rep)
        for bid in ("Q", "1", "2", "4", "6", "11", "12", "16", "18", "19", "20", "22", "23", "24", "25", "26"):
            self.assertEqual(st[bid], "FAIL", bid)
        self.assertEqual(st["17"], "MANUAL")          # survey errors belong to the scanner (16)
        self.assertEqual(st["5"], "NOT RUN")
        gossip = [g for g in rep["issues"]["sb2_groups"] if g["tag"] == "SB2_GOSSIP"]
        self.assertEqual(len(gossip), 1)
        self.assertEqual(gossip[0]["count"], 2)       # npc ids normalised into one group
        self.assertGreaterEqual(rep["issues"]["sb2_count"], 8)
        self.assertEqual(rep["issues"]["other_errors"], 1)   # UniverseServer line

    def test_assault_deferred_check_and_sweep(self):
        base = [L("12:09:00", "Info", "[SB2_ASSAULT] assault as_1 on st2 (apex) started by Stuk: D 10.5, 5 waves, cost 8400 px"),
                L("12:09:10", "Info", "[SB2_ASSAULT] cleanup of as_1 done (world_init): despawned 2, released 1, woken 4, "
                                      "snapshot check deferred"),
                L("12:09:40", "Info", "[SB2_ASSAULT] deferred snapshot check of as_1: missing types 0"),
                L("12:09:41", "Info", "[SB2_ASSAULT] assault as_2: 3 newly loaded station NPC(s) slept"),
                L("12:09:42", "Warn", "[SB2_ASSAULT] assault as_2 interrupted after the battle started (busy), finishing abstractly")]
        self.assertEqual(status(self.rep(HEADER + base))["24"], "PARTIAL")     # info lines are no failure
        bad = base + [L("12:09:50", "Error", "[SB2_ASSAULT] deferred snapshot check failed: boom")]
        self.assertEqual(status(self.rep(HEADER + bad))["24"], "FAIL")
        bad2 = base + [L("12:09:50", "Warn", "[SB2_ASSAULT] release of enlisted NPC 12 failed: no script")]
        self.assertEqual(status(self.rep(HEADER + bad2))["24"], "FAIL")

    def test_not_run_and_partial(self):
        st = status(self.rep(HEADER + [L("12:00:20", "Info", "[SB2_COMPANY] running, company 'RRP', pool 0 px"),
                                       L("12:00:30", "Info", "[SB2_COMPANY] create by Stuk -> ok (RRP)"),
                                       L("12:00:40", "Info", "[SB2_GOSSIP] probe: NO_NPC within 10")]))
        self.assertEqual(st["2"], "PARTIAL")
        self.assertEqual(st["11"], "PARTIAL")
        for bid in ("1", "4", "5", "6", "7", "12", "14", "15", "18", "19", "20", "22", "23", "24", "25", "26"):
            self.assertEqual(st[bid], "NOT RUN", bid)
        self.assertEqual(st["Q"], "PARTIAL")
        empty = status(self.rep(HEADER))
        self.assertEqual(empty["Q"], "NOT RUN")
        self.assertIn("no checklist evidence", cr.render_text(self.rep(HEADER)))

    def test_rotated_sessions_and_since(self):
        main = os.path.join(self.tmp, "starbound.log")
        # newest session 00:47-00:50 on 2027-01-01, older ones crossing midnight
        write(main, [L("00:47:00", "Info", "x"), L("00:50:00", "Info", "[SB2_ALMANAC] running, horizon 3 days")],
              mtime=datetime.datetime(2027, 1, 1, 0, 50, 30))
        write(main + ".1", [L("23:18:00", "Info", "x"),
                            L("23:20:00", "Info", "[SB2_ESCORT_PROBE] summary all pass=6 fail=0 skip=0 info=1")])
        write(main + ".2", [L("16:23:00", "Info", "x"), L("16:27:00", "Error", "[SB2_ALMANAC] error: boom")])
        write(main + ".before-sb2", ["junk"])
        files = ld.rotated_logs(main)
        self.assertEqual([os.path.basename(f) for f in files], ["starbound.log", "starbound.log.1", "starbound.log.2"])
        ses = cr.session_times(files)
        self.assertEqual(ses[0]["start"], datetime.datetime(2027, 1, 1, 0, 47))
        self.assertEqual(ses[1]["start"], datetime.datetime(2026, 12, 31, 23, 18))
        self.assertEqual(ses[2]["end"], datetime.datetime(2026, 12, 31, 16, 27))

        st = status(cr.evaluate_files(files))                       # default: newest session only
        self.assertEqual((st["6"], st["18"]), ("PASS", "NOT RUN"))
        since = cr.parse_since("2026-12-31 20:00")
        st = status(cr.evaluate_files(files, since=since))
        self.assertEqual((st["6"], st["18"]), ("PASS", "PARTIAL"))   # warp step (arrival) missing
        st = status(cr.evaluate_files(files, use_all=True))
        self.assertEqual(st["6"], "FAIL")

    def test_parse_since(self):
        now = datetime.datetime(2027, 1, 1, 9, 0)
        self.assertIsNone(cr.parse_since("all", now))
        self.assertEqual(cr.parse_since("08:30", now), datetime.datetime(2027, 1, 1, 8, 30))
        self.assertEqual(cr.parse_since("23:00", now), datetime.datetime(2026, 12, 31, 23, 0))
        self.assertEqual(cr.parse_since("2026-12-30T10:00", now), datetime.datetime(2026, 12, 30, 10, 0))
        with self.assertRaises(ValueError):
            cr.parse_since("yesterday", now)

    def test_cli_text_and_json(self):
        log = os.path.join(self.tmp, "starbound.log")
        write(log, PASS_LOG)
        write(log + ".1", FAIL_LOG)
        out = os.path.join(self.tmp, "o")
        run = lambda *a: subprocess.run([sys.executable, "-I", os.path.join(HERE, "local_dev.py"), "results",  # noqa: E731
                                         "--log", log, "--out", out, *a], capture_output=True, text=True, encoding="utf-8")
        r = run()
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertRegex(r.stdout, r"\n18\s+PASS\s+Escort probes")
        self.assertIn("M0/M3 prototype tests:", r.stdout)
        self.assertTrue(os.path.exists(os.path.join(out, "m0_m3_results.md")))
        r = run("--json", "--since", "all", "--force")
        self.assertEqual(r.returncode, 0, r.stderr)
        data = json.loads(r.stdout)
        st = {b["id"]: b["status"] for b in data["checklist"]["blocks"]}
        self.assertEqual(st["18"], "FAIL")
        self.assertEqual(len(data["checklist"]["sessions"]), 2)
        self.assertIn("summary", data["m0_m3"])
        r = run("--since", "tomorrow")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("bad --since", r.stderr)


if __name__ == "__main__":
    unittest.main()
