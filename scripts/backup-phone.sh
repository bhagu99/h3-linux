#!/usr/bin/env bash
# Copy everything an unrooted Android phone shares over USB to this computer,
# before unlocking the bootloader erases it. Read-only: nothing on the phone
# is changed, moved or deleted.
#
#   scripts/backup-phone.sh [destination] [--no-apks] [--no-hash]
#
# Copies:
#   internal-storage/  the whole internal storage (/storage/emulated/0):
#                      DCIM, Pictures, Movies, Music, Download, Documents,
#                      Android/media (e.g. WhatsApp photos), ...
#   apks/<package>/    the APK files of apps you installed (not app data)
#   packages.txt, device-info.txt, phone-files.txt (inventory of the phone)
#   SHA256SUMS         checksums of the copy (skip with --no-hash)
#
# Without root it CANNOT copy: app private data (chats, game saves, app
# settings), SMS, call log, contacts, Wi-Fi passwords. Back those up with
# the apps themselves or Google sync first (docs/INSTALL.md, "Back up").
#
# Re-running with the same destination only fetches what is still missing.
# Every file is checked against the phone's size list; anything that could
# not be copied is listed in not-copied.txt.
. "$(dirname "$0")/lib.sh"
need adb find sort awk

DEST="" apks=1 hash=1
for a in "$@"; do
	case "$a" in
	--no-apks) apks=0 ;;
	--no-hash) hash=0 ;;
	-h|--help) sed -n '2,22p' "$0"; exit 0 ;;
	-*) die "unknown option $a" ;;
	*) DEST="$a" ;;
	esac
done
SRC=/storage/emulated/0

# --- 1. Exactly one phone, USB debugging authorised ---------------------------
mapfile -t devs < <(adbx devices | tr -d '\r' | awk 'NR > 1 && NF >= 2 {print $1, $2}')
[ ${#devs[@]} -gt 0 ] || die "no phone found: connect the cable, enable USB debugging, accept the prompt"
[ ${#devs[@]} -eq 1 ] || die "more than one device connected: ${devs[*]}"
case "${devs[0]#* }" in
device) ;;
unauthorized) die "the phone has not authorised this computer: unlock it and accept the USB debugging prompt" ;;
*) die "phone state is '${devs[0]#* }' (it must be booted into Android with USB debugging on)" ;;
esac
psh() { adbx shell "$@" | tr -d '\r'; }
model="$(psh getprop ro.product.model)"
serial="$(adbx get-serialno | tr -d '\r')"
log "phone: ${model:-unknown} (serial $serial, Android $(psh getprop ro.build.version.release))"

if [ -z "$DEST" ]; then
	DEST="$H3_ROOT/backup/phone-$(printf '%s' "${model:-android}" | tr -c 'A-Za-z0-9' '-')-$(date +%Y%m%d)"
fi
mkdir -p "$DEST/internal-storage"
DEST="$(cd "$DEST" && pwd)"
log "backup folder: $(host_path "$DEST")"

# --- 2. Inventory of the phone ------------------------------------------------
psh getprop > "$DEST/device-info.txt"
psh pm list packages -3 -f > "$DEST/packages.txt" || true
# "<size> <path>" for every file in internal storage (toybox find + stat).
log "listing internal storage (can take a minute)"
psh "find $SRC/ -type f -exec stat -c '%s %n' {} + 2>/dev/null" |
	sed "s# $SRC//*# #" | sort -k2 > "$DEST/phone-files.txt"
nfiles=$(wc -l < "$DEST/phone-files.txt")
nbytes=$(awk '{s += $1} END {printf "%.0f", s}' "$DEST/phone-files.txt")
log "internal storage: $nfiles files, $((nbytes / 1048576)) MiB"
[ "$nfiles" -gt 0 ] || warn "no files listed: is the phone unlocked (screen on, past the lock screen)?"

free_kb=$(df -Pk "$DEST" | awk 'NR == 2 {print $4}')
if [ -n "$free_kb" ] && [ $((nbytes / 1024 + 1048576)) -gt "$free_kb" ]; then
	die "not enough space: need about $((nbytes / 1048576 + 1024)) MiB, $((free_kb / 1024)) MiB free at $(host_path "$DEST")"
fi

# --- 3. Copy: whole top-level folders first, then file by file what's missing --
local_index() {
	(cd "$DEST/internal-storage" && find . -type f -printf '%s %P\n') | sort -k2 > "$DEST/.local-files.txt"
}
missing() { # files whose path or size differs from the phone's list
	local_index
	awk 'NR == FNR {sz[substr($0, length($1) + 2)] = $1; next}
	     {p = substr($0, length($1) + 2); if (sz[p] != $1) print}' \
		"$DEST/.local-files.txt" "$DEST/phone-files.txt"
}

connected() { [ "$(adbx get-state </dev/null 2>/dev/null | tr -d '\r')" = device ]; }
# Block until the phone is back (cable knocked, phone locked or asleep, USB
# debugging prompt shown again). Gives up after 30 minutes.
wait_phone() {
	connected && return 0
	echo >&2
	warn "the phone is no longer connected. Check the cable, unlock the phone and accept"
	warn "\"Allow USB debugging?\" if it appears. Waiting for it (Ctrl+C to stop; running"
	warn "this again later continues where it stopped)."
	local deadline=$((SECONDS + 1800))
	until connected; do
		[ "$SECONDS" -lt "$deadline" ] || die "the phone did not come back within 30 minutes. Run this again to continue."
		sleep "${H3_WAIT_SECONDS:-3}"
	done
	log "phone connected again, continuing"
}
# adb pull that survives disconnections: if it failed because the phone went
# away, wait for it and try again.
pull_retry() {
	for _ in 1 2 3 4 5; do
		adbx pull "$@" </dev/null >/dev/null 2>>"$DEST/adb-errors.log" && return 0
		connected && return 1 # a real per-file error
		wait_phone
	done
	return 1
}

log "keep the phone unlocked and on the cable until this finishes. If it locks or"
log "sleeps, adb loses it: turn on Developer options > Stay awake, or set a long"
log "screen timeout. If the phone drops off anyway, this waits for it to come back."
# A folder is copied in one go only when none of its files are here yet (first
# run). A partly copied folder (an earlier run was cut off) is completed file
# by file below, so nothing already copied is sent again.
missing > "$DEST/.missing.txt"
mapfile -t top < <(psh ls -A1 "$SRC/")
for e in "${top[@]}"; do
	[ -n "$e" ] || continue
	if [ -e "$DEST/internal-storage/$e" ]; then
		n_all=$(awk -v t="$e" '{p = substr($0, length($1) + 2); sub("/.*", "", p)} p == t' "$DEST/phone-files.txt" | wc -l)
		n_gone=$(awk -v t="$e" '{p = substr($0, length($1) + 2); sub("/.*", "", p)} p == t' "$DEST/.missing.txt" | wc -l)
		[ "$n_gone" -gt 0 ] && [ "$n_gone" -eq "$n_all" ] || continue
	fi
	wait_phone
	log "copying $e"
	if ! adbx pull -a "$SRC/$e" "$(host_path "$DEST/internal-storage")/" >/dev/null 2>>"$DEST/adb-errors.log"; then
		warn "$e: not everything copied in one go, the rest is fetched file by file"
		wait_phone
	fi
done

missing > "$DEST/.missing.txt"
if [ -s "$DEST/.missing.txt" ]; then
	log "copying $(wc -l < "$DEST/.missing.txt") remaining files one by one"
	while read -r _size rel; do
		mkdir -p "$DEST/internal-storage/$(dirname "$rel")"
		pull_retry -a "$SRC/$rel" "$(host_path "$DEST/internal-storage/$rel")" || true
	done < "$DEST/.missing.txt"
fi
missing > "$DEST/not-copied.txt"
rm -f "$DEST/.missing.txt"

# --- 4. App packages (APKs only: app data needs root) -------------------------
if [ "$apks" = 1 ]; then
	mapfile -t pkgs < <(psh pm list packages -3 | sed -n 's/^package://p' | sort)
	log "copying the APKs of ${#pkgs[@]} installed apps"
	for p in "${pkgs[@]}"; do
		mkdir -p "$DEST/apks/$p"
		psh pm path "$p" | sed -n 's/^package://p' | while read -r apk; do
			[ -s "$DEST/apks/$p/$(basename "$apk")" ] && continue
			pull_retry "$apk" "$(host_path "$DEST/apks/$p/$(basename "$apk")")" || warn "could not copy $p ($apk)"
		done
	done
fi

# --- 5. Checksums and summary -------------------------------------------------
if [ "$hash" = 1 ]; then
	log "writing SHA256SUMS (reads the whole backup once)"
	(cd "$DEST" && find internal-storage apks -type f -print0 2>/dev/null | sort -z | xargs -0 -r sha256sum) > "$DEST/SHA256SUMS"
fi
rm -f "$DEST/.local-files.txt"

bad=$(wc -l < "$DEST/not-copied.txt")
echo
echo "Backup of ${model:-the phone} in $(host_path "$DEST")"
echo "  internal storage: $((nfiles - bad)) of $nfiles files copied and size-checked"
[ "$apks" = 1 ] && echo "  apps: APKs in apks/ (${#pkgs[@]} packages; app data is not included)"
if [ "$bad" -gt 0 ]; then
	echo "  NOT COPIED: $bad files, listed in not-copied.txt. Common cause on Windows:"
	echo "  names containing : * ? \" < > | or ending in a dot or space. Rename them on"
	echo "  the phone (or zip them there) and run this script again."
	exit 1
fi
echo "  every listed file was copied. Not included (needs root): app data, SMS,"
echo "  call log, contacts. Check those are backed up by Google or the apps."
