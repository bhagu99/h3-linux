#!/usr/bin/env bash
# Package out/kernel/Image.gz-dtb + out/rootfs/initramfs.img into an Android
# boot image for H3_DEVICE (device/<device>/), using AOSP mkbootimg
# (pinned) and the parameters in device/<device>/bootimg.conf. The result is verified by
# tests/verify-bootimg.py before it is accepted.
#
# Outputs: out/boot.img, out/boot.img.json (parsed header)
. "$(dirname "$0")/lib.sh"
need git python3
load_bootimg_conf

KERNEL="${H3_KERNEL_IMAGE:-$H3_OUT/kernel/Image.gz-dtb}"
RAMDISK="${H3_RAMDISK:-$H3_OUT/rootfs/initramfs.img}"
DTB="$H3_OUT/kernel/$(basename "$BOOTIMG_DTB")"
OUT="$H3_OUT/boot.img"
[ -s "$KERNEL" ] || die "missing $KERNEL (run scripts/build-kernel.sh)"
[ -s "$RAMDISK" ] || die "missing $RAMDISK (run scripts/build-rootfs.sh)"
[ "$BOOTIMG_APPEND_DTB" = true ] || die "only appended-DTB boot images are implemented"
[ -n "${H3_KERNEL_IMAGE:-}" ] || require_same_device "$H3_OUT/kernel/kernel-manifest.json"
[ -n "${H3_RAMDISK:-}" ] || require_same_device "$H3_OUT/rootfs/rootfs-manifest.json"

MKB="$H3_BUILD/mkbootimg"
git_fetch_pinned "$MKBOOTIMG_GIT" "$MKB" "$MKBOOTIMG_COMMIT" "$MKBOOTIMG_COMMIT"

python3 "$MKB/mkbootimg.py" \
	--header_version "$BOOTIMG_HEADER_VERSION" \
	--kernel "$KERNEL" \
	--ramdisk "$RAMDISK" \
	--base "$BOOTIMG_BASE" \
	--kernel_offset "$BOOTIMG_KERNEL_OFFSET" \
	--ramdisk_offset "$BOOTIMG_RAMDISK_OFFSET" \
	--second_offset "$BOOTIMG_SECOND_OFFSET" \
	--tags_offset "$BOOTIMG_TAGS_OFFSET" \
	--pagesize "$BOOTIMG_PAGESIZE" \
	--cmdline "$BOOTIMG_CMDLINE" \
	--output "$OUT"

python3 "$H3_ROOT/tests/verify-bootimg.py" "$OUT" \
	--conf "$H3_DEVICE_DIR/bootimg.conf" --kernel "$KERNEL" --ramdisk "$RAMDISK" \
	--dtb "$DTB" --json "$OUT.json" --device "$H3_DEVICE"

rsize=$(stat -c %s "$RAMDISK")
if [ -n "${BOOT_RAMDISK_KNOWN_BAD:-}" ] && [ "$rsize" -ge "$BOOT_RAMDISK_KNOWN_BAD" ]; then
	die "ramdisk is $rsize bytes; this phone's bootloader does not start $BOOT_RAMDISK_KNOWN_BAD" \
		"(see $H3_DEVICE_DIR/bootimg.conf). Remove something from the image."
fi
if [ -n "${BOOT_RAMDISK_KNOWN_GOOD:-}" ] && [ "$rsize" -gt "$BOOT_RAMDISK_KNOWN_GOOD" ]; then
	warn "ramdisk is $rsize bytes, above the largest size known to boot on this phone" \
		"($BOOT_RAMDISK_KNOWN_GOOD). It may not start: test it, then update bootimg.conf."
fi
log "ramdisk: $rsize bytes"
size=$(stat -c %s "$OUT")
if [ "$size" -gt "$BOOT_PARTITION_SIZE" ]; then
	warn "boot.img is $size bytes, larger than the boot partition ($BOOT_PARTITION_SIZE)." \
		"It can still be tried with 'fastboot boot' (RAM) but can never be flashed."
fi
log "boot.img ($DEVICE_NAME): $size bytes, sha256 $(sha256_file "$OUT")"
