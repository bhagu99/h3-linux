#!/usr/bin/env python3
"""Evaluate H3 Linux Phase 1 acceptance criteria from an h3-diag report.

The expected device is the one whose device/<device>/device.conf has
DEVICE_DT_MODEL equal to the report's device-tree model.

Gates (all must pass for Phase 1):
  P1.1 booted the H3 kernel on a supported device tree
  P1.2 all 8 CPUs online, the device's cpufreq policies present
  P1.3 UFS storage enumerated (a block device > 50 GB)
  P1.4 USB gadget configured by the host
  P1.5 thermal sensors readable with plausible values
  P1.6 zram swap active
  P1.7 battery readable (only where DEVICE_BATTERY_IN_PHASE1="true")
Targets (reported, not gating):
  T1   idle RAM in use (MemTotal - MemAvailable) < 350 MiB
Informational:
  battery visibility, GPU state, firmware load errors
"""
import glob
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def load_devices():
    """{DT model: device.conf values} for every device/<device>/device.conf."""
    devices = {}
    for conf in sorted(glob.glob(os.path.join(ROOT, "device", "*", "device.conf"))):
        values = dict(re.findall(r'^([A-Z0-9_]+)="([^"]*)"', open(conf).read(), re.M))
        values["DEVICE"] = os.path.basename(os.path.dirname(conf))
        devices[values["DEVICE_DT_MODEL"]] = values
    return devices


def main(path):
    r = json.load(open(path))
    meta, cpu, mem = r["meta"], r["cpu"], r["memory"]
    gates = []
    devices = load_devices()
    model = (meta.get("model") or "").strip()
    dev = devices.get(model)

    gates.append(("P1.1 supported device tree + H3 kernel",
                  dev is not None and "-h3" in (meta.get("kernel") or ""),
                  f"model={model!r} ({dev['DEVICE'] if dev else 'not one of: ' + ', '.join(devices)}) "
                  f"kernel={meta.get('kernel')!r}"))

    want_pol = int(dev["DEVICE_CPUFREQ_POLICIES"]) if dev else 1
    gates.append(("P1.2 8 CPUs online, cpufreq",
                  cpu.get("online") == "0-7" and len(cpu.get("policies", [])) >= want_pol,
                  f"online={cpu.get('online')} policies={len(cpu.get('policies', []))} (want {want_pol})"))

    disks = [d for d in r["storage"]["block_devices"] if (d.get("size_bytes") or 0) > 50e9]
    gates.append(("P1.3 UFS storage enumerated", bool(disks),
                  ", ".join(f"{d['name']}={d['size_bytes'] / 1e9:.0f}GB" for d in disks) or "none > 50 GB"))

    usb = r.get("usb_gadget", {})
    gates.append(("P1.4 USB gadget configured", usb.get("state") == "configured",
                  f"udc={usb.get('udc')} state={usb.get('state')} function={usb.get('function')}"))

    temps = [z["temp_mc"] for z in r["thermal"]["zones"] if isinstance(z.get("temp_mc"), (int, float))]
    plausible = [t for t in temps if 10000 <= t <= 100000]
    gates.append(("P1.5 thermal sensors", len(plausible) > 0,
                  f"{len(temps)} zones, {len(plausible)} plausible, max={max(temps) / 1000 if temps else None} C"))

    swaps = mem.get("swaps") or ""
    gates.append(("P1.6 zram swap active", "/dev/zram0" in swaps,
                  f"algorithm={mem.get('zram_algorithm')}"))

    batt = [p for p in r.get("power_supply", []) if p.get("type") == "Battery"]
    batt_expected = bool(dev) and dev.get("DEVICE_BATTERY_IN_PHASE1") == "true"
    batt_detail = (f"{batt[0].get('capacity')}% {batt[0].get('status')}" if batt else "no battery in power_supply")
    if batt_expected:
        gates.append(("P1.7 battery readable",
                      bool(batt) and isinstance(batt[0].get("capacity"), (int, float)),
                      batt_detail))

    used_mib = (mem.get("used_kb") or 0) / 1024
    target = ("T1 idle RAM < 350 MiB (measured)", used_mib < 350,
              f"used={used_mib:.0f} MiB of {(mem.get('mem_total_kb') or 0) / 1024:.0f} MiB")

    info = [
        ("battery visible", batt_detail if batt or batt_expected else
         "no (expected before the Phase 2 fuel-gauge patch)"),
        ("GPU", ", ".join(r["gpu"]["dri_nodes"]) or "no /dev/dri nodes"),
        ("uptime at report", f"{meta.get('uptime_s')} s"),
        ("firmware errors", (r.get("firmware_errors") or "none").count("\n") + 1
         if r.get("firmware_errors") else 0),
    ]

    for name, ok, detail in gates:
        print(f"{'PASS' if ok else 'FAIL'}  {name}: {detail}")
    print(f"{'MET ' if target[1] else 'OVER'}  {target[0]}: {target[2]}")
    for name, detail in info:
        print(f"INFO  {name}: {detail}")
    failed = [g for g in gates if not g[1]]
    print("Phase 1: " + ("ACCEPTED" if not failed else f"NOT ACCEPTED ({len(failed)} gate(s) failed)"))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
