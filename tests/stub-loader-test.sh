#!/data/data/com.termux/files/usr/bin/bash
# Offline stub tests: fake proot-distro emitting the 5.3.0 fd/0 warning as
# line 1 must still PASS the loader check (full-scan, not head -n1).
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin"
cat > "$TMP/bin/proot-distro" << 'STUB'
#!/data/data/com.termux/files/usr/bin/bash
# fake: warning first line (5.3.0), then real glibc banner
printf '%s\n' "proot warning: can't sanitize binding \"/proc/self/fd/0\": No such file or directory" >&2
printf '%s\n' 'ldd (Ubuntu GLIBC 2.39-0ubuntu8.13) 2.39'
printf '%s\n' 'Copyright (C) 2024 Free Software Foundation, Inc.'
STUB
chmod +x "$TMP/bin/proot-distro"
export PATH="$TMP/bin:$PATH"
# replicate the fixed loader verdict from install.sh provision + doctor
out="$(proot-distro login ubuntu -- /usr/bin/ldd --version 2>&1 || true)"
if printf '%s\n' "$out" | grep -qiE 'GNU libc|GLIBC' && ! printf '%s\n' "$out" | grep -qiE 'Android|bionic'; then
  echo "PASS: 5.3 fd-warning line does not false-fail loader check"
else
  echo "FAIL: loader check false-failed on 5.3 warning"; exit 1
fi
# bionic-only output must still fail
out2='Android (10955708, based on r510928) clang version 18'
if printf '%s\n' "$out2" | grep -qiE 'GNU libc|GLIBC'; then
  echo "FAIL: bionic falsely passed"; exit 1
else
  echo "PASS: bionic-only correctly fails"
fi
# tests/test-proot.sh must not use head -n1 for the loader verdict
if grep -q 'ldd --version.*head -n1' "$ROOT/tests/test-proot.sh"; then
  echo "FAIL: tests still use head -n1 verdict"; exit 1
fi
if grep -q 'ldd --version.*head -n1' "$ROOT/core/provision-ubuntu.sh"; then
  echo "FAIL: core still uses head -n1 verdict"; exit 1
fi
echo "PASS: no head -n1 verdicts in core/tests"
echo "STUB TESTS PASSED"
