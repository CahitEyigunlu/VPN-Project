#!/usr/bin/env bash
set -Eeuo pipefail

XBD_ROOT="/opt/xboard"
APP_DIR="${XBD_ROOT}/Xboard"
COMPOSE_MY="${APP_DIR}/docker-compose.mysql.yml"
ENV_HOST="${APP_DIR}/.env"

log(){ echo -e "[INFO] $*"; }
die(){ echo -e "[ERROR] $*" >&2; exit 1; }
trap 'die "Hata, satır: $LINENO"' ERR
[[ $EUID -eq 0 ]] || die "root olarak çalıştırınız"
[[ -f "$COMPOSE_MY" ]] || die "$COMPOSE_MY yok"
[[ -f "$ENV_HOST"   ]] || die "$ENV_HOST yok. Önce 12_xboard_mysql_compose.sh"

cd "$APP_DIR"
source "$ENV_HOST"
: "${DB_NAME:?}"; : "${DB_USER:?}"; : "${DB_PASS:?}"; : "${PANEL_PORT:?}"; : "${APP_KEY:?}"

# Her ihtimale karşı "run" ile açık kalmış geçici web konteynerlerini kapat
docker ps -aq --filter "name=xboard-web" | xargs -r docker rm -f

log "mariadb/redis ayakta tutuluyor..."
docker compose --env-file "$ENV_HOST" -f "$COMPOSE_MY" up -d mariadb redis

log "Redis ön testi..."
docker compose --env-file "$ENV_HOST" -f "$COMPOSE_MY" run --rm -w /www web \
  php -r '$h=getenv("REDIS_HOST")?: "redis"; $p=(int)(getenv("REDIS_PORT")?:6379);
          try{$r=new Redis(); $r->connect($h,$p,2); echo "OK\n";}catch(Throwable $e){fwrite(STDERR,"FAIL: ".$e->getMessage()."\n"); exit(1);}'

log "Migrasyonlar (force)..."
docker compose --env-file "$ENV_HOST" -f "$COMPOSE_MY" run --rm -w /www web php artisan migrate --force || true

log "Cache temizliği..."
docker compose --env-file "$ENV_HOST" -f "$COMPOSE_MY" run --rm -w /www web php artisan optimize:clear || true
docker compose --env-file "$ENV_HOST" -f "$COMPOSE_MY" run --rm -w /www web php artisan config:clear   || true
docker compose --env-file "$ENV_HOST" -f "$COMPOSE_MY" run --rm -w /www web php artisan cache:clear    || true

log "Uygulama servisleri (web/horizon/scheduler) başlatılıyor..."
docker compose --env-file "$ENV_HOST" -f "$COMPOSE_MY" up -d web horizon scheduler

echo
echo "=== Durum ==="
docker ps --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}" | sed 's/^/  /'
echo
echo "Panel (lokal):  http://127.0.0.1:${PANEL_PORT}"
echo "Domain (varsa): https://panel.yr5.net"
