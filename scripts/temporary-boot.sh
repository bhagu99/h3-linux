#!/usr/bin/env bash
# Boot H3 Linux on a supported phone WITHOUT writing anything to it.
#
# `fastboot boot` loads boot.img into RAM and runs it once. Rebooting the
# phone (hold Power ~10 s) returns to whatever is installed. No partition,
# slot or bootloader setting is changed.
#
# Requirements: unlocked bootloader, phone in fastboot mode (docs/INSTALL.md
# lists the key combination per device; `adb reboot bootloader` also works),
# USB cable, fastboot on this computer.
#
# The target device is read from boot.img.json (written by
# build-boot-image.sh). If H3_DEVICE is set too, it must match.
#
#   scripts/temporary-boot.sh [path/to/boot.img] [--yes]
requested_device="${H3_DEVICE:-}"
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
	img_device=$("$PYTHON" -c "import json,sys;print(json.load(open(sys.argv[1])).get('device',''))" "$IMG.json")
else
	warn "no $IMG.json next to the image: it was not verified by build-boot-image.sh"
	img_device=""
fi

# Which phone this image is for.
if [ -n "$img_device" ]; then
	[ -z "$requested_device" ] || [ "$requested_device" = "$img_device" ] \
		|| die "$IMG was built for $img_device, but H3_DEVICE=$requested_device"
	H3_DEVICE="$img_device"
elif [ -z "$requested_device" ]; then
	die "cannot tell which device $IMG is for: set H3_DEVICE (one of: $(h3_devices | tr '\n' ' '))"
fi
H3_DEVICE_DIR="$H3_ROOT/device/$H3_DEVICE"
[ -f "$H3_DEVICE_DIR/device.conf" ] || die "unknown device $H3_DEVICE"
# shellcheck source=../device/oneplus-guacamole/device.conf
. "$H3_DEVICE_DIR/device.conf"
log "image is for the $DEVICE_NAME ($DEVICE_CODENAME)"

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
  * If the phone stays in fastboot mode after "Booting OKAY", the dtbo
    partition of this slot is in the way: docs/INSTALL.md, "Prepare a slot".
    If you prepared a slot before, the bootloader may have left it: run
    "fastboot set_active <prepared slot>", "fastboot reboot bootloader", retry.
  * H3 Linux Phase 1 is experimental and unverified on hardware.
  * The screen may stay black or show the bootloader splash (the OnePlus 6T
    should show the kernel console): the sign of life is a new USB network
    device on this computer (host address 172.16.42.2).
  * To get back: hold Power for ~10 seconds. The phone reboots normally.
EOF
if [ "$yes" != 1 ]; then
	read -r -p "Is this phone a $DEVICE_NAME ($DEVICE_CODENAME)? Type 'boot' to continue: " ans
	[ "$ans" = boot ] || die "aborted"
fi
fastboot boot "$IMG"
cat <<'EOF'

Sent. Next steps (see docs/INSTALL.md, "Phase 1 acceptance"):
  1. Wait ~30-60 s for the USB network device (RNDIS) to appear.
  2. scripts/collect-report.sh     # downloads the device's idle report
  3. telnet 172.16.42.1            # root shell (no password, USB only)
EOF
