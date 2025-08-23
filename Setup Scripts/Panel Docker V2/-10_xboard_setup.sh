#!/usr/bin/env bash
set -Eeuo pipefail

# Xboard (V2Board türevi) panel Docker kurulum hazırlığı
# - Kaynak: https://github.com/cedar2025/Xboard (Docker Compose ile kurulum) 
# - Varsayılan: MariaDB + Redis
# - Admin e-posta: admin@yr5.net (şifre install çıktısında üretilecek)
# Not: Xboard/V2Board ekosistemi MySQL/MariaDB veya SQLite kullanır; PostgreSQL destekli bir panel değildir.

XBD_ROOT="/opt/xboard"
REPO="https://github.com/cedar2025/Xboard"
BRANCH="compose"     # resmi hızlı başlangıçta geçen dal  :contentReference[oaicite:1]{index=1}
ADMIN_EMAIL="admin@yr5.net"
DB_NAME="xboard"
DB_USER="xboard"
DB_PASS="rSYxgFbn61rncTv"   # kullanıcı isteği
DB_ROOT_PASS="rSYxgFbn61rncTv"
PANEL_PORT="7001"

log(){ echo -e "[INFO] $*"; }
die(){ echo -e "[ERROR] $*" >&2; exit 1; }
trap 'die "Hata, satır: $LINENO"' ERR

[[ $EUID -eq 0 ]] || die "root olarak çalıştırınız (sudo bash $0)."

apt-get update -y >/dev/null
apt-get install -y git >/dev/null

mkdir -p "$XBD_ROOT"
cd "$XBD_ROOT"

if [[ ! -d Xboard ]]; then
  log "Xboard klonlanıyor (branch: $BRANCH)..."
  if ! git clone -b "$BRANCH" --depth 1 "$REPO" Xboard 2>/dev/null; then
    log "compose dalı bulunamadı; master çekiliyor..."
    git clone --depth 1 "$REPO" Xboard
  fi
else
  log "Xboard dizini var; güncelleniyor..."
  (cd Xboard && git fetch --depth 1 && git pull --rebase)
fi

cd "$XBD_ROOT/Xboard"

# compose dosyası yoksa örnekten üret
if [[ ! -f docker-compose.yml && -f compose.sample.yaml ]]; then
  cp compose.sample.yaml docker-compose.yml
fi

# docker-compose.yml yoksa minimal bir compose oluştur (yedek plan)
if [[ ! -f docker-compose.yml ]]; then
  log "compose.sample.yaml bulunamadı; minimal docker-compose.yml yazılıyor."
  cat > docker-compose.yml <<'YAML'
services:
  web:
    build: .
    container_name: xboard-web
    volumes:
      - ./:/www/
    environment:
      - docker=true
    depends_on:
      - mariadb
      - redis
    ports:
      - "7001:7001"
    restart: unless-stopped

  horizon:
    build: .
    container_name: xboard-horizon
    volumes:
      - ./:/www/
    command: php artisan horizon
    depends_on:
      - mariadb
      - redis
    restart: on-failure

  scheduler:
    build: .
    container_name: xboard-scheduler
    volumes:
      - ./:/www/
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
fi

# compose .env
cat > .env <<EOF
# Xboard docker-compose ortam değişkenleri
DB_NAME=${DB_NAME}
DB_USER=${DB_USER}
DB_PASS=${DB_PASS}
DB_ROOT_PASS=${DB_ROOT_PASS}
PANEL_PORT=${PANEL_PORT}
ADMIN_EMAIL=${ADMIN_EMAIL}
EOF

log "MariaDB ve Redis başlatılıyor..."
docker compose pull
docker compose up -d mariadb redis

echo "[OK ] Hazır. Kurulum için 11_xboard_install.sh çalıştırın."
