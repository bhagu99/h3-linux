#!/usr/bin/env bash
# Build the H3 Linux root filesystem with Buildroot.
#
#   scripts/build-rootfs.sh                        # H3_DEVICE (default oneplus-guacamole)
#   H3_DEVICE=oneplus-fajita scripts/build-rootfs.sh
#   H3_BR_FRAGMENTS="gpu-vulkan inference" scripts/build-rootfs.sh
#
# Inputs:  out/kernel/modules.tar.gz (run build-kernel.sh first, or set
#          H3_ALLOW_NO_MODULES=1 to build without kernel modules)
# Outputs: out/rootfs/initramfs.img (gzip cpio), out/rootfs/rootfs.img (ext4),
#          out/rootfs/buildroot.config, out/rootfs/rootfs-manifest.json
#
# Optional, LOCAL builds only (never in CI or public artifacts):
#   H3_FIRMWARE_DIR=./firmware   bake user-extracted device firmware in
#   H3_AUTHORIZED_KEYS=~/.ssh/id_ed25519.pub
. "$(dirname "$0")/lib.sh"
need git make gcc g++ patch rsync cpio unzip bc file wget perl python3

BR="$H3_BUILD/buildroot/src"
O="$H3_BUILD/buildroot/output"
OUT="$H3_OUT/rootfs"
EXT="$H3_ROOT/buildroot"
export BR2_DL_DIR="${BR2_DL_DIR:-$H3_ROOT/dl}"

# --- 1. Pinned Buildroot + H3 patches ---------------------------------------
git_fetch_pinned "$BUILDROOT_GIT" "$BR" "refs/tags/$BUILDROOT_TAG" "$BUILDROOT_COMMIT"
git -C "$BR" checkout -q --force "$BUILDROOT_COMMIT"
git -C "$BR" clean -qfdx
for p in "$EXT"/patches/*.patch; do
	log "applying $(basename "$p")"
	git -C "$BR" apply "$p" || die "Buildroot patch failed: $p"
done

# --- 2. Assemble and validate the configuration -----------------------------
CONFIGS=("$EXT/configs/h3_defconfig" "$H3_DEVICE_DIR/buildroot.config")
for f in ${H3_BR_FRAGMENTS:-}; do
	[ -f "$EXT/configs/fragments/$f.config" ] || die "unknown fragment: $f"
	CONFIGS+=("$EXT/configs/fragments/$f.config")
done
bash "$H3_ROOT/scripts/check-br-defconfig.sh" "$BR" "$EXT" "${CONFIGS[@]}"
mkdir -p "$O" "$OUT"
cat "${CONFIGS[@]}" > "$O/h3_defconfig"
make -C "$BR" O="$O" BR2_EXTERNAL="$EXT" BR2_DEFCONFIG="$O/h3_defconfig" defconfig
# Kconfig silently drops options whose dependencies are unmet: verify.
bash "$H3_ROOT/scripts/check-kconfig.sh" "${CONFIGS[@]}" "$O/.config"

# Files created on Windows checkouts may lack the executable bit.
chmod +x "$EXT/board/h3/post-build.sh" "$H3_ROOT"/rootfs/overlay/etc/init.d/* \
	"$H3_ROOT"/scripts/device/* "$H3_ROOT/diagnostics/h3-diag" "$H3_ROOT/benchmarks/h3-bench" "$H3_ROOT/benchmarks/h3-llm-check" "$H3_ROOT/benchmarks/h3-sd-check"

# --- 3. Kernel modules ---------------------------------------------------------
export H3_ROOT H3_PHASE H3_DEVICE H3_DEVICE_DIR
if [ -f "$H3_OUT/kernel/modules.tar.gz" ]; then
	require_same_device "$H3_OUT/kernel/kernel-manifest.json"
	export H3_KERNEL_MODULES="$H3_OUT/kernel/modules.tar.gz"
	H3_KERNEL_RELEASE="$(cat "$H3_OUT/kernel/kernel.release")"
	export H3_KERNEL_RELEASE
elif [ "${H3_ALLOW_NO_MODULES:-0}" = 1 ]; then
	warn "building without kernel modules (H3_ALLOW_NO_MODULES=1)"
else
	die "out/kernel/modules.tar.gz missing: run scripts/build-kernel.sh first"
fi
if [ -n "${H3_FIRMWARE_DIR:-}" ]; then
	warn "baking device firmware from $H3_FIRMWARE_DIR: do NOT publish this image"
	export H3_FIRMWARE_DIR
fi
[ -n "${H3_AUTHORIZED_KEYS:-}" ] && export H3_AUTHORIZED_KEYS

# --- 4. Build ------------------------------------------------------------------
SOURCE_DATE_EPOCH="$(commit_epoch "$BR")"
export SOURCE_DATE_EPOCH
make -C "$BR" O="$O" -j"$H3_JOBS"

# --- 5. Collect ----------------------------------------------------------------
cp "$O/images/rootfs.cpio.gz" "$OUT/initramfs.img"
cp "$O/images/rootfs.ext4" "$OUT/rootfs.img"
cp "$O/.config" "$OUT/buildroot.config"
python3 - "$OUT" "$BUILDROOT_TAG" "$H3_PHASE" "${H3_BR_FRAGMENTS:-}" "${H3_FIRMWARE_DIR:+yes}" <<'EOF'
import hashlib, json, os, sys
out, tag, phase, frags, fw = sys.argv[1:]
files = {n: {"size": os.path.getsize(os.path.join(out, n)),
             "sha256": hashlib.sha256(open(os.path.join(out, n), "rb").read()).hexdigest()}
         for n in sorted(os.listdir(out)) if n.endswith(".img")}
json.dump({"device": os.environ["H3_DEVICE"], "buildroot_tag": tag, "h3_phase": int(phase), "fragments": frags.split(),
           "contains_oem_firmware": fw == "yes", "files": files},
          open(os.path.join(out, "rootfs-manifest.json"), "w"), indent=2)
EOF
log "initramfs.img: $(du -h "$OUT/initramfs.img" | cut -f1); rootfs.img: $(du -h "$OUT/rootfs.img" | cut -f1)"
