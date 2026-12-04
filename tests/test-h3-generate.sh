#!/usr/bin/env bash
# h3-generate: argument validation and the exact sd-cli command it builds.
# Uses stub sd-cli / h3-guard binaries; no model or device needed.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
pass=0 fail=0
ok()  { pass=$((pass + 1)); echo "ok   - $1"; }
bad() { fail=$((fail + 1)); echo "FAIL - $1"; }

mkdir -p "$T/bin" "$T/models" "$T/out"
# h3-guard stub: record everything after "--"
cat > "$T/bin/h3-guard" <<'EOF'
#!/bin/sh
while [ "$1" != "--" ]; do shift; done; shift
printf '%s\n' "$@" > "$H3_TEST_ARGS"
EOF
printf '#!/bin/sh\nexit 0\n' > "$T/bin/sd-cli"
chmod +x "$T/bin/"*
for f in minimax_h3_fl2va_pruned-Q2_K.gguf qwen3vl_32b_minimax_h3-Q2_K_M.gguf minimax_h3_video_vae_fp16.safetensors; do
	: > "$T/models/$f"
done
export PATH="$T/bin:$PATH" H3_MODELS_DIR="$T/models" H3_OUTPUT_DIR="$T/out" H3_TEST_ARGS="$T/args"
GEN="$ROOT/inference/minimax-h3/h3-generate"

expect_rc() { # expect_rc <rc> <name> <args...>
	local want="$1" name="$2"; shift 2
	set +e; sh "$GEN" "$@" >/dev/null 2>&1; local rc=$?; set -e
	if [ "$rc" -eq "$want" ]; then ok "$name"; else bad "$name (rc=$rc, want $want)"; fi
}
expect_rc 2 "rejects width not multiple of 32" -p cat -W 250
expect_rc 2 "rejects frames off the 17k+5 grid" -p cat -f 6
expect_rc 2 "requires a prompt"
expect_rc 2 "ref2v requires -r" -p cat --mode ref2v
expect_rc 0 "accepts 256x256, 22 frames" -p cat -W 256 -H 256 -f 22

printf 'MemTotal:       11534336 kB\n' > "$T/meminfo-12g"   # roughly what a 12 GB phone reports
printf 'MemTotal:        7340032 kB\n' > "$T/meminfo-8g"
H3_MEMINFO="$T/meminfo-8g" sh "$GEN" -p "a red fox" 2>/dev/null
args8="$(tr '\n' ' ' < "$T/args")"
case "$args8" in
	*"--params-backend te=disk,diffusion=disk "*) ok "8 GB: text encoder and DiT stream from disk" ;;
	*) bad "8 GB residency: $args8" ;;
esac
export H3_MEMINFO="$T/meminfo-12g"
sh "$GEN" -p "a red fox" -W 256 -H 256 -f 5 -s 4 --seed 7 -o "$T/out/x.webm" 2>/dev/null
args="$(tr '\n' ' ' < "$T/args")"
for want in "-M vid_gen" "--diffusion-model $T/models/minimax_h3_fl2va_pruned-Q2_K.gguf" \
	"--llm $T/models/qwen3vl_32b_minimax_h3-Q2_K_M.gguf" "--cfg-scale 1.0" "-W 256" "-H 256" \
	"--video-frames 5" "--fps 24" "--steps 4" "--seed 7" "--vae-tiling" "--temporal-tiling" \
	"-o $T/out/x.webm" "--params-backend te=disk"; do
	case " $args " in *" $want "*) ok "command has '$want'" ;; *) bad "command lacks '$want': $args" ;; esac
done
case "$args" in *--audio-vae*) bad "audio VAE passed without --audio" ;; *) ok "no audio VAE by default" ;; esac

echo "h3-generate tests: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
