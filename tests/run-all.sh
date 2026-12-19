#!/usr/bin/env bash
# Host-side test suite (CI: ubuntu-24.04). Device behaviour is covered by the
# on-device acceptance checks (tests/phase1-acceptance.py), not here.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
failed=()
run() { echo "=== $1"; if "${@:2}"; then echo; else failed+=("$1"); echo; fi; }

run "shellcheck (device, POSIX sh)" shellcheck -s sh -S warning -x -P scripts/device \
	rootfs/overlay/etc/init.d/* scripts/device/* diagnostics/h3-diag benchmarks/h3-bench benchmarks/h3-llm-check benchmarks/h3-sd-check \
	inference/minimax-h3/h3-generate
run "shellcheck (host, bash)" shellcheck -s bash -S warning -x -P scripts \
	scripts/*.sh tests/*.sh buildroot/board/h3/post-build.sh
run "JSON manifests parse" python3 -c '
import json
import glob
for f in ["model-manager/models.json"] + sorted(glob.glob("device/*/firmware-manifest.json")):
    json.load(open(f)); print("ok  ", f)'
run "model manifest consistency" python3 -c '
import json
m = json.load(open("model-manager/models.json"))
for s, ids in m["sets"].items():
    for i in ids:
        f = m["files"][i]; assert f["source"] in m["sources"]; assert len(f["sha256"]) == 64
print("ok   all sets reference known files and sources")'
run "device definitions complete" bash -c '
for d in device/*/; do
	for f in device.conf bootimg.conf kernel.config buildroot.config firmware-manifest.json patches/series; do
		[ -f "$d$f" ] || { echo "missing $d$f"; exit 1; }
	done
	bash -c "set -eu; . ${d}device.conf; : \$DEVICE_NAME \$DEVICE_DT_MODEL \$DEVICE_CPUFREQ_POLICIES \$KERNEL_GIT \$KERNEL_TAG \$KERNEL_COMMIT \$PMAPORTS_KCONFIG_PATH \$PMAPORTS_KCONFIG_SHA512" \
		|| { echo "incomplete ${d}device.conf"; exit 1; }
	echo "ok   $d"
done'
run "kernel patch series files exist" bash -c '
for s in device/*/patches/series; do
	(cd "$(dirname "$s")" && grep -vE "^(#|$)" series | while read -r ph p; do
		[ -f "$p" ] || { echo "missing $s: $p"; exit 1; }; echo "ok   $s phase $ph $p"; done) || exit 1
done'
run "h3-guard" bash tests/test-h3-guard.sh
run "h3-storage" bash tests/test-h3-storage.sh
run "h3-wifi" bash tests/test-h3-wifi.sh
run "h3-gpu" bash tests/test-h3-gpu.sh
run "h3-generate" bash tests/test-h3-generate.sh
run "boot image self-test" bash tests/test-bootimg-selftest.sh
run "backup-phone (fake adb)" bash tests/test-backup-phone.sh
run "partitions backup/restore (fake adb, fastboot)" python3 tests/test-partitions.py
run "partitions.py compiles" python3 -m py_compile scripts/partitions.py tests/fakes/partitions_adb.py tests/fakes/partitions_fastboot.py
run "h3-diag emits valid JSON on this host" bash -c '
sh diagnostics/h3-diag > /tmp/h3-diag.json && python3 -m json.tool /tmp/h3-diag.json >/dev/null && echo "ok   valid JSON"'
run "phase1-acceptance accepts a complete (synthetic) OnePlus 7 Pro report" python3 tests/phase1-acceptance.py tests/fixtures/phase1-report-synthetic.json
run "phase1-acceptance accepts a complete (synthetic) OnePlus 6T report" python3 tests/phase1-acceptance.py tests/fixtures/phase1-report-6t-synthetic.json
run "phase1-acceptance rejects a OnePlus 6T report without a battery" bash -c '
python3 -c "import json,sys; r=json.load(open(sys.argv[1])); r[\"power_supply\"]=[]; json.dump(r,open(\"/tmp/6t-nobatt.json\",\"w\"))" tests/fixtures/phase1-report-6t-synthetic.json
set +e; out=$(python3 tests/phase1-acceptance.py /tmp/6t-nobatt.json); rc=$?; set -e
[ $rc -eq 1 ] && grep -q "^FAIL  P1.7 battery readable" <<<"$out" && grep -q "NOT ACCEPTED (1 gate" <<<"$out" \
	&& echo "ok   rejected as expected (P1.7 only)"'
run "phase1-acceptance runs on a non-phone report (must not crash, must not accept)" bash -c '
set +e; out=$(python3 tests/phase1-acceptance.py /tmp/h3-diag.json); rc=$?; set -e
echo "$out"
[ $rc -eq 1 ] && grep -q "^Phase 1: NOT ACCEPTED" <<<"$out" && echo "ok   rejected as expected"'

if [ ${#failed[@]} -gt 0 ]; then
	printf 'FAILED: %s\n' "${failed[@]}"
	exit 1
fi
echo "all host tests passed"
