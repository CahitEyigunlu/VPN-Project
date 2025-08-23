#!/usr/bin/env bash
set -Eeuo pipefail
APP_DIR="/opt/xboard/Xboard"
ENV="${APP_DIR}/.env"
COMPOSE_MY="${APP_DIR}/docker-compose.mysql.yml"

# Önce olası isimleri sırayla dene
q_list="server_token,server_key,token,panel_server_token"

get_token() {
  docker exec -i xboard-mariadb sh -lc \
    "mysql -N -uxboard -p'rSYxgFbn61rncTv' -D xboard \
     -e \"SELECT value FROM v2_settings WHERE name IN (${q_list//,/\',\'} | sed s/^/\'/; :)\""
}

TOKEN="$(docker exec -i xboard-mariadb sh -lc "mysql -N -uxboard -p'rSYxgFbn61rncTv' -D xboard -e \"
SELECT value FROM v2_settings
WHERE name IN ('server_token','server_key','token','panel_server_token')
ORDER BY FIELD(name,'server_token','server_key','token','panel_server_token')
LIMIT 1;\"")"

if [ -z "$TOKEN" ]; then
  TOKEN="$(openssl rand -hex 64)"
  docker exec -i xboard-mariadb sh -lc "mysql -uxboard -p'rSYxgFbn61rncTv' -D xboard -e \"
INSERT INTO v2_settings (name,value,created_at,updated_at)
VALUES ('server_token','${TOKEN}',NOW(),NOW())
ON DUPLICATE KEY UPDATE value=VALUES(value), updated_at=NOW();\""
  # cache temizliği
  docker compose --env-file "$ENV" -f "$COMPOSE_MY" run --rm -T web php artisan config:clear >/dev/null
  docker compose --env-file "$ENV" -f "$COMPOSE_MY" run --rm -T web php artisan cache:clear  >/dev/null
fi

echo "SERVER_TOKEN: ${TOKEN}"
