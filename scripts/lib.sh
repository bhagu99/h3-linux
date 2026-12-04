#!/usr/bin/env bash
# Shared helpers for H3 Linux build scripts. Source, do not execute.
# shellcheck disable=SC2034

set -euo pipefail

H3_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
H3_DEVICE="${H3_DEVICE:-oneplus-guacamole}"
H3_DEVICE_DIR="$H3_ROOT/device/$H3_DEVICE"
H3_BUILD="${H3_BUILD:-$H3_ROOT/build}"
H3_OUT="${H3_OUT:-$H3_ROOT/out}"
H3_PHASE="${H3_PHASE:-1}"
H3_JOBS="${H3_JOBS:-$(nproc 2>/dev/null || echo 4)}"

# shellcheck source=../versions.lock
. "$H3_ROOT/versions.lock"

log()  { printf '\033[1;34m[h3]\033[0m %s\n' "$*" >&2; }
warn() { printf '\033[1;33m[h3] WARNING:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[h3] ERROR:\033[0m %s\n' "$*" >&2; exit 1; }

need() {
	local missing=()
	for c in "$@"; do command -v "$c" >/dev/null 2>&1 || missing+=("$c"); done
	[ ${#missing[@]} -eq 0 ] || die "missing host tools: ${missing[*]}"
}

# git_fetch_pinned <url> <dir> <ref> <expected-commit>
# Shallow-fetches <ref> (tag, branch or commit) into <dir> and refuses to
# continue unless HEAD is exactly <expected-commit>.
git_fetch_pinned() {
	local url="$1" dir="$2" ref="$3" want="$4" have
	if [ ! -d "$dir/.git" ]; then
		mkdir -p "$dir"
		git -C "$dir" init -q
		git -C "$dir" config core.autocrlf false
		git -C "$dir" remote add origin "$url"
	fi
	have="$(git -C "$dir" rev-parse -q --verify HEAD 2>/dev/null || true)"
	if [ "$have" != "$want" ]; then
		log "fetching $url ($ref)"
		git -C "$dir" fetch -q --depth 1 origin "$ref"
		git -C "$dir" checkout -q --force FETCH_HEAD
		have="$(git -C "$dir" rev-parse HEAD)"
	fi
	[ "$have" = "$want" ] || die "$url: $ref resolved to $have, expected $want"
}

# A Python 3 that actually runs. On Windows (Git Bash) `python3` is often
# the Microsoft Store stub, which prints a message instead of running.
find_python() {
	local c
	for c in python3 python py; do
		if "$c" -c 'import sys; sys.exit(sys.version_info[0] != 3)' >/dev/null 2>&1; then
			PYTHON="$c"
			return 0
		fi
	done
	die "no working Python 3 found (tried python3, python, py)"
}

# Reproducible timestamps: use the pinned commit date of the given repo.
commit_epoch() { git -C "$1" log -1 --format=%ct; }

sha256_file() { sha256sum "$1" | cut -d' ' -f1; }

# Load device boot image parameters.
load_bootimg_conf() {
	# shellcheck source=../device/oneplus-guacamole/bootimg.conf
	. "$H3_DEVICE_DIR/bootimg.conf"
}
