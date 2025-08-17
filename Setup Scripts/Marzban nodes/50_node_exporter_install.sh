
#!/usr/bin/env bash
set -Eeuo pipefail
log() { echo -e "[NODEEXP][$(date +'%F %T')] $*"; }
die() { echo "[NODEEXP][ERROR] $*" >&2; exit 1; }
[ "$(id -u)" -eq 0 ] || die "Run as root."

VERSION="${NODE_EXPORTER_VERSION:-1.8.2}"
OS="linux"; ARCH="amd64"
URL="https://github.com/prometheus/node_exporter/releases/download/v${VERSION}/node_exporter-${VERSION}.${OS}-${ARCH}.tar.gz"

if command -v node_exporter >/dev/null 2>&1 && systemctl is-active --quiet node_exporter; then
  log "node_exporter already installed and running."
  exit 0
fi

TMP=$(mktemp -d)
cd "$TMP"
curl -fSL "${URL}" -o ne.tgz || die "download node_exporter failed"
tar xzf ne.tgz || die "extract node_exporter failed"
install -m 755 "node_exporter-${VERSION}.${OS}-${ARCH}/node_exporter" /usr/local/bin/node_exporter
cd / && rm -rf "$TMP"

SERVICE="/etc/systemd/system/node_exporter.service"
cat > "${SERVICE}" <<'EOF'
[Unit]
Description=Prometheus Node Exporter
After=network-online.target
Wants=network-online.target
[Service]
User=root
ExecStart=/usr/local/bin/node_exporter
Restart=always
[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable --now node_exporter || die "node_exporter start failed"
log "node_exporter installed."
