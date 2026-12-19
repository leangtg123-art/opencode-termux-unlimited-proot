#!/usr/bin/env bash
# Old-launcher `opencode --update` guarantee: launchers from v3.2.2-proot and
# v3.2.3-proot (bare `opencode` crashes with unbound $1) must still be able to
# resolve VERSION on main, pull the immutable tag installer + sha256, verify
# it, and run it. Needs git tags -> CI checkout uses fetch-depth: 0.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail=0

ver="$(grep -m1 '^INSTALLER_VERSION=' "$ROOT/VERSION" | cut -d= -f2- | tr -d '" \r')"
cli="$(grep -m1 '^OPENCODE_CLI_VERSION=' "$ROOT/VERSION" | cut -d= -f2- | tr -d '" \r')"
[ -n "$ver" ] || { echo "FAIL: VERSION missing INSTALLER_VERSION"; exit 1; }
[ -n "$cli" ] || { echo "FAIL: VERSION missing OPENCODE_CLI_VERSION"; exit 1; }
command -v git >/dev/null 2>&1 || { echo "FAIL: git required"; exit 1; }

mkdir -p "$TMP/bin" "$TMP/home/.local/bin" "$TMP/prefix" "$TMP/tmp"
cat > "$TMP/fake-install.sh" <<'S'
#!/usr/bin/env bash
echo FAKE_INSTALLER_RAN >> "$MARKER"
exit 0
S
cat > "$TMP/bin/curl" <<'S'
#!/usr/bin/env bash
out="" prev="" url=""
for a in "$@"; do
    [ "$prev" = "-o" ] && out="$a"
    prev="$a"
    case "$a" in http*) url="$a" ;; esac
done
emit() { if [ -n "$out" ]; then printf '%s' "$1" > "$out"; else printf '%s\n' "$1"; fi; }
case "$url" in
    *releases*) exit 22 ;;
    *VERSION*) emit "INSTALLER_VERSION=$TARGET_VER"; exit 0 ;;
    *.sha256) emit "$(sha256sum "$FAKE_INSTALLER" | awk '{print $1}')  install.sh"; exit 0 ;;
    */install.sh)
        if [ -n "$out" ]; then cp "$FAKE_INSTALLER" "$out"; else cat "$FAKE_INSTALLER"; fi
        exit 0
        ;;
    *) exit 0 ;;
esac
S
chmod +x "$TMP/bin/curl"

for tag in v3.2.2-proot v3.2.3-proot; do
    if ! git -C "$ROOT" rev-parse -q --verify "refs/tags/$tag" >/dev/null 2>&1; then
        echo "FAIL: tag $tag missing (CI needs fetch-depth: 0)"
        fail=1
        continue
    fi
    git -C "$ROOT" show "$tag:install.sh" \
        | awk '$0 ~ /cat << .EOF. >/ && $0 ~ /LOCAL_BIN\/opencode"/ {f=1; next} f && /^EOF$/ {exit} f' \
        | sed -e "s/__INSTALLER_VERSION__/${tag%-proot}/g" -e "s/__OPENCODE_CLI_VERSION__/$cli/g" \
        > "$TMP/opencode-$tag"
    if [ ! -s "$TMP/opencode-$tag" ]; then
        echo "FAIL: could not extract launcher from $tag"
        fail=1
        continue
    fi
    : > "$TMP/marker"
    out="$(HOME="$TMP/home" PREFIX="$TMP/prefix" TMPDIR="$TMP/tmp" \
        MARKER="$TMP/marker" FAKE_INSTALLER="$TMP/fake-install.sh" TARGET_VER="$ver" \
        PATH="$TMP/bin:$PATH" bash "$TMP/opencode-$tag" --update 2>&1)"
    rc=$?
    if [ "$rc" -ne 0 ]; then
        echo "FAIL: $tag --update exit $rc"
        printf '%s\n' "$out" | tail -n 6 | sed 's/^/    /'
        fail=1
    elif printf '%s' "$out" | grep -qi 'unbound variable'; then
        echo "FAIL: $tag --update hit unbound variable"
        fail=1
    elif ! grep -q FAKE_INSTALLER_RAN "$TMP/marker" 2>/dev/null; then
        echo "FAIL: $tag --update did not run the tag installer"
        fail=1
    else
        echo "PASS: $tag --update resolved $ver, verified sha256, ran tag installer"
    fi
done

echo "----"
if [ "$fail" -eq 0 ]; then
    echo "UPDATE APPLY PASSED"
else
    echo "UPDATE APPLY FAILED"
fi
exit "$fail"
