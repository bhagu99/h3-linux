#!/usr/bin/env bash
# Self-test of the boot image path with synthetic inputs: pinned AOSP
# mkbootimg + device parameters -> verify-bootimg.py must accept it, and must
# reject an image built with a wrong kernel offset.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/versions.lock"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
cd "$T"
git init -q mkb
git -C mkb remote add origin "$MKBOOTIMG_GIT"
git -C mkb fetch -q --depth 1 origin "$MKBOOTIMG_COMMIT"
git -C mkb checkout -q FETCH_HEAD
python3 - <<'EOF'
import gzip
img = bytearray(65536); img[0x38:0x3c] = b"ARM\x64"
k = gzip.compress(bytes(img)); dtb = b"\xd0\x0d\xfe\xed" + bytes(124)
open("Image.gz-dtb", "wb").write(k + dtb); open("dtb", "wb").write(dtb)
open("initramfs.img", "wb").write(gzip.compress(b"070701" + bytes(100)))
EOF
mk() { python3 mkb/mkbootimg.py --header_version "$BOOTIMG_HEADER_VERSION" --kernel Image.gz-dtb \
	--ramdisk initramfs.img --base "$BOOTIMG_BASE" --ramdisk_offset "$BOOTIMG_RAMDISK_OFFSET" \
	--second_offset "$BOOTIMG_SECOND_OFFSET" --tags_offset "$BOOTIMG_TAGS_OFFSET" \
	--pagesize "$BOOTIMG_PAGESIZE" --cmdline "$BOOTIMG_CMDLINE" "$@"; }
for C in "$ROOT"/device/*/bootimg.conf; do
	dev="$(basename "$(dirname "$C")")"
	# shellcheck source=../device/oneplus-guacamole/bootimg.conf
	. "$C"
	mk --kernel_offset "$BOOTIMG_KERNEL_OFFSET" --output good.img
	mk --kernel_offset 0x00080000 --output bad.img
	V=(python3 "$ROOT/tests/verify-bootimg.py" --conf "$C" --kernel Image.gz-dtb --ramdisk initramfs.img --dtb dtb)
	"${V[@]}" good.img >/dev/null && echo "ok   - $dev: correct image verified" \
		|| { echo "FAIL - $dev: correct image rejected"; exit 1; }
	if "${V[@]}" bad.img >/dev/null 2>&1; then echo "FAIL - $dev: wrong kernel offset accepted"; exit 1; fi
	echo "ok   - $dev: wrong kernel offset rejected"
done
