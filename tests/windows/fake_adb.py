"""Fake adb for tests/windows/test-backup-phone.ps1.

One authorised phone whose internal storage is the directory $FAKE/sdcard and
whose installed APKs are under $FAKE/apps. Folder pulls skip files named
*flaky* or BADNAME* and then fail, as adb does when one file cannot be
written; single-file pulls of BADNAME* always fail (a name the host cannot
store).
"""
import os
import shutil
import sys

F = os.environ["FAKE"]
S = "/storage/emulated/0"
SD = os.path.join(F, "sdcard")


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
        for r in rel_files(p):
            if bad(r):
                failed = True
                continue
            os.makedirs(os.path.dirname(os.path.join(target, r)), exist_ok=True)
            shutil.copyfile(os.path.join(p, r), os.path.join(target, r))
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
    if argv[0] == "devices":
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
