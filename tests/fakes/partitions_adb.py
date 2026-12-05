"""Fake adb for tests/test-partitions.py.

One phone whose partitions are the files in $FAKE/by-name (block device
/dev/block/fake/<name>). FAKE_ROOT selects how root is reached: "su" (Magisk),
"recovery" (adb shell is already root) or "none". A partition whose name
contains "inuse" returns a different checksum every time, like a mounted
partition being written while it is read.
"""
import hashlib
import os
import re
import sys

F = os.environ["FAKE"]
ROOT = os.environ.get("FAKE_ROOT", "su")
BLK = "/dev/block/fake/"
PROPS = {"ro.product.model": "Fake Phone", "ro.product.device": "fakedev",
         "ro.serialno": "SER123", "ro.build.fingerprint": "Fake/fake:11/X/1:user/release-keys",
         "ro.boot.slot_suffix": "_a"}


def part(path):
    return os.path.join(F, "by-name", path[len(BLK):])


def root_cmd(cmd):
    """Run a command that needs root; returns an exit code."""
    if "blockdev --getsize64" in cmd:
        for n in sorted(os.listdir(os.path.join(F, "by-name"))):
            print("%s %s%s %d" % (n, BLK, n, os.path.getsize(os.path.join(F, "by-name", n))))
        return 0
    m = re.fullmatch(r"dd if=(\S+) bs=\d+ 2>/dev/null", cmd)
    if m:
        with open(part(m.group(1)), "rb") as f:
            data = f.read()
        if os.environ.get("FAKE_SHORT") and os.environ["FAKE_SHORT"] in m.group(1):
            data = data[: len(data) // 2]      # the phone went away mid-read
        sys.stdout.buffer.write(data)
        return 0
    m = re.fullmatch(r"sha256sum (\S+)", cmd)
    if m:
        with open(part(m.group(1)), "rb") as f:
            data = f.read()
        if "inuse" in m.group(1):
            data += os.urandom(8)
        print("%s  %s" % (hashlib.sha256(data).hexdigest(), m.group(1)))
        return 0
    sys.stderr.write("fake adb: unsupported root command: %s\n" % cmd)
    return 1


def shell(cmd):
    if cmd.startswith("getprop "):
        print(PROPS.get(cmd[8:], ""))
        return 0
    if cmd == "id":
        print("uid=0(root) gid=0(root)" if ROOT == "recovery" else "uid=2000(shell) gid=2000(shell)")
        return 0
    m = re.fullmatch(r"su -c '(.*)'", cmd, re.S) or re.fullmatch(r"su -c (id)", cmd)
    if m:
        if ROOT != "su":
            sys.stderr.write("/system/bin/sh: su: not found\n")
            return 127
        if m.group(1) == "id":
            print("uid=0(root) gid=0(root)")
            return 0
        return root_cmd(m.group(1))
    if ROOT == "recovery":
        return root_cmd(cmd)
    if "/dev/block" in cmd:
        sys.stderr.write("Permission denied\n")
        return 1
    sys.stderr.write("fake adb: unsupported shell command: %s\n" % cmd)
    return 1


def main(argv):
    if argv[0] == "devices":
        state = "recovery" if ROOT == "recovery" else "device"
        print("List of devices attached\nSER123\t%s\n" % state)
        return 0
    if argv[0] in ("shell", "exec-out"):
        return shell(" ".join(argv[1:]))
    sys.stderr.write("fake adb: unsupported " + " ".join(argv) + "\n")
    return 1


if __name__ == "__main__":
    sys.stdout.flush()
    sys.exit(main(sys.argv[1:]))
