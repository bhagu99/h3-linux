#!/usr/bin/env bash
# shellcheck disable=SC2034  # out and rc are read inside the eval'd checks
# Test scripts/backup-phone.sh against a fake `adb` that serves a fake phone
# from a directory. Covers: a folder pull that fails part-way (recovered file
# by file), a file the host cannot store (reported, exit 1), split APKs,
# checksums, re-running to fill a gap, and the phone dropping off USB.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
pass=0 fail=0
ok() { echo "ok   - $1"; pass=$((pass + 1)); }
no() { echo "FAIL - $1"; fail=$((fail + 1)); }
check() { if eval "$2"; then ok "$1"; else no "$1"; fi; }

# --- fake phone ---------------------------------------------------------------
P="$T/phone"
mkdir -p "$P/sdcard/DCIM/Camera" "$P/sdcard/Download" "$P/sdcard/Android/media/app" "$P/apps/com.example-1"
printf 'jpeg-1' > "$P/sdcard/DCIM/Camera/IMG_0001.jpg"
printf 'jpeg-2-flaky' > "$P/sdcard/DCIM/Camera/IMG_0002_flaky.jpg"
printf 'pdf' > "$P/sdcard/Download/file with spaces.pdf"
printf 'x' > "$P/sdcard/Download/BADNAME.txt"
printf '' > "$P/sdcard/Download/empty.txt"
printf 'media' > "$P/sdcard/Android/media/app/voice.opus"
printf 'apk-base' > "$P/apps/com.example-1/base.apk"
printf 'apk-split' > "$P/apps/com.example-1/split_config.arm64_v8a.apk"

mkdir -p "$T/bin"
cat > "$T/bin/adb" <<'EOF'
#!/usr/bin/env bash
# Fake adb: one authorised phone whose internal storage is $FAKE/sdcard.
# With FAKE_DROP_ON=<folder> and FAKE_STATE=<file>, the first pull of that
# folder copies one file, then the phone is gone for three adb calls.
F="$FAKE"; S=/storage/emulated/0
if [ -n "${FAKE_STATE:-}" ] && [ -s "$FAKE_STATE" ] && [ "$(cat "$FAKE_STATE")" -gt 0 ]; then
	echo $(($(cat "$FAKE_STATE") - 1)) > "$FAKE_STATE"
	echo "adb: error: no devices/emulators found" >&2; exit 1
fi
case "$1" in
get-state) echo device ;;
devices) printf 'List of devices attached\nFAKE123\tdevice\n\n' ;;
get-serialno) echo FAKE123 ;;
shell)
	shift; cmd="$*"
	case "$cmd" in
	"getprop ro.product.model") echo "Fake Phone" ;;
	"getprop ro.build.version.release") echo 11 ;;
	getprop) echo "[ro.product.model]: [Fake Phone]" ;;
	"pm list packages -3 -f") echo "package:/data/app/com.example-1/base.apk=com.example" ;;
	"pm list packages -3") echo "package:com.example" ;;
	"pm path com.example")
		echo "package:/data/app/com.example-1/base.apk"
		echo "package:/data/app/com.example-1/split_config.arm64_v8a.apk" ;;
	*) sh -c "${cmd//$S/$F/sdcard}" | sed "s|$F/sdcard|$S|g" ;;
	esac ;;
pull)
	shift; [ "$1" = -a ] && shift
	src="$1" dst="$2"
	case "$src" in
	/data/app/*) cp "$F/apps/${src#/data/app/}" "$dst" ;;
	"$S"/*)
		p="$F/sdcard/${src#"$S"/}"
		if [ -d "$p" ] && [ "$(basename "$p")" = "${FAKE_DROP_ON:-}" ] && [ ! -e "$FAKE_STATE" ]; then
			first="$(cd "$p" && find . -type f | sort | head -n 1)"
			mkdir -p "$dst/$(basename "$p")/$(dirname "$first")"
			cp "$p/$first" "$dst/$(basename "$p")/$first"
			echo 3 > "$FAKE_STATE"
			echo "adb: error: no devices/emulators found" >&2; exit 1
		elif [ -d "$p" ]; then
			# Copy the folder, but drop *flaky* files and BADNAME, then fail
			# like adb does when one file in a folder cannot be written.
			cp -a "$p" "$dst"; d="$dst/$(basename "$p")"
			find "$d" \( -name '*flaky*' -o -name 'BADNAME*' \) -delete
			find "$p" \( -name '*flaky*' -o -name 'BADNAME*' \) | grep -q . && { echo "adb: error: failed to copy" >&2; exit 1; }
		else
			case "$p" in *BADNAME*) echo "adb: error: cannot create file" >&2; exit 1 ;; esac
			cp -a "$p" "$dst"
		fi ;;
	*) exit 1 ;;
	esac ;;
*) echo "fake adb: unsupported $*" >&2; exit 1 ;;
esac
EOF
chmod +x "$T/bin/adb"
export PATH="$T/bin:$PATH" FAKE="$P"
B="$T/backup"

# --- run 1: everything except the unstorable file -----------------------------
set +e; out=$(bash "$ROOT/scripts/backup-phone.sh" "$B" 2>&1); rc=$?; set -e
check "exit 1 when a file could not be copied" '[ $rc -eq 1 ]'
check "inventory lists 6 files" '[ "$(wc -l < "$B/phone-files.txt")" -eq 6 ]'
check "flaky file recovered by the file-by-file retry" '[ "$(cat "$B/internal-storage/DCIM/Camera/IMG_0002_flaky.jpg")" = jpeg-2-flaky ]'
check "file name with spaces copied" '[ -f "$B/internal-storage/Download/file with spaces.pdf" ]'
check "empty file copied" '[ -f "$B/internal-storage/Download/empty.txt" ]'
check "Android/media copied" '[ -f "$B/internal-storage/Android/media/app/voice.opus" ]'
check "only the unstorable file is reported" '[ "$(cat "$B/not-copied.txt")" = "1 Download/BADNAME.txt" ]'
check "summary names the count" 'grep -q "NOT COPIED: 1 files" <<<"$out"'
check "both split APKs copied" '[ -s "$B/apks/com.example/base.apk" ] && [ -s "$B/apks/com.example/split_config.arm64_v8a.apk" ]'
check "device info and package list saved" '[ -s "$B/device-info.txt" ] && grep -q com.example "$B/packages.txt"'
check "SHA256SUMS verifies" '(cd "$B" && sha256sum -c --quiet SHA256SUMS)'

# --- run 2: a lost local file is fetched again; unstorable file removed on phone
rm "$B/internal-storage/DCIM/Camera/IMG_0001.jpg" "$P/sdcard/Download/BADNAME.txt"
set +e; out=$(bash "$ROOT/scripts/backup-phone.sh" "$B" --no-hash 2>&1); rc=$?; set -e
check "re-run exits 0 when everything is copied" '[ $rc -eq 0 ]'
check "re-run restored the missing file" '[ "$(cat "$B/internal-storage/DCIM/Camera/IMG_0001.jpg")" = jpeg-1 ]'
check "nothing left in not-copied.txt" '[ ! -s "$B/not-copied.txt" ]'

# --- run 3: the phone drops off USB in the middle of DCIM ---------------------
B3="$T/backup3"
set +e; out=$(FAKE_DROP_ON=DCIM FAKE_STATE="$T/drop-state" H3_WAIT_SECONDS=0 \
	bash "$ROOT/scripts/backup-phone.sh" "$B3" --no-hash 2>&1); rc=$?; set -e
check "disconnect was simulated" '[ "$(cat "$T/drop-state")" = 0 ]'
check "waited for the phone and said so" 'grep -q "no longer connected" <<<"$out" && grep -q "connected again" <<<"$out"'
check "backup completes after the disconnect" '[ $rc -eq 0 ]'
check "every DCIM file copied after the disconnect" '[ "$(cat "$B3/internal-storage/DCIM/Camera/IMG_0001.jpg")" = jpeg-1 ] && [ "$(cat "$B3/internal-storage/DCIM/Camera/IMG_0002_flaky.jpg")" = jpeg-2-flaky ]'
check "folders after DCIM copied too" '[ -f "$B3/internal-storage/Download/file with spaces.pdf" ]'

# --- run 4: a partly copied folder is completed without re-copying it ---------
rm "$B3/internal-storage/DCIM/Camera/IMG_0002_flaky.jpg"
touch -d '2001-01-01' "$B3/internal-storage/DCIM/Camera/IMG_0001.jpg"
set +e; out=$(bash "$ROOT/scripts/backup-phone.sh" "$B3" --no-hash 2>&1); rc=$?; set -e
check "partly copied folder completed" '[ $rc -eq 0 ] && [ "$(cat "$B3/internal-storage/DCIM/Camera/IMG_0002_flaky.jpg")" = jpeg-2-flaky ]'
check "files already copied are not copied again" '! grep -q "copying DCIM" <<<"$out" && [ "$(date -r "$B3/internal-storage/DCIM/Camera/IMG_0001.jpg" +%Y)" = 2001 ]'

echo "backup-phone tests: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
