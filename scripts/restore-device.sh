#!/usr/bin/env bash
# Backup and restore helpers. H3 Linux never modifies modem, persist, EFS,
# calibration or other firmware partitions; only boot/dtbo/vbmeta are ever
# backed up or restored here.
#
#   scripts/restore-device.sh backup         # Android, rooted: dump boot/dtbo/vbmeta (both slots)
#   scripts/restore-device.sh reboot         # leave a temporary H3 boot (fastboot or H3 shell)
#   scripts/restore-device.sh restore [slot] # fastboot: re-flash the backed-up images
#   scripts/restore-device.sh status
#
# After a temporary boot (scripts/temporary-boot.sh) NOTHING needs restoring:
# a reboot returns to the installed system.
. "$(dirname "$0")/lib.sh"
BACKUP="${H3_BACKUP_DIR:-$H3_ROOT/backup}"
PARTS=(boot dtbo vbmeta)

backup() {
	need adb sha256sum
	adbx get-state >/dev/null 2>&1 || die "no Android device over adb (enable USB debugging)"
	adbx shell 'su -c id' 2>/dev/null | grep -q 'uid=0' || \
		die "root (su) is required to read partitions; without root, keep the stock/LineageOS image file you flashed instead"
	mkdir -p "$BACKUP"
	for p in "${PARTS[@]}"; do
		for s in a b; do
			f="$BACKUP/${p}_$s.img"
			log "reading ${p}_$s (read-only dd on the phone)"
			adbx exec-out "su -c 'dd if=/dev/block/by-name/${p}_$s bs=1M 2>/dev/null'" > "$f"
			[ -s "$f" ] || die "empty dump for ${p}_$s"
		done
	done
	(cd "$BACKUP" && sha256sum ./*.img > SHA256SUMS)
	log "backup complete in $BACKUP; copy it somewhere safe (it is device-specific)"
}

restore() {
	need fastboot sha256sum
	local slot="${1:-}"
	[ -f "$BACKUP/SHA256SUMS" ] || die "no backup in $BACKUP"
	(cd "$BACKUP" && sha256sum -c --quiet SHA256SUMS) || die "backup checksum mismatch"
	[ -n "$slot" ] || slot=$(fastboot getvar current-slot 2>&1 | awk -F': ' '$1 == "current-slot" {print $2}')
	case "$slot" in a|b) ;; *) die "cannot determine slot (pass a or b)" ;; esac
	echo "This will flash boot_$slot, dtbo_$slot and vbmeta_$slot from $BACKUP."
	read -r -p "Type 'restore $slot' to continue: " ans
	[ "$ans" = "restore $slot" ] || die "aborted"
	for p in "${PARTS[@]}"; do
		fastboot flash "${p}_$slot" "$BACKUP/${p}_$slot.img"
	done
	log "restored slot $slot; reboot with: fastboot reboot"
}

case "${1:-}" in
backup) backup ;;
restore) shift; restore "$@" ;;
reboot)
	if command -v fastboot >/dev/null && [ -n "$(fastboot devices)" ]; then fastboot reboot
	else echo "In the H3 shell run 'reboot', or hold Power for ~10 s."; fi ;;
status)
	command -v adb >/dev/null && adb devices
	command -v fastboot >/dev/null && fastboot devices
	ls -l "$BACKUP" 2>/dev/null || echo "no backup in $BACKUP" ;;
*) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
