#!/usr/bin/env python3
"""Headless smoke test: start the fork's dedicated server with our mods + Workshop mods, read its log.

Catches what unit tests cannot: asset/patch load errors, onLoad (Czech) failures, Lua errors in
universe scripts (economy host, /sb2 commands), mod storage problems at startup. It does NOT open
worlds (no client), so object/merchant scripts are not exercised.

Uses its own storage and log folder (never the player's save). Refuses to run while starbound.exe
or starbound_server.exe is running.

  python tools/smoke_server.py [--engine C:/Users/rasti/sb2_engine] [--seconds 240] [--keep]

Exit code 0 = no sb2 errors, 1 = sb2 errors found, 2 = could not run.
Foreign errors (other mods, FU, vanilla) are listed separately and do not fail the run.
"""
import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time

WORKSHOP = "C:/Program Files (x86)/Steam/steamapps/workshop/content/211820"
READY = re.compile(r"SB2_UNIVERSE\] running|Shutting down|Fatal")
OURS = re.compile(r"sb2|SB2|starbound-2\.0", re.I)
# expected without a client: nobody answers the migration question, the server creates a new universe
EXPECTED = re.compile(r"no migration decision in time")
INFO = re.compile(r"\[SB2[A-Z_]*\]")


def running(name):
    try:
        out = subprocess.run(["tasklist", "/FI", "IMAGENAME eq " + name], capture_output=True, text=True).stdout
    except OSError:
        return False
    return name.lower() in out.lower()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--engine", default="C:/Users/rasti/sb2_engine")
    ap.add_argument("--seconds", type=int, default=240)
    ap.add_argument("--keep", action="store_true", help="keep the temp storage/log folder")
    a = ap.parse_args()

    if running("starbound.exe") or running("starbound_server.exe"):
        print("smoke: the game or a server is running, not starting a second one")
        return 2
    exe = os.path.join(a.engine, "win", "starbound_server.exe")
    if not os.path.isfile(exe):
        print("smoke: missing " + exe)
        return 2

    tmp = tempfile.mkdtemp(prefix="sb2_smoke_")
    dirs = [a.engine + "/assets/", a.engine + "/mods/"]
    if os.path.isdir(WORKSHOP):
        dirs += [WORKSHOP + "/" + d + "/" for d in sorted(os.listdir(WORKSHOP))]
    if os.path.isdir(a.engine + "/assets/user"):
        dirs.append(a.engine + "/assets/user/")
    cfg = os.path.join(tmp, "sbinit.config")
    import json
    with open(cfg, "w", encoding="utf-8") as fh:
        json.dump({"assetDirectories": dirs, "storageDirectory": tmp.replace("\\", "/") + "/storage/",
                   "logDirectory": tmp.replace("\\", "/") + "/logs/"}, fh, indent=1)
    log = os.path.join(tmp, "logs", "starbound_server.log")

    proc = subprocess.Popen([exe, "-bootconfig", cfg], cwd=os.path.dirname(exe),
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    deadline = time.time() + a.seconds
    ready_at = None
    try:
        while time.time() < deadline and proc.poll() is None:
            time.sleep(3)
            if os.path.isfile(log):
                with open(log, encoding="utf-8", errors="replace") as fh:
                    if READY.search(fh.read()):
                        ready_at = ready_at or time.time()
            if ready_at and time.time() - ready_at > 15:
                break
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait()

    if not os.path.isfile(log):
        print("smoke: server wrote no log (" + tmp + ")")
        return 2
    with open(log, encoding="utf-8", errors="replace") as fh:
        lines = fh.read().splitlines()

    ours, foreign = [], []
    for ln in lines:
        if "[Error]" not in ln and not ("[Warn]" in ln and OURS.search(ln)):
            continue
        if EXPECTED.search(ln):
            continue
        (ours if OURS.search(ln) and "Detected asset source" not in ln else foreign).append(ln[:240])
    info = [ln[:200] for ln in lines if INFO.search(ln)]

    print("smoke: ready" if ready_at else "smoke: NOT ready within %d s" % a.seconds)
    print("-- sb2 info --")
    for ln in info:
        print("  " + ln)
    print("-- sb2 errors/warnings: %d --" % len(ours))
    for ln in ours:
        print("  " + ln)
    print("-- foreign errors (other mods / FU / vanilla, not failing): %d --" % len(foreign))
    for ln in foreign[:12]:
        print("  " + ln)
    if a.keep:
        print("log kept in " + tmp)
    else:
        shutil.rmtree(tmp, ignore_errors=True)
    return 1 if (ours or not ready_at) else 0


if __name__ == "__main__":
    sys.exit(main())
