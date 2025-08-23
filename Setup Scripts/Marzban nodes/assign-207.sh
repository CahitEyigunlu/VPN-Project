#!/usr/bin/env bash
set -euo pipefail

### ====== DÜZENLE ======
PANEL_URL="https://panel.yr5.net"         # Panel adresin
PANEL_TOKEN="PASTE_NODE_TOKEN_HERE"       # Panelde Node oluşturunca verilen token
NODE_NAME="Node-207"                      # Panelde gözükecek ad
XRAY_PORT="62050"                         # Data port (Panelde Port)
API_PORT="62051"                          # API port (Panelde API Port)
CERT_KEY="/home/207.key"                  # Private key
CERT_CRT="/home/207.crt"                  # Sertifika
CLIENT_CERT="/home/client.pem"            # Client cert
CERT_DIR="/etc/marzban-node"
PANEL_IP="178.20.231.209"
### ======================

echo "==> Root kontrolü"
if [[ $EUID -ne 0 ]]; then
  echo "Bu scripti root olarak çalıştırın." >&2
  exit 1
fi

echo "==> Paket listesi güncelleniyor"
apt-get update -y

echo "==> Gerekli paketler kuruluyor"
apt-get install -y ca-certificates curl gnupg lsb-release jq openssl

echo "==> Eski xray servisi durduruluyor"
systemctl stop xray 2>/dev/null || true
systemctl disable xray 2>/dev/null || true

echo "==> Sertifika dizini hazırlanıyor"
mkdir -p "${CERT_DIR}"

if [[ -f "${CERT_KEY}" && -f "${CERT_CRT}" ]]; then
  echo "   - Key ve cert bulundu, kopyalanıyor..."
  install -m 0600 "${CERT_KEY}" "${CERT_DIR}/node.key"
  install -m 0644 "${CERT_CRT}" "${CERT_DIR}/node.crt"
  install -m 0644 "${CLIENT_CERT}" "${CERT_DIR}/client.pem"
else
  echo "HATA: Sertifika veya key dosyası bulunamadı!"
  exit 1
fi

echo "==> Docker kurulumu (yoksa)"
if ! command -v docker >/dev/null 2>&1; then
  install -m 0755 -d /etc/apt/keyrings
  curl -fsSL https://download.docker.com/linux/ubuntu/gpg | gpg --dearmor -o /etc/apt/keyrings/docker.gpg
  chmod a+r /etc/apt/keyrings/docker.gpg
  echo \
    "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu \
    $(. /etc/os-release && echo "$VERSION_CODENAME") stable" \
    > /etc/apt/sources.list.d/docker.list
  apt-get update -y
  apt-get install -y docker-ce docker-ce-cli containerd.io
fi

echo "==> Docker servisi enable ediliyor"
systemctl enable --now docker

echo "==> Firewall ayarlanıyor"
if command -v nft >/dev/null 2>&1; then
  nft list ruleset >/dev/null 2>&1 || \
    echo "table inet filter { chain input { type filter hook input priority 0; policy accept; } }" | nft -f -
  nft add rule inet filter input tcp dport ${API_PORT} ip saddr ${PANEL_IP} accept 2>/dev/null || true
  nft add rule inet filter input tcp dport ${XRAY_PORT} accept 2>/dev/null || true
elif command -v ufw >/dev/null 2>&1; then
  ufw allow from ${PANEL_IP} to any port ${API_PORT} proto tcp || true
  ufw allow ${XRAY_PORT}/tcp || true
else
  echo "UFW/nft yok, firewall kuralı atlandı."
fi

echo "==> Eski container temizleniyor"
docker rm -f marzban-node 2>/dev/null || true

echo "==> Image çekiliyor"
docker pull gozargah/marzban-node:latest

echo "==> Container başlatılıyor"
docker run -d --name marzban-node --restart unless-stopped --network host \
  -e PANEL_HOST="${PANEL_URL}" \
  -e PANEL_TOKEN="${PANEL_TOKEN}" \
  -e NODE_NAME="${NODE_NAME}" \
  -e XRAY_PORT="${XRAY_PORT}" \
  -e API_PORT="${API_PORT}" \
  -e SSL_CERT_FILE="${CERT_DIR}/node.crt" \
  -e SSL_KEY_FILE="${CERT_DIR}/node.key" \
  -e SSL_CLIENT_CERT_FILE="${CERT_DIR}/client.pem" \
  -v "${CERT_DIR}:${CERT_DIR}:ro" \
  gozargah/marzban-node:latest

echo "==> Durum kontrolü"
sleep 3
docker ps --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}" | grep marzban-node || true
docker logs --tail 50 marzban-node || true

echo
echo "Hazır. Panelde '${NODE_NAME}' için Reconnect yapıp test et."
echo "API port: ${API_PORT} (sadece ${PANEL_IP}), Data port: ${XRAY_PORT}"
