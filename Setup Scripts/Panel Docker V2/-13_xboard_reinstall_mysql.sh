#!/usr/bin/env bash
set -Eeuo pipefail

XBD_ROOT="/opt/xboard"
APP_DIR="${XBD_ROOT}/Xboard"
COMPOSE_MY="${APP_DIR}/docker-compose.mysql.yml"

log(){ echo -e "[INFO] $*"; }
die(){ echo -e "[ERROR] $*" >&2; exit 1; }
trap 'die "Hata, satır: $LINENO"' ERR
[[ $EUID -eq 0 ]] || die "root olarak çalıştırınız"
cd "$APP_DIR" || die "$APP_DIR yok"

# Env
source .env
: "${DB_NAME:?}"; : "${DB_USER:?}"; : "${DB_PASS:?}"

# Eski SQLite dosyası varsa kaldır
rm -f storage/database/database.sqlite || true

# Installer (MySQL) — imaj içi kod; çalışma dizini /www
log "xboard:install (MySQL) çalıştırılıyor..."
docker compose -f "$COMPOSE_MY" run --rm -w /www \
  -e ENABLE_SQLITE=false \
  -e ENABLE_REDIS=true \
  -e DB_HOST=mariadb \
  -e DB_PORT=3306 \
  -e DB_DATABASE="${DB_NAME}" \
  -e DB_USERNAME="${DB_USER}" \
  -e DB_PASSWORD="${DB_PASS}" \
  -e REDIS_HOST=redis \
  -e ADMIN_ACCOUNT=admin@yr5.net \
  web php artisan xboard:install

# Migrasyonları zorla (plugin tabloları dahil)
log "php artisan migrate --force"
docker compose -f "$COMPOSE_MY" run --rm -w /www web php artisan migrate --force

# Cache temizliği
log "php artisan optimize:clear"
docker compose -f "$COMPOSE_MY" run --rm -w /www web php artisan optimize:clear

# Servisleri ayağa kaldır
log "Servisler yükseltiliyor..."
docker compose -f "$COMPOSE_MY" up -d

echo
echo "==========================================="
echo "Bitti. Panel local: http://127.0.0.1:${PANEL_PORT}"
echo "Domain (varsa Nginx): https://panel.yr5.net"
echo "Artık 'no such table: v2_plugins' ve 'artisan not found' olmamalı."
echo "==========================================="
