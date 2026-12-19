#!/usr/bin/env bash
# Cut a release so `opencode --update` works from any old launcher:
#   bump VERSION + install.sh INSTALLER_VERSION, refresh README badge,
#   recompute install.sh.sha256 (do_update_apply verifies it at the tag),
#   run preflight, commit, tag v<X.Y.Z>-proot, push main + tag.
# Usage: scripts/release.sh 3.2.5 "short note"   (clean tree required)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
V="${1:-}"
NOTE="${2:-release}"
[ -n "$V" ] || { echo "usage: scripts/release.sh X.Y.Z [note]" >&2; exit 2; }
case "$V" in *[!0-9.]*|.*|*..*|*.) echo "version must be X.Y.Z" >&2; exit 2 ;; esac
old="$(grep -m1 '^INSTALLER_VERSION=' VERSION | cut -d= -f2- | tr -d '\r')"
new="proot-$V"
tag="v$V-proot"
[ "$old" != "$new" ] || { echo "already at $new" >&2; exit 2; }
if git rev-parse -q --verify "refs/tags/$tag" >/dev/null 2>&1; then
    echo "tag $tag already exists" >&2
    exit 2
fi
[ -z "$(git status --porcelain)" ] || { echo "working tree not clean" >&2; exit 2; }

sed -i "s/^INSTALLER_VERSION=.*/INSTALLER_VERSION=$new/" VERSION
sed -i "0,/^INSTALLER_VERSION=\".*\"/s//INSTALLER_VERSION=\"$new\"/" install.sh
sed -i "s/version-${old#proot-}--proot/version-${V}--proot/" README.md
sha256sum install.sh > install.sh.sha256

python3 - "$new" "$NOTE" <<'PY'
import datetime
import pathlib
import sys

new, note = sys.argv[1], sys.argv[2]
p = pathlib.Path("CHANGELOG.md")
s = p.read_text()
entry = (
    f"## [{new}] - {datetime.date.today().isoformat()}\n\n"
    f"### Changed\n\n- {note}\n\n"
)
if f"[{new}]" not in s:
    if "## [" in s:
        i = s.index("## [")
        s = s[:i] + entry + s[i:]
    else:
        s = entry + s
    p.write_text(s)
PY

bash scripts/preflight.sh
git add -A
git commit -m "release: $new — $NOTE"
git tag -a "$tag" -m "opencode-termux-unlimited-proot $new"
git push origin main "$tag"
echo "[+] Released $new (tag $tag). Users: opencode --update"
