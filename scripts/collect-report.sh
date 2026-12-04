#!/usr/bin/env bash
# Fetch reports from a running H3 Linux device over USB networking and
# evaluate the Phase 1 acceptance criteria.
#
#   scripts/collect-report.sh [device-ip]
. "$(dirname "$0")/lib.sh"
need curl
find_python
IP="${1:-172.16.42.1}"
DIR="$H3_OUT/device-reports/$(date +%Y%m%d-%H%M%S)"
mkdir -p "$DIR"

for f in idle-report.json sensors.json dmesg-boot.txt profile; do
	if curl -fsS --max-time 10 -o "$DIR/$f" "http://$IP:8080/$f"; then
		log "got $f"
	else
		warn "could not fetch $f (device not reachable, or report not written yet: it appears ~60 s after boot)"
		rm -f "$DIR/$f"
	fi
done
[ -f "$DIR/idle-report.json" ] || die "no idle report; nothing to evaluate"
"$PYTHON" "$H3_ROOT/tests/phase1-acceptance.py" "$DIR/idle-report.json" | tee "$DIR/acceptance.txt"
