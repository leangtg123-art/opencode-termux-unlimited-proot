#!/usr/bin/env bash
# Resolver matrix: VERSION-first, releases API only as fallback.
# 403 from releases unauthenticated must NOT silence updates (3.2.1 bug).
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail=0

awk '/^resolve_latest_version\(\) \{/ {f=1} f {print} f && /^\}$/ {exit}' \
    "$ROOT/install.sh" > "$TMP/resolver.sh"
[ -s "$TMP/resolver.sh" ] || { echo "FAIL: resolve_latest_version not found"; exit 1; }

export UPDATE_REPO="test/repo"
# shellcheck source=/dev/null
. "$TMP/resolver.sh"

MODE=""
curl() {
    case "$*" in
        *releases*)
            if [ "$MODE" = "releases_ok" ] || [ "$MODE" = "both_ok" ]; then
                echo '{"tag_name":"v9.9.9"}'
                return 0
            fi
            return 22
            ;;
        *VERSION*)
            if [ "$MODE" = "version_ok" ] || [ "$MODE" = "both_ok" ]; then
                echo 'INSTALLER_VERSION=proot-9.9.9'
                return 0
            fi
            return 22
            ;;
        *) return 22 ;;
    esac
}

check() {
    local mode="$1" want="$2" got
    MODE="$mode"
    got="$(resolve_latest_version || true)"
    if [ "$got" = "$want" ]; then
        echo "PASS: $mode -> '$got'"
    else
        echo "FAIL: $mode -> '$got' (want '$want')"
        fail=1
    fi
}

check both_ok "proot-9.9.9"  # VERSION-first wins even when releases also answers
check version_ok "proot-9.9.9" # releases 403, VERSION 200 -> VERSION (3.2.1 fix)
check releases_ok "9.9.9"     # VERSION fails, releases 200 -> releases
check none ""                 # both fail -> empty (no poisoned cache)

echo "----"
if [ "$fail" -eq 0 ]; then
    echo "UPDATE RESOLVER PASSED"
else
    echo "UPDATE RESOLVER FAILED"
fi
exit "$fail"
