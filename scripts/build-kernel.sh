#!/usr/bin/env bash
# Build the H3 Linux kernel, device tree and modules for H3_DEVICE
# (device/<device>/device.conf pins the tree; default oneplus-guacamole).
#
#   scripts/build-kernel.sh                          # Phase 1 patches only
#   H3_PHASE=3 scripts/build-kernel.sh               # also phase 2 and 3 patches
#   H3_DEVICE=oneplus-fajita scripts/build-kernel.sh # OnePlus 6T
#
# Outputs (in $H3_OUT/kernel):
#   Image.gz, Image.gz-dtb, <soc>-oneplus-<codename>.dtb, modules.tar.gz,
#   kernel.config, kernel.release, kernel-manifest.json
#
# Host requirements: git clang lld llvm (version from versions.lock) make
# flex bison bc perl python3 pahole openssl headers, libelf headers.
. "$(dirname "$0")/lib.sh"

LLVM_SUFFIX="${KERNEL_LLVM_SUFFIX}"
need git make flex bison bc perl python3 tar gzip sha512sum \
	"clang$LLVM_SUFFIX" "ld.lld$LLVM_SUFFIX" "llvm-ar$LLVM_SUFFIX"

SRC="$H3_BUILD/kernel/src"
PMA="$H3_BUILD/kernel/pmaports"
OBJ="$H3_BUILD/kernel/obj"
OUT="$H3_OUT/kernel"
MAKEFLAGS_KERNEL=(ARCH=arm64 "LLVM=$LLVM_SUFFIX" O="$OBJ" -j"$H3_JOBS")

# --- 1. Sources --------------------------------------------------------------
git_fetch_pinned "$KERNEL_GIT" "$SRC" "refs/tags/$KERNEL_TAG" "$KERNEL_COMMIT"

if [ ! -d "$PMA/.git" ]; then
	mkdir -p "$PMA"
	git -C "$PMA" init -q
	git -C "$PMA" remote add origin "$PMAPORTS_GIT"
fi
if ! git -C "$PMA" cat-file -e "$PMAPORTS_COMMIT^{commit}" 2>/dev/null; then
	log "fetching pmaports $PMAPORTS_COMMIT (kernel config only)"
	retry git -C "$PMA" fetch -q --depth 1 --filter=blob:none origin "$PMAPORTS_COMMIT"
fi
BASE_CONFIG="$H3_BUILD/kernel/base.config"
git -C "$PMA" show "$PMAPORTS_COMMIT:$PMAPORTS_KCONFIG_PATH" > "$BASE_CONFIG"
echo "$PMAPORTS_KCONFIG_SHA512  $BASE_CONFIG" | sha512sum -c --quiet - \
	|| die "postmarketOS kernel config checksum mismatch"

# --- 2. Device patches (phase-gated, see device/*/patches/series) ------------
git -C "$SRC" checkout -q --force "$KERNEL_COMMIT"
git -C "$SRC" clean -qfdx
applied=()
while read -r phase patch; do
	case "$phase" in ''|'#'*) continue ;; esac
	if [ "$H3_PHASE" -ge "$phase" ]; then
		log "applying $patch (phase $phase)"
		git -C "$SRC" apply --whitespace=nowarn "$H3_DEVICE_DIR/patches/$patch" \
			|| die "patch failed: $patch"
		applied+=("$patch")
	fi
done < "$H3_DEVICE_DIR/patches/series"

# --- 3. Configure --------------------------------------------------------------
mkdir -p "$OBJ" "$OUT"
cp "$BASE_CONFIG" "$OBJ/.config"
# merge_config.sh -O writes into the object dir; -m merges without defconfig.
(cd "$SRC" && ARCH=arm64 LLVM="$LLVM_SUFFIX" scripts/kconfig/merge_config.sh \
	-m -O "$OBJ" "$OBJ/.config" "$H3_DEVICE_DIR/kernel.config")
make -C "$SRC" "${MAKEFLAGS_KERNEL[@]}" olddefconfig
bash "$H3_ROOT/scripts/check-kconfig.sh" "$H3_DEVICE_DIR/kernel.config" "$OBJ/.config"

# --- 4. Build ------------------------------------------------------------------
KBUILD_BUILD_TIMESTAMP="@$(commit_epoch "$SRC")"
export KBUILD_BUILD_TIMESTAMP
export KBUILD_BUILD_USER="h3" KBUILD_BUILD_HOST="h3-linux"
load_bootimg_conf
make -C "$SRC" "${MAKEFLAGS_KERNEL[@]}" Image.gz modules "$BOOTIMG_DTB"

# --- 5. Collect ----------------------------------------------------------------
DTB="$OBJ/arch/arm64/boot/dts/$BOOTIMG_DTB"
[ -s "$DTB" ] || die "device tree not built: $DTB"
cp "$OBJ/arch/arm64/boot/Image.gz" "$OUT/Image.gz"
cp "$DTB" "$OUT/$(basename "$DTB")"
# The bootloader expects the DTB appended to the compressed kernel
# (deviceinfo_append_dtb="true" in postmarketOS).
cat "$OUT/Image.gz" "$DTB" > "$OUT/Image.gz-dtb"
cp "$OBJ/.config" "$OUT/kernel.config"
make -s -C "$SRC" "${MAKEFLAGS_KERNEL[@]}" kernelrelease > "$OUT/kernel.release"

MODSTAGE="$H3_BUILD/kernel/modules-staging"
rm -rf "$MODSTAGE"
make -C "$SRC" "${MAKEFLAGS_KERNEL[@]}" INSTALL_MOD_PATH="$MODSTAGE" \
	INSTALL_MOD_STRIP=1 modules_install
rm -f "$MODSTAGE"/lib/modules/*/build "$MODSTAGE"/lib/modules/*/source
tar --sort=name --owner=0 --group=0 --numeric-owner \
	--mtime="@$(commit_epoch "$SRC")" -C "$MODSTAGE" -czf "$OUT/modules.tar.gz" lib

python3 - "$OUT" "$H3_DEVICE" "$KERNEL_TAG" "$KERNEL_COMMIT" "$H3_PHASE" "${applied[@]}" <<'EOF'
import hashlib, json, os, sys
out, device, tag, commit, phase, *patches = sys.argv[1:]
files = {}
for name in sorted(os.listdir(out)):
    p = os.path.join(out, name)
    if os.path.isfile(p) and name != "kernel-manifest.json":
        files[name] = {"size": os.path.getsize(p),
                       "sha256": hashlib.sha256(open(p, "rb").read()).hexdigest()}
json.dump({"device": device, "kernel_tag": tag, "kernel_commit": commit, "h3_phase": int(phase),
           "patches": patches, "release": open(os.path.join(out, "kernel.release")).read().strip(),
           "files": files}, open(os.path.join(out, "kernel-manifest.json"), "w"), indent=2)
EOF
log "kernel $(cat "$OUT/kernel.release") built for $DEVICE_NAME; artifacts in $OUT"
