
#!/usr/bin/env bash
set -Eeuo pipefail
log() { echo -e "[PROMTAIL][$(date +'%F %T')] $*"; }
die() { echo "[PROMTAIL][ERROR] $*" >&2; exit 1; }
[ "$(id -u)" -eq 0 ] || die "Run as root."
: "${LOKI_URL:?LOKI_URL must be set, e.g. http://178.20.231.209:3100}"

VERSION="${PROMTAIL_VERSION:-2.9.8}"
OS="linux"; ARCH="amd64"
URL="https://github.com/grafana/loki/releases/download/v${VERSION}/promtail-${OS}-${ARCH}.zip"

if [ -x /usr/local/bin/promtail ]; then
  log "promtail already installed."
else
  apt-get update -y || true
  apt-get install -y unzip || die "unzip install failed"
  TMP=$(mktemp -d)
  cd "$TMP"
  curl -fSL "${URL}" -o promtail.zip || die "download promtail failed"
  unzip promtail.zip || die "unzip promtail failed"
  install -m 755 "promtail-${OS}-${ARCH}" /usr/local/bin/promtail
  cd / && rm -rf "$TMP"
fi

install -d -m 755 /etc/promtail
CONF="/etc/promtail/config.yml"
cat > "${CONF}" <<EOF
server:
  http_listen_port: 9080
positions:
  filename: /var/lib/promtail/positions.yaml
clients:
  - url: ${LOKI_URL}/loki/api/v1/push
scrape_configs:
  - job_name: ulogd_json
    static_configs:
      - targets: [localhost]
        labels:
          job: ulogd_json
          __path__: /var/log/ulogd_ct.json
  - job_name: syslog
    static_configs:
      - targets: [localhost]
        labels:
          job: varlogs
          __path__: /var/log/*.log
EOF

install -d -m 755 /var/lib/promtail

SERVICE="/etc/systemd/system/promtail.service"
cat > "${SERVICE}" <<'EOF'
[Unit]
Description=Promtail service
After=network-online.target
Wants=network-online.target
[Service]
Type=simple
ExecStart=/usr/local/bin/promtail --config.file=/etc/promtail/config.yml
Restart=always
RestartSec=5
[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable --now promtail || die "promtail enable/start failed"
sleep 2
curl -fsSL "${LOKI_URL}/ready" >/dev/null 2>&1 || echo "[PROMTAIL][WARN] Loki /ready not reachable now."
log "promtail ready."
