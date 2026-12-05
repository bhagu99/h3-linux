#!/usr/bin/env bash
# Copy the OEM-signed firmware H3 Linux needs from YOUR phone (running
# Android, USB debugging on) into ./firmware/ (git-ignored). The files are
# proprietary: never commit, upload or publish them.
#
#   scripts/extract-firmware.sh [component...]   # e.g. gpu modem; default all
. "$(dirname "$0")/lib.sh"
need adb
find_python
DEST="${H3_FIRMWARE_DIR:-$H3_ROOT/firmware}"
MANIFEST="$H3_DEVICE_DIR/firmware-manifest.json"
adbx get-state >/dev/null 2>&1 || die "no Android device over adb"

has_root=0
adbx shell 'su -c id' 2>/dev/null | grep -q 'uid=0' && has_root=1

# lines: <target path> <android glob>
"$PYTHON" - "$MANIFEST" "$@" <<'EOF' |
import json, sys
m = json.load(open(sys.argv[1])); want = set(sys.argv[2:])
for f in m["files"]:
    if f.get("redistributable", True):
        continue
    if want and not any(w in f["component"] for w in want):
        continue
    for src in f.get("android_source", []):
        print(f["path"], src)
EOF
while read -r target glob; do
	dir="$DEST/$(dirname "$target")"
	mkdir -p "$dir"
	files=$(adbx shell "ls $glob 2>/dev/null" | tr -d '\r')
	if [ -z "$files" ] && [ "$has_root" = 1 ]; then
		files=$(adbx shell "su -c 'ls $glob' 2>/dev/null" | tr -d '\r')
	fi
	if [ -z "$files" ]; then
		warn "not found (or not readable without root): $glob"
		continue
	fi
	for f in $files; do
		# An .mdt header is stored under the name the device tree asks for
		# (e.g. a630_zap.mdt -> a630_zap.mbn); split segments keep theirs.
		name="$(basename "$f")" tname="$(basename "$target")"
		[ "$name" = "${tname%.*}.mdt" ] && name="$tname"
		if [ "$has_root" = 1 ]; then
			adbx exec-out "su -c 'cat $f'" > "$dir/$name"
		else
			adbx pull "$f" "$(host_path "$dir/$name")" >/dev/null
		fi
		[ -s "$dir/$name" ] && log "got $f -> $(dirname "$target")/$name" || warn "failed: $f"
	done
done
(cd "$DEST" && find . -type f -exec sha256sum {} + | sort -k2 > SHA256SUMS) 2>/dev/null
log "firmware in $DEST (keep private). Build with: H3_FIRMWARE_DIR=$DEST scripts/build-rootfs.sh"
