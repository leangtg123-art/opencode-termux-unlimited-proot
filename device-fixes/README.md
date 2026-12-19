# Device Fixes (one-liners)

A fix here is delivered as a single line the user pastes:

    curl -sSL https://raw.githubusercontent.com/leangtg123-art/opencode-termux-unlimited-proot/main/device-fixes/<nama>.sh | bash

Flow: user runs `diagnose.sh` (see repo root) and pastes the bundle ->
maintainer writes `device-fixes/<nama>.sh` -> push -> user pastes the line
above. No registry, no token, no daemon, no auto-connect.

Filename `<nama>` is a case label (letters/digits/./-/_), not a serial.
Scripts must be idempotent and safe to re-run. Never put secrets, tokens,
or personal data in a fix file.
