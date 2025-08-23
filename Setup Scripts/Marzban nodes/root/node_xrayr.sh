#!/usr/bin/env bash
set -Eeuo pipefail

# ===== GEREKLİ ENV =====
PANEL_URL="${PANEL_URL:-}"       # ör: https://panel.yr5.net
API_KEY="${API_KEY:-}"           # panel API key
NODE_ID="${NODE_ID:-}"           # paneldeki Node ID (sayı)
LISTEN_PORT="${LISTEN_PORT:-30001}"

# Opsiyoneller
PROTO="${PROTO:-vless}"          # vless|vmess|trojan
TRANSPORT="${TRANSPORT:-tcp}"    # tcp|ws
CERT_MODE="${CERT_MODE:-none}"   # none|tls|http|dns
ACME_EMAIL="${ACME_EMAIL:-admin@yr5.net}"

# ----- yardımcılar -----
log(){ echo -e "[INFO] $*"; }
warn(){ echo -e "[WARN] $*" >&2; }
die(){ echo -e "[ERROR] $*" >&2; exit 1; }
trap 'die "Hata, satır: $LINENO"' ERR
[[ $EUID -eq 0 ]] || die "root ile çalıştırın"
[[ -n "$PANEL_URL" && -n "$API_KEY" && -n "$NODE_ID" ]] || die "PANEL_URL, API_KEY, NODE_ID zorunlu"

export DEBIAN_FRONTEND=noninteractive

# 1) Gerekli paketler
log "Temel paketler kuruluyor (curl, gnupg, ufw, jq)..."
apt-get update -y >/dev/null
apt-get install -y ca-certificates curl gnupg lsb-release ufw jq >/dev/null

# 2) Docker yoksa kur
if ! command -v docker >/dev/null 2>&1; then
  log "Docker kuruluyor..."
  install -m 0755 -d /etc/apt/keyrings
  curl -fsSL https://download.docker.com/linux/ubuntu/gpg | gpg --dearmor -o /etc/apt/keyrings/docker.gpg
  chmod a+r /etc/apt/keyrings/docker.gpg
  . /etc/os-release
  echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu $VERSION_CODENAME stable" \
    > /etc/apt/sources.list.d/docker.list
  apt-get update -y >/dev/null
  apt-get install -y docker-ce docker-ce-cli containerd.io docker-compose-plugin >/dev/null
  systemctl enable --now docker
fi

mkdir -p /opt/xrayr
cd /opt/xrayr

# 3) İmajı bul (GHCR -> DockerHub fallback)
choose_image() {
  local candidates=(
    "ghcr.io/xrayr-project/xrayr:latest"
    "ghcr.io/xrayr-project/xrayr:stable"
    "xrayrproject/xrayr:latest"
    "xrayr/xrayr:latest"
  )
  for img in "${candidates[@]}"; do
    if docker pull --quiet "$img" >/dev/null 2>&1; then
      echo "$img"; return 0
    fi
  done
  return 1
}

log "XrayR imajı aranıyor..."
IMAGE="$(choose_image)" || die "Uygun XrayR imajı bulunamadı (GHCR/DockerHub erişimi?)."
log "Seçilen imaj: $IMAGE"

# 4) Config üret
ENABLE_VLESS=false; ENABLE_VMESS=false; ENABLE_TROJAN=false
case "${PROTO,,}" in
  vless)  ENABLE_VLESS=true ;;
  vmess)  ENABLE_VMESS=true ;;
  trojan) ENABLE_TROJAN=true ;;
  *) warn "Bilinmeyen PROTO=$PROTO, vless kullanılacak"; ENABLE_VLESS=true ;;
esac

cat > /opt/xrayr/config.yml <<EOF
Log:
  Level: info

Nodes:
  - PanelType: "V2board"
    ApiConfig:
      ApiHost: "${PANEL_URL}"
      ApiKey: "${API_KEY}"
      NodeID: ${NODE_ID}
      NodeType: "V2ray"
      Timeout: 30
      EnableVless: ${ENABLE_VLESS}
      EnableVmess: ${ENABLE_VMESS}
      EnableTrojan: ${ENABLE_TROJAN}
      SpeedLimit: 0
      DeviceLimit: 0
    ControllerConfig:
      ListenIP: 0.0.0.0
      SendIP: 0.0.0.0
      UpdatePeriodic: 60
      EnableDNS: false
      DisableSniffing: true
      ListenPort: ${LISTEN_PORT}
      Transport:
        Type: "${TRANSPORT}"
      CertConfig:
        CertMode: "${CERT_MODE}"   # none|tls|http|dns
        CertDomain: ""
        CertFile: ""
        KeyFile: ""
EOF

# 5) Compose dosyası
cat > /opt/xrayr/docker-compose.yml <<YAML
services:
  xrayr:
    image: ${IMAGE}
    container_name: xrayr
    network_mode: host
    volumes:
      - /opt/xrayr/config.yml:/etc/XrayR/config.yml:ro
    restart: unless-stopped
YAML

# 6) Firewall kuralları (varsa ekle; ufw kapalıysa dokunmaz)
ufw allow ${LISTEN_PORT}/tcp >/dev/null 2>&1 || true
ufw allow ${LISTEN_PORT}/udp >/dev/null 2>&1 || true
if [[ "${CERT_MODE}" != "none" ]]; then
  ufw allow 80/tcp >/dev/null 2>&1 || true
  ufw allow 443/tcp >/dev/null 2>&1 || true
fi

# 7) Başlat
log "XrayR başlatılıyor..."
docker compose -f /opt/xrayr/docker-compose.yml up -d

sleep 2
docker ps --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}"

log "Son loglar:"
docker logs --tail=80 xrayr || true

echo
echo "==== ÖZET ===="
echo " Panel URL  : ${PANEL_URL}"
echo " Node ID    : ${NODE_ID}"
echo " Port       : ${LISTEN_PORT} (${PROTO}/${TRANSPORT})"
echo " Cert Mode  : ${CERT_MODE}"
echo "============="
