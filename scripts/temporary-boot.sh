#!/usr/bin/env bash
# Boot H3 Linux on the OnePlus 7 Pro WITHOUT writing anything to the phone.
#
# `fastboot boot` loads boot.img into RAM and runs it once. Rebooting the
# phone (hold Power ~10 s) returns to whatever is installed. No partition,
# slot or bootloader setting is changed.
#
# Requirements: unlocked bootloader, phone in fastboot mode (power off, then
# hold Volume Up + Volume Down + Power), USB cable, fastboot on this computer.
#
#   scripts/temporary-boot.sh [path/to/boot.img] [--yes]
. "$(dirname "$0")/lib.sh"
need fastboot sha256sum
find_python

IMG="$H3_OUT/boot.img" yes=0
for a in "$@"; do
	case "$a" in --yes) yes=1 ;; *) IMG="$a" ;; esac
done
[ -f "$IMG" ] || die "boot image not found: $IMG"

# Integrity: must match the header-verified manifest written at build time.
if [ -f "$IMG.json" ]; then
	want=$("$PYTHON" -c "import json,sys;print(json.load(open(sys.argv[1]))['sha256'])" "$IMG.json")
	[ "$(sha256_file "$IMG")" = "$want" ] || die "$IMG does not match $IMG.json (corrupt or replaced)"
else
	warn "no $IMG.json next to the image: it was not verified by build-boot-image.sh"
fi

devs=$(fastboot devices | awk 'NF {print $1}')
[ -n "$devs" ] || die "no device in fastboot mode"
[ "$(echo "$devs" | wc -l)" -eq 1 ] || die "more than one fastboot device connected"

getvar() { fastboot getvar "$1" 2>&1 | awk -F': ' -v k="$1" '$1 == k {print $2; exit}'; }
product=$(getvar product)
unlocked=$(getvar unlocked)
slot=$(getvar current-slot)
echo "fastboot device: serial=$devs product=${product:-?} unlocked=${unlocked:-?} current-slot=${slot:-?}"

[ "$unlocked" = yes ] || die "bootloader is not unlocked (see docs/INSTALL.md); refusing"
cat <<EOF

About to run: fastboot boot $IMG
  * RAM-only: nothing is flashed, the current slot ($slot) is untouched.
  * H3 Linux Phase 1 is experimental and unverified on hardware.
  * The screen may stay black or show the bootloader splash: watch for a
    new USB network device instead (host address 172.16.42.2).
  * To get back: hold Power for ~10 seconds. The phone reboots normally.
EOF
if [ "$yes" != 1 ]; then
	read -r -p "Is this a OnePlus 7 Pro (guacamole)? Type 'boot' to continue: " ans
	[ "$ans" = boot ] || die "aborted"
fi
fastboot boot "$IMG"
cat <<'EOF'

Sent. Next steps (see docs/INSTALL.md, "Phase 1 acceptance"):
  1. Wait ~30-60 s for the USB network device (RNDIS) to appear.
  2. scripts/collect-report.sh     # downloads the device's idle report
  3. telnet 172.16.42.1            # root shell (no password, USB only)
EOF
