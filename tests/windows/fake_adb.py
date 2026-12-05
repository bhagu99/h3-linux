"""Fake adb for tests/windows/test-backup-phone.ps1.

One authorised phone whose internal storage is the directory $FAKE/sdcard and
whose installed APKs are under $FAKE/apps. Folder pulls skip files named
*flaky* or BADNAME* and then fail, as adb does when one file cannot be
written; single-file pulls of BADNAME* always fail (a name the host cannot
store).

Disconnect simulation: with FAKE_DROP_ON=<folder> and FAKE_STATE=<file>, the
first pull of that folder copies one file and then the phone "goes away" for
three adb calls (get-state reports no device, everything else fails), as when
the screen locks or the cable is knocked.
"""
import os
import shutil
import sys

F = os.environ["FAKE"]
S = "/storage/emulated/0"
SD = os.path.join(F, "sdcard")
STATE = os.environ.get("FAKE_STATE", "")
GONE = "adb: error: no devices/emulators found\n"


def offline():
    """True (and one step closer to reconnecting) while the phone is away."""
    if not STATE or not os.path.exists(STATE):
        return False
    with open(STATE) as f:
        n = int(f.read().strip() or 0)
    if n <= 0:
        return False
    with open(STATE, "w") as f:
        f.write(str(n - 1))
    return True


def rel_files(root):
    for d, _, files in os.walk(root):
        for n in files:
            yield os.path.relpath(os.path.join(d, n), root).replace(os.sep, "/")


def bad(name):
    return "flaky" in name or os.path.basename(name).startswith("BADNAME")


def shell(cmd):
    fixed = {
        "getprop ro.product.model": "Fake Phone",
        "getprop ro.build.version.release": "11",
        "getprop": "[ro.product.model]: [Fake Phone]",
        "pm list packages -3 -f": "package:/data/app/com.example-1/base.apk=com.example",
        "pm list packages -3": "package:com.example",
        "pm path com.example": "package:/data/app/com.example-1/base.apk\n"
                               "package:/data/app/com.example-1/split_config.arm64_v8a.apk",
    }
    if cmd in fixed:
        print(fixed[cmd])
    elif cmd.startswith("find %s/ -type f" % S):
        for r in sorted(rel_files(SD)):
            print("%d %s/%s" % (os.path.getsize(os.path.join(SD, r)), S, r))
    elif cmd == "ls -A1 %s/" % S:
        for n in sorted(os.listdir(SD)):
            print(n)
    else:
        sys.exit("fake adb: unsupported shell command: " + cmd)


def pull(args):
    if args[0] == "-a":
        args = args[1:]
    src, dst = args
    if src.startswith("/data/app/"):
        shutil.copyfile(os.path.join(F, "apps", src[len("/data/app/"):]), dst)
        return 0
    p = os.path.join(SD, src[len(S) + 1:])
    if os.path.isdir(p):
        target = os.path.join(dst, os.path.basename(p))
        failed = False
        drop = (os.environ.get("FAKE_DROP_ON") == os.path.basename(p)
                and STATE and not os.path.exists(STATE))
        for r in sorted(rel_files(p)):
            if bad(r):
                failed = True
                continue
            os.makedirs(os.path.dirname(os.path.join(target, r)), exist_ok=True)
            shutil.copyfile(os.path.join(p, r), os.path.join(target, r))
            if drop:
                with open(STATE, "w") as f:
                    f.write("3")
                sys.stderr.write(GONE)
                return 1
        if failed:
            sys.stderr.write("adb: error: failed to copy\n")
            return 1
        return 0
    if os.path.basename(p).startswith("BADNAME"):
        sys.stderr.write("adb: error: cannot create file\n")
        return 1
    shutil.copyfile(p, dst)
    return 0


def main(argv):
    if offline():
        sys.stderr.write(GONE)
        return 1
    if argv[0] == "get-state":
        print("device")
    elif argv[0] == "devices":
        print("List of devices attached\nFAKE123\tdevice\n")
    elif argv[0] == "get-serialno":
        print("FAKE123")
    elif argv[0] == "shell":
        shell(" ".join(argv[1:]))
    elif argv[0] == "pull":
        return pull(argv[1:])
    else:
        sys.exit("fake adb: unsupported " + " ".join(argv))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
