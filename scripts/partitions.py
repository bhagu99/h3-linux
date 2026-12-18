#!/usr/bin/env python3
"""Back up every partition of an Android phone to .img files, check them, and
write chosen ones back with fastboot if something goes wrong later.

  partitions.py backup  [folder] [--include-userdata] [--only NAME ...]
  partitions.py verify  [folder]
  partitions.py list    [folder]
  partitions.py restore [folder] NAME ... | os  [--critical] [--dry-run]

backup   Reads each partition with dd over adb (read-only: nothing on the
         phone is written) into <folder>/<name>.img, and records its size and
         SHA-256 (also computed on the phone, to prove the copy is exact) in
         partitions.json and SHA256SUMS. Re-running continues where it
         stopped. Needs root on the phone: Magisk (accept its prompt), or a
         recovery such as TWRP booted with `fastboot boot` (nothing is
         installed). userdata is skipped unless --include-userdata: it is the
         size of the phone's storage, it is encrypted, and it cannot be used
         after a bootloader unlock wipes the keys.
restore  Writes images back with `fastboot flash` (phone in fastboot mode,
         bootloader unlocked). Name partitions, or `os` for the operating
         system partitions (boot, dtbo, vbmeta, system, vendor, ...) of both
         slots. Partitions holding device-unique data or boot firmware
         (persist, modem, EFS, xbl, abl, ...) need --critical and a second
         confirmation. Each image is checked against its SHA-256 first; the
         phone must have the serial number recorded in the backup. userdata
         is never restored. --dry-run shows what would be written.

The folder defaults to the newest backup/partitions-* in this repository (a
new one for backup). Images are raw partition images (.img), the format
fastboot flashes; .iso is a CD/DVD format and does not apply here.
"""
import argparse
import datetime
import glob
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MANIFEST = "partitions.json"
CHUNK = 1 << 20
# Restored without --critical: the operating system, rebuilt by any OTA.
OS_PARTS = {"boot", "init_boot", "vendor_boot", "dtbo", "vbmeta", "vbmeta_system",
            "vbmeta_vendor", "system", "system_ext", "product", "vendor", "odm",
            "recovery"}
NEVER = {"userdata"}
# Root shell commands. No single quotes: they are wrapped in su -c '...'.
LIST_CMD = ('for d in /dev/block/by-name /dev/block/bootdevice/by-name /dev/block/platform/*/by-name; do '
            'if [ -d "$d" ]; then for f in "$d"/*; do b=$(readlink -f "$f"); '
            'echo "${f##*/} $b $(blockdev --getsize64 "$b")"; done; break; fi; done')


def say(m):
    print("[h3] " + m, file=sys.stderr, flush=True)


def warn(m):
    print("[h3] WARNING: " + m, file=sys.stderr, flush=True)


def die(m, code=2):
    print("[h3] ERROR: " + m, file=sys.stderr, flush=True)
    sys.exit(code)


def mib(n):
    return "{:,.0f} MiB".format(n / 1048576)


def base(name):
    return re.sub(r"_[ab]$", "", name)


# --- adb / fastboot -----------------------------------------------------------
def tool(name):
    """Command prefix for adb or fastboot. H3_ADB / H3_FASTBOOT (+ _PREFIX)
    override it (tests); then PATH; then the copy backup-phone.cmd downloads."""
    key = "H3_" + name.upper()
    if os.environ.get(key):
        pre = os.environ.get(key + "_PREFIX")
        return [os.environ[key]] + ([pre] if pre else [])
    found = shutil.which(name)
    if found:
        return [found]
    local = os.path.join(os.environ.get("LOCALAPPDATA", ""), "H3Linux", "platform-tools", name + ".exe")
    if os.name == "nt" and os.path.exists(local):
        return [local]
    die("%s not found. Install Android SDK Platform-Tools and add it to PATH (on Windows, "
        "scripts\\windows\\backup-phone.cmd offers to download it)." % name)


def run(cmd, stdin=subprocess.DEVNULL):
    p = subprocess.run(cmd, stdin=stdin, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    dec = lambda b: b.decode("utf-8", "replace").replace("\r", "")
    return p.returncode, dec(p.stdout), dec(p.stderr)


class Phone:
    def __init__(self):
        self.adb = tool("adb")
        _, out, _ = run(self.adb + ["devices"])
        devs = [l.split() for l in out.splitlines()[1:] if len(l.split()) >= 2]
        if not devs:
            die("no phone over adb: connect the cable, turn on USB debugging (Android) or boot a recovery with adb")
        if len(devs) > 1:
            die("more than one device connected: " + ", ".join(d[0] for d in devs))
        self.serial, state = devs[0][0], devs[0][1]
        if state == "unauthorized":
            die('the phone has not authorised this computer: unlock it and accept "Allow USB debugging?"')
        if state not in ("device", "recovery"):
            die("phone state is '%s'; it must be running Android or a recovery with adb" % state)
        self.state = state
        if "uid=0(" in self.shell("id"):
            self.wrap, self.access = (lambda c: c), ("recovery" if state == "recovery" else "adb root")
        elif "uid=0(" in self.shell("su -c id"):
            self.wrap, self.access = (lambda c: "su -c '%s'" % c), "su"
        else:
            die("reading partitions needs root, and this phone has none.\n"
                "  Without root, Android only lets apps and adb read files, not partitions.\n"
                "  Ways to get it (each needs an unlocked bootloader; unlocking erases user data,\n"
                "  so copy your files with backup-phone first. The partitions below are not\n"
                "  erased by the unlock, so they can still be saved afterwards):\n"
                "   - boot a recovery that has adb (e.g. TWRP for your exact model) without\n"
                "     installing it:  fastboot boot <recovery.img>, then run this again;\n"
                "   - or root Android with Magisk, run this again and accept the Magisk prompt.")

    def shell(self, cmd):
        return run(self.adb + ["shell", cmd])[1]

    def root(self, cmd):
        return run(self.adb + ["shell", self.wrap(cmd)])

    def prop(self, name):
        return self.shell("getprop " + name).strip()

    def partitions(self):
        code, out, err = self.root(LIST_CMD)
        parts = []
        for line in out.splitlines():
            f = line.split()
            if len(f) == 3 and f[2].isdigit():
                parts.append({"name": f[0], "block": f[1], "size": int(f[2])})
        if not parts:
            die("could not list the partitions (/dev/block/.../by-name): " + (err.strip() or "no output"))
        return sorted(parts, key=lambda p: p["name"])

    def head(self, block, nbytes):
        """First bytes of a block device (its partition table)."""
        cmd = self.adb + ["exec-out", self.wrap("dd if=%s bs=4096 count=%d 2>/dev/null" % (block, nbytes // 4096))]
        return subprocess.run(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL).stdout

    def phone_sha256(self, block):
        code, out, _ = self.root("sha256sum " + block)
        m = re.match(r"([0-9a-f]{64})\s", out)
        return m.group(1) if code == 0 and m else None

    def dump(self, part, path):
        """Stream the partition into path; returns (bytes, sha256)."""
        h = hashlib.sha256()
        n = 0
        cmd = self.adb + ["exec-out", self.wrap("dd if=%s bs=4194304 2>/dev/null" % part["block"])]
        with tempfile.TemporaryFile() as errf, open(path, "wb") as f:
            p = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=errf)
            last = 0
            while True:
                b = p.stdout.read(CHUNK)
                if not b:
                    break
                f.write(b)
                h.update(b)
                n += len(b)
                if part["size"] > 256 * CHUNK and n - last >= 128 * CHUNK:
                    last = n
                    print("\r      %3d%%  %s of %s" % (100 * n // part["size"], mib(n), mib(part["size"])),
                          end="", file=sys.stderr, flush=True)
            p.wait()
            if last:
                print("\r" + " " * 50 + "\r", end="", file=sys.stderr, flush=True)
        return n, h.hexdigest()


# --- backup folder ------------------------------------------------------------
def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for b in iter(lambda: f.read(CHUNK), b""):
            h.update(b)
    return h.hexdigest()


def latest_folder():
    found = sorted(glob.glob(os.path.join(ROOT, "backup", "partitions-*")), key=os.path.getmtime)
    if not found:
        die("no partition backup found in %s; give the folder" % os.path.join(ROOT, "backup"))
    return found[-1]


def load(folder):
    path = os.path.join(folder, MANIFEST)
    if not os.path.exists(path):
        die("%s has no %s: not a partition backup" % (folder, MANIFEST))
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def save(folder, man):
    tmp = os.path.join(folder, MANIFEST + ".tmp")
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(man, f, indent=1)
        f.write("\n")
    os.replace(tmp, os.path.join(folder, MANIFEST))
    with open(os.path.join(folder, "SHA256SUMS"), "w", encoding="utf-8", newline="\n") as f:
        for p in man["partitions"]:
            if p.get("sha256"):
                f.write("%s  %s.img\n" % (p["sha256"], p["name"]))


def cmd_backup(a):
    ph = Phone()
    phone = {"model": ph.prop("ro.product.model"), "device": ph.prop("ro.product.device"),
             "serial": ph.prop("ro.serialno") or ph.serial, "adb_serial": ph.serial,
             "fingerprint": ph.prop("ro.build.fingerprint"), "slot": ph.prop("ro.boot.slot_suffix")}
    say("phone: %s (%s), serial %s, read as %s" % (phone["model"], phone["device"], phone["serial"], ph.access))
    folder = a.folder
    if not folder:
        safe = re.sub(r"[^A-Za-z0-9]", "-", phone["model"] or "android")
        folder = os.path.join(ROOT, "backup", "partitions-%s-%s-%s" % (
            safe, phone["serial"], datetime.date.today().strftime("%Y%m%d")))
    os.makedirs(folder, exist_ok=True)
    folder = os.path.abspath(folder)
    old = {}
    if os.path.exists(os.path.join(folder, MANIFEST)):
        man = load(folder)
        if man["phone"]["serial"] != phone["serial"]:
            die("%s holds a backup of another phone (serial %s)" % (folder, man["phone"]["serial"]))
        old = {p["name"]: p for p in man["partitions"]}
    say("backup folder: " + folder)

    parts = ph.partitions()
    if a.only:
        unknown = set(a.only) - {p["name"] for p in parts}
        if unknown:
            die("no such partition on the phone: " + ", ".join(sorted(unknown)))
    man = {"format": 1, "phone": phone, "access": ph.access, "partitions": []}
    # Android's by-name directory also links whole disks (sda, mmcblk0, ...).
    # They contain every partition, user data included: never copy them whole.
    # sda -> sda1, sda12; mmcblk0 -> mmcblk0p1. (sde1 is NOT the disk of sde10.)
    def is_disk(p):
        suffix = r"p\d+" if p["block"][-1].isdigit() else r"\d+"
        return any(q["block"].startswith(p["block"]) and re.fullmatch(suffix, q["block"][len(p["block"]):])
                   for q in parts)
    disks = {p["name"] for p in parts if is_disk(p)}
    todo = []
    for p in parts:
        skip = None
        if p["name"] in disks:
            skip = "whole disk (its partitions are saved one by one; partition table in gpt-%s.bin)" % p["name"]
        elif a.only and p["name"] not in a.only:
            skip = "not selected"
        elif base(p["name"]) in NEVER and not a.include_userdata:
            skip = "user data (use --include-userdata)"
        elif p["size"] == 0:
            skip = "empty"
        o = old.get(p["name"])
        img = os.path.join(folder, p["name"] + ".img")
        if skip:
            entry = o if (o and o.get("sha256") and p["name"] not in disks) else dict(p, status="skipped: " + skip)
        elif (o and o.get("sha256") and o["size"] == p["size"] and o["block"] == p["block"]
              and os.path.exists(img) and os.path.getsize(img) == p["size"]):
            entry = o
        else:
            entry = dict(p)
            todo.append(entry)
        man["partitions"].append(entry)
    need = sum(p["size"] for p in todo)
    say("%d partitions, %d to read (%s)" % (len(parts), len(todo), mib(need)))
    free = shutil.disk_usage(folder).free
    if need + (256 << 20) > free:
        die("not enough space: need %s, %s free" % (mib(need + (256 << 20)), mib(free)))
    with open(os.path.join(folder, "partition-table.txt"), "w", encoding="utf-8", newline="\n") as f:
        for p in parts:
            f.write("%s %s %d\n" % (p["name"], p["block"], p["size"]))
    for p in parts:     # partition tables (GPT), for reference: not restored by this tool
        if p["name"] in disks:
            with open(os.path.join(folder, "gpt-%s.bin" % p["name"]), "wb") as f:
                f.write(ph.head(p["block"], 24576))
    save(folder, man)

    failed, changing = [], []
    for i, p in enumerate(todo, 1):
        img = os.path.join(folder, p["name"] + ".img")
        say("[%d/%d] %s (%s)" % (i, len(todo), p["name"], mib(p["size"])))
        result = None
        for attempt in (1, 2):
            n, h = ph.dump(p, img + ".part")
            if n != p["size"]:
                warn("%s: got %d of %d bytes (phone disconnected?)" % (p["name"], n, p["size"]))
                continue
            ph_h = None if a.no_phone_hash else ph.phone_sha256(p["block"])
            if ph_h is None or ph_h == h:
                result = (h, ph_h, "ok" if ph_h else "ok (size checked; no checksum on the phone)")
                break
            result = (h, ph_h, "changed while reading: the partition is in use, this copy may not be exact")
        if result is None:
            failed.append(p["name"])
            p["status"] = "failed"
            if os.path.exists(img + ".part"):
                os.remove(img + ".part")
            save(folder, man)
            continue
        os.replace(img + ".part", img)
        p["sha256"], p["phone_sha256"], p["status"] = result
        if result[2].startswith("changed"):
            changing.append(p["name"])
        save(folder, man)

    print("", file=sys.stderr)
    ok = [p for p in man["partitions"] if p.get("sha256")]
    say("%d partition images in %s (%s)" % (len(ok), folder, mib(sum(p["size"] for p in ok))))
    if changing:
        warn("changed while being read (in use by the running system; normal for e.g. "
             "metadata, misc, logs): " + ", ".join(changing) + ". Booting a recovery and "
             "running this again gives exact copies.")
    if failed:
        warn("NOT backed up: %s. Run this again to retry." % ", ".join(failed))
        return 1
    say("keep this folder (and a second copy) somewhere safe: it is unique to this phone "
        "and contains its IMEI/calibration partitions. Do not share it.")
    return 0


def cmd_verify(a):
    folder = a.folder or latest_folder()
    man = load(folder)
    bad = 0
    for p in man["partitions"]:
        if not p.get("sha256"):
            continue
        img = os.path.join(folder, p["name"] + ".img")
        good = os.path.exists(img) and sha256_file(img) == p["sha256"]
        print("%-4s %s" % ("ok" if good else "BAD", p["name"]))
        bad += not good
    say("%s: %s" % (folder, "all images intact" if not bad else "%d images missing or damaged" % bad))
    return 1 if bad else 0


def cmd_list(a):
    folder = a.folder or latest_folder()
    man = load(folder)
    ph = man["phone"]
    print("%s (%s), serial %s, %s\n%s" % (ph["model"], ph["device"], ph["serial"], ph["fingerprint"], folder))
    for p in man["partitions"]:
        kind = "never" if base(p["name"]) in NEVER else ("os" if base(p["name"]) in OS_PARTS else "critical")
        print("%-24s %12s  %-8s %s" % (p["name"], mib(p["size"]), kind, p.get("status", "")))
    return 0


def cmd_restore(a):
    folder, names = a.folder, list(a.names)
    if folder and not os.path.isdir(folder):    # first word was a partition name
        names.insert(0, folder)
        folder = None
    folder = folder or latest_folder()
    man = load(folder)
    have = {p["name"]: p for p in man["partitions"] if p.get("sha256")}
    if not names:
        die("name the partitions to write, e.g.  restore boot_a boot_b   or   restore os\n"
            "  (`list` shows what this backup holds)")
    chosen = []
    for n in names:
        sel = sorted(x for x in have if base(x) in OS_PARTS) if n == "os" else [n]
        for x in sel:
            if base(x) in NEVER:
                die("%s is never restored by this tool" % x)
            if x not in have:
                die("%s is not in this backup (see `list`)" % x)
            if x not in chosen:
                chosen.append(x)
    critical = [x for x in chosen if base(x) not in OS_PARTS]
    if critical and not a.critical:
        die("%s hold device-unique data or boot firmware. Writing a wrong or damaged image\n"
            "  there can lose the IMEI or make the phone unbootable. Only restore them to repair\n"
            "  exactly those partitions, and add --critical." % ", ".join(critical))
    for x in chosen:
        if have[x].get("status", "").startswith("changed"):
            warn("%s changed while it was being backed up; its image may not be exact" % x)

    say("checking the images")
    for x in chosen:
        img = os.path.join(folder, x + ".img")
        if not os.path.exists(img) or sha256_file(img) != have[x]["sha256"]:
            die("%s is missing or damaged (checksum differs): nothing was written" % img)

    fb = tool("fastboot")
    _, out, _ = run(fb + ["devices"])
    devs = [l.split()[0] for l in out.splitlines() if l.strip()]
    if not devs:
        die("no phone in fastboot mode (from Android: adb reboot bootloader)")
    if len(devs) > 1:
        die("more than one phone in fastboot mode: " + ", ".join(devs))
    want = {man["phone"]["serial"], man["phone"].get("adb_serial")}
    if devs[0] not in want and not a.ignore_serial:
        die("the phone in fastboot mode (serial %s) is not the one this backup is from (%s).\n"
            "  Images of another phone must never be written. If you are sure it is the same phone\n"
            "  and only the serial is reported differently, add --ignore-serial."
            % (devs[0], man["phone"]["serial"]))
    _, o, e = run(fb + ["getvar", "unlocked"])
    if re.search(r"^unlocked:\s*no", o + e, re.M):
        die("the bootloader is locked: fastboot cannot write partitions")

    print("\nWill write to the phone %s with fastboot:" % devs[0])
    for x in chosen:
        print("  %-22s <- %s.img (%s)" % (x, x, mib(have[x]["size"])))
    if a.dry_run:
        say("dry run: nothing written")
        return 0
    phrase = "restore critical" if critical else "restore"
    try:
        ans = input("Type '%s' to continue: " % phrase)
    except EOFError:
        ans = ""
    if ans.strip() != phrase:
        die("aborted: nothing written", 1)
    bad = []
    for x in chosen:
        say("writing " + x)
        code, o, e = run(fb + ["flash", x, os.path.join(folder, x + ".img")])
        if code != 0:
            print((o + e).strip(), file=sys.stderr)
            bad.append(x)
    if bad:
        warn("fastboot refused: %s (some partitions can only be written after "
             "`fastboot flashing unlock_critical`, or not at all from fastboot)" % ", ".join(bad))
        return 1
    say("done. Restart the phone with:  fastboot reboot")
    return 0


def main(argv):
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0],
                                 formatter_class=argparse.RawDescriptionHelpFormatter, epilog=__doc__)
    sub = ap.add_subparsers(dest="cmd", required=True)
    b = sub.add_parser("backup")
    b.add_argument("folder", nargs="?")
    b.add_argument("--include-userdata", action="store_true")
    b.add_argument("--only", nargs="+", metavar="NAME")
    b.add_argument("--no-phone-hash", action="store_true", help="skip the checksum on the phone (faster)")
    for c in ("verify", "list"):
        sub.add_parser(c).add_argument("folder", nargs="?")
    r = sub.add_parser("restore")
    r.add_argument("folder", nargs="?")
    r.add_argument("names", nargs="*")
    r.add_argument("--critical", action="store_true")
    r.add_argument("--dry-run", action="store_true")
    r.add_argument("--ignore-serial", action="store_true")
    a = ap.parse_args(argv)
    return {"backup": cmd_backup, "verify": cmd_verify, "list": cmd_list, "restore": cmd_restore}[a.cmd](a)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
