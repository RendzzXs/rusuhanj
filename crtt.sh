
#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="/var/www/pterodactyl"
STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="/root/renclouds-console-fix-${STAMP}"
MW="$ROOT/app/Http/Middleware/RenCloudsGuardianV8.php"
CTRL="$ROOT/app/Http/Controllers/Api/Client/Servers/ServerController.php"
REL="app/Http/Controllers/Api/Client/Servers/ServerController.php"

echo "=========================================="
echo " REN CLOUDS GUARDIAN V8 - CONSOLE FIX"
echo "=========================================="

[[ $EUID -eq 0 ]] || { echo "[ERROR] Jalankan sebagai root."; exit 1; }
[[ -d "$ROOT" ]] || { echo "[ERROR] Panel tidak ditemukan."; exit 1; }
[[ -f "$MW" ]] || { echo "[ERROR] Middleware V8 tidak ditemukan."; exit 1; }

cd "$ROOT"

# Cari backup asli sebelum V8 menimpa controller
ARCHIVE="$(
    find /root -maxdepth 2 -type f \
      -path '/root/renclouds-guardian-v8-backup-*/panel-files.tar.gz' \
      -printf '%T@ %p\n' 2>/dev/null |
    sort -nr | head -n1 | cut -d' ' -f2-
)"

if [[ -z "$ARCHIVE" || ! -f "$ARCHIVE" ]]; then
    echo "[ERROR] Backup controller asli V8 tidak ditemukan."
    echo "Tidak ada file yang diubah."
    exit 1
fi

tar -tzf "$ARCHIVE" | grep -Fxq "$REL" || {
    echo "[ERROR] Controller asli tidak ada dalam backup."
    exit 1
}

mkdir -p "$BACKUP"
cp -a "$MW" "$BACKUP/"
cp -a "$CTRL" "$BACKUP/"

TMP="$(mktemp)"
trap 'rm -f "$TMP"' EXIT

rollback() {
    echo "[ROLLBACK] Mengembalikan file..."
    cp -a "$BACKUP/RenCloudsGuardianV8.php" "$MW"
    cp -a "$BACKUP/ServerController.php" "$CTRL"
    php artisan optimize:clear || true
    echo "[ROLLBACK] Selesai."
}
trap 'rollback' ERR

echo "[1/5] Mengembalikan Client ServerController asli..."

tar -xOzf "$ARCHIVE" "$REL" > "$TMP"
php -l "$TMP"
cat "$TMP" > "$CTRL"

echo "[2/5] Memperbaiki pemeriksaan autentikasi..."

python3 - "$MW" <<'PY'
import sys
from pathlib import Path

p = Path(sys.argv[1])
s = p.read_text()

old = """        $actor = $request->user();
        if (!$actor || !$actor->root_admin) {
            return $this->deny($request, 'Administrator access required.');
        }

        // Owner (ID 1) → full access
        if ((int) $actor->id === self::OWNER_ID) {
            return $next($request);
        }

        $path    = trim($request->path(), '/');
"""

new = """        $actor = $request->user();

        if (!$actor) {
            return $this->deny($request, 'Authentication required.');
        }

        // Owner ID 1 → full access
        if ((int) $actor->id === self::OWNER_ID) {
            return $next($request);
        }

        $path    = trim($request->path(), '/');
"""

if old not in s:
    raise SystemExit("Pola autentikasi V8 tidak cocok. Tidak melakukan patch.")

s = s.replace(old, new, 1)

admin = """        if (str_starts_with($path, 'admin/')) {
"""
admin_new = """        if (str_starts_with($path, 'admin/')) {
            if (!$actor->root_admin) {
                return $this->deny($request, 'Administrator access required.');
            }
"""

api = """        if (str_starts_with($path, 'api/application/')) {
"""
api_new = """        if (str_starts_with($path, 'api/application/')) {
            if (!$actor->root_admin) {
                return $this->deny($request, 'Administrator access required.');
            }
"""

if admin not in s or api not in s:
    raise SystemExit("Lokasi route middleware tidak cocok.")

s = s.replace(admin, admin_new, 1)
s = s.replace(api, api_new, 1)

old_sub = """            if ((int) $actor->id !== self::OWNER_ID && !$isOwner) {
                return $this->denyHtml($request, 'Anda hanya dapat membuka server milik Anda sendiri.');
            }

            return $next($request);
"""

new_sub = """            if (!$isOwner && !$isSubuser) {
                return $this->denyHtml($request, 'Anda hanya dapat membuka server milik Anda sendiri.');
            }

            // Permission asli Pterodactyl tetap memeriksa
            // izin console, websocket, dan power action.
            return $next($request);
"""

if old_sub not in s:
    raise SystemExit("Pola ownership Client API tidak ditemukan.")

s = s.replace(old_sub, new_sub, 1)
p.write_text(s)

print("[OK] Client API menggunakan autentikasi normal.")
print("[OK] Owner dan subuser diizinkan melewati ownership guard.")
print("[OK] Admin dan Application API tetap dibatasi.")
PY

echo "[3/5] Validasi PHP..."

php -l "$MW"
php -l "$CTRL"

echo "[4/5] Membersihkan cache..."

php artisan optimize:clear

echo "[5/5] Pemeriksaan akhir..."

php artisan route:list --path=api/client/servers --columns=method,uri,middleware

trap - ERR

echo
echo "=========================================="
echo " REN CLOUDS GUARDIAN V8 CONSOLE FIX OK"
echo "=========================================="
echo "Backup       : $BACKUP"
echo "Original API : RESTORED"
echo "Normal User  : ALLOWED"
echo "Server Owner : PROTECTED"
echo "Subuser      : PERMISSION CHECK"
echo "Admin        : RESTRICTED"
echo "Owner ID 1   : FULL ACCESS"
echo "=========================================="
