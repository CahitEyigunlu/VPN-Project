#!/usr/bin/env bash
set -Eeuo pipefail

# Docker Factory Reset Script (Ubuntu / Linux)
# Usage:
#   sudo bash 90_docker_factory_reset.sh         # soft reset
#   sudo bash 90_docker_factory_reset.sh --nuke  # hard reset (wipes /var/lib/docker & /var/lib/containerd)

log() { echo -e "[INFO] $*"; }
warn(){ echo -e "[WARN] $*"; }
err() { echo -e "[ERROR] $*" >&2; }

require_docker() {
  if ! command -v docker >/dev/null 2>&1; then
    err "docker CLI not found in PATH."
    exit 1
  fi
  if ! docker info >/dev/null 2>&1; then
    err "Docker daemon is not running or not accessible. Start it (systemctl start docker) and retry."
    exit 1
  fi
}

soft_reset() {
  log "Stopping and removing ALL containers..."
  docker ps -aq | xargs -r -n 50 docker rm -f

  log "Removing ALL images..."
  docker images -aq | xargs -r -n 50 docker rmi -f

  log "Removing ALL volumes..."
  docker volume ls -q | xargs -r -n 50 docker volume rm

  log "Removing ALL user-defined networks..."
  docker network ls -q --filter type=custom | xargs -r -n 50 docker network rm

  log "Pruning builders/cache..."
  docker builder prune -a -f || true

  log "Final system prune (safety net)..."
  docker system prune -a --volumes -f || true

  log "Soft reset completed."
}

hard_reset() {
  log "Hard reset requested: stopping services..."
  systemctl stop docker docker.socket containerd || true

  log "Wiping /var/lib/docker and /var/lib/containerd ..."
  rm -rf /var/lib/docker /var/lib/containerd

  log "Starting services..."
  systemctl start containerd || true
  systemctl enable --now docker

  # After hard reset, Docker recreates default networks automatically.
  sleep 2
  log "Docker default networks after restart:"
  docker network ls || true
}

main() {
  local MODE="soft"
  if [[ "${1:-}" == "--nuke" ]]; then
    MODE="hard"
  elif [[ -n "${1:-}" ]]; then
    err "Unknown option: $1"
    echo "Usage: sudo bash $0 [--nuke]"
    exit 1
  fi

  require_docker
  soft_reset

  if [[ "$MODE" == "hard" ]]; then
    # For hard reset we need root privileges (systemctl + rm -rf)
    if [[ "$(id -u)" -ne 0 ]]; then
      err "Hard reset requires root. Re-run with: sudo bash $0 --nuke"
      exit 1
    fi
    hard_reset
  fi

  log "Done."
}

main "$@"
