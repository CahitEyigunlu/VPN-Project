#!/usr/bin/env bash
set -Eeuo pipefail

# Run Portainer and bind its HTTP UI to 127.0.0.1:9000 (proxied by Nginx)
STACK_ROOT="/opt/stack"
PORTAINER_DIR="${STACK_ROOT}/portainer"
ENV_FILE="${STACK_ROOT}/.env"

log(){ echo -e "[INFO] $*"; }
die(){ echo -e "[ERROR] $*" >&2; exit 1; }
trap 'die "Failed at line $LINENO. Exiting."' ERR
[[ "$(id -u)" -eq 0 ]] || die "Run as root"

mkdir -p "${PORTAINER_DIR}"
# .env sadece isimler için; Portainer doğrudan localhost'a yayınlanır
if [[ ! -f "${ENV_FILE}" ]]; then
  cat > "${ENV_FILE}" <<'EOF'
ACME_EMAIL=admin@yr5.net
PORTAINER_DOMAIN=portainer.yr5.net
PROM_DOMAIN=prom.yr5.net
LE_STAGING=0
EOF
fi

cat > "${PORTAINER_DIR}/portainer.yml" <<'YAML'
services:
  portainer:
    image: portainer/portainer-ce:latest
    container_name: portainer
    command:
      - --http-enabled
      - --tunnel-port=8000
    ports:
      - "127.0.0.1:9000:9000"   # Nginx buraya proxy yapacak
      - "127.0.0.1:8000:8000"   # (opsiyonel) Edge
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock
      - portainer_data:/data
    restart: unless-stopped

volumes:
  portainer_data:
YAML

(cd "${PORTAINER_DIR}" && docker compose -f portainer.yml up -d)
log "Portainer is up at http://127.0.0.1:9000 (proxied via Nginx)."
