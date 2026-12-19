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
# Version from VERSION file (single source); fallback: any X.Y.Z from binary --version
EXPECTED_VERSION=""
if [ -f "$(dirname "$0")/../VERSION" ]; then
    EXPECTED_VERSION="$(grep -E '^OPENCODE_CLI_VERSION=' "$(dirname "$0")/../VERSION" 2>/dev/null | head -n1 | cut -d= -f2- | tr -d '" \r')"
fi
[ -n "$EXPECTED_VERSION" ] || EXPECTED_VERSION="$(grep -m1 -E '^[0-9]+\.[0-9]+\.[0-9]+$' "$(dirname "$0")/../VERSION" 2>/dev/null | head -n1 || true)"
[ -n "$EXPECTED_VERSION" ] || EXPECTED_VERSION="unknown"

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
    local out line
    # FULL scan (not head -n1): 5.3.0 /proc/self/fd/0 warning must not false-fail.
    out="$(proot-distro login "$CONTAINER" -- env -u LD_PRELOAD -u LD_LIBRARY_PATH -u LD_AUDIT -u LD_DEBUG /usr/bin/ldd --version 2>&1 || true)"
    line="$(printf '%s\n' "$out" | grep -iE 'GNU libc|GLIBC' | head -n1 || true)"
    if printf '%s\n' "$out" | grep -qiE 'GNU libc|GLIBC' && ! printf '%s\n' "$out" | grep -qiE 'Android|bionic'; then
        pass "guest glibc loader: $line"
    else
        fail "guest loader is not GNU libc: ${line:-<empty>}"
    fi
}

check_elf_arch() {
    local rf="" em="" b
    for rf in "${PREFIX:-}/var/lib/proot-distro/containers/${CONTAINER}/rootfs" "${PREFIX:-}/var/lib/proot-distro/installed-rootfs/${CONTAINER}/rootfs" "${PREFIX:-}/var/lib/proot-distro/installed-rootfs/${CONTAINER}" "${PREFIX:-}/var/lib/proot-distro/containers/${CONTAINER}"; do
        [ -d "$rf" ] && break
        rf=""
    done
    [ -n "$rf" ] || { fail "rootfs ELF arch: no rootfs dir found"; return; }
    for b in "$rf/usr/bin/dpkg" "$rf/bin/sh" "$rf/usr/bin/apt-get"; do
        [ -f "$b" ] || continue
        em="$(od -An -tx1 -j18 -N2 "$b" 2>/dev/null | tr -d ' \n')"
        [ -n "$em" ] || continue
        break
    done
    if [ "$em" = "b700" ]; then
        pass "rootfs ELF arch: arm64"
    else
        fail "rootfs ELF arch: '${em:-unknown}' != b700/arm64 (Fix: proot-distro remove ${CONTAINER}; proot-distro install -a aarch64 ubuntu:24.04)"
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
    check_elf_arch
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
