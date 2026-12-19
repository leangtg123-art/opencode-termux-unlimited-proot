#!/usr/bin/env bash
# Runtime smoke: render the generated launcher heredoc and execute real
# dispatch paths with stubbed PATH. Catches set -u unbound $1 (3.2.3) and
# sibling dispatch regressions that `bash -n` cannot see.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail=0
ok() { echo "PASS: $*"; }
bad() { echo "FAIL: $*"; fail=1; }

ver="$(grep -m1 '^INSTALLER_VERSION=' "$ROOT/VERSION" | cut -d= -f2- | tr -d '" \r')"
cli="$(grep -m1 '^OPENCODE_CLI_VERSION=' "$ROOT/VERSION" | cut -d= -f2- | tr -d '" \r')"
[ -n "$ver" ] || { echo "FAIL: VERSION missing INSTALLER_VERSION"; exit 1; }
[ -n "$cli" ] || { echo "FAIL: VERSION missing OPENCODE_CLI_VERSION"; exit 1; }

# 1. Extract launcher heredoc from install.sh and render placeholders.
awk '$0 ~ /cat << .EOF. >/ && $0 ~ /LOCAL_BIN\/opencode"/ {f=1; next} f && /^EOF$/ {exit} f' \
    "$ROOT/install.sh" > "$TMP/opencode.raw"
[ -s "$TMP/opencode.raw" ] || { echo "FAIL: launcher heredoc not found"; exit 1; }
sed -e "s/__INSTALLER_VERSION__/$ver/g" -e "s/__OPENCODE_CLI_VERSION__/$cli/g" \
    "$TMP/opencode.raw" > "$TMP/opencode"
chmod +x "$TMP/opencode"
grep -q 'set -euo pipefail' "$TMP/opencode" || bad "rendered launcher missing set -euo pipefail"

# 2. Stubs: proot/curl/sleep/jq + proxy & bridge CLIs.
mkdir -p "$TMP/bin" "$TMP/home/.local/bin" "$TMP/prefix/bin"
cat > "$TMP/bin/proot-distro" <<'S'
#!/usr/bin/env bash
case "$*" in *--version*) echo "1.19.5" ;; esac
exit 0
S
cat > "$TMP/bin/curl" <<S
#!/usr/bin/env bash
case "\$*" in
  *healthz*) exit 0 ;;
  *releases*) exit 22 ;;
  *VERSION*) echo "INSTALLER_VERSION=$ver"; exit 0 ;;
  *) exit 0 ;;
esac
S
printf '#!/usr/bin/env bash\nexit 0\n' > "$TMP/bin/sleep"
# jq stub always fails -> launcher takes the no-jq path, no external dep.
printf '#!/usr/bin/env bash\nexit 1\n' > "$TMP/bin/jq"
chmod +x "$TMP/bin/"*
for c in openrouter-bridge opencode-proxy; do
    printf '#!/usr/bin/env bash\nexit 0\n' > "$TMP/home/.local/bin/$c"
    chmod +x "$TMP/home/.local/bin/$c"
done

run_case() {
    local name="$1" want_rc="$2" input="$3"
    shift 3
    local out rc
    out="$(printf '%s' "$input" | HOME="$TMP/home" PREFIX="$TMP/prefix" PATH="$TMP/bin:$PATH" \
        timeout 20 bash "$TMP/opencode" "$@" 2>&1)"
    rc=$?
    if printf '%s' "$out" | grep -qi 'unbound variable'; then
        bad "$name: unbound variable"
        printf '%s\n' "$out" | sed 's/^/    /'
    elif [ "$want_rc" != "any" ] && [ "$rc" -ne "$want_rc" ]; then
        bad "$name: exit $rc (want $want_rc)"
        printf '%s\n' "$out" | tail -n 8 | sed 's/^/    /'
    else
        ok "$name: rc=$rc, no unbound"
    fi
}

run_case "no-arg launch (menu pick 1)" 0 $'1\n'
run_case "--update (current)" 0 "" --update
run_case "kill" 0 "" kill
run_case "doctor" any "" doctor

echo "----"
if [ "$fail" -eq 0 ]; then
    echo "LAUNCHER SMOKE PASSED"
else
    echo "LAUNCHER SMOKE FAILED"
fi
exit "$fail"
