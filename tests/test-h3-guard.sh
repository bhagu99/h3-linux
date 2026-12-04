#!/usr/bin/env bash
# Behavioural tests for h3-guard against a fake /sys + /proc tree.
# Runs on any Linux host with a C compiler and python3 (CI: ubuntu-24.04).
# Variables below are read inside check()'s eval strings.
# shellcheck disable=SC2034
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
pass=0 fail=0

make -s -C "$ROOT/inference/engine/guard" clean
make -s -C "$ROOT/inference/engine/guard" CFLAGS="-O1 -g -Werror"
G="$ROOT/inference/engine/guard/h3-guard"
FAKE="$T/root"
export H3_SYSFS_ROOT="$FAKE"

ok()  { pass=$((pass + 1)); echo "ok   - $1"; }
bad() { fail=$((fail + 1)); echo "FAIL - $1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

zone() { # zone <n> <type> <temp_mC>
	mkdir -p "$FAKE/sys/class/thermal/thermal_zone$1"
	echo "$2" > "$FAKE/sys/class/thermal/thermal_zone$1/type"
	echo "$3" > "$FAKE/sys/class/thermal/thermal_zone$1/temp"
}
meminfo() { # meminfo <avail_kB>
	mkdir -p "$FAKE/proc/pressure"
	printf 'MemTotal:       11534336 kB\nMemFree:          100000 kB\nMemAvailable:   %s kB\n' "$1" > "$FAKE/proc/meminfo"
	printf 'some avg10=0.00 avg60=0.00 avg300=0.00 total=0\nfull avg10=%s avg60=0.00 avg300=0.00 total=0\n' "${2:-0.00}" > "$FAKE/proc/pressure/memory"
}
json() { python3 -c "import json,sys; d=json.loads(sys.stdin.readline()); print(d$1)"; }
pstate() { awk '{print $3}' "/proc/$1/stat" 2>/dev/null || echo gone; }

reset() { rm -rf "$FAKE"; zone 0 cpu-0-0-usr 50000; zone 1 gpuss-0-usr 55000; zone 2 bogus -274000; meminfo 8000000; }
FAST=(-s interval_ms=100 -s trip_samples=2 -s kill_grace_s=2 -s storage_path="$T")

# 1. snapshot
reset
out="$("$G" --once)"
check "snapshot picks hottest valid zone" '[ "$(echo "$out" | json "[\"max_temp_zone\"]")" = "gpuss-0-usr" ]'
check "snapshot ignores out-of-range sensor" '[ "$(echo "$out" | json "[\"zones_read\"]")" = "2" ]'
check "snapshot reads MemAvailable" '[ "$(echo "$out" | json "[\"mem_avail_kb\"]")" = "8000000" ]'
out="$("$G" --once -s zones=cpu)"
check "zone filter restricts zones" '[ "$(echo "$out" | json "[\"max_temp_zone\"]")" = "cpu-0-0-usr" ]'

# 2. child exit status passes through
reset
set +e; "$G" "${FAST[@]}" -- sh -c 'exit 7'; rc=$?; set -e
check "child exit status passes through (7)" '[ $rc -eq 7 ]'

# 3. thermal kill
reset; zone 1 gpuss-0-usr 99000
set +e; "$G" "${FAST[@]}" -- sleep 30; rc=$?; set -e
check "thermal limit terminates with 70" '[ $rc -eq 70 ]'

# 4. memory kill
reset; meminfo 100000
set +e; "$G" "${FAST[@]}" -- sleep 30; rc=$?; set -e
check "low MemAvailable terminates with 71" '[ $rc -eq 71 ]'

# 5. PSI kill
reset; meminfo 8000000 75.50
set +e; "$G" "${FAST[@]}" -- sleep 30; rc=$?; set -e
check "memory pressure terminates with 73" '[ $rc -eq 73 ]'

# 6. storage kill
reset
set +e; "$G" "${FAST[@]}" -s storage_min_free_mb=999999999 -- sleep 30; rc=$?; set -e
check "low free storage terminates with 72" '[ $rc -eq 72 ]'

# 7. pause and resume
reset
"$G" "${FAST[@]}" -S "$T/status.json" -- sleep 5 &
gpid=$!
sleep 0.5
child="$(pgrep -P "$gpid" sleep || true)"
zone 1 gpuss-0-usr 88000   # above pause (85 C), below kill (95 C)
sleep 0.6
check "job is stopped above the pause threshold" '[ "$(pstate "$child")" = "T" ]'
check "status file reports paused" '[ "$(json "[\"state\"]" < "$T/status.json")" = "paused" ]'
zone 1 gpuss-0-usr 70000   # below resume (75 C)
sleep 0.6
check "job resumes below the resume threshold" '[ "$(pstate "$child")" != "T" ]'
kill "$gpid"; wait "$gpid" || true

# 8. cancel
reset
"$G" "${FAST[@]}" -- sleep 30 &
gpid=$!
sleep 0.4
child="$(pgrep -P "$gpid" sleep || true)"
kill -TERM "$gpid"
set +e; wait "$gpid"; rc=$?; set -e
check "cancel returns 128+SIGTERM" '[ $rc -eq 143 ]'
check "cancel removes the child" '[ "$(pstate "$child")" = "gone" ]'

# 9. config file + validation
printf 'H3_PROFILE=eco\nGUARD_TEMP_PAUSE_MC="70000"\nGUARD_TEMP_RESUME_MC=62000\n' > "$T/p.conf"
check "profile file keys are applied" '"$G" -c "$T/p.conf" --print-limits | grep -qx temp_pause_mc=70000'
printf 'GUARD_TEMP_PAUSE_MC=99000\n' > "$T/bad.conf"
set +e; "$G" -c "$T/bad.conf" --once >/dev/null 2>&1; rc=$?; set -e
check "inconsistent thresholds are rejected (2)" '[ $rc -eq 2 ]'
printf 'GUARD_NOPE=1\n' > "$T/bad2.conf"
set +e; "$G" -c "$T/bad2.conf" --once >/dev/null 2>&1; rc=$?; set -e
check "unknown GUARD_ key is rejected (2)" '[ $rc -eq 2 ]'

# 10. battery pause while discharging
reset
mkdir -p "$FAKE/sys/class/power_supply/battery"
echo Battery > "$FAKE/sys/class/power_supply/battery/type"
echo 10 > "$FAKE/sys/class/power_supply/battery/capacity"
echo Discharging > "$FAKE/sys/class/power_supply/battery/status"
echo 300 > "$FAKE/sys/class/power_supply/battery/temp"
out="$("$G" --once)"
check "low battery while discharging reports a pause reason" '[ "$(echo "$out" | json "[\"reason\"]")" = "battery low while discharging" ]'

echo "h3-guard tests: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
