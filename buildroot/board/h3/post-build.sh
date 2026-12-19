#!/usr/bin/env bash
# Buildroot post-build hook. $1 = TARGET_DIR.
# Environment (set by scripts/build-rootfs.sh):
#   H3_ROOT              repository root
#   H3_DEVICE, H3_DEVICE_DIR  target device (device/<device>/)
#   H3_KERNEL_MODULES    path to out/kernel/modules.tar.gz (optional)
#   H3_KERNEL_RELEASE    kernel release string (optional)
#   H3_FIRMWARE_DIR      user-extracted device firmware (optional, LOCAL ONLY:
#                        OEM-signed blobs must never end up in public artifacts)
#   H3_AUTHORIZED_KEYS   SSH public keys for root (optional)
set -euo pipefail
TARGET="$1"
: "${H3_ROOT:?H3_ROOT not set (run scripts/build-rootfs.sh)}"

# Kernel modules (built by scripts/build-kernel.sh, depmod already run).
if [ -n "${H3_KERNEL_MODULES:-}" ]; then
	[ -f "$H3_KERNEL_MODULES" ] || { echo "missing $H3_KERNEL_MODULES" >&2; exit 1; }
	rm -rf "$TARGET/lib/modules"
	tar -xzf "$H3_KERNEL_MODULES" -C "$TARGET"
fi

# Device-side tools shipped as scripts.
install -D -m 0755 "$H3_ROOT/diagnostics/h3-diag"           "$TARGET/usr/bin/h3-diag"
install -D -m 0755 "$H3_ROOT/benchmarks/h3-bench"           "$TARGET/usr/bin/h3-bench"
install -D -m 0755 "$H3_ROOT/benchmarks/h3-llm-check"      "$TARGET/usr/bin/h3-llm-check"
install -D -m 0755 "$H3_ROOT/benchmarks/h3-sd-check"       "$TARGET/usr/bin/h3-sd-check"
install -D -m 0755 "$H3_ROOT/scripts/device/h3-profile"     "$TARGET/usr/bin/h3-profile"
install -D -m 0755 "$H3_ROOT/scripts/device/h3-swap"        "$TARGET/usr/bin/h3-swap"
install -D -m 0755 "$H3_ROOT/scripts/device/h3-storage"     "$TARGET/usr/bin/h3-storage"
install -D -m 0755 "$H3_ROOT/scripts/device/h3-wifi"        "$TARGET/usr/bin/h3-wifi"
install -D -m 0755 "$H3_ROOT/scripts/device/h3-gpu"         "$TARGET/usr/bin/h3-gpu"
install -D -m 0755 "$H3_ROOT/inference/minimax-h3/h3-generate" "$TARGET/usr/bin/h3-generate"

# vulkan-tools/-headers install the API registry (validusage.json, vk.xml:
# 13 MB) that nothing on the phone reads.
rm -rf "$TARGET/usr/share/vulkan/registry"

# Optional user-supplied firmware (never set in CI).
if [ -n "${H3_FIRMWARE_DIR:-}" ]; then
	echo "post-build: adding device firmware from $H3_FIRMWARE_DIR (do NOT publish this image)" >&2
	mkdir -p "$TARGET/lib/firmware"
	cp -a "$H3_FIRMWARE_DIR"/. "$TARGET/lib/firmware/"
	touch "$TARGET/etc/h3-contains-oem-firmware"
fi

# Optional SSH keys.
if [ -n "${H3_AUTHORIZED_KEYS:-}" ]; then
	install -D -m 0600 "$H3_AUTHORIZED_KEYS" "$TARGET/root/.ssh/authorized_keys"
	chmod 0700 "$TARGET/root/.ssh"
fi

# Build identification, read by h3-diag.
: "${H3_DEVICE_DIR:?H3_DEVICE_DIR not set (run scripts/build-rootfs.sh)}"
# shellcheck source=../../../versions.lock
. "$H3_ROOT/versions.lock"
# shellcheck source=../../../device/oneplus-guacamole/device.conf
. "$H3_DEVICE_DIR/device.conf"
{
	echo "H3_DEVICE=${H3_DEVICE:-unknown}"
	echo "H3_PHASE=${H3_PHASE:-1}"
	echo "H3_GIT_REV=$(git -C "$H3_ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)"
	echo "KERNEL_TAG=$KERNEL_TAG"
	echo "KERNEL_RELEASE=${H3_KERNEL_RELEASE:-unknown}"
	echo "BUILDROOT_TAG=$BUILDROOT_TAG"
	echo "SDCPP_COMMIT=$SDCPP_COMMIT"
} > "$TARGET/etc/h3-release"
