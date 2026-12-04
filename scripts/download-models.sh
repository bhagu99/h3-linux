#!/usr/bin/env bash
# Download pinned MiniMax-H3 model files on the HOST computer, verify sha256.
#
#   scripts/download-models.sh --accept-minimax-license t2v-min [audio] ...
#   scripts/download-models.sh --list
#
# Files go to $H3_MODELS_DIR (default ./models). Downloads resume. Nothing is
# sent anywhere except the Hugging Face file requests themselves. HF_TOKEN is
# used if set (only needed if the repository becomes gated).
#
# You must confirm that the MiniMax H3 Community License permits your use in
# your territory: pass --accept-minimax-license only after reading it.
. "$(dirname "$0")/lib.sh"
need curl sha256sum
find_python
MANIFEST="$H3_ROOT/model-manager/models.json"
DEST="${H3_MODELS_DIR:-$H3_ROOT/models}"

accept=0 sets=()
for a in "$@"; do
	case "$a" in
		--accept-minimax-license) accept=1 ;;
		--list) "$PYTHON" - "$MANIFEST" <<'EOF'
import json, sys
m = json.load(open(sys.argv[1]))
for name, ids in m["sets"].items():
    total = sum(m["files"][i]["size"] for i in ids)
    print(f"{name:10s} {total / 1e9:6.2f} GB  " + ", ".join(m["files"][i]["path"] for i in ids))
EOF
			exit 0 ;;
		-*) die "unknown option $a" ;;
		*) sets+=("$a") ;;
	esac
done
[ ${#sets[@]} -gt 0 ] || die "usage: $0 --accept-minimax-license <set>... (see --list)"
if [ "$accept" != 1 ]; then
	"$PYTHON" -c "import json;[print(n) for n in json.load(open('$MANIFEST'))['notes']]"
	die "read the MiniMax H3 Community License, then re-run with --accept-minimax-license"
fi

# Emit: id source-repo revision path size sha256 (one per line, deduplicated)
plan="$("$PYTHON" - "$MANIFEST" "${sets[@]}" <<'EOF'
import json, sys
m = json.load(open(sys.argv[1])); seen = set()
for s in sys.argv[2:]:
    if s not in m["sets"]:
        sys.exit(f"unknown set {s}")
    for i in m["sets"][s]:
        if i in seen:
            continue
        seen.add(i); f = m["files"][i]; src = m["sources"][f["source"]]
        print(i, src["repo"], src["revision"], f["path"], f["size"], f["sha256"])
EOF
)"

need_bytes=$(echo "$plan" | awk '{s += $5} END {print s}')
mkdir -p "$DEST"
free_bytes=$(( $(df -Pk "$DEST" | awk 'NR==2 {print $4}') * 1024 ))
[ "$free_bytes" -gt "$need_bytes" ] || \
	die "need $((need_bytes / 1000000000)) GB in $DEST, $((free_bytes / 1000000000)) GB free"

auth=()
[ -n "${HF_TOKEN:-}" ] && auth=(-H "Authorization: Bearer $HF_TOKEN")
while read -r id repo rev path size sha; do
	out="$DEST/$(basename "$path")"
	if [ -f "$out" ] && [ "$(stat -c %s "$out")" = "$size" ] && [ "$(sha256_file "$out")" = "$sha" ]; then
		log "$id: present and verified"
		continue
	fi
	log "$id: downloading $path ($((size / 1000000)) MB)"
	curl -fL --retry 5 --retry-delay 10 -C - "${auth[@]}" -o "$out" \
		"https://huggingface.co/$repo/resolve/$rev/$path"
	[ "$(stat -c %s "$out")" = "$size" ] || die "$id: size mismatch"
	[ "$(sha256_file "$out")" = "$sha" ] || die "$id: sha256 mismatch (file kept for inspection: $out)"
	log "$id: verified"
done <<< "$plan"
log "models ready in $DEST"
