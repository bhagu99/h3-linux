#!/usr/bin/env bash
# Tests for h3-gpu against a fake device tree, partitions and mount.
# shellcheck disable=SC2034
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
S="$ROOT/scripts/device/h3-gpu"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
pass=0 fail=0
ok()  { pass=$((pass + 1)); echo "ok   - $1"; }
bad() { fail=$((fail + 1)); echo "FAIL - $1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

export H3_RUN_DIR="$T/run" H3_SYS_BLOCK="$T/sys" H3_DEV_DIR="$T/dev" H3_DT_DIR="$T/dt" H3_FW_ROOT="$T/fw"
export FAKE="$T" PATH="$T/bin:$PATH"
mkdir -p "$T/bin"
ZAP=qcom/sdm845/OnePlus/enchilada/a630_zap.mbn

part() { mkdir -p "$T/sys/$1" "$T/dev"; printf 'PARTNAME=%s\n' "$2" > "$T/sys/$1/uevent"; : > "$T/dev/$1"; }
reset() {
	rm -rf "${T:?}/run" "${T:?}/sys" "${T:?}/dev" "${T:?}/dt" "${T:?}/fw" "${T:?}/src" "${T:?}/log"; : > "$T/log"
	part sde16 vendor_a; part sde44 vendor_b; part sda17 userdata
	mkdir -p "$T/dt/soc@0/gpu@5000000/zap-shader" "$T/src/firmware"
	printf '%s\0' "$ZAP" > "$T/dt/soc@0/gpu@5000000/zap-shader/firmware-name"
	for f in a630_sqe.fw a630_gmu.bin a630_zap.mdt a630_zap.b00 a630_zap.b01 a630_zap.elf other.bin; do echo x > "$T/src/firmware/$f"; done
}
cat > "$T/bin/mount" <<'X'
#!/bin/sh
echo "mount $*" >> "$FAKE/log"
eval "mp=\${$#}"; cp -r "$FAKE/src/." "$mp/"
X
printf '#!/bin/sh\necho "umount $*" >> "$FAKE/log"\n' > "$T/bin/umount"
chmod +x "$T/bin"/*

reset
out="$(sh "$S" firmware 2>&1)"; rc=$?
check "firmware succeeds" '[ $rc -eq 0 ]'
check "vendor is mounted read-only without journal replay" 'grep -q "^mount -t ext4 -o ro,noload .*/dev/sde" "$T/log" && ! grep "^mount" "$T/log" | grep -qv "ro,noload"'
check "zap, sqe and gmu are in place, nothing else" '[ -e "$T/fw/$ZAP" ] && [ -e "$T/fw/qcom/a630_sqe.fw" ] && [ -e "$T/fw/qcom/a630_gmu.bin" ] && [ ! -e "$T/fw/qcom/other.bin" ]'
check "the single-file zap is preferred: no segments linked" '[ ! -e "$T/fw/qcom/sdm845/OnePlus/enchilada/a630_zap.b00" ]'
out="$(sh "$S" firmware 2>&1)"; rc=$?
check "second run does nothing" '[ $rc -eq 0 ] && echo "$out" | grep -q "already in place" && [ "$(grep -c "^mount" "$T/log")" -eq 1 ]'

reset; rm "$T/src/firmware/a630_zap.elf"
out="$(sh "$S" firmware 2>&1)"; rc=$?
check "split zap: header and segments linked" '[ $rc -eq 0 ] && [ -e "$T/fw/$ZAP" ] && [ -e "$T/fw/qcom/sdm845/OnePlus/enchilada/a630_zap.b01" ]'

reset; mkdir -p "$T/fw/qcom"; echo image > "$T/fw/qcom/a630_sqe.fw"
out="$(sh "$S" firmware 2>&1)"; rc=$?
check "a public file shipped in the image is kept" '[ $rc -eq 0 ] && [ "$(cat "$T/fw/qcom/a630_sqe.fw")" = image ]'

reset; rm "$T/src/firmware"/a630_zap.*
out="$(sh "$S" firmware 2>&1)"; rc=$?
check "fails cleanly without a zap shader" '[ $rc -ne 0 ] && [ ! -e "$T/fw/$ZAP" ]'
check "the script cannot write a partition" '! grep -nE "mkfs|dd |-o rw|remount" "$S"'

echo "h3-gpu: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
