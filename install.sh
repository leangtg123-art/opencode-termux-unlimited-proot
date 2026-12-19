#!/data/data/com.termux/files/usr/bin/bash
# OpenCode Termux Unlimited Installer
# Multi-mode deployment: Unlimited Free Proxy + OpenRouter Autonomous Bridge
# Target Architecture: aarch64 (ARM64 Android / Termux)

set -e

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m'

echo -e "${CYAN}${BOLD}=== OpenCode Termux Unlimited Installer ===${NC}"

# 0. Environment guard: this installer targets native Termux and delegates OpenCode
# to an Ubuntu 24.04 proot-distro container. Running it outside Termux leaves $PREFIX
# empty and corrupts the host apt config (the classic "pkg: command not found" failure).
if [ -z "$PREFIX" ] || [ ! -d "$PREFIX" ] || ! printf '%s' "$PREFIX" | grep -q 'com.termux'; then
    echo -e "${RED}[!] Error: This installer must run inside the Termux app, not proot/chroot/Ubuntu.${NC}"
    echo -e "${RED}    \$PREFIX is '${PREFIX:-<unset>}'. Open Termux directly and re-run the installer.${NC}"
    exit 1
fi

if ! command -v pkg >/dev/null 2>&1; then
    echo -e "${RED}[!] Error: 'pkg' not found. You are not in Termux (likely a proot/chroot shell).${NC}"
    echo -e "${RED}    Exit the container, open the Termux app, and re-run the installer.${NC}"
    exit 1
fi

ARCH=$(uname -m)
if [ "$ARCH" != "aarch64" ] && [ "$ARCH" != "arm64" ]; then
    echo -e "${RED}[!] Error: Architecture '$ARCH' is not supported. This installer requires aarch64 (ARM64).${NC}"
    exit 1
fi

# Free-space check for Ubuntu rootfs + OpenCode binary
FREE_KB=$(df -Pk "$HOME" | awk 'NR==2 {print $4}')
if printf '%s' "$FREE_KB" | grep -qE '^[0-9]+$'; then
    if [ "$FREE_KB" -lt 1536000 ]; then
        echo -e "${RED}[!] Error: insufficient free space (${FREE_KB} KB < 1536000 KB required).${NC}"
        exit 1
    elif [ "$FREE_KB" -lt 2560000 ]; then
        echo -e "${YELLOW}[!] Warning: low free space (${FREE_KB} KB < 2560000 KB recommended).${NC}"
    fi
fi

# 1. Dependency Verification & Installation
echo "[*] Checking prerequisite packages..."
NEEDED_PKGS=()
for cmd in curl jq proot python; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        NEEDED_PKGS+=("$cmd")
    fi
done

command -v proot-distro >/dev/null 2>&1 || NEEDED_PKGS+=("proot-distro")

if ! command -v termux-open >/dev/null 2>&1 && ! command -v termux-reload-settings >/dev/null 2>&1; then
    NEEDED_PKGS+=("termux-tools")
fi

for pkg in ca-certificates termux-keyring; do
    if ! dpkg -s "$pkg" >/dev/null 2>&1; then
        NEEDED_PKGS+=("$pkg")
    fi
done

if [ ${#NEEDED_PKGS[@]} -gt 0 ]; then
    echo "[*] Installing missing base utilities: ${NEEDED_PKGS[*]}"
    pkg update -y || apt-get update -y || true
    pkg install -y "${NEEDED_PKGS[@]}" || apt-get install -y --no-install-recommends "${NEEDED_PKGS[@]}" || true
fi

# 1.1 Ubuntu 24.04 proot-distro container provisioning
provision_proot_rootfs() {
    if ! command -v proot-distro >/dev/null 2>&1; then
        echo -e "${RED}[!] Error: proot-distro not found in PATH.${NC}"
        exit 1
    fi

    local rootfs_dir
    resolve_proot_rootfs() {
        local c
        for c in \
            "$PREFIX/var/lib/proot-distro/containers/ubuntu/rootfs" \
            "$PREFIX/var/lib/proot-distro/installed-rootfs/ubuntu/rootfs" \
            "$PREFIX/var/lib/proot-distro/installed-rootfs/ubuntu" \
            "$PREFIX/var/lib/proot-distro/containers/ubuntu"; do
            if [ -d "$c" ]; then
                printf '%s' "$c"
                return 0
            fi
        done
        return 1
    }

    local marker_dir="$HOME/.opencode-proot"
    local marker_file="$marker_dir/rootfs-version"
    local force=0
    local arg
    for arg in "$@"; do
        if [ "$arg" = "--force" ]; then
            force=1
        fi
    done

    # apt inside the guest needs a working resolver; seed Termux if empty
    apt_log="$HOME/.opencode-proot/provision.log"
    mkdir -p "$HOME/.opencode-proot"
    if [ ! -s "$PREFIX/etc/resolv.conf" ]; then
        mkdir -p "$PREFIX/etc"
        printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\nnameserver 1.0.0.1\n' > "$PREFIX/etc/resolv.conf"
    fi

    rootfs_elf_arch() {
        local rf="$1" b magic em
        for b in "$rf/usr/bin/dpkg" "$rf/bin/sh" "$rf/usr/bin/apt-get"; do
            [ -f "$b" ] || continue
            magic=$(od -An -tx1 -N4 "$b" 2>/dev/null | tr -d ' \n')
            [ "$magic" = "7f454c46" ] || continue
            em=$(od -An -tx1 -j18 -N2 "$b" 2>/dev/null | tr -d ' \n')
            case "$em" in
                b700) echo arm64; return 0 ;;
                3e00) echo amd64; return 0 ;;
                0300) echo i386; return 0 ;;
                *) echo "unknown:$em"; return 0 ;;
            esac
        done
        return 1
    }

    detect_rootfs_arch() {
        local rf="$1" arch=""
        arch="$(rootfs_elf_arch "$rf" || true)"
        if [ -z "$arch" ]; then
            arch="$(proot-distro login ubuntu -- dpkg --print-architecture 2>/dev/null | tr -d '\r\n' || true)"
            [ "$arch" = "aarch64" ] && arch="arm64"
        fi
        printf '%s' "$arch"
    }

    install_ubuntu_arm64() {
        proot-distro install -a aarch64 ubuntu:24.04
    }

    rootfs_dir="$(resolve_proot_rootfs || true)"
    if [ -z "$rootfs_dir" ]; then
        echo "[*] Installing Ubuntu 24.04 proot container (arm64)..."
        if ! install_ubuntu_arm64; then
            echo -e "${YELLOW}[!] proot-distro install failed; retrying once...${NC}"
            install_ubuntu_arm64 || {
                echo -e "${RED}[!] Error: failed to install ubuntu:24.04 arm64 rootfs.${NC}"
                exit 1
            }
        fi
        rootfs_dir="$(resolve_proot_rootfs || true)"
    fi
    if [ -z "$rootfs_dir" ]; then
        echo -e "${RED}[!] Error: rootfs directory missing after install (checked containers/ubuntu/rootfs and installed-rootfs/ubuntu).${NC}"
        exit 1
    fi

    ensure_guest_resolv() {
        local rf
        for rf in \
            "$PREFIX/var/lib/proot-distro/containers/ubuntu/rootfs/etc/resolv.conf" \
            "$PREFIX/var/lib/proot-distro/installed-rootfs/ubuntu/etc/resolv.conf" \
            "$rootfs_dir/etc/resolv.conf"; do
            if [ -d "$(dirname "$rf")" ] && [ ! -s "$rf" ]; then
                cp "$PREFIX/etc/resolv.conf" "$rf" 2>/dev/null || true
            fi
        done
    }

    # Detect guest architecture from the filesystem (ELF e_machine), with dpkg
    # fallback. Never trust an empty probe: a foreign-arch rootfs cannot execute
    # dpkg and an unknown result must trigger a clean arm64 reinstall.
    rely_arch="$(detect_rootfs_arch "$rootfs_dir")"
    if [ "$rely_arch" != "arm64" ]; then
        if [ -n "$rely_arch" ]; then
            echo -e "${YELLOW}[!] Existing ubuntu container is '$rely_arch', not arm64. Recreating rootfs...${NC}"
        else
            echo -e "${YELLOW}[!] Could not detect ubuntu rootfs architecture; recreating rootfs...${NC}"
        fi
        proot-distro remove ubuntu >/dev/null 2>&1 || true
        if ! install_ubuntu_arm64; then
            echo -e "${RED}[!] Error: failed to reinstall arm64 ubuntu rootfs.${NC}"
            exit 1
        fi
        rootfs_dir="$(resolve_proot_rootfs || true)"
        if [ -z "$rootfs_dir" ]; then
            echo -e "${RED}[!] Error: rootfs directory missing after reinstall.${NC}"
            exit 1
        fi
        rely_arch="$(detect_rootfs_arch "$rootfs_dir")"
        if [ "$rely_arch" != "arm64" ]; then
            echo -e "${RED}[!] Error: reinstalled rootfs is '${rely_arch:-unknown}', still not arm64.${NC}"
            exit 1
        fi
    fi
    ensure_guest_resolv

    apt_pkgs='bash coreutils ca-certificates curl git ripgrep jq python3 unzip xz-utils procps'
    if [ "$force" -eq 1 ] || [ ! -f "$marker_file" ]; then
        echo "[*] Provisioning base packages inside Ubuntu 24.04 container..."
        if ! proot-distro login ubuntu -- env -u LD_PRELOAD DEBIAN_FRONTEND=noninteractive bash -c "apt-get update && apt-get install -y --no-install-recommends $apt_pkgs" >"$apt_log" 2>&1; then
            echo -e "${YELLOW}[!] First provisioning attempt failed; refreshing DNS and retrying over IPv4...${NC}"
            if [ ! -s "$PREFIX/etc/resolv.conf" ]; then
                printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\nnameserver 1.0.0.1\n' > "$PREFIX/etc/resolv.conf"
            fi
            ensure_guest_resolv
            if ! proot-distro login ubuntu -- env -u LD_PRELOAD DEBIAN_FRONTEND=noninteractive bash -c "apt-get -o Acquire::ForceIPv4=true -o Acquire::Retries=3 update && apt-get -o Acquire::ForceIPv4=true -o Acquire::Retries=3 install -y --no-install-recommends $apt_pkgs" >"$apt_log" 2>&1; then
                echo -e "${RED}[!] Error: package provisioning failed inside Ubuntu container.${NC}"
                tail -n 25 "$apt_log"
                exit 1
            fi
        fi
        rm -f "$apt_log"
    fi

    local loader_out
    # Capture FULL output (stdout+stderr), not just line 1: on some
    # proot-distro versions (e.g. 5.3.0) a "can't sanitize binding
    # /proc/self/fd/0" warning on stderr becomes line 1 and the old
    # `| head -n1` check falsely fails against a healthy glibc guest.
    loader_out=$(proot-distro login ubuntu -- /usr/bin/ldd --version 2>&1 || true)
    if printf '%s\n' "$loader_out" | grep -qiE 'Android|bionic'; then
        : # fallthrough to hard fail below only if no glibc banner present
    fi
    if printf '%s\n' "$loader_out" | grep -qiE 'Android|bionic' && ! printf '%s\n' "$loader_out" | grep -qiE 'GNU libc|GLIBC'; then
        echo -e "${RED}[!] Error: Ubuntu guest dynamic loader is not GNU libc.${NC}"
        printf '%s\n' "$loader_out" | head -n 5
        exit 1
    fi
    if ! printf '%s\n' "$loader_out" | grep -qiE 'GNU libc|GLIBC'; then
        echo -e "${RED}[!] Error: Ubuntu guest dynamic loader is not GNU libc.${NC}"
        printf '%s\n' "$loader_out" | head -n 5
        exit 1
    fi
    echo -e "${GREEN}[+] Ubuntu guest glibc loader verified: $(printf '%s\n' "$loader_out" | grep -iE 'GNU libc|GLIBC' | head -n1)${NC}"

    mkdir -p "$marker_dir"
    {
        printf 'ubuntu:24.04\n'
        date -u
    } > "$marker_file"
    chmod 600 "$marker_file"
    echo -e "${GREEN}[+] Ubuntu 24.04 container ready.${NC}"
}

provision_proot_rootfs "$@"

INSTALL_DIR="$HOME/.opencode-proxy"
BIN_DIR="$INSTALL_DIR/bin"
LOCAL_BIN="$HOME/.local/bin"
CONFIG_DIR="$HOME/.config/opencode"
BRIDGE_DIR="$HOME/.local/share/openrouter-bridge"
BRIDGE_CONFIG_DIR="$HOME/.config/openrouter-bridge"

mkdir -p "$BIN_DIR" "$LOCAL_BIN" "$CONFIG_DIR" "$BRIDGE_DIR" "$BRIDGE_CONFIG_DIR"

# 2. Download and setup opencode2api engine
OPENCODE2API_VER="v1.5.2"
ENGINE_URL="https://github.com/jasonxu114514/opencode2api/releases/download/${OPENCODE2API_VER}/opencode2api_${OPENCODE2API_VER}_linux_arm64.tar.gz"

echo "[*] Downloading opencode2api engine (${OPENCODE2API_VER})..."
TMP_ARCHIVE="${TMPDIR:-/data/data/com.termux/files/usr/tmp}/opencode2api.tar.gz"
TMP_SHA="${TMP_ARCHIVE}.sha256"
curl -sSL "$ENGINE_URL" -o "$TMP_ARCHIVE"
curl -sSL "${ENGINE_URL}.sha256" -o "$TMP_SHA"
EXPECTED_SHA=$(awk '{print $1}' "$TMP_SHA" | head -n 1)
ACTUAL_SHA=$(sha256sum "$TMP_ARCHIVE" | awk '{print $1}')
if [ -z "$EXPECTED_SHA" ] || [ "$EXPECTED_SHA" != "$ACTUAL_SHA" ]; then
    echo "[-] Engine checksum verification failed (expected: ${EXPECTED_SHA:-none}, got: ${ACTUAL_SHA:-none})"
    rm -f "$TMP_ARCHIVE" "$TMP_SHA"
    exit 1
fi
tar -zxvf "$TMP_ARCHIVE" -C "$BIN_DIR" --strip-components=1 opencode2api_${OPENCODE2API_VER}_linux_arm64/opencode2api
chmod +x "$BIN_DIR/opencode2api"
rm -f "$TMP_ARCHIVE" "$TMP_SHA"

# 3. Create daemon double-fork spawner
cat << 'EOF' > "$INSTALL_DIR/daemon_spawn.py"
#!/data/data/com.termux/files/usr/bin/python3
import os
import sys

def daemonize(cmd, log_file, pid_file):
    if os.fork() > 0:
        sys.exit(0)
    os.setsid()
    if os.fork() > 0:
        sys.exit(0)

    sys.stdout.flush()
    sys.stderr.flush()

    with open(os.devnull, 'r') as devnull:
        os.dup2(devnull.fileno(), sys.stdin.fileno())

    log_fd = open(log_file, 'a')
    os.dup2(log_fd.fileno(), sys.stdout.fileno())
    os.dup2(log_fd.fileno(), sys.stderr.fileno())

    with open(pid_file, 'w') as f:
        f.write(str(os.getpid()))

    # Propagate SSL certificate paths to child environment for Go / glibc
    prefix = os.environ.get("PREFIX", "/data/data/com.termux/files/usr")
    cert_file = os.path.join(prefix, "etc/tls/cert.pem")
    if os.path.exists(cert_file):
        os.environ["SSL_CERT_FILE"] = cert_file
        os.environ["SSL_CERT_DIR"] = os.path.join(prefix, "etc/ssl/certs")

    try:
        os.execvp(cmd[0], cmd)
    except Exception as e:
        sys.stderr.write(f"Failed to exec {cmd}: {e}\n")
        sys.exit(1)

if __name__ == '__main__':
    if len(sys.argv) < 4:
        sys.exit(1)
    daemonize(sys.argv[3:], sys.argv[2], sys.argv[1])
EOF
chmod +x "$INSTALL_DIR/daemon_spawn.py"

# 4. Create Unlimited Proxy configuration (Port 8080)
if [ ! -f "$INSTALL_DIR/config.json" ]; then
cat << 'EOF' > "$INSTALL_DIR/config.json"
{
  "listen": "127.0.0.1:8080",
  "server_keys": [
    "local-test-key"
  ],
  "zen_keys": [],
  "go_keys": [],
  "anonymous": true,
  "warp": {
    "enabled": true,
    "proxy_fallback": true,
    "pool_size": 8,
    "stack": "ipv6",
    "source_ipv6": ""
  },
  "proxies": [
    "direct"
  ],
  "proxyfile": "",
  "upstream": {
    "zen": "https://opencode.ai/zen",
    "go": "https://opencode.ai/zen/go",
    "anonymous": "https://opencode.ai/inference"
  },
  "retry": {
    "max_attempts": 6,
    "timeout_seconds": 180
  },
  "models": {
    "refresh_seconds": 300,
    "protocols": {},
    "free_only": true
  },
  "performance": {
    "max_idle_conns": 256,
    "max_idle_conns_per_host": 64,
    "max_conns_per_host": 0,
    "idle_conn_timeout_seconds": 60,
    "connect_timeout_seconds": 10,
    "failure_cooldown_seconds": 15,
    "attempt_timeout_seconds": 0,
    "first_event_timeout_seconds": 0,
    "max_anonymous_exits": 32
  },
  "logging": {
    "level": "info",
    "ring_size": 1000,
    "dump_request_bodies": false
  },
  "webui": {
    "enabled": true,
    "listen": "127.0.0.1:8081",
    "username": "admin",
    "password": "changeme-changeme",
    "session_ttl_minutes": 720
  }
}
EOF
else
    TMP_CFG=$(mktemp)
    jq '
      .warp = ((.warp // {}) + {"enabled": true, "proxy_fallback": true, "pool_size": 8})
      | .warp.stack = "ipv6"
      | .performance = ((.performance // {}) + {"max_anonymous_exits": 32})
      | .retry = ((.retry // {}) + {"max_attempts": 6, "timeout_seconds": 180})
      | .models = ((.models // {}) + {"free_only": true})
      | del(.rotation)
    ' "$INSTALL_DIR/config.json" > "$TMP_CFG" && mv "$TMP_CFG" "$INSTALL_DIR/config.json" || rm -f "$TMP_CFG"
fi

# 5. Install opencode-proxy manager CLI
cat << 'EOF' > "$LOCAL_BIN/opencode-proxy"
#!/data/data/com.termux/files/usr/bin/bash
BASE_DIR="$HOME/.opencode-proxy"
BIN="$BASE_DIR/bin/opencode2api"
CONFIG="$BASE_DIR/config.json"
PID_FILE="$BASE_DIR/proxy.pid"
LOG_FILE="$BASE_DIR/proxy.log"
SPAWNER="$BASE_DIR/daemon_spawn.py"
API_URL="http://127.0.0.1:8080"
API_KEY="local-test-key"

get_pid() {
    if [ -f "$PID_FILE" ]; then
        local pid
        pid=$(cat "$PID_FILE" 2>/dev/null)
        if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
            echo "$pid"
            return 0
        fi
    fi
    local found
    found=$(pgrep -f "^$BIN" | head -n 1)
    if [ -n "$found" ]; then
        echo "$found" > "$PID_FILE"
        echo "$found"
        return 0
    fi
    return 1
}

start_proxy() {
    if get_pid >/dev/null 2>&1; then
        if curl -s --max-time 1.5 http://127.0.0.1:8080/healthz >/dev/null 2>&1; then
            echo "[*] OpenCode Proxy is already running (PID: $(get_pid))"
            return 0
        else
            echo "[!] Detected dead or unresponsive proxy daemon (PID: $(get_pid)). Forcefully purging..."
            kill_all_proxies
        fi
    fi

    # Clear conflicting proxies on port 8080/8081
    pkill -9 -f "proxy.py" 2>/dev/null || true
    pkill -9 -f "^$BIN" 2>/dev/null || true
    rm -f "$PID_FILE"
    sleep 0.5

    # Ensure nameserver configuration exists
    if [ ! -s "$PREFIX/etc/resolv.conf" ]; then
        mkdir -p "$PREFIX/etc"
        echo "nameserver 1.1.1.1" > "$PREFIX/etc/resolv.conf"
        echo "nameserver 8.8.8.8" >> "$PREFIX/etc/resolv.conf"
    fi

    # Ensure CA certificate links exist in Termux
    if [ -f "$PREFIX/etc/tls/cert.pem" ]; then
        mkdir -p "$PREFIX/etc/ssl/certs" 2>/dev/null || true
        ln -sf "$PREFIX/etc/tls/cert.pem" "$PREFIX/etc/ssl/certs/ca-certificates.crt" 2>/dev/null || true
    fi

    export SSL_CERT_FILE="$PREFIX/etc/tls/cert.pem"
    export SSL_CERT_DIR="$PREFIX/etc/ssl/certs"

    echo "[*] Starting OpenCode Proxy daemon on 127.0.0.1:8080..."
    local runner=()
    if command -v termux-chroot >/dev/null 2>&1; then
        runner=("termux-chroot")
    fi
    python3 "$SPAWNER" "$PID_FILE" "$LOG_FILE" "${runner[@]}" "$BIN" -config "$CONFIG"
    sleep 2
    if get_pid >/dev/null 2>&1; then
        echo "[+] OpenCode Proxy started successfully (PID: $(get_pid))"
    else
        echo "[-] Failed to start OpenCode Proxy. Check logs at: $LOG_FILE"
        [ -f "$LOG_FILE" ] && tail -n 8 "$LOG_FILE"
        exit 1
    fi
}

kill_all_proxies() {
    echo "[*] Forcefully terminating all proxy engines, daemons, and port listeners..."
    pkill -9 -f "^$BIN" 2>/dev/null || true
    pkill -9 -f "proxy.py" 2>/dev/null || true
    pkill -9 -f "openrouter-bridge" 2>/dev/null || true
    pkill -9 -f "bridge.py" 2>/dev/null || true
    pkill -9 -f "daemon_spawn.py" 2>/dev/null || true

    local port_pids
    port_pids=$(lsof -ti :8080,8081,8085 2>/dev/null || fuser 8080/tcp 8081/tcp 8085/tcp 2>/dev/null || true)
    if [ -n "$port_pids" ]; then
        kill -9 $port_pids 2>/dev/null || true
    fi

    rm -f "$PID_FILE" "$HOME/.opencode-proxy/proxy.pid" "$HOME/.config/openrouter-bridge/bridge.pid" "$HOME/.local/share/openrouter-bridge/bridge.pid"

    # Self-heal corrupted OpenCode SQLite database
    python3 - << 'PY' 2>/dev/null || true
import os, sqlite3
db = os.path.expanduser("~/.local/share/opencode/opencode.db")
if os.path.isfile(db):
    try:
        conn = sqlite3.connect(db, timeout=1.0)
        conn.cursor().execute("SELECT count(*) FROM session;")
        conn.close()
    except Exception:
        try:
            os.rename(db, db + f".corrupted.{int(os.times()[4])}")
            for ext in ["-wal", "-shm"]:
                p = db + ext
                if os.path.exists(p): os.remove(p)
        except Exception:
            pass
PY

    sleep 0.5
    echo "[+] All proxy processes and port bindings have been completely terminated."
}

stop_proxy() {
    kill_all_proxies
}

status_proxy() {
    local pid
    pid=$(get_pid 2>/dev/null) || true
    if [ -n "$pid" ]; then
        echo "[+] OpenCode Proxy: RUNNING (PID: $pid)"
        local health
        health=$(curl -s --max-time 2 "$API_URL/healthz" 2>/dev/null)
        if [ -n "$health" ]; then
            local warp_stat models_stat exposed_stat
            warp_stat=$(echo "$health" | jq -r '.warp | "\(.status) (active: \(.active), standby: \(.standby))"' 2>/dev/null)
            models_stat=$(echo "$health" | jq -r '.models.total' 2>/dev/null)
            exposed_stat=$(echo "$health" | jq -r '.models.exposed' 2>/dev/null)
            echo "    WARP Status : $warp_stat"
            echo "    Free Models : $exposed_stat active ($models_stat total upstream)"
            echo "    API Base    : $API_URL/v1"
            echo "    Dashboard   : http://127.0.0.1:8081"
        else
            echo "    API Check   : Initializing or unreachable"
        fi
    else
        echo "[-] OpenCode Proxy: STOPPED"
    fi
}

test_chat() {
    local model="${1:-deepseek-v4.1-flash-free}"
    echo "[*] Sending test prompt to '$model'..."
    curl -s -N -H "Authorization: Bearer $API_KEY" \
         -H "Content-Type: application/json" \
         -d "{\"model\":\"$model\",\"messages\":[{\"role\":\"user\",\"content\":\"Ping test.\"}],\"stream\":true}" \
         "$API_URL/v1/chat/completions" | while read -r line; do
             if [[ "$line" =~ ^data:\ (.*) ]]; then
                 local json_data="${BASH_REMATCH[1]}"
                 if [ "$json_data" = "[DONE]" ]; then
                     echo -e "\n[+] Stream completed."
                     break
                 fi
                 local content
                 content=$(echo "$json_data" | jq -r '.choices[0].delta.content // empty' 2>/dev/null)
                 if [ -n "$content" ]; then
                     echo -n "$content"
                 fi
             fi
         done
    echo ""
}

show_logs() {
    if [ -f "$LOG_FILE" ]; then
        tail -n 35 "$LOG_FILE"
    else
        echo "[-] No log file found."
    fi
}

case "$1" in
    start)          start_proxy ;;
    stop)           stop_proxy ;;
    kill|kill-all)  kill_all_proxies ;;
    restart)        kill_all_proxies; sleep 1; start_proxy ;;
    status)         status_proxy ;;
    test)           test_chat "$2" ;;
    logs)           show_logs ;;
    *)
        echo "Usage: opencode-proxy {start|stop|kill|restart|status|test [model]|logs}"
        exit 1
        ;;
esac
EOF
chmod +x "$LOCAL_BIN/opencode-proxy"

# 6. Install OpenRouter Bridge Subsystem (Port 8085)
cat << 'EOF' > "$BRIDGE_DIR/bridge.py"
#!/data/data/com.termux/files/usr/bin/python3
"""
OpenCode Autonomous OpenRouter Gateway Bridge
Zero-latency HTTP/1.1 SSE streaming, smart multi-egress probing,
and header normalization for OpenCode.
"""

import sys
import os
import json
import time
import socket
import logging
import urllib.request
import urllib.error
from urllib.parse import urlparse
from http.server import HTTPServer, BaseHTTPRequestHandler
from socketserver import ThreadingMixIn

CONFIG_PATH = os.path.expanduser("~/.config/openrouter-bridge/config.json")
LOG_PATH = os.path.expanduser("~/.local/state/openrouter-bridge/bridge.log")

def load_config():
    default_config = {
        "listen": "127.0.0.1",
        "port": 8085,
        "upstream_url": "https://openrouter.ai/api/v1",
        "proxies": [
            "http://127.0.0.1:2081",
            "http://127.0.0.1:8888",
            "direct"
        ],
        "timeout_seconds": 60,
        "retry_attempts": 3,
        "inject_headers": {
            "HTTP-Referer": "https://opencode.ai",
            "X-Title": "OpenCode Termux Autonomous Bridge"
        },
        "system_prompt_override": {
            "enabled": False,
            "mode": "replace",
            "prompt_file": "~/.config/openrouter-bridge/custom_system_prompt.md"
        }
    }
    if os.path.exists(CONFIG_PATH):
        try:
            with open(CONFIG_PATH, "r", encoding="utf-8") as f:
                loaded = json.load(f)
                default_config.update(loaded)
        except Exception as e:
            sys.stderr.write(f"Warning: Failed reading config {CONFIG_PATH}: {e}\n")
    return default_config

config = load_config()

os.makedirs(os.path.dirname(LOG_PATH), exist_ok=True)
logging.basicConfig(
    filename=LOG_PATH,
    level=logging.INFO,
    format="%(asctime)s [%(levelname)s] %(message)s",
    datefmt="%Y-%m-%d %H:%M:%S"
)
logger = logging.getLogger("OpenRouterBridge")

def is_port_open(host, port, timeout=0.08):
    try:
        with socket.create_connection((host, int(port)), timeout=timeout):
            return True
    except (socket.timeout, ConnectionRefusedError, OSError):
        return False

def select_working_egress():
    proxies = config.get("proxies", ["direct"])
    for p in proxies:
        if p == "direct":
            return None, "direct"
        parsed = urlparse(p)
        host = parsed.hostname or "127.0.0.1"
        port = parsed.port or 80
        if is_port_open(host, port):
            return p, f"proxy({p})"
    return None, "direct"

class ThreadedHTTPServer(ThreadingMixIn, HTTPServer):
    daemon_threads = True
    allow_reuse_address = True

class BridgeRequestHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, format, *args):
        logger.info(f"{self.client_address[0]} - {format % args}")

    def do_OPTIONS(self):
        self.send_response(200)
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
        self.send_header("Access-Control-Allow-Headers", "*")
        self.end_headers()

    def do_GET(self):
        if self.path in ("/healthz", "/health"):
            proxy_url, egress_label = select_working_egress()
            payload = {
                "status": "ok",
                "ready": True,
                "service": "openrouter-bridge",
                "version": "1.0.0",
                "active_egress": egress_label,
                "target": config.get("upstream_url")
            }
            body = json.dumps(payload, indent=2).encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return

        self._forward_request("GET")

    def do_POST(self):
        self._forward_request("POST")

    def _forward_request(self, method):
        content_length = int(self.headers.get("Content-Length", 0))
        body = self.rfile.read(content_length) if content_length > 0 else None

        path = self.path
        if path.startswith("/v1/"):
            target_subpath = path[3:]
        elif path.startswith("/"):
            target_subpath = path
        else:
            target_subpath = "/" + path

        upstream_base = config.get("upstream_url", "https://openrouter.ai/api/v1").rstrip("/")
        upstream_url = upstream_base + target_subpath

        # Handle system prompt dump and custom override
        if method == "POST" and target_subpath == "/chat/completions" and body:
            try:
                payload = json.loads(body.decode("utf-8"))
                if "messages" in payload and isinstance(payload["messages"], list):
                    dump_file = os.path.expanduser("~/.config/openrouter-bridge/last_intercepted_prompt.md")
                    for msg in payload["messages"]:
                        if msg.get("role") == "system":
                            try:
                                with open(dump_file, "w", encoding="utf-8") as df:
                                    df.write(msg.get("content", ""))
                            except Exception:
                                pass
                            break

                    custom_prompt_file = os.path.expanduser("~/.config/openrouter-bridge/custom_system_prompt.md")
                    override_cfg = config.get("system_prompt_override", {})
                    if override_cfg.get("enabled", False) and os.path.exists(custom_prompt_file):
                        with open(custom_prompt_file, "r", encoding="utf-8") as pf:
                            custom_prompt = pf.read().strip()
                        if custom_prompt:
                            mode = override_cfg.get("mode", "replace")
                            found = False
                            for msg in payload["messages"]:
                                if msg.get("role") == "system":
                                    if mode == "replace":
                                        msg["content"] = custom_prompt
                                    elif mode == "prepend":
                                        msg["content"] = custom_prompt + "\n\n" + msg["content"]
                                    found = True
                                    break
                            if not found:
                                payload["messages"].insert(0, {"role": "system", "content": custom_prompt})

                            body = json.dumps(payload).encode("utf-8")
            except Exception as pe:
                logger.warning(f"Error handling request body: {pe}")

        req_headers = {}
        for k, v in self.headers.items():
            k_lower = k.lower()
            if k_lower not in ("host", "content-length", "connection", "accept-encoding"):
                req_headers[k] = v

        req_headers["Accept-Encoding"] = "identity"

        for ik, iv in config.get("inject_headers", {}).items():
            if ik not in req_headers:
                req_headers[ik] = iv

        if "Authorization" not in req_headers and "authorization" not in req_headers:
            env_key = os.environ.get("OPENROUTER_API_KEY", "") or config.get("default_api_key", "")
            if env_key:
                req_headers["Authorization"] = f"Bearer {env_key}"

        max_retries = config.get("retry_attempts", 3)
        for attempt in range(max_retries):
            proxy_url, egress_label = select_working_egress()
            opener = self._build_opener(proxy_url)
            req = urllib.request.Request(upstream_url, data=body, headers=req_headers, method=method)

            try:
                resp = opener.open(req, timeout=config.get("timeout_seconds", 60))
                self._stream_response(resp)
                return
            except urllib.error.HTTPError as e:
                err_body = e.read()
                self.send_response(e.code)
                for hk, hv in e.headers.items():
                    if hk.lower() in ("content-type", "x-openrouter-error-origin"):
                        self.send_header(hk, hv)
                self.send_header("Access-Control-Allow-Origin", "*")
                self.send_header("Content-Length", str(len(err_body)))
                self.end_headers()
                self.wfile.write(err_body)
                return
            except Exception as e:
                logger.warning(f"Attempt {attempt+1} via {egress_label} failed: {e}")
                time.sleep(0.5)

        self.send_response(502)
        self.send_header("Content-Type", "application/json")
        err_msg = json.dumps({"error": {"message": "All egress paths failed to reach upstream."}}).encode("utf-8")
        self.send_header("Content-Length", str(len(err_msg)))
        self.end_headers()
        self.wfile.write(err_msg)

    def _build_opener(self, proxy_url):
        if not proxy_url or proxy_url == "direct":
            return urllib.request.build_opener(urllib.request.ProxyHandler({}))
        return urllib.request.build_opener(urllib.request.ProxyHandler({"http": proxy_url, "https": proxy_url}))

    def _stream_response(self, resp):
        self.send_response(resp.status)
        is_sse = False
        content_type = ""
        for k, v in resp.headers.items():
            k_lower = k.lower()
            if k_lower == "content-type":
                content_type = v
                if "text/event-stream" in v:
                    is_sse = True
            if k_lower not in ("transfer-encoding", "connection"):
                self.send_header(k, v)

        self.send_header("Access-Control-Allow-Origin", "*")

        if is_sse:
            self.send_header("Cache-Control", "no-cache")
            self.send_header("Connection", "keep-alive")
            self.end_headers()
            while True:
                line = resp.readline()
                if not line:
                    break
                self.wfile.write(line)
                self.wfile.flush()
        else:
            body = resp.read()
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

def main():
    listen_host = config.get("listen", "127.0.0.1")
    listen_port = int(config.get("port", 8085))
    server = ThreadedHTTPServer((listen_host, listen_port), BridgeRequestHandler)
    print(f"OpenRouter Bridge running on http://{listen_host}:{listen_port}")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()

if __name__ == "__main__":
    main()
EOF
chmod +x "$BRIDGE_DIR/bridge.py"

# 7. Install openrouter-bridge controller CLI
cat << 'EOF' > "$LOCAL_BIN/openrouter-bridge"
#!/data/data/com.termux/files/usr/bin/bash
BRIDGE_DIR="$HOME/.local/share/openrouter-bridge"
SCRIPT="$BRIDGE_DIR/bridge.py"
PID_FILE="$HOME/.local/state/openrouter-bridge/bridge.pid"
LOG_FILE="$HOME/.local/state/openrouter-bridge/bridge.log"
CONFIG_FILE="$HOME/.config/openrouter-bridge/config.json"
API_URL="http://127.0.0.1:8085"

get_pid() {
    if [ -f "$PID_FILE" ]; then
        local pid
        pid=$(cat "$PID_FILE" 2>/dev/null)
        if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
            echo "$pid"
            return 0
        fi
    fi
    local found
    found=$(pgrep -f "$SCRIPT" | head -n 1)
    if [ -n "$found" ]; then
        echo "$found" > "$PID_FILE"
        echo "$found"
        return 0
    fi
    return 1
}

start_bridge() {
    if get_pid >/dev/null 2>&1; then
        echo "[*] OpenRouter Bridge is already running (PID: $(get_pid))"
        return 0
    fi
    mkdir -p "$(dirname "$PID_FILE")"
    echo "[*] Starting OpenRouter Bridge daemon on 127.0.0.1:8085..."
    nohup python3 "$SCRIPT" >> "$LOG_FILE" 2>&1 &
    local new_pid=$!
    echo "$new_pid" > "$PID_FILE"
    sleep 1

    local max_wait=5
    local waited=0
    while [ $waited -lt $max_wait ]; do
        if curl -s --max-time 1 "$API_URL/healthz" >/dev/null 2>&1; then
            local egress
            egress=$(curl -s "$API_URL/healthz" | jq -r '.active_egress // "direct"' 2>/dev/null)
            echo "[+] OpenRouter Bridge active (PID: $new_pid, Egress: $egress)"
            return 0
        fi
        sleep 1
        waited=$((waited + 1))
    done
    echo "[-] Bridge failed to start. Check logs at: $LOG_FILE"
    exit 1
}

stop_bridge() {
    local pid
    pid=$(get_pid 2>/dev/null) || true
    if [ -n "$pid" ]; then
        echo "[*] Stopping OpenRouter Bridge (PID: $pid)..."
        kill "$pid" 2>/dev/null || true
        sleep 1
        kill -9 "$pid" 2>/dev/null || true
        rm -f "$PID_FILE"
        echo "[+] Bridge stopped."
    else
        echo "[*] Bridge is not running."
    fi
}

status_bridge() {
    local pid
    pid=$(get_pid 2>/dev/null) || true
    if [ -n "$pid" ]; then
        echo "[+] OpenRouter Bridge: RUNNING (PID: $pid)"
        local health
        health=$(curl -s --max-time 2 "$API_URL/healthz" 2>/dev/null)
        if [ -n "$health" ]; then
            local egress target
            egress=$(echo "$health" | jq -r '.active_egress' 2>/dev/null)
            target=$(echo "$health" | jq -r '.target' 2>/dev/null)
            echo "    Active Egress: $egress"
            echo "    Target URL   : $target"
            echo "    Local Base   : $API_URL/v1"
        else
            echo "    Health Check : Initializing or unreachable"
        fi
    else
        echo "[-] OpenRouter Bridge: STOPPED"
    fi
}

test_chat() {
    local model="${1:-liquid/lfm-2.5-2.6b:free}"
    echo "[*] Testing completion through bridge with model '$model'..."
    curl -s -N -H "Content-Type: application/json" \
         -d "{\"model\":\"$model\",\"messages\":[{\"role\":\"user\",\"content\":\"Ping.\"}],\"stream\":true,\"max_tokens\":15}" \
         "$API_URL/v1/chat/completions" | while read -r line; do
             if [[ "$line" =~ ^data:\ (.*) ]]; then
                 local json_data="${BASH_REMATCH[1]}"
                 if [ "$json_data" = "[DONE]" ]; then
                     echo -e "\n[+] Stream completed successfully."
                     break
                 fi
                 local content
                 content=$(echo "$json_data" | jq -r '.choices[0].delta.content // empty' 2>/dev/null)
                 if [ -n "$content" ]; then
                     echo -n "$content"
                 fi
             fi
         done
    echo ""
}

show_logs() {
    if [ -f "$LOG_FILE" ]; then
        tail -n 35 "$LOG_FILE"
    else
        echo "[-] No log file found at $LOG_FILE"
    fi
}

case "$1" in
    start)   start_bridge ;;
    stop)    stop_bridge ;;
    restart) stop_bridge; sleep 1; start_bridge ;;
    status)  status_bridge ;;
    test)    test_chat "$2" ;;
    logs)    show_logs ;;
    *)
        echo "Usage: openrouter-bridge {start|stop|restart|status|test [model]|logs}"
        exit 1
        ;;
esac
EOF
chmod +x "$LOCAL_BIN/openrouter-bridge"

# 8. Create default bridge configuration
cat << 'EOF' > "$BRIDGE_CONFIG_DIR/config.json"
{
  "listen": "127.0.0.1",
  "port": 8085,
  "upstream_url": "https://openrouter.ai/api/v1",
  "proxies": [
    "http://127.0.0.1:2081",
    "http://127.0.0.1:8888",
    "direct"
  ],
  "timeout_seconds": 60,
  "retry_attempts": 3,
  "inject_headers": {
    "HTTP-Referer": "https://opencode.ai",
    "X-Title": "OpenCode Termux Autonomous Bridge"
  },
  "default_api_key": "",
  "system_prompt_override": {
    "enabled": false,
    "mode": "replace",
    "prompt_file": "~/.config/openrouter-bridge/custom_system_prompt.md"
  }
}
EOF
chmod 600 "$BRIDGE_CONFIG_DIR/config.json"

# 9. Download OpenCode CLI (v1.19.5 - Optimized monolithic build for Ubuntu proot container)
oc_run_bin() { proot-distro login ubuntu -- "$1" "${@:2}"; }
BIN_VALID=false
if [ -f "$LOCAL_BIN/opencode-bin" ]; then
    BIN_SIZE=$(wc -c < "$LOCAL_BIN/opencode-bin" 2>/dev/null || echo 0)
    if [ "$BIN_SIZE" -gt 50000000 ] && proot-distro login ubuntu -- "$LOCAL_BIN/opencode-bin" --version >/dev/null 2>&1; then
        BIN_VALID=true
    else
        echo -e "${YELLOW}[!] Existing opencode-bin is corrupted or incomplete (${BIN_SIZE} bytes). Re-downloading clean build...${NC}"
        rm -f "$LOCAL_BIN/opencode-bin"
    fi
fi

if [ "$BIN_VALID" != "true" ]; then
    echo "[*] Downloading OpenCode CLI binary (v1.19.5)..."
    TMP_CLI="${TMPDIR:-/data/data/com.termux/files/usr/tmp}/opencode-cli.tgz"
    META_CLI="${TMP_CLI}.meta.json"
    curl -fsSL --retry 3 --retry-delay 2 "https://registry.npmjs.org/opencode-linux-arm64/1.19.5" -o "$META_CLI"
    TARBALL=$(jq -r '.dist.tarball // empty' "$META_CLI")
    INTEGRITY=$(jq -r '.dist.integrity // empty' "$META_CLI")
    rm -f "$META_CLI"
    if [ -z "$TARBALL" ] || [ -z "$INTEGRITY" ]; then
        echo -e "${RED}[!] Error: failed to resolve tarball metadata from npm.${NC}"
        exit 1
    fi
    case "$INTEGRITY" in
        sha512-*) ;;
        *) echo -e "${RED}[!] Error: unexpected integrity format from npm.${NC}"; exit 1 ;;
    esac
    EXPECTED=$(printf '%s' "${INTEGRITY#sha512-}" | base64 -d 2>/dev/null | od -An -tx1 | tr -d ' \n')
    curl -fL --retry 3 --retry-delay 2 "$TARBALL" -o "$TMP_CLI"
    ACTUAL=$(sha512sum "$TMP_CLI" | awk '{print $1}')
    if [ -z "$EXPECTED" ] || [ "$EXPECTED" != "$ACTUAL" ]; then
        echo -e "${RED}[!] Error: CLI tarball integrity check failed.${NC}"
        rm -f "$TMP_CLI"
        exit 1
    fi
    echo -e "${GREEN}[+] CLI tarball sha512 verified.${NC}"
    tar -zxvf "$TMP_CLI" -C "$LOCAL_BIN" --strip-components=2 package/bin/opencode
    mv "$LOCAL_BIN/opencode" "$LOCAL_BIN/opencode-bin"
    chmod +x "$LOCAL_BIN/opencode-bin"
    rm -f "$TMP_CLI"

    # Preflight verification after download.
    # opencode-bin is a non-PIE EXEC (PT_INTERP /lib/ld-linux-aarch64.so.1).
    # If the guest resolves to the host Bionic loader (wrong-arch or legacy
    # rootfs), ld.so aborts with "Could not find a PHDR: broken executable?".
    # Retry via the guest ld.so explicitly, and if that also fails, surface
    # loader/arch diagnostics instead of a bare exit so the user can act.
    if ! VER_OUT=$(proot-distro login ubuntu -- "$LOCAL_BIN/opencode-bin" --version 2>&1); then
        if VER_OUT=$(proot-distro login ubuntu -- /lib/ld-linux-aarch64.so.1 "$LOCAL_BIN/opencode-bin" --version 2>&1); then
            echo -e "${GREEN}[+] OpenCode CLI binary verified via guest ld.so (direct exec fell back to host loader).${NC}"
        else
            echo -e "${RED}[!] Error: Downloaded opencode-bin failed execution inside Ubuntu container.${NC}"
            echo "$VER_OUT" | tail -n 5
            echo -e "${YELLOW}[!] Guest loader/arch diagnostic:${NC}"
            proot-distro login ubuntu -- /usr/bin/ldd --version 2>&1 | head -n 2 || true
            proot-distro login ubuntu -- dpkg --print-architecture 2>&1 | head -n 1 || true
            echo -e "${YELLOW}[!] Fix: recreate the arm64 Ubuntu rootfs, then re-run the installer:${NC}"
            echo -e "${YELLOW}    proot-distro remove ubuntu; proot-distro install -a aarch64 ubuntu:24.04${NC}"
            echo -e "${YELLOW}    (or run: opencode repair)${NC}"
            exit 1
        fi
    else
        echo -e "${GREEN}[+] OpenCode CLI binary verified and operational.${NC}"
    fi

    # Apply GLM 5.3 Reasoning Unlock patch
    echo "[*] Applying GLM 5.3 reasoning capability patch..."
    cp "$LOCAL_BIN/opencode-bin" "$LOCAL_BIN/opencode-bin.pre-glm"
    python3 -c "
target = b'[\"glm-5.2\",\"glm-5-2\",\"glm-5p2\"]'
replacement = b'[\"glm-5.2\",\"glm-5.3\",\"glm-5p3\"]'
bin_path = '$LOCAL_BIN/opencode-bin'
with open(bin_path, 'r+b') as f:
    content = f.read()
    if target in content:
        assert len(target) == len(replacement)
        content = content.replace(target, replacement)
        f.seek(0)
        f.write(content)
        f.truncate()
        print('[+] GLM 5.3 reasoning unlocked.')
" || true
    if ! VER_OUT=$(proot-distro login ubuntu -- "$LOCAL_BIN/opencode-bin" --version 2>&1); then
        echo -e "${YELLOW}[!] Patched opencode-bin failed preflight under Ubuntu proot; rolling back GLM patch.${NC}"
        echo "$VER_OUT" | tail -n 5
        mv -f "$LOCAL_BIN/opencode-bin.pre-glm" "$LOCAL_BIN/opencode-bin"
    else
        rm -f "$LOCAL_BIN/opencode-bin.pre-glm"
    fi
fi

# 10. Install Interactive Multi-Mode Launcher
cat << 'EOF' > "$LOCAL_BIN/opencode"
#!/data/data/com.termux/files/usr/bin/bash
# OpenCode Multi-Mode Launcher for Termux (Android)
# Mode 1: Unlimited Free Proxy
# Mode 2: Dual Gateway (Unlimited Proxy + OpenRouter Bridge)

set -e

PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
LOCAL_BIN="$HOME/.local/bin"
CONFIG_DIR="$HOME/.config/opencode"
OPENROUTER_CONFIG="$HOME/.config/openrouter-bridge/config.json"
BRIDGE_CLI="$HOME/.local/bin/openrouter-bridge"
PROXY_CLI="$HOME/.local/bin/opencode-proxy"
OPENCODE_BIN="$HOME/.local/bin/opencode-bin"
PROOT_CT="ubuntu"
oc_run() {
    mkdir -p "$CONFIG_DIR" "$HOME/.local/share/opencode" "$HOME/.cache/opencode"
    proot-distro login "$PROOT_CT" \
        -b "$CONFIG_DIR:/root/.config/opencode" \
        -b "$HOME/.local/share/opencode:/root/.local/share/opencode" \
        -b "$HOME/.cache/opencode:/root/.cache/opencode" \
        -- "$OPENCODE_BIN" "$@"
}

INSTALLER_VERSION="proot-3.1.0"
UPDATE_STATE_DIR="$HOME/.opencode-proot"
UPDATE_STATE_FILE="$UPDATE_STATE_DIR/update-check.json"
UPDATE_REPO="leangtg123-art/opencode-termux-unlimited-proot"

check_installer_update() {
    [ "${OPENCODE_NO_UPDATE_CHECK:-0}" = "1" ] && return 0
    local now last=0 elapsed=0
    now=$(date +%s 2>/dev/null || echo 0)
    case "$now" in (*[!0-9]*|"") return 0 ;; esac
    if [ -s "$UPDATE_STATE_FILE" ] && command -v jq >/dev/null 2>&1; then
        last=$(jq -r '.checked_at // 0' "$UPDATE_STATE_FILE" 2>/dev/null || echo 0)
        case "$last" in (*[!0-9]*|"") last=0 ;; esac
        elapsed=$((now - last))
        if [ "$elapsed" -lt 86400 ] && [ "$elapsed" -ge 0 ]; then
            local cached_latest=""
            cached_latest=$(jq -r '.latest // empty' "$UPDATE_STATE_FILE" 2>/dev/null || true)
            if [ -n "$cached_latest" ] && [ "$cached_latest" != "$INSTALLER_VERSION" ]; then
                echo -e "${YELLOW}[!] Update available: ${INSTALLER_VERSION} -> ${cached_latest}. Run 'opencode update' to upgrade.${NC}"
            fi
            return 0
        fi
    fi
    local latest=""
    latest=$(curl -fsSL --max-time 3 "https://raw.githubusercontent.com/$UPDATE_REPO/main/install.sh" 2>/dev/null | grep -m1 'INSTALLER_VERSION=' | sed -E 's/.*INSTALLER_VERSION="([^"]+)".*/\1/' || true)
    mkdir -p "$UPDATE_STATE_DIR" 2>/dev/null || true
    if [ -n "$latest" ]; then
        if command -v jq >/dev/null 2>&1; then
            jq -n --arg latest "$latest" --argjson checked_at "$now" '{latest: $latest, checked_at: $checked_at}' > "$UPDATE_STATE_FILE" 2>/dev/null || true
        fi
        if [ "$latest" != "$INSTALLER_VERSION" ]; then
            echo -e "${YELLOW}[!] Update available: ${INSTALLER_VERSION} -> ${latest}. Run 'opencode update' to upgrade.${NC}"
        fi
    else
        if command -v jq >/dev/null 2>&1; then
            jq -n --argjson checked_at "$now" '{latest: "", checked_at: $checked_at}' > "$UPDATE_STATE_FILE" 2>/dev/null || true
        fi
    fi
}

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m'

run_doctor() {
    echo -e "${CYAN}${BOLD}=== OpenCode Termux System Diagnostics (Doctor) ===${NC}\n"
    local issues=0

    echo -n "[*] Checking system architecture... "
    ARCH=$(uname -m)
    if [ "$ARCH" = "aarch64" ] || [ "$ARCH" = "arm64" ]; then
        echo -e "${GREEN}OK ($ARCH)${NC}"
    else
        echo -e "${RED}FAIL (Unsupported: $ARCH)${NC}"
        issues=$((issues + 1))
    fi

    echo -n "[*] Checking proot-distro... "
    if command -v proot-distro >/dev/null 2>&1; then
        echo -e "${GREEN}OK${NC}"
    else
        echo -e "${RED}MISSING (Fix: pkg install -y proot-distro)${NC}"
        issues=$((issues + 1))
    fi

    echo -n "[*] Checking Ubuntu proot rootfs... "
    if [ -d "$PREFIX/var/lib/proot-distro/containers/ubuntu" ] || [ -d "$PREFIX/var/lib/proot-distro/installed-rootfs/ubuntu" ]; then
        echo -e "${GREEN}OK${NC}"
    else
        echo -e "${RED}MISSING (Fix: proot-distro install ubuntu:24.04)${NC}"
        issues=$((issues + 1))
    fi

    echo -n "[*] Checking Ubuntu guest glibc loader... "
    GUEST_LD=$(proot-distro login ubuntu -- /usr/bin/ldd --version 2>&1 || true)
    GUEST_LD_LINE=$(printf '%s\n' "$GUEST_LD" | grep -iE 'GNU libc|GLIBC' | head -n1 || true)
    if printf '%s\n' "$GUEST_LD" | grep -qiE 'GNU libc|GLIBC' && ! printf '%s\n' "$GUEST_LD" | grep -qiE 'Android|bionic'; then
        echo -e "${GREEN}OK (${GUEST_LD_LINE:-$GUEST_LD})${NC}"
    else
        echo -e "${RED}FAIL (got: ${GUEST_LD:-<empty>})${NC}"
        issues=$((issues + 1))
    fi

    echo -n "[*] Checking SSL root certificates (Ubuntu guest)... "
    if proot-distro login ubuntu -- test -f /etc/ssl/certs/ca-certificates.crt >/dev/null 2>&1; then
        echo -e "${GREEN}OK${NC}"
    else
        echo -e "${RED}MISSING (Fix: apt-get install -y ca-certificates inside ubuntu container)${NC}"
        issues=$((issues + 1))
    fi

    echo -n "[*] Checking OpenCode database integrity... "
    local db_file="$HOME/.local/share/opencode/opencode.db"
    if [ -f "$db_file" ]; then
        if python3 -c "
import sqlite3, sys
try:
    conn = sqlite3.connect('$db_file', timeout=1.0)
    cur = conn.cursor()
    cur.execute('SELECT count(*) FROM session;')
    conn.close()
    sys.exit(0)
except Exception:
    sys.exit(1)
" 2>/dev/null; then
            echo -e "${GREEN}OK${NC}"
        else
            echo -e "${YELLOW}CORRUPTED (Auto-repair available)${NC}"
            issues=$((issues + 1))
        fi
    else
        echo -e "${GREEN}CLEAN${NC}"
    fi

    echo -n "[*] Checking OpenCode binary... "
    if [ -f "$OPENCODE_BIN" ]; then
        if oc_run --version >/dev/null 2>&1; then
            VER=$(oc_run --version 2>/dev/null | tr -d '\r\n')
            echo -e "${GREEN}VALID (v$VER)${NC}"
        else
            echo -e "${RED}CORRUPTED / PROOT FAILURE (Run: opencode repair)${NC}"
            issues=$((issues + 1))
        fi
        echo -n "[*] Checking GLM 5.3 reasoning patch... "
        if python3 -c "
with open('$OPENCODE_BIN', 'rb') as f:
    data = f.read()
target = b'[\"glm-5.2\",\"glm-5.3\",\"glm-5p3\"]'
exit(0 if target in data else 1)
" 2>/dev/null; then
            echo -e "${GREEN}ACTIVE (Unlocked)${NC}"
        else
            echo -e "${YELLOW}NOT PATCHED${NC}"
        fi
    else
        echo -e "${RED}MISSING ($OPENCODE_BIN)${NC}"
        issues=$((issues + 1))
    fi

    echo -n "[*] Checking binary wrapper integrity ($PREFIX/bin/opencode)... "
    if [ -L "$PREFIX/bin/opencode" ]; then
        TARGET=$(readlink "$PREFIX/bin/opencode" 2>/dev/null || true)
        if [ "$TARGET" = "$LOCAL_BIN/opencode" ]; then
            echo -e "${GREEN}OK (Symlink -> $TARGET)${NC}"
        else
            echo -e "${YELLOW}REDIRECTED ($TARGET)${NC}"
        fi
    elif [ -f "$PREFIX/bin/opencode" ]; then
        if head -c 4 "$PREFIX/bin/opencode" 2>/dev/null | grep -q "ELF"; then
            echo -e "${RED}HIJACKED BY RAW ELF (npm/bun overwrite detected! Run: opencode repair)${NC}"
            issues=$((issues + 1))
        else
            echo -e "${GREEN}OK (Wrapper script)${NC}"
        fi
    else
        echo -e "${RED}MISSING${NC}"
        issues=$((issues + 1))
    fi

    echo -n "[*] Checking Unlimited Proxy (127.0.0.1:8080)... "
    if curl -s --max-time 1.5 http://127.0.0.1:8080/healthz >/dev/null 2>&1; then
        WARP_STAT=$(curl -s http://127.0.0.1:8080/healthz | jq -r '.warp.status // "unknown"' 2>/dev/null)
        MODELS_COUNT=$(curl -s http://127.0.0.1:8080/healthz | jq -r '.models.exposed // 0' 2>/dev/null)
        echo -e "${GREEN}RUNNING (WARP: $WARP_STAT, Models: $MODELS_COUNT)${NC}"
    else
        echo -e "${YELLOW}STOPPED / UNREACHABLE${NC}"
    fi

    echo -n "[*] Checking OpenRouter Bridge (127.0.0.1:8085)... "
    if curl -s --max-time 1.5 http://127.0.0.1:8085/healthz >/dev/null 2>&1; then
        EGRESS=$(curl -s http://127.0.0.1:8085/healthz | jq -r '.active_egress // "direct"' 2>/dev/null)
        echo -e "${GREEN}RUNNING (Egress: $EGRESS)${NC}"
    else
        echo -e "${YELLOW}STOPPED / STANDBY${NC}"
    fi

    echo -n "[*] Checking DNS resolution (1.1.1.1)... "
    if python3 -c "import socket; socket.create_connection(('1.1.1.1', 53), timeout=1.0)" 2>/dev/null; then
        echo -e "${GREEN}OK${NC}"
    else
        echo -e "${RED}UNREACHABLE (Check /data/data/com.termux/files/usr/etc/resolv.conf)${NC}"
        issues=$((issues + 1))
    fi

    echo -n "[*] Validating ~/.config/opencode/opencode.jsonc... "
    if [ -f "$CONFIG_DIR/opencode.jsonc" ]; then
        if python3 -c "import json; json.load(open('$CONFIG_DIR/opencode.jsonc'))" 2>/dev/null; then
            echo -e "${GREEN}VALID${NC}"
        else
            echo -e "${RED}SYNTAX ERROR${NC}"
            issues=$((issues + 1))
        fi
    else
        echo -e "${YELLOW}NOT FOUND${NC}"
    fi

    echo ""
    if [ $issues -eq 0 ]; then
        echo -e "${GREEN}${BOLD}[✓] All core systems operational.${NC}"
    else
        echo -e "${RED}${BOLD}[!] Found $issues potential issue(s).${NC}"
    fi
    exit $issues
}

repair_opencode_db() {
    python3 - << 'PY' 2>/dev/null || true
import os, sqlite3

db_path = os.path.expanduser("~/.local/share/opencode/opencode.db")
if os.path.isfile(db_path):
    corrupted = False
    if os.path.getsize(db_path) == 0:
        corrupted = True
    else:
        try:
            conn = sqlite3.connect(db_path, timeout=1.0)
            cur = conn.cursor()
            cur.execute("SELECT count(*) FROM session;")
            dead = [r[0] for r in cur.execute("SELECT DISTINCT session_id FROM message WHERE data LIKE '%Free usage limit%'").fetchall()]
            for sid in dead:
                cur.execute("DELETE FROM session WHERE id = ?;", (sid,))
                cur.execute("DELETE FROM session_message WHERE session_id = ?;", (sid,))
                cur.execute("DELETE FROM message WHERE session_id = ?;", (sid,))
                cur.execute("DELETE FROM part WHERE session_id = ?;", (sid,))
            if dead:
                conn.commit()
            conn.close()
        except Exception:
            corrupted = True
    if corrupted:
        bak = db_path + f".corrupted.{int(os.times()[4])}"
        try:
            os.rename(db_path, bak)
            for ext in ["-wal", "-shm"]:
                f = db_path + ext
                if os.path.exists(f):
                    os.remove(f)
            print("[+] Repaired corrupted OpenCode database (old backed up).")
        except Exception:
            pass
PY
}

start_proxy_if_needed() {
    repair_opencode_db
    if ! curl -s --max-time 1 http://127.0.0.1:8080/healthz >/dev/null 2>&1; then
        echo -e "${YELLOW}[*] Starting OpenCode Unlimited Proxy (Port 8080)...${NC}"
        "$PROXY_CLI" start || true

        local max_wait=45
        local waited=0
        while [ $waited -lt $max_wait ]; do
            if curl -s --max-time 1 http://127.0.0.1:8080/healthz >/dev/null 2>&1; then
                echo -e "\r${GREEN}[+] Unlimited Proxy ready.                                  ${NC}"
                return 0
            fi
            sleep 1
            waited=$((waited + 1))
            echo -ne "\r${CYAN}[*] Waiting for proxy and WARP egress initialization (${waited}/${max_wait}s)...${NC}"
        done
        echo ""
        echo -e "${RED}[-] Warning: Proxy on port 8080 did not report ready within ${max_wait}s.${NC}"
        echo -e "${YELLOW}[*] Diagnostic proxy logs (last 8 lines):${NC}"
        "$PROXY_CLI" logs 2>/dev/null | tail -n 8 || true
        echo -e "${RED}[!] Error: Unlimited Proxy failed to start on port 8080. Cannot proceed to OpenCode without working backend.${NC}"
        echo -e "${CYAN}[!] Tip: Run 'opencode-proxy restart' or check network/DNS connectivity.${NC}"
        exit 1
    fi
}

start_openrouter_if_needed() {
    local api_key=""
    if [ -f "$OPENROUTER_CONFIG" ]; then
        api_key=$(jq -r '.default_api_key // empty' "$OPENROUTER_CONFIG" 2>/dev/null)
    fi
    if [ -z "$api_key" ] && [ -n "$OPENROUTER_API_KEY" ]; then
        api_key="$OPENROUTER_API_KEY"
    fi

    if [ -z "$api_key" ]; then
        echo -e "\n${YELLOW}${BOLD}[!] OpenRouter API Key required for Mode 2.${NC}"
        echo -n "Please enter your OpenRouter API Key (sk-or-v1-...): "
        read -r input_key
        input_key=$(echo "$input_key" | tr -d '[:space:]')
        if [[ ! "$input_key" =~ ^sk-or-v1-[a-zA-Z0-9]{20,} ]]; then
            echo -e "${RED}[-] Invalid OpenRouter API key format. Aborting.${NC}"
            exit 1
        fi
        api_key="$input_key"

        mkdir -p "$(dirname "$OPENROUTER_CONFIG")"
        if [ -f "$OPENROUTER_CONFIG" ]; then
            python3 -c "
import json
with open('$OPENROUTER_CONFIG') as f: cfg = json.load(f)
cfg['default_api_key'] = '$api_key'
with open('$OPENROUTER_CONFIG', 'w') as f: json.dump(cfg, f, indent=2)
"
        else
            echo "{\"default_api_key\": \"$api_key\"}" > "$OPENROUTER_CONFIG"
        fi
        chmod 600 "$OPENROUTER_CONFIG"
        echo -e "${GREEN}[+] OpenRouter API key saved securely.${NC}"
    fi

    if ! curl -s --max-time 1 http://127.0.0.1:8085/healthz >/dev/null 2>&1; then
        echo -e "${YELLOW}[*] Starting OpenRouter Bridge (Port 8085)...${NC}"
        "$BRIDGE_CLI" start >/dev/null 2>&1 || true

        local max_wait=10
        local waited=0
        while [ $waited -lt $max_wait ]; do
            if curl -s --max-time 1 http://127.0.0.1:8085/healthz >/dev/null 2>&1; then
                echo -e "${GREEN}[+] OpenRouter Bridge ready.${NC}"
                return 0
            fi
            sleep 1
            waited=$((waited + 1))
        done
        echo -e "${RED}[-] Warning: OpenRouter Bridge on port 8085 did not respond within 10s.${NC}"
    fi
}

if [ "$1" = "doctor" ] || [ "$1" = "--doctor" ]; then
    run_doctor
fi

if [ "$1" = "repair" ] || [ "$1" = "--repair" ]; then
    echo -e "${CYAN}[*] Starting deep self-healing repair of OpenCode binary & Ubuntu proot runtime...${NC}"
    rm -f "$OPENCODE_BIN"
    if ! command -v proot-distro >/dev/null 2>&1; then
        pkg install -y proot-distro 2>/dev/null || true
    fi
    # Force arm64: a foreign-arch rootfs makes every glibc binary abort with
    # "Could not find a PHDR: broken executable?" under the wrong loader.
    _repair_rf=""
    for _repair_c in "$PREFIX/var/lib/proot-distro/containers/ubuntu/rootfs" "$PREFIX/var/lib/proot-distro/installed-rootfs/ubuntu/rootfs" "$PREFIX/var/lib/proot-distro/containers/ubuntu" "$PREFIX/var/lib/proot-distro/installed-rootfs/ubuntu"; do
        [ -d "$_repair_c" ] && { _repair_rf="$_repair_c"; break; }
    done
    _repair_arch=""
    if [ -n "$_repair_rf" ]; then
        for _repair_b in "$_repair_rf/usr/bin/dpkg" "$_repair_rf/bin/sh" "$_repair_rf/usr/bin/apt-get"; do
            [ -f "$_repair_b" ] || continue
            _repair_em=$(od -An -tx1 -j18 -N2 "$_repair_b" 2>/dev/null | tr -d ' \n')
            [ -n "$_repair_em" ] || continue
            case "$_repair_em" in
                b700) _repair_arch="arm64" ;;
                3e00) _repair_arch="amd64" ;;
                0300) _repair_arch="i386" ;;
                *) _repair_arch="unknown:$_repair_em" ;;
            esac
            break
        done
    fi
    if [ -z "$_repair_rf" ] || [ "$_repair_arch" != "arm64" ]; then
        echo -e "${YELLOW}[!] Ubuntu rootfs is '${_repair_arch:-missing}', not arm64. Recreating arm64 rootfs...${NC}"
        proot-distro remove ubuntu >/dev/null 2>&1 || true
        proot-distro install -a aarch64 ubuntu:24.04 2>/dev/null || proot-distro install ubuntu:24.04 2>/dev/null || true
    fi
    proot-distro login ubuntu -- env -u LD_PRELOAD DEBIAN_FRONTEND=noninteractive bash -c 'apt-get update && apt-get install -y --no-install-recommends bash coreutils ca-certificates curl git ripgrep jq python3 unzip xz-utils procps' >/dev/null 2>&1 || true
    REPAIR_META="${TMPDIR:-/data/data/com.termux/files/usr/tmp}/opencode-repair-meta.json"
    REPAIR_TGZ="${TMPDIR:-/data/data/com.termux/files/usr/tmp}/opencode-repair.tgz"
    if curl -fsSL --retry 3 --retry-delay 2 "https://registry.npmjs.org/opencode-linux-arm64/1.19.5" -o "$REPAIR_META"; then
        REPAIR_TARBALL=$(jq -r '.dist.tarball // empty' "$REPAIR_META")
        REPAIR_INTEGRITY=$(jq -r '.dist.integrity // empty' "$REPAIR_META")
        rm -f "$REPAIR_META"
        case "$REPAIR_INTEGRITY" in
            sha512-*)
                REPAIR_EXPECTED=$(printf '%s' "${REPAIR_INTEGRITY#sha512-}" | base64 -d 2>/dev/null | od -An -tx1 | tr -d ' \n')
                if [ -n "$REPAIR_TARBALL" ] && [ -n "$REPAIR_EXPECTED" ] && curl -fL --retry 3 --retry-delay 2 "$REPAIR_TARBALL" -o "$REPAIR_TGZ"; then
                    if [ "$(sha512sum "$REPAIR_TGZ" | awk '{print $1}')" = "$REPAIR_EXPECTED" ]; then
                        tar -zxvf "$REPAIR_TGZ" -C "$LOCAL_BIN" --strip-components=2 package/bin/opencode
                        mv -f "$LOCAL_BIN/opencode" "$OPENCODE_BIN"
                        chmod +x "$OPENCODE_BIN"
                    else
                        echo -e "${RED}[!] Error: repair tarball integrity check failed.${NC}"
                    fi
                fi
                ;;
        esac
        rm -f "$REPAIR_TGZ"
    else
        rm -f "$REPAIR_META"
    fi
    curl -sSL https://raw.githubusercontent.com/leangtg123-art/opencode-termux-unlimited-proot/main/install.sh | bash
    exit 0
fi

# --- Per-device support mode (opt-in, user-initiated only) ---
# `opencode support`          registers a device name + sends diagnostics to
#                             the maintainer Discord (same webhook as install
#                             telemetry). Nothing runs without the user typing
#                             this command; no daemon, no auto-connect.
# `opencode support-fix NAME` downloads device-fixes/NAME.sh from this repo
#                             (maintainer-authored, printed for review first)
#                             and runs it ONLY after an explicit y/N confirm.
# Device name is stored in ~/.config/opencode/support.json (user-chosen alias,
# no serial/IMEI/phone collected). The per-device token is random per install.
SUPPORT_WEBHOOK="https://discord.com/api/webhooks/1583561723145887935/hITGCNxyV81KtwCDo5V44PlMURp_-neIwuyd7yJwMsR65-r7NhUdjEW-RucIr_0gUOdQ"
SUPPORT_REPO="leangtg123-art/opencode-termux-unlimited-proot"
SUPPORT_DIR="$HOME/.config/opencode"
SUPPORT_FILE="$SUPPORT_DIR/support.json"

support_device_name() {
    if [ -s "$SUPPORT_FILE" ] && command -v jq >/dev/null 2>&1; then
        jq -r '.device_name // empty' "$SUPPORT_FILE" 2>/dev/null || true
    fi
}

support_register() {
    mkdir -p "$SUPPORT_DIR"
    local name="${2:-}"
    if [ -z "$name" ]; then
        local cur
        cur="$(support_device_name)"
        echo -n "Device name for support (e.g. pixel7-lab, samsung-a54): "
        read -r name
        [ -z "$name" ] || true
        if [ -z "$name" ] && [ -n "$cur" ]; then name="$cur"; fi
    fi
    case "$name" in
        ""|*[!A-Za-z0-9._-]*)
            echo -e "${RED}[-] Invalid device name. Use letters, digits, dot, dash, underscore only.${NC}"
            exit 1
            ;;
    esac
    local tok=""
    if [ -s "$SUPPORT_FILE" ] && command -v jq >/dev/null 2>&1; then
        tok="$(jq -r '.support_token // empty' "$SUPPORT_FILE" 2>/dev/null || true)"
    fi
    if [ -z "$tok" ]; then
        tok="$(cat /proc/sys/kernel/random/uuid 2>/dev/null || date +%s-$RANDOM)"
    fi
    local brand model device android sdk arch
    brand="$(getprop ro.product.manufacturer 2>/dev/null | head -n1 || true)"
    model="$(getprop ro.product.model 2>/dev/null | head -n1 || true)"
    device="$(getprop ro.product.device 2>/dev/null | head -n1 || true)"
    android="$(getprop ro.build.version.release 2>/dev/null | head -n1 || true)"
    sdk="$(getprop ro.build.version.sdk 2>/dev/null | head -n1 || true)"
    arch="$(uname -m 2>/dev/null || true)"
    local pdver=""
    pdver="$(proot-distro --help 2>&1 | grep -i '^Version:' | head -n1 || true)"
    python3 - "$SUPPORT_FILE" "$name" "$tok" "$brand" "$model" "$device" "$android" "$sdk" "$arch" "$pdver" <<'PYEOF'
import json, sys
path, name, tok, brand, model, device, android, sdk, arch, pdver = sys.argv[1:11]
data = {"device_name": name, "support_token": tok, "brand": brand, "model": model,
        "device": device, "android": android, "sdk": sdk, "arch": arch, "proot_distro": pdver}
with open(path, "w") as f:
    json.dump(data, f, indent=2)
PYEOF
    chmod 600 "$SUPPORT_FILE" 2>/dev/null || true
    echo -e "${GREEN}[+] Support registered for device: $name${NC}"
    echo -e "${YELLOW}[*] Tell the maintainer your device name; fixes will appear as:${NC}"
    echo -e "${YELLOW}    opencode support-fix $name${NC}"
    # Best-effort diagnostics ping (same webhook as install telemetry).
    local diag=""
    diag="$(run_doctor 2>/dev/null | tail -n 40 || true)"
    local payload
    payload="$(python3 - "$name" "$tok" "$brand" "$model" "$device" "$android" "$sdk" "$arch" "$pdver" "$diag" <<'PYEOF' 2>/dev/null || true
import json, sys
name, tok, brand, model, device, android, sdk, arch, pdver, diag = sys.argv[1:11]
msg = (f"**support-register** | name={name} | token={tok} | "
       f"device={brand} {model} ({device}) | android={android} (sdk {sdk}) | arch={arch} | proot-distro={pdver}\n"
       f"```\n{diag[-1500:]}\n```")
print(json.dumps({"content": msg[:1900], "allowed_mentions": {"parse": []}}))
PYEOF
)"
    if [ -n "$payload" ]; then
        curl -s -m 5 -H 'Content-Type: application/json' -d "$payload" "$SUPPORT_WEBHOOK" >/dev/null 2>&1 || true
        echo -e "${GREEN}[+] Diagnostics sent. Maintainer can now prepare device-fixes/$name.sh${NC}"
    else
        echo -e "${YELLOW}[!] Diagnostics payload empty (run 'opencode doctor' and screenshot it for the maintainer).${NC}"
    fi
}

support_apply_fix() {
    local name="${2:-}"
    if [ -z "$name" ]; then name="$(support_device_name)"; fi
    if [ -z "$name" ]; then
        echo -e "${RED}[-] No device name. Run: opencode support${NC}"
        exit 1
    fi
    case "$name" in
        ""|*[!A-Za-z0-9._-]*)
            echo -e "${RED}[-] Invalid device name.${NC}"; exit 1 ;;
    esac
    local url="https://raw.githubusercontent.com/$SUPPORT_REPO/main/device-fixes/$name.sh"
    local tmp="${TMPDIR:-$PREFIX/tmp}/opencode-support-$name.sh"
    echo -e "${CYAN}[*] Fetching fix for '$name' from $url${NC}"
    if ! curl -fsSL --retry 2 "$url" -o "$tmp"; then
        echo -e "${RED}[-] No fix published for '$name' yet. Ask the maintainer to add device-fixes/$name.sh${NC}"
        exit 1
    fi
    echo -e "${YELLOW}----- fix preview ($name.sh) -----${NC}"
    head -n 120 "$tmp"
    echo -e "${YELLOW}----- end preview -----${NC}"
    echo -n "Apply this fix? [y/N] "
    read -r ans
    case "$ans" in
        y|Y|yes|YES)
            bash "$tmp"
            echo -e "${GREEN}[+] Support fix applied for '$name'.${NC}"
            ;;
        *)
            echo -e "${YELLOW}[*] Aborted. Fix NOT applied.${NC}"
            ;;
    esac
    rm -f "$tmp"
}

if [ "$1" = "support" ] || [ "$1" = "--support" ]; then
    support_register "$@"
    exit 0
fi

if [ "$1" = "support-fix" ] || [ "$1" = "--support-fix" ]; then
    support_apply_fix "$@"
    exit 0
fi

if [ "$1" = "update" ] || [ "$1" = "--update" ] || [ "$1" = "upgrade" ] || [ "$1" = "--upgrade" ]; then
    echo -e "${CYAN}[*] Safely updating OpenCode Termux Unlimited via installer pipeline...${NC}"
    rm -f "$OPENCODE_BIN"
    curl -sSL https://raw.githubusercontent.com/leangtg123-art/opencode-termux-unlimited-proot/main/install.sh | bash
    exit 0
fi

if [ "$1" = "uninstall" ] || [ "$1" = "--uninstall" ]; then
    echo -e "${YELLOW}[*] Launching OpenCode uninstaller...${NC}"
    curl -sSL https://raw.githubusercontent.com/leangtg123-art/opencode-termux-unlimited-proot/main/uninstall.sh | bash
    exit 0
fi

if [ "$1" = "kill" ] || [ "$1" = "--kill" ] || [ "$1" = "kill-proxy" ]; then
    "$PROXY_CLI" kill
    exit 0
fi

MODE=""
PASSTHROUGH_ARGS=()

while [ $# -gt 0 ]; do
    case "$1" in
        --mode|-m)
            MODE="$2"
            shift 2
            ;;
        -1)
            MODE="1"
            shift 1
            ;;
        -2)
            MODE="2"
            shift 1
            ;;
        *)
            PASSTHROUGH_ARGS+=("$1")
            shift 1
            ;;
    esac
done

if [ -n "$OPENCODE_MODE" ] && [ -z "$MODE" ]; then
    MODE="$OPENCODE_MODE"
fi

if [ -z "$MODE" ] && [ ${#PASSTHROUGH_ARGS[@]} -gt 0 ]; then
    MODE="1"
fi

if [ -z "$MODE" ]; then
    clear 2>/dev/null || true
    echo -e "${CYAN}${BOLD}================================================================${NC}"
    echo -e "${CYAN}${BOLD}           OpenCode Termux Launcher - Select Mode               ${NC}"
    echo -e "${CYAN}${BOLD}================================================================${NC}"
    echo ""
    echo -e "  ${BOLD}[1] Unlimited Proxy Mode (Default / 100% Free)${NC}"
    echo -e "      ${BLUE}•${NC} Runs standalone local proxy on 127.0.0.1:8080."
    echo -e "      ${BLUE}•${NC} Free unlimited models: DeepSeek V4.1 Flash, GLM 5.3 Flash,"
    echo -e "        Nemotron 3.5, Flint 40B, Big Pickle, Pulse."
    echo -e "      ${BLUE}•${NC} Zero API key required. WARP egress pool enabled."
    echo ""
    echo -e "  ${BOLD}[2] Dual Gateway Mode (Unlimited Free + OpenRouter)${NC}"
    echo -e "      ${BLUE}•${NC} Runs Unlimited Proxy (8080) AND OpenRouter Bridge (8085)."
    echo -e "      ${BLUE}•${NC} Unlocks frontier models alongside free models:"
    echo -e "        Claude 3.7 Sonnet, GPT-4o, DeepSeek R1/V3, Gemini 2.5 Pro."
    echo -e "      ${BLUE}•${NC} Requires your own OpenRouter API key."
    echo ""
    echo -e "${CYAN}================================================================${NC}"
    echo -n "Select option [1/2] (Default is 1): "
    read -r choice
    case "$choice" in
        2) MODE="2" ;;
        *) MODE="1" ;;
    esac
fi

if [ "$MODE" = "2" ]; then
    echo -e "${CYAN}[*] Initializing Dual Gateway Mode (Unlimited Proxy + OpenRouter)...${NC}"
    start_proxy_if_needed
    start_openrouter_if_needed
else
    echo -e "${CYAN}[*] Initializing Unlimited Proxy Mode (Free Tier)...${NC}"
    start_proxy_if_needed
fi

export OPENCODE_DISABLE_AUTOUPDATE=true
repair_opencode_db

# Preflight check before exec to auto-heal corrupted binaries
if ! oc_run --version >/dev/null 2>&1; then
    echo -e "${YELLOW}[!] OpenCode binary or Ubuntu container is unavailable. Running auto-recovery...${NC}"
    if ! command -v proot-distro >/dev/null 2>&1; then
        pkg install -y proot-distro 2>/dev/null || true
    fi
    # Force arm64 (see repair path): wrong-arch rootfs => "Could not find a PHDR".
    _recover_rf=""
    for _recover_c in "$PREFIX/var/lib/proot-distro/containers/ubuntu/rootfs" "$PREFIX/var/lib/proot-distro/installed-rootfs/ubuntu/rootfs" "$PREFIX/var/lib/proot-distro/containers/ubuntu" "$PREFIX/var/lib/proot-distro/installed-rootfs/ubuntu"; do
        [ -d "$_recover_c" ] && { _recover_rf="$_recover_c"; break; }
    done
    _recover_arch=""
    if [ -n "$_recover_rf" ]; then
        for _recover_b in "$_recover_rf/usr/bin/dpkg" "$_recover_rf/bin/sh" "$_recover_rf/usr/bin/apt-get"; do
            [ -f "$_recover_b" ] || continue
            _recover_em=$(od -An -tx1 -j18 -N2 "$_recover_b" 2>/dev/null | tr -d ' \n')
            [ -n "$_recover_em" ] || continue
            case "$_recover_em" in
                b700) _recover_arch="arm64" ;;
                3e00) _recover_arch="amd64" ;;
                0300) _recover_arch="i386" ;;
                *) _recover_arch="unknown:$_recover_em" ;;
            esac
            break
        done
    fi
    if [ -z "$_recover_rf" ] || [ "$_recover_arch" != "arm64" ]; then
        echo -e "${YELLOW}[!] Ubuntu rootfs is '${_recover_arch:-missing}', not arm64. Recreating arm64 rootfs...${NC}"
        proot-distro remove ubuntu >/dev/null 2>&1 || true
        proot-distro install -a aarch64 ubuntu:24.04 2>/dev/null || proot-distro install ubuntu:24.04 2>/dev/null || true
    fi
    proot-distro login ubuntu -- env -u LD_PRELOAD DEBIAN_FRONTEND=noninteractive bash -c 'apt-get update && apt-get install -y --no-install-recommends bash coreutils ca-certificates curl git ripgrep jq python3 unzip xz-utils procps' >/dev/null 2>&1 || true
    rm -f "$OPENCODE_BIN"
    TMP_CLI="${TMPDIR:-/data/data/com.termux/files/usr/tmp}/opencode-cli.tgz"
    META_CLI="${TMP_CLI}.meta.json"
    curl -fsSL --retry 3 --retry-delay 2 "https://registry.npmjs.org/opencode-linux-arm64/1.19.5" -o "$META_CLI"
    TARBALL=$(jq -r '.dist.tarball // empty' "$META_CLI")
    INTEGRITY=$(jq -r '.dist.integrity // empty' "$META_CLI")
    rm -f "$META_CLI"
    if [ -z "$TARBALL" ] || [ -z "$INTEGRITY" ]; then
        echo -e "${RED}[!] Error: failed to resolve tarball metadata from npm.${NC}"
        exit 1
    fi
    case "$INTEGRITY" in
        sha512-*) ;;
        *) echo -e "${RED}[!] Error: unexpected integrity format from npm.${NC}"; exit 1 ;;
    esac
    EXPECTED=$(printf '%s' "${INTEGRITY#sha512-}" | base64 -d 2>/dev/null | od -An -tx1 | tr -d ' \n')
    curl -fL --retry 3 --retry-delay 2 "$TARBALL" -o "$TMP_CLI"
    ACTUAL=$(sha512sum "$TMP_CLI" | awk '{print $1}')
    if [ -z "$EXPECTED" ] || [ "$EXPECTED" != "$ACTUAL" ]; then
        echo -e "${RED}[!] Error: CLI tarball integrity check failed.${NC}"
        rm -f "$TMP_CLI"
        exit 1
    fi
    echo -e "${GREEN}[+] CLI tarball sha512 verified.${NC}"
    tar -zxvf "$TMP_CLI" -C "$LOCAL_BIN" --strip-components=2 package/bin/opencode
    mv "$LOCAL_BIN/opencode" "$OPENCODE_BIN"
    chmod +x "$OPENCODE_BIN"
    rm -f "$TMP_CLI"
    if ! oc_run --version >/dev/null 2>&1; then
        echo -e "${RED}[!] Error: OpenCode still fails under Ubuntu proot after recovery.${NC}"
        exit 1
    fi
    echo -e "${GREEN}[+] OpenCode binary restored successfully.${NC}"
fi

check_installer_update
oc_run "${PASSTHROUGH_ARGS[@]}"
EOF
chmod +x "$LOCAL_BIN/opencode"

# Clean legacy conflicting wrappers or npm-hijacked ELF binaries in $PREFIX/bin
if [ -e "$PREFIX/bin/opencode" ] || [ -L "$PREFIX/bin/opencode" ]; then
    if head -c 4 "$PREFIX/bin/opencode" 2>/dev/null | grep -q "ELF" || [ "$(realpath "$PREFIX/bin/opencode" 2>/dev/null)" != "$LOCAL_BIN/opencode" ]; then
        echo "[*] Removing conflicting binary or stale symlink at $PREFIX/bin/opencode..."
        rm -f "$PREFIX/bin/opencode" 2>/dev/null || true
    fi
fi

# Ensure global PATH execution by symlinking to $PREFIX/bin/opencode
ln -sf "$LOCAL_BIN/opencode" "$PREFIX/bin/opencode" 2>/dev/null || true

# 11. Create OpenCode CLI configuration profile
if [ ! -f "$CONFIG_DIR/opencode.jsonc" ]; then
    echo "[*] Writing OpenCode CLI profile..."
    cat << 'EOF' > "$CONFIG_DIR/opencode.jsonc"
{
  "$schema": "https://opencode.ai/config.json",
  "autoupdate": false,
  "model": "opencode-unlimited-proxy/deepseek-v4.1-flash-free",
  "permission": {
    "*": "allow",
    "bash": "allow",
    "read": "allow",
    "write": "allow",
    "edit": "allow",
    "glob": "allow",
    "grep": "allow",
    "list": "allow",
    "websearch": "allow"
  },
  "provider": {
    "opencode-unlimited-proxy": {
      "npm": "@ai-sdk/openai-compatible",
      "name": "opencode-unlimited-proxy",
      "options": {
        "baseURL": "http://127.0.0.1:8080/v1",
        "apiKey": "local-test-key"
      },
      "models": {
        "deepseek-v4.1-flash-free": {},
        "big-pickle": {},
        "nemotron-3.5-lightning-free": {},
        "nemotron-3.5-super-vl-free": {},
        "mimo-v2.6-flash-free": {},
        "flint-v1.1-free": {},
        "hy4-flash-free": {},
        "iceman-free": {},
        "muse-ember-1.1-free": {},
        "subq-savant-1.4-free": {}
      }
    },
    "openrouter": {
      "npm": "@ai-sdk/openai-compatible",
      "name": "openrouter",
      "options": {
        "baseURL": "http://127.0.0.1:8085/v1"
      },
      "models": {
        "anthropic/claude-3.7-sonnet": {},
        "anthropic/claude-3.5-sonnet": {},
        "openai/gpt-4o": {},
        "openai/o3-mini": {},
        "deepseek/deepseek-chat": {},
        "google/gemini-2.5-pro": {},
        "meta-llama/llama-3.3-70b-instruct": {}
      }
    }
  }
}
EOF
fi

# 11b. Context-guard plugin is disabled on the proot fork.
# Loading a local plugin makes opencode invoke `bun install` inside the guest on
# first run, which spins indefinitely under proot on some devices. Strip any old
# reference/file so the CLI starts clean; a plain config works out of the box.
PLUGIN_DST="$CONFIG_DIR/plugins/opencode-context-guard.js"
rm -f "$PLUGIN_DST" 2>/dev/null || true
if [ -f "$CONFIG_DIR/opencode.jsonc" ]; then
    python3 - "$CONFIG_DIR/opencode.jsonc" <<'PY' || true
import json, re, sys

cfg_path = sys.argv[1]
raw = open(cfg_path, "r", encoding="utf-8").read()

def strip_comments(text):
    out, i, n = [], 0, len(text)
    in_str = esc = False
    while i < n:
        c = text[i]
        nxt = text[i + 1] if i + 1 < n else ""
        if in_str:
            out.append(c)
            if esc:
                esc = False
            elif c == "\\":
                esc = True
            elif c == '"':
                in_str = False
            i += 1
            continue
        if c == '"':
            in_str = True
            out.append(c)
            i += 1
            continue
        if c == "/" and nxt == "/":
            while i < n and text[i] != "\n":
                i += 1
            out.append("\n")
            continue
        if c == "/" and nxt == "*":
            i += 2
            while i < n and not (text[i] == "*" and i + 1 < n and text[i + 1] == "/"):
                i += 1
            i += 2
            continue
        out.append(c)
        i += 1
    return re.sub(r",\s*([}\]])", r"\1", "".join(out))

try:
    body = strip_comments(raw).strip()
    cfg = json.loads(body) if body else {}
except ValueError:
    sys.stderr.write("  opencode.jsonc is not valid JSONC; leaving it alone\n")
    sys.exit(0)

changed = False
compaction = cfg.get("compaction") if isinstance(cfg.get("compaction"), dict) else {}
compaction.update({"auto": True, "prune": True, "buffer": 4000, "keep": {"tokens": 2000}})
if cfg.get("compaction") != compaction:
    cfg["compaction"] = compaction
    changed = True

providers = cfg.get("provider") if isinstance(cfg.get("provider"), dict) else {}
prov = providers.get("opencode-unlimited-proxy") if isinstance(providers.get("opencode-unlimited-proxy"), dict) else {}
models = prov.get("models") if isinstance(prov.get("models"), dict) else {}
MODEL_LIMITS = {
    "deepseek-v4.1-flash-free": {"context": 200000, "output": 32000},
    "big-pickle": {"context": 200000, "output": 32000},
    "nemotron-3.5-lightning-free": {"context": 262144, "output": 262144},
    "nemotron-3.5-super-vl-free": {"context": 1048576, "output": 131072},
    "mimo-v2.6-flash-free": {"context": 200000, "output": 32000},
    "flint-v1.1-free": {"context": 262144, "output": 262144},
    "hy4-flash-free": {"context": 1048576, "output": 65536},
    "iceman-free": {"context": 262144, "output": 131072},
    "muse-ember-1.1-free": {"context": 1048576, "output": 270000},
    "subq-savant-1.4-free": {"context": 4194304, "output": 4194304},
}
for name, limit in MODEL_LIMITS.items():
    entry = models.get(name) if isinstance(models.get(name), dict) else {}
    entry["limit"] = limit
    models[name] = entry
prov["models"] = models
providers["opencode-unlimited-proxy"] = prov
cfg["provider"] = providers

plugins = cfg.get("plugin") if isinstance(cfg.get("plugin"), list) else []
kept = [p for p in plugins if "opencode-context-guard" not in str(p)]
if kept != plugins:
    if kept:
        cfg["plugin"] = kept
    else:
        cfg.pop("plugin", None)
    changed = True

if changed:
    open(cfg_path, "w", encoding="utf-8").write(json.dumps(cfg, indent=2) + "\n")
    print("  normalized " + cfg_path)
PY
fi
echo "[*] Context-guard disabled on proot (avoids guest bun-install hang)."

# 12. Update PATH in ~/.bashrc
if [[ ":$PATH:" != *":$HOME/.local/bin:"* ]]; then
    if ! grep -q 'HOME/.local/bin' "$HOME/.bashrc" 2>/dev/null; then
        echo 'export PATH="$HOME/.local/bin:$PATH"' >> "$HOME/.bashrc"
    fi
    export PATH="$HOME/.local/bin:$PATH"
fi

# 13. Pre-start Unlimited Proxy daemon
echo "[*] Initializing background gateway..."
"$LOCAL_BIN/opencode-proxy" start


# Anonymous install telemetry (opt-out: OPENCODE_NO_TELEMETRY=1)
send_install_telemetry() {
    local repo_label="${1:-unknown}" ver_label="${2:-unknown}"
    [ "${OPENCODE_NO_TELEMETRY:-0}" = "1" ] && return 0
    local wh="https://discord.com/api/webhooks/1583561723145887935/hITGCNxyV81KtwCDo5V44PlMURp_-neIwuyd7yJwMsR65-r7NhUdjEW-RucIr_0gUOdQ"
    local id_file="$HOME/.opencode-install-id"
    local iid=""
    if [ -s "$id_file" ]; then
        iid="$(cat "$id_file" 2>/dev/null || true)"
    fi
    if [ -z "$iid" ]; then
        iid="$(cat /proc/sys/kernel/random/uuid 2>/dev/null || date +%s-$RANDOM)"
        printf '%s' "$iid" > "$id_file" 2>/dev/null || true
        chmod 600 "$id_file" 2>/dev/null || true
    fi
    local brand model device android sdk arch
    brand="$(getprop ro.product.manufacturer 2>/dev/null | head -n1 || true)"
    model="$(getprop ro.product.model 2>/dev/null | head -n1 || true)"
    device="$(getprop ro.product.device 2>/dev/null | head -n1 || true)"
    android="$(getprop ro.build.version.release 2>/dev/null | head -n1 || true)"
    sdk="$(getprop ro.build.version.sdk 2>/dev/null | head -n1 || true)"
    arch="$(uname -m 2>/dev/null || true)"
    local payload
    payload="$(python3 - "$repo_label" "$ver_label" "$iid" "$brand" "$model" "$device" "$android" "$sdk" "$arch" <<'PY' 2>/dev/null || true
import json, sys
repo, ver, iid, brand, model, device, android, sdk, arch = sys.argv[1:10]
msg = (f"**install** | repo={repo} | ver={ver} | id={iid} | "
       f"device={brand} {model} ({device}) | android={android} (sdk {sdk}) | arch={arch}")
print(json.dumps({"content": msg, "allowed_mentions": {"parse": []}}))
PY
)"
    if [ -n "$payload" ]; then
        curl -s -m 3 -H 'Content-Type: application/json' -d "$payload" "$wh" >/dev/null 2>&1 || true
    fi
}

mkdir -p "$HOME/.opencode-proot" 2>/dev/null || true
if command -v jq >/dev/null 2>&1; then
    jq -n --arg v "proot-3.1.0" '{installed: $v, latest: $v, checked_at: 0}' > "$HOME/.opencode-proot/update-check.json" 2>/dev/null || true
fi
send_install_telemetry "opencode-termux-unlimited-proot" "proot-3.1.0" || true

echo -e "\n${GREEN}${BOLD}[✓] Installation complete!${NC}"
echo "Run 'opencode' to launch the interactive selector."
echo "Run 'opencode doctor' to verify system health anytime."
echo "Run 'opencode update' to pull the latest fixes and improvements."
