#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail

PROOT_CONTAINER="${PROOT_CONTAINER:-ubuntu}"
PROOT_IMAGE="${PROOT_IMAGE:-ubuntu:24.04}"
MARKER_DIR="${MARKER_DIR:-$HOME/.opencode-proot}"
MARKER_FILE="${MARKER_DIR}/rootfs-version"
ROOTFS_DIR_NEW="${PREFIX:-}/var/lib/proot-distro/containers/${PROOT_CONTAINER}/rootfs"
ROOTFS_DIR_OLD="${PREFIX:-}/var/lib/proot-distro/installed-rootfs/${PROOT_CONTAINER}"

status_info() { printf '[*] %s\n' "$*"; }
status_ok() { printf '[+] %s\n' "$*"; }
status_warn() { printf '[!] %s\n' "$*" >&2; }
die() { printf '[!] %s\n' "$*" >&2; exit 1; }

verify_termux() {
    local prefix="${PREFIX:-}"
    case "$prefix" in
        *com.termux*) ;;
        *) die "Not running in Termux: PREFIX='${prefix}' does not contain com.termux" ;;
    esac
    command -v proot-distro >/dev/null 2>&1 || die "proot-distro not found in PATH"
}

rootfs_dir_current() {
    local c
    for c in \
        "$ROOTFS_DIR_NEW" \
        "${PREFIX:-}/var/lib/proot-distro/installed-rootfs/${PROOT_CONTAINER}/rootfs" \
        "$ROOTFS_DIR_OLD" \
        "${PREFIX:-}/var/lib/proot-distro/containers/${PROOT_CONTAINER}"; do
        if [ -d "$c" ]; then printf '%s' "$c"; return 0; fi
    done
    return 1
}

rootfs_exists() {
    rootfs_dir_current >/dev/null 2>&1
}

rootfs_elf_arch() {
    local rf="$1" b magic em
    for b in "$rf/usr/bin/dpkg" "$rf/bin/sh" "$rf/usr/bin/apt-get"; do
        [ -f "$b" ] || continue
        magic="$(od -An -tx1 -N4 "$b" 2>/dev/null | tr -d ' \n')"
        [ "$magic" = "7f454c46" ] || continue
        em="$(od -An -tx1 -j18 -N2 "$b" 2>/dev/null | tr -d ' \n')"
        case "$em" in
            b700) printf '%s' arm64; return 0 ;;
            3e00) printf '%s' amd64; return 0 ;;
            0300) printf '%s' i386; return 0 ;;
            *) printf '%s' "unknown:$em"; return 0 ;;
        esac
    done
    return 1
}

ensure_rootfs() {
    if rootfs_exists; then
        status_ok "Container rootfs present: $(rootfs_dir_current)"
        return 0
    fi
    status_info "Container rootfs missing; installing $PROOT_IMAGE (arm64)"
    if ! proot-distro install -a aarch64 "$PROOT_IMAGE"; then
        status_warn "proot-distro install failed; retrying once"
        proot-distro install -a aarch64 "$PROOT_IMAGE" || die "proot-distro install $PROOT_IMAGE failed after retry"
    fi
    rootfs_exists || die "rootfs directory still missing after install: $ROOTFS_DIR_NEW"
    status_ok "Installed container rootfs: $(rootfs_dir_current)"
}

check_glibc_loader() {
    local output first_line
    status_info "Checking guest dynamic loader (expect GNU libc)"
    # FULL output scan, not head -n1: proot-distro 5.3.0 emits a
    # "can't sanitize binding /proc/self/fd/0" warning on stderr that
    # becomes line 1 and false-fails a healthy glibc guest.
    output="$(proot-distro login "$PROOT_CONTAINER" -- env -u LD_PRELOAD -u LD_LIBRARY_PATH -u LD_AUDIT -u LD_DEBUG /usr/bin/ldd --version 2>&1 || true)"
    first_line="$(printf '%s\n' "$output" | grep -iE 'GNU libc|GLIBC' | head -n1 || true)"
    if ! printf '%s\n' "$output" | grep -qiE 'GNU libc|GLIBC'; then
        die "Guest loader is not GNU glibc: ${first_line:-<empty/no glibc banner>}"
    fi
    if printf '%s\n' "$output" | grep -qiE 'Android|bionic' && ! printf '%s\n' "$output" | grep -qiE 'GNU libc|GLIBC'; then
        die "Guest loader is Android/bionic, not GNU glibc: ${first_line:-<empty>}"
    fi
    status_ok "Guest loader: $first_line"
}

ensure_resolv() {
    if [ ! -s "${PREFIX}/etc/resolv.conf" ]; then
        mkdir -p "${PREFIX}/etc"
        printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\nnameserver 1.0.0.1\n' > "${PREFIX}/etc/resolv.conf"
    fi
    local rf
    for rf in \
        "${PREFIX}/var/lib/proot-distro/containers/${PROOT_CONTAINER}/rootfs/etc/resolv.conf" \
        "${PREFIX}/var/lib/proot-distro/installed-rootfs/${PROOT_CONTAINER}/etc/resolv.conf"; do
        if [ -d "$(dirname "$rf")" ] && [ ! -s "$rf" ]; then
            cp "${PREFIX}/etc/resolv.conf" "$rf" 2>/dev/null || true
        fi
    done
}

provision_packages() {
    ensure_resolv
    local log_file="${MARKER_DIR}/provision.log"
    mkdir -p "$MARKER_DIR"
    local pkgs='bash coreutils ca-certificates curl git ripgrep jq python3 unzip xz-utils procps'
    status_info "Provisioning packages inside $PROOT_CONTAINER"
    if ! proot-distro login "$PROOT_CONTAINER" -- \
        env -u LD_PRELOAD -u LD_LIBRARY_PATH -u LD_AUDIT -u LD_DEBUG DEBIAN_FRONTEND=noninteractive bash -c \
        "apt-get update && apt-get install -y --no-install-recommends $pkgs" \
        >"$log_file" 2>&1; then
        status_warn "First provisioning attempt failed; retrying with IPv4 + fresh DNS"
        ensure_resolv
        if ! proot-distro login "$PROOT_CONTAINER" -- \
            env -u LD_PRELOAD -u LD_LIBRARY_PATH -u LD_AUDIT -u LD_DEBUG DEBIAN_FRONTEND=noninteractive bash -c \
            "apt-get -o Acquire::ForceIPv4=true -o Acquire::Retries=3 update && apt-get -o Acquire::ForceIPv4=true -o Acquire::Retries=3 install -y --no-install-recommends $pkgs" \
            >"$log_file" 2>&1; then
            tail -n 25 "$log_file" >&2 || true
            die "Package provisioning failed inside $PROOT_CONTAINER (full log: $log_file)"
        fi
    fi
    rm -f "$log_file"
    status_ok "Packages provisioned"
}

write_marker() {
    local ts
    mkdir -p "$MARKER_DIR"
    chmod 700 "$MARKER_DIR" 2>/dev/null || true
    ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    {
        printf '%s\n' "$PROOT_IMAGE"
        printf '%s\n' "$ts"
    } > "$MARKER_FILE"
    chmod 600 "$MARKER_FILE"
    status_ok "Wrote marker: $MARKER_FILE"
}

marker_exists() {
    [ -f "$MARKER_FILE" ] && [ -s "$MARKER_FILE" ]
}

main() {
    local mode="provision"
    local force=0
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --check) mode="check" ;;
            --force-reprovision) force=1 ;;
            -h|--help)
                printf 'Usage: %s [--check] [--force-reprovision]\n' "$(basename "$0")"
                return 0
                ;;
            *) die "Unknown argument: $1" ;;
        esac
        shift
    done

    status_info "Verifying Termux environment"
    verify_termux
    status_ok "Termux environment OK (PREFIX=${PREFIX})"

    if [ "$mode" = "check" ]; then
        status_info "Check mode: verify only"
        rootfs_exists || die "Container rootfs missing: $ROOTFS_DIR_NEW"
        status_ok "Container rootfs present: $(rootfs_dir_current)"
        check_glibc_loader
        marker_exists || die "Marker missing: $MARKER_FILE"
        status_ok "Marker present: $MARKER_FILE"
        status_ok "Check passed"
        return 0
    fi

    ensure_rootfs
    local guest_arch
    guest_arch="$(rootfs_elf_arch "$(rootfs_dir_current)" || true)"
    if [ -z "$guest_arch" ]; then
        guest_arch="$(proot-distro login "$PROOT_CONTAINER" -- dpkg --print-architecture 2>/dev/null | tr -d '\r\n' || true)"
        [ "$guest_arch" = "aarch64" ] && guest_arch="arm64"
    fi
    if [ "$guest_arch" != "arm64" ]; then
        status_warn "Container architecture is '${guest_arch:-unknown}', expected arm64; reinstalling container"
        proot-distro remove "$PROOT_CONTAINER" >/dev/null 2>&1 || true
        proot-distro install -a aarch64 "$PROOT_IMAGE" || die "Failed to reinstall $PROOT_IMAGE"
        rootfs_exists || die "rootfs missing after reinstall"
        guest_arch="$(rootfs_elf_arch "$(rootfs_dir_current)" || true)"
        if [ -z "$guest_arch" ]; then
            guest_arch="$(proot-distro login "$PROOT_CONTAINER" -- dpkg --print-architecture 2>/dev/null | tr -d '\r\n' || true)"
            [ "$guest_arch" = "aarch64" ] && guest_arch="arm64"
        fi
        [ "$guest_arch" = "arm64" ] || die "Reinstalled container architecture is '${guest_arch:-unknown}', expected arm64"
    fi
    check_glibc_loader

    if [ "$force" -eq 1 ]; then
        status_info "Force reprovision requested"
        provision_packages
        write_marker
    elif marker_exists; then
        status_ok "Marker present and loader valid; skipping apt provisioning"
    else
        status_info "Marker missing; provisioning packages"
        provision_packages
        write_marker
    fi

    status_ok "Ubuntu proot rootfs ready for OpenCode"
}

main "$@"
