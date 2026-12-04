#!/usr/bin/env bash
# Package out/kernel/Image.gz-dtb + out/rootfs/initramfs.img into an Android
# boot image for the OnePlus 7 Pro, using AOSP mkbootimg (pinned) and the
# parameters in device/<device>/bootimg.conf. The result is verified by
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
	--dtb "$DTB" --json "$OUT.json"

size=$(stat -c %s "$OUT")
if [ "$size" -gt "$BOOT_PARTITION_SIZE" ]; then
	warn "boot.img is $size bytes, larger than the boot partition ($BOOT_PARTITION_SIZE)." \
		"It can still be tried with 'fastboot boot' (RAM) but can never be flashed."
fi
log "boot.img: $size bytes, sha256 $(sha256_file "$OUT")"
