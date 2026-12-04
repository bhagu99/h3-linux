#!/usr/bin/env bash
# check-kconfig.sh <fragment>... <final .config>
#
# Fails if any option requested by the fragment(s) is not present, with the
# same value, in the final .config after `make olddefconfig` / `defconfig`.
# Works for both the kernel (CONFIG_*) and Buildroot (BR2_*). This catches
# misspelled symbols, unmet dependencies and choice conflicts, which Kconfig
# only reports as warnings or silently drops.
set -euo pipefail
[ $# -ge 2 ] || { echo "usage: $0 <fragment>... <.config>" >&2; exit 2; }
cfg="${*: -1}"
bad=0 n=0

for frag in "${@:1:$#-1}"; do
	while IFS= read -r line; do
		case "$line" in
			CONFIG_*=*|BR2_*=*)
				n=$((n + 1))
				sym="${line%%=*}"
				if ! grep -qxF -- "$line" "$cfg"; then
					got="$(grep -E "^(# )?${sym}[= ]" "$cfg" || echo "<absent>")"
					echo "kconfig: $frag requests '$line', got '$got'" >&2
					bad=1
				fi ;;
			"# CONFIG_"*" is not set"|"# BR2_"*" is not set")
				n=$((n + 1))
				sym="${line#\# }"; sym="${sym%% *}"
				if grep -qE "^${sym}=" "$cfg"; then
					echo "kconfig: $frag requests '$line', got '$(grep -E "^${sym}=" "$cfg")'" >&2
					bad=1
				fi ;;
		esac
	done < "$frag"
done

[ "$bad" -eq 0 ] || { echo "kconfig: requested options not fully applied" >&2; exit 1; }
echo "kconfig: all $n requested options applied"
