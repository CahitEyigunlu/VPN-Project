
#!/usr/bin/env bash
set -Eeuo pipefail
log() { echo -e "[XRAY][$(date +'%F %T')] $*"; }
die() { echo "[XRAY][ERROR] $*" >&2; exit 1; }
[ "$(id -u)" -eq 0 ] || die "Run as root."

if command -v xray >/dev/null 2>&1 && systemctl is-active --quiet xray; then
  log "Xray already installed and running."
  exit 0
fi

log "Install Xray Core..."
bash -c 'curl -fsSL https://raw.githubusercontent.com/XTLS/Xray-install/main/install-release.sh | bash'   || die "Xray installer failed"

log "Minimal Xray config for health..."
install -d -m 755 /usr/local/etc/xray
XRAY_CFG="/usr/local/etc/xray/config.json"
cat > "${XRAY_CFG}" <<'EOF'
{
  "log": { "loglevel": "warning" },
  "inbounds": [
    {
      "tag": "socks-in",
      "port": 10808,
      "listen": "127.0.0.1",
      "protocol": "socks",
      "settings": { "udp": true, "auth": "noauth" }
    }
  ],
  "outbounds": [
    { "protocol": "freedom", "tag": "direct" },
    { "protocol": "blackhole", "tag": "blocked" }
  ],
  "routing": { "domainStrategy": "AsIs" }
}
EOF

systemctl enable xray || die "systemctl enable xray failed"
systemctl restart xray || die "xray restart failed"
systemctl is-active --quiet xray || die "xray is not active"
ss -lntp | grep -q ":10808" || die "xray inbound 10808 not listening"
log "Xray installed."
