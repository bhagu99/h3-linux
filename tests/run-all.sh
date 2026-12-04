#!/usr/bin/env bash
# Host-side test suite (CI: ubuntu-24.04). Device behaviour is covered by the
# on-device acceptance checks (tests/phase1-acceptance.py), not here.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
failed=()
run() { echo "=== $1"; if "${@:2}"; then echo; else failed+=("$1"); echo; fi; }

run "shellcheck (device, POSIX sh)" shellcheck -s sh -S warning -x -P scripts/device \
	rootfs/overlay/etc/init.d/* scripts/device/* diagnostics/h3-diag benchmarks/h3-bench \
	inference/minimax-h3/h3-generate
run "shellcheck (host, bash)" shellcheck -s bash -S warning -x -P scripts \
	scripts/*.sh tests/*.sh buildroot/board/guacamole/post-build.sh
run "JSON manifests parse" python3 -c '
import json
for f in ["model-manager/models.json", "device/oneplus-guacamole/firmware-manifest.json"]:
    json.load(open(f)); print("ok  ", f)'
run "model manifest consistency" python3 -c '
import json
m = json.load(open("model-manager/models.json"))
for s, ids in m["sets"].items():
    for i in ids:
        f = m["files"][i]; assert f["source"] in m["sources"]; assert len(f["sha256"]) == 64
print("ok   all sets reference known files and sources")'
run "kernel patch series files exist" bash -c '
cd device/oneplus-guacamole/patches
grep -vE "^(#|$)" series | while read -r ph p; do [ -f "$p" ] || { echo "missing $p"; exit 1; }; echo "ok   phase $ph $p"; done'
run "h3-guard" bash tests/test-h3-guard.sh
run "h3-generate" bash tests/test-h3-generate.sh
run "boot image self-test" bash tests/test-bootimg-selftest.sh
run "h3-diag emits valid JSON on this host" bash -c '
sh diagnostics/h3-diag > /tmp/h3-diag.json && python3 -m json.tool /tmp/h3-diag.json >/dev/null && echo "ok   valid JSON"'
run "phase1-acceptance accepts a complete (synthetic) report" python3 tests/phase1-acceptance.py tests/fixtures/phase1-report-synthetic.json
run "phase1-acceptance runs on a non-phone report (must not crash, must not accept)" bash -c '
set +e; python3 tests/phase1-acceptance.py /tmp/h3-diag.json; rc=$?; set -e
[ $rc -eq 1 ] && echo "ok   rejected as expected"'

if [ ${#failed[@]} -gt 0 ]; then
	printf 'FAILED: %s\n' "${failed[@]}"
	exit 1
fi
echo "all host tests passed"
