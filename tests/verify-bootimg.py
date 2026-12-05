#!/usr/bin/env python3
"""Verify an Android boot image (header v0/v1/v2) against device parameters.

Parses the header independently of mkbootimg and checks:
  * magic, header version, page size, load addresses (base + offsets)
  * the kernel section is exactly the kernel file given (gzip + appended DTB)
  * the kernel section starts with gzip magic and ends with the DTB
  * the ramdisk section is exactly the ramdisk file given (gzip cpio)
  * the command line matches
Exit status 0 only if every check passes.
"""
import argparse
import gzip
import hashlib
import json
import shlex
import struct
import sys

BOOT_MAGIC = b"ANDROID!"
FDT_MAGIC = b"\xd0\x0d\xfe\xed"


def load_conf(path):
    conf = {}
    for line in open(path, encoding="utf-8"):
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, val = line.split("=", 1)
        conf[key] = shlex.split(val)[0] if val else ""
    return conf


def pages(size, page):
    return (size + page - 1) // page


def parse(data):
    if data[:8] != BOOT_MAGIC:
        raise ValueError("bad magic")
    (kernel_size, kernel_addr, ramdisk_size, ramdisk_addr, second_size, second_addr,
     tags_addr, page_size, header_version, os_version) = struct.unpack_from("<10I", data, 8)
    name = data[48:64].rstrip(b"\0").decode()
    cmdline = data[64:576].rstrip(b"\0")
    extra = data[608:1632].rstrip(b"\0")
    hdr = dict(kernel_size=kernel_size, kernel_addr=kernel_addr, ramdisk_size=ramdisk_size,
               ramdisk_addr=ramdisk_addr, second_size=second_size, second_addr=second_addr,
               tags_addr=tags_addr, page_size=page_size, header_version=header_version,
               os_version=os_version, name=name, cmdline=(cmdline + extra).decode())
    off = page_size  # header occupies the first page in v0-v2
    hdr["kernel"] = data[off:off + kernel_size]
    off += pages(kernel_size, page_size) * page_size
    hdr["ramdisk"] = data[off:off + ramdisk_size]
    return hdr


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("image")
    ap.add_argument("--conf", required=True)
    ap.add_argument("--kernel", required=True)
    ap.add_argument("--ramdisk", required=True)
    ap.add_argument("--dtb", required=True)
    ap.add_argument("--json")
    ap.add_argument("--device", help="device name recorded in the JSON (device/<device>/)")
    a = ap.parse_args()

    conf = load_conf(a.conf)
    data = open(a.image, "rb").read()
    hdr = parse(data)
    kernel = open(a.kernel, "rb").read()
    ramdisk = open(a.ramdisk, "rb").read()
    dtb = open(a.dtb, "rb").read()
    base = int(conf["BOOTIMG_BASE"], 16)

    checks = [
        ("header version", hdr["header_version"] == int(conf["BOOTIMG_HEADER_VERSION"])),
        ("page size", hdr["page_size"] == int(conf["BOOTIMG_PAGESIZE"])),
        ("kernel addr", hdr["kernel_addr"] == base + int(conf["BOOTIMG_KERNEL_OFFSET"], 16)),
        ("ramdisk addr", hdr["ramdisk_addr"] == base + int(conf["BOOTIMG_RAMDISK_OFFSET"], 16)),
        ("tags addr", hdr["tags_addr"] == base + int(conf["BOOTIMG_TAGS_OFFSET"], 16)),
        ("no second stage", hdr["second_size"] == 0),
        ("kernel section == kernel file", hdr["kernel"] == kernel),
        ("kernel is gzip", kernel[:2] == b"\x1f\x8b"),
        ("dtb has FDT magic", dtb[:4] == FDT_MAGIC),
        ("DTB appended to kernel", kernel.endswith(dtb)),
        ("ramdisk section == ramdisk file", hdr["ramdisk"] == ramdisk),
        ("ramdisk is gzip", ramdisk[:2] == b"\x1f\x8b"),
        ("cmdline", hdr["cmdline"] == conf["BOOTIMG_CMDLINE"]),
    ]
    # The gzip stream must decompress to an arm64 Image (magic "ARM\x64" at 0x38).
    try:
        image = gzip.GzipFile(fileobj=__import__("io").BytesIO(kernel[:len(kernel) - len(dtb)])).read()
        checks.append(("arm64 Image magic", image[0x38:0x3C] == b"ARM\x64"))
    except OSError as e:
        checks.append((f"kernel gzip decompresses ({e})", False))

    failed = [n for n, ok in checks if not ok]
    for n, ok in checks:
        print(f"{'ok  ' if ok else 'FAIL'} {n}")
    if a.json:
        out = {k: v for k, v in hdr.items() if k not in ("kernel", "ramdisk")}
        if a.device:
            out["device"] = a.device
        out["sha256"] = hashlib.sha256(data).hexdigest()
        out["checks"] = {n: ok for n, ok in checks}
        json.dump(out, open(a.json, "w"), indent=2)
    if failed:
        print(f"boot image verification FAILED: {', '.join(failed)}", file=sys.stderr)
        return 1
    print("boot image verified")
    return 0


if __name__ == "__main__":
    sys.exit(main())
