
#!/usr/bin/env bash
set -Eeuo pipefail

PANEL="/var/www/pterodactyl"
WINGS_CONFIG="/etc/pterodactyl"
WINGS_BIN="/usr/local/bin/wings"
CONFIRM="HAPUS-SEMUA-PTERODACTYL"

echo "============================================"
echo " RENClouds - FULL PTERODACTYL UNINSTALL"
echo "============================================"
echo "PERINGATAN: DATA PANEL DAN SERVER AKAN DIHAPUS."
echo "Tidak ada backup."
echo

if [[ $EUID -ne 0 ]]; then
  echo "Jalankan sebagai root."
  exit 1
fi

if ! mountpoint -q /; then
  echo "Tidak dapat memeriksa filesystem root."
  exit 1
fi

if [[ "$(findmnt -no OPTIONS /)" == *ro,* ]] ||
   [[ ! -w /etc ]]; then
  echo "ABORT: filesystem read-only atau /etc tidak writable."
  echo "Perbaiki kondisi filesystem terlebih dahulu."
  exit 1
fi

read -r -p "Ketik $CONFIRM untuk melanjutkan: " ANSWER
[[ "$ANSWER" == "$CONFIRM" ]] || {
  echo "Dibatalkan."
  exit 0
}

echo
echo "[1/8] Menghentikan service..."
systemctl disable --now wings 2>/dev/null || true
systemctl disable --now pteroq 2>/dev/null || true
systemctl disable --now pterodactyl 2>/dev/null || true

echo "[2/8] Menghapus container Pterodactyl..."
if command -v docker >/dev/null 2>&1; then
  while IFS= read -r container; do
    [[ -n "$container" ]] || continue
    docker rm -f "$container" || true
  done < <(
    docker ps -aq --filter "name=pterodactyl-"
  )
fi

echo "[3/8] Mengambil nama database Panel..."
DB_NAME=""
if [[ -f "$PANEL/.env" ]]; then
  DB_NAME="$(
    sed -n 's/^DB_DATABASE=//p' "$PANEL/.env" |
    head -n 1 | tr -d "\"'"
  )"
fi

echo "[4/8] Menghapus database Panel..."
if [[ -n "$DB_NAME" &&
      "$DB_NAME" != "mysql" &&
      "$DB_NAME" != "information_schema" &&
      "$DB_NAME" != "performance_schema" &&
      "$DB_NAME" != "sys" ]]; then

  if command -v mysql >/dev/null 2>&1; then
    echo "Database terdeteksi: $DB_NAME"
    if mysql -u root -e \
      "DROP DATABASE IF EXISTS \`$DB_NAME\`;" 2>/dev/null; then
      echo "Database berhasil dihapus."
    else
      echo "Database belum dihapus."
      echo "Akses root MySQL diperlukan."
      echo "Hapus manual setelah memeriksa nama database."
    fi
  else
    echo "MySQL client tidak tersedia; database dipertahankan."
  fi
else
  echo "Nama database tidak ditemukan atau tidak valid."
fi

echo "[5/8] Menghapus konfigurasi Nginx khusus Panel..."
for f in /etc/nginx/sites-enabled/* /etc/nginx/sites-available/*; do
  [[ -f "$f" ]] || continue
  if grep -qE 'root[[:space:]]+/var/www/pterodactyl|pterodactyl' "$f"; then
    rm -f -- "$f"
    echo "Dihapus: $f"
  fi
done

if command -v nginx >/dev/null 2>&1; then
  nginx -t && systemctl reload nginx || \
    echo "Perhatian: konfigurasi Nginx perlu diperiksa."
fi

echo "[6/8] Menghapus file Panel dan Wings..."
rm -rf -- "$PANEL"
rm -rf -- "$WINGS_CONFIG"
rm -f -- "$WINGS_BIN"

echo "[7/8] Menghapus unit service Wings..."
rm -f /etc/systemd/system/wings.service
rm -f /etc/systemd/system/pteroq.service
rm -f /etc/systemd/system/pterodactyl.service
systemctl daemon-reload
systemctl reset-failed

echo "[8/8] Pemeriksaan akhir..."
for item in \
  "$PANEL" \
  "$WINGS_CONFIG" \
  "$WINGS_BIN" \
  "/etc/systemd/system/wings.service"; do
  if [[ -e "$item" ]]; then
    echo "MASIH ADA: $item"
  else
    echo "BERSIH: $item"
  fi
done

echo
echo "============================================"
echo " PROSES UNINSTALL SELESAI"
echo "============================================"
echo "Panel dan konfigurasi Wings telah dibersihkan."
echo "Periksa status database dan Nginx di atas."
echo "Shared services dan data aplikasi lain dipertahankan."
