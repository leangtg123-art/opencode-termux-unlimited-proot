#!/data/data/com.termux/files/usr/bin/bash
# One-shot fix for launcher crash:
#   opencode: line N: $1: unbound variable
#   opencode: line N: OPENCODE_MODE: unbound variable
#   opencode: line N: OPENROUTER_API_KEY: unbound variable
# Present on proot-3.2.2 / 3.2.3 (set -u hit unguarded vars); fixed in 3.2.4.
# Auto-update cannot fire because the old launcher dies before its update
# check, so this re-runs the current installer once. Idempotent.
set -uo pipefail
REPO="leangtg123-art/opencode-termux-unlimited-proot"
tmp="${TMPDIR:-${PREFIX:-/data/data/com.termux/files/usr}/tmp}/opencode-unbound-fix-$$.sh"
echo "[*] Reinstalling latest launcher/installer from main (fixes 'unbound variable')..."
if ! curl -fsSL --retry 3 --connect-timeout 15 \
    "https://raw.githubusercontent.com/$REPO/main/install.sh" -o "$tmp"; then
    echo "[-] Download failed (network?). Run again later." >&2
    exit 1
fi
bash "$tmp" </dev/null
rc=$?
rm -f "$tmp"
if [ "$rc" -eq 0 ]; then
    echo "[+] Fix applied. Reopen 'opencode' — no-arg launch and auto-update work again."
fi
exit "$rc"
