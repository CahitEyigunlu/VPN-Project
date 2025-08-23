#!/usr/bin/env bash
set -Eeuo pipefail
XBD_ROOT="/opt/xboard"
cd "$XBD_ROOT/Xboard" || { echo "[ERROR] $XBD_ROOT/Xboard yok"; exit 1; }

# .env'den değişkenleri al
source .env

log(){ echo -e "[INFO] $*"; }
die(){ echo -e "[ERROR] $*" >&2; exit 1; }
trap 'die "Hata, satır: $LINENO"' ERR

# Install (MariaDB + Redis kullanarak, SQLite devre dışı)
# Not: Xboard installer DB/Redis bilgilerini ENV üzerinden okuyabiliyor (güncel kurulum rehberleri).
INSTALL_LOG="${XBD_ROOT}/install.log"
rm -f "$INSTALL_LOG"

ENV_ARGS=( 
  -e ENABLE_SQLITE=false
  -e ENABLE_REDIS=true
  -e DB_HOST=mariadb
  -e DB_PORT=3306
  -e DB_DATABASE="${DB_NAME}"
  -e DB_USERNAME="${DB_USER}"
  -e DB_PASSWORD="${DB_PASS}"
  -e REDIS_HOST=redis
  -e ADMIN_ACCOUNT="${ADMIN_EMAIL}"
)

log "xboard:install çalıştırılıyor (çıktı $INSTALL_LOG içine kaydedilecek)..."
set +e
docker compose run -it --rm "${ENV_ARGS[@]}" web php artisan xboard:install | tee "$INSTALL_LOG"
RC=$?
if [[ $RC -ne 0 ]]; then
  echo "[WARN] web servisi adı uymazsa xboard adıyla tekrar dene..."
  docker compose run -it --rm "${ENV_ARGS[@]}" xboard php artisan xboard:install | tee -a "$INSTALL_LOG"
fi
set -e

log "Uygulama servisleri yükseltiliyor..."
docker compose up -d

echo
echo "==========================================="
echo "Kurulum tamam gibi. Aşağıdaki bilgileri kontrol edin:"
echo "- Panel (lokal):   http://127.0.0.1:${PANEL_PORT}"
echo "- Installer çıktısı: ${INSTALL_LOG}"
echo "  (Admin e-posta ve rastgele üretilen şifre ile admin path burada yazıyor)"
echo "==========================================="
