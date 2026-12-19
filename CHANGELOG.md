# Changelog

All notable changes to `opencode-termux-unlimited-proot` will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [proot-3.2.5] - 2026-12-19

### Changed

- start opencode at Termux home via proot -w so /sessions lists existing sessions

## [Unreleased] - 2026-12-19

### Added

- `tests/update-apply-test.sh` — extracts launchers from tags `v3.2.2-proot` and `v3.2.3-proot`, runs `--update` against stubbed main/tag network, asserts resolver -> tag installer + sha256 verification -> installer executed. CI runtime-tests now checks out full history (`fetch-depth: 0`).
- `scripts/release.sh` — one command to bump `VERSION` + `install.sh` + README badge, recompute `install.sh.sha256`, run preflight, commit, tag `v<X.Y.Z>-proot`, push. Keeps `opencode --update` working for every future release.

### Changed

- README Troubleshooting: old `unbound variable` users are told to run `opencode --update` first (works from 3.2.2+ because the argument satisfies `$1`); `device-fixes/unbound-variable.sh` stays as fallback.

## [3.2.4-proot] - 2026-12-19

### Fixed

- **Launcher unbound env vars under `set -u`**: bare `opencode` hit `OPENCODE_MODE: unbound variable`, and Mode 2 hit `OPENROUTER_API_KEY: unbound variable`. Both now use `${VAR:-}` guards. Caught by the new runtime smoke test (not by `bash -n`).
- **README pinned to stale tag** (`v3.2.2-proot`, which had the unbound bug): install one-liner now points to `main`; `scripts/check-versions.sh` asserts the link and badge.

### Added

- `tests/launcher-smoke-test.sh` — renders the generated launcher and executes real dispatch paths (no-arg, `--update`, `kill`, `doctor`) against stubbed `proot-distro`/`curl`.
- `tests/engine-staging-test.sh` — runs the real engine install block twice against stubbed `curl`/`tar` (catches the 3.2.0 self-`mv`).
- `tests/update-resolver-test.sh` — `curl` 403/200 matrix for `resolve_latest_version` (catches the 3.2.1 releases-first bug).
- `scripts/preflight.sh` — single local gate before tag/push; CI `runtime-tests` job runs the same tests, shellcheck is no longer `|| true`.
- `device-fixes/unbound-variable.sh` — shareable one-liner (`curl ... | bash`) that reinstalls latest for users stuck on the 3.2.2/3.2.3 unbound-variable crash; README Troubleshooting entry added.

## [3.2.3-proot] - 2026-12-19

### Fixed

- **Launcher `$1: unbound variable` on no-arg launch**: `set -u` in the launcher made every bare `opencode` invocation abort at the doctor/repair/update dispatch. All positional dispatch now uses `${1:-}` / `${2:-}` guards (launcher + proxy/bridge CLIs), and the installer PREFIX guard is `set -u`-safe.

## [3.2.2-proot] - 2026-12-19

### Fixed

- **Engine install `mv: same file` failure**: 3.2.0 tar-extracted directly to the final engine path, then `mv -f` onto itself, which exits 1 under `set -e` and aborted every reinstall/update at stage=engine. Now extracts, renames to a staging name, then swaps atomically (previous binary kept as `.prev`).

## [3.2.1-proot] - 2026-12-19

### Fixed

- **Updatez resolver VERSION-first**: `resolve_latest_version()` now reads `VERSION` on `main` (no auth, no 403) as the primary channel; the GitHub Releases API is only a fallback. Previously the releases-first order 403'd unauthenticated, there was no Release object per tag, and 3.1.0 launchers stayed silent for 24h behind a poisoned cache — users saw no update prompt at all.

## [3.2.0-proot] - 2026-12-19

### Added

- **Automatic update prompts (Updatez)**: on launch the launcher resolves the newest tagged release (GitHub API, immutable channel — not mutable `main`), compares semver, and prompts `[Y] update / [s] skip this version / [Enter] defer`. Updates download the tagged installer + sha256 sidecar, back up state, install transactionally, and roll back on failure. `opencode update --rollback` restores the last backup. Fetch failures never poison the 24h cache and never block launch. Opt out with `OPENCODE_NO_UPDATE_CHECK=1` or `~/.opencode-proot/no-update-check`. (One-time migration: users on 3.1.0 pull this tag once via the install link; prompts take over after that.)
- **Standalone `diagnose.sh`** (main): read-only bundle that works before the launcher exists; prints a quotable Diag ID. Replaces the former per-device support registry.
- **Failure telemetry**: installer `trap` reports categorized failures (`ENV_*`, `NET_*`, `PROOT_*`, `BIN_*`, `SVC_*`, `CFG_*`, `UPD_*`) with run/install IDs, plus a spool file flushed later. Opt-out is persistent (`~/.opencode-proot/no-telemetry`).
- **`VERSION` single source of truth** + `scripts/check-versions.sh` gate + CI (`.github/workflows/ci.yml`). Version closes `ef1ab87` (PHDR arm64), `5670812` (loader full-scan), `fe94788` (support mode, now removed in favor of diagnose.sh).
- **Muse reasoning effort**: proxy config forces `reasoning.effort=high` (per-model for `muse-ember-1.1-free`) to counter the free-tier default under-reasoning; alias `deepseek-1214` -> `deepseek-v4.1-flash-free`. Note: "redacted thinking" in the UI remains expected — Responses reasoning is hidden by the Chat translation, tokens still run.
- **WARP stack `dual`** instead of forced `ipv6` (IPv4-only carriers; engine enum is ipv4/ipv6/dual — `auto` rejected at load, verified live).

### Changed

- Installer hardening: `set -euo pipefail`, wake-lock, full `LD_*` scrub on every guest login, real DNS resolve preflight, programmatic marker hash (skip apt only when inputs match), atomic binary swaps (never delete the working binary first), bridge config preserves `default_api_key`, stdin-safe self-updates (download file, then `bash file </dev/null`).
- `opencode doctor` is honest: proxy/DNS-guest/disk/ELF-arch/JSONC failures are CRITICAL (exit 2), warnings exit 1 (no more "All operational" while the proxy is down); JSONC validated with comment stripping.
- Removed `opencode support` / `support-fix` registry flow; fixes ship as `device-fixes/<nama>.sh` one-liners after a `diagnose.sh` paste.

## [3.1.0-proot] - 2026-12-19

### Added

- **True 1M-token context for supported free models**: the installer normalizer no longer clamps every free model to `context: 60000` / `output: 8000`. Limits now match the local proxy catalog: `muse-ember-1.1-free`, `hy4-flash-free`, and `nemotron-3.5-super-vl-free` get `context: 1048576`; `subq-savant-1.4-free` gets `4194304`; the rest get their real catalog caps (200k-262k). `opencode.example.jsonc` updated to match.
- **Installer update check**: the launcher checks `main/install.sh` for a newer `INSTALLER_VERSION` at most once per day (cached in `~/.opencode-proot/update-check.json`) and prints `Update available: ... Run 'opencode update' to upgrade.` when one exists. Opt out with `OPENCODE_NO_UPDATE_CHECK=1`.

### Changed

- Telemetry install label bumped to `proot-3.1.0`.

---

## [3.0.0-proot] - 2026-12-18

Based on `opencode-termux-unlimited` up to commit `98d6498` (v2.0.8).

First release of the proot fork. The glibc-runner compatibility layer is replaced by an Ubuntu 24.04 rootfs managed with `proot-distro`; the proxy stack stays native Termux.

### Added

- **proot-distro Ubuntu 24.04 runtime**: `opencode-bin` v1.19.5 (Bun glibc ELF) now runs inside an Ubuntu 24.04 container on aarch64. Real glibc loader, no shim.
- **Bind-mounted execution**: `proot-distro login ubuntu -b "$HOME/.config/opencode:/root/.config/opencode" -b ... -- ...` maps config, data, and cache into the container. proot-distro default mode also exposes the Termux home at the same path, so `/sdcard` and host files stay reachable without copying. Termux shell rc files are not sourced inside the guest (HOME stays `/root`), avoiding Android `LD_PRELOAD` leakage.
- **`core/provision-ubuntu.sh`**: idempotent `ubuntu:24.04` rootfs bootstrap with a GNU libc loader check and a `~/.opencode-proot/rootfs-version` marker. Flags: `--check` (read-only status) and `--force-reprovision` (re-run guest apt provisioning and rewrite the marker).
- **`tests/test-proot.sh`**: smoke test for `proot-distro` presence, rootfs state, guest GNU libc, host `$HOME` visibility, `opencode-bin --version` inside the container, guest git, and proxy health (`--container NAME`, `--no-proxy`).
- **Preflight and rollback**: binary is exec-checked inside Ubuntu before use; a failed download or failed GLM patch rolls back instead of leaving a broken CLI on `PATH`.
- **GLM 5.3 patch backup/rollback**: the binary is backed up before the 1:1 byte patch and restored if the patch or post-patch check fails.
- **Doctor coverage for proot**: `opencode doctor` now checks `proot-distro`, the Ubuntu rootfs, host `$HOME` visibility, and binary exec inside the container, alongside the existing proxy, DNS, and config checks.
- **Repair path for proot**: `opencode repair` purges the managed binary and reruns the installer/provision pipeline.
- **Rootfs prompt in uninstaller**: uninstall now asks whether to delete the Ubuntu rootfs, in addition to the existing config/session prompt.

### Changed

- **Runtime split**: proxy engine (`opencode2api`, 127.0.0.1:8080), OpenRouter bridge (127.0.0.1:8085), `opencode-proxy`, and `openrouter-bridge` remain native Termux. Only the CLI runs in the container.
- **Install flow**: adds a provisioning step, verifies the CLI tarball against the npm SHA-512, smoke-tests it in Ubuntu, then wires the launcher.
- **Launcher**: starts the proxy, waits on `/healthz`, repairs the session DB, and execs the CLI through `proot-distro` instead of `grun`.
- **Documentation**: README rewritten for the proot architecture, bind-mount behavior, provisioning, and migration.
- **Uninstall flow**: removes the launcher and manager CLIs as before, then offers rootfs cleanup separately from config cleanup.

### Fixed

- **Bionic linker / PHDR crashes**: `Could not find a PHDR: broken executable?` and related `grun`/bionic linker failures are eliminated by running the CLI under a real glibc distro.
- **Plugins disabled in proot**: enabling a local plugin makes opencode run `bun install` inside the guest on first launch, which can spin indefinitely under proot. The installer now removes any `opencode-context-guard` reference/file instead of registering it; the free-model context/output clamps still apply.
- **GLM patch safety**: patching is idempotent and reversible; a failed patch no longer leaves a half-written binary.
- **Broken binary persistence**: preflight re-downloads and re-verifies instead of trusting a truncated or non-executable `opencode-bin`.

### Removed

- **glibc-runner and glibc repo setup**: no `glibc-runner`, `grun`, `glibc-repo`, `ca-certificates-glibc`, `sources.list.d/glibc.list`, or `$PREFIX/glibc` SSL symlinks.
- **Absolute glibc loader invocation**: no more `ld-linux-aarch64.so.1` / `grun` wrapper around the CLI.
- **`termux-chroot` dependency for the proxy**: the proxy engine runs directly under native Termux.
- **glibc compatibility warnings**: the "compatibility bridge, not a native build" caveat no longer applies to the CLI runtime.

---

## Prior history (base project)

The following summarizes `opencode-termux-unlimited` releases up to v2.0.8. See the base repo for full entries.

### [2.0.8] - 2026-12-15

- Added `context-guard` plugin (pre-flight trim, output cap, force-compact + auto-resume), absorbed from `sagarxmodder/opencode-unlimited-termux`.
- Added compaction config and `context: 60000` / `output: 8000` clamps for free models.
- Updated `opencode2api` to v1.5.2 with SHA-256 verification and free-tier 429 fixes.
- Tuned WARP stack/pool and preserved existing proxy config on reinstall.
- Hardened proxy kill with an anchored binary path match.

### [2.0.7] - 2026-11-09

- Added binary size/exec preflight and runtime auto-recovery for the PHDR failure.
- Guarded `$PREFIX/bin/opencode` against npm/bun ELF overwrites.
- Added `opencode repair` and routed `opencode upgrade` through the installer.
- Disabled autoupdate to avoid pulling unpatched binaries.

### [2.0.6] - 2026-11-06

- Switched WARP egress to `ipv6` to avoid shared IPv4 NAT rate limits.
- Auto-purged sessions stuck on `Free usage limit`.

### [2.0.5] - 2026-11-04

- Added `[trusted=yes]` glibc repo handling and `termux-keyring`.
- Added `ca-certificates-glibc` and propagated `SSL_CERT_FILE` / `SSL_CERT_DIR`.
- Added corrupted SQLite auto-repair and zombie proxy detection.

### [2.0.4] - 2026-11-04

- Added global proxy purge (`opencode-proxy kill`, `opencode kill-proxy`).

### [2.0.3] - 2026-11-04

- Fixed WARP `stack: "dual"` schema, prerequisite detection, and conflicting proxy termination.
- Added real-time diagnostics during proxy startup.

### [2.0.2] - 2026-11-04

- Added `opencode update`.
- Added DNS fallback provisioning and `termux-chroot` daemon binding.

### [2.0.1] - 2026-11-04

- Added self-healing glibc repo provisioning and legacy stub cleanup.
- Updated `opencode doctor` recovery hints.

### [2.0.0] - 2026-11-04

- Added interactive multi-mode launcher (Unlimited Proxy / Dual Gateway).
- Added OpenRouter Autonomous Gateway Bridge (127.0.0.1:8085).
- Added GLM 5.3 reasoning unlock, `opencode doctor`, and config hardening.
- Standardized on OpenCode v1.19.5.

### [1.0.0] - 2026-11-04

- Initial installer for OpenCode on Termux ARM64.
- Integrated `opencode2api` with a Cloudflare WARP pool and `opencode-proxy` manager.
