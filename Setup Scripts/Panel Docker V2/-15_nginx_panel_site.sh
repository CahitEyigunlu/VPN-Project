#!/usr/bin/env bash
set -Eeuo pipefail
DOMAIN="${1:-}"
PANEL_UPSTREAM="http://127.0.0.1:7001"
EMAIL="admin@yr5.net"

[[ -n "$DOMAIN" ]] || { echo "Kullanım: $0 panel.domain.tld"; exit 1; }
[[ $EUID -eq 0 ]] || { echo "root olarak çalıştırın"; exit 1; }

site_conf="/etc/nginx/sites-available/${DOMAIN}.conf"
timer_unit="/etc/systemd/system/certbot-issue-${DOMAIN}.timer"
svc_unit="/etc/systemd/system/certbot-issue-${DOMAIN}.service"

echo "[INFO] Nginx site yazılıyor: $site_conf"
cat > "$site_conf" <<EOF
server {
  listen 80;
  server_name ${DOMAIN};
  location / {
    proxy_set_header Host \$host;
    proxy_set_header X-Real-IP \$remote_addr;
    proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto \$scheme;
    proxy_pass ${PANEL_UPSTREAM};
  }
}
EOF

ln -sf "$site_conf" "/etc/nginx/sites-enabled/${DOMAIN}.conf"
nginx -t && systemctl reload nginx
echo "[INFO] Nginx HTTP reverse-proxy aktif."

echo "[INFO] Let's Encrypt sertifika isteniyor (idempotent)..."
set +e
certbot --nginx -n --agree-tos -m "$EMAIL" -d "$DOMAIN"
RC=$?
set -e

if [[ $RC -ne 0 ]]; then
  echo "[WARN] Sertifika alınamadı (muhtemel 429 rate limit). Saatlik tekrar deneme zamanlayıcısı ayarlanıyor..."
  cat > "$svc_unit" <<EOS
[Unit]
Description=Initial LE issue for ${DOMAIN}

[Service]
Type=oneshot
ExecStart=/usr/bin/certbot --nginx -n --agree-tos -m ${EMAIL} -d ${DOMAIN}
EOS

  cat > "$timer_unit" <<EOS
[Unit]
Description=Retry LE issue hourly for ${DOMAIN}

[Timer]
OnUnitActiveSec=1h
Unit=certbot-issue-${DOMAIN}.service

[Install]
WantedBy=timers.target
EOS

  systemctl daemon-reload
  systemctl enable --now "certbot-issue-${DOMAIN}.timer"
  systemctl list-timers | grep "certbot-issue-${DOMAIN}.timer" || true
  echo "[INFO] Timer aktif. Sertifika alındığında otomatik durdurabilirsiniz: systemctl disable --now certbot-issue-${DOMAIN}.timer"
else
  echo "[OK ] Sertifika alındı. HTTPS hazır: https://${DOMAIN}"
fi
