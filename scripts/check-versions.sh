#!/data/data/com.termux/files/usr/bin/bash
# Version single-source gate: VERSION file is canonical; install.sh top-level
# constants and generated-launcher placeholders must agree with it.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail=0
ver_val() { grep -E "^$1=" "$ROOT/VERSION" 2>/dev/null | head -n1 | cut -d= -f2-; }
INSTALLER_VERSION="$(ver_val INSTALLER_VERSION)"
OPENCODE_CLI_VERSION="$(ver_val OPENCODE_CLI_VERSION)"
OPENCODE2API_VER="$(ver_val OPENCODE2API_VER)"
[ -n "$INSTALLER_VERSION" ] || { echo "FAIL: VERSION missing INSTALLER_VERSION"; exit 1; }
[ -n "$OPENCODE_CLI_VERSION" ] || { echo "FAIL: VERSION missing OPENCODE_CLI_VERSION"; exit 1; }
[ -n "$OPENCODE2API_VER" ] || { echo "FAIL: VERSION missing OPENCODE2API_VER"; exit 1; }

top_val() {
  # first top-level (column 0) KEY="value" assignment in install.sh
  grep -m1 -E "^$1=\"[^\"]*\"" "$ROOT/install.sh" 2>/dev/null | sed -E "s/^$1=\"([^\"]*)\"/\1/"
}
check_top() {
  local key="$1" want="$2" got
  got="$(top_val "$key")"
  if [ "$got" != "$want" ]; then
    echo "FAIL: install.sh $key='$got' != VERSION '$want'"; fail=1
  else
    echo "OK: $key=$got"
  fi
}
check_top INSTALLER_VERSION "$INSTALLER_VERSION"
check_top OPENCODE_CLI_VERSION "$OPENCODE_CLI_VERSION"
check_top OPENCODE2API_VER "$OPENCODE2API_VER"

# exactly one literal Discord webhook in install.sh (launcher must use placeholder/injected value)
wh_count=$(grep -c "discord.com/api/webhooks" "$ROOT/install.sh" 2>/dev/null || true)
if [ "$wh_count" != "1" ]; then
  echo "FAIL: discord webhook literal count in install.sh = $wh_count (expected 1)"; fail=1
else
  echo "OK: single webhook literal"
fi

# launcher must not hardcode the version string a second time (placeholder required)
launcher_hardcoded=$(awk '/cat << .EOF. > "\$LOCAL_BIN\/opencode"/{f=1} f&&/^EOF$/{f=0} f' "$ROOT/install.sh" 2>/dev/null | grep -c "INSTALLER_VERSION=\"$INSTALLER_VERSION\"" || true)
if [ "$launcher_hardcoded" != "0" ]; then
  echo "FAIL: launcher heredoc hardcodes INSTALLER_VERSION (use __INSTALLER_VERSION__ placeholder)"; fail=1
else
  echo "OK: launcher uses placeholder"
fi

# tests must not hardcode the CLI version either
if grep -qE 'EXPECTED_VERSION="1\.19\.5"|EXPECTED_VERSION=1\.19\.5' "$ROOT/tests/test-proot.sh" 2>/dev/null; then
  echo "FAIL: tests/test-proot.sh hardcodes CLI version"; fail=1
else
  echo "OK: tests read version dynamically"
fi

readme="$ROOT/README.md"
if grep -q 'raw.githubusercontent.com/[^ ]*/main/install.sh' "$readme" 2>/dev/null; then
  echo "OK: README install link uses main"
else
  echo "FAIL: README install link must point to main (latest)"; fail=1
fi
if grep -qE 'raw\.githubusercontent\.com/[^ ]+/v[0-9]+\.[0-9]+\.[0-9]+-proot/install\.sh' "$readme" 2>/dev/null; then
  echo "FAIL: README pins install link to a tag (stale tags ship old bugs)"; fail=1
fi
badge_ver="${INSTALLER_VERSION#proot-}"
if grep -q "version-${badge_ver}--proot" "$readme" 2>/dev/null; then
  echo "OK: README badge version = $badge_ver"
else
  echo "FAIL: README badge version != $badge_ver"; fail=1
fi

[ "$fail" -eq 0 ] && echo "VERSION CHECK PASSED" || echo "VERSION CHECK FAILED"
exit "$fail"
