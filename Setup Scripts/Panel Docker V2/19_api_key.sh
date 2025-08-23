#!/usr/bin/env bash
set -Eeuo pipefail
APP_DIR="/opt/xboard/Xboard"
ENV="${APP_DIR}/.env"
COMPOSE_MY="${APP_DIR}/docker-compose.mysql.yml"

get_key(){
  docker exec -i xboard-mariadb sh -lc "mysql -N -uxboard -p'rSYxgFbn61rncTv' -D xboard -e \"SELECT value FROM v2_settings WHERE name IN ('api_key','panel_api_key') LIMIT 1;\""
}

KEY="$(get_key || true)"
if [ -z "$KEY" ]; then
  KEY="$(openssl rand -hex 32)"
  docker exec -i xboard-mariadb sh -lc "mysql -uxboard -p'rSYxgFbn61rncTv' -D xboard -e \"
INSERT INTO v2_settings (name,value,created_at,updated_at)
VALUES ('api_key','${KEY}',NOW(),NOW())
ON DUPLICATE KEY UPDATE value=VALUES(value), updated_at=NOW();\""
  # cache clear
  docker compose --env-file "$ENV" -f "$COMPOSE_MY" run --rm -T web php artisan config:clear >/dev/null
  docker compose --env-file "$ENV" -f "$COMPOSE_MY" run --rm -T web php artisan cache:clear  >/dev/null
fi

echo "API Key: ${KEY}"
