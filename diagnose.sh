#!/data/data/com.termux/files/usr/bin/bash
# Standalone read-only diagnostics. Works BEFORE opencode is installed
# (no launcher, no jq/python required). Never installs anything, never exits
# early: every check records a result. Usage (one line):
#   curl -sSL https://raw.githubusercontent.com/leangtg123-art/opencode-termux-unlimited-proot/main/diagnose.sh | bash
# Output: ~/.opencode-proot/diag-<id>.txt + short summary. Paste the file
# contents to the maintainer. No network upload, no token, no telemetry.
TERMUX_FALLBACK_PREFIX="/data/data/com.termux/files/usr"
PREFIX="${PREFIX:-$TERMUX_FALLBACK_PREFIX}"
HOME_DIR="${HOME:-/data/data/com.termux/files/home}"
DIAG_ID="$(date +%Y%m%d%H%M%S 2>/dev/null || echo diag)-$$"
OUT_DIR="$HOME_DIR/.opencode-proot"
OUT_FILE="$OUT_DIR/diag-$DIAG_ID.txt"
mkdir -p "$OUT_DIR" 2>/dev/null || OUT_FILE="/dev/stdout"
{
echo "== opencode-termux diagnose $DIAG_ID =="
echo "date_local=$(date 2>/dev/null || echo unknown)"
echo "date_epoch=$(date +%s 2>/dev/null || echo 0)"
echo "PREFIX=$PREFIX"
echo "arch_host=$(uname -m 2>/dev/null || echo unknown)"
echo "termux_pkg=$(command -v pkg >/dev/null 2>&1 && echo yes || echo NO)"
echo "proot_distro=$(command -v proot-distro >/dev/null 2>&1 && echo yes || echo NO)"
proot-distro --help 2>&1 | grep -i '^Version:' | head -n1 || true
echo "--- disk / ram ---"
df -Pk "$HOME_DIR" 2>/dev/null | awk 'NR<=2{print "df: "$0}'
grep -E 'MemTotal|MemAvailable' /proc/meminfo 2>/dev/null || echo "meminfo: unavailable"
echo "--- host resolv.conf (nameservers only) ---"
grep -E '^nameserver' "$PREFIX/etc/resolv.conf" 2>/dev/null || echo "resolv_host: missing/empty"
echo "dns_host_tcp53=$(timeout 3 python3 -c "import socket; socket.create_connection(('1.1.1.1',53),timeout=2); print('ok')" 2>/dev/null || echo FAIL)"
echo "clock_skew_check:"
curl -sI --max-time 5 https://github.com 2>/dev/null | grep -i '^date:' | head -n1 || echo "date_header: unavailable"
echo "local_epoch=$(date +%s 2>/dev/null || echo 0)"
echo "--- env leak booleans (values never printed) ---"
[ -n "${LD_PRELOAD:-}" ] && echo "LD_PRELOAD=set" || echo "LD_PRELOAD=unset"
[ -n "${LD_LIBRARY_PATH:-}" ] && echo "LD_LIBRARY_PATH=set" || echo "LD_LIBRARY_PATH=unset"
[ -n "${http_proxy:-}${https_proxy:-}${HTTP_PROXY:-}${HTTPS_PROXY:-}" ] && echo "proxy_env=set" || echo "proxy_env=unset"
echo "--- rootfs ---"
for rf in "$PREFIX/var/lib/proot-distro/containers/ubuntu/rootfs" "$PREFIX/var/lib/proot-distro/installed-rootfs/ubuntu/rootfs" "$PREFIX/var/lib/proot-distro/installed-rootfs/ubuntu" "$PREFIX/var/lib/proot-distro/containers/ubuntu"; do
  [ -d "$rf" ] && echo "rootfs_candidate: $rf"
done
RF=""
for rf in "$PREFIX/var/lib/proot-distro/containers/ubuntu/rootfs" "$PREFIX/var/lib/proot-distro/installed-rootfs/ubuntu/rootfs" "$PREFIX/var/lib/proot-distro/installed-rootfs/ubuntu" "$PREFIX/var/lib/proot-distro/containers/ubuntu"; do
  if [ -f "$rf/usr/bin/dpkg" ]; then RF="$rf"; break; fi
done
if [ -n "$RF" ]; then
  em=$(od -An -tx1 -j18 -N2 "$RF/usr/bin/dpkg" 2>/dev/null | tr -d ' \n')
  echo "rootfs_elf_machine=$em (b700=arm64 3e00=amd64 0300=i386)"
  echo "guest_resolv:"; grep -E '^nameserver' "$RF/etc/resolv.conf" 2>/dev/null || echo "guest resolv: missing/empty"
else
  echo "rootfs_elf_machine: no dpkg found (rootfs missing or partial)"
fi
echo "--- guest loader / packages (full output, first 5 lines each) ---"
if command -v proot-distro >/dev/null 2>&1; then
  proot-distro login ubuntu -- env -u LD_PRELOAD -u LD_LIBRARY_PATH /usr/bin/ldd --version 2>&1 | head -n5 || echo "guest ldd: FAILED"
  proot-distro login ubuntu -- env -u LD_PRELOAD -u LD_LIBRARY_PATH dpkg --print-architecture 2>&1 | head -n2 || echo "guest dpkg: FAILED"
  proot-distro login ubuntu -- env -u LD_PRELOAD -u LD_LIBRARY_PATH getent hosts registry.npmjs.org 2>&1 | head -n2 || echo "guest dns: FAILED"
else
  echo "guest checks: SKIPPED (no proot-distro)"
fi
echo "--- binaries ---"
for b in "$HOME_DIR/.local/bin/opencode-bin" "$HOME_DIR/.opencode-proxy/bin/opencode2api"; do
  if [ -f "$b" ]; then printf '%s size=%s\n' "$b" "$(wc -c < "$b" 2>/dev/null)"; else echo "$b: MISSING"; fi
done
if command -v proot-distro >/dev/null 2>&1 && [ -f "$HOME_DIR/.local/bin/opencode-bin" ]; then
  echo "opencode_bin_version_guest:"
  proot-distro login ubuntu -- env -u LD_PRELOAD -u LD_LIBRARY_PATH "$HOME_DIR/.local/bin/opencode-bin" --version 2>&1 | head -n3 || echo "opencode-bin guest exec: FAILED"
fi
echo "--- services ---"
if [ -f "$HOME_DIR/.local/bin/opencode" ]; then echo "launcher: present"; else echo "launcher: NOT_INSTALLED_YET"; fi
curl -s --max-time 2 http://127.0.0.1:8080/healthz 2>/dev/null | head -c 400 || echo "proxy8080: unreachable"
echo ""
curl -s --max-time 2 http://127.0.0.1:8085/healthz 2>/dev/null | head -c 400 || echo "bridge8085: unreachable"
echo ""
echo "--- config ---"
if [ -f "$HOME_DIR/.config/opencode/opencode.jsonc" ]; then
  echo "opencode.jsonc: present"
  python3 -c "
import json,re,sys
raw=open(sys.argv[1]).read()
raw=re.sub(r'//.*','',raw); raw=re.sub(r',\s*([}\]])',r'\1',raw)
try: json.loads(raw or '{}'); print('jsonc_parse: OK')
except Exception as e: print('jsonc_parse: FAIL', e)
" "$HOME_DIR/.config/opencode/opencode.jsonc" 2>&1 || echo "jsonc_parse: python3 unavailable, manual check needed"
else
  echo "opencode.jsonc: NOT_INSTALLED_YET"
fi
echo "--- install marker ---"
cat "$HOME_DIR/.opencode-proot/rootfs-version" 2>/dev/null || echo "marker: missing"
echo "Diag ID: $DIAG_ID"
} 2>&1 | tee "$OUT_FILE" 2>/dev/null || cat
echo "Diag ID: $DIAG_ID (full file: $OUT_FILE) — paste that file to the maintainer."
