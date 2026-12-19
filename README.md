<p align="center">
  <img src="assets/logo.svg" alt="opencode-termux" width="96" height="96">
</p>

<h1 align="center">opencode-termux-unlimited-proot</h1>

<p align="center">
  <a href="LICENSE"><img alt="license" src="https://img.shields.io/badge/license-MIT-34d399"></a>
  <img alt="platform" src="https://img.shields.io/badge/platform-Termux%20%7C%20Android-0d1117">
  <img alt="arch" src="https://img.shields.io/badge/arch-aarch64-0d1117">
  <img alt="runtime" src="https://img.shields.io/badge/runtime-proot%20%7C%20Ubuntu%2024.04-0d1117">
  <img alt="bash" src="https://img.shields.io/badge/shell-bash-0d1117">
  <img alt="version" src="https://img.shields.io/badge/version-3.2.4--proot-0d1117">
</p>

<p align="center">
  Run <a href="https://github.com/sst/opencode">opencode</a> on Android with free-tier models, inside a real glibc distro instead of a compatibility shim.
</p>

---

`opencode` ships prebuilt Linux arm64 binaries that link against glibc. Android's bionic libc can't load them, and the old glibc-runner workaround is fragile: `grun` can resolve `ld.so` through Android's linker and die with `Could not find a PHDR: broken executable?` after a ROM or kernel update.

This fork drops the shim. It installs Ubuntu 24.04 as a `proot-distro` container and runs the official `opencode-bin` inside it, on real glibc. The local proxies stay native Termux, so there is no double translation layer anywhere in the request path.

## Why proot

| | glibc-runner (old) | proot Ubuntu 24.04 (this fork) |
|---|---|---|
| Loader | `grun` + Termux glibc prefix | distro `ld-linux` inside rootfs |
| PHDR / bionic linker crashes | common after updates | gone |
| Library resolution | mixed Termux + glibc paths | clean Ubuntu userland |
| Config / sessions | `$HOME` | same `$HOME`, shared |
| Proxy engines | native Termux | native Termux (unchanged) |

`proot-distro` is a userspace container runtime, not a VM. It costs some syscall overhead but needs no root, no kernel modules, and no unlocked bootloader.

## Architecture

```
┌────────────────────── Termux (native, bionic) ──────────────────────┐
│                                                                     │
│  opencode  (launcher, bash)                                         │
│    │                                                                │
│    ├── opencode-proxy ────> opencode2api   127.0.0.1:8080  (free)   │
│    └── openrouter-bridge ─> bridge.py      127.0.0.1:8085  (OR)     │
│                                                                     │
│  ~/.local/bin/opencode-bin   (shared into the guest)                │
│  ~/.config/opencode          (shared config)               │
│  ~/.local/share/opencode     (shared sessions / sqlite)             │
│                                                                     │
│  proot-distro login ubuntu -b "$HOME/.config/opencode:/root/.config/opencode" -- ...     │
└──────────────────────────────────┬──────────────────────────────────┘
                                   │ shared $HOME, /sdcard bound
                                   ▼
┌──────────────── Ubuntu 24.04 rootfs (proot, real glibc) ────────────┐
│                                                                     │
│  executes $HOME/.local/bin/opencode-bin v1.19.5 (Bun glibc ELF)     │
│  real ld-linux + Ubuntu libs, no bionic shim                        │
└─────────────────────────────────────────────────────────────────────┘
```

Both proxies bind `127.0.0.1` on the Termux side. `proot` does not isolate the network namespace, so the CLI inside Ubuntu reaches `127.0.0.1:8080` and `127.0.0.1:8085` exactly like a native process would.

## Requirements

- Android phone, `aarch64` / ARM64
- [Termux](https://github.com/termux/termux-app) from F-Droid, not the Play Store build
- ~1.5 GB free storage (Ubuntu rootfs ~400 MB + `opencode-bin` ~211 MB)
- Internet for the first install (rootfs + CLI download)
- No root required

## Install

```bash
curl -sSL https://raw.githubusercontent.com/leangtg123-art/opencode-termux-unlimited-proot/main/install.sh | bash
```

> `main` always serves the latest installer (never a stale pinned tag). After this one-time install, updates arrive automatically — `opencode` checks `VERSION` on `main` and pulls an immutable tag, then prompts `[Y] update / [s] skip this version / [Enter] defer`. Manual equivalent: `opencode update`, rollback with `opencode update --rollback`.

The installer:

1. Verifies you are in native Termux on aarch64 and installs `proot-distro`, `curl`, `jq`, and `python`.
2. Provisions Ubuntu 24.04 (`ubuntu:24.04`, idempotent) with `core/provision-ubuntu.sh`, then verifies the guest loader reports GNU libc.
3. Downloads `opencode-bin` `v1.19.5` to `~/.local/bin`, verifies it against the npm registry SHA-512, then smoke-tests it inside the container.
4. Sets up the proxy engine (`opencode2api` `v1.5.2`, SHA-256 verified) and the OpenRouter bridge.
5. Writes `~/.config/opencode/opencode.jsonc`, strips stale `context-guard` plugin references, and merges the proxy provider (existing config is backed up first).
6. Applies the GLM 5.3 reasoning patch with a backup, and rolls back on failure.
7. Links `opencode` into `$PREFIX/bin` and starts the free-tier proxy.

The `context-guard` plugin is intentionally not enabled in this fork; see the note below.

## First run

```bash
opencode
```

You get the mode selector:

```
[1] Unlimited Proxy Mode   (default, 100% free)
    local proxy on 127.0.0.1:8080, no API key, WARP egress pool

[2] Dual Gateway Mode      (free + OpenRouter)
    runs 8080 and 8085, needs your own OpenRouter API key
```

Skip the menu in scripts with `opencode --mode 1` / `-1` or `opencode --mode 2` / `-2`. Any extra arguments pass through to the CLI, e.g. `opencode run "refactor src/app.py"`.

The launcher starts the proxy if it isn't up, waits for `/healthz`, repairs a corrupt session database, then execs the CLI through `proot-distro`. The first boot of the rootfs is slower than later ones.

## Commands

| Command | What it does |
|---------|--------------|
| `opencode` | Interactive mode menu, then start proxy + CLI |
| `opencode --mode 1` / `-1` | Unlimited free proxy only (port 8080) |
| `opencode --mode 2` / `-2` | Dual gateway: proxy 8080 + OpenRouter 8085 |
| `opencode run "..."` | Pass a prompt straight to the CLI (mode 1) |
| `opencode doctor` | Diagnose rootfs, shared HOME, binary, proxies, DNS, config |
| `opencode repair` | Purge a broken binary and re-run the installer pipeline |
| `opencode update` / `upgrade` | Transactionally update to the latest tagged release (prompted automatically on launch when a newer version exists) |
| `opencode update --rollback` | Restore config/binary from the last update backup |
| `opencode uninstall` | Launch the uninstaller |
| `opencode-proxy {start\|stop\|kill\|restart\|status\|test\|logs}` | Free-tier proxy manager |
| `openrouter-bridge {start\|stop\|restart\|status\|test\|logs}` | OpenRouter bridge manager |
| `bash core/provision-ubuntu.sh --check` | Verify rootfs, guest glibc loader, and marker without changing anything |
| `bash core/provision-ubuntu.sh --force-reprovision` | Re-run apt provisioning inside the rootfs and rewrite the marker |
| `bash tests/test-proot.sh` | Smoke test: rootfs, guest glibc, shared HOME, binary exec, guest git, proxy (`--no-proxy` skips, `--container NAME` overrides) |
| `bash uninstall.sh` | Remove binaries, daemons, config, optionally the rootfs |

Logs:

- Proxy: `~/.opencode-proxy/proxy.log`
- Bridge: `~/.local/state/openrouter-bridge/bridge.log`
- Proxy web UI: `http://127.0.0.1:8081`

## How it works

### Rootfs

`core/provision-ubuntu.sh` installs the `ubuntu:24.04` container via `proot-distro`, checks that the guest `ldd` reports GNU libc (not Android/bionic), and installs the base packages the CLI needs inside it (`ca-certificates`, `curl`, `git`, `ripgrep`, `jq`, `python3`, and friends). A marker at `~/.opencode-proot/rootfs-version` records the provisioned image and timestamp, so a normal rerun skips apt and only verifies. Use `--check` for a read-only pass, and `--force-reprovision` to re-run apt provisioning and refresh the marker. It does not delete the rootfs; to rebuild from scratch, remove the container first.

### Shared HOME

The launcher logs in with:

```bash
proot-distro login ubuntu -b "$HOME/.config/opencode:/root/.config/opencode" -- ...
```

Your Termux `$HOME` is visible at the same path inside Ubuntu. That means `~/.config/opencode`, `~/.local/share/opencode`, and your sessions are one set of files for both sides, and `/sdcard` is bound by default. No copy step, no drift between host and container config.

### Provisioning and preflight

Before the CLI runs, the launcher preflights the container and the binary (`--version` inside Ubuntu). If the binary is missing or won't exec, it re-downloads and re-verifies instead of leaving you with a broken `opencode` on `PATH`. The GLM 5.3 patch keeps a backup of the original binary and rolls back if the patch or the post-patch check fails.

### Repair and doctor

`opencode doctor` walks the whole chain: Termux arch, `proot-distro` presence, rootfs state, shared `$HOME`, binary exec inside the container, proxy on 8080, bridge on 8085, DNS, and `opencode.jsonc` syntax. `opencode repair` is the one-shot fix: it purges the managed binary and reruns the installer pipeline.

### Smoke test

`tests/test-proot.sh` is a fast post-install check. It confirms `proot-distro` is installed, the `ubuntu` rootfs exists at `$PREFIX/var/lib/proot-distro/containers/ubuntu`, the guest loader is GNU libc, `$HOME` is visible inside the container, `~/.local/bin/opencode-bin --version` reports `1.19.5`, guest `git` works, and the proxy health endpoint answers (a warning, not a failure). Use `--container NAME` for a non-default container or `--no-proxy` when the proxy is intentionally down.

## Models

**Unlimited Proxy** (`opencode2api`):

- DeepSeek V4.1 Flash
- GLM 5.3 Flash (reasoning unlocked)
- Nemotron 3.5 Lightning, Nemotron 3.5 Super-VL
- Flint 40B, Big Pickle, Pulse
- Mimo, HY4 Flash, Iceman, Muse Ember, SubQ Savant

**Dual Gateway** (`openrouter-bridge`, free OpenRouter tiers):

- Claude 3.7 Sonnet, Claude 3.5 Sonnet
- GPT-4o, o3-mini
- DeepSeek R1, DeepSeek V3
- Gemini 2.5 Pro
- Llama 3.3 70B

Free tiers are rate-limited upstream. The proxy retries with backoff and rotates Cloudflare WARP egress when a session gets throttled.

## context-guard plugin (disabled)

`plugins/opencode-context-guard.js` is shipped for reference, but the installer does **not** register it and removes any old reference. Why: when a local plugin is configured, opencode runs `bun install` inside the guest on first launch, and that spin-locks under proot on some devices. A plain config starts clean every time.

The generated config uses each free model's real catalog limits from the local proxy: `muse-ember-1.1-free`, `hy4-flash-free`, and `nemotron-3.5-super-vl-free` get `context: 1048576` (1M-class), `subq-savant-1.4-free` gets `4194304`, and the rest get their catalog caps (200K-262K). Tune these in `~/.config/opencode/opencode.jsonc` if you switch to a bigger model. If you enable the plugin manually, delete it again from `~/.config/opencode/plugins/` and `opencode.jsonc` if first launch hangs.

## Configuration

- `~/.config/opencode/opencode.jsonc` — model, compaction, permissions, providers (8080 and 8085).
- `~/.opencode-proxy/config.json` — proxy listen address, WARP pool, retry policy, web UI credentials.
- `~/.config/openrouter-bridge/config.json` — bridge listen address, egress probes, OpenRouter key.
- `config.example.json` and `opencode.example.jsonc` — reference copies in this repo.

## Troubleshooting

### `opencode` exits immediately with `unbound variable`

Old launchers (`proot-3.2.2`–`proot-3.2.3`) die on **bare** `opencode` with `$1: unbound variable`, `OPENCODE_MODE: unbound variable`, or `OPENROUTER_API_KEY: unbound variable`; fixed in `proot-3.2.4`. The auto-prompt cannot appear because the old launcher dies before its update check, but manually updating **with an argument** works (the `--update` argument satisfies the unbound `$1` dispatch):

```bash
opencode --update
```

That resolves `VERSION` on `main`, verifies `install.sh.sha256` at the immutable tag `v3.2.4-proot`, and runs the current installer. Afterwards bare `opencode`, `opencode doctor`, and the auto-prompt work again; configs and sessions are untouched.

If `opencode --update` is unavailable (older than 3.2.2) or fails, reinstall once instead:

```bash
curl -sSL https://raw.githubusercontent.com/leangtg123-art/opencode-termux-unlimited-proot/main/device-fixes/unbound-variable.sh | bash
```

If you still see `unbound variable` on 3.2.4+, run `opencode doctor` and paste the bundle to the maintainer.

### Not enough storage

The rootfs plus binary need ~1.5 GB. Check with `df -h "$HOME"`. Free up space (or move the install) and rerun the installer. A failed provision can leave a partial rootfs; remove it with `proot-distro remove ubuntu` and provision again.

### Rootfs is broken or won't boot

```bash
proot-distro remove ubuntu
bash core/provision-ubuntu.sh
```

Or re-run the installer. Your `$HOME` config and sessions are outside the rootfs, so they survive a rootfs rebuild.

### DNS fails inside the container

`proot-distro` copies the host resolver into the rootfs. If name resolution dies, fix Termux first:

```bash
printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' > "$PREFIX/etc/resolv.conf"
```

Then re-enter the container. If it still fails, write the same `nameserver` lines to `/etc/resolv.conf` inside the rootfs.

### Proxy not running

```bash
opencode-proxy status
opencode-proxy logs
opencode-proxy restart
```

Confirm `http://127.0.0.1:8080/healthz` responds. If port 8080 is held by a stale process, `opencode-proxy kill` clears 8080/8081/8085 listeners and PID files.

### First opencode launch hangs

Delete `~/.config/opencode/plugins/` and remove the `"plugin"` key from `~/.config/opencode/opencode.jsonc`, then run again. A local plugin triggers `bun install` inside the guest, which can stall under proot; this fork disables it by default.

### Binary won't exec / PHDR-style errors are back

Those errors should be gone because the CLI no longer runs under a Termux glibc shim. If the binary itself is corrupt, run `opencode repair`. If the container is the problem, remove it (`proot-distro remove ubuntu`) and provision again, or run `core/provision-ubuntu.sh --force-reprovision` when only the guest packages are stale.

## Migration from `opencode-termux-unlimited`

This fork replaces the non-proot setup. The new installer overwrites `$HOME/.local/bin/opencode` and the `$PREFIX/bin/opencode` symlink, and it expects to own the CLI path.

Recommended: uninstall the old repo first, then install this one.

```bash
curl -sSL https://raw.githubusercontent.com/leangtg123-art/opencode-termux-unlimited/main/uninstall.sh | bash
curl -sSL https://raw.githubusercontent.com/leangtg123-art/opencode-termux-unlimited-proot/main/install.sh | bash
```

The old glibc layer (`glibc-runner`, `$PREFIX/glibc`) is not used by this fork. It is harmless if left in place; remove it manually if you want the space back. Existing `~/.config/opencode` and sessions are reused.

## Update

Existing installs get a one-line notice in the launcher when a newer installer is published (checked at most once per day, cached in `~/.opencode-proot/update-check.json`). Opt out with `OPENCODE_NO_UPDATE_CHECK=1`.

```bash
opencode update
```

That re-runs the installer from `main`, which rewrites the launcher and re-normalizes `~/.config/opencode/opencode.jsonc` with the current per-model context limits. Restart OpenCode afterwards.

## Uninstall

```bash
curl -sSL https://raw.githubusercontent.com/leangtg123-art/opencode-termux-unlimited-proot/main/uninstall.sh | bash
```

It stops the proxies, removes the launcher, manager CLIs, and proxy runtimes, then asks whether to remove `~/.config/opencode` and whether to delete the Ubuntu rootfs. Keeping the rootfs makes a reinstall much faster; deleting it reclaims ~400 MB.

## File layout

```
install.sh                        installer and maintenance
uninstall.sh                      cleanup, optional rootfs removal
core/provision-ubuntu.sh          idempotent rootfs bootstrap (--check, --force-reprovision)
tests/test-proot.sh               container + binary smoke test
config.example.json               proxy config reference
opencode.example.jsonc            opencode config reference
plugins/opencode-context-guard.js context guard plugin (reference only, disabled)
```

## Credits

- [opencode](https://github.com/sst/opencode) by the SST team, MIT
- Base project: [leangtg123-art/opencode-termux-unlimited](https://github.com/leangtg123-art/opencode-termux-unlimited)
- `context-guard` plugin source adapted from [sagarxmodder/opencode-unlimited-termux](https://github.com/sagarxmodder/opencode-unlimited-termux), MIT
- Ubuntu rootfs via [proot-distro](https://github.com/termux/proot-distro)
- Proxy engine [opencode2api](https://github.com/jasonxu114514/opencode2api)

## Per-device support (`opencode support`)

Kalau install error dan maintainer minta tolong, daftarin nama device sekali:

```bash
opencode support
```

Ini menyimpan alias device yang kamu pilih (bukan serial/IMEI) di
`~/.config/opencode/support.json` dan mengirim ringkasan diagnosa ke Discord
maintainer. Fix khusus device-mu lalu muncul sebagai:

```bash
opencode support-fix <nama-device>
```

Script fix di-download dari `device-fixes/<nama>.sh` di repo ini, ditampilkan
dulu untuk kamu review, dan baru dijalankan setelah kamu jawab `y`.
Tidak ada koneksi otomatis atau eksekusi latar belakang — semua lewat
perintah yang kamu ketik sendiri.

## Diagnostics (when install breaks)

Run the standalone diagnoser — it works even before `opencode` is installed, installs nothing, and never uploads anything:

```bash
curl -sSL https://raw.githubusercontent.com/leangtg123-art/opencode-termux-unlimited-proot/main/diagnose.sh | bash
```

It writes `~/.opencode-proot/diag-<id>.txt` and prints a short summary. Paste that file to the maintainer. Fixes are delivered as one-liners, e.g. `curl -sSL https://raw.githubusercontent.com/leangtg123-art/opencode-termux-unlimited-proot/main/device-fixes/<nama>.sh | bash`. Failed installs also print a `Diag ID` and (unless opted out) report a categorized error (`ENV_*`, `NET_*`, `PROOT_*`, `BIN_*`, `SVC_*`, `CFG_*`, `UPD_*`) so field failures are visible instead of silent.

## Telemetry

On install, a small anonymous ping is sent to the project's private Discord channel: a random install ID, device manufacturer/model, Android version/SDK, and CPU architecture. No account, phone number, IMEI, serial, or IP is collected by the script. Opt out persistently with `touch ~/.opencode-proot/no-telemetry`, or per-run with:

```bash
OPENCODE_NO_TELEMETRY=1 bash install.sh
```

## License

MIT. See [LICENSE](LICENSE).
