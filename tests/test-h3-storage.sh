#!/usr/bin/env bash
# Behavioural tests for h3-storage against a fake /sys, /dev and fake
# blkid / mkfs / mount tools. Nothing real is formatted or mounted.
# shellcheck disable=SC2034
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
S="$ROOT/scripts/device/h3-storage"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
pass=0 fail=0
ok()  { pass=$((pass + 1)); echo "ok   - $1"; }
bad() { fail=$((fail + 1)); echo "FAIL - $1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

export H3_SYS_BLOCK="$T/sys" H3_DEV_DIR="$T/dev" H3_PROC_MOUNTS="$T/mounts" H3_DATA_DIR="$T/data"
export FAKE="$T" PATH="$T/bin:$PATH"
mkdir -p "$T/bin"

part() { # part <kernel name> <GPT name> <512-byte sectors>
	mkdir -p "$T/sys/$1" "$T/dev"
	printf 'DEVNAME=%s\nDEVTYPE=partition\nPARTNAME=%s\n' "$1" "$2" > "$T/sys/$1/uevent"
	echo "$3" > "$T/sys/$1/size"
	: > "$T/dev/$1"
}
reset() {
	rm -rf "${T:?}/sys" "${T:?}/dev" "${T:?}/data" "${T:?}/log" "${T:?}/blkid"; : > "$T/mounts"; : > "$T/log"
	part sda17 userdata 465000000   # ~221 GiB
	part sda2 persist 65536
	part sda3 userdata_bak 465000000
	part sde4 modemst1 4096
}

# Fake tools: record every call; blkid answers from $FAKE/blkid/<name>.
cat > "$T/bin/blkid" <<'X'
#!/bin/sh
f="$FAKE/blkid/$(basename "$1")"; [ -r "$f" ] && echo "$1: $(cat "$f")"
exit 0
X
cat > "$T/bin/mkfs.ext4" <<'X'
#!/bin/sh
echo "mkfs.ext4 $*" >> "$FAKE/log"
for a; do dev="$a"; done
mkdir -p "$FAKE/blkid"; echo 'LABEL="h3data" UUID="1-2" TYPE="ext4"' > "$FAKE/blkid/$(basename "$dev")"
X
cat > "$T/bin/mkfs.f2fs" <<'X'
#!/bin/sh
echo "mkfs.f2fs $*" >> "$FAKE/log"
for a; do dev="$a"; done
mkdir -p "$FAKE/blkid"; echo 'LABEL="h3data" UUID="1-2" TYPE="f2fs"' > "$FAKE/blkid/$(basename "$dev")"
X
cat > "$T/bin/mount" <<'X'
#!/bin/sh
echo "mount $*" >> "$FAKE/log"
eval "mp=\${$#}"; eval "dev=\${$(($# - 1))}"
echo "$dev $mp ext4 rw 0 0" >> "$FAKE/mounts"
X
cat > "$T/bin/umount" <<'X'
#!/bin/sh
echo "umount $*" >> "$FAKE/log"; : > "$FAKE/mounts"
X
printf '#!/bin/sh\nexit 0\n' > "$T/bin/modprobe"
printf '#!/bin/sh\nexit 0\n' > "$T/bin/sync"
chmod +x "$T/bin"/*
android() { mkdir -p "$T/blkid"; echo 'UUID="aa" TYPE="f2fs"' > "$T/blkid/sda17"; }
wrote() { grep -q "^mkfs" "$T/log"; }

# 1. status finds only the exact name
reset
out="$(sh "$S" status 2>&1)"; rc=$?
check "status finds userdata, not userdata_bak" '[ $rc -eq 0 ] && echo "$out" | grep -q "dev/sda17 .*221 GiB"'
check "status: unformatted partition is not h3 data" 'echo "$out" | grep -q "h3 data:    no"'

# 2. format without confirmation writes nothing
reset
out="$(sh "$S" format </dev/null 2>&1)"; rc=$?
check "format with no answer is refused" '[ $rc -ne 0 ] && ! wrote'
out="$(echo yes | sh "$S" format 2>&1)"; rc=$?
check "format with a wrong answer is refused" '[ $rc -ne 0 ] && ! wrote && echo "$out" | grep -q "nothing was written"'
out="$(sh "$S" format --confirm "erase userdat" 2>&1)"; rc=$?
check "format with a wrong --confirm is refused" '[ $rc -ne 0 ] && ! wrote'

# 3. format with the phrase formats exactly userdata
reset
out="$(echo "erase userdata" | sh "$S" format 2>&1)"; rc=$?
check "typed phrase formats ext4" '[ $rc -eq 0 ] && [ "$(grep -c "^mkfs" "$T/log")" -eq 1 ] && grep -q "^mkfs.ext4 .*-L h3data .*/dev/sda17$" "$T/log"'
check "the warning names the partition and the loss" 'echo "$out" | grep -q "ERASE .*sda17" && echo "$out" | grep -q "cannot be undone"'
reset
out="$(sh "$S" format f2fs --confirm "erase userdata" 2>&1)"; rc=$?
check "--confirm formats f2fs" '[ $rc -eq 0 ] && grep -q "^mkfs.f2fs .*/dev/sda17$" "$T/log" && ! grep -q "sda2\|sda3\|sde4" "$T/log"'

# 4. format refusals
reset; echo "$T/dev/sda17 /data ext4 rw 0 0" > "$T/mounts"
out="$(sh "$S" format --confirm "erase userdata" 2>&1)"; rc=$?
check "format refuses a mounted partition" '[ $rc -ne 0 ] && ! wrote'
reset; echo 2000000 > "$T/sys/sda17/size"
out="$(sh "$S" format --confirm "erase userdata" 2>&1)"; rc=$?
check "format refuses a too-small partition" '[ $rc -ne 0 ] && ! wrote'
reset; rm -rf "$T/sys/sda17"
out="$(sh "$S" format --confirm "erase userdata" 2>&1)"; rc=$?
check "format refuses when userdata is missing" '[ $rc -ne 0 ] && ! wrote'
reset; part sdb1 userdata 465000000
out="$(sh "$S" format --confirm "erase userdata" 2>&1)"; rc=$?
check "format refuses two partitions named userdata" '[ $rc -ne 0 ] && ! wrote'

# 5. mount
reset; android
out="$(sh "$S" mount 2>&1)"; rc=$?
check "mount refuses Android's filesystem" '[ $rc -ne 0 ] && ! grep -q "^mount" "$T/log"'
reset
out="$(sh "$S" mount 2>&1)"; rc=$?
check "mount refuses an unformatted partition" '[ $rc -ne 0 ] && ! grep -q "^mount" "$T/log"'
sh "$S" format --confirm "erase userdata" >/dev/null 2>&1
out="$(sh "$S" mount 2>&1)"; rc=$?
check "mount after format" '[ $rc -eq 0 ] && grep -q "^mount -t ext4 -o noatime .*/dev/sda17 .*/data$" "$T/log"'
out="$(sh "$S" mount 2>&1)"; rc=$?
check "second mount is a no-op" '[ $rc -eq 0 ] && [ "$(grep -c "^mount" "$T/log")" -eq 1 ]'
out="$(sh "$S" status 2>&1)"
check "status shows h3 data mounted" 'echo "$out" | grep -q "h3 data:    yes, mounted at"'
out="$(sh "$S" unmount 2>&1)"; rc=$?
check "unmount" '[ $rc -eq 0 ] && grep -q "^umount" "$T/log"'

# 5b. a blkid that reports the label but no type (BusyBox without BLKID_TYPE)
reset; mkdir -p "$T/blkid"; echo 'LABEL="h3data" UUID="1-2"' > "$T/blkid/sda17"
out="$(sh "$S" mount 2>&1)"; rc=$?
check "mount works when blkid reports no type" '[ $rc -eq 0 ] && grep -q "^mount -t ext4 -o noatime .*/dev/sda17 " "$T/log"'
reset; mkdir -p "$T/blkid"; echo 'UUID="1-2"' > "$T/blkid/sda17"
out="$(sh "$S" mount 2>&1)"; rc=$?
check "mount still refuses a filesystem without our label" '[ $rc -ne 0 ] && ! grep -q "^mount" "$T/log"'

# 6. no boot script may format
check "no init script calls format" '! grep -rn "h3-storage format\|mkfs" "$ROOT/rootfs/overlay/etc/init.d/"'

echo "h3-storage: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
