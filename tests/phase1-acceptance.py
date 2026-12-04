#!/usr/bin/env python3
"""Evaluate H3 Linux Phase 1 acceptance criteria from an h3-diag report.

Gates (all must pass for Phase 1):
  P1.1 booted the H3 kernel on a OnePlus 7 Pro device tree
  P1.2 all 8 CPUs online, cpufreq policies present
  P1.3 UFS storage enumerated (a block device > 50 GB)
  P1.4 USB gadget configured by the host
  P1.5 thermal sensors readable with plausible values
  P1.6 zram swap active
Targets (reported, not gating):
  T1   idle RAM in use (MemTotal - MemAvailable) < 350 MiB
Informational:
  battery visibility, GPU state, firmware load errors
"""
import json
import sys


def main(path):
    r = json.load(open(path))
    meta, cpu, mem = r["meta"], r["cpu"], r["memory"]
    gates = []

    gates.append(("P1.1 OnePlus 7 Pro DT + H3 kernel",
                  "OnePlus 7 Pro" in (meta.get("model") or "") and "-h3" in (meta.get("kernel") or ""),
                  f"model={meta.get('model')!r} kernel={meta.get('kernel')!r}"))

    gates.append(("P1.2 8 CPUs online, cpufreq",
                  cpu.get("online") == "0-7" and len(cpu.get("policies", [])) >= 3,
                  f"online={cpu.get('online')} policies={len(cpu.get('policies', []))}"))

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

    used_mib = (mem.get("used_kb") or 0) / 1024
    target = ("T1 idle RAM < 350 MiB (measured)", used_mib < 350,
              f"used={used_mib:.0f} MiB of {(mem.get('mem_total_kb') or 0) / 1024:.0f} MiB")

    batt = [p for p in r.get("power_supply", []) if p.get("type") == "Battery"]
    info = [
        ("battery visible", f"{batt[0]['capacity']}% {batt[0]['status']}" if batt else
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
