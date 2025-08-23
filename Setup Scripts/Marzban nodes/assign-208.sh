#!/usr/bin/env bash
set -euo pipefail

### ==== DÜZENLE (gerekirse) ====
PANEL_URL="https://panel.yr5.net"
NODE_NAME="node-208"
XRAY_PORT="62050"      # data + API aynı port
API_PORT="62050"       # panelde de bunu yaz
CLIENT_PEM="/home/208.pem"   # Panelden indirdiğin dosya
PANEL_IP="178.20.231.209"    # panel makinesi
### =============================

CERT_DIR="/etc/marzban-node"
STATE_DIR="/var/lib/marzban-node"

echo "==> Root kontrolü"
[[ $EUID -eq 0 ]] || { echo "Bu scripti root olarak çalıştır."; exit 1; }

echo "==> Paketler kuruluyor"
apt-get update -y
apt-get install -y ca-certificates curl gnupg lsb-release jq openssl

echo "==> Sertifika dizini hazırlanıyor"
mkdir -p "$CERT_DIR" "$STATE_DIR"
# panelden gelen pem'i client.pem olarak koy
install -m 0644 "$CLIENT_PEM" "$CERT_DIR/client.pem"

echo "==> Docker kurulumu kontrol ediliyor"
if ! command -v docker >/dev/null 2>&1; then
  install -m 0755 -d /etc/apt/keyrings
  curl -fsSL https://download.docker.com/linux/ubuntu/gpg | gpg --dearmor -o /etc/apt/keyrings/docker.gpg
  chmod a+r /etc/apt/keyrings/docker.gpg
  . /etc/os-release
  echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu ${VERSION_CODENAME} stable" \
    > /etc/apt/sources.list.d/docker.list
  apt-get update -y
  apt-get install -y docker-ce docker-ce-cli containerd.io
fi
systemctl enable --now docker

echo "==> Firewall kuralları"
if command -v nft >/dev/null 2>&1; then
  nft list ruleset >/dev/null 2>&1 || echo 'table inet filter { chain input { type filter hook input priority 0; policy accept; } }' | nft -f -
  # Panel makinesinden API erişimi
  nft add rule inet filter input tcp dport ${API_PORT} ip saddr ${PANEL_IP} accept 2>/dev/null || true
  # Data portu herkese açık (gerekirse IP kısıtlaması ekleyebilirsin)
  nft add rule inet filter input tcp dport ${XRAY_PORT} accept 2>/dev/null || true
elif command -v ufw >/dev/null 2>&1; then
  ufw allow from ${PANEL_IP} to any port ${API_PORT} proto tcp || true
  ufw allow ${XRAY_PORT}/tcp || true
fi

echo "==> Eski container temizleniyor"
docker rm -f marzban-node 2>/dev/null || true

echo "==> Image çekiliyor"
docker pull gozargah/marzban-node:latest

echo "==> Container başlatılıyor"
# DİKKAT: SSL_CERT_FILE / SSL_KEY_FILE VERMİYORUZ.
# Container kendi kendine /var/lib/marzban-node altında üretir.
docker run -d --name marzban-node --restart unless-stopped --network host \
  -e PANEL_HOST="${PANEL_URL}" \
  -e NODE_NAME="${NODE_NAME}" \
  -e XRAY_PORT="${XRAY_PORT}" \
  -e API_PORT="${API_PORT}" \
  -e SSL_CLIENT_CERT_FILE="${CERT_DIR}/client.pem" \
  -v "${CERT_DIR}:${CERT_DIR}:ro" \
  -v "${STATE_DIR}:${STATE_DIR}:rw" \
  gozargah/marzban-node:latest

echo "==> Loglar"
sleep 3
docker logs --tail 80 marzban-node || true

echo
echo "==> PANEL AYARI:"
echo "   - Node adı: ${NODE_NAME}"
echo "   - Address: bu sunucunun IP'si (178.20.231.208)"
echo "   - Port: ${XRAY_PORT}"
echo "   - API Port: ${API_PORT}  <== İKİSİ DE 62050 OLMALI"
echo "   - 'Download certificate' ile indirdiğin PEM zaten node'a yüklendi."
