#!/usr/bin/env bash
# Tests for h3-wifi against fake /sys, /dev, device tree and fake tools.
# Checks what matters for safety: the modem partition is mounted read-only,
# rmtfs always gets -r, and only the four expected partitions are handed over.
# shellcheck disable=SC2034
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
S="$ROOT/scripts/device/h3-wifi"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
pass=0 fail=0
ok()  { pass=$((pass + 1)); echo "ok   - $1"; }
bad() { fail=$((fail + 1)); echo "FAIL - $1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

export H3_RUN_DIR="$T/run" H3_SYS_BLOCK="$T/sys" H3_DEV_DIR="$T/dev" H3_DT_DIR="$T/dt"
export H3_FW_ROOT="$T/fw" H3_SYS_NET="$T/net" H3_TQFTP_DIR="$T/tq"
export FAKE="$T" PATH="$T/bin:$PATH"
mkdir -p "$T/bin"
SUB=qcom/sdm845/OnePlus/enchilada

part() { mkdir -p "$T/sys/$1" "$T/dev"; printf 'DEVNAME=%s\nPARTNAME=%s\n' "$1" "$2" > "$T/sys/$1/uevent"; : > "$T/dev/$1"; }
reset() {
	rm -rf "${T:?}/run" "${T:?}/sys" "${T:?}/dev" "${T:?}/dt" "${T:?}/fw" "${T:?}/net" "${T:?}/tq" "${T:?}/log" "${T:?}/src"; : > "$T/log"
	part sde32 modem_b; part sde4 modem_a; part sdf2 modemst1; part sdf3 modemst2; part sdf4 fsg; part sdf5 fsc
	part sda2 persist; part sda17 userdata
	: > "$T/dev/qcom_rmtfs_mem1"
	mkdir -p "$T/dt/soc@0/remoteproc@4080000/mba" "$T/dt/soc@0/remoteproc@1234/other" "$T/net/wlan0"
	printf '%s/mba.mbn\0%s/modem.mbn\0' "$SUB" "$SUB" > "$T/dt/soc@0/remoteproc@4080000/firmware-name"
	echo up > "$T/net/wlan0/operstate"
	mkdir -p "$T/src/image"
	for f in mba.mbn wlanmdsp.mbn modem.mdt modem.b00 modem.b01 modem.b27 adsp.mdt; do echo x > "$T/src/image/$f"; done
}
# Fake mount: "mounts" by copying the fake partition content into place.
cat > "$T/bin/mount" <<'X'
#!/bin/sh
echo "mount $*" >> "$FAKE/log"
eval "mp=\${$#}"; cp -r "$FAKE/src/." "$mp/"
X
for t in umount modprobe ip tqftpserv rmtfs; do
	printf '#!/bin/sh\necho "%s $*" >> "$FAKE/log"\n' "$t" > "$T/bin/$t"
done
chmod +x "$T/bin"/*

# Git Bash on Windows copies instead of linking: skip the link-target check there.
SYMLINKS=0; : > "$T/lt"; ln -s "$T/lt" "$T/ll" 2>/dev/null && [ -L "$T/ll" ] && SYMLINKS=1

reset
out="$(sh "$S" start 2>&1)"; rc=$?
sleep 0.3
check "start succeeds" '[ $rc -eq 0 ] && echo "$out" | grep -q "wlan0 is up"'
check "modem partition is mounted read-only (vfat, ro)" 'grep -q "^mount -t vfat -o ro .*/dev/sde" "$T/log" && ! grep "^mount" "$T/log" | grep -qv -- "-o ro "'
check "firmware present: mba, wlanmdsp, modem.mbn, segments, nothing else" \
	'[ -e "$T/fw/$SUB/mba.mbn" ] && [ -e "$T/fw/$SUB/wlanmdsp.mbn" ] && [ -e "$T/fw/$SUB/modem.mbn" ] && [ -e "$T/fw/$SUB/modem.b27" ] && [ ! -e "$T/fw/$SUB/adsp.mdt" ]'
check "rmtfs runs read-only on raw partitions" 'grep -q "^rmtfs -r -P -s -o $T/run/rmtfs$" "$T/log"'
check "rmtfs gets exactly modemst1, modemst2, fsg, fsc" \
	'[ "$(ls "$T/run/rmtfs" | sort | tr "\n" " ")" = "fsc fsg modemst1 modemst2 " ]'
if [ "$SYMLINKS" = 1 ]; then
	check "links point at the partition and at modem.mdt" \
		'[ "$(readlink "$T/run/rmtfs/modemst1")" = "$T/dev/sdf2" ] && [ "$(readlink "$T/fw/$SUB/modem.mbn")" = "$T/run/modem-fw/image/modem.mdt" ]'
else
	echo "skip - link targets (this host cannot create symlinks)"
fi
check "tqftpserv started, interface brought up" 'grep -q "^tqftpserv" "$T/log" && grep -q "^ip link set wlan0 up" "$T/log"'
check "nothing in the script can format or write a partition" '! grep -nE "mkfs|dd |O_RDWR|-o rw|remount" "$S"'

reset; rm "$T/src/image/wlanmdsp.mbn"
out="$(sh "$S" start 2>&1)"; rc=$?
check "start fails when wlanmdsp.mbn is missing" '[ $rc -ne 0 ] && ! grep -q "^rmtfs" "$T/log"'
reset; rm -rf "$T/sys/sdf4"
out="$(sh "$S" start 2>&1)"; rc=$?
check "start fails when a calibration partition is missing" '[ $rc -ne 0 ] && ! grep -q "^rmtfs" "$T/log"'
reset; rm "$T/dev/qcom_rmtfs_mem1"
out="$(sh "$S" start 2>&1)"; rc=$?
check "start fails without the kernel rmtfs memory device" '[ $rc -ne 0 ] && ! grep -q "^rmtfs" "$T/log"'
out="$(echo short | sh "$S" join Home 2>&1)"; rc=$?
check "join refuses a short passphrase" '[ $rc -ne 0 ]'
check "Wi-Fi is disabled by default" 'grep -qx "WIFI=disabled" "$ROOT/rootfs/overlay/etc/h3/h3.conf"'

echo "h3-wifi: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
