#!/usr/bin/env python3
"""Tests for `local_dev.py results` on synthetic starbound.log fixtures (no game needed).

Run: python tools/test_collect_results.py
"""
import json
import os
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import local_dev as ld  # noqa: E402

TS = "[12:00:00.000] [Info] "


def info(msg):
    return TS + msg


PROBE_PREFIX = "[SB2_TEST_Q1] LOGTRUNC_PROBE: "


def q1_pass_lines(probe_len=10240, sweep_fail_from=None, with_marker=True):
    """Complete Q1 run; sweep_fail_from = KB size from which writes fail (None = all pass)."""
    out = [info("[SB2_TEST_Q1] world.setProperty size sweep"), info("[SB2_TEST_Q1] World type: terrestrial")]
    for kb in ld.Q1_SWEEP_SIZES:
        if sweep_fail_from is not None and kb >= sweep_fail_from:
            out.append(info("[SB2_TEST_Q1] %4d KB -> write: FAIL (pcall err: too big) | read: N/A | integrity: N/A" % kb))
        else:
            out.append(info("[SB2_TEST_Q1] %4d KB -> write: OK | read: OK | integrity: PASS" % kb))
    out += [info("[SB2_TEST_Q1] LIMIT DETECTED: All sizes passed."),
            info("[SB2_TEST_Q1] NIL_BEHAVIOR: delete OK (key removed)"),
            info(PROBE_PREFIX + "A" * (probe_len - len(PROBE_PREFIX)))]
    if with_marker:
        out.append(info("[SB2_TEST_Q1] LOGTRUNC_PROBE: end-marker (user must verify previous line in log file)"))
    out += [info("[SB2_TEST_Q1] LOGTRUNC_PROBE: expected line length (with prefix) = 10240"),
            info("[SB2_TEST_Q1] runSizeTest COMPLETE. Check starbound.log for results.")]
    return out


XW_PASS = [
    info("[SB2_TEST_Q1_XW] Step 1 DONE. Marker 'world_A_value' written."),
    info("[SB2_TEST_Q1_XW] Step 2 value on world B: nil"),
    info("[SB2_TEST_Q1_XW] PRELIMINARY: nil on world B -> per-world scope (Step 3+4 will confirm)"),
    info("[SB2_TEST_Q1_XW] Step 3 DONE. Marker 'world_B_value' written on world B."),
    info("[SB2_TEST_Q1_XW] Step 4 value on world A: world_A_value"),
    info("[SB2_TEST_Q1_XW] WORLD_PROPERTY_SCOPE: per-world"),
]

Q2_PASS = [
    info("[SB2_TEST_Q2] Q2 Atomic Write Methods – full test run"),
    info("[SB2_TEST_Q2] ASSETJSON_WRITE.setJson: error:nil"),
    info("[SB2_TEST_Q2] ASSETJSON_WRITE: unavailable"),
    info("[SB2_TEST_Q2] IO_SANDBOX: io table is nil (fully blocked)"),
    info("[SB2_TEST_Q2] CHUNKED_WSP: round-trip PASS, chunk_size=25KB"),
    info("[SB2_TEST_Q2]  (a) root.assetJson write : see log above"),
    info("[SB2_TEST_Q2] RECOMMENDATION: io.* is blocked."),
    info("[SB2_TEST_Q2] runAll COMPLETE. Check starbound.log for full results."),
]
Q2_RELOAD = [
    info("[SB2_TEST_Q2] checkChunksAfterReload: verifying partial persistence after simulated crash"),
    info("[SB2_TEST_Q2] CHUNK_RELOAD: CONFIRMED partial persistence – chunk1 has new value, chunk2 has old value"),
    info("[SB2_TEST_Q2] checkChunksAfterReload COMPLETE."),
]
CLEANUP = [info("[SB2_TERMINAL] button8: cleanup done. cleaned=13 failed=0")]
Q3 = [info("[SB2_TEST_Q3] dynamic shop init, open_count = 0")]
for _n, _core, _water in ((1, 33, 6), (2, 36, 6), (3, 39, 7)):
    Q3 += [info("[SB2_TEST_Q3] open #%d: liquidwater base=5 -> price=%d" % (_n, _water)),
           info("[SB2_TEST_Q3] open #%d: corefragment base=30 -> price=%d" % (_n, _core))]
M3 = [info("[SB2_MARKET] demo state seeded for station1 (3 items)")]


def write_log(path, lines):
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write("[11:59:59.000] [Info] Starbound start\n" + "\n".join(lines) + "\n")


def analyze(lines, tmp, name="starbound.log"):
    p = os.path.join(tmp, name)
    write_log(p, lines)
    recs, sources = ld.load_log_records(ld.rotated_logs(p))
    return ld.analyze_records(recs, sources)


def steps_by_id(rep):
    return {s["id"]: s for g in rep["groups"] for s in g["steps"]}


class ResultsTest(unittest.TestCase):
    def setUp(self):
        self._td = tempfile.TemporaryDirectory()
        self.tmp = self._td.name

    def tearDown(self):
        self._td.cleanup()

    def test_all_pass(self):
        rep = analyze(q1_pass_lines() + XW_PASS + Q2_PASS + Q2_RELOAD + CLEANUP + Q3 + M3, self.tmp)
        st = steps_by_id(rep)
        for sid in ("q1.sweep", "q1.nil_behavior", "q1.logtrunc", "q1xw.step1", "q1xw.step2", "q1xw.step3", "q1xw.step4",
                    "q1xw.scope", "q2.assetjson", "q2.io", "q2.chunked", "q2.summary", "q2.reload", "cleanup.q12",
                    "q3.dynamic_log", "m3.seed_demo", "m3.terminal_errors", "m3.i18n"):
            self.assertEqual(st[sid]["status"], "PASS", "%s: %s" % (sid, st[sid]["finding"]))
        self.assertEqual(rep["errors"], [])
        self.assertIn("bez limitu", st["q1.sweep"]["finding"])
        # visual steps are never auto-passed
        for sid in ("q3.visual_prices", "q3.visual_tooltip", "q3.npc_hook", "m3.font", "m3.ui"):
            self.assertEqual(st[sid]["status"], "NEEDS REVIEW")
        self.assertEqual(rep["schema_version"], 1)

    def test_limit_between_values(self):
        st = steps_by_id(analyze(q1_pass_lines(sweep_fail_from=50), self.tmp))
        self.assertEqual(st["q1.sweep"]["status"], "PASS")
        self.assertIn("medzi 10 KB", st["q1.sweep"]["finding"])
        self.assertIn("< 50 KB", st["q1.sweep"]["finding"])

    def test_fail_cases(self):
        lines = q1_pass_lines(probe_len=4000)           # log truncated the probe line
        lines = [l for l in lines if "5120 KB" not in l]   # missing sweep row
        lines += ["[12:00:00.500] [Info] [SB2_TEST_Q2] Q2 Atomic Write Methods - full test run",
                  "[12:00:01.000] [Info] [SB2_TEST_Q2] CHUNKED_WSP: round-trip FAIL (content mismatch), chunk_size=25KB",
                  "[12:00:02.000] [Info] [SB2_MARKET] demo state seeded for st (5 items)",
                  "[12:00:03.000] [Info] [SB2_I18N] missing translation key 'x' (sk)",
                  "[12:00:04.000] [Info] [SB2_TERMINAL] button8: cleanup done. cleaned=10 failed=3",
                  "[12:00:05.000] [Info] [SB2_TEST_Q1_XW] Step 3 FAILED: boom"]
        rep = analyze(lines, self.tmp)
        st = steps_by_id(rep)
        self.assertEqual(st["q1.sweep"]["status"], "FAIL")
        self.assertEqual(st["q1.logtrunc"]["status"], "FAIL")
        self.assertIn("skrátený", st["q1.logtrunc"]["finding"])
        self.assertEqual(st["q2.chunked"]["status"], "FAIL")
        self.assertEqual(st["m3.seed_demo"]["status"], "FAIL")
        self.assertEqual(st["m3.i18n"]["status"], "FAIL")
        self.assertEqual(st["cleanup.q12"]["status"], "FAIL")
        self.assertEqual(st["q1xw.step3"]["status"], "FAIL")
        # long probe line is shortened in the excerpt but its real length is kept
        probe = [x for x in st["q1.logtrunc"]["lines"] if "LOGTRUNC_PROBE: A" in x["text"]][0]
        self.assertLess(len(probe["text"]), 400)
        self.assertGreater(probe["length"], 3000)

    def test_not_run_and_review(self):
        rep = analyze(Q3 + [info("[SB2_TEST_Q1_XW] Step 1 DONE. Marker 'world_A_value' written.")], self.tmp)
        st = steps_by_id(rep)
        for sid in ("q1.sweep", "q1.nil_behavior", "q1.logtrunc", "q2.io", "q2.summary", "q2.reload", "cleanup.q12",
                    "m3.seed_demo", "m3.terminal_errors", "m3.i18n", "q1xw.step2"):
            self.assertEqual(st[sid]["status"], "NOT RUN", sid)
        self.assertEqual(st["q1xw.scope"]["status"], "NEEDS REVIEW")   # step 4 never ran
        self.assertEqual(st["q3.dynamic_log"]["status"], "PASS")

    def test_inconsistent_scope_needs_review(self):
        lines = [l for l in XW_PASS if "PRELIMINARY" not in l] + \
                [info("[SB2_TEST_Q1_XW] PRELIMINARY: value visible -> possibly universe-scope")]
        st = steps_by_id(analyze(lines, self.tmp))
        self.assertEqual(st["q1xw.scope"]["status"], "NEEDS REVIEW")
        st = steps_by_id(analyze(XW_PASS[:-1] + [info("[SB2_TEST_Q1_XW] WORLD_PROPERTY_SCOPE: undefined (nil)")], self.tmp))
        self.assertEqual(st["q1xw.scope"]["status"], "NEEDS REVIEW")

    def test_q3_prices_not_rising_fails(self):
        lines = [info("[SB2_TEST_Q3] open #1: corefragment base=30 -> price=33"),
                 info("[SB2_TEST_Q3] open #2: corefragment base=30 -> price=33")]
        self.assertEqual(steps_by_id(analyze(lines, self.tmp))["q3.dynamic_log"]["status"], "FAIL")

    def test_error_lines(self):
        lines = M3 + [
            "[12:00:10.000] [Error] Exception while invoking lua function 'init' of /objects/sb2_market/sb2_market.lua",
            "    stack traceback: foo",
            "    [C]: in ?",
            "[12:00:11.000] [Error] Failed to find callback button9",
            "[12:00:12.000] [Error] [SB2] FATAL: missing hard dependency: FrackinUniverse",
            "[12:00:13.000] [Error] Unrelated vanilla problem in /monsters/foo.monstertype",
            "[12:00:14.000] [Info] sb2_something that is only info",
        ]
        rep = analyze(lines, self.tmp)
        cats = sorted(e["category"] for e in rep["errors"])
        self.assertEqual(cats, ["fu_dependency", "missing_callback", "sb2_error"])
        first = [e for e in rep["errors"] if e["category"] == "sb2_error"][0]
        self.assertEqual(len(first["context"]), 2)
        self.assertEqual(steps_by_id(rep)["m3.terminal_errors"]["status"], "FAIL")
        self.assertIn("FAIL | 3 riadkov", ld.render_markdown(rep))

    def test_rotated_logs_chronological(self):
        main = os.path.join(self.tmp, "starbound.log")
        write_log(main, Q2_RELOAD)
        write_log(main + ".1", Q2_PASS)
        write_log(main + ".before-sb2", ["nope"])
        files = ld.rotated_logs(main)
        self.assertEqual([os.path.basename(f) for f in files], ["starbound.log", "starbound.log.1"])
        recs, sources = ld.load_log_records(files)
        self.assertEqual([s["path"] for s in sources], [files[1], files[0]])   # oldest first
        st = steps_by_id(ld.analyze_records(recs, sources))
        self.assertEqual(st["q2.summary"]["status"], "PASS")
        self.assertEqual(st["q2.reload"]["status"], "PASS")

    def test_write_never_overwrites_silently(self):
        import datetime
        rep = analyze(Q3, self.tmp)
        out = os.path.join(self.tmp, "res")
        md1, js1 = ld.write_results(rep, out)
        self.assertEqual(os.path.basename(md1), "m0_m3_results.md")
        with open(js1, encoding="utf-8") as f:
            self.assertEqual(json.load(f)["schema_version"], 1)
        md2, js2 = ld.write_results(rep, out, now=datetime.datetime(2026, 12, 12, 10, 30, 0))
        self.assertEqual(os.path.basename(md2), "m0_m3_results_20261212-103000.md")
        self.assertTrue(os.path.exists(md1) and os.path.exists(js1))
        md3, _ = ld.write_results(rep, out, force=True)
        self.assertEqual(md3, md1)

    def _run(self, *args):
        return subprocess.run([sys.executable, "-I", os.path.join(HERE, "local_dev.py"), *args],
                              capture_output=True, text=True, encoding="utf-8")

    def test_cli_loud_failures(self):
        r = self._run("results", "--log", os.path.join(self.tmp, "missing.log"), "--out", self.tmp)
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("Log not found", r.stderr)
        empty = os.path.join(self.tmp, "empty.log")
        write_log(empty, ["[12:00:00.000] [Info] nothing about our mods", "[12:00:01.000] [Error] vanilla error"])
        r = self._run("results", "--log", empty, "--out", os.path.join(self.tmp, "o"))
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("No SB2 lines", r.stderr)
        self.assertFalse(os.path.exists(os.path.join(self.tmp, "o", "m0_m3_results.md")))

    def test_cli_end_to_end(self):
        log = os.path.join(self.tmp, "starbound.log")
        write_log(log, q1_pass_lines() + XW_PASS + Q3 + M3)
        out = os.path.join(self.tmp, "o")
        r = self._run("results", "--log", log, "--out", out)
        self.assertEqual(r.returncode, 0, r.stderr)
        with open(os.path.join(out, "m0_m3_results.md"), encoding="utf-8") as f:
            md = f.read()
        self.assertIn("## Q1: size sweep world.setProperty", md)
        self.assertIn("Kritérium:", md)
        r2 = self._run("results", "--log", log, "--out", out)      # second run: suffix, not overwrite
        self.assertEqual(r2.returncode, 0, r2.stderr)
        self.assertEqual(len([n for n in os.listdir(out) if n.endswith(".json")]), 2)

    def test_q1d_osb_mod_storage(self):
        tag = "[SB2_TEST_Q1D] "
        full = [info(tag + m) for m in [
            "AVAILABLE: yes", "STAGE 0 on world world_a", "WRITE: PASS (marker world=world_a)",
            "1024 KB -> write: OK | read: OK | integrity: PASS",
            "4200 KB -> write: FAIL (would exceed) | read: N/A | integrity: N/A",
            "LIMIT: between 4090 KB and 4200 KB (last ok 4090 KB, first fail 4200 KB)",
            "AVAILABLE: yes", "SCOPE: SHARED (marker from world world_a read on world world_b)",
            "AVAILABLE: yes", "RESTART_DETECTED: yes",
            "RELOAD: CONFIRMED (marker present, 1 MB value intact)", "CLEANUP: removed=4 failed=0"]]
        st = steps_by_id(analyze(full, self.tmp))
        for sid in ("q1d.available", "q1d.write", "q1d.limit", "q1d.scope", "q1d.reload", "q1d.cleanup"):
            self.assertEqual(st[sid]["status"], "PASS", "%s: %s" % (sid, st[sid]["finding"]))
        self.assertIn("4090", st["q1d.limit"]["finding"])

        st = steps_by_id(analyze([info(tag + "AVAILABLE: no (vanilla engine, root.setModStorage missing)")], self.tmp))
        self.assertEqual(st["q1d.available"]["status"], "NEEDS REVIEW")
        self.assertNotIn("q1d.scope", st)

        st = steps_by_id(analyze([info(tag + m) for m in [
            "AVAILABLE: yes", "WRITE: PASS", "LIMIT: between 100 KB and 512 KB (last ok 100 KB, first fail 512 KB)",
            "SCOPE: NOT_SHARED (marker missing on world world_b)", "RESTART_DETECTED: probably not",
            "RELOAD: CONFIRMED (marker present, 1 MB value intact)"]], self.tmp))
        self.assertEqual(st["q1d.limit"]["status"], "FAIL")
        self.assertEqual(st["q1d.scope"]["status"], "FAIL")
        self.assertEqual(st["q1d.reload"]["status"], "NEEDS REVIEW")
        self.assertEqual(st["q1d.cleanup"]["status"], "NOT RUN")

        st = steps_by_id(analyze([info(tag + "AVAILABLE: yes"), info(tag + "RELOAD: LOST (marker missing, 1 MB value missing or changed)")], self.tmp))
        self.assertEqual(st["q1d.reload"]["status"], "FAIL")

if __name__ == "__main__":
    unittest.main(verbosity=2)
