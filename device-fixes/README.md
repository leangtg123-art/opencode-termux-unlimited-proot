# Device Fixes (per-device support)

Fixes di folder ini HANYA jalan kalau user-nya sendiri yang ngetik:

    opencode support-fix <nama-device>

Alur support per orang:

1. User error -> maintainer minta nama device (alias yang user pilih sendiri).
2. User: `opencode support` (sekali) -> nama + token acak disimpan di
   `~/.config/opencode/support.json`, diagnosa (doctor + device info) terkirim
   ke Discord maintainer lewat webhook yang sama dengan telemetry installer.
3. Maintainer tulis `device-fixes/<nama>.sh` di repo ini, push ke `main`.
4. User: `opencode support-fix <nama>` -> script di-download, di-preview,
   jalan HANYA setelah user jawab `y` di prompt.

Tidak ada daemon, tidak ada auto-connect, tidak ada eksekusi tanpa perintah
user. Nama device bebas (huruf/angka/`.`/`-`/`_`), bukan serial/IMEI.
Contoh nama: `pixel7-lab`, `samsung-a54`, `user-phdr-01`.

File di folder ini harus idempotent dan aman di-re-run. Jangan taruh secret,
token user, atau data pribadi di file fix.
