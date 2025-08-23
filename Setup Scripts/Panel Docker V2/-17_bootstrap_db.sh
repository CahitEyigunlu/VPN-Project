#!/usr/bin/env bash
set -Eeuo pipefail

XBD_ROOT="/opt/xboard"
APP_DIR="${XBD_ROOT}/Xboard"
COMPOSE_MY="${APP_DIR}/docker-compose.mysql.yml"
ENV_HOST="${APP_DIR}/.env"

ADMIN_EMAIL="${1:-admin@yr5.net}"
ADMIN_PASS="${2:-rSYxgFbn61rncTv}"

log(){ echo -e "[INFO] $*"; }
die(){ echo -e "[ERROR] $*" >&2; exit 1; }
trap 'die "Hata, satır: $LINENO"' ERR

[[ -f "$COMPOSE_MY" ]] || die "$COMPOSE_MY yok"
[[ -f "$ENV_HOST"   ]] || die "$ENV_HOST yok. Önce 12_xboard_mysql_compose.sh"

cd "$APP_DIR"
source "$ENV_HOST"
: "${DB_NAME:?}"; : "${DB_USER:?}"; : "${DB_PASS:?}"

log "MariaDB bağlantı testi..."
docker exec -i xboard-mariadb sh -lc "mysql -u${DB_USER} -p'${DB_PASS}' -e 'SELECT 1' ${DB_NAME} >/dev/null"

# Tablolar var mı?
HAVE_TABLES="$(docker exec -i xboard-mariadb sh -lc \
  "mysql -N -u${DB_USER} -p'${DB_PASS}' -D ${DB_NAME} -e \"SHOW TABLES;\" | wc -l")"

if [[ "$HAVE_TABLES" -gt 0 ]]; then
  log "Veritabanında tablolar mevcut (${HAVE_TABLES}). Import atlandı."
else
  log "SQL şeması aranıyor ve import edilecek..."
  CANDIDATES=( "sql/xboard.sql" "sql/v2board.sql" "sql/install.sql" "sql/database.sql"
               "database/sql/xboard.sql" "database/sql/v2board.sql" "database/install.sql"
               "install.sql" "xboard.sql" "v2board.sql" "database.sql" )
  SQL_PATH=""
  for p in "${CANDIDATES[@]}"; do
    if docker compose --env-file "$ENV_HOST" -f "$COMPOSE_MY" run --rm -T -w /www web sh -lc "[ -f \"$p\" ]"; then
      SQL_PATH="$p"; break
    fi
  done
  if [[ -z "$SQL_PATH" ]]; then
    SQL_PATH="$(docker compose --env-file "$ENV_HOST" -f "$COMPOSE_MY" run --rm -T -w /www web sh -lc \
      'for p in *.sql sql/*.sql database/*.sql database/sql/*.sql storage/*.sql; do [ -f "$p" ] && echo "$p"; done | head -n1' || true)"
  fi
  [[ -n "$SQL_PATH" ]] || die "Hiçbir .sql bulunamadı."
  log "Bulundu: /www/${SQL_PATH} → import ediliyor..."
  docker compose --env-file "$ENV_HOST" -f "$COMPOSE_MY" run --rm -T -w /www web sh -lc "cat \"$SQL_PATH\"" \
   | docker exec -i xboard-mariadb sh -lc "mysql -u${DB_USER} -p'${DB_PASS}' ${DB_NAME}"
  log "Şema importu tamam."
fi

log "Laravel optimize/temizlik..."
docker compose --env-file "$ENV_HOST" -f "$COMPOSE_MY" run --rm -T -w /www web php artisan optimize:clear || true
docker compose --env-file "$ENV_HOST" -f "$COMPOSE_MY" run --rm -T -w /www web php artisan config:clear   || true
docker compose --env-file "$ENV_HOST" -f "$COMPOSE_MY" run --rm -T -w /www web php artisan cache:clear    || true

log "Admin oluştur (yeni mantık)..."
"$(dirname "$0")/16_make_admin.sh" "$ADMIN_EMAIL" "$ADMIN_PASS"

log "Servisler çalışıyor..."
docker compose --env-file "$ENV_HOST" -f "$COMPOSE_MY" up -d web horizon scheduler

echo
echo "=== Özet ==="
docker ps --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}" | sed 's/^/  /'
echo
echo "Panel (lokal):  http://127.0.0.1:${PANEL_PORT}"
echo "Admin: ${ADMIN_EMAIL} / ${ADMIN_PASS}"
