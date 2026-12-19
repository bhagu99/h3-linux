#!/usr/bin/env bash
# Build the native inference engine (stable-diffusion.cpp, pinned) for the
# device through the Buildroot package, and package it as h3-inference.tar.gz.
#
#   scripts/build-inference.sh                 # CPU (NEON) backend
#   H3_INFERENCE_VULKAN=1 scripts/build-inference.sh   # + Mesa turnip + ggml Vulkan
#
# This runs a full Buildroot build with the inference fragment(s) added, so
# out/rootfs/* are rebuilt to include the engine as well.
. "$(dirname "$0")/lib.sh"

frags="${H3_BR_FRAGMENTS:-} inference"
if [ "${H3_INFERENCE_VULKAN:-0}" = 1 ]; then
	need glslc
	frags="$frags gpu-vulkan inference-vulkan"
fi
H3_BR_FRAGMENTS="$frags" bash "$H3_ROOT/scripts/build-rootfs.sh"

O="$H3_BUILD/buildroot/output"
STAGE="$H3_BUILD/inference-pkg"
rm -rf "$STAGE"
mkdir -p "$STAGE/usr/bin" "$STAGE/usr/share/h3/licenses"
for b in sd-cli sd-server llama-completion llama-bench llama-server h3-guard h3-generate h3-llm-check h3-sd-check; do
	[ -x "$O/target/usr/bin/$b" ] || die "$b missing from the target rootfs"
	cp "$O/target/usr/bin/$b" "$STAGE/usr/bin/"
done
# Vulkan builds also carry ggml's backend test (Phase 3 gate P3.3).
if [ "${H3_INFERENCE_VULKAN:-0}" = 1 ]; then
	[ -x "$O/target/usr/bin/test-backend-ops" ] || die "test-backend-ops missing from the target rootfs"
	cp "$O/target/usr/bin/test-backend-ops" "$STAGE/usr/bin/"
fi
cp "$H3_ROOT/LICENSE" "$STAGE/usr/share/h3/licenses/h3-linux.LICENSE"
sdsrc="$(ls -d "$O"/build/stable-diffusion-cpp-*/ | head -n1)"
cp "$sdsrc/LICENSE" "$STAGE/usr/share/h3/licenses/stable-diffusion.cpp.LICENSE"
[ -f "$sdsrc/ggml/LICENSE" ] && cp "$sdsrc/ggml/LICENSE" "$STAGE/usr/share/h3/licenses/ggml.LICENSE"
llsrc="$(ls -d "$O"/build/h3-llama-cpp-*/ | head -n1)"
cp "$llsrc/LICENSE" "$STAGE/usr/share/h3/licenses/llama.cpp.LICENSE"
cp "$H3_ROOT/model-manager/models.json" "$STAGE/usr/share/h3/models.json"
printf 'SDCPP_COMMIT=%s\nLLAMACPP_COMMIT=%s\nVULKAN=%s\n' "$SDCPP_COMMIT" "$LLAMACPP_COMMIT" "${H3_INFERENCE_VULKAN:-0}" > "$STAGE/usr/share/h3/inference-build"

tar --sort=name --owner=0 --group=0 --numeric-owner --mtime="@$(commit_epoch "$H3_BUILD/buildroot/src")" \
	-C "$STAGE" -czf "$H3_OUT/h3-inference.tar.gz" .
log "h3-inference.tar.gz: $(du -h "$H3_OUT/h3-inference.tar.gz" | cut -f1)"
