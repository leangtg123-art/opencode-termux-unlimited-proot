#!/usr/bin/env bash
# Engine staging regression: run the real install.sh engine block against
# stubbed curl/tar twice. Catches tar-extract-to-final + mv onto itself
# (3.2.0 "are the same file" abort under set -e).
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail=0

ver="$(grep -m1 '^OPENCODE2API_VER=' "$ROOT/VERSION" | cut -d= -f2- | tr -d '" \r')"
[ -n "$ver" ] || { echo "FAIL: VERSION missing OPENCODE2API_VER"; exit 1; }

# Extract engine block: TMP_ARCHIVE= ... through top-level rm -f TMP_ARCHIVE TMP_SHA
awk '$0 ~ /^TMP_ARCHIVE=/ {f=1} f {print} f && $0 ~ /^rm -f/ && $0 ~ /TMP_ARCHIVE/ && $0 ~ /TMP_SHA/ {exit}' \
    "$ROOT/install.sh" > "$TMP/engine-block.sh"
[ -s "$TMP/engine-block.sh" ] || { echo "FAIL: engine block not found"; exit 1; }

mkdir -p "$TMP/bin" "$TMP/binout"
cat > "$TMP/bin/curl" <<'S'
#!/usr/bin/env bash
out="" prev=""
for a in "$@"; do
    [ "$prev" = "-o" ] && out="$a"
    prev="$a"
done
[ -n "$out" ] || exit 1
case "$*" in
    *.sha256)
        [ -f "$CURL_ARCHIVE" ] || exit 1
        sha="$(sha256sum "$CURL_ARCHIVE" | awk '{print $1}')"
        printf '%s  x\n' "$sha" > "$out"
        ;;
    *)
        printf 'FAKE-TAR-BODY' > "$out"
        ;;
esac
exit 0
S
cat > "$TMP/bin/tar" <<'S'
#!/usr/bin/env bash
dir="" prev=""
for a in "$@"; do
    [ "$prev" = "-C" ] && dir="$a"
    prev="$a"
done
[ -n "$dir" ] || exit 1
mkdir -p "$dir"
printf 'FAKE-ENGINE' > "$dir/opencode2api"
exit 0
S
chmod +x "$TMP/bin/"*
export PATH="$TMP/bin:$PATH"
export CURL_ARCHIVE="$TMP/opencode2api.tar.gz"

run_once() {
    local n="$1"
    (
        set -euo pipefail
        export BIN_DIR="$TMP/binout"
        export OPENCODE2API_VER="$ver"
        export ENGINE_URL="https://example.invalid/engine.tar.gz"
        export TMPDIR="$TMP"
        # shellcheck source=/dev/null
        . "$TMP/engine-block.sh"
    ) >"$TMP/out.$n" 2>&1
}

for n in 1 2; do
    if run_once "$n"; then
        :
    else
        rc=$?
        echo "FAIL: engine block run $n exited $rc"
        sed 's/^/    /' "$TMP/out.$n"
        fail=1
    fi
    if grep -qi 'same file' "$TMP/out.$n"; then
        echo "FAIL: run $n hit 'are the same file'"
        fail=1
    fi
done

if [ -x "$TMP/binout/opencode2api" ]; then
    echo "PASS: engine binary present + executable after 2 runs"
else
    echo "FAIL: engine binary missing after 2 runs"
    fail=1
fi

echo "----"
if [ "$fail" -eq 0 ]; then
    echo "ENGINE STAGING PASSED"
else
    echo "ENGINE STAGING FAILED"
fi
exit "$fail"
