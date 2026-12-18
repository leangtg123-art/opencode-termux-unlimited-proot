#!/data/data/com.termux/files/usr/bin/bash
set -uo pipefail

CONTAINER="ubuntu"
CHECK_PROXY=1
FAIL_COUNT=0
WARN_COUNT=0

pass() { printf 'PASS: %s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
warn() { printf 'WARN: %s\n' "$*"; WARN_COUNT=$((WARN_COUNT + 1)); }

while [ "$#" -gt 0 ]; do
    case "$1" in
        --container)
            [ "$#" -ge 2 ] || { fail "--container requires a value"; exit 1; }
            CONTAINER="$2"
            shift
            ;;
        --no-proxy)
            CHECK_PROXY=0
            ;;
        -h|--help)
            printf 'Usage: %s [--container NAME] [--no-proxy]\n' "$(basename "$0")"
            exit 0
            ;;
        *)
            printf 'Unknown argument: %s\n' "$1" >&2
            exit 2
            ;;
    esac
    shift
done

ROOTFS_DIR_NEW="${PREFIX:-}/var/lib/proot-distro/containers/${CONTAINER}"
ROOTFS_DIR_OLD="${PREFIX:-}/var/lib/proot-distro/installed-rootfs/${CONTAINER}"
ROOTFS_DIR="$ROOTFS_DIR_NEW"
[ -d "$ROOTFS_DIR_NEW" ] || ROOTFS_DIR="$ROOTFS_DIR_OLD"
OPENCODE_BIN="$HOME/.local/bin/opencode-bin"
EXPECTED_VERSION="1.19.5"

check_proot_distro() {
    if command -v proot-distro >/dev/null 2>&1; then
        pass "proot-distro available"
    else
        fail "proot-distro not found in PATH"
    fi
}

check_rootfs() {
    if [ -d "$ROOTFS_DIR" ]; then
        pass "container rootfs exists: $ROOTFS_DIR"
    else
        fail "container rootfs missing: $ROOTFS_DIR"
    fi
}

check_glibc() {
    local out
    out="$( { proot-distro login "$CONTAINER" -- /usr/bin/ldd --version 2>&1 || true; } | head -n1 )"
    if printf '%s\n' "$out" | grep -qiE 'GNU libc|GLIBC' && ! printf '%s\n' "$out" | grep -qiE 'Android|bionic'; then
        pass "guest glibc loader: $out"
    else
        fail "guest loader is not GNU libc: ${out:-<empty>}"
    fi
}

check_home_visible() {
    if proot-distro login "$CONTAINER" -- test -d "$HOME" >/dev/null 2>&1; then
        pass "host HOME visible inside guest: $HOME"
    else
        fail "host HOME not visible inside guest: $HOME"
    fi
}

check_opencode_bin() {
    if [ ! -e "$OPENCODE_BIN" ]; then
        fail "opencode-bin missing at $OPENCODE_BIN (hint: run install.sh or place the binary there)"
        return
    fi
    local out
    out="$(proot-distro login "$CONTAINER" -- "$OPENCODE_BIN" --version 2>&1 || true)"
    if printf '%s\n' "$out" | grep -q "$EXPECTED_VERSION"; then
        pass "opencode-bin --version: $(printf '%s' "$out" | head -n1)"
    else
        fail "opencode-bin --version did not report $EXPECTED_VERSION (got: ${out:-<empty>}; hint: reinstall binary at $OPENCODE_BIN)"
    fi
}

check_proxy() {
    if [ "$CHECK_PROXY" -ne 1 ]; then
        return
    fi
    if curl -s --max-time 2 http://127.0.0.1:8080/healthz >/dev/null 2>&1; then
        pass "proxy healthz reachable on 127.0.0.1:8080"
    else
        warn "proxy healthz not reachable on 127.0.0.1:8080"
    fi
}

check_git() {
    local out
    out="$(proot-distro login "$CONTAINER" -- git --version 2>&1 || true)"
    if printf '%s\n' "$out" | grep -q 'git version'; then
        pass "guest git: $(printf '%s' "$out" | head -n1)"
    else
        fail "guest git unavailable: ${out:-<empty>}"
    fi
}

check_proot_distro
if command -v proot-distro >/dev/null 2>&1; then
    check_rootfs
    check_glibc
    check_home_visible
    check_opencode_bin
    check_proxy
    check_git
else
    fail "skipping guest checks because proot-distro is unavailable"
fi

printf 'Summary: %d failed, %d warnings\n' "$FAIL_COUNT" "$WARN_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
