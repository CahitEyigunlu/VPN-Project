#!/usr/bin/env bash
set -Eeuo pipefail

# Ubuntu 22.04 - Install Docker Engine + Compose plugin
# - Adds official Docker apt repo
# - Installs docker-ce, compose plugin
# - Enables & starts Docker service

require_root() {
  if [[ "$(id -u)" -ne 0 ]]; then
    echo "[ERROR] Run as root: sudo bash $0" >&2
    exit 1
  fi
}

check_os() {
  . /etc/os-release || { echo "[ERROR] /etc/os-release not found"; exit 1; }
  if [[ "${NAME}" != "Ubuntu" || "${VERSION_ID}" != "22.04" ]]; then
    echo "[ERROR] This script is intended for Ubuntu 22.04 (jammy). Detected: ${NAME} ${VERSION_ID}" >&2
    exit 1
  fi
  echo "[INFO] Detected OS: ${PRETTY_NAME}"
}

install_docker() {
  echo "[INFO] Removing legacy docker packages (if any)..."
  apt-get remove -y docker docker-engine docker.io containerd runc >/dev/null 2>&1 || true

  echo "[INFO] Installing prerequisites..."
  apt-get update -y
  apt-get install -y ca-certificates curl gnupg lsb-release

  echo "[INFO] Adding Docker GPG key & apt repo..."
  install -m 0755 -d /etc/apt/keyrings
  if [[ ! -f /etc/apt/keyrings/docker.gpg ]]; then
    curl -fsSL https://download.docker.com/linux/ubuntu/gpg | gpg --dearmor -o /etc/apt/keyrings/docker.gpg
  fi
  chmod a+r /etc/apt/keyrings/docker.gpg
  CODENAME="$(. /etc/os-release && echo "$VERSION_CODENAME")"
  echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu ${CODENAME} stable" \
    > /etc/apt/sources.list.d/docker.list

  echo "[INFO] Installing Docker Engine + Compose plugin..."
  apt-get update -y
  apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin

  echo "[INFO] Enabling & starting Docker..."
  systemctl enable --now docker

  echo "[INFO] Versions:"
  docker --version
  docker compose version || true
}

require_root
check_os
install_docker

echo
echo "==============================================="
echo "Docker installation completed successfully."
echo "You can now run: docker run hello-world"
echo "==============================================="
