#!/data/data/com.termux/files/usr/bin/bash
# Runtime architecture spikes (decision gates). Read-only except S-B1
# installs the `bun` package when explicitly run with --install-bun.
# Each spike prints PASS/FAIL + evidence; gate failure stops nothing else.
# Usage: bash tests/spike-runtime.sh [--install-bun] [S-B1|S-B2|S-A1|S-C1|all]
set -uo pipefail
BIN="${HOME}/.local/bin/opencode-bin"
INSTALL_BUN=0
for a in "$@"; do [ "$a" = "--install-bun" ] && INSTALL_BUN=1; done

s_b1() {
  if [ "$INSTALL_BUN" = "1" ]; then pkg install -y bun 2>&1 | tail -n 5 || true; fi
  command -v bun >/dev/null 2>&1 || { echo "S-B1 SKIP: bun absent (run with --install-bun)"; return 0; }
  bun --version 2>&1 | head -n1
  bun -e 'console.log(process.platform, process.arch)' 2>&1 | head -n1
  echo "S-B1 done"
}
s_b2() {
  command -v bun >/dev/null 2>&1 || { echo "S-B2 SKIP: bun absent"; return 0; }
  bun -e 'const f=new Function("return 1+1"); console.log(f())' 2>&1 | head -n1
  bun -e 'let s=0; for(let i=0;i<1000000;i++) s+=i; console.log(s)' 2>&1 | head -n1
  echo "S-B2 done (expect 2 and 499999500000)"
}
s_b3() {
  local src="${TMPDIR:-$PREFIX/tmp}/opencode-src-spike"
  [ -d "$src" ] || git clone --depth 1 --branch v1.19.5 https://github.com/sst/opencode "$src" 2>&1 | tail -n 3 || { echo "S-B3 FAIL: clone failed"; return 0; }
  timeout 300 bun install --cwd "$src" 2>&1 | tail -n 5 || echo "S-B3 bun install exit=$?"
  timeout 120 bun "$src/packages/opencode/src/index.ts" --version 2>&1 | head -n3
  echo "S-B3 done (expect 1.19.5)"
}
s_a1() {
  proot-distro login ubuntu -- /lib/ld-linux-aarch64.so.1 "$BIN" --version 2>&1 | head -n2
  echo "S-A1 expected: 1.19.5"
}
s_c1() {
  local glibc_ld="${PREFIX}/glibc/lib/ld-linux-aarch64.so.1"
  if [ -x "$glibc_ld" ]; then
    "$glibc_ld" "$PREFIX/glibc/bin/bash" -c 'readlink /proc/self/exe' 2>&1 | head -n1
  else
    echo "S-C1 SKIP: no glibc loader at $glibc_ld"
  fi
  proot-distro login ubuntu -- bash -c 'readlink /proc/self/exe' 2>&1 | head -n1
  echo "S-C1 done: line1=ld.so => C caveat confirmed; line2=guest path => A correct"
}
case "${1:-all}" in
  S-B1) s_b1 ;;
  S-B2) [ "$INSTALL_BUN" = "1" ] && s_b1; s_b2 ;;
  S-B3) s_b3 ;;
  S-A1) s_a1 ;;
  S-C1) s_c1 ;;
  all) s_a1; s_c1; [ "$INSTALL_BUN" = "1" ] && { s_b1; s_b2; };;
  *) echo "usage: spike-runtime.sh [--install-bun] [S-B1|S-B2|S-B3|S-A1|S-C1|all]"; exit 2 ;;
esac
