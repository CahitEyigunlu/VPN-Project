#!/usr/bin/env bash
set -Eeuo pipefail
PANEL_DOMAIN="${1:-panel.yr5.net}"
ADMIN_PATH="${2:-admin}"

APP_DIR="/opt/xboard/Xboard"
ENV="${APP_DIR}/.env"
COMPOSE_MY="${APP_DIR}/docker-compose.mysql.yml"

log(){ echo -e "[INFO] $*"; }
die(){ echo -e "[ERROR] $*" >&2; exit 1; }
trap 'die "Hata, satır: $LINENO"' ERR

[[ -f "$ENV" && -f "$COMPOSE_MY" ]] || die "Xboard compose/.env bulunamadı"

# 1) DB'de admin_path upsert
log "DB: admin_path='${ADMIN_PATH}' olarak ayarlanıyor..."
docker exec -i xboard-mariadb sh -lc "mysql -uxboard -p'rSYxgFbn61rncTv' -D xboard -e \"
UPDATE v2_settings SET value='${ADMIN_PATH}' WHERE name='admin_path';
INSERT INTO v2_settings (name,value,created_at,updated_at)
SELECT 'admin_path','${ADMIN_PATH}',NOW(),NOW() FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM v2_settings WHERE name='admin_path');\""

# 2) .env içinde APP_URL sabitle
log "ENV: APP_URL=https://${PANEL_DOMAIN}"
grep -q '^APP_URL=' "$ENV" && sed -i "s#^APP_URL=.*#APP_URL=https://${PANEL_DOMAIN}#g" "$ENV" \
  || echo "APP_URL=https://${PANEL_DOMAIN}" >> "$ENV"

# 3) Cache temizliği ve web restart
log "Laravel cache temizleniyor..."
docker compose --env-file "$ENV" -f "$COMPOSE_MY" run --rm -T web php artisan optimize:clear
log "Web konteyner yeniden başlatılıyor..."
docker compose --env-file "$ENV" -f "$COMPOSE_MY" up -d web

echo
echo "=> Yönetim URL'i: https://${PANEL_DOMAIN}/${ADMIN_PATH}"