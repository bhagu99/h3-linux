#!/usr/bin/env bash
# check-br-defconfig.sh <buildroot-dir> <external-dir> <config-file>...
#
# Static check: every BR2_* symbol set in the given defconfig/fragments must
# be declared by a `config`/`menuconfig` entry in the pinned Buildroot tree or
# in the H3 external tree. Catches invented or misspelled options before a
# long build. (Dependency problems are caught after `make defconfig` by
# check-kconfig.sh.)
set -euo pipefail
br="$1" ext="$2"; shift 2

known="$(mktemp)"; trap 'rm -f "$known"' EXIT
grep -rhoE '^[[:space:]]*(menu)?config[[:space:]]+BR2_[A-Za-z0-9_]+' \
	--include='Config.in*' "$br" "$ext" | awk '{print $2}' | sort -u > "$known"

bad=0 n=0
for f in "$@"; do
	while IFS= read -r sym; do
		n=$((n + 1))
		if ! grep -qxF "$sym" "$known"; then
			echo "$f: unknown Buildroot symbol $sym" >&2
			bad=1
		fi
	done < <(grep -oE '^(# )?BR2_[A-Za-z0-9_]+' "$f" | sed 's/^# //')
done
[ "$bad" -eq 0 ] || exit 1
echo "br-defconfig: $n symbols checked, all declared ($(wc -l < "$known") known)"
