#!/usr/bin/env bash
set -Eeuo pipefail

XBD_ROOT="/opt/xboard"
APP_DIR="${XBD_ROOT}/Xboard"
COMPOSE_MY="${APP_DIR}/docker-compose.mysql.yml"
ENV_HOST="${APP_DIR}/.env"

DB_NAME="xboard"
DB_USER="xboard"
DB_PASS="rSYxgFbn61rncTv"
DB_ROOT_PASS="rSYxgFbn61rncTv"
PANEL_PORT="7001"

log(){ echo -e "[INFO] $*"; }
die(){ echo -e "[ERROR] $*" >&2; exit 1; }
trap 'die "Hata, satır: $LINENO"' ERR
[[ $EUID -eq 0 ]] || die "root olarak çalıştırınız"

[[ -d "$APP_DIR" ]] || die "$APP_DIR yok. Önce 10_xboard_setup.sh çalıştırın."
cd "$APP_DIR"

# Upstream compose'ı devre dışı bırak (sqlite/host-network karışmasın)
[[ -f compose.yaml ]] && { mv -f compose.yaml compose.upstream.yaml; log "compose.yaml -> compose.upstream.yaml"; }

# Eski konteynerleri temizle (varsa)
for n in xboard-web-1 xboard-horizon-1 xboard-scheduler-1 xboard-redis-1; do
  docker rm -f "$n" >/dev/null 2>&1 || true
done

# Host .env (compose değişkenleri) – kalıcı
mkdir -p "$APP_DIR"
touch "$ENV_HOST"

ensure_kv(){ grep -q "^$1=" "$ENV_HOST" 2>/dev/null || echo "$1=$2" >> "$ENV_HOST"; }

ensure_kv "DB_NAME"       "$DB_NAME"
ensure_kv "DB_USER"       "$DB_USER"
ensure_kv "DB_PASS"       "$DB_PASS"
ensure_kv "DB_ROOT_PASS"  "$DB_ROOT_PASS"
ensure_kv "PANEL_PORT"    "$PANEL_PORT"

# APP_KEY yoksa üret (Laravel format: base64:xxxxx)
if ! grep -q "^APP_KEY=" "$ENV_HOST" 2>/dev/null; then
  KEY="base64:$(openssl rand -base64 32 | tr -d '\n')"
  echo "APP_KEY=${KEY}" >> "$ENV_HOST"
  log "APP_KEY üretildi ve $ENV_HOST içine yazıldı."
fi

# MySQL'li compose (bind mount YOK; imaj içindeki /www kullanılıyor)
cat > "$COMPOSE_MY" <<'YAML'
services:
  web:
    image: ghcr.io/cedar2025/xboard:latest
    container_name: xboard-web
    working_dir: /www
    environment:
      - docker=true
      - OCTANE_HTTPS=false
      - APP_ENV=production
      - APP_KEY=${APP_KEY}
      - DB_CONNECTION=mysql
      - DB_HOST=mariadb
      - DB_PORT=3306
      - DB_DATABASE=${DB_NAME}
      - DB_USERNAME=${DB_USER}
      - DB_PASSWORD=${DB_PASS}
      - CACHE_DRIVER=redis
      - SESSION_DRIVER=redis
      - QUEUE_CONNECTION=redis
      - REDIS_HOST=redis
      - REDIS_PASSWORD=null
      - REDIS_PORT=6379
    depends_on:
      - mariadb
      - redis
    ports:
      - "127.0.0.1:${PANEL_PORT}:7001"
    command: php artisan octane:start --port=7001 --host=0.0.0.0
    restart: unless-stopped

  horizon:
    image: ghcr.io/cedar2025/xboard:latest
    container_name: xboard-horizon
    working_dir: /www
    environment:
      - docker=true
      - APP_ENV=production
      - APP_KEY=${APP_KEY}
      - DB_CONNECTION=mysql
      - DB_HOST=mariadb
      - DB_PORT=3306
      - DB_DATABASE=${DB_NAME}
      - DB_USERNAME=${DB_USER}
      - DB_PASSWORD=${DB_PASS}
      - REDIS_HOST=redis
      - REDIS_PASSWORD=null
      - REDIS_PORT=6379
    command: php artisan horizon
    depends_on:
      - mariadb
      - redis
    restart: on-failure

  scheduler:
    image: ghcr.io/cedar2025/xboard:latest
    container_name: xboard-scheduler
    working_dir: /www
    environment:
      - docker=true
      - APP_ENV=production
      - APP_KEY=${APP_KEY}
      - DB_CONNECTION=mysql
      - DB_HOST=mariadb
      - DB_PORT=3306
      - DB_DATABASE=${DB_NAME}
      - DB_USERNAME=${DB_USER}
      - DB_PASSWORD=${DB_PASS}
      - REDIS_HOST=redis
      - REDIS_PASSWORD=null
      - REDIS_PORT=6379
    command: php artisan schedule:work
    depends_on:
      - mariadb
      - redis
    restart: on-failure

  mariadb:
    image: mariadb:10.11
    container_name: xboard-mariadb
    environment:
      - MYSQL_DATABASE=${DB_NAME}
      - MYSQL_USER=${DB_USER}
      - MYSQL_PASSWORD=${DB_PASS}
      - MYSQL_ROOT_PASSWORD=${DB_ROOT_PASS}
    healthcheck:
      test: ["CMD-SHELL", "mariadb-admin ping -uroot -p${DB_ROOT_PASS} --silent"]
      interval: 5s
      timeout: 3s
      retries: 30
    volumes:
      - db_data:/var/lib/mysql
    restart: unless-stopped

  redis:
    image: redis:7
    container_name: xboard-redis
    command: ["redis-server", "--save", "", "--appendonly", "no"]
    restart: unless-stopped

volumes:
  db_data:
YAML

log "Görüntüler çekiliyor..."
docker compose --env-file "$ENV_HOST" -f "$COMPOSE_MY" pull

log "MariaDB ve Redis başlatılıyor..."
docker compose --env-file "$ENV_HOST" -f "$COMPOSE_MY" up -d mariadb redis

log "MariaDB sağlığını bekliyorum..."
for i in {1..60}; do
  if docker inspect xboard-mariadb --format '{{json .State.Health.Status}}' 2>/dev/null | grep -q healthy; then
    log "MariaDB healthy."
    break
  fi
  sleep 2
done

log "Sanity: artisan mevcut mu?"
docker compose --env-file "$ENV_HOST" -f "$COMPOSE_MY" run --rm -w /www web sh -lc 'ls -l artisan || true'

log "Hazır. Şimdi 14_xboard_noninteractive_install.sh çalıştırın."
