#!/usr/bin/env python3
"""Test scripts/partitions.py against a fake adb and fastboot (tests/fakes).

Covers: no root (refused), backup via su and via a recovery, phone-side
checksums, a partition in use, a read cut short, userdata skipped, resuming,
verify, and restore's safety checks (critical partitions, damaged image,
other phone, locked bootloader, userdata, typed confirmation).
"""
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TOOL = os.path.join(ROOT, "scripts", "partitions.py")
FAKES = os.path.join(ROOT, "tests", "fakes")
passed = failed = 0


def check(name, cond, out=""):
    global passed, failed
    if cond:
        passed += 1
        print("ok   - " + name)
    else:
        failed += 1
        print("FAIL - " + name)
        if out:
            print("       " + out.replace("\n", "\n       "))


def tool(*args, env=None, stdin=""):
    e = dict(os.environ, **(env or {}))
    p = subprocess.run([sys.executable, TOOL] + list(args), input=stdin.encode(), env=e,
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    return p.returncode, p.stdout.decode("utf-8", "replace")


def sha(path):
    with open(path, "rb") as f:
        return hashlib.sha256(f.read()).hexdigest()


T = tempfile.mkdtemp(prefix="h3-partitions-test-")
try:
    P = os.path.join(T, "phone")
    os.makedirs(os.path.join(P, "by-name"))
    parts = {"boot_a": 3 << 20, "boot_b": 3 << 20, "system_a": 5 << 20, "persist": 65536,
             "modemst1": 4096, "metadata_inuse": 8192, "misc": 0, "userdata": 1 << 20,
             "sdz": 9 << 20}     # a whole disk holding persist and modemst1
    for n, size in parts.items():
        with open(os.path.join(P, "by-name", n), "wb") as f:
            f.write(os.urandom(size))
    os.environ.update({"FAKE": P, "H3_ADB": sys.executable, "H3_FASTBOOT": sys.executable,
                       "H3_ADB_PREFIX": os.path.join(FAKES, "partitions_adb.py"),
                       "H3_FASTBOOT_PREFIX": os.path.join(FAKES, "partitions_fastboot.py")})
    B = os.path.join(T, "backup")

    rc, out = tool("backup", B, env={"FAKE_ROOT": "none"})
    check("no root: refused with an explanation", rc == 2 and "needs root" in out
          and not os.path.exists(os.path.join(B, "boot_a.img")), out)

    rc, out = tool("backup", B, env={"FAKE_SHORT": "system_a"})
    man = json.load(open(os.path.join(B, "partitions.json")))
    st = {p["name"]: p for p in man["partitions"]}
    check("a read cut short is reported (exit 1)", rc == 1 and "NOT backed up: system_a" in out, out)
    check("no partial image left behind", not os.path.exists(os.path.join(B, "system_a.img"))
          and not os.path.exists(os.path.join(B, "system_a.img.part")))
    check("images identical to the phone's partitions", all(
        sha(os.path.join(B, n + ".img")) == sha(os.path.join(P, "by-name", n))
        for n in ("boot_a", "boot_b", "persist", "modemst1")))
    check("phone-side checksum recorded", st["boot_a"]["phone_sha256"] == st["boot_a"]["sha256"]
          and st["boot_a"]["status"] == "ok")
    check("a partition in use is flagged, not hidden", st["metadata_inuse"]["status"].startswith("changed")
          and "metadata_inuse" in out, out)
    check("userdata skipped by default", not os.path.exists(os.path.join(B, "userdata.img"))
          and st["userdata"]["status"].startswith("skipped"))
    check("empty partition skipped", st["misc"]["status"] == "skipped: empty")
    check("whole disk not copied, only its partition table", not os.path.exists(os.path.join(B, "sdz.img"))
          and st["sdz"]["status"].startswith("skipped: whole disk")
          and os.path.getsize(os.path.join(B, "gpt-sdz.bin")) == 24576)
    check("a partition whose number prefixes another (sdz1, sdz10) is not taken for a disk",
          st["persist"]["status"] == "ok" and not os.path.exists(os.path.join(B, "gpt-persist.bin")))
    check("phone details recorded", man["phone"]["serial"] == "SER123" and man["access"] == "su")

    rc, out = tool("backup", B)
    check("re-run reads only what is missing", rc == 0 and "1 to read" in out
          and sha(os.path.join(B, "system_a.img")) == sha(os.path.join(P, "by-name", "system_a")), out)
    sums = open(os.path.join(B, "SHA256SUMS")).read()
    check("SHA256SUMS lists every image", all("  %s.img" % n in sums for n in
                                              ("boot_a", "boot_b", "system_a", "persist", "modemst1")))

    B2 = os.path.join(T, "backup-recovery")
    rc, out = tool("backup", B2, "--only", "boot_a", "persist", env={"FAKE_ROOT": "recovery"})
    check("backup from a recovery (adb shell is root)", rc == 0 and "read as recovery" in out
          and sha(os.path.join(B2, "persist.img")) == sha(os.path.join(P, "by-name", "persist")), out)

    rc, out = tool("verify", B)
    check("verify: all intact", rc == 0 and "all images intact" in out, out)

    rc, out = tool("restore", B, "os", "--dry-run")
    check("restore os = OS partitions of both slots only", rc == 0 and "boot_a" in out and "boot_b" in out
          and "system_a" in out and "persist" not in out and "nothing written" in out, out)
    check("dry run wrote nothing", not os.path.exists(os.path.join(P, "flash.log")))

    rc, out = tool("restore", B, "persist", "--dry-run")
    check("critical partition needs --critical", rc == 2 and "--critical" in out, out)
    rc, out = tool("restore", B, "userdata", "--critical")
    check("userdata is never restored", rc == 2 and "never restored" in out, out)
    rc, out = tool("restore", B, "boot_a", env={"FAKE_FB_SERIAL": "OTHER9"})
    check("another phone is refused", rc == 2 and "not the one this backup is from" in out, out)
    rc, out = tool("restore", B, "boot_a", env={"FAKE_FB_LOCKED": "1"})
    check("locked bootloader is refused", rc == 2 and "locked" in out, out)
    rc, out = tool("restore", B, "boot_a", stdin="yes\n")
    check("wrong confirmation: nothing written", rc == 1 and not os.path.exists(os.path.join(P, "flash.log")), out)

    rc, out = tool("restore", B, "boot_a", "boot_b", stdin="restore\n")
    log = open(os.path.join(P, "flash.log")).read().split("\n") if os.path.exists(os.path.join(P, "flash.log")) else []
    check("restore writes the backed-up images", rc == 0 and log[:2] == [
        "boot_a " + sha(os.path.join(B, "boot_a.img")), "boot_b " + sha(os.path.join(B, "boot_b.img"))], out)

    rc, out = tool("restore", B, "persist", "--critical", stdin="restore\n")
    check("critical restore needs 'restore critical'", rc == 1 and "persist" not in open(
        os.path.join(P, "flash.log")).read(), out)
    rc, out = tool("restore", B, "persist", "--critical", stdin="restore critical\n")
    check("critical restore with both confirmations", rc == 0 and "persist " in open(
        os.path.join(P, "flash.log")).read(), out)

    with open(os.path.join(B, "boot_b.img"), "r+b") as f:
        f.write(b"\0\1\2")
    os.remove(os.path.join(P, "flash.log"))
    rc, out = tool("restore", B, "boot_b", stdin="restore\n")
    check("damaged image refused before anything is written", rc == 2 and "damaged" in out
          and not os.path.exists(os.path.join(P, "flash.log")), out)
    rc, out = tool("verify", B)
    check("verify finds the damaged image", rc == 1 and "BAD  boot_b" in out, out)

    rc, out = tool("list", B)
    check("list shows kinds", rc == 0 and "critical" in out and " os " in out, out)
finally:
    shutil.rmtree(T, ignore_errors=True)
print("partitions tests: %d passed, %d failed" % (passed, failed))
sys.exit(1 if failed else 0)
