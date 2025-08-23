#!/usr/bin/env bash
set -Eeuo pipefail

# 02_nginx.sh
# Nginx + Certbot (Let's Encrypt) reverse proxy for Portainer
# - Portainer: https://portainer.yr5.net  -> proxy http://127.0.0.1:9000
# - prom.yr5.net/traefik -> bilgi sayfası (Traefik kaldırıldı)
# - UFW: 80/443 açılır (aktifse)
# - Certbot: ilk kurulumda SSL almaya çalışır; RATE LIMIT veya hata olursa kuruluma devam eder
#            ve "certbot-initial-issue.timer" ile belirli aralıklarla otomatik dener.
# - Yenileme: certbot.timer + deploy hook ile otomatik; yenileme sonrası Nginx reload.

ENV_FILE="/opt/stack/.env"
ACME_EMAIL_DEFAULT="admin@yr5.net"
PORTAINER_DOMAIN_DEFAULT="portainer.yr5.net"
PROM_DOMAIN_DEFAULT="prom.yr5.net"

# Retry mekanizması (ilk alma başarısızsa)
RETRY_SCRIPT="/usr/local/sbin/certbot_initial_issue.sh"
RETRY_SVC="/etc/systemd/system/certbot-initial-issue.service"
RETRY_TMR="/etc/systemd/system/certbot-initial-issue.timer"

log()  { echo -e "[INFO] $*"; }
warn() { echo -e "[WARN] $*"; }
die()  { echo -e "[ERROR] $*" >&2; exit 1; }

require_root(){ [[ "$(id -u)" -eq 0 ]] || die "Run as root: sudo bash $0"; }

ensure_env_key() {
  local key="$1" defval="$2"
  if grep -q "^${key}=" "$ENV_FILE" 2>/dev/null; then
    return
  fi
  echo "${key}=${defval}" >> "$ENV_FILE"
}

issue_cert() {
  # $1: domain
  local d="$1"
  local staging_flag=""
  [[ "${LE_STAGING}" == "1" ]] && staging_flag="--test-cert"

  log "Requesting/ensuring Let's Encrypt certificate for: ${d}"
  set +e
  local out tmp rc
  tmp="$(mktemp)"
  certbot --nginx -d "${d}" \
    --non-interactive --agree-tos -m "${ACME_EMAIL}" \
    --redirect --keep-until-expiring ${staging_flag} \
    2>&1 | tee "$tmp"
  rc=${PIPESTATUS[0]}
  set -e

  if [[ $rc -ne 0 ]]; then
    # Sık görülen oran limiti / diğer hatalarda kurulum devam etsin.
    if grep -qiE 'rate.?limit|too many certificates|429' "$tmp"; then
      warn "Rate limit/429 for ${d}. A timed retry will be scheduled. Continuing..."
      schedule_retry "rate-limit"
    else
      warn "Certbot failed for ${d}. A timed retry will be scheduled. Continuing..."
      schedule_retry "generic-failure"
    fi
  else
    log "Certificate OK for ${d}"
  fi
  rm -f "$tmp"
}

schedule_retry() {
  # Kuruluysa yeniden yaratmaya gerek yok; sadece etkinleştir.
  if [[ ! -x "$RETRY_SCRIPT" ]]; then
    cat > "$RETRY_SCRIPT" <<'SH'
#!/usr/bin/env bash
set -Eeuo pipefail
ENV_FILE="/opt/stack/.env"
# shellcheck disable=SC1090
[[ -f "$ENV_FILE" ]] && source "$ENV_FILE"

: "${ACME_EMAIL:=admin@yr5.net}"
: "${PORTAINER_DOMAIN:=portainer.yr5.net}"
: "${PROM_DOMAIN:=prom.yr5.net}"
: "${LE_STAGING:=0}"

staging_flag=""
[[ "$LE_STAGING" == "1" ]] && staging_flag="--test-cert"

log(){ echo -e "[certbot-initial] $*"; }

# 1) Portainer domain
set +e
certbot --nginx -d "${PORTAINER_DOMAIN}" --non-interactive --agree-tos -m "${ACME_EMAIL}" \
  --redirect --keep-until-expiring ${staging_flag}
rc1=$?
# 2) prom domain
certbot --nginx -d "${PROM_DOMAIN}" --non-interactive --agree-tos -m "${ACME_EMAIL}" \
  --redirect --keep-until-expiring ${staging_flag}
rc2=$?
set -e

# Başarılı olursa Nginx reload (deploy hook da yapar ama hemen görmek için)
systemctl reload nginx || true

# Her iki alan da başarıyla canlı sertifika aldıysa timer'ı durdur.
if [[ $rc1 -eq 0 && $rc2 -eq 0 ]]; then
  log "Both certificates present. Stopping & disabling timer."
  systemctl stop certbot-initial-issue.timer || true
  systemctl disable certbot-initial-issue.timer || true
fi
SH
    chmod +x "$RETRY_SCRIPT"
  fi

  if [[ ! -f "$RETRY_SVC" ]]; then
    cat > "$RETRY_SVC" <<SERVICE
[Unit]
Description=Initial Let's Encrypt certificate issuance (retry)
Wants=network-online.target
After=network-online.target

[Service]
Type=oneshot
ExecStart=$RETRY_SCRIPT
Nice=10
IOSchedulingClass=best-effort
LimitNOFILE=8192
SERVICE
  fi

  if [[ ! -f "$RETRY_TMR" ]]; then
    cat > "$RETRY_TMR" <<TIMER
[Unit]
Description=Retry Let's Encrypt issuance until successful

[Timer]
OnBootSec=5min
OnUnitActiveSec=1h
Unit=$(basename "$RETRY_SVC")

[Install]
WantedBy=timers.target
TIMER
  fi

  systemctl daemon-reload
  systemctl enable --now "$(basename "$RETRY_TMR")"
  log "Scheduled retry timer: $(basename "$RETRY_TMR") (every 1h; stops automatically after success)"
}

install_certbot_reload_hook() {
  install -d /etc/letsencrypt/renewal-hooks/deploy
  cat > /etc/letsencrypt/renewal-hooks/deploy/reload-nginx.sh <<'HOOK'
#!/usr/bin/env bash
set -Eeuo pipefail
systemctl reload nginx
HOOK
  chmod +x /etc/letsencrypt/renewal-hooks/deploy/reload-nginx.sh
}

main() {
  require_root

  # Traefik varsa temizle (artık Nginx kullanıyoruz)
  if docker ps -a --format '{{.Names}}' | grep -qw traefik; then
    log "Removing old 'traefik' container..."
    docker rm -f traefik >/dev/null 2>&1 || true
  fi

  # .env
  mkdir -p /opt/stack
  [[ -f "$ENV_FILE" ]] || touch "$ENV_FILE"
  ensure_env_key "ACME_EMAIL"       "$ACME_EMAIL_DEFAULT"
  ensure_env_key "PORTAINER_DOMAIN" "$PORTAINER_DOMAIN_DEFAULT"
  ensure_env_key "PROM_DOMAIN"      "$PROM_DOMAIN_DEFAULT"
  ensure_env_key "LE_STAGING"       "0"

  # shellcheck disable=SC1090
  source "$ENV_FILE"
  : "${ACME_EMAIL:=$ACME_EMAIL_DEFAULT}"
  : "${PORTAINER_DOMAIN:=$PORTAINER_DOMAIN_DEFAULT}"
  : "${PROM_DOMAIN:=$PROM_DOMAIN_DEFAULT}"
  : "${LE_STAGING:=0}"

  # Paketler
  log "Installing nginx + certbot (+nginx plugin) ..."
  apt-get update -y
  apt-get install -y nginx certbot python3-certbot-nginx

  # UFW (varsa ve aktifse) 80/443 aç
  if command -v ufw >/dev/null 2>&1; then
    if ufw status 2>/dev/null | grep -q "Status: active"; then
      ufw allow 80/tcp  >/dev/null || true
      ufw allow 443/tcp >/dev/null || true
      log "UFW: allowed 80/tcp and 443/tcp"
    fi
  fi

  # Nginx proxy snippet (WebSocket + headers)
  install -d /etc/nginx/snippets
  cat > /etc/nginx/snippets/proxy_portainer.conf <<'NGX'
proxy_set_header Host              $host;
proxy_set_header X-Real-IP         $remote_addr;
proxy_set_header X-Forwarded-For   $proxy_add_x_forwarded_for;
proxy_set_header X-Forwarded-Proto $scheme;
proxy_http_version 1.1;
proxy_set_header Upgrade           $http_upgrade;
proxy_set_header Connection        "upgrade";
proxy_read_timeout                 3600s;
proxy_send_timeout                 3600s;
NGX

  # Portainer site (HTTP - Certbot sonrasında HTTPS + redirect eklenecek)
  cat > /etc/nginx/sites-available/portainer.conf <<NGX
server {
    listen 80;
    listen [::]:80;
    server_name ${PORTAINER_DOMAIN};

    location / {
        proxy_pass http://127.0.0.1:9000;
        include snippets/proxy_portainer.conf;
    }
}
NGX

  # prom.yr5.net -> /traefik bilgilendirme
  cat > /etc/nginx/sites-available/prom.conf <<NGX
server {
    listen 80;
    listen [::]:80;
    server_name ${PROM_DOMAIN};

    location = /traefik { return 301 https://\$host/traefik/; }

    location /traefik/ {
      default_type text/plain;
      return 200 "Traefik is not used on this host.\nUse Portainer: https://${PORTAINER_DOMAIN}\n";
    }
}
NGX

  # default site'ı kapat, yenilerini etkinleştir
  rm -f /etc/nginx/sites-enabled/default || true
  ln -sf /etc/nginx/sites-available/portainer.conf /etc/nginx/sites-enabled/portainer.conf
  ln -sf /etc/nginx/sites-available/prom.conf      /etc/nginx/sites-enabled/prom.conf

  # Nginx test + enable + reload
  nginx -t
  systemctl enable --now nginx
  systemctl reload nginx
  log "Nginx config is live (HTTP)."

  # Yenileme sonrası reload hook
  install_certbot_reload_hook

  # İlk sertifika denemeleri (başarısız olursa kurulum DURMAZ, timer planlanır)
  log "Requesting/ensuring Let's Encrypt certs (idempotent; will continue on failure)..."
  issue_cert "${PORTAINER_DOMAIN}"
  issue_cert "${PROM_DOMAIN}"

  # Bilgi
  log "Certbot timers:"
  systemctl list-timers | grep -E 'certbot|snap\.certbot' || true
  if systemctl is-enabled certbot-initial-issue.timer >/dev/null 2>&1; then
    log "Retry timer active: certbot-initial-issue.timer (1h). It stops automatically after success."
  fi

  log "Done. Visit: https://${PORTAINER_DOMAIN}  and  https://${PROM_DOMAIN}/traefik/"
}

main "$@"
