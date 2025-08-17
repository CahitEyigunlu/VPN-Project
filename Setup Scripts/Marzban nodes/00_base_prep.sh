#!/usr/bin/env bash
set -Eeuo pipefail

# Log ve die fonksiyonları
log() { echo -e "[BASE][$(date +'%F %T')] $*"; }
die() { echo "[BASE][ERROR] $*" >&2; exit 1; }

# Betik root olarak çalıştırılmalı
[ "$(id -u)" -eq 0 ] || die "Please run as root."
if [[ -z "${MAIN_SECRET:-}" ]]; then
  die "MAIN_SECRET must be set to the server's root password string"
fi

export DEBIAN_FRONTEND=noninteractive

log "Apt update & base packages..."
apt-get update -y || die "apt-get update failed"
apt-get install -y \
  jq curl wget ca-certificates gnupg lsb-release \
  software-properties-common unzip tar git htop chrony ufw nftables \
  conntrack iproute2 net-tools || die "base packages install failed"

log "Enable & configure chrony (NTP)..."
systemctl enable --now chrony || die "chrony enable failed"
timedatectl set-ntp true || true

log "Kernel / sysctl tuning..."
SYSCTL_FILE="/etc/sysctl.d/99-vpn-node.conf"
{
  printf '%s\n' "net.ipv4.ip_forward=1"
  printf '%s\n' "net.ipv6.conf.all.forwarding=1"
  printf '%s\n' "net.core.somaxconn=4096"
  printf '%s\n' "net.core.netdev_max_backlog=250000"
  printf '%s\n' "net.ipv4.tcp_max_syn_backlog=8192"
  printf '%s\n' "net.ipv4.tcp_tw_reuse=1"
  printf '%s\n' "net.netfilter.nf_conntrack_max=1048576"
  printf '%s\n' "fs.file-max=1048576"
} > "${SYSCTL_FILE}"
sysctl --system >/dev/null || die "sysctl apply failed"

log "Increase ulimits..."
LIMITS_FILE="/etc/security/limits.d/99-vpn-node.conf"
{
  printf '%s\n' "* soft nofile 1048576"
  printf '%s\n' "* hard nofile 1048576"
  printf '%s\n' "root soft nofile 1048576"
  printf '%s\n' "root hard nofile 1048576"
} > "${LIMITS_FILE}"

log "UFW baseline (allow SSH, default deny incoming)..."
ufw allow OpenSSH >/dev/null 2>&1 || true
ufw default deny incoming || true
ufw default allow outgoing || true
ufw --force enable || true

log "Enable nftables..."
systemctl enable --now nftables || die "nftables enable failed"

log "Store main secret..."
install -d -m 700 /root/.secrets
printf "%s" "${MAIN_SECRET}" > /root/.secrets/main_secret
chmod 600 /root/.secrets/main_secret

log "Base prep done."